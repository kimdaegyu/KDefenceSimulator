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
	check(#teleports == 0, "pending save does not send the party")
	mock.PlayerDataService.saveNowAwait = function() return true end
	advance(4)
	check(#teleports >= 1 and teleports[1].Place == 1, "saved members leave together after the save is confirmed")
	check(teleports[1].Options.ReservedServerId ~= nil, "agreed members share one lobby")
	check(holders[3] == nil and lobbyExits[1] == 3, "decline still leaves for a personal lobby")
end
do
	local notices = 0
	local match = reset(4)
	storage.M.State = "Departing"
	storage.M.StartedAt = nil
	local service = makeService(); service.init(match)
	remote.FireClient = function(_, _player, payload)
		if typeof(payload) == "table" and payload.Error ~= nil then notices += 1 end
	end
	check(service.abortUnstarted("Update") == true, "drain before combat aborts the unstarted raid once")
	advance(1)
	check(storage.M.State == "Ended" and storage.M.Result == "Update" and storage.M.StartedAt == nil, "unstarted failure does not record a combat start")
	check(storage.Party.Phase == "Moving" and storage.Party.Transfer.Action == "Lobby", "the party keeps one lobby transfer")
	check(#teleports == 1 and #teleports[1].Players == 4, "all four arrived players travel together")
	check(holders[1] == "P" and holders[4] == "P", "abort keeps every membership")
	local destination = teleports[1].Options.ReservedServerId
	check(service.abortUnstarted("Update") == true and #teleports == 1 and notices == 4, "a duplicate abort does not travel or notify again")
	check(destination == storage.Party.Transfer.ReservedServerId, "the committed lobby is the one they share")
end
do
	local match = reset(4)
	storage.M.State = "Departing"
	local service = makeService(); service.init(match)
	members[3].Parent = nil
	members[4].Parent = nil
	check(service.abortUnstarted("Update") == true, "partial arrival still commits one failure")
	advance(1)
	check(#teleports == 1 and #teleports[1].Players == 2, "only players already on the server travel first")
	members[3].Parent = true
	members[4].Parent = true
	check(mock.FailureHandler(members[3]) == true and mock.FailureHandler(members[4]) == true, "late arrivals join the same return")
	advance(1)
	check(teleports[#teleports].Options:GetTeleportData().RaidTransferId == storage.Party.Transfer.Id, "late arrivals reuse the committed transfer")
	check(holders[3] == "P" and holders[4] == "P", "late arrivals stay in the party")
end
do
	local match = reset(4)
	storage.M.State = "Departing"
	local service = makeService(); service.init(match)
	members[4].Parent = nil
	playerService.PlayerRemoving:Fire(members[4])
	check(service.abortUnstarted("Update") == true, "a disconnect during departure still aborts once")
	advance(1)
	check(#teleports == 1 and #teleports[1].Players == 3, "the disconnected player is not required for the others")
	check(holders[4] == "P", "a disconnect does not delete the membership immediately")
end
do
	local match = reset(4)
	storage.M.State = "Departing"
	local service = makeService(); service.init(match)
	members[1].Parent = nil
	playerService.PlayerRemoving:Fire(members[1])
	check(service.abortUnstarted("Restart") == true, "leader disconnect does not split the abort")
	advance(1)
	check(storage.M.Result == "Restart" and holders[1] == "P", "the leader remains recoverable")
	check(#teleports == 1 and #teleports[1].Players == 3, "the remaining players share the lobby")
end
do
	local match = reset(4)
	local service = makeService(); service.init(match)
	combatStarted = true
	storage.M.State = "Active"
	storage.M.StartedAt = clock
	check(service.abortUnstarted("Update") == false, "a started raid is not aborted")
	check(storage.Party.Phase == "InRaid" and storage.M.State == "Active" and #teleports == 0, "drain during combat keeps the match")
end
do
	local match = reset(2)
	storage.M.State = "Departing"
	local service = makeService(); service.init(match)
	mock.PlayerDataService.saveNowAwait = function() return false end
	check(service.abortUnstarted("Update") == true, "pending save still commits the party failure")
	advance(1)
	check(#teleports == 0 and storage.Party.Phase == "Moving", "pending save does not teleport the party")
	mock.PlayerDataService.saveNowAwait = function() return true end
	advance(4)
	check(#teleports >= 1 and holders[1] == "P" and holders[2] == "P", "the same party leaves after the save succeeds")
end
do
	local match = reset(2)
	storage.M.State = "Departing"
	local service = makeService(); service.init(match)
	local failed = false
	mock.PlaceTeleportUtil.teleportAsync = function(place, players, options)
		if not failed then
			failed = true
			return false, "busy"
		end
		table.insert(teleports, {Place = place, Players = players, Options = options})
		return true
	end
	check(service.abortUnstarted("Update") == true, "a failed group teleport still keeps one transfer")
	advance(4)
	check(storage.Party.Transfer ~= nil and holders[1] == "P" and holders[2] == "P", "players who miss the teleport remain in the party")
	check(#teleports >= 1, "the retry uses the committed lobby")
end
do
	local match = reset(2)
	local service = makeService(); service.init(match); finished = true; advance(1)
	local calls = 0
	mock.PlaceTeleportUtil.teleportAsync = function(place, players, options)
		calls += 1
		table.insert(teleports, {Place = place, Players = players, Options = options})
		if calls == 1 then
			return false, "GameNotFound: the requested experience instance is no longer available"
		end
		return true
	end
	request(members[1], "Lobby")
	request(members[2], "Answer", {Id = storage.Party.Vote.Id, Accept = true})
	advance(4)
	check(calls == 2 and teleports[2].Place == 1, "a closed lobby falls back to any open lobby")
	check(teleports[2].Options.ReservedServerId == nil, "the open lobby is not pinned to the closed server")
	check(#teleports[2].Players == 2, "both agreed players use the same fallback")
end
do
	local match = reset(2)
	local service = makeService(); service.init(match); finished = true; advance(1)
	local calls = 0
	mock.PlaceTeleportUtil.teleportAsync = function(place, players, options)
		calls += 1
		table.insert(teleports, {Place = place, Players = players, Options = options})
		if calls < 3 then
			return false, "GameNotFound: the requested experience instance is no longer available"
		end
		return true
	end
	request(members[1], "Lobby")
	request(members[2], "Answer", {Id = storage.Party.Vote.Id, Accept = true})
	advance(4)
	check(calls == 3 and teleports[3].Place == 1, "no open lobby creates a new lobby server")
	check(typeof(teleports[3].Options.ReservedServerId) == "string" and teleports[3].Options.ReservedServerId ~= teleports[1].Options.ReservedServerId, "the new lobby is a different server")
	check(#teleports[3].Players == 2, "both agreed players enter the new lobby together")
end
print(`raid-continuation-service: {checkCount} passed`)
