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
local RaidDeck = require(Shared:WaitForChild("RaidDeck"))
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
local SummonVFXService = require(Services:WaitForChild("SummonVFXService"))

export type PlacementRequestResult = {
	SpawnedUnit: UnitManager.SpawnedUnit,
	SpawnedUnits: { UnitManager.SpawnedUnit },
	RemainingEnergy: number,
}

local PlacementManager = {}

PlacementManager.PlacementCount = 0

local REMOTE_FOLDER_NAME = "PlacementRemotes"
local REQUEST_REMOTE_NAME = "RequestPlacement"
local SUMMON_HEIGHT = 10
local SEEN_REQUEST_LIMIT = 64

type Reservation = {
	X: number,
	Z: number,
	Radius: number,
	Layer: string,
}

local seenRequestIds: { [Player]: { [number]: boolean } } = {}
local seenRequestOrder: { [Player]: { number } } = {}
local reservations: { Reservation } = {}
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

local function rememberRequest(player: Player, requestId: number): boolean
	local seen = seenRequestIds[player]
	local order = seenRequestOrder[player]
	if seen == nil or order == nil then
		seen = {}
		order = {}
		seenRequestIds[player] = seen
		seenRequestOrder[player] = order
	end
	if seen[requestId] then
		return false
	end

	seen[requestId] = true
	table.insert(order, requestId)
	while #order > SEEN_REQUEST_LIMIT do
		local expired = table.remove(order, 1)
		if expired ~= nil then
			seen[expired] = nil
		end
	end
	return true
end

local function occupancyLayer(moveType: Enums.MoveType): string
	if moveType == Enums.MoveType.Fly then
		return "Fly"
	end
	return "Ground"
end

local function releaseReservations(batch: { Reservation })
	for _, reservation in batch do
		local index = table.find(reservations, reservation)
		if index ~= nil then
			table.remove(reservations, index)
		end
	end
end

function PlacementManager.init()
	PlacementManager.PlacementCount = 0
	table.clear(seenRequestIds)
	table.clear(seenRequestOrder)
	table.clear(reservations)

	if isInitialized then
		return
	end
	isInitialized = true

	local requestRemote = ensureRequestRemote()
	requestRemote.OnServerEvent:Connect(function(
		player: Player,
		unitIdValue: unknown,
		secondValue: unknown,
		thirdValue: unknown,
		fourthValue: unknown
	)
		if typeof(unitIdValue) ~= "number" or unitIdValue ~= math.floor(unitIdValue) then
			return
		end

		local deckIndexValue = secondValue
		local requestIdValue = thirdValue
		if typeof(secondValue) == "Vector3" then
			deckIndexValue = thirdValue
			requestIdValue = fourthValue
		end
		if typeof(deckIndexValue) ~= "number" or deckIndexValue ~= math.floor(deckIndexValue) then
			return
		end
		if typeof(requestIdValue) ~= "number" or requestIdValue ~= math.floor(requestIdValue) then
			return
		end
		if not rememberRequest(player, requestIdValue) then
			return
		end

		PlacementManager.requestPlacement(player, unitIdValue, math.floor(deckIndexValue))
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		seenRequestIds[player] = nil
		seenRequestOrder[player] = nil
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
	if CostManager.isSummonBlocked(player) then
		return false
	end
	-- 레이드는 AttackType.Tower 유닛 소환을 막습니다(덱 검증을 우회한 요청도 여기서 막힙니다).
	if stats.AttackType == Enums.AttackType.Tower and RaidDeck.isRaidArea(InGameService.CurrentAreaId) then
		return false
	end

	if not CostManager.canAfford(player, stats.ReqEnergy) then
		return false
	end

	return true
end

local function getBlueSummonPosition(player: Player): Vector3?
	local slotValue = player:GetAttribute("RaidSlot")
	if typeof(slotValue) == "number" then
		local raidSummon = MapLayoutUtil.getRaidUserSummon(slotValue)
		if raidSummon ~= nil then
			return Vector3.new(raidSummon.Position.X, SUMMON_HEIGHT, raidSummon.Position.Z)
		end
	end
	local phase = InGameService.getActiveMapPhase()
	local summonPart = MapLayoutUtil.getTeamSummonPositionPart(phase, Enums.TeamType.Blue)
	if summonPart == nil then
		return nil
	end
	return Vector3.new(summonPart.Position.X, SUMMON_HEIGHT, summonPart.Position.Z)
end

function PlacementManager.spawnOwnedSummon(ownerUserId: number, raidSlot: number, unitId: number, unitLevel: number): boolean
	if not InGameService.isPlacementAllowed() then
		return false
	end
	local stats = UnitData.getUnit(unitId)
	if stats == nil or stats.ReqEnergy <= 0 or stats.AttackType == Enums.AttackType.Tower then
		return false
	end
	local raidSummon = MapLayoutUtil.getRaidUserSummon(raidSlot)
	if raidSummon == nil then
		return false
	end
	local placementPosition = Vector3.new(raidSummon.Position.X, SUMMON_HEIGHT, raidSummon.Position.Z)
	if not PlacementGeometryUtil.isFinitePosition(placementPosition) then
		return false
	end

	local summonCount = math.max(1, math.floor(stats.SummonUnitCount))
	local spawnedUnits: { UnitManager.SpawnedUnit } = {}
	local yaw = IngameConstants.TeamYawDegrees.Blue
	local layer = occupancyLayer(stats.MoveType)
	local bodyRadius = PlacementGeometryUtil.getBodyRadius(unitId)
	local circles: { PlacementGeometryUtil.SummonCircle } = {}
	for _, alive in UnitManager.AliveUnits do
		if alive.Model == nil or alive.Model.Parent == nil then
			continue
		end
		if occupancyLayer(alive.MoveType) ~= layer then
			continue
		end
		local occupiedRadius = if alive.CollisionRadius > 0
			then alive.CollisionRadius
			else PlacementGeometryUtil.getBodyRadius(alive.UnitType)
		table.insert(circles, {
			X = alive.Position.X,
			Z = alive.Position.Z,
			Radius = occupiedRadius,
		})
	end
	for _, reservation in reservations do
		if reservation.Layer == layer then
			table.insert(circles, {
				X = reservation.X,
				Z = reservation.Z,
				Radius = reservation.Radius,
			})
		end
	end

	local function canStand(x: number): boolean
		if stats.MoveType == Enums.MoveType.Fly then
			return true
		end
		return MovementService.isWalkablePosition(Vector3.new(x, placementPosition.Y, placementPosition.Z))
	end

	local heldReservations: { Reservation } = {}
	local spawnPositions: { Vector3 } = {}
	for _ = 1, summonCount do
		local x = PlacementGeometryUtil.chooseSummonX(
			placementPosition.X,
			placementPosition.Z,
			bodyRadius,
			circles,
			canStand
		)
		table.insert(spawnPositions, Vector3.new(x, placementPosition.Y, placementPosition.Z))
		local reservation: Reservation = {
			X = x,
			Z = placementPosition.Z,
			Radius = bodyRadius,
			Layer = layer,
		}
		table.insert(reservations, reservation)
		table.insert(heldReservations, reservation)
		table.insert(circles, {
			X = x,
			Z = placementPosition.Z,
			Radius = bodyRadius,
		})
	end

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
			TeamType = Enums.TeamType.Blue,
			Level = unitLevel,
			Model = model,
			OwnerUserId = ownerUserId,
		})
		if spawnedUnit == nil then
			UnitModelService.destroyUnitModel(model)
			break
		end
		InGameService.assignUnitMarchGoal(spawnedUnit.Id, Enums.TeamType.Blue)
		table.insert(spawnedUnits, spawnedUnit)
	end

	releaseReservations(heldReservations)
	if #spawnedUnits ~= summonCount then
		for _, spawnedUnit in spawnedUnits do
			UnitManager.RemoveUnit(spawnedUnit.Id)
		end
		return false
	end

	local notices: { SummonVFXService.Notice } = {}
	for _, spawnedUnit in spawnedUnits do
		table.insert(notices, {
			Id = spawnedUnit.Id,
			UnitId = spawnedUnit.UnitType,
			Position = spawnedUnit.Position,
			ElementType = spawnedUnit.ElementType,
		})
	end
	pcall(function()
		SummonVFXService.notify(notices)
	end)
	return true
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
	if not DeckManager.beginHandSummon(player, deckIndex, unitId) then
		return nil
	end

	local function finish(success: boolean)
		DeckManager.finishHandSummon(player, deckIndex, success)
	end

	if not PlacementManager.canPlace(player, unitId) then
		finish(false)
		return nil
	end

	local placementPosition = getBlueSummonPosition(player)
	if placementPosition == nil or not PlacementGeometryUtil.isFinitePosition(placementPosition) then
		finish(false)
		return nil
	end

	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		finish(false)
		return nil
	end

	if not CostManager.trySpend(player, stats.ReqEnergy) then
		finish(false)
		return nil
	end

	local summonCount = math.max(1, math.floor(stats.SummonUnitCount))
	local spawnedUnits: { UnitManager.SpawnedUnit } = {}
	local resolvedTeamType: Enums.TeamType = teamType or Enums.TeamType.Blue
	local playerData = PlayerDataService.get(player)
	local unitLevel = if playerData ~= nil
		then TowerTierUtil.getUnitLevel(playerData, unitId)
		else Constants.Unit.DefaultLevel
	local yaw = if resolvedTeamType == Enums.TeamType.Red
		then IngameConstants.TeamYawDegrees.Red
		else IngameConstants.TeamYawDegrees.Blue
	local layer = occupancyLayer(stats.MoveType)
	local bodyRadius = PlacementGeometryUtil.getBodyRadius(unitId)
	local circles: { PlacementGeometryUtil.SummonCircle } = {}
	for _, alive in UnitManager.AliveUnits do
		if alive.Model == nil or alive.Model.Parent == nil then
			continue
		end
		if occupancyLayer(alive.MoveType) ~= layer then
			continue
		end
		local occupiedRadius = if alive.CollisionRadius > 0
			then alive.CollisionRadius
			else PlacementGeometryUtil.getBodyRadius(alive.UnitType)
		table.insert(circles, {
			X = alive.Position.X,
			Z = alive.Position.Z,
			Radius = occupiedRadius,
		})
	end
	for _, reservation in reservations do
		if reservation.Layer == layer then
			table.insert(circles, {
				X = reservation.X,
				Z = reservation.Z,
				Radius = reservation.Radius,
			})
		end
	end

	local function canStand(x: number): boolean
		if stats.MoveType == Enums.MoveType.Fly then
			return true
		end
		return MovementService.isWalkablePosition(Vector3.new(x, placementPosition.Y, placementPosition.Z))
	end

	local heldReservations: { Reservation } = {}
	local spawnPositions: { Vector3 } = {}
	for _ = 1, summonCount do
		local x = PlacementGeometryUtil.chooseSummonX(
			placementPosition.X,
			placementPosition.Z,
			bodyRadius,
			circles,
			canStand
		)
		table.insert(spawnPositions, Vector3.new(x, placementPosition.Y, placementPosition.Z))
		local reservation: Reservation = {
			X = x,
			Z = placementPosition.Z,
			Radius = bodyRadius,
			Layer = layer,
		}
		table.insert(reservations, reservation)
		table.insert(heldReservations, reservation)
		table.insert(circles, {
			X = x,
			Z = placementPosition.Z,
			Radius = bodyRadius,
		})
	end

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
			OwnerUserId = player.UserId,
		})

		if spawnedUnit == nil then
			UnitModelService.destroyUnitModel(model)
			break
		end
		InGameService.assignUnitMarchGoal(spawnedUnit.Id, resolvedTeamType)
		table.insert(spawnedUnits, spawnedUnit)
	end

	releaseReservations(heldReservations)

	if #spawnedUnits ~= summonCount then
		for _, spawnedUnit in spawnedUnits do
			UnitManager.RemoveUnit(spawnedUnit.Id)
		end
		CostManager.addEnergy(player, stats.ReqEnergy)
		finish(false)
		return nil
	end

	finish(true)

	CostManager.noteSummonEnergySpent(player)
	markFirstUnitSummoned(player)
	local notices: { SummonVFXService.Notice } = {}
	for _, spawnedUnit in spawnedUnits do
		table.insert(notices, {
			Id = spawnedUnit.Id,
			UnitId = spawnedUnit.UnitType,
			Position = spawnedUnit.Position,
			ElementType = spawnedUnit.ElementType,
		})
	end
	pcall(function()
		SummonVFXService.notify(notices)
	end)

	return {
		SpawnedUnit = spawnedUnits[1],
		SpawnedUnits = spawnedUnits,
		RemainingEnergy = CostManager.getCurrentEnergy(player),
	}
end

return PlacementManager
