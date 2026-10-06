--!strict
--[[
	StageClearGoldService (Server)
	역할: StageClear(Blue 승리) 시 AreaStageDataSheet.RewardGold 만큼 골드를 지급합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local STAGE_CLEAR_GOLD_ATTRIBUTE = "StageClearRewardGold"

local StageClearGoldService = {}

StageClearGoldService.AttributeName = STAGE_CLEAR_GOLD_ATTRIBUTE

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

	local updated = PlayerDataService.update(player, function(data)
		if RewardGrantUtil.AddItem(data, Constants.ItemId.Gold, rewardGold) then
			goldGranted = rewardGold
		end
	end)

	if updated == nil then
		warn(`[StageClearGoldService] {player.Name} 스테이지 클리어 골드 지급을 건너뜁니다. 데이터가 로드되지 않았습니다.`)
		return 0
	end

	print(`[StageClearGoldService] {player.Name} Area {areaId} Stage {stage} 골드 {goldGranted} 지급`)
	player:SetAttribute(STAGE_CLEAR_GOLD_ATTRIBUTE, goldGranted)
	return goldGranted
end

return StageClearGoldService
