--!strict
--[[
	AreaVisualService
	역할: 단일 GamePlace 전장에 지역 에셋과 양 진영 메인 타워 외형을 배치합니다.
	      AreaDataSheet.Distance 만큼 양 진영 기준점 Z 를 최초 위치 기준으로 벌립니다.
	      GroundColor / GroundMaterial 이 있으면 GameplayCore.Ground 에 적용합니다.
	      Background 는 AreaDataSheet.Background 를 ImageLabel.Image 에 넣습니다.
	      나이트 지역은 ServerStorage.AreaAssets 에서 (AreaId - 100) 폴더를 사용합니다.
	      Lighting / ColorCorrection 은 AreaType 별 IngameConstants.AreaLighting 을 적용합니다.
	      속성 던전은 Lighting.ClockTime 을 0 으로 둡니다.
	      AreaType 이 Element 이면 Ground 를 숨기고, 양 진영 MainTower 는 일반 던전과 같이 투명도 1 로 둔 뒤 AreaNTower 를 복제해 배치합니다.
	      배치한 AreaN.Side 와 Circle180 하위 MeshPart 색은 ElementDataSheet.ColorHex 입니다.
	      AreaN.Probs 안 Model 의 Mesh 는 ForceField 재질과 같은 ColorHex 를 씁니다.
	      속성 던전은 GameplayCore.Wall 의 모든 Part Y 를 -50 으로 내립니다.
]]

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
local VFXData = require(Shared:WaitForChild("Data"):WaitForChild("VFXData"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local RgbColor = require(Shared:WaitForChild("Util"):WaitForChild("RgbColor"))

local AREA_ASSETS_ROOT_NAME = "AreaAssets"
local AREA_FOLDER_PREFIX = "Area"
local TOWER_FOLDER_SUFFIX = "Tower"
local TOWER_MODEL_NAME = "Tower"
local MAP_NAME = "Map"
local GAMEPLAY_CORE_NAME = "GameplayCore"
local MAP_ORIGIN_NAME = "MapOrigin"
local PLACED_FOLDER_NAME = "AreaVisuals"
local MAIN_TOWER_NAME = "MainTower"
local GROUND_PART_NAME = "Ground"
local AREA_SIDE_NAME = "Side"
local AREA_CIRCLE_NAME = "Circle180"
local AREA_PROBS_NAME = "Probs"
local ELEMENT_GROUND_TRANSPARENCY = 1
local WALL_FOLDER_NAME = "Wall"
local ELEMENT_WALL_Y = -50
local BACKGROUND_PART_NAME = "Background"
local SURFACE_GUI_NAME = "SurfaceGui"
local BACKGROUND_IMAGE_NAME = "ImageLabel"
local COLOR_CORRECTION_NAME = "ColorCorrection"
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
-- 최초 월드 배치의 Z. Area 재적용 때 Distance 가 누적되지 않도록 이 값만 기준으로 씁니다.
local baseZByPart: { [BasePart]: number } = {}

local function getAreaDistance(areaId: number): number
	local area = AreaData.getArea(areaId)
	if area == nil then
		return 0
	end

	return math.max(area.Distance or 0, 0)
end

local function applyAreaLighting(areaId: number)
	local area = AreaData.getArea(areaId)
	local areaType: Enums.AreaType = if area ~= nil then area.AreaType else Enums.AreaType.Normal
	local preset = IngameConstants.AreaLighting[areaType]
	if preset == nil then
		preset = IngameConstants.AreaLighting[Enums.AreaType.Normal]
	end
	if preset == nil then
		return
	end

	Lighting.ClockTime = preset.ClockTime
	Lighting.Brightness = preset.Brightness
	Lighting.ExposureCompensation = preset.ExposureCompensation
	Lighting.Ambient = preset.Ambient
	Lighting.OutdoorAmbient = preset.OutdoorAmbient

	local correction = Lighting:FindFirstChild(COLOR_CORRECTION_NAME)
	if correction == nil then
		local created = Instance.new("ColorCorrectionEffect")
		created.Name = COLOR_CORRECTION_NAME
		created.Parent = Lighting
		correction = created
	end
	if not correction:IsA("ColorCorrectionEffect") then
		warn(`[AreaVisualService] Lighting.{COLOR_CORRECTION_NAME} 이 ColorCorrectionEffect 가 아닙니다.`)
		return
	end

	correction.Enabled = true
	correction.Saturation = preset.Saturation
	correction.Contrast = preset.Contrast
	correction.TintColor = preset.TintColor
end

local function applyBackgroundImage(areaRoot: Instance?, image: string): boolean
	if areaRoot == nil or image == "" then
		return false
	end

	local background = areaRoot:FindFirstChild(BACKGROUND_PART_NAME)
	local surfaceGui = if background ~= nil then background:FindFirstChild(SURFACE_GUI_NAME) else nil
	local imageLabel = if surfaceGui ~= nil then surfaceGui:FindFirstChild(BACKGROUND_IMAGE_NAME) else nil
	if imageLabel == nil or not imageLabel:IsA("ImageLabel") then
		return false
	end

	imageLabel.Image = image
	return true
end

local function parseGroundColor(text: string, areaId: number): Color3?
	local color = RgbColor.parse(text)
	if color == nil and text ~= "" then
		warn(`[AreaVisualService] Area {areaId} GroundColor '{text}' 는 0~255 r;g;b 형식이 아닙니다.`)
	end

	return color
end

local function parseGroundMaterial(text: string): Enum.Material?
	local direct = (Enum.Material :: any)[text]
	if typeof(direct) == "EnumItem" then
		return direct :: Enum.Material
	end

	local lower = string.lower(text)
	for _, item in Enum.Material:GetEnumItems() do
		if string.lower(item.Name) == lower then
			return item
		end
	end

	return nil
end

function AreaVisualService.getGroundAppearance(areaId: number): (Enum.Material?, Color3?)
	local area = AreaData.getArea(areaId)
	if area == nil then
		return nil, nil
	end

	local color: Color3? = nil
	if area.GroundColor ~= "" then
		color = parseGroundColor(area.GroundColor, areaId)
	end

	local material: Enum.Material? = nil
	if area.GroundMaterial ~= "" then
		material = parseGroundMaterial(area.GroundMaterial)
		if material == nil then
			warn(`[AreaVisualService] Area {areaId} GroundMaterial '{area.GroundMaterial}' 를 찾지 못했습니다.`)
		end
	end

	return material, color
end

local function applyGroundTheme(gameplayCore: Instance, areaId: number)
	local material, color = AreaVisualService.getGroundAppearance(areaId)
	if material == nil and color == nil then
		return
	end

	local ground = gameplayCore:FindFirstChild(GROUND_PART_NAME)
	if ground == nil or not ground:IsA("BasePart") then
		warn(`[AreaVisualService] Workspace.Map.{GAMEPLAY_CORE_NAME}.{GROUND_PART_NAME} Part 를 찾지 못했습니다.`)
		return
	end

	if color ~= nil then
		ground.Color = color
	end
	if material ~= nil then
		ground.Material = material
	end
end

local function findBasePart(parent: Instance?, childName: string, label: string): BasePart?
	if parent == nil then
		warn(`[AreaVisualService] {label} Part 를 찾지 못했습니다.`)
		return nil
	end

	local child = parent:FindFirstChild(childName)
	if child ~= nil and child:IsA("BasePart") then
		return child
	end

	warn(`[AreaVisualService] {label} Part 를 찾지 못했습니다.`)
	return nil
end

local function applyPartZOffset(part: BasePart, zOffset: number)
	local baseZ = baseZByPart[part]
	if baseZ == nil then
		baseZ = part.Position.Z
		baseZByPart[part] = baseZ
	end

	local deltaZ = (baseZ + zOffset) - part.Position.Z
	if deltaZ == 0 then
		return
	end

	part.CFrame = part.CFrame + Vector3.new(0, 0, deltaZ)
end

local function applyBattlefieldDistance(gameplayCore: Instance, distance: number)
	local spawn = findBasePart(Workspace, "SpawnLocation", "Workspace.SpawnLocation")
	if spawn ~= nil then
		applyPartZOffset(spawn, distance)
	end

	local wall = gameplayCore:FindFirstChild(WALL_FOLDER_NAME)
	local blueWall = findBasePart(wall, "BlueBackPart", "Workspace.Map.GameplayCore.Wall.BlueBackPart")
	if blueWall ~= nil then
		applyPartZOffset(blueWall, distance)
	end
	local redWall = findBasePart(wall, "RedBackPart", "Workspace.Map.GameplayCore.Wall.RedBackPart")
	if redWall ~= nil then
		applyPartZOffset(redWall, -distance)
	end

	local blueFaction = gameplayCore:FindFirstChild("BlueFaction")
	local blueTower = findBasePart(blueFaction, MAIN_TOWER_NAME, "Workspace.Map.GameplayCore.BlueFaction.MainTower")
	if blueTower ~= nil then
		applyPartZOffset(blueTower, distance)
	end
	local blueSummon = findBasePart(blueFaction, "SummonPosition", "Workspace.Map.GameplayCore.BlueFaction.SummonPosition")
	if blueSummon ~= nil then
		applyPartZOffset(blueSummon, distance)
	end

	local redFaction = gameplayCore:FindFirstChild("RedFaction")
	local redTower = findBasePart(redFaction, MAIN_TOWER_NAME, "Workspace.Map.GameplayCore.RedFaction.MainTower")
	if redTower ~= nil then
		applyPartZOffset(redTower, -distance)
	end
	local redSummon = findBasePart(redFaction, "SummonPosition", "Workspace.Map.GameplayCore.RedFaction.SummonPosition")
	if redSummon ~= nil then
		applyPartZOffset(redSummon, -distance)
	end
end

local function orientationToCFrame(position: Vector3, orientationDegrees: Vector3): CFrame
	return CFrame.new(position)
		* CFrame.fromOrientation(
			math.rad(orientationDegrees.X),
			math.rad(orientationDegrees.Y),
			math.rad(orientationDegrees.Z)
		)
end

local function setTransparency(target: Instance, transparency: number): boolean
	if target:IsA("BasePart") then
		target.Transparency = transparency
		return true
	end

	local applied = false
	for _, descendant in target:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Transparency = transparency
			applied = true
		end
	end

	return applied
end

local function setFullyTransparent(target: Instance)
	setTransparency(target, 1)
end

local function paintColor(target: Instance, color: Color3): boolean
	if target:IsA("BasePart") then
		target.Color = color
		return true
	end

	local painted = false
	for _, descendant in target:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Color = color
			painted = true
		end
	end

	return painted
end

local function elementVisual(areaId: number, element: Enums.ElementType): VFXData.Element?
	local visual = VFXData.Element[element]
	if visual == nil then
		warn(`[AreaVisualService] Area {areaId} 속성 {element} 색을 ElementDataSheet 에서 찾지 못했습니다.`)
		return nil
	end

	return visual
end

local function lowerElementWalls(gameplayCore: Instance)
	local wall = gameplayCore:FindFirstChild(WALL_FOLDER_NAME)
	if wall == nil then
		warn(`[AreaVisualService] Workspace.Map.{GAMEPLAY_CORE_NAME}.{WALL_FOLDER_NAME} 폴더를 찾지 못했습니다.`)
		return
	end

	local lowered = false
	local function lower(part: BasePart)
		lowered = true
		local deltaY = ELEMENT_WALL_Y - part.Position.Y
		if deltaY == 0 then
			return
		end
		part.CFrame = part.CFrame + Vector3.new(0, deltaY, 0)
	end

	if wall:IsA("BasePart") then
		lower(wall)
	end
	for _, descendant in wall:GetDescendants() do
		if descendant:IsA("BasePart") then
			lower(descendant)
		end
	end

	if not lowered then
		warn(`[AreaVisualService] Workspace.Map.{GAMEPLAY_CORE_NAME}.{WALL_FOLDER_NAME} 에서 Part 를 찾지 못했습니다.`)
	end
end

-- 속성 던전만 Ground 를 숨기고, 지역 장식의 색과 재질을 시트 값으로 맞춥니다.
local function applyElementDungeonVisual(gameplayCore: Instance, areaRoot: Instance?, areaId: number, element: Enums.ElementType)
	lowerElementWalls(gameplayCore)

	local ground = gameplayCore:FindFirstChild(GROUND_PART_NAME)
	if ground == nil or not setTransparency(ground, ELEMENT_GROUND_TRANSPARENCY) then
		warn(`[AreaVisualService] Workspace.Map.{GAMEPLAY_CORE_NAME}.{GROUND_PART_NAME} 투명도를 적용하지 못했습니다.`)
	end

	if areaRoot == nil then
		return
	end

	local visual = elementVisual(areaId, element)
	local side = areaRoot:FindFirstChild(AREA_SIDE_NAME)
	if visual == nil or side == nil or not paintColor(side, visual.Color) then
		warn(`[AreaVisualService] AreaAssets.{areaRoot.Name}.{AREA_SIDE_NAME} 색을 적용하지 못했습니다.`)
	end

	local circle = areaRoot:FindFirstChild(AREA_CIRCLE_NAME)
	local paintedCircle = false
	if visual ~= nil and circle ~= nil then
		for _, descendant in circle:GetDescendants() do
			if descendant:IsA("MeshPart") then
				descendant.Color = visual.Color
				paintedCircle = true
			end
		end
	end
	if not paintedCircle then
		warn(`[AreaVisualService] AreaAssets.{areaRoot.Name}.{AREA_CIRCLE_NAME} 하위 MeshPart 색을 적용하지 못했습니다.`)
	end

	local probs = areaRoot:FindFirstChild(AREA_PROBS_NAME)
	if visual == nil or probs == nil then
		warn(`[AreaVisualService] AreaAssets.{areaRoot.Name}.{AREA_PROBS_NAME} 색을 적용하지 못했습니다.`)
		return
	end

	local paintedMesh = false
	for _, descendant in probs:GetDescendants() do
		if not descendant:IsA("BasePart") then
			continue
		end
		if not descendant:IsA("MeshPart") and descendant.Name ~= "Mesh" then
			continue
		end
		local model = descendant:FindFirstAncestorOfClass("Model")
		if model == nil or not model:IsDescendantOf(probs) then
			continue
		end
		descendant.Material = Enum.Material.ForceField
		descendant.Color = visual.Color
		paintedMesh = true
	end
	if not paintedMesh then
		warn(`[AreaVisualService] AreaAssets.{areaRoot.Name}.{AREA_PROBS_NAME} 에서 Model 하위 Mesh 를 찾지 못했습니다.`)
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

local function getTowerFolder(areaFolder: Folder, areaId: number): Folder?
	local name = `{AREA_FOLDER_PREFIX}{areaId}{TOWER_FOLDER_SUFFIX}`
	local folder = areaFolder:FindFirstChild(name)
	if folder ~= nil and folder:IsA("Folder") then
		return folder
	end

	warn(`[AreaVisualService] ServerStorage.{AREA_ASSETS_ROOT_NAME}.{areaFolder.Name}.{name} 폴더가 없습니다.`)
	return nil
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

function AreaVisualService.apply(areaId: number): boolean
	applyAreaLighting(areaId)

	local area = AreaData.getArea(areaId)
	local backgroundImage = if area ~= nil then area.Background else ""
	local assetAreaId = AreaData.getAssetAreaId(areaId)
	if assetAreaId < 1 then
		warn(`[AreaVisualService] Area {areaId} 의 에셋 지역 Id({assetAreaId}) 가 올바르지 않습니다.`)
		return false
	end

	local map = Workspace:FindFirstChild(MAP_NAME)
	if map == nil then
		warn("[AreaVisualService] Workspace.Map 이 없어 지역 비주얼을 배치하지 않습니다.")
		return false
	end
	local gameplayCore = map:FindFirstChild(GAMEPLAY_CORE_NAME)
	if gameplayCore == nil then
		warn(`[AreaVisualService] Workspace.Map.{GAMEPLAY_CORE_NAME} 을 찾지 못했습니다.`)
		return false
	end
	applyBattlefieldDistance(gameplayCore, getAreaDistance(areaId))
	applyGroundTheme(gameplayCore, areaId)
	local elementType = if area ~= nil and area.AreaType == Enums.AreaType.Element then area.Element else nil
	if elementType ~= nil then
		applyElementDungeonVisual(gameplayCore, nil, areaId, elementType)
	end
	local mapAreaName = `{AREA_FOLDER_PREFIX}{assetAreaId}`
	local appliedBackground = applyBackgroundImage(map:FindFirstChild(mapAreaName), backgroundImage)
	local mapOrigin = gameplayCore:FindFirstChild(MAP_ORIGIN_NAME)
	if mapOrigin == nil or not mapOrigin:IsA("BasePart") then
		warn(`[AreaVisualService] Workspace.Map.{GAMEPLAY_CORE_NAME}.{MAP_ORIGIN_NAME} Part 를 찾지 못했습니다.`)
		return false
	end

	local areaFolder = getAssetFolder(mapAreaName)
	if areaFolder == nil then
		return false
	end
	local towerFolder = getTowerFolder(areaFolder, assetAreaId)
	if towerFolder == nil then
		return false
	end
	local foundTemplate = towerFolder:FindFirstChild(TOWER_MODEL_NAME)
	if foundTemplate == nil or not foundTemplate:IsA("Model") then
		warn(`[AreaVisualService] {towerFolder:GetFullName()}.{TOWER_MODEL_NAME} Model 을 찾지 못했습니다.`)
		return false
	end
	local towerTemplate = foundTemplate

	AreaVisualService.clear()
	local parent = getOrCreatePlacedFolder(map)
	local areaClone = areaFolder:Clone()
	areaClone.Name = mapAreaName
	areaClone.Parent = parent
	if applyBackgroundImage(areaClone, backgroundImage) then
		appliedBackground = true
	end
	if backgroundImage ~= "" and not appliedBackground then
		warn(
			`[AreaVisualService] Workspace.Map.{mapAreaName}.{BACKGROUND_PART_NAME}.{SURFACE_GUI_NAME}.{BACKGROUND_IMAGE_NAME} 을 찾지 못했습니다.`
		)
	end
	-- Area{N}Tower 는 진영 마커에 따로 복제합니다. 지역 배치에 포함되면 원점에 한 번 더 놓입니다.
	if towerFolder ~= nil then
		local clonedTowerFolder = areaClone:FindFirstChild(towerFolder.Name)
		if clonedTowerFolder ~= nil then
			clonedTowerFolder:Destroy()
		end
	end
	-- Area{N} 는 Folder 이므로 자체적으로 PivotTo 할 수 없습니다. 최상위 구슬젝트들의
	-- 에셋 원점 기준 변환을 MapOrigin 에 합성해, 폴더 전체를 한 덩어리처럼 배치합니다.
	placeFolderContentsAtOrigin(areaClone, mapOrigin.CFrame)

	if towerTemplate ~= nil then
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
	end

	if elementType ~= nil then
		applyElementDungeonVisual(gameplayCore, areaClone, areaId, elementType)
	end

	print(`[AreaVisualService] Area {areaId} 비주얼 배치 완료. (AreaAssets.{mapAreaName})`)
	return true
end

return AreaVisualService
