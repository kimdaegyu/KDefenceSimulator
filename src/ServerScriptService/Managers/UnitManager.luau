--!strict
--[[
	UnitManager
	역할: 유닛 인스턴스 생성·생존 관리를 담당합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local UnitData = require(Data:WaitForChild("UnitData"))

local Services = ServerScriptService:WaitForChild("Services")
local MovementService = require(Services:WaitForChild("MovementService"))
local UnitModelService = require(Services:WaitForChild("UnitModelService"))

export type SpawnUnitParams = {
	InstanceId: string,
	UnitType: string,
	Position: Vector3,
	MaxHealth: number,
	MoveType: Enums.MoveType?,
	TeamType: Enums.TeamType?,
	Model: Model?,
}

export type SpawnedUnit = {
	Id: string,
	UnitType: string,
	Position: Vector3,
	Health: number,
	MoveType: Enums.MoveType?,
	TeamType: Enums.TeamType?,
	State: Enums.UnitState,
	Model: Model?,
}

local UnitManager = {}

UnitManager.AliveUnits = {} :: { SpawnedUnit }

local unitRemovedCallbacks: { (SpawnedUnit) -> () } = {}

function UnitManager.init()
	table.clear(UnitManager.AliveUnits)
end

-- 유닛이 제거(사망 포함)될 때 호출할 콜백을 등록합니다.
function UnitManager.onUnitRemoved(callback: (SpawnedUnit) -> ())
	table.insert(unitRemovedCallbacks, callback)
end

local function notifyUnitRemoved(unit: SpawnedUnit)
	for _, callback in unitRemovedCallbacks do
		task.spawn(callback, unit)
	end
end

function UnitManager.getUnit(instanceId: string): SpawnedUnit?
	for _, unit in UnitManager.AliveUnits do
		if unit.Id == instanceId then
			return unit
		end
	end

	return nil
end

function UnitManager.SpawnUnit(params: SpawnUnitParams): SpawnedUnit?
	local unitStats = UnitData.getUnit(params.UnitType)
	local model: Model? = params.Model

	if model == nil and unitStats ~= nil then
		model = UnitModelService.spawnUnitModel(params.UnitType, params.Position, params.InstanceId)
	end

	local spawnedUnit: SpawnedUnit = {
		Id = params.InstanceId,
		UnitType = params.UnitType,
		Position = params.Position,
		Health = params.MaxHealth,
		MoveType = params.MoveType,
		TeamType = params.TeamType,
		State = Enums.UnitState.Idle,
		Model = model,
	}

	if unitStats == nil then
		local prefabs = ServerStorage:FindFirstChild("Prefabs")
		local _unitsFolder = prefabs and prefabs:FindFirstChild("Units")
		-- TODO: Prefabs.Units에서 유닛 모델 Clone 후 Workspace 배치
	end

	table.insert(UnitManager.AliveUnits, spawnedUnit)
	return spawnedUnit
end

function UnitManager.RemoveUnit(instanceId: string): boolean
	for index, unit in UnitManager.AliveUnits do
		if unit.Id == instanceId then
			if unit.MoveType == Enums.MoveType.Base then
				MovementService.releaseBasePoint(unit.Id)
			end

			UnitModelService.destroyUnitModel(unit.Model)
			table.remove(UnitManager.AliveUnits, index)
			notifyUnitRemoved(unit)
			return true
		end
	end

	return false
end

function UnitManager.onUnitDefeated(unitId: string)
	for index, unit in UnitManager.AliveUnits do
		if unit.Id == unitId then
			table.remove(UnitManager.AliveUnits, index)
			notifyUnitRemoved(unit)
			break
		end
	end

	-- TODO: 유닛 사망 후 보상 및 스테이지 진행 처리
end

return UnitManager
