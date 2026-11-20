--!strict
--[[
	LobbyTeleportService (Server)
	역할: 인게임 결과창 OK 요청을 받아 Lobby Place 로 TeleportAsync 합니다.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local GamePlaceSessionRules = require(Shared:WaitForChild("GamePlaceSessionRules"))
local LoadingDiagnostics = require(Shared:WaitForChild("LoadingDiagnostics"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
local PlaceTeleportUtil = require(ServerScriptService:WaitForChild("Services"):WaitForChild("PlaceTeleportUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local DialogueCueService = require(Services:WaitForChild("DialogueCueService"))
local InGameService = require(Services:WaitForChild("InGameService"))

local REMOTE_FOLDER_NAME = "LobbyTeleportRemotes"
local REQUEST_REMOTE_NAME = "RequestReturnToLobby"
local ELEMENT_SPAWN_FIELD = "ElementSpawnAreaId"
local RAID_SPAWN_FIELD = "RaidSpawnAreaId"
local REQUEST_COOLDOWN_SECONDS = 1

local LobbyTeleportService = {}

local isInitialized = false
local lastRequestAt: { [Player]: number } = {}
local teleportingPlayers: { [Player]: boolean } = {}
local teleportStartedAt: { [Player]: number } = {}
local initFailedAttempts: { [Player]: number } = {}
local creatingLobby: { [Player]: boolean } = {}
local requestRemote: RemoteEvent? = nil
local partyExitHandler: ((Player) -> string?)? = nil

function LobbyTeleportService.setPartyExitHandler(handler: (Player) -> string?)
	partyExitHandler = handler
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

local function resolveLobbyPlaceId(_player: Player): number?
	-- ReturnPlaceId may contain an obsolete address from an earlier raid/server build.
	-- The server configuration is the authoritative lobby, not incoming teleport data.
	local placeId = Constants.PlaceId.Lobby
	if typeof(placeId) ~= "number" or placeId <= 0 then
		return nil
	end
	return placeId
end

-- 재시도가 같은 이동 옵션을 쓰도록 빈 TeleportOptions 를 만듭니다.
local function readElementReturnAreaId(): number?
	local matchState = ReplicatedStorage:FindFirstChild("MatchState")
	local areaId = if matchState ~= nil then matchState:GetAttribute("AreaId") else nil
	if typeof(areaId) ~= "number" or areaId ~= math.floor(areaId) or areaId <= 0 then
		return nil
	end

	local area = AreaData.getArea(areaId)
	if area == nil or area.AreaType ~= Enums.AreaType.Element then
		return nil
	end

	return areaId
end

local function readRaidReturnAreaId(): number?
	local matchState = ReplicatedStorage:FindFirstChild("MatchState")
	local areaId = if matchState ~= nil then matchState:GetAttribute("AreaId") else nil
	if typeof(areaId) ~= "number" or areaId ~= math.floor(areaId) or areaId <= 0 then
		return nil
	end

	local area = AreaData.getArea(areaId)
	if area == nil or area.AreaType ~= Enums.AreaType.Raid then
		return nil
	end

	return areaId
end

local function buildLobbyTeleportOptions(player: Player): TeleportOptions
	local teleportOptions = Instance.new("TeleportOptions")
	local payload: { [string]: number } = {}
	local pendingAreaId = DialogueCueService.getPendingAreaId(player)
	if pendingAreaId ~= nil then
		payload.PendingDialogueAreaId = pendingAreaId
	end
	local elementAreaId = readElementReturnAreaId()
	if elementAreaId ~= nil then
		payload[ELEMENT_SPAWN_FIELD] = elementAreaId
	end
	local raidAreaId = readRaidReturnAreaId()
	if raidAreaId ~= nil then
		payload[RAID_SPAWN_FIELD] = raidAreaId
	end
	if next(payload) ~= nil then
		teleportOptions:SetTeleportData(payload)
	end
	return teleportOptions
end

local function notifyTeleportFailure(player: Player, err: string?)
	teleportingPlayers[player] = nil
	teleportStartedAt[player] = nil

	local remote = requestRemote
	if remote ~= nil and player.Parent ~= nil then
		local message = PlaceTeleportUtil.formatError(err)
		if string.sub(message, 1, 3) ~= "LD-" then
			message = LoadingPolicy.formatError("LD-TELEPORT", message)
		end
		remote:FireClient(player, message)
	end
end

local function teleportPlayerToLobby(player: Player, ignoreCooldown: boolean?): (boolean, string?)
	local startedAt = teleportStartedAt[player]
	if teleportingPlayers[player] == true and startedAt ~= nil and os.clock() - startedAt < 40 then
		logTeleport(player, "TeleportRejected", { Result = "in-progress" })
		return true, nil
	end

	if ignoreCooldown ~= true then
		local now = os.clock()
		local lastAt = lastRequestAt[player]
		if lastAt ~= nil and now - lastAt < REQUEST_COOLDOWN_SECONDS then
			return false, LoadingPolicy.formatError("LD-TELEPORT", "잠시 후 다시 시도해 주세요.")
		end
		lastRequestAt[player] = now
	end

	local targetPlaceId = resolveLobbyPlaceId(player)
	if targetPlaceId == nil then
		return false, LoadingPolicy.formatError("LD-TELEPORT", "Lobby Place ID 를 알 수 없습니다. Lobby Place에서 입장해 주세요.")
	end

	teleportingPlayers[player] = true
	teleportStartedAt[player] = os.clock()
	initFailedAttempts[player] = 0
	logTeleport(player, "SavingProgress")
	-- 저장이 끝나기 전에는 나가지 않는 것이 원칙이지만, Save() 가 반환하지 않으면
	-- 결과창 나가기가 로딩 화면에서 멈춥니다. 제한 시간 뒤에는 로비 이동을 진행합니다.
	local saved = false
	local saveDone = false
	task.spawn(function()
		local saveOk, saveResult = pcall(function()
			return PlayerDataService.saveNowAwait(player, 20)
		end)
		saved = saveOk and saveResult == true
		saveDone = true
	end)
	local saveDeadline = os.clock() + 25
	while not saveDone and player.Parent ~= nil and os.clock() < saveDeadline do
		task.wait(0.1)
	end
	if player.Parent == nil then
		teleportingPlayers[player] = nil
		teleportStartedAt[player] = nil
		return false, LoadingPolicy.formatError("LD-TELEPORT", "로비로 이동하기 전에 접속이 끊겼습니다.")
	end
	if not saved then
		warn(`[LobbyTeleportService] {player.Name} 저장이 확인되지 않아 로비 이동을 계속합니다.`)
		logTeleport(player, "SaveUnconfirmed")
	end

	logTeleport(player, "Teleporting", { TargetPlaceId = targetPlaceId })
	local built, options = pcall(buildLobbyTeleportOptions, player)
	if not built or typeof(options) ~= "Instance" then
		teleportingPlayers[player] = nil
		teleportStartedAt[player] = nil
		return false, LoadingPolicy.formatError("LD-TELEPORT", "로비 이동 정보를 만들지 못했습니다.")
	end
	local teleportOptions = options :: TeleportOptions
	local success, err = PlaceTeleportUtil.teleportAsync(targetPlaceId, { player }, teleportOptions)
	-- 공개 로비 서버가 하나도 없으면 새 예약 로비를 만들어 들어갑니다.
	if not success and creatingLobby[player] ~= true and GamePlaceSessionRules.destinationMissing(nil, err) then
		creatingLobby[player] = true
		warn(`[LobbyTeleportService] 열려 있는 로비가 없어 새 로비 서버를 만듭니다: {err}`)
		local created = buildLobbyTeleportOptions(player)
		created.ReservedServerId = HttpService:GenerateGUID(false)
		success, err = PlaceTeleportUtil.teleportAsync(targetPlaceId, { player }, created, 1)
		creatingLobby[player] = nil
	end
	if not success then
		teleportingPlayers[player] = nil
		teleportStartedAt[player] = nil
		warn(
			`[LobbyTeleportService] Teleport 실패 (from={game.PlaceId}, to={targetPlaceId}): {err}`
		)
		logTeleport(player, "TeleportFailed", { Result = "LD-TELEPORT", Detail = tostring(err) })
		return false, LoadingPolicy.formatError("LD-TELEPORT", PlaceTeleportUtil.formatError(err))
	end

	return true, nil
end

function LobbyTeleportService.returnToLobby(player: Player): (boolean, string?)
	return teleportPlayerToLobby(player, true)
end

function LobbyTeleportService.notifyReturnFailure(player: Player, err: string?)
	teleportStartedAt[player] = nil
	notifyTeleportFailure(player, err)
end

function LobbyTeleportService.init()
	if isInitialized then
		return
	end
	isInitialized = true
	LoadingDiagnostics.record("server", {
		Phase = "LobbyReturnConfig",
		PlaceId = game.PlaceId,
		UniverseId = game.GameId,
		Build = game.PlaceVersion,
		TargetPlaceId = Constants.PlaceId.Lobby,
	})

	requestRemote = ensureRequestRemote()

	Players.PlayerRemoving:Connect(function(player: Player)
		lastRequestAt[player] = nil
		teleportingPlayers[player] = nil
		teleportStartedAt[player] = nil
		initFailedAttempts[player] = nil
		creatingLobby[player] = nil
	end)

	TeleportService.TeleportInitFailed:Connect(function(
		player: Player,
		teleportResult: Enum.TeleportResult,
		errorMessage: string,
		placeId: number,
		teleportOptions: Instance
	)
		local lobbyPlaceId = resolveLobbyPlaceId(player)
		-- Party transfers own their destination, retry budget and deadline.
		local partyData = if teleportOptions:IsA("TeleportOptions") then teleportOptions:GetTeleportData() else nil
		if typeof(partyData) == "table" and (
			partyData.RaidTransferId ~= nil
			or partyData.RaidMatchId ~= nil
			or partyData.RaidPartyId ~= nil
			or partyData.UpdateHops ~= nil
			or partyData.RestartReturn == true
		) then
			return
		end
		-- 레이드 결과 이동은 Continuation 이 재시도합니다. 여기서 다시 보내면 LD-TELEPORT 가 겹칩니다.
		if player:GetAttribute("RaidPartyActive") == true and teleportingPlayers[player] ~= true then
			return
		end
		if lobbyPlaceId == nil or placeId ~= lobbyPlaceId then
			return
		end

		initFailedAttempts[player] = (initFailedAttempts[player] or 0) + 1
		logTeleport(player, "TeleportInitFailed", {
			TargetPlaceId = placeId,
			UniverseId = game.GameId,
			Result = teleportResult.Name,
			Detail = errorMessage,
			TeleportAttempts = initFailedAttempts[player],
		})
		if PlaceTeleportUtil.isInvalidDestination(errorMessage)
			or initFailedAttempts[player] >= GamePlaceSessionRules.MaxReturnAttempts then
			notifyTeleportFailure(player, errorMessage)
			return
		end

		local reservedId = if teleportOptions:IsA("TeleportOptions") then teleportOptions.ReservedServerId else ""
		local alreadyCreated = typeof(reservedId) == "string" and reservedId ~= ""
		if (teleportResult == Enum.TeleportResult.GameNotFound or teleportResult == Enum.TeleportResult.GameEnded)
			and not alreadyCreated
		then
			if creatingLobby[player] == true then
				return
			end
			creatingLobby[player] = true
			task.spawn(function()
				local created = buildLobbyTeleportOptions(player)
				created.ReservedServerId = HttpService:GenerateGUID(false)
				local ok, createErr = PlaceTeleportUtil.teleportAsync(placeId, { player }, created, 1)
				creatingLobby[player] = nil
				if ok then
					return
				end
				warn(`[LobbyTeleportService] {player.Name} 새 로비 서버 생성 실패: {createErr}`)
				notifyTeleportFailure(player, PlaceTeleportUtil.formatError(createErr))
			end)
			return
		end

		if teleportResult == Enum.TeleportResult.Flooded then
			task.wait(PlaceTeleportUtil.getFloodDelaySeconds())
			local ok, err = PlaceTeleportUtil.teleportAsync(placeId, { player }, teleportOptions :: TeleportOptions)
			if ok then
				return
			end

			warn(`[LobbyTeleportService] {player.Name} TeleportInitFailed 재시도 실패: {err}`)
			notifyTeleportFailure(player, PlaceTeleportUtil.formatError(err))
			return
		end

		if teleportResult == Enum.TeleportResult.Failure then
			task.wait(PlaceTeleportUtil.getRetryDelaySeconds())
			local ok, err = PlaceTeleportUtil.teleportAsync(placeId, { player }, teleportOptions :: TeleportOptions)
			if ok then
				return
			end

			warn(`[LobbyTeleportService] {player.Name} TeleportInitFailed 재시도 실패: {err}`)
			notifyTeleportFailure(player, PlaceTeleportUtil.formatError(err))
			return
		end

		warn(
			`[LobbyTeleportService] {player.Name} TeleportInitFailed ({teleportResult.Name}): {errorMessage}`
		)
		notifyTeleportFailure(player, PlaceTeleportUtil.formatError(errorMessage))
	end)

	local remote = requestRemote
	assert(remote ~= nil)

	remote.OnServerEvent:Connect(function(player: Player)
		local recorded, recordError = pcall(function()
			InGameService.noteExplicitAbandon(player)
		end)
		if not recorded then
			warn(`[Analytics] StageData 포기 기록을 건너뜁니다: {recordError}`)
		end
		local handler = partyExitHandler
		if handler ~= nil then
			local handled, outcome = pcall(handler, player)
			if not handled then
				warn(`[LobbyTeleportService] {player.Name} 파티 나가기 처리 실패: {outcome}`)
				notifyTeleportFailure(player, "파티 탈퇴 처리 중 오류가 발생했습니다. 다시 시도해 주세요.")
				return
			elseif outcome == "busy" then
				-- Never leave the result-screen loading request unanswered.
				notifyTeleportFailure(player, "파티 이동 또는 탈퇴를 처리 중입니다. 잠시 후 다시 시도해 주세요.")
				return
			end
		end
		local success, err = teleportPlayerToLobby(player)
		if success or err == nil then
			return
		end

		warn(`[LobbyTeleportService] {player.Name} Lobby Place 이동 거부: {err}`)
		if player.Parent ~= nil then
			remote:FireClient(player, err)
		end
	end)
end

return LobbyTeleportService
