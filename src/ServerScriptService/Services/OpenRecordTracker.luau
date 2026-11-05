--!strict
--[[
	OpenRecordTracker
	역할: 데이터 문서 열기 결과를 접속 중인 유저에 대해서만 보관합니다. Roblox API 를 쓰지 않습니다.
	- begin 은 세대 토큰을 돌려줍니다. 퇴장(leave) 뒤 늦게 끝난 열기 결과는 토큰이 맞지 않아 기록을 다시 만들지 않습니다.
	- leave 는 기록을 바로 지웁니다. 기다리던 쪽은 기록이 없고 유저가 나갔으므로 Left 로 끝납니다.
]]

export type Status = "Pending" | "Opened" | "Failed" | "Left"

export type Record = {
	Status: Status,
	Reason: string,
	StartedAt: number,
	FinishedAt: number?,
	Token: number,
}

local OpenRecordTracker = {}
OpenRecordTracker.__index = OpenRecordTracker

export type OpenRecordTracker<K> = typeof(setmetatable(
	{} :: {
		_clock: () -> number,
		_records: { [K]: Record },
		_count: number,
		_nextToken: number,
		_ignored: number,
	},
	OpenRecordTracker
))

function OpenRecordTracker.new<K>(clock: () -> number): OpenRecordTracker<K>
	local self = setmetatable({
		_clock = clock,
		_records = {} :: { [K]: Record },
		_count = 0,
		_nextToken = 0,
		_ignored = 0,
	}, OpenRecordTracker)
	return self :: any
end

function OpenRecordTracker.begin<K>(self: OpenRecordTracker<K>, key: K): number
	self._nextToken += 1
	if self._records[key] == nil then
		self._count += 1
	end
	self._records[key] = {
		Status = "Pending",
		Reason = "",
		StartedAt = self._clock(),
		FinishedAt = nil,
		Token = self._nextToken,
	}
	return self._nextToken
end

-- 같은 세대의 Pending 기록만 끝냅니다. 기록을 새로 만들지 않습니다.
function OpenRecordTracker.finish<K>(self: OpenRecordTracker<K>, key: K, token: number, status: Status, reason: string): boolean
	local record = self._records[key]
	if record == nil or record.Token ~= token or record.Status ~= "Pending" then
		self._ignored += 1
		return false
	end
	record.Status = status
	record.Reason = reason
	record.FinishedAt = self._clock()
	return true
end

function OpenRecordTracker.leave<K>(self: OpenRecordTracker<K>, key: K)
	if self._records[key] ~= nil then
		self._records[key] = nil
		self._count -= 1
	end
end

function OpenRecordTracker.get<K>(self: OpenRecordTracker<K>, key: K): Record?
	return self._records[key]
end

function OpenRecordTracker.count<K>(self: OpenRecordTracker<K>): number
	return self._count
end

-- 퇴장 뒤 도착해 무시한 늦은 결과 수(진단용).
function OpenRecordTracker.ignored<K>(self: OpenRecordTracker<K>): number
	return self._ignored
end

return OpenRecordTracker
