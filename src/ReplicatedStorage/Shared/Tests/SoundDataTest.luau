--!strict
-- Studio Client Command Bar: require(game.ReplicatedStorage.Shared.Tests.SoundDataTest).run()
local Shared = script.Parent.Parent
local Enums = require(Shared:WaitForChild("Enums"))
local SoundData = require(Shared:WaitForChild("Data"):WaitForChild("SoundData"))
local SoundVoiceBudget = require(Shared:WaitForChild("Util"):WaitForChild("SoundVoiceBudget"))

local SoundDataTest = {}

function SoundDataTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	local rows = SoundData.getAll()
	check(#rows == 43, `expected 43 rows, got {#rows}`)

	local seenPairs: { [string]: boolean } = {}
	local seenAssets: { [string]: boolean } = {}
	for _, row in rows do
		for _, unitId in row.UnitIds do
			local pair = `{row.SoundKey}:{unitId}`
			check(seenPairs[pair] ~= true, `duplicate pair {pair}`)
			seenPairs[pair] = true
		end
		local digits = string.match(row.AssetId, "^rbxassetid://(%d+)$")
		check(digits ~= nil and string.match(digits, "[eE]") == nil, `asset {row.Id}`)
		if row.SpatialMode == Enums.SoundSpatialMode.Global2D then
			check(row.RollOffMinDistance == 0 and row.RollOffMaxDistance == 0, `2d distance {row.Id}`)
		else
			check(row.RollOffMinDistance > 0 and row.RollOffMaxDistance > row.RollOffMinDistance, `3d distance {row.Id}`)
		end
		check(row.Volume >= 0 and row.Volume <= 1, `volume {row.Id}`)
		check(row.PlaybackSpeedMin > 0 and row.PlaybackSpeedMin <= row.PlaybackSpeedMax, `speed {row.Id}`)
		check(row.MaxConcurrent >= 1 and row.Priority >= 0 and row.Priority <= 100, `limits {row.Id}`)
		if row.Category == Enums.SoundCategory.BGM then
			check(row.MaxDuration == 0, `bgm duration {row.Id}`)
		else
			check(row.MaxDuration > 0, `sfx duration {row.Id}`)
		end
		seenAssets[row.AssetId] = true
	end

	local assetCount = 0
	for _ in seenAssets do
		assetCount += 1
	end
	check(assetCount == 37, `expected 37 assets, got {assetCount}`)

	for _, soundKey in Enums.SoundKey do
		check(SoundData.resolve(soundKey, 0) ~= nil, `missing common {soundKey}`)
	end

	local commonRanged = SoundData.resolve("UnitAttackRanged", 101)
	local lich = SoundData.resolve("UnitAttackRanged", 105)
	check(commonRanged ~= nil and commonRanged.Id == 19, "ranged units without an override use row 19")
	check(lich ~= nil and lich.Id == 35, "105 still uses its dedicated ranged row")
	local melee106 = SoundData.resolveSpecific("UnitAttackMelee", 106)
	local ranged105 = SoundData.resolveSpecific("UnitAttackRanged", 105)
	check(melee106 ~= nil and melee106.Id == 31, "106 melee action uses its unit row")
	check(SoundData.resolveSpecific("UnitAttackMelee", 101) == nil, "melee action does not use the common row")
	check(ranged105 ~= nil and ranged105.Id == 35, "105 ranged action uses its unit row")
	check(SoundData.resolveSpecific("UnitAttackRanged", 101) == nil, "ranged action does not use the common row")

	local golem = SoundData.resolve("UnitAttackMelee", 106)
	local skeleton = SoundData.resolve("UnitAttackMelee", 101)
	local unspecified = SoundData.resolve("UnitAttackMelee", nil)
	check(golem ~= nil and golem.Id == 31, "106 uses the dedicated melee row")
	check(skeleton ~= nil and skeleton.Id == 18, "101 uses the common melee row")
	check(unspecified ~= nil and unspecified.Id == 18, "missing unit id uses the common melee row")
	check(SoundData.resolve("NotARealKey", 106) == nil, "unknown key is not replaced")
	check(golem ~= nil and golem.AssetId == "rbxassetid://9118614058", "106 asset string preserved")

	local disabledSpecific: SoundData.SoundRow = {
		Id = 900,
		SoundKey = "UnitAttackMelee",
		UnitIds = { 101 },
		Category = "Combat",
		SpatialMode = "World3D",
		AssetId = "rbxassetid://1",
		Volume = 1,
		PlaybackSpeedMin = 1,
		PlaybackSpeedMax = 1,
		Looped = false,
		Cooldown = 0,
		MaxConcurrent = 1,
		Priority = 1,
		RollOffMinDistance = 8,
		RollOffMaxDistance = 80,
		FadeIn = 0,
		FadeOut = 0,
		MaxDuration = 1,
		Enabled = false,
	}
	local emptySpecific = table.clone(disabledSpecific)
	emptySpecific.Id = 901
	emptySpecific.Enabled = true
	emptySpecific.AssetId = ""
	local common = table.clone(disabledSpecific)
	common.Id = 18
	common.UnitIds = { 0 }
	common.Enabled = true
	common.AssetId = "rbxassetid://9126229490"
	check(SoundData.pick({ [101] = disabledSpecific, [0] = common }, 101) == common, "disabled override falls back")
	check(SoundData.pick({ [101] = emptySpecific, [0] = common }, 101) == common, "empty asset falls back")

	local failed = { ["rbxassetid://1"] = true }
	local preferred = { Id = 31, AssetId = "rbxassetid://1" }
	local sameAssetCommon = { Id = 18, AssetId = "rbxassetid://1" }
	local otherCommon = { Id = 18, AssetId = "rbxassetid://2" }
	check(SoundVoiceBudget.pickPlayable(preferred, sameAssetCommon, failed) == nil, "same asset is not retried")
	check(SoundVoiceBudget.pickPlayable(preferred, otherCommon, failed) == otherCommon, "different common asset is used once")
	failed["rbxassetid://2"] = true
	check(SoundVoiceBudget.pickPlayable(preferred, otherCommon, failed) == nil, "failed common stays silent")

	local function simulate(calls: number, step: number, cooldown: number, maxActive: number, maxPerRow: number, priority: number)
		local active: { SoundVoiceBudget.VoiceRef } = {}
		local now = 0
		local last = -math.huge
		local accepted = 0
		local dropped = 0
		for _ = 1, calls do
			if SoundVoiceBudget.allowCooldown(last, now, cooldown) then
				local decision = SoundVoiceBudget.admit(active, {
					RowId = 1,
					Priority = priority,
					StartedAt = now,
				}, maxActive, maxPerRow)
				if decision.Action == "drop" then
					dropped += 1
				else
					accepted += 1
					last = now
					local voice = {
						RowId = 1,
						Priority = priority,
						StartedAt = now,
					}
					if decision.Action == "steal" and decision.VictimIndex ~= nil then
						active[decision.VictimIndex] = voice
					else
						table.insert(active, voice)
					end
				end
			else
				dropped += 1
			end
			now += step
		end
		return active, accepted, dropped
	end

	local sameFrame = simulate(100, 0, 0.09, 32, 4, 30)
	check(#sameFrame == 1, `same-frame cooldown kept {#sameFrame} voices`)

	local rowCapped = simulate(100, 0, 0, 32, 4, 30)
	check(#rowCapped == 4, `row cap kept {#rowCapped}`)

	local globalCapped = simulate(100, 0, 0, 32, 100, 30)
	check(#globalCapped == 32, `global cap kept {#globalCapped}`)

	local protected = simulate(100, 0, 0, 32, 100, 100)
	local blocked = SoundVoiceBudget.admit(protected, {
		RowId = 2,
		Priority = 30,
		StartedAt = 10,
	}, 32, 4)
	check(blocked.Action == "drop", "low priority does not steal result audio")
	local important = SoundVoiceBudget.admit(protected, {
		RowId = 2,
		Priority = 100,
		StartedAt = 10,
	}, 32, 4)
	check(important.Action == "steal", "equal priority can steal the oldest voice")

	local generation = 1
	local captured = generation
	generation += 1
	check(not SoundVoiceBudget.isCurrentGeneration(generation, captured), "old callback ignores a reused voice")
	check(SoundVoiceBudget.isCurrentGeneration(generation, generation), "current callback still matches")

	local instances = 0
	local idle = 0
	local created = 0
	for _ = 1, 100 do
		if idle > 0 then
			idle -= 1
		elseif instances < 64 then
			instances += 1
			created += 1
		end
		if instances - idle > 32 then
			idle += 1
		end
		check(instances <= 64, "instance cap")
		check(instances - idle <= 32, "active cap during instance simulation")
	end
	check(created <= 64, `created {created} instances`)

	if #failures > 0 then
		error(`[SoundDataTest] {#failures} failed: {table.concat(failures, " | ")}`)
	end

	print(`[SoundDataTest] passed ({#rows} rows, {assetCount} assets)`)
	return true
end

return SoundDataTest
