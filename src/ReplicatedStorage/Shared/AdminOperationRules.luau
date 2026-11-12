--!strict
--[[
	AdminOperationRules
	역할: 운영툴의 조회 판정, 지급/회수, 작업 상태 전이, 테스트 프로필 복제, 차단 옵션을
	      Roblox API 없이 결정합니다. 저장소와 세션 잠금은 서버 어댑터가 담당합니다.

	보관:
	  대상당 작업 색인 80건, 페이지 8건. 종료된 작업은 30일이 지나면 색인에서 빠집니다.
	  대기, 처리 중, 저장 결과 확인 중은 기간이 지나도 지우지 않습니다.
	  요청 ID 는 그 작업이 색인에 있는 동안 같은 작업으로 되돌아갑니다.
	  프로필 적용 ID 는 최근 64개입니다. 색인에 남아 있는 작업은 적용 ID 로 다시 지급하지 않습니다.
	  30일이 지나 색인과 적용 ID 가 모두 사라진 요청 ID 는 새 작업이 됩니다.

	유닛 회수:
	  조각과 레벨은 유닛 기록 안에 있습니다. 소유권 회수는 그 유닛 기록과
	  일반/레이드/속성 덱의 해당 칸만 지웁니다. 다른 유닛의 조각과 아이템은 그대로입니다.
	  최소 편성 수는 기존 입장 검사가 유지합니다. 칸이 비면 필요 수에 못 미쳐 입장할 수 없습니다.

	조각 회수는 RemainingFragments 만 줄입니다. TotalFragments 는 누적 획득량이라 줄이지 않습니다.
	아이템 회수는 PlayerData.Items 만 봅니다. 무료 구슬은 건드리지 않습니다.
	상한 초과와 보유 부족은 일부만 적용하지 않고 작업 전체를 거절합니다.
	이미 가진 유닛 지급은 유닛을 하나 더 만들지 않고 조각 1로 바꿉니다.

	테스트 복제본에는 영수증, 운영 적용 ID, 운영 알림, 세션 잠금을 넣지 않습니다.
	본계정 DataStore 키와 테스트 프로필 키는 다릅니다.

	조회:
	  기록이 없는 스테이지는 별 0입니다. 저장된 값이 별 맵이 아닐 때만 오류입니다.
	  유닛 참조는 UnitSlot1~8 입니다. MainTower, SubTower 는 유닛 Id 가 아닙니다.
]]

export type AppliedEntry = {
	Id: string,
	At: number,
}

export type Notice = {
	Id: string,
	Kind: string,
	Direction: string,
	SubjectId: number,
	Amount: number,
	PublicCode: string,
	CreatedAt: number,
	Converted: boolean,
}

export type AdminOps = {
	Applied: { AppliedEntry },
	Notices: { Notice },
}

export type ItemCatalogEntry = {
	Id: number,
	Name: string,
	Field: string,
	Min: number,
	Max: number,
}

export type UnitCatalogEntry = {
	Id: number,
	Name: string,
	StartLevel: number,
	Equippable: boolean,
}

export type StageCatalogEntry = {
	AreaId: number,
	AreaName: string,
	StageId: number,
	MaxStars: number,
}

export type Catalogs = {
	Items: { [number]: ItemCatalogEntry },
	Units: { [number]: UnitCatalogEntry },
	Stages: { StageCatalogEntry },
}

export type Profile = {
	Version: number?,
	Items: { [string]: number },
	Units: { [string]: { Level: number, TotalFragments: number, RemainingFragments: number } },
	Deck: { [string]: number },
	RaidDeck: { [string]: number }?,
	ElementDungeonDecks: { [string]: { [string]: number } }?,
	Areas: { [string]: any }?,
	Account: { [string]: any }?,
	AdminOps: AdminOps?,
	[string]: any,
}

export type Operation = {
	Id: string,
	RequestId: string,
	ActorUserId: number,
	TargetUserId: number,
	Kind: string,
	Direction: string,
	SubjectId: number,
	Amount: number,
	PublicCode: string,
	PrivateReason: string,
	CreatedAt: number,
	Status: string,
	LeaseServerId: string?,
	LeaseToken: string?,
	LeaseExpiresAt: number?,
	Days: number?,
	Before: number?,
	After: number?,
	Converted: boolean?,
	FailureCode: string?,
	ProcessedAt: number?,
	SavedAt: number?,
	NoticeState: string?,
	NoticeAck: boolean?,
}

export type RegisterInput = {
	ActorUserId: number,
	TargetUserId: number,
	RequestId: string,
	Kind: string,
	Direction: string,
	SubjectId: number,
	Amount: number,
	PublicCode: string,
	PrivateReason: string,
	Days: number?,
}

export type BanPlan = {
	UserId: number,
	Duration: number,
	DisplayReason: string,
	PrivateReason: string,
	ApplyToUniverse: boolean,
	ExcludeAltAccounts: boolean,
	ApplyDeviceBlock: boolean,
}

local AdminOperationRules = {}

AdminOperationRules.PAGE_SIZE = 8
AdminOperationRules.INDEX_LIMIT = 80
AdminOperationRules.APPLIED_LIMIT = 64
AdminOperationRules.NOTICE_LIMIT = 8
AdminOperationRules.RETENTION_SECONDS = 30 * 86400
AdminOperationRules.LEASE_SECONDS = 90
-- MessagingService 가 빠졌을 때 로비에서 다시 확인하는 간격입니다.
AdminOperationRules.RECONCILE_SECONDS = 300
-- 같은 유저의 Wake 가 이 간격 안에 겹치면 바로 처리하지 않고, 간격이 끝난 뒤 한 번만 다시 확인합니다.
AdminOperationRules.WAKE_DEBOUNCE_SECONDS = 2
AdminOperationRules.MAX_REASON = 200
AdminOperationRules.MAX_DISPLAY_REASON = 400
AdminOperationRules.MAX_PRIVATE_API = 1000
AdminOperationRules.FRAGMENT_CAP = 1000000
AdminOperationRules.FONT_BODY = 18
AdminOperationRules.FONT_HEADER = 20
AdminOperationRules.FONT_TAB = 22
AdminOperationRules.WINDOW_MAX_X = 1800
AdminOperationRules.WINDOW_MAX_Y = 960
AdminOperationRules.DUPLICATE_FRAGMENTS = 1
AdminOperationRules.MAX_EQUIPPED = 8

local SAFE_INT = 9007199254740991
local SLOT_NAMES = {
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
local PUBLIC_CODES = {
	AdminGrant = true,
	AdminRevoke = true,
	EventRestore = true,
	Correction = true,
}
local DATA_KINDS = { Item = true, Unit = true, Fragment = true }
local TERMINAL = { Complete = true, Failed = true, Cancelled = true }
local BAN_DAYS = { [1] = true, [7] = true, [30] = true, [-1] = true }

local function isSafeInt(value: any): boolean
	return typeof(value) == "number" and value == value and value > 0 and value <= SAFE_INT and value % 1 == 0
end

function AdminOperationRules.parseUserId(value: any): number?
	if typeof(value) == "number" then
		if not isSafeInt(value) then
			return nil
		end
		return value
	end
	if typeof(value) ~= "string" or string.match(value, "^[1-9]%d*$") == nil or #value > 16 then
		return nil
	end
	local numberValue = tonumber(value)
	if typeof(numberValue) ~= "number" or not isSafeInt(numberValue) or string.format("%d", numberValue) ~= value then
		return nil
	end
	return numberValue
end

function AdminOperationRules.unitKey(unitId: number): string
	return "Unit_" .. tostring(unitId)
end

function AdminOperationRules.realProfileKey(userId: number): string
	return tostring(userId)
end

function AdminOperationRules.testProfileKey(userId: number): string
	return "test:" .. tostring(userId)
end

function AdminOperationRules.windowSize(viewportX: number, viewportY: number, insetX: number, insetY: number): (number, number)
	local width = math.clamp(math.floor(viewportX - insetX - 80), 1280, AdminOperationRules.WINDOW_MAX_X)
	local height = math.clamp(math.floor(viewportY - insetY - 80), 720, AdminOperationRules.WINDOW_MAX_Y)
	return width, height
end

function AdminOperationRules.formatKst(unixTime: number): string?
	if typeof(unixTime) ~= "number" or unixTime ~= unixTime or unixTime < 0 then
		return nil
	end
	local parts = os.date("!*t", math.floor(unixTime) + 9 * 3600)
	if typeof(parts) ~= "table" then
		return nil
	end
	local stamp = parts :: { year: number, month: number, day: number, hour: number, min: number, sec: number }
	return string.format("%04d-%02d-%02d %02d:%02d:%02d KST", stamp.year, stamp.month, stamp.day, stamp.hour, stamp.min, stamp.sec)
end

function AdminOperationRules.emptyOps(): AdminOps
	return { Applied = {}, Notices = {} }
end

function AdminOperationRules.reconcileOps(value: any): AdminOps
	local ops = AdminOperationRules.emptyOps()
	if typeof(value) ~= "table" then
		return ops
	end
	local seen: { [string]: boolean } = {}
	local source = value :: any
	if typeof(source.Applied) == "table" then
		for _, entry in ipairs(source.Applied) do
			if #ops.Applied >= AdminOperationRules.APPLIED_LIMIT then
				break
			end
			if typeof(entry) == "table" and typeof(entry.Id) == "string" and entry.Id ~= "" and seen[entry.Id] ~= true then
				seen[entry.Id] = true
				table.insert(ops.Applied, {
					Id = string.sub(entry.Id, 1, 64),
					At = if typeof(entry.At) == "number" and entry.At == entry.At then math.max(0, math.floor(entry.At)) else 0,
				})
			end
		end
	end
	if typeof(source.Notices) == "table" then
		for _, entry in ipairs(source.Notices) do
			if #ops.Notices >= AdminOperationRules.NOTICE_LIMIT then
				break
			end
			if typeof(entry) == "table" and typeof(entry.Id) == "string" and entry.Id ~= "" and PUBLIC_CODES[entry.PublicCode] == true then
				table.insert(ops.Notices, {
					Id = string.sub(entry.Id, 1, 64),
					Kind = if typeof(entry.Kind) == "string" then entry.Kind else "Item",
					Direction = if typeof(entry.Direction) == "string" then entry.Direction else "Grant",
					SubjectId = if typeof(entry.SubjectId) == "number" then math.floor(entry.SubjectId) else 0,
					Amount = if typeof(entry.Amount) == "number" then math.max(0, math.floor(entry.Amount)) else 0,
					PublicCode = entry.PublicCode,
					CreatedAt = if typeof(entry.CreatedAt) == "number" then math.max(0, math.floor(entry.CreatedAt)) else 0,
					Converted = entry.Converted == true,
				})
			end
		end
	end
	return ops
end

local function opsOf(profile: Profile): AdminOps
	if profile.AdminOps == nil then
		profile.AdminOps = AdminOperationRules.emptyOps()
	end
	return profile.AdminOps :: AdminOps
end

function AdminOperationRules.hasApplied(profile: Profile, operationId: string): boolean
	local ops = profile.AdminOps
	if ops == nil then
		return false
	end
	for _, entry in ops.Applied do
		if entry.Id == operationId then
			return true
		end
	end
	return false
end

local function rememberApplied(profile: Profile, operationId: string, at: number)
	local ops = opsOf(profile)
	table.insert(ops.Applied, 1, { Id = operationId, At = at })
	while #ops.Applied > AdminOperationRules.APPLIED_LIMIT do
		table.remove(ops.Applied)
	end
end

local function pushNotice(profile: Profile, notice: Notice)
	local ops = opsOf(profile)
	table.insert(ops.Notices, 1, notice)
	while #ops.Notices > AdminOperationRules.NOTICE_LIMIT do
		table.remove(ops.Notices)
	end
end

local function positiveAmount(value: any): number?
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value <= 0 or value % 1 ~= 0 then
		return nil
	end
	if value > SAFE_INT then
		return nil
	end
	return value
end

local function cleanReason(value: any, limit: number): string?
	if typeof(value) ~= "string" then
		return nil
	end
	local trimmed = string.match(value, "^%s*(.-)%s*$") or ""
	if trimmed == "" or #trimmed > limit then
		return nil
	end
	return trimmed
end

function AdminOperationRules.publicCode(value: any): string?
	if typeof(value) ~= "string" or PUBLIC_CODES[value] ~= true then
		return nil
	end
	return value
end

local function itemOf(catalogs: Catalogs, itemId: number): ItemCatalogEntry?
	return catalogs.Items[itemId]
end

local function unitOf(catalogs: Catalogs, unitId: number): UnitCatalogEntry?
	return catalogs.Units[unitId]
end

function AdminOperationRules.preview(profile: Profile, input: RegisterInput, catalogs: Catalogs): { [string]: any }
	local amount = positiveAmount(input.Amount)
	if input.Kind == "Item" then
		local item = itemOf(catalogs, input.SubjectId)
		if item == nil or amount == nil then
			return { Ok = false, Code = "BadValue" }
		end
		local before = profile.Items[item.Field] or 0
		local delta = if input.Direction == "Revoke" then -amount else amount
		local after = before + delta
		if after < item.Min or after > item.Max then
			return { Ok = false, Code = if after > item.Max then "Cap" else "Insufficient", Before = before }
		end
		return { Ok = true, Before = before, Delta = delta, After = after, Label = item.Name, Note = "조회 시점 기준 예상값" }
	end
	if input.Kind == "Unit" then
		local unit = unitOf(catalogs, input.SubjectId)
		if unit == nil or input.Direction ~= "Grant" and input.Direction ~= "Revoke" then
			return { Ok = false, Code = "BadValue" }
		end
		local owned = profile.Units[AdminOperationRules.unitKey(unit.Id)] ~= nil
		if input.Direction == "Grant" and owned then
			local record = profile.Units[AdminOperationRules.unitKey(unit.Id)]
			local before = record.RemainingFragments
			return {
				Ok = true,
				Before = before,
				Delta = AdminOperationRules.DUPLICATE_FRAGMENTS,
				After = before + AdminOperationRules.DUPLICATE_FRAGMENTS,
				Label = unit.Name,
				Note = "이미 보유한 유닛이라 조각 1로 바뀝니다. 조회 시점 기준 예상값",
				Converted = true,
			}
		end
		if input.Direction == "Revoke" and not owned then
			return { Ok = false, Code = "NotOwned" }
		end
		return { Ok = true, Before = if owned then 1 else 0, Delta = if input.Direction == "Grant" then 1 else -1, After = if input.Direction == "Grant" then 1 else 0, Label = unit.Name, Note = "조회 시점 기준 예상값" }
	end
	if input.Kind == "Fragment" then
		local unit = unitOf(catalogs, input.SubjectId)
		local record = if unit ~= nil then profile.Units[AdminOperationRules.unitKey(unit.Id)] else nil
		if unit == nil or record == nil or amount == nil then
			return { Ok = false, Code = if unit == nil or amount == nil then "BadValue" else "NotOwned" }
		end
		local before = record.RemainingFragments
		local delta = if input.Direction == "Revoke" then -amount else amount
		local after = before + delta
		if after < 0 or after > AdminOperationRules.FRAGMENT_CAP then
			return { Ok = false, Code = if after < 0 then "Insufficient" else "Cap", Before = before }
		end
		return { Ok = true, Before = before, Delta = delta, After = after, Label = unit.Name, Note = "조회 시점 기준 예상값" }
	end
	return { Ok = false, Code = "BadValue" }
end

local function clearUnitSlots(deck: { [string]: number }?, unitId: number)
	if deck == nil then
		return
	end
	for _, name in SLOT_NAMES do
		if deck[name] == unitId then
			deck[name] = 0
		end
	end
end

local function validateData(input: RegisterInput, catalogs: Catalogs): string?
	if DATA_KINDS[input.Kind] ~= true then
		return "BadValue"
	end
	if input.Direction ~= "Grant" and input.Direction ~= "Revoke" then
		return "BadValue"
	end
	if AdminOperationRules.publicCode(input.PublicCode) == nil then
		return "BadReason"
	end
	if cleanReason(input.PrivateReason, AdminOperationRules.MAX_REASON) == nil then
		return "BadReason"
	end
	if input.Kind == "Item" then
		if itemOf(catalogs, input.SubjectId) == nil or positiveAmount(input.Amount) == nil then
			return "BadValue"
		end
	elseif input.Kind == "Unit" then
		if unitOf(catalogs, input.SubjectId) == nil or input.Amount ~= 1 then
			return "BadValue"
		end
	else
		if unitOf(catalogs, input.SubjectId) == nil or positiveAmount(input.Amount) == nil then
			return "BadValue"
		end
	end
	return nil
end

function AdminOperationRules.apply(profile: Profile, operation: Operation, catalogs: Catalogs, at: number): (boolean, string, { [string]: any }?)
	if AdminOperationRules.hasApplied(profile, operation.Id) then
		return true, "AlreadyApplied", { Before = operation.Before, After = operation.After, Converted = operation.Converted == true }
	end
	local input: RegisterInput = {
		ActorUserId = operation.ActorUserId,
		TargetUserId = operation.TargetUserId,
		RequestId = operation.RequestId,
		Kind = operation.Kind,
		Direction = operation.Direction,
		SubjectId = operation.SubjectId,
		Amount = operation.Amount,
		PublicCode = operation.PublicCode,
		PrivateReason = operation.PrivateReason,
	}
	local invalid = validateData(input, catalogs)
	if invalid ~= nil then
		return false, invalid, nil
	end
	local preview = AdminOperationRules.preview(profile, input, catalogs)
	if preview.Ok ~= true then
		return false, tostring(preview.Code), nil
	end
	local converted = preview.Converted == true
	if operation.Kind == "Item" then
		local item = itemOf(catalogs, operation.SubjectId) :: ItemCatalogEntry
		profile.Items[item.Field] = preview.After :: number
	elseif operation.Kind == "Unit" and operation.Direction == "Grant" and converted then
		local record = profile.Units[AdminOperationRules.unitKey(operation.SubjectId)]
		record.RemainingFragments += AdminOperationRules.DUPLICATE_FRAGMENTS
		record.TotalFragments += AdminOperationRules.DUPLICATE_FRAGMENTS
	elseif operation.Kind == "Unit" and operation.Direction == "Grant" then
		local unit = unitOf(catalogs, operation.SubjectId) :: UnitCatalogEntry
		profile.Units[AdminOperationRules.unitKey(unit.Id)] = {
			Level = unit.StartLevel,
			TotalFragments = 0,
			RemainingFragments = 0,
		}
		if unit.Equippable then
			for index = 1, AdminOperationRules.MAX_EQUIPPED do
				local slot = "UnitSlot" .. tostring(index)
				if (profile.Deck[slot] or 0) == 0 then
					profile.Deck[slot] = unit.Id
					break
				end
			end
		end
	elseif operation.Kind == "Unit" then
		local unitId = operation.SubjectId
		clearUnitSlots(profile.Deck, unitId)
		clearUnitSlots(profile.RaidDeck, unitId)
		if profile.ElementDungeonDecks ~= nil then
			for _, deck in profile.ElementDungeonDecks do
				clearUnitSlots(deck, unitId)
			end
		end
		local account = profile.Account
		if account ~= nil and typeof(account.PendingAutoEquipUnitIds) == "table" then
			local kept = {}
			for _, pendingId in ipairs(account.PendingAutoEquipUnitIds :: { any }) do
				if pendingId ~= unitId then
					table.insert(kept, pendingId)
				end
			end
			account.PendingAutoEquipUnitIds = kept
		end
		profile.Units[AdminOperationRules.unitKey(unitId)] = nil
	else
		local record = profile.Units[AdminOperationRules.unitKey(operation.SubjectId)]
		record.RemainingFragments = preview.After :: number
		if operation.Direction == "Grant" then
			record.TotalFragments += operation.Amount
		end
	end
	rememberApplied(profile, operation.Id, at)
	local noticeAmount = if converted then AdminOperationRules.DUPLICATE_FRAGMENTS else operation.Amount
	local noticeKind = if converted then "Fragment" else operation.Kind
	pushNotice(profile, {
		Id = operation.Id,
		Kind = noticeKind,
		Direction = operation.Direction,
		SubjectId = operation.SubjectId,
		Amount = noticeAmount,
		PublicCode = operation.PublicCode,
		CreatedAt = at,
		Converted = converted,
	})
	return true, "Applied", {
		Before = preview.Before,
		After = preview.After,
		Converted = converted,
		NoticeKind = noticeKind,
		NoticeAmount = noticeAmount,
	}
end

function AdminOperationRules.ackNotice(profile: Profile, noticeId: string): boolean
	local ops = profile.AdminOps
	if ops == nil or typeof(noticeId) ~= "string" or noticeId == "" then
		return false
	end
	local kept = {}
	local found = false
	for _, notice in ops.Notices do
		if notice.Id == noticeId then
			found = true
		else
			table.insert(kept, notice)
		end
	end
	ops.Notices = kept
	return found
end

local function starCount(stage: any, maxStars: number): (number, string?)
	if stage == nil then
		return 0, nil
	end
	if typeof(stage) ~= "table" then
		return 0, "BadStage"
	end
	local count = 0
	for key, value in stage do
		if value == true then
			local index = tonumber(key)
			if typeof(key) ~= "string" or index == nil or index < 1 or index > maxStars or index % 1 ~= 0 then
				return count, "BadStar"
			end
			count += 1
		end
	end
	return count, nil
end

function AdminOperationRules.inspect(profile: Profile, catalogs: Catalogs): { [string]: any }
	local issues = {}
	if typeof(profile.Version) ~= "number" then
		table.insert(issues, { Path = "Version", Code = "BadType" })
	end
	local items = {}
	for _, item in catalogs.Items do
		local count = profile.Items[item.Field]
		if typeof(count) ~= "number" or count ~= count or count % 1 ~= 0 then
			table.insert(issues, { Path = "Items." .. item.Field, Code = "BadType" })
			count = 0
		elseif count < item.Min or count > item.Max then
			table.insert(issues, { Path = "Items." .. item.Field, Code = "OutOfRange" })
		end
		table.insert(items, { Id = item.Id, Name = item.Name, Count = count or 0 })
	end
	table.sort(items, function(a, b)
		return a.Id < b.Id
	end)
	local units = {}
	local deckSlots = {}
	local slots = {}
	local function readUnitSlots(deck: any, prefix: string)
		if typeof(deck) ~= "table" or typeof(profile.Units) ~= "table" then
			return
		end
		for index = 1, AdminOperationRules.MAX_EQUIPPED do
			local name = "UnitSlot" .. tostring(index)
			local unitId = deck[name]
			if typeof(unitId) ~= "number" or unitId <= 0 then
				continue
			end
			deckSlots[unitId] = true
			if profile.Units[AdminOperationRules.unitKey(unitId)] == nil then
				table.insert(issues, { Path = prefix .. name, Code = "MissingUnit" })
			end
			local unit = unitOf(catalogs, unitId)
			table.insert(slots, {
				Slot = prefix .. name,
				UnitId = unitId,
				Name = if unit ~= nil then unit.Name else "확인 불가",
			})
		end
	end
	readUnitSlots(profile.Deck, "Deck.")
	readUnitSlots(profile.RaidDeck, "RaidDeck.")
	if typeof(profile.ElementDungeonDecks) == "table" then
		for key, deck in profile.ElementDungeonDecks do
			readUnitSlots(deck, "Element." .. tostring(key) .. ".")
		end
	end
	local mainTower = 0
	local subTower = 0
	if typeof(profile.Deck) == "table" then
		if typeof(profile.Deck.MainTower) == "number" then
			mainTower = profile.Deck.MainTower
		end
		if typeof(profile.Deck.SubTower) == "number" then
			subTower = profile.Deck.SubTower
		end
	end
	for key, record in profile.Units do
		local unitId = tonumber(string.match(key, "^Unit_(%d+)$"))
		local unit = if unitId ~= nil then unitOf(catalogs, unitId) else nil
		if unit == nil or typeof(record) ~= "table" then
			table.insert(issues, { Path = "Units." .. key, Code = "BadReference" })
		else
			if record.RemainingFragments < 0 or record.Level < unit.StartLevel then
				table.insert(issues, { Path = "Units." .. key, Code = "OutOfRange" })
			end
			table.insert(units, {
				Id = unit.Id,
				Name = unit.Name,
				Level = record.Level,
				Fragments = record.RemainingFragments,
				Equipped = deckSlots[unit.Id] == true,
			})
		end
	end
	table.sort(units, function(a, b)
		return a.Id < b.Id
	end)
	local areas = {}
	local known: { [string]: boolean } = {}
	for _, stage in catalogs.Stages do
		local areaKey = "Area_" .. tostring(stage.AreaId)
		known[areaKey .. ":" .. tostring(stage.StageId)] = true
		local area = if profile.Areas ~= nil then profile.Areas[areaKey] else nil
		local stages = if typeof(area) == "table" then (area :: any).Stages else nil
		local stars, starIssue = starCount(if typeof(stages) == "table" then stages[tostring(stage.StageId)] else nil, stage.MaxStars)
		if starIssue ~= nil then
			table.insert(issues, { Path = areaKey .. "." .. tostring(stage.StageId), Code = starIssue })
		end
		table.insert(areas, {
			AreaId = stage.AreaId,
			AreaName = stage.AreaName,
			StageId = stage.StageId,
			Stars = stars,
			MaxStars = stage.MaxStars,
		})
	end
	if profile.Areas ~= nil then
		for areaKey, area in profile.Areas do
			local stages = if typeof(area) == "table" then (area :: any).Stages else nil
			if typeof(stages) == "table" then
				for stageKey in stages do
					local areaId = string.match(areaKey, "^Area_(%d+)$")
					if areaId == nil or known[areaKey .. ":" .. stageKey] ~= true then
						table.insert(issues, { Path = tostring(areaKey) .. "." .. tostring(stageKey), Code = "BadReference" })
					end
				end
			end
		end
	end
	return {
		Items = items,
		Units = units,
		Slots = slots,
		Towers = { Main = mainTower, Sub = subTower },
		Areas = areas,
		Issues = issues,
		Guarantee = "SchemaAndReferencesOnly",
	}
end

function AdminOperationRules.copyGameplay(source: Profile): Profile
	local function copyMap(map: { [string]: number }?): { [string]: number }
		local copy: { [string]: number } = {}
		if map ~= nil then
			for key, value in map do
				copy[key] = value
			end
		end
		return copy
	end
	local units = {}
	for key, record in source.Units do
		units[key] = {
			Level = record.Level,
			TotalFragments = record.TotalFragments,
			RemainingFragments = record.RemainingFragments,
		}
	end
	local areas = {}
	if source.Areas ~= nil then
		for key, value in source.Areas do
			areas[key] = value
		end
	end
	local element = {}
	if source.ElementDungeonDecks ~= nil then
		for key, deck in source.ElementDungeonDecks do
			element[key] = copyMap(deck)
		end
	end
	local account = {}
	if source.Account ~= nil then
		for key, value in source.Account do
			if key ~= "ProcessedReceipts" and key ~= "SweepReceipts" and key ~= "ReceiptOutbox" and key ~= "AnalyticsTotalDate" then
				account[key] = value
			end
		end
	end
	account.ProcessedReceipts = {}
	account.SweepReceipts = {}
	account.ReceiptOutbox = {}
	account.AnalyticsTotalDate = 0
	return {
		Version = source.Version,
		Items = copyMap(source.Items),
		Units = units,
		Deck = copyMap(source.Deck),
		RaidDeck = copyMap(source.RaidDeck),
		ElementDungeonDecks = element,
		Areas = areas,
		Account = account,
		Achievements = source.Achievements,
		Pass = source.Pass,
		Dialogue = source.Dialogue,
		ElementDungeons = source.ElementDungeons,
		Settings = source.Settings,
		AdminOps = AdminOperationRules.emptyOps(),
		Shop = { Notices = {} },
		RewardFly = { Pending = {}, SeenIds = {} },
		RewardReveal = { Pending = {} },
	}
end

function AdminOperationRules.normalizeBan(input: any, adminIds: { [number]: boolean }, operationId: string): (BanPlan?, string?)
	if typeof(input) ~= "table" then
		return nil, "BadValue"
	end
	local kind = input.Kind
	if kind ~= "Ban" and kind ~= "Unban" then
		return nil, "BadValue"
	end
	local target = AdminOperationRules.parseUserId(input.TargetUserId)
	local actor = AdminOperationRules.parseUserId(input.ActorUserId)
	if target == nil or actor == nil then
		return nil, "BadValue"
	end
	if target == actor then
		return nil, "Self"
	end
	if adminIds[target] == true then
		return nil, "AdminTarget"
	end
	local days = input.Days
	if kind == "Ban" and (typeof(days) ~= "number" or BAN_DAYS[days] ~= true) then
		return nil, "BadDuration"
	end
	local displayText = cleanReason(input.DisplayReason, AdminOperationRules.MAX_DISPLAY_REASON)
	local privateText = cleanReason(input.PrivateReason, AdminOperationRules.MAX_REASON)
	if displayText == nil or privateText == nil then
		return nil, "BadReason"
	end
	local duration = if kind == "Unban" then 0 else days * 86400
	if days == -1 then
		duration = -1
	end
	return {
		UserId = target,
		Duration = duration,
		DisplayReason = displayText,
		PrivateReason = string.sub(operationId .. " " .. privateText, 1, AdminOperationRules.MAX_PRIVATE_API),
		ApplyToUniverse = true,
		ExcludeAltAccounts = true,
		ApplyDeviceBlock = false,
	}, nil
end

export type TestRecord = {
	Active: boolean,
	SourceUserId: number,
	AdminUserId: number,
	CopiedAt: number,
	ExpiresAt: number,
	PendingNonce: string?,
}

function AdminOperationRules.freshJoinDecision(record: TestRecord?, nonce: string?, now: number): (string, TestRecord?)
	if record == nil or record.Active ~= true or now >= record.ExpiresAt then
		return "Real", nil
	end
	if typeof(nonce) == "string" and nonce ~= "" and record.PendingNonce == nonce then
		local nextRecord = {
			Active = true,
			SourceUserId = record.SourceUserId,
			AdminUserId = record.AdminUserId,
			CopiedAt = record.CopiedAt,
			ExpiresAt = record.ExpiresAt,
			PendingNonce = nil,
		}
		return "Test", nextRecord
	end
	return "Real", nil
end

function AdminOperationRules.issueNonce(record: TestRecord, nonce: string, now: number): (TestRecord?, string?)
	if record.Active ~= true or now >= record.ExpiresAt or nonce == "" then
		return nil, "Inactive"
	end
	return {
		Active = true,
		SourceUserId = record.SourceUserId,
		AdminUserId = record.AdminUserId,
		CopiedAt = record.CopiedAt,
		ExpiresAt = record.ExpiresAt,
		PendingNonce = nonce,
	}, nil
end

local function copyOp(op: Operation): Operation
	return {
		Id = op.Id,
		RequestId = op.RequestId,
		ActorUserId = op.ActorUserId,
		TargetUserId = op.TargetUserId,
		Kind = op.Kind,
		Direction = op.Direction,
		SubjectId = op.SubjectId,
		Amount = op.Amount,
		PublicCode = op.PublicCode,
		PrivateReason = op.PrivateReason,
		CreatedAt = op.CreatedAt,
		Status = op.Status,
		LeaseServerId = op.LeaseServerId,
		LeaseToken = op.LeaseToken,
		LeaseExpiresAt = op.LeaseExpiresAt,
		Days = op.Days,
		Before = op.Before,
		After = op.After,
		Converted = op.Converted,
		FailureCode = op.FailureCode,
		ProcessedAt = op.ProcessedAt,
		SavedAt = op.SavedAt,
		NoticeState = op.NoticeState,
		NoticeAck = op.NoticeAck,
	}
end

function AdminOperationRules.claim(op: Operation, now: number, serverId: string, token: string): (Operation, boolean, string)
	local nextOp = copyOp(op)
	local expired = op.Status == "Processing" and (op.LeaseExpiresAt == nil or now >= op.LeaseExpiresAt)
	if op.Status ~= "Pending" and not expired then
		return nextOp, false, "Busy"
	end
	if not DATA_KINDS[op.Kind] then
		return nextOp, false, "NotData"
	end
	nextOp.Status = "Processing"
	nextOp.LeaseServerId = serverId
	nextOp.LeaseToken = token
	nextOp.LeaseExpiresAt = now + AdminOperationRules.LEASE_SECONDS
	return nextOp, true, "Claimed"
end

function AdminOperationRules.cancel(op: Operation, now: number): (Operation, boolean, string)
	local nextOp = copyOp(op)
	if op.Status ~= "Pending" then
		return nextOp, false, "NotPending"
	end
	nextOp.Status = "Cancelled"
	nextOp.ProcessedAt = now
	nextOp.NoticeState = "NotApplicable"
	return nextOp, true, "Cancelled"
end

function AdminOperationRules.settle(op: Operation, status: string, now: number, token: string?, patch: { [string]: any }?): (Operation, boolean, string)
	local nextOp = copyOp(op)
	if TERMINAL[op.Status] == true then
		return nextOp, false, "Terminal"
	end
	if op.Status == "Processing" and token ~= nil and op.LeaseToken ~= token then
		return nextOp, false, "LeaseMismatch"
	end
	if status ~= "Complete" and status ~= "Failed" and status ~= "Uncertain" and status ~= "Cancelled" then
		return nextOp, false, "BadStatus"
	end
	if status == "Cancelled" and op.Status ~= "Pending" then
		return nextOp, false, "NotPending"
	end
	nextOp.Status = status
	nextOp.ProcessedAt = now
	if status == "Complete" then
		nextOp.SavedAt = now
	end
	if patch ~= nil then
		if patch.Before ~= nil then
			nextOp.Before = patch.Before
		end
		if patch.After ~= nil then
			nextOp.After = patch.After
		end
		if patch.Converted ~= nil then
			nextOp.Converted = patch.Converted == true
		end
		if patch.FailureCode ~= nil then
			nextOp.FailureCode = tostring(patch.FailureCode)
		end
		if patch.NoticeState ~= nil then
			nextOp.NoticeState = tostring(patch.NoticeState)
		end
		if patch.NoticeAck ~= nil then
			nextOp.NoticeAck = patch.NoticeAck == true
		end
	end
	nextOp.LeaseToken = nil
	return nextOp, true, status
end

function AdminOperationRules.markAck(op: Operation): (Operation, boolean, string)
	local nextOp = copyOp(op)
	nextOp.NoticeAck = true
	return nextOp, true, "Ack"
end

function AdminOperationRules.beginApi(op: Operation, token: string): (Operation, boolean)
	local nextOp = copyOp(op)
	if op.Status ~= "Processing" or op.LeaseToken ~= nil then
		return nextOp, false
	end
	nextOp.LeaseToken = token
	return nextOp, true
end

function AdminOperationRules.recover(op: Operation, profileHasApplied: boolean, now: number, serverId: string, token: string): (string, Operation)
	if profileHasApplied then
		local settled = AdminOperationRules.settle(op, "Complete", now, if op.Status == "Processing" then op.LeaseToken else nil, {
			NoticeState = "Pending",
		})
		return "Complete", settled
	end
	if op.Status == "Uncertain" then
		return "Hold", copyOp(op)
	end
	local claimed, ok = AdminOperationRules.claim(op, now, serverId, token)
	if not ok then
		return "Busy", claimed
	end
	return "Mutate", claimed
end

export type QueueBackend = {
	ops: { [string]: Operation },
	reqs: { [string]: string },
	index: { [number]: { string } },
}

function AdminOperationRules.newQueue(backend: QueueBackend, nowFn: () -> number, idFn: () -> string)
	local queue = {}

	local function requestKey(actor: number, requestId: string): string
		return tostring(actor) .. ":" .. requestId
	end

	local function compact(userId: number, now: number)
		local ids = backend.index[userId]
		if ids == nil then
			return
		end
		local kept = {}
		for _, id in ids do
			local op = backend.ops[id]
			local expired = op ~= nil and TERMINAL[op.Status] == true and now - op.CreatedAt >= AdminOperationRules.RETENTION_SECONDS
			if op ~= nil and not expired then
				table.insert(kept, id)
			elseif op ~= nil then
				backend.ops[id] = nil
				backend.reqs[requestKey(op.ActorUserId, op.RequestId)] = nil
			end
		end
		backend.index[userId] = kept
	end

	function queue.begin(input: RegisterInput, catalogs: Catalogs): (Operation?, boolean, string)
		if typeof(input.RequestId) ~= "string" or string.match(input.RequestId, "^[%w%-]+$") == nil or #input.RequestId > 64 then
			return nil, false, "BadRequest"
		end
		local actor = AdminOperationRules.parseUserId(input.ActorUserId)
		local target = AdminOperationRules.parseUserId(input.TargetUserId)
		if actor == nil or target == nil then
			return nil, false, "BadValue"
		end
		local now = nowFn()
		compact(target, now)
		local existingId = backend.reqs[requestKey(actor, input.RequestId)]
		if existingId ~= nil and backend.ops[existingId] ~= nil then
			return copyOp(backend.ops[existingId]), false, "Exists"
		end
		local dataKind = DATA_KINDS[input.Kind] == true
		if dataKind then
			local invalid = validateData(input, catalogs)
			if invalid ~= nil then
				return nil, false, invalid
			end
		elseif input.Kind ~= "TestStart" and input.Kind ~= "TestEnd" and input.Kind ~= "Ban" and input.Kind ~= "Unban" then
			return nil, false, "BadValue"
		end
		local ids = backend.index[target]
		if ids == nil then
			ids = {}
			backend.index[target] = ids
		end
		if #ids >= AdminOperationRules.INDEX_LIMIT then
			return nil, false, "QueueFull"
		end
		local status = if dataKind then "Pending" else "Processing"
		local notice = if dataKind then "Pending" elseif input.Kind == "Ban" or input.Kind == "Unban" then "Roblox" else "NotApplicable"
		local op: Operation = {
			Id = idFn(),
			RequestId = input.RequestId,
			ActorUserId = actor,
			TargetUserId = target,
			Kind = input.Kind,
			Direction = input.Direction,
			SubjectId = input.SubjectId,
			Amount = input.Amount,
			PublicCode = input.PublicCode,
			PrivateReason = input.PrivateReason,
			CreatedAt = now,
			Status = status,
			Days = input.Days,
			NoticeState = notice,
			NoticeAck = false,
		}
		backend.ops[op.Id] = op
		backend.reqs[requestKey(actor, input.RequestId)] = op.Id
		table.insert(ids, 1, op.Id)
		return copyOp(op), true, "Created"
	end

	function queue.get(id: string): Operation?
		local op = backend.ops[id]
		return if op ~= nil then copyOp(op) else nil
	end

	function queue.mutate(id: string, transform: (Operation) -> (Operation, boolean, string)): (Operation?, boolean, string)
		local current = backend.ops[id]
		if current == nil then
			return nil, false, "Missing"
		end
		local nextOp, ok, code = transform(copyOp(current))
		if ok then
			backend.ops[id] = nextOp
		end
		return copyOp(if ok then nextOp else current), ok, code
	end

	function queue.list(targetUserId: number?, periodSeconds: number?, kind: string?, status: string?, page: number, now: number): ({ Operation }, number)
		local rows = {}
		local function consider(op: Operation)
			if targetUserId ~= nil and op.TargetUserId ~= targetUserId then
				return
			end
			if periodSeconds ~= nil and now - op.CreatedAt > periodSeconds then
				return
			end
			if kind ~= nil and kind ~= "" and kind ~= "All" and op.Kind ~= kind then
				return
			end
			if status ~= nil and status ~= "" and status ~= "All" and op.Status ~= status then
				return
			end
			table.insert(rows, copyOp(op))
		end
		if targetUserId ~= nil then
			compact(targetUserId, now)
			for _, id in backend.index[targetUserId] or {} do
				local op = backend.ops[id]
				if op ~= nil then
					consider(op)
				end
			end
		else
			for userId in backend.index do
				compact(userId, now)
			end
			for _, op in backend.ops do
				consider(op)
			end
		end
		table.sort(rows, function(a, b)
			return a.CreatedAt > b.CreatedAt
		end)
		local size = AdminOperationRules.PAGE_SIZE
		local startIndex = math.max(0, (page - 1) * size)
		local pageRows = {}
		for index = startIndex + 1, math.min(#rows, startIndex + size) do
			table.insert(pageRows, rows[index])
		end
		return pageRows, #rows
	end

	function queue.actionable(targetUserId: number, now: number): { Operation }
		local rows = {}
		for _, id in backend.index[targetUserId] or {} do
			local op = backend.ops[id]
			if op ~= nil and DATA_KINDS[op.Kind] and (op.Status == "Pending" or op.Status == "Uncertain" or (op.Status == "Processing" and (op.LeaseExpiresAt == nil or now >= op.LeaseExpiresAt))) then
				table.insert(rows, copyOp(op))
			end
		end
		return rows
	end

	return queue
end

-- DataStore UpdateAsync 한 키는 유저 한 명입니다. 요청 ID 는 등록자 키에 먼저 예약합니다.
-- read 가 있으면 조회는 그 함수만 사용하고, 없는 키를 만들지 않습니다.
-- 상태 변경은 항상 update 입니다.
function AdminOperationRules.newPersistent(
	update: (string, (any?) -> any) -> (boolean, any),
	nowFn: () -> number,
	idFn: () -> string,
	read: ((string) -> (boolean, any))?
)
	local function key(userId: number): string
		return "u:" .. tostring(userId)
	end

	local function blank()
		return { Ops = {}, Order = {}, Requests = {} }
	end

	local function load(userId: number): (boolean, any)
		local storageKey = key(userId)
		if read ~= nil then
			local ok, value = read(storageKey)
			if not ok then
				return false, nil
			end
			if typeof(value) ~= "table" then
				return true, blank()
			end
			return true, value
		end
		return update(storageKey, function(old)
			return if typeof(old) == "table" then old else blank()
		end)
	end

	local persistent = {}

	function persistent.begin(input: RegisterInput, catalogs: Catalogs): (Operation?, boolean, string)
		if typeof(input.RequestId) ~= "string" or string.match(input.RequestId, "^[%w%-]+$") == nil or #input.RequestId > 64 then
			return nil, false, "BadRequest"
		end
		local actor = AdminOperationRules.parseUserId(input.ActorUserId)
		local target = AdminOperationRules.parseUserId(input.TargetUserId)
		if actor == nil or target == nil then
			return nil, false, "BadValue"
		end
		local dataKind = DATA_KINDS[input.Kind] == true
		if dataKind then
			local invalid = validateData(input, catalogs)
			if invalid ~= nil then
				return nil, false, invalid
			end
		elseif input.Kind ~= "TestStart" and input.Kind ~= "TestEnd" and input.Kind ~= "Ban" and input.Kind ~= "Unban" then
			return nil, false, "BadValue"
		end
		local reserved = idFn()
		local reserveOk, actorRecord = update(key(actor), function(old)
			local record = if typeof(old) == "table" then old else blank()
			if typeof(record.Requests) ~= "table" then
				record.Requests = {}
			end
			if typeof(record.Requests[input.RequestId]) ~= "string" then
				record.Requests[input.RequestId] = reserved
			end
			return record
		end)
		if not reserveOk or typeof(actorRecord) ~= "table" or typeof(actorRecord.Requests) ~= "table" then
			return nil, false, "Store"
		end
		local existing = actorRecord.Requests[input.RequestId]
		if existing ~= reserved then
			local loadedOk, targetRecord = load(target)
			if not loadedOk or typeof(targetRecord) ~= "table" or targetRecord.Ops[existing] == nil then
				return nil, false, "Store"
			end
			return copyOp(targetRecord.Ops[existing]), false, "Exists"
		end
		local writeOk, written = update(key(target), function(old)
			local record = if typeof(old) == "table" then old else blank()
			if typeof(record.Ops) ~= "table" then
				record.Ops = {}
			end
			if typeof(record.Order) ~= "table" then
				record.Order = {}
			end
			if record.Ops[reserved] ~= nil then
				return record
			end
			local alive = 0
			for _, op in record.Ops do
				if typeof(op) == "table" then
					local expired = TERMINAL[op.Status] == true and nowFn() - op.CreatedAt >= AdminOperationRules.RETENTION_SECONDS
					if not expired then
						alive += 1
					end
				end
			end
			if alive >= AdminOperationRules.INDEX_LIMIT then
				return record
			end
			local now = nowFn()
			local op: Operation = {
				Id = reserved,
				RequestId = input.RequestId,
				ActorUserId = actor,
				TargetUserId = target,
				Kind = input.Kind,
				Direction = input.Direction,
				SubjectId = input.SubjectId,
				Amount = input.Amount,
				PublicCode = input.PublicCode,
				PrivateReason = input.PrivateReason,
				CreatedAt = now,
				Status = if dataKind then "Pending" else "Processing",
				Days = input.Days,
				NoticeState = if dataKind then "Pending" elseif input.Kind == "Ban" or input.Kind == "Unban" then "Roblox" else "NotApplicable",
				NoticeAck = false,
			}
			record.Ops[op.Id] = op
			table.insert(record.Order, 1, op.Id)
			return record
		end)
		if not writeOk or typeof(written) ~= "table" or typeof(written.Ops) ~= "table" or written.Ops[reserved] == nil then
			update(key(actor), function(old)
				if typeof(old) == "table" and typeof(old.Requests) == "table" and old.Requests[input.RequestId] == reserved then
					old.Requests[input.RequestId] = nil
				end
				return if typeof(old) == "table" then old else blank()
			end)
			return nil, false, if writeOk then "QueueFull" else "Store"
		end
		return copyOp(written.Ops[reserved]), true, "Created"
	end

	function persistent.mutate(targetUserId: number, id: string, transform: (Operation) -> (Operation, boolean, string)): (Operation?, boolean, string)
		local result: Operation? = nil
		local okResult = false
		local code = "Missing"
		local writeOk = update(key(targetUserId), function(old)
			if typeof(old) ~= "table" or typeof(old.Ops) ~= "table" or old.Ops[id] == nil then
				return if typeof(old) == "table" then old else blank()
			end
			local nextOp, ok, nextCode = transform(copyOp(old.Ops[id]))
			code = nextCode
			okResult = ok
			result = if ok then nextOp else copyOp(old.Ops[id])
			if ok then
				old.Ops[id] = nextOp
			end
			return old
		end)
		if not writeOk then
			return nil, false, "Store"
		end
		return result, okResult, code
	end

	function persistent.list(targetUserId: number?, periodSeconds: number?, kind: string?, status: string?, page: number, now: number): ({ Operation }, number)
		local rows = {}
		local function consider(op: Operation)
			if periodSeconds ~= nil and now - op.CreatedAt > periodSeconds then
				return
			end
			if kind ~= nil and kind ~= "" and kind ~= "All" and op.Kind ~= kind then
				return
			end
			if status ~= nil and status ~= "" and status ~= "All" and op.Status ~= status then
				return
			end
			table.insert(rows, copyOp(op))
		end
		if targetUserId == nil then
			return rows, 0
		end
		local loadedOk, record = load(targetUserId)
		if not loadedOk or typeof(record) ~= "table" or typeof(record.Ops) ~= "table" then
			return rows, 0
		end
		for _, op in record.Ops do
			if typeof(op) == "table" then
				consider(op)
			end
		end
		table.sort(rows, function(a, b)
			return a.CreatedAt > b.CreatedAt
		end)
		local pageRows = {}
		local startIndex = math.max(0, (page - 1) * AdminOperationRules.PAGE_SIZE)
		for index = startIndex + 1, math.min(#rows, startIndex + AdminOperationRules.PAGE_SIZE) do
			table.insert(pageRows, rows[index])
		end
		return pageRows, #rows
	end

	function persistent.actionable(targetUserId: number, now: number): { Operation }
		local rows = {}
		local loadedOk, record = load(targetUserId)
		if not loadedOk or typeof(record) ~= "table" or typeof(record.Ops) ~= "table" then
			return rows
		end
		for _, op in record.Ops do
			if typeof(op) == "table" and DATA_KINDS[op.Kind] == true then
				local expired = op.Status == "Processing" and (op.LeaseExpiresAt == nil or now >= op.LeaseExpiresAt)
				if op.Status == "Pending" or op.Status == "Uncertain" or expired then
					table.insert(rows, copyOp(op))
				end
			end
		end
		return rows
	end

	return persistent
end

return AdminOperationRules
