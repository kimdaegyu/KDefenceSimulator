--!strict
--[[
	ThumbnailCache (Client)
	역할: 유저 얼굴 썸네일 조회 결과를 제한된 크기로 보관합니다.
	- 성공: TTL + LRU(BoundedCache). 실패: 짧은 재시도 TTL 이며 영구 실패로 남기지 않습니다.
	- 같은 UserId 의 진행 중 조회는 합치고, 동시 조회 수와 대기열 길이를 제한합니다.
	- destroy 뒤 늦게 도착한 응답은 캐시를 다시 채우거나 콜백을 부르지 않습니다(세대 확인).
	- 캐시 항목이 지워져도 이미 표시 중인 ImageLabel 은 건드리지 않습니다. 표시 여부는 호출자가 확인합니다.
	fetch·spawn·clock 은 주입할 수 있어 Roblox 없이 테스트합니다.
]]

local BoundedCache = require(script.Parent:WaitForChild("BoundedCache"))

export type Options = {
	-- yield 할 수 있습니다. 성공하면 이미지 문자열, 실패하면 nil 을 돌려줍니다.
	Fetch: (userId: number) -> string?,
	Clock: () -> number,
	Spawn: ((() -> ()) -> ())?,
	Ttl: number?,
	FailTtl: number?,
	MaxEntries: number?,
	MaxConcurrent: number?,
	MaxQueue: number?,
}

type Callback = (string?) -> ()

local ThumbnailCache = {}
ThumbnailCache.__index = ThumbnailCache

export type ThumbnailCache = typeof(setmetatable(
	{} :: {
		_fetch: (number) -> string?,
		_spawn: (() -> ()) -> (),
		_success: BoundedCache.BoundedCache<number, string>,
		_failed: BoundedCache.BoundedCache<number, boolean>,
		_waiters: { [number]: { Callback } },
		_queue: { number },
		_active: number,
		_maxConcurrent: number,
		_maxQueue: number,
		_generation: number,
	},
	ThumbnailCache
))

function ThumbnailCache.new(options: Options): ThumbnailCache
	local maxEntries = options.MaxEntries or 128
	local self = setmetatable({
		_fetch = options.Fetch,
		_spawn = options.Spawn or function(fn: () -> ())
			task.spawn(fn)
		end,
		_success = BoundedCache.new({ Ttl = options.Ttl or 600, MaxEntries = maxEntries, Clock = options.Clock }),
		_failed = BoundedCache.new({ Ttl = options.FailTtl or 30, MaxEntries = maxEntries, Clock = options.Clock }),
		_waiters = {} :: { [number]: { Callback } },
		_queue = {} :: { number },
		_active = 0,
		_maxConcurrent = options.MaxConcurrent or 4,
		_maxQueue = options.MaxQueue or 64,
		_generation = 0,
	}, ThumbnailCache)
	return self :: any
end

function ThumbnailCache.get(self: ThumbnailCache, userId: number): string?
	return (self._success:get(userId))
end

local function pump(self: ThumbnailCache)
	while self._active < self._maxConcurrent and #self._queue > 0 do
		local userId = table.remove(self._queue, 1) :: number
		local generation = self._generation
		self._active += 1
		self._spawn(function()
			local ok, result = pcall(self._fetch, userId)
			if generation ~= self._generation then
				return
			end
			self._active -= 1
			local content = if ok and typeof(result) == "string" and result ~= "" then result else nil
			if content ~= nil then
				self._success:set(userId, content)
				self._failed:remove(userId)
			else
				self._failed:set(userId, true)
			end
			local waiters = self._waiters[userId]
			self._waiters[userId] = nil
			if waiters ~= nil then
				for _, callback in waiters do
					local called, err = pcall(callback, content)
					if not called then
						warn(`[ThumbnailCache] 콜백 오류: {err}`)
					end
				end
			end
			pump(self)
		end)
	end
end

-- 캐시에 있으면 바로, 아니면 조회가 끝난 뒤 callback 을 부릅니다. 최근 실패나 대기열 초과면 nil 로 바로 부릅니다.
function ThumbnailCache.request(self: ThumbnailCache, userId: number, callback: Callback)
	local cached = self._success:get(userId)
	if cached ~= nil then
		callback(cached)
		return
	end
	if self._failed:get(userId) ~= nil then
		callback(nil)
		return
	end
	local waiters = self._waiters[userId]
	if waiters ~= nil then
		table.insert(waiters, callback)
		return
	end
	if #self._queue >= self._maxQueue then
		callback(nil)
		return
	end
	self._waiters[userId] = { callback }
	table.insert(self._queue, userId)
	pump(self)
end

function ThumbnailCache.sweep(self: ThumbnailCache)
	self._success:sweep()
	self._failed:sweep()
end

-- 화면이 사라질 때 부릅니다. 진행 중 조회의 늦은 응답은 무시됩니다. 이후 request 는 새로 시작합니다.
function ThumbnailCache.destroy(self: ThumbnailCache)
	self._generation += 1
	self._success:clear()
	self._failed:clear()
	table.clear(self._waiters)
	table.clear(self._queue)
	self._active = 0
end

function ThumbnailCache.stats(self: ThumbnailCache): { [string]: number }
	local waiting = 0
	for _ in self._waiters do
		waiting += 1
	end
	return {
		Success = self._success:count(),
		Failed = self._failed:count(),
		InFlight = waiting,
		Queued = #self._queue,
		Active = self._active,
	}
end

return ThumbnailCache
