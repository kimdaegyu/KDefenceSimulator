--!strict
--[[
	StageSummonData
	역할: 스테이지별 유닛 소환 Config. StageSummonDataSheet.csv에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))

export type StageSummonEntry = {
	SummonSec: number,
	TeamType: Enums.TeamType,
	BaseTowerType: Enums.BaseTowerType,
	UnitId: string,
	SummonPositionType: Enums.SummonPositionType?,
}

local StageSummonData = {}

StageSummonData.Stages = DataLoader.loadStageSummonRows()

function StageSummonData.getStageSummons(stageId: string): { StageSummonEntry }?
	return StageSummonData.Stages[stageId]
end

return StageSummonData
