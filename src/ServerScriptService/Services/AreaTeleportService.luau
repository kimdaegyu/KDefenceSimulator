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

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local DialogueCueService = require(Services:WaitForChild("DialogueCueService"))
local PlaceTeleportUtil = require(Services:WaitForChild("PlaceTeleportUtil"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))

local REMOTE_FOLDER_NAME = "AreaTeleportRemotes"
local REQUEST_REMOTE_NAME = "RequestTeleport"
local REQUEST_COOLDOWN_SECONDS = 1

local AreaTeleportService = {}

local isInitialized = false
local lastRequestAt: { [Player]: number } = {}
local teleportingPlayers: { [Player]: boolean } = {}
local initFailedAttempts: { [Player]: number } = {}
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

local function teleportPlayer(player: Player, areaId: number, stage: number): (boolean, string?)
	if not LoadingPolicy.allowNewTravelRequest(teleportingPlayers[player] == true) then
		logTeleport(player, "TeleportRejected", { Result = "in-progress" })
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
	-- 인게임에서 다시 인게임으로 갈 때는 지금 서버에 남기지 않고 빈 서버를 엽니다.
	-- 그 서버에서 타워와 유닛을 처음부터 다시 만듭니다.
	if game.PlaceId == targetPlaceId then
		local reservedOk, accessCode = pcall(function()
			return TeleportService:ReserveServer(targetPlaceId)
		end)
		if not reservedOk or typeof(accessCode) ~= "string" or accessCode == "" then
			teleportingPlayers[player] = nil
			return false, LoadingPolicy.formatError("LD-TELEPORT", "새 Game Place 서버를 만들지 못했습니다.")
		end
		teleportOptions.ReservedServerAccessCode = accessCode
	end
	operationReason = OperationConfigService.combatBlockReason(player, areaId, stage)
	if operationReason ~= nil then
		teleportingPlayers[player] = nil
		return false, OperationConfigService.travelMessage(operationReason)
	end
	logTeleport(player, "Teleporting", { TargetPlaceId = targetPlaceId, AreaId = areaId, Stage = stage })
	local success, err = PlaceTeleportUtil.teleportAsync(targetPlaceId, { player }, teleportOptions)
	if not success then
		teleportingPlayers[player] = nil
		if testNonce ~= nil then
			require(script.Parent.AdminTestSessionService).restoreTeleport(player)
		end
		warn(
			`[AreaTeleportService] Teleport 실패 (from={game.PlaceId}, to={targetPlaceId}, area={areaId}, stage={stage}): {err}`
		)
		logTeleport(player, "TeleportFailed", { Result = "LD-TELEPORT", Detail = tostring(err) })
		return false, LoadingPolicy.formatError("LD-TELEPORT", PlaceTeleportUtil.formatError(err))
	end

	return true, nil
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
	end)

	TeleportService.TeleportInitFailed:Connect(function(
		player: Player,
		teleportResult: Enum.TeleportResult,
		errorMessage: string,
		placeId: number,
		teleportOptions: Instance
	)
		if placeId ~= Constants.PlaceId.Game then
			return
		end
		-- 레이드 파티 출발 이동은 RaidPartyService 가 같은 매치로 재시도합니다.
		local partyTeleport = false
		pcall(function()
			local data = (teleportOptions :: TeleportOptions):GetTeleportData()
			partyTeleport = typeof(data) == "table" and typeof((data :: any).RaidMatchId) == "string"
		end)
		if partyTeleport then
			return
		end

		initFailedAttempts[player] = (initFailedAttempts[player] or 0) + 1
		logTeleport(player, "TeleportInitFailed", {
			Result = teleportResult.Name,
			Detail = errorMessage,
			TeleportAttempts = initFailedAttempts[player],
		})

		if teleportResult == Enum.TeleportResult.Flooded then
			task.wait(PlaceTeleportUtil.getFloodDelaySeconds())
			local ok, err = PlaceTeleportUtil.teleportAsync(placeId, { player }, teleportOptions :: TeleportOptions)
			if ok then
				return
			end

			warn(`[AreaTeleportService] {player.Name} TeleportInitFailed 재시도 실패: {err}`)
			notifyTeleportFailure(player, PlaceTeleportUtil.formatError(err))
			return
		end

		if teleportResult == Enum.TeleportResult.Failure then
			task.wait(PlaceTeleportUtil.getRetryDelaySeconds())
			local ok, err = PlaceTeleportUtil.teleportAsync(placeId, { player }, teleportOptions :: TeleportOptions)
			if ok then
				return
			end

			warn(`[AreaTeleportService] {player.Name} TeleportInitFailed 재시도 실패: {err}`)
			notifyTeleportFailure(player, PlaceTeleportUtil.formatError(err))
			return
		end

		warn(
			`[AreaTeleportService] {player.Name} TeleportInitFailed ({teleportResult.Name}): {errorMessage}`
		)
		notifyTeleportFailure(player, PlaceTeleportUtil.formatError(errorMessage))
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
