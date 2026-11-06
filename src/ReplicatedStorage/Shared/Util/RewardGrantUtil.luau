--!strict
--[[
	RewardGrantUtil
	역할: ItemDataSheet.Id 기준으로 PlayerData.Items 를 지급·소모하고,
	      RewardDataSheet 보상을 그 경로로 반영합니다.
	      AddItem 은 보상·상품 구매 지급, MinusItem 은 아이템 사용입니다.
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
local DeckRules = require(script.Parent:WaitForChild("DeckRules"))

export type PlayerData = PlayerDataSchema.PlayerData

export type GrantKind = "Item" | "Unit" | "Fragment"

-- 실제로 반영된 지급 한 줄. Item 은 ItemDataSheet.Id, Unit/Fragment 는 UnitDataSheet.Id 입니다.
export type GrantEntry = {
	Source: string,
	Kind: GrantKind,
	Id: number,
	Amount: number,
	IsNew: boolean,
}

local RewardGrantUtil = {}

-- 유닛 보상 1회 수량입니다. 이미 보유한 경우에는 같은 수가 해당 유닛 조각으로 바뀝니다.
local UNIT_REWARD_AMOUNT = 1

function RewardGrantUtil.unitRewardAmount(): number
	return UNIT_REWARD_AMOUNT
end

function RewardGrantUtil.duplicateUnitFragmentAmount(): number
	return UNIT_REWARD_AMOUNT
end

local function clampItemCount(itemId: number, count: number): number
	local item = ItemData.getItem(itemId)
	if item == nil then
		return math.max(0, count)
	end

	return math.clamp(count, item.MinCount, item.MaxCount)
end

-- ItemDataSheet.Id -> PlayerData.Items
-- 1 Gold, 2 Ruby, 11 CommonShardTicket, 12 RareShardTicket, 13 EpicShardTicket,
-- 14 LegendaryShardTicket, 15 ChampionShardTicket, 16 AuraShard, 17 Orb,
-- 18 NormalSummonTicket, 19 SpecialSummonTicket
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

-- PlayerData.Items 에 저장되는 아이템의 현재 보유 수량. 저장 대상이 아니면 nil.
function RewardGrantUtil.getItemCount(playerData: PlayerData, itemId: number): number?
	return getStoredItemCount(playerData, itemId)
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

-- ItemDataSheet.Id 만큼 보유 수량을 늘립니다. 보상 지급과 상품 구매에 사용합니다.
function RewardGrantUtil.AddItem(playerData: PlayerData, itemId: number, amount: number): boolean
	local current = getStoredItemCount(playerData, itemId)
	if current == nil then
		warn(`[RewardGrantUtil] PlayerData.Items 에 ItemDataSheet.Id({itemId}) 가 없습니다.`)
		return false
	end

	return setStoredItemCount(playerData, itemId, clampItemCount(itemId, current + math.max(0, math.floor(amount))))
end

-- ItemDataSheet.Id 만큼 보유 수량을 줄입니다. 보유량이 부족하면 바꾸지 않고 false 를 반환합니다.
-- Orb(17) 은 무료 구슬을 먼저 쓰고, 수량 0 이면 충전 상태만 맞춥니다.
function RewardGrantUtil.MinusItem(playerData: PlayerData, itemId: number, amount: number): boolean
	if amount ~= amount or amount < 0 then
		return false
	end

	local consumeAmount = math.floor(amount)
	if itemId == Constants.ItemId.Orb then
		return Orb.trySpend(playerData, consumeAmount)
	end

	if consumeAmount <= 0 then
		return false
	end

	local current = getStoredItemCount(playerData, itemId)
	if current == nil or current < consumeAmount then
		return false
	end

	return setStoredItemCount(playerData, itemId, clampItemCount(itemId, current - consumeAmount))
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
		Level = UnitData.getStartLevel(resolvedUnitId),
		TotalFragments = 0,
		RemainingFragments = 0,
	}
	return true
end

-- 처음 받은 장착 가능 유닛을 가장 작은 빈 칸에 넣습니다. 이미 장착됐거나 칸이 없으면 덱을 두지 않습니다.
local function equipGrantedUnit(playerData: PlayerData, unitId: number)
	DeckRules.tryAutoEquip(playerData, unitId)
end

function RewardGrantUtil.apply(playerData: PlayerData, rewardId: number): boolean
	local reward = RewardData.getReward(rewardId)
	if reward == nil then
		warn(`[RewardGrantUtil] RewardDataSheet.Id({rewardId}) 를 찾지 못했습니다.`)
		return false
	end

	if reward.RewardType == Enums.RewardType.Item then
		return RewardGrantUtil.AddItem(playerData, reward.RewardId, reward.RewardValue)
	end

	if reward.RewardType == Enums.RewardType.Unit then
		local unitId = math.floor(reward.RewardValue)
		local alreadyOwned = playerData.Units[PlayerDataSchema.unitKey(unitId)] ~= nil
		local granted = grantUnit(playerData, unitId)
		if granted and not alreadyOwned then
			equipGrantedUnit(playerData, unitId)
		end
		return granted
	end

	warn(`[RewardGrantUtil] 알 수 없는 RewardType({reward.RewardType}) 입니다.`)
	return false
end

-- 지급 전에 보상 행이 실제로 지급 가능한지 확인합니다. 하나라도 실패하면 묶음 전체를 지급하지 않습니다.
function RewardGrantUtil.canGrant(rewardId: number): boolean
	local reward = RewardData.getReward(rewardId)
	if reward == nil then
		return false
	end
	if reward.RewardType == Enums.RewardType.Item then
		return Constants.isStoredItemId(reward.RewardId) and reward.RewardValue > 0
	end
	if reward.RewardType == Enums.RewardType.Unit then
		return UnitData.getUnit(math.floor(reward.RewardValue)) ~= nil
	end
	return false
end

local function pushEntry(out: { GrantEntry }, source: string, kind: GrantKind, id: number, amount: number, isNew: boolean)
	if amount <= 0 then
		return
	end
	-- 신규 유닛은 카드마다 NEW 를 보여야 하므로 합치지 않습니다.
	if kind ~= "Unit" then
		for _, entry in out do
			if entry.Source == source and entry.Kind == kind and entry.Id == id then
				entry.Amount += amount
				return
			end
		end
	end
	table.insert(out, { Source = source, Kind = kind, Id = id, Amount = amount, IsNew = isNew })
end

local function addUnitFragments(playerData: PlayerData, unitId: number, amount: number)
	local record = playerData.Units[PlayerDataSchema.unitKey(unitId)]
	if record == nil then
		return
	end
	record.TotalFragments += amount
	record.RemainingFragments += amount
end

--[[
	RewardDataSheet 보상을 times 회 지급하고 실제 반영량을 out 에 모읍니다.
	이미 보유한 유닛(같은 묶음에서 먼저 지급된 유닛 포함)은 duplicateUnitFragmentAmount 만큼의 조각으로 바꿉니다.
	canGrant 로 먼저 확인한 보상만 넘기세요.
	autoEquipNewUnit 이 false 이면 새 유닛을 덱에 넣지 않습니다. 생략하면 넣습니다.
]]
function RewardGrantUtil.grantWithResult(
	playerData: PlayerData,
	rewardId: number,
	times: number,
	source: string,
	out: { GrantEntry },
	autoEquipNewUnit: boolean?
)
	local reward = RewardData.getReward(rewardId)
	local count = math.max(0, math.floor(times))
	if reward == nil or count <= 0 then
		return
	end

	if reward.RewardType == Enums.RewardType.Item then
		local itemId = reward.RewardId
		local before = getStoredItemCount(playerData, itemId) or 0
		RewardGrantUtil.AddItem(playerData, itemId, reward.RewardValue * count)
		local after = getStoredItemCount(playerData, itemId) or before
		pushEntry(out, source, "Item", itemId, after - before, false)
		return
	end

	if reward.RewardType == Enums.RewardType.Unit then
		local unitId = math.floor(reward.RewardValue)
		local unitAmount = RewardGrantUtil.unitRewardAmount()
		local fragmentAmount = RewardGrantUtil.duplicateUnitFragmentAmount()
		for _ = 1, count do
			if playerData.Units[PlayerDataSchema.unitKey(unitId)] == nil then
				grantUnit(playerData, unitId)
				if autoEquipNewUnit ~= false then
					equipGrantedUnit(playerData, unitId)
				end
				pushEntry(out, source, "Unit", unitId, unitAmount, true)
			else
				addUnitFragments(playerData, unitId, fragmentAmount)
				pushEntry(out, source, "Fragment", unitId, fragmentAmount, false)
			end
		end
	end
end

return RewardGrantUtil
