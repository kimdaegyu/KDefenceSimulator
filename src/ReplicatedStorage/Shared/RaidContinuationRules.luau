--!strict
-- Pure, server-authoritative result voting. Never carries consent into another request.
local IngameConstants = require(script.Parent:WaitForChild("IngameConstants"))

local RaidContinuationRules = {}
-- 재도전·로비로 동의 대기. IngameConstants.Raid.ContinuationVoteSeconds.
RaidContinuationRules.VoteSeconds = IngameConstants.Raid.ContinuationVoteSeconds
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

local OPEN_MEMBER = { Waiting = true, Requested = true, Failed = true }

function RaidContinuationRules.memberState(transfer: any, userId: number): string?
	if typeof(transfer) ~= "table" or typeof(transfer.Members) ~= "table" then
		return nil
	end
	local state = transfer.Members[tostring(userId)]
	if typeof(state) ~= "string" then
		return nil
	end
	return state
end

function RaidContinuationRules.anyArrived(transfer: any): boolean
	if typeof(transfer) ~= "table" or typeof(transfer.Members) ~= "table" then
		return false
	end
	for _, state in transfer.Members do
		if state == "Arrived" then
			return true
		end
	end
	return false
end

-- 출발 서버는 자기 경기의 파티, 또는 아직 도착이 끝나지 않은 자기 이동만 고칩니다.
-- 목적지가 경기를 이어받은 뒤에는 이전 서버의 쓰기를 거절합니다.
function RaidContinuationRules.allowsSourceWrite(party: any, sourceMatchId: string, sourceJobId: string): boolean
	if typeof(party) ~= "table" or party.State ~= "Departed" then
		return false
	end
	if party.MatchId == sourceMatchId then
		local transfer = party.Transfer
		if typeof(transfer) == "table" and transfer.Status == "Completed" and transfer.SourceMatchId == sourceMatchId
			and transfer.NextMatchId ~= sourceMatchId then
			return false
		end
		return true
	end
	local transfer = party.Transfer
	return typeof(transfer) == "table" and transfer.SourceMatchId == sourceMatchId and transfer.Status == "Open"
		and transfer.SourceJobId == sourceJobId
end

function RaidContinuationRules.openTransfer(input: {
	Id: string,
	Action: string,
	SourceMatchId: string,
	NextMatchId: string,
	PlaceId: number,
	ReservedServerId: string,
	Deadline: number,
	StartedAt: number,
	UserIds: { number },
	SourceJobId: string,
	Kind: string,
	Roster: { any }?,
}): any
	local members = {}
	for _, userId in input.UserIds do
		members[tostring(userId)] = "Waiting"
	end
	return {
		Id = input.Id,
		Version = 1,
		Action = input.Action,
		Status = "Open",
		SourceMatchId = input.SourceMatchId,
		NextMatchId = input.NextMatchId,
		PlaceId = input.PlaceId,
		ReservedServerId = input.ReservedServerId,
		PrivateServerId = input.ReservedServerId,
		Kind = input.Kind,
		Replacements = 0,
		StartedAt = input.StartedAt,
		Deadline = input.Deadline,
		SourceJobId = input.SourceJobId,
		Members = members,
		Roster = input.Roster or {},
	}
end

function RaidContinuationRules.include(transfer: any, userId: number): boolean
	local state = RaidContinuationRules.memberState(transfer, userId)
	if state == "Left" or state == "Arrived" then
		return false
	end
	if state == nil then
		transfer.Members[tostring(userId)] = "Waiting"
		transfer.Version += 1
	end
	return true
end

function RaidContinuationRules.markRequested(transfer: any, userIds: { number }): boolean
	local changed = false
	for _, userId in userIds do
		local key = tostring(userId)
		if OPEN_MEMBER[transfer.Members[key]] == true then
			transfer.Members[key] = "Requested"
			changed = true
		end
	end
	if changed then
		transfer.Version += 1
	end
	return changed
end

function RaidContinuationRules.markLeft(transfer: any, userId: number): boolean
	local key = tostring(userId)
	local state = transfer.Members[key]
	if state == nil or state == "Left" or state == "Arrived" then
		return false
	end
	transfer.Members[key] = "Left"
	transfer.Version += 1
	return true
end

function RaidContinuationRules.markFailed(transfer: any, userIds: { number }): boolean
	local changed = false
	for _, userId in userIds do
		local key = tostring(userId)
		if transfer.Members[key] == "Waiting" or transfer.Members[key] == "Requested" then
			transfer.Members[key] = "Failed"
			changed = true
		end
	end
	if changed then
		transfer.Version += 1
	end
	return changed
end

function RaidContinuationRules.canReplaceDestination(transfer: any): boolean
	return typeof(transfer) == "table" and transfer.Status == "Open" and (transfer.Replacements or 0) < 1
		and not RaidContinuationRules.anyArrived(transfer)
end

function RaidContinuationRules.replaceDestination(transfer: any, reservedServerId: string): boolean
	if not RaidContinuationRules.canReplaceDestination(transfer) or reservedServerId == "" then
		return false
	end
	transfer.ReservedServerId = reservedServerId
	transfer.PrivateServerId = reservedServerId
	transfer.Replacements = (transfer.Replacements or 0) + 1
	transfer.Version += 1
	return true
end

-- 도착자가 없고 떠날 사람도 없으면 결과 화면으로 되돌립니다. 한 명이라도 도착했으면 경기를 되돌리지 않습니다.
function RaidContinuationRules.finishOpenTransfer(party: any, _now: number, status: string): string
	local transfer = party.Transfer
	if typeof(transfer) ~= "table" or transfer.Status ~= "Open" then
		return "None"
	end
	local pending = {}
	for key, state in transfer.Members do
		if state ~= "Arrived" and state ~= "Left" then
			table.insert(pending, tonumber(key) or 0)
		end
	end
	if RaidContinuationRules.anyArrived(transfer) then
		RaidContinuationRules.markFailed(transfer, pending)
		transfer.Status = status
		transfer.Version += 1
		return "Strand"
	end
	party.Phase = "Result"
	party.Vote = nil
	party.Transfer = nil
	return "Revert"
end

function RaidContinuationRules.completeIfSettled(party: any): boolean
	local transfer = party.Transfer
	if typeof(transfer) ~= "table" or transfer.Status == "Completed" or transfer.Status == "Cancelled" then
		return false
	end
	local arrived = false
	for _, state in transfer.Members do
		if state == "Arrived" then
			arrived = true
		elseif state ~= "Left" then
			return false
		end
	end
	if not arrived then
		return false
	end
	transfer.Status = "Completed"
	transfer.Version += 1
	if transfer.Action == "Retry" and typeof(transfer.NextMatchId) == "string" and transfer.NextMatchId ~= "" then
		party.MatchId = transfer.NextMatchId
		if typeof(transfer.Roster) == "table" then
			party.Roster = transfer.Roster
		end
	end
	return true
end

-- Skip: 이 이동과 무관합니다. Same: 이미 도착했습니다. Arrived: 지금 기록합니다. Reject: 합류하면 안 됩니다.
-- 제한 시간이 지나면 새 시도는 멈춥니다. 도착자가 있으면 파티를 되돌리거나 해산하지 않습니다.
-- 이미 텔레포트가 수락된 멤버는 실패로 바꾸지 않아, 도착 서버가 같은 요청을 확인할 수 있습니다.
function RaidContinuationRules.expireTransfer(party: any, now: number): string
	local transfer = party.Transfer
	if typeof(transfer) ~= "table" or transfer.Status ~= "Open" or now < transfer.Deadline then
		return "None"
	end
	local arrived = false
	local requested = false
	local pending = {}
	for key, state in transfer.Members do
		if state == "Arrived" then
			arrived = true
		elseif state == "Requested" then
			requested = true
		elseif state ~= "Left" then
			table.insert(pending, tonumber(key) or 0)
		end
	end
	if arrived or requested then
		RaidContinuationRules.markFailed(transfer, pending)
		transfer.Status = "Expired"
		transfer.Version += 1
		return if arrived then "Strand" else "InFlight"
	end
	party.Phase = "Result"
	party.Vote = nil
	party.Transfer = nil
	return "Revert"
end

function RaidContinuationRules.noteArrival(
	party: any,
	userId: number,
	privateServerId: string,
	transferId: string,
	_now: number,
	expectedMatchId: string?
): string
	if typeof(party) ~= "table" or party.State == "Closed" then
		return "Reject"
	end
	local transfer = party.Transfer
	if typeof(transfer) ~= "table" or transfer.Id ~= transferId then
		return "Skip"
	end
	-- 멤버 상태가 없는 이전 이동 기록은 도착 거부로 지우지 않습니다.
	if typeof(transfer.Members) ~= "table" then
		return "Skip"
	end
	if transfer.Status == "Cancelled" then
		return "Reject"
	end
	if expectedMatchId ~= nil and expectedMatchId ~= "" and transfer.NextMatchId ~= expectedMatchId then
		return "Reject"
	end
	local state = RaidContinuationRules.memberState(transfer, userId)
	if state == nil or state == "Left" then
		return "Reject"
	end
	if state == "Arrived" then
		return "Same"
	end
	-- 기한이 지나 재시도를 멈춰도, 이미 떠난 멤버의 도착 확인은 같은 목적지에서 받는다.
	if transfer.Status ~= "Open" and transfer.Status ~= "Expired" and transfer.Status ~= "Blocked" then
		return "Reject"
	end
	if transfer.PublicLobby == true then
		local adopted = if typeof(transfer.AdoptedServerId) == "string" then transfer.AdoptedServerId else ""
		if adopted ~= "" and privateServerId ~= adopted then
			return "Reject"
		end
		if adopted == "" then
			transfer.AdoptedServerId = privateServerId
		end
		transfer.Members[tostring(userId)] = "Arrived"
		transfer.Version += 1
		RaidContinuationRules.completeIfSettled(party)
		return "Arrived"
	end
	local reserved = if typeof(transfer.ReservedServerId) == "string" then transfer.ReservedServerId else ""
	local privateId = if typeof(transfer.PrivateServerId) == "string" then transfer.PrivateServerId else ""
	if privateServerId == "" or (privateServerId ~= reserved and privateServerId ~= privateId) then
		return "Reject"
	end
	transfer.Members[tostring(userId)] = "Arrived"
	transfer.Version += 1
	RaidContinuationRules.completeIfSettled(party)
	return "Arrived"
end

-- 같은 목적지를 유지할지, 도착자가 없을 때 한 번만 바꿀지, 멈출지를 고릅니다.
function RaidContinuationRules.failureAction(transfer: any, kind: string, attempts: number, maxAttempts: number, now: number): string
	if typeof(transfer) ~= "table" or transfer.Status ~= "Open" or now >= transfer.Deadline then
		return "Stop"
	end
	if kind == "Unauthorized" then
		return "Stop"
	end
	if kind == "DestinationGone" or kind == "Full" then
		if RaidContinuationRules.canReplaceDestination(transfer) then
			return "Replace"
		end
		if attempts >= maxAttempts then
			return "Stop"
		end
		if RaidContinuationRules.anyArrived(transfer) then
			return "Retry"
		end
		return "Stop"
	end
	if attempts >= maxAttempts then
		return "Stop"
	end
	return "Retry"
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
