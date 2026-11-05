--!strict
--[[
	RequestGate
	역할: 원격 요청의 입력 형식·허용 액션·유저별 전체 한도·액션별 쿨다운을 한곳에서 확인합니다. Roblox API 를 쓰지 않습니다.
	- 액션 이름은 형식·길이를 먼저 보고, 허용 목록에 있는 이름만 쿨다운 기록 키로 씁니다.
	  지원하지 않는 이름은 어떤 표에도 저장하지 않습니다.
	- 전체 한도는 유저당 고정 크기 토큰 버킷(용량·초당 충전)입니다. 잘못된 요청도 토큰을 씁니다.
	- 유저 상태는 forget 으로 지웁니다(퇴장 시).
]]

export type Options = {
	-- 액션 이름 -> 쿨다운(초). 이 표에 없는 액션은 거절합니다.
	Actions: { [string]: number },
	Capacity: number,
	RefillPerSecond: number,
	MaxActionLength: number,
	Clock: () -> number,
}

type UserState = {
	Tokens: number,
	At: number,
	Last: { [string]: number },
}

local RequestGate = {}
RequestGate.__index = RequestGate

export type RequestGate<K> = typeof(setmetatable(
	{} :: {
		_options: Options,
		_users: { [K]: UserState },
		_userCount: number,
		_rejected: number,
	},
	RequestGate
))

function RequestGate.new<K>(options: Options): RequestGate<K>
	local self = setmetatable({
		_options = options,
		_users = {} :: { [K]: UserState },
		_userCount = 0,
		_rejected = 0,
	}, RequestGate)
	return self :: any
end

-- 반환: 통과 여부, 거절 사유("BadValue" | "RateLimited" | "Cooldown").
function RequestGate.check<K>(self: RequestGate<K>, user: K, action: unknown): (boolean, string?)
	local options = self._options
	local now = options.Clock()
	local state = self._users[user]
	if state == nil then
		state = { Tokens = options.Capacity, At = now, Last = {} }
		self._users[user] = state
		self._userCount += 1
	end
	local refill = (now - state.At) * options.RefillPerSecond
	state.Tokens = math.min(options.Capacity, state.Tokens + math.max(0, refill))
	state.At = now
	if state.Tokens < 1 then
		self._rejected += 1
		return false, "RateLimited"
	end
	state.Tokens -= 1

	if typeof(action) ~= "string" or #action == 0 or #action > options.MaxActionLength then
		self._rejected += 1
		return false, "BadValue"
	end
	local cooldown = options.Actions[action]
	if cooldown == nil then
		self._rejected += 1
		return false, "BadValue"
	end
	local last = state.Last[action]
	if last ~= nil and now - last < cooldown then
		self._rejected += 1
		return false, "Cooldown"
	end
	state.Last[action] = now
	return true, nil
end

function RequestGate.forget<K>(self: RequestGate<K>, user: K)
	if self._users[user] ~= nil then
		self._users[user] = nil
		self._userCount -= 1
	end
end

-- 진단: 유저 수, 그 유저의 쿨다운 키 수, 누적 거절 수.
function RequestGate.userCount<K>(self: RequestGate<K>): number
	return self._userCount
end

function RequestGate.keyCount<K>(self: RequestGate<K>, user: K): number
	local state = self._users[user]
	if state == nil then
		return 0
	end
	local count = 0
	for _ in state.Last do
		count += 1
	end
	return count
end

function RequestGate.rejected<K>(self: RequestGate<K>): number
	return self._rejected
end

return RequestGate
