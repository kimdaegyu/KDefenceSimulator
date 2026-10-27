--!strict
--[[
	ElementDungeonRewardService (Server)
	역할: 속성 던전 승리 정산입니다. 일반·나이트의 별·영구 첫 클리어 기록은 쓰지 않습니다.
	      반복 보상은 해당 스테이지 ReqOrb 가 모두 있을 때만 골드와 패스 XP 를 지급합니다.
	      FirstClearReward 는 오브가 부족해도, 같은 지역에서 이번 주 미수령인 선택 단계 이하를 모두 지급합니다.
	      주차는 승리를 확정한 시각의 UTC 월요일입니다. 같은 매치 ID 재시도는 그 시각의 결과를 다시 지급하지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local ElementDungeonProgress = require(Shared:WaitForChild("ElementDungeonProgress"))
local Enums = require(Shared:WaitForChild("Enums"))
local Orb = require(Shared:WaitForChild("Orb"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local RewardFlyLedger = require(Shared:WaitForChild("RewardFlyLedger"))
local RewardRevealLedger = require(Shared:WaitForChild("RewardRevealLedger"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local RewardData = require(Data:WaitForChild("RewardData"))
local AreaReward = require(Shared:WaitForChild("AreaReward"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local STAGE_CLEAR_GOLD_ATTRIBUTE = "StageClearRewardGold"
local STAGE_CLEAR_PASS_XP_ATTRIBUTE = "StageClearPassXP"
local STAGE_CLEAR_ORB_GAIN_ATTRIBUTE = "StageClearRewardOrb"
local STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE = "StageClearOrbShortage"
local STAGE_CLEAR_DAILY_ATTRIBUTE = "StageClearDailyRewardId"
local STAGE_CLEAR_FIRST_ATTRIBUTE = "StageClearFirstRewardIds"
local STAGE_CLEAR_AREA_ATTRIBUTE = "StageClearAreaRewardIds"
local STAGE_CLEAR_LOBBY_ONLY_ATTRIBUTE = "StageClearLobbyOnly"

local ElementDungeonRewardService = {}

local function publishResult(player: Player, settlement: {
	RepeatGold: number,
	PassXp: number,
	OrbShortage: number,
	DailyRewardId: number,
	FirstRewardIds: string,
})
	player:SetAttribute(STAGE_CLEAR_GOLD_ATTRIBUTE, settlement.RepeatGold)
	player:SetAttribute(STAGE_CLEAR_PASS_XP_ATTRIBUTE, settlement.PassXp)
	player:SetAttribute(STAGE_CLEAR_ORB_GAIN_ATTRIBUTE, 0)
	player:SetAttribute(STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE, settlement.OrbShortage)
	player:SetAttribute(STAGE_CLEAR_DAILY_ATTRIBUTE, settlement.DailyRewardId)
	player:SetAttribute(STAGE_CLEAR_FIRST_ATTRIBUTE, settlement.FirstRewardIds)
	player:SetAttribute(STAGE_CLEAR_AREA_ATTRIBUTE, "")
	player:SetAttribute(STAGE_CLEAR_LOBBY_ONLY_ATTRIBUTE, false)
end

local function clearResult(player: Player)
	publishResult(player, {
		RepeatGold = 0,
		PassXp = 0,
		OrbShortage = 0,
		DailyRewardId = 0,
		FirstRewardIds = "",
	})
end

function ElementDungeonRewardService.grantAfterVictory(
	player: Player,
	areaId: number,
	stage: number,
	matchId: string,
	victoryUnix: number
)
	clearResult(player)
	if matchId == "" then
		warn(`[ElementDungeonRewardService] {player.Name} 매치 ID 가 없어 속성 던전 보상을 건너뜁니다.`)
		return
	end

	local area = AreaData.getArea(areaId)
	if area == nil or area.AreaType ~= Enums.AreaType.Element then
		warn(`[ElementDungeonRewardService] Area {areaId} 는 속성 던전이 아닙니다.`)
		return
	end
	if AreaStageData.getStage(areaId, stage) == nil then
		warn(`[ElementDungeonRewardService] Area {areaId} Stage {stage} 행이 없습니다.`)
		return
	end

	local alreadyProcessed = false
	local settlement = {
		RepeatGold = 0,
		PassXp = 0,
		OrbShortage = 0,
		DailyRewardId = 0,
		FirstRewardIds = "",
	}

	local updated = PlayerDataService.update(player, function(data)
		if data.Account.LastStageClearMatchId == matchId then
			alreadyProcessed = true
			local saved = data.ElementDungeons.LastSettlement
			if saved.MatchId == matchId then
				settlement = {
					RepeatGold = saved.RepeatGold,
					PassXp = saved.PassXp,
					OrbShortage = saved.OrbShortage,
					DailyRewardId = saved.DailyRewardId,
					FirstRewardIds = saved.FirstRewardIds,
				}
			end
			return
		end

		ElementDungeonProgress.roll(data, victoryUnix)
		data.Account.LastStageClearMatchId = matchId
		local weekId = TimeUtil.getUtcWeekId(victoryUnix)
		ElementDungeonProgress.markCleared(data, areaId, stage, victoryUnix)

		local stageEntry = AreaStageData.getStage(areaId, stage)
		local rewardGold = if stageEntry ~= nil then math.max(0, math.floor(stageEntry.RewardGold)) else 0
		local reqOrb = Orb.getReqOrb(areaId, stage)
		Orb.reconcileChargeOnLoad(data, victoryUnix)
		local goldBefore, orbBefore = RewardFlyLedger.capture(data)
		local orbSpent = RewardGrantUtil.MinusItem(data, Constants.ItemId.Orb, reqOrb)
		local passXp = 0
		if orbSpent then
			if rewardGold > 0 and RewardGrantUtil.AddItem(data, Constants.ItemId.Gold, rewardGold) then
				settlement.RepeatGold = rewardGold
			end
			local _, grantedXp = PassProgress.addStageClearXp(data, victoryUnix)
			passXp = grantedXp
			settlement.PassXp = passXp
		else
			settlement.OrbShortage = reqOrb
		end

		local grantedIds: { number } = {}
		for _, entry in AreaStageData.getSortedStages(areaId) do
			if entry.StageId > stage then
				continue
			end
			if ElementDungeonProgress.isClaimed(data, areaId, entry.StageId, victoryUnix) then
				continue
			end
			local rewardId = math.floor(entry.FirstClearReward)
			if rewardId <= 0 then
				continue
			end
			if RewardData.getReward(rewardId) == nil then
				warn(
					`[ElementDungeonRewardService] Area {areaId} Stage {entry.StageId} FirstClearReward({rewardId}) 를 RewardDataSheet 에서 찾지 못했습니다.`
				)
				continue
			end
			if not RewardRevealLedger.grantReward(data, rewardId, "ElementFirstClear") then
				warn(
					`[ElementDungeonRewardService] Area {areaId} Stage {entry.StageId} FirstClearReward({rewardId}) 지급에 실패했습니다.`
				)
				continue
			end
			ElementDungeonProgress.markClaimed(data, areaId, entry.StageId, victoryUnix)
			table.insert(grantedIds, rewardId)
		end
		settlement.FirstRewardIds = AreaReward.formatGrantedRewardIdsAttribute(grantedIds)
		RewardFlyLedger.commit(data, `element:{matchId}`, passXp, goldBefore, orbBefore)

		DailyReward.resetIfNeeded(data)
		local dailyRewardId = DailyReward.getNextRewardId(data)
		if dailyRewardId ~= nil then
			local dailyGoldBefore, dailyOrbBefore = RewardFlyLedger.capture(data)
			if RewardRevealLedger.grantReward(data, dailyRewardId, "Daily") then
				DailyReward.markClaimed(data, dailyRewardId)
				settlement.DailyRewardId = dailyRewardId
				RewardFlyLedger.commit(
					data,
					`daily:{dailyRewardId}:{data.Account.LastDailyReset}`,
					0,
					dailyGoldBefore,
					dailyOrbBefore
				)
			end
		end

		data.ElementDungeons.LastSettlement = {
			MatchId = matchId,
			WeekId = weekId,
			RepeatGold = settlement.RepeatGold,
			PassXp = settlement.PassXp,
			OrbShortage = settlement.OrbShortage,
			DailyRewardId = settlement.DailyRewardId,
			FirstRewardIds = settlement.FirstRewardIds,
		}
	end)

	if updated == nil then
		warn(`[ElementDungeonRewardService] {player.Name} 속성 던전 보상을 건너뜁니다. 데이터가 로드되지 않았습니다.`)
		return
	end

	publishResult(player, settlement)
	task.spawn(PlayerDataService.saveNow, player)
	if alreadyProcessed then
		warn(`[ElementDungeonRewardService] {player.Name} 매치 {matchId} 속성 던전 보상은 이미 처리되었습니다.`)
	end
end

return ElementDungeonRewardService
