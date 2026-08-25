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
local CORRECT_SEARCH_STEP = 1.25
local CORRECT_SEARCH_MAX = 36
local CORRECT_SEARCH_RAYS = 16
local CORRECT_CACHE_EPSILON_SQ = 0.25
local NO_SPAWN_ZONE_NAMES = { "AllTower", "NoLeftTower", "NoRightTower", "NoTower" }
local GROUND_NAMES = { "BlueGround", "RedGround" }
local TOWER_NAMES = { "MainTower", "LeftTower", "RightTower" }
local SIDE_FOLDER_NAME = "Side"
local WALL_PART_NAME = "Wall"
local MESH_PROBE_VERTICAL_SIZE = 24
local GROUND_RAY_ORIGIN_Y = 200
local GROUND_RAY_DISTANCE = 400

local PlacementGeometryUtil = {}

local meshProbe: Part? = nil
local concaveCollisionEnsured: { [BasePart]: boolean } = {}
local cachedAllowedZones: { BasePart }? = nil
local cachedForbiddenKey: string? = nil
local cachedForbiddenZones: { ZoneBox }? = nil
local lastCorrectionUnitId: number? = nil
local lastCorrectionMode: string? = nil
local lastCorrectionX = 0
local lastCorrectionZ = 0
local lastCorrectionResult: Vector3? = nil
local lastCorrectionHasResult = false

local function getMeshProbe(): Part
	local probe = meshProbe
	if probe == nil then
		local created = Instance.new("Part")
		created.Name = "PlacementMeshProbe"
		created.Shape = Enum.PartType.Cylinder
		created.Anchored = true
		created.CanCollide = false
		created.CanTouch = false
		created.CanQuery = false
		created.CastShadow = false
		created.Transparency = 1
		created.Massless = true
		meshProbe = created
		probe = created
	end

	if probe.Parent == nil then
		local folder = Workspace:FindFirstChild("PlacementQuery")
		if folder == nil or not folder:IsA("Folder") then
			local createdFolder = Instance.new("Folder")
			createdFolder.Name = "PlacementQuery"
			createdFolder.Parent = Workspace
			folder = createdFolder
		end
		probe.Parent = folder
	end

	return probe
end

local function usesMeshCollision(part: BasePart): boolean
	local className = part.ClassName
	return className == "UnionOperation"
		or className == "IntersectOperation"
		or className == "PartOperation"
		or part:IsA("UnionOperation")
		or part:IsA("MeshPart")
		or part:IsA("TriangleMeshPart")
end

-- Box/Hull 충돌은 L자 Union 의 오목한 구멍까지 막아서 RedGround 하단으로 밀립니다.
local function ensureConcaveMeshCollision(part: BasePart)
	if not usesMeshCollision(part) then
		return
	end

	local readOk, currentFidelity = pcall(function()
		return (part :: TriangleMeshPart).CollisionFidelity
	end)
	if readOk and currentFidelity == Enum.CollisionFidelity.PreciseConvexDecomposition then
		concaveCollisionEnsured[part] = true
		return
	end
	if concaveCollisionEnsured[part] then
		return
	end

	local setOk = pcall(function()
		(part :: TriangleMeshPart).CollisionFidelity = Enum.CollisionFidelity.PreciseConvexDecomposition
	end)
	if setOk then
		concaveCollisionEnsured[part] = true
	end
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
	-- Union 의 Size 는 외접 AABB 라서 구멍(확장된 RedGround)까지 박스로 막힙니다.
	-- 실제 CSG 충돌 형상과 XZ 원 프로브를 겹침 검사합니다.
	local probe = getMeshProbe()
	local probeDiameter = math.max(0.4, radius * 2)
	-- Cylinder: Size.Y = 높이, Size.X/Z = 지름. 이전엔 지름이 200 stud 로 과대 설정되어
	-- NoSpawnZone 밖에서도 Union 과 겹친 것으로 오탐했습니다.
	probe.Size = Vector3.new(probeDiameter, MESH_PROBE_VERTICAL_SIZE, probeDiameter)
	probe.CFrame = CFrame.new(center.X, center.Y, center.Z)

	local previousCanQuery = part.CanQuery
	part.CanQuery = true

	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { part }
	params.MaxParts = 1

	local hits = Workspace:GetPartsInPart(probe, params)
	part.CanQuery = previousCanQuery

	return #hits > 0
end

local function getMap(): Instance?
	return Workspace:FindFirstChild("Map")
end

local function getGroundFolder(): Instance?
	local map = getMap()
	if map == nil then
		return nil
	end
	return map:FindFirstChild("Ground")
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
	local side = map:FindFirstChild(SIDE_FOLDER_NAME)
	if side == nil then
		return
	end

	for _, descendant in side:GetDescendants() do
		if descendant:IsA("BasePart") and descendant.Name == WALL_PART_NAME then
			table.insert(result, toZoneBox(descendant))
		end
	end
end

local function getBasePart(parent: Instance?, name: string): BasePart?
	if parent == nil then
		return nil
	end

	local child = parent:FindFirstChild(name)
	if child ~= nil and child:IsA("BasePart") then
		return child
	end

	return nil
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

	local result = {}
	local map = getMap()
	if map == nil then
		cachedAllowedZones = nil
		return result
	end

	local ground = map:FindFirstChild("Ground")
	if ground == nil then
		cachedAllowedZones = nil
		return result
	end

	for _, name in GROUND_NAMES do
		local part = getBasePart(ground, name)
		if part ~= nil then
			table.insert(result, part)
		end
	end

	cachedAllowedZones = if #result > 0 then result else nil
	return result
end

local function getTowerZone(instance: Instance?): ZoneBox?
	if instance == nil then
		return nil
	end
	-- 타워 금지 영역은 XZ 발자국만 사용합니다. Size.Y(높이)를 반지름으로 쓰면
	-- 남은 Left/RightTower 가 RedGround 전체를 원형으로 덮어 버립니다.
	-- BasePart 실린더/모델 AABB 박스는 실제 타워 footprint 보다 커서 오탐을 유발합니다.
	local function toCircularTowerZone(cframe: CFrame, size: Vector3): ZoneBox
		local footprintRadius = math.max(size.Y, size.Z) * 0.5
		return {
			CFrame = cframe,
			Size = size,
			Radius = footprintRadius,
		}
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
	-- Blue 타워: 직접 금지. Red 타워: 활성 NoSpawnZone 이 RedGround 를 막습니다.
	local faction = map:FindFirstChild("BlueFaction")
	if faction == nil then
		return
	end

	for _, towerName in TOWER_NAMES do
		local zone = getTowerZone(faction:FindFirstChild(towerName))
		if zone ~= nil then
			table.insert(result, zone)
		end
	end
end

local function getForbiddenZones(mode: string?, moveType: Enums.MoveType): { ZoneBox }
	local cacheKey = `{mode or ""}:{moveType}`
	local cached = cachedForbiddenZones
	if cachedForbiddenKey == cacheKey and cached ~= nil and areCachedZonesValid(cached) then
		return cached
	end

	local result: { ZoneBox } = {}
	local map = getMap()

	if mode ~= nil and map ~= nil then
		local noSpawnFolder = map:FindFirstChild("NoSpawnZone")
		local named = if noSpawnFolder ~= nil then noSpawnFolder:FindFirstChild(mode) else nil
		if named ~= nil then
			if named:IsA("BasePart") then
				ensureConcaveMeshCollision(named)
				table.insert(result, toZoneBox(named))
			else
				for _, descendant in named:GetDescendants() do
					if descendant:IsA("BasePart") then
						ensureConcaveMeshCollision(descendant)
						table.insert(result, toZoneBox(descendant))
					end
				end
			end
		end
	end

	if (moveType == Enums.MoveType.Fix or moveType == Enums.MoveType.Walk) and map ~= nil then
		local environment = map:FindFirstChild("Environment")
		local river = getBasePart(environment, "River")
		if river ~= nil then
			table.insert(result, toZoneBox(river))
		end
	end

	if map ~= nil then
		addTowerZones(result, map)
		addWallZones(result, map)
	else
		return result
	end

	cachedForbiddenKey = cacheKey
	cachedForbiddenZones = result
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

local function componentOnAxis(position: Vector3, axis: string): number
	if axis == "X" then
		return position.X
	elseif axis == "Y" then
		return position.Y
	end
	return position.Z
end

local function sizeOnAxis(size: Vector3, axis: string): number
	if axis == "X" then
		return size.X
	elseif axis == "Y" then
		return size.Y
	end
	return size.Z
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
	local axisA, axisB = getHorizontalAxes(part.CFrame, part.Size)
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

function PlacementGeometryUtil.getGroundSurfaceY(standX: number, standZ: number): number?
	local groundFolder = getGroundFolder()
	if groundFolder == nil then
		return nil
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { groundFolder }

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
	local groundFolder = getGroundFolder()
	if groundFolder == nil then
		return nil
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { groundFolder }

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

	return snapResultToGroundSurface(hit.Position)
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
	local axisA, axisB = getHorizontalAxes(part.CFrame, part.Size)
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
	local axisA, axisB = getHorizontalAxes(zone.CFrame, zone.Size)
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

	-- BlueGround ∪ RedGround. 두 Ground 경계에 걸쳐 있어도 합집합 안이면 허용합니다.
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
	local axisA, axisB = getHorizontalAxes(zone.CFrame, zone.Size)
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
	local axisA, axisB = getHorizontalAxes(zone.CFrame, zone.Size)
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

	addCandidate(candidates, toWorld(-expandedA, clampedB))
	addCandidate(candidates, toWorld(expandedA, clampedB))
	addCandidate(candidates, toWorld(clampedA, -expandedB))
	addCandidate(candidates, toWorld(clampedA, expandedB))

	for _, aSign in { -1, 1 } do
		for _, bSign in { -1, 1 } do
			local cornerA = aSign * halfA
			local cornerB = bSign * halfB
			local dA = coordA - cornerA
			local dB = coordB - cornerB
			local magnitude = math.sqrt(dA * dA + dB * dB)
			if magnitude < 0.001 then
				dA = aSign
				dB = bSign
				magnitude = math.sqrt(2)
			end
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

-- Union Size AABB 가 아니라 실제 메시 표면에서 가장 가까운 바깥 지점을 후보로 둡니다.
local function addMeshOutsideCandidates(candidates: { Vector3 }, position: Vector3, radius: number, part: BasePart)
	local surface = part:GetClosestPointOnSurface(Vector3.new(position.X, part.Position.Y, position.Z))
	local dx = position.X - surface.X
	local dz = position.Z - surface.Z
	local magnitude = math.sqrt(dx * dx + dz * dz)
	local push = radius + BOUNDARY_EPSILON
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
					surface.X + direction.X * push,
					position.Y,
					surface.Z + direction.Y * push
				)
			)
		end
		return
	end

	local ux = dx / magnitude
	local uz = dz / magnitude
	addCandidate(candidates, Vector3.new(surface.X + ux * push, position.Y, surface.Z + uz * push))
	addCandidate(candidates, Vector3.new(surface.X - ux * push, position.Y, surface.Z - uz * push))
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

function PlacementGeometryUtil.getNoSpawnZonePart(mode: string?): BasePart?
	if mode == nil then
		return nil
	end

	local map = getMap()
	local folder = if map ~= nil then map:FindFirstChild("NoSpawnZone") else nil
	return getBasePart(folder, mode)
end

function PlacementGeometryUtil.getNoSpawnZoneParts(): { BasePart }
	local result = {}
	for _, name in NO_SPAWN_ZONE_NAMES do
		local part = PlacementGeometryUtil.getNoSpawnZonePart(name :: NoSpawnZoneMode)
		if part ~= nil then
			table.insert(result, part)
		end
	end
	return result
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
	local map = getMap()
	local folder = if map ~= nil then map:FindFirstChild("NoSpawnZone") else nil
	if folder == nil then
		return
	end

	for _, name in NO_SPAWN_ZONE_NAMES do
		local named = folder:FindFirstChild(name)
		if named ~= nil then
			if named:IsA("BasePart") then
				ensureConcaveMeshCollision(named)
			else
				for _, descendant in named:GetDescendants() do
					if descendant:IsA("BasePart") then
						ensureConcaveMeshCollision(descendant)
					end
				end
			end
		end
	end
end

function PlacementGeometryUtil.parseNoSpawnZoneMode(value: unknown): NoSpawnZoneMode?
	if value == "AllTower" or value == "NoLeftTower" or value == "NoRightTower" or value == "NoTower" then
		return value :: NoSpawnZoneMode
	end
	return nil
end

return PlacementGeometryUtil
