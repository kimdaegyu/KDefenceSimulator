--!strict
--[[
	UnitPortraitUtil
	역할: UnitModelDataSheet.Id 로 1024x1024 초상화 아틀라스에서 셀을 조회합니다.
	      셀은 256x256, 사방 2px 패딩, 그림 영역은 252x252 입니다.
	      한 장에 4x4(16) 슬롯이며, 넘치면 UnitPortraitAtlas_2.png 부터 순서대로 나뉩니다.
	      슬롯은 오름차순으로 정렬된 UnitModelDataSheet.Id 순서(0부터)입니다.
	      pack-unit-portraits.ps1 과 같은 정렬을 사용합니다.

	사용 예:
	  local info = UnitPortraitUtil.get(101)
	  UnitPortraitUtil.apply(imageLabel, 101)
]]

local Shared = script.Parent.Parent
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Data = Shared:WaitForChild("Data")
local UnitModelData = require(Data:WaitForChild("UnitModelData"))

local CELL_SIZE = 256
local PADDING = 2
local GRID = 4
local ATLAS_SIZE = 1024
local SLOTS_PER_ATLAS = GRID * GRID
local CONTENT_SIZE = CELL_SIZE - PADDING * 2

-- 4x4 레이아웃으로 다시 만든 PNG를 Roblox에 업로드한 뒤 새 Image AssetId를 넣습니다.
--   [1] = UnitPortraitAtlas_1.png
--   [2] = UnitPortraitAtlas_2.png
--   [3] = UnitPortraitAtlas_3.png
-- 이전 7x7 아틀라스 AssetId는 슬롯 배치가 다르므로 여기에 넣지 않습니다.
-- 키가 없거나 0이면 액세서리/셔츠 rbxthumb 폴백을 사용합니다.
local ATLAS_IMAGE_IDS: { [number]: number } = {[1]=108948810698812,[2]=113665894654727,[3]=98526511304314}

export type PortraitInfo = {
	Image: string,
	ImageRectOffset: Vector2,
	ImageRectSize: Vector2,
	AtlasIndex: number,
	SlotIndex: number,
	HasAtlas: boolean,
}

export type AtlasLayout = {
	CellSize: number,
	Padding: number,
	Grid: number,
	AtlasSize: number,
	SlotsPerAtlas: number,
	ContentSize: number,
}

type ImageGui = ImageLabel | ImageButton

local function setImageGui(
	image: ImageGui,
	imageUrl: string,
	rectOffset: Vector2,
	rectSize: Vector2,
	imageColor3: Color3?
)
	local gui = image :: ImageLabel
	gui.Image = imageUrl
	gui.ImageRectOffset = rectOffset
	gui.ImageRectSize = rectSize
	if imageColor3 ~= nil then
		gui.ImageColor3 = imageColor3
	end
end

local UnitPortraitUtil = {}

UnitPortraitUtil.CellSize = CELL_SIZE
UnitPortraitUtil.Padding = PADDING
UnitPortraitUtil.Grid = GRID
UnitPortraitUtil.AtlasSize = ATLAS_SIZE
UnitPortraitUtil.SlotsPerAtlas = SLOTS_PER_ATLAS
UnitPortraitUtil.ContentSize = CONTENT_SIZE

local slotByUnitModelId: { [number]: number } = {}
for index, unitModelId in UnitModelData.getAllModelIds() do
	slotByUnitModelId[unitModelId] = index - 1
end

local function toAssetUrl(assetId: number): string
	return `rbxassetid://{assetId}`
end

local function toThumbUrl(assetId: number): string
	return `rbxthumb://type=Asset&id={assetId}&w=150&h=150`
end

local function getFallbackThumbId(unitModelId: number): number?
	local model = UnitModelData.getModel(unitModelId)
	if model == nil then
		return nil
	end

	local accessoryId = model.AccessoryIDs[1]
	if typeof(accessoryId) == "number" and accessoryId > 0 then
		return accessoryId
	end

	if model.ShirtID > 0 then
		return model.ShirtID
	end

	return nil
end

function UnitPortraitUtil.getLayout(): AtlasLayout
	return {
		CellSize = CELL_SIZE,
		Padding = PADDING,
		Grid = GRID,
		AtlasSize = ATLAS_SIZE,
		SlotsPerAtlas = SLOTS_PER_ATLAS,
		ContentSize = CONTENT_SIZE,
	}
end

function UnitPortraitUtil.getSlotIndex(unitModelId: number): number?
	return slotByUnitModelId[unitModelId]
end

function UnitPortraitUtil.getAtlasCell(slotIndex: number): (number, number, number)
	local atlasIndex = math.floor(slotIndex / SLOTS_PER_ATLAS) + 1
	local localSlot = slotIndex % SLOTS_PER_ATLAS
	local column = localSlot % GRID
	local row = math.floor(localSlot / GRID)
	return atlasIndex, column, row
end

function UnitPortraitUtil.get(unitModelId: number): PortraitInfo?
	if UnitModelData.getModel(unitModelId) == nil then
		return nil
	end

	local slotIndex = slotByUnitModelId[unitModelId]
	if slotIndex == nil then
		return nil
	end

	local atlasIndex, column, row = UnitPortraitUtil.getAtlasCell(slotIndex)
	local atlasAssetId = ATLAS_IMAGE_IDS[atlasIndex]
	if typeof(atlasAssetId) == "number" and atlasAssetId > 0 then
		return {
			Image = toAssetUrl(atlasAssetId),
			ImageRectOffset = Vector2.new(column * CELL_SIZE + PADDING, row * CELL_SIZE + PADDING),
			ImageRectSize = Vector2.new(CONTENT_SIZE, CONTENT_SIZE),
			AtlasIndex = atlasIndex,
			SlotIndex = slotIndex,
			HasAtlas = true,
		}
	end

	local thumbId = getFallbackThumbId(unitModelId)
	if thumbId == nil then
		return nil
	end

	return {
		Image = toThumbUrl(thumbId),
		ImageRectOffset = Vector2.zero,
		ImageRectSize = Vector2.zero,
		AtlasIndex = atlasIndex,
		SlotIndex = slotIndex,
		HasAtlas = false,
	}
end

function UnitPortraitUtil.clear(image: ImageGui)
	setImageGui(image, "", Vector2.zero, Vector2.zero, nil)
end

function UnitPortraitUtil.apply(image: ImageGui, unitModelId: number?): boolean
	if unitModelId == nil then
		UnitPortraitUtil.clear(image)
		return false
	end

	local info = UnitPortraitUtil.get(unitModelId)
	if info == nil then
		UnitPortraitUtil.clear(image)
		return false
	end

	setImageGui(image, info.Image, info.ImageRectOffset, info.ImageRectSize, ColorConstants.Common.ImageTint)
	return true
end

function UnitPortraitUtil.getAtlasAssetIds(): { number }
	local indexes: { number } = {}
	for index, assetId in ATLAS_IMAGE_IDS do
		if typeof(assetId) == "number" and assetId > 0 then
			table.insert(indexes, index)
		end
	end
	table.sort(indexes)
	local assetIds: { number } = {}
	for _, index in indexes do
		table.insert(assetIds, ATLAS_IMAGE_IDS[index])
	end
	return assetIds
end

function UnitPortraitUtil.setAtlasImageId(atlasIndex: number, assetId: number)
	ATLAS_IMAGE_IDS[atlasIndex] = assetId
end

return UnitPortraitUtil
