--!strict
--[[
	UnitModelService
	역할: UnitModelDataSheet 기반 R15 Mesh Avatar(2016 / Robloxian 2.0) 유닛 모델 생성·설정.
]]

local InsertService = game:GetService("InsertService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Util = Shared:WaitForChild("Util")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local R15RigUtil = require(Util:WaitForChild("R15RigUtil"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))

local ServerScriptService = game:GetService("ServerScriptService")
local Services = ServerScriptService:WaitForChild("Services")
local CollisionService = require(Services:WaitForChild("CollisionService"))

local UnitModelService = {}

local unitsFolder: Folder? = nil
local pendingAccessoryDescriptions: { [Model]: HumanoidDescription? } = {}
local GROUND_RAY_ORIGIN_Y = 200
local GROUND_RAY_DISTANCE = 400
local GROUND_FALLBACK_Y = 5
-- 풀 템플릿 예열 시 Workspace 에 잠깐 올릴 때 카메라에 보이지 않는 스테이징 위치
local POOL_STAGING_SURFACE_Y = -2048
local POOL_STAGING_GRID_SPACING = 8
local SUMMON_POSITION_FOLDER_NAME = "SummonPosition"
local GROUND_FOLDER_NAME = "Ground"
local NO_SPAWN_ZONE_FOLDER_NAME = "NoSpawnZone"
local PLACEMENT_QUERY_FOLDER_NAME = "PlacementQuery"
local TEMPLATE_ROOT_NAME = "UnitModelTemplates"
local POOL_IDLE_ROOT_NAME = "UnitModelPool"
local TEMPLATE_MODEL_NAME = "Template"
local POOL_READY_ATTRIBUTE = "PoolReady"
local POOL_WARM_CONCURRENCY = 4
local POOL_MAX_IDLE_PER_UNIT = 12

type PoolEntry = {
	Template: Model,
	Idle: { Model },
}

local unitModelPools: { [number]: PoolEntry } = {}
local poolWarmCompleted = 0
local poolWarmTarget = 0
local templateRoot: Folder? = nil
local poolIdleRoot: Folder? = nil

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

local function getTemplateRoot(): Folder
	if templateRoot ~= nil and templateRoot.Parent ~= nil then
		return templateRoot
	end

	local existing = ServerStorage:FindFirstChild(TEMPLATE_ROOT_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		templateRoot = existing
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = TEMPLATE_ROOT_NAME
	folder.Parent = ServerStorage
	templateRoot = folder
	return folder
end

local function getPoolIdleRoot(): Folder
	if poolIdleRoot ~= nil and poolIdleRoot.Parent ~= nil then
		return poolIdleRoot
	end

	local existing = ServerStorage:FindFirstChild(POOL_IDLE_ROOT_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		poolIdleRoot = existing
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = POOL_IDLE_ROOT_NAME
	folder.Parent = ServerStorage
	poolIdleRoot = folder
	return folder
end

local function getUnitTypeFolder(parent: Folder, unitId: number): Folder
	local name = tostring(unitId)
	local existing = parent:FindFirstChild(name)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = name
	folder.Parent = parent
	return folder
end

local function getPoolStagingPosition(unitId: number): (number, number, number)
	local column = unitId % 32
	local row = math.floor(unitId / 32)
	local standX = column * POOL_STAGING_GRID_SPACING
	local standZ = row * POOL_STAGING_GRID_SPACING
	return standX, standZ, POOL_STAGING_SURFACE_Y
end

local function toAssetUrl(assetId: number): string
	return `rbxassetid://{assetId}`
end

-- Shirt.ShirtTemplate / Pants.PantsTemplate 은 카탈로그 의상 ID(AssetType 11/12)가
-- 아니라 텍스처 템플릿 URL 이 필요합니다. HumanoidDescription.Shirt/Pants 는 카탈로그 ID.
local clothingTemplateCache: { [number]: string } = {}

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

	-- 이미 템플릿 이미지 ID 인 경우(타워 1·2) rbxassetid 로 사용합니다.
	local fallback = toAssetUrl(assetId)
	clothingTemplateCache[assetId] = fallback
	return fallback
end

-- 카탈로그 Mood(78) / Walk(55) / Emote(61) ID 는 LoadAnimation 에 바로 넣을 수 없습니다.
-- InsertService 로 내부 AnimationClip ID 를 꺼냅니다.
-- Idle 기본값(507766388) 같은 AssetType 24 클립은 LoadAsset 하면 R15Anim 경고가 납니다.
local PACKAGED_ANIMATION_ASSET_TYPES: { [number]: boolean } = {
	[48] = true, -- ClimbAnimation
	[50] = true, -- FallAnimation
	[51] = true, -- IdleAnimation
	[52] = true, -- JumpAnimation
	[53] = true, -- RunAnimation
	[54] = true, -- SwimAnimation
	[55] = true, -- WalkAnimation
	[61] = true, -- EmoteAnimation
	[78] = true, -- MoodAnimation
}

local animationClipCache: { [number]: number } = {}

local function getAssetTypeId(assetId: number): number?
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

	return assetTypeId
end

-- Gear(AssetType 19) 는 Accessory 가 아니라 Tool 입니다. HatAccessory 에 넣으면 버려집니다.
local ASSET_TYPE_GEAR = 19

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

	-- 이미 AnimationClip(AssetType 24) 인 경우 카탈로그 ID 그대로 재생합니다.
	animationClipCache[assetId] = assetId
	return assetId
end

--local WHITE_COLOR = Color3.fromRGB(255, 255, 255)
--local WHITE_BRICK_COLOR = BrickColor.new("White")
local LIGHT_ORANGE_COLOR = ColorConstants.UnitModel.LightOrange
local LIGHT_ORANGE_BRICK_COLOR = BrickColor.new("Light orange")

-- Rig Builder "R15 Mesh Avatar (2016)" 에 해당하는 Robloxian 2.0 limb 패키지
-- Catalog Bundle 238 "Man" BodyPart 에셋 (R6/R15ArtistIntent 폴더 포함)
local R15_MESH_MAN_BUNDLE = {
	Torso = 86500008,
	RightArm = 86500036,
	LeftArm = 86500054,
	LeftLeg = 86500064,
	RightLeg = 86500078,
	Head = 10725826963, -- Man Face DynamicHead
}

-- Man UserOutfit — Outfit 기반 Description 이 가장 안전합니다.
local R15_MESH_MAN_OUTFIT_ID = 131929496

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
		local hasTool = loadedAsset:FindFirstChildWhichIsA("Tool", true) ~= nil
		loadedAsset:Destroy()
		if not hasTool then
			warn(`[UnitModelService] Asset {assetId} is not an Accessory.`)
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
	return plan
end

type LayeredAccessoryDesc = {
	AssetId: number,
	AccessoryType: Enum.AccessoryType,
	Order: number,
	IsLayered: boolean,
	Puffiness: number,
}

local function appendAccessoryPlans(description: HumanoidDescription, accessoryIds: { number })
	if #accessoryIds == 0 then
		return
	end

	local rigidHatIds: { number } = {}
	local rigidHairIds: { number } = {}
	local layeredAccessories: { LayeredAccessoryDesc } = {}
	local layeredOrder = 1

	for _, assetId in accessoryIds do
		-- 권총 등 Gear 는 publish 후 RightHand 에 용접합니다.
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

local function clearOutfitCosmetics(description: HumanoidDescription)
	description.HatAccessory = ""
	description.HairAccessory = ""
	description.FaceAccessory = ""
	description.NeckAccessory = ""
	description.ShouldersAccessory = ""
	description.FrontAccessory = ""
	description.BackAccessory = ""
	description.WaistAccessory = ""
	description.Shirt = 0
	description.Pants = 0
	description.GraphicTShirt = 0
	pcall(function()
		description:SetAccessories({}, false)
	end)
end

local function applyManMeshBodyParts(description: HumanoidDescription)
	-- BodyPart(AssetType 27~31) 만 설정. Head 는 Outfit/DynamicHead 값을 유지합니다.
	description.Torso = R15_MESH_MAN_BUNDLE.Torso
	description.LeftArm = R15_MESH_MAN_BUNDLE.LeftArm
	description.RightArm = R15_MESH_MAN_BUNDLE.RightArm
	description.LeftLeg = R15_MESH_MAN_BUNDLE.LeftLeg
	description.RightLeg = R15_MESH_MAN_BUNDLE.RightLeg
end

local function createBaseMeshDescription(): HumanoidDescription
	-- Outfit 에서 가져오면 R15ArtistIntent 폴더가 보장된 limb ID 가 들어갑니다.
	local asyncOk, asyncDesc = pcall(function()
		return (Players :: any):GetHumanoidDescriptionFromOutfitIdAsync(R15_MESH_MAN_OUTFIT_ID)
	end)
	if asyncOk and typeof(asyncDesc) == "Instance" and asyncDesc:IsA("HumanoidDescription") then
		return asyncDesc
	end

	local syncOk, syncDesc = pcall(function()
		return Players:GetHumanoidDescriptionFromOutfitId(R15_MESH_MAN_OUTFIT_ID)
	end)
	if syncOk and typeof(syncDesc) == "Instance" and syncDesc:IsA("HumanoidDescription") then
		return syncDesc
	end

	local fallback = Instance.new("HumanoidDescription")
	applyManMeshBodyParts(fallback)
	return fallback
end

local function buildHumanoidDescription(modelStats: UnitModelData.UnitModelStats): HumanoidDescription
	local description = createBaseMeshDescription()
	clearOutfitCosmetics(description)

	-- Outfit 로드가 비었거나 실패한 경우에만 Catalog BodyPart ID 로 보정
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
	-- 클래식 R15 Mesh 비율 유지 (Rthro 아님)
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
	-- Async API 우선, 미지원 환경에서는 sync 폴백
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

	-- 카탈로그 ID 를 ShirtTemplate 에 넣으면 의상이 안 보입니다.
	-- HumanoidDescription 이 이미 해석한 템플릿이 있으면 유지합니다.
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

-- BodyColors → Head → Shirt/Pants. Accessory 는 HumanoidDescription 경로로 적용합니다.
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

local REST_GRIP_VALUE_NAME = "RestGripC0"
local MUZZLE_NAMES: { [string]: boolean } = {
	Muzzle = true,
	MuzzleAttachment = true,
	FirePoint = true,
	BarrelAttachment = true,
}
local RECOIL_DURATION = 0.12
local RECOIL_PITCH = math.rad(-16)
local PISTOL_MUZZLE_FORWARD_OFFSET = 2.4
local recoilUntilClock: { [Model]: number } = {}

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

local function getRestGripC0(motor: Motor6D): CFrame
	local restValue = motor:FindFirstChild(REST_GRIP_VALUE_NAME)
	if restValue ~= nil and restValue:IsA("CFrameValue") then
		return restValue.Value
	end
	return motor.C0
end

local function getHandGrip(model: Model): (Motor6D?, BasePart?, BasePart?)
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

local function getMuzzleAttachment(model: Model): Attachment?
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Attachment") and MUZZLE_NAMES[descendant.Name] then
			return descendant
		end
	end

	return nil
end

local function loadHandTool(assetId: number): Tool?
	local success, loadedAsset = pcall(function()
		return InsertService:LoadAsset(assetId)
	end)
	if not success or typeof(loadedAsset) ~= "Instance" then
		warn(`[UnitModelService] Failed to load hand tool {assetId}.`)
		return nil
	end

	local tool = extractTool(loadedAsset)
	loadedAsset:Destroy()
	if tool == nil then
		warn(`[UnitModelService] Asset {assetId} is not a Tool.`)
		return nil
	end

	return tool
end

local function weldToolToRightHand(model: Model, tool: Tool)
	local rightHand = model:FindFirstChild("RightHand")
	if rightHand == nil or not rightHand:IsA("BasePart") then
		warn(`[UnitModelService] RightHand missing; cannot attach '{tool.Name}'.`)
		tool:Destroy()
		return
	end

	local handle = tool:FindFirstChild("Handle")
	if handle == nil or not handle:IsA("BasePart") then
		warn(`[UnitModelService] Tool '{tool.Name}' has no Handle.`)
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
			warn(`[UnitModelService] Using fallback pistol for asset {assetId}.`)
			tool = createFallbackPistol()
		end

		weldToolToRightHand(model, tool)
		model.Destroying:Connect(function()
			recoilUntilClock[model] = nil
		end)
		-- 오른손에는 한 자루만 붙입니다.
		return
	end
end

local function applyAccessoryDescription(humanoid: Humanoid, description: HumanoidDescription, instanceId: string)
	local success, err = pcall(function()
		humanoid:ApplyDescriptionAsync(description)
	end)

	if not success then
		warn(`[UnitModelService] Failed to apply accessory description for '{instanceId}': {err}`)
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

local function getMapGroundSurfaceY(standX: number, standZ: number): number
	local map = Workspace:FindFirstChild("Map")
	local groundFolder = if map ~= nil then map:FindFirstChild(GROUND_FOLDER_NAME) else nil

	local params = RaycastParams.new()
	if groundFolder ~= nil then
		-- NoSpawnZone Union / PlacementQuery 프로브에 먼저 맞으면 RedGround 위 허공에 붙습니다.
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { groundFolder }
	else
		local excluded: { Instance } = {}
		if map ~= nil then
			local summonFolder = map:FindFirstChild(SUMMON_POSITION_FOLDER_NAME)
			if summonFolder ~= nil then
				table.insert(excluded, summonFolder)
			end
			local noSpawnFolder = map:FindFirstChild(NO_SPAWN_ZONE_FOLDER_NAME)
			if noSpawnFolder ~= nil then
				table.insert(excluded, noSpawnFolder)
			end
		end
		local currentUnitsFolder = Workspace:FindFirstChild("Units")
		if currentUnitsFolder ~= nil then
			table.insert(excluded, currentUnitsFolder)
		end
		local placementQuery = Workspace:FindFirstChild(PLACEMENT_QUERY_FOLDER_NAME)
		if placementQuery ~= nil then
			table.insert(excluded, placementQuery)
		end
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = excluded
	end

	local hit = Workspace:Raycast(
		Vector3.new(standX, GROUND_RAY_ORIGIN_Y, standZ),
		Vector3.new(0, -GROUND_RAY_DISTANCE, 0),
		params
	)
	if hit ~= nil then
		return hit.Position.Y
	end
	return GROUND_FALLBACK_Y
end

local function freezeUnitPhysics(model: Model)
	local rootPart = model:FindFirstChild("HumanoidRootPart")
	if rootPart ~= nil and rootPart:IsA("BasePart") then
		rootPart.Anchored = true
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil then
		humanoid.PlatformStand = true
	end
end

local function alignFeetToSurface(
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

function UnitModelService.placeUnitOnGround(
	model: Model,
	standX: number,
	standZ: number,
	yawDegrees: number
)
	freezeUnitPhysics(model)
	alignFeetToSurface(model, standX, standZ, yawDegrees, getMapGroundSurfaceY(standX, standZ))
end

local function createUnitModelInternal(unitId: number, instanceId: number): Model?
	local modelStats = UnitModelData.getModel(unitId)
	if modelStats == nil then
		warn(`[UnitModelService] No model data for unit '{unitId}'.`)
		return nil
	end

	local description = buildHumanoidDescription(modelStats)
	local model = createR15MeshModel(description)
	model.Name = tostring(instanceId)
	model:SetAttribute("InstanceId", instanceId)

	local humanoid = model:FindFirstChildOfClass("Humanoid")

	-- Mesh Avatar 조인트 C0/C1 은 생성 결과를 유지하고 Humanoid 설정만 보정합니다.
	R15RigUtil.ensureR15Rig(model)
	freezeUnitPhysics(model)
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

local function resetPooledModelRuntime(model: Model)
	model:SetAttribute("UnitState", Enums.UnitState.Idle)
	model:SetAttribute("AttackSwing", 0)
	model:SetAttribute("TeamType", nil)
	model:SetAttribute("Health", nil)
	model:SetAttribute("MaxHealth", nil)
	model:SetAttribute("MoveSpeed", nil)
	model:SetAttribute("UnitLevel", nil)
	model:SetAttribute("MoveType", nil)
	model:SetAttribute("IsLanded", nil)
	recoilUntilClock[model] = nil
	freezeUnitPhysics(model)

	local motor = getHandGrip(model)
	if motor ~= nil then
		motor.C0 = getRestGripC0(motor)
	end
end

local function acquirePooledModel(unitId: number, instanceId: number): Model?
	local entry = unitModelPools[unitId]
	if entry == nil then
		return nil
	end

	local model = table.remove(entry.Idle)
	if model == nil then
		model = entry.Template:Clone()
	end

	model.Name = tostring(instanceId)
	model:SetAttribute("InstanceId", instanceId)
	resetPooledModelRuntime(model)
	return model
end

local function releasePooledModel(model: Model)
	local unitType = model:GetAttribute("UnitType")
	if typeof(unitType) ~= "number" then
		model:Destroy()
		return
	end

	local entry = unitModelPools[unitType]
	if entry == nil then
		model:Destroy()
		return
	end

	if #entry.Idle >= POOL_MAX_IDLE_PER_UNIT then
		model:Destroy()
		return
	end

	resetPooledModelRuntime(model)
	model.Name = "Pooled"
	model:SetAttribute("InstanceId", 0)
	model.Parent = getUnitTypeFolder(getPoolIdleRoot(), unitType)
	table.insert(entry.Idle, model)
end

local function warmUnitTemplate(unitId: number): boolean
	if unitModelPools[unitId] ~= nil then
		return true
	end

	if UnitModelData.getModel(unitId) == nil then
		warn(`[UnitModelService] No model data for pool warm unit '{unitId}'.`)
		return false
	end

	local model = createUnitModelInternal(unitId, 0)
	if model == nil then
		return false
	end

	local stagingX, stagingZ, stagingY = getPoolStagingPosition(unitId)
	UnitModelService.publishUnitModel(model, stagingX, stagingZ, 0, stagingY)
	model.Name = TEMPLATE_MODEL_NAME
	model:SetAttribute("InstanceId", 0)
	model:SetAttribute(POOL_READY_ATTRIBUTE, true)
	model.Parent = getUnitTypeFolder(getTemplateRoot(), unitId)

	unitModelPools[unitId] = {
		Template = model,
		Idle = {},
	}

	return true
end

function UnitModelService.createUnitModel(unitId: number, instanceId: number): Model?
	local pooled = acquirePooledModel(unitId, instanceId)
	if pooled ~= nil then
		return pooled
	end

	return createUnitModelInternal(unitId, instanceId)
end

function UnitModelService.isPoolReady(unitId: number): boolean
	return unitModelPools[unitId] ~= nil
end

function UnitModelService.waitForPoolReady(unitIds: { number }, timeoutSeconds: number?): boolean
	if #unitIds == 0 then
		return true
	end

	local timeout = timeoutSeconds or 120
	local deadline = os.clock() + timeout

	while os.clock() < deadline do
		local allReady = true
		for _, unitId in unitIds do
			if unitModelPools[unitId] == nil then
				allReady = false
				break
			end
		end
		if allReady then
			return true
		end
		task.wait(0.05)
	end

	warn("[UnitModelService] Pool warm timed out; falling back to direct model creation.")
	return false
end

function UnitModelService.warmPool(unitIds: { number }?)
	local ids = unitIds
	if ids == nil then
		ids = UnitModelData.getAllModelIds()
	end

	if #ids == 0 then
		return
	end

	local startedAt = os.clock()
	local queue = table.clone(ids)
	poolWarmTarget = #queue
	poolWarmCompleted = 0

	local function worker()
		while true do
			local unitId = table.remove(queue, 1)
			if unitId == nil then
				break
			end

			if unitModelPools[unitId] == nil then
				warmUnitTemplate(unitId)
			end
			poolWarmCompleted += 1
		end
	end

	local workerCount = math.min(POOL_WARM_CONCURRENCY, #ids)
	for _ = 1, workerCount do
		task.spawn(worker)
	end

	while poolWarmCompleted < poolWarmTarget do
		task.wait()
	end

	print(
		`[UnitModelService] Pool warmed {poolWarmCompleted}/{poolWarmTarget} templates in {string.format("%.2f", os.clock() - startedAt)}s`
	)
end

function UnitModelService.publishUnitModel(
	model: Model,
	standX: number?,
	standZ: number?,
	yawDegrees: number?,
	surfaceY: number?
)
	freezeUnitPhysics(model)

	local description = pendingAccessoryDescriptions[model]
	local unitType = model:GetAttribute("UnitType")
	local modelStats = if typeof(unitType) == "number" then UnitModelData.getModel(unitType) else nil

	local resolvedSurfaceY = surfaceY
	if standX ~= nil and standZ ~= nil then
		if resolvedSurfaceY == nil then
			resolvedSurfaceY = getMapGroundSurfaceY(standX, standZ)
		end
		alignFeetToSurface(model, standX, standZ, yawDegrees or 0, resolvedSurfaceY)
	end

	-- ApplyDescriptionAsync 는 Humanoid가 DataModel(Workspace)에 연결된 뒤에만 동작합니다.
	-- 이미 최종 위치에 정렬된 모델을 먼저 publish하여 원점/공중 깜빡임을 막습니다.
	CollisionService.assignUnitCollision(model)
	model.Parent = getUnitsFolder()

	if description ~= nil then
		pendingAccessoryDescriptions[model] = nil

		local humanoid = model:FindFirstChildOfClass("Humanoid")
		if humanoid ~= nil then
			applyAccessoryDescription(humanoid, description, model.Name)
			freezeUnitPhysics(model)
			if modelStats ~= nil then
				applyClothingFromStats(model, modelStats)
			end
		end
	end

	-- ApplyDescription 이 Tool 을 지울 수 있어 액세서리 적용 뒤에 권총을 붙입니다.
	if modelStats ~= nil and getHandGrip(model) == nil then
		attachHandTools(model, modelStats.AccessoryIDs)
	end

	-- Description 적용으로 Scale/발 위치가 바뀔 수 있어 같은 좌표에서 Y만 다시 보정합니다.
	if standX ~= nil and standZ ~= nil and resolvedSurfaceY ~= nil then
		alignFeetToSurface(model, standX, standZ, yawDegrees or 0, resolvedSurfaceY)
	end
end

function UnitModelService.restoreHandToolGrip(model: Model)
	local motor = getHandGrip(model)
	if motor == nil then
		return
	end

	recoilUntilClock[model] = nil
	motor.C0 = getRestGripC0(motor)
end

function UnitModelService.kickHandToolRecoil(model: Model)
	local motor = getHandGrip(model)
	if motor == nil then
		return
	end

	motor.C0 = getRestGripC0(motor) * CFrame.Angles(RECOIL_PITCH, 0, 0)
	recoilUntilClock[model] = os.clock() + RECOIL_DURATION
	task.delay(RECOIL_DURATION, function()
		if motor.Parent == nil then
			return
		end
		if recoilUntilClock[model] == nil then
			return
		end
		motor.C0 = getRestGripC0(motor)
	end)
end

function UnitModelService.getProjectileOrigin(
	model: Model?,
	fallback: Vector3,
	targetPosition: Vector3?
): Vector3
	if model == nil then
		return fallback
	end

	local _, rightHand = getHandGrip(model)
	if model:GetAttribute("ProjectileID") == "Bullet" and rightHand ~= nil then
		-- Luger Gear의 내부 Muzzle/FirePoint는 총구 위치를 보장하지 않습니다.
		-- 오른손 높이에서 실제 발사 방향으로 권총 길이만큼 이동한 전용 총구를 사용합니다.
		local direction = model:GetPivot().LookVector
		if targetPosition ~= nil then
			local toTarget = targetPosition - rightHand.Position
			if toTarget.Magnitude > 1e-4 then
				direction = toTarget.Unit
			end
		end
		return rightHand.Position + direction * PISTOL_MUZZLE_FORWARD_OFFSET
	end

	local muzzle = getMuzzleAttachment(model)
	if muzzle ~= nil then
		return muzzle.WorldCFrame.Position
	end

	return fallback
end

function UnitModelService.spawnUnitModel(unitId: number, position: Vector3, instanceId: number): Model?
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

	UnitModelService.publishUnitModel(model, position.X, position.Z)

	return model
end

function UnitModelService.destroyUnitModel(model: Model?)
	if model == nil then
		return
	end

	local unitType = model:GetAttribute("UnitType")
	if typeof(unitType) == "number" and unitModelPools[unitType] ~= nil then
		releasePooledModel(model)
		return
	end

	if model.Parent ~= nil then
		model:Destroy()
	end
end

return UnitModelService
