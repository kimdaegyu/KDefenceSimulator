--!strict
--[[
	LobbyPlayerDirectory (Shared)
	역할: Lobby 유저리스트 공개 DTO 의 타입, 생성, 비교, 정렬, revision 판정 규칙.
	      서버(LobbyPlayerDirectoryService)와 클라이언트(LobbyPlayerDirectoryController)가 같이 씁니다.
	      다른 모듈을 require 하지 않아 scripts/tests 에서 그대로 검증할 수 있습니다.

	공개 범위: UserId, Username(Player.Name), 로딩 상태, TowerTier, AuraPower, 레이드 덱 8슬롯(유닛 ID·레벨).
	재화·아이템·패스·구매·설정·보유 유닛 전체·저장 문서 참조는 DTO 에 넣지 않습니다.
]]

export type LoadState = "Loading" | "Loaded" | "Failed"

export type DeckSlot = {
	SlotIndex: number,
	-- 빈 슬롯은 0 입니다.
	UnitId: number,
	-- 빈 슬롯은 0, 장착 유닛은 대상 Units 의 레벨입니다.
	Level: number,
}

export type Entry = {
	UserId: number,
	Username: string,
	Loaded: boolean,
	LoadState: LoadState,
	-- Loaded 가 아닐 때는 nil 입니다. 임시 0 을 실제 값처럼 보내지 않습니다.
	TowerTier: number?,
	AuraPower: number?,
	-- Loaded 이면 항상 SlotCount 개, 아니면 비어 있습니다.
	DeckSlots: { DeckSlot },
	-- Studio 로비 부하 테스트 모델입니다. Player 가 아니며 파티·초대 대상이 아닙니다.
	LoadTest: boolean?,
}

export type Snapshot = {
	Revision: number,
	Capacity: number,
	Players: { Entry },
}

-- 저장 데이터 중 공개 DTO 를 만드는 데 읽는 부분만 구조적으로 표현합니다.
export type SourceData = {
	Account: { AuraPower: number, LevelSupportUnitId: number? },
	RaidDeck: { [string]: number }?,
	Units: { [string]: { Level: number } },
}

export type BuildOptions = {
	SlotCount: number,
	UnitKey: (unitId: number) -> string,
	MaxLevel: ((unitId: number) -> number?)?,
}

local LobbyPlayerDirectory = {}

-- 요청한 로비 정원입니다. 게시 설정의 실제 최대 인원과 다르면 서버가 경고합니다.
LobbyPlayerDirectory.Capacity = 50
LobbyPlayerDirectory.RemoteFolderName = "LobbyPlayerDirectoryRemotes"
LobbyPlayerDirectory.SnapshotEventName = "Snapshot"
LobbyPlayerDirectory.FetchFunctionName = "FetchSnapshot"
LobbyPlayerDirectory.SyncIntervalSeconds = 1
LobbyPlayerDirectory.FetchCooldownSeconds = 1

local function toCount(value: any): number?
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return nil
	end
	return math.max(0, math.floor(value))
end

local function unloadedEntry(userId: number, username: string, failed: boolean): Entry
	local state: LoadState = if failed then "Failed" else "Loading"
	local slots: { DeckSlot } = {}
	return {
		UserId = userId,
		Username = username,
		Loaded = false,
		LoadState = state,
		TowerTier = nil,
		AuraPower = nil,
		DeckSlots = slots,
	}
end

function LobbyPlayerDirectory.buildEntry(
	userId: number,
	username: string,
	loadState: LoadState,
	data: SourceData?,
	towerTier: number?,
	options: BuildOptions
): Entry
	if loadState ~= "Loaded" or data == nil then
		return unloadedEntry(userId, username, loadState == "Failed")
	end

	local slots: { DeckSlot } = {}
	local raidDeck = data.RaidDeck or {}
	for index = 1, options.SlotCount do
		local unitId = toCount(raidDeck[`UnitSlot{index}`]) or 0
		local level = 0
		if unitId > 0 then
			local record = data.Units[options.UnitKey(unitId)]
			level = if record ~= nil then toCount(record.Level) or 0 else 0
			local supportId = toCount(data.Account.LevelSupportUnitId) or 0
			if record ~= nil and supportId == unitId then
				level = math.max(level, toCount(towerTier) or 0)
				local maxLevel = if options.MaxLevel ~= nil then options.MaxLevel(unitId) else nil
				if maxLevel ~= nil then
					level = math.min(level, maxLevel)
				end
			end
		end
		slots[index] = {
			SlotIndex = index,
			UnitId = unitId,
			Level = level,
		}
	end

	return {
		UserId = userId,
		Username = username,
		Loaded = true,
		LoadState = "Loaded",
		TowerTier = toCount(towerTier) or 0,
		AuraPower = toCount(data.Account.AuraPower) or 0,
		DeckSlots = slots,
	}
end

function LobbyPlayerDirectory.entriesEqual(a: Entry, b: Entry): boolean
	if a.UserId ~= b.UserId or a.Username ~= b.Username or a.LoadState ~= b.LoadState then
		return false
	end
	if a.TowerTier ~= b.TowerTier or a.AuraPower ~= b.AuraPower or #a.DeckSlots ~= #b.DeckSlots then
		return false
	end
	if (a.LoadTest == true) ~= (b.LoadTest == true) then
		return false
	end
	for index, slot in a.DeckSlots do
		local other = b.DeckSlots[index]
		if slot.SlotIndex ~= other.SlotIndex or slot.UnitId ~= other.UnitId or slot.Level ~= other.Level then
			return false
		end
	end
	return true
end

-- 두 공개 목록이 같은 내용인지 비교합니다. 순서는 UserId 기준으로 맞춘 뒤 봅니다.
function LobbyPlayerDirectory.listsEqual(a: { Entry }, b: { Entry }): boolean
	if #a ~= #b then
		return false
	end
	local byId: { [number]: Entry } = {}
	for _, entry in b do
		byId[entry.UserId] = entry
	end
	for _, entry in a do
		local other = byId[entry.UserId]
		if other == nil or not LobbyPlayerDirectory.entriesEqual(entry, other) then
			return false
		end
	end
	return true
end

--[[
	정렬: 로딩 완료 먼저 → TowerTier 내림차순 → AuraPower 내림차순
	      → 사용자명 소문자 오름차순 → 숫자 UserId 오름차순.
	로딩 중·실패 행은 아래에 사용자명 순으로 둡니다.
]]
function LobbyPlayerDirectory.compare(a: Entry, b: Entry): boolean
	if a.Loaded ~= b.Loaded then
		return a.Loaded
	end
	if a.Loaded then
		local tierA = a.TowerTier or 0
		local tierB = b.TowerTier or 0
		if tierA ~= tierB then
			return tierA > tierB
		end
		local auraA = a.AuraPower or 0
		local auraB = b.AuraPower or 0
		if auraA ~= auraB then
			return auraA > auraB
		end
	end
	local nameA = string.lower(a.Username)
	local nameB = string.lower(b.Username)
	if nameA ~= nameB then
		return nameA < nameB
	end
	return a.UserId < b.UserId
end

function LobbyPlayerDirectory.sorted(entries: { Entry }): { Entry }
	local list = table.clone(entries)
	table.sort(list, LobbyPlayerDirectory.compare)
	return list
end

-- 서버 단조 증가 revision 보다 오래되었거나 같은 응답은 버립니다.
function LobbyPlayerDirectory.shouldAccept(currentRevision: number?, incomingRevision: number): boolean
	if currentRevision == nil then
		return true
	end
	return incomingRevision > currentRevision
end

export type Present = { UserId: number, Username: string }

--[[
	스냅샷을 현재 접속자(Players)와 대조합니다.
	퇴장한 UserId 행은 버리고, 스냅샷에 아직 없는 접속자는 로딩 행으로 채웁니다.
]]
function LobbyPlayerDirectory.reconcile(entries: { Entry }, present: { Present }): { Entry }
	local byId: { [number]: Entry } = {}
	for _, entry in entries do
		byId[entry.UserId] = entry
	end

	local result: { Entry } = {}
	local presentIds: { [number]: boolean } = {}
	for _, person in present do
		presentIds[person.UserId] = true
		table.insert(result, byId[person.UserId] or unloadedEntry(person.UserId, person.Username, false))
	end
	for _, entry in entries do
		if entry.LoadTest == true and presentIds[entry.UserId] ~= true then
			table.insert(result, entry)
		end
	end
	return result
end

local function readSlot(raw: any, index: number): DeckSlot?
	if typeof(raw) ~= "table" then
		return nil
	end
	local unitId = toCount(raw.UnitId)
	local level = toCount(raw.Level)
	if unitId == nil or level == nil then
		return nil
	end
	return { SlotIndex = index, UnitId = unitId, Level = if unitId > 0 then level else 0 }
end

local function readEntry(raw: any, slotCount: number): Entry?
	if typeof(raw) ~= "table" then
		return nil
	end
	if typeof(raw.UserId) ~= "number" or raw.UserId ~= math.floor(raw.UserId) or typeof(raw.Username) ~= "string" then
		return nil
	end
	local userId: number = raw.UserId
	local username: string = raw.Username
	if raw.Loaded ~= true then
		return unloadedEntry(userId, username, raw.LoadState == "Failed")
	end

	local tier = toCount(raw.TowerTier)
	local aura = toCount(raw.AuraPower)
	local rawSlots = raw.DeckSlots
	if tier == nil or aura == nil or typeof(rawSlots) ~= "table" then
		return nil
	end
	local slots: { DeckSlot } = {}
	for index = 1, slotCount do
		slots[index] = readSlot(rawSlots[index], index) or { SlotIndex = index, UnitId = 0, Level = 0 }
	end
	return {
		UserId = userId,
		Username = username,
		Loaded = true,
		LoadState = "Loaded",
		TowerTier = tier,
		AuraPower = aura,
		DeckSlots = slots,
		LoadTest = if raw.LoadTest == true then true else nil,
	}
end

-- 네트워크로 받은 값을 검증해 새 테이블로 옮깁니다. 형식이 틀린 행은 버립니다.
function LobbyPlayerDirectory.readSnapshot(raw: any, slotCount: number): Snapshot?
	if typeof(raw) ~= "table" then
		return nil
	end
	local revision = raw.Revision
	local rawPlayers = raw.Players
	if typeof(revision) ~= "number" or typeof(rawPlayers) ~= "table" then
		return nil
	end

	local players: { Entry } = {}
	local seen: { [number]: boolean } = {}
	for _, rawEntry in rawPlayers do
		local entry = readEntry(rawEntry, slotCount)
		if entry ~= nil and not seen[entry.UserId] then
			seen[entry.UserId] = true
			table.insert(players, entry)
		end
	end
	return {
		Revision = revision,
		Capacity = toCount(raw.Capacity) or LobbyPlayerDirectory.Capacity,
		Players = players,
	}
end

-- Studio 부하 테스트 행입니다. UserId 는 실제 계정과 겹치지 않게 음수입니다.
function LobbyPlayerDirectory.loadTestEntry(
	index: number,
	username: string,
	towerTier: number,
	auraPower: number,
	slotCount: number
): Entry
	local slots: { DeckSlot } = {}
	local count = math.max(0, math.floor(slotCount))
	for slotIndex = 1, count do
		slots[slotIndex] = {
			SlotIndex = slotIndex,
			UnitId = 0,
			Level = 0,
		}
	end
	local safeIndex = math.max(1, math.floor(index))
	return {
		UserId = -safeIndex,
		Username = username,
		Loaded = true,
		LoadState = "Loaded",
		TowerTier = toCount(towerTier) or 0,
		AuraPower = toCount(auraPower) or 0,
		DeckSlots = slots,
		LoadTest = true,
	}
end

function LobbyPlayerDirectory.countEquipped(entry: Entry): number
	local count = 0
	for _, slot in entry.DeckSlots do
		if slot.UnitId > 0 then
			count += 1
		end
	end
	return count
end

function LobbyPlayerDirectory.formatNumber(value: number): string
	local text = string.format("%d", math.floor(value))
	local sign = ""
	if string.sub(text, 1, 1) == "-" then
		sign = "-"
		text = string.sub(text, 2)
	end
	local head = #text % 3
	local parts: { string } = {}
	if head > 0 then
		table.insert(parts, string.sub(text, 1, head))
	end
	for index = head + 1, #text, 3 do
		table.insert(parts, string.sub(text, index, index + 2))
	end
	return sign .. table.concat(parts, ",")
end

return LobbyPlayerDirectory
