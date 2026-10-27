-- SmartSummon policy, energy, and spawn transaction checks.
-- Requires ElementRules, SmartSummonConfig, SmartSummonPolicy, StageUnitSpawnService, SmartSummonService in scope.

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

local function unit(
	id: number,
	energy: number,
	count: number,
	range: number,
	damage: number,
	hp: number,
	attack: number,
	attackType: string,
	move: string,
	speed: number,
	rangeType: string,
	damageType: string,
	splash: number,
	element: string
): SmartSummonPolicy.UnitRecord
	return {
		Id = id,
		ReqEnergy = energy,
		SummonUnitCount = count,
		Range = range,
		Damage = damage,
		Hp = hp,
		AttackSpeed = attack,
		AttackType = attackType,
		MoveType = move,
		Speed = speed,
		RangeType = rangeType,
		DamageType = damageType,
		ProjectileDamageRange = splash,
		ElementType = element,
		LevelDefined = true,
	}
end

local tower = unit(1, 0, 1, 20, 10, 1000, 2, "All", "Base", 0, "Ranged", "Single", 0, "None")
local catalog = {
	tower,
	unit(101, 3, 1, 5, 5, 120, 3, "Ground", "Walk", 3, "Melee", "Single", 0, "None"),
	unit(102, 5, 1, 15, 5, 80, 3, "All", "Walk", 5, "Ranged", "Single", 0, "Dark"),
	unit(103, 4, 1, 5, 12, 280, 2, "Ground", "Walk", 5, "Melee", "Single", 0, "Dark"),
	unit(104, 3, 3, 5, 6, 45, 1, "Ground", "Walk", 10, "Melee", "Single", 0, "Dark"),
	unit(105, 3, 1, 16, 7, 70, 4, "Ground", "Walk", 3, "Ranged", "Single", 0, "Dark"),
	unit(106, 6, 1, 5, 18, 600, 4, "Tower", "Walk", 3, "Melee", "Single", 0, "Earth"),
	unit(107, 4, 1, 17, 10, 90, 2, "All", "Fly", 5, "Ranged", "Multi", 4, "Dark"),
	unit(108, 5, 1, 8, 22, 150, 3, "Tower", "Fly", 4, "Ranged", "Single", 0, "Earth"),
	unit(109, 5, 1, 5, 14, 350, 1, "Ground", "Walk", 0, "Melee", "Single", 0, "Fire"),
	unit(110, 8, 1, 12, 25, 200, 4, "Tower", "Walk", 6, "Melee", "Multi", 5, "Lightning"),
}

local roles = SmartSummonPolicy.classifyUnits(catalog)
local function role(id: number): SmartSummonPolicy.UnitRoleProfile
	return roles[id]
end

local function allowedOf(...: number): { SmartSummonPolicy.UnitRoleProfile }
	local list = {}
	for _, id in { ... } do
		table.insert(list, role(id))
	end
	return list
end

local redTower = { Id = 50, Hp = 1000, MaxHp = 1000, X = 0, Z = 0 }
local blueTower = { Id = 51, Hp = 1000, MaxHp = 1000, X = 100, Z = 0 }

local function battlefieldUnit(id: number, unitType: number, team: string, move: string, x: number, targetId: number?): SmartSummonPolicy.BattlefieldUnit
	local stats = role(unitType)
	return {
		Id = id,
		UnitType = unitType,
		Team = team,
		Health = stats.Hp,
		MaxHealth = stats.Hp,
		Damage = stats.Damage,
		FireRate = stats.AttackSpeed,
		MoveSpeed = stats.Speed,
		MoveType = move,
		X = x,
		Z = 0,
		TargetId = targetId,
		IsTower = false,
		ElementType = stats.ElementType,
	}
end

local function emptySnapshot(now: number): SmartSummonPolicy.Snapshot
	return SmartSummonPolicy.buildSnapshot({}, redTower, blueTower, roles, now)
end

local function decide(partial: { [string]: any }): SmartSummonPolicy.Decision
	local allowed = partial.Allowed or allowedOf(101, 102, 103)
	local snapshot = partial.Live or emptySnapshot(partial.Now or 0)
	local input: SmartSummonPolicy.DecideInput = {
		Now = partial.Now or 0,
		Ability = partial.Ability or 5,
		Seed = partial.Seed or 7,
		Energy = if partial.Energy ~= nil then partial.Energy else 10,
		EnergyGetSec = partial.EnergyGetSec or 1.5,
		Allowed = allowed,
		RolesById = partial.RolesById or roles,
		ElementalReservations = partial.ElementalReservations,
		NextPlanId = partial.NextPlanId,
		Live = snapshot,
		Observed = if partial.HistoryReady == false then nil else (partial.Observed or snapshot),
		HistoryReady = if partial.HistoryReady == nil then true else partial.HistoryReady,
		Plan = partial.Plan,
		RecentOrders = partial.RecentOrders or {},
		FailedUntil = partial.FailedUntil or {},
		LastSummonAt = if partial.LastSummonAt ~= nil then partial.LastSummonAt else -1,
		AliveRedUnits = partial.AliveRedUnits or snapshot.RedCount,
		State = partial.State or "Observe",
		StateEnteredAt = partial.StateEnteredAt or 0,
		ThreatClearSince = partial.ThreatClearSince,
		LastDefendExitAt = partial.LastDefendExitAt,
		MatchRemaining = partial.MatchRemaining or 400,
	}
	return SmartSummonPolicy.decide(input)
end

-- Energy boundaries
local function energyAt(times: { number }): number
	local state = SmartSummonPolicy.beginEnergy(1, 0, SmartSummonConfig.RedMaxEnergy)
	for _, time in times do
		state = SmartSummonPolicy.accrueEnergy(state, time, 1.5, SmartSummonConfig.RedMaxEnergy)
	end
	return state.Energy
end

check(energyAt({ 1.49 }) == 1, "t=1.49 keeps starting energy")
check(energyAt({ 1.49, 1.5 }) == 2, "t=1.5 grants the first interval")
check(energyAt({ 1.49, 1.5, 3 }) == 3, "t=3 grants the second interval")
check(energyAt({ 3 }) == 3, "a delayed jump uses total elapsed time")

local capped, discarded = SmartSummonPolicy.accrueEnergy(SmartSummonPolicy.beginEnergy(9, 0, 10), 5, 1, 10)
check(capped.Energy == 10, "energy caps at 10")
check(discarded == 4, "overflow integer energy is discarded")
check(capped.Remainder == 0, "exact interval leaves no hidden remainder bank")

local phased = SmartSummonPolicy.beginEnergy(10, 0, 10)
phased = SmartSummonPolicy.accrueEnergy(phased, 2, 1.5, 10)
check(phased.Energy == 10 and math.abs(phased.Remainder - 0.5) < 1e-9, "cap keeps only the time phase")
local spent = SmartSummonPolicy.trySpend(phased, 4)
check(spent ~= nil and spent.Energy == 6 and math.abs(spent.Remainder - 0.5) < 1e-9, "spend keeps the charge phase")
local afterSpend = SmartSummonPolicy.accrueEnergy(spent :: SmartSummonPolicy.EnergyState, 3, 1.5, 10)
check(afterSpend.Energy == 7 and afterSpend.Remainder == 0, "next charge follows the saved phase only")

local paused = SmartSummonPolicy.beginEnergy(1, 0, 10)
paused.Active = false
local stillPaused = SmartSummonPolicy.accrueEnergy(paused, 20, 1.5, 10)
check(stillPaused.Energy == 1 and stillPaused.Active == false, "inactive prep or end does not charge")

-- Validation
local function validate(summonUnits: { number }, extra: { [string]: any }?): SmartSummonPolicy.ValidationReport
	local units = { table.unpack(catalog) }
	if extra ~= nil and extra.Unit ~= nil then
		table.insert(units, extra.Unit)
	end
	return SmartSummonPolicy.validateStage({
		RedTower = if extra ~= nil and extra.RedTower ~= nil then extra.RedTower else 1,
		SummonUnits = summonUnits,
		RedStartEnergy = if extra ~= nil and extra.RedStartEnergy ~= nil then extra.RedStartEnergy else 1,
		EnergyGetSec = if extra ~= nil and extra.EnergyGetSec ~= nil then extra.EnergyGetSec else 1.5,
		ControlAbility = if extra ~= nil and extra.ControlAbility ~= nil then extra.ControlAbility else 1,
		UnitLevel = 1,
		TowerTier = 1,
		Units = units,
	})
end

local single = validate({ 101 })
check(single.Ok, "a one-unit roster is valid")
check(single.Warnings[1] == "no-anti-air", "missing anti-air warns and still runs")
check(not validate({}).Ok, "empty roster fails validation")
check(not validate({ 999 }).Ok, "unknown unit fails validation")
local tooExpensive = validate({ 201 }, { Unit = unit(201, 31, 1, 5, 1, 10, 1, "Ground", "Walk", 3, "Melee", "Single", 0, "None") })
check(not tooExpensive.Ok, "cost above the red cap fails validation")
check(not validate({ 101 }, { EnergyGetSec = 0 / 0 }).Ok, "non-finite energy interval fails")
check(not validate({ 101 }, { RedStartEnergy = 31 }).Ok, "start energy above the cap fails")
check(not validate({ 101 }, { ControlAbility = 11 }).Ok, "control ability outside 1-10 fails")
local many = {}
for _ = 1, 33 do
	table.insert(many, 101)
end
check(validate(many).Ok, "duplicate ids are not extra candidates")
local wideUnits = { tower }
for index = 1, 33 do
	table.insert(wideUnits, unit(300 + index, 1, 1, 5, 1, 10, 1, "Ground", "Walk", 3, "Melee", "Single", 0, "None"))
end
local wide = SmartSummonPolicy.validateStage({
	RedTower = 1,
	SummonUnits = (function()
		local ids = {}
		for index = 1, 33 do
			table.insert(ids, 300 + index)
		end
		return ids
	end)(),
	RedStartEnergy = 1,
	EnergyGetSec = 1.5,
	ControlAbility = 1,
	UnitLevel = 1,
	TowerTier = 1,
	Units = wideUnits,
})
check(not wide.Ok, "more than 32 summon orders fails validation")

-- Roles
check(role(105).CanAttackFly == false and role(105).Tags.AntiAir ~= true, "105 cannot answer air")
check(role(106).CanAttackUnits == false and role(108).CanAttackUnits == false and role(110).CanAttackUnits == false, "106/108/110 are not anti-personnel")
check(role(109).IsAdvancing == false and role(109).PrimaryRole == "StationaryDefense", "109 is not an advancing frontline")
check(role(110).AreaRadius == 12, "110 melee splash uses Range")
check(role(110).ProjectileDamageRange == 5, "110 keeps projectile range separate from melee splash")
check(role(104).ReqEnergy == 3 and role(104).SummonUnitCount == 3 and math.abs(role(104).OrderDPS - 18) < 1e-6, "104 is one order of 3 bodies")
check(role(102).Tags.AntiAir == true and role(107).Tags.AntiAir == true and role(107).Tags.AreaDamage == true, "102 and 107 can answer air")
check(SmartSummonPolicy.isDefenseCandidate(role(105), true, false) == false, "105 is excluded from an air defense")
check(SmartSummonPolicy.isDefenseCandidate(role(110), false, true) == false, "110 is excluded from ground defense")
check(SmartSummonPolicy.isDefenseCandidate(role(102), true, false) == true, "102 is a legal air defense")

local spacing = SmartSummonPolicy.predictedSpacing(5, 5, 1, 3)
check(math.abs(spacing - 5) < 1e-6, "same-speed pair keeps a 5 stud gap after 1 second")
check(SmartSummonPolicy.predictedSpacing(3, 5, 2, 3) == 0, "faster rear catches a slow siege front")
local longDelay = SmartSummonPolicy.formationDelay(3, 5, 6, 3)
check(longDelay ~= nil and longDelay > 3, "106 to 107 needs a delay above the replan limit")

-- Decisions
local fly = battlefieldUnit(9, 107, "Blue", "Fly", 10, 50)
local flySnapshot = SmartSummonPolicy.buildSnapshot({ fly }, redTower, blueTower, roles, 10)
check(flySnapshot.RedTowerAttackers == 1 and flySnapshot.ThreatFlyDps > 0, "air attacker is visible in the snapshot")
local originalHp = fly.Health
fly.Health = 1
check(flySnapshot.BlueHp == originalHp, "snapshot does not keep the source unit table")
local cloned = SmartSummonPolicy.cloneSnapshot(flySnapshot)
flySnapshot.BlueHp = 0
check(cloned.BlueHp == originalHp, "cloned history does not follow later edits")

local emergency = decide({
	Ability = 5,
	Energy = 10,
	Allowed = allowedOf(102, 105),
	Live = flySnapshot,
	Observed = flySnapshot,
	Now = 10,
	Plan = { Kind = "BuildPush", Orders = { { UnitId = 105, Category = "Firepower", Delay = 0 } }, NextIndex = 1, LeaderUnitId = nil },
})
check(emergency.Action == "Summon" and emergency.UnitId == 102 and emergency.Reason == "defend", "funded emergency uses a legal air defense")
check(emergency.PlanCancelled == "emergency", "emergency cancels the old plan")

local broke = decide({
	Ability = 5,
	Energy = 0,
	Allowed = allowedOf(102, 105),
	Live = flySnapshot,
	Observed = flySnapshot,
	Now = 10,
})
check(broke.Action == "Wait" and broke.UnitId == nil and broke.Reason == "waiting-for-energy", "emergency without energy does not summon for free")

local onlySiege = decide({
	Ability = 5,
	Energy = 10,
	Allowed = allowedOf(106, 108, 110),
	Live = flySnapshot,
	Observed = flySnapshot,
	Now = 10,
})
check(not (onlySiege.Action == "Summon" and onlySiege.State == "Defend"), "siege units are not used as the defense answer")

local cappedOrder = decide({
	Ability = 2,
	Energy = 10,
	Allowed = allowedOf(104),
	AliveRedUnits = 39,
	Now = 10,
	HistoryReady = true,
})
check(cappedOrder.Action == "Wait" and cappedOrder.Reason == "unit-cap" and cappedOrder.UnitId == nil, "an order that would exceed the cap is held")

local gap = decide({
	Ability = 2,
	Energy = 10,
	Allowed = allowedOf(101),
	Now = 0.2,
	LastSummonAt = 0,
})
check(gap.Action == "Wait" and gap.Reason == "min-gap", "summons respect the 0.5 second gap")

local first = decide({ Ability = 4, Seed = 11, Energy = 10, Allowed = allowedOf(101, 102, 103), Now = 5 })
local second = decide({ Ability = 4, Seed = 11, Energy = 10, Allowed = allowedOf(101, 102, 103), Now = 5 })
check(first.UnitId == second.UnitId and first.Action == second.Action and first.Seed == second.Seed, "same snapshot and seed repeat the decision")

local costly = decide({
	Ability = 7,
	Energy = 10,
	Allowed = allowedOf(110),
	Now = 5,
	HistoryReady = true,
})
check(costly.Action == "Summon" and costly.UnitId == 110, "an 8-cost unit is not blocked forever by reserve energy")
check(role(110).ReqEnergy == 8, "high difficulty does not change the 8 cost")

local frontPlan: SmartSummonPolicy.Plan = {
	Kind = "BuildPush",
	Orders = {
		{ UnitId = 103, Category = "Frontline", Delay = 0 },
		{ UnitId = 102, Category = "Support", Delay = 1 },
	},
	NextIndex = 2,
	LeaderInstanceId = 77,
	LeaderUnitId = 103,
}
local recovered = decide({
	Ability = 7,
	Energy = 10,
	Allowed = allowedOf(102, 103),
	Now = 12,
	Plan = frontPlan,
	LastSummonAt = 10,
})
check(recovered.PlanCancelled == "frontline-dead", "a dead frontline cancels the follow-up")
check(recovered.UnitId ~= 102, "rear support is not added after the frontline dies")

local saved = decide({
	Ability = 4,
	Energy = 0,
	EnergyGetSec = 1.5,
	Allowed = allowedOf(103, 105),
	Now = 0,
})
check(saved.Reason == "save" and saved.SavePurpose == "combo" and saved.SaveTargetCost ~= nil and saved.SaveDeadline ~= nil, "combo save has a purpose, cost, and deadline")
check((saved.SaveDeadline or 0) <= 15, "save deadline stays within 15 seconds")
local expired = decide({
	Ability = 4,
	Energy = 0,
	Allowed = allowedOf(103, 105),
	Now = 30,
	Plan = saved.Plan,
	State = "Save",
	StateEnteredAt = 0,
})
check(expired.Reason == "waiting-for-energy" and expired.State ~= "Save", "an expired save does not wait forever")

local banned = decide({
	Ability = 2,
	Energy = 10,
	Allowed = allowedOf(101, 102),
	Now = 5,
	FailedUntil = { [101] = 9 },
	Seed = 1,
})
check(banned.UnitId ~= 101, "a failed candidate is skipped until its retry time")

for ability = 1, 10 do
	local profile = SmartSummonConfig.getProfile(ability)
	local features = SmartSummonConfig.getFeatures(ability)
	check(profile ~= nil and profile.ReserveEnergy <= 3 and profile.PlanLength <= 6, `ability {ability} stays inside the shared economy`)
	local result = decide({ Ability = ability, Energy = 10, Allowed = allowedOf(101), Now = 5, Seed = 3 })
	if ability == 9 then
		check(result.Action == "Wait" and result.Reason == "save" and result.SaveTargetCost ~= nil and result.SaveTargetCost > 10, `ability {ability} saves for the full repeat plan`)
	elseif ability == 10 then
		check(result.Action == "Summon" and result.UnitId == 101 and result.Plan ~= nil and result.Plan.BodyCount == 3, "ability 10 launches a 3-body wave when energy pays for 3")
	else
		check(result.Action == "Summon" and result.UnitId == 101, `ability {ability} can summon an affordable legal unit`)
	end
	check(role(101).Damage == 5 and role(101).Hp == 120 and role(101).ReqEnergy == 3, `ability {ability} does not change unit stats or cost`)
	if ability >= 9 then
		check(features.Lookahead, `ability {ability} enables limited lookahead`)
	end
	if ability < 5 then
		check(not features.CounterScore, `ability {ability} does not enable counter scoring`)
	end
end

local high = decide({
	Ability = 10,
	Energy = 10,
	Allowed = allowedOf(102, 105, 107),
	Live = flySnapshot,
	Observed = flySnapshot,
	Now = 10,
	Seed = 99,
})
check(high.UnitId == 102 or high.UnitId == 107, "lookahead does not revive an illegal air answer")

check(SmartSummonConfig.RedMaxEnergy == 30, "red energy cap is 30")
local repeated = SmartSummonPolicy.buildPlan(allowedOf(101), 10, "BuildPush", nil)
check(repeated ~= nil and #repeated.Orders >= 2 and repeated.Orders[1].UnitId == 101 and repeated.Orders[2].UnitId == 101, "ability 10 can repeat the same unit")
check(repeated ~= nil and repeated.TargetCost == role(101).ReqEnergy * #repeated.Orders, "a repeat plan stores the full order cost")

local quietSave = decide({
	Ability = 4,
	Energy = 4,
	Allowed = allowedOf(103, 105),
	Now = 10,
	Seed = 1,
})
check(quietSave.Action == "Wait" and quietSave.Reason == "save" and quietSave.SaveTargetCost == role(103).ReqEnergy + role(105).ReqEnergy, "an affordable next unit still waits for the full plan when the tower is safe")
local firstDeadline = quietSave.SaveDeadline
local heldSave = decide({
	Ability = 4,
	Energy = 4,
	Allowed = allowedOf(103, 105),
	Now = 12,
	Seed = 1,
	State = "Save",
	StateEnteredAt = 10,
	Plan = quietSave.Plan,
})
check(heldSave.Reason == "save" and heldSave.SaveDeadline == firstDeadline, "a save deadline stays fixed while the plan is held")

local rush = emptySnapshot(10)
rush.DefenseEnemyCount = 2
rush.DefenseEnemyEta = 1
rush.RedTowerHpRatio = 0.2
rush.ThreatGroundDps = 20
rush.AttackerGroundDps = 20
local rushed = decide({
	Ability = 4,
	Energy = 4,
	Allowed = allowedOf(103, 105),
	Live = rush,
	Observed = rush,
	Now = 10,
	Seed = 1,
	Plan = quietSave.Plan,
})
check(rushed.Action == "Summon" and rushed.Reason == "defend", "the same roster stops saving when the tower would be lost first")

local function classifyExtra(extra: SmartSummonPolicy.UnitRecord): { [number]: SmartSummonPolicy.UnitRoleProfile }
	local units = { table.unpack(catalog) }
	table.insert(units, extra)
	return SmartSummonPolicy.classifyUnits(units)
end

local function elementalRecord(attackType: string): SmartSummonPolicy.UnitRecord
	return unit(1001, 2, 1, 5, 20, 40, 1, attackType, "Collision", 25, "Melee", "TargetMulti", 7, "Fire")
end

local mixedRoles = classifyExtra(elementalRecord("All"))
local function mixedAllowed(...: number): { SmartSummonPolicy.UnitRoleProfile }
	local list = {}
	for _, id in { ... } do
		table.insert(list, mixedRoles[id])
	end
	return list
end
local quietMixed = SmartSummonPolicy.buildSnapshot({}, redTower, blueTower, mixedRoles, 10)
local peaceful = decide({
	Ability = 10,
	Energy = 30,
	Allowed = mixedAllowed(101, 1001),
	RolesById = mixedRoles,
	Live = quietMixed,
	Observed = quietMixed,
	Now = 10,
	Seed = 1,
})
local peacefulElementals = 0
if peaceful.Plan ~= nil then
	for _, order in peaceful.Plan.Orders do
		if order.UnitId == 1001 then
			peacefulElementals += 1
		end
	end
end
check(peaceful.Action == "Summon" and peaceful.UnitId == 101 and peacefulElementals == 0 and peaceful.Plan ~= nil and peaceful.Plan.BodyCount == 4, "a safe mixed roster does not spend energy on an elemental")
local lowTower = SmartSummonPolicy.cloneSnapshot(quietMixed)
lowTower.RedTowerHpRatio = 0.2
local lowOnly = decide({
	Ability = 10,
	Energy = 30,
	Allowed = mixedAllowed(101, 1001),
	RolesById = mixedRoles,
	Live = lowTower,
	Observed = lowTower,
	Now = 10,
})
check(lowOnly.UnitId == 101 and lowOnly.Reason ~= "defend", "low tower health without an enemy does not summon an elemental")

local air = battlefieldUnit(19, 107, "Blue", "Fly", 10, 50)
local mixedFly = SmartSummonPolicy.buildSnapshot({ air }, redTower, blueTower, mixedRoles, 10)
local elementalDefense = decide({
	Ability = 10,
	Energy = 10,
	Allowed = mixedAllowed(101, 1001),
	RolesById = mixedRoles,
	Live = mixedFly,
	Observed = mixedFly,
	Now = 10,
	Plan = peaceful.Plan,
})
check(elementalDefense.Action == "Summon" and elementalDefense.UnitId == 1001 and elementalDefense.Reason == "defend" and elementalDefense.PlanCancelled == "emergency", "tower pressure evaluates the elemental instead of keeping the attack save")
local reserved = decide({
	Ability = 10,
	Energy = 10,
	Allowed = mixedAllowed(101, 1001),
	RolesById = mixedRoles,
	Live = mixedFly,
	Observed = mixedFly,
	Now = 11,
	ElementalReservations = {
		{
			UnitId = 1001,
			Zone = "tower",
			At = 10,
			Expires = 14,
			EnemyCount = mixedFly.DefenseEnemyCount,
			TowerAttackers = mixedFly.RedTowerAttackers,
		},
	},
})
check(reserved.UnitId ~= 1001, "an elemental already sent at the same threat is not fired again")
local grown = SmartSummonPolicy.cloneSnapshot(mixedFly)
grown.RedTowerAttackers += 1
local answered = decide({
	Ability = 10,
	Energy = 10,
	Allowed = mixedAllowed(101, 1001),
	RolesById = mixedRoles,
	Live = grown,
	Observed = grown,
	Now = 12,
	ElementalReservations = {
		{
			UnitId = 1001,
			Zone = "tower",
			At = 10,
			Expires = 14,
			EnemyCount = mixedFly.DefenseEnemyCount,
			TowerAttackers = mixedFly.RedTowerAttackers,
		},
	},
})
check(answered.UnitId == 1001 and answered.Reason == "defend", "a larger threat lets the elemental answer again")

local groundOnlyRoles = classifyExtra(elementalRecord("Ground"))
local groundAir = SmartSummonPolicy.buildSnapshot({ air }, redTower, blueTower, groundOnlyRoles, 10)
local wasted = decide({
	Ability = 10,
	Energy = 10,
	Allowed = { groundOnlyRoles[1001] },
	RolesById = groundOnlyRoles,
	Live = groundAir,
	Observed = groundAir,
	Now = 10,
})
check(wasted.UnitId ~= 1001, "an elemental that cannot hit the threat is not spent")

local onlyElemental = decide({
	Ability = 10,
	Energy = 10,
	Allowed = mixedAllowed(1001),
	RolesById = mixedRoles,
	Live = quietMixed,
	Observed = quietMixed,
	Now = 10,
})
check(onlyElemental.Action == "Summon" and onlyElemental.Reason == "elemental-only-roster" and onlyElemental.Plan ~= nil and onlyElemental.Plan.BodyCount == 4, "an elemental-only roster can still attack and records the reason")

local function waveAt(energy: number, id: number, roleSet: { [number]: SmartSummonPolicy.UnitRoleProfile }?, alive: number?): SmartSummonPolicy.Decision
	local useRoles = roleSet or roles
	return decide({
		Ability = 10,
		Energy = energy,
		Allowed = { useRoles[id] },
		RolesById = useRoles,
		Now = 10,
		AliveRedUnits = alive,
		Seed = 1,
	})
end
local twoBodies = waveAt(6, 101)
local threeBodies = waveAt(9, 101)
local fourBodies = waveAt(12, 101)
local fourAgain = waveAt(30, 101)
check(twoBodies.Action == "Summon" and twoBodies.Plan ~= nil and twoBodies.Plan.BodyCount == 2 and #twoBodies.Plan.Orders == 2, "energy for two bodies launches a 2-body repeat")
check(threeBodies.Action == "Summon" and threeBodies.Plan ~= nil and threeBodies.Plan.BodyCount == 3, "stable energy launches a 3-body wave")
check(fourBodies.Action == "Summon" and fourBodies.Plan ~= nil and fourBodies.Plan.BodyCount == 4 and fourBodies.Plan.Orders[1].UnitId == fourBodies.Plan.Orders[4].UnitId, "enough energy launches a 4-body repeat")
check(fourAgain.Plan ~= nil and fourAgain.Plan.BodyCount == 4, "full energy stays at 4 bodies")
local swarmRoles = classifyExtra(unit(104, 3, 3, 5, 6, 45, 1, "Ground", "Walk", 10, "Melee", "Single", 0, "Dark"))
local nativeTrio = decide({
	Ability = 10,
	Energy = 9,
	Allowed = { swarmRoles[104] },
	RolesById = swarmRoles,
	Now = 10,
})
check(nativeTrio.Action == "Summon" and nativeTrio.Plan ~= nil and nativeTrio.Plan.BodyCount == 3 and #nativeTrio.Plan.Orders == 1 and nativeTrio.Plan.TargetCost == 3, "one order that creates 3 bodies counts as a 3-body wave and is charged once")
local shortSave = waveAt(4, 101)
check(shortSave.Action == "Wait" and shortSave.Reason == "save" and shortSave.Plan ~= nil and shortSave.Plan.BodyCount == 2 and shortSave.Plan.TargetCost == 6 and shortSave.SaveDeadline ~= nil, "energy for one body still waits for the 2-body wave")
local heldWave = decide({
	Ability = 10,
	Energy = 4,
	Allowed = allowedOf(101),
	Now = 12,
	State = "Save",
	StateEnteredAt = 10,
	Plan = shortSave.Plan,
})
check(heldWave.Reason == "save" and heldWave.SaveDeadline == shortSave.SaveDeadline and heldWave.Plan ~= nil and heldWave.Plan.Id == shortSave.Plan.Id and heldWave.SaveTargetCost == 6, "a wave save keeps its plan id, cost, and deadline")
local brokeWave = waveAt(0, 101)
check(brokeWave.Action == "Wait" and brokeWave.Reason == "save" and brokeWave.UnitId == nil, "zero energy waits for a wave instead of summoning")
local cappedAlive = waveAt(30, 101, nil, 39)
check(cappedAlive.Reason == "alive-cap" and cappedAlive.Plan ~= nil and cappedAlive.Plan.BodyCount == 1, "one free body slot allows a recorded solo summon")
local costlyRoles = classifyExtra(unit(202, 16, 1, 5, 20, 100, 2, "Ground", "Walk", 3, "Melee", "Single", 0, "None"))
local tooWide = decide({
	Ability = 10,
	Energy = 30,
	Allowed = { costlyRoles[202] },
	RolesById = costlyRoles,
	Now = 10,
})
check(tooWide.Reason == "energy-cap" and tooWide.Plan ~= nil and tooWide.Plan.BodyCount == 1 and tooWide.Plan.TargetCost == 16, "a pair that cannot fit under 30 energy becomes one recorded order")
local hugeRoles = classifyExtra(unit(203, 4, 5, 5, 8, 40, 1, "Ground", "Walk", 3, "Melee", "Single", 0, "None"))
local nativeHuge = decide({
	Ability = 10,
	Energy = 30,
	Allowed = { hugeRoles[203] },
	RolesById = hugeRoles,
	Now = 10,
})
check(nativeHuge.Reason == "native-multi-spawn" and nativeHuge.Plan ~= nil and nativeHuge.Plan.BodyCount == 5 and nativeHuge.Plan.Exception == "native-multi-spawn", "a single order above 4 bodies stays a native multi-spawn")
local finishRoles = classifyExtra(unit(106, 6, 1, 5, 18, 600, 4, "Tower", "Walk", 3, "Melee", "Single", 0, "Earth"))
local finishSnap = SmartSummonPolicy.buildSnapshot({}, redTower, { Id = 51, Hp = 100, MaxHp = 1000, X = 100, Z = 0 }, finishRoles, 10)
local finish = decide({
	Ability = 10,
	Energy = 30,
	Allowed = { finishRoles[106], finishRoles[101] },
	RolesById = finishRoles,
	Live = finishSnap,
	Observed = finishSnap,
	Now = 10,
})
check(finish.Reason == "tower-finish" and finish.UnitId == 106 and finish.Plan ~= nil and finish.Plan.BodyCount == 1, "a nearly dead enemy tower allows one recorded siege summon")

local completedWaves = 0
local rangedWaves = 0
local excludedWaves = 0
local samples = { twoBodies, threeBodies, fourBodies, fourAgain, nativeTrio, peaceful }
for _, sample in samples do
	if sample.Action == "Summon" and sample.Plan ~= nil and sample.Plan.Purpose == "wave" then
		local reason = sample.Plan.LaunchReason
		if reason == "alive-cap" or reason == "energy-cap" or reason == "tower-finish" or reason == "save-expired" or reason == "native-multi-spawn" or reason == "elemental-only-roster" then
			excludedWaves += 1
		else
			completedWaves += 1
			if sample.Plan.BodyCount ~= nil and sample.Plan.BodyCount >= 2 and sample.Plan.BodyCount <= 4 then
				rangedWaves += 1
			end
		end
	end
end
check(completedWaves > 0 and rangedWaves / completedWaves >= 0.7, "safe completed attack waves are 2 to 4 bodies in this fixed sample")
check(excludedWaves == 0, "the fixed safe sample does not need a solo exception")

-- Spawn rollback
local function bundle(failAt: number?, tokenFlip: boolean?): (StageUnitSpawnService.SpawnResult, { [number]: number })
	local token = 1
	local nextId = 0
	local registry: { [number]: number } = {}
	local result = StageUnitSpawnService.spawnBundle({
		UnitId = 104,
		SummonCount = 3,
		MoveType = "Walk",
		MaxHealth = 45,
		Level = 1,
		TeamType = "Red",
		Yaw = 0,
		Stamp = 1,
		Hooks = {
			isTokenCurrent = function(): boolean
				return token == 1
			end,
			sameInstance = function(record): boolean
				return registry[record.Id] == record.Stamp
			end,
			getSummonOrigin = function()
				return { X = 0, Y = 0, Z = 0 }
			end,
			getMarchGoal = function()
				return { X = 10, Y = 0, Z = 0 }
			end,
			getPositions = function()
				return {
					{ X = 0, Y = 0, Z = 0 },
					{ X = 1, Y = 0, Z = 0 },
					{ X = 2, Y = 0, Z = 0 },
				}
			end,
			allocateId = function(): number
				nextId += 1
				return nextId
			end,
			createModel = function(_unitId: number, instanceId: number)
				if failAt == instanceId then
					error("model")
				end
				return { Id = instanceId }
			end,
			destroyModel = function() end,
			placeModel = function(_model, position)
				return position
			end,
			registerUnit = function(_unitId: number, instanceId: number)
				registry[instanceId] = 1
				return true
			end,
			removeUnit = function(instanceId: number)
				registry[instanceId] = nil
			end,
			setMarchGoal = function()
				return true
			end,
			onAfterRegister = function(index: number, record)
				if tokenFlip and index == 1 then
					token = 2
					registry[record.Id] = 2
				end
			end,
		},
	})
	return result, registry
end

local function countRegistry(registry: { [number]: number }): number
	local count = 0
	for _ in registry do
		count += 1
	end
	return count
end

local spawnedOk, spawnedRegistry = bundle(nil, false)
check(spawnedOk.Ok and #spawnedOk.SpawnedIds == 3 and countRegistry(spawnedRegistry) == 3, "104 spawns all 3 bodies")
local spawnedFail, failedRegistry = bundle(2, false)
check(not spawnedFail.Ok and #spawnedFail.SpawnedIds == 0 and countRegistry(failedRegistry) == 0, "a mid-bundle failure rolls back every body")
local flipped, flippedRegistry = bundle(nil, true)
check(not flipped.Ok and flippedRegistry[1] == 2, "a stale match does not delete the new match unit")
local afterLock = bundle(nil, false)
check(afterLock.Ok, "a failed bundle releases the spawn lock")

-- Service lifecycle
local function serviceContext(token: number, playing: { Playing: boolean, Token: number, Now: number }, spawn)
	return {
		MatchToken = token,
		ManualStep = true,
		Diagnostics = false,
		Ability = 1,
		RedStartEnergy = 1,
		EnergyGetSec = 1.5,
		AllowedIds = { 101 },
		Units = { tower, catalog[2] },
		Seed = 5,
		isTokenCurrent = function(): boolean
			return playing.Token == token
		end,
		isPlaying = function(): boolean
			return playing.Playing and playing.Token == token
		end,
		now = function(): number
			return playing.Now
		end,
		getBattlefield = function()
			return { Units = {}, RedTower = redTower, BlueTower = blueTower, Remaining = 400 }
		end,
		spawnOrder = spawn,
	}
end

local clock = { Playing = true, Token = 1, Now = 0 }
local summons = 0
SmartSummonService.start(serviceContext(1, clock, function()
	summons += 1
	return { Ok = true, SpawnedIds = { 1 }, Failure = nil }
end))
SmartSummonService.start(serviceContext(1, clock, function()
	summons += 1
	return { Ok = true, SpawnedIds = { 1 }, Failure = nil }
end))
SmartSummonService.step(0)
check(SmartSummonService.getDebugState().Energy == 1, "opening does not spend energy it does not have")
clock.Now = 1.49
SmartSummonService.step(1.49)
check(SmartSummonService.getDebugState().Energy == 1, "service energy stays at 1 before 1.5 seconds")
clock.Now = 1.5
SmartSummonService.step(1.5)
check(SmartSummonService.getDebugState().Energy == 2, "service energy reaches 2 at 1.5 seconds")
clock.Now = 3
SmartSummonService.step(3)
local atThree = SmartSummonService.getDebugState()
check(atThree.Energy == 0 and atThree.SummonCount == 1, "the first affordable order spends 3 once")
check(atThree.DecisionCount == 2, "steps inside the decision interval do not add decisions")
clock.Now = 100
SmartSummonService.step(100)
check(SmartSummonService.getDebugState().DecisionCount == 3, "a late scheduler tick performs one decision")
SmartSummonService.stop(1)
SmartSummonService.stop(1)
clock.Playing = false
clock.Now = 30
SmartSummonService.step(30)
check(SmartSummonService.getDebugState().Running == false, "stop is idempotent")

local bundleClock = { Playing = true, Token = 9, Now = 20 }
local bundleSummons = 0
local bundleContext = serviceContext(9, bundleClock, function()
	bundleSummons += 1
	return { Ok = true, SpawnedIds = { bundleSummons }, Failure = nil }
end)
bundleContext.Ability = 10
bundleContext.RedStartEnergy = 30
SmartSummonService.start(bundleContext)
SmartSummonService.step(20)
local afterFirst = SmartSummonService.getDebugState()
check(bundleSummons == 1 and afterFirst.DecisionCount == 1 and afterFirst.ActiveWave ~= nil and afterFirst.ActiveWave.Bodies == 4, "ability 10 starts a 4-body wave with one decision")
bundleClock.Now = 20.25
SmartSummonService.step(20.25)
check(bundleSummons == 1, "ability 10 does not fire the next body on the old 0.2 second gap")
bundleClock.Now = 20.5
SmartSummonService.step(20.5)
local afterBundle = SmartSummonService.getDebugState()
check(bundleSummons == 2 and afterBundle.DecisionCount == 1 and afterBundle.SummonCount == 2, "the next wave order waits for the 0.5 second gap without a new decision")
bundleClock.Now = 21
SmartSummonService.step(21)
bundleClock.Now = 21.5
SmartSummonService.step(21.5)
local finished = SmartSummonService.getDebugState()
check(bundleSummons == 4 and finished.SummonCount == 4 and #finished.WaveLog == 1 and finished.WaveLog[1].Status == "complete" and finished.WaveLog[1].Bodies == 4 and finished.WaveLog[1].Orders == 4 and finished.WaveLog[1].BodiesDone == 4, "a finished wave counts orders and bodies on one plan")
SmartSummonService.stop(9)

local failClock = { Playing = true, Token = 11, Now = 0 }
local failCount = 0
local failContext = serviceContext(11, failClock, function()
	failCount += 1
	if failCount == 1 then
		return { Ok = true, SpawnedIds = { 1 }, Failure = nil }
	end
	return { Ok = false, SpawnedIds = {}, Failure = "spawn-failed" }
end)
failContext.Ability = 10
failContext.RedStartEnergy = 30
SmartSummonService.start(failContext)
SmartSummonService.step(0)
failClock.Now = 0.5
SmartSummonService.step(0.5)
local failedWave = SmartSummonService.getDebugState()
check(failedWave.SummonCount == 1 and failedWave.RefundCount == 1 and failedWave.Energy == 27 and #failedWave.WaveLog == 1 and failedWave.WaveLog[1].Status == "failed" and failedWave.WaveLog[1].BodiesDone == 1, "a failed follow-up refunds only that order")
SmartSummonService.stop(11)

local rushUnits = {}
local rushClock = { Playing = true, Token = 12, Now = 0 }
local rushContext = serviceContext(12, rushClock, function()
	return { Ok = true, SpawnedIds = { 1 }, Failure = nil }
end)
rushContext.Ability = 10
rushContext.RedStartEnergy = 30
rushContext.getBattlefield = function()
	return { Units = rushUnits, RedTower = redTower, BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(rushContext)
SmartSummonService.step(0)
table.insert(rushUnits, {
	Id = 90,
	UnitType = 101,
	Team = "Blue",
	Health = 80,
	MaxHealth = 80,
	Damage = 10,
	FireRate = 1,
	MoveSpeed = 5,
	MoveType = "Walk",
	X = 0,
	Z = 0,
	TargetId = 50,
	IsTower = false,
	ElementType = "None",
})
rushClock.Now = 0.25
SmartSummonService.step(0.25)
local interrupted = SmartSummonService.getDebugState()
check(#interrupted.WaveLog == 1 and interrupted.WaveLog[1].Status == "interrupted" and interrupted.WaveLog[1].BodiesDone == 1 and interrupted.Reason == "defend", "a new tower threat stops the remaining attack orders")
SmartSummonService.stop(12)

local prep = { Playing = false, Token = 2, Now = 0 }
SmartSummonService.start(serviceContext(2, prep, function()
	return { Ok = true, SpawnedIds = { 1 }, Failure = nil }
end))
prep.Now = 10
SmartSummonService.step(10)
check(SmartSummonService.getDebugState().Energy == 1 and SmartSummonService.getDebugState().SummonCount == 0, "preparation does not charge or summon")
prep.Playing = true
prep.Now = 10
SmartSummonService.step(10)
prep.Now = 13
SmartSummonService.step(13)
check(SmartSummonService.getDebugState().SummonCount == 1, "playing charges from the moment play starts")
SmartSummonService.stop(2)

local refundClock = { Playing = true, Token = 3, Now = 20 }
SmartSummonService.start({
	MatchToken = 3,
	ManualStep = true,
	Diagnostics = false,
	Ability = 1,
	RedStartEnergy = 6,
	EnergyGetSec = 10,
	AllowedIds = { 104 },
	Units = catalog,
	Seed = 1,
	isTokenCurrent = function(): boolean
		return refundClock.Token == 3
	end,
	isPlaying = function(): boolean
		return refundClock.Playing
	end,
	now = function(): number
		return refundClock.Now
	end,
	getBattlefield = function()
		return { Units = {}, RedTower = redTower, BlueTower = blueTower, Remaining = 400 }
	end,
	spawnOrder = function()
		error("model")
	end,
})
SmartSummonService.step(20)
local refunded = SmartSummonService.getDebugState()
check(refunded.Energy == 6 and refunded.RefundCount == 1 and refunded.SummonCount == 0, "a failed 104 order refunds its cost once")
SmartSummonService.step(20.1)
check(SmartSummonService.getDebugState().RefundCount == 1, "the failed candidate is not retried immediately")

local staleEnergy = 4
local staleClock = { Playing = true, Token = 4, Now = 40 }
SmartSummonService.start({
	MatchToken = 4,
	ManualStep = true,
	Diagnostics = false,
	Ability = 1,
	RedStartEnergy = 6,
	EnergyGetSec = 10,
	AllowedIds = { 104 },
	Units = catalog,
	Seed = 2,
	isTokenCurrent = function(): boolean
		return staleClock.Token == 4
	end,
	isPlaying = function(): boolean
		return staleClock.Playing and staleClock.Token == 4
	end,
	now = function(): number
		return staleClock.Now
	end,
	getBattlefield = function()
		return { Units = {}, RedTower = redTower, BlueTower = blueTower, Remaining = 400 }
	end,
	spawnOrder = function()
		SmartSummonService.stop(4)
		staleClock.Token = 5
		SmartSummonService.start({
			MatchToken = 5,
			ManualStep = true,
			Diagnostics = false,
			Ability = 1,
			RedStartEnergy = staleEnergy,
			EnergyGetSec = 10,
			AllowedIds = { 101 },
			Units = { tower, catalog[2] },
			Seed = 2,
			isTokenCurrent = function(): boolean
				return staleClock.Token == 5
			end,
			isPlaying = function(): boolean
				return true
			end,
			now = function(): number
				return staleClock.Now
			end,
			getBattlefield = function()
				return { Units = {}, RedTower = redTower, BlueTower = blueTower, Remaining = 400 }
			end,
			spawnOrder = function()
				return { Ok = false, SpawnedIds = {}, Failure = "unused" }
			end,
		})
		error("yield")
	end,
})
SmartSummonService.step(40)
local stale = SmartSummonService.getDebugState()
check(stale.MatchToken == 5 and stale.Energy == staleEnergy and stale.RefundCount == 0, "an old match cannot refund into the new match")
SmartSummonService.stop(5)
check(SmartSummonService.getDebugState().Running == false, "the replacement match can stop")

-- Local interpreter timing only. This is not a Roblox MicroProfiler result.
local function percentile95(samples: { number }): number
	table.sort(samples)
	local index = math.clamp(math.ceil(0.95 * #samples), 1, #samples)
	return samples[index]
end

local function bench(unitCount: number, candidateCount: number): number
	local benchUnits = {}
	local benchRoles: { [number]: SmartSummonPolicy.UnitRoleProfile } = {}
	local benchAllowed = {}
	for index = 1, candidateCount do
		local record = unit(1000 + index, 3, 1, 8, 10, 100, 2, if index % 2 == 0 then "All" else "Ground", "Walk", 4, "Melee", "Single", 0, "None")
		benchRoles[record.Id] = SmartSummonPolicy.classifyUnits({ record, tower })[record.Id]
		table.insert(benchAllowed, benchRoles[record.Id])
	end
	local field = {}
	for index = 1, unitCount do
		local unitType = 1000 + ((index - 1) % candidateCount) + 1
		table.insert(field, {
			Id = index,
			UnitType = unitType,
			Team = if index % 2 == 0 then "Red" else "Blue",
			Health = 100,
			MaxHealth = 100,
			Damage = 10,
			FireRate = 2,
			MoveSpeed = 4,
			MoveType = "Walk",
			X = (index % 40) * 3,
			Z = math.floor(index / 40) * 3,
			TargetId = if index % 5 == 0 then 50 else nil,
			IsTower = false,
			ElementType = "None",
		})
	end
	local samples = {}
	for _ = 1, 30 do
		local started = os.clock()
		local snapshot = SmartSummonPolicy.buildSnapshot(field, redTower, blueTower, benchRoles, 0)
		SmartSummonPolicy.decide({
			Now = 0,
			Ability = 10,
			Seed = 1,
			Energy = 10,
			EnergyGetSec = 1.5,
			Allowed = benchAllowed,
			RolesById = benchRoles,
			Live = snapshot,
			Observed = snapshot,
			HistoryReady = true,
			Plan = nil,
			RecentOrders = {},
			FailedUntil = {},
			LastSummonAt = -1,
			AliveRedUnits = snapshot.RedCount,
			State = "Observe",
			StateEnteredAt = 0,
			ThreatClearSince = nil,
			LastDefendExitAt = nil,
			MatchRemaining = 400,
		})
		table.insert(samples, (os.clock() - started) * 1000)
	end
	return percentile95(samples)
end

local sampleSmall = bench(100, 10)
local sampleLarge = bench(200, 32)
print(string.format("LOCAL_LUAU_P95_MS n=100 k=10 %.4f", sampleSmall))
print(string.format("LOCAL_LUAU_P95_MS n=200 k=32 %.4f", sampleLarge))
check(sampleSmall >= 0 and sampleLarge >= 0, "local timing samples were collected")

print(string.format("smart-summon-test passed=%d failed=%d", passed, failures))
if failures > 0 then
	error("smart-summon-test failed")
end
