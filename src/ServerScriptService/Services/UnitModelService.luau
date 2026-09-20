--!strict
--[[
	UnitModelService
	역할: 서버 전용 유닛 모델 풀·충돌·배치·전투 런타임 관리.
	      모델 생성·표시는 UnitModelBuilder 에 위임합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")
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

local Services = ServerScriptService:WaitForChild("Services")
local CollisionService = require(Services:WaitForChild("CollisionService"))

local UnitModelService = {}

local unitsFolder: Folder? = nil
local GROUND_RAY_ORIGIN_Y = 200
local GROUND_RAY_DISTANCE = 400
local GROUND_FALLBACK_Y = 5
local POOL_STAGING_SURFACE_Y = -2048
local POOL_STAGING_GRID_SPACING = 8
local SUMMON_POSITION_FOLDER_NAME = "SummonPosition"
local GROUND_FOLDER_NAME = "Ground"
local PLACEMENT_QUERY_FOLDER_NAME = "PlacementQuery"
local TEMPLATE_ROOT_NAME = "UnitModelTemplates"
local POOL_IDLE_ROOT_NAME = "UnitModelPool"
local TEMPLATE_MODEL_NAME = "Template"
local POOL_READY_ATTRIBUTE = "PoolReady"
local UNIT_ASSET_ROOT_NAME = "UnitAssets"
local UNIT_ASSET_NAME_PREFIX = "Unit"
local USES_UNIT_ASSET_ATTRIBUTE = "UsesUnitAsset"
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
		for _, phaseName in { "Phase1", "Phase2", "Phase3" } do
			local phaseFolder = map:FindFirstChild(phaseName)
			if phaseFolder ~= nil then
				local groundFolder = phaseFolder:FindFirstChild(GROUND_FOLDER_NAME)
				if groundFolder ~= nil then
					table.insert(include, groundFolder)
				end
				local environment = phaseFolder:FindFirstChild("Environment")
				if environment ~= nil then
					local bridge = environment:FindFirstChild("Bridge")
					if bridge ~= nil then
						table.insert(include, bridge)
					end
				end
			end
		end
	end

	local params = RaycastParams.new()
	if #include > 0 then
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = include
	else
		local excluded: { Instance } = {}
		if map ~= nil then
			for _, phaseName in { "Phase1", "Phase2", "Phase3" } do
				local phaseFolder = map:FindFirstChild(phaseName)
				if phaseFolder ~= nil then
					local summonFolder = phaseFolder:FindFirstChild(SUMMON_POSITION_FOLDER_NAME)
					if summonFolder ~= nil then
						table.insert(excluded, summonFolder)
					end
				end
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
	UnitModelBuilder.freezeUnitPhysics(model)
	UnitModelBuilder.alignFeetToSurface(model, standX, standZ, yawDegrees, getMapGroundSurfaceY(standX, standZ))
end

local function resetPooledModelRuntime(model: Model)
	model:SetAttribute("UnitState", Enums.UnitState.Idle)
	model:SetAttribute("AttackSwing", 0)
	model:SetAttribute(USES_UNIT_ASSET_ATTRIBUTE, nil)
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

	local model = UnitModelBuilder.createUnitModel(unitId, 0)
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

local function getImportedUnitAsset(unitId: number): Model?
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

	local assetName = `{UNIT_ASSET_NAME_PREFIX}{unitId}`
	local asset = assetRoot:FindFirstChild(assetName)
	if asset == nil then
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
	if not clonedSuccessfully or clonedAsset == nil or not clonedAsset:IsA("Model") then
		warn(`[UnitModelService] Failed to clone unit asset 'Unit{unitId}'; using legacy model.`)
		return nil
	end

	local model = clonedAsset :: Model
	if not UnitModelBuilder.prepareImportedUnitModel(model, unitId, instanceId) then
		model:Destroy()
		warn(`[UnitModelService] Unit asset 'Unit{unitId}' failed R15 preparation; using legacy model.`)
		return nil
	end

	return model
end

function UnitModelService.createUnitModel(unitId: number, instanceId: number): Model?
	-- Asset 선택은 서버가 이미 검증한 UnitType/Id만 사용하며, 실패 시 기존 풀/생성 경로로 내려갑니다.
	local imported = createImportedUnitModel(unitId, instanceId)
	if imported ~= nil then
		return imported
	end

	local pooled = acquirePooledModel(unitId, instanceId)
	if pooled ~= nil then
		return pooled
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
	local moveType = if stats ~= nil then stats.MoveType else nil
	UnitModelService.publishAndPlaceUnit(model, position.X, position.Z, 0, moveType)

	return model
end

function UnitModelService.destroyUnitModel(model: Model?)
	if model == nil then
		return
	end

	local unitType = model:GetAttribute("UnitType")
	if
		model:GetAttribute(USES_UNIT_ASSET_ATTRIBUTE) ~= true
		and typeof(unitType) == "number"
		and unitModelPools[unitType] ~= nil
	then
		releasePooledModel(model)
		return
	end

	if model.Parent ~= nil then
		model:Destroy()
	end
end

return UnitModelService
