--!strict
--[[
	DepartureLedger
	역할: 출발 처리의 진행 중 작업과 완료 기록을 나눠 보관합니다. Roblox API 를 쓰지 않습니다.
	- 진행 중 작업은 파티당 하나이며 토큰을 받습니다. 토큰이 다른 늦은 완료는 무시합니다.
	- 작업이 JobTimeoutSeconds 넘게 끝나지 않으면 정리해 다시 시도할 수 있게 합니다.
	- 완료 기록은 PartyId+MatchId 기준이며 DoneSeconds(티켓 복귀 기간) 뒤 정리합니다.
	  개수 상한(MaxDone)을 넘으면 가장 먼저 끝나는 기록부터 지웁니다. 기록이 지워져도 같은 출발은
	  로컬 소속(localParty)이 이미 비어 있어 다시 실행되지 않습니다.
]]

export type Options = {
	Clock: () -> number,
	DoneSeconds: number,
	JobTimeoutSeconds: number,
	MaxDone: number,
}

type Job = {
	MatchId: string,
	Token: number,
	StartedAt: number,
}

local DepartureLedger = {}
DepartureLedger.__index = DepartureLedger

export type DepartureLedger = typeof(setmetatable(
	{} :: {
		_options: Options,
		_jobs: { [string]: Job },
		_done: { [string]: number },
		_jobCount: number,
		_doneCount: number,
		_nextToken: number,
	},
	DepartureLedger
))

local function doneKey(partyId: string, matchId: string): string
	return `{partyId}|{matchId}`
end

function DepartureLedger.new(options: Options): DepartureLedger
	local self = setmetatable({
		_options = options,
		_jobs = {} :: { [string]: Job },
		_done = {} :: { [string]: number },
		_jobCount = 0,
		_doneCount = 0,
		_nextToken = 0,
	}, DepartureLedger)
	return self :: any
end

function DepartureLedger.isDone(self: DepartureLedger, partyId: string, matchId: string): boolean
	local expiresAt = self._done[doneKey(partyId, matchId)]
	return expiresAt ~= nil and self._options.Clock() < expiresAt
end

function DepartureLedger.inProgress(self: DepartureLedger, partyId: string): boolean
	return self._jobs[partyId] ~= nil
end

-- 시작할 수 있으면 토큰을, 이미 진행 중이거나 끝났으면 nil 을 돌려줍니다.
function DepartureLedger.begin(self: DepartureLedger, partyId: string, matchId: string): number?
	if self._jobs[partyId] ~= nil or self:isDone(partyId, matchId) then
		return nil
	end
	self._nextToken += 1
	self._jobs[partyId] = { MatchId = matchId, Token = self._nextToken, StartedAt = self._options.Clock() }
	self._jobCount += 1
	return self._nextToken
end

local function trimDone(self: DepartureLedger)
	while self._doneCount > self._options.MaxDone do
		local soonestKey: string? = nil
		local soonest = math.huge
		for key, expiresAt in self._done do
			if expiresAt < soonest then
				soonest = expiresAt
				soonestKey = key
			end
		end
		if soonestKey == nil then
			return
		end
		self._done[soonestKey] = nil
		self._doneCount -= 1
	end
end

-- 같은 토큰의 작업만 끝냅니다. 성공이면 완료 기록을 남기고, 실패면 다음 확인에서 다시 시작할 수 있습니다.
function DepartureLedger.finish(self: DepartureLedger, partyId: string, matchId: string, token: number, success: boolean): boolean
	local job = self._jobs[partyId]
	if job == nil or job.Token ~= token or job.MatchId ~= matchId then
		return false
	end
	self._jobs[partyId] = nil
	self._jobCount -= 1
	if success then
		local key = doneKey(partyId, matchId)
		if self._done[key] == nil then
			self._doneCount += 1
		end
		self._done[key] = self._options.Clock() + self._options.DoneSeconds
		trimDone(self)
	end
	return true
end

-- 만료된 완료 기록과 시간 초과 작업을 지웁니다. 반환: 지운 개수.
function DepartureLedger.sweep(self: DepartureLedger): number
	local now = self._options.Clock()
	local removed = 0
	local doneDoomed: { string } = {}
	for key, expiresAt in self._done do
		if now >= expiresAt then
			table.insert(doneDoomed, key)
		end
	end
	for _, key in doneDoomed do
		self._done[key] = nil
		self._doneCount -= 1
		removed += 1
	end
	local jobDoomed: { string } = {}
	for partyId, job in self._jobs do
		if now - job.StartedAt >= self._options.JobTimeoutSeconds then
			table.insert(jobDoomed, partyId)
		end
	end
	for _, partyId in jobDoomed do
		self._jobs[partyId] = nil
		self._jobCount -= 1
		removed += 1
	end
	return removed
end

function DepartureLedger.counts(self: DepartureLedger): (number, number)
	return self._jobCount, self._doneCount
end

return DepartureLedger
