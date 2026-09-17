--!strict
--[[
	InGameService
	역할: 3분 이내로 진행되는 인게임 전체 흐름을 통제합니다.

	흐름:
	  1. init(areaId, step?)로 초기화. AreaSummonData에서 해당 스테이지의 소환 목록을 읽습니다.
	  2. SummonSec == 0 인 항목은 즉시, 그 외에는 SummonSec 후에 배치합니다.
	  3. BaseTowerType 이 타워(Main/Left/Right)면 해당 타워 Part 위에 배치합니다.
	  4. BaseTowerType 이 Unit 이면 Workspace.Map.SummonPosition.{Left|Right} 에 배치합니다.
	  5. Red 유닛은 Orientation.Y = 180 (Blue 방향), Blue 유닛은 Orientation.Y = 0 (Red 방향).

	승패 규칙:
	  - 상대 팀 MainTower를 먼저 제거하면 즉시 승리
	  - 제한 시간(3분) 종료 시 남은 타워 수가 많은 팀 승리
	  - 타워 수가 같으면 가장 HP가 낮은 타워를 가진 팀이 패배
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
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
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
type TeamType = Enums.TeamType
type BaseTowerType = Enums.BaseTowerType
type SummonPositionType = Enums.SummonPositionType
type MatchPhase = Enums.MatchPhase
local AreaSummonData = require(Data:WaitForChild("AreaSummonData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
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
local UnitModelService = require(Services:WaitForChild("UnitModelService"))
local AreaVisualService = require(Services:WaitForChild("AreaVisualService"))

export type TowerRecord = {
	UnitId: number,
	TeamType: TeamType,
	BaseTowerType: BaseTowerType,
	TowerObject: Instance,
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
local SUMMON_POSITION_FOLDER_NAME = "SummonPosition"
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
	folder:SetAttribute("RedNoSpawnZoneMode", "AllTower")
	folder:SetAttribute("Winner", "")
	folder:SetAttribute("MatchResultPhase", "")
	folder:SetAttribute("MatchPhase", "")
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

local function publishMatchState(areaId: number, isActive: boolean, remainingSeconds: number)
	local folder = ensureMatchState()
	local nowUnix = TimeUtil.getCurrentUnixTime()
	folder:SetAttribute("AreaId", areaId)
	folder:SetAttribute("IsMatchActive", isActive)
	if isActive then
		folder:SetAttribute("MatchStartUnix", nowUnix)
		folder:SetAttribute("MatchEndUnix", nowUnix + math.max(0, remainingSeconds))
	else
		folder:SetAttribute("MatchStartUnix", 0)
		folder:SetAttribute("MatchEndUnix", 0)
	end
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
local matchTimerThread: thread? = nil
local prepCountdownThread: thread? = nil
local statusLogThread: thread? = nil
local scheduledThreads: { thread } = {}
local isCallbackRegistered = false
local currentAreaStageEntry: AreaStageData.AreaStageEntry? = nil

local function publishRedNoSpawnZoneMode()
	local isLeftAlive = false
	local isRightAlive = false

	for _, record in towerRecords do
		if record.TeamType == Enums.TeamType.Red then
			if record.BaseTowerType == Enums.BaseTowerType.LeftTower then
				isLeftAlive = true
			elseif record.BaseTowerType == Enums.BaseTowerType.RightTower then
				isRightAlive = true
			end
		end
	end

	local mode = if isLeftAlive and isRightAlive
		then "AllTower"
		elseif isRightAlive
		then "NoLeftTower"
		elseif isLeftAlive
		then "NoRightTower"
		else "NoTower"

	ensureMatchState():SetAttribute("RedNoSpawnZoneMode", mode)
	PlacementGeometryUtil.invalidateCaches()
end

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

local function getTowerObject(teamType: TeamType, baseTowerType: BaseTowerType, shouldWait: boolean?): Instance?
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

	local factionName = FACTION_FOLDER_NAMES[teamType]
	local factionFolder = map:FindFirstChild(factionName)
	if factionFolder == nil and shouldWait then
		factionFolder = map:WaitForChild(factionName, getMapLoadTimeout())
	end
	if factionFolder == nil then
		warn(`[InGameService] Workspace.Map.{factionName} not found.`)
		return nil
	end

	local towerObject = factionFolder:FindFirstChild(baseTowerType)
	if towerObject == nil and shouldWait then
		towerObject = factionFolder:WaitForChild(baseTowerType, getMapLoadTimeout())
	end
	if not isTowerObject(towerObject) then
		warn(`[InGameService] Tower object '{baseTowerType}' not found under {factionFolder:GetFullName()}.`)
		return nil
	end

	return towerObject
end

local function getSummonPositionPart(
	summonPositionType: SummonPositionType,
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

	local summonFolder = map:FindFirstChild(SUMMON_POSITION_FOLDER_NAME)
	if summonFolder == nil and shouldWait then
		summonFolder = map:WaitForChild(SUMMON_POSITION_FOLDER_NAME, getMapLoadTimeout())
	end
	if summonFolder == nil then
		warn(`[InGameService] Workspace.Map.{SUMMON_POSITION_FOLDER_NAME} not found.`)
		return nil
	end

	local summonPart = summonFolder:FindFirstChild(summonPositionType)
	if summonPart == nil and shouldWait then
		summonPart = summonFolder:WaitForChild(summonPositionType, getMapLoadTimeout())
	end
	if summonPart == nil or not summonPart:IsA("BasePart") then
		warn(
			`[InGameService] Summon position part '{summonPositionType}' not found under {summonFolder:GetFullName()}.`
		)
		return nil
	end

	return summonPart
end

local function isInitialMapReady(map: Instance): boolean
	for _, factionName in MAP_LOAD_FACTION_FOLDERS do
		local factionFolder = map:FindFirstChild(factionName)
		if factionFolder == nil then
			return false
		end

		for _, baseTowerType in {
			Enums.BaseTowerType.MainTower,
			Enums.BaseTowerType.LeftTower,
			Enums.BaseTowerType.RightTower,
		} do
			if not isTowerObject(factionFolder:FindFirstChild(baseTowerType)) then
				return false
			end
		end
	end

	local summonFolder = map:FindFirstChild(SUMMON_POSITION_FOLDER_NAME)
	if summonFolder == nil then
		return false
	end

	for _, summonName in { Enums.SummonPositionType.Left, Enums.SummonPositionType.Right } do
		local summonPart = summonFolder:FindFirstChild(summonName)
		if summonPart == nil or not summonPart:IsA("BasePart") then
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
				.. "Place 파일에 Map/RedFaction/BlueFaction/MainTower 등이 있는지 확인하세요."
		)
		return false
	end

	-- Walk 유닛용 River/Bridge footprint 캐시 (맵 로드 후 1회)
	MovementService.bindWalkEnvironment(false)
	MovementService.bindPathNodes(false)
	PlacementGeometryUtil.prepareNoSpawnZoneCollision()

	return true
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

local function getMatchElapsedSeconds(): number
	if matchStartClock <= 0 then
		return math.huge
	end

	return math.max(0, os.clock() - matchStartClock)
end

local function areBlueTowersAtFullHealth(): boolean
	for _, record in towerRecords do
		if record.TeamType ~= Enums.TeamType.Blue then
			continue
		end

		local unit = UnitManager.getUnit(record.UnitId)
		if unit == nil or unit.Health < unit.MaxHealth then
			return false
		end
	end

	return true
end

local function buildStarSnapshot(): AreaStageStars.MatchStarSnapshot
	return {
		ElapsedSeconds = getMatchElapsedSeconds(),
		RedTowersRemaining = countAliveTowers(Enums.TeamType.Red),
		BlueTowersAtFullHealth = areBlueTowersAtFullHealth(),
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

	InGameService.IsMatchActive = false
	InGameService.MatchResult = {
		Winner = winner,
		Reason = reason,
	}

	safeCancelThread(matchTimerThread)
	matchTimerThread = nil

	safeCancelThread(prepCountdownThread)
	prepCountdownThread = nil

	safeCancelThread(statusLogThread)
	statusLogThread = nil

	for _, thread in scheduledThreads do
		safeCancelThread(thread)
	end
	table.clear(scheduledThreads)

	CostManager.stopMatch()
	DeckManager.clearMatch()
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
		local starSnapshot = buildStarSnapshot()
		local earnedStars = AreaStageStars.evaluateEarnedStars(starSnapshot)

		for _, player in Players:GetPlayers() do
			if player:GetAttribute("TeamType") ~= Enums.TeamType.Blue then
				continue
			end

			player:SetAttribute(MATCH_EARNED_STARS_ATTRIBUTE, AreaStageStars.formatEarnedStarsAttribute(earnedStars))
			AreaRewardService.grantAfterStageClear(player, areaId, stage, earnedStars)
		end

		print(
			`[InGameService] Area {areaId} Stage {stage} stars earned: `
				.. table.concat(
					earnedStars,
					", "
				)
				.. ` (elapsed={string.format("%.1f", starSnapshot.ElapsedSeconds)}s, redTowers={starSnapshot.RedTowersRemaining}, blueFullHp={starSnapshot.BlueTowersAtFullHealth})`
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
	local winner: TeamType? = getCurrentWinningTeam()
	if winner == nil then
		endMatch(nil, "TimeUp: draw")
		return
	end

	local blueTowerCount = countAliveTowers(Enums.TeamType.Blue)
	local redTowerCount = countAliveTowers(Enums.TeamType.Red)
	print(`[InGameService] TimeUp: blueTowerCount: {blueTowerCount}, redTowerCount: {redTowerCount}`)
	if blueTowerCount ~= redTowerCount then
		endMatch(winner, "TimeUp: more towers remaining")
	else
		endMatch(winner, "TimeUp: opponent has the lowest HP tower")
	end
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

local function handleUnitRemoved(unit: UnitManager.SpawnedUnit)
	local record = towerRecords[unit.Id]
	if record == nil then
		return
	end

	towerRecords[unit.Id] = nil

	if record.TeamType == Enums.TeamType.Red
		and (record.BaseTowerType == Enums.BaseTowerType.LeftTower
			or record.BaseTowerType == Enums.BaseTowerType.RightTower)
	then
		publishRedNoSpawnZoneMode()
	end

	-- 타워 구조물 위치에서 공용 폭발 이펙트를 재생한 뒤 오브젝트를 제거합니다.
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
		record.TowerObject:Destroy()
	end

	if not InGameService.IsMatchActive then
		return
	end

	-- 상대 팀의 MainTower를 먼저 제거하면 승리
	if record.BaseTowerType == Enums.BaseTowerType.MainTower then
		local winner: TeamType = if record.TeamType == "Blue" then "Red" else "Blue"
		endMatch(winner, "MainTower destroyed")
	end
end

local function spawnTowerUnit(
	areaId: number,
	entry: AreaSummonData.AreaSummonEntry,
	index: number,
	shouldWaitForMap: boolean?
)
	-- 타워 배치 흐름:
	--   1. Workspace.Map 에 이미 배치된 타워 Part 참조
	--   2. createUnitModel (Workspace 미부착)
	--   3. publishUnitModel (Workspace 부착 + Layered Accessory 적용)
	--   4. placeUnitOnTower → Scale 반영 후 Raycast/발 Part 로 Y 정렬
	local towerObject = getTowerObject(entry.TeamType, entry.BaseTowerType, shouldWaitForMap)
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
	}

	if entry.TeamType == Enums.TeamType.Red
		and (entry.BaseTowerType == Enums.BaseTowerType.LeftTower
			or entry.BaseTowerType == Enums.BaseTowerType.RightTower)
	then
		publishRedNoSpawnZoneMode()
	end
end

local function getSummonCount(unitId: number): number
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return 1
	end

	return math.max(1, math.floor(stats.SummonUnitCount))
end

local function spawnStageUnit(
	areaId: number,
	entry: AreaSummonData.AreaSummonEntry,
	index: number,
	shouldWaitForMap: boolean?
)
	local summonPositionType = entry.SummonPositionType
	if summonPositionType == nil then
		warn(`[InGameService] Stage unit summon #{index} in '{areaId}' is missing SummonPositionType.`)
		return
	end

	local summonPart = getSummonPositionPart(summonPositionType :: SummonPositionType, shouldWaitForMap)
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
		end
	end
end

local function dispatchAreaSummon(
	areaId: number,
	entry: AreaSummonData.AreaSummonEntry,
	index: number,
	shouldWaitForMap: boolean?
)
	if entry.BaseTowerType == Enums.BaseTowerType.Unit then
		spawnStageUnit(areaId, entry, index, shouldWaitForMap)
	elseif entry.BaseTowerType == Enums.BaseTowerType.NormalTower then
		warn(
			`[InGameService] Stage summon #{index} in '{areaId}' uses NormalTower; that type is for mid-match placement only.`
		)
	else
		spawnTowerUnit(areaId, entry, index, shouldWaitForMap)
	end
end

local function startPlaying(
	areaId: number,
	delayedSummons: { { Entry: AreaSummonData.AreaSummonEntry, Index: number } }
)
	if InGameService.IsMatchActive then
		return
	end

	safeCancelThread(prepCountdownThread)
	prepCountdownThread = nil

	InGameService.IsMatchActive = true
	ensureMatchState():SetAttribute("MatchPhase", Enums.MatchPhase.Playing)
	CombatService.setEnabled(true)
	CombatService.start()

	matchStartClock = os.clock()
	CostManager.startMatch()

	for _, summon in delayedSummons do
		local summonEntry = summon.Entry
		local summonIndex = summon.Index
		local thread = task.delay(summonEntry.SummonSec, function()
			if InGameService.IsMatchActive then
				dispatchAreaSummon(areaId, summonEntry, summonIndex, true)
			end
		end)
		table.insert(scheduledThreads, thread)
	end

	matchTimerThread = task.delay(Constants.Match.DurationSeconds, evaluateTimeUp)
	publishMatchState(areaId, true, Constants.Match.DurationSeconds)
	startStatusLogging()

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
	ensureMatchState():SetAttribute("RedNoSpawnZoneMode", "AllTower")
	ensureMatchState():SetAttribute("Winner", "")
	for _, player in Players:GetPlayers() do
		player:SetAttribute("StageClearDailyRewardId", nil)
		player:SetAttribute("StageClearAreaRewardIds", "")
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
	local delayedSummons: { { Entry: AreaSummonData.AreaSummonEntry, Index: number } } = {}

	for index, entry in summons do
		if entry.SummonSec <= 0 then
			table.insert(immediateSummons, { Entry = entry, Index = index })
		else
			table.insert(delayedSummons, { Entry = entry, Index = index })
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
		startPlaying(areaId, delayedSummons)
	end)
end

function InGameService.getRemainingSeconds(): number
	if not InGameService.IsMatchActive then
		return 0
	end

	return math.max(0, Constants.Match.DurationSeconds - (os.clock() - matchStartClock))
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

function InGameService.getRedNoSpawnZoneMode(): PlacementGeometryUtil.NoSpawnZoneMode?
	return PlacementGeometryUtil.parseNoSpawnZoneMode(
		ensureMatchState():GetAttribute("RedNoSpawnZoneMode")
	)
end

function InGameService.getMatchResult(): MatchResult?
	return InGameService.MatchResult
end

ensureMatchState()
registerAnimPreloadListener()

return InGameService
