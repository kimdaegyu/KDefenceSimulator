--!strict
--[[
	RaidSettlementService (Server, Lobby·Game 공용)
	역할: 레이드 승리 보상 자동 정산입니다.

	흐름
	1) Game: 승리 순간 피해 스냅샷으로 지급 대상(누적 실제 피해 ≥ 1)을 정하고, 유저별 미정산 기록을
	   DataStore(RaidSettlement_v1, 키 u_<UserId>)에 먼저 씁니다. 결과 서버가 바로 꺼져도 기록은 남습니다.
	2) Game: 지금 접속 중인 대상은 바로 지급합니다.
	3) Lobby: 접속 순간의 서버 시각(PlayerAdded)을 기억하고, 프로필 로드와 무관하게 먼저 기록에 적용합니다.
	   승리 + 600초 이내(포함) 접속이면 Accepted, 이후면 Expired. Accepted 는 저장이 늦어져도 계속 지급 대기입니다.
	4) 프로필 세션이 열린 뒤 Accepted 기록을 지급합니다. 프로필의 RaidSettled 장부(matchId)와 보상이
	   같은 갱신에 들어가므로 재시도·중복 이벤트·서버 이동이 있어도 matchId + userId 기준 1회만 지급합니다.
	5) 저장 성공 뒤에만 기록을 Settled 로 바꾸고, 로비 클라이언트에 결과 알림을 보냅니다.
]]

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local RaidSettlementRules = require(Shared:WaitForChild("RaidSettlementRules"))
local AreaData = require(Data:WaitForChild("AreaData"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local RaidRewardService = require(Services:WaitForChild("RaidRewardService"))
local RaidPartyStore = require(Services:WaitForChild("RaidPartyStore"))

local DATASTORE_NAME = "RaidSettlement_v1"
local REMOTE_FOLDER_NAME = "RaidSettlementRemotes"
local WRITE_ATTEMPTS = 6
local SAVE_ATTEMPTS = 5

type Record = RaidSettlementRules.Record

local RaidSettlementService = {}

local isInitialized = false
local placeKind: "Lobby" | "Game" = "Game"
local store: DataStore? = nil
local joinUnixByPlayer: { [Player]: number } = {}
local claimingPlayers: { [Player]: boolean } = {}
local claimAgain: { [Player]: boolean } = {}
local pendingWrites = 0
local pendingSettlements = 0
local noticeRemote: RemoteEvent? = nil
local clientReady: { [Player]: boolean } = {}
local queuedNotices: { [Player]: { any } } = {}

local function now(): number
	return TimeUtil.getCurrentUnixTime()
end

local function recordKey(userId: number): string
	return `u_{userId}`
end

local function getStore(): DataStore?
	if store == nil then
		local ok, result = pcall(function()
			return DataStoreService:GetDataStore(DATASTORE_NAME)
		end)
		if ok then
			store = result
		else
			warn(`[RaidSettlementService] DataStore 를 열지 못했습니다: {result}`)
		end
	end
	return store
end

local function readRecords(value: any): { [string]: Record }
	local records: { [string]: Record } = {}
	if typeof(value) ~= "table" or typeof(value.Records) ~= "table" then
		return records
	end
	for matchId, record in value.Records do
		if typeof(matchId) == "string" and typeof(record) == "table" and typeof(record.VictoryUnix) == "number" then
			records[matchId] = {
				MatchId = matchId,
				UserId = tonumber(record.UserId) or 0,
				AreaId = tonumber(record.AreaId) or 0,
				Stage = tonumber(record.Stage) or 0,
				Damage = tonumber(record.Damage) or 0,
				VictoryUnix = record.VictoryUnix,
				State = if typeof(record.State) == "string" then record.State else RaidSettlementRules.State.Pending,
				AcceptedJoinUnix = tonumber(record.AcceptedJoinUnix) or 0,
				UpdatedAt = tonumber(record.UpdatedAt) or record.VictoryUnix,
			}
		end
	end
	return records
end

-- transform 은 기록 묶음을 고칩니다. UpdateAsync 재호출에 대비해 외부 상태는 반환값으로만 넘깁니다.
local function updateRecords(userId: number, transform: ({ [string]: Record }) -> boolean, attempts: number): (boolean, { [string]: Record })
	local dataStore = getStore()
	if dataStore == nil then
		return false, {}
	end
	local latest: { [string]: Record } = {}
	for attempt = 1, attempts do
		local ok, err = pcall(function()
			dataStore:UpdateAsync(recordKey(userId), function(old: any)
				local records = readRecords(old)
				-- 정리만 일어난 경우도 저장해야 지운 기록이 다시 읽히지 않습니다.
				-- 바뀐 것이 없으면(빈 키 포함) 쓰지 않습니다.
				local shouldWrite = RaidSettlementRules.applyUpdate(records, now(), transform)
				latest = records
				if not shouldWrite then
					return nil
				end
				return { Records = records }
			end)
		end)
		if ok then
			return true, latest
		end
		warn(`[RaidSettlementService] 기록 갱신 실패({userId}, {attempt}/{attempts}): {err}`)
		if attempt < attempts then
			task.wait(math.min(16, 2 ^ (attempt - 1)))
		end
	end
	return false, latest
end

local function sendNotice(player: Player, payload: { [string]: any })
	if placeKind ~= "Lobby" then
		return
	end
	if clientReady[player] ~= true then
		local queue = queuedNotices[player]
		if queue == nil then
			queue = {}
			queuedNotices[player] = queue
		end
		table.insert(queue, payload)
		return
	end
	local remote = noticeRemote
	if remote ~= nil and player.Parent ~= nil then
		remote:FireClient(player, payload)
	end
end

local function markSettled(userId: number, matchId: string)
	updateRecords(userId, function(records)
		local record = records[matchId]
		if record == nil or record.State == RaidSettlementRules.State.Settled then
			return false
		end
		record.State = RaidSettlementRules.State.Settled
		record.UpdatedAt = now()
		return true
	end, WRITE_ATTEMPTS)
end

-- 프로필에 지급을 반영하고 저장합니다. 반환: 지급 결과, 저장 성공 여부.
local function grantAndSave(
	player: Player,
	record: Record,
	onApplied: ((RaidRewardService.GrantResult) -> ())?
): (RaidRewardService.GrantResult, boolean)
	local result = RaidRewardService.emptyResult()
	-- 일일 횟수는 재접속 시각이 아니라 승리 정산일의 UTC 날짜로 셉니다.
	local settledAt = if record.VictoryUnix > 0 then record.VictoryUnix else now()
	local updated = PlayerDataService.update(player, function(draft)
		result = RaidRewardService.applyGrant(draft, record.AreaId, record.Stage, record.MatchId, settledAt)
	end)
	if updated == nil or not result.Valid then
		return result, false
	end
	if onApplied ~= nil then
		onApplied(result)
	elseif result.TitleRewards ~= "" and player.Parent ~= nil then
		task.spawn(function()
			local TitleService = require(Services:WaitForChild("TitleService"))
			TitleService.awardLinkedBadges(player)
		end)
	end
	for attempt = 1, SAVE_ATTEMPTS do
		if player.Parent == nil then
			break
		end
		if PlayerDataService.saveNowAwait(player, 15) then
			return result, true
		end
		task.wait(math.min(20, 2 * attempt))
	end
	return result, false
end

local function settleRecord(
	player: Player,
	record: Record,
	onApplied: ((RaidRewardService.GrantResult) -> ())?
): RaidRewardService.GrantResult
	local result, saved = grantAndSave(player, record, onApplied)
	if not result.Valid then
		warn(`[RaidSettlementService] {player.Name} 매치 {record.MatchId} 기록이 올바르지 않아 지급하지 않습니다.`)
		return result
	end
	if not saved then
		-- 같은 세션에서 본 장부는 아직 메모리에만 있을 수 있습니다.
		warn(`[RaidSettlementService] {player.Name} 매치 {record.MatchId} 지급 저장을 확인하지 못했습니다.`)
		return result
	end
	task.spawn(markSettled, player.UserId, record.MatchId)
	if result.AlreadyProcessed then
		return result
	end
	local areaName = AreaData.getLocalizedName(record.AreaId)
	sendNotice(player, {
		Kind = if result.OrbSpent then "Granted" else "Shortage",
		MatchId = record.MatchId,
		AreaId = record.AreaId,
		AreaName = areaName,
		Stage = record.Stage,
		Gold = result.Gold,
		PassXp = result.PassXp,
		OrbSpent = if result.OrbSpent then result.ReqOrb else 0,
		ReqOrb = result.ReqOrb,
		FirstRewardIds = result.FirstRewardIds,
		DailyRewardId = result.DailyRewardId,
	})
	return result
end

-- Lobby: 접속 시각을 기록에 적용하고, 프로필이 열리면 수락된 기록을 지급합니다.
local function claim(player: Player)
	if claimingPlayers[player] == true then
		claimAgain[player] = true
		return
	end
	claimingPlayers[player] = true
	repeat
		claimAgain[player] = false
		local joinUnix = joinUnixByPlayer[player]
		if joinUnix == nil then
			break
		end
		local ok, records = updateRecords(player.UserId, function(records)
			local changed = false
			for _, record in records do
				local before = record.State
				RaidSettlementRules.applyJoin({ [record.MatchId] = record }, joinUnix, now())
				if record.State ~= before then
					changed = true
				end
			end
			return changed
		end, WRITE_ATTEMPTS)
		if not ok then
			break
		end
		local accepted: { Record } = {}
		for _, record in records do
			if record.State == RaidSettlementRules.State.Accepted then
				table.insert(accepted, record)
			end
		end
		table.sort(accepted, function(a, b)
			return a.VictoryUnix < b.VictoryUnix
		end)
		if #accepted == 0 then
			continue
		end
		-- 프로필 로드가 오래 걸려도(10분 초과 포함) 이미 수락된 기록은 기다렸다가 지급합니다.
		while player.Parent ~= nil and not PlayerDataService.isLoaded(player) do
			task.wait(1)
		end
		if player.Parent == nil then
			break
		end
		for _, record in accepted do
			if player.Parent == nil then
				break
			end
			settleRecord(player, record)
		end
	until claimAgain[player] ~= true or player.Parent == nil
	claimingPlayers[player] = nil
	claimAgain[player] = nil
end

-- Game: 승리 스냅샷을 유저별 기록으로 씁니다. 쓰기는 BindToClose 에서도 기다립니다.
function RaidSettlementService.recordVictory(
	matchId: string,
	areaId: number,
	stage: number,
	victoryUnix: number,
	eligible: { [number]: number }
)
	for userId, damage in eligible do
		local player = Players:GetPlayerByUserId(userId)
		local connectedAtVictory = player ~= nil and player:GetAttribute("TeamType") == Enums.TeamType.Blue
		pendingWrites += 1
		task.spawn(function()
			local ok = updateRecords(userId, function(records)
				if records[matchId] ~= nil then
					return false
				end
				local record = RaidSettlementRules.newRecord(matchId, userId, areaId, stage, damage, victoryUnix)
				if connectedAtVictory then
					record.State = RaidSettlementRules.State.Accepted
					record.AcceptedJoinUnix = victoryUnix
				end
				records[matchId] = record
				return true
			end, WRITE_ATTEMPTS)
			pendingWrites -= 1
			if ok then
				RaidPartyStore.publish({ K = "S", U = userId })
			else
				warn(`[RaidSettlementService] 매치 {matchId} 유저 {userId} 미정산 기록을 쓰지 못했습니다.`)
			end
		end)
	end
end

-- Game: 승리 순간 접속 중인 대상에게 바로 지급합니다.
function RaidSettlementService.settleConnected(
	player: Player,
	matchId: string,
	areaId: number,
	stage: number,
	damage: number,
	victoryUnix: number,
	onApplied: ((RaidRewardService.GrantResult) -> ())?
): RaidRewardService.GrantResult
	local record = RaidSettlementRules.newRecord(matchId, player.UserId, areaId, stage, damage, victoryUnix)
	record.State = RaidSettlementRules.State.Accepted
	pendingSettlements += 1
	local ok, result = pcall(settleRecord, player, record, onApplied)
	pendingSettlements -= 1
	if not ok then error(result) end
	return result
end

-- Travel waits for reward mutations and durable recovery records, then saves the player.
function RaidSettlementService.awaitPending(timeout: number): boolean
	local deadline = os.clock() + timeout
	while pendingWrites > 0 or pendingSettlements > 0 do
		if os.clock() >= deadline then return false end
		task.wait(0.1)
	end
	return true
end

function RaidSettlementService.isClaimInProgress(player: Player): boolean
	return claimingPlayers[player] == true
end

function RaidSettlementService.requestClaim(userId: number)
	if placeKind ~= "Lobby" then
		return
	end
	local player = Players:GetPlayerByUserId(userId)
	if player ~= nil then
		task.spawn(claim, player)
	end
end

local function onPlayerAdded(player: Player)
	-- 프로필 로드 완료가 아니라 로비 서버에 들어온 순간을 기준으로 삼습니다.
	joinUnixByPlayer[player] = now()
	task.spawn(claim, player)
end

function RaidSettlementService.init(kind: "Lobby" | "Game")
	if isInitialized then
		return
	end
	isInitialized = true
	placeKind = kind

	if kind == "Lobby" then
		local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
		if folder == nil then
			folder = Instance.new("Folder")
			folder.Name = REMOTE_FOLDER_NAME
			folder.Parent = ReplicatedStorage
		end
		local remote = Instance.new("RemoteEvent")
		remote.Name = "Notice"
		remote.Parent = folder
		noticeRemote = remote
		remote.OnServerEvent:Connect(function(player: Player)
			if clientReady[player] == true then
				return
			end
			clientReady[player] = true
			local queue = queuedNotices[player]
			queuedNotices[player] = nil
			if queue ~= nil then
				for _, payload in queue do
					remote:FireClient(player, payload)
				end
			end
		end)

		Players.PlayerAdded:Connect(onPlayerAdded)
		for _, player in Players:GetPlayers() do
			if joinUnixByPlayer[player] == nil then
				onPlayerAdded(player)
			end
		end
	end

	Players.PlayerRemoving:Connect(function(player: Player)
		joinUnixByPlayer[player] = nil
		clientReady[player] = nil
		queuedNotices[player] = nil
	end)

	game:BindToClose(function()
		local deadline = os.clock() + 25
		while pendingWrites > 0 and os.clock() < deadline do
			task.wait(0.2)
		end
	end)
end

return RaidSettlementService
