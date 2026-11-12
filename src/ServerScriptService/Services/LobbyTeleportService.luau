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
local initFailedAttempts: { [Player]: number } = {}
local creatingLobby: { [Player]: boolean } = {}
local requestRemote: RemoteEvent? = nil
local partyExitHandler: ((Player) -> ())? = nil

function LobbyTeleportService.setPartyExitHandler(handler: (Player) -> ())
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

local function readPositiveInt(value: unknown): number?
	if typeof(value) ~= "number" or value <= 0 then
		return nil
	end

	return math.floor(value)
end

local function resolveLobbyPlaceId(player: Player): number?
	local joinData = player:GetJoinData()
	local teleportData = joinData.TeleportData
	if typeof(teleportData) == "table" then
		local incoming = (teleportData :: any) :: { [string]: unknown }
		local returnPlaceId = readPositiveInt(incoming.ReturnPlaceId)
		if returnPlaceId ~= nil then
			return returnPlaceId
		end
	end

	return Constants.PlaceId.Lobby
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
	if not LoadingPolicy.allowNewTravelRequest(teleportingPlayers[player] == true) then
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
	initFailedAttempts[player] = 0
	logTeleport(player, "SavingProgress")
	if not PlayerDataService.saveNowAwait(player) then
		teleportingPlayers[player] = nil
		return false, LoadingPolicy.formatError("LD-SAVE", "데이터 저장에 실패했습니다.")
	end

	logTeleport(player, "Teleporting", { TargetPlaceId = targetPlaceId })
	local options = buildLobbyTeleportOptions(player)
	local success, err = PlaceTeleportUtil.teleportAsync(targetPlaceId, { player }, options)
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

function LobbyTeleportService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	requestRemote = ensureRequestRemote()

	Players.PlayerRemoving:Connect(function(player: Player)
		lastRequestAt[player] = nil
		teleportingPlayers[player] = nil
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
		if typeof(partyData) == "table" and (partyData.RaidTransferId ~= nil or partyData.UpdateHops ~= nil or partyData.RestartReturn == true) then
			return
		end
		if lobbyPlaceId == nil or placeId ~= lobbyPlaceId then
			return
		end

		initFailedAttempts[player] = (initFailedAttempts[player] or 0) + 1
		logTeleport(player, "TeleportInitFailed", {
			Result = teleportResult.Name,
			Detail = errorMessage,
			TeleportAttempts = initFailedAttempts[player],
		})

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
		if handler ~= nil then handler(player); return end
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
