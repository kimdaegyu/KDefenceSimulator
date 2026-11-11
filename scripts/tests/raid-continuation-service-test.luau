do
	local match = reset(4)
	local service = makeService(); service.init(match)
	check(storage.Party.Phase == "InRaid" and holders[1] == "P", "arrival preserves party")
	finished = true; advance(1)
	check(storage.Party.Phase == "Result", "result becomes available")
	request(members[2], "Retry")
	check(storage.Party.Vote == nil, "server rejects nonleader proposal")
	request(members[1], "Retry")
	local vote = storage.Party.Vote.Id
	request(members[2], "Answer", {Id=vote, Accept=false})
	request(members[3], "Answer", {Id=vote, Accept=true})
	check(holders[2] == nil and lobbyExits[1] == 2, "decline immediately leaves and returns")
	advance(10)
	check(holders[4] == nil and #lobbyExits == 2, "timeout leaves without consent")
	check(#teleports == 2, "only accepted players travel")
	check(teleports[1].Options.ReservedServerId == teleports[2].Options.ReservedServerId, "one destination")
	check(teleports[1].Options.ReservedServerAccessCode == nil, "new transfer does not keep a legacy access code")
	local nextId = teleports[1].Options:GetTeleportData().RaidMatchId
	check(nextId ~= "M" and storage.Party.MatchId == nextId, "retry creates fresh match")
	check(holders[1] == "P" and holders[3] == "P", "accepted players retain party")
	transport.TeleportInitFailed:Fire(members[1], nil, nil, nil, teleports[1].Options)
	advance(3)
	check(#teleports == 3 and teleports[3].Options:GetTeleportData().RaidMatchId == nextId, "failed teleport reuses committed destination")
end
do
	local match = reset(1)
	local service = makeService(); service.init(match); finished = true; advance(1)
	request(members[1], "Lobby")
	check(#teleports == 1 and teleports[1].Place == 1, "solo lobby request proceeds immediately")
	check(storage.Party.Transfer.Action == "Lobby" and holders[1] == "P", "lobby return preserves membership")
	storage.Party.State = "Waiting"; storage.Party.Phase = nil
	local before = storage.Party.Version
	advance(9)
	check(storage.Party.Version == before, "old Game server cannot heartbeat a returned lobby party")
end
do
	local match = reset(2)
	local service = makeService(); service.init(match); finished = true; advance(1)
	request(members[1], "Retry")
	local vote = storage.Party.Vote.Id
	reservationHook = function() request(members[2], "Leave") end
	request(members[2], "Answer", {Id=vote, Accept=true})
	check(#teleports == 0 and storage.Party.Phase == "Result", "roster change during reservation cannot commit stale roster")
end
do
	local match = reset(1)
	local service = makeService(); service.init(match)
	storage.Party.MaxWaitingExpiresAt = clock + 2
	advance(9)
	check(storage.Party.State == "Closed" and holders[1] == nil, "absolute expiry releases membership during battle")
	check(not finished and #teleports == 0, "party expiry does not terminate battle")
end
do
	local match = reset(1)
	local service = makeService(); service.init(match); finished = true; advance(1)
	mock.OperationConfigService.combatBlockForUserIds = function() return "Maintenance" end
	request(members[1], "Retry")
	check(#teleports == 0 and storage.Party.Phase == "Result", "maintenance blocks a new raid fight")
	request(members[1], "Lobby")
	check(#teleports == 1 and teleports[1].Place == 1, "lobby return stays available during maintenance")
end
do
	local match = reset(3)
	local service = makeService(); service.init(match); finished = true; advance(1)
	mock.PlayerDataService.saveNowAwait = function() return false end
	mock.RaidSettlementService.awaitPending = function() return false end
	request(members[1], "Lobby")
	local vote = storage.Party.Vote.Id
	request(members[2], "Answer", {Id=vote, Accept=true})
	request(members[3], "Answer", {Id=vote, Accept=false})
	check(#teleports == 1 and teleports[1].Place == 1 and #teleports[1].Players == 2, "late save still sends agreed members to the lobby together")
	check(teleports[1].Options.ReservedServerId ~= nil, "agreed members share one lobby")
	check(holders[3] == nil and lobbyExits[1] == 3, "decline still leaves for a personal lobby")
end
print(`raid-continuation-service: {checkCount} passed`)
