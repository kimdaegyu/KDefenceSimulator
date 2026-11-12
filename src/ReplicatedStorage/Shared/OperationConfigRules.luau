--!strict
--[[
	OperationConfigRules
	역할: Creator Hub 운영 키를 해석하고, 마지막 정상값·운영자 실패·기능 보류를 판정합니다.
	      Roblox 서비스에 의존하지 않습니다. 게임은 이 모듈의 결과만 서버 권한으로 사용합니다.

	제한 (Keys 시트 문자열 목록):
	  - 목록 전체 512자, 항목 64개. 공지는 전체 1024자, 항목 20개, 항목당 200자.
	  - ID는 1 이상 2^53-1 이하의 정수. 앞자리 0, 부호, 소수, 지수 표기는 거부합니다.
	  - 구분자 `;` 한 글자. 작은따옴표는 구분자도 아니고 제거하지도 않습니다.
	  - 재시도 간격은 2초에서 두 배씩, 상한 60초, 0~1초 무작위 지연을 더하되 상한을 넘지 않습니다.
	  - 한 번의 갱신 루프에서 Outdated 재시도는 3회로 제한하고 그다음은 백오프합니다.
	  - 같은 오류 로그 간격은 서비스에서 15초로 제한합니다.

	소탕(Sweep)은 별도 키가 없습니다. 스테이지 전체/개별 차단은 소탕에 적용하지 않습니다.
	점검이 켜져 있거나 설정을 아직 읽지 못했을 때만 소탕을 보류합니다.
]]

local OperationConfigRules = {}

OperationConfigRules.SAFE_INT_MAX = 9007199254740991
OperationConfigRules.LIMITS = {
	MaxListChars = 512,
	MaxListItems = 64,
	MaxNoticeChars = 1024,
	MaxNoticeItems = 20,
	MaxNoticeItemChars = 200,
	RetryMaxSeconds = 60,
	MaxOutdatedPasses = 3,
}

OperationConfigRules.Keys = {
	RobuxShopCloseAll = "robux_shop_close_all",
	RobuxShopCloseSingle = "robux_shop_close_single",
	StageCloseAll = "gameplace_cannot_move_all",
	StageCloseSingle = "gameplace_cannot_move_single",
	LobbyNotice = "lobby_notice",
	AdminUser = "admin_user",
	Maintenance = "maintenance",
	GachaOff = "gacha_off",
	UnitLevelUpOff = "unit_levelup_off",
	AuraPowerUpOff = "aura_powerup_off",
	LobbyMinPlaceVersion = "LobbyMinPlaceVersion",
	GameMinPlaceVersion = "GameMinPlaceVersion",
	LobbyUpdateMode = "LobbyUpdateMode",
	GameUpdateMode = "GameUpdateMode",
}

export type Flag = { Value: boolean, Held: boolean }
export type IdList = { Ids: { [number]: boolean }, Held: boolean }
export type PlaceUpdate = {
	MinPlaceVersion: number,
	Mode: string,
	Valid: boolean,
}
export type State = {
	Ready: boolean,
	RobuxShopCloseAll: Flag,
	ClosedShopIds: IdList,
	StageCloseAll: Flag,
	ClosedStageIds: IdList,
	Notices: { string },
	NoticesValid: boolean,
	AdminUserIds: { [number]: boolean },
	AdminValid: boolean,
	Maintenance: Flag,
	GachaOff: Flag,
	UnitLevelUpOff: Flag,
	AuraPowerUpOff: Flag,
	LobbyUpdate: PlaceUpdate,
	GameUpdate: PlaceUpdate,
	Generation: number,
}

export type RawRead = {
	Ok: boolean,
	Error: string,
	Outdated: boolean,
	Values: { [string]: { Present: boolean, Value: any } },
}

export type Catalogs = {
	shopExists: (number) -> boolean,
	stageExists: (number) -> boolean,
}

export type PublicView = {
	Generation: number,
	Ready: boolean,
	IsAdmin: boolean,
	MaintenanceApplies: boolean,
	RobuxShopCloseAll: boolean,
	ClosedShopIds: { number },
	StageCloseAll: boolean,
	ClosedStageIds: { number },
	GachaOff: boolean,
	UnitLevelUpOff: boolean,
	AuraPowerUpOff: boolean,
	Notices: { string },
}

local KEY_ORDER = {
	OperationConfigRules.Keys.RobuxShopCloseAll,
	OperationConfigRules.Keys.RobuxShopCloseSingle,
	OperationConfigRules.Keys.StageCloseAll,
	OperationConfigRules.Keys.StageCloseSingle,
	OperationConfigRules.Keys.LobbyNotice,
	OperationConfigRules.Keys.AdminUser,
	OperationConfigRules.Keys.Maintenance,
	OperationConfigRules.Keys.GachaOff,
	OperationConfigRules.Keys.UnitLevelUpOff,
	OperationConfigRules.Keys.AuraPowerUpOff,
	OperationConfigRules.Keys.LobbyMinPlaceVersion,
	OperationConfigRules.Keys.GameMinPlaceVersion,
	OperationConfigRules.Keys.LobbyUpdateMode,
	OperationConfigRules.Keys.GameUpdateMode,
}

function OperationConfigRules.keyOrder(): { string }
	return KEY_ORDER
end

local function flag(value: boolean, held: boolean): Flag
	return { Value = value, Held = held }
end

local function placeUpdate(minVersion: number, mode: string, valid: boolean): PlaceUpdate
	return {
		MinPlaceVersion = minVersion,
		Mode = mode,
		Valid = valid,
	}
end

function OperationConfigRules.inactivePlaceUpdate(): PlaceUpdate
	return placeUpdate(0, "Normal", false)
end

local function idList(ids: { [number]: boolean }?, held: boolean): IdList
	return { Ids = ids or {}, Held = held }
end

local function copyIds(source: { [number]: boolean }): { [number]: boolean }
	local copy: { [number]: boolean } = {}
	for id in source do
		copy[id] = true
	end
	return copy
end

local function copyNotices(source: { string }): { string }
	local copy: { string } = {}
	for index, text in source do
		copy[index] = text
	end
	return copy
end

function OperationConfigRules.initialState(): State
	return {
		Ready = false,
		RobuxShopCloseAll = flag(false, false),
		ClosedShopIds = idList(nil, false),
		StageCloseAll = flag(false, false),
		ClosedStageIds = idList(nil, false),
		Notices = {},
		NoticesValid = false,
		AdminUserIds = {},
		AdminValid = false,
		Maintenance = flag(false, false),
		GachaOff = flag(false, false),
		UnitLevelUpOff = flag(false, false),
		AuraPowerUpOff = flag(false, false),
		LobbyUpdate = OperationConfigRules.inactivePlaceUpdate(),
		GameUpdate = OperationConfigRules.inactivePlaceUpdate(),
		Generation = 0,
	}
end

function OperationConfigRules.cloneState(state: State): State
	return {
		Ready = state.Ready,
		RobuxShopCloseAll = flag(state.RobuxShopCloseAll.Value, state.RobuxShopCloseAll.Held),
		ClosedShopIds = idList(copyIds(state.ClosedShopIds.Ids), state.ClosedShopIds.Held),
		StageCloseAll = flag(state.StageCloseAll.Value, state.StageCloseAll.Held),
		ClosedStageIds = idList(copyIds(state.ClosedStageIds.Ids), state.ClosedStageIds.Held),
		Notices = copyNotices(state.Notices),
		NoticesValid = state.NoticesValid,
		AdminUserIds = copyIds(state.AdminUserIds),
		AdminValid = state.AdminValid,
		Maintenance = flag(state.Maintenance.Value, state.Maintenance.Held),
		GachaOff = flag(state.GachaOff.Value, state.GachaOff.Held),
		UnitLevelUpOff = flag(state.UnitLevelUpOff.Value, state.UnitLevelUpOff.Held),
		AuraPowerUpOff = flag(state.AuraPowerUpOff.Value, state.AuraPowerUpOff.Held),
		LobbyUpdate = placeUpdate(state.LobbyUpdate.MinPlaceVersion, state.LobbyUpdate.Mode, state.LobbyUpdate.Valid),
		GameUpdate = placeUpdate(state.GameUpdate.MinPlaceVersion, state.GameUpdate.Mode, state.GameUpdate.Valid),
		Generation = state.Generation,
	}
end

local function sameIds(left: { [number]: boolean }, right: { [number]: boolean }): boolean
	for id in left do
		if right[id] ~= true then
			return false
		end
	end
	for id in right do
		if left[id] ~= true then
			return false
		end
	end
	return true
end

local function sameFlag(left: Flag, right: Flag): boolean
	return left.Value == right.Value and left.Held == right.Held
end

function OperationConfigRules.sameState(left: State, right: State): boolean
	if left.Ready ~= right.Ready or left.AdminValid ~= right.AdminValid or left.NoticesValid ~= right.NoticesValid then
		return false
	end
	if not sameFlag(left.RobuxShopCloseAll, right.RobuxShopCloseAll) or not sameFlag(left.StageCloseAll, right.StageCloseAll) then
		return false
	end
	if not sameFlag(left.Maintenance, right.Maintenance) or not sameFlag(left.GachaOff, right.GachaOff) then
		return false
	end
	if not sameFlag(left.UnitLevelUpOff, right.UnitLevelUpOff) or not sameFlag(left.AuraPowerUpOff, right.AuraPowerUpOff) then
		return false
	end
	if left.LobbyUpdate.Valid ~= right.LobbyUpdate.Valid or left.GameUpdate.Valid ~= right.GameUpdate.Valid then
		return false
	end
	if left.LobbyUpdate.MinPlaceVersion ~= right.LobbyUpdate.MinPlaceVersion or left.GameUpdate.MinPlaceVersion ~= right.GameUpdate.MinPlaceVersion then
		return false
	end
	if left.LobbyUpdate.Mode ~= right.LobbyUpdate.Mode or left.GameUpdate.Mode ~= right.GameUpdate.Mode then
		return false
	end
	if left.ClosedShopIds.Held ~= right.ClosedShopIds.Held or left.ClosedStageIds.Held ~= right.ClosedStageIds.Held then
		return false
	end
	if not sameIds(left.ClosedShopIds.Ids, right.ClosedShopIds.Ids) or not sameIds(left.ClosedStageIds.Ids, right.ClosedStageIds.Ids) then
		return false
	end
	if not sameIds(left.AdminUserIds, right.AdminUserIds) or #left.Notices ~= #right.Notices then
		return false
	end
	for index, text in left.Notices do
		if right.Notices[index] ~= text then
			return false
		end
	end
	return true
end

function OperationConfigRules.retryDelaySeconds(attempt: number, jitter: number): number
	local step = math.max(1, math.floor(attempt))
	local base = math.min(OperationConfigRules.LIMITS.RetryMaxSeconds, 2 * (2 ^ (step - 1)))
	local extra = jitter
	if extra ~= extra or extra < 0 then
		extra = 0
	elseif extra > 1 then
		extra = 1
	end
	return math.min(OperationConfigRules.LIMITS.RetryMaxSeconds, base + extra)
end

function OperationConfigRules.allowStudioTesting(isStudio: boolean): boolean
	return isStudio == true
end

function OperationConfigRules.receiptIgnoresSwitches(): boolean
	return true
end

-- 진행 중 전투의 유닛 소환은 가차 중지와 별개입니다. 이 함수가 true가 되면 전투 소환까지 막힌 것입니다.
function OperationConfigRules.blocksInMatchSummon(): boolean
	return false
end

function OperationConfigRules.isAllowedAdminAction(action: unknown): boolean
	return action == "GetState"
end

function OperationConfigRules.purchaseKind(kind: unknown): string?
	if kind == "Shop" or kind == "Pass" then
		return kind
	end
	return nil
end

local function trimToken(value: string): string
	local trimmed = string.match(value, "^%s*(.-)%s*$")
	return trimmed or ""
end

local function formatInteger(value: number): string
	return string.format("%d", value)
end

function OperationConfigRules.parsePositiveId(token: string): number?
	if string.match(token, "^[1-9]%d*$") == nil or #token > 16 then
		return nil
	end
	local value = tonumber(token)
	if value == nil or value < 1 or value > OperationConfigRules.SAFE_INT_MAX or value % 1 ~= 0 then
		return nil
	end
	if formatInteger(value) ~= token then
		return nil
	end
	return value
end

function OperationConfigRules.parseIdList(raw: string, exists: ((number) -> boolean)?): (boolean, { [number]: boolean }?, string?)
	if #raw > OperationConfigRules.LIMITS.MaxListChars then
		return false, nil, "too-long"
	end
	local ids: { [number]: boolean } = {}
	local count = 0
	for token in string.gmatch(raw, "[^;]*") do
		local trimmed = trimToken(token)
		if trimmed ~= "" then
			local id = OperationConfigRules.parsePositiveId(trimmed)
			if id == nil then
				return false, nil, "bad-id"
			end
			if exists ~= nil and not exists(id) then
				return false, nil, "unknown-id"
			end
			if ids[id] ~= true then
				count += 1
				if count > OperationConfigRules.LIMITS.MaxListItems then
					return false, nil, "too-many"
				end
				ids[id] = true
			end
		end
	end
	return true, ids, nil
end

function OperationConfigRules.parseNotices(raw: string): (boolean, { string }?, string?)
	if #raw > OperationConfigRules.LIMITS.MaxNoticeChars then
		return false, nil, "too-long"
	end
	local notices: { string } = {}
	for token in string.gmatch(raw, "[^;]*") do
		local trimmed = trimToken(token)
		if trimmed ~= "" then
			if #trimmed > OperationConfigRules.LIMITS.MaxNoticeItemChars or #notices >= OperationConfigRules.LIMITS.MaxNoticeItems then
				return false, nil, "notice-limit"
			end
			table.insert(notices, trimmed)
		end
	end
	return true, notices, nil
end

local function presentValue(read: RawRead, key: string): (boolean, any)
	local entry = read.Values[key]
	if entry == nil or entry.Present ~= true then
		return false, nil
	end
	return true, entry.Value
end

local function takeFlag(previous: State, next: State, field: string, key: string, read: RawRead, errors: { string })
	local present, value = presentValue(read, key)
	local prior = (previous :: any)[field] :: Flag
	if not present then
		(next :: any)[field] = flag(false, false)
		return
	end
	if typeof(value) ~= "boolean" then
		table.insert(errors, `{key}:type`)
		if previous.Ready and not prior.Held then
			(next :: any)[field] = flag(prior.Value, false)
		else
			(next :: any)[field] = flag(true, true)
		end
		return
	end
	(next :: any)[field] = flag(value, false)
end

local function takeIds(
	previous: State,
	next: State,
	field: string,
	key: string,
	read: RawRead,
	exists: (number) -> boolean,
	errors: { string }
)
	local present, value = presentValue(read, key)
	local prior = (previous :: any)[field] :: IdList
	if not present then
		(next :: any)[field] = idList({}, false)
		return
	end
	if typeof(value) ~= "string" then
		table.insert(errors, `{key}:type`)
	else
		local ok, ids, reason = OperationConfigRules.parseIdList(value, exists)
		if ok and ids ~= nil then
			(next :: any)[field] = idList(ids, false)
			return
		end
		table.insert(errors, `{key}:{reason or "bad-list"}`)
	end
	if previous.Ready and not prior.Held then
		(next :: any)[field] = idList(copyIds(prior.Ids), false)
	else
		(next :: any)[field] = idList({}, true)
	end
end

-- 0 이상의 정수만 최소 버전이다. 없거나 nil 이면 0. 그 외는 적용하지 않는다.
local function parseMinPlaceVersion(present: boolean, value: any): (boolean, number)
	if not present or value == nil then
		return true, 0
	end
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return false, 0
	end
	if value < 0 or value ~= math.floor(value) or value > OperationConfigRules.SAFE_INT_MAX then
		return false, 0
	end
	return true, value
end

-- Normal 과 Drain 만 적용한다. Immediate 를 포함한 다른 문자열은 거절한다.
local function parseUpdateMode(present: boolean, value: any): (boolean, string)
	if not present or value == nil then
		return true, "Normal"
	end
	if value == "Normal" or value == "Drain" then
		return true, value
	end
	return false, "Normal"
end

local function takePlaceUpdate(
	previous: State,
	next: State,
	field: string,
	minKey: string,
	modeKey: string,
	read: RawRead,
	errors: { string }
)
	local prior = (previous :: any)[field] :: PlaceUpdate
	local minPresent, minValue = presentValue(read, minKey)
	local modePresent, modeValue = presentValue(read, modeKey)
	local minOk, minVersion = parseMinPlaceVersion(minPresent, minValue)
	local modeOk, mode = parseUpdateMode(modePresent, modeValue)
	if minOk and modeOk then
		(next :: any)[field] = placeUpdate(minVersion, mode, true)
		return
	end
	if not minOk then
		table.insert(errors, `{minKey}:type`)
	end
	if not modeOk then
		table.insert(errors, `{modeKey}:mode`)
	end
	-- 잘못된 값은 강제 이동으로 바꾸지 않는다. 이전에 읽은 정상값만 유지한다.
	if previous.Ready and prior.Valid then
		(next :: any)[field] = placeUpdate(prior.MinPlaceVersion, prior.Mode, true)
	else
		(next :: any)[field] = placeUpdate(0, "Normal", false)
	end
end

function OperationConfigRules.apply(previous: State, read: RawRead, catalogs: Catalogs): (State, { string })
	local errors: { string } = {}
	if read.Ok ~= true then
		local failed = OperationConfigRules.cloneState(previous)
		failed.AdminValid = false
		failed.AdminUserIds = {}
		failed.Generation = previous.Generation + 1
		table.insert(errors, read.Error ~= "" and read.Error or "LoadFailed")
		return failed, errors
	end

	local next = OperationConfigRules.cloneState(previous)
	next.Ready = true
	next.Generation = previous.Generation + 1
	local keys = OperationConfigRules.Keys
	takeFlag(previous, next, "RobuxShopCloseAll", keys.RobuxShopCloseAll, read, errors)
	takeFlag(previous, next, "StageCloseAll", keys.StageCloseAll, read, errors)
	takeFlag(previous, next, "Maintenance", keys.Maintenance, read, errors)
	takeFlag(previous, next, "GachaOff", keys.GachaOff, read, errors)
	takeFlag(previous, next, "UnitLevelUpOff", keys.UnitLevelUpOff, read, errors)
	takeFlag(previous, next, "AuraPowerUpOff", keys.AuraPowerUpOff, read, errors)
	takeIds(previous, next, "ClosedShopIds", keys.RobuxShopCloseSingle, read, catalogs.shopExists, errors)
	takeIds(previous, next, "ClosedStageIds", keys.StageCloseSingle, read, catalogs.stageExists, errors)

	local noticePresent, noticeValue = presentValue(read, keys.LobbyNotice)
	if not noticePresent then
		next.Notices = {}
		next.NoticesValid = true
	elseif typeof(noticeValue) ~= "string" then
		table.insert(errors, `{keys.LobbyNotice}:type`)
		if not (previous.Ready and previous.NoticesValid) then
			next.Notices = {}
			next.NoticesValid = false
		end
	else
		local ok, notices, reason = OperationConfigRules.parseNotices(noticeValue)
		if ok and notices ~= nil then
			next.Notices = notices
			next.NoticesValid = true
		else
			table.insert(errors, `{keys.LobbyNotice}:{reason or "bad-notice"}`)
			if not (previous.Ready and previous.NoticesValid) then
				next.Notices = {}
				next.NoticesValid = false
			end
		end
	end

	local adminPresent, adminValue = presentValue(read, keys.AdminUser)
	if not adminPresent then
		next.AdminUserIds = {}
		next.AdminValid = true
	elseif typeof(adminValue) ~= "string" then
		table.insert(errors, `{keys.AdminUser}:type`)
		next.AdminUserIds = {}
		next.AdminValid = false
	else
		local ok, ids, reason = OperationConfigRules.parseIdList(adminValue, nil)
		if ok and ids ~= nil then
			next.AdminUserIds = ids
			next.AdminValid = true
		else
			table.insert(errors, `{keys.AdminUser}:{reason or "bad-list"}`)
			next.AdminUserIds = {}
			next.AdminValid = false
		end
	end
	takePlaceUpdate(previous, next, "LobbyUpdate", keys.LobbyMinPlaceVersion, keys.LobbyUpdateMode, read, errors)
	takePlaceUpdate(previous, next, "GameUpdate", keys.GameMinPlaceVersion, keys.GameUpdateMode, read, errors)
	return next, errors
end

function OperationConfigRules.featureOff(flagState: Flag): boolean
	return flagState.Held or flagState.Value
end

function OperationConfigRules.isAdmin(state: State, userId: number): boolean
	return state.AdminValid and state.AdminUserIds[userId] == true
end

function OperationConfigRules.maintenanceApplies(state: State, userId: number): boolean
	if not state.Ready then
		return true
	end
	if not OperationConfigRules.featureOff(state.Maintenance) then
		return false
	end
	if OperationConfigRules.isAdmin(state, userId) then
		return false
	end
	return true
end

function OperationConfigRules.shouldKick(state: State, userId: number): boolean
	if not state.Ready or not OperationConfigRules.featureOff(state.Maintenance) then
		return false
	end
	return not OperationConfigRules.isAdmin(state, userId)
end

function OperationConfigRules.robuxBlock(state: State, shopId: number?): string?
	if not state.Ready then
		return "ConfigPending"
	end
	if OperationConfigRules.featureOff(state.RobuxShopCloseAll) or state.ClosedShopIds.Held then
		return "ShopClosed"
	end
	if shopId ~= nil and state.ClosedShopIds.Ids[shopId] == true then
		return "ShopClosed"
	end
	return nil
end

function OperationConfigRules.stagePolicyBlock(state: State, stageSheetId: number?): string?
	if not state.Ready then
		return "ConfigPending"
	end
	if OperationConfigRules.featureOff(state.StageCloseAll) or state.ClosedStageIds.Held then
		return "StageClosed"
	end
	if stageSheetId ~= nil and state.ClosedStageIds.Ids[stageSheetId] == true then
		return "StageClosed"
	end
	return nil
end

function OperationConfigRules.combatBlock(state: State, userId: number, stageSheetId: number?): string?
	local stageReason = OperationConfigRules.stagePolicyBlock(state, stageSheetId)
	if stageReason ~= nil then
		return stageReason
	end
	if OperationConfigRules.maintenanceApplies(state, userId) then
		return if state.Ready then "Maintenance" else "ConfigPending"
	end
	return nil
end

function OperationConfigRules.combatBlockForUserIds(state: State, userIds: { number }, stageSheetId: number?): string?
	local stageReason = OperationConfigRules.stagePolicyBlock(state, stageSheetId)
	if stageReason ~= nil then
		return stageReason
	end
	if not state.Ready then
		return "ConfigPending"
	end
	if not OperationConfigRules.featureOff(state.Maintenance) then
		return nil
	end
	if #userIds == 0 then
		return "Maintenance"
	end
	for _, userId in userIds do
		if not OperationConfigRules.isAdmin(state, userId) then
			return "Maintenance"
		end
	end
	return nil
end

function OperationConfigRules.spendBlock(state: State, userId: number, kind: string): string?
	if kind == "Sweep" then
		if not state.Ready then
			return "ConfigPending"
		end
		if OperationConfigRules.maintenanceApplies(state, userId) then
			return "Maintenance"
		end
		return nil
	end
	if not state.Ready then
		return "ConfigPending"
	end
	if kind == "Gacha" and OperationConfigRules.featureOff(state.GachaOff) then
		return "GachaOff"
	end
	if kind == "LevelUp" and OperationConfigRules.featureOff(state.UnitLevelUpOff) then
		return "LevelUpOff"
	end
	if kind == "Aura" and OperationConfigRules.featureOff(state.AuraPowerUpOff) then
		return "AuraOff"
	end
	if kind == "GoldPurchase" or kind == "Gacha" or kind == "LevelUp" or kind == "Aura" then
		if OperationConfigRules.maintenanceApplies(state, userId) then
			return "Maintenance"
		end
		return nil
	end
	return "BadValue"
end

local function sortedIds(ids: { [number]: boolean }): { number }
	local list: { number } = {}
	for id in ids do
		table.insert(list, id)
	end
	table.sort(list)
	return list
end

-- 공지 한 칸은 10초, 마지막 공지 다음 칸은 10초 공백입니다. 호출마다 한 칸만 진행합니다.
function OperationConfigRules.beginNotice(notices: { string }): (string, number, string?)
	if #notices == 0 then
		return "gap", 1, nil
	end
	return "show", 1, notices[1]
end

function OperationConfigRules.advanceNotice(notices: { string }, phase: string, index: number): (string, number, string?)
	if #notices == 0 then
		return "gap", 1, nil
	end
	if phase == "show" and index < #notices then
		local nextIndex = index + 1
		return "show", nextIndex, notices[nextIndex]
	end
	if phase == "show" then
		return "gap", 1, nil
	end
	return "show", 1, notices[1]
end

function OperationConfigRules.publicView(state: State, userId: number): PublicView
	local shopIds = if state.ClosedShopIds.Held then {} else sortedIds(state.ClosedShopIds.Ids)
	local stageIds = if state.ClosedStageIds.Held then {} else sortedIds(state.ClosedStageIds.Ids)
	local notices = if state.NoticesValid then copyNotices(state.Notices) else {}
	return {
		Generation = state.Generation,
		Ready = state.Ready,
		IsAdmin = OperationConfigRules.isAdmin(state, userId),
		MaintenanceApplies = OperationConfigRules.shouldKick(state, userId),
		RobuxShopCloseAll = OperationConfigRules.featureOff(state.RobuxShopCloseAll) or state.ClosedShopIds.Held,
		ClosedShopIds = shopIds,
		StageCloseAll = OperationConfigRules.featureOff(state.StageCloseAll) or state.ClosedStageIds.Held,
		ClosedStageIds = stageIds,
		GachaOff = OperationConfigRules.featureOff(state.GachaOff),
		UnitLevelUpOff = OperationConfigRules.featureOff(state.UnitLevelUpOff),
		AuraPowerUpOff = OperationConfigRules.featureOff(state.AuraPowerUpOff),
		Notices = notices,
	}
end

export type Provider = {
	fetch: (any) -> (boolean, any),
	refresh: (any, any) -> (boolean, string?),
	read: (any, any) -> RawRead,
}

export type Runtime = {
	start: (self: Runtime, number) -> (),
	signalUpdate: (self: Runtime) -> (),
	step: (self: Runtime, number) -> (),
	getState: (self: Runtime) -> State,
	retryDelay: (self: Runtime) -> number?,
}

function OperationConfigRules.createRuntime(
	provider: Provider,
	catalogs: Catalogs,
	random01: () -> number,
	onChanged: (State, { string }) -> (),
	now: () -> number
): Runtime
	local runtime = {} :: Runtime
	local state = OperationConfigRules.initialState()
	local config: any = nil
	local running = false
	local pending = false
	local attempt = 0
	local retryAt: number? = nil
	local lastDelay: number? = nil

	local function publish(errors: { string })
		onChanged(state, errors)
	end

	local function fail(errorName: string)
		local nextState, errors = OperationConfigRules.apply(state, {
			Ok = false,
			Error = errorName,
			Outdated = false,
			Values = {},
		}, catalogs)
		attempt += 1
		lastDelay = OperationConfigRules.retryDelaySeconds(attempt, random01())
		retryAt = now() + (lastDelay :: number)
		if not OperationConfigRules.sameState(state, nextState) then
			state = nextState
			publish(errors)
		else
			publish(errors)
		end
	end

	local function refreshOnce(): string
		if config == nil then
			local ok, fetched = provider:fetch()
			if not ok or fetched == nil then
				fail("CallFailed")
				return "failed"
			end
			config = fetched
		else
			local ok, _err = provider:refresh(config)
			if not ok then
				fail("RefreshFailed")
				return "failed"
			end
		end
		local read = provider:read(config)
		if read.Outdated == true and read.Ok == true then
			return "outdated"
		end
		if read.Ok ~= true then
			fail(if read.Error ~= "" then read.Error else "LoadFailed")
			return "failed"
		end
		local nextState, errors = OperationConfigRules.apply(state, read, catalogs)
		attempt = 0
		retryAt = nil
		lastDelay = nil
		if not OperationConfigRules.sameState(state, nextState) then
			state = nextState
		end
		publish(errors)
		return "ok"
	end

	local function runRefresh()
		if running then
			pending = true
			return
		end
		running = true
		local outdatedPasses = 0
		while true do
			pending = false
			local outcome = refreshOnce()
			if outcome == "outdated" then
				outdatedPasses += 1
				if outdatedPasses >= OperationConfigRules.LIMITS.MaxOutdatedPasses then
					fail("Outdated")
					break
				end
				pending = true
			end
			if not pending then
				break
			end
		end
		running = false
	end

	function runtime.start(_self: Runtime, _at: number)
		runRefresh()
	end

	function runtime.signalUpdate(_self: Runtime)
		if running then
			pending = true
			return
		end
		runRefresh()
	end

	function runtime.step(_self: Runtime, at: number)
		if retryAt ~= nil and at >= retryAt and not running then
			retryAt = nil
			runRefresh()
		end
	end

	function runtime.getState(_self: Runtime): State
		return state
	end

	function runtime.retryDelay(_self: Runtime): number?
		return lastDelay
	end

	return runtime
end

return OperationConfigRules
