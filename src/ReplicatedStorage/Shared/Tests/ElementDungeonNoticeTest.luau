--!strict
-- Studio: require(game.ReplicatedStorage.Shared.Tests.ElementDungeonNoticeTest).run()
local Shared = script.Parent.Parent
local ElementDungeonNotice = require(Shared:WaitForChild("ElementDungeonNotice"))

local ElementDungeonNoticeTest = {}

function ElementDungeonNoticeTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	local stages = {}
	for stageId = 1, 20 do
		table.insert(stages, stageId)
	end

	local claimedFirst = { [1] = true }
	local selectedThird = ElementDungeonNotice.describeGrant(stages, 3, function(stageId: number)
		return claimedFirst[stageId] == true
	end)
	if selectedThird.Kind == "Range" then
		check(selectedThird.From == 2 and selectedThird.To == 3 and selectedThird.Stage == 3, "stage 3 with stage 1 claimed grants 2~3")
	else
		check(false, "stage 3 with stage 1 claimed grants 2~3")
	end

	local none = ElementDungeonNotice.describeGrant(stages, 3, function()
		return false
	end)
	if none.Kind == "Range" then
		check(none.From == 1 and none.To == 3, "nothing claimed is 1~3")
	else
		check(false, "nothing claimed is 1~3")
	end

	local all = ElementDungeonNotice.describeGrant(stages, 3, function(stageId: number)
		return stageId <= 3
	end)
	check(all.Kind == "AllClaimed", "all through the selection are claimed")

	local gap = ElementDungeonNotice.describeGrant(stages, 3, function(stageId: number)
		return stageId == 2
	end)
	if gap.Kind == "Count" then
		check(gap.Count == 2, "a hole is a count, not 1~3")
	else
		check(false, "a hole is a count, not 1~3")
	end

	local only = ElementDungeonNotice.describeGrant(stages, 1, function()
		return false
	end)
	if only.Kind == "One" then
		check(only.Only == 1, "a single pending stage stays one stage")
	else
		check(false, "a single pending stage stays one stage")
	end

	local week = ElementDungeonNotice.formatRemaining((5 * 24 * 60 * 60) + (6 * 60 * 60) + (24 * 60))
	check(week.Digits == "5:06:24" and week.Unit == "Days", "5 days 6 hours 24 minutes")

	local dayBoundary = ElementDungeonNotice.formatRemaining(24 * 60 * 60)
	check(dayBoundary.Digits == "1:00:00" and dayBoundary.Unit == "Days", "24 hours uses days")

	local underDay = ElementDungeonNotice.formatRemaining((24 * 60 * 60) - 1)
	check(underDay.Digits == "23:59:59" and underDay.Unit == "Clock", "under 24 hours uses a clock")

	local zero = ElementDungeonNotice.formatRemaining(-4)
	check(zero.Digits == "00:00:00" and zero.Unit == "Clock", "negative time stays at zero")

	if #failures > 0 then
		error(table.concat(failures, "\n"))
	end
	print(`[ElementDungeonNoticeTest] passed`)
end

return ElementDungeonNoticeTest
