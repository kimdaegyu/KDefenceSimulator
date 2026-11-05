--!strict
-- Client-only rendering, quality and bounded pools shared by existing controllers.
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local Shared = script.Parent.Parent
local Enums = require(Shared:WaitForChild("Enums"))
local ProjectileEnums = require(Shared:WaitForChild("ProjectileEnums"))
local SettingsRules = require(Shared:WaitForChild("SettingsRules"))
local VFXData = require(Shared:WaitForChild("Data"):WaitForChild("VFXData"))

local CombatVFXUtil = {}
local quality: Enums.VFXQuality = if UserInputService.TouchEnabled then Enums.VFXQualities.Low else Enums.VFXQualities.High
local reducedDecorative = false
local trailIntent: { [Trail]: boolean } = {}
-- Initial safety budgets, to be tuned on mobile. Core/trail/ground/flash are never distance-culled.
local MAX_CONTINUOUS = 512
local MAX_BURSTS = 64
local MAX_POOL = 64
local PARTICLE_DISTANCE = 250
local continuous: { [ParticleEmitter]: number } = {}
local continuousCount = 0
local emitterPool: { ParticleEmitter } = {}
local burstPool: { Part } = {}
local groundPool: { Part } = {}
type Lease = { EndTime: number, Release: () -> (), Tweens: { Tween } }
local leases: { Lease } = {}
local burstCount = 0
local effectFolder: Folder? = nil
local heartbeat: RBXScriptConnection? = nil

local function folder(): Folder
	assert(RunService:IsClient(), "CombatVFXUtil is client-only")
	if effectFolder == nil then
		local created = Instance.new("Folder")
		created.Name = "ClientCombatVFX"
		created.Parent = Workspace
		effectFolder = created
	end
	return effectFolder :: Folder
end

local function schedule(seconds: number, release: () -> (), tweens: { Tween }?)
	table.insert(leases, { EndTime = Workspace:GetServerTimeNow() + seconds, Release = release, Tweens = tweens or {} })
	if heartbeat ~= nil then return end
	heartbeat = RunService.Heartbeat:Connect(function()
		local now = Workspace:GetServerTimeNow()
		for i = #leases, 1, -1 do
			local lease = leases[i]
			if now >= lease.EndTime then
				table.remove(leases, i)
				for _, tween in lease.Tweens do tween:Cancel() end
				lease.Release()
			end
		end
		if #leases == 0 and heartbeat ~= nil then
			heartbeat:Disconnect()
			heartbeat = nil
		end
	end)
end

local function nearCamera(position: Vector3): boolean
	local camera = Workspace.CurrentCamera
	return camera == nil or (camera.CFrame.Position - position).Magnitude <= PARTICLE_DISTANCE
end

function CombatVFXUtil.sequence(first: number, last: number): NumberSequence
	return NumberSequence.new({ NumberSequenceKeypoint.new(0, first), NumberSequenceKeypoint.new(1, last) })
end

function CombatVFXUtil.asset(id: string): string
	return if id == "" then "" else "rbxassetid://" .. id
end

function CombatVFXUtil.getQuality(): Enums.VFXQuality
	return quality
end

local function particleRateMultiplier(): number
	local multiplier = VFXData.Quality[quality].ParticleRateMultiplier
	return SettingsRules.decorativeRate(multiplier, reducedDecorative)
end

function CombatVFXUtil.setQuality(value: Enums.VFXQuality)
	assert(Enums.parseVFXQuality(value) ~= nil, "Invalid VFXQuality")
	quality = value
	for emitter, rate in continuous do
		emitter.Rate = rate * particleRateMultiplier()
	end
end

function CombatVFXUtil.burstCount(base: number): number
	local qualityCount = if base <= 0 then 0 else math.max(1, math.floor(base * VFXData.Quality[quality].BurstCountMultiplier + 0.5))
	return SettingsRules.applyDecorativeCount(qualityCount, reducedDecorative)
end

function CombatVFXUtil.setReducedDecorative(enabled: boolean)
	reducedDecorative = enabled
	for emitter, rate in continuous do
		emitter.Rate = rate * particleRateMultiplier()
	end
	for trail, intended in trailIntent do
		if trail.Parent == nil then
			trailIntent[trail] = nil
		else
			trail.Enabled = intended and not reducedDecorative
		end
	end
end

function CombatVFXUtil.configureEmitter(emitter: ParticleEmitter, presetId: string, colorOverride: Color3?)
	local preset = VFXData.Particle[presetId]
	local color = VFXData.Element[preset.ElementType]
	emitter.Enabled = false
	emitter.Rate = 0
	emitter:Clear()
	emitter.Texture = CombatVFXUtil.asset(preset.ParticleTextureAssetId)
	emitter.Color = ColorSequence.new(colorOverride or color.Color, colorOverride or color.AccentColor)
	emitter.Lifetime = NumberRange.new(preset.LifetimeMin, preset.LifetimeMax)
	emitter.Speed = NumberRange.new(preset.SpeedMin, preset.SpeedMax)
	emitter.Rotation = NumberRange.new(preset.RotationMin, preset.RotationMax)
	emitter.RotSpeed = NumberRange.new(preset.RotSpeedMin, preset.RotSpeedMax)
	emitter.Size = CombatVFXUtil.sequence(preset.SizeStart, preset.SizeEnd)
	emitter.Transparency = CombatVFXUtil.sequence(preset.TransparencyStart, preset.TransparencyEnd)
	emitter.Acceleration = Vector3.new(0, preset.AccelerationY, 0)
	emitter.Drag = preset.Drag
	emitter.SpreadAngle = Vector2.new(preset.SpreadAngleX, preset.SpreadAngleY)
	emitter.LightEmission = preset.LightEmission
	emitter.LightInfluence = 0
	emitter.Brightness = 1
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Orientation = Enum.ParticleOrientation.FacingCamera
	emitter.VelocityInheritance = 0
	emitter.LockedToPart = false
	emitter.WindAffectsDrag = false
	emitter.TimeScale = 1
	emitter.FlipbookLayout = Enum.ParticleFlipbookLayout.None
end

function CombatVFXUtil.startEmitter(emitter: ParticleEmitter, baseRate: number)
	if continuous[emitter] ~= nil then CombatVFXUtil.stopEmitter(emitter) end
	if emitter.Texture == "" or continuousCount >= MAX_CONTINUOUS then return end
	local parent = emitter.Parent
	if parent ~= nil and parent:IsA("Attachment") and not nearCamera(parent.WorldPosition) then return end
	continuous[emitter] = baseRate
	continuousCount += 1
	emitter.Rate = baseRate * particleRateMultiplier()
	emitter.Enabled = true
end

function CombatVFXUtil.stopEmitter(emitter: ParticleEmitter): number
	if continuous[emitter] ~= nil then
		continuous[emitter] = nil
		continuousCount -= 1
	end
	emitter.Enabled = false
	emitter.Rate = 0
	return emitter.Lifetime.Max
end

function CombatVFXUtil.acquireEmitter(parent: Attachment, presetId: string, rate: number, color: Color3?): ParticleEmitter
	local emitter = table.remove(emitterPool) or Instance.new("ParticleEmitter")
	emitter.Name = "CombatParticle"
	CombatVFXUtil.configureEmitter(emitter, presetId, color)
	emitter.Parent = parent
	CombatVFXUtil.startEmitter(emitter, rate)
	return emitter
end

function CombatVFXUtil.releaseEmitter(emitter: ParticleEmitter, immediate: boolean?)
	local lifetime = CombatVFXUtil.stopEmitter(emitter)
	local function release()
		if emitter.Parent == nil then emitter:Destroy(); return end
		emitter:Clear()
		emitter.Parent = nil
		if #emitterPool < MAX_POOL then table.insert(emitterPool, emitter) else emitter:Destroy() end
	end
	-- A destroyed model destroys descendants too; never put a destroyed emitter back in the pool.
	if emitter.Parent == nil then emitter:Destroy(); return end
	if immediate then release() else schedule(lifetime, release) end
end

local function attachment(part: BasePart, name: string): Attachment
	local existing = part:FindFirstChild(name)
	if existing ~= nil and existing:IsA("Attachment") then return existing end
	local created = Instance.new("Attachment")
	created.Name = name
	created.Parent = part
	return created
end

local function scaledTrailAnchor(part: BasePart, name: string, fallback: Vector3, scale: number): Attachment
	local existing = part:FindFirstChild(name)
	local host: Attachment
	if existing ~= nil and existing:IsA("Attachment") then
		host = existing
	else
		host = Instance.new("Attachment")
		host.Name = name
		host.Position = fallback
		host.Parent = part
	end
	if host:GetAttribute("BasePositionX") == nil then
		host:SetAttribute("BasePositionX", host.Position.X)
		host:SetAttribute("BasePositionY", host.Position.Y)
		host:SetAttribute("BasePositionZ", host.Position.Z)
	end
	host.Position = Vector3.new(
		(host:GetAttribute("BasePositionX") :: number) * scale,
		(host:GetAttribute("BasePositionY") :: number) * scale,
		(host:GetAttribute("BasePositionZ") :: number) * scale
	)
	return host
end

local function tailEmitter(host: Attachment, presetId: string, rate: number, scale: number)
	local found = host:FindFirstChild("TailParticle")
	local emitter: ParticleEmitter
	if found ~= nil and found:IsA("ParticleEmitter") then
		emitter = found
	else
		emitter = Instance.new("ParticleEmitter")
		emitter.Name = "TailParticle"
		emitter.Parent = host
	end
	CombatVFXUtil.configureEmitter(emitter, presetId)
	local preset = VFXData.Particle[presetId]
	emitter.Size = CombatVFXUtil.sequence(preset.SizeStart * scale, preset.SizeEnd * scale)
	emitter.EmissionDirection = Enum.NormalId.Back
	emitter.LockedToPart = false
	CombatVFXUtil.startEmitter(emitter, rate)
end

-- Width and reach in core diameters. The persistent silhouette stays readable
-- even when the particle budget is exhausted or a shot has barely moved.
type Silhouette = { width: number, reach: number }
local silhouettes: { [Enums.ElementType]: Silhouette } = {
	None = { width = 0.75, reach = 1.1 },
	Fire = { width = 1.35, reach = 2.3 },
	Water = { width = 1.05, reach = 1.8 },
	Lightning = { width = 0.55, reach = 2.6 },
	Nature = { width = 1.1, reach = 1.4 },
	Earth = { width = 1.25, reach = 0.9 },
	Light = { width = 0.75, reach = 2.2 },
	Dark = { width = 1.4, reach = 1.5 },
}

-- Average the original silhouette and the compact, capped revision.
local function orbTailLength(diameter: number, profile: Silhouette): number
	local original = diameter * profile.reach
	return (original + math.min(original * 0.45, 1.1)) * 0.5
end

local function shapeBeam(part: BasePart, shape: ProjectileEnums.ProjectileShapeType, profile: Silhouette, colors: ColorSequence)
	local width = part.Size.X * profile.width
	local startZ = 0
	local endZ = part.Size.X * profile.reach
	if shape == "Orb" then
		startZ = part.Size.Z * 0.16
		endZ = startZ + orbTailLength(part.Size.Z, profile)
		width = (width + math.min(width * 0.48, 0.65)) * 0.5
	elseif shape == "Arrow" then
		-- The wedge at the nose gives the shaft a distinct arrowhead.
		startZ = -part.Size.Z * 0.36
		endZ = -part.Size.Z * 0.8
		width *= 3
	elseif shape == "Bolt" then
		startZ = part.Size.Z * 0.3
		endZ = startZ + part.Size.Z * profile.reach
		width *= 1.3
	end
	local root = attachment(part, "SilhouetteRoot")
	local tip = attachment(part, "SilhouetteTip")
	root.Position = Vector3.new(0, 0, startZ)
	tip.Position = Vector3.new(0, 0, endZ)
	local beam = part:FindFirstChildWhichIsA("Beam") or Instance.new("Beam")
	beam.Name = "ProjectileSilhouette"
	beam.Attachment0 = root
	beam.Attachment1 = tip
	beam.FaceCamera = true
	beam.Segments = 1
	beam.Width0 = width
	beam.Width1 = 0
	beam.Color = colors
	beam.Transparency = CombatVFXUtil.sequence(0.04, if shape == "Arrow" then 0.08 else 0.75)
	beam.LightEmission = if shape == "Arrow" then 0.25 else 0.55
	beam.LightInfluence = 0
	beam.Enabled = true
	beam.Parent = part
end

function CombatVFXUtil.applyProjectile(part: BasePart, element: Enums.ElementType, scale: number, shapeType: ProjectileEnums.ProjectileShapeType?)
	local shape = shapeType or "Orb"
	local profile = silhouettes[element]
	local row = VFXData.Projectile[element]
	local palette = VFXData.Element[element]
	local colors = ColorSequence.new(palette.AccentColor, palette.Color)
	part.Color = if element == "Earth" or element == "Dark" then palette.Color else palette.AccentColor
	part.Material = row.CoreMaterial
	part.Transparency = row.CoreTransparency
	shapeBeam(part, shape, profile, colors)
	local trail = part:FindFirstChildWhichIsA("Trail") or Instance.new("Trail")
	trail.Parent = part
	trail.Enabled = false
	trail:Clear()
	if part:GetAttribute("TrailAnchorsAuthored") == nil then
		local has0 = part:FindFirstChild("TrailAttachment0") ~= nil
		local has1 = part:FindFirstChild("TrailAttachment1") ~= nil
		part:SetAttribute("TrailAnchorsAuthored", has0 and has1)
	end
	local authored = part:GetAttribute("TrailAnchorsAuthored") == true
	local half = row.TrailWidthStart * scale * profile.width / 2
	if shape == "Orb" then
		half = (half + math.min(half * 0.65, 0.16)) * 0.5
	end
	local a = scaledTrailAnchor(part, "TrailAttachment0", Vector3.zero, scale)
	local b = scaledTrailAnchor(part, "TrailAttachment1", Vector3.zero, scale)
	if not authored then
		local rear = part.Size.Z * 0.4
		a.Position = Vector3.new(-half, 0, rear)
		b.Position = Vector3.new(half, 0, rear)
	end
	trail.Attachment0 = a
	trail.Attachment1 = b
	trail.Color = colors
	local particleTexture = VFXData.Particle[row.ParticlePresetId].ParticleTextureAssetId
	trail.Texture = CombatVFXUtil.asset(if row.TrailTextureAssetId == particleTexture then "" else row.TrailTextureAssetId)
	trail.TextureMode = Enum.TextureMode.Stretch
	trail.FaceCamera = true
	trail.LightEmission = row.TrailLightEmission
	trail.LightInfluence = 0
	trail.Lifetime = row.TrailLifetime
	trail.MinLength = 0
	trail.MaxLength = if shape == "Orb" then orbTailLength(part.Size.Z, profile) + part.Size.Z * 0.5 else part.Size.Z * 2
	trail.Transparency = CombatVFXUtil.sequence(row.TrailTransparencyStart, row.TrailTransparencyEnd)
	trail.WidthScale = CombatVFXUtil.sequence(1, if row.TrailWidthStart > 0 then row.TrailWidthEnd / row.TrailWidthStart else 0)
	local trailEnabled = row.TrailEnabled and row.TrailWidthStart > 0
	trailIntent[trail] = trailEnabled
	trail.Enabled = trailEnabled and not reducedDecorative
	local origin = attachment(part, "ParticleOrigin")
	origin.Position = (a.Position + b.Position) * 0.5
	local particleScale = if shape == "Orb" then (scale + math.min(scale * 0.7, 1.3)) * 0.5 else scale
	tailEmitter(origin, row.ParticlePresetId, row.ParticleRate, particleScale)
end

function CombatVFXUtil.stopProjectile(part: BasePart, clear: boolean?): number
	local lifetime = 0
	for _, child in part:GetDescendants() do
		if child:IsA("ParticleEmitter") then
			lifetime = math.max(lifetime, CombatVFXUtil.stopEmitter(child))
			if clear then child:Clear() end
		elseif child:IsA("Beam") then
			child.Enabled = false
		elseif child:IsA("Trail") then
			trailIntent[child] = nil
			child.Enabled = false
			lifetime = math.max(lifetime, child.Lifetime)
			if clear then child:Clear() end
		end
	end
	part.Transparency = 1
	return lifetime
end

local function newPart(name: string): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Size = Vector3.one * 0.05
	return part
end

local function burstSkipReason(presetId: string, count: number, position: Vector3): string?
	local preset = VFXData.Particle[presetId]
	if preset.ParticleTextureAssetId == "" then
		return "empty texture"
	end
	if CombatVFXUtil.burstCount(count) <= 0 then
		return "burst count 0"
	end
	if burstCount >= MAX_BURSTS then
		return "burst cap"
	end
	if not nearCamera(position) then
		return "outside camera range"
	end
	return nil
end

local function applyBurstScale(emitter: ParticleEmitter, presetId: string, scale: number)
	if scale == 1 then
		return
	end
	local preset = VFXData.Particle[presetId]
	emitter.Size = CombatVFXUtil.sequence(preset.SizeStart * scale, preset.SizeEnd * scale)
end

local function emitOnPart(presetId: string, count: number, host: BasePart, scale: number): string?
	local preset = VFXData.Particle[presetId]
	local amount = CombatVFXUtil.burstCount(count)
	local skipReason = burstSkipReason(presetId, count, host.Position)
	if skipReason ~= nil then
		return skipReason
	end
	local origin = Instance.new("Attachment")
	origin.Name = "ImpactOrigin"
	origin.Parent = host
	local onTorso = host.Name == "UpperTorso" or host.Name == "Torso"
	if onTorso then
		local look = host.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 1e-3 then
			local right = host.CFrame.RightVector
			flat = Vector3.new(right.X, 0, right.Z)
		end
		if flat.Magnitude < 1e-3 then
			flat = Vector3.new(0, 0, -1)
		end
		flat = flat.Unit
		-- 상체가 젖혀져도 머리 쪽이 아니라, 수평으로 가슴 앞에 붙입니다.
		local chest = host.Position + flat * (host.Size.Z * 0.45)
		origin.WorldCFrame = CFrame.lookAt(chest, chest + flat)
	end
	local emitter = table.remove(emitterPool) or Instance.new("ParticleEmitter")
	emitter.Name = "ImpactBurst"
	emitter.Parent = origin
	CombatVFXUtil.configureEmitter(emitter, presetId)
	applyBurstScale(emitter, presetId, scale)
	if onTorso then
		emitter.EmissionDirection = Enum.NormalId.Front
		emitter.SpreadAngle = Vector2.new(24, 8)
		emitter.Speed = NumberRange.new(0.05, 0.3)
		emitter.Acceleration = Vector3.zero
		emitter.Drag = math.max(preset.Drag, 6)
	end
	emitter.LockedToPart = true
	emitter:Emit(amount)
	burstCount += 1
	schedule(preset.LifetimeMax, function()
		burstCount -= 1
		if emitter.Parent == nil then
			emitter:Destroy()
			return
		end
		emitter:Clear()
		emitter.Parent = nil
		origin:Destroy()
		if #emitterPool < MAX_POOL then
			table.insert(emitterPool, emitter)
		else
			emitter:Destroy()
		end
	end)
	return nil
end

function CombatVFXUtil.burst(presetId: string, count: number, position: Vector3, scale: number?): string?
	local preset = VFXData.Particle[presetId]
	local skipReason = burstSkipReason(presetId, count, position)
	if skipReason ~= nil then
		return skipReason
	end
	local part = table.remove(burstPool) or newPart("Burst")
	part.CFrame = CFrame.new(position)
	part.Parent = folder()
	local origin = attachment(part, "Origin")
	local emitter = origin:FindFirstChildWhichIsA("ParticleEmitter") or Instance.new("ParticleEmitter")
	emitter.Parent = origin
	CombatVFXUtil.configureEmitter(emitter, presetId)
	applyBurstScale(emitter, presetId, if scale ~= nil then scale else 1)
	emitter:Emit(CombatVFXUtil.burstCount(count))
	burstCount += 1
	schedule(preset.LifetimeMax, function()
		burstCount -= 1
		emitter:Clear()
		part.Parent = nil
		if #burstPool < MAX_POOL then table.insert(burstPool, part) else part:Destroy() end
	end)
end

function CombatVFXUtil.impact(element: Enums.ElementType, position: Vector3, follow: BasePart?, scale: number?): string
	local row = VFXData.Impact[element]
	local preset = VFXData.Particle[row.ParticlePresetId]
	local sizeScale = if scale ~= nil and scale > 0 then scale else 1
	local host = if follow ~= nil and follow.Parent ~= nil then follow else nil
	local skipReason = if host ~= nil
		then emitOnPart(row.ParticlePresetId, row.BurstCount, host, sizeScale)
		else CombatVFXUtil.burst(row.ParticlePresetId, row.BurstCount, position, sizeScale)
	if skipReason ~= nil then
		return `skipped {skipReason}`
	end
	local amount = CombatVFXUtil.burstCount(row.BurstCount)
	local hostName = if host ~= nil then host.Name else "World"
	return `preset={row.ParticlePresetId} count={amount} host={hostName} scale={sizeScale} size={preset.SizeStart * sizeScale}->{preset.SizeEnd * sizeScale} life={preset.LifetimeMin}-{preset.LifetimeMax}s`
end

function CombatVFXUtil.area(element: Enums.ElementType, position: Vector3, radius: number)
	if radius <= 0 or radius ~= radius or radius == math.huge then return end
	local row = VFXData.Area[element]
	local color = VFXData.Element[element].Color
	local excluded: { Instance } = { folder() }
	local units = Workspace:FindFirstChild("Units")
	if units ~= nil then table.insert(excluded, units) end
	for _, player in Players:GetPlayers() do
		if player.Character ~= nil then table.insert(excluded, player.Character) end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excluded
	local hit = Workspace:Raycast(position + Vector3.new(0, 8, 0), Vector3.new(0, -256, 0), params)
	local normal = if hit ~= nil then hit.Normal else Vector3.yAxis
	local groundPosition = (if hit ~= nil then hit.Position else position) + normal * 0.03
	local tangent = (if math.abs(normal:Dot(Vector3.xAxis)) < 0.9 then Vector3.xAxis else Vector3.zAxis):Cross(normal).Unit
	local cf = CFrame.fromMatrix(groundPosition, tangent, normal)
	local part = table.remove(groundPool) or newPart("Area")
	local gui = part:FindFirstChildWhichIsA("SurfaceGui")
	if gui == nil then
		local surface = Instance.new("SurfaceGui")
		surface.Face = Enum.NormalId.Top
		surface.CanvasSize = Vector2.new(256, 256)
		surface.LightInfluence = 0
		surface.Parent = part
		local createdImage = Instance.new("ImageLabel")
		createdImage.BackgroundTransparency = 1
		createdImage.Size = UDim2.fromScale(1, 1)
		createdImage.Parent = surface
		gui = surface
	end
	local surfaceGui = gui :: SurfaceGui
	local image = surfaceGui:FindFirstChildWhichIsA("ImageLabel") :: ImageLabel
	-- A particle sprite stretched over the damage radius is not a ground decal.
	-- Keep the readable circle until a separate ground texture is assigned.
	local particleTexture = VFXData.Particle[row.ParticlePresetId].ParticleTextureAssetId
	local textured = row.GroundTextureAssetId ~= "" and row.GroundTextureAssetId ~= particleTexture
	surfaceGui.Enabled = textured
	image.Image = CombatVFXUtil.asset(row.GroundTextureAssetId)
	image.ImageColor3 = color
	image.ImageTransparency = row.GroundTransparencyStart
	part.Shape = if textured then Enum.PartType.Block else Enum.PartType.Cylinder
	part.Material = Enum.Material.Neon
	part.Color = color
	part.Transparency = if textured then 1 else row.GroundTransparencyStart
	part.CFrame = if textured then cf else cf * CFrame.Angles(0, 0, math.pi / 2)
	local function size(scale: number): Vector3
		local diameter = radius * 2 * scale
		return if textured then Vector3.new(diameter, 0.02, diameter) else Vector3.new(0.02, diameter, diameter)
	end
	part.Size = size(row.StartScale)
	part.Parent = folder()
	local info = TweenInfo.new(row.Duration, Enum.EasingStyle.Linear)
	local fade = TweenService:Create(if textured then image else part, info,
		if textured then { ImageTransparency = row.GroundTransparencyEnd } else { Transparency = row.GroundTransparencyEnd })
	local grow = TweenService:Create(part, info, { Size = size(row.EndScale) })
	fade:Play()
	grow:Play()
	schedule(row.Duration, function()
		part.Transparency = 1
		part.Parent = nil
		surfaceGui.Enabled = false
		if #groundPool < MAX_POOL then table.insert(groundPool, part) else part:Destroy() end
	end, { fade, grow })
	CombatVFXUtil.burst(row.ParticlePresetId, row.BurstCount, groundPosition)
end

function CombatVFXUtil.clear()
	if heartbeat ~= nil then heartbeat:Disconnect(); heartbeat = nil end
	for _, lease in leases do
		for _, tween in lease.Tweens do tween:Cancel() end
		lease.Release()
	end
	table.clear(leases)
	for _, emitter in emitterPool do emitter:Destroy() end
	for _, part in burstPool do part:Destroy() end
	for _, part in groundPool do part:Destroy() end
	table.clear(emitterPool)
	table.clear(burstPool)
	table.clear(groundPool)
	table.clear(trailIntent)
	if effectFolder ~= nil then effectFolder:Destroy(); effectFolder = nil end
end

function CombatVFXUtil.getCounts(): { [string]: number }
	return { Continuous = continuousCount, Bursts = burstCount, Leases = #leases,
		EmitterPool = #emitterPool, BurstPool = #burstPool, GroundPool = #groundPool }
end

return CombatVFXUtil
