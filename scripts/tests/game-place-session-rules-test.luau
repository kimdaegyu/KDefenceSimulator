-- GamePlaceSessionRules is prepended by the test runner.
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

local function personal(seed: string, userId: number, areaType: string, now: number)
	return GamePlaceSessionRules.createPersonal({
		SessionId = "session-" .. seed,
		ServerId = "server-" .. seed,
		UserId = userId,
		AreaId = 1,
		Stage = 1,
		AreaType = areaType,
		PlaceId = 71376658886423,
		Now = now,
	})
end

local function admit(record, userId: number, now: number, arrived: boolean, started: boolean)
	return GamePlaceSessionRules.evaluate({
		Record = record,
		UserId = userId,
		PlaceId = 71376658886423,
		PrivateServerId = record.PrivateServerId,
		PrivateServerOwnerId = 0,
		Now = now,
		AlreadyArrived = arrived,
		CombatStarted = started,
	})
end

local now = 1000
local first = personal("a", 11, "Normal", now)
local second = personal("b", 22, "Normal", now)
check(first ~= nil and second ~= nil, "personal sessions are created")
check(first.ReservedServerId ~= second.ReservedServerId, "simultaneous personal entries use different servers")
check(GamePlaceSessionRules.reuseTravel(true) == true, "an in-progress travel is not a new session")
local replay = personal("c", 11, "Normal", now + 10)
check(replay.SessionId ~= first.SessionId and replay.ReservedServerId ~= first.ReservedServerId, "a new play uses a new id")

local night = personal("night", 11, "Night", now)
local element = personal("element", 11, "Element", now)
check(night.Kind == "Personal" and #night.AllowedUserIds == 1, "night session is a single owner")
check(element.Kind == "Personal" and element.ReservedServerId ~= night.ReservedServerId, "element session is isolated")
check(GamePlaceSessionRules.createPersonal({
	SessionId = "raid",
	ServerId = "raid-server",
	UserId = 11,
	AreaId = 9,
	Stage = 1,
	AreaType = "Raid",
	PlaceId = 1,
	Now = now,
}) == nil, "raid is not a personal session")

local raid = GamePlaceSessionRules.createRaid({
	SessionId = "match-1",
	ServerId = "raid-server-1",
	PartyId = "party-1",
	AreaId = 100,
	Stage = 2,
	PlaceId = 71376658886423,
	Roster = { 1, 2, 3, 4 },
	Now = now,
})
local otherRaid = GamePlaceSessionRules.createRaid({
	SessionId = "match-2",
	ServerId = "raid-server-2",
	PartyId = "party-2",
	AreaId = 100,
	Stage = 2,
	PlaceId = 71376658886423,
	Roster = { 5 },
	Now = now,
})
check(raid ~= nil and #raid.AllowedUserIds == 4, "raid roster can hold four players")
check(otherRaid.ReservedServerId ~= raid.ReservedServerId, "different raid parties use different servers")
local sameDestination = true
for _, userId in { 1, 2, 3, 4 } do
	local decision = admit(raid, userId, now + 1, false, false)
	if not decision.Admit or not decision.StartCombat then
		sameDestination = false
	end
end
check(sameDestination, "the same raid roster is admitted to one destination")
check(GamePlaceSessionRules.sameDestination(raid, raid), "raid retries keep the same destination")
check(not GamePlaceSessionRules.sameDestination(raid, otherRaid), "other parties are not the same destination")

local outsider = admit(raid, 99, now + 1, false, false)
check(not outsider.Admit and not outsider.StartCombat and outsider.Reason == "NotAllowed", "a user outside the raid roster is rejected")
local intruder = admit(first, 22, now + 1, false, false)
check(not intruder.Admit and not intruder.StartCombat and intruder.Reason == "NotAllowed", "another user cannot enter a personal session")

local travel = { Attempts = 1, Pending = false }
local action, retried = GamePlaceSessionRules.failTravel(travel, GamePlaceSessionRules.MaxTravelAttempts)
check(action == "retry" and retried.Attempts == 2 and retried.Pending, "a failed teleport schedules one retry")
local ignored = GamePlaceSessionRules.failTravel(retried, GamePlaceSessionRules.MaxTravelAttempts)
check(ignored == "ignore", "a second failure callback does not schedule another retry")
check(GamePlaceSessionRules.sameDestination(first, first), "the retry still names the original destination")

local partial = GamePlaceSessionRules.noteArrival(raid, 1)
check(partial.State == "Active" and #partial.AllowedUserIds == 4, "the first arrival does not consume the roster")
check(#partial.ArrivedUserIds == 1, "only the arrived player is recorded")
local partner = admit(partial, 2, now + 5, false, true)
check(partner.Admit and not partner.StartCombat, "a later party member joins without starting combat again")
check(not GamePlaceSessionRules.mayRetire(partial), "cleanup does not retire a session someone has entered")

local exhausted = { Attempts = 3, Pending = false }
check(GamePlaceSessionRules.failTravel(exhausted, 3) == "giveup", "retries stop at the cap")
check(GamePlaceSessionRules.reuseTravel(false) == false, "a finished travel can start a new session")

local missing = GamePlaceSessionRules.evaluate({
	Record = nil,
	UserId = 11,
	PlaceId = 1,
	PrivateServerId = "server-a",
	PrivateServerOwnerId = 0,
	Now = now,
	AlreadyArrived = false,
	CombatStarted = false,
})
check(not missing.Admit and not missing.StartCombat and missing.Reason == "Missing", "a missing record never starts combat")
local expired = admit(first, 11, first.ArrivalDeadline, false, false)
check(not expired.Admit and expired.Reason == "Expired", "a late personal arrival is rejected")
local tampered = table.clone(first)
tampered.PrivateServerId = "other-server"
local mismatch = GamePlaceSessionRules.evaluate({
	Record = tampered,
	UserId = 11,
	PlaceId = first.PlaceId,
	PrivateServerId = first.PrivateServerId,
	PrivateServerOwnerId = 0,
	Now = now,
	AlreadyArrived = false,
	CombatStarted = false,
})
check(not mismatch.Admit and mismatch.Reason == "ServerMismatch", "a mismatched server is rejected")
local ended = table.clone(first)
ended.State = "Ended"
local closed = admit(ended, 11, now, false, false)
check(not closed.Admit and closed.Reason == "Ended", "an ended session is rejected")
local tooMany = table.clone(raid)
tooMany.AllowedUserIds = { 1, 2, 3, 4, 5 }
local crowded = admit(tooMany, 1, now, false, false)
check(not crowded.Admit and crowded.Reason == "Capacity", "a raid above four players is rejected")
local again = admit(first, 11, now + 1, true, true)
check(not again.Admit and again.Reason == "Reconnect" and not again.StartCombat, "personal reconnect is not added")

check(GamePlaceSessionRules.returnAction(0, 3) == "Teleport", "the first lobby return is a teleport")
check(GamePlaceSessionRules.returnAction(2, 3) == "Teleport", "lobby return stays inside the retry cap")
check(GamePlaceSessionRules.returnAction(3, 3) == "Kick", "a failed lobby return stops instead of looping")
check(GamePlaceSessionRules.returnAction(3, 3, "NotAllowed") == "Kick", "an unauthorized player can still be kicked")
check(GamePlaceSessionRules.returnAction(3, 3, "ServerMismatch") == "Stop", "a platform server mismatch does not kick")
check(GamePlaceSessionRules.returnAction(3, 3, "NotReserved") == "Stop", "a public replacement server does not kick")
check(GamePlaceSessionRules.returnAction(1, 3, "ServerMismatch") == "Teleport", "mismatch still tries a bounded lobby return")
check(GamePlaceSessionRules.returnAction(3, 3, "Missing") == "Stop", "a missing session returns without a kick")
check(GamePlaceSessionRules.returnAction(3, 3, "Reconnect") == "Stop", "personal reconnect denial does not kick")

local legacy = {
	Kind = "Raid",
	PrivateServerId = "legacy-server",
	PlaceId = 71376658886423,
	AccessCode = "secret-access-code",
	AllowedUserIds = { 7, 8 },
	State = "Departing",
	CreatedAt = now,
	ArrivalDeadline = now + 60,
}
local legacyRoute = GamePlaceSessionRules.routeOf(legacy)
check(legacyRoute ~= nil and legacyRoute.Field == "ReservedServerAccessCode", "a stored access code still selects the old server")
local both = table.clone(legacy)
both.ReservedServerId = "new-guid"
local preferred = GamePlaceSessionRules.routeOf(both)
check(preferred.Field == "ReservedServerId" and preferred.Value == "new-guid", "a new id is not combined with an access code")
local legacyAdmit = GamePlaceSessionRules.evaluate({
	Record = legacy,
	UserId = 7,
	PlaceId = legacy.PlaceId,
	PrivateServerId = legacy.PrivateServerId,
	PrivateServerOwnerId = 0,
	Now = now,
	AlreadyArrived = false,
	CombatStarted = false,
})
check(legacyAdmit.Admit and legacyAdmit.StartCombat, "an in-flight legacy raid record can still be entered")
local code, message = GamePlaceSessionRules.playerMessage("NotAllowed")
check(string.find(message, "secret-access-code", 1, true) == nil and string.find(code .. message, "AccessCode", 1, true) == nil, "player text does not include the access code")
check(GamePlaceSessionRules.allowStudioBypass(true, true, "") == true, "studio test can start without a reserved server")
check(GamePlaceSessionRules.allowStudioBypass(false, true, "") == false, "live servers do not use the studio bypass")
check(GamePlaceSessionRules.allowStudioBypass(true, true, "server-a") == false, "a reserved studio server is still checked")
check(GamePlaceSessionRules.destinationMissing("GameNotFound", nil) == true, "a missing instance is a closed server")
check(GamePlaceSessionRules.destinationMissing("GameEnded", nil) == true, "an ended instance is a closed server")
check(GamePlaceSessionRules.destinationMissing(nil, "The requested experience instance is no longer available") == true, "the closed-server message is recognized")
check(GamePlaceSessionRules.destinationMissing(nil, "busy") == false, "a temporary teleport failure is not a closed server")
check(GamePlaceSessionRules.destinationMissing(nil, nil) == false, "an empty teleport failure is not a closed server")
check(GamePlaceSessionRules.destinationMissing(nil, "Could not finish loading") == false, "a loading failure is not a closed server")
check(GamePlaceSessionRules.teleportBusy("Could not finish loading the experience") == true, "a loading failure can be retried on the same server")
check(GamePlaceSessionRules.teleportBusy("The previous teleport is in processing") == true, "an in-progress teleport is retried later")
check(GamePlaceSessionRules.teleportBusy("GameNotFound") == false, "a missing server is not a busy teleport")
check(GamePlaceSessionRules.teleportBusy(nil) == false, "an empty teleport error is not busy")
check(GamePlaceSessionRules.classifyTeleport("GameFull", nil) == "Full", "a full server is distinct from a missing server")
check(GamePlaceSessionRules.classifyTeleport("GameEnded", nil) == "DestinationGone", "an ended server is a destination failure")
check(GamePlaceSessionRules.classifyTeleport("Flooded", nil) == "Busy", "too many requests can be retried")
check(GamePlaceSessionRules.classifyTeleport("IsTeleporting", nil) == "Busy", "an in-progress teleport can be retried")
check(GamePlaceSessionRules.classifyTeleport("Unauthorized", nil) == "Unauthorized", "a permission failure is not retried as busy")
check(GamePlaceSessionRules.classifyTeleport("Failure", "Could not finish loading the experience") == "Busy", "a loading failure stays on the same destination")
check(GamePlaceSessionRules.classifyTeleport(nil, "Game is full") == "Full", "a full-server message is classified without the enum")

local public = GamePlaceSessionRules.evaluate({
	Record = first,
	UserId = 11,
	PlaceId = first.PlaceId,
	PrivateServerId = "",
	PrivateServerOwnerId = 0,
	Now = now,
	AlreadyArrived = false,
	CombatStarted = false,
})
check(not public.Admit and public.Reason == "NotReserved", "a public server cannot start the session")

if failures > 0 then
	error(`game-place-session-rules: {failures} failed, {passed} passed`)
end
print(`game-place-session-rules: {passed} passed`)
