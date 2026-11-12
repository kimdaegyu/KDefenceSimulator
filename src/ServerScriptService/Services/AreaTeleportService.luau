--!strict
--[[
	AreaTeleportService (Server)
	역할: 로비 Play 요청을 검증한 뒤 인게임 Place 로 TeleportAsync 합니다.
	      TeleportService:TeleportAsync 는 서버에서만 호출할 수 있습니다.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Constants = require(Shared:WaitForChild("Constants"))
local LoadingDiagnostics = require(Shared:WaitForChild("LoadingDiagnostics"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local AreaData = require(Data:WaitForChild("AreaData"))
local Enums = require(Shared:WaitForChild("Enums"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local DeckRules = require(Shared:WaitForChild("Util"):WaitForChild("DeckRules"))
local GamePlaceSessionRules = require(Shared:WaitForChild("GamePlaceSessionRules"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local DialogueCueService = require(Services:WaitForChild("DialogueCueService"))
local PlaceTeleportUtil = require(Services:WaitForChild("PlaceTeleportUtil"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))
local GamePlaceSessionStore = require(Services:WaitForChild("GamePlaceSessionStore"))

local REMOTE_FOLDER_NAME = "AreaTeleportRemotes"
local REQUEST_REMOTE_NAME = "RequestTeleport"
local REQUEST_COOLDOWN_SECONDS = 1

local AreaTeleportService = {}

type Travel = {
	SessionId: string,
	Options: TeleportOptions,
	Attempts: number,
	Pending: boolean,
	AreaId: number,
	Stage: number,
	AreaType: string,
	ServerId: string,
	TestNonce: string?,
}

local isInitialized = false
local lastRequestAt: { [Player]: number } = {}
local teleportingPlayers: { [Player]: boolean } = {}
local initFailedAttempts: { [Player]: number } = {}
local travels: { [Player]: Travel } = {}
local requestRemote: RemoteEvent? = nil
-- 로비에서 RaidPartyService 가 등록합니다. 오류 토큰을 돌려주면 개인 입장을 막습니다.
local entryGuard: ((Player, number) -> string?)? = nil

function AreaTeleportService.setEntryGuard(guard: ((Player, number) -> string?)?)
	entryGuard = guard
end

local function logTeleport(player: Player, phase: string, extra: { [string]: any }?)
	local fields: { [string]: any } = {
		Phase = phase,
		PlaceId = game.PlaceId,
		JobId = game.JobId,
		Build = game.PlaceVersion,
		PlayerUserId = player.UserId,
		TeleportAttempts = initFailedAttempts[player] or 0,
	}
	if extra ~= nil then
		for key, value in extra do
			fields[key] = value
		end
	end
	LoadingDiagnostics.record("server", fields)
end

local function ensureRequestRemote(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = REMOTE_FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder:IsA("Folder"), `{REMOTE_FOLDER_NAME} must be a Folder`)

	local existing = folder:FindFirstChild(REQUEST_REMOTE_NAME)
	if existing ~= nil then
		assert(existing:IsA("RemoteEvent"), `{REQUEST_REMOTE_NAME} must be a RemoteEvent`)
		return existing
	end

	local remote = Instance.new("RemoteEvent")
	remote.Name = REQUEST_REMOTE_NAME
	remote.Parent = folder
	return remote
end

local function readPositiveInt(value: unknown): number?
	if typeof(value) ~= "number" or value <= 0 then
		return nil
	end

	return math.floor(value)
end

local function resolveReturnPlaceId(player: Player): number
	local joinData = player:GetJoinData()
	local teleportData = joinData.TeleportData
	if typeof(teleportData) == "table" then
		local incoming = (teleportData :: any) :: { [string]: unknown }
		local returnPlaceId = readPositiveInt(incoming.ReturnPlaceId)
		if returnPlaceId ~= nil then
			return returnPlaceId
		end
	end

	if game.PlaceId == Constants.PlaceId.Game then
		return Constants.PlaceId.Lobby
	end

	return game.PlaceId
end

local function buildTeleportOptions(player: Player, areaId: number, stage: number): TeleportOptions
	local teleportOptions = Instance.new("TeleportOptions")
	local payload: { [string]: any } = {
		AreaId = areaId,
		Stage = stage,
		ReturnPlaceId = resolveReturnPlaceId(player),
		LoadingEntryId = HttpService:GenerateGUID(false),
	}
	local pendingAreaId = DialogueCueService.getPendingAreaId(player)
	if pendingAreaId ~= nil then
		payload.PendingDialogueAreaId = pendingAreaId
	end
	teleportOptions:SetTeleportData(payload)
	return teleportOptions
end

local function notifyTeleportFailure(player: Player, err: string?)
	teleportingPlayers[player] = nil
	travels[player] = nil
	if PlayerDataService.isTestProfile(player) then
		require(script.Parent.AdminTestSessionService).restoreTeleport(player)
	end

	local remote = requestRemote
	if remote ~= nil and player.Parent ~= nil then
		local message = PlaceTeleportUtil.formatError(err)
		if string.sub(message, 1, 3) ~= "LD-" then
			message = LoadingPolicy.formatError("LD-TELEPORT", message)
		end
		remote:FireClient(player, message)
	end
end

local function applyRoute(options: TeleportOptions, record: { [string]: any }): boolean
	local route = GamePlaceSessionRules.routeOf(record)
	if route == nil then
		return false
	end
	if route.Field == "ReservedServerId" then
		options.ReservedServerId = route.Value
		return true
	end
	options.ReservedServerAccessCode = route.Value
	return true
end

local function endUnusedSession(sessionId: string)
	task.spawn(function()
		GamePlaceSessionStore.updateSession(sessionId, function(old: any)
			if not GamePlaceSessionRules.mayRetire(old) then
				return nil
			end
			local nextValue = table.clone(old)
			nextValue.State = "Ended"
			return nextValue
		end)
	end)
end

local function queueRetry(player: Player, travel: Travel, delaySeconds: number)
	local action, nextState = GamePlaceSessionRules.failTravel({
		Attempts = travel.Attempts,
		Pending = travel.Pending,
	}, GamePlaceSessionRules.MaxTravelAttempts)
	travel.Attempts = nextState.Attempts
	travel.Pending = nextState.Pending
	if action == "ignore" then
		return
	end
	if action == "giveup" then
		logTeleport(player, "TeleportFailed", {
			Result = "LD-TELEPORT",
			SessionId = travel.SessionId,
			ServerId = travel.ServerId,
			Mode = travel.AreaType,
			TeleportAttempts = travel.Attempts,
		})
		if player.Parent ~= nil then
			endUnusedSession(travel.SessionId)
			notifyTeleportFailure(player, LoadingPolicy.formatError("LD-TELEPORT", "이동에 실패했습니다."))
		end
		return
	end
	logTeleport(player, "TeleportRetry", {
		SessionId = travel.SessionId,
		ServerId = travel.ServerId,
		Mode = travel.AreaType,
		TeleportAttempts = travel.Attempts,
		TargetPlaceId = Constants.PlaceId.Game,
	})
	task.delay(delaySeconds, function()
		if travels[player] ~= travel or player.Parent == nil then
			return
		end
		local ok, err = PlaceTeleportUtil.teleportAsync(Constants.PlaceId.Game, { player }, travel.Options, 1)
		travel.Pending = false
		if ok then
			logTeleport(player, "TeleportRetryResult", {
				Result = "ok",
				SessionId = travel.SessionId,
				ServerId = travel.ServerId,
				TeleportAttempts = travel.Attempts,
			})
			return
		end
		warn(`[AreaTeleportService] {player.Name} 같은 목적지 재시도 실패: {err}`)
		queueRetry(player, travel, PlaceTeleportUtil.getRetryDelaySeconds())
	end)
end

local function teleportPlayer(player: Player, areaId: number, stage: number): (boolean, string?)
	if not LoadingPolicy.allowNewTravelRequest(teleportingPlayers[player] == true) then
		local current = travels[player]
		logTeleport(player, "TeleportRejected", {
			Result = "in-progress",
			SessionId = if current ~= nil then current.SessionId else "",
			ServerId = if current ~= nil then current.ServerId else "",
		})
		return true, nil
	end

	local now = os.clock()
	local lastAt = lastRequestAt[player]
	if lastAt ~= nil and now - lastAt < REQUEST_COOLDOWN_SECONDS then
		return false, LoadingPolicy.formatError("LD-TELEPORT", "잠시 후 다시 시도해 주세요.")
	end
	lastRequestAt[player] = now
	teleportingPlayers[player] = true
	initFailedAttempts[player] = 0
	local ServerUpdateService = require(script.Parent.ServerUpdateService)
	if ServerUpdateService.isDraining() then
		teleportingPlayers[player] = nil
		return false, LoadingPolicy.formatError("LD-TELEPORT", "서버를 최신 버전으로 옮기는 중이라 지금은 입장할 수 없습니다.")
	end
	logTeleport(player, "TeleportRequested", { AreaId = areaId, Stage = stage })

	local area = AreaData.getArea(areaId)
	if area == nil then
		teleportingPlayers[player] = nil
		return false, LoadingPolicy.formatError("LD-AREA", `AreaDataSheet.Id({areaId}) 를 찾지 못했습니다.`)
	end
	-- 레이드는 파티 대기실 출발로만 갑니다. Game Place 결과 화면의 재도전도 막습니다.
	if area.AreaType == Enums.AreaType.Raid then
		teleportingPlayers[player] = nil
		return false, LoadingPolicy.formatError("LD-PARTY", "레이드는 파티 대기실에서 출발해야 합니다.")
	end
	local guard = entryGuard
	if guard ~= nil then
		local blocked = guard(player, areaId)
		if blocked ~= nil then
			teleportingPlayers[player] = nil
			return false, blocked
		end
	end
	OperationConfigService.awaitSettled()
	local operationReason = OperationConfigService.combatBlockReason(player, areaId, stage)
	if operationReason ~= nil then
		teleportingPlayers[player] = nil
		return false, OperationConfigService.travelMessage(operationReason)
	end

	local playerData = PlayerDataService.waitFor(player)
	if player.Parent == nil then
		teleportingPlayers[player] = nil
		return true, nil
	end
	if playerData == nil then
		teleportingPlayers[player] = nil
		return false, LoadingPolicy.formatError("LD-DATA", "유저 데이터를 불러오지 못했습니다.")
	end
	operationReason = OperationConfigService.combatBlockReason(player, areaId, stage)
	if operationReason ~= nil then
		teleportingPlayers[player] = nil
		return false, OperationConfigService.travelMessage(operationReason)
	end
	if not AreaProgress.canEnter(playerData, areaId, stage) then
		teleportingPlayers[player] = nil
		return false, LoadingPolicy.formatError("LD-AREA", `Area {areaId} Stage {stage} 은 아직 입장할 수 없습니다.`)
	end
	if not DeckRules.allowsEntry(playerData, areaId) then
		teleportingPlayers[player] = nil
		local required, equipped = DeckRules.entryCounts(playerData, areaId)
		return false, DeckRules.entryBlockToken(required, equipped)
	end

	-- 이동 직전 확정 저장으로 로비 세션 잠금 충돌과 데이터 유실을 줄입니다.
	-- 이미 저장 중이면 끝난 뒤 최신 캐시를 다시 쓰고, 실패하면 이동하지 않습니다.
	logTeleport(player, "SavingProgress")
	if not PlayerDataService.saveNowAwait(player) then
		teleportingPlayers[player] = nil
		return false, LoadingPolicy.formatError("LD-SAVE", "데이터 저장에 실패했습니다.")
	end
	operationReason = OperationConfigService.combatBlockReason(player, areaId, stage)
	if operationReason ~= nil then
		teleportingPlayers[player] = nil
		return false, OperationConfigService.travelMessage(operationReason)
	end

	local targetPlaceId = Constants.PlaceId.Game
	local testNonce = nil
	if PlayerDataService.isTestProfile(player) then
		testNonce = require(script.Parent.AdminTestSessionService).prepareTeleport(player)
		if testNonce == nil then
			require(script.Parent.AdminTestSessionService).restoreTeleport(player)
			teleportingPlayers[player] = nil
			return false, LoadingPolicy.formatError("LD-SAVE", "테스트 프로필을 넘기지 못했습니다.")
		end
	end
	local teleportOptions = buildTeleportOptions(player, areaId, stage)
	if testNonce ~= nil then
		local data = teleportOptions:GetTeleportData()
		if typeof(data) == "table" then
			(data :: any).AdminTestNonce = testNonce
			teleportOptions:SetTeleportData(data)
		end
	end
	-- 로비와 Game Place 모두 이 플레이만의 예약 서버로 보냅니다. 공개 서버로는 보내지 않습니다.
	local sessionId = HttpService:GenerateGUID(false)
	local serverId = HttpService:GenerateGUID(false)
	local session = GamePlaceSessionRules.createPersonal({
		SessionId = sessionId,
		ServerId = serverId,
		UserId = player.UserId,
		AreaId = areaId,
		Stage = stage,
		AreaType = area.AreaType,
		PlaceId = targetPlaceId,
		Now = TimeUtil.getCurrentUnixTime(),
	})
	if session == nil or not applyRoute(teleportOptions, session) then
		teleportingPlayers[player] = nil
		if testNonce ~= nil then
			require(script.Parent.AdminTestSessionService).restoreTeleport(player)
		end
		return false, LoadingPolicy.formatError("LD-TELEPORT", "새 Game Place 서버를 만들지 못했습니다.")
	end
	local stamped = teleportOptions:GetTeleportData()
	if typeof(stamped) == "table" then
		(stamped :: any).GameSessionId = sessionId
		teleportOptions:SetTeleportData(stamped)
	end
	local saved = GamePlaceSessionStore.putSession(session)
	local indexed = saved and GamePlaceSessionStore.setServerSession(serverId, sessionId)
	if not saved or not indexed then
		if saved then
			endUnusedSession(sessionId)
		end
		teleportingPlayers[player] = nil
		if testNonce ~= nil then
			require(script.Parent.AdminTestSessionService).restoreTeleport(player)
		end
		logTeleport(player, "TeleportFailed", {
			Result = "LD-ENTRY",
			SessionId = sessionId,
			Mode = area.AreaType,
		})
		return false, LoadingPolicy.formatError("LD-ENTRY", "입장 기록을 저장하지 못했습니다.")
	end
	operationReason = OperationConfigService.combatBlockReason(player, areaId, stage)
	if operationReason ~= nil then
		endUnusedSession(sessionId)
		teleportingPlayers[player] = nil
		if testNonce ~= nil then
			require(script.Parent.AdminTestSessionService).restoreTeleport(player)
		end
		return false, OperationConfigService.travelMessage(operationReason)
	end
	local travel: Travel = {
		SessionId = sessionId,
		Options = teleportOptions,
		Attempts = 1,
		Pending = true,
		AreaId = areaId,
		Stage = stage,
		AreaType = area.AreaType,
		ServerId = serverId,
		TestNonce = testNonce,
	}
	travels[player] = travel
	logTeleport(player, "Teleporting", {
		TargetPlaceId = targetPlaceId,
		AreaId = areaId,
		Stage = stage,
		SessionId = sessionId,
		ServerId = serverId,
		Mode = area.AreaType,
		TeleportAttempts = 1,
	})
	local success, err = PlaceTeleportUtil.teleportAsync(targetPlaceId, { player }, teleportOptions, 1)
	if travels[player] ~= travel then
		return true, nil
	end
	travel.Pending = false
	if not success then
		warn(
			`[AreaTeleportService] Teleport 실패 (from={game.PlaceId}, to={targetPlaceId}, area={areaId}, stage={stage}): {err}`
		)
		logTeleport(player, "TeleportFailed", {
			Result = "LD-TELEPORT",
			Detail = tostring(err),
			SessionId = sessionId,
			ServerId = serverId,
			Mode = area.AreaType,
			TeleportAttempts = travel.Attempts,
		})
		queueRetry(player, travel, PlaceTeleportUtil.getRetryDelaySeconds())
	end

	return true, nil
end

export type PersonalReservation = {
	SessionId: string,
	ServerId: string,
	Options: TeleportOptions,
}

-- 업데이트 이동 전용. 클라이언트가 호출하는 RequestTeleport 와는 연결하지 않습니다.
-- TeleportAsync 는 호출하지 않습니다. 실패하면 retireUnusedSession 으로 기록을 닫습니다.
function AreaTeleportService.reservePersonalMove(
	player: Player,
	areaId: number,
	stage: number,
	extra: { [string]: any }?
): (boolean, string?, PersonalReservation?)
	local area = AreaData.getArea(areaId)
	if area == nil or not GamePlaceSessionRules.isPersonalAreaType(area.AreaType) then
		return false, LoadingPolicy.formatError("LD-AREA", "개인전 지역을 확인하지 못했습니다."), nil
	end
	local teleportOptions = buildTeleportOptions(player, areaId, stage)
	local sessionId = HttpService:GenerateGUID(false)
	local serverId = HttpService:GenerateGUID(false)
	local session = GamePlaceSessionRules.createPersonal({
		SessionId = sessionId,
		ServerId = serverId,
		UserId = player.UserId,
		AreaId = areaId,
		Stage = stage,
		AreaType = area.AreaType,
		PlaceId = Constants.PlaceId.Game,
		Now = TimeUtil.getCurrentUnixTime(),
	})
	if session == nil or not applyRoute(teleportOptions, session) then
		return false, LoadingPolicy.formatError("LD-TELEPORT", "새 Game Place 서버를 만들지 못했습니다."), nil
	end
	local stamped = teleportOptions:GetTeleportData()
	if typeof(stamped) == "table" then
		local payload = stamped :: any
		payload.GameSessionId = sessionId
		if extra ~= nil then
			for key, value in extra do
				payload[key] = value
			end
		end
		teleportOptions:SetTeleportData(payload)
	end
	local saved = GamePlaceSessionStore.putSession(session)
	local indexed = saved and GamePlaceSessionStore.setServerSession(serverId, sessionId)
	if not saved or not indexed then
		if saved then
			endUnusedSession(sessionId)
		end
		return false, LoadingPolicy.formatError("LD-ENTRY", "입장 기록을 저장하지 못했습니다."), nil
	end
	logTeleport(player, "UpdateReserved", {
		AreaId = areaId,
		Stage = stage,
		SessionId = sessionId,
		ServerId = serverId,
		Mode = area.AreaType,
	})
	return true, nil, {
		SessionId = sessionId,
		ServerId = serverId,
		Options = teleportOptions,
	}
end

function AreaTeleportService.retireUnusedSession(sessionId: string)
	endUnusedSession(sessionId)
end

function AreaTeleportService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	requestRemote = ensureRequestRemote()

	Players.PlayerRemoving:Connect(function(player: Player)
		lastRequestAt[player] = nil
		teleportingPlayers[player] = nil
		initFailedAttempts[player] = nil
		-- 세션 기록은 지우지 않습니다. 이동이 이미 시작된 유저의 도착을 막지 않기 위해서입니다.
		travels[player] = nil
	end)

	TeleportService.TeleportInitFailed:Connect(function(
		player: Player,
		teleportResult: Enum.TeleportResult,
		errorMessage: string,
		placeId: number,
		_teleportOptions: Instance
	)
		if placeId ~= Constants.PlaceId.Game then
			return
		end
		-- 레이드 파티 출발 이동은 RaidPartyService 가 같은 매치로 재시도합니다.
		local travel = travels[player]
		if travel == nil then
			return
		end
		local data = travel.Options:GetTeleportData()
		if typeof(data) == "table" and typeof((data :: any).RaidMatchId) == "string" then
			return
		end

		initFailedAttempts[player] = travel.Attempts
		logTeleport(player, "TeleportInitFailed", {
			Result = teleportResult.Name,
			Detail = errorMessage,
			SessionId = travel.SessionId,
			ServerId = travel.ServerId,
			Mode = travel.AreaType,
			TeleportAttempts = travel.Attempts,
		})

		if teleportResult == Enum.TeleportResult.Flooded then
			queueRetry(player, travel, PlaceTeleportUtil.getFloodDelaySeconds())
			return
		end
		if teleportResult == Enum.TeleportResult.Failure then
			queueRetry(player, travel, PlaceTeleportUtil.getRetryDelaySeconds())
			return
		end

		warn(
			`[AreaTeleportService] {player.Name} TeleportInitFailed ({teleportResult.Name}): {errorMessage}`
		)
		travel.Attempts = GamePlaceSessionRules.MaxTravelAttempts
		travel.Pending = false
		queueRetry(player, travel, 0)
	end)

	local remote = requestRemote
	assert(remote ~= nil)

	remote.OnServerEvent:Connect(function(player: Player, areaIdValue: unknown, stageValue: unknown)
		local areaId = readPositiveInt(areaIdValue)
		local stage = readPositiveInt(stageValue)
		if areaId == nil or stage == nil then
			remote:FireClient(player, LoadingPolicy.formatError("LD-TELEPORT", "유효하지 않은 AreaId 또는 Stage 입니다."))
			return
		end

		local success, err = teleportPlayer(player, areaId, stage)
		if success or err == nil then
			return
		end

		warn(`[AreaTeleportService] {player.Name} 인게임 Place 이동 거부: {err}`)
		if player.Parent ~= nil then
			remote:FireClient(player, err)
		end
	end)
end

return AreaTeleportService
