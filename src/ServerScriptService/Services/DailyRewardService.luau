--!strict
--[[
	DailyRewardService (Server)
	역할: StageClear(Blue 승리) 시 UTC 0 기준 일일 보상을 순차 지급합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local RewardFlyLedger = require(Shared:WaitForChild("RewardFlyLedger"))
local RewardRevealLedger = require(Shared:WaitForChild("RewardRevealLedger"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local DailyRewardService = {}

local function grantToPlayer(player: Player)
	local grantedRewardId: number? = nil

	local updated = PlayerDataService.update(player, function(data)
		DailyReward.resetIfNeeded(data)

		local rewardId = DailyReward.getNextRewardId(data)
		if rewardId == nil then
			return
		end

		local goldBefore, orbBefore = RewardFlyLedger.capture(data)
		if not RewardRevealLedger.grantReward(data, rewardId, "Daily") then
			return
		end

		DailyReward.markClaimed(data, rewardId)
		grantedRewardId = rewardId
		RewardFlyLedger.commit(data, `daily:{rewardId}:{data.Account.LastDailyReset}`, 0, goldBefore, orbBefore)
	end)

	if updated == nil then
		warn(`[DailyRewardService] {player.Name} 일일 보상 지급을 건너뜁니다. 데이터가 로드되지 않았습니다.`)
		return
	end

	if grantedRewardId ~= nil then
		print(`[DailyRewardService] {player.Name} StageClear 일일 보상 {grantedRewardId} 지급`)
		player:SetAttribute("StageClearDailyRewardId", grantedRewardId)
	end
end

--[[
	인게임 StageClear 시점에 Blue 팀 전원에게 다음 일일 보상을 지급합니다.
	오늘 4회를 모두 받았으면 아무 것도 주지 않습니다.
]]
function DailyRewardService.grantOnStageClear()
	for _, player in Players:GetPlayers() do
		local teamType = player:GetAttribute("TeamType")
		if teamType ~= nil and teamType ~= Enums.TeamType.Blue then
			continue
		end
		if player:GetAttribute("EntryAdmitted") ~= true then
			continue
		end

		grantToPlayer(player)
	end
end

return DailyRewardService
