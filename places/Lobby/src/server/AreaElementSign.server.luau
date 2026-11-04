--!strict
--[[
	AreaElementSign (Server)
	역할: AreaType 이 Element 인 지역의 로비 표지를 속성으로 맞춥니다.
	      Workspace.Areas.AreaN.Element.SurfaceGui.Frame.ImageLabel 에
	      AreaDataSheet.Element 아이콘을 넣습니다. 이미지 테두리는 없습니다.
	      Workspace.Areas.AreaN.AreaBase.Force 색은 ElementDataSheet.ColorHex 입니다.
	      AreaType 이 Raid 이면 같은 ImageLabel 에 레이드 아이콘 10076 을 넣습니다.
	      진입 창이 여는 AreaDataSheet.Id 는 AreaBase.Value 를 쓰고, 없으면 폴더 번호입니다.
]]

local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local AreaData = require(Data:WaitForChild("AreaData"))
local Enums = require(Shared:WaitForChild("Enums"))
local VFXData = require(Data:WaitForChild("VFXData"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))

local AREAS_FOLDER_NAME = "Areas"
local AREA_NAME_PATTERN = "^Area(%d+)$"
local ELEMENT_PART_NAME = "Element"
local SURFACE_GUI_NAME = "SurfaceGui"
local FRAME_NAME = "Frame"
local IMAGE_NAME = "ImageLabel"
local BASE_NAMES = { "AreaBase", "Base" }
local FORCE_NAME = "Force"
local VALUE_NAME = "Value"
local WAIT_SECONDS = 15

local function readValueNumber(valueObject: Instance): number?
	if valueObject:IsA("IntValue") or valueObject:IsA("NumberValue") then
		local value = valueObject.Value
		if value > 0 then
			return math.floor(value)
		end
	elseif valueObject:IsA("StringValue") then
		local parsed = tonumber(valueObject.Value)
		if parsed ~= nil and parsed > 0 then
			return math.floor(parsed)
		end
	end

	return nil
end

local function areaIdFromFolder(folder: Instance): number?
	for _, baseName in BASE_NAMES do
		local base = folder:FindFirstChild(baseName)
		if base == nil then
			continue
		end

		local valueObject = base:FindFirstChild(VALUE_NAME)
		if valueObject ~= nil then
			local fromValue = readValueNumber(valueObject)
			if fromValue ~= nil and AreaData.getArea(fromValue) ~= nil then
				return fromValue
			end
		end
	end

	local digits = string.match(folder.Name, AREA_NAME_PATTERN)
	local namedId = if digits ~= nil then tonumber(digits) else nil
	if namedId ~= nil and AreaData.getArea(namedId) ~= nil then
		return namedId
	end

	return nil
end

local function clearImageBorder(image: ImageLabel)
	image.BorderSizePixel = 0
	for _, child in image:GetChildren() do
		if child:IsA("UIStroke") then
			child:Destroy()
		end
	end
end

local function applyItemIcon(image: ImageLabel, itemId: number, label: string)
	if not ItemIconUtil.apply(image, itemId) then
		warn(`[AreaElementSign] {label} 아이콘({itemId})을 적용하지 못했습니다.`)
	end

	image.ScaleType = Enum.ScaleType.Fit
	image.BackgroundTransparency = 1
	clearImageBorder(image)
end

local function applyIcon(image: ImageLabel, element: Enums.ElementType)
	local itemId = UnitTemplateUtil.getElementItemId(element)
	if itemId == nil then
		warn(`[AreaElementSign] 속성 {element} 아이콘을 적용하지 못했습니다.`)
		return
	end

	applyItemIcon(image, itemId, `속성 {element}`)
end

local function findElementImage(folder: Instance): ImageLabel?
	local elementPart = folder:WaitForChild(ELEMENT_PART_NAME, WAIT_SECONDS)
	local surface = if elementPart ~= nil then elementPart:WaitForChild(SURFACE_GUI_NAME, WAIT_SECONDS) else nil
	local frame = if surface ~= nil then surface:WaitForChild(FRAME_NAME, WAIT_SECONDS) else nil
	local image = if frame ~= nil then frame:WaitForChild(IMAGE_NAME, WAIT_SECONDS) else nil
	if image ~= nil and image:IsA("ImageLabel") then
		return image
	end

	warn(`[AreaElementSign] Workspace.Areas.{folder.Name}.Element.SurfaceGui.Frame.ImageLabel 을 찾지 못했습니다.`)
	return nil
end

local function paintForce(force: Instance, color: Color3): boolean
	if force:IsA("BasePart") then
		force.Color = color
		return true
	end

	if not force:IsA("Model") then
		return false
	end

	local painted = false
	for _, descendant in force:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Color = color
			painted = true
		end
	end

	return painted
end

local function applyAreaElement(folder: Instance)
	if string.match(folder.Name, AREA_NAME_PATTERN) == nil then
		return
	end

	local areaId = areaIdFromFolder(folder)
	if areaId == nil then
		return
	end

	local area = AreaData.getArea(areaId)
	if area == nil then
		return
	end

	if area.AreaType == Enums.AreaType.Raid then
		local raidImage = findElementImage(folder)
		if raidImage ~= nil then
			applyItemIcon(raidImage, UIIconIds.Raid, "레이드")
		end
		return
	end

	if area.AreaType ~= Enums.AreaType.Element or area.Element == nil then
		return
	end

	local elementVisual = VFXData.Element[area.Element]
	if elementVisual == nil then
		warn(`[AreaElementSign] Area {areaId} 속성 {area.Element} 색을 ElementDataSheet 에서 찾지 못했습니다.`)
		return
	end
	local color = elementVisual.Color

	local image = findElementImage(folder)
	if image ~= nil then
		applyIcon(image, area.Element)
	end

	local base = folder:FindFirstChild(BASE_NAMES[1]) or folder:WaitForChild(BASE_NAMES[1], WAIT_SECONDS)
	if base == nil then
		base = folder:FindFirstChild(BASE_NAMES[2])
	end

	local force = if base ~= nil then base:FindFirstChild(FORCE_NAME) or base:WaitForChild(FORCE_NAME, WAIT_SECONDS) else nil
	if force == nil or not paintForce(force, color) then
		warn(`[AreaElementSign] Workspace.Areas.{folder.Name}.AreaBase.Force 색을 적용하지 못했습니다.`)
	end
end

local function bindAreas(areasFolder: Instance)
	local function watch(folder: Instance)
		task.spawn(applyAreaElement, folder)
		folder.ChildAdded:Connect(function(child)
			if child.Name == ELEMENT_PART_NAME or child.Name == BASE_NAMES[1] or child.Name == BASE_NAMES[2] then
				task.spawn(applyAreaElement, folder)
			end
		end)
	end

	for _, child in areasFolder:GetChildren() do
		watch(child)
	end

	areasFolder.ChildAdded:Connect(watch)
end

local areasFolder = Workspace:WaitForChild(AREAS_FOLDER_NAME, WAIT_SECONDS)
if areasFolder == nil then
	warn("[AreaElementSign] Workspace.Areas 를 찾지 못했습니다.")
	return
end

bindAreas(areasFolder)
