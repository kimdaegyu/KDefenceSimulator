--!strict
--[[
	ReceiptLedger
	역할: Developer Product 영수증(PurchaseId)을 Account.ProcessedReceipts 로 한 번만 처리합니다.
	      PlayerDataService.update 안에서 호출하며, 지급과 처리 표시가 같은 갱신에 들어가므로
	      저장이 실패해도 둘이 함께 사라지고 함께 남습니다.
	      grant 는 yield 하지 말고, 지급할 수 없으면 아무것도 바꾸지 않은 채 false 를 돌려줘야 합니다.
]]

local Shared = script.Parent
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

type PlayerData = PlayerDataSchema.PlayerData

export type Outcome = "Granted" | "AlreadyProcessed" | "Rejected"

local ReceiptLedger = {}

function ReceiptLedger.isProcessed(data: PlayerData?, purchaseId: string): boolean
	return data ~= nil and data.Account.ProcessedReceipts[purchaseId] == true
end

function ReceiptLedger.process(data: PlayerData, purchaseId: string, grant: (PlayerData) -> boolean): Outcome
	if purchaseId == "" then
		return "Rejected"
	end
	if data.Account.ProcessedReceipts[purchaseId] == true then
		return "AlreadyProcessed"
	end
	if not grant(data) then
		return "Rejected"
	end
	data.Account.ProcessedReceipts[purchaseId] = true
	return "Granted"
end

-- 진단용 항목 수입니다. 처리 장부는 영구 중복 방지 기록이므로 TTL·개수 제한으로 지우지 않습니다.
function ReceiptLedger.count(data: PlayerData?): number
	if data == nil then
		return 0
	end
	local count = 0
	for _ in data.Account.ProcessedReceipts do
		count += 1
	end
	return count
end

return ReceiptLedger
