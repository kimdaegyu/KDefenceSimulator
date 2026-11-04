--!strict
--[[
	AchievementData
	역할: 타이틀 Config. AchievementDataSheet.xlsx에서 로드합니다.
	      Desc 는 개발용이며 화면 어디에도 쓰지 않습니다.
]]

local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local RewardData = require(Data:WaitForChild("RewardData"))

export type AchievementStats = {
	TitleKey: string,
	-- AreaStageDataSheet.Id. 지역 안 StageId 가 아닙니다.
	Stage: number,
	RewardId: number,
	-- 개발용 메모. UI 에 넘기지 않습니다.
	Desc: string,
	-- 0 이면 이 타이틀에 연결된 로블록스 배지가 없습니다.
	RobloxBadgeId: number,
}

local AchievementData = {}

AchievementData.Achievements = DataLoader.loadAchievementRows() :: { [number]: AchievementStats }

local missingTitleWarned: { [number]: boolean } = {}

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

function AchievementData.getByStage(stageSheetId: number): { number }
	local matches = {}
	for _, achievementId in AchievementData.getAllAchievementIds() do
		local achievement = AchievementData.Achievements[achievementId]
		if achievement.Stage == stageSheetId then
			table.insert(matches, achievementId)
		end
	end
	return matches
end

local function warnMissingTitle(achievementId: number, detail: string)
	if missingTitleWarned[achievementId] then
		return
	end
	missingTitleWarned[achievementId] = true
	warn(`[AchievementData] Id {achievementId} {detail} 이름 미설정으로 표시합니다.`)
end

-- 정상 데이터는 TitleKey 번역만 사용합니다. 키가 비었거나 번역이 없으면 안전한 대체 문구를 씁니다.
function AchievementData.getDisplayTitle(achievementId: number, player: Player?): string
	local unset = Localization.getTextAsync(LocalizationKeys.UI.Title.NameUnset, player)
	local achievement = AchievementData.getAchievement(achievementId)
	if achievement == nil then
		return unset
	end
	if achievement.TitleKey == "" then
		warnMissingTitle(achievementId, "TitleKey 가 비어 있어")
		return unset
	end

	local translated = Localization.getTextAsync(achievement.TitleKey, player)
	if translated == "" or translated == achievement.TitleKey then
		warnMissingTitle(achievementId, `TitleKey '{achievement.TitleKey}' 번역이 없어`)
		return unset
	end
	return translated
end

local function validateReferences()
	for _, achievementId in AchievementData.getAllAchievementIds() do
		local achievement = AchievementData.Achievements[achievementId]
		if AreaStageData.getById(achievement.Stage) == nil then
			warn(
				`[AchievementData] Id {achievementId} Stage {achievement.Stage} 가 AreaStageDataSheet.Id 에 없습니다.`
			)
		end
		if RewardData.getReward(achievement.RewardId) == nil then
			warn(
				`[AchievementData] Id {achievementId} RewardId {achievement.RewardId} 가 RewardDataSheet 에 없습니다.`
			)
		end
		if achievement.TitleKey == "" then
			warn(`[AchievementData] Id {achievementId} TitleKey 가 비어 있습니다. 정식 이름 입력이 필요합니다.`)
		end
	end
end

validateReferences()

return AchievementData
