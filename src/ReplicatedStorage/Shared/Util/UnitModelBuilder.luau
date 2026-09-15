--!strict
--[[
	UnitModelBuilder
	역할: UnitModelDataSheet 기반 R15 Mesh Avatar 유닛 모델 생성·표시.
	      InsertService/MarketplaceService/Players API 를 사용하므로 클라이언트에서도 동작합니다.
]]

local InsertService = game:GetService("InsertService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Util = Shared:WaitForChild("Util")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local R15RigUtil = require(Util:WaitForChild("R15RigUtil"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))

export type PresentOptions = {
	surfaceY: number?,
	yawDegrees: number?,
	standX: number?,
	standZ: number?,
}

local UnitModelBuilder = {}

local pendingAccessoryDescriptions: { [Model]: HumanoidDescription? } = {}

local cachedBaseDescription: HumanoidDescription? = nil
local assetTypeCache: { [number]: number } = {}
local accessoryPlanCache: { [number]: AccessoryPlan? } = {}
local toolTemplateCache: { [number]: Tool } = {}
local unitTemplateCache: { [number]: Model } = {}
local buildingTemplates: { [number]: boolean } = {}
local templateFolder: Folder? = nil

local function getTemplateFolder(): Folder
	if templateFolder ~= nil and templateFolder.Parent ~= nil then
		return templateFolder
	end

	local targetParent: Instance
	if RunService:IsServer() then
		targetParent = game:GetService("ServerStorage")
	else
		targetParent = ReplicatedStorage
	end

	local folderName = "UnitModelBuilderTemplates"
	local existing = targetParent:FindFirstChild(folderName)
	if existing ~= nil and existing:IsA("Folder") then
		templateFolder = existing
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = folderName
	folder.Parent = targetParent
	templateFolder = folder
	return folder
end

local clothingTemplateCache: { [number]: string } = {}

local PACKAGED_ANIMATION_ASSET_TYPES: { [number]: boolean } = {
	[48] = true,
	[50] = true,
	[51] = true,
	[52] = true,
	[53] = true,
	[54] = true,
	[55] = true,
	[61] = true,
	[78] = true,
}

local animationClipCache: { [number]: number } = {}

local ASSET_TYPE_GEAR = 19

local LIGHT_ORANGE_COLOR = ColorConstants.UnitModel.LightOrange
local LIGHT_ORANGE_BRICK_COLOR = BrickColor.new("Light orange")

local R15_MESH_MAN_BUNDLE = {
	Torso = 86500008,
	RightArm = 86500036,
	LeftArm = 86500054,
	LeftLeg = 86500064,
	RightLeg = 86500078,
	Head = 10725826963,
}

local R15_MESH_MAN_OUTFIT_ID = 131929496

local REST_GRIP_VALUE_NAME = "RestGripC0"
local MUZZLE_NAMES: { [string]: boolean } = {
	Muzzle = true,
	MuzzleAttachment = true,
	FirePoint = true,
	BarrelAttachment = true,
}

type AccessoryPlan = {
	AssetId: number,
	AccessoryType: Enum.AccessoryType,
	IsLayered: boolean,
}

type LayeredAccessoryDesc = {
	AssetId: number,
	AccessoryType: Enum.AccessoryType,
	Order: number,
	IsLayered: boolean,
	Puffiness: number,
}

local function toAssetUrl(assetId: number): string
	return `rbxassetid://{assetId}`
end

local function resolveClothingTemplateUrl(assetId: number, clothingClass: string): string
	local cached = clothingTemplateCache[assetId]
	if cached ~= nil then
		return cached
	end

	local success, loadedAsset = pcall(function()
		return InsertService:LoadAsset(assetId)
	end)

	if success and typeof(loadedAsset) == "Instance" then
		local clothing = loadedAsset:FindFirstChildWhichIsA(clothingClass, true)
		if clothing ~= nil then
			local template = if clothing:IsA("Shirt")
				then clothing.ShirtTemplate
				elseif clothing:IsA("Pants") then clothing.PantsTemplate
				else ""
			loadedAsset:Destroy()
			if template ~= "" then
				clothingTemplateCache[assetId] = template
				return template
			end
		else
			loadedAsset:Destroy()
		end
	end

	local fallback = toAssetUrl(assetId)
	clothingTemplateCache[assetId] = fallback
	return fallback
end

local function getAssetTypeId(assetId: number): number?
	local cached = assetTypeCache[assetId]
	if cached ~= nil then
		return cached
	end

	local success, info = pcall(function()
		return MarketplaceService:GetProductInfo(assetId)
	end)
	if not success or typeof(info) ~= "table" then
		return nil
	end

	local assetTypeId = (info :: any).AssetTypeId
	if typeof(assetTypeId) ~= "number" then
		return nil
	end

	assetTypeCache[assetId] = assetTypeId
	return assetTypeId
end

local function isHandToolAsset(assetId: number): boolean
	return getAssetTypeId(assetId) == ASSET_TYPE_GEAR
end

local function parseContentAssetId(content: string): number?
	local digits = string.match(content, "(%d+)")
	if digits == nil then
		return nil
	end

	return tonumber(digits)
end

local function findBestAnimationClipId(root: Instance): number?
	local bestId: number? = nil
	local bestWeight = -1

	local function consider(animation: Animation)
		local clipId = parseContentAssetId(animation.AnimationId)
		if clipId == nil or clipId <= 0 then
			return
		end

		local weightChild = animation:FindFirstChild("Weight")
		local weight = 1
		if weightChild ~= nil and weightChild:IsA("NumberValue") then
			weight = weightChild.Value
		end

		if weight > bestWeight then
			bestWeight = weight
			bestId = clipId
		end
	end

	if root:IsA("Animation") then
		consider(root)
	end

	for _, descendant in root:GetDescendants() do
		if descendant:IsA("Animation") then
			consider(descendant)
		end
	end

	return bestId
end

local function resolvePlayableAnimationId(assetId: number): number
	if assetId <= 0 then
		return assetId
	end

	local cached = animationClipCache[assetId]
	if cached ~= nil then
		return cached
	end

	local assetTypeId = getAssetTypeId(assetId)
	if assetTypeId == nil or PACKAGED_ANIMATION_ASSET_TYPES[assetTypeId] ~= true then
		animationClipCache[assetId] = assetId
		return assetId
	end

	local success, loadedAsset = pcall(function()
		return InsertService:LoadAsset(assetId)
	end)

	if success and typeof(loadedAsset) == "Instance" then
		local clipId = findBestAnimationClipId(loadedAsset)
		loadedAsset:Destroy()
		if clipId ~= nil then
			animationClipCache[assetId] = clipId
			return clipId
		end
	end

	animationClipCache[assetId] = assetId
	return assetId
end

local function inspectAccessoryAsset(assetId: number): AccessoryPlan?
	local cached = accessoryPlanCache[assetId]
	if cached ~= nil then
		return cached
	end

	local success, loadedAsset = pcall(function()
		return InsertService:LoadAsset(assetId)
	end)

	if not success or loadedAsset == nil then
		local fallbackPlan: AccessoryPlan = {
			AssetId = assetId,
			AccessoryType = Enum.AccessoryType.Hair,
			IsLayered = true,
		}
		accessoryPlanCache[assetId] = fallbackPlan
		return fallbackPlan
	end

	local accessory = loadedAsset:FindFirstChildWhichIsA("Accessory", true)
	if accessory == nil then
		local hasTool = loadedAsset:FindFirstChildWhichIsA("Tool", true) ~= nil
		loadedAsset:Destroy()
		if not hasTool then
			warn(`[UnitModelBuilder] Asset {assetId} is not an Accessory.`)
		end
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
	accessoryPlanCache[assetId] = plan
	return plan
end

local function appendAccessoryPlans(description: HumanoidDescription, accessoryIds: { number })
	if #accessoryIds == 0 then
		return
	end

	local rigidHatIds: { number } = {}
	local rigidHairIds: { number } = {}
	local layeredAccessories: { LayeredAccessoryDesc } = {}
	local layeredOrder = 1

	for _, assetId in accessoryIds do
		if isHandToolAsset(assetId) then
			continue
		end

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
				Puffiness = 0,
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
		description:SetAccessories(layeredAccessories :: any, false)
	end
end

local function descriptionHasLayeredAccessories(description: HumanoidDescription): boolean
	return #description:GetAccessories(false) > 0
end

local function descriptionHasWearableAccessories(description: HumanoidDescription): boolean
	if description.HatAccessory ~= "" then
		return true
	end
	if description.HairAccessory ~= "" then
		return true
	end
	if description.FaceAccessory ~= "" then
		return true
	end
	if description.NeckAccessory ~= "" then
		return true
	end
	if description.ShouldersAccessory ~= "" then
		return true
	end
	if description.FrontAccessory ~= "" then
		return true
	end
	if description.BackAccessory ~= "" then
		return true
	end
	if description.WaistAccessory ~= "" then
		return true
	end

	return descriptionHasLayeredAccessories(description)
end

local function clearAccessorySlots(description: HumanoidDescription)
	description.HatAccessory = ""
	description.HairAccessory = ""
	description.FaceAccessory = ""
	description.NeckAccessory = ""
	description.ShouldersAccessory = ""
	description.FrontAccessory = ""
	description.BackAccessory = ""
	description.WaistAccessory = ""
	pcall(function()
		description:SetAccessories({}, false)
	end)
end

local function accessoryIdsHaveWearables(accessoryIds: { number }): boolean
	for _, assetId in accessoryIds do
		if isHandToolAsset(assetId) then
			continue
		end

		if inspectAccessoryAsset(assetId) ~= nil then
			return true
		end
	end

	return false
end

local function queueAccessoryDescription(model: Model, description: HumanoidDescription)
	pendingAccessoryDescriptions[model] = description
	model.Destroying:Connect(function()
		pendingAccessoryDescriptions[model] = nil
	end)
end

local function clearOutfitCosmetics(description: HumanoidDescription)
	clearAccessorySlots(description)
	description.Shirt = 0
	description.Pants = 0
	description.GraphicTShirt = 0
end

local function applyManMeshBodyParts(description: HumanoidDescription)
	description.Torso = R15_MESH_MAN_BUNDLE.Torso
	description.LeftArm = R15_MESH_MAN_BUNDLE.LeftArm
	description.RightArm = R15_MESH_MAN_BUNDLE.RightArm
	description.LeftLeg = R15_MESH_MAN_BUNDLE.LeftLeg
	description.RightLeg = R15_MESH_MAN_BUNDLE.RightLeg
end

local function createBaseMeshDescription(): HumanoidDescription
	if cachedBaseDescription ~= nil then
		return cachedBaseDescription:Clone()
	end

	local asyncOk, asyncDesc = pcall(function()
		return (Players :: any):GetHumanoidDescriptionFromOutfitIdAsync(R15_MESH_MAN_OUTFIT_ID)
	end)
	if asyncOk and typeof(asyncDesc) == "Instance" and asyncDesc:IsA("HumanoidDescription") then
		cachedBaseDescription = asyncDesc:Clone()
		return asyncDesc
	end

	local syncOk, syncDesc = pcall(function()
		return Players:GetHumanoidDescriptionFromOutfitId(R15_MESH_MAN_OUTFIT_ID)
	end)
	if syncOk and typeof(syncDesc) == "Instance" and syncDesc:IsA("HumanoidDescription") then
		cachedBaseDescription = syncDesc:Clone()
		return syncDesc
	end

	local fallback = Instance.new("HumanoidDescription")
	applyManMeshBodyParts(fallback)
	cachedBaseDescription = fallback:Clone()
	return fallback
end

local function buildHumanoidDescription(modelStats: UnitModelData.UnitModelStats): HumanoidDescription
	local description = createBaseMeshDescription()
	clearOutfitCosmetics(description)

	if description.Torso == 0 or description.LeftArm == 0 then
		applyManMeshBodyParts(description)
	end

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
	description.ProportionScale = 0

	if modelStats.ShirtID > 0 then
		description.Shirt = modelStats.ShirtID
	end
	if modelStats.PantsID > 0 then
		description.Pants = modelStats.PantsID
	end

	appendAccessoryPlans(description, modelStats.AccessoryIDs)

	return description
end

local function createR15MeshModel(description: HumanoidDescription): Model
	local asyncSuccess, asyncModel = pcall(function()
		return (Players :: any):CreateHumanoidModelFromDescriptionAsync(description, Enum.HumanoidRigType.R15)
	end)
	if asyncSuccess and typeof(asyncModel) == "Instance" and asyncModel:IsA("Model") then
		return asyncModel
	end

	return Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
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
	local template = resolveClothingTemplateUrl(shirtId, "Shirt")
	local catalogUrl = toAssetUrl(shirtId)

	if
		template == catalogUrl
		and existingShirt ~= nil
		and existingShirt.ShirtTemplate ~= ""
		and existingShirt.ShirtTemplate ~= catalogUrl
	then
		return
	end

	local shirt: Shirt
	if existingShirt then
		shirt = existingShirt
	else
		shirt = Instance.new("Shirt")
		shirt.Parent = model
	end

	shirt.ShirtTemplate = template
end

local function applyPants(model: Model, pantsId: number)
	if pantsId <= 0 then
		return
	end

	local existingPants = model:FindFirstChildOfClass("Pants")
	local template = resolveClothingTemplateUrl(pantsId, "Pants")
	local catalogUrl = toAssetUrl(pantsId)

	if
		template == catalogUrl
		and existingPants ~= nil
		and existingPants.PantsTemplate ~= ""
		and existingPants.PantsTemplate ~= catalogUrl
	then
		return
	end

	local pants: Pants
	if existingPants then
		pants = existingPants
	else
		pants = Instance.new("Pants")
		pants.Parent = model
	end

	pants.PantsTemplate = template
end

local function applyClothingFromStats(model: Model, modelStats: UnitModelData.UnitModelStats)
	applyShirt(model, modelStats.ShirtID)
	applyPants(model, modelStats.PantsID)
end

local function applyAppearanceFromStats(model: Model, modelStats: UnitModelData.UnitModelStats)
	applyBodyColorsWhite(model)
	prepareMeshPartHead(model)
	applyClothingFromStats(model, modelStats)
end

local function stripToolScripts(tool: Tool)
	tool.CanBeDropped = false
	pcall(function()
		(tool :: any).ManualActivationOnly = true
	end)

	for _, descendant in tool:GetDescendants() do
		if descendant:IsA("BaseScript") then
			descendant:Destroy()
		end
	end
end

local function prepareToolParts(tool: Tool)
	for _, descendant in tool:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Anchored = false
			descendant.Massless = true
			descendant.CanCollide = false
			descendant.CanTouch = false
			descendant.CanQuery = false
		end
	end
end

local function createFallbackPistol(): Tool
	local tool = Instance.new("Tool")
	tool.Name = "Pistol"
	tool.RequiresHandle = true
	tool.CanBeDropped = false
	tool.Grip = CFrame.new(0, -0.15, 0.02) * CFrame.Angles(math.rad(90), 0, 0)

	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.22, 0.72, 0.28)
	handle.Color = ColorConstants.UnitModel.WeaponHandle
	handle.Material = Enum.Material.Metal
	handle.Massless = true
	handle.CanCollide = false
	handle.Parent = tool

	local body = Instance.new("Part")
	body.Name = "Body"
	body.Size = Vector3.new(0.22, 0.24, 0.72)
	body.Color = ColorConstants.UnitModel.WeaponBody
	body.Material = Enum.Material.Metal
	body.Massless = true
	body.CanCollide = false
	body.Parent = tool

	local bodyWeld = Instance.new("Weld")
	bodyWeld.Part0 = handle
	bodyWeld.Part1 = body
	bodyWeld.C0 = CFrame.new(0, 0.28, -0.28)
	bodyWeld.Parent = handle

	local barrel = Instance.new("Part")
	barrel.Name = "Barrel"
	barrel.Size = Vector3.new(0.14, 0.14, 0.62)
	barrel.Color = ColorConstants.UnitModel.WeaponBarrel
	barrel.Material = Enum.Material.Metal
	barrel.Massless = true
	barrel.CanCollide = false
	barrel.Parent = tool

	local barrelWeld = Instance.new("Weld")
	barrelWeld.Part0 = handle
	barrelWeld.Part1 = barrel
	barrelWeld.C0 = CFrame.new(0, 0.34, -0.78)
	barrelWeld.Parent = handle

	return tool
end

local function extractTool(root: Instance): Tool?
	if root:IsA("Tool") then
		return root
	end

	local tool = root:FindFirstChildWhichIsA("Tool", true)
	if tool == nil then
		return nil
	end

	tool.Parent = nil
	return tool
end

local function saveRestGripC0(motor: Motor6D)
	local restValue = motor:FindFirstChild(REST_GRIP_VALUE_NAME)
	if restValue == nil or not restValue:IsA("CFrameValue") then
		if restValue ~= nil then
			restValue:Destroy()
		end
		restValue = Instance.new("CFrameValue")
		restValue.Name = REST_GRIP_VALUE_NAME
		restValue.Parent = motor
	end
	(restValue :: CFrameValue).Value = motor.C0
end

function UnitModelBuilder.getRestGripC0(motor: Motor6D): CFrame
	local restValue = motor:FindFirstChild(REST_GRIP_VALUE_NAME)
	if restValue ~= nil and restValue:IsA("CFrameValue") then
		return restValue.Value
	end
	return motor.C0
end

function UnitModelBuilder.getHandGrip(model: Model): (Motor6D?, BasePart?, BasePart?)
	local rightHand = model:FindFirstChild("RightHand")
	if rightHand == nil or not rightHand:IsA("BasePart") then
		return nil, nil, nil
	end

	local motor = rightHand:FindFirstChild("RightGrip")
	if motor == nil or not motor:IsA("Motor6D") then
		return nil, nil, nil
	end

	local handle = motor.Part1
	if handle == nil or not handle:IsA("BasePart") then
		return nil, nil, nil
	end

	return motor, rightHand, handle
end

function UnitModelBuilder.getMuzzleAttachment(model: Model): Attachment?
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Attachment") and MUZZLE_NAMES[descendant.Name] then
			return descendant
		end
	end

	return nil
end

local function weldLoosePartsToHandle(tool: Tool, handle: BasePart)
	for _, descendant in tool:GetDescendants() do
		if not descendant:IsA("BasePart") or descendant == handle then
			continue
		end

		local alreadyWelded = false
		for _, inst in tool:GetDescendants() do
			if inst:IsA("JointInstance") and (inst.Part0 == descendant or inst.Part1 == descendant) then
				alreadyWelded = true
				break
			end
		end
		if alreadyWelded then
			continue
		end

		local weld = Instance.new("Weld")
		weld.Part0 = handle
		weld.Part1 = descendant
		weld.C0 = handle.CFrame:Inverse() * descendant.CFrame
		weld.Parent = handle
	end
end

local function loadHandTool(assetId: number): Tool?
	local cachedTool = toolTemplateCache[assetId]
	if cachedTool ~= nil then
		return cachedTool:Clone()
	end

	local success, loadedAsset = pcall(function()
		return InsertService:LoadAsset(assetId)
	end)
	if not success or typeof(loadedAsset) ~= "Instance" then
		warn(`[UnitModelBuilder] Failed to load hand tool {assetId}.`)
		return nil
	end

	local tool = extractTool(loadedAsset)
	loadedAsset:Destroy()
	if tool == nil then
		warn(`[UnitModelBuilder] Asset {assetId} is not a Tool.`)
		return nil
	end

	stripToolScripts(tool)
	prepareToolParts(tool)
	local handle = tool:FindFirstChild("Handle")
	if handle ~= nil and handle:IsA("BasePart") then
		weldLoosePartsToHandle(tool, handle)
	end

	toolTemplateCache[assetId] = tool:Clone()
	return tool
end

local function weldToolToRightHand(model: Model, tool: Tool)
	local rightHand = model:FindFirstChild("RightHand")
	if rightHand == nil or not rightHand:IsA("BasePart") then
		warn(`[UnitModelBuilder] RightHand missing; cannot attach '{tool.Name}'.`)
		tool:Destroy()
		return
	end

	local handle = tool:FindFirstChild("Handle")
	if handle == nil or not handle:IsA("BasePart") then
		warn(`[UnitModelBuilder] Tool '{tool.Name}' has no Handle.`)
		tool:Destroy()
		return
	end

	stripToolScripts(tool)
	prepareToolParts(tool)
	weldLoosePartsToHandle(tool, handle)

	local existingGrip = rightHand:FindFirstChild("RightGrip")
	if existingGrip ~= nil then
		existingGrip:Destroy()
	end

	tool.Parent = model

	local motor = Instance.new("Motor6D")
	motor.Name = "RightGrip"
	motor.Part0 = rightHand
	motor.Part1 = handle
	motor.C0 = CFrame.new()
	motor.C1 = tool.Grip
	motor.Parent = rightHand

	handle.CFrame = rightHand.CFrame * motor.C0 * motor.C1:Inverse()
	saveRestGripC0(motor)
end

local function attachHandTools(model: Model, accessoryIds: { number })
	for _, assetId in accessoryIds do
		local assetTypeId = getAssetTypeId(assetId)
		if assetTypeId ~= nil and assetTypeId ~= ASSET_TYPE_GEAR then
			continue
		end

		local tool = loadHandTool(assetId)
		if tool == nil then
			if assetTypeId ~= ASSET_TYPE_GEAR then
				continue
			end
			warn(`[UnitModelBuilder] Using fallback pistol for asset {assetId}.`)
			tool = createFallbackPistol()
		end

		weldToolToRightHand(model, tool)
		return
	end
end

local function applyAccessoryDescription(humanoid: Humanoid, description: HumanoidDescription, instanceId: string)
	if not humanoid:IsDescendantOf(game) then
		return
	end

	local success, err = pcall(function()
		humanoid:ApplyDescriptionAsync(description)
	end)

	if not success then
		warn(`[UnitModelBuilder] Failed to apply accessory description for '{instanceId}': {err}`)
	end
end

local function clipFromAnimateSlot(model: Model, slotName: string): number?
	local animate = model:FindFirstChild("Animate")
	if animate == nil then
		return nil
	end

	local slot = animate:FindFirstChild(slotName)
	if slot == nil then
		return nil
	end

	return findBestAnimationClipId(slot)
end

local function pickPlayableClip(model: Model, catalogId: number, animateSlot: string?): number
	local fromAsset = resolvePlayableAnimationId(catalogId)
	if fromAsset ~= catalogId then
		return fromAsset
	end

	if animateSlot ~= nil then
		local fromAnimate = clipFromAnimateSlot(model, animateSlot)
		if fromAnimate ~= nil and fromAnimate ~= catalogId then
			return fromAnimate
		end
	end

	return fromAsset
end

local function applyModelMetadata(model: Model, unitId: number, modelStats: UnitModelData.UnitModelStats)
	model:SetAttribute("UnitType", unitId)
	model:SetAttribute("FaceID", pickPlayableClip(model, modelStats.FaceID, "mood"))
	model:SetAttribute("Anim_Idle", pickPlayableClip(model, modelStats.Anim_Idle, "idle"))
	model:SetAttribute("Anim_Walk", pickPlayableClip(model, modelStats.Anim_Walk, "walk"))
	model:SetAttribute("Anim_Attack", pickPlayableClip(model, modelStats.Anim_Attack, nil))
	model:SetAttribute("Anim_Death", pickPlayableClip(model, modelStats.Anim_Death, nil))

	if modelStats.ProjectileID ~= nil then
		model:SetAttribute("ProjectileID", modelStats.ProjectileID)
	end

	model:SetAttribute("UnitState", Enums.UnitState.Idle)
	model:SetAttribute("AttackSwing", 0)
	model:SetAttribute("RigReady", true)
end

local function buildPlacementCFrame(position: Vector3, yawDegrees: number): CFrame
	return CFrame.new(position) * CFrame.fromEulerAnglesYXZ(0, math.rad(yawDegrees), 0)
end

local function getUnitFeetBottomY(model: Model): number?
	local lowestY: number? = nil
	for _, footName in { "LeftFoot", "RightFoot" } do
		local foot = model:FindFirstChild(footName)
		if foot ~= nil and foot:IsA("BasePart") then
			local halfHeight = math.abs(foot.CFrame.RightVector.Y) * foot.Size.X * 0.5
				+ math.abs(foot.CFrame.UpVector.Y) * foot.Size.Y * 0.5
				+ math.abs(foot.CFrame.LookVector.Y) * foot.Size.Z * 0.5
			local footBottomY = foot.Position.Y - halfHeight
			if lowestY == nil or footBottomY < lowestY then
				lowestY = footBottomY
			end
		end
	end
	return lowestY
end

function UnitModelBuilder.freezeUnitPhysics(model: Model)
	local rootPart = model:FindFirstChild("HumanoidRootPart")
	if rootPart ~= nil and rootPart:IsA("BasePart") then
		rootPart.Anchored = true
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil then
		humanoid.PlatformStand = true
	end
end

function UnitModelBuilder.alignFeetToSurface(
	model: Model,
	standX: number,
	standZ: number,
	yawDegrees: number,
	surfaceY: number
)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local currentY = model:GetPivot().Position.Y
	model:PivotTo(buildPlacementCFrame(Vector3.new(standX, currentY, standZ), yawDegrees))

	local feetBottomY = getUnitFeetBottomY(model)
	if feetBottomY == nil and humanoid ~= nil and humanoid.HipHeight > 0 then
		model:PivotTo(buildPlacementCFrame(
			Vector3.new(standX, surfaceY + humanoid.HipHeight, standZ),
			yawDegrees
		))
		return
	end

	local bottomY: number
	if feetBottomY == nil then
		local boundingCFrame, boundingSize = model:GetBoundingBox()
		bottomY = boundingCFrame.Position.Y - boundingSize.Y * 0.5
	else
		bottomY = feetBottomY
	end

	local rootY = model:GetPivot().Position.Y + (surfaceY - bottomY)
	model:PivotTo(buildPlacementCFrame(Vector3.new(standX, rootY, standZ), yawDegrees))
end

local function stripUnitScripts(model: Model, warnOnRemoval: boolean?): number
	local removedCount = 0
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("LocalScript") or descendant:IsA("Script") then
			if warnOnRemoval then
				warn(
					`[UnitModelBuilder] Removed unexpected {descendant.ClassName} '{descendant:GetFullName()}' from imported unit asset '{model.Name}'.`
				)
			end
			descendant:Destroy()
			removedCount += 1
		end
	end
	return removedCount
end

local function createRawUnitModel(unitId: number, instanceId: number): Model?
	local modelStats = UnitModelData.getModel(unitId)
	if modelStats == nil then
		warn(`[UnitModelBuilder] No model data for unit '{unitId}'.`)
		return nil
	end

	local description = buildHumanoidDescription(modelStats)
	local model = createR15MeshModel(description)
	model.Name = tostring(instanceId)
	model:SetAttribute("InstanceId", instanceId)

	stripUnitScripts(model)

	local humanoid = model:FindFirstChildOfClass("Humanoid")

	R15RigUtil.ensureR15Rig(model)
	UnitModelBuilder.freezeUnitPhysics(model)
	applyAppearanceFromStats(model, modelStats)
	applyModelMetadata(model, unitId, modelStats)

	if humanoid and descriptionHasLayeredAccessories(description) then
		queueAccessoryDescription(model, description)
	end

	return model
end

-- ServerStorage.UnitAssets 에서 복제한 R15 모델의 공통 런타임 설정입니다.
-- Shirt/Pants 메시 외형은 Asset 원본을 유지하고,
-- FaceID·AccessoryIDs·애니메이션 등 데이터시트 값은 그대로 적용합니다.
function UnitModelBuilder.prepareImportedUnitModel(model: Model, unitId: number, instanceId: number): boolean
	local modelStats = UnitModelData.getModel(unitId)
	if modelStats == nil then
		warn(`[UnitModelBuilder] No model data for imported unit asset '{unitId}'.`)
		return false
	end

	stripUnitScripts(model, true)

	-- Avatar Setup이 만든 Humanoid/Animator는 유지합니다. ensureR15Rig는 없는 Animator만 생성합니다.
	if not R15RigUtil.ensureR15Rig(model) then
		warn(`[UnitModelBuilder] Imported unit asset '{unitId}' is not a valid R15 rig.`)
		return false
	end

	model.Name = tostring(instanceId)
	model:SetAttribute("InstanceId", instanceId)
	model:SetAttribute("UsesUnitAsset", true)
	UnitModelBuilder.freezeUnitPhysics(model)
	applyModelMetadata(model, unitId, modelStats)

	-- 원본 Asset에 남아 있을 수 있는 이전 ProjectileID가 데이터시트와 어긋나지 않게 합니다.
	if modelStats.ProjectileID == nil then
		model:SetAttribute("ProjectileID", nil)
	end

	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil and accessoryIdsHaveWearables(modelStats.AccessoryIDs) then
		local description = humanoid:GetAppliedDescription()
		clearAccessorySlots(description)
		appendAccessoryPlans(description, modelStats.AccessoryIDs)
		if descriptionHasWearableAccessories(description) then
			queueAccessoryDescription(model, description)
		end
	end

	return true
end

function UnitModelBuilder.presentModel(model: Model, parent: Instance, options: PresentOptions?)
	local opts = options or {}
	local yawDegrees = opts.yawDegrees or 0
	local surfaceY = opts.surfaceY or 0
	local standX = opts.standX
	local standZ = opts.standZ
	local hasPlacement = standX ~= nil and standZ ~= nil

	UnitModelBuilder.freezeUnitPhysics(model)
	if hasPlacement then
		UnitModelBuilder.alignFeetToSurface(model, standX :: number, standZ :: number, yawDegrees, surfaceY)
	end

	local description = pendingAccessoryDescriptions[model]
	local unitType = model:GetAttribute("UnitType")
	local modelStats = if typeof(unitType) == "number" then UnitModelData.getModel(unitType) else nil
	local usesUnitAsset = model:GetAttribute("UsesUnitAsset") == true

	model.Parent = parent

	if description ~= nil then
		pendingAccessoryDescriptions[model] = nil

		local humanoid = model:FindFirstChildOfClass("Humanoid")
		if humanoid ~= nil then
			applyAccessoryDescription(humanoid, description, model.Name)
			UnitModelBuilder.freezeUnitPhysics(model)
			-- UnitAssets 는 Shirt/Pants 를 Asset 원본으로 유지합니다.
			if modelStats ~= nil and not usesUnitAsset then
				applyClothingFromStats(model, modelStats)
			end
		end
	end

	if modelStats ~= nil and UnitModelBuilder.getHandGrip(model) == nil then
		attachHandTools(model, modelStats.AccessoryIDs)
	end

	if hasPlacement then
		UnitModelBuilder.alignFeetToSurface(model, standX :: number, standZ :: number, yawDegrees, surfaceY)
	end
end

function UnitModelBuilder.isUnitPreloaded(unitId: number): boolean
	return unitTemplateCache[unitId] ~= nil
end

function UnitModelBuilder.preloadUnit(unitId: number): Model?
	local cached = unitTemplateCache[unitId]
	if cached ~= nil then
		return cached
	end

	if buildingTemplates[unitId] then
		while buildingTemplates[unitId] do
			task.wait(0.03)
		end
		return unitTemplateCache[unitId]
	end

	buildingTemplates[unitId] = true

	local rawModel = createRawUnitModel(unitId, 0)
	if rawModel == nil then
		buildingTemplates[unitId] = nil
		return nil
	end

	local folder = getTemplateFolder()
	UnitModelBuilder.presentModel(rawModel, folder, {
		surfaceY = 0,
		yawDegrees = 0,
		standX = 0,
		standZ = 0,
	})

	rawModel.Name = `Template_{unitId}`
	rawModel:SetAttribute("InstanceId", 0)
	UnitModelBuilder.freezeUnitPhysics(rawModel)

	unitTemplateCache[unitId] = rawModel
	buildingTemplates[unitId] = nil

	return rawModel
end

function UnitModelBuilder.createUnitModel(unitId: number, instanceId: number): Model?
	local template = UnitModelBuilder.preloadUnit(unitId)
	if template == nil then
		return nil
	end

	local model = template:Clone()
	model.Name = tostring(instanceId)
	model:SetAttribute("InstanceId", instanceId)
	UnitModelBuilder.freezeUnitPhysics(model)

	return model
end

return UnitModelBuilder
