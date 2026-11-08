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
	check(F.finish(p, 209) == nil, "wait for pending member")
	check(not F.answer(p, 4, "V", true, 210), "deadline is exclusive")
	local yes, no = F.finish(p, 210)
	check(#yes == 2 and #no == 2 and no[2] == 4, "timeout treated as rejection")
end
do
	local p = party(2)
	F.begin(p, 1, "Lobby", "V", 200)
	F.answer(p, 2, "V", true, 201)
	local yes, no = F.finish(p, 201)
	check(#yes == 2 and #no == 0, "all answered finishes before ten seconds")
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
print(`raid-continuation: {count} passed`)
