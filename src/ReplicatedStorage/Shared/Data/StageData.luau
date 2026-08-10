--!strict
--[[
	StageData
	역할: 스테이지 Config. StageDataSheet.csv에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Localization = require(Shared:WaitForChild("Localization"))

export type StageStats = {
	NameKey: string,
	ReqLevel: number,
}

local StageData = {}

StageData.Stages = DataLoader.loadStageRows()

function StageData.getStage(stageId: string): StageStats?
	return StageData.Stages[stageId]
end

function StageData.getAllStageIds(): { string }
	local stageIds = {}
	for stageId in StageData.Stages do
		table.insert(stageIds, stageId)
	end
	table.sort(stageIds)
	return stageIds
end

function StageData.getRequiredLevel(stageId: string): number?
	local stage = StageData.getStage(stageId)
	if stage == nil then
		return nil
	end

	return stage.ReqLevel
end

function StageData.isStageUnlocked(stageId: string, accountLevel: number): boolean
	local requiredLevel = StageData.getRequiredLevel(stageId)
	if requiredLevel == nil then
		return false
	end

	return accountLevel >= requiredLevel
end

function StageData.getUnlockedStageIds(accountLevel: number): { string }
	local unlockedStageIds = {}

	for _, stageId in StageData.getAllStageIds() do
		if StageData.isStageUnlocked(stageId, accountLevel) then
			table.insert(unlockedStageIds, stageId)
		end
	end

	return unlockedStageIds
end

function StageData.getLocalizedName(stageId: string, player: Player?): string?
	local stage = StageData.getStage(stageId)
	if stage == nil then
		return nil
	end

	return Localization.getTextAsync(stage.NameKey, player)
end

return StageData
