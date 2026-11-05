-- Prepended with ReceiptLedger.luau (return and requires removed).
-- 영수증 처리 장부는 영구 중복 방지 기록입니다. 개수와 관계없이 지워지지 않고 같은 영수증은 한 번만 지급됩니다.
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

local data: any = { Account = { ProcessedReceipts = {} }, Gold = 0 }
local function grantGold(target: any): boolean
	target.Gold += 100
	return true
end

check(ReceiptLedger.process(data, "P1", grantGold) == "Granted", "first receipt grants")
check(ReceiptLedger.process(data, "P1", grantGold) == "AlreadyProcessed", "same receipt is deduplicated")
check(data.Gold == 100, "deduplicated receipt grants once")
check(ReceiptLedger.process(data, "", grantGold) == "Rejected", "empty purchase id is rejected")
check(ReceiptLedger.process(data, "P2", function()
	return false
end) == "Rejected", "failed grant is rejected")
check(not ReceiptLedger.isProcessed(data, "P2"), "rejected receipt is not marked processed")

for i = 1, 5000 do
	ReceiptLedger.process(data, `R{i}`, grantGold)
end
check(ReceiptLedger.count(data) == 5001, "ledger keeps every processed receipt (no TTL/LRU/trim)")
check(ReceiptLedger.isProcessed(data, "P1") and ReceiptLedger.isProcessed(data, "R1"), "oldest receipts stay deduplicated")
check(ReceiptLedger.count(nil) == 0, "count of missing data is zero")

print(`receipt-ledger: {passed} passed, {failures} failed`)
if failures > 0 then
	error(`{failures} failure(s)`)
end
