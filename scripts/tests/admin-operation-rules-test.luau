-- Admin operation rules. Concatenated after AdminOperationRules.luau.

local passed = 0
local failed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
	else
		failed += 1
		print("FAIL " .. message)
	end
end

local catalogs = {
	Items = {
		[1] = { Id = 1, Name = "골드", Field = "Gold", Min = 0, Max = 100 },
		[17] = { Id = 17, Name = "구슬", Field = "Orb", Min = 0, Max = 100 },
	},
	Units = {
		[20001] = { Id = 20001, Name = "꼬마 유령", StartLevel = 1, Equippable = true },
		[20002] = { Id = 20002, Name = "호박 기사", StartLevel = 1, Equippable = true },
	},
	Stages = {
		{ AreaId = 1, AreaName = "공동묘지", StageId = 1, MaxStars = 5 },
	},
}

local function profile()
	return {
		Version = 2,
		Items = { Gold = 25, Orb = 3 },
		Units = {
			Unit_20001 = { Level = 1, TotalFragments = 4, RemainingFragments = 2 },
		},
		Deck = { MainTower = 0, SubTower = 0, UnitSlot1 = 20001, UnitSlot2 = 0, UnitSlot3 = 0, UnitSlot4 = 0, UnitSlot5 = 0, UnitSlot6 = 0, UnitSlot7 = 0, UnitSlot8 = 0 },
		RaidDeck = { UnitSlot1 = 0 },
		ElementDungeonDecks = {},
		Areas = { Area_1 = { Stages = { ["1"] = { ["1"] = true, ["2"] = true } } } },
		Account = { ProcessedReceipts = { r1 = true }, PendingAutoEquipUnitIds = { 20001 }, FreeOrb = 9 },
		AdminOps = AdminOperationRules.emptyOps(),
	}
end

local function dataInput(kind: string, direction: string, subject: number, amount: number)
	return {
		ActorUserId = 7,
		TargetUserId = 42,
		RequestId = "req-1",
		Kind = kind,
		Direction = direction,
		SubjectId = subject,
		Amount = amount,
		PublicCode = "AdminGrant",
		PrivateReason = "복구",
	}
end

check(AdminOperationRules.parseUserId("0") == nil, "zero is not a lookup id")
check(AdminOperationRules.parseUserId("01") == nil, "leading zero rejected")
check(AdminOperationRules.parseUserId("42") == 42, "numeric string accepted")
check(AdminOperationRules.realProfileKey(7) ~= AdminOperationRules.testProfileKey(7), "test key is a different namespace")

local width, height = AdminOperationRules.windowSize(1920, 1080, 0, 36)
check(width == 1800 and height >= 720 and height <= 960, "1920x1080 window stays readable")
local wideW, wideH = AdminOperationRules.windowSize(2560, 1440, 0, 36)
check(wideW == 1800 and wideH == 960, "larger viewport does not shrink the text box")
check(AdminOperationRules.FONT_BODY >= 18 and AdminOperationRules.FONT_TAB >= 22, "font sizes start at the requested sizes")
check(string.find(AdminOperationRules.formatKst(0) or "", "KST", 1, true) ~= nil, "timestamps name KST")

local view = AdminOperationRules.inspect(profile(), catalogs)
check(view.Guarantee == "SchemaAndReferencesOnly", "inspect does not claim full integrity")
check(view.Items[1].Count == 25 and view.Units[1].Fragments == 2, "inspect reads real counts")
check(view.Areas[1].Stars == 2, "inspect counts stage stars")

local broken = profile()
broken.Deck.UnitSlot2 = 999
broken.Items.Gold = 1000
local brokenView = AdminOperationRules.inspect(broken, catalogs)
check(#brokenView.Issues >= 2, "range and missing deck unit are reported")

local wideCatalogs = {
	Items = catalogs.Items,
	Units = catalogs.Units,
	Stages = {
		{ AreaId = 1, AreaName = "공동묘지", StageId = 1, MaxStars = 5 },
		{ AreaId = 101, AreaName = "지역 101", StageId = 1, MaxStars = 5 },
	},
}
local fresh = profile()
fresh.Deck.MainTower = 1
fresh.Deck.SubTower = 2
fresh.Areas = { Area_1 = { Stages = { ["1"] = { ["1"] = true, ["2"] = true } } } }
local freshView = AdminOperationRules.inspect(fresh, wideCatalogs)
local issueText = ""
for _, issue in freshView.Issues do
	issueText ..= issue.Path .. " " .. issue.Code .. "\n"
end
check(string.find(issueText, "BadStage", 1, true) == nil, "unplayed stage is zero stars")
check(string.find(issueText, "MainTower", 1, true) == nil and string.find(issueText, "SubTower", 1, true) == nil, "tower fields are not unit ids")
check(freshView.Areas[2].Stars == 0 and freshView.Towers.Main == 1 and freshView.Slots[1].UnitId == 20001, "lookup keeps tower values and equipped units")
local corrupt = profile()
corrupt.Areas.Area_1.Stages["1"] = 4
local corruptView = AdminOperationRules.inspect(corrupt, catalogs)
local corruptText = ""
for _, issue in corruptView.Issues do
	corruptText ..= issue.Code
end
check(string.find(corruptText, "BadStage", 1, true) ~= nil, "a stored non-map stage is an error")

local old = AdminOperationRules.reconcileOps({
	Applied = { { Id = "keep", At = 10 }, "nope" },
	Notices = { { Id = "n1", Kind = "Item", Direction = "Grant", SubjectId = 1, Amount = 2, PublicCode = "AdminGrant", CreatedAt = 3, Converted = false } },
	ProcessedReceipts = { secret = true },
})
check(old.Applied[1].Id == "keep" and #old.Notices == 1 and (old :: any).ProcessedReceipts == nil, "ops migration keeps known fields only")
check(#AdminOperationRules.reconcileOps(nil).Applied == 0, "missing ops become empty")

local grant = dataInput("Item", "Grant", 1, 10)
local preview = AdminOperationRules.preview(profile(), grant, catalogs)
check(preview.Ok == true and preview.After == 35 and preview.Note == "조회 시점 기준 예상값", "preview is the lookup-time estimate")
local overflow = AdminOperationRules.preview(profile(), dataInput("Item", "Grant", 1, 90), catalogs)
check(overflow.Ok ~= true and overflow.Code == "Cap", "over cap rejects the whole change")
local short = AdminOperationRules.preview(profile(), dataInput("Item", "Revoke", 1, 30), catalogs)
check(short.Code == "Insufficient", "insufficient item rejects")
check(AdminOperationRules.preview(profile(), dataInput("Item", "Grant", 1, 0.5), catalogs).Ok ~= true, "fractional amount rejected")
check(AdminOperationRules.preview(profile(), dataInput("Item", "Grant", 99, 1), catalogs).Ok ~= true, "unknown item rejected")

local data = profile()
local op = {
	Id = "op-1",
	RequestId = "req-1",
	ActorUserId = 7,
	TargetUserId = 42,
	Kind = "Item",
	Direction = "Grant",
	SubjectId = 1,
	Amount = 10,
	PublicCode = "AdminGrant",
	PrivateReason = "복구",
	CreatedAt = 1,
	Status = "Processing",
}
local ok, code, detail = AdminOperationRules.apply(data, op, catalogs, 50)
check(ok and code == "Applied" and data.Items.Gold == 35 and data.Account.FreeOrb == 9, "item grant changes stored gold only")
local goldAfter = data.Items.Gold
ok, code = AdminOperationRules.apply(data, op, catalogs, 60)
check(ok and code == "AlreadyApplied" and data.Items.Gold == goldAfter, "same operation does not grant twice")
check(data.AdminOps.Notices[1].PublicCode == "AdminGrant" and data.AdminOps.Notices[1].Id == "op-1", "notice is stored with the grant")
check(AdminOperationRules.ackNotice(data, "other") == false and #data.AdminOps.Notices == 1, "another player's notice id is ignored")
check(AdminOperationRules.ackNotice(data, "op-1") == true and #data.AdminOps.Notices == 0, "own notice can be acknowledged")

local dup = profile()
local unitOp = {
	Id = "op-unit",
	RequestId = "req-u",
	ActorUserId = 7,
	TargetUserId = 42,
	Kind = "Unit",
	Direction = "Grant",
	SubjectId = 20001,
	Amount = 1,
	PublicCode = "EventRestore",
	PrivateReason = "중복",
	CreatedAt = 1,
	Status = "Processing",
}
local dupPreview = AdminOperationRules.preview(dup, dataInput("Unit", "Grant", 20001, 1), catalogs)
check(dupPreview.Converted == true and string.find(dupPreview.Note, "조각", 1, true) ~= nil, "owned unit preview explains fragment conversion")
ok = AdminOperationRules.apply(dup, unitOp, catalogs, 2)
check(ok and dup.Units.Unit_20001.RemainingFragments == 3 and dup.Units.Unit_20001.Level == 1, "duplicate unit becomes one fragment")

local fresh = profile()
fresh.Units = {}
fresh.Deck.UnitSlot1 = 0
local newUnit = {
	Id = "op-new",
	RequestId = "req-n",
	ActorUserId = 7,
	TargetUserId = 42,
	Kind = "Unit",
	Direction = "Grant",
	SubjectId = 20002,
	Amount = 1,
	PublicCode = "AdminGrant",
	PrivateReason = "지급",
	CreatedAt = 1,
	Status = "Processing",
}
ok = AdminOperationRules.apply(fresh, newUnit, catalogs, 3)
check(ok and fresh.Units.Unit_20002.Level == 1 and fresh.Deck.UnitSlot1 == 20002, "new unit is owned and equipped in an empty slot")

local revoke = profile()
revoke.Units.Unit_20002 = { Level = 4, TotalFragments = 9, RemainingFragments = 8 }
revoke.Deck.UnitSlot2 = 20002
revoke.Items.Gold = 25
local revokeOp = {
	Id = "op-rv",
	RequestId = "req-r",
	ActorUserId = 7,
	TargetUserId = 42,
	Kind = "Unit",
	Direction = "Revoke",
	SubjectId = 20002,
	Amount = 1,
	PublicCode = "Correction",
	PrivateReason = "회수",
	CreatedAt = 1,
	Status = "Processing",
}
ok = AdminOperationRules.apply(revoke, revokeOp, catalogs, 4)
check(ok and revoke.Units.Unit_20002 == nil and revoke.Deck.UnitSlot2 == 0, "revoke removes that unit and its deck slot")
check(revoke.Units.Unit_20001.RemainingFragments == 2 and revoke.Items.Gold == 25, "revoke leaves other units and items")
check(revoke.Account.FreeOrb == 9, "revoke does not touch free orbs")

local frag = profile()
local fragOp = {
	Id = "op-f",
	RequestId = "req-f",
	ActorUserId = 7,
	TargetUserId = 42,
	Kind = "Fragment",
	Direction = "Revoke",
	SubjectId = 20001,
	Amount = 2,
	PublicCode = "Correction",
	PrivateReason = "조각",
	CreatedAt = 1,
	Status = "Processing",
}
ok = AdminOperationRules.apply(frag, fragOp, catalogs, 5)
check(ok and frag.Units.Unit_20001.RemainingFragments == 0 and frag.Units.Unit_20001.TotalFragments == 4, "fragment revoke keeps cumulative total")
local tooMany = fragOp
tooMany = {
	Id = "op-f2",
	RequestId = "req-f2",
	ActorUserId = 7,
	TargetUserId = 42,
	Kind = "Fragment",
	Direction = "Revoke",
	SubjectId = 20001,
	Amount = 1,
	PublicCode = "Correction",
	PrivateReason = "조각",
	CreatedAt = 1,
	Status = "Processing",
}
local beforeFrag = frag.Units.Unit_20001.RemainingFragments
ok = AdminOperationRules.apply(frag, tooMany, catalogs, 6)
check(ok ~= true and frag.Units.Unit_20001.RemainingFragments == beforeFrag, "short fragment revoke changes nothing")

local copied = AdminOperationRules.copyGameplay(profile())
check(copied.Items.Gold == 25 and copied.Units.Unit_20001.RemainingFragments == 2, "gameplay fields are copied")
check(next(copied.Account.ProcessedReceipts) == nil and #copied.AdminOps.Applied == 0 and #copied.Shop.Notices == 0, "receipts and admin records are not copied")
check(copied.Account.FreeOrb == 9, "gameplay account fields remain")

local ids = 0
local queue = AdminOperationRules.newQueue({ ops = {}, reqs = {}, index = {} }, function()
	return 1_000
end, function()
	ids += 1
	return "id-" .. tostring(ids)
end)
local created, isNew, createCode = queue.begin(dataInput("Item", "Grant", 1, 1), catalogs)
check(isNew and createCode == "Created" and created.Status == "Pending", "grant starts pending")
local again, isNewAgain = queue.begin(dataInput("Item", "Grant", 1, 1), catalogs)
check(isNewAgain == false and again.Id == created.Id, "duplicate request returns the same operation")

local claimed, claimOk = queue.mutate(created.Id, function(current)
	return AdminOperationRules.claim(current, 1_000, "server-a", "token-a")
end)
check(claimOk and claimed.Status == "Processing", "first server claims")
local blocked, blockOk, blockCode = queue.mutate(created.Id, function(current)
	return AdminOperationRules.cancel(current, 1_010)
end)
check(blockOk == false and blockCode == "NotPending" and blocked.Status == "Processing", "cancel loses once claimed")
local stolen, stealOk = queue.mutate(created.Id, function(current)
	return AdminOperationRules.claim(current, 1_010, "server-b", "token-b")
end)
check(stealOk == false and stolen.LeaseToken == "token-a", "second server cannot claim a live lease")

local pendingQueue = AdminOperationRules.newQueue({ ops = {}, reqs = {}, index = {} }, function()
	return 2_000
end, function()
	return "pend"
end)
local pendingOp = pendingQueue.begin(dataInput("Item", "Revoke", 17, 1), catalogs)
local cancelled = pendingQueue.mutate(pendingOp.Id, function(current)
	return AdminOperationRules.cancel(current, 2_000)
end)
check(cancelled.Status == "Cancelled", "pending grant can be cancelled")
local recancelled, recancelOk = pendingQueue.mutate(pendingOp.Id, function(current)
	return AdminOperationRules.cancel(current, 2_100)
end)
check(recancelOk == false and recancelled.Status == "Cancelled", "cancelled stays cancelled")

local expired = claimed
expired.LeaseExpiresAt = 1
local recovered, recoverOp = AdminOperationRules.recover(expired, false, 100, "server-b", "token-b")
check(recovered == "Mutate" and recoverOp.LeaseToken == "token-b", "expired lease can be recovered")
local heldName, heldOp = AdminOperationRules.recover({
	Id = "u",
	RequestId = "r",
	ActorUserId = 1,
	TargetUserId = 2,
	Kind = "Item",
	Direction = "Grant",
	SubjectId = 1,
	Amount = 1,
	PublicCode = "AdminGrant",
	PrivateReason = "x",
	CreatedAt = 1,
	Status = "Uncertain",
}, false, 10, "s", "t")
check(heldName == "Hold" and heldOp.Status == "Uncertain", "uncertain without an applied id is not granted again")
local doneName = AdminOperationRules.recover(heldOp, true, 10, "s", "t")
check(doneName == "Complete", "applied id completes without another grant")

local ban, banCode = AdminOperationRules.normalizeBan({
	Kind = "Ban",
	ActorUserId = 7,
	TargetUserId = 42,
	Days = 7,
	DisplayReason = "운영 정책",
	PrivateReason = "내부",
}, { [7] = true }, "op-ban")
check(banCode == nil and ban.Duration == 7 * 86400 and ban.ApplyToUniverse == true and ban.ExcludeAltAccounts == true and ban.ApplyDeviceBlock == false, "ban options are fixed")
check(string.find(ban.PrivateReason, "op-ban", 1, true) ~= nil, "private reason keeps the operation id")
local selfBan, selfCode = AdminOperationRules.normalizeBan({
	Kind = "Ban",
	ActorUserId = 7,
	TargetUserId = 7,
	Days = 1,
	DisplayReason = "운영 정책",
	PrivateReason = "내부",
}, {}, "op")
check(selfBan == nil and selfCode == "Self", "self ban is rejected")
local adminBan, adminCode = AdminOperationRules.normalizeBan({
	Kind = "Ban",
	ActorUserId = 7,
	TargetUserId = 8,
	Days = 0,
	DisplayReason = "운영 정책",
	PrivateReason = "내부",
}, { [8] = true }, "op")
check(adminBan == nil and (adminCode == "AdminTarget" or adminCode == "BadDuration"), "admin target and zero duration are rejected")
local zeroBan, zeroCode = AdminOperationRules.normalizeBan({
	Kind = "Ban",
	ActorUserId = 7,
	TargetUserId = 42,
	Days = 0,
	DisplayReason = "운영 정책",
	PrivateReason = "내부",
}, {}, "op")
check(zeroBan == nil and zeroCode == "BadDuration", "duration zero is rejected")
local forever = AdminOperationRules.normalizeBan({
	Kind = "Ban",
	ActorUserId = 7,
	TargetUserId = 42,
	Days = -1,
	DisplayReason = "운영 정책",
	PrivateReason = "내부",
}, {}, "op")
check(forever.Duration == -1, "permanent ban uses duration -1")

local record = { Active = true, SourceUserId = 42, AdminUserId = 7, CopiedAt = 10, ExpiresAt = 500, PendingNonce = "once" }
local mode, nextRecord = AdminOperationRules.freshJoinDecision(record, "once", 20)
check(mode == "Test" and nextRecord.PendingNonce == nil, "matching teleport nonce opens the test profile")
local replay = AdminOperationRules.freshJoinDecision(nextRecord, "once", 21)
check(replay == "Real", "a used nonce does not open the test profile again")
local crashed = AdminOperationRules.freshJoinDecision(record, nil, 20)
check(crashed == "Real", "a normal join without a nonce returns to the real profile")
local ended = AdminOperationRules.freshJoinDecision(record, nil, 20)
check(ended == "Real", "empty nonce is not a test lookup")

local listed, total = queue.list(42, nil, nil, nil, 1, 1_000)
check(total >= 1 and listed[1].PrivateReason == "복구", "history keeps the private reason on the server record")
local pageRows, pageTotal = queue.list(42, nil, "Missing", nil, 1, 1_000)
check(#pageRows == 0 and pageTotal == 0, "unknown filter does not invent rows")

local stored = {}
local function updateStore(key: string, transform)
	local nextValue = transform(stored[key])
	stored[key] = nextValue
	return true, nextValue
end
local persistentIds = 0
local persistent = AdminOperationRules.newPersistent(updateStore, function()
	return 5_000
end, function()
	persistentIds += 1
	return "p-" .. tostring(persistentIds)
end)
local first = persistent.begin(dataInput("Item", "Grant", 1, 1), catalogs)
local second, secondNew = persistent.begin(dataInput("Item", "Grant", 1, 1), catalogs)
check(secondNew == false and second.Id == first.Id, "stored duplicate request stays one operation")
local claimedPersistent = persistent.mutate(42, first.Id, function(current)
	return AdminOperationRules.claim(current, 5_000, "lobby", "lease")
end)
local cancelPersistent, cancelPersistentOk = persistent.mutate(42, first.Id, function(current)
	return AdminOperationRules.cancel(current, 5_010)
end)
check(claimedPersistent.Status == "Processing" and cancelPersistentOk == false and cancelPersistent.Status == "Processing", "stored claim beats a later cancel")
check(AdminOperationRules.RECONCILE_SECONDS == 300, "reconcile poll is five minutes")

local disk = {}
local reads = 0
local writes = 0
local function readStore(key: string)
	reads += 1
	return true, disk[key]
end
local function writeStore(key: string, transform)
	writes += 1
	local nextValue = transform(disk[key])
	disk[key] = nextValue
	return true, nextValue
end
local watched = AdminOperationRules.newPersistent(writeStore, function()
	return 9_000
end, function()
	persistentIds += 1
	return "w-" .. tostring(persistentIds)
end, readStore)
local writesBefore = writes
local missing = watched.actionable(99, 9_000)
check(#missing == 0 and reads >= 1 and writes == writesBefore, "a player with no admin record is read without a write")
check(disk["u:99"] == nil, "a missing admin key is not created")
local storedInput = dataInput("Item", "Grant", 1, 1)
storedInput.RequestId = "req-watch"
local createdOp = watched.begin(storedInput, catalogs)
check(createdOp ~= nil and writes > writesBefore, "creating an operation still uses the atomic write")
local visible = watched.actionable(42, 9_000)
check(#visible == 1 and visible[1].Id == createdOp.Id, "a later read sees the stored operation without claiming it")

print(string.format("admin-operation-rules: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("admin-operation-rules failed")
end
