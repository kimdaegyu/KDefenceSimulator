--!strict
--[[
	MovementService
	역할: MoveType별 배치·이동 로직을 담당합니다.

	MoveType 규칙:
	  - Base: 게임 시작 시 지정된 본진(BasePoints) 3곳 중 빈 자리에 배치
	  - Fix:  소환 위치에 고정 (이동 AI 동작 없음)
	  - Walk: 경로 노드(Waypoints)를 따라 순차적으로 지상 이동
	  - Fly:  경로 노드 무시, 목표 지점을 향해 공중 고도를 유지하며 직선 이동
	  - Fire: 경로 노드 무시, 목표 지점을 향해 포물선을 그리며 이동
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))

export type MovingUnit = {
	Id: string,
	MoveType: Enums.MoveType,
	Position: Vector3,
	Speed: number,

	-- Walk 전용
	Waypoints: { Vector3 }?,
	WaypointIndex: number,

	-- Fly / Fire 전용
	Goal: Vector3?,

	-- Fire 전용 (포물선 진행률 0~1)
	Origin: Vector3?,
	Progress: number,

	IsArrived: boolean,
}

local MovementService = {}

-- Fly 이동 시 유지할 공중 고도 (스터드)
local FLY_HEIGHT = 15
-- Fire 포물선의 최대 높이 (스터드)
local FIRE_ARC_HEIGHT = 20
-- 도착 판정 거리
local ARRIVE_EPSILON = 0.5

MovementService.BasePoints = {} :: { Vector3 }
local occupiedBaseIndices: { [number]: string } = {}

local BASE_TOWER_INDICES: { [Enums.BaseTowerType]: number } = {
	MainTower = 1,
	LeftTower = 2,
	RightTower = 3,
}

function MovementService.init()
	table.clear(MovementService.BasePoints)
	table.clear(occupiedBaseIndices)
end

-- 게임 시작 시 본진 3곳 위치를 등록합니다.
function MovementService.setBasePoints(basePoints: { Vector3 })
	MovementService.BasePoints = table.clone(basePoints)
	table.clear(occupiedBaseIndices)
end

-- Base 타입: 비어 있는 본진 위치를 할당합니다. 가득 찼으면 nil을 반환합니다.
function MovementService.assignBasePoint(unitId: string): Vector3?
	for index, point in MovementService.BasePoints do
		if occupiedBaseIndices[index] == nil then
			occupiedBaseIndices[index] = unitId
			return point
		end
	end

	warn(`[MovementService] No free base point for unit '{unitId}'.`)
	return nil
end

function MovementService.releaseBasePoint(unitId: string)
	for index, occupantId in occupiedBaseIndices do
		if occupantId == unitId then
			occupiedBaseIndices[index] = nil
			return
		end
	end
end

function MovementService.assignBaseTowerPoint(unitId: string, baseTowerType: Enums.BaseTowerType): Vector3?
	local index = BASE_TOWER_INDICES[baseTowerType]
	if index == nil then
		warn(`[MovementService] Unknown base tower type '{baseTowerType}'.`)
		return nil
	end

	local point = MovementService.BasePoints[index]
	if point == nil then
		warn(`[MovementService] Base point for '{baseTowerType}' is not configured.`)
		return nil
	end

	if occupiedBaseIndices[index] ~= nil then
		warn(`[MovementService] Base point for '{baseTowerType}' is already occupied.`)
		return nil
	end

	occupiedBaseIndices[index] = unitId
	return point
end

-- MoveType에 따라 스폰 위치를 결정합니다.
function MovementService.resolveSpawnPosition(
	unitId: string,
	moveType: Enums.MoveType,
	requestedPosition: Vector3
): Vector3?
	if moveType == Enums.MoveType.Base then
		return MovementService.assignBasePoint(unitId)
	end

	return requestedPosition
end

local function stepWalk(unit: MovingUnit, deltaTime: number)
	local waypoints = unit.Waypoints
	if waypoints == nil or #waypoints == 0 then
		return
	end

	local target = waypoints[unit.WaypointIndex]
	if target == nil then
		unit.IsArrived = true
		return
	end

	local toTarget = target - unit.Position
	local distance = toTarget.Magnitude
	local stepDistance = unit.Speed * deltaTime

	if distance <= math.max(stepDistance, ARRIVE_EPSILON) then
		unit.Position = target

		if unit.WaypointIndex >= #waypoints then
			unit.IsArrived = true
		else
			unit.WaypointIndex += 1
		end
		return
	end

	unit.Position += toTarget.Unit * stepDistance
end

local function stepFly(unit: MovingUnit, deltaTime: number)
	local goal = unit.Goal
	if goal == nil then
		return
	end

	-- 수평으로는 목표를 향해 직선 이동, 수직으로는 공중 고도 유지
	local flyTarget = Vector3.new(goal.X, goal.Y + FLY_HEIGHT, goal.Z)
	local toTarget = flyTarget - unit.Position
	local distance = toTarget.Magnitude
	local stepDistance = unit.Speed * deltaTime

	if distance <= math.max(stepDistance, ARRIVE_EPSILON) then
		unit.Position = flyTarget
		unit.IsArrived = true
		return
	end

	unit.Position += toTarget.Unit * stepDistance
end

local function stepFire(unit: MovingUnit, deltaTime: number)
	local origin = unit.Origin
	local goal = unit.Goal
	if origin == nil or goal == nil then
		return
	end

	local totalDistance = (goal - origin).Magnitude
	if totalDistance <= 0 then
		unit.IsArrived = true
		return
	end

	-- 진행률 기반 포물선 보간
	unit.Progress = math.min(1, unit.Progress + (unit.Speed * deltaTime) / totalDistance)

	local linear = origin:Lerp(goal, unit.Progress)
	-- sin 곡선으로 포물선 높이 적용 (시작 0 → 중간 최고점 → 끝 0)
	local arcOffset = math.sin(unit.Progress * math.pi) * FIRE_ARC_HEIGHT
	unit.Position = Vector3.new(linear.X, linear.Y + arcOffset, linear.Z)

	if unit.Progress >= 1 then
		unit.IsArrived = true
	end
end

-- 매 프레임(또는 틱) 호출: MoveType에 따라 유닛 위치를 갱신합니다.
function MovementService.step(unit: MovingUnit, deltaTime: number)
	if unit.IsArrived then
		return
	end

	if unit.MoveType == Enums.MoveType.Base or unit.MoveType == Enums.MoveType.Fix then
		-- 고정형: 이동 AI 없음
		return
	end

	if unit.MoveType == Enums.MoveType.Walk then
		stepWalk(unit, deltaTime)
	elseif unit.MoveType == Enums.MoveType.Fly then
		stepFly(unit, deltaTime)
	elseif unit.MoveType == Enums.MoveType.Fire then
		stepFire(unit, deltaTime)
	end
end

-- MovingUnit 생성 헬퍼
function MovementService.createMovingUnit(
	unitId: string,
	moveType: Enums.MoveType,
	spawnPosition: Vector3,
	speed: number,
	config: {
		Waypoints: { Vector3 }?,
		Goal: Vector3?,
	}?
): MovingUnit
	return {
		Id = unitId,
		MoveType = moveType,
		Position = spawnPosition,
		Speed = speed,
		Waypoints = config and config.Waypoints,
		WaypointIndex = 1,
		Goal = config and config.Goal,
		Origin = spawnPosition,
		Progress = 0,
		IsArrived = false,
	}
end

return MovementService
