--!strict
--[[
	MovementService
	역할: MoveType별 배치·이동 및 상대 타워 좌표 기준 진영 이동을 담당합니다.

	MoveType 규칙:
	  - Base / Fix: 이동 없음
	  - Walk: 상대편 MainTower 좌표를 향해 지상 이동. Bridge 가능.
	  - Fly: 경로 무시, Y=IngameConstants.Fly.Height 공중 고도 유지 직선 이동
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
	  - Ground(Walk/Fire) 와 Fly 는 서로 다른 점유 레이어를 사용합니다.
	  - 같은 레이어끼리만 슬롯·겹침·밀침을 검사합니다. 공중 유닛은 지상 유닛과 XZ 가 겹쳐도 됩니다.
	  - 방어 엘리멘탈은 아군·적·다른 엘리멘탈의 이동 간격에서 빠지고, 그들도 엘리멘탈에게 밀리거나 막히지 않습니다. 지형·맵 경계와 타워 도달은 유지합니다.
	  - 목표에 같은 레이어의 다른 유닛·예약 슬롯이 있으면 주변 후보로 재배치
	  - 직선이 밀 수 없는 유닛에 막히면 군집 옆을 돌아가는 우회 지점을 잡고 목표로 진행
	  - 접촉한 뒤 유닛이 앞으로 가려 할 때만, 약간 앞+옆으로 각도를 바꿔 가며 밀 수 있는 곳으로 산개합니다.
	  - 밀침: Scale 이 큰 유닛이 작은 유닛을 밉니다. Scale 이 같은 아군은 나중에 생성된 유닛만 먼저 생성된 유닛을 밉니다.
	  - 가로막는 유닛이 적팀이고 밀 수 없으면 전투 쪽에서 해당 유닛을 타겟으로 지정
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local CollisionRules = require(Util:WaitForChild("CollisionRules"))
local MapLayoutUtil = require(Util:WaitForChild("MapLayoutUtil"))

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
export type OccupancyLayer = "Ground" | "Fly"

export type Occupant = {
	Id: number,
	X: number,
	Z: number,
	TeamType: Enums.TeamType?,
	Scale: number?,
	State: Enums.UnitState?,
	Layer: OccupancyLayer?,
	Elemental: boolean?,
}

type WalkZone = {
	CFrame: CFrame,
	HalfSize: Vector3,
}

type ReservedSlot = {
	X: number,
	Z: number,
	Layer: OccupancyLayer,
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
	Layer: OccupancyLayer,
}

type AttackSlotCandidate = {
	Spacing: number?,
	Key: string,
	Radius: number,
	Angle: number,
	X: number,
	Z: number,
	DistanceSq: number,
}

local MovementService = {}
local BossRules = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("BossRules"))

local FLY_HEIGHT = IngameConstants.Fly.Height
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
-- 경로가 막혔을 때 시도하는 우회 각도(라디안). 직전 우회 방향을 우선해 좌우 깜빡임을 줄입니다.
local STEER_OFFSETS_POS: { number } = { 0.45, -0.45, 0.9, -0.9, 1.15, -1.15 }
local STEER_OFFSETS_NEG: { number } = { -0.45, 0.45, -0.9, 0.9, -1.15, 1.15 }
-- 우회 해제 히스테리시스. 진입(UNIT_SPACING)보다 넓어야 매 프레임 직진/우회가 뒤집히지 않습니다.
local AVOID_EXIT_SPACING = UNIT_SPACING * 1.35
local AVOID_EXIT_SPACING_SQ = AVOID_EXIT_SPACING * AVOID_EXIT_SPACING
-- 겹침 밀림은 한 프레임에 걸음보다 크게 밀지 않습니다. 전진 성분 대부분은 옆으로만 남깁니다.
local SEPARATION_MAX_PUSH = 0.16
local SEPARATION_PARALLEL_KEEP = 0.2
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
local ATTACK_SLOT_REASSIGN_SECONDS = IngameConstants.MovementRecovery.StuckSeconds
local DETOUR_ARRIVE = 1.4
local DETOUR_SIDE_MARGIN = UNIT_SPACING * 1.75
local PATH_WALKABILITY_SAMPLE_STEP = 1
local UNIT_RADIUS_PER_SCALE = 2
local BRIDGE_APPROACH_MARGIN = 0.5
local BRIDGE_APPROACH_NODE_NAME = "__BridgeApproach"
local BLUE_BRIDGE_ENTRY_NODE_NAME = "Node_BlueBridgeEntry"
local RED_BRIDGE_ENTRY_NODE_NAME = "Node_RedBridgeEntry"

local ENVIRONMENT_FOLDER_NAME = "Environment"
local PATHS_FOLDER_NAME = "Paths"
local GROUND_FOLDER_NAME = "Ground"
local SIDE_FOLDER_NAME = "Side"
local GROUND_PART_NAME = "Ground"
local BRIDGE_PART_NAME = "Bridge"
local WALL_PART_NAME = "Wall"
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
-- 소환 후 상대 타워로 진군할 목표
local unitMarchGoals: { [number]: Vector3? } = {}
-- 유닛별 예약된 이동/대기 슬롯 (XZ). 같은 OccupancyLayer 끼리만 충돌 검사에 사용합니다.
local reservedSlots: { [number]: ReservedSlot } = {}
-- 유닛별 공격 슬롯과 슬롯 소유자.
local attackSlots: { [number]: AttackSlot? } = {}
local attackSlotOwners: { [string]: number } = {}
-- 유닛별 점유 레이어. 미지정이면 Ground.
local unitOccupancyLayers: { [number]: OccupancyLayer } = {}
local elementalUnits: { [number]: boolean } = {}
-- 우회 중이면 직진이 약간 열려도 우회를 유지합니다.
local unitAvoiding: { [number]: boolean } = {}
local unitSteerSign: { [number]: number } = {}
-- 밀침 좌/우 부호. 프레임마다 뒤집히지 않게 피밀린 유닛 기준으로 유지합니다.
local unitPushSide: { [number]: number } = {}
type DetourWaypoint = {
	X: number,
	Z: number,
	GoalX: number,
	GoalZ: number,
}
local unitDetours: { [number]: DetourWaypoint } = {}
-- 공격 자리로 갈 때만 같은 팀도 우회 장애물로 봅니다. 평소 진군에서는 밀 수 있는 아군을 막힘으로 치지 않습니다.
local unitSolidAllyDetour: { [number]: boolean } = {}
local failedAttackSlots: { [number]: { [string]: number } } = {}

local BASE_TOWER_INDICES: { [Enums.BaseTowerType]: number } = {
	MainTower = 1,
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

	for _, phaseFolder in MapLayoutUtil.getPhaseFolders(map) do
		local groundPart = phaseFolder:FindFirstChild(GROUND_PART_NAME)
		if groundPart ~= nil and groundPart:IsA("BasePart") then
			table.insert(groundZones, toWalkZone(groundPart))
		end

		local side = phaseFolder:FindFirstChild(SIDE_FOLDER_NAME)
		if side ~= nil then
			for _, descendant in side:GetDescendants() do
				if descendant:IsA("BasePart") then
					table.insert(wallZones, toWalkZone(descendant))
				end
			end
		end

		local environment = phaseFolder:FindFirstChild(ENVIRONMENT_FOLDER_NAME)
		local bridgePart = if environment ~= nil then environment:FindFirstChild(BRIDGE_PART_NAME) else nil
		if bridgePart ~= nil and bridgePart:IsA("BasePart") then
			table.insert(bridgeZones, toWalkZone(bridgePart))
		end
	end

	collectNamedParts(map:FindFirstChild("OutGround"), WALL_PART_NAME, wallZones)

	if #groundZones == 0 then
		if not walkZonesBindWarned then
			walkZonesBindWarned = true
			warn("[MovementService] Map.GameplayCore.Ground not found. Walk movement is blocked.")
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
	failedAttackSlots[unitId] = nil
	unitNodeGoals[unitId] = nil
	unitPendingLaneEntries[unitId] = nil
	unitPendingBridgeRoutes[unitId] = nil
	unitLaneX[unitId] = nil
	unitLaneEnded[unitId] = nil
	unitMarchGoals[unitId] = nil
	reservedSlots[unitId] = nil
	unitOccupancyLayers[unitId] = nil
	elementalUnits[unitId] = nil
	unitAvoiding[unitId] = nil
	unitSteerSign[unitId] = nil
	unitPushSide[unitId] = nil
	unitDetours[unitId] = nil
	local attackSlot = attackSlots[unitId]
	if attackSlot ~= nil then
		if attackSlotOwners[attackSlot.Key] == unitId then
			attackSlotOwners[attackSlot.Key] = nil
		end
		attackSlots[unitId] = nil
	end
end

function MovementService.setUnitMarchGoal(unitId: number, goal: Vector3)
	unitMarchGoals[unitId] = goal
	unitLaneEnded[unitId] = nil
end

function MovementService.getMarchGoalPosition(unitId: number, position: Vector3): Vector3?
	local goal = unitMarchGoals[unitId]
	if goal == nil then
		return nil
	end
	return Vector3.new(goal.X, position.Y, goal.Z)
end

local function nearestBridgePoint(position: Vector3): Vector3?
	ensureWalkZonesBound()
	local best: Vector3? = nil
	local bestDistanceSquared = math.huge
	for _, bridge in bridgeZones do
		local localPosition = bridge.CFrame:PointToObjectSpace(position)
		local clamped = Vector3.new(
			math.clamp(localPosition.X, -bridge.HalfSize.X, bridge.HalfSize.X),
			0,
			math.clamp(localPosition.Z, -bridge.HalfSize.Z, bridge.HalfSize.Z)
		)
		local world = bridge.CFrame:PointToWorldSpace(clamped)
		local dist = distanceSquaredXZ(position.X, position.Z, world.X, world.Z)
		if dist < bestDistanceSquared then
			best = Vector3.new(world.X, position.Y, world.Z)
			bestDistanceSquared = dist
		end
	end
	return best
end

local function resolveMarchWaypoint(position: Vector3, marchGoal: Vector3): Vector3
	local goal = Vector3.new(marchGoal.X, position.Y, marchGoal.Z)
	if isSegmentWalkable(position, goal) then
		return goal
	end
	if isOnBridge(position) then
		return goal
	end
	local bridgePoint = nearestBridgePoint(position)
	if bridgePoint ~= nil then
		return bridgePoint
	end
	return goal
end

function MovementService.registerUnitPathOrigin(
	unitId: number,
	position: Vector3,
	_unitType: number?,
	_teamType: Enums.TeamType?
)
	if unitMarchGoals[unitId] ~= nil or unitLaneEnded[unitId] then
		return
	end
	local _ = position
end

function MovementService.retargetNearestNode(
	unitId: number,
	_teamType: Enums.TeamType,
	_position: Vector3
)
	unitPendingLaneEntries[unitId] = nil
	unitPendingBridgeRoutes[unitId] = nil
	unitLaneEnded[unitId] = nil
	unitNodeGoals[unitId] = nil
end

function MovementService.isFollowingBridgeRoute(unitId: number): boolean
	return unitPendingBridgeRoutes[unitId] ~= nil
end

function MovementService.hasReachedLaneEnd(unitId: number): boolean
	return unitLaneEnded[unitId] == true
end

-- 현재 진군 목표. 없으면 팀 전방 한 칸을 반환합니다.
function MovementService.getPathGoalPosition(
	unitId: number,
	teamType: Enums.TeamType,
	position: Vector3
): Vector3
	local marchGoal = MovementService.getMarchGoalPosition(unitId, position)
	if marchGoal ~= nil then
		return marchGoal
	end

	local forwardZ = if teamType == Enums.TeamType.Blue then -1 else 1
	return Vector3.new(position.X, position.Y, position.Z + forwardZ)
end

function MovementService.getDefaultMoveSpeed(): number
	return DEFAULT_MOVE_SPEED
end

function MovementService.getArriveEpsilon(): number
	return ARRIVE_EPSILON
end

function MovementService.getBlockedAttackLeeway(): number
	return BLOCKER_LOOKAHEAD
end

function MovementService.getOccupancyLayer(moveType: Enums.MoveType?): OccupancyLayer
	if moveType == Enums.MoveType.Fly then
		return "Fly"
	end
	return "Ground"
end

function MovementService.setOccupancyLayer(unitId: number, layer: OccupancyLayer)
	unitOccupancyLayers[unitId] = layer
end

function MovementService.setElementalUnit(unitId: number, elemental: boolean)
	elementalUnits[unitId] = if elemental then true else nil
end

local function getUnitOccupancyLayer(unitId: number): OccupancyLayer
	return unitOccupancyLayers[unitId] or "Ground"
end

local function occupantLayer(occupant: Occupant): OccupancyLayer
	return occupant.Layer or unitOccupancyLayers[occupant.Id] or "Ground"
end

local function isSameOccupancyLayer(unitId: number, occupant: Occupant): boolean
	return occupantLayer(occupant) == getUnitOccupancyLayer(unitId)
end

local function occupantScale(occupant: Occupant): number
	if occupant.Scale == nil then
		return 1
	end
	return occupant.Scale
end

local function getOccupantById(occupants: { Occupant }, unitId: number): Occupant?
	for _, occupant in occupants do
		if occupant.Id == unitId then
			return occupant
		end
	end
	return nil
end

local function occupantSkipsSpacing(occupant: Occupant): boolean
	return occupant.Elemental == true or elementalUnits[occupant.Id] == true
end

local function moverSkipsSpacing(unitId: number, occupants: { Occupant }): boolean
	if elementalUnits[unitId] == true then
		return true
	end
	local mover = getOccupantById(occupants, unitId)
	return mover ~= nil and mover.Elemental == true
end

local function spacingExcluded(unitId: number, occupant: Occupant, occupants: { Occupant }): boolean
	return CollisionRules.ignoresUnitSpacing(moverSkipsSpacing(unitId, occupants), occupantSkipsSpacing(occupant))
end

function MovementService.canPushOccupant(
	pusherId: number,
	pusherTeam: Enums.TeamType?,
	pusherScale: number,
	occupant: Occupant
): boolean
	local theirScale = occupantScale(occupant)
	if pusherScale > theirScale + 1e-5 then
		return true
	end
	if pusherScale < theirScale - 1e-5 then
		return false
	end

	-- Scale 이 같으면 아군만 생성 순서로 결정합니다. 적끼리는 서로 밀 수 없습니다.
	if occupant.TeamType ~= nil and pusherTeam ~= nil and occupant.TeamType == pusherTeam then
		return pusherId > occupant.Id
	end
	return false
end

-- Scale 이 더 크면 아군·적 모두 밀고 지나갑니다. 우회는 같은 크기의 아군에게만 적용합니다.
local function pushesThrough(unitId: number, pusher: Occupant?, occupant: Occupant): boolean
	if pusher == nil then
		return false
	end
	if occupantScale(pusher) > occupantScale(occupant) + 1e-5 then
		return true
	end
	if
		unitSolidAllyDetour[unitId] == true
		and occupant.TeamType ~= nil
		and pusher.TeamType ~= nil
		and occupant.TeamType == pusher.TeamType
	then
		return false
	end
	return MovementService.canPushOccupant(pusher.Id, pusher.TeamType, occupantScale(pusher), occupant)
end

local function isSlotFree(x: number, z: number, unitId: number, occupants: { Occupant }): boolean
	if moverSkipsSpacing(unitId, occupants) then
		return true
	end
	local layer = getUnitOccupancyLayer(unitId)
	for _, occupant in occupants do
		if occupant.Id == unitId then
			continue
		end
		if spacingExcluded(unitId, occupant, occupants) then
			continue
		end
		if not isSameOccupancyLayer(unitId, occupant) then
			continue
		end

		local dx = occupant.X - x
		local dz = occupant.Z - z
		if dx * dx + dz * dz < UNIT_SPACING_SQ then
			return false
		end
	end

	for otherId, slot in reservedSlots do
		if otherId == unitId or elementalUnits[otherId] == true then
			continue
		end
		if (slot.Layer or "Ground") ~= layer then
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
	reservedSlots[unitId] = {
		X = x,
		Z = z,
		Layer = getUnitOccupancyLayer(unitId),
	}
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

-- 실제 정체 감시가 호출합니다. 우회/타겟 변경 자체는 감시 타이머를 초기화하지 않습니다.
function MovementService.recoverStuckUnit(unitId: number)
	local slot = attackSlots[unitId]
	if slot ~= nil then
		local failed = failedAttackSlots[unitId] or {}
		local now = os.clock()
		for key, expires in failed do if expires <= now then failed[key] = nil end end
		failed[slot.Key] = now + IngameConstants.MovementRecovery.FailedSlotCooldown
		failedAttackSlots[unitId] = failed
	end
	MovementService.releaseAttackSlot(unitId)
	unitDetours[unitId] = nil
	unitAvoiding[unitId] = nil
	unitSteerSign[unitId] = -(unitSteerSign[unitId] or 1)
	unitLaneEnded[unitId] = nil
end

function MovementService.releaseTargetAttackSlots(targetId: number)
	for unitId, attackSlot in attackSlots do
		if attackSlot == nil then
			continue
		end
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
	local spacingSq = (candidate.Spacing or UNIT_SPACING) ^ 2
	local layer = getUnitOccupancyLayer(unitId)
	if attackSlotOwners[candidate.Key] ~= nil and attackSlotOwners[candidate.Key] ~= unitId then
		return false
	end

	for otherUnitId, otherAttackSlot in attackSlots do
		if otherAttackSlot == nil then
			continue
		end
		if otherUnitId == unitId or otherAttackSlot.TargetId ~= targetId then
			continue
		end
		if (otherAttackSlot.Layer or "Ground") ~= layer then
			continue
		end

		local candidateRelativeX = math.cos(candidate.Angle) * candidate.Radius
		local candidateRelativeZ = math.sin(candidate.Angle) * candidate.Radius
		local otherRelativeX = math.cos(otherAttackSlot.Angle) * otherAttackSlot.Radius
		local otherRelativeZ = math.sin(otherAttackSlot.Angle) * otherAttackSlot.Radius
		local dx = otherRelativeX - candidateRelativeX
		local dz = otherRelativeZ - candidateRelativeZ
		if dx * dx + dz * dz < spacingSq then
			return false
		end
	end

	local candidatePosition = Vector3.new(candidate.X, 0, candidate.Z)
	if requireWalkable and not MovementService.isWalkablePosition(candidatePosition) then
		return false
	end

	if moverSkipsSpacing(unitId, occupants) then
		return true
	end

	for _, occupant in occupants do
		if occupant.Id == unitId or occupant.Id == targetId then
			continue
		end
		if spacingExcluded(unitId, occupant, occupants) then
			continue
		end
		if not isSameOccupancyLayer(unitId, occupant) then
			continue
		end

		local dx = occupant.X - candidate.X
		local dz = occupant.Z - candidate.Z
		if dx * dx + dz * dz < spacingSq then
			return false
		end
	end

	for otherId, slot in reservedSlots do
		if otherId == unitId or otherId == targetId or elementalUnits[otherId] == true then
			continue
		end
		if (slot.Layer or "Ground") ~= layer then
			continue
		end

		local dx = slot.X - candidate.X
		local dz = slot.Z - candidate.Z
		if dx * dx + dz * dz < spacingSq then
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
		Layer = getUnitOccupancyLayer(unitId),
	}
	attackSlots[unitId] = attackSlot
	attackSlotOwners[candidate.Key] = unitId
	reserveSlot(unitId, candidate.X, candidate.Z)
	return Vector3.new(candidate.X, position.Y, candidate.Z)
end

local function collectBlockingOccupantIds(
	unitId: number,
	position: Vector3,
	goal: Vector3,
	occupants: { Occupant },
	ignoreUnitId: number?,
	lookAheadLimit: number
): { number }
	local dxGoal = goal.X - position.X
	local dzGoal = goal.Z - position.Z
	local goalDist = math.sqrt(dxGoal * dxGoal + dzGoal * dzGoal)
	if goalDist < 1e-4 then
		return {}
	end

	local dirX = dxGoal / goalDist
	local dirZ = dzGoal / goalDist
	local lookAhead = math.min(lookAheadLimit, goalDist)
	if moverSkipsSpacing(unitId, occupants) then
		return {}
	end
	local ranked: { { Id: number, DistSq: number } } = {}
	local pusher = getOccupantById(occupants, unitId)

	for _, occupant in occupants do
		if occupant.Id == unitId or occupant.Id == ignoreUnitId then
			continue
		end
		if spacingExcluded(unitId, occupant, occupants) then
			continue
		end
		if not isSameOccupancyLayer(unitId, occupant) then
			continue
		end
		if pushesThrough(unitId, pusher, occupant) then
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

function MovementService.setSolidAllyDetour(unitId: number, enabled: boolean)
	unitSolidAllyDetour[unitId] = if enabled then true else nil
end

function MovementService.findBlockingOccupantIds(
	unitId: number,
	position: Vector3,
	goal: Vector3,
	occupants: { Occupant },
	ignoreUnitId: number?
): { number }
	return collectBlockingOccupantIds(unitId, position, goal, occupants, ignoreUnitId, BLOCKER_LOOKAHEAD)
end

function MovementService.hasSameTeamAhead(
	unitId: number,
	teamType: Enums.TeamType,
	position: Vector3,
	goal: Vector3,
	occupants: { Occupant }
): boolean
	local dxGoal = goal.X - position.X
	local dzGoal = goal.Z - position.Z
	local goalDistSq = dxGoal * dxGoal + dzGoal * dzGoal
	if goalDistSq < 1e-8 then
		return false
	end

	local goalDist = math.sqrt(goalDistSq)
	local dirX = dxGoal / goalDist
	local dirZ = dzGoal / goalDist
	local lookAhead = math.min(BLOCKER_LOOKAHEAD, goalDist)
	if moverSkipsSpacing(unitId, occupants) then
		return false
	end

	for _, occupant in occupants do
		if occupant.Id == unitId or occupant.TeamType ~= teamType then
			continue
		end
		if spacingExcluded(unitId, occupant, occupants) then
			continue
		end

		local ox = occupant.X - position.X
		local oz = occupant.Z - position.Z
		local forward = ox * dirX + oz * dirZ
		if forward <= 0 or forward > lookAhead then
			continue
		end

		local lateralSq = ox * ox + oz * oz - forward * forward
		if lateralSq < UNIT_SPACING_SQ then
			return true
		end
	end

	return false
end

local function isApproachClear(
	unitId: number,
	position: Vector3,
	goal: Vector3,
	occupants: { Occupant },
	ignoreUnitId: number?,
	requireWalkable: boolean
): boolean
	if requireWalkable and not MovementService.canWalkDirectly(position, goal) then
		return false
	end

	return #collectBlockingOccupantIds(unitId, position, goal, occupants, ignoreUnitId, math.huge) == 0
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
	deltaTime: number,
	bossTarget: boolean?,
	ranged: boolean?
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

		-- 실제로 우회 이동한 경우에만 거리 증가를 허용합니다. 제자리 우회는 정체입니다.
		if unitDetours[unitId] ~= nil and movedSq > ATTACK_SLOT_STUCK_DISTANCE * ATTACK_SLOT_STUCK_DISTANCE then
			existing.StuckElapsed = 0
		end
		if existing.StuckElapsed < ATTACK_SLOT_REASSIGN_SECONDS then
			reserveSlot(unitId, goal.X, goal.Z)
			return goal
		end

		-- 같은 위치에서 진행하지 못하면 즉시 슬롯을 포기하고 다른 각도/링을 찾습니다.
		excludedKey = existing.Key
		MovementService.releaseAttackSlot(unitId)
	end

	local spacing = if bossTarget then BossRules.AttackSpacing else UNIT_SPACING
	local maximumRadius = if bossTarget
		then BossRules.targetRadius(targetCollisionRadius, true) + attackRange - 0.15
		else targetCollisionRadius + math.max(attackRange - 0.15, 0.5)
	if bossTarget and maximumRadius < targetCollisionRadius + 0.15 then
		MovementService.reserveCurrentSlot(unitId, position)
		return position
	end
	local minimumRadius = math.min(
		maximumRadius,
		if bossTarget and ranged then math.max(targetCollisionRadius + 1, maximumRadius - spacing)
		else targetCollisionRadius + (if bossTarget then 1 else UNIT_SPACING)
	)
	local ringCount = math.max(1, math.ceil((maximumRadius - minimumRadius) / ATTACK_RING_SPACING) + 1)
	local candidates: { AttackSlotCandidate } = {}

	for ringIndex = 1, ringCount do
		local radius = math.min(maximumRadius, minimumRadius + (ringIndex - 1) * ATTACK_RING_SPACING)
		local slotCount = math.max(6, math.floor((math.pi * 2 * radius) / spacing))
		for slotIndex = 0, slotCount - 1 do
			local angle = (slotIndex / slotCount) * math.pi * 2
			local candidateX = targetPosition.X + math.cos(angle) * radius
			local candidateZ = targetPosition.Z + math.sin(angle) * radius
			table.insert(candidates, {
				Key = `{getUnitOccupancyLayer(unitId)}:{targetId}:{ringIndex}:{slotIndex}`,
				Spacing = spacing,
				Radius = radius,
				Angle = angle,
				X = candidateX,
				Z = candidateZ,
				DistanceSq = distanceSquaredXZ(position.X, position.Z, candidateX, candidateZ),
			})
		end
	end

	-- 가까운 옆자리보다 타겟에 더 붙는 안쪽 링을 먼저 고릅니다.
	table.sort(candidates, function(a, b)
		if math.abs(a.Radius - b.Radius) > 0.01 then
			return a.Radius < b.Radius
		end
		if a.DistanceSq == b.DistanceSq then
			return a.Key < b.Key
		end
		return a.DistanceSq < b.DistanceSq
	end)

	local fromTargetX = position.X - targetPosition.X
	local fromTargetZ = position.Z - targetPosition.Z
	local selfOccupant = getOccupantById(occupants, unitId)
	local teamType = if selfOccupant ~= nil then selfOccupant.TeamType else nil

	local function tryPick(requireApproachSide: boolean, requireClearPath: boolean, requireOpenApproach: boolean): Vector3?
		for _, candidate in candidates do
			local failed = failedAttackSlots[unitId]
			if failed ~= nil then
				local untilTime = failed[candidate.Key]
				if untilTime ~= nil and untilTime > os.clock() then continue end
				failed[candidate.Key] = nil
			end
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
			local candidateGoal = Vector3.new(candidate.X, position.Y, candidate.Z)
			if requireClearPath and not isApproachClear(unitId, position, candidateGoal, occupants, targetId, requireWalkable) then
				continue
			end
			if
				requireOpenApproach
				and teamType ~= nil
				and MovementService.hasSameTeamAhead(unitId, teamType, position, candidateGoal, occupants)
			then
				continue
			end

			return assignAttackCandidate(unitId, targetId, position, candidate)
		end
		return nil
	end

	-- 다가오는 쪽의 빈 자리, 없으면 타겟 360도 중 앞이 비는 공격 자리.
	local picked = tryPick(true, true, true)
		or tryPick(false, true, true)
		or tryPick(true, false, true)
		or tryPick(false, false, true)
		or tryPick(true, true, false)
		or tryPick(false, false, false)
	if picked ~= nil then
		return picked
	end

	-- 빈 슬롯이 없으면 접근 방향의 안쪽 링으로 이동해 우회/재시도를 합니다.
	if bossTarget then
		-- Do not fall back into a full ring and stack on another attacker.
		MovementService.reserveCurrentSlot(unitId, position)
		return position
	end
	local awayX = position.X - targetPosition.X
	local awayZ = position.Z - targetPosition.Z
	local awayDist = math.sqrt(awayX * awayX + awayZ * awayZ)
	if awayDist < 1e-4 then
		MovementService.reserveCurrentSlot(unitId, position)
		return position
	end
	local fallback = Vector3.new(
		targetPosition.X + (awayX / awayDist) * minimumRadius,
		position.Y,
		targetPosition.Z + (awayZ / awayDist) * minimumRadius
	)
	if requireWalkable and not MovementService.isWalkablePosition(fallback) then
		fallback = Vector3.new(targetPosition.X, position.Y, targetPosition.Z)
	end
	return fallback
end

function MovementService.isAtAttackPosition(position: Vector3, attackPosition: Vector3, bossTarget: boolean?): boolean
	return distanceSquaredXZ(position.X, position.Z, attackPosition.X, attackPosition.Z)
		<= (if bossTarget then 0.2 else ATTACK_SLOT_ARRIVE_EPSILON) ^ 2
end

function MovementService.hasAttackSlot(unitId: number): boolean
	return attackSlots[unitId] ~= nil
end

-- 근접: 접근 방향의 안쪽 링 빈 자리를 배정합니다.
-- 직선이 아군에 막혀도 슬롯은 유지하고, 실제 우회는 stepToward 가 처리합니다.
-- 이미 붙어 있거나 빈 자리가 없으면 nil → 사거리 안이면 제자리 공격, 밖이면 타겟으로 직진(우회).
function MovementService.getMeleeSurroundGoal(
	unitId: number,
	targetId: number,
	position: Vector3,
	targetPosition: Vector3,
	targetCollisionRadius: number,
	attackRange: number,
	occupants: { Occupant },
	requireWalkable: boolean,
	deltaTime: number
): Vector3?
	local maxRadius = targetCollisionRadius + math.max(attackRange - 0.15, 0.5)
	local closeRadius = math.min(maxRadius, targetCollisionRadius + UNIT_SPACING)
	local currentDistSq = distanceSquaredXZ(position.X, position.Z, targetPosition.X, targetPosition.Z)
	local closeArrive = closeRadius + ATTACK_SLOT_ARRIVE_EPSILON
	if currentDistSq <= closeArrive * closeArrive then
		MovementService.releaseAttackSlot(unitId)
		return nil
	end

	local existing = attackSlots[unitId]
	if existing ~= nil and existing.TargetId ~= targetId then
		MovementService.releaseAttackSlot(unitId)
		existing = nil
	end
	if existing ~= nil and math.abs(existing.Radius - closeRadius) > ATTACK_RING_SPACING then
		MovementService.releaseAttackSlot(unitId)
		existing = nil
	end

	if existing ~= nil then
		local goal = getAttackSlotPosition(targetPosition, existing, position.Y)
		if requireWalkable and not MovementService.isWalkablePosition(goal) then
			MovementService.releaseAttackSlot(unitId)
			existing = nil
		else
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
			if unitDetours[unitId] ~= nil and movedSq > ATTACK_SLOT_STUCK_DISTANCE * ATTACK_SLOT_STUCK_DISTANCE then
				existing.StuckElapsed = 0
			end

			if existing.StuckElapsed >= ATTACK_SLOT_REASSIGN_SECONDS then
				MovementService.releaseAttackSlot(unitId)
				existing = nil
			else
				reserveSlot(unitId, goal.X, goal.Z)
				return goal
			end
		end
	end

	local fromTargetX = position.X - targetPosition.X
	local fromTargetZ = position.Z - targetPosition.Z
	local selfOccupant = getOccupantById(occupants, unitId)
	local teamType = if selfOccupant ~= nil then selfOccupant.TeamType else nil
	local slotCount = math.max(6, math.floor((math.pi * 2 * closeRadius) / UNIT_SPACING))
	local candidates: { AttackSlotCandidate } = {}
	for slotIndex = 0, slotCount - 1 do
		local angle = (slotIndex / slotCount) * math.pi * 2
		local candidateX = targetPosition.X + math.cos(angle) * closeRadius
		local candidateZ = targetPosition.Z + math.sin(angle) * closeRadius
		table.insert(candidates, {
			Key = `{getUnitOccupancyLayer(unitId)}:{targetId}:melee:{slotIndex}`,
			Radius = closeRadius,
			Angle = angle,
			X = candidateX,
			Z = candidateZ,
			DistanceSq = distanceSquaredXZ(position.X, position.Z, candidateX, candidateZ),
		})
	end

	table.sort(candidates, function(a, b)
		local aSide = (a.X - targetPosition.X) * fromTargetX + (a.Z - targetPosition.Z) * fromTargetZ
		local bSide = (b.X - targetPosition.X) * fromTargetX + (b.Z - targetPosition.Z) * fromTargetZ
		local aNear = aSide >= 0
		local bNear = bSide >= 0
		if aNear ~= bNear then
			return aNear
		end
		if a.DistanceSq == b.DistanceSq then
			return a.Key < b.Key
		end
		return a.DistanceSq < b.DistanceSq
	end)

	local function tryPickMelee(requireOpenApproach: boolean, requireNearSide: boolean): Vector3?
		for _, candidate in candidates do
			if requireNearSide then
				local sideX = candidate.X - targetPosition.X
				local sideZ = candidate.Z - targetPosition.Z
				if sideX * fromTargetX + sideZ * fromTargetZ < 0 then
					continue
				end
			end
			if not isAttackCandidateFree(candidate, unitId, targetId, occupants, requireWalkable) then
				continue
			end
			local goal = Vector3.new(candidate.X, position.Y, candidate.Z)
			if requireOpenApproach then
				if not isApproachClear(unitId, position, goal, occupants, targetId, requireWalkable) then
					continue
				end
				if
					teamType ~= nil
					and MovementService.hasSameTeamAhead(unitId, teamType, position, goal, occupants)
				then
					continue
				end
			end

			return assignAttackCandidate(unitId, targetId, position, candidate)
		end
		return nil
	end

	-- 앞이 비는 가까운 자리, 그다음 타워를 한 바퀴 돌아 사거리에 들어가는 자리.
	return tryPickMelee(true, true) or tryPickMelee(true, false) or tryPickMelee(false, true)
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
		if keepDistSq <= SLOT_KEEP_DISTANCE * SLOT_KEEP_DISTANCE then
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
-- moveDir 가 있으면 전진 방향 밀림은 약하게, 옆으로는 천천히 밀어 떨림을 줄입니다.
function MovementService.separatePosition(
	unitId: number,
	position: Vector3,
	occupants: { Occupant },
	requireWalkable: boolean?,
	moveDir: Vector3?
): Vector3
	local x = position.X
	local z = position.Z
	local pushX = 0
	local pushZ = 0
	local pushCount = 0
	local pusher = getOccupantById(occupants, unitId)
	if moverSkipsSpacing(unitId, occupants) then
		return position
	end

	for _, occupant in occupants do
		if occupant.Id == unitId then
			continue
		end
		if spacingExcluded(unitId, occupant, occupants) then
			continue
		end
		if not isSameOccupancyLayer(unitId, occupant) then
			continue
		end
		if pusher ~= nil and MovementService.canPushOccupant(pusher.Id, pusher.TeamType, occupantScale(pusher), occupant) then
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

	local dir = moveDir
	if dir ~= nil then
		local dirLen = math.sqrt(dir.X * dir.X + dir.Z * dir.Z)
		if dirLen > 1e-4 then
			local dirX = dir.X / dirLen
			local dirZ = dir.Z / dirLen
			local parallel = pushX * dirX + pushZ * dirZ
			pushX -= dirX * parallel * (1 - SEPARATION_PARALLEL_KEEP)
			pushZ -= dirZ * parallel * (1 - SEPARATION_PARALLEL_KEEP)
		end
	end

	local pushMag = math.sqrt(pushX * pushX + pushZ * pushZ)
	if pushMag > SEPARATION_MAX_PUSH then
		local scale = SEPARATION_MAX_PUSH / pushMag
		pushX *= scale
		pushZ *= scale
	end

	local separated = Vector3.new(x + pushX, position.Y, z + pushZ)
	if requireWalkable == true and not MovementService.isWalkablePosition(separated) then
		return position
	end

	reserveSlot(unitId, separated.X, separated.Z)
	return separated
end

local PUSH_CHAIN_LIMIT = 16
local PUSH_HEADON_LATERAL = 0.05
-- 순수 옆(0)에서 전진 쪽(π/2)으로 기울이는 각도. 유닛마다 다른 각을 먼저 시도해 산개합니다.
local PUSH_SCATTER_MIN = 0.28
local PUSH_SCATTER_MAX = 1.05
local PUSH_SCATTER_COUNT = 7

local function hashUnitId(unitId: number): number
	local hashed = (unitId * 1103515245 + 12345) % 2147483647
	if hashed < 0 then
		hashed += 2147483647
	end
	return hashed
end

local function scatterAnglesFor(unitId: number): { number }
	local hashed = hashUnitId(unitId)
	local startT = (hashed % 1000) / 1000
	local span = PUSH_SCATTER_MAX - PUSH_SCATTER_MIN
	local angles: { number } = {}
	for index = 0, PUSH_SCATTER_COUNT - 1 do
		local t = (startT + index / PUSH_SCATTER_COUNT) % 1
		table.insert(angles, PUSH_SCATTER_MIN + t * span)
	end
	return angles
end

local function pushOffset(
	dirX: number,
	dirZ: number,
	perpX: number,
	perpZ: number,
	sign: number,
	angleFromLateral: number,
	stepLen: number
): (number, number)
	local sinA = math.sin(angleFromLateral)
	local cosA = math.cos(angleFromLateral)
	local ox = dirX * sinA + perpX * sign * cosA
	local oz = dirZ * sinA + perpZ * sign * cosA
	local olen = math.sqrt(ox * ox + oz * oz)
	if olen < 1e-5 then
		return perpX * sign * stepLen, perpZ * sign * stepLen
	end
	return ox / olen * stepLen, oz / olen * stepLen
end

local function tryApplyContactPushes(
	moverId: number,
	moverNextX: number,
	moverNextZ: number,
	stepX: number,
	stepZ: number,
	occupants: { Occupant },
	ignoreUnitId: number?,
	requireWalkable: boolean,
	positionY: number,
	contactPushes: { [number]: Vector3 },
	impassableCenter: Vector3?,
	impassableRadius: number?
): boolean
	local pusher = getOccupantById(occupants, moverId)
	if pusher == nil or moverSkipsSpacing(moverId, occupants) then
		return true
	end
	local stepLen = math.sqrt(stepX * stepX + stepZ * stepZ)
	if stepLen < 1e-5 then
		return true
	end

	local dirX = stepX / stepLen
	local dirZ = stepZ / stepLen
	local perpX = -dirZ
	local perpZ = dirX

	local backupX: { [number]: number } = {}
	local backupZ: { [number]: number } = {}
	for _, occupant in occupants do
		backupX[occupant.Id] = occupant.X
		backupZ[occupant.Id] = occupant.Z
	end

	local function restoreAll()
		for _, occupant in occupants do
			occupant.X = backupX[occupant.Id]
			occupant.Z = backupZ[occupant.Id]
		end
	end

	local function isPlaceFree(x: number, z: number): boolean
		if requireWalkable and not MovementService.isWalkablePosition(Vector3.new(x, positionY, z)) then
			return false
		end
		if impassableCenter ~= nil and impassableRadius ~= nil and impassableRadius > 0 then
			local boundX = x - impassableCenter.X
			local boundZ = z - impassableCenter.Z
			if boundX * boundX + boundZ * boundZ < impassableRadius * impassableRadius then
				return false
			end
		end
		return true
	end

	local function offsetFor(sign: number, angleFromLateral: number): (number, number)
		return pushOffset(dirX, dirZ, perpX, perpZ, sign, angleFromLateral, stepLen)
	end

	local function sideSignFor(occupant: Occupant): number
		local relX = occupant.X - pusher.X
		local relZ = occupant.Z - pusher.Z
		local lat = relX * perpX + relZ * perpZ
		local remembered = unitPushSide[occupant.Id]
		if remembered == 1 or remembered == -1 then
			if lat * remembered > -0.4 then
				return remembered
			end
		end

		local sign: number
		if lat > PUSH_HEADON_LATERAL then
			sign = 1
		elseif lat < -PUSH_HEADON_LATERAL then
			sign = -1
		else
			local leftOk = isPlaceFree(occupant.X + perpX * stepLen, occupant.Z + perpZ * stepLen)
			local rightOk = isPlaceFree(occupant.X - perpX * stepLen, occupant.Z - perpZ * stepLen)
			if leftOk ~= rightOk then
				sign = if leftOk then 1 else -1
			else
				sign = if (occupant.Id + moverId) % 2 == 0 then 1 else -1
			end
		end
		unitPushSide[occupant.Id] = sign
		return sign
	end

	local function pushOccupantWithDelta(
		occupant: Occupant,
		dx: number,
		dz: number,
		depth: number,
		displaced: { [number]: boolean }
	): boolean
		if displaced[occupant.Id] then
			return true
		end
		if depth > PUSH_CHAIN_LIMIT then
			return false
		end
		if occupant.Id == ignoreUnitId then
			return false
		end

		local newX = occupant.X + dx
		local newZ = occupant.Z + dz
		if not isPlaceFree(newX, newZ) then
			return false
		end

		displaced[occupant.Id] = true

		for _, other in occupants do
			if other.Id == occupant.Id or other.Id == moverId or other.Id == ignoreUnitId then
				continue
			end
			if spacingExcluded(moverId, other, occupants) then
				continue
			end
			if displaced[other.Id] then
				continue
			end

			local ox = other.X - newX
			local oz = other.Z - newZ
			if ox * ox + oz * oz >= UNIT_SPACING_SQ then
				continue
			end

			local canChain = MovementService.canPushOccupant(
					occupant.Id,
					occupant.TeamType,
					occupantScale(occupant),
					other
				)
				or MovementService.canPushOccupant(pusher.Id, pusher.TeamType, occupantScale(pusher), other)
			if not canChain then
				return false
			end
			if not pushOccupantWithDelta(other, dx, dz, depth + 1, displaced) then
				return false
			end
		end

		occupant.X = newX
		occupant.Z = newZ
		return true
	end

	local committed: { [number]: boolean } = {
		[moverId] = true,
	}

	for _, occupant in occupants do
		if occupant.Id == moverId or occupant.Id == ignoreUnitId or committed[occupant.Id] then
			continue
		end
		if spacingExcluded(moverId, occupant, occupants) then
			continue
		end
		if not isSameOccupancyLayer(moverId, occupant) then
			continue
		end

		local dx = occupant.X - moverNextX
		local dz = occupant.Z - moverNextZ
		if dx * dx + dz * dz >= UNIT_SPACING_SQ then
			continue
		end

		local fromMoverX = occupant.X - pusher.X
		local fromMoverZ = occupant.Z - pusher.Z
		if fromMoverX * stepX + fromMoverZ * stepZ <= 0 then
			continue
		end

		if not MovementService.canPushOccupant(pusher.Id, pusher.TeamType, occupantScale(pusher), occupant) then
			restoreAll()
			return false
		end

		local snapX: { [number]: number } = {}
		local snapZ: { [number]: number } = {}
		for _, other in occupants do
			snapX[other.Id] = other.X
			snapZ[other.Id] = other.Z
		end

		local sign = sideSignFor(occupant)
		local candidates: { { number } } = {}
		for _, angle in scatterAnglesFor(occupant.Id) do
			local dx, dz = offsetFor(sign, angle)
			table.insert(candidates, { dx, dz })
		end
		for _, angle in scatterAnglesFor(occupant.Id) do
			local dx, dz = offsetFor(-sign, angle)
			table.insert(candidates, { dx, dz })
		end

		local pushed = false
		for _, candidate in candidates do
			for _, other in occupants do
				other.X = snapX[other.Id]
				other.Z = snapZ[other.Id]
			end

			local displaced: { [number]: boolean } = {}
			for id, flag in committed do
				displaced[id] = flag
			end
			if pushOccupantWithDelta(occupant, candidate[1], candidate[2], 1, displaced) then
				for id, flag in displaced do
					committed[id] = flag
				end
				pushed = true
				break
			end
		end

		if not pushed then
			restoreAll()
			return false
		end
	end

	for _, occupant in occupants do
		if occupant.X ~= backupX[occupant.Id] or occupant.Z ~= backupZ[occupant.Id] then
			contactPushes[occupant.Id] = Vector3.new(occupant.X, positionY, occupant.Z)
		end
	end
	return true
end

-- 먼저 생성된 유닛이 나중 생성된 아군에 막히면, 자신이 좌·우로 양보합니다.
local function tryYieldAroundNewerAllies(
	moverId: number,
	current: Vector3,
	stepX: number,
	stepZ: number,
	occupants: { Occupant },
	ignoreUnitId: number?,
	requireWalkable: boolean,
	impassableCenter: Vector3?,
	impassableRadius: number?
): Vector3?
	local pusher = getOccupantById(occupants, moverId)
	if pusher == nil or moverSkipsSpacing(moverId, occupants) then
		return nil
	end
	local stepLen = math.sqrt(stepX * stepX + stepZ * stepZ)
	if stepLen < 1e-5 then
		return nil
	end

	local nextX = current.X + stepX
	local nextZ = current.Z + stepZ
	local blockedByNewer = false
	for _, occupant in occupants do
		if occupant.Id == moverId or occupant.Id == ignoreUnitId then
			continue
		end
		if spacingExcluded(moverId, occupant, occupants) then
			continue
		end
		if not isSameOccupancyLayer(moverId, occupant) then
			continue
		end
		if occupant.TeamType == nil or pusher.TeamType == nil or occupant.TeamType ~= pusher.TeamType then
			continue
		end
		if occupant.Id <= moverId then
			continue
		end
		local dx = occupant.X - nextX
		local dz = occupant.Z - nextZ
		if dx * dx + dz * dz < UNIT_SPACING_SQ then
			blockedByNewer = true
			break
		end
	end
	if not blockedByNewer then
		return nil
	end

	local dirX = stepX / stepLen
	local dirZ = stepZ / stepLen
	local perpX = -dirZ
	local perpZ = dirX

	local remembered = unitPushSide[moverId]
	local sign = if remembered == 1 or remembered == -1 then remembered else if moverId % 2 == 0 then 1 else -1

	local function isFree(x: number, z: number): boolean
		if requireWalkable and not MovementService.isWalkablePosition(Vector3.new(x, current.Y, z)) then
			return false
		end
		if impassableCenter ~= nil and impassableRadius ~= nil and impassableRadius > 0 then
			local boundX = x - impassableCenter.X
			local boundZ = z - impassableCenter.Z
			if boundX * boundX + boundZ * boundZ < impassableRadius * impassableRadius then
				return false
			end
		end
		for _, occupant in occupants do
			if occupant.Id == moverId or occupant.Id == ignoreUnitId then
				continue
			end
			if not isSameOccupancyLayer(moverId, occupant) then
				continue
			end
			local ox = occupant.X - x
			local oz = occupant.Z - z
			if ox * ox + oz * oz >= UNIT_SPACING_SQ then
				continue
			end
			if
				not MovementService.canPushOccupant(
					moverId,
					pusher.TeamType,
					occupantScale(pusher),
					occupant
				)
			then
				return false
			end
		end
		return true
	end

	local signs = { sign, -sign }
	for _, trySign in signs do
		for _, angle in scatterAnglesFor(moverId) do
			local dx, dz = pushOffset(dirX, dirZ, perpX, perpZ, trySign, angle, stepLen)
			local x = current.X + dx
			local z = current.Z + dz
			if isFree(x, z) then
				unitPushSide[moverId] = trySign
				return Vector3.new(x, current.Y, z)
			end
		end
	end
	return nil
end

local function nearestOccupantSeparationSq(
	unitId: number,
	x: number,
	z: number,
	occupants: { Occupant },
	ignoreUnitId: number?,
	skipPushable: boolean?
): number
	if moverSkipsSpacing(unitId, occupants) then
		return math.huge
	end
	local pusher = if skipPushable == true then getOccupantById(occupants, unitId) else nil
	local nearest = math.huge
	for _, occupant in occupants do
		if occupant.Id == unitId or occupant.Id == ignoreUnitId then
			continue
		end
		if spacingExcluded(unitId, occupant, occupants) then
			continue
		end
		if not isSameOccupancyLayer(unitId, occupant) then
			continue
		end
		if pushesThrough(unitId, pusher, occupant) then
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
	ignoreUnitId: number?,
	skipPushable: boolean?
): Vector3?
	local currentSepSq =
		nearestOccupantSeparationSq(unitId, current.X, current.Z, occupants, ignoreUnitId, skipPushable)
	local offsets: { number } = if unitSteerSign[unitId] == -1 then STEER_OFFSETS_NEG else STEER_OFFSETS_POS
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

		local sepSq =
			nearestOccupantSeparationSq(unitId, candidate.X, candidate.Z, occupants, ignoreUnitId, skipPushable)
		if sepSq >= UNIT_SPACING_SQ then
			unitSteerSign[unitId] = if offset >= 0 then 1 else -1
			return candidate
		end

		-- 이미 겹쳐 있으면 간격이 늘어나는 우회만 후보로 유지합니다.
		local alignment = math.cos(offset)
		if sepSq > bestSepSq + 1e-4 then
			best = candidate
			bestSepSq = sepSq
			bestAlignment = alignment
			unitSteerSign[unitId] = if offset >= 0 then 1 else -1
		elseif math.abs(sepSq - bestSepSq) <= 1e-4 and alignment > bestAlignment then
			best = candidate
			bestAlignment = alignment
			unitSteerSign[unitId] = if offset >= 0 then 1 else -1
		end
	end

	-- 전진 성분이 거의 없는 겹침 보정은 좌우 와리가리만 만듭니다.
	if best ~= nil then
		local forward = (best.X - current.X) * desiredDir.X + (best.Z - current.Z) * desiredDir.Z
		if forward < stepDistance * 0.25 then
			return nil
		end
	end
	return best
end

local CLUSTER_LINK_DIST_SQ = (UNIT_SPACING * 2.15) * (UNIT_SPACING * 2.15)
local GOAL_SHIFT_RECOMPUTE = 2

local function collectDetourCluster(
	unitId: number,
	position: Vector3,
	goal: Vector3,
	occupants: { Occupant },
	ignoreUnitId: number?
): { Occupant }
	local blockingIds = collectBlockingOccupantIds(unitId, position, goal, occupants, ignoreUnitId, math.huge)
	if #blockingIds == 0 then
		return {}
	end

	local inCluster: { [number]: boolean } = {}
	for _, id in blockingIds do
		inCluster[id] = true
	end

	local changed = true
	while changed do
		changed = false
		for _, occupant in occupants do
			if occupant.Id == unitId or occupant.Id == ignoreUnitId or inCluster[occupant.Id] then
				continue
			end
			if not isSameOccupancyLayer(unitId, occupant) then
				continue
			end
			for _, other in occupants do
				if not inCluster[other.Id] then
					continue
				end
				if distanceSquaredXZ(occupant.X, occupant.Z, other.X, other.Z) <= CLUSTER_LINK_DIST_SQ then
					inCluster[occupant.Id] = true
					changed = true
					break
				end
			end
		end
	end

	local cluster: { Occupant } = {}
	for _, occupant in occupants do
		if inCluster[occupant.Id] then
			table.insert(cluster, occupant)
		end
	end
	return cluster
end

local function computeDetourWaypoint(
	unitId: number,
	position: Vector3,
	goal: Vector3,
	occupants: { Occupant },
	ignoreUnitId: number?,
	requireWalkable: boolean
): Vector3?
	local cluster = collectDetourCluster(unitId, position, goal, occupants, ignoreUnitId)
	if #cluster == 0 then
		return nil
	end

	local dx = goal.X - position.X
	local dz = goal.Z - position.Z
	local dist = math.sqrt(dx * dx + dz * dz)
	if dist < DETOUR_ARRIVE then
		return nil
	end

	local dirX = dx / dist
	local dirZ = dz / dist
	local perpX = -dirZ
	local perpZ = dirX

	local minLat = math.huge
	local maxLat = -math.huge
	local maxFwd = 0
	for _, occupant in cluster do
		local ox = occupant.X - position.X
		local oz = occupant.Z - position.Z
		local fwd = ox * dirX + oz * dirZ
		local lat = ox * perpX + oz * perpZ
		if lat < minLat then
			minLat = lat
		end
		if lat > maxLat then
			maxLat = lat
		end
		if fwd > maxFwd then
			maxFwd = fwd
		end
	end

	local sign = unitSteerSign[unitId]
	if sign ~= 1 and sign ~= -1 then
		sign = if math.abs(minLat) <= math.abs(maxLat) then -1 else 1
		unitSteerSign[unitId] = sign
	end

	local along = math.min(dist, math.max(UNIT_SPACING, maxFwd + UNIT_SPACING * 0.35))

	local function tryWaypoint(trySign: number, tryAlong: number): Vector3?
		local lat = if trySign < 0 then minLat - DETOUR_SIDE_MARGIN else maxLat + DETOUR_SIDE_MARGIN
		local waypoint = Vector3.new(
			position.X + dirX * tryAlong + perpX * lat,
			position.Y,
			position.Z + dirZ * tryAlong + perpZ * lat
		)
		if requireWalkable and not MovementService.isWalkablePosition(waypoint) then
			return nil
		end
		if requireWalkable and not MovementService.canWalkDirectly(position, waypoint) then
			return nil
		end
		if nearestOccupantSeparationSq(unitId, waypoint.X, waypoint.Z, occupants, ignoreUnitId) < UNIT_SPACING_SQ then
			return nil
		end
		return waypoint
	end

	local waypoint = tryWaypoint(sign, along)
	if waypoint == nil then
		local flipped = -sign
		waypoint = tryWaypoint(flipped, along)
		if waypoint ~= nil then
			unitSteerSign[unitId] = flipped
		end
	end
	if waypoint == nil then
		waypoint = tryWaypoint(sign, UNIT_SPACING * 0.5)
	end
	if waypoint == nil then
		waypoint = tryWaypoint(-sign, UNIT_SPACING * 0.5)
	end
	return waypoint
end

local function resolveSteerGoal(
	unitId: number,
	position: Vector3,
	goal: Vector3,
	occupants: { Occupant },
	ignoreUnitId: number?,
	requireWalkable: boolean
): Vector3
	local blocking = collectBlockingOccupantIds(unitId, position, goal, occupants, ignoreUnitId, math.huge)
	if #blocking == 0 then
		unitDetours[unitId] = nil
		return goal
	end

	local existing = unitDetours[unitId]
	if existing ~= nil then
		local goalShiftSq = distanceSquaredXZ(goal.X, goal.Z, existing.GoalX, existing.GoalZ)
		local atWaypoint = distanceSquaredXZ(position.X, position.Z, existing.X, existing.Z)
			<= DETOUR_ARRIVE * DETOUR_ARRIVE
		if not atWaypoint and goalShiftSq <= GOAL_SHIFT_RECOMPUTE * GOAL_SHIFT_RECOMPUTE then
			return Vector3.new(existing.X, position.Y, existing.Z)
		end
		unitDetours[unitId] = nil
	end

	local waypoint = computeDetourWaypoint(unitId, position, goal, occupants, ignoreUnitId, requireWalkable)
	if waypoint == nil then
		if existing ~= nil and not (
			distanceSquaredXZ(position.X, position.Z, existing.X, existing.Z) <= DETOUR_ARRIVE * DETOUR_ARRIVE
		) then
			unitDetours[unitId] = existing
			return Vector3.new(existing.X, position.Y, existing.Z)
		end
		return goal
	end

	unitDetours[unitId] = {
		X = waypoint.X,
		Z = waypoint.Z,
		GoalX = goal.X,
		GoalZ = goal.Z,
	}
	return waypoint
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
	ignoreUnitId: number?,
	contactPushes: { [number]: Vector3 }?,
	impassableCenter: Vector3?,
	impassableRadius: number?
): Vector3
	local current = position
	if moveType == Enums.MoveType.Fly then
		current = MovementService.applyFlyAltitude(current)
	end
	local requireWalkable = moveType == Enums.MoveType.Walk
	if requireWalkable and not MovementService.isWalkablePosition(current) then
		current = clampToWalkablePosition(current)
	end

	local flatGoal = Vector3.new(goal.X, current.Y, goal.Z)
	if occupants ~= nil and unitId ~= nil then
		flatGoal = resolveSteerGoal(unitId, current, flatGoal, occupants, ignoreUnitId, requireWalkable)
	end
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
		local avoidThresholdSq = if unitAvoiding[unitId] then AVOID_EXIT_SPACING_SQ else UNIT_SPACING_SQ
		local skipPushable = true
		local unpushableSepSq = nearestOccupantSeparationSq(
			unitId,
			nextPosition.X,
			nextPosition.Z,
			occupants,
			ignoreUnitId,
			skipPushable
		)
		if unpushableSepSq < avoidThresholdSq then
			unitAvoiding[unitId] = true
			local avoided = pickAvoidanceStep(
				unitId,
				current,
				desiredDir,
				stepDistance,
				requireWalkable,
				occupants,
				ignoreUnitId,
				skipPushable
			)
			if avoided == nil then
				return current
			end
			nextPosition = avoided
		else
			unitAvoiding[unitId] = nil
			if unitDetours[unitId] == nil then
				unitSteerSign[unitId] = nil
			end
		end

		local pushes = contactPushes or {}
		local stepX = nextPosition.X - current.X
		local stepZ = nextPosition.Z - current.Z
		if
			not tryApplyContactPushes(
				unitId,
				nextPosition.X,
				nextPosition.Z,
				stepX,
				stepZ,
				occupants,
				ignoreUnitId,
				requireWalkable,
				current.Y,
				pushes,
				impassableCenter,
				impassableRadius
			)
		then
			local yielded = tryYieldAroundNewerAllies(
				unitId,
				current,
				stepX,
				stepZ,
				occupants,
				ignoreUnitId,
				requireWalkable,
				impassableCenter,
				impassableRadius
			)
			if yielded ~= nil then
				local yieldStepX = yielded.X - current.X
				local yieldStepZ = yielded.Z - current.Z
				tryApplyContactPushes(
					unitId,
					yielded.X,
					yielded.Z,
					yieldStepX,
					yieldStepZ,
					occupants,
					ignoreUnitId,
					requireWalkable,
					current.Y,
					pushes,
					impassableCenter,
					impassableRadius
				)
				return yielded
			end
			unitAvoiding[unitId] = true
			local packedAvoid = pickAvoidanceStep(
				unitId,
				current,
				desiredDir,
				stepDistance,
				requireWalkable,
				occupants,
				ignoreUnitId,
				false
			)
			if packedAvoid == nil then
				return current
			end
			local avoidStepX = packedAvoid.X - current.X
			local avoidStepZ = packedAvoid.Z - current.Z
			if
				not tryApplyContactPushes(
					unitId,
					packedAvoid.X,
					packedAvoid.Z,
					avoidStepX,
					avoidStepZ,
					occupants,
					ignoreUnitId,
					requireWalkable,
					current.Y,
					pushes,
					impassableCenter,
					impassableRadius
				)
			then
				return current
			end
			return packedAvoid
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
	occupants: { Occupant },
	contactPushes: { [number]: Vector3 }?
): Vector3
	return MovementService.stepToward(
		position,
		goal,
		speed,
		deltaTime,
		Enums.MoveType.Walk,
		occupants,
		unitId,
		nil,
		contactPushes
	)
end

-- 전투 AI용 Walk 이동: 타겟이 있으면 타겟으로, 없으면 상대 타워로 진군.
-- inAttackRange 이면 정지. 새 위치를 반환합니다.
-- occupants 가 있으면 목표 좌표를 겹치지 않게 보정합니다.
function MovementService.stepCombatWalk(
	unitId: number,
	_teamType: Enums.TeamType,
	position: Vector3,
	speed: number,
	deltaTime: number,
	targetPosition: Vector3?,
	inAttackRange: boolean,
	occupants: { Occupant }?,
	contactPushes: { [number]: Vector3 }?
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
		unitLaneEnded[unitId] = nil
		local separatedGoal =
			MovementService.resolveSeparationGoal(unitId, targetPosition, separationOccupants, true)
		return stepWalkToward(unitId, position, separatedGoal, speed, deltaTime, separationOccupants, contactPushes)
	end

	local marchGoal = unitMarchGoals[unitId]
	if marchGoal == nil then
		unitLaneEnded[unitId] = true
		MovementService.reserveCurrentSlot(unitId, position)
		return position
	end

	local distanceSq = distanceSquaredXZ(position.X, position.Z, marchGoal.X, marchGoal.Z)
	if distanceSq <= NODE_ARRIVE_EPSILON * NODE_ARRIVE_EPSILON then
		unitLaneEnded[unitId] = true
		MovementService.reserveCurrentSlot(unitId, position)
		return position
	end

	unitLaneEnded[unitId] = nil
	local waypoint = resolveMarchWaypoint(position, marchGoal)
	local separatedGoal = MovementService.resolveSeparationGoal(unitId, waypoint, separationOccupants, true)
	return stepWalkToward(unitId, position, separatedGoal, speed, deltaTime, separationOccupants, contactPushes)
end

function MovementService.init()
	table.clear(failedAttackSlots)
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
	table.clear(unitMarchGoals)
	table.clear(reservedSlots)
	table.clear(attackSlots)
	table.clear(attackSlotOwners)
	table.clear(unitOccupancyLayers)
	table.clear(elementalUnits)
	table.clear(unitAvoiding)
	table.clear(unitSteerSign)
	table.clear(unitPushSide)
	table.clear(unitDetours)
	riverZone = nil
	walkZonesBound = false
	walkZonesBindWarned = false
	pathNodesBound = false
	pathNodesBindWarned = false

	MovementService.bindWalkEnvironment(false)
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

function MovementService.getFlyHeight(): number
	return FLY_HEIGHT
end

function MovementService.applyFlyAltitude(position: Vector3): Vector3
	return Vector3.new(position.X, FLY_HEIGHT, position.Z)
end

function MovementService.resolveSpawnPosition(
	unitId: number,
	moveType: Enums.MoveType,
	requestedPosition: Vector3
): Vector3?
	if moveType == Enums.MoveType.Base then
		return MovementService.assignBasePoint(unitId)
	end

	if moveType == Enums.MoveType.Fly then
		return MovementService.applyFlyAltitude(requestedPosition)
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

	local flyTarget = MovementService.applyFlyAltitude(goal)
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
	elseif unit.MoveType == Enums.MoveType.Collision then
		stepWalk(unit, deltaTime)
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
	local position = spawnPosition
	if moveType == Enums.MoveType.Fly then
		position = MovementService.applyFlyAltitude(spawnPosition)
	end

	return {
		Id = unitId,
		MoveType = moveType,
		Position = position,
		Speed = speed,
		Waypoints = config and config.Waypoints,
		WaypointIndex = 1,
		Goal = config and config.Goal,
		Origin = position,
		Progress = 0,
		IsArrived = false,
	}
end

return MovementService
