--!strict
--[[
	CombatService
	역할: 전투 시뮬레이션 루프 (타겟팅 · 이동 · 밀침 · 공격 · 투사체).

	Heartbeat 한 틱:
	  1. TargetingService.tick — 시야 잠금 유지 / 0.1초 주기 탐색
	  2. 유닛별 stepUnit
	       - 사거리 안이면 제자리 공격 (밀려도 Attacking 유지)
	       - 사거리 밖이면 타겟/슬롯/Node 로 이동
	       - 접촉 밀침: 같은 팀 항상, 다른 팀은 Scale 큰 쪽만. 좌·우 우선
	  3. 모델 위치 동기화

	최적화:
	  - 서버 투사체는 물리 인스턴스 없이 순수 수학으로 갱신
	  - 클라이언트는 RemoteEvent 로 시각 연출만 수행
	  - .Touched / BodyMover 미사용
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Enums = require(Shared:WaitForChild("Enums"))
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local UnitData = require(Data:WaitForChild("UnitData"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))
local StatUtil = require(Util:WaitForChild("StatUtil"))
local AuraPowerUtil = require(Util:WaitForChild("AuraPowerUtil"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local MovementService = require(Services:WaitForChild("MovementService"))
local TargetingService = require(Services:WaitForChild("TargetingService"))
local UnitModelService = require(Services:WaitForChild("UnitModelService"))

type Projectile = {
	Id: string,
	OwnerId: number,
	OwnerTeam: Enums.TeamType,
	OwnerUnitType: number,
	TargetId: number?,
	Position: Vector3,
	Goal: Vector3,
	Speed: number,
	Damage: number,
	DamageType: Enums.DamageType,
	SplashRange: number,
	AttackType: Enums.AttackType,
	ProjectileID: string,
}

local CombatService = {}

local HIT_EPSILON = 1.0
-- 타워 Cylinder 바깥에서 멈추는 여유 (스터드)
local COLLISION_STANDOFF = 0.5

local isEnabled = false
local heartbeatConnection: RBXScriptConnection? = nil
local projectiles: { Projectile } = {}
local nextProjectileId = 0
local projectileVisualRemote: RemoteEvent? = nil
local worldVfxRemote: RemoteEvent? = nil
local isRemovalCallbackRegistered = false

local function getCombatRemotesFolder(): Folder
	local existingFolder = ReplicatedStorage:FindFirstChild("CombatRemotes")
	if existingFolder ~= nil then
		assert(existingFolder:IsA("Folder"), "CombatRemotes must be a Folder")
		return existingFolder
	end

	local folder = Instance.new("Folder")
	folder.Name = "CombatRemotes"
	folder.Parent = ReplicatedStorage
	return folder
end

local function ensureNamedRemote(name: string): RemoteEvent
	local folder = getCombatRemotesFolder()
	local existing = folder:FindFirstChild(name)
	if existing ~= nil then
		assert(existing:IsA("RemoteEvent"), `{name} must be a RemoteEvent`)
		return existing
	end

	local remote = Instance.new("RemoteEvent")
	remote.Name = name
	remote.Parent = folder
	return remote
end

local function ensureRemotes(): RemoteEvent
	local cached = projectileVisualRemote
	if cached ~= nil then
		if worldVfxRemote == nil then
			worldVfxRemote = ensureNamedRemote("WorldVFX")
		end
		return cached
	end

	local remote = ensureNamedRemote("ProjectileVisual")
	projectileVisualRemote = remote
	worldVfxRemote = ensureNamedRemote("WorldVFX")
	return remote
end

local function getUnitModelScale(unitType: number): number
	local modelStats = UnitModelData.getModel(unitType)
	if modelStats == nil then
		return 1
	end
	return math.max(0.25, modelStats.Scale)
end

local function isTowerMoveType(moveType: Enums.MoveType?): boolean
	return moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix
end

function CombatService.playWorldEffect(effectId: string, position: Vector3, scale: number)
	ensureRemotes()
	local remote = worldVfxRemote
	if remote == nil then
		return
	end

	remote:FireAllClients({
		Action = "Play",
		EffectId = effectId,
		Position = position,
		Scale = scale,
	})
end

local function distanceSquaredXZ(a: Vector3, b: Vector3): number
	local dx = a.X - b.X
	local dz = a.Z - b.Z
	return dx * dx + dz * dz
end

local function distanceXZ(a: Vector3, b: Vector3): number
	return math.sqrt(distanceSquaredXZ(a, b))
end

-- 중심 거리가 아니라 충돌체 표면까지의 거리로 사거리를 판정합니다.
-- MainTower r=4, Range=3 → 중심거리 7 이내면 공격 가능 (실린더 밖 4.5 에서 정지).
-- 타겟이 이동 중이어도 공격 스윙 중에 캔슬되지 않도록 leeway 버퍼를 지원합니다.
local ATTACK_FOLLOW_THROUGH_LEEWAY = 3.5

local function isInAttackRange(
	attackerPos: Vector3,
	target: UnitManager.SpawnedUnit,
	range: number,
	leeway: number?
): boolean
	local centerDist = distanceXZ(attackerPos, target.Position)
	local surfaceDist = centerDist - target.CollisionRadius
	return surfaceDist <= (range + (leeway or 0))
end

-- 이동 후 충돌체 안으로 들어갔으면 바깥으로 밀어냅니다.
local function clampOutsideCollision(position: Vector3, target: UnitManager.SpawnedUnit): Vector3
	local stopAt = target.CollisionRadius + COLLISION_STANDOFF
	if stopAt <= COLLISION_STANDOFF then
		return position
	end

	local dx = position.X - target.Position.X
	local dz = position.Z - target.Position.Z
	local dist = math.sqrt(dx * dx + dz * dz)
	if dist >= stopAt then
		return position
	end

	if dist < 1e-4 then
		return Vector3.new(target.Position.X + stopAt, position.Y, target.Position.Z)
	end

	local scale = stopAt / dist
	return Vector3.new(target.Position.X + dx * scale, position.Y, target.Position.Z + dz * scale)
end

local function clampInsideAttackRange(
	position: Vector3,
	target: UnitManager.SpawnedUnit,
	range: number
): Vector3
	local maxCenter = target.CollisionRadius + range
	local dx = position.X - target.Position.X
	local dz = position.Z - target.Position.Z
	local dist = math.sqrt(dx * dx + dz * dz)
	if dist <= maxCenter or dist < 1e-4 then
		return position
	end

	local scale = maxCenter / dist
	return Vector3.new(target.Position.X + dx * scale, position.Y, target.Position.Z + dz * scale)
end

function CombatService.init()
	ensureRemotes()
	table.clear(projectiles)
	nextProjectileId = 0
	TargetingService.init()

	if isRemovalCallbackRegistered then
		return
	end
	isRemovalCallbackRegistered = true

	UnitManager.onUnitRemoved(function(unit)
		TargetingService.onUnitRemoved(unit.Id)
		MovementService.clearUnitPath(unit.Id)
		MovementService.releaseTargetAttackSlots(unit.Id)

		-- 이 유닛을 공격 중이던 유닛은 즉시 공격 중단 후 가장 가까운 Node로 복귀
		for _, attacker in UnitManager.AliveUnits do
			if attacker.TargetId == unit.Id then
				attacker.TargetId = nil
				attacker.AttackElapsed = 0
				attacker.DamageAppliedThisSwing = false
				MovementService.releaseAttackSlot(attacker.Id)
				TargetingService.releaseLockForRescan(attacker.Id)
				if attacker.TeamType ~= nil then
					MovementService.retargetNearestNode(attacker.Id, attacker.TeamType, attacker.Position)
				end
				if attacker.State == Enums.UnitState.Attacking then
					UnitManager.setState(attacker, Enums.UnitState.Moving)
				end
			end
		end

		-- 타워(Base/Fix) 폭발은 InGameService 가 타워 오브젝트 위치에서 재생합니다.
		if not isTowerMoveType(unit.MoveType) then
			CombatService.playWorldEffect(
				IngameConstants.VFX.UnitDestroy,
				unit.Position,
				getUnitModelScale(unit.UnitType)
			)
		end
	end)
end

function CombatService.setEnabled(enabled: boolean)
	isEnabled = enabled
	if enabled then
		UnitManager.setStateUpdatesFrozen(false)
	end
	if not enabled then
		table.clear(projectiles)
	end
end

-- 매치 종료: 모든 유닛 공격/이동 중단 후 Idle 고정 (이후 Combat tick 없음)
function CombatService.freezeAllUnitsIdle()
	isEnabled = false
	UnitManager.setStateUpdatesFrozen(true)
	table.clear(projectiles)

	for _, unit in UnitManager.AliveUnits do
		unit.TargetId = nil
		unit.AttackElapsed = 0
		unit.DamageAppliedThisSwing = false
		TargetingService.clearTarget(unit.Id)
		MovementService.clearUnitPath(unit.Id)
		if unit.State ~= Enums.UnitState.Dead then
			UnitManager.forceState(unit, Enums.UnitState.Idle)
		end
	end
end

function CombatService.calculateDamage(baseDamage: number, _defense: number?): number
	return baseDamage
end

function CombatService.applyDamage(unitId: number, damage: number, currentHealth: number): (number, boolean)
	local newHealth = math.max(0, currentHealth - damage)
	local isDead = newHealth <= 0
	return newHealth, isDead
end

function CombatService.getUnitMaxHealth(unitType: number, level: number?): number?
	local resolvedLevel = level or Constants.Unit.DefaultLevel
	local levelStats = StatUtil.getUnitStats(unitType, resolvedLevel)
	if levelStats ~= nil then
		return levelStats.Hp
	end

	local unitStats = UnitData.getUnit(unitType)
	if unitStats == nil then
		return nil
	end

	return unitStats.Hp
end

function CombatService.getUnitDamage(unitType: number, level: number?): number?
	local resolvedLevel = level or Constants.Unit.DefaultLevel
	local levelStats = StatUtil.getUnitStats(unitType, resolvedLevel)
	if levelStats ~= nil then
		return levelStats.Damage
	end

	local unitStats = UnitData.getUnit(unitType)
	if unitStats == nil then
		return nil
	end

	return unitStats.Damage
end

local function dealDamageToUnit(target: UnitManager.SpawnedUnit, amount: number, attackerId: number)
	local rawDamage = CombatService.calculateDamage(amount, nil)
	local applied = AuraPowerUtil.applyDamageReduction(rawDamage, target.DamageReduction)
	local newHealth, isDead = CombatService.applyDamage(target.Id, applied, target.Health)
	target.Health = newHealth
	UnitManager.syncModelHealth(target)

	if isDead then
		UnitManager.setState(target, Enums.UnitState.Dead)
		UnitManager.RemoveUnit(target.Id)
	end
end

local function collectHostileInRadius(
	center: Vector3,
	radius: number,
	attackerTeam: Enums.TeamType,
	attackType: Enums.AttackType,
	results: { UnitManager.SpawnedUnit }
)
	local radiusSq = radius * radius
	table.clear(results)

	for _, unit in UnitManager.AliveUnits do
		if unit.TeamType == nil or unit.Health <= 0 or unit.State == Enums.UnitState.Dead then
			continue
		end

		if not TargetingService.isHostile(attackerTeam, unit.TeamType) then
			continue
		end

	local moveType: Enums.MoveType = if unit.MoveType ~= nil then unit.MoveType else Enums.MoveType.Walk
	if
		not TargetingService.canTarget(attackType, {
			UnitId = unit.Id,
			Position = unit.Position,
			Distance = 0,
			MoveType = moveType,
			TeamType = unit.TeamType,
			IsAirborne = unit.IsAirborne,
		})
	then
			continue
		end

		if distanceSquaredXZ(center, unit.Position) <= radiusSq then
			table.insert(results, unit)
		end
	end
end

local splashBuffer: { UnitManager.SpawnedUnit } = {}

local function applyMeleeDamage(attacker: UnitManager.SpawnedUnit, stats: UnitData.UnitStats, primaryTarget: UnitManager.SpawnedUnit)
	if attacker.TeamType == nil then
		return
	end

	if stats.DamageType == Enums.DamageType.Multi then
		collectHostileInRadius(attacker.Position, stats.Range, attacker.TeamType, stats.AttackType, splashBuffer)
		for _, victim in splashBuffer do
			dealDamageToUnit(victim, attacker.Damage, attacker.Id)
		end
	else
		dealDamageToUnit(primaryTarget, attacker.Damage, attacker.Id)
	end
end

local function fireProjectile(attacker: UnitManager.SpawnedUnit, stats: UnitData.UnitStats, target: UnitManager.SpawnedUnit)
	if attacker.TeamType == nil then
		return
	end

	local modelStats = UnitModelData.getModel(attacker.UnitType)
	local projectileIdName = if modelStats ~= nil and modelStats.ProjectileID ~= nil
		then modelStats.ProjectileID
		else "Arrow"

	nextProjectileId += 1
	local projectileId = `proj_{nextProjectileId}`

	local goal = target.Position + Vector3.new(0, 2, 0)
	local origin = UnitModelService.getProjectileOrigin(
		attacker.Model,
		attacker.Position + Vector3.new(0, 2, 0),
		goal
	)
	if attacker.Model ~= nil then
		UnitModelService.kickHandToolRecoil(attacker.Model)
	end

	local projectile: Projectile = {
		Id = projectileId,
		OwnerId = attacker.Id,
		OwnerTeam = attacker.TeamType,
		OwnerUnitType = attacker.UnitType,
		TargetId = target.Id,
		Position = origin,
		Goal = goal,
		Speed = stats.ProjectileSpeed,
		Damage = attacker.Damage,
		DamageType = stats.DamageType,
		SplashRange = stats.ProjectileDamageRange,
		AttackType = stats.AttackType,
		ProjectileID = projectileIdName,
	}

	table.insert(projectiles, projectile)

	ensureRemotes():FireAllClients({
		Action = "Spawn",
		Id = projectileId,
		OwnerId = attacker.Id,
		ProjectileID = projectileIdName,
		Origin = origin,
		Goal = goal,
		Speed = stats.ProjectileSpeed,
	})
end

local function resolveProjectileHit(projectile: Projectile)
	if projectile.DamageType == Enums.DamageType.Multi then
		collectHostileInRadius(
			projectile.Position,
			projectile.SplashRange,
			projectile.OwnerTeam,
			projectile.AttackType,
			splashBuffer
		)
		for _, victim in splashBuffer do
			dealDamageToUnit(victim, projectile.Damage, projectile.OwnerId)
		end
		return
	end

	local targetId = projectile.TargetId
	if targetId == nil then
		return
	end

	local target = UnitManager.getUnit(targetId)
	if target == nil or target.Health <= 0 then
		return
	end

	dealDamageToUnit(target, projectile.Damage, projectile.OwnerId)
end

local function stepProjectiles(deltaTime: number)
	local index = 1
	while index <= #projectiles do
		local projectile = projectiles[index]

		-- 살아 있는 타겟이면 Goal 을 추적 (수학만, 물리 없음)
		if projectile.TargetId ~= nil then
			local liveTarget = UnitManager.getUnit(projectile.TargetId)
			if liveTarget ~= nil and liveTarget.Health > 0 then
				projectile.Goal = liveTarget.Position + Vector3.new(0, 2, 0)
			end
		end

		local toGoal = projectile.Goal - projectile.Position
		local distance = toGoal.Magnitude
		local step = projectile.Speed * deltaTime

		if distance <= math.max(step, HIT_EPSILON) then
			projectile.Position = projectile.Goal
			resolveProjectileHit(projectile)
			ensureRemotes():FireAllClients({
				Action = "Despawn",
				Id = projectile.Id,
			})
			table.remove(projectiles, index)
		else
			projectile.Position += toGoal.Unit * step
			index += 1
		end
	end
end

local function abortAttack(attacker: UnitManager.SpawnedUnit)
	attacker.TargetId = nil
	attacker.AttackElapsed = 0
	attacker.DamageAppliedThisSwing = false
	MovementService.releaseAttackSlot(attacker.Id)
	TargetingService.releaseLockForRescan(attacker.Id)
	if attacker.TeamType ~= nil then
		MovementService.retargetNearestNode(attacker.Id, attacker.TeamType, attacker.Position)
	end
	if attacker.State == Enums.UnitState.Attacking then
		UnitManager.setState(attacker, Enums.UnitState.Moving)
	end
	if attacker.Model ~= nil then
		UnitModelService.restoreHandToolGrip(attacker.Model)
	end
end

local function stepAttack(attacker: UnitManager.SpawnedUnit, stats: UnitData.UnitStats, target: UnitManager.SpawnedUnit, deltaTime: number)
	-- 공격 중에는 항상 현재 타겟을 바라봅니다. 총구 IK 는 공격 애니를 멈추므로 쓰지 않습니다.
	UnitManager.setFacingPosition(attacker, target.Position)
	UnitManager.setState(attacker, Enums.UnitState.Attacking)
	attacker.AttackElapsed += deltaTime

	local modelStats = UnitModelData.getModel(attacker.UnitType)
	local hitTime = if modelStats ~= nil then modelStats.HitTime else 0.5

	local fireRate = attacker.FireRate
	local damageAt = fireRate * hitTime

	if not attacker.DamageAppliedThisSwing and attacker.AttackElapsed >= damageAt then
		attacker.DamageAppliedThisSwing = true

		if stats.RangeType == Enums.RangeType.Melee then
			applyMeleeDamage(attacker, stats, target)
		else
			fireProjectile(attacker, stats, target)
		end

		-- 근접 처치 등으로 같은 스윙에서 공격 애니/타이머가 이어지지 않게 중단
		if target.Health <= 0 or UnitManager.getUnit(target.Id) == nil then
			abortAttack(attacker)
			return
		end
	end

	if attacker.AttackElapsed >= fireRate then
		attacker.AttackElapsed = 0
		attacker.DamageAppliedThisSwing = false
		UnitManager.replayAttackAnimation(attacker)
	end
end

local function syncOccupantPosition(occupants: { MovementService.Occupant }, unitId: number, position: Vector3)
	for _, occupant in occupants do
		if occupant.Id == unitId then
			occupant.X = position.X
			occupant.Z = position.Z
			return
		end
	end
end

local function applyContactPushes(
	contactPushes: { [number]: Vector3 },
	occupants: { MovementService.Occupant },
	moverTarget: UnitManager.SpawnedUnit?
)
	for unitId, pushedPosition in contactPushes do
		local pushee = UnitManager.getUnit(unitId)
		if pushee == nil or pushee.Health <= 0 or pushee.State == Enums.UnitState.Dead then
			continue
		end

		local applied = Vector3.new(pushedPosition.X, pushee.Position.Y, pushedPosition.Z)
		if moverTarget ~= nil then
			applied = clampOutsideCollision(applied, moverTarget)
		end
		if pushee.TargetId ~= nil then
			local pusheeTarget = UnitManager.getUnit(pushee.TargetId)
			if pusheeTarget ~= nil then
				applied = clampOutsideCollision(applied, pusheeTarget)
				if pushee.State == Enums.UnitState.Attacking then
					local pusheeStats = UnitData.getUnit(pushee.UnitType)
					if pusheeStats ~= nil then
						applied = clampInsideAttackRange(applied, pusheeTarget, pusheeStats.Range)
						applied = clampOutsideCollision(applied, pusheeTarget)
					end
				end
			end
		end

		if applied ~= pushee.Position then
			pushee.Position = applied
			syncOccupantPosition(occupants, pushee.Id, pushee.Position)
			MovementService.reserveCurrentSlot(pushee.Id, pushee.Position)
		end
	end
end

local function stepUnit(
	unit: UnitManager.SpawnedUnit,
	deltaTime: number,
	occupants: { MovementService.Occupant }
)
	if unit.Health <= 0 or unit.State == Enums.UnitState.Dead then
		return
	end
	if not UnitManager.updateLanding(unit) then
		return
	end

	if unit.State == Enums.UnitState.Stunned then
		TargetingService.clearTargetIfStunned(unit.Id, unit.State)
		unit.TargetId = nil
		unit.AttackElapsed = 0
		unit.DamageAppliedThisSwing = false
		return
	end

	local stats = UnitData.getUnit(unit.UnitType)
	if stats == nil or unit.TeamType == nil then
		return
	end

	local moveType = unit.MoveType or stats.MoveType
	local targetId = unit.TargetId
	local target: UnitManager.SpawnedUnit? = nil
	if targetId ~= nil then
		target = UnitManager.getUnit(targetId)
		if target == nil or target.Health <= 0 then
			-- 타겟 소실: 공격 중단 후 노드 진영 이동 / 재탐색으로 복귀
			abortAttack(unit)
			target = nil
		end
	end
	if target ~= nil
		and MovementService.isFollowingBridgeRoute(unit.Id)
		and not MovementService.canWalkDirectly(unit.Position, target.Position)
	then
		-- 다리 위에서도 탐색 잠금은 유지하되, River를 가로지르는 직선 추적 대신 다리 경로를 먼저 진행합니다.
		target = nil
	end

	-- 레인 끝(Node_B1 등)에 도착했는데 타겟이 없으면 즉시 MainTower 등 포착
	if target == nil and MovementService.hasReachedLaneEnd(unit.Id) then
		local acquiredId = TargetingService.acquireNearestNow(unit :: any, stats.AggroRadius)
		if acquiredId == nil then
			-- 마지막 Node에서 시야 안 적이 없으면 가장 가까운 적 타워를 최종 목표로 추적
			acquiredId = TargetingService.acquireNearestObjectiveNow(unit :: any)
		end
		if acquiredId ~= nil then
			target = UnitManager.getUnit(acquiredId)
			if target ~= nil and (target.Health <= 0) then
				target = nil
				unit.TargetId = nil
			end
		end
	end

	-- 경로를 가로막는 적 유닛은 시야 주기를 기다리지 않고 즉시 타겟으로 잡습니다.
	if target == nil and moveType ~= Enums.MoveType.Base and moveType ~= Enums.MoveType.Fix then
		local pathGoal = MovementService.getPathGoalPosition(unit.Id, unit.TeamType, unit.Position)
		local blockerIds = MovementService.findBlockingOccupantIds(unit.Id, unit.Position, pathGoal, occupants)
		for _, blockerId in blockerIds do
			if TargetingService.tryAcquireTarget(unit :: any, blockerId) then
				local acquired = UnitManager.getUnit(blockerId)
				if acquired ~= nil and acquired.Health > 0 then
					target = acquired
					break
				end
			end
		end
	end

	local isSwinging = unit.State == Enums.UnitState.Attacking and not unit.DamageAppliedThisSwing
	local effectiveLeeway = if isSwinging then ATTACK_FOLLOW_THROUGH_LEEWAY else 0

	local inAttackRange = false
	if target ~= nil then
		inAttackRange = isInAttackRange(unit.Position, target, stats.Range, effectiveLeeway)
	end

	-- Base / Fix: 이동 없음, 사거리 안이면 공격
	if moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix then
		MovementService.releaseAttackSlot(unit.Id)
		if target ~= nil and inAttackRange then
			stepAttack(unit, stats, target, deltaTime)
		else
			unit.AttackElapsed = 0
			unit.DamageAppliedThisSwing = false
			UnitManager.setState(unit, Enums.UnitState.Idle)
		end
		return
	end

	-- 모바일 유닛
	-- 1) 사거리 안: 제자리 공격
	-- 2) 사거리 밖: 타겟으로 이동. 막히면 밀침/우회
	-- 3) 타겟 없음: Node 경로 이동
	local attackPosition: Vector3? = nil
	local atAttackPosition = false
	local attackInPlace = false
	local requireWalkable = moveType ~= Enums.MoveType.Fly
	if target ~= nil then
		if inAttackRange then
			MovementService.releaseAttackSlot(unit.Id)
			attackInPlace = true
		end
	else
		MovementService.releaseAttackSlot(unit.Id)
	end

	if target ~= nil and inAttackRange and (attackInPlace or atAttackPosition) then
		MovementService.reserveCurrentSlot(unit.Id, unit.Position)
		stepAttack(unit, stats, target, deltaTime)
		return
	end

	-- 사거리 밖이거나 타겟 없음: 공격 타이머 리셋 후 이동
	unit.AttackElapsed = 0
	unit.DamageAppliedThisSwing = false

	-- 타겟이 있으면 배정된 공격 슬롯, 없으면 Node 경로를 목표로 이동합니다.
	local targetPosition = attackPosition
	local ignoreTargetId = if target ~= nil then target.Id else nil

	if moveType == Enums.MoveType.Walk or moveType == Enums.MoveType.Fire then
		local atLaneEnd = MovementService.hasReachedLaneEnd(unit.Id)

		-- 레인 끝 + 타겟 없음: separation 으로 미세 이동하며 Walk 애니 루프 도는 것 방지
		if atLaneEnd and target == nil then
			MovementService.reserveCurrentSlot(unit.Id, unit.Position)
			UnitManager.setState(unit, Enums.UnitState.Idle)
			return
		end

		local previousPosition = unit.Position
		local newPosition: Vector3
		local contactPushes: { [number]: Vector3 } = {}
		local moveGoal = targetPosition
		if moveGoal == nil and target ~= nil then
			moveGoal = target.Position
		end
		if moveGoal ~= nil then
			newPosition = MovementService.stepToward(
				unit.Position,
				moveGoal,
				unit.MoveSpeed,
				deltaTime,
				Enums.MoveType.Walk,
				occupants,
				unit.Id,
				ignoreTargetId,
				contactPushes,
				if target ~= nil then target.Position else nil,
				if target ~= nil then target.CollisionRadius + COLLISION_STANDOFF else nil
			)
		else
			newPosition = MovementService.stepCombatWalk(
				unit.Id,
				unit.TeamType,
				unit.Position,
				unit.MoveSpeed,
				deltaTime,
				nil,
				false,
				occupants,
				contactPushes
			)
		end
		applyContactPushes(contactPushes, occupants, target)
		if target ~= nil then
			newPosition = clampOutsideCollision(newPosition, target)
		end

		local stepDelta = Vector3.new(
			newPosition.X - previousPosition.X,
			0,
			newPosition.Z - previousPosition.Z
		)
		-- 실제 한 걸음이 있을 때만 겹침 보정. 제자리일 때 밀면 좌우로 흔들립니다.
		if not (atLaneEnd and target == nil) and stepDelta.Magnitude > 0.01 then
			newPosition = MovementService.separatePosition(unit.Id, newPosition, occupants, true, stepDelta)
		end
		if target ~= nil then
			-- separation이 타겟 안쪽으로 밀어 넣는 경우를 최종 차단합니다.
			newPosition = clampOutsideCollision(newPosition, target)
		end

		local moveAmount = (newPosition - previousPosition).Magnitude
		local moved = moveAmount > 0.01
		if moveAmount > 0.05 then
			-- 미세 겹침 보정은 바라보는 방향을 흔들지 않습니다.
			UnitManager.setFacingPosition(unit, newPosition)
		end
		if newPosition ~= unit.Position then
			unit.Position = newPosition
			syncOccupantPosition(occupants, unit.Id, unit.Position)
		end

		if moved then
			UnitManager.setState(unit, Enums.UnitState.Moving)
		elseif target ~= nil then
			-- 슬롯 재배정 대기 중에는 제자리 Walk 애니메이션을 재생하지 않습니다.
			UnitManager.setState(unit, Enums.UnitState.Idle)
		elseif MovementService.hasReachedLaneEnd(unit.Id) then
			UnitManager.setState(unit, Enums.UnitState.Idle)
		else
			-- River/점유 충돌로 실제 좌표가 변하지 않으면 제자리 Walk 애니메이션을 재생하지 않습니다.
			UnitManager.setState(unit, Enums.UnitState.Idle)
		end
	elseif moveType == Enums.MoveType.Fly then
		local goal = targetPosition
		if goal == nil and target ~= nil then
			goal = target.Position
		end
		if goal == nil then
			local node = MovementService.selectNextPathNode(unit.TeamType, unit.Position)
			if node ~= nil then
				goal = MovementService.resolveSeparationGoal(unit.Id, node, occupants, false)
			end
		end
		if goal ~= nil then
			local previousPosition = unit.Position
			local flyGoal = Vector3.new(goal.X, goal.Y + 15, goal.Z)
			local contactPushes: { [number]: Vector3 } = {}
			local newPosition = MovementService.stepToward(
				unit.Position,
				flyGoal,
				unit.MoveSpeed,
				deltaTime,
				Enums.MoveType.Fly,
				occupants,
				unit.Id,
				ignoreTargetId,
				contactPushes,
				if target ~= nil then target.Position else nil,
				if target ~= nil then target.CollisionRadius + COLLISION_STANDOFF else nil
			)
			applyContactPushes(contactPushes, occupants, target)
			if target ~= nil then
				newPosition = clampOutsideCollision(newPosition, target)
			end
			local flyStep = Vector3.new(newPosition.X - previousPosition.X, 0, newPosition.Z - previousPosition.Z)
			if flyStep.Magnitude > 0.01 then
				newPosition = MovementService.separatePosition(unit.Id, newPosition, occupants, false, flyStep)
			end
			if target ~= nil then
				newPosition = clampOutsideCollision(newPosition, target)
			end
			local moveAmount = (newPosition - previousPosition).Magnitude
			local moved = moveAmount > 0.01
			if moveAmount > 0.05 then
				UnitManager.setFacingPosition(unit, newPosition)
			end
			unit.Position = newPosition
			syncOccupantPosition(occupants, unit.Id, unit.Position)
			if moved then
				UnitManager.setState(unit, Enums.UnitState.Moving)
			else
				UnitManager.setState(unit, Enums.UnitState.Idle)
			end
		else
			UnitManager.setState(unit, Enums.UnitState.Idle)
		end
	end
end

local function buildMobileOccupants(): { MovementService.Occupant }
	local occupants: { MovementService.Occupant } = {}
	for _, unit in UnitManager.AliveUnits do
		if unit.Health <= 0 or unit.State == Enums.UnitState.Dead then
			continue
		end
		if not unit.IsLanded then
			continue
		end

		local moveType = unit.MoveType
		if moveType ~= Enums.MoveType.Walk and moveType ~= Enums.MoveType.Fly and moveType ~= Enums.MoveType.Fire then
			continue
		end

		table.insert(occupants, {
			Id = unit.Id,
			X = unit.Position.X,
			Z = unit.Position.Z,
			TeamType = unit.TeamType,
			Scale = getUnitModelScale(unit.UnitType),
			State = unit.State,
		})
	end

	-- 같은 프레임 내 처리 순서를 안정화
	table.sort(occupants, function(a, b)
		return a.Id < b.Id
	end)

	return occupants
end

local function onHeartbeat(deltaTime: number)
	if not isEnabled then
		return
	end

	-- TargetingUnit 호환 테이블로 AliveUnits 전달 (동일 필드)
	TargetingService.tick(UnitManager.AliveUnits :: any, deltaTime)
	if not isEnabled then
		return
	end

	stepProjectiles(deltaTime)
	if not isEnabled then
		return
	end

	-- 프레임당 1회 점유 스냅샷 (물리 없이 목표 보정용)
	local occupants = buildMobileOccupants()

	-- 데미지로 AliveUnits 가 줄어들 수 있어 스냅샷으로 순회합니다.
	local unitSnapshot = table.clone(UnitManager.AliveUnits)
	for _, unit in unitSnapshot do
		if not isEnabled then
			return
		end
		if UnitManager.getUnit(unit.Id) ~= nil then
			stepUnit(unit, deltaTime, occupants)
		end
	end

	if not isEnabled then
		return
	end

	for _, unit in UnitManager.AliveUnits do
		if not unit.IsLanded then
			continue
		end
		local moveType = unit.MoveType
		if moveType == Enums.MoveType.Walk or moveType == Enums.MoveType.Fly or moveType == Enums.MoveType.Fire then
			UnitManager.syncModelPosition(unit)
		else
			-- 고정 유닛은 배치 위치를 유지하고 공격 방향만 동기화합니다.
			UnitManager.syncModelFacing(unit)
		end
	end
end

function CombatService.start()
	if heartbeatConnection ~= nil then
		return
	end

	ensureRemotes()
	heartbeatConnection = RunService.Heartbeat:Connect(onHeartbeat)
	UnitManager.setStateUpdatesFrozen(false)
	isEnabled = true
end

function CombatService.stop()
	isEnabled = false
	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	table.clear(projectiles)
end

return CombatService
