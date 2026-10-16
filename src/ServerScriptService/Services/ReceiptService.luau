--!strict
--[[
	ReceiptService (Server, Lobby)
	역할: MarketplaceService.ProcessReceipt 를 이 서비스 한 곳에서만 지정하고,
	      Developer Product ID 별로 등록된 지급 처리기에 넘깁니다.
	      다른 결제 상품도 ProcessReceipt 를 다시 지정하지 말고 registerProduct 로 등록하세요.

	결제는 Lobby Place 에서만 일어납니다. NotProcessedYet 으로 남은 영수증은 Lobby 에 다시 접속하면
	Roblox 가 ProcessReceipt 를 다시 호출해 미지급 보상을 마저 지급합니다.

	처리 순서:
	  1) 유저가 서버에 없거나 데이터가 로드되지 않았으면 NotProcessedYet (Roblox 가 다음 접속에서 다시 호출)
	  2) 이미 처리한 PurchaseId 면 지급하지 않고 저장만 확인
	  3) 등록되지 않은 상품 ID 는 지급을 추측하지 않고 NotProcessedYet
	  4) 지급과 Account.ProcessedReceipts 표시를 한 번의 update 로 반영(ReceiptLedger)
	  5) 즉시 저장이 성공했을 때만 PurchaseGranted. 실패하면 NotProcessedYet 으로 재시도를 받고,
	     재시도는 2) 에서 걸러져 중복 지급되지 않습니다.
]]

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local ReceiptLedger = require(Shared:WaitForChild("ReceiptLedger"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

type PlayerData = PlayerDataSchema.PlayerData

-- draft 를 고쳐 지급합니다. yield 하지 말고, 지급할 수 없으면 아무것도 바꾸지 않은 채 false.
export type ProductHandler = (player: Player, draft: PlayerData, receiptInfo: { [string]: any }) -> boolean

type Registration = {
	Label: string,
	Handler: ProductHandler,
}

local ReceiptService = {}

local isInitialized = false
local registrations: { [number]: Registration } = {}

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

	local player = Players:GetPlayerByUserId(playerId)
	if player == nil then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local data = PlayerDataService.waitFor(player)
	if data == nil then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	if ReceiptLedger.isProcessed(data, purchaseId) then
		if PlayerDataService.saveNowAwait(player) then
			return Enum.ProductPurchaseDecision.PurchaseGranted
		end
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local registration = registrations[productId]
	if registration == nil then
		warn(`[ReceiptService] {player.Name} 등록되지 않은 Developer Product {productId} 영수증({purchaseId}). 지급하지 않고 보류합니다.`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local outcome: ReceiptLedger.Outcome = "Rejected"
	local updated = PlayerDataService.update(player, function(draft)
		outcome = ReceiptLedger.process(draft, purchaseId, function(target)
			return registration.Handler(player, target, receiptInfo)
		end)
	end)
	if updated == nil then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if outcome == "Rejected" then
		warn(`[ReceiptService] {player.Name} {registration.Label}(Product {productId}) 지급 실패. 영수증({purchaseId})을 보류합니다.`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	if not PlayerDataService.saveNowAwait(player) then
		warn(`[ReceiptService] {player.Name} {registration.Label} 지급 저장 실패. 영수증({purchaseId})은 재시도 시 중복 지급 없이 저장만 다시 합니다.`)
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	print(`[ReceiptService] {player.Name} {registration.Label}(Product {productId}) 영수증({purchaseId}) {outcome}`)
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

function ReceiptService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	MarketplaceService.ProcessReceipt = function(receiptInfo)
		local ok, decision = pcall(processReceipt, receiptInfo)
		if not ok then
			warn(`[ReceiptService] 영수증 처리 오류: {decision}`)
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		return decision
	end
end

return ReceiptService
