--!strict
-- Studio Client Command Bar: require(game.ReplicatedStorage.Shared.Tests.DeckSlotTest).run()
local Shared = script.Parent.Parent
local Constants = require(Shared:WaitForChild("Constants"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local DeckDataUtil = require(Shared:WaitForChild("Util"):WaitForChild("DeckDataUtil"))
local IngameDeckUtil = require(Shared:WaitForChild("Util"):WaitForChild("IngameDeckUtil"))
local PlacementGeometryUtil = require(Shared:WaitForChild("Util"):WaitForChild("PlacementGeometryUtil"))

local DeckSlotTest = {}

function DeckSlotTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	check(Constants.Deck.SlotCount == 5, "deck slot count is 5")
	check(DeckDataUtil.SLOT_COUNT == Constants.Deck.SlotCount, "deck helper uses the shared slot count")
	check(IngameDeckUtil.HAND_SLOT_COUNT == Constants.Deck.SlotCount, "ingame hand uses the shared slot count")

	local migrated = PlayerDataSchema.reconcile({
		Units = {
			Unit_11 = { Level = 3, TotalFragments = 4, RemainingFragments = 2 },
			Unit_16 = { Level = 8, TotalFragments = 1, RemainingFragments = 1 },
		},
		Deck = {
			UnitSlot1 = 11,
			UnitSlot2 = 12,
			UnitSlot3 = 0,
			UnitSlot4 = 14,
			UnitSlot5 = 15,
			UnitSlot6 = 16,
			UnitSlot7 = 17,
			UnitSlot8 = 18,
		},
	})
	check(migrated.Deck.UnitSlot1 == 11 and migrated.Deck.UnitSlot5 == 15, "slots 1-5 stay in order")
	check(migrated.Deck.UnitSlot3 == 0, "an empty slot among 1-5 stays empty")
	check(migrated.Deck.UnitSlot6 == 0 and migrated.Deck.UnitSlot7 == 0 and migrated.Deck.UnitSlot8 == 0, "slots 6-8 are unequipped")
	check(migrated.Units.Unit_16 ~= nil and migrated.Units.Unit_16.Level == 8, "unequipped unit level is kept")
	local again = PlayerDataSchema.reconcile(migrated)
	check(
		again.Deck.UnitSlot1 == 11
			and again.Deck.UnitSlot6 == 0
			and again.Units.Unit_16.Level == 8,
		"loading again does not move units or change ownership"
	)
	check(DeckDataUtil.findFirstEmptySlot(migrated.Deck) == 3, "the empty slot is not filled from 6-8")

	local state = IngameDeckUtil.createMatchState(migrated.Deck)
	check(#state.HandSlots == 5 and state.HandSlots[1] == 11 and state.HandSlots[4] == 14, "ingame deck keeps saved order")
	check(state.HandSlots[3] == 0 and state.HandSlots[5] == 15, "ingame deck does not pull a waiting unit into an empty slot")

	local function open(_x: number): boolean
		return true
	end
	local blocked = {
		{ X = 0, Z = 0, Radius = 1 },
	}
	check(PlacementGeometryUtil.chooseSummonX(0, 0, 1, blocked, open) ~= 0, "a blocked origin moves along X")
	local chosen = PlacementGeometryUtil.chooseSummonX(0, 0, 1, blocked, open)
	check(math.abs(chosen) <= PlacementGeometryUtil.SummonXRange, "the replacement stays inside the X range")
	check(PlacementGeometryUtil.chooseSummonX(0, 0, 1, {}, open) == 0, "an empty origin stays at the summon position")

	local function blockedGround(_x: number): boolean
		return false
	end
	check(
		PlacementGeometryUtil.chooseSummonX(0, 0, 1, blocked, blockedGround) == 0,
		"when the whole range is unusable the origin is used"
	)

	if #failures == 0 then
		print(`[DeckSlotTest] passed`)
		return true
	end

	for _, message in failures do
		warn(`[DeckSlotTest] {message}`)
	end
	return false
end

return DeckSlotTest
