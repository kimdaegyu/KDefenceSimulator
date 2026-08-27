--!strict
--[[
	PlayerCharacterController (Client)
	역할: 인게임에서 로컬 플레이어 캐릭터를 반투명하게 표시하고,
	      강화된 느낌의 플라즈마 오라를 은은하게 흐르게 합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PlayerCharacterController = {}

local MATCH_STATE_NAME = "MatchState"
local PLASMA_ATTRIBUTE = "PlayerPlasma"
local PLAYER_LOCAL_TRANSPARENCY = 0.65

local TEXTURE_PLASMA = "rbxasset://textures/particles/sparkles_main.dds"
local TEXTURE_WISP = "rbxasset://textures/particles/fire_main.dds"

local player = Players.LocalPlayer
local isInitialized = false
local isMatchActive = false
local activeCharacter: Model? = nil
local descendantConnection: RBXScriptConnection? = nil

local function getMatchState(): Folder?
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState and matchState:IsA("Folder") then
		return matchState
	end
	return nil
end

local function readInGame(): boolean
	local matchState = getMatchState()
	if matchState == nil then
		return false
	end

	local phase = matchState:GetAttribute("MatchPhase")
	return phase == "Preparation" or phase == "Playing"
end

local function markPlasmaInstance(instance: Instance)
	instance:SetAttribute(PLASMA_ATTRIBUTE, true)
end

local function applyPartTransparency(part: BasePart)
	part.LocalTransparencyModifier = if isMatchActive then PLAYER_LOCAL_TRANSPARENCY else 0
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
	emitter.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(210, 245, 255)),
		ColorSequenceKeypoint.new(0.45, Color3.fromRGB(95, 175, 255)),
		ColorSequenceKeypoint.new(0.8, Color3.fromRGB(120, 95, 255)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(170, 120, 255)),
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
		ColorSequenceKeypoint.new(0, Color3.fromRGB(130, 210, 255)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(80, 150, 255)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(150, 110, 255)),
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
	highlight.FillColor = Color3.fromRGB(85, 165, 255)
	highlight.FillTransparency = 0.88
	highlight.OutlineColor = Color3.fromRGB(150, 20, 255)
	highlight.OutlineTransparency = 0.65
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Parent = character
	return highlight
end

local function createPlasmaLight(root: BasePart): PointLight
	local light = Instance.new("PointLight")
	light.Name = "PlayerPlasmaGlow"
	markPlasmaInstance(light)
	light.Color = Color3.fromRGB(110, 185, 255)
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

local function onCharacterAdded(character: Model)
	clearCharacterBindings()
	activeCharacter = character
	refreshCharacterAppearance()

	descendantConnection = character.DescendantAdded:Connect(function(descendant)
		if descendant:IsA("BasePart") then
			applyPartTransparency(descendant)
		end
	end)
end

local function onCharacterRemoving()
	clearCharacterBindings()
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

	matchState:GetAttributeChangedSignal("MatchPhase"):Connect(function()
		isMatchActive = readInGame()
		refreshCharacterAppearance()
	end)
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

	task.defer(bindMatchState)
end

return PlayerCharacterController
