-- Receipt audit rules. Concatenated after ReceiptAuditRules.luau.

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

local function profile()
	return { Account = { ProcessedReceipts = {}, ReceiptOutbox = {} } }
end

local function meta(id: string)
	return ReceiptAuditRules.readReceipt({
		PurchaseId = id,
		PlayerId = 42,
		ProductId = 100,
		CurrencySpent = 25,
		CurrencyType = "Robux",
		PlaceIdWherePurchased = 7,
	})
end

local function shopProduct(name: string)
	return { Kind = "Shop", ShopId = 3, Name = name, MappingVersion = "reward:9" }
end

local itemGrant = {
	{ Kind = "Item", DataId = 1, NameSnapshot = "Gold", Amount = 100, Before = 0, After = 100 },
}
local unitGrant = {
	{ Kind = "Unit", DataId = 20001, NameSnapshot = "Ghost", Amount = 1, Before = 0, After = 1 },
}
local shardGrant = {
	{ Kind = "UnitShard", DataId = 20001, NameSnapshot = "Ghost", Amount = 1, Before = 2, After = 3, Conversion = "DuplicateUnit" },
}
local bundle = {
	itemGrant[1],
	unitGrant[1],
}
local entitlement = {
	{ Kind = "Entitlement", EntitlementKey = "PassPremium", PassId = 4, DataId = 4, Before = false, After = true },
}

local data = profile()
local receipt = meta("P-1")
data.Account.ProcessedReceipts["P-1"] = true
local staged = ReceiptAuditRules.stageApplied(data, receipt, shopProduct("Gold Pack"), itemGrant, 1_000, "attempt-1")
check(staged.SaveState == "AwaitingConfirm" and staged.SaveConfirmedAt == nil, "grant waits for save confirmation")
check(ReceiptAuditRules.decision(false) == "NotProcessedYet", "failed save is not granted")
ReceiptAuditRules.markSaveUncertain(data, "P-1", 1_100)
check(staged.SaveState == "Uncertain" and staged.SaveConfirmedAt == nil, "uncertain save does not invent a confirmation time")
check(ReceiptAuditRules.decision(true) == "PurchaseGranted", "observed save can be granted")
ReceiptAuditRules.markSaveObserved(data, "P-1", 1_200)
check(staged.SaveConfirmedAt == 1_200 and staged.Evidence == "SaveObserved", "confirmation time is the observed save time")
local renamed = shopProduct("Gold Pack Renamed")
ReceiptAuditRules.noteDuplicate(data, receipt, 1_300, "attempt-2")
check(staged.ProductNameSnapshot == "Gold Pack" and staged.AttemptCount == 2, "later catalog name does not rewrite the snapshot")
check(ReceiptAuditRules.sameGrants(staged.Grants, itemGrant), "duplicate callback does not change grants")
ReceiptAuditRules.markSaveObserved(data, "P-1", 9_999)
check(staged.SaveConfirmedAt == 1_200 and staged.SaveState == "Confirmed", "a later callback does not regress the confirmed save")

local fresh = profile()
fresh.Account.ProcessedReceipts["P-unit"] = true
ReceiptAuditRules.stageApplied(fresh, meta("P-unit"), shopProduct("Unit"), unitGrant, 2_000, "u1")
fresh.Account.ProcessedReceipts["P-shard"] = true
ReceiptAuditRules.stageApplied(fresh, meta("P-shard"), shopProduct("Unit"), shardGrant, 2_100, "s1")
fresh.Account.ProcessedReceipts["P-bundle"] = true
ReceiptAuditRules.stageApplied(fresh, meta("P-bundle"), shopProduct("Bundle"), bundle, 2_200, "b1")
fresh.Account.ProcessedReceipts["P-pass"] = true
ReceiptAuditRules.stageApplied(fresh, meta("P-pass"), { Kind = "Pass", PassId = 4, Name = "Pass 4", MappingVersion = "pass-premium" }, entitlement, 2_300, "e1")
check(fresh.Account.ReceiptOutbox[1].Grants[1].Kind == "Unit", "new unit grant is recorded")
check(fresh.Account.ReceiptOutbox[2].Grants[1].Conversion == "DuplicateUnit", "duplicate unit records the shard conversion")
check(#fresh.Account.ReceiptOutbox[3].Grants == 2, "multiple grants stay on one receipt")
check(fresh.Account.ReceiptOutbox[4].Grants[1].Kind == "Entitlement" and fresh.Account.ReceiptOutbox[4].Grants[1].After == true, "pass premium records the entitlement only")

local details = {}
local indexes = {}
local function publish(entry: any, failIndex: boolean): (boolean, number)
	local before = entry.AttemptCount
	local merged = ReceiptAuditRules.mergeDetail(details[entry.PurchaseId], entry)
	details[entry.PurchaseId] = merged
	if failIndex then
		return false, before
	end
	indexes[entry.UserId] = ReceiptAuditRules.indexUpsert(indexes[entry.UserId], merged)
	local again = ReceiptAuditRules.mergeDetail(details[entry.PurchaseId], entry)
	details[entry.PurchaseId] = again
	return true, before
end
local savedEntry = data.Account.ReceiptOutbox[1]
local okPublish, attemptsBefore = publish(savedEntry, true)
check(okPublish == false and details["P-1"] ~= nil and indexes[42] == nil, "detail can exist when the index write fails")
check(ReceiptAuditRules.lookup(details["P-1"], nil).Found == true, "purchase id lookup finds the detail without the index")
local retryOk, attemptsAfter = publish(savedEntry, false)
check(retryOk == true and attemptsAfter == attemptsBefore and details["P-1"].AttemptCount == 2, "audit retry does not add an attempt")
local listed = ReceiptAuditRules.query(indexes[42], { SaveState = "All" }, nil, 20)
check(#listed == 1 and listed[1].PurchaseId == "P-1", "index retry makes the receipt listable")

local sameTime = { Rows = {} }
for index = 1, 3 do
	sameTime = ReceiptAuditRules.indexUpsert(sameTime, {
		PurchaseId = "S-" .. tostring(index),
		FirstReceivedAt = 5_000,
		SaveState = "Confirmed",
		ProductId = index,
		Grants = itemGrant,
	})
end
local firstPage, cursor = ReceiptAuditRules.query(sameTime, {}, nil, 2)
local secondPage = ReceiptAuditRules.query(sameTime, {}, cursor, 2)
check(#firstPage == 2 and #secondPage == 1, "stable cursor does not skip or repeat a tied timestamp")
local seen = {}
for _, row in firstPage do
	seen[row.PurchaseId] = true
end
check(seen[secondPage[1].PurchaseId] ~= true, "the next page is a different receipt")

local mismatch = ReceiptAuditRules.lookup(details["P-1"], 99)
check(mismatch.Found == true and mismatch.Mismatch == true and mismatch.Record.UserId == 42, "a different user id is reported, not hidden")
local emptyPage = ReceiptAuditRules.query({ Rows = {} }, { SaveState = "Confirmed" }, nil, 20)
check(#emptyPage == 0, "an empty index is an empty page, not an error")
check(ReceiptAuditRules.validPurchaseId(string.rep("a", 81)) == nil, "overlong purchase ids are rejected")
check(ReceiptAuditRules.clampPage(500) == 50 and ReceiptAuditRules.clampPage(nil) == 20, "page size is clamped")

local legacy = profile()
legacy.Account.ProcessedReceipts["OLD"] = true
local legacyEntry = ReceiptAuditRules.noteDuplicate(legacy, meta("OLD"), 8_000, "old-1")
check(legacyEntry.Legacy == true and #legacyEntry.Grants == 0 and legacyEntry.SaveConfirmedAt == nil, "old boolean ledger does not invent grants or a save time")
check(legacy.Account.ProcessedReceipts["OLD"] == true, "legacy handling keeps the dedupe ledger")
check(ReceiptAuditRules.saveMessage(legacyEntry) == "과거 처리 원장 있음 · 지급 상세 미수집", "legacy copy explains the missing detail")

local held = ReceiptAuditRules.hold(meta("HOLD"), "TestProfile", 4_000, "h1", nil)
check(held.LastErrorCode == "TestProfile" and held.SaveState == "NotApplied" and #held.Grants == 0, "test profile hold has no grant")
local missing = ReceiptAuditRules.hold(meta("MISS"), "PlayerMissing", 4_100, "h2", nil)
local notReady = ReceiptAuditRules.hold(meta("DATA"), "DataNotReady", 4_200, "h3", nil)
local unknown = ReceiptAuditRules.hold(meta("UNK"), "UnknownProduct", 4_300, "h4", nil)
local capped = ReceiptAuditRules.hold(meta("CAP"), "InventoryCap", 4_400, "h5", nil)
local handler = ReceiptAuditRules.hold(meta("ERR"), "HandlerError", 4_500, "h6", "boom")
check(missing.LastErrorCode == "PlayerMissing" and notReady.LastErrorCode == "DataNotReady", "missing player and unloaded data keep their reasons")
check(unknown.LastErrorCode == "UnknownProduct" and capped.LastErrorCode == "InventoryCap" and handler.LastErrorCode == "HandlerError", "unknown product, cap, and handler errors stay distinct")

local recovered = {
	PurchaseId = "REC",
	SaveState = "AwaitingConfirm",
	Grants = itemGrant,
	AuditSyncState = "Pending",
	AttemptCount = 1,
	LastAttemptId = "r1",
}
local emptyUncertain = { PurchaseId = "U", SaveState = "Uncertain", Grants = {} }
check(ReceiptAuditRules.recoverEntry(emptyUncertain, 6_000) == false and emptyUncertain.SaveConfirmedAt == nil, "an uncertain row without grants is not treated as saved")
local missingPrice = ReceiptAuditRules.readReceipt({ PurchaseId = "NOPRICE", PlayerId = 1, ProductId = 2 })
check(missingPrice ~= nil and missingPrice.CurrencySpent == nil and missingPrice.CurrencyType == nil, "a receipt without a price does not invent one")
check(ReceiptAuditRules.recoverEntry(recovered, 6_000) == true, "a saved profile entry can be recovered")
check(recovered.Evidence == "PermanentProfile" and recovered.SaveConfirmedAt == nil and recovered.RecoveryConfirmedAt == 6_000, "recovery does not invent the original save time")
check(ReceiptAuditRules.saveMessage(recovered) == "영구 데이터에서 확인", "recovered evidence is labeled")
check(ReceiptAuditRules.saveMessage(staged) == "저장 확인 완료", "confirmed save has its own label")
staged.AuditSyncState = "Retry"
check(ReceiptAuditRules.syncMessage(staged) == "조회 이력 동기화가 지연되고 있습니다", "sync delay is separate from save confirmation")

ReceiptAuditRules.markSynced(staged, 1_400)
check(ReceiptAuditRules.dropSynced(data, "P-1") == true and data.Account.ProcessedReceipts["P-1"] == true, "synced detail leaves the outbox and keeps the ledger")

print(string.format("receipt-audit-rules: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("receipt-audit-rules failed")
end
