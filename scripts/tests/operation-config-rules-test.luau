-- Prepended with OperationConfigRules.luau (return removed).
local Rules = OperationConfigRules
local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
		return
	end
	failures += 1
	print("FAIL " .. message)
end

local function shopExists(id: number): boolean
	return id == 1 or id == 139
end

local function stageExists(id: number): boolean
	return id == 403 or id == 1000101
end

local catalogs = { shopExists = shopExists, stageExists = stageExists }

local function values(fields: { [string]: any })
	local encoded: { [string]: { Present: boolean, Value: any } } = {}
	for key, value in fields do
		encoded[key] = { Present = true, Value = value }
	end
	return { Ok = true, Error = "None", Outdated = false, Values = encoded }
end

local function failedRead(reason: string)
	return { Ok = false, Error = reason, Outdated = false, Values = {} }
end

local function hasId(ids: { [number]: boolean }, id: number): boolean
	return ids[id] == true
end

local function idCount(ids: { [number]: boolean }): number
	local count = 0
	for _ in ids do
		count += 1
	end
	return count
end

check(Rules.parsePositiveId("139") == 139, "plain shop id")
check(Rules.parsePositiveId("3278423173") == 3278423173, "single admin id stays a string integer")
check(Rules.parsePositiveId("01") == nil, "leading zero is rejected")
check(Rules.parsePositiveId("1.5") == nil, "decimal is rejected")
check(Rules.parsePositiveId("1e2") == nil, "exponent is rejected")
check(Rules.parsePositiveId("-3") == nil, "negative is rejected")
check(Rules.parsePositiveId("+3") == nil, "sign is rejected")
check(Rules.parsePositiveId("nan") == nil, "nan text is rejected")
check(Rules.parsePositiveId("9007199254740991") == 9007199254740991, "max safe integer")
check(Rules.parsePositiveId("9007199254740993") == nil, "unsafe integer is rejected")

local ok, ids = Rules.parseIdList(" 1 ; 139 ; 1 ; ; ", shopExists)
check(ok and ids ~= nil and hasId(ids :: any, 1) and hasId(ids :: any, 139) and idCount(ids :: any) == 2, "trim, empty, and duplicate ids collapse")
check(not Rules.parseIdList("1;'139", shopExists), "quote is not a separator and invalidates the list")
check(not Rules.parseIdList("1;999", shopExists), "unknown shop id rejects the whole list")
local many = {}
for index = 1, Rules.LIMITS.MaxListItems + 1 do
	table.insert(many, tostring(index))
end
check(not Rules.parseIdList(table.concat(many, ";"), function()
	return true
end), "list longer than the documented item cap is rejected")

local noticeOk, notices = Rules.parseNotices("  UTC ; ;  두번째  ")
check(noticeOk and notices ~= nil and #notices == 2 and notices[1] == "UTC" and notices[2] == "두번째", "notice split drops blanks")
local emptyOk, emptyNotices = Rules.parseNotices("")
check(emptyOk and emptyNotices ~= nil and #emptyNotices == 0, "empty notice is an empty list")

local initial = Rules.initialState()
check(initial.Ready == false and initial.AdminValid == false, "startup has no admin and is not ready")
check(Rules.robuxBlock(initial, nil) == "ConfigPending", "first unread state holds purchases")
check(Rules.spendBlock(initial, 7, "Gacha") == "ConfigPending", "first unread state holds gacha")
check(Rules.spendBlock(initial, 7, "LevelUp") == "ConfigPending", "first unread state holds level-up")
check(Rules.spendBlock(initial, 7, "Aura") == "ConfigPending", "first unread state holds aura")
check(Rules.combatBlock(initial, 7, 403) == "ConfigPending", "first unread state holds new combat")
check(Rules.shouldKick(initial, 7) == false, "config loading is not a maintenance kick")
check(Rules.blocksInMatchSummon() == false, "in-match unit summon is not an operation block")

local missing, missingErrors = Rules.apply(initial, values({}), catalogs)
check(missing.Ready and #missingErrors == 0, "successful read with no keys is ready")
check(missing.RobuxShopCloseAll.Value == false and missing.Maintenance.Value == false, "missing booleans use false, not the sheet example")
check(idCount(missing.ClosedShopIds.Ids) == 0 and idCount(missing.AdminUserIds) == 0, "missing lists are empty")
check(missing.AdminValid and not missing.ClosedShopIds.Held, "missing admin list is a valid empty roster")
check(Rules.robuxBlock(missing, 1) == nil and Rules.combatBlock(missing, 7, 403) == nil, "defaults allow shop and combat")

local example, exampleErrors = Rules.apply(initial, values({
	robux_shop_close_single = "1;139",
	gameplace_cannot_move_single = "403;1000101",
	admin_user = "3278423173",
	lobby_notice = "UTC 00 시 부터 게임 점검이 시작됩니다.",
}), catalogs)
check(#exampleErrors == 0 and hasId(example.ClosedShopIds.Ids, 139) and hasId(example.ClosedStageIds.Ids, 403), "example ids parse when they exist")
check(Rules.isAdmin(example, 3278423173) and not Rules.isAdmin(example, 1), "admin is the server user id")
check(example.PublicView == nil and Rules.publicView(example, 1).AdminUserIds == nil, "public view has no admin roster")
check(Rules.publicView(example, 3278423173).IsAdmin == true, "public view reports only the caller")

local badBool, badBoolErrors = Rules.apply(initial, values({ robux_shop_close_all = "true", maintenance = 1, gacha_off = false }), catalogs)
check(badBool.Ready and badBool.RobuxShopCloseAll.Held and badBool.Maintenance.Held, "bad boolean types hold the feature on first load")
check(badBool.GachaOff.Value == false and not badBool.GachaOff.Held, "real false is accepted")
check(#badBoolErrors >= 2, "bad boolean types are recorded")
check(Rules.robuxBlock(badBool, nil) == "ShopClosed", "held shop switch blocks every new purchase")

local kept, keptErrors = Rules.apply(example, values({
	robux_shop_close_all = "false",
	robux_shop_close_single = "1;999",
	admin_user = "nope",
}), catalogs)
check(kept.RobuxShopCloseAll.Value == false and not kept.RobuxShopCloseAll.Held, "boolean default stays when the bad value is a later read")
check(hasId(kept.ClosedShopIds.Ids, 139) and not kept.ClosedShopIds.Held, "bad shop list keeps the previous good list")
check(kept.AdminValid == false and idCount(kept.AdminUserIds) == 0, "bad admin list drops authority instead of keeping the old roster")
check(#keptErrors >= 2, "bad list and admin errors are recorded")
check(Rules.isAdmin(kept, 3278423173) == false, "stale admin id cannot pass")

local restored = Rules.apply(kept, values({ admin_user = "42" }), catalogs)
check(restored.AdminValid and Rules.isAdmin(restored, 42) and not Rules.isAdmin(restored, 3278423173), "a later valid admin list restores authority")

local closed = Rules.apply(missing, values({
	robux_shop_close_all = false,
	robux_shop_close_single = "139",
	gameplace_cannot_move_all = false,
	gameplace_cannot_move_single = "403",
	gacha_off = true,
	unit_levelup_off = true,
	aura_powerup_off = false,
	maintenance = true,
	admin_user = "42",
}), catalogs)
check(Rules.robuxBlock(closed, 139) == "ShopClosed" and Rules.robuxBlock(closed, 1) == nil, "single shop close does not block another shop")
check(Rules.robuxBlock(closed, nil) == nil, "season pass has no fake shop id and stays open")
local allClosed = Rules.apply(closed, values({ robux_shop_close_all = true, robux_shop_close_single = "" }), catalogs)
check(Rules.robuxBlock(allClosed, nil) == "ShopClosed" and Rules.robuxBlock(allClosed, 1) == "ShopClosed", "all-close blocks every robux purchase including the pass")
check(Rules.combatBlock(closed, 7, 403) == "StageClosed" and Rules.combatBlock(closed, 7, 1000101) == "Maintenance", "stage close and maintenance are separate")
check(Rules.combatBlock(closed, 42, 1000101) == nil, "admin bypasses maintenance only")
check(Rules.spendBlock(closed, 42, "Gacha") == "GachaOff", "gacha stop still applies to an admin")
check(Rules.spendBlock(closed, 7, "LevelUp") == "LevelUpOff", "level-up stop applies before maintenance")
check(Rules.spendBlock(closed, 7, "GoldPurchase") == "Maintenance", "new gold unit purchase is not a level-up")
check(Rules.spendBlock(closed, 42, "GoldPurchase") == nil, "admin can spend during maintenance when no feature switch is on")
check(Rules.spendBlock(closed, 7, "Aura") == "Maintenance", "aura stop follows maintenance when its own switch is off")
check(Rules.spendBlock(closed, 7, "Sweep") == "Maintenance", "sweep follows maintenance and has no stage switch")
check(Rules.combatBlock(closed, 7, nil) == "Maintenance", "maintenance blocks a new fight even without a stage row")
local stageOnly = Rules.apply(missing, values({ gameplace_cannot_move_all = true, maintenance = false }), catalogs)
check(Rules.spendBlock(stageOnly, 7, "Sweep") == nil, "stage close does not spread to sweep")

check(Rules.combatBlockForUserIds(closed, { 42, 7 }, 1000101) == "Maintenance", "a mixed raid roster does not start")
check(Rules.combatBlockForUserIds(closed, { 42 }, 1000101) == nil, "an all-admin roster bypasses maintenance")
check(Rules.combatBlockForUserIds(stageOnly, { 42 }, 1000101) == "StageClosed", "stage close still blocks admins")
check(Rules.shouldKick(closed, 7) and not Rules.shouldKick(closed, 42), "maintenance confirm kicks only a non-admin")
local opened = Rules.apply(closed, values({ maintenance = false, admin_user = "42" }), catalogs)
check(Rules.shouldKick(opened, 7) == false, "a late confirm after maintenance ends does not kick")

local outage = Rules.apply(closed, failedRead("LoadFailed"), catalogs)
check(outage.Ready and outage.GachaOff.Value and not outage.AdminValid, "later outage keeps the last good switches and drops admin")
check(Rules.spendBlock(outage, 42, "Gacha") == "GachaOff", "kept gacha switch still blocks after an outage")
check(Rules.isAdmin(outage, 42) == false, "admin rights are not kept through an outage")

check(Rules.receiptIgnoresSwitches(), "sale and maintenance switches do not suppress a receipt")
check(Rules.allowStudioTesting(false) == false and Rules.allowStudioTesting(true), "testing values cannot be written outside Studio")
check(Rules.isAllowedAdminAction("GetState") and not Rules.isAllowedAdminAction("Grant") and not Rules.isAllowedAdminAction("Ban"), "only status is an admin action")
check(Rules.purchaseKind("Shop") == "Shop" and Rules.purchaseKind("Pass") == "Pass" and Rules.purchaseKind("Product") == nil, "purchase kind is closed")
check(Rules.retryDelaySeconds(1, 0) == 2, "first retry waits 2 seconds")
check(Rules.retryDelaySeconds(6, 1) == 60, "retry delay caps at 60 seconds")

local phase, index, line = Rules.beginNotice({ "하나", "둘" })
check(phase == "show" and line == "하나", "notice starts at the first line")
phase, index, line = Rules.advanceNotice({ "하나", "둘" }, phase, index)
check(line == "둘", "second notice follows")
phase, index, line = Rules.advanceNotice({ "하나", "둘" }, phase, index)
check(phase == "gap" and line == nil, "a cycle ends with a blank")
phase, index, line = Rules.advanceNotice({ "하나", "둘" }, phase, index)
check(line == "하나", "the next cycle starts over")
local replacedPhase, _, replacedLine = Rules.beginNotice({})
check(replacedPhase == "gap" and replacedLine == nil, "clearing the notice hides it immediately")
local quickPhase, _, quickLine = Rules.beginNotice({ "새 공지" })
check(quickPhase == "show" and quickLine == "새 공지", "a replacement starts a new cycle at the first line")

local clock = 0
local snap = { values = values({}), outdated = false }
local mode = "fail"
local refreshCount = 0
local runtime: any = nil
local provider = {
	fetch = function()
		if mode == "fail" then
			return false, nil
		end
		if mode == "pending" then
			mode = "second"
			snap.values = values({ robux_shop_close_all = false, admin_user = "" })
			runtime:signalUpdate()
			return true, snap
		end
		return true, snap
	end,
	refresh = function()
		refreshCount += 1
		if mode == "refresh-fail" then
			return false, "down"
		end
		if mode == "second" then
			snap.values = values({ robux_shop_close_all = true, admin_user = "5" })
			mode = "steady"
		end
		return true, nil
	end,
	read = function()
		if snap.outdated then
			snap.outdated = false
			return { Ok = true, Error = "None", Outdated = true, Values = { robux_shop_close_all = { Present = true, Value = true } } }
		end
		return snap.values
	end,
}
runtime = Rules.createRuntime(provider, catalogs, function()
	return 0
end, function() end, function()
	return clock
end)
runtime:start(clock)
check(runtime:getState().Ready == false and Rules.robuxBlock(runtime:getState(), 1) == "ConfigPending", "first fetch failure holds features")
mode = "ok"
snap.values = values({ robux_shop_close_all = true, gacha_off = false, admin_user = "5" })
clock = 2
runtime:step(clock)
local ready = runtime:getState()
check(ready.Ready and ready.RobuxShopCloseAll.Value and Rules.isAdmin(ready, 5), "retry after the first failure applies a full snapshot")
mode = "refresh-fail"
runtime:signalUpdate()
local held = runtime:getState()
check(held.Ready and held.RobuxShopCloseAll.Value and not held.AdminValid, "a later refresh failure keeps switches and drops admin")
mode = "ok"
snap.values = values({ robux_shop_close_all = true, admin_user = "5" })
runtime:signalUpdate()
check(Rules.isAdmin(runtime:getState(), 5), "admin returns only after a good read")

mode = "pending"
refreshCount = 0
local pendingRuntime: any = nil
local pendingProvider = provider
pendingRuntime = Rules.createRuntime(pendingProvider, catalogs, function()
	return 0
end, function() end, function()
	return clock
end)
runtime = pendingRuntime
pendingRuntime:start(clock)
check(pendingRuntime:getState().RobuxShopCloseAll.Value == true and Rules.isAdmin(pendingRuntime:getState(), 5), "an update during refresh is applied as one later snapshot")
check(refreshCount >= 1, "pending update triggers another refresh")

snap.outdated = true
snap.values = values({ robux_shop_close_all = false, admin_user = "5" })
mode = "steady"
local beforeOutdated = pendingRuntime:getState().RobuxShopCloseAll.Value
pendingRuntime:signalUpdate()
check(pendingRuntime:getState().RobuxShopCloseAll.Value == false, "an outdated snapshot is not the one that is kept")
check(beforeOutdated == true or pendingRuntime:getState().Ready, "outdated refresh still finishes on the next stable read")

check(missing.LobbyUpdate.Valid and missing.LobbyUpdate.MinPlaceVersion == 0 and missing.LobbyUpdate.Mode == "Normal", "missing lobby update keys stay idle")
check(missing.GameUpdate.Valid and missing.GameUpdate.Mode == "Normal" and missing.GameUpdate.MinPlaceVersion == 0, "missing game update keys stay idle")
local drained = Rules.apply(missing, values({
	LobbyMinPlaceVersion = 101,
	LobbyUpdateMode = "Drain",
	GameMinPlaceVersion = 201,
	GameUpdateMode = "Normal",
}), catalogs)
check(drained.LobbyUpdate.Valid and drained.LobbyUpdate.MinPlaceVersion == 101 and drained.LobbyUpdate.Mode == "Drain", "lobby drain parses")
check(drained.GameUpdate.Valid and drained.GameUpdate.MinPlaceVersion == 201 and drained.GameUpdate.Mode == "Normal", "game version does not change the lobby mode")
local badUpdate, badUpdateErrors = Rules.apply(initial, values({
	LobbyMinPlaceVersion = 1.5,
	LobbyUpdateMode = "Immediate",
	GameMinPlaceVersion = -3,
	GameUpdateMode = "Soon",
}), catalogs)
check(badUpdate.LobbyUpdate.Valid == false and badUpdate.LobbyUpdate.Mode == "Normal" and badUpdate.LobbyUpdate.MinPlaceVersion == 0, "bad lobby update does not become a teleport")
check(badUpdate.GameUpdate.Valid == false and badUpdate.GameUpdate.Mode == "Normal", "unknown game mode is not applied")
check(#badUpdateErrors >= 4, "each bad update field is logged")
local keptDrain = Rules.apply(drained, values({
	LobbyMinPlaceVersion = "101",
	LobbyUpdateMode = "Immediate",
}), catalogs)
check(keptDrain.LobbyUpdate.Valid and keptDrain.LobbyUpdate.Mode == "Drain" and keptDrain.LobbyUpdate.MinPlaceVersion == 101, "a later bad update keeps the last good lobby policy")
local outageKeepsDrain = Rules.apply(drained, failedRead("LoadFailed"), catalogs)
check(outageKeepsDrain.LobbyUpdate.Mode == "Drain" and outageKeepsDrain.LobbyUpdate.MinPlaceVersion == 101, "config outage keeps the last good update policy")
local backToNormal = Rules.apply(drained, values({
	LobbyUpdateMode = "Normal",
	LobbyMinPlaceVersion = 101,
}), catalogs)
check(backToNormal.LobbyUpdate.Mode == "Normal" and backToNormal.LobbyUpdate.Valid, "normal can replace drain")

print(`operation-config-rules: {passed} passed, {failures} failed`)
if failures > 0 then
	error(`{failures} failure(s)`)
end
