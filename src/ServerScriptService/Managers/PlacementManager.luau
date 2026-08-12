--!strict
--[[
	PlacementManager
	역할: 배치 시스템 전담. 게임 시작 시 초기 유닛 배치, 클라이언트 배치 요청 검증,
	      배치 가능 구역 확인, 에너지 비용 차감 등 '배치 행위' 자체만 검증합니다.
	      검증이 완료되면 인스턴스 생성은 UnitManager.SpawnUnit()에 위임합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local StageSummonData = require(Data:WaitForChild("StageSummonData"))
local UnitData = require(Data:WaitForChild("UnitData"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local CostManager = require(Managers:WaitForChild("CostManager"))
local MovementService = require(Services:WaitForChild("MovementService"))
local UnitManager = require(Managers:WaitForChild("UnitManager"))

export type PlacementRequestResult = {
	SpawnedUnit: UnitManager.SpawnedUnit,
	RemainingEnergy: number,
}

local PlacementManager = {}

PlacementManager.CurrentStageId = ""
PlacementManager.PlacementCount = 0

function PlacementManager.init(stageId: string?)
	PlacementManager.CurrentStageId = stageId or "Stage1"
	PlacementManager.PlacementCount = 0

	-- 초기 타워 배치는 InGameService.init()이 StageSummonData 기반으로 수행합니다.
end

function PlacementManager.isPlacementZoneValid(position: Vector3): boolean
	local placementZones = Workspace:FindFirstChild("PlacementZones")
	if placementZones == nil then
		return true
	end

	for _, zone in placementZones:GetChildren() do
		if zone:IsA("BasePart") then
			local localPosition = zone.CFrame:PointToObjectSpace(position)
			local halfSize = zone.Size * 0.5

			if math.abs(localPosition.X) <= halfSize.X
				and math.abs(localPosition.Y) <= halfSize.Y
				and math.abs(localPosition.Z) <= halfSize.Z
			then
				return true
			end
		end
	end

	return false
end

function PlacementManager.canPlace(player: Player, unitId: string, position: Vector3): boolean
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return false
	end

	if not CostManager.canAfford(player, stats.Cost) then
		return false
	end

	if not PlacementManager.isPlacementZoneValid(position) then
		return false
	end

	return true
end

function PlacementManager.requestPlacement(
	player: Player,
	unitId: string,
	position: Vector3,
	teamType: Enums.TeamType?
): PlacementRequestResult?
	if not PlacementManager.canPlace(player, unitId, position) then
		return nil
	end

	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return nil
	end

	if not CostManager.trySpend(player, stats.Cost) then
		return nil
	end

	PlacementManager.PlacementCount += 1
	local instanceId = `{unitId}_{PlacementManager.PlacementCount}`

	local spawnPosition = MovementService.resolveSpawnPosition(instanceId, stats.MoveType, position)
	if spawnPosition == nil then
		CostManager.addEnergy(player, stats.Cost)
		return nil
	end

	local spawnedUnit = UnitManager.SpawnUnit({
		InstanceId = instanceId,
		UnitType = unitId,
		Position = spawnPosition,
		MoveType = stats.MoveType,
		TeamType = teamType or Enums.TeamType.Blue,
		Level = Constants.Unit.TemporaryLevel,
	})

	if spawnedUnit == nil then
		CostManager.addEnergy(player, stats.Cost)
		return nil
	end

	return {
		SpawnedUnit = spawnedUnit,
		RemainingEnergy = CostManager.getCurrentEnergy(player),
	}
end

function PlacementManager.placeInitialUnits(stageId: string)
	local summons = StageSummonData.getStageSummons(stageId)
	if summons == nil then
		warn(`[PlacementManager] Stage '{stageId}' has no summon data.`)
		return
	end

	for index, summonEntry in summons do
		local spawnInitialUnit = function()
			PlacementManager.PlacementCount += 1
			local instanceId = `{stageId}_Initial_{index}`

			local spawnPosition =
				MovementService.assignBaseTowerPoint(instanceId, summonEntry.BaseTowerType)
			if spawnPosition == nil then
				warn(
					`[PlacementManager] Failed to assign base tower point for summon #{index} in '{stageId}'.`
				)
				return
			end

			UnitManager.SpawnUnit({
				InstanceId = instanceId,
				UnitType = stageId,
				Position = spawnPosition,
				MaxHealth = 1,
				MoveType = Enums.MoveType.Base,
				TeamType = summonEntry.TeamType,
			})
		end

		if summonEntry.SummonSec <= 0 then
			spawnInitialUnit()
		else
			task.delay(summonEntry.SummonSec, spawnInitialUnit)
		end
	end
end

return PlacementManager
