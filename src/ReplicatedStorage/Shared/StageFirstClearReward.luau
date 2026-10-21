--!strict
--[[
	StageFirstClearReward
	역할: 일반 지역 스테이지를 처음 클리어할 때 RewardDataSheet 보상을 지급합니다.
	      별 기록이 생기기 전에 호출해야 같은 클리어를 다시 지급하지 않습니다.
	      유닛 보상은 RewardGrantUtil.apply 가 빈 덱 칸에 장착합니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local RewardData = require(Data:WaitForChild("RewardData"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

-- 지역 Id, 스테이지 번호 -> RewardDataSheet.Id. 표에 없는 스테이지는 없습니다.
local FIRST_CLEAR_REWARD_IDS: { [number]: { [number]: { number } } } = {
	[1] = {
		[1] = { 10102, 10112 },
		[2] = { 10110 },
	},
}

local StageFirstClearReward = {}

function StageFirstClearReward.getRewardIds(areaId: number, stage: number): { number }
	local stages = FIRST_CLEAR_REWARD_IDS[areaId]
	local rewardIds = if stages ~= nil then stages[stage] else nil
	if rewardIds == nil then
		return {}
	end
	return table.clone(rewardIds)
end

--[[
	아직 클리어하지 않은 스테이지면 최초 보상을 지급하고 RewardDataSheet.Id 목록을 반환합니다.
	이미 별이 있으면 빈 목록입니다.
]]
function StageFirstClearReward.grant(playerData: PlayerData, areaId: number, stage: number): { number }
	local rewardIds = StageFirstClearReward.getRewardIds(areaId, stage)
	if #rewardIds == 0 then
		return {}
	end
	if PlayerDataSchema.IsStageCleared(playerData, PlayerDataSchema.areaKey(areaId), stage) then
		return {}
	end

	local grantedRewardIds: { number } = {}
	for _, rewardId in rewardIds do
		if RewardData.getReward(rewardId) == nil then
			warn(`[StageFirstClearReward] RewardDataSheet.Id({rewardId}) 를 찾지 못했습니다.`)
			continue
		end
		if RewardGrantUtil.apply(playerData, rewardId) then
			table.insert(grantedRewardIds, rewardId)
		end
	end
	return grantedRewardIds
end

return StageFirstClearReward
