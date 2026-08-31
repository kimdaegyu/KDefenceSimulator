--!strict
--[[
	RewardGrantUtil
	역할: RewardDataSheet 보상을 PlayerData 에 즉시 반영합니다.
]]

local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")

local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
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

local function grantGold(playerData: PlayerData, amount: number)
	playerData.Items.Gold = clampItemCount(Constants.ItemId.Gold, playerData.Items.Gold + math.max(0, math.floor(amount)))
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
		grantGold(playerData, reward.RewardValue)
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
