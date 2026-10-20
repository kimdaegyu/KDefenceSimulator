--!strict
--[[
	LoadingPolicy
	역할: 로딩 완료·실패·재시도·중복 요청 판단. Roblox 서비스에 의존하지 않습니다.

	준비 완료는 아래를 모두 만족할 때만 허용합니다.
	- 제한 시간 안에 끝남 (시간 초과는 성공이 아닙니다)
	- 필수 콘텐츠가 각각 Success
	- 현재 입장 식별자와 매치 토큰이 일치
	- 서버 데이터·지역·유닛 복제 상태가 준비됨
	- 신호를 보낸 플레이어가 매치 오너

	클라이언트 준비 신호는 전투 시작 시점만 알립니다.
	보상, 스테이지 해금, 저장 데이터 권한은 이 신호로 바뀌지 않습니다.

	매치 대기 정책:
	이 프로젝트의 인게임 이동은 플레이어 한 명의 솔로 세션입니다.
	준비 신호가 필요한 사람은 입장 시 정한 매치 오너뿐입니다.
	다른 플레이어가 응답하지 않아도 오너를 무한히 기다리지 않습니다.
	오너가 제한 시간 안에 준비되지 않으면 매치를 시작하지 않습니다.
]]

export type ContentKind = "Mesh" | "Texture" | "Animation" | "CombatEffect" | "AreaImage" | "Portrait" | "Sound" | "LoadingArt"

export type ContentItem = {
	Id: string,
	Required: boolean,
	Kind: ContentKind,
}

export type PreloadEvaluation = {
	Ok: boolean,
	Reason: string,
	Requested: number,
	Succeeded: number,
	Failed: number,
	FailedIds: { string },
}

export type ReadyClaim = {
	EntryId: string,
	CurrentEntryId: string,
	MatchToken: number,
	CurrentMatchToken: number,
	PlayerUserId: number,
	OwnerUserId: number,
	AlreadyStarted: boolean,
	AlreadyFailed: boolean,
	ServerDataReady: boolean,
	ServerAreaReady: boolean,
	UnitsReplicated: boolean,
}

local LoadingPolicy = {}

LoadingPolicy.Phase = {
	LobbyPreparing = "LobbyPreparing",
	SavingProgress = "SavingProgress",
	Traveling = "Traveling",
	PreparingArea = "PreparingArea",
	PreparingUnits = "PreparingUnits",
	PreparingBattle = "PreparingBattle",
	Failed = "Failed",
}

LoadingPolicy.FallbackText = {
	LobbyPreparing = "로비를 준비하고 있습니다",
	SavingProgress = "진행 정보를 저장하고 있습니다",
	Traveling = "전장으로 이동하고 있습니다",
	PreparingArea = "지역을 준비하고 있습니다",
	PreparingUnits = "유닛을 준비하고 있습니다",
	PreparingBattle = "전투를 준비하고 있습니다",
	Failed = "불러오기를 마치지 못했습니다",
	Retry = "다시 시도",
	ReturnLobby = "로비로 돌아가기",
	ErrorCode = "오류 코드 {code}",
}

local REQUIRED_KIND: { [string]: boolean } = {
	Mesh = true,
	Texture = true,
	Animation = true,
	CombatEffect = true,
	AreaImage = true,
}

function LoadingPolicy.isRequiredKind(kind: string): boolean
	return REQUIRED_KIND[kind] == true
end

function LoadingPolicy.addUnique(target: { number }, seen: { [number]: boolean }, unitId: number)
	if unitId <= 0 or seen[unitId] then
		return
	end
	seen[unitId] = true
	table.insert(target, unitId)
end

function LoadingPolicy.dedupeContent(items: { ContentItem }): { ContentItem }
	local order: { string } = {}
	local byId: { [string]: ContentItem } = {}
	for _, item in items do
		if item.Id == "" then
			continue
		end
		local existing = byId[item.Id]
		if existing == nil then
			local copy = {
				Id = item.Id,
				Required = item.Required,
				Kind = item.Kind,
			}
			byId[item.Id] = copy
			table.insert(order, item.Id)
		elseif item.Required and not existing.Required then
			existing.Required = true
			existing.Kind = item.Kind
		end
	end

	local result: { ContentItem } = {}
	for _, id in order do
		local item = byId[id]
		if item ~= nil then
			table.insert(result, item)
		end
	end
	return result
end

function LoadingPolicy.replicationReady(requiredUnitIds: { number }, presentNames: { [string]: boolean }): (boolean, { string })
	local missing: { string } = {}
	for _, unitId in requiredUnitIds do
		local name = tostring(unitId)
		if presentNames[name] ~= true then
			table.insert(missing, name)
		end
	end
	return #missing == 0, missing
end

-- 초상화 로딩은 모델 복제를 대신하지 않습니다.
function LoadingPolicy.portraitSatisfiesModel(_portraitLoaded: boolean, modelPresent: boolean): boolean
	return modelPresent
end

function LoadingPolicy.evaluatePreload(
	items: { ContentItem },
	statuses: { [string]: string },
	timedOut: boolean
): PreloadEvaluation
	local requested = #items
	local succeeded = 0
	local failed = 0
	local failedIds: { string } = {}
	local requiredIncomplete = false

	for _, item in items do
		local status = statuses[item.Id]
		if status == "Success" then
			succeeded += 1
		elseif item.Required then
			failed += 1
			requiredIncomplete = true
			table.insert(failedIds, item.Id)
		elseif status ~= nil then
			table.insert(failedIds, item.Id)
		end
	end

	if timedOut then
		return {
			Ok = false,
			Reason = "LD-TIMEOUT",
			Requested = requested,
			Succeeded = succeeded,
			Failed = failed,
			FailedIds = failedIds,
		}
	end

	if requiredIncomplete then
		return {
			Ok = false,
			Reason = "LD-CONTENT",
			Requested = requested,
			Succeeded = succeeded,
			Failed = failed,
			FailedIds = failedIds,
		}
	end

	return {
		Ok = true,
		Reason = "",
		Requested = requested,
		Succeeded = succeeded,
		Failed = 0,
		FailedIds = failedIds,
	}
end

function LoadingPolicy.canApproveStart(claim: ReadyClaim): (boolean, string)
	if claim.AlreadyStarted then
		return false, "already-started"
	end
	if claim.AlreadyFailed then
		return false, "already-failed"
	end
	if claim.EntryId == "" or claim.EntryId ~= claim.CurrentEntryId then
		return false, "stale-entry"
	end
	if claim.MatchToken ~= claim.CurrentMatchToken then
		return false, "stale-token"
	end
	if claim.PlayerUserId ~= claim.OwnerUserId then
		return false, "not-owner"
	end
	if not claim.ServerDataReady then
		return false, "data"
	end
	if not claim.ServerAreaReady then
		return false, "area"
	end
	if not claim.UnitsReplicated then
		return false, "replication"
	end
	return true, ""
end

function LoadingPolicy.ownerMustReady(playerUserId: number, ownerUserId: number): boolean
	return playerUserId == ownerUserId
end

function LoadingPolicy.allowContentAttempt(attempt: number, maxAttempts: number): boolean
	return attempt >= 1 and attempt <= maxAttempts
end

-- 이동이 진행 중이면 시간이 지나도 새 요청을 받지 않습니다.
function LoadingPolicy.allowNewTravelRequest(travelInProgress: boolean): boolean
	return not travelInProgress
end

function LoadingPolicy.formatError(code: string, message: string): string
	return `{code}|{message}`
end

function LoadingPolicy.splitError(payload: string): (string, string)
	local code, message = string.match(payload, "^([%w%-]+)|(.*)$")
	if code == nil or message == nil or string.sub(code, 1, 3) ~= "LD-" then
		return "LD-TELEPORT", payload
	end
	return code, message
end

function LoadingPolicy.streamingBlocksStart(streamingEnabled: boolean, streamReady: boolean): boolean
	return streamingEnabled and not streamReady
end

return LoadingPolicy
