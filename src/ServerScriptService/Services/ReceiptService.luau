--!strict
--[[
	ReceiptService (Server, Lobby)
	역할: MarketplaceService.ProcessReceipt 를 이 서비스 한 곳에서만 지정하고,
	      Developer Product ID 별로 등록된 지급 처리기에 넘깁니다.
	      다른 결제 상품도 ProcessReceipt 를 다시 지정하지 말고 registerProduct 로 등록하세요.

	결제는 Lobby Place 에서만 일어납니다. NotProcessedYet 으로 남은 영수증은 Lobby 에 다시 접속하면
	Roblox 가 ProcessReceipt 를 다시 호출해 미지급 보상을 마저 지급합니다.
	판매 중지·점검·설정 조회 실패는 새 구매창만 막습니다. 이미 발생한 영수증은 여기서 폐기하지 않습니다.
	ProcessReceipt 등록은 이 서비스 하나만 유지하며 BindReceiptHandler 로 바꾸지 않습니다.

	처리 순서:
	  1) 유저가 서버에 없거나 데이터가 로드되지 않았으면 NotProcessedYet (Roblox 가 다음 접속에서 다시 호출)
	  2) 이미 처리한 PurchaseId 면 지급하지 않고 저장만 확인
	  3) 등록되지 않은 상품 ID 는 지급을 추측하지 않고 NotProcessedYet
	  4) 지급과 Account.ProcessedReceipts 표시를 한 번의 update 로 반영(ReceiptLedger)
	  5) 즉시 저장이 성공했을 때만 PurchaseGranted. 실패하면 NotProcessedYet 으로 재시도를 받고,
	     재시도는 2) 에서 걸러져 중복 지급되지 않습니다.
]]

local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local ReceiptAuditRules = require(Shared:WaitForChild("ReceiptAuditRules"))
local ReceiptLedger = require(Shared:WaitForChild("ReceiptLedger"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local ReceiptAuditService = require(Services:WaitForChild("ReceiptAuditService"))

type PlayerData = PlayerDataSchema.PlayerData

-- draft 를 고쳐 지급합니다. yield 하지 말고, 지급할 수 없으면 아무것도 바꾸지 않은 채 false.
-- 두 번째 반환이 문자열이면 보류 이유, 테이블이면 실제 지급 항목입니다.
export type ProductHandler = (player: Player, draft: PlayerData, receiptInfo: { [string]: any }) -> (boolean, any)

type Registration = {
	Label: string,
	Handler: ProductHandler,
}

local ReceiptService = {}

local isInitialized = false
local registrations: { [number]: Registration } = {}
local busy: { [string]: boolean } = {}

local function productContext(registration: Registration): { [string]: any }
	return {
		Kind = registration.Label,
		Name = registration.Label,
		MappingVersion = registration.Label,
		ProcessingPlaceId = game.PlaceId,
		JobId = game.JobId,
	}
end

function ReceiptService.registerProduct(developerProductId: number, label: string, handler: ProductHandler)
	assert(developerProductId > 0 and developerProductId % 1 == 0, "Developer Product ID must be a positive integer")
	local existing = registrations[developerProductId]
	if existing ~= nil then
		error(`[ReceiptService] Developer Product {developerProductId} 가 '{existing.Label}' 와 '{label}' 에 중복 등록되었습니다.`)
	end
	registrations[developerProductId] = { Label = label, Handler = handler }
end

local function processReceipt(receiptInfo: { [string]: any }): Enum.ProductPurchaseDecision
	local playerId = receiptInfo.PlayerId
	local productId = receiptInfo.ProductId
	local purchaseId = if receiptInfo.PurchaseId ~= nil then tostring(receiptInfo.PurchaseId) else ""
	if typeof(playerId) ~= "number" or typeof(productId) ~= "number" or purchaseId == "" then
		warn(`[ReceiptService] 영수증 형식이 올바르지 않습니다. PlayerId={playerId} ProductId={productId}`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local meta = ReceiptAuditRules.readReceipt(receiptInfo)
	local player = Players:GetPlayerByUserId(playerId)
	if player == nil then
		ReceiptAuditService.observeHold(receiptInfo, "PlayerMissing", nil)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	-- 테스트 프로필에는 영수증을 남기지 않습니다. 본계정으로 돌아온 뒤 다시 처리합니다.
	if PlayerDataService.isTestProfile(player) then
		ReceiptAuditService.observeHold(receiptInfo, "TestProfile", nil)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local data = PlayerDataService.waitFor(player)
	if data == nil then
		ReceiptAuditService.observeHold(receiptInfo, "DataNotReady", nil)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if busy[purchaseId] == true then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	busy[purchaseId] = true

	local function finish(decision: Enum.ProductPurchaseDecision): Enum.ProductPurchaseDecision
		busy[purchaseId] = nil
		return decision
	end

	if ReceiptLedger.isProcessed(data, purchaseId) then
		if meta ~= nil then
			PlayerDataService.update(player, function(draft)
				ReceiptAuditRules.noteDuplicate(draft, meta, os.time(), HttpService:GenerateGUID(false))
			end)
		end
		local saved = PlayerDataService.saveNowAwait(player)
		if saved and meta ~= nil then
			PlayerDataService.update(player, function(draft)
				ReceiptAuditRules.markSaveObserved(draft, purchaseId, os.time())
			end)
			ReceiptAuditService.flushPlayer(player)
		end
		if saved then
			return finish(Enum.ProductPurchaseDecision.PurchaseGranted)
		end
		if meta ~= nil then
			PlayerDataService.update(player, function(draft)
				ReceiptAuditRules.markSaveUncertain(draft, purchaseId, os.time())
			end)
		end
		return finish(Enum.ProductPurchaseDecision.NotProcessedYet)
	end

	local registration = registrations[productId]
	if registration == nil then
		warn(`[ReceiptService] {player.Name} 등록되지 않은 Developer Product {productId} 영수증({purchaseId}). 지급하지 않고 보류합니다.`)
		ReceiptAuditService.observeHold(receiptInfo, "UnknownProduct", nil)
		return finish(Enum.ProductPurchaseDecision.NotProcessedYet)
	end

	local outcome: ReceiptLedger.Outcome = "Rejected"
	local holdReason = "GrantRejected"
	local captured = nil
	local updated = PlayerDataService.update(player, function(draft)
		outcome = ReceiptLedger.process(draft, purchaseId, function(target)
			local ok, extra = registration.Handler(player, target, receiptInfo)
			if ok ~= true then
				if typeof(extra) == "string" then
					holdReason = extra
				end
				return false
			end
			captured = extra
			return true
		end)
		if meta == nil then
			return
		end
		local attemptId = HttpService:GenerateGUID(false)
		if outcome == "Granted" then
			local context = productContext(registration)
			if typeof(captured) == "table" and captured.Product ~= nil then
				for key, value in captured.Product do
					context[key] = value
				end
				captured = captured.Grants
			end
			ReceiptAuditRules.stageApplied(draft, meta, context, captured, os.time(), attemptId)
		elseif outcome == "AlreadyProcessed" then
			ReceiptAuditRules.noteDuplicate(draft, meta, os.time(), attemptId)
		end
	end)
	if updated == nil then
		ReceiptAuditService.observeHold(receiptInfo, "DataNotReady", nil)
		return finish(Enum.ProductPurchaseDecision.NotProcessedYet)
	end
	if outcome == "Rejected" then
		warn(`[ReceiptService] {player.Name} {registration.Label}(Product {productId}) 지급 실패. 영수증({purchaseId})을 보류합니다.`)
		ReceiptAuditService.observeHold(receiptInfo, holdReason, nil)
		return finish(Enum.ProductPurchaseDecision.NotProcessedYet)
	end
	if ReceiptAuditRules.outboxWarning(updated) then
		warn(`[ReceiptAudit] {player.Name} 미전송 영수증 상세가 {ReceiptAuditRules.OUTBOX_WARN}건 이상입니다. 원장은 유지합니다.`)
	end

	local saved = PlayerDataService.saveNowAwait(player)
	if not saved then
		warn(`[ReceiptService] {player.Name} {registration.Label} 지급 저장 실패. 영수증({purchaseId})은 재시도 시 중복 지급 없이 저장만 다시 합니다.`)
		PlayerDataService.update(player, function(draft)
			ReceiptAuditRules.markSaveUncertain(draft, purchaseId, os.time())
		end)
		return finish(Enum.ProductPurchaseDecision.NotProcessedYet)
	end

	local confirmedAt = os.time()
	PlayerDataService.update(player, function(draft)
		ReceiptAuditRules.markSaveObserved(draft, purchaseId, confirmedAt)
	end)
	ReceiptAuditService.flushPlayer(player)
	print(`[ReceiptService] {player.Name} {registration.Label}(Product {productId}) 영수증({purchaseId}) {outcome}`)
	return finish(Enum.ProductPurchaseDecision.PurchaseGranted)
end

function ReceiptService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	ReceiptAuditService.init()
	MarketplaceService.ProcessReceipt = function(receiptInfo)
		local purchaseId = if typeof(receiptInfo) == "table" and receiptInfo.PurchaseId ~= nil then tostring(receiptInfo.PurchaseId) else ""
		local ok, decision = pcall(processReceipt, receiptInfo)
		if purchaseId ~= "" then
			busy[purchaseId] = nil
		end
		if not ok then
			warn(`[ReceiptService] 영수증 처리 오류: {decision}`)
			ReceiptAuditService.observeHold(receiptInfo, "HandlerError", decision)
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		return decision
	end
end

return ReceiptService
