--!strict
--[[
	RewardData
	역할: 보상 상자 Config. RewardDataSheet.csv에서 로드합니다.
	      Fix* 값이 0 이면 해당 고정 보상은 지급하지 않습니다.
	      BoxGrade 1~5 는 계정 레벨을 반영한 상자 지급에 사용합니다. 0 이면 상자 없음.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type RewardStats = {
	FixUnitId: number,
	FixUnitPartCount: number,
	FixItemId: number,
	FixItemCount: number,
	BoxGrade: number,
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
