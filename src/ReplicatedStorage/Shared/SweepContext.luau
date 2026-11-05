--!strict
--[[
	SweepContext
	역할: 플레이어 데이터와 스테이지 시트에서 소탕 스냅샷을 만듭니다.
	      별은 선택한 지역 키만 세므로 일반과 나이트가 섞이지 않습니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")

local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local Constants = require(Shared:WaitForChild("Constants"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local Orb = require(Shared:WaitForChild("Orb"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local SweepRules = require(Shared:WaitForChild("SweepRules"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local ItemData = require(Data:WaitForChild("ItemData"))

export type PlayerData = PlayerDataSchema.PlayerData
export type Wallet = SweepRules.Wallet

local SweepContext = {}

function SweepContext.countStars(data: PlayerData?, areaId: number, stage: number): number
	if data == nil or areaId ~= math.floor(areaId) or stage ~= math.floor(stage) then
		return 0
	end
	local areaKey = PlayerDataSchema.areaKey(areaId)
	local stars = 0
	for starIndex = 1, AreaStageStars.StarCount do
		if PlayerDataSchema.IsStarEarned(data, areaKey, stage, starIndex) then
			stars += 1
		end
	end
	return stars
end

function SweepContext.findReceipt(data: PlayerData, requestId: number): PlayerDataSchema.SweepReceipt?
	for _, receipt in data.Account.SweepReceipts do
		if receipt.RequestId == requestId then
			return receipt
		end
	end
	return nil
end

function SweepContext.wallet(data: PlayerData, areaId: number, stage: number, now: number, dateStamp: number): Wallet
	local limit = IngameConstants.Sweep.DailyLimit
	local area = AreaData.getArea(areaId)
	local modeOk = area ~= nil and (area.AreaType == Enums.AreaType.Normal or area.AreaType == Enums.AreaType.Night)
	local stageEntry = AreaStageData.getStage(areaId, stage)
	local stageOk = false
	local costEach = 0
	local clearGold = 0
	if stageEntry ~= nil and stageEntry.RewardGold >= 0 and stageEntry.ReqOrb >= 0 then
		stageOk = true
		costEach = Orb.getReqOrb(areaId, stage)
		clearGold = math.floor(stageEntry.RewardGold)
	end
	local freeOrb, paidOrb = Orb.peekSpendable(data, now)
	local goldItem = ItemData.getItem(Constants.ItemId.Gold)
	local goldMax = if goldItem ~= nil then goldItem.MaxCount else data.Items.Gold
	local passEach = 0
	if PassProgress.getActivePassId(now) ~= nil then
		passEach = PassProgress.getStageClearXp()
	end

	return {
		ModeOk = modeOk,
		StageOk = stageOk,
		CanEnter = AreaProgress.canEnter(data, areaId, stage),
		Stars = SweepContext.countStars(data, areaId, stage),
		CostEach = costEach,
		ClearGoldEach = clearGold,
		PassXpEach = passEach,
		FreeOrb = freeOrb,
		PaidOrb = paidOrb,
		Gold = math.max(0, math.floor(data.Items.Gold)),
		GoldMax = goldMax,
		Remaining = SweepRules.remainingAttempts(data.Account.SweepDate, data.Account.SweepCount, dateStamp, limit),
		Limit = limit,
		DailyLeft = DailyReward.unclaimedIds(data, dateStamp),
	}
end

return SweepContext
