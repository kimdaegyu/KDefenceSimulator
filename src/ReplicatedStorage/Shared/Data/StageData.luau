--!strict
--[[
	StageData
	역할: 스테이지 Config. StageDataSheet.csv에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))
local Localization = require(Shared:WaitForChild("Localization"))

export type StageRewardEntry = DataLoader.StageRewardEntry

export type StageStats = {
	NameKey: string,
	StageType: Enums.StageType,
	MaxStep: number,
	Rewards: { StageRewardEntry },
}

local StageData = {}

StageData.Stages = DataLoader.loadStageRows() :: { [number]: StageStats }

function StageData.getStage(stageId: number): StageStats?
	return StageData.Stages[stageId]
end

function StageData.getAllStageIds(): { number }
	local stageIds = {}
	for stageId in StageData.Stages do
		table.insert(stageIds, stageId)
	end
	table.sort(stageIds)
	return stageIds
end

function StageData.getStageIdsByType(stageType: Enums.StageType): { number }
	local stageIds = {}
	for stageId, stage in StageData.Stages do
		if stage.StageType == stageType then
			table.insert(stageIds, stageId)
		end
	end
	table.sort(stageIds)
	return stageIds
end

function StageData.getLocalizedName(stageId: number, player: Player?): string?
	local stage = StageData.getStage(stageId)
	if stage == nil then
		return nil
	end

	return Localization.getTextAsync(stage.NameKey, player)
end

return StageData
