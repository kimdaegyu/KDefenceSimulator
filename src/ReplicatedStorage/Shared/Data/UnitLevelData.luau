--!strict
--[[
	UnitLevelData
	역할: 유닛 레벨 Config. UnitLevelDataSheet.xlsx에서 스탯을 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type UnitLevelRow = {
	StatValue: number,
	ReqGold: number,
	GetAuraShard: number,
}

local UnitLevelData = {}

UnitLevelData.Levels = DataLoader.loadUnitLevelRows()

function UnitLevelData.getLevel(level: number): UnitLevelRow?
	return UnitLevelData.Levels[level]
end

function UnitLevelData.getAllLevels(): { number }
	local levels = {}
	for level in UnitLevelData.Levels do
		table.insert(levels, level)
	end
	table.sort(levels)
	return levels
end

return UnitLevelData
