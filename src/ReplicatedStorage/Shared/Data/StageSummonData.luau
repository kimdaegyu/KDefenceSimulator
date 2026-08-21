--!strict
--[[
	StageSummonData
	역할: 스테이지별 유닛 소환 Config. StageSummonDataSheet.csv에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type StageSummonEntry = DataLoader.StageSummonEntry

local StageSummonData = {}

StageSummonData.Stages = DataLoader.loadStageSummonRows()

function StageSummonData.getStageSummons(stageId: number): { StageSummonEntry }?
	return StageSummonData.Stages[stageId]
end

return StageSummonData
