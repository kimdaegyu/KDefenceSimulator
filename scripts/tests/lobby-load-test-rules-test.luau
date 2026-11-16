-- Prepend LobbyLoadTestRules.luau with its final `return LobbyLoadTestRules` removed.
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

local function ids(from: number, to: number): { number }
	local values = {}
	for value = from, to do
		table.insert(values, value)
	end
	return values
end

local AURAS = { "AttackBonus", "AttackSpeedBonus", "DamageReduction", "HealthRegen" }

local function catalog(): LobbyLoadTestRules.Catalog
	return {
		TowerTiers = ids(1, 50),
		AuraPowers = ids(1, 100),
		AuraTypes = AURAS,
	}
end

local function defaultConfig(): LobbyLoadTestRules.Config
	return {
		Enabled = false,
		Count = 45,
		TowerTierMin = 1,
		TowerTierMax = 10,
		AuraPowerMin = 1,
		AuraPowerMax = 20,
		AuraType = "Random",
		Seed = 20261116,
		PlacementMode = "Dispersed",
		MovementEnabled = false,
		MoveRadius = 12,
		SpawnInterval = 0.05,
	}
end

check(LobbyLoadTestRules.canRun(true, "Lobby", true) == true, "studio lobby with the flag runs")
local liveOk, liveReason = LobbyLoadTestRules.canRun(false, "Lobby", true)
check(liveOk == false and liveReason == "studio", "a live server does not run even when enabled")
local gameOk, gameReason = LobbyLoadTestRules.canRun(true, "Game", true)
check(gameOk == false and gameReason == "place", "game place does not run")
local offOk, offReason = LobbyLoadTestRules.canRun(true, "Lobby", false)
check(offOk == false and offReason == "disabled", "disabled studio lobby does not spawn")

local defaultErrors = LobbyLoadTestRules.validate(defaultConfig(), catalog())
check(#defaultErrors == 0, "the default lobby load test config is valid against the real id ranges")

local same = defaultConfig()
same.TowerTierMin = 7
same.TowerTierMax = 7
same.AuraPowerMin = 20
same.AuraPowerMax = 20
same.AuraType = "HealthRegen"
check(#LobbyLoadTestRules.validate(same, catalog()) == 0, "equal min and max is a valid fixed value")

local fixed = LobbyLoadTestRules.rollAll(20261116, 45, 7, 7, 20, 20, "HealthRegen", AURAS)
check(#fixed == 45, "fixed roll creates one entry per character")
local allFixed = true
for _, roll in fixed do
	if roll.TowerTier ~= 7 or roll.AuraPower ~= 20 or roll.AuraType ~= "HealthRegen" then
		allFixed = false
	end
end
check(allFixed, "equal bounds apply one tier, one power, and one aura to every character")
check(fixed[1].Name == "LobbyTest_001" and fixed[45].Name == "LobbyTest_045", "names run from LobbyTest_001 to LobbyTest_045")

local repeated = LobbyLoadTestRules.rollAll(20261116, 45, 1, 10, 1, 20, "Random", AURAS)
local again = LobbyLoadTestRules.rollAll(20261116, 45, 1, 10, 1, 20, "Random", AURAS)
local stable = true
for index, roll in repeated do
	local other = again[index]
	if other.TowerTier ~= roll.TowerTier or other.AuraPower ~= roll.AuraPower or other.AuraType ~= roll.AuraType then
		stable = false
	end
end
check(stable, "the same seed repeats the same rolls")

local otherSeed = LobbyLoadTestRules.rollAll(7, 45, 1, 10, 1, 20, "Random", AURAS)
local changed = false
for index, roll in repeated do
	local other = otherSeed[index]
	if other.TowerTier ~= roll.TowerTier or other.AuraPower ~= roll.AuraPower or other.AuraType ~= roll.AuraType then
		changed = true
	end
end
check(changed, "a different seed changes the roll")

local mixed = LobbyLoadTestRules.rollAll(20261116, 12, 1, 1, 1, 20, "Random", AURAS)
local tierLocked = true
local powerVaries = false
local auraKnown = true
for _, roll in mixed do
	if roll.TowerTier ~= 1 then
		tierLocked = false
	end
	if roll.AuraPower ~= 1 then
		powerVaries = true
	end
	local found = false
	for _, auraType in AURAS do
		if auraType == roll.AuraType then
			found = true
		end
	end
	if not found then
		auraKnown = false
	end
end
check(tierLocked and powerVaries and auraKnown, "tier and aura power are rolled independently and aura stays in the catalog")
check(#LobbyLoadTestRules.rollAll(1, 0, 1, 10, 1, 20, "Random", AURAS) == 0, "a count of zero rolls nobody")

local function hasError(errors: { string }, needle: string): boolean
	for _, message in errors do
		if string.find(message, needle, 1, true) ~= nil then
			return true
		end
	end
	return false
end

local badTier = defaultConfig()
badTier.TowerTierMax = 999
local tierErrors = LobbyLoadTestRules.validate(badTier, catalog())
check(hasError(tierErrors, "TowerTierMax 999"), "an unknown tower tier is reported with the bad value")

local reversed = defaultConfig()
reversed.AuraPowerMin = 20
reversed.AuraPowerMax = 1
check(hasError(LobbyLoadTestRules.validate(reversed, catalog()), "AuraPowerMin 20"), "a reversed aura range is reported")

local gapped = defaultConfig()
gapped.TowerTierMin = 1
gapped.TowerTierMax = 3
local gapCatalog = catalog()
gapCatalog.TowerTiers = { 1, 3 }
check(hasError(LobbyLoadTestRules.validate(gapped, gapCatalog), "2"), "a missing tier inside the range is reported")

local badAura = defaultConfig()
badAura.AuraType = "NotAnAura"
check(hasError(LobbyLoadTestRules.validate(badAura, catalog()), "NotAnAura"), "an unknown aura type is reported")

local badMode = defaultConfig()
badMode.PlacementMode = "Circle"
check(hasError(LobbyLoadTestRules.validate(badMode, catalog()), "Dispersed"), "placement mode must be Dispersed or Crowded")

local badCount = defaultConfig()
badCount.Count = 81
check(#LobbyLoadTestRules.validate(badCount, catalog()) > 0, "count above the safety cap is rejected")

local zero = defaultConfig()
zero.Count = 0
check(#LobbyLoadTestRules.validate(zero, catalog()) == 0, "count zero is the baseline scenario")

local slow = defaultConfig()
slow.SpawnInterval = 5
check(hasError(LobbyLoadTestRules.validate(slow, catalog()), "SpawnInterval"), "a long spawn interval is rejected")

check(LobbyLoadTestRules.isBlocked(5, 5, { { MinX = 0, MaxX = 10, MinZ = 0, MaxZ = 10 } }), "a point inside a forbidden box is blocked")
check(not LobbyLoadTestRules.isBlocked(11, 5, { { MinX = 0, MaxX = 10, MinZ = 0, MaxZ = 10 } }), "a point outside a forbidden box is free")
check(LobbyLoadTestRules.neighborsSupport(10, { 10, 9, 10, 8 }, 4), "nearby floors within the drop limit can be used")
check(not LobbyLoadTestRules.neighborsSupport(10, { 10, 9, 10 }, 4), "a missing side is treated as an edge")
check(not LobbyLoadTestRules.neighborsSupport(10, { 10, 10, 10, 5 }, 4), "a cliff drop is not a spawn cell")

local line = {
	{ X = 0, Z = 0, Y = 1 },
	{ X = 10, Z = 0, Y = 1 },
	{ X = 20, Z = 0, Y = 1 },
	{ X = 30, Z = 0, Y = 1 },
}
local spread = LobbyLoadTestRules.pickPlacement(line, 2, "Dispersed", 0, 0)
check(#spread == 2, "dispersed placement returns the requested count")
check(
	(spread[1].X == 0 and spread[2].X == 30) or (spread[1].X == 30 and spread[2].X == 0),
	"dispersed placement uses both ends of the floor"
)

local crowdCells = {
	{ X = 0, Z = 0, Y = 2 },
	{ X = 4, Z = 0, Y = 2 },
	{ X = 100, Z = 0, Y = 2 },
}
local crowd = LobbyLoadTestRules.pickPlacement(crowdCells, 2, "Crowded", 0, 0)
check(#crowd == 2, "crowded placement returns two cells")
local crowdFar = false
for _, cell in crowd do
	if cell.X == 100 then
		crowdFar = true
	end
end
check(not crowdFar, "crowded placement stays by the center instead of the far cell")

local session = LobbyLoadTestRules.newSession()
local first = LobbyLoadTestRules.begin(session)
check(LobbyLoadTestRules.trySpawn(session, first, 1), "the active generation can spawn")
check(LobbyLoadTestRules.trySpawn(session, first, 2), "a second index spawns")
check(not LobbyLoadTestRules.trySpawn(session, first, 1), "the same index does not spawn twice")
check(LobbyLoadTestRules.spawnedCount(session, first) == 2, "the active generation counts both spawns")
local second = LobbyLoadTestRules.begin(session)
check(not LobbyLoadTestRules.isActive(session, first), "a new start retires the previous generation")
check(not LobbyLoadTestRules.trySpawn(session, first, 3), "a cancelled generation cannot continue spawning")
check(LobbyLoadTestRules.spawnedCount(session, first) == 0, "a cancelled generation does not keep characters")
check(LobbyLoadTestRules.trySpawn(session, second, 1), "the replacement generation starts empty")
check(LobbyLoadTestRules.spawnedCount(session, second) == 1, "restart does not accumulate the previous characters")

if failures > 0 then
	print(`{failures} failed, {passed} passed`)
	error("lobby load test rules failed")
end
print(`lobby load test rules: {passed} passed`)
