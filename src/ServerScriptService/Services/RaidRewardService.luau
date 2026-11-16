--!strict
--[[
	RaidRewardService (Server)
	역할: 레이드 승리 보상 계산입니다. 일반·나이트의 시간·타워 별과 일반 일일 보상은 지급하지 않습니다.
	      구슬 정산 성공 시 UTC 정산일 기준 레이드 일일 보상을 최대 3회 지급합니다.
	      AreaStageDataSheet.ReqOrb 를 모두 차감한 뒤에만 RewardGold 와 Const.RAID_CLEAR_PASS_XP 를 지급합니다.
	      구슬이 부족하면 일부도 차감하지 않고, 골드와 패스 경험치도 지급하지 않습니다.
	      AreaStageDataSheet.FirstClearReward 는 구슬과 관계없이 그 스테이지를 처음 클리어할 때 한 번만 지급합니다.
	      같은 스테이지에 연결된 타이틀도 구슬과 관계없이 지급합니다. 별이 이미 있어도 보유 기록이 없으면 다시 지급합니다.
	      지급 여부는 프로필의 RaidSettled 장부(matchId)로 판정하며, 장부 기록과 보상은 같은 갱신에 들어갑니다.
	      장부에 이미 있는 매치라도 빠졌던 타이틀은 다시 지급합니다.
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
local RaidDailyReward = require(Shared:WaitForChild("RaidDailyReward"))
local RewardRevealLedger = require(Shared:WaitForChild("RewardRevealLedger"))
local StageFirstClearReward = require(Shared:WaitForChild("StageFirstClearReward"))
local TitleProgress = require(Shared:WaitForChild("TitleProgress"))
local TitleRules = require(Shared:WaitForChild("TitleRules"))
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
	DailyRewardId: number,
	TitleRewards: string,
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
		DailyRewardId = 0,
		TitleRewards = "",
	}
end

local function awardTitleBadges(player: Player)
	task.spawn(function()
		local TitleService = require(script.Parent:WaitForChild("TitleService"))
		TitleService.awardLinkedBadges(player)
	end)
end

-- PlayerDataService.update 의 mutate 안에서 부릅니다. yield 하지 않습니다.
-- 같은 matchId 가 장부에 있으면 골드·구슬은 다시 주지 않습니다. 빠졌던 타이틀만 채웁니다.
function RaidRewardService.applyGrant(data: PlayerDataSchema.PlayerData, areaId: number, stage: number, matchId: string, now: number): GrantResult
	local result = RaidRewardService.emptyResult()
	if matchId == "" or not RaidRewardService.isValidStage(areaId, stage) then
		return result
	end
	result.Valid = true
	local stageEntry = AreaStageData.getStage(areaId, stage)
	assert(stageEntry ~= nil)
	-- 별 기록보다 먼저 지급합니다. 이미 클리어한 스테이지도 타이틀이 없으면 여기서 채웁니다.
	result.TitleRewards = TitleRules.formatGrants(TitleProgress.grantForClearedStage(data, stageEntry.Id))
	if RaidSettlementRules.hasSettled(data.RaidSettled, matchId) then
		result.AlreadyProcessed = true
		return result
	end
	local rewardGold = math.max(0, math.floor(stageEntry.RewardGold))
	local reqOrb = Orb.getReqOrb(areaId, stage)
	result.ReqOrb = reqOrb

	-- 설정 검증은 정산 장부를 변경하기 전에 끝냅니다.
	local dailyRewardId, dailyStep = RaidDailyReward.getNextReward(data, now)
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
	local goldAfterBase, _orbAfterSpend = RewardFlyLedger.capture(data)
	result.Gold = math.max(0, goldAfterBase - goldBefore)
	result.PassXp = grantedXp
	-- 기본 클리어 골드만 연출합니다. 일일 추가 골드는 결과 칸과 정산 안내에서만 보여 줍니다.
	RewardFlyLedger.commit(data, `raid:{matchId}`, result.PassXp, goldBefore, orbBefore)
	-- 일반 일일 보상과 독립적이며, 재접속 정산도 동일한 matchId 장부로 보호됩니다.
	if dailyRewardId ~= nil then
		-- 지급 실패는 update의 사본 전체를 폐기하여 재정산할 수 있게 합니다.
		assert(RewardRevealLedger.grantReward(data, dailyRewardId, "RaidDaily"), "Raid daily reward grant failed")
		RaidDailyReward.markClaimed(data, dailyStep, now)
		result.DailyRewardId = dailyRewardId
	end
	return result
end

-- Game 결과 화면용 속성입니다. 피해 0 등 미대상은 ineligible 로 표시합니다.
function RaidRewardService.publishResult(player: Player, result: GrantResult, ineligible: boolean?)
	player:SetAttribute(STAGE_CLEAR_GOLD_ATTRIBUTE, result.Gold)
	player:SetAttribute(STAGE_CLEAR_PASS_XP_ATTRIBUTE, result.PassXp)
	player:SetAttribute(STAGE_CLEAR_ORB_GAIN_ATTRIBUTE, 0)
	player:SetAttribute(STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE, result.OrbShortage)
	player:SetAttribute(STAGE_CLEAR_DAILY_ATTRIBUTE, result.DailyRewardId)
	player:SetAttribute(STAGE_CLEAR_FIRST_ATTRIBUTE, result.FirstRewardIds)
	player:SetAttribute(STAGE_CLEAR_AREA_ATTRIBUTE, "")
	player:SetAttribute(STAGE_CLEAR_LOBBY_ONLY_ATTRIBUTE, false)
	player:SetAttribute(STAGE_CLEAR_RAID_INELIGIBLE_ATTRIBUTE, ineligible == true)
	player:SetAttribute(TitleRules.RESULT_ATTRIBUTE, result.TitleRewards)
	if result.TitleRewards ~= "" then
		awardTitleBadges(player)
	end
end

-- 보스 피해가 없어 보상 정산 대상이 아닌 참가자에게도 클리어 타이틀을 지급합니다.
function RaidRewardService.grantClearTitle(player: Player, areaId: number, stage: number)
	if player.Parent == nil or not RaidRewardService.isValidStage(areaId, stage) then
		return
	end
	local stageEntry = AreaStageData.getStage(areaId, stage)
	if stageEntry == nil then
		return
	end
	local PlayerDataService = require(script.Parent:WaitForChild("PlayerDataService"))
	local lines: { TitleRules.GrantLine } = {}
	local updated = PlayerDataService.update(player, function(draft)
		lines = TitleProgress.grantForClearedStage(draft, stageEntry.Id)
	end)
	if updated == nil then
		return
	end
	local titleRewards = TitleRules.formatGrants(lines)
	player:SetAttribute(TitleRules.RESULT_ATTRIBUTE, titleRewards)
	if titleRewards == "" then
		return
	end
	local titleIds = {}
	for _, line in lines do
		table.insert(titleIds, tostring(line.TitleId))
	end
	print(
		`[RaidRewardService] {player.Name} Area {areaId} Stage {stage} 타이틀 획득: `
			.. table.concat(titleIds, ", ")
	)
	task.spawn(PlayerDataService.saveNow, player)
	awardTitleBadges(player)
end

return RaidRewardService
