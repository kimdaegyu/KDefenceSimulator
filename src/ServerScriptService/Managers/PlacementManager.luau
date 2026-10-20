--!strict
--[[
	PlacementManager
	역할: 플레이어 소환 요청만 검증·집행합니다.
	      스테이지 초기 타워/유닛 배치는 InGameService 가 담당합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local UnitData = require(Data:WaitForChild("UnitData"))
local PlacementGeometryUtil = require(Util:WaitForChild("PlacementGeometryUtil"))
local MapLayoutUtil = require(Util:WaitForChild("MapLayoutUtil"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local CostManager = require(Managers:WaitForChild("CostManager"))
local DeckManager = require(Managers:WaitForChild("DeckManager"))
local MovementService = require(Services:WaitForChild("MovementService"))
local UnitModelService = require(Services:WaitForChild("UnitModelService"))
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local InGameService = require(Services:WaitForChild("InGameService"))

export type PlacementRequestResult = {
	SpawnedUnit: UnitManager.SpawnedUnit,
	SpawnedUnits: { UnitManager.SpawnedUnit },
	RemainingEnergy: number,
}

local PlacementManager = {}

PlacementManager.PlacementCount = 0

local REMOTE_FOLDER_NAME = "PlacementRemotes"
local REQUEST_REMOTE_NAME = "RequestPlacement"
local REQUEST_COOLDOWN_SECONDS = 0.1
local SUMMON_HEIGHT = 10

local lastRequestAt: { [Player]: number } = {}
local isInitialized = false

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

function PlacementManager.init()
	PlacementManager.PlacementCount = 0
	table.clear(lastRequestAt)

	if isInitialized then
		return
	end
	isInitialized = true

	local requestRemote = ensureRequestRemote()
	requestRemote.OnServerEvent:Connect(function(
		player: Player,
		unitIdValue: unknown,
		secondValue: unknown,
		thirdValue: unknown
	)
		if typeof(unitIdValue) ~= "number" or unitIdValue ~= math.floor(unitIdValue) then
			return
		end

		local deckIndexValue = secondValue
		if typeof(secondValue) == "Vector3" then
			deckIndexValue = thirdValue
		end
		if typeof(deckIndexValue) ~= "number" or deckIndexValue ~= math.floor(deckIndexValue) then
			return
		end

		local now = os.clock()
		local previous = lastRequestAt[player]
		if previous ~= nil and now - previous < REQUEST_COOLDOWN_SECONDS then
			return
		end
		lastRequestAt[player] = now

		PlacementManager.requestPlacement(player, unitIdValue, math.floor(deckIndexValue))
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		lastRequestAt[player] = nil
	end)
end

function PlacementManager.canPlace(player: Player, unitId: number): boolean
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return false
	end
	if stats.ReqEnergy <= 0 then
		return false
	end
	if not InGameService.isPlacementAllowed() or player:GetAttribute("TeamType") ~= Enums.TeamType.Blue then
		return false
	end

	if not CostManager.canAfford(player, stats.ReqEnergy) then
		return false
	end

	return true
end

local function getBlueSummonPosition(): Vector3?
	local phase = InGameService.getActiveMapPhase()
	local summonPart = MapLayoutUtil.getTeamSummonPositionPart(phase, Enums.TeamType.Blue)
	if summonPart == nil then
		return nil
	end
	return Vector3.new(summonPart.Position.X, SUMMON_HEIGHT, summonPart.Position.Z)
end

local function markFirstUnitSummoned(player: Player)
	local data = PlayerDataService.get(player)
	if data == nil or data.Account.FirstUnitSummoned == true then
		return
	end

	PlayerDataService.update(player, function(draft)
		draft.Account.FirstUnitSummoned = true
	end)
end

function PlacementManager.requestPlacement(
	player: Player,
	unitId: number,
	deckIndex: number,
	teamType: Enums.TeamType?
): PlacementRequestResult?
	if not DeckManager.validateHandUnit(player, deckIndex, unitId) then
		return nil
	end

	if not PlacementManager.canPlace(player, unitId) then
		return nil
	end

	local placementPosition = getBlueSummonPosition()
	if placementPosition == nil or not PlacementGeometryUtil.isFinitePosition(placementPosition) then
		return nil
	end

	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return nil
	end

	if not CostManager.trySpend(player, stats.ReqEnergy) then
		return nil
	end

	local summonCount = math.max(1, math.floor(stats.SummonUnitCount))
	local spawnedUnits: { UnitManager.SpawnedUnit } = {}
	local spawnPositions = PlacementGeometryUtil.getSummonPositions(unitId, placementPosition)
	local resolvedTeamType: Enums.TeamType = teamType or Enums.TeamType.Blue
	local playerData = PlayerDataService.get(player)
	local unitLevel = if playerData ~= nil
		then TowerTierUtil.getUnitLevel(playerData, unitId)
		else Constants.Unit.DefaultLevel
	local yaw = if resolvedTeamType == Enums.TeamType.Red
		then IngameConstants.TeamYawDegrees.Red
		else IngameConstants.TeamYawDegrees.Blue

	for spawnIndex = 1, summonCount do
		PlacementManager.PlacementCount += 1
		local instanceId = UnitManager.allocateInstanceId()
		local requestedPosition = spawnPositions[spawnIndex]
		local spawnPosition = MovementService.resolveSpawnPosition(instanceId, stats.MoveType, requestedPosition)
		if spawnPosition == nil then
			break
		end

		local model = UnitModelService.createUnitModel(unitId, instanceId)
		if model == nil then
			break
		end
		UnitModelService.publishAndPlaceUnit(model, spawnPosition.X, spawnPosition.Z, yaw, stats.MoveType)

		local spawnedUnit = UnitManager.SpawnUnit({
			InstanceId = instanceId,
			UnitType = unitId,
			Position = model:GetPivot().Position,
			MoveType = stats.MoveType,
			TeamType = resolvedTeamType,
			Level = unitLevel,
			Model = model,
		})

		if spawnedUnit == nil then
			UnitModelService.destroyUnitModel(model)
			break
		end
		InGameService.assignUnitMarchGoal(spawnedUnit.Id, resolvedTeamType)
		table.insert(spawnedUnits, spawnedUnit)
	end

	if #spawnedUnits ~= summonCount then
		for _, spawnedUnit in spawnedUnits do
			UnitManager.RemoveUnit(spawnedUnit.Id)
		end
		CostManager.addEnergy(player, stats.ReqEnergy)
		return nil
	end

	DeckManager.consumeHandSlot(player, deckIndex)
	markFirstUnitSummoned(player)

	return {
		SpawnedUnit = spawnedUnits[1],
		SpawnedUnits = spawnedUnits,
		RemainingEnergy = CostManager.getCurrentEnergy(player),
	}
end

return PlacementManager
