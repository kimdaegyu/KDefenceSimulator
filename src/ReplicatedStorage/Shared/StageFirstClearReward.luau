--!strict
--[[
	StageFirstClearReward
	역할: 지역 마지막 스테이지를 처음 클리어할 때 AreaDataSheet.ClearReward 를 지급합니다.
	      별 기록이 생기기 전에 호출해야 같은 클리어를 다시 지급하지 않습니다.
	      유닛 보상은 RewardGrantUtil.apply 가 빈 덱 칸에 장착합니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local RewardData = require(Data:WaitForChild("RewardData"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local StageFirstClearReward = {}

function StageFirstClearReward.getRewardIds(areaId: number, stage: number): { number }
	if stage ~= AreaStageData.getMaxStage(areaId) then
		return {}
	end

	local area = AreaData.getArea(areaId)
	if area == nil or area.ClearReward <= 0 then
		return {}
	end

	return { math.floor(area.ClearReward) }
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
