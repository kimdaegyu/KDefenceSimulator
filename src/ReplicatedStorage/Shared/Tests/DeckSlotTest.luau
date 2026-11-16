--!strict
-- Studio Client Command Bar: require(game.ReplicatedStorage.Shared.Tests.DeckSlotTest).run()
local Shared = script.Parent.Parent
local Constants = require(Shared:WaitForChild("Constants"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local UnitData = require(Shared:WaitForChild("Data"):WaitForChild("UnitData"))
local DeckDataUtil = require(Shared:WaitForChild("Util"):WaitForChild("DeckDataUtil"))
local DeckRules = require(Shared:WaitForChild("Util"):WaitForChild("DeckRules"))
local IngameDeckUtil = require(Shared:WaitForChild("Util"):WaitForChild("IngameDeckUtil"))
local PlacementGeometryUtil = require(Shared:WaitForChild("Util"):WaitForChild("PlacementGeometryUtil"))

local DeckSlotTest = {}

local function handOf(state: DeckRules.MatchDeck): { number }
	return { state.Hand[1], state.Hand[2], state.Hand[3], state.Hand[4] }
end

local function sameList(left: { number }, right: { number }): boolean
	if #left ~= #right then
		return false
	end
	for index, value in left do
		if right[index] ~= value then
			return false
		end
	end
	return true
end

function DeckSlotTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	check(Constants.Deck.SlotCount == 8, "deck slot count is 8")
	check(Constants.Deck.HandSlotCount == 4, "hand slot count is 4")
	check(DeckDataUtil.SLOT_COUNT == 8, "deck helper uses 8 slots")
	check(IngameDeckUtil.HAND_SLOT_COUNT == 4, "ingame hand uses 4 slots")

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
		Account = {
			SeenCardCycleGuide = true,
			PendingAutoEquipUnitIds = { 16, 16, -1, 0 },
		},
	})
	check(migrated.Deck.UnitSlot1 == 11 and migrated.Deck.UnitSlot5 == 15, "slots 1-5 stay in order")
	check(migrated.Deck.UnitSlot3 == 0, "an empty slot stays empty")
	check(
		migrated.Deck.UnitSlot6 == 16 and migrated.Deck.UnitSlot7 == 17 and migrated.Deck.UnitSlot8 == 18,
		"slots 6-8 stay equipped"
	)
	check(migrated.Units.Unit_16 ~= nil and migrated.Units.Unit_16.Level == 8, "owned unit level is kept")
	check(migrated.Account.SeenCardCycleGuide == true, "cycle guide acknowledgment is kept")
	check(migrated.Account.SeenKeyboardGuide == false, "missing keyboard guide history stays unseen")
	check(#migrated.Account.PendingAutoEquipUnitIds == 1 and migrated.Account.PendingAutoEquipUnitIds[1] == 16, "auto-equip notices stay unique")
	local again = PlayerDataSchema.reconcile(migrated)
	check(
		again.Deck.UnitSlot1 == 11 and again.Deck.UnitSlot8 == 18 and again.Units.Unit_16.Level == 8,
		"loading again does not move units or change ownership"
	)
	check(DeckDataUtil.findFirstEmptySlot(migrated.Deck) == 3, "the first empty slot is slot 3")

	local function snapshot(state: DeckRules.MatchDeck): { number }
		local values = handOf(state)
		for _, unitId in state.Queue do
			table.insert(values, unitId)
		end
		table.insert(values, state.NextUnitId)
		return values
	end

	local function expectRotation(label: string, unitIds: { number }, summons: { { number } })
		local state = DeckRules.buildMatchDeck(unitIds)
		for step, expected in summons do
			local slotIndex = expected[1]
			local ok = DeckRules.commitSummon(state, slotIndex)
			check(ok, `{label} summon {step} succeeds`)
			check(sameList(handOf(state), { expected[2], expected[3], expected[4], expected[5] }), `{label} hand {step}`)
			check(state.NextUnitId == expected[6], `{label} next {step}`)
		end
	end

	local two = DeckRules.buildMatchDeck({ 101, 102 })
	check(sameList(handOf(two), { 101, 102, 0, 0 }) and two.NextUnitId == 0 and not two.Rotates, "2 types lock the extra hand and Next")
	local beforeTwo = snapshot(two)
	check(DeckRules.commitSummon(two, 1), "2 types can summon the same card")
	check(sameList(snapshot(two), beforeTwo), "2 types keep the same card after summon")

	local three = DeckRules.buildMatchDeck({ 101, 102, 103 })
	check(sameList(handOf(three), { 101, 102, 103, 0 }) and three.NextUnitId == 0, "3 types leave one hand slot empty")
	local four = DeckRules.buildMatchDeck({ 101, 102, 103, 104 })
	check(sameList(handOf(four), { 101, 102, 103, 104 }) and four.NextUnitId == 0 and not four.Rotates, "4 types lock Next only")
	local beforeFour = snapshot(four)
	check(DeckRules.commitSummon(four, 4), "4 types summon without cycling")
	check(sameList(snapshot(four), beforeFour), "4 types keep every card")

	local five = DeckRules.buildMatchDeck({ 1, 2, 3, 4, 5 })
	check(sameList(handOf(five), { 1, 2, 3, 4 }) and five.NextUnitId == 5 and five.Rotates, "5 types start with Next")
	expectRotation("5", { 1, 2, 3, 4, 5 }, {
		{ 1, 5, 2, 3, 4, 1 },
		{ 2, 5, 1, 3, 4, 2 },
	})
	local six = DeckRules.buildMatchDeck({ 1, 2, 3, 4, 5, 6 })
	check(#six.Queue == 2 and six.NextUnitId == 5, "6 types keep two cards waiting")
	local seven = DeckRules.buildMatchDeck({ 1, 2, 3, 4, 5, 6, 7 })
	check(#seven.Queue == 3 and seven.NextUnitId == 5, "7 types keep three cards waiting")
	local eight = DeckRules.buildMatchDeck({ 1, 2, 3, 4, 5, 6, 7, 8 })
	check(sameList(eight.Queue, { 5, 6, 7, 8 }) and eight.NextUnitId == 5, "8 types queue the last four")
	check(DeckRules.commitSummon(eight, 1), "8 types summon the first card")
	check(sameList(handOf(eight), { 5, 2, 3, 4 }), "8 types move the queue front into the used slot")
	check(sameList(eight.Queue, { 6, 7, 8, 1 }) and eight.NextUnitId == 6, "8 types show the new queue front")

	local failed = DeckRules.buildMatchDeck({ 1, 2, 3, 4, 5, 6, 7, 8 })
	local beforeFailed = snapshot(failed)
	check(not DeckRules.commitSummon(failed, 0), "an invalid slot does not summon")
	check(not DeckRules.commitSummon(failed, 5), "Next cannot be summoned")
	failed.Hand[2] = 0
	check(not DeckRules.commitSummon(failed, 2), "an empty hand slot does not summon")
	failed.Hand[2] = 2
	check(sameList(snapshot(failed), beforeFailed), "a rejected summon leaves the hand and queue unchanged")

	local equippable: { number } = {}
	for _, unitId in UnitData.getAllUnitIds() do
		if DeckRules.isEquippable(unitId) then
			table.insert(equippable, unitId)
		end
	end
	check(#equippable >= 9, "the unit sheet has at least 9 equippable units")

	local function own(data: PlayerDataSchema.PlayerData, unitId: number)
		data.Units[PlayerDataSchema.unitKey(unitId)] = {
			Level = 1,
			TotalFragments = 0,
			RemainingFragments = 0,
		}
	end

	local function clearDeck(data: PlayerDataSchema.PlayerData)
		for slotIndex = 1, 8 do
			DeckDataUtil.setSlotUnitId(data.Deck, slotIndex, 0)
		end
	end

	if #equippable >= 9 then
		local fresh = PlayerDataSchema.createDefault()
		PlayerDataSchema.grantStarterContent(fresh)
		local starters = DeckRules.collectBattleUnits(fresh)
		check(#starters == 2, "a new account starts with 2 equipped unit types")
		check(DeckRules.canEnter(fresh), "a new account can enter with the 2 starters")
		check(#fresh.Account.PendingAutoEquipUnitIds == 2, "starter units are announced as auto-equipped")

		local gapped = PlayerDataSchema.createDefault()
		own(gapped, equippable[1])
		own(gapped, equippable[2])
		clearDeck(gapped)
		DeckDataUtil.setSlotUnitId(gapped.Deck, 1, equippable[1])
		DeckDataUtil.setSlotUnitId(gapped.Deck, 8, equippable[2])
		local gappedState = IngameDeckUtil.createMatchState(gapped)
		check(
			sameList(handOf(gappedState), { equippable[1], equippable[2], 0, 0 }),
			"empty slots are skipped and both cards stay in front"
		)

		local sevenOwned = PlayerDataSchema.createDefault()
		clearDeck(sevenOwned)
		for index = 1, 7 do
			own(sevenOwned, equippable[index])
		end
		for index = 1, 6 do
			DeckDataUtil.setSlotUnitId(sevenOwned.Deck, index, equippable[index])
		end
		check(DeckRules.requiredEquipCount(sevenOwned) == 7, "7 owned types require 7 equipped")
		check(DeckRules.equippedCount(sevenOwned) == 6, "6 equipped types are counted")
		check(not DeckRules.canEnter(sevenOwned), "6 of 7 equipped types cannot enter")
		DeckDataUtil.setSlotUnitId(sevenOwned.Deck, 7, equippable[7])
		check(DeckRules.canEnter(sevenOwned), "7 of 7 equipped types can enter")

		local nineOwned = PlayerDataSchema.createDefault()
		clearDeck(nineOwned)
		for index = 1, 9 do
			own(nineOwned, equippable[index])
		end
		for index = 1, 8 do
			DeckDataUtil.setSlotUnitId(nineOwned.Deck, index, equippable[index])
		end
		check(DeckRules.requiredEquipCount(nineOwned) == 8 and DeckRules.canEnter(nineOwned), "9 owned types can enter with 8 equipped")
		DeckDataUtil.setSlotUnitId(nineOwned.Deck, 8, 0)
		check(not DeckRules.canEnter(nineOwned), "9 owned types cannot enter with 7 equipped")

		local bypass = PlayerDataSchema.createDefault()
		own(bypass, equippable[1])
		own(bypass, equippable[2])
		clearDeck(bypass)
		DeckDataUtil.setSlotUnitId(bypass.Deck, 1, equippable[1])
		DeckDataUtil.setSlotUnitId(bypass.Deck, 2, equippable[1])
		DeckDataUtil.setSlotUnitId(bypass.Deck, 3, equippable[3])
		DeckDataUtil.setSlotUnitId(bypass.Deck, 4, 999999)
		check(DeckRules.equippedCount(bypass) == 1, "duplicates, unowned units, and deleted units do not count")
		check(not DeckRules.canEnter(bypass), "invalid deck slots cannot bypass the entry count")

		local auto = PlayerDataSchema.createDefault()
		clearDeck(auto)
		own(auto, equippable[1])
		own(auto, equippable[2])
		own(auto, equippable[3])
		DeckDataUtil.setSlotUnitId(auto.Deck, 1, equippable[1])
		DeckDataUtil.setSlotUnitId(auto.Deck, 3, equippable[3])
		check(DeckRules.tryAutoEquip(auto, equippable[2]) == 2, "a new unit fills the lowest empty slot")
		check(DeckRules.tryAutoEquip(auto, equippable[2]) == nil, "a duplicate acquisition does not change the deck")
		check(DeckDataUtil.getSlotUnitId(auto.Deck, 2) == equippable[2], "the first empty slot stays the equipped unit")

		local full = PlayerDataSchema.createDefault()
		clearDeck(full)
		for index = 1, 8 do
			own(full, equippable[index])
			DeckDataUtil.setSlotUnitId(full.Deck, index, equippable[index])
		end
		own(full, equippable[9])
		local beforeFull = DeckDataUtil.getSlotUnitId(full.Deck, 1)
		check(DeckRules.tryAutoEquip(full, equippable[9]) == nil, "a full deck is not changed")
		check(DeckDataUtil.getSlotUnitId(full.Deck, 1) == beforeFull, "slot 1 stays the previous unit")

		local required, equipped = DeckRules.readEntryBlock(DeckRules.entryBlockToken(7, 6))
		check(required == 7 and equipped == 6, "the entry warning token keeps both counts")
	end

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
