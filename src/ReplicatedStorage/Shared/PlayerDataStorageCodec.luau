--!strict
--[[
	PlayerDataStorageCodec
	역할: DataStore에 넣는 PlayerData만 압축하고, 게임 메모리의 PlayerData 구조는 바꾸지 않습니다.

	저장 포맷 1은 Units, Areas, Deck 3종, Pass 수령 비트, 속성 던전 Cleared/Claimed만 줄입니다.
	결제 원장, 소탕 영수증, 레이드 정산, 운영 적용 기록, SeenIds, 업적, 대화는 그대로 둡니다.
	기본값 생략은 하지 않습니다. 음량 0과 기본값 1을 구분해야 하기 때문입니다.

	WRITE_COMPRESSED 의 기본값은 false 입니다. 구버전 서버가 아직 떠 있는 동안 압축 저장을 켜면
	그 서버의 reconcile이 유닛 배열을 레벨 1로 덮어씁니다. DocumentService의 비호환 버전 분기는
	nil을 반환해 키를 지울 수 있으므로 lastCompatibleVersion으로 잠그지 않습니다.
	압축 저장은 모든 서버가 이 모듈을 읽은 뒤에만 Constants.PlayerData.WriteCompressed 를 true로 바꿔 켭니다.
]]

local FORMAT_VERSION = 1
local MAX_BIT_INDEX = 4096
local UNIT_WIDTH = 3
local DECK_FIELDS = {
	"MainTower",
	"SubTower",
	"UnitSlot1",
	"UnitSlot2",
	"UnitSlot3",
	"UnitSlot4",
	"UnitSlot5",
	"UnitSlot6",
	"UnitSlot7",
	"UnitSlot8",
}
local COMPRESSED_ROOT = {
	Units = true,
	Areas = true,
	Deck = true,
	RaidDeck = true,
	ElementDungeonDecks = true,
	Pass = true,
	ElementDungeons = true,
}
local PASS_EXCLUDED_STEP = "999"

local writeCompressed = false

local PlayerDataStorageCodec = {}

PlayerDataStorageCodec.FORMAT_VERSION = FORMAT_VERSION

local function opaque()
	return { kind = "opaque" }
end

local function struct(fields: { [string]: any })
	return { kind = "struct", fields = fields }
end

local function mapOf(value: any)
	return { kind = "map", value = value }
end

local function listOf(value: any)
	return { kind = "list", value = value }
end

local UNIT_SCHEMA = struct({
	Level = opaque(),
	RemainingFragments = opaque(),
	TotalFragments = opaque(),
})

local FLAG_SCHEMA = mapOf(opaque())

local DECK_SCHEMA = struct({
	MainTower = opaque(),
	SubTower = opaque(),
	UnitSlot1 = opaque(),
	UnitSlot2 = opaque(),
	UnitSlot3 = opaque(),
	UnitSlot4 = opaque(),
	UnitSlot5 = opaque(),
	UnitSlot6 = opaque(),
	UnitSlot7 = opaque(),
	UnitSlot8 = opaque(),
})

local AREA_SCHEMA = struct({
	Rewards = FLAG_SCHEMA,
	Stages = mapOf(FLAG_SCHEMA),
})

local PASS_RECORD_SCHEMA = struct({
	XP = opaque(),
	ClaimedFree = FLAG_SCHEMA,
	ClaimedPaid = FLAG_SCHEMA,
	ClaimedRepeat = opaque(),
	ClaimedRepeatPaid = opaque(),
	Premium = opaque(),
	Settled = opaque(),
})

local PASS_ENTRY_SCHEMA = struct({
	Source = opaque(),
	Kind = opaque(),
	Id = opaque(),
	Amount = opaque(),
	IsNew = opaque(),
})

local NOTICE_SCHEMA = struct({
	Id = opaque(),
	PassId = opaque(),
	ShopId = opaque(),
	Reason = opaque(),
	Entries = listOf(PASS_ENTRY_SCHEMA),
})

local GRANT_SCHEMA = struct({
	Kind = opaque(),
	DataId = opaque(),
	EntitlementKey = opaque(),
	PassId = opaque(),
	NameSnapshot = opaque(),
	Amount = opaque(),
	Before = opaque(),
	After = opaque(),
	Conversion = opaque(),
})

local OUTBOX_SCHEMA = struct({
	PurchaseId = opaque(),
	UserId = opaque(),
	ProductId = opaque(),
	ProductKind = opaque(),
	ShopId = opaque(),
	PassId = opaque(),
	ProductNameSnapshot = opaque(),
	MappingVersion = opaque(),
	CurrencySpent = opaque(),
	CurrencyType = opaque(),
	ProductPurchaseChannel = opaque(),
	PlaceIdWherePurchased = opaque(),
	ProcessingPlaceId = opaque(),
	JobId = opaque(),
	FirstReceivedAt = opaque(),
	LastReceivedAt = opaque(),
	AttemptCount = opaque(),
	LastAttemptId = opaque(),
	Grants = listOf(GRANT_SCHEMA),
	Legacy = opaque(),
	SaveState = opaque(),
	SaveConfirmedAt = opaque(),
	RecoveryConfirmedAt = opaque(),
	Evidence = opaque(),
	ProcessingState = opaque(),
	LastErrorCode = opaque(),
	LastErrorMessage = opaque(),
	AuditSyncState = opaque(),
	LastSyncedAt = opaque(),
	LastDecisionPrepared = opaque(),
	DecisionPreparedAt = opaque(),
})

local SWEEP_BONUS_SCHEMA = struct({
	Id = opaque(),
	Kind = opaque(),
})

local SWEEP_SCHEMA = struct({
	RequestId = opaque(),
	AreaId = opaque(),
	Stage = opaque(),
	Count = opaque(),
	Gold = opaque(),
	PassXp = opaque(),
	OrbSpent = opaque(),
	Remaining = opaque(),
	Limit = opaque(),
	DailyRewardIds = listOf(opaque()),
	Bonus = listOf(SWEEP_BONUS_SCHEMA),
})

local FLY_SCHEMA = struct({
	Id = opaque(),
	Gold = opaque(),
	Orb = opaque(),
	PassXp = opaque(),
	GoldBefore = opaque(),
	GoldAfter = opaque(),
	OrbBefore = opaque(),
	OrbAfter = opaque(),
})

local REVEAL_SCHEMA = struct({
	Id = opaque(),
	UnitId = opaque(),
	Kind = opaque(),
	Amount = opaque(),
	IsNew = opaque(),
})

local ELEMENT_AREA_SCHEMA = struct({
	WeekId = opaque(),
	Cleared = FLAG_SCHEMA,
	Claimed = FLAG_SCHEMA,
	Played = opaque(),
})

local SETTLEMENT_SCHEMA = struct({
	MatchId = opaque(),
	WeekId = opaque(),
	RepeatGold = opaque(),
	PassXp = opaque(),
	OrbShortage = opaque(),
	DailyRewardId = opaque(),
	FirstRewardIds = opaque(),
})

local APPLIED_SCHEMA = struct({
	Id = opaque(),
	At = opaque(),
})

local ADMIN_NOTICE_SCHEMA = struct({
	Id = opaque(),
	Kind = opaque(),
	Direction = opaque(),
	SubjectId = opaque(),
	Amount = opaque(),
	PublicCode = opaque(),
	CreatedAt = opaque(),
	Converted = opaque(),
})

local ROOT_SCHEMA = struct({
	Version = opaque(),
	Account = struct({
		EquippedTitle = opaque(),
		AuraPower = opaque(),
		AuraType = opaque(),
		RewardIds = mapOf(opaque()),
		DailyClaimedRewards = mapOf(opaque()),
		LastDailyReset = opaque(),
		LastRaidDailyReset = opaque(),
		RaidDailyClaimedCount = opaque(),
		ProcessedReceipts = mapOf(opaque()),
		FirstJoinDate = opaque(),
		LastLoginDate = opaque(),
		FreeOrb = opaque(),
		FreeOrbChargeStartUnix = opaque(),
		LastStageClearMatchId = opaque(),
		EnteredArea1Stage1 = opaque(),
		FirstUnitSummoned = opaque(),
		FirstGachaSummoned = opaque(),
		AcknowledgedTowerTier = opaque(),
		SeenCardCycleGuide = opaque(),
		SeenKeyboardGuide = opaque(),
		PendingAutoEquipUnitIds = listOf(opaque()),
		SweepCount = opaque(),
		SweepDate = opaque(),
		SweepReceipts = listOf(SWEEP_SCHEMA),
		ReceiptOutbox = listOf(OUTBOX_SCHEMA),
		AnalyticsTotalDate = opaque(),
		AutoShownNotificationIds = mapOf(opaque()),
		LevelSupportUnitId = opaque(),
	}),
	Items = struct({
		Gold = opaque(),
		Ruby = opaque(),
		AuraShard = opaque(),
		CommonShardTicket = opaque(),
		RareShardTicket = opaque(),
		EpicShardTicket = opaque(),
		LegendaryShardTicket = opaque(),
		ChampionShardTicket = opaque(),
		Orb = opaque(),
		NormalSummonTicket = opaque(),
		SpecialSummonTicket = opaque(),
	}),
	Achievements = struct({
		ClearIds = mapOf(opaque()),
		RewardGranted = FLAG_SCHEMA,
		Unseen = FLAG_SCHEMA,
		Pending = FLAG_SCHEMA,
		BadgeGranted = FLAG_SCHEMA,
	}),
	Units = mapOf(UNIT_SCHEMA),
	Areas = mapOf(AREA_SCHEMA),
	Pass = struct({
		Records = mapOf(PASS_RECORD_SCHEMA),
		Notices = listOf(NOTICE_SCHEMA),
	}),
	Shop = struct({
		Notices = listOf(NOTICE_SCHEMA),
	}),
	RewardFly = struct({
		Pending = listOf(FLY_SCHEMA),
		SeenIds = listOf(opaque()),
	}),
	RewardReveal = struct({
		Pending = listOf(REVEAL_SCHEMA),
	}),
	Settings = struct({
		BGMVolume = opaque(),
		SFXVolume = opaque(),
		ShowDamageText = opaque(),
		ShowHealthNumbers = opaque(),
		ReducedVFX = opaque(),
	}),
	Deck = DECK_SCHEMA,
	Dialogue = struct({
		SeenGroupIds = listOf(opaque()),
	}),
	ElementDungeons = struct({
		Areas = mapOf(ELEMENT_AREA_SCHEMA),
		LastSettlement = SETTLEMENT_SCHEMA,
	}),
	ElementDungeonDecks = mapOf(DECK_SCHEMA),
	RaidDeck = DECK_SCHEMA,
	RaidSettled = listOf(struct({
		MatchId = opaque(),
		SettledAt = opaque(),
	})),
	AdminOps = struct({
		Applied = listOf(APPLIED_SCHEMA),
		Notices = listOf(ADMIN_NOTICE_SCHEMA),
	}),
})

local function isInteger(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge and value == math.floor(value)
end

local function isNonNegativeInt(value: any): boolean
	return isInteger(value) and value >= 0
end

local function deepCopy(value: any, seen: { [any]: boolean }?): any
	if typeof(value) ~= "table" then
		return value
	end
	local trail = seen or {}
	if trail[value] then
		error("cycle")
	end
	trail[value] = true
	local out = {}
	for key, child in value do
		out[key] = deepCopy(child, trail)
	end
	trail[value] = nil
	return out
end

local function captureValue(value: any, schema: any): any
	if schema == nil or schema.kind == "opaque" or typeof(value) ~= "table" then
		return nil
	end
	if schema.kind == "struct" then
		local extra = {}
		local found = false
		for key, child in value do
			local field = schema.fields[key]
			if field == nil then
				extra[key] = deepCopy(child)
				found = true
			else
				local nested = captureValue(child, field)
				if nested ~= nil then
					extra[key] = nested
					found = true
				end
			end
		end
		if not found then
			return nil
		end
		return extra
	end
	if schema.kind == "map" then
		local extra = {}
		local found = false
		for key, child in value do
			local nested = captureValue(child, schema.value)
			if nested ~= nil then
				extra[key] = nested
				found = true
			end
		end
		if not found then
			return nil
		end
		return extra
	end
	if schema.kind == "list" then
		local extra = {}
		local found = false
		for index, child in ipairs(value) do
			local nested = captureValue(child, schema.value)
			if nested ~= nil then
				extra[index] = nested
				found = true
			end
		end
		for key, child in value do
			if typeof(key) ~= "number" then
				extra[key] = deepCopy(child)
				found = true
			end
		end
		if not found then
			return nil
		end
		return extra
	end
	return nil
end

local function restoreValue(data: any, shadow: any, schema: any)
	if typeof(data) ~= "table" or typeof(shadow) ~= "table" or schema == nil or schema.kind == "opaque" then
		return
	end
	if schema.kind == "struct" or schema.kind == "map" then
		local childSchema = if schema.kind == "struct" then nil else schema.value
		for key, extra in shadow do
			local field = if schema.kind == "struct" then schema.fields[key] else childSchema
			if data[key] == nil then
				data[key] = deepCopy(extra)
			elseif field ~= nil and field.kind ~= "opaque" and typeof(data[key]) == "table" and typeof(extra) == "table" then
				restoreValue(data[key], extra, field)
			end
		end
		return
	end
	if schema.kind == "list" then
		for key, extra in shadow do
			if data[key] == nil then
				data[key] = deepCopy(extra)
			elseif typeof(key) == "number" and schema.value.kind ~= "opaque" and typeof(data[key]) == "table" and typeof(extra) == "table" then
				restoreValue(data[key], extra, schema.value)
			end
		end
	end
end

function PlayerDataStorageCodec.captureUnknown(data: any): any
	if typeof(data) ~= "table" then
		return {}
	end
	return captureValue(data, ROOT_SCHEMA) or {}
end

function PlayerDataStorageCodec.restoreUnknown(data: any, shadow: any): any
	if typeof(data) ~= "table" or typeof(shadow) ~= "table" then
		return data
	end
	restoreValue(data, shadow, ROOT_SCHEMA)
	return data
end

local function inspectTable(value: any, seen: { [any]: boolean }): (string?, string?)
	if typeof(value) ~= "table" then
		if typeof(value) == "number" then
			if value ~= value or value == math.huge or value == -math.huge then
				return nil, "NonFiniteNumber"
			end
			return "number", nil
		end
		if typeof(value) == "string" or typeof(value) == "boolean" then
			return typeof(value), nil
		end
		return nil, "UnsupportedType"
	end
	if seen[value] then
		return nil, "Cycle"
	end
	seen[value] = true
	local hasString = false
	local hasNumber = false
	local maxIndex = 0
	local count = 0
	for key, child in value do
		count += 1
		if typeof(key) == "string" then
			hasString = true
		elseif isInteger(key) and key >= 1 then
			hasNumber = true
			if key > maxIndex then
				maxIndex = key
			end
		else
			seen[value] = nil
			return nil, "BadKey"
		end
		local _, childErr = inspectTable(child, seen)
		if childErr ~= nil then
			seen[value] = nil
			return nil, childErr
		end
	end
	seen[value] = nil
	if hasString and hasNumber then
		return nil, "MixedKeys"
	end
	if hasNumber and maxIndex ~= count then
		return nil, "SparseArray"
	end
	if hasNumber then
		return "array", nil
	end
	return "dict", nil
end

function PlayerDataStorageCodec.validate(playerData: any): (boolean, string?)
	if typeof(playerData) ~= "table" then
		return false, "PlayerDataNotTable"
	end
	local _, err = inspectTable(playerData, {})
	if err ~= nil then
		return false, err
	end
	return true, nil
end

local function deepEqual(left: any, right: any, seen: { [any]: any }?): boolean
	if typeof(left) ~= typeof(right) then
		if typeof(left) == "number" and typeof(right) == "number" then
			return left == right
		end
		return false
	end
	if typeof(left) ~= "table" then
		return left == right
	end
	local trail = seen or {}
	if trail[left] ~= nil then
		return trail[left] == right
	end
	trail[left] = right
	local leftCount = 0
	for key, value in left do
		leftCount += 1
		if not deepEqual(value, right[key], trail) then
			return false
		end
	end
	local rightCount = 0
	for _ in right do
		rightCount += 1
	end
	return leftCount == rightCount
end

function PlayerDataStorageCodec.deepEqual(left: any, right: any): boolean
	return deepEqual(left, right, nil)
end

local function packFlags(source: any, excluded: { [string]: boolean }?): (any?, any?, string?)
	if source == nil then
		return nil, nil, nil
	end
	if typeof(source) ~= "table" then
		return nil, nil, "FlagMapNotTable"
	end
	local chunks = {}
	local keep = {}
	local highest = 0
	local kept = false
	for key, value in source do
		local index = if typeof(key) == "string" or typeof(key) == "number" then tonumber(key) else nil
		local textKey = tostring(key)
		local excludedKey = excluded ~= nil and excluded[textKey] == true
		local packable = index ~= nil
			and index >= 1
			and index <= MAX_BIT_INDEX
			and index == math.floor(index)
			and value == true
			and not excludedKey
		if packable then
			local zero = index - 1
			local slot = math.floor(zero / 32) + 1
			local bit = zero % 32
			chunks[slot] = bit32.bor(chunks[slot] or 0, bit32.lshift(1, bit))
			if slot > highest then
				highest = slot
			end
		else
			keep[textKey] = deepCopy(value)
			kept = true
		end
	end
	for slot = 1, highest do
		if chunks[slot] == nil then
			chunks[slot] = 0
		end
	end
	while highest > 0 and chunks[highest] == 0 do
		chunks[highest] = nil
		highest -= 1
	end
	return if highest > 0 then chunks else nil, if kept then keep else nil, nil
end

local function whenAbsent(value: any): boolean?
	return if value == nil then true else nil
end

local function whenPresent(value: any): any
	if typeof(value) ~= "table" or next(value) == nil then
		return nil
	end
	return value
end

local function unpackFlags(chunks: any, keep: any): (any?, string?)
	local map = {}
	if chunks ~= nil then
		if typeof(chunks) ~= "table" then
			return nil, "FlagChunksNotTable"
		end
		for slot, word in ipairs(chunks) do
			if not isInteger(word) or word < 0 or word > 4294967295 then
				return nil, "FlagChunkOutOfRange"
			end
			for bit = 0, 31 do
				if bit32.band(word, bit32.lshift(1, bit)) ~= 0 then
					map[tostring((slot - 1) * 32 + bit + 1)] = true
				end
			end
		end
		local count = 0
		local maxIndex = 0
		for key in chunks do
			if typeof(key) ~= "number" then
				return nil, "FlagChunkKey"
			end
			count += 1
			if key > maxIndex then
				maxIndex = key
			end
		end
		if maxIndex ~= count then
			return nil, "FlagChunkSparse"
		end
	end
	if typeof(keep) == "table" then
		for key, value in keep do
			map[tostring(key)] = deepCopy(value)
		end
	end
	return map, nil
end

local function tryPackUnit(record: any): (any?, any?, boolean)
	if typeof(record) ~= "table" then
		return nil, nil, false
	end
	if not isNonNegativeInt(record.Level) or not isNonNegativeInt(record.RemainingFragments) or not isNonNegativeInt(record.TotalFragments) then
		return nil, nil, false
	end
	local extra = {}
	local found = false
	for key, value in record do
		if key ~= "Level" and key ~= "RemainingFragments" and key ~= "TotalFragments" then
			extra[key] = deepCopy(value)
			found = true
		end
	end
	return { record.Level, record.RemainingFragments, record.TotalFragments }, if found then extra else nil, true
end

local function packUnits(units: any): (any?, string?)
	if units == nil then
		return nil, nil
	end
	if typeof(units) ~= "table" then
		return nil, "UnitsNotTable"
	end
	local packed = {}
	local fields = {}
	local whole = {}
	local hasFields = false
	local hasWhole = false
	for key, record in units do
		if typeof(key) ~= "string" then
			return nil, "UnitKey"
		end
		local id = string.match(key, "^Unit_(%d+)$")
		local array, extra, ok = tryPackUnit(record)
		if id ~= nil and ok then
			if packed[id] ~= nil or whole[key] ~= nil then
				return nil, "DuplicateUnit"
			end
			packed[id] = array
			if extra ~= nil then
				fields[id] = extra
				hasFields = true
			end
		else
			if whole[key] ~= nil then
				return nil, "DuplicateUnit"
			end
			whole[key] = deepCopy(record)
			hasWhole = true
		end
	end
	local stored = {
		Packed = whenPresent(packed),
		Fields = if hasFields then fields else nil,
		Whole = if hasWhole then whole else nil,
	}
	if next(stored) == nil then
		return nil, nil
	end
	return stored, nil
end

local function unpackUnits(stored: any): (any?, string?)
	if stored == nil then
		return nil, nil
	end
	if typeof(stored) ~= "table" then
		return nil, "UnitsNotTable"
	end
	local units = {}
	local packed = stored.Packed
	if packed ~= nil then
		if typeof(packed) ~= "table" then
			return nil, "UnitsPacked"
		end
		for id, array in packed do
			if typeof(id) ~= "string" or string.match(id, "^%d+$") == nil then
				return nil, "UnitId"
			end
			if typeof(array) ~= "table" or #array ~= UNIT_WIDTH then
				return nil, "UnitWidth"
			end
			if not isNonNegativeInt(array[1]) or not isNonNegativeInt(array[2]) or not isNonNegativeInt(array[3]) then
				return nil, "UnitValue"
			end
			local key = "Unit_" .. id
			units[key] = {
				Level = array[1],
				RemainingFragments = array[2],
				TotalFragments = array[3],
			}
			local fields = if typeof(stored.Fields) == "table" then stored.Fields[id] else nil
			if typeof(fields) == "table" then
				for field, value in fields do
					units[key][field] = deepCopy(value)
				end
			end
		end
	end
	if typeof(stored.Whole) == "table" then
		for key, record in stored.Whole do
			if units[key] ~= nil then
				return nil, "DuplicateUnit"
			end
			units[key] = deepCopy(record)
		end
	end
	return units, nil
end

local function packDeck(deck: any): (any?, string?)
	if deck == nil then
		return nil, nil
	end
	if typeof(deck) ~= "table" then
		return nil, "DeckNotTable"
	end
	local slots = {}
	local missing = {}
	for index, field in DECK_FIELDS do
		local value = deck[field]
		if value == nil then
			slots[index] = 0
			table.insert(missing, field)
		elseif not isNonNegativeInt(value) then
			return nil, "DeckSlot"
		else
			slots[index] = value
		end
	end
	local extra = {}
	local hasExtra = false
	for key, value in deck do
		local known = false
		for _, field in DECK_FIELDS do
			if key == field then
				known = true
				break
			end
		end
		if not known then
			extra[key] = deepCopy(value)
			hasExtra = true
		end
	end
	return {
		Slots = slots,
		Missing = if #missing > 0 then missing else nil,
		Extra = if hasExtra then extra else nil,
	}, nil
end

local function unpackDeck(stored: any): (any?, string?)
	if stored == nil then
		return nil, nil
	end
	if typeof(stored) ~= "table" or typeof(stored.Slots) ~= "table" or #stored.Slots ~= #DECK_FIELDS then
		return nil, "DeckWidth"
	end
	local deck = {}
	for index, field in DECK_FIELDS do
		local value = stored.Slots[index]
		if not isNonNegativeInt(value) then
			return nil, "DeckSlot"
		end
		deck[field] = value
	end
	if typeof(stored.Missing) == "table" then
		for _, field in stored.Missing do
			deck[field] = nil
		end
	end
	if typeof(stored.Extra) == "table" then
		for key, value in stored.Extra do
			deck[key] = deepCopy(value)
		end
	end
	return deck, nil
end

local function packDecks(decks: any): (any?, string?)
	if decks == nil then
		return nil, nil
	end
	if typeof(decks) ~= "table" then
		return nil, "DecksNotTable"
	end
	local packed = {}
	for key, deck in decks do
		if typeof(key) ~= "string" then
			return nil, "DeckKey"
		end
		local stored, err = packDeck(deck)
		if err ~= nil then
			return nil, err
		end
		packed[key] = stored
	end
	return packed, nil
end

local function unpackDecks(stored: any): (any?, string?)
	if stored == nil then
		return nil, nil
	end
	if typeof(stored) ~= "table" then
		return nil, "DecksNotTable"
	end
	local decks = {}
	for key, deck in stored do
		local unpacked, err = unpackDeck(deck)
		if err ~= nil then
			return nil, err
		end
		decks[key] = unpacked
	end
	return decks, nil
end

local function packArea(area: any): (any?, string?)
	if typeof(area) ~= "table" then
		return nil, "AreaNotTable"
	end
	local rewards, rewardKeep, rewardErr = packFlags(area.Rewards, nil)
	if rewardErr ~= nil then
		return nil, rewardErr
	end
	local stages = {}
	local hasStages = false
	if area.Stages ~= nil then
		if typeof(area.Stages) ~= "table" then
			return nil, "StagesNotTable"
		end
		for stageKey, stars in area.Stages do
			local stageId = tonumber(stageKey)
			local starChunks, starKeep, starErr = packFlags(stars, nil)
			if starErr ~= nil then
				return nil, starErr
			end
			local storageKey = tostring(stageKey)
			local packable = stageId ~= nil and stageId >= 1 and stageId <= MAX_BIT_INDEX and stageId == math.floor(stageId)
			if packable then
				storageKey = tostring(stageId)
			end
			if stages[storageKey] ~= nil then
				return nil, "DuplicateStage"
			end
			if packable then
				stages[storageKey] = { Stars = starChunks, Keep = starKeep }
			else
				stages[storageKey] = { Whole = deepCopy(stars) }
			end
			hasStages = true
		end
	end
	local extra = {}
	local hasExtra = false
	for key, value in area do
		if key ~= "Rewards" and key ~= "Stages" then
			extra[key] = deepCopy(value)
			hasExtra = true
		end
	end
	return {
		Rewards = whenPresent(rewards),
		RewardKeep = rewardKeep,
		RewardsAbsent = whenAbsent(area.Rewards),
		Stages = if hasStages then stages else nil,
		StagesAbsent = whenAbsent(area.Stages),
		Extra = if hasExtra then extra else nil,
	}, nil
end

local function unpackArea(stored: any): (any?, string?)
	if typeof(stored) ~= "table" then
		return nil, "AreaNotTable"
	end
	local area = {}
	if stored.RewardsAbsent ~= true then
		local rewards, err = unpackFlags(stored.Rewards, stored.RewardKeep)
		if err ~= nil then
			return nil, err
		end
		area.Rewards = rewards or {}
	end
	if stored.StagesAbsent ~= true then
		local stages = {}
		if typeof(stored.Stages) == "table" then
			for stageKey, record in stored.Stages do
				if typeof(record) ~= "table" then
					return nil, "StageRecord"
				end
				if record.Whole ~= nil then
					stages[tostring(stageKey)] = deepCopy(record.Whole)
				else
					local stars, err = unpackFlags(record.Stars, record.Keep)
					if err ~= nil then
						return nil, err
					end
					stages[tostring(stageKey)] = stars or {}
				end
			end
		end
		area.Stages = stages
	end
	if typeof(stored.Extra) == "table" then
		for key, value in stored.Extra do
			area[key] = deepCopy(value)
		end
	end
	return area, nil
end

local function packAreas(areas: any): (any?, string?)
	if areas == nil then
		return nil, nil
	end
	if typeof(areas) ~= "table" then
		return nil, "AreasNotTable"
	end
	local packed = {}
	for key, area in areas do
		if typeof(key) ~= "string" then
			return nil, "AreaKey"
		end
		local stored, err = packArea(area)
		if err ~= nil then
			return nil, err
		end
		packed[key] = stored
	end
	return packed, nil
end

local function unpackAreas(stored: any): (any?, string?)
	if stored == nil then
		return nil, nil
	end
	if typeof(stored) ~= "table" then
		return nil, "AreasNotTable"
	end
	local areas = {}
	for key, area in stored do
		local unpacked, err = unpackArea(area)
		if err ~= nil then
			return nil, err
		end
		areas[key] = unpacked
	end
	return areas, nil
end

local function packPassRecord(record: any): (any?, string?)
	if typeof(record) ~= "table" then
		return nil, "PassRecord"
	end
	if not isNonNegativeInt(record.XP) or not isNonNegativeInt(record.ClaimedRepeat) or not isNonNegativeInt(record.ClaimedRepeatPaid) then
		return { Whole = deepCopy(record) }, nil
	end
	if typeof(record.Premium) ~= "boolean" or typeof(record.Settled) ~= "boolean" then
		return { Whole = deepCopy(record) }, nil
	end
	local free, freeKeep, freeErr = packFlags(record.ClaimedFree, { [PASS_EXCLUDED_STEP] = true })
	if freeErr ~= nil then
		return nil, freeErr
	end
	local paid, paidKeep, paidErr = packFlags(record.ClaimedPaid, { [PASS_EXCLUDED_STEP] = true })
	if paidErr ~= nil then
		return nil, paidErr
	end
	local extra = {}
	local hasExtra = false
	for key, value in record do
		if key ~= "XP"
			and key ~= "ClaimedFree"
			and key ~= "ClaimedPaid"
			and key ~= "ClaimedRepeat"
			and key ~= "ClaimedRepeatPaid"
			and key ~= "Premium"
			and key ~= "Settled"
		then
			extra[key] = deepCopy(value)
			hasExtra = true
		end
	end
	return {
		XP = record.XP,
		Premium = record.Premium,
		Settled = record.Settled,
		ClaimedRepeat = record.ClaimedRepeat,
		ClaimedRepeatPaid = record.ClaimedRepeatPaid,
		ClaimedFree = free,
		ClaimedPaid = paid,
		FreeKeep = freeKeep,
		PaidKeep = paidKeep,
		FreeAbsent = whenAbsent(record.ClaimedFree),
		PaidAbsent = whenAbsent(record.ClaimedPaid),
		Extra = if hasExtra then extra else nil,
	}, nil
end

local function unpackPassRecord(stored: any): (any?, string?)
	if typeof(stored) ~= "table" then
		return nil, "PassRecord"
	end
	if stored.Whole ~= nil then
		return deepCopy(stored.Whole), nil
	end
	local record = {
		XP = stored.XP,
		Premium = stored.Premium,
		Settled = stored.Settled,
		ClaimedRepeat = stored.ClaimedRepeat,
		ClaimedRepeatPaid = stored.ClaimedRepeatPaid,
	}
	if stored.FreeAbsent ~= true then
		local free, err = unpackFlags(stored.ClaimedFree, stored.FreeKeep)
		if err ~= nil then
			return nil, err
		end
		record.ClaimedFree = free or {}
	end
	if stored.PaidAbsent ~= true then
		local paid, err = unpackFlags(stored.ClaimedPaid, stored.PaidKeep)
		if err ~= nil then
			return nil, err
		end
		record.ClaimedPaid = paid or {}
	end
	if typeof(stored.Extra) == "table" then
		for key, value in stored.Extra do
			record[key] = deepCopy(value)
		end
	end
	return record, nil
end

local function packPass(pass: any): (any?, string?)
	if pass == nil then
		return nil, nil
	end
	if typeof(pass) ~= "table" then
		return nil, "PassNotTable"
	end
	local records = {}
	local hasRecords = false
	if pass.Records ~= nil then
		if typeof(pass.Records) ~= "table" then
			return nil, "PassRecords"
		end
		for key, record in pass.Records do
			local packed, err = packPassRecord(record)
			if err ~= nil then
				return nil, err
			end
			local storageKey = tostring(key)
			if records[storageKey] ~= nil then
				return nil, "DuplicatePass"
			end
			records[storageKey] = packed
			hasRecords = true
		end
	end
	local extra = {}
	local hasExtra = false
	for key, value in pass do
		if key ~= "Records" and key ~= "Notices" then
			extra[key] = deepCopy(value)
			hasExtra = true
		end
	end
	return {
		Records = if hasRecords then records else nil,
		RecordsAbsent = whenAbsent(pass.Records),
		Notices = if typeof(pass.Notices) == "table" then whenPresent(deepCopy(pass.Notices)) else pass.Notices,
		NoticesAbsent = whenAbsent(pass.Notices),
		Extra = if hasExtra then extra else nil,
	}, nil
end

local function unpackPass(stored: any): (any?, string?)
	if stored == nil then
		return nil, nil
	end
	if typeof(stored) ~= "table" then
		return nil, "PassNotTable"
	end
	local pass = {}
	if stored.RecordsAbsent ~= true then
		local records = {}
		if typeof(stored.Records) == "table" then
			for key, record in stored.Records do
				local unpacked, err = unpackPassRecord(record)
				if err ~= nil then
					return nil, err
				end
				records[tostring(key)] = unpacked
			end
		end
		pass.Records = records
	end
	if stored.NoticesAbsent ~= true then
		pass.Notices = if stored.Notices == nil then {} else deepCopy(stored.Notices)
	end
	if typeof(stored.Extra) == "table" then
		for key, value in stored.Extra do
			pass[key] = deepCopy(value)
		end
	end
	return pass, nil
end

local function packElementArea(area: any): (any?, string?)
	if typeof(area) ~= "table" then
		return nil, "ElementArea"
	end
	if not isNonNegativeInt(area.WeekId) or typeof(area.Played) ~= "boolean" then
		return { Whole = deepCopy(area) }, nil
	end
	local cleared, clearedKeep, clearedErr = packFlags(area.Cleared, nil)
	if clearedErr ~= nil then
		return nil, clearedErr
	end
	local claimed, claimedKeep, claimedErr = packFlags(area.Claimed, nil)
	if claimedErr ~= nil then
		return nil, claimedErr
	end
	local extra = {}
	local hasExtra = false
	for key, value in area do
		if key ~= "WeekId" and key ~= "Played" and key ~= "Cleared" and key ~= "Claimed" then
			extra[key] = deepCopy(value)
			hasExtra = true
		end
	end
	return {
		WeekId = area.WeekId,
		Played = area.Played,
		Cleared = whenPresent(cleared),
		Claimed = whenPresent(claimed),
		ClearedKeep = clearedKeep,
		ClaimedKeep = claimedKeep,
		ClearedAbsent = whenAbsent(area.Cleared),
		ClaimedAbsent = whenAbsent(area.Claimed),
		Extra = if hasExtra then extra else nil,
	}, nil
end

local function unpackElementArea(stored: any): (any?, string?)
	if typeof(stored) ~= "table" then
		return nil, "ElementArea"
	end
	if stored.Whole ~= nil then
		return deepCopy(stored.Whole), nil
	end
	local area = {
		WeekId = stored.WeekId,
		Played = stored.Played,
	}
	if stored.ClearedAbsent ~= true then
		local cleared, err = unpackFlags(stored.Cleared, stored.ClearedKeep)
		if err ~= nil then
			return nil, err
		end
		area.Cleared = cleared or {}
	end
	if stored.ClaimedAbsent ~= true then
		local claimed, err = unpackFlags(stored.Claimed, stored.ClaimedKeep)
		if err ~= nil then
			return nil, err
		end
		area.Claimed = claimed or {}
	end
	if typeof(stored.Extra) == "table" then
		for key, value in stored.Extra do
			area[key] = deepCopy(value)
		end
	end
	return area, nil
end

local function packElement(data: any): (any?, string?)
	if data == nil then
		return nil, nil
	end
	if typeof(data) ~= "table" then
		return nil, "ElementNotTable"
	end
	local areas = {}
	local hasAreas = false
	if data.Areas ~= nil then
		if typeof(data.Areas) ~= "table" then
			return nil, "ElementAreas"
		end
		for key, area in data.Areas do
			local packed, err = packElementArea(area)
			if err ~= nil then
				return nil, err
			end
			local storageKey = tostring(key)
			if areas[storageKey] ~= nil then
				return nil, "DuplicateElementArea"
			end
			areas[storageKey] = packed
			hasAreas = true
		end
	end
	local extra = {}
	local hasExtra = false
	for key, value in data do
		if key ~= "Areas" and key ~= "LastSettlement" then
			extra[key] = deepCopy(value)
			hasExtra = true
		end
	end
	return {
		Areas = if hasAreas then areas else nil,
		AreasAbsent = whenAbsent(data.Areas),
		LastSettlement = if typeof(data.LastSettlement) == "table"
			then whenPresent(deepCopy(data.LastSettlement))
			else data.LastSettlement,
		LastSettlementAbsent = whenAbsent(data.LastSettlement),
		Extra = if hasExtra then extra else nil,
	}, nil
end

local function unpackElement(stored: any): (any?, string?)
	if stored == nil then
		return nil, nil
	end
	if typeof(stored) ~= "table" then
		return nil, "ElementNotTable"
	end
	local data = {}
	if stored.AreasAbsent ~= true then
		local areas = {}
		if typeof(stored.Areas) == "table" then
			for key, area in stored.Areas do
				local unpacked, err = unpackElementArea(area)
				if err ~= nil then
					return nil, err
				end
				areas[tostring(key)] = unpacked
			end
		end
		data.Areas = areas
	end
	if stored.LastSettlementAbsent ~= true then
		data.LastSettlement = if stored.LastSettlement == nil then {} else deepCopy(stored.LastSettlement)
	end
	if typeof(stored.Extra) == "table" then
		for key, value in stored.Extra do
			data[key] = deepCopy(value)
		end
	end
	return data, nil
end

local function copyRest(data: any): any
	local rest = {}
	for key, value in data do
		if COMPRESSED_ROOT[key] ~= true then
			rest[key] = deepCopy(value)
		end
	end
	return rest
end

function PlayerDataStorageCodec.getStorageFormatVersion(): number
	return FORMAT_VERSION
end

function PlayerDataStorageCodec.setWriteCompressed(enabled: boolean)
	writeCompressed = enabled == true
end

function PlayerDataStorageCodec.isWriteCompressed(): boolean
	return writeCompressed
end

function PlayerDataStorageCodec.detectFormat(storedData: any): string
	if storedData == nil then
		return "empty"
	end
	if typeof(storedData) ~= "table" then
		return "unknown"
	end
	if storedData.StorageFormat == FORMAT_VERSION and typeof(storedData.Rest) == "table" then
		return "compressed"
	end
	if typeof(storedData.StorageFormat) == "number" then
		return "unknown"
	end
	if typeof(storedData.Version) == "number" or typeof(storedData.Account) == "table" or typeof(storedData.Items) == "table" then
		return "legacy"
	end
	return "unknown"
end

function PlayerDataStorageCodec.encode(playerData: any): (any?, string?)
	local ok, reason = PlayerDataStorageCodec.validate(playerData)
	if not ok then
		return nil, reason
	end
	local units, unitErr = packUnits(playerData.Units)
	if unitErr ~= nil then
		return nil, unitErr
	end
	local areas, areaErr = packAreas(playerData.Areas)
	if areaErr ~= nil then
		return nil, areaErr
	end
	local deck, deckErr = packDeck(playerData.Deck)
	if deckErr ~= nil then
		return nil, deckErr
	end
	local raidDeck, raidErr = packDeck(playerData.RaidDeck)
	if raidErr ~= nil then
		return nil, raidErr
	end
	local elementDecks, elementDeckErr = packDecks(playerData.ElementDungeonDecks)
	if elementDeckErr ~= nil then
		return nil, elementDeckErr
	end
	local pass, passErr = packPass(playerData.Pass)
	if passErr ~= nil then
		return nil, passErr
	end
	local element, elementErr = packElement(playerData.ElementDungeons)
	if elementErr ~= nil then
		return nil, elementErr
	end
	return {
		StorageFormat = FORMAT_VERSION,
		Units = units,
		UnitsAbsent = whenAbsent(playerData.Units),
		Areas = whenPresent(areas),
		AreasAbsent = whenAbsent(playerData.Areas),
		Deck = deck,
		DeckAbsent = whenAbsent(playerData.Deck),
		RaidDeck = raidDeck,
		RaidDeckAbsent = whenAbsent(playerData.RaidDeck),
		ElementDungeonDecks = whenPresent(elementDecks),
		ElementDungeonDecksAbsent = whenAbsent(playerData.ElementDungeonDecks),
		Pass = pass,
		PassAbsent = whenAbsent(playerData.Pass),
		ElementDungeons = element,
		ElementDungeonsAbsent = whenAbsent(playerData.ElementDungeons),
		Rest = copyRest(playerData),
	}, nil
end

function PlayerDataStorageCodec.decode(storedData: any): (any?, string?)
	local format = PlayerDataStorageCodec.detectFormat(storedData)
	if format == "empty" then
		return nil, nil
	end
	if format == "legacy" then
		local ok, reason = PlayerDataStorageCodec.validate(storedData)
		if not ok then
			return nil, reason
		end
		return deepCopy(storedData), nil
	end
	if format ~= "compressed" then
		return nil, "UnsupportedStorageFormat"
	end
	local units, unitErr = unpackUnits(if storedData.UnitsAbsent == true then nil else storedData.Units)
	if unitErr ~= nil then
		return nil, unitErr
	end
	local areas, areaErr = unpackAreas(if storedData.AreasAbsent == true then nil else storedData.Areas)
	if areaErr ~= nil then
		return nil, areaErr
	end
	local deck, deckErr = unpackDeck(if storedData.DeckAbsent == true then nil else storedData.Deck)
	if deckErr ~= nil then
		return nil, deckErr
	end
	local raidDeck, raidErr = unpackDeck(if storedData.RaidDeckAbsent == true then nil else storedData.RaidDeck)
	if raidErr ~= nil then
		return nil, raidErr
	end
	local elementDecks, elementDeckErr = unpackDecks(if storedData.ElementDungeonDecksAbsent == true then nil else storedData.ElementDungeonDecks)
	if elementDeckErr ~= nil then
		return nil, elementDeckErr
	end
	local pass, passErr = unpackPass(if storedData.PassAbsent == true then nil else storedData.Pass)
	if passErr ~= nil then
		return nil, passErr
	end
	local element, elementErr = unpackElement(if storedData.ElementDungeonsAbsent == true then nil else storedData.ElementDungeons)
	if elementErr ~= nil then
		return nil, elementErr
	end
	local data = deepCopy(storedData.Rest)
	if storedData.UnitsAbsent ~= true then
		data.Units = units or {}
	end
	if storedData.AreasAbsent ~= true then
		data.Areas = areas or {}
	end
	if storedData.DeckAbsent ~= true then
		data.Deck = deck or {}
	end
	if storedData.RaidDeckAbsent ~= true then
		data.RaidDeck = raidDeck or {}
	end
	if storedData.ElementDungeonDecksAbsent ~= true then
		data.ElementDungeonDecks = elementDecks or {}
	end
	if storedData.PassAbsent ~= true then
		data.Pass = pass or {}
	end
	if storedData.ElementDungeonsAbsent ~= true then
		data.ElementDungeons = element or {}
	end
	local ok, reason = PlayerDataStorageCodec.validate(data)
	if not ok then
		return nil, reason
	end
	return data, nil
end

local function isEnvelope(value: any): boolean
	return typeof(value) == "table"
		and typeof(value.documentServiceSchemaVersion) == "number"
		and typeof(value.data) == "table"
end

local function copyEnvelope(source: any, data: any): any
	local out = {}
	for key, value in source do
		if key ~= "data" then
			out[key] = value
		end
	end
	out.data = data
	return out
end

function PlayerDataStorageCodec.viewStored(stored: any): (any?, string?)
	if stored == nil then
		return { envelope = nil, shadow = {}, format = "empty" }, nil
	end
	if typeof(stored) ~= "table" then
		return nil, "StoredValueNotTable"
	end
	if isEnvelope(stored) then
		local decoded, err = PlayerDataStorageCodec.decode(stored.data)
		if err ~= nil then
			return nil, err
		end
		return {
			envelope = copyEnvelope(stored, decoded),
			shadow = PlayerDataStorageCodec.captureUnknown(decoded),
			format = PlayerDataStorageCodec.detectFormat(stored.data),
		}, nil
	end
	local format = PlayerDataStorageCodec.detectFormat(stored)
	if format == "unknown" then
		return nil, "UnknownStoredFormat"
	end
	local decoded, err = PlayerDataStorageCodec.decode(stored)
	if err ~= nil then
		return nil, err
	end
	return {
		envelope = decoded,
		shadow = PlayerDataStorageCodec.captureUnknown(decoded),
		format = format,
		bare = true,
	}, nil
end

function PlayerDataStorageCodec.commitStored(returned: any, view: any): (any?, string?)
	if view == nil then
		return nil, "MissingView"
	end
	if returned == view.envelope then
		return { unchanged = true, read = view.format }, nil
	end
	if returned == nil then
		return { delete = true, read = view.format }, nil
	end
	if typeof(returned) ~= "table" or typeof(returned.data) ~= "table" then
		return nil, "MissingData"
	end
	local full = deepCopy(returned.data)
	PlayerDataStorageCodec.restoreUnknown(full, view.shadow)
	local valid, reason = PlayerDataStorageCodec.validate(full)
	if not valid then
		return nil, reason
	end
	local storedData = nil
	local wrote = "legacy"
	local err = nil
	if writeCompressed then
		storedData, err = PlayerDataStorageCodec.encode(full)
		wrote = "compressed"
	else
		storedData = full
	end
	if err ~= nil then
		return nil, err
	end
	local decoded, decErr = PlayerDataStorageCodec.decode(storedData)
	if decErr ~= nil then
		return nil, decErr
	end
	if not deepEqual(decoded, full, nil) then
		return nil, "RoundTripMismatch"
	end
	return {
		envelope = copyEnvelope(returned, storedData),
		wrote = wrote,
		read = view.format,
		migrated = view.format ~= "compressed" and wrote == "compressed",
	}, nil
end

local function jsonString(value: string): string
	local parts = { '"' }
	for index = 1, #value do
		local byte = string.byte(value, index)
		local char = string.sub(value, index, index)
		if char == '"' or char == "\\" then
			table.insert(parts, "\\")
			table.insert(parts, char)
		elseif byte < 32 then
			table.insert(parts, string.format("\\u%04x", byte))
		else
			table.insert(parts, char)
		end
	end
	table.insert(parts, '"')
	return table.concat(parts)
end

local function jsonNumber(value: number): string
	if value == math.floor(value) and math.abs(value) < 9007199254740992 then
		return string.format("%.0f", value)
	end
	return string.format("%.17g", value)
end

local function jsonValue(value: any, seen: { [any]: boolean }): string
	local kind = typeof(value)
	if kind == "string" then
		return jsonString(value)
	end
	if kind == "number" then
		return jsonNumber(value)
	end
	if kind == "boolean" then
		return if value then "true" else "false"
	end
	if kind ~= "table" then
		error("UnsupportedType")
	end
	if seen[value] then
		error("Cycle")
	end
	seen[value] = true
	local shape = inspectTable(value, {})
	local text
	if shape == "array" then
		local parts = {}
		for _, child in ipairs(value) do
			table.insert(parts, jsonValue(child, seen))
		end
		text = "[" .. table.concat(parts, ",") .. "]"
	else
		local keys = {}
		for key in value do
			table.insert(keys, key)
		end
		table.sort(keys, function(left, right)
			return tostring(left) < tostring(right)
		end)
		local parts = {}
		for _, key in keys do
			table.insert(parts, jsonString(tostring(key)) .. ":" .. jsonValue(value[key], seen))
		end
		text = "{" .. table.concat(parts, ",") .. "}"
	end
	seen[value] = nil
	return text
end

function PlayerDataStorageCodec.jsonSize(value: any): (number?, string?)
	local ok, encoded = pcall(jsonValue, value, {})
	if not ok then
		return nil, tostring(encoded)
	end
	return #encoded, nil
end

function PlayerDataStorageCodec.integrity(value: any): (string?, string?)
	local ok, encoded = pcall(jsonValue, value, {})
	if not ok then
		return nil, tostring(encoded)
	end
	local hash = 2166136261
	for index = 1, #encoded do
		hash = bit32.bxor(hash, string.byte(encoded, index))
		hash = bit32.band(hash * 16777619, 0xFFFFFFFF)
	end
	return string.format("%08x", hash), nil
end

-- 압축본과 원본의 공백 없는 JSON 바이트입니다. 키 순서는 정렬해 재현됩니다.
function PlayerDataStorageCodec.estimateSize(playerData: any): (number?, number?, string?)
	local encoded, err = PlayerDataStorageCodec.encode(playerData)
	if err ~= nil then
		return nil, nil, err
	end
	local compressed, compressedErr = PlayerDataStorageCodec.jsonSize(encoded)
	if compressedErr ~= nil then
		return nil, nil, compressedErr
	end
	local raw, rawErr = PlayerDataStorageCodec.jsonSize(playerData)
	if rawErr ~= nil then
		return nil, nil, rawErr
	end
	return compressed, raw, nil
end

function PlayerDataStorageCodec.roundTrip(playerData: any): (boolean, string?, number, number)
	local encodeStarted = os.clock()
	local encoded, err = PlayerDataStorageCodec.encode(playerData)
	local encodeMs = (os.clock() - encodeStarted) * 1000
	if err ~= nil then
		return false, err, encodeMs, 0
	end
	local decodeStarted = os.clock()
	local decoded, decErr = PlayerDataStorageCodec.decode(encoded)
	local decodeMs = (os.clock() - decodeStarted) * 1000
	if decErr ~= nil then
		return false, decErr, encodeMs, decodeMs
	end
	if not deepEqual(decoded, playerData, nil) then
		return false, "RoundTripMismatch", encodeMs, decodeMs
	end
	return true, nil, encodeMs, decodeMs
end

return PlayerDataStorageCodec
