--!strict
--[[
	IngameDeckUtil
	역할: 인게임 하단 덱을 저장된 장착 순서 그대로 둡니다.
	      소환해도 칸의 유닛은 바뀌지 않고, Next 나 대기열로 순환하지 않습니다.
]]

local Shared = script.Parent.Parent
local Constants = require(Shared:WaitForChild("Constants"))
local DeckDataUtil = require(script.Parent:WaitForChild("DeckDataUtil"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

export type DeckData = PlayerDataSchema.DeckData

export type DeckState = {
	HandSlots: { number },
}

local IngameDeckUtil = {}

IngameDeckUtil.HAND_SLOT_COUNT = Constants.Deck.SlotCount
-- 예전 Next 속성을 지울 때 쓰는 이름입니다. 새 경기는 이 속성을 채우지 않습니다.
IngameDeckUtil.ATTRIBUTE_NEXT = "DeckNext"

function IngameDeckUtil.getHandAttributeName(slotIndex: number): string
	return `DeckHand{slotIndex}`
end

function IngameDeckUtil.createMatchState(deck: DeckData): DeckState
	local handSlots: { number } = {}
	for slotIndex = 1, IngameDeckUtil.HAND_SLOT_COUNT do
		handSlots[slotIndex] = math.max(DeckDataUtil.getSlotUnitId(deck, slotIndex), 0)
	end

	return {
		HandSlots = handSlots,
	}
end

return IngameDeckUtil
