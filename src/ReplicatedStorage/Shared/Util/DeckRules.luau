--!strict
--[[
	DeckRules
	역할: 장착 가능 유닛, 입장에 필요한 장착 수, 신규 유닛 자동 장착, 전투 손패·대기열을 계산합니다.
	      전투 중 덱 변경은 여기서 반영하지 않습니다. 시작 시점의 목록만 사용합니다.
]]

local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")

local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local ElementDungeonDecks = require(Shared:WaitForChild("ElementDungeonDecks"))
local RaidDeck = require(Shared:WaitForChild("RaidDeck"))
local UnitData = require(Data:WaitForChild("UnitData"))
local DeckDataUtil = require(script.Parent:WaitForChild("DeckDataUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

export type MatchDeck = {
	Hand: { number },
	Queue: { number },
	NextUnitId: number,
	Rotates: boolean,
}

local DeckRules = {}

DeckRules.ENTRY_BLOCK_CODE = "LD-DECK"
DeckRules.HAND_SLOT_COUNT = Constants.Deck.HandSlotCount
DeckRules.MAX_EQUIPPED = Constants.Deck.SlotCount

local function rememberNotice(data: PlayerData, unitId: number)
	local pending = data.Account.PendingAutoEquipUnitIds
	for _, existing in pending do
		if existing == unitId then
			return
		end
	end
	table.insert(pending, unitId)
	while #pending > DeckRules.MAX_EQUIPPED do
		table.remove(pending, 1)
	end
end

function DeckRules.isEquippable(unitId: number): boolean
	local stats = UnitData.getUnit(unitId)
	return stats ~= nil and stats.MoveType ~= Enums.MoveType.Base
end

function DeckRules.ownsUnit(data: PlayerData, unitId: number): boolean
	return data.Units[PlayerDataSchema.unitKey(unitId)] ~= nil
end

function DeckRules.countOwnedEquippable(data: PlayerData): number
	local count = 0
	for _, unitId in UnitData.getAllUnitIds() do
		if DeckRules.isEquippable(unitId) and DeckRules.ownsUnit(data, unitId) then
			count += 1
		end
	end
	return count
end

function DeckRules.requiredEquipCount(data: PlayerData): number
	return math.min(DeckRules.countOwnedEquippable(data), DeckRules.MAX_EQUIPPED)
end

-- 빈 칸은 빼고, 슬롯 번호 순서로 보유·장착 가능·중복 없는 유닛만 남깁니다.
function DeckRules.collectDeckUnits(data: PlayerData, deck: PlayerDataSchema.DeckData): { number }
	local seen: { [number]: boolean } = {}
	local unitIds: { number } = {}
	for slotIndex = 1, DeckRules.MAX_EQUIPPED do
		local unitId = DeckDataUtil.getSlotUnitId(deck, slotIndex)
		if unitId <= 0 or seen[unitId] == true then
			continue
		end
		if not DeckRules.isEquippable(unitId) or not DeckRules.ownsUnit(data, unitId) then
			continue
		end
		seen[unitId] = true
		table.insert(unitIds, unitId)
	end
	return unitIds
end

function DeckRules.collectBattleUnits(data: PlayerData): { number }
	return DeckRules.collectDeckUnits(data, data.Deck)
end

function DeckRules.equippedCount(data: PlayerData): number
	return #DeckRules.collectBattleUnits(data)
end

function DeckRules.canEnter(data: PlayerData): boolean
	return DeckRules.equippedCount(data) >= DeckRules.requiredEquipCount(data)
end

-- 속성 던전 입장은 그 지역 전용 덱의 유효 칸이 8개일 때만 허용합니다.
function DeckRules.elementValidCount(data: PlayerData, areaId: number): number
	if not ElementDungeonDecks.isElementArea(areaId) then
		return 0
	end
	return #DeckRules.collectDeckUnits(data, ElementDungeonDecks.get(data, areaId))
end

function DeckRules.canEnterElement(data: PlayerData, areaId: number): boolean
	return DeckRules.elementValidCount(data, areaId) >= DeckRules.MAX_EQUIPPED
end

-- 레이드에 편성할 수 있는 유닛입니다. AttackType.Tower 도 포함합니다.
function DeckRules.isRaidEquippable(unitId: number): boolean
	return DeckRules.isEquippable(unitId) and not RaidDeck.isBannedUnit(unitId)
end

function DeckRules.collectRaidUnits(data: PlayerData): { number }
	local kept: { number } = {}
	for _, unitId in DeckRules.collectDeckUnits(data, RaidDeck.get(data)) do
		if not RaidDeck.isBannedUnit(unitId) then
			table.insert(kept, unitId)
		end
	end
	return kept
end

-- Studio 직접 실행은 대기실을 거치지 않습니다. 레이드 덱이 비어 있으면 일반 덱에서 레이드 가능 유닛만 씁니다.
function DeckRules.collectStudioRaidFallbackUnits(data: PlayerData): { number }
	local fallback: { number } = {}
	for slotIndex = 1, DeckRules.MAX_EQUIPPED do
		local unitId = DeckDataUtil.getSlotUnitId(data.Deck, slotIndex)
		if unitId > 0 and DeckRules.isRaidEquippable(unitId) and DeckRules.ownsUnit(data, unitId) then
			table.insert(fallback, unitId)
		end
	end
	return fallback
end

-- Studio 에서 속성 던전(Area 1001~1005) Game Place 에 들어올 때 씁니다.
-- 그 지역 덱이 비어 있으면 일반 덱의 전투 유닛을 돌려주고, 이미 셋팅됐으면 nil 입니다.
-- 저장본은 복사하지 않습니다.
function DeckRules.collectStudioElementFallbackUnits(data: PlayerData, areaId: number): { number }?
	if not ElementDungeonDecks.isElementArea(areaId) then
		return nil
	end
	if not ElementDungeonDecks.isEmpty(ElementDungeonDecks.get(data, areaId)) then
		return nil
	end
	return DeckRules.collectBattleUnits(data)
end

-- 레이드 덱에서 '덱 수정 필요'로 보여 줄 칸 번호입니다. 막힌 유닛·미보유·중복 칸이 해당합니다.
function DeckRules.raidInvalidSlots(data: PlayerData): { number }
	local deck = RaidDeck.get(data)
	local seen: { [number]: boolean } = {}
	local invalid: { number } = {}
	for slotIndex = 1, DeckRules.MAX_EQUIPPED do
		local unitId = DeckDataUtil.getSlotUnitId(deck, slotIndex)
		if unitId <= 0 then
			continue
		end
		if seen[unitId] == true or not DeckRules.isRaidEquippable(unitId) or not DeckRules.ownsUnit(data, unitId) then
			table.insert(invalid, slotIndex)
		end
		seen[unitId] = true
	end
	return invalid
end

function DeckRules.raidRequiredCount(data: PlayerData): number
	local count = 0
	for _, unitId in UnitData.getAllUnitIds() do
		if DeckRules.isRaidEquippable(unitId) and DeckRules.ownsUnit(data, unitId) then
			count += 1
		end
	end
	return math.max(1, math.min(count, DeckRules.MAX_EQUIPPED))
end

-- 레이드 출발·준비는 막힌 칸이 없고 유효 유닛이 필요 수 이상일 때만 허용합니다.
function DeckRules.canEnterRaid(data: PlayerData): boolean
	if #DeckRules.raidInvalidSlots(data) > 0 then
		return false
	end
	return #DeckRules.collectRaidUnits(data) >= DeckRules.raidRequiredCount(data)
end

function DeckRules.allowsEntry(data: PlayerData, areaId: number): boolean
	if ElementDungeonDecks.isElementArea(areaId) then
		return DeckRules.canEnterElement(data, areaId)
	end
	if RaidDeck.isRaidArea(areaId) then
		return DeckRules.canEnterRaid(data)
	end
	return DeckRules.canEnter(data)
end

function DeckRules.entryCounts(data: PlayerData, areaId: number): (number, number)
	if ElementDungeonDecks.isElementArea(areaId) then
		return DeckRules.MAX_EQUIPPED, DeckRules.elementValidCount(data, areaId)
	end
	if RaidDeck.isRaidArea(areaId) then
		return DeckRules.raidRequiredCount(data), #DeckRules.collectRaidUnits(data)
	end
	return DeckRules.requiredEquipCount(data), DeckRules.equippedCount(data)
end

-- 속성 던전은 그 지역 덱만, 레이드는 레이드 덱만 전투에 넘깁니다. 일반 덱으로 바꾸지 않습니다.
function DeckRules.battleUnitsForMatch(data: PlayerData, areaId: number?): { number }
	if areaId ~= nil and ElementDungeonDecks.isElementArea(areaId) then
		return DeckRules.collectDeckUnits(data, ElementDungeonDecks.get(data, areaId))
	end
	if areaId ~= nil and RaidDeck.isRaidArea(areaId) then
		return DeckRules.collectRaidUnits(data)
	end
	return DeckRules.collectBattleUnits(data)
end

function DeckRules.entryBlockToken(required: number, equipped: number): string
	return `{DeckRules.ENTRY_BLOCK_CODE}|{math.floor(required)}|{math.floor(equipped)}`
end

function DeckRules.readEntryBlock(message: string): (number?, number?)
	local requiredDigits, equippedDigits = string.match(message, "^LD%-DECK|(%d+)|(%d+)")
	if requiredDigits == nil or equippedDigits == nil then
		return nil, nil
	end
	return tonumber(requiredDigits), tonumber(equippedDigits)
end

-- 처음 얻은 장착 가능 유닛을 가장 작은 빈 칸에 넣습니다. 중복이거나 칸이 없으면 덱을 두지 않습니다.
function DeckRules.tryAutoEquip(data: PlayerData, unitId: number): number?
	local resolved = math.floor(unitId)
	if not DeckRules.isEquippable(resolved) or not DeckRules.ownsUnit(data, resolved) then
		return nil
	end
	if DeckDataUtil.isUnitInDeck(data.Deck, resolved) then
		return nil
	end
	local slotIndex = DeckDataUtil.findFirstEmptySlot(data.Deck)
	if slotIndex == nil then
		return nil
	end
	DeckDataUtil.setSlotUnitId(data.Deck, slotIndex, resolved)
	rememberNotice(data, resolved)
	return slotIndex
end

function DeckRules.acknowledgeAutoEquip(data: PlayerData, unitId: number)
	local pending = data.Account.PendingAutoEquipUnitIds
	local resolved = math.floor(unitId)
	for index = #pending, 1, -1 do
		if pending[index] == resolved then
			table.remove(pending, index)
		end
	end
end

function DeckRules.buildMatchDeck(unitIds: { number }): MatchDeck
	local hand = { 0, 0, 0, 0 }
	local count = #unitIds
	if count <= DeckRules.HAND_SLOT_COUNT then
		for index = 1, count do
			hand[index] = unitIds[index]
		end
		return {
			Hand = hand,
			Queue = {},
			NextUnitId = 0,
			Rotates = false,
		}
	end

	for index = 1, DeckRules.HAND_SLOT_COUNT do
		hand[index] = unitIds[index]
	end
	local queue: { number } = {}
	for index = DeckRules.HAND_SLOT_COUNT + 1, count do
		table.insert(queue, unitIds[index])
	end
	return {
		Hand = hand,
		Queue = queue,
		NextUnitId = queue[1] or 0,
		Rotates = true,
	}
end

-- 소환이 끝난 뒤에만 호출합니다. 4종 이하는 같은 칸을 유지하고, 5종 이상은 대기열을 한 칸 돌립니다.
function DeckRules.commitSummon(state: MatchDeck, slotIndex: number): boolean
	if slotIndex < 1 or slotIndex > DeckRules.HAND_SLOT_COUNT then
		return false
	end
	local used = state.Hand[slotIndex]
	if used == nil or used <= 0 then
		return false
	end
	if not state.Rotates then
		return true
	end
	if #state.Queue == 0 then
		return false
	end
	local incoming = table.remove(state.Queue, 1)
	if incoming == nil then
		return false
	end
	state.Hand[slotIndex] = incoming
	table.insert(state.Queue, used)
	state.NextUnitId = state.Queue[1] or 0
	return true
end

return DeckRules
