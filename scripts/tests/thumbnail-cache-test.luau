-- Prepended with BoundedCache and ThumbnailCache (returns and requires removed).
-- 얼굴 썸네일 캐시의 개수 상한·실패 재시도·조회 병합·동시 조회 제한·destroy 후 늦은 응답 차단을 검증합니다.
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

-- spawn 을 큐로 받아 테스트가 원하는 때 실행합니다(늦은 응답 재현).
local pending: { () -> () } = {}
local function spawnLater(fn: () -> ())
	table.insert(pending, fn)
end
local function runPending()
	local batch = pending
	pending = {}
	for _, fn in batch do
		fn()
	end
end

local fetchCalls: { [number]: number } = {}
local failUsers: { [number]: boolean } = {}
local function fetch(userId: number): string?
	fetchCalls[userId] = (fetchCalls[userId] or 0) + 1
	if failUsers[userId] then
		return nil
	end
	return `img://{userId}`
end

local cache = ThumbnailCache.new({
	Fetch = fetch,
	Clock = now,
	Spawn = spawnLater,
	Ttl = 600,
	FailTtl = 30,
	MaxEntries = 128,
	MaxConcurrent = 4,
	MaxQueue = 64,
})

-- 조회 병합: 같은 유저 3번 요청 → 조회 1번, 콜백 3번
local got = {}
for i = 1, 3 do
	cache:request(1, function(content: string?)
		table.insert(got, content)
	end)
end
runPending()
check(fetchCalls[1] == 1, "same user requests are coalesced into one fetch")
check(#got == 3 and got[1] == "img://1", "every waiter gets the result")
check(cache:get(1) == "img://1", "success is cached")

-- 동시 조회 제한
for userId = 100, 109 do
	cache:request(userId, function() end)
end
check(#pending == 4, `at most 4 concurrent fetches start ({#pending})`)
check(cache:stats().Queued == 6, "the rest wait in the queue")
while #pending > 0 do
	runPending()
end
check(cache:stats().Active == 0 and cache:stats().InFlight == 0 and cache:stats().Queued == 0, "in-flight state is released after completion")

-- 개수 상한(LRU 128)
for userId = 1000, 1400 do
	cache:request(userId, function() end)
	while #pending > 0 do
		runPending()
	end
end
check(cache:stats().Success <= 128, `success cache is capped at 128 ({cache:stats().Success})`)

-- 실패는 30초 뒤 다시 시도(영구 실패 아님)
failUsers[7] = true
local failed = 0
cache:request(7, function(content: string?)
	if content == nil then
		failed += 1
	end
end)
runPending()
cache:request(7, function(content: string?)
	if content == nil then
		failed += 1
	end
end)
check(failed == 2 and fetchCalls[7] == 1, "recent failure answers nil without refetching")
failUsers[7] = nil
clock += 31
local recovered: string? = nil
cache:request(7, function(content: string?)
	recovered = content
end)
runPending()
check(fetchCalls[7] == 2 and recovered == "img://7", "failure is retried after 30s")

-- 성공 TTL 10분
clock += 601
cache:sweep()
check(cache:get(7) == nil, "success expires after 10 minutes")
check(cache:stats().Success == 0, "sweep empties expired entries")

-- destroy 뒤 늦은 응답은 캐시를 채우거나 콜백을 부르지 않음
local lateCalled = false
cache:request(42, function()
	lateCalled = true
end)
cache:destroy()
runPending()
check(not lateCalled, "late response after destroy does not call back")
check(cache:get(42) == nil and cache:stats().Success == 0, "late response after destroy does not refill the cache")
local stats = cache:stats()
check(stats.Active == 0 and stats.InFlight == 0 and stats.Queued == 0, "destroy releases all in-flight state")

-- 재초기화 뒤에는 정상 동작
local fresh: string? = nil
cache:request(43, function(content: string?)
	fresh = content
end)
runPending()
check(fresh == "img://43", "requests work again after destroy")

-- 다른 유저의 늦은 응답은 그 유저 키로만 저장(호출자가 표시 대상 확인)
local shownFor: { [number]: string } = {}
local labelUser = 50
cache:request(50, function(content: string?)
	if content ~= nil and labelUser == 50 then
		shownFor[50] = content
	end
end)
labelUser = 51
runPending()
check(shownFor[50] == nil, "stale response does not overwrite a label now showing another user")
check(cache:get(50) == "img://50" and cache:get(51) == nil, "stale response is stored under its own user only")

print(`thumbnail-cache: {passed} passed, {failures} failed`)
if failures > 0 then
	error(`{failures} failure(s)`)
end
