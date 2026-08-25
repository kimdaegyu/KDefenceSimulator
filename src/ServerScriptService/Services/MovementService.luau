--!strict
--[[
	MovementService
	역할: MoveType별 배치·이동 및 경로 Node 기반 진영 이동을 담당합니다.

	MoveType 규칙:
	  - Base / Fix: 이동 없음
	  - Walk: Paths Node_* 를 따라 상대 진영으로 이동. River 불가 / Bridge 가능.
	  - Fly: 경로 무시, 공중 고도 유지 직선 이동
	  - Fire: 경로 무시, 포물선 이동

	Walk Node 규칙:
	  - LeftLane/RightLane 구분 없이 모든 Node 중 선택
	  - Blue: 기준 Z 보다 작은 Z 의 Node 중 XZ 최단
	  - Red: 기준 Z 보다 큰 Z 의 Node 중 XZ 최단
	  - 타겟 소실 시 현재 위치에서 가장 가까운 다음 Node 를 다시 선택
	  - 도착 시 기준 Z = 도착 Node.Z (같은 Node 재선택 방지)
	  - 전진 Node 가 없으면 레인 끝 → 정지 후 타워 등 타겟 대기
	  - 도착 판정: 거리 / separation 목표 도달 / Z 평면 통과
	  - Node 는 X,Z 만 사용 (Y 는 유닛 높이 유지)

	유닛 겹침 방지 (물리 미사용):
	  - 이동 목표/슬롯을 XZ 수학으로 예약·보정
	  - 목표에 다른 유닛·예약 슬롯이 있으면 주변 후보로 재배치
	  - 직선 경로를 다른 유닛이 가로막으면 좌/우로 우회하여 목표로 진행
	  - 가로막는 유닛이 적팀이면 우회 대신 전투 쪽에서 해당 유닛을 타겟으로 지정
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))

export type MovingUnit = {
	Id: number,
	MoveType: Enums.MoveType,
	Position: Vector3,
	Speed: number,
	Waypoints: { Vector3 }?,
	WaypointIndex: number,
	Goal: Vector3?,
	Origin: Vector3?,
	Progress: number,
	IsArrived: boolean,
}

export type PathNode = {
	Name: string,
	X: number,
	Z: number,
}

-- 겹침 검사용 점유 스냅샷 (UnitManager 순환 참조 방지)
export type Occupant = {
	Id: number,
	X: number,
	Z: number,
}

type WalkZone = {
	CFrame: CFrame,
	HalfSize: Vector3,
}

type ReservedSlot = {
	X: number,
	Z: number,
}

type AttackSlot = {
	TargetId: number,
	Key: string,
	Radius: number,
	Angle: number,
	LastX: number,
	LastZ: number,
	BestDistanceSq: number,
	StuckElapsed: number,
}

type AttackSlotCandidate = {
	Key: string,
	Radius: number,
	Angle: number,
	X: number,
	Z: number,
	DistanceSq: number,
}

local MovementService = {}

local FLY_HEIGHT = 15
local FIRE_ARC_HEIGHT = 20
local ARRIVE_EPSILON = 0.5
-- separation 슬롯 오프셋(UNIT_SPACING≈2.2) 안에서도 도착으로 인정
local NODE_ARRIVE_EPSILON = 3.5
-- Z 평면 통과 판정 시 레인에서 너무 벗어나면 무시
local NODE_PASS_X_TOLERANCE = 6
-- 다음 Node 선택 시 같은 레인(X 근접)만 후보로 사용 → 타 레인 Node 로의 횡단 방지
local LANE_X_TOLERANCE = 14
local WALK_ZONE_EPSILON = 0.05
local DEFAULT_MOVE_SPEED = 10

-- 유닛 간 최소 XZ 간격 (스터드). 물리 충돌 대신 목표/위치 보정에 사용합니다.
local UNIT_SPACING = 2.2
local UNIT_SPACING_SQ = UNIT_SPACING * UNIT_SPACING
-- 경로가 막혔을 때 시도하는 우회 각도(라디안). 짝/홀 Id 로 좌우 선호를 갈라 정면 충돌을 줄입니다.
local STEER_OFFSETS_EVEN = { 0.45, -0.45, 0.9, -0.9, 1.35, -1.35, 1.85, -1.85, 2.4, -2.4 }
local STEER_OFFSETS_ODD = { -0.45, 0.45, -0.9, 0.9, -1.35, 1.35, -1.85, 1.85, -2.4, 2.4 }
-- 경로 전방 이 거리 안의 유닛을 '가로막음'으로 봅니다. 우회/적 타겟 판정에 사용합니다.
local BLOCKER_LOOKAHEAD = UNIT_SPACING * 2
-- 목표 보정 시 유지할 예약 반경 (desired 와의 거리)
local SLOT_KEEP_DISTANCE = UNIT_SPACING * 1.75
local SLOT_RING_STEP = UNIT_SPACING
local MAX_SLOT_RINGS = 4
local SLOT_ANGLES_PER_RING = 8
-- 타겟 주변 공격 슬롯. 정체 시 다른 슬롯으로 재배정합니다.
local ATTACK_RING_SPACING = UNIT_SPACING * 0.9
local ATTACK_SLOT_ARRIVE_EPSILON = 0.6
local ATTACK_SLOT_STUCK_DISTANCE = 0.03
local ATTACK_SLOT_REASSIGN_SECONDS = 0.35
local PATH_WALKABILITY_SAMPLE_STEP = 1
local UNIT_RADIUS_PER_SCALE = 2
local BRIDGE_APPROACH_MARGIN = 0.5
local BRIDGE_APPROACH_NODE_NAME = "__BridgeApproach"
local BLUE_BRIDGE_ENTRY_NODE_NAME = "Node_BlueBridgeEntry"
local RED_BRIDGE_ENTRY_NODE_NAME = "Node_RedBridgeEntry"

local ENVIRONMENT_FOLDER_NAME = "Environment"
local GROUND_FOLDER_NAME = "Ground"
local SIDE_FOLDER_NAME = "Side"
local PATHS_FOLDER_NAME = "Paths"
local RIVER_PART_NAME = "River"
local WALL_PART_NAME = "Wall"
local GROUND_PART_NAMES = { "BlueGround", "RedGround" }
local BRIDGE_PART_NAMES = { "LeftBridge", "RightBridge" }
local NODE_NAME_PREFIX = "Node_"
local LANE_ENTRY_NODE_NAME = "Node_C"
local WALKABLE_CLAMP_INSET = 0.15

MovementService.BasePoints = {} :: { Vector3 }
local occupiedBaseIndices: { [number]: number } = {}

local riverZone: WalkZone? = nil
local bridgeZones: { WalkZone } = {}
local groundZones: { WalkZone } = {}
local wallZones: { WalkZone } = {}
local walkZonesBound = false
local walkZonesBindWarned = false

local pathNodes: { PathNode } = {}
local pathNodesBound = false
local pathNodesBindWarned = false

-- 유닛별 현재 목표 Node. 도착 시 afterZ 기준으로 다음 Node 를 고릅니다.
local unitNodeGoals: { [number]: PathNode } = {}
-- River를 가로질러 Node_C로 직행하지 않도록, 다리 진입점 다음에 이어갈 Node_C입니다.
local unitPendingLaneEntries: { [number]: PathNode } = {}
-- Studio에서 지정한 진입점 → Node_C → 반대편 이탈점 순서의 남은 경로입니다.
local unitPendingBridgeRoutes: { [number]: { PathNode } } = {}
-- 타워 추적 등으로 레인 밖으로 이동해도 원래 레인을 찾기 위한 기준 X
local unitLaneX: { [number]: number } = {}
-- 마지막 Node 에 도착해 더 이상 전진 Node 가 없음 (제자리 Node 재선택 방지)
local unitLaneEnded: { [number]: boolean } = {}
-- 유닛별 예약된 이동/대기 슬롯 (XZ). 다른 유닛 목표 보정 시 충돌 검사에 사용.
local reservedSlots: { [number]: ReservedSlot } = {}
-- 유닛별 공격 슬롯과 슬롯 소유자.
local attackSlots: { [number]: AttackSlot } = {}
local attackSlotOwners: { [string]: number } = {}

local BASE_TOWER_INDICES: { [Enums.BaseTowerType]: number } = {
	MainTower = 1,
	LeftTower = 2,
	RightTower = 3,
}

local function toWalkZone(part: BasePart): WalkZone
	return {
		CFrame = part.CFrame,
		HalfSize = part.Size * 0.5 + Vector3.new(WALK_ZONE_EPSILON, 0, WALK_ZONE_EPSILON),
	}
end

local function containsPointXZ(zone: WalkZone, worldPosition: Vector3): boolean
	local localPosition = zone.CFrame:PointToObjectSpace(worldPosition)
	local halfSize = zone.HalfSize
	return math.abs(localPosition.X) <= halfSize.X and math.abs(localPosition.Z) <= halfSize.Z
end

local function findEnvironmentPart(environment: Instance, partName: string): BasePart?
	local child = environment:FindFirstChild(partName)
	if child ~= nil and child:IsA("BasePart") then
		return child
	end

	return nil
end

local function distanceSquaredXZ(ax: number, az: number, bx: number, bz: number): number
	local dx = ax - bx
	local dz = az - bz
	return dx * dx + dz * dz
end

local function collectNamedParts(parent: Instance?, partName: string, result: { WalkZone })
	if parent == nil then
		return
	end

	for _, descendant in parent:GetDescendants() do
		if descendant:IsA("BasePart") and descendant.Name == partName then
			table.insert(result, toWalkZone(descendant))
		end
	end
end

function MovementService.bindWalkEnvironment(shouldWait: boolean?): boolean
	table.clear(bridgeZones)
	table.clear(groundZones)
	table.clear(wallZones)
	riverZone = nil
	walkZonesBound = false

	local map = Workspace:FindFirstChild("Map")
	if map == nil and shouldWait then
		map = Workspace:WaitForChild("Map", 30)
	end
	if map == nil then
		return false
	end

	local groundFolder = map:FindFirstChild(GROUND_FOLDER_NAME)
	if groundFolder == nil and shouldWait then
		groundFolder = map:WaitForChild(GROUND_FOLDER_NAME, 30)
	end
	if groundFolder ~= nil then
		for _, groundName in GROUND_PART_NAMES do
			local groundPart = groundFolder:FindFirstChild(groundName)
			if groundPart ~= nil and groundPart:IsA("BasePart") then
				table.insert(groundZones, toWalkZone(groundPart))
			end
		end
	end

	collectNamedParts(map:FindFirstChild(SIDE_FOLDER_NAME), WALL_PART_NAME, wallZones)

	local environment = map:FindFirstChild(ENVIRONMENT_FOLDER_NAME)
	if environment == nil and shouldWait then
		environment = map:WaitForChild(ENVIRONMENT_FOLDER_NAME, 30)
	end
	if environment ~= nil then
		local riverPart = findEnvironmentPart(environment, RIVER_PART_NAME)
		if riverPart ~= nil then
			riverZone = toWalkZone(riverPart)
		end

		for _, bridgeName in BRIDGE_PART_NAMES do
			local bridgePart = findEnvironmentPart(environment, bridgeName)
			if bridgePart ~= nil then
				table.insert(bridgeZones, toWalkZone(bridgePart))
			else
				warn(`[MovementService] Bridge part '{bridgeName}' not found under Environment.`)
			end
		end
	end

	if #groundZones == 0 then
		if not walkZonesBindWarned then
			walkZonesBindWarned = true
			warn("[MovementService] Map.Ground.BlueGround/RedGround not found. Walk movement is blocked.")
		end
		return false
	end

	walkZonesBound = true
	walkZonesBindWarned = false
	return true
end

-- Workspace.Map.Paths 하위 Node_* Part 의 X,Z 를 캐시합니다.
function MovementService.bindPathNodes(shouldWait: boolean?): boolean
	table.clear(pathNodes)
	pathNodesBound = false

	local map = Workspace:FindFirstChild("Map")
	if map == nil and shouldWait then
		map = Workspace:WaitForChild("Map", 30)
	end
	if map == nil then
		if not pathNodesBindWarned then
			pathNodesBindWarned = true
			warn("[MovementService] Workspace.Map not found. Path nodes disabled.")
		end
		return false
	end

	local pathsFolder = map:FindFirstChild(PATHS_FOLDER_NAME)
	if pathsFolder == nil and shouldWait then
		pathsFolder = map:WaitForChild(PATHS_FOLDER_NAME, 30)
	end
	if pathsFolder == nil then
		if not pathNodesBindWarned then
			pathNodesBindWarned = true
			warn(`[MovementService] Workspace.Map.{PATHS_FOLDER_NAME} not found. Path nodes disabled.`)
		end
		return false
	end

	for _, descendant in pathsFolder:GetDescendants() do
		if descendant:IsA("BasePart") and string.sub(descendant.Name, 1, #NODE_NAME_PREFIX) == NODE_NAME_PREFIX then
			local parent = descendant.Parent
			local nodeName = if parent ~= nil and parent ~= pathsFolder
				then `{parent.Name}.{descendant.Name}`
				else descendant.Name
			table.insert(pathNodes, {
				Name = nodeName,
				X = descendant.Position.X,
				Z = descendant.Position.Z,
			})
		end
	end

	if #pathNodes == 0 then
		if not pathNodesBindWarned then
			pathNodesBindWarned = true
			warn(`[MovementService] No '{NODE_NAME_PREFIX}*' parts under {PATHS_FOLDER_NAME}.`)
		end
		return false
	end

	pathNodesBound = true
	pathNodesBindWarned = false
	return true
end

local function ensureWalkZonesBound()
	if walkZonesBound then
		return
	end

	MovementService.bindWalkEnvironment(false)
end

local function ensurePathNodesBound()
	if pathNodesBound then
		return
	end

	MovementService.bindPathNodes(false)
end

local function isLaneEntryNode(node: PathNode): boolean
	return node.Name == LANE_ENTRY_NODE_NAME
		or string.sub(node.Name, -(#LANE_ENTRY_NODE_NAME + 1)) == `.{LANE_ENTRY_NODE_NAME}`
end

local function getNodeLeafName(node: PathNode): string
	return string.match(node.Name, "([^%.]+)$") or node.Name
end

local function getNodeLaneName(node: PathNode): string?
	return string.match(node.Name, "^(.*)%.[^%.]+$")
end

local function isExplicitBridgeRouteNode(node: PathNode): boolean
	local leafName = getNodeLeafName(node)
	return leafName == BLUE_BRIDGE_ENTRY_NODE_NAME
		or leafName == LANE_ENTRY_NODE_NAME
		or leafName == RED_BRIDGE_ENTRY_NODE_NAME
end

local function findLaneNode(laneName: string, leafName: string): PathNode?
	local qualifiedName = `{laneName}.{leafName}`
	for _, node in pathNodes do
		if node.Name == qualifiedName then
			return node
		end
	end
	return nil
end

local function selectExplicitBridgeRoute(
	teamType: Enums.TeamType,
	position: Vector3
): (PathNode?, { PathNode }?)
	ensurePathNodesBound()
	local startName = if teamType == Enums.TeamType.Blue
		then BLUE_BRIDGE_ENTRY_NODE_NAME
		else RED_BRIDGE_ENTRY_NODE_NAME
	local exitName = if teamType == Enums.TeamType.Blue
		then RED_BRIDGE_ENTRY_NODE_NAME
		else BLUE_BRIDGE_ENTRY_NODE_NAME
	local bestStart: PathNode? = nil
	local bestRoute: { PathNode }? = nil
	local bestDistanceSquared = math.huge

	for _, node in pathNodes do
		if getNodeLeafName(node) ~= startName then
			continue
		end
		local laneName = getNodeLaneName(node)
		if laneName == nil then
			continue
		end
		local center = findLaneNode(laneName, LANE_ENTRY_NODE_NAME)
		local exit = findLaneNode(laneName, exitName)
		if center == nil or exit == nil then
			continue
		end

		local distanceSquared = distanceSquaredXZ(position.X, position.Z, node.X, node.Z)
		if distanceSquared < bestDistanceSquared then
			bestStart = node
			bestRoute = { center, exit }
			bestDistanceSquared = distanceSquared
		end
	end

	return bestStart, bestRoute
end

local function selectNearestLaneEntryNode(position: Vector3): PathNode?
	ensurePathNodesBound()
	local bestNode: PathNode? = nil
	local bestDistanceSquared = math.huge

	for _, node in pathNodes do
		if not isLaneEntryNode(node) then
			continue
		end

		local distanceSquared = distanceSquaredXZ(position.X, position.Z, node.X, node.Z)
		if distanceSquared < bestDistanceSquared then
			bestNode = node
			bestDistanceSquared = distanceSquared
		end
	end

	return bestNode
end

local function isOnBridge(position: Vector3): boolean
	for _, bridge in bridgeZones do
		if containsPointXZ(bridge, position) then
			return true
		end
	end
	return false
end

local function isInsideWall(position: Vector3): boolean
	for _, wall in wallZones do
		if containsPointXZ(wall, position) then
			return true
		end
	end
	return false
end

local function isInsideGround(position: Vector3): boolean
	for _, ground in groundZones do
		if containsPointXZ(ground, position) then
			return true
		end
	end
	return false
end

local function closestPointOnZone(zone: WalkZone, position: Vector3, inset: number): Vector3
	local halfX = math.max(0, zone.HalfSize.X - inset)
	local halfZ = math.max(0, zone.HalfSize.Z - inset)
	local localPosition = zone.CFrame:PointToObjectSpace(position)
	local clampedLocal = Vector3.new(
		math.clamp(localPosition.X, -halfX, halfX),
		0,
		math.clamp(localPosition.Z, -halfZ, halfZ)
	)
	local world = zone.CFrame:PointToWorldSpace(clampedLocal)
	return Vector3.new(world.X, position.Y, world.Z)
end

local function clampToWalkablePosition(position: Vector3): Vector3
	if MovementService.isWalkablePosition(position) then
		return position
	end

	local best: Vector3? = nil
	local bestDistanceSquared = math.huge
	for _, zone in groundZones do
		local candidate = closestPointOnZone(zone, position, WALKABLE_CLAMP_INSET)
		if MovementService.isWalkablePosition(candidate) then
			local distanceSquared = distanceSquaredXZ(position.X, position.Z, candidate.X, candidate.Z)
			if distanceSquared < bestDistanceSquared then
				best = candidate
				bestDistanceSquared = distanceSquared
			end
		end
	end
	for _, zone in bridgeZones do
		local candidate = closestPointOnZone(zone, position, WALKABLE_CLAMP_INSET)
		if MovementService.isWalkablePosition(candidate) then
			local distanceSquared = distanceSquaredXZ(position.X, position.Z, candidate.X, candidate.Z)
			if distanceSquared < bestDistanceSquared then
				best = candidate
				bestDistanceSquared = distanceSquared
			end
		end
	end

	return best or position
end

function MovementService.isWalkablePosition(position: Vector3): boolean
	ensureWalkZonesBound()
	if isInsideWall(position) then
		return false
	end

	if isOnBridge(position) then
		return true
	end

	local river = riverZone
	if river ~= nil and containsPointXZ(river, position) then
		return false
	end

	return isInsideGround(position)
end

local function isSegmentWalkable(startPosition: Vector3, goalPosition: Vector3): boolean
	local flatDelta = Vector3.new(
		goalPosition.X - startPosition.X,
		0,
		goalPosition.Z - startPosition.Z
	)
	local distance = flatDelta.Magnitude
	if distance <= ARRIVE_EPSILON then
		return MovementService.isWalkablePosition(goalPosition)
	end

	local sampleCount = math.max(1, math.ceil(distance / PATH_WALKABILITY_SAMPLE_STEP))
	for sampleIndex = 1, sampleCount do
		local alpha = sampleIndex / sampleCount
		local sample = startPosition + flatDelta * alpha
		if not MovementService.isWalkablePosition(sample) then
			return false
		end
	end
	return true
end

function MovementService.canWalkDirectly(startPosition: Vector3, goalPosition: Vector3): boolean
	return isSegmentWalkable(startPosition, goalPosition)
end

local function closestBridgeApproach(
	position: Vector3,
	laneEntry: PathNode,
	unitClearance: number
): PathNode?
	local entryPosition = Vector3.new(laneEntry.X, position.Y, laneEntry.Z)
	if isSegmentWalkable(position, entryPosition) then
		return nil
	end

	local selectedBridge: WalkZone? = nil
	local bestEntryDistanceSquared = math.huge
	for _, bridge in bridgeZones do
		local localEntry = bridge.CFrame:PointToObjectSpace(entryPosition)
		local clampedX = math.clamp(localEntry.X, -bridge.HalfSize.X, bridge.HalfSize.X)
		local clampedZ = math.clamp(localEntry.Z, -bridge.HalfSize.Z, bridge.HalfSize.Z)
		local distanceSquared = (localEntry.X - clampedX) ^ 2 + (localEntry.Z - clampedZ) ^ 2
		if distanceSquared < bestEntryDistanceSquared then
			selectedBridge = bridge
			bestEntryDistanceSquared = distanceSquared
		end
	end

	local bridge = selectedBridge
	if bridge == nil then
		return nil
	end

	local localPosition = bridge.CFrame:PointToObjectSpace(position)
	-- 유닛 원형 반경 전체가 다리 위에 올라온 뒤 Node_C로 전환하도록 충분히 안쪽을 목표로 합니다.
	local approachInset = unitClearance + BRIDGE_APPROACH_MARGIN
	local halfX = math.max(0, bridge.HalfSize.X - approachInset)
	local halfZ = math.max(0, bridge.HalfSize.Z - approachInset)
	local approachLocal = Vector3.new(
		math.clamp(localPosition.X, -halfX, halfX),
		0,
		math.clamp(localPosition.Z, -halfZ, halfZ)
	)
	local approachWorld = bridge.CFrame:PointToWorldSpace(approachLocal)

	return {
		Name = BRIDGE_APPROACH_NODE_NAME,
		X = approachWorld.X,
		Z = approachWorld.Z,
	}
end

local function isNodeForward(teamType: Enums.TeamType, nodeZ: number, referenceZ: number): boolean
	if teamType == Enums.TeamType.Blue then
		return nodeZ < referenceZ
	end

	return nodeZ > referenceZ
end

local function selectNextPathNodeInfo(
	teamType: Enums.TeamType,
	posX: number,
	posZ: number,
	afterZ: number?
): PathNode?
	ensurePathNodesBound()
	if #pathNodes == 0 then
		return nil
	end

	local referenceZ = if afterZ ~= nil then afterZ else posZ
	local arriveSq = NODE_ARRIVE_EPSILON * NODE_ARRIVE_EPSILON
	local bestNode: PathNode? = nil
	local bestDistSq = math.huge

	for _, node in pathNodes do
		if not isNodeForward(teamType, node.Z, referenceZ) then
			continue
		end

		-- 이미 도착권 안인 Node 는 후보에서 제외 (단말 Node 재선택 루프 방지)
		local distSq = distanceSquaredXZ(posX, posZ, node.X, node.Z)
		if distSq <= arriveSq then
			continue
		end

		if distSq < bestDistSq then
			bestDistSq = distSq
			bestNode = node
		end
	end

	return bestNode
end

-- 목표 Node 도착: 거리 또는 (레인 근처에서) Z 평면 통과.
local function hasArrivedAtNode(
	teamType: Enums.TeamType,
	position: Vector3,
	node: PathNode,
	separatedGoal: Vector3?
): boolean
	local distToNodeSq = distanceSquaredXZ(position.X, position.Z, node.X, node.Z)
	local arriveSq = NODE_ARRIVE_EPSILON * NODE_ARRIVE_EPSILON
	if node.Name == BRIDGE_APPROACH_NODE_NAME or isExplicitBridgeRouteNode(node) then
		-- 다리 진입점은 Scale 여유를 포함한 실제 좌표까지 도달해야 다음 Node로 전환합니다.
		if distToNodeSq <= ARRIVE_EPSILON * ARRIVE_EPSILON then
			return true
		end
		-- 다리 위 전투로 경유점을 지나친 경우 뒤로 되돌아가며 버벅이지 않고 다음 경유점으로 진행합니다.
		if isOnBridge(position) and math.abs(position.X - node.X) <= LANE_X_TOLERANCE then
			return isNodeForward(teamType, position.Z, node.Z)
				or math.abs(position.Z - node.Z) <= ARRIVE_EPSILON
		end
		return false
	end
	if distToNodeSq <= arriveSq then
		return true
	end

	-- separation 으로 실제 걷는 목표에 이미 붙었고, Node 자체와도 충분히 가까우면 도착
	if separatedGoal ~= nil then
		local distToSeparatedSq =
			distanceSquaredXZ(position.X, position.Z, separatedGoal.X, separatedGoal.Z)
		if distToSeparatedSq <= ARRIVE_EPSILON * ARRIVE_EPSILON and distToNodeSq <= arriveSq * 2.25 then
			return true
		end
	end
	-- 전진 방향으로 Node Z 를 넘겼고 X 가 레인 안이면 도착으로 처리 (제자리 걸음 루프 방지)
	if math.abs(position.X - node.X) > NODE_PASS_X_TOLERANCE then
		return false
	end

	if teamType == Enums.TeamType.Blue then
		return position.Z <= node.Z + ARRIVE_EPSILON
	end

	return position.Z >= node.Z - ARRIVE_EPSILON
end

-- 팀 진영 방향으로 다음 Node 를 고릅니다.
-- afterZ 가 있으면 해당 Z 를 이미 통과한 것으로 보고, 그보다 앞쪽 Node 만 후보로 씁니다.
-- (도착 직후 position.Z 가 Node 와 거의 같아 같은 Node 를 재선택하는 루프 방지)
function MovementService.selectNextPathNode(
	teamType: Enums.TeamType,
	position: Vector3,
	afterZ: number?
): Vector3?
	local node = selectNextPathNodeInfo(teamType, position.X, position.Z, afterZ)
	if node == nil then
		return nil
	end

	return Vector3.new(node.X, position.Y, node.Z)
end

function MovementService.clearUnitPath(unitId: number)
	unitNodeGoals[unitId] = nil
	unitPendingLaneEntries[unitId] = nil
	unitPendingBridgeRoutes[unitId] = nil
	unitLaneX[unitId] = nil
	unitLaneEnded[unitId] = nil
	reservedSlots[unitId] = nil
	local attackSlot = attackSlots[unitId]
	if attackSlot ~= nil then
		if attackSlotOwners[attackSlot.Key] == unitId then
			attackSlotOwners[attackSlot.Key] = nil
		end
		attackSlots[unitId] = nil
	end
end

function MovementService.registerUnitPathOrigin(
	unitId: number,
	position: Vector3,
	_unitType: number?,
	teamType: Enums.TeamType?
)
	if unitNodeGoals[unitId] ~= nil or unitLaneEnded[unitId] then
		return
	end
	if teamType == nil then
		return
	end

	local nearestNode = selectNextPathNodeInfo(teamType, position.X, position.Z, nil)
	if nearestNode ~= nil then
		unitNodeGoals[unitId] = nearestNode
		unitLaneX[unitId] = nearestNode.X
	end
end

function MovementService.retargetNearestNode(
	unitId: number,
	teamType: Enums.TeamType,
	position: Vector3
)
	unitPendingLaneEntries[unitId] = nil
	unitPendingBridgeRoutes[unitId] = nil
	unitLaneEnded[unitId] = nil
	unitNodeGoals[unitId] = nil

	local nearestNode = selectNextPathNodeInfo(teamType, position.X, position.Z, nil)
	if nearestNode ~= nil then
		unitNodeGoals[unitId] = nearestNode
		unitLaneX[unitId] = nearestNode.X
	end
end

function MovementService.isFollowingBridgeRoute(unitId: number): boolean
	return unitPendingBridgeRoutes[unitId] ~= nil
end

function MovementService.hasReachedLaneEnd(unitId: number): boolean
	return unitLaneEnded[unitId] == true
end

-- 현재 Node 목표. 레인 끝이면 진영 전방 한 칸을 반환합니다.
function MovementService.getPathGoalPosition(
	unitId: number,
	teamType: Enums.TeamType,
	position: Vector3
): Vector3
	local node = unitNodeGoals[unitId]
	if node == nil and unitLaneEnded[unitId] ~= true then
		node = selectNextPathNodeInfo(teamType, position.X, position.Z, nil)
	end
	if node ~= nil then
		return Vector3.new(node.X, position.Y, node.Z)
	end

	local forwardZ = if teamType == Enums.TeamType.Blue then -1 else 1
	return Vector3.new(position.X, position.Y, position.Z + forwardZ)
end

function MovementService.getDefaultMoveSpeed(): number
	return DEFAULT_MOVE_SPEED
end

local function isSlotFree(x: number, z: number, unitId: number, occupants: { Occupant }): boolean
	for _, occupant in occupants do
		if occupant.Id == unitId then
			continue
		end

		local dx = occupant.X - x
		local dz = occupant.Z - z
		if dx * dx + dz * dz < UNIT_SPACING_SQ then
			return false
		end
	end

	for otherId, slot in reservedSlots do
		if otherId == unitId then
			continue
		end

		local dx = slot.X - x
		local dz = slot.Z - z
		if dx * dx + dz * dz < UNIT_SPACING_SQ then
			return false
		end
	end

	return true
end

local function reserveSlot(unitId: number, x: number, z: number)
	reservedSlots[unitId] = { X = x, Z = z }
end

-- 현재 위치를 슬롯으로 예약 (공격 중 정지 등). 다른 유닛이 같은 좌표로 오지 않게 합니다.
function MovementService.reserveCurrentSlot(unitId: number, position: Vector3)
	reserveSlot(unitId, position.X, position.Z)
end

function MovementService.releaseAttackSlot(unitId: number)
	local attackSlot = attackSlots[unitId]
	if attackSlot ~= nil and attackSlotOwners[attackSlot.Key] == unitId then
		attackSlotOwners[attackSlot.Key] = nil
	end
	attackSlots[unitId] = nil
	reservedSlots[unitId] = nil
end

function MovementService.releaseTargetAttackSlots(targetId: number)
	for unitId, attackSlot in attackSlots do
		if attackSlot.TargetId == targetId then
			if attackSlotOwners[attackSlot.Key] == unitId then
				attackSlotOwners[attackSlot.Key] = nil
			end
			attackSlots[unitId] = nil
			reservedSlots[unitId] = nil
		end
	end
end

local function getAttackSlotPosition(targetPosition: Vector3, attackSlot: AttackSlot, y: number): Vector3
	return Vector3.new(
		targetPosition.X + math.cos(attackSlot.Angle) * attackSlot.Radius,
		y,
		targetPosition.Z + math.sin(attackSlot.Angle) * attackSlot.Radius
	)
end

local function isAttackCandidateFree(
	candidate: AttackSlotCandidate,
	unitId: number,
	targetId: number,
	occupants: { Occupant },
	requireWalkable: boolean
): boolean
	if attackSlotOwners[candidate.Key] ~= nil and attackSlotOwners[candidate.Key] ~= unitId then
		return false
	end

	for otherUnitId, otherAttackSlot in attackSlots do
		if otherUnitId == unitId or otherAttackSlot.TargetId ~= targetId then
			continue
		end

		local candidateRelativeX = math.cos(candidate.Angle) * candidate.Radius
		local candidateRelativeZ = math.sin(candidate.Angle) * candidate.Radius
		local otherRelativeX = math.cos(otherAttackSlot.Angle) * otherAttackSlot.Radius
		local otherRelativeZ = math.sin(otherAttackSlot.Angle) * otherAttackSlot.Radius
		local dx = otherRelativeX - candidateRelativeX
		local dz = otherRelativeZ - candidateRelativeZ
		if dx * dx + dz * dz < UNIT_SPACING_SQ then
			return false
		end
	end

	local candidatePosition = Vector3.new(candidate.X, 0, candidate.Z)
	if requireWalkable and not MovementService.isWalkablePosition(candidatePosition) then
		return false
	end

	for _, occupant in occupants do
		if occupant.Id == unitId or occupant.Id == targetId then
			continue
		end

		local dx = occupant.X - candidate.X
		local dz = occupant.Z - candidate.Z
		if dx * dx + dz * dz < UNIT_SPACING_SQ then
			return false
		end
	end

	for otherId, slot in reservedSlots do
		if otherId == unitId or otherId == targetId then
			continue
		end

		local dx = slot.X - candidate.X
		local dz = slot.Z - candidate.Z
		if dx * dx + dz * dz < UNIT_SPACING_SQ then
			return false
		end
	end

	return true
end

local function assignAttackCandidate(
	unitId: number,
	targetId: number,
	position: Vector3,
	candidate: AttackSlotCandidate
): Vector3
	local attackSlot: AttackSlot = {
		TargetId = targetId,
		Key = candidate.Key,
		Radius = candidate.Radius,
		Angle = candidate.Angle,
		LastX = position.X,
		LastZ = position.Z,
		BestDistanceSq = candidate.DistanceSq,
		StuckElapsed = 0,
	}
	attackSlots[unitId] = attackSlot
	attackSlotOwners[candidate.Key] = unitId
	reserveSlot(unitId, candidate.X, candidate.Z)
	return Vector3.new(candidate.X, position.Y, candidate.Z)
end

-- 타겟 둘레의 동심원 슬롯 중 현재 위치에서 가까운 빈 슬롯을 배정합니다.
-- 모든 슬롯은 공격 사거리 안에 생성되며, 여러 유닛이 같은 접근점을 두고 경쟁하지 않습니다.
-- 사거리가 길면(원거리) 사거리 근처 링만 쓰고, 타겟 반대편 슬롯으로 돌아가지 않습니다.
function MovementService.getAttackPosition(
	unitId: number,
	targetId: number,
	position: Vector3,
	targetPosition: Vector3,
	targetCollisionRadius: number,
	attackRange: number,
	occupants: { Occupant },
	requireWalkable: boolean,
	deltaTime: number
): Vector3
	local existing = attackSlots[unitId]
	local excludedKey: string? = nil
	if existing ~= nil and existing.TargetId ~= targetId then
		MovementService.releaseAttackSlot(unitId)
		existing = nil
	end

	if existing ~= nil then
		local goal = getAttackSlotPosition(targetPosition, existing, position.Y)
		if requireWalkable and not MovementService.isWalkablePosition(goal) then
			excludedKey = existing.Key
			MovementService.releaseAttackSlot(unitId)
			existing = nil
		end
	end

	if existing ~= nil then
		local goal = getAttackSlotPosition(targetPosition, existing, position.Y)
		local movedSq = distanceSquaredXZ(position.X, position.Z, existing.LastX, existing.LastZ)
		local goalDistSq = distanceSquaredXZ(position.X, position.Z, goal.X, goal.Z)
		local madeProgress = goalDistSq + 0.01 < existing.BestDistanceSq
		if
			goalDistSq > ATTACK_SLOT_ARRIVE_EPSILON * ATTACK_SLOT_ARRIVE_EPSILON
			and (
				movedSq <= ATTACK_SLOT_STUCK_DISTANCE * ATTACK_SLOT_STUCK_DISTANCE
				or not madeProgress
			)
		then
			existing.StuckElapsed += deltaTime
		else
			existing.StuckElapsed = 0
		end
		if madeProgress then
			existing.BestDistanceSq = goalDistSq
		end
		existing.LastX = position.X
		existing.LastZ = position.Z

		if existing.StuckElapsed < ATTACK_SLOT_REASSIGN_SECONDS then
			reserveSlot(unitId, goal.X, goal.Z)
			return goal
		end

		-- 같은 위치에서 진행하지 못하면 즉시 슬롯을 포기하고 다른 각도/링을 찾습니다.
		excludedKey = existing.Key
		MovementService.releaseAttackSlot(unitId)
	end

	local maximumRadius = targetCollisionRadius + math.max(attackRange - 0.15, 0.5)
	local minimumRadius = math.min(
		maximumRadius,
		targetCollisionRadius + UNIT_SPACING
	)
	-- 원거리: 근접 링으로 파고들지 않고 사거리 근처에서만 자리를 잡습니다.
	local isLongRange = attackRange > UNIT_SPACING * 2
	if isLongRange then
		minimumRadius = math.max(minimumRadius, maximumRadius * 0.7)
	end
	local ringCount = math.max(1, math.ceil((maximumRadius - minimumRadius) / ATTACK_RING_SPACING) + 1)
	local candidates: { AttackSlotCandidate } = {}

	for ringIndex = 1, ringCount do
		local radius = math.min(maximumRadius, minimumRadius + (ringIndex - 1) * ATTACK_RING_SPACING)
		local slotCount = math.max(6, math.floor((math.pi * 2 * radius) / UNIT_SPACING))
		for slotIndex = 0, slotCount - 1 do
			local angle = (slotIndex / slotCount) * math.pi * 2
			local candidateX = targetPosition.X + math.cos(angle) * radius
			local candidateZ = targetPosition.Z + math.sin(angle) * radius
			table.insert(candidates, {
				Key = `{targetId}:{ringIndex}:{slotIndex}`,
				Radius = radius,
				Angle = angle,
				X = candidateX,
				Z = candidateZ,
				DistanceSq = distanceSquaredXZ(position.X, position.Z, candidateX, candidateZ),
			})
		end
	end

	table.sort(candidates, function(a, b)
		if a.DistanceSq == b.DistanceSq then
			return a.Key < b.Key
		end
		return a.DistanceSq < b.DistanceSq
	end)

	local fromTargetX = position.X - targetPosition.X
	local fromTargetZ = position.Z - targetPosition.Z

	local function tryPick(requireApproachSide: boolean): Vector3?
		for _, candidate in candidates do
			if candidate.Key == excludedKey then
				continue
			end
			if requireApproachSide then
				local sideX = candidate.X - targetPosition.X
				local sideZ = candidate.Z - targetPosition.Z
				if sideX * fromTargetX + sideZ * fromTargetZ < 0 then
					continue
				end
			end
			if not isAttackCandidateFree(candidate, unitId, targetId, occupants, requireWalkable) then
				continue
			end

			return assignAttackCandidate(unitId, targetId, position, candidate)
		end
		return nil
	end

	local approachSide = tryPick(true)
	if approachSide ~= nil then
		return approachSide
	end
	local anySide = tryPick(false)
	if anySide ~= nil then
		return anySide
	end

	-- 모든 후보가 순간적으로 막혔으면 현재 위치에서 Walk를 반복하지 않고 대기합니다.
	MovementService.reserveCurrentSlot(unitId, position)
	return position
end

function MovementService.isAtAttackPosition(position: Vector3, attackPosition: Vector3): boolean
	return distanceSquaredXZ(position.X, position.Z, attackPosition.X, attackPosition.Z)
		<= ATTACK_SLOT_ARRIVE_EPSILON * ATTACK_SLOT_ARRIVE_EPSILON
end

function MovementService.hasAttackSlot(unitId: number): boolean
	return attackSlots[unitId] ~= nil
end

--[[
	desired 목표가 비어 있으면 그대로, 점유 중이면 주변 링 후보로 보정합니다.
	물리/Raycast 없이 XZ 거리 + (Walk 시) walkable 검사만 사용합니다.
]]
function MovementService.resolveSeparationGoal(
	unitId: number,
	desiredGoal: Vector3,
	occupants: { Occupant },
	requireWalkable: boolean?
): Vector3
	local desiredX = desiredGoal.X
	local desiredZ = desiredGoal.Z
	local goalY = desiredGoal.Y
	local mustWalkable = requireWalkable == true

	local existing = reservedSlots[unitId]
	if existing ~= nil then
		local keepDx = existing.X - desiredX
		local keepDz = existing.Z - desiredZ
		local keepDistSq = keepDx * keepDx + keepDz * keepDz
		if keepDistSq <= SLOT_KEEP_DISTANCE * SLOT_KEEP_DISTANCE and isSlotFree(existing.X, existing.Z, unitId, occupants) then
			local keepPos = Vector3.new(existing.X, goalY, existing.Z)
			if not mustWalkable or MovementService.isWalkablePosition(keepPos) then
				return keepPos
			end
		end
	end

	if isSlotFree(desiredX, desiredZ, unitId, occupants) then
		local direct = Vector3.new(desiredX, goalY, desiredZ)
		if not mustWalkable or MovementService.isWalkablePosition(direct) then
			reserveSlot(unitId, desiredX, desiredZ)
			return direct
		end
	end

	-- 링/각도 후보로 빈 슬롯 탐색 (저비용, 결정적)
	for ring = 1, MAX_SLOT_RINGS do
		local radius = SLOT_RING_STEP * ring
		local angleCount = SLOT_ANGLES_PER_RING * ring
		for angleIndex = 0, angleCount - 1 do
			local angle = (angleIndex / angleCount) * math.pi * 2
			local candidateX = desiredX + math.cos(angle) * radius
			local candidateZ = desiredZ + math.sin(angle) * radius
			if not isSlotFree(candidateX, candidateZ, unitId, occupants) then
				continue
			end

			local candidate = Vector3.new(candidateX, goalY, candidateZ)
			if mustWalkable and not MovementService.isWalkablePosition(candidate) then
				continue
			end

			reserveSlot(unitId, candidateX, candidateZ)
			return candidate
		end
	end

	-- 후보를 못 찾으면 desired 를 유지하되, Walk는 Ground/Wall 밖으로 나가지 않습니다.
	local fallback = Vector3.new(desiredX, goalY, desiredZ)
	if mustWalkable then
		fallback = clampToWalkablePosition(fallback)
	end
	reserveSlot(unitId, fallback.X, fallback.Z)
	return fallback
end

-- 이동 결과가 다른 유닛과 너무 가까우면 XZ 로 밀어냅니다 (물리 없음).
function MovementService.separatePosition(
	unitId: number,
	position: Vector3,
	occupants: { Occupant },
	requireWalkable: boolean?
): Vector3
	local x = position.X
	local z = position.Z
	local pushX = 0
	local pushZ = 0
	local pushCount = 0

	for _, occupant in occupants do
		if occupant.Id == unitId then
			continue
		end

		local dx = x - occupant.X
		local dz = z - occupant.Z
		local distSq = dx * dx + dz * dz
		if distSq >= UNIT_SPACING_SQ or distSq < 1e-8 then
			if distSq < 1e-8 then
				-- 완전 중첩: 유닛 Id 해시로 결정적 방향 분리
				local angle = (unitId % 16) * (math.pi * 2 / 16)
				pushX += math.cos(angle) * UNIT_SPACING
				pushZ += math.sin(angle) * UNIT_SPACING
				pushCount += 1
			end
			continue
		end

		local dist = math.sqrt(distSq)
		local push = (UNIT_SPACING - dist) / dist
		pushX += dx * push
		pushZ += dz * push
		pushCount += 1
	end

	if pushCount == 0 then
		return position
	end

	local separated = Vector3.new(x + pushX, position.Y, z + pushZ)
	if requireWalkable == true and not MovementService.isWalkablePosition(separated) then
		return position
	end

	reserveSlot(unitId, separated.X, separated.Z)
	return separated
end

local function nearestOccupantSeparationSq(
	unitId: number,
	x: number,
	z: number,
	occupants: { Occupant },
	ignoreUnitId: number?
): number
	local nearest = math.huge
	for _, occupant in occupants do
		if occupant.Id == unitId or occupant.Id == ignoreUnitId then
			continue
		end

		local distSq = distanceSquaredXZ(x, z, occupant.X, occupant.Z)
		if distSq < nearest then
			nearest = distSq
		end
	end
	return nearest
end

-- 직선 한 스텝이 다른 유닛과 겹치면 좌/우 각도를 시도합니다. 지형(강/벽)은 우회하지 않습니다.
local function pickAvoidanceStep(
	unitId: number,
	current: Vector3,
	desiredDir: Vector3,
	stepDistance: number,
	requireWalkable: boolean,
	occupants: { Occupant },
	ignoreUnitId: number?
): Vector3?
	local currentSepSq = nearestOccupantSeparationSq(unitId, current.X, current.Z, occupants, ignoreUnitId)
	local offsets = if unitId % 2 == 0 then STEER_OFFSETS_EVEN else STEER_OFFSETS_ODD
	local desiredAngle = math.atan2(desiredDir.Z, desiredDir.X)
	local best: Vector3? = nil
	local bestSepSq = currentSepSq
	local bestAlignment = -math.huge

	for _, offset in offsets do
		local angle = desiredAngle + offset
		local candidate = Vector3.new(
			current.X + math.cos(angle) * stepDistance,
			current.Y,
			current.Z + math.sin(angle) * stepDistance
		)
		if requireWalkable and not MovementService.isWalkablePosition(candidate) then
			continue
		end

		local sepSq = nearestOccupantSeparationSq(unitId, candidate.X, candidate.Z, occupants, ignoreUnitId)
		if sepSq >= UNIT_SPACING_SQ then
			return candidate
		end

		-- 이미 겹쳐 있으면 간격이 늘어나는 우회만 후보로 유지합니다.
		local alignment = math.cos(offset)
		if sepSq > bestSepSq + 1e-4 then
			best = candidate
			bestSepSq = sepSq
			bestAlignment = alignment
		elseif math.abs(sepSq - bestSepSq) <= 1e-4 and alignment > bestAlignment then
			best = candidate
			bestAlignment = alignment
		end
	end

	return best
end

-- 목표로 가는 전방 경로를 가로막는 점유 유닛 Id. 가까운 순.
function MovementService.findBlockingOccupantIds(
	unitId: number,
	position: Vector3,
	goal: Vector3,
	occupants: { Occupant },
	ignoreUnitId: number?
): { number }
	local dxGoal = goal.X - position.X
	local dzGoal = goal.Z - position.Z
	local goalDist = math.sqrt(dxGoal * dxGoal + dzGoal * dzGoal)
	if goalDist < 1e-4 then
		return {}
	end

	local dirX = dxGoal / goalDist
	local dirZ = dzGoal / goalDist
	local lookAhead = math.min(BLOCKER_LOOKAHEAD, goalDist)
	local ranked: { { Id: number, DistSq: number } } = {}

	for _, occupant in occupants do
		if occupant.Id == unitId or occupant.Id == ignoreUnitId then
			continue
		end

		local ox = occupant.X - position.X
		local oz = occupant.Z - position.Z
		local forward = ox * dirX + oz * dirZ
		if forward <= 0 or forward > lookAhead then
			continue
		end

		local distSq = ox * ox + oz * oz
		local lateralSq = distSq - forward * forward
		if lateralSq >= UNIT_SPACING_SQ then
			continue
		end

		table.insert(ranked, { Id = occupant.Id, DistSq = distSq })
	end

	table.sort(ranked, function(a, b)
		if a.DistSq == b.DistSq then
			return a.Id < b.Id
		end
		return a.DistSq < b.DistSq
	end)

	local ids: { number } = {}
	for _, entry in ranked do
		table.insert(ids, entry.Id)
	end
	return ids
end

-- goal 방향으로 speed*dt 만큼 이동. Walk 이면 강/다리 검사.
-- occupants 가 있으면 다른 유닛을 가로지르지 않고 우회합니다.
function MovementService.stepToward(
	position: Vector3,
	goal: Vector3,
	speed: number,
	deltaTime: number,
	moveType: Enums.MoveType,
	occupants: { Occupant }?,
	unitId: number?,
	ignoreUnitId: number?
): Vector3
	local current = position
	local requireWalkable = moveType == Enums.MoveType.Walk
	if requireWalkable and not MovementService.isWalkablePosition(current) then
		current = clampToWalkablePosition(current)
	end

	local flatGoal = Vector3.new(goal.X, current.Y, goal.Z)
	local toGoal = flatGoal - current
	local distance = toGoal.Magnitude
	local stepDistance = speed * deltaTime

	if distance <= math.max(stepDistance, ARRIVE_EPSILON) then
		local arrived = Vector3.new(flatGoal.X, current.Y, flatGoal.Z)
		if requireWalkable and not MovementService.isWalkablePosition(arrived) then
			return current
		end
		return arrived
	end

	local desiredDir = toGoal.Unit
	local nextPosition = current + desiredDir * stepDistance
	-- 강/벽 등 지형으로 막힌 직선은 제자리 유지. 유닛 우회는 walkable 한 직선에만 적용합니다.
	if requireWalkable and not MovementService.isWalkablePosition(nextPosition) then
		return current
	end

	if occupants ~= nil and unitId ~= nil then
		local directSepSq =
			nearestOccupantSeparationSq(unitId, nextPosition.X, nextPosition.Z, occupants, ignoreUnitId)
		if directSepSq < UNIT_SPACING_SQ then
			local avoided = pickAvoidanceStep(
				unitId,
				current,
				desiredDir,
				stepDistance,
				requireWalkable,
				occupants,
				ignoreUnitId
			)
			if avoided ~= nil then
				return avoided
			end
			return current
		end
	end

	return nextPosition
end

local function stepWalkToward(
	unitId: number,
	position: Vector3,
	goal: Vector3,
	speed: number,
	deltaTime: number,
	occupants: { Occupant }
): Vector3
	return MovementService.stepToward(
		position,
		goal,
		speed,
		deltaTime,
		Enums.MoveType.Walk,
		occupants,
		unitId
	)
end

-- 전투 AI용 Walk 이동: 타겟이 있으면 타겟으로, 없으면 Node 진영 이동.
-- inAttackRange 이면 정지. 새 위치를 반환합니다.
-- occupants 가 있으면 목표 좌표를 겹치지 않게 보정합니다.
function MovementService.stepCombatWalk(
	unitId: number,
	teamType: Enums.TeamType,
	position: Vector3,
	speed: number,
	deltaTime: number,
	targetPosition: Vector3?,
	inAttackRange: boolean,
	occupants: { Occupant }?
): Vector3
	if not MovementService.isWalkablePosition(position) then
		position = clampToWalkablePosition(position)
	end

	if inAttackRange then
		MovementService.reserveCurrentSlot(unitId, position)
		return position
	end

	local separationOccupants = occupants or {}

	if targetPosition ~= nil then
		-- 타겟 추적 중에는 Node 목표를 비웁니다. 타겟 소실 후 현재 위치에서 가장 가까운 Node를 다시 고릅니다.
		unitNodeGoals[unitId] = nil
		unitPendingLaneEntries[unitId] = nil
		unitPendingBridgeRoutes[unitId] = nil
		unitLaneEnded[unitId] = nil
		local separatedGoal =
			MovementService.resolveSeparationGoal(unitId, targetPosition, separationOccupants, true)
		return stepWalkToward(unitId, position, separatedGoal, speed, deltaTime, separationOccupants)
	end

	MovementService.registerUnitPathOrigin(unitId, position, nil, teamType)

	-- 레인 끝(단말 Node)에 도달한 뒤 타겟이 없으면 정지 → 타워 등 재탐색/공격 대기
	if unitLaneEnded[unitId] then
		MovementService.reserveCurrentSlot(unitId, position)
		return position
	end

	local nodeGoal: PathNode? = unitNodeGoals[unitId]
	if nodeGoal ~= nil and not isNodeForward(teamType, nodeGoal.Z, position.Z) then
		-- 타겟 추적 후 복귀 시 뒤에 남은 Node로 되돌아가지 않고 현재 위치에서 다시 고릅니다.
		if not hasArrivedAtNode(teamType, position, nodeGoal, nil) then
			unitNodeGoals[unitId] = nil
			nodeGoal = nil
		end
	end
	if nodeGoal == nil then
		nodeGoal = selectNextPathNodeInfo(teamType, position.X, position.Z, nil)
		if nodeGoal ~= nil then
			unitNodeGoals[unitId] = nodeGoal
			unitLaneX[unitId] = nodeGoal.X
		else
			-- 전진 Node 가 하나도 없으면 레인 끝으로 간주
			unitLaneEnded[unitId] = true
			MovementService.reserveCurrentSlot(unitId, position)
			return position
		end
	end

	if nodeGoal == nil then
		return position
	end

	local nodeGoalPosition = Vector3.new(nodeGoal.X, position.Y, nodeGoal.Z)
	local separatedNodeGoal = if nodeGoal.Name == BRIDGE_APPROACH_NODE_NAME
			or isExplicitBridgeRouteNode(nodeGoal)
		then nodeGoalPosition
		else MovementService.resolveSeparationGoal(unitId, nodeGoalPosition, separationOccupants, true)

	if hasArrivedAtNode(teamType, position, nodeGoal, separatedNodeGoal) then
		local bridgeRoute = unitPendingBridgeRoutes[unitId]
		if bridgeRoute ~= nil and #bridgeRoute > 0 then
			local nextBridgeNode = table.remove(bridgeRoute, 1) :: PathNode
			unitNodeGoals[unitId] = nextBridgeNode
			unitLaneX[unitId] = nextBridgeNode.X
			return stepWalkToward(
				unitId,
				position,
				Vector3.new(nextBridgeNode.X, position.Y, nextBridgeNode.Z),
				speed,
				deltaTime,
				separationOccupants
			)
		elseif bridgeRoute ~= nil then
			unitPendingBridgeRoutes[unitId] = nil
		end

		local pendingLaneEntry = unitPendingLaneEntries[unitId]
		if nodeGoal.Name == BRIDGE_APPROACH_NODE_NAME and pendingLaneEntry ~= nil then
			unitPendingLaneEntries[unitId] = nil
			unitNodeGoals[unitId] = pendingLaneEntry
			nodeGoal = pendingLaneEntry
			nodeGoalPosition = Vector3.new(nodeGoal.X, position.Y, nodeGoal.Z)
			separatedNodeGoal =
				MovementService.resolveSeparationGoal(unitId, nodeGoalPosition, separationOccupants, true)
			return stepWalkToward(unitId, position, separatedNodeGoal, speed, deltaTime, separationOccupants)
		end

		-- 모든 레인의 전진 Node 중 현재 위치에서 가장 가까운 것을 다음 목표로 사용
		local arrivedZ = nodeGoal.Z
		unitNodeGoals[unitId] = nil
		local nextNode = selectNextPathNodeInfo(teamType, position.X, position.Z, arrivedZ)
		if nextNode == nil then
			unitLaneEnded[unitId] = true
			MovementService.reserveCurrentSlot(unitId, position)
			return position
		end

		unitNodeGoals[unitId] = nextNode
		unitLaneX[unitId] = nextNode.X
		nodeGoal = nextNode
		nodeGoalPosition = Vector3.new(nodeGoal.X, position.Y, nodeGoal.Z)
		separatedNodeGoal =
			MovementService.resolveSeparationGoal(unitId, nodeGoalPosition, separationOccupants, true)
	end

	return stepWalkToward(unitId, position, separatedNodeGoal, speed, deltaTime, separationOccupants)
end

function MovementService.init()
	table.clear(MovementService.BasePoints)
	table.clear(occupiedBaseIndices)
	table.clear(bridgeZones)
	table.clear(groundZones)
	table.clear(wallZones)
	table.clear(pathNodes)
	table.clear(unitNodeGoals)
	table.clear(unitPendingLaneEntries)
	table.clear(unitPendingBridgeRoutes)
	table.clear(unitLaneX)
	table.clear(unitLaneEnded)
	table.clear(reservedSlots)
	table.clear(attackSlots)
	table.clear(attackSlotOwners)
	riverZone = nil
	walkZonesBound = false
	walkZonesBindWarned = false
	pathNodesBound = false
	pathNodesBindWarned = false

	MovementService.bindWalkEnvironment(false)
	MovementService.bindPathNodes(false)
end

function MovementService.setBasePoints(basePoints: { Vector3 })
	MovementService.BasePoints = table.clone(basePoints)
	table.clear(occupiedBaseIndices)
end

function MovementService.assignBasePoint(unitId: number): Vector3?
	for index, point in MovementService.BasePoints do
		if occupiedBaseIndices[index] == nil then
			occupiedBaseIndices[index] = unitId
			return point
		end
	end

	warn(`[MovementService] No free base point for unit '{unitId}'.`)
	return nil
end

function MovementService.releaseBasePoint(unitId: number)
	for index, occupantId in occupiedBaseIndices do
		if occupantId == unitId then
			occupiedBaseIndices[index] = nil
			return
		end
	end
end

function MovementService.assignBaseTowerPoint(unitId: number, baseTowerType: Enums.BaseTowerType): Vector3?
	local index = BASE_TOWER_INDICES[baseTowerType]
	if index == nil then
		warn(`[MovementService] Unknown base tower type '{baseTowerType}'.`)
		return nil
	end

	if index > #MovementService.BasePoints then
		warn(`[MovementService] Base point for '{baseTowerType}' is not configured.`)
		return nil
	end

	local point = MovementService.BasePoints[index]

	if occupiedBaseIndices[index] ~= nil then
		warn(`[MovementService] Base point for '{baseTowerType}' is already occupied.`)
		return nil
	end

	occupiedBaseIndices[index] = unitId
	return point
end

function MovementService.resolveSpawnPosition(
	unitId: number,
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

	if unit.WaypointIndex > #waypoints then
		unit.IsArrived = true
		return
	end

	local target = waypoints[unit.WaypointIndex]
	local toTarget = target - unit.Position
	local distance = toTarget.Magnitude
	local stepDistance = unit.Speed * deltaTime

	if distance <= math.max(stepDistance, ARRIVE_EPSILON) then
		if not MovementService.isWalkablePosition(target) then
			return
		end

		unit.Position = target

		if unit.WaypointIndex >= #waypoints then
			unit.IsArrived = true
		else
			unit.WaypointIndex += 1
		end
		return
	end

	local nextPosition = unit.Position + toTarget.Unit * stepDistance
	if not MovementService.isWalkablePosition(nextPosition) then
		return
	end

	unit.Position = nextPosition
end

local function stepFly(unit: MovingUnit, deltaTime: number)
	local goal = unit.Goal
	if goal == nil then
		return
	end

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

	unit.Progress = math.min(1, unit.Progress + (unit.Speed * deltaTime) / totalDistance)

	local linear = origin:Lerp(goal, unit.Progress)
	local arcOffset = math.sin(unit.Progress * math.pi) * FIRE_ARC_HEIGHT
	unit.Position = Vector3.new(linear.X, linear.Y + arcOffset, linear.Z)

	if unit.Progress >= 1 then
		unit.IsArrived = true
	end
end

function MovementService.step(unit: MovingUnit, deltaTime: number)
	if unit.IsArrived then
		return
	end

	if unit.MoveType == Enums.MoveType.Base or unit.MoveType == Enums.MoveType.Fix then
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

function MovementService.createMovingUnit(
	unitId: number,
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
