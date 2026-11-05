-- Prepend RaidSettlementRules.luau with its final `return RaidSettlementRules` removed.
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

local S = RaidSettlementRules
local victory = 1_700_000_000

-- 대상: 피해 0 vs 1, 봇 제외, 명단 밖 제외
local eligible = S.eligibleFromSnapshot({ [1] = 0, [2] = 1, [3] = 5000, [-1001] = 900, [4] = 30 }, { [1] = true, [2] = true, [3] = true })
check(eligible[1] == nil, "damage 0 gets nothing")
check(eligible[2] == 1, "damage 1 is eligible")
check(eligible[3] == 5000, "big damage is eligible")
check(eligible[-1001] == nil, "bots are never eligible")
check(eligible[4] == nil, "non-roster user is never eligible")
check(not S.isEligible(0.5), "fractional below 1 is not eligible")

-- 10분 경계: 승리 + 600 포함
local function record(matchId: string): RaidSettlementRules.Record
	return S.newRecord(matchId, 2, 10001, 1, 10, victory)
end
check(S.decide(record("a"), victory + 598) == "Accept", "9:58 join accepted")
check(S.decide(record("a"), victory + 600) == "Accept", "exactly 10:00 accepted (inclusive)")
check(S.decide(record("a"), victory + 601) == "Expire", "10:01 join expires")
check(S.decide(record("a"), victory - 30) == "Accept", "already in lobby before victory accepted")

-- 접속 시각으로 수락된 기록은 저장 재시도가 기한을 넘겨도 유지
local records: { [string]: RaidSettlementRules.Record } = { m1 = record("m1") }
local accepted = S.applyJoin(records, victory + 598, victory + 598)
check(#accepted == 1 and records.m1.State == "Accepted", "join at 9:58 marks accepted")
local acceptedLate = S.applyJoin(records, victory + 900, victory + 900)
check(#acceptedLate == 1 and records.m1.State == "Accepted", "accepted record stays pending past deadline")
S.prune(records, victory + 4000)
check(records.m1 ~= nil, "accepted record not pruned while unsettled")

-- 기한 이후 복귀는 만료, 만료 기록은 다시 수락되지 않음
local late: { [string]: RaidSettlementRules.Record } = { m2 = record("m2") }
local lateAccepted = S.applyJoin(late, victory + 601, victory + 601)
check(#lateAccepted == 0 and late.m2.State == "Expired", "late join expires record")
check(S.decide(late.m2, victory + 10) == "Keep", "expired record is never revived")
S.prune(late, victory + 602)
check(late.m2 == nil, "expired record pruned")

-- 장부: matchId + userId 1회, 다른 매치를 사이에 정산해도 이전 매치 재지급 없음
local ledger: { RaidSettlementRules.LedgerEntry } = {}
check(S.addSettled(ledger, "m1", victory), "first settle recorded")
check(not S.addSettled(ledger, "m1", victory + 1), "duplicate settle rejected")
check(S.addSettled(ledger, "m3", victory + 2), "another match settles")
check(S.hasSettled(ledger, "m1") and S.hasSettled(ledger, "m3"), "both matches remembered (not just last id)")
for index = 1, 80 do
	S.addSettled(ledger, `x{index}`, victory + 10 + index)
end
check(#ledger == S.Config.MaxLedger, "ledger bounded")

-- 구슬: 정산 시점 잔액
check(S.canPayRepeat(50, 50), "exact orb balance pays")
check(not S.canPayRepeat(49, 50), "orb shortage pays nothing")

-- 미수령 Pending 은 기한 + 여유 뒤 정리
local stalePending: { [string]: RaidSettlementRules.Record } = { m4 = record("m4") }
S.prune(stalePending, victory + 600 + S.Config.PendingGraceSeconds - 1)
check(stalePending.m4 ~= nil, "pending kept within grace")
S.prune(stalePending, victory + 600 + S.Config.PendingGraceSeconds + 1)
check(stalePending.m4 == nil, "pending pruned after grace")

-- prune 반환값과 저장 결정: 정리만 일어나도 쓰고, 아무것도 없으면 쓰지 않음
local function deepCopy(value: any): any
	if typeof(value) ~= "table" then
		return value
	end
	local copy = {}
	for key, inner in value do
		copy[key] = deepCopy(inner)
	end
	return copy
end

-- RaidSettlementService.updateRecords 의 UpdateAsync 흉내(transform 이 nil 이면 쓰지 않음)
local storeValue: any = nil
local storeWrites = 0
local function updateRecords(at: number, transform: ({ [string]: RaidSettlementRules.Record }) -> boolean): { [string]: RaidSettlementRules.Record }
	local records = if storeValue ~= nil then deepCopy(storeValue.Records) else {}
	if S.applyUpdate(records, at, transform) then
		storeValue = { Records = records }
		storeWrites += 1
	end
	return records
end

local unchanged = function(_records: { [string]: RaidSettlementRules.Record }): boolean
	return false
end
updateRecords(victory, unchanged)
check(storeWrites == 0 and storeValue == nil, "no write for an empty key with no change")

updateRecords(victory, function(recs)
	recs.k1 = record("k1")
	return true
end)
check(storeWrites == 1 and storeValue.Records.k1 ~= nil, "changed records are written")

-- 수령 기한 + 여유가 지난 Pending 은 다음 접근에서 정리만 일어남
local staleAt = victory + 600 + S.Config.PendingGraceSeconds + 1
local prunedOnly = updateRecords(staleAt, unchanged)
check(storeWrites == 2 and prunedOnly.k1 == nil and storeValue.Records.k1 == nil, "prune-only change is written")
updateRecords(staleAt + 10, unchanged)
check(storeWrites == 2, "nothing to prune means no write")

check(S.prune({ a = record("a") }, victory) == false, "prune returns false when nothing is removed")
local settledSet = { b = record("b") }
settledSet.b.State = S.State.Settled
check(S.prune(settledSet, victory) == true, "prune returns true when a record is removed")

-- 유효한 미지급 기록은 정리로 일찍 사라지지 않음
updateRecords(victory + 30, function(recs)
	local fresh = record("k2")
	fresh.State = S.State.Accepted
	recs.k2 = fresh
	return true
end)
updateRecords(victory + S.Config.RecordKeepSeconds - 1, unchanged)
check(storeValue.Records.k2 ~= nil, "accepted unpaid record is kept within the keep window")
updateRecords(victory + S.Config.RecordKeepSeconds + 1, unchanged)
check(storeValue.Records.k2 == nil, "accepted record is dropped only after the keep window")

print(`raid-settlement-rules: {passed} passed, {failures} failed`)
if failures > 0 then
	error("raid-settlement-rules test failed")
end
