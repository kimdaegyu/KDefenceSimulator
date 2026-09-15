--!strict
--[[
	GroundFogController (Client)
	역할: Workspace.VisualFX.GroundFog.FogPlane 위에 Texture 2장을 겹쳐 배치하고,
	      RunService.RenderStepped에서 OffsetStudsU/V를 deltaTime만큼 직접 누적해
	      독구름(Toxic Fog) 연출을 재생합니다. ParticleEmitter를 쓰지 않아
	      모바일에서도 가볍습니다.

	      TweenService의 무한 반복(RepeatCount = -1)은 루프 경계에서 간헐적으로
	      끊기는 현상(스터터)이 있어 사용하지 않습니다. 대신 매 프레임
	      OffsetStudsU/V를 `% StudsPerTile`로 감싸서 항상 매끄럽게 반복시킵니다.

	      Heartbeat 대신 RenderStepped 를 쓰는 이유: Heartbeat 는 물리 시뮬레이션
	      직후에 실행되어 실제 화면이 그려지는 시점과 어긋날 수 있고, 고FPS에서
	      같은 값을 중복으로 읽거나 한 프레임을 건너뛰어 미세한 끊김이 생길 수
	      있습니다. RenderStepped 는 실제 프레임이 그려지기 직전에 실행되어
	      카메라 흔들림 같은 순수 시각효과에 Roblox가 공식적으로 권장하는 이벤트입니다.
	      또한 GC/에셋 로딩 등으로 한 프레임이 순간적으로 오래 걸리면 deltaTime이
	      튀면서 오프셋이 한 번에 크게 점프해 보일 수 있어, MAX_DELTA_TIME 으로
	      상한을 둬 체감 끊김을 줄입니다.

	폴더 구조 (Workspace):
	  VisualFX (Folder)
	    GroundFog (Folder)
	      FogPlane (Part) -- 없으면 자동 생성
	        FogLayerA (Texture, Face = Top)
	        FogLayerB (Texture, Face = Top)
]]

local Workspace = game:GetService("Workspace")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local GroundFogConfig = require(Data:WaitForChild("GroundFogConfig"))

type GroundFogLayer = GroundFogConfig.GroundFogLayer

local VISUALFX_NAME = "VisualFX"
local GROUND_FOG_NAME = "GroundFog"
local FOG_PLANE_NAME = "FogPlane"
local MAX_DELTA_TIME = 1 / 30 -- 프레임 hitch 발생 시 오프셋이 한 번에 크게 점프하지 않도록 상한

local GroundFogController = {}

type FlowState = {
	Texture: Texture,
	StudsPerTile: number,
	VelocityU: number, -- studs per second
	VelocityV: number, -- studs per second
}

local isInitialized = false
local flowStates: { FlowState } = {}
local renderSteppedConnection: RBXScriptConnection? = nil

local function getOrCreateFolder(parent: Instance, name: string): Folder
	local existing = parent:FindFirstChild(name)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

local function getOrCreateFogPlane(groundFog: Folder): BasePart
	local existing = groundFog:FindFirstChild(FOG_PLANE_NAME)
	if existing ~= nil and existing:IsA("BasePart") then
		return existing
	end

	local part = Instance.new("Part")
	part.Name = FOG_PLANE_NAME
	part.Shape = Enum.PartType.Block
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true
	part.Material = Enum.Material.SmoothPlastic
	part.Color = Color3.new(1, 1, 1)
	part.Transparency = 1 -- Part 자체는 투명. Texture는 Part 투명도와 무관하게 렌더링됨.
	part.Size = GroundFogConfig.PlaneSize
	part.CFrame = CFrame.new(0, GroundFogConfig.PlaneHeight, 0)
	part.Parent = groundFog
	return part
end

local function getOrCreateTexture(plane: BasePart, name: string): Texture
	local existing = plane:FindFirstChild(name)
	if existing ~= nil and existing:IsA("Texture") then
		return existing
	end

	local texture = Instance.new("Texture")
	texture.Name = name
	texture.Face = Enum.NormalId.Top
	texture.Parent = plane
	return texture
end

local function applyLayerSettings(texture: Texture, layer: GroundFogLayer)
	texture.Texture = GroundFogConfig.TextureAssetId
	texture.StudsPerTileU = layer.StudsPerTile
	texture.StudsPerTileV = layer.StudsPerTile
	texture.Transparency = layer.Transparency
	texture.Color3 = layer.Color
	texture.OffsetStudsU = 0
	texture.OffsetStudsV = 0
end

local function registerFlow(texture: Texture, layer: GroundFogLayer)
	local direction = layer.Direction
	if direction.Magnitude > 1e-4 then
		direction = direction.Unit
	else
		direction = Vector2.new(1, 0)
	end

	table.insert(flowStates, {
		Texture = texture,
		StudsPerTile = layer.StudsPerTile,
		VelocityU = direction.X * layer.Speed,
		VelocityV = direction.Y * layer.Speed,
	})
end

-- deltaTime만큼 Offset을 직접 누적하고 StudsPerTile로 감싸서(%),
-- TweenService 무한 반복에서 발생하던 루프 경계 끊김 없이 항상 매끄럽게 흐릅니다.
local function onRenderStepped(deltaTime: number)
	local clampedDeltaTime = math.min(deltaTime, MAX_DELTA_TIME)

	for _, state in flowStates do
		local texture = state.Texture
		if texture.Parent == nil then
			continue
		end

		texture.OffsetStudsU = (texture.OffsetStudsU + state.VelocityU * clampedDeltaTime) % state.StudsPerTile
		texture.OffsetStudsV = (texture.OffsetStudsV + state.VelocityV * clampedDeltaTime) % state.StudsPerTile
	end
end

function GroundFogController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	local visualFx = getOrCreateFolder(Workspace, VISUALFX_NAME)
	local groundFog = getOrCreateFolder(visualFx, GROUND_FOG_NAME)
	local fogPlane = getOrCreateFogPlane(groundFog)

	local textureA = getOrCreateTexture(fogPlane, GroundFogConfig.LayerA.Name)
	local textureB = getOrCreateTexture(fogPlane, GroundFogConfig.LayerB.Name)

	applyLayerSettings(textureA, GroundFogConfig.LayerA)
	applyLayerSettings(textureB, GroundFogConfig.LayerB)

	registerFlow(textureA, GroundFogConfig.LayerA)
	registerFlow(textureB, GroundFogConfig.LayerB)

	if renderSteppedConnection == nil then
		renderSteppedConnection = RunService.RenderStepped:Connect(onRenderStepped)
	end
end

return GroundFogController
