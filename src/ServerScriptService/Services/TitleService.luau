--!strict
--[[
	TitleService (Server)
	역할: 타이틀 착용·해제·확인을 검증하고, 공개 착용 Id 만 Attribute 로 복제합니다.
	      획득과 보상은 스테이지 정산이 지급합니다. 이 요청으로는 생기지 않습니다.
	      레이드 클리어 별은 있는데 타이틀이 없으면, 프로필을 열 때 그 타이틀만 메웁니다.
	      요청 Id 가 같거나 오래된 응답은 적용하지 않고, 짧은 구간에 반복 요청을 막습니다.
	      연결된 로블록스 배지는 보유가 확인될 때까지 같은 접속에서 간격을 두고 다시 요청합니다.
]]

local Players = game:GetService("Players")
local BadgeService = game:GetService("BadgeService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BadgeAwardRetry = require(Shared:WaitForChild("BadgeAwardRetry"))
local TitleProgress = require(Shared:WaitForChild("TitleProgress"))
local TitleRules = require(Shared:WaitForChild("TitleRules"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local REMOTE_FOLDER_NAME = "TitleRemotes"
local ACTION_REMOTE_NAME = "TitleAction"

local TitleService = {}

local isInitialized = false
local lastRequestId: { [Player]: number } = {}
local requestTimes: { [Player]: { number } } = {}
local badgeSessions: { [Player]: BadgeAwardRetry.Session } = {}
local retryThreads: { [Player]: thread } = {}

local function ensureRemote(): RemoteFunction
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = REMOTE_FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end

	local existing = folder:FindFirstChild(ACTION_REMOTE_NAME)
	if existing ~= nil and existing:IsA("RemoteFunction") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end

	local remote = Instance.new("RemoteFunction")
	remote.Name = ACTION_REMOTE_NAME
	remote.Parent = folder
	return remote
end

local function syncAttribute(player: Player)
	local data = PlayerDataService.get(player)
	-- 데이터가 아직 없으면 0으로 덮어 재입장 직후의 착용 타이틀을 지우지 않습니다.
	if data == nil then
		return
	end
	local equipped = TitleProgress.publicEquippedId(data)
	if player:GetAttribute(TitleRules.EQUIPPED_ATTRIBUTE) ~= equipped then
		player:SetAttribute(TitleRules.EQUIPPED_ATTRIBUTE, equipped)
	end
end

local function bindCharacterSync(player: Player)
	player.CharacterAdded:Connect(function()
		syncAttribute(player)
	end)
end

local function sanitizeLoaded(player: Player)
	local data = PlayerDataService.get(player)
	if data == nil then
		return
	end
	local equipped = data.Account.EquippedTitle
	if equipped == 0 then
		syncAttribute(player)
	elseif TitleProgress.publicEquippedId(data) == equipped then
		syncAttribute(player)
	else
		warn(`[TitleService] {player.Name} 착용 타이틀 {equipped} 이 보유 목록이나 데이터에 없어 해제합니다.`)
		PlayerDataService.update(player, function(draft)
			TitleProgress.sanitizeEquipped(draft)
		end)
		task.spawn(PlayerDataService.saveNow, player)
		syncAttribute(player)
	end
	local loaded = PlayerDataService.get(player)
	if loaded ~= nil and #TitleProgress.missedRaidStageIds(loaded) > 0 then
		local repaired = false
		PlayerDataService.update(player, function(draft)
			repaired = TitleProgress.grantMissedRaidClears(draft)
		end)
		if repaired then
			task.spawn(PlayerDataService.saveNow, player)
		end
	end
	task.spawn(TitleService.awardLinkedBadges, player)
end

local function cancelRetry(player: Player)
	local thread = retryThreads[player]
	retryThreads[player] = nil
	if thread ~= nil then
		task.cancel(thread)
	end
end

local function clearPlayerBadgeState(player: Player)
	cancelRetry(player)
	local session = badgeSessions[player]
	if session ~= nil then
		BadgeAwardRetry.clear(session)
	end
	badgeSessions[player] = nil
end

local function sessionFor(player: Player): BadgeAwardRetry.Session
	local session = badgeSessions[player]
	if session == nil then
		session = BadgeAwardRetry.newSession()
		badgeSessions[player] = session
	end
	return session
end

local function badgeDeps(player: Player): BadgeAwardRetry.AwardDeps
	return {
		now = function()
			return os.clock()
		end,
		left = function()
			return player.Parent == nil
		end,
		userId = function()
			return player.UserId
		end,
		links = function()
			local data = PlayerDataService.get(player)
			if data == nil then
				return {}
			end
			return TitleProgress.badgesToAward(data)
		end,
		tryAward = function(link)
			local status, reason = BadgeAwardRetry.resolve(function()
				return BadgeService:AwardBadgeAsync(player.UserId, link.BadgeId)
			end, function()
				return BadgeService:UserHasBadgeAsync(player.UserId, link.BadgeId)
			end)
			if status == "awarded" then
				print(`[TitleService] {player.Name} 타이틀 Id {link.TitleId} 로블록스 배지 {link.BadgeId} 를 지급했습니다.`)
				return true, ""
			end
			if status == "owned" then
				return true, ""
			end
			return false, reason
		end,
		markGranted = function(titleIds)
			local updated = PlayerDataService.update(player, function(draft)
				if draft.Achievements.BadgeGranted == nil then
					draft.Achievements.BadgeGranted = {}
				end
				local record = TitleProgress.read(draft)
				for _, titleId in titleIds do
					TitleRules.markBadgeGranted(record, titleId)
				end
			end)
			if updated ~= nil then
				task.spawn(PlayerDataService.saveNow, player)
			else
				warn(`[TitleService] {player.Name} 로블록스 배지 지급은 확인됐지만 저장하지 못했습니다.`)
			end
		end,
		onFailed = function(info)
			warn(
				`[TitleService] 로블록스 배지 지급에 실패해 다시 시도합니다. UserId={info.UserId} TitleId={info.TitleId} BadgeId={info.BadgeId} Attempts={info.Attempts} Reason={info.Reason}`
			)
		end,
		onExhausted = function(info)
			warn(`[TitleService] {BadgeAwardRetry.exhaustionMessage(info)}`)
		end,
		onError = function(err)
			warn(`[TitleService] {player.Name} 로블록스 배지 지급을 마치지 못했습니다. {err}`)
		end,
	}
end

local function armRetry(player: Player, session: BadgeAwardRetry.Session, result: BadgeAwardRetry.DriveResult)
	cancelRetry(player)
	local retryIn = result.RetryIn
	local generation = result.TimerGeneration
	if retryIn == nil or generation == nil then
		return
	end
	retryThreads[player] = task.delay(retryIn, function()
		retryThreads[player] = nil
		if badgeSessions[player] ~= session or player.Parent == nil then
			return
		end
		if not BadgeAwardRetry.acceptTimer(session, generation) then
			return
		end
		BadgeAwardRetry.disarm(session)
		TitleService.awardLinkedBadges(player)
	end)
end

function TitleService.awardLinkedBadges(player: Player)
	if player.Parent == nil then
		clearPlayerBadgeState(player)
		return
	end
	local session = sessionFor(player)
	-- 대기 중인 타이머가 새 타이틀의 첫 지급을 늦추지 않도록 지금 계산을 시작합니다.
	cancelRetry(player)
	local result = BadgeAwardRetry.drive(session, badgeDeps(player))
	if not result.Started then
		return
	end
	if result.Left or player.Parent == nil or badgeSessions[player] ~= session then
		cancelRetry(player)
		return
	end
	armRetry(player, session, result)
end

local function response(ok: boolean, reason: string, requestId: number): { Ok: boolean, Reason: string, RequestId: number }
	return {
		Ok = ok,
		Reason = reason,
		RequestId = requestId,
	}
end

local function applyAction(player: Player, action: string, titleId: number): string
	local reason = "failed"
	local changed = false
	local updated = PlayerDataService.update(player, function(data)
		local record = TitleProgress.read(data)
		local beforeEquip = record.EquippedTitle
		local wasUnseen = TitleRules.isUnseen(record, titleId)
		if action == "Ack" then
			reason = TitleRules.acknowledge(record, titleId)
			changed = reason == "ok" and wasUnseen
		elseif action == "Equip" or action == "Unequip" then
			local nextId = if action == "Unequip" then 0 else titleId
			reason = TitleRules.equip(record, nextId, TitleProgress.catalogHas)
			if reason == "ok" then
				TitleProgress.commit(data, record)
				changed = record.EquippedTitle ~= beforeEquip
			end
		else
			reason = "invalid"
		end
	end)
	if updated == nil then
		return "failed"
	end
	if changed then
		task.spawn(PlayerDataService.saveNow, player)
	end
	syncAttribute(player)
	return reason
end

local function onAction(player: Player, payload: unknown): { Ok: boolean, Reason: string, RequestId: number }
	if typeof(payload) ~= "table" then
		return response(false, "invalid", 0)
	end
	local requestId = (payload :: any).RequestId
	local action = (payload :: any).Action
	local titleId = (payload :: any).TitleId
	local decision = TitleRules.decideRequest(lastRequestId[player], requestId)
	if decision ~= "apply" then
		return response(false, decision, if typeof(requestId) == "number" then requestId else 0)
	end

	local allowed, nextTimes = TitleRules.allowRequest(requestTimes[player] or {}, os.clock())
	requestTimes[player] = nextTimes
	if not allowed then
		return response(false, "rate", requestId)
	end
	lastRequestId[player] = requestId

	if typeof(action) ~= "string" then
		return response(false, "invalid", requestId)
	end
	if action == "Unequip" then
		titleId = 0
	elseif typeof(titleId) ~= "number" or titleId ~= math.floor(titleId) then
		return response(false, "invalid", requestId)
	end

	local reason = applyAction(player, action, titleId)
	return response(reason == "ok", reason, requestId)
end

function TitleService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	ensureRemote().OnServerInvoke = onAction
	PlayerDataService.onLoaded(sanitizeLoaded)
	PlayerDataService.onUpdated(syncAttribute)
	Players.PlayerAdded:Connect(bindCharacterSync)
	Players.PlayerRemoving:Connect(function(player)
		lastRequestId[player] = nil
		requestTimes[player] = nil
		clearPlayerBadgeState(player)
	end)

	for _, player in Players:GetPlayers() do
		bindCharacterSync(player)
		if PlayerDataService.get(player) ~= nil then
			task.spawn(sanitizeLoaded, player)
		end
	end
end

return TitleService
