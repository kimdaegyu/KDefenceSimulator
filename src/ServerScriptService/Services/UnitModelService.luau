--!strict
--[[
	UnitModelService
	역할: UnitModelDataSheet 기반 R15 BlockAvatar 유닛 모델 생성·설정.
]]

local InsertService = game:GetService("InsertService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local R15RigUtil = require(Util:WaitForChild("R15RigUtil"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))

local UnitModelService = {}

local unitsFolder: Folder? = nil
local pendingAccessoryDescriptions: { [Model]: HumanoidDescription } = {}

local function getUnitsFolder(): Folder
	if unitsFolder == nil then
		local existingFolder = Workspace:FindFirstChild("Units")
		if existingFolder and existingFolder:IsA("Folder") then
			unitsFolder = existingFolder
		else
			local folder = Instance.new("Folder")
			folder.Name = "Units"
			folder.Parent = Workspace
			unitsFolder = folder
		end
	end

	return unitsFolder :: Folder
end

local function toAssetUrl(assetId: number): string
	return `rbxassetid://{assetId}`
end

--local WHITE_COLOR = Color3.fromRGB(255, 255, 255)
--local WHITE_BRICK_COLOR = BrickColor.new("White")
local LIGHT_ORANGE_COLOR = Color3.fromRGB(234,184,146)
local LIGHT_ORANGE_BRICK_COLOR = BrickColor.new("Light orange")

type AccessoryPlan = {
	AssetId: number,
	AccessoryType: Enum.AccessoryType,
	IsLayered: boolean,
}

local function inspectAccessoryAsset(assetId: number): AccessoryPlan?
	local success, loadedAsset = pcall(function()
		return InsertService:LoadAsset(assetId)
	end)

	if not success or loadedAsset == nil then
		-- InsertService 로 못 불러오는 Layered Hair 등은 Description 경로로 적용합니다.
		return {
			AssetId = assetId,
			AccessoryType = Enum.AccessoryType.Hair,
			IsLayered = true,
		}
	end

	local accessory = loadedAsset:FindFirstChildWhichIsA("Accessory", true)
	if accessory == nil then
		loadedAsset:Destroy()
		warn(`[UnitModelService] Asset {assetId} is not an Accessory.`)
		return nil
	end

	local accessoryType = accessory.AccessoryType
	if accessoryType == Enum.AccessoryType.Unknown then
		accessoryType = Enum.AccessoryType.Hat
	end

	local plan: AccessoryPlan = {
		AssetId = assetId,
		AccessoryType = accessoryType,
		IsLayered = accessory:FindFirstChildWhichIsA("WrapLayer", true) ~= nil,
	}

	loadedAsset:Destroy()
	return plan
end

local function appendAccessoryPlans(description: HumanoidDescription, accessoryIds: { number })
	if #accessoryIds == 0 then
		return
	end

	local rigidHatIds: { number } = {}
	local rigidHairIds: { number } = {}
	local layeredAccessories: { { AssetId: number, AccessoryType: Enum.AccessoryType, Order: number, IsLayered: boolean } } =
		{}
	local layeredOrder = 1

	for _, assetId in accessoryIds do
		local plan = inspectAccessoryAsset(assetId)
		if plan == nil then
			continue
		end

		if plan.IsLayered then
			table.insert(layeredAccessories, {
				AssetId = plan.AssetId,
				AccessoryType = plan.AccessoryType,
				Order = layeredOrder,
				IsLayered = true,
			})
			layeredOrder += 1
		elseif plan.AccessoryType == Enum.AccessoryType.Hair then
			table.insert(rigidHairIds, plan.AssetId)
		else
			table.insert(rigidHatIds, plan.AssetId)
		end
	end

	if #rigidHatIds > 0 then
		local stringIds = table.create(#rigidHatIds)
		for index, assetId in rigidHatIds do
			stringIds[index] = tostring(assetId)
		end
		description.HatAccessory = table.concat(stringIds, ",")
	end

	if #rigidHairIds > 0 then
		local stringIds = table.create(#rigidHairIds)
		for index, assetId in rigidHairIds do
			stringIds[index] = tostring(assetId)
		end
		description.HairAccessory = table.concat(stringIds, ",")
	end

	if #layeredAccessories > 0 then
		description:SetAccessories(layeredAccessories, false)
	end
end

local function descriptionHasLayeredAccessories(description: HumanoidDescription): boolean
	return #description:GetAccessories(false) > 0
end

local function buildHumanoidDescription(modelStats: UnitModelData.UnitModelStats): HumanoidDescription
	local description = Instance.new("HumanoidDescription")

	description.HeadColor = LIGHT_ORANGE_COLOR
	description.TorsoColor = LIGHT_ORANGE_COLOR
	description.LeftArmColor = LIGHT_ORANGE_COLOR
	description.RightArmColor = LIGHT_ORANGE_COLOR
	description.LeftLegColor = LIGHT_ORANGE_COLOR
	description.RightLegColor = LIGHT_ORANGE_COLOR

	local scale = modelStats.Scale
	description.HeightScale = scale
	description.WidthScale = scale
	description.DepthScale = scale
	description.HeadScale = scale
	description.BodyTypeScale = 0

	if modelStats.ShirtID > 0 then
		description.Shirt = modelStats.ShirtID
	end
	if modelStats.PantsID > 0 then
		description.Pants = modelStats.PantsID
	end

	appendAccessoryPlans(description, modelStats.AccessoryIDs)

	return description
end

local function applyBodyColorsWhite(model: Model)
	local bodyColors = model:FindFirstChildOfClass("BodyColors")
	if bodyColors then
		bodyColors.HeadColor = LIGHT_ORANGE_BRICK_COLOR
		bodyColors.TorsoColor = LIGHT_ORANGE_BRICK_COLOR
		bodyColors.LeftArmColor = LIGHT_ORANGE_BRICK_COLOR
		bodyColors.RightArmColor = LIGHT_ORANGE_BRICK_COLOR
		bodyColors.LeftLegColor = LIGHT_ORANGE_BRICK_COLOR
		bodyColors.RightLegColor = LIGHT_ORANGE_BRICK_COLOR
		return
	end

	for _, part in model:GetChildren() do
		if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" then
			part.BrickColor = LIGHT_ORANGE_BRICK_COLOR
		end
	end
end

local function removeLegacyFaceDecal(head: BasePart)
	local existingFace = head:FindFirstChild("face")
	if existingFace and existingFace:IsA("Decal") then
		existingFace:Destroy()
	end
end

local function prepareMeshPartHead(model: Model)
	local head = model:FindFirstChild("Head")
	if head and head:IsA("MeshPart") then
		removeLegacyFaceDecal(head)
	end
end

local function applyShirt(model: Model, shirtId: number)
	if shirtId <= 0 then
		return
	end

	local existingShirt = model:FindFirstChildOfClass("Shirt")
	local shirt: Shirt
	if existingShirt then
		shirt = existingShirt
	else
		shirt = Instance.new("Shirt")
		shirt.Parent = model
	end

	shirt.ShirtTemplate = toAssetUrl(shirtId)
end

local function applyPants(model: Model, pantsId: number)
	if pantsId <= 0 then
		return
	end

	local existingPants = model:FindFirstChildOfClass("Pants")
	local pants: Pants
	if existingPants then
		pants = existingPants
	else
		pants = Instance.new("Pants")
		pants.Parent = model
	end

	pants.PantsTemplate = toAssetUrl(pantsId)
end

local function applyClothingFromStats(model: Model, modelStats: UnitModelData.UnitModelStats)
	applyShirt(model, modelStats.ShirtID)
	applyPants(model, modelStats.PantsID)
end

-- BodyColors → Head → Shirt/Pants. Accessory 는 HumanoidDescription 경로로 적용합니다.
local function applyAppearanceFromStats(model: Model, modelStats: UnitModelData.UnitModelStats)
	applyBodyColorsWhite(model)
	prepareMeshPartHead(model)
	applyClothingFromStats(model, modelStats)
end

local function applyAccessoryDescription(humanoid: Humanoid, description: HumanoidDescription, instanceId: string)
	local success, err = pcall(function()
		humanoid:ApplyDescription(description)
	end)

	if not success then
		warn(`[UnitModelService] Failed to apply accessory description for '{instanceId}': {err}`)
	end
end

local function applyModelMetadata(model: Model, unitId: string, modelStats: UnitModelData.UnitModelStats)
	model:SetAttribute("UnitType", unitId)
	model:SetAttribute("FaceID", modelStats.FaceID)
	model:SetAttribute("Anim_Idle", modelStats.Anim_Idle)
	model:SetAttribute("Anim_Walk", modelStats.Anim_Walk)
	model:SetAttribute("Anim_Attack", modelStats.Anim_Attack)
	model:SetAttribute("Anim_Death", modelStats.Anim_Death)

	if modelStats.ProjectileID ~= nil then
		model:SetAttribute("ProjectileID", modelStats.ProjectileID)
	end

	model:SetAttribute("UnitState", Enums.UnitState.Idle)
	model:SetAttribute("RigReady", true)
end

function UnitModelService.createUnitModel(unitId: string, instanceId: string): Model?
	local modelStats = UnitModelData.getModel(unitId)
	if modelStats == nil then
		warn(`[UnitModelService] No model data for unit '{unitId}'.`)
		return nil
	end

	local description = buildHumanoidDescription(modelStats)
	local model = Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	model.Name = instanceId

	local humanoid = model:FindFirstChildOfClass("Humanoid")

	R15RigUtil.ensureR15Rig(model)
	applyAppearanceFromStats(model, modelStats)
	applyModelMetadata(model, unitId, modelStats)

	if humanoid and descriptionHasLayeredAccessories(description) then
		pendingAccessoryDescriptions[model] = description
		model.Destroying:Connect(function()
			pendingAccessoryDescriptions[model] = nil
		end)
	end

	return model
end

function UnitModelService.publishUnitModel(model: Model)
	model.Parent = getUnitsFolder()

	local description = pendingAccessoryDescriptions[model]
	if description == nil then
		return
	end

	pendingAccessoryDescriptions[model] = nil

	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return
	end

	applyAccessoryDescription(humanoid, description, model.Name)

	local unitType = model:GetAttribute("UnitType")
	if typeof(unitType) == "string" then
		local modelStats = UnitModelData.getModel(unitType)
		if modelStats ~= nil then
			applyClothingFromStats(model, modelStats)
		end
	end
end

function UnitModelService.spawnUnitModel(unitId: string, position: Vector3, instanceId: string): Model?
	local model = UnitModelService.createUnitModel(unitId, instanceId)
	if model == nil then
		return nil
	end

	local rootPart = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	if rootPart then
		model:PivotTo(CFrame.new(position))
	else
		model:MoveTo(position)
	end

	UnitModelService.publishUnitModel(model)

	return model
end

function UnitModelService.destroyUnitModel(model: Model?)
	if model and model.Parent then
		model:Destroy()
	end
end

return UnitModelService
