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
	- 혼자 있는 파티의 파티장 접속이 끝나면 좌석을 보류하지 않고 파티를 바로 제거합니다.
	- 하트비트가 StaleSeconds 넘게 없으면(로비 서버 다운) 끊긴 것으로 처리합니다.
	- 방 제목이 없으면 보는 사람의 언어로 기본 제목을 표시합니다. 사용자 지정 제목은 서버가 필터링한 문자열만 저장합니다.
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
	-- 아래는 만료 정책 필드입니다. 이전 버전 서버가 만든 파티에는 없을 수 있어 선택값입니다.
	-- 유저 활동 시각. SeenAt(연결 생존)·AliveAt(목록 생존)·UpdatedAt(변경 버전)과 섞지 않습니다.
	LastActivityAt: number?,
	-- 생성 시 고정되는 대기 최대 수명. 활동으로 늘어나지 않습니다.
	MaxWaitingExpiresAt: number?,
	-- 공개 목록 생존 시각. 하트비트가 갱신하지만 만료 시각에는 영향을 주지 않습니다.
	AliveAt: number?,
	ClosedAt: number?,
	-- 해산 시점의 멤버. 다른 서버가 Members 점유를 조건부로 정리할 때 씁니다.
	ClosedMembers: { number }?,
	ExpiryVersion: number?,
	Phase: string?,
	Vote: any?,
	Transfer: any?,
	-- 방 제목. 이전 파티에는 없을 수 있습니다. 없으면 기본 제목으로 표시합니다.
	-- CustomTitle 은 필터를 통과한 뒤에만 저장합니다. TitleReviewed 가 없으면 공개하지 않습니다.
	TitleMode: string?,
	CustomTitle: string?,
	TitleReviewed: boolean?,
	TitleNeedsReview: boolean?,
	TitleChangedAt: number?,
	TitleRevision: number?,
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
	AliveAt: number?,
	ExpiresAt: number?,
	TitleMode: string?,
	CustomTitle: string?,
	TitleReviewed: boolean?,
}

-- transact 결과입니다. Write 가 true 면 거절된 요청이어도 만료·시간 경과 결과를 저장합니다.
export type Outcome = {
	Ok: boolean,
	Reason: string?,
	Write: boolean,
	Expired: boolean,
	Removed: { number },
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
	-- 방 제목은 글자 수(UTF-8 코드포인트)로 셉니다. 바이트 길이는 비정상 요청만 거절합니다.
	TitleMaxChars = 30,
	TitleMaxBytes = 512,
	TitleCooldownSeconds = 10,
	-- 대기 중 연결이 끊긴 멤버의 좌석 보류 시간(초).
	ReserveSeconds = 60,
	-- 이 시간 동안 하트비트가 없으면 로비 서버가 사라진 것으로 보고 끊김 처리합니다.
	StaleSeconds = 25,
	HeartbeatSeconds = 8,
	-- 공개 목록에서 이보다 오래 갱신되지 않은 방은 숨깁니다.
	ListStaleSeconds = 45,
	InviteSeconds = 120,
	LaunchInviteSeconds = 600,
	InviteResendSeconds = 15,
	-- 대기 파티 수명입니다. 기존에 확정된 값이 아닌 제안 기본값이며 이 표에서만 바꿉니다.
	-- 유효 활동(참가·명시적 나가기·준비 변경·목적지/공개 변경)만 유휴 만료를 늦춥니다.
	WaitingIdleSeconds = 15 * 60,
	-- 생성 시각 기준 상한입니다. 어떤 활동으로도 늘어나지 않습니다.
	WaitingMaxAgeSeconds = 2 * 60 * 60,
	ExpiryWarningSeconds = 300,
	-- 논리 만료 뒤 물리 키가 남는 여유입니다. Parties 와 Members 가 같은 값을 씁니다.
	StoreGraceSeconds = 60,
	-- 해산 기록(tombstone)은 ClosedAt 기준으로 고정 보존합니다. 반복 요청으로 늘어나지 않습니다.
	ClosedKeepSeconds = 120,
	-- 출발 파티는 티켓 복귀 기간(30분)에 여유를 더해 보존합니다.
	DepartedKeepSeconds = 35 * 60,
	-- 정리된 Members 키({PartyId=""})의 잔여 보존입니다.
	ReleasedMemberSeconds = 60,
}

RaidPartyRules.EXPIRY_VERSION = 1

RaidPartyRules.CloseReason = {
	Empty = "Empty",
	Disbanded = "Disbanded",
	IdleExpired = "IdleExpired",
	MaxAgeExpired = "MaxAgeExpired",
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
	Expired = "Expired",
	FilterFailed = "FilterFailed",
	TitleBlocked = "TitleBlocked",
	TitleTooLong = "TitleTooLong",
}

local Reason = RaidPartyRules.Reason
local State = RaidPartyRules.State
local Visibility = RaidPartyRules.Visibility

function RaidPartyRules.isVisibility(value: unknown): boolean
	return value == Visibility.Public or value == Visibility.InviteOnly
end

local function isTitleSpace(code: number): boolean
	return code == 32 or code == 0x00A0 or code == 0x3000
end

-- 앞뒤 공백만 걷어 냅니다. 가운데 공백은 제목의 일부로 남깁니다.
local function trimTitleEdges(value: string): string
	local first = #value + 1
	local lastStart = nil
	for position, code in utf8.codes(value) do
		if not isTitleSpace(code) then
			if first > #value then
				first = position
			end
			lastStart = position
		end
	end
	if lastStart == nil then
		return ""
	end
	local nextPos = utf8.offset(value, 2, lastStart)
	local finish = if nextPos ~= nil then nextPos - 1 else #value
	return string.sub(value, first, finish)
end

-- # 와 * 만 남은 결과는 공개 제목으로 쓰지 않습니다. 일부만 가려진 문장은 그대로 둡니다.
function RaidPartyRules.isMaskedTitle(value: string): boolean
	if value == "" then
		return true
	end
	for _, code in utf8.codes(value) do
		if code ~= 35 and code ~= 42 and code ~= 0xFF03 and code ~= 0xFF0A and not isTitleSpace(code) then
			return false
		end
	end
	return true
end

-- 만들기·저장에 넘길 제목입니다. nil 은 기본 제목입니다.
-- 반환 모드: Default(저장할 문구 없음) 또는 Custom(정규화된 문구).
function RaidPartyRules.normalizeTitle(raw: unknown): ({ Mode: string, Text: string }?, string?)
	if raw == nil then
		return { Mode = "Default", Text = "" }, nil
	end
	if typeof(raw) ~= "string" then
		return nil, Reason.BadValue
	end
	if #raw > RaidPartyRules.Config.TitleMaxBytes then
		return nil, Reason.BadValue
	end
	if utf8.len(raw) == nil then
		return nil, Reason.BadValue
	end
	local singleLine = string.gsub(raw, "[\r\n\t]", " ")
	local trimmed = trimTitleEdges(singleLine)
	if trimmed == "" then
		return { Mode = "Default", Text = "" }, nil
	end
	local length = utf8.len(trimmed)
	if length == nil then
		return nil, Reason.BadValue
	end
	if length > RaidPartyRules.Config.TitleMaxChars then
		return nil, Reason.TitleTooLong
	end
	return { Mode = "Custom", Text = trimmed }, nil
end

-- 입력란을 벗어날 때 30자로 맞춥니다. 조합 중에는 호출하지 않습니다.
function RaidPartyRules.clipTitle(raw: string): string
	if typeof(raw) ~= "string" or #raw == 0 or utf8.len(raw) == nil then
		return ""
	end
	local source = raw
	if #source > RaidPartyRules.Config.TitleMaxBytes then
		source = string.sub(source, 1, RaidPartyRules.Config.TitleMaxBytes)
		while utf8.len(source) == nil and #source > 0 do
			source = string.sub(source, 1, #source - 1)
		end
	end
	local singleLine = string.gsub(source, "[\r\n\t]", " ")
	local trimmed = trimTitleEdges(singleLine)
	local length = utf8.len(trimmed)
	if length == nil or length <= RaidPartyRules.Config.TitleMaxChars then
		return trimmed
	end
	local offset = utf8.offset(trimmed, RaidPartyRules.Config.TitleMaxChars + 1)
	if offset == nil then
		return trimmed
	end
	return string.sub(trimmed, 1, offset - 1)
end

-- 필터링이 끝난 문자열만 사용자 지정 제목으로 받습니다. 실패·빈 값·가림만 남은 값은 거절합니다.
function RaidPartyRules.acceptFilteredTitle(filtered: unknown): (string?, string?)
	if typeof(filtered) ~= "string" then
		return nil, Reason.FilterFailed
	end
	local draft, reason = RaidPartyRules.normalizeTitle(filtered)
	if draft == nil then
		return nil, reason or Reason.FilterFailed
	end
	if draft.Mode ~= "Custom" or RaidPartyRules.isMaskedTitle(draft.Text) then
		return nil, Reason.TitleBlocked
	end
	return draft.Text, nil
end

-- 다른 유저에게 보여줄 제목입니다. 필터를 통과했다고 표시된 문구만 공개합니다.
function RaidPartyRules.publicTitle(party: Party): (string, string)
	if
		party.TitleReviewed == true
		and party.TitleMode == "Custom"
		and typeof(party.CustomTitle) == "string"
		and party.CustomTitle ~= ""
		and not RaidPartyRules.isMaskedTitle(party.CustomTitle)
	then
		return "Custom", party.CustomTitle
	end
	return "Default", ""
end

-- 목록에 남은 제목도 같은 기준입니다. 확인되지 않은 문구는 표에서 지웁니다.
function RaidPartyRules.concealUnreviewedTitle(summary: Summary): boolean
	if summary.TitleReviewed == true then
		return false
	end
	local hidden = summary.TitleMode == "Custom" or (typeof(summary.CustomTitle) == "string" and summary.CustomTitle ~= "")
	if summary.TitleMode == "Custom" then
		summary.TitleMode = "Default"
	end
	summary.CustomTitle = nil
	summary.TitleReviewed = nil
	return hidden
end

-- 사용자 지정 제목은 filterCustom 이 돌려준 공개 문자열만 사용합니다. 실패하면 원문을 반환하지 않습니다.
function RaidPartyRules.resolveTitle(
	raw: unknown,
	filterCustom: (string) -> (boolean, unknown)
): (string?, string?, string?, boolean)
	local draft, reason = RaidPartyRules.normalizeTitle(raw)
	if draft == nil then
		return nil, nil, reason or Reason.BadValue, false
	end
	if draft.Mode ~= "Custom" then
		return "Default", "", nil, false
	end
	local called, value = filterCustom(draft.Text)
	if called ~= true then
		return nil, nil, Reason.FilterFailed, false
	end
	local accepted, acceptReason = RaidPartyRules.acceptFilteredTitle(value)
	if accepted == nil then
		return nil, nil, acceptReason or Reason.FilterFailed, false
	end
	return "Custom", accepted, nil, accepted ~= draft.Text
end

-- 제목을 바꾸기 전에 권한과 파티 상태를 확인합니다. 파티는 바꾸지 않습니다.
function RaidPartyRules.titleDecision(party: Party, requester: number, mode: string, text: string, now: number): string
	if party.State == State.Departed then
		return Reason.Departed
	end
	if party.State ~= State.Waiting then
		return Reason.Closed
	end
	if requester ~= party.LeaderUserId then
		return Reason.NotLeader
	end
	if mode ~= "Default" and mode ~= "Custom" then
		return Reason.BadValue
	end
	if mode == "Custom" then
		local length = utf8.len(text)
		if typeof(text) ~= "string" or text == "" or length == nil then
			return Reason.BadValue
		end
		if length > RaidPartyRules.Config.TitleMaxChars then
			return Reason.TitleTooLong
		end
		if RaidPartyRules.isMaskedTitle(text) then
			return Reason.TitleBlocked
		end
	end
	local currentMode, currentText = RaidPartyRules.publicTitle(party)
	if mode == "Default" and currentMode == "Default" then
		return "Same"
	end
	if mode == "Custom" and currentMode == "Custom" and currentText == text then
		return "Same"
	end
	local changedAt = party.TitleChangedAt or 0
	if changedAt > 0 and now - changedAt < RaidPartyRules.Config.TitleCooldownSeconds then
		return "Cooldown"
	end
	return "Ok"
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
	now: number,
	titleMode: string?,
	customTitle: string?
): Party
	local mode = "Default"
	local custom: string? = nil
	if titleMode == "Custom" and typeof(customTitle) == "string" and customTitle ~= "" then
		mode = "Custom"
		custom = customTitle
	end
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
		LastActivityAt = now,
		MaxWaitingExpiresAt = now + RaidPartyRules.Config.WaitingMaxAgeSeconds,
		AliveAt = now,
		ClosedAt = 0,
		ExpiryVersion = RaidPartyRules.EXPIRY_VERSION,
		TitleMode = mode,
		CustomTitle = custom,
		TitleReviewed = if mode == "Custom" then true else nil,
		TitleNeedsReview = nil,
		TitleChangedAt = nil,
		TitleRevision = 0,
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

-- 파티장이 고른 멤버에게 권한을 넘깁니다. 파티 식별자·명단·목적지·모집 설정은 그대로 둡니다.
function RaidPartyRules.transferLeadership(party: Party, requester: number, targetUserId: number, reqTier: number): (boolean, string?)
	if party.State == State.Departed then
		return false, Reason.Departed
	end
	if party.State ~= State.Waiting then
		return false, Reason.Closed
	end
	if requester ~= party.LeaderUserId then
		return false, Reason.NotLeader
	end
	if targetUserId == requester then
		return false, Reason.BadValue
	end
	local target = RaidPartyRules.findMember(party, targetUserId)
	if target == nil then
		return false, Reason.NotMember
	end
	if not target.Connected then
		return false, Reason.Disconnected
	end
	if target.TowerTier < reqTier then
		return false, Reason.Tier
	end
	party.LeaderUserId = target.UserId
	return true, nil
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
		party.ClosedMembers = removed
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

-- 대기 중인 현재 파티장만 제목을 바꿉니다. 준비 상태와 생성 시각은 그대로 둡니다.
function RaidPartyRules.setTitle(party: Party, requester: number, mode: string, text: string, now: number): (boolean, string?)
	local decision = RaidPartyRules.titleDecision(party, requester, mode, text, now)
	if decision ~= "Ok" then
		return false, decision
	end
	if mode == "Custom" then
		party.TitleMode = "Custom"
		party.CustomTitle = text
		party.TitleReviewed = true
	else
		party.TitleMode = "Default"
		party.CustomTitle = nil
		party.TitleReviewed = nil
	end
	party.TitleNeedsReview = nil
	party.TitleChangedAt = now
	party.TitleRevision = (party.TitleRevision or 0) + 1
	return true, nil
end

local closeParty: (party: Party, reason: string, now: number) -> { number }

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
	-- 혼자 남은 파티는 돌아올 사람이 없습니다. 보류 없이 바로 제거합니다.
	if #party.Members == 1 then
		closeParty(party, "Empty", now)
		return true
	end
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

-- 연결 생존과 목록 생존만 기록합니다. 유저 활동이 아니므로 만료 시각은 바꾸지 않습니다.
function RaidPartyRules.heartbeat(party: Party, userIds: { number }, now: number)
	if party.State == State.Waiting then
		party.AliveAt = now
	end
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
	-- 필터 확인이 없는 사용자 지정 제목은 공개하지 않고 지웁니다. 원문은 남기지 않습니다.
	if party.TitleReviewed ~= true and (party.TitleMode == "Custom" or (typeof(party.CustomTitle) == "string" and party.CustomTitle ~= "")) then
		party.TitleMode = "Default"
		party.CustomTitle = nil
		party.TitleReviewed = nil
		party.TitleNeedsReview = true
		changed = true
	end
	for _, member in party.Members do
		if member.Connected and now - member.SeenAt > config.StaleSeconds then
			member.Connected = false
			member.Ready = false
			member.DisconnectedAt = member.SeenAt + config.StaleSeconds
			changed = true
		end
	end
	if #party.Members == 1 and not party.Members[1].Connected then
		table.insert(removed, party.Members[1].UserId)
		closeParty(party, "Empty", now)
		return true, removed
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

-- 대기 파티 만료 ------------------------------------------------------------

-- 만료 필드가 없는 이전 파티를 한 번만 보정합니다. 이미 보정된 파티는 다시 초기화하지 않습니다.
-- 활동 시각이 없으면 마지막 변경 시각(UpdatedAt)을, 최대 수명은 생성 시각을 기준으로 삼습니다.
-- Departed·Closed 파티와 티켓·매치·정산 기록은 건드리지 않습니다.
function RaidPartyRules.ensureExpiry(party: Party): boolean
	if party.State ~= State.Waiting or party.ExpiryVersion == RaidPartyRules.EXPIRY_VERSION then
		return false
	end
	local created = party.CreatedAt
	if party.LastActivityAt == nil then
		party.LastActivityAt = math.max(created, party.UpdatedAt)
	end
	if party.MaxWaitingExpiresAt == nil then
		party.MaxWaitingExpiresAt = created + RaidPartyRules.Config.WaitingMaxAgeSeconds
	end
	if party.AliveAt == nil then
		party.AliveAt = party.UpdatedAt
	end
	party.ExpiryVersion = RaidPartyRules.EXPIRY_VERSION
	return true
end

-- 실제 만료 시각과 사유입니다. 두 시각이 같으면 최대 수명 만료를 우선합니다.
function RaidPartyRules.expiryOf(party: Party): (number, string)
	local config = RaidPartyRules.Config
	local idleAt = (party.LastActivityAt or math.max(party.CreatedAt, party.UpdatedAt)) + config.WaitingIdleSeconds
	local maxAt = party.MaxWaitingExpiresAt or (party.CreatedAt + config.WaitingMaxAgeSeconds)
	if party.State == State.Departed then
		idleAt = if party.Phase == "Result" or party.Phase == "Voting"
			then (party.LastActivityAt or party.UpdatedAt) + 300 else math.huge
	end
	if maxAt <= idleAt then
		return maxAt, RaidPartyRules.CloseReason.MaxAgeExpired
	end
	return idleAt, RaidPartyRules.CloseReason.IdleExpired
end

function RaidPartyRules.isExpired(party: Party, now: number): boolean
	if party.State == State.Closed then
		return false
	end
	local expiresAt = RaidPartyRules.expiryOf(party)
	return now >= expiresAt
end

function closeParty(party: Party, reason: string, now: number): { number }
	local removed: { number } = {}
	for _, member in party.Members do
		table.insert(removed, member.UserId)
	end
	table.clear(party.Members)
	party.State = State.Closed
	party.CloseReason = reason
	party.ClosedAt = now
	party.ClosedMembers = removed
	return removed
end

-- 만료됐으면 해산하고 빠진 UserId 목록을 돌려줍니다.
function RaidPartyRules.expireIfDue(party: Party, now: number): (boolean, { number })
	if not RaidPartyRules.isExpired(party, now) then
		return false, {}
	end
	local _, reason = RaidPartyRules.expiryOf(party)
	return true, closeParty(party, reason, now)
end

-- 서버가 승인해 실제 상태가 바뀐 유저 요청에서만 부릅니다. 최대 수명은 바꾸지 않습니다.
function RaidPartyRules.markActivity(party: Party, now: number)
	if party.State == State.Waiting then
		party.LastActivityAt = now
	end
end

--[[
	UpdateAsync transform 안에서 쓰는 공통 순서입니다. 외부 상태를 바꾸지 않으므로 재시도돼도 안전합니다.
	1) 이전 파티 보정  2) 만료 확정(만료면 요청을 실행하지 않음)  3) 시간 경과 반영  4) 요청 실행
	mutate 세 번째 반환값: "Activity" 는 유효 활동, "Quiet" 는 버전을 올리지 않는 기록(하트비트)입니다.
	요청이 거절돼도 보정·만료·시간 경과가 있었으면 Write 로 저장을 요구합니다.
]]
function RaidPartyRules.transact(party: Party, now: number, mutate: (Party) -> (boolean, string?, ...string?)): Outcome
	local migrated = RaidPartyRules.ensureExpiry(party)
	local expired, expiredIds = RaidPartyRules.expireIfDue(party, now)
	if expired then
		RaidPartyRules.touch(party, now)
		return { Ok = false, Reason = Reason.Expired, Write = true, Expired = true, Removed = expiredIds }
	end
	local normalized, removed = RaidPartyRules.normalize(party, now)
	local ok, reason, kind = mutate(party)
	if ok and kind == "Activity" then
		RaidPartyRules.markActivity(party, now)
	end
	if party.State == State.Closed and (party.ClosedAt or 0) == 0 then
		party.ClosedAt = now
	end
	local write = ok or normalized or migrated
	if write and not (ok and kind == "Quiet" and not normalized and not migrated) then
		RaidPartyRules.touch(party, now)
	end
	return { Ok = ok, Reason = reason, Write = write, Expired = false, Removed = removed }
end

-- 저장 직후 상태에 맞는 물리 TTL(초)입니다. 대기 파티는 고정된 최대 수명 + 여유까지만 남기므로
-- 하트비트나 활동으로 저장소 수명이 늘어나지 않습니다. 해산 기록은 ClosedAt 기준 고정입니다.
function RaidPartyRules.storageTtl(party: Party, now: number): number
	local config = RaidPartyRules.Config
	local untilAt: number
	if party.State == State.Waiting then
		untilAt = (party.MaxWaitingExpiresAt or (party.CreatedAt + config.WaitingMaxAgeSeconds)) + config.StoreGraceSeconds
	elseif party.State == State.Departed then
		untilAt = (party.MaxWaitingExpiresAt or (party.CreatedAt + config.WaitingMaxAgeSeconds)) + config.StoreGraceSeconds
	else
		local closedAt = party.ClosedAt or 0
		untilAt = (if closedAt > 0 then closedAt else now) + config.ClosedKeepSeconds
	end
	return math.max(1, math.ceil(untilAt - now))
end

-- Members 키 transform ------------------------------------------------------

function RaidPartyRules.memberHolder(old: any): string?
	if typeof(old) == "table" and typeof(old.PartyId) == "string" and old.PartyId ~= "" then
		return old.PartyId
	end
	return nil
end

-- 비어 있거나 같은 파티이거나 allowReplace 와 같을 때만 점유합니다. 반환: 새 값(nil 이면 쓰지 않음), 점유한 파티.
function RaidPartyRules.memberClaim(old: any, partyId: string, allowReplace: string?): (any, string?)
	local current = RaidPartyRules.memberHolder(old)
	if current == nil or current == partyId or (allowReplace ~= nil and current == allowReplace) then
		return { PartyId = partyId }, nil
	end
	return nil, current
end

-- 지금 점유가 partyId 일 때만 비웁니다. 다른 파티의 새 점유는 지우지 않습니다.
function RaidPartyRules.memberRelease(old: any, partyId: string): any
	if RaidPartyRules.memberHolder(old) == partyId then
		return { PartyId = "" }
	end
	return nil
end

-- 지금 점유가 partyId 일 때만 같은 값을 다시 써서 보존 기간만 맞춥니다.
function RaidPartyRules.memberRetain(old: any, partyId: string): any
	if RaidPartyRules.memberHolder(old) == partyId then
		return { PartyId = partyId }
	end
	return nil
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

function RaidPartyRules.isUnstartedFailure(record: any): boolean
	if typeof(record) ~= "table" then
		return false
	end
	if record.State ~= "Ended" or record.StartedAt ~= nil then
		return false
	end
	local result = record.Result
	return result == "Update" or result == "Operation" or result == "Restart"
end

-- Remove: 이 접속은 파티에 남기지 않습니다.
-- Restore: Departed 파티를 대기 상태로 되돌린 뒤 이 유저를 연결합니다.
-- Connect: 이미 대기 중인 파티에 연결합니다.
function RaidPartyRules.arrivalDecision(partyState: string, isMember: boolean, validReturn: boolean, unstartedFailure: boolean): string
	if not isMember then
		return "Remove"
	end
	if partyState == State.Departed then
		if validReturn or unstartedFailure then
			return "Restore"
		end
		return "Remove"
	end
	if partyState ~= State.Waiting then
		return "Remove"
	end
	if not validReturn and not unstartedFailure then
		return "RejectTransfer"
	end
	return "Connect"
end

function RaidPartyRules.markDeparted(party: Party, matchId: string, roster: { RosterEntry }, now: number)
	party.State = State.Departed
	party.MatchId = matchId
	party.Roster = roster
	party.DepartedAt = now
	party.Phase = "Travel"
	party.LastActivityAt = now
	party.Vote = nil
	party.Transfer = nil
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
	local titleMode, customTitle = RaidPartyRules.publicTitle(party)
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
		AliveAt = party.AliveAt or party.UpdatedAt,
		ExpiresAt = if party.State == State.Waiting then (RaidPartyRules.expiryOf(party)) else nil,
		TitleMode = titleMode,
		CustomTitle = if titleMode == "Custom" then customTitle else nil,
		TitleReviewed = if titleMode == "Custom" then true else nil,
	}
end

-- 목록 생존은 하트비트 시각(AliveAt)으로 보고, 논리 만료가 지난 방은 하트비트가 있어도 숨깁니다.
function RaidPartyRules.isListable(summary: Summary, now: number): boolean
	local aliveAt = summary.AliveAt or summary.UpdatedAt
	return summary.State == State.Waiting
		and summary.Visibility == Visibility.Public
		and summary.Occupied >= 1
		and summary.Occupied < RaidPartyRules.Config.MaxMembers
		and now - aliveAt <= RaidPartyRules.Config.ListStaleSeconds
		and (summary.ExpiresAt == nil or now < summary.ExpiresAt)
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
	if RaidPartyRules.isExpired(party, now) then
		return false, Reason.Expired, false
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

-- GetFriendsOnline 항목이 로비 Place 에 있는지입니다.
-- 설정된 로비 ID 와, 지금 서 있는 Place ID 가 달라도 둘 중 하나와 같으면 같은 로비입니다.
-- PlaceId 가 비어 있으면 여기 넣지 않습니다. 같은 서버 친구는 Players 로 따로 확인합니다.
function RaidPartyRules.onlineFriendInLobby(info: { [string]: any }, lobbyPlaceId: number, herePlaceId: number): number?
	local userId = info.VisitorId
	if typeof(userId) ~= "number" then
		userId = info.UserId
	end
	if typeof(userId) ~= "number" or userId <= 0 or userId ~= math.floor(userId) then
		return nil
	end
	local placeId = info.PlaceId
	if typeof(placeId) ~= "number" then
		placeId = tonumber(placeId)
	end
	if typeof(placeId) ~= "number" or placeId <= 0 then
		return nil
	end
	if placeId ~= lobbyPlaceId and placeId ~= herePlaceId then
		return nil
	end
	return userId
end

-- 직접 참가(목록·빠른 참가)는 공개 방만 허용합니다. 초대 전용 방은 유효한 초대가 있어야 합니다.
function RaidPartyRules.canDirectJoin(party: Party): (boolean, string?)
	if party.Visibility ~= Visibility.Public then
		return false, Reason.InviteRequired
	end
	return true, nil
end

return RaidPartyRules
