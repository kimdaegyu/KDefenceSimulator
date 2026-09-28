--!strict
--[[
	RewardGrantUtil
	역할: RewardDataSheet 보상과 직접 아이템 지급/소모를 PlayerData 에 즉시 반영합니다.
]]

local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")

local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local Orb = require(Shared:WaitForChild("Orb"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local RewardData = require(Data:WaitForChild("RewardData"))
local ItemData = require(Data:WaitForChild("ItemData"))
local UnitData = require(Data:WaitForChild("UnitData"))

export type PlayerData = PlayerDataSchema.PlayerData

local DEFAULT_UNIT_RECORD = {
	Level = 1,
	TotalFragments = 0,
	RemainingFragments = 0,
}

local RewardGrantUtil = {}

local function clampItemCount(itemId: number, count: number): number
	local item = ItemData.getItem(itemId)
	if item == nil then
		return math.max(0, count)
	end

	return math.clamp(count, item.MinCount, item.MaxCount)
end

local function getStoredItemCount(playerData: PlayerData, itemId: number): number?
	if itemId == Constants.ItemId.Gold then
		return playerData.Items.Gold
	elseif itemId == Constants.ItemId.Ruby then
		return playerData.Items.Ruby
	elseif itemId == Constants.ItemId.AuraShard then
		return playerData.Items.AuraShard
	elseif itemId == Constants.ItemId.CommonShardTicket then
		return playerData.Items.CommonShardTicket
	elseif itemId == Constants.ItemId.RareShardTicket then
		return playerData.Items.RareShardTicket
	elseif itemId == Constants.ItemId.EpicShardTicket then
		return playerData.Items.EpicShardTicket
	elseif itemId == Constants.ItemId.LegendaryShardTicket then
		return playerData.Items.LegendaryShardTicket
	elseif itemId == Constants.ItemId.ChampionShardTicket then
		return playerData.Items.ChampionShardTicket
	elseif itemId == Constants.ItemId.Orb then
		return playerData.Items.Orb
	elseif itemId == Constants.ItemId.NormalSummonTicket then
		return playerData.Items.NormalSummonTicket
	elseif itemId == Constants.ItemId.SpecialSummonTicket then
		return playerData.Items.SpecialSummonTicket
	end

	return nil
end

local function setStoredItemCount(playerData: PlayerData, itemId: number, count: number): boolean
	if itemId == Constants.ItemId.Gold then
		playerData.Items.Gold = count
	elseif itemId == Constants.ItemId.Ruby then
		playerData.Items.Ruby = count
	elseif itemId == Constants.ItemId.AuraShard then
		playerData.Items.AuraShard = count
	elseif itemId == Constants.ItemId.CommonShardTicket then
		playerData.Items.CommonShardTicket = count
	elseif itemId == Constants.ItemId.RareShardTicket then
		playerData.Items.RareShardTicket = count
	elseif itemId == Constants.ItemId.EpicShardTicket then
		playerData.Items.EpicShardTicket = count
	elseif itemId == Constants.ItemId.LegendaryShardTicket then
		playerData.Items.LegendaryShardTicket = count
	elseif itemId == Constants.ItemId.ChampionShardTicket then
		playerData.Items.ChampionShardTicket = count
	elseif itemId == Constants.ItemId.Orb then
		playerData.Items.Orb = count
	elseif itemId == Constants.ItemId.NormalSummonTicket then
		playerData.Items.NormalSummonTicket = count
	elseif itemId == Constants.ItemId.SpecialSummonTicket then
		playerData.Items.SpecialSummonTicket = count
	else
		return false
	end

	return true
end

function RewardGrantUtil.grantItem(playerData: PlayerData, itemId: number, amount: number): boolean
	local current = getStoredItemCount(playerData, itemId)
	if current == nil then
		warn(`[RewardGrantUtil] PlayerData.Items 에 ItemDataSheet.Id({itemId}) 가 없습니다.`)
		return false
	end

	return setStoredItemCount(playerData, itemId, clampItemCount(itemId, current + math.max(0, math.floor(amount))))
end

function RewardGrantUtil.tryConsumeItem(playerData: PlayerData, itemId: number, amount: number): boolean
	local consumeAmount = math.max(0, math.floor(amount))
	if consumeAmount <= 0 then
		return false
	end

	if itemId == Constants.ItemId.Orb then
		return Orb.trySpend(playerData, consumeAmount)
	end

	local current = getStoredItemCount(playerData, itemId)
	if current == nil or current < consumeAmount then
		return false
	end

	return setStoredItemCount(playerData, itemId, clampItemCount(itemId, current - consumeAmount))
end

function RewardGrantUtil.grantGold(playerData: PlayerData, amount: number)
	RewardGrantUtil.grantItem(playerData, Constants.ItemId.Gold, amount)
end

local function grantUnit(playerData: PlayerData, unitId: number): boolean
	if typeof(unitId) ~= "number" or unitId <= 0 then
		warn(`[RewardGrantUtil] 유효하지 않은 UnitId({unitId}) 입니다.`)
		return false
	end

	local resolvedUnitId = math.floor(unitId)
	if UnitData.getUnit(resolvedUnitId) == nil then
		warn(`[RewardGrantUtil] UnitDataSheet.Id({resolvedUnitId}) 를 찾지 못했습니다.`)
		return false
	end

	local key = PlayerDataSchema.unitKey(resolvedUnitId)
	if playerData.Units[key] ~= nil then
		return true
	end

	playerData.Units[key] = {
		Level = DEFAULT_UNIT_RECORD.Level,
		TotalFragments = DEFAULT_UNIT_RECORD.TotalFragments,
		RemainingFragments = DEFAULT_UNIT_RECORD.RemainingFragments,
	}
	return true
end

function RewardGrantUtil.apply(playerData: PlayerData, rewardId: number): boolean
	local reward = RewardData.getReward(rewardId)
	if reward == nil then
		warn(`[RewardGrantUtil] RewardDataSheet.Id({rewardId}) 를 찾지 못했습니다.`)
		return false
	end

	if reward.RewardType == Enums.RewardType.Gold then
		RewardGrantUtil.grantGold(playerData, reward.RewardValue)
		return true
	end

	if reward.RewardType == Enums.RewardType.Unit then
		return grantUnit(playerData, reward.RewardValue)
	end

	if reward.RewardType == Enums.RewardType.AuraPower then
		-- 오오라 파워는 아직 계정 재화가 없어 수령 기록만 남깁니다.
		return true
	end

	warn(`[RewardGrantUtil] 알 수 없는 RewardType({reward.RewardType}) 입니다.`)
	return false
end

return RewardGrantUtil
