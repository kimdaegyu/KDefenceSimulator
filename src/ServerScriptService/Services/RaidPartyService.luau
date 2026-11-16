--!strict
--[[
	RaidPartyService (Server, Lobby Place)
	역할: 레이드 파티 모집·대기실·초대·출발·재접속을 처리합니다.
	- 파티 상태의 기준은 RaidPartyStore(MemoryStore)입니다. 이 서버는 목록·파티 캐시만 들고 있고,
	  MessagingService 알림을 받으면 저장소를 다시 읽습니다.
	- 모든 변경은 UpdateAsync 안에서 RaidPartyRules 로만 합니다. 마지막 자리 동시 참가, 나가기·출발 경합,
	  중복 출발은 저장소 쪽에서 한 번만 성공합니다.
	- 클라이언트는 정원·권한·준비·비용을 정하지 않습니다. 요청은 항상 서버에서 다시 검증합니다.
	- 출발: 방장 서버가 예약 서버 식별자를 만들고 매치 기록을 쓴 뒤 파티를 Departed 로 바꿉니다.
	  각 로비 서버는 알림을 받아 자기 서버에 있는 명단 유저만 같은 예약 서버로 보냅니다.
	  이미 저장된 접근 코드만 레거시 이동에 쓰고, 새 매치에는 접근 코드를 만들지 않습니다.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local TeleportService = game:GetService("TeleportService")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local Enums = require(Shared:WaitForChild("Enums"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local RaidPartyRules = require(Shared:WaitForChild("RaidPartyRules"))
local RaidContinuationRules = require(Shared:WaitForChild("RaidContinuationRules"))
local RaidDeck = require(Shared:WaitForChild("RaidDeck"))
local GamePlaceSessionRules = require(Shared:WaitForChild("GamePlaceSessionRules"))
local LoadingDiagnostics = require(Shared:WaitForChild("LoadingDiagnostics"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local BoundedCache = require(Util:WaitForChild("BoundedCache"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local PlaceTeleportUtil = require(Services:WaitForChild("PlaceTeleportUtil"))
local RaidPartyStore = require(Services:WaitForChild("RaidPartyStore"))
local RaidSettlementService = require(Services:WaitForChild("RaidSettlementService"))
local AreaTeleportService = require(Services:WaitForChild("AreaTeleportService"))
local DeckService = require(Services:WaitForChild("DeckService"))
local DepartureLedger = require(Services:WaitForChild("DepartureLedger"))
local RequestGate = require(Services:WaitForChild("RequestGate"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))

type Party = RaidPartyRules.Party
type Summary = RaidPartyRules.Summary
type Result = { [string]: any }

local REMOTE_FOLDER_NAME = "RaidPartyRemotes"
local LIST_CACHE_SECONDS = IngameConstants.RaidPartyList.CacheSeconds
local PRESENCE_REFRESH_SECONDS = 30
-- 같은 로비 서버의 다른 플레이어를 초대 목록에 올립니다. 50인 서버에서 자신은 빠집니다.
local MAX_INVITE_CANDIDATES = 49
-- 허용 액션과 쿨다운(초)입니다. 이 표에 없는 액션은 기록 없이 거절합니다.
local ACTIONS: { [string]: number } = {
	GetState = 0.3,
	List = 1.5,
	QuickPick = 1.5,
	Create = 0.3,
	Join = 0.3,
	Leave = 0.3,
	Ready = 0.3,
	SetDestination = 0.3,
	SetVisibility = 0.3,
	SetTitle = 0.3,
	TransferLeadership = 0.3,
	Depart = 0.3,
	InviteCandidates = 3,
	Invite = 0.8,
	ProfileInviteStatus = 0,
	ProfileInvite = 0.8,
	LaunchCode = 2,
	InviteAnswer = 0.3,
	RetryMatch = 0.3,
	DismissTicket = 0.3,
	TeleportGuiReady = 0,
}
-- 유저당 전체 요청 한도: 순간 20회, 이후 초당 4회(분당 240회). 목록 자동 갱신·초대·준비·출발·재접속 흐름은
-- 분당 수십 회 이하라 막히지 않습니다.
local REQUEST_BURST = 20
local REQUEST_REFILL_PER_SECOND = 4
local MAX_ACTION_LENGTH = 32
-- 저장소 오류 때 화면 표시에만 쓰는 캐시 유효 시간과 조회 캐시 최대 개수입니다.
local PARTY_FALLBACK_SECONDS = 30
local PARTY_CACHE_MAX = 128
local SWEEP_SECONDS = 30
local DIAGNOSTIC_SECONDS = 60
-- 목록 인덱스는 내용이 같으면 이 간격으로만 다시 씁니다(ListStaleSeconds 45초 안에 갱신).
local INDEX_REFRESH_SECONDS = 24
-- 물리 TTL 을 다시 맞출 차이(초)입니다.
local TTL_SLACK_SECONDS = 30

local Reason = RaidPartyRules.Reason
local Config = RaidPartyRules.Config
local CloseReason = RaidPartyRules.CloseReason

local RaidPartyService = {}

local isInitialized = false
local requestRemote: RemoteFunction? = nil
local pushRemote: RemoteEvent? = nil
-- 이 서버에 있는 유저 → 소속 파티 ID
local localParty: { [number]: string } = {}
local pushedVersion: { [Player]: string } = {}
local departingPlayers: { [Player]: {
	MatchId: string,
	Options: TeleportOptions,
	Attempts: number,
	Pending: boolean,
	Deadline: number,
	PartyId: string,
	ServerId: string,
} } = {}
type GroupDepart = {
	MatchId: string,
	Options: TeleportOptions,
	Attempts: number,
	Pending: boolean,
	Failed: boolean,
	FailDelay: number,
	Deadline: number,
	PartyId: string,
	ServerId: string,
}
-- 같은 로비에 있는 명단은 예약 서버를 한 번의 TeleportAsync 로만 만듭니다.
local groupDepartures: { [string]: GroupDepart } = {}
local departLocks: { [string]: boolean } = {}
local teleportGuiReady: { [Player]: boolean } = {}
local presenceAt: { [Player]: number } = {}
local listCache: { At: number, Items: { Summary } } = { At = -math.huge, Items = {} }
local indexState: { [string]: { At: number, Sig: string } } = {}
local expiryCloses = 0
local handleDepartureRef: (partyId: string, matchId: string) -> boolean

local function hasLocalMember(partyId: string): boolean
	for _, localId in localParty do
		if localId == partyId then
			return true
		end
	end
	return false
end

local requestGate: RequestGate.RequestGate<Player> = RequestGate.new({
	Actions = ACTIONS,
	Capacity = REQUEST_BURST,
	RefillPerSecond = REQUEST_REFILL_PER_SECOND,
	MaxActionLength = MAX_ACTION_LENGTH,
	Clock = os.clock,
})

-- 이 서버에서 같은 출발의 저장 확인을 몇 번까지 다시 할지입니다. 넘기면 그 인원만 파티에서 빼고 예약은 유지합니다.
local MAX_DEPART_SAVE_TRIES = 3
local departSaveTries: { [string]: number } = {}

-- 출발 처리: 진행 중 작업과 완료 기록을 나눕니다. 완료 기록은 티켓 복귀 기간 동안만 남깁니다.
local departures = DepartureLedger.new({
	Clock = os.clock,
	DoneSeconds = Config.DepartedKeepSeconds,
	JobTimeoutSeconds = 60,
	MaxDone = 512,
})

-- 파티 조회 캐시입니다. 이 서버 멤버가 있거나 출발 처리 중인 파티는 개수 상한으로 내보내지 않습니다.
-- 저장소 오류 때 화면 표시용 fallback 으로만 쓰고, 참가·출발·보상 권한 판단에는 쓰지 않습니다.
local partyCache: BoundedCache.BoundedCache<string, Party> = BoundedCache.new({
	Ttl = PARTY_FALLBACK_SECONDS,
	MaxEntries = PARTY_CACHE_MAX,
	Clock = os.clock,
	IsPinned = function(partyId: string): boolean
		return hasLocalMember(partyId) or departures:inProgress(partyId)
	end,
})

local function now(): number
	return TimeUtil.getCurrentUnixTime()
end

local function stageTier(areaId: number, stage: number): number?
	local area = AreaData.getArea(areaId)
	if area == nil or area.AreaType ~= Enums.AreaType.Raid then
		return nil
	end
	local entry = AreaStageData.getStage(areaId, stage)
	return if entry ~= nil then entry.TowerTier else nil
end

local function readInt(value: unknown): number?
	if typeof(value) ~= "number" or value ~= value then
		return nil
	end
	return math.floor(value)
end

local function readString(value: unknown, maxLength: number): string?
	if typeof(value) ~= "string" or #value == 0 or #value > maxLength then
		return nil
	end
	return value
end

local function fail(reason: string, extra: { [string]: any }?): Result
	local result: Result = { Ok = false, Reason = reason }
	if extra ~= nil then
		for key, value in extra do
			result[key] = value
		end
	end
	return result
end

local function displayName(player: Player): string
	return if player.DisplayName ~= "" then player.DisplayName else player.Name
end

local function memberInput(player: Player): RaidPartyRules.MemberInput?
	local data = PlayerDataService.get(player)
	if data == nil then
		return nil
	end
	return {
		UserId = player.UserId,
		Name = player.Name,
		DisplayName = displayName(player),
		TowerTier = TowerTierUtil.getTowerTier(data),
		DeckReady = DeckRules.canEnterRaid(data),
	}
end

local function readParty(value: any): Party?
	if typeof(value) ~= "table" or typeof(value.Id) ~= "string" or typeof(value.Members) ~= "table" then
		return nil
	end
	return value :: Party
end

local function partyView(party: Party?): any
	if party == nil then
		return nil
	end
	local members = {}
	for _, member in party.Members do
		table.insert(members, {
			UserId = member.UserId,
			Name = member.Name,
			DisplayName = member.DisplayName,
			Ready = member.Ready,
			Connected = member.Connected,
			TowerTier = member.TowerTier,
			DeckReady = member.DeckReady,
			JoinSeq = member.JoinSeq,
			IsLeader = member.UserId == party.LeaderUserId,
		})
	end
	table.sort(members, function(a, b)
		return a.JoinSeq < b.JoinSeq
	end)
	-- 만료 안내는 서버가 정한 시각만 보냅니다. 클라이언트는 표시만 하고 시각을 보내지 않습니다.
	local expiresAt, expireReason = RaidPartyRules.expiryOf(party)
	local titleMode, customTitle = RaidPartyRules.publicTitle(party)
	return {
		Id = party.Id,
		Version = party.Version,
		State = party.State,
		LeaderUserId = party.LeaderUserId,
		AreaId = party.AreaId,
		Stage = party.Stage,
		Visibility = party.Visibility,
		TitleMode = titleMode,
		CustomTitle = if titleMode == "Custom" then customTitle else nil,
		TitleReviewed = titleMode == "Custom",
		TitleNeedsReview = party.TitleNeedsReview == true,
		Members = members,
		Occupied = #party.Members,
		MaxMembers = Config.MaxMembers,
		ExpiresAt = if party.State == RaidPartyRules.State.Waiting then expiresAt else nil,
		ExpireReason = expireReason,
		WarnSeconds = Config.ExpiryWarningSeconds,
	}
end

local function push(player: Player, payload: { [string]: any })
	local remote = pushRemote
	if remote ~= nil and player.Parent ~= nil then
		remote:FireClient(player, payload)
	end
end

local function pushParty(player: Player, party: Party?)
	local key = if party ~= nil then `{party.Id}:{party.Version}:{party.State}` else "none"
	if pushedVersion[player] == key then
		return
	end
	pushedVersion[player] = key
	push(player, { K = "State", Party = partyView(party) })
end

-- 같은 파티·매치 출발은 진행 중이거나 끝났으면 다시 시작하지 않습니다.
local function startDeparture(partyId: string, matchId: string)
	if matchId == "" then
		return
	end
	local token = departures:begin(partyId, matchId)
	if token == nil then
		return
	end
	task.spawn(function()
		local ok, success = pcall(handleDepartureRef, partyId, matchId)
		if not ok then
			warn(`[RaidPartyService] 출발 {matchId} 처리 오류: {success}`)
		end
		departures:finish(partyId, matchId, token, ok and success == true)
	end)
end

-- 이 서버에 있는 파티 멤버에게 최신 상태를 보냅니다. 파티에서 빠진 유저는 소속을 지웁니다.
local function applyPartyLocally(partyId: string, party: Party?)
	if party ~= nil and party.State ~= RaidPartyRules.State.Closed then
		partyCache:set(partyId, party)
	else
		partyCache:remove(partyId)
		indexState[partyId] = nil
	end
	for userId, localId in localParty do
		if localId ~= partyId then
			continue
		end
		local player = Players:GetPlayerByUserId(userId)
		if player == nil then
			continue
		end
		local stillMember = party ~= nil
			and party.State == RaidPartyRules.State.Waiting
			and RaidPartyRules.findMember(party, userId) ~= nil
		if stillMember then
			pushParty(player, party)
		elseif party ~= nil and party.State == RaidPartyRules.State.Departed then
			-- 출발 알림이 유실돼도 공유 상태만으로 출발을 처리합니다(같은 출발은 한 번만).
			if party.MatchId ~= "" then
				startDeparture(partyId, party.MatchId)
			end
			continue
		else
			localParty[userId] = nil
			pushParty(player, nil)
			local closeReason = if party ~= nil and party.State == RaidPartyRules.State.Closed then party.CloseReason else ""
			if closeReason == CloseReason.Disbanded or closeReason == CloseReason.IdleExpired or closeReason == CloseReason.MaxAgeExpired then
				push(player, { K = "Notice", Code = closeReason })
			elseif party ~= nil and party.State == RaidPartyRules.State.Waiting then
				push(player, { K = "Notice", Code = "Removed" })
			end
		end
	end
end

-- 목록 인덱스는 내용이 바뀌었거나 INDEX_REFRESH_SECONDS 가 지났을 때만 씁니다.
local function syncIndex(party: Party)
	if party.State == RaidPartyRules.State.Waiting and party.Visibility == RaidPartyRules.Visibility.Public then
		local summary = RaidPartyRules.summary(party)
		local sig = `{summary.AreaId}:{summary.Stage}:{summary.Occupied}:{summary.ReadyCount}:{summary.LeaderUserId}:{summary.ExpiresAt}:{summary.TitleMode or "Default"}:{summary.CustomTitle or ""}`
		local last = indexState[party.Id]
		if last ~= nil and last.Sig == sig and os.clock() - last.At < INDEX_REFRESH_SECONDS then
			return
		end
		if RaidPartyStore.indexPut(summary) then
			indexState[party.Id] = { At = os.clock(), Sig = sig }
		end
	else
		indexState[party.Id] = nil
		RaidPartyStore.indexRemove(party.Id)
	end
end

local function notifyChanged(party: Party)
	RaidPartyStore.publish({ K = "P", Id = party.Id })
end

-- 이번 쓰기에 넘길 물리 TTL 입니다. 대기 파티의 최대 수명 시각은 생성 때 고정되므로 오래된 캐시로 계산해도
-- 유효한 파티를 먼저 지우지 않습니다. 모르면 최대 수명 + 여유를 씁니다.
local function partyTtlHint(partyId: string): number
	local cached = partyCache:peek(partyId)
	if cached ~= nil and cached.State == RaidPartyRules.State.Waiting then
		return RaidPartyRules.storageTtl(cached, now())
	end
	return Config.WaitingMaxAgeSeconds + Config.StoreGraceSeconds
end

-- 저장이 성공한 뒤에만 실행합니다. transform 안에서는 외부 작업을 하지 않습니다.
local function afterWrite(partyId: string, party: Party, usedTtl: number, removed: { number }, versionChanged: boolean)
	local needed = RaidPartyRules.storageTtl(party, now())
	if math.abs(usedTtl - needed) > TTL_SLACK_SECONDS then
		task.spawn(RaidPartyStore.retainParty, partyId, party.Version, needed)
	end
	local released: { number } = table.clone(removed)
	if party.State == RaidPartyRules.State.Closed and party.ClosedMembers ~= nil then
		for _, userId in party.ClosedMembers do
			if not table.find(released, userId) then
				table.insert(released, userId)
			end
		end
	end
	if #released > 0 then
		task.spawn(function()
			for _, userId in released do
				RaidPartyStore.releaseMember(userId, partyId)
			end
		end)
	end
	syncIndex(party)
	if versionChanged then
		notifyChanged(party)
	end
	applyPartyLocally(partyId, party)
end

--[[
	파티를 원자적으로 바꿉니다. mutate 는 (party, now) 를 받아 성공 여부·사유·종류("Activity"|"Quiet"|nil)를 돌려줍니다.
	transform 안에서 만료를 가장 먼저 확정하고(RaidPartyRules.transact), 요청이 거절돼도 만료·시간 경과는 저장합니다.
	저장 뒤 캐시·인덱스·알림·로컬 푸시·Members 정리를 합니다.
	반환: 요청 성공, 사유, 저장소 최신 파티(쓰지 않은 경우 읽은 값).
]]
local function mutateParty(
	partyId: string,
	mutate: (Party, number) -> (boolean, string?, ...string?),
	ttlHint: number?
): (boolean, string?, Party?)
	local outcome: RaidPartyRules.Outcome? = nil
	local observed: Party? = nil
	local beforeVersion = 0
	local ttl = ttlHint or partyTtlHint(partyId)
	local called, stored = RaidPartyStore.updateParty(partyId, ttl, function(old: any)
		outcome = nil
		local party = readParty(old)
		observed = party
		if party == nil then
			return nil
		end
		beforeVersion = party.Version
		local stamp = now()
		local result = RaidPartyRules.transact(party, stamp, function(current: Party)
			return mutate(current, stamp)
		end)
		outcome = result
		return if result.Write then party else nil
	end)
	if not called then
		return false, "Store", nil
	end
	local result = outcome
	if result == nil then
		partyCache:remove(partyId)
		return false, Reason.NotFound, nil
	end
	local written = readParty(stored)
	if result.Write and written ~= nil then
		if result.Expired then
			expiryCloses += 1
		end
		afterWrite(partyId, written, ttl, result.Removed, written.Version ~= beforeVersion)
		return result.Ok, result.Reason, written
	end
	return result.Ok, result.Reason, observed
end

-- 저장소 기준 조회입니다. 실패(false)와 없음(true, nil)을 구분하고, 없으면 캐시도 바로 지웁니다.
-- 참가·출발·초대 권한 판단은 이 결과로만 합니다.
local function readStoredParty(partyId: string): (boolean, Party?)
	local ok, value = RaidPartyStore.getParty(partyId)
	if not ok then
		return false, nil
	end
	local party = readParty(value)
	partyCache:observe(partyId, true, if party ~= nil and party.State ~= RaidPartyRules.State.Closed then party else nil, 0)
	return true, party
end

-- 화면 표시용 조회입니다. 저장소 오류면 PARTY_FALLBACK_SECONDS 안에 읽은 캐시만 돌려줍니다.
local function displayParty(partyId: string): Party?
	local ok, party = readStoredParty(partyId)
	if ok then
		return party
	end
	return partyCache:observe(partyId, false, nil, PARTY_FALLBACK_SECONDS)
end

-- 지금 시각 기준으로 본 사본입니다(시간 경과·만료 반영, 저장하지 않음). 캐시 원본을 바꾸지 않습니다.
local function evaluated(party: Party): Party
	local copy = table.clone(party)
	local members = {}
	for _, member in party.Members do
		table.insert(members, table.clone(member))
	end
	copy.Members = members
	local stamp = now()
	RaidPartyRules.ensureExpiry(copy)
	if not RaidPartyRules.expireIfDue(copy, stamp) then
		RaidPartyRules.normalize(copy, stamp)
	end
	return copy
end

-- 권한 판단용: 저장소에서 읽고 지금 시각으로 평가한 사본입니다. 실패는 "Store", 없음은 nil 파티입니다.
local function freshParty(partyId: string): (boolean, Party?)
	local ok, party = readStoredParty(partyId)
	if not ok then
		return false, nil
	end
	return true, if party ~= nil then evaluated(party) else nil
end

-- 유저가 이미 다른 파티를 점유하고 있으면 그 파티가 실제로 유효한지 확인합니다.
-- 반환: 점유 가능 여부, 대체 허용할 이전 파티 ID, 실제 소속 파티 ID.
local function resolveExistingMembership(userId: number): (boolean, string?, string?)
	local ok, current = RaidPartyStore.getMember(userId)
	if not ok then
		return false, nil, nil
	end
	if current == nil then
		return true, nil, nil
	end
	local readOk, party = freshParty(current)
	if not readOk then
		return false, nil, nil
	end
	if party ~= nil and party.State == RaidPartyRules.State.Waiting and RaidPartyRules.findMember(party, userId) ~= nil then
		return false, nil, current
	end
	return true, current, nil
end

local function claimFor(userId: number, partyId: string, ttl: number): (boolean, string?)
	local canClaim, replaceable, holder = resolveExistingMembership(userId)
	if holder ~= nil then
		return false, holder
	end
	if not canClaim then
		return false, nil
	end
	local called, claimed, otherHolder = RaidPartyStore.claimMember(userId, partyId, replaceable, ttl)
	if not called then
		return false, nil
	end
	if not claimed then
		return false, otherHolder
	end
	return true, nil
end

local function stageInfo(areaId: number, stage: number): any
	local entry = AreaStageData.getStage(areaId, stage)
	if entry == nil then
		return nil
	end
	return {
		AreaId = areaId,
		Stage = stage,
		TowerTier = entry.TowerTier,
		ReqOrb = entry.ReqOrb,
		RewardGold = entry.RewardGold,
		BossId = entry.BossId,
	}
end

local function myTier(player: Player): number
	local data = PlayerDataService.get(player)
	return if data ~= nil then TowerTierUtil.getTowerTier(data) else 0
end

local function loadList(): { Summary }
	if os.clock() - listCache.At < LIST_CACHE_SECONDS then
		return listCache.Items
	end
	local ok, items = RaidPartyStore.indexList(IngameConstants.RaidPartyList.FetchCount)
	if ok then
		local rows = items :: { any }
		for _, item in rows do
			if typeof(item) == "table" then
				RaidPartyRules.concealUnreviewedTitle(item)
			end
		end
		listCache = { At = os.clock(), Items = rows :: any }
	end
	return listCache.Items
end

local function readFilter(player: Player, payload: any): RaidPartyRules.ListFilter
	local source = if typeof(payload) == "table" then payload else {}
	return {
		AreaId = readInt(source.AreaId),
		Stage = readInt(source.Stage),
		MyTier = myTier(player),
		EligibleOnly = source.EligibleOnly ~= false,
	}
end

-- 출발

local function abandonDeparture(player: Player, record: any)
	if departingPlayers[player] ~= record then return end
	departingPlayers[player] = nil
	mutateParty(record.PartyId, function(party, stamp)
		if party.MatchId ~= record.MatchId then return false, nil end
		return RaidContinuationRules.remove(party, player.UserId, stamp), nil
	end)
	RaidPartyStore.releaseMember(player.UserId, record.PartyId)
	push(player, { K = "DepartFailed", MatchId = record.MatchId,
		Message = "LD-TELEPORT|레이드 이동에 실패하여 파티에서 나왔습니다. 새 파티로 다시 출발해 주세요." })
end

local function rosterUserIds(roster: any): { number }
	local userIds: { number } = {}
	if typeof(roster) ~= "table" then
		return userIds
	end
	for _, entry in roster do
		if typeof(entry) == "table" and typeof(entry.UserId) == "number" then
			table.insert(userIds, entry.UserId)
		end
	end
	return userIds
end

-- gameplace_cannot_move_all / gameplace_cannot_move_single. 명단 전원을 보고, 한 명이라도 막히면 파티 입장을 막습니다.
local function raidEntryBlock(areaId: number, stage: number, roster: any): string?
	OperationConfigService.awaitSettled()
	return OperationConfigService.combatBlockForUserIds(rosterUserIds(roster), areaId, stage)
end

local function notifyRoster(roster: any, reason: string)
	for _, userId in rosterUserIds(roster) do
		local member = Players:GetPlayerByUserId(userId)
		if member ~= nil then
			OperationConfigService.notify(member, reason)
		end
	end
end

local function applyMatchRoute(options: TeleportOptions, match: any): boolean
	local route = GamePlaceSessionRules.routeOf(match)
	if route == nil then
		return false
	end
	if route.Field == "ReservedServerId" then
		options.ReservedServerId = route.Value
		return true
	end
	options.ReservedServerAccessCode = route.Value
	return true
end

local function queueRaidRetry(player: Player, record: any, delaySeconds: number)
	if now() >= record.Deadline then
		abandonDeparture(player, record)
		return
	end
	local action, nextState = GamePlaceSessionRules.failTravel({
		Attempts = record.Attempts,
		Pending = record.Pending == true,
	}, GamePlaceSessionRules.MaxTravelAttempts)
	record.Attempts = nextState.Attempts
	record.Pending = nextState.Pending
	if action == "ignore" then
		return
	end
	if action == "giveup" then
		abandonDeparture(player, record)
		return
	end
	LoadingDiagnostics.record("server", {
		Phase = "TeleportRetry",
		PlayerUserId = player.UserId,
		Mode = "Raid",
		SessionId = record.MatchId,
		ServerId = record.ServerId,
		TeleportAttempts = record.Attempts,
		TargetPlaceId = Constants.PlaceId.Game,
	})
	task.delay(delaySeconds, function()
		if departingPlayers[player] ~= record or player.Parent == nil then
			return
		end
		if now() >= record.Deadline then
			abandonDeparture(player, record)
			return
		end
		local ok, err = PlaceTeleportUtil.teleportAsync(Constants.PlaceId.Game, { player }, record.Options, 1)
		if departingPlayers[player] ~= record then
			return
		end
		record.Pending = false
		LoadingDiagnostics.record("server", {
			Phase = "TeleportRetryResult",
			PlayerUserId = player.UserId,
			Mode = "Raid",
			SessionId = record.MatchId,
			ServerId = record.ServerId,
			Result = if ok then "ok" else "LD-TELEPORT",
			TeleportAttempts = record.Attempts,
		})
		if ok then
			return
		end
		warn(`[RaidPartyService] {player.Name} 같은 레이드 목적지 재시도 실패: {err}`)
		queueRaidRetry(player, record, PlaceTeleportUtil.getRetryDelaySeconds())
	end)
end

local function departingMembers(matchId: string): { Player }
	local list: { Player } = {}
	for player, record in departingPlayers do
		if record.MatchId == matchId and player.Parent ~= nil then
			table.insert(list, player)
		end
	end
	return list
end

local function giveUpGroup(matchId: string)
	local members = departingMembers(matchId)
	groupDepartures[matchId] = nil
	for _, player in members do
		local record = departingPlayers[player]
		if record ~= nil then
			abandonDeparture(player, record)
		end
	end
end

local function queueGroupRetry(matchId: string, delaySeconds: number)
	local group = groupDepartures[matchId]
	if group == nil then
		return
	end
	if now() >= group.Deadline then
		giveUpGroup(matchId)
		return
	end
	local action, nextState = GamePlaceSessionRules.failTravel({
		Attempts = group.Attempts,
		Pending = group.Pending == true,
	}, GamePlaceSessionRules.MaxTravelAttempts)
	group.Attempts = nextState.Attempts
	group.Pending = nextState.Pending
	if action == "ignore" then
		return
	end
	if action == "giveup" then
		giveUpGroup(matchId)
		return
	end
	for _, player in departingMembers(matchId) do
		local record = departingPlayers[player]
		if record ~= nil then
			record.Attempts = group.Attempts
			record.Pending = true
		end
	end
	task.delay(delaySeconds, function()
		local current = groupDepartures[matchId]
		if current ~= group then
			return
		end
		local players = departingMembers(matchId)
		if #players == 0 or now() >= group.Deadline then
			giveUpGroup(matchId)
			return
		end
		group.Failed = false
		group.Pending = true
		local ok, err = PlaceTeleportUtil.teleportAsync(Constants.PlaceId.Game, players, group.Options, 1)
		local failedDuring = group.Failed
		local failedDelay = group.FailDelay
		group.Failed = false
		group.Pending = false
		for _, player in players do
			local record = departingPlayers[player]
			if record ~= nil then
				record.Pending = false
			end
		end
		if ok and not failedDuring then
			return
		end
		warn(`[RaidPartyService] 레이드 동시 입장 재시도 실패: {err}`)
		local delay = if failedDuring
			then failedDelay
			elseif GamePlaceSessionRules.teleportBusy(err) then 3
			else PlaceTeleportUtil.getRetryDelaySeconds()
		queueGroupRetry(matchId, delay)
	end)
end

local function noteGroupFailure(matchId: string, delaySeconds: number)
	local group = groupDepartures[matchId]
	if group == nil then
		return
	end
	if group.Pending then
		group.Failed = true
		group.FailDelay = delaySeconds
		return
	end
	queueGroupRetry(matchId, delaySeconds)
end

-- 이 서버에 있는 명단을 한 번에 보냅니다. 인원마다 TeleportAsync 를 호출하면 새 예약 서버가 거절됩니다.
local function teleportParty(match: any, movers: { { Player: Player, UserId: number, Slot: number } })
	local options = Instance.new("TeleportOptions")
	if not applyMatchRoute(options, match) then
		for _, item in movers do
			push(item.Player, {
				K = "DepartFailed",
				MatchId = match.MatchId,
				Message = LoadingPolicy.formatError("LD-TELEPORT", "레이드 목적지를 확인하지 못했습니다."),
			})
		end
		return
	end
	-- 슬롯은 매치 명단이 정합니다. 공통 TeleportData 에는 넣지 않습니다.
	options:SetTeleportData({
		AreaId = match.AreaId,
		Stage = match.Stage,
		RaidMatchId = match.MatchId,
		ReturnPlaceId = game.PlaceId,
		LoadingEntryId = match.MatchId,
		GameSessionId = match.MatchId,
	})
	local deadline = if typeof(match.ArrivalDeadline) == "number" then match.ArrivalDeadline else match.CreatedAt + 60
	local serverId = if typeof(match.ReservedServerId) == "string" and match.ReservedServerId ~= ""
		then match.ReservedServerId
		else match.PrivateServerId
	local resolvedServerId = if typeof(serverId) == "string" then serverId else ""
	local group: GroupDepart = {
		MatchId = match.MatchId,
		Options = options,
		Attempts = 1,
		Pending = true,
		Failed = false,
		FailDelay = 3,
		Deadline = deadline,
		PartyId = match.PartyId,
		ServerId = resolvedServerId,
	}
	groupDepartures[match.MatchId] = group
	local players: { Player } = {}
	local lowestSlot = math.huge
	table.sort(movers, function(left, right)
		return left.Slot < right.Slot
	end)
	for _, item in movers do
		local record = {
			MatchId = match.MatchId,
			Options = options,
			Attempts = 1,
			Pending = true,
			Deadline = deadline,
			PartyId = match.PartyId,
			ServerId = resolvedServerId,
		}
		departingPlayers[item.Player] = record
		teleportGuiReady[item.Player] = false
		table.insert(players, item.Player)
		if item.Slot < lowestSlot then
			lowestSlot = item.Slot
		end
		task.delay(math.max(1, record.Deadline - now()), function()
			if departingPlayers[item.Player] == record then
				abandonDeparture(item.Player, record)
				if #departingMembers(match.MatchId) == 0 then
					groupDepartures[match.MatchId] = nil
				end
			end
		end)
		push(item.Player, { K = "Depart", MatchId = match.MatchId, AreaId = match.AreaId, Stage = match.Stage })
		LoadingDiagnostics.record("server", {
			Phase = "Teleporting",
			PlayerUserId = item.UserId,
			Mode = "Raid",
			SessionId = match.MatchId,
			ServerId = resolvedServerId,
			TargetPlaceId = Constants.PlaceId.Game,
			TeleportAttempts = 1,
			AreaId = match.AreaId,
			Stage = match.Stage,
		})
	end
	local rosterCount = if typeof(match.Roster) == "table" then #match.Roster else #movers
	local otherServers = rosterCount > #movers
	task.spawn(function()
		local ackDeadline = os.clock() + Constants.Loading.TeleportGuiAckSeconds
		while os.clock() < ackDeadline do
			local waiting = false
			for _, player in players do
				local record = departingPlayers[player]
				if player.Parent ~= nil and record ~= nil and record.MatchId == match.MatchId and teleportGuiReady[player] ~= true then
					waiting = true
					break
				end
			end
			if not waiting then
				break
			end
			task.wait(0.05)
		end
		-- 다른 로비 서버의 더 앞 슬롯이 예약 서버를 만든 뒤에 따라갑니다.
		if otherServers and lowestSlot > 1 and lowestSlot < 100 then
			task.wait((lowestSlot - 1) * 3)
		end
		local ready: { Player } = {}
		for _, player in players do
			local record = departingPlayers[player]
			if player.Parent == nil or record == nil or record.MatchId ~= match.MatchId then
				continue
			end
			if PlayerDataService.saveNowAwaitStatus(player, 0) ~= "Saved" then
				departingPlayers[player] = nil
				push(player, {
					K = "DepartFailed",
					MatchId = match.MatchId,
					Message = "LD-SAVE|데이터 저장이 확인되지 않아 레이드 출발을 보류했습니다. 잠시 후 다시 시도해 주세요.",
				})
				continue
			end
			table.insert(ready, player)
		end
		if #ready == 0 then
			groupDepartures[match.MatchId] = nil
			return
		end
		local operationReason = raidEntryBlock(match.AreaId, match.Stage, match.Roster)
		if operationReason ~= nil then
			for _, player in ready do
				departingPlayers[player] = nil
				OperationConfigService.notify(player, operationReason)
				push(player, {
					K = "DepartFailed",
					MatchId = match.MatchId,
					Message = OperationConfigService.travelMessage(operationReason),
				})
			end
			groupDepartures[match.MatchId] = nil
			return
		end
		local current = groupDepartures[match.MatchId]
		if current == nil then
			return
		end
		current.Failed = false
		current.Pending = true
		local ok, err = PlaceTeleportUtil.teleportAsync(Constants.PlaceId.Game, ready, options, 1)
		local failedDuring = current.Failed
		local failedDelay = current.FailDelay
		current.Failed = false
		current.Pending = false
		for _, player in ready do
			local record = departingPlayers[player]
			if record ~= nil then
				record.Pending = false
			end
		end
		if groupDepartures[match.MatchId] ~= current then
			return
		end
		if ok and not failedDuring then
			return
		end
		LoadingDiagnostics.record("server", {
			Phase = "TeleportFailed",
			PlayerUserId = ready[1].UserId,
			Mode = "Raid",
			SessionId = match.MatchId,
			ServerId = resolvedServerId,
			Result = "LD-TELEPORT",
			TeleportAttempts = current.Attempts,
		})
		local delay = if failedDuring
			then failedDelay
			elseif GamePlaceSessionRules.teleportBusy(err) then 3
			else PlaceTeleportUtil.getRetryDelaySeconds()
		queueGroupRetry(match.MatchId, delay)
	end)
end

-- 반환: 처리 완료 여부. false 면 진행 기록만 지워 다음 하트비트가 같은 매치를 다시 읽습니다.
local function handleDeparture(partyId: string, matchId: string): boolean
	local ok, match = RaidPartyStore.getMatch(matchId)
	if not ok or typeof(match) ~= "table" or typeof(match.Roster) ~= "table" then
		warn(`[RaidPartyService] 출발 매치 {matchId} 기록을 읽지 못했습니다.`)
		return false
	end
	-- 이미 끝난 매치로는 보내지 않습니다(완료 기록이 정리된 뒤 늦게 도착한 경우).
	local ended = match.State == "Ended" or now() >= (
		if typeof(match.ArrivalDeadline) == "number" then match.ArrivalDeadline else match.CreatedAt + 60
	)
	local rosterSlot: { [number]: number } = {}
	for _, entry in match.Roster do
		if typeof(entry) == "table" and typeof(entry.UserId) == "number" then
			rosterSlot[entry.UserId] = entry.Slot
		end
	end
	local movers: { { Player: Player, UserId: number, Slot: number } } = {}
	for userId, localId in localParty do
		if localId ~= partyId then
			continue
		end
		local player = Players:GetPlayerByUserId(userId)
		if player == nil then
			localParty[userId] = nil
			continue
		end
		local slot = rosterSlot[userId]
		local moving = departingPlayers[player]
		if ended or (moving ~= nil and moving.MatchId == matchId) then
			localParty[userId] = nil
			pushParty(player, nil)
		elseif slot == nil then
			localParty[userId] = nil
			pushParty(player, nil)
			-- 준비하지 않았거나 끊겨 있던 멤버는 명단에서 빠지고 대기실 예약도 끝납니다.
			push(player, { K = "Notice", Code = "LeftBehind" })
		else
			table.insert(movers, { Player = player, UserId = userId, Slot = slot })
		end
	end
	if #movers == 0 then
		return true
	end
	departSaveTries[matchId] = (departSaveTries[matchId] or 0) + 1
	local pending = #movers
	local savedFlags: { [number]: boolean } = {}
	for index, item in movers do
		task.spawn(function()
			local status = PlayerDataService.saveNowAwaitStatus(item.Player, 20)
			savedFlags[index] = status == "Saved" or item.Player.Parent == nil
			pending -= 1
		end)
	end
	local saveDeadline = os.clock() + 22
	while pending > 0 and os.clock() < saveDeadline do
		task.wait()
	end
	local blocked = pending > 0
	if not blocked then
		for index, item in movers do
			if item.Player.Parent ~= nil and savedFlags[index] ~= true then
				blocked = true
				break
			end
		end
	end
	if blocked then
		local giveUp = departSaveTries[matchId] >= MAX_DEPART_SAVE_TRIES
		for _, item in movers do
			if not giveUp then
				push(item.Player, {
					K = "DepartFailed",
					MatchId = matchId,
					Message = "LD-SAVE|데이터 저장이 확인되지 않아 출발을 보류했습니다. 잠시 후 다시 시도합니다.",
				})
				continue
			end
			localParty[item.UserId] = nil
			pushParty(item.Player, nil)
			mutateParty(partyId, function(party, stamp)
				if party.MatchId ~= matchId then
					return false, nil
				end
				return RaidContinuationRules.remove(party, item.UserId, stamp), nil
			end)
			RaidPartyStore.releaseMember(item.UserId, partyId)
			push(item.Player, {
				K = "DepartFailed",
				MatchId = matchId,
				Message = "LD-SAVE|데이터 저장을 확인하지 못해 파티에서 나왔습니다. 새 파티로 다시 출발해 주세요.",
			})
		end
		-- false 면 다음 하트비트가 같은 매치를 다시 읽습니다. 소속은 아직 남아 있습니다.
		return giveUp
	end
	departSaveTries[matchId] = nil
	local present: { { Player: Player, UserId: number, Slot: number } } = {}
	for _, item in movers do
		localParty[item.UserId] = nil
		if item.Player.Parent ~= nil then
			pushParty(item.Player, nil)
			table.insert(present, item)
		end
	end
	if #present > 0 then
		teleportParty(match, present)
	end
	return true
end

handleDepartureRef = handleDeparture

local function sameRoster(a: { RaidPartyRules.RosterEntry }, b: { RaidPartyRules.RosterEntry }): boolean
	if #a ~= #b then
		return false
	end
	for index, entry in a do
		if b[index].UserId ~= entry.UserId or b[index].Slot ~= entry.Slot then
			return false
		end
	end
	return true
end

local function rejectIfDraining(): Result?
	local ServerUpdateService = require(script.Parent.ServerUpdateService)
	if ServerUpdateService.isDraining() then
		return fail("ServerUpdate")
	end
	return nil
end

local function depart(player: Player): Result
	-- 매치 기록을 만들기 전에 막습니다. 기록을 쓴 뒤 막으면 다른 로비가 이미 출발합니다.
	local draining = rejectIfDraining()
	if draining ~= nil then
		return draining
	end
	if PlayerDataService.isTestProfile(player) then
		return fail("TestMode")
	end
	local partyId = localParty[player.UserId]
	if partyId == nil then
		return fail(Reason.NotMember)
	end
	if departLocks[partyId] then
		return fail("Departing")
	end
	departLocks[partyId] = true
	local function finish(result: Result): Result
		departLocks[partyId] = nil
		return result
	end
	local readOk, party = freshParty(partyId)
	if not readOk then
		return finish(fail("Store"))
	end
	if party == nil then
		return finish(fail(Reason.NotFound))
	end
	if party.Transfer ~= nil and now() < party.Transfer.Deadline then
		for _, member in party.Members do
			if not member.Connected then
				return finish(fail("Departing"))
			end
		end
	end
	if party.State == RaidPartyRules.State.Closed
		and (party.CloseReason == CloseReason.IdleExpired or party.CloseReason == CloseReason.MaxAgeExpired) then
		return finish(fail(Reason.Expired))
	end
	local reqTier = stageTier(party.AreaId, party.Stage)
	if reqTier == nil then
		return finish(fail(Reason.BadValue))
	end
	local okPre, reasonPre, roster = RaidPartyRules.canDepart(party, player.UserId, reqTier)
	if not okPre then
		return finish(fail(reasonPre or Reason.BadValue))
	end
	local operationReason = raidEntryBlock(party.AreaId, party.Stage, roster)
	if operationReason ~= nil then
		notifyRoster(roster, operationReason)
		return finish(fail("Operation"))
	end
	local serverId = HttpService:GenerateGUID(false)
	local matchId = HttpService:GenerateGUID(false)
	local rosterIds = rosterUserIds(roster)
	local created = GamePlaceSessionRules.createRaid({
		SessionId = matchId,
		ServerId = serverId,
		PartyId = partyId,
		AreaId = party.AreaId,
		Stage = party.Stage,
		PlaceId = Constants.PlaceId.Game,
		Roster = rosterIds,
		Now = now(),
	})
	if created == nil then
		warn(`[RaidPartyService] 예약 서버 식별자를 만들지 못했습니다.`)
		return finish(fail("Reserve"))
	end
	operationReason = raidEntryBlock(party.AreaId, party.Stage, roster)
	if operationReason ~= nil then
		notifyRoster(roster, operationReason)
		return finish(fail("Operation"))
	end
	local match = {
		MatchId = matchId,
		PartyId = partyId,
		AreaId = party.AreaId,
		Stage = party.Stage,
		Roster = roster,
		ReservedServerId = serverId,
		PrivateServerId = serverId,
		PlaceId = Constants.PlaceId.Game,
		Kind = "Raid",
		AllowedUserIds = created.AllowedUserIds,
		ArrivedUserIds = {},
		State = "Departing",
		CreatedAt = created.CreatedAt,
		ExpiresAt = created.ExpiresAt,
		ArrivalDeadline = created.ArrivalDeadline,
		AttemptKey = matchId,
	}
	-- 매치 기록을 먼저 씁니다. 파티 전환이 실패하면 아무도 도착하지 않은 기록만 종료합니다.
	local savedMatch = RaidPartyStore.setMatch(match)
	local indexedMatch = savedMatch and RaidPartyStore.setServerMatch(serverId, matchId)
	if not savedMatch or not indexedMatch then
		if savedMatch then
			RaidPartyStore.updateMatch(matchId, function(old: any)
				if not GamePlaceSessionRules.mayRetire(old) then
					return nil
				end
				local nextValue = table.clone(old)
				nextValue.State = "Ended"
				return nextValue
			end)
		end
		return finish(fail("Store"))
	end
	LoadingDiagnostics.record("server", {
		Phase = "RaidDepart",
		PlayerUserId = player.UserId,
		Mode = "Raid",
		SessionId = matchId,
		ServerId = serverId,
		TargetPlaceId = Constants.PlaceId.Game,
		AreaId = party.AreaId,
		Stage = party.Stage,
	})
	local ok, reason, stored = mutateParty(partyId, function(current, stamp)
		local tier = stageTier(current.AreaId, current.Stage)
		if tier == nil or current.AreaId ~= match.AreaId or current.Stage ~= match.Stage then
			return false, "Changed"
		end
		local canGo, why, finalRoster = RaidPartyRules.canDepart(current, player.UserId, tier)
		if not canGo then
			return false, why
		end
		if not sameRoster(finalRoster, roster) then
			return false, "RosterChanged"
		end
		RaidPartyRules.markDeparted(current, matchId, finalRoster, stamp)
		for index = #current.Members, 1, -1 do
			if RaidPartyRules.rosterHas(finalRoster, current.Members[index].UserId) == nil then
				table.remove(current.Members, index)
			end
		end
		return true, nil
	end, RaidPartyRules.storageTtl(party, now()))
	if not ok or stored == nil then
		RaidPartyStore.updateMatch(matchId, function(old: any)
			if not GamePlaceSessionRules.mayRetire(old) then
				return nil
			end
			local nextValue = table.clone(old)
			nextValue.State = "Ended"
			return nextValue
		end)
		return finish(fail(reason or "Store"))
	end
	for _, member in party.Members do
		local entry = RaidPartyRules.rosterHas(stored.Roster, member.UserId)
		if entry == nil then
			RaidPartyStore.releaseMember(member.UserId, partyId)
		else
			RaidPartyStore.retainMember(member.UserId, partyId, RaidPartyRules.storageTtl(stored, now()))
		end
	end
	RaidPartyStore.indexRemove(partyId)
	RaidPartyStore.publish({ K = "D", Id = partyId, M = matchId })
	local token = departures:begin(partyId, matchId)
	if token ~= nil then
		local done = handleDeparture(partyId, matchId)
		departures:finish(partyId, matchId, token, done)
	end
	return finish({ Ok = true, MatchId = matchId, Count = #roster })
end

-- 초대

local function inviteView(invite: any, party: Party?): any
	local info = if party ~= nil then stageInfo(party.AreaId, party.Stage) else nil
	local titleMode = "Default"
	local customTitle = ""
	if party ~= nil then
		titleMode, customTitle = RaidPartyRules.publicTitle(party)
	end
	return {
		Id = invite.Id,
		PartyId = invite.PartyId,
		FromUserId = invite.FromUserId,
		FromName = invite.FromName,
		Kind = invite.Kind,
		AreaId = if party ~= nil then party.AreaId else invite.AreaId,
		Stage = if party ~= nil then party.Stage else invite.Stage,
		Occupied = if party ~= nil then #party.Members else 0,
		MaxMembers = Config.MaxMembers,
		Info = info,
		ExpiresAt = invite.ExpiresAt,
		TitleMode = titleMode,
		CustomTitle = if titleMode == "Custom" then customTitle else nil,
		TitleReviewed = titleMode == "Custom",
		TitleNeedsReview = party ~= nil and party.TitleNeedsReview == true,
	}
end

local function readInvite(value: any): RaidPartyRules.Invite?
	if typeof(value) ~= "table" or typeof(value.Id) ~= "string" or typeof(value.PartyId) ~= "string" then
		return nil
	end
	return value :: RaidPartyRules.Invite
end

-- deliverInvite 보다 아래에서 채웁니다. 친구 확인 실패와 거절을 구분합니다.
local friendship: (player: Player, userId: number) -> (boolean, boolean)

-- 받는 사람 서버에서 초대를 다시 검증한 뒤 한 장씩 보여 주도록 클라이언트에 넘깁니다.
local function deliverInvite(player: Player, inviteId: string)
	if localParty[player.UserId] ~= nil then
		return
	end
	local ok, value = RaidPartyStore.getInvite(inviteId)
	local invite = if ok then readInvite(value) else nil
	if invite == nil then
		return
	end
	local _, party = freshParty(invite.PartyId)
	if party == nil then
		return
	end
	local reqTier = stageTier(party.AreaId, party.Stage) or math.huge
	local friendKnown: boolean? = nil
	local isFriendNow = false
	if invite.NonFriend == true then
		friendKnown, isFriendNow = friendship(player, invite.FromUserId)
	end
	local valid, reason = RaidPartyRules.validateInvite(party, invite, player.UserId, myTier(player), reqTier, now(), friendKnown, isFriendNow)
	if not valid and reason ~= Reason.Tier and reason ~= "FriendCheck" then
		if invite.Kind == "Launch" then
			push(player, { K = "Notice", Code = `Invite{reason or "Invalid"}` })
		end
		return
	end
	local view = inviteView(invite, party)
	view.TierBlocked = reason == Reason.Tier
	push(player, { K = "Invite", Invite = view })
end

-- 친구 확인 실패는 '친구가 아님'과 구분합니다. 첫 값은 확인 성공 여부입니다.
friendship = function(player: Player, userId: number): (boolean, boolean)
	local ok, result = pcall(function()
		return player:IsFriendsWith(userId)
	end)
	if not ok or typeof(result) ~= "boolean" then
		return false, false
	end
	return true, result
end

local function isFriend(player: Player, userId: number): boolean
	local known, friend = friendship(player, userId)
	return known and friend
end

-- 로비에 있고 다른 파티에 없는 대상인지 확인합니다. Game Place 유저에게는 보내지 않습니다.
-- 이 서버에 있는 유저는 저장소의 오래된 소속 대신, 이 서버가 알고 있는 파티 소속만 봅니다.
local function inviteTargetStatus(userId: number, viewerPartyId: string?): string
	local here = Players:GetPlayerByUserId(userId)
	local onThisServer = here ~= nil and here.Parent == Players
	if onThisServer then
		local theirParty = localParty[userId]
		if viewerPartyId ~= nil and theirParty == viewerPartyId then
			return "Mine"
		end
		if theirParty ~= nil then
			return "InParty"
		end
		return "Lobby"
	end
	local presenceOk, presence = RaidPartyStore.getPresence(userId)
	if not presenceOk then
		return "Unknown"
	end
	if typeof(presence) ~= "table" or now() - (tonumber(presence.At) or 0) > 90 then
		return "Offline"
	end
	local memberOk, partyId = RaidPartyStore.getMember(userId)
	if not memberOk then
		return "Unknown"
	end
	if viewerPartyId ~= nil and partyId == viewerPartyId then
		return "Mine"
	end
	if partyId ~= nil then
		local partyOk, party = freshParty(partyId)
		if not partyOk then
			return "Unknown"
		end
		if party ~= nil and party.State == RaidPartyRules.State.Waiting and RaidPartyRules.findMember(party, userId) ~= nil then
			return "InParty"
		end
	end
	return "Lobby"
end

local function sendInvite(player: Player, targetUserId: number): Result
	local draining = rejectIfDraining()
	if draining ~= nil then
		return draining
	end
	local partyId = localParty[player.UserId]
	if partyId == nil then
		return fail(Reason.NotMember)
	end
	if targetUserId == player.UserId then
		return fail(Reason.BadValue)
	end
	local partyOk, party = freshParty(partyId)
	if not partyOk then
		return fail("Store")
	end
	if party == nil then
		return fail(Reason.NotFound)
	end
	local canSend, sendReason = RaidPartyRules.canInvite(party, player.UserId)
	if not canSend then
		return fail(sendReason or Reason.BadValue)
	end
	-- 같은 서버 로비 유저는 친구 여부와 관계없이 초대합니다.
	-- 다른 로비 서버의 전체 명단은 없고, 친구로 확인된 유저만 기존 전달 경로를 씁니다.
	local targetHere = Players:GetPlayerByUserId(targetUserId)
	local onThisServer = targetHere ~= nil and targetHere.Parent == Players
	if not onThisServer and not isFriend(player, targetUserId) then
		return fail("NotFriend")
	end
	local status = inviteTargetStatus(targetUserId, partyId)
	if status ~= "Lobby" then
		return fail(status)
	end
	local claimed, claimReason = RaidPartyStore.claimInviteSlot(partyId, targetUserId, Config.InviteSeconds)
	if not claimed then
		return fail(claimReason or "Store")
	end
	local stamp = now()
	local invite: RaidPartyRules.Invite = {
		Id = HttpService:GenerateGUID(false),
		PartyId = partyId,
		FromUserId = player.UserId,
		FromName = displayName(player),
		ToUserId = targetUserId,
		AreaId = party.AreaId,
		Stage = party.Stage,
		CreatedAt = stamp,
		ExpiresAt = stamp + Config.InviteSeconds,
		Kind = "Ingame",
	}
	if not RaidPartyStore.putInvite(invite :: any, Config.InviteSeconds + 10) then
		RaidPartyStore.releaseInviteSlot(partyId, targetUserId)
		return fail("Store")
	end
	local local_ = Players:GetPlayerByUserId(targetUserId)
	if local_ ~= nil then
		task.spawn(deliverInvite, local_, invite.Id)
	else
		RaidPartyStore.publish({ K = "I", To = targetUserId, Id = invite.Id })
	end
	return { Ok = true }
end

-- 프로필 초대 판단에 필요한 값입니다. 같은 로비 여부는 이 서버의 Players 로만 확인합니다.
local function profileFacts(player: Player, targetUserId: number): (RaidPartyRules.ProfileInviteFacts?, string?)
	if targetUserId == player.UserId then
		return {
			IsSelf = true,
			OnThisServer = true,
			Departing = false,
			Presence = "Lobby",
			Relation = "None",
			FriendKnown = true,
			IsFriend = false,
			HasParty = false,
			CanSend = false,
			SendReason = nil,
			Visibility = nil,
			Pending = false,
		}, nil
	end

	local target = Players:GetPlayerByUserId(targetUserId)
	local onServer = target ~= nil and target.Parent == Players
	local memberOk, memberPartyId = RaidPartyStore.getMember(targetUserId)
	if not memberOk then
		return nil, "Store"
	end

	local presence = "Lobby"
	local relation = "None"
	local departing = onServer and target ~= nil and departingPlayers[target] ~= nil
	if memberPartyId ~= nil then
		local partyOk, partyValue = RaidPartyStore.getParty(memberPartyId)
		if not partyOk then
			return nil, "Store"
		end
		local memberParty = readParty(partyValue)
		if memberParty ~= nil and RaidPartyRules.findMember(memberParty, targetUserId) ~= nil then
			if memberParty.State == RaidPartyRules.State.Waiting then
				presence = "InParty"
				relation = if localParty[player.UserId] == memberPartyId then "Mine" else "Other"
			elseif memberParty.State == RaidPartyRules.State.Departed then
				departing = true
			end
		end
	end
	if not onServer and relation == "None" and not departing then
		presence = "Offline"
	end

	local friendKnown = true
	local isFriendNow = false
	if relation == "None" and onServer and not departing then
		friendKnown, isFriendNow = friendship(player, targetUserId)
	end

	local partyId = localParty[player.UserId]
	local hasParty = partyId ~= nil
	local canSend = false
	local sendReason: string? = nil
	local visibility: string? = nil
	local pending = false
	if partyId ~= nil then
		local partyOk, party = freshParty(partyId)
		if not partyOk or party == nil then
			return nil, "Store"
		end
		visibility = party.Visibility
		canSend, sendReason = RaidPartyRules.canInvite(party, player.UserId)
		local slotOk, exists = RaidPartyStore.hasInviteSlot(partyId, targetUserId)
		if not slotOk then
			return nil, "Store"
		end
		pending = exists
	end

	return {
		IsSelf = false,
		OnThisServer = onServer,
		Departing = departing,
		Presence = presence,
		Relation = relation,
		FriendKnown = friendKnown,
		IsFriend = isFriendNow,
		HasParty = hasParty,
		CanSend = canSend,
		SendReason = sendReason,
		Visibility = visibility,
		Pending = pending,
	}, nil
end

-- 프로필에서 고른 유저에게만 보냅니다. 대기실 친구 목록과 Roblox 초대는 sendInvite 를 그대로 씁니다.
local function sendProfileInvite(player: Player, targetUserId: number): Result
	local draining = rejectIfDraining()
	if draining ~= nil then
		return draining
	end
	local facts, factsReason = profileFacts(player, targetUserId)
	if facts == nil then
		return fail(factsReason or "Store")
	end
	local state, reason = RaidPartyRules.profileInviteStatus(facts)
	if state == "Sent" then
		return fail("AlreadyInvited")
	end
	if state ~= "Invite" then
		return fail(reason or Reason.BadValue)
	end
	local partyId = localParty[player.UserId]
	if partyId == nil then
		return fail("Store")
	end
	local claimed, claimReason = RaidPartyStore.claimInviteSlot(partyId, targetUserId, Config.InviteSeconds)
	if not claimed then
		return fail(claimReason or "Store")
	end
	local target = Players:GetPlayerByUserId(targetUserId)
	if target == nil or target.Parent ~= Players then
		RaidPartyStore.releaseInviteSlot(partyId, targetUserId)
		return fail("OtherLobby")
	end
	if departingPlayers[target] ~= nil then
		RaidPartyStore.releaseInviteSlot(partyId, targetUserId)
		return fail("Departing")
	end
	local _, fresh = freshParty(partyId)
	if fresh == nil then
		RaidPartyStore.releaseInviteSlot(partyId, targetUserId)
		return fail("Store")
	end
	local canSend, sendReason = RaidPartyRules.canInvite(fresh, player.UserId)
	if not canSend then
		RaidPartyStore.releaseInviteSlot(partyId, targetUserId)
		return fail(sendReason or Reason.BadValue)
	end
	if fresh.Visibility ~= RaidPartyRules.Visibility.Public and not (facts.FriendKnown and facts.IsFriend) then
		RaidPartyStore.releaseInviteSlot(partyId, targetUserId)
		return fail(if facts.FriendKnown then "NotFriend" else "FriendCheck")
	end
	local memberOk, memberPartyId = RaidPartyStore.getMember(targetUserId)
	if not memberOk then
		RaidPartyStore.releaseInviteSlot(partyId, targetUserId)
		return fail("Store")
	end
	if memberPartyId ~= nil then
		local partyOk, partyValue = RaidPartyStore.getParty(memberPartyId)
		if not partyOk then
			RaidPartyStore.releaseInviteSlot(partyId, targetUserId)
			return fail("Store")
		end
		local memberParty = readParty(partyValue)
		if memberParty ~= nil and RaidPartyRules.findMember(memberParty, targetUserId) ~= nil then
			if memberParty.State == RaidPartyRules.State.Waiting then
				RaidPartyStore.releaseInviteSlot(partyId, targetUserId)
				return fail(if memberPartyId == partyId then "Mine" else "InParty")
			end
			if memberParty.State == RaidPartyRules.State.Departed then
				RaidPartyStore.releaseInviteSlot(partyId, targetUserId)
				return fail("Departing")
			end
		end
	end
	local stamp = now()
	local invite: RaidPartyRules.Invite = {
		Id = HttpService:GenerateGUID(false),
		PartyId = partyId,
		FromUserId = player.UserId,
		FromName = displayName(player),
		ToUserId = targetUserId,
		AreaId = fresh.AreaId,
		Stage = fresh.Stage,
		CreatedAt = stamp,
		ExpiresAt = stamp + Config.InviteSeconds,
		Kind = "Ingame",
		NonFriend = not (facts.FriendKnown and facts.IsFriend),
	}
	if not RaidPartyStore.putInvite(invite :: any, Config.InviteSeconds + 10) then
		RaidPartyStore.releaseInviteSlot(partyId, targetUserId)
		return fail("Store")
	end
	-- 같은 서버에 한 번만 전달합니다. 다른 로비로 다시 보내지 않습니다.
	task.spawn(deliverInvite, target, invite.Id)
	return { Ok = true }
end

local function profileInviteStatus(player: Player, targetUserId: number): Result
	local facts, factsReason = profileFacts(player, targetUserId)
	if facts == nil then
		return fail(factsReason or "Store")
	end
	local state, reason, requirePublic = RaidPartyRules.profileInviteStatus(facts)
	return { Ok = true, State = state, Reason = reason, RequirePublic = requirePublic }
end

-- Roblox 친구 초대(PromptGameInvite) LaunchData 에 넣을 짧은 만료형 초대 ID 입니다. 서버가 다시 검증합니다.
local function createLaunchCode(player: Player): Result
	local draining = rejectIfDraining()
	if draining ~= nil then
		return draining
	end
	local partyId = localParty[player.UserId]
	if partyId == nil then
		return fail(Reason.NotMember)
	end
	local partyOk, party = freshParty(partyId)
	if not partyOk then
		return fail("Store")
	end
	if party == nil then
		return fail(Reason.NotFound)
	end
	local canSend, sendReason = RaidPartyRules.canInvite(party, player.UserId)
	if not canSend then
		return fail(sendReason or Reason.BadValue)
	end
	local stamp = now()
	local invite: RaidPartyRules.Invite = {
		Id = HttpService:GenerateGUID(false),
		PartyId = partyId,
		FromUserId = player.UserId,
		FromName = displayName(player),
		ToUserId = 0,
		AreaId = party.AreaId,
		Stage = party.Stage,
		CreatedAt = stamp,
		ExpiresAt = stamp + Config.LaunchInviteSeconds,
		Kind = "Launch",
	}
	if not RaidPartyStore.putInvite(invite :: any, Config.LaunchInviteSeconds + 10) then
		return fail("Store")
	end
	return { Ok = true, Code = `rp1:{invite.Id}` }
end

local function readLaunchCode(player: Player): string?
	local ok, joinData = pcall(function()
		return player:GetJoinData()
	end)
	if not ok or typeof(joinData) ~= "table" then
		return nil
	end
	local launch = (joinData :: any).LaunchData
	if typeof(launch) ~= "string" then
		return nil
	end
	local inviteId = string.match(launch, "^rp1:([%w%-]+)$")
	return inviteId
end

-- 참가 / 생성

local function joinParty(player: Player, partyId: string, inviteId: string?, expectedArea: number?, expectedStage: number?): Result
	local draining = rejectIfDraining()
	if draining ~= nil then
		return draining
	end
	if PlayerDataService.isTestProfile(player) then
		return fail("TestMode")
	end
	if localParty[player.UserId] == partyId then
		return { Ok = true, Party = partyView((partyCache:peek(partyId))) }
	end
	local input = memberInput(player)
	if input == nil then
		return fail("Data")
	end
	local invite: RaidPartyRules.Invite? = nil
	if inviteId ~= nil then
		local ok, value = RaidPartyStore.getInvite(inviteId)
		if not ok then
			return fail("Store")
		end
		invite = readInvite(value)
		if invite == nil or invite.PartyId ~= partyId then
			return fail(Reason.InviteExpired)
		end
	end
	-- 참가 직전 상태로 미리 확인합니다(목적지가 바뀌었으면 새 조건을 다시 확인받습니다).
	local previewOk, preview = freshParty(partyId)
	if not previewOk then
		return fail("Store")
	end
	if preview == nil then
		return fail(Reason.NotFound)
	end
	if preview.State == RaidPartyRules.State.Closed
		and (preview.CloseReason == CloseReason.IdleExpired or preview.CloseReason == CloseReason.MaxAgeExpired) then
		return fail(Reason.Expired)
	end
	local previewTier = stageTier(preview.AreaId, preview.Stage)
	if previewTier == nil then
		return fail(Reason.BadValue)
	end
	if expectedArea ~= nil and expectedStage ~= nil and (preview.AreaId ~= expectedArea or preview.Stage ~= expectedStage) then
		return fail("DestinationChanged", { Info = stageInfo(preview.AreaId, preview.Stage), Occupied = #preview.Members })
	end
	-- UpdateAsync 안에서는 친구 조회를 하지 않습니다. 재시도마다 외부 호출이 반복되기 때문입니다.
	local friendKnown: boolean? = nil
	local isFriendNow = false
	if invite ~= nil and invite.NonFriend == true then
		friendKnown, isFriendNow = friendship(player, invite.FromUserId)
	end
	-- Members 점유는 그 파티의 저장 수명(고정된 최대 수명 + 여유)과 같게 둡니다.
	local claimed, holder = claimFor(player.UserId, partyId, RaidPartyRules.storageTtl(preview, now()))
	if not claimed then
		if holder ~= nil then
			-- 그 사이 다른 파티에 들어갔으면 그 파티를 유지합니다.
			return fail(Reason.AlreadyMember, { PartyId = holder })
		end
		return fail("Store")
	end
	local ok, reason, stored = mutateParty(partyId, function(party, stamp)
		local reqTier = stageTier(party.AreaId, party.Stage)
		if reqTier == nil then
			return false, Reason.BadValue
		end
		if invite ~= nil then
			local valid, why = RaidPartyRules.validateInvite(
				party,
				invite,
				player.UserId,
				input.TowerTier,
				reqTier,
				stamp,
				friendKnown,
				isFriendNow
			)
			if not valid then
				return false, why
			end
		else
			local direct, why = RaidPartyRules.canDirectJoin(party)
			if not direct then
				return false, why
			end
		end
		local added, why = RaidPartyRules.addMember(party, input, reqTier, stamp)
		return added, why, "Activity"
	end)
	if not ok or stored == nil then
		RaidPartyStore.releaseMember(player.UserId, partyId)
		return fail(reason or "Store")
	end
	localParty[player.UserId] = partyId
	applyPartyLocally(partyId, stored)
	return { Ok = true, Party = partyView(stored) }
end

-- 필터링은 저장소 갱신 밖에서만 합니다. 로그에는 제목 원문을 남기지 않습니다.
local function callBroadcastFilter(player: Player, text: string, action: string): (boolean, unknown)
	local filterOk, filterResult = pcall(function()
		return TextService:FilterStringAsync(text, player.UserId)
	end)
	if not filterOk or typeof(filterResult) ~= "Instance" then
		warn(`[RaidPartyService] Title filter action={action} ok=false stage=FilterStringAsync`)
		return false, nil
	end
	local broadcastOk, broadcast = pcall(function()
		return (filterResult :: any):GetNonChatStringForBroadcastAsync()
	end)
	if not broadcastOk or typeof(broadcast) ~= "string" then
		warn(`[RaidPartyService] Title filter action={action} ok=false stage=GetNonChatStringForBroadcastAsync`)
		return false, nil
	end
	return true, broadcast
end

local function resolvePlayerTitle(player: Player, raw: unknown, action: string): (string?, string?, string?, boolean)
	local mode, text, reason, changed = RaidPartyRules.resolveTitle(raw, function(value)
		return callBroadcastFilter(player, value, action)
	end)
	if mode == "Custom" then
		warn(`[RaidPartyService] Title filter action={action} ok=true changed={tostring(changed)} stage=Accepted`)
	elseif reason == Reason.TitleBlocked then
		warn(`[RaidPartyService] Title filter action={action} ok=false stage=Result reason={reason}`)
	end
	return mode, text, reason, changed
end

local function createParty(player: Player, areaId: number, stage: number, visibility: string, rawTitle: unknown): Result
	local draining = rejectIfDraining()
	if draining ~= nil then
		return draining
	end
	local reqTier = stageTier(areaId, stage)
	if reqTier == nil then
		return fail(Reason.BadValue)
	end
	local input = memberInput(player)
	if input == nil then
		return fail("Data")
	end
	if input.TowerTier < reqTier then
		return fail(Reason.Tier)
	end
	local titleMode, customTitle, titleReason = resolvePlayerTitle(player, rawTitle, "Create")
	if titleMode == nil then
		return fail(titleReason or Reason.FilterFailed)
	end
	local partyId = HttpService:GenerateGUID(false)
	local lifeTtl = Config.WaitingMaxAgeSeconds + Config.StoreGraceSeconds
	local claimed, holder = claimFor(player.UserId, partyId, lifeTtl)
	if not claimed then
		return fail(if holder ~= nil then Reason.AlreadyMember else "Store", { PartyId = holder })
	end
	local called, stored = RaidPartyStore.updateParty(partyId, lifeTtl, function(old: any)
		if old ~= nil then
			return nil
		end
		return RaidPartyRules.newParty(partyId, input, areaId, stage, visibility, now(), titleMode, if titleMode == "Custom" then customTitle else nil)
	end)
	local party = if called then readParty(stored) else nil
	if party == nil then
		RaidPartyStore.releaseMember(player.UserId, partyId)
		return fail("Store")
	end
	localParty[player.UserId] = partyId
	syncIndex(party)
	applyPartyLocally(partyId, party)
	return { Ok = true, Party = partyView(party) }
end

local function leaveParty(player: Player, mode: string?): Result
	local partyId = localParty[player.UserId]
	if partyId == nil then
		return { Ok = true }
	end
	local ok, reason = mutateParty(partyId, function(party, _stamp)
		local done, why = RaidPartyRules.leave(party, player.UserId, mode)
		return done, why, "Activity"
	end)
	if not ok then
		if reason == Reason.NotMember or reason == Reason.NotFound or reason == Reason.Closed or reason == Reason.Expired then
			localParty[player.UserId] = nil
			pushParty(player, nil)
			RaidPartyStore.releaseMember(player.UserId, partyId)
			return { Ok = true }
		end
		return fail(reason or "Store")
	end
	-- 해산이면 나머지 멤버 점유는 저장 뒤 처리(afterWrite)가 조건부로 비웁니다.
	RaidPartyStore.releaseMember(player.UserId, partyId)
	localParty[player.UserId] = nil
	pushParty(player, nil)
	return { Ok = true }
end

local function refreshProfile(player: Player, deckChanged: boolean)
	local partyId = localParty[player.UserId]
	local input = memberInput(player)
	if partyId == nil or input == nil then
		return
	end
	mutateParty(partyId, function(party, _stamp)
		local changed = RaidPartyRules.updateMemberProfile(party, player.UserId, input.TowerTier, input.DeckReady, deckChanged)
		return changed, nil
	end)
end

-- 요청 처리

local function handleRequest(player: Player, rawAction: unknown, payload: unknown): Result
	-- 형식·길이·허용 목록·전체 한도·쿨다운을 먼저 봅니다. 지원하지 않는 이름은 기록하지 않습니다.
	local allowed, gateReason = requestGate:check(player, rawAction)
	if not allowed then
		return fail(gateReason or Reason.BadValue)
	end
	local action = rawAction :: string
	if departingPlayers[player] ~= nil and action ~= "GetState" and action ~= "TeleportGuiReady" then
		return fail("Departing")
	end
	local body: any = if typeof(payload) == "table" then payload else {}

	if action == "TeleportGuiReady" then
		if departingPlayers[player] ~= nil then
			teleportGuiReady[player] = true
		end
		return { Ok = true }
	elseif action == "GetState" then
		local partyId = localParty[player.UserId]
		local party = if partyId ~= nil then displayParty(partyId) else nil
		return {
			Ok = true,
			Party = partyView(if party ~= nil and party.State == RaidPartyRules.State.Waiting then party else nil),
			Ticket = nil,
			MyTier = myTier(player),
		}
	elseif action == "List" then
		local filter = readFilter(player, body)
		local items = RaidPartyRules.filterList(loadList(), filter, stageTier, now())
		local trimmed = {}
		for index = 1, math.min(#items, 30) do
			table.insert(trimmed, items[index])
		end
		return { Ok = true, Items = trimmed, MyTier = filter.MyTier }
	elseif action == "QuickPick" then
		local filter = readFilter(player, body)
		local exclude: { [string]: boolean } = {}
		if typeof(body.Exclude) == "table" then
			for _, id in body.Exclude do
				if typeof(id) == "string" then
					exclude[id] = true
				end
			end
		end
		local pick = RaidPartyRules.pickQuickJoin(loadList(), filter, stageTier, now(), exclude)
		if pick == nil then
			return fail("Empty")
		end
		return { Ok = true, Pick = pick, Info = stageInfo(pick.AreaId, pick.Stage) }
	elseif action == "Create" then
		local areaId = readInt(body.AreaId)
		local stage = readInt(body.Stage)
		local visibility = if RaidPartyRules.isVisibility(body.Visibility) then body.Visibility else RaidPartyRules.Visibility.Public
		if areaId == nil or stage == nil then
			return fail(Reason.BadValue)
		end
		return createParty(player, areaId, stage, visibility, body.Title)
	elseif action == "Join" then
		local partyId = readString(body.PartyId, 64)
		if partyId == nil then
			return fail(Reason.BadValue)
		end
		return joinParty(player, partyId, readString(body.InviteId, 64), readInt(body.AreaId), readInt(body.Stage))
	elseif action == "Leave" then
		return leaveParty(player, if typeof(body.Mode) == "string" then body.Mode else nil)
	elseif action == "Ready" then
		local partyId = localParty[player.UserId]
		local input = memberInput(player)
		if partyId == nil or input == nil then
			return fail(Reason.NotMember)
		end
		local ready = body.Ready == true
		local ok, reason = mutateParty(partyId, function(party, _stamp)
			RaidPartyRules.updateMemberProfile(party, player.UserId, input.TowerTier, input.DeckReady, false)
			local member = RaidPartyRules.findMember(party, player.UserId)
			local was = member ~= nil and member.Ready
			local done, why = RaidPartyRules.setReady(party, player.UserId, ready)
			-- 같은 값 재설정은 유효 활동이 아닙니다.
			return done, why, if done and was ~= ready then "Activity" else nil
		end)
		return if ok then { Ok = true } else fail(reason or "Store")
	elseif action == "SetDestination" then
		local draining = rejectIfDraining()
		if draining ~= nil then
			return draining
		end
		local partyId = localParty[player.UserId]
		local areaId = readInt(body.AreaId)
		local stage = readInt(body.Stage)
		if partyId == nil or areaId == nil or stage == nil then
			return fail(Reason.BadValue)
		end
		local reqTier = stageTier(areaId, stage)
		if reqTier == nil then
			return fail(Reason.BadValue)
		end
		local blockerNames: { string } = {}
		local ok, reason = mutateParty(partyId, function(party, _stamp)
			local same = party.AreaId == areaId and party.Stage == stage
			local done, why, blockers = RaidPartyRules.setDestination(party, player.UserId, areaId, stage, reqTier)
			table.clear(blockerNames)
			for _, userId in blockers do
				local member = RaidPartyRules.findMember(party, userId)
				if member ~= nil then
					table.insert(blockerNames, member.DisplayName)
				end
			end
			return done, why, if done and not same then "Activity" else nil
		end)
		return if ok then { Ok = true } else fail(reason or "Store", { Blockers = blockerNames, RequiredTier = reqTier })
	elseif action == "SetVisibility" then
		local partyId = localParty[player.UserId]
		if partyId == nil or not RaidPartyRules.isVisibility(body.Visibility) then
			return fail(Reason.BadValue)
		end
		local ok, reason = mutateParty(partyId, function(party, _stamp)
			local same = party.Visibility == body.Visibility
			local done, why = RaidPartyRules.setVisibility(party, player.UserId, body.Visibility)
			return done, why, if done and not same then "Activity" else nil
		end)
		return if ok then { Ok = true } else fail(reason or "Store")
	elseif action == "SetTitle" then
		local draining = rejectIfDraining()
		if draining ~= nil then
			return draining
		end
		local partyId = localParty[player.UserId]
		if partyId == nil then
			return fail(Reason.NotMember)
		end
		if body.Title ~= nil and typeof(body.Title) ~= "string" then
			return fail(Reason.BadValue)
		end
		-- 클라이언트의 필터 완료 표시는 읽지 않습니다. 사용자 지정 제목은 항상 여기서 거릅니다.
		local mode, text, titleReason = resolvePlayerTitle(player, body.Title, "SetTitle")
		if mode == nil or text == nil then
			return fail(titleReason or Reason.FilterFailed)
		end
		local previewOk, preview = freshParty(partyId)
		if not previewOk then
			return fail("Store")
		end
		if preview == nil then
			return fail(Reason.NotFound)
		end
		local decision = RaidPartyRules.titleDecision(preview, player.UserId, mode, text, now())
		if decision == "Same" then
			return { Ok = true, Party = partyView(preview) }
		end
		if decision ~= "Ok" then
			return fail(decision)
		end
		-- 필터링이 끝난 뒤에 파티장·대기 상태를 저장 안에서 다시 확인합니다.
		local ok, reason, stored = mutateParty(partyId, function(party, stamp)
			local done, why = RaidPartyRules.setTitle(party, player.UserId, mode, text, stamp)
			return done, why, nil
		end)
		if reason == "Same" then
			return { Ok = true, Party = partyView(stored or preview) }
		end
		if not ok or stored == nil then
			return fail(reason or "Store")
		end
		return { Ok = true, Party = partyView(stored) }
	elseif action == "TransferLeadership" then
		local draining = rejectIfDraining()
		if draining ~= nil then
			return draining
		end
		local partyId = localParty[player.UserId]
		local targetUserId = readInt(body.UserId)
		if partyId == nil or targetUserId == nil then
			return fail(Reason.BadValue)
		end
		local ok, reason = mutateParty(partyId, function(party, _stamp)
			local reqTier = stageTier(party.AreaId, party.Stage)
			if reqTier == nil then
				return false, Reason.BadValue
			end
			local done, why = RaidPartyRules.transferLeadership(party, player.UserId, targetUserId, reqTier)
			return done, why, if done then "Activity" else nil
		end)
		return if ok then { Ok = true } else fail(reason or "Store")
	elseif action == "Depart" then
		refreshProfile(player, false)
		return depart(player)
	elseif action == "InviteCandidates" then
		-- 클라이언트가 보낸 명단이 비어도, 이 서버에 있는 플레이어를 직접 모읍니다.
		local partyId = localParty[player.UserId]
		local items = {}
		for _, other in Players:GetPlayers() do
			if other == player or other.UserId == player.UserId or other.UserId == 0 then
				continue
			end
			local status = inviteTargetStatus(other.UserId, partyId)
			if status == "Lobby" and partyId ~= nil then
				local slotOk, exists = RaidPartyStore.hasInviteSlot(partyId, other.UserId)
				if not slotOk then
					status = "Unknown"
				elseif exists then
					status = "Pending"
				end
			end
			table.insert(items, {
				UserId = other.UserId,
				Status = status,
				Name = displayName(other),
			})
			if #items >= MAX_INVITE_CANDIDATES then
				break
			end
		end
		return { Ok = true, Items = items }
	elseif action == "Invite" then
		local targetUserId = readInt(body.UserId)
		if targetUserId == nil or targetUserId <= 0 then
			return fail(Reason.BadValue)
		end
		return sendInvite(player, targetUserId)
	elseif action == "ProfileInviteStatus" then
		local targetUserId = readInt(body.UserId)
		if targetUserId == nil or targetUserId <= 0 then
			return fail(Reason.BadValue)
		end
		return profileInviteStatus(player, targetUserId)
	elseif action == "ProfileInvite" then
		local targetUserId = readInt(body.UserId)
		if targetUserId == nil or targetUserId <= 0 then
			return fail(Reason.BadValue)
		end
		return sendProfileInvite(player, targetUserId)
	elseif action == "LaunchCode" then
		return createLaunchCode(player)
	elseif action == "InviteAnswer" then
		if body.Accept == true then
			local draining = rejectIfDraining()
			if draining ~= nil then
				return draining
			end
		end
		local inviteId = readString(body.InviteId, 64)
		local partyId = readString(body.PartyId, 64)
		if inviteId == nil or partyId == nil then
			return fail(Reason.BadValue)
		end
		if body.Accept ~= true then
			local ok, value = RaidPartyStore.getInvite(inviteId)
			if ok then
				local invite = readInvite(value)
				if invite ~= nil and invite.PartyId == partyId and invite.ToUserId == player.UserId then
					RaidPartyStore.releaseInviteSlot(partyId, player.UserId)
					RaidPartyStore.removeInvite(inviteId)
				end
			end
			return { Ok = true }
		end
		return joinParty(player, partyId, inviteId, readInt(body.AreaId), readInt(body.Stage))
	elseif action == "RetryMatch" then
		return fail("MatchEnded")
	elseif action == "DismissTicket" then
		if not RaidPartyStore.removeTicket(player.UserId) then
			return fail("Store")
		end
		return { Ok = true }
	end
	return fail(Reason.BadValue)
end

-- 개인 입장 차단: 파티에 남아 있는 동안 일반·나이트·속성 콘텐츠로 가지 못하고, 레이드는 대기실에서만 출발합니다.
local function entryGuard(player: Player, areaId: number): string?
	local area = AreaData.getArea(areaId)
	if area ~= nil and area.AreaType == Enums.AreaType.Raid then
		return LoadingPolicy.formatError("LD-PARTY", "레이드는 파티 대기실에서 출발해야 합니다.")
	end
	if localParty[player.UserId] ~= nil then
		return LoadingPolicy.formatError("LD-PARTY", "파티에 참가한 상태에서는 다른 콘텐츠에 입장할 수 없습니다.")
	end
	local ok, partyId = RaidPartyStore.getMember(player.UserId)
	if ok and partyId ~= nil then
		-- 입장을 막는 쪽의 판단이므로 저장소 오류 때 짧은 표시용 캐시도 씁니다.
		local shown = displayParty(partyId)
		local party = if shown ~= nil then evaluated(shown) else nil
		if party ~= nil and party.State == RaidPartyRules.State.Waiting and RaidPartyRules.findMember(party, player.UserId) ~= nil then
			localParty[player.UserId] = partyId
			return LoadingPolicy.formatError("LD-PARTY", "파티에 참가한 상태에서는 다른 콘텐츠에 입장할 수 없습니다.")
		end
	end
	return nil
end

-- 접속·이탈

local function refreshPresence(player: Player)
	presenceAt[player] = os.clock()
	RaidPartyStore.setPresence(player.UserId, { JobId = game.JobId, At = now() })
end

local function restoreMembership(player: Player)
	local ok, partyId = RaidPartyStore.getMember(player.UserId)
	if not ok or partyId == nil then
		return
	end
	local returned = false
	local stillMember = false
	local transferData: any = player:GetJoinData().TeleportData
	local unstartedFailure = false
	local previewOk, preview = RaidPartyStore.getParty(partyId)
	if previewOk and typeof(preview) == "table" and typeof(preview.MatchId) == "string" and preview.MatchId ~= "" then
		local matchOk, matchRecord = RaidPartyStore.getMatch(preview.MatchId)
		unstartedFailure = matchOk and RaidPartyRules.isUnstartedFailure(matchRecord)
	end
	local done, reason, stored = mutateParty(partyId, function(party, stamp)
		returned = false
		local transfer = party.Transfer
		local memberState = if transfer ~= nil then RaidContinuationRules.memberState(transfer, player.UserId) else nil
		local accessReturn = transfer ~= nil
			and typeof(transfer.AccessCode) == "string"
			and transfer.AccessCode ~= ""
			and typeof(transferData) == "table"
			and transferData.RaidAccess == true
		local destinationMatches = transfer ~= nil and (
			transfer.PrivateServerId == game.PrivateServerId
			or accessReturn
			or transfer.PublicLobby == true
		)
		local transferOpen = transfer == nil or transfer.Status == nil or transfer.Status == "Open"
			or transfer.Status == "Expired" or transfer.Status == "Blocked" or transfer.Status == "Completed"
		local validReturn = transfer ~= nil and transfer.Action == "Lobby" and transferOpen and memberState ~= "Left"
			and typeof(transferData) == "table"
			and transferData.RaidTransferId == transfer.Id
			and destinationMatches
			and (stamp < transfer.Deadline or transfer.Status == "Expired" or transfer.Status == "Completed")
		local member = RaidPartyRules.findMember(party, player.UserId) ~= nil
		local decision = RaidPartyRules.arrivalDecision(party.State, member, validReturn, unstartedFailure)
		if (decision == "Restore" or decision == "Connect") and typeof(transferData) == "table"
			and typeof(transferData.RaidTransferId) == "string" then
			local arrival = RaidContinuationRules.noteArrival(
				party, player.UserId, game.PrivateServerId, transferData.RaidTransferId, stamp, nil)
			if arrival == "Reject" then
				decision = "Remove"
			end
		end
		if decision == "Remove" or (decision == "RejectTransfer" and transfer ~= nil) then
			if member then
				RaidContinuationRules.remove(party, player.UserId, stamp)
				return true, nil
			end
			return false, Reason.NotMember
		end
		if decision == "Restore" then
			party.State = RaidPartyRules.State.Waiting
			party.Phase = nil
			party.LastActivityAt = stamp
			for _, entry in party.Members do
				entry.Ready = false
				entry.Connected = false
				entry.DisconnectedAt = stamp
			end
			if unstartedFailure then
				party.Transfer = nil
			end
		elseif unstartedFailure and transfer ~= nil then
			party.Transfer = nil
		end
		stillMember = RaidPartyRules.findMember(party, player.UserId) ~= nil
		if not stillMember or party.State ~= RaidPartyRules.State.Waiting then
			return false, Reason.NotMember
		end
		returned = RaidPartyRules.markConnected(party, player.UserId, stamp)
		local allConnected = true
		for _, member in party.Members do if not member.Connected then allConnected = false end end
		if allConnected then party.Transfer = nil end
		return true, nil
	end)
	if done and stored ~= nil and stillMember then
		localParty[player.UserId] = partyId
		applyPartyLocally(partyId, stored)
		if returned then
			push(player, { K = "Notice", Code = "Reconnected" })
		end
	elseif (done and not stillMember) or reason == Reason.NotMember or reason == Reason.NotFound then
		RaidPartyStore.releaseMember(player.UserId, partyId)
	end
end

local function onPlayerAdded(player: Player)
	refreshPresence(player)
	task.spawn(function()
		local data = PlayerDataService.waitFor(player, 60)
		if data == nil or player.Parent == nil then
			return
		end
		restoreMembership(player)
		RaidPartyStore.removeTicket(player.UserId)
		local joinOk, joinData = pcall(function()
			return player:GetJoinData()
		end)
		if joinOk and typeof(joinData) == "table" then
			local teleportData = (joinData :: any).TeleportData
			if typeof(teleportData) == "table" and typeof(teleportData.RaidNotice) == "string" then
				push(player, { K = "Notice", Code = `Match{teleportData.RaidNotice}` })
			end
		end
		local inviteId = readLaunchCode(player)
		if inviteId ~= nil then
			deliverInvite(player, inviteId)
		end
	end)
end

local function onPlayerRemoving(player: Player)
	local departing = departingPlayers[player]
	departingPlayers[player] = nil
	pushedVersion[player] = nil
	requestGate:forget(player)
	presenceAt[player] = nil
	local partyId = localParty[player.UserId]
	localParty[player.UserId] = nil
	task.spawn(RaidPartyStore.removePresence, player.UserId)
	-- 정상 출발 이동은 나가기가 아니며 방장 위임도 하지 않습니다(파티는 이미 Departed).
	if departing ~= nil or partyId == nil then
		return
	end
	task.spawn(function()
		mutateParty(partyId, function(party, stamp)
			return RaidPartyRules.markDisconnected(party, player.UserId, stamp), nil
		end)
	end)
end

-- 하트비트: 이 서버의 멤버가 아직 접속 중임을 기록하고, 시간 경과(보류 만료·방장 위임·빈 방 정리)를 반영합니다.
-- 만료 확인이 먼저라 하트비트가 만료된 파티를 되살리거나 만료 시각을 늘리지 않습니다.
-- 물리 TTL 은 고정된 최대 수명 기준이라 하트비트로 저장소 수명도 늘어나지 않습니다.
local function heartbeatParty(partyId: string, userIds: { number })
	local profiles: { [number]: RaidPartyRules.MemberInput } = {}
	for _, userId in userIds do
		local player = Players:GetPlayerByUserId(userId)
		local input = if player ~= nil then memberInput(player) else nil
		if input ~= nil then
			profiles[userId] = input
		end
	end
	local ok, reason, party = mutateParty(partyId, function(current, stamp)
		if current.State ~= RaidPartyRules.State.Waiting then
			return false, nil
		end
		RaidPartyRules.heartbeat(current, userIds, stamp)
		local changed = false
		for userId, input in profiles do
			if RaidPartyRules.updateMemberProfile(current, userId, input.TowerTier, input.DeckReady, false) then
				changed = true
			end
		end
		return true, nil, if changed then nil else "Quiet"
	end)
	if reason == "Store" then
		return
	end
	if party == nil then
		applyPartyLocally(partyId, nil)
		for _, userId in userIds do
			RaidPartyStore.releaseMember(userId, partyId)
		end
		return
	end
	if not ok then
		-- 쓰지 않은 Departed·Closed 상태도 로컬에 반영합니다(출발 처리·정리).
		applyPartyLocally(partyId, party)
	end
end

-- 캐시·출발 기록을 정리하고, 진단 값을 제한된 주기로 갱신합니다(서버 전용 속성, 로그 누적 없음).
local function getDiagnostics(): { [string]: number }
	local activeParties: { [string]: boolean } = {}
	local activeCount = 0
	for _, partyId in localParty do
		if not activeParties[partyId] then
			activeParties[partyId] = true
			activeCount += 1
		end
	end
	local cacheStats = partyCache:stats()
	local jobs, done = departures:counts()
	local indexCount = 0
	for _ in indexState do
		indexCount += 1
	end
	return {
		ActiveParties = activeCount,
		PartyCache = cacheStats.Count,
		PartyCacheEvicted = cacheStats.Evicted,
		PartyCacheExpired = cacheStats.Expired,
		DepartureJobs = jobs,
		DepartureDone = done,
		IndexState = indexCount,
		ExpiryCloses = expiryCloses,
		GateUsers = requestGate:userCount(),
		GateRejected = requestGate:rejected(),
	}
end

local function sweepLoop()
	local lastDiagnostic = -math.huge
	while true do
		task.wait(SWEEP_SECONDS)
		partyCache:sweep()
		departures:sweep()
		for partyId in table.clone(indexState) do
			if not hasLocalMember(partyId) then
				indexState[partyId] = nil
			end
		end
		if os.clock() - lastDiagnostic >= DIAGNOSTIC_SECONDS then
			lastDiagnostic = os.clock()
			local diagnostics = getDiagnostics()
			local openDiagnostics = PlayerDataService.getDiagnostics()
			diagnostics.OpenRecords = openDiagnostics.OpenRecords
			for key, value in diagnostics do
				script:SetAttribute(`Diag_{key}`, value)
			end
		end
	end
end

function RaidPartyService.getDiagnostics(): { [string]: number }
	return getDiagnostics()
end

local function heartbeatLoop()
	while true do
		task.wait(Config.HeartbeatSeconds)
		local byParty: { [string]: { number } } = {}
		for userId, partyId in localParty do
			if Players:GetPlayerByUserId(userId) == nil then
				continue
			end
			local list = byParty[partyId]
			if list == nil then
				list = {}
				byParty[partyId] = list
			end
			table.insert(list, userId)
		end
		for partyId, userIds in byParty do
			task.spawn(heartbeatParty, partyId, userIds)
		end
		for _, player in Players:GetPlayers() do
			local last = presenceAt[player]
			if last == nil or os.clock() - last >= PRESENCE_REFRESH_SECONDS then
				task.spawn(refreshPresence, player)
			end
		end
	end
end

local function onMessage(message: { [string]: any })
	local kind = message.K
	if kind == "P" and typeof(message.Id) == "string" then
		local partyId = message.Id
		if hasLocalMember(partyId) then
			task.spawn(function()
				local ok, party = readStoredParty(partyId)
				if ok then
					applyPartyLocally(partyId, party)
				end
			end)
		end
	elseif kind == "I" and typeof(message.To) == "number" and typeof(message.Id) == "string" then
		local player = Players:GetPlayerByUserId(message.To)
		if player ~= nil then
			task.spawn(deliverInvite, player, message.Id)
		end
	elseif kind == "D" and typeof(message.Id) == "string" and typeof(message.M) == "string" then
		if hasLocalMember(message.Id) then
			startDeparture(message.Id, message.M)
		end
	elseif kind == "S" and typeof(message.U) == "number" then
		RaidSettlementService.requestClaim(message.U)
	end
end

function RaidPartyService.isInParty(player: Player): boolean
	return localParty[player.UserId] ~= nil
end

-- 이미 레이드 예약 서버로 나가는 중이면 로비 버전 이동보다 그 출발이 우선입니다.
function RaidPartyService.isRaidDeparting(player: Player): boolean
	return departingPlayers[player] ~= nil
end

function RaidPartyService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = REMOTE_FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	local request = Instance.new("RemoteFunction")
	request.Name = "Request"
	request.Parent = folder
	requestRemote = request
	local pushEvent = Instance.new("RemoteEvent")
	pushEvent.Name = "Push"
	pushEvent.Parent = folder
	pushRemote = pushEvent

	request.OnServerInvoke = function(player: Player, action: unknown, payload: unknown)
		local ok, result = pcall(handleRequest, player, action, payload)
		if not ok then
			warn(`[RaidPartyService] {player.Name} {tostring(action)} 처리 오류: {result}`)
			return fail("Error")
		end
		return result
	end

	AreaTeleportService.setEntryGuard(entryGuard)
	DeckService.onDeckChanged(function(player: Player, areaId: number?)
		if areaId ~= nil and RaidDeck.isRaidArea(areaId) then
			refreshProfile(player, true)
		end
	end)

	TeleportService.TeleportInitFailed:Connect(function(player: Player, result: Enum.TeleportResult, errorMessage: string)
		local departing = departingPlayers[player]
		if departing == nil then
			return
		end
		LoadingDiagnostics.record("server", {
			Phase = "TeleportInitFailed",
			PlayerUserId = player.UserId,
			Mode = "Raid",
			SessionId = departing.MatchId,
			ServerId = departing.ServerId,
			Result = result.Name,
			TeleportAttempts = departing.Attempts,
		})
		if now() >= departing.Deadline then
			abandonDeparture(player, departing)
			return
		end
		local grouped = groupDepartures[departing.MatchId]
		if grouped ~= nil then
			local delay = if result == Enum.TeleportResult.Flooded
				then PlaceTeleportUtil.getFloodDelaySeconds()
				elseif result == Enum.TeleportResult.Failure or GamePlaceSessionRules.teleportBusy(errorMessage) then 3
				else 0
			if delay == 0 then
				grouped.Attempts = GamePlaceSessionRules.MaxTravelAttempts
				grouped.Pending = false
				warn(`[RaidPartyService] {player.Name} 레이드 이동 실패({result.Name}): {errorMessage}`)
			end
			-- 한 명의 실패로 파티원마다 다시 보내지 않습니다.
			noteGroupFailure(departing.MatchId, delay)
			return
		end
		if result == Enum.TeleportResult.Flooded then
			queueRaidRetry(player, departing, PlaceTeleportUtil.getFloodDelaySeconds())
			return
		end
		if result == Enum.TeleportResult.Failure or GamePlaceSessionRules.teleportBusy(errorMessage) then
			queueRaidRetry(player, departing, 3)
			return
		end
		departing.Attempts = GamePlaceSessionRules.MaxTravelAttempts
		departing.Pending = false
		queueRaidRetry(player, departing, 0)
		warn(`[RaidPartyService] {player.Name} 레이드 이동 실패({result.Name}): {errorMessage}`)
	end)

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end

	task.spawn(function()
		RaidPartyStore.subscribe(onMessage)
	end)
	task.spawn(heartbeatLoop)
	task.spawn(sweepLoop)

	game:BindToClose(function()
		-- 서버 종료는 정상 나가기가 아닙니다. 끊김으로 기록해 좌석 보류·방장 위임이 바로 시작되게 합니다.
		local pending = 0
		for userId, partyId in localParty do
			pending += 1
			task.spawn(function()
				mutateParty(partyId, function(party, stamp)
					return RaidPartyRules.markDisconnected(party, userId, stamp), nil
				end)
				pending -= 1
			end)
		end
		local deadline = os.clock() + 5
		while pending > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

return RaidPartyService
