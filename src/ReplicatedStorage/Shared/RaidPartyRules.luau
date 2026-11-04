--!strict
--[[
	RaidPartyRules
	역할: 레이드 파티 상태를 바꾸는 순수 규칙입니다. Roblox API 를 쓰지 않으므로 단위 테스트로 검증합니다.
	      서버는 공유 저장소(MemoryStore) UpdateAsync 안에서 이 함수들로만 파티를 바꿉니다.
	      인원·권한·준비·출발 명단은 클라이언트가 정하지 않습니다.

	규칙 요약
	- 한 파티 1~4명. 점유 인원은 연결이 끊겨 좌석을 보류 중인 멤버까지 셉니다.
	- 방장은 준비 없이 출발 대상이며, 출발 명단은 방장 + 연결 중이고 준비 완료인 멤버입니다.
	- 목적지 변경은 모든 멤버의 타워 단계가 조건 이상일 때만 성공하고, 성공하면 모두 다시 준비합니다.
	- 연결이 끊기면 준비가 풀리고 ReserveSeconds 동안 좌석을 보류합니다. 방장이면 즉시 위임합니다.
	- 하트비트가 StaleSeconds 넘게 없으면(로비 서버 다운) 끊긴 것으로 처리합니다.
]]

export type Member = {
	UserId: number,
	Name: string,
	DisplayName: string,
	JoinSeq: number,
	JoinedAt: number,
	Ready: boolean,
	Connected: boolean,
	SeenAt: number,
	DisconnectedAt: number,
	TowerTier: number,
	DeckReady: boolean,
}

export type RosterEntry = {
	UserId: number,
	Slot: number,
	Name: string,
}

export type Party = {
	Id: string,
	Version: number,
	State: string,
	LeaderUserId: number,
	AreaId: number,
	Stage: number,
	Visibility: string,
	Members: { Member },
	NextSeq: number,
	CreatedAt: number,
	UpdatedAt: number,
	MatchId: string,
	Roster: { RosterEntry },
	DepartedAt: number,
	CloseReason: string,
}

export type MemberInput = {
	UserId: number,
	Name: string,
	DisplayName: string,
	TowerTier: number,
	DeckReady: boolean,
}

export type Summary = {
	Id: string,
	AreaId: number,
	Stage: number,
	LeaderUserId: number,
	LeaderName: string,
	Occupied: number,
	ReadyCount: number,
	Visibility: string,
	State: string,
	CreatedAt: number,
	UpdatedAt: number,
}

export type ListFilter = {
	AreaId: number?,
	Stage: number?,
	MyTier: number?,
	EligibleOnly: boolean?,
}

export type Invite = {
	Id: string,
	PartyId: string,
	FromUserId: number,
	FromName: string,
	ToUserId: number,
	AreaId: number,
	Stage: number,
	CreatedAt: number,
	ExpiresAt: number,
	Kind: string,
	-- 프로필에서 친구 확인 없이 보낸 초대. 공개 모집이 아니면 수락 때 다시 친구를 확인합니다.
	NonFriend: boolean?,
}

-- 로비 프로필 초대 버튼이 쓸 사실입니다. 클라이언트 플래그는 넣지 않습니다.
export type ProfileInviteFacts = {
	IsSelf: boolean,
	OnThisServer: boolean,
	Departing: boolean,
	-- Lobby, Offline, Unknown, InParty
	Presence: string,
	-- None, Mine, Other
	Relation: string,
	FriendKnown: boolean,
	IsFriend: boolean,
	HasParty: boolean,
	CanSend: boolean,
	SendReason: string?,
	Visibility: string?,
	Pending: boolean,
}

local RaidPartyRules = {}

RaidPartyRules.Config = {
	MaxMembers = 4,
	-- 대기 중 연결이 끊긴 멤버의 좌석 보류 시간(초).
	ReserveSeconds = 30,
	-- 이 시간 동안 하트비트가 없으면 로비 서버가 사라진 것으로 보고 끊김 처리합니다.
	StaleSeconds = 25,
	HeartbeatSeconds = 8,
	-- 공개 목록에서 이보다 오래 갱신되지 않은 방은 숨깁니다.
	ListStaleSeconds = 45,
	InviteSeconds = 120,
	LaunchInviteSeconds = 600,
	InviteResendSeconds = 15,
}

RaidPartyRules.State = {
	Waiting = "Waiting",
	Departed = "Departed",
	Closed = "Closed",
}

RaidPartyRules.Visibility = {
	Public = "Public",
	InviteOnly = "InviteOnly",
}

RaidPartyRules.LeaveMode = {
	Delegate = "Delegate",
	Disband = "Disband",
}

RaidPartyRules.Reason = {
	NotFound = "NotFound",
	Closed = "Closed",
	Departed = "Departed",
	Full = "Full",
	Tier = "Tier",
	AlreadyMember = "AlreadyMember",
	NotMember = "NotMember",
	NotLeader = "NotLeader",
	InviteRequired = "InviteRequired",
	InviteExpired = "InviteExpired",
	InviteRevoked = "InviteRevoked",
	Deck = "Deck",
	Disconnected = "Disconnected",
	BadValue = "BadValue",
}

local Reason = RaidPartyRules.Reason
local State = RaidPartyRules.State
local Visibility = RaidPartyRules.Visibility

function RaidPartyRules.isVisibility(value: unknown): boolean
	return value == Visibility.Public or value == Visibility.InviteOnly
end

function RaidPartyRules.findMember(party: Party, userId: number): (Member?, number?)
	for index, member in party.Members do
		if member.UserId == userId then
			return member, index
		end
	end
	return nil, nil
end

function RaidPartyRules.occupied(party: Party): number
	return #party.Members
end

function RaidPartyRules.readyCount(party: Party): number
	local count = 0
	for _, member in party.Members do
		if member.UserId == party.LeaderUserId or (member.Ready and member.Connected) then
			count += 1
		end
	end
	return count
end

local function newMember(input: MemberInput, seq: number, now: number): Member
	return {
		UserId = input.UserId,
		Name = input.Name,
		DisplayName = input.DisplayName,
		JoinSeq = seq,
		JoinedAt = now,
		Ready = false,
		Connected = true,
		SeenAt = now,
		DisconnectedAt = 0,
		TowerTier = input.TowerTier,
		DeckReady = input.DeckReady,
	}
end

function RaidPartyRules.newParty(
	id: string,
	leader: MemberInput,
	areaId: number,
	stage: number,
	visibility: string,
	now: number
): Party
	return {
		Id = id,
		Version = 1,
		State = State.Waiting,
		LeaderUserId = leader.UserId,
		AreaId = areaId,
		Stage = stage,
		Visibility = if RaidPartyRules.isVisibility(visibility) then visibility else Visibility.Public,
		Members = { newMember(leader, 1, now) },
		NextSeq = 2,
		CreatedAt = now,
		UpdatedAt = now,
		MatchId = "",
		Roster = {},
		DepartedAt = 0,
		CloseReason = "",
	}
end

function RaidPartyRules.touch(party: Party, now: number)
	party.Version += 1
	party.UpdatedAt = now
end

local function sortedBySeq(members: { Member }): { Member }
	local copy = table.clone(members)
	table.sort(copy, function(a, b)
		return a.JoinSeq < b.JoinSeq
	end)
	return copy
end

-- 가장 먼저 들어온 연결 중 멤버에게 방장을 넘깁니다. 대상이 없으면 그대로 둡니다.
function RaidPartyRules.delegate(party: Party): boolean
	for _, member in sortedBySeq(party.Members) do
		if member.UserId ~= party.LeaderUserId and member.Connected then
			party.LeaderUserId = member.UserId
			member.Ready = false
			return true
		end
	end
	return false
end

local function closeIfEmpty(party: Party, reason: string)
	if #party.Members == 0 then
		party.State = State.Closed
		party.CloseReason = reason
	end
end

local function removeAt(party: Party, index: number)
	local member = party.Members[index]
	table.remove(party.Members, index)
	if member.UserId == party.LeaderUserId and #party.Members > 0 then
		if not RaidPartyRules.delegate(party) then
			local first = sortedBySeq(party.Members)[1]
			party.LeaderUserId = first.UserId
		end
	end
	closeIfEmpty(party, "Empty")
end

function RaidPartyRules.canJoin(party: Party, userId: number, tier: number, reqTier: number): (boolean, string?)
	if party.State == State.Departed then
		return false, Reason.Departed
	end
	if party.State ~= State.Waiting then
		return false, Reason.Closed
	end
	if RaidPartyRules.findMember(party, userId) ~= nil then
		return false, Reason.AlreadyMember
	end
	if #party.Members >= RaidPartyRules.Config.MaxMembers then
		return false, Reason.Full
	end
	if tier < reqTier then
		return false, Reason.Tier
	end
	return true, nil
end

function RaidPartyRules.addMember(party: Party, input: MemberInput, reqTier: number, now: number): (boolean, string?)
	local ok, reason = RaidPartyRules.canJoin(party, input.UserId, input.TowerTier, reqTier)
	if not ok then
		return false, reason
	end
	table.insert(party.Members, newMember(input, party.NextSeq, now))
	party.NextSeq += 1
	return true, nil
end

-- 명시적 나가기입니다. 방장은 위임 또는 해산을 골라야 합니다. 반환값은 파티에서 빠진 UserId 목록입니다.
function RaidPartyRules.leave(party: Party, userId: number, mode: string?): (boolean, string?, { number })
	if party.State ~= State.Waiting then
		return false, if party.State == State.Departed then Reason.Departed else Reason.Closed, {}
	end
	local member, index = RaidPartyRules.findMember(party, userId)
	if member == nil or index == nil then
		return false, Reason.NotMember, {}
	end
	if userId == party.LeaderUserId and mode == RaidPartyRules.LeaveMode.Disband then
		local removed = {}
		for _, entry in party.Members do
			table.insert(removed, entry.UserId)
		end
		table.clear(party.Members)
		party.State = State.Closed
		party.CloseReason = "Disbanded"
		return true, nil, removed
	end
	if userId == party.LeaderUserId and #party.Members > 1 and mode ~= RaidPartyRules.LeaveMode.Delegate then
		return false, Reason.BadValue, {}
	end
	removeAt(party, index)
	return true, nil, { userId }
end

function RaidPartyRules.setReady(party: Party, userId: number, ready: boolean): (boolean, string?)
	if party.State ~= State.Waiting then
		return false, Reason.Closed
	end
	local member = RaidPartyRules.findMember(party, userId)
	if member == nil then
		return false, Reason.NotMember
	end
	if not member.Connected then
		return false, Reason.Disconnected
	end
	if ready and not member.DeckReady then
		return false, Reason.Deck
	end
	member.Ready = ready
	return true, nil
end

-- 개인 덱이나 타워 단계가 바뀌면 그 사람의 준비만 해제합니다.
function RaidPartyRules.updateMemberProfile(party: Party, userId: number, tier: number, deckReady: boolean, deckChanged: boolean): boolean
	local member = RaidPartyRules.findMember(party, userId)
	if member == nil then
		return false
	end
	local changed = member.TowerTier ~= tier or member.DeckReady ~= deckReady or (deckChanged and member.Ready)
	member.TowerTier = tier
	member.DeckReady = deckReady
	if deckChanged or not deckReady then
		member.Ready = false
	end
	return changed
end

-- 목적지 변경입니다. 조건 미달 멤버가 있으면 그 멤버 UserId 를 돌려주고 원래 목적지를 유지합니다.
function RaidPartyRules.setDestination(
	party: Party,
	requester: number,
	areaId: number,
	stage: number,
	reqTier: number
): (boolean, string?, { number })
	if party.State ~= State.Waiting then
		return false, Reason.Closed, {}
	end
	if requester ~= party.LeaderUserId then
		return false, Reason.NotLeader, {}
	end
	local blockers: { number } = {}
	for _, member in sortedBySeq(party.Members) do
		if member.TowerTier < reqTier then
			table.insert(blockers, member.UserId)
		end
	end
	if #blockers > 0 then
		return false, Reason.Tier, blockers
	end
	if party.AreaId == areaId and party.Stage == stage then
		return true, nil, {}
	end
	party.AreaId = areaId
	party.Stage = stage
	for _, member in party.Members do
		member.Ready = false
	end
	return true, nil, {}
end

function RaidPartyRules.setVisibility(party: Party, requester: number, visibility: string): (boolean, string?)
	if party.State ~= State.Waiting then
		return false, Reason.Closed
	end
	if requester ~= party.LeaderUserId then
		return false, Reason.NotLeader
	end
	if not RaidPartyRules.isVisibility(visibility) then
		return false, Reason.BadValue
	end
	party.Visibility = visibility
	return true, nil
end

function RaidPartyRules.markDisconnected(party: Party, userId: number, now: number): boolean
	if party.State ~= State.Waiting then
		return false
	end
	local member = RaidPartyRules.findMember(party, userId)
	if member == nil or not member.Connected then
		return false
	end
	member.Connected = false
	member.Ready = false
	member.DisconnectedAt = now
	if party.LeaderUserId == userId then
		RaidPartyRules.delegate(party)
	end
	return true
end

-- 보류 시간 안에 다시 들어온 멤버입니다. 위임된 방장 권한은 돌려받지 않고 일반 멤버로 돌아옵니다.
function RaidPartyRules.markConnected(party: Party, userId: number, now: number): boolean
	local member = RaidPartyRules.findMember(party, userId)
	if member == nil then
		return false
	end
	local changed = not member.Connected
	member.Connected = true
	member.DisconnectedAt = 0
	member.SeenAt = now
	if changed then
		member.Ready = false
	end
	return changed
end

function RaidPartyRules.heartbeat(party: Party, userIds: { number }, now: number)
	for _, userId in userIds do
		local member = RaidPartyRules.findMember(party, userId)
		if member ~= nil and member.Connected then
			member.SeenAt = now
		end
	end
end

-- 시간 경과를 반영합니다. 하트비트가 끊긴 멤버는 끊김 처리, 보류 시간이 지난 멤버는 제거합니다.
-- 반환: 바뀌었는지, 제거된 UserId 목록.
function RaidPartyRules.normalize(party: Party, now: number): (boolean, { number })
	local removed: { number } = {}
	if party.State ~= State.Waiting then
		return false, removed
	end
	local config = RaidPartyRules.Config
	local changed = false
	for _, member in party.Members do
		if member.Connected and now - member.SeenAt > config.StaleSeconds then
			member.Connected = false
			member.Ready = false
			member.DisconnectedAt = member.SeenAt + config.StaleSeconds
			changed = true
		end
	end
	for index = #party.Members, 1, -1 do
		local member = party.Members[index]
		if not member.Connected and now - member.DisconnectedAt >= config.ReserveSeconds then
			table.insert(removed, member.UserId)
			table.remove(party.Members, index)
			changed = true
		end
	end
	if #party.Members == 0 then
		party.State = State.Closed
		party.CloseReason = "Empty"
		return true, removed
	end
	local leader = RaidPartyRules.findMember(party, party.LeaderUserId)
	if leader == nil then
		if not RaidPartyRules.delegate(party) then
			party.LeaderUserId = sortedBySeq(party.Members)[1].UserId
		end
		changed = true
	elseif not leader.Connected then
		if RaidPartyRules.delegate(party) then
			changed = true
		end
	end
	return changed, removed
end

-- 출발 가능 여부와 출발 명단입니다. 방장이 1번 슬롯, 이후 들어온 순서대로 슬롯을 붙입니다.
function RaidPartyRules.canDepart(party: Party, requester: number, reqTier: number): (boolean, string?, { RosterEntry })
	if party.State == State.Departed then
		return false, Reason.Departed, {}
	end
	if party.State ~= State.Waiting then
		return false, Reason.Closed, {}
	end
	if requester ~= party.LeaderUserId then
		return false, Reason.NotLeader, {}
	end
	local leader = RaidPartyRules.findMember(party, requester)
	if leader == nil then
		return false, Reason.NotMember, {}
	end
	if not leader.Connected then
		return false, Reason.Disconnected, {}
	end
	if not leader.DeckReady then
		return false, Reason.Deck, {}
	end
	if leader.TowerTier < reqTier then
		return false, Reason.Tier, {}
	end
	local roster: { RosterEntry } = {
		{ UserId = leader.UserId, Slot = 1, Name = leader.DisplayName },
	}
	for _, member in sortedBySeq(party.Members) do
		if member.UserId ~= leader.UserId and member.Connected and member.Ready and member.DeckReady and member.TowerTier >= reqTier then
			table.insert(roster, { UserId = member.UserId, Slot = #roster + 1, Name = member.DisplayName })
		end
	end
	return true, nil, roster
end

function RaidPartyRules.markDeparted(party: Party, matchId: string, roster: { RosterEntry }, now: number)
	party.State = State.Departed
	party.MatchId = matchId
	party.Roster = roster
	party.DepartedAt = now
end

function RaidPartyRules.rosterHas(roster: { RosterEntry }, userId: number): RosterEntry?
	for _, entry in roster do
		if entry.UserId == userId then
			return entry
		end
	end
	return nil
end

function RaidPartyRules.summary(party: Party): Summary
	local leader = RaidPartyRules.findMember(party, party.LeaderUserId)
	return {
		Id = party.Id,
		AreaId = party.AreaId,
		Stage = party.Stage,
		LeaderUserId = party.LeaderUserId,
		LeaderName = if leader ~= nil then leader.DisplayName else "",
		Occupied = #party.Members,
		ReadyCount = RaidPartyRules.readyCount(party),
		Visibility = party.Visibility,
		State = party.State,
		CreatedAt = party.CreatedAt,
		UpdatedAt = party.UpdatedAt,
	}
end

function RaidPartyRules.isListable(summary: Summary, now: number): boolean
	return summary.State == State.Waiting
		and summary.Visibility == Visibility.Public
		and summary.Occupied >= 1
		and summary.Occupied < RaidPartyRules.Config.MaxMembers
		and now - summary.UpdatedAt <= RaidPartyRules.Config.ListStaleSeconds
end

-- 공개 목록과 빠른 참가가 같이 쓰는 필터입니다. 기본은 내 타워 단계로 입장 가능한 방만 남깁니다.
function RaidPartyRules.filterList(
	summaries: { Summary },
	filter: ListFilter,
	stageTier: (areaId: number, stage: number) -> number?,
	now: number
): { Summary }
	local kept: { Summary } = {}
	for _, summary in summaries do
		if not RaidPartyRules.isListable(summary, now) then
			continue
		end
		if filter.AreaId ~= nil and summary.AreaId ~= filter.AreaId then
			continue
		end
		if filter.Stage ~= nil and summary.Stage ~= filter.Stage then
			continue
		end
		local reqTier = stageTier(summary.AreaId, summary.Stage)
		if reqTier == nil then
			continue
		end
		if filter.EligibleOnly ~= false and filter.MyTier ~= nil and filter.MyTier < reqTier then
			continue
		end
		table.insert(kept, summary)
	end
	table.sort(kept, function(a, b)
		if a.Occupied ~= b.Occupied then
			return a.Occupied > b.Occupied
		end
		if a.CreatedAt ~= b.CreatedAt then
			return a.CreatedAt < b.CreatedAt
		end
		return a.Id < b.Id
	end)
	return kept
end

-- 빠른 참가 추천: 같은 필터 결과에서 자리가 가장 적게 남은(곧 출발할) 방을 고릅니다.
function RaidPartyRules.pickQuickJoin(
	summaries: { Summary },
	filter: ListFilter,
	stageTier: (areaId: number, stage: number) -> number?,
	now: number,
	excludeIds: { [string]: boolean }?
): Summary?
	for _, summary in RaidPartyRules.filterList(summaries, filter, stageTier, now) do
		if excludeIds == nil or excludeIds[summary.Id] ~= true then
			return summary
		end
	end
	return nil
end

-- 초대 권한: 공개 방은 모든 멤버, 초대 전용 방은 방장만 보냅니다. 초대는 좌석을 예약하지 않습니다.
function RaidPartyRules.canInvite(party: Party, senderUserId: number): (boolean, string?)
	if party.State == State.Departed then
		return false, Reason.Departed
	end
	if party.State ~= State.Waiting then
		return false, Reason.Closed
	end
	if RaidPartyRules.findMember(party, senderUserId) == nil then
		return false, Reason.NotMember
	end
	if party.Visibility == Visibility.InviteOnly and party.LeaderUserId ~= senderUserId then
		return false, Reason.NotLeader
	end
	if #party.Members >= RaidPartyRules.Config.MaxMembers then
		return false, Reason.Full
	end
	return true, nil
end

-- 프로필 초대 버튼 상태입니다. 발송도 이 결과만 따릅니다.
-- 공개 파티의 같은 로비 비친구는 Invite, 초대 전용은 기존 권한에 더해 친구만 통과합니다.
function RaidPartyRules.profileInviteStatus(facts: ProfileInviteFacts): (string, string?, boolean)
	if facts.IsSelf then
		return "Hidden", nil, false
	end
	if facts.Relation == "Mine" then
		return "Member", nil, false
	end
	if facts.Relation == "Other" or facts.Presence == "InParty" then
		return "OtherParty", nil, false
	end
	if facts.Departing then
		return "Blocked", "Departing", false
	end
	if not facts.OnThisServer then
		return "Blocked", "OtherLobby", false
	end
	if facts.Presence == "Unknown" then
		return "Blocked", "Unknown", false
	end
	if facts.Presence ~= "Lobby" then
		return "Blocked", if facts.Presence == "" then "Offline" else facts.Presence, false
	end
	if not facts.HasParty then
		if not facts.FriendKnown then
			return "Blocked", "FriendCheck", false
		end
		return "Create", nil, not facts.IsFriend
	end
	if facts.Pending then
		return "Sent", nil, false
	end
	if not facts.CanSend then
		return "Blocked", facts.SendReason or Reason.NotMember, false
	end
	if facts.Visibility ~= Visibility.Public then
		if not facts.FriendKnown then
			return "Blocked", "FriendCheck", false
		end
		if not facts.IsFriend then
			return "Blocked", "NotFriend", false
		end
	end
	return "Invite", nil, false
end

-- 초대 수락 재검증입니다. 대상·만료·보낸 사람 권한·방 상태·정원·타워 단계를 다시 확인합니다.
-- 세 번째 반환값은 초대 이후 목적지가 바뀌었는지입니다(바뀌었으면 새 조건을 다시 확인받습니다).
function RaidPartyRules.validateInvite(
	party: Party?,
	invite: Invite,
	userId: number,
	tier: number,
	reqTier: number,
	now: number,
	friendKnown: boolean?,
	isFriend: boolean?
): (boolean, string?, boolean)
	if now > invite.ExpiresAt then
		return false, Reason.InviteExpired, false
	end
	if invite.ToUserId ~= 0 and invite.ToUserId ~= userId then
		return false, Reason.InviteRevoked, false
	end
	if party == nil then
		return false, Reason.NotFound, false
	end
	if party.Id ~= invite.PartyId then
		return false, Reason.NotFound, false
	end
	local canSend, sendReason = RaidPartyRules.canInvite(party, invite.FromUserId)
	if not canSend then
		if sendReason == Reason.NotMember or sendReason == Reason.NotLeader then
			return false, Reason.InviteRevoked, false
		end
		return false, sendReason, false
	end
	-- 공개 방에서 친구 확인 없이 보낸 초대는, 그 사이 초대 전용이 되면 친구가 아닐 때 수락되지 않습니다.
	if invite.NonFriend == true and party.Visibility ~= Visibility.Public then
		if friendKnown ~= true then
			return false, "FriendCheck", false
		end
		if isFriend ~= true then
			return false, Reason.InviteRevoked, false
		end
	end
	local ok, reason = RaidPartyRules.canJoin(party, userId, tier, reqTier)
	if not ok then
		return false, reason, false
	end
	local changed = party.AreaId ~= invite.AreaId or party.Stage ~= invite.Stage
	return true, nil, changed
end

-- 직접 참가(목록·빠른 참가)는 공개 방만 허용합니다. 초대 전용 방은 유효한 초대가 있어야 합니다.
function RaidPartyRules.canDirectJoin(party: Party): (boolean, string?)
	if party.Visibility ~= Visibility.Public then
		return false, Reason.InviteRequired
	end
	return true, nil
end

return RaidPartyRules
