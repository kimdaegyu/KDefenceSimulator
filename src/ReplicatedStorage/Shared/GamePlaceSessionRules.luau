--!strict
--[[
	GamePlaceSessionRules
	역할: Game Place 입장 격리의 순수 정책입니다. 저장소와 텔레포트 API 에 의존하지 않습니다.

	개인(일반·나이트·속성·이벤트) 세션은 소유자 1명, Raid 세션은 출발 때 서버가 확정한 1~4명입니다.
	입장 권한은 이 기록의 UserId·목적지·상태로만 결정합니다. TeleportData 는 기록을 찾는 힌트입니다.
	예약 서버 라우팅은 ReservedServerId 와 레거시 접근 코드 중 하나만 고릅니다.
]]

export type Kind = "Personal" | "Raid"

export type Route = {
	Field: "ReservedServerId" | "ReservedServerAccessCode",
	Value: string,
}

export type TravelState = {
	Attempts: number,
	Pending: boolean,
}

export type Decision = {
	Admit: boolean,
	StartCombat: boolean,
	Reason: string,
}

local GamePlaceSessionRules = {}

GamePlaceSessionRules.Kind = {
	Personal = "Personal" :: Kind,
	Raid = "Raid" :: Kind,
}

-- 이동 재시도(실패 호출·TeleportInitFailed)와 로딩을 포함합니다. 재접속 창이 아닙니다.
GamePlaceSessionRules.ArrivalWindowSeconds = 180
GamePlaceSessionRules.SessionTtlSeconds = 60 * 60
GamePlaceSessionRules.MaxTravelAttempts = 3
GamePlaceSessionRules.MaxReturnAttempts = 3
GamePlaceSessionRules.PersonalCapacity = 1
GamePlaceSessionRules.RaidCapacity = 4

local OPEN_STATES: { [string]: boolean } = {
	Preparing = true,
	Departing = true,
	Active = true,
}

local PERSONAL_TYPES: { [string]: boolean } = {
	Normal = true,
	Night = true,
	Element = true,
	Event = true,
}

function GamePlaceSessionRules.isPersonalAreaType(areaType: string): boolean
	return PERSONAL_TYPES[areaType] == true
end

function GamePlaceSessionRules.capacity(kind: Kind): number
	if kind == "Raid" then
		return GamePlaceSessionRules.RaidCapacity
	end
	return GamePlaceSessionRules.PersonalCapacity
end

local function copyIds(source: { number }): { number }
	local ids = {}
	local seen: { [number]: boolean } = {}
	for _, userId in source do
		if typeof(userId) == "number" and userId > 0 and userId == math.floor(userId) and seen[userId] ~= true then
			seen[userId] = true
			table.insert(ids, userId)
		end
	end
	return ids
end

local function contains(ids: { number }, userId: number): boolean
	for _, entry in ids do
		if entry == userId then
			return true
		end
	end
	return false
end

-- 새 플레이는 새 식별자입니다. guid 는 호출자가 서버에서 만든 값만 넘깁니다.
function GamePlaceSessionRules.createPersonal(input: {
	SessionId: string,
	ServerId: string,
	UserId: number,
	AreaId: number,
	Stage: number,
	AreaType: string,
	PlaceId: number,
	Now: number,
}): { [string]: any }?
	if not GamePlaceSessionRules.isPersonalAreaType(input.AreaType) then
		return nil
	end
	if input.SessionId == "" or input.ServerId == "" or input.UserId <= 0 then
		return nil
	end
	local now = input.Now
	return {
		SessionId = input.SessionId,
		Kind = "Personal",
		PlaceId = input.PlaceId,
		ReservedServerId = input.ServerId,
		PrivateServerId = input.ServerId,
		AreaId = input.AreaId,
		Stage = input.Stage,
		AreaType = input.AreaType,
		AllowedUserIds = { input.UserId },
		CreatedAt = now,
		ExpiresAt = now + GamePlaceSessionRules.SessionTtlSeconds,
		ArrivalDeadline = now + GamePlaceSessionRules.ArrivalWindowSeconds,
		State = "Preparing",
		AttemptKey = input.SessionId,
		ArrivedUserIds = {},
	}
end

function GamePlaceSessionRules.createRaid(input: {
	SessionId: string,
	ServerId: string,
	PartyId: string,
	AreaId: number,
	Stage: number,
	PlaceId: number,
	Roster: { number },
	Now: number,
}): { [string]: any }?
	local allowed = copyIds(input.Roster)
	if #allowed < 1 or #allowed > GamePlaceSessionRules.RaidCapacity then
		return nil
	end
	if input.SessionId == "" or input.ServerId == "" then
		return nil
	end
	local now = input.Now
	return {
		SessionId = input.SessionId,
		Kind = "Raid",
		PartyId = input.PartyId,
		PlaceId = input.PlaceId,
		ReservedServerId = input.ServerId,
		PrivateServerId = input.ServerId,
		AreaId = input.AreaId,
		Stage = input.Stage,
		AreaType = "Raid",
		AllowedUserIds = allowed,
		CreatedAt = now,
		ExpiresAt = now + GamePlaceSessionRules.SessionTtlSeconds,
		ArrivalDeadline = now + GamePlaceSessionRules.ArrivalWindowSeconds,
		State = "Departing",
		AttemptKey = input.SessionId,
		ArrivedUserIds = {},
	}
end

-- 진행 중인 같은 이동이면 새 세션을 만들지 않습니다.
function GamePlaceSessionRules.reuseTravel(travelInProgress: boolean): boolean
	return travelInProgress
end

-- ReservedServerId 가 있으면 그것만 씁니다. 없는 저장 기록만 레거시 접근 코드를 씁니다.
function GamePlaceSessionRules.routeOf(record: any): Route?
	if typeof(record) ~= "table" then
		return nil
	end
	local reserved = record.ReservedServerId
	if typeof(reserved) == "string" and reserved ~= "" then
		return { Field = "ReservedServerId", Value = reserved }
	end
	local accessCode = record.AccessCode
	if typeof(accessCode) == "string" and accessCode ~= "" then
		return { Field = "ReservedServerAccessCode", Value = accessCode }
	end
	return nil
end

function GamePlaceSessionRules.sameDestination(left: any, right: any): boolean
	local leftRoute = GamePlaceSessionRules.routeOf(left)
	local rightRoute = GamePlaceSessionRules.routeOf(right)
	if leftRoute == nil or rightRoute == nil then
		return false
	end
	return leftRoute.Field == rightRoute.Field and leftRoute.Value == rightRoute.Value
end

-- 지정한 서버가 없거나 이미 닫힌 경우입니다. 같은 ID 재시도로는 돌아가지 못합니다.
function GamePlaceSessionRules.destinationMissing(resultName: string?, message: string?): boolean
	if resultName == "GameNotFound" or resultName == "GameEnded" then
		return true
	end
	if typeof(message) ~= "string" or message == "" then
		return false
	end
	local text = string.lower(message)
	return string.find(text, "gamenotfound", 1, true) ~= nil
		or string.find(text, "gameended", 1, true) ~= nil
		or string.find(text, "game not found", 1, true) ~= nil
		or string.find(text, "no longer available", 1, true) ~= nil
		or string.find(text, "does not exist", 1, true) ~= nil
		or string.find(text, "instance not found", 1, true) ~= nil
end

-- TeleportAsync 의 동기 실패 문자열과 TeleportInitFailed 의 TeleportResult 를 같은 기준으로 나눕니다.
-- Retryable/Busy 만 같은 목적지로 다시 보냅니다. 인원 초과·서버 종료는 목적지를 바꾸기 전에 도착자가 있는지 봅니다.
function GamePlaceSessionRules.classifyTeleport(resultName: string?, message: string?): string
	if resultName == "Unauthorized" then
		return "Unauthorized"
	end
	if resultName == "GameFull" then
		return "Full"
	end
	if GamePlaceSessionRules.destinationMissing(resultName, message) then
		return "DestinationGone"
	end
	if typeof(message) == "string" and message ~= "" then
		local text = string.lower(message)
		if string.find(text, "gamefull", 1, true) ~= nil or string.find(text, "game is full", 1, true) ~= nil
			or string.find(text, "server is full", 1, true) ~= nil then
			return "Full"
		end
		if string.find(text, "unauthorized", 1, true) ~= nil or string.find(text, "not authorized", 1, true) ~= nil then
			return "Unauthorized"
		end
	end
	if resultName == "Flooded" or resultName == "IsTeleporting" or GamePlaceSessionRules.teleportBusy(message) then
		return "Busy"
	end
	return "Retryable"
end

-- 같은 목적지로 잠시 뒤 다시 보낼 수 있는 실패입니다. 서버가 없어진 것과 다릅니다.
function GamePlaceSessionRules.teleportBusy(message: string?): boolean
	if typeof(message) ~= "string" or message == "" then
		return false
	end
	local text = string.lower(message)
	return string.find(text, "could not finish loading", 1, true) ~= nil
		or string.find(text, "previous teleport", 1, true) ~= nil
		or string.find(text, "still processing", 1, true) ~= nil
		or string.find(text, "in processing", 1, true) ~= nil
		or string.find(text, "currently teleporting", 1, true) ~= nil
		or string.find(text, "teleport in progress", 1, true) ~= nil
end

-- 한 번에 하나의 재시도만 예약합니다. TeleportAsync 실패와 TeleportInitFailed 가 같은 상태를 봅니다.
function GamePlaceSessionRules.failTravel(state: TravelState, maxAttempts: number): (string, TravelState)
	if state.Pending then
		return "ignore", state
	end
	if state.Attempts >= maxAttempts then
		return "giveup", { Attempts = state.Attempts, Pending = false }
	end
	return "retry", { Attempts = state.Attempts + 1, Pending = true }
end

-- 서버가 바뀌어 세션이 맞지 않는 정상 복구는 로비 이동이 실패해도 Kick 하지 않습니다.
-- 권한 없는 입장(NotAllowed, Tampered, Capacity)은 기존처럼 재시도 후 Kick 합니다.
function GamePlaceSessionRules.keepsPlayerOnReturnFailure(reason: string?): boolean
	return reason == "ServerMismatch"
		or reason == "NotReserved"
		or reason == "PlaceMismatch"
		or reason == "Missing"
		or reason == "Expired"
		or reason == "Reconnect"
		or reason == "Store"
		or reason == "Ended"
		or reason == "MatchEnded"
end

function GamePlaceSessionRules.returnAction(attempts: number, maxAttempts: number, reason: string?): string
	if attempts < maxAttempts then
		return "Teleport"
	end
	if GamePlaceSessionRules.keepsPlayerOnReturnFailure(reason) then
		return "Stop"
	end
	return "Kick"
end

-- 도착한 사람이 있거나 이미 진행·종료된 기록은 실패 정리가 지우지 않습니다.
function GamePlaceSessionRules.mayRetire(record: any): boolean
	if typeof(record) ~= "table" then
		return false
	end
	if record.State == "Active" or record.State == "Ended" then
		return false
	end
	if typeof(record.ArrivedUserIds) == "table" and #record.ArrivedUserIds > 0 then
		return false
	end
	return record.State == "Preparing" or record.State == "Departing"
end

-- 첫 입장으로 명단을 비우지 않습니다. 상태는 진행으로 바뀌고 도착자만 추가됩니다.
function GamePlaceSessionRules.noteArrival(record: { [string]: any }, userId: number): { [string]: any }
	local nextRecord = table.clone(record)
	local arrived: { number } = {}
	if typeof(record.ArrivedUserIds) == "table" then
		for _, entry in record.ArrivedUserIds do
			if typeof(entry) == "number" then
				table.insert(arrived, entry)
			end
		end
	end
	if not contains(arrived, userId) then
		table.insert(arrived, userId)
	end
	nextRecord.ArrivedUserIds = arrived
	if nextRecord.State ~= "Ended" then
		nextRecord.State = "Active"
	end
	return nextRecord
end

local function allowedIds(record: any): { number }?
	if typeof(record.AllowedUserIds) == "table" then
		return copyIds(record.AllowedUserIds)
	end
	if typeof(record.Roster) == "table" then
		local ids = {}
		for _, entry in record.Roster do
			if typeof(entry) == "table" and typeof(entry.UserId) == "number" then
				table.insert(ids, entry.UserId)
			end
		end
		return copyIds(ids)
	end
	return nil
end

function GamePlaceSessionRules.playerMessage(reason: string): (string, string)
	if reason == "Store" then
		return "LD-ENTRY", "입장 기록을 확인하지 못했습니다. 로비로 돌아갑니다."
	end
	if reason == "Expired" then
		return "LD-ENTRY", "입장 시간이 지났습니다. 로비로 돌아갑니다."
	end
	if reason == "Reconnect" then
		return "LD-ENTRY", "이 전투에 다시 접속할 수 없습니다. 로비로 돌아갑니다."
	end
	if reason == "NotReserved" then
		return "LD-ENTRY", "지정된 전투 서버가 아닙니다. 로비로 돌아갑니다."
	end
	if reason == "LeftTransfer" then
		return "LD-ENTRY", "파티에서 나간 뒤에는 이 이동에 합류할 수 없습니다. 로비로 돌아갑니다."
	end
	return "LD-ENTRY", "이 전투에 입장할 수 없습니다. 로비로 돌아갑니다."
end

function GamePlaceSessionRules.evaluate(input: {
	Record: any,
	UserId: number,
	PlaceId: number,
	PrivateServerId: string,
	PrivateServerOwnerId: number,
	Now: number,
	AlreadyArrived: boolean,
	CombatStarted: boolean,
}): Decision
	local deny = function(reason: string): Decision
		return { Admit = false, StartCombat = false, Reason = reason }
	end
	if input.PrivateServerId == "" or input.PrivateServerOwnerId ~= 0 then
		return deny("NotReserved")
	end
	local record = input.Record
	if typeof(record) ~= "table" then
		return deny("Missing")
	end
	local kind = record.Kind
	if kind ~= "Personal" and kind ~= "Raid" then
		if typeof(record.Roster) == "table" then
			kind = "Raid"
		else
			return deny("Tampered")
		end
	end
	local serverId = if typeof(record.PrivateServerId) == "string" then record.PrivateServerId else ""
	if serverId == "" or serverId ~= input.PrivateServerId then
		return deny("ServerMismatch")
	end
	if typeof(record.PlaceId) == "number" and record.PlaceId ~= input.PlaceId then
		return deny("PlaceMismatch")
	end
	local allowed = allowedIds(record)
	if allowed == nil then
		return deny("Tampered")
	end
	local limit = GamePlaceSessionRules.capacity(kind :: Kind)
	if kind == "Personal" and #allowed ~= 1 then
		return deny("Capacity")
	end
	if #allowed < 1 or #allowed > limit then
		return deny("Capacity")
	end
	if not contains(allowed, input.UserId) then
		return deny("NotAllowed")
	end
	local state = if typeof(record.State) == "string" then record.State else ""
	if state == "Ended" or OPEN_STATES[state] ~= true then
		return deny("Ended")
	end
	local expiresAt = tonumber(record.ExpiresAt)
	if expiresAt ~= nil and input.Now >= expiresAt and input.AlreadyArrived ~= true then
		return deny("Expired")
	end
	local createdAt = tonumber(record.CreatedAt) or 0
	local deadline = tonumber(record.ArrivalDeadline) or (createdAt + 60)
	if kind == "Personal" and input.AlreadyArrived then
		return deny("Reconnect")
	end
	if input.Now >= deadline and input.AlreadyArrived ~= true then
		return deny("Expired")
	end
	return {
		Admit = true,
		StartCombat = input.CombatStarted ~= true,
		Reason = "Ok",
	}
end

-- Studio 단독 실행만 예외입니다. 라이브 서버나 예약 서버에는 적용하지 않습니다.
function GamePlaceSessionRules.allowStudioBypass(isStudio: boolean, studioTestEnabled: boolean, privateServerId: string): boolean
	return isStudio == true and studioTestEnabled == true and privateServerId == ""
end

return GamePlaceSessionRules
