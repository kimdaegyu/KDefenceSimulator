--!strict
--[[
	UnitManager
	역할: 유닛 인스턴스 생성·생존 관리를 담당합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local UnitData = require(Data:WaitForChild("UnitData"))
local GradeData = require(Data:WaitForChild("GradeData"))
local ConstData = require(Data:WaitForChild("ConstData"))
local FacingUtil = require(Util:WaitForChild("FacingUtil"))
local UnitAnimationUtil = require(Util:WaitForChild("UnitAnimationUtil"))
local StatUtil = require(Util:WaitForChild("StatUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local MovementService = require(Services:WaitForChild("MovementService"))
local UnitModelService = require(Services:WaitForChild("UnitModelService"))
local UnitMotionService = require(Services:WaitForChild("UnitMotionService"))
local UnitPresentationService = require(Services:WaitForChild("UnitPresentationService"))

export type SpawnUnitParams = {
	InstanceId: number,
	UnitType: number,
	Position: Vector3,
	-- 미지정 시 StatUtil(Level) 로 계산. Level 스탯이 있으면 Level 값을 우선합니다.
	MaxHealth: number?,
	MoveType: Enums.MoveType?,
	TeamType: Enums.TeamType?,
	Model: Model?,
	-- 타워 Cylinder 등 충돌 반지름 (XZ). 일반 유닛은 0.
	CollisionRadius: number?,
	-- 미지정 시 Constants.Unit.DefaultLevel 사용
	Level: number?,
	-- true 면 물리적으로 땅에 닿기 전까지 전투/경로 이동을 시작하지 않습니다.
	WaitForLanding: boolean?,
	-- 지정하면 레벨 스탯 대신 이 값을 씁니다. 보스 등급 배율용입니다.
	HealthOverride: number?,
	DamageOverride: number?,
	SpeedOverride: number?,
	AttackSpeedOverride: number?,
	BossElementImmune: boolean?,
	BossGaugeColor: Color3?,
	BossGradeId: number?,
	-- 이 유닛을 소환한 플레이어. 레이드 주시와 타워 파괴 정산에 씁니다.
	OwnerUserId: number?,
	-- 레이드 보스처럼 소환 직후 제자리에 서는 유닛. 첫 상태가 Moving 이면 늦게 받은 클라이언트가 걷기만 재생합니다.
	StartIdle: boolean?,
}

export type SpawnedUnit = {
	Id: number,
	UnitType: number,
	Position: Vector3,
	Health: number,
	MaxHealth: number,
	-- Level 배율만 적용된 기본 스탯. 오오라는 항상 이 값을 기준으로 다시 계산합니다.
	BaseDamage: number,
	ElementType: Enums.ElementType,
	-- 소환 시점 GradeData 속성 강도. 전투 중 시트를 다시 찾지 않습니다.
	ElementPower: number,
	BaseFireRate: number,
	-- 오오라가 반영된 런타임 스탯
	Damage: number,
	DamageReduction: number,
	Level: number,
	MoveType: Enums.MoveType?,
	TeamType: Enums.TeamType?,
	State: Enums.UnitState,
	Model: Model?,
	TargetId: number?,
	-- 런타임 FireRate (버프 적용 가능). 초 단위 공격 주기(AttackSpeed).
	FireRate: number,
	-- 공격 애니 종료 후 다음 공격까지 가만히 대기하는 시간(초)
	AttackIdleTime: number,
	AttackElapsed: number,
	DamageAppliedThisSwing: boolean,
	AttackTargetId: number?,
	IsAirborne: boolean?,
	IsLanded: boolean,
	MoveSpeed: number,
	BaseMoveSpeed: number,
	-- 데드존을 통과한 목표 방향. 시각 방향은 이 값으로 보간합니다.
	TargetFacing: Vector3,
	-- 모델이 바라보는 XZ 단위 방향. Fly 의 pitch 는 sync 시점에 적용합니다.
	FacingDirection: Vector3,
	-- XZ 충돌 반지름. 공격 사거리는 (중심거리 - CollisionRadius) 기준.
	CollisionRadius: number,
	-- 속성 부가 효과(화염 보너스, 슬로우, 스턴, 약화, 넉백)를 받지 않습니다.
	BossElementImmune: boolean?,
	-- BossGradeDataSheet.Id. 사거리·광역·시야는 이 등급 행을 봅니다.
	BossGradeId: number?,
	OwnerUserId: number?,
}

local UnitManager = {}

UnitManager.AliveUnits = {} :: { SpawnedUnit }

local unitsById: { [number]: SpawnedUnit } = {}
local unitRemovedCallbacks: { (SpawnedUnit) -> () } = {}
local stateUpdatesFrozen = false
local nextInstanceId = 0
-- 한 프레임 이동량이 작은 유닛도 진행 방향이 모이면 몸을 돌립니다.
local MOVE_FACING_DISTANCE = 0.2
local pendingMoveX: { [number]: number } = {}
local pendingMoveZ: { [number]: number } = {}

function UnitManager.init()
	UnitMotionService.reset(true)
	UnitPresentationService.reset()
	table.clear(UnitManager.AliveUnits)
	table.clear(unitsById)
	table.clear(pendingMoveX)
	table.clear(pendingMoveZ)
	stateUpdatesFrozen = false
	nextInstanceId = 0

	local elementServiceModule = Services:FindFirstChild("ElementService")
	if elementServiceModule ~= nil and elementServiceModule:IsA("ModuleScript") then
		local ElementService = require(elementServiceModule)
		ElementService.clearAll()
	end
end

function UnitManager.allocateInstanceId(): number
	nextInstanceId += 1
	return nextInstanceId
end

function UnitManager.onUnitRemoved(callback: (SpawnedUnit) -> ())
	table.insert(unitRemovedCallbacks, callback)
end

local function notifyUnitRemoved(unit: SpawnedUnit)
	for _, callback in unitRemovedCallbacks do
		-- 타겟/전투 상태 정리는 다음 프레임으로 미루지 않고 제거와 같은 흐름에서 완료합니다.
		local success, err = pcall(function(): nil
			callback(unit)
			return nil
		end)
		if not success then
			warn(`[UnitManager] Unit removal callback failed for '{unit.Id}': {err}`)
		end
	end
end

function UnitManager.getUnit(instanceId: number): SpawnedUnit?
	return unitsById[instanceId]
end

local function syncAttackDuration(unit: SpawnedUnit)
	local model = unit.Model
	if model == nil then
		return
	end

	local idleTime = UnitData.scaleAttackIdleTime(unit.BaseFireRate, unit.FireRate, unit.AttackIdleTime)
	model:SetAttribute("AttackDuration", UnitData.getAttackAnimDuration(unit.FireRate, idleTime))
end

function UnitManager.setState(unit: SpawnedUnit, state: Enums.UnitState)
	if stateUpdatesFrozen and state ~= Enums.UnitState.Idle then
		return
	end

	if unit.State == state then
		-- 모델 Attribute 가 어긋난 경우에도 Idle 고정이 보이도록 맞춤
		local model = unit.Model
		if model ~= nil and model:GetAttribute("UnitState") ~= state then
			model:SetAttribute("UnitState", state)
		end
		return
	end

	local previousState = unit.State
	unit.State = state
	local model = unit.Model
	if model ~= nil then
		if state == Enums.UnitState.Attacking then
			syncAttackDuration(unit)
		elseif previousState == Enums.UnitState.Attacking then
			UnitModelService.restoreHandToolGrip(model)
		end
		model:SetAttribute("UnitState", state)
	end
end

-- 매치 종료 등: 서버 상태와 모델 Attribute 를 무조건 동기화
function UnitManager.forceState(unit: SpawnedUnit, state: Enums.UnitState)
	local previousState = unit.State
	unit.State = state
	local model = unit.Model
	if model ~= nil then
		if state == Enums.UnitState.Attacking then
			syncAttackDuration(unit)
		elseif previousState == Enums.UnitState.Attacking then
			UnitModelService.restoreHandToolGrip(model)
		end
		model:SetAttribute("UnitState", state)
	end
end

function UnitManager.setStateUpdatesFrozen(frozen: boolean)
	stateUpdatesFrozen = frozen
end

-- AttackSpeed 주기마다 공격 애니를 1회 다시 재생합니다.
-- Idle↔Attacking 토글은 복제 합쳐짐으로 클라이언트가 변화를 못 볼 수 있어 AttackSwing 카운터를 사용합니다.
function UnitManager.replayAttackAnimation(unit: SpawnedUnit)
	if stateUpdatesFrozen then
		return
	end

	local model = unit.Model
	if model == nil then
		return
	end

	unit.State = Enums.UnitState.Attacking
	syncAttackDuration(unit)

	if model:GetAttribute("UnitState") ~= Enums.UnitState.Attacking then
		model:SetAttribute("UnitState", Enums.UnitState.Attacking)
	end

	local swing = model:GetAttribute("AttackSwing")
	local nextSwing = if typeof(swing) == "number" then swing + 1 else 1
	local targetId = unit.AttackTargetId
	model:SetAttribute("AttackTargetId", if typeof(targetId) == "number" then targetId else 0)
	-- 스윙 번호보다 먼저 둡니다. 클라이언트가 클립을 받을 때 서버 경과 시각으로 맞춥니다.
	model:SetAttribute("AttackSwingAt", Workspace:GetServerTimeNow())
	model:SetAttribute("AttackSwing", nextSwing)
end

function UnitManager.setFireRate(unit: SpawnedUnit, fireRate: number)
	unit.FireRate = math.max(0.05, fireRate)
	if unit.Model ~= nil then
		unit.Model:SetAttribute("FireRate", unit.FireRate)
	end
	if unit.State == Enums.UnitState.Attacking then
		syncAttackDuration(unit)
	end
end

function UnitManager.setDamage(unit: SpawnedUnit, damage: number)
	unit.Damage = math.max(0, math.ceil(damage))
	if unit.Model ~= nil then
		unit.Model:SetAttribute("Damage", unit.Damage)
	end
end

function UnitManager.setDamageReduction(unit: SpawnedUnit, percent: number)
	unit.DamageReduction = math.max(0, percent)
	if unit.Model ~= nil then
		unit.Model:SetAttribute("DamageReduction", unit.DamageReduction)
	end
end

function UnitManager.setMoveSpeed(unit: SpawnedUnit, moveSpeed: number)
	unit.MoveSpeed = math.max(0, moveSpeed)
	if unit.Model ~= nil then
		unit.Model:SetAttribute("MoveSpeed", unit.MoveSpeed)
	end
end

local function getFlatFacing(direction: Vector3): Vector3
	local flat = Vector3.new(direction.X, 0, direction.Z)
	if flat.Magnitude > 1e-4 then
		return flat.Unit
	end
	return Vector3.new(0, 0, -1)
end

local function buildFlyMoveCFrame(position: Vector3, facingDirection: Vector3): CFrame
	local lookTarget = position + getFlatFacing(facingDirection)
	return CFrame.lookAt(position, lookTarget)
		* CFrame.Angles(math.rad(IngameConstants.Fly.MovePitchDegrees), 0, 0)
end

local function buildFlyAttackCFrame(
	position: Vector3,
	targetPosition: Vector3,
	facingDirection: Vector3,
	lookDownAtGround: boolean
): CFrame
	local lookPoint = targetPosition
	if lookDownAtGround then
		-- 지상 유닛/타워는 하늘에서 아래를 내려 봅니다. 타워가 더 높아 위를 보지 않게 Y 를 제한합니다.
		lookPoint = Vector3.new(
			targetPosition.X,
			math.min(targetPosition.Y, position.Y - 1),
			targetPosition.Z
		)
	end

	local delta = lookPoint - position
	local flat = Vector3.new(delta.X, 0, delta.Z)
	if flat.Magnitude < 0.05 then
		return buildFlyMoveCFrame(position, facingDirection)
	end

	return CFrame.lookAt(position, lookPoint)
end

local function getFlyLookTarget(unit: SpawnedUnit): (Vector3?, boolean)
	if unit.State ~= Enums.UnitState.Attacking then
		return nil, false
	end

	local targetId = unit.AttackTargetId or unit.TargetId
	if targetId == nil then
		return nil, false
	end

	local target = unitsById[targetId]
	if target == nil or target.Health <= 0 then
		return nil, false
	end

	return target.Position, target.MoveType ~= Enums.MoveType.Fly
end

-- 공격 클립이 재생되는 동안만 Yaw 에 Anim_AttackY(도)를 더합니다. 대기 동작으로 넘어가면 원복됩니다.
local function applyAttackYaw(unit: SpawnedUnit, pose: CFrame): CFrame
	if unit.State ~= Enums.UnitState.Attacking then
		return pose
	end

	local model = unit.Model
	if model == nil then
		return pose
	end

	local degrees = model:GetAttribute("Anim_AttackY")
	if typeof(degrees) ~= "number" or degrees == 0 then
		return pose
	end

	local duration = model:GetAttribute("AttackDuration")
	if typeof(duration) ~= "number" or duration <= 0 or unit.AttackElapsed >= duration then
		return pose
	end

	local pitch, yaw, roll = pose:ToEulerAnglesYXZ()
	return CFrame.new(pose.Position) * CFrame.fromEulerAnglesYXZ(pitch, yaw + math.rad(degrees), roll)
end

local function buildUnitModelCFrame(unit: SpawnedUnit, position: Vector3): CFrame
	local pose: CFrame
	if unit.MoveType == Enums.MoveType.Fly then
		local hoverPosition = MovementService.applyFlyAltitude(position)
		local targetPosition, lookDownAtGround = getFlyLookTarget(unit)
		if targetPosition ~= nil then
			pose = buildFlyAttackCFrame(hoverPosition, targetPosition, unit.FacingDirection, lookDownAtGround)
		else
			pose = buildFlyMoveCFrame(hoverPosition, unit.FacingDirection)
		end
	else
		local facingDirection = unit.FacingDirection
		if facingDirection.Magnitude > 1e-4 then
			pose = CFrame.lookAt(position, position + facingDirection)
		else
			local model = unit.Model
			if model ~= nil then
				local pivot = model:GetPivot()
				pose = CFrame.new(position) * (pivot - pivot.Position)
			else
				pose = CFrame.new(position)
			end
		end
	end

	return applyAttackYaw(unit, pose)
end

function UnitManager.getModelCFrame(unit: SpawnedUnit): CFrame
	local position = unit.Position
	if (unit.MoveType == Enums.MoveType.Base or unit.MoveType == Enums.MoveType.Fix) and unit.Model ~= nil then
		position = unit.Model:GetPivot().Position
	end
	return buildUnitModelCFrame(unit, position)
end

-- 모델은 서버에서 이동시키지 않으므로 부착물의 로컬 좌표를 판정 좌표로 변환합니다.
function UnitManager.modelPointToWorld(unit: SpawnedUnit, point: Vector3): Vector3
	local model = unit.Model
	if model == nil then return point end
	return UnitManager.getModelCFrame(unit):PointToWorldSpace(model:GetPivot():PointToObjectSpace(point))
end

-- 순간이동은 반드시 이 API를 사용해 보간 이력을 끊습니다. 일반 이동/넉백은 Position을 갱신합니다.
function UnitManager.teleport(unit: SpawnedUnit, position: Vector3)
	unit.Position = position
	UnitMotionService.teleport(unit.Id)
end

local rotationDeadzoneCos: number? = nil
local rotationSmoothSpeed: number? = nil

local function getRotationTuning(): (number, number)
	if rotationDeadzoneCos ~= nil and rotationSmoothSpeed ~= nil then
		return rotationDeadzoneCos, rotationSmoothSpeed
	end

	local degrees = ConstData.getNumber("UnitRotationDeadzoneDegree")
	local speed = ConstData.getNumber("UnitRotationSmoothSpeed")
	if degrees == nil or speed == nil then
		error("[UnitManager] Const.xlsx 에 UnitRotationDeadzoneDegree / UnitRotationSmoothSpeed 가 없습니다.")
	end

	rotationDeadzoneCos = FacingUtil.deadzoneCosine(degrees)
	rotationSmoothSpeed = speed
	return rotationDeadzoneCos, rotationSmoothSpeed
end

local function applyDesiredFacing(unit: SpawnedUnit, desiredX: number, desiredZ: number)
	local currentX, currentZ = FacingUtil.normalizeXZ(unit.TargetFacing.X, unit.TargetFacing.Z)
	if currentX == nil or currentZ == nil then
		unit.TargetFacing = Vector3.new(desiredX, 0, desiredZ)
		return
	end

	local deadzoneCos = getRotationTuning()
	local dot = currentX * desiredX + currentZ * desiredZ
	if FacingUtil.shouldReplaceFacing(dot, deadzoneCos) then
		unit.TargetFacing = Vector3.new(desiredX, 0, desiredZ)
	end
end

-- 목표 지점 방향으로 TargetFacing 만 갱신합니다. 몸 방향은 smoothFacing 이 따라갑니다.
function UnitManager.setFacingPosition(unit: SpawnedUnit, targetPosition: Vector3)
	if unit.State == Enums.UnitState.Stunned then
		return
	end

	local desiredX, desiredZ = FacingUtil.normalizeXZ(
		targetPosition.X - unit.Position.X,
		targetPosition.Z - unit.Position.Z
	)
	if desiredX == nil or desiredZ == nil then
		return
	end

	pendingMoveX[unit.Id] = nil
	pendingMoveZ[unit.Id] = nil
	applyDesiredFacing(unit, desiredX, desiredZ)
end

-- 실제 이동 벡터가 모이면 Yaw 목표를 진행 방향으로 바꿉니다.
function UnitManager.faceMovement(unit: SpawnedUnit, fromPosition: Vector3, toPosition: Vector3)
	if unit.State == Enums.UnitState.Stunned or unit.State == Enums.UnitState.Dead then
		return
	end

	local nextX, nextZ, directionX, directionZ = FacingUtil.accumulateMove(
		pendingMoveX[unit.Id] or 0,
		pendingMoveZ[unit.Id] or 0,
		toPosition.X - fromPosition.X,
		toPosition.Z - fromPosition.Z,
		MOVE_FACING_DISTANCE
	)
	if directionX == nil or directionZ == nil then
		pendingMoveX[unit.Id] = nextX
		pendingMoveZ[unit.Id] = nextZ
		return
	end

	pendingMoveX[unit.Id] = nil
	pendingMoveZ[unit.Id] = nil
	applyDesiredFacing(unit, directionX, directionZ)
end

function UnitManager.smoothFacing(unit: SpawnedUnit, deltaTime: number)
	if unit.State == Enums.UnitState.Stunned or unit.State == Enums.UnitState.Dead then
		return
	end

	local currentX, currentZ = FacingUtil.normalizeXZ(unit.FacingDirection.X, unit.FacingDirection.Z)
	local targetX, targetZ = FacingUtil.normalizeXZ(unit.TargetFacing.X, unit.TargetFacing.Z)
	if currentX == nil or currentZ == nil or targetX == nil or targetZ == nil then
		return
	end

	local dot = currentX * targetX + currentZ * targetZ
	if dot > 0.9999 then
		if unit.FacingDirection.X ~= targetX or unit.FacingDirection.Z ~= targetZ then
			unit.FacingDirection = Vector3.new(targetX, 0, targetZ)
		end
		return
	end

	local _, smoothSpeed = getRotationTuning()
	local blendedX, blendedZ = FacingUtil.blendYaw(
		currentX,
		currentZ,
		targetX,
		targetZ,
		FacingUtil.smoothAlpha(smoothSpeed, deltaTime)
	)
	unit.FacingDirection = Vector3.new(blendedX, 0, blendedZ)
end

function UnitManager.syncModelAnimation(unit: SpawnedUnit)
	local model = unit.Model
	if model == nil or not UnitModelService.replicatesModel(model) then
		return
	end

	UnitAnimationUtil.ensureStateAnimation(model, unit.State)
end

function UnitManager.syncModelHealth(unit: SpawnedUnit)
	local model = unit.Model
	if model == nil then
		return
	end

	model:SetAttribute("Health", unit.Health)
	model:SetAttribute("MaxHealth", unit.MaxHealth)
end

function UnitManager.SpawnUnit(params: SpawnUnitParams): SpawnedUnit?
	local unitStats = UnitData.getUnit(params.UnitType)
	local model: Model? = params.Model

	if model == nil and unitStats ~= nil then
		model = UnitModelService.spawnUnitModel(params.UnitType, params.Position, params.InstanceId)
	end

	local moveType: Enums.MoveType? = params.MoveType
	if moveType == nil and unitStats ~= nil then
		moveType = unitStats.MoveType
	end

	local level = params.Level or Constants.Unit.DefaultLevel
	local levelStats = StatUtil.getUnitStats(params.UnitType, level)
	local combat = StatUtil.resolveCombatStats(params.UnitType, level)

	local maxHealth: number
	local damage = 0
	if levelStats ~= nil and combat ~= nil then
		maxHealth = combat.Hp
		damage = combat.Damage
	elseif unitStats ~= nil and combat ~= nil then
		maxHealth = params.MaxHealth or combat.Hp
		damage = combat.Damage
	else
		maxHealth = params.MaxHealth or 1
	end

	local moveSpeed = MovementService.getDefaultMoveSpeed()
	if unitStats ~= nil then
		moveSpeed = unitStats.Speed
	end
	local fireRate = if unitStats ~= nil then unitStats.AttackSpeed else 1
	if params.HealthOverride ~= nil then
		maxHealth = params.HealthOverride
	end
	if params.DamageOverride ~= nil then
		damage = params.DamageOverride
	end
	if params.SpeedOverride ~= nil then
		moveSpeed = params.SpeedOverride
	end
	if params.AttackSpeedOverride ~= nil then
		fireRate = params.AttackSpeedOverride
	end

	local facingDirection = Vector3.new(0, 0, -1)
	if model ~= nil then
		local lookVector = model:GetPivot().LookVector
		local flatLook = Vector3.new(lookVector.X, 0, lookVector.Z)
		if flatLook.Magnitude > 1e-4 then
			facingDirection = flatLook.Unit
		end
	end

	local elementType = if unitStats ~= nil then unitStats.ElementType else Enums.ElementTypes.None
	local elementPower = if unitStats ~= nil then GradeData.getElementValue(unitStats.Grade, elementType) else 0

	local isTower = moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix
	local spawnState = if isTower or params.StartIdle == true then Enums.UnitState.Idle else Enums.UnitState.Moving
	local isFly = moveType == Enums.MoveType.Fly
	local spawnPosition = params.Position
	if isFly then
		spawnPosition = MovementService.applyFlyAltitude(params.Position)
		if model ~= nil then
			local yawDegrees = math.deg(math.atan2(-facingDirection.X, -facingDirection.Z))
			UnitModelService.placeUnitInAir(model, spawnPosition.X, spawnPosition.Z, yawDegrees)
		end
	end

	local spawnedUnit: SpawnedUnit = {
		Id = params.InstanceId,
		UnitType = params.UnitType,
		Position = spawnPosition,
		Health = maxHealth,
		MaxHealth = maxHealth,
		BaseDamage = damage,
		ElementType = elementType,
		ElementPower = elementPower,
		BaseFireRate = fireRate,
		Damage = damage,
		DamageReduction = 0,
		Level = level,
		MoveType = moveType,
		TeamType = params.TeamType,
		State = spawnState,
		Model = model,
		TargetId = nil,
		FireRate = fireRate,
		AttackIdleTime = if unitStats ~= nil then unitStats.AttackIdleTime else 0.3,
		AttackElapsed = 0,
		DamageAppliedThisSwing = false,
		AttackTargetId = nil,
		IsAirborne = isFly,
		IsLanded = isFly or params.WaitForLanding ~= true,
		MoveSpeed = moveSpeed,
		BaseMoveSpeed = moveSpeed,
		TargetFacing = facingDirection,
		FacingDirection = facingDirection,
		CollisionRadius = params.CollisionRadius or 0,
		BossElementImmune = if params.BossElementImmune == true then true else nil,
		BossGradeId = if typeof(params.BossGradeId) == "number" and params.BossGradeId > 0
			then math.floor(params.BossGradeId)
			else nil,
		OwnerUserId = params.OwnerUserId,
	}

	if model ~= nil then
		model:SetAttribute("UnitState", spawnState)
		model:SetAttribute("UnitLevel", level)
		model:SetAttribute("Health", maxHealth)
		model:SetAttribute("MaxHealth", maxHealth)
		model:SetAttribute("Damage", damage)
		model:SetAttribute("ElementType", spawnedUnit.ElementType)
		model:SetAttribute("FireRate", spawnedUnit.FireRate)
		model:SetAttribute("DamageReduction", 0)
		model:SetAttribute("MoveSpeed", moveSpeed)
		model:SetAttribute("IsLanded", spawnedUnit.IsLanded)
		if moveType ~= nil then
			model:SetAttribute("MoveType", moveType)
		end
		if params.TeamType ~= nil then
			model:SetAttribute("TeamType", params.TeamType)
		end
		if params.OwnerUserId ~= nil then
			model:SetAttribute("OwnerUserId", params.OwnerUserId)
		end
		if spawnedUnit.BossElementImmune == true then
			model:SetAttribute("IsBoss", true)
			if typeof(params.BossGradeId) == "number" and params.BossGradeId > 0 then
				model:SetAttribute("BossGrade", math.floor(params.BossGradeId))
			end
		else
			model:SetAttribute("IsBoss", nil)
			model:SetAttribute("IsRaidBoss", nil)
			model:SetAttribute("BossGrade", nil)
		end
		if typeof(params.BossGaugeColor) == "Color3" then
			model:SetAttribute("BossGaugeColor", params.BossGaugeColor)
		else
			model:SetAttribute("BossGaugeColor", nil)
		end
	end

	if spawnedUnit.IsLanded and (
		moveType == Enums.MoveType.Walk
		or moveType == Enums.MoveType.Fire
		or moveType == Enums.MoveType.Collision
	) then
		MovementService.registerUnitPathOrigin(
			spawnedUnit.Id,
			spawnedUnit.Position,
			spawnedUnit.UnitType,
			spawnedUnit.TeamType
		)
	end

	if model ~= nil and model:GetAttribute("AreaThemeAppearance") == true and UnitModelService.clientVisualsActive() then
		model.Parent = UnitModelService.getUnitsFolder()
	end

	if model ~= nil and UnitModelService.replicatesModel(model) then
		-- 전투 틱 전에도 포즈가 비지 않게, 타워는 Idle, 그 외는 Walk 를 바로 재생합니다.
		-- 클라이언트 표시 모델은 복제되지 않으므로 여기서 트랙을 재생하지 않습니다.
		UnitAnimationUtil.ensureStateAnimation(model, spawnState)
		UnitAnimationUtil.warmStateAnimation(model, Enums.UnitState.Attacking)
	end

	unitsById[spawnedUnit.Id] = spawnedUnit
	table.insert(UnitManager.AliveUnits, spawnedUnit)
	MovementService.setOccupancyLayer(spawnedUnit.Id, MovementService.getOccupancyLayer(moveType))
	if model ~= nil then
		UnitMotionService.register(spawnedUnit.Id, model, function()
			return UnitManager.getModelCFrame(spawnedUnit)
		end, function()
			return spawnedUnit.IsLanded and spawnedUnit.Health > 0
		end)
		UnitPresentationService.track(model, spawnedUnit.Id, spawnedUnit.UnitType)
	end
	return spawnedUnit
end

function UnitManager.updateLanding(unit: SpawnedUnit): boolean
	if unit.IsLanded then
		return true
	end

	if unit.MoveType == Enums.MoveType.Collision then
		unit.IsLanded = true
		unit.IsAirborne = false
		if unit.Model ~= nil then
			unit.Model:SetAttribute("IsLanded", true)
		end
		MovementService.registerUnitPathOrigin(unit.Id, unit.Position, unit.UnitType, unit.TeamType)
		return true
	end

	if unit.MoveType == Enums.MoveType.Fly then
		unit.Position = MovementService.applyFlyAltitude(unit.Position)
		unit.IsLanded = true
		unit.IsAirborne = true
		if unit.Model ~= nil then
			unit.Model:SetAttribute("IsLanded", true)
		end
		return true
	end

	local model = unit.Model
	if model == nil then
		unit.IsLanded = true
		return true
	end

	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.FloorMaterial == Enum.Material.Air then
		return false
	end

	unit.Position = model:GetPivot().Position
	unit.IsLanded = true
	model:SetAttribute("IsLanded", true)

	local moveType = unit.MoveType
	if moveType == Enums.MoveType.Walk or moveType == Enums.MoveType.Fire or moveType == Enums.MoveType.Collision then
		MovementService.registerUnitPathOrigin(unit.Id, unit.Position, unit.UnitType, unit.TeamType)
	end
	return true
end

function UnitManager.RemoveUnit(instanceId: number): boolean
	for index, unit in UnitManager.AliveUnits do
		if unit.Id == instanceId then
			if unit.MoveType == Enums.MoveType.Base then
				MovementService.releaseBasePoint(unit.Id)
			end

			local model = unit.Model
			if not unit.IsLanded and model ~= nil and model.Parent ~= nil then
				unit.Position = model:GetPivot().Position
			end

			UnitMotionService.remove(unit.Id)
			UnitPresentationService.untrack(unit.Id, unit.Model)
			MovementService.clearUnitPath(unit.Id)
			pendingMoveX[unit.Id] = nil
			pendingMoveZ[unit.Id] = nil
			UnitModelService.destroyUnitModel(unit.Model)
			unitsById[instanceId] = nil
			table.remove(UnitManager.AliveUnits, index)
			notifyUnitRemoved(unit)
			return true
		end
	end

	return false
end

function UnitManager.onUnitDefeated(unitId: number)
	UnitManager.RemoveUnit(unitId)
end

function UnitManager.clearAll()
	local ids = {}
	for _, unit in UnitManager.AliveUnits do
		table.insert(ids, unit.Id)
	end
	for _, id in ids do
		UnitManager.RemoveUnit(id)
	end
end

function UnitManager.removeUnitsByTeam(teamType: Enums.TeamType)
	local ids = {}
	for _, unit in UnitManager.AliveUnits do
		if unit.TeamType == teamType then
			table.insert(ids, unit.Id)
		end
	end

	for _, id in ids do
		UnitManager.RemoveUnit(id)
	end
end

return UnitManager
