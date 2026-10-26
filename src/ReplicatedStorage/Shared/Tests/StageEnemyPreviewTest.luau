--!strict
-- Studio Client Command Bar: require(game.ReplicatedStorage.Shared.Tests.StageEnemyPreviewTest).run()
local Shared = script.Parent.Parent
local StageEnemyPreview = require(Shared:WaitForChild("Util"):WaitForChild("StageEnemyPreview"))

local StageEnemyPreviewTest = {}

function StageEnemyPreviewTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	local function slotText(slots: { StageEnemyPreview.EnemySlot }): string
		local parts = {}
		for _, slot in slots do
			table.insert(parts, `{if slot.IsBoss then "B" else "N"}{slot.UnitId}`)
		end
		return table.concat(parts, ",")
	end

	local noBoss = StageEnemyPreview.build({
		BossId = 0,
		SummonUnits = { 101, 111 },
	})
	check(slotText(noBoss) == "N101,N111", "empty boss id has no boss slot")

	local withBoss = StageEnemyPreview.build({
		BossId = 102,
		SummonUnits = { 101, 102, 103 },
	})
	check(slotText(withBoss) == "B102,N101,N102,N103", "boss stays first and is not merged with the same normal id")

	local sameId = StageEnemyPreview.build({
		BossId = 101,
		SummonUnits = { 101, 115 },
	})
	check(slotText(sameId) == "B101,N101,N115", "boss and normal keep separate slots for the same unit id")
	check(sameId[1].IsBoss ~= sameId[2].IsBoss, "shared unit id still has both roles")

	local duplicateNormals = StageEnemyPreview.build({
		BossId = 101,
		SummonUnits = { 115, 101, 115, 103, 101 },
	})
	check(slotText(duplicateNormals) == "B101,N115,N101,N103", "normal duplicates keep the first order only")

	local missing = StageEnemyPreview.build(nil)
	check(#missing == 0, "missing stage has no slots")

	local eightPlusBoss = StageEnemyPreview.build({
		BossId = 999,
		SummonUnits = { 1, 2, 3, 4, 5, 6, 7, 8 },
	})
	check(#eightPlusBoss == 9 and eightPlusBoss[1].UnitId == 999 and eightPlusBoss[1].IsBoss, "eight normals plus a different boss stay nine slots")
	check(eightPlusBoss[9].UnitId == 8 and not eightPlusBoss[9].IsBoss, "the last normal is not dropped or merged")

	local eightPlusSameBoss = StageEnemyPreview.build({
		BossId = 1,
		SummonUnits = { 1, 2, 3, 4, 5, 6, 7, 8 },
	})
	check(
		#eightPlusSameBoss == 9 and eightPlusSameBoss[1].IsBoss and not eightPlusSameBoss[2].IsBoss and eightPlusSameBoss[2].UnitId == 1,
		"a boss that shares a normal unit id still uses its own slot"
	)

	check(StageEnemyPreview.columnCount(0) == 4, "empty grid keeps the 4 column mockup")
	check(StageEnemyPreview.columnCount(8) == 4, "eight slots stay 4 columns")
	check(StageEnemyPreview.columnCount(9) == 5, "nine slots use 5 columns")

	if #failures > 0 then
		error(table.concat(failures, "\n"))
	end
	print("[StageEnemyPreviewTest] passed")
end

return StageEnemyPreviewTest
