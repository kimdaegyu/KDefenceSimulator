--!strict
--[[
	AreaReward
	역할: 지역 누적 별 획득 보상(AreaDataSheet Reward1~5) 지급·표시 로직을 제공합니다.
	      실제 지급은 서버 AreaRewardService, StageEnd 표시는 StageEndUIController 가 담당합니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local AreaData = require(Data:WaitForChild("AreaData"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local RewardData = require(Data:WaitForChild("RewardData"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local AreaReward = {}

-- 별 보상 순서에서 첫 유닛 보상. 반환은 보상 인덱스, UnitDataSheet.Id.
function AreaReward.getFirstUnitReward(areaId: number): (number?, number?)
	local area = AreaData.getArea(areaId)
	if area == nil then
		return nil, nil
	end

	for rewardIndex, entry in area.Rewards do
		local reward = RewardData.getReward(entry.RewardId)
		if reward ~= nil and reward.RewardType == Enums.RewardType.Unit and reward.RewardValue > 0 then
			return rewardIndex, math.floor(reward.RewardValue)
		end
	end

	return nil, nil
end

function AreaReward.getEarnedStarCount(playerData: PlayerData?, areaId: number): number
	local areaKey = PlayerDataSchema.areaKey(areaId)
	local _, earnedStarCount = PlayerDataSchema.GetAreaProgress(playerData, areaKey)
	return earnedStarCount
end

function AreaReward.isEligible(
	playerData: PlayerData?,
	areaId: number,
	rewardIndex: number,
	entry: AreaData.AreaRewardEntry
): boolean
	if entry.ReqStar <= 0 or entry.RewardId <= 0 then
		return false
	end

	local areaKey = PlayerDataSchema.areaKey(areaId)
	if PlayerDataSchema.IsRewardClaimed(playerData, areaKey, rewardIndex) then
		return false
	end

	return AreaReward.getEarnedStarCount(playerData, areaId) >= entry.ReqStar
end

local function grantAchievement(playerData: PlayerData, achievementId: number)
	if achievementId <= 0 then
		return
	end

	local key = tostring(math.floor(achievementId))
	if playerData.Achievements.ClearIds[key] ~= nil then
		return
	end

	playerData.Achievements.ClearIds[key] = TimeUtil.getCurrentUnixTime()
end

--[[
	별 획득이 반영된 playerData 기준으로 수령 가능한 지역 누적 별 보상을 지급합니다.
	지급된 RewardDataSheet.Id 목록을 반환합니다.
]]
function AreaReward.grantEligibleRewards(playerData: PlayerData, areaId: number): { number }
	local area = AreaData.getArea(areaId)
	if area == nil then
		return {}
	end

	local areaKey = PlayerDataSchema.areaKey(areaId)
	local grantedRewardIds: { number } = {}

	for rewardIndex, entry in area.Rewards do
		if not AreaReward.isEligible(playerData, areaId, rewardIndex, entry) then
			continue
		end

		if not RewardGrantUtil.apply(playerData, entry.RewardId) then
			continue
		end

		PlayerDataSchema.ClaimReward(playerData, areaKey, rewardIndex)
		grantAchievement(playerData, entry.AchievementId)
		table.insert(grantedRewardIds, entry.RewardId)
	end

	return grantedRewardIds
end

function AreaReward.formatGrantedRewardIdsAttribute(rewardIds: { number }): string
	if #rewardIds == 0 then
		return ""
	end

	local tokens: { string } = {}
	for _, rewardId in rewardIds do
		table.insert(tokens, tostring(math.floor(rewardId)))
	end

	return table.concat(tokens, ",")
end

function AreaReward.parseGrantedRewardIdsAttribute(value: unknown): { number }
	local rewardIds: { number } = {}
	if typeof(value) ~= "string" or value == "" then
		return rewardIds
	end

	for token in string.gmatch(value, "[^,]+") do
		local rewardId = tonumber(token)
		if rewardId ~= nil and rewardId > 0 then
			table.insert(rewardIds, math.floor(rewardId))
		end
	end

	return rewardIds
end

return AreaReward
