--!strict
--[[
	StageTeleportService (Server)
	역할: 로비 Play 요청을 검증한 뒤 인게임 Place 로 TeleportAsync 합니다.
	      TeleportService:TeleportAsync 는 서버에서만 호출할 수 있습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Constants = require(Shared:WaitForChild("Constants"))
local StageData = require(Data:WaitForChild("StageData"))
local StageProgress = require(Shared:WaitForChild("StageProgress"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local PlaceTeleportUtil = require(Services:WaitForChild("PlaceTeleportUtil"))

local REMOTE_FOLDER_NAME = "StageTeleportRemotes"
local REQUEST_REMOTE_NAME = "RequestTeleport"
local REQUEST_COOLDOWN_SECONDS = 1

local StageTeleportService = {}

local isInitialized = false
local lastRequestAt: { [Player]: number } = {}
local teleportingPlayers: { [Player]: boolean } = {}
local requestRemote: RemoteEvent? = nil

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

local function buildTeleportOptions(stageId: number, step: number): TeleportOptions
	local teleportOptions = Instance.new("TeleportOptions")
	teleportOptions:SetTeleportData({
		StageId = stageId,
		Step = step,
		ReturnPlaceId = game.PlaceId,
	})
	return teleportOptions
end

local function notifyTeleportFailure(player: Player, err: string?)
	teleportingPlayers[player] = nil

	local remote = requestRemote
	if remote ~= nil and player.Parent ~= nil then
		remote:FireClient(player, PlaceTeleportUtil.formatError(err))
	end
end

local function teleportPlayer(player: Player, stageId: number, step: number): (boolean, string?)
	if teleportingPlayers[player] then
		return false, "이미 이동 중입니다."
	end

	local now = os.clock()
	local lastAt = lastRequestAt[player]
	if lastAt ~= nil and now - lastAt < REQUEST_COOLDOWN_SECONDS then
		return false, "잠시 후 다시 시도해 주세요."
	end
	lastRequestAt[player] = now

	if StageData.getStage(stageId) == nil then
		return false, `StageDataSheet.Id({stageId}) 를 찾지 못했습니다.`
	end

	local playerData = PlayerDataService.waitFor(player)
	if not StageProgress.canEnter(playerData, stageId, step) then
		return false, `Stage {stageId} Step {step} 은 아직 입장할 수 없습니다.`
	end

	teleportingPlayers[player] = true

	-- 이동 직전 확정 저장으로 로비 세션 잠금 충돌과 데이터 유실을 줄입니다.
	PlayerDataService.saveNow(player)

	local targetPlaceId = Constants.PlaceId.Game
	local teleportOptions = buildTeleportOptions(stageId, step)
	local success, err = PlaceTeleportUtil.teleportAsync(targetPlaceId, { player }, teleportOptions)
	if not success then
		teleportingPlayers[player] = nil
		warn(
			`[StageTeleportService] Teleport 실패 (from={game.PlaceId}, to={targetPlaceId}, stage={stageId}, step={step}): {err}`
		)
		return false, PlaceTeleportUtil.formatError(err)
	end

	return true, nil
end

function StageTeleportService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	requestRemote = ensureRequestRemote()

	Players.PlayerRemoving:Connect(function(player: Player)
		lastRequestAt[player] = nil
		teleportingPlayers[player] = nil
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

		if teleportResult == Enum.TeleportResult.Flooded then
			task.wait(PlaceTeleportUtil.getFloodDelaySeconds())
			local ok, err = PlaceTeleportUtil.teleportAsync(placeId, { player }, teleportOptions :: TeleportOptions)
			if ok then
				return
			end

			warn(`[StageTeleportService] {player.Name} TeleportInitFailed 재시도 실패: {err}`)
			notifyTeleportFailure(player, PlaceTeleportUtil.formatError(err))
			return
		end

		if teleportResult == Enum.TeleportResult.Failure then
			task.wait(PlaceTeleportUtil.getRetryDelaySeconds())
			local ok, err = PlaceTeleportUtil.teleportAsync(placeId, { player }, teleportOptions :: TeleportOptions)
			if ok then
				return
			end

			warn(`[StageTeleportService] {player.Name} TeleportInitFailed 재시도 실패: {err}`)
			notifyTeleportFailure(player, PlaceTeleportUtil.formatError(err))
			return
		end

		warn(
			`[StageTeleportService] {player.Name} TeleportInitFailed ({teleportResult.Name}): {errorMessage}`
		)
		notifyTeleportFailure(player, PlaceTeleportUtil.formatError(errorMessage))
	end)

	local remote = requestRemote
	assert(remote ~= nil)

	remote.OnServerEvent:Connect(function(player: Player, stageIdValue: unknown, stepValue: unknown)
		local stageId = readPositiveInt(stageIdValue)
		local step = readPositiveInt(stepValue)
		if stageId == nil or step == nil then
			remote:FireClient(player, "유효하지 않은 StageId 또는 Step 입니다.")
			return
		end

		local success, err = teleportPlayer(player, stageId, step)
		if success then
			return
		end

		warn(`[StageTeleportService] {player.Name} 인게임 Place 이동 거부: {err}`)
		if player.Parent ~= nil then
			remote:FireClient(player, err)
		end
	end)
end

return StageTeleportService
