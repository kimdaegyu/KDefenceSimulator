--!strict
--[[
	CombatService
	역할: 전투 시뮬레이션 루프 (타겟팅 · 이동 · 밀침 · 공격 · 투사체).

	Heartbeat 한 틱:
	  1. TargetingService.tick — 시야 잠금 유지 / 0.1초 주기 탐색
	  2. 유닛별 stepUnit
	       - 사거리 안이면 제자리 공격 (AttackSpeed 동안 Attacking 유지)
	       - 사거리 밖이면 타겟/슬롯/Node 로 이동
	       - 접촉 밀침: 같은 점유 레이어만. 같은 팀 항상, 다른 팀은 Scale 큰 쪽만. 좌·우 우선
	       - Fly 는 Ground(Walk/Fire) 와 별도 점유 레이어를 써서 XZ 겹침을 허용
	  3. 모델 위치 동기화

	최적화:
	  - 서버 투사체는 ProjectileService 가 ImpactTime 큐로만 판정 (물리 인스턴스 없음)
	  - 클라이언트는 ProjectileVisualEvent 로 시각 연출만 수행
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
local ProjectileData = require(Data:WaitForChild("ProjectileData"))
local ProjectileEnums = require(Shared:WaitForChild("ProjectileEnums"))
local StatUtil = require(Util:WaitForChild("StatUtil"))
local AuraPowerUtil = require(Util:WaitForChild("AuraPowerUtil"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local MovementService = require(Services:WaitForChild("MovementService"))
local TargetingService = require(Services:WaitForChild("TargetingService"))
local UnitModelService = require(Services:WaitForChild("UnitModelService"))
local ProjectileService = require(Services:WaitForChild("ProjectileService"))
local StatusEffectService = require(Services:WaitForChild("StatusEffectService"))

local CombatService = {}

-- 타워 Cylinder 바깥에서 멈추는 여유 (스터드)
local COLLISION_STANDOFF = 0.5

local isEnabled = false
local heartbeatConnection: RBXScriptConnection? = nil
local worldVfxRemote: RemoteEvent? = nil
local isRemovalCallbackRegistered = false
local pendingVFX: { { [string]: any } } = {}
local vfxFlushPending = false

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

local function ensureRemotes()
	if worldVfxRemote ~= nil then
		return
	end
	worldVfxRemote = ensureNamedRemote("WorldVFX")
end

-- Existing reliable WorldVFX channel; coalesce simultaneous impacts/hits into bounded packets.
function CombatService.playCombatVFX(event: { [string]: any })
	table.insert(pendingVFX, event)
	if vfxFlushPending then return end
	vfxFlushPending = true
	task.defer(function()
		vfxFlushPending = false
		ensureRemotes()
		local events = pendingVFX
		pendingVFX = {}
		local remote = worldVfxRemote
		if remote == nil then return end
		for first = 1, #events, 64 do
			local batch = {}
			for index = first, math.min(first + 63, #events) do table.insert(batch, events[index]) end
			remote:FireAllClients({ Action = "Batch", Events = batch })
		end
	end)
end

local function clearCombatVFX()
	table.clear(pendingVFX)
	StatusEffectService.clearAll()
	ensureRemotes()
	local remote = worldVfxRemote
	if remote ~= nil then remote:FireAllClients({ Action = "ClearCombat" }) end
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
	ProjectileService.init()
	ProjectileService.setDamageApplier(function(impact)
		CombatService.applyProjectileImpact(impact)
	end)
	TargetingService.init()

	if isRemovalCallbackRegistered then
		return
	end
	isRemovalCallbackRegistered = true

	UnitManager.onUnitRemoved(function(unit)
		StatusEffectService.clearTarget(unit.Id)
		TargetingService.onUnitRemoved(unit.Id)
		MovementService.clearUnitPath(unit.Id)
		MovementService.releaseTargetAttackSlots(unit.Id)

		-- 이 유닛을 공격 중이던 유닛: 타겟만 끊고, 공격 사이클은 AttackSpeed 가 끝날 때까지 유지합니다.
		for _, attacker in UnitManager.AliveUnits do
			if attacker.TargetId == unit.Id then
				attacker.TargetId = nil
				MovementService.releaseAttackSlot(attacker.Id)
				TargetingService.releaseLockForRescan(attacker.Id)
				if attacker.TeamType ~= nil then
					MovementService.retargetNearestNode(attacker.Id, attacker.TeamType, attacker.Position)
				end
				if attacker.State ~= Enums.UnitState.Attacking then
					attacker.AttackElapsed = 0
					attacker.DamageAppliedThisSwing = false
					attacker.AttackTargetId = nil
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
		ProjectileService.clear()
		clearCombatVFX()
	end
end

-- 매치 종료: 모든 유닛 공격/이동 중단 후 Idle 고정 (이후 Combat tick 없음)
function CombatService.freezeAllUnitsIdle()
	isEnabled = false
	UnitManager.setStateUpdatesFrozen(true)
	ProjectileService.clear()
	clearCombatVFX()

	for _, unit in UnitManager.AliveUnits do
		unit.TargetId = nil
		unit.AttackElapsed = 0
		unit.DamageAppliedThisSwing = false
		unit.AttackTargetId = nil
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

local function dealDamageToUnit(target: UnitManager.SpawnedUnit, amount: number, attackerId: number, statusEffectId: string?, element: Enums.ElementType)
	local rawDamage = CombatService.calculateDamage(amount, nil)
	local applied = AuraPowerUtil.applyDamageReduction(rawDamage, target.DamageReduction)
	local newHealth, isDead = CombatService.applyDamage(target.Id, applied, target.Health)
	target.Health = newHealth
	UnitManager.syncModelHealth(target)
	if applied > 0 then
		CombatService.playCombatVFX({ Action = "Hit", TargetId = target.Id, ElementType = element })
	end

	if not isDead then
		StatusEffectService.apply(target.Id, statusEffectId, attackerId)
	end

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
		CombatService.playCombatVFX({ Action = "Area", Position = attacker.Position, Radius = stats.Range, ElementType = stats.ElementType })
		for _, victim in splashBuffer do
			dealDamageToUnit(victim, attacker.Damage, attacker.Id, nil, stats.ElementType)
		end
	else
		dealDamageToUnit(primaryTarget, attacker.Damage, attacker.Id, nil, stats.ElementType)
	end
end

local function fireProjectile(attacker: UnitManager.SpawnedUnit, stats: UnitData.UnitStats, target: UnitManager.SpawnedUnit)
	local result = ProjectileService.Fire(attacker, target, stats)
	if result == nil then
		return
	end

	local projectileStats = ProjectileData.getByKey(result.ProjectileId)
	if projectileStats ~= nil and projectileStats.ShapeType == ProjectileEnums.ShapeType.Bolt and attacker.Model ~= nil then
		UnitModelService.kickHandToolRecoil(attacker.Model)
	end
end

function CombatService.applyProjectileImpact(impact: ProjectileService.ImpactContext)
	if impact.DamageType == Enums.DamageType.Multi then
		CombatService.playCombatVFX({ Action = "Impact", InstanceId = impact.InstanceId,
			Position = impact.Position, ElementType = impact.VisualElementType })
		CombatService.playCombatVFX({ Action = "Area", Position = impact.Position,
			Radius = impact.SplashRange, ElementType = impact.VisualElementType })
		collectHostileInRadius(
			impact.Position,
			impact.SplashRange,
			impact.OwnerTeam,
			impact.AttackType,
			splashBuffer
		)
		for _, victim in splashBuffer do
			dealDamageToUnit(victim, impact.Damage, impact.OwnerId, impact.StatusEffectId, impact.ElementType)
		end
		return
	end

	local targetId = impact.TargetId
	if targetId == nil then
		return
	end

	local target = UnitManager.getUnit(targetId)
	if target == nil or target.Health <= 0 then
		return
	end

	CombatService.playCombatVFX({ Action = "Impact", InstanceId = impact.InstanceId,
		Position = impact.Position, ElementType = impact.VisualElementType })
	dealDamageToUnit(target, impact.Damage, impact.OwnerId, impact.StatusEffectId, impact.ElementType)
end

local function isValidLivingTarget(target: UnitManager.SpawnedUnit?): boolean
	return target ~= nil and target.Health > 0 and UnitManager.getUnit(target.Id) ~= nil
end

-- true: AttackSpeed 사이클이 아직 끝나지 않아 Attacking 을 유지합니다.
local function stepAttack(
	attacker: UnitManager.SpawnedUnit,
	stats: UnitData.UnitStats,
	target: UnitManager.SpawnedUnit?,
	deltaTime: number
): boolean
	-- 타겟이 살아 있으면 계속 바라봅니다. 사라진 뒤에는 마지막 방향을 유지합니다.
	if isValidLivingTarget(target) and target ~= nil then
		UnitManager.setFacingPosition(attacker, target.Position)
	end

	if attacker.State ~= Enums.UnitState.Attacking then
		attacker.AttackElapsed = 0
		attacker.DamageAppliedThisSwing = false
		attacker.AttackTargetId = if target ~= nil then target.Id else nil
		UnitManager.setState(attacker, Enums.UnitState.Attacking)
	end

	attacker.AttackElapsed += deltaTime

	local animDuration = UnitData.getAttackAnimDuration(attacker.FireRate, attacker.AttackIdleTime)
	local cycleDuration = UnitData.getAttackCycleDuration(attacker.FireRate)
	local hitTime = stats.HitTime
	local damageAt = animDuration * hitTime
	if stats.RangeType == Enums.RangeType.Ranged and stats.ProjectileFireDelay > 0 then
		damageAt = stats.ProjectileFireDelay
	end

	if not attacker.DamageAppliedThisSwing and attacker.AttackElapsed >= damageAt then
		attacker.DamageAppliedThisSwing = true

		-- 히트 시점에 이번 스윙의 원래 타겟이 없으면 데미지는 들어가지 않습니다.
		if
			target ~= nil
			and target.Id == attacker.AttackTargetId
			and isValidLivingTarget(target)
		then
			if stats.RangeType == Enums.RangeType.Melee then
				applyMeleeDamage(attacker, stats, target)
			else
				fireProjectile(attacker, stats, target)
			end
		end
	end

	if attacker.AttackElapsed >= cycleDuration then
		attacker.AttackElapsed = 0
		attacker.DamageAppliedThisSwing = false
		if target ~= nil and isValidLivingTarget(target) and isInAttackRange(attacker.Position, target, stats.Range, 0) then
			attacker.AttackTargetId = target.Id
			UnitManager.replayAttackAnimation(attacker)
			return true
		end
		attacker.AttackTargetId = nil
		UnitManager.setState(attacker, Enums.UnitState.Idle)
		return false
	end

	return true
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
			if pushee.MoveType == Enums.MoveType.Fly then
				applied = MovementService.applyFlyAltitude(applied)
			end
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
		unit.AttackTargetId = nil
		return
	end

	local stats = UnitData.getUnit(unit.UnitType)
	if stats == nil or unit.TeamType == nil then
		return
	end

	local moveType = unit.MoveType or stats.MoveType
	if moveType == Enums.MoveType.Fly then
		unit.Position = MovementService.applyFlyAltitude(unit.Position)
		unit.IsAirborne = true
	end
	local targetId = unit.TargetId
	local target: UnitManager.SpawnedUnit? = nil
	if targetId ~= nil then
		target = UnitManager.getUnit(targetId)
		if target == nil or target.Health <= 0 then
			-- 타겟 소실: 공격 사이클 중이면 Anim_Attack + Idle 대기를 끝까지 유지합니다.
			unit.TargetId = nil
			target = nil
			MovementService.releaseAttackSlot(unit.Id)
			TargetingService.releaseLockForRescan(unit.Id)
			if unit.State ~= Enums.UnitState.Attacking and unit.TeamType ~= nil then
				MovementService.retargetNearestNode(unit.Id, unit.TeamType, unit.Position)
			end
		end
	end
	if target ~= nil
		and MovementService.isFollowingBridgeRoute(unit.Id)
		and not MovementService.canWalkDirectly(unit.Position, target.Position)
	then
		-- 다리 위에서도 탐색 잠금은 유지하되, 직선 추적이 막히면 다리 경로를 먼저 진행합니다.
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

	local inAttackRange = false
	if target ~= nil then
		inAttackRange = isInAttackRange(unit.Position, target, stats.Range, 0)
	end

	-- Base / Fix: 이동 없음. 공격 사이클이 끝날 때까지 Attacking 유지.
	if moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix then
		MovementService.releaseAttackSlot(unit.Id)
		if unit.State == Enums.UnitState.Attacking then
			if stepAttack(unit, stats, target, deltaTime) then
				return
			end
		end
		if target ~= nil and inAttackRange then
			stepAttack(unit, stats, target, deltaTime)
			return
		end
		unit.AttackElapsed = 0
		unit.DamageAppliedThisSwing = false
		unit.AttackTargetId = nil
		UnitManager.setState(unit, Enums.UnitState.Idle)
		return
	end

	-- 모바일 유닛
	-- 1) 공격 사이클 중: 이동하지 않고 Attacking 유지
	-- 2) 사거리 안: 제자리 공격
	-- 3) 사거리 밖: 타겟으로 이동. 막히면 밀침/우회
	-- 4) 타겟 없음: Node 경로 이동
	if unit.State == Enums.UnitState.Attacking then
		MovementService.reserveCurrentSlot(unit.Id, unit.Position)
		if stepAttack(unit, stats, target, deltaTime) then
			return
		end
	end

	local attackPosition: Vector3? = nil
	local atAttackPosition = false
	local attackInPlace = false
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
	unit.AttackTargetId = nil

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
			-- 점유 충돌로 실제 좌표가 변하지 않으면 제자리 Walk 애니메이션을 재생하지 않습니다.
			UnitManager.setState(unit, Enums.UnitState.Idle)
		end
	elseif moveType == Enums.MoveType.Fly then
		local goal = targetPosition
		if goal == nil and target ~= nil then
			goal = target.Position
		end
		if goal == nil then
			goal = MovementService.getMarchGoalPosition(unit.Id, unit.Position)
			if goal ~= nil then
				goal = MovementService.resolveSeparationGoal(unit.Id, goal, occupants, false)
			end
		end
		if goal ~= nil then
			local previousPosition = unit.Position
			local flyGoal = MovementService.applyFlyAltitude(goal)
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
			newPosition = MovementService.applyFlyAltitude(newPosition)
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

local function buildMobileOccupants(layer: MovementService.OccupancyLayer): { MovementService.Occupant }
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

		local unitLayer = MovementService.getOccupancyLayer(moveType)
		if unitLayer ~= layer then
			continue
		end

		table.insert(occupants, {
			Id = unit.Id,
			X = unit.Position.X,
			Z = unit.Position.Z,
			TeamType = unit.TeamType,
			Scale = getUnitModelScale(unit.UnitType),
			State = unit.State,
			Layer = unitLayer,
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

	-- 프레임당 레이어별 점유 스냅샷 (물리 없이 목표 보정용)
	local groundOccupants = buildMobileOccupants("Ground")
	local flyOccupants = buildMobileOccupants("Fly")

	-- 데미지로 AliveUnits 가 줄어들 수 있어 스냅샷으로 순회합니다.
	local unitSnapshot = table.clone(UnitManager.AliveUnits)
	for _, unit in unitSnapshot do
		if not isEnabled then
			return
		end
		if UnitManager.getUnit(unit.Id) ~= nil then
			local layer: MovementService.OccupancyLayer = MovementService.getOccupancyLayer(unit.MoveType) :: MovementService.OccupancyLayer
			MovementService.setOccupancyLayer(unit.Id, layer)
			local occupants = if layer == "Fly" then flyOccupants else groundOccupants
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
	ProjectileService.start()
end

function CombatService.stop()
	isEnabled = false
	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	ProjectileService.stop()
	clearCombatVFX()
end

return CombatService
