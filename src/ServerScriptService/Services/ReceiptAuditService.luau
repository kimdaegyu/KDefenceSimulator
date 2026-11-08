--!strict
--[[
	ReceiptAuditService (Server)
	역할: 영수증 조회 상세와 UserId 인덱스를 저장하고, 프로필 outbox 를 멱등하게 맞춥니다.
	      상세 저장과 인덱스 저장은 따로 실패할 수 있습니다. 둘 다 확인되기 전에는 outbox 를 지우지 않습니다.
	      저장 확인 시각은 프로필 저장이 성공한 뒤에서만 기록합니다.
]]

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local ReceiptAuditRules = require(Shared:WaitForChild("ReceiptAuditRules"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local ReceiptAuditService = {}

local started = false
local store: any = nil

local function auditStore(): any
	if store == nil then
		store = DataStoreService:GetDataStore(Constants.AdminData.ReceiptAuditStoreName)
	end
	return store
end

local function updateKey(key: string, transform: (any) -> any): (boolean, any)
	local saved = nil
	local ok, err = pcall(function()
		saved = auditStore():UpdateAsync(key, function(current)
			return transform(current)
		end)
	end)
	if not ok then
		warn(`[ReceiptAudit] 저장 실패 key={key} {err}`)
		return false, nil
	end
	return true, saved
end

function ReceiptAuditService.readDetail(purchaseId: string): (any, boolean)
	local record = nil
	local ok, err = pcall(function()
		record = auditStore():GetAsync(ReceiptAuditRules.detailKey(purchaseId))
	end)
	if not ok then
		warn(`[ReceiptAudit] 상세 조회 실패 {err}`)
		return nil, false
	end
	return record, true
end

function ReceiptAuditService.readIndex(userId: number): (any, boolean)
	local record = nil
	local ok, err = pcall(function()
		record = auditStore():GetAsync("u:" .. tostring(userId))
	end)
	if not ok then
		warn(`[ReceiptAudit] 목록 조회 실패 {err}`)
		return nil, false
	end
	return record, true
end

local function writeRecord(entry: any, now: number): (boolean, string?)
	local warning = nil
	local detailOk, saved = updateKey(ReceiptAuditRules.detailKey(entry.PurchaseId), function(current)
		local merged, mergeWarning = ReceiptAuditRules.mergeDetail(current, entry)
		warning = mergeWarning
		return merged
	end)
	if not detailOk then
		return false, warning
	end
	if warning == "Collision" then
		warn(`[ReceiptAudit] PurchaseId 키 충돌 {entry.PurchaseId}`)
		return false, warning
	end
	if warning == "Mismatch" then
		warn(`[ReceiptAudit] 저장된 지급 상세와 달라 기존 상세를 유지합니다. {entry.PurchaseId}`)
	end
	local indexRow = if typeof(saved) == "table" then saved else entry
	local indexOk = updateKey("u:" .. tostring(entry.UserId), function(current)
		return ReceiptAuditRules.indexUpsert(current, indexRow)
	end)
	if not indexOk then
		return false, warning
	end
	ReceiptAuditRules.markSynced(entry, now)
	local syncedOk = updateKey(ReceiptAuditRules.detailKey(entry.PurchaseId), function(current)
		local merged = ReceiptAuditRules.mergeDetail(current, entry)
		return merged
	end)
	if not syncedOk then
		return false, warning
	end
	return true, warning
end

function ReceiptAuditService.observeHold(raw: any, reason: string, message: any)
	local meta = ReceiptAuditRules.readReceipt(raw)
	if meta == nil then
		return
	end
	local entry = ReceiptAuditRules.hold(meta, reason, os.time(), HttpService:GenerateGUID(false), message)
	local ok = writeRecord(entry, os.time())
	if not ok then
		warn(`[ReceiptAudit] 보류 사유를 남기지 못했습니다. {reason} {meta.PurchaseId}`)
	end
end

function ReceiptAuditService.flushPlayer(player: Player, recoverFromDisk: boolean?)
	if PlayerDataService.isTestProfile(player) then
		return
	end
	local data = PlayerDataService.get(player)
	if data == nil or typeof(data.Account.ReceiptOutbox) ~= "table" then
		return
	end
	local pending = ReceiptAuditRules.reconcileOutbox(data.Account.ReceiptOutbox)
	for _, entry in pending do
		local now = os.time()
		-- 세션 중 AwaitingConfirm/Uncertain 은 저장 확인 전입니다. 디스크에서 다시 읽힌 항목만 복구합니다.
		if entry.SaveState == "AwaitingConfirm" or entry.SaveState == "Uncertain" then
			if recoverFromDisk ~= true or not ReceiptAuditRules.recoverEntry(entry, now) then
				continue
			end
		end
		local ok = writeRecord(entry, now)
		if not ok then
			PlayerDataService.update(player, function(draft)
				local current = nil
				for _, item in draft.Account.ReceiptOutbox do
					if item.PurchaseId == entry.PurchaseId then
						current = item
					end
				end
				if current ~= nil then
					ReceiptAuditRules.markSyncRetry(current)
				end
			end)
			continue
		end
		PlayerDataService.update(player, function(draft)
			for _, item in draft.Account.ReceiptOutbox do
				if item.PurchaseId == entry.PurchaseId then
					ReceiptAuditRules.markSynced(item, now)
				end
			end
			ReceiptAuditRules.dropSynced(draft, entry.PurchaseId)
		end)
		if not PlayerDataService.saveNowAwait(player) then
			warn(`[ReceiptAudit] 동기화 후 outbox 정리를 저장하지 못했습니다. {entry.PurchaseId}`)
		end
	end
end

function ReceiptAuditService.init()
	if started then
		return
	end
	started = true
	PlayerDataService.onLoaded(function(player)
		if not PlayerDataService.isTestProfile(player) then
			task.spawn(ReceiptAuditService.flushPlayer, player, true)
		end
	end)
	task.spawn(function()
		while true do
			task.wait(30 + math.random())
			for _, player in game:GetService("Players"):GetPlayers() do
				ReceiptAuditService.flushPlayer(player)
			end
		end
	end)
end

return ReceiptAuditService
