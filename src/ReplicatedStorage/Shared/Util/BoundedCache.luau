--!strict
--[[
	BoundedCache
	역할: 만료 시간(TTL)과 최대 개수(LRU)를 함께 지키는 순수 캐시입니다. Roblox API 를 쓰지 않습니다.
	- 시각은 clock 으로 주입합니다(테스트에서 시간 이동).
	- isPinned 가 true 인 키는 개수 상한으로 내보내지 않습니다(진행 중 작업 보호). TTL 정리도 건너뜁니다.
	- 개수 상한은 고정 키들이 다 차지하면 일시적으로 넘을 수 있습니다. 고정이 풀리면 다음 정리에서 줄어듭니다.
]]

export type Options<K> = {
	Ttl: number,
	MaxEntries: number,
	Clock: () -> number,
	IsPinned: ((K) -> boolean)?,
}

type Entry<V> = {
	Value: V,
	StoredAt: number,
	UsedAt: number,
}

export type Stats = {
	Count: number,
	Evicted: number,
	Expired: number,
}

local BoundedCache = {}
BoundedCache.__index = BoundedCache

export type BoundedCache<K, V> = typeof(setmetatable(
	{} :: {
		_entries: { [K]: Entry<V> },
		_count: number,
		_ttl: number,
		_max: number,
		_clock: () -> number,
		_isPinned: ((K) -> boolean)?,
		_evicted: number,
		_expired: number,
		_useSeq: number,
	},
	BoundedCache
))

function BoundedCache.new<K, V>(options: Options<K>): BoundedCache<K, V>
	local self = setmetatable({
		_entries = {} :: { [K]: Entry<V> },
		_count = 0,
		_ttl = options.Ttl,
		_max = math.max(1, options.MaxEntries),
		_clock = options.Clock,
		_isPinned = options.IsPinned,
		_evicted = 0,
		_expired = 0,
		_useSeq = 0,
	}, BoundedCache)
	return self :: any
end

local function pinned<K, V>(self: BoundedCache<K, V>, key: K): boolean
	local check = self._isPinned
	return check ~= nil and check(key)
end

-- 같은 시각에 쓰인 항목도 사용 순서로 구분하도록 단조 증가 값을 붙입니다.
local function stamp<K, V>(self: BoundedCache<K, V>): number
	self._useSeq += 1
	return self._useSeq
end

-- 만료되지 않은 값과 저장 후 지난 시간입니다. 만료된 값은 지우고 nil 을 돌려줍니다.
function BoundedCache.get<K, V>(self: BoundedCache<K, V>, key: K): (V?, number)
	local entry = self._entries[key]
	if entry == nil then
		return nil, math.huge
	end
	local age = self._clock() - entry.StoredAt
	if age >= self._ttl and not pinned(self, key) then
		self._entries[key] = nil
		self._count -= 1
		self._expired += 1
		return nil, math.huge
	end
	entry.UsedAt = stamp(self)
	return entry.Value, age
end

-- 만료와 관계없이 값만 확인합니다(사용 순서는 바꾸지 않습니다).
function BoundedCache.peek<K, V>(self: BoundedCache<K, V>, key: K): (V?, number)
	local entry = self._entries[key]
	if entry == nil then
		return nil, math.huge
	end
	return entry.Value, self._clock() - entry.StoredAt
end

local function evictOverflow<K, V>(self: BoundedCache<K, V>)
	while self._count > self._max do
		local oldestKey: K? = nil
		local oldestUse = math.huge
		for key, entry in self._entries do
			if entry.UsedAt < oldestUse and not pinned(self, key) then
				oldestUse = entry.UsedAt
				oldestKey = key
			end
		end
		if oldestKey == nil then
			return
		end
		self._entries[oldestKey] = nil
		self._count -= 1
		self._evicted += 1
	end
end

function BoundedCache.set<K, V>(self: BoundedCache<K, V>, key: K, value: V)
	local entry = self._entries[key]
	local at = self._clock()
	if entry ~= nil then
		entry.Value = value
		entry.StoredAt = at
		entry.UsedAt = stamp(self)
		return
	end
	self._entries[key] = { Value = value, StoredAt = at, UsedAt = stamp(self) }
	self._count += 1
	evictOverflow(self)
end

function BoundedCache.remove<K, V>(self: BoundedCache<K, V>, key: K)
	if self._entries[key] ~= nil then
		self._entries[key] = nil
		self._count -= 1
	end
end

-- 원본 조회 결과를 반영합니다. 조회가 성공했는데 값이 없으면(없음) 바로 지워 이후 오류 때 되살아나지 않게 합니다.
-- 조회가 실패하면 maxFallbackAge 안에 저장된 값만 돌려줍니다(표시용 fallback).
function BoundedCache.observe<K, V>(self: BoundedCache<K, V>, key: K, ok: boolean, value: V?, maxFallbackAge: number): V?
	if ok then
		if value == nil then
			self:remove(key)
		else
			self:set(key, value)
		end
		return value
	end
	local cached, age = self:peek(key)
	if cached ~= nil and age <= maxFallbackAge then
		return cached
	end
	return nil
end

-- 만료된 항목을 지우고, 고정이 풀린 초과분도 줄입니다. 지운 개수를 돌려줍니다.
function BoundedCache.sweep<K, V>(self: BoundedCache<K, V>): number
	local now = self._clock()
	local doomed: { K } = {}
	for key, entry in self._entries do
		if now - entry.StoredAt >= self._ttl and not pinned(self, key) then
			table.insert(doomed, key)
		end
	end
	for _, key in doomed do
		self._entries[key] = nil
		self._count -= 1
		self._expired += 1
	end
	local before = self._count
	evictOverflow(self)
	return #doomed + (before - self._count)
end

function BoundedCache.clear<K, V>(self: BoundedCache<K, V>)
	table.clear(self._entries)
	self._count = 0
end

function BoundedCache.count<K, V>(self: BoundedCache<K, V>): number
	return self._count
end

function BoundedCache.stats<K, V>(self: BoundedCache<K, V>): Stats
	return { Count = self._count, Evicted = self._evicted, Expired = self._expired }
end

return BoundedCache
