-- Prepend RaidPartyRules.luau with its final `return RaidPartyRules` removed.
-- 대기 파티 만료·물리 TTL·Members 조건부 처리·목록 생존을 시간 주입으로 검증합니다.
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
local Config = R.Config
local Reason = R.Reason
local IDLE = Config.WaitingIdleSeconds
local MAX = Config.WaitingMaxAgeSeconds

local function input(userId: number): RaidPartyRules.MemberInput
	return { UserId = userId, Name = `u{userId}`, DisplayName = `U{userId}`, TowerTier = 10, DeckReady = true }
end

local function deepCopy(value: any): any
	if typeof(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, inner in value do
		copy[key] = deepCopy(inner)
	end
	return copy
end

-- MemoryStore HashMap 흉내: transform 은 저장값 사본으로 불리고, nil 을 돌려주면 쓰지 않습니다.
-- interleave 가 있으면 첫 transform 결과를 버리고(다른 서버가 먼저 씀) 최신 값으로 다시 부릅니다.
type Store = { Value: any, Writes: number, Ttl: number, WrittenAt: number }

local function newStore(party: any, now: number): Store
	return { Value = deepCopy(party), Writes = 1, Ttl = R.storageTtl(party, now), WrittenAt = now }
end

local function update(store: Store, now: number, mutate: (any) -> (boolean, string?, ...string?), interleave: ((Store) -> ())?): RaidPartyRules.Outcome?
	local function run(): (any, RaidPartyRules.Outcome?)
		local party = deepCopy(store.Value)
		if party == nil then
			return nil, nil
		end
		-- 멤버 연결 생존(SeenAt)만 유지합니다. 목록 생존(AliveAt)과 활동 시각은 건드리지 않습니다.
		for _, member in party.Members do
			if member.Connected then
				member.SeenAt = now
			end
		end
		local outcome = R.transact(party, now, mutate)
		return if outcome.Write then party else nil, outcome
	end
	local candidate, outcome = run()
	if interleave ~= nil then
		interleave(store)
		candidate, outcome = run()
	end
	if candidate ~= nil then
		store.Value = candidate
		store.Writes += 1
		store.Ttl = R.storageTtl(candidate, now)
		store.WrittenAt = now
	end
	return outcome
end

local function heartbeat(userIds: { number }, now: number): (any) -> (boolean, string?, ...string?)
	return function(party: any)
		if party.State ~= R.State.Waiting then
			return false, nil
		end
		R.heartbeat(party, userIds, now)
		return true, nil, "Quiet"
	end
end

local function readyActivity(userId: number, ready: boolean): (any) -> (boolean, string?, ...string?)
	return function(party: any)
		local member = R.findMember(party, userId)
		local was = member ~= nil and member.Ready
		local ok, why = R.setReady(party, userId, ready)
		return ok, why, if ok and was ~= ready then "Activity" else nil
	end
end

local T0 = 100000

-- 1) 15분 경계와 24시간 하트비트만 있는 파티 ------------------------------------
do
	local store = newStore(R.newParty("A", input(1), 10001, 1, "Public", T0), T0)
	local closedAt: number? = nil
	local writesAtClose = 0
	local t = T0
	while t <= T0 + 24 * 3600 do
		t += Config.HeartbeatSeconds
		update(store, t, heartbeat({ 1 }, t))
		if closedAt == nil and store.Value.State == R.State.Closed then
			closedAt = t
			writesAtClose = store.Writes
		end
	end
	check(closedAt ~= nil, "heartbeat-only party closes")
	check(closedAt ~= nil and closedAt >= T0 + IDLE and closedAt < T0 + IDLE + Config.HeartbeatSeconds, "heartbeat-only party closes at the 15 minute boundary")
	check(store.Value.CloseReason == R.CloseReason.IdleExpired, "heartbeat-only close reason is IdleExpired")
	check(store.Writes == writesAtClose, "heartbeats after close do not write (24h)")
	check(store.Value.State == R.State.Closed and #store.Value.Members == 0, "24h of heartbeats do not revive the party")
	check(store.Value.LastActivityAt == T0, "heartbeat never moves LastActivityAt")

	local edge = R.newParty("B", input(1), 10001, 1, "Public", T0)
	check(not R.isExpired(edge, T0 + IDLE - 1), "not expired one second before 15 minutes")
	check(R.isExpired(edge, T0 + IDLE), "expired exactly at 15 minutes (now >= expiresAt)")
end

-- 2) 활동만 유휴 만료를 늘리고, 비활동은 늘리지 않으며, 60분 상한은 늘어나지 않음 -------
do
	local store = newStore(R.newParty("A", input(1), 10001, 1, "Public", T0), T0)
	update(store, T0 + 1, function(party: any)
		return R.addMember(party, input(2), 1, T0 + 1), nil, "Activity"
	end)
	local base = R.expiryOf(store.Value)
	check(base == T0 + 1 + IDLE, "join is activity")

	-- 같은 값 준비(이미 false), 프로필 자동 동기화, 끊김 표시는 활동이 아님
	update(store, T0 + 300, readyActivity(2, false))
	update(store, T0 + 310, function(party: any)
		return R.updateMemberProfile(party, 2, 11, true, false), nil
	end)
	update(store, T0 + 320, function(party: any)
		return R.markDisconnected(party, 2, T0 + 320), nil
	end)
	update(store, T0 + 321, function(party: any)
		return R.markConnected(party, 2, T0 + 321), nil
	end)
	check(R.expiryOf(store.Value) == base, "same-value ready, profile sync and reconnect do not extend")

	-- 거절된 요청도 활동이 아님
	update(store, T0 + 330, function(party: any)
		return R.setVisibility(party, 2, "InviteOnly")
	end)
	check(R.expiryOf(store.Value) == base, "rejected request does not extend")

	update(store, T0 + 600, readyActivity(2, true))
	check(R.expiryOf(store.Value) == T0 + 600 + IDLE, "ready change extends idle expiry")

	-- 10분마다 활동해도 60분 상한에서 해산(준비 true 상태에서 시작하므로 false 부터 번갈아 바꿈)
	local t = T0 + 600
	local toggle = true
	while store.Value.State == R.State.Waiting and t < T0 + 3 * 3600 do
		t += 600
		toggle = not toggle
		update(store, t, readyActivity(2, toggle))
	end
	check(store.Value.State == R.State.Closed and store.Value.CloseReason == R.CloseReason.MaxAgeExpired, "max age closes an active party")
	check(t == T0 + MAX, "max age is not extended by activity")
	check(store.Value.MaxWaitingExpiresAt == T0 + MAX, "max expiry stays fixed at creation")

	-- 동시 도달은 MaxAgeExpired 우선
	local tie = R.newParty("T", input(1), 10001, 1, "Public", T0)
	tie.LastActivityAt = T0 + MAX - IDLE
	local at, why = R.expiryOf(tie)
	check(at == T0 + MAX and why == R.CloseReason.MaxAgeExpired, "idle and max tie resolves to MaxAgeExpired")
	local expired = R.expireIfDue(tie, T0 + MAX)
	check(expired and tie.CloseReason == R.CloseReason.MaxAgeExpired, "tie closes with MaxAgeExpired")
end

-- 3) 만료 vs 참가·출발 경합, transform 재시도, 거절 요청의 만료 저장 ---------------------
do
	local store = newStore(R.newParty("A", input(1), 10001, 1, "Public", T0), T0)
	local joined = update(store, T0 + IDLE, function(party: any)
		return R.addMember(party, input(2), 1, T0 + IDLE), nil, "Activity"
	end)
	check(joined ~= nil and not joined.Ok and joined.Reason == Reason.Expired, "join at expiry is rejected as Expired")
	check(store.Value.State == R.State.Closed and #store.Value.Members == 0, "expiry won the race: one result only")
	check(joined ~= nil and joined.Write and joined.Expired, "rejected join still persists the expiry")
	check(joined ~= nil and #joined.Removed == 1 and joined.Removed[1] == 1, "expiry reports members for Members cleanup")
	check(store.Value.ClosedMembers ~= nil and store.Value.ClosedMembers[1] == 1, "tombstone keeps closed members for other servers")

	-- 1초 전 참가는 성공하고 유휴 만료를 늦춤
	local early = newStore(R.newParty("B", input(1), 10001, 1, "Public", T0), T0)
	local ok = update(early, T0 + IDLE - 1, function(party: any)
		return R.addMember(party, input(2), 1, T0 + IDLE - 1), nil, "Activity"
	end)
	check(ok ~= nil and ok.Ok and early.Value.State == R.State.Waiting, "join one second before expiry succeeds")
	check(R.expiryOf(early.Value) == T0 + 2 * IDLE - 1, "that join extends idle expiry")

	-- 출발 요청이 만료와 겹치면 출발하지 않고 Closed 가 저장됨
	local departStore = newStore(R.newParty("C", input(1), 10001, 1, "Public", T0), T0)
	local departed = update(departStore, T0 + IDLE + 5, function(party: any)
		local canGo, why, roster = R.canDepart(party, 1, 1)
		if not canGo then
			return false, why
		end
		R.markDeparted(party, "M1", roster, T0 + IDLE + 5)
		return true, nil
	end)
	check(departed ~= nil and not departed.Ok and departStore.Value.State == R.State.Closed, "depart after expiry is rejected and expiry persisted")
	check(departStore.Value.MatchId == "", "expired party never gets a match")

	-- transform 재시도: 다른 서버의 활동이 먼저 저장되면 최신 값으로 다시 판단(부작용 없음)
	local retry = newStore(R.newParty("D", input(1), 10001, 1, "Public", T0), T0)
	local calls = 0
	local outcome = update(retry, T0 + IDLE + 1, function(party: any)
		calls += 1
		return R.addMember(party, input(3), 1, T0 + IDLE + 1), nil, "Activity"
	end, function(current: Store)
		-- 만료 직전에 다른 서버가 준비 변경(활동)을 저장
		local other = deepCopy(current.Value)
		for _, member in other.Members do
			member.SeenAt = T0 + IDLE - 2
		end
		R.transact(other, T0 + IDLE - 2, function(party: any)
			return R.addMember(party, input(2), 1, T0 + IDLE - 2), nil, "Activity"
		end)
		current.Value = other
	end)
	check(outcome ~= nil and outcome.Ok, "retry sees the other server's activity and joins")
	check(calls == 1, "mutate is skipped on the expired first attempt and runs once on retry")
	check(retry.Value.State == R.State.Waiting and #retry.Value.Members == 3, "retry result has exactly one join applied")

	-- 경고 중복 방지 키: 하트비트는 만료 시각을 바꾸지 않고, 활동만 바꿈
	local warn = newStore(R.newParty("W", input(1), 10001, 1, "Public", T0), T0)
	local before = R.expiryOf(warn.Value)
	update(warn, T0 + IDLE - 50, heartbeat({ 1 }, T0 + IDLE - 50))
	update(warn, T0 + IDLE - 42, heartbeat({ 1 }, T0 + IDLE - 42))
	check(R.expiryOf(warn.Value) == before, "warning key (party, expiresAt) stays stable across heartbeats/servers")
	update(warn, T0 + IDLE - 30, function(party: any)
		local same = party.Visibility == "InviteOnly"
		local ok2, why = R.setVisibility(party, 1, "InviteOnly")
		return ok2, why, if ok2 and not same then "Activity" else nil
	end)
	check(R.expiryOf(warn.Value) == T0 + IDLE - 30 + IDLE, "activity moves the expiry so the old warning is cleared")
end

-- 4) Active raid parties also have a non-renewable absolute lifetime.
do
	local store = newStore(R.newParty("A", input(1), 10001, 1, "Public", T0), T0)
	update(store, T0 + 100, function(party: any)
		local canGo, why, roster = R.canDepart(party, 1, 1)
		if not canGo then
			return false, why
		end
		R.markDeparted(party, "M1", roster, T0 + 100)
		return true, nil
	end)
	check(store.Value.State == R.State.Departed, "departs before expiry")
	local writes = store.Writes
	check(R.storageTtl(store.Value, T0 + 100) == MAX + Config.StoreGraceSeconds - 100, "departed TTL is capped at creation")
	local late = update(store, T0 + 2 * MAX, heartbeat({ 1 }, T0 + 2 * MAX))
	check(late ~= nil and late.Expired and store.Value.State == R.State.Closed, "departed party expires at absolute limit")
	check(store.Writes == writes + 1, "expiry writes a tombstone")
	check(R.rosterHas(store.Value.Roster, 1) ~= nil and store.Value.MatchId == "M1", "roster and match stay for tickets")
	check(R.storageTtl(store.Value, T0 + 2 * MAX) == Config.ClosedKeepSeconds, "closed party has short tombstone TTL")
	check(not R.ensureExpiry(store.Value), "departed party is not backfilled")
end

-- 레거시 파티 일회성 보정 ------------------------------------------------------------
do
	local legacy: any = R.newParty("L", input(1), 10001, 1, "Public", T0)
	legacy.LastActivityAt = nil
	legacy.MaxWaitingExpiresAt = nil
	legacy.AliveAt = nil
	legacy.ExpiryVersion = nil
	legacy.UpdatedAt = T0 + 300
	check(R.ensureExpiry(legacy), "legacy waiting party is backfilled once")
	check(legacy.LastActivityAt == T0 + 300 and legacy.MaxWaitingExpiresAt == T0 + MAX, "backfill uses UpdatedAt and CreatedAt")
	legacy.UpdatedAt = T0 + 900
	check(not R.ensureExpiry(legacy) and legacy.LastActivityAt == T0 + 300, "backfill does not reinitialize on later access")

	local old: any = R.newParty("O", input(1), 10001, 1, "Public", T0)
	old.LastActivityAt = nil
	old.MaxWaitingExpiresAt = nil
	old.ExpiryVersion = nil
	-- 최근 변경이 있었어도 생성 시각 기준 상한이 먼저 옵니다.
	old.UpdatedAt = T0 + MAX - 100
	local store = newStore(old, T0)
	local outcome = update(store, T0 + MAX + 10, heartbeat({ 1 }, T0 + MAX + 10))
	check(outcome ~= nil and outcome.Expired and store.Value.CloseReason == R.CloseReason.MaxAgeExpired, "legacy party older than max age closes on first access")
end

-- 물리 TTL: 대기 파티는 최대 수명 + 여유, 해산 기록은 ClosedAt 고정 -------------------
do
	local store = newStore(R.newParty("A", input(1), 10001, 1, "Public", T0), T0)
	check(store.Ttl == MAX + Config.StoreGraceSeconds, "new party TTL is max age + grace")
	update(store, T0 + 600, heartbeat({ 1 }, T0 + 600))
	check(store.WrittenAt + store.Ttl == T0 + MAX + Config.StoreGraceSeconds, "heartbeat write keeps the same absolute physical expiry")
	update(store, T0 + IDLE, heartbeat({ 1 }, T0 + IDLE))
	check(store.Value.State == R.State.Closed and store.Ttl == Config.ClosedKeepSeconds, "closing writes a short tombstone")
	local writes = store.Writes
	for i = 1, 20 do
		update(store, T0 + IDLE + i, readyActivity(1, true))
	end
	check(store.Writes == writes, "repeated requests on a tombstone do not rewrite it")
	check(R.storageTtl(store.Value, T0 + IDLE + 50) == Config.ClosedKeepSeconds - 50, "tombstone expiry is fixed from ClosedAt")
	check(R.storageTtl(store.Value, T0 + IDLE + 10 * Config.ClosedKeepSeconds) == 1, "tombstone TTL is floored, never extended")
end

-- 8) Members 조건부 처리: 이전 정리가 새 파티 점유를 지우지 않음 -------------------------
do
	local member: any = nil
	local value, holder = R.memberClaim(member, "A", nil)
	member = value
	check(R.memberHolder(member) == "A" and holder == nil, "claim empty member key")
	-- A 해산 후 새 파티 B 로 대체 점유
	value, holder = R.memberClaim(member, "B", "A")
	member = value
	check(R.memberHolder(member) == "B", "replace A with B when A is invalid")
	-- 늦게 도착한 A 정리
	check(R.memberRelease(member, "A") == nil, "late release of A does not touch B membership")
	check(R.memberRetain(member, "A") == nil, "retain for A does not overwrite B")
	value, holder = R.memberClaim(member, "C", nil)
	check(value == nil and holder == "B", "claim for C is refused while B holds")
	local released = R.memberRelease(member, "B")
	check(released ~= nil and R.memberHolder(released) == nil, "release of the holder empties the key")
end

-- 9) 최대 수명을 2시간 넘게 설정해도 Members 와 Parties 수명이 일치 -----------------------
do
	local saved = Config.WaitingMaxAgeSeconds
	Config.WaitingMaxAgeSeconds = 3 * 3600
	local store = newStore(R.newParty("A", input(1), 10001, 1, "Public", T0), T0)
	local partyEnd = store.WrittenAt + store.Ttl
	-- 10분 뒤 참가한 멤버의 Members TTL 은 같은 함수로 계산
	local joinAt = T0 + 600
	update(store, joinAt, function(party: any)
		return R.addMember(party, input(2), 1, joinAt), nil, "Activity"
	end)
	local memberEnd = joinAt + R.storageTtl(store.Value, joinAt)
	check(memberEnd == partyEnd, "Members lease ends together with the party key")
	local t = joinAt
	local toggle = false
	while store.Value.State == R.State.Waiting and t < T0 + 10 * 3600 do
		t += 600
		toggle = not toggle
		update(store, t, readyActivity(2, toggle))
		if store.Value.State == R.State.Waiting then
			check(memberEnd > t and store.WrittenAt + store.Ttl > t, `Members and Parties outlive a valid party at {t - T0}`)
		end
	end
	check(t == T0 + 3 * 3600 and store.Value.CloseReason == R.CloseReason.MaxAgeExpired, "configured 3h max age is honored")
	Config.WaitingMaxAgeSeconds = saved
end

-- 10) 하트비트만 있는 유효 파티는 45초 뒤에도 목록에 있고, 논리 만료 뒤에는 빠짐 ---------
do
	local store = newStore(R.newParty("A", input(1), 10001, 1, "Public", T0), T0)
	local t = T0
	while t < T0 + 120 do
		t += Config.HeartbeatSeconds
		update(store, t, heartbeat({ 1 }, t))
	end
	check(R.isListable(R.summary(store.Value), t + 1), "heartbeat-only valid party stays listed past 45s")
	local stale = R.newParty("S", input(1), 10001, 1, "Public", T0)
	check(not R.isListable(R.summary(stale), T0 + Config.ListStaleSeconds + 1), "party without heartbeat drops from the list")
	local lastSummary = R.summary(store.Value)
	while t < T0 + IDLE + 60 do
		t += Config.HeartbeatSeconds
		if store.Value.State == R.State.Waiting then
			lastSummary = R.summary(store.Value)
		end
		update(store, t, heartbeat({ 1 }, t))
	end
	check(not R.isListable(lastSummary, T0 + IDLE), "an index entry is hidden once its logical expiry passes")
	check(store.Value.State == R.State.Closed, "heartbeat-only party closed after logical expiry")
end

-- 초대 수락 재검증도 만료를 확인 -----------------------------------------------------
do
	local party = R.newParty("A", input(1), 10001, 1, "Public", T0)
	local invite: RaidPartyRules.Invite = {
		Id = "I", PartyId = "A", FromUserId = 1, FromName = "U1", ToUserId = 2,
		AreaId = 10001, Stage = 1, CreatedAt = T0, ExpiresAt = T0 + IDLE + 100, Kind = "Ingame",
	}
	local ok, why = R.validateInvite(party, invite, 2, 10, 1, T0 + IDLE)
	check(not ok and why == Reason.Expired, "invite accept to an expired party is rejected")
end

print(`raid-party-expiry: {passed} passed, {failures} failed`)
if failures > 0 then
	error(`{failures} failure(s)`)
end
