-- Prepended with ServerUpdateRules.luau (return removed).
local Rules = ServerUpdateRules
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

local function policy(overrides: { [string]: any })
	local input = {
		PlaceVersion = 10,
		IsStudio = false,
		ConfigReady = true,
		UpdateValid = true,
		MinPlaceVersion = 11,
		UpdateMode = "Drain",
	}
	for key, value in overrides do
		(input :: any)[key] = value
	end
	return input
end

check(Rules.serverState(policy({ PlaceVersion = 11, MinPlaceVersion = 11 })) == "Active", "current version stays active under drain")
check(Rules.serverState(policy({ PlaceVersion = 12, MinPlaceVersion = 11, UpdateMode = "Drain" })) == "Active", "newer than minimum stays active")
check(Rules.serverState(policy({ PlaceVersion = 10, MinPlaceVersion = 11, UpdateMode = "Normal" })) == "Active", "old version with normal does not drain")
check(Rules.serverState(policy({})) == "Draining", "old version with drain is draining")
check(Rules.serverState(policy({ MinPlaceVersion = 0 })) == "Active", "zero minimum never drains")
check(Rules.serverState(policy({ IsStudio = true })) == "Active", "studio does not auto teleport")
check(Rules.serverState(policy({ PlaceVersion = 0, MinPlaceVersion = 1 })) == "Active", "place version zero does not auto teleport")
check(Rules.serverState(policy({ ConfigReady = false })) == "Active", "unread config does not teleport")
check(Rules.serverState(policy({ UpdateValid = false })) == "Active", "invalid update settings do not teleport")
check(Rules.serverState(policy({ UpdateMode = "Immediate" })) == "Active", "immediate is not a drain mode")
check(Rules.serverState(policy({ MinPlaceVersion = 1.5 })) == "Active", "fractional minimum does not drain")
check(Rules.serverState(policy({ MinPlaceVersion = -1 })) == "Active", "negative minimum does not drain")

local function arrival(overrides: { [string]: any })
	local input = {
		Hops = 0,
		SourceVersion = 0,
		ArrivalVersion = 10,
		ServerState = "Draining",
		ConfigReady = true,
		UpdateValid = true,
	}
	for key, value in overrides do
		(input :: any)[key] = value
	end
	return input
end

local action, reason = Rules.arrivalAction(arrival({}))
check(action == "Migrate" and reason == "Ok", "first draining arrival can move")
action, reason = Rules.arrivalAction(arrival({ ServerState = "Active" }))
check(action == "Play" and reason == "Active", "active arrival does not move")
action, reason = Rules.arrivalAction(arrival({ Hops = 2 }))
check(action == "Hold" and reason == "HopLimit", "two hops stop the loop")
action, reason = Rules.arrivalAction(arrival({ Hops = 1, SourceVersion = 10, ArrivalVersion = 10 }))
check(action == "Hold" and reason == "VersionStalled", "same arrival version stops new servers")
action, reason = Rules.arrivalAction(arrival({ Hops = 1, SourceVersion = 10, ArrivalVersion = 9 }))
check(action == "Hold" and reason == "VersionStalled", "older arrival version stops new servers")
action, reason = Rules.arrivalAction(arrival({ Hops = 1, SourceVersion = 10, ArrivalVersion = 11 }))
check(action == "Migrate", "a higher arrival version may move once more")
action, reason = Rules.arrivalAction(arrival({ ConfigReady = false }))
check(action == "Play", "config outage does not continue a redirect")
action, reason = Rules.arrivalAction(arrival({ UpdateValid = false }))
check(action == "Play", "invalid config does not continue a redirect")

check(Rules.mayStart("Idle", 0, 10), "idle can start")
check(Rules.mayStart("Migrating", 0, 44) == false, "migration lock blocks a second start")
check(Rules.mayStart("Migrating", 0, 45), "migration lock expires")
check(Rules.mayStart("Held", 0, 100) == false, "held does not auto start")

check(Rules.restartBlocksNewMatch(600, 300, 90) == false, "ten minutes allows a normal match")
check(Rules.restartBlocksNewMatch(600, 420, 90) == false, "ten minutes allows a night match")
check(Rules.restartBlocksNewMatch(600, 180, 90) == false, "ten minutes allows a raid")
check(Rules.restartBlocksNewMatch(60, 300, 90), "one minute blocks a normal match")
check(Rules.restartBlocksNewMatch(60, 180, 90), "one minute blocks a raid")
check(Rules.restartBlocksNewMatch(nil, 180, 90), "an unreadable restart time blocks a new match")
check(Rules.raidStartDisposition({ CombatStarted = true, Draining = true, RestartBlocks = true, OperationBlocked = false }) == "Continue", "a started raid continues during drain")
check(Rules.raidStartDisposition({ CombatStarted = false, Draining = true, RestartBlocks = false, OperationBlocked = false }) == "Abort", "drain before the raid starts aborts together")
check(Rules.raidStartDisposition({ CombatStarted = false, Draining = false, RestartBlocks = true, OperationBlocked = false }) == "Abort", "a near restart aborts an unstarted raid")
check(Rules.raidStartDisposition({ CombatStarted = false, Draining = false, RestartBlocks = false, OperationBlocked = false }) == "Start", "a ready raid server starts normally")

check(Rules.retryDelay(1, false) == 3, "first update failure waits 3 seconds")
check(Rules.retryDelay(2, false) == 8, "second update failure waits 8 seconds")
check(Rules.retryDelay(3, false) == nil, "third update failure stops")
check(Rules.retryDelay(1, true) == 15, "flooded update failure waits 15 seconds")
check(Rules.retryDelay(3, true) == nil, "flooded still stops after the attempt cap")

local hops, source = Rules.readHint({ UpdateHops = 1, UpdateSourceVersion = 8 })
check(hops == 1 and source == 8, "update hint is read")
hops, source = Rules.readHint({ UpdateHops = "1", AreaId = 3 })
check(hops == 0 and source == 0, "bad hint is not authority")
hops, source = Rules.readHint(nil)
check(hops == 0 and source == 0, "missing teleport data has no hops")

print(`server-update-rules: {passed} passed, {failures} failed`)
if failures > 0 then
	error(`{failures} failure(s)`)
end
