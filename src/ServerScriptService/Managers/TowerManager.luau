--!strict
--[[
	TowerManager
	역할: 타워 배치 검증, 인스턴스 생성·관리를 담당합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))
local TowerData = require(Shared:WaitForChild("TowerData"))

local Services = ServerScriptService:WaitForChild("Services")
local MovementService = require(Services:WaitForChild("MovementService"))

export type PlacedTower = {
	Id: string,
	TowerType: string,
	Position: Vector3,
	MoveType: Enums.MoveType,
}

local TowerManager = {}

TowerManager.PlacedTowers = {} :: { PlacedTower }

function TowerManager.init()
	table.clear(TowerManager.PlacedTowers)
end

function TowerManager.canPlace(towerId: string, _position: Vector3, playerMoney: number): boolean
	local stats = TowerData.getTower(towerId)
	if stats == nil then
		return false
	end

	if playerMoney < stats.Cost then
		return false
	end

	return true
end

function TowerManager.placeTower(towerId: string, position: Vector3, playerMoney: number): PlacedTower?
	if not TowerManager.canPlace(towerId, position, playerMoney) then
		return nil
	end

	local stats = TowerData.getTower(towerId)
	if stats == nil then
		return nil
	end

	local instanceId = `{towerId}_{#TowerManager.PlacedTowers + 1}`

	-- MoveType이 Base면 본진 위치에, 그 외에는 요청 위치에 배치
	local spawnPosition = MovementService.resolveSpawnPosition(instanceId, stats.MoveType, position)
	if spawnPosition == nil then
		return nil
	end

	local placedTower: PlacedTower = {
		Id = instanceId,
		TowerType = towerId,
		Position = spawnPosition,
		MoveType = stats.MoveType,
	}

	table.insert(TowerManager.PlacedTowers, placedTower)

	local prefabs = ServerStorage:FindFirstChild("Prefabs")
	local _towerPrefab = prefabs and prefabs:FindFirstChild("Towers")
	-- TODO: Prefabs.Towers에서 모델 Clone 후 Workspace 배치

	return placedTower
end

function TowerManager.removeTower(towerId: string): boolean
	for index, tower in TowerManager.PlacedTowers do
		if tower.Id == towerId then
			if tower.MoveType == Enums.MoveType.Base then
				MovementService.releaseBasePoint(tower.Id)
			end

			table.remove(TowerManager.PlacedTowers, index)
			return true
		end
	end

	return false
end

return TowerManager
