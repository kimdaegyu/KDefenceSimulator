--!strict
--[[
	InGameService
	역할: 3분 이내로 진행되는 인게임 전체 흐름을 통제합니다.

	흐름:
	  1. init(stageId)로 초기화. StageSummonData에서 해당 스테이지의 소환 목록을 읽습니다.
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
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
type TeamType = Enums.TeamType
type BaseTowerType = Enums.BaseTowerType
type SummonPositionType = Enums.SummonPositionType
local StageSummonData = require(Data:WaitForChild("StageSummonData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local StatUtil = require(Shared:WaitForChild("Util"):WaitForChild("StatUtil"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local CostManager = require(Managers:WaitForChild("CostManager"))
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local CombatService = require(Services:WaitForChild("CombatService"))
local MovementService = require(Services:WaitForChild("MovementService"))
local UnitModelService = require(Services:WaitForChild("UnitModelService"))

export type TowerRecord = {
	UnitId: string,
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
local MAP_LOAD_TIMEOUT = 30
-- 타워 유닛이 서는 바닥 Y (월드 좌표). HRP Y = TOWER_STAND_SURFACE_Y + pivotToBottomOffset
local TOWER_STAND_SURFACE_Y = 5

local MAP_LOAD_FACTION_FOLDERS = { "RedFaction", "BlueFaction" }
local SUMMON_POSITION_FOLDER_NAME = "SummonPosition"

local FACTION_FOLDER_NAMES: { [TeamType]: string } = {
	Blue = "BlueFaction",
	Red = "RedFaction",
}

-- 팀별 소환 시 바라볼 방향 (Orientation.Y)
local TEAM_YAW_DEGREES: { [TeamType]: number } = {
	Blue = 0, -- Red 팀 방향
	Red = 180, -- Blue 팀 방향
}

InGameService.IsMatchActive = false
InGameService.CurrentStageId = ""
InGameService.MatchResult = nil :: MatchResult?

local towerRecords: { [string]: TowerRecord } = {}
local matchStartClock = 0
local matchTimerThread: thread? = nil
local statusLogThread: thread? = nil
local scheduledThreads: { thread } = {}
local isCallbackRegistered = false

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

local function getTowerObject(teamType: TeamType, baseTowerType: BaseTowerType, shouldWait: boolean?): Instance?
	local map = Workspace:FindFirstChild("Map")
	if map == nil then
		if shouldWait then
			map = Workspace:WaitForChild("Map", MAP_LOAD_TIMEOUT)
		end
		if map == nil then
			warn("[InGameService] Workspace.Map not found.")
			return nil
		end
	end

	local factionName = FACTION_FOLDER_NAMES[teamType]
	local factionFolder = map:FindFirstChild(factionName)
	if factionFolder == nil and shouldWait then
		factionFolder = map:WaitForChild(factionName, MAP_LOAD_TIMEOUT)
	end
	if factionFolder == nil then
		warn(`[InGameService] Workspace.Map.{factionName} not found.`)
		return nil
	end

	local towerObject = factionFolder:FindFirstChild(baseTowerType)
	if towerObject == nil and shouldWait then
		towerObject = factionFolder:WaitForChild(baseTowerType, MAP_LOAD_TIMEOUT)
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
			map = Workspace:WaitForChild("Map", MAP_LOAD_TIMEOUT)
		end
		if map == nil then
			warn("[InGameService] Workspace.Map not found.")
			return nil
		end
	end

	local summonFolder = map:FindFirstChild(SUMMON_POSITION_FOLDER_NAME)
	if summonFolder == nil and shouldWait then
		summonFolder = map:WaitForChild(SUMMON_POSITION_FOLDER_NAME, MAP_LOAD_TIMEOUT)
	end
	if summonFolder == nil then
		warn(`[InGameService] Workspace.Map.{SUMMON_POSITION_FOLDER_NAME} not found.`)
		return nil
	end

	local summonPart = summonFolder:FindFirstChild(summonPositionType)
	if summonPart == nil and shouldWait then
		summonPart = summonFolder:WaitForChild(summonPositionType, MAP_LOAD_TIMEOUT)
	end
	if summonPart == nil or not summonPart:IsA("BasePart") then
		warn(
			`[InGameService] Summon position part '{summonPositionType}' not found under {summonFolder:GetFullName()}.`
		)
		return nil
	end

	return summonPart
end

local function waitForInitialMap(): boolean
	local map = Workspace:WaitForChild("Map", MAP_LOAD_TIMEOUT)
	if map == nil then
		warn("[InGameService] Workspace.Map not loaded in time.")
		return false
	end

	for _, factionName in MAP_LOAD_FACTION_FOLDERS do
		local factionFolder = map:WaitForChild(factionName, MAP_LOAD_TIMEOUT)
		if factionFolder == nil then
			warn(`[InGameService] Workspace.Map.{factionName} not loaded in time.`)
			return false
		end

		for _, baseTowerType in {
			Enums.BaseTowerType.MainTower,
			Enums.BaseTowerType.LeftTower,
			Enums.BaseTowerType.RightTower,
		} do
			local towerObject = factionFolder:WaitForChild(baseTowerType, MAP_LOAD_TIMEOUT)
			if not isTowerObject(towerObject) then
				warn(`[InGameService] Tower object '{baseTowerType}' not loaded in time under {factionFolder:GetFullName()}.`)
				return false
			end
		end
	end

	-- Walk 유닛용 River/Bridge footprint 캐시 (맵 로드 후 1회)
	MovementService.bindWalkEnvironment(false)
	MovementService.bindPathNodes(false)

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

local function getMapGroundSurfaceY(standX: number, standZ: number): number
	-- SummonPosition 마커 Part 가 아닌 실제 지면을 Raycast 로 찾습니다.
	local rayOrigin = Vector3.new(standX, 200, standZ)
	local rayDirection = Vector3.new(0, -400, 0)

	local excludeInstances: { Instance } = {}
	local map = Workspace:FindFirstChild("Map")
	if map ~= nil then
		local summonFolder = map:FindFirstChild(SUMMON_POSITION_FOLDER_NAME)
		if summonFolder ~= nil then
			table.insert(excludeInstances, summonFolder)
		end
	end

	local unitsFolder = Workspace:FindFirstChild("Units")
	if unitsFolder ~= nil then
		table.insert(excludeInstances, unitsFolder)
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = excludeInstances

	local hit = Workspace:Raycast(rayOrigin, rayDirection, params)
	if hit ~= nil then
		return hit.Position.Y
	end

	return TOWER_STAND_SURFACE_Y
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

	-- publish 이후 호출을 전제로, Scale/조인트가 Workspace 에서 반영될 시간을 줍니다.
	if model:IsDescendantOf(Workspace) then
		task.wait()
	end

	model:PivotTo(buildUnitPlacementCFrame(Vector3.new(standX, surfaceY + 50, standZ), yawDegrees))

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

local function placeUnitOnGround(model: Model?, standX: number, standZ: number, yawDegrees: number)
	if model == nil then
		return
	end

	local surfaceY = getMapGroundSurfaceY(standX, standZ)
	alignUnitFeetToSurface(model, standX, standZ, surfaceY, yawDegrees)
end

local function getTowerUnitHp(unitId: string): number
	local levelStats = StatUtil.getUnitStats(unitId, Constants.Unit.TemporaryLevel)
	if levelStats ~= nil then
		return levelStats.Hp
	end

	local unitStats = UnitData.getUnit(unitId)
	if unitStats ~= nil then
		return unitStats.Hp
	end

	return DEFAULT_TOWER_HP
end

local function getUnitMoveType(unitId: string): Enums.MoveType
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
	print(`[InGameService] getCurrentWinningTeam: blueTowerCount: {blueTowerCount}, redTowerCount: {redTowerCount}`)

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

	safeCancelThread(statusLogThread)
	statusLogThread = nil

	for _, thread in scheduledThreads do
		safeCancelThread(thread)
	end
	table.clear(scheduledThreads)

	CostManager.stopMatch()
	-- Heartbeat 를 먼저 끊어 mid-tick 이 Idle 을 Moving 으로 덮어쓰지 않게 함
	CombatService.stop()
	CombatService.freezeAllUnitsIdle()

	if winner ~= nil then
		print(`[InGameService] Match ended. Winner: {winner} ({reason})`)
	else
		print(`[InGameService] Match ended in a draw. ({reason})`)
	end

	-- TODO: 승패 보상 지급, 결과 UI 알림(RemoteEvent), 로비 복귀 처리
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

local function handleUnitRemoved(unit: UnitManager.SpawnedUnit)
	local record = towerRecords[unit.Id]
	if record == nil then
		return
	end

	towerRecords[unit.Id] = nil

	-- 유닛이 제거되면 해당 타워 오브젝트도 제거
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
	stageId: string,
	entry: StageSummonData.StageSummonEntry,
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

	local instanceId = `{stageId}_{entry.TeamType}_{entry.BaseTowerType}_{index}`
	local towerHp = getTowerUnitHp(entry.UnitId)

	local model = UnitModelService.createUnitModel(entry.UnitId, instanceId)
	if model == nil then
		warn(`[InGameService] Failed to create tower unit model '{instanceId}'.`)
		return
	end

	-- Scale/악세서리가 확정된 뒤에 Y 를 맞춰야 Scale=2 에서도 파묻히지 않습니다.
	UnitModelService.publishUnitModel(model)
	placeUnitOnTower(model, towerObject, TEAM_YAW_DEGREES[entry.TeamType])

	local spawnPosition = getTowerStandPosition(towerObject)

	local spawnedUnit = UnitManager.SpawnUnit({
		InstanceId = instanceId,
		UnitType = entry.UnitId,
		Position = spawnPosition,
		MaxHealth = towerHp,
		MoveType = Enums.MoveType.Fix,
		TeamType = entry.TeamType,
		Model = model,
		CollisionRadius = getTowerCollisionRadius(towerObject),
	})

	if spawnedUnit == nil then
		warn(`[InGameService] Failed to spawn tower unit '{instanceId}'.`)
		model:Destroy()
		return
	end

	towerRecords[instanceId] = {
		UnitId = instanceId,
		TeamType = entry.TeamType,
		BaseTowerType = entry.BaseTowerType,
		TowerObject = towerObject,
	}
end

local function spawnStageUnit(
	stageId: string,
	entry: StageSummonData.StageSummonEntry,
	index: number,
	shouldWaitForMap: boolean?
)
	local summonPositionType = entry.SummonPositionType
	if summonPositionType == nil then
		warn(`[InGameService] Stage unit summon #{index} in '{stageId}' is missing SummonPositionType.`)
		return
	end

	local summonPart = getSummonPositionPart(summonPositionType :: SummonPositionType, shouldWaitForMap)
	if summonPart == nil then
		return
	end

	local instanceId = `{stageId}_{entry.TeamType}_Unit_{summonPositionType}_{index}`
	local model = UnitModelService.createUnitModel(entry.UnitId, instanceId)
	if model == nil then
		warn(`[InGameService] Failed to create stage unit model '{instanceId}'.`)
		return
	end

	UnitModelService.publishUnitModel(model)

	local standX = summonPart.Position.X
	local standZ = summonPart.Position.Z
	placeUnitOnGround(model, standX, standZ, TEAM_YAW_DEGREES[entry.TeamType])

	local spawnedUnit = UnitManager.SpawnUnit({
		InstanceId = instanceId,
		UnitType = entry.UnitId,
		Position = model:GetPivot().Position,
		MaxHealth = getTowerUnitHp(entry.UnitId),
		MoveType = getUnitMoveType(entry.UnitId),
		TeamType = entry.TeamType,
		Model = model,
	})

	if spawnedUnit == nil then
		warn(`[InGameService] Failed to spawn stage unit '{instanceId}'.`)
		model:Destroy()
	end
end

local function dispatchStageSummon(
	stageId: string,
	entry: StageSummonData.StageSummonEntry,
	index: number,
	shouldWaitForMap: boolean?
)
	if entry.BaseTowerType == Enums.BaseTowerType.Unit then
		spawnStageUnit(stageId, entry, index, shouldWaitForMap)
	elseif entry.BaseTowerType == Enums.BaseTowerType.NormalTower then
		warn(
			`[InGameService] Stage summon #{index} in '{stageId}' uses NormalTower; that type is for mid-match placement only.`
		)
	else
		spawnTowerUnit(stageId, entry, index, shouldWaitForMap)
	end
end

function InGameService.init(stageId: string)
	InGameService.CurrentStageId = stageId
	InGameService.MatchResult = nil
	table.clear(towerRecords)

	local summons = StageSummonData.getStageSummons(stageId)
	if summons == nil then
		warn(`[InGameService] Stage '{stageId}' has no summon data.`)
		return
	end

	if not isCallbackRegistered then
		UnitManager.onUnitRemoved(handleUnitRemoved)
		isCallbackRegistered = true
	end

	InGameService.IsMatchActive = true
	CombatService.setEnabled(true)
	CombatService.start()

	local immediateSummons: { { Entry: StageSummonData.StageSummonEntry, Index: number } } = {}
	local delayedSummons: { { Entry: StageSummonData.StageSummonEntry, Index: number } } = {}

	for index, entry in summons do
		if entry.SummonSec <= 0 then
			table.insert(immediateSummons, { Entry = entry, Index = index })
		else
			table.insert(delayedSummons, { Entry = entry, Index = index })
		end
	end

	local mapReady = waitForInitialMap()
	if mapReady and #immediateSummons > 0 then
		for _, summon in immediateSummons do
			dispatchStageSummon(stageId, summon.Entry, summon.Index, false)
		end
	end

	matchStartClock = os.clock()
	CostManager.startMatch()

	for _, summon in delayedSummons do
		local summonEntry = summon.Entry
		local summonIndex = summon.Index
		local thread = task.delay(summonEntry.SummonSec, function()
			if InGameService.IsMatchActive then
				dispatchStageSummon(stageId, summonEntry, summonIndex, true)
			end
		end)
		table.insert(scheduledThreads, thread)
	end

	matchTimerThread = task.delay(Constants.Match.DurationSeconds, evaluateTimeUp)
	startStatusLogging()

	print(`[InGameService] Match started. Stage: {stageId} ({Constants.Match.DurationSeconds}s)`)
end

function InGameService.getRemainingSeconds(): number
	if not InGameService.IsMatchActive then
		return 0
	end

	return math.max(0, Constants.Match.DurationSeconds - (os.clock() - matchStartClock))
end

function InGameService.getMatchResult(): MatchResult?
	return InGameService.MatchResult
end

return InGameService
