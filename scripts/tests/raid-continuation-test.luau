local R = RaidPartyRules
local F = RaidContinuationRules
local count = 0
local function check(value, message)
	assert(value, message); count += 1
end
local function party(size)
	local p = R.newParty("P", { UserId = 1, Name = "one", DisplayName = "one", TowerTier = 10, DeckReady = true }, 10001, 1, "Public", 100)
	for id = 2, size do
		R.addMember(p, { UserId = id, Name = tostring(id), DisplayName = tostring(id), TowerTier = 10, DeckReady = true }, 1, 100)
	end
	p.State = "Departed"; p.Phase = "Result"; p.MatchId = "M1"; p.LastActivityAt = 150
	return p
end
do
	local p = party(4)
	check(not F.begin(p, 2, "Retry", "V", 200), "nonleader cannot propose")
	check(not F.begin(p, 1, "Other", "V", 200), "unknown action rejected")
	check(F.begin(p, 1, "Retry", "V", 200), "leader proposes")
	check(p.Vote.Answers["1"] == "Yes", "leader automatically agrees")
	check(not F.begin(p, 1, "Lobby", "V2", 200), "one vote only")
	check(not F.answer(p, 9, "V", true, 201), "nonmember rejected")
	check(not F.answer(p, 2, "old", true, 201), "old vote rejected")
	check(F.answer(p, 2, "V", true, 201), "member agrees")
	check(not F.answer(p, 2, "V", true, 202), "duplicate answer ignored")
	check(F.answer(p, 3, "V", false, 202), "member declines")
	local deadline = 200 + F.VoteSeconds
	check(F.VoteSeconds == 20, "party members have 20 seconds to answer")
	check(F.finish(p, deadline - 1) == nil, "wait for pending member")
	check(not F.answer(p, 4, "V", true, deadline), "deadline is exclusive")
	local yes, no = F.finish(p, deadline)
	check(#yes == 2 and #no == 2 and no[2] == 4, "timeout treated as rejection")
end
do
	local p = party(2)
	F.begin(p, 1, "Lobby", "V", 200)
	F.answer(p, 2, "V", true, 201)
	local yes, no = F.finish(p, 201)
	check(#yes == 2 and #no == 0, "all answered finishes before the vote deadline")
	check(F.remove(p, 1, 202) and p.LeaderUserId == 2 and p.Vote == nil, "leader exit cancels vote and delegates")
	check(not F.answer(p, 2, "V", true, 203), "cancelled consent cannot return")
	check(F.begin(p, 2, "Retry", "V2", 203), "new leader may start new vote")
	check(#(F.finish(p, 203)) == 1, "solo immediately proceeds")
	check(F.remove(p, 2, 204) and p.State == "Closed", "last exit closes")
end
do
	local p = party(3)
	F.begin(p, 1, "Retry", "V", 200)
	F.answer(p, 2, "V", true, 201)
	F.remove(p, 2, 202)
	F.answer(p, 3, "V", true, 203)
	local yes = F.finish(p, 203)
	check(#yes == 2 and yes[2] == 3, "accepted leaver excluded")
	p.Phase = "Preparing"
	F.remove(p, 1, 204)
	check(p.Phase == "Result" and p.Vote == nil, "leader exit while reserving cancels preparation")
end
do
	local p = party(2)
	p.Phase = "InRaid"
	check(not R.isExpired(p, 1000), "battle ignores idle timer")
	local expires = p.MaxWaitingExpiresAt
	R.heartbeat(p, {1,2}, expires - 1)
	check(R.isExpired(p, expires), "heartbeat cannot extend absolute lifetime")
	local expired, removed = R.expireIfDue(p, expires)
	check(expired and #removed == 2 and p.MatchId == "M1", "party expiry keeps match identity")
	check(not F.begin(p, 1, "Retry", "V", expires), "expired party cannot replay")
	local result = party(1)
	check(not R.isExpired(result, 449) and R.isExpired(result, 450), "results expire after five idle minutes")
end
do
	local p = party(2)
	local transfer = F.openTransfer({ Id = "T", Action = "Retry", SourceMatchId = "M1", NextMatchId = "M2", PlaceId = 2,
		ReservedServerId = "server-a", Deadline = 500, StartedAt = 200, UserIds = { 1, 2 }, SourceJobId = "job",
		Kind = "ReservedRaid", Roster = { { UserId = 1, Slot = 1, Name = "one" }, { UserId = 2, Slot = 2, Name = "two" } } })
	p.Phase = "Moving"; p.Transfer = transfer
	check(F.noteArrival(p, 1, "server-a", "T", 220, "M2") == "Arrived" and p.MatchId == "M1", "one arrival does not adopt the match")
	check(F.noteArrival(p, 1, "server-a", "T", 221, "M2") == "Same", "arrival is idempotent")
	check(F.noteArrival(p, 9, "server-a", "T", 221, "M2") == "Reject", "a non-member cannot arrive")
	check(F.noteArrival(p, 2, "other-server", "T", 221, "M2") == "Reject", "the wrong server cannot confirm arrival")
	check(F.markLeft(transfer, 2) and F.noteArrival(p, 2, "server-a", "T", 222, "M2") == "Reject", "a leaver is not restored")
	transfer.Members["2"] = "Requested"
	check(F.noteArrival(p, 2, "server-a", "T", 223, "M2") == "Arrived" and p.MatchId == "M2", "the last arrival adopts the next match")
	check(p.Transfer.Status == "Completed", "the transfer completes only when nobody is still pending")
	check(not F.allowsSourceWrite(p, "M1", "job"), "the source server cannot overwrite an adopted match")
end
do
	local p = party(2)
	p.Phase = "Moving"
	p.Transfer = F.openTransfer({ Id = "T", Action = "Lobby", SourceMatchId = "M1", NextMatchId = "M1", PlaceId = 1,
		ReservedServerId = "lobby-a", Deadline = 300, StartedAt = 200, UserIds = { 1, 2 }, SourceJobId = "job", Kind = "ReservedLobby" })
	check(F.canReplaceDestination(p.Transfer) and F.replaceDestination(p.Transfer, "lobby-b"), "an empty failure can change the lobby once")
	check(not F.canReplaceDestination(p.Transfer), "a second failure does not mint another lobby")
	check(F.failureAction(p.Transfer, "DestinationGone", 1, 3, 220) == "Stop", "a replaced dead lobby stops instead of splitting")
	p.Transfer.Replacements = 0
	p.Transfer.Members["1"] = "Arrived"
	check(F.failureAction(p.Transfer, "Full", 1, 3, 220) == "Retry", "a full lobby with arrivals retries the same server")
	check(not F.canReplaceDestination(p.Transfer), "arrivals block a destination change")
	check(F.expireTransfer(p, 300) == "Strand" and p.Phase == "Moving" and p.Members[1].UserId == 1, "expiry keeps the party when someone arrived")
	check(F.noteArrival(p, 2, "lobby-b", "T", 301, nil) == "Arrived", "a requested member can still be confirmed after expiry")
end
do
	local p = party(1)
	p.Phase = "Moving"
	p.Transfer = F.openTransfer({ Id = "T", Action = "Retry", SourceMatchId = "M1", NextMatchId = "M2", PlaceId = 2,
		ReservedServerId = "server-a", Deadline = 260, StartedAt = 200, UserIds = { 1 }, SourceJobId = "job", Kind = "ReservedRaid" })
	check(F.expireTransfer(p, 260) == "Revert" and p.Phase == "Result" and p.Transfer == nil and #p.Members == 1, "expiry without travel returns to the result")
	check(F.failureAction({ Status = "Open", Deadline = 10, Replacements = 0, Members = {} }, "Unauthorized", 0, 3, 1) == "Stop", "an unauthorized teleport is not retried")
	local public = F.openTransfer({ Id = "P", Action = "Lobby", SourceMatchId = "M1", NextMatchId = "M1", PlaceId = 1,
		ReservedServerId = "lobby-a", Deadline = 300, StartedAt = 200, UserIds = { 1, 2 }, SourceJobId = "job", Kind = "ReservedLobby" })
	public.PublicLobby = true
	local home = party(2)
	home.Phase = "Moving"; home.Transfer = public
	check(F.noteArrival(home, 1, "", "P", 220, nil) == "Arrived", "a public lobby accepts the first arrival")
	check(F.noteArrival(home, 2, "", "P", 221, nil) == "Arrived", "the rest of the party can join that public lobby")
	check(F.noteArrival(home, 2, "other", "P", 222, nil) == "Same", "an arrived member stays arrived")
end
print(`raid-continuation: {count} passed`)
