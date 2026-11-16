--!strict
--[[
	TargetingService
	역할: 시야(AggroRadius) 기반 타겟 탐색·고정(Lock)을 담당합니다.

	규칙:
	  - 잠금이 없으면 0.1초 주기로 시야 내 최단 적을 탐색
	  - 소환/착지 직후와 타겟 소실 시에만 주기를 기다리지 않고 즉시 1회 탐색
	  - 이동 경로를 가로막는 적 유닛은 시야 주기와 무관하게 즉시 잠금
	  - 타겟은 사망 / 시야 이탈 / Stunned 전까지 유지 (Flipping 방지)
	  - Stunned 시 타겟 리셋
	  - Collision 은 시야 안 비Base 원거리 적을 우선하고, 이동 중 그 대상이 생기면 바꿉니다.

	AttackType:
	  - All: 모두 가능
	  - Ground: Fly / IsAirborne 제외
	  - Tower: Base, Fix. 적 타워가 없으면 보스
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Enums = require(Shared:WaitForChild("Enums"))
local UnitData = require(Data:WaitForChild("UnitData"))
local BossGradeData = require(Data:WaitForChild("BossGradeData"))
local BossRules = require(Util:WaitForChild("BossRules"))
local CombatBalance = require(Util:WaitForChild("CombatBalance"))

local Services = ServerScriptService:WaitForChild("Services")
local RaidFocusService = require(Services:WaitForChild("RaidFocusService"))

export type TargetCandidate = {
	UnitId: number,
	Position: Vector3,
	Distance: number,
	MoveType: Enums.MoveType,
	TeamType: Enums.TeamType,
	IsAirborne: boolean?,
	IsBoss: boolean?,
}

-- 타겟팅 틱에 필요한 최소 유닛 스냅샷 (UnitManager 순환 참조 방지)
export type TargetingUnit = {
	Id: number,
	UnitType: number,
	Position: Vector3,
	TeamType: Enums.TeamType?,
	MoveType: Enums.MoveType?,
	State: Enums.UnitState,
	TargetId: number?,
	IsAirborne: boolean?,
	Health: number,
	OwnerUserId: number?,
	-- 타워 Cylinder 등. 어그로는 중심거리가 아닌 표면 거리 기준.
	CollisionRadius: number?,
	IsLanded: boolean?,
	BossElementImmune: boolean?,
	BossGradeId: number?,
}

local TargetingService = {}

-- 기본 시야 스캔 주기 (고정)
local SIGHT_INTERVAL = 0.1
-- 잠금 유지는 시야보다 약간 넓게. 밀침으로 잠깐 벗어나도 타겟을 잃지 않습니다.
local LOCK_KEEP_RADIUS_SCALE = 1.2
local SPATIAL_CELL_SIZE = 20

local lockedTargets: { [number]: number } = {}
-- 레인 끝에서 AggroRadius 밖 타워를 향해 이동할 때 유지하는 목표물 잠금
local objectiveTargets: { [number]: number } = {}
local sightAccumulators: { [number]: number } = {}

-- Spatial hash: cellKey -> { unitId, ... } (매 틱 재구축, 인스턴스 접근 없음)
local spatialGrid: { [string]: { number } } = {}
local unitIndex: { [number]: TargetingUnit } = {}
local maxTargetRadius = 0

local function targetRadius(unit: TargetingUnit): number
	return BossRules.targetRadius(unit.CollisionRadius or 0, unit.BossGradeId ~= nil)
end

function TargetingService.init()
	table.clear(lockedTargets)
	table.clear(objectiveTargets)
	table.clear(sightAccumulators)
	table.clear(spatialGrid)
	table.clear(unitIndex)
end

function TargetingService.reset()
	TargetingService.init()
end

function TargetingService.isHostile(attackerTeamType: Enums.TeamType, targetTeamType: Enums.TeamType): boolean
	return attackerTeamType ~= targetTeamType
end

local function isStructure(moveType: Enums.MoveType): boolean
	return moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix
end

-- 적 Base/Fix 가 살아 있으면 타워 공격 유닛은 보스 대신 그 구조물을 봅니다.
function TargetingService.towerMayTargetBoss(attackerTeam: Enums.TeamType): boolean
	local sawUnit = false
	for _, candidate in unitIndex do
		if candidate.Health <= 0 or candidate.State == Enums.UnitState.Dead or candidate.TeamType == nil then
			continue
		end
		sawUnit = true
		if candidate.TeamType ~= attackerTeam and isStructure(candidate.MoveType or Enums.MoveType.Walk) then
			return false
		end
	end
	return sawUnit
end

function TargetingService.canTarget(
	attackType: Enums.AttackType,
	candidate: TargetCandidate,
	attackerTeam: Enums.TeamType?
): boolean
	if attackType == Enums.AttackType.All then
		return true
	end

	if attackType == Enums.AttackType.Tower then
		if isStructure(candidate.MoveType) then
			return true
		end
		return candidate.IsBoss == true
			and attackerTeam ~= nil
			and TargetingService.towerMayTargetBoss(attackerTeam)
	end

	if CombatBalance.isAirUnit(candidate.MoveType, candidate.IsAirborne == true) then
		return false
	end

	return true
end

local function attackTypeFor(unit: TargetingUnit, sheetAttackType: Enums.AttackType): Enums.AttackType
	if unit.BossElementImmune == true then
		return BossRules.attackType(sheetAttackType) :: Enums.AttackType
	end

	return sheetAttackType
end

local function distanceSquaredXZ(a: Vector3, b: Vector3): number
	local dx = a.X - b.X
	local dz = a.Z - b.Z
	return dx * dx + dz * dz
end

-- 타워 등 CollisionRadius 를 반영한 표면까지 거리 (XZ).
local function surfaceDistanceXZ(from: Vector3, to: Vector3, collisionRadius: number?): number
	local centerDist = math.sqrt(distanceSquaredXZ(from, to))
	local radius = collisionRadius or 0
	return math.max(0, centerDist - radius)
end

local function cellKey(x: number, z: number): string
	return `{math.floor(x / SPATIAL_CELL_SIZE)}_{math.floor(z / SPATIAL_CELL_SIZE)}`
end

local function rebuildSpatialGrid(units: { TargetingUnit })
	maxTargetRadius = 0
	table.clear(spatialGrid)
	table.clear(unitIndex)

	for _, unit in units do
		if unit.Health <= 0 or unit.State == Enums.UnitState.Dead then
			continue
		end

		maxTargetRadius = math.max(maxTargetRadius, targetRadius(unit))
		unitIndex[unit.Id] = unit
		local key = cellKey(unit.Position.X, unit.Position.Z)
		local bucket = spatialGrid[key]
		if bucket == nil then
			bucket = {}
			spatialGrid[key] = bucket
		end
		table.insert(bucket, unit.Id)
	end
end

function TargetingService.getLockedTargetId(attackerId: number): number?
	return lockedTargets[attackerId]
end

function TargetingService.clearTarget(attackerId: number)
	lockedTargets[attackerId] = nil
	objectiveTargets[attackerId] = nil
	sightAccumulators[attackerId] = nil
end

-- 타겟만 해제하고 다음 틱에 즉시 재탐색하도록 시야 주기를 준비합니다.
function TargetingService.releaseLockForRescan(attackerId: number)
	lockedTargets[attackerId] = nil
	objectiveTargets[attackerId] = nil
	sightAccumulators[attackerId] = SIGHT_INTERVAL
end

local isAliveEnemy: (TargetingUnit, TargetingUnit, Enums.AttackType) -> boolean

-- 즉시 시야 내 최단 적을 잠금. 레인 끝(Node_B1)에서 MainTower 즉시 포착용.
function TargetingService.acquireNearestNow(unit: TargetingUnit, aggroRadius: number): number?
	local nearestId = TargetingService.findNearestInSight(unit, aggroRadius)
	if nearestId ~= nil then
		lockedTargets[unit.Id] = nearestId
		objectiveTargets[unit.Id] = nil
		unit.TargetId = nearestId
		sightAccumulators[unit.Id] = 0
		return nearestId
	end

	lockedTargets[unit.Id] = nil
	objectiveTargets[unit.Id] = nil
	unit.TargetId = nil
	return nil
end

-- 경로를 가로막는 유닛을 즉시 잠금. 아군이거나 AttackType 불가면 false.
function TargetingService.tryAcquireTarget(unit: TargetingUnit, targetId: number): boolean
	local stats = UnitData.getUnit(unit.UnitType)
	if stats == nil then
		return false
	end

	local candidate = unitIndex[targetId]
	if candidate == nil or not isAliveEnemy(unit, candidate, attackTypeFor(unit, stats.AttackType)) then
		return false
	end

	lockedTargets[unit.Id] = targetId
	objectiveTargets[unit.Id] = nil
	unit.TargetId = targetId
	sightAccumulators[unit.Id] = 0
	return true
end

-- 레인 마지막 Node에서 더 이동할 Node가 없을 때 가장 가까운 적 타워를 목표로 지정합니다.
-- 타워 공격 유닛은 적 타워가 없으면 가장 가까운 보스를 목표로 합니다.
-- 일반 이동 중에는 AggroRadius 규칙을 유지하고, 경로 끝에서만 목표물 탐색 범위를 제한하지 않습니다.
function TargetingService.acquireNearestObjectiveNow(unit: TargetingUnit): number?
	local stats = UnitData.getUnit(unit.UnitType)
	if stats == nil then
		return nil
	end

	local nearestId: number? = nil
	local nearestSurfaceDistance = math.huge
	local attackType = attackTypeFor(unit, stats.AttackType)
	local bossFallback = attackType == Enums.AttackType.Tower
		and unit.TeamType ~= nil
		and TargetingService.towerMayTargetBoss(unit.TeamType)

	for candidateId, candidate in unitIndex do
		local moveType = candidate.MoveType or Enums.MoveType.Walk
		local structure = isStructure(moveType)
		local boss = candidate.BossGradeId ~= nil and candidate.BossGradeId > 0
		if not structure and not (bossFallback and boss) then
			continue
		end

		if not isAliveEnemy(unit, candidate, attackType) then
			continue
		end

		local surfaceDistance =
			surfaceDistanceXZ(unit.Position, candidate.Position, targetRadius(candidate))
		if surfaceDistance < nearestSurfaceDistance then
			nearestSurfaceDistance = surfaceDistance
			nearestId = candidateId
		end
	end

	if nearestId ~= nil then
		lockedTargets[unit.Id] = nearestId
		objectiveTargets[unit.Id] = nearestId
		unit.TargetId = nearestId
		sightAccumulators[unit.Id] = 0
		return nearestId
	end

	lockedTargets[unit.Id] = nil
	objectiveTargets[unit.Id] = nil
	unit.TargetId = nil
	return nil
end

function TargetingService.clearTargetIfStunned(attackerId: number, state: Enums.UnitState)
	if state == Enums.UnitState.Stunned then
		TargetingService.clearTarget(attackerId)
	end
end

function TargetingService.onUnitRemoved(unitId: number)
	TargetingService.clearTarget(unitId)

	-- 이 유닛을 타겟으로 잡고 있던 공격자는 다음 틱에 즉시 재탐색
	for attackerId, targetId in lockedTargets do
		if targetId == unitId then
			TargetingService.releaseLockForRescan(attackerId)
		end
	end
end

isAliveEnemy = function(
	attacker: TargetingUnit,
	candidate: TargetingUnit,
	attackType: Enums.AttackType
): boolean
	if candidate.Id == attacker.Id then
		return false
	end

	if candidate.Health <= 0 or candidate.State == Enums.UnitState.Dead then
		return false
	end

	local attackerTeamRaw = attacker.TeamType
	if attackerTeamRaw == nil then
		return false
	end
	local attackerTeam: Enums.TeamType = attackerTeamRaw :: Enums.TeamType

	local candidateTeamRaw = candidate.TeamType
	if candidateTeamRaw == nil then
		return false
	end
	local candidateTeam: Enums.TeamType = candidateTeamRaw :: Enums.TeamType

	if not TargetingService.isHostile(attackerTeam, candidateTeam) then
		return false
	end
	if not RaidFocusService.allowsTarget(attacker.Id, candidate.OwnerUserId) then
		return false
	end

	local moveType: Enums.MoveType = candidate.MoveType or Enums.MoveType.Walk
	local probe: TargetCandidate = {
		UnitId = candidate.Id,
		Position = candidate.Position,
		Distance = 0,
		MoveType = moveType,
		TeamType = candidateTeam,
		IsAirborne = candidate.IsAirborne,
		IsBoss = candidate.BossGradeId ~= nil and candidate.BossGradeId > 0,
	}

	return TargetingService.canTarget(attackType, probe, attackerTeam)
end

-- 시야(AggroRadius) 내 가장 가까운 적 Id. 없으면 nil.
-- Collision 은 그 범위의 비Base 원거리 적을 우선합니다. 동률은 기존처럼 나중에 본 대상을 고릅니다.
local function attackerMoveType(attacker: TargetingUnit): Enums.MoveType?
	if attacker.MoveType ~= nil then
		return attacker.MoveType
	end
	local stats = UnitData.getUnit(attacker.UnitType)
	if stats == nil then
		return nil
	end
	return stats.MoveType
end

local function candidateRangeType(candidate: TargetingUnit): Enums.RangeType?
	local stats = UnitData.getUnit(candidate.UnitType)
	if stats == nil then
		return nil
	end
	return stats.RangeType
end

local function scanSight(attacker: TargetingUnit, aggroRadius: number, priorityOnly: boolean): (number?, number)
	local stats = UnitData.getUnit(attacker.UnitType)
	if stats == nil then
		return nil, aggroRadius
	end

	local attackType: Enums.AttackType = attackTypeFor(attacker, stats.AttackType)
	local bestId: number? = nil
	local bestSurfaceDist = aggroRadius

	local cellRadius = math.ceil((aggroRadius + maxTargetRadius) / SPATIAL_CELL_SIZE) + 1
	local originCX = math.floor(attacker.Position.X / SPATIAL_CELL_SIZE)
	local originCZ = math.floor(attacker.Position.Z / SPATIAL_CELL_SIZE)

	for cx = originCX - cellRadius, originCX + cellRadius do
		for cz = originCZ - cellRadius, originCZ + cellRadius do
			local bucket = spatialGrid[`{cx}_{cz}`]
			if bucket == nil then
				continue
			end

			for _, candidateId in bucket do
				local candidate = unitIndex[candidateId]
				if candidate == nil or not isAliveEnemy(attacker, candidate, attackType) then
					continue
				end

				local moveType: Enums.MoveType = candidate.MoveType or Enums.MoveType.Walk
				if priorityOnly and not CombatBalance.isCollisionPriorityTarget(moveType, candidateRangeType(candidate)) then
					continue
				end

				local surfaceDist = surfaceDistanceXZ(attacker.Position, candidate.Position, targetRadius(candidate))
				if surfaceDist <= bestSurfaceDist then
					bestSurfaceDist = surfaceDist
					bestId = candidateId
				end
			end
		end
	end

	return bestId, bestSurfaceDist
end

function TargetingService.findNearestInSight(attacker: TargetingUnit, aggroRadius: number): number?
	local nearestAny = scanSight(attacker, aggroRadius, false)
	local nearestPriority = if attackerMoveType(attacker) == Enums.MoveType.Collision
		then scanSight(attacker, aggroRadius, true)
		else nil
	return CombatBalance.preferPriorityId(attackerMoveType(attacker), nearestPriority, nearestAny)
end

local function isTargetStillValid(attacker: TargetingUnit, targetId: number, aggroRadius: number): boolean
	local target = unitIndex[targetId]
	if target == nil then
		return false
	end

	local stats = UnitData.getUnit(attacker.UnitType)
	if stats == nil then
		return false
	end

	if not isAliveEnemy(attacker, target, attackTypeFor(attacker, stats.AttackType)) then
		return false
	end

	return surfaceDistanceXZ(attacker.Position, target.Position, targetRadius(target))
		<= aggroRadius * LOCK_KEEP_RADIUS_SCALE
end

-- 유닛별 타겟 잠금 갱신. TargetId 필드를 동기화해 반환용으로 units 테이블을 직접 수정합니다.
function TargetingService.tick(units: { TargetingUnit }, deltaTime: number)
	rebuildSpatialGrid(units)

	for _, unit in units do
		if unit.Health <= 0 or unit.State == Enums.UnitState.Dead then
			TargetingService.clearTarget(unit.Id)
			unit.TargetId = nil
			continue
		end

		if unit.IsLanded == false then
			continue
		end

		if unit.State == Enums.UnitState.Stunned then
			TargetingService.clearTarget(unit.Id)
			unit.TargetId = nil
			continue
		end

		if unit.TeamType == nil then
			continue
		end

		local stats = UnitData.getUnit(unit.UnitType)
		if stats == nil then
			continue
		end

		local grade = if unit.BossGradeId ~= nil then BossGradeData.get(unit.BossGradeId) else nil
		local aggroRadius = if unit.BossElementImmune == true
			then BossRules.aggroRadius(stats.AggroRadius, if grade ~= nil then grade.AggroRadius else 0)
			else stats.AggroRadius
		local lockedId: number? = lockedTargets[unit.Id]
		local objectiveId = objectiveTargets[unit.Id]

		-- 레인 끝에서 지정한 원거리 타워를 추적하는 중에도 시야 스캔은 계속합니다.
		-- AggroRadius 안에 적이 들어오면 원거리 목표보다 해당 적을 우선합니다.
		if objectiveId ~= nil and lockedId == objectiveId then
			local nearestInSight = TargetingService.findNearestInSight(unit, aggroRadius)
			if nearestInSight ~= nil then
				objectiveTargets[unit.Id] = nil
				lockedTargets[unit.Id] = nearestInSight
				unit.TargetId = nearestInSight
				sightAccumulators[unit.Id] = 0
				continue
			end

			local objective = unitIndex[objectiveId]
			if objective ~= nil and isAliveEnemy(unit, objective, attackTypeFor(unit, stats.AttackType)) then
				unit.TargetId = objectiveId
				continue
			end

			lockedTargets[unit.Id] = nil
			objectiveTargets[unit.Id] = nil
			unit.TargetId = nil
			lockedId = nil
		end

		-- 잠금 유지: 유효하면 재탐색하지 않음 (Flipping 방지)
		-- Collision 만, 우선이 아닌 대상을 추적 중일 때 시야 안 원거리 적으로 한 번 바꿉니다.
		if lockedId ~= nil then
			if isTargetStillValid(unit, lockedId, aggroRadius) then
				local moveType = attackerMoveType(unit)
				if moveType == Enums.MoveType.Collision then
					local locked = unitIndex[lockedId]
					local lockedMove = if locked ~= nil then locked.MoveType or Enums.MoveType.Walk else nil
					local lockedRange = if locked ~= nil then candidateRangeType(locked) else nil
					local currentIsPriority = CombatBalance.isCollisionPriorityTarget(lockedMove, lockedRange)
					local priorityId = if currentIsPriority then nil else scanSight(unit, aggroRadius, true)
					local nextId = CombatBalance.nextCollisionTarget(lockedId, currentIsPriority, true, priorityId)
					if nextId ~= nil and nextId ~= lockedId then
						lockedTargets[unit.Id] = nextId
						objectiveTargets[unit.Id] = nil
						unit.TargetId = nextId
						continue
					end
				end
				unit.TargetId = lockedId
				continue
			end

			-- 타겟 소실/무효: 잠금 해제 후 즉시 재탐색 (시야 주기 대기 없음)
			lockedTargets[unit.Id] = nil
			sightAccumulators[unit.Id] = 0

			local nearestId = TargetingService.findNearestInSight(unit, aggroRadius)
			if nearestId ~= nil then
				lockedTargets[unit.Id] = nearestId
				unit.TargetId = nearestId
			else
				unit.TargetId = nil
			end
			continue
		end

		-- 소환/착지 후 첫 탐색은 즉시, 이후 이동 중에는 0.1초 주기로 탐색합니다.
		local accumulator = sightAccumulators[unit.Id]
		if accumulator == nil then
			accumulator = SIGHT_INTERVAL
		else
			accumulator += deltaTime
		end
		if accumulator < SIGHT_INTERVAL then
			sightAccumulators[unit.Id] = accumulator
			unit.TargetId = nil
			continue
		end

		sightAccumulators[unit.Id] = accumulator - SIGHT_INTERVAL

		local nearestId = TargetingService.findNearestInSight(unit, aggroRadius)
		if nearestId ~= nil then
			lockedTargets[unit.Id] = nearestId
			unit.TargetId = nearestId
		else
			unit.TargetId = nil
		end
	end
end

-- 하위 호환: 사거리 내 후보 필터 (Combat AOE 등에서 사용)
function TargetingService.findTargetsInRange(
	unitPosition: Vector3,
	unitTypeId: number,
	attackerTeamType: Enums.TeamType,
	candidates: { TargetCandidate }
): { TargetCandidate }
	local unitStats = UnitData.getUnit(unitTypeId)
	if unitStats == nil then
		return {}
	end

	local results: { TargetCandidate } = {}
	local range = unitStats.Range
	local rangeSq = range * range

	for _, candidate in candidates do
		if not TargetingService.isHostile(attackerTeamType, candidate.TeamType) then
			continue
		end

		local distSq = if candidate.Distance > 0
			then candidate.Distance * candidate.Distance
			else distanceSquaredXZ(unitPosition, candidate.Position)

		if distSq > rangeSq then
			continue
		end

		if not TargetingService.canTarget(unitStats.AttackType, candidate, attackerTeamType) then
			continue
		end

		local enriched = table.clone(candidate)
		enriched.Distance = math.sqrt(distSq)
		table.insert(results, enriched)
	end

	table.sort(results, function(a, b)
		return a.Distance < b.Distance
	end)

	return results
end

function TargetingService.selectPrimaryTarget(
	unitPosition: Vector3,
	unitTypeId: number,
	attackerTeamType: Enums.TeamType,
	candidates: { TargetCandidate }
): TargetCandidate?
	local inRange = TargetingService.findTargetsInRange(unitPosition, unitTypeId, attackerTeamType, candidates)
	return inRange[1]
end

function TargetingService.getSightInterval(): number
	return SIGHT_INTERVAL
end

return TargetingService
