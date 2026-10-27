--!strict
--[[
	DeckScreenState
	역할: 유닛·덱 화면의 조회·필터·레벨업 가능 여부를 계산합니다.
	      구매·레벨업 조건은 DeckService.tryPurchaseOrLevelUp 과 같습니다.
	      필요 조각은 다음 레벨 행의 등급별 Req 컬럼입니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")

local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local GradeData = require(Data:WaitForChild("GradeData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local UnitLevelData = require(Data:WaitForChild("UnitLevelData"))
local DeckDataUtil = require(script.Parent:WaitForChild("DeckDataUtil"))

export type PlayerData = PlayerDataSchema.PlayerData
export type FilterName = "All" | "Owned" | "Equipped"
export type UpgradeStatus = "Unowned" | "MaxLevel" | "CanLevelUp" | "Progress"

export type UpgradeView = {
	Status: UpgradeStatus,
	OwnedFragments: number?,
	RequiredFragments: number?,
	GaugeRatio: number?,
	FragmentsReady: boolean,
	GoldCost: number?,
	CanSpendGold: boolean,
}

local DeckScreenState = {}

function DeckScreenState.getCollectionUnitIds(): { number }
	local ids: { number } = {}
	for _, unitId in UnitData.getAllUnitIds() do
		local stats = UnitData.getUnit(unitId)
		if stats ~= nil and stats.MoveType ~= Enums.MoveType.Base then
			table.insert(ids, unitId)
		end
	end
	table.sort(ids)
	return ids
end

function DeckScreenState.matchesFilter(
	filterName: FilterName,
	data: PlayerData,
	unitId: number,
	deck: PlayerDataSchema.DeckData?
): boolean
	if filterName == "All" then
		return true
	end

	local owned = data.Units[PlayerDataSchema.unitKey(unitId)] ~= nil
	if filterName == "Owned" then
		return owned
	end

	return DeckDataUtil.isUnitInDeck(deck or data.Deck, unitId)
end

function DeckScreenState.getMaxLevel(unitId: number): number?
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return nil
	end

	local grade = GradeData.getGrade(stats.Grade)
	if grade == nil then
		return nil
	end

	return grade.MaxLevel
end

function DeckScreenState.isMaxLevel(unitId: number, level: number): boolean
	local maxLevel = DeckScreenState.getMaxLevel(unitId)
	if maxLevel == nil then
		return false
	end

	return level >= maxLevel
end

function DeckScreenState.getRequiredFragments(unitId: number, nextLevel: number): number?
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return nil
	end

	local required = UnitLevelData.getRequiredFragments(nextLevel, stats.Grade)
	if required == nil then
		return nil
	end

	return math.max(math.floor(required), 0)
end

local function goldCost(data: PlayerData, unitId: number): number?
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return nil
	end

	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	if record == nil then
		if stats.UnitAcquisitionType ~= Enums.UnitAcquisitionType.GoldPurchase then
			return nil
		end
		return math.max(math.floor(stats.Price), 0)
	end

	if DeckScreenState.isMaxLevel(unitId, record.Level) then
		return nil
	end

	local nextRow = UnitLevelData.getLevel(record.Level + 1)
	if nextRow == nil then
		return nil
	end

	return math.max(math.floor(nextRow.ReqGold), 0)
end

function DeckScreenState.getUpgradeView(data: PlayerData, unitId: number): UpgradeView
	local stats = UnitData.getUnit(unitId)
	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	local cost = if stats ~= nil then goldCost(data, unitId) else nil

	if stats == nil or record == nil then
		local canBuy = cost ~= nil and data.Items.Gold >= cost
		return {
			Status = "Unowned",
			OwnedFragments = nil,
			RequiredFragments = nil,
			GaugeRatio = nil,
			FragmentsReady = false,
			GoldCost = cost,
			CanSpendGold = canBuy,
		}
	end

	local ownedFragments = math.max(math.floor(record.RemainingFragments), 0)
	if DeckScreenState.isMaxLevel(unitId, record.Level) then
		return {
			Status = "MaxLevel",
			OwnedFragments = ownedFragments,
			RequiredFragments = nil,
			GaugeRatio = nil,
			FragmentsReady = false,
			GoldCost = nil,
			CanSpendGold = false,
		}
	end

	local required = DeckScreenState.getRequiredFragments(unitId, record.Level + 1)
	local gaugeRatio: number? = nil
	local fragmentsReady = false
	if required ~= nil then
		if required > 0 then
			gaugeRatio = math.clamp(ownedFragments / required, 0, 1)
		else
			gaugeRatio = 1
		end
		fragmentsReady = ownedFragments >= required
	end

	local goldReady = cost ~= nil and data.Items.Gold >= cost
	local canLevelUp = goldReady and (required == nil or fragmentsReady)
	return {
		Status = if canLevelUp then "CanLevelUp" else "Progress",
		OwnedFragments = ownedFragments,
		RequiredFragments = required,
		GaugeRatio = gaugeRatio,
		FragmentsReady = fragmentsReady,
		GoldCost = cost,
		CanSpendGold = canLevelUp,
	}
end

-- 소환 결과가 클라이언트 스냅샷보다 먼저 도착했을 때, 최종 조각 수로 같은 판정을 봅니다.
-- 원본 데이터는 바꾸지 않습니다. 레벨과 골드는 현재 스냅샷을 그대로 씁니다.
function DeckScreenState.previewOwnedFragments(data: PlayerData, unitId: number, remainingFragments: number): UpgradeView
	local key = PlayerDataSchema.unitKey(unitId)
	local record = data.Units[key]
	local fragments = math.max(math.floor(remainingFragments), 0)
	local units = table.clone(data.Units)
	units[key] = {
		Level = if record ~= nil then record.Level else UnitData.getStartLevel(unitId),
		TotalFragments = if record ~= nil then record.TotalFragments else fragments,
		RemainingFragments = fragments,
	}
	local preview = table.clone(data)
	preview.Units = units
	return DeckScreenState.getUpgradeView(preview, unitId)
end

-- 지금 보유 재화로 한 단계 업그레이드할 수 있는 보유 유닛 종류 수입니다.
-- 미보유·최대 레벨은 빠지고, 같은 유닛은 한 번만 셉니다. 장착 여부는 보지 않습니다.
function DeckScreenState.countUpgradeableUnits(data: PlayerData): number
	local count = 0
	for _, unitId in DeckScreenState.getCollectionUnitIds() do
		if data.Units[PlayerDataSchema.unitKey(unitId)] == nil then
			continue
		end
		if DeckScreenState.getUpgradeView(data, unitId).Status == "CanLevelUp" then
			count += 1
		end
	end
	return count
end

function DeckScreenState.captureSnapshot(data: PlayerData, selectedUnitId: number?, deck: PlayerDataSchema.DeckData?): string
	local unitId = selectedUnitId or 0
	local level = 0
	local fragments = 0
	if unitId > 0 then
		local record = data.Units[PlayerDataSchema.unitKey(unitId)]
		if record ~= nil then
			level = record.Level
			fragments = record.RemainingFragments
		end
	end

	local source = deck or data.Deck
	local deckParts: { string } = {}
	for slotIndex = 1, DeckDataUtil.SLOT_COUNT do
		table.insert(deckParts, tostring(DeckDataUtil.getSlotUnitId(source, slotIndex)))
	end
	return `{data.Items.Gold}|{unitId}|{level}|{fragments}|{table.concat(deckParts, ",")}`
end

return DeckScreenState
