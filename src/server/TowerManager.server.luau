--!strict
--[[
	TowerManager (Server)
	역할: 타워 배치 요청 검증, 타워 인스턴스 생성, 타워 공격/타겟팅을 서버에서 처리합니다.
	      TowerData를 참조하여 비용·스탯·사거리 등을 검증합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local TowerData = require(Shared:WaitForChild("TowerData"))

export type PlacedTower = {
	Id: string,
	TowerType: string,
	Position: Vector3,
}

local TowerManager = {}

TowerManager.PlacedTowers = {} :: { PlacedTower }

function TowerManager.canPlace(towerId: string, _position: Vector3, playerMoney: number): boolean
	local stats = TowerData.getTower(towerId)
	if stats == nil then
		return false
	end

	if playerMoney < stats.Cost then
		return false
	end

	-- TODO: 배치 가능 지형·겹침 검사
	return true
end

function TowerManager.placeTower(towerId: string, position: Vector3, playerMoney: number): PlacedTower?
	if not TowerManager.canPlace(towerId, position, playerMoney) then
		return nil
	end

	local placedTower: PlacedTower = {
		Id = `{towerId}_{#TowerManager.PlacedTowers + 1}`,
		TowerType = towerId,
		Position = position,
	}

	table.insert(TowerManager.PlacedTowers, placedTower)
	-- TODO: 워크스페이스에 타워 모델 생성

	return placedTower
end

function TowerManager.removeTower(towerId: string): boolean
	for index, tower in TowerManager.PlacedTowers do
		if tower.Id == towerId then
			table.remove(TowerManager.PlacedTowers, index)
			-- TODO: 워크스페이스에서 타워 모델 제거
			return true
		end
	end

	return false
end

function TowerManager.init()
	table.clear(TowerManager.PlacedTowers)
end

TowerManager.init()
