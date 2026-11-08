--!strict
-- Pure, server-authoritative result voting. Never carries consent into another request.
local RaidContinuationRules = {}
RaidContinuationRules.VoteSeconds = 10
RaidContinuationRules.TransferSeconds = 60
RaidContinuationRules.ResultIdleSeconds = 300
RaidContinuationRules.AbsoluteSeconds = 7200

function RaidContinuationRules.begin(party: any, userId: number, action: string, id: string, now: number): boolean
	if party.State ~= "Departed" or party.Phase ~= "Result" or party.LeaderUserId ~= userId
		or (action ~= "Retry" and action ~= "Lobby") or party.Vote ~= nil then
		return false
	end
	local answers = {}
	for _, member in party.Members do
		answers[tostring(member.UserId)] = if member.UserId == userId then "Yes" else "Pending"
	end
	party.Vote = { Id = id, Action = action, Leader = userId, Deadline = now + RaidContinuationRules.VoteSeconds, Answers = answers }
	party.Phase = "Voting"
	party.LastActivityAt = now
	return true
end

function RaidContinuationRules.answer(party: any, userId: number, id: string, accept: boolean, now: number): boolean
	local vote = party.Vote
	local key = tostring(userId)
	if party.Phase ~= "Voting" or vote == nil or vote.Id ~= id or now >= vote.Deadline
		or vote.Answers[key] ~= "Pending" then
		return false
	end
	vote.Answers[key] = if accept then "Yes" else "No"
	return true
end

function RaidContinuationRules.finish(party: any, now: number): ({ number }?, { number }?)
	local vote = party.Vote
	if party.Phase ~= "Voting" or vote == nil then return nil, nil end
	if vote.Leader ~= party.LeaderUserId then
		party.Vote = nil
		party.Phase = "Result"
		return nil, nil
	end
	local accepted, rejected = {}, {}
	for _, member in party.Members do
		local answer = vote.Answers[tostring(member.UserId)]
		if answer == "Pending" and now < vote.Deadline then return nil, nil end
		if answer == "Yes" then table.insert(accepted, member.UserId)
		else table.insert(rejected, member.UserId) end
	end
	return accepted, rejected
end

function RaidContinuationRules.remove(party: any, userId: number, now: number): boolean
	local found = false
	for i = #party.Members, 1, -1 do
		if party.Members[i].UserId == userId then table.remove(party.Members, i); found = true end
	end
	if not found then return false end
	-- Reservation yields. A roster change before commit invalidates its prepared destination.
	if party.Phase == "Preparing" then party.Phase = "Result"; party.Vote = nil end
	if #party.Members == 0 then
		party.State = "Closed"
		party.ClosedAt = now
		party.CloseReason = "Empty"
		party.Vote = nil
	elseif party.LeaderUserId == userId then
		table.sort(party.Members, function(a: any, b: any): boolean return a.JoinSeq < b.JoinSeq end)
		local nextLeader = party.Members[1]
		for _, member in party.Members do if member.Connected then nextLeader = member; break end end
		party.LeaderUserId = nextLeader.UserId
		if party.Phase == "Voting" or party.Phase == "Preparing" then party.Phase = "Result"; party.Vote = nil end
	end
	return true
end

return RaidContinuationRules
