--!strict
--[[
	SmartSummonPolicy
	스냅샷과 시드만으로 에너지, 역할, 상태, 후보 점수를 계산합니다.
	Roblox Instance와 플레이어 손패는 읽지 않습니다.
]]

local SmartSummonConfig = require(script.Parent:WaitForChild("SmartSummonConfig"))
local ElementRules = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("ElementRules"))
local IngameConstants = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("IngameConstants"))

export type UnitRecord = {
	Id: number,
	ReqEnergy: number,
	SummonUnitCount: number,
	Range: number,
	Damage: number,
	Hp: number,
	AttackSpeed: number,
	AttackType: string,
	MoveType: string,
	Speed: number,
	RangeType: string,
	DamageType: string,
	ProjectileDamageRange: number,
	ElementType: string,
	LevelDefined: boolean?,
}

export type UnitRoleProfile = {
	Id: number,
	ReqEnergy: number,
	SummonUnitCount: number,
	Range: number,
	Damage: number,
	Hp: number,
	AttackSpeed: number,
	AttackType: string,
	MoveType: string,
	Speed: number,
	RangeType: string,
	DamageType: string,
	ProjectileDamageRange: number,
	ElementType: string,
	AreaRadius: number,
	PrimaryRole: string,
	Tags: { [string]: boolean },
	OrderHP: number,
	OrderDPS: number,
	HPPerEnergy: number,
	DPSPerEnergy: number,
	Cycle: number,
	SingleDPS: number,
	CanAttackGround: boolean,
	CanAttackFly: boolean,
	CanAttackTower: boolean,
	CanAttackUnits: boolean,
	IsAdvancing: boolean,
}

export type EnergyState = {
	Energy: number,
	LastClock: number,
	Remainder: number,
	Active: boolean,
}

export type Bucket = {
	Count: number,
	Hp: number,
	Dps: number,
	Power: number,
	Elements: { [string]: number },
}

export type ZoneSummary = {
	Ground: Bucket,
	Fly: Bucket,
	Tower: Bucket,
}

export type BattlefieldUnit = {
	Id: number,
	UnitType: number,
	Team: string,
	Health: number,
	MaxHealth: number,
	Damage: number,
	FireRate: number,
	MoveSpeed: number,
	MoveType: string,
	X: number,
	Z: number,
	TargetId: number?,
	IsTower: boolean,
	ElementType: string,
}

export type TowerView = {
	Id: number,
	Hp: number,
	MaxHp: number,
	X: number,
	Z: number,
	Radius: number?,
	HitAt: number?,
}

export type Snapshot = {
	Time: number,
	RedCount: number,
	BlueCount: number,
	RedHp: number,
	BlueHp: number,
	RedGroundDps: number,
	RedFlyDps: number,
	BlueGroundDps: number,
	BlueFlyDps: number,
	RedTowerHpRatio: number,
	BlueTowerHpRatio: number,
	RedTowerAttackers: number,
	AttackerFlyDps: number,
	AttackerGroundDps: number,
	DefenseEnemyPower: number,
	DefenseAllyPower: number,
	DefenseEnemyCount: number,
	DefenseEnemyEta: number,
	RedFrontlineAlive: boolean,
	RedFrontlineHp: number,
	RedFrontlineMaxHp: number,
	RedFrontlineSpeed: number,
	RedFrontlineProgress: number,
	RedRearCount: number,
	RedUnprotectedRear: number,
	MaxEnemyCellCount: number,
	EnemyAreaThreat: boolean,
	TowerDistance: number,
	ThreatFlyDps: number,
	ThreatGroundDps: number,
	ThreatFlyElements: { [string]: number },
	ThreatGroundElements: { [string]: number },
	RedRoleEnergy: { [string]: number },
	RedInstanceIds: { [number]: boolean },
	Zones: { [string]: ZoneSummary },
	RedNearBlue: number,
	BlueNearRed: number,
	RedAttackingBlue: boolean,
	Engaged: boolean,
	EngagedAllies: number,
	RedTowerHp: number,
	FrontSiege: number,
	FrontRanged: number,
	EmergencyClear: boolean,
	EmergencyTowerId: number,
	EmergencyHpRatio: number,
	EmergencyGround: number,
	EmergencyFly: number,
	EmergencyEnemies: number,
	EmergencyEnemyHp: number,
	EmergencyEnemyDps: number,
	InterceptTowerId: number,
	InterceptAttackerId: number,
	InterceptFly: boolean,
	InterceptDistance: number,
	InterceptAttackerHp: number,
	InterceptHold: number,
	InterceptCovered: boolean,
}

export type PlanOrder = {
	UnitId: number,
	Category: string,
	Delay: number,
}

export type Plan = {
	Kind: string,
	Orders: { PlanOrder },
	NextIndex: number,
	LeaderInstanceId: number?,
	LeaderUnitId: number?,
	Purpose: string?,
	TargetCost: number?,
	Deadline: number?,
	Id: number?,
	BodyCount: number?,
	Launching: boolean?,
	LaunchReason: string?,
	Exception: string?,
	ReleaseTogether: boolean?,
	Tactical: string?,
	FollowUp: Plan?,
	FollowUpAt: number?,
	ReservedCost: number?,
	PathStraight: boolean?,
	OpeningEnergyTarget: number?,
	LaunchEnergy: number?,
	ClearTowerId: number?,
	ClearHpRatio: number?,
	ClearGround: number?,
	ClearFly: number?,
	InterceptAttackerId: number?,
	SiegeBodies: number?,
	RangedBodies: number?,
	MeleeBodies: number?,
	FrontSiege: number?,
	FrontRanged: number?,
	MixReason: string?,
}

export type ElementalReservation = {
	UnitId: number,
	Zone: string,
	At: number,
	Expires: number,
	EnemyCount: number,
	TowerAttackers: number,
	Seen: boolean?,
}

export type WaveRequest = {
	Now: number,
	Energy: number,
	EnergyGetSec: number,
	Safe: boolean,
	FrontlineAlive: boolean,
	BlueTowerHpRatio: number,
	AliveRedUnits: number,
	NextPlanId: number?,
	SaveExpired: boolean?,
	Tactical: string?,
	OpeningDone: boolean?,
	Lethal: boolean?,
	PushAlive: boolean?,
	EngagedAllies: number?,
	TowerDistance: number?,
	TowerHold: number?,
	MatchRemaining: number?,
	FlyThreat: boolean?,
	GroundThreat: boolean?,
	FrontSiege: number?,
	FrontRanged: number?,
	InboundRanged: number?,
	BlueCount: number?,
	BlueHp: number?,
	BlueFlyDps: number?,
	BlueGroundDps: number?,
	OpeningEnergyTarget: number?,
}

export type DecideInput = {
	Now: number,
	Ability: number,
	Seed: number,
	Energy: number,
	EnergyGetSec: number,
	Allowed: { UnitRoleProfile },
	RolesById: { [number]: UnitRoleProfile },
	Live: Snapshot,
	Observed: Snapshot?,
	HistoryReady: boolean,
	Plan: Plan?,
	RecentOrders: { number },
	FailedUntil: { [number]: number },
	LastSummonAt: number,
	AliveRedUnits: number,
	State: string,
	StateEnteredAt: number,
	ThreatClearSince: number?,
	LastDefendExitAt: number?,
	MatchRemaining: number,
	AdvantageDamageRate: number?,
	LightDarkDamageRate: number?,
	ElementalReservations: { ElementalReservation }?,
	NextPlanId: number?,
	OpeningAttackDone: boolean?,
	TacticalState: string?,
	TacticalStateEntered: number?,
	InboundRanged: number?,
	OpeningEnergyTarget: number?,
	EmergencyClearActive: boolean?,
	ElementalWindowOpen: boolean?,
	InterceptCovered: boolean?,
}

export type Decision = {
	State: string,
	StateEnteredAt: number,
	Action: string,
	UnitId: number?,
	Reason: string,
	Plan: Plan?,
	PlanCancelled: string?,
	AdvancePlan: boolean,
	Seed: number,
	ThreatClearSince: number?,
	LastDefendExitAt: number?,
	SavePurpose: string?,
	SaveTargetCost: number?,
	SaveDeadline: number?,
}

export type ValidationReport = {
	Ok: boolean,
	Errors: { string },
	Warnings: { string },
	AllowedIds: { number },
}

local SmartSummonPolicy = {}

local RNG_MOD = 2147483648
local SCORE_EPSILON = 1e-6
local BUDGET = { Frontline = 0.4, Firepower = 0.4, Support = 0.2 }
local CATEGORY_RANK = { Frontline = 1, Firepower = 2, Support = 3 }

local function isFiniteNumber(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isInteger(value: number): boolean
	return value == math.floor(value)
end

local function clamp01(value: number): number
	return math.clamp(value, 0, 1)
end

local function emptyBucket(): Bucket
	return { Count = 0, Hp = 0, Dps = 0, Power = 0, Elements = {} }
end

local function emptyZone(): ZoneSummary
	return { Ground = emptyBucket(), Fly = emptyBucket(), Tower = emptyBucket() }
end

local function attackCycle(attackSpeed: number): number
	return math.max(0.05, attackSpeed)
end

local function canAttackMoveType(attackType: string, moveType: string): boolean
	if attackType == "Tower" then
		return moveType == "Base" or moveType == "Fix"
	end
	if attackType == "Ground" then
		return moveType ~= "Fly"
	end
	return true
end

local function isTowerRecord(unit: UnitRecord): boolean
	return unit.MoveType == "Base" or unit.MoveType == "Fix" or unit.ReqEnergy <= 0
end

local function budgetCategory(primaryRole: string): string
	if primaryRole == "Frontline" then
		return "Frontline"
	end
	if primaryRole == "RangedDamage" or primaryRole == "MeleeDamage" or primaryRole == "Swarm" then
		return "Firepower"
	end
	if primaryRole == "FireSupport" then
		return "Support"
	end
	return "Other"
end

local function nearestRank(sorted: { number }, percentile: number): number
	local count = #sorted
	if count == 0 then
		return 0
	end
	local rank = math.ceil((percentile / 100) * count)
	return sorted[math.clamp(rank, 1, count)]
end

local function dedupeIds(ids: { number }): { number }
	local seen: { [number]: boolean } = {}
	local result: { number } = {}
	for _, id in ids do
		if not seen[id] then
			seen[id] = true
			table.insert(result, id)
		end
	end
	return result
end

function SmartSummonPolicy.areaRadius(unit: UnitRecord): number
	if unit.DamageType == "TargetMulti" then
		return unit.ProjectileDamageRange
	end
	if unit.DamageType ~= "Multi" then
		return 0
	end
	if unit.RangeType == "Melee" then
		return unit.Range
	end
	return unit.ProjectileDamageRange
end

function SmartSummonPolicy.predictedSpacing(frontSpeed: number, rearSpeed: number, delay: number, horizon: number): number
	return frontSpeed * delay + (frontSpeed - rearSpeed) * horizon
end

function SmartSummonPolicy.formationGap(range: number): number
	return math.clamp(range * 0.4, SmartSummonConfig.FormationGapMin, SmartSummonConfig.FormationGapMax)
end

function SmartSummonPolicy.formationDelay(frontSpeed: number, rearSpeed: number, gap: number, horizon: number): number?
	if frontSpeed <= 0 then
		return nil
	end
	local limitedHorizon = math.min(SmartSummonConfig.MaxFormationHorizon, math.max(0, horizon))
	local delay = (gap + (rearSpeed - frontSpeed) * limitedHorizon) / frontSpeed
	if delay < 0 then
		return 0
	end
	return delay
end

function SmartSummonPolicy.rollOpeningEnergyTarget(seed: number): (number, number)
	local minimum = SmartSummonConfig.OpeningEnergyTargetMin
	local maximum = SmartSummonConfig.OpeningEnergyTargetMax
	local span = math.max(1, maximum - minimum + 1)
	local roll, nextSeed = SmartSummonPolicy.nextRandom(seed)
	local value = minimum + math.clamp(math.floor(roll * span), 0, span - 1)
	return math.clamp(value, minimum, maximum), nextSeed
end

function SmartSummonPolicy.openingTargetValid(minimum: number, maximum: number, energyCap: number): boolean
	local function whole(value: number): boolean
		return value == math.floor(value)
	end
	return whole(minimum) and whole(maximum) and minimum >= 1 and maximum >= minimum and maximum <= energyCap
end

export type EmergencyClearView = {
	TowerId: number,
	HpRatio: number,
	Ground: number,
	Fly: number,
	Total: number,
	EnemyHp: number,
	EnemyDps: number,
	Hold: number,
}

function SmartSummonPolicy.towerRadiusThreat(tower: TowerView, units: { BattlefieldUnit }): EmergencyClearView
	local radiusSq = SmartSummonConfig.EmergencyClearRadiusStuds * SmartSummonConfig.EmergencyClearRadiusStuds
	local seen: { [number]: boolean } = {}
	local ground, fly, hp, dps = 0, 0, 0, 0
	for _, unit in units do
		if unit.IsTower or unit.Team ~= "Blue" or unit.Health <= 0 or seen[unit.Id] then
			continue
		end
		local dx = unit.X - tower.X
		local dz = unit.Z - tower.Z
		if dx * dx + dz * dz <= radiusSq then
			seen[unit.Id] = true
			if unit.MoveType == "Fly" then
				fly += 1
			else
				ground += 1
			end
			hp += unit.Health
			dps += unit.Damage / math.max(unit.FireRate, 0.05)
		end
	end
	local ratio = if tower.MaxHp > 0 then tower.Hp / tower.MaxHp else 0
	return {
		TowerId = tower.Id,
		HpRatio = ratio,
		Ground = ground,
		Fly = fly,
		Total = ground + fly,
		EnemyHp = hp,
		EnemyDps = dps,
		Hold = if dps > 0 then tower.Hp / dps else math.huge,
	}
end

local function emergencyViews(towers: { TowerView }, units: { BattlefieldUnit }, watchId: number?): (EmergencyClearView?, EmergencyClearView?)
	local best: EmergencyClearView? = nil
	local watched: EmergencyClearView? = nil
	for _, tower in towers do
		if tower.MaxHp <= 0 or tower.Hp <= 0 then
			continue
		end
		if tower.Id ~= watchId and tower.Hp / tower.MaxHp > SmartSummonConfig.EmergencyClearHpRatio then
			continue
		end
		local view = SmartSummonPolicy.towerRadiusThreat(tower, units)
		if tower.Id == watchId then watched = view end
		if view.HpRatio <= 0 or view.HpRatio > SmartSummonConfig.EmergencyClearHpRatio then
			continue
		end
		if view.Total < SmartSummonConfig.EmergencyClearEnemyCount then
			continue
		end
		if best == nil or view.Hold < best.Hold or (view.Hold == best.Hold and
			(view.Total > best.Total or (view.Total == best.Total and view.TowerId < best.TowerId))) then
			best = view
		end
	end
	return best, watched
end

function SmartSummonPolicy.findEmergencyClear(towers: { TowerView }, units: { BattlefieldUnit }): EmergencyClearView?
	local best = emergencyViews(towers, units, nil)
	return best
end

export type InterceptView = {
	TowerId: number,
	AttackerId: number,
	Fly: boolean,
	X: number,
	Z: number,
	Distance: number,
	AttackerHp: number,
	Hold: number,
}

function SmartSummonPolicy.canIntercept(profile: UnitRoleProfile, fly: boolean): boolean
	if SmartSummonConfig.isDefensiveElemental(profile.Id) or profile.AttackType == "Tower" or not profile.CanAttackUnits then
		return false
	end
	return if fly then profile.CanAttackFly else profile.CanAttackGround
end

-- TargetId alone only means the unit is heading for the tower; it counts once it is inside its
-- attack range from the tower surface, or when it is the only unit targeting a tower that was just hit.
function SmartSummonPolicy.findTowerIntercept(
	towers: { TowerView },
	units: { BattlefieldUnit },
	rolesById: { [number]: UnitRoleProfile },
	now: number
): InterceptView?
	local best: InterceptView? = nil
	for _, tower in towers do
		if tower.MaxHp <= 0 or tower.Hp <= 0 then
			continue
		end
		local radius = tower.Radius or 0
		local hit = tower.HitAt ~= nil and now - tower.HitAt <= SmartSummonConfig.InterceptHitSeconds
		local seen: { [number]: boolean } = {}
		local targeting: { BattlefieldUnit } = {}
		local active: { BattlefieldUnit } = {}
		for _, unit in units do
			if unit.IsTower or unit.Team ~= "Blue" or unit.Health <= 0 or unit.TargetId ~= tower.Id or seen[unit.Id] then
				continue
			end
			seen[unit.Id] = true
			table.insert(targeting, unit)
			local role = rolesById[unit.UnitType]
			if role ~= nil then
				local dx = unit.X - tower.X
				local dz = unit.Z - tower.Z
				if math.sqrt(dx * dx + dz * dz) - radius <= role.Range then
					table.insert(active, unit)
				end
			end
		end
		if #active == 0 and hit and #targeting == 1 then
			active = targeting
		end
		if #active == 0 or #active > SmartSummonConfig.InterceptMaxAttackers then
			continue
		end
		local attacker = active[1]
		local dx = attacker.X - tower.X
		local dz = attacker.Z - tower.Z
		local dps = attacker.Damage / math.max(attacker.FireRate, 0.05)
		local view: InterceptView = {
			TowerId = tower.Id,
			AttackerId = attacker.Id,
			Fly = attacker.MoveType == "Fly",
			X = attacker.X,
			Z = attacker.Z,
			Distance = math.sqrt(dx * dx + dz * dz),
			AttackerHp = attacker.Health,
			Hold = if dps > 0 then tower.Hp / dps else math.huge,
		}
		if best == nil or view.Hold < best.Hold then
			best = view
		end
	end
	return best
end

function SmartSummonPolicy.interceptCovered(view: InterceptView, units: { BattlefieldUnit }, rolesById: { [number]: UnitRoleProfile }): boolean
	for _, unit in units do
		if unit.IsTower or unit.Team ~= "Red" or unit.Health <= 0 then
			continue
		end
		local role = rolesById[unit.UnitType]
		if role == nil or not SmartSummonPolicy.canIntercept(role, view.Fly) then
			continue
		end
		if unit.TargetId == view.AttackerId then
			return true
		end
		local dx = unit.X - view.X
		local dz = unit.Z - view.Z
		if SmartSummonPolicy.travelTime(math.sqrt(dx * dx + dz * dz), role.Range, unit.MoveSpeed) <= SmartSummonConfig.InterceptJoinSeconds then
			return true
		end
	end
	return false
end

function SmartSummonPolicy.nextRandom(seed: number): (number, number)
	local nextSeed = (seed * 1103515245 + 12345) % RNG_MOD
	if nextSeed < 0 then
		nextSeed += RNG_MOD
	end
	return nextSeed / RNG_MOD, nextSeed
end

function SmartSummonPolicy.beginEnergy(startEnergy: number, now: number, maxEnergy: number): EnergyState
	local energy = math.clamp(math.floor(startEnergy), 0, maxEnergy)
	return { Energy = energy, LastClock = now, Remainder = 0, Active = true }
end

function SmartSummonPolicy.accrueEnergy(state: EnergyState, now: number, energyGetSec: number, maxEnergy: number): (EnergyState, number)
	if not state.Active then
		return {
			Energy = state.Energy,
			LastClock = now,
			Remainder = state.Remainder,
			Active = false,
		}, 0
	end

	local elapsed = math.max(0, now - state.LastClock)
	local total = state.Remainder + elapsed
	local gained = math.floor(total / energyGetSec)
	local remainder = total - gained * energyGetSec
	local nextEnergy = state.Energy + gained
	local discarded = 0
	if nextEnergy > maxEnergy then
		discarded = nextEnergy - maxEnergy
		nextEnergy = maxEnergy
	end

	return {
		Energy = nextEnergy,
		LastClock = now,
		Remainder = remainder,
		Active = true,
	}, discarded
end

function SmartSummonPolicy.trySpend(state: EnergyState, cost: number): EnergyState?
	if cost < 0 or state.Energy < cost then
		return nil
	end
	return {
		Energy = state.Energy - cost,
		LastClock = state.LastClock,
		Remainder = state.Remainder,
		Active = state.Active,
	}
end

function SmartSummonPolicy.refundEnergy(state: EnergyState, cost: number, maxEnergy: number): EnergyState
	return {
		Energy = math.min(maxEnergy, state.Energy + math.max(0, cost)),
		LastClock = state.LastClock,
		Remainder = state.Remainder,
		Active = state.Active,
	}
end

local function profileFromUnit(unit: UnitRecord, hpPercentile: number, hpPerEnergyMedian: number, speedPercentile: number): UnitRoleProfile
	local count = math.max(1, math.floor(unit.SummonUnitCount))
	local cycle = attackCycle(unit.AttackSpeed)
	local singleDps = unit.Damage / cycle
	local orderDps = singleDps * count
	if unit.MoveType == "Collision" then
		singleDps = unit.Damage
		orderDps = unit.Damage * count
	end
	local orderHp = unit.Hp * count
	local hpPerEnergy = if unit.ReqEnergy > 0 then orderHp / unit.ReqEnergy else 0
	local dpsPerEnergy = if unit.ReqEnergy > 0 then orderDps / unit.ReqEnergy else 0
	local tags: { [string]: boolean } = {}
	local advancing = (
		unit.MoveType == "Walk"
		or unit.MoveType == "Fly"
		or unit.MoveType == "Fire"
		or unit.MoveType == "Collision"
	) and unit.Speed > 0

	if unit.Speed <= 0 then
		tags.StationaryDefense = true
	end
	if unit.AttackType == "Tower" then
		tags.Siege = true
	end
	if unit.AttackType == "All" then
		tags.AntiAir = true
	end
	if unit.MoveType == "Fly" then
		tags.Flying = true
	end
	if count >= 2 then
		tags.Swarm = true
	end
	if unit.DamageType == "Multi" or unit.DamageType == "TargetMulti" then
		if unit.AttackType == "Tower" then
			tags.AreaSiege = true
		elseif unit.AttackType ~= "Tower" then
			tags.AreaDamage = true
		end
	end
	if unit.RangeType == "Ranged" and unit.AttackType ~= "Tower" then
		tags.RangedDamage = true
		tags.FireSupport = true
	end
	if unit.RangeType == "Melee" and unit.AttackType ~= "Tower" then
		tags.MeleeDamage = true
	end

	local singleHpPerEnergy = if unit.ReqEnergy > 0 then unit.Hp / unit.ReqEnergy else 0
	local frontlineBody = advancing and count == 1 and unit.Hp >= hpPercentile and singleHpPerEnergy >= hpPerEnergyMedian
	if tags.Swarm then
		frontlineBody = advancing and unit.Hp >= hpPercentile and singleHpPerEnergy >= hpPerEnergyMedian
	end
	if frontlineBody and tags.Siege then
		tags.BodyTank = true
	elseif frontlineBody then
		tags.Frontline = true
	end
	if advancing and unit.Speed >= speedPercentile then
		tags.FastPressure = true
	end

	local primary = SmartSummonConfig.getPrimaryRoleOverride(unit.Id)
	if SmartSummonConfig.isDefensiveElemental(unit.Id) then
		primary = "DefensiveElemental"
		tags.DefensiveElemental = true
	end
	if primary == nil then
		if unit.AttackType == "Tower" then
			primary = "Siege"
		elseif unit.Speed <= 0 then
			primary = "StationaryDefense"
		elseif tags.Swarm and not tags.Frontline then
			primary = "Swarm"
		elseif tags.Frontline then
			primary = "Frontline"
		elseif tags.AntiAir and tags.RangedDamage then
			primary = "FireSupport"
		elseif tags.RangedDamage then
			primary = "RangedDamage"
		elseif tags.MeleeDamage then
			primary = "MeleeDamage"
		else
			primary = "MeleeDamage"
		end
	end

	return {
		Id = unit.Id,
		ReqEnergy = unit.ReqEnergy,
		SummonUnitCount = count,
		Range = unit.Range,
		Damage = unit.Damage,
		Hp = unit.Hp,
		AttackSpeed = unit.AttackSpeed,
		AttackType = unit.AttackType,
		MoveType = unit.MoveType,
		Speed = unit.Speed,
		RangeType = unit.RangeType,
		DamageType = unit.DamageType,
		ProjectileDamageRange = unit.ProjectileDamageRange,
		ElementType = unit.ElementType,
		AreaRadius = SmartSummonPolicy.areaRadius(unit),
		PrimaryRole = primary,
		Tags = tags,
		OrderHP = orderHp,
		OrderDPS = orderDps,
		HPPerEnergy = hpPerEnergy,
		DPSPerEnergy = dpsPerEnergy,
		Cycle = cycle,
		SingleDPS = singleDps,
		CanAttackGround = canAttackMoveType(unit.AttackType, "Walk"),
		CanAttackFly = canAttackMoveType(unit.AttackType, "Fly"),
		CanAttackTower = canAttackMoveType(unit.AttackType, "Base"),
		CanAttackUnits = unit.AttackType ~= "Tower",
		IsAdvancing = advancing and primary ~= "StationaryDefense",
	}
end

function SmartSummonPolicy.classifyUnits(units: { UnitRecord }): { [number]: UnitRoleProfile }
	local normal: { UnitRecord } = {}
	for _, unit in units do
		if not isTowerRecord(unit) and unit.ReqEnergy > 0 and unit.SummonUnitCount > 0 then
			table.insert(normal, unit)
		end
	end

	local hpValues: { number } = {}
	local hpPerEnergyValues: { number } = {}
	local speedValues: { number } = {}
	for _, unit in normal do
		table.insert(hpValues, unit.Hp)
		table.insert(hpPerEnergyValues, unit.Hp / unit.ReqEnergy)
		table.insert(speedValues, unit.Speed)
	end
	table.sort(hpValues)
	table.sort(hpPerEnergyValues)
	table.sort(speedValues)

	local hpLine = nearestRank(hpValues, 60)
	local hpPerEnergyLine = nearestRank(hpPerEnergyValues, 50)
	local speedLine = nearestRank(speedValues, 75)
	local byId: { [number]: UnitRoleProfile } = {}
	for _, unit in units do
		if not isTowerRecord(unit) then
			byId[unit.Id] = profileFromUnit(unit, hpLine, hpPerEnergyLine, speedLine)
		end
	end
	return byId
end

local function requireFinite(errors: { string }, value: any, fieldName: string): boolean
	if isFiniteNumber(value) then
		return true
	end
	table.insert(errors, `non-finite:{fieldName}`)
	return false
end

function SmartSummonPolicy.validateStage(input: {
	RedTower: number,
	SummonUnits: { number },
	RedStartEnergy: number,
	EnergyGetSec: number,
	ControlAbility: number,
	UnitLevel: number,
	TowerTier: number,
	Units: { UnitRecord },
	MaxEnergy: number?,
	MaxCandidateOrders: number?,
}): ValidationReport
	local errors: { string } = {}
	local warnings: { string } = {}
	local maxEnergy = input.MaxEnergy or SmartSummonConfig.RedMaxEnergy
	local maxOrders = input.MaxCandidateOrders or SmartSummonConfig.MaxCandidateOrders
	local unitsById: { [number]: UnitRecord } = {}
	for _, unit in input.Units do
		unitsById[unit.Id] = unit
	end

	if requireFinite(errors, input.EnergyGetSec, "EnergyGetSec") and input.EnergyGetSec <= 0 then
		table.insert(errors, "energy-get-sec")
	end
	if requireFinite(errors, input.RedStartEnergy, "RedStartEnergy") then
		if not isInteger(input.RedStartEnergy) or input.RedStartEnergy < 0 or input.RedStartEnergy > maxEnergy then
			table.insert(errors, "start-energy")
		end
	end
	if requireFinite(errors, input.ControlAbility, "ControlAbility") then
		if not isInteger(input.ControlAbility) or input.ControlAbility < 1 or input.ControlAbility > 10 then
			table.insert(errors, "control-ability")
		end
	end
	if requireFinite(errors, input.UnitLevel, "UnitLevel") then
		if not isInteger(input.UnitLevel) or input.UnitLevel < 1 then
			table.insert(errors, "unit-level")
		end
	end
	if requireFinite(errors, input.TowerTier, "TowerTier") then
		if not isInteger(input.TowerTier) or input.TowerTier < 1 then
			table.insert(errors, "tower-tier")
		end
	end

	local redTower = unitsById[input.RedTower]
	if redTower == nil or (redTower.MoveType ~= "Base" and redTower.MoveType ~= "Fix") or redTower.LevelDefined == false then
		table.insert(errors, "red-tower")
	end

	local allowed = dedupeIds(input.SummonUnits)
	if #allowed < 1 then
		table.insert(errors, "summon-units-empty")
	end
	if #allowed > maxOrders then
		table.insert(errors, "summon-units-limit")
	end

	local hasAntiAir = false
	for _, unitId in allowed do
		local unit = unitsById[unitId]
		if unit == nil then
			table.insert(errors, `unknown-unit:{unitId}`)
			continue
		end
		if not requireFinite(errors, unit.ReqEnergy, `ReqEnergy:{unitId}`) then
			continue
		end
		if not requireFinite(errors, unit.SummonUnitCount, `SummonUnitCount:{unitId}`) then
			continue
		end
		if not requireFinite(errors, unit.Hp, `Hp:{unitId}`) or not requireFinite(errors, unit.Damage, `Damage:{unitId}`) then
			continue
		end
		if unit.LevelDefined == false then
			table.insert(errors, `level-missing:{unitId}`)
		end
		if isTowerRecord(unit) or unit.ReqEnergy <= 0 or unit.ReqEnergy > maxEnergy or not isInteger(unit.ReqEnergy) then
			table.insert(errors, `invalid-cost:{unitId}`)
		end
		if unit.SummonUnitCount < 1 or not isInteger(unit.SummonUnitCount) then
			table.insert(errors, `invalid-count:{unitId}`)
		end
		if (unit.MoveType == "Walk" or unit.MoveType == "Fly" or unit.MoveType == "Fire" or unit.MoveType == "Collision") and unit.Speed <= 0 then
			table.insert(warnings, `stationary-speed:{unitId}`)
		end
		if unit.AttackType == "All" then
			hasAntiAir = true
		end
	end
	if #allowed > 0 and not hasAntiAir then
		table.insert(warnings, "no-anti-air")
	end

	return { Ok = #errors == 0, Errors = errors, Warnings = warnings, AllowedIds = allowed }
end

local function addElement(elements: { [string]: number }, element: string, amount: number)
	elements[element] = (elements[element] or 0) + amount
end

local function addBucket(bucket: Bucket, health: number, dps: number, power: number, element: string)
	bucket.Count += 1
	bucket.Hp += health
	bucket.Dps += dps
	bucket.Power += power
	addElement(bucket.Elements, element, 1)
end

local function zoneName(progress: number): string
	if progress < SmartSummonConfig.DefenseProgressMax then
		return "Defense"
	end
	if progress < SmartSummonConfig.MidProgressMax then
		return "Mid"
	end
	return "Pressure"
end

local function unitDps(unit: BattlefieldUnit): number
	return unit.Damage / math.max(unit.FireRate, 0.05)
end

local function unitPower(unit: BattlefieldUnit): number
	return unitDps(unit) * math.sqrt(math.max(unit.Health, 0) / 100)
end

function SmartSummonPolicy.buildSnapshot(
	units: { BattlefieldUnit },
	redTower: TowerView?,
	blueTower: TowerView?,
	rolesById: { [number]: UnitRoleProfile },
	now: number,
	redTowers: { TowerView }?,
	previousClearTowerId: number?
): Snapshot
	local zones = { Defense = emptyZone(), Mid = emptyZone(), Pressure = emptyZone() }
	local snapshot: Snapshot = {
		Time = now,
		RedCount = 0,
		BlueCount = 0,
		RedHp = 0,
		BlueHp = 0,
		RedGroundDps = 0,
		RedFlyDps = 0,
		BlueGroundDps = 0,
		BlueFlyDps = 0,
		RedTowerHpRatio = if redTower ~= nil and redTower.MaxHp > 0 then redTower.Hp / redTower.MaxHp else 1,
		BlueTowerHpRatio = if blueTower ~= nil and blueTower.MaxHp > 0 then blueTower.Hp / blueTower.MaxHp else 1,
		RedTowerAttackers = 0,
		AttackerFlyDps = 0,
		AttackerGroundDps = 0,
		DefenseEnemyPower = 0,
		DefenseAllyPower = 0,
		DefenseEnemyCount = 0,
		DefenseEnemyEta = math.huge,
		RedFrontlineAlive = false,
		RedFrontlineHp = 0,
		RedFrontlineMaxHp = 0,
		RedFrontlineSpeed = 0,
		RedFrontlineProgress = 0,
		RedRearCount = 0,
		RedUnprotectedRear = 0,
		MaxEnemyCellCount = 0,
		EnemyAreaThreat = false,
		TowerDistance = 0,
		ThreatFlyDps = 0,
		ThreatGroundDps = 0,
		ThreatFlyElements = {},
		ThreatGroundElements = {},
		RedRoleEnergy = { Frontline = 0, Firepower = 0, Support = 0 },
		RedInstanceIds = {},
		Zones = zones,
		RedNearBlue = 0,
		BlueNearRed = 0,
		RedAttackingBlue = false,
		Engaged = false,
		EngagedAllies = 0,
		RedTowerHp = if redTower ~= nil then redTower.Hp else 0,
		FrontSiege = 0,
		FrontRanged = 0,
		EmergencyClear = false,
		EmergencyTowerId = 0,
		EmergencyHpRatio = 0,
		EmergencyGround = 0,
		EmergencyFly = 0,
		EmergencyEnemies = 0,
		EmergencyEnemyHp = 0,
		EmergencyEnemyDps = 0,
		InterceptTowerId = 0,
		InterceptAttackerId = 0,
		InterceptFly = false,
		InterceptDistance = 0,
		InterceptAttackerHp = 0,
		InterceptHold = math.huge,
		InterceptCovered = false,
	}

	local redX, redZ = 0, 0
	local blueX, blueZ = 0, 0
	if redTower ~= nil then
		redX, redZ = redTower.X, redTower.Z
	end
	if blueTower ~= nil then
		blueX, blueZ = blueTower.X, blueTower.Z
	end
	local axisX = blueX - redX
	local axisZ = blueZ - redZ
	local axisLengthSq = axisX * axisX + axisZ * axisZ
	snapshot.TowerDistance = math.sqrt(axisLengthSq)
	local redTowerId = if redTower ~= nil then redTower.Id else 0
	local cellCounts: { [string]: number } = {}
	local rearProgress: { number } = {}
	local frontProgress = -math.huge
	local frontSpeed = math.huge
	local sawFront = false
	local blueTowerId = if blueTower ~= nil then blueTower.Id else 0
	local nearBlue = 1 - SmartSummonConfig.TowerProximityRatio
	local spots: { { Id: number, Team: string, X: number, Z: number, TargetId: number?, Range: number } } = {}
	local siegeProgress: { number } = {}
	local rangedSpots: { { Progress: number, Speed: number } } = {}

	for _, unit in units do
		if unit.IsTower then
			continue
		end
		local progress = 0
		if axisLengthSq > 1e-6 then
			progress = ((unit.X - redX) * axisX + (unit.Z - redZ) * axisZ) / axisLengthSq
		end
		local zone = zoneName(progress)
		local moveBucket = if unit.MoveType == "Fly" then "Fly" elseif unit.MoveType == "Base" or unit.MoveType == "Fix" then "Tower" else "Ground"
		local dps = unitDps(unit)
		local power = unitPower(unit)
		local role = rolesById[unit.UnitType]
		addBucket(zones[zone][moveBucket], unit.Health, dps, power, unit.ElementType)
		if unit.Health > 0 then
			table.insert(spots, {
				Id = unit.Id,
				Team = unit.Team,
				X = unit.X,
				Z = unit.Z,
				TargetId = unit.TargetId,
				Range = if role ~= nil then role.Range else 6,
			})
			if unit.Team == "Red" and progress >= nearBlue then
				snapshot.RedNearBlue += 1
				if unit.TargetId == blueTowerId or unit.MoveSpeed > 0 then
					snapshot.RedAttackingBlue = true
				end
			elseif unit.Team == "Blue" and (progress <= SmartSummonConfig.TowerProximityRatio or unit.TargetId == redTowerId) then
				snapshot.BlueNearRed += 1
			end
		end

		if unit.Team == "Red" then
			snapshot.RedCount += 1
			snapshot.RedHp += unit.Health
			snapshot.RedInstanceIds[unit.Id] = true
			if unit.MoveType == "Fly" then
				snapshot.RedFlyDps += dps
			else
				snapshot.RedGroundDps += dps
			end
			if zone == "Defense" then
				snapshot.DefenseAllyPower += power
			end
			if role ~= nil then
				local category = budgetCategory(role.PrimaryRole)
				if snapshot.RedRoleEnergy[category] ~= nil then
					snapshot.RedRoleEnergy[category] += role.ReqEnergy
				end
				local protectable = role.PrimaryRole == "Frontline" and role.IsAdvancing and unit.Health > 0
				if protectable then
					sawFront = true
					snapshot.RedFrontlineHp += unit.Health
					snapshot.RedFrontlineMaxHp += math.max(unit.MaxHealth, unit.Health)
					frontProgress = math.max(frontProgress, progress)
					frontSpeed = math.min(frontSpeed, unit.MoveSpeed)
				end
				if role.PrimaryRole == "RangedDamage" or role.PrimaryRole == "FireSupport" then
					snapshot.RedRearCount += 1
					table.insert(rearProgress, progress)
				end
				if unit.Health > 0 and role.AttackType == "Tower" then
					table.insert(siegeProgress, progress)
				elseif unit.Health > 0 and SmartSummonPolicy.isSupportRanged(role) then
					table.insert(rangedSpots, { Progress = progress, Speed = unit.MoveSpeed })
				end
			end
		elseif unit.Team == "Blue" then
			snapshot.BlueCount += 1
			snapshot.BlueHp += unit.Health
			if unit.MoveType == "Fly" then
				snapshot.BlueFlyDps += dps
			else
				snapshot.BlueGroundDps += dps
			end
			if zone == "Defense" then
				snapshot.DefenseEnemyPower += power
				snapshot.DefenseEnemyCount += 1
				local eta = math.huge
				if unit.MoveSpeed > 0 then
					local dx = unit.X - redX
					local dz = unit.Z - redZ
					eta = math.sqrt(dx * dx + dz * dz) / unit.MoveSpeed
				end
				snapshot.DefenseEnemyEta = math.min(snapshot.DefenseEnemyEta, eta)
			end
			local attackingTower = unit.TargetId == redTowerId and redTowerId ~= 0
			local threatens = zone == "Defense" or attackingTower
			if attackingTower then
				snapshot.RedTowerAttackers += 1
				if unit.MoveType == "Fly" then
					snapshot.AttackerFlyDps += dps
				else
					snapshot.AttackerGroundDps += dps
				end
			end
			if threatens then
				if unit.MoveType == "Fly" then
					snapshot.ThreatFlyDps += dps
					addElement(snapshot.ThreatFlyElements, unit.ElementType, 1)
				else
					snapshot.ThreatGroundDps += dps
					addElement(snapshot.ThreatGroundElements, unit.ElementType, 1)
				end
			end
			if role ~= nil and role.Tags.AreaDamage == true and (zone == "Defense" or zone == "Mid") then
				snapshot.EnemyAreaThreat = true
			end
			local cellX = math.floor(unit.X / SmartSummonConfig.DensityCellSize)
			local cellZ = math.floor(unit.Z / SmartSummonConfig.DensityCellSize)
			local key = `{cellX}:{cellZ}`
			local count = (cellCounts[key] or 0) + 1
			cellCounts[key] = count
			if count > snapshot.MaxEnemyCellCount then
				snapshot.MaxEnemyCellCount = count
			end
		end
	end

	for _, left in spots do
		if left.Team == "Red" then
			for _, right in spots do
				if right.Team == "Blue" then
					local linked = left.TargetId == right.Id or right.TargetId == left.Id
					local dx = left.X - right.X
					local dz = left.Z - right.Z
					local reach = math.max(left.Range, right.Range, 6)
					if linked and dx * dx + dz * dz <= reach * reach then
						snapshot.Engaged = true
						snapshot.EngagedAllies += 1
						break
					end
				end
			end
		end
	end

	local frontAnchor = 0
	local sawSiege = false
	for _, progress in siegeProgress do
		if not sawSiege or progress > frontAnchor then
			frontAnchor = progress
			sawSiege = true
		end
	end
	if not sawSiege and sawFront then
		frontAnchor = frontProgress
	end
	for _, progress in siegeProgress do
		if progress >= nearBlue or progress >= frontAnchor - 0.15 then
			snapshot.FrontSiege += 1
		end
	end
	for _, spot in rangedSpots do
		local gap = math.max(0, frontAnchor - spot.Progress) * snapshot.TowerDistance
		local eta = if spot.Speed > 0 then gap / spot.Speed else math.huge
		if eta <= SmartSummonConfig.SupportJoinSeconds then
			snapshot.FrontRanged += 1
		end
	end

	local interceptTowers = redTowers or (if redTower ~= nil then { redTower } else {})
	local watchId = previousClearTowerId or (if redTower ~= nil then redTower.Id else nil)
	local clear, watched = emergencyViews(interceptTowers, units, watchId)
	local threat = clear or watched
	snapshot.EmergencyClear = clear ~= nil
	if threat ~= nil then
		snapshot.EmergencyTowerId = threat.TowerId
		snapshot.EmergencyHpRatio = threat.HpRatio
		snapshot.EmergencyGround = threat.Ground
		snapshot.EmergencyFly = threat.Fly
		snapshot.EmergencyEnemies = threat.Total
		snapshot.EmergencyEnemyHp = threat.EnemyHp
		snapshot.EmergencyEnemyDps = threat.EnemyDps
	end
	local intercept = SmartSummonPolicy.findTowerIntercept(interceptTowers, units, rolesById, now)
	if intercept ~= nil then
		snapshot.InterceptTowerId = intercept.TowerId
		snapshot.InterceptAttackerId = intercept.AttackerId
		snapshot.InterceptFly = intercept.Fly
		snapshot.InterceptDistance = intercept.Distance
		snapshot.InterceptAttackerHp = intercept.AttackerHp
		snapshot.InterceptHold = intercept.Hold
		snapshot.InterceptCovered = SmartSummonPolicy.interceptCovered(intercept, units, rolesById)
	end

	snapshot.RedFrontlineAlive = sawFront
	if sawFront then
		snapshot.RedFrontlineProgress = frontProgress
		snapshot.RedFrontlineSpeed = frontSpeed
		for _, progress in rearProgress do
			if progress > frontProgress then
				snapshot.RedUnprotectedRear += 1
			end
		end
	else
		snapshot.RedUnprotectedRear = snapshot.RedRearCount
		snapshot.RedFrontlineSpeed = 0
	end

	return snapshot
end

function SmartSummonPolicy.cloneSnapshot(source: Snapshot): Snapshot
	local function copyBucket(bucket: Bucket): Bucket
		local elements: { [string]: number } = {}
		for element, count in bucket.Elements do
			elements[element] = count
		end
		return { Count = bucket.Count, Hp = bucket.Hp, Dps = bucket.Dps, Power = bucket.Power, Elements = elements }
	end
	local function copyZone(zone: ZoneSummary): ZoneSummary
		return { Ground = copyBucket(zone.Ground), Fly = copyBucket(zone.Fly), Tower = copyBucket(zone.Tower) }
	end
	local ids: { [number]: boolean } = {}
	for id, alive in source.RedInstanceIds do
		ids[id] = alive
	end
	local roleEnergy: { [string]: number } = {}
	for key, value in source.RedRoleEnergy do
		roleEnergy[key] = value
	end
	local flyElements: { [string]: number } = {}
	local groundElements: { [string]: number } = {}
	for element, count in source.ThreatFlyElements do
		flyElements[element] = count
	end
	for element, count in source.ThreatGroundElements do
		groundElements[element] = count
	end
	return {
		Time = source.Time,
		RedCount = source.RedCount,
		BlueCount = source.BlueCount,
		RedHp = source.RedHp,
		BlueHp = source.BlueHp,
		RedGroundDps = source.RedGroundDps,
		RedFlyDps = source.RedFlyDps,
		BlueGroundDps = source.BlueGroundDps,
		BlueFlyDps = source.BlueFlyDps,
		RedTowerHpRatio = source.RedTowerHpRatio,
		BlueTowerHpRatio = source.BlueTowerHpRatio,
		RedTowerAttackers = source.RedTowerAttackers,
		AttackerFlyDps = source.AttackerFlyDps,
		AttackerGroundDps = source.AttackerGroundDps,
		DefenseEnemyPower = source.DefenseEnemyPower,
		DefenseAllyPower = source.DefenseAllyPower,
		DefenseEnemyCount = source.DefenseEnemyCount,
		DefenseEnemyEta = source.DefenseEnemyEta,
		RedFrontlineAlive = source.RedFrontlineAlive,
		RedFrontlineHp = source.RedFrontlineHp,
		RedFrontlineMaxHp = source.RedFrontlineMaxHp,
		RedFrontlineSpeed = source.RedFrontlineSpeed,
		RedFrontlineProgress = source.RedFrontlineProgress,
		RedRearCount = source.RedRearCount,
		RedUnprotectedRear = source.RedUnprotectedRear,
		MaxEnemyCellCount = source.MaxEnemyCellCount,
		EnemyAreaThreat = source.EnemyAreaThreat,
		TowerDistance = source.TowerDistance,
		ThreatFlyDps = source.ThreatFlyDps,
		ThreatGroundDps = source.ThreatGroundDps,
		ThreatFlyElements = flyElements,
		ThreatGroundElements = groundElements,
		RedRoleEnergy = roleEnergy,
		RedInstanceIds = ids,
		RedNearBlue = source.RedNearBlue,
		BlueNearRed = source.BlueNearRed,
		RedAttackingBlue = source.RedAttackingBlue,
		Engaged = source.Engaged,
		EngagedAllies = source.EngagedAllies,
		RedTowerHp = source.RedTowerHp,
		FrontSiege = source.FrontSiege,
		FrontRanged = source.FrontRanged,
		EmergencyClear = source.EmergencyClear,
		EmergencyTowerId = source.EmergencyTowerId,
		EmergencyHpRatio = source.EmergencyHpRatio,
		EmergencyGround = source.EmergencyGround,
		EmergencyFly = source.EmergencyFly,
		EmergencyEnemies = source.EmergencyEnemies,
		EmergencyEnemyHp = source.EmergencyEnemyHp,
		EmergencyEnemyDps = source.EmergencyEnemyDps,
		InterceptTowerId = source.InterceptTowerId,
		InterceptAttackerId = source.InterceptAttackerId,
		InterceptFly = source.InterceptFly,
		InterceptDistance = source.InterceptDistance,
		InterceptAttackerHp = source.InterceptAttackerHp,
		InterceptHold = source.InterceptHold,
		InterceptCovered = source.InterceptCovered,
		Zones = {
			Defense = copyZone(source.Zones.Defense),
			Mid = copyZone(source.Zones.Mid),
			Pressure = copyZone(source.Zones.Pressure),
		},
	}
end

local function threatOf(snapshot: Snapshot): (boolean, boolean)
	return snapshot.ThreatFlyDps > 0 or snapshot.AttackerFlyDps > 0, snapshot.ThreatGroundDps > 0 or snapshot.AttackerGroundDps > 0
end

function SmartSummonPolicy.isSupportRanged(profile: UnitRoleProfile): boolean
	return profile.AttackType ~= "Tower"
		and profile.RangeType == "Ranged"
		and profile.CanAttackUnits
		and not SmartSummonConfig.isDefensiveElemental(profile.Id)
end

function SmartSummonPolicy.isDefenseCandidate(profile: UnitRoleProfile, flyThreat: boolean, groundThreat: boolean): boolean
	if not profile.CanAttackUnits then
		return false
	end
	if flyThreat and not groundThreat then
		return profile.CanAttackFly
	end
	if groundThreat and not flyThreat then
		return profile.CanAttackGround
	end
	return profile.CanAttackFly or profile.CanAttackGround
end

local function elementFactor(attacker: string, elements: { [string]: number }, advantage: number, lightDark: number): number
	local total = 0
	local weighted = 0
	for element, count in elements do
		total += count
		weighted += count * ElementRules.GetElementDamageMultiplier(attacker, element, advantage, lightDark)
	end
	if total <= 0 then
		return 1
	end
	return weighted / total
end

local function copyPlan(plan: Plan?): Plan?
	if plan == nil then
		return nil
	end
	local orders: { PlanOrder } = {}
	for _, order in plan.Orders do
		table.insert(orders, { UnitId = order.UnitId, Category = order.Category, Delay = order.Delay })
	end
	return {
		Kind = plan.Kind,
		Orders = orders,
		NextIndex = plan.NextIndex,
		LeaderInstanceId = plan.LeaderInstanceId,
		LeaderUnitId = plan.LeaderUnitId,
		Purpose = plan.Purpose,
		TargetCost = plan.TargetCost,
		Deadline = plan.Deadline,
		Id = plan.Id,
		BodyCount = plan.BodyCount,
		Launching = plan.Launching,
		LaunchReason = plan.LaunchReason,
		Exception = plan.Exception,
		ReleaseTogether = plan.ReleaseTogether,
		Tactical = plan.Tactical,
		FollowUp = if plan.FollowUp ~= nil then copyPlan(plan.FollowUp) else nil,
		FollowUpAt = plan.FollowUpAt,
		ReservedCost = plan.ReservedCost,
		PathStraight = plan.PathStraight,
		SiegeBodies = plan.SiegeBodies,
		RangedBodies = plan.RangedBodies,
		MeleeBodies = plan.MeleeBodies,
		FrontSiege = plan.FrontSiege,
		FrontRanged = plan.FrontRanged,
		MixReason = plan.MixReason,
		OpeningEnergyTarget = plan.OpeningEnergyTarget,
		LaunchEnergy = plan.LaunchEnergy,
		ClearTowerId = plan.ClearTowerId,
		ClearHpRatio = plan.ClearHpRatio,
		ClearGround = plan.ClearGround,
		ClearFly = plan.ClearFly,
	}
end

local function orderDelay(previous: UnitRoleProfile?, current: UnitRoleProfile, ability: number, horizon: number): number?
	if previous == nil then
		return 0
	end
	if previous.Id == current.Id then
		return SmartSummonConfig.MinSummonGap
	end
	if not SmartSummonConfig.getFeatures(ability).SpacingAndElement then
		return SmartSummonConfig.DefaultFormationDelay
	end
	if previous.Speed <= 0 then
		return nil
	end
	local delay = SmartSummonPolicy.formationDelay(previous.Speed, current.Speed, SmartSummonPolicy.formationGap(current.Range), horizon)
	if delay == nil or delay > SmartSummonConfig.FormationDelayMax then
		return nil
	end
	return math.max(SmartSummonConfig.MinSummonGap, delay)
end

local function pickBest(list: { UnitRoleProfile }, scoreOf: (UnitRoleProfile) -> number): UnitRoleProfile?
	local best: UnitRoleProfile? = nil
	local bestScore = -math.huge
	for _, profile in list do
		local score = scoreOf(profile)
		if best == nil or score > bestScore or (score == bestScore and profile.Id < best.Id) then
			best = profile
			bestScore = score
		end
	end
	return best
end

local function planCost(orders: { PlanOrder }, byId: { [number]: UnitRoleProfile }): number
	local total = 0
	for _, order in orders do
		local profile = byId[order.UnitId]
		if profile ~= nil then
			total += profile.ReqEnergy
		end
	end
	return total
end

function SmartSummonPolicy.buildPlan(
	allowed: { UnitRoleProfile },
	ability: number,
	kind: string,
	horizon: number?
): Plan?
	local features = SmartSummonConfig.getFeatures(ability)
	local profile = SmartSummonConfig.getProfile(ability)
	if profile == nil then
		return nil
	end
	local byId: { [number]: UnitRoleProfile } = {}
	local frontline: { UnitRoleProfile } = {}
	local firepower: { UnitRoleProfile } = {}
	local support: { UnitRoleProfile } = {}
	for _, unit in allowed do
		byId[unit.Id] = unit
		local category = budgetCategory(unit.PrimaryRole)
		if category == "Frontline" and unit.IsAdvancing then
			table.insert(frontline, unit)
		elseif category == "Firepower" then
			table.insert(firepower, unit)
		elseif category == "Support" then
			table.insert(support, unit)
		end
	end

	local function efficiency(unit: UnitRoleProfile): number
		return unit.DPSPerEnergy * 0.6 + unit.HPPerEnergy * 0.0001
	end

	local chosen: { UnitRoleProfile } = {}
	local length = math.min(profile.PlanLength, SmartSummonConfig.MaxPendingPlanOrders)
	if kind == "CounterPush" then
		local follow = pickBest(support, efficiency) or pickBest(firepower, efficiency)
		if follow ~= nil then
			table.insert(chosen, follow)
		end
	elseif features.PreferFrontline then
		local lead = pickBest(frontline, function(unit)
			return unit.HPPerEnergy
		end)
		local fire = pickBest(firepower, efficiency)
		local aid = pickBest(support, efficiency)
		if lead ~= nil then
			table.insert(chosen, lead)
		end
		if fire ~= nil and (lead == nil or fire.Id ~= lead.Id) then
			table.insert(chosen, fire)
		end
		if length >= 3 and aid ~= nil then
			table.insert(chosen, aid)
		end
	else
		local best = pickBest(allowed, efficiency)
		if best ~= nil and best.CanAttackUnits then
			table.insert(chosen, best)
		end
	end

	while #chosen > length do
		table.remove(chosen)
	end
	if #chosen == 0 then
		local best = pickBest(allowed, efficiency)
		if best ~= nil then
			table.insert(chosen, best)
		end
	end
	if ability >= 9 and #chosen > 0 then
		local repeatUnit = chosen[#chosen]
		while #chosen < length do
			local projected = 0
			for _, unit in chosen do
				projected += unit.ReqEnergy
			end
			if projected + repeatUnit.ReqEnergy > SmartSummonConfig.RedMaxEnergy then
				break
			end
			table.insert(chosen, repeatUnit)
		end
	end

	local travelHorizon = horizon or SmartSummonConfig.MaxFormationHorizon
	local orders: { PlanOrder } = {}
	local previous: UnitRoleProfile? = nil
	for _, unit in chosen do
		local delay = orderDelay(previous, unit, ability, travelHorizon)
		if delay == nil then
			break
		end
		table.insert(orders, { UnitId = unit.Id, Category = budgetCategory(unit.PrimaryRole), Delay = delay })
		previous = unit
		if planCost(orders, byId) > SmartSummonConfig.RedMaxEnergy then
			table.remove(orders)
			break
		end
	end
	if #orders == 0 then
		return nil
	end

	local leader = byId[orders[1].UnitId]
	return {
		Kind = kind,
		Orders = orders,
		NextIndex = 1,
		LeaderInstanceId = nil,
		LeaderUnitId = if leader ~= nil and leader.PrimaryRole == "Frontline" then leader.Id else nil,
		Purpose = kind,
		TargetCost = planCost(orders, byId),
		Deadline = nil,
	}
end

local function cheapestDefenseCost(allowed: { UnitRoleProfile }): number?
	local cheapest: number? = nil
	for _, unit in allowed do
		if unit.CanAttackUnits and (cheapest == nil or unit.ReqEnergy < cheapest) then
			cheapest = unit.ReqEnergy
		end
	end
	return cheapest
end

local function reserveLimit(ability: number, allowed: { UnitRoleProfile }): number
	local features = SmartSummonConfig.getFeatures(ability)
	local profile = SmartSummonConfig.getProfile(ability)
	if not features.ReserveEnergy or profile == nil or profile.ReserveEnergy <= 0 then
		return 0
	end
	local cheapest = cheapestDefenseCost(allowed)
	if cheapest == nil then
		return 0
	end
	return math.min(cheapest, profile.ReserveEnergy)
end

local function counterScore(candidate: UnitRoleProfile, snapshot: Snapshot, features: SmartSummonConfig.AbilityFeatures, advantage: number, lightDark: number): number
	if not features.CounterScore then
		return 0
	end
	local flyThreat, groundThreat = threatOf(snapshot)
	local flyDps = if flyThreat then math.max(snapshot.ThreatFlyDps, snapshot.AttackerFlyDps) else 0
	local groundDps = if groundThreat then math.max(snapshot.ThreatGroundDps, snapshot.AttackerGroundDps) else 0
	local total = flyDps + groundDps
	if total <= 0 then
		return 0
	end
	local attackable = 0
	local function addThreat(dps: number, elements: { [string]: number }, canHit: boolean)
		if not canHit or dps <= 0 then
			return
		end
		local multiplier = 1
		if candidate.Tags.AreaDamage == true then
			local extra = math.max(0, snapshot.MaxEnemyCellCount - 1)
			multiplier = 1 + 0.5 * math.min(2, extra)
		end
		if features.SpacingAndElement then
			multiplier *= elementFactor(candidate.ElementType, elements, advantage, lightDark)
		end
		attackable += dps * multiplier
	end
	addThreat(flyDps, snapshot.ThreatFlyElements, candidate.CanAttackFly and candidate.CanAttackUnits)
	addThreat(groundDps, snapshot.ThreatGroundElements, candidate.CanAttackGround and candidate.CanAttackUnits)
	return clamp01(attackable / total)
end

local function formationScore(candidate: UnitRoleProfile, allowed: { UnitRoleProfile }, snapshot: Snapshot): number
	local present: { [string]: boolean } = {}
	for _, unit in allowed do
		local category = budgetCategory(unit.PrimaryRole)
		if BUDGET[category] ~= nil then
			present[category] = true
		end
	end
	local weightSum = 0
	for category, weight in BUDGET do
		if present[category] then
			weightSum += weight
		end
	end
	if weightSum <= 0 then
		return 0
	end
	local totalEnergy = 0
	for _, amount in snapshot.RedRoleEnergy do
		totalEnergy += amount
	end
	local deficits: { { Cat: string, Gap: number } } = {}
	for category, weight in BUDGET do
		if present[category] then
			local target = weight / weightSum
			local current = if totalEnergy > 0 then (snapshot.RedRoleEnergy[category] or 0) / totalEnergy else 0
			table.insert(deficits, { Cat = category, Gap = target - current })
		end
	end
	table.sort(deficits, function(a, b)
		if math.abs(a.Gap - b.Gap) > SCORE_EPSILON then
			return a.Gap > b.Gap
		end
		return (CATEGORY_RANK[a.Cat] or 9) < (CATEGORY_RANK[b.Cat] or 9)
	end)
	local category = budgetCategory(candidate.PrimaryRole)
	if deficits[1] ~= nil and deficits[1].Cat == category and deficits[1].Gap > 0 then
		return 1
	end
	if deficits[2] ~= nil and deficits[2].Cat == category and deficits[2].Gap > 0 then
		return 0.5
	end
	return 0
end

local function objectiveScore(candidate: UnitRoleProfile, snapshot: Snapshot, stateName: string): number
	if stateName == "Defend" then
		if not candidate.CanAttackUnits then
			return 0
		end
		if not candidate.IsAdvancing then
			return if candidate.PrimaryRole == "StationaryDefense" then 0.6 else 0
		end
		local span = math.max(snapshot.TowerDistance * SmartSummonConfig.DefenseProgressMax, 1)
		local arrive = span / math.max(candidate.Speed, 0.05)
		local threatEta = snapshot.DefenseEnemyEta
		if snapshot.RedTowerAttackers > 0 then
			threatEta = 0
		end
		if arrive <= threatEta + 1 then
			return 1
		end
		return clamp01(1 - arrive / 10)
	end
	if not candidate.IsAdvancing or candidate.PrimaryRole == "StationaryDefense" then
		return 0
	end
	if stateName == "CounterPush" then
		return 0.8
	end
	if candidate.Tags.Siege == true then
		return 1
	end
	return 0.6
end

local function diversityScore(candidateId: number, recent: { number }): number
	local same = 0
	local startIndex = math.max(1, #recent - 2)
	for index = startIndex, #recent do
		if recent[index] == candidateId then
			same += 1
		end
	end
	return clamp01(1 - same / 3)
end

local function exposureScore(candidate: UnitRoleProfile, snapshot: Snapshot): number
	local exposure = 0
	local rear = candidate.PrimaryRole == "RangedDamage" or candidate.PrimaryRole == "FireSupport"
	if rear and not snapshot.RedFrontlineAlive then
		exposure = 1
	end
	if snapshot.RedFrontlineAlive and candidate.IsAdvancing and candidate.Speed > snapshot.RedFrontlineSpeed then
		local delay = SmartSummonPolicy.formationDelay(
			snapshot.RedFrontlineSpeed,
			candidate.Speed,
			SmartSummonPolicy.formationGap(candidate.Range),
			SmartSummonConfig.MaxFormationHorizon
		)
		local spacing = SmartSummonPolicy.predictedSpacing(
			snapshot.RedFrontlineSpeed,
			candidate.Speed,
			delay or 0,
			SmartSummonConfig.MaxFormationHorizon
		)
		if spacing < SmartSummonConfig.FormationGapMin then
			exposure = math.max(exposure, 1)
		end
	end
	if candidate.Tags.Swarm == true and snapshot.EnemyAreaThreat then
		exposure = math.max(exposure, 1)
	end
	return clamp01(exposure)
end

local function scoreCandidate(
	candidate: UnitRoleProfile,
	allowed: { UnitRoleProfile },
	snapshot: Snapshot,
	stateName: string,
	ability: number,
	energy: number,
	reserve: number,
	relaxReserve: boolean,
	recent: { number },
	plan: Plan?,
	emergency: boolean,
	advantage: number,
	lightDark: number,
	finalMinute: boolean
): number
	local features = SmartSummonConfig.getFeatures(ability)
	local defend = stateName == "Defend"
	local flyThreat, groundThreat = threatOf(snapshot)
	local function ratedDps(unit: UnitRoleProfile): number
		if defend and unit.Tags.DefensiveElemental == true then
			local window = 2
			if snapshot.DefenseEnemyEta < math.huge then
				window = math.clamp(snapshot.DefenseEnemyEta, 1, 3)
			end
			local threatPower = math.max(snapshot.DefenseEnemyPower, snapshot.AttackerGroundDps + snapshot.AttackerFlyDps, 1)
			local useful = math.min(unit.Damage * unit.SummonUnitCount, threatPower)
			return useful / window / math.max(unit.ReqEnergy, 1)
		end
		return unit.DPSPerEnergy
	end
	local usableDps = ratedDps(candidate)
	if defend and not SmartSummonPolicy.isDefenseCandidate(candidate, flyThreat, groundThreat) then
		usableDps = 0
	end
	local maxDps = 0
	local maxHp = 0
	for _, other in allowed do
		local otherDps = ratedDps(other)
		if defend and not SmartSummonPolicy.isDefenseCandidate(other, flyThreat, groundThreat) then
			otherDps = 0
		end
		maxDps = math.max(maxDps, otherDps)
		maxHp = math.max(maxHp, other.HPPerEnergy)
	end
	local efficiency = 0
	if maxDps > 0 or maxHp > 0 then
		local dpsTerm = if maxDps > 0 then usableDps / maxDps else 0
		local hpTerm = if maxHp > 0 then candidate.HPPerEnergy / maxHp else 0
		efficiency = dpsTerm * 0.6 + hpTerm * 0.4
	end

	local timing = 0
	local nextOrder = if plan ~= nil then plan.Orders[plan.NextIndex] else nil
	if nextOrder ~= nil and nextOrder.UnitId == candidate.Id then
		timing = 1
	elseif energy >= SmartSummonConfig.RedMaxEnergy then
		timing = 0.75
	end

	local objective = objectiveScore(candidate, snapshot, stateName)
	if finalMinute and not defend then
		objective *= 0.5
	end
	local remain = energy - candidate.ReqEnergy
	local overcommit = 0
	if not emergency and not relaxReserve and reserve > 0 and remain < reserve then
		overcommit = clamp01((reserve - remain) / reserve)
	end

	local counterWeight = if defend then 45 else 30
	local formationWeight = if defend then 15 else 25
	local objectiveWeight = if defend then 25 else 15
	if finalMinute and defend then
		objectiveWeight = 40
	end
	local diversityWeight = if defend or emergency or ability >= 10 then 0 else 5
	local forecast = 0
	if ability >= 7 and candidate.CanAttackTower and snapshot.BlueHp > 0 then
		local horizon = SmartSummonConfig.ForecastHorizon
		forecast = math.clamp((candidate.OrderDPS * horizon) / snapshot.BlueHp, 0, 1)
	end
	return counterWeight * counterScore(candidate, snapshot, features, advantage, lightDark)
		+ formationWeight * formationScore(candidate, allowed, snapshot)
		+ 15 * efficiency
		+ objectiveWeight * objective
		+ 10 * timing
		+ 8 * forecast
		+ diversityWeight * diversityScore(candidate.Id, recent)
		- 25 * exposureScore(candidate, snapshot)
		- 20 * overcommit
end

local function selectId(scored: { { UnitId: number, Score: number } }, seed: number, uniform: boolean, explore: number): (number?, number)
	if #scored == 0 then
		return nil, seed
	end
	table.sort(scored, function(a, b)
		if math.abs(a.Score - b.Score) > SCORE_EPSILON then
			return a.Score > b.Score
		end
		return a.UnitId < b.UnitId
	end)
	if uniform then
		local roll, nextSeed = SmartSummonPolicy.nextRandom(seed)
		local index = math.clamp(math.floor(roll * #scored) + 1, 1, #scored)
		return scored[index].UnitId, nextSeed
	end
	local roll, nextSeed = SmartSummonPolicy.nextRandom(seed)
	local poolSize = 1
	if roll < explore then
		poolSize = math.min(3, #scored)
		local pickRoll, pickedSeed = SmartSummonPolicy.nextRandom(nextSeed)
		local index = math.clamp(math.floor(pickRoll * poolSize) + 1, 1, poolSize)
		return scored[index].UnitId, pickedSeed
	end
	local best = scored[1].Score
	local ties: { number } = {}
	for _, entry in scored do
		if math.abs(entry.Score - best) <= SCORE_EPSILON then
			table.insert(ties, entry.UnitId)
		end
	end
	if #ties == 1 then
		return ties[1], nextSeed
	end
	local tieRoll, tieSeed = SmartSummonPolicy.nextRandom(nextSeed)
	local index = math.clamp(math.floor(tieRoll * #ties) + 1, 1, #ties)
	return ties[index], tieSeed
end

local function gapReady(now: number, lastSummonAt: number, needed: number): boolean
	if lastSummonAt < 0 then
		return true
	end
	return now - lastSummonAt >= needed
end

local function makeDecision(
	stateName: string,
	enteredAt: number,
	action: string,
	unitId: number?,
	reason: string,
	plan: Plan?,
	cancelled: string?,
	advance: boolean,
	seed: number,
	clearSince: number?,
	defendExit: number?,
	input: DecideInput
): Decision
	local savePurpose = if plan ~= nil then plan.Purpose else nil
	local saveCost = if plan ~= nil then plan.TargetCost else nil
	local saveDeadline = if plan ~= nil then plan.Deadline else nil
	return {
		State = stateName,
		StateEnteredAt = enteredAt,
		Action = action,
		UnitId = unitId,
		Reason = reason,
		Plan = plan,
		PlanCancelled = cancelled,
		AdvancePlan = advance,
		Seed = seed,
		ThreatClearSince = clearSince,
		LastDefendExitAt = defendExit or input.LastDefendExitAt,
		SavePurpose = savePurpose,
		SaveTargetCost = saveCost,
		SaveDeadline = saveDeadline,
	}
end

local function withSave(plan: Plan, energy: number, now: number, energyGetSec: number, purpose: string): Plan
	local nextOrder = plan.Orders[plan.NextIndex]
	local byCost = if nextOrder ~= nil then plan.TargetCost or 0 else 0
	local target = if nextOrder ~= nil and plan.TargetCost == nil then 0 else (plan.TargetCost or byCost)
	if nextOrder ~= nil then
		target = plan.TargetCost or target
	end
	local missing = math.max(0, (target :: number) - energy)
	plan.Kind = "Save"
	plan.Purpose = purpose
	plan.TargetCost = target
	if plan.Deadline == nil then
		plan.Deadline = now + math.min(SmartSummonConfig.SaveDeadlineCap, missing * energyGetSec + 2)
	end
	return plan
end

function SmartSummonPolicy.travelTime(distance: number, range: number, speed: number): number
	if speed <= 0 then
		return math.huge
	end
	return math.max(0, distance - math.max(range, 0)) / speed
end

function SmartSummonPolicy.orderElementalsLast(orders: { PlanOrder }): { PlanOrder }
	local normals: { PlanOrder } = {}
	local elementals: { PlanOrder } = {}
	for _, order in orders do
		if SmartSummonConfig.isDefensiveElemental(order.UnitId) then
			table.insert(elementals, order)
		else
			table.insert(normals, order)
		end
	end
	if #normals == 0 or #elementals == 0 then
		return orders
	end
	local ordered = table.clone(normals)
	for _, order in elementals do
		table.insert(ordered, order)
	end
	return ordered
end

function SmartSummonPolicy.pruneElementalReveals(revealedAt: { number }, now: number, windowSeconds: number): { number }
	local kept: { number } = {}
	for _, at in revealedAt do
		if now - at < windowSeconds then
			table.insert(kept, at)
		end
	end
	return kept
end

function SmartSummonPolicy.elementalRevealAllowed(revealedAt: { number }, now: number, windowSeconds: number, maxBodies: number): boolean
	return #SmartSummonPolicy.pruneElementalReveals(revealedAt, now, windowSeconds) < maxBodies
end

function SmartSummonPolicy.tacticalState(snapshot: Snapshot, openingDone: boolean): (string, boolean)
	if snapshot.EmergencyClear then
		return "EmergencyClear", true
	end
	local attackerDps = snapshot.AttackerFlyDps + snapshot.AttackerGroundDps
	local hold = if attackerDps > 0 then snapshot.RedTowerHp / attackerDps else math.huge
	local imminent = (snapshot.RedTowerAttackers > 0 or snapshot.BlueNearRed > 0)
		and hold <= SmartSummonConfig.EmergencyEtaSeconds + SmartSummonConfig.DefenseSafetyMargin
	if imminent then
		return "Defend", true
	end
	if snapshot.BlueNearRed > 0 or snapshot.RedTowerAttackers > 0 then
		return "Defend", false
	end
	if snapshot.RedNearBlue > 0 and snapshot.RedAttackingBlue then
		return "Push", false
	end
	if not openingDone then
		return "Opening", false
	end
	if snapshot.Engaged then
		return "Engaged", false
	end
	return "Regroup", false
end

function SmartSummonPolicy.buildTacticalPlan(allowed: { UnitRoleProfile }, ability: number, request: WaveRequest): Plan?
	if not SmartSummonConfig.getFeatures(ability).WaveBundle or request.Tactical == nil then
		return nil
	end
	local byId: { [number]: UnitRoleProfile } = {}
	local normals: { UnitRoleProfile } = {}
	local elementals: { UnitRoleProfile } = {}
	for _, unit in allowed do
		byId[unit.Id] = unit
		if SmartSummonConfig.isDefensiveElemental(unit.Id) then
			table.insert(elementals, unit)
		elseif unit.CanAttackUnits or unit.AttackType == "Tower" then
			table.insert(normals, unit)
		end
	end
	local elementalOnly = #normals == 0 and #elementals > 0
	local function saveCap(): number
		local cap = SmartSummonConfig.SaveDeadlineCap
		if request.MatchRemaining ~= nil then
			cap = math.min(cap, math.max(0, request.MatchRemaining))
		end
		if request.Safe ~= false and request.MatchRemaining ~= nil and request.MatchRemaining > SmartSummonConfig.SaveDeadlineCap then
			cap = math.min(request.MatchRemaining, SmartSummonConfig.FocusSaveMax)
		end
		if request.Tactical == "Defend" and request.TowerHold ~= nil then
			local room = request.TowerHold - SmartSummonConfig.DefenseSafetyMargin
			if room < cap then
				cap = math.max(0, room)
			end
		end
		return cap
	end
	local function measure(orders: { PlanOrder }): (number, number)
		local cost = planCost(orders, byId)
		local bodies = 0
		for _, order in orders do
			local profile = byId[order.UnitId]
			if profile ~= nil then
				bodies += profile.SummonUnitCount
			end
		end
		return cost, bodies
	end
	local function fits(orders: { PlanOrder }): boolean
		if #orders == 0 or #orders > SmartSummonConfig.FocusOrderCap then
			return false
		end
		local cost, bodies = measure(orders)
		local first = byId[orders[1].UnitId]
		local native = #orders == 1 and first ~= nil and first.SummonUnitCount > SmartSummonConfig.FocusBodyCap and bodies == first.SummonUnitCount
		if bodies <= 0 or (bodies > SmartSummonConfig.FocusBodyCap and not native) then
			return false
		end
		if cost > SmartSummonConfig.RedMaxEnergy then
			return false
		end
		if request.AliveRedUnits + bodies > SmartSummonConfig.MaxRedAliveUnits then
			return false
		end
		local wait = math.max(0, cost - request.Energy) * request.EnergyGetSec
		return wait <= saveCap()
	end
	local function make(orders: { PlanOrder }, reason: string?, exception: string?, leaderId: number?, follow: Plan?, followAt: number?, reserved: number?): Plan?
		if request.Tactical == "Defend" then
			orders = SmartSummonPolicy.orderElementalsLast(orders)
		end
		if not fits(orders) then
			return nil
		end
		local cost, bodies = measure(orders)
		local openingGate = request.OpeningDone ~= true
			and request.OpeningEnergyTarget ~= nil
			and request.Tactical ~= "Defend"
			and request.Tactical ~= "EmergencyClear"
			and request.Lethal ~= true
		local launchEnergy = if openingGate then math.max(request.OpeningEnergyTarget or 0, cost) else cost
		local missing = math.max(0, launchEnergy - request.Energy)
		local launching = missing <= 0
		local leader = byId[orders[1].UnitId]
		local siegeBodies, rangedBodies, meleeBodies = 0, 0, 0
		for _, order in orders do
			local profile = byId[order.UnitId]
			if profile ~= nil then
				local count = profile.SummonUnitCount
				if profile.AttackType == "Tower" then
					siegeBodies += count
				elseif SmartSummonPolicy.isSupportRanged(profile) then
					rangedBodies += count
				elseif profile.RangeType == "Melee" then
					meleeBodies += count
				end
			end
		end
		return {
			Kind = if launching then "Wave" else "Save",
			Orders = orders,
			NextIndex = 1,
			LeaderInstanceId = nil,
			LeaderUnitId = leaderId or (if leader ~= nil then leader.Id else nil),
			Purpose = "wave",
			TargetCost = cost,
			Deadline = if launching then nil else request.Now + math.min(saveCap(), missing * request.EnergyGetSec + 2),
			Id = request.NextPlanId or (math.floor(request.Now * 10) + 1),
			BodyCount = bodies,
			Launching = launching,
			LaunchReason = reason,
			Exception = exception,
			ReleaseTogether = false,
			Tactical = request.Tactical,
			FollowUp = follow,
			FollowUpAt = followAt,
			ReservedCost = reserved,
			PathStraight = true,
			SiegeBodies = siegeBodies,
			RangedBodies = rangedBodies,
			MeleeBodies = meleeBodies,
			FrontSiege = request.FrontSiege or 0,
			FrontRanged = (request.FrontRanged or 0) + (request.InboundRanged or 0),
			OpeningEnergyTarget = if openingGate then request.OpeningEnergyTarget else nil,
			LaunchEnergy = launchEnergy,
		}
	end
	local function repeatOrders(unit: UnitRoleProfile, copies: number): { PlanOrder }
		local orders: { PlanOrder } = {}
		for _ = 1, copies do
			table.insert(orders, { UnitId = unit.Id, Category = budgetCategory(unit.PrimaryRole), Delay = 0 })
		end
		return orders
	end
	local function maxCopies(unit: UnitRoleProfile): number
		local roomBodies = SmartSummonConfig.FocusBodyCap
		local roomAlive = SmartSummonConfig.MaxRedAliveUnits - request.AliveRedUnits
		local roomOrders = SmartSummonConfig.FocusOrderCap
		local byBody = math.floor(math.min(roomBodies, math.max(roomAlive, 0)) / math.max(unit.SummonUnitCount, 1))
		local byCost = math.floor(SmartSummonConfig.RedMaxEnergy / math.max(unit.ReqEnergy, 1))
		if byBody < 1 and unit.SummonUnitCount > SmartSummonConfig.FocusBodyCap and roomAlive >= unit.SummonUnitCount and unit.ReqEnergy <= SmartSummonConfig.RedMaxEnergy then
			return 1
		end
		return math.max(0, math.min(byBody, byCost, roomOrders))
	end
	local function grow(unit: UnitRoleProfile, minimum: number): { PlanOrder }?
		local cap = maxCopies(unit)
		if cap < 1 then
			return nil
		end
		local function ordersFor(copies: number): { PlanOrder }?
			if copies < 1 or not fits(repeatOrders(unit, copies)) then
				return nil
			end
			return repeatOrders(unit, copies)
		end
		local band: { PlanOrder }? = nil
		for copies = minimum, cap do
			local orders = ordersFor(copies)
			if orders ~= nil then
				local cost = planCost(orders, byId)
				if cost >= SmartSummonConfig.FocusEnergyMin and cost <= SmartSummonConfig.FocusEnergyMax then
					band = orders
					break
				end
			end
		end
		if band ~= nil then
			return band
		end
		for copies = cap, 1, -1 do
			local orders = ordersFor(copies)
			if orders ~= nil then
				return orders
			end
		end
		return nil
	end

	local siege: UnitRoleProfile? = nil
	local ranged: UnitRoleProfile? = nil
	local melee: UnitRoleProfile? = nil
	local supportCandidates: { UnitRoleProfile } = {}
	for _, unit in normals do
		if unit.AttackType == "Tower" and (siege == nil or unit.ReqEnergy < siege.ReqEnergy) then
			siege = unit
		end
		if unit.AttackType ~= "Tower" and unit.RangeType == "Ranged" and (ranged == nil or unit.Speed < ranged.Speed or (unit.Speed == ranged.Speed and unit.Id < ranged.Id)) then
			ranged = unit
		end
		if unit.AttackType ~= "Tower" and unit.RangeType == "Melee" and (melee == nil or unit.Speed > melee.Speed or (unit.Speed == melee.Speed and unit.Id < melee.Id)) then
			melee = unit
		end
		if SmartSummonPolicy.isSupportRanged(unit) then
			table.insert(supportCandidates, unit)
		end
	end
	local distance = request.TowerDistance or 0
	if distance <= 0 then
		distance = 80
	end
	local flyEnemies = request.FlyThreat == true or (request.BlueFlyDps or 0) > 0
	local groundEnemies = request.GroundThreat == true or (request.BlueGroundDps or 0) > 0
	local function supportAnswers(unit: UnitRoleProfile): boolean
		if flyEnemies and not groundEnemies then
			return unit.CanAttackFly
		end
		if flyEnemies and groundEnemies then
			return unit.CanAttackFly or unit.CanAttackGround
		end
		if groundEnemies then return unit.CanAttackGround end
		return unit.CanAttackUnits
	end
	local function supportScore(unit: UnitRoleProfile): number
		local score = unit.DPSPerEnergy
		local blueCount = request.BlueCount or 0
		local average = if blueCount > 0 then (request.BlueHp or 0) / blueCount else 0
		local splash = unit.ProjectileDamageRange > 0 or unit.DamageType == "Multi" or unit.DamageType == "TargetMulti"
		if blueCount >= 4 and average > 0 and average <= 100 and splash then
			score += 3
		elseif average >= 180 and not splash then
			score += 1
		end
		if flyEnemies and unit.CanAttackFly then
			score += 2
		end
		local eta = SmartSummonPolicy.travelTime(distance, unit.Range, unit.Speed)
		if eta < math.huge then
			score += math.clamp(8 / math.max(eta, 0.5), 0, 1.5)
		end
		return score
	end
	local support: UnitRoleProfile? = nil
	for _, unit in supportCandidates do
		if supportAnswers(unit) and (support == nil or supportScore(unit) > supportScore(support) or (supportScore(unit) == supportScore(support) and unit.Id < support.Id)) then
			support = unit
		end
	end
	local function supportNeed(frontSiege: number): number
		local pressure = (request.BlueCount or 0) >= 3 or (request.BlueHp or 0) >= 400 or flyEnemies
		if frontSiege <= 0 then
			return if pressure then SmartSummonConfig.PreferredRangedBodies else SmartSummonConfig.MinimumRangedBodies
		end
		local minimum = math.max(SmartSummonConfig.MinimumRangedBodies, math.ceil(frontSiege / SmartSummonConfig.SiegePerSupport))
		if not pressure then
			return minimum
		end
		local preferred = math.ceil(frontSiege * SmartSummonConfig.PreferredRangedBodies / SmartSummonConfig.OpeningSiegeBodies)
		return math.max(minimum, preferred)
	end
	local function withMix(plan: Plan?, reason: string?): Plan?
		if plan ~= nil then
			plan.MixReason = reason
		end
		return plan
	end
	local function scheduleArrival(orders: { PlanOrder }, siegeUnit: UnitRoleProfile, supportUnit: UnitRoleProfile): { PlanOrder }
		local siegeOrders: { PlanOrder } = {}
		local supportOrders: { PlanOrder } = {}
		local others: { PlanOrder } = {}
		for _, order in orders do
			local copy = { UnitId = order.UnitId, Category = order.Category, Delay = 0 }
			if order.UnitId == supportUnit.Id then
				table.insert(supportOrders, copy)
			elseif order.UnitId == siegeUnit.Id then
				table.insert(siegeOrders, copy)
			else
				table.insert(others, copy)
			end
		end
		if #siegeOrders == 0 or #supportOrders == 0 then
			return orders
		end
		local siegeEta = SmartSummonPolicy.travelTime(distance, siegeUnit.Range, siegeUnit.Speed)
		local supportEta = SmartSummonPolicy.travelTime(distance, supportUnit.Range, supportUnit.Speed)
		local supportLeads = supportEta > siegeEta
		local lead = if supportLeads then supportOrders else siegeOrders
		local trail = if supportLeads then siegeOrders else supportOrders
		local interval = IngameConstants.Summon.MinSpawnIntervalSeconds
		local spent = math.max(0, #lead - 1) * interval
		local wait = math.max(0, math.abs(supportEta - siegeEta) - spent)
		trail[1].Delay = wait
		local merged: { PlanOrder } = {}
		for _, order in lead do
			table.insert(merged, order)
		end
		for _, order in trail do
			table.insert(merged, order)
		end
		for _, order in others do
			table.insert(merged, order)
		end
		return merged
	end
	local function rangedReinforce(unit: UnitRoleProfile, bodies: number, mix: string): Plan?
		local wanted = math.max(1, math.ceil(bodies / math.max(unit.SummonUnitCount, 1)))
		wanted = math.min(wanted, math.max(maxCopies(unit), 0))
		local affordable = math.floor(request.Energy / math.max(unit.ReqEnergy, 1))
		local copies = math.min(wanted, affordable)
		if copies >= 1 then
			return withMix(make(repeatOrders(unit, copies), "ranged-reinforce", nil, unit.Id, nil, nil, nil), mix)
		end
		local one = repeatOrders(unit, 1)
		if fits(one) then
			return withMix(make(one, "ranged-reinforce", nil, unit.Id, nil, nil, nil), mix)
		end
		return nil
	end
	local frontSiege = request.FrontSiege or 0
	local frontSupport = (request.FrontRanged or 0) + (request.InboundRanged or 0)
	local reinforcing = request.OpeningDone == true and ((request.Tactical == "Push" and request.PushAlive == true) or (request.Tactical == "Engaged" and (request.EngagedAllies or 0) > 0))
	if reinforcing and not request.Lethal and support ~= nil and frontSupport < supportNeed(frontSiege) then
		local gap = supportNeed(frontSiege) - frontSupport
		local reinforced = rangedReinforce(support, gap, "support-short")
		if reinforced ~= nil then
			return reinforced
		end
	end

	if request.OpeningDone == true and request.Tactical == "Push" and request.PushAlive == true and siege ~= nil and not request.Lethal then
		local orders = repeatOrders(siege, 1)
		if fits(orders) then
			local mix = if #supportCandidates == 0 then "no-ranged-candidate" elseif support == nil then "no-ranged-answer" elseif (request.InboundRanged or 0) > 0 and (request.FrontRanged or 0) < supportNeed(frontSiege) then "support-inbound" else "support-sufficient"
			return withMix(make(orders, "push-reinforce", nil, siege.Id, nil, nil, nil), mix)
		end
	end

	if request.OpeningDone == true and request.Tactical == "Engaged" and (request.EngagedAllies or 0) > 0 and melee ~= nil and not elementalOnly then
		local copies = if request.Energy >= melee.ReqEnergy * 2 and maxCopies(melee) >= 2 then 2 else 1
		local orders = repeatOrders(melee, copies)
		if fits(orders) and planCost(orders, byId) <= request.Energy then
			return make(orders, "engaged-reinforce", nil, melee.Id, nil, nil, nil)
		end
	end

	local defendNow = request.Tactical == "Defend" or request.Lethal == true
	if defendNow then
		local urgent = request.Lethal == true or saveCap() < SmartSummonConfig.SaveDeadlineCap
		local function canAnswer(unit: UnitRoleProfile): boolean
			return SmartSummonPolicy.isDefenseCandidate(unit, request.FlyThreat == true, request.GroundThreat == true)
		end
		local answer: UnitRoleProfile? = nil
		local function consider(unit: UnitRoleProfile?)
			if urgent and unit ~= nil and (unit.ReqEnergy > request.Energy or maxCopies(unit) == 0) then
				return
			end
			if unit ~= nil and canAnswer(unit) and (answer == nil or unit.DPSPerEnergy > answer.DPSPerEnergy or (unit.DPSPerEnergy == answer.DPSPerEnergy and unit.ReqEnergy < answer.ReqEnergy)) then
				answer = unit
			end
		end
		for _, unit in normals do
			consider(unit)
		end
		for _, unit in elementals do
			consider(unit)
		end
		if answer == nil then
			return nil
		end
		if not urgent then
			local normalAnswer: UnitRoleProfile? = nil
			local elementalAnswer: UnitRoleProfile? = nil
			for _, unit in normals do
				if canAnswer(unit) and (normalAnswer == nil or unit.DPSPerEnergy > normalAnswer.DPSPerEnergy or (unit.DPSPerEnergy == normalAnswer.DPSPerEnergy and unit.ReqEnergy < normalAnswer.ReqEnergy)) then
					normalAnswer = unit
				end
			end
			for _, unit in elementals do
				if canAnswer(unit) and (elementalAnswer == nil or unit.DPSPerEnergy > elementalAnswer.DPSPerEnergy or (unit.DPSPerEnergy == elementalAnswer.DPSPerEnergy and unit.ReqEnergy < elementalAnswer.ReqEnergy)) then
					elementalAnswer = unit
				end
			end
			if normalAnswer ~= nil and elementalAnswer ~= nil then
				local mixed: { PlanOrder } = {}
				local chosenElemental = elementalAnswer
				local function canAdd(unit: UnitRoleProfile, reserveElemental: boolean): boolean
					local trial = table.clone(mixed)
					table.insert(trial, { UnitId = unit.Id, Category = budgetCategory(unit.PrimaryRole), Delay = 0 })
					if reserveElemental then
						table.insert(trial, { UnitId = chosenElemental.Id, Category = budgetCategory(chosenElemental.PrimaryRole), Delay = 0 })
					end
					if not fits(trial) then
						return false
					end
					return planCost(trial, byId) <= SmartSummonConfig.FocusEnergyMax
				end
				local guard = 0
				while guard < SmartSummonConfig.FocusOrderCap and canAdd(normalAnswer, true) do
					guard += 1
					table.insert(mixed, { UnitId = normalAnswer.Id, Category = budgetCategory(normalAnswer.PrimaryRole), Delay = 0 })
				end
				guard = 0
				while guard < SmartSummonConfig.FocusOrderCap and canAdd(chosenElemental, false) do
					guard += 1
					table.insert(mixed, { UnitId = chosenElemental.Id, Category = budgetCategory(chosenElemental.PrimaryRole), Delay = 0 })
				end
				local hasElemental = false
				for _, order in mixed do
					if order.UnitId == chosenElemental.Id then
						hasElemental = true
						break
					end
				end
				if hasElemental and normalAnswer ~= nil then
					local cost = planCost(mixed, byId)
					local reason = if cost < SmartSummonConfig.FocusEnergyMin then "defense-urgent" else nil
					return make(mixed, reason, nil, normalAnswer.Id, nil, nil, nil)
				end
			end
		end
		local minimum = if urgent then 1 else SmartSummonConfig.OpeningSiegeBodies
		local orders = grow(answer, minimum)
		if orders == nil then
			orders = grow(answer, 1)
		end
		if orders == nil then
			return nil
		end
		local cost = planCost(orders, byId)
		local reason = if urgent or cost < SmartSummonConfig.FocusEnergyMin then "defense-urgent" else nil
		if urgent and cost > request.Energy then
			local affordable = math.min(maxCopies(answer), math.floor(request.Energy / math.max(answer.ReqEnergy, 1)))
			if affordable >= 1 then
				orders = repeatOrders(answer, affordable)
				reason = "defense-urgent"
			end
		end
		return make(orders, reason, nil, answer.Id, nil, nil, nil)
	end

	if siege ~= nil and (request.Tactical == "Opening" or request.Tactical == "Push" or request.Tactical == "Regroup") then
		local minimum = SmartSummonConfig.OpeningSiegeBodies
		local cap = maxCopies(siege)
		if cap < 1 then
			return nil
		end
		local function siegeReason(unit: UnitRoleProfile, bodies: number, cost: number): string?
			if request.AliveRedUnits + unit.SummonUnitCount * minimum > SmartSummonConfig.MaxRedAliveUnits and bodies < minimum then
				return "alive-cap"
			end
			if bodies < minimum and unit.ReqEnergy * 2 > SmartSummonConfig.RedMaxEnergy then
				return "energy-cap"
			end
			if bodies < minimum then
				return "siege-cap"
			end
			if cost < SmartSummonConfig.FocusEnergyMin then
				return "focus-shrink"
			end
			return nil
		end
		local copies = math.min(cap, minimum)
		local orders = repeatOrders(siege, copies)
		while copies > 1 and not fits(orders) do
			copies -= 1
			orders = repeatOrders(siege, copies)
		end
		if not fits(orders) then
			return nil
		end
		local function rangedBodiesOf(list: { PlanOrder }): number
			local escort = support
			if escort == nil then
				return 0
			end
			local total = 0
			for _, order in list do
				if order.UnitId == escort.Id then
					total += escort.SummonUnitCount
				end
			end
			return total
		end
		local function addSupport(list: { PlanOrder }, bodies: number): { PlanOrder }
			local escort = support
			if escort == nil or bodies <= 0 then
				return list
			end
			local nextOrders = table.clone(list)
			local added = rangedBodiesOf(nextOrders)
			local guard = 0
			while added < bodies and guard < SmartSummonConfig.FocusOrderCap do
				guard += 1
				local trial = table.clone(nextOrders)
				table.insert(trial, { UnitId = escort.Id, Category = budgetCategory(escort.PrimaryRole), Delay = 0 })
				if not fits(trial) then
					break
				end
				nextOrders = trial
				added += escort.SummonUnitCount
			end
			return nextOrders
		end
		local mixReason: string? = nil
		if support ~= nil then
			local preferred = addSupport(orders, SmartSummonConfig.PreferredRangedBodies)
			local minimumSupport = addSupport(orders, SmartSummonConfig.MinimumRangedBodies)
			if rangedBodiesOf(preferred) >= SmartSummonConfig.PreferredRangedBodies then
				orders = preferred
				mixReason = "mixed"
			elseif rangedBodiesOf(minimumSupport) >= SmartSummonConfig.MinimumRangedBodies then
				orders = minimumSupport
				mixReason = "mixed"
			else
				mixReason = "opening-escort-unaffordable"
			end
			local siegeBodies = copies * siege.SummonUnitCount
			local supportBodies = rangedBodiesOf(orders)
			while copies < cap and planCost(orders, byId) < SmartSummonConfig.FocusEnergyMin and supportBodies > 0 and (copies + 1) * siege.SummonUnitCount <= supportBodies * SmartSummonConfig.SiegePerSupport do
				local more = table.clone(orders)
				table.insert(more, { UnitId = siege.Id, Category = budgetCategory(siege.PrimaryRole), Delay = 0 })
				if not fits(more) or planCost(more, byId) > SmartSummonConfig.FocusEnergyMax then
					break
				end
				copies += 1
				orders = more
				siegeBodies = copies * siege.SummonUnitCount
			end
			if supportBodies >= SmartSummonConfig.MinimumRangedBodies and planCost(orders, byId) < SmartSummonConfig.FocusEnergyMin and melee ~= nil and melee.Id ~= siege.Id and melee.Id ~= support.Id then
				local withMelee = table.clone(orders)
				table.insert(withMelee, { UnitId = melee.Id, Category = budgetCategory(melee.PrimaryRole), Delay = 0 })
				if fits(withMelee) and planCost(withMelee, byId) <= SmartSummonConfig.FocusEnergyMax then
					orders = withMelee
				end
			end
			orders = scheduleArrival(orders, siege, support)
		else
			if #supportCandidates > 0 then
				mixReason = "no-ranged-answer"
			end
			if melee ~= nil and melee.Id ~= siege.Id then
				while planCost(orders, byId) < SmartSummonConfig.FocusEnergyMin do
					local nextOrders = table.clone(orders)
					table.insert(nextOrders, { UnitId = melee.Id, Category = budgetCategory(melee.PrimaryRole), Delay = 0 })
					local nextCost = planCost(nextOrders, byId)
					if not fits(nextOrders) or nextCost > SmartSummonConfig.FocusEnergyMax then
						break
					end
					orders = nextOrders
				end
			end
			while copies < cap and planCost(orders, byId) < SmartSummonConfig.FocusEnergyMin do
				local more = repeatOrders(siege, copies + 1)
				if not fits(more) or planCost(more, byId) > SmartSummonConfig.FocusEnergyMax then
					break
				end
				copies += 1
				orders = more
			end
		end
		local cost, bodies = measure(orders)
		if support == nil and cost < SmartSummonConfig.FocusEnergyMin and copies < cap then
			local band = grow(siege, minimum)
			if band ~= nil then
				orders = band
				cost, bodies = measure(orders)
			end
		end
		local siegeBodiesNow = 0
		for _, order in orders do
			if order.UnitId == siege.Id then
				siegeBodiesNow += siege.SummonUnitCount
			end
		end
		local reason = siegeReason(siege, siegeBodiesNow, cost)
		if support ~= nil and (siegeBodiesNow < minimum or rangedBodiesOf(orders) < SmartSummonConfig.MinimumRangedBodies) then
			reason = "opening-escort-unaffordable"
		elseif mixReason == "no-ranged-answer" or reason == nil then
			reason = mixReason
		end
		return withMix(make(orders, reason, if reason == "opening-escort-unaffordable" or reason == "no-ranged-answer" then reason else nil, nil, nil, nil, nil), reason)
	end

	if not elementalOnly and ranged ~= nil and melee ~= nil and melee.Speed > ranged.Speed and (request.Tactical == "Opening" or request.Tactical == "Regroup") then
		local rangedOrders = grow(ranged, 2)
		local rangedBodies = 0
		if rangedOrders ~= nil then
			_, rangedBodies = measure(rangedOrders)
		end
		if rangedOrders ~= nil and rangedBodies >= 2 then
			local rangedCost = planCost(rangedOrders, byId)
			local rangedTravel = SmartSummonPolicy.travelTime(distance, ranged.Range, ranged.Speed)
			local meleeTravel = SmartSummonPolicy.travelTime(distance, melee.Range, melee.Speed)
			local followAt = request.Now + math.max(0, rangedTravel - meleeTravel - SmartSummonConfig.JoinLeadSeconds)
			local meleeOrders = repeatOrders(melee, 1)
			local meleeCost = planCost(meleeOrders, byId)
			local after = request.Energy - rangedCost
			local gainTime = math.max(0, meleeCost - after) * request.EnergyGetSec
			if gainTime <= math.max(0, followAt - request.Now) and fits(meleeOrders) then
				local follow = make(meleeOrders, "join-melee", nil, melee.Id, nil, nil, nil)
				local reason = if rangedCost < SmartSummonConfig.FocusEnergyMin then "focus-shrink" else nil
				return make(rangedOrders, reason, nil, ranged.Id, follow, followAt, meleeCost)
			end
		end
	end

	local filler = melee or ranged or (if elementalOnly then elementals[1] else nil)
	if filler == nil then
		return nil
	end
	local minimumBodies = if filler.SummonUnitCount > SmartSummonConfig.FocusBodyCap then 1 else SmartSummonConfig.OpeningSiegeBodies
	local orders = grow(filler, minimumBodies)
	if orders == nil then
		orders = grow(filler, 1)
	end
	if orders == nil then
		return nil
	end
	local cost, bodies = measure(orders)
	local neededCopies = math.max(1, math.ceil(SmartSummonConfig.OpeningSiegeBodies / math.max(filler.SummonUnitCount, 1)))
	local neededBodies = filler.SummonUnitCount * neededCopies
	local reason = nil
	if elementalOnly then
		reason = "elemental-only-roster"
	elseif filler.SummonUnitCount > SmartSummonConfig.FocusBodyCap then
		reason = "native-multi-spawn"
	elseif request.MatchRemaining ~= nil and request.MatchRemaining <= SmartSummonConfig.SaveDeadlineCap and cost < SmartSummonConfig.FocusEnergyMin then
		reason = "match-ending"
	elseif bodies < SmartSummonConfig.OpeningSiegeBodies and request.AliveRedUnits + neededBodies > SmartSummonConfig.MaxRedAliveUnits then
		reason = "alive-cap"
	elseif bodies < SmartSummonConfig.OpeningSiegeBodies and filler.ReqEnergy * neededCopies > SmartSummonConfig.RedMaxEnergy then
		reason = "energy-cap"
	elseif bodies >= SmartSummonConfig.FocusBodyCap and cost < SmartSummonConfig.FocusEnergyMin then
		reason = "body-cap"
	elseif cost < SmartSummonConfig.FocusEnergyMin then
		reason = "focus-shrink"
	end
	local exception = if reason == "native-multi-spawn" then "native-multi-spawn" else nil
	return make(orders, reason, exception, filler.Id, nil, nil, nil)
end

function SmartSummonPolicy.buildWavePlan(allowed: { UnitRoleProfile }, ability: number, request: WaveRequest): Plan?
	if request.Tactical ~= nil then
		return SmartSummonPolicy.buildTacticalPlan(allowed, ability, request)
	end
	if not SmartSummonConfig.getFeatures(ability).WaveBundle then
		return nil
	end
	local byId: { [number]: UnitRoleProfile } = {}
	local normals: { UnitRoleProfile } = {}
	local elementals: { UnitRoleProfile } = {}
	for _, unit in allowed do
		byId[unit.Id] = unit
		if SmartSummonConfig.isDefensiveElemental(unit.Id) then
			table.insert(elementals, unit)
		elseif unit.CanAttackUnits or unit.CanAttackTower then
			table.insert(normals, unit)
		end
	end
	local elementalOnly = #normals == 0 and #elementals > 0
	local pool = if elementalOnly then elementals else normals
	if #pool == 0 then
		return nil
	end

	local function finish(orders: { PlanOrder }, reason: string?, exception: string?): Plan
		local cost = planCost(orders, byId)
		local bodies = 0
		for _, order in orders do
			local profile = byId[order.UnitId]
			if profile ~= nil then
				bodies += profile.SummonUnitCount
			end
		end
		local missing = math.max(0, cost - request.Energy)
		local launching = missing <= 0
		local leader = byId[orders[1].UnitId]
		return {
			Kind = if launching then "Wave" else "Save",
			Orders = orders,
			NextIndex = 1,
			LeaderInstanceId = nil,
			LeaderUnitId = if leader ~= nil and leader.PrimaryRole == "Frontline" then leader.Id else nil,
			Purpose = "wave",
			TargetCost = cost,
			Deadline = if launching then nil else request.Now + math.min(SmartSummonConfig.SaveDeadlineCap, missing * request.EnergyGetSec + 2),
			Id = request.NextPlanId or (math.floor(request.Now * 10) + 1),
			BodyCount = bodies,
			Launching = launching,
			LaunchReason = reason,
			Exception = exception,
		}
	end

	local function single(unit: UnitRoleProfile, reason: string, exception: string?): Plan?
		if request.AliveRedUnits + unit.SummonUnitCount > SmartSummonConfig.MaxRedAliveUnits then
			return nil
		end
		if unit.ReqEnergy > SmartSummonConfig.RedMaxEnergy then
			return nil
		end
		local saveTime = math.max(0, unit.ReqEnergy - request.Energy) * request.EnergyGetSec
		if saveTime > SmartSummonConfig.SaveDeadlineCap then
			return nil
		end
		return finish({
			{ UnitId = unit.Id, Category = budgetCategory(unit.PrimaryRole), Delay = 0 },
		}, reason, exception)
	end

	if request.BlueTowerHpRatio <= SmartSummonConfig.WaveFinishTowerHpRatio and request.PushAlive == true then
		local siege: UnitRoleProfile? = nil
		local rangedAnswer = false
		for _, unit in pool do
			if unit.AttackType == "Tower" or unit.PrimaryRole == "Siege" then
				if siege == nil or unit.ReqEnergy < siege.ReqEnergy or (unit.ReqEnergy == siege.ReqEnergy and unit.Id < siege.Id) then
					siege = unit
				end
			end
			if SmartSummonPolicy.isSupportRanged(unit) and (request.FlyThreat ~= true or unit.CanAttackFly) then
				rangedAnswer = true
			end
		end
		local haveSupport = (request.FrontRanged or 0) + (request.InboundRanged or 0)
		local needSupport = math.max(SmartSummonConfig.MinimumRangedBodies, math.ceil(math.max(request.FrontSiege or 0, 1) / SmartSummonConfig.SiegePerSupport))
		if siege ~= nil and (not rangedAnswer or haveSupport >= needSupport) then
			local plan = single(siege, "tower-finish", if rangedAnswer then "support-sufficient" else "no-ranged-candidate")
			if plan ~= nil then
				return plan
			end
		end
	end

	local cheapest = pool[1]
	for _, unit in pool do
		if unit.ReqEnergy < cheapest.ReqEnergy or (unit.ReqEnergy == cheapest.ReqEnergy and unit.Id < cheapest.Id) then
			cheapest = unit
		end
	end
	local preferred = SmartSummonConfig.WaveBodyMin
	if request.Safe then
		if request.Energy >= cheapest.ReqEnergy * SmartSummonConfig.WaveBodyMax then
			preferred = SmartSummonConfig.WaveBodyMax
		elseif request.Energy >= cheapest.ReqEnergy * 3 then
			preferred = 3
		end
	end
	local reserve = reserveLimit(ability, pool)
	local attempts = 0
	local function pack(seedUnit: UnitRoleProfile, filler: UnitRoleProfile, target: number): { PlanOrder }?
		attempts += 1
		if attempts > SmartSummonConfig.WaveSearchLimit then
			return nil
		end
		local chosen: { UnitRoleProfile } = {}
		local bodies = 0
		local function add(unit: UnitRoleProfile): boolean
			local nextBodies = bodies + unit.SummonUnitCount
			if bodies > 0 and nextBodies > target then
				return false
			end
			if nextBodies > SmartSummonConfig.WaveBodyMax and #chosen > 0 then
				return false
			end
			table.insert(chosen, unit)
			bodies = nextBodies
			return true
		end
		if not add(seedUnit) then
			return nil
		end
		local guard = 0
		while bodies < target and guard < 8 do
			guard += 1
			if not add(filler) then
				break
			end
		end
		if bodies ~= target or bodies < SmartSummonConfig.WaveBodyMin or (bodies > SmartSummonConfig.WaveBodyMax and #chosen > 1) then
			return nil
		end
		local orders: { PlanOrder } = {}
		local previous: UnitRoleProfile? = nil
		local elapsed = 0
		for _, unit in chosen do
			local delay = orderDelay(previous, unit, ability, SmartSummonConfig.MaxFormationHorizon)
			if delay == nil then
				return nil
			end
			if previous ~= nil then
				delay = math.max(delay, SmartSummonConfig.WaveOrderGap)
				elapsed += delay
				if elapsed > SmartSummonConfig.WaveLaunchWindow then
					return nil
				end
			end
			table.insert(orders, { UnitId = unit.Id, Category = budgetCategory(unit.PrimaryRole), Delay = delay })
			previous = unit
		end
		local cost = planCost(orders, byId)
		if cost > SmartSummonConfig.RedMaxEnergy then
			return nil
		end
		if request.AliveRedUnits + bodies > SmartSummonConfig.MaxRedAliveUnits then
			return nil
		end
		local saveTime = math.max(0, cost - request.Energy) * request.EnergyGetSec
		if saveTime > SmartSummonConfig.SaveDeadlineCap then
			return nil
		end
		if cost + reserve > SmartSummonConfig.RedMaxEnergy and target > SmartSummonConfig.WaveBodyMin then
			return nil
		end
		return orders
	end

	local fronts: { UnitRoleProfile } = {}
	local dealers: { UnitRoleProfile } = {}
	for _, unit in pool do
		if unit.PrimaryRole == "Frontline" or unit.Tags.Frontline == true then
			table.insert(fronts, unit)
		else
			table.insert(dealers, unit)
		end
	end
	local lead = pickBest(fronts, function(unit)
		return unit.HPPerEnergy
	end)
	local dealer = pickBest(if #dealers > 0 then dealers else pool, function(unit)
		return unit.DPSPerEnergy
	end)
	local size = preferred
	while size >= SmartSummonConfig.WaveBodyMin do
		local orders: { PlanOrder }? = nil
		if not request.FrontlineAlive and lead ~= nil and dealer ~= nil then
			orders = pack(lead, dealer, size)
		end
		if orders == nil and dealer ~= nil then
			orders = pack(dealer, dealer, size)
		end
		if orders == nil then
			for _, unit in pool do
				if attempts > SmartSummonConfig.WaveSearchLimit then
					break
				end
				orders = pack(unit, unit, size)
				if orders ~= nil then
					break
				end
			end
		end
		if orders ~= nil then
			return finish(orders, if elementalOnly then "elemental-only-roster" else nil, nil)
		end
		size -= 1
	end

	for _, unit in pool do
		if unit.SummonUnitCount > SmartSummonConfig.WaveBodyMax and unit.ReqEnergy <= SmartSummonConfig.RedMaxEnergy then
			local plan = single(unit, "native-multi-spawn", "native-multi-spawn")
			if plan ~= nil then
				return plan
			end
		end
	end

	local function fits(unit: UnitRoleProfile, copies: number): boolean
		return request.AliveRedUnits + unit.SummonUnitCount * copies <= SmartSummonConfig.MaxRedAliveUnits
	end
	local soloReason: string? = nil
	if not fits(cheapest, 2) and fits(cheapest, 1) then
		soloReason = "alive-cap"
	elseif cheapest.ReqEnergy * 2 > SmartSummonConfig.RedMaxEnergy and cheapest.ReqEnergy <= SmartSummonConfig.RedMaxEnergy then
		soloReason = "energy-cap"
	elseif request.SaveExpired == true and fits(cheapest, 1) then
		soloReason = "save-expired"
	elseif elementalOnly and fits(cheapest, 1) then
		soloReason = "elemental-only-roster"
	end
	if soloReason ~= nil then
		return single(cheapest, soloReason, nil)
	end
	return nil
end

function SmartSummonPolicy.decide(input: DecideInput): Decision
	local profile = SmartSummonConfig.getProfile(input.Ability)
	local features = SmartSummonConfig.getFeatures(input.Ability)
	local seed = input.Seed
	local enteredAt = if input.State == "" then input.Now else input.StateEnteredAt
	if profile == nil then
		return makeDecision("Observe", enteredAt, "Wait", nil, "no-legal-candidate", nil, nil, false, seed, nil, input.LastDefendExitAt, input)
	end

	local advantage = input.AdvantageDamageRate or SmartSummonConfig.DefaultAdvantageDamageRate
	local lightDark = input.LightDarkDamageRate or SmartSummonConfig.DefaultLightDarkDamageRate
	local finalMinute = SmartSummonConfig.EnableFinalMinuteDefenseBias
		and input.Ability >= SmartSummonConfig.FinalMinuteMinAbility
		and input.MatchRemaining <= SmartSummonConfig.FinalMinuteSeconds
	local byId: { [number]: UnitRoleProfile } = {}
	for _, unit in input.Allowed do
		byId[unit.Id] = unit
	end

	local function blocked(unit: UnitRoleProfile, nowEnergy: number): string?
		if input.FailedUntil[unit.Id] ~= nil and input.Now < input.FailedUntil[unit.Id] then
			return "failed-retry"
		end
		if nowEnergy < unit.ReqEnergy then
			return "waiting-for-energy"
		end
		if input.AliveRedUnits + unit.SummonUnitCount > SmartSummonConfig.MaxRedAliveUnits then
			return "unit-cap"
		end
		return nil
	end

	local function choose(candidates: { UnitRoleProfile }, stateName: string, snapshot: Snapshot, emergency: boolean, plan: Plan?, uniform: boolean): (number?, number, string?)
		local legal: { UnitRoleProfile } = {}
		local sawCap = false
		local sawEnergy = false
		local sawRetry = false
		for _, unit in candidates do
			local block = blocked(unit, input.Energy)
			if block == nil then
				table.insert(legal, unit)
			elseif block == "unit-cap" then
				sawCap = true
			elseif block == "waiting-for-energy" then
				sawEnergy = true
			elseif block == "failed-retry" then
				sawRetry = true
			end
		end
		if #legal == 0 then
			if sawEnergy and not sawCap then
				return nil, seed, "waiting-for-energy"
			end
			if sawCap then
				return nil, seed, "unit-cap"
			end
			if sawRetry then
				return nil, seed, "failed-retry"
			end
			return nil, seed, "no-legal-candidate"
		end
		local decisionGap = if input.Ability >= SmartSummonConfig.WaveBundleMinAbility then 0 else SmartSummonConfig.MinSummonGap
		if decisionGap > 0 and not gapReady(input.Now, input.LastSummonAt, decisionGap) then
			return nil, seed, "min-gap"
		end
		local neededDelay = 0
		if plan ~= nil and plan.Orders[plan.NextIndex] ~= nil and plan.NextIndex > 1 then
			neededDelay = plan.Orders[plan.NextIndex].Delay
		end
		if neededDelay > SmartSummonConfig.FormationDelayMax then
			return nil, seed, "unreachable-followup"
		end
		if neededDelay > 0 and not gapReady(input.Now, input.LastSummonAt, neededDelay) then
			return nil, seed, "formation-gap"
		end

		local reserve = reserveLimit(input.Ability, input.Allowed)
		local threatPresent = snapshot.DefenseEnemyCount > 0 or snapshot.RedTowerAttackers > 0
		local scored: { { UnitId: number, Score: number } } = {}
		local followUps: { UnitRoleProfile } = {}
		if features.Lookahead and not uniform then
			for _, unit in legal do
				table.insert(followUps, unit)
			end
			table.sort(followUps, function(a, b)
				if a.DPSPerEnergy ~= b.DPSPerEnergy then
					return a.DPSPerEnergy > b.DPSPerEnergy
				end
				return a.Id < b.Id
			end)
		end
		for _, unit in legal do
			local relax = emergency or (not threatPresent and plan ~= nil and plan.Orders[plan.NextIndex] ~= nil and plan.Orders[plan.NextIndex].UnitId == unit.Id)
			local score = if uniform then 0 else scoreCandidate(unit, legal, snapshot, stateName, input.Ability, input.Energy, reserve, relax, input.RecentOrders, plan, emergency, advantage, lightDark, finalMinute)
			if features.Lookahead and not uniform then
				local compared = 0
				local bestFollow = -math.huge
				for _, follow in followUps do
					if (input.Ability >= 9 or follow.Id ~= unit.Id) and unit.ReqEnergy + follow.ReqEnergy <= SmartSummonConfig.RedMaxEnergy then
						local followScore = scoreCandidate(follow, legal, snapshot, stateName, input.Ability, math.max(0, input.Energy - unit.ReqEnergy), reserve, relax, input.RecentOrders, nil, emergency, advantage, lightDark, finalMinute)
						bestFollow = math.max(bestFollow, followScore)
						compared += 1
						local followLimit = if input.Ability >= 10 then 8 else 2
						if compared >= followLimit then
							break
						end
					end
				end
				if compared > 0 and bestFollow > -math.huge then
					score += 0.25 * bestFollow
				end
			end
			table.insert(scored, { UnitId = unit.Id, Score = score })
		end
		local selected, nextSeed = selectId(scored, seed, uniform, profile.ExploreChance)
		seed = nextSeed
		return selected, seed, if selected == nil then "no-legal-candidate" else nil
	end

	local observed = if input.HistoryReady and input.Observed ~= nil then input.Observed else nil
	local current = input.Live
	local interceptEnded = features.WaveBundle
		and input.OpeningAttackDone ~= true
		and observed ~= nil
		and observed.InterceptTowerId ~= 0
		and current.InterceptTowerId == 0
		and current.RedTowerAttackers == 0
		and current.BlueNearRed == 0
		and current.DefenseEnemyCount == 0
	if interceptEnded then
		observed = current
	end
	local emergency = false
	local generalDefense = false
	if observed ~= nil then
		local imminent = observed.DefenseEnemyCount > 0
			and observed.DefenseEnemyEta <= SmartSummonConfig.EmergencyEtaSeconds
			and observed.RedTowerHpRatio <= SmartSummonConfig.EmergencyTowerHpRatio
		emergency = observed.RedTowerAttackers > 0 or imminent
		local ratio = observed.DefenseEnemyPower / (observed.DefenseAllyPower + 1)
		generalDefense = features.CounterScore and observed.DefenseEnemyCount > 0 and ratio >= SmartSummonConfig.DefensePowerRatio
	end
	local defendNow = emergency or generalDefense

	local function holdState(nextState: string): boolean
		if emergency or nextState == input.State or input.State == "" or input.State == "Observe" then
			return false
		end
		return input.Now - input.StateEnteredAt < SmartSummonConfig.StateHoldSeconds
	end

	local activePlan = copyPlan(input.Plan)
	local cancelled: string? = nil
	if activePlan ~= nil and activePlan.LeaderInstanceId ~= nil and input.Live.RedInstanceIds[activePlan.LeaderInstanceId] ~= true then
		cancelled = "frontline-dead"
		activePlan = nil
	end
	if activePlan ~= nil and activePlan.Deadline ~= nil and input.Now > activePlan.Deadline then
		cancelled = cancelled or "save-expired"
		activePlan = nil
	end

	local function summon(stateName: string, candidates: { UnitRoleProfile }, snapshot: Snapshot, isEmergency: boolean, plan: Plan?, reason: string, advance: boolean, uniform: boolean): Decision
		local stateEntered = if input.State == stateName then input.StateEnteredAt else input.Now
		if holdState(stateName) and not isEmergency and cancelled == nil then
			stateName = input.State
			stateEntered = input.StateEnteredAt
		end
		local unitId, nextSeed, blockReason = choose(candidates, stateName, snapshot, isEmergency, plan, uniform)
		seed = nextSeed
		local clearSince = if defendNow then nil else input.ThreatClearSince
		if unitId == nil then
			return makeDecision(stateName, stateEntered, "Wait", nil, blockReason or reason, plan, cancelled, false, seed, clearSince, input.LastDefendExitAt, input)
		end
		return makeDecision(stateName, stateEntered, "Summon", unitId, reason, plan, cancelled, advance, seed, clearSince, input.LastDefendExitAt, input)
	end

	local function elementalReserved(unit: UnitRoleProfile, snapshot: Snapshot): boolean
		if not SmartSummonConfig.isDefensiveElemental(unit.Id) or input.ElementalReservations == nil then
			return false
		end
		local zone = if snapshot.RedTowerAttackers > 0 then "tower" else "defense"
		for _, reservation in input.ElementalReservations do
			if reservation.Expires > input.Now and reservation.Zone == zone then
				local grew = snapshot.DefenseEnemyCount > reservation.EnemyCount or snapshot.RedTowerAttackers > reservation.TowerAttackers
				if not grew then
					return true
				end
			end
		end
		return false
	end

	local function commitWave(snapshot: Snapshot, defendExitAt: number?): Decision
		local flyThreat, groundThreat = threatOf(snapshot)
		local unsafe = snapshot.DefenseEnemyCount > 0 or snapshot.RedTowerAttackers > 0
		if unsafe then
			local anyNormal = false
			local anyAnswer = false
			for _, unit in input.Allowed do
				if SmartSummonConfig.isDefensiveElemental(unit.Id) then
					if SmartSummonPolicy.isDefenseCandidate(unit, flyThreat, groundThreat) and not elementalReserved(unit, snapshot) then
						anyAnswer = true
					end
				else
					anyNormal = true
				end
			end
			if not anyNormal and not anyAnswer then
				return makeDecision("Observe", input.Now, "Wait", nil, "no-defense-answer", nil, cancelled, false, seed, nil, defendExitAt, input)
			end
		end
		local wavePlan = activePlan
		-- A defense that was affordable in time when planned may now lose the tower.
		if wavePlan ~= nil and wavePlan.Kind == "Save" and wavePlan.Tactical == "Defend" then
			local attackerDps = snapshot.AttackerFlyDps + snapshot.AttackerGroundDps
			local hold = if attackerDps > 0 then snapshot.RedTowerHp / attackerDps else math.huge
			local waitSeconds = math.max(0, (wavePlan.TargetCost or 0) - input.Energy) * input.EnergyGetSec
			if hold <= SmartSummonConfig.DefenseSafetyMargin + waitSeconds then
				wavePlan = nil
				activePlan = nil
				cancelled = "tower-cannot-wait"
			end
		end
		local held = wavePlan ~= nil
			and wavePlan.Purpose == "wave"
			and wavePlan.BodyCount ~= nil
			and wavePlan.Orders[wavePlan.NextIndex] ~= nil
			and cancelled ~= "save-expired"
		if held and wavePlan ~= nil and input.ElementalWindowOpen == false then
			local nextOrder = wavePlan.Orders[wavePlan.NextIndex]
			local releaseFly, releaseGround = threatOf(snapshot)
			local normalCanAnswer = false
			if nextOrder ~= nil and SmartSummonConfig.isDefensiveElemental(nextOrder.UnitId) then
				for _, unit in input.Allowed do
					if not SmartSummonConfig.isDefensiveElemental(unit.Id) and SmartSummonPolicy.isDefenseCandidate(unit, releaseFly, releaseGround) then
						normalCanAnswer = true
						break
					end
				end
			end
			if normalCanAnswer then
				held = false
				wavePlan = nil
				activePlan = nil
			end
		end
		if not held then
			local tactical, lethal = SmartSummonPolicy.tacticalState(snapshot, input.OpeningAttackDone == true)
			if not lethal and input.TacticalState ~= nil and input.TacticalState ~= "" and input.TacticalState ~= tactical then
				local entered = input.TacticalStateEntered or input.Now
				if input.Now - entered < SmartSummonConfig.TacticalStateHold then
					tactical = input.TacticalState
				end
			end
			local attackerDps = snapshot.AttackerFlyDps + snapshot.AttackerGroundDps
			local flyThreat, groundThreat = threatOf(snapshot)
			local waveAllowed: { UnitRoleProfile } = {}
			local suppressElementals = input.ElementalWindowOpen == false
			if suppressElementals then
				local normalCanAnswer = false
				for _, unit in input.Allowed do
					if not SmartSummonConfig.isDefensiveElemental(unit.Id) and SmartSummonPolicy.isDefenseCandidate(unit, flyThreat, groundThreat) then
						normalCanAnswer = true
						break
					end
				end
				suppressElementals = normalCanAnswer
			end
			for _, unit in input.Allowed do
				if suppressElementals and SmartSummonConfig.isDefensiveElemental(unit.Id) then
					continue
				end
				if not (SmartSummonConfig.isDefensiveElemental(unit.Id) and elementalReserved(unit, snapshot)) then
					table.insert(waveAllowed, unit)
				end
			end
			local built = SmartSummonPolicy.buildWavePlan(waveAllowed, input.Ability, {
				Now = input.Now,
				Energy = input.Energy,
				EnergyGetSec = input.EnergyGetSec,
				Safe = snapshot.DefenseEnemyCount == 0 and snapshot.RedTowerAttackers == 0 and snapshot.BlueNearRed == 0,
				FrontlineAlive = snapshot.RedFrontlineAlive,
				BlueTowerHpRatio = snapshot.BlueTowerHpRatio,
				AliveRedUnits = input.AliveRedUnits,
				NextPlanId = input.NextPlanId,
				SaveExpired = cancelled == "save-expired",
				Tactical = tactical,
				OpeningDone = input.OpeningAttackDone == true,
				Lethal = lethal,
				PushAlive = snapshot.RedNearBlue > 0 and snapshot.RedAttackingBlue,
				EngagedAllies = snapshot.EngagedAllies,
				TowerDistance = snapshot.TowerDistance,
				TowerHold = if attackerDps > 0 then snapshot.RedTowerHp / attackerDps else math.huge,
				MatchRemaining = input.MatchRemaining,
				FlyThreat = flyThreat,
				GroundThreat = groundThreat,
				FrontSiege = snapshot.FrontSiege,
				FrontRanged = snapshot.FrontRanged,
				InboundRanged = input.InboundRanged,
				BlueCount = snapshot.BlueCount,
				BlueHp = snapshot.BlueHp,
				BlueFlyDps = snapshot.BlueFlyDps,
				BlueGroundDps = snapshot.BlueGroundDps,
				OpeningEnergyTarget = if input.OpeningAttackDone == true then nil else input.OpeningEnergyTarget,
			})
			if cancelled == "save-expired" and (built == nil or built.Kind ~= "Wave") then
				return makeDecision("Observe", input.Now, "Wait", nil, "waiting-for-energy", nil, cancelled, false, seed, nil, defendExitAt, input)
			end
			wavePlan = built
		end
		if wavePlan == nil then
			local reason = if input.Energy < SmartSummonConfig.RedMaxEnergy then "waiting-for-energy" else "no-legal-candidate"
			return makeDecision("Observe", input.Now, "Wait", nil, reason, nil, cancelled, false, seed, nil, defendExitAt, input)
		end
		local launchEnergy = wavePlan.LaunchEnergy or wavePlan.TargetCost or 0
		if input.Energy < launchEnergy then
			local stateEntered = if input.State == "Save" then input.StateEnteredAt else input.Now
			return makeDecision("Save", stateEntered, "Wait", nil, "save", wavePlan, cancelled, false, seed, nil, defendExitAt, input)
		end
		wavePlan.Kind = "Wave"
		wavePlan.Launching = true
		local order = wavePlan.Orders[wavePlan.NextIndex]
		local nextProfile = if order ~= nil then byId[order.UnitId] else nil
		if order == nil or nextProfile == nil then
			return makeDecision("Observe", input.Now, "Wait", nil, "no-legal-candidate", nil, cancelled, false, seed, nil, defendExitAt, input)
		end
		if SmartSummonConfig.isDefensiveElemental(nextProfile.Id) and wavePlan.LaunchReason ~= "elemental-only-roster" and wavePlan.Exception ~= "native-multi-spawn" then
			if snapshot.DefenseEnemyCount == 0 and snapshot.RedTowerAttackers == 0 then
				return makeDecision("Observe", input.Now, "Wait", nil, "threat-cleared", nil, "threat-cleared", false, seed, nil, defendExitAt, input)
			end
		end
		local reason = wavePlan.LaunchReason or "wave"
		return summon("Wave", { nextProfile }, snapshot, false, wavePlan, reason, true, false)
	end

	local function commitEmergencyClear(snapshot: Snapshot): Decision
		local flyOnly = snapshot.EmergencyFly > 0 and snapshot.EmergencyGround == 0
		local groundOnly = snapshot.EmergencyGround > 0 and snapshot.EmergencyFly == 0
		local best: UnitRoleProfile? = nil
		local bestScore = -math.huge
		local blockedByEnergy = false
		local function answers(unit: UnitRoleProfile): boolean
			if SmartSummonConfig.isDefensiveElemental(unit.Id) or unit.AttackType == "Tower" or not unit.CanAttackUnits then
				return false
			end
			if flyOnly and not unit.CanAttackFly then
				return false
			end
			if groundOnly and not unit.CanAttackGround then
				return false
			end
			return true
		end
		local blockedBySlots = false
		for _, unit in input.Allowed do
			if not answers(unit) then
				continue
			end
			if unit.ReqEnergy > input.Energy then
				blockedByEnergy = true
				continue
			end
			if input.AliveRedUnits + unit.SummonUnitCount > SmartSummonConfig.MaxRedAliveUnits then
				blockedBySlots = true
				continue
			end
			local eta = SmartSummonPolicy.travelTime(SmartSummonConfig.EmergencyClearRadiusStuds, unit.Range, unit.Speed)
			local cycle = math.max(unit.AttackSpeed, 0.05)
			local first = math.max(0.2, eta + cycle)
			local hits = math.max(1, math.floor(3 / cycle))
			local damage = unit.Damage * hits
			local enemies = math.max(snapshot.EmergencyEnemies, 1)
			local average = snapshot.EmergencyEnemyHp / enemies
			local splash = unit.ProjectileDamageRange > 0 or unit.DamageType == "Multi" or unit.DamageType == "TargetMulti"
			if splash and snapshot.EmergencyEnemies >= 3 and average > 0 and average <= 120 then
				damage *= math.min(snapshot.EmergencyEnemies, 3)
			end
			local fragile = if eta > 1.5 and unit.Hp < snapshot.EmergencyEnemyDps * eta then 0.25 else 1
			local score = fragile * damage / first
			if best == nil or score > bestScore or (score == bestScore and unit.ReqEnergy < best.ReqEnergy) then
				best = unit
				bestScore = score
			end
		end
		local function clearPlan(unit: UnitRoleProfile?): Plan?
			if unit == nil then
				return nil
			end
			return {
				Kind = "Wave",
				Orders = { { UnitId = unit.Id, Category = budgetCategory(unit.PrimaryRole), Delay = 0 } },
				NextIndex = 1,
				LeaderInstanceId = nil,
				LeaderUnitId = unit.Id,
				Purpose = "wave",
				TargetCost = unit.ReqEnergy,
				Deadline = nil,
				Id = input.NextPlanId or (math.floor(input.Now * 10) + 1),
				BodyCount = unit.SummonUnitCount,
				Launching = true,
				LaunchReason = "emergency-clear",
				Exception = nil,
				ReleaseTogether = false,
				Tactical = "EmergencyClear",
				FollowUp = nil,
				FollowUpAt = nil,
				ReservedCost = nil,
				PathStraight = true,
				LaunchEnergy = unit.ReqEnergy,
				ClearTowerId = snapshot.EmergencyTowerId,
				ClearHpRatio = snapshot.EmergencyHpRatio,
				ClearGround = snapshot.EmergencyGround,
				ClearFly = snapshot.EmergencyFly,
			}
		end
		if best == nil then
			local reason = if blockedBySlots then "emergency-clear-slots" elseif blockedByEnergy then "emergency-clear-energy" else "emergency-clear-no-answer"
			return makeDecision("EmergencyClear", input.Now, "Wait", nil, reason, nil, "emergency", false, seed, nil, input.LastDefendExitAt, input)
		end
		return makeDecision("EmergencyClear", input.Now, "Summon", best.Id, "emergency-clear", clearPlan(best), "emergency", true, seed, nil, input.LastDefendExitAt, input)
	end

	if features.WaveBundle and (input.EmergencyClearActive == true or input.Live.EmergencyClear) then
		cancelled = "emergency"
		activePlan = nil
		local decision = commitEmergencyClear(input.Live)
		decision.PlanCancelled = cancelled
		return decision
	end

	local function commitIntercept(snapshot: Snapshot): Decision?
		local best: UnitRoleProfile? = nil
		local bestScore = -math.huge
		local sawAnswer = false
		local blockedBySlots = false
		for _, unit in input.Allowed do
			if not SmartSummonPolicy.canIntercept(unit, snapshot.InterceptFly) then
				continue
			end
			if input.FailedUntil[unit.Id] ~= nil and input.Now < input.FailedUntil[unit.Id] then
				continue
			end
			sawAnswer = true
			if unit.ReqEnergy > input.Energy then
				continue
			end
			if input.AliveRedUnits + unit.SummonUnitCount > SmartSummonConfig.MaxRedAliveUnits then
				blockedBySlots = true
				continue
			end
			local cycle = math.max(unit.AttackSpeed, 0.05)
			local first = SmartSummonPolicy.travelTime(snapshot.InterceptDistance, unit.Range, unit.Speed) + cycle
			local hits = math.max(1, math.floor(3 / cycle))
			local share = math.min(1, unit.Damage * unit.SummonUnitCount * hits / math.max(snapshot.InterceptAttackerHp, 1))
			local score = share / first
			local better = best == nil
				or unit.ReqEnergy < best.ReqEnergy
				or (unit.ReqEnergy == best.ReqEnergy and (score > bestScore or (score == bestScore and unit.Id < best.Id)))
			if better then
				best = unit
				bestScore = score
			end
		end
		if not sawAnswer then
			return nil
		end
		local stateEntered = if input.State == "Intercept" then input.StateEnteredAt else input.Now
		if best == nil then
			local reason = if blockedBySlots then "intercept-slots" else "intercept-energy"
			return makeDecision("Intercept", stateEntered, "Wait", nil, reason, nil, "intercept", false, seed, nil, input.LastDefendExitAt, input)
		end
		local plan: Plan = {
			Kind = "Wave",
			Orders = { { UnitId = best.Id, Category = budgetCategory(best.PrimaryRole), Delay = 0 } },
			NextIndex = 1,
			LeaderInstanceId = nil,
			LeaderUnitId = best.Id,
			Purpose = "wave",
			TargetCost = best.ReqEnergy,
			Deadline = nil,
			Id = input.NextPlanId or (math.floor(input.Now * 10) + 1),
			BodyCount = best.SummonUnitCount,
			Launching = true,
			LaunchReason = "intercept",
			Exception = nil,
			ReleaseTogether = false,
			Tactical = "Intercept",
			FollowUp = nil,
			FollowUpAt = nil,
			ReservedCost = nil,
			PathStraight = true,
			LaunchEnergy = best.ReqEnergy,
			ClearTowerId = snapshot.InterceptTowerId,
			InterceptAttackerId = snapshot.InterceptAttackerId,
		}
		return makeDecision("Intercept", stateEntered, "Summon", best.Id, "intercept", plan, "intercept", true, seed, nil, input.LastDefendExitAt, input)
	end

	if features.WaveBundle and input.OpeningAttackDone ~= true and input.Live.InterceptTowerId ~= 0 then
		local live = input.Live
		if live.InterceptCovered or input.InterceptCovered == true then
			local _, lethal = SmartSummonPolicy.tacticalState(live, false)
			if not lethal and math.max(live.BlueNearRed, live.DefenseEnemyCount) <= 1 then
				local stateEntered = if input.State == "Intercept" then input.StateEnteredAt else input.Now
				return makeDecision("Intercept", stateEntered, "Wait", nil, "intercept-covered", activePlan, cancelled, false, seed, nil, input.LastDefendExitAt, input)
			end
		else
			local decision = commitIntercept(live)
			if decision ~= nil then
				return decision
			end
		end
	end

	if not input.HistoryReady then
		if features.WaveBundle then
			local live = input.Live
			local liveLethal = live.RedTowerAttackers > 0
				or (live.DefenseEnemyCount > 0 and live.DefenseEnemyEta <= SmartSummonConfig.EmergencyEtaSeconds and live.RedTowerHpRatio <= SmartSummonConfig.EmergencyTowerHpRatio)
			if liveLethal and activePlan ~= nil and activePlan.Tactical ~= "Defend" then
				cancelled = cancelled or "emergency"
				activePlan = nil
			end
			local decision = commitWave(input.Live, input.LastDefendExitAt)
			decision.PlanCancelled = cancelled or decision.PlanCancelled
			return decision
		end
		local openingPlan = activePlan or SmartSummonPolicy.buildPlan(input.Allowed, input.Ability, "BuildPush", nil)
		if features.UniformLegal then
			return summon("Observe", input.Allowed, input.Live, false, nil, "opening", false, true)
		end
		local pool = input.Allowed
		if openingPlan ~= nil and openingPlan.Orders[openingPlan.NextIndex] ~= nil then
			local nextProfile = byId[openingPlan.Orders[openingPlan.NextIndex].UnitId]
			if nextProfile ~= nil then
				pool = { nextProfile }
			end
		end
		return summon("BuildPush", pool, input.Live, false, openingPlan, "opening", openingPlan ~= nil, false)
	end

	local view = observed :: Snapshot
	if defendNow then
		local flyThreat, groundThreat = threatOf(view)
		local defenders: { UnitRoleProfile } = {}
		for _, unit in input.Allowed do
			if SmartSummonPolicy.isDefenseCandidate(unit, flyThreat, groundThreat) and not elementalReserved(unit, view) then
				table.insert(defenders, unit)
			end
		end
		if #defenders == 0 then
			cancelled = cancelled or "no-defense-answer"
			if features.WaveBundle then
				return makeDecision("Observe", input.Now, "Wait", nil, "no-defense-answer", nil, cancelled, false, seed, nil, input.LastDefendExitAt, input)
			end
		elseif features.WaveBundle then
			if activePlan ~= nil and activePlan.Tactical ~= "Defend" then
				cancelled = cancelled or "emergency"
				activePlan = nil
			end
			local decision = commitWave(view, input.LastDefendExitAt)
			decision.PlanCancelled = cancelled or decision.PlanCancelled
			return decision
		else
			if activePlan ~= nil and activePlan.Kind ~= "Defend" then
				cancelled = cancelled or "emergency"
				activePlan = nil
			end
			local decision = summon("Defend", defenders, view, emergency, nil, "defend", false, features.UniformLegal)
			if decision.Action == "Summon" or decision.Reason == "waiting-for-energy" or decision.Reason == "min-gap" or decision.Reason == "unit-cap" or decision.Reason == "failed-retry" then
				decision.PlanCancelled = cancelled
				return decision
			end
		end
	elseif input.State == "Defend" then
		local clearSince = input.ThreatClearSince or input.Now
		if input.Now - clearSince < SmartSummonConfig.DefendClearSeconds then
			return makeDecision("Defend", input.StateEnteredAt, "Wait", nil, "defend-clear", activePlan, cancelled, false, seed, clearSince, input.LastDefendExitAt, input)
		end
		input = table.clone(input)
		input.LastDefendExitAt = input.Now
	end

	local defendExit = input.LastDefendExitAt
	local frontRatio = if view.RedFrontlineMaxHp > 0 then view.RedFrontlineHp / view.RedFrontlineMaxHp else 0
	local canCounter = features.CounterPush
		and view.DefenseEnemyCount == 0
		and view.RedTowerAttackers == 0
		and view.RedFrontlineAlive
		and frontRatio >= SmartSummonConfig.FrontlineHpRatio
		and defendExit ~= nil
		and input.Now - defendExit <= SmartSummonConfig.CounterPushWindow
	if cancelled == "frontline-dead" or (not view.RedFrontlineAlive and view.RedRearCount > 0 and features.PreferFrontline) then
		local recoverPlan = SmartSummonPolicy.buildPlan(input.Allowed, input.Ability, "Recover", nil)
		if recoverPlan ~= nil then
			local nextProfile = byId[recoverPlan.Orders[1].UnitId]
			if features.WaveBundle then
				-- Ability 10 uses the tactical focus planner instead of a one-body refill.
			else
				local decision = summon("Recover", if nextProfile ~= nil then { nextProfile } else input.Allowed, view, false, recoverPlan, "recover", true, false)
				decision.PlanCancelled = cancelled
				return decision
			end
		end
	end
	if canCounter then
		local counterPlan = activePlan
		if counterPlan == nil or counterPlan.Kind ~= "CounterPush" then
			counterPlan = SmartSummonPolicy.buildPlan(input.Allowed, input.Ability, "CounterPush", nil)
		end
		if counterPlan ~= nil and not features.WaveBundle then
			local nextProfile = byId[counterPlan.Orders[counterPlan.NextIndex].UnitId]
			if nextProfile ~= nil and nextProfile.PrimaryRole ~= "Frontline" then
				return summon("CounterPush", { nextProfile }, view, false, counterPlan, "counter-push", true, false)
			end
		end
	end

	if features.WaveBundle then
		return commitWave(view, defendExit)
	end

	local pushPlan = activePlan
	if pushPlan == nil or pushPlan.NextIndex > #pushPlan.Orders then
		pushPlan = SmartSummonPolicy.buildPlan(input.Allowed, input.Ability, "BuildPush", nil)
	end
	if pushPlan ~= nil and pushPlan.Orders[pushPlan.NextIndex] ~= nil then
		local nextProfile = byId[pushPlan.Orders[pushPlan.NextIndex].UnitId]
		if nextProfile ~= nil then
			local remainingCost = 0
			for index = pushPlan.NextIndex, #pushPlan.Orders do
				local profile = byId[pushPlan.Orders[index].UnitId]
				if profile ~= nil then
					remainingCost += profile.ReqEnergy
				end
			end
			local missing = math.max(0, remainingCost - input.Energy)
			local comboAllowed = features.ComboSave and #pushPlan.Orders >= 2 and planCost(pushPlan.Orders, byId) <= SmartSummonConfig.RedMaxEnergy
			if missing > 0 and input.Energy >= SmartSummonConfig.RedMaxEnergy then
				return makeDecision("Observe", input.Now, "Wait", nil, "plan-impossible", nil, "plan-impossible", false, seed, nil, defendExit, input)
			end
			if missing > 0 and cancelled == "save-expired" then
				return makeDecision("Observe", input.Now, "Wait", nil, "waiting-for-energy", nil, cancelled, false, seed, nil, defendExit, input)
			end
			if missing > 0 and comboAllowed and input.Energy < SmartSummonConfig.RedMaxEnergy then
				if pushPlan.Kind ~= "Save" or pushPlan.TargetCost == nil then
					pushPlan.TargetCost = remainingCost
				end
				pushPlan = withSave(pushPlan, input.Energy, input.Now, input.EnergyGetSec, "combo")
				local stateEntered = if input.State == "Save" then input.StateEnteredAt else input.Now
				return makeDecision("Save", stateEntered, "Wait", nil, "save", pushPlan, cancelled, false, seed, nil, defendExit, input)
			end
			local decision = summon("BuildPush", if features.UniformLegal then input.Allowed else { nextProfile }, view, false, pushPlan, "build", not features.UniformLegal, features.UniformLegal)
			decision.PlanCancelled = cancelled
			if decision.Reason == "unreachable-followup" then
				local shortened = copyPlan(pushPlan)
				if shortened ~= nil then
					while #shortened.Orders >= shortened.NextIndex do
						table.remove(shortened.Orders)
					end
				end
				decision.Plan = if shortened ~= nil and #shortened.Orders >= shortened.NextIndex then shortened else nil
				decision.PlanCancelled = "unreachable-followup"
			end
			return decision
		end
	end

	if input.Energy < SmartSummonConfig.RedMaxEnergy then
		return makeDecision("Observe", if input.State == "Observe" then input.StateEnteredAt else input.Now, "Wait", nil, "waiting-for-energy", nil, cancelled, false, seed, nil, defendExit, input)
	end
	return makeDecision("Observe", if input.State == "Observe" then input.StateEnteredAt else input.Now, "Wait", nil, "no-legal-candidate", nil, cancelled, false, seed, nil, defendExit, input)
end

return SmartSummonPolicy
