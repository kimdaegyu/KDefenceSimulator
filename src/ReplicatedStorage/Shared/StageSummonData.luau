--!strict
--[[
	StageSummonData
	역할: 스테이지별 유닛 소환 Config. StageSummonDataSheet.csv에서 로드합니다.
]]

local DataLoader = require(script.Parent:WaitForChild("DataLoader"))
local Enums = require(script.Parent:WaitForChild("Enums"))

export type StageSummonEntry = {
	SummonSec: number,
	TeamType: Enums.TeamType,
	Position: Vector3,
	ReqLevel: number,
}

local StageSummonData = {}

StageSummonData.Stages = DataLoader.loadStageSummonRows()

function StageSummonData.getStageSummons(stageId: string): { StageSummonEntry }?
	return StageSummonData.Stages[stageId]
end

function StageSummonData.getAllStageIds(): { string }
	local stageIds = {}
	for stageId in StageSummonData.Stages do
		table.insert(stageIds, stageId)
	end
	table.sort(stageIds)
	return stageIds
end

function StageSummonData.getRequiredLevel(stageId: string): number?
	local summons = StageSummonData.getStageSummons(stageId)
	if summons == nil or #summons == 0 then
		return nil
	end

	local requiredLevel = summons[1].ReqLevel
	for index = 2, #summons do
		requiredLevel = math.max(requiredLevel, summons[index].ReqLevel)
	end

	return requiredLevel
end

function StageSummonData.isStageUnlocked(stageId: string, accountLevel: number): boolean
	local requiredLevel = StageSummonData.getRequiredLevel(stageId)
	if requiredLevel == nil then
		return false
	end

	return accountLevel >= requiredLevel
end

function StageSummonData.getUnlockedStageIds(accountLevel: number): { string }
	local unlockedStageIds = {}

	for _, stageId in StageSummonData.getAllStageIds() do
		if StageSummonData.isStageUnlocked(stageId, accountLevel) then
			table.insert(unlockedStageIds, stageId)
		end
	end

	return unlockedStageIds
end

return StageSummonData
