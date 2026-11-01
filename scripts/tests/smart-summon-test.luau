-- SmartSummon policy, energy, and spawn transaction checks.
-- Requires ElementRules, IngameConstants, SmartSummonConfig, SmartSummonPolicy, StageUnitSpawnService, SmartSummonService in scope.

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
		OpeningAttackDone = partial.OpeningAttackDone == true,
		TacticalState = partial.TacticalState,
		TacticalStateEntered = partial.TacticalStateEntered,
		InboundRanged = partial.InboundRanged,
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
		check(result.Action == "Wait" and result.Reason == "save" and result.Plan ~= nil and result.Plan.BodyCount == 7 and result.Plan.TargetCost == 21, "ability 10 saves a 20-energy package instead of launching three bodies at energy 10")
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
local airAnswer = if high.UnitId ~= nil then high.UnitId elseif high.Plan ~= nil and high.Plan.Orders[1] ~= nil then high.Plan.Orders[1].UnitId else nil
local illegalAir = false
if high.Plan ~= nil then
	for _, order in high.Plan.Orders do
		if order.UnitId == 105 then
			illegalAir = true
		end
	end
end
check((airAnswer == 102 or airAnswer == 107) and not illegalAir, "lookahead does not revive an illegal air answer")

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
check(peaceful.Action == "Summon" and peaceful.UnitId == 101 and peacefulElementals == 0 and peaceful.Plan ~= nil and peaceful.Plan.BodyCount == 7 and peaceful.Plan.TargetCost == 21, "a safe mixed roster spends a 21-energy package without an elemental")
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
check(elementalDefense.Action == "Wait" and elementalDefense.Reason == "save" and elementalDefense.Plan ~= nil and elementalDefense.Plan.Tactical == "Defend" and elementalDefense.Plan.Orders[1].UnitId == 1001 and elementalDefense.Plan.TargetCost >= 20 and elementalDefense.PlanCancelled == "emergency", "a tower that can hold saves one 20-energy elemental answer instead of the attack plan")
local weakRed = { Id = 50, Hp = 30, MaxHp = 1000, X = 0, Z = 0 }
local urgentFly = SmartSummonPolicy.buildSnapshot({ air }, weakRed, blueTower, mixedRoles, 10)
local urgentDefense = decide({
	Ability = 10,
	Energy = 10,
	Allowed = mixedAllowed(101, 1001),
	RolesById = mixedRoles,
	Live = urgentFly,
	Observed = urgentFly,
	Now = 10,
	Plan = peaceful.Plan,
})
check(urgentDefense.Action == "Summon" and urgentDefense.UnitId == 1001 and urgentDefense.Reason == "defense-urgent" and urgentDefense.PlanCancelled == "emergency" and urgentDefense.Plan ~= nil and urgentDefense.Plan.TargetCost <= 10, "a tower that cannot hold launches the affordable defense immediately")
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
grown.RedTowerHp = 30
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
check(answered.UnitId == 1001 and answered.Reason == "defense-urgent", "a larger threat lets the elemental answer again")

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
check(onlyElemental.Action == "Wait" and onlyElemental.Reason == "save" and onlyElemental.Plan ~= nil and onlyElemental.Plan.LaunchReason == "elemental-only-roster" and onlyElemental.Plan.TargetCost == 20, "an elemental-only roster saves one 20-energy attack and records the reason")
local onlyElementalNow = decide({
	Ability = 10,
	Energy = 30,
	Allowed = mixedAllowed(1001),
	RolesById = mixedRoles,
	Live = quietMixed,
	Observed = quietMixed,
	Now = 10,
})
check(onlyElementalNow.Action == "Summon" and onlyElementalNow.Plan ~= nil and onlyElementalNow.Plan.BodyCount == 10 and onlyElementalNow.Plan.TargetCost == 20, "full energy commits the elemental package as one paid launch")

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
check(twoBodies.Action == "Wait" and twoBodies.Reason == "save" and twoBodies.Plan ~= nil and twoBodies.Plan.BodyCount == 7 and twoBodies.Plan.TargetCost == 21, "energy for two bodies still waits for the 21-energy package")
check(threeBodies.Action == "Wait" and threeBodies.Plan ~= nil and threeBodies.Plan.TargetCost == 21, "energy for three bodies still waits for the 21-energy package")
check(fourBodies.Action == "Wait" and fourBodies.Plan ~= nil and fourBodies.Plan.TargetCost == 21, "energy for four bodies still waits for the 21-energy package")
check(fourAgain.Action == "Summon" and fourAgain.Plan ~= nil and fourAgain.Plan.BodyCount == 7 and fourAgain.Plan.TargetCost == 21, "full energy commits seven bodies as one paid launch")
local swarmRoles = classifyExtra(unit(104, 3, 3, 5, 6, 45, 1, "Ground", "Walk", 10, "Melee", "Single", 0, "Dark"))
local nativeTrio = decide({
	Ability = 10,
	Energy = 9,
	Allowed = { swarmRoles[104] },
	RolesById = swarmRoles,
	Now = 10,
})
check(nativeTrio.Action == "Wait" and nativeTrio.Plan ~= nil and nativeTrio.Plan.BodyCount == 12 and nativeTrio.Plan.TargetCost == 12 and nativeTrio.Plan.LaunchReason == "body-cap", "a 3-body order repeats up to the body cap when 20 energy does not fit")
local shortSave = waveAt(4, 101)
check(shortSave.Action == "Wait" and shortSave.Reason == "save" and shortSave.Plan ~= nil and shortSave.Plan.BodyCount == 7 and shortSave.Plan.TargetCost == 21 and shortSave.SaveDeadline ~= nil, "energy for one body waits for the 21-energy package")
local heldWave = decide({
	Ability = 10,
	Energy = 4,
	Allowed = allowedOf(101),
	Now = 12,
	State = "Save",
	StateEnteredAt = 10,
	Plan = shortSave.Plan,
})
check(heldWave.Reason == "save" and heldWave.SaveDeadline == shortSave.SaveDeadline and heldWave.Plan ~= nil and heldWave.Plan.Id == shortSave.Plan.Id and heldWave.SaveTargetCost == 21, "a wave save keeps its plan id, cost, and deadline")
local brokeWave = waveAt(0, 101)
check(brokeWave.Action == "Wait" and brokeWave.Reason == "save" and brokeWave.UnitId == nil and brokeWave.Plan ~= nil and brokeWave.Plan.BodyCount == 6 and brokeWave.Plan.TargetCost == 18 and brokeWave.Plan.LaunchReason == "focus-shrink" and brokeWave.SaveDeadline ~= nil, "zero energy shrinks to a package that fits the save limit")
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
check(nativeHuge.Reason == "focus-shrink" and nativeHuge.Plan ~= nil and nativeHuge.Plan.BodyCount == 10 and nativeHuge.Plan.TargetCost == 8, "five-body orders stop at the 12-body cap and record the shrink")
local nativeRoles = classifyExtra(unit(204, 2, 13, 5, 8, 40, 1, "Ground", "Walk", 3, "Melee", "Single", 0, "None"))
local nativeOrder = decide({
	Ability = 10,
	Energy = 30,
	Allowed = { nativeRoles[204] },
	RolesById = nativeRoles,
	Now = 10,
})
check(nativeOrder.Reason == "native-multi-spawn" and nativeOrder.Plan ~= nil and nativeOrder.Plan.BodyCount == 13 and nativeOrder.Plan.Exception == "native-multi-spawn", "one order above 12 bodies stays a native multi-spawn")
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
local siegeOrders = 0
if finish.Plan ~= nil then
	for _, order in finish.Plan.Orders do
		if order.UnitId == 106 then
			siegeOrders += 1
		end
	end
end
check(finish.Action == "Summon" and finish.Reason ~= "tower-finish" and finish.Plan ~= nil and siegeOrders >= 3 and finish.Plan.TargetCost >= 20 and finish.Plan.TargetCost <= 30, "opening with siege commits at least three siege bodies in one 20 to 30 energy launch")

local isolated = 0
local focused = 0
local samples = { twoBodies, threeBodies, fourBodies, fourAgain, nativeTrio, peaceful }
for _, sample in samples do
	if sample.Action == "Summon" and sample.Plan ~= nil and sample.Plan.Purpose == "wave" then
		local reason = sample.Plan.LaunchReason
		local smallPeace = reason ~= "engaged-reinforce" and reason ~= "push-reinforce" and reason ~= "defense-urgent" and reason ~= "alive-cap" and reason ~= "energy-cap" and reason ~= "match-ending" and reason ~= "siege-cap" and reason ~= "focus-shrink" and reason ~= "body-cap" and reason ~= "native-multi-spawn"
		if smallPeace and sample.Plan.BodyCount ~= nil and sample.Plan.BodyCount <= 2 then
			isolated += 1
		end
		if sample.Plan.TargetCost ~= nil and sample.Plan.TargetCost >= 20 and sample.Plan.BodyCount ~= nil and sample.Plan.BodyCount >= 3 then
			focused += 1
		end
	end
end
check(isolated == 0 and focused >= 2, "safe openings launch a 20-energy package and do not drip one or two melee bodies")

local siegeSave = decide({ Ability = 10, Energy = 6, Allowed = allowedOf(106), Now = 10 })
local siegeAlmost = decide({ Ability = 10, Energy = 18, Allowed = allowedOf(106), Now = 10 })
check(siegeSave.Action == "Wait" and siegeSave.UnitId == nil and siegeSave.Plan ~= nil and siegeSave.Plan.BodyCount >= 3 and siegeSave.Plan.Orders[1].UnitId == 106, "opening does not send one siege while the package is still saving")
check(siegeAlmost.Action == "Wait" and siegeAlmost.Plan ~= nil and siegeAlmost.Plan.TargetCost == 24, "three affordable siege bodies still wait when a 20-energy package fits")

local press = battlefieldUnit(8, 101, "Red", "Walk", 80, 51)
local pushSnap = SmartSummonPolicy.buildSnapshot({ press }, redTower, blueTower, roles, 10)
local push = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 101),
	Live = pushSnap,
	Observed = pushSnap,
	Now = 10,
})
check(push.Action == "Summon" and push.UnitId == 106 and push.Plan ~= nil and push.Plan.BodyCount == 1 and push.Plan.LaunchReason == "push-reinforce" and push.Plan.MixReason == "no-ranged-candidate", "a living push gets one siege reinforcement")
local mixedOpening = decide({ Ability = 10, Energy = 30, Allowed = allowedOf(106, 105, 101), Now = 10 })
local mixedRangedDelay = 0
if mixedOpening.Plan ~= nil then
	for _, order in mixedOpening.Plan.Orders do
		if order.UnitId == 105 then
			mixedRangedDelay = order.Delay
			break
		end
	end
end
check(mixedOpening.Action == "Summon" and mixedOpening.Plan ~= nil and (mixedOpening.Plan.SiegeBodies or 0) >= 3 and (mixedOpening.Plan.RangedBodies or 0) >= 2 and (mixedOpening.Plan.MeleeBodies or 0) == 0 and mixedOpening.Plan.Orders[1].UnitId == 106 and mixedOpening.Plan.MixReason == "mixed" and mixedRangedDelay > 0, "opening saves ranged support with the siege and does not replace it with melee")
local savingMix = decide({ Ability = 10, Energy = 12, Allowed = allowedOf(106, 105), Now = 10 })
check(savingMix.Action == "Wait" and savingMix.Plan ~= nil and savingMix.Plan.SiegeBodies == 3 and (savingMix.Plan.RangedBodies or 0) >= 1 and (savingMix.Plan.TargetCost or 0) >= 21, "short energy waits for the mixed opening instead of launching siege alone")
local siegeFront = battlefieldUnit(11, 106, "Red", "Walk", 90, 51)
local shortPushSnap = SmartSummonPolicy.buildSnapshot({ siegeFront }, redTower, blueTower, roles, 10)
local shortSupport = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105, 101),
	Live = shortPushSnap,
	Observed = shortPushSnap,
	Now = 10,
})
check(shortSupport.UnitId == 105 and shortSupport.Plan ~= nil and (shortSupport.Plan.RangedBodies or 0) >= 1 and (shortSupport.Plan.SiegeBodies or 0) == 0 and shortSupport.Plan.LaunchReason == "ranged-reinforce", "a push short on ranged support reinforces ranged before another siege")
local coveredFront = {
	battlefieldUnit(12, 106, "Red", "Walk", 90, 51),
	battlefieldUnit(13, 106, "Red", "Walk", 88, 51),
	battlefieldUnit(14, 106, "Red", "Walk", 86, 51),
	battlefieldUnit(15, 105, "Red", "Walk", 84, nil),
}
local coveredSnap = SmartSummonPolicy.buildSnapshot(coveredFront, redTower, blueTower, roles, 10)
local coveredPush = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105, 101),
	Live = coveredSnap,
	Observed = coveredSnap,
	Now = 10,
})
check(coveredPush.UnitId == 106 and coveredPush.Plan ~= nil and coveredPush.Plan.BodyCount == 1 and coveredPush.Plan.LaunchReason == "push-reinforce" and coveredPush.Plan.MixReason == "support-sufficient", "enough ranged support lets a push add one siege")
local movingFront = {
	battlefieldUnit(16, 106, "Red", "Walk", 90, 51),
	battlefieldUnit(17, 106, "Red", "Walk", 88, 51),
	battlefieldUnit(18, 106, "Red", "Walk", 86, 51),
	battlefieldUnit(19, 105, "Red", "Walk", 76, nil),
}
local movingSnap = SmartSummonPolicy.buildSnapshot(movingFront, redTower, blueTower, roles, 10)
local movingPush = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105, 101),
	Live = movingSnap,
	Observed = movingSnap,
	Now = 10,
})
check(movingPush.UnitId == 106 and movingPush.Plan ~= nil and movingPush.Plan.MixReason == "support-sufficient", "ranged support still walking into the fight is not replaced by another ranged salvo")
local distantFront = {
	battlefieldUnit(20, 106, "Red", "Walk", 90, 51),
	battlefieldUnit(21, 105, "Red", "Walk", 20, nil),
}
local distantSnap = SmartSummonPolicy.buildSnapshot(distantFront, redTower, blueTower, roles, 10)
local distantPush = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105),
	Live = distantSnap,
	Observed = distantSnap,
	Now = 10,
})
check(distantPush.UnitId == 105 and distantPush.Plan ~= nil and distantPush.Plan.LaunchReason == "ranged-reinforce", "ranged support that cannot join the fight does not count as enough")
local inboundPush = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105, 101),
	Live = shortPushSnap,
	Observed = shortPushSnap,
	InboundRanged = 1,
	Now = 10,
})
check(inboundPush.UnitId == 106 and inboundPush.Plan ~= nil and inboundPush.Plan.MixReason == "support-inbound", "ranged support already committed inbound blocks a duplicate ranged launch")
local deadSupport = SmartSummonPolicy.buildSnapshot({
	battlefieldUnit(22, 106, "Red", "Walk", 90, 51),
	battlefieldUnit(23, 106, "Red", "Walk", 88, 51),
	battlefieldUnit(24, 106, "Red", "Walk", 86, 51),
}, redTower, blueTower, roles, 10)
local afterLoss = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105, 101),
	Live = deadSupport,
	Observed = deadSupport,
	Now = 10,
})
check(afterLoss.UnitId == 105 and afterLoss.Plan ~= nil and afterLoss.Plan.LaunchReason == "ranged-reinforce", "a push whose ranged support died reinforces ranged instead of repeating siege")
local flyHarasser = battlefieldUnit(25, 107, "Blue", "Fly", 80, nil)
local flySnap = SmartSummonPolicy.buildSnapshot({
	battlefieldUnit(26, 106, "Red", "Walk", 90, 51),
	flyHarasser,
}, redTower, blueTower, roles, 10)
local noAntiAir = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105),
	Live = flySnap,
	Observed = flySnap,
	Now = 10,
})
check(noAntiAir.UnitId == 106 and noAntiAir.Plan ~= nil and noAntiAir.Plan.MixReason == "no-ranged-answer" and (noAntiAir.Plan.RangedBodies or 0) == 0, "ground-only ranged support is not sent against a flying enemy")
local antiAir = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105, 102),
	Live = flySnap,
	Observed = flySnap,
	Now = 10,
})
check(antiAir.UnitId == 102 and antiAir.Plan ~= nil and antiAir.Plan.LaunchReason == "ranged-reinforce", "a flying enemy selects an anti-air ranged support over the slower ground ranged")
local splashUnits = table.clone(catalog)
table.insert(splashUnits, unit(301, 3, 1, 16, 12, 70, 1, "Ground", "Walk", 4, "Ranged", "Single", 0, "Dark"))
table.insert(splashUnits, unit(302, 3, 1, 16, 6, 70, 1, "Ground", "Walk", 4, "Ranged", "Multi", 8, "Dark"))
local splashRoles = SmartSummonPolicy.classifyUnits(splashUnits)
local weakBlues = {}
for index, x in { 50, 52, 54, 56 } do
	local body = battlefieldUnit(30 + index, 101, "Blue", "Walk", x, nil)
	body.Health = 40
	body.MaxHealth = 40
	table.insert(weakBlues, body)
end
local splashSnap = SmartSummonPolicy.buildSnapshot(weakBlues, redTower, blueTower, splashRoles, 10)
local splashOpening = decide({
	Ability = 10,
	Energy = 30,
	Allowed = { splashRoles[106], splashRoles[301], splashRoles[302], splashRoles[101] },
	RolesById = splashRoles,
	Live = splashSnap,
	Observed = splashSnap,
	Now = 10,
})
local splashBodies = if splashOpening.Plan ~= nil then splashOpening.Plan.RangedBodies or 0 else 0
local usedSplash = false
if splashOpening.Plan ~= nil then
	for _, order in splashOpening.Plan.Orders do
		if order.UnitId == 302 then
			usedSplash = true
		end
	end
end
check(splashOpening.Plan ~= nil and (splashOpening.Plan.SiegeBodies or 0) >= 3 and splashBodies >= 1 and usedSplash, "many weak enemies pull splash ranged support into the opening mix")
local slowUnits = table.clone(catalog)
table.insert(slowUnits, unit(303, 3, 1, 12, 6, 70, 2, "Ground", "Walk", 1, "Ranged", "Single", 0, "Dark"))
local slowRoles = SmartSummonPolicy.classifyUnits(slowUnits)
local slowLead = decide({
	Ability = 10,
	Energy = 30,
	Allowed = { slowRoles[106], slowRoles[303] },
	RolesById = slowRoles,
	Now = 10,
})
local siegeDelay = 0
if slowLead.Plan ~= nil then
	for _, order in slowLead.Plan.Orders do
		if order.UnitId == 106 then
			siegeDelay = order.Delay
			break
		end
	end
end
check(slowLead.Plan ~= nil and slowLead.Plan.Orders[1].UnitId == 303 and siegeDelay > 0 and (slowLead.Plan.SiegeBodies or 0) >= 3, "slower ranged support launches before the siege so they arrive together")
local unaffordableRoles = classifyExtra(unit(206, 11, 1, 5, 18, 600, 4, "Tower", "Walk", 2, "Melee", "Single", 0, "Earth"))
local unaffordableMix = decide({
	Ability = 10,
	Energy = 30,
	Allowed = { unaffordableRoles[206], unaffordableRoles[105], unaffordableRoles[101] },
	RolesById = unaffordableRoles,
	Now = 10,
})
check(unaffordableMix.Plan ~= nil and (unaffordableMix.Plan.SiegeBodies or 0) < 3 and (unaffordableMix.Plan.RangedBodies or 0) >= 1 and unaffordableMix.Plan.LaunchReason == "opening-escort-unaffordable" and (unaffordableMix.Plan.MeleeBodies or 0) == 0, "a mix that cannot fit three siege keeps ranged support and records the exception")
local slotMix = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105),
	AliveRedUnits = 37,
	Now = 10,
})
check(slotMix.Action == "Summon" and slotMix.Plan ~= nil and slotMix.Plan.SiegeBodies == 3 and (slotMix.Plan.RangedBodies or 0) == 0 and slotMix.Plan.LaunchReason == "opening-escort-unaffordable", "a slot shortage records the missing ranged escort instead of waiting forever")
local regroup = decide({ Ability = 10, Energy = 30, Allowed = allowedOf(106), OpeningAttackDone = true, Now = 10 })
check(regroup.Plan ~= nil and regroup.Plan.BodyCount >= 3 and regroup.Plan.LaunchReason ~= "push-reinforce", "a wiped front gathers siege again instead of sending one")
local towerThreat = battlefieldUnit(9, 103, "Blue", "Walk", 0, 50)
local mixedPressure = SmartSummonPolicy.buildSnapshot({ press, towerThreat }, redTower, blueTower, roles, 10)
local defendFirst = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 101),
	Live = mixedPressure,
	Observed = mixedPressure,
	Now = 10,
})
check(defendFirst.Plan ~= nil and defendFirst.Plan.Tactical == "Defend" and defendFirst.Plan.LaunchReason ~= "push-reinforce", "a tower threat outranks an attack advantage")
local defendMix = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105, 101),
	Live = mixedPressure,
	Observed = mixedPressure,
	Now = 10,
})
check(defendMix.Plan ~= nil and defendMix.Plan.Tactical == "Defend" and defendMix.Plan.LaunchReason ~= "ranged-reinforce" and defendMix.Plan.LaunchReason ~= "mixed", "an urgent tower threat is not delayed to complete a ranged mix")

local joined = decide({ Ability = 10, Energy = 30, Allowed = allowedOf(105, 104), Now = 10 })
local joinedMelee = 0
if joined.Plan ~= nil then
	for _, order in joined.Plan.Orders do
		if order.UnitId == 104 then
			joinedMelee += 1
		end
	end
end
check(joined.Action == "Summon" and joined.Plan ~= nil and joined.Plan.Orders[1].UnitId == 105 and joined.Plan.BodyCount >= 2 and joinedMelee == 0 and joined.Plan.FollowUp ~= nil and joined.Plan.FollowUp.Orders[1].UnitId == 104 and joined.Plan.FollowUpAt ~= nil and joined.Plan.FollowUpAt > 10 and joined.Plan.PathStraight == true, "slow ranged launches first and fast melee is scheduled to arrive at the fight")

local redFighter = battlefieldUnit(1, 101, "Red", "Walk", 50, 2)
local blueFighter = battlefieldUnit(2, 103, "Blue", "Walk", 50, 1)
local fight = SmartSummonPolicy.buildSnapshot({ redFighter, blueFighter }, redTower, blueTower, roles, 10)
local reinforce = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(101),
	OpeningAttackDone = true,
	Live = fight,
	Observed = fight,
	Now = 10,
})
local peaceMelee = decide({ Ability = 10, Energy = 30, Allowed = allowedOf(101), Now = 10 })
check(reinforce.Plan ~= nil and reinforce.Plan.LaunchReason == "engaged-reinforce" and reinforce.Plan.BodyCount <= 2, "one or two melee bodies can join a real fight")
check(peaceMelee.Plan ~= nil and peaceMelee.Plan.LaunchReason ~= "engaged-reinforce" and peaceMelee.Plan.BodyCount >= 3, "one or two melee bodies are not a peace attack")

local wideSiegeRoles = classifyExtra(unit(206, 11, 1, 5, 18, 600, 4, "Tower", "Walk", 2, "Melee", "Single", 0, "Earth"))
local wideSiege = decide({
	Ability = 10,
	Energy = 30,
	Allowed = { wideSiegeRoles[206], wideSiegeRoles[101] },
	RolesById = wideSiegeRoles,
	Now = 10,
})
check(wideSiege.Plan ~= nil and wideSiege.Plan.BodyCount == 2 and wideSiege.Plan.LaunchReason == "siege-cap" and wideSiege.Plan.Orders[1].UnitId == 206 and wideSiege.Plan.Orders[2].UnitId == 206, "three siege bodies that exceed 30 energy shrink without becoming a normal unit")
local ending = decide({ Ability = 10, Energy = 0, Allowed = allowedOf(101), MatchRemaining = 10, Now = 10 })
check(ending.Action == "Wait" and ending.Plan ~= nil and ending.Plan.LaunchReason == "match-ending" and ending.Plan.BodyCount == 2 and ending.Plan.TargetCost == 6 and ending.SaveDeadline ~= nil, "a match that is about to end shrinks the save instead of waiting forever")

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
local spawnInterval = IngameConstants.Summon.MinSpawnIntervalSeconds
check(bundleSummons == 1 and afterFirst.DecisionCount == 1 and afterFirst.SummonCount == 1 and afterFirst.ActiveWave ~= nil and afterFirst.ActiveWave.Bodies == 7 and afterFirst.ActiveWave.BodiesDone == 1 and afterFirst.ActiveWave.FirstReveal == 20, "ability 10 reveals the first paid body and keeps the rest queued")
bundleClock.Now = 20 + spawnInterval - 0.01
SmartSummonService.step(bundleClock.Now)
check(bundleSummons == 1, "the next body waits for the shared minimum spawn interval")
for body = 2, 7 do
	bundleClock.Now = 20 + (body - 1) * spawnInterval
	SmartSummonService.step(bundleClock.Now)
end
local finished = SmartSummonService.getDebugState()
check(bundleSummons == 7 and finished.SummonCount == 7 and #finished.WaveLog == 1 and finished.WaveLog[1].Status == "complete" and finished.WaveLog[1].BodiesDone == 7 and finished.WaveLog[1].EnergySpent == 21 and finished.WaveLog[1].FirstReveal == 20 and finished.WaveLog[1].LastReveal ~= nil and finished.WaveLog[1].LastReveal - finished.WaveLog[1].FirstReveal >= (6 * spawnInterval) - 1e-4, "seven bodies keep the minimum interval across the paid launch")
check(finished.WaveLog[1].MeleeBodies == 7 and finished.WaveLog[1].SiegeBodies == 0 and finished.WaveLog[1].RangedBodies == 0, "the wave log records siege, ranged, and melee body counts")
SmartSummonService.stop(9)

local jumpClock = { Playing = true, Token = 19, Now = 0 }
local jumpSummons = 0
local jumpContext = serviceContext(19, jumpClock, function()
	jumpSummons += 1
	return { Ok = true, SpawnedIds = { jumpSummons }, Failure = nil }
end)
jumpContext.Ability = 10
jumpContext.RedStartEnergy = 30
SmartSummonService.start(jumpContext)
SmartSummonService.step(0)
jumpClock.Now = 1
SmartSummonService.step(1)
check(jumpSummons == 2, "a late frame reveals one queued body instead of catching up")
SmartSummonService.stop(19)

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
failClock.Now = IngameConstants.Summon.MinSpawnIntervalSeconds
SmartSummonService.step(failClock.Now)
local failedWave = SmartSummonService.getDebugState()
check(failedWave.SummonCount == 1 and failedWave.RefundCount == 1 and failedWave.Energy == 27 and #failedWave.WaveLog == 1 and failedWave.WaveLog[1].Status == "partial" and failedWave.WaveLog[1].BodiesDone == 1, "a failed later order keeps the revealed body and refunds only that order")
failClock.Now += IngameConstants.Summon.MinSpawnIntervalSeconds
SmartSummonService.step(failClock.Now)
check(SmartSummonService.getDebugState().SummonCount == 1 and SmartSummonService.getDebugState().Energy == 27, "the launch stops after the failed order")
SmartSummonService.stop(11)

local rushUnits = {}
local rushClock = { Playing = true, Token = 12, Now = 0 }
local rushContext = serviceContext(12, rushClock, function()
	return { Ok = true, SpawnedIds = { 1 }, Failure = nil }
end)
rushContext.Ability = 10
rushContext.RedStartEnergy = 6
local weakRushTower = { Id = 50, Hp = 20, MaxHp = 1000, X = 0, Z = 0 }
rushContext.getBattlefield = function()
	return { Units = rushUnits, RedTower = weakRushTower, BlueTower = blueTower, Remaining = 400 }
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
rushClock.Now = 0.5
SmartSummonService.step(0.5)
local interrupted = SmartSummonService.getDebugState()
check(#interrupted.WaveLog >= 1 and interrupted.WaveLog[1].Status == "interrupted" and interrupted.WaveLog[1].BodiesDone == 0 and interrupted.SummonCount >= 1 and interrupted.Reason == "defense-urgent", "a tower that cannot hold cancels the attack save and launches defense")
SmartSummonService.stop(12)

local followField = {}
local followClock = { Playing = true, Token = 13, Now = 0 }
local followContext = serviceContext(13, followClock, function()
	local id = #followField + 1
	table.insert(followField, {
		Id = id,
		UnitType = 105,
		Team = "Red",
		Health = 70,
		MaxHealth = 70,
		Damage = 7,
		FireRate = 4,
		MoveSpeed = 3,
		MoveType = "Walk",
		X = 0,
		Z = 0,
		TargetId = nil,
		IsTower = false,
		ElementType = "Dark",
	})
	return { Ok = true, SpawnedIds = { id }, Failure = nil }
end)
followContext.Ability = 10
followContext.RedStartEnergy = 30
followContext.AllowedIds = { 105, 104 }
followContext.Units = { tower, catalog[5], catalog[6] }
followContext.getBattlefield = function()
	return { Units = followField, RedTower = redTower, BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(followContext)
SmartSummonService.step(0)
check(SmartSummonService.getDebugState().SummonCount == 1 and SmartSummonService.getDebugState().PlanCancelled ~= "follow-lost", "the ranged salvo does not release its melee follow with the first body")
for rangedBody = 2, 7 do
	followClock.Now = (rangedBody - 1) * IngameConstants.Summon.MinSpawnIntervalSeconds
	SmartSummonService.step(followClock.Now)
end
check(SmartSummonService.getDebugState().SummonCount == 7 and SmartSummonService.getDebugState().PlanCancelled ~= "follow-lost", "the melee follow stays scheduled while the ranged units are alive")
table.clear(followField)
followClock.Now += 0.05
SmartSummonService.step(followClock.Now)
local followState = SmartSummonService.getDebugState()
check(followState.SummonCount == 7 and followState.PlanCancelled == "follow-lost", "the melee follow is cancelled after the ranged leader is gone")
SmartSummonService.stop(13)

local multiClock = { Playing = true, Token = 15, Now = 0 }
local multiSummons = 0
local multiContext = serviceContext(15, multiClock, function()
	multiSummons += 1
	return { Ok = true, SpawnedIds = { multiSummons }, Failure = nil }
end)
multiContext.Ability = 1
multiContext.RedStartEnergy = 6
multiContext.AllowedIds = { 104 }
multiContext.Units = catalog
SmartSummonService.start(multiContext)
SmartSummonService.step(0)
check(multiSummons == 1 and SmartSummonService.getDebugState().Energy == 3, "a 3-body order spends its cost once and reveals the first body")
multiClock.Now = IngameConstants.Summon.MinSpawnIntervalSeconds - 0.01
SmartSummonService.step(multiClock.Now)
check(multiSummons == 1, "bodies inside one order wait for the shared minimum interval")
multiClock.Now = IngameConstants.Summon.MinSpawnIntervalSeconds
SmartSummonService.step(multiClock.Now)
multiClock.Now = IngameConstants.Summon.MinSpawnIntervalSeconds * 2
SmartSummonService.step(multiClock.Now)
check(multiSummons == 3 and SmartSummonService.getDebugState().Energy == 3, "the remaining bodies of the order keep the interval without another charge")
SmartSummonService.stop(15)

local tuned = IngameConstants.Summon.MinSpawnIntervalSeconds
IngameConstants.Summon.MinSpawnIntervalSeconds = 0.3
local tunedClock = { Playing = true, Token = 16, Now = 0 }
local tunedSummons = 0
local tunedContext = serviceContext(16, tunedClock, function()
	tunedSummons += 1
	return { Ok = true, SpawnedIds = { tunedSummons }, Failure = nil }
end)
tunedContext.Ability = 10
tunedContext.RedStartEnergy = 30
SmartSummonService.start(tunedContext)
SmartSummonService.step(0)
tunedClock.Now = 0.2
SmartSummonService.step(0.2)
check(tunedSummons == 1, "raising the shared interval to 0.3 holds the next body at 0.2 seconds")
tunedClock.Now = 0.3
SmartSummonService.step(0.3)
check(tunedSummons == 2, "the next body uses the updated shared interval")
IngameConstants.Summon.MinSpawnIntervalSeconds = tuned
SmartSummonService.stop(16)

local preemptClock = { Playing = true, Token = 17, Now = 0 }
local preemptSummons = 0
local preemptUnits = {}
local preemptContext = serviceContext(17, preemptClock, function()
	preemptSummons += 1
	return { Ok = true, SpawnedIds = { preemptSummons }, Failure = nil }
end)
preemptContext.Ability = 10
preemptContext.RedStartEnergy = 30
local preemptTower = { Id = 50, Hp = 20, MaxHp = 1000, X = 0, Z = 0 }
preemptContext.getBattlefield = function()
	return { Units = preemptUnits, RedTower = preemptTower, BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(preemptContext)
SmartSummonService.step(0)
table.insert(preemptUnits, {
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
preemptClock.Now = IngameConstants.Summon.MinSpawnIntervalSeconds * 0.5
SmartSummonService.step(preemptClock.Now)
check(preemptSummons == 1, "an emergency defense waits out the minimum interval after the last reveal")
preemptClock.Now = IngameConstants.Summon.MinSpawnIntervalSeconds
SmartSummonService.step(preemptClock.Now)
check(preemptSummons == 2 and SmartSummonService.getDebugState().Reason == "defense-urgent", "the defense body is revealed on the next legal interval")
SmartSummonService.stop(17)

local restartClock = { Playing = true, Token = 14, Now = 0 }
local restartContext = serviceContext(14, restartClock, function()
	return { Ok = true, SpawnedIds = { 1 }, Failure = nil }
end)
restartContext.Ability = 10
restartContext.RedStartEnergy = 6
SmartSummonService.start(restartContext)
SmartSummonService.step(0)
local restarted = SmartSummonService.getDebugState()
check(restarted.SummonCount == 0 and #restarted.WaveLog == 0 and restarted.ActiveWave ~= nil, "a restarted match does not keep the previous launch or wait forever")
SmartSummonService.stop(14)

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
