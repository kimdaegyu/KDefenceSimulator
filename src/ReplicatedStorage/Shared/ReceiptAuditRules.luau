--!strict
--[[
	ReceiptAuditRules
	역할: 결제 영수증의 처리·지급 저장·조회 이력 동기화를 분리해 판정합니다.
	      Roblox 서비스에 의존하지 않습니다. ProcessReceipt 등록과 PurchaseId 원장은 바꾸지 않습니다.

	저장:
	  상세는 영수증마다 한 키, 목록은 UserId 마다 한 인덱스입니다. 한 키에 전 유저 결제를 모으지 않습니다.
	  인덱스는 유저당 최신 200건입니다. 그보다 오래된 상세는 PurchaseId 조회로 찾습니다.
	  프로필 ReceiptOutbox 는 상세와 인덱스 저장이 확인된 뒤에만 지웁니다.
	  Account.ProcessedReceipts 의 boolean 은 지우지 않습니다. 개수 제한도 두지 않습니다.
	  동기화가 막히면 미전송 outbox 는 지우지 않고 32건부터 경고합니다.
	  이 기능 이전의 boolean 원장은 전수 백필하지 않습니다. 그 PurchaseId 가 다시 들어올 때만
	  '과거 처리 원장 있음 · 지급 상세 미수집'으로 남깁니다.

	시각:
	  FirstReceivedAt 은 이 서버가 영수증을 관측한 UTC 시각입니다. 결제 시각이 아닙니다.
	  SaveConfirmedAt 은 저장 호출이 성공한 뒤에만 기록합니다. 실패하면 시각을 만들지 않습니다.
	  디스크의 상세로 복구하면 RecoveryConfirmedAt 만 남기고 원래 저장 시각을 추정하지 않습니다.
]]

local ReceiptAuditRules = {}

ReceiptAuditRules.PAGE_DEFAULT = 20
ReceiptAuditRules.PAGE_MAX = 50
ReceiptAuditRules.INDEX_LIMIT = 200
ReceiptAuditRules.MAX_PURCHASE_ID = 80
ReceiptAuditRules.MAX_ERROR = 200
ReceiptAuditRules.OUTBOX_WARN = 32
ReceiptAuditRules.DATASTORE_KEY_LIMIT = 50

local HOLD_REASONS = {
	PlayerMissing = true,
	DataNotReady = true,
	TestProfile = true,
	UnknownProduct = true,
	InventoryCap = true,
	GrantRejected = true,
	SaveNotConfirmed = true,
	HandlerError = true,
}

local function copyGrants(grants: any): { any }
	local lines = {}
	if typeof(grants) ~= "table" then
		return lines
	end
	for _, entry in grants do
		if typeof(entry) == "table" then
			table.insert(lines, {
				Kind = entry.Kind,
				DataId = entry.DataId,
				EntitlementKey = entry.EntitlementKey,
				PassId = entry.PassId,
				NameSnapshot = entry.NameSnapshot,
				Amount = entry.Amount,
				Before = entry.Before,
				After = entry.After,
				Conversion = entry.Conversion,
			})
		end
	end
	return lines
end

local function grantsKey(grants: { any }): string
	local parts = {}
	for _, entry in grants do
		table.insert(parts, table.concat({
			tostring(entry.Kind),
			tostring(entry.DataId),
			tostring(entry.EntitlementKey),
			tostring(entry.PassId),
			tostring(entry.Amount),
			tostring(entry.Before),
			tostring(entry.After),
			tostring(entry.Conversion),
		}, ":"))
	end
	return table.concat(parts, "|")
end

function ReceiptAuditRules.sameGrants(left: any, right: any): boolean
	return grantsKey(copyGrants(left)) == grantsKey(copyGrants(right))
end

function ReceiptAuditRules.emptyOutbox(): { any }
	return {}
end

function ReceiptAuditRules.reconcileOutbox(value: any): { any }
	local result = {}
	if typeof(value) ~= "table" then
		return result
	end
	for _, entry in value do
		if typeof(entry) == "table" and typeof(entry.PurchaseId) == "string" and entry.PurchaseId ~= "" then
			table.insert(result, {
				PurchaseId = entry.PurchaseId,
				UserId = entry.UserId,
				ProductId = entry.ProductId,
				ProductKind = entry.ProductKind,
				ShopId = entry.ShopId,
				PassId = entry.PassId,
				ProductNameSnapshot = entry.ProductNameSnapshot,
				MappingVersion = entry.MappingVersion,
				CurrencySpent = entry.CurrencySpent,
				CurrencyType = entry.CurrencyType,
				ProductPurchaseChannel = entry.ProductPurchaseChannel,
				PlaceIdWherePurchased = entry.PlaceIdWherePurchased,
				ProcessingPlaceId = entry.ProcessingPlaceId,
				JobId = entry.JobId,
				FirstReceivedAt = entry.FirstReceivedAt,
				LastReceivedAt = entry.LastReceivedAt,
				AttemptCount = entry.AttemptCount or 1,
				LastAttemptId = entry.LastAttemptId,
				Grants = copyGrants(entry.Grants),
				Legacy = entry.Legacy == true,
				SaveState = entry.SaveState or "AwaitingConfirm",
				SaveConfirmedAt = entry.SaveConfirmedAt,
				RecoveryConfirmedAt = entry.RecoveryConfirmedAt,
				Evidence = entry.Evidence,
				ProcessingState = entry.ProcessingState or "Applied",
				LastErrorCode = entry.LastErrorCode,
				LastErrorMessage = entry.LastErrorMessage,
				AuditSyncState = entry.AuditSyncState or "Pending",
				LastSyncedAt = entry.LastSyncedAt,
				LastDecisionPrepared = entry.LastDecisionPrepared,
				DecisionPreparedAt = entry.DecisionPreparedAt,
			})
		end
	end
	return result
end

local function namedValue(value: any): string?
	if typeof(value) == "string" and value ~= "" then
		return value
	end
	if typeof(value) == "EnumItem" then
		local name = (value :: any).Name
		if typeof(name) == "string" and name ~= "" then
			return name
		end
	end
	return nil
end

function ReceiptAuditRules.validPurchaseId(value: any): string?
	if typeof(value) ~= "string" then
		value = if value ~= nil then tostring(value) else ""
	end
	if value == "" or #value > ReceiptAuditRules.MAX_PURCHASE_ID then
		return nil
	end
	if string.find(value, "%c") ~= nil then
		return nil
	end
	return value
end

function ReceiptAuditRules.readReceipt(raw: any): { [string]: any }?
	if typeof(raw) ~= "table" then
		return nil
	end
	local purchaseId = ReceiptAuditRules.validPurchaseId(raw.PurchaseId)
	local userId = raw.PlayerId
	local productId = raw.ProductId
	if purchaseId == nil or typeof(userId) ~= "number" or typeof(productId) ~= "number" then
		return nil
	end
	local spent = raw.CurrencySpent
	local placeId = raw.PlaceIdWherePurchased
	return {
		PurchaseId = purchaseId,
		UserId = userId,
		ProductId = productId,
		CurrencySpent = if typeof(spent) == "number" then spent else nil,
		CurrencyType = namedValue(raw.CurrencyType),
		ProductPurchaseChannel = namedValue(raw.ProductPurchaseChannel),
		PlaceIdWherePurchased = if typeof(placeId) == "number" then placeId else nil,
	}
end

function ReceiptAuditRules.detailKey(purchaseId: string): string
	local plain = "p:" .. purchaseId
	if #plain <= ReceiptAuditRules.DATASTORE_KEY_LIMIT then
		return plain
	end
	local hash = 2166136261
	for index = 1, #purchaseId do
		hash = bit32.bxor(hash, string.byte(purchaseId, index))
		hash = bit32.band(hash * 16777619, 0xFFFFFFFF)
	end
	return string.format("h:%08x", hash)
end

function ReceiptAuditRules.clampPage(value: any): number
	local size = if typeof(value) == "number" then math.floor(value) else ReceiptAuditRules.PAGE_DEFAULT
	if size < 1 then
		size = ReceiptAuditRules.PAGE_DEFAULT
	end
	return math.min(size, ReceiptAuditRules.PAGE_MAX)
end

local function findOutbox(profile: any, purchaseId: string): any
	local account = profile.Account
	if account == nil or typeof(account.ReceiptOutbox) ~= "table" then
		return nil
	end
	for _, entry in account.ReceiptOutbox do
		if entry.PurchaseId == purchaseId then
			return entry
		end
	end
	return nil
end

local function ensureOutbox(profile: any): { any }
	if profile.Account.ReceiptOutbox == nil then
		profile.Account.ReceiptOutbox = {}
	end
	return profile.Account.ReceiptOutbox
end

local function clipError(value: any): string?
	if typeof(value) ~= "string" or value == "" then
		return nil
	end
	if #value > ReceiptAuditRules.MAX_ERROR then
		return string.sub(value, 1, ReceiptAuditRules.MAX_ERROR)
	end
	return value
end

function ReceiptAuditRules.hold(meta: { [string]: any }, reason: string, now: number, attemptId: string, message: any): { [string]: any }
	local code = if HOLD_REASONS[reason] == true then reason else "GrantRejected"
	return {
		PurchaseId = meta.PurchaseId,
		UserId = meta.UserId,
		ProductId = meta.ProductId,
		CurrencySpent = meta.CurrencySpent,
		CurrencyType = meta.CurrencyType,
		ProductPurchaseChannel = meta.ProductPurchaseChannel,
		PlaceIdWherePurchased = meta.PlaceIdWherePurchased,
		FirstReceivedAt = now,
		LastReceivedAt = now,
		AttemptCount = 1,
		LastAttemptId = attemptId,
		Grants = {},
		Legacy = false,
		SaveState = "NotApplied",
		ProcessingState = "Held",
		LastErrorCode = code,
		LastErrorMessage = clipError(message),
		AuditSyncState = "Pending",
		LastDecisionPrepared = "NotProcessedYet",
		DecisionPreparedAt = now,
	}
end

function ReceiptAuditRules.stageApplied(profile: any, meta: { [string]: any }, product: { [string]: any }, grants: any, now: number, attemptId: string): { [string]: any }
	local existing = findOutbox(profile, meta.PurchaseId)
	if existing ~= nil then
		if existing.LastAttemptId ~= attemptId then
			existing.AttemptCount = (existing.AttemptCount or 1) + 1
			existing.LastAttemptId = attemptId
		end
		existing.LastReceivedAt = now
		if existing.CurrencySpent == nil then
			existing.CurrencySpent = meta.CurrencySpent
		end
		if existing.SaveState ~= "Confirmed" and existing.SaveState ~= "Legacy" then
			existing.ProcessingState = "Applied"
		end
		return existing
	end
	local entry = {
		PurchaseId = meta.PurchaseId,
		UserId = meta.UserId,
		ProductId = meta.ProductId,
		ProductKind = product.Kind,
		ShopId = product.ShopId,
		PassId = product.PassId,
		ProductNameSnapshot = product.Name,
		MappingVersion = product.MappingVersion,
		CurrencySpent = meta.CurrencySpent,
		CurrencyType = meta.CurrencyType,
		ProductPurchaseChannel = meta.ProductPurchaseChannel,
		PlaceIdWherePurchased = meta.PlaceIdWherePurchased,
		ProcessingPlaceId = product.ProcessingPlaceId,
		JobId = product.JobId,
		FirstReceivedAt = now,
		LastReceivedAt = now,
		AttemptCount = 1,
		LastAttemptId = attemptId,
		Grants = copyGrants(grants),
		Legacy = false,
		SaveState = "AwaitingConfirm",
		ProcessingState = "Applied",
		AuditSyncState = "Pending",
	}
	local outbox = ensureOutbox(profile)
	table.insert(outbox, entry)
	return entry
end

function ReceiptAuditRules.noteDuplicate(profile: any, meta: { [string]: any }, now: number, attemptId: string): { [string]: any }?
	local existing = findOutbox(profile, meta.PurchaseId)
	if existing ~= nil then
		if existing.LastAttemptId ~= attemptId then
			existing.AttemptCount = (existing.AttemptCount or 1) + 1
			existing.LastAttemptId = attemptId
		end
		existing.LastReceivedAt = now
		existing.ProcessingState = "Duplicate"
		if existing.CurrencySpent == nil and meta.CurrencySpent ~= nil then
			existing.CurrencySpent = meta.CurrencySpent
		end
		if existing.CurrencyType == nil and meta.CurrencyType ~= nil then
			existing.CurrencyType = meta.CurrencyType
		end
		return existing
	end
	local ledger = profile.Account.ProcessedReceipts
	if typeof(ledger) ~= "table" or ledger[meta.PurchaseId] ~= true then
		return nil
	end
	local entry = {
		PurchaseId = meta.PurchaseId,
		UserId = meta.UserId,
		ProductId = meta.ProductId,
		CurrencySpent = meta.CurrencySpent,
		CurrencyType = meta.CurrencyType,
		ProductPurchaseChannel = meta.ProductPurchaseChannel,
		PlaceIdWherePurchased = meta.PlaceIdWherePurchased,
		FirstReceivedAt = now,
		LastReceivedAt = now,
		AttemptCount = 1,
		LastAttemptId = attemptId,
		Grants = {},
		Legacy = true,
		SaveState = "Legacy",
		Evidence = "LegacyLedger",
		ProcessingState = "Duplicate",
		AuditSyncState = "Pending",
	}
	table.insert(ensureOutbox(profile), entry)
	return entry
end

function ReceiptAuditRules.markSaveObserved(profile: any, purchaseId: string, now: number)
	local entry = findOutbox(profile, purchaseId)
	if entry == nil or entry.SaveState == "Legacy" then
		return
	end
	if entry.SaveState == "Confirmed" and typeof(entry.SaveConfirmedAt) == "number" then
		return
	end
	entry.SaveState = "Confirmed"
	entry.SaveConfirmedAt = now
	entry.Evidence = "SaveObserved"
	entry.LastErrorCode = nil
	entry.LastDecisionPrepared = "PurchaseGranted"
	entry.DecisionPreparedAt = now
end

function ReceiptAuditRules.markSaveUncertain(profile: any, purchaseId: string, now: number)
	local entry = findOutbox(profile, purchaseId)
	if entry == nil or entry.SaveState == "Confirmed" or entry.SaveState == "Legacy" then
		return
	end
	entry.SaveState = "Uncertain"
	entry.LastErrorCode = "SaveNotConfirmed"
	entry.LastDecisionPrepared = "NotProcessedYet"
	entry.DecisionPreparedAt = now
end

function ReceiptAuditRules.decision(saved: boolean): string
	return if saved then "PurchaseGranted" else "NotProcessedYet"
end

function ReceiptAuditRules.recoverEntry(entry: any, now: number): boolean
	if typeof(entry) ~= "table" or entry.Legacy == true then
		return false
	end
	if entry.SaveState == "Confirmed" and entry.Evidence == "SaveObserved" then
		return false
	end
	if #copyGrants(entry.Grants) == 0 then
		return false
	end
	if entry.SaveState ~= "AwaitingConfirm" and entry.SaveState ~= "Uncertain" and entry.SaveState ~= "Confirmed" then
		return false
	end
	entry.SaveState = "Confirmed"
	entry.Evidence = "PermanentProfile"
	if typeof(entry.RecoveryConfirmedAt) ~= "number" then
		entry.RecoveryConfirmedAt = now
	end
	return true
end

function ReceiptAuditRules.outboxWarning(profile: any): boolean
	local outbox = if profile.Account ~= nil then profile.Account.ReceiptOutbox else nil
	return typeof(outbox) == "table" and #outbox >= ReceiptAuditRules.OUTBOX_WARN
end

function ReceiptAuditRules.mergeDetail(existing: any, incoming: any): ({ [string]: any }, string?)
	if typeof(incoming) ~= "table" then
		return existing, "Empty"
	end
	if typeof(existing) ~= "table" then
		return incoming, nil
	end
	if existing.PurchaseId ~= incoming.PurchaseId then
		return existing, "Collision"
	end
	local warning = nil
	local grants = copyGrants(existing.Grants)
	if #grants == 0 then
		grants = copyGrants(incoming.Grants)
	elseif not ReceiptAuditRules.sameGrants(existing.Grants, incoming.Grants) and #copyGrants(incoming.Grants) > 0 then
		warning = "Mismatch"
	end
	local saveState = existing.SaveState
	local saveAt = existing.SaveConfirmedAt
	local evidence = existing.Evidence
	if saveState ~= "Confirmed" and saveState ~= "Legacy" then
		saveState = incoming.SaveState or saveState
		saveAt = incoming.SaveConfirmedAt or saveAt
		evidence = incoming.Evidence or evidence
	end
	local attempts = existing.AttemptCount or 1
	if incoming.LastAttemptId ~= existing.LastAttemptId and typeof(incoming.AttemptCount) == "number" then
		attempts = math.max(attempts, incoming.AttemptCount)
	end
	local merged = {
		PurchaseId = existing.PurchaseId,
		UserId = existing.UserId or incoming.UserId,
		ProductId = existing.ProductId or incoming.ProductId,
		ProductKind = existing.ProductKind or incoming.ProductKind,
		ShopId = existing.ShopId or incoming.ShopId,
		PassId = existing.PassId or incoming.PassId,
		ProductNameSnapshot = existing.ProductNameSnapshot or incoming.ProductNameSnapshot,
		MappingVersion = existing.MappingVersion or incoming.MappingVersion,
		CurrencySpent = if existing.CurrencySpent ~= nil then existing.CurrencySpent else incoming.CurrencySpent,
		CurrencyType = existing.CurrencyType or incoming.CurrencyType,
		ProductPurchaseChannel = existing.ProductPurchaseChannel or incoming.ProductPurchaseChannel,
		PlaceIdWherePurchased = existing.PlaceIdWherePurchased or incoming.PlaceIdWherePurchased,
		ProcessingPlaceId = existing.ProcessingPlaceId or incoming.ProcessingPlaceId,
		JobId = existing.JobId or incoming.JobId,
		FirstReceivedAt = existing.FirstReceivedAt or incoming.FirstReceivedAt,
		LastReceivedAt = incoming.LastReceivedAt or existing.LastReceivedAt,
		AttemptCount = attempts,
		LastAttemptId = if incoming.LastAttemptId ~= existing.LastAttemptId then incoming.LastAttemptId else existing.LastAttemptId,
		Grants = grants,
		Legacy = existing.Legacy == true or (incoming.Legacy == true and #grants == 0),
		SaveState = saveState,
		SaveConfirmedAt = saveAt,
		RecoveryConfirmedAt = existing.RecoveryConfirmedAt or incoming.RecoveryConfirmedAt,
		Evidence = evidence,
		ProcessingState = if existing.SaveState == "Confirmed" then existing.ProcessingState else (incoming.ProcessingState or existing.ProcessingState),
		LastErrorCode = incoming.LastErrorCode or existing.LastErrorCode,
		LastErrorMessage = incoming.LastErrorMessage or existing.LastErrorMessage,
		AuditSyncState = incoming.AuditSyncState or existing.AuditSyncState,
		LastSyncedAt = incoming.LastSyncedAt or existing.LastSyncedAt,
		LastDecisionPrepared = incoming.LastDecisionPrepared or existing.LastDecisionPrepared,
		DecisionPreparedAt = incoming.DecisionPreparedAt or existing.DecisionPreparedAt,
	}
	if existing.SaveState == "Confirmed" then
		merged.SaveState = "Confirmed"
		merged.SaveConfirmedAt = existing.SaveConfirmedAt
		merged.Evidence = existing.Evidence or evidence
		merged.ProcessingState = existing.ProcessingState
	end
	return merged, warning
end

function ReceiptAuditRules.indexUpsert(index: any, row: { [string]: any }): { any }
	local rows = {}
	if typeof(index) == "table" and typeof(index.Rows) == "table" then
		for _, existing in index.Rows do
			if existing.PurchaseId ~= row.PurchaseId then
				table.insert(rows, existing)
			end
		end
	end
	table.insert(rows, {
		PurchaseId = row.PurchaseId,
		FirstReceivedAt = row.FirstReceivedAt,
		SaveState = row.SaveState,
		ProductId = row.ProductId,
		ProductNameSnapshot = row.ProductNameSnapshot,
		CurrencySpent = row.CurrencySpent,
		GrantSummary = ReceiptAuditRules.grantSummary(row.Grants, row.Legacy == true),
		Legacy = row.Legacy == true,
		AuditSyncState = row.AuditSyncState,
	})
	table.sort(rows, function(left, right)
		if left.FirstReceivedAt ~= right.FirstReceivedAt then
			return left.FirstReceivedAt > right.FirstReceivedAt
		end
		return left.PurchaseId < right.PurchaseId
	end)
	while #rows > ReceiptAuditRules.INDEX_LIMIT do
		table.remove(rows)
	end
	return { Rows = rows }
end

function ReceiptAuditRules.grantSummary(grants: any, legacy: boolean): string
	if legacy then
		return "과거 처리 원장 있음 · 지급 상세 미수집"
	end
	local lines = copyGrants(grants)
	if #lines == 0 then
		return "지급 상세 없음"
	end
	local parts = {}
	for _, entry in lines do
		local label = tostring(entry.Kind)
		if entry.Amount ~= nil then
			label ..= " " .. tostring(entry.Amount)
		elseif entry.After ~= nil then
			label ..= " " .. tostring(entry.Before) .. "→" .. tostring(entry.After)
		end
		table.insert(parts, label)
	end
	return table.concat(parts, ", ")
end

local function passesFilter(row: any, filter: { [string]: any }): boolean
	if filter.From ~= nil and (typeof(row.FirstReceivedAt) ~= "number" or row.FirstReceivedAt < filter.From) then
		return false
	end
	if filter.To ~= nil and (typeof(row.FirstReceivedAt) ~= "number" or row.FirstReceivedAt > filter.To) then
		return false
	end
	if filter.SaveState ~= nil and filter.SaveState ~= "All" and row.SaveState ~= filter.SaveState then
		return false
	end
	return true
end

local function afterCursor(row: any, cursor: { [string]: any }?): boolean
	if cursor == nil then
		return true
	end
	if row.FirstReceivedAt < cursor.At then
		return true
	end
	if row.FirstReceivedAt == cursor.At and row.PurchaseId > cursor.PurchaseId then
		return true
	end
	return false
end

function ReceiptAuditRules.query(index: any, filter: { [string]: any }, cursor: { [string]: any }?, pageSize: any): ({ any }, { [string]: any }?)
	local size = ReceiptAuditRules.clampPage(pageSize)
	local source = if typeof(index) == "table" and typeof(index.Rows) == "table" then index.Rows else {}
	local rows = {}
	for _, row in source do
		if passesFilter(row, filter) and afterCursor(row, cursor) then
			table.insert(rows, row)
		end
	end
	table.sort(rows, function(left, right)
		if left.FirstReceivedAt ~= right.FirstReceivedAt then
			return left.FirstReceivedAt > right.FirstReceivedAt
		end
		return left.PurchaseId < right.PurchaseId
	end)
	local page = {}
	for indexNumber = 1, math.min(size, #rows) do
		table.insert(page, rows[indexNumber])
	end
	local nextCursor = nil
	if #rows > size and page[#page] ~= nil then
		local last = page[#page]
		nextCursor = { At = last.FirstReceivedAt, PurchaseId = last.PurchaseId }
	end
	return page, nextCursor
end

function ReceiptAuditRules.lookup(record: any, requestedUserId: number?): { [string]: any }
	if typeof(record) ~= "table" then
		return { Found = false }
	end
	local mismatch = requestedUserId ~= nil and record.UserId ~= requestedUserId
	return { Found = true, Mismatch = mismatch, Record = record }
end

function ReceiptAuditRules.saveMessage(entry: any): string
	if typeof(entry) ~= "table" then
		return "확인 불가"
	end
	if entry.Legacy == true or entry.SaveState == "Legacy" then
		return "과거 처리 원장 있음 · 지급 상세 미수집"
	end
	if entry.Evidence == "PermanentProfile" and typeof(entry.SaveConfirmedAt) ~= "number" then
		return "영구 데이터에서 확인"
	end
	if entry.SaveState == "AwaitingConfirm" then
		return "아직 저장 완료가 확인되지 않았습니다"
	end
	if entry.SaveState == "Uncertain" then
		return "저장 결과 확인 필요"
	end
	if entry.SaveState == "Confirmed" then
		return "저장 확인 완료"
	end
	return "확인 불가"
end

function ReceiptAuditRules.syncMessage(entry: any): string
	if typeof(entry) ~= "table" then
		return "확인 불가"
	end
	if entry.AuditSyncState == "Synced" then
		return "동기화 완료"
	end
	return "조회 이력 동기화가 지연되고 있습니다"
end

function ReceiptAuditRules.dropSynced(profile: any, purchaseId: string): boolean
	local outbox = if profile.Account ~= nil then profile.Account.ReceiptOutbox else nil
	if typeof(outbox) ~= "table" then
		return false
	end
	for index, entry in outbox do
		if entry.PurchaseId == purchaseId and entry.AuditSyncState == "Synced" then
			table.remove(outbox, index)
			return true
		end
	end
	return false
end

function ReceiptAuditRules.markSynced(entry: any, now: number)
	entry.AuditSyncState = "Synced"
	entry.LastSyncedAt = now
end

function ReceiptAuditRules.markSyncRetry(entry: any)
	if entry.AuditSyncState ~= "Synced" then
		entry.AuditSyncState = "Retry"
	end
end

return ReceiptAuditRules
