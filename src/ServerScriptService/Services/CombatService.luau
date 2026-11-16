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
	  3. 방향/애니메이션 갱신 (위치는 UnitMotionService가 15Hz 배치 전송)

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
local CombatDiagnostics = require(Shared:WaitForChild("Util"):WaitForChild("CombatDiagnostics"))
local MovementProgress = require(Shared:WaitForChild("Util"):WaitForChild("MovementProgress"))
local UnitData = require(Data:WaitForChild("UnitData"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))
local BossGradeData = require(Data:WaitForChild("BossGradeData"))
local ProjectileData = require(Data:WaitForChild("ProjectileData"))
local ProjectileEnums = require(Shared:WaitForChild("ProjectileEnums"))
local StatUtil = require(Util:WaitForChild("StatUtil"))
local AuraPowerUtil = require(Util:WaitForChild("AuraPowerUtil"))
local CollisionRules = require(Util:WaitForChild("CollisionRules"))
local CombatBalance = require(Util:WaitForChild("CombatBalance"))
local BossRules = require(Util:WaitForChild("BossRules"))
local RaidSoundPolicy = require(Util:WaitForChild("RaidSoundPolicy"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local MovementService = require(Services:WaitForChild("MovementService"))
local TargetingService = require(Services:WaitForChild("TargetingService"))
local UnitModelService = require(Services:WaitForChild("UnitModelService"))
local UnitMotionService = require(Services:WaitForChild("UnitMotionService"))
local ProjectileService = require(Services:WaitForChild("ProjectileService"))
local StatusEffectService = require(Services:WaitForChild("StatusEffectService"))
local ElementService = require(Services:WaitForChild("ElementService"))
local RaidFocusService = require(Services:WaitForChild("RaidFocusService"))
local RaidDamageService = require(Services:WaitForChild("RaidDamageService"))
local SmartSummonConfig = require(Services:WaitForChild("SmartSummonConfig"))

local CombatService = {}
local healthChangedListener: ((UnitManager.SpawnedUnit) -> ())? = nil

function CombatService.setHealthChangedListener(listener: ((UnitManager.SpawnedUnit) -> ())?)
	healthChangedListener = listener
end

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
			local message = { Action = "Batch", Events = batch }
			if CombatDiagnostics.Enabled then
				local stamp = CombatDiagnostics.noteSend("Combat", #batch)
				if stamp ~= nil then
					message.Diagnostic = stamp
				end
			end
			remote:FireAllClients(message)
		end
	end)
end

local function clearCombatVFX()
	table.clear(pendingVFX)
	ElementService.clearAll()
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

function CombatService.playWorldEffect(effectId: string, position: Vector3, scale: number, unitType: number?)
	ensureRemotes()
	local remote = worldVfxRemote
	if remote == nil then
		return
	end

	local message = {
		Action = "Play",
		EffectId = effectId,
		Position = position,
		Scale = scale,
		UnitType = unitType,
	}
	if CombatDiagnostics.Enabled then
		local stamp = CombatDiagnostics.noteSend("Combat", 1)
		if stamp ~= nil then
			message.Diagnostic = stamp
		end
	end
	remote:FireAllClients(message)
end

local function distanceSquaredXZ(a: Vector3, b: Vector3): number
	local dx = a.X - b.X
	local dz = a.Z - b.Z
	return dx * dx + dz * dz
end

local function distanceXZ(a: Vector3, b: Vector3): number
	return math.sqrt(distanceSquaredXZ(a, b))
end

-- 한 프레임만 막혀도 Idle 로 내리면 Walk 가 끊깁니다. 실제 이동이 이어지는 동안은 Moving 을 유지합니다.
local LOCOMOTION_EPSILON = 0.01
local WALK_ANIM_HOLD_SECONDS = 0.2
local lastLocomotionAt: { [number]: number } = {}
local movementProgress: { [number]: MovementProgress.State } = {}

type CollisionDive = {
	TargetId: number,
	StartDistance: number,
	OriginalScale: number,
	GroundY: number,
	Detonated: boolean,
}

local collisionDives: { [number]: CollisionDive } = {}
local clearCollision: (unitId: number, restore: boolean) -> ()
local clearAllCollision: () -> ()

local function markLocomotion(unitId: number)
	lastLocomotionAt[unitId] = os.clock()
end

local function applyLocomotionState(unit: UnitManager.SpawnedUnit, moved: boolean)
	if moved then
		markLocomotion(unit.Id)
		UnitManager.setState(unit, Enums.UnitState.Moving)
		return
	end

	local lastMovedAt = lastLocomotionAt[unit.Id]
	if lastMovedAt ~= nil and os.clock() - lastMovedAt < WALK_ANIM_HOLD_SECONDS then
		UnitManager.setState(unit, Enums.UnitState.Moving)
		return
	end

	UnitManager.setState(unit, Enums.UnitState.Idle)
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
	local surfaceDist = centerDist - BossRules.targetRadius(target.CollisionRadius, target.BossGradeId ~= nil)
	return surfaceDist <= (range + (leeway or 0))
end

local function bossGradeOf(unit: UnitManager.SpawnedUnit)
	local gradeId = unit.BossGradeId
	if gradeId == nil then
		return nil
	end
	return BossGradeData.get(gradeId)
end

local function strikeIsArea(damageType: string?, moveType: string?): boolean
	return RaidSoundPolicy.areaStrike(damageType, moveType)
end

local function strikeIsDanger(attacker: UnitManager.SpawnedUnit?, area: boolean): boolean
	if attacker == nil then
		return false
	end
	local grade = bossGradeOf(attacker)
	local range = if grade ~= nil then grade.AreaDamageRange else 0
	return RaidSoundPolicy.bossDanger(attacker.BossElementImmune == true, range, area)
end

local function attackSwingOf(attacker: UnitManager.SpawnedUnit?): number
	if attacker == nil or attacker.Model == nil then
		return 0
	end
	local swing = attacker.Model:GetAttribute("AttackSwing")
	if typeof(swing) ~= "number" then
		return 0
	end
	return swing
end

local function attackRangeOf(unit: UnitManager.SpawnedUnit, sheetRange: number): number
	if unit.BossElementImmune == true then
		local grade = bossGradeOf(unit)
		return BossRules.attackRange(sheetRange, if grade ~= nil then grade.AttackRangeBonus else 0)
	end

	return sheetRange
end

local function aggroRadiusOf(unit: UnitManager.SpawnedUnit, sheetRadius: number): number
	if unit.BossElementImmune == true then
		local grade = bossGradeOf(unit)
		return BossRules.aggroRadius(sheetRadius, if grade ~= nil then grade.AggroRadius else 0)
	end

	return sheetRadius
end

-- 이동 후 충돌체 안으로 들어갔으면 바깥으로 밀어냅니다.
local function collisionBoundary(target: UnitManager.SpawnedUnit, previous: Vector3): number
	-- A boss may spawn over existing allies. Let them leave naturally without teleporting.
	return BossRules.collisionBoundary(
		target.CollisionRadius, target.BossGradeId ~= nil, distanceXZ(previous, target.Position), COLLISION_STANDOFF
	)
end

local function clampOutsideCollision(position: Vector3, target: UnitManager.SpawnedUnit, previous: Vector3): Vector3
	local stopAt = collisionBoundary(target, previous)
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

type DamageRequest = {
	Target: UnitManager.SpawnedUnit,
	Amount: number,
	AttackerId: number,
	StatusEffectId: string?,
	ElementType: Enums.ElementType,
	ElementPower: number,
	DamageKind: "Direct" | "FireBonus",
	Origin: Vector3?,
	Facing: Vector3?,
	AttackerTeam: Enums.TeamType?,
	SoundToken: string?,
	-- 공격자가 투사체 비행 중 사라져도 직접 피해 보정에 씁니다.
	AttackerMoveType: Enums.MoveType?,
	AttackerRangeType: Enums.RangeType?,
	-- 소리 분류만 전달합니다. 피해량에는 쓰이지 않습니다.
	Dangerous: boolean?,
	AreaStrike: boolean?,
}

local dealDamageToUnit: (DamageRequest) -> ()
local fireImpactSerial = 0

function CombatService.init()
	ensureRemotes()
	ElementService.init()
	ElementService.setFireDamageHandler(function(targetId: number, amount: number, sourceUnitId: number)
		local target = UnitManager.getUnit(targetId)
		if target == nil or target.Health <= 0 or target.State == Enums.UnitState.Dead then
			return
		end
		dealDamageToUnit({
			Target = target,
			Amount = amount,
			AttackerId = sourceUnitId,
			StatusEffectId = nil,
			ElementType = Enums.ElementTypes.Fire,
			ElementPower = 0,
			DamageKind = "FireBonus",
			Origin = nil,
			Facing = nil,
			AttackerTeam = nil,
			SoundToken = nil,
		})
	end)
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
		movementProgress[unit.Id] = nil
		local dive = collisionDives[unit.Id]
		local vanishedByCollision = unit.MoveType == Enums.MoveType.Collision and dive ~= nil and dive.Detonated
		lastLocomotionAt[unit.Id] = nil
		clearCollision(unit.Id, false)
		ElementService.clearUnit(unit.Id)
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

		-- 타워(Base/Fix) 폭발은 InGameService 가 타워 구슬젝트 위치에서 재생합니다.
		-- 충돌로 소모된 Collision 유닛은 사망 이펙트와 사망 소리를 내지 않습니다.
		if not vanishedByCollision and not isTowerMoveType(unit.MoveType) then
			CombatService.playWorldEffect(
				IngameConstants.VFX.UnitDestroy,
				unit.Position,
				getUnitModelScale(unit.UnitType),
				unit.UnitType
			)
		end
	end)
end

function CombatService.setEnabled(enabled: boolean)
	if not enabled then table.clear(movementProgress) end
	isEnabled = enabled
	if enabled then
		UnitManager.setStateUpdatesFrozen(false)
	end
	if not enabled then
		ProjectileService.clear()
		clearAllCollision()
		clearCombatVFX()
	end
end

-- 매치 종료: 모든 유닛 공격/이동 중단 후 Idle 고정 (이후 Combat tick 없음)
function CombatService.freezeAllUnitsIdle()
	table.clear(movementProgress)
	isEnabled = false
	UnitManager.setStateUpdatesFrozen(true)
	ProjectileService.clear()
	clearAllCollision()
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
	local combat = StatUtil.resolveCombatStats(unitType, resolvedLevel)
	return if combat ~= nil then combat.Hp else nil
end

function CombatService.getUnitDamage(unitType: number, level: number?): number?
	local resolvedLevel = level or Constants.Unit.DefaultLevel
	local combat = StatUtil.resolveCombatStats(unitType, resolvedLevel)
	return if combat ~= nil then combat.Damage else nil
end

dealDamageToUnit = function(request: DamageRequest)
	local target = request.Target
	local attacker = UnitManager.getUnit(request.AttackerId)
	local canTrigger = request.DamageKind == "Direct"
	-- STEP 1 Final AttackDamage 는 호출 시점의 request.Amount (오오라·Dark·Wither 반영값).
	-- STEP 2 속성 상성은 Direct 에만 한 번 적용합니다.
	local attackerElement = if attacker ~= nil then attacker.ElementType else request.ElementType
	local directDamage = request.Amount
	if CombatBalance.appliesToDamageKind(request.DamageKind) then
		directDamage *= ElementService.GetElementDamageMultiplier(attackerElement, target.ElementType)
		local attackerMove = if attacker ~= nil then attacker.MoveType else request.AttackerMoveType
		local attackerRange = request.AttackerRangeType
		local attackerStats = if attacker ~= nil then UnitData.getUnit(attacker.UnitType) else nil
		if attackerStats ~= nil then
			attackerRange = attackerStats.RangeType
			if attackerMove == nil then
				attackerMove = attackerStats.MoveType
			end
		end
		local targetStats = UnitData.getUnit(target.UnitType)
		local attackerIsBoss = attacker ~= nil and attacker.BossGradeId ~= nil and attacker.BossGradeId > 0
		local targetIsBoss = target.BossGradeId ~= nil and target.BossGradeId > 0
		directDamage = CombatBalance.applyDirectDamage(directDamage, {
			AttackerMoveType = attackerMove,
			AttackerRangeType = attackerRange,
			TargetMoveType = target.MoveType,
			TargetIsAirborne = target.IsAirborne == true,
			TargetAttackType = if targetStats ~= nil then targetStats.AttackType else nil,
			AttackerAttackType = if attackerStats ~= nil then attackerStats.AttackType else nil,
			AttackerIsBoss = attackerIsBoss,
			TargetIsBoss = targetIsBoss,
		})
	end

	local rawDamage = CombatService.calculateDamage(directDamage, nil)
	local applied = AuraPowerUtil.applyDamageReduction(rawDamage, target.DamageReduction)
	local healthBefore = target.Health
	local newHealth, isDead = CombatService.applyDamage(target.Id, applied, healthBefore)
	target.Health = newHealth
	local raidBossModel = target.Model
	RaidDamageService.note(
		raidBossModel ~= nil and raidBossModel:GetAttribute("IsRaidBoss") == true,
		if attacker ~= nil then attacker.OwnerUserId else nil,
		healthBefore,
		newHealth
	)
	if applied > 0 then
		RaidFocusService.noteBossDamaged(target.Id, if attacker ~= nil then attacker.OwnerUserId else nil)
	end
	UnitManager.syncModelHealth(target)
	if healthChangedListener ~= nil then
		healthChangedListener(target)
	end
	if applied > 0 then
		local attackerUnitType = if attacker ~= nil then attacker.UnitType else 0
		CombatService.playCombatVFX({
			Action = "Hit",
			TargetId = target.Id,
			ElementType = attackerElement,
			Position = target.Position,
			AttackerUnitType = attackerUnitType,
			TargetUnitType = target.UnitType,
			IsTower = isTowerMoveType(target.MoveType),
			Lethal = isDead,
			DamageKind = request.DamageKind,
			SoundToken = request.SoundToken,
			AttackerId = request.AttackerId,
			AttackSwing = attackSwingOf(attacker),
			Dangerous = request.Dangerous == true,
			AreaStrike = request.AreaStrike == true,
			AppliedDamage = applied,
			TargetIsBoss = target.BossGradeId ~= nil,
		})
	end
	-- Fire 지연 피해가 들어갈 때도 맞은 유닛에 Fire HitImpact 를 터뜨립니다.
	if request.DamageKind == "FireBonus" and applied > 0 then
		fireImpactSerial += 1
		CombatService.playCombatVFX({
			Action = "Impact",
			InstanceId = `fire_{fireImpactSerial}`,
			Position = target.Position,
			ElementType = Enums.ElementTypes.Fire,
			TargetId = target.Id,
		})
	end

	if not isDead and canTrigger then
		StatusEffectService.apply(target.Id, request.StatusEffectId, request.AttackerId)
	end

	local elementPower = request.ElementPower
	local origin = request.Origin
	local facing = request.Facing
	local attackerTeam = request.AttackerTeam
	if canTrigger and attacker ~= nil then
		elementPower = attacker.ElementPower
		origin = attacker.Position
		facing = attacker.FacingDirection
		attackerTeam = attacker.TeamType
	end

	-- STEP 3 체력 반영 후 STEP 4. FireBonus 는 CanTriggerElement=false 라 재발동하지 않습니다.
	ElementService.handleDamageResolved({
		Target = target,
		AttackerId = request.AttackerId,
		AttackerElement = attackerElement,
		TargetElement = target.ElementType,
		ElementPower = elementPower,
		DirectDamage = directDamage,
		DidDealDamage = applied > 0,
		CanTriggerElement = canTrigger,
		TargetAlive = not isDead,
		Origin = origin,
		Facing = facing,
		AttackerTeam = attackerTeam,
	})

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
			IsBoss = unit.BossGradeId ~= nil and unit.BossGradeId > 0,
		}, attackerTeam)
	then
			continue
		end

		if distanceSquaredXZ(center, unit.Position) <= radiusSq then
			table.insert(results, unit)
		end
	end
end

-- 광역 원 밖이어도 이번 공격의 주 대상이면 피해 대상입니다. 타워는 표면 사거리로 공격이 성립하고 중심은 원 밖에 있습니다.
local function acceptsDirectHit(
	unit: UnitManager.SpawnedUnit,
	attackerTeam: Enums.TeamType,
	attackType: Enums.AttackType
): boolean
	if unit.TeamType == nil or unit.Health <= 0 or unit.State == Enums.UnitState.Dead then
		return false
	end
	if not TargetingService.isHostile(attackerTeam, unit.TeamType) then
		return false
	end

	local moveType: Enums.MoveType = if unit.MoveType ~= nil then unit.MoveType else Enums.MoveType.Walk
	return TargetingService.canTarget(attackType, {
		UnitId = unit.Id,
		Position = unit.Position,
		Distance = 0,
		MoveType = moveType,
		TeamType = unit.TeamType,
		IsAirborne = unit.IsAirborne,
		IsBoss = unit.BossGradeId ~= nil and unit.BossGradeId > 0,
	}, attackerTeam)
end

local splashBuffer: { UnitManager.SpawnedUnit } = {}
local meleeImpactSerial = 0
local hitSoundSerial = 0

local function nextHitSoundToken(): string
	hitSoundSerial += 1
	return `hit_{hitSoundSerial}`
end

local function playMeleeHitImpact(attacker: UnitManager.SpawnedUnit, target: UnitManager.SpawnedUnit, scale: number)
	meleeImpactSerial += 1
	local instanceId = `melee_{meleeImpactSerial}`
	-- print(`[HitImpact] unit={attacker.UnitType} attacker={attacker.Id} target={target.Id} element={attacker.ElementType} scale={scale} id={instanceId}`)
	CombatService.playCombatVFX({
		Action = "Impact",
		InstanceId = instanceId,
		Position = target.Position,
		ElementType = attacker.ElementType,
		TargetId = target.Id,
		Scale = scale,
	})
end

local function applyMeleeDamage(attacker: UnitManager.SpawnedUnit, stats: UnitData.UnitStats, primaryTarget: UnitManager.SpawnedUnit)
	if attacker.TeamType == nil then
		return
	end

	local modelStats = UnitModelData.getModel(attacker.UnitType)
	local impactScale = if modelStats ~= nil then modelStats.HitImpact else nil
	local showImpact = impactScale ~= nil and impactScale > 0
	local attackDamage = ElementService.resolveAttackDamage(attacker.Id, attacker.Damage)

	local splashCenter = if stats.DamageType == Enums.DamageType.TargetMulti then primaryTarget.Position else attacker.Position
	local splashRadius = if stats.DamageType == Enums.DamageType.TargetMulti then stats.ProjectileDamageRange else stats.Range
	local soundToken = nextHitSoundToken()
	local areaStrike = strikeIsArea(stats.DamageType, attacker.MoveType)
	local dangerousStrike = strikeIsDanger(attacker, areaStrike)
	if stats.DamageType == Enums.DamageType.Multi or stats.DamageType == Enums.DamageType.TargetMulti then
		collectHostileInRadius(splashCenter, splashRadius, attacker.TeamType, stats.AttackType, splashBuffer)
		if stats.DamageType == Enums.DamageType.Multi and acceptsDirectHit(primaryTarget, attacker.TeamType, stats.AttackType) then
			local included = false
			for _, victim in splashBuffer do
				if victim.Id == primaryTarget.Id then
					included = true
					break
				end
			end
			if not included then
				table.insert(splashBuffer, primaryTarget)
			end
		end
		local effectPosition = splashCenter
		CombatService.playCombatVFX({
			Action = "Area",
			Position = effectPosition,
			Radius = splashRadius,
			ElementType = stats.ElementType,
			TargetId = if stats.DamageType == Enums.DamageType.TargetMulti then primaryTarget.Id else nil,
		})
		for _, victim in splashBuffer do
			dealDamageToUnit({
				Target = victim,
				Amount = attackDamage,
				AttackerId = attacker.Id,
				StatusEffectId = nil,
				ElementType = attacker.ElementType,
				ElementPower = attacker.ElementPower,
				DamageKind = "Direct",
				Origin = attacker.Position,
				Facing = attacker.FacingDirection,
				AttackerTeam = attacker.TeamType,
				SoundToken = soundToken,
				Dangerous = dangerousStrike,
				AreaStrike = areaStrike,
			})
			if showImpact and impactScale ~= nil then
				playMeleeHitImpact(attacker, victim, impactScale)
			end
		end
	else
		dealDamageToUnit({
			Target = primaryTarget,
			Amount = attackDamage,
			AttackerId = attacker.Id,
			StatusEffectId = nil,
			ElementType = attacker.ElementType,
			ElementPower = attacker.ElementPower,
			DamageKind = "Direct",
			Origin = attacker.Position,
			Facing = attacker.FacingDirection,
			AttackerTeam = attacker.TeamType,
			SoundToken = soundToken,
			Dangerous = dangerousStrike,
			AreaStrike = areaStrike,
		})
		if showImpact and impactScale ~= nil then
			playMeleeHitImpact(attacker, primaryTarget, impactScale)
		end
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
	local owner = UnitManager.getUnit(impact.OwnerId)
	local ownerMove = if owner ~= nil then owner.MoveType else impact.OwnerMoveType
	local areaStrike = strikeIsArea(impact.DamageType, ownerMove)
	local dangerousStrike = strikeIsDanger(owner, areaStrike)
	if impact.DamageType == Enums.DamageType.Multi then
		CombatService.playCombatVFX({ Action = "Impact", InstanceId = impact.InstanceId,
			Position = impact.Position, ElementType = impact.VisualElementType,
			TargetId = if impact.ImpactMode == ProjectileEnums.ImpactMode.Target then impact.TargetId else nil })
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
			dealDamageToUnit({
				Target = victim,
				Amount = impact.Damage,
				AttackerId = impact.OwnerId,
				StatusEffectId = impact.StatusEffectId,
				ElementType = impact.ElementType,
				ElementPower = impact.ElementPower,
				DamageKind = "Direct",
				Origin = impact.OwnerPosition,
				Facing = nil,
			AttackerTeam = impact.OwnerTeam,
			SoundToken = impact.InstanceId,
			AttackerMoveType = impact.OwnerMoveType,
			AttackerRangeType = impact.OwnerRangeType,
			Dangerous = dangerousStrike,
			AreaStrike = areaStrike,
		})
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
		Position = impact.Position, ElementType = impact.VisualElementType,
		TargetId = if impact.ImpactMode == ProjectileEnums.ImpactMode.Target then impact.TargetId else nil })
	dealDamageToUnit({
		Target = target,
		Amount = impact.Damage,
		AttackerId = impact.OwnerId,
		StatusEffectId = impact.StatusEffectId,
		ElementType = impact.ElementType,
		ElementPower = impact.ElementPower,
		DamageKind = "Direct",
		Origin = impact.OwnerPosition,
		Facing = nil,
			AttackerTeam = impact.OwnerTeam,
			SoundToken = impact.InstanceId,
			AttackerMoveType = impact.OwnerMoveType,
			AttackerRangeType = impact.OwnerRangeType,
			Dangerous = dangerousStrike,
			AreaStrike = areaStrike,
		})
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
		-- 이동 후 첫 공격도 새 스윙으로 재생합니다. 이전 대기가 공격 클립을 막지 않습니다.
		UnitManager.replayAttackAnimation(attacker)
	end

	attacker.AttackElapsed += deltaTime

	local cycleDuration = UnitData.getAttackCycleDuration(attacker.FireRate)
	local idleTime = UnitData.scaleAttackIdleTime(attacker.BaseFireRate, attacker.FireRate, attacker.AttackIdleTime)
	local animDuration = UnitData.getAttackAnimDuration(attacker.FireRate, idleTime)
	local modelStats = UnitModelData.getModel(attacker.UnitType)
	-- HitTime 은 공격 애니 재생 길이의 비율입니다. 0.5면 애니의 중간에서 데미지가 들어갑니다.
	local hitTime = if modelStats ~= nil then modelStats.HitTime else 0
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
			local strikeStats = stats
			if attacker.BossElementImmune == true then
				local grade = bossGradeOf(attacker)
				local areaDamageRange = if grade ~= nil then grade.AreaDamageRange else 0
				local sheetRadius = if stats.DamageType == Enums.DamageType.Multi and stats.RangeType == Enums.RangeType.Melee
					then stats.Range
					else stats.ProjectileDamageRange
				local damageType, splashRange = BossRules.areaDamage(stats.DamageType, stats.RangeType, sheetRadius, areaDamageRange)
				local copy = table.clone(stats)
				copy.DamageType = damageType :: Enums.DamageType
				if splashRange ~= nil then
					if copy.DamageType == Enums.DamageType.Multi and copy.RangeType == Enums.RangeType.Melee then
						copy.Range = splashRange
					else
						copy.ProjectileDamageRange = splashRange
					end
				end
				copy.AttackType = BossRules.attackType(stats.AttackType) :: Enums.AttackType
				strikeStats = copy
			end
			if strikeStats.RangeType == Enums.RangeType.Melee then
				applyMeleeDamage(attacker, strikeStats, target)
			else
				fireProjectile(attacker, strikeStats, target)
			end
		end
	end

	if attacker.AttackElapsed >= cycleDuration then
		attacker.AttackElapsed = 0
		attacker.DamageAppliedThisSwing = false
		if target ~= nil and isValidLivingTarget(target) and isInAttackRange(attacker.Position, target, attackRangeOf(attacker, stats.Range), 0) then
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
	moverTarget: UnitManager.SpawnedUnit?,
	deltaTime: number
)
	for unitId, pushedPosition in contactPushes do
		local pushee = UnitManager.getUnit(unitId)
		if pushee == nil or pushee.Health <= 0 or pushee.State == Enums.UnitState.Dead then
			continue
		end
		if pushee.State == Enums.UnitState.Stunned then
			continue
		end

		local applied = Vector3.new(pushedPosition.X, pushee.Position.Y, pushedPosition.Z)
		if moverTarget ~= nil then
			applied = clampOutsideCollision(applied, moverTarget, pushee.Position)
		end
		if pushee.TargetId ~= nil then
			local pusheeTarget = UnitManager.getUnit(pushee.TargetId)
			if pusheeTarget ~= nil then
				applied = clampOutsideCollision(applied, pusheeTarget, pushee.Position)
			end
		end
		-- 공격 중 밀림은 사거리 원으로 당기지 않습니다. 당기면 한 프레임에 순간이동합니다.
		if pushee.State == Enums.UnitState.Attacking then
			local slideX = applied.X - pushee.Position.X
			local slideZ = applied.Z - pushee.Position.Z
			local slideDist = math.sqrt(slideX * slideX + slideZ * slideZ)
			local maxSlide = math.max(pushee.MoveSpeed * deltaTime, LOCOMOTION_EPSILON)
			if slideDist > maxSlide and slideDist > 1e-6 then
				local scale = maxSlide / slideDist
				applied = Vector3.new(
					pushee.Position.X + slideX * scale,
					applied.Y,
					pushee.Position.Z + slideZ * scale
				)
			end
		end

		if applied ~= pushee.Position then
			if pushee.MoveType == Enums.MoveType.Fly then
				applied = MovementService.applyFlyAltitude(applied)
			end
			local pushX = applied.X - pushee.Position.X
			local pushZ = applied.Z - pushee.Position.Z
			if
				pushX * pushX + pushZ * pushZ > LOCOMOTION_EPSILON * LOCOMOTION_EPSILON
				and pushee.State ~= Enums.UnitState.Attacking
				and pushee.State ~= Enums.UnitState.Stunned
				and pushee.State ~= Enums.UnitState.Dead
			then
				markLocomotion(pushee.Id)
				UnitManager.setState(pushee, Enums.UnitState.Moving)
			end
			pushee.Position = applied
			syncOccupantPosition(occupants, pushee.Id, pushee.Position)
			MovementService.reserveCurrentSlot(pushee.Id, pushee.Position)
		end
	end
end

local AIM_PART_NAMES = { "UpperTorso", "Torso", "HumanoidRootPart" }

local function collisionVec(position: Vector3): CollisionRules.Vec3
	return { X = position.X, Y = position.Y, Z = position.Z }
end

local function collisionAimPoint(target: UnitManager.SpawnedUnit): Vector3
	local model = target.Model
	if model ~= nil then
		for _, name in AIM_PART_NAMES do
			local found = model:FindFirstChild(name, true)
			if found ~= nil and found:IsA("BasePart") then
				return UnitManager.modelPointToWorld(target, found.Position)
			end
		end
		if model.PrimaryPart ~= nil then
			return UnitManager.modelPointToWorld(target, model.PrimaryPart.Position)
		end
		return UnitManager.getModelCFrame(target).Position
	end
	return target.Position
end

local function readModelScale(model: Model): number
	local ok, scale = pcall(function()
		return model:GetScale()
	end)
	if ok and typeof(scale) == "number" and scale == scale and scale > 0 and scale < math.huge then
		return scale
	end
	return 1
end

local function writeModelScale(model: Model, scale: number)
	local id = model:GetAttribute("MotionId")
	if typeof(id) == "number" then UnitMotionService.setScale(id, scale) end
end

function clearCollision(unitId: number, restore: boolean)
	local dive = collisionDives[unitId]
	if dive == nil then
		return
	end
	collisionDives[unitId] = nil
	if not restore then
		return
	end
	local unit = UnitManager.getUnit(unitId)
	if unit == nil then
		return
	end
	unit.Position = Vector3.new(unit.Position.X, dive.GroundY, unit.Position.Z)
	if unit.Model ~= nil then
		writeModelScale(unit.Model, dive.OriginalScale)
	end
end

function clearAllCollision()
	for unitId in collisionDives do
		clearCollision(unitId, true)
	end
end

local function livingCollisionTarget(targetId: number): UnitManager.SpawnedUnit?
	local target = UnitManager.getUnit(targetId)
	if target == nil or target.Health <= 0 or target.State == Enums.UnitState.Dead then
		return nil
	end
	return target
end

local function detonateCollision(unit: UnitManager.SpawnedUnit, target: UnitManager.SpawnedUnit, stats: UnitData.UnitStats)
	local dive = collisionDives[unit.Id]
	if dive == nil or dive.Detonated or unit.TeamType == nil then
		return
	end
	dive.Detonated = true

	local grade = bossGradeOf(unit)
	local radius = if unit.BossElementImmune == true
		then BossRules.areaRadius(stats.ProjectileDamageRange, if grade ~= nil then grade.AreaDamageRange else 0)
		else stats.ProjectileDamageRange
	local center = target.Position
	local attackType = if unit.BossElementImmune == true
		then BossRules.attackType(stats.AttackType) :: Enums.AttackType
		else stats.AttackType
	collectHostileInRadius(center, radius, unit.TeamType, attackType, splashBuffer)
	local victims: { UnitManager.SpawnedUnit } = {}
	local seen: { [number]: boolean } = {}
	for _, victim in splashBuffer do
		if seen[victim.Id] ~= true and victim.Id ~= unit.Id then
			seen[victim.Id] = true
			table.insert(victims, victim)
		end
	end

	local attackDamage = ElementService.resolveAttackDamage(unit.Id, unit.Damage)
	local attackerId = unit.Id
	local elementType = unit.ElementType
	local elementPower = unit.ElementPower
	local origin = unit.Position
	local facing = unit.FacingDirection
	local attackerTeam = unit.TeamType
	local soundToken = nextHitSoundToken()
	local areaStrike = strikeIsArea(stats.DamageType, unit.MoveType)
	local dangerousStrike = strikeIsDanger(unit, areaStrike)
	CombatService.playCombatVFX({
		Action = "Area",
		Position = center,
		Radius = radius,
		ElementType = stats.ElementType,
		TargetId = target.Id,
	})
	for _, victim in victims do
		if UnitManager.getUnit(victim.Id) == nil or victim.Health <= 0 then
			continue
		end
		dealDamageToUnit({
			Target = victim,
			Amount = attackDamage,
			AttackerId = attackerId,
			StatusEffectId = nil,
			ElementType = elementType,
			ElementPower = elementPower,
			DamageKind = "Direct",
			Origin = origin,
			Facing = facing,
			AttackerTeam = attackerTeam,
			SoundToken = soundToken,
			Dangerous = dangerousStrike,
			AreaStrike = areaStrike,
		})
	end

	if UnitManager.getUnit(unit.Id) == nil or unit.Health <= 0 then
		return
	end
	unit.Health = 0
	UnitManager.syncModelHealth(unit)
	UnitManager.setState(unit, Enums.UnitState.Dead)
	UnitManager.RemoveUnit(unit.Id)
end

local function stepCollisionDive(unit: UnitManager.SpawnedUnit, stats: UnitData.UnitStats, deltaTime: number): boolean
	local dive = collisionDives[unit.Id]
	if dive == nil or dive.Detonated then
		return false
	end
	local target = livingCollisionTarget(dive.TargetId)
	if target == nil then
		clearCollision(unit.Id, true)
		if unit.TeamType ~= nil then
			MovementService.retargetNearestNode(unit.Id, unit.TeamType, unit.Position)
		end
		return false
	end

	local aim = collisionAimPoint(target)
	local nextPoint = CollisionRules.advance(collisionVec(unit.Position), collisionVec(aim), unit.MoveSpeed, deltaTime)
	local nextPosition = Vector3.new(nextPoint.X, nextPoint.Y, nextPoint.Z)
	local moved = (nextPosition - unit.Position).Magnitude > LOCOMOTION_EPSILON
	unit.Position = nextPosition
	UnitManager.setFacingPosition(unit, aim)
	local remaining = CollisionRules.distance(collisionVec(nextPosition), collisionVec(aim))
	if unit.Model ~= nil then
		writeModelScale(unit.Model, dive.OriginalScale * CollisionRules.scaleRatio(dive.StartDistance, remaining))
	end
	applyLocomotionState(unit, moved)
	if CollisionRules.reached(collisionVec(unit.Position), collisionVec(aim)) then
		detonateCollision(unit, target, stats)
	end
	return true
end

local function beginCollisionDive(unit: UnitManager.SpawnedUnit, target: UnitManager.SpawnedUnit)
	local aim = collisionAimPoint(target)
	local startDistance = CollisionRules.distance(collisionVec(unit.Position), collisionVec(aim))
	local originalScale = 1
	if unit.Model ~= nil then
		originalScale = readModelScale(unit.Model)
	end
	collisionDives[unit.Id] = {
		TargetId = target.Id,
		StartDistance = math.max(startDistance, CollisionRules.HitDistance),
		OriginalScale = originalScale,
		GroundY = unit.Position.Y,
		Detonated = false,
	}
	unit.TargetId = target.Id
	MovementService.releaseAttackSlot(unit.Id)
end

local function stepCollision(
	unit: UnitManager.SpawnedUnit,
	stats: UnitData.UnitStats,
	deltaTime: number,
	occupants: { MovementService.Occupant }
)
	unit.AttackElapsed = 0
	unit.DamageAppliedThisSwing = false
	unit.AttackTargetId = nil
	if stepCollisionDive(unit, stats, deltaTime) then
		return
	end

	local target: UnitManager.SpawnedUnit? = nil
	if unit.TargetId ~= nil then
		target = livingCollisionTarget(unit.TargetId)
		if target == nil then
			unit.TargetId = nil
			TargetingService.releaseLockForRescan(unit.Id)
			if unit.TeamType ~= nil then
				MovementService.retargetNearestNode(unit.Id, unit.TeamType, unit.Position)
			end
		end
	end
	if target ~= nil
		and MovementService.isFollowingBridgeRoute(unit.Id)
		and not MovementService.canWalkDirectly(unit.Position, target.Position)
	then
		target = nil
	end
	if target == nil and MovementService.hasReachedLaneEnd(unit.Id) then
		local acquiredId = TargetingService.acquireNearestNow(unit :: any, aggroRadiusOf(unit, stats.AggroRadius))
		if acquiredId == nil then
			acquiredId = TargetingService.acquireNearestObjectiveNow(unit :: any)
		end
		if acquiredId ~= nil then
			target = livingCollisionTarget(acquiredId)
			if target == nil then
				unit.TargetId = nil
			end
		end
	end
	if target == nil and unit.TeamType ~= nil then
		local pathGoal = MovementService.getPathGoalPosition(unit.Id, unit.TeamType, unit.Position)
		local blockerIds = MovementService.findBlockingOccupantIds(unit.Id, unit.Position, pathGoal, occupants)
		for _, blockerId in blockerIds do
			if TargetingService.tryAcquireTarget(unit :: any, blockerId) then
				local acquired = livingCollisionTarget(blockerId)
				if acquired ~= nil then
					target = acquired
					break
				end
			end
		end
	end

	if target ~= nil and CollisionRules.shouldDive(collisionVec(unit.Position), collisionVec(target.Position)) then
		beginCollisionDive(unit, target)
		stepCollisionDive(unit, stats, deltaTime)
		return
	end

	local teamType = unit.TeamType
	if teamType == nil then
		return
	end
	MovementService.releaseAttackSlot(unit.Id)
	local previousPosition = unit.Position
	local newPosition: Vector3
	local towerGoal = if RaidFocusService.isBoss(unit.Id) then RaidFocusService.getTowerGoal() else nil
	if RaidFocusService.isBoss(unit.Id) and towerGoal == nil then
		if unit.State ~= Enums.UnitState.Idle then
			UnitManager.setState(unit, Enums.UnitState.Idle)
		end
		return
	end
	if target ~= nil then
		local chasePosition = if towerGoal ~= nil then towerGoal else target.Position
		newPosition = MovementService.stepToward(
			unit.Position,
			chasePosition,
			unit.MoveSpeed,
			deltaTime,
			Enums.MoveType.Walk,
			occupants,
			unit.Id,
			target.Id,
			nil,
			nil,
			nil
		)
		if (newPosition - previousPosition).Magnitude <= 1e-4 then
			newPosition = MovementService.stepCombatWalk(
				unit.Id,
				teamType,
				unit.Position,
				unit.MoveSpeed,
				deltaTime,
				nil,
				false,
				occupants,
				nil
			)
		end
	else
		newPosition = MovementService.stepCombatWalk(
			unit.Id,
			teamType,
			unit.Position,
			unit.MoveSpeed,
			deltaTime,
			nil,
			false,
			occupants,
			nil
		)
	end
	local moved = (newPosition - previousPosition).Magnitude > LOCOMOTION_EPSILON
	if newPosition.X ~= previousPosition.X or newPosition.Z ~= previousPosition.Z then
		UnitManager.faceMovement(unit, previousPosition, newPosition)
	end
	if moved then
		unit.Position = newPosition
		syncOccupantPosition(occupants, unit.Id, unit.Position)
	end
	applyLocomotionState(unit, moved)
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
	local attackRange = attackRangeOf(unit, stats.Range)
	if moveType == Enums.MoveType.Collision then
		stepCollision(unit, stats, deltaTime, occupants)
		return
	end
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
		local acquiredId = TargetingService.acquireNearestNow(unit :: any, aggroRadiusOf(unit, stats.AggroRadius))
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
		inAttackRange = isInAttackRange(unit.Position, target, attackRange, 0)
	end

	-- 사거리 안 적은 즉시 공격합니다.
	if target == nil or not inAttackRange then
		local nearestId = TargetingService.findNearestInSight(unit :: any, attackRange)
		if nearestId ~= nil then
			local nearest = UnitManager.getUnit(nearestId)
			if nearest ~= nil and isInAttackRange(unit.Position, nearest, attackRange, 0) then
				if TargetingService.tryAcquireTarget(unit :: any, nearestId) then
					target = nearest
					inAttackRange = true
				end
			end
		end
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
	-- 3) 사거리 밖: 타겟 360도 공격 자리로 이동한 뒤 공격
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
		local bossTarget = target.BossGradeId ~= nil
		local overlappingBoss = bossTarget and distanceXZ(unit.Position, target.Position) < target.CollisionRadius
		if inAttackRange and (not bossTarget or overlappingBoss) then
			MovementService.releaseAttackSlot(unit.Id)
			attackInPlace = true
		else
			-- 사거리 밖이면 타겟 주변 360도 중 공격 가능한 빈 자리로 이동합니다.
			local requireWalkable = moveType ~= Enums.MoveType.Fly
			attackPosition = MovementService.getAttackPosition(
				unit.Id,
				target.Id,
				unit.Position,
				target.Position,
				target.CollisionRadius,
				attackRange,
				occupants,
				requireWalkable,
				deltaTime,
				bossTarget,
				stats.RangeType == "Ranged"
			)
			atAttackPosition = MovementService.hasAttackSlot(unit.Id)
				and MovementService.isAtAttackPosition(unit.Position, attackPosition, bossTarget)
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
	if RaidFocusService.isBoss(unit.Id) then
		local towerGoal = RaidFocusService.getTowerGoal()
		if towerGoal == nil then
			MovementService.reserveCurrentSlot(unit.Id, unit.Position)
			if unit.State ~= Enums.UnitState.Idle then
				UnitManager.setState(unit, Enums.UnitState.Idle)
			end
			return
		end
		targetPosition = towerGoal
	end

	if moveType == Enums.MoveType.Walk or moveType == Enums.MoveType.Fire then
		local atLaneEnd = MovementService.hasReachedLaneEnd(unit.Id)

		-- 레인 끝 + 타겟 없음: separation 으로 미세 이동하며 Walk 애니 루프 도는 것 방지
		if atLaneEnd and target == nil and not RaidFocusService.isBoss(unit.Id) then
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
		local flankAllies = attackPosition ~= nil
		if flankAllies then
			MovementService.setSolidAllyDetour(unit.Id, true)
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
				if target ~= nil then collisionBoundary(target, previousPosition) else nil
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
		if flankAllies then
			MovementService.setSolidAllyDetour(unit.Id, false)
		end
		applyContactPushes(contactPushes, occupants, target, deltaTime)
		if target ~= nil then
			newPosition = clampOutsideCollision(newPosition, target, previousPosition)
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
			newPosition = clampOutsideCollision(newPosition, target, previousPosition)
		end

		local moveAmount = (newPosition - previousPosition).Magnitude
		local moved = moveAmount > LOCOMOTION_EPSILON
		if newPosition.X ~= previousPosition.X or newPosition.Z ~= previousPosition.Z then
			UnitManager.faceMovement(unit, previousPosition, newPosition)
		end
		if newPosition ~= unit.Position then
			unit.Position = newPosition
			syncOccupantPosition(occupants, unit.Id, unit.Position)
		end

		-- 막힌 프레임이 끼어도 방금 걷고 있었으면 Walk 를 유지합니다. 오래 멈추면 Idle 입니다.
		applyLocomotionState(unit, moved)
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
			local flankAllies = attackPosition ~= nil
			if flankAllies then
				MovementService.setSolidAllyDetour(unit.Id, true)
			end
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
				if target ~= nil then collisionBoundary(target, previousPosition) else nil
			)
			if flankAllies then
				MovementService.setSolidAllyDetour(unit.Id, false)
			end
			applyContactPushes(contactPushes, occupants, target, deltaTime)
			if target ~= nil then
				newPosition = clampOutsideCollision(newPosition, target, previousPosition)
			end
			local flyStep = Vector3.new(newPosition.X - previousPosition.X, 0, newPosition.Z - previousPosition.Z)
			if flyStep.Magnitude > 0.01 then
				newPosition = MovementService.separatePosition(unit.Id, newPosition, occupants, false, flyStep)
			end
			if target ~= nil then
				newPosition = clampOutsideCollision(newPosition, target, previousPosition)
			end
			newPosition = MovementService.applyFlyAltitude(newPosition)
			local moveAmount = (newPosition - previousPosition).Magnitude
			local moved = moveAmount > LOCOMOTION_EPSILON
			if newPosition.X ~= previousPosition.X or newPosition.Z ~= previousPosition.Z then
				UnitManager.faceMovement(unit, previousPosition, newPosition)
			end
			unit.Position = newPosition
			syncOccupantPosition(occupants, unit.Id, unit.Position)
			applyLocomotionState(unit, moved)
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
		if moveType ~= Enums.MoveType.Walk
			and moveType ~= Enums.MoveType.Fly
			and moveType ~= Enums.MoveType.Fire
			and moveType ~= Enums.MoveType.Collision
		then
			continue
		end
		if moveType == Enums.MoveType.Collision and collisionDives[unit.Id] ~= nil then
			continue
		end

		local unitLayer = MovementService.getOccupancyLayer(moveType)
		if unitLayer ~= layer then
			continue
		end

		local elemental = SmartSummonConfig.isDefensiveElemental(unit.UnitType)
		MovementService.setElementalUnit(unit.Id, elemental)
		table.insert(occupants, {
			Id = unit.Id,
			X = unit.Position.X,
			Z = unit.Position.Z,
			TeamType = unit.TeamType,
			Scale = getUnitModelScale(unit.UnitType),
			State = unit.State,
			Layer = unitLayer,
			Elemental = elemental,
		})
	end

	-- 같은 프레임 내 처리 순서를 안정화
	table.sort(occupants, function(a, b)
		return a.Id < b.Id
	end)

	return occupants
end

local function isPresentationPaused(): boolean
	local state = ReplicatedStorage:FindFirstChild("MatchState")
	return state ~= nil and state:GetAttribute("PresentationPaused") == true
end

local function onHeartbeat(deltaTime: number)
	if not isEnabled or isPresentationPaused() then
		table.clear(movementProgress)
		return
	end

	-- Fire 지연, Slow/Wither 만료, Knockback 은 유닛별 연결 없이 여기서만 진행합니다.
	ElementService.step(deltaTime)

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
			local before = unit.Position
			stepUnit(unit, deltaTime, occupants)
			local mobile = unit.MoveType == Enums.MoveType.Walk or unit.MoveType == Enums.MoveType.Fire or unit.MoveType == Enums.MoveType.Fly
			if not mobile or unit.Health <= 0 or not unit.IsLanded or unit.MoveSpeed <= 0
				or unit.State == Enums.UnitState.Attacking or unit.State == Enums.UnitState.Stunned then
				movementProgress[unit.Id] = nil
			else
				local config = IngameConstants.MovementRecovery
				local previous = movementProgress[unit.Id] or { X = before.X, Z = before.Z, Elapsed = 0, NextRecovery = config.StuckSeconds }
				local progress, recover = MovementProgress.step(previous, unit.Position.X, unit.Position.Z, deltaTime,
					config.StuckSeconds, math.min(config.ProgressStuds, unit.MoveSpeed * 0.3))
				movementProgress[unit.Id] = progress
				if recover then
					MovementService.recoverStuckUnit(unit.Id)
					-- 첫 복구는 같은 타겟의 다른 자리. 계속 막히면 타겟을 풀고 재탐색합니다.
					if progress.Elapsed >= config.StuckSeconds * 2 or unit.TargetId == nil then
						unit.TargetId = nil
						TargetingService.releaseLockForRescan(unit.Id)
						local stats = UnitData.getUnit(unit.UnitType)
						local radius = if stats ~= nil then aggroRadiusOf(unit, stats.AggroRadius) else 0
						if TargetingService.acquireNearestNow(unit :: any, radius) == nil then
							TargetingService.acquireNearestObjectiveNow(unit :: any)
						end
					end
				end
			end
		end
	end

	if not isEnabled then
		return
	end

	for _, unit in UnitManager.AliveUnits do
		if not unit.IsLanded then
			continue
		end
		UnitManager.smoothFacing(unit, deltaTime)
		UnitManager.syncModelAnimation(unit)
	end
end

function CombatService.hasHeartbeat(): boolean
	return heartbeatConnection ~= nil
end

function CombatService.start()
	CombatDiagnostics.init()
	if heartbeatConnection ~= nil then
		return
	end

	ensureRemotes()
	heartbeatConnection = RunService.Heartbeat:Connect(function(dt)
		local diagnosticStart = CombatDiagnostics.beginTick()
		debug.profilebegin("Combat.Simulation")
		onHeartbeat(dt)
		debug.profileend()
		CombatDiagnostics.endTick(diagnosticStart)
	end)
	UnitManager.setStateUpdatesFrozen(false)
	isEnabled = true
	ProjectileService.start()
end

function CombatService.stop()
	table.clear(movementProgress)
	isEnabled = false
	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	ProjectileService.stop()
	clearAllCollision()
	clearCombatVFX()
end

return CombatService
