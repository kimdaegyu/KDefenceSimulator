--!strict
-- Studio: require(game.ReplicatedStorage.Shared.Tests.ElementDungeonRewardTest).run()
local Shared = script.Parent.Parent
local Util = Shared:WaitForChild("Util")

local ElementDungeonProgress = require(Shared:WaitForChild("ElementDungeonProgress"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

local ElementDungeonRewardTest = {}

function ElementDungeonRewardTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	-- 1970-01-01 00:00 UTC 는 목요일이고, 그 주 월요일은 1969-12-29 입니다.
	check(TimeUtil.getUtcWeekStartUnix(0) == -3 * 86400, "epoch week starts on 1969-12-29")
	check(TimeUtil.getNextUtcWeekResetUnix(0) == 4 * 86400, "epoch next reset is 1970-01-05")
	check(TimeUtil.getUtcWeekId(4 * 86400) == 19700105, "1970-01-05 is week 19700105")
	check(TimeUtil.getUtcWeekId(4 * 86400 - 1) == 19691229, "the second before Monday stays in the previous week")

	local tuesday = DateTime.fromUniversalTime(2026, 10, 27, 15, 0, 0, 0).UnixTimestamp
	check(TimeUtil.getUtcWeekId(tuesday) == 20261026, "2026-10-27 belongs to Monday 2026-10-26")
	local nextMonday = DateTime.fromUniversalTime(2026, 11, 2, 0, 0, 0, 0).UnixTimestamp
	check(TimeUtil.getNextUtcWeekResetUnix(tuesday) == nextMonday, "next reset is 2026-11-02 00:00 UTC")

	local data = PlayerDataSchema.createDefault()
	local currentUnix = tuesday
	local previousUnix = DateTime.fromUniversalTime(2026, 10, 19, 12, 0, 0, 0).UnixTimestamp
	ElementDungeonProgress.markClaimed(data, 1001, 1, previousUnix)
	ElementDungeonProgress.markCleared(data, 1001, 1, previousUnix)
	ElementDungeonProgress.markClaimed(data, 1002, 4, currentUnix)
	ElementDungeonProgress.roll(data, currentUnix)

	check(not ElementDungeonProgress.isClaimed(data, 1001, 1, currentUnix), "previous week claim does not count")
	check(not ElementDungeonProgress.isCleared(data, 1001, 1, currentUnix), "previous week clear does not count")
	check(ElementDungeonProgress.getClearedStage(data, 1001, currentUnix) == 0, "an uncleared dungeon sign reads stage 0")
	check(ElementDungeonProgress.isClaimed(data, 1002, 4, currentUnix), "another area in the current week is kept")

	ElementDungeonProgress.markCleared(data, 1001, 3, currentUnix)
	ElementDungeonProgress.markClaimed(data, 1001, 2, currentUnix)
	ElementDungeonProgress.markClaimed(data, 1001, 3, currentUnix)
	check(ElementDungeonProgress.isCleared(data, 1001, 3, currentUnix), "played stage is cleared")
	check(ElementDungeonProgress.getClearedStage(data, 1001, currentUnix) == 3, "the sign uses the highest cleared stage")
	check(not ElementDungeonProgress.isCleared(data, 1001, 2, currentUnix), "rewarded lower stage is not a played clear")
	check(ElementDungeonProgress.isClaimed(data, 1001, 2, currentUnix), "lower stage claim is separate")
	check(not ElementDungeonProgress.isClaimed(data, 1001, 1, currentUnix), "unmarked stage stays unclaimed")

	local reconciled = PlayerDataSchema.reconcile({})
	check(reconciled.ElementDungeons.Areas ~= nil, "missing element record reconciles")
	check(reconciled.ElementDungeons.LastSettlement.MatchId == "", "missing settlement reconciles empty")
	check(not ElementDungeonProgress.hasPlayedAnyGuideArea(reconciled), "a new account has not played a guide dungeon")

	local legacy = PlayerDataSchema.reconcile({
		ElementDungeons = {
			Areas = {
				Area_1001 = { WeekId = 20261019, Cleared = { ["1"] = true }, Claimed = {} },
				Area_1003 = { WeekId = 20261019, Cleared = {}, Claimed = {} },
			},
		},
	})
	check(legacy.ElementDungeons.Areas.Area_1001.Played == true, "a stored clear restores play experience")
	check(legacy.ElementDungeons.Areas.Area_1003.Played ~= true, "an empty weekly record is not play experience")
	check(ElementDungeonProgress.hasPlayedAnyGuideArea(legacy), "one restored guide area hides the prompt")
	ElementDungeonProgress.roll(legacy, nextMonday)
	check(legacy.ElementDungeons.Areas.Area_1001.Played == true, "weekly reset keeps restored play experience")
	check(not ElementDungeonProgress.isCleared(legacy, 1001, 1, nextMonday), "weekly reset still clears the stage flag")

	local kept = PlayerDataSchema.reconcile({
		ElementDungeons = {
			Areas = {
				Area_1002 = { WeekId = 20261102, Cleared = {}, Claimed = {}, Played = true },
			},
		},
	})
	ElementDungeonProgress.roll(kept, nextMonday)
	check(kept.ElementDungeons.Areas.Area_1002.Played == true, "an explicit play record survives the weekly reset")

	local failedRun = PlayerDataSchema.createDefault()
	ElementDungeonProgress.markPlayed(failedRun, 1004, currentUnix)
	check(not ElementDungeonProgress.isCleared(failedRun, 1004, 1, currentUnix), "starting play is not a clear")
	ElementDungeonProgress.roll(failedRun, nextMonday)
	check(ElementDungeonProgress.hasPlayedAnyGuideArea(failedRun), "a failed run stays recorded after the weekly reset")

	local otherDungeon = PlayerDataSchema.createDefault()
	ElementDungeonProgress.markPlayed(otherDungeon, 1006, currentUnix)
	check(not ElementDungeonProgress.hasPlayedAnyGuideArea(otherDungeon), "an area outside 1001-1005 does not count")

	if #failures == 0 then
		print("[ElementDungeonRewardTest] ok")
		return
	end
	error(`[ElementDungeonRewardTest] {#failures} failed: {table.concat(failures, " | ")}`)
end

return ElementDungeonRewardTest
