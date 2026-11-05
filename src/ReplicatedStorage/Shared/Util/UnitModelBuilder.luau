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
local UnitData = require(Data:WaitForChild("UnitData"))

export type PresentOptions = {
	surfaceY: number?,
	yawDegrees: number?,
	standX: number?,
	standZ: number?,
	-- 지정 시 지면 정렬 대신 이 높이에 띄웁니다 (MoveType=Fly).
	hoverY: number?,
	pitchDegrees: number?,
}

local UnitModelBuilder = {}

local pendingAccessoryDescriptions: { [Model]: HumanoidDescription? } = {}

local cachedBaseDescription: HumanoidDescription? = nil
local assetTypeCache: { [number]: number } = {}
local accessoryPlanCache: { [number]: AccessoryPlan? } = {}
local toolTemplateCache: { [number]: Tool? } = {}
local unitTemplateCache: { [number]: Model? } = {}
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
local RIGHT_GRIP_MOTOR_NAME = "RightGrip"
local MUZZLE_NAMES: { [string]: boolean } = {
	Muzzle = true,
	MuzzleAttachment = true,
	FirePoint = true,
	BarrelAttachment = true,
	ProjectileOrigin = true,
}

local R15_BODY_PART_NAMES: { [string]: boolean } = {
	HumanoidRootPart = true,
	Head = true,
	UpperTorso = true,
	LowerTorso = true,
	LeftUpperArm = true,
	LeftLowerArm = true,
	LeftHand = true,
	RightUpperArm = true,
	RightLowerArm = true,
	RightHand = true,
	LeftUpperLeg = true,
	LeftLowerLeg = true,
	LeftFoot = true,
	RightUpperLeg = true,
	RightLowerLeg = true,
	RightFoot = true,
}

type HandWeaponSnapshot = {
	Weapon: Instance,
	Handle: BasePart,
	HandName: string,
	C0: CFrame,
	C1: CFrame,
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
		local created = Instance.new("CFrameValue")
		created.Name = REST_GRIP_VALUE_NAME
		created.Parent = motor
		restValue = created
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

local function isR15BodyPart(instance: Instance): boolean
	return instance:IsA("BasePart") and R15_BODY_PART_NAMES[instance.Name] == true
end

local function isWeaponGripMotor(motor: Motor6D, hand: BasePart): boolean
	local handle = motor.Part1
	if handle == nil or not handle:IsA("BasePart") or handle == hand then
		return false
	end

	return not isR15BodyPart(handle)
end

local function getWeaponRoot(model: Model, handle: BasePart): Instance
	local current: Instance = handle
	while current.Parent ~= nil and current.Parent ~= model do
		current = current.Parent
	end
	return current
end

local function findWeaponHandle(weapon: Instance): BasePart?
	local handle = weapon:FindFirstChild("Handle")
	if handle ~= nil and handle:IsA("BasePart") then
		return handle
	end

	handle = weapon:FindFirstChild("Handle", true)
	if handle ~= nil and handle:IsA("BasePart") then
		return handle
	end

	return nil
end

function UnitModelBuilder.makeCloneable(instance: Instance)
	instance.Archivable = true
	for _, descendant in instance:GetDescendants() do
		descendant.Archivable = true
	end
end

function UnitModelBuilder.getHandGrip(model: Model): (Motor6D?, BasePart?, BasePart?)
	local rightHand = model:FindFirstChild("RightHand")
	if rightHand == nil or not rightHand:IsA("BasePart") then
		return nil, nil, nil
	end

	local named = rightHand:FindFirstChild(RIGHT_GRIP_MOTOR_NAME)
	if named ~= nil and named:IsA("Motor6D") and isWeaponGripMotor(named, rightHand) then
		local handle = named.Part1
		if handle ~= nil and handle:IsA("BasePart") then
			return named, rightHand, handle
		end
	end

	for _, child in rightHand:GetChildren() do
		if child:IsA("Motor6D") and isWeaponGripMotor(child, rightHand) then
			child.Name = RIGHT_GRIP_MOTOR_NAME
			local handle = child.Part1
			if handle ~= nil and handle:IsA("BasePart") then
				return child, rightHand, handle
			end
		end
	end

	return nil, nil, nil
end

local function getInstanceWorldPosition(inst: Instance?): Vector3?
	if inst == nil then
		return nil
	end
	if inst:IsA("Attachment") then
		return inst.WorldCFrame.Position
	end
	if inst:IsA("BasePart") then
		return inst.Position
	end
	return nil
end

local function findChildPath(root: Instance, path: string): Instance?
	local current: Instance? = root
	for _, segment in string.split(path, ".") do
		if current == nil or segment == "" then
			return nil
		end
		current = current:FindFirstChild(segment)
	end
	return current
end

local function findNamedWorldPoint(root: Instance, name: string): Vector3?
	if string.find(name, ".", 1, true) ~= nil then
		local fromPath = getInstanceWorldPosition(findChildPath(root, name))
		if fromPath ~= nil then
			return fromPath
		end
	end

	for _, descendant in root:GetDescendants() do
		if descendant.Name == name then
			local position = getInstanceWorldPosition(descendant)
			if position ~= nil then
				return position
			end
		end
	end

	return nil
end

function UnitModelBuilder.getMuzzleAttachment(model: Model): Attachment?
	local head = model:FindFirstChild("Head")
	if head ~= nil then
		local onHead = head:FindFirstChild("ProjectileOrigin")
		if onHead ~= nil and onHead:IsA("Attachment") then
			return onHead
		end
	end

	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Attachment") and MUZZLE_NAMES[descendant.Name] then
			return descendant
		end
	end

	return nil
end

-- Head.ProjectileOrigin 을 최우선으로 씁니다. Attachment/Bone/BasePart 모두 허용합니다.
function UnitModelBuilder.getProjectileSpawnWorldPosition(model: Model, preferredName: string?): Vector3?
	local function findHeadOrigin(root: Instance): Vector3?
		if root.Name == "Head" then
			local fromThisHead = findNamedWorldPoint(root, "ProjectileOrigin")
			if fromThisHead ~= nil then
				return fromThisHead
			end
		end
		for _, descendant in root:GetDescendants() do
			if descendant.Name == "Head" then
				local fromHead = findNamedWorldPoint(descendant, "ProjectileOrigin")
				if fromHead ~= nil then
					return fromHead
				end
			end
		end
		return nil
	end

	if preferredName ~= nil and preferredName ~= "" then
		local preferred = findNamedWorldPoint(model, preferredName)
		if preferred ~= nil then
			return preferred
		end
	end

	local fromHead = findHeadOrigin(model)
	if fromHead ~= nil then
		return fromHead
	end

	local fromOrigin = findNamedWorldPoint(model, "ProjectileOrigin")
	if fromOrigin ~= nil then
		return fromOrigin
	end

	local muzzle = UnitModelBuilder.getMuzzleAttachment(model)
	if muzzle ~= nil then
		return muzzle.WorldCFrame.Position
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

	local existingGrip = rightHand:FindFirstChild(RIGHT_GRIP_MOTOR_NAME)
	if existingGrip ~= nil then
		existingGrip:Destroy()
	end

	tool.Parent = model

	local motor = Instance.new("Motor6D")
	motor.Name = RIGHT_GRIP_MOTOR_NAME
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
		local equippedTool: Tool
		if tool ~= nil then
			equippedTool = tool
		elseif assetTypeId ~= ASSET_TYPE_GEAR then
			continue
		else
			warn(`[UnitModelBuilder] Using fallback pistol for asset {assetId}.`)
			equippedTool = createFallbackPistol()
		end

		weldToolToRightHand(model, equippedTool)
		return
	end
end

local function prepareWeaponParts(weapon: Instance)
	if weapon:IsA("Tool") then
		stripToolScripts(weapon)
		prepareToolParts(weapon)
		local handle = findWeaponHandle(weapon)
		if handle ~= nil then
			weldLoosePartsToHandle(weapon, handle)
		end
		return
	end

	for _, descendant in weapon:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Anchored = false
			descendant.Massless = true
			descendant.CanCollide = false
			descendant.CanTouch = false
			descendant.CanQuery = false
		end
	end
	if weapon:IsA("BasePart") then
		weapon.Anchored = false
		weapon.Massless = true
		weapon.CanCollide = false
		weapon.CanTouch = false
		weapon.CanQuery = false
	end
end

local function collectImportedHandWeapons(model: Model): { HandWeaponSnapshot }
	local snapshots: { HandWeaponSnapshot } = {}
	local seenWeapons: { [Instance]: boolean } = {}

	local function addSnapshot(weapon: Instance, handle: BasePart, handName: string, c0: CFrame, c1: CFrame)
		if seenWeapons[weapon] then
			return
		end
		seenWeapons[weapon] = true
		table.insert(snapshots, {
			Weapon = weapon,
			Handle = handle,
			HandName = handName,
			C0 = c0,
			C1 = c1,
		})
	end

	for _, handName in { "RightHand", "LeftHand" } do
		local hand = model:FindFirstChild(handName)
		if hand ~= nil and hand:IsA("BasePart") then
			for _, child in hand:GetChildren() do
				if child:IsA("Motor6D") and isWeaponGripMotor(child, hand) then
					local handle = child.Part1
					if handle ~= nil and handle:IsA("BasePart") then
						addSnapshot(getWeaponRoot(model, handle), handle, handName, child.C0, child.C1)
					end
				end
			end
		end
	end

	for _, child in model:GetChildren() do
		if child:IsA("Tool") then
			local handle = findWeaponHandle(child)
			if handle ~= nil then
				addSnapshot(child, handle, "RightHand", CFrame.new(), child.Grip)
			end
		elseif child:IsA("Model") then
			local handle = findWeaponHandle(child)
			if handle ~= nil then
				addSnapshot(child, handle, "RightHand", CFrame.new(), CFrame.new())
			end
		end
	end

	return snapshots
end

local function detachImportedHandWeapons(model: Model): { HandWeaponSnapshot }
	local snapshots = collectImportedHandWeapons(model)

	for _, snapshot in snapshots do
		for _, handName in { "RightHand", "LeftHand" } do
			local hand = model:FindFirstChild(handName)
			if hand ~= nil and hand:IsA("BasePart") then
				for _, child in table.clone(hand:GetChildren()) do
					if child:IsA("Motor6D") and isWeaponGripMotor(child, hand) then
						local handle = child.Part1
						if handle == snapshot.Handle then
							child:Destroy()
						end
					end
				end
			end
		end

		snapshot.Weapon.Parent = nil
	end

	return snapshots
end

local function restoreImportedHandWeapons(model: Model, snapshots: { HandWeaponSnapshot })
	for _, snapshot in snapshots do
		if snapshot.Weapon.Parent ~= nil and snapshot.Weapon.Parent ~= model then
			continue
		end

		local hand = model:FindFirstChild(snapshot.HandName)
		if hand == nil or not hand:IsA("BasePart") then
			hand = model:FindFirstChild("RightHand")
		end
		if hand == nil or not hand:IsA("BasePart") then
			snapshot.Weapon.Parent = model
			continue
		end

		prepareWeaponParts(snapshot.Weapon)
		snapshot.Weapon.Parent = model

		local motor = Instance.new("Motor6D")
		motor.Name = RIGHT_GRIP_MOTOR_NAME
		motor.Part0 = hand
		motor.Part1 = snapshot.Handle
		motor.C0 = snapshot.C0
		motor.C1 = snapshot.C1
		motor.Parent = hand

		-- Humanoid 가 Tool 장착 시 같은 이름의 Weld 를 만들 수 있어 Motor6D 만 남깁니다.
		for _, child in table.clone(hand:GetChildren()) do
			if child.Name == RIGHT_GRIP_MOTOR_NAME and child ~= motor then
				child:Destroy()
			end
		end

		snapshot.Handle.CFrame = hand.CFrame * motor.C0 * motor.C1:Inverse()
		saveRestGripC0(motor)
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
	model:SetAttribute("Anim_Walk_Speed", modelStats.Anim_Walk_Speed)
	model:SetAttribute("Anim_Attack", pickPlayableClip(model, modelStats.Anim_Attack, nil))
	model:SetAttribute("Anim_AttackY", modelStats.Anim_AttackY)

	local unitStats = UnitData.getUnit(unitId)
	if unitStats ~= nil and unitStats.ProjectileID ~= nil then
		model:SetAttribute("ProjectileID", unitStats.ProjectileID)
	end

	model:SetAttribute("UnitState", Enums.UnitState.Idle)
	model:SetAttribute("AttackSwing", 0)
	model:SetAttribute("RigReady", true)
end

local function buildPlacementCFrame(position: Vector3, yawDegrees: number, pitchDegrees: number?): CFrame
	return CFrame.new(position) * CFrame.fromEulerAnglesYXZ(math.rad(pitchDegrees or 0), math.rad(yawDegrees), 0)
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

local function applySheetScaleToImportedModel(model: Model, scale: number)
	if scale <= 0 then
		return
	end

	local currentScale = model:GetScale()
	if math.abs(currentScale - scale) <= 1e-4 then
		return
	end

	model:ScaleTo(scale)
end

-- 풀에 돌아가기 전 스케일을 시트 값으로 되돌립니다.
-- UnitAssets 는 ScaleTo 가 시트 Scale 입니다. 그 외 모델의 Model.Scale 1 이 제작 크기이고, 보스 ScaleTo 만 되돌려야 합니다.
local function resetRuntimeScale(model: Model)
	if model:GetAttribute("PlayerAppearance") == true then
		return
	end

	local unitType = model:GetAttribute("UnitType")
	if typeof(unitType) ~= "number" then
		return
	end

	local modelStats = UnitModelData.getModel(unitType)
	if modelStats == nil then
		return
	end

	local target = if model:GetAttribute("UsesUnitAsset") == true then modelStats.Scale else 1
	applySheetScaleToImportedModel(model, target)
end

UnitModelBuilder.resetRuntimeScale = resetRuntimeScale

local function jointBindsHandle(joint: Instance, handle: BasePart): boolean
	if joint:IsA("JointInstance") or joint:IsA("WeldConstraint") then
		local part0 = (joint :: any).Part0
		local part1 = (joint :: any).Part1
		return part0 ~= nil and part1 ~= nil and part0 ~= part1 and (part0 == handle or part1 == handle)
	end
	return false
end

local function handleHasValidWeld(model: Model, handle: BasePart): boolean
	for _, descendant in model:GetDescendants() do
		if jointBindsHandle(descendant, handle) then
			return true
		end
	end
	return false
end

local function findBodyAttachment(model: Model, attachmentName: string, accessory: Instance): Attachment?
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Attachment") and descendant.Name == attachmentName and not descendant:IsDescendantOf(accessory) then
			local parent = descendant.Parent
			if parent ~= nil and parent:IsA("BasePart") and R15_BODY_PART_NAMES[parent.Name] == true then
				return descendant
			end
		end
	end
	return nil
end

local function prepareAccessoryHandle(handle: BasePart)
	handle.Anchored = false
	handle.Massless = true
	handle.CanCollide = false
	handle.CanTouch = false
	handle.CanQuery = false
end

local repairingClothingWelds: { [Model]: boolean } = {}

-- ScaleTo 와 배치 이후에도 3D 하의·액세서리가 중력으로 떨어지지 않게 용접을 복구합니다.
local function repairLayeredClothingWelds(model: Model)
	if repairingClothingWelds[model] then
		return
	end
	repairingClothingWelds[model] = true

	for _, descendant in model:GetDescendants() do
		if not descendant:IsA("Accessory") then
			continue
		end
		local handle = descendant:FindFirstChild("Handle")
		if handle == nil or not handle:IsA("BasePart") then
			continue
		end
		prepareAccessoryHandle(handle)

		local handleAttachment: Attachment? = nil
		for _, child in handle:GetChildren() do
			if child:IsA("Attachment") then
				handleAttachment = child
				break
			end
		end

		local bodyPart: BasePart? = nil
		local bodyAttachment: Attachment? = nil
		if handleAttachment ~= nil then
			bodyAttachment = findBodyAttachment(model, handleAttachment.Name, descendant)
			local attachmentParent = if bodyAttachment ~= nil then bodyAttachment.Parent else nil
			if attachmentParent ~= nil and attachmentParent:IsA("BasePart") then
				bodyPart = attachmentParent
			end
		end

		if handleHasValidWeld(model, handle) or bodyPart == nil or bodyAttachment == nil or handleAttachment == nil then
			continue
		end

		local weld = Instance.new("Weld")
		weld.Name = "AccessoryWeld"
		weld.Part0 = bodyPart
		weld.Part1 = handle
		weld.C0 = bodyAttachment.CFrame
		weld.C1 = handleAttachment.CFrame
		weld.Parent = handle
	end

	repairingClothingWelds[model] = nil
end

local function applyPlayerBodyScale(model: Model, scale: number)
	if scale <= 0 or math.abs(scale - 1) <= 1e-4 then
		return
	end
	if model:GetAttribute("PlayerBodyScaleApplied") == true then
		return
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return
	end
	-- ScaleTo 는 이 리그의 다리만 늘리고, 설명 배율을 1.5배로 곱하면 몸이 흩어집니다.
	-- Humanoid 몸 배율을 같은 값으로 곱해 유저 비율을 유지한 채 시트 Scale 을 적용합니다.
	humanoid.AutomaticScalingEnabled = true
	for _, scaleName in { "BodyDepthScale", "BodyHeightScale", "BodyWidthScale", "HeadScale" } do
		local scaleValue = humanoid:FindFirstChild(scaleName)
		if scaleValue ~= nil and scaleValue:IsA("NumberValue") then
			scaleValue.Value *= scale
		end
	end
	model:SetAttribute("PlayerBodyScaleApplied", true)
end

function UnitModelBuilder.placeAtHover(
	model: Model,
	standX: number,
	standZ: number,
	hoverY: number,
	yawDegrees: number,
	pitchDegrees: number
)
	model:PivotTo(buildPlacementCFrame(Vector3.new(standX, hoverY, standZ), yawDegrees, pitchDegrees))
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

-- Avatar Setup 이 넣는 Animate LocalScript 는 게임의 AnimationController 와 충돌하므로 제거합니다.
-- 원본 UnitAsset 에 항상 들어 있어 유닛 생성마다 발생하므로 경고하지 않습니다.
local function stripUnitScripts(model: Model): number
	local removedCount = 0
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("LocalScript") or descendant:IsA("Script") then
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
-- FaceID·AccessoryIDs·Scale·애니메이션 등 데이터시트 값은 그대로 적용합니다.
function UnitModelBuilder.prepareImportedUnitModel(model: Model, unitId: number, instanceId: number): boolean
	local modelStats = UnitModelData.getModel(unitId)
	if modelStats == nil then
		warn(`[UnitModelBuilder] No model data for imported unit asset '{unitId}'.`)
		return false
	end

	stripUnitScripts(model)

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
	local unitStats = UnitData.getUnit(unitId)
	if unitStats == nil or unitStats.ProjectileID == nil then
		model:SetAttribute("ProjectileID", nil)
	end

	-- 이름 없는 손 무기 Motor6D 를 RightGrip 으로 맞춰 이후 보존·재생이 동작하게 합니다.
	UnitModelBuilder.getHandGrip(model)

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

local function applyPresentPlacement(model: Model, opts: PresentOptions)
	local standX = opts.standX
	local standZ = opts.standZ
	if standX == nil or standZ == nil then
		return
	end

	local yawDegrees = opts.yawDegrees or 0
	if opts.hoverY ~= nil then
		UnitModelBuilder.placeAtHover(
			model,
			standX,
			standZ,
			opts.hoverY,
			yawDegrees,
			opts.pitchDegrees or 0
		)
		return
	end

	UnitModelBuilder.alignFeetToSurface(model, standX, standZ, yawDegrees, opts.surfaceY or 0)
end

local surfaceWatchers: { [Model]: RBXScriptConnection } = {}

local HEAD_MATERIAL_SHELL_NAME = "HeadMaterialShell"

local function clearBasePartTextures(part: BasePart)
	local specialMeshes: { SpecialMesh } = {}
	local blockers: { Instance } = {}
	local isHead = part.Name == "Head"
	for _, child in part:GetDescendants() do
		if child.Name == HEAD_MATERIAL_SHELL_NAME then
			continue
		end
		if child:IsA("SurfaceAppearance") then
			table.insert(blockers, child)
		elseif isHead and (child:IsA("Decal") or child:IsA("Texture")) then
			table.insert(blockers, child)
		elseif child:IsA("SpecialMesh") then
			table.insert(specialMeshes, child)
		end
	end
	for _, blocker in blockers do
		blocker:Destroy()
	end
	for _, mesh in specialMeshes do
		pcall(function()
			mesh.TextureId = ""
		end)
	end

	part.MaterialVariant = ""
	if part:IsA("MeshPart") then
		part.TextureID = ""
		pcall(function()
			(part :: any).TextureContent = (Content :: any).none
		end)
	end
end

local function paintBasePart(part: BasePart, material: Enum.Material?, color: Color3?)
	if part.Name == "HumanoidRootPart" then
		return
	end

	clearBasePartTextures(part)
	if material ~= nil then
		part.Material = material
		if material == Enum.Material.Glass and part.Transparency == 0 then
			part.Transparency = 0.4
		end
	end
	if color ~= nil then
		part.Color = color
	end
end

-- Humanoid 는 이름이 Head 인 MeshPart 의 Material 표시만 막고 Color 는 적용합니다.
-- 같은 메시를 복제해 붙이면 그 복제본에는 재질이 보입니다.
local function mountHeadMaterialShell(head: BasePart, material: Enum.Material, color: Color3?)
	if not head:IsA("MeshPart") then
		return
	end

	local existing = head:FindFirstChild(HEAD_MATERIAL_SHELL_NAME)
	local shell: BasePart
	if existing ~= nil and existing:IsA("BasePart") then
		shell = existing
	else
		local cloned = head:Clone()
		cloned.Name = HEAD_MATERIAL_SHELL_NAME
		for _, child in cloned:GetChildren() do
			child:Destroy()
		end
		cloned.Anchored = false
		cloned.CanCollide = false
		cloned.CanQuery = false
		cloned.CanTouch = false
		cloned.Massless = true
		cloned.CFrame = head.CFrame
		cloned.Parent = head

		local weld = Instance.new("Weld")
		weld.Name = "HeadMaterialShellWeld"
		weld.Part0 = head
		weld.Part1 = cloned
		weld.Parent = cloned
		shell = cloned
	end

	paintBasePart(shell, material, color)
	if head:GetAttribute("HeadMaterialHidden") ~= true then
		head:SetAttribute("HeadMaterialHidden", true)
		head:GetPropertyChangedSignal("Transparency"):Connect(function()
			if head.Transparency < 1 then
				head.Transparency = 1
			end
		end)
	end
	head.Transparency = 1
end

-- 셔츠가 덮는 R15 부위. 이 부위에 재질을 입힐 때만 Shirt 를 걷습니다.
local SHIRT_MESH_PARTS: { [string]: boolean } = {
	uppertorso = true,
	lowertorso = true,
	leftupperarm = true,
	leftlowerarm = true,
	lefthand = true,
	rightupperarm = true,
	rightlowerarm = true,
	righthand = true,
}

local PANTS_MESH_PARTS: { [string]: boolean } = {
	leftupperleg = true,
	leftlowerleg = true,
	leftfoot = true,
	rightupperleg = true,
	rightlowerleg = true,
	rightfoot = true,
}

-- partNames 가 nil 이면 유닛 전체입니다.
local function isSurfaceTarget(part: BasePart, partNames: { [string]: boolean }?): boolean
	if part.Name == "HumanoidRootPart" or part.Name == HEAD_MATERIAL_SHELL_NAME then
		return false
	end
	if partNames == nil then
		return true
	end
	return partNames[string.lower(part.Name)] == true
end

local function clothingCover(partNames: { [string]: boolean }?): (boolean, boolean)
	if partNames == nil then
		return true, true
	end

	local stripShirt = false
	local stripPants = false
	for name in partNames do
		if SHIRT_MESH_PARTS[name] == true then
			stripShirt = true
		end
		if PANTS_MESH_PARTS[name] == true then
			stripPants = true
		end
	end
	return stripShirt, stripPants
end

-- Shirt/Pants 는 MeshPart.Material 위에 그려져 재질이 보이지 않습니다.
local function stripCoveringClothing(model: Model, stripShirt: boolean, stripPants: boolean)
	if not stripShirt and not stripPants then
		return
	end

	local clothing: { Instance } = {}
	for _, descendant in model:GetDescendants() do
		if stripShirt and (descendant:IsA("Shirt") or descendant:IsA("ShirtGraphic")) then
			table.insert(clothing, descendant)
		elseif stripPants and descendant:IsA("Pants") then
			table.insert(clothing, descendant)
		end
	end
	for _, item in clothing do
		item:Destroy()
	end
end

local function watchLateSurfaces(
	model: Model,
	material: Enum.Material?,
	color: Color3?,
	partNames: { [string]: boolean }?,
	stripShirt: boolean,
	stripPants: boolean,
	clearBodyColors: boolean
)
	local previous = surfaceWatchers[model]
	if previous ~= nil then
		previous:Disconnect()
	end

	surfaceWatchers[model] = model.DescendantAdded:Connect(function(descendant)
		local removeShirt = stripShirt and (descendant:IsA("Shirt") or descendant:IsA("ShirtGraphic"))
		local removePants = stripPants and descendant:IsA("Pants")
		local removeBodyColors = clearBodyColors and descendant:IsA("BodyColors")
		if removeShirt or removePants or removeBodyColors then
			descendant:Destroy()
			return
		end
		if descendant.Name == HEAD_MATERIAL_SHELL_NAME then
			return
		end
		if descendant:IsA("SurfaceAppearance") or descendant:IsA("Decal") or descendant:IsA("Texture") then
			local parent = descendant.Parent
			if parent ~= nil and parent:IsA("BasePart") and isSurfaceTarget(parent, partNames) then
				descendant:Destroy()
				paintBasePart(parent, material, color)
			end
			return
		end
		if descendant:IsA("BasePart") and isSurfaceTarget(descendant, partNames) then
			paintBasePart(descendant, material, color)
			if material ~= nil and descendant.Name == "Head" then
				mountHeadMaterialShell(descendant, material, color)
			end
			return
		end
		if descendant:IsA("SpecialMesh") then
			local parent = descendant.Parent
			if parent ~= nil and parent:IsA("BasePart") and isSurfaceTarget(parent, partNames) then
				paintBasePart(parent, material, color)
			end
		end
	end)

	if previous == nil then
		model.Destroying:Once(function()
			local connection = surfaceWatchers[model]
			if connection ~= nil then
				connection:Disconnect()
				surfaceWatchers[model] = nil
			end
		end)
	end
end

local function applyMeshSurface(model: Model, material: Enum.Material?, color: Color3?, partNames: { [string]: boolean }?)
	if material == nil and color == nil then
		return
	end

	local stripShirt, stripPants = clothingCover(partNames)
	-- 전체 적용이거나 색을 바꿀 때는 BodyColors 가 대상 부위의 Color 를 되돌리지 않게 제거합니다.
	local clearBodyColors = partNames == nil or color ~= nil
	stripCoveringClothing(model, stripShirt, stripPants)
	if clearBodyColors then
		local bodyColors = model:FindFirstChildOfClass("BodyColors")
		if bodyColors ~= nil then
			bodyColors:Destroy()
		end
	end

	local parts: { BasePart } = {}
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") and isSurfaceTarget(descendant, partNames) then
			table.insert(parts, descendant)
		end
	end
	for _, part in parts do
		paintBasePart(part, material, color)
	end

	if material ~= nil and (partNames == nil or partNames.head == true) then
		local heads: { BasePart } = {}
		for _, descendant in model:GetDescendants() do
			if descendant:IsA("MeshPart") and descendant.Name == "Head" then
				table.insert(heads, descendant)
			end
		end
		for _, head in heads do
			mountHeadMaterialShell(head, material, color)
		end
	end

	watchLateSurfaces(model, material, color, partNames, stripShirt, stripPants, clearBodyColors)
end

function UnitModelBuilder.applyMeshSurface(model: Model, material: Enum.Material?, color: Color3?)
	applyMeshSurface(model, material, color)
end

local function applySheetMaterial(model: Model, unitId: number)
	local modelStats = UnitModelData.getModel(unitId)
	-- Material 이 없거나 대상 부위가 없으면 TextureID, SurfaceAppearance, Material, Color 를 그대로 둡니다.
	if modelStats == nil or modelStats.Material == nil or modelStats.MaterialMesh == nil then
		return
	end

	local partNames = if modelStats.MaterialMesh.All then nil else modelStats.MaterialMesh.Parts
	applyMeshSurface(model, modelStats.Material, modelStats.MaterialColor, partNames)
end

function UnitModelBuilder.presentModel(model: Model, parent: Instance, options: PresentOptions?)
	local opts: PresentOptions = if options ~= nil then options else {}
	local hasPlacement = opts.standX ~= nil and opts.standZ ~= nil

	UnitModelBuilder.freezeUnitPhysics(model)
	if hasPlacement then
		applyPresentPlacement(model, opts)
	end

	local description = pendingAccessoryDescriptions[model]
	local unitType = model:GetAttribute("UnitType")
	local modelStats = if typeof(unitType) == "number" then UnitModelData.getModel(unitType) else nil
	local usesUnitAsset = model:GetAttribute("UsesUnitAsset") == true
	local playerAppearance = model:GetAttribute("PlayerAppearance") == true
	local preservedWeapons: { HandWeaponSnapshot }? = nil
	-- ApplyDescription 이 손 무기를 지우므로, 설명을 다시 입힐 때만 떼었다가 붙입니다.
	-- 미리 만든 풀 복제본은 무기가 이미 붙어 있어 소환 때 다시 맞추지 않습니다.
	if usesUnitAsset and description ~= nil then
		preservedWeapons = detachImportedHandWeapons(model)
	end

	-- 부모에 올린 뒤에 ScaleTo 하면 클라이언트가 이전 스케일을 먼저 보고 게이지를 그 크기로 만듭니다.
	if not playerAppearance then
		resetRuntimeScale(model)
	end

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

	if preservedWeapons ~= nil then
		restoreImportedHandWeapons(model, preservedWeapons)
	end

	if modelStats ~= nil and not playerAppearance and UnitModelBuilder.getHandGrip(model) == nil then
		attachHandTools(model, modelStats.AccessoryIDs)
	end

	-- UnitAssets 는 HumanoidDescription 스케일을 쓰지 않으므로 시트 Scale 을 Model:ScaleTo 로 적용합니다.
	-- 유저 외형 타워는 ScaleTo 대신 Humanoid 몸 배율을 사용해 관절이 흩어지지 않게 합니다.
	-- ApplyDescription 이 스케일을 되돌릴 수 있어, 표시 이후에 한 번 더 맞춥니다.
	if not playerAppearance then
		resetRuntimeScale(model)
	end
	if usesUnitAsset and modelStats ~= nil and not playerAppearance then
		local gripMotor = UnitModelBuilder.getHandGrip(model)
		if gripMotor ~= nil then
			saveRestGripC0(gripMotor)
		end
	end
	if playerAppearance and modelStats ~= nil then
		applyPlayerBodyScale(model, modelStats.Scale)
		repairLayeredClothingWelds(model)
	end

	if typeof(unitType) == "number" then
		applySheetMaterial(model, unitType)
	end

	if hasPlacement then
		applyPresentPlacement(model, opts)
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

-- 유저 HumanoidDescription 으로 R15 모델을 만들고, 전투 메타데이터만 unitId 시트를 사용합니다.
-- 매치 중 로컬 투명도는 설명에 없으므로 원본 불투명 외형이 됩니다.
function UnitModelBuilder.createPlayerAppearanceModel(
	description: HumanoidDescription,
	unitId: number,
	instanceId: number
): Model?
	local createdOk, created = pcall(function()
		return createR15MeshModel(description)
	end)
	if not createdOk or typeof(created) ~= "Instance" or not created:IsA("Model") then
		warn(`[UnitModelBuilder] Failed to create player appearance model for unit '{unitId}'.`)
		return nil
	end

	local model = created :: Model
	if not UnitModelBuilder.prepareImportedUnitModel(model, unitId, instanceId) then
		model:Destroy()
		return nil
	end

	model:SetAttribute("PlayerAppearance", true)
	model:SetAttribute("ProjectileSpawnAttachment", "RightHand")
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.LocalTransparencyModifier = 0
		end
	end
	return model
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
