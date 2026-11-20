--!strict
--[[
	PassProgress
	역할: 시즌 패스 기간, 단계·반복 진행도, 슬롯 상태, 수령 계획을 계산합니다.
	      서버(PassService·StageClearGoldService)는 지급 판정에, 클라이언트는 표시에 같은 규칙을 씁니다.
	      PlayerData 변경(applyPlan / addStageClearXp / ensureRecord)은 서버에서만 호출하세요.

	규칙:
	  - 일반 단계는 누적 XP 가 StepExp 이상이면 달성입니다. 수령해도 XP 를 차감하지 않습니다.
	  - StepId = PassData.REPEAT_STEP_ID 행은 반복 보상입니다.
	    달성 횟수 = floor(max(0, XP - 마지막 일반 단계 StepExp) / 반복 행 StepExp)
	    미수령 횟수 = 달성 횟수 - 수령 횟수
	  - StepRewardId / StepPaidRewardId 가 0 이면 해당 트랙 보상이 없습니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local ConstData = require(Data:WaitForChild("ConstData"))
local PassData = require(Data:WaitForChild("PassData"))
local PassMainData = require(Data:WaitForChild("PassMainData"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))

export type PlayerData = PlayerDataSchema.PlayerData
export type PassRecord = PlayerDataSchema.PassRecord
export type PassStep = PassData.PassStep
export type GrantEntry = RewardGrantUtil.GrantEntry

export type Track = "Free" | "Paid"
export type SlotState = "Claimable" | "Claimed" | "Locked" | "NeedPremium" | "Empty"

-- Kind: "Step" | "Repeat" | "All" | "Settle"
export type ClaimRequest = {
	Kind: string,
	StepId: number?,
	Track: string?,
}

export type PlanEntry = {
	-- "Free" | "Paid" | "Repeat" | "RepeatPaid"
	Source: string,
	StepId: number,
	RewardId: number,
	Times: number,
}

export type LevelInfo = {
	Level: number,
	MaxLevel: number,
	IsMaxed: boolean,
	SegmentXp: number,
	SegmentNeed: number,
}

export type RepeatInfo = {
	StepId: number,
	RewardId: number,
	PaidRewardId: number,
	Need: number,
	BaseExp: number,
	Achieved: number,
	ProgressXp: number,
	UnclaimedFree: number,
	UnclaimedPaid: number,
	Unlocked: boolean,
}

export type SummaryCard = {
	Kind: string,
	Id: number,
	Amount: number,
	IsNew: boolean,
}

-- 기간 판정 기준 시간대(UTC 오프셋, 초). 일일 보상 초기화와 같은 UTC 0시 기준입니다.
local PERIOD_UTC_OFFSET_SECONDS = 0
-- true 면 반복 보상은 마지막 일반 단계의 무료 보상을 받은 뒤(같은 수령 묶음 포함) 열립니다.
-- 현재 기획: 조건 없이 XP 만 넘으면 수령합니다.
local REPEAT_REQUIRES_LAST_FREE_CLAIM = false
-- 모두 받기에 반복 보상을 포함합니다. 종료 정산은 이 값과 관계없이 항상 포함합니다.
local CLAIM_ALL_INCLUDES_REPEAT = true
local SECONDS_PER_DAY = 86400
local PASS_XP_CONST_ID = "PASS_STAGE_CLEAR_XP"
local RAID_CLEAR_PASS_XP_CONST_ID = "RAID_CLEAR_PASS_XP"

local PassProgress = {}

PassProgress.Source = table.freeze({
	Free = "Free",
	Paid = "Paid",
	Repeat = "Repeat",
	RepeatPaid = "RepeatPaid",
})

PassProgress.Reason = table.freeze({
	InvalidRequest = "InvalidRequest",
	NothingToClaim = "NothingToClaim",
	InvalidReward = "InvalidReward",
	NoActivePass = "NoActivePass",
	DataNotLoaded = "DataNotLoaded",
	Busy = "Busy",
})

local function dateStampToUnix(stamp: number): number
	local year = math.floor(stamp / 10000)
	local month = math.floor(stamp / 100) % 100
	local day = stamp % 100
	return DateTime.fromUniversalTime(year, month, day, 0, 0, 0, 0).UnixTimestamp - PERIOD_UTC_OFFSET_SECONDS
end

-- 시작일 00:00 부터 종료일 다음 날 00:00 직전까지. 반환값은 [start, endExclusive).
function PassProgress.getPeriod(passId: number): (number?, number?)
	local schedule = PassMainData.getSchedule(passId)
	if schedule == nil then
		return nil, nil
	end
	return dateStampToUnix(schedule.StartDate), dateStampToUnix(schedule.EndDate) + SECONDS_PER_DAY
end

function PassProgress.isActive(passId: number, now: number): boolean
	local startUnix, endUnix = PassProgress.getPeriod(passId)
	return startUnix ~= nil and endUnix ~= nil and now >= startUnix and now < endUnix
end

function PassProgress.hasEnded(passId: number, now: number): boolean
	local _, endUnix = PassProgress.getPeriod(passId)
	return endUnix ~= nil and now >= endUnix
end

-- 지금 진행 중인 패스. 기간이 겹치면 늦게 시작한 패스를 고릅니다.
function PassProgress.getActivePassId(now: number): number?
	local bestId: number? = nil
	local bestStart = -math.huge
	for _, passId in PassMainData.getAllPassIds() do
		if #PassData.getNormalSteps(passId) == 0 or not PassProgress.isActive(passId, now) then
			continue
		end
		local startUnix = PassProgress.getPeriod(passId) :: number
		if startUnix >= bestStart then
			bestStart = startUnix
			bestId = passId
		end
	end
	return bestId
end

function PassProgress.getRecord(data: PlayerData?, passId: number): PassRecord?
	if data == nil then
		return nil
	end
	return data.Pass.Records[tostring(passId)]
end

function PassProgress.ensureRecord(data: PlayerData, passId: number): PassRecord
	local key = tostring(passId)
	local record = data.Pass.Records[key]
	if record == nil then
		record = {
			XP = 0,
			ClaimedFree = {},
			ClaimedPaid = {},
			ClaimedRepeat = 0,
			ClaimedRepeatPaid = 0,
			Premium = false,
			Settled = false,
		}
		data.Pass.Records[key] = record
	end
	return record
end

function PassProgress.getXp(data: PlayerData?, passId: number): number
	local record = PassProgress.getRecord(data, passId)
	return if record ~= nil then record.XP else 0
end

function PassProgress.isPremium(data: PlayerData?, passId: number): boolean
	local record = PassProgress.getRecord(data, passId)
	return record ~= nil and record.Premium
end

function PassProgress.isStepReached(step: PassStep, xp: number): boolean
	return xp >= step.StepExp
end

-- 표시용 현재 단계는 1단계부터 연속으로 달성한 단계 수입니다.
function PassProgress.getLevelInfo(passId: number, xp: number): LevelInfo
	local steps = PassData.getNormalSteps(passId)
	local level = 0
	for index, step in steps do
		if not PassProgress.isStepReached(step, xp) then
			break
		end
		level = index
	end

	if level >= #steps then
		return { Level = level, MaxLevel = #steps, IsMaxed = true, SegmentXp = 0, SegmentNeed = 0 }
	end

	local previousExp = if level > 0 then steps[level].StepExp else 0
	local nextExp = steps[level + 1].StepExp
	local need = math.max(1, nextExp - previousExp)
	return {
		Level = level,
		MaxLevel = #steps,
		IsMaxed = false,
		SegmentXp = math.clamp(xp - previousExp, 0, need),
		SegmentNeed = need,
	}
end

-- 반복 달성 횟수, 다음 반복 진행 XP, 반복 1회 필요 XP, 마지막 일반 단계 누적 XP.
-- 반복 행이나 일반 단계가 없으면 모두 0 입니다.
function PassProgress.computeRepeat(passId: number, xp: number): (number, number, number, number)
	local repeatStep = PassData.getRepeatStep(passId)
	local lastStep = PassData.getLastNormalStep(passId)
	if repeatStep == nil or lastStep == nil then
		return 0, 0, 0, 0
	end
	local need = math.floor(repeatStep.StepExp)
	local base = lastStep.StepExp
	if need <= 0 then
		return 0, 0, need, base
	end
	local over = math.max(0, xp - base)
	return math.floor(over / need), over % need, need, base
end

function PassProgress.getRepeatInfo(data: PlayerData?, passId: number): RepeatInfo?
	local repeatStep = PassData.getRepeatStep(passId)
	local lastStep = PassData.getLastNormalStep(passId)
	if repeatStep == nil or lastStep == nil then
		return nil
	end

	local record = PassProgress.getRecord(data, passId)
	local xp = if record ~= nil then record.XP else 0
	local achieved, progress, need, base = PassProgress.computeRepeat(passId, xp)
	local claimedFree = if record ~= nil then record.ClaimedRepeat else 0
	local claimedPaid = if record ~= nil then record.ClaimedRepeatPaid else 0
	local unlocked = not REPEAT_REQUIRES_LAST_FREE_CLAIM
		or lastStep.StepRewardId <= 0
		or (record ~= nil and record.ClaimedFree[tostring(lastStep.StepId)] == true)

	return {
		StepId = repeatStep.StepId,
		RewardId = repeatStep.StepRewardId,
		PaidRewardId = repeatStep.StepPaidRewardId,
		Need = need,
		BaseExp = base,
		Achieved = achieved,
		ProgressXp = progress,
		UnclaimedFree = if repeatStep.StepRewardId > 0 then math.max(0, achieved - claimedFree) else 0,
		UnclaimedPaid = if repeatStep.StepPaidRewardId > 0 then math.max(0, achieved - claimedPaid) else 0,
		Unlocked = unlocked,
	}
end

function PassProgress.getSlotState(data: PlayerData?, passId: number, step: PassStep, track: Track): SlotState
	local rewardId = if track == "Free" then step.StepRewardId else step.StepPaidRewardId
	if rewardId <= 0 then
		return "Empty"
	end

	local record = PassProgress.getRecord(data, passId)
	local claimedMap = if record == nil then nil elseif track == "Free" then record.ClaimedFree else record.ClaimedPaid
	if claimedMap ~= nil and claimedMap[tostring(step.StepId)] == true then
		return "Claimed"
	end

	local xp = if record ~= nil then record.XP else 0
	if not PassProgress.isStepReached(step, xp) then
		return "Locked"
	end
	if track == "Paid" and not (record ~= nil and record.Premium) then
		return "NeedPremium"
	end
	return "Claimable"
end

local function appendRepeat(
	plan: { PlanEntry },
	data: PlayerData?,
	passId: number,
	lastFreeInPlan: boolean
)
	local info = PassProgress.getRepeatInfo(data, passId)
	if info == nil or not (info.Unlocked or lastFreeInPlan) then
		return
	end
	if info.UnclaimedFree > 0 then
		table.insert(plan, {
			Source = PassProgress.Source.Repeat,
			StepId = info.StepId,
			RewardId = info.RewardId,
			Times = info.UnclaimedFree,
		})
	end
	if info.UnclaimedPaid > 0 and PassProgress.isPremium(data, passId) then
		table.insert(plan, {
			Source = PassProgress.Source.RepeatPaid,
			StepId = info.StepId,
			RewardId = info.PaidRewardId,
			Times = info.UnclaimedPaid,
		})
	end
end

local function filterGrantable(plan: { PlanEntry }, strict: boolean): ({ PlanEntry }, string?)
	local result: { PlanEntry } = {}
	for _, entry in plan do
		if RewardGrantUtil.canGrant(entry.RewardId) then
			table.insert(result, entry)
		elseif strict then
			return {}, PassProgress.Reason.InvalidReward
		else
			warn(`[PassProgress] RewardDataSheet.Id({entry.RewardId}) 를 지급할 수 없어 StepId {entry.StepId} {entry.Source} 를 미수령으로 둡니다.`)
		end
	end
	return result, nil
end

--[[
	수령 요청을 서버 기록 기준의 지급 계획으로 바꿉니다. 클라이언트가 보낸 보상 ID·수량은 쓰지 않습니다.
	Step   : 해당 단계·트랙 하나
	Repeat : 미수령 반복 전부
	All    : 수령 가능한 무료·프리미엄 단계 전부 (+ 반복)
	Settle : All 과 같지만 반복을 항상 포함합니다. 종료 정산용입니다.
]]
function PassProgress.buildPlan(data: PlayerData?, passId: number, request: ClaimRequest): ({ PlanEntry }, string?)
	local plan: { PlanEntry } = {}
	local kind = request.Kind
	if not PassData.Available or not PassMainData.Available then
		return {}, PassProgress.Reason.InvalidReward
	end

	if kind == "Step" then
		local stepId = request.StepId
		local track = request.Track
		if typeof(stepId) ~= "number" or (track ~= "Free" and track ~= "Paid") then
			return {}, PassProgress.Reason.InvalidRequest
		end
		local step = PassData.getStep(passId, stepId)
		if step == nil or step.StepId == PassData.REPEAT_STEP_ID then
			return {}, PassProgress.Reason.InvalidRequest
		end
		local state = PassProgress.getSlotState(data, passId, step, track :: Track)
		if state ~= "Claimable" then
			return {}, state
		end
		table.insert(plan, {
			Source = track :: string,
			StepId = step.StepId,
			RewardId = if track == "Free" then step.StepRewardId else step.StepPaidRewardId,
			Times = 1,
		})
		return filterGrantable(plan, true)
	end

	if kind == "Repeat" then
		appendRepeat(plan, data, passId, false)
		if #plan == 0 then
			return {}, PassProgress.Reason.NothingToClaim
		end
		return filterGrantable(plan, true)
	end

	if kind ~= "All" and kind ~= "Settle" then
		return {}, PassProgress.Reason.InvalidRequest
	end

	local lastStep = PassData.getLastNormalStep(passId)
	local lastFreeInPlan = false
	for _, step in PassData.getNormalSteps(passId) do
		if PassProgress.getSlotState(data, passId, step, "Free") == "Claimable" then
			table.insert(plan, { Source = PassProgress.Source.Free, StepId = step.StepId, RewardId = step.StepRewardId, Times = 1 })
			if lastStep ~= nil and step.StepId == lastStep.StepId then
				lastFreeInPlan = true
			end
		end
		if PassProgress.getSlotState(data, passId, step, "Paid") == "Claimable" then
			table.insert(plan, { Source = PassProgress.Source.Paid, StepId = step.StepId, RewardId = step.StepPaidRewardId, Times = 1 })
		end
	end

	local filtered, filterError = filterGrantable(plan, kind == "Settle")
	if filterError ~= nil then
		return {}, filterError
	end
	if lastFreeInPlan and lastStep ~= nil then
		lastFreeInPlan = false
		for _, entry in filtered do
			if entry.Source == PassProgress.Source.Free and entry.StepId == lastStep.StepId then
				lastFreeInPlan = true
			end
		end
	end

	if kind == "Settle" or CLAIM_ALL_INCLUDES_REPEAT then
		local repeatPlan: { PlanEntry } = {}
		appendRepeat(repeatPlan, data, passId, lastFreeInPlan)
		local filteredRepeat, repeatError = filterGrantable(repeatPlan, kind == "Settle")
		if repeatError ~= nil then
			return {}, repeatError
		end
		for _, entry in filteredRepeat do
			table.insert(filtered, entry)
		end
	end

	if #filtered == 0 then
		return {}, PassProgress.Reason.NothingToClaim
	end
	return filtered, nil
end

-- 받을 보상 모두 받기 버튼에 표시하는 수령 가능 항목 수(단계·트랙 기준, 반복은 트랙별 1개).
function PassProgress.countClaimable(data: PlayerData?, passId: number): number
	local plan = PassProgress.buildPlan(data, passId, { Kind = "All" })
	return #plan
end

-- HUD 배지용. 단계·트랙은 1건, 반복은 지금 받을 수 있는 미수령 횟수입니다.
-- buildPlan("All") 과 같은 조건(빈 보상·미달성·수령 완료·프리미엄 없음 제외)을 씁니다.
-- 종료된 패스의 정산 대상은 포함하지 않습니다. 호출자가 진행 중인 passId 만 넘깁니다.
function PassProgress.countActionableClaims(data: PlayerData?, passId: number): number
	local plan = PassProgress.buildPlan(data, passId, { Kind = "All" })
	local total = 0
	for _, entry in plan do
		total += math.max(0, math.floor(entry.Times))
	end
	return total
end

--[[
	서버 전용. 계획의 수령 기록을 남기고 보상을 지급한 뒤 실제 반영 내역을 돌려줍니다.
	PlayerDataService.update 의 mutate 안에서 호출해야 기록과 지급이 같은 저장 단위로 묶입니다.
]]
function PassProgress.applyPlan(data: PlayerData, passId: number, plan: { PlanEntry }): { GrantEntry }
	local record = PassProgress.ensureRecord(data, passId)
	local out: { GrantEntry } = {}
	for _, entry in plan do
		local key = tostring(entry.StepId)
		if entry.Source == PassProgress.Source.Free then
			record.ClaimedFree[key] = true
		elseif entry.Source == PassProgress.Source.Paid then
			record.ClaimedPaid[key] = true
		elseif entry.Source == PassProgress.Source.Repeat then
			record.ClaimedRepeat += entry.Times
		elseif entry.Source == PassProgress.Source.RepeatPaid then
			record.ClaimedRepeatPaid += entry.Times
		else
			continue
		end
		RewardGrantUtil.grantWithResult(data, entry.RewardId, entry.Times, entry.Source, out)
	end
	return out
end

--[[
	서버 전용. 프리미엄 결제 영수증이 확인된 뒤 ReceiptLedger 처리기 안에서 호출합니다.
	진행 중이거나, 종료됐지만 아직 정산하지 않은 패스에만 권한을 줍니다(정산에 프리미엄 보상이 포함됩니다).
	이미 프리미엄이거나 정산이 끝난 패스, 시작 전 패스면 data 를 바꾸지 않고 false 를 돌려줘 영수증을 보류합니다.
]]
function PassProgress.applyPremiumPurchase(data: PlayerData, passId: number, now: number): boolean
	local startUnix = PassProgress.getPeriod(passId)
	if startUnix == nil or now < startUnix or #PassData.getNormalSteps(passId) == 0 then
		return false
	end
	local record = PassProgress.getRecord(data, passId)
	if record ~= nil and (record.Premium or record.Settled) then
		return false
	end
	PassProgress.ensureRecord(data, passId).Premium = true
	return true
end

local function readPositiveConst(constId: string): number
	local value = ConstData.getNumber(constId)
	if value == nil or value ~= value or value <= 0 then
		return 0
	end
	return math.floor(value)
end

function PassProgress.getStageClearXp(): number
	return readPositiveConst(PASS_XP_CONST_ID)
end

function PassProgress.getRaidClearXp(): number
	return readPositiveConst(RAID_CLEAR_PASS_XP_CONST_ID)
end

-- 서버 전용. 진행 중인 패스에 경험치를 더합니다. 진행 중인 패스가 없으면 지급하지 않습니다.
local function addActivePassXp(data: PlayerData, now: number, amount: number): (number?, number)
	if amount <= 0 then
		return nil, 0
	end
	local passId = PassProgress.getActivePassId(now)
	if passId == nil then
		return nil, 0
	end
	local record = PassProgress.ensureRecord(data, passId)
	record.XP += amount
	return passId, amount
end

-- 서버 전용. 클리어 시점에 진행 중인 패스에 경험치를 더합니다. 진행 중인 패스가 없으면 지급하지 않습니다.
function PassProgress.addStageClearXp(data: PlayerData, now: number): (number?, number)
	return addActivePassXp(data, now, PassProgress.getStageClearXp())
end

-- 서버 전용. 레이드 클리어 시점에 RAID_CLEAR_PASS_XP 만큼 진행 중인 패스에 더합니다.
function PassProgress.addRaidClearXp(data: PlayerData, now: number): (number?, number)
	return addActivePassXp(data, now, PassProgress.getRaidClearXp())
end

-- 종료되었지만 아직 정산하지 않은 패스. 기간·단계 데이터가 없는 기록은 지우지 않고 건너뜁니다.
function PassProgress.getUnsettledEndedPassIds(data: PlayerData, now: number): { number }
	local passIds: { number } = {}
	for key, record in data.Pass.Records do
		local passId = tonumber(key)
		if passId == nil or record.Settled then
			continue
		end
		if #PassData.getNormalSteps(passId) > 0 and PassProgress.hasEnded(passId, now) then
			table.insert(passIds, passId)
		end
	end
	table.sort(passIds)
	return passIds
end

local KIND_ORDER = { Item = 1, Unit = 2, Fragment = 3 }

--[[
	획득 창 카드 목록. 같은 아이템 ID, 같은 유닛의 조각끼리 합산하고 신규 유닛은 카드마다 따로 둡니다.
	무료/프리미엄/반복 출처가 달라도 같은 항목이면 하나의 카드로 합칩니다.
]]
function PassProgress.summarize(entries: { PlayerDataSchema.PassNoticeEntry }): { SummaryCard }
	local cards: { SummaryCard } = {}
	local byKey: { [string]: SummaryCard } = {}
	for _, entry in entries do
		if entry.Amount <= 0 then
			continue
		end
		if entry.Kind == "Unit" then
			for _ = 1, entry.Amount do
				table.insert(cards, { Kind = "Unit", Id = entry.Id, Amount = 1, IsNew = entry.IsNew })
			end
			continue
		end
		local key = `{entry.Kind}:{entry.Id}`
		local card = byKey[key]
		if card == nil then
			card = { Kind = entry.Kind, Id = entry.Id, Amount = 0, IsNew = false }
			byKey[key] = card
			table.insert(cards, card)
		end
		card.Amount += entry.Amount
	end
	table.sort(cards, function(left, right)
		local leftOrder = KIND_ORDER[left.Kind] or 9
		local rightOrder = KIND_ORDER[right.Kind] or 9
		if leftOrder ~= rightOrder then
			return leftOrder < rightOrder
		end
		return left.Id < right.Id
	end)
	return cards
end

return PassProgress
