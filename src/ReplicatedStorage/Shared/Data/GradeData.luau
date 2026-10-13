--!strict
--[[
	GradeData
	역할: 유닛 등급 Config. GradeDataSheet.xlsx에서 스탯을 로드합니다.
]]

local Shared = script.Parent.Parent
local CommonUtil = require(Shared:WaitForChild("Util"):WaitForChild("CommonUtil"))
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))
local Localization = require(Shared:WaitForChild("Localization"))

export type GradeStats = {
	NameKey: string,
	ColorHex: string,
	Color: Color3,
	MinLevel: number,
	MaxLevel: number,
	-- 등급별 속성 강도. 퍼센트 계열은 20 = 20%. Lightning 은 초, Earth 는 studs.
	ElementValues: { [Enums.ElementType]: number },
	-- 등급별 능력 수치. 빈 칸은 0.
	AbilityValue: number,
	-- 일반 소환권(ItemDataSheet 18) 등급 가중치. 0 이면 제외.
	NormalGachaRate: number,
	-- 고급 소환권(ItemDataSheet 19) 등급 가중치. 0 이면 제외.
	PremiumGachaRate: number,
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
			ElementValues = grade.ElementValues,
			AbilityValue = grade.AbilityValue,
			NormalGachaRate = grade.NormalGachaRate,
			PremiumGachaRate = grade.PremiumGachaRate,
		}
	end
end

buildGrades()

function GradeData.getGrade(gradeId: string): GradeStats?
	return GradeData.Grades[gradeId]
end

function GradeData.getElementValue(gradeId: string, element: Enums.ElementType): number
	if element == Enums.ElementTypes.None then
		return 0
	end

	local grade = GradeData.Grades[gradeId]
	if grade == nil then
		return 0
	end

	return grade.ElementValues[element] or 0
end

function GradeData.getAbilityValue(gradeId: string): number
	local grade = GradeData.Grades[gradeId]
	if grade == nil then
		return 0
	end

	return grade.AbilityValue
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
