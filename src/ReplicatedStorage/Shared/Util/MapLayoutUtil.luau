--!strict
--[[
	MapLayoutUtil
	역할: Workspace.Map.GameplayCore 단일 전장 구조를 조회합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))

export type MapPhase = number

local MapLayoutUtil = {}

MapLayoutUtil.MAP_NAME = "Map"
MapLayoutUtil.GAMEPLAY_CORE_NAME = "GameplayCore"
-- 이전 호출부와의 호환을 위한 단일 맵 슬롯입니다. 실제 Phase 전환은 없습니다.
MapLayoutUtil.PHASE_COUNT = 1
MapLayoutUtil.PHASE_FOLDER_NAMES = { "GameplayCore" }
MapLayoutUtil.SUMMON_POSITION_NAMES = {
	"SummonPosition",
}

local GROUND_PART_NAME = "Ground"
local MATCH_STATE_NAME = "MatchState"
local RAID_FOLDER_NAME = "Raid"
local RAID_BOSS_POSITION_NAME = "BossPosition"
local RAID_USER_PREFIX = "User"
local RAID_SUMMON_POSITION_NAME = "SummonPosition"

local FACTION_FOLDER_NAMES: { [Enums.TeamType]: string } = {
	Blue = "BlueFaction",
	Red = "RedFaction",
}

function MapLayoutUtil.getMap(): Instance?
	return Workspace:FindFirstChild(MapLayoutUtil.MAP_NAME)
end

function MapLayoutUtil.isValidPhase(phase: number): boolean
	return phase == 1
end

function MapLayoutUtil.getPhaseFolderName(phase: number): string?
	if not MapLayoutUtil.isValidPhase(phase) then
		return nil
	end
	return MapLayoutUtil.PHASE_FOLDER_NAMES[phase]
end

function MapLayoutUtil.getPhaseFolder(phase: number, map: Instance?): Instance?
	if not MapLayoutUtil.isValidPhase(phase) then
		return nil
	end

	local targetMap = map or MapLayoutUtil.getMap()
	if targetMap == nil then
		return nil
	end

	return targetMap:FindFirstChild(MapLayoutUtil.GAMEPLAY_CORE_NAME)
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

function MapLayoutUtil.isRaidMatch(): boolean
	local state = MapLayoutUtil.getMatchState()
	if state == nil then
		return false
	end
	local areaId = state:GetAttribute("AreaId")
	if typeof(areaId) ~= "number" then
		return false
	end
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Raid
end

function MapLayoutUtil.getRaidFolder(map: Instance?): Instance?
	local gameplayCore = MapLayoutUtil.getPhaseFolder(1, map)
	if gameplayCore == nil then
		return nil
	end
	return gameplayCore:FindFirstChild(RAID_FOLDER_NAME)
end

function MapLayoutUtil.getRaidBossPart(map: Instance?): BasePart?
	local raid = MapLayoutUtil.getRaidFolder(map)
	if raid == nil then
		return nil
	end
	local part = raid:FindFirstChild(RAID_BOSS_POSITION_NAME)
	if part ~= nil and part:IsA("BasePart") then
		return part
	end
	return nil
end

function MapLayoutUtil.getRaidUserFolder(slot: number, map: Instance?): Instance?
	local raid = MapLayoutUtil.getRaidFolder(map)
	if raid == nil then
		return nil
	end
	return raid:FindFirstChild(`{RAID_USER_PREFIX}{slot}`)
end

function MapLayoutUtil.getRaidUserTower(slot: number, map: Instance?): BasePart?
	local folder = MapLayoutUtil.getRaidUserFolder(slot, map)
	if folder == nil then
		return nil
	end
	local part = folder:FindFirstChild(Enums.BaseTowerType.MainTower)
	if part ~= nil and part:IsA("BasePart") then
		return part
	end
	return nil
end

function MapLayoutUtil.getRaidUserSummon(slot: number, map: Instance?): BasePart?
	local folder = MapLayoutUtil.getRaidUserFolder(slot, map)
	if folder == nil then
		return nil
	end
	local part = folder:FindFirstChild(RAID_SUMMON_POSITION_NAME)
	if part ~= nil and part:IsA("BasePart") then
		return part
	end
	return nil
end

function MapLayoutUtil.getSummonPositionPart(
	phase: number,
	teamType: Enums.TeamType,
	map: Instance?
): BasePart?
	if teamType == Enums.TeamType.Blue and MapLayoutUtil.isRaidMatch() then
		local raidSummon = MapLayoutUtil.getRaidUserSummon(IngameConstants.Raid.ActiveSlot, map)
		if raidSummon ~= nil then
			return raidSummon
		end
	end

	local faction = getFactionFolder(phase, teamType, map)
	if faction == nil then
		return nil
	end
	local part = faction:FindFirstChild("SummonPosition")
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
	return MapLayoutUtil.getSummonPositionPart(phase, teamType, map)
end

function MapLayoutUtil.getGroundPart(phase: number, map: Instance?): BasePart?
	local gameplayCore = MapLayoutUtil.getPhaseFolder(phase, map)
	if gameplayCore == nil then
		return nil
	end
	local part = gameplayCore:FindFirstChild(GROUND_PART_NAME)
	if part ~= nil and part:IsA("BasePart") then
		return part
	end
	return nil
end

function MapLayoutUtil.collectGroundParts(map: Instance?, phases: { number }?): { BasePart }
	local result: { BasePart } = {}
	local targetPhases: { number } = if phases ~= nil then phases else { 1 }
	for _, phase in targetPhases do
		local part = MapLayoutUtil.getGroundPart(phase, map)
		if part ~= nil then
			table.insert(result, part)
		end
	end
	return result
end

function MapLayoutUtil.collectBridgeParts(map: Instance?): { BasePart }
	return {}
end

function MapLayoutUtil.collectSideParts(map: Instance?): { BasePart }
	return {}
end

function MapLayoutUtil.getMatchState(): Folder?
	local existing = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	return nil
end

function MapLayoutUtil.getStartedPhases(): { number }
	return { 1 }
end

function MapLayoutUtil.getCurrentMapPhase(): number
	local matchState = MapLayoutUtil.getMatchState()
	if matchState == nil then
		return 0
	end
	return if matchState:GetAttribute("IsMapPhaseActive") == true then 1 else 0
end

function MapLayoutUtil.isMapPhaseActive(): boolean
	local matchState = MapLayoutUtil.getMatchState()
	if matchState == nil then
		return false
	end
	return matchState:GetAttribute("IsMapPhaseActive") == true
end

function MapLayoutUtil.getCameraLockPhase(): number?
	return if MapLayoutUtil.isMapPhaseActive() then 1 else nil
end

function MapLayoutUtil.getPlacementPhases(): { number }
	local started = MapLayoutUtil.getStartedPhases()
	if #started > 0 then
		return started
	end
	return { 1 }
end

return MapLayoutUtil
