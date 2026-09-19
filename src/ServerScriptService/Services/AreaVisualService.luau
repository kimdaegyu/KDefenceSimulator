--!strict
--[[
	AreaVisualService
	역할: Game Place 매치 시작 시 ServerStorage.AreaAssets.Area{N} 모델을
	      Workspace.Map 지정 마커 좌표에 복제·배치합니다.

	폴더 구조 (Studio):
	  ServerStorage.AreaAssets.Area1
	    LandmarkL  (Model)
	    Tower      (Model)
	    Prop       (Model)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local MapLayoutUtil = require(Util:WaitForChild("MapLayoutUtil"))

local AREA_ASSETS_ROOT_NAME = "AreaAssets"
local AREA_FOLDER_PREFIX = "Area"
local MODEL_LANDMARK = "LandmarkL"
local MODEL_TOWER = "Tower"
local MODEL_PROP = "Prop"

local MAP_NAME = "Map"
local VISUAL_FOLDER_NAME = "Visual"
local PLACED_FOLDER_NAME = "Placed"
local LANDMARK_MARKER_NAME = "Landmark"
local LEFT_FOLDER_NAME = "Left"
local RIGHT_FOLDER_NAME = "Right"
local PROP_MARKER_NAMES = { "Prob1", "Prob2", "Prob3" }

local MAIN_TOWER_NAME = "MainTower"

local LANDMARK_ORIENTATION = Vector3.new(0, 180, 0)
local LEFT_PROP_ORIENTATION = Vector3.new(0, 90, 0)
local RIGHT_PROP_ORIENTATION = Vector3.new(0, -90, 0)
local RED_TOWER_ORIENTATION = Vector3.new(0, 180, 0)
local BLUE_TOWER_ORIENTATION = Vector3.new(0, 0, 0)

local MAIN_TOWER_SCALE = 8.6
local TOWER_PLACEMENT_Y = -0.5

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

local function getAnchorPosition(anchor: Instance): Vector3?
	if anchor:IsA("BasePart") then
		return anchor.Position
	end
	if anchor:IsA("Model") then
		return anchor:GetPivot().Position
	end
	return nil
end

local function setFullyTransparent(target: Instance)
	if target:IsA("BasePart") then
		target.Transparency = 1
		return
	end

	if target:IsA("Model") then
		for _, descendant in target:GetDescendants() do
			if descendant:IsA("BasePart") then
				descendant.Transparency = 1
			end
		end
	end
end

local function getOrCreatePlacedFolder(map: Instance): Folder
	local visual = map:FindFirstChild(VISUAL_FOLDER_NAME)
	if visual == nil then
		visual = Instance.new("Folder")
		visual.Name = VISUAL_FOLDER_NAME
		visual.Parent = map
	end

	local existing = visual:FindFirstChild(PLACED_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		placedFolder = existing
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = PLACED_FOLDER_NAME
	folder.Parent = visual
	placedFolder = folder
	return folder
end

local function clearPlaced(map: Instance)
	local visual = map:FindFirstChild(VISUAL_FOLDER_NAME)
	if visual == nil then
		return
	end

	local existing = visual:FindFirstChild(PLACED_FOLDER_NAME)
	if existing ~= nil then
		existing:ClearAllChildren()
		placedFolder = if existing:IsA("Folder") then existing else nil
	end
end

local function getAreaFolder(areaId: number): Folder?
	local root = ServerStorage:FindFirstChild(AREA_ASSETS_ROOT_NAME)
	if root == nil or not root:IsA("Folder") then
		warn(`[AreaVisualService] ServerStorage.{AREA_ASSETS_ROOT_NAME} 폴더가 없습니다.`)
		return nil
	end

	local folderName = `{AREA_FOLDER_PREFIX}{areaId}`
	local areaFolder = root:FindFirstChild(folderName)
	if areaFolder == nil or not areaFolder:IsA("Folder") then
		warn(`[AreaVisualService] ServerStorage.{AREA_ASSETS_ROOT_NAME}.{folderName} 폴더가 없습니다.`)
		return nil
	end

	return areaFolder
end

local function getTemplateModel(areaFolder: Folder, modelName: string): Model?
	local template = areaFolder:FindFirstChild(modelName)
	if template == nil or not template:IsA("Model") then
		warn(`[AreaVisualService] {areaFolder:GetFullName()}.{modelName} Model 을 찾지 못했습니다.`)
		return nil
	end

	return template
end

local function placeClone(
	template: Model,
	parent: Instance,
	position: Vector3,
	orientationDegrees: Vector3,
	scale: number?,
	instanceName: string
): Model
	local clone = template:Clone()
	clone.Name = instanceName
	clone.Parent = parent

	if typeof(scale) == "number" and scale > 0 then
		clone:ScaleTo(scale)
	end

	clone:PivotTo(orientationToCFrame(position, orientationDegrees))
	return clone
end

local function placeAtMarker(
	template: Model?,
	marker: Instance?,
	parent: Instance,
	orientationDegrees: Vector3,
	scale: number?,
	instanceName: string,
	missingMarkerLabel: string
)
	if template == nil then
		return
	end

	if marker == nil then
		warn(`[AreaVisualService] {missingMarkerLabel} 마커를 찾지 못해 '{instanceName}' 배치를 건너뜁니다.`)
		return
	end

	local position = getAnchorPosition(marker)
	if position == nil then
		warn(`[AreaVisualService] {missingMarkerLabel} 에서 위치를 읽지 못했습니다.`)
		return
	end

	placeClone(template, parent, position, orientationDegrees, scale, instanceName)
end

local function placeTowerVisual(
	towerTemplate: Model?,
	phaseFolder: Instance,
	phaseName: string,
	factionName: string,
	orientationDegrees: Vector3,
	parent: Instance
)
	if towerTemplate == nil then
		return
	end

	local faction = phaseFolder:FindFirstChild(factionName)
	if faction == nil then
		warn(`[AreaVisualService] Workspace.Map.{phaseName}.{factionName} 을 찾지 못했습니다.`)
		return
	end

	local towerMarker = faction:FindFirstChild(MAIN_TOWER_NAME)
	if towerMarker == nil then
		warn(`[AreaVisualService] Workspace.Map.{phaseName}.{factionName}.{MAIN_TOWER_NAME} 을 찾지 못했습니다.`)
		return
	end

	setFullyTransparent(towerMarker)

	local position = getAnchorPosition(towerMarker)
	if position == nil then
		warn(`[AreaVisualService] Workspace.Map.{phaseName}.{factionName}.{MAIN_TOWER_NAME} 에서 위치를 읽지 못했습니다.`)
		return
	end

	placeClone(
		towerTemplate,
		parent,
		Vector3.new(position.X, TOWER_PLACEMENT_Y, position.Z),
		orientationDegrees,
		MAIN_TOWER_SCALE,
		`{phaseName}_{factionName}_{MAIN_TOWER_NAME}`
	)
end

local function placePhaseProps(
	propTemplate: Model?,
	visualPhaseFolder: Instance?,
	phaseName: string,
	parent: Instance
)
	if visualPhaseFolder == nil then
		warn(`[AreaVisualService] Workspace.Map.{VISUAL_FOLDER_NAME}.{phaseName} 을 찾지 못했습니다.`)
		return
	end

	local leftFolder = visualPhaseFolder:FindFirstChild(LEFT_FOLDER_NAME)
	for _, markerName in PROP_MARKER_NAMES do
		local marker = if leftFolder ~= nil then leftFolder:FindFirstChild(markerName) else nil
		placeAtMarker(
			propTemplate,
			marker,
			parent,
			LEFT_PROP_ORIENTATION,
			nil,
			`{phaseName}_Left_{markerName}`,
			`Workspace.Map.{VISUAL_FOLDER_NAME}.{phaseName}.{LEFT_FOLDER_NAME}.{markerName}`
		)
	end

	local rightFolder = visualPhaseFolder:FindFirstChild(RIGHT_FOLDER_NAME)
	for _, markerName in PROP_MARKER_NAMES do
		local marker = if rightFolder ~= nil then rightFolder:FindFirstChild(markerName) else nil
		placeAtMarker(
			propTemplate,
			marker,
			parent,
			RIGHT_PROP_ORIENTATION,
			nil,
			`{phaseName}_Right_{markerName}`,
			`Workspace.Map.{VISUAL_FOLDER_NAME}.{phaseName}.{RIGHT_FOLDER_NAME}.{markerName}`
		)
	end
end

function AreaVisualService.clear()
	local map = Workspace:FindFirstChild(MAP_NAME)
	if map ~= nil then
		clearPlaced(map)
	end
end

function AreaVisualService.getPlacedTowerVisual(phase: number, factionName: string): Model?
	local phaseName = MapLayoutUtil.getPhaseFolderName(phase)
	if phaseName == nil then
		return nil
	end

	local map = MapLayoutUtil.getMap()
	if map == nil then
		return nil
	end

	local visual = map:FindFirstChild(VISUAL_FOLDER_NAME)
	if visual == nil then
		return nil
	end

	local placed = visual:FindFirstChild(PLACED_FOLDER_NAME)
	if placed == nil then
		return nil
	end

	local instance = placed:FindFirstChild(`{phaseName}_{factionName}_{MAIN_TOWER_NAME}`)
	if instance ~= nil and instance:IsA("Model") then
		return instance
	end
	return nil
end

function AreaVisualService.apply(areaId: number)
	local map = Workspace:FindFirstChild(MAP_NAME)
	if map == nil then
		warn("[AreaVisualService] Workspace.Map 이 없어 지역 비주얼을 배치하지 않습니다.")
		return
	end

	local areaFolder = getAreaFolder(areaId)
	if areaFolder == nil then
		return
	end

	clearPlaced(map)
	local parent = getOrCreatePlacedFolder(map)

	local landmarkTemplate = getTemplateModel(areaFolder, MODEL_LANDMARK)
	local towerTemplate = getTemplateModel(areaFolder, MODEL_TOWER)
	local propTemplate = getTemplateModel(areaFolder, MODEL_PROP)

	local visual = map:FindFirstChild(VISUAL_FOLDER_NAME)
	local landmarkMarker = if visual ~= nil then visual:FindFirstChild(LANDMARK_MARKER_NAME) else nil
	placeAtMarker(
		landmarkTemplate,
		landmarkMarker,
		parent,
		LANDMARK_ORIENTATION,
		nil,
		MODEL_LANDMARK,
		`Workspace.Map.{VISUAL_FOLDER_NAME}.{LANDMARK_MARKER_NAME}`
	)

	for phase = 1, MapLayoutUtil.PHASE_COUNT do
		local phaseName = MapLayoutUtil.getPhaseFolderName(phase)
		if phaseName == nil then
			continue
		end

		placePhaseProps(propTemplate, MapLayoutUtil.getVisualPhaseFolder(phase, map), phaseName, parent)

		local phaseFolder = MapLayoutUtil.getPhaseFolder(phase, map)
		if phaseFolder == nil then
			warn(`[AreaVisualService] Workspace.Map.{phaseName} 을 찾지 못했습니다.`)
			continue
		end

		placeTowerVisual(
			towerTemplate,
			phaseFolder,
			phaseName,
			"RedFaction",
			RED_TOWER_ORIENTATION,
			parent
		)
		placeTowerVisual(
			towerTemplate,
			phaseFolder,
			phaseName,
			"BlueFaction",
			BLUE_TOWER_ORIENTATION,
			parent
		)
	end

	print(`[AreaVisualService] Area {areaId} 비주얼 배치 완료.`)
end

return AreaVisualService
