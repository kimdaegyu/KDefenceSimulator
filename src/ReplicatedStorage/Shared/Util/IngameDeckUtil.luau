--!strict
--[[
	IngameDeckUtil
	역할: 인게임 하단 덱(4 슬롯 + Next + 대기 큐) 로직.
	      PlayerData.Deck 8종을 섞어 대기 유닛 큐를 만들고,
	      소환한 유닛은 큐 맨 뒤로, Next 는 큐 맨 앞에서 보충합니다.
]]

local Shared = script.Parent.Parent
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

export type DeckData = PlayerDataSchema.DeckData

export type DeckState = {
	HandSlots: { number },
	NextUnitId: number,
	WaitingQueue: { number },
}

local DECK_SIZE = 8
local HAND_SLOT_COUNT = 4
-- 초기: Hand 1~4, Next 5, WaitingQueue 6~8
local INITIAL_QUEUE_START_INDEX = 6

local IngameDeckUtil = {}

IngameDeckUtil.DECK_SIZE = DECK_SIZE
IngameDeckUtil.HAND_SLOT_COUNT = HAND_SLOT_COUNT
IngameDeckUtil.ATTRIBUTE_NEXT = "DeckNext"

local function getDeckSlotUnitId(deck: DeckData, slotIndex: number): number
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

function IngameDeckUtil.getHandAttributeName(slotIndex: number): string
	return `DeckHand{slotIndex}`
end

function IngameDeckUtil.extractDeckUnitIds(deck: DeckData): { number }
	local unitIds: { number } = {}

	for slotIndex = 1, DECK_SIZE do
		table.insert(unitIds, math.max(getDeckSlotUnitId(deck, slotIndex), 0))
	end

	return unitIds
end

function IngameDeckUtil.shuffleUnitIds(unitIds: { number }, random: Random): { number }
	local shuffled = table.clone(unitIds)

	for index = DECK_SIZE, 2, -1 do
		local swapIndex = random:NextInteger(1, index)
		shuffled[index], shuffled[swapIndex] = shuffled[swapIndex], shuffled[index]
	end

	return shuffled
end

function IngameDeckUtil.createInitialState(shuffledOrder: { number }): DeckState
	local waitingQueue: { number } = {}
	for index = INITIAL_QUEUE_START_INDEX, DECK_SIZE do
		table.insert(waitingQueue, shuffledOrder[index])
	end

	return {
		HandSlots = {
			shuffledOrder[1],
			shuffledOrder[2],
			shuffledOrder[3],
			shuffledOrder[4],
		},
		NextUnitId = shuffledOrder[5],
		WaitingQueue = waitingQueue,
	}
end

function IngameDeckUtil.advanceAfterSummon(state: DeckState, slotIndex: number): DeckState
	assert(slotIndex >= 1 and slotIndex <= HAND_SLOT_COUNT, "slotIndex must be 1..4")

	local summonedUnitId = state.HandSlots[slotIndex]
	local nextHandSlots = table.clone(state.HandSlots)
	nextHandSlots[slotIndex] = state.NextUnitId

	local nextWaitingQueue = table.clone(state.WaitingQueue)
	local nextUnitId = nextWaitingQueue[1]
	if nextUnitId == nil then
		error("[IngameDeckUtil] WaitingQueue is empty")
	end
	table.remove(nextWaitingQueue, 1)
	table.insert(nextWaitingQueue, summonedUnitId)

	return {
		HandSlots = nextHandSlots,
		NextUnitId = nextUnitId,
		WaitingQueue = nextWaitingQueue,
	}
end

return IngameDeckUtil
