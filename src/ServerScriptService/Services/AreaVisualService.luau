--!strict
--[[
	AreaVisualService
	역할: 단일 GamePlace 전장에 지역 에셋과 양 진영 메인 타워 외형을 배치합니다.
]]

local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local AREA_ASSETS_ROOT_NAME = "AreaAssets"
local AREA_FOLDER_PREFIX = "Area"
local TOWER_FOLDER_SUFFIX = "Tower"
local TOWER_MODEL_NAME = "Tower"
local MAP_NAME = "Map"
local GAMEPLAY_CORE_NAME = "GameplayCore"
local MAP_ORIGIN_NAME = "MapOrigin"
local PLACED_FOLDER_NAME = "AreaVisuals"
local MAIN_TOWER_NAME = "MainTower"
local TOWER_PLACEMENT_Y = -0.5
local RED_TOWER_NAME = "RedTeam_Tower"
local BLUE_TOWER_NAME = "BlueTeam_Tower"

type TowerPlacement = {
	FactionName: string,
	InstanceName: string,
	OrientationDegrees: Vector3,
}

local TOWER_PLACEMENTS: { TowerPlacement } = {
	{
		FactionName = "RedFaction",
		InstanceName = RED_TOWER_NAME,
		OrientationDegrees = Vector3.new(0, -180, 0),
	},
	{
		FactionName = "BlueFaction",
		InstanceName = BLUE_TOWER_NAME,
		OrientationDegrees = Vector3.new(0, 0, 0),
	},
}

local AreaVisualService = {}
local placedFolder: Folder? = nil

local function orientationToCFrame(position: Vector3, orientationDegrees: Vector3): CFrame
	return CFrame.new(position)
		* CFrame.fromOrientation(
			math.rad(orientationDegrees.X),
			math.rad(orientationDegrees.Y),
			math.rad(orientationDegrees.Z)
		)
end

local function setFullyTransparent(target: Instance)
	if target:IsA("BasePart") then
		target.Transparency = 1
		return
	end
	for _, descendant in target:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Transparency = 1
		end
	end
end

local function getAssetFolder(name: string): Folder?
	local root = ServerStorage:FindFirstChild(AREA_ASSETS_ROOT_NAME)
	if root == nil or not root:IsA("Folder") then
		warn(`[AreaVisualService] ServerStorage.{AREA_ASSETS_ROOT_NAME} 폴더가 없습니다.`)
		return nil
	end
	local folder = root:FindFirstChild(name)
	if folder == nil or not folder:IsA("Folder") then
		warn(`[AreaVisualService] ServerStorage.{AREA_ASSETS_ROOT_NAME}.{name} 폴더가 없습니다.`)
		return nil
	end
	return folder
end

local function getOrCreatePlacedFolder(map: Instance): Folder
	local existing = map:FindFirstChild(PLACED_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		placedFolder = existing
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = PLACED_FOLDER_NAME
	folder.Parent = map
	placedFolder = folder
	return folder
end

local function placeFolderContentsAtOrigin(folder: Instance, origin: CFrame)
	for _, child in folder:GetChildren() do
		if child:IsA("Model") then
			child:PivotTo(origin * child:GetPivot())
		elseif child:IsA("BasePart") then
			child.CFrame = origin * child.CFrame
		else
			placeFolderContentsAtOrigin(child, origin)
		end
	end
end

function AreaVisualService.clear()
	local map = Workspace:FindFirstChild(MAP_NAME)
	if map == nil then
		return
	end
	local existing = map:FindFirstChild(PLACED_FOLDER_NAME)
	if existing ~= nil then
		existing:Destroy()
	end
	placedFolder = nil
end

function AreaVisualService.getPlacedTowerVisual(_phase: number, factionName: string): Model?
	local folder = placedFolder
	if folder == nil then
		return nil
	end

	local instanceName = if factionName == "RedFaction"
		then RED_TOWER_NAME
		elseif factionName == "BlueFaction" then BLUE_TOWER_NAME
		else `{factionName}_{MAIN_TOWER_NAME}`
	local tower = folder:FindFirstChild(instanceName)
	return if tower ~= nil and tower:IsA("Model") then tower else nil
end

function AreaVisualService.apply(areaId: number)
	local map = Workspace:FindFirstChild(MAP_NAME)
	if map == nil then
		warn("[AreaVisualService] Workspace.Map 이 없어 지역 비주얼을 배치하지 않습니다.")
		return
	end
	local gameplayCore = map:FindFirstChild(GAMEPLAY_CORE_NAME)
	if gameplayCore == nil then
		warn(`[AreaVisualService] Workspace.Map.{GAMEPLAY_CORE_NAME} 을 찾지 못했습니다.`)
		return
	end
	local mapOrigin = gameplayCore:FindFirstChild(MAP_ORIGIN_NAME)
	if mapOrigin == nil or not mapOrigin:IsA("BasePart") then
		warn(`[AreaVisualService] Workspace.Map.{GAMEPLAY_CORE_NAME}.{MAP_ORIGIN_NAME} Part 를 찾지 못했습니다.`)
		return
	end

	local areaFolder = getAssetFolder(`{AREA_FOLDER_PREFIX}{areaId}`)
	local towerFolder = getAssetFolder(`{AREA_FOLDER_PREFIX}{areaId}{TOWER_FOLDER_SUFFIX}`)
	if areaFolder == nil or towerFolder == nil then
		return
	end
	local towerTemplate = towerFolder:FindFirstChild(TOWER_MODEL_NAME)
	if towerTemplate == nil or not towerTemplate:IsA("Model") then
		warn(`[AreaVisualService] {towerFolder:GetFullName()}.{TOWER_MODEL_NAME} Model 을 찾지 못했습니다.`)
		return
	end

	AreaVisualService.clear()
	local parent = getOrCreatePlacedFolder(map)
	local areaClone = areaFolder:Clone()
	areaClone.Name = `Area{areaId}`
	areaClone.Parent = parent
	-- Area{N} 는 Folder 이므로 자체적으로 PivotTo 할 수 없습니다. 최상위 오브젝트들의
	-- 에셋 원점 기준 변환을 MapOrigin 에 합성해, 폴더 전체를 한 덩어리처럼 배치합니다.
	placeFolderContentsAtOrigin(areaClone, mapOrigin.CFrame)

	for _, placement in TOWER_PLACEMENTS do
		local faction = gameplayCore:FindFirstChild(placement.FactionName)
		local marker = if faction ~= nil then faction:FindFirstChild(MAIN_TOWER_NAME) else nil
		if marker == nil or not marker:IsA("BasePart") then
			warn(
				`[AreaVisualService] Workspace.Map.{GAMEPLAY_CORE_NAME}.{placement.FactionName}.{MAIN_TOWER_NAME} Part 를 찾지 못했습니다.`
			)
			continue
		end
		setFullyTransparent(marker)
		local towerClone = towerTemplate:Clone()
		towerClone.Name = placement.InstanceName
		towerClone.Parent = parent
		towerClone:PivotTo(
			orientationToCFrame(
				Vector3.new(marker.Position.X, TOWER_PLACEMENT_Y, marker.Position.Z),
				placement.OrientationDegrees
			)
		)
	end

	print(`[AreaVisualService] Area {areaId} 비주얼 배치 완료.`)
end

return AreaVisualService
