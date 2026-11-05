--!strict
--[[
	ProjectileVisualController
	역할: 클라이언트 투사체 렌더. 하나의 RenderStepped 에서 ActiveProjectile 전체를 갱신합니다.
	      Object Pool(Arrow/Orb/Bolt) 을 사용하고, 종료 시 Destroy 하지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local CombatVFXUtil = require(Util:WaitForChild("CombatVFXUtil"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local ProjectileEnums = require(Shared:WaitForChild("ProjectileEnums"))
local ProjectileData = require(Data:WaitForChild("ProjectileData"))
local ProjectileRemote = require(Util:WaitForChild("ProjectileRemote"))
local UnitModelBuilder = require(Util:WaitForChild("UnitModelBuilder"))
local SoundManager = require(ReplicatedStorage:WaitForChild("Controllers"):WaitForChild("SoundManager"))

type ActiveVisual = {
	InstanceId: string,
	Part: BasePart,
	ShapeType: ProjectileEnums.ProjectileShapeType,
	Start: Vector3,
	Goal: Vector3,
	Position: Vector3,
	LaunchServerTime: number,
	FlightTime: number,
	MoveType: ProjectileEnums.ProjectileMoveType,
	RotationMode: ProjectileEnums.ProjectileRotationMode,
	ArcHeight: number,
	TargetNetId: number?,
	AttackerNetId: number?,
	AttackerUnitType: number,
	InitialLook: CFrame,
	SpinRadians: number,
	FacingOffset: CFrame,
}

local ProjectileVisualController = {}

local FOLDER_NAME = "ClientProjectiles"
local ASSET_FOLDER_NAME = "ProjectileAssets"
local SPIN_SPEED = math.rad(540)

local active: { ActiveVisual } = {}
local activeById: { [string]: ActiveVisual } = {}
local moveParts: { BasePart } = {}
local moveCFrames: { CFrame } = {}
local frameGoals: { [number]: Vector3 } = {}
local pools: { [ProjectileEnums.ProjectileShapeType]: { BasePart } } = {
	Arrow = {},
	Orb = {},
	Bolt = {},
	None = {},
}
local renderConnection: RBXScriptConnection? = nil
local remoteConnection: RBXScriptConnection? = nil
local folder: Folder? = nil
local missingAssetWarned: { [string]: boolean } = {}
local missingUnitWarned: { [string]: boolean } = {}
local visualPauseAt: number? = nil

local function visualNow(): number
	if visualPauseAt ~= nil then
		return visualPauseAt
	end
	return Workspace:GetServerTimeNow()
end

local function getFolder(): Folder
	if folder ~= nil and folder.Parent ~= nil then
		return folder
	end

	local existing = Workspace:FindFirstChild(FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		folder = existing
		return existing
	end

	local created = Instance.new("Folder")
	created.Name = FOLDER_NAME
	created.Parent = Workspace
	folder = created
	return created
end

local function getAssetsFolder(): Folder?
	local assets = ReplicatedStorage:FindFirstChild(ASSET_FOLDER_NAME)
	if assets ~= nil and assets:IsA("Folder") then
		return assets
	end
	return nil
end

local function configurePart(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Massless = true
end

local function applyElementStyle(part: BasePart, shape: ProjectileEnums.ProjectileShapeType, element: Enums.ElementType, visualScale: number)
	local scale = math.max(0.01, visualScale)
	if part:GetAttribute("BaseSizeX") == nil then
		part:SetAttribute("BaseSizeX", part.Size.X)
		part:SetAttribute("BaseSizeY", part.Size.Y)
		part:SetAttribute("BaseSizeZ", part.Size.Z)
	end
	part.Size = Vector3.new(
		(part:GetAttribute("BaseSizeX") :: number) * scale,
		(part:GetAttribute("BaseSizeY") :: number) * scale,
		(part:GetAttribute("BaseSizeZ") :: number) * scale
	) * (if shape == "Orb" then 0.78 else 1)

	CombatVFXUtil.applyProjectile(part, element, scale, shape)
end

local function createFromTemplate(shapeType: ProjectileEnums.ProjectileShapeType): BasePart?
	local assets = getAssetsFolder()
	if assets == nil then
		return nil
	end

	local template = assets:FindFirstChild(shapeType)
	if template == nil or not template:IsA("BasePart") then
		return nil
	end

	local cloned = template:Clone()
	configurePart(cloned)
	cloned.Parent = getFolder()
	cloned.CFrame = CFrame.new(0, -1000, 0)
	return cloned
end

local function acquirePart(shapeType: ProjectileEnums.ProjectileShapeType): BasePart?
	if shapeType == ProjectileEnums.ShapeType.None then
		return nil
	end

	local pool = pools[shapeType]
	local recycled = table.remove(pool)
	if recycled ~= nil and recycled.Parent ~= nil then
		recycled.Transparency = 0
		return recycled
	end

	local created = createFromTemplate(shapeType)
	if created == nil then
		if not missingAssetWarned[shapeType] then
			missingAssetWarned[shapeType] = true
			warn(`[ProjectileVisualController] Visual Asset '{shapeType}' 가 없습니다. 서버 판정은 계속됩니다.`)
		end
		return nil
	end

	return created
end

local function getFacingOffset(part: BasePart, _shapeType: ProjectileEnums.ProjectileShapeType): CFrame
	local degrees = part:GetAttribute("FacingOffsetDegrees")
	if typeof(degrees) == "Vector3" then
		return CFrame.Angles(math.rad(degrees.X), math.rad(degrees.Y), math.rad(degrees.Z))
	end

	-- lookAt 전방은 -Z. Arrow/Bolt 길이도 Z축이라 추가 회전을 주면 화살이 눕습니다.
	return CFrame.identity
end

local function releasePart(shapeType: ProjectileEnums.ProjectileShapeType, part: BasePart)
	CombatVFXUtil.stopProjectile(part, true)
	part.CFrame = CFrame.new(0, -1000, 0)
	if #pools[shapeType] < 128 then table.insert(pools[shapeType], part) else part:Destroy() end
end

local function lookAtOrIdentity(origin: Vector3, goal: Vector3): CFrame
	if (goal - origin).Magnitude < 1e-4 then
		return CFrame.new(origin)
	end
	return CFrame.lookAt(origin, goal)
end

-- 카메라와 거의 같은 축으로 날면 화살 단면만 남아 보였다 사라집니다.
local MIN_SHAFT_VIEW_ANGLE = math.rad(22)

local function visibleLookTarget(position: Vector3, lookTarget: Vector3): Vector3
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return lookTarget
	end
	local offset = lookTarget - position
	if offset.Magnitude < 1e-4 then
		return lookTarget
	end
	local forward = offset.Unit
	local view = camera.CFrame.LookVector
	if math.abs(forward:Dot(view)) <= math.cos(MIN_SHAFT_VIEW_ANGLE) then
		return lookTarget
	end
	local lifted = forward + camera.CFrame.UpVector * math.sin(MIN_SHAFT_VIEW_ANGLE)
	if lifted.Magnitude < 1e-4 then
		lifted = forward + camera.CFrame.RightVector
	end
	return position + lifted.Unit * offset.Magnitude
end

local function isLongProjectile(shapeType: ProjectileEnums.ProjectileShapeType): boolean
	return shapeType == ProjectileEnums.ShapeType.Arrow or shapeType == ProjectileEnums.ShapeType.Bolt
end

local function quadraticBezier(startPos: Vector3, control: Vector3, endPos: Vector3, alpha: number): Vector3
	local inv = 1 - alpha
	return startPos * (inv * inv) + control * (2 * inv * alpha) + endPos * (alpha * alpha)
end

local function findUnitModel(netId: number?): Model?
	if netId == nil then
		return nil
	end

	local unitsFolder = Workspace:FindFirstChild("Units")
	if unitsFolder == nil then
		return nil
	end

	local model = unitsFolder:FindFirstChild(tostring(netId))
	if model ~= nil and model:IsA("Model") then
		return model
	end

	return nil
end

local function tracksLiveTarget(moveType: ProjectileEnums.ProjectileMoveType): boolean
	return moveType == ProjectileEnums.MoveType.Homing or moveType == ProjectileEnums.MoveType.Arc
end

local function resolveLiveGoal(visual: ActiveVisual): Vector3
	if not tracksLiveTarget(visual.MoveType) then
		return visual.Goal
	end
	if visual.TargetNetId ~= nil and frameGoals[visual.TargetNetId] ~= nil then
		return frameGoals[visual.TargetNetId]
	end

	local model = findUnitModel(visual.TargetNetId)
	if model == nil then
		return visual.Goal
	end

	local upperTorso = model:FindFirstChild("UpperTorso", true)
	local goal: Vector3? = nil
	if upperTorso ~= nil and upperTorso:IsA("BasePart") then
		goal = upperTorso.Position
	end
	local torso = if goal == nil then model:FindFirstChild("Torso", true) else nil
	if torso ~= nil and torso:IsA("BasePart") then
		goal = torso.Position
	end
	local attachment = if goal == nil then model:FindFirstChild("ProjectileTarget", true) else nil
	if attachment ~= nil and attachment:IsA("Attachment") then
		goal = attachment.WorldCFrame.Position
	end
	local root = if goal == nil then model:FindFirstChild("HumanoidRootPart", true) else nil
	if root ~= nil and root:IsA("BasePart") then
		goal = root.Position
	end
	if goal ~= nil and visual.TargetNetId ~= nil then frameGoals[visual.TargetNetId] = goal end
	return goal or visual.Goal
end

local function samplePosition(visual: ActiveVisual, alpha: number, goal: Vector3): Vector3
	if visual.MoveType == ProjectileEnums.MoveType.Arc then
		local mid = (visual.Start + goal) * 0.5 + Vector3.new(0, visual.ArcHeight, 0)
		return quadraticBezier(visual.Start, mid, goal, alpha)
	end
	if visual.MoveType == ProjectileEnums.MoveType.Homing then
		local remaining = math.max(visual.FlightTime * (1 - alpha), 1e-4)
		local toGoal = goal - visual.Position
		local catchup = math.clamp((1 / 60) / remaining, 0, 1)
		-- 위치는 update 루프에서 dt 기반으로 보정합니다. 여기서는 목표만 반환합니다.
		return visual.Position + toGoal * catchup
	end
	return visual.Start:Lerp(goal, alpha)
end

-- 독립적인 시각용 Part만 한 번에 이동합니다.
local function applyCFrames(parts: { BasePart }, cframes: { CFrame })
	Workspace:BulkMoveTo(parts, cframes, Enum.BulkMoveMode.FireCFrameChanged)
end

local function playProjectileImpact(visual: ActiveVisual)
	local target = findUnitModel(visual.TargetNetId)
	local targetIsTower = false
	local position = visual.Position
	if target ~= nil then
		local moveType = target:GetAttribute("MoveType")
		targetIsTower = moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix
		local root = target:FindFirstChild("HumanoidRootPart")
		if root ~= nil and root:IsA("BasePart") then
			position = root.Position
		elseif target.PrimaryPart ~= nil then
			position = target.PrimaryPart.Position
		end
	end
	SoundManager.playPredictedHit(visual.AttackerUnitType, position, targetIsTower, {
		AttackId = visual.InstanceId,
		AttackerInstanceId = visual.AttackerNetId,
	})
end

local function retireVisual(index: number)
	local visual = active[index]
	if visual == nil then
		return
	end

	activeById[visual.InstanceId] = nil
	-- 명중 뒤 남은 발사체 입자가 위로 떠오르지 않게 바로 지웁니다.
	-- 입자/Trail을 즉시 Clear하므로 수명 대기 없이 재사용합니다.
	releasePart(visual.ShapeType, visual.Part)
	local last = active[#active]
	active[index] = last
	active[#active] = nil
end

local function playImpactAfterFlight(
	attackerUnitType: number,
	targetNetId: number?,
	goal: Vector3,
	remaining: number,
	attackId: string?,
	attackerNetId: number?
)
	task.delay(math.max(0, remaining), function()
		local target = findUnitModel(targetNetId)
		local targetIsTower = false
		local position = goal
		if target ~= nil then
			local moveType = target:GetAttribute("MoveType")
			targetIsTower = moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix
			local root = target:FindFirstChild("HumanoidRootPart")
			if root ~= nil and root:IsA("BasePart") then
				position = root.Position
			elseif target.PrimaryPart ~= nil then
				position = target.PrimaryPart.Position
			end
		end
		SoundManager.playPredictedHit(attackerUnitType, position, targetIsTower, {
			AttackId = attackId,
			AttackerInstanceId = attackerNetId,
		})
	end)
end

local function spawnVisual(payload: { [string]: any })
	local projectileId = payload.ProjectileId
	local instanceId = payload.InstanceId
	local startPosition = payload.StartPosition
	local launchServerTime = payload.LaunchServerTime
	local flightTime = payload.FlightTime
	local fallbackGoal = payload.FallbackTargetPosition
	if typeof(projectileId) ~= "string" or typeof(instanceId) ~= "string" then
		return
	end
	if typeof(startPosition) ~= "Vector3" or typeof(fallbackGoal) ~= "Vector3" then
		return
	end
	if typeof(launchServerTime) ~= "number" or typeof(flightTime) ~= "number" then
		return
	end

	local attackerNetId = if typeof(payload.AttackerNetId) == "number" then payload.AttackerNetId else nil
	if attackerNetId ~= nil then
		local attackerModel = findUnitModel(attackerNetId)
		if attackerModel ~= nil then
			local preferredSpawn = attackerModel:GetAttribute("ProjectileSpawnAttachment")
			local preferredName = if typeof(preferredSpawn) == "string" and preferredSpawn ~= "" then preferredSpawn else nil
			local liveStart = UnitModelBuilder.getProjectileSpawnWorldPosition(attackerModel, preferredName)
			if liveStart ~= nil then
				startPosition = liveStart
			end
		end
	end

	local existing = activeById[instanceId]
	local attackerUnitType = if typeof(payload.AttackerUnitType) == "number" then payload.AttackerUnitType else 0
	if existing ~= nil then
		for index, visual in active do
			if visual.InstanceId == instanceId then
				retireVisual(index)
				break
			end
		end
	end

	local stats = ProjectileData.getByKey(projectileId)
	if stats == nil or stats.ShapeType == ProjectileEnums.ShapeType.None then
		local remaining = launchServerTime + math.max(flightTime, IngameConstants.Projectile.MinFlightTime) - Workspace:GetServerTimeNow()
		local targetNetId = if typeof(payload.TargetNetId) == "number" then payload.TargetNetId else nil
		playImpactAfterFlight(attackerUnitType, targetNetId, fallbackGoal, remaining, instanceId, attackerNetId)
		return
	end

	local part = acquirePart(stats.ShapeType)
	if part == nil then
		local remaining = launchServerTime + math.max(flightTime, IngameConstants.Projectile.MinFlightTime) - Workspace:GetServerTimeNow()
		local targetNetId = if typeof(payload.TargetNetId) == "number" then payload.TargetNetId else nil
		playImpactAfterFlight(attackerUnitType, targetNetId, fallbackGoal, remaining, instanceId, attackerNetId)
		return
	end

	local visualScale = stats.Scale
	if typeof(payload.Scale) == "number" and payload.Scale > 0 then
		visualScale = payload.Scale
	end

	configurePart(part)
	part.Name = instanceId
	local facingOffset = getFacingOffset(part, stats.ShapeType)
	part.CFrame = lookAtOrIdentity(startPosition, fallbackGoal) * facingOffset
	local element = if typeof(payload.ElementType) == "string" then Enums.parseElementType(payload.ElementType) else nil
	applyElementStyle(part, stats.ShapeType, (element or stats.ElementType) :: Enums.ElementType, visualScale)

	local targetNetId = if typeof(payload.TargetNetId) == "number" then payload.TargetNetId else nil
	if targetNetId ~= nil and findUnitModel(targetNetId) == nil then
		local warnKey = `unit:{targetNetId}`
		if not missingUnitWarned[warnKey] then
			missingUnitWarned[warnKey] = true
		end
	end

	local visual: ActiveVisual = {
		InstanceId = instanceId,
		Part = part,
		ShapeType = stats.ShapeType,
		Start = startPosition,
		Goal = fallbackGoal,
		Position = startPosition,
		LaunchServerTime = launchServerTime,
		FlightTime = math.max(flightTime, IngameConstants.Projectile.MinFlightTime),
		MoveType = stats.MoveType,
		RotationMode = stats.RotationMode,
		ArcHeight = stats.ArcHeight,
		TargetNetId = targetNetId,
		AttackerNetId = attackerNetId,
		AttackerUnitType = attackerUnitType,
		InitialLook = lookAtOrIdentity(startPosition, fallbackGoal),
		SpinRadians = 0,
		FacingOffset = facingOffset,
	}
	table.insert(active, visual)
	activeById[instanceId] = visual
end

local function despawnVisual(instanceId: string)
	for index, visual in active do
		if visual.InstanceId == instanceId then
			retireVisual(index)
			return
		end
	end
end

local function shiftVisualClock(seconds: number)
	if seconds <= 0 then
		return
	end
	for _, visual in active do
		visual.LaunchServerTime += seconds
	end
end

local function bindPresentationPause()
	task.spawn(function()
		local state = ReplicatedStorage:WaitForChild("MatchState", 30)
		if state == nil then
			return
		end
		local function syncPause()
			local paused = state:GetAttribute("PresentationPaused") == true
			local now = Workspace:GetServerTimeNow()
			if paused and visualPauseAt == nil then
				visualPauseAt = now
			elseif not paused and visualPauseAt ~= nil then
				-- 일시정지 동안 멈춘 발사체만 출발 시각을 밀고, 이후 발사체는 서버 시각 그대로 날아갑니다.
				shiftVisualClock(math.max(0, now - visualPauseAt))
				visualPauseAt = nil
			end
		end
		state:GetAttributeChangedSignal("PresentationPaused"):Connect(syncPause)
		syncPause()
	end)
end

local function onRenderStepped(deltaTime: number)
	local now = visualNow()
	table.clear(frameGoals)
	if #active == 0 then
		table.clear(moveParts)
		table.clear(moveCFrames)
		return
	end
	debug.profilebegin("Combat.ProjectileVisuals")

	table.clear(moveParts)
	table.clear(moveCFrames)
	local parts, cframes = moveParts, moveCFrames
	local index = 1
	while index <= #active do
		local visual = active[index]
		local elapsed = now - visual.LaunchServerTime
		local alpha = math.clamp(elapsed / visual.FlightTime, 0, 1)
		local goal = resolveLiveGoal(visual)

		local position: Vector3
		if visual.MoveType == ProjectileEnums.MoveType.Homing then
			local remaining = math.max(visual.FlightTime - elapsed, 1e-4)
			local toGoal = goal - visual.Position
			local stepAlpha = math.clamp(deltaTime / remaining, 0, 1)
			position = visual.Position + toGoal * stepAlpha
		else
			position = samplePosition(visual, alpha, goal)
		end
		local previous = visual.Position
		visual.Position = position
		visual.Goal = goal

		local lookTarget = goal
		local orb = visual.ShapeType == ProjectileEnums.ShapeType.Orb
		if orb or visual.RotationMode == ProjectileEnums.RotationMode.FaceVelocity then
			local delta = position - previous
			if delta.Magnitude > 1e-4 then
				lookTarget = position + delta
			elseif orb then
				lookTarget = position + visual.Part.CFrame.LookVector
			end
		end
		if isLongProjectile(visual.ShapeType) then
			lookTarget = visibleLookTarget(position, lookTarget)
		end

		local facing = lookAtOrIdentity(position, lookTarget) * visual.FacingOffset
		local cf: CFrame
		if visual.RotationMode == ProjectileEnums.RotationMode.Spin then
			visual.SpinRadians += SPIN_SPEED * deltaTime
			cf = facing * CFrame.Angles(0, 0, visual.SpinRadians)
		elseif not orb and visual.RotationMode == ProjectileEnums.RotationMode.Fixed then
			cf = CFrame.new(position) * (visual.InitialLook - visual.InitialLook.Position) * visual.FacingOffset
		else
			cf = facing
		end

		table.insert(parts, visual.Part)
		table.insert(cframes, cf)

		if alpha >= 1 then
			-- 마지막 포즈를 적용한 뒤 풀로 되돌립니다.
			visual.Part.CFrame = cf
			visual.Position = position
			table.remove(parts, #parts)
			table.remove(cframes, #cframes)
			playProjectileImpact(visual)
			retireVisual(index)
		else
			index += 1
		end
	end

	if #parts > 0 then
		applyCFrames(parts, cframes)
	end
	debug.profileend()
end

function ProjectileVisualController.init()
	if remoteConnection ~= nil then return end
	getFolder()
	remoteConnection = ProjectileRemote.connectClient(function(payload: any)
		if typeof(payload) ~= "table" then
			return
		end
		if payload.Action == "Spawn" then
			debug.profilebegin("Combat.ProjectileSpawn")
			spawnVisual(payload)
			debug.profileend()
		elseif payload.Action == "Despawn" and typeof(payload.InstanceId) == "string" then
			despawnVisual(payload.InstanceId)
		elseif payload.Action == "Clear" then
			ProjectileVisualController.clear()
		end
	end)

	if renderConnection == nil then
		renderConnection = RunService.RenderStepped:Connect(onRenderStepped)
	end
	bindPresentationPause()
end

function ProjectileVisualController.clear()
	for _, visual in active do
		CombatVFXUtil.stopProjectile(visual.Part, true)
		visual.Part:Destroy()
	end
	for _, pool in pools do
		for _, part in pool do part:Destroy() end
		table.clear(pool)
	end
	table.clear(active)
	table.clear(activeById)
	table.clear(moveParts)
	table.clear(moveCFrames)
	table.clear(frameGoals)
	table.clear(missingUnitWarned)
end

function ProjectileVisualController.destroy()
	ProjectileVisualController.clear()
	if remoteConnection ~= nil then remoteConnection:Disconnect(); remoteConnection = nil end
	if renderConnection ~= nil then renderConnection:Disconnect(); renderConnection = nil end
	if folder ~= nil then folder:Destroy(); folder = nil end
end

function ProjectileVisualController.getActiveCount(): number
	return #active
end

return ProjectileVisualController
