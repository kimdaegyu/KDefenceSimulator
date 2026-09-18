--!strict
--[[
	StageClearGoldService (Server)
	역할: StageClear(Blue 승리) 시 AreaStageDataSheet.RewardGold 만큼 골드를 지급합니다.
	      구슬이 1개 이상이면 1개를 소모하고 RewardGold * IngameConstants.Orb.ClearGoldMultiplier 골드를 지급합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local STAGE_CLEAR_GOLD_ATTRIBUTE = "StageClearRewardGold"
local STAGE_CLEAR_ORB_CONSUMED_ATTRIBUTE = "StageClearOrbConsumed"

local StageClearGoldService = {}

StageClearGoldService.AttributeName = STAGE_CLEAR_GOLD_ATTRIBUTE
StageClearGoldService.OrbConsumedAttributeName = STAGE_CLEAR_ORB_CONSUMED_ATTRIBUTE

function StageClearGoldService.grantAfterStageClear(player: Player, areaId: number, stage: number): number
	local stageEntry = AreaStageData.getStage(areaId, stage)
	if stageEntry == nil then
		warn(
			`[StageClearGoldService] {player.Name} Area {areaId} Stage {stage} 골드 지급을 건너뜁니다. AreaStageDataSheet 행이 없습니다.`
		)
		return 0
	end

	local rewardGold = math.floor(stageEntry.RewardGold)
	if rewardGold <= 0 then
		return 0
	end

	local goldGranted = 0
	local consumedOrb = false

	local updated = PlayerDataService.update(player, function(data)
		local multiplier = 1
		if RewardGrantUtil.tryConsumeItem(data, Constants.ItemId.Orb, 1) then
			consumedOrb = true
			multiplier = math.max(1, math.floor(IngameConstants.Orb.ClearGoldMultiplier))
		end

		goldGranted = rewardGold * multiplier
		RewardGrantUtil.grantGold(data, goldGranted)
	end)

	if updated == nil then
		warn(`[StageClearGoldService] {player.Name} 스테이지 클리어 골드 지급을 건너뜁니다. 데이터가 로드되지 않았습니다.`)
		return 0
	end

	if consumedOrb then
		print(
			`[StageClearGoldService] {player.Name} Area {areaId} Stage {stage} 구슬 1개 소모, 골드 {goldGranted} 지급`
		)
		player:SetAttribute(STAGE_CLEAR_ORB_CONSUMED_ATTRIBUTE, 1)
	else
		print(`[StageClearGoldService] {player.Name} Area {areaId} Stage {stage} 골드 {goldGranted} 지급`)
	end

	player:SetAttribute(STAGE_CLEAR_GOLD_ATTRIBUTE, goldGranted)
	return goldGranted
end

return StageClearGoldService
