--!strict
--[[
	InGameService
	역할: 7분 이내로 진행되는 인게임 전체 흐름을 통제합니다.
	      7분 타이머는 Phase1 시작 시점부터 감소합니다.

	흐름:
	  1. init(areaId, step?)로 초기화. AreaSummonData에서 해당 스테이지의 소환 목록을 읽습니다.
	  2. MainTower 는 Phase1~3 에 즉시 배치합니다.
	  3. Blue 플레이어(1~4명)가 모두 해당 PhaseStart 에 참가하면 Phase 가 1회 시작되고,
	     SummonSec 이후 Red 유닛이 현재 Phase 의 SummonPosition.RedPosition 에 배치됩니다.
	  4. Red 유닛은 Orientation.Y = 180 (Blue 방향), Blue 유닛은 Orientation.Y = 0 (Red 방향).

	승패 규칙:
	  - 현재 Phase 의 Blue MainTower 가 파괴되거나 7분 타이머가 소진되면 Blue 패배
	  - Phase3 Red MainTower 를 파괴하면 Blue 승리
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local DeckDataUtil = require(Util:WaitForChild("DeckDataUtil"))
local PlacementGeometryUtil = require(Util:WaitForChild("PlacementGeometryUtil"))
local MapLayoutUtil = require(Util:WaitForChild("MapLayoutUtil"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local Enums = require(Shared:WaitForChild("Enums"))
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
type TeamType = Enums.TeamType
type BaseTowerType = Enums.BaseTowerType
type MatchPhase = Enums.MatchPhase
local AreaSummonData = require(Data:WaitForChild("AreaSummonData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local AreaData = require(Data:WaitForChild("AreaData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))
local StatUtil = require(Util:WaitForChild("StatUtil"))

local Managers = ServerScriptService:WaitForChild("Managers")
local DeckManager = require(Managers:WaitForChild("DeckManager"))
local Services = ServerScriptService:WaitForChild("Services")
local CostManager = require(Managers:WaitForChild("CostManager"))
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local CombatService = require(Services:WaitForChild("CombatService"))
local MovementService = require(Services:WaitForChild("MovementService"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local DailyRewardService = require(Services:WaitForChild("DailyRewardService"))
local AreaRewardService = require(Services:WaitForChild("AreaRewardService"))
local StageClearGoldService = require(Services:WaitForChild("StageClearGoldService"))
local UnitModelService = require(Services:WaitForChild("UnitModelService"))
local AreaVisualService = require(Services:WaitForChild("AreaVisualService"))

export type TowerRecord = {
	UnitId: number,
	TeamType: TeamType,
	BaseTowerType: BaseTowerType,
	TowerObject: Instance,
	Phase: number,
}

export type MatchResult = {
	Winner: TeamType?,
	Reason: string,
}

local InGameService = {}

-- UnitDataSheet에 타워 유닛 정보가 없을 때 사용할 기본 HP
local DEFAULT_TOWER_HP = 1000
local STATUS_LOG_INTERVAL_SECONDS = 10
local MAP_READY_POLL_INTERVAL = 0.1
local CAMERA_RESET_SECONDS = 0.5
-- 타워 유닛이 서는 바닥 Y (월드 좌표). HRP Y = TOWER_STAND_SURFACE_Y + pivotToBottomOffset
local TOWER_STAND_SURFACE_Y = 5

local MAP_LOAD_FACTION_FOLDERS = { "RedFaction", "BlueFaction" }
local MATCH_STATE_NAME = "MatchState"
local MATCH_EARNED_STARS_ATTRIBUTE = "MatchEarnedStars"
local ANIM_PRELOAD_READY_REMOTE_NAME = "AnimationPreloadReady"
local ANIM_PRELOAD_READY_ATTRIBUTE = "AnimPreloadReady"
local animationPreloadReadyPlayers: { [Player]: boolean } = {}
local isAnimPreloadListenerRegistered = false

local function ensureMatchState(): Folder
	local existing = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = MATCH_STATE_NAME
	folder:SetAttribute("AreaId", 0)
	folder:SetAttribute("IsMatchActive", false)
	folder:SetAttribute("MatchEndUnix", 0)
	folder:SetAttribute("MatchStartUnix", 0)
	folder:SetAttribute("MatchPrepStartUnix", 0)
	folder:SetAttribute("Winner", "")
	folder:SetAttribute("MatchResultPhase", "")
	folder:SetAttribute("MatchPhase", "")
	folder:SetAttribute("CurrentMapPhase", 0)
	folder:SetAttribute("StartedMapPhases", "")
	folder:SetAttribute("IsMapPhaseActive", false)
	folder:SetAttribute("EnergyRegenActive", false)
	folder:SetAttribute("EnergyGetSec", 1)
	folder:SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, false)
	folder.Parent = ReplicatedStorage

	return folder
end

local function ensureAnimPreloadReadyRemote(): RemoteEvent
	local folder = ensureMatchState()
	local existing = folder:FindFirstChild(ANIM_PRELOAD_READY_REMOTE_NAME)
	if existing ~= nil then
		assert(existing:IsA("RemoteEvent"), `{ANIM_PRELOAD_READY_REMOTE_NAME} must be a RemoteEvent`)
		return existing
	end

	local remote = Instance.new("RemoteEvent")
	remote.Name = ANIM_PRELOAD_READY_REMOTE_NAME
	remote.Parent = folder
	return remote
end

local function registerAnimPreloadListener()
	if isAnimPreloadListenerRegistered then
		return
	end
	isAnimPreloadListenerRegistered = true

	ensureAnimPreloadReadyRemote().OnServerEvent:Connect(function(player: Player)
		animationPreloadReadyPlayers[player] = true
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		animationPreloadReadyPlayers[player] = nil
	end)
end

local function areAllPlayersAnimationPreloadReady(): boolean
	local players = Players:GetPlayers()
	if #players == 0 then
		return false
	end

	for _, player in players do
		if animationPreloadReadyPlayers[player] ~= true then
			return false
		end
	end

	return true
end

local function waitForAnimationPreloadReady()
	registerAnimPreloadListener()
	ensureAnimPreloadReadyRemote()

	local timeout = Constants.Match.AnimPreloadTimeoutSeconds
	local deadline = os.clock() + timeout
	while os.clock() < deadline do
		if areAllPlayersAnimationPreloadReady() then
			break
		end
		task.wait()
	end

	ensureMatchState():SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, true)
end

local function publishMatchState(areaId: number, isActive: boolean, remainingSeconds: number?)
	local folder = ensureMatchState()
	folder:SetAttribute("AreaId", areaId)
	folder:SetAttribute("IsMatchActive", isActive)
	if not isActive then
		folder:SetAttribute("MatchStartUnix", 0)
		folder:SetAttribute("MatchEndUnix", 0)
		return
	end

	if remainingSeconds == nil then
		return
	end

	local nowUnix = TimeUtil.getCurrentUnixTime()
	folder:SetAttribute("MatchStartUnix", nowUnix)
	folder:SetAttribute("MatchEndUnix", nowUnix + math.max(0, remainingSeconds))
end

local FACTION_FOLDER_NAMES: { [TeamType]: string } = {
	Blue = "BlueFaction",
	Red = "RedFaction",
}

InGameService.IsMatchActive = false
InGameService.CurrentAreaId = 0
InGameService.CurrentStage = 0
InGameService.MatchResult = nil :: MatchResult?

local towerRecords: { [number]: TowerRecord } = {}
local matchStartClock = 0
local isMatchTimerStarted = false
local matchTimerThread: thread? = nil
local prepCountdownThread: thread? = nil
local statusLogThread: thread? = nil
local scheduledThreads: { thread } = {}
local isCallbackRegistered = false
local currentAreaStageEntry: AreaStageData.AreaStageEntry? = nil
local currentMapPhase = 0
local startedPhases: { [number]: boolean } = {}
local isMapPhaseActive = false
local delayedSummonEntries: { { Entry: AreaSummonData.AreaSummonEntry, Index: number } } = {}
local phaseStartConnections: { RBXScriptConnection } = {}
local phaseJoinPlayers: { [number]: { [Player]: boolean } } = {}
local isPhaseJoinListenerRegistered = false
local phaseSummonThreads: { [number]: { thread } } = {}
local unitSpawnPhases: { [number]: number } = {}

local dispatchAreaSummon: (
	number,
	AreaSummonData.AreaSummonEntry,
	number,
	boolean?,
	number?
) -> ()

local function safeCancelThread(thread: thread?)
	if thread == nil then
		return
	end

	if coroutine.running() == thread then
		return
	end

	pcall(task.cancel, thread)
end

local function isTowerObject(instance: Instance?): boolean
	return instance ~= nil and (instance:IsA("BasePart") or instance:IsA("Model"))
end

local function getMapLoadTimeout(): number
	return Constants.Match.MapLoadTimeoutSeconds
end

local function getTowerObject(teamType: TeamType, phase: number, shouldWait: boolean?): Instance?
	local map = Workspace:FindFirstChild("Map")
	if map == nil then
		if shouldWait then
			map = Workspace:WaitForChild("Map", getMapLoadTimeout())
		end
		if map == nil then
			warn("[InGameService] Workspace.Map not found.")
			return nil
		end
	end

	local phaseName = MapLayoutUtil.getPhaseFolderName(phase)
	if phaseName == nil then
		warn(`[InGameService] Invalid map phase '{phase}'.`)
		return nil
	end

	local phaseFolder = map:FindFirstChild(phaseName)
	if phaseFolder == nil and shouldWait then
		phaseFolder = map:WaitForChild(phaseName, getMapLoadTimeout())
	end
	if phaseFolder == nil then
		warn(`[InGameService] Workspace.Map.{phaseName} not found.`)
		return nil
	end

	local factionName = FACTION_FOLDER_NAMES[teamType]
	local factionFolder = phaseFolder:FindFirstChild(factionName)
	if factionFolder == nil and shouldWait then
		factionFolder = phaseFolder:WaitForChild(factionName, getMapLoadTimeout())
	end
	if factionFolder == nil then
		warn(`[InGameService] Workspace.Map.{phaseName}.{factionName} not found.`)
		return nil
	end

	local towerObject = factionFolder:FindFirstChild(Enums.BaseTowerType.MainTower)
	if towerObject == nil and shouldWait then
		towerObject = factionFolder:WaitForChild(Enums.BaseTowerType.MainTower, getMapLoadTimeout())
	end
	if not isTowerObject(towerObject) then
		warn(`[InGameService] Tower object 'MainTower' not found under {factionFolder:GetFullName()}.`)
		return nil
	end

	return towerObject
end

local function getSummonPositionPart(
	phase: number,
	teamType: TeamType,
	shouldWait: boolean?
): BasePart?
	local map = Workspace:FindFirstChild("Map")
	if map == nil then
		if shouldWait then
			map = Workspace:WaitForChild("Map", getMapLoadTimeout())
		end
		if map == nil then
			warn("[InGameService] Workspace.Map not found.")
			return nil
		end
	end

	local phaseName = MapLayoutUtil.getPhaseFolderName(phase)
	if phaseName == nil then
		return nil
	end

	local phaseFolder = map:FindFirstChild(phaseName)
	if phaseFolder == nil and shouldWait then
		phaseFolder = map:WaitForChild(phaseName, getMapLoadTimeout())
	end
	if phaseFolder == nil then
		warn(`[InGameService] Workspace.Map.{phaseName} not found.`)
		return nil
	end

	local summonFolder = phaseFolder:FindFirstChild("SummonPosition")
	if summonFolder == nil and shouldWait then
		summonFolder = phaseFolder:WaitForChild("SummonPosition", getMapLoadTimeout())
	end
	if summonFolder == nil then
		warn(`[InGameService] Workspace.Map.{phaseName}.SummonPosition not found.`)
		return nil
	end

	local summonName = MapLayoutUtil.getSummonPositionName(teamType)
	local summonPart = summonFolder:FindFirstChild(summonName)
	if summonPart == nil and shouldWait then
		summonPart = summonFolder:WaitForChild(summonName, getMapLoadTimeout())
	end
	if summonPart == nil or not summonPart:IsA("BasePart") then
		warn(
			`[InGameService] Summon position part '{summonName}' not found under {summonFolder:GetFullName()}.`
		)
		return nil
	end

	return summonPart
end

local function isPhaseMapReady(phaseFolder: Instance): boolean
	for _, factionName in MAP_LOAD_FACTION_FOLDERS do
		local factionFolder = phaseFolder:FindFirstChild(factionName)
		if factionFolder == nil then
			return false
		end
		if not isTowerObject(factionFolder:FindFirstChild(Enums.BaseTowerType.MainTower)) then
			return false
		end
	end

	local summonFolder = phaseFolder:FindFirstChild("SummonPosition")
	if summonFolder == nil then
		return false
	end

	for _, summonName in MapLayoutUtil.SUMMON_POSITION_NAMES do
		local summonPart = summonFolder:FindFirstChild(summonName)
		if summonPart == nil or not summonPart:IsA("BasePart") then
			return false
		end
	end

	return true
end

local function isInitialMapReady(map: Instance): boolean
	for phase = 1, MapLayoutUtil.PHASE_COUNT do
		local phaseName = MapLayoutUtil.getPhaseFolderName(phase)
		if phaseName == nil then
			return false
		end
		local phaseFolder = map:FindFirstChild(phaseName)
		if phaseFolder == nil or not isPhaseMapReady(phaseFolder) then
			return false
		end
	end

	return true
end

local function waitForInitialMap(): boolean
	local timeout = getMapLoadTimeout()
	local deadline = os.clock() + timeout
	local map: Instance? = nil

	while os.clock() < deadline do
		map = Workspace:FindFirstChild("Map")
		if map ~= nil and isInitialMapReady(map) then
			break
		end
		task.wait(MAP_READY_POLL_INTERVAL)
	end

	if map == nil or not isInitialMapReady(map) then
		warn(
			`[InGameService] Workspace.Map not ready within {timeout}s. `
				.. "Place 파일에 Map/Phase1~3/RedFaction/BlueFaction/MainTower/SummonPosition.RedPosition·BluePosition 등이 있는지 확인하세요."
		)
		return false
	end

	MovementService.bindWalkEnvironment(false)
	PlacementGeometryUtil.invalidateCaches()

	return true
end

local function getActiveMapPhase(): number
	if MapLayoutUtil.isValidPhase(currentMapPhase) then
		return currentMapPhase
	end
	return 1
end

local function publishMapPhaseState()
	local startedList: { string } = {}
	for phase = 1, MapLayoutUtil.PHASE_COUNT do
		if startedPhases[phase] then
			table.insert(startedList, tostring(phase))
		end
	end

	local matchState = ensureMatchState()
	matchState:SetAttribute("CurrentMapPhase", currentMapPhase)
	matchState:SetAttribute("StartedMapPhases", table.concat(startedList, ","))
	matchState:SetAttribute("IsMapPhaseActive", isMapPhaseActive)
	PlacementGeometryUtil.invalidateCaches()
end

local function getPhaseJoinPlayers(): { Player }
	local result: { Player } = {}
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("TeamType") == Enums.TeamType.Blue then
			table.insert(result, player)
		end
	end
	if #result > 0 then
		return result
	end
	return Players:GetPlayers()
end

local function clearPhaseJoinPlayers(phase: number?)
	if phase ~= nil then
		phaseJoinPlayers[phase] = nil
		return
	end
	table.clear(phaseJoinPlayers)
end

local function countJoinedPlayers(phase: number, players: { Player }): number
	local joined = phaseJoinPlayers[phase]
	if joined == nil then
		return 0
	end

	local count = 0
	for _, player in players do
		if joined[player] then
			count += 1
		end
	end
	return count
end

local function haveAllPlayersJoinedPhase(phase: number): boolean
	local players = getPhaseJoinPlayers()
	if #players == 0 then
		return false
	end
	return countJoinedPlayers(phase, players) >= #players
end

local function getEnergyGetSecForPhase(phase: number): number
	local area = AreaData.getArea(InGameService.CurrentAreaId)
	if area ~= nil and area.AreaType == Enums.AreaType.Normal then
		if phase == 1 then
			return IngameConstants.Energy.NormalPhase1EnergyGetSec
		elseif phase == 2 then
			return IngameConstants.Energy.NormalPhase2EnergyGetSec
		elseif phase == 3 then
			return IngameConstants.Energy.NormalPhase3EnergyGetSec
		end
	end
	return 1
end

local function assignMarchGoal(unitId: number, teamType: TeamType, phase: number)
	unitSpawnPhases[unitId] = phase
	local opponent = Enums.getOpposingTeamType(teamType)
	local goal = MapLayoutUtil.getTowerPosition(phase, opponent)
	if goal == nil then
		return
	end
	MovementService.setUnitMarchGoal(unitId, goal)
end

local function removeSummonedUnitsForPhase(phase: number)
	local ids: { number } = {}
	for unitId, spawnPhase in unitSpawnPhases do
		if spawnPhase == phase and towerRecords[unitId] == nil then
			table.insert(ids, unitId)
		end
	end

	for _, unitId in ids do
		UnitManager.RemoveUnit(unitId)
		unitSpawnPhases[unitId] = nil
	end
end

local function cancelPhaseSummonThreads(phase: number)
	local threads = phaseSummonThreads[phase]
	if threads == nil then
		return
	end
	for _, thread in threads do
		safeCancelThread(thread)
	end
	phaseSummonThreads[phase] = nil
end

local tryStartMapPhaseIfReady: (number) -> ()
local registerOverlappingPhaseJoinPlayers: () -> ()
local startMatchTimer: () -> ()

local function clearPhase(phase: number)
	cancelPhaseSummonThreads(phase)
	removeSummonedUnitsForPhase(phase)
	local frontWall = MapLayoutUtil.getFrontCenterWall(phase)
	if frontWall ~= nil then
		frontWall:Destroy()
	end
	CostManager.setRegen(false)
	MovementService.bindWalkEnvironment(false)
	isMapPhaseActive = false
	publishMapPhaseState()
	print(`[InGameService] Phase {phase} cleared.`)
	registerOverlappingPhaseJoinPlayers()
end

local function schedulePhaseSummons(phase: number)
	cancelPhaseSummonThreads(phase)
	local threads: { thread } = {}
	phaseSummonThreads[phase] = threads

	for _, summon in delayedSummonEntries do
		local summonEntry = summon.Entry
		if summonEntry.BaseTowerType ~= Enums.BaseTowerType.Unit then
			continue
		end
		local thread = task.delay(summonEntry.SummonSec, function()
			if InGameService.IsMatchActive and currentMapPhase == phase then
				dispatchAreaSummon(InGameService.CurrentAreaId, summonEntry, summon.Index, true, phase)
			end
		end)
		table.insert(threads, thread)
		table.insert(scheduledThreads, thread)
	end
end

local function canStartMapPhase(phase: number): boolean
	if not MapLayoutUtil.isValidPhase(phase) then
		return false
	end
	if startedPhases[phase] then
		return false
	end
	if not InGameService.IsMatchActive then
		return false
	end
	if phase > 1 then
		if not startedPhases[phase - 1] then
			return false
		end
		for _, record in towerRecords do
			if record.Phase == phase - 1
				and record.TeamType == Enums.TeamType.Red
				and record.BaseTowerType == Enums.BaseTowerType.MainTower
			then
				return false
			end
		end
	end
	return true
end

local function startMapPhase(phase: number)
	if not canStartMapPhase(phase) then
		return
	end

	startedPhases[phase] = true
	currentMapPhase = phase
	isMapPhaseActive = true
	clearPhaseJoinPlayers(phase)
	publishMapPhaseState()
	if phase > 1 then
		for previousPhase = 1, phase - 1 do
			removeSummonedUnitsForPhase(previousPhase)
		end
	end
	CostManager.setRegen(true, getEnergyGetSecForPhase(phase))
	schedulePhaseSummons(phase)
	if phase == 1 then
		startMatchTimer()
	end
	print(`[InGameService] Phase {phase} started.`)
end

tryStartMapPhaseIfReady = function(phase: number)
	if not canStartMapPhase(phase) then
		return
	end
	if not haveAllPlayersJoinedPhase(phase) then
		return
	end
	startMapPhase(phase)
end

local function registerPlayerForPhaseJoin(phase: number, player: Player)
	if not MapLayoutUtil.isValidPhase(phase) then
		return
	end
	local matchPhase = ensureMatchState():GetAttribute("MatchPhase")
	if matchPhase ~= Enums.MatchPhase.Preparation and matchPhase ~= Enums.MatchPhase.Playing then
		return
	end
	if startedPhases[phase] then
		return
	end
	if player:GetAttribute("TeamType") ~= nil and player:GetAttribute("TeamType") ~= Enums.TeamType.Blue then
		return
	end

	local joined = phaseJoinPlayers[phase]
	if joined == nil then
		joined = {}
		phaseJoinPlayers[phase] = joined
	end
	if joined[player] then
		return
	end

	joined[player] = true
	local players = getPhaseJoinPlayers()
	print(
		`[InGameService] Phase {phase} join {countJoinedPlayers(phase, players)}/{#players} ({player.Name}).`
	)
	tryStartMapPhaseIfReady(phase)
end

registerOverlappingPhaseJoinPlayers = function()
	for phase = 1, MapLayoutUtil.PHASE_COUNT do
		local part = MapLayoutUtil.getPhaseStartPart(phase)
		if part == nil then
			continue
		end
		local value = MapLayoutUtil.getPhaseStartValue(part)
		local targetPhase = if value ~= nil and MapLayoutUtil.isValidPhase(value) then value else phase
		for _, other in Workspace:GetPartsInPart(part) do
			local character = other:FindFirstAncestorOfClass("Model")
			if character == nil then
				continue
			end
			local player = Players:GetPlayerFromCharacter(character)
			if player ~= nil then
				registerPlayerForPhaseJoin(targetPhase, player)
			end
		end
	end
end

local function bindPhaseStartTriggers()
	for _, connection in phaseStartConnections do
		connection:Disconnect()
	end
	table.clear(phaseStartConnections)

	if not isPhaseJoinListenerRegistered then
		isPhaseJoinListenerRegistered = true
		Players.PlayerRemoving:Connect(function(player: Player)
			for waitingPhase = 1, MapLayoutUtil.PHASE_COUNT do
				local joined = phaseJoinPlayers[waitingPhase]
				if joined ~= nil then
					joined[player] = nil
				end
				tryStartMapPhaseIfReady(waitingPhase)
			end
		end)
	end

	for phase = 1, MapLayoutUtil.PHASE_COUNT do
		local part = MapLayoutUtil.getPhaseStartPart(phase)
		if part == nil then
			continue
		end
		part.CanTouch = true
		part.CanQuery = true
		local connection = part.Touched:Connect(function(hit)
			local matchPhase = ensureMatchState():GetAttribute("MatchPhase")
			if matchPhase ~= Enums.MatchPhase.Preparation and matchPhase ~= Enums.MatchPhase.Playing then
				return
			end
			local character = hit:FindFirstAncestorOfClass("Model")
			if character == nil then
				return
			end
			local player = Players:GetPlayerFromCharacter(character)
			if player == nil then
				return
			end
			local value = MapLayoutUtil.getPhaseStartValue(part)
			local targetPhase = if value ~= nil and MapLayoutUtil.isValidPhase(value) then value else phase
			registerPlayerForPhaseJoin(targetPhase, player)
		end)
		table.insert(phaseStartConnections, connection)
	end

	registerOverlappingPhaseJoinPlayers()
end


-- 타워 중심 X/Z + 고정 Y(서는 바닥) 위치를 반환합니다.
local function getTowerStandPosition(towerObject: Instance): Vector3
	local position: Vector3

	if towerObject:IsA("BasePart") then
		position = towerObject.Position
	else
		position = (towerObject :: Model):GetPivot().Position
	end

	return Vector3.new(position.X, TOWER_STAND_SURFACE_Y, position.Z)
end

-- Cylinder Part: Size.Y/Z 가 지름. Main(6,8,8)→r=4, Sub(6,6,6)→r=3.
local function getTowerCollisionRadius(towerObject: Instance): number
	if towerObject:IsA("BasePart") then
		return math.max(towerObject.Size.Y, towerObject.Size.Z) * 0.5
	end

	local _, size = (towerObject :: Model):GetBoundingBox()
	return math.max(size.Y, size.Z) * 0.5
end

local function buildUnitPlacementCFrame(position: Vector3, yawDegrees: number): CFrame
	-- Orientation.X, Orientation.Z 는 항상 0 (Y축 회전만 적용)
	return CFrame.new(position) * CFrame.fromEulerAnglesYXZ(0, math.rad(yawDegrees), 0)
end

local function getTowerSurfaceY(towerObject: Instance, standX: number, standZ: number): number
	-- Raycast 로 타워 윗면 Y 를 구합니다. Scale 과 무관하게 실제 충돌 표면을 사용합니다.
	local towerCFrame: CFrame
	local towerSize: Vector3
	if towerObject:IsA("BasePart") then
		towerCFrame = towerObject.CFrame
		towerSize = towerObject.Size
	else
		towerCFrame, towerSize = (towerObject :: Model):GetBoundingBox()
	end

	local worldHalfHeight = math.abs(towerCFrame.RightVector.Y) * towerSize.X * 0.5
		+ math.abs(towerCFrame.UpVector.Y) * towerSize.Y * 0.5
		+ math.abs(towerCFrame.LookVector.Y) * towerSize.Z * 0.5
	local fallbackTopY = towerCFrame.Position.Y + worldHalfHeight

	local rayOrigin = Vector3.new(standX, fallbackTopY + 50, standZ)
	local rayDirection = Vector3.new(0, -(worldHalfHeight * 2 + 100), 0)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { towerObject }

	local hit = Workspace:Raycast(rayOrigin, rayDirection, params)
	if hit ~= nil then
		return hit.Position.Y
	end

	return fallbackTopY
end

local function getUnitFeetBottomY(model: Model): number?
	-- 전체 BoundingBox 는 악세서리/Scale 리그 불일치에 취약해서 발 Part 를 우선 사용합니다.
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

local function alignUnitFeetToSurface(
	model: Model,
	standX: number,
	standZ: number,
	surfaceY: number,
	yawDegrees: number
)
	local rootPart = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	local humanoid = model:FindFirstChildOfClass("Humanoid")

	if rootPart then
		rootPart.Anchored = true
	end
	if humanoid then
		humanoid.PlatformStand = true
	end

	-- publish 전에 이미 최종 배치되므로 현재 높이에서 발바닥 오차만 보정합니다.
	local currentY = model:GetPivot().Position.Y
	model:PivotTo(buildUnitPlacementCFrame(Vector3.new(standX, currentY, standZ), yawDegrees))

	local feetBottomY = getUnitFeetBottomY(model)
	if feetBottomY == nil and humanoid ~= nil and humanoid.HipHeight > 0 then
		local rootY = surfaceY + humanoid.HipHeight
		model:PivotTo(buildUnitPlacementCFrame(Vector3.new(standX, rootY, standZ), yawDegrees))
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
	model:PivotTo(buildUnitPlacementCFrame(Vector3.new(standX, rootY, standZ), yawDegrees))
end

local function placeUnitOnTower(model: Model?, towerObject: Instance, yawDegrees: number)
	if model == nil then
		return
	end

	local towerStandPosition = getTowerStandPosition(towerObject)
	local standX = towerStandPosition.X
	local standZ = towerStandPosition.Z
	local surfaceY = getTowerSurfaceY(towerObject, standX, standZ)

	alignUnitFeetToSurface(model, standX, standZ, surfaceY, yawDegrees)
end

local function getBluePlayerTowerTier(): number
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("TeamType") ~= Enums.TeamType.Blue then
			continue
		end

		local playerData = PlayerDataService.get(player)
		if playerData ~= nil then
			return TowerTierUtil.getTowerTier(playerData)
		end
	end

	return Constants.Unit.DefaultLevel
end

local function resolveUnitLevel(unitId: number, teamType: Enums.TeamType): number
	if teamType == Enums.TeamType.Red then
		local stageEntry = currentAreaStageEntry
		if stageEntry ~= nil then
			return stageEntry.UnitLevel
		end

		return Constants.Unit.DefaultLevel
	end

	if teamType == Enums.TeamType.Blue then
		for _, player in Players:GetPlayers() do
			if player:GetAttribute("TeamType") ~= Enums.TeamType.Blue then
				continue
			end

			local playerData = PlayerDataService.get(player)
			if playerData ~= nil then
				return TowerTierUtil.getUnitLevel(playerData, unitId)
			end
		end

		return Constants.Unit.DefaultLevel
	end

	return Constants.Unit.DefaultLevel
end

local function resolveTowerLevel(teamType: Enums.TeamType): number
	if teamType == Enums.TeamType.Red then
		local stageEntry = currentAreaStageEntry
		if stageEntry ~= nil then
			return stageEntry.TowerTier
		end

		return Constants.Unit.DefaultLevel
	end

	if teamType == Enums.TeamType.Blue then
		return getBluePlayerTowerTier()
	end

	return Constants.Unit.DefaultLevel
end

local function getTowerUnitHp(unitId: number, level: number): number
	local levelStats = StatUtil.getUnitStats(unitId, level)
	if levelStats ~= nil then
		return levelStats.Hp
	end

	local unitStats = UnitData.getUnit(unitId)
	if unitStats ~= nil then
		return unitStats.Hp
	end

	return DEFAULT_TOWER_HP
end

local function getUnitMoveType(unitId: number): Enums.MoveType
	local unitStats = UnitData.getUnit(unitId)
	if unitStats ~= nil then
		return unitStats.MoveType
	end

	return Enums.MoveType.Walk
end

local function countAliveTowers(teamType: TeamType): number
	local count = 0
	for _, record in towerRecords do
		if record.TeamType == teamType then
			count += 1
		end
	end

	return count
end

local function getMatchRemainingSeconds(): number
	if not InGameService.IsMatchActive then
		return 0
	end
	if matchStartClock <= 0 then
		return Constants.Match.DurationSeconds
	end

	return math.max(0, Constants.Match.DurationSeconds - (os.clock() - matchStartClock))
end

local function buildStarSnapshot(): AreaStageStars.MatchStarSnapshot
	return {
		RemainingSeconds = getMatchRemainingSeconds(),
	}
end

local function findLowestHpTowerTeam(): TeamType?
	local lowestHp: number? = nil
	local lowestTeam: TeamType? = nil

	for _, record in towerRecords do
		local unit = UnitManager.getUnit(record.UnitId)
		if unit == nil then
			continue
		end

		if lowestHp == nil or unit.Health < lowestHp then
			lowestHp = unit.Health
			lowestTeam = record.TeamType :: TeamType
		end
	end

	return lowestTeam :: TeamType?
end

local function getCurrentWinningTeam(): TeamType?
	local blueTowerCount = countAliveTowers(Enums.TeamType.Blue)
	local redTowerCount = countAliveTowers(Enums.TeamType.Red)

	if blueTowerCount > redTowerCount then
		return "Blue"
	end

	if redTowerCount > blueTowerCount then
		return "Red"
	end

	local losingTeam: TeamType? = findLowestHpTowerTeam()
	if losingTeam == nil then
		return nil
	end

	if losingTeam == "Blue" then
		return "Red"
	end

	return "Blue"
end

local function logMatchStatus()
	local remainingSeconds = math.floor(InGameService.getRemainingSeconds())
	local winningTeam = getCurrentWinningTeam()

	if winningTeam ~= nil then
		print(`[InGameService] Status - Remaining: {remainingSeconds}s, WinningTeam: {winningTeam}`)
	else
		print(`[InGameService] Status - Remaining: {remainingSeconds}s, WinningTeam: Draw`)
	end
end

local function startStatusLogging()
	safeCancelThread(statusLogThread)
	statusLogThread = nil

	statusLogThread = task.spawn(function()
		while InGameService.IsMatchActive do
			task.wait(STATUS_LOG_INTERVAL_SECONDS)
			if InGameService.IsMatchActive then
				logMatchStatus()
			end
		end
	end)
end

local function endMatch(winner: TeamType?, reason: string)
	if not InGameService.IsMatchActive then
		return
	end

	local starSnapshot = buildStarSnapshot()
	InGameService.IsMatchActive = false
	InGameService.MatchResult = {
		Winner = winner,
		Reason = reason,
	}

	safeCancelThread(matchTimerThread)
	matchTimerThread = nil
	isMatchTimerStarted = false
	matchStartClock = 0

	safeCancelThread(prepCountdownThread)
	prepCountdownThread = nil

	safeCancelThread(statusLogThread)
	statusLogThread = nil

	for _, thread in scheduledThreads do
		safeCancelThread(thread)
	end
	table.clear(scheduledThreads)

	for phase = 1, MapLayoutUtil.PHASE_COUNT do
		cancelPhaseSummonThreads(phase)
	end
	for _, connection in phaseStartConnections do
		connection:Disconnect()
	end
	table.clear(phaseStartConnections)

	CostManager.stopMatch()
	DeckManager.clearMatch()
	isMapPhaseActive = false
	publishMapPhaseState()
	local matchState = ensureMatchState()
	matchState:SetAttribute("MatchPhase", Enums.MatchPhase.Ended)
	matchState:SetAttribute("Winner", winner or "")
	matchState:SetAttribute("MatchResultPhase", "Camera")
	publishMatchState(InGameService.CurrentAreaId, false, 0)
	-- Heartbeat 를 먼저 끊어 mid-tick 이 Idle 을 Moving 으로 덮어쓰지 않게 함
	CombatService.stop()
	CombatService.freezeAllUnitsIdle()

	for _, player in Players:GetPlayers() do
		player:SetAttribute(MATCH_EARNED_STARS_ATTRIBUTE, "")
	end

	if winner ~= nil then
		print(`[InGameService] Match ended. Winner: {winner} ({reason})`)
	else
		print(`[InGameService] Match ended in a draw. ({reason})`)
	end

	if winner == Enums.TeamType.Blue then
		DailyRewardService.grantOnStageClear()

		local areaId = InGameService.CurrentAreaId
		local stage = InGameService.CurrentStage
		local earnedStars = AreaStageStars.evaluateEarnedStars(starSnapshot)

		for _, player in Players:GetPlayers() do
			if player:GetAttribute("TeamType") ~= Enums.TeamType.Blue then
				continue
			end

			player:SetAttribute(MATCH_EARNED_STARS_ATTRIBUTE, AreaStageStars.formatEarnedStarsAttribute(earnedStars))
			AreaRewardService.grantAfterStageClear(player, areaId, stage, earnedStars)
			StageClearGoldService.grantAfterStageClear(player, areaId, stage)
		end

		print(
			`[InGameService] Area {areaId} Stage {stage} stars earned: `
				.. table.concat(
					earnedStars,
					", "
				)
				.. ` (remaining={string.format("%.1f", starSnapshot.RemainingSeconds)}s)`
		)
	end

	local resultThread = task.delay(CAMERA_RESET_SECONDS, function()
		if InGameService.MatchResult == nil then
			return
		end

		ensureMatchState():SetAttribute("MatchResultPhase", "Result")
	end)
	table.insert(scheduledThreads, resultThread)
end

local function evaluateTimeUp()
	endMatch(Enums.TeamType.Red, "TimeUp: Blue defeated")
end

startMatchTimer = function()
	if isMatchTimerStarted or not InGameService.IsMatchActive then
		return
	end

	isMatchTimerStarted = true
	matchStartClock = os.clock()
	safeCancelThread(matchTimerThread)
	matchTimerThread = task.delay(Constants.Match.DurationSeconds, evaluateTimeUp)
	publishMatchState(InGameService.CurrentAreaId, true, Constants.Match.DurationSeconds)
	print(`[InGameService] Match timer started. ({Constants.Match.DurationSeconds}s)`)
end

local function getInstanceWorldPosition(instance: Instance): Vector3
	if instance:IsA("BasePart") then
		return instance.Position
	end
	if instance:IsA("Model") then
		return instance:GetPivot().Position
	end
	return Vector3.zero
end

local function getUnitModelScale(unitType: number): number
	local modelStats = UnitModelData.getModel(unitType)
	if modelStats == nil then
		return 1
	end
	return math.max(0.25, modelStats.Scale)
end

local function getTowerCFrame(towerObject: Instance): CFrame?
	if towerObject:IsA("BasePart") then
		return towerObject.CFrame
	end
	if towerObject:IsA("Model") then
		return towerObject:GetPivot()
	end
	return nil
end

local function setTowerCFrame(towerObject: Instance, cframe: CFrame)
	if towerObject:IsA("BasePart") then
		towerObject.CFrame = cframe
		return
	end
	if towerObject:IsA("Model") then
		towerObject:PivotTo(cframe)
	end
end

local function disableTowerCollision(towerObject: Instance)
	local function disablePart(part: BasePart)
		part.Anchored = true
		part.CanCollide = false
		part.CanTouch = false
		part.CanQuery = false
	end

	if towerObject:IsA("BasePart") then
		disablePart(towerObject)
		return
	end

	for _, descendant in towerObject:GetDescendants() do
		if descendant:IsA("BasePart") then
			disablePart(descendant)
		end
	end
end

local function collapseDestroyedTower(towerObject: Instance)
	if towerObject.Parent == nil then
		return
	end

	local startCFrame = getTowerCFrame(towerObject)
	if startCFrame == nil then
		return
	end

	disableTowerCollision(towerObject)
	local collapse = IngameConstants.TowerCollapse
	local startY = startCFrame.Position.Y
	local rotation = startCFrame - startCFrame.Position
	local startClock = os.clock()

	local connection: RBXScriptConnection? = nil
	connection = RunService.Heartbeat:Connect(function()
		if towerObject.Parent == nil then
			if connection ~= nil then
				connection:Disconnect()
			end
			return
		end

		local alpha = math.clamp((os.clock() - startClock) / collapse.DurationSeconds, 0, 1)
		local eased = 1 - (1 - alpha) * (1 - alpha) * (1 - alpha)
		local y = startY + (collapse.TargetY - startY) * eased
		local fade = 1 - alpha
		local wobble = alpha * collapse.ShakeCycles * math.pi * 2
		local shake = collapse.ShakeStuds * fade
		local shakeX = math.sin(wobble * 1.7) * shake
		local shakeZ = math.cos(wobble * 1.25) * shake
		local tilt = math.rad(8) * fade
		local tiltCFrame = CFrame.Angles(
			math.sin(wobble * 1.15) * tilt,
			math.sin(wobble * 0.65) * tilt * 0.35,
			math.cos(wobble * 1.4) * tilt
		)

		setTowerCFrame(
			towerObject,
			CFrame.new(startCFrame.Position.X + shakeX, y, startCFrame.Position.Z + shakeZ)
				* rotation
				* tiltCFrame
		)

		if alpha >= 1 then
			if connection ~= nil then
				connection:Disconnect()
			end
			setTowerCFrame(
				towerObject,
				CFrame.new(startCFrame.Position.X, collapse.TargetY, startCFrame.Position.Z) * rotation
			)
		end
	end)
end

local function handleUnitRemoved(unit: UnitManager.SpawnedUnit)
	unitSpawnPhases[unit.Id] = nil
	local record = towerRecords[unit.Id]
	if record == nil then
		return
	end

	towerRecords[unit.Id] = nil

	-- 타워 구조물 위치에서 공용 폭발 이펙트를 재생한 뒤, MainTower 는 무너져 내립니다.
	local effectPosition = unit.Position
	if record.TowerObject.Parent ~= nil then
		effectPosition = getInstanceWorldPosition(record.TowerObject)
	end
	CombatService.playWorldEffect(
		IngameConstants.VFX.TowerDestroy,
		effectPosition,
		getUnitModelScale(unit.UnitType)
	)
	if record.TowerObject.Parent ~= nil then
		if record.BaseTowerType == Enums.BaseTowerType.MainTower then
			disableTowerCollision(record.TowerObject)
			local factionName = FACTION_FOLDER_NAMES[record.TeamType]
			local visualTower = AreaVisualService.getPlacedTowerVisual(record.Phase, factionName)
			if visualTower ~= nil then
				collapseDestroyedTower(visualTower)
			else
				collapseDestroyedTower(record.TowerObject)
			end
		else
			record.TowerObject:Destroy()
		end
	end

	if not InGameService.IsMatchActive then
		return
	end

	if record.BaseTowerType ~= Enums.BaseTowerType.MainTower then
		return
	end

	if record.TeamType == Enums.TeamType.Blue then
		local activePhase = getActiveMapPhase()
		if record.Phase == activePhase then
			endMatch(Enums.TeamType.Red, `Phase {record.Phase} Blue MainTower destroyed`)
		end
		return
	end

	if record.Phase == MapLayoutUtil.PHASE_COUNT then
		endMatch(Enums.TeamType.Blue, "Phase3 Red MainTower destroyed")
		return
	end

	clearPhase(record.Phase)
end

local function spawnTowerUnit(
	areaId: number,
	entry: AreaSummonData.AreaSummonEntry,
	index: number,
	phase: number,
	shouldWaitForMap: boolean?
)
	-- 타워 배치 흐름:
	--   1. Workspace.Map.PhaseN 에 이미 배치된 타워 Part 참조
	--   2. createUnitModel (Workspace 미부착)
	--   3. publishUnitModel (Workspace 부착 + Layered Accessory 적용)
	--   4. placeUnitOnTower → Scale 반영 후 Raycast/발 Part 로 Y 정렬
	local towerObject = getTowerObject(entry.TeamType, phase, shouldWaitForMap)
	if towerObject == nil then
		return
	end

	local instanceId = UnitManager.allocateInstanceId()
	local towerLevel = resolveTowerLevel(entry.TeamType)
	local towerHp = getTowerUnitHp(entry.UnitId, towerLevel)
	local yaw = if entry.TeamType == Enums.TeamType.Red
		then IngameConstants.TeamYawDegrees.Red
		else IngameConstants.TeamYawDegrees.Blue
	local towerStandPosition = getTowerStandPosition(towerObject)
	local surfaceY = getTowerSurfaceY(towerObject, towerStandPosition.X, towerStandPosition.Z)

	local model = UnitModelService.createUnitModel(entry.UnitId, instanceId)
	if model == nil then
		warn(`[InGameService] Failed to create tower unit model '{instanceId}'.`)
		return
	end

	-- Scale/악세서리가 확정된 뒤에 Y 를 맞춰야 Scale=2 에서도 파묻히지 않습니다.
	UnitModelService.publishUnitModel(model, towerStandPosition.X, towerStandPosition.Z, yaw, surfaceY)
	placeUnitOnTower(model, towerObject, yaw)

	local spawnPosition = towerStandPosition

	local spawnedUnit = UnitManager.SpawnUnit({
		InstanceId = instanceId,
		UnitType = entry.UnitId,
		Position = spawnPosition,
		MaxHealth = towerHp,
		MoveType = Enums.MoveType.Fix,
		TeamType = entry.TeamType,
		Level = towerLevel,
		Model = model,
		CollisionRadius = getTowerCollisionRadius(towerObject),
	})

	if spawnedUnit == nil then
		warn(`[InGameService] Failed to spawn tower unit '{instanceId}'.`)
		UnitModelService.destroyUnitModel(model)
		return
	end

	towerRecords[instanceId] = {
		UnitId = instanceId,
		TeamType = entry.TeamType,
		BaseTowerType = entry.BaseTowerType,
		TowerObject = towerObject,
		Phase = phase,
	}
end

local function getSummonCount(unitId: number): number
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return 1
	end

	return math.max(1, math.floor(stats.SummonUnitCount))
end

local function spawnStageUnit(
	_areaId: number,
	entry: AreaSummonData.AreaSummonEntry,
	_index: number,
	phase: number,
	shouldWaitForMap: boolean?
)
	local summonPart = getSummonPositionPart(phase, entry.TeamType, shouldWaitForMap)
	if summonPart == nil then
		return
	end

	local summonCount = getSummonCount(entry.UnitId)
	local standX = summonPart.Position.X
	local standZ = summonPart.Position.Z
	local center = Vector3.new(standX, summonPart.Position.Y, standZ)
	local summonPositions = PlacementGeometryUtil.getSummonPositions(entry.UnitId, center)

	for spawnIndex = 1, summonCount do
		local instanceId = UnitManager.allocateInstanceId()
		local model = UnitModelService.createUnitModel(entry.UnitId, instanceId)
		if model == nil then
			warn(`[InGameService] Failed to create stage unit model '{instanceId}'.`)
			continue
		end

		local summonPosition = summonPositions[spawnIndex] or center
		local yaw = if entry.TeamType == Enums.TeamType.Red
			then IngameConstants.TeamYawDegrees.Red
			else IngameConstants.TeamYawDegrees.Blue
		UnitModelService.publishAndPlaceUnit(model, summonPosition.X, summonPosition.Z, yaw, getUnitMoveType(entry.UnitId))

		local unitLevel = resolveUnitLevel(entry.UnitId, entry.TeamType)

		local spawnedUnit = UnitManager.SpawnUnit({
			InstanceId = instanceId,
			UnitType = entry.UnitId,
			Position = model:GetPivot().Position,
			MaxHealth = getTowerUnitHp(entry.UnitId, unitLevel),
			MoveType = getUnitMoveType(entry.UnitId),
			TeamType = entry.TeamType,
			Level = unitLevel,
			Model = model,
		})

		if spawnedUnit == nil then
			warn(`[InGameService] Failed to spawn stage unit '{instanceId}'.`)
			UnitModelService.destroyUnitModel(model)
		else
			assignMarchGoal(spawnedUnit.Id, entry.TeamType, phase)
		end
	end
end

function dispatchAreaSummon(
	areaId: number,
	entry: AreaSummonData.AreaSummonEntry,
	index: number,
	shouldWaitForMap: boolean?,
	phase: number?
)
	if entry.BaseTowerType == Enums.BaseTowerType.Unit then
		local summonPhase = phase or getActiveMapPhase()
		spawnStageUnit(areaId, entry, index, summonPhase, shouldWaitForMap)
	elseif entry.BaseTowerType == Enums.BaseTowerType.NormalTower then
		warn(
			`[InGameService] Stage summon #{index} in '{areaId}' uses NormalTower; that type is for mid-match placement only.`
		)
	elseif entry.BaseTowerType == Enums.BaseTowerType.MainTower then
		if phase ~= nil then
			spawnTowerUnit(areaId, entry, index, phase, shouldWaitForMap)
		else
			for mapPhase = 1, MapLayoutUtil.PHASE_COUNT do
				spawnTowerUnit(areaId, entry, index, mapPhase, shouldWaitForMap)
			end
		end
	else
		warn(`[InGameService] Stage summon #{index} in '{areaId}' uses unsupported BaseTowerType.`)
	end
end

local function startPlaying(areaId: number)
	if InGameService.IsMatchActive then
		return
	end

	safeCancelThread(prepCountdownThread)
	prepCountdownThread = nil

	InGameService.IsMatchActive = true
	ensureMatchState():SetAttribute("MatchPhase", Enums.MatchPhase.Playing)
	CombatService.setEnabled(true)
	CombatService.start()

	CostManager.startMatch()
	CostManager.setRegen(false)

	publishMatchState(areaId, true)
	startStatusLogging()
	registerOverlappingPhaseJoinPlayers()

	print(`[InGameService] Match playing. Stage: {areaId} ({Constants.Match.DurationSeconds}s)`)
end

function InGameService.init(areaId: number, stage: number?)
	local resolvedStage = 1
	if typeof(stage) == "number" and stage > 0 then
		resolvedStage = math.floor(stage)
	end

	InGameService.CurrentAreaId = areaId
	InGameService.CurrentStage = resolvedStage
	currentAreaStageEntry = AreaStageData.getStage(areaId, resolvedStage)
	if currentAreaStageEntry == nil then
		warn(
			`[InGameService] AreaStageDataSheet 에 Area {areaId} Stage {resolvedStage} 가 없습니다. RedTeam 기본 레벨을 사용합니다.`
		)
	end
	InGameService.MatchResult = nil
	InGameService.IsMatchActive = false
	table.clear(towerRecords)
	table.clear(animationPreloadReadyPlayers)
	table.clear(startedPhases)
	clearPhaseJoinPlayers()
	table.clear(delayedSummonEntries)
	table.clear(unitSpawnPhases)
	currentMapPhase = 0
	isMapPhaseActive = false
	isMatchTimerStarted = false
	matchStartClock = 0
	for phase = 1, MapLayoutUtil.PHASE_COUNT do
		cancelPhaseSummonThreads(phase)
	end
	publishMapPhaseState()
	CostManager.setRegen(false)
	ensureMatchState():SetAttribute("Winner", "")
	for _, player in Players:GetPlayers() do
		player:SetAttribute("StageClearDailyRewardId", nil)
		player:SetAttribute("StageClearAreaRewardIds", "")
		player:SetAttribute(StageClearGoldService.AttributeName, nil)
		player:SetAttribute(StageClearGoldService.OrbConsumedAttributeName, nil)
		player:SetAttribute(MATCH_EARNED_STARS_ATTRIBUTE, "")
	end
	ensureMatchState():SetAttribute("MatchResultPhase", "")
	ensureMatchState():SetAttribute("MatchPhase", Enums.MatchPhase.Preparation)
	ensureMatchState():SetAttribute("MatchPrepStartUnix", TimeUtil.getCurrentUnixTime())
	ensureMatchState():SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, false)
	ensureMatchState():SetAttribute("Stage", resolvedStage)
	publishMatchState(areaId, false, 0)
	PlacementGeometryUtil.invalidateCaches()
	DeckManager.initMatchForAllPlayers()

	local summons = AreaSummonData.getAreaSummons(areaId)
	if summons == nil then
		warn(`[InGameService] Area '{areaId}' has no summon data.`)
		ensureMatchState():SetAttribute("MatchPhase", Enums.MatchPhase.Ended)
		return
	end

	if not isCallbackRegistered then
		UnitManager.onUnitRemoved(handleUnitRemoved)
		isCallbackRegistered = true
	end

	CombatService.setEnabled(false)

	local immediateSummons: { { Entry: AreaSummonData.AreaSummonEntry, Index: number } } = {}
	table.clear(delayedSummonEntries)

	for index, entry in summons do
		if entry.BaseTowerType == Enums.BaseTowerType.MainTower then
			table.insert(immediateSummons, { Entry = entry, Index = index })
		elseif entry.SummonSec <= 0 then
			table.insert(immediateSummons, { Entry = entry, Index = index })
		else
			table.insert(delayedSummonEntries, { Entry = entry, Index = index })
		end
	end

	task.spawn(function()
		local priorityUnitIds: { number } = {}
		local seenPriorityUnitIds: { [number]: boolean } = {}

		local function addPriorityUnit(unitId: number?)
			if unitId == nil or unitId <= 0 or seenPriorityUnitIds[unitId] then
				return
			end
			seenPriorityUnitIds[unitId] = true
			table.insert(priorityUnitIds, unitId)
		end

		for _, entry in summons do
			addPriorityUnit(entry.UnitId)
		end

		for _, player in Players:GetPlayers() do
			local playerData = PlayerDataService.get(player)
			if playerData ~= nil and playerData.Deck ~= nil then
				for _, unitId in DeckDataUtil.getDeckUnitIds(playerData.Deck) do
					addPriorityUnit(unitId)
				end
			end
		end

		if #priorityUnitIds > 0 then
			UnitModelService.warmPool(priorityUnitIds)
		end
		UnitModelService.warmPool()
	end)

	task.spawn(function()
		local mapReady = waitForInitialMap()
		if not mapReady then
			return
		end

		AreaVisualService.apply(areaId)
		bindPhaseStartTriggers()

		for _, summon in immediateSummons do
			dispatchAreaSummon(areaId, summon.Entry, summon.Index, false)
		end
	end)

	safeCancelThread(prepCountdownThread)
	prepCountdownThread = task.spawn(function()
		waitForAnimationPreloadReady()

		local prepStartUnix = ensureMatchState():GetAttribute("MatchPrepStartUnix")
		if typeof(prepStartUnix) ~= "number" or prepStartUnix <= 0 then
			prepStartUnix = TimeUtil.getCurrentUnixTime()
		end

		local overlayEndsAt = (prepStartUnix :: number) + Constants.Match.PrepOverlaySeconds
		while TimeUtil.getCurrentUnixTime() < overlayEndsAt do
			task.wait()
		end

		task.wait(Constants.Match.PrepReadySeconds)
		task.wait(Constants.Match.PrepGoSeconds)

		prepCountdownThread = nil
		startPlaying(areaId)
	end)
end

function InGameService.getRemainingSeconds(): number
	return getMatchRemainingSeconds()
end

function InGameService.isMatchActive(): boolean
	return InGameService.IsMatchActive
end

function InGameService.getMatchPhase(): MatchPhase
	local phase = ensureMatchState():GetAttribute("MatchPhase")
	if typeof(phase) == "string" and phase ~= "" then
		return phase :: MatchPhase
	end

	return Enums.MatchPhase.Ended
end

function InGameService.isPreparation(): boolean
	return InGameService.getMatchPhase() == Enums.MatchPhase.Preparation
end

function InGameService.isPlacementAllowed(): boolean
	local phase = InGameService.getMatchPhase()
	return phase == Enums.MatchPhase.Preparation or phase == Enums.MatchPhase.Playing
end

function InGameService.getActiveMapPhase(): number
	return getActiveMapPhase()
end

function InGameService.assignUnitMarchGoal(unitId: number, teamType: TeamType, phase: number?)
	assignMarchGoal(unitId, teamType, phase or getActiveMapPhase())
end

function InGameService.getMatchResult(): MatchResult?
	return InGameService.MatchResult
end

ensureMatchState()
registerAnimPreloadListener()

return InGameService
