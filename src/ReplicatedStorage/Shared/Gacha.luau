--!strict
--[[
	Gacha
	역할: 소환권 1장으로 유닛 1기 또는 유닛 조각 1개를 뽑습니다.
	      등급은 GradeDataSheet 의 NormalGachaRate / PremiumGachaRate 가중치로 고르고,
	      유닛은 UnitDataSheet.GachaCondition 으로 풀을 가릅니다.

	      일반 소환권은 ItemDataSheet 18, 고급 소환권은 19 입니다.
	      가중치가 0 이거나, 그 등급에 지금 뽑을 수 있는 유닛이 없으면 그 등급은 건너뜁니다.
	      보유하지 않은 유닛은 유닛으로, 이미 보유한 유닛은 조각 1개로 지급합니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local GradeData = require(Data:WaitForChild("GradeData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))
local DeckRules = require(Util:WaitForChild("DeckRules"))

export type PlayerData = PlayerDataSchema.PlayerData
export type GachaRewardKind = "Unit" | "Fragment"
export type Random01 = () -> number

export type GachaResultEntry = {
	UnitId: number,
	Kind: GachaRewardKind,
	RemainingFragments: number,
}

export type GachaResponse = {
	Success: boolean,
	Reason: string,
	Results: { GachaResultEntry },
}

export type GachaGradeOdds = {
	GradeId: Enums.Grade,
	Weight: number,
	Chance: number,
	UnitIds: { number },
}

local Gacha = {}

Gacha.MAX_PULL_COUNT = 10

Gacha.Reason = {
	InvalidTicket = "InvalidTicket",
	InvalidCount = "InvalidCount",
	NotEnoughTickets = "NotEnoughTickets",
	EmptyPool = "EmptyPool",
	DataNotLoaded = "DataNotLoaded",
	Busy = "Busy",
	ConfigPending = "ConfigPending",
	GachaOff = "GachaOff",
	Maintenance = "Maintenance",
}

local GRADE_ORDER: { Enums.Grade } = {
	Enums.Grade.Common,
	Enums.Grade.Rare,
	Enums.Grade.Epic,
	Enums.Grade.Legendary,
	Enums.Grade.Champion,
}

type GradeBucket = {
	Weight: number,
	UnitIds: { number },
}

local function fail(reason: string): GachaResponse
	return {
		Success = false,
		Reason = reason,
		Results = {},
	}
end

local function isSummonTicket(itemId: number): boolean
	return itemId == Constants.ItemId.NormalSummonTicket or itemId == Constants.ItemId.SpecialSummonTicket
end

local function gradeWeight(gradeId: Enums.Grade, itemId: number): number
	local grade = GradeData.getGrade(gradeId)
	if grade == nil then
		return 0
	end

	if itemId == Constants.ItemId.NormalSummonTicket then
		return grade.NormalGachaRate
	end

	return grade.PremiumGachaRate
end

function Gacha.isUnitEligible(condition: Enums.GachaCondition, owned: boolean): boolean
	if condition == Enums.GachaCondition.Never then
		return false
	end

	if condition == Enums.GachaCondition.OwnedOnly then
		return owned
	end

	return true
end

local function readRandom01(random01: Random01): number
	local value = random01()
	if value ~= value or value < 0 then
		return 0
	end

	if value >= 1 then
		return 0.999999
	end

	return value
end

local function pickIndex(count: number, random01: Random01): number
	local index = math.floor(readRandom01(random01) * count) + 1
	if index > count then
		return count
	end

	return index
end

local function collectBuckets(owned: { [number]: boolean }, itemId: number): { GradeBucket }
	local unitIdsByGrade: { [string]: { number } } = {}

	for _, unitId in UnitData.getAllUnitIds() do
		local unit = UnitData.getUnit(unitId)
		if unit == nil or gradeWeight(unit.Grade, itemId) <= 0 then
			continue
		end

		if not Gacha.isUnitEligible(unit.GachaCondition, owned[unitId] == true) then
			continue
		end

		local unitIds = unitIdsByGrade[unit.Grade]
		if unitIds == nil then
			unitIds = {}
			unitIdsByGrade[unit.Grade] = unitIds
		end

		table.insert(unitIds, unitId)
	end

	local buckets: { GradeBucket } = {}
	for _, gradeId in GRADE_ORDER do
		local unitIds = unitIdsByGrade[gradeId]
		local weight = gradeWeight(gradeId, itemId)
		if unitIds ~= nil and #unitIds > 0 and weight > 0 then
			table.insert(buckets, {
				Weight = weight,
				UnitIds = unitIds,
			})
		end
	end

	return buckets
end

local function pickUnitId(buckets: { GradeBucket }, random01: Random01): number?
	local totalWeight = 0
	for _, bucket in buckets do
		totalWeight += bucket.Weight
	end

	if totalWeight <= 0 then
		return nil
	end

	local cursor = readRandom01(random01) * totalWeight
	local accumulated = 0
	local chosen = buckets[#buckets]
	if chosen == nil then
		return nil
	end

	for _, bucket in buckets do
		accumulated += bucket.Weight
		if cursor < accumulated then
			chosen = bucket
			break
		end
	end

	return chosen.UnitIds[pickIndex(#chosen.UnitIds, random01)]
end

function Gacha.getEligibleUnitIds(data: PlayerData, itemId: number): { number }
	local owned: { [number]: boolean } = {}
	for _, unitId in UnitData.getAllUnitIds() do
		if data.Units[PlayerDataSchema.unitKey(unitId)] ~= nil then
			owned[unitId] = true
		end
	end

	local unitIds: { number } = {}
	for _, bucket in collectBuckets(owned, itemId) do
		for _, unitId in bucket.UnitIds do
			table.insert(unitIds, unitId)
		end
	end

	return unitIds
end

function Gacha.getCurrentOdds(data: PlayerData, itemId: number): { GachaGradeOdds }
	if not isSummonTicket(itemId) then
		return {}
	end

	local owned: { [number]: boolean } = {}
	for _, unitId in UnitData.getAllUnitIds() do
		if data.Units[PlayerDataSchema.unitKey(unitId)] ~= nil then
			owned[unitId] = true
		end
	end

	local buckets = collectBuckets(owned, itemId)
	local totalWeight = 0
	for _, bucket in buckets do
		totalWeight += bucket.Weight
	end

	local odds: { GachaGradeOdds } = {}
	if totalWeight <= 0 then
		return odds
	end

	for _, bucket in buckets do
		local firstId = bucket.UnitIds[1]
		local unit = if firstId ~= nil then UnitData.getUnit(firstId) else nil
		if unit == nil then
			continue
		end

		local unitIds: { number } = {}
		for _, unitId in bucket.UnitIds do
			table.insert(unitIds, unitId)
		end

		table.insert(odds, {
			GradeId = unit.Grade,
			Weight = bucket.Weight,
			Chance = bucket.Weight / totalWeight,
			UnitIds = unitIds,
		})
	end

	return odds
end

local function grantPlanned(data: PlayerData, unitId: number, kind: GachaRewardKind): number
	local key = PlayerDataSchema.unitKey(unitId)
	local isNewUnit = data.Units[key] == nil
	if kind == "Unit" then
		data.Units[key] = {
			Level = UnitData.getStartLevel(unitId),
			TotalFragments = 0,
			RemainingFragments = 0,
		}
		if isNewUnit then
			DeckRules.tryAutoEquip(data, unitId)
		end
		return 0
	end

	local record = data.Units[key]
	if record == nil then
		data.Units[key] = {
			Level = UnitData.getStartLevel(unitId),
			TotalFragments = 1,
			RemainingFragments = 1,
		}
		DeckRules.tryAutoEquip(data, unitId)
		return 1
	end

	record.TotalFragments += 1
	record.RemainingFragments += 1
	return record.RemainingFragments
end

-- 서버가 유닛으로 지급한 항목만, 응답 순서 그대로 돌려줍니다.
function Gacha.newUnitResults(results: { GachaResultEntry }): { GachaResultEntry }
	local units: { GachaResultEntry } = {}
	for _, entry in results do
		if entry.Kind == "Unit" then
			table.insert(units, entry)
		end
	end
	return units
end

function Gacha.tryPull(data: PlayerData, itemId: number, count: number, random01: Random01?): GachaResponse
	if not isSummonTicket(itemId) then
		return fail(Gacha.Reason.InvalidTicket)
	end

	if count ~= math.floor(count) or count < 1 or count > Gacha.MAX_PULL_COUNT then
		return fail(Gacha.Reason.InvalidCount)
	end

	local roll = random01 or math.random
	local owned: { [number]: boolean } = {}
	for _, unitId in UnitData.getAllUnitIds() do
		if data.Units[PlayerDataSchema.unitKey(unitId)] ~= nil then
			owned[unitId] = true
		end
	end

	local planned: { GachaResultEntry } = {}
	for _ = 1, count do
		local unitId = pickUnitId(collectBuckets(owned, itemId), roll)
		if unitId == nil then
			return fail(Gacha.Reason.EmptyPool)
		end

		if owned[unitId] == true then
			table.insert(planned, {
				UnitId = unitId,
				Kind = "Fragment",
				RemainingFragments = 0,
			})
		else
			owned[unitId] = true
			table.insert(planned, {
				UnitId = unitId,
				Kind = "Unit",
				RemainingFragments = 0,
			})
		end
	end

	if not RewardGrantUtil.MinusItem(data, itemId, count) then
		return fail(Gacha.Reason.NotEnoughTickets)
	end

	for _, entry in planned do
		entry.RemainingFragments = grantPlanned(data, entry.UnitId, entry.Kind)
	end

	data.Account.FirstGachaSummoned = true

	return {
		Success = true,
		Reason = "",
		Results = planned,
	}
end

return Gacha
