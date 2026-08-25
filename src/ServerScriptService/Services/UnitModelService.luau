--!strict
--[[
	UnitModelService
	역할: UnitModelDataSheet 기반 R15 Mesh Avatar(2016 / Robloxian 2.0) 유닛 모델 생성·설정.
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

local ServerScriptService = game:GetService("ServerScriptService")
local Services = ServerScriptService:WaitForChild("Services")
local CollisionService = require(Services:WaitForChild("CollisionService"))

local UnitModelService = {}

local unitsFolder: Folder? = nil
local pendingAccessoryDescriptions: { [Model]: HumanoidDescription? } = {}
local GROUND_RAY_ORIGIN_Y = 200
local GROUND_RAY_DISTANCE = 400
local GROUND_FALLBACK_Y = 5
local SUMMON_POSITION_FOLDER_NAME = "SummonPosition"
local GROUND_FOLDER_NAME = "Ground"
local NO_SPAWN_ZONE_FOLDER_NAME = "NoSpawnZone"
local PLACEMENT_QUERY_FOLDER_NAME = "PlacementQuery"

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
local LIGHT_ORANGE_COLOR = Color3.fromRGB(234, 184, 146)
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
		humanoid:ApplyDescriptionAsync(description)
	end)

	if not success then
		warn(`[UnitModelService] Failed to apply accessory description for '{instanceId}': {err}`)
	end
end

local function applyModelMetadata(model: Model, unitId: number, modelStats: UnitModelData.UnitModelStats)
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

function UnitModelService.placeUnitOnGround(
	model: Model,
	standX: number,
	standZ: number,
	yawDegrees: number
)
	local surfaceY = getMapGroundSurfaceY(standX, standZ)
	local rootPart = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = model:FindFirstChildOfClass("Humanoid")

	if rootPart ~= nil then
		rootPart.Anchored = true
	end
	if humanoid ~= nil then
		humanoid.PlatformStand = true
	end

	-- publish 후 Scale·액세서리가 반영된 모델의 실제 발바닥을 지면에 맞춥니다.
	if model:IsDescendantOf(Workspace) then
		task.wait()
	end
	model:PivotTo(buildPlacementCFrame(Vector3.new(standX, surfaceY + 50, standZ), yawDegrees))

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

function UnitModelService.createUnitModel(unitId: number, instanceId: number): Model?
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
	CollisionService.assignUnitCollision(model)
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
	if typeof(unitType) == "number" then
		local modelStats = UnitModelData.getModel(unitType)
		if modelStats ~= nil then
			applyClothingFromStats(model, modelStats)
		end
	end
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

	UnitModelService.publishUnitModel(model)

	return model
end

function UnitModelService.destroyUnitModel(model: Model?)
	if model and model.Parent then
		model:Destroy()
	end
end

return UnitModelService
