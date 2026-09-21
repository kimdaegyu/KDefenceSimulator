--!strict
--[[
	AuraEffectController (Client)
	역할: Lobby·Game Place 모두에서 각 플레이어의 오오라를 항상 표시합니다.

	플레이어: 구버전 지면 글로우 + 내부 회전 링 + 궤도 광점(ceil(AuraPower/2) 개) +
	          상승 기류와 코어 섬광. RenderStep 으로 캐릭터를 따라갑니다.
	유닛: 머리 위 파티클과 버프 아이콘. AuraTypes 속성을 따릅니다.

	반지름은 AuraPowerDataSheet.Radius, 색은 AuraDataSheet.ColorHex 를 따릅니다.
	모든 인스턴스는 로컬에만 생성합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local AuraData = require(Data:WaitForChild("AuraData"))
local AuraPowerData = require(Data:WaitForChild("AuraPowerData"))
local VFXData = require(Data:WaitForChild("VFXData"))
local CombatVFXUtil = require(Shared:WaitForChild("Util"):WaitForChild("CombatVFXUtil"))
local MapLayoutUtil = require(Shared:WaitForChild("Util"):WaitForChild("MapLayoutUtil"))
local PlayerDataController = require(script.Parent:WaitForChild("PlayerDataController"))

type RingConfig = {
	Name: string,
	RadiusScale: number,
	YOffset: number,
	Thickness: number,
	Transparency: number,
	-- 초당 회전 각도(도). 음수는 반대 방향
	RotationSpeed: number,
	Phase: number,
	-- 링 색을 흰색으로 섞는 비율
	Whiten: number,
	-- true 면 좁은 띠가 빠르게 스치는 형태
	IsSweep: boolean,
}

type RingLayer = {
	Root: Part,
	Stroke: UIStroke,
	Gradient: UIGradient,
	Config: RingConfig,
}

type MoteConfig = {
	RadiusScale: number,
	-- 초당 궤도 회전 각도(라디안)
	AngularSpeed: number,
	Height: number,
	BobAmplitude: number,
	BobSpeed: number,
	Phase: number,
}

type Mote = {
	Part: Part,
	Trail: Trail,
	Config: MoteConfig,
}

type AuraVisual = {
	Model: Model,
	Floor: Part,
	Core: Part,
	Rings: { RingLayer },
	Motes: { Mote },
	RimSparks: ParticleEmitter,
	Column: ParticleEmitter,
	CoreFlare: ParticleEmitter,
	FloorGradient: UIGradient?,
	Light: PointLight,
	Radius: number,
	MoteCount: number,
	Color: Color3?,
	GroundY: number,
	LastGroundCheck: number,
}

type UnitVisual = {
	Attachment: Attachment,
	Emitters: { [string]: ParticleEmitter? },
	Active: { [string]: boolean },
	InstanceId: any,
	Indicator: BillboardGui?,
}

local AuraEffectController = {}

local EFFECT_FOLDER_NAME = "ClientAuraEffects"
local RENDER_STEP_NAME = "AuraEffectController"
local GROUND_CHECK_INTERVAL = 0.1
local GROUND_RAY_HEIGHT = 8
local GROUND_RAY_DISTANCE = 256
local FLOOR_THICKNESS = 0.12
local FLOOR_Y_OFFSET = 0.03
local RING_PART_THICKNESS = 0.08
local CANVAS_SIZE = Vector2.new(512, 512)
local CORE_Y_OFFSET = 1.6
local PULSE_SPEED = 2.2
local WHITE = Color3.new(1, 1, 1)
-- 지금보다 50% 더 투명하게: 남은 불투명도를 절반으로 줄입니다.
local OPACITY_SCALE = 0.8
local MOTE_SIZE_SCALE = 0.5 * 0.7
local MOTE_TRAIL_LENGTH_SCALE = 0.15
local ROTATION_SPEED_SCALE = 0.5

local function fadeTransparency(transparency: number): number
	return 1 - (1 - transparency) * OPACITY_SCALE
end

local function fadeNumberSequence(sequence: NumberSequence): NumberSequence
	local keypoints: { NumberSequenceKeypoint } = {}
	for _, keypoint in sequence.Keypoints do
		table.insert(
			keypoints,
			NumberSequenceKeypoint.new(keypoint.Time, fadeTransparency(keypoint.Value), keypoint.Envelope)
		)
	end
	return NumberSequence.new(keypoints)
end

local SPARK_TEXTURE = "rbxasset://textures/particles/sparkles_main.dds"
local WISP_TEXTURE = "rbxasset://textures/particles/fire_main.dds"

local RIM_RING_NAME = "SweepRing"
local MID_RING_NAME = "MidRing"

local RING_CONFIGS: { RingConfig } = {
	{
		Name = RIM_RING_NAME,
		RadiusScale = 0.95,
		YOffset = 0.09,
		Thickness = 8,
		Transparency = 0.04,
		RotationSpeed = -165,
		Phase = 0.7,
		Whiten = 0.6,
		IsSweep = true,
	},
	{
		Name = MID_RING_NAME,
		RadiusScale = 0.7,
		YOffset = 0.12,
		Thickness = 10,
		Transparency = 0.2,
		RotationSpeed = -40,
		Phase = 1.3,
		Whiten = 0.2,
		IsSweep = false,
	},
	{
		Name = "InnerRing",
		RadiusScale = 0.42,
		YOffset = 0.15,
		Thickness = 7,
		Transparency = 0.28,
		RotationSpeed = 68,
		Phase = 2.4,
		Whiten = 0.45,
		IsSweep = false,
	},
}

-- 광점 궤도 패턴 템플릿. 실제 개수는 ceil(PlayerData.Account.AuraPower / 2) 입니다.
local MOTE_TEMPLATES: { MoteConfig } = {
	{ RadiusScale = 0.92, AngularSpeed = 0.55, Height = 0.4, BobAmplitude = 0.25, BobSpeed = 1.6, Phase = 0 },
	{ RadiusScale = 0.72, AngularSpeed = -0.8, Height = 1, BobAmplitude = 0.35, BobSpeed = 1.2, Phase = 1.1 },
	{ RadiusScale = 0.55, AngularSpeed = 1.1, Height = 1.7, BobAmplitude = 0.45, BobSpeed = 1.5, Phase = 2.3 },
	{ RadiusScale = 0.85, AngularSpeed = -0.45, Height = 2.3, BobAmplitude = 0.5, BobSpeed = 1.1, Phase = 3.4 },
	{ RadiusScale = 0.62, AngularSpeed = 0.95, Height = 3, BobAmplitude = 0.55, BobSpeed = 1.35, Phase = 4.6 },
	{ RadiusScale = 0.4, AngularSpeed = -1.3, Height = 3.6, BobAmplitude = 0.6, BobSpeed = 1.7, Phase = 5.5 },
}

local FLOOR_EDGE_FADE = fadeNumberSequence(NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.15),
	NumberSequenceKeypoint.new(0.55, 0.45),
	NumberSequenceKeypoint.new(0.82, 0.78),
	NumberSequenceKeypoint.new(1, 1),
}))

local SOFT_BAND = fadeNumberSequence(NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.55),
	NumberSequenceKeypoint.new(0.5, 0),
	NumberSequenceKeypoint.new(1, 0.55),
}))

local SWEEP_BAND = fadeNumberSequence(NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.4, 1),
	NumberSequenceKeypoint.new(0.5, 0),
	NumberSequenceKeypoint.new(0.6, 1),
	NumberSequenceKeypoint.new(1, 1),
}))

local visuals: { [Player]: AuraVisual } = {}
local unitVisuals: { [Model]: UnitVisual } = {}
local isInitialized = false
local heartbeat: RBXScriptConnection? = nil
local unitElapsed = 0
local effectFolder: Folder? = nil

local function getEffectFolder(): Folder
	if effectFolder ~= nil and effectFolder.Parent ~= nil then
		return effectFolder
	end

	local existing = Workspace:FindFirstChild(EFFECT_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		effectFolder = existing
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = EFFECT_FOLDER_NAME
	folder.Parent = Workspace
	effectFolder = folder
	return folder
end

local function destroyVisual(player: Player)
	local visual = visuals[player]
	if visual == nil then
		return
	end

	visual.Model:Destroy()
	visuals[player] = nil
end

local function createEffectPart(name: string, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Massless = true
	part.Locked = true
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

local function createRing(config: RingConfig, parent: Instance): RingLayer
	local root = createEffectPart(config.Name, parent)
	root.Transparency = 1
	root.Size = Vector3.new(1, RING_PART_THICKNESS, 1)

	local surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "Canvas"
	surfaceGui.Face = Enum.NormalId.Top
	surfaceGui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	surfaceGui.CanvasSize = CANVAS_SIZE
	surfaceGui.LightInfluence = 0
	surfaceGui.Brightness = 1.5
	surfaceGui.Parent = root

	local circle = Instance.new("Frame")
	circle.Name = "Circle"
	circle.BackgroundTransparency = 1
	circle.AnchorPoint = Vector2.new(0.5, 0.5)
	circle.Position = UDim2.fromScale(0.5, 0.5)
	circle.Size = UDim2.fromScale(0.94, 0.94)
	circle.Parent = surfaceGui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = circle

	local stroke = Instance.new("UIStroke")
	stroke.Name = "Stroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Thickness = config.Thickness
	stroke.Transparency = fadeTransparency(config.Transparency)
	stroke.Parent = circle

	local gradient = Instance.new("UIGradient")
	gradient.Name = "Glow"
	gradient.Transparency = if config.IsSweep then SWEEP_BAND else SOFT_BAND
	gradient.Parent = stroke

	return {
		Root = root,
		Stroke = stroke,
		Gradient = gradient,
		Config = config,
	}
end

local function createFloorSoftOverlay(floor: Part): UIGradient
	local surfaceGui = Instance.new("SurfaceGui")
	surfaceGui.Name = "SoftEdge"
	-- Cylinder 축은 X 입니다. Floor 를 Z 90도 회전하면 Right(+X) 가 월드 위를 향합니다.
	surfaceGui.Face = Enum.NormalId.Right
	surfaceGui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	surfaceGui.CanvasSize = CANVAS_SIZE
	surfaceGui.LightInfluence = 0
	surfaceGui.Brightness = 1
	surfaceGui.Parent = floor

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.AnchorPoint = Vector2.new(0.5, 0.5)
	fill.Position = UDim2.fromScale(0.5, 0.5)
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundTransparency = fadeTransparency(0)
	fill.Parent = surfaceGui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = fill

	local gradient = Instance.new("UIGradient")
	gradient.Name = "EdgeFade"
	gradient.Rotation = 0
	gradient.Transparency = FLOOR_EDGE_FADE
	gradient.Parent = fill

	return gradient
end

local function buildMoteConfig(index: number, total: number): MoteConfig
	local template = MOTE_TEMPLATES[((index - 1) % #MOTE_TEMPLATES) + 1]
	local orbitPhase = if total <= 1 then 0 else (index - 1) * (2 * math.pi / total)

	return {
		RadiusScale = template.RadiusScale,
		AngularSpeed = template.AngularSpeed,
		Height = template.Height,
		BobAmplitude = template.BobAmplitude,
		BobSpeed = template.BobSpeed,
		Phase = orbitPhase + template.Phase * 0.15,
	}
end

local function createMote(config: MoteConfig, index: number, parent: Instance): Mote
	local part = createEffectPart(`Mote_{index}`, parent)
	part.Shape = Enum.PartType.Ball
	part.Material = Enum.Material.Neon
	part.Transparency = fadeTransparency(0.15)
	part.Size = Vector3.one * 0.105

	local trailOffset = 0.06 * MOTE_TRAIL_LENGTH_SCALE
	local head = Instance.new("Attachment")
	head.Name = "TrailHead"
	head.Position = Vector3.new(0, trailOffset, 0)
	head.Parent = part

	local tail = Instance.new("Attachment")
	tail.Name = "TrailTail"
	tail.Position = Vector3.new(0, -trailOffset, 0)
	tail.Parent = part

	local trail = Instance.new("Trail")
	trail.Name = "MoteTrail"
	trail.Attachment0 = head
	trail.Attachment1 = tail
	trail.Lifetime = 0.55 * MOTE_TRAIL_LENGTH_SCALE
	trail.MinLength = 0
	trail.FaceCamera = true
	trail.LightEmission = 1
	trail.LightInfluence = 0
	trail.WidthScale = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 0),
	})
	trail.Transparency = fadeNumberSequence(NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.25),
		NumberSequenceKeypoint.new(1, 1),
	}))
	trail.Parent = part

	return {
		Part = part,
		Trail = trail,
		Config = config,
	}
end

local function createRimSparks(parent: BasePart): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "RimSparks"
	emitter.Texture = SPARK_TEXTURE
	emitter.Rate = 24
	emitter.Lifetime = NumberRange.new(0.7, 1.4)
	emitter.Speed = NumberRange.new(1.2, 3.2)
	emitter.SpreadAngle = Vector2.new(12, 12)
	emitter.Acceleration = Vector3.new(0, 2.4, 0)
	emitter.Drag = 1.4
	emitter.RotSpeed = NumberRange.new(-140, 140)
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Shape = Enum.ParticleEmitterShape.Disc
	emitter.ShapeStyle = Enum.ParticleEmitterShapeStyle.Surface
	emitter.ShapeInOut = Enum.ParticleEmitterShapeInOut.Outward
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.35, 0.4),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = fadeNumberSequence(NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.6, 0.4),
		NumberSequenceKeypoint.new(1, 1),
	}))
	emitter.Parent = parent
	return emitter
end

local function createColumn(parent: BasePart): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "RisingColumn"
	emitter.Texture = WISP_TEXTURE
	emitter.Rate = 9
	emitter.Lifetime = NumberRange.new(1.3, 2.1)
	emitter.Speed = NumberRange.new(1.4, 2.8)
	emitter.SpreadAngle = Vector2.new(14, 14)
	emitter.Acceleration = Vector3.new(0, 1.2, 0)
	emitter.Drag = 1.8
	emitter.RotSpeed = NumberRange.new(-45, 45)
	emitter.LightEmission = 0.85
	emitter.LightInfluence = 0
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Shape = Enum.ParticleEmitterShape.Disc
	emitter.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.5),
		NumberSequenceKeypoint.new(0.45, 1.5),
		NumberSequenceKeypoint.new(1, 0.2),
	})
	emitter.Transparency = fadeNumberSequence(NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.78),
		NumberSequenceKeypoint.new(0.5, 0.85),
		NumberSequenceKeypoint.new(1, 1),
	}))
	emitter.Parent = parent
	return emitter
end

local function createCoreFlare(parent: BasePart): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "CoreFlare"
	emitter.Texture = SPARK_TEXTURE
	emitter.Rate = 14
	emitter.Lifetime = NumberRange.new(0.45, 0.9)
	emitter.Speed = NumberRange.new(0.2, 1)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Acceleration = Vector3.new(0, 1.6, 0)
	emitter.Drag = 2.6
	emitter.RotSpeed = NumberRange.new(-180, 180)
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Shape = Enum.ParticleEmitterShape.Sphere
	emitter.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.05),
		NumberSequenceKeypoint.new(0.4, 0.32),
		NumberSequenceKeypoint.new(1, 0),
	})
	emitter.Transparency = fadeNumberSequence(NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(0.65, 0.55),
		NumberSequenceKeypoint.new(1, 1),
	}))
	emitter.Parent = parent
	return emitter
end

local function findRingRoot(rings: { RingLayer }, name: string): Part
	for _, ring in rings do
		if ring.Config.Name == name then
			return ring.Root
		end
	end

	return rings[1].Root
end

local function createVisual(player: Player): AuraVisual
	local model = Instance.new("Model")
	model.Name = `Aura_{player.UserId}`
	model.Parent = getEffectFolder()

	local floor = createEffectPart("FloorGlow", model)
	floor.Shape = Enum.PartType.Cylinder
	floor.Material = Enum.Material.Neon
	floor.Transparency = fadeTransparency(0.93)
	local floorGradient = createFloorSoftOverlay(floor)

	local core = createEffectPart("Core", model)
	core.Transparency = 1
	core.Size = Vector3.one

	local rings: { RingLayer } = {}
	for _, config in RING_CONFIGS do
		table.insert(rings, createRing(config, model))
	end

	local light = Instance.new("PointLight")
	light.Name = "AuraLight"
	light.Brightness = 1.1 * OPACITY_SCALE
	light.Shadows = false
	light.Parent = core

	local visual: AuraVisual = {
		Model = model,
		Floor = floor,
		Core = core,
		Rings = rings,
		Motes = {},
		RimSparks = createRimSparks(findRingRoot(rings, RIM_RING_NAME)),
		Column = createColumn(findRingRoot(rings, MID_RING_NAME)),
		CoreFlare = createCoreFlare(core),
		FloorGradient = floorGradient,
		Light = light,
		Radius = 0,
		MoteCount = 0,
		Color = nil,
		GroundY = 0,
		LastGroundCheck = 0,
	}

	visuals[player] = visual
	return visual
end

local function syncMoteCount(visual: AuraVisual, auraPower: number, color: Color3?)
	local targetCount = math.max(0, math.ceil(auraPower / 2))
	if visual.MoteCount == targetCount then
		return
	end

	while #visual.Motes > targetCount do
		local mote = table.remove(visual.Motes)
		if mote ~= nil then
			mote.Part:Destroy()
		end
	end

	while #visual.Motes < targetCount do
		local index = #visual.Motes + 1
		local config = buildMoteConfig(index, targetCount)
		table.insert(visual.Motes, createMote(config, index, visual.Model))
	end

	visual.MoteCount = targetCount

	if color ~= nil then
		for _, mote in visual.Motes do
			mote.Part.Color = color
			mote.Trail.Color = ColorSequence.new(color)
		end
	end

	if visual.Radius > 0 then
		local moteSize = math.clamp(visual.Radius * 0.055, 0.22, 0.6) * MOTE_SIZE_SCALE
		for _, mote in visual.Motes do
			mote.Part.Size = Vector3.one * moteSize
		end
	end
end

local function applyRadius(visual: AuraVisual, radius: number)
	if visual.Radius == radius then
		return
	end

	visual.Radius = radius

	local diameter = radius * 2
	visual.Floor.Size = Vector3.new(FLOOR_THICKNESS, diameter, diameter)

	for _, ring in visual.Rings do
		local ringDiameter = diameter * ring.Config.RadiusScale
		ring.Root.Size = Vector3.new(ringDiameter, RING_PART_THICKNESS, ringDiameter)
	end

	local moteSize = math.clamp(radius * 0.055, 0.22, 0.6) * MOTE_SIZE_SCALE
	for _, mote in visual.Motes do
		mote.Part.Size = Vector3.one * moteSize
	end

	visual.RimSparks.Rate = math.clamp(radius * 2.6, 14, 44)
	visual.Column.Rate = math.clamp(radius * 0.9, 6, 16)
	visual.Light.Range = math.clamp(radius * 1.3, 8, 40)
end

local function applyColor(visual: AuraVisual, color: Color3)
	if visual.Color == color then
		return
	end

	visual.Color = color

	local bright = color:Lerp(WHITE, 0.6)
	local glowSequence = ColorSequence.new({
		ColorSequenceKeypoint.new(0, color),
		ColorSequenceKeypoint.new(0.5, bright),
		ColorSequenceKeypoint.new(1, color),
	})

	visual.Floor.Color = color
	if visual.FloorGradient ~= nil then
		visual.FloorGradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, color),
			ColorSequenceKeypoint.new(0.65, bright),
			ColorSequenceKeypoint.new(1, color:Lerp(WHITE, 0.85)),
		})
	end
	visual.Light.Color = color

	for _, ring in visual.Rings do
		ring.Stroke.Color = color:Lerp(WHITE, ring.Config.Whiten)
		ring.Gradient.Color = glowSequence
	end

	for _, mote in visual.Motes do
		mote.Part.Color = color
		mote.Trail.Color = ColorSequence.new(color)
	end

	visual.RimSparks.Color = ColorSequence.new(bright, color)
	visual.Column.Color = ColorSequence.new(color, bright)
	visual.CoreFlare.Color = ColorSequence.new(WHITE, color)
end

local function animate(visual: AuraVisual, center: Vector3, now: number)
	visual.Floor.CFrame = CFrame.new(center + Vector3.new(0, FLOOR_Y_OFFSET, 0))
		* CFrame.Angles(0, 0, math.rad(90))
	visual.Core.CFrame = CFrame.new(center + Vector3.new(0, CORE_Y_OFFSET, 0))
	visual.Light.Brightness = (1.1 + 0.35 * math.sin(now * 1.8)) * OPACITY_SCALE

	for _, ring in visual.Rings do
		local config = ring.Config
		local pulse = math.sin(now * PULSE_SPEED + config.Phase)

		ring.Root.CFrame = CFrame.new(center + Vector3.new(0, config.YOffset, 0))
		ring.Gradient.Rotation = (now * config.RotationSpeed * ROTATION_SPEED_SCALE) % 360
		ring.Stroke.Thickness = config.Thickness * (1 + 0.12 * pulse)
		ring.Stroke.Transparency = math.clamp(
			fadeTransparency(config.Transparency) + fadeTransparency(0.08 * math.abs(pulse)),
			0,
			1
		)
	end

	for _, mote in visual.Motes do
		local config = mote.Config
		local angle = now * config.AngularSpeed * ROTATION_SPEED_SCALE + config.Phase
		local orbitRadius = visual.Radius * config.RadiusScale
		local height = config.Height + config.BobAmplitude * math.sin(now * config.BobSpeed + config.Phase)

		mote.Part.CFrame = CFrame.new(
			center.X + math.cos(angle) * orbitRadius,
			center.Y + height,
			center.Z + math.sin(angle) * orbitRadius
		)
	end
end

local function raycastGroundY(origin: Vector3, include: { Instance }): number?
	if #include == 0 then
		return nil
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = include
	local result = Workspace:Raycast(origin, Vector3.new(0, -GROUND_RAY_DISTANCE, 0), params)
	return if result ~= nil then result.Position.Y else nil
end

local function getGroundY(root: BasePart, visual: AuraVisual, now: number): number
	if now - visual.LastGroundCheck < GROUND_CHECK_INTERVAL then
		return visual.GroundY
	end

	visual.LastGroundCheck = now

	local origin = root.Position + Vector3.new(0, GROUND_RAY_HEIGHT, 0)
	-- Game Place 에서는 장식 메시가 아니라 실제 보행 바닥만 사용합니다.
	-- Area 비주얼을 맞추면 위치에 따라 오오라 높이가 들뜨거나 파묻힙니다.
	local groundPart = MapLayoutUtil.getGroundPart(1)
	if groundPart ~= nil then
		local gameplayY = raycastGroundY(origin, { groundPart })
		if gameplayY ~= nil then
			visual.GroundY = gameplayY
			return gameplayY
		end
	end

	local excluded: { Instance } = { getEffectFolder() }
	local units = Workspace:FindFirstChild("Units")
	if units ~= nil then
		table.insert(excluded, units)
	end
	local map = Workspace:FindFirstChild(MapLayoutUtil.MAP_NAME)
	if map ~= nil then
		local areaVisuals = map:FindFirstChild("AreaVisuals")
		if areaVisuals ~= nil then
			table.insert(excluded, areaVisuals)
		end
	end
	for _, player in Players:GetPlayers() do
		if player.Character ~= nil then
			table.insert(excluded, player.Character)
		end
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excluded
	params.IgnoreWater = false

	local result = Workspace:Raycast(origin, Vector3.new(0, -GROUND_RAY_DISTANCE, 0), params)
	visual.GroundY = if result ~= nil then result.Position.Y else root.Position.Y - 3
	return visual.GroundY
end

local function resolvePlayerAura(player: Player): (Enums.AuraType?, number?)
	local auraTypeValue = player:GetAttribute("AuraType")
	local auraPowerValue = player:GetAttribute("AuraPower")
	local stats = if typeof(auraPowerValue) == "number" then AuraPowerData.getAuraPower(auraPowerValue) else nil
	if player == Players.LocalPlayer and (typeof(auraTypeValue) ~= "string" or Enums.parseAuraType(auraTypeValue) == nil or stats == nil) then
		local data = PlayerDataController.get()
		if data ~= nil then
			auraTypeValue = data.Account.AuraType
			auraPowerValue = data.Account.AuraPower
			stats = if typeof(auraPowerValue) == "number" then AuraPowerData.getAuraPower(auraPowerValue) else nil
		end
	end
	local auraType: Enums.AuraType? = if typeof(auraTypeValue) == "string" then Enums.parseAuraType(auraTypeValue) else nil
	if auraType == nil or typeof(auraPowerValue) ~= "number" or stats == nil or stats.Radius <= 0 then
		return nil, nil
	end
	return auraType, auraPowerValue
end

local function updatePlayerVisual(player: Player, now: number)
	local character = player.Character
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	local auraType, auraPowerValue = resolvePlayerAura(player)
	if root == nil or not root:IsA("BasePart") or auraType == nil or auraPowerValue == nil then
		destroyVisual(player)
		return
	end

	local powerStats = AuraPowerData.getAuraPower(auraPowerValue)
	local auraStats = AuraData.getAura(auraType :: Enums.AuraType)
	if powerStats == nil or powerStats.Radius <= 0 or auraStats == nil then
		destroyVisual(player)
		return
	end

	local visual = visuals[player] or createVisual(player)
	local auraPower = math.floor(auraPowerValue)
	local color = auraStats.Color

	syncMoteCount(visual, auraPower, color)
	applyRadius(visual, powerStats.Radius)
	applyColor(visual, color)

	local groundY = getGroundY(root, visual, now)
	animate(visual, Vector3.new(root.Position.X, groundY, root.Position.Z), now)
end

local function onRenderStep()
	local now = os.clock()
	local seen: { [Player]: boolean } = {}

	for _, player in Players:GetPlayers() do
		seen[player] = true
		updatePlayerVisual(player, now)
	end

	for player in visuals do
		if not seen[player] then
			destroyVisual(player)
		end
	end
end

local function removeUnit(model: Model)
	local visual = unitVisuals[model]
	if visual == nil then
		return
	end
	for _, emitter in visual.Emitters do
		if emitter ~= nil then
			CombatVFXUtil.releaseEmitter(emitter, true)
		end
	end
	if visual.Indicator ~= nil then
		visual.Indicator:Destroy()
	end
	for _, child in visual.Attachment:GetChildren() do
		if child:IsA("ParticleEmitter") then
			child.Parent = nil
		end
	end
	visual.Attachment:Destroy()
	unitVisuals[model] = nil
end

local function getUnitAttachment(model: Model): Attachment?
	local head = model:FindFirstChild("Head")
	local root: BasePart? = if head ~= nil and head:IsA("BasePart") then head else nil
	if root == nil then
		local humanoidRoot = model:FindFirstChild("HumanoidRootPart")
		if humanoidRoot ~= nil and humanoidRoot:IsA("BasePart") then
			root = humanoidRoot
		end
	end
	if root == nil then
		root = model.PrimaryPart
	end
	if root == nil then
		return nil
	end
	local origin = Instance.new("Attachment")
	origin.Name = "CombatAuraOrigin"
	origin.Parent = root
	origin.WorldCFrame = CFrame.new(root.Position + Vector3.new(0, VFXData.Aura[Enums.ElementTypes.None].OffsetY, 0))
	return origin
end

local function syncUnitIndicator(visual: UnitVisual, types: { string })
	local indicator = visual.Indicator
	if indicator == nil then
		local gui = Instance.new("BillboardGui")
		gui.Name = "CombatAuraBuffs"
		gui.Adornee = visual.Attachment
		gui.Size = UDim2.fromOffset(104, 24)
		gui.StudsOffsetWorldSpace = Vector3.new(0, 0.5, 0)
		gui.AlwaysOnTop = false
		gui.MaxDistance = 180
		gui.Parent = visual.Attachment
		visual.Indicator = gui
		indicator = gui
	end

	local billboard = indicator :: BillboardGui
	billboard.Enabled = #types > 0
	for index = 1, 4 do
		local name = tostring(index)
		local icon = billboard:FindFirstChild(name) :: ImageLabel?
		if icon == nil then
			local image = Instance.new("ImageLabel")
			image.Name = name
			image.Size = UDim2.fromOffset(24, 24)
			image.BorderSizePixel = 0
			image.BackgroundTransparency = 0.75
			image.BackgroundColor3 = Color3.new(0, 0, 0)
			image.ScaleType = Enum.ScaleType.Fit
			image.Parent = billboard
			icon = image
		end
		local auraType = types[index]
		local aura = if auraType ~= nil then AuraData.getAura(auraType :: Enums.AuraType) else nil
		local slot = icon :: ImageLabel
		slot.Visible = aura ~= nil
		if aura ~= nil and auraType ~= nil then
			slot.Position = UDim2.fromOffset((104 - math.min(#types, 4) * 26) / 2 + (index - 1) * 26, 0)
			local element = VFXData.AuraBinding[auraType :: Enums.AuraType].ElementType
			local preset = VFXData.Particle[VFXData.Aura[element :: Enums.ElementType].ParticlePresetId]
			slot.Image = CombatVFXUtil.asset(preset.ParticleTextureAssetId)
			slot.ImageColor3 = aura.Color
			slot:SetAttribute("AuraType", auraType)
		end
	end
end

local function syncUnit(model: Model, types: { string })
	local visual: UnitVisual? = unitVisuals[model]
	if visual ~= nil and visual.InstanceId ~= model:GetAttribute("InstanceId") then
		removeUnit(model)
		visual = nil
	end
	if visual == nil and #types > 0 then
		local origin = getUnitAttachment(model)
		if origin == nil then
			return
		end
		local newVisual: UnitVisual = {
			Attachment = origin,
			Emitters = {},
			Active = {},
			InstanceId = model:GetAttribute("InstanceId"),
		}
		unitVisuals[model] = newVisual
		visual = newVisual
	end
	if visual == nil then
		return
	end
	syncUnitIndicator(visual, types)
	local desired: { [string]: boolean } = {}
	for index, value in types do
		if index > 4 then
			break
		end
		local auraType = Enums.parseAuraType(value)
		if auraType == nil then
			continue
		end
		local typedAura: Enums.AuraType = auraType :: Enums.AuraType
		desired[typedAura] = true
		local emitter = visual.Emitters[typedAura]
		if emitter == nil then
			local binding = VFXData.AuraBinding[typedAura]
			local row = VFXData.Aura[binding.ElementType :: Enums.ElementType]
			local aura = AuraData.getAura(typedAura)
			assert(aura ~= nil, "Missing AuraData")
			visual.Emitters[typedAura] = CombatVFXUtil.acquireEmitter(visual.Attachment, row.ParticlePresetId, row.Rate, aura.Color)
		elseif not visual.Active[typedAura] then
			local row = VFXData.Aura[VFXData.AuraBinding[typedAura].ElementType :: Enums.ElementType]
			CombatVFXUtil.startEmitter(emitter, row.Rate)
		end
		visual.Active[typedAura] = true
	end
	for auraType, emitter in visual.Emitters do
		if not desired[auraType] and visual.Active[auraType] and emitter ~= nil then
			CombatVFXUtil.stopEmitter(emitter)
			visual.Active[auraType] = nil
		end
	end
end

local function updateUnits()
	local seen: { [Model]: boolean } = {}
	local matchState = ReplicatedStorage:FindFirstChild("MatchState")
	local ended = matchState ~= nil and matchState:GetAttribute("MatchPhase") == Enums.MatchPhase.Ended
	if ended then
		for model in unitVisuals do
			removeUnit(model)
		end
		return
	end
	local units = Workspace:FindFirstChild("Units")
	if units ~= nil then
		for _, child in units:GetChildren() do
			if child:IsA("Model") and child:GetAttribute("UnitState") ~= Enums.UnitState.Dead then
				seen[child] = true
				local value = child:GetAttribute("AuraTypes")
				syncUnit(child, if typeof(value) == "string" and value ~= "" then string.split(value, "|") else {})
			end
		end
	end
	for model, visual in unitVisuals do
		if not seen[model] or not visual.Attachment:IsDescendantOf(model) then
			removeUnit(model)
		elseif next(visual.Emitters) == nil and #visual.Attachment:GetChildren() == 0 then
			removeUnit(model)
		end
	end
end

function AuraEffectController.clear()
	for player in visuals do
		destroyVisual(player)
	end
	for model in unitVisuals do
		removeUnit(model)
	end
end

function AuraEffectController.init()
	if isInitialized then
		return
	end
	isInitialized = true
	RunService:BindToRenderStep(RENDER_STEP_NAME, Enum.RenderPriority.Character.Value + 1, onRenderStep)
	heartbeat = RunService.Heartbeat:Connect(function(dt)
		unitElapsed += dt
		if unitElapsed >= 0.1 then
			unitElapsed = 0
			updateUnits()
		end
	end)
end

function AuraEffectController.destroy()
	if isInitialized then
		RunService:UnbindFromRenderStep(RENDER_STEP_NAME)
	end
	if heartbeat ~= nil then
		heartbeat:Disconnect()
		heartbeat = nil
	end
	isInitialized = false
	unitElapsed = 0
	AuraEffectController.clear()
end

return AuraEffectController
