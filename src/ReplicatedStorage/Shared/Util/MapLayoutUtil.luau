--!strict
--[[
	MapLayoutUtil
	역할: Workspace.Map 의 Phase1~3 폴더 구조를 조회합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))

export type MapPhase = number

local MapLayoutUtil = {}

MapLayoutUtil.MAP_NAME = "Map"
MapLayoutUtil.PHASE_COUNT = 3
MapLayoutUtil.PHASE_FOLDER_NAMES = { "Phase1", "Phase2", "Phase3" }
MapLayoutUtil.SUMMON_POSITION_NAMES = {
	Enums.SummonPositionType.RedPosition,
	Enums.SummonPositionType.BluePosition,
}

local VISUAL_FOLDER_NAME = "Visual"
local GROUND_FOLDER_NAME = "Ground"
local GROUND_PART_NAME = "Ground"
local ENVIRONMENT_FOLDER_NAME = "Environment"
local BRIDGE_PART_NAME = "Bridge"
local SIDE_FOLDER_NAME = "Side"
local SUMMON_FOLDER_NAME = "SummonPosition"
local PHASE_START_NAME = "PhaseStart"
local FWALL_C_NAME = "FWall_C"
local MATCH_STATE_NAME = "MatchState"

local FACTION_FOLDER_NAMES: { [Enums.TeamType]: string } = {
	Blue = "BlueFaction",
	Red = "RedFaction",
}

function MapLayoutUtil.getMap(): Instance?
	return Workspace:FindFirstChild(MapLayoutUtil.MAP_NAME)
end

function MapLayoutUtil.isValidPhase(phase: number): boolean
	return phase == math.floor(phase) and phase >= 1 and phase <= MapLayoutUtil.PHASE_COUNT
end

function MapLayoutUtil.getPhaseFolderName(phase: number): string?
	if not MapLayoutUtil.isValidPhase(phase) then
		return nil
	end
	return MapLayoutUtil.PHASE_FOLDER_NAMES[phase]
end

function MapLayoutUtil.getPhaseFolder(phase: number, map: Instance?): Instance?
	local folderName = MapLayoutUtil.getPhaseFolderName(phase)
	if folderName == nil then
		return nil
	end

	local targetMap = map or MapLayoutUtil.getMap()
	if targetMap == nil then
		return nil
	end

	return targetMap:FindFirstChild(folderName)
end

function MapLayoutUtil.getPhaseFolders(map: Instance?): { Instance }
	local targetMap = map or MapLayoutUtil.getMap()
	local result: { Instance } = {}
	if targetMap == nil then
		return result
	end

	for phase = 1, MapLayoutUtil.PHASE_COUNT do
		local folder = MapLayoutUtil.getPhaseFolder(phase, targetMap)
		if folder ~= nil then
			table.insert(result, folder)
		end
	end

	return result
end

function MapLayoutUtil.getVisualFolder(map: Instance?): Instance?
	local targetMap = map or MapLayoutUtil.getMap()
	if targetMap == nil then
		return nil
	end
	return targetMap:FindFirstChild(VISUAL_FOLDER_NAME)
end

function MapLayoutUtil.getVisualPhaseFolder(phase: number, map: Instance?): Instance?
	local visual = MapLayoutUtil.getVisualFolder(map)
	local folderName = MapLayoutUtil.getPhaseFolderName(phase)
	if visual == nil or folderName == nil then
		return nil
	end
	return visual:FindFirstChild(folderName)
end

local function getFactionFolder(phase: number, teamType: Enums.TeamType, map: Instance?): Instance?
	local phaseFolder = MapLayoutUtil.getPhaseFolder(phase, map)
	if phaseFolder == nil then
		return nil
	end
	return phaseFolder:FindFirstChild(FACTION_FOLDER_NAMES[teamType])
end

function MapLayoutUtil.getTower(phase: number, teamType: Enums.TeamType, map: Instance?): Instance?
	local faction = getFactionFolder(phase, teamType, map)
	if faction == nil then
		return nil
	end
	return faction:FindFirstChild(Enums.BaseTowerType.MainTower)
end

function MapLayoutUtil.getTowerPosition(phase: number, teamType: Enums.TeamType, map: Instance?): Vector3?
	local tower = MapLayoutUtil.getTower(phase, teamType, map)
	if tower == nil then
		return nil
	end
	if tower:IsA("BasePart") then
		return tower.Position
	end
	if tower:IsA("Model") then
		return tower:GetPivot().Position
	end
	return nil
end

function MapLayoutUtil.getSummonFolder(phase: number, map: Instance?): Instance?
	local phaseFolder = MapLayoutUtil.getPhaseFolder(phase, map)
	if phaseFolder == nil then
		return nil
	end
	return phaseFolder:FindFirstChild(SUMMON_FOLDER_NAME)
end

function MapLayoutUtil.getSummonPositionName(teamType: Enums.TeamType): Enums.SummonPositionType
	if teamType == Enums.TeamType.Red then
		return Enums.SummonPositionType.RedPosition
	end
	return Enums.SummonPositionType.BluePosition
end

function MapLayoutUtil.getSummonPositionPart(
	phase: number,
	summonPositionType: Enums.SummonPositionType,
	map: Instance?
): BasePart?
	local folder = MapLayoutUtil.getSummonFolder(phase, map)
	if folder == nil then
		return nil
	end
	local part = folder:FindFirstChild(summonPositionType)
	if part ~= nil and part:IsA("BasePart") then
		return part
	end
	return nil
end

function MapLayoutUtil.getTeamSummonPositionPart(
	phase: number,
	teamType: Enums.TeamType,
	map: Instance?
): BasePart?
	return MapLayoutUtil.getSummonPositionPart(phase, MapLayoutUtil.getSummonPositionName(teamType), map)
end

function MapLayoutUtil.getGroundPart(phase: number, map: Instance?): BasePart?
	local phaseFolder = MapLayoutUtil.getPhaseFolder(phase, map)
	if phaseFolder == nil then
		return nil
	end
	local folder = phaseFolder:FindFirstChild(GROUND_FOLDER_NAME)
	if folder == nil then
		return nil
	end
	local part = folder:FindFirstChild(GROUND_PART_NAME)
	if part ~= nil and part:IsA("BasePart") then
		return part
	end
	return nil
end

function MapLayoutUtil.collectGroundParts(map: Instance?, phases: { number }?): { BasePart }
	local result: { BasePart } = {}
	local targetPhases = phases
	if targetPhases == nil then
		targetPhases = { 1, 2, 3 }
	end
	for _, phase in targetPhases do
		local part = MapLayoutUtil.getGroundPart(phase, map)
		if part ~= nil then
			table.insert(result, part)
		end
	end
	return result
end

function MapLayoutUtil.collectBridgeParts(map: Instance?): { BasePart }
	local result: { BasePart } = {}
	for _, phaseFolder in MapLayoutUtil.getPhaseFolders(map) do
		local environment = phaseFolder:FindFirstChild(ENVIRONMENT_FOLDER_NAME)
		if environment == nil then
			continue
		end
		local bridge = environment:FindFirstChild(BRIDGE_PART_NAME)
		if bridge ~= nil and bridge:IsA("BasePart") then
			table.insert(result, bridge)
		end
	end
	return result
end

function MapLayoutUtil.collectSideParts(map: Instance?): { BasePart }
	local result: { BasePart } = {}
	for _, phaseFolder in MapLayoutUtil.getPhaseFolders(map) do
		local side = phaseFolder:FindFirstChild(SIDE_FOLDER_NAME)
		if side == nil then
			continue
		end
		for _, descendant in side:GetDescendants() do
			if descendant:IsA("BasePart") then
				table.insert(result, descendant)
			end
		end
	end
	return result
end

function MapLayoutUtil.getPhaseStartPart(phase: number, map: Instance?): BasePart?
	local phaseFolder = MapLayoutUtil.getPhaseFolder(phase, map)
	if phaseFolder == nil then
		return nil
	end
	local environment = phaseFolder:FindFirstChild(ENVIRONMENT_FOLDER_NAME)
	if environment == nil then
		return nil
	end
	local part = environment:FindFirstChild(PHASE_START_NAME)
	if part ~= nil and part:IsA("BasePart") then
		return part
	end
	return nil
end

function MapLayoutUtil.getPhaseStartValue(phaseStart: Instance): number?
	local valueObject = phaseStart:FindFirstChild("Value")
	if valueObject ~= nil and valueObject:IsA("IntValue") then
		return valueObject.Value
	end
	return nil
end

function MapLayoutUtil.getFrontCenterWall(phase: number, map: Instance?): BasePart?
	local phaseFolder = MapLayoutUtil.getPhaseFolder(phase, map)
	if phaseFolder == nil then
		return nil
	end
	local side = phaseFolder:FindFirstChild(SIDE_FOLDER_NAME)
	if side == nil then
		return nil
	end
	local wall = side:FindFirstChild(FWALL_C_NAME)
	if wall ~= nil and wall:IsA("BasePart") then
		return wall
	end
	return nil
end

function MapLayoutUtil.getMatchState(): Folder?
	local existing = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	return nil
end

function MapLayoutUtil.getStartedPhases(): { number }
	local matchState = MapLayoutUtil.getMatchState()
	local result: { number } = {}
	if matchState == nil then
		return result
	end

	local raw = matchState:GetAttribute("StartedMapPhases")
	if typeof(raw) ~= "string" or raw == "" then
		return result
	end

	for token in string.gmatch(raw, "[^,%s]+") do
		local phase = tonumber(token)
		if phase ~= nil and MapLayoutUtil.isValidPhase(phase) then
			table.insert(result, math.floor(phase))
		end
	end

	return result
end

function MapLayoutUtil.getCurrentMapPhase(): number
	local matchState = MapLayoutUtil.getMatchState()
	if matchState == nil then
		return 0
	end
	local phase = matchState:GetAttribute("CurrentMapPhase")
	if typeof(phase) == "number" and MapLayoutUtil.isValidPhase(phase) then
		return math.floor(phase)
	end
	return 0
end

function MapLayoutUtil.isMapPhaseActive(): boolean
	local matchState = MapLayoutUtil.getMatchState()
	if matchState == nil then
		return false
	end
	return matchState:GetAttribute("IsMapPhaseActive") == true
end

function MapLayoutUtil.getCameraLockPhase(): number?
	if not MapLayoutUtil.isMapPhaseActive() then
		return nil
	end

	local phase = MapLayoutUtil.getCurrentMapPhase()
	if not MapLayoutUtil.isValidPhase(phase) then
		return nil
	end

	return phase
end

function MapLayoutUtil.getPlacementPhases(): { number }
	local started = MapLayoutUtil.getStartedPhases()
	if #started > 0 then
		return started
	end
	return { 1 }
end

return MapLayoutUtil
