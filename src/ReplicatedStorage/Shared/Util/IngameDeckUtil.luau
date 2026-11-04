--!strict
--[[
	IngameDeckUtil
	역할: 전투 시작 때 검증한 덱으로 손패 4칸과 Next 대기열을 만듭니다.
	      진입할 때 유닛 순서를 한 번 섞습니다. 소환 중에는 다시 섞지 않습니다.
	      속성 던전도 그 지역 전용 덱을 같은 방식으로 섞습니다.
	      4종 이하는 소환해도 같은 칸에 남고, 5종 이상은 섞인 대기열을 순서대로 돌립니다.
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

local function shuffleUnitIds(unitIds: { number }): { number }
	local shuffled = table.clone(unitIds)
	for index = #shuffled, 2, -1 do
		local swapIndex = math.random(index)
		shuffled[index], shuffled[swapIndex] = shuffled[swapIndex], shuffled[index]
	end
	return shuffled
end

function IngameDeckUtil.createMatchState(playerData: PlayerData, areaId: number?): DeckState
	return DeckRules.buildMatchDeck(shuffleUnitIds(DeckRules.battleUnitsForMatch(playerData, areaId)))
end

function IngameDeckUtil.createMatchStateFromUnits(unitIds: { number }): DeckState
	return DeckRules.buildMatchDeck(shuffleUnitIds(unitIds))
end

return IngameDeckUtil
