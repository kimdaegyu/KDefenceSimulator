--!strict
--[[ MapTilingTextureUtil: Area texture를 GameplayCore.Ground에 적용합니다. ]]
local Workspace = game:GetService("Workspace")
local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")
local MapTilingTextureData = require(Data:WaitForChild("MapTilingTextureData"))

local GROUND_TILING_ENABLED = false
local GROUND_STUDS_PER_TILE = 20
local TEXTURE_INSTANCE_NAME = "MapTiling"
local MAP_NAME = "Map"
local GAMEPLAY_CORE_NAME = "GameplayCore"
local GROUND_PART_NAME = "Ground"

local MapTilingTextureUtil = {}

local function toTextureUrl(assetId: number): string?
	return if assetId > 0 then `rbxassetid://{assetId}` else nil
end

local function clearManagedTextures(part: BasePart)
	for _, child in part:GetChildren() do
		if child:IsA("Texture") and child.Name == TEXTURE_INSTANCE_NAME then child:Destroy() end
	end
end

local function applyGroundTexture(part: BasePart?, textureUrl: string?)
	if part == nil then
		if textureUrl ~= nil then warn(`[MapTilingTextureUtil] Workspace.Map.{GAMEPLAY_CORE_NAME}.{GROUND_PART_NAME} 를 찾지 못했습니다.`) end
		return
	end
	if textureUrl == nil then clearManagedTextures(part) return end
	local texture: Texture? = nil
	for _, child in part:GetChildren() do
		if child:IsA("Texture") and child.Name == TEXTURE_INSTANCE_NAME and child.Face == Enum.NormalId.Top then texture = child break end
	end
	if texture == nil then
		local created = Instance.new("Texture")
		created.Name = TEXTURE_INSTANCE_NAME
		created.Face = Enum.NormalId.Top
		created.Parent = part
		texture = created
	end
	local topTexture = texture :: Texture
	topTexture.Texture = textureUrl
	topTexture.StudsPerTileU = GROUND_STUDS_PER_TILE
	topTexture.StudsPerTileV = GROUND_STUDS_PER_TILE
	topTexture.Color3 = Color3.new(1, 1, 1)
	topTexture.Transparency = 0
end

function MapTilingTextureUtil.apply(areaId: number, map: Instance?)
	local targetMap = map or Workspace:FindFirstChild(MAP_NAME)
	if targetMap == nil then warn("[MapTilingTextureUtil] Workspace.Map 이 없습니다.") return end
	local core = targetMap:FindFirstChild(GAMEPLAY_CORE_NAME)
	local ground = if core ~= nil then core:FindFirstChild(GROUND_PART_NAME) else nil
	local groundPart = if ground ~= nil and ground:IsA("BasePart") then ground else nil
	if not GROUND_TILING_ENABLED then
		applyGroundTexture(groundPart, nil)
		return
	end
	local textures = MapTilingTextureData.get(areaId)
	if textures == nil then warn(`[MapTilingTextureUtil] Area {areaId} 텍스처 데이터가 없습니다.`) return end
	applyGroundTexture(groundPart, toTextureUrl(textures.Ground))
end

return MapTilingTextureUtil
