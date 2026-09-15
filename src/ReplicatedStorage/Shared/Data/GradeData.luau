--!strict
--[[
	GradeData
	역할: 유닛 등급 Config. GradeDataSheet.xlsx에서 스탯을 로드합니다.
]]

local Shared = script.Parent.Parent
local CommonUtil = require(Shared:WaitForChild("Util"):WaitForChild("CommonUtil"))
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Localization = require(Shared:WaitForChild("Localization"))

export type GradeStats = {
	NameKey: string,
	ColorHex: string,
	Color: Color3,
	MinLevel: number,
	MaxLevel: number,
}

local GradeData = {}

GradeData.Grades = {} :: { [string]: GradeStats }

local function buildGrades()
	local rawGrades = DataLoader.loadGradeRows()

	for id, grade in rawGrades do
		GradeData.Grades[id] = {
			NameKey = grade.NameKey,
			ColorHex = grade.ColorHex,
			Color = CommonUtil.hexToColor3(grade.ColorHex),
			MinLevel = grade.MinLevel,
			MaxLevel = grade.MaxLevel,
		}
	end
end

buildGrades()

function GradeData.getGrade(gradeId: string): GradeStats?
	return GradeData.Grades[gradeId]
end

function GradeData.getGradeByLevel(level: number): GradeStats?
	for _, grade in GradeData.Grades do
		if level >= grade.MinLevel and level <= grade.MaxLevel then
			return grade
		end
	end

	return nil
end

function GradeData.getLocalizedName(gradeId: string, player: Player?): string?
	local grade = GradeData.getGrade(gradeId)
	if grade == nil then
		return nil
	end

	return Localization.getTextAsync(grade.NameKey, player)
end

return GradeData
