--!strict
--[[
	AreaRewardIcon (Server)
	역할: Workspace.Areas.AreaN.RewardIconLeft / RewardIconRight 의
	      SurfaceGui.Frame.ImageLabel 에, 그 ImageLabel.Value 아이템 번호의
	      ItemIconAtlas 칸을 그립니다.
	      파트가 없는 지역은 건너뜁니다.
]]

-- local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")

local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))

local AREAS_FOLDER_NAME = "Areas"
local AREA_NAME_PATTERN = "^Area(%d+)$"
local ICON_PART_NAMES = { "RewardIconLeft", "RewardIconRight" }
local SURFACE_GUI_NAME = "SurfaceGui"
local FRAME_NAME = "Frame"
local IMAGE_NAME = "ImageLabel"
local VALUE_NAME = "Value"
local WAIT_SECONDS = 15
-- local SWAY_DEGREES = 25
-- local SWAY_HALF_SECONDS = 0.6
-- local SWAY_BOUND = "RewardIconSwayBound"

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

local function applyItemIcon(image: ImageLabel, itemId: number, label: string)
	if not ItemIconUtil.apply(image, itemId) then
		warn(`[AreaRewardIcon] {label} 아이콘({itemId})을 적용하지 못했습니다.`)
		return
	end

	image.ScaleType = Enum.ScaleType.Fit
	image.BackgroundTransparency = 1
end

local function paintImage(image: ImageLabel, label: string)
	local valueObject = image:FindFirstChild(VALUE_NAME)
	if valueObject == nil then
		warn(`[AreaRewardIcon] {label}.Value 를 찾지 못했습니다.`)
		return
	end

	local itemId = readValueNumber(valueObject)
	if itemId == nil then
		warn(`[AreaRewardIcon] {label}.Value 아이템 번호를 읽지 못했습니다.`)
		return
	end

	applyItemIcon(image, itemId, label)
end

-- Rotation -25 와 25 를 1.2초에 한 번 왕복합니다.
-- local function swayImage(image: ImageLabel)
-- 	if image:GetAttribute(SWAY_BOUND) == true then
-- 		return
-- 	end
-- 	image:SetAttribute(SWAY_BOUND, true)
-- 	image.Rotation = -SWAY_DEGREES
-- 	local tween = TweenService:Create(
-- 		image,
-- 		TweenInfo.new(SWAY_HALF_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
-- 		{ Rotation = SWAY_DEGREES }
-- 	)
-- 	tween:Play()
-- end

local function bindImage(image: ImageLabel, label: string)
	paintImage(image, label)
	-- swayImage(image)
	local valueObject = image:FindFirstChild(VALUE_NAME)
	if valueObject ~= nil and valueObject:IsA("ValueBase") and valueObject:GetAttribute("RewardIconBound") ~= true then
		valueObject:SetAttribute("RewardIconBound", true)
		valueObject.Changed:Connect(function()
			paintImage(image, label)
		end)
	end
end

local function findImage(part: Instance, label: string): ImageLabel?
	local surface = part:FindFirstChild(SURFACE_GUI_NAME) or part:WaitForChild(SURFACE_GUI_NAME, WAIT_SECONDS)
	local frame = if surface ~= nil then surface:FindFirstChild(FRAME_NAME) or surface:WaitForChild(FRAME_NAME, WAIT_SECONDS) else nil
	local image = if frame ~= nil then frame:FindFirstChild(IMAGE_NAME) or frame:WaitForChild(IMAGE_NAME, WAIT_SECONDS) else nil
	if image ~= nil and image:IsA("ImageLabel") then
		return image
	end

	warn(`[AreaRewardIcon] {label} 을 찾지 못했습니다.`)
	return nil
end

local function applyPart(folder: Instance, partName: string)
	local part = folder:FindFirstChild(partName)
	if part == nil then
		return
	end

	local label = `Workspace.Areas.{folder.Name}.{partName}.SurfaceGui.Frame.ImageLabel`
	local image = findImage(part, label)
	if image == nil then
		return
	end

	bindImage(image, label)
end

local function applyArea(folder: Instance)
	if string.match(folder.Name, AREA_NAME_PATTERN) == nil then
		return
	end

	for _, partName in ICON_PART_NAMES do
		applyPart(folder, partName)
	end
end

local function bindAreas(areasFolder: Instance)
	local function watch(folder: Instance)
		task.spawn(applyArea, folder)
		folder.ChildAdded:Connect(function(child)
			if child.Name == ICON_PART_NAMES[1] or child.Name == ICON_PART_NAMES[2] then
				task.spawn(applyPart, folder, child.Name)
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
	warn("[AreaRewardIcon] Workspace.Areas 를 찾지 못했습니다.")
	return
end

bindAreas(areasFolder)
