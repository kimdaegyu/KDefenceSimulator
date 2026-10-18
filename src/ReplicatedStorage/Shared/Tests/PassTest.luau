--!strict
-- Studio Command Bar: require(game.ReplicatedStorage.Shared.Tests.PassTest).run()
-- PassId 1 의 실제 PassDataSheet / RewardDataSheet / Const 값을 사용합니다.
local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Constants = require(Shared:WaitForChild("Constants"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PassData = require(Data:WaitForChild("PassData"))
local RewardData = require(Data:WaitForChild("RewardData"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))

type PlayerData = PlayerDataSchema.PlayerData

local PASS_ID = 1
local UNIT_REWARD_ID = 10103
local UNIT_ID = 103

local PassTest = {}

local function utc(year: number, month: number, day: number, hour: number?, minute: number?, second: number?): number
	return DateTime.fromUniversalTime(year, month, day, hour or 0, minute or 0, second or 0, 0).UnixTimestamp
end

local function newData(xp: number, premium: boolean?): PlayerData
	local data = PlayerDataSchema.createDefault()
	local record = PassProgress.ensureRecord(data, PASS_ID)
	record.XP = xp
	record.Premium = premium == true
	return data
end

local function rewardValue(rewardId: number): number
	local reward = RewardData.getReward(rewardId)
	return if reward ~= nil then reward.RewardValue else 0
end

local function sumTimes(plan: { PassProgress.PlanEntry }, source: string): number
	local total = 0
	for _, entry in plan do
		if entry.Source == source then
			total += entry.Times
		end
	end
	return total
end

function PassTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	local lastStep = PassData.getLastNormalStep(PASS_ID)
	local repeatStep = PassData.getRepeatStep(PASS_ID)
	assert(lastStep ~= nil and repeatStep ~= nil, "PassId 1 의 일반 단계와 반복 행이 필요합니다.")
	local base = lastStep.StepExp
	local need = repeatStep.StepExp
	local stepCount = #PassData.getNormalSteps(PASS_ID)

	-- 누적 XP 경계 (현재 데이터: 50단계 500, 반복 10)
	local cases = {
		{ Xp = base - 1, Level = stepCount - 1, Repeats = 0, Progress = 0 },
		{ Xp = base, Level = stepCount, Repeats = 0, Progress = 0 },
		{ Xp = base + need - 1, Level = stepCount, Repeats = 0, Progress = need - 1 },
		{ Xp = base + need, Level = stepCount, Repeats = 1, Progress = 0 },
		{ Xp = base + need * 5, Level = stepCount, Repeats = 5, Progress = 0 },
		{ Xp = base + need * 5 + 3, Level = stepCount, Repeats = 5, Progress = 3 },
	}
	for _, case in cases do
		local achieved, progress = PassProgress.computeRepeat(PASS_ID, case.Xp)
		check(achieved == case.Repeats, `xp {case.Xp}: repeat {achieved} ~= {case.Repeats}`)
		check(progress == case.Progress, `xp {case.Xp}: progress {progress} ~= {case.Progress}`)
		check(PassProgress.getLevelInfo(PASS_ID, case.Xp).Level == case.Level, `xp {case.Xp}: level ~= {case.Level}`)
	end
	check(PassProgress.getSlotState(newData(base - 1), PASS_ID, lastStep, "Free") == "Locked", "last step locked below threshold")
	check(PassProgress.getSlotState(newData(base), PASS_ID, lastStep, "Free") == "Claimable", "last step claimable at threshold")

	-- 550: 50단계 보상 + 반복 5회, 비구매자는 유료 없음, XP 차감 없음
	do
		local data = newData(base + need * 5)
		local goldBefore = data.Items.Gold
		local plan, reason = PassProgress.buildPlan(data, PASS_ID, { Kind = "All" })
		check(reason == nil, `claim all reason {reason}`)
		check(sumTimes(plan, "Paid") == 0 and sumTimes(plan, "RepeatPaid") == 0, "no paid rewards without premium")
		check(sumTimes(plan, "Free") == stepCount, "all free steps in plan")
		check(sumTimes(plan, "Repeat") == 5, "5 repeats in plan")
		check(PassProgress.countActionableClaims(data, PASS_ID) == stepCount + 5, "badge counts steps plus repeat times")
		local entries = PassProgress.applyPlan(data, PASS_ID, plan)
		local expectedGold = 0
		for _, step in PassData.getNormalSteps(PASS_ID) do
			expectedGold += rewardValue(step.StepRewardId)
		end
		expectedGold += rewardValue(repeatStep.StepRewardId) * 5
		check(data.Items.Gold - goldBefore == expectedGold, `gold {data.Items.Gold - goldBefore} ~= {expectedGold}`)
		check(#entries > 0, "grant entries recorded")
		check(PassProgress.getXp(data, PASS_ID) == base + need * 5, "xp is not deducted")
		local again, againReason = PassProgress.buildPlan(data, PASS_ID, { Kind = "All" })
		check(#again == 0 and againReason == PassProgress.Reason.NothingToClaim, "claim all twice grants nothing")
		check(PassProgress.countActionableClaims(data, PASS_ID) == 0, "badge clears after claim all")
		local repeatAgain = PassProgress.buildPlan(data, PASS_ID, { Kind = "Repeat" })
		check(#repeatAgain == 0, "repeat claim twice grants nothing")
		local record = PassProgress.getRecord(data, PASS_ID) :: PlayerDataSchema.PassRecord
		record.XP += need
		local nextRepeat = PassProgress.buildPlan(data, PASS_ID, { Kind = "Repeat" })
		check(sumTimes(nextRepeat, "Repeat") == 1, "one more repeat after +need xp")
	end

	-- 반복은 마지막 단계 수령 여부와 관계없이 XP 만으로 열림. 이후 50단계 보상도 그대로 남음
	do
		local data = newData(base + need * 2)
		local repeatOnly = PassProgress.buildPlan(data, PASS_ID, { Kind = "Repeat" })
		check(sumTimes(repeatOnly, "Repeat") == 2, "repeat claimable before last step claim")
		PassProgress.applyPlan(data, PASS_ID, repeatOnly)
		local stepPlan = PassProgress.buildPlan(data, PASS_ID, { Kind = "Step", StepId = lastStep.StepId, Track = "Free" })
		check(#stepPlan == 1, "last step still claimable after repeats")
	end

	-- 개별 수령 중복, 프리미엄 판정
	do
		local data = newData(PassData.getNormalSteps(PASS_ID)[1].StepExp)
		local firstStep = PassData.getNormalSteps(PASS_ID)[1]
		local plan = PassProgress.buildPlan(data, PASS_ID, { Kind = "Step", StepId = firstStep.StepId, Track = "Free" })
		check(#plan == 1, "step 1 free claimable")
		PassProgress.applyPlan(data, PASS_ID, plan)
		local again, reason = PassProgress.buildPlan(data, PASS_ID, { Kind = "Step", StepId = firstStep.StepId, Track = "Free" })
		check(#again == 0 and reason == "Claimed", "step 1 free second claim rejected")
		local paid, paidReason = PassProgress.buildPlan(data, PASS_ID, { Kind = "Step", StepId = firstStep.StepId, Track = "Paid" })
		check(#paid == 0 and paidReason == "NeedPremium", "paid rejected without premium")
		check(PassProgress.countActionableClaims(data, PASS_ID) == 0, "badge excludes unpurchased premium after free claim")
		PassProgress.ensureRecord(data, PASS_ID).Premium = true
		local paidOk = PassProgress.buildPlan(data, PASS_ID, { Kind = "Step", StepId = firstStep.StepId, Track = "Paid" })
		check(#paidOk == 1, "reached paid step claimable after premium")
		local bogus = PassProgress.buildPlan(data, PASS_ID, { Kind = "Step", StepId = PassData.REPEAT_STEP_ID, Track = "Free" })
		check(#bogus == 0, "repeat row cannot be claimed as a step")
	end

	-- 유닛 보상: 신규 1회 후 같은 묶음 중복분과 보유 유닛은 조각 1:1
	do
		local data = PlayerDataSchema.createDefault()
		data.Units[PlayerDataSchema.unitKey(UNIT_ID)] = nil
		local out = {}
		RewardGrantUtil.grantWithResult(data, UNIT_REWARD_ID, 3, "Free", out)
		local units, fragments = 0, 0
		for _, entry in out do
			if entry.Kind == "Unit" then
				units += entry.Amount
				check(entry.IsNew, "new unit flagged NEW")
			elseif entry.Kind == "Fragment" then
				fragments += entry.Amount
				check(not entry.IsNew, "fragment never NEW")
			end
		end
		check(units == 1 and fragments == 2, `unit {units} fragment {fragments} ~= 1/2`)
		local record = data.Units[PlayerDataSchema.unitKey(UNIT_ID)]
		check(record ~= nil and record.RemainingFragments == 2, "fragments stored on owned unit")
		local cards = PassProgress.summarize(out :: any)
		check(#cards == 2, "unit card and fragment card are separate")
	end

	-- 종료 정산: 기간 판정과 미정산 목록
	do
		local startAt = utc(2026, 10, 16)
		local lastSecond = utc(2026, 10, 31, 23, 59, 59)
		local endAt = utc(2026, 11, 1)
		check(PassProgress.isActive(PASS_ID, startAt), "active at start 00:00 UTC")
		check(PassProgress.isActive(PASS_ID, lastSecond), "active through end date")
		check(not PassProgress.isActive(PASS_ID, endAt), "inactive at end+1 00:00 UTC")
		check(not PassProgress.isActive(PASS_ID, startAt - 1), "inactive before start")
		check(PassProgress.getActivePassId(lastSecond) == PASS_ID, "active pass id")

		local data = newData(base + need * 5 + 3)
		check(#PassProgress.getUnsettledEndedPassIds(data, lastSecond) == 0, "not settled while active")
		local ended = PassProgress.getUnsettledEndedPassIds(data, endAt)
		check(#ended == 1 and ended[1] == PASS_ID, "ended pass listed")
		local plan = PassProgress.buildPlan(data, PASS_ID, { Kind = "Settle" })
		check(sumTimes(plan, "Free") == stepCount and sumTimes(plan, "Repeat") == 5, "settle includes last step and repeats")
		PassProgress.applyPlan(data, PASS_ID, plan)
		PassProgress.ensureRecord(data, PASS_ID).Settled = true
		check(#PassProgress.getUnsettledEndedPassIds(data, endAt) == 0, "settled pass not listed again")
		local reconciled = PlayerDataSchema.reconcile(data)
		local kept = PassProgress.getRecord(reconciled, PASS_ID)
		check(kept ~= nil and kept.Settled and kept.ClaimedRepeat == 5, "records survive reconcile")
	end

	-- 클리어 경험치: 진행 중일 때만
	do
		local data = PlayerDataSchema.createDefault()
		local passId, amount = PassProgress.addStageClearXp(data, utc(2026, 10, 20, 12))
		check(passId == PASS_ID and amount == 3, `stage clear xp {amount} to {passId}`)
		check(PassProgress.getXp(data, PASS_ID) == 3, "xp stored")
		local noneId, none = PassProgress.addStageClearXp(data, utc(2026, 11, 2))
		check(noneId == nil and none == 0, "no xp outside pass period")
	end

	-- 프리미엄 결제 영수증: 진행 중·미정산 종료 패스만 적용, 중복·정산 완료·시작 전은 보류
	do
		local during = utc(2026, 10, 20, 12)
		local data = newData(base)
		check(PassProgress.applyPremiumPurchase(data, PASS_ID, during), "premium applied during pass")
		check(PassProgress.isPremium(data, PASS_ID) and PassProgress.getXp(data, PASS_ID) == base, "premium keeps xp")
		check(not PassProgress.applyPremiumPurchase(data, PASS_ID, during), "premium twice is held")

		local fresh = PlayerDataSchema.createDefault()
		check(not PassProgress.applyPremiumPurchase(fresh, PASS_ID, utc(2026, 10, 15)), "premium before start is held")
		check(PassProgress.getRecord(fresh, PASS_ID) == nil, "held premium changes nothing")

		local ended = newData(base)
		check(PassProgress.applyPremiumPurchase(ended, PASS_ID, utc(2026, 11, 2)), "premium applied to unsettled ended pass")
		local settled = newData(base)
		PassProgress.ensureRecord(settled, PASS_ID).Settled = true
		check(not PassProgress.applyPremiumPurchase(settled, PASS_ID, utc(2026, 11, 2)), "premium on settled pass is held")
		check(not PassProgress.isPremium(settled, PASS_ID), "settled pass stays non-premium")
	end

	-- 구슬 부족 시 부분 차감 없음
	do
		local data = PlayerDataSchema.createDefault()
		data.Account.FreeOrb = 2
		data.Items.Orb = 1
		local ok = RewardGrantUtil.MinusItem(data, Constants.ItemId.Orb, 5)
		check(not ok, "orb spend fails when short")
		check(data.Account.FreeOrb == 2 and data.Items.Orb == 1, "no partial orb spend")
	end

	if #failures > 0 then
		error(`[PassTest] {#failures} failed: {table.concat(failures, " | ")}`)
	end
	print("[PassTest] passed")
end

return PassTest
