--!strict
--[[
	UnitModelService
	역할: 서버 전용 유닛 모델 풀·충돌·배치·전투 런타임 관리.
	      모델 생성·표시는 UnitModelBuilder 에 위임합니다.
	      매치 준비 중 덱·스테이지 유닛을 미리 만들어, 첫 소환에서 모델 생성과 에셋 로딩이 일어나지 않게 합니다.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local ProjectileData = require(Data:WaitForChild("ProjectileData"))
local ProjectileEnums = require(Shared:WaitForChild("ProjectileEnums"))
local UnitModelBuilder = require(Util:WaitForChild("UnitModelBuilder"))
local UnitAnimationUtil = require(Util:WaitForChild("UnitAnimationUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local CollisionService = require(Services:WaitForChild("CollisionService"))

local UnitModelService = {}

local unitsFolder: Folder? = nil
local GROUND_RAY_ORIGIN_Y = 200
local GROUND_RAY_DISTANCE = 400
local GROUND_FALLBACK_Y = 5
local POOL_STAGING_SURFACE_Y = -2048
local POOL_STAGING_GRID_SPACING = 8
local GROUND_PART_NAME = "Ground"
local PLACEMENT_QUERY_FOLDER_NAME = "PlacementQuery"
local TEMPLATE_ROOT_NAME = "UnitModelTemplates"
local POOL_IDLE_ROOT_NAME = "UnitModelPool"
local TEMPLATE_MODEL_NAME = "Template"
local POOL_READY_ATTRIBUTE = "PoolReady"
local PRELOAD_TEMPLATE_ATTRIBUTE = "PreloadTemplate"
local CLIENT_PRELOAD_FOLDER_NAME = "UnitModelPreload"
local WARM_STAGING_FOLDER_NAME = "UnitModelWarmStaging"
local UNIT_ASSET_ROOT_NAME = "UnitAssets"
local USER_UNIT_ASSET_NAME = "user"
local APPEARANCE_WAIT_SECONDS = 8
local POOL_WARM_CONCURRENCY = 4
local POOL_MAX_IDLE_PER_UNIT = 12

type PoolEntry = {
	Template: Model,
	Idle: { Model },
}

local unitModelPools: { [number]: PoolEntry } = {}
local requestPoolRefill: (number) -> ()
local warmingUnitIds: { [number]: boolean } = {}
local warmFailedUnitIds: { [number]: boolean } = {}
local poolWarmCompleted = 0
local poolWarmTarget = 0
local templateRoot: Folder? = nil
local poolIdleRoot: Folder? = nil
local warmStagingFolder: Folder? = nil
local clientPreloadFolder: Folder? = nil

local RECOIL_DURATION = 0.12
local RECOIL_PITCH = math.rad(-16)
local PISTOL_MUZZLE_FORWARD_OFFSET = 2.4
local recoilUntilClock: { [Model]: number } = {}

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

local function getWarmStagingFolder(): Folder
	if warmStagingFolder ~= nil and warmStagingFolder.Parent ~= nil then
		return warmStagingFolder
	end

	local existing = Workspace:FindFirstChild(WARM_STAGING_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		warmStagingFolder = existing
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = WARM_STAGING_FOLDER_NAME
	folder.Parent = Workspace
	warmStagingFolder = folder
	return folder
end

local function getClientPreloadFolder(): Folder
	if clientPreloadFolder ~= nil and clientPreloadFolder.Parent ~= nil then
		return clientPreloadFolder
	end

	local existing = ReplicatedStorage:FindFirstChild(CLIENT_PRELOAD_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		clientPreloadFolder = existing
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = CLIENT_PRELOAD_FOLDER_NAME
	folder.Parent = ReplicatedStorage
	clientPreloadFolder = folder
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

local function getMapGroundSurfaceY(standX: number, standZ: number): number
	local map = Workspace:FindFirstChild("Map")
	local include: { Instance } = {}
	if map ~= nil then
		local gameplayCore = map:FindFirstChild("GameplayCore")
		local ground = if gameplayCore ~= nil then gameplayCore:FindFirstChild(GROUND_PART_NAME) else nil
		if ground ~= nil and ground:IsA("BasePart") then
			table.insert(include, ground)
		end
	end

	local params = RaycastParams.new()
	if #include > 0 then
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = include
	else
		local excluded: { Instance } = {}
		if map ~= nil then
			local gameplayCore = map:FindFirstChild("GameplayCore")
			if gameplayCore ~= nil then
				table.insert(excluded, gameplayCore)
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
		if warmStagingFolder ~= nil then
			table.insert(excluded, warmStagingFolder)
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
	UnitModelBuilder.freezeUnitPhysics(model)
	UnitModelBuilder.alignFeetToSurface(model, standX, standZ, yawDegrees, getMapGroundSurfaceY(standX, standZ))
end

local function resetPooledModelRuntime(model: Model)
	UnitAnimationUtil.stopUnitAnimation(model)
	model:SetAttribute("UnitState", Enums.UnitState.Idle)
	model:SetAttribute("AttackSwing", 0)
	model:SetAttribute("TeamType", nil)
	model:SetAttribute("Health", nil)
	model:SetAttribute("MaxHealth", nil)
	model:SetAttribute("MoveSpeed", nil)
	model:SetAttribute("UnitLevel", nil)
	model:SetAttribute("MoveType", nil)
	model:SetAttribute("IsLanded", nil)
	model:SetAttribute("AuraTypes", nil)
	model:SetAttribute("DebuffVFX", nil)
	model:SetAttribute("ElementType", nil)
	model:SetAttribute("ElementFireStacks", nil)
	model:SetAttribute("ElementDarkStacks", nil)
	model:SetAttribute("ElementWaterUntil", nil)
	model:SetAttribute("ElementNatureUntil", nil)
	model:SetAttribute("IsBoss", nil)
	model:SetAttribute("IsRaidBoss", nil)
	model:SetAttribute("BossGrade", nil)
	model:SetAttribute("BossGaugeColor", nil)
	if CollectionService:HasTag(model, "RaidBoss") then
		CollectionService:RemoveTag(model, "RaidBoss")
	end
	recoilUntilClock[model] = nil
	UnitModelBuilder.freezeUnitPhysics(model)

	local motor = UnitModelBuilder.getHandGrip(model)
	if motor ~= nil then
		motor.C0 = UnitModelBuilder.getRestGripC0(motor)
	end
end

local function acquirePooledModel(unitId: number, instanceId: number): Model?
	local entry = unitModelPools[unitId]
	if entry == nil then
		return nil
	end

	local pooled = table.remove(entry.Idle)
	local model: Model
	if pooled == nil then
		model = entry.Template:Clone()
	else
		model = pooled
	end

	model.Name = tostring(instanceId)
	model:SetAttribute("InstanceId", instanceId)
	resetPooledModelRuntime(model)
	-- 반납 직후 스케일을 맞추지만, 그 사이에 보스 ScaleTo 가 다시 들어간 모델을 전장에 올리기 전에 한 번 더 되돌립니다.
	UnitModelBuilder.resetRuntimeScale(model)
	requestPoolRefill(unitId)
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
	-- Workspace 에 있는 동안 ScaleTo 하면 클라이언트 게이지까지 커집니다. 복제되지 않는 풀로 옮긴 뒤에 되돌립니다.
	model.Parent = getUnitTypeFolder(getPoolIdleRoot(), unitType)
	UnitModelBuilder.resetRuntimeScale(model)
	table.insert(entry.Idle, model)
end

local function getUnitAssetName(unitId: number): string?
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return nil
	end
	if stats.UnitAsset == "" then
		return nil
	end
	return stats.UnitAsset
end

local function isUserUnitAsset(unitId: number): boolean
	local assetName = getUnitAssetName(unitId)
	return assetName ~= nil and string.lower(assetName) == USER_UNIT_ASSET_NAME
end

local function getAppearancePlayer(): Player?
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("TeamType") == Enums.TeamType.Blue then
			return player
		end
	end
	local players = Players:GetPlayers()
	return players[1]
end

local function waitForAppearanceDescription(player: Player): HumanoidDescription?
	if not player:HasAppearanceLoaded() then
		local loaded = false
		local connection = player.CharacterAppearanceLoaded:Connect(function()
			loaded = true
		end)
		local deadline = os.clock() + APPEARANCE_WAIT_SECONDS
		while not loaded and player.Parent ~= nil and os.clock() < deadline do
			task.wait(0.1)
		end
		connection:Disconnect()
	end

	local character = player.Character
	if character ~= nil then
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid ~= nil then
			local appliedOk, applied = pcall(function()
				return humanoid:GetAppliedDescription()
			end)
			if appliedOk and typeof(applied) == "Instance" and applied:IsA("HumanoidDescription") then
				return applied
			end
		end
	end

	if player.UserId > 0 then
		local userOk, fromUser = pcall(function()
			return Players:GetHumanoidDescriptionFromUserId(player.UserId)
		end)
		if userOk and typeof(fromUser) == "Instance" and fromUser:IsA("HumanoidDescription") then
			return fromUser
		end
	end

	return nil
end

local function createUserAppearanceModel(unitId: number, instanceId: number): Model?
	local player = getAppearancePlayer()
	if player ~= nil then
		local description = waitForAppearanceDescription(player)
		if description ~= nil then
			local model = UnitModelBuilder.createPlayerAppearanceModel(description, unitId, instanceId)
			description:Destroy()
			if model ~= nil then
				return model
			end
		end
	end

	warn(`[UnitModelService] Unit '{unitId}' UnitAsset User 외형을 만들지 못했습니다.`)
	return nil
end

local function getImportedUnitAsset(unitId: number): Model?
	if isUserUnitAsset(unitId) then
		return nil
	end

	local assetName = getUnitAssetName(unitId)
	if assetName == nil then
		warn(`[UnitModelService] Unit '{unitId}' UnitAsset 가 비어 있습니다. 기본 모델을 사용합니다.`)
		return nil
	end

	local assetRoot = ServerStorage:FindFirstChild(UNIT_ASSET_ROOT_NAME)
	if assetRoot == nil then
		return nil
	end
	if not assetRoot:IsA("Folder") then
		warn(
			`[UnitModelService] ServerStorage.{UNIT_ASSET_ROOT_NAME} must be a Folder; using legacy model for unit '{unitId}'.`
		)
		return nil
	end

	local asset = assetRoot:FindFirstChild(assetName)
	if asset == nil then
		warn(
			`[UnitModelService] ServerStorage.{UNIT_ASSET_ROOT_NAME}.{assetName} 를 찾지 못했습니다. Unit '{unitId}' 는 기본 모델을 사용합니다.`
		)
		return nil
	end
	if not asset:IsA("Model") then
		warn(
			`[UnitModelService] Unit asset '{asset:GetFullName()}' is not a Model; using legacy model for unit '{unitId}'.`
		)
		return nil
	end

	local humanoid = asset:FindFirstChildOfClass("Humanoid")
	local rootPart = asset:FindFirstChild("HumanoidRootPart")
	if humanoid == nil or humanoid.RigType ~= Enum.HumanoidRigType.R15 or rootPart == nil or not rootPart:IsA("BasePart") then
		warn(
			`[UnitModelService] Unit asset '{asset:GetFullName()}' requires an R15 Humanoid and BasePart HumanoidRootPart; using legacy model for unit '{unitId}'.`
		)
		return nil
	end

	return asset
end

local function createImportedUnitModel(unitId: number, instanceId: number): Model?
	local asset = getImportedUnitAsset(unitId)
	if asset == nil then
		return nil
	end

	UnitModelBuilder.makeCloneable(asset)

	local clonedSuccessfully, clonedAsset = pcall(function()
		return asset:Clone()
	end)
	if not clonedSuccessfully or not clonedAsset:IsA("Model") then
		warn(`[UnitModelService] Failed to clone unit asset '{getUnitAssetName(unitId) or unitId}'; using legacy model.`)
		return nil
	end

	local model = clonedAsset :: Model
	if not UnitModelBuilder.prepareImportedUnitModel(model, unitId, instanceId) then
		model:Destroy()
		warn(`[UnitModelService] Unit asset '{getUnitAssetName(unitId) or unitId}' failed R15 preparation; using legacy model.`)
		return nil
	end

	return model
end

local function getWarmIdleCount(unitId: number): number
	local stats = UnitData.getUnit(unitId)
	local count = 1
	if stats ~= nil then
		count = math.max(1, math.floor(stats.SummonUnitCount))
	end
	return math.min(count, POOL_MAX_IDLE_PER_UNIT)
end

local function seedIdleModels(unitId: number, template: Model)
	local entry = unitModelPools[unitId]
	if entry == nil then
		return
	end

	local targetCount = getWarmIdleCount(unitId)
	while #entry.Idle < targetCount do
		local clonedOk, cloned = pcall(function()
			return template:Clone()
		end)
		if not clonedOk or typeof(cloned) ~= "Instance" or not cloned:IsA("Model") then
			warn(`[UnitModelService] Failed to seed pooled model for unit '{unitId}'.`)
			break
		end

		local idleModel = cloned :: Model
		resetPooledModelRuntime(idleModel)
		idleModel.Name = "Pooled"
		idleModel:SetAttribute("InstanceId", 0)
		idleModel.Parent = getUnitTypeFolder(getPoolIdleRoot(), unitId)
		table.insert(entry.Idle, idleModel)
	end
end

-- 소환 시점에 복제가 몰리지 않도록 소진된 풀을 미리 보충합니다.
-- 전체 유닛 종류를 통틀어 프레임당 최대 한 모델만 복제합니다.
local refillPending: { [number]: boolean } = {}
local refillRunning = false
requestPoolRefill = function(unitId: number)
	refillPending[unitId] = true
	if refillRunning then return end
	refillRunning = true
	task.defer(function()
		while next(refillPending) ~= nil do
			task.wait()
			local id = next(refillPending)
			if id == nil then break end
			refillPending[id] = nil
			local entry = unitModelPools[id]
			if entry == nil or #entry.Idle >= getWarmIdleCount(id) then continue end
			debug.profilebegin("Combat.SpawnPoolRefill")
			local ok, err = pcall(function()
				local model = entry.Template:Clone()
				resetPooledModelRuntime(model)
				model.Name = "Pooled"
				model:SetAttribute("InstanceId", 0)
				model.Parent = getUnitTypeFolder(getPoolIdleRoot(), id)
				table.insert(entry.Idle, model)
			end)
			debug.profileend()
			if not ok then
				warn(`[UnitModelService] Pool refill failed for '{id}': {err}`)
			elseif #entry.Idle < getWarmIdleCount(id) then
				refillPending[id] = true
			end
		end
		refillRunning = false
	end)
end

local function publishClientPreloadClone(unitId: number, template: Model)
	local folder = getClientPreloadFolder()
	local name = tostring(unitId)
	if folder:FindFirstChild(name) ~= nil then
		return
	end

	UnitModelBuilder.makeCloneable(template)
	local clonedOk, cloned = pcall(function()
		return template:Clone()
	end)
	if not clonedOk or typeof(cloned) ~= "Instance" or not cloned:IsA("Model") then
		warn(`[UnitModelService] Failed to publish preload model for unit '{unitId}'.`)
		return
	end

	local preloadModel = cloned :: Model
	preloadModel.Name = name
	preloadModel:SetAttribute("InstanceId", 0)
	preloadModel:SetAttribute(PRELOAD_TEMPLATE_ATTRIBUTE, true)
	preloadModel.Parent = folder
end

local function storeWarmTemplate(unitId: number): boolean
	local model = if isUserUnitAsset(unitId)
		then createUserAppearanceModel(unitId, 0)
		else createImportedUnitModel(unitId, 0)
	if model == nil and not isUserUnitAsset(unitId) then
		if UnitModelData.getModel(unitId) == nil then
			warn(`[UnitModelService] No model data for pool warm unit '{unitId}'.`)
			return false
		end
		model = UnitModelBuilder.createUnitModel(unitId, 0)
	end
	if model == nil then
		warn(`[UnitModelService] Failed to warm unit model '{unitId}'.`)
		return false
	end

	-- ApplyDescriptionAsync 는 Humanoid 가 Workspace 에 있을 때만 동작합니다.
	-- Units 폴더가 아니므로 전투·연출은 이 임시 모델을 유닛으로 보지 않습니다.
	local stagingX, stagingZ, stagingY = getPoolStagingPosition(unitId)
	UnitModelBuilder.presentModel(model, getWarmStagingFolder(), {
		surfaceY = stagingY,
		yawDegrees = 0,
		standX = stagingX,
		standZ = stagingZ,
	})

	model.Name = TEMPLATE_MODEL_NAME
	model:SetAttribute("InstanceId", 0)
	model:SetAttribute(POOL_READY_ATTRIBUTE, true)
	UnitModelBuilder.makeCloneable(model)
	model.Parent = getUnitTypeFolder(getTemplateRoot(), unitId)

	unitModelPools[unitId] = {
		Template = model,
		Idle = {},
	}
	seedIdleModels(unitId, model)
	publishClientPreloadClone(unitId, model)
	return true
end

local function warmUnitTemplate(unitId: number): boolean
	local existing = unitModelPools[unitId]
	if existing ~= nil then
		publishClientPreloadClone(unitId, existing.Template)
		return true
	end

	if warmFailedUnitIds[unitId] then
		return false
	end

	if warmingUnitIds[unitId] then
		while warmingUnitIds[unitId] do
			task.wait()
		end
		local warmed = unitModelPools[unitId]
		if warmed ~= nil then
			publishClientPreloadClone(unitId, warmed.Template)
			return true
		end
		return false
	end

	warmingUnitIds[unitId] = true
	local built = false
	local ok, err = pcall(function()
		built = storeWarmTemplate(unitId)
	end)
	warmingUnitIds[unitId] = nil

	if not ok then
		warmFailedUnitIds[unitId] = true
		warn(`[UnitModelService] Pool warm error for unit '{unitId}': {err}`)
		return false
	end
	if not built then
		warmFailedUnitIds[unitId] = true
	end
	return built
end

function UnitModelService.createPlayerAppearanceUnitModel(
	description: HumanoidDescription,
	unitId: number,
	instanceId: number
): Model?
	return UnitModelBuilder.createPlayerAppearanceModel(description, unitId, instanceId)
end

function UnitModelService.createUnitModel(unitId: number, instanceId: number): Model?
	-- 준비 중에 만들어 둔 템플릿을 먼저 씁니다. 첫 소환에서 리그 생성·ApplyDescription 이 돌지 않습니다.
	if unitModelPools[unitId] == nil and not warmFailedUnitIds[unitId] then
		warmUnitTemplate(unitId)
	end

	local pooled = acquirePooledModel(unitId, instanceId)
	if pooled ~= nil then
		return pooled
	end

	if isUserUnitAsset(unitId) then
		local appearance = createUserAppearanceModel(unitId, instanceId)
		if appearance ~= nil then
			return appearance
		end
		return UnitModelBuilder.createUnitModel(unitId, instanceId)
	end

	local imported = createImportedUnitModel(unitId, instanceId)
	if imported ~= nil then
		return imported
	end

	return UnitModelBuilder.createUnitModel(unitId, instanceId)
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
	local ids: { number }
	if unitIds == nil then
		ids = UnitModelData.getAllModelIds()
	else
		ids = unitIds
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

			warmUnitTemplate(unitId)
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

function UnitModelService.prepareMatchUnitPreload(unitIds: { number }): number
	local folder = getClientPreloadFolder()
	folder:ClearAllChildren()
	UnitModelService.warmPool(unitIds)
	return #folder:GetChildren()
end

function UnitModelService.publishUnitModel(
	model: Model,
	standX: number?,
	standZ: number?,
	yawDegrees: number?,
	surfaceY: number?,
	hoverY: number?,
	pitchDegrees: number?
)
	local resolvedSurfaceY = surfaceY
	if hoverY == nil and standX ~= nil and standZ ~= nil and resolvedSurfaceY == nil then
		resolvedSurfaceY = getMapGroundSurfaceY(standX, standZ)
	end

	-- ApplyDescriptionAsync 는 Humanoid가 DataModel(Workspace)에 연결된 뒤에만 동작합니다.
	-- 이미 최종 위치에 정렬된 모델을 먼저 publish하여 원점/공중 깜빡임을 막습니다.
	if standX ~= nil and standZ ~= nil then
		UnitModelBuilder.freezeUnitPhysics(model)
		if hoverY ~= nil then
			UnitModelBuilder.placeAtHover(model, standX, standZ, hoverY, yawDegrees or 0, pitchDegrees or 0)
		else
			UnitModelBuilder.alignFeetToSurface(model, standX, standZ, yawDegrees or 0, resolvedSurfaceY or 0)
		end
	end

	CollisionService.assignUnitCollision(model)

	UnitModelBuilder.presentModel(model, getUnitsFolder(), {
		surfaceY = resolvedSurfaceY,
		yawDegrees = yawDegrees,
		standX = standX,
		standZ = standZ,
		hoverY = hoverY,
		pitchDegrees = pitchDegrees,
	})
end

function UnitModelService.placeUnitInAir(model: Model, standX: number, standZ: number, yawDegrees: number)
	UnitModelBuilder.freezeUnitPhysics(model)
	UnitModelBuilder.placeAtHover(
		model,
		standX,
		standZ,
		IngameConstants.Fly.Height,
		yawDegrees,
		IngameConstants.Fly.MovePitchDegrees
	)
end

function UnitModelService.publishAndPlaceUnit(
	model: Model,
	standX: number,
	standZ: number,
	yawDegrees: number,
	moveType: Enums.MoveType?
)
	if moveType == Enums.MoveType.Fly then
		UnitModelService.publishUnitModel(
			model,
			standX,
			standZ,
			yawDegrees,
			nil,
			IngameConstants.Fly.Height,
			IngameConstants.Fly.MovePitchDegrees
		)
		return
	end

	UnitModelService.publishUnitModel(model, standX, standZ, yawDegrees)
	UnitModelService.placeUnitOnGround(model, standX, standZ, yawDegrees)
end

function UnitModelService.restoreHandToolGrip(model: Model)
	local motor = UnitModelBuilder.getHandGrip(model)
	if motor == nil then
		return
	end

	recoilUntilClock[model] = nil
	motor.C0 = UnitModelBuilder.getRestGripC0(motor)
end

function UnitModelService.kickHandToolRecoil(model: Model)
	local motor = UnitModelBuilder.getHandGrip(model)
	if motor == nil then
		return
	end

	motor.C0 = UnitModelBuilder.getRestGripC0(motor) * CFrame.Angles(RECOIL_PITCH, 0, 0)
	recoilUntilClock[model] = os.clock() + RECOIL_DURATION
	task.delay(RECOIL_DURATION, function()
		if motor.Parent == nil then
			return
		end
		if recoilUntilClock[model] == nil then
			return
		end
		motor.C0 = UnitModelBuilder.getRestGripC0(motor)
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

	local projectileStats = ProjectileData.resolveFromAttribute(model:GetAttribute("ProjectileID"))
	local _, rightHand = UnitModelBuilder.getHandGrip(model)
	local isBolt = projectileStats ~= nil and projectileStats.ShapeType == ProjectileEnums.ShapeType.Bolt
	if isBolt and rightHand ~= nil then
		local direction = model:GetPivot().LookVector
		if targetPosition ~= nil then
			local toTarget = targetPosition - rightHand.Position
			if toTarget.Magnitude > 1e-4 then
				direction = toTarget.Unit
			end
		end
		return rightHand.Position + direction * PISTOL_MUZZLE_FORWARD_OFFSET
	end

	local fromSpawn = UnitModelBuilder.getProjectileSpawnWorldPosition(model, nil)
	if fromSpawn ~= nil then
		return fromSpawn
	end

	return fallback
end

function UnitModelService.spawnUnitModel(unitId: number, position: Vector3, instanceId: number): Model?
	local model = UnitModelService.createUnitModel(unitId, instanceId)
	if model == nil then
		return nil
	end

	local stats = UnitData.getUnit(unitId)
	local moveType: Enums.MoveType? = if stats ~= nil then stats.MoveType else nil
	UnitModelService.publishAndPlaceUnit(model, position.X, position.Z, 0, moveType)

	return model
end

function UnitModelService.destroyUnitModel(model: Model?)
	if model == nil then
		return
	end

	if model:GetAttribute(PRELOAD_TEMPLATE_ATTRIBUTE) == true then
		return
	end

	-- 유저 외형과 지역 바닥 테마는 SurfaceAppearance·텍스처를 지우므로 풀에 되돌리지 않습니다.
	if model:GetAttribute("PlayerAppearance") == true or model:GetAttribute("AreaThemeAppearance") == true then
		if model.Parent ~= nil then
			model:Destroy()
		end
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
