-- Prepended with RaidSoundPolicy.luau and SoundVoiceBudget.luau (return removed).
local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
		return
	end
	failures += 1
	print("FAIL " .. message)
end

check(RaidSoundPolicy.CombatVoiceCap == 8, "combat cap is 8")
check(RaidSoundPolicy.MinSoundKeyInterval == 0.15, "minimum sound key interval is 0.15")
check(RaidSoundPolicy.CombatVolumeScale == 0.65, "combat volume scale is 0.65")
check(RaidSoundPolicy.DuckScale == 0.5, "duck scale is 0.5")
check(RaidSoundPolicy.DuckAttack == 0.08, "duck attack is 0.08")
check(RaidSoundPolicy.DuckHold == 0.4, "duck hold is 0.4")
check(RaidSoundPolicy.DuckRelease == 0.25, "duck release is 0.25")

check(RaidSoundPolicy.intervalSeconds(0.09, false) == 0.09, "normal mode keeps the sheet cooldown")
check(RaidSoundPolicy.intervalSeconds(0.09, true) == 0.15, "raid raises a short sheet cooldown")
check(RaidSoundPolicy.intervalSeconds(0.16, true) == 0.16, "raid keeps a longer sheet cooldown")

local scaled = RaidSoundPolicy.combatGroupVolume(0.7, 1, true)
check(math.abs(scaled - 0.455) < 1e-9, "raid combat volume is applied once")
check(RaidSoundPolicy.combatGroupVolume(0.7, 1, true) == scaled, "repeating the volume function does not stack")
check(RaidSoundPolicy.combatGroupVolume(0.7, 0, true) == 0, "mute stays silent during raid")
check(math.abs(RaidSoundPolicy.combatGroupVolume(0.7, 0.4, false) - 0.28) < 1e-9, "leaving raid uses the latest user volume")

check(RaidSoundPolicy.bossDanger(true, 7, true), "boss area strike is a danger alert")
check(not RaidSoundPolicy.bossDanger(true, 7, false), "a boss single-target hit is not a danger alert")
check(not RaidSoundPolicy.bossDanger(true, 0, true), "a boss without area range is not a danger alert")
check(not RaidSoundPolicy.bossDanger(false, 7, true), "a normal area strike is not a boss danger alert")
check(RaidSoundPolicy.roleFor("UnitAttackMelee", "Single", "Walk", false) == "Attack", "single attack stays a normal attack")
check(RaidSoundPolicy.roleFor("UnitAttackRanged", "Multi", "Walk", false) == "Skill", "area cast is a major skill")
check(RaidSoundPolicy.roleFor("UnitHit", "Single", "Walk", false) == "Hit", "single hit stays a normal hit")
check(RaidSoundPolicy.roleFor("UnitSummon", "Single", "Walk", false) == "Hit", "summon shares the low combat tier")
check(RaidSoundPolicy.roleFor("UnitHit", "TargetMulti", "Walk", true) == "Danger", "dangerous area hit outranks the sound key")
check(RaidSoundPolicy.roleFor("TowerDanger", nil, nil, false) == "Alert", "base warning is an alert")
check(RaidSoundPolicy.admitPriority(30, "Hit", true) == 20, "normal hits sit below attacks")
check(RaidSoundPolicy.admitPriority(30, "Attack", true) == 30, "normal attacks keep their sheet priority")
check(RaidSoundPolicy.admitPriority(30, "Skill", true) == 50, "skills sit above normal attacks")
check(RaidSoundPolicy.admitPriority(30, "Danger", true) == 80, "danger sits above skills")
check(RaidSoundPolicy.admitPriority(60, "Hit", true) == 60, "tower hits keep a higher sheet priority")
check(RaidSoundPolicy.admitPriority(30, "Hit", false) == 30, "normal mode does not rewrite priority")

check(RaidSoundPolicy.cullOffScreen("Attack", 30, false), "off-screen normal attacks are skipped")
check(RaidSoundPolicy.cullOffScreen("Hit", 30, false), "off-screen hits and summons are skipped")
check(not RaidSoundPolicy.cullOffScreen("Attack", 30, nil), "missing camera does not skip")
check(not RaidSoundPolicy.cullOffScreen("Danger", 30, false), "danger alerts play off screen")
check(not RaidSoundPolicy.cullOffScreen("Alert", 95, false), "base warnings play off screen")
check(not RaidSoundPolicy.cullOffScreen("Skill", 30, false), "major skills are not screen-culled")
check(not RaidSoundPolicy.cullOffScreen("Hit", 60, false), "high sheet priority is not screen-culled")
check(not RaidSoundPolicy.cullOffScreen("Attack", 30, true), "on-screen attacks play")

local clocks: { [string]: number } = {}
local function acceptKey(key: string, now: number, sheet: number, raidLimited: boolean): boolean
	local seconds = RaidSoundPolicy.intervalSeconds(sheet, raidLimited)
	local previous = clocks[key]
	if previous == nil then
		previous = -math.huge
	end
	if not RaidSoundPolicy.intervalOpen(previous, now, seconds) then
		return false
	end
	clocks[key] = now
	return true
end

check(acceptKey("UnitHit", 0, 0.09, true), "first hit row is accepted")
check(not acceptKey("UnitHit", 0.1, 0.15, true), "another unit override of the same key waits")
check(acceptKey("UnitAttackRanged", 0.1, 0.09, true), "a different key is not blocked")
check(acceptKey("UnitHit", 0.15, 0.09, true), "the shared key opens at the raid interval")
check(acceptKey("UnitSummon", 0, 0.15, true), "bundle summon plays once")
check(not acceptKey("UnitSummon", 0.14, 0.15, true), "a second summon inside the window is skipped")
check(acceptKey("UnitDeath", 0, 0.09, true), "death uses its own key")
check(not acceptKey("UnitDeath", 0.1, 0.09, true), "simultaneous deaths share the death key")

local active = {}
local cap = RaidSoundPolicy.CombatVoiceCap
local hitPriority = RaidSoundPolicy.admitPriority(30, "Hit", true)
for index = 1, 100 do
	local decision = SoundVoiceBudget.admit(active, {
		RowId = index,
		Priority = hitPriority,
		StartedAt = index,
	}, cap, 100, true)
	local voice = {
		RowId = index,
		Priority = hitPriority,
		StartedAt = index,
	}
	if decision.Action == "play" then
		table.insert(active, voice)
	elseif decision.Action == "steal" and decision.VictimIndex ~= nil then
		active[decision.VictimIndex] = voice
	end
end
check(#active == cap, `100 same-frame hits stay within the combat cap, got {#active}`)

local danger = SoundVoiceBudget.admit(active, {
	RowId = 1000,
	Priority = RaidSoundPolicy.admitPriority(30, "Danger", true),
	StartedAt = 1000,
}, cap, 100, true)
check(danger.Action == "steal", "a boss danger hit replaces a lower combat voice")

local protected = {}
for index = 1, cap do
	table.insert(protected, {
		RowId = index,
		Priority = RaidSoundPolicy.admitPriority(30, "Danger", true),
		StartedAt = index,
	})
end
local blockedHit = SoundVoiceBudget.admit(protected, {
	RowId = 50,
	Priority = hitPriority,
	StartedAt = 50,
}, cap, 100, true)
check(blockedHit.Action == "drop", "a normal hit does not replace danger alerts")
local ui = SoundVoiceBudget.admit({}, {
	RowId = 4,
	Priority = 75,
	StartedAt = 1,
}, 32, 2, false)
check(ui.Action == "play", "ui is admitted outside the combat cap")
local baseWarning = SoundVoiceBudget.admit({}, {
	RowId = 16,
	Priority = 95,
	StartedAt = 1,
}, 32, 1, false)
check(baseWarning.Action == "play", "base warning is admitted outside the combat cap")

local sameRow = {}
for index = 1, 4 do
	table.insert(sameRow, { RowId = 39, Priority = 80, StartedAt = index })
end
local rowDrop = SoundVoiceBudget.admit(sameRow, {
	RowId = 39,
	Priority = 20,
	StartedAt = 5,
}, cap, 4, true)
check(rowDrop.Action == "drop", "a lower hit cannot steal a danger voice of the same row")
local rowSteal = SoundVoiceBudget.admit(sameRow, {
	RowId = 39,
	Priority = 80,
	StartedAt = 5,
}, cap, 4, true)
check(rowSteal.Action == "steal" and rowSteal.VictimIndex == 1, "equal danger steals the oldest row voice")
local normalSteal = SoundVoiceBudget.admit(sameRow, {
	RowId = 39,
	Priority = 20,
	StartedAt = 5,
}, 32, 4)
check(normalSteal.Action == "steal", "normal mode still steals the oldest voice of a full row")

local groups = RaidSoundPolicy.groupHits({
	{ Token = "hit_1", X = 0, Y = 0, Z = 0, Dangerous = false },
	{ Token = "hit_1", X = 4, Y = 0, Z = 0, Dangerous = true },
	{ Token = "hit_1", X = 9, Y = 9, Z = 9, Dangerous = false, DamageKind = "FireBonus" },
	{ Token = "hit_2", X = 10, Y = 1, Z = 0, Dangerous = false },
	{ Token = "", X = 1, Y = 1, Z = 1, Dangerous = false },
})
check(#groups == 2, "different attacks stay separate")
check(groups[1].Token == "hit_1" and groups[1].Count == 2, "one attack keeps a single hit group")
check(groups[1].Dangerous, "danger survives grouping")
check(math.abs(groups[1].X - 2) < 1e-9 and groups[1].Y == 0 and groups[1].Z == 0, "representative position is the centroid")
check(groups[2].Token == "hit_2" and groups[2].Count == 1, "an independent strike is kept")

local heard = RaidSoundPolicy.createClaims()
check(RaidSoundPolicy.claim(heard, "hit_1", 0), "health-or-hit path can claim a strike once")
check(not RaidSoundPolicy.claim(heard, "hit_1", 0.2), "the same strike does not play again")
check(RaidSoundPolicy.claim(heard, "hit_1", 2), "an expired strike can play")
for index = 1, 200 do
	RaidSoundPolicy.claim(heard, `burst_{index}`, 10)
end
check(#heard.Order <= RaidSoundPolicy.DedupCap, "dedupe history stays bounded")
RaidSoundPolicy.clearClaims(heard)
check(next(heard.Expiry) == nil and #heard.Order == 0, "match end clears dedupe history")

local predicted = RaidSoundPolicy.createLinks()
local swing = RaidSoundPolicy.swingKey(12, 3)
RaidSoundPolicy.noteLink(predicted, swing, 0)
check(RaidSoundPolicy.takeLink(predicted, swing, 0.2), "server hit consumes the predicted swing")
check(not RaidSoundPolicy.takeLink(predicted, swing, 0.3), "the predicted swing cannot play twice")
check(not RaidSoundPolicy.projectileToken("hit_4"), "melee tokens use the swing link")
check(RaidSoundPolicy.projectileToken("proj_4"), "projectile tokens are shared ids")

local duck = RaidSoundPolicy.createDuck()
local first = RaidSoundPolicy.beginAlert(duck, 0)
check(first.Kind == "Attack" and first.Target == RaidSoundPolicy.DuckScale, "duck attacks toward 0.5")
check(first.Duration == RaidSoundPolicy.DuckAttack, "duck attack duration")
local holding = first.State
holding.Phase = "Hold"
holding.Bed = RaidSoundPolicy.DuckScale
local second = RaidSoundPolicy.beginAlert(holding, 0.2)
check(second.Kind == "Extend" and second.Target == RaidSoundPolicy.DuckScale, "overlapping alerts extend the hold")
check(second.State.Bed == RaidSoundPolicy.DuckScale, "overlapping alerts do not multiply the duck")
check(second.State.Serial ~= holding.Serial, "a new alert invalidates the previous release")
local rising = RaidSoundPolicy.beginRelease(second.State, second.State.HoldUntil)
rising.State.Phase = "Release"
rising.State.Bed = 0.8
local third = RaidSoundPolicy.beginAlert(rising.State, rising.State.HoldUntil)
check(third.Kind == "Attack" and third.Target == RaidSoundPolicy.DuckScale, "a new alert during release returns to 0.5")
local restored = RaidSoundPolicy.resetDuck(third.State)
check(restored.Phase == "Idle" and restored.Bed == 1, "ending raid restores the combat bed")
check(restored.Serial ~= third.State.Serial, "ending raid invalidates a pending release")

if failures > 0 then
	error(`[RaidSoundPolicyTest] {failures} failed, {passed} passed`)
end
print(`[RaidSoundPolicyTest] passed ({passed})`)
