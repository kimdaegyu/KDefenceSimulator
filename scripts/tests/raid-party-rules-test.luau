-- Prepend RaidPartyRules.luau with its final `return RaidPartyRules` removed.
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

local R = RaidPartyRules
local Reason = R.Reason

local STAGE_TIER = { ["10001:1"] = 5, ["10001:2"] = 8 }
local function stageTier(areaId: number, stage: number): number?
	return STAGE_TIER[`{areaId}:{stage}`]
end

local function input(userId: number, tier: number, deckReady: boolean?): RaidPartyRules.MemberInput
	return {
		UserId = userId,
		Name = `u{userId}`,
		DisplayName = `U{userId}`,
		TowerTier = tier,
		DeckReady = if deckReady == nil then true else deckReady,
	}
end

local now = 1000

-- 생성과 정원: 1~4명, 5번째는 Full. 마지막 자리에 둘이 동시에 들어와도 UpdateAsync 직렬화로 한 명만 성공.
local party = R.newParty("P1", input(1, 8), 10001, 1, "Public", now)
check(R.occupied(party) == 1 and party.LeaderUserId == 1, "new party has leader only")
check(R.addMember(party, input(2, 5), 5, now + 1), "tier 5 joins stage 1 (boundary)")
check(R.addMember(party, input(3, 6), 5, now + 2), "member 3 joins")
local lastA = table.clone(party)
lastA.Members = table.clone(party.Members)
local okA = R.addMember(party, input(4, 7), 5, now + 3)
local okB, reasonB = R.addMember(party, input(5, 7), 5, now + 3)
check(okA and not okB and reasonB == Reason.Full, "simultaneous last seat: only first succeeds, never 5")
check(R.occupied(party) == 4, "occupied stays 4")
local again, againReason = R.addMember(party, input(2, 5), 5, now + 4)
check(not again and (againReason == Reason.AlreadyMember or againReason == Reason.Full), "same user cannot occupy twice")

-- 타워 단계 경계
local tierParty = R.newParty("P2", input(10, 8), 10001, 2, "Public", now)
local low, lowReason = R.addMember(tierParty, input(11, 7), 8, now)
check(not low and lowReason == Reason.Tier, "tier 7 rejected for stage 2 (needs 8)")
check(R.addMember(tierParty, input(12, 8), 8, now), "tier 8 accepted for stage 2 (boundary)")

-- 준비 / 덱
local deckParty = R.newParty("P3", input(20, 8), 10001, 1, "Public", now)
R.addMember(deckParty, input(21, 8, false), 5, now)
local readyNoDeck, rnd = R.setReady(deckParty, 21, true)
check(not readyNoDeck and rnd == Reason.Deck, "cannot ready with invalid raid deck")
R.updateMemberProfile(deckParty, 21, 8, true, true)
check(R.setReady(deckParty, 21, true), "ready after deck fixed")
R.addMember(deckParty, input(22, 8), 5, now)
R.setReady(deckParty, 22, true)
R.updateMemberProfile(deckParty, 21, 8, true, true)
local m21 = R.findMember(deckParty, 21)
local m22 = R.findMember(deckParty, 22)
check(m21 ~= nil and not m21.Ready, "own deck change resets own ready")
check(m22 ~= nil and m22.Ready, "other member's ready is kept")

-- 목적지 변경: 미달 멤버가 있으면 실패 + 원래 목적지 유지, 성공하면 모두 준비 해제
local destParty = R.newParty("P4", input(30, 8), 10001, 1, "Public", now)
R.addMember(destParty, input(31, 6), 5, now)
R.addMember(destParty, input(32, 8), 5, now)
R.setReady(destParty, 31, true)
R.setReady(destParty, 32, true)
local destOk, destReason, blockers = R.setDestination(destParty, 30, 10001, 2, 8)
check(not destOk and destReason == Reason.Tier and #blockers == 1 and blockers[1] == 31, "destination change names blocker")
check(destParty.Stage == 1, "original destination kept on failure")
check((R.findMember(destParty, 32) :: any).Ready, "ready kept when change fails")
local notLeader = R.setDestination(destParty, 31, 10001, 1, 5)
check(not notLeader, "only leader changes destination")
R.leave(destParty, 31, nil)
local dest2 = R.setDestination(destParty, 30, 10001, 2, 8)
check(dest2 and destParty.Stage == 2, "destination changes when all qualify")
check(not (R.findMember(destParty, 32) :: any).Ready, "destination change resets ready")

-- 공개/초대 전용 전환은 멤버 유지
local visParty = R.newParty("P5", input(40, 8), 10001, 1, "Public", now)
R.addMember(visParty, input(41, 8), 5, now)
check(R.setVisibility(visParty, 40, "InviteOnly") and R.occupied(visParty) == 2, "visibility switch keeps members")
check(not R.setVisibility(visParty, 41, "Public"), "member cannot switch visibility")
local direct, directReason = R.canDirectJoin(visParty)
check(not direct and directReason == Reason.InviteRequired, "invite-only room needs invite")

-- 방장 나가기: 위임/해산 명시
local leaveParty = R.newParty("P6", input(50, 8), 10001, 1, "Public", now)
R.addMember(leaveParty, input(51, 8), 5, now + 1)
R.addMember(leaveParty, input(52, 8), 5, now + 2)
local implicit, implicitReason = R.leave(leaveParty, 50, nil)
check(not implicit and implicitReason == Reason.BadValue, "leader must choose delegate or disband")
check(R.leave(leaveParty, 50, "Delegate") and leaveParty.LeaderUserId == 51, "delegate to earliest joined")
local disbandOk, _, removed = R.leave(leaveParty, 51, "Disband")
check(disbandOk and leaveParty.State == "Closed" and #removed == 2, "disband closes and removes all")

-- 파티장 직접 위임: 파티는 유지하고 LeaderUserId 만 바꿉니다.
local transferParty = R.newParty("P6b", input(80, 8), 10001, 1, "InviteOnly", now)
R.addMember(transferParty, input(81, 8), 5, now + 1)
R.addMember(transferParty, input(82, 6), 5, now + 2)
R.setReady(transferParty, 81, true)
local selfTransfer, selfReason = R.transferLeadership(transferParty, 80, 80, 5)
check(not selfTransfer and selfReason == Reason.BadValue and transferParty.LeaderUserId == 80, "leader cannot transfer to self")
local memberTransfer, memberReason = R.transferLeadership(transferParty, 81, 82, 5)
check(not memberTransfer and memberReason == Reason.NotLeader and transferParty.LeaderUserId == 80, "member cannot transfer leadership")
local tierTransfer, tierReason = R.transferLeadership(transferParty, 80, 82, 8)
check(not tierTransfer and tierReason == Reason.Tier and transferParty.LeaderUserId == 80 and transferParty.Stage == 1, "transfer keeps the leader when the target cannot enter")
R.markDisconnected(transferParty, 81, now + 3)
local offlineTransfer, offlineReason = R.transferLeadership(transferParty, 80, 81, 5)
check(not offlineTransfer and offlineReason == Reason.Disconnected and transferParty.LeaderUserId == 80, "transfer to someone who left the lobby keeps the leader")
R.markConnected(transferParty, 81, now + 4)
R.setReady(transferParty, 81, true)
local missingTransfer, missingReason = R.transferLeadership(transferParty, 80, 99, 5)
check(not missingTransfer and missingReason == Reason.NotMember, "transfer target must still be in the party")
local moved = R.transferLeadership(transferParty, 80, 81, 5)
check(moved and transferParty.Id == "P6b" and transferParty.LeaderUserId == 81, "transfer changes only the leader")
check(#transferParty.Members == 3 and transferParty.AreaId == 10001 and transferParty.Stage == 1, "transfer keeps the roster and destination")
check(transferParty.Visibility == "InviteOnly" and (R.findMember(transferParty, 81) :: any).Ready, "transfer keeps recruiting and the member ready state")
local again, againReason = R.transferLeadership(transferParty, 80, 82, 5)
check(not again and againReason == Reason.NotLeader, "the previous leader cannot transfer again")
local destBlocked = R.setDestination(transferParty, 80, 10001, 1, 5)
check(not destBlocked, "the previous leader cannot change the stage")
local visBlocked = R.setVisibility(transferParty, 80, "Public")
check(not visBlocked and transferParty.Visibility == "InviteOnly", "the previous leader cannot change recruiting")
local oldDepart, oldDepartReason = R.canDepart(transferParty, 80, 5)
check(not oldDepart and oldDepartReason == Reason.NotLeader, "the previous leader cannot start the raid")
check(R.canDepart(transferParty, 81, 5), "the new leader can start the raid")
check(R.canInvite(transferParty, 81), "the new leader can invite")
local oldInvite, oldInviteReason = R.canInvite(transferParty, 80)
check(not oldInvite and oldInviteReason == Reason.NotLeader, "the previous leader cannot invite in an invite-only party")
check(R.leave(transferParty, 80, nil) and transferParty.LeaderUserId == 81 and transferParty.State == "Waiting", "the previous leader leaves as a member and the party stays")
local departed = R.newParty("P6c", input(83, 8), 10001, 1, "Public", now)
R.addMember(departed, input(84, 8), 5, now)
departed.State = "Departed"
local duringDepart, duringReason = R.transferLeadership(departed, 83, 84, 5)
check(not duringDepart and duringReason == Reason.Departed and departed.LeaderUserId == 83, "transfer during departure keeps the leader")

-- 1인 파티: 파티장 접속 종료는 좌석을 보류하지 않고 파티를 제거합니다.
local solo = R.newParty("Solo", input(7, 8), 10001, 1, "Public", now)
check(R.markDisconnected(solo, 7, now + 5) and solo.State == "Closed" and #solo.Members == 0, "solo leader disconnect removes the party")
check(solo.CloseReason == "Empty" and solo.ClosedMembers[1] == 7, "solo disconnect releases the only member")
local soloStale = R.newParty("SoloStale", input(8, 8), 10001, 1, "Public", now)
R.heartbeat(soloStale, { 8 }, now)
local staleChanged, staleRemoved = R.normalize(soloStale, now + 26)
check(staleChanged and #staleRemoved == 1 and soloStale.State == "Closed", "a solo party closes when its leader heartbeat is gone")

-- 연결 끊김: 준비 해제 + 30초 보류, 방장은 즉시 위임, 복귀 시 일반 멤버
local dcParty = R.newParty("P7", input(60, 8), 10001, 1, "Public", now)
R.addMember(dcParty, input(61, 8), 5, now + 1)
R.addMember(dcParty, input(62, 8), 5, now + 2)
R.setReady(dcParty, 61, true)
R.markDisconnected(dcParty, 60, now + 10)
check(dcParty.LeaderUserId == 61, "leader disconnect delegates immediately to earliest connected")
check(not (R.findMember(dcParty, 61) :: any).Ready, "new leader ready flag cleared")
check(R.occupied(dcParty) == 4 - 1, "seat held during reserve")
R.markDisconnected(dcParty, 62, now + 10)
local changed1, removed1 = R.normalize(dcParty, now + 10 + 29)
check(#removed1 == 0 and R.occupied(dcParty) == 3, "seat kept at 29s")
R.markConnected(dcParty, 60, now + 39)
check(dcParty.LeaderUserId == 61 and (R.findMember(dcParty, 60) :: any).Connected, "old leader returns as member")
R.markConnected(dcParty, 60, now + 69)
R.markConnected(dcParty, 61, now + 69)
local _, removed2 = R.normalize(dcParty, now + 70)
check(#removed2 == 1 and removed2[1] == 62 and R.occupied(dcParty) == 2, "seat released at 60s")
_ = changed1

-- 서버 다운(하트비트 끊김)도 복구
local crashParty = R.newParty("P8", input(70, 8), 10001, 1, "Public", now)
R.addMember(crashParty, input(71, 8), 5, now)
R.heartbeat(crashParty, { 71 }, now + 20)
R.normalize(crashParty, now + 26)
check(not (R.findMember(crashParty, 70) :: any).Connected, "stale heartbeat marks disconnected")
check(crashParty.LeaderUserId == 71, "stale leader is delegated")
R.heartbeat(crashParty, { 71 }, now + 40)
R.normalize(crashParty, now + 26 + 60)
check(R.findMember(crashParty, 70) == nil, "stale member removed after reserve")
R.normalize(crashParty, now + 200)
check(crashParty.State == "Closed", "room with no live members is cleaned up")

-- 출발: 1~4명, 방장 + 준비 완료 연결 멤버. 중복 출발 차단.
local departParty = R.newParty("P9", input(80, 8), 10001, 1, "Public", now)
local soloOk, _, soloRoster = R.canDepart(departParty, 80, 5)
check(soloOk and #soloRoster == 1 and soloRoster[1].Slot == 1, "solo leader can depart with 1")
R.addMember(departParty, input(81, 8), 5, now + 1)
R.addMember(departParty, input(82, 8), 5, now + 2)
R.addMember(departParty, input(83, 8), 5, now + 3)
R.setReady(departParty, 81, true)
R.setReady(departParty, 83, true)
local depOk, _, roster = R.canDepart(departParty, 80, 5)
check(depOk and #roster == 3 and roster[2].UserId == 81 and roster[3].UserId == 83 and roster[3].Slot == 3, "roster = leader + ready members, slots by join order")
local memberDep, memberDepReason = R.canDepart(departParty, 81, 5)
check(not memberDep and memberDepReason == Reason.NotLeader, "member cannot depart")
R.markDeparted(departParty, "M1", roster, now + 5)
local dupOk, dupReason = R.canDepart(departParty, 80, 5)
check(not dupOk and dupReason == Reason.Departed, "duplicate depart is rejected")
local lateLeave, lateReason = R.leave(departParty, 82, nil)
check(not lateLeave and lateReason == Reason.Departed, "leave after depart does not mutate roster")
check(R.rosterHas(departParty.Roster, 82) == nil, "unready member not in roster")
local lateJoin, lateJoinReason = R.addMember(departParty, input(84, 8), 5, now + 6)
check(not lateJoin and lateJoinReason == Reason.Departed, "cannot join departed party")

-- 목록/빠른 참가: 같은 필터, 초대 전용 제외, 만석 제외, 단계 미달 제외
local summaries = {
	R.summary(R.newParty("A", input(90, 8), 10001, 1, "Public", now)),
	R.summary(R.newParty("B", input(91, 8), 10001, 2, "Public", now - 5)),
	R.summary(R.newParty("C", input(92, 8), 10001, 1, "InviteOnly", now)),
}
local fuller = R.newParty("D", input(93, 8), 10001, 1, "Public", now + 1)
R.addMember(fuller, input(94, 8), 5, now + 1)
table.insert(summaries, R.summary(fuller))
local full = R.newParty("E", input(95, 8), 10001, 1, "Public", now)
for id = 96, 98 do
	R.addMember(full, input(id, 8), 5, now)
end
table.insert(summaries, R.summary(full))
local list6 = R.filterList(summaries, { MyTier = 6 }, stageTier, now + 2)
check(#list6 == 2 and list6[1].Id == "D" and list6[2].Id == "A", "tier 6 sees only stage-1 public, not full, fullest first")
local list8 = R.filterList(summaries, { MyTier = 8 }, stageTier, now + 2)
check(#list8 == 3, "tier 8 also sees stage 2")
local pick = R.pickQuickJoin(summaries, { MyTier = 6 }, stageTier, now + 2)
check(pick ~= nil and pick.Id == "D", "quick join picks from the same list")
local pickInvOnly = R.pickQuickJoin(summaries, { MyTier = 8, Stage = 1 }, stageTier, now + 2, { D = true, A = true })
check(pickInvOnly == nil, "invite-only room is never quick-joined")
local stale = R.filterList(summaries, { MyTier = 8 }, stageTier, now + 100)
check(#stale == 0, "stale rooms hidden")
local unknownArea = R.filterList({ R.summary(R.newParty("F", input(99, 8), 10002, 1, "Public", now)) }, { MyTier = 8 }, stageTier, now)
check(#unknownArea == 0, "unregistered area/stage is not listed")

-- 초대 권한과 수락 재검증
local invParty = R.newParty("I1", input(100, 8), 10001, 1, "InviteOnly", now)
R.addMember(invParty, input(101, 8), 5, now)
check(R.canInvite(invParty, 100), "leader invites in invite-only room")
local memberInv, memberInvReason = R.canInvite(invParty, 101)
check(not memberInv and memberInvReason == Reason.NotLeader, "member cannot invite in invite-only room")
R.setVisibility(invParty, 100, "Public")
check(R.canInvite(invParty, 101), "any member invites in public room")
local invite: RaidPartyRules.Invite = {
	Id = "inv",
	PartyId = "I1",
	FromUserId = 101,
	FromName = "U101",
	ToUserId = 200,
	AreaId = 10001,
	Stage = 1,
	CreatedAt = now,
	ExpiresAt = now + 120,
	Kind = "Ingame",
}
local vOk, _, vChanged = R.validateInvite(invParty, invite, 200, 8, 5, now + 1)
check(vOk and not vChanged, "valid invite accepted")
local wrongUser = R.validateInvite(invParty, invite, 201, 8, 5, now + 1)
check(not wrongUser, "invite for another user rejected")
local expired, expiredReason = R.validateInvite(invParty, invite, 200, 8, 5, now + 121)
check(not expired and expiredReason == Reason.InviteExpired, "expired invite rejected")
R.setVisibility(invParty, 100, "InviteOnly")
local revoked, revokedReason = R.validateInvite(invParty, invite, 200, 8, 5, now + 1)
check(not revoked and revokedReason == Reason.InviteRevoked, "member invite revoked when room becomes invite-only")
R.setVisibility(invParty, 100, "Public")
R.setDestination(invParty, 100, 10001, 2, 8)
local cOk, _, cChanged = R.validateInvite(invParty, invite, 200, 8, 8, now + 1)
check(cOk and cChanged, "destination change is flagged for reconfirm")
local tierFail, tierFailReason = R.validateInvite(invParty, invite, 200, 7, 8, now + 1)
check(not tierFail and tierFailReason == Reason.Tier, "tier rechecked on accept")
R.addMember(invParty, input(102, 8), 8, now)
R.addMember(invParty, input(103, 8), 8, now)
local fullInv, fullInvReason = R.validateInvite(invParty, invite, 200, 8, 8, now + 1)
check(not fullInv and fullInvReason == Reason.Full, "full room rejects invite accept (invite reserves nothing)")
local launch = table.clone(invite)
launch.ToUserId = 0
launch.FromUserId = 100
R.leave(invParty, 103, nil)
check(R.validateInvite(invParty, launch, 555, 8, 8, now + 1), "launch invite (Roblox) works for any recipient")
R.markDeparted(invParty, "M2", {}, now + 2)
local depInv, depInvReason = R.validateInvite(invParty, launch, 555, 8, 8, now + 3)
check(not depInv and depInvReason == Reason.Departed, "departed room rejects invite")
local missing, missingReason = R.validateInvite(nil, launch, 555, 8, 8, now + 3)
check(not missing and missingReason == Reason.NotFound, "missing room rejects invite")

-- 프로필 초대: 공개 파티의 같은 로비 비친구만 추가로 허용하고, 초대 전용 권한은 유지합니다.
local function profileFacts(overrides: { [string]: any }): RaidPartyRules.ProfileInviteFacts
	local facts: RaidPartyRules.ProfileInviteFacts = {
		IsSelf = false,
		OnThisServer = true,
		Departing = false,
		Presence = "Lobby",
		Relation = "None",
		FriendKnown = true,
		IsFriend = false,
		HasParty = true,
		CanSend = true,
		SendReason = nil,
		Visibility = "Public",
		Pending = false,
	}
	for key, value in overrides do
		(facts :: any)[key] = value
	end
	return facts
end

local hidden = R.profileInviteStatus(profileFacts({ IsSelf = true }))
check(hidden == "Hidden", "self profile hides the invite row")
check(R.profileInviteStatus(profileFacts({ Relation = "Mine" })) == "Member", "member of my party is not invitable")
check(R.profileInviteStatus(profileFacts({ Relation = "Other" })) == "OtherParty", "member of another party is not invitable")
check(select(2, R.profileInviteStatus(profileFacts({ Departing = true }))) == "Departing", "departing player is blocked")
check(select(2, R.profileInviteStatus(profileFacts({ OnThisServer = false }))) == "OtherLobby", "other lobby is blocked without a client flag")
check(select(2, R.profileInviteStatus(profileFacts({ Presence = "Unknown" }))) == "Unknown", "presence lookup failure stays retryable")
local createState, _, createPublic = R.profileInviteStatus(profileFacts({ HasParty = false, IsFriend = false }))
check(createState == "Create" and createPublic, "non-friend without a party must create a public party")
local friendCreate, _, friendPublic = R.profileInviteStatus(profileFacts({ HasParty = false, IsFriend = true }))
check(friendCreate == "Create" and not friendPublic, "friend without a party can create either visibility")
check(select(2, R.profileInviteStatus(profileFacts({ HasParty = false, FriendKnown = false }))) == "FriendCheck", "friend lookup failure is not a rejection")
check(R.profileInviteStatus(profileFacts({})) == "Invite", "public party can invite a same-lobby non-friend")
check(R.profileInviteStatus(profileFacts({ Pending = true, CanSend = false, SendReason = Reason.Full })) == "Sent", "pending invite stays sent")
check(select(2, R.profileInviteStatus(profileFacts({ CanSend = false, SendReason = Reason.Full }))) == Reason.Full, "full party blocks profile invite")
check(select(2, R.profileInviteStatus(profileFacts({ Visibility = "InviteOnly", CanSend = false, SendReason = Reason.NotLeader }))) == Reason.NotLeader, "invite-only member still cannot invite")
check(select(2, R.profileInviteStatus(profileFacts({ Visibility = "InviteOnly" }))) == "NotFriend", "invite-only leader cannot invite a non-friend")
check(R.profileInviteStatus(profileFacts({ Visibility = "InviteOnly", IsFriend = true })) == "Invite", "invite-only leader can invite a friend")
check(select(2, R.profileInviteStatus(profileFacts({ Visibility = "InviteOnly", FriendKnown = false }))) == "FriendCheck", "invite-only friend lookup failure is retryable")

local profileParty = R.newParty("IP", input(100, 8), 10001, 1, "Public", now)
local profileInvite: RaidPartyRules.Invite = {
	Id = "profile",
	PartyId = "IP",
	FromUserId = 100,
	FromName = "U100",
	ToUserId = 200,
	AreaId = 10001,
	Stage = 1,
	CreatedAt = now,
	ExpiresAt = now + 120,
	Kind = "Ingame",
	NonFriend = true,
}
local publicNonFriend = R.validateInvite(profileParty, profileInvite, 200, 8, 5, now + 1)
check(publicNonFriend, "public non-friend invite can be accepted")
R.setVisibility(profileParty, 100, "InviteOnly")
local unknownFriend, unknownFriendReason = R.validateInvite(profileParty, profileInvite, 200, 8, 5, now + 1, false, false)
check(not unknownFriend and unknownFriendReason == "FriendCheck", "accept retries when the friend check fails")
local revokedNonFriend, revokedNonFriendReason = R.validateInvite(profileParty, profileInvite, 200, 8, 5, now + 1, true, false)
check(not revokedNonFriend and revokedNonFriendReason == Reason.InviteRevoked, "non-friend invite dies when the party becomes invite-only")
local becameFriend = R.validateInvite(profileParty, profileInvite, 200, 8, 5, now + 1, true, true)
check(becameFriend, "invite-only accept still allows a friend")

local LOBBY_PLACE = 98623438739756
local GAME_PLACE = 71376658886423
check(R.onlineFriendInLobby({ VisitorId = 42, PlaceId = LOBBY_PLACE }, LOBBY_PLACE, LOBBY_PLACE) == 42, "online friend in the configured lobby")
check(R.onlineFriendInLobby({ VisitorId = 42, PlaceId = 111 }, LOBBY_PLACE, 111) == 42, "online friend in this place when the constant differs")
check(R.onlineFriendInLobby({ UserId = 7, PlaceId = LOBBY_PLACE }, LOBBY_PLACE, LOBBY_PLACE) == 7, "UserId is used when VisitorId is absent")
check(R.onlineFriendInLobby({ VisitorId = 42, PlaceId = 0 }, LOBBY_PLACE, LOBBY_PLACE) == nil, "blank place id is not a lobby friend")
check(R.onlineFriendInLobby({ VisitorId = 42, PlaceId = GAME_PLACE }, LOBBY_PLACE, LOBBY_PLACE) == nil, "game place friend is not a lobby candidate")
check(R.onlineFriendInLobby({ VisitorId = 0, PlaceId = LOBBY_PLACE }, LOBBY_PLACE, LOBBY_PLACE) == nil, "invalid friend user id is dropped")

local endedUpdate = { State = "Ended", Result = "Update" }
local endedVictory = { State = "Ended", Result = "Victory", StartedAt = 10 }
check(R.isUnstartedFailure(endedUpdate), "an update abort is an unstarted failure")
check(not R.isUnstartedFailure(endedVictory), "a finished victory is not an unstarted failure")
check(R.arrivalDecision("Departed", true, false, true) == "Restore", "a public lobby reconnect restores an unstarted party")
check(R.arrivalDecision("Departed", true, true, false) == "Restore", "the reserved lobby return still restores")
check(R.arrivalDecision("Departed", true, false, false) == "Remove", "a normal departed party does not restore from a public lobby")
check(R.arrivalDecision("Departed", false, false, true) == "Remove", "someone outside the roster is not added")
check(R.arrivalDecision("Waiting", true, false, true) == "Connect", "a restored party reconnects the next member")
check(R.arrivalDecision("Waiting", true, false, false) == "RejectTransfer", "a wrong lobby transfer does not join a normal return")

-- 방 제목: 글자 수, 기본 제목, 권한, 준비·정렬 유지, 구버전 방
local blank, blankMode = R.normalizeTitle(nil)
check(blank ~= nil and blank.Mode == "Default" and blankMode == nil, "missing title becomes the default")
local spaces = R.normalizeTitle("  \t\n  ")
check(spaces ~= nil and spaces.Mode == "Default", "blank title becomes the default")
local korean = R.normalizeTitle("  함께\n레이드해요!  ")
check(korean ~= nil and korean.Mode == "Custom" and korean.Text == "함께 레이드해요!", "Korean title is trimmed to one line and counted in characters")
local exact = R.normalizeTitle(string.rep("가", 30))
check(exact ~= nil and exact.Mode == "Custom" and utf8.len(exact.Text) == 30, "30 Korean characters are accepted")
local tooLong, tooLongReason = R.normalizeTitle(string.rep("가", 31))
check(tooLong == nil and tooLongReason == Reason.TitleTooLong, "31 characters are rejected without using byte length")
local huge, hugeReason = R.normalizeTitle(string.rep("a", 600))
check(huge == nil and hugeReason == Reason.BadValue, "an oversized title request is rejected")
local broken, brokenReason = R.normalizeTitle(string.char(255))
check(broken == nil and brokenReason == Reason.BadValue, "invalid UTF-8 is rejected")
local badType = R.normalizeTitle(12)
check(badType == nil, "a non-string title is rejected")
check(R.clipTitle(string.rep("가", 31)) == string.rep("가", 30), "clip keeps the first 30 characters after input ends")
local masked, maskedReason = R.acceptFilteredTitle("####")
check(masked == nil and maskedReason == Reason.TitleBlocked, "a fully masked title is rejected")
local partial, partialReason = R.acceptFilteredTitle("안녕#")
check(partial == "안녕#" and partialReason == nil, "a partly masked title is kept as filtered")
local filterFail = R.acceptFilteredTitle(nil)
check(filterFail == nil, "a failed filter does not become a title")

local titled = R.newParty("Title", input(1, 8), 10001, 1, "Public", now, "Custom", "같이 가자")
R.setReady(titled, 1, true)
local createdAt = titled.CreatedAt
local readyBefore = (R.findMember(titled, 1) :: any).Ready
local renamed, renameReason = R.setTitle(titled, 1, "Custom", "다른 제목", now + 1)
check(renamed and renameReason == nil and titled.CustomTitle == "다른 제목", "the leader can rename a waiting party")
check(titled.CreatedAt == createdAt and (R.findMember(titled, 1) :: any).Ready == readyBefore, "renaming keeps the created time and ready state")
check(titled.LastActivityAt == now and titled.TitleRevision == 1, "renaming does not count as activity")
local same = R.setTitle(titled, 1, "Custom", "다른 제목", now + 2)
check(not same and titled.TitleRevision == 1, "saving the same title does not write again")
local cooled, cooledReason = R.setTitle(titled, 1, "Custom", "세 번째", now + 2)
check(not cooled and cooledReason == "Cooldown", "a title change waits 10 seconds")
local later = R.setTitle(titled, 1, "Default", "", now + 12)
check(later and titled.TitleMode == "Default" and titled.CustomTitle == nil, "the leader can return to the default title")
R.addMember(titled, input(2, 8), 5, now + 13)
local memberDenied, memberReason = R.setTitle(titled, 2, "Custom", "내 제목", now + 20)
check(not memberDenied and memberReason == Reason.NotLeader and titled.TitleMode == "Default", "a member cannot rename the party")
R.transferLeadership(titled, 1, 2, 5)
local handed = R.setTitle(titled, 2, "Custom", "새 파티장", now + 23)
check(handed and titled.LeaderUserId == 2 and titled.CustomTitle == "새 파티장", "the new leader can rename after a transfer")
local oldDenied = R.setTitle(titled, 1, "Custom", "옛 파티장", now + 40)
check(not oldDenied and titled.CustomTitle == "새 파티장", "the previous leader cannot rename")
titled.State = "Departed"
local departedTitle, departedTitleReason = R.setTitle(titled, 2, "Custom", "출발", now + 50)
check(not departedTitle and departedTitleReason == Reason.Departed and titled.CustomTitle == "새 파티장", "a departed party keeps its title")

local legacyTitle = R.newParty("LegacyTitle", input(3, 8), 10001, 1, "Public", now)
legacyTitle.TitleMode = nil
legacyTitle.CustomTitle = nil
local legacyMode, legacyText = R.publicTitle(legacyTitle)
check(legacyMode == "Default" and legacyText == "" and R.summary(legacyTitle).TitleMode == "Default", "a party without a title field uses the default title")
local first = R.newParty("First", input(5, 8), 10001, 1, "Public", now - 5)
local second = R.newParty("Second", input(6, 8), 10001, 1, "Public", now)
R.setTitle(second, 6, "Custom", "나중 방", now + 1)
local order = R.filterList({ R.summary(second), R.summary(first) }, { MyTier = 8 }, stageTier, now + 1)
check(#order == 2 and order[1].Id == "First" and order[2].Id == "Second", "a title change does not move the room up the list")
check(order[2].TitleMode == "Custom" and order[2].CustomTitle == "나중 방" and order[2].TitleReviewed == true, "the list summary carries the filtered title")

local function titleFilterCases()
	local reviewed = R.newParty("Reviewed", input(1, 8), 10001, 1, "Public", now, "Custom", "필터결과")
	local reviewedMode, reviewedText = R.publicTitle(reviewed)
	check(reviewed.TitleReviewed == true and reviewedMode == "Custom" and reviewedText == "필터결과", "a title stored for a new party is marked reviewed")

	local stale = R.newParty("Stale", input(1, 8), 10001, 1, "Public", now)
	stale.TitleMode = "Custom"
	stale.CustomTitle = "원문"
	stale.TitleReviewed = nil
	local staleMode, staleText = R.publicTitle(stale)
	local staleSummary = R.summary(stale)
	check(staleMode == "Default" and staleText == "" and staleSummary.CustomTitle == nil, "an unreviewed custom title is not shared")
	local concealed = { TitleMode = "Custom", CustomTitle = "원문" }
	check(R.concealUnreviewedTitle(concealed) and concealed.CustomTitle == nil and concealed.TitleMode == "Default", "a list row drops an unreviewed title")
	local kept = { TitleMode = "Custom", CustomTitle = "안녕#", TitleReviewed = true }
	check(not R.concealUnreviewedTitle(kept) and kept.CustomTitle == "안녕#", "a reviewed partial mask stays on the list")
	local scrubbed = R.normalize(stale, now)
	check(scrubbed and stale.CustomTitle == nil and stale.TitleMode == "Default" and stale.TitleNeedsReview == true, "normalize removes an unreviewed title")
	local saved = R.setTitle(stale, 1, "Custom", "새 제목", now + 1)
	check(saved and stale.TitleReviewed == true and stale.TitleNeedsReview == nil and stale.CustomTitle == "새 제목", "the leader saves a new title after the old one is removed")
	stale.State = "Departed"
	local blockedSave = R.setTitle(stale, 1, "Custom", "출발후", now + 20)
	check(not blockedSave and stale.CustomTitle == "새 제목", "a title is not saved after the party departs")

	local calls = 0
	local mode, text, reason, changed = R.resolveTitle("욕설", function(value)
		calls += 1
		check(value == "욕설", "the filter receives the normalized custom title")
		return true, "욕##"
	end)
	check(calls == 1 and mode == "Custom" and text == "욕##" and reason == nil and changed == true, "only the filter result is returned")
	local failMode, failText, failReason = R.resolveTitle("욕설", function()
		return false, "욕설"
	end)
	check(failMode == nil and failText == nil and failReason == Reason.FilterFailed, "a failed filter does not return the original")
	local missingMode, missingText = R.resolveTitle("욕설", function()
		return true, nil
	end)
	check(missingMode == nil and missingText == nil, "a missing broadcast string does not return the original")
	local blockedMode, blockedText, blockedReason = R.resolveTitle("욕설", function()
		return true, "####"
	end)
	check(blockedMode == nil and blockedText == nil and blockedReason == Reason.TitleBlocked, "a fully masked broadcast result is rejected")
	local filterCalls = 0
	local defaultMode, defaultText = R.resolveTitle("  \n  ", function()
		filterCalls += 1
		return true, "우회"
	end)
	check(defaultMode == "Default" and defaultText == "" and filterCalls == 0, "a blank title does not call the filter")
	local _, sameText, _, sameChanged = R.resolveTitle("안녕", function()
		return true, "안녕"
	end)
	check(sameText == "안녕" and sameChanged == false, "an unchanged broadcast result is kept as returned")
	local bypassCalls = 0
	R.resolveTitle("욕설", function()
		bypassCalls += 1
		return true, "가림"
	end)
	check(bypassCalls == 1, "a custom title always goes through the filter")
end
titleFilterCases()

print(`raid-party-rules: {passed} passed, {failures} failed`)
if failures > 0 then
	error("raid-party-rules test failed")
end
