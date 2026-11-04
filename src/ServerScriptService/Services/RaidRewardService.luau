--!strict
--[[
	RaidRewardService (Server)
	역할: 레이드 승리 보상 계산입니다. 일반·나이트의 시간·타워 별과 일일 보상은 지급하지 않습니다.
	      AreaStageDataSheet.ReqOrb 를 모두 차감한 뒤에만 RewardGold 와 Const.RAID_CLEAR_PASS_XP 를 지급합니다.
	      구슬이 부족하면 일부도 차감하지 않고, 골드와 패스 경험치도 지급하지 않습니다.
	      AreaStageDataSheet.FirstClearReward 는 구슬과 관계없이 그 스테이지를 처음 클리어할 때 한 번만 지급합니다.
	      지급 여부는 프로필의 RaidSettled 장부(matchId)로 판정하며, 장부 기록과 보상은 같은 갱신에 들어갑니다.
	      실제 지급 시점·대상·기한은 RaidSettlementService 가 정합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
local AreaReward = require(Shared:WaitForChild("AreaReward"))
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local Orb = require(Shared:WaitForChild("Orb"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local RaidSettlementRules = require(Shared:WaitForChild("RaidSettlementRules"))
local RewardFlyLedger = require(Shared:WaitForChild("RewardFlyLedger"))
local StageFirstClearReward = require(Shared:WaitForChild("StageFirstClearReward"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))

local STAGE_CLEAR_GOLD_ATTRIBUTE = "StageClearRewardGold"
local STAGE_CLEAR_PASS_XP_ATTRIBUTE = "StageClearPassXP"
local STAGE_CLEAR_ORB_GAIN_ATTRIBUTE = "StageClearRewardOrb"
local STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE = "StageClearOrbShortage"
local STAGE_CLEAR_DAILY_ATTRIBUTE = "StageClearDailyRewardId"
local STAGE_CLEAR_FIRST_ATTRIBUTE = "StageClearFirstRewardIds"
local STAGE_CLEAR_AREA_ATTRIBUTE = "StageClearAreaRewardIds"
local STAGE_CLEAR_LOBBY_ONLY_ATTRIBUTE = "StageClearLobbyOnly"
local STAGE_CLEAR_RAID_INELIGIBLE_ATTRIBUTE = "StageClearRaidIneligible"

export type GrantResult = {
	Valid: boolean,
	AlreadyProcessed: boolean,
	OrbSpent: boolean,
	ReqOrb: number,
	OrbShortage: number,
	Gold: number,
	PassXp: number,
	FirstRewardIds: string,
}

local RaidRewardService = {}

function RaidRewardService.isValidStage(areaId: number, stage: number): boolean
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Raid and AreaStageData.getStage(areaId, stage) ~= nil
end

function RaidRewardService.emptyResult(): GrantResult
	return {
		Valid = false,
		AlreadyProcessed = false,
		OrbSpent = false,
		ReqOrb = 0,
		OrbShortage = 0,
		Gold = 0,
		PassXp = 0,
		FirstRewardIds = "",
	}
end

-- PlayerDataService.update 의 mutate 안에서 부릅니다. yield 하지 않습니다.
-- 같은 matchId 가 장부에 있으면 아무것도 바꾸지 않고 AlreadyProcessed 를 돌려줍니다.
function RaidRewardService.applyGrant(data: PlayerDataSchema.PlayerData, areaId: number, stage: number, matchId: string, now: number): GrantResult
	local result = RaidRewardService.emptyResult()
	if matchId == "" or not RaidRewardService.isValidStage(areaId, stage) then
		return result
	end
	result.Valid = true
	if RaidSettlementRules.hasSettled(data.RaidSettled, matchId) then
		result.AlreadyProcessed = true
		return result
	end
	local stageEntry = AreaStageData.getStage(areaId, stage)
	assert(stageEntry ~= nil)
	local rewardGold = math.max(0, math.floor(stageEntry.RewardGold))
	local reqOrb = Orb.getReqOrb(areaId, stage)
	result.ReqOrb = reqOrb

	RaidSettlementRules.addSettled(data.RaidSettled, matchId, now)
	data.Account.LastStageClearMatchId = matchId
	local grantedIds = StageFirstClearReward.grant(data, areaId, stage)
	AreaStageStars.grantEarnedStars(data, PlayerDataSchema.areaKey(areaId), stage, { 1 })
	result.FirstRewardIds = AreaReward.formatGrantedRewardIdsAttribute(grantedIds)

	Orb.reconcileChargeOnLoad(data, now)
	result.OrbSpent = RewardGrantUtil.MinusItem(data, Constants.ItemId.Orb, reqOrb)
	if not result.OrbSpent then
		result.OrbShortage = reqOrb
		return result
	end

	-- 차감 뒤의 잔액을 기준으로 잡아, 충전으로 늘어난 구슬을 클리어 획득으로 세지 않습니다.
	local goldBefore, orbBefore = RewardFlyLedger.capture(data)
	if rewardGold > 0 then
		RewardGrantUtil.AddItem(data, Constants.ItemId.Gold, rewardGold)
	end
	local _, grantedXp = PassProgress.addRaidClearXp(data, now)
	local goldAfter, _orbAfter = RewardFlyLedger.capture(data)
	result.Gold = math.max(0, goldAfter - goldBefore)
	result.PassXp = grantedXp
	RewardFlyLedger.commit(data, `raid:{matchId}`, result.PassXp, goldBefore, orbBefore)
	return result
end

-- Game 결과 화면용 속성입니다. 피해 0 등 미대상은 ineligible 로 표시합니다.
function RaidRewardService.publishResult(player: Player, result: GrantResult, ineligible: boolean?)
	player:SetAttribute(STAGE_CLEAR_GOLD_ATTRIBUTE, result.Gold)
	player:SetAttribute(STAGE_CLEAR_PASS_XP_ATTRIBUTE, result.PassXp)
	player:SetAttribute(STAGE_CLEAR_ORB_GAIN_ATTRIBUTE, 0)
	player:SetAttribute(STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE, result.OrbShortage)
	player:SetAttribute(STAGE_CLEAR_DAILY_ATTRIBUTE, 0)
	player:SetAttribute(STAGE_CLEAR_FIRST_ATTRIBUTE, result.FirstRewardIds)
	player:SetAttribute(STAGE_CLEAR_AREA_ATTRIBUTE, "")
	player:SetAttribute(STAGE_CLEAR_LOBBY_ONLY_ATTRIBUTE, false)
	player:SetAttribute(STAGE_CLEAR_RAID_INELIGIBLE_ATTRIBUTE, ineligible == true)
end

return RaidRewardService
