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
	advance(20)
	check(holders[4] == nil and #lobbyExits == 2, "timeout leaves without consent")
	check(#teleports == 1 and #teleports[1].Players == 2, "accepted players share one teleport")
	local sent = {}
	for _, player in teleports[1].Players do sent[player.UserId] = true end
	check(sent[1] and sent[3] and not sent[2] and not sent[4], "only the agreed members are in the request")
	check(teleports[1].Options.ReservedServerId == storage.Party.Transfer.ReservedServerId, "the stored reservation is the destination")
	check(teleports[1].Options.ReservedServerAccessCode == nil, "new transfer does not keep a legacy access code")
	local nextId = teleports[1].Options:GetTeleportData().RaidMatchId
	check(nextId ~= "M" and storage.Party.MatchId == "M", "the source match stays until arrival is confirmed")
	check(storage.Party.Transfer.NextMatchId == nextId and storage[nextId] ~= nil, "retry records the next match before anyone arrives")
	check(storage.Party.Transfer.Members["1"] == "Requested", "a successful call is not arrival")
	check(holders[1] == "P" and holders[3] == "P", "accepted players retain party")
	transport.TeleportInitFailed:Fire(members[1], nil, "Could not finish loading the experience", nil, teleports[1].Options)
	advance(3)
	check(#teleports == 2 and #teleports[2].Players == 1 and teleports[2].Players[1] == members[1], "only the failed member is retried")
	check(teleports[2].Options:GetTeleportData().RaidMatchId == nextId, "retry keeps the same match")
	check(teleports[2].Options.ReservedServerId == teleports[1].Options.ReservedServerId, "retry keeps the same destination")
	local beforeRetry = #teleports
	transport.TeleportInitFailed:Fire(members[1], nil, "Could not finish loading the experience", nil, teleports[1].Options)
	advance(3)
	check(#teleports == beforeRetry, "a stale failure from the previous attempt does not travel again")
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
	check(calls == 2 and teleports[2].Place == 1, "a closed reserved lobby is replaced once")
	check(teleports[2].Options.ReservedServerId ~= nil and teleports[2].Options.ReservedServerId ~= teleports[1].Options.ReservedServerId, "the replacement is one shared reserved lobby")
	check(storage.Party.Transfer.ReservedServerId == teleports[2].Options.ReservedServerId, "the replacement is stored for every member")
	check(#teleports[2].Players == 2, "both agreed players use the same fallback")
	local repeated = #teleports
	transport.TeleportInitFailed:Fire(members[1], nil, "GameNotFound: the requested experience instance is no longer available", nil, teleports[2].Options)
	advance(3)
	check(#teleports == repeated + 1 and holders[1] == "P" and holders[2] == "P", "a second closure sends the party to one public lobby")
	check(teleports[#teleports].Options.ReservedServerId == nil, "the public fallback does not keep the closed reservation")
	check(#teleports[#teleports].Players == 2, "both agreed players use the public lobby")
	check(storage.Party.Phase == "Moving" and storage.Party.Transfer.PublicLobby == true, "the failed reservation does not return them to the result screen")
end
do
	local match = reset(1)
	local service = makeService(); service.init(match); finished = true; advance(1)
	local calls = 0
	mock.PlaceTeleportUtil.teleportAsync = function(place, players, options)
		calls += 1
		table.insert(teleports, { Place = place, Players = players, Options = options })
		if calls == 1 then return false, "busy" end
		return true
	end
	request(members[1], "Lobby")
	check(calls == 1 and storage.Party.Transfer ~= nil, "the first failure keeps the transfer")
	request(members[1], "RetryTravel")
	check(calls == 1, "a second click does not start another teleport while a retry is waiting")
	advance(2)
	check(calls == 2 and teleports[2].Options.ReservedServerId == teleports[1].Options.ReservedServerId, "manual retry reuses the committed lobby")
	check(teleports[2].Options:GetTeleportData().RaidMatchId == teleports[1].Options:GetTeleportData().RaidMatchId, "manual retry reuses the match")
end
do
	local match = reset(1)
	local service = makeService(); service.init(match); finished = true; advance(1)
	local exits = #lobbyExits
	mock.PlaceTeleportUtil.teleportAsync = function(place, players, options)
		task.wait(1)
		table.insert(teleports, { Place = place, Players = players, Options = options })
		return true
	end
	request(members[1], "Lobby")
	request(members[1], "Leave")
	check(#lobbyExits == exits and holders[1] == nil, "leaving during the call does not start a personal teleport")
	advance(1)
	check(#teleports == 1 and storage.Party.Transfer.Members["1"] == "Left", "the in-flight request records the leave for the destination")
	check(#lobbyExits == exits, "an accepted in-flight request is not paired with a personal return")
end
do
	local match = reset(2)
	local service = makeService(); service.init(match); finished = true; advance(1)
	local saves = 0
	mock.PlayerDataService.saveNowAwait = function()
		saves += 1
		return saves >= 4
	end
	request(members[1], "Lobby")
	request(members[2], "Answer", { Id = storage.Party.Vote.Id, Accept = true })
	advance(6)
	check(#teleports == 1 and #teleports[1].Players == 2, "several save waits still use one group teleport")
	check(saves >= 4, "the move waited until the save was confirmed")
end
do
	local match = reset(1)
	local service = makeService(); service.init(match); finished = true; advance(1)
	local exits = #lobbyExits
	request(members[1], "Lobby")
	advance(61)
	check(holders[1] == "P" and #lobbyExits == exits, "the transfer deadline does not dissolve the party")
	check(storage.Party.State == "Departed", "an accepted transfer stays recoverable until arrival")
end
do
	local match = reset(3)
	local service = makeService(); service.init(match); finished = true; advance(1)
	mock.PlayerDataService.saveNowAwaitStatus = function(_player, timeout)
		if typeof(timeout) ~= "number" or timeout <= 0 then
			return "Pending"
		end
		return "Saved"
	end
	request(members[1], "Retry")
	local vote = storage.Party.Vote.Id
	request(members[2], "Answer", { Id = vote, Accept = true })
	request(members[3], "Answer", { Id = vote, Accept = true })
	check(#teleports == 1 and #teleports[1].Players == 3 and teleports[1].Place == 2, "a unanimous retry teleports after a real save")
	check(storage.Party.MatchId == "M" and storage.Party.Transfer.Action == "Retry", "the source match stays until the rematch arrives")
	local sent = {}
	for _, player in teleports[1].Players do sent[player.UserId] = true end
	check(sent[1] and sent[2] and sent[3], "every consenting member is in the rematch teleport")
	check(teleports[1].Options.ReservedServerId == storage.Party.Transfer.ReservedServerId, "the rematch uses the stored reserved server")
	check(teleports[1].Options:GetTeleportData().RaidMatchId == storage.Party.Transfer.NextMatchId, "the rematch teleport carries the next match")
end
do
	local match = reset(3)
	local service = makeService(); service.init(match); finished = true; advance(1)
	mock.PlayerDataService.saveNowAwaitStatus = function(_player, timeout)
		if typeof(timeout) ~= "number" or timeout <= 0 then
			return "Pending"
		end
		return "Saved"
	end
	request(members[1], "Lobby")
	local vote = storage.Party.Vote.Id
	request(members[2], "Answer", { Id = vote, Accept = true })
	request(members[3], "Answer", { Id = vote, Accept = true })
	check(#teleports == 1 and teleports[1].Place == 1 and #teleports[1].Players == 3, "a unanimous lobby return teleports after a real save")
	check(storage.Party.Transfer.Action == "Lobby" and holders[1] == "P" and holders[3] == "P", "agreed members stay in the party for the lobby")
end
do
	local match = reset(3)
	local service = makeService(); service.init(match); finished = true; advance(1)
	request(members[1], "Retry")
	local vote = storage.Party.Vote.Id
	request(members[2], "Answer", { Id = vote, Accept = false })
	request(members[3], "Answer", { Id = vote, Accept = false })
	check(#teleports == 0, "a fully rejected retry does not start a rematch")
	check(holders[1] == nil and holders[2] == nil and holders[3] == nil, "a rejected retry releases the whole party")
	local returned = {}
	for _, userId in lobbyExits do returned[userId] = true end
	check(returned[1] and returned[2] and returned[3], "the leader returns to the lobby with the members who declined")
	check(storage.Party.State == "Closed", "the party closes when nobody remains")
end
do
	local match = reset(3)
	local service = makeService(); service.init(match); finished = true; advance(1)
	mock.PlayerDataService.saveNowAwaitStatus = function()
		task.wait(61)
		return "Saved"
	end
	request(members[1], "Lobby")
	local vote = storage.Party.Vote.Id
	request(members[2], "Answer", { Id = vote, Accept = true })
	request(members[3], "Answer", { Id = vote, Accept = true })
	advance(70)
	check(#teleports == 1 and teleports[1].Place == 1 and #teleports[1].Players == 3, "a slow save still starts the agreed lobby return")
	check(storage.Party.Transfer ~= nil and storage.Party.Transfer.Action == "Lobby", "the lobby transfer stays open after the save")
	check(storage.Party.Transfer.Deadline > clock, "arrival time is counted from the teleport, not the vote")
end
do
	local match = reset(2)
	local service = makeService(); service.init(match); finished = true; advance(1)
	members[1].GetJoinData = function()
		return { TeleportData = { ReturnPlaceId = 9 } }
	end
	request(members[1], "Lobby")
	request(members[2], "Answer", { Id = storage.Party.Vote.Id, Accept = true })
	advance(2)
	check(#teleports == 1 and teleports[1].Place == mock.Constants.PlaceId.Lobby, "obsolete incoming lobby address is ignored")
	check(storage.Party.Transfer.PlaceId == mock.Constants.PlaceId.Lobby, "every retry keeps the configured lobby")
end
do
	local match = reset(1)
	local service = makeService(); service.init(match); finished = true; advance(1)
	local exits = #lobbyExits
	local outcome = mock.Exit(members[1])
	check(outcome == "go" and holders[1] == nil and #lobbyExits == exits, "result leave frees the seat and leaves the lobby teleport to the lobby service")
	advance(1)
	check(mock.Exit(members[1]) == "go", "failed personal return can retry after party membership is gone")
	check(#lobbyExits == exits, "exit handler does not launch a second teleport itself")
	advance(1)
	request(members[1], "RetryTravel")
	advance(2)
	check(#lobbyExits == exits + 1 and holders[1] == nil, "personal retry returns to lobby without restoring party membership")
end
for count = 1, 4 do
	local match = reset(count)
	local source = makeService(); source.init(match); finished = true; advance(1)
	request(members[1], "Retry")
	for id = 2, count do request(members[id], "Answer", {Id = storage.Party.Vote.Id, Accept = true}) end
	advance(2)
	local transfer = storage.Party.Transfer
	local nextId = transfer.NextMatchId
	check(RaidContinuationRules.noteArrival(storage.Party, 1, transfer.ReservedServerId, transfer.Id, clock, nextId) == "Arrived", "first retry arrival recorded")
	storage.Party.Phase = "InRaid"
	-- The empty old server can shut down between the first and last arrival.
	callbacks[1]()
	check(storage.Party.State == "Departed" and #storage.Party.Members == count, "old server shutdown preserves retry party")
	for id = 2, count do
		check(RaidContinuationRules.noteArrival(storage.Party, id, transfer.ReservedServerId, transfer.Id, clock, nextId) == "Arrived", "remaining retry arrival accepted")
	end
	check(storage.Party.MatchId == nextId, "destination owns completed retry")
	local destination = makeService(); destination.init(storage[nextId]); finished = true; advance(1)
	check(mock.Exit(members[1]) == "go" and holders[1] == nil, "second defeat allows individual lobby exit")
end
for _, state in {"Closed", "Missing", "Removed"} do
	local match = reset(2)
	local service = makeService(); service.init(match); finished = true; advance(1)
	if state == "Closed" then storage.Party.State = "Closed"
	elseif state == "Missing" then storage.Party = nil
	else RaidContinuationRules.remove(storage.Party, 1, clock) end
	check(mock.Exit(members[1]) == "go", "personal exit works with unavailable membership: " .. state)
	check(holders[1] == nil, "obsolete membership index is released: " .. state)
end
print(`raid-continuation-service: {checkCount} passed`)
