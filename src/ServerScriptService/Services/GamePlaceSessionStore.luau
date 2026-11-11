--!strict
--[[
	GamePlaceSessionStore (Server)
	역할: 개인 Game Place 입장 허가를 MemoryStore 에 둡니다. 로비 서버와 Game 서버가 같은 기록을 봅니다.
	      Raid 매치는 기존 RaidPartyStore 를 그대로 씁니다.
	      접근 코드는 저장하지 않습니다. 서버 식별자는 ReservedServerId 와 같습니다.
]]

local MemoryStoreService = game:GetService("MemoryStoreService")
local Players = game:GetService("Players")

local GamePlaceSessionRules = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("GamePlaceSessionRules"))

local VERSION = "v1"
local MAX_ATTEMPTS = 3

local GamePlaceSessionStore = {}

local maps: { [string]: MemoryStoreHashMap } = {}
local windowStart = os.clock()
local windowCount = 0

local function hashMap(name: string): MemoryStoreHashMap
	local existing = maps[name]
	if existing ~= nil then
		return existing
	end
	local created = MemoryStoreService:GetHashMap(`GamePlaceSession_{name}_{VERSION}`)
	maps[name] = created
	return created
end

local function budgetLimit(): number
	return 80 + 20 * #Players:GetPlayers()
end

local function consume(): boolean
	local now = os.clock()
	if now - windowStart >= 60 then
		windowStart = now
		windowCount = 0
	end
	if windowCount >= budgetLimit() then
		return false
	end
	windowCount += 1
	return true
end

local function call<T>(label: string, fn: () -> T): (boolean, T?)
	if not consume() then
		warn(`[GamePlaceSessionStore] {label} 요청 예산 초과로 건너뜁니다.`)
		return false, nil
	end
	local lastErr: any = nil
	for attempt = 1, MAX_ATTEMPTS do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		lastErr = result
		if attempt < MAX_ATTEMPTS then
			task.wait(0.2 * 2 ^ (attempt - 1) + math.random() * 0.2)
		end
	end
	warn(`[GamePlaceSessionStore] {label} 실패: {lastErr}`)
	return false, nil
end

function GamePlaceSessionStore.putSession(session: { [string]: any }): boolean
	local ttl = math.max(1, math.ceil(GamePlaceSessionRules.SessionTtlSeconds))
	local ok = call("Sessions.Set", function()
		return hashMap("Sessions"):SetAsync(session.SessionId, session, ttl)
	end)
	return ok
end

function GamePlaceSessionStore.getSession(sessionId: string): (boolean, any)
	return call("Sessions.Get", function()
		return hashMap("Sessions"):GetAsync(sessionId)
	end)
end

function GamePlaceSessionStore.updateSession(sessionId: string, transform: (any) -> any): (boolean, any)
	local ttl = math.max(1, math.ceil(GamePlaceSessionRules.SessionTtlSeconds))
	return call("Sessions.Update", function()
		return hashMap("Sessions"):UpdateAsync(sessionId, transform, ttl)
	end)
end

function GamePlaceSessionStore.setServerSession(privateServerId: string, sessionId: string): boolean
	local ttl = math.max(1, math.ceil(GamePlaceSessionRules.SessionTtlSeconds))
	local ok = call("Servers.Set", function()
		return hashMap("Servers"):SetAsync(privateServerId, sessionId, ttl)
	end)
	return ok
end

function GamePlaceSessionStore.getServerSession(privateServerId: string): (boolean, string?)
	local ok, value = call("Servers.Get", function()
		return hashMap("Servers"):GetAsync(privateServerId)
	end)
	if ok and typeof(value) == "string" and value ~= "" then
		return true, value
	end
	return ok, nil
end

return GamePlaceSessionStore
