--!strict
--[[
	UnitManager
	역할: 유닛 스폰, 웨이브 진행, 생존 유닛 관리를 담당합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local EnemyData = require(Shared:WaitForChild("EnemyData"))

export type SpawnedUnit = {
	Id: string,
	UnitType: string,
	Health: number,
}

local UnitManager = {}

UnitManager.CurrentWave = 0
UnitManager.IsActive = false
UnitManager.AliveUnits = {} :: { SpawnedUnit }

function UnitManager.init()
	UnitManager.CurrentWave = 0
	UnitManager.IsActive = false
	table.clear(UnitManager.AliveUnits)
end

function UnitManager.startWave(waveNumber: number): boolean
	local waveEntries = EnemyData.getWave(waveNumber)
	if waveEntries == nil then
		warn(`[UnitManager] Wave {waveNumber} is not defined.`)
		return false
	end

	if UnitManager.IsActive then
		warn("[UnitManager] A wave is already in progress.")
		return false
	end

	UnitManager.CurrentWave = waveNumber
	UnitManager.IsActive = true

	task.spawn(function()
		for _, entry in waveEntries do
			local unitStats = EnemyData.getEnemy(entry.EnemyId)
			if unitStats == nil then
				warn(`[UnitManager] Unknown unit: {entry.EnemyId}`)
				continue
			end

			for index = 1, entry.Count do
				UnitManager.spawnUnit(entry.EnemyId, unitStats.MaxHealth, index)
				task.wait(entry.SpawnInterval)
			end
		end

		UnitManager.IsActive = false
	end)

	return true
end

function UnitManager.spawnUnit(unitType: string, maxHealth: number, spawnIndex: number): SpawnedUnit?
	local prefabs = ServerStorage:FindFirstChild("Prefabs")
	local _unitsFolder = prefabs and prefabs:FindFirstChild("Units")
	-- TODO: Prefabs.Units에서 모델 Clone 후 경로 따라 이동

	local spawnedUnit: SpawnedUnit = {
		Id = `{unitType}_{UnitManager.CurrentWave}_{spawnIndex}`,
		UnitType = unitType,
		Health = maxHealth,
	}

	table.insert(UnitManager.AliveUnits, spawnedUnit)
	return spawnedUnit
end

function UnitManager.onUnitDefeated(unitId: string)
	for index, unit in UnitManager.AliveUnits do
		if unit.Id == unitId then
			table.remove(UnitManager.AliveUnits, index)
			break
		end
	end

	if #UnitManager.AliveUnits == 0 and not UnitManager.IsActive then
		-- TODO: 웨이브 클리어 보상 및 다음 웨이브 준비
	end
end

return UnitManager
