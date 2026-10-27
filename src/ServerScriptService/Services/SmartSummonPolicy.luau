--!strict
--[[
	SmartSummonPolicy
	스냅샷과 시드만으로 에너지, 역할, 상태, 후보 점수를 계산합니다.
	Roblox Instance와 플레이어 손패는 읽지 않습니다.
]]

local SmartSummonConfig = require(script.Parent:WaitForChild("SmartSummonConfig"))
local ElementRules = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("ElementRules"))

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
	now: number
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

function SmartSummonPolicy.buildWavePlan(allowed: { UnitRoleProfile }, ability: number, request: WaveRequest): Plan?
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

	if request.BlueTowerHpRatio <= SmartSummonConfig.WaveFinishTowerHpRatio then
		local siege: UnitRoleProfile? = nil
		for _, unit in pool do
			if unit.AttackType == "Tower" or unit.PrimaryRole == "Siege" then
				if siege == nil or unit.ReqEnergy < siege.ReqEnergy or (unit.ReqEnergy == siege.ReqEnergy and unit.Id < siege.Id) then
					siege = unit
				end
			end
		end
		if siege ~= nil then
			local plan = single(siege, "tower-finish", nil)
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
		if not gapReady(input.Now, input.LastSummonAt, SmartSummonConfig.MinSummonGap) then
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
		local held = wavePlan ~= nil
			and wavePlan.Purpose == "wave"
			and wavePlan.BodyCount ~= nil
			and wavePlan.Orders[wavePlan.NextIndex] ~= nil
			and cancelled ~= "save-expired"
		if not held then
			local built = SmartSummonPolicy.buildWavePlan(input.Allowed, input.Ability, {
				Now = input.Now,
				Energy = input.Energy,
				EnergyGetSec = input.EnergyGetSec,
				Safe = snapshot.DefenseEnemyCount == 0 and snapshot.RedTowerAttackers == 0,
				FrontlineAlive = snapshot.RedFrontlineAlive,
				BlueTowerHpRatio = snapshot.BlueTowerHpRatio,
				AliveRedUnits = input.AliveRedUnits,
				NextPlanId = input.NextPlanId,
				SaveExpired = cancelled == "save-expired",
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
		if wavePlan.Kind == "Save" and input.Energy < (wavePlan.TargetCost or 0) then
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

	if not input.HistoryReady then
		if features.WaveBundle then
			return commitWave(input.Live, input.LastDefendExitAt)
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
				local front: UnitRoleProfile? = nil
				for _, unit in input.Allowed do
					if unit.PrimaryRole == "Frontline" and not SmartSummonConfig.isDefensiveElemental(unit.Id) then
						if front == nil or unit.HPPerEnergy > front.HPPerEnergy then
							front = unit
						end
					end
				end
				if front ~= nil then
					recoverPlan = {
						Kind = "Wave",
						Orders = { { UnitId = front.Id, Category = budgetCategory(front.PrimaryRole), Delay = 0 } },
						NextIndex = 1,
						LeaderInstanceId = nil,
						LeaderUnitId = front.Id,
						Purpose = "frontline-refill",
						TargetCost = front.ReqEnergy,
						Deadline = nil,
						Id = input.NextPlanId,
						BodyCount = front.SummonUnitCount,
						Launching = true,
						LaunchReason = "frontline-refill",
						Exception = nil,
					}
					nextProfile = front
					local decision = summon("Recover", { front }, view, false, recoverPlan, "frontline-refill", true, false)
					decision.PlanCancelled = cancelled
					return decision
				end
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
		elseif features.WaveBundle then
			local follow: UnitRoleProfile? = nil
			for _, unit in input.Allowed do
				if not SmartSummonConfig.isDefensiveElemental(unit.Id) and unit.PrimaryRole ~= "Frontline" and unit.CanAttackUnits then
					if follow == nil or unit.DPSPerEnergy > follow.DPSPerEnergy or (unit.DPSPerEnergy == follow.DPSPerEnergy and unit.Id < follow.Id) then
						follow = unit
					end
				end
			end
			if follow ~= nil then
				local counterWave: Plan = {
					Kind = "Wave",
					Orders = { { UnitId = follow.Id, Category = budgetCategory(follow.PrimaryRole), Delay = 0 } },
					NextIndex = 1,
					LeaderInstanceId = nil,
					LeaderUnitId = nil,
					Purpose = "counter-push",
					TargetCost = follow.ReqEnergy,
					Deadline = nil,
					Id = input.NextPlanId,
					BodyCount = follow.SummonUnitCount,
					Launching = true,
					LaunchReason = "counter-push",
					Exception = nil,
				}
				return summon("CounterPush", { follow }, view, false, counterWave, "counter-push", true, false)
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
