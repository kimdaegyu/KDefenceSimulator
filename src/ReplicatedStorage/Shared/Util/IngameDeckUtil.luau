--!strict
--[[
	IngameDeckUtil
	역할: 전투 시작 때 검증한 덱으로 손패 4칸과 Next 대기열을 만듭니다.
	      속성 던전은 그 지역 전용 덱 8칸을 슬롯 순서대로 넣고, 일반·나이트는 기존 덱을 사용합니다.
	      4종 이하는 소환해도 같은 칸에 남고, 5종 이상은 대기열을 순서대로 돌립니다.
]]

local Shared = script.Parent.Parent
local Constants = require(Shared:WaitForChild("Constants"))
local DeckRules = require(script.Parent:WaitForChild("DeckRules"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

export type PlayerData = PlayerDataSchema.PlayerData
export type DeckState = DeckRules.MatchDeck

local IngameDeckUtil = {}

IngameDeckUtil.HAND_SLOT_COUNT = Constants.Deck.HandSlotCount
IngameDeckUtil.ATTRIBUTE_NEXT = "DeckNext"

function IngameDeckUtil.getHandAttributeName(slotIndex: number): string
	return `DeckHand{slotIndex}`
end

function IngameDeckUtil.createMatchState(playerData: PlayerData, areaId: number?): DeckState
	return DeckRules.buildMatchDeck(DeckRules.battleUnitsForMatch(playerData, areaId))
end

return IngameDeckUtil
