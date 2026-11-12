--!strict
--[[
	GamePlaceAdmissionService (Server, Game Place)
	역할: 전투를 시작하기 전에 예약 서버와 입장 기록을 확인합니다.
	      확인되지 않은 유저는 전투에 넣지 않고, 이유를 알린 뒤 로비로 보냅니다.
	      로비 복귀가 실패하면 제한된 횟수 뒤 연결을 끊습니다. Game Place 로 다시 보내지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local GamePlaceSessionRules = require(Shared:WaitForChild("GamePlaceSessionRules"))
local LoadingDiagnostics = require(Shared:WaitForChild("LoadingDiagnostics"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local GamePlaceSessionStore = require(Services:WaitForChild("GamePlaceSessionStore"))
local PlaceTeleportUtil = require(Services:WaitForChild("PlaceTeleportUtil"))
local TeamService = require(Services:WaitForChild("TeamService"))

local LOOKUP_ATTEMPTS = 5
local RETURN_DELAY_SECONDS = 1

local GamePlaceAdmissionService = {}

local returnAttempts: { [number]: number } = {}
local returning: { [Player]: boolean } = {}

local function logAdmission(userId: number, phase: string, extra: { [string]: any }?)
	local fields: { [string]: any } = {
		Phase = phase,
		PlaceId = game.PlaceId,
		ServerId = game.PrivateServerId,
		PlayerUserId = userId,
	}
	if extra ~= nil then
		for key, value in extra do
			fields[key] = value
		end
	end
	LoadingDiagnostics.record("server", fields)
end

local function hintedSessionId(player: Player): string?
	local ok, joinData = pcall(function()
		return player:GetJoinData()
	end)
	if not ok or typeof(joinData) ~= "table" then
		return nil
	end
	local data = (joinData :: any).TeleportData
	if typeof(data) ~= "table" or typeof(data.GameSessionId) ~= "string" or data.GameSessionId == "" then
		return nil
	end
	return data.GameSessionId
end

function GamePlaceAdmissionService.hintedSessionId(player: Player): string?
	return hintedSessionId(player)
end

-- 저장소 오류와 기록 없음은 구분합니다. 오류면 전투를 시작하지 않습니다.
function GamePlaceAdmissionService.loadPersonal(privateServerId: string, hint: string?): (string, any)
	if privateServerId == "" then
		return "Missing", nil
	end
	local sawStoreError = false
	for _ = 1, LOOKUP_ATTEMPTS do
		local indexOk, sessionId = GamePlaceSessionStore.getServerSession(privateServerId)
		if not indexOk then
			sawStoreError = true
			task.wait(1)
			continue
		end
		local key = sessionId or hint
		if key == nil then
			return "Missing", nil
		end
		local readOk, record = GamePlaceSessionStore.getSession(key)
		if not readOk then
			sawStoreError = true
			task.wait(1)
			continue
		end
		if record == nil then
			return "Missing", nil
		end
		return "Ok", record
	end
	return if sawStoreError then "Store" else "Missing", nil
end

local function showRejection(player: Player, reason: string)
	local code, message = GamePlaceSessionRules.playerMessage(reason)
	pcall(function()
		player:SetAttribute("EntryRejectCode", code)
		player:SetAttribute("EntryRejectMessage", message)
	end)
end

function GamePlaceAdmissionService.reject(player: Player, reason: string, mode: string?)
	if returning[player] then
		return
	end
	returning[player] = true
	player:SetAttribute("EntryAdmitted", false)
	pcall(function()
		TeamService.removePlayer(player)
	end)
	local code, message = GamePlaceSessionRules.playerMessage(reason)
	logAdmission(player.UserId, "EntryRejected", {
		Result = reason,
		Detail = code,
		Mode = mode or "Personal",
	})
	warn(`[GamePlaceAdmission] {player.Name} 입장 거부 ({reason})`)
	task.spawn(function()
		showRejection(player, reason)
		while player.Parent ~= nil do
			local attempts = returnAttempts[player.UserId] or 0
			local action = GamePlaceSessionRules.returnAction(attempts, GamePlaceSessionRules.MaxReturnAttempts, reason)
			if action == "Stop" then
				logAdmission(player.UserId, "EntryRejectStop", { Result = reason, TeleportAttempts = attempts })
				return
			end
			if action == "Kick" then
				player:Kick(message)
				logAdmission(player.UserId, "EntryRejectKick", { Result = reason, TeleportAttempts = attempts })
				return
			end
			returnAttempts[player.UserId] = attempts + 1
			local options = Instance.new("TeleportOptions")
			options:SetTeleportData({ EntryNotice = code })
			local ok, err = PlaceTeleportUtil.teleportAsync(Constants.PlaceId.Lobby, { player }, options, 1)
			if ok or player.Parent == nil then
				return
			end
			warn(`[GamePlaceAdmission] {player.Name} 로비 복귀 실패: {err}`)
			task.wait(RETURN_DELAY_SECONDS)
		end
	end)
end

export type PersonalAdmission = {
	Ok: boolean,
	Reason: string,
	Owner: Player?,
	Record: any,
}

-- 허용된 소유자가 올 때까지 기다리고, 그 전에 온 다른 유저는 전투 없이 돌려보냅니다.
function GamePlaceAdmissionService.waitForPersonal(timeoutSeconds: number): PersonalAdmission
	local deadline = os.clock() + timeoutSeconds
	local hint = nil
	for _, player in Players:GetPlayers() do
		hint = hintedSessionId(player)
		if hint ~= nil then
			break
		end
	end
	local status, record = GamePlaceAdmissionService.loadPersonal(game.PrivateServerId, hint)
	while record == nil and status == "Store" and os.clock() < deadline do
		task.wait(1)
		status, record = GamePlaceAdmissionService.loadPersonal(game.PrivateServerId, hint)
	end
	if typeof(record) ~= "table" then
		logAdmission(0, "EntryLookup", { Result = status, ServerId = game.PrivateServerId })
		return { Ok = false, Reason = status, Owner = nil, Record = nil }
	end
	local allowed = record.AllowedUserIds
	local ownerId = if typeof(allowed) == "table" then allowed[1] else nil
	if typeof(ownerId) ~= "number" then
		return { Ok = false, Reason = "Tampered", Owner = nil, Record = record }
	end
	while os.clock() < deadline do
		for _, player in Players:GetPlayers() do
			if player.UserId ~= ownerId then
				GamePlaceAdmissionService.reject(player, "NotAllowed")
			end
		end
		local owner = Players:GetPlayerByUserId(ownerId)
		if owner ~= nil and owner.Parent ~= nil then
			local decision = GamePlaceSessionRules.evaluate({
				Record = record,
				UserId = owner.UserId,
				PlaceId = game.PlaceId,
				PrivateServerId = game.PrivateServerId,
				PrivateServerOwnerId = game.PrivateServerOwnerId,
				Now = TimeUtil.getCurrentUnixTime(),
				AlreadyArrived = false,
				CombatStarted = false,
			})
			logAdmission(owner.UserId, "EntryChecked", {
				Result = decision.Reason,
				Mode = "Personal",
				SessionId = if typeof(record.SessionId) == "string" then record.SessionId else "",
				AreaId = record.AreaId,
				Stage = record.Stage,
				Admit = decision.Admit,
			})
			if not decision.Admit or not decision.StartCombat then
				GamePlaceAdmissionService.reject(owner, decision.Reason)
				return { Ok = false, Reason = decision.Reason, Owner = nil, Record = record }
			end
			return { Ok = true, Reason = "Ok", Owner = owner, Record = record }
		end
		task.wait(0.5)
	end
	return { Ok = false, Reason = "Expired", Owner = nil, Record = record }
end

function GamePlaceAdmissionService.rejectPresent(reason: string)
	for _, player in Players:GetPlayers() do
		GamePlaceAdmissionService.reject(player, reason)
	end
	Players.PlayerAdded:Connect(function(player)
		GamePlaceAdmissionService.reject(player, reason)
	end)
end

function GamePlaceAdmissionService.markPersonalArrived(sessionId: string, userId: number)
	task.spawn(function()
		GamePlaceSessionStore.updateSession(sessionId, function(old: any)
			if typeof(old) ~= "table" or old.SessionId ~= sessionId then
				return nil
			end
			return GamePlaceSessionRules.noteArrival(old, userId)
		end)
	end)
end

function GamePlaceAdmissionService.formatReject(reason: string): string
	local code, message = GamePlaceSessionRules.playerMessage(reason)
	return LoadingPolicy.formatError(code, message)
end

return GamePlaceAdmissionService
