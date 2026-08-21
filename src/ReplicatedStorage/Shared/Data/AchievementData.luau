--!strict
--[[
	AchievementData
	역할: 업적 Config. AchievementDataSheet.csv에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Localization = require(Shared:WaitForChild("Localization"))

export type AchievementStats = {
	NameKey: string,
	DescKey: string,
	TitleKey: string,
	StageId: number,
	StageStep: number,
	ClearRemainSec: number,
	RewardId: number,
}

local AchievementData = {}

AchievementData.Achievements = DataLoader.loadAchievementRows() :: { [number]: AchievementStats }

function AchievementData.getAchievement(achievementId: number): AchievementStats?
	return AchievementData.Achievements[achievementId]
end

function AchievementData.getAllAchievementIds(): { number }
	local achievementIds = {}
	for achievementId in AchievementData.Achievements do
		table.insert(achievementIds, achievementId)
	end
	table.sort(achievementIds)
	return achievementIds
end

function AchievementData.getLocalizedName(achievementId: number, player: Player?): string?
	local achievement = AchievementData.getAchievement(achievementId)
	if achievement == nil then
		return nil
	end

	return Localization.getTextAsync(achievement.NameKey, player)
end

function AchievementData.getLocalizedDesc(achievementId: number, player: Player?): string?
	local achievement = AchievementData.getAchievement(achievementId)
	if achievement == nil then
		return nil
	end

	return Localization.getTextAsync(achievement.DescKey, player)
end

function AchievementData.getLocalizedTitle(achievementId: number, player: Player?): string?
	local achievement = AchievementData.getAchievement(achievementId)
	if achievement == nil then
		return nil
	end

	return Localization.getTextAsync(achievement.TitleKey, player)
end

return AchievementData
