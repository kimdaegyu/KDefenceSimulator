--!strict
--[[
	TowerModelService
	역할: TowerModelDataSheet 기반 R15 BlockAvatar 타워 모델 생성·설정.
]]

local InsertService = game:GetService("InsertService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local TowerModelData = require(Shared:WaitForChild("TowerModelData"))

local TowerModelService = {}

local towersFolder: Folder? = nil

local function getTowersFolder(): Folder
	if towersFolder == nil then
		local existingFolder = Workspace:FindFirstChild("Towers")
		if existingFolder and existingFolder:IsA("Folder") then
			towersFolder = existingFolder
		else
			local folder = Instance.new("Folder")
			folder.Name = "Towers"
			folder.Parent = Workspace
			towersFolder = folder
		end
	end

	return towersFolder :: Folder
end

local function buildHumanoidDescription(modelStats: TowerModelData.TowerModelStats): HumanoidDescription
	local description = Instance.new("HumanoidDescription")

	if modelStats.ShirtID > 0 then
		description.Shirt = modelStats.ShirtID
	end

	if modelStats.PantsID > 0 then
		description.Pants = modelStats.PantsID
	end

	if modelStats.FaceID > 0 then
		description.Face = modelStats.FaceID
	end

	local scale = modelStats.Scale
	description.HeightScale = scale
	description.WidthScale = scale
	description.DepthScale = scale
	description.HeadScale = scale
	description.BodyTypeScale = 0

	return description
end

local function applyAccessory(humanoid: Humanoid, assetId: number)
	local success, loadedAsset = pcall(function()
		return InsertService:LoadAsset(assetId)
	end)

	if not success or loadedAsset == nil then
		warn(`[TowerModelService] Failed to load accessory asset {assetId}.`)
		return
	end

	local accessory = loadedAsset:FindFirstChildWhichIsA("Accessory", true)
	if accessory == nil then
		warn(`[TowerModelService] Asset {assetId} is not an Accessory.`)
		loadedAsset:Destroy()
		return
	end

	humanoid:AddAccessory(accessory:Clone())
	loadedAsset:Destroy()
end

local function applyModelMetadata(model: Model, towerId: string, modelStats: TowerModelData.TowerModelStats)
	model:SetAttribute("TowerType", towerId)
	model:SetAttribute("Anim_Idle", modelStats.Anim_Idle)
	model:SetAttribute("Anim_Walk", modelStats.Anim_Walk)
	model:SetAttribute("Anim_Attack", modelStats.Anim_Attack)
	model:SetAttribute("Anim_Death", modelStats.Anim_Death)

	if modelStats.ProjectileID ~= nil then
		model:SetAttribute("ProjectileID", modelStats.ProjectileID)
	end
end

function TowerModelService.spawnTowerModel(
	towerId: string,
	position: Vector3,
	instanceId: string
): Model?
	local modelStats = TowerModelData.getModel(towerId)
	if modelStats == nil then
		warn(`[TowerModelService] No model data for tower '{towerId}'.`)
		return nil
	end

	local description = buildHumanoidDescription(modelStats)
	local model = Players:CreateHumanoidModelFromDescription(description, Enum.HumanoidRigType.R15)
	model.Name = instanceId

	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None

		for _, accessoryId in modelStats.AccessoryIDs do
			applyAccessory(humanoid, accessoryId)
		end
	end

	local rootPart = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	if rootPart then
		model:PivotTo(CFrame.new(position))
	else
		model:MoveTo(position)
	end

	applyModelMetadata(model, towerId, modelStats)
	model.Parent = getTowersFolder()

	return model
end

function TowerModelService.destroyTowerModel(model: Model?)
	if model and model.Parent then
		model:Destroy()
	end
end

return TowerModelService
