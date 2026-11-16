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
check(BossRules.shouldArm("Night", 101), "night stage with a boss id arms")
check(BossRules.shouldArm("Element", 101), "element stage with a boss id arms")
check(not BossRules.shouldArm("Element", 0), "element stage without a boss id does not arm")
check(BossRules.healthAtOrBelowThreshold(90, 100), "90 percent arms")
check(BossRules.healthAtOrBelowThreshold(89, 100), "below 90 percent arms")
check(not BossRules.healthAtOrBelowThreshold(91, 100), "above 90 percent waits")
check(not BossRules.healthAtOrBelowThreshold(1, 0), "missing max health does not arm")
check(BossRules.spawnX(12) == 24, "boss spawns 12 studs on +X")
check(BossRules.targetRadius(10, true) == 7, "boss range uses Radius minus three")
check(12 - BossRules.targetRadius(10, true) <= 5, "Range five reaches radius ten boss from distance twelve")
check(12.01 - BossRules.targetRadius(10, true) > 5, "outside distance twelve cannot attack")
check(BossRules.targetRadius(2, true) == 0, "small bosses never get negative range radius")
check(BossRules.targetRadius(4, false) == 4, "tower range is unchanged")
check(BossRules.collisionBoundary(10, true, 2, 0.5) == 0, "existing boss overlap is not pushed out")
check(BossRules.collisionBoundary(10, true, 10, 0.5) == 10.5, "outside units cannot enter boss radius")
check(BossRules.collisionBoundary(4, false, 2, 0.5) == 4.5, "tower collision is unchanged")

local hp, damage, speed, attackSpeed, scale = BossRules.applyRates(100, 40, 3, 2, 0.7, 2, 1.5, 1, 0.8, 1.5)
check(hp == 200 and damage == 60 and speed == 3 and attackSpeed == 1.6 and math.abs(scale - 1.05) < 1e-9, "rates multiply the sheet stats")

check(not BossRules.stageCleared(true, false, false), "living tower does not clear")
check(not BossRules.stageCleared(true, true, false), "tower alone does not clear while the boss lives")
check(not BossRules.stageCleared(true, false, true), "boss alone does not clear")
check(BossRules.stageCleared(true, true, true), "tower and boss together clear")
check(BossRules.stageCleared(false, true, false), "a stage without a boss clears on the tower")
check(BossRules.GaugeScale == 1.3 and BossRules.IconItemId == 10062, "gauge is 1.3 times as large and uses icon 10062")
check(BossRules.SpawnDelaySeconds == 2 and BossRules.CalloutStepSeconds == 1, "countdown is 2 then 1 then boss")
check(BossRules.calloutText(0) == "2" and BossRules.calloutText(0.99) == "2", "first second shows 2")
check(BossRules.calloutText(1) == "1" and BossRules.calloutText(1.99) == "1", "second second shows 1")
check(BossRules.calloutText(2) == "BOSS!" and BossRules.shouldSpawn(2) and not BossRules.shouldSpawn(1.99), "boss appears when the text becomes BOSS!")
check(BossRules.calloutText(2.99) == "BOSS!" and BossRules.calloutText(3) == nil, "BOSS stays for one second then leaves")
check(BossRules.elapsedSeconds(12, 10, 0, 0) == 2, "elapsed uses the shared start time")
check(BossRules.elapsedSeconds(12, 10, 0, 11) == 1, "an open pause does not advance the countdown")
check(BossRules.elapsedSeconds(13, 10, 1, 0) == 2, "a finished pause is removed from the elapsed time")
local meleeType, meleeRange = BossRules.areaDamage("Single", "Melee", 0, 4)
check(meleeType == "TargetMulti" and meleeRange == 4, "melee single bosses splash around the target")
local rangedType, rangedRange = BossRules.areaDamage("Single", "Ranged", 0, 4)
check(rangedType == "Multi" and rangedRange == 4, "ranged single bosses splash around the impact")
local wideType, wideRange = BossRules.areaDamage("Single", "Melee", 8, 4)
check(wideType == "TargetMulti" and wideRange == 8, "a wider sheet splash stays")
local keptType, keptRange = BossRules.areaDamage("Multi", "Ranged", 9, 4)
check(keptType == "Multi" and keptRange == 9, "existing area damage keeps a larger radius")
local raisedType, raisedRange = BossRules.areaDamage("Multi", "Ranged", 2, 4)
check(raisedType == "Multi" and raisedRange == 4, "a smaller area radius rises to the grade value")
local targetType, targetRange = BossRules.areaDamage("TargetMulti", "Melee", 1, 4)
check(targetType == "TargetMulti" and targetRange == 4, "target splash rises when it is below the grade value")
check(BossRules.summonCount(3) == 3, "a boss with summon count 3 spawns three")
check(BossRules.summonCount(1) == 1, "a boss with summon count 1 spawns one")
check(BossRules.summonCount(0) == 1 and BossRules.summonCount(-2) == 1, "a missing summon count still spawns one")
check(BossRules.attackType("Ground") == "All", "ground bosses can target air units")
check(BossRules.attackType("All") == "All", "all attack type stays all")
check(BossRules.attackType("Tower") == "Tower", "tower attack type stays on towers")
check(BossRules.attackRange(5, 5) == 10, "boss attack range adds the grade bonus")
check(BossRules.aggroRadius(10, 20) == 20, "boss aggro below the grade value rises")
check(BossRules.aggroRadius(20, 20) == 20, "boss aggro equal to the grade value stays")
check(BossRules.aggroRadius(25, 20) == 25, "a wider boss aggro stays")

if failures > 0 then
	error(tostring(failures) .. " boss rule checks failed")
end
print("OK " .. tostring(passed) .. " boss rule checks")
