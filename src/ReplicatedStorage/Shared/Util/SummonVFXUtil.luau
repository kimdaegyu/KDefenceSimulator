--!strict
--[[
	클라이언트 소환 링. 12개 세그먼트 묶음을 풀에서 재사용합니다.
	GroundTexture 는 속이 찬 지면 표현이라 링으로 쓰지 않습니다.
	입자 텍스처는 엔진 기본 흰 스파크를 속성색으로 물들입니다.
]]

local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Players = game:GetService("Players")

local Shared = script.Parent.Parent
local Enums = require(Shared:WaitForChild("Enums"))
local VFXData = require(Shared:WaitForChild("Data"):WaitForChild("VFXData"))
local SummonVFXRules = require(script.Parent:WaitForChild("SummonVFXRules"))

local SPARK_TEXTURE = "rbxasset://textures/particles/sparkles_main.dds"
local WARM_IDLE = 8
local EMITTER_COUNT = 6
local RING_Y = -0.49
local RING_TRANSPARENCY = 0.8

type Bundle = {
	Model: Model,
	Segments: { BasePart },
	Emitters: { ParticleEmitter },
	Token: number,
}

type Live = {
	Bundle: Bundle,
	Token: number,
	Flat: CFrame,
	InstanceId: number,
	Diameter: number,
	Started: number,
	Spin: boolean,
}

type Queued = {
	Id: number,
	Generation: number,
	ServerTime: number,
	Scale: number,
	Element: string,
	Position: Vector3,
}

local SummonVFXUtil = {}

local idle: { Bundle } = {}
local active: { Live } = {}
local queue: { Queued } = {}
local seen: { [number]: number } = {}
local existing = 0
local createdTotal = 0
local omittedTotal = 0
local quality: SummonVFXRules.QualityName = if game:GetService("UserInputService").TouchEnabled then "Low" else "High"
local reduced = false
local closedGeneration: number? = nil
local heartbeat: RBXScriptConnection? = nil
local warmConnection: RBXScriptConnection? = nil
local folder: Folder? = nil

local function effectsFolder(): Folder
	if folder == nil then
		local created = Instance.new("Folder")
		created.Name = "ClientSummonVFX"
		created.Parent = Workspace
		folder = created
	end
	return folder
end

local function readGeneration(): number?
	local state = game:GetService("ReplicatedStorage"):FindFirstChild("MatchState")
	if state == nil then
		return nil
	end
	local value = state:GetAttribute("MatchGeneration")
	if typeof(value) == "number" then
		return value
	end
	return nil
end

local function silence(part: BasePart)
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Massless = true
	part.Material = Enum.Material.Neon
	part.Transparency = 1
end

local function newEmitter(parent: BasePart): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Name = "SummonSpark"
	emitter.Texture = SPARK_TEXTURE
	emitter.Enabled = false
	emitter.Rate = 0
	emitter.LightInfluence = 0
	emitter.LightEmission = 0.35
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Orientation = Enum.ParticleOrientation.FacingCamera
	emitter.LockedToPart = false
	emitter.Speed = NumberRange.new(0, 0)
	emitter.Lifetime = NumberRange.new(SummonVFXRules.ParticleLifetime, SummonVFXRules.ParticleLifetime)
	emitter.SpreadAngle = Vector2.new(10, 10)
	emitter.Drag = 0
	emitter.Acceleration = Vector3.zero
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-20, 20)
	emitter.Parent = parent
	return emitter
end

local function createBundle(): Bundle
	local model = Instance.new("Model")
	model.Name = "SummonRing"
	local segments: { BasePart } = {}
	local emitters: { ParticleEmitter } = {}
	for index = 1, SummonVFXRules.SegmentCount do
		local part = Instance.new("Part")
		part.Name = "Segment" .. tostring(index)
		part.Size = Vector3.new(1, SummonVFXRules.VerticalThickness, 0.1)
		silence(part)
		part.Parent = model
		table.insert(segments, part)
		if index <= EMITTER_COUNT then
			table.insert(emitters, newEmitter(part))
		end
	end
	createdTotal += 1
	existing += 1
	return { Model = model, Segments = segments, Emitters = emitters, Token = 0 }
end

local function resetBundle(bundle: Bundle)
	for _, emitter in bundle.Emitters do
		emitter.Enabled = false
		emitter.Rate = 0
		emitter:Clear()
		emitter.Color = ColorSequence.new(Color3.new(1, 1, 1))
		emitter.Size = NumberSequence.new(0.05)
		emitter.Speed = NumberRange.new(0, 0)
	end
	for _, part in bundle.Segments do
		part.Transparency = 1
		part.Color = Color3.new(1, 1, 1)
		part.Size = Vector3.new(1, SummonVFXRules.VerticalThickness, 0.1)
	end
	bundle.Model.Parent = nil
end

local function releaseBundle(bundle: Bundle, token: number)
	if bundle.Token ~= token then
		return
	end
	bundle.Token += 1
	resetBundle(bundle)
	if #idle + #active < SummonVFXRules.PoolCap then
		table.insert(idle, bundle)
	else
		bundle.Model:Destroy()
		existing -= 1
	end
end

local function acquire(): Bundle?
	local bundle = table.remove(idle)
	if bundle == nil then
		if existing >= SummonVFXRules.PoolCap then
			return nil
		end
		bundle = createBundle()
	end
	bundle.Token += 1
	return bundle
end

local function stopHeartbeat()
	if #active == 0 and heartbeat ~= nil then
		heartbeat:Disconnect()
		heartbeat = nil
	end
end

local function segmentLocal(diameter: number, index: number): (CFrame, SummonVFXRules.Segment)
	local segment = SummonVFXRules.segment(diameter, index)
	local radial = Vector3.new(math.sin(segment.Angle), 0, math.cos(segment.Angle))
	local tangent = Vector3.new(math.cos(segment.Angle), 0, -math.sin(segment.Angle))
	local center = radial * segment.CenterRadius + Vector3.yAxis * (segment.Vertical * 0.5)
	return CFrame.fromMatrix(center, tangent, Vector3.yAxis), segment
end

-- 파트 CFrame 은 소환 지면의 월드 좌표로 직접 맞춥니다.
-- Model:PivotTo 는 이전 피벗을 기준으로 옮겨, 원본 유닛 위치에 남길 수 있습니다.
local function placeSegments(bundle: Bundle, diameter: number, color: Color3, pose: CFrame)
	for index, part in bundle.Segments do
		local localCFrame, segment = segmentLocal(diameter, index)
		part.Size = Vector3.new(segment.Length, segment.Vertical, segment.Radial)
		part.Color = color
		local world = pose * localCFrame
		part.CFrame = world + Vector3.new(0, RING_Y - world.Position.Y, 0)
		part.Transparency = RING_TRANSPARENCY
	end
end

local function emitSparks(bundle: Bundle, diameter: number, count: number, color: Color3, accent: Color3)
	local speed = SummonVFXRules.particleSpeed(diameter)
	local size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, diameter * 0.05),
		NumberSequenceKeypoint.new(1, diameter * 0.02),
	})
	for index, emitter in bundle.Emitters do
		emitter:Clear()
		emitter.Enabled = false
		emitter.Rate = 0
		emitter.Color = ColorSequence.new(color, accent)
		emitter.Size = size
		emitter.Speed = NumberRange.new(speed, speed)
		emitter.Lifetime = NumberRange.new(SummonVFXRules.ParticleLifetime, SummonVFXRules.ParticleLifetime)
		if index <= count then
			emitter:Emit(1)
		end
	end
end

local function raycastGround(position: Vector3, up: number, depth: number): RaycastResult?
	local excluded: { Instance } = { effectsFolder() }
	local units = Workspace:FindFirstChild("Units")
	if units ~= nil then
		table.insert(excluded, units)
	end
	local combat = Workspace:FindFirstChild("ClientCombatVFX")
	if combat ~= nil then
		table.insert(excluded, combat)
	end
	for _, player in Players:GetPlayers() do
		if player.Character ~= nil then
			table.insert(excluded, player.Character)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excluded
	return Workspace:Raycast(position + Vector3.new(0, up, 0), Vector3.new(0, -depth, 0), params)
end

local function groundPose(position: Vector3): CFrame?
	local hit = raycastGround(position, 12, 80)
	if hit == nil then
		return nil
	end
	local normal = if hit.Normal.Magnitude > 1e-4 then hit.Normal.Unit else Vector3.yAxis
	-- 피벗이 띠의 중앙이라, 바닥에서의 틈이 Lift 가 되도록 두께의 절반을 더합니다.
	local lifted = hit.Position + normal * (SummonVFXRules.Lift + SummonVFXRules.VerticalThickness * 0.5)
	local tangent = (if math.abs(normal:Dot(Vector3.xAxis)) < 0.9 then Vector3.xAxis else Vector3.zAxis):Cross(normal).Unit
	return CFrame.fromMatrix(lifted, tangent, normal)
end

local function elementColor(element: string): (Color3, Color3)
	local resolved = SummonVFXRules.resolveElement(element)
	local row = VFXData.Element[resolved :: Enums.ElementType]
	if row == nil then
		row = VFXData.Element[Enums.ElementTypes.None]
	end
	return row.Color, row.AccentColor
end

local function findSummonedModel(instanceId: number): Model?
	local units = Workspace:FindFirstChild("Units")
	if units == nil then
		return nil
	end
	local model = units:FindFirstChild(tostring(instanceId))
	if model ~= nil and model:IsA("Model") and model:GetAttribute("PreloadTemplate") ~= true then
		return model
	end
	return nil
end

local function flatUnderUnit(instanceId: number, fallback: CFrame): CFrame
	local model = findSummonedModel(instanceId)
	local position = if model ~= nil then model:GetPivot().Position else fallback.Position
	return CFrame.new(position.X, RING_Y, position.Z)
end

local function sight(position: Vector3): number
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return 0
	end
	return (position - camera.CFrame.Position).Magnitude
end

local function ensureHeartbeat()
	if heartbeat ~= nil then
		return
	end
	heartbeat = RunService.Heartbeat:Connect(function()
		local now = Workspace:GetServerTimeNow()
		for index = #active, 1, -1 do
			local live = active[index]
			if live.Bundle.Token ~= live.Token then
				table.remove(active, index)
				continue
			end
			local elapsed = now - live.Started
			if elapsed >= SummonVFXRules.Lifetime then
				table.remove(active, index)
				releaseBundle(live.Bundle, live.Token)
			else
				live.Flat = flatUnderUnit(live.InstanceId, live.Flat)
				local pose = live.Flat * CFrame.Angles(0, SummonVFXRules.yaw(elapsed, live.Spin), 0)
				for segmentIndex, part in live.Bundle.Segments do
					local localCFrame = segmentLocal(live.Diameter, segmentIndex)
					local world = pose * localCFrame
					part.CFrame = world + Vector3.new(0, RING_Y - world.Position.Y, 0)
					part.Transparency = RING_TRANSPARENCY
				end
			end
		end
		stopHeartbeat()
	end)
end

local function begin(item: Queued, particleCount: number, spin: boolean)
	local diameter = SummonVFXRules.diameter(item.Scale)
	if diameter == nil then
		omittedTotal += 1
		return
	end
	local grounded = groundPose(item.Position)
	local flat = if grounded ~= nil then CFrame.new(grounded.Position) else CFrame.new(item.Position)
	flat = flatUnderUnit(item.Id, flat)
	local bundle = acquire()
	if bundle == nil then
		omittedTotal += 1
		return
	end
	local color, accent = elementColor(item.Element)
	local pose = flat * CFrame.Angles(0, SummonVFXRules.yaw(0, spin), 0)
	bundle.Model.Parent = effectsFolder()
	placeSegments(bundle, diameter, color, pose)
	if particleCount > 0 then
		emitSparks(bundle, diameter, particleCount, color, accent)
	end
	table.insert(active, {
		Bundle = bundle,
		Token = bundle.Token,
		Flat = flat,
		InstanceId = item.Id,
		Diameter = diameter,
		Started = Workspace:GetServerTimeNow(),
		Spin = spin,
	})
	ensureHeartbeat()
end

function SummonVFXUtil.queue(payload: any)
	if typeof(payload) ~= "table" then
		return
	end
	if typeof(payload.SummonId) ~= "number" or typeof(payload.Generation) ~= "number" then
		return
	end
	if typeof(payload.Position) ~= "Vector3" or typeof(payload.Scale) ~= "number" then
		return
	end
	if typeof(payload.ServerTime) ~= "number" or typeof(payload.ElementType) ~= "string" then
		return
	end
	table.insert(queue, {
		Id = payload.SummonId,
		Generation = payload.Generation,
		ServerTime = payload.ServerTime,
		Scale = payload.Scale,
		Element = payload.ElementType,
		Position = payload.Position,
	})
end

function SummonVFXUtil.flush()
	if #queue == 0 then
		return
	end
	local batch = queue
	queue = {}
	local activeSlots, particleCount = SummonVFXRules.budget(quality, reduced)
	local slots = activeSlots - #active
	local candidates: { SummonVFXRules.Candidate } = {}
	local byId: { [number]: Queued } = {}
	for _, item in batch do
		if byId[item.Id] ~= nil then
			omittedTotal += 1
		else
			local model = findSummonedModel(item.Id)
			local position = if model ~= nil then model:GetPivot().Position else item.Position
			local distance = sight(position)
			table.insert(candidates, {
				Id = item.Id,
				Generation = item.Generation,
				ServerTime = item.ServerTime,
				Scale = item.Scale,
				Distance = distance,
				InFront = true,
			})
			byId[item.Id] = item
		end
	end
	local play, omitted = SummonVFXRules.select(candidates, {
		Now = Workspace:GetServerTimeNow(),
		Generation = readGeneration(),
		ClosedGeneration = closedGeneration,
		Seen = seen,
		CullDistance = SummonVFXRules.CullDistance,
	}, slots)
	omittedTotal += omitted
	local spin = SummonVFXRules.spinEnabled(quality, reduced)
	for _, candidate in play do
		local item = byId[candidate.Id]
		if item ~= nil then
			begin(item, particleCount, spin)
		end
	end
end

function SummonVFXUtil.setQuality(value: Enums.VFXQuality)
	if value == "Low" or value == "Medium" or value == "High" then
		quality = value
	end
end

function SummonVFXUtil.setReduced(enabled: boolean)
	reduced = enabled
end

function SummonVFXUtil.seal()
	local generation = readGeneration()
	if generation ~= nil then
		closedGeneration = generation
	end
end

function SummonVFXUtil.clear()
	table.clear(queue)
	local snapshot = active
	active = {}
	for _, live in snapshot do
		releaseBundle(live.Bundle, live.Token)
	end
	table.clear(seen)
	stopHeartbeat()
end

function SummonVFXUtil.start()
	if warmConnection ~= nil then
		return
	end
	warmConnection = RunService.Heartbeat:Connect(function()
		if #idle >= WARM_IDLE or existing >= SummonVFXRules.PoolCap then
			if warmConnection ~= nil then
				warmConnection:Disconnect()
				warmConnection = nil
			end
			return
		end
		local bundle = createBundle()
		resetBundle(bundle)
		table.insert(idle, bundle)
	end)
end

function SummonVFXUtil.getStats(): { Active: number, Idle: number, Created: number, Omitted: number }
	return {
		Active = #active,
		Idle = #idle,
		Created = createdTotal,
		Omitted = omittedTotal,
	}
end

return SummonVFXUtil
