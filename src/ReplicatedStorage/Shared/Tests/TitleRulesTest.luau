--!strict
-- Studio Command Bar: require(game.ReplicatedStorage.Shared.Tests.TitleRulesTest).run()
local TitleRules = require(script.Parent.Parent:WaitForChild("TitleRules"))

local TitleRulesTest = {}

local function record(): TitleRules.TitleRecord
	return {
		ClearIds = {},
		RewardGranted = {},
		Unseen = {},
		Pending = {},
		BadgeGranted = {},
		EquippedTitle = 0,
	}
end

local function row(id: number, stage: number, rewardId: number): TitleRules.CatalogRow
	return {
		Id = id,
		TitleKey = "",
		Stage = stage,
		RewardId = rewardId,
	}
end

local function line(titleId: number, rewardId: number, amount: number?): TitleRules.GrantLine
	return {
		TitleId = titleId,
		RewardId = rewardId,
		Kind = "Item",
		Id = 16,
		Amount = amount or 5,
	}
end

function TitleRulesTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	local catalog = { row(2, 1203, 1603), row(1, 803, 1603), row(3, 803, 1603) }
	local always = function(_id: number): boolean
		return true
	end
	local never = function(_id: number): boolean
		return false
	end

	local calls = 0
	local paidRewards = {}
	local function countingGrant(titleId: number, rewardId: number): { TitleRules.GrantLine }?
		calls += 1
		table.insert(paidRewards, `{titleId}:{rewardId}`)
		return { line(titleId, rewardId) }
	end

	local first = record()
	local granted = TitleRules.applyStageClear(first, 803, 100, catalog, always, always, countingGrant)
	check(#granted == 2, "stage 803 grants both titles")
	check(granted[1].TitleId == 1 and granted[2].TitleId == 3, "same stage titles stay in id order")
	check(TitleRules.owns(first, 1) and TitleRules.owns(first, 3), "both titles are owned")
	check(not TitleRules.owns(first, 2), "stage 1203 title is not owned")
	check(TitleRules.rewardGranted(first, 1) and TitleRules.rewardGranted(first, 3), "each title records its own reward")
	check(TitleRules.unseenCount(first) == 2, "both new titles stay unseen")
	check(first.EquippedTitle == 0, "grant does not equip")
	check(calls == 2, "same reward id is granted once per title")
	check(paidRewards[1] == "1:1603" and paidRewards[2] == "3:1603", "reward id is not a global dedupe key")

	local againCalls = 0
	TitleRules.applyStageClear(first, 803, 200, catalog, always, always, function()
		againCalls += 1
		return { line(1, 1603) }
	end)
	check(againCalls == 0, "repeat settlement does not grant again")
	check(TitleRules.unseenCount(first) == 2, "repeat settlement does not acknowledge")

	local other = record()
	local otherCalls = 0
	TitleRules.applyStageClear(other, 804, 100, catalog, always, always, function()
		otherCalls += 1
		return { line(1, 1603) }
	end)
	check(otherCalls == 0 and TitleRules.unseenCount(other) == 0, "a different stage sheet id does not match")

	local failed = record()
	local failedCalls = 0
	local failedGrant = TitleRules.applyStageClear(failed, 803, 100, catalog, always, always, function()
		failedCalls += 1
		return nil
	end)
	check(#failedGrant == 0 and failedCalls == 2, "failed reward is attempted and not shown as granted")
	check(not TitleRules.owns(failed, 1) and not TitleRules.rewardGranted(failed, 1), "failed reward does not record ownership")
	check(failed.Pending["1"] == true and failed.Pending["3"] == true, "failed reward stays pending")

	local recoveredCalls = 0
	TitleRules.applyStageClear(failed, 803, 120, catalog, always, always, function(titleId, rewardId)
		recoveredCalls += 1
		return { line(titleId, rewardId) }
	end)
	check(recoveredCalls == 2 and TitleRules.owns(failed, 1) and failed.Pending["1"] == nil, "pending retry grants once")

	local bad = record()
	local badCalls = 0
	TitleRules.applyStageClear(bad, 803, 100, catalog, never, always, function()
		badCalls += 1
		return { line(1, 1603) }
	end)
	check(badCalls == 0 and not TitleRules.owns(bad, 1) and bad.Pending["1"] == true, "bad stage reference is not completed")

	local partial = record()
	partial.ClearIds["1"] = 50
	local partialUnseen = false
	TitleRules.applyStageClear(partial, 803, 100, catalog, always, always, function(titleId, rewardId)
		if titleId == 1 then
			partialUnseen = partial.Unseen["1"] == true
		end
		return { line(titleId, rewardId) }
	end)
	check(TitleRules.rewardGranted(partial, 1) and partial.Unseen["1"] ~= true, "recovery does not mark an owned title unseen")
	check(partialUnseen == false, "owned recovery reads the existing unseen flag")

	local seen = record()
	seen.ClearIds["1"] = 10
	seen.ClearIds["3"] = 10
	seen.Unseen["1"] = true
	seen.Unseen["3"] = true
	seen.RewardGranted["1"] = true
	check(TitleRules.acknowledge(seen, 1) == "ok" and not TitleRules.isUnseen(seen, 1), "direct ack clears one title")
	check(TitleRules.isUnseen(seen, 3), "other unseen titles stay")
	check(TitleRules.acknowledge(seen, 9) == "unowned" and TitleRules.isUnseen(seen, 3), "unowned ack is rejected")
	check(TitleRules.acknowledge(seen, 1) == "ok" and not TitleRules.rewardGranted(seen, 3), "duplicate ack does not grant")
	check(TitleRules.acknowledge(seen, 0) == "invalid", "ack id 0 is invalid")

	local gear = record()
	gear.ClearIds["1"] = 10
	check(TitleRules.equip(gear, 1, never) == "missing" and gear.EquippedTitle == 0, "unknown title cannot be equipped")
	check(TitleRules.equip(gear, 3, always) == "unowned" and gear.EquippedTitle == 0, "unowned title cannot be equipped")
	check(TitleRules.equip(gear, 1, always) == "ok" and gear.EquippedTitle == 1, "owned title equips")
	check(TitleRules.isUnseen(gear, 1) == false, "equip does not invent unseen")
	gear.Unseen["1"] = true
	check(TitleRules.equip(gear, 0, always) == "ok" and gear.EquippedTitle == 0, "unequip clears the equipped id")
	check(TitleRules.isUnseen(gear, 1), "unequip does not acknowledge")
	gear.EquippedTitle = 99
	check(TitleRules.sanitizeEquipped(gear, always) and gear.EquippedTitle == 0, "invalid equipped id is cleared")
	gear.EquippedTitle = 1
	check(not TitleRules.sanitizeEquipped(gear, always) and gear.EquippedTitle == 1, "owned equipped id stays")

	local ids = { 1, 2, 3 }
	local empty = record()
	check(TitleRules.defaultSelection(ids, empty) == 1, "empty account selects the first title")
	check(TitleRules.unseenCount(empty) == 0 and empty.EquippedTitle == 0, "default account has no notice and no equip")
	empty.ClearIds["3"] = 10
	check(TitleRules.defaultSelection(ids, empty) == 3, "selection prefers the first owned title")
	empty.EquippedTitle = 1
	empty.ClearIds["1"] = 10
	check(TitleRules.defaultSelection(ids, empty) == 1, "selection prefers the equipped title")
	check(TitleRules.unseenCount(empty) == 0, "automatic selection does not count as acknowledgement")

	check(TitleRules.decideRequest(nil, 1) == "apply", "first request applies")
	check(TitleRules.decideRequest(4, 4) == "duplicate", "same request id is duplicate")
	check(TitleRules.decideRequest(4, 3) == "stale", "older request id is stale")
	check(TitleRules.decideRequest(4, 0) == "invalid", "non-positive request id is invalid")
	local times = {}
	local allowed = true
	for index = 1, TitleRules.RATE_MAX_REQUESTS do
		allowed, times = TitleRules.allowRequest(times, index * 0.1)
		check(allowed, `request {index} inside the window is allowed`)
	end
	allowed, times = TitleRules.allowRequest(times, 0.2)
	check(not allowed, "request over the window limit is rejected")
	allowed, times = TitleRules.allowRequest(times, 3)
	check(allowed, "request after the window is allowed")

	local encoded = TitleRules.formatGrants({ line(1, 1603, 5), line(3, 1603, 5) })
	local decoded = TitleRules.parseGrants(encoded)
	check(#decoded == 2 and decoded[1].TitleId == 1 and decoded[2].Amount == 5, "grant attribute roundtrip")
	local mixed = TitleRules.parseGrants("1,1603,Item,16,5;nope;2,1603,Fragment,9,1")
	check(#mixed == 2 and mixed[2].Kind == "Fragment", "malformed grant tokens are dropped")
	check(#TitleRules.parseGrants("") == 0 and #TitleRules.parseGrants(nil) == 0, "empty grant attribute is hidden")
	check(TitleRules.resolvedTitle("", "삶을 마주한 자", "이름 미설정") == "이름 미설정", "empty title key does not use desc")
	check(TitleRules.resolvedTitle("Title.A", "Title.A", "unset") == "unset", "missing translation uses the safe label")
	check(TitleRules.resolvedTitle("Title.A", "Keeper", "unset") == "Keeper", "a real translation is shown")

	local badgeRecord = record()
	badgeRecord.ClearIds["1"] = 10
	badgeRecord.ClearIds["2"] = 10
	local badgeLinks = {
		{ TitleId = 2, BadgeId = 200 },
		{ TitleId = 1, BadgeId = 100 },
		{ TitleId = 3, BadgeId = 300 },
		{ TitleId = 4, BadgeId = 0 },
	}
	local pendingBadges = TitleRules.badgesToAward(badgeRecord, badgeLinks)
	check(#pendingBadges == 2 and pendingBadges[1].TitleId == 1 and pendingBadges[2].BadgeId == 200, "owned titles with a badge are awarded in id order")
	check(TitleRules.markBadgeGranted(badgeRecord, 1), "badge grant is recorded")
	check(#TitleRules.badgesToAward(badgeRecord, badgeLinks) == 1, "a recorded badge is not requested again")
	check(not TitleRules.markBadgeGranted(badgeRecord, 3), "an unowned title cannot record a badge")

	local schemaOk, schemaOrError = pcall(function()
		local PlayerDataSchema = require(script.Parent.Parent:WaitForChild("PlayerDataSchema"))
		local data = PlayerDataSchema.reconcile({})
		check(data.Account.EquippedTitle == 0, "missing save equips nothing")
		check(next(data.Achievements.ClearIds) == nil, "missing save owns nothing")
		check(next(data.Achievements.Unseen) == nil, "missing save has no unseen titles")
		check(next(data.Achievements.Pending) == nil, "missing save has no pending grants")
		check(next(data.Achievements.BadgeGranted) == nil, "missing save has no granted badges")
		check(data.Items.Gold == 0, "title migration does not invent currency")
		local kept = PlayerDataSchema.reconcile({
			Items = { Gold = 25 },
			Achievements = { ClearIds = { ["1"] = 10 } },
			Account = { EquippedTitle = 1 },
		})
		check(kept.Items.Gold == 25, "existing currency is kept")
		check(kept.Achievements.ClearIds["1"] == 10, "existing title ownership is kept")
		check(kept.Achievements.RewardGranted["1"] ~= true, "old ownership does not pretend the reward was granted")
		check(kept.Account.EquippedTitle == 1, "existing equipped id is kept for the loader to validate")
	end)
	check(schemaOk, `schema defaults: {schemaOrError}`)

	if #failures > 0 then
		error(`[TitleRulesTest] {#failures} failed\n- {table.concat(failures, "\n- ")}`)
	end
	print(`[TitleRulesTest] passed`)
	return true
end

return TitleRulesTest
