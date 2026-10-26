--!strict
--[[
	AreaRewardPortrait (Server)
	역할: AreaType 이 Normal 인 지역은 마지막 스테이지의 FirstClearReward 유닛을
	      AreaN.Reward.SurfaceGui.Frame.ImageLabel 에 유닛 포트레이트로 넣습니다.
	      나이트 등 다른 지역은 기존처럼 별 보상 중 첫 유닛만 넣습니다.
	      유닛 보상이 없으면 표지판 이미지는 바꾸지 않습니다.
	      진입 창이 여는 AreaDataSheet.Id 는 AreaBase.Value 를 쓰고, 없으면 폴더 번호입니다.
]]

local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local AreaData = require(Data:WaitForChild("AreaData"))
local AreaReward = require(Shared:WaitForChild("AreaReward"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local Enums = require(Shared:WaitForChild("Enums"))
local GradeData = require(Data:WaitForChild("GradeData"))
local RewardData = require(Data:WaitForChild("RewardData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local UnitPortraitUtil = require(Util:WaitForChild("UnitPortraitUtil"))

local AREAS_FOLDER_NAME = "Areas"
local AREA_NAME_PATTERN = "^Area(%d+)$"
local REWARD_PART_NAME = "Reward"
local SURFACE_GUI_NAME = "SurfaceGui"
local FRAME_NAME = "Frame"
local IMAGE_NAME = "ImageLabel"
local BASE_NAMES = { "AreaBase", "Base" }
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

local function gradeColor(unitId: number): Color3?
	local unit = UnitData.getUnit(unitId)
	if unit == nil then
		return nil
	end

	local grade = GradeData.getGrade(unit.Grade)
	if grade == nil then
		return nil
	end

	return grade.Color
end

local function clearRewardUnitId(areaId: number): number?
	local area = AreaData.getArea(areaId)
	if area == nil or area.AreaType ~= Enums.AreaType.Normal then
		return nil
	end
	local maxStage = AreaStageData.getMaxStage(areaId)
	local finale = if maxStage > 0 then AreaStageData.getStage(areaId, maxStage) else nil
	local rewardId = if finale ~= nil then finale.FirstClearReward else 0
	if rewardId <= 0 then
		warn(`[AreaRewardPortrait] Area {areaId} 마지막 스테이지 첫 클리어 보상이 없습니다.`)
		return nil
	end

	local reward = RewardData.getReward(rewardId)
	if reward == nil then
		warn(`[AreaRewardPortrait] Area {areaId} 첫 클리어 보상 {rewardId} 를 RewardDataSheet 에서 찾지 못했습니다.`)
		return nil
	end
	if reward.RewardType ~= Enums.RewardType.Unit or reward.RewardValue <= 0 then
		warn(`[AreaRewardPortrait] Area {areaId} 첫 클리어 보상 {rewardId} 는 유닛 보상이 아닙니다.`)
		return nil
	end

	return math.floor(reward.RewardValue)
end

local function fillPortrait(image: ImageLabel, unitId: number): boolean
	if not UnitPortraitUtil.apply(image, unitId) then
		return false
	end

	image.AnchorPoint = Vector2.new(0.5, 0.5)
	image.Position = UDim2.fromScale(0.5, 0.5)
	image.ScaleType = Enum.ScaleType.Crop
	image.BackgroundTransparency = 1
	local frame = image.Parent
	if frame ~= nil and frame:IsA("GuiObject") then
		frame.ClipsDescendants = true
	end
	return true
end

local function applyAreaPortrait(folder: Instance)
	if string.match(folder.Name, AREA_NAME_PATTERN) == nil then
		return
	end

	local areaId = areaIdFromFolder(folder)
	if areaId == nil then
		return
	end

	local area = AreaData.getArea(areaId)
	local unitId = if area ~= nil and area.AreaType == Enums.AreaType.Normal
		then clearRewardUnitId(areaId)
		else select(2, AreaReward.getFirstUnitReward(areaId))
	if unitId == nil then
		return
	end

	local rewardPart = folder:WaitForChild(REWARD_PART_NAME, WAIT_SECONDS)
	local surface = if rewardPart ~= nil then rewardPart:WaitForChild(SURFACE_GUI_NAME, WAIT_SECONDS) else nil
	local frame = if surface ~= nil then surface:WaitForChild(FRAME_NAME, WAIT_SECONDS) else nil
	local image = if frame ~= nil then frame:WaitForChild(IMAGE_NAME, WAIT_SECONDS) else nil
	if image == nil or not image:IsA("ImageLabel") then
		warn(`[AreaRewardPortrait] Workspace.Areas.{folder.Name}.Reward.SurfaceGui.Frame.ImageLabel 을 찾지 못했습니다.`)
		return
	end

	if not fillPortrait(image, unitId) then
		warn(`[AreaRewardPortrait] Area {areaId} 유닛 {unitId} 포트레이트를 적용하지 못했습니다.`)
	end

	local stroke = image:WaitForChild("UIStroke", WAIT_SECONDS)
	local color = gradeColor(unitId)
	if stroke ~= nil and stroke:IsA("UIStroke") and color ~= nil then
		stroke.Color = color
	elseif color == nil then
		warn(`[AreaRewardPortrait] Area {areaId} 유닛 {unitId} 등급 색을 찾지 못했습니다.`)
	else
		warn(`[AreaRewardPortrait] Workspace.Areas.{folder.Name}.Reward.SurfaceGui.Frame.ImageLabel.UIStroke 을 찾지 못했습니다.`)
	end
end

local function bindAreas(areasFolder: Instance)
	for _, child in areasFolder:GetChildren() do
		task.spawn(applyAreaPortrait, child)
	end

	areasFolder.ChildAdded:Connect(function(child)
		task.spawn(applyAreaPortrait, child)
	end)
end

local areasFolder = Workspace:WaitForChild(AREAS_FOLDER_NAME, WAIT_SECONDS)
if areasFolder == nil then
	warn("[AreaRewardPortrait] Workspace.Areas 를 찾지 못했습니다.")
	return
end

bindAreas(areasFolder)
