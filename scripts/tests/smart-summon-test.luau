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
		OpeningEnergyTarget = partial.OpeningEnergyTarget,
		EmergencyClearActive = partial.EmergencyClearActive,
		ElementalWindowOpen = partial.ElementalWindowOpen,
		InterceptCovered = partial.InterceptCovered,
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
do
	local premium = table.clone(role(107))
	premium.ReqEnergy = 12
	premium.DPSPerEnergy = 999
	local budgetDefense = { premium, role(102) }
	local function respond(snapshot, held)
		return decide({ Ability = 10, Allowed = budgetDefense, Energy = 5, Live = snapshot, Observed = snapshot,
			OpeningAttackDone = true, Plan = held, Now = 10 })
	end
	local holding = respond(mixedFly, nil)
	check(holding.Plan ~= nil and holding.Plan.Kind == "Save", "safe tower still saves for a focused defense")
	local immediate = respond(urgentFly, nil)
	check(immediate.UnitId == 102 and immediate.Action == "Summon", "lethal single attacker cannot bait waiting for an unaffordable preferred defender")
	local interrupted = respond(urgentFly, holding.Plan)
	check(interrupted.UnitId == 102 and interrupted.Action == "Summon", "lethal tower pressure interrupts a previously safe defense saving plan")
end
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
local elementalOrder = SmartSummonPolicy.orderElementalsLast({
	{ UnitId = 1001, Category = "Defense", Delay = 0 },
	{ UnitId = 101, Category = "Defense", Delay = 0.4 },
	{ UnitId = 1002, Category = "Defense", Delay = 0 },
	{ UnitId = 105, Category = "Defense", Delay = 0.2 },
})
check(elementalOrder[1].UnitId == 101 and elementalOrder[1].Delay == 0.4 and elementalOrder[2].UnitId == 105 and elementalOrder[3].UnitId == 1001 and elementalOrder[4].UnitId == 1002, "a mixed bundle keeps normal order and reveals elementals last")
local elementalWindow = SmartSummonConfig.ElementalSpawnWindowSeconds
local elementalCap = SmartSummonConfig.ElementalSpawnMaxBodiesPerWindow
local elementalTimes = { 0, 0.2, 0.4 }
check(not SmartSummonPolicy.elementalRevealAllowed(elementalTimes, 0.6, elementalWindow, elementalCap), "the fourth elemental body waits inside the 5 second window")
check(not SmartSummonPolicy.elementalRevealAllowed(elementalTimes, 4.999, elementalWindow, elementalCap), "a record 4.999 seconds old still fills the window")
local expiredOnce = SmartSummonPolicy.pruneElementalReveals(elementalTimes, 5, elementalWindow)
check(#expiredOnce == 2 and expiredOnce[1] == 0.2 and expiredOnce[2] == 0.4, "exactly 5 seconds expires only the oldest elemental record")
check(SmartSummonPolicy.elementalRevealAllowed(elementalTimes, 5, elementalWindow, elementalCap), "one elemental slot opens when the oldest record expires")
local groundEnemy = battlefieldUnit(21, 101, "Blue", "Walk", 8, 50)
local groundDefenseSnap = SmartSummonPolicy.buildSnapshot({ groundEnemy }, redTower, blueTower, mixedRoles, 10)
local mixedDefense = decide({
	Ability = 10,
	Energy = 30,
	Allowed = mixedAllowed(101, 1001),
	RolesById = mixedRoles,
	Live = groundDefenseSnap,
	Observed = groundDefenseSnap,
	Now = 10,
})
local mixedNormalBeforeElemental = mixedDefense.Plan ~= nil
local mixedElementalCount = 0
if mixedDefense.Plan ~= nil then
	local seenElemental = false
	for _, order in mixedDefense.Plan.Orders do
		if order.UnitId == 1001 then
			seenElemental = true
			mixedElementalCount += 1
		elseif seenElemental then
			mixedNormalBeforeElemental = false
		end
	end
	mixedNormalBeforeElemental = mixedNormalBeforeElemental and mixedDefense.Plan.Orders[1].UnitId == 101 and mixedElementalCount > 0
end
check(mixedDefense.Action == "Summon" and mixedDefense.UnitId == 101 and mixedNormalBeforeElemental, "a defense bundle that can include an elemental summons normal attackers first")
local windowClosed = decide({
	Ability = 10,
	Energy = 30,
	Allowed = mixedAllowed(101, 1001),
	RolesById = mixedRoles,
	Live = groundDefenseSnap,
	Observed = groundDefenseSnap,
	Now = 10,
	ElementalWindowOpen = false,
})
local closedElementals = 0
if windowClosed.Plan ~= nil then
	for _, order in windowClosed.Plan.Orders do
		if order.UnitId == 1001 then
			closedElementals += 1
		end
	end
end
check(windowClosed.UnitId == 101 and closedElementals == 0, "a closed elemental window still summons a legal normal attacker")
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
	OpeningAttackDone = true,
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
	OpeningAttackDone = true,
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
	OpeningAttackDone = true,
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
	OpeningAttackDone = true,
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
	OpeningAttackDone = true,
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
	OpeningAttackDone = true,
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
	OpeningAttackDone = true,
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
	OpeningAttackDone = true,
	Now = 10,
})
check(noAntiAir.UnitId == 106 and noAntiAir.Plan ~= nil and noAntiAir.Plan.MixReason == "no-ranged-answer" and (noAntiAir.Plan.RangedBodies or 0) == 0, "ground-only ranged support is not sent against a flying enemy")
local antiAir = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105, 102),
	Live = flySnap,
	Observed = flySnap,
	OpeningAttackDone = true,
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
	OpeningAttackDone = true,
	Live = mixedPressure,
	Observed = mixedPressure,
	Now = 10,
})
check(defendFirst.Plan ~= nil and defendFirst.Plan.Tactical == "Defend" and defendFirst.Plan.LaunchReason ~= "push-reinforce", "a tower threat outranks an attack advantage")
local defendMix = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106, 105, 101),
	OpeningAttackDone = true,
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

local function openingAt(energy: number, target: number): SmartSummonPolicy.Decision
	return decide({
		Ability = 10,
		Energy = energy,
		OpeningEnergyTarget = target,
		Allowed = allowedOf(101),
		Now = 10,
	})
end
local belowTarget = openingAt(24, 27)
check(belowTarget.Action == "Wait" and belowTarget.Plan ~= nil and belowTarget.Plan.TargetCost == 21 and belowTarget.Plan.LaunchEnergy == 27 and belowTarget.Plan.OpeningEnergyTarget == 27, "an opening whose package costs 21 still waits for a drawn target of 27")
local reachedTarget = openingAt(27, 27)
check(reachedTarget.Action == "Summon" and reachedTarget.Plan ~= nil and reachedTarget.Plan.TargetCost == 21 and reachedTarget.Plan.LaunchEnergy == 27, "reaching the drawn target launches without spending the leftover energy on filler")
check(openingAt(19, 20).Action == "Wait" and openingAt(20, 20).Action == "Wait" and openingAt(21, 20).Action == "Summon", "target 20 does not launch before the package cost")
check(openingAt(24, 25).Action == "Wait" and openingAt(25, 25).Action == "Summon", "target 25 launches only once energy reaches 25")
check(openingAt(29, 30).Action == "Wait" and openingAt(30, 30).Action == "Summon", "target 30 launches only at 30")
local firstTarget, firstSeed = SmartSummonPolicy.rollOpeningEnergyTarget(11)
local sameTarget, sameSeed = SmartSummonPolicy.rollOpeningEnergyTarget(11)
local sawTargetMin = false
local sawTargetMax = false
local targetsInRange = true
for sample = 1, 500 do
	local value = SmartSummonPolicy.rollOpeningEnergyTarget(sample)
	if value < 20 or value > 30 then
		targetsInRange = false
	end
	if value == 20 then
		sawTargetMin = true
	end
	if value == 30 then
		sawTargetMax = true
	end
end
check(firstTarget == sameTarget and firstSeed == sameSeed and targetsInRange and sawTargetMin and sawTargetMax, "the opening target is a reproducible integer from 20 through 30")
check(SmartSummonPolicy.openingTargetValid(20, 30, 30) and not SmartSummonPolicy.openingTargetValid(20, 31, 30) and not SmartSummonPolicy.openingTargetValid(20.5, 30, 30), "opening target bounds stay integers at or below the energy cap")

local function nearbyBlue(id: number, x: number, move: string, health: number?): SmartSummonPolicy.BattlefieldUnit
	local body = battlefieldUnit(id, 101, "Blue", move, x, 50)
	if health ~= nil then
		body.Health = health
	end
	return body
end
local function clearUnits(count: number, x: number, move: string): { SmartSummonPolicy.BattlefieldUnit }
	local list = {}
	for index = 1, count do
		table.insert(list, nearbyBlue(index, x, move, nil))
	end
	return list
end
local function clearTower(hp: number): SmartSummonPolicy.TowerView
	return { Id = 50, Hp = hp, MaxHp = 1000, X = 0, Z = 0 }
end
local atSixty = SmartSummonPolicy.findEmergencyClear({ clearTower(600) }, clearUnits(3, 4, "Walk"))
local justUnder = SmartSummonPolicy.findEmergencyClear({ clearTower(599) }, clearUnits(3, 4, "Walk"))
local justOver = SmartSummonPolicy.findEmergencyClear({ clearTower(601) }, clearUnits(3, 4, "Walk"))
local twoEnemies = SmartSummonPolicy.findEmergencyClear({ clearTower(500) }, clearUnits(2, 4, "Walk"))
local onRadius = SmartSummonPolicy.findEmergencyClear({ clearTower(500) }, clearUnits(3, 10, "Walk"))
local insideRadius = SmartSummonPolicy.findEmergencyClear({ clearTower(500) }, clearUnits(3, 9.99, "Walk"))
local outsideRadius = SmartSummonPolicy.findEmergencyClear({ clearTower(500) }, clearUnits(3, 10.01, "Walk"))
local flying = SmartSummonPolicy.findEmergencyClear({ clearTower(500) }, clearUnits(3, 8, "Fly"))
local deadGroup = clearUnits(3, 4, "Walk")
deadGroup[3].Health = 0
local deadIgnored = SmartSummonPolicy.findEmergencyClear({ clearTower(500) }, deadGroup)
local duplicate = clearUnits(3, 4, "Walk")
duplicate[3].Id = duplicate[2].Id
local duplicateIgnored = SmartSummonPolicy.findEmergencyClear({ clearTower(500) }, duplicate)
local destroyed = SmartSummonPolicy.findEmergencyClear({ clearTower(0) }, clearUnits(3, 4, "Walk"))
local otherTower = { Id = 60, Hp = 500, MaxHp = 1000, X = 80, Z = 0 }
local mixedTowers = {
	nearbyBlue(1, 2, "Walk", nil),
	nearbyBlue(2, 80, "Walk", nil),
	nearbyBlue(3, 82, "Walk", nil),
	nearbyBlue(4, 84, "Walk", nil),
}
local independent = SmartSummonPolicy.findEmergencyClear({ clearTower(500), otherTower }, mixedTowers)
check(atSixty ~= nil and justUnder ~= nil and justOver == nil, "emergency clear includes 60 percent and below, not 60.1 percent")
check(twoEnemies == nil and insideRadius ~= nil and onRadius ~= nil and outsideRadius == nil, "emergency clear counts three living enemies at 10 studs or closer")
check(flying ~= nil and flying.Fly == 3 and flying.Ground == 0, "flying enemies use horizontal distance")
check(deadIgnored == nil and duplicateIgnored == nil and destroyed == nil, "dead units, duplicate ids, and a destroyed tower do not enter emergency clear")
check(independent ~= nil and independent.TowerId == 60, "each tower is judged with its own nearby enemies")

do
	local secondary = SmartSummonPolicy.buildSnapshot(mixedTowers, redTower, blueTower, roles, 10, { redTower, otherTower })
	local response = decide({ Ability = 10, Energy = 3, OpeningEnergyTarget = 27, Allowed = allowedOf(101, 106), Live = secondary, Observed = secondary, Now = 10 })
	check(secondary.EmergencyClear and secondary.EmergencyTowerId == 60 and secondary.EmergencyGround == 3 and response.Reason == "emergency-clear" and response.UnitId == 101, "attacking the secondary tower bypasses opening savings and selects a ground defender")
	local remaining = SmartSummonPolicy.buildSnapshot({mixedTowers[1], mixedTowers[2]}, redTower, blueTower, roles, 11, {redTower, otherTower}, 60)
	check(not remaining.EmergencyClear and remaining.EmergencyTowerId == 60 and remaining.EmergencyEnemies == 1, "release grace tracks remaining enemies at the same secondary tower")
	local gone = SmartSummonPolicy.buildSnapshot({mixedTowers[1]}, redTower, blueTower, roles, 12, {redTower, otherTower}, 60)
	check(not gone.EmergencyClear and gone.EmergencyEnemies == 0, "an enemy at a different tower cannot prolong emergency summons")
	local lower = decide({ Ability = 9, Energy = 3, Allowed = allowedOf(101, 106), Live = secondary, Observed = secondary, Now = 10 })
	check(lower.Reason ~= "emergency-clear", "secondary tower emergency policy remains gated to level ten")
end

do
	local antiAirOnly = table.clone(role(102))
	antiAirOnly.CanAttackGround = false
	antiAirOnly.AttackType = "Fly"
	local groundPush = SmartSummonPolicy.buildSnapshot({ battlefieldUnit(25, 106, "Red", "Walk", 90, 51), battlefieldUnit(26, 101, "Blue", "Walk", 80, nil) }, redTower, blueTower, roles, 10)
	local response = decide({ Ability = 10, Energy = 30, Allowed = { role(106), antiAirOnly }, Live = groundPush, Observed = groundPush, OpeningAttackDone = true, Now = 10 })
	check(response.UnitId == 106 and response.Plan ~= nil and response.Plan.MixReason == "no-ranged-answer", "a ground-only push does not buy an air-only escort")
end

local clearSnap = SmartSummonPolicy.buildSnapshot(clearUnits(3, 4, "Walk"), clearTower(500), blueTower, roles, 10)
local immediate = decide({
	Ability = 10,
	Energy = 6,
	OpeningEnergyTarget = 27,
	Allowed = allowedOf(101, 106),
	Live = clearSnap,
	Observed = clearSnap,
	Now = 10,
})
check(immediate.Action == "Summon" and immediate.UnitId == 101 and immediate.Reason == "emergency-clear" and immediate.Plan ~= nil and immediate.Plan.TargetCost == 3 and immediate.Plan.Tactical == "EmergencyClear", "emergency clear spends the affordable normal unit before the opening target")
local elementalClear = decide({
	Ability = 10,
	Energy = 6,
	Allowed = { mixedRoles[1001], mixedRoles[101] },
	RolesById = mixedRoles,
	Live = clearSnap,
	Observed = clearSnap,
	Now = 10,
})
check(elementalClear.UnitId == 101 and elementalClear.Reason == "emergency-clear", "a cheaper elemental is not the emergency clear answer")
local poorClear = decide({
	Ability = 10,
	Energy = 2,
	Allowed = allowedOf(101),
	Live = clearSnap,
	Observed = clearSnap,
	Now = 10,
})
check(poorClear.Action == "Wait" and poorClear.Reason == "emergency-clear-energy" and poorClear.UnitId == nil, "emergency clear waits for a normal unit it can afford")
local noAnswer = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(106),
	Live = clearSnap,
	Observed = clearSnap,
	Now = 10,
})
check(noAnswer.Action == "Wait" and noAnswer.Reason == "emergency-clear-no-answer", "siege units do not substitute for an emergency clear answer")
local flyClearSnap = SmartSummonPolicy.buildSnapshot(clearUnits(3, 6, "Fly"), clearTower(500), blueTower, roles, 10)
local flyClear = decide({
	Ability = 10,
	Energy = 12,
	Allowed = allowedOf(105, 102),
	Live = flyClearSnap,
	Observed = flyClearSnap,
	Now = 10,
})
check(flyClear.UnitId == 102 and flyClear.Reason == "emergency-clear", "emergency clear picks an anti-air normal unit against flying enemies")
local affordableClear = decide({
	Ability = 10,
	Energy = 4,
	OpeningEnergyTarget = 27,
	Allowed = allowedOf(101, 102),
	Live = clearSnap,
	Observed = clearSnap,
	Now = 10,
})
check(affordableClear.Action == "Summon" and affordableClear.UnitId == 101 and affordableClear.Reason == "emergency-clear" and affordableClear.Plan ~= nil and affordableClear.Plan.TargetCost == 3 and #affordableClear.Plan.Orders == 1, "emergency clear summons the affordable normal unit instead of saving for a costlier one")
check(poorClear.Plan == nil and (poorClear.SaveTargetCost == nil or poorClear.SaveTargetCost == 0), "emergency clear energy wait does not keep a bundle save target")
local bothAffordable = decide({
	Ability = 10,
	Energy = 6,
	OpeningEnergyTarget = 30,
	Allowed = allowedOf(101, 102),
	Live = clearSnap,
	Observed = clearSnap,
	Now = 10,
})
check(bothAffordable.Action == "Summon" and bothAffordable.Plan ~= nil and bothAffordable.Plan.Kind ~= "Save" and (bothAffordable.Plan.TargetCost or 0) <= 6 and #bothAffordable.Plan.Orders == 1, "emergency clear spends one affordable order immediately while both normal units fit")
local slotClear = decide({
	Ability = 10,
	Energy = 30,
	Allowed = allowedOf(101),
	Live = clearSnap,
	Observed = clearSnap,
	AliveRedUnits = SmartSummonConfig.MaxRedAliveUnits,
	Now = 10,
})
check(slotClear.Action == "Wait" and slotClear.Reason == "emergency-clear-slots" and slotClear.Plan == nil, "emergency clear records a full survival cap separately from an energy wait")
local afterClear = decide({
	Ability = 10,
	Energy = 24,
	OpeningEnergyTarget = 27,
	Allowed = allowedOf(101),
	Now = 12,
})
check(afterClear.Action == "Wait" and afterClear.Plan ~= nil and afterClear.Plan.OpeningEnergyTarget == 27, "the same opening target remains after the emergency")

-- 4-2 lone tower attacker intercept during the opening save
local function loneSnap(units: { SmartSummonPolicy.BattlefieldUnit }, tower: SmartSummonPolicy.TowerView?, towers: { SmartSummonPolicy.TowerView }?): SmartSummonPolicy.Snapshot
	return SmartSummonPolicy.buildSnapshot(units, tower or redTower, blueTower, roles, 10, towers)
end
local loneAttacker = battlefieldUnit(70, 101, "Blue", "Walk", 4, 50)
local loneView = loneSnap({ loneAttacker })
check(loneView.InterceptTowerId == 50 and loneView.InterceptAttackerId == 70 and not loneView.InterceptFly and not loneView.InterceptCovered, "a lone blue unit targeting the red tower inside its range is an intercept target")
local approachView = loneSnap({ battlefieldUnit(71, 101, "Blue", "Walk", 20, 50) })
local untargetedView = loneSnap({ battlefieldUnit(72, 101, "Blue", "Walk", 4, nil) })
check(approachView.InterceptTowerId == 0 and untargetedView.InterceptTowerId == 0, "approaching the tower or standing near it without targeting it is not an intercept target")
local radiusTower = { Id = 50, Hp = 1000, MaxHp = 1000, X = 0, Z = 0, Radius = 3 }
local surfaceView = loneSnap({ battlefieldUnit(73, 101, "Blue", "Walk", 7.5, 50) }, radiusTower)
local centerView = loneSnap({ battlefieldUnit(73, 101, "Blue", "Walk", 7.5, 50) })
check(surfaceView.InterceptTowerId == 50 and centerView.InterceptTowerId == 0, "attack range is measured from the tower surface like combat")
local hitTower = { Id = 50, Hp = 990, MaxHp = 1000, X = 0, Z = 0, HitAt = 9.5 }
local staleHitTower = { Id = 50, Hp = 990, MaxHp = 1000, X = 0, Z = 0, HitAt = 8 }
local hitView = loneSnap({ battlefieldUnit(74, 101, "Blue", "Walk", 8, 50) }, hitTower)
local staleHitView = loneSnap({ battlefieldUnit(74, 101, "Blue", "Walk", 8, 50) }, staleHitTower)
check(hitView.InterceptTowerId == 50 and staleHitView.InterceptTowerId == 0, "a fresh tower hit confirms the only unit targeting it")
local flyView = loneSnap({ battlefieldUnit(75, 107, "Blue", "Fly", 10, 50) })
check(flyView.InterceptTowerId == 50 and flyView.InterceptFly, "a flying lone attacker is detected with its flying move type")
local pairView = loneSnap({ battlefieldUnit(76, 101, "Blue", "Walk", 4, 50), battlefieldUnit(77, 101, "Blue", "Walk", 3, 50) })
check(pairView.InterceptTowerId == 0, "two units attacking the same tower are not a lone attacker")
local deadAttacker = battlefieldUnit(78, 101, "Blue", "Walk", 4, 50)
deadAttacker.Health = 0
check(loneSnap({ deadAttacker }).InterceptTowerId == 0, "a dead attacker is not an intercept target")
local subTower = { Id = 60, Hp = 1000, MaxHp = 1000, X = 30, Z = 0 }
local subAttacker = battlefieldUnit(79, 101, "Blue", "Walk", 27, 60)
local subView = loneSnap({ subAttacker }, redTower, { redTower, subTower })
local firstTowerOnly = loneSnap({ subAttacker })
check(subView.InterceptTowerId == 60 and firstTowerOnly.InterceptTowerId == 0, "every red tower is checked, not only the first tower view")
local coveredView = loneSnap({ loneAttacker, battlefieldUnit(80, 101, "Red", "Walk", 6, 70) })
local farAlly = battlefieldUnit(81, 101, "Red", "Walk", 60, nil)
local farView = loneSnap({ loneAttacker, farAlly })
local siegeAlly = loneSnap({ loneAttacker, battlefieldUnit(82, 106, "Red", "Walk", 5, nil) })
check(coveredView.InterceptCovered and not farView.InterceptCovered and not siegeAlly.InterceptCovered, "only a nearby normal unit that can hit the attacker covers the intercept")

local function interceptDecide(partial: { [string]: any }): SmartSummonPolicy.Decision
	local snap = partial.Snap or loneView
	return decide({
		Ability = partial.Ability or 10,
		Energy = if partial.Energy ~= nil then partial.Energy else 6,
		OpeningEnergyTarget = 27,
		OpeningAttackDone = partial.OpeningAttackDone,
		Allowed = partial.Allowed or allowedOf(101, 106),
		Live = snap,
		Observed = snap,
		InterceptCovered = partial.InterceptCovered,
		Now = 10,
	})
end
local intercept = interceptDecide({})
check(intercept.Action == "Summon" and intercept.UnitId == 101 and intercept.Reason == "intercept" and intercept.State == "Intercept", "target 27 with 6 energy summons the cost-3 answer against a lone tower attacker")
check(intercept.Plan ~= nil and #intercept.Plan.Orders == 1 and intercept.Plan.TargetCost == 3 and intercept.Plan.Tactical == "Intercept" and intercept.Plan.InterceptAttackerId == 70 and intercept.PlanCancelled == "intercept", "the intercept is one order linked to the attacker and cancels the attack save")
local cheapFirst = interceptDecide({ Allowed = allowedOf(102, 101) })
check(cheapFirst.UnitId == 101 and cheapFirst.Plan ~= nil and cheapFirst.Plan.TargetCost == 3, "the intercept spends the cheapest answer and keeps the rest for the opening")
local flyIntercept = interceptDecide({ Snap = flyView, Energy = 10, Allowed = allowedOf(101, 102) })
check(flyIntercept.UnitId == 102 and flyIntercept.Reason == "intercept", "a flying attacker gets an anti-air normal unit")
local flyNoAnswer = interceptDecide({ Snap = flyView, Energy = 10, Allowed = allowedOf(101, 105) })
check(flyNoAnswer.State ~= "Intercept" and flyNoAnswer.Reason ~= "intercept", "without an anti-air normal unit the intercept falls back to normal tactics")
local elementalOnlyAnswer = decide({
	Ability = 10,
	Energy = 6,
	OpeningEnergyTarget = 27,
	Allowed = { mixedRoles[1001] },
	RolesById = mixedRoles,
	Live = loneView,
	Observed = loneView,
	Now = 10,
})
check(elementalOnlyAnswer.Reason ~= "intercept" and elementalOnlyAnswer.State ~= "Intercept", "an elemental is never the intercept answer")
local poorIntercept = interceptDecide({ Energy = 2 })
check(poorIntercept.Action == "Wait" and poorIntercept.Reason == "intercept-energy" and poorIntercept.Plan == nil, "the intercept waits only for the first answer cost")
local approachDecision = interceptDecide({ Snap = approachView })
check(approachDecision.Action == "Wait" and approachDecision.State ~= "Intercept", "an approaching unit does not break the opening save")
local coveredDecision = interceptDecide({ Snap = coveredView })
local pendingCovered = interceptDecide({ InterceptCovered = true })
check(coveredDecision.Action == "Wait" and coveredDecision.Reason == "intercept-covered" and pendingCovered.Action == "Wait" and pendingCovered.Reason == "intercept-covered", "an ally already engaging or a pending intercept order prevents another order")
local afterOpening = interceptDecide({ OpeningAttackDone = true })
local lowerAbility = interceptDecide({ Ability = 9 })
check(afterOpening.Reason ~= "intercept" and lowerAbility.Reason ~= "intercept", "the intercept only runs at ability 10 before the opening attack")
local promoteSnap = SmartSummonPolicy.buildSnapshot({
	battlefieldUnit(83, 101, "Blue", "Walk", 4, 50),
	battlefieldUnit(84, 101, "Blue", "Walk", 6, nil),
	battlefieldUnit(85, 101, "Blue", "Walk", 7, nil),
}, clearTower(500), blueTower, roles, 10)
local promoted = interceptDecide({ Snap = promoteSnap })
check(promoteSnap.InterceptTowerId == 50 and promoted.Reason == "emergency-clear", "the 4-1 emergency clear outranks the intercept")
local afterIntercept = interceptDecide({ Snap = emptySnapshot(10), Energy = 3, Allowed = allowedOf(101) })
check(afterIntercept.Action == "Wait" and afterIntercept.Plan ~= nil and afterIntercept.Plan.OpeningEnergyTarget == 27 and afterIntercept.Plan.LaunchEnergy == 27, "once the attacker is gone the opening save returns to the same target 27")
local staleView = decide({
	Ability = 10,
	Energy = 12,
	OpeningEnergyTarget = 27,
	Allowed = allowedOf(101),
	Live = emptySnapshot(10),
	Observed = coveredView,
	Now = 10,
})
check(staleView.Action == "Wait" and staleView.Plan ~= nil and staleView.Plan.OpeningEnergyTarget == 27 and staleView.Plan.Tactical ~= "Defend", "a delayed view of the dead attacker does not buy a defense bundle")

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
check(#interrupted.WaveLog >= 1 and interrupted.WaveLog[1].Status == "interrupted" and interrupted.WaveLog[1].BodiesDone == 0 and interrupted.SummonCount >= 1 and interrupted.Reason == "intercept", "a lone tower attacker during the opening save cancels the save and is intercepted")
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

local clearClock = { Playing = true, Token = 18, Now = 0 }
local clearSummons = 0
local clearEnemies = clearUnits(3, 4, "Walk")
local clearContext = serviceContext(18, clearClock, function()
	clearSummons += 1
	return { Ok = true, SpawnedIds = { clearSummons }, Failure = nil }
end)
clearContext.Ability = 10
clearContext.RedStartEnergy = 9
clearContext.OpeningEnergyTarget = 27
clearContext.getBattlefield = function()
	return { Units = clearEnemies, RedTower = clearTower(500), BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(clearContext)
SmartSummonService.step(0)
check(clearSummons == 1 and SmartSummonService.getDebugState().OpeningEnergyTarget == 27 and SmartSummonService.getDebugState().Reason == "emergency-clear", "emergency clear summons on the first step without waiting for 27 energy")
clearClock.Now = IngameConstants.Summon.MinSpawnIntervalSeconds * 0.5
SmartSummonService.step(clearClock.Now)
check(clearSummons == 1, "emergency clear keeps the minimum reveal interval")
clearClock.Now = IngameConstants.Summon.MinSpawnIntervalSeconds
SmartSummonService.step(clearClock.Now)
check(clearSummons == 2, "the next emergency body is revealed once the minimum interval has elapsed")
table.clear(clearEnemies)
clearClock.Now += 0.05
SmartSummonService.step(clearClock.Now)
check(clearSummons == 2 and SmartSummonService.getDebugState().ClearEnteredAt == nil and SmartSummonService.getDebugState().ClearReleaseReason == "enemies-gone", "emergency clear stops immediately when the nearby enemies are gone")
SmartSummonService.stop(18)

local repeatClearClock = { Playing = true, Token = 30, Now = 0 }
local repeatClearSummons = 0
local repeatClearContext = serviceContext(30, repeatClearClock, function()
	repeatClearSummons += 1
	return { Ok = true, SpawnedIds = { repeatClearSummons }, Failure = nil }
end)
repeatClearContext.Ability = 10
repeatClearContext.RedStartEnergy = 9
repeatClearContext.EnergyGetSec = 100
repeatClearContext.OpeningEnergyTarget = 27
repeatClearContext.getBattlefield = function()
	return { Units = clearUnits(3, 4, "Walk"), RedTower = clearTower(500), BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(repeatClearContext)
local repeatInterval = IngameConstants.Summon.MinSpawnIntervalSeconds
SmartSummonService.step(0)
local firstClear = SmartSummonService.getDebugState()
check(repeatClearSummons == 1 and firstClear.Energy == 6 and firstClear.Reason == "emergency-clear" and firstClear.ClearEnteredAt == 0 and firstClear.ClearFirstReveal == 0, "the first emergency order starts immediately and records the entry delay")
repeatClearClock.Now = repeatInterval * 0.5
SmartSummonService.step(repeatClearClock.Now)
check(repeatClearSummons == 1 and SmartSummonService.getDebugState().Reason == "emergency-clear-interval", "emergency clear records the minimum-interval wait separately")
repeatClearClock.Now = repeatInterval
SmartSummonService.step(repeatClearClock.Now)
repeatClearClock.Now = repeatInterval * 2
SmartSummonService.step(repeatClearClock.Now)
local spentClear = SmartSummonService.getDebugState()
check(repeatClearSummons == 3 and spentClear.Energy == 0 and spentClear.Reason == "emergency-clear", "emergency clear keeps spending one affordable order at each legal interval")
repeatClearClock.Now = repeatInterval * 3
SmartSummonService.step(repeatClearClock.Now)
check(repeatClearSummons == 3 and SmartSummonService.getDebugState().Reason == "emergency-clear-energy", "emergency clear waits for the next order cost instead of a 20-energy bundle")
SmartSummonService.stop(30)

local incomeClock = { Playing = true, Token = 31, Now = 0 }
local incomeSummons = 0
local incomeContext = serviceContext(31, incomeClock, function()
	incomeSummons += 1
	return { Ok = true, SpawnedIds = { incomeSummons }, Failure = nil }
end)
incomeContext.Ability = 10
incomeContext.RedStartEnergy = 2
incomeContext.EnergyGetSec = 1
incomeContext.OpeningEnergyTarget = 27
incomeContext.getBattlefield = function()
	return { Units = clearUnits(3, 4, "Walk"), RedTower = clearTower(500), BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(incomeContext)
SmartSummonService.step(0)
check(incomeSummons == 0 and SmartSummonService.getDebugState().Reason == "emergency-clear-energy", "emergency clear waits only until the current order becomes affordable")
incomeClock.Now = 1
SmartSummonService.step(1)
check(incomeSummons == 1 and SmartSummonService.getDebugState().Reason == "emergency-clear" and SmartSummonService.getDebugState().Energy == 0, "emergency clear summons on the step the missing order cost arrives")
SmartSummonService.stop(31)

local preemptSaveClock = { Playing = true, Token = 32, Now = 0 }
local preemptSaveSummons = {}
local preemptSaveEnemies = {}
local preemptSaveTower = clearTower(1000)
local preemptSaveContext = serviceContext(32, preemptSaveClock, function(unitId)
	table.insert(preemptSaveSummons, unitId)
	return { Ok = true, SpawnedIds = { #preemptSaveSummons }, Failure = nil }
end)
preemptSaveContext.Ability = 10
preemptSaveContext.RedStartEnergy = 24
preemptSaveContext.EnergyGetSec = 100
preemptSaveContext.OpeningEnergyTarget = 27
preemptSaveContext.AllowedIds = { 101, 106 }
preemptSaveContext.Units = catalog
preemptSaveContext.getBattlefield = function()
	return { Units = preemptSaveEnemies, RedTower = preemptSaveTower, BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(preemptSaveContext)
SmartSummonService.step(0)
check(#preemptSaveSummons == 0, "the opening target still holds the attack while the tower is not in emergency clear")
preemptSaveTower.Hp = 500
for index = 1, 3 do
	table.insert(preemptSaveEnemies, nearbyBlue(index, 4, "Walk", nil))
end
preemptSaveClock.Now = 0.05
SmartSummonService.step(preemptSaveClock.Now)
check(#preemptSaveSummons == 1 and preemptSaveSummons[1] == 101 and SmartSummonService.getDebugState().Reason == "emergency-clear", "emergency clear cancels the attack save and summons the affordable normal unit")
table.clear(preemptSaveEnemies)
preemptSaveClock.Now = 0.1
SmartSummonService.step(preemptSaveClock.Now)
check(#preemptSaveSummons == 1 and SmartSummonService.getDebugState().ClearReleaseReason == "enemies-gone", "leaving emergency clear does not resume the cancelled attack orders")
SmartSummonService.stop(32)

local multiClearClock = { Playing = true, Token = 33, Now = 0 }
local multiClearSummons = 0
local multiClearContext = serviceContext(33, multiClearClock, function()
	multiClearSummons += 1
	return { Ok = true, SpawnedIds = { multiClearSummons }, Failure = nil }
end)
multiClearContext.Ability = 10
multiClearContext.RedStartEnergy = 6
multiClearContext.EnergyGetSec = 100
multiClearContext.OpeningEnergyTarget = 27
multiClearContext.AllowedIds = { 104 }
multiClearContext.Units = catalog
multiClearContext.getBattlefield = function()
	return { Units = clearUnits(3, 4, "Walk"), RedTower = clearTower(500), BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(multiClearContext)
SmartSummonService.step(0)
SmartSummonService.step(repeatInterval)
SmartSummonService.step(repeatInterval * 2)
local multiClearState = SmartSummonService.getDebugState()
check(multiClearSummons == 3 and multiClearState.Energy == 3 and multiClearState.RefundCount == 0, "a multi-body emergency order is charged once and revealed at the minimum interval")
SmartSummonService.stop(33)

local prepareClearClock = { Playing = true, Token = 34, Now = 0 }
local prepareClearContext = serviceContext(34, prepareClearClock, function()
	return { Ok = false, SpawnedIds = {}, Failure = "spawn-failed" }
end)
prepareClearContext.Ability = 10
prepareClearContext.RedStartEnergy = 6
prepareClearContext.EnergyGetSec = 100
prepareClearContext.OpeningEnergyTarget = 27
prepareClearContext.getBattlefield = function()
	return { Units = clearUnits(3, 4, "Walk"), RedTower = clearTower(500), BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(prepareClearContext)
SmartSummonService.step(0)
local prepareClearState = SmartSummonService.getDebugState()
check(prepareClearState.SummonCount == 0 and prepareClearState.RefundCount == 1 and prepareClearState.Energy == 6 and prepareClearState.Reason == "emergency-clear-prepare", "a failed emergency order is refunded once and records a prepare wait")
SmartSummonService.stop(34)

type InterceptField = {
	Units: { SmartSummonPolicy.BattlefieldUnit },
	Summoned: { number },
	Clock: { Playing: boolean, Token: number, Now: number },
	RedTowers: { SmartSummonPolicy.TowerView }?,
	Tower: SmartSummonPolicy.TowerView,
	Fail: boolean,
}
local function interceptField(token: number, energy: number, energyGetSec: number, attacker: SmartSummonPolicy.BattlefieldUnit?): (InterceptField, any)
	local field: InterceptField = {
		Units = if attacker ~= nil then { attacker } else {},
		Summoned = {},
		Clock = { Playing = true, Token = token, Now = 0 },
		RedTowers = nil,
		Tower = { Id = 50, Hp = 1000, MaxHp = 1000, X = 0, Z = 0 },
		Fail = false,
	}
	local context = serviceContext(token, field.Clock, function(unitId: number)
		if field.Fail then
			return { Ok = false, SpawnedIds = {}, Failure = "spawn-failed" }
		end
		table.insert(field.Summoned, unitId)
		local id = 900 + #field.Summoned
		local target = if attacker ~= nil then attacker.Id else nil
		table.insert(field.Units, battlefieldUnit(id, unitId, "Red", "Walk", 2, target))
		return { Ok = true, SpawnedIds = { id }, Failure = nil }
	end)
	context.Ability = 10
	context.RedStartEnergy = energy
	context.EnergyGetSec = energyGetSec
	context.OpeningEnergyTarget = 27
	context.AllowedIds = { 101, 106 }
	context.Units = catalog
	context.getBattlefield = function()
		return { Units = field.Units, RedTower = field.Tower, BlueTower = blueTower, Remaining = 400, RedTowers = field.RedTowers }
	end
	return field, context
end
local function stepField(field: InterceptField, at: number)
	field.Clock.Now = at
	SmartSummonService.step(at)
end
local function removeUnit(field: InterceptField, id: number)
	for index, body in field.Units do
		if body.Id == id then
			table.remove(field.Units, index)
			return
		end
	end
end

local acceptAttacker = battlefieldUnit(70, 101, "Blue", "Walk", 4, 50)
local accept, acceptContext = interceptField(40, 6, 1.5, acceptAttacker)
SmartSummonService.start(acceptContext)
stepField(accept, 0)
local acceptFirst = SmartSummonService.getDebugState()
check(#accept.Summoned == 1 and accept.Summoned[1] == 101 and acceptFirst.Energy == 3 and acceptFirst.Reason == "intercept" and acceptFirst.InterceptOrders == 1 and acceptFirst.InterceptAttackerId == 70, "acceptance: target 27, energy 6 and a cost-3 answer summon exactly one order against the lone attacker")
check(not acceptFirst.OpeningAttackDone and acceptFirst.OpeningEnergyTarget == 27, "the intercept is not counted as the opening attack")
local acceptInterval = IngameConstants.Summon.MinSpawnIntervalSeconds
for _, at in { acceptInterval, 0.25, 0.5, 0.75, 1, 1.5 } do
	stepField(accept, at)
end
local acceptHeld = SmartSummonService.getDebugState()
check(#accept.Summoned == 1 and acceptHeld.InterceptOrders == 1 and acceptHeld.Energy == 4 and acceptHeld.InterceptReason == "intercept-covered", "the same attacker gets no duplicate order while the interceptor is alive")
removeUnit(accept, 70)
stepField(accept, 2)
stepField(accept, 2.5)
local acceptBack = SmartSummonService.getDebugState()
check(#accept.Summoned == 1 and acceptBack.State == "Save" and acceptBack.ActiveWave ~= nil and acceptBack.ActiveWave.OpeningEnergyTarget == 27 and acceptBack.ActiveWave.LaunchEnergy == 27, "after the attacker is gone the opening save returns to the original target 27")
check(not acceptBack.OpeningAttackDone and acceptBack.OpeningEnergyTarget == 27 and acceptBack.InterceptAttackerId == nil, "the opening target is not redrawn and the opening attack is still pending")
SmartSummonService.stop(40)

local approach, approachContext = interceptField(41, 6, 1.5, battlefieldUnit(71, 101, "Blue", "Walk", 20, 50))
SmartSummonService.start(approachContext)
stepField(approach, 0)
stepField(approach, 0.5)
stepField(approach, 1)
check(#approach.Summoned == 0 and SmartSummonService.getDebugState().InterceptOrders == 0, "an attacker that is only approaching does not stop the save")
SmartSummonService.stop(41)

local lost, lostContext = interceptField(42, 6, 100, battlefieldUnit(72, 101, "Blue", "Walk", 4, 50))
SmartSummonService.start(lostContext)
stepField(lost, 0)
check(#lost.Summoned == 1, "the first intercept is summoned")
removeUnit(lost, 901)
stepField(lost, 0.5)
check(#lost.Summoned == 2 and SmartSummonService.getDebugState().InterceptOrders == 2 and SmartSummonService.getDebugState().Energy == 0, "a dead interceptor lets the same attacker be re-evaluated once")
SmartSummonService.stop(42)

local income, incomeInterceptContext = interceptField(43, 2, 1, battlefieldUnit(73, 101, "Blue", "Walk", 4, 50))
SmartSummonService.start(incomeInterceptContext)
stepField(income, 0)
check(#income.Summoned == 0 and SmartSummonService.getDebugState().Reason == "intercept-energy", "the intercept waits for the first answer cost")
stepField(income, 1)
check(#income.Summoned == 1 and SmartSummonService.getDebugState().Reason == "intercept" and SmartSummonService.getDebugState().Energy == 0, "the intercept fires on the step the answer becomes affordable")
SmartSummonService.stop(43)

local failed, failedContext = interceptField(44, 6, 100, battlefieldUnit(74, 101, "Blue", "Walk", 4, 50))
failed.Fail = true
SmartSummonService.start(failedContext)
stepField(failed, 0)
local failedState = SmartSummonService.getDebugState()
check(failedState.SummonCount == 0 and failedState.RefundCount == 1 and failedState.Energy == 6 and failedState.Reason == "intercept-prepare", "a failed intercept order is refunded once")
SmartSummonService.stop(44)

local sub, subContext = interceptField(45, 6, 100, battlefieldUnit(75, 101, "Blue", "Walk", 27, 60))
sub.RedTowers = { sub.Tower, { Id = 60, Hp = 1000, MaxHp = 1000, X = 30, Z = 0 } }
SmartSummonService.start(subContext)
stepField(sub, 0)
check(#sub.Summoned == 1 and SmartSummonService.getDebugState().InterceptAttackerId == 75, "an attacker on a second red tower is intercepted")
SmartSummonService.stop(45)

local hit, hitContext = interceptField(46, 6, 1.5, battlefieldUnit(76, 101, "Blue", "Walk", 8, 50))
SmartSummonService.start(hitContext)
stepField(hit, 0)
check(#hit.Summoned == 0, "a unit targeting the tower from outside its range waits")
hit.Tower.Hp = 990
stepField(hit, 0.25)
check(#hit.Summoned == 1 and SmartSummonService.getDebugState().Reason == "intercept", "a tower hit confirms the lone attacker")
SmartSummonService.stop(46)

local flyField, flyContext = interceptField(47, 10, 100, battlefieldUnit(77, 107, "Blue", "Fly", 10, 50))
flyContext.AllowedIds = { 101, 102 }
SmartSummonService.start(flyContext)
stepField(flyField, 0)
check(#flyField.Summoned == 1 and flyField.Summoned[1] == 102, "a flying lone attacker is intercepted by an anti-air normal unit")
SmartSummonService.stop(47)

local promote, promoteContext = interceptField(48, 6, 100, battlefieldUnit(78, 101, "Blue", "Walk", 4, 50))
promote.Tower.Hp = 500
table.insert(promote.Units, battlefieldUnit(79, 101, "Blue", "Walk", 6, nil))
table.insert(promote.Units, battlefieldUnit(80, 101, "Blue", "Walk", 7, nil))
SmartSummonService.start(promoteContext)
stepField(promote, 0)
check(#promote.Summoned == 1 and SmartSummonService.getDebugState().Reason == "emergency-clear" and SmartSummonService.getDebugState().InterceptOrders == 0, "the 4-1 emergency clear takes over when its condition holds")
SmartSummonService.stop(48)

local savedClock = { Playing = true, Token = 21, Now = 0 }
local savedSummons = 0
local savedContext = serviceContext(21, savedClock, function()
	savedSummons += 1
	return { Ok = true, SpawnedIds = { savedSummons }, Failure = nil }
end)
savedContext.Ability = 10
savedContext.RedStartEnergy = 24
savedContext.OpeningEnergyTarget = 27
savedContext.Seed = 4
SmartSummonService.start(savedContext)
SmartSummonService.step(0)
local savedTarget = SmartSummonService.getDebugState().OpeningEnergyTarget
savedClock.Now = 1
SmartSummonService.step(1)
check(savedSummons == 0 and SmartSummonService.getDebugState().OpeningEnergyTarget == savedTarget and savedTarget == 27, "a match keeps the injected opening target and does not launch early")
SmartSummonService.stop(21)
local repeatContext = serviceContext(22, { Playing = true, Token = 22, Now = 0 }, function()
	return { Ok = true, SpawnedIds = { 1 }, Failure = nil }
end)
repeatContext.Ability = 10
repeatContext.Seed = 4
SmartSummonService.start(repeatContext)
SmartSummonService.step(0)
local rolled = SmartSummonService.getDebugState().OpeningEnergyTarget
SmartSummonService.stop(22)
local repeatAgain = serviceContext(23, { Playing = true, Token = 23, Now = 0 }, function()
	return { Ok = true, SpawnedIds = { 1 }, Failure = nil }
end)
repeatAgain.Ability = 10
repeatAgain.Seed = 4
SmartSummonService.start(repeatAgain)
SmartSummonService.step(0)
check(SmartSummonService.getDebugState().OpeningEnergyTarget == rolled and rolled >= 20 and rolled <= 30, "a new match with the same seed rolls the same opening target")
SmartSummonService.stop(23)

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

local windowUnits = {
	tower,
	unit(101, 3, 1, 2, 5, 120, 1, "Ground", "Walk", 3, "Melee", "Single", 0, "None"),
	unit(1001, 2, 1, 5, 20, 40, 1, "All", "Collision", 25, "Melee", "TargetMulti", 7, "Fire"),
	unit(1002, 2, 1, 5, 20, 40, 1, "All", "Collision", 25, "Melee", "TargetMulti", 7, "Fire"),
}
local function flyThreatUnit()
	return {
		Id = 80,
		UnitType = 107,
		Team = "Blue",
		Health = 80,
		MaxHealth = 80,
		Damage = 5,
		FireRate = 1,
		MoveSpeed = 5,
		MoveType = "Fly",
		X = 8,
		Z = 0,
		TargetId = nil,
		IsTower = false,
		ElementType = "None",
	}
end
local weakTower = { Id = 50, Hp = 1000, MaxHp = 1000, X = 0, Z = 0 }
local windowClock = { Playing = true, Token = 24, Now = 0 }
local windowSpawnIds = {}
local windowField = { flyThreatUnit() }
local windowContext = serviceContext(24, windowClock, function(unitId)
	table.insert(windowSpawnIds, unitId)
	local spawnedId = #windowSpawnIds
	table.insert(windowField, {
		Id = spawnedId,
		UnitType = unitId,
		Team = "Red",
		Health = 40,
		MaxHealth = 40,
		Damage = 20,
		FireRate = 1,
		MoveSpeed = 6,
		MoveType = "Collision",
		X = 12,
		Z = 0,
		TargetId = nil,
		IsTower = false,
		ElementType = "Fire",
	})
	return { Ok = true, SpawnedIds = { spawnedId }, Failure = nil }
end)
windowContext.Ability = 10
windowContext.RedStartEnergy = 30
windowContext.EnergyGetSec = 100
windowContext.AllowedIds = { 1001, 1002 }
windowContext.Units = windowUnits
windowContext.OpeningEnergyTarget = 20
windowContext.getBattlefield = function()
	return { Units = windowField, RedTower = weakTower, BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(windowContext)
local windowInterval = IngameConstants.Summon.MinSpawnIntervalSeconds
SmartSummonService.step(0)
SmartSummonService.step(windowInterval)
SmartSummonService.step(windowInterval * 2)
check(#windowSpawnIds == 3 and windowSpawnIds[1] == 1001 and windowSpawnIds[2] == 1001 and windowSpawnIds[3] == 1001, "three elemental bodies reveal at the shared minimum interval")
local windowFull = SmartSummonService.getDebugState()
check(windowFull.ElementalWindowCount == 3 and windowFull.NextElementalAt == SmartSummonConfig.ElementalSpawnWindowSeconds and windowFull.SummonCount == 3, "the recent window reports three bodies and the next legal time")
SmartSummonService.step(windowInterval * 3)
local windowBlocked = SmartSummonService.getDebugState()
check(#windowSpawnIds == 3 and windowBlocked.ElementalLimitReason == "elemental-window" and windowBlocked.SummonCount == 3, "the fourth elemental body does not reveal before the window expires")
SmartSummonService.step(4.999)
check(#windowSpawnIds == 3, "another elemental type does not bypass a record that is still inside the window")
SmartSummonService.step(5)
local windowOpened = SmartSummonService.getDebugState()
check(#windowSpawnIds == 4 and windowOpened.ElementalWindowCount == 3 and windowOpened.SummonCount == 4, "exactly five seconds frees one elemental slot")
table.clear(windowField)
SmartSummonService.step(5.2)
check(#windowSpawnIds == 4 and SmartSummonService.getDebugState().PlanCancelled == "elemental-window-cancel", "a defense elemental waiting on the cap is cancelled when the threat is gone")
SmartSummonService.stop(24)

local resetClock = { Playing = true, Token = 25, Now = 0 }
local resetSpawns = 0
local resetContext = serviceContext(25, resetClock, function()
	resetSpawns += 1
	return { Ok = true, SpawnedIds = { resetSpawns }, Failure = nil }
end)
resetContext.Ability = 10
resetContext.RedStartEnergy = 30
resetContext.EnergyGetSec = 100
resetContext.AllowedIds = { 1001 }
resetContext.Units = windowUnits
resetContext.OpeningEnergyTarget = 20
resetContext.getBattlefield = function()
	return { Units = { flyThreatUnit() }, RedTower = weakTower, BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(resetContext)
SmartSummonService.step(0)
check(resetSpawns == 1 and SmartSummonService.getDebugState().ElementalWindowCount == 1, "a new match does not keep the previous elemental window")
SmartSummonService.stop(25)

local failClock = { Playing = true, Token = 26, Now = 0 }
local failSpawns = 0
local failAttempts = 0
local failContext = serviceContext(26, failClock, function()
	failAttempts += 1
	if failAttempts == 3 then
		return { Ok = false, SpawnedIds = {}, Failure = "spawn-failed" }
	end
	failSpawns += 1
	return { Ok = true, SpawnedIds = { failSpawns }, Failure = nil }
end)
failContext.Ability = 10
failContext.RedStartEnergy = 30
failContext.EnergyGetSec = 100
failContext.AllowedIds = { 1001 }
failContext.Units = windowUnits
failContext.OpeningEnergyTarget = 20
failContext.getBattlefield = function()
	return { Units = { flyThreatUnit() }, RedTower = weakTower, BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(failContext)
SmartSummonService.step(0)
SmartSummonService.step(windowInterval)
SmartSummonService.step(windowInterval * 2)
local failedReveal = SmartSummonService.getDebugState()
check(failSpawns == 2 and failedReveal.ElementalWindowCount == 2 and failedReveal.RefundCount == 1, "a failed elemental reveal is not counted and only the unrevealed order is refunded")
failClock.Now = SmartSummonConfig.ElementalReserveSeconds + windowInterval * 2
SmartSummonService.step(failClock.Now)
check(failSpawns == 3 and SmartSummonService.getDebugState().ElementalWindowCount == 3, "the slot left by a failed reveal can still be used")
SmartSummonService.stop(26)

local bundleClock = { Playing = true, Token = 27, Now = 0 }
local bundleSpawns = {}
local bundleContext = serviceContext(27, bundleClock, function(unitId)
	table.insert(bundleSpawns, { Id = unitId, At = bundleClock.Now })
	return { Ok = true, SpawnedIds = { #bundleSpawns }, Failure = nil }
end)
bundleContext.Ability = 10
bundleContext.RedStartEnergy = 30
bundleContext.EnergyGetSec = 100
bundleContext.AllowedIds = { 101, 1001 }
bundleContext.Units = windowUnits
bundleContext.OpeningEnergyTarget = 20
bundleContext.getBattlefield = function()
	return {
		Units = {
			{
				Id = 81,
				UnitType = 101,
				Team = "Blue",
				Health = 120,
				MaxHealth = 120,
				Damage = 5,
				FireRate = 1,
				MoveSpeed = 3,
				MoveType = "Walk",
				X = 8,
				Z = 0,
				TargetId = nil,
				IsTower = false,
				ElementType = "None",
			},
		},
		RedTower = redTower,
		BlueTower = blueTower,
		Remaining = 400,
	}
end
SmartSummonService.start(bundleContext)
local bundleSteps = 12
for stepIndex = 0, bundleSteps - 1 do
	bundleClock.Now = stepIndex * windowInterval
	SmartSummonService.step(bundleClock.Now)
end
local firstElementalAt = math.huge
local lastNormalAt = -1
local normalsBeforeElemental = true
for _, spawned in bundleSpawns do
	if spawned.Id == 1001 then
		firstElementalAt = math.min(firstElementalAt, spawned.At)
	elseif spawned.Id == 101 then
		lastNormalAt = math.max(lastNormalAt, spawned.At)
	else
		normalsBeforeElemental = false
	end
end
for _, spawned in bundleSpawns do
	if spawned.Id == 101 and spawned.At >= firstElementalAt then
		normalsBeforeElemental = false
	end
end
local bundleState = SmartSummonService.getDebugState()
local bundleWave = bundleState.ActiveWave
if bundleWave == nil then
	for index = #bundleState.WaveLog, 1, -1 do
		if bundleState.WaveLog[index].RevealOrder[1] == 101 then
			bundleWave = bundleState.WaveLog[index]
			break
		end
	end
end
check(firstElementalAt < math.huge and lastNormalAt >= 0 and lastNormalAt < firstElementalAt and firstElementalAt - lastNormalAt >= windowInterval - 1e-4 and normalsBeforeElemental, "every normal body in a mixed bundle is revealed before the first elemental")
check(bundleWave ~= nil and bundleWave.RevealOrder[1] == 101 and bundleWave.RevealOrder[#bundleWave.RevealOrder] == 1001, "the bundle diagnostic records normal bodies before the elemental")
SmartSummonService.stop(27)

local brokenClock = { Playing = true, Token = 28, Now = 0 }
local brokenSpawns = {}
local brokenContext = serviceContext(28, brokenClock, function(unitId)
	if unitId == 101 and #brokenSpawns >= 1 then
		return { Ok = false, SpawnedIds = {}, Failure = "spawn-failed" }
	end
	table.insert(brokenSpawns, unitId)
	return { Ok = true, SpawnedIds = { #brokenSpawns }, Failure = nil }
end)
brokenContext.Ability = 10
brokenContext.RedStartEnergy = 30
brokenContext.EnergyGetSec = 100
brokenContext.AllowedIds = { 101, 1001 }
brokenContext.Units = windowUnits
brokenContext.OpeningEnergyTarget = 20
brokenContext.getBattlefield = brokenContext.getBattlefield
brokenContext.getBattlefield = function()
	return {
		Units = {
			{
				Id = 82,
				UnitType = 101,
				Team = "Blue",
				Health = 120,
				MaxHealth = 120,
				Damage = 5,
				FireRate = 1,
				MoveSpeed = 3,
				MoveType = "Walk",
				X = 8,
				Z = 0,
				TargetId = 50,
				IsTower = false,
				ElementType = "None",
			},
		},
		RedTower = redTower,
		BlueTower = blueTower,
		Remaining = 400,
	}
end
SmartSummonService.start(brokenContext)
SmartSummonService.step(0)
brokenClock.Now = windowInterval
SmartSummonService.step(brokenClock.Now)
local brokenState = SmartSummonService.getDebugState()
local brokenElemental = false
for _, spawnedId in brokenSpawns do
	if spawnedId == 1001 then
		brokenElemental = true
	end
end
check(brokenSpawns[1] == 101 and not brokenElemental and brokenState.RefundCount == 1 and brokenState.SummonCount == 1, "a failed normal order cancels the bundle before an elemental is revealed")
SmartSummonService.stop(28)

local switchClock = { Playing = true, Token = 29, Now = 0 }
local switchSpawns = {}
local switchField = { flyThreatUnit() }
local switchContext = serviceContext(29, switchClock, function(unitId)
	table.insert(switchSpawns, unitId)
	if unitId == 1001 and switchClock.Now == 0 then
		SmartSummonService.step(0)
	end
	return { Ok = true, SpawnedIds = { #switchSpawns }, Failure = nil }
end)
switchContext.Ability = 10
switchContext.RedStartEnergy = 30
switchContext.EnergyGetSec = 100
switchContext.AllowedIds = { 101, 1001 }
switchContext.Units = windowUnits
switchContext.OpeningEnergyTarget = 20
switchContext.getBattlefield = function()
	return { Units = switchField, RedTower = weakTower, BlueTower = blueTower, Remaining = 400 }
end
SmartSummonService.start(switchContext)
SmartSummonService.step(0)
SmartSummonService.step(windowInterval)
SmartSummonService.step(windowInterval * 2)
check(#switchSpawns == 3, "a nested step during summon does not reveal a second body inside the lock")
switchField[1] = {
	Id = 83,
	UnitType = 101,
	Team = "Blue",
	Health = 120,
	MaxHealth = 120,
	Damage = 5,
	FireRate = 1,
	MoveSpeed = 3,
	MoveType = "Walk",
	X = 8,
	Z = 0,
	TargetId = 50,
	IsTower = false,
	ElementType = "None",
}
switchClock.Now = windowInterval * 3
SmartSummonService.step(switchClock.Now)
local switchNormal = false
local switchElementals = 0
for _, spawnedId in switchSpawns do
	if spawnedId == 101 then
		switchNormal = true
	elseif spawnedId == 1001 then
		switchElementals += 1
	end
end
switchClock.Now = windowInterval * 3 + 0.25
SmartSummonService.step(switchClock.Now)
switchNormal = false
switchElementals = 0
for _, spawnedId in switchSpawns do
	if spawnedId == 101 then
		switchNormal = true
	elseif spawnedId == 1001 then
		switchElementals += 1
	end
end
check(switchNormal and switchElementals == 3 and SmartSummonService.getDebugState().ElementalWindowCount == 3, "a legal normal summon continues while elemental bodies are waiting on the cap")
local beforeLateStep = #switchSpawns
switchClock.Now = 10
SmartSummonService.step(10)
check(#switchSpawns == beforeLateStep + 1, "a late step reveals one body and does not catch up a backlog")
SmartSummonService.stop(29)

local sampleSmall = bench(100, 10)
local sampleLarge = bench(200, 32)
print(string.format("LOCAL_LUAU_P95_MS n=100 k=10 %.4f", sampleSmall))
print(string.format("LOCAL_LUAU_P95_MS n=200 k=32 %.4f", sampleLarge))
check(sampleSmall >= 0 and sampleLarge >= 0, "local timing samples were collected")

print(string.format("smart-summon-test passed=%d failed=%d", passed, failures))
if failures > 0 then
	error("smart-summon-test failed")
end
