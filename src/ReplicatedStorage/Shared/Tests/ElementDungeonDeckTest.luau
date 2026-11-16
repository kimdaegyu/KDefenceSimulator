--!strict
-- Studio: require(game.ReplicatedStorage.Shared.Tests.ElementDungeonDeckTest).run()
local Shared = script.Parent.Parent
local Util = Shared:WaitForChild("Util")
local Data = Shared:WaitForChild("Data")

local DeckDataUtil = require(Util:WaitForChild("DeckDataUtil"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local ElementDungeonDecks = require(Shared:WaitForChild("ElementDungeonDecks"))
local ElementDungeonProgress = require(Shared:WaitForChild("ElementDungeonProgress"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local UnitData = require(Data:WaitForChild("UnitData"))

local ElementDungeonDeckTest = {}

local function owned(data: PlayerDataSchema.PlayerData, unitId: number)
	data.Units[PlayerDataSchema.unitKey(unitId)] = {
		Level = 1,
		TotalFragments = 0,
		RemainingFragments = 0,
	}
end

local function equippableIds(limit: number): { number }
	local ids: { number } = {}
	for _, unitId in UnitData.getAllUnitIds() do
		if DeckRules.isEquippable(unitId) then
			table.insert(ids, unitId)
			if #ids >= limit then
				break
			end
		end
	end
	return ids
end

function ElementDungeonDeckTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	local fresh = PlayerDataSchema.reconcile({
		Deck = {
			UnitSlot1 = 101,
		},
	})
	check(fresh.ElementDungeonDecks[PlayerDataSchema.areaKey(1005)] == nil, "missing dungeon deck stays empty")
	check(fresh.Deck.UnitSlot1 == 101, "normal deck is not cleared while reconciling dungeon decks")
	check(DeckRules.elementValidCount(fresh, 1005) == 0, "a new earth deck is 0/8")
	check(not DeckRules.canEnterElement(fresh, 1005), "0/8 cannot enter")
	check(ElementDungeonDecks.isEmpty(ElementDungeonDecks.get(fresh, 1001)), "a missing fire deck counts as unset")
	local freshFallback = DeckRules.collectStudioElementFallbackUnits(fresh, 1001)
	check(freshFallback ~= nil, "studio uses a fallback when the dungeon deck is unset")
	check(
		freshFallback ~= nil and #freshFallback == DeckRules.equippedCount(fresh),
		"an unset dungeon deck uses the normal battle list"
	)
	check(DeckRules.collectStudioElementFallbackUnits(fresh, 1) == nil, "a normal area does not use the dungeon fallback")

	local ids = equippableIds(8)
	check(#ids == 8, "the unit sheet has 8 equippable units")
	if #ids == 8 then
		local data = PlayerDataSchema.createDefault()
		for _, unitId in ids do
			owned(data, unitId)
		end
		local earth = ElementDungeonDecks.ensure(data, 1005)
		local fire = ElementDungeonDecks.ensure(data, 1001)
		check(ElementDungeonDecks.isEmpty(fire), "an ensured fire deck with no units is still unset")
		check(DeckRules.collectStudioElementFallbackUnits(data, 1001) ~= nil, "an empty saved fire deck still uses the normal deck")
		local normalBefore = table.concat(DeckDataUtil.getDeckUnitIds(data.Deck), ",")
		for index = 1, 7 do
			DeckDataUtil.setSlotUnitId(earth, index, ids[index])
		end
		check(DeckRules.elementValidCount(data, 1005) == 7, "7 valid slots stay incomplete")
		check(not DeckRules.canEnterElement(data, 1005), "7/8 cannot enter")
		check(DeckRules.collectStudioElementFallbackUnits(data, 1005) == nil, "a partial earth deck is already set")
		DeckDataUtil.setSlotUnitId(earth, 8, ids[8])
		check(DeckRules.canEnterElement(data, 1005), "8 owned unique units can enter")
		check(DeckRules.elementValidCount(data, 1001) == 0, "the fire deck stays empty")

		for index = 1, 8 do
			DeckDataUtil.setSlotUnitId(fire, index, ids[index])
		end
		check(DeckRules.canEnterElement(data, 1001), "the same units can fill another dungeon deck")
		check(
			table.concat(DeckDataUtil.getDeckUnitIds(data.Deck), ",") == normalBefore,
			"the normal deck is not changed by dungeon edits"
		)

		DeckDataUtil.setSlotUnitId(earth, 8, ids[1])
		check(DeckRules.elementValidCount(data, 1005) == 7, "a duplicate inside one deck is not a valid eighth unit")
		check(DeckRules.elementValidCount(data, 1001) == 8, "the other dungeon deck is unchanged")

		local ordered = DeckRules.collectDeckUnits(data, fire)
		check(ordered[1] == ids[1] and ordered[8] == ids[8], "slot order is preserved")

		DeckDataUtil.setSlotUnitId(earth, 8, ids[8])
		data.Units[PlayerDataSchema.unitKey(ids[8])] = nil
		check(DeckRules.elementValidCount(data, 1005) == 7, "an unowned unit does not count")

		owned(data, ids[8])
		DeckDataUtil.setSlotUnitId(earth, 8, ids[8])
		local before = DeckDataUtil.getSlotUnitId(ElementDungeonDecks.get(data, 1005), 1)
		ElementDungeonProgress.roll(data, TimeUtil.getCurrentUnixTime() + (14 * 86400))
		check(
			DeckDataUtil.getSlotUnitId(ElementDungeonDecks.get(data, 1005), 1) == before,
			"weekly reset keeps the dedicated deck"
		)
		check(DeckRules.allowsEntry(data, 1005), "entry uses the earth deck")
		check(DeckRules.allowsEntry(data, 1) == DeckRules.canEnter(data), "a normal area still uses the normal deck")

		local loaded = PlayerDataSchema.createDefault()
		for index = 1, 8 do
			owned(loaded, ids[index])
			DeckDataUtil.setSlotUnitId(loaded.Deck, index, ids[index])
		end
		local unsetFire = DeckRules.collectStudioElementFallbackUnits(loaded, 1001)
		check(
			unsetFire ~= nil and #unsetFire == 8 and unsetFire[1] == ids[1] and unsetFire[8] == ids[8],
			"an unset fire deck uses the normal deck in studio"
		)
		check(loaded.ElementDungeonDecks[PlayerDataSchema.areaKey(1001)] == nil, "the studio fallback does not save a fire deck")
		ElementDungeonDecks.copyFrom(loaded, 1005, loaded.Deck)
		check(DeckRules.collectStudioElementFallbackUnits(loaded, 1005) == nil, "a set earth deck is not replaced")
		local earthLoaded = ElementDungeonDecks.get(loaded, 1005)
		check(DeckDataUtil.getSlotUnitId(earthLoaded, 1) == ids[1], "earth deck copies normal slot 1")
		check(DeckDataUtil.getSlotUnitId(earthLoaded, 8) == ids[8], "earth deck copies normal slot 8")
		check(DeckRules.canEnterElement(loaded, 1005), "a copied earth deck can enter")
		check(DeckRules.elementValidCount(loaded, 1001) == 0, "loading earth does not fill fire")
		check(DeckDataUtil.getSlotUnitId(loaded.Deck, 1) == ids[1], "loading leaves the normal deck")
	end

	if #failures == 0 then
		print("[ElementDungeonDeckTest] passed")
		return
	end
	for _, message in failures do
		warn(`[ElementDungeonDeckTest] {message}`)
	end
	error(`[ElementDungeonDeckTest] {#failures} failed`)
end

return ElementDungeonDeckTest
