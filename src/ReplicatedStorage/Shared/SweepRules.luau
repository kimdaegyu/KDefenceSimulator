--!strict
--[[
	SweepRules
	역할: 일반·나이트 일괄 소탕의 수량, 비용, 예상 보상, 수락·거부를 계산합니다.
	      데이터 시트를 읽지 않습니다. 서버와 클라이언트는 같은 스냅샷으로 이 함수를 호출합니다.
	      거절된 요청은 지갑을 바꾸지 않고, 요청 수량을 줄여 실행하지 않습니다.
]]

local REQUIRED_STARS = 5
local MAX_REQUEST_ID = 9_000_000_000_000_000

export type Wallet = {
	ModeOk: boolean,
	StageOk: boolean,
	CanEnter: boolean,
	Stars: number,
	CostEach: number,
	ClearGoldEach: number,
	PassXpEach: number,
	FreeOrb: number,
	PaidOrb: number,
	Gold: number,
	GoldMax: number,
	Remaining: number,
	Limit: number,
	DailyLeft: { number },
}

export type Bonus = {
	Id: number,
	Kind: string,
}

export type Receipt = {
	RequestId: number,
	AreaId: number,
	Stage: number,
	Count: number,
	Gold: number,
	PassXp: number,
	OrbSpent: number,
	Remaining: number,
	Limit: number,
	DailyRewardIds: { number },
	Bonus: { Bonus },
}

export type Request = {
	RequestId: number,
	AreaId: number,
	Stage: number,
	Count: number,
}

export type Quote = {
	MaxCount: number,
	Shown: number,
	Remaining: number,
	Limit: number,
	AvailableOrbs: number,
	CostEach: number,
	TotalCost: number,
	Gold: number,
	PassXp: number,
	DailyRewardIds: { number },
	DailyDone: boolean,
	Blocked: string?,
}

export type Decision = {
	Ok: boolean,
	Duplicate: boolean,
	Reason: string,
	Receipt: Receipt?,
	Wallet: Wallet,
	Receipts: { Receipt },
}

local SweepRules = {}

SweepRules.RequiredStars = REQUIRED_STARS

local function whole(value: number): number
	if typeof(value) ~= "number" or value ~= value or value >= math.huge or value <= -math.huge then
		return 0
	end
	return math.floor(value)
end

local function copyIds(source: { number }, count: number): { number }
	local ids: { number } = {}
	local take = math.min(count, #source)
	for index = 1, take do
		ids[index] = source[index]
	end
	return ids
end

local function tailIds(source: { number }, skip: number): { number }
	local ids: { number } = {}
	for index = skip + 1, #source do
		table.insert(ids, source[index])
	end
	return ids
end

function SweepRules.remainingAttempts(sweepDate: number, sweepCount: number, today: number, limit: number): number
	local used = 0
	if whole(sweepDate) == whole(today) then
		used = math.max(0, whole(sweepCount))
	end
	return math.max(0, whole(limit) - used)
end

function SweepRules.availableOrbs(wallet: Wallet): number
	return math.max(0, whole(wallet.FreeOrb)) + math.max(0, whole(wallet.PaidOrb))
end

function SweepRules.maxCount(remaining: number, available: number, costEach: number): number
	local left = math.max(0, whole(remaining))
	local orbs = math.max(0, whole(available))
	local cost = whole(costEach)
	if left <= 0 or cost < 0 then
		return 0
	end
	if cost == 0 then
		return left
	end
	return math.min(left, math.floor(orbs / cost))
end

function SweepRules.clampCount(current: number, maxCount: number): number
	if maxCount < 1 then
		return math.max(1, whole(current))
	end
	return math.clamp(math.max(1, whole(current)), 1, maxCount)
end

function SweepRules.stepCount(current: number, maxCount: number, delta: number): number
	if maxCount < 1 then
		return 1
	end
	return math.clamp(whole(current) + whole(delta), 1, maxCount)
end

function SweepRules.blockReason(wallet: Wallet): string?
	if not wallet.ModeOk then
		return "mode"
	end
	if not wallet.StageOk then
		return "stage"
	end
	if not wallet.CanEnter then
		return "enter"
	end
	if whole(wallet.Stars) < REQUIRED_STARS then
		return "stars"
	end
	if whole(wallet.Remaining) <= 0 then
		return "limit"
	end
	if SweepRules.maxCount(wallet.Remaining, SweepRules.availableOrbs(wallet), wallet.CostEach) <= 0 then
		return "orbs"
	end
	return nil
end

function SweepRules.quote(wallet: Wallet, count: number): Quote
	local available = SweepRules.availableOrbs(wallet)
	local maxCount = 0
	if SweepRules.blockReason(wallet) == nil or SweepRules.blockReason(wallet) == "orbs" then
		if wallet.ModeOk and wallet.StageOk and wallet.CanEnter and whole(wallet.Stars) >= REQUIRED_STARS then
			maxCount = SweepRules.maxCount(wallet.Remaining, available, wallet.CostEach)
		end
	end
	local shown = if typeof(count) == "number" then math.max(1, whole(count)) else 1
	if maxCount >= 1 then
		shown = math.clamp(shown, 1, maxCount)
	end
	local costEach = math.max(0, whole(wallet.CostEach))
	local room = math.max(0, whole(wallet.GoldMax) - whole(wallet.Gold))
	local rawGold = math.max(0, whole(wallet.ClearGoldEach)) * shown
	return {
		MaxCount = maxCount,
		Shown = shown,
		Remaining = math.max(0, whole(wallet.Remaining)),
		Limit = math.max(0, whole(wallet.Limit)),
		AvailableOrbs = available,
		CostEach = costEach,
		TotalCost = costEach * shown,
		Gold = math.min(room, rawGold),
		PassXp = math.max(0, whole(wallet.PassXpEach)) * shown,
		DailyRewardIds = copyIds(wallet.DailyLeft, shown),
		DailyDone = #wallet.DailyLeft == 0,
		Blocked = SweepRules.blockReason(wallet),
	}
end

local function findReceipt(receipts: { Receipt }, requestId: number): Receipt?
	for _, receipt in receipts do
		if receipt.RequestId == requestId then
			return receipt
		end
	end
	return nil
end

local function reject(wallet: Wallet, receipts: { Receipt }, reason: string): Decision
	return {
		Ok = false,
		Duplicate = false,
		Reason = reason,
		Receipt = nil,
		Wallet = wallet,
		Receipts = receipts,
	}
end

local function copyWallet(wallet: Wallet, dailyLeft: { number }, freeOrb: number, paidOrb: number, gold: number, remaining: number): Wallet
	return {
		ModeOk = wallet.ModeOk,
		StageOk = wallet.StageOk,
		CanEnter = wallet.CanEnter,
		Stars = wallet.Stars,
		CostEach = wallet.CostEach,
		ClearGoldEach = wallet.ClearGoldEach,
		PassXpEach = wallet.PassXpEach,
		FreeOrb = freeOrb,
		PaidOrb = paidOrb,
		Gold = gold,
		GoldMax = wallet.GoldMax,
		Remaining = remaining,
		Limit = wallet.Limit,
		DailyLeft = dailyLeft,
	}
end

function SweepRules.tryExecute(wallet: Wallet, receipts: { Receipt }, request: Request, receiptCap: number?): Decision
	local cap = if receiptCap ~= nil then math.max(1, whole(receiptCap)) else 8
	local requestId = request.RequestId
	if typeof(requestId) ~= "number" or requestId ~= whole(requestId) or requestId <= 0 or requestId > MAX_REQUEST_ID then
		return reject(wallet, receipts, "request")
	end

	local existing = findReceipt(receipts, requestId)
	if existing ~= nil then
		return {
			Ok = true,
			Duplicate = true,
			Reason = "",
			Receipt = existing,
			Wallet = wallet,
			Receipts = receipts,
		}
	end

	local blocked = SweepRules.blockReason(wallet)
	if blocked ~= nil then
		return reject(wallet, receipts, blocked)
	end

	local count = request.Count
	if typeof(count) ~= "number" or count ~= whole(count) or count < 1 or count > whole(wallet.Limit) then
		return reject(wallet, receipts, "count")
	end

	local available = SweepRules.availableOrbs(wallet)
	local maxCount = SweepRules.maxCount(wallet.Remaining, available, wallet.CostEach)
	if count > maxCount then
		local reason = if whole(wallet.Remaining) < count then "limit" else "orbs"
		return reject(wallet, receipts, reason)
	end

	local costEach = math.max(0, whole(wallet.CostEach))
	local spend = costEach * count
	local free = math.max(0, whole(wallet.FreeOrb))
	local paid = math.max(0, whole(wallet.PaidOrb))
	if spend > free + paid then
		return reject(wallet, receipts, "orbs")
	end

	local fromFree = math.min(free, spend)
	local room = math.max(0, whole(wallet.GoldMax) - whole(wallet.Gold))
	local gold = math.min(room, math.max(0, whole(wallet.ClearGoldEach)) * count)
	local passXp = math.max(0, whole(wallet.PassXpEach)) * count
	local dailyIds = copyIds(wallet.DailyLeft, count)
	local remaining = whole(wallet.Remaining) - count
	local receipt: Receipt = {
		RequestId = requestId,
		AreaId = whole(request.AreaId),
		Stage = whole(request.Stage),
		Count = count,
		Gold = gold,
		PassXp = passXp,
		OrbSpent = spend,
		Remaining = remaining,
		Limit = whole(wallet.Limit),
		DailyRewardIds = dailyIds,
		Bonus = {},
	}
	local stored: { Receipt } = {}
	for _, previous in receipts do
		table.insert(stored, previous)
	end
	table.insert(stored, receipt)
	while #stored > cap do
		table.remove(stored, 1)
	end

	return {
		Ok = true,
		Duplicate = false,
		Reason = "",
		Receipt = receipt,
		Wallet = copyWallet(wallet, tailIds(wallet.DailyLeft, #dailyIds), free - fromFree, paid - (spend - fromFree), whole(wallet.Gold) + gold, remaining),
		Receipts = stored,
	}
end

return SweepRules
