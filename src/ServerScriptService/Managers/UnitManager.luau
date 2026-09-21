--!strict
--[[
	UnitManager
	역할: 유닛 인스턴스 생성·생존 관리를 담당합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local UnitData = require(Data:WaitForChild("UnitData"))
local StatUtil = require(Util:WaitForChild("StatUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local MovementService = require(Services:WaitForChild("MovementService"))
local UnitModelService = require(Services:WaitForChild("UnitModelService"))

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
	-- 모델이 바라보는 XZ 단위 방향. Fly 의 pitch 는 sync 시점에 적용합니다.
	FacingDirection: Vector3,
	-- XZ 충돌 반지름. 공격 사거리는 (중심거리 - CollisionRadius) 기준.
	CollisionRadius: number,
}

local UnitManager = {}

UnitManager.AliveUnits = {} :: { SpawnedUnit }

local unitsById: { [number]: SpawnedUnit } = {}
local unitRemovedCallbacks: { (SpawnedUnit) -> () } = {}
local stateUpdatesFrozen = false
local nextInstanceId = 0

function UnitManager.init()
	table.clear(UnitManager.AliveUnits)
	table.clear(unitsById)
	stateUpdatesFrozen = false
	nextInstanceId = 0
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

	model:SetAttribute("AttackDuration", UnitData.getAttackAnimDuration(unit.FireRate, unit.AttackIdleTime))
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

local function buildUnitModelCFrame(unit: SpawnedUnit, position: Vector3): CFrame
	if unit.MoveType == Enums.MoveType.Fly then
		local hoverPosition = MovementService.applyFlyAltitude(position)
		local targetPosition, lookDownAtGround = getFlyLookTarget(unit)
		if targetPosition ~= nil then
			return buildFlyAttackCFrame(hoverPosition, targetPosition, unit.FacingDirection, lookDownAtGround)
		end
		return buildFlyMoveCFrame(hoverPosition, unit.FacingDirection)
	end

	local facingDirection = unit.FacingDirection
	if facingDirection.Magnitude > 1e-4 then
		return CFrame.lookAt(position, position + facingDirection)
	end

	local model = unit.Model
	if model ~= nil then
		local pivot = model:GetPivot()
		return CFrame.new(position) * (pivot - pivot.Position)
	end

	return CFrame.new(position)
end

function UnitManager.syncModelPosition(unit: SpawnedUnit)
	local model = unit.Model
	if model == nil then
		return
	end

	-- Base/Fix 는 배치 시 맞춘 높이를 유지합니다. unit.Position.Y(타워 스탠드 Y 등)로 Pivot 하면 공중으로 뜹니다.
	if unit.MoveType == Enums.MoveType.Base or unit.MoveType == Enums.MoveType.Fix then
		UnitManager.syncModelFacing(unit)
		return
	end

	model:PivotTo(buildUnitModelCFrame(unit, unit.Position))
end

function UnitManager.syncModelFacing(unit: SpawnedUnit)
	local model = unit.Model
	if model == nil then
		return
	end

	local facingDirection = unit.FacingDirection
	if facingDirection.Magnitude <= 1e-4 and unit.MoveType ~= Enums.MoveType.Fly then
		return
	end

	local pivotPosition = model:GetPivot().Position
	-- 지상/타워는 비행 고도(Y=5)로 올리지 않습니다. 한 번 들리면 GetPivot 이 그 높이를 유지합니다.
	if unit.MoveType ~= Enums.MoveType.Fly then
		local flyHeight = IngameConstants.Fly.Height
		if math.abs(pivotPosition.Y - flyHeight) <= 0.25 and math.abs(unit.Position.Y - flyHeight) > 0.5 then
			pivotPosition = Vector3.new(pivotPosition.X, unit.Position.Y, pivotPosition.Z)
		end
	end
	model:PivotTo(buildUnitModelCFrame(unit, pivotPosition))
end

function UnitManager.setFacingPosition(unit: SpawnedUnit, targetPosition: Vector3)
	local direction = Vector3.new(
		targetPosition.X - unit.Position.X,
		0,
		targetPosition.Z - unit.Position.Z
	)
	if direction.Magnitude <= 1e-4 then
		return
	end

	unit.FacingDirection = direction.Unit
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

	local maxHealth: number
	local damage = 0
	if levelStats ~= nil then
		maxHealth = levelStats.Hp
		damage = levelStats.Damage
	elseif unitStats ~= nil then
		maxHealth = params.MaxHealth or unitStats.Hp
		damage = unitStats.Damage
	else
		maxHealth = params.MaxHealth or 1
	end

	local moveSpeed = MovementService.getDefaultMoveSpeed()
	if unitStats ~= nil then
		moveSpeed = unitStats.Speed
	end

	local facingDirection = Vector3.new(0, 0, -1)
	if model ~= nil then
		local lookVector = model:GetPivot().LookVector
		local flatLook = Vector3.new(lookVector.X, 0, lookVector.Z)
		if flatLook.Magnitude > 1e-4 then
			facingDirection = flatLook.Unit
		end
	end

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
		ElementType = if unitStats ~= nil then unitStats.ElementType else Enums.ElementTypes.None,
		BaseFireRate = if unitStats ~= nil then unitStats.AttackSpeed else 1,
		Damage = damage,
		DamageReduction = 0,
		Level = level,
		MoveType = moveType,
		TeamType = params.TeamType,
		State = Enums.UnitState.Idle,
		Model = model,
		TargetId = nil,
		FireRate = if unitStats ~= nil then unitStats.AttackSpeed else 1,
		AttackIdleTime = if unitStats ~= nil then unitStats.AttackIdleTime else 0.3,
		AttackElapsed = 0,
		DamageAppliedThisSwing = false,
		AttackTargetId = nil,
		IsAirborne = isFly,
		IsLanded = isFly or params.WaitForLanding ~= true,
		MoveSpeed = moveSpeed,
		FacingDirection = facingDirection,
		CollisionRadius = params.CollisionRadius or 0,
	}

	if model ~= nil then
		model:SetAttribute("UnitState", Enums.UnitState.Idle)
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
	end

	if spawnedUnit.IsLanded and (moveType == Enums.MoveType.Walk or moveType == Enums.MoveType.Fire) then
		MovementService.registerUnitPathOrigin(
			spawnedUnit.Id,
			spawnedUnit.Position,
			spawnedUnit.UnitType,
			spawnedUnit.TeamType
		)
	end

	unitsById[spawnedUnit.Id] = spawnedUnit
	table.insert(UnitManager.AliveUnits, spawnedUnit)
	MovementService.setOccupancyLayer(spawnedUnit.Id, MovementService.getOccupancyLayer(moveType))
	return spawnedUnit
end

function UnitManager.updateLanding(unit: SpawnedUnit): boolean
	if unit.IsLanded then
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
	if moveType == Enums.MoveType.Walk or moveType == Enums.MoveType.Fire then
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
			if model ~= nil and model.Parent ~= nil then
				unit.Position = model:GetPivot().Position
			end

			MovementService.clearUnitPath(unit.Id)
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
