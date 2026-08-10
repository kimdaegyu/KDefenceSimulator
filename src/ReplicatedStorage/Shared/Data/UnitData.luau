--!strict
--[[
	UnitData
	역할: 유닛 Config. UnitDataSheet.csv에서 스탯을 로드합니다.
]]

local Shared = script.Parent.Parent
local Localization = require(Shared:WaitForChild("Localization"))
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))

export type UnitStats = {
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

local UnitData = {}

UnitData.Units = DataLoader.loadUnitRows()

function UnitData.getUnit(unitId: string): UnitStats?
	return UnitData.Units[unitId]
end

function UnitData.getAllUnitIds(): { string }
	local ids = {}
	for id in UnitData.Units do
		table.insert(ids, id)
	end
	table.sort(ids)
	return ids
end

function UnitData.getLocalizedName(unitId: string, player: Player?): string?
	local unit = UnitData.getUnit(unitId)
	if unit == nil then
		return nil
	end

	return Localization.getTextAsync(unit.NameKey, player)
end

return UnitData
