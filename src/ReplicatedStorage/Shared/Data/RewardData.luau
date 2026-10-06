--!strict
--[[
	RewardData
	역할: 보상 Config. RewardDataSheet.xlsx에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))

export type RewardStats = {
	RewardType: Enums.RewardType,
	-- Item: ItemDataSheet.Id. Unit: 사용하지 않습니다.
	RewardId: number,
	-- Item: 수량. Unit: UnitDataSheet.Id.
	RewardValue: number,
	desc: string,
}

local RewardData = {}

RewardData.Rewards = DataLoader.loadRewardRows() :: { [number]: RewardStats }

function RewardData.getReward(rewardId: number): RewardStats?
	return RewardData.Rewards[rewardId]
end

function RewardData.getAllRewardIds(): { number }
	local rewardIds = {}
	for rewardId in RewardData.Rewards do
		table.insert(rewardIds, rewardId)
	end
	table.sort(rewardIds)
	return rewardIds
end

return RewardData
