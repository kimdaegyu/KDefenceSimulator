--!strict
--[[
	WorldVFXUtil
	역할: 월드 좌표에 재생하는 공용 파티클 이펙트를 생성합니다.
	      크기는 UnitModelDataSheet.Scale 을 그대로 배율로 사용합니다.
]]

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))

local WorldVFXUtil = {}

local FOLDER_NAME = "ClientWorldVFX"
local TEXTURE_FIRE = "rbxasset://textures/particles/fire_main.dds"
local TEXTURE_SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local TEXTURE_SPARK = "rbxasset://textures/particles/sparkles_main.dds"
local TOWER_DESTROY_SIZE_FACTOR = 0.5

local folder: Folder? = nil
local decorativeMultiplier = 1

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

local function resolveScale(scale: number): number
	if scale ~= scale or scale <= 0 then
		return 1
	end
	return math.clamp(scale, 0.25, 8)
end

local function emitCount(baseCount: number, scale: number): number
	local count = math.floor(baseCount * scale * decorativeMultiplier + 0.5)
	if decorativeMultiplier >= 1 then
		return math.max(1, count)
	end
	return math.max(0, count)
end

function WorldVFXUtil.setDecorativeMultiplier(multiplier: number)
	if multiplier ~= multiplier or multiplier < 0 then
		return
	end
	decorativeMultiplier = multiplier
end

local function makeAnchor(name: string, position: Vector3): BasePart
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Size = Vector3.new(0.2, 0.2, 0.2)
	part.CFrame = CFrame.new(position)
	part.Parent = getFolder()
	return part
end

local function configureBurstEmitter(emitter: ParticleEmitter)
	emitter.Rate = 0
	emitter.Enabled = true
	emitter.LockedToPart = false
	emitter.LightInfluence = 0
	emitter.ZOffset = 1
end

function WorldVFXUtil.playTowerDestroy(position: Vector3, scale: number)
	local colors = ColorConstants.VFX.TowerDestroy
	local s = resolveScale(scale) * TOWER_DESTROY_SIZE_FACTOR
	local duration = 1.35
	local anchor = makeAnchor("TowerDestroy", position)

	local light = Instance.new("PointLight")
	light.Name = "FlashLight"
	light.Color = colors.FlashLight
	light.Brightness = 6
	light.Range = 24 * s
	light.Parent = anchor
	TweenService:Create(light, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Brightness = 0,
		Range = 10 * s,
	}):Play()

	local flash = Instance.new("Part")
	flash.Name = "ExplosionFlash"
	flash.Shape = Enum.PartType.Ball
	flash.Material = Enum.Material.Neon
	flash.Color = colors.ExplosionFlash
	flash.Anchored = true
	flash.CanCollide = false
	flash.CanQuery = false
	flash.CanTouch = false
	flash.CastShadow = false
	flash.Transparency = 0.15
	flash.Size = Vector3.new(2.2 * s, 2.2 * s, 2.2 * s)
	flash.CFrame = CFrame.new(position)
	flash.Parent = getFolder()
	TweenService:Create(flash, TweenInfo.new(0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(11 * s, 11 * s, 11 * s),
		Transparency = 1,
	}):Play()

	local shockwave = Instance.new("Part")
	shockwave.Name = "ExplosionShockwave"
	shockwave.Shape = Enum.PartType.Cylinder
	shockwave.Material = Enum.Material.Neon
	shockwave.Color = colors.ExplosionShockwave
	shockwave.Anchored = true
	shockwave.CanCollide = false
	shockwave.CanQuery = false
	shockwave.CanTouch = false
	shockwave.CastShadow = false
	shockwave.Transparency = 0.35
	shockwave.Size = Vector3.new(0.35, 2.4 * s, 2.4 * s)
	shockwave.CFrame = CFrame.new(position) * CFrame.Angles(0, 0, math.rad(90))
	shockwave.Parent = getFolder()
	TweenService:Create(shockwave, TweenInfo.new(0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.12, 18 * s, 18 * s),
		Transparency = 1,
	}):Play()

	local fire = Instance.new("ParticleEmitter")
	configureBurstEmitter(fire)
	fire.Name = "FireBurst"
	fire.Texture = TEXTURE_FIRE
	fire.Lifetime = NumberRange.new(0.35, 0.75)
	fire.Speed = NumberRange.new(14 * s, 32 * s)
	fire.SpreadAngle = Vector2.new(180, 180)
	fire.Drag = 2.2
	fire.Acceleration = Vector3.new(0, 8 * s, 0)
	fire.LightEmission = 0.85
	fire.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.5 * s),
		NumberSequenceKeypoint.new(0.35, 3.2 * s),
		NumberSequenceKeypoint.new(1, 0.2 * s),
	})
	fire.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.55, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	fire.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, colors.FireStart),
		ColorSequenceKeypoint.new(0.35, colors.FireMid),
		ColorSequenceKeypoint.new(1, colors.FireEnd),
	})
	fire.Parent = anchor
	fire:Emit(emitCount(48, s))

	local smoke = Instance.new("ParticleEmitter")
	configureBurstEmitter(smoke)
	smoke.Name = "SmokeBurst"
	smoke.Texture = TEXTURE_SMOKE
	smoke.Lifetime = NumberRange.new(0.7, 1.2)
	smoke.Speed = NumberRange.new(6 * s, 14 * s)
	smoke.SpreadAngle = Vector2.new(180, 180)
	smoke.Drag = 1.4
	smoke.Acceleration = Vector3.new(0, 10 * s, 0)
	smoke.LightEmission = 0.05
	smoke.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 2.2 * s),
		NumberSequenceKeypoint.new(0.45, 5.5 * s),
		NumberSequenceKeypoint.new(1, 7 * s),
	})
	smoke.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(0.55, 0.55),
		NumberSequenceKeypoint.new(1, 1),
	})
	smoke.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, colors.SmokeStart),
		ColorSequenceKeypoint.new(1, colors.SmokeEnd),
	})
	smoke.Parent = anchor
	smoke:Emit(emitCount(26, s))

	local sparks = Instance.new("ParticleEmitter")
	configureBurstEmitter(sparks)
	sparks.Name = "SparkBurst"
	sparks.Texture = TEXTURE_SPARK
	sparks.Lifetime = NumberRange.new(0.25, 0.55)
	sparks.Speed = NumberRange.new(22 * s, 48 * s)
	sparks.SpreadAngle = Vector2.new(180, 180)
	sparks.Drag = 3
	sparks.Acceleration = Vector3.new(0, -20, 0)
	sparks.LightEmission = 1
	sparks.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35 * s),
		NumberSequenceKeypoint.new(1, 0.05 * s),
	})
	sparks.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.7, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	sparks.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, colors.SparkStart),
		ColorSequenceKeypoint.new(1, colors.SparkEnd),
	})
	sparks.Parent = anchor
	sparks:Emit(emitCount(32, s))

	Debris:AddItem(flash, 0.45)
	Debris:AddItem(shockwave, 0.7)
	Debris:AddItem(anchor, duration + 0.2)
end

function WorldVFXUtil.playUnitDestroy(position: Vector3, scale: number)
	local colors = ColorConstants.VFX.UnitDestroy
	local s = resolveScale(scale)
	local duration = 0.95
	local anchor = makeAnchor("UnitDestroy", position)

	local light = Instance.new("PointLight")
	light.Name = "VanishLight"
	light.Color = colors.VanishLight
	light.Brightness = 2.4
	light.Range = 10 * s
	light.Parent = anchor
	TweenService:Create(light, TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Brightness = 0,
		Range = 3 * s,
	}):Play()

	local glow = Instance.new("Part")
	glow.Name = "VanishGlow"
	glow.Shape = Enum.PartType.Ball
	glow.Material = Enum.Material.Neon
	glow.Color = colors.VanishGlow
	glow.Anchored = true
	glow.CanCollide = false
	glow.CanQuery = false
	glow.CanTouch = false
	glow.CastShadow = false
	glow.Transparency = 0.25
	glow.Size = Vector3.new(2.4 * s, 2.4 * s, 2.4 * s)
	glow.CFrame = CFrame.new(position)
	glow.Parent = getFolder()
	TweenService:Create(glow, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		Size = Vector3.new(0.4 * s, 0.4 * s, 0.4 * s),
		Transparency = 1,
	}):Play()

	local ring = Instance.new("Part")
	ring.Name = "VanishRing"
	ring.Shape = Enum.PartType.Cylinder
	ring.Material = Enum.Material.Neon
	ring.Color = colors.VanishRing
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.CastShadow = false
	ring.Transparency = 0.4
	ring.Size = Vector3.new(0.18, 1.6 * s, 1.6 * s)
	ring.CFrame = CFrame.new(position) * CFrame.Angles(0, 0, math.rad(90))
	ring.Parent = getFolder()
	TweenService:Create(ring, TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.08, 7 * s, 7 * s),
		Transparency = 1,
	}):Play()

	local motes = Instance.new("ParticleEmitter")
	configureBurstEmitter(motes)
	motes.Name = "VanishMotes"
	motes.Texture = TEXTURE_SPARK
	motes.Lifetime = NumberRange.new(0.45, 0.85)
	motes.Speed = NumberRange.new(2 * s, 7 * s)
	motes.SpreadAngle = Vector2.new(80, 80)
	motes.EmissionDirection = Enum.NormalId.Top
	motes.Drag = 1.2
	motes.Acceleration = Vector3.new(0, 14 * s, 0)
	motes.LightEmission = 0.9
	motes.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.45 * s),
		NumberSequenceKeypoint.new(0.4, 0.7 * s),
		NumberSequenceKeypoint.new(1, 0.05 * s),
	})
	motes.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.65, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	motes.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, colors.MoteStart),
		ColorSequenceKeypoint.new(0.5, colors.MoteMid),
		ColorSequenceKeypoint.new(1, colors.MoteEnd),
	})
	motes.Parent = anchor
	motes:Emit(emitCount(22, s))

	local dust = Instance.new("ParticleEmitter")
	configureBurstEmitter(dust)
	dust.Name = "VanishDust"
	dust.Texture = TEXTURE_SMOKE
	dust.Lifetime = NumberRange.new(0.4, 0.75)
	dust.Speed = NumberRange.new(1.5 * s, 5 * s)
	dust.SpreadAngle = Vector2.new(180, 180)
	dust.Drag = 2
	dust.Acceleration = Vector3.new(0, 6 * s, 0)
	dust.LightEmission = 0.35
	dust.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.1 * s),
		NumberSequenceKeypoint.new(0.5, 2.2 * s),
		NumberSequenceKeypoint.new(1, 2.8 * s),
	})
	dust.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.45),
		NumberSequenceKeypoint.new(0.55, 0.7),
		NumberSequenceKeypoint.new(1, 1),
	})
	dust.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, colors.DustStart),
		ColorSequenceKeypoint.new(1, colors.DustEnd),
	})
	dust.Parent = anchor
	dust:Emit(emitCount(12, s))

	Debris:AddItem(glow, 0.55)
	Debris:AddItem(ring, 0.6)
	Debris:AddItem(anchor, duration + 0.15)
end

return WorldVFXUtil
