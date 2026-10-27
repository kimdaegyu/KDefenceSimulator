--!strict
--[[
	BossGradeData
	역할: 보스 등급 배율, HP 게이지 색, 게이지 추가 높이. BossGradeDataSheet.xlsx 에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type BossGradeEntry = DataLoader.BossGradeEntry

local BossGradeData = {}

BossGradeData.Grades = DataLoader.loadBossGradeRows()

function BossGradeData.get(id: number): BossGradeEntry?
	return BossGradeData.Grades[id]
end

return BossGradeData
