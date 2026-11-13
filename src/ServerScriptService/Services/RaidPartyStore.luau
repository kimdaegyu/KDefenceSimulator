--!strict
--[[
	RaidPartyStore (Server)
	역할: 레이드 파티 공유 상태를 MemoryStoreService 에 읽고 씁니다. 모든 로비 서버와 Game 서버가 같은 저장소를 봅니다.
	      MessagingService 는 '바뀌었다'는 알림만 보내고, 실제 판단은 항상 이 저장소 값으로 합니다.
	      모든 호출은 pcall + 재시도 + 서버별 요청 예산으로 보호합니다.

	저장 키(모두 서버 내부 전용, 클라이언트로 보내지 않습니다)
	- Parties      partyId  -> 파티 전체 상태
	- Members      userId   -> { PartyId }      한 유저는 한 파티만 점유
	- Index        partyId  -> 목록 요약(SortedMap, 짧은 만료)
	- Presence     userId   -> { JobId, At }    Lobby Place 접속 여부
	- Invites      inviteId -> 초대(만료 있음)
	- InviteDedupe partyId:toUserId -> 중복 발송 억제
	- Tickets      userId   -> 출발 확정 매치 정보(재시도·재접속용)
	- Matches      matchId  -> 매치 기록(예약 서버 접근 코드 포함)
	- ServerMatch  privateServerId -> matchId
]]

local MemoryStoreService = game:GetService("MemoryStoreService")
local MessagingService = game:GetService("MessagingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local RaidPartyRules = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("RaidPartyRules"))

local VERSION = "v1"
local TOPIC = `RaidParty_{VERSION}`

-- Parties·Members 물리 TTL 은 RaidPartyRules.storageTtl 과 Config 로 정합니다(대기 최대 수명 + 여유).
local INDEX_TTL = 90
local PRESENCE_TTL = 90
local TICKET_TTL = 30 * 60
local MATCH_TTL = 60 * 60

local MAX_ATTEMPTS = 3

local RaidPartyStore = {}

RaidPartyStore.TOPIC = TOPIC
RaidPartyStore.TICKET_TTL = TICKET_TTL
RaidPartyStore.MATCH_TTL = MATCH_TTL

local maps: { [string]: MemoryStoreHashMap } = {}
local indexMap: MemoryStoreSortedMap? = nil

local function hashMap(name: string): MemoryStoreHashMap
	local existing = maps[name]
	if existing ~= nil then
		return existing
	end
	local created = MemoryStoreService:GetHashMap(`RaidParty_{name}_{VERSION}`)
	maps[name] = created
	return created
end

local function sortedIndex(): MemoryStoreSortedMap
	if indexMap == nil then
		indexMap = MemoryStoreService:GetSortedMap(`RaidParty_Index_{VERSION}`)
	end
	return indexMap :: MemoryStoreSortedMap
end

-- 서버별 분당 요청 예산입니다. 경험 전체 한도(1000 + 100 × 동시 접속자)를 여러 서버가 나눠 쓰므로 보수적으로 잡습니다.
local windowStart = os.clock()
local windowCount = 0

local function budgetLimit(): number
	return 120 + 40 * #Players:GetPlayers()
end

-- low 우선순위(목록 새로고침 등)는 예산의 70% 를 넘으면 건너뜁니다.
function RaidPartyStore.consume(priority: "high" | "low"): boolean
	local now = os.clock()
	if now - windowStart >= 60 then
		windowStart = now
		windowCount = 0
	end
	local limit = budgetLimit()
	if priority == "low" and windowCount >= limit * 0.7 then
		return false
	end
	if windowCount >= limit then
		return false
	end
	windowCount += 1
	return true
end

local function call<T>(label: string, priority: "high" | "low", fn: () -> T): (boolean, T?)
	if not RaidPartyStore.consume(priority) then
		warn(`[RaidPartyStore] {label} 요청 예산 초과로 건너뜁니다.`)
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
	warn(`[RaidPartyStore] {label} 실패: {lastErr}`)
	return false, nil
end

-- 대기 파티의 MatchId 는 출발 전까지 "" 입니다. 빈 키로 Get 하면 MemoryStore 가 InvalidParameter 를 냅니다.
local function hasKey(key: string): boolean
	return typeof(key) == "string" and key ~= ""
end

local function getFrom(name: string, key: string, priority: ("high" | "low")?): (boolean, any)
	if not hasKey(key) then
		return false, nil
	end
	return call(`{name}.Get`, priority or "high", function()
		return hashMap(name):GetAsync(key)
	end)
end

local function setIn(name: string, key: string, value: any, ttl: number): boolean
	if not hasKey(key) then
		return false
	end
	local ok = call(`{name}.Set`, "high", function()
		return hashMap(name):SetAsync(key, value, ttl)
	end)
	return ok
end

local function removeFrom(name: string, key: string): boolean
	if not hasKey(key) then
		return false
	end
	local ok = call(`{name}.Remove`, "high", function()
		hashMap(name):RemoveAsync(key)
		return true
	end)
	return ok
end

-- transform 이 nil 을 돌려주면 쓰지 않습니다. 반환: 호출 성공 여부, 최종 저장값.
local function updateIn(name: string, key: string, ttl: number, transform: (any) -> any): (boolean, any)
	if not hasKey(key) then
		return false, nil
	end
	return call(`{name}.Update`, "high", function()
		return hashMap(name):UpdateAsync(key, transform, ttl)
	end)
end

-- 파티

function RaidPartyStore.getParty(partyId: string, priority: ("high" | "low")?): (boolean, any)
	return getFrom("Parties", partyId, priority)
end

-- mutate 는 기존 파티(없으면 nil)를 받아 새 파티를 돌려주거나, 쓰지 않으려면 nil 을 돌려줍니다.
-- UpdateAsync 는 충돌 시 mutate 를 다시 부르므로 mutate 안에서 외부 상태를 바꾸지 않습니다.
-- ttl 은 호출 전에 정해야 하므로, 호출자는 고정값인 최대 수명 기준(RaidPartyRules.storageTtl)으로 넘깁니다.
function RaidPartyStore.updateParty(partyId: string, ttl: number, mutate: (any) -> any): (boolean, any)
	return call("Parties.Update", "high", function()
		return hashMap("Parties"):UpdateAsync(partyId, mutate, math.max(1, math.ceil(ttl)))
	end)
end

-- 같은 버전일 때만 같은 값을 다시 써서 물리 TTL 만 상태에 맞춥니다(해산 기록 단축·출발 보존).
-- 그 사이 바뀌었으면 쓰지 않습니다. 실패해도 이전 TTL 이 유한하므로 키는 결국 사라집니다.
function RaidPartyStore.retainParty(partyId: string, version: number, ttl: number): boolean
	local ok = updateIn("Parties", partyId, ttl, function(old: any)
		if typeof(old) == "table" and old.Version == version then
			return old
		end
		return nil
	end)
	return ok
end

-- 멤버 점유

function RaidPartyStore.getMember(userId: number): (boolean, string?)
	local ok, value = getFrom("Members", tostring(userId))
	if not ok then
		return false, nil
	end
	return true, RaidPartyRules.memberHolder(value)
end

-- 비어 있거나 같은 파티이거나 allowReplace 가 그 파티 ID 를 허용할 때만 점유합니다.
-- ttl 은 그 파티의 저장 수명과 같게 넘겨 Members 가 Parties 보다 먼저 사라지지 않게 합니다.
-- 반환: 호출 성공, 점유 성공, 점유 중이던 다른 파티 ID.
function RaidPartyStore.claimMember(userId: number, partyId: string, allowReplace: string?, ttl: number): (boolean, boolean, string?)
	local claimed = false
	local holder: string? = nil
	local ok = updateIn("Members", tostring(userId), math.max(1, math.ceil(ttl)), function(old: any)
		local value, other = RaidPartyRules.memberClaim(old, partyId, allowReplace)
		claimed = value ~= nil
		holder = other
		return value
	end)
	return ok, claimed, holder
end

-- 지금 점유 중인 파티가 partyId 일 때만 비우고 짧게만 남깁니다(다른 파티 점유를 지우지 않습니다).
-- RemoveAsync 는 조건부가 아니어서 쓰지 않습니다.
function RaidPartyStore.releaseMember(userId: number, partyId: string): boolean
	local ok = updateIn("Members", tostring(userId), RaidPartyRules.Config.ReleasedMemberSeconds, function(old: any)
		return RaidPartyRules.memberRelease(old, partyId)
	end)
	return ok
end

-- 지금 점유가 partyId 일 때만 보존 기간을 맞춥니다(출발 티켓 실패 시 복귀 경로 유지).
function RaidPartyStore.retainMember(userId: number, partyId: string, ttl: number): boolean
	local ok = updateIn("Members", tostring(userId), math.max(1, math.ceil(ttl)), function(old: any)
		return RaidPartyRules.memberRetain(old, partyId)
	end)
	return ok
end

-- 목록 인덱스

function RaidPartyStore.indexPut(summary: { [string]: any }): boolean
	local ok = call("Index.Set", "low", function()
		return sortedIndex():SetAsync(summary.Id, summary, INDEX_TTL, summary.CreatedAt)
	end)
	return ok
end

function RaidPartyStore.indexRemove(partyId: string): boolean
	local ok = call("Index.Remove", "high", function()
		sortedIndex():RemoveAsync(partyId)
		return true
	end)
	return ok
end

function RaidPartyStore.indexList(count: number): (boolean, { any })
	local ok, items = call("Index.Range", "low", function()
		return sortedIndex():GetRangeAsync(Enum.SortDirection.Descending, math.clamp(count, 1, 200))
	end)
	if not ok or typeof(items) ~= "table" then
		return false, {}
	end
	local summaries = {}
	for _, item in items :: { any } do
		if typeof(item) == "table" and typeof(item.value) == "table" then
			table.insert(summaries, item.value)
		end
	end
	return true, summaries
end

-- 로비 접속

function RaidPartyStore.setPresence(userId: number, value: { [string]: any }): boolean
	return setIn("Presence", tostring(userId), value, PRESENCE_TTL)
end

function RaidPartyStore.getPresence(userId: number): (boolean, any)
	return getFrom("Presence", tostring(userId), "low")
end

function RaidPartyStore.removePresence(userId: number): boolean
	return removeFrom("Presence", tostring(userId))
end

-- 초대

function RaidPartyStore.putInvite(invite: { [string]: any }, ttl: number): boolean
	return setIn("Invites", invite.Id, invite, ttl)
end

function RaidPartyStore.getInvite(inviteId: string): (boolean, any)
	return getFrom("Invites", inviteId)
end

function RaidPartyStore.removeInvite(inviteId: string): boolean
	return removeFrom("Invites", inviteId)
end

-- 같은 방에서 같은 대상에게 ttl 안에 다시 보내지 않도록 키를 선점합니다.
-- 저장 실패와 이미 선점된 경우는 구분합니다.
function RaidPartyStore.claimInviteSlot(partyId: string, toUserId: number, ttl: number): (boolean, string?)
	local claimed = false
	local ok = updateIn("InviteDedupe", `{partyId}:{toUserId}`, ttl, function(old: any)
		if old ~= nil then
			claimed = false
			return nil
		end
		claimed = true
		return true
	end)
	if not ok then
		return false, "Store"
	end
	if not claimed then
		return false, "AlreadyInvited"
	end
	return true, nil
end

function RaidPartyStore.hasInviteSlot(partyId: string, toUserId: number): (boolean, boolean)
	local ok, value = getFrom("InviteDedupe", `{partyId}:{toUserId}`, "high")
	if not ok then
		return false, false
	end
	return true, value ~= nil
end

function RaidPartyStore.releaseInviteSlot(partyId: string, toUserId: number): boolean
	return removeFrom("InviteDedupe", `{partyId}:{toUserId}`)
end

-- 출발 티켓

function RaidPartyStore.getTicket(userId: number): (boolean, any)
	return getFrom("Tickets", tostring(userId))
end

function RaidPartyStore.setTicket(userId: number, ticket: { [string]: any }): boolean
	return setIn("Tickets", tostring(userId), ticket, TICKET_TTL)
end

function RaidPartyStore.updateTicket(userId: number, transform: (any) -> any): (boolean, any)
	return updateIn("Tickets", tostring(userId), TICKET_TTL, transform)
end

function RaidPartyStore.removeTicket(userId: number): boolean
	return removeFrom("Tickets", tostring(userId))
end

-- 매치

function RaidPartyStore.getMatch(matchId: string): (boolean, any)
	return getFrom("Matches", matchId)
end

function RaidPartyStore.setMatch(match: { [string]: any }): boolean
	return setIn("Matches", match.MatchId, match, MATCH_TTL)
end

function RaidPartyStore.updateMatch(matchId: string, transform: (any) -> any): (boolean, any)
	return updateIn("Matches", matchId, MATCH_TTL, transform)
end

function RaidPartyStore.setServerMatch(privateServerId: string, matchId: string): boolean
	return setIn("ServerMatch", privateServerId, matchId, MATCH_TTL)
end

function RaidPartyStore.getServerMatch(privateServerId: string): (boolean, string?)
	local ok, value = getFrom("ServerMatch", privateServerId)
	if ok and typeof(value) == "string" then
		return true, value
	end
	return ok, nil
end

-- 알림. 실패해도 하트비트·재조회로 결국 따라잡으므로 상태를 바꾸지 않습니다.
local publishWindowStart = os.clock()
local publishCount = 0

function RaidPartyStore.publish(message: { [string]: any }): boolean
	local now = os.clock()
	if now - publishWindowStart >= 60 then
		publishWindowStart = now
		publishCount = 0
	end
	-- 서버당 분당 발송 한도(150 + 60 × 접속자)보다 낮게 유지합니다.
	if publishCount >= 100 + 30 * #Players:GetPlayers() then
		return false
	end
	publishCount += 1
	local ok, err = pcall(function()
		MessagingService:PublishAsync(TOPIC, message)
	end)
	if not ok then
		warn(`[RaidPartyStore] 알림 발송 실패: {err}`)
	end
	return ok
end

function RaidPartyStore.subscribe(handler: (message: { [string]: any }) -> ()): boolean
	local ok, err = pcall(function()
		MessagingService:SubscribeAsync(TOPIC, function(packet: any)
			local data = if typeof(packet) == "table" then packet.Data else nil
			if typeof(data) == "table" then
				handler(data)
			end
		end)
	end)
	if not ok then
		warn(`[RaidPartyStore] 알림 구독 실패: {err}`)
	end
	return ok
end

return RaidPartyStore
