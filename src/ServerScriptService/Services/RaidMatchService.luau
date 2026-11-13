--!strict
--[[
	RaidMatchService (Server, Game Place)
	역할: 레이드 파티 출발로 열린 예약 서버의 매치를 확정하고, 출발 명단(UserId → 슬롯)을 제공합니다.
	- 매치 정보는 로비가 저장한 공유 기록(RaidPartyStore.Matches)에서 읽습니다. 클라이언트 TeleportData 는
	  매치 ID 힌트로만 쓰고, 예약 서버 PrivateServerId 와 일치할 때만 받아들입니다.
	- 명단 밖 유저나 매치 종료 뒤 도착한 유저는 로비로 돌려보냅니다(종료 뒤 도착은 로비 정산 경로).
	- 도착·종료 상태를 유저별 티켓에 남겨 로비의 '같은 레이드로 재시도/복귀' 판단에 씁니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local GamePlaceSessionRules = require(Shared:WaitForChild("GamePlaceSessionRules"))
local LoadingDiagnostics = require(Shared:WaitForChild("LoadingDiagnostics"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local RaidPartyStore = require(Services:WaitForChild("RaidPartyStore"))
local PlaceTeleportUtil = require(Services:WaitForChild("PlaceTeleportUtil"))

export type RosterEntry = {
	UserId: number,
	Slot: number,
	Name: string,
}

export type Match = {
	MatchId: string,
	PartyId: string,
	AreaId: number,
	Stage: number,
	Roster: { RosterEntry },
	PrivateServerId: string,
	State: string,
	CreatedAt: number,
	ArrivalDeadline: number,
}

local RaidMatchService = {}

RaidMatchService.ARRIVAL_WAIT_SECONDS = 60

local isInitialized = false
local resolved = false
local currentMatch: Match? = nil
local slotByUserId: { [number]: number } = {}
local nameByUserId: { [number]: string } = {}
local arrivedOnce: { [number]: boolean } = {}
local ended = false
local arrivalListeners: { (Player, boolean) -> () } = {}
local arrivalGuard: ((Player) -> boolean)? = nil

local function now(): number
	return TimeUtil.getCurrentUnixTime()
end

local function readMatch(value: any): Match?
	if typeof(value) ~= "table" or typeof(value.MatchId) ~= "string" or typeof(value.Roster) ~= "table" then
		return nil
	end
	local roster: { RosterEntry } = {}
	for _, entry in value.Roster do
		if typeof(entry) == "table" and typeof(entry.UserId) == "number" and typeof(entry.Slot) == "number" then
			table.insert(roster, {
				UserId = entry.UserId,
				Slot = entry.Slot,
				Name = if typeof(entry.Name) == "string" then entry.Name else "",
			})
		end
	end
	if #roster == 0 then
		return nil
	end
	return {
		MatchId = value.MatchId,
		PartyId = if typeof(value.PartyId) == "string" then value.PartyId else "",
		AreaId = tonumber(value.AreaId) or 0,
		Stage = tonumber(value.Stage) or 0,
		Roster = roster,
		PrivateServerId = if typeof(value.PrivateServerId) == "string" then value.PrivateServerId else "",
		State = if typeof(value.State) == "string" then value.State else "Departing",
		CreatedAt = tonumber(value.CreatedAt) or 0,
		ArrivalDeadline = tonumber(value.ArrivalDeadline) or ((tonumber(value.CreatedAt) or 0) + 60),
	}
end

local function teleportDataMatchId(player: Player): string?
	local joinData = player:GetJoinData()
	local data = joinData.TeleportData
	if typeof(data) == "table" and typeof((data :: any).RaidMatchId) == "string" and (data :: any).RaidMatchId ~= "" then
		return (data :: any).RaidMatchId
	end
	return nil
end

local returnAttempts: { [number]: number } = {}
local returning: { [Player]: boolean } = {}
local combatStarted = false
local startFailureHandler: ((Player) -> boolean)? = nil

local function logAdmission(userId: number, reason: string)
	local match = currentMatch
	LoadingDiagnostics.record("server", {
		Phase = "EntryRejected",
		PlayerUserId = userId,
		Mode = "Raid",
		Result = reason,
		SessionId = if match ~= nil then match.MatchId else "",
		ServerId = game.PrivateServerId,
		Admit = false,
	})
end

local function sendToLobby(player: Player, reason: string)
	if returning[player] then
		return
	end
	returning[player] = true
	player:SetAttribute("EntryAdmitted", false)
	pcall(function()
		local TeamService = require(script.Parent.TeamService)
		TeamService.removePlayer(player)
	end)
	local code, message = GamePlaceSessionRules.playerMessage(reason)
	logAdmission(player.UserId, reason)
	task.spawn(function()
		pcall(function()
			player:SetAttribute("EntryRejectCode", code)
			player:SetAttribute("EntryRejectMessage", message)
		end)
		while player.Parent ~= nil do
			local attempts = returnAttempts[player.UserId] or 0
			local action = GamePlaceSessionRules.returnAction(attempts, GamePlaceSessionRules.MaxReturnAttempts, reason)
			if action == "Stop" then
				LoadingDiagnostics.record("server", {
					Phase = "EntryRejectStop",
					PlayerUserId = player.UserId,
					Mode = "Raid",
					Result = reason,
					TeleportAttempts = attempts,
				})
				return
			end
			if action == "Kick" then
				LoadingDiagnostics.record("server", {
					Phase = "EntryRejectKick",
					PlayerUserId = player.UserId,
					Mode = "Raid",
					Result = reason,
					TeleportAttempts = attempts,
				})
				player:Kick(message)
				return
			end
			returnAttempts[player.UserId] = attempts + 1
			local options = Instance.new("TeleportOptions")
			local payload: { [string]: any } = { RaidNotice = reason, EntryNotice = code }
			local match = currentMatch
			if match ~= nil and match.AreaId > 0 then
				payload.RaidSpawnAreaId = match.AreaId
			end
			options:SetTeleportData(payload)
			local ok, err = PlaceTeleportUtil.teleportAsync(Constants.PlaceId.Lobby, { player }, options, 1)
			if ok or player.Parent == nil then
				return
			end
			warn(`[RaidMatchService] {player.Name} 로비 이동 실패: {err}`)
			task.wait(1)
		end
	end)
end

local function updateTicket(userId: number, state: string)
	local match = currentMatch
	if match == nil then
		return
	end
	task.spawn(function()
		RaidPartyStore.updateTicket(userId, function(old: any)
			if typeof(old) ~= "table" or old.MatchId ~= match.MatchId then
				return nil
			end
			local nextValue = table.clone(old)
			nextValue.State = state
			nextValue.UpdatedAt = now()
			return nextValue
		end)
	end)
end

-- 예약 서버면 매치 기록을 찾아 확정합니다. 레이드 파티 매치가 아니면 nil 입니다.
function RaidMatchService.resolve(firstPlayer: Player): Match?
	if resolved then
		return currentMatch
	end
	resolved = true
	if game.PrivateServerId == "" or game.PrivateServerOwnerId ~= 0 then
		return nil
	end
	local matchId: string? = nil
	for _ = 1, 5 do
		local ok, value = RaidPartyStore.getServerMatch(game.PrivateServerId)
		if ok and value ~= nil then
			matchId = value
			break
		end
		task.wait(1)
	end
	if matchId == nil then
		matchId = teleportDataMatchId(firstPlayer)
	end
	if matchId == nil then
		return nil
	end
	local match: Match? = nil
	for _ = 1, 5 do
		local ok, value = RaidPartyStore.getMatch(matchId)
		if ok then
			match = readMatch(value)
			break
		end
		task.wait(1)
	end
	if match == nil or match.PrivateServerId ~= game.PrivateServerId then
		warn(`[RaidMatchService] 매치 {matchId} 기록이 없거나 이 서버와 맞지 않습니다.`)
		return nil
	end
	-- A reserved-server code survives a server process. Only the first process may own this match.
	local claimed = false
	local claimOk = RaidPartyStore.updateMatch(matchId, function(old: any)
		claimed = false
		if typeof(old) ~= "table" or old.State == "Ended"
			or (old.OwnerJobId ~= nil and old.OwnerJobId ~= game.JobId)
			or (old.OwnerJobId == nil and now() >= (old.ArrivalDeadline or (old.CreatedAt + 60))) then return nil end
		old.OwnerJobId = game.JobId
		claimed = true
		return old
	end)
	if not claimOk or not claimed then match.State = "Ended" end
	currentMatch = match
	for _, entry in match.Roster do
		slotByUserId[entry.UserId] = entry.Slot
		nameByUserId[entry.UserId] = entry.Name
	end
	if match.State == "Ended" then
		ended = true
	end
	return match
end

function RaidMatchService.isPartyMatch(): boolean
	return currentMatch ~= nil
end

function RaidMatchService.getMatch(): Match?
	return currentMatch
end

function RaidMatchService.getMatchId(): string?
	local match = currentMatch
	return if match ~= nil then match.MatchId else nil
end

function RaidMatchService.slotOf(userId: number): number?
	return slotByUserId[userId]
end

function RaidMatchService.nameOf(userId: number): string?
	return nameByUserId[userId]
end

function RaidMatchService.roster(): { RosterEntry }
	local match = currentMatch
	return if match ~= nil then match.Roster else {}
end

function RaidMatchService.rosterSet(): { [number]: boolean }
	local set: { [number]: boolean } = {}
	for userId in slotByUserId do
		set[userId] = true
	end
	return set
end

function RaidMatchService.hasArrived(userId: number): boolean
	return arrivedOnce[userId] == true
end

function RaidMatchService.isEnded(): boolean
	return ended
end

function RaidMatchService.isStarted(): boolean
	return combatStarted
end

function RaidMatchService.setStartFailureHandler(handler: ((Player) -> boolean)?)
	startFailureHandler = handler
end

-- 처음 도착한 명단 유저가 생긴 뒤, 전원이 오거나 대기 시간이 끝날 때까지 기다립니다.
function RaidMatchService.waitForArrivals(timeoutSeconds: number)
	local match = currentMatch
	if match == nil then
		return
	end
	local deadline = os.clock() + timeoutSeconds
	while os.clock() < deadline do
		local present = 0
		for _, entry in match.Roster do
			if Players:GetPlayerByUserId(entry.UserId) ~= nil then
				present += 1
			end
		end
		if present >= #match.Roster then
			return
		end
		task.wait(0.25)
	end
end

-- 매치 오너(로딩 승인 기준)로 쓸 접속 중 명단 유저를 슬롯 순으로 고릅니다.
function RaidMatchService.pickOwner(except: Player?): Player?
	local match = currentMatch
	if match == nil then
		return nil
	end
	local sorted = table.clone(match.Roster)
	table.sort(sorted, function(a, b)
		return a.Slot < b.Slot
	end)
	for _, entry in sorted do
		local player = Players:GetPlayerByUserId(entry.UserId)
		if player ~= nil and player ~= except and player.Parent ~= nil then
			return player
		end
	end
	return nil
end

function RaidMatchService.waitForAnyRosterPlayer(timeoutSeconds: number): Player?
	local deadline = os.clock() + timeoutSeconds
	while os.clock() < deadline do
		local owner = RaidMatchService.pickOwner()
		if owner ~= nil then
			return owner
		end
		task.wait(0.5)
	end
	return nil
end

function RaidMatchService.onArrival(callback: (player: Player, firstTime: boolean) -> ())
	table.insert(arrivalListeners, callback)
end

-- 이동을 수락하기 전에 파티 이동 자격을 확인합니다. false 면 이 서버에 합류시키지 않습니다.
function RaidMatchService.setArrivalGuard(guard: ((Player) -> boolean)?)
	arrivalGuard = guard
end

function RaidMatchService.markStarted()
	local match = currentMatch
	if match == nil or combatStarted then
		return
	end
	combatStarted = true
	task.spawn(function()
		RaidPartyStore.updateMatch(match.MatchId, function(old: any)
			if typeof(old) ~= "table" or old.State == "Ended" then
				return nil
			end
			local nextValue = table.clone(old)
			nextValue.State = "Active"
			nextValue.StartedAt = now()
			return nextValue
		end)
	end)
end

-- 승리·패배·포기 모두 여기서 끝냅니다. 이후 도착은 로비 정산 경로로 보냅니다.
function RaidMatchService.markEnded(result: string)
	local match = currentMatch
	if match == nil or ended then
		return
	end
	ended = true
	task.spawn(function()
		RaidPartyStore.updateMatch(match.MatchId, function(old: any)
			if typeof(old) ~= "table" then
				return nil
			end
			local nextValue = table.clone(old)
			nextValue.State = "Ended"
			nextValue.Result = result
			nextValue.EndedAt = now()
			return nextValue
		end)
	end)
	for _, entry in match.Roster do
		updateTicket(entry.UserId, "Ended")
	end
end

local function onPlayerAdded(player: Player)
	local match = currentMatch
	if match == nil then
		return
	end
	local slot = slotByUserId[player.UserId]
	if slot == nil or #match.Roster > GamePlaceSessionRules.RaidCapacity then
		warn(`[RaidMatchService] {player.Name} 은 매치 {match.MatchId} 명단에 없습니다.`)
		sendToLobby(player, if slot == nil then "NotRoster" else "Capacity")
		return
	end
	if ended then
		local handler = startFailureHandler
		if handler ~= nil and handler(player) then
			player:SetAttribute("EntryAdmitted", false)
			return
		end
		sendToLobby(player, "MatchEnded")
		return
	end
	if now() >= match.ArrivalDeadline and arrivedOnce[player.UserId] ~= true then
		sendToLobby(player, "MatchEnded")
		return
	end
	local guard = arrivalGuard
	if guard ~= nil and guard(player) == false then
		sendToLobby(player, "LeftTransfer")
		return
	end
	local firstTime = arrivedOnce[player.UserId] ~= true
	arrivedOnce[player.UserId] = true
	player:SetAttribute("EntryAdmitted", true)
	LoadingDiagnostics.record("server", {
		Phase = "EntryChecked",
		PlayerUserId = player.UserId,
		Mode = "Raid",
		SessionId = match.MatchId,
		ServerId = game.PrivateServerId,
		Result = "Ok",
		Admit = true,
	})
	updateTicket(player.UserId, "Active")
	for _, listener in arrivalListeners do
		task.spawn(listener, player, firstTime)
	end
end

function RaidMatchService.init()
	if isInitialized then
		return
	end
	isInitialized = true
	Players.PlayerAdded:Connect(function(player: Player)
		if not resolved then
			return
		end
		onPlayerAdded(player)
	end)
end

-- resolve 이후 이미 접속해 있던 유저도 도착으로 처리합니다.
function RaidMatchService.processPresentPlayers()
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

return RaidMatchService
