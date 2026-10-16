--!strict
--[[
	UnitLevelData
	역할: 유닛 레벨 Config. UnitLevelDataSheet.xlsx에서 스탯을 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))

export type UnitLevelRow = {
	StatValue: number,
	ReqGold: number,
	ReqCommon: number,
	ReqRare: number,
	ReqEpic: number,
	ReqLegendary: number,
	ReqChampion: number,
}

local UnitLevelData = {}

UnitLevelData.Levels = DataLoader.loadUnitLevelRows()

function UnitLevelData.getLevel(level: number): UnitLevelRow?
	return UnitLevelData.Levels[level]
end

-- 다음 레벨로 올리는 데 필요한 조각 수. 등급별 Req 컬럼을 사용합니다.
function UnitLevelData.getRequiredFragments(level: number, grade: Enums.Grade): number?
	local row = UnitLevelData.Levels[level]
	if row == nil then
		return nil
	end

	if grade == Enums.Grade.Common then
		return row.ReqCommon
	elseif grade == Enums.Grade.Rare then
		return row.ReqRare
	elseif grade == Enums.Grade.Epic then
		return row.ReqEpic
	elseif grade == Enums.Grade.Legendary then
		return row.ReqLegendary
	elseif grade == Enums.Grade.Champion then
		return row.ReqChampion
	end

	return nil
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
