--!strict
--[[
	MapTilingTextureUtil
	역할: MapTilingTextureData 의 rbxassetid 를 Workspace.Map Ground/Bridge 파트에 Texture 로 적용합니다.
	      UnionOperation 은 Face 투영이 불안정해서 6면에 같은 Texture 를 붙입니다.
]]

local Workspace = game:GetService("Workspace")

local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")
local MapTilingTextureData = require(Data:WaitForChild("MapTilingTextureData"))

local GROUND_STUDS_PER_TILE = 20
local BRIDGE_STUDS_PER_TILE = 10
local OUT_GROUND_BRIGHTNESS = 0.8
local TEXTURE_INSTANCE_NAME = "MapTiling"
local MAP_NAME = "Map"
local GROUND_FOLDER_NAME = "Ground"
local OUT_GROUND_FOLDER_NAME = "OutGround"
local ENVIRONMENT_FOLDER_NAME = "Environment"
local OUT_GROUND_UNION_NAME = "Union"
local GROUND_PART_NAME = "Ground"
local BRIDGE_PART_NAME = "Bridge"
local PHASE_FOLDER_NAMES = { "Phase1", "Phase2", "Phase3" }
local ALL_FACES: { Enum.NormalId } = {
	Enum.NormalId.Top,
	Enum.NormalId.Bottom,
	Enum.NormalId.Front,
	Enum.NormalId.Back,
	Enum.NormalId.Left,
	Enum.NormalId.Right,
}

local MapTilingTextureUtil = {}

local function toTextureUrl(assetId: number): string?
	if assetId <= 0 then
		return nil
	end

	return `rbxassetid://{assetId}`
end

local function findNamedPart(parent: Instance?, partName: string): BasePart?
	if parent == nil then
		return nil
	end

	local child = parent:FindFirstChild(partName)
	if child ~= nil and child:IsA("BasePart") then
		return child
	end

	return nil
end

local function isCsgPart(instance: Instance): boolean
	return instance:IsA("UnionOperation") or instance:IsA("IntersectOperation") or instance:IsA("PartOperation")
end

local function collectOutGroundParts(outGround: Instance?): { BasePart }
	local parts = {}
	local seen: { [BasePart]: boolean } = {}

	local function add(instance: Instance)
		if not instance:IsA("BasePart") then
			return
		end

		local part = instance :: BasePart
		if seen[part] then
			return
		end

		if isCsgPart(part) or part.Name == OUT_GROUND_UNION_NAME then
			seen[part] = true
			table.insert(parts, part)
		end
	end

	if outGround == nil then
		return parts
	end

	add(outGround)
	for _, descendant in outGround:GetDescendants() do
		add(descendant)
	end

	return parts
end

local function findManagedTexture(part: BasePart, face: Enum.NormalId): Texture?
	for _, child in part:GetChildren() do
		if child:IsA("Texture") and child.Name == TEXTURE_INSTANCE_NAME and child.Face == face then
			return child
		end
	end

	return nil
end

local function clearManagedTextures(part: BasePart)
	for _, child in part:GetChildren() do
		if child:IsA("Texture") and child.Name == TEXTURE_INSTANCE_NAME then
			child:Destroy()
		end
	end
end

local function applyTextures(part: BasePart, textureUrl: string, studsPerTile: number, color: Color3, faces: { Enum.NormalId })
	for _, face in faces do
		local texture = findManagedTexture(part, face)
		if texture == nil then
			texture = Instance.new("Texture")
			texture.Name = TEXTURE_INSTANCE_NAME
			texture.Face = face
			texture.Parent = part
		end

		texture.Texture = textureUrl
		texture.StudsPerTileU = studsPerTile
		texture.StudsPerTileV = studsPerTile
		texture.Color3 = color
		texture.Transparency = 0
	end
end

local function applyOrClear(
	part: BasePart?,
	textureUrl: string?,
	studsPerTile: number,
	color: Color3,
	faces: { Enum.NormalId },
	missingLabel: string
)
	if part == nil then
		if textureUrl ~= nil then
			warn(`[MapTilingTextureUtil] {missingLabel} 를 찾지 못해 타일링 텍스처를 건너뜁니다.`)
		end
		return
	end

	if textureUrl == nil then
		clearManagedTextures(part)
		return
	end

	applyTextures(part, textureUrl, studsPerTile, color, faces)
end

local function applyOrClearOutGround(outGround: Instance?, textureUrl: string?, missingLabel: string)
	local parts = collectOutGroundParts(outGround)
	if #parts == 0 then
		if textureUrl ~= nil then
			warn(`[MapTilingTextureUtil] {missingLabel} 를 찾지 못해 타일링 텍스처를 건너뜁니다.`)
		end
		return
	end

	local outGroundColor = Color3.new(OUT_GROUND_BRIGHTNESS, OUT_GROUND_BRIGHTNESS, OUT_GROUND_BRIGHTNESS)
	for _, part in parts do
		applyOrClear(part, textureUrl, GROUND_STUDS_PER_TILE, outGroundColor, ALL_FACES, "")
	end
end

function MapTilingTextureUtil.apply(areaId: number, map: Instance?)
	local targetMap = map
	if targetMap == nil then
		targetMap = Workspace:FindFirstChild(MAP_NAME)
	end
	if targetMap == nil then
		warn("[MapTilingTextureUtil] Workspace.Map 이 없어 타일링 텍스처를 적용하지 않습니다.")
		return
	end

	local textures = MapTilingTextureData.get(areaId)
	if textures == nil then
		warn(`[MapTilingTextureUtil] Area {areaId} 타일링 텍스처 ID 가 MapTilingTextureData 에 없습니다.`)
		return
	end

	local groundUrl = toTextureUrl(textures.Ground)
	local bridgeUrl = toTextureUrl(textures.Bridge)
	local topFace = { Enum.NormalId.Top }

	for _, phaseName in PHASE_FOLDER_NAMES do
		local phaseFolder = targetMap:FindFirstChild(phaseName)
		local groundFolder = if phaseFolder ~= nil then phaseFolder:FindFirstChild(GROUND_FOLDER_NAME) else nil
		local environment = if phaseFolder ~= nil then phaseFolder:FindFirstChild(ENVIRONMENT_FOLDER_NAME) else nil
		local outGroundFolder = if phaseFolder ~= nil then phaseFolder:FindFirstChild(OUT_GROUND_FOLDER_NAME) else nil

		applyOrClear(
			findNamedPart(groundFolder, GROUND_PART_NAME),
			groundUrl,
			GROUND_STUDS_PER_TILE,
			Color3.new(1, 1, 1),
			topFace,
			`Workspace.Map.{phaseName}.{GROUND_FOLDER_NAME}.{GROUND_PART_NAME}`
		)
		applyOrClear(
			findNamedPart(environment, BRIDGE_PART_NAME),
			bridgeUrl,
			BRIDGE_STUDS_PER_TILE,
			Color3.new(1, 1, 1),
			topFace,
			`Workspace.Map.{phaseName}.{ENVIRONMENT_FOLDER_NAME}.{BRIDGE_PART_NAME}`
		)
		applyOrClearOutGround(
			outGroundFolder,
			groundUrl,
			`Workspace.Map.{phaseName}.{OUT_GROUND_FOLDER_NAME}.{OUT_GROUND_UNION_NAME}`
		)
	end
end

return MapTilingTextureUtil
