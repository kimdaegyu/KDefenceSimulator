-- Prepended with BossRules.luau (return removed) so local BossRules is in scope.
local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed = passed + 1
		return
	end
	failures = failures + 1
	print("FAIL " .. message)
end

check(BossRules.shouldArm("Normal", 101), "normal stage with a boss id arms")
check(not BossRules.shouldArm("Normal", 0), "boss id 0 does not arm")
check(not BossRules.shouldArm("Night", 101), "night mode does not arm")
check(BossRules.healthAtOrBelowThreshold(90, 100), "90 percent arms")
check(BossRules.healthAtOrBelowThreshold(89, 100), "below 90 percent arms")
check(not BossRules.healthAtOrBelowThreshold(91, 100), "above 90 percent waits")
check(not BossRules.healthAtOrBelowThreshold(1, 0), "missing max health does not arm")
check(BossRules.spawnX(12) == 22, "boss spawns 10 studs on +X")

local hp, damage, speed, attackSpeed, scale = BossRules.applyRates(100, 40, 3, 2, 0.7, 2, 1.5, 1, 0.8, 1.5)
check(hp == 200 and damage == 60 and speed == 3 and attackSpeed == 1.6 and math.abs(scale - 1.05) < 1e-9, "rates multiply the sheet stats")

check(not BossRules.stageCleared(true, false, false), "living tower does not clear")
check(not BossRules.stageCleared(true, true, false), "tower alone does not clear while the boss lives")
check(not BossRules.stageCleared(true, false, true), "boss alone does not clear")
check(BossRules.stageCleared(true, true, true), "tower and boss together clear")
check(BossRules.stageCleared(false, true, false), "a stage without a boss clears on the tower")
check(BossRules.GaugeScale == 2 and BossRules.IconItemId == 10062, "gauge is twice as large and uses icon 10062")
check(BossRules.SpawnDelaySeconds == 2 and BossRules.CalloutStepSeconds == 1, "countdown is 2 then 1 then boss")
check(BossRules.calloutText(0) == "2" and BossRules.calloutText(0.99) == "2", "first second shows 2")
check(BossRules.calloutText(1) == "1" and BossRules.calloutText(1.99) == "1", "second second shows 1")
check(BossRules.calloutText(2) == "BOSS!" and BossRules.shouldSpawn(2) and not BossRules.shouldSpawn(1.99), "boss appears when the text becomes BOSS!")
check(BossRules.calloutText(2.99) == "BOSS!" and BossRules.calloutText(3) == nil, "BOSS stays for one second then leaves")
check(BossRules.elapsedSeconds(12, 10, 0, 0) == 2, "elapsed uses the shared start time")
check(BossRules.elapsedSeconds(12, 10, 0, 11) == 1, "an open pause does not advance the countdown")
check(BossRules.elapsedSeconds(13, 10, 1, 0) == 2, "a finished pause is removed from the elapsed time")
local meleeType, meleeRange = BossRules.areaDamage("Single", "Melee")
check(meleeType == "TargetMulti" and meleeRange == 4, "melee single bosses splash around the target")
local rangedType, rangedRange = BossRules.areaDamage("Single", "Ranged")
check(rangedType == "Multi" and rangedRange == 4, "ranged single bosses splash around the impact")
local keptType, keptRange = BossRules.areaDamage("Multi", "Ranged")
check(keptType == "Multi" and keptRange == nil, "existing area damage stays on the sheet")
local targetType, targetRange = BossRules.areaDamage("TargetMulti", "Melee")
check(targetType == "TargetMulti" and targetRange == nil, "existing target splash stays on the sheet")

if failures > 0 then
	error(tostring(failures) .. " boss rule checks failed")
end
print("OK " .. tostring(passed) .. " boss rule checks")
