--!strict
-- Studio: require(game.ReplicatedStorage.Shared.Tests.SweepRulesTest).run()
local Shared = script.Parent.Parent
local SweepRules = require(Shared:WaitForChild("SweepRules"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))

local SweepRulesTest = {}

local function wallet(overrides: { [string]: any }): SweepRules.Wallet
	local base: SweepRules.Wallet = {
		ModeOk = true,
		StageOk = true,
		CanEnter = true,
		Stars = 5,
		CostEach = 20,
		ClearGoldEach = 62,
		PassXpEach = 3,
		FreeOrb = 30,
		PaidOrb = 100,
		Gold = 0,
		GoldMax = 100000,
		Remaining = 8,
		Limit = IngameConstants.Sweep.DailyLimit,
		DailyLeft = { 11, 12, 13, 14 },
	}
	for key, value in overrides do
		(base :: any)[key] = value
	end
	return base
end

local function request(requestId: number, count: number): SweepRules.Request
	return {
		RequestId = requestId,
		AreaId = 1,
		Stage = 3,
		Count = count,
	}
end

function SweepRulesTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	check(IngameConstants.Sweep.DailyLimit == 10, "daily sweep limit is 10 for normal and night together")
	check(SweepRules.maxCount(8, 130, 20) == 6, "130 orbs at 20 each and 8 attempts allow 6")
	check(SweepRules.maxCount(8, 130, 0) == 8, "a free stage uses the remaining daily attempts")
	check(SweepRules.maxCount(0, 1000, 0) == 0, "no attempts left cannot sweep a free stage")
	check(SweepRules.remainingAttempts(20261105, 10, 20261105, 10) == 0, "the same UTC date keeps the used count")
	check(SweepRules.remainingAttempts(20261105, 10, 20261106, 10) == 10, "the next UTC date clears the used count")
	check(SweepRules.stepCount(1, 6, -1) == 1, "minus stops at one")
	check(SweepRules.stepCount(6, 6, 1) == 6, "plus stops at the maximum")
	check(SweepRules.stepCount(1, 6, 1) == 2, "plus increases inside the range")

	local normal = wallet({ Stars = 4, FreeOrb = 30, PaidOrb = 100 })
	local night = wallet({ Stars = 5, FreeOrb = 30, PaidOrb = 100 })
	local denied = SweepRules.tryExecute(normal, {}, request(1, 1), 8)
	check(denied.Ok == false and denied.Reason == "stars", "four stars cannot sweep")
	check(denied.Wallet == normal and normal.FreeOrb == 30, "a rejected sweep does not spend orbs")
	local accepted = SweepRules.tryExecute(night, {}, request(2, 1), 8)
	check(accepted.Ok == true and accepted.Receipt ~= nil and accepted.Receipt.Count == 1, "five stars can sweep")
	local wrongMode = SweepRules.tryExecute(wallet({ ModeOk = false, Stars = 5 }), {}, request(3, 1), 8)
	check(wrongMode.Reason == "mode", "a non normal or night stage is rejected even with five stars")

	local full = wallet({})
	local tooMany = SweepRules.tryExecute(full, {}, request(4, 7), 8)
	check(tooMany.Ok == false and tooMany.Reason == "orbs", "seven is above the payable maximum of six")
	check(tooMany.Wallet == full and full.PaidOrb == 100 and #tooMany.Receipts == 0, "an unaffordable count is not reduced and run")
	local six = SweepRules.tryExecute(full, {}, request(5, 6), 8)
	check(six.Ok == true and six.Receipt ~= nil, "six is the payable maximum")
	check(six.Receipt ~= nil and six.Receipt.OrbSpent == 120, "six sweeps cost 120 orbs")
	check(six.Wallet.FreeOrb == 0 and six.Wallet.PaidOrb == 10, "free orbs are spent before paid orbs")
	check(six.Receipt ~= nil and six.Receipt.Gold == 62 * 6 and six.Receipt.PassXp == 3 * 6, "gold and pass XP are granted once per sweep")
	check(six.Receipt ~= nil and #six.Receipt.DailyRewardIds == 4, "only the four remaining daily steps are granted")
	check(#six.Wallet.DailyLeft == 0, "later sweeps see the daily steps as claimed")

	local again = SweepRules.tryExecute(six.Wallet, six.Receipts, request(5, 6), 8)
	check(again.Duplicate == true and again.Wallet == six.Wallet, "the same request returns the stored result")
	check(again.Receipt == six.Receipt, "a lost response can be read again")
	check(again.Wallet.PaidOrb == 10, "reading the stored result does not spend again")

	local noPass = wallet({ PassXpEach = 0, DailyLeft = {} })
	local preview = SweepRules.quote(noPass, 5)
	local paid = SweepRules.tryExecute(noPass, {}, request(6, preview.Shown), 8)
	check(preview.PassXp == 0 and preview.DailyDone == true, "an inactive pass and finished dailies show as nothing due")
	check(paid.Receipt ~= nil and paid.Receipt.PassXp == preview.PassXp and #paid.Receipt.DailyRewardIds == 0, "the grant matches the preview")

	local capped = wallet({ Gold = 990, GoldMax = 1000, ClearGoldEach = 20, PassXpEach = 15, DailyLeft = { 21, 22 } })
	local cappedPreview = SweepRules.quote(capped, 2)
	local cappedRun = SweepRules.tryExecute(capped, {}, request(7, 2), 8)
	check(cappedPreview.Gold == 10 and cappedRun.Receipt ~= nil and cappedRun.Receipt.Gold == 10, "gold preview uses the same cap as the grant")
	check(cappedPreview.PassXp == 30 and cappedRun.Receipt ~= nil and cappedRun.Receipt.PassXp == 30, "pass preview uses the same per-clear amount")
	check(cappedRun.Receipt ~= nil and cappedRun.Receipt.DailyRewardIds[1] == 21 and cappedRun.Receipt.DailyRewardIds[2] == 22, "daily rewards stay in order")

	local shrunk = SweepRules.quote(wallet({ FreeOrb = 0, PaidOrb = 40, Remaining = 8 }), 6)
	check(shrunk.MaxCount == 2 and shrunk.Shown == 2 and shrunk.TotalCost == 40, "a smaller balance lowers the selected count and cost before another run")

	local broken = SweepRules.tryExecute(wallet({ StageOk = false }), {}, request(8, 1), 8)
	check(broken.Reason == "stage" and broken.Wallet.FreeOrb == 30, "a missing stage is rejected before spending")
	local fractional = SweepRules.tryExecute(wallet({}), {}, request(9, 1.5), 8)
	check(fractional.Reason == "count" and fractional.Wallet.PaidOrb == 100, "a fractional count is rejected")

	local studioOk, studioErr = pcall(function()
		local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
		local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
		local Enums = require(Shared:WaitForChild("Enums"))
		local SweepContext = require(Shared:WaitForChild("SweepContext"))
		local fresh = PlayerDataSchema.reconcile({})
		check(fresh.Account.SweepCount == 0 and fresh.Account.SweepDate == 0 and #fresh.Account.SweepReceipts == 0, "old saves receive empty sweep fields")
		local kept = PlayerDataSchema.reconcile({
			Account = {
				SweepCount = 4,
				SweepDate = 20261105,
				SweepReceipts = {
					{
						RequestId = 9,
						AreaId = 1,
						Stage = 3,
						Count = 2,
						Gold = 10,
						PassXp = 5,
						OrbSpent = 40,
						Remaining = 6,
						Limit = 10,
						DailyRewardIds = { 11 },
						Bonus = { { Id = 2, Kind = "Clear" } },
					},
				},
			},
		})
		check(kept.Account.SweepCount == 4 and kept.Account.SweepReceipts[1].RequestId == 9, "saved sweep count and receipts survive reconcile")
		check(kept.Account.SweepReceipts[1].Bonus[1].Kind == "Clear", "saved bonus rewards survive reconcile")

		local normalIds = AreaData.getAreaIdsByType(Enums.AreaType.Normal)
		local normalId = normalIds[1]
		local _paired, nightId = AreaData.getModePair(normalId :: number)
		check(normalId ~= nil and nightId ~= nil, "normal and night are separate areas")
		if normalId ~= nil and nightId ~= nil then
			local data = PlayerDataSchema.createDefault()
			for starIndex = 1, 4 do
				PlayerDataSchema.EarnStar(data, PlayerDataSchema.areaKey(normalId), 1, starIndex)
			end
			for starIndex = 1, 5 do
				PlayerDataSchema.EarnStar(data, PlayerDataSchema.areaKey(nightId), 1, starIndex)
			end
			check(SweepContext.countStars(data, normalId, 1) == 4, "normal stars stay on the normal area")
			check(SweepContext.countStars(data, nightId, 1) == 5, "night stars stay on the night area")
			local now = 1_700_000_000
			local normalWallet = SweepContext.wallet(data, normalId, 1, now, 20231114)
			local nightWallet = SweepContext.wallet(data, nightId, 1, now, 20231114)
			check(normalWallet.Stars == 4 and SweepRules.blockReason(normalWallet) == "stars", "four normal stars block that mode only")
			check(nightWallet.Stars == 5 and SweepRules.blockReason(nightWallet) ~= "stars", "five night stars are not blocked as four")
		end
		local elementIds = AreaData.getAreaIdsByType(Enums.AreaType.Element)
		local elementId = elementIds[1]
		if elementId ~= nil then
			local elementWallet = SweepContext.wallet(PlayerDataSchema.createDefault(), elementId, 1, 1_700_000_000, 20231114)
			check(elementWallet.ModeOk == false, "element dungeons are not sweep targets")
		end
	end)
	if not studioOk then
		local message = tostring(studioErr)
		-- 명령줄 실행에는 DataModel 이 없습니다. Studio 에서는 같은 검사가 저장 데이터와 지역 별을 확인합니다.
		local outsideStudio = string.find(message, "GetService", 1, true) ~= nil
			or string.find(message, "WaitForChild", 1, true) ~= nil
		check(outsideStudio, `studio data check failed: {message}`)
	end

	if #failures > 0 then
		error(`[SweepRulesTest] {#failures} failed: {table.concat(failures, " | ")}`)
	end
	print("[SweepRulesTest] passed")
end

return SweepRulesTest
