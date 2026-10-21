--!strict
--[[
	PlacementGeometryUtil
	클라이언트 미리보기와 서버 최종 검증이 같은 소환 반경·영역 판정을 사용합니다.
]]

local Workspace = game:GetService("Workspace")

local Shared = script.Parent.Parent
local Enums = require(Shared:WaitForChild("Enums"))
local Data = Shared:WaitForChild("Data")
local UnitData = require(Data:WaitForChild("UnitData"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))
local MapLayoutUtil = require(script.Parent:WaitForChild("MapLayoutUtil"))

export type NoSpawnZoneMode = "AllTower" | "NoLeftTower" | "NoRightTower" | "NoTower"

type ZoneBox = {
	CFrame: CFrame,
	Size: Vector3,
	-- 타워처럼 XZ 원형 영역이면 실제 충돌 반지름을 사용합니다.
	Radius: number?,
	-- UnionOperation 등 실제 메시 충돌이 필요한 Part.
	Part: BasePart?,
}

local FOOTPRINT_RADIUS_PER_SCALE = 2
local BOUNDARY_EPSILON = 0.05
local MAX_ABSOLUTE_COORDINATE = 1_000_000
local CORRECT_SEARCH_STEP = 1.0
local CORRECT_SEARCH_MAX = 48
local CORRECT_SEARCH_RAYS = 32
local CORRECT_CACHE_EPSILON_SQ = 0.25
local MESH_PROBE_VERTICAL_SIZE = 24
local MESH_RAY_SAMPLES = 16
local GROUND_RAY_ORIGIN_Y = 200
local GROUND_RAY_DISTANCE = 400

local PlacementGeometryUtil = {}

local cachedAllowedZones: { BasePart }? = nil
local cachedForbiddenKey: string? = nil
local cachedForbiddenZones: { ZoneBox }? = nil
local lastCorrectionUnitId: number? = nil
local lastCorrectionMode: string? = nil
local lastCorrectionX = 0
local lastCorrectionZ = 0
local lastCorrectionResult: Vector3? = nil
local lastCorrectionHasResult = false

local function usesMeshCollision(part: BasePart): boolean
	local className = part.ClassName
	return className == "UnionOperation"
		or className == "IntersectOperation"
		or className == "PartOperation"
		or part:IsA("UnionOperation")
		or part:IsA("MeshPart")
		or part:IsA("TriangleMeshPart")
end

-- PreciseConvexDecomposition 은 L자 Union 의 확장 소환 구멍(NoRightTower 등)을
-- convex hull 로 메워 NoLeftTower 와 비대칭 오탐을 만듭니다. Default CSG 를 사용합니다.
local function ensureAccurateUnionCollision(part: BasePart)
	if not usesMeshCollision(part) then
		return
	end

	local readOk, currentFidelity = pcall(function()
		return (part :: TriangleMeshPart).CollisionFidelity
	end)
	if readOk and currentFidelity == Enum.CollisionFidelity.Default then
		return
	end

	pcall(function()
		(part :: TriangleMeshPart).CollisionFidelity = Enum.CollisionFidelity.Default
	end)
end

local function toZoneBox(part: BasePart): ZoneBox
	return {
		CFrame = part.CFrame,
		Size = part.Size,
		Radius = nil,
		Part = part,
	}
end

local function circleIntersectsMeshPart(part: BasePart, center: Vector3, radius: number): boolean
	-- Union AABB 는 L자 구멍까지 덮지만, 실제 CSG 와 XZ 원이 겹칠 때만 금지합니다.
	ensureAccurateUnionCollision(part)

	local previousCanQuery = part.CanQuery
	part.CanQuery = true

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { part }

	local rayTop = center.Y + MESH_PROBE_VERTICAL_SIZE * 0.5
	local rayDirection = Vector3.new(0, -MESH_PROBE_VERTICAL_SIZE, 0)

	local function columnHitsMesh(x: number, z: number): boolean
		return Workspace:Raycast(Vector3.new(x, rayTop, z), rayDirection, params) ~= nil
	end

	local intersects = columnHitsMesh(center.X, center.Z)
	if not intersects and radius > BOUNDARY_EPSILON then
		for sampleIndex = 0, MESH_RAY_SAMPLES - 1 do
			local angle = (sampleIndex / MESH_RAY_SAMPLES) * math.pi * 2
			if columnHitsMesh(
				center.X + math.cos(angle) * radius,
				center.Z + math.sin(angle) * radius
			) then
				intersects = true
				break
			end
		end
	end

	part.CanQuery = previousCanQuery
	return intersects
end

local function getMap(): Instance?
	return Workspace:FindFirstChild("Map")
end

local function snapResultToGroundSurface(position: Vector3?): Vector3?
	if position == nil then
		return nil
	end

	local groundY = PlacementGeometryUtil.getGroundSurfaceY(position.X, position.Z)
	if groundY == nil then
		return nil
	end

	return Vector3.new(position.X, groundY, position.Z)
end

local function addWallZones(result: { ZoneBox }, map: Instance)
	for _, part in MapLayoutUtil.collectSideParts(map) do
		table.insert(result, toZoneBox(part))
	end

	local outGround = map:FindFirstChild("OutGround")
	if outGround == nil then
		return
	end
	local wall = outGround:FindFirstChild("Wall")
	if wall ~= nil and wall:IsA("BasePart") then
		table.insert(result, toZoneBox(wall))
	end
end

local function areCachedPartsValid(parts: { BasePart }): boolean
	for _, part in parts do
		if part.Parent == nil then
			return false
		end
	end
	return #parts > 0
end

local function areCachedZonesValid(zones: { ZoneBox }): boolean
	for _, zone in zones do
		local part = zone.Part
		if part ~= nil and part.Parent == nil then
			return false
		end
	end
	return true
end

local function getAllowedZones(): { BasePart }
	local cached = cachedAllowedZones
	if cached ~= nil and areCachedPartsValid(cached) then
		return cached
	end

	local map = getMap()
	if map == nil then
		cachedAllowedZones = nil
		return {}
	end

	local result = MapLayoutUtil.collectGroundParts(map, MapLayoutUtil.getPlacementPhases())
	cachedAllowedZones = if #result > 0 then result else nil
	return result
end

local function getHorizontalAxes(cframe: CFrame): (string, string)
	local absRightY = math.abs(cframe.RightVector.Y)
	local absUpY = math.abs(cframe.UpVector.Y)
	local absLookY = math.abs(cframe.LookVector.Y)
	if absRightY >= absUpY and absRightY >= absLookY then
		return "Y", "Z"
	elseif absUpY >= absLookY then
		return "X", "Z"
	end
	return "X", "Y"
end

local function sizeOnAxis(size: Vector3, axis: string): number
	if axis == "X" then
		return size.X
	elseif axis == "Y" then
		return size.Y
	end
	return size.Z
end

local function toCircularTowerZone(cframe: CFrame, size: Vector3): ZoneBox
	-- 타워 Part 가 세로로 길어도 XZ 발자국만 금지합니다. Size.Y(높이) 를 반지름으로 쓰면
	-- Blue 타워 하나가 맵 대부분을 막는 오탐이 납니다.
	local axisA, axisB = getHorizontalAxes(cframe)
	local footprintRadius = math.max(sizeOnAxis(size, axisA), sizeOnAxis(size, axisB)) * 0.5
	return {
		CFrame = cframe,
		Size = size,
		Radius = footprintRadius,
	}
end

local function getTowerZone(instance: Instance?): ZoneBox?
	if instance == nil then
		return nil
	end

	if instance:IsA("BasePart") then
		return toCircularTowerZone(instance.CFrame, instance.Size)
	end
	if instance:IsA("Model") then
		local root = instance.PrimaryPart
			or instance:FindFirstChild("HumanoidRootPart")
			or instance:FindFirstChildWhichIsA("BasePart")
		if root ~= nil and root:IsA("BasePart") then
			return toCircularTowerZone(root.CFrame, root.Size)
		end

		local ok, boundingCFrame, boundingSize = pcall(instance.GetBoundingBox, instance)
		if ok then
			return toCircularTowerZone(boundingCFrame, boundingSize)
		end
	end
	return nil
end

local function addTowerZones(result: { ZoneBox }, map: Instance)
	for phase = 1, MapLayoutUtil.PHASE_COUNT do
		local zone = getTowerZone(MapLayoutUtil.getTower(phase, Enums.TeamType.Blue, map))
		if zone ~= nil then
			table.insert(result, zone)
		end
	end
end

local function getForbiddenZones(_mode: string?, _moveType: Enums.MoveType): { ZoneBox }
	local cacheKey = "static"
	local cached = cachedForbiddenZones
	if cachedForbiddenKey == cacheKey and cached ~= nil and areCachedZonesValid(cached) then
		return cached
	end

	local result: { ZoneBox } = {}
	local map = getMap()
	if map == nil then
		return result
	end

	addTowerZones(result, map)
	addWallZones(result, map)

	cachedForbiddenKey = cacheKey
	cachedForbiddenZones = result
	return result
end

local function componentOnAxis(position: Vector3, axis: string): number
	if axis == "X" then
		return position.X
	elseif axis == "Y" then
		return position.Y
	end
	return position.Z
end

local function withAxisComponents(
	localPosition: Vector3,
	axisA: string,
	valueA: number,
	axisB: string,
	valueB: number
): Vector3
	local x = localPosition.X
	local y = localPosition.Y
	local z = localPosition.Z
	if axisA == "X" then
		x = valueA
	elseif axisA == "Y" then
		y = valueA
	else
		z = valueA
	end
	if axisB == "X" then
		x = valueB
	elseif axisB == "Y" then
		y = valueB
	else
		z = valueB
	end
	return Vector3.new(x, y, z)
end

local function isPointInsidePartXZ(point: Vector3, part: BasePart): boolean
	local localPosition = part.CFrame:PointToObjectSpace(point)
	local axisA, axisB = getHorizontalAxes(part.CFrame)
	local halfA = sizeOnAxis(part.Size, axisA) * 0.5
	local halfB = sizeOnAxis(part.Size, axisB) * 0.5
	return math.abs(componentOnAxis(localPosition, axisA)) <= halfA + BOUNDARY_EPSILON
		and math.abs(componentOnAxis(localPosition, axisB)) <= halfB + BOUNDARY_EPSILON
end

local function isPointInsideAllowedUnion(point: Vector3, allowedZones: { BasePart }): boolean
	for _, zone in allowedZones do
		if isPointInsidePartXZ(point, zone) then
			return true
		end
	end
	return false
end

local function withY(position: Vector3, y: number): Vector3
	return Vector3.new(position.X, y, position.Z)
end

local function addCandidate(candidates: { Vector3 }, candidate: Vector3)
	for _, existing in candidates do
		local dx = existing.X - candidate.X
		local dz = existing.Z - candidate.Z
		if dx * dx + dz * dz < 0.0001 then
			return
		end
	end

	table.insert(candidates, candidate)
end

function PlacementGeometryUtil.isFinitePosition(position: Vector3): boolean
	return position.X == position.X
		and position.Y == position.Y
		and position.Z == position.Z
		and math.abs(position.X) <= MAX_ABSOLUTE_COORDINATE
		and math.abs(position.Y) <= MAX_ABSOLUTE_COORDINATE
		and math.abs(position.Z) <= MAX_ABSOLUTE_COORDINATE
end

local function getRaycastTargets(): { Instance }
	local map = getMap()
	local targets: { Instance } = {}
	for _, part in MapLayoutUtil.collectGroundParts(map) do
		table.insert(targets, part)
	end
	for _, part in MapLayoutUtil.collectBridgeParts(map) do
		table.insert(targets, part)
	end
	return targets
end

function PlacementGeometryUtil.getGroundSurfaceY(standX: number, standZ: number): number?
	local targets = getRaycastTargets()
	if #targets == 0 then
		return nil
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = targets

	local hit = Workspace:Raycast(
		Vector3.new(standX, GROUND_RAY_ORIGIN_Y, standZ),
		Vector3.new(0, -GROUND_RAY_DISTANCE, 0),
		params
	)
	if hit ~= nil then
		return hit.Position.Y
	end
	return nil
end

function PlacementGeometryUtil.raycastGround(origin: Vector3, direction: Vector3): RaycastResult?
	local targets = getRaycastTargets()
	if #targets == 0 then
		return nil
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = targets

	return Workspace:Raycast(origin, direction, params)
end

function PlacementGeometryUtil.getGroundPositionFromScreen(
	screenX: number,
	screenY: number,
	maxDistance: number?
): Vector3?
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return nil
	end

	-- GetMouseLocation / Touch Position 과 동일한 화면 좌표계를 ViewportPointToRay 에 그대로 사용합니다.
	local ray = camera:ViewportPointToRay(screenX, screenY)
	local hit = PlacementGeometryUtil.raycastGround(ray.Origin, ray.Direction * (maxDistance or GROUND_RAY_DISTANCE))
	if hit == nil then
		return nil
	end

	local groundPos = snapResultToGroundSurface(hit.Position)
	if groundPos ~= nil then
		return groundPos
	end

	-- Ground 가 없어도 Hit 위치 자체를 반환하여 보정 로직이 적용되게 합니다.
	return hit.Position
end

function PlacementGeometryUtil.getPlacementRadius(unitId: number): number?
	local unit = UnitData.getUnit(unitId)
	local model = UnitModelData.getModel(unitId)
	if unit == nil or model == nil then
		return nil
	end

	return FOOTPRINT_RADIUS_PER_SCALE * model.Scale * unit.SummonUnitCount
end

function PlacementGeometryUtil.getUnitRadius(unitId: number): number?
	local model = UnitModelData.getModel(unitId)
	if model == nil then
		return nil
	end

	return FOOTPRINT_RADIUS_PER_SCALE * model.Scale
end

function PlacementGeometryUtil.getSummonGroupOffset(unitId: number, index: number): Vector3
	local unit = UnitData.getUnit(unitId)
	local groupRadius = PlacementGeometryUtil.getPlacementRadius(unitId)
	local unitRadius = PlacementGeometryUtil.getUnitRadius(unitId)
	if unit == nil or groupRadius == nil or unitRadius == nil or unit.SummonUnitCount <= 1 then
		return Vector3.zero
	end

	local ringRadius = math.max(0, groupRadius - unitRadius)
	local angle = ((index - 1) / unit.SummonUnitCount) * math.pi * 2
	return Vector3.new(math.cos(angle) * ringRadius, 0, math.sin(angle) * ringRadius)
end

-- 플레이어 소환이 기본 SummonPosition 의 월드 X에서 자리를 찾는 범위(stud).
PlacementGeometryUtil.SummonXRange = 5
-- 몸체 반지름을 더한 뒤 더하는 최소 간격(stud).
PlacementGeometryUtil.SummonClearance = 0.5
-- 빈 구간을 놓치지 않도록 기본 위치에서 이 간격으로도 후보를 만듭니다.
PlacementGeometryUtil.SummonSearchStep = 0.25

export type SummonCircle = {
	X: number,
	Z: number,
	Radius: number,
}

function PlacementGeometryUtil.getBodyRadius(unitId: number): number
	local radius = PlacementGeometryUtil.getUnitRadius(unitId)
	if radius == nil or radius ~= radius or radius <= 0 then
		return 1.1
	end
	return radius
end

local function circlesOverlap(x: number, z: number, radius: number, circles: { SummonCircle }): boolean
	local clearance = PlacementGeometryUtil.SummonClearance
	for _, circle in circles do
		local dx = circle.X - x
		local dz = circle.Z - z
		local needed = radius + circle.Radius + clearance
		if dx * dx + dz * dz < needed * needed then
			return true
		end
	end
	return false
end

-- 기본 X가 비어 있으면 그 값을 씁니다.
-- 막혀 있으면 월드 X ±SummonXRange 안에서 가장 가까운 빈 좌표를 고릅니다.
-- 범위 안에 자리가 없으면 기본 X를 돌려 겹침을 허용합니다.
function PlacementGeometryUtil.chooseSummonX(
	originX: number,
	originZ: number,
	radius: number,
	circles: { SummonCircle },
	canStand: (x: number) -> boolean
): number
	local limit = PlacementGeometryUtil.SummonXRange
	local function fits(x: number): boolean
		if x < originX - limit - 1e-4 or x > originX + limit + 1e-4 then
			return false
		end
		if circlesOverlap(x, originZ, radius, circles) then
			return false
		end
		return canStand(x)
	end

	if fits(originX) then
		return originX
	end

	local candidates: { number } = {}
	local seen: { [number]: boolean } = {}
	local function addCandidate(x: number)
		local key = math.floor(x * 1000 + 0.5)
		if seen[key] then
			return
		end
		seen[key] = true
		table.insert(candidates, x)
	end

	local step = PlacementGeometryUtil.SummonSearchStep
	local steps = math.floor(limit / step + 1e-6)
	for stepIndex = 1, steps do
		local delta = stepIndex * step
		addCandidate(originX - delta)
		addCandidate(originX + delta)
	end

	for _, circle in circles do
		local dz = circle.Z - originZ
		local needed = radius + circle.Radius + PlacementGeometryUtil.SummonClearance
		local reachSq = needed * needed - dz * dz
		if reachSq > 0 then
			local reach = math.sqrt(reachSq)
			addCandidate(circle.X - reach)
			addCandidate(circle.X + reach)
		end
	end

	table.sort(candidates, function(a: number, b: number)
		local distanceA = math.abs(a - originX)
		local distanceB = math.abs(b - originX)
		if math.abs(distanceA - distanceB) > 1e-4 then
			return distanceA < distanceB
		end
		return a < b
	end)

	for _, x in candidates do
		if fits(x) then
			return x
		end
	end

	return originX
end

function PlacementGeometryUtil.getSummonPositions(unitId: number, center: Vector3): { Vector3 }
	local unit = UnitData.getUnit(unitId)
	if unit == nil then
		return {}
	end

	local positions = {}
	for index = 1, math.max(1, math.floor(unit.SummonUnitCount)) do
		table.insert(positions, center + PlacementGeometryUtil.getSummonGroupOffset(unitId, index))
	end
	return positions
end

function PlacementGeometryUtil.isCircleInsidePartXZ(center: Vector3, radius: number, part: BasePart): boolean
	local localPosition = part.CFrame:PointToObjectSpace(center)
	local axisA, axisB = getHorizontalAxes(part.CFrame)
	local availableA = sizeOnAxis(part.Size, axisA) * 0.5 - radius
	local availableB = sizeOnAxis(part.Size, axisB) * 0.5 - radius
	if availableA < 0 or availableB < 0 then
		return false
	end

	return math.abs(componentOnAxis(localPosition, axisA)) <= availableA + BOUNDARY_EPSILON
		and math.abs(componentOnAxis(localPosition, axisB)) <= availableB + BOUNDARY_EPSILON
end

local function circleIntersectsZoneXZ(center: Vector3, radius: number, zone: ZoneBox): boolean
	local zonePart = zone.Part
	if zonePart ~= nil and usesMeshCollision(zonePart) then
		-- Union AABB 와 겹치지 않으면 메시 검사도 필요 없습니다.
		local aabbZone: ZoneBox = {
			CFrame = zone.CFrame,
			Size = zone.Size,
			Radius = nil,
			Part = nil,
		}
		if not circleIntersectsZoneXZ(center, radius, aabbZone) then
			return false
		end
		return circleIntersectsMeshPart(zonePart, center, radius)
	end

	local zoneRadius = zone.Radius
	if zoneRadius ~= nil then
		local dx = center.X - zone.CFrame.Position.X
		local dz = center.Z - zone.CFrame.Position.Z
		local combinedRadius = radius + zoneRadius
		return dx * dx + dz * dz <= combinedRadius * combinedRadius
	end

	local localPosition = zone.CFrame:PointToObjectSpace(center)
	local axisA, axisB = getHorizontalAxes(zone.CFrame)
	local halfA = sizeOnAxis(zone.Size, axisA) * 0.5
	local halfB = sizeOnAxis(zone.Size, axisB) * 0.5
	local closestA = math.clamp(componentOnAxis(localPosition, axisA), -halfA, halfA)
	local closestB = math.clamp(componentOnAxis(localPosition, axisB), -halfB, halfB)
	local dA = componentOnAxis(localPosition, axisA) - closestA
	local dB = componentOnAxis(localPosition, axisB) - closestB
	return dA * dA + dB * dB <= radius * radius
end

function PlacementGeometryUtil.circleIntersectsPartXZ(center: Vector3, radius: number, part: BasePart): boolean
	return circleIntersectsZoneXZ(center, radius, toZoneBox(part))
end

local ALLOWED_CIRCLE_SAMPLES = 16

local function isInsideAllowedZones(center: Vector3, radius: number, allowedZones: { BasePart }): boolean
	if #allowedZones == 0 then
		return false
	end

	for _, zone in allowedZones do
		if PlacementGeometryUtil.isCircleInsidePartXZ(center, radius, zone) then
			return true
		end
	end

	-- Ground 합집합. 여러 Phase Ground 경계에 걸쳐 있어도 허용합니다.
	if not isPointInsideAllowedUnion(center, allowedZones) then
		return false
	end
	if radius <= BOUNDARY_EPSILON then
		return true
	end

	for sampleIndex = 0, ALLOWED_CIRCLE_SAMPLES - 1 do
		local angle = (sampleIndex / ALLOWED_CIRCLE_SAMPLES) * math.pi * 2
		local sample = Vector3.new(
			center.X + math.cos(angle) * radius,
			center.Y,
			center.Z + math.sin(angle) * radius
		)
		if not isPointInsideAllowedUnion(sample, allowedZones) then
			return false
		end
	end

	return true
end

local function isClearOfForbidden(center: Vector3, radius: number, forbiddenZones: { ZoneBox }): boolean
	for _, zone in forbiddenZones do
		if circleIntersectsZoneXZ(center, radius, zone) then
			return false
		end
	end

	return true
end

local function isPlacementValidAt(
	unitId: number,
	center: Vector3,
	unit: UnitData.UnitStats,
	radius: number,
	unitRadius: number,
	allowedZones: { BasePart },
	forbiddenZones: { ZoneBox }
): boolean
	if not PlacementGeometryUtil.isFinitePosition(center) then
		return false
	end
	if not isInsideAllowedZones(center, radius, allowedZones) then
		return false
	end
	if not isClearOfForbidden(center, radius, forbiddenZones) then
		return false
	end

	if unit.SummonUnitCount <= 1 then
		return true
	end

	for _, spawnPosition in PlacementGeometryUtil.getSummonPositions(unitId, center) do
		if not isInsideAllowedZones(spawnPosition, unitRadius, allowedZones) then
			return false
		end
		if not isClearOfForbidden(spawnPosition, unitRadius, forbiddenZones) then
			return false
		end
	end

	return true
end

function PlacementGeometryUtil.isPlacementValid(
	unitId: number,
	center: Vector3,
	mode: string?
): boolean
	local unit = UnitData.getUnit(unitId)
	local radius = PlacementGeometryUtil.getPlacementRadius(unitId)
	local unitRadius = PlacementGeometryUtil.getUnitRadius(unitId)
	if unit == nil or radius == nil or unitRadius == nil or not PlacementGeometryUtil.isFinitePosition(center) then
		return false
	end

	return isPlacementValidAt(
		unitId,
		center,
		unit,
		radius,
		unitRadius,
		getAllowedZones(),
		getForbiddenZones(mode, unit.MoveType)
	)
end

local function projectInsideAllowed(position: Vector3, radius: number, zone: BasePart): Vector3?
	local axisA, axisB = getHorizontalAxes(zone.CFrame)
	local halfA = sizeOnAxis(zone.Size, axisA) * 0.5 - radius - BOUNDARY_EPSILON
	local halfB = sizeOnAxis(zone.Size, axisB) * 0.5 - radius - BOUNDARY_EPSILON
	if halfA < 0 or halfB < 0 then
		return nil
	end

	local localPosition = zone.CFrame:PointToObjectSpace(position)
	local clampedLocal = withAxisComponents(
		localPosition,
		axisA,
		math.clamp(componentOnAxis(localPosition, axisA), -halfA, halfA),
		axisB,
		math.clamp(componentOnAxis(localPosition, axisB), -halfB, halfB)
	)
	local world = zone.CFrame:PointToWorldSpace(clampedLocal)
	return Vector3.new(world.X, position.Y, world.Z)
end

local function addOutsideCandidates(candidates: { Vector3 }, position: Vector3, radius: number, zone: ZoneBox)
	local zoneRadius = zone.Radius
	if zoneRadius ~= nil then
		local center = zone.CFrame.Position
		local dx = position.X - center.X
		local dz = position.Z - center.Z
		local magnitude = math.sqrt(dx * dx + dz * dz)
		local outsideRadius = zoneRadius + radius + BOUNDARY_EPSILON
		if magnitude < 0.001 then
			for _, direction in {
				Vector2.new(1, 0),
				Vector2.new(-1, 0),
				Vector2.new(0, 1),
				Vector2.new(0, -1),
			} do
				addCandidate(
					candidates,
					Vector3.new(
						center.X + direction.X * outsideRadius,
						position.Y,
						center.Z + direction.Y * outsideRadius
					)
				)
			end
		else
			addCandidate(
				candidates,
				Vector3.new(
					center.X + dx / magnitude * outsideRadius,
					position.Y,
					center.Z + dz / magnitude * outsideRadius
				)
			)
		end
		return
	end

	local localPosition = zone.CFrame:PointToObjectSpace(position)
	local axisA, axisB = getHorizontalAxes(zone.CFrame)
	local halfA = sizeOnAxis(zone.Size, axisA) * 0.5
	local halfB = sizeOnAxis(zone.Size, axisB) * 0.5
	local expandedA = halfA + radius + BOUNDARY_EPSILON
	local expandedB = halfB + radius + BOUNDARY_EPSILON
	local coordA = componentOnAxis(localPosition, axisA)
	local coordB = componentOnAxis(localPosition, axisB)
	local clampedA = math.clamp(coordA, -halfA, halfA)
	local clampedB = math.clamp(coordB, -halfB, halfB)

	local function toWorld(valueA: number, valueB: number): Vector3
		local world = zone.CFrame:PointToWorldSpace(
			withAxisComponents(localPosition, axisA, valueA, axisB, valueB)
		)
		return Vector3.new(world.X, position.Y, world.Z)
	end

	-- 변 투영 (Edges)
	addCandidate(candidates, toWorld(-expandedA, clampedB))
	addCandidate(candidates, toWorld(expandedA, clampedB))
	addCandidate(candidates, toWorld(clampedA, -expandedB))
	addCandidate(candidates, toWorld(clampedA, expandedB))

	-- 4개 모서리 외곽점 (Fixed Corners)
	-- 커서가 모서리 대각선 바깥/안쪽에 있을 때 모서리 꼭짓점으로 정확히 스냅되도록 항상 후보로 포함합니다.
	for _, aSign in { -1, 1 } do
		for _, bSign in { -1, 1 } do
			addCandidate(candidates, toWorld(aSign * expandedA, bSign * expandedB))

			local cornerA = aSign * halfA
			local cornerB = bSign * halfB
			local diagDist = (radius + BOUNDARY_EPSILON) * 0.7071
			addCandidate(candidates, toWorld(cornerA + aSign * diagDist, cornerB + bSign * diagDist))

			local dA = coordA - cornerA
			local dB = coordB - cornerB
			local magnitude = math.sqrt(dA * dA + dB * dB)
			if magnitude > 0.001 then
				addCandidate(
					candidates,
					toWorld(
						cornerA + dA / magnitude * (radius + BOUNDARY_EPSILON),
						cornerB + dB / magnitude * (radius + BOUNDARY_EPSILON)
					)
				)
			end
		end
	end
end

-- Union Size AABB 가 아니라 실제 메시 표면에서 가장 가까운 바깥 지점을 후보로 둡니다.
local function addMeshOutsideCandidates(candidates: { Vector3 }, position: Vector3, radius: number, part: BasePart)
	ensureAccurateUnionCollision(part)
	local surface = part:GetClosestPointOnSurface(Vector3.new(position.X, position.Y, position.Z))
	local dx = position.X - surface.X
	local dz = position.Z - surface.Z
	local magnitude = math.sqrt(dx * dx + dz * dz)
	local push = radius + BOUNDARY_EPSILON
	local diagPush = push * 0.7071

	for _, offset in {
		Vector3.new(push, 0, 0),
		Vector3.new(-push, 0, 0),
		Vector3.new(0, 0, push),
		Vector3.new(0, 0, -push),
		Vector3.new(diagPush, 0, diagPush),
		Vector3.new(diagPush, 0, -diagPush),
		Vector3.new(-diagPush, 0, diagPush),
		Vector3.new(-diagPush, 0, -diagPush),
	} do
		addCandidate(
			candidates,
			Vector3.new(surface.X + offset.X, position.Y, surface.Z + offset.Z)
		)
	end

	if magnitude >= 0.001 then
		local ux = dx / magnitude
		local uz = dz / magnitude
		addCandidate(candidates, Vector3.new(surface.X + ux * push, position.Y, surface.Z + uz * push))
		addCandidate(candidates, Vector3.new(surface.X - ux * push, position.Y, surface.Z - uz * push))
	end
end

-- 유효한 후보점(validPos)에서 커서(desiredPos) 방향으로 경계선/모서리에 최대한 밀착하도록 이분 탐색(Binary Line Search)으로 정밀화합니다.
local function refineTowardsDesired(
	validPos: Vector3,
	desiredPos: Vector3,
	isValid: (Vector3) -> boolean,
	steps: number?
): Vector3
	local currentValid = validPos
	local invalidPos = desiredPos
	local count = steps or 10

	for _ = 1, count do
		local mid = (currentValid + invalidPos) * 0.5
		if isValid(mid) then
			currentValid = mid
		else
			invalidPos = mid
		end
	end

	return currentValid
end

local function findNearbyValidPosition(
	desiredPosition: Vector3,
	bestDistanceSquared: number,
	isValid: (Vector3) -> boolean
): (Vector3?, number)
	local best: Vector3? = nil
	local bestD2 = bestDistanceSquared
	local maxCheck = math.min(CORRECT_SEARCH_MAX, math.sqrt(bestD2))
	if maxCheck < CORRECT_SEARCH_STEP then
		return best, bestD2
	end

	for i = 0, CORRECT_SEARCH_RAYS - 1 do
		local angle = (i / CORRECT_SEARCH_RAYS) * math.pi * 2
		local dirX = math.cos(angle)
		local dirZ = math.sin(angle)
		local dist = CORRECT_SEARCH_STEP
		while dist <= maxCheck do
			local candidate = Vector3.new(
				desiredPosition.X + dirX * dist,
				desiredPosition.Y,
				desiredPosition.Z + dirZ * dist
			)
			if isValid(candidate) then
				local distanceSquared = dist * dist
				if distanceSquared < bestD2 then
					best = candidate
					bestD2 = distanceSquared
					maxCheck = dist
				end
				break
			end
			dist += CORRECT_SEARCH_STEP
		end
	end

	return best, bestD2
end

function PlacementGeometryUtil.findClosestValidPosition(
	unitId: number,
	desiredPosition: Vector3,
	mode: string?
): Vector3?
	local unit = UnitData.getUnit(unitId)
	local radius = PlacementGeometryUtil.getPlacementRadius(unitId)
	local unitRadius = PlacementGeometryUtil.getUnitRadius(unitId)
	if unit == nil or radius == nil or unitRadius == nil or not PlacementGeometryUtil.isFinitePosition(desiredPosition) then
		return nil
	end

	local dxCache = desiredPosition.X - lastCorrectionX
	local dzCache = desiredPosition.Z - lastCorrectionZ
	if lastCorrectionHasResult
		and lastCorrectionUnitId == unitId
		and lastCorrectionMode == mode
		and dxCache * dxCache + dzCache * dzCache <= CORRECT_CACHE_EPSILON_SQ
	then
		return lastCorrectionResult
	end

	local allowedZones = getAllowedZones()
	local forbiddenZones = getForbiddenZones(mode, unit.MoveType)
	local function isValid(position: Vector3): boolean
		return isPlacementValidAt(unitId, position, unit, radius, unitRadius, allowedZones, forbiddenZones)
	end

	local result: Vector3? = nil
	if isValid(desiredPosition) then
		result = desiredPosition
	else
		local candidates = {}
		addCandidate(candidates, desiredPosition)

		for _, zone in allowedZones do
			local projected = projectInsideAllowed(desiredPosition, radius, zone)
			if projected ~= nil then
				addCandidate(candidates, projected)
			end
		end

		-- Union 은 AABB 바깥으로 밀면 RedGround 하단 끝으로 튀므로, 메시 표면/주변 탐색만 사용합니다.
		for _, forbidden in forbiddenZones do
			if circleIntersectsZoneXZ(desiredPosition, radius, forbidden) then
				local forbiddenPart = forbidden.Part
				if forbiddenPart ~= nil and usesMeshCollision(forbiddenPart) then
					addMeshOutsideCandidates(candidates, desiredPosition, radius, forbiddenPart)
				else
					addOutsideCandidates(candidates, desiredPosition, radius, forbidden)
				end
			end
		end

		local best: Vector3? = nil
		local bestDistanceSquared = math.huge
		for _, candidate in candidates do
			local atDesiredY = withY(candidate, desiredPosition.Y)
			if isValid(atDesiredY) then
				local dx = atDesiredY.X - desiredPosition.X
				local dz = atDesiredY.Z - desiredPosition.Z
				local distanceSquared = dx * dx + dz * dz
				if distanceSquared < bestDistanceSquared then
					best = atDesiredY
					bestDistanceSquared = distanceSquared
				end
			end
		end

		local nearby, nearbyDistanceSquared = findNearbyValidPosition(
			desiredPosition,
			bestDistanceSquared,
			isValid
		)
		if nearby ~= nil and nearbyDistanceSquared < bestDistanceSquared then
			best = nearby
		end

		if best ~= nil then
			-- best 위치에서 desiredPosition 방향으로 경계선/모서리에 최대한 밀착하도록 정밀화
			best = refineTowardsDesired(best, desiredPosition, isValid, 10)
		end
		result = best
	end

	result = snapResultToGroundSurface(result)

	lastCorrectionUnitId = unitId
	lastCorrectionMode = mode
	lastCorrectionX = desiredPosition.X
	lastCorrectionZ = desiredPosition.Z
	lastCorrectionResult = result
	lastCorrectionHasResult = true
	return result
end

function PlacementGeometryUtil.getNoSpawnZonePart(_mode: string?): BasePart?
	return nil
end

function PlacementGeometryUtil.getNoSpawnZoneModeParts(_mode: string?): { BasePart }
	return {}
end

function PlacementGeometryUtil.getNoSpawnZoneParts(): { BasePart }
	return {}
end

function PlacementGeometryUtil.invalidateCaches()
	cachedAllowedZones = nil
	cachedForbiddenKey = nil
	cachedForbiddenZones = nil
	lastCorrectionHasResult = false
	lastCorrectionResult = nil
	lastCorrectionUnitId = nil
	lastCorrectionMode = nil
end

function PlacementGeometryUtil.prepareNoSpawnZoneCollision()
end

function PlacementGeometryUtil.parseNoSpawnZoneMode(_value: unknown): NoSpawnZoneMode?
	return nil
end

return PlacementGeometryUtil
