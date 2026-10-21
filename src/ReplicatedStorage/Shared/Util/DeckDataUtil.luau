--!strict
--[[
	DeckDataUtil
	역할: PlayerData.Deck 의 장착 칸 조회·수정 헬퍼.
	      사용하는 칸 수는 Constants.Deck.SlotCount 입니다.
	      UnitSlot6~8 필드는 예전 저장 호환용으로 남아 있고, 로드 때 비워집니다.
]]

local Shared = script.Parent.Parent
local Constants = require(Shared:WaitForChild("Constants"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

export type DeckData = PlayerDataSchema.DeckData

export type DeckDataUtilModule = {
	SLOT_COUNT: number,
	getSlotUnitId: (deck: DeckData, slotIndex: number) -> number,
	setSlotUnitId: (deck: DeckData, slotIndex: number, unitId: number) -> (),
	findSlotByUnitId: (deck: DeckData, unitId: number) -> number?,
	findFirstEmptySlot: (deck: DeckData) -> number?,
	isUnitInDeck: (deck: DeckData, unitId: number) -> boolean,
	getDeckUnitIds: (deck: DeckData) -> { number },
}

local DeckDataUtil = {}

DeckDataUtil.SLOT_COUNT = Constants.Deck.SlotCount

function DeckDataUtil.getSlotUnitId(deck: DeckData, slotIndex: number): number
	if slotIndex == 1 then
		return deck.UnitSlot1
	elseif slotIndex == 2 then
		return deck.UnitSlot2
	elseif slotIndex == 3 then
		return deck.UnitSlot3
	elseif slotIndex == 4 then
		return deck.UnitSlot4
	elseif slotIndex == 5 then
		return deck.UnitSlot5
	elseif slotIndex == 6 then
		return deck.UnitSlot6
	elseif slotIndex == 7 then
		return deck.UnitSlot7
	elseif slotIndex == 8 then
		return deck.UnitSlot8
	end

	return 0
end

function DeckDataUtil.setSlotUnitId(deck: DeckData, slotIndex: number, unitId: number)
	local resolvedUnitId = math.max(math.floor(unitId), 0)

	if slotIndex == 1 then
		deck.UnitSlot1 = resolvedUnitId
	elseif slotIndex == 2 then
		deck.UnitSlot2 = resolvedUnitId
	elseif slotIndex == 3 then
		deck.UnitSlot3 = resolvedUnitId
	elseif slotIndex == 4 then
		deck.UnitSlot4 = resolvedUnitId
	elseif slotIndex == 5 then
		deck.UnitSlot5 = resolvedUnitId
	elseif slotIndex == 6 then
		deck.UnitSlot6 = resolvedUnitId
	elseif slotIndex == 7 then
		deck.UnitSlot7 = resolvedUnitId
	elseif slotIndex == 8 then
		deck.UnitSlot8 = resolvedUnitId
	end
end

function DeckDataUtil.findSlotByUnitId(deck: DeckData, unitId: number): number?
	for slotIndex = 1, DeckDataUtil.SLOT_COUNT do
		if DeckDataUtil.getSlotUnitId(deck, slotIndex) == unitId then
			return slotIndex
		end
	end

	return nil
end

function DeckDataUtil.findFirstEmptySlot(deck: DeckData): number?
	for slotIndex = 1, DeckDataUtil.SLOT_COUNT do
		if DeckDataUtil.getSlotUnitId(deck, slotIndex) <= 0 then
			return slotIndex
		end
	end

	return nil
end

function DeckDataUtil.isUnitInDeck(deck: DeckData, unitId: number): boolean
	return DeckDataUtil.findSlotByUnitId(deck, unitId) ~= nil
end

function DeckDataUtil.getDeckUnitIds(deck: DeckData): { number }
	local unitIds: { number } = {}

	for slotIndex = 1, DeckDataUtil.SLOT_COUNT do
		local unitId = DeckDataUtil.getSlotUnitId(deck, slotIndex)
		if unitId > 0 then
			table.insert(unitIds, unitId)
		end
	end

	return unitIds
end

return DeckDataUtil :: DeckDataUtilModule
