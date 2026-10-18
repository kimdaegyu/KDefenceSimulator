--!strict
--[[
	StageClearGoldService (Server)
	역할: StageClear(Blue 승리) 시 스테이지 구슬을 차감하고, 차감에 성공한 경우에만
	      AreaStageDataSheet.RewardGold 골드와 Const.PASS_STAGE_CLEAR_XP 패스 경험치를 지급합니다.
	      구슬이 부족하면 일부만 차감하지 않고 골드·경험치도 지급하지 않습니다.
	      같은 매치 ID 는 한 번만 처리합니다(Account.LastStageClearMatchId).
	      StageClearOrbShortage 속성: 구슬 부족으로 미지급이면 필요 구슬 수, 아니면 0.
	      별 보상·일일 보상은 이 서비스의 성공 여부와 관계없이 각 서비스가 지급합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local Orb = require(Shared:WaitForChild("Orb"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local RewardFlyLedger = require(Shared:WaitForChild("RewardFlyLedger"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local STAGE_CLEAR_GOLD_ATTRIBUTE = "StageClearRewardGold"
local STAGE_CLEAR_PASS_XP_ATTRIBUTE = "StageClearPassXP"
local STAGE_CLEAR_ORB_GAIN_ATTRIBUTE = "StageClearRewardOrb"
local STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE = "StageClearOrbShortage"

local StageClearGoldService = {}

StageClearGoldService.AttributeName = STAGE_CLEAR_GOLD_ATTRIBUTE
StageClearGoldService.PassXpAttributeName = STAGE_CLEAR_PASS_XP_ATTRIBUTE
StageClearGoldService.OrbGainAttributeName = STAGE_CLEAR_ORB_GAIN_ATTRIBUTE
StageClearGoldService.OrbShortageAttributeName = STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE

function StageClearGoldService.grantAfterStageClear(player: Player, areaId: number, stage: number, matchId: string): number
	player:SetAttribute(STAGE_CLEAR_GOLD_ATTRIBUTE, 0)
	player:SetAttribute(STAGE_CLEAR_PASS_XP_ATTRIBUTE, 0)
	player:SetAttribute(STAGE_CLEAR_ORB_GAIN_ATTRIBUTE, 0)
	player:SetAttribute(STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE, 0)

	if matchId == "" then
		warn(`[StageClearGoldService] {player.Name} 매치 ID 가 없어 클리어 보상을 건너뜁니다.`)
		return 0
	end

	local stageEntry = AreaStageData.getStage(areaId, stage)
	if stageEntry == nil then
		warn(
			`[StageClearGoldService] {player.Name} Area {areaId} Stage {stage} 클리어 보상을 건너뜁니다. AreaStageDataSheet 행이 없습니다.`
		)
		return 0
	end

	local rewardGold = math.max(0, math.floor(stageEntry.RewardGold))
	local reqOrb = Orb.getReqOrb(areaId, stage)
	local now = TimeUtil.getCurrentUnixTime()

	local alreadyProcessed = false
	local orbSpent = false
	local goldGranted = 0
	local orbGranted = 0
	local passXpGranted = 0
	local passId: number? = nil

	local updated = PlayerDataService.update(player, function(data)
		if data.Account.LastStageClearMatchId == matchId then
			alreadyProcessed = true
			return
		end
		data.Account.LastStageClearMatchId = matchId

		Orb.reconcileChargeOnLoad(data, now)
		orbSpent = RewardGrantUtil.MinusItem(data, Constants.ItemId.Orb, reqOrb)
		if not orbSpent then
			return
		end

		-- 차감 뒤의 잔액을 기준으로 잡아, 충전으로 늘어난 구슬을 클리어 획득으로 세지 않습니다.
		local goldBefore, orbBefore = RewardFlyLedger.capture(data)
		if rewardGold > 0 then
			RewardGrantUtil.AddItem(data, Constants.ItemId.Gold, rewardGold)
		end
		passId, passXpGranted = PassProgress.addStageClearXp(data, now)
		-- 구슬 차감과 획득이 같은 갱신에 있으므로, 획득량은 잔액 차이 중 증가분입니다.
		local goldAfter, orbAfter = RewardFlyLedger.capture(data)
		goldGranted = math.max(0, goldAfter - goldBefore)
		orbGranted = math.max(0, orbAfter - orbBefore)
		RewardFlyLedger.commit(data, `stage:{matchId}`, passXpGranted, goldBefore, orbBefore)
	end)

	if updated == nil then
		warn(`[StageClearGoldService] {player.Name} 스테이지 클리어 보상을 건너뜁니다. 데이터가 로드되지 않았습니다.`)
		return 0
	end

	if alreadyProcessed then
		warn(`[StageClearGoldService] {player.Name} 매치 {matchId} 클리어 보상은 이미 처리되었습니다.`)
		return 0
	end

	-- 결과 처리 루프가 DataStore 응답을 기다리지 않도록 저장은 따로 돌립니다.
	task.spawn(PlayerDataService.saveNow, player)

	if not orbSpent then
		print(`[StageClearGoldService] {player.Name} Area {areaId} Stage {stage} 구슬 부족(필요 {reqOrb}) - 골드·패스 경험치 미지급`)
		player:SetAttribute(STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE, reqOrb)
		return 0
	end

	print(
		`[StageClearGoldService] {player.Name} Area {areaId} Stage {stage} 구슬 {reqOrb} 차감, 골드 {goldGranted}, 패스({passId or "-"}) 경험치 {passXpGranted} 지급`
	)
	player:SetAttribute(STAGE_CLEAR_GOLD_ATTRIBUTE, goldGranted)
	player:SetAttribute(STAGE_CLEAR_PASS_XP_ATTRIBUTE, passXpGranted)
	player:SetAttribute(STAGE_CLEAR_ORB_GAIN_ATTRIBUTE, orbGranted)
	return goldGranted
end

return StageClearGoldService
