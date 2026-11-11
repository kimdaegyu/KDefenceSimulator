--!strict
--[[
	PlayerCharacterController (Client)
	역할: 인게임에서 로컬 플레이어 캐릭터 몸을 투명하게 표시하고,
	      강화된 느낌의 플라즈마 오라를 은은하게 흐르게 합니다.
	      Phase 시작 시 가운데 위치까지 자동 이동합니다.
	      속성 던전에서는 Map.SpawnLocation 의 회전을 캐릭터에 맞춥니다.
	      레이드에서는 UserN.SummonPosition 에서 보스를 바라보게 둡니다.
	      바닥이 준비되기 전에는 Y 10에 붙잡아 두어 떨어지지 않게 합니다.
]]

local Players = game:GetService("Players")
local PathfindingService = game:GetService("PathfindingService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
local MapLayoutUtil = require(Shared:WaitForChild("Util"):WaitForChild("MapLayoutUtil"))
local PlacementGeometryUtil = require(Shared:WaitForChild("Util"):WaitForChild("PlacementGeometryUtil"))
local RaidLayout = require(Shared:WaitForChild("Util"):WaitForChild("RaidLayout"))
local PLASMA_COLORS = ColorConstants.VFX.PlayerPlasma

local PlayerCharacterController = {}

local MATCH_STATE_NAME = "MatchState"
local PLASMA_ATTRIBUTE = "PlayerPlasma"
local TRANSPARENCY_RENDER_STEP = "PlayerCharacterTransparency"

local TEXTURE_PLASMA = "rbxasset://textures/particles/sparkles_main.dds"
local TEXTURE_WISP = "rbxasset://textures/particles/fire_main.dds"

local player = Players.LocalPlayer
local isInitialized = false
-- Game Place 에서는 Clear 로 MatchPhase 가 Ended 가 되어도 몸을 숨긴 채로 둡니다.
local isMatchActive = true
local activeCharacter: Model? = nil
local descendantConnection: RBXScriptConnection? = nil
local phaseMoveToken = 0
local lastPhaseMovePhase: number? = nil
local savedJumpPower: number? = nil
local savedJumpHeight: number? = nil
local savedAutoJump: boolean? = nil
local cancelPhaseMove = function() end

type PlayerControls = {
	Enable: (self: PlayerControls) -> (),
	Disable: (self: PlayerControls) -> (),
}

type PlayerModule = {
	GetControls: (self: PlayerModule) -> PlayerControls,
}

local PHASE_MOVE_AGENT_RADIUS = 2
local PHASE_MOVE_AGENT_HEIGHT = 5
local PHASE_MOVE_ARRIVE_DISTANCE = 2.5
local PHASE_MOVE_WAYPOINT_TIMEOUT = 8
local PHASE_MOVE_TOTAL_TIMEOUT = 20
local PHASE_MOVE_TOWER_PADDING = 2
local PHASE_MOVE_SINK_ACTION = "PhaseEnterIgnoreMoveInput"

local function getMatchState(): Folder?
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState and matchState:IsA("Folder") then
		return matchState
	end
	return nil
end

local function readInGame(): boolean
	-- 이 컨트롤러는 Game Place 에서만 초기화됩니다. Clear 이후에도 투명화를 유지합니다.
	return true
end

local function markPlasmaInstance(instance: Instance)
	instance:SetAttribute(PLASMA_ATTRIBUTE, true)
end

local function applyPartTransparency(part: BasePart)
	part.LocalTransparencyModifier = if isMatchActive then IngameConstants.PlayerCharacter.BodyTransparency else 0
end

local function applyCharacterTransparency(character: Model)
	for _, descendant in character:GetDescendants() do
		if descendant:IsA("BasePart") then
			applyPartTransparency(descendant)
		end
	end
end

local function removePlasmaEffect(character: Model)
	for _, descendant in character:GetDescendants() do
		if descendant:GetAttribute(PLASMA_ATTRIBUTE) == true then
			descendant:Destroy()
		end
	end
end

local function createFlowEmitter(parent: Instance, name: string): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = name
	markPlasmaInstance(emitter)
	emitter.Texture = TEXTURE_PLASMA
	emitter.Rate = 10
	emitter.Lifetime = NumberRange.new(0.9, 1.6)
	emitter.Speed = NumberRange.new(0.4, 1.8)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Drag = 1.8
	emitter.Acceleration = Vector3.new(0, 0.8, 0)
	emitter.RotSpeed = NumberRange.new(-70, 70)
	emitter.LightEmission = 0.92
	emitter.LightInfluence = 0
	emitter.LockedToPart = true
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.ZOffset = 0.2
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.08),
		NumberSequenceKeypoint.new(0.35, 0.28),
		NumberSequenceKeypoint.new(0.75, 0.18),
		NumberSequenceKeypoint.new(1, 0.02),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(0.45, 0.68),
		NumberSequenceKeypoint.new(1, 1),
	})
	local plasma = PLASMA_COLORS
	emitter.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, plasma.TrailStart),
		ColorSequenceKeypoint.new(0.45, plasma.TrailMid),
		ColorSequenceKeypoint.new(0.8, plasma.TrailPurple),
		ColorSequenceKeypoint.new(1, plasma.TrailEnd),
	})
	emitter.Parent = parent
	return emitter
end

local function createWispEmitter(parent: Instance, name: string): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = name
	markPlasmaInstance(emitter)
	emitter.Texture = TEXTURE_WISP
	emitter.Rate = 6
	emitter.Lifetime = NumberRange.new(1.1, 2)
	emitter.Speed = NumberRange.new(0.2, 1.1)
	emitter.SpreadAngle = Vector2.new(160, 160)
	emitter.Drag = 2.4
	emitter.Acceleration = Vector3.new(0, 1.2, 0)
	emitter.RotSpeed = NumberRange.new(-35, 35)
	emitter.LightEmission = 0.75
	emitter.LightInfluence = 0
	emitter.LockedToPart = true
	emitter.ZOffset = 0.1
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(0.5, 0.75),
		NumberSequenceKeypoint.new(1, 0.08),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.72),
		NumberSequenceKeypoint.new(0.55, 0.82),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, PLASMA_COLORS.WispStart),
		ColorSequenceKeypoint.new(0.5, PLASMA_COLORS.WispMid),
		ColorSequenceKeypoint.new(1, PLASMA_COLORS.WispEnd),
	})
	emitter.Parent = parent
	return emitter
end

local function createEmitterVolumePart(attachPart: BasePart, localOffset: Vector3, volumeSize: Vector3): Part
	local volume = Instance.new("Part")
	volume.Name = "PlayerPlasmaVolume"
	markPlasmaInstance(volume)
	volume.Anchored = false
	volume.CanCollide = false
	volume.CanQuery = false
	volume.CanTouch = false
	volume.Massless = true
	volume.Transparency = 1
	volume.Size = volumeSize
	volume.CFrame = attachPart.CFrame * CFrame.new(localOffset)
	volume.Parent = attachPart

	local weld = Instance.new("WeldConstraint")
	weld.Part0 = attachPart
	weld.Part1 = volume
	weld.Parent = volume

	return volume
end

local function createPlasmaHighlight(character: Model): Highlight
	local highlight = Instance.new("Highlight")
	highlight.Name = "PlayerPlasmaHighlight"
	markPlasmaInstance(highlight)
	highlight.Adornee = character
	highlight.FillColor = PLASMA_COLORS.HighlightFill
	highlight.FillTransparency = 0.88
	highlight.OutlineColor = PLASMA_COLORS.HighlightOutline
	highlight.OutlineTransparency = IngameConstants.PlayerCharacter.OutlineTransparency
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Parent = character
	return highlight
end

local function createPlasmaLight(root: BasePart): PointLight
	local light = Instance.new("PointLight")
	light.Name = "PlayerPlasmaGlow"
	markPlasmaInstance(light)
	light.Color = PLASMA_COLORS.Light
	light.Brightness = 0.22
	light.Range = 7
	light.Parent = root
	return light
end

local function attachPlasmaEffect(character: Model)
	if character:FindFirstChild("PlayerPlasmaHighlight", true) ~= nil then
		return
	end

	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return
	end

	local torso = character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
	local attachPart = if torso ~= nil and torso:IsA("BasePart") then torso else root

	local plasmaOffset = if attachPart == root then Vector3.new(0, 1.2, 0) else Vector3.new(0, 0.2, 0)

	local flowVolume = createEmitterVolumePart(attachPart, plasmaOffset, Vector3.new(2.1, 4.6, 1.1))
	local flow = createFlowEmitter(flowVolume, "PlayerPlasmaFlow")
	flow.Shape = Enum.ParticleEmitterShape.Box
	flow.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	flow.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward

	local wispVolume = createEmitterVolumePart(attachPart, plasmaOffset, Vector3.new(2.4, 4.8, 2.4))
	local wisp = createWispEmitter(wispVolume, "PlayerPlasmaWisp")
	wisp.Shape = Enum.ParticleEmitterShape.Sphere
	wisp.ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface
	wisp.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward

	createPlasmaHighlight(character)
	createPlasmaLight(root)
end

local function clearCharacterBindings()
	if activeCharacter ~= nil then
		removePlasmaEffect(activeCharacter)
	end

	if descendantConnection then
		descendantConnection:Disconnect()
		descendantConnection = nil
	end
	activeCharacter = nil
end

local function refreshCharacterAppearance()
	local character = activeCharacter
	if character == nil then
		return
	end

	applyCharacterTransparency(character)

	if isMatchActive then
		attachPlasmaEffect(character)
	else
		removePlasmaEffect(character)
	end
end

local syncElementCharacterFacing: () -> ()
local syncRaidCharacter: () -> ()

local function onCharacterAdded(character: Model)
	cancelPhaseMove()
	clearCharacterBindings()
	activeCharacter = character
	refreshCharacterAppearance()
	syncElementCharacterFacing()
	syncRaidCharacter()

	descendantConnection = character.DescendantAdded:Connect(function(descendant)
		if descendant:IsA("BasePart") then
			applyPartTransparency(descendant)
		end
	end)
end

-- 아바타 파츠가 Ready/Go 이후에 붙거나 LocalTransparencyModifier 가 되돌아가도
-- 다음 그리기 전에 다시 숨깁니다.
local function enforceCharacterTransparency()
	local character = player.Character
	if character == nil then
		return
	end
	if activeCharacter ~= character then
		onCharacterAdded(character)
		return
	end
	applyCharacterTransparency(character)
	if isMatchActive then
		attachPlasmaEffect(character)
	end
end

local function onCharacterRemoving()
	cancelPhaseMove()
	clearCharacterBindings()
end

local function xzDistance(a: Vector3, b: Vector3): number
	local dx = a.X - b.X
	local dz = a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

local function getHumanoid(character: Model): Humanoid?
	return character:FindFirstChildOfClass("Humanoid")
end

local function getRootPart(character: Model): BasePart?
	local root = character:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function isElementDungeon(): boolean
	local matchState = getMatchState()
	if matchState == nil then
		return false
	end
	local areaId = matchState:GetAttribute("AreaId")
	if typeof(areaId) ~= "number" then
		return false
	end
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Element
end

local function faceElementDungeonCharacter(character: Model)
	local map = workspace:FindFirstChild("Map")
	local spawn = if map ~= nil then map:FindFirstChild("SpawnLocation") else nil
	if spawn == nil or not spawn:IsA("BasePart") then
		return
	end
	local root = getRootPart(character)
	if root == nil then
		return
	end
	local rotation = spawn.CFrame - spawn.CFrame.Position
	root.CFrame = CFrame.new(root.Position) * rotation
end

function syncElementCharacterFacing()
	if not isElementDungeon() then
		return
	end
	local character = activeCharacter
	if character == nil then
		character = player.Character
	end
	if character ~= nil then
		faceElementDungeonCharacter(character)
	end
end

local raidPlaceToken = 0

local function isRaidDungeon(): boolean
	local matchState = getMatchState()
	if matchState == nil then
		return false
	end
	local areaId = matchState:GetAttribute("AreaId")
	if typeof(areaId) ~= "number" then
		return false
	end
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Raid
end

local function raidSlot(): number
	local slot = player:GetAttribute("RaidSlot")
	if typeof(slot) == "number" and slot >= 1 then
		return slot
	end
	return IngameConstants.Raid.ActiveSlot
end

local function stopRaidCharacterMotion(root: BasePart)
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
end

-- 바닥 배치가 복제되기 전에는 Y 10에 두고, 준비되면 바닥 위에 붙입니다.
local function placeRaidCharacter(character: Model): boolean
	local root = getRootPart(character)
	if root == nil then
		return false
	end
	local summon = MapLayoutUtil.getRaidUserSummon(raidSlot())
	local boss = MapLayoutUtil.getRaidBossPart()
	local humanoid = getHumanoid(character)
	if summon == nil or boss == nil then
		local lifted = Vector3.new(root.Position.X, IngameConstants.Raid.CharacterSummonY, root.Position.Z)
		root.CFrame = CFrame.new(lifted) * (root.CFrame - root.CFrame.Position)
		stopRaidCharacterMotion(root)
		return false
	end
	local matchState = getMatchState()
	local layoutReady = matchState ~= nil and matchState:GetAttribute("RaidLayoutReady") == true
	local surface = PlacementGeometryUtil.getGroundSurfaceY(summon.Position.X, summon.Position.Z)
	local onGround = layoutReady and surface ~= nil
	local feet = if onGround then RaidLayout.characterFeetY(surface) else IngameConstants.Raid.CharacterSummonY
	local hip = if onGround then RaidLayout.rootLift(if humanoid ~= nil then humanoid.HipHeight else 0, root.Size.Y) else 0
	root.CFrame = RaidLayout.characterCFrame(summon.Position, boss.Position, hip, feet)
	stopRaidCharacterMotion(root)
	return onGround
end

function syncRaidCharacter()
	raidPlaceToken += 1
	local token = raidPlaceToken
	if not isRaidDungeon() then
		return
	end
	task.spawn(function()
		local started = os.clock()
		local seatedFrames = 0
		while token == raidPlaceToken and isRaidDungeon() and os.clock() - started < 8 do
			local character = activeCharacter
			if character == nil then
				character = player.Character
			end
			if character ~= nil and placeRaidCharacter(character) then
				seatedFrames += 1
				if seatedFrames >= 20 then
					return
				end
			else
				seatedFrames = 0
			end
			RunService.PreSimulation:Wait()
		end
	end)
end

local function setDefaultControlsEnabled(isEnabled: boolean)
	local playerScripts = player:FindFirstChild("PlayerScripts")
	if playerScripts == nil then
		return
	end

	local moduleScript = playerScripts:FindFirstChild("PlayerModule")
	if moduleScript == nil or not moduleScript:IsA("ModuleScript") then
		return
	end

	pcall(function()
		local playerModule = (require :: (ModuleScript) -> PlayerModule)(moduleScript)
		local controls = playerModule:GetControls()
		if isEnabled then
			controls:Enable()
		else
			controls:Disable()
		end
	end)
end

local function sinkMoveInput(_actionName: string, _inputState: Enum.UserInputState, _inputObject: InputObject): Enum.ContextActionResult
	return Enum.ContextActionResult.Sink
end

local function setMoveInputIgnored(isIgnored: boolean)
	ContextActionService:UnbindAction(PHASE_MOVE_SINK_ACTION)
	if not isIgnored then
		return
	end

	ContextActionService:BindActionAtPriority(
		PHASE_MOVE_SINK_ACTION,
		sinkMoveInput,
		false,
		Enum.ContextActionPriority.High.Value,
		Enum.PlayerActions.CharacterForward,
		Enum.PlayerActions.CharacterBackward,
		Enum.PlayerActions.CharacterLeft,
		Enum.PlayerActions.CharacterRight,
		Enum.PlayerActions.CharacterJump
	)
end

local function restoreMovementInput()
	setMoveInputIgnored(false)
	setDefaultControlsEnabled(true)

	local character = activeCharacter
	local humanoid = if character ~= nil then getHumanoid(character) else nil
	if humanoid ~= nil then
		if savedJumpPower ~= nil then
			humanoid.JumpPower = savedJumpPower
		end
		if savedJumpHeight ~= nil then
			humanoid.JumpHeight = savedJumpHeight
		end
		if savedAutoJump ~= nil then
			humanoid.AutoJumpEnabled = savedAutoJump
		end
	end
	savedJumpPower = nil
	savedJumpHeight = nil
	savedAutoJump = nil
end

local function lockMovementInput(humanoid: Humanoid)
	if savedJumpPower == nil then
		savedJumpPower = humanoid.JumpPower
		humanoid.JumpPower = 0
	end
	if savedJumpHeight == nil then
		savedJumpHeight = humanoid.JumpHeight
		humanoid.JumpHeight = 0
	end
	if savedAutoJump == nil then
		savedAutoJump = humanoid.AutoJumpEnabled
		humanoid.AutoJumpEnabled = false
	end
	humanoid.Jump = false
	setDefaultControlsEnabled(false)
	setMoveInputIgnored(true)
end

cancelPhaseMove = function()
	phaseMoveToken += 1
	local character = activeCharacter
	local humanoid = if character ~= nil then getHumanoid(character) else nil
	if humanoid ~= nil then
		humanoid:Move(Vector3.zero, true)
	end
	restoreMovementInput()
end

local function getBlueTowerClearance(phase: number): (Vector3?, number)
	local tower = MapLayoutUtil.getTower(phase, Enums.TeamType.Blue)
	if tower == nil then
		return nil, 0
	end

	local position: Vector3
	local size: Vector3
	if tower:IsA("BasePart") then
		position = tower.Position
		size = tower.Size
	else
		local boundsCFrame, boundsSize = (tower :: Model):GetBoundingBox()
		position = boundsCFrame.Position
		size = boundsSize
	end

	local radius = math.max(size.X, size.Z) * 0.5
	return position, radius + PHASE_MOVE_AGENT_RADIUS + PHASE_MOVE_TOWER_PADDING
end

local function segmentPassesNearPoint(from: Vector3, to: Vector3, point: Vector3, radius: number): boolean
	local ab = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	local ap = Vector3.new(point.X - from.X, 0, point.Z - from.Z)
	local lengthSq = ab.X * ab.X + ab.Z * ab.Z
	if lengthSq < 1e-4 then
		return xzDistance(from, point) < radius
	end

	local t = math.clamp((ap.X * ab.X + ap.Z * ab.Z) / lengthSq, 0, 1)
	local closest = Vector3.new(from.X + ab.X * t, 0, from.Z + ab.Z * t)
	return xzDistance(closest, Vector3.new(point.X, 0, point.Z)) < radius
end

local function computePathPoints(from: Vector3, to: Vector3): { Vector3 }?
	local path = PathfindingService:CreatePath({
		AgentRadius = PHASE_MOVE_AGENT_RADIUS,
		AgentHeight = PHASE_MOVE_AGENT_HEIGHT,
		AgentCanJump = false,
		WaypointSpacing = 4,
	})
	local ok = pcall(function()
		path:ComputeAsync(from, to)
	end)
	if not ok or path.Status ~= Enum.PathStatus.Success then
		return nil
	end

	local points: { Vector3 } = {}
	for _, waypoint in path:GetWaypoints() do
		table.insert(points, waypoint.Position)
	end
	if #points == 0 then
		return nil
	end
	return points
end

local function appendPoints(target: { Vector3 }, source: { Vector3 })
	for _, point in source do
		table.insert(target, point)
	end
end

local function buildPhaseMoveWaypoints(start: Vector3, destination: Vector3, phase: number): { Vector3 }
	local towerPosition, clearance = getBlueTowerClearance(phase)
	local needsDetour = false
	if towerPosition ~= nil and clearance > 0 then
		needsDetour = segmentPassesNearPoint(start, destination, towerPosition, clearance)
	end

	if not needsDetour then
		local direct = computePathPoints(start, destination)
		if direct ~= nil then
			return direct
		end
		return { destination }
	end

	local tower = towerPosition :: Vector3
	local side = if start.X >= tower.X then 1 else -1
	local around = Vector3.new(tower.X + side * clearance, start.Y, tower.Z)
	local waypoints: { Vector3 } = {}
	local first = computePathPoints(start, around)
	if first ~= nil then
		appendPoints(waypoints, first)
	else
		table.insert(waypoints, around)
	end

	local secondFrom = if #waypoints > 0 then waypoints[#waypoints] else around
	local second = computePathPoints(secondFrom, destination)
	if second ~= nil then
		appendPoints(waypoints, second)
	else
		table.insert(waypoints, destination)
	end

	if #waypoints == 0 then
		return { destination }
	end
	return waypoints
end

local function waitForMoveTo(humanoid: Humanoid, token: number): boolean
	local finished = false
	local connection = humanoid.MoveToFinished:Connect(function()
		finished = true
	end)
	local deadline = os.clock() + PHASE_MOVE_WAYPOINT_TIMEOUT
	while not finished and os.clock() < deadline and token == phaseMoveToken do
		task.wait()
	end
	connection:Disconnect()
	return token == phaseMoveToken
end

local function walkToPhaseCenter(phase: number)
	local character = activeCharacter
	if character == nil then
		character = player.Character
	end
	if character == nil then
		return
	end

	local humanoid = getHumanoid(character)
	local root = getRootPart(character)
	local destZ = IngameConstants.PhaseCamera.PhaseZ[phase]
	if humanoid == nil or root == nil or destZ == nil then
		return
	end

	local destination = Vector3.new(IngameConstants.PhaseCamera.CenterX, root.Position.Y, destZ)
	if xzDistance(root.Position, destination) <= PHASE_MOVE_ARRIVE_DISTANCE then
		return
	end

	phaseMoveToken += 1
	local token = phaseMoveToken
	lockMovementInput(humanoid)

	local waypoints = buildPhaseMoveWaypoints(root.Position, destination, phase)
	local startedAt = os.clock()
	for _, waypoint in waypoints do
		if token ~= phaseMoveToken then
			return
		end
		if os.clock() - startedAt >= PHASE_MOVE_TOTAL_TIMEOUT then
			break
		end
		if xzDistance(root.Position, destination) <= PHASE_MOVE_ARRIVE_DISTANCE then
			break
		end

		humanoid:MoveTo(Vector3.new(waypoint.X, root.Position.Y, waypoint.Z))
		if not waitForMoveTo(humanoid, token) then
			return
		end
	end

	if token ~= phaseMoveToken then
		return
	end

	if xzDistance(root.Position, destination) > PHASE_MOVE_ARRIVE_DISTANCE then
		humanoid:MoveTo(destination)
		if not waitForMoveTo(humanoid, token) then
			return
		end
	end

	if token == phaseMoveToken then
		humanoid:Move(Vector3.zero, true)
		restoreMovementInput()
	end
end

local function syncPhaseEnterMove()
	-- 단일 GameplayCore 전장에서는 Phase 진입 이동을 사용하지 않습니다.
	lastPhaseMovePhase = nil
	cancelPhaseMove()
end

local function bindMatchState()
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState == nil then
		matchState = ReplicatedStorage:WaitForChild(MATCH_STATE_NAME, 15)
	end
	if matchState == nil or not matchState:IsA("Folder") then
		return
	end

	isMatchActive = readInGame()
	refreshCharacterAppearance()
	syncPhaseEnterMove()

	matchState:GetAttributeChangedSignal("MatchPhase"):Connect(function()
		isMatchActive = readInGame()
		refreshCharacterAppearance()
		if not isMatchActive then
			lastPhaseMovePhase = nil
			cancelPhaseMove()
		end
	end)
	matchState:GetAttributeChangedSignal("CurrentMapPhase"):Connect(syncPhaseEnterMove)
	matchState:GetAttributeChangedSignal("IsMapPhaseActive"):Connect(syncPhaseEnterMove)
	matchState:GetAttributeChangedSignal("AreaId"):Connect(function()
		syncElementCharacterFacing()
		syncRaidCharacter()
	end)
	syncElementCharacterFacing()
	syncRaidCharacter()

	local map = workspace:FindFirstChild("Map")
	local spawn = if map ~= nil then map:FindFirstChild("SpawnLocation") else nil
	if spawn ~= nil and spawn:IsA("BasePart") then
		spawn:GetPropertyChangedSignal("Orientation"):Connect(syncElementCharacterFacing)
	end
end

local raidTransparencyConnections: { [Model]: RBXScriptConnection } = {}

local function ensureRaidOutline(character: Model)
	if character:FindFirstChild("PlayerPlasmaHighlight", true) ~= nil then
		return
	end
	createPlasmaHighlight(character)
end

local function bindRaidTransparency(character: Model)
	applyCharacterTransparency(character)
	ensureRaidOutline(character)
	if raidTransparencyConnections[character] ~= nil then
		return
	end
	raidTransparencyConnections[character] = character.DescendantAdded:Connect(function(descendant)
		if descendant:IsA("BasePart") then
			applyPartTransparency(descendant)
		end
	end)
	character.Destroying:Connect(function()
		local connection = raidTransparencyConnections[character]
		if connection ~= nil then
			connection:Disconnect()
			raidTransparencyConnections[character] = nil
		end
	end)
end

-- 레이드에서는 로컬 유저만이 아니라 같은 서버의 다른 유저와 Studio 봇도 숨깁니다.
local function enforceShownCharacters()
	enforceCharacterTransparency()
	if not isRaidDungeon() then
		return
	end
	for _, other in Players:GetPlayers() do
		local character = other.Character
		if character ~= nil then
			bindRaidTransparency(character)
		end
	end
	for _, child in workspace:GetChildren() do
		if child:IsA("Model") and child:GetAttribute("RaidBot") == true then
			bindRaidTransparency(child)
		end
	end
end

function PlayerCharacterController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	player.CharacterAdded:Connect(onCharacterAdded)
	player.CharacterRemoving:Connect(onCharacterRemoving)

	if player.Character then
		onCharacterAdded(player.Character)
	end

	RunService:BindToRenderStep(
		TRANSPARENCY_RENDER_STEP,
		Enum.RenderPriority.Last.Value,
		enforceShownCharacters
	)

	task.defer(bindMatchState)
end

return PlayerCharacterController
