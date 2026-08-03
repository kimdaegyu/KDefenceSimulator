--!strict
--[[
	TowerData
	역할: 타워 Config. TowerDataSheet.csv에서 스탯을 로드합니다.
]]

local Localization = require(script.Parent:WaitForChild("Localization"))
local DataLoader = require(script.Parent:WaitForChild("DataLoader"))
local Enums = require(script.Parent:WaitForChild("Enums"))

export type TowerStats = {
	NameKey: string,
	Cost: number,
	Range: number,
	AggroRadius: number,
	Damage: number,
	Hp: number,
	FireRate: number,
	AttackType: Enums.AttackType,
	MoveType: Enums.MoveType,
}

local TowerData = {}

TowerData.Towers = DataLoader.loadTowerRows()

function TowerData.getTower(towerId: string): TowerStats?
	return TowerData.Towers[towerId]
end

function TowerData.getAllTowerIds(): { string }
	local ids = {}
	for id in TowerData.Towers do
		table.insert(ids, id)
	end
	table.sort(ids)
	return ids
end

function TowerData.getLocalizedName(towerId: string, player: Player?): string?
	local tower = TowerData.getTower(towerId)
	if tower == nil then
		return nil
	end

	return Localization.getTextAsync(tower.NameKey, player)
end

return TowerData
