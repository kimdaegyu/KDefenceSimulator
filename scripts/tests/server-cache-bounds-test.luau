-- Prepended with BoundedCache, DepartureLedger, OpenRecordTracker and RequestGate (returns and requires removed).
-- 서버 캐시·입력 제한이 유한한 크기로 돌아오는지 시간 주입으로 검증합니다.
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

local clock = 0
local function now(): number
	return clock
end

-- RaidPartyService.ACTIONS 와 같은 허용 목록
local ACTIONS: { [string]: number } = {
	GetState = 0.3, List = 1.5, QuickPick = 1.5, Create = 0.3, Join = 0.3, Leave = 0.3, Ready = 0.3,
	SetDestination = 0.3, SetVisibility = 0.3, SetTitle = 0.3, TransferLeadership = 0.3, Depart = 0.3, InviteCandidates = 3, Invite = 0.8,
	ProfileInviteStatus = 0, ProfileInvite = 0.8, LaunchCode = 2, InviteAnswer = 0.3, RetryMatch = 0.3, DismissTicket = 0.3,
}
local allowedCount = 0
for _ in ACTIONS do
	allowedCount += 1
end

-- 6) 미지원 액션 10,000개와 정상 액션을 섞어도 키 수는 허용 액션 수 이하, 전체 한도 동작 ---------
do
	local gate = RequestGate.new({ Actions = ACTIONS, Capacity = 20, RefillPerSecond = 4, MaxActionLength = 32, Clock = now })
	local user = {}
	local rateLimited = 0
	local badValue = 0
	local normalOk = 0
	for i = 1, 10000 do
		clock += 0.01
		local action: any = `Fake{i}`
		if i % 7 == 0 then
			action = string.rep("x", 100)
		elseif i % 11 == 0 then
			action = 12345
		end
		local ok, why = gate:check(user, action)
		if why == "RateLimited" then
			rateLimited += 1
		elseif why == "BadValue" then
			badValue += 1
		end
		check(not ok or ACTIONS[action] ~= nil, "unsupported action never passes")
		if i % 50 == 0 then
			local passedNormal = gate:check(user, "List")
			if passedNormal then
				normalOk += 1
			end
		end
	end
	check(gate:keyCount(user) <= allowedCount, `cooldown keys stay within the allowlist ({gate:keyCount(user)})`)
	check(gate:keyCount(user) <= 1, "only the allowed action used got a key")
	check(rateLimited > 0, "total request limit rejects the flood")
	check(badValue > 0, "bad values are rejected")
	check(gate:userCount() == 1, "one user state")
	gate:forget(user)
	check(gate:userCount() == 0 and gate:keyCount(user) == 0, "forget clears the user")

	-- 정상 흐름(목록 자동 갱신·초대·준비·출발·재접속)은 막지 않음
	local normal = RequestGate.new({ Actions = ACTIONS, Capacity = 20, RefillPerSecond = 4, MaxActionLength = 32, Clock = now })
	local u = {}
	local blocked = 0
	local function send(action: string)
		local ok, why = normal:check(u, action)
		if not ok and why == "RateLimited" then
			blocked += 1
		end
	end
	send("GetState")
	send("RetryMatch")
	for second = 1, 120 do
		clock += 1
		if second % 6 == 0 then
			send("List")
		end
		if second % 10 == 0 then
			send("InviteCandidates")
			send("Invite")
		end
		if second % 3 == 0 then
			send("ProfileInviteStatus")
			send("Ready")
		end
		if second == 60 then
			send("Create")
			send("SetDestination")
			send("SetVisibility")
		end
		if second == 119 then
			send("Depart")
		end
	end
	check(blocked == 0, "normal list/invite/ready/depart/reconnect flow is never rate limited")
end

-- 5) 가입·해산·출발 1,000회 반복 뒤 캐시가 기준 크기로 돌아오고 진행 중 작업은 유지 ------------
do
	clock = 0
	local localMembers: { [string]: boolean } = {}
	local ledger = DepartureLedger.new({ Clock = now, DoneSeconds = 35 * 60, JobTimeoutSeconds = 60, MaxDone = 512 })
	local cache = BoundedCache.new({
		Ttl = 30,
		MaxEntries = 128,
		Clock = now,
		IsPinned = function(id: string): boolean
			return localMembers[id] == true or ledger:inProgress(id)
		end,
	})
	-- 계속 살아 있는 대기 파티 5개와, 오래 걸리는 출발 작업 1개
	for i = 1, 5 do
		localMembers[`Live{i}`] = true
		cache:set(`Live{i}`, { State = "Waiting" })
	end
	local longToken = ledger:begin("Slow", "MS")
	cache:set("Slow", { State = "Departed" })
	check(longToken ~= nil, "long departure job starts")

	local duplicates = 0
	local executed = 0
	for i = 1, 1000 do
		clock += 0.02
		local id = `P{i}`
		localMembers[id] = true
		cache:set(id, { State = "Waiting" })
		if i % 3 == 0 then
			local matchId = `M{i}`
			local token = ledger:begin(id, matchId)
			if token ~= nil then
				executed += 1
				localMembers[id] = nil
				ledger:finish(id, matchId, token, true)
			end
			-- 같은 출발 알림이 다시 와도 재실행하지 않음
			if ledger:begin(id, matchId) ~= nil then
				duplicates += 1
			end
		else
			localMembers[id] = nil
			cache:remove(id)
		end
		check(cache:peek("Slow") ~= nil, "cap never evicts an in-progress departure")
	end
	check(executed == 333 and duplicates == 0, "each departure ran exactly once")
	check(cache:count() <= 128 + 6, `lookup cache stays bounded during churn ({cache:count()})`)
	for i = 1, 5 do
		check(cache:peek(`Live{i}`) ~= nil, `active party Live{i} survives the cap`)
	end

	-- 캐시 유예(30초) 뒤: 활성 파티와 진행 중 작업만 남음
	clock += 31
	cache:sweep()
	ledger:sweep()
	check(cache:count() == 6, `cache returns to active baseline after grace ({cache:count()})`)
	check(ledger:inProgress("Slow"), "in-progress job is kept within its timeout")
	local jobs, done = ledger:counts()
	check(jobs == 1 and done == 333, "completed records remain only for the ticket window")

	-- 완료 기록 유효기간 뒤 0 으로, 시간 초과 작업도 정리되고 늦은 완료는 무시
	clock += 35 * 60
	ledger:sweep()
	jobs, done = ledger:counts()
	check(jobs == 0 and done == 0, "ledger returns to zero after the ticket window")
	check(not ledger:finish("Slow", "MS", longToken :: number, true), "late completion with an old token is ignored")
	jobs, done = ledger:counts()
	check(done == 0, "late completion does not add a record")
	localMembers = {}
	clock += 31
	cache:sweep()
	check(cache:count() == 0, "cache is empty once nothing is active")

	-- 완료 기록 상한
	local capped = DepartureLedger.new({ Clock = now, DoneSeconds = 1e9, JobTimeoutSeconds = 60, MaxDone = 16 })
	for i = 1, 100 do
		local token = capped:begin(`C{i}`, "M")
		capped:finish(`C{i}`, "M", token :: number, true)
	end
	local _, cappedDone = capped:counts()
	check(cappedDone == 16, "done records are capped")

	-- 실패한 출발은 다시 시작할 수 있음
	local retry = DepartureLedger.new({ Clock = now, DoneSeconds = 60, JobTimeoutSeconds = 60, MaxDone = 16 })
	local first = retry:begin("R", "M")
	retry:finish("R", "M", first :: number, false)
	check(retry:begin("R", "M") ~= nil, "failed departure can be retried")
end

-- 8) 정상 nil 조회 뒤 저장소 오류가 나도 이전 파티가 부활하지 않음 / fallback 30초 제한 ----------
do
	clock = 0
	local cache = BoundedCache.new({ Ttl = 30, MaxEntries = 128, Clock = now })
	cache:observe("A", true, { Id = "A" }, 0)
	clock += 5
	check(cache:observe("A", false, nil, 30) ~= nil, "store error shows the recent cache for display")
	cache:observe("A", true, nil, 0)
	clock += 1
	check(cache:observe("A", false, nil, 30) == nil, "after a NotFound read, an error does not revive the party")
	cache:observe("B", true, { Id = "B" }, 0)
	clock += 31
	check(cache:observe("B", false, nil, 30) == nil, "fallback older than 30s is not used")
end

-- 7) 반복 입퇴장·로드 도중 퇴장·늦은 응답 뒤 openRecords 가 남지 않음 ----------------------------
do
	clock = 0
	local tracker = OpenRecordTracker.new(now)
	for i = 1, 1000 do
		local player = {}
		local token = tracker:begin(player)
		clock += 0.1
		if i % 4 == 0 then
			-- 로드 도중 퇴장 후 늦은 성공 응답
			tracker:leave(player)
			check(not tracker:finish(player, token, "Opened", ""), "late open after leave is ignored")
			check(tracker:get(player) == nil, "late open does not recreate the record")
		elseif i % 4 == 1 then
			tracker:finish(player, token, "Failed", "Store")
			check(tracker:get(player) ~= nil and (tracker:get(player) :: any).Status == "Failed", "failed open is visible while connected")
			tracker:leave(player)
		else
			tracker:finish(player, token, "Opened", "")
			-- 재진입: 같은 결과를 두 번 끝내도 상태가 바뀌지 않음
			check(not tracker:finish(player, token, "Failed", "x"), "finish is not re-entrant")
			tracker:leave(player)
		end
	end
	check(tracker:count() == 0, "no open records remain after 1000 join/leave cycles")
	check(tracker:ignored() >= 250, "late results were counted as ignored")

	-- 같은 키로 다시 열면 이전 세대 결과는 무시
	local p = {}
	local old = tracker:begin(p)
	local new = tracker:begin(p)
	check(not tracker:finish(p, old, "Opened", ""), "older generation result is ignored")
	check(tracker:finish(p, new, "Opened", ""), "current generation result applies")
	tracker:leave(p)
	check(tracker:count() == 0, "tracker empty again")
end

print(`server-cache-bounds: {passed} passed, {failures} failed`)
if failures > 0 then
	error(`{failures} failure(s)`)
end
