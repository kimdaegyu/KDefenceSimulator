-- Prepend LobbyPlayerDirectory.luau with its final `return LobbyPlayerDirectory` removed.
local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
		return
	end
	failures += 1
	print("FAIL " .. message)
end

local OPTIONS: LobbyPlayerDirectory.BuildOptions = {
	SlotCount = 8,
	UnitKey = function(unitId: number): string
		return "Unit_" .. tostring(unitId)
	end,
}

local function loaded(userId: number, name: string, tier: number, aura: number): LobbyPlayerDirectory.Entry
	return LobbyPlayerDirectory.buildEntry(userId, name, "Loaded", {
		Account = { AuraPower = aura },
		RaidDeck = {},
		Units = {},
	}, tier, OPTIONS)
end

local function loading(userId: number, name: string): LobbyPlayerDirectory.Entry
	return LobbyPlayerDirectory.buildEntry(userId, name, "Loading", nil, nil, OPTIONS)
end

local function names(entries: { LobbyPlayerDirectory.Entry }): string
	local list = {}
	for _, entry in entries do
		table.insert(list, entry.Username)
	end
	return table.concat(list, ",")
end

-- 공개 DTO 필터링: 저장 데이터의 다른 필드는 DTO 로 넘어가지 않습니다.
local fullData = {
	Account = { AuraPower = 1940, AuraType = 3, TutorialSeen = true, TowerTierNoticeTier = 99 },
	Items = { Gold = 5000, Orb = 120 },
	Settings = { Bgm = 0.4 },
	Purchases = { ["123"] = true },
	Passes = { Season = true },
	Deck = {
		UnitSlot1 = 999,
	},
	RaidDeck = {
		UnitSlot1 = 101,
		UnitSlot2 = 0,
		UnitSlot3 = 105,
		UnitSlot4 = 0,
		UnitSlot5 = 0,
		UnitSlot6 = 0,
		UnitSlot7 = 0,
		UnitSlot8 = 107,
	},
	Units = {
		Unit_101 = { Level = 11, Shards = 40 },
		Unit_105 = { Level = 3, Shards = 0 },
		Unit_107 = { Level = 8, Shards = 2 },
		Unit_999 = { Level = 30, Shards = 0 },
	},
}
local entry = LobbyPlayerDirectory.buildEntry(42, "MintRush", "Loaded", fullData :: any, 11, OPTIONS)

local allowed = {
	UserId = true,
	Username = true,
	Loaded = true,
	LoadState = true,
	TowerTier = true,
	AuraPower = true,
	DeckSlots = true,
}
local onlyAllowed = true
for key in entry :: any do
	if not allowed[key] then
		onlyAllowed = false
		print("unexpected DTO field " .. tostring(key))
	end
end
check(onlyAllowed, "DTO only carries public fields")
check(entry.UserId == 42 and entry.Username == "MintRush", "DTO keeps numeric UserId and Player.Name")
check(entry.TowerTier == 11, "TowerTier comes from the server-computed value, not the account notice record")
check(entry.AuraPower == 1940, "AuraPower comes from Account.AuraPower")
check((entry :: any).Items == nil and (entry :: any).Units == nil, "currency and owned units are not exposed")

check(#entry.DeckSlots == 8, "loaded entry always has eight slots")
local slotsInOrder = true
for index, slot in entry.DeckSlots do
	if slot.SlotIndex ~= index then
		slotsInOrder = false
	end
	for key in slot :: any do
		if key ~= "SlotIndex" and key ~= "UnitId" and key ~= "Level" then
			slotsInOrder = false
		end
	end
end
check(slotsInOrder, "slots are 1..8 with only SlotIndex/UnitId/Level")
check(entry.DeckSlots[1].UnitId == 101 and entry.DeckSlots[1].Level == 11, "slot 1 uses the raid deck, not the normal deck")
check(entry.DeckSlots[2].UnitId == 0 and entry.DeckSlots[2].Level == 0, "empty slot 2 stays empty in place")
check(entry.DeckSlots[3].UnitId == 105 and entry.DeckSlots[3].Level == 3, "slot 3 is not shifted left")
check(entry.DeckSlots[8].UnitId == 107 and entry.DeckSlots[8].Level == 8, "slot 8 keeps its unit and level")
check(LobbyPlayerDirectory.countEquipped(entry) == 3, "equipped count ignores empty slots")
local exposesUnequipped = false
for _, slot in entry.DeckSlots do
	if slot.UnitId == 999 then
		exposesUnequipped = true
	end
end
check(not exposesUnequipped, "unequipped owned units are not exposed")
check(entry.DeckSlots ~= (fullData :: any).Deck, "DTO does not reference the save table")

local emptyDeck = LobbyPlayerDirectory.buildEntry(7, "Empty", "Loaded", {
	Account = { AuraPower = 0 },
	RaidDeck = {},
	Units = {},
}, 1, OPTIONS)
check(#emptyDeck.DeckSlots == 8 and LobbyPlayerDirectory.countEquipped(emptyDeck) == 0, "empty deck keeps eight empty slots")

local pending = loading(9, "Later")
check(not pending.Loaded and pending.LoadState == "Loading", "loading entry is marked as loading")
check(pending.TowerTier == nil and pending.AuraPower == nil and #pending.DeckSlots == 0, "loading entry has no placeholder values")
local failed = LobbyPlayerDirectory.buildEntry(10, "Broken", "Failed", nil, nil, OPTIONS)
check(not failed.Loaded and failed.LoadState == "Failed", "failed load is kept distinct from loading")

-- 정렬: 티어 ↓ → 오오라 ↓ → 사용자명 소문자 ↑ → UserId ↑, 로딩 행은 아래 사용자명 순.
local sorted = LobbyPlayerDirectory.sorted({
	loading(30, "zed"),
	loaded(5, "bori", 10, 1720),
	loaded(4, "Ari", 11, 1830),
	loaded(3, "MintRush", 11, 1940),
	loading(31, "Alpha"),
	loaded(2, "haneul", 12, 2480),
	loaded(1, "GhostKing", 12, 2480),
	loaded(8, "ari", 11, 1830),
	loaded(6, "ari", 11, 1830),
})
check(
	names(sorted) == "GhostKing,haneul,MintRush,Ari,ari,ari,bori,Alpha,zed",
	"sort order is tier, aura, lowercase name, then loading rows: " .. names(sorted)
)
check(sorted[4].UserId == 4 and sorted[5].UserId == 6 and sorted[6].UserId == 8, "same lowercase name falls back to UserId ascending")
check(not sorted[8].Loaded and not sorted[9].Loaded, "loading rows stay below loaded rows")
check(LobbyPlayerDirectory.compare(loaded(1, "a", 3, 0), loaded(2, "b", 2, 999999)), "higher tier wins over higher aura")

-- revision: 오래된·같은 revision 은 버립니다.
check(LobbyPlayerDirectory.shouldAccept(nil, 1), "first snapshot is accepted")
check(LobbyPlayerDirectory.shouldAccept(4, 5), "newer revision is accepted")
check(not LobbyPlayerDirectory.shouldAccept(5, 4), "older fetch response is ignored after a newer event")
check(not LobbyPlayerDirectory.shouldAccept(5, 5), "duplicate revision is ignored")

-- 접속자 대조: 퇴장 행은 되살리지 않고, 아직 스냅샷에 없는 접속자는 로딩 행으로 둡니다.
local reconciled = LobbyPlayerDirectory.reconcile({ loaded(1, "Gone", 5, 5), loaded(2, "Stay", 3, 3) }, {
	{ UserId = 2, Username = "Stay" },
	{ UserId = 3, Username = "Joined" },
})
check(#reconciled == 2, "departed player row is dropped")
check(reconciled[1].UserId == 2 and reconciled[1].Loaded, "present player keeps snapshot data")
check(reconciled[2].UserId == 3 and not reconciled[2].Loaded, "new player appears as loading")

local dummy = LobbyPlayerDirectory.loadTestEntry(1, "LobbyTest_001", 4, 12, 8)
local withDummy = LobbyPlayerDirectory.reconcile({ loaded(2, "Stay", 3, 3), dummy }, {
	{ UserId = 2, Username = "Stay" },
})
check(#withDummy == 2, "load test row stays when that user is not in Players")
check(withDummy[2].LoadTest == true and withDummy[2].UserId == -1 and withDummy[2].Username == "LobbyTest_001", "load test row uses a negative id and the dummy name")
check(withDummy[2].TowerTier == 4 and withDummy[2].AuraPower == 12 and #withDummy[2].DeckSlots == 8, "load test row keeps tier, aura, and an empty deck")
local echoed = LobbyPlayerDirectory.readSnapshot({
	Revision = 3,
	Capacity = 50,
	Players = {
		{ UserId = -1, Username = "LobbyTest_001", Loaded = true, LoadTest = true, TowerTier = 4, AuraPower = 12, DeckSlots = {} },
	},
}, 8)
check(echoed ~= nil and echoed.Players[1].LoadTest == true and echoed.Players[1].UserId == -1, "snapshot keeps a load test row")

-- 네트워크 입력 검증: 형식이 틀린 행과 중복 UserId 는 버리고, 슬롯은 8칸으로 맞춥니다.
local read = LobbyPlayerDirectory.readSnapshot({
	Revision = 7,
	Capacity = 50,
	Players = {
		{ UserId = 1, Username = "A", Loaded = true, TowerTier = 3, AuraPower = 10, DeckSlots = { { UnitId = 101, Level = 2 } } },
		{ UserId = 1, Username = "Dup", Loaded = true, TowerTier = 9, AuraPower = 9, DeckSlots = {} },
		{ UserId = "x", Username = "Bad" },
		{ UserId = 2, Username = "B", Loaded = false, LoadState = "Failed", TowerTier = 99 },
	},
}, 8)
check(read ~= nil and read.Revision == 7, "snapshot revision is read")
if read ~= nil then
	check(#read.Players == 2, "malformed and duplicate rows are dropped")
	check(#read.Players[1].DeckSlots == 8 and read.Players[1].DeckSlots[2].UnitId == 0, "partial deck is padded to eight slots")
	check(read.Players[2].LoadState == "Failed" and read.Players[2].TowerTier == nil, "unloaded row drops sent stats")
end
check(LobbyPlayerDirectory.readSnapshot({ Players = {} }, 8) == nil, "snapshot without revision is rejected")

check(
	LobbyPlayerDirectory.listsEqual({ loaded(1, "A", 1, 1), loaded(2, "B", 2, 2) }, { loaded(2, "B", 2, 2), loaded(1, "A", 1, 1) }),
	"same content in a different order is unchanged"
)
check(not LobbyPlayerDirectory.listsEqual({ loaded(1, "A", 1, 1) }, { loaded(1, "A", 1, 2) }), "aura change is a change")
local deckA = LobbyPlayerDirectory.buildEntry(1, "A", "Loaded", fullData :: any, 11, OPTIONS)
local swapped = table.clone(fullData.RaidDeck)
swapped.UnitSlot1, swapped.UnitSlot3 = swapped.UnitSlot3, swapped.UnitSlot1
local deckB = LobbyPlayerDirectory.buildEntry(1, "A", "Loaded", { Account = fullData.Account, RaidDeck = swapped, Units = fullData.Units } :: any, 11, OPTIONS)
check(not LobbyPlayerDirectory.entriesEqual(deckA, deckB), "deck slot swap is a change")

local function supportedEntry(supportId: number, tier: number, maxLevel: ((number) -> number?)?): LobbyPlayerDirectory.Entry
	return LobbyPlayerDirectory.buildEntry(42, "MintRush", "Loaded", {
		Account = { AuraPower = 1, LevelSupportUnitId = supportId },
		RaidDeck = fullData.RaidDeck,
		Units = fullData.Units,
	} :: any, tier, {
		SlotCount = 8,
		UnitKey = OPTIONS.UnitKey,
		MaxLevel = maxLevel,
	})
end
local raised = supportedEntry(105, 16, nil)
check(raised.DeckSlots[1].Level == 11, "a unit that is not the support target keeps its base level")
check(raised.DeckSlots[3].Level == 16, "the support target uses the tower tier when it is higher")
check(raised.DeckSlots[8].Level == 8, "another owned unit is not raised with the support target")
local capped = supportedEntry(107, 20, function(unitId: number): number?
	return if unitId == 107 then 10 else nil
end)
check(capped.DeckSlots[8].Level == 10, "support level stops at the unit max level")
local higherBase = supportedEntry(101, 9, nil)
check(higherBase.DeckSlots[1].Level == 11, "a higher base level stays above the tower tier")

check(LobbyPlayerDirectory.formatNumber(0) == "0", "zero format")
check(LobbyPlayerDirectory.formatNumber(1940) == "1,940", "thousands format")
check(LobbyPlayerDirectory.formatNumber(123456789012) == "123,456,789,012", "large number format")

if failures > 0 then
	print(`LobbyPlayerDirectory tests failed: {failures} failed, {passed} passed`)
	return
end

print(`LobbyPlayerDirectory tests passed: {passed}`)
