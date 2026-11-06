--!strict
-- 일반 일일 보상과 독립된 UTC 정산일 기준 레이드 보상입니다.
-- 같은 RewardId를 여러 단계에 설정할 수 있으므로 단계 수로 기록합니다.
local Shared = script.Parent
local ConstData = require(Shared:WaitForChild("Data"):WaitForChild("ConstData"))
local RewardData = require(Shared:WaitForChild("Data"):WaitForChild("RewardData"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

local RaidDailyReward = {}
RaidDailyReward.STEPS = 3

function RaidDailyReward.getRewardId(step: number): number
	assert(step >= 1 and step <= RaidDailyReward.STEPS and step == math.floor(step))
	local id = ConstData.getNumber(`RAID_DAILY_REWARD_STEP_{step}`)
	assert(id ~= nil and id > 0 and id == math.floor(id), "Invalid raid daily reward constant")
	assert(RewardData.getReward(id) ~= nil, "Missing raid daily reward")
	return id
end

function RaidDailyReward.getClaimedCount(data: PlayerDataSchema.PlayerData?, unix: number): number
	if data == nil or data.Account.LastRaidDailyReset ~= TimeUtil.dateStampFromUnix(unix) then
		return 0
	end
	return math.clamp(data.Account.RaidDailyClaimedCount, 0, RaidDailyReward.STEPS)
end

function RaidDailyReward.getNextReward(data: PlayerDataSchema.PlayerData, unix: number): (number?, number)
	local step = RaidDailyReward.getClaimedCount(data, unix) + 1
	if step > RaidDailyReward.STEPS then
		return nil, step
	end
	return RaidDailyReward.getRewardId(step), step
end

function RaidDailyReward.markClaimed(data: PlayerDataSchema.PlayerData, step: number, unix: number)
	data.Account.LastRaidDailyReset = TimeUtil.dateStampFromUnix(unix)
	data.Account.RaidDailyClaimedCount = step
end

return RaidDailyReward
