--!strict
--[[
	RaidPartyService (Server, Lobby Place)
	역할: 레이드 파티 모집·대기실·초대·출발·재접속을 처리합니다.
	- 파티 상태의 기준은 RaidPartyStore(MemoryStore)입니다. 이 서버는 목록·파티 캐시만 들고 있고,
	  MessagingService 알림을 받으면 저장소를 다시 읽습니다.
	- 모든 변경은 UpdateAsync 안에서 RaidPartyRules 로만 합니다. 마지막 자리 동시 참가, 나가기·출발 경합,
	  중복 출발은 저장소 쪽에서 한 번만 성공합니다.
	- 클라이언트는 정원·권한·준비·비용을 정하지 않습니다. 요청은 항상 서버에서 다시 검증합니다.
	- 출발: 방장 서버가 예약 서버를 만들고 매치 기록(접근 코드 포함, 서버 내부 전용)을 쓴 뒤 파티를 Departed 로 바꿉니다.
	  각 로비 서버는 알림을 받아 자기 서버에 있는 명단 유저만 같은 예약 서버로 보냅니다.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local Enums = require(Shared:WaitForChild("Enums"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local RaidPartyRules = require(Shared:WaitForChild("RaidPartyRules"))
local RaidDeck = require(Shared:WaitForChild("RaidDeck"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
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

type Party = RaidPartyRules.Party
type Summary = RaidPartyRules.Summary
type Result = { [string]: any }

local REMOTE_FOLDER_NAME = "RaidPartyRemotes"
local LIST_CACHE_SECONDS = IngameConstants.RaidPartyList.CacheSeconds
local PRESENCE_REFRESH_SECONDS = 30
local MAX_INVITE_CANDIDATES = 24
local ACTION_COOLDOWN: { [string]: number } = {
	List = 1.5,
	QuickPick = 1.5,
	InviteCandidates = 3,
	Invite = 0.8,
	ProfileInvite = 0.8,
	ProfileInviteStatus = 0,
	LaunchCode = 2,
}
local DEFAULT_COOLDOWN = 0.3

local Reason = RaidPartyRules.Reason
local Config = RaidPartyRules.Config

local RaidPartyService = {}

local isInitialized = false
local requestRemote: RemoteFunction? = nil
local pushRemote: RemoteEvent? = nil
-- 이 서버에 있는 유저 → 소속 파티 ID
local localParty: { [number]: string } = {}
local partyCache: { [string]: Party } = {}
local pushedVersion: { [Player]: string } = {}
local departingPlayers: { [Player]: { MatchId: string, Options: TeleportOptions } } = {}
local lastActionAt: { [Player]: { [string]: number } } = {}
local presenceAt: { [Player]: number } = {}
local listCache: { At: number, Items: { Summary } } = { At = -math.huge, Items = {} }
local candidateCache: { [Player]: { At: number, Result: { any } } } = {}
local handledDepartures: { [string]: boolean } = {}
local handleDepartureRef: (partyId: string, matchId: string) -> ()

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
	return {
		Id = party.Id,
		Version = party.Version,
		State = party.State,
		LeaderUserId = party.LeaderUserId,
		AreaId = party.AreaId,
		Stage = party.Stage,
		Visibility = party.Visibility,
		Members = members,
		Occupied = #party.Members,
		MaxMembers = Config.MaxMembers,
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

-- 이 서버에 있는 파티 멤버에게 최신 상태를 보냅니다. 파티에서 빠진 유저는 소속을 지웁니다.
local function applyPartyLocally(partyId: string, party: Party?)
	if party ~= nil then
		partyCache[partyId] = party
	else
		partyCache[partyId] = nil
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
			if party.MatchId ~= "" and handledDepartures[partyId] ~= true then
				handledDepartures[partyId] = true
				task.spawn(handleDepartureRef, partyId, party.MatchId)
			end
			continue
		else
			localParty[userId] = nil
			pushParty(player, nil)
			if party ~= nil and party.State == RaidPartyRules.State.Closed and party.CloseReason == "Disbanded" then
				push(player, { K = "Notice", Code = "Disbanded" })
			elseif party ~= nil and party.State == RaidPartyRules.State.Waiting then
				push(player, { K = "Notice", Code = "Removed" })
			end
		end
	end
end

local function syncIndex(party: Party)
	if party.State == RaidPartyRules.State.Waiting and party.Visibility == RaidPartyRules.Visibility.Public then
		RaidPartyStore.indexPut(RaidPartyRules.summary(party))
	else
		RaidPartyStore.indexRemove(party.Id)
	end
end

local function notifyChanged(party: Party)
	RaidPartyStore.publish({ K = "P", Id = party.Id })
end

-- 파티를 원자적으로 바꿉니다. mutate 는 (party, now) 를 받아 성공 여부와 사유를 돌려줍니다.
-- 실패하면 쓰지 않습니다. 성공하면 버전을 올리고 캐시·인덱스·알림·로컬 푸시까지 처리합니다.
local function mutateParty(partyId: string, mutate: (Party, number) -> (boolean, string?)): (boolean, string?, Party?)
	local okResult = false
	local reasonResult: string? = nil
	local expired: { number } = {}
	local called, stored = RaidPartyStore.updateParty(partyId, function(old: any)
		okResult = false
		reasonResult = nil
		local party = readParty(old)
		if party == nil then
			reasonResult = Reason.NotFound
			return nil
		end
		local stamp = now()
		local _, removed = RaidPartyRules.normalize(party, stamp)
		expired = removed
		local ok, reason = mutate(party, stamp)
		okResult = ok
		reasonResult = reason
		if not ok then
			return nil
		end
		RaidPartyRules.touch(party, stamp)
		return party
	end)
	if not called then
		return false, "Store", nil
	end
	local party = readParty(stored)
	if okResult and party ~= nil then
		for _, userId in expired do
			RaidPartyStore.releaseMember(userId, partyId)
		end
		syncIndex(party)
		notifyChanged(party)
		applyPartyLocally(partyId, party)
	end
	return okResult, reasonResult, party
end

local function fetchParty(partyId: string): Party?
	local ok, value = RaidPartyStore.getParty(partyId)
	if not ok then
		return partyCache[partyId]
	end
	local party = readParty(value)
	if party ~= nil then
		partyCache[partyId] = party
	end
	return party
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
	local party = fetchParty(current)
	if party ~= nil then
		RaidPartyRules.normalize(party, now())
	end
	if party ~= nil and party.State == RaidPartyRules.State.Waiting and RaidPartyRules.findMember(party, userId) ~= nil then
		return false, nil, current
	end
	return true, current, nil
end

local function claimFor(userId: number, partyId: string): (boolean, string?)
	local canClaim, replaceable, holder = resolveExistingMembership(userId)
	if holder ~= nil then
		return false, holder
	end
	if not canClaim then
		return false, nil
	end
	local called, claimed, otherHolder = RaidPartyStore.claimMember(userId, partyId, replaceable)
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
		listCache = { At = os.clock(), Items = items :: any }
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

local function teleportToMatch(player: Player, match: any, slot: number)
	local options = Instance.new("TeleportOptions")
	options.ReservedServerAccessCode = match.AccessCode
	options:SetTeleportData({
		AreaId = match.AreaId,
		Stage = match.Stage,
		RaidMatchId = match.MatchId,
		RaidSlot = slot,
		ReturnPlaceId = game.PlaceId,
		LoadingEntryId = match.MatchId,
	})
	departingPlayers[player] = { MatchId = match.MatchId, Options = options }
	push(player, { K = "Depart", MatchId = match.MatchId, AreaId = match.AreaId, Stage = match.Stage })
	task.spawn(function()
		-- 이동 직전 저장으로 Game 서버의 세션 잠금 대기를 줄입니다. 실패해도 이동은 같은 매치로 재시도할 수 있습니다.
		PlayerDataService.saveNowAwait(player)
		if player.Parent == nil then
			return
		end
		local ok, err = PlaceTeleportUtil.teleportAsync(Constants.PlaceId.Game, { player }, options)
		if not ok then
			departingPlayers[player] = nil
			push(player, {
				K = "DepartFailed",
				MatchId = match.MatchId,
				Message = LoadingPolicy.formatError("LD-TELEPORT", PlaceTeleportUtil.formatError(err)),
			})
		end
	end)
end

local function handleDeparture(partyId: string, matchId: string)
	local ok, match = RaidPartyStore.getMatch(matchId)
	if not ok or typeof(match) ~= "table" or typeof(match.Roster) ~= "table" then
		handledDepartures[partyId] = nil -- 다음 하트비트가 같은 매치를 다시 읽습니다.
		warn(`[RaidPartyService] 출발 매치 {matchId} 기록을 읽지 못했습니다.`)
		return
	end
	local rosterSlot: { [number]: number } = {}
	for _, entry in match.Roster do
		if typeof(entry) == "table" and typeof(entry.UserId) == "number" then
			rosterSlot[entry.UserId] = entry.Slot
		end
	end
	for userId, localId in localParty do
		if localId ~= partyId then
			continue
		end
		localParty[userId] = nil
		local player = Players:GetPlayerByUserId(userId)
		if player == nil then
			continue
		end
		pushParty(player, nil)
		local slot = rosterSlot[userId]
		if slot ~= nil then
			teleportToMatch(player, match, slot)
		else
			-- 준비하지 않았거나 끊겨 있던 멤버는 명단에서 빠지고 대기실 예약도 끝납니다.
			push(player, { K = "Notice", Code = "LeftBehind" })
		end
	end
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

local function rosterTicket(party: Party, entry: RaidPartyRules.RosterEntry): { [string]: any }
	return {
		MatchId = party.MatchId, PartyId = party.Id, AreaId = party.AreaId, Stage = party.Stage,
		Slot = entry.Slot, State = "Departing", At = party.DepartedAt,
	}
end

-- 출발 티켓 쓰기가 실패하면 Members -> Departed 파티의 확정 명단이 복귀 경로입니다.
local function getReconnectTicket(userId: number): (boolean, any)
	local memberOk, partyId = RaidPartyStore.getMember(userId)
	if not memberOk then
		return false, nil
	end
	local ticketOk, ticket = RaidPartyStore.getTicket(userId)
	if partyId ~= nil then
		local partyOk, value = RaidPartyStore.getParty(partyId)
		if not partyOk then
			return false, nil
		end
		local party = readParty(value)
		if party ~= nil and party.State == RaidPartyRules.State.Departed
			and now() - party.DepartedAt < RaidPartyStore.TICKET_TTL then
			local entry = RaidPartyRules.rosterHas(party.Roster, userId)
			if entry ~= nil then
				if ticketOk and typeof(ticket) == "table" and ticket.MatchId == party.MatchId then
					return true, ticket
				end
				return true, rosterTicket(party, entry)
			end
		end
	end
	return ticketOk, ticket
end

local function depart(player: Player): Result
	local partyId = localParty[player.UserId]
	if partyId == nil then
		return fail(Reason.NotMember)
	end
	local party = fetchParty(partyId)
	if party == nil then
		return fail(Reason.NotFound)
	end
	RaidPartyRules.normalize(party, now())
	local reqTier = stageTier(party.AreaId, party.Stage)
	if reqTier == nil then
		return fail(Reason.BadValue)
	end
	local okPre, reasonPre, roster = RaidPartyRules.canDepart(party, player.UserId, reqTier)
	if not okPre then
		return fail(reasonPre or Reason.BadValue)
	end
	local reservedOk, accessCode, privateServerId = pcall(function()
		return TeleportService:ReserveServer(Constants.PlaceId.Game)
	end)
	if not reservedOk or typeof(accessCode) ~= "string" or typeof(privateServerId) ~= "string" then
		warn(`[RaidPartyService] 예약 서버 생성 실패: {accessCode}`)
		return fail("Reserve")
	end
	local matchId = HttpService:GenerateGUID(false)
	local match = {
		MatchId = matchId,
		PartyId = partyId,
		AreaId = party.AreaId,
		Stage = party.Stage,
		Roster = roster,
		AccessCode = accessCode,
		PrivateServerId = privateServerId,
		State = "Departing",
		CreatedAt = now(),
	}
	-- 매치 기록을 먼저 씁니다. 파티 전환이 실패하면 쓰이지 않은 기록만 만료로 사라집니다.
	if not RaidPartyStore.setMatch(match) or not RaidPartyStore.setServerMatch(privateServerId, matchId) then
		return fail("Store")
	end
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
		return true, nil
	end)
	if not ok or stored == nil then
		return fail(reason or "Store")
	end
	for _, member in stored.Members do
		local entry = RaidPartyRules.rosterHas(stored.Roster, member.UserId)
		if entry == nil or RaidPartyStore.setTicket(member.UserId, rosterTicket(stored, entry)) then
			RaidPartyStore.releaseMember(member.UserId, partyId)
		end
	end
	RaidPartyStore.indexRemove(partyId)
	RaidPartyStore.publish({ K = "D", Id = partyId, M = matchId })
	if handledDepartures[partyId] ~= true then
		handledDepartures[partyId] = true
		handleDeparture(partyId, matchId)
	end
	return { Ok = true, MatchId = matchId, Count = #roster }
end

-- 출발 이동 실패·재접속 뒤 같은 매치로 다시 보냅니다. 매치가 끝났으면 로비 정산 경로로 안내합니다.
local function retryMatch(player: Player): Result
	local ok, ticket = getReconnectTicket(player.UserId)
	if not ok then
		return fail("Store")
	end
	if typeof(ticket) ~= "table" or typeof(ticket.MatchId) ~= "string" then
		return fail("NoTicket")
	end
	if ticket.State == "Ended" then
		return fail("MatchEnded")
	end
	local matchOk, match = RaidPartyStore.getMatch(ticket.MatchId)
	if not matchOk then
		return fail("Store")
	end
	if typeof(match) ~= "table" or match.State == "Ended" then
		return fail("MatchEnded")
	end
	teleportToMatch(player, match, tonumber(ticket.Slot) or 1)
	return { Ok = true }
end

local function ticketView(ticket: any): any
	if typeof(ticket) ~= "table" or typeof(ticket.MatchId) ~= "string" then
		return nil
	end
	return {
		MatchId = ticket.MatchId,
		AreaId = ticket.AreaId,
		Stage = ticket.Stage,
		State = ticket.State,
	}
end

-- 초대

local function inviteView(invite: any, party: Party?): any
	local info = if party ~= nil then stageInfo(party.AreaId, party.Stage) else nil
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
	local party = fetchParty(invite.PartyId)
	if party == nil then
		return
	end
	RaidPartyRules.normalize(party, now())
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

-- 로비 Place 에 있고 파티가 없는 친구인지 확인합니다. Game Place 유저에게는 보내지 않습니다.
local function inviteTargetStatus(userId: number): string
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
	if partyId ~= nil then
		local party = fetchParty(partyId)
		if party ~= nil and party.State == RaidPartyRules.State.Waiting and RaidPartyRules.findMember(party, userId) ~= nil then
			return "InParty"
		end
	end
	return "Lobby"
end

local function sendInvite(player: Player, targetUserId: number): Result
	local partyId = localParty[player.UserId]
	if partyId == nil then
		return fail(Reason.NotMember)
	end
	if targetUserId == player.UserId then
		return fail(Reason.BadValue)
	end
	local party = fetchParty(partyId)
	if party == nil then
		return fail(Reason.NotFound)
	end
	local canSend, sendReason = RaidPartyRules.canInvite(party, player.UserId)
	if not canSend then
		return fail(sendReason or Reason.BadValue)
	end
	if not isFriend(player, targetUserId) then
		return fail("NotFriend")
	end
	local status = inviteTargetStatus(targetUserId)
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
		local party = fetchParty(partyId)
		if party == nil then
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
	local party = if partyId ~= nil then fetchParty(partyId) else nil
	if partyId == nil or party == nil then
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
	local fresh = fetchParty(partyId)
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
	local partyId = localParty[player.UserId]
	if partyId == nil then
		return fail(Reason.NotMember)
	end
	local party = fetchParty(partyId)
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
	if localParty[player.UserId] == partyId then
		return { Ok = true, Party = partyView(partyCache[partyId]) }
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
	local preview = fetchParty(partyId)
	if preview == nil then
		return fail(Reason.NotFound)
	end
	RaidPartyRules.normalize(preview, now())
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
	local claimed, holder = claimFor(player.UserId, partyId)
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
		return RaidPartyRules.addMember(party, input, reqTier, stamp)
	end)
	if not ok or stored == nil then
		RaidPartyStore.releaseMember(player.UserId, partyId)
		return fail(reason or "Store")
	end
	localParty[player.UserId] = partyId
	applyPartyLocally(partyId, stored)
	return { Ok = true, Party = partyView(stored) }
end

local function createParty(player: Player, areaId: number, stage: number, visibility: string): Result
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
	local partyId = HttpService:GenerateGUID(false)
	local claimed, holder = claimFor(player.UserId, partyId)
	if not claimed then
		return fail(if holder ~= nil then Reason.AlreadyMember else "Store", { PartyId = holder })
	end
	local called, stored = RaidPartyStore.updateParty(partyId, function(old: any)
		if old ~= nil then
			return nil
		end
		return RaidPartyRules.newParty(partyId, input, areaId, stage, visibility, now())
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
	local removed: { number } = {}
	local ok, reason, stored = mutateParty(partyId, function(party, _stamp)
		local done, why, out = RaidPartyRules.leave(party, player.UserId, mode)
		removed = out
		return done, why
	end)
	if not ok then
		if reason == Reason.NotMember or reason == Reason.NotFound or reason == Reason.Closed then
			localParty[player.UserId] = nil
			pushParty(player, nil)
			RaidPartyStore.releaseMember(player.UserId, partyId)
			return { Ok = true }
		end
		return fail(reason or "Store")
	end
	for _, userId in removed do
		RaidPartyStore.releaseMember(userId, partyId)
	end
	localParty[player.UserId] = nil
	pushParty(player, nil)
	if stored ~= nil and stored.State == RaidPartyRules.State.Closed then
		RaidPartyStore.indexRemove(partyId)
	end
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

local function allowAction(player: Player, action: string): boolean
	local bucket = lastActionAt[player]
	if bucket == nil then
		bucket = {}
		lastActionAt[player] = bucket
	end
	local cooldown = ACTION_COOLDOWN[action] or DEFAULT_COOLDOWN
	local stamp = os.clock()
	local last = bucket[action]
	if last ~= nil and stamp - last < cooldown then
		return false
	end
	bucket[action] = stamp
	return true
end

local function handleRequest(player: Player, action: unknown, payload: unknown): Result
	if typeof(action) ~= "string" then
		return fail(Reason.BadValue)
	end
	if not allowAction(player, action) then
		return fail("Cooldown")
	end
	if departingPlayers[player] ~= nil and action ~= "GetState" then
		return fail("Departing")
	end
	local body: any = if typeof(payload) == "table" then payload else {}

	if action == "GetState" then
		local partyId = localParty[player.UserId]
		local party = if partyId ~= nil then fetchParty(partyId) else nil
		local ticketOk, ticket = getReconnectTicket(player.UserId)
		return {
			Ok = true,
			Party = partyView(if party ~= nil and party.State == RaidPartyRules.State.Waiting then party else nil),
			Ticket = if ticketOk then ticketView(ticket) else nil,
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
		return createParty(player, areaId, stage, visibility)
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
			return RaidPartyRules.setReady(party, player.UserId, ready)
		end)
		return if ok then { Ok = true } else fail(reason or "Store")
	elseif action == "SetDestination" then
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
			local done, why, blockers = RaidPartyRules.setDestination(party, player.UserId, areaId, stage, reqTier)
			table.clear(blockerNames)
			for _, userId in blockers do
				local member = RaidPartyRules.findMember(party, userId)
				if member ~= nil then
					table.insert(blockerNames, member.DisplayName)
				end
			end
			return done, why
		end)
		return if ok then { Ok = true } else fail(reason or "Store", { Blockers = blockerNames, RequiredTier = reqTier })
	elseif action == "SetVisibility" then
		local partyId = localParty[player.UserId]
		if partyId == nil or not RaidPartyRules.isVisibility(body.Visibility) then
			return fail(Reason.BadValue)
		end
		local ok, reason = mutateParty(partyId, function(party, _stamp)
			return RaidPartyRules.setVisibility(party, player.UserId, body.Visibility)
		end)
		return if ok then { Ok = true } else fail(reason or "Store")
	elseif action == "Depart" then
		refreshProfile(player, false)
		return depart(player)
	elseif action == "InviteCandidates" then
		local cached = candidateCache[player]
		if cached ~= nil and os.clock() - cached.At < 10 then
			return { Ok = true, Items = cached.Result }
		end
		local items = {}
		if typeof(body.UserIds) == "table" then
			local count = 0
			for _, value in body.UserIds do
				local userId = readInt(value)
				if userId == nil or userId <= 0 or userId == player.UserId then
					continue
				end
				count += 1
				if count > MAX_INVITE_CANDIDATES then
					break
				end
				local status = if isFriend(player, userId) then inviteTargetStatus(userId) else "NotFriend"
				table.insert(items, { UserId = userId, Status = status })
			end
		end
		candidateCache[player] = { At = os.clock(), Result = items }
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
		local inviteId = readString(body.InviteId, 64)
		local partyId = readString(body.PartyId, 64)
		if inviteId == nil or partyId == nil then
			return fail(Reason.BadValue)
		end
		if body.Accept ~= true then
			return { Ok = true }
		end
		return joinParty(player, partyId, inviteId, readInt(body.AreaId), readInt(body.Stage))
	elseif action == "RetryMatch" then
		return retryMatch(player)
	elseif action == "DismissTicket" then
		local ok, ticket = getReconnectTicket(player.UserId)
		if not ok then
			return fail("Store")
		end
		if typeof(ticket) == "table" and typeof(ticket.PartyId) == "string" then
			if not RaidPartyStore.releaseMember(player.UserId, ticket.PartyId) then
				return fail("Store")
			end
		end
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
		local party = fetchParty(partyId)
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
	local done, reason, stored = mutateParty(partyId, function(party, stamp)
		returned = false
		if party.State == RaidPartyRules.State.Departed and RaidPartyRules.rosterHas(party.Roster, player.UserId) ~= nil then
			return false, "Departing"
		end
		stillMember = RaidPartyRules.findMember(party, player.UserId) ~= nil
		if not stillMember or party.State ~= RaidPartyRules.State.Waiting then
			return false, Reason.NotMember
		end
		returned = RaidPartyRules.markConnected(party, player.UserId, stamp)
		return true, nil
	end)
	if done and stored ~= nil and stillMember then
		localParty[player.UserId] = partyId
		applyPartyLocally(partyId, stored)
		if returned then
			push(player, { K = "Notice", Code = "Reconnected" })
		end
	elseif reason == Reason.NotMember or reason == Reason.NotFound then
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
		local ticketOk, ticket = getReconnectTicket(player.UserId)
		local view = if ticketOk then ticketView(ticket) else nil
		if view ~= nil and view.State ~= "Ended" then
			push(player, { K = "Ticket", Ticket = view })
		end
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
	lastActionAt[player] = nil
	presenceAt[player] = nil
	candidateCache[player] = nil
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
local function heartbeatParty(partyId: string, userIds: { number })
	local removed: { number } = {}
	local changed = false
	local profiles: { [number]: RaidPartyRules.MemberInput } = {}
	for _, userId in userIds do
		local player = Players:GetPlayerByUserId(userId)
		local input = if player ~= nil then memberInput(player) else nil
		if input ~= nil then
			profiles[userId] = input
		end
	end
	local called, stored = RaidPartyStore.updateParty(partyId, function(old: any)
		local party = readParty(old)
		if party == nil then
			return nil
		end
		local stamp = now()
		RaidPartyRules.heartbeat(party, userIds, stamp)
		local normalized, out = RaidPartyRules.normalize(party, stamp)
		removed = out
		changed = normalized
		for userId, input in profiles do
			if RaidPartyRules.updateMemberProfile(party, userId, input.TowerTier, input.DeckReady, false) then
				changed = true
			end
		end
		if changed then
			RaidPartyRules.touch(party, stamp)
		end
		return party
	end)
	if not called then
		return
	end
	local party = readParty(stored)
	if party == nil then
		applyPartyLocally(partyId, nil)
		for _, userId in userIds do
			localParty[userId] = nil
			RaidPartyStore.releaseMember(userId, partyId)
		end
		return
	end
	for _, userId in removed do
		RaidPartyStore.releaseMember(userId, partyId)
	end
	syncIndex(party)
	if changed then
		notifyChanged(party)
	end
	applyPartyLocally(partyId, party)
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
		for _, localId in localParty do
			if localId == partyId then
				task.spawn(function()
					applyPartyLocally(partyId, fetchParty(partyId))
				end)
				return
			end
		end
	elseif kind == "I" and typeof(message.To) == "number" and typeof(message.Id) == "string" then
		local player = Players:GetPlayerByUserId(message.To)
		if player ~= nil then
			task.spawn(deliverInvite, player, message.Id)
		end
	elseif kind == "D" and typeof(message.Id) == "string" and typeof(message.M) == "string" then
		local partyId = message.Id
		if handledDepartures[partyId] == true then
			return
		end
		for _, localId in localParty do
			if localId == partyId then
				handledDepartures[partyId] = true
				task.spawn(handleDeparture, partyId, message.M)
				return
			end
		end
	elseif kind == "S" and typeof(message.U) == "number" then
		RaidSettlementService.requestClaim(message.U)
	end
end

function RaidPartyService.isInParty(player: Player): boolean
	return localParty[player.UserId] ~= nil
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
		task.wait(PlaceTeleportUtil.getRetryDelaySeconds())
		if player.Parent == nil or departingPlayers[player] ~= departing then
			return
		end
		local ok, err = PlaceTeleportUtil.teleportAsync(Constants.PlaceId.Game, { player }, departing.Options)
		if ok then
			return
		end
		departingPlayers[player] = nil
		warn(`[RaidPartyService] {player.Name} 레이드 이동 실패({result.Name}): {errorMessage} / {err}`)
		push(player, {
			K = "DepartFailed",
			MatchId = departing.MatchId,
			Message = LoadingPolicy.formatError("LD-TELEPORT", PlaceTeleportUtil.formatError(errorMessage)),
		})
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
