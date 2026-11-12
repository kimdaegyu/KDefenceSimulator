--!strict
--[[
	InGameService
	단일 전장(GameplayCore) 매치를 제어합니다. Red MainTower 파괴 시 승리,
	Blue MainTower 파괴 또는 제한 시간 종료 시 패배합니다.
	일반 모드는 5분, 나이트·이벤트는 7분, 레이드는 3분입니다.
	일반 모드에서 보스 스테이지는 Red 타워와 보스를 모두 쓰러뜨려야 승리합니다.
	레이드는 Blue/Red MainTower 를 쓰지 않습니다. BossPosition 의 보스를 제한 시간 안에 처치하면 승리합니다.
	참가 유저의 타워가 모두 파괴되거나 제한 시간이 끝나면 패배합니다.
]]

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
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
local Enums = require(Shared:WaitForChild("Enums"))
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local ElementDungeonProgress = require(Shared:WaitForChild("ElementDungeonProgress"))
local MapLayoutUtil = require(Util:WaitForChild("MapLayoutUtil"))
local PlacementGeometryUtil = require(Util:WaitForChild("PlacementGeometryUtil"))
local DeckDataUtil = require(Util:WaitForChild("DeckDataUtil"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local StatUtil = require(Util:WaitForChild("StatUtil"))
local UnitModelBuilder = require(Util:WaitForChild("UnitModelBuilder"))
local AreaSummonData = require(Data:WaitForChild("AreaSummonData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local AreaData = require(Data:WaitForChild("AreaData"))
local BossGradeData = require(Data:WaitForChild("BossGradeData"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))
local BossRules = require(Util:WaitForChild("BossRules"))
local RaidLayout = require(Util:WaitForChild("RaidLayout"))
local AccountLevelData = require(Data:WaitForChild("AccountLevelData"))
local UnitData = require(Data:WaitForChild("UnitData"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local CostManager = require(Managers:WaitForChild("CostManager"))
local DeckManager = require(Managers:WaitForChild("DeckManager"))
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local CombatService = require(Services:WaitForChild("CombatService"))
local ProjectileService = require(Services:WaitForChild("ProjectileService"))
local StatusEffectService = require(Services:WaitForChild("StatusEffectService"))
local MovementService = require(Services:WaitForChild("MovementService"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local DialogueCueService = require(Services:WaitForChild("DialogueCueService"))
local DailyRewardService = require(Services:WaitForChild("DailyRewardService"))
local AreaRewardService = require(Services:WaitForChild("AreaRewardService"))
local StageClearGoldService = require(Services:WaitForChild("StageClearGoldService"))
local ElementDungeonRewardService = require(Services:WaitForChild("ElementDungeonRewardService"))
local RaidRewardService = require(Services:WaitForChild("RaidRewardService"))
local UnitModelService = require(Services:WaitForChild("UnitModelService"))
local AreaVisualService = require(Services:WaitForChild("AreaVisualService"))
local RaidFocusService = require(Services:WaitForChild("RaidFocusService"))
local RaidMatchService = require(Services:WaitForChild("RaidMatchService"))
local RaidSettlementService = require(Services:WaitForChild("RaidSettlementService"))
local RaidSettlementRules = require(Shared:WaitForChild("RaidSettlementRules"))
local SmartSummonConfig = require(Services:WaitForChild("SmartSummonConfig"))
local SmartSummonPolicy = require(Services:WaitForChild("SmartSummonPolicy"))
local SmartSummonService = require(Services:WaitForChild("SmartSummonService"))
local StageUnitSpawnService = require(Services:WaitForChild("StageUnitSpawnService"))
local LoadingGateService = require(Services:WaitForChild("LoadingGateService"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))
local AnalyticsEventService = require(Services:WaitForChild("AnalyticsEventService"))

type TeamType = Enums.TeamType
type MatchPhase = Enums.MatchPhase
export type TowerRecord = {
	UnitId: number,
	TeamType: TeamType,
	TowerObject: Instance,
	OwnerUserId: number?,
	RaidSlot: number?,
}
export type MatchResult = { Winner: TeamType?, Reason: string }

local InGameService = {}
InGameService.IsMatchActive = false
InGameService.CurrentAreaId = 0
InGameService.CurrentStage = 0
InGameService.MatchResult = nil :: MatchResult?

local MATCH_STATE_NAME = "MatchState"
local MATCH_EARNED_STARS_ATTRIBUTE = "MatchEarnedStars"
local ANIM_PRELOAD_READY_REMOTE_NAME = "AnimationPreloadReady"
local PRESENTATION_PAUSE_REMOTE_NAME = "PresentationPause"
local ANIM_PRELOAD_READY_ATTRIBUTE = "AnimPreloadReady"
local UNIT_MODEL_PRELOAD_READY_ATTRIBUTE = "UnitModelPreloadReady"
local UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE = "UnitModelPreloadCount"
local TOWER_STAND_SURFACE_Y = 5
local DEFAULT_TOWER_HP = 1000
local animationPreloadReadyPlayers: { [Player]: boolean } = {}
local towerRecords: { [number]: TowerRecord } = {}
local blueTowerDamaged = false
local scheduledThreads: { thread } = {}
local matchTimerThread: thread? = nil
local prepCountdownThread: thread? = nil
local matchStartClock = 0
local simulationPauseOffset = 0
local simulationPauseBegan: number? = nil
local simulationPauseBeganUnix: number? = nil
local presentationHolds: { [Player]: boolean } = {}
local currentAreaStageEntry: AreaStageData.AreaStageEntry? = nil
local callbackRegistered = false
local listenerRegistered = false
local isMapPrepared = false
local matchToken = 0
-- 서버 간에도 겹치지 않는 매치 식별자. 같은 매치의 클리어 보상 중복 지급을 막는 데 씁니다.
local matchId = ""
local smartSummonBlockReason: string? = nil
local bossRequired = false
local raidMatch = false
local raidClockArmed = false
local raidCharacterConnections: { RBXScriptConnection } = {}
local raidCharacterHoldSerial: { [Player]: number } = {}
-- 레이드 파티 예약 서버 매치인지. 슬롯은 도착 순서가 아니라 출발 명단 슬롯을 씁니다.
local raidPartyMatch = false
-- 이번 매치에서 이미 타워를 만든 레이드 슬롯. 늦은 도착·재접속에도 슬롯마다 한 번만 만듭니다.
local raidTowerSpawnedSlots: { [number]: boolean } = {}
local raidTowersPlaced = false
local raidCharacterBound: { [Player]: boolean } = {}
local bossGradeId = 0
local bossUnitType = 0
local bossArmed = false
type PreparedBoss = {
	Id: number,
	Index: number,
	Model: Model,
}

local bossIds: { [number]: boolean } = {}
local bossDefeated = false
local redTowerDestroyed = false
local blueBossMarchConnection: RBXScriptConnection? = nil
local bossSpawnThread: thread? = nil
local bossCalloutSerial = 0
local bossPreparedModels: { PreparedBoss } = {}
local bossPrepareCancelled = false
local bossPrepareFinished = false
local bossPrepareGeneration = 0
local discardPreparedBoss: () -> ()
local onRaidPartyArrival: (Player, boolean) -> ()
local noteUnitHealth: (UnitManager.SpawnedUnit) -> ()
local beginBossCallout: () -> ()
local spawnBoss: (number, { PreparedBoss }, boolean?) -> ()

local function safeCancel(thread: thread?)
	if thread ~= nil and coroutine.running() ~= thread then
		pcall(task.cancel, thread)
	end
end

local endMatch: (TeamType?, string) -> ()

local function simulationNow(): number
	local clock = os.clock()
	if simulationPauseBegan ~= nil then
		return simulationPauseBegan - simulationPauseOffset
	end
	return clock - simulationPauseOffset
end

local function getMatchDurationSeconds(): number
	local areaId = InGameService.CurrentAreaId
	local area = if areaId ~= nil then AreaData.getArea(areaId) else nil
	local areaType = if area ~= nil then area.AreaType else nil
	return Constants.getMatchDurationSeconds(areaType)
end

local function isRaidTimerWaiting(): boolean
	return raidMatch and not raidClockArmed
end

local function elapsedCombatSeconds(): number
	if isRaidTimerWaiting() then
		return 0
	end
	return simulationNow() - matchStartClock
end

local function remainingMatchSeconds(): number
	return math.max(0, getMatchDurationSeconds() - elapsedCombatSeconds())
end

local function armMatchTimer(token: number)
	safeCancel(matchTimerThread)
	matchTimerThread = nil
	if not InGameService.IsMatchActive or simulationPauseBegan ~= nil or isRaidTimerWaiting() then
		return
	end
	local remaining = remainingMatchSeconds()
	matchTimerThread = task.delay(remaining, function()
		if token ~= matchToken or simulationPauseBegan ~= nil then
			return
		end
		endMatch(Enums.TeamType.Red, "TimeUp: Blue defeated")
	end)
end

local function waitWhilePresentationPaused(token: number): number
	if simulationPauseBegan == nil then
		return 0
	end
	local started = TimeUtil.getCurrentUnixTime()
	while simulationPauseBegan ~= nil and token == matchToken do
		task.wait(0.05)
	end
	if token ~= matchToken then
		return 0
	end
	return math.max(0, TimeUtil.getCurrentUnixTime() - started)
end

local function ensureMatchState(): Folder
	local state = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if state ~= nil and state:IsA("Folder") then
		return state
	end
	local folder = Instance.new("Folder")
	folder.Name = MATCH_STATE_NAME
	folder.Parent = ReplicatedStorage
	folder:SetAttribute("AreaId", 0)
	folder:SetAttribute("Stage", 0)
	folder:SetAttribute("IsMatchActive", false)
	folder:SetAttribute("MatchStartUnix", 0)
	folder:SetAttribute("MatchEndUnix", 0)
	folder:SetAttribute("MatchPrepStartUnix", 0)
	folder:SetAttribute("Winner", "")
	folder:SetAttribute("MatchResultPhase", "")
	folder:SetAttribute("MatchPhase", Enums.MatchPhase.Ended)
	folder:SetAttribute("CurrentMapPhase", 0)
	folder:SetAttribute("StartedMapPhases", "")
	folder:SetAttribute("IsMapPhaseActive", false)
	folder:SetAttribute("EnergyRegenActive", false)
	folder:SetAttribute("EnergyGetSec", 1)
	folder:SetAttribute("PresentationPaused", false)
	folder:SetAttribute("PausedRemainingSeconds", 0)
	folder:SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, false)
	folder:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, false)
	folder:SetAttribute(UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE, 0)
	folder:SetAttribute("LoadingApproved", false)
	folder:SetAttribute("MatchGeneration", 0)
	folder:SetAttribute("BossCalloutToken", 0)
	folder:SetAttribute("BossCalloutStart", 0)
	folder:SetAttribute("BossCalloutPaused", 0)
	folder:SetAttribute("BossCalloutPauseBegan", 0)
	folder:SetAttribute("RaidLayoutReady", false)
	return folder
end

local function publishMapActive(active: boolean)
	local state = ensureMatchState()
	state:SetAttribute("CurrentMapPhase", if active then 1 else 0)
	state:SetAttribute("StartedMapPhases", if active then "1" else "")
	state:SetAttribute("IsMapPhaseActive", active)
	PlacementGeometryUtil.invalidateCaches()
end

local function publishMatchState(active: boolean, remainingSeconds: number?)
	local state = ensureMatchState()
	state:SetAttribute("AreaId", InGameService.CurrentAreaId)
	state:SetAttribute("IsMatchActive", active)
	if active and remainingSeconds ~= nil then
		local now = TimeUtil.getCurrentUnixTime()
		state:SetAttribute("MatchStartUnix", now)
		state:SetAttribute("MatchEndUnix", now + math.max(0, remainingSeconds))
	else
		state:SetAttribute("MatchStartUnix", 0)
		state:SetAttribute("MatchEndUnix", 0)
	end
end

local function presentationHoldCount(): number
	local count = 0
	for _, held in presentationHolds do
		if held then
			count += 1
		end
	end
	return count
end

local function beginPresentationPause()
	if simulationPauseBegan ~= nil then
		return
	end
	simulationPauseBegan = os.clock()
	simulationPauseBeganUnix = TimeUtil.getCurrentUnixTime()
	local state = ensureMatchState()
	local remaining = if InGameService.IsMatchActive then remainingMatchSeconds() else 0
	state:SetAttribute("PausedRemainingSeconds", remaining)
	state:SetAttribute("PresentationPaused", true)
	safeCancel(matchTimerThread)
	matchTimerThread = nil
	CostManager.setSimulationPaused(true)
end

local function endPresentationPause()
	if simulationPauseBegan == nil or simulationPauseBeganUnix == nil then
		simulationPauseBegan = nil
		simulationPauseBeganUnix = nil
		ensureMatchState():SetAttribute("PresentationPaused", false)
		return
	end
	local elapsedClock = math.max(0, os.clock() - simulationPauseBegan)
	local elapsedUnix = math.max(0, TimeUtil.getCurrentUnixTime() - simulationPauseBeganUnix)
	simulationPauseOffset += elapsedClock
	simulationPauseBegan = nil
	simulationPauseBeganUnix = nil
	ProjectileService.shiftImpactTimes(elapsedUnix)
	StatusEffectService.shiftTimes(elapsedUnix)
	CostManager.setSimulationPaused(false)
	local state = ensureMatchState()
	state:SetAttribute("PresentationPaused", false)
	if InGameService.IsMatchActive and not isRaidTimerWaiting() then
		publishMatchState(true, remainingMatchSeconds())
		armMatchTimer(matchToken)
	end
end

local function setPresentationHold(player: Player, paused: boolean)
	local phase = ensureMatchState():GetAttribute("MatchPhase")
	if paused and phase ~= Enums.MatchPhase.Preparation and phase ~= Enums.MatchPhase.Playing then
		return
	end
	local wasPaused = presentationHoldCount() > 0
	if paused then
		presentationHolds[player] = true
	else
		presentationHolds[player] = nil
	end
	local isPaused = presentationHoldCount() > 0
	if isPaused and not wasPaused then
		beginPresentationPause()
	elseif wasPaused and not isPaused then
		endPresentationPause()
	end
end

local function registerListeners()
	if listenerRegistered then return end
	listenerRegistered = true
	CombatService.setHealthChangedListener(function(unit)
		if not blueTowerDamaged and unit.MaxHealth > 0 and unit.Health < unit.MaxHealth then
			local record = towerRecords[unit.Id]
			if record ~= nil and record.TeamType == Enums.TeamType.Blue then
				blueTowerDamaged = true
			end
		end
		noteUnitHealth(unit)
	end)
	local remote = Instance.new("RemoteEvent")
	remote.Name = ANIM_PRELOAD_READY_REMOTE_NAME
	remote.Parent = ensureMatchState()
	remote.OnServerEvent:Connect(function(player: Player)
		animationPreloadReadyPlayers[player] = true
	end)
	local pauseRemote = Instance.new("RemoteEvent")
	pauseRemote.Name = PRESENTATION_PAUSE_REMOTE_NAME
	pauseRemote.Parent = ensureMatchState()
	pauseRemote.OnServerEvent:Connect(function(player: Player, paused: unknown)
		if typeof(paused) ~= "boolean" then
			return
		end
		setPresentationHold(player, paused)
	end)
	RaidMatchService.onArrival(function(player: Player, firstTime: boolean)
		-- 다른 PlayerAdded 처리(팀·에너지·덱)가 먼저 끝나도록 한 프레임 미룹니다.
		task.defer(onRaidPartyArrival, player, firstTime)
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		animationPreloadReadyPlayers[player] = nil
		raidCharacterBound[player] = nil
		raidCharacterHoldSerial[player] = (raidCharacterHoldSerial[player] or 0) + 1
		if raidMatch then
			-- 이탈은 전투를 끝내지 않습니다. 주시 대상이면 다음 유효 대상으로 넘깁니다.
			RaidFocusService.setAbsent(player.UserId, true)
		end
		setPresentationHold(player, false)
		task.defer(function()
			if #Players:GetPlayers() == 0 then
				SmartSummonService.stop(matchToken)
				for _, thread in scheduledThreads do
					safeCancel(thread)
				end
				table.clear(scheduledThreads)
			end
		end)
	end)
end

local function areMatchPreloadsReady(): boolean
	local state = ensureMatchState()
	if state:GetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE) ~= true then
		return false
	end

	local players = Players:GetPlayers()
	if #players == 0 then
		return false
	end

	for _, player in players do
		if not animationPreloadReadyPlayers[player] then
			return false
		end
	end

	return true
end

local function waitForMatchPreload(deadline: number)
	while os.clock() < deadline do
		if areMatchPreloadsReady() then
			break
		end
		task.wait()
	end
end

local function addPreloadUnitId(unitIds: { number }, seen: { [number]: boolean }, unitId: number)
	if unitId <= 0 or seen[unitId] then
		return
	end

	seen[unitId] = true
	table.insert(unitIds, unitId)
end

local function collectMatchPreloadUnitIds(_areaId: number, stageEntry: AreaStageData.AreaStageEntry?, blueTowerId: number, redTowerId: number): { number }
	local unitIds: { number } = {}
	local seen: { [number]: boolean } = {}

	-- AreaSummonDataSheet 시간표 유닛 소환은 보류합니다. 해당 유닛 프리로드도 사용하지 않습니다.
	--[[
	for _, unitId in AreaSummonData.getAllUnitIds(_areaId) do
		addPreloadUnitId(unitIds, seen, unitId)
	end
	]]
	addPreloadUnitId(unitIds, seen, redTowerId)
	addPreloadUnitId(unitIds, seen, blueTowerId)
	if stageEntry ~= nil then
		addPreloadUnitId(unitIds, seen, stageEntry.RedTower)
		for _, summon in stageEntry.SummonUnits do
			addPreloadUnitId(unitIds, seen, summon.UnitId)
		end
		-- 보스는 등장 직후 바로 걷습니다. 클립과 모델을 로딩 중에 받아야 첫 이동이 T-Pose 로 보이지 않습니다.
		if stageEntry.BossId > 0 then
			addPreloadUnitId(unitIds, seen, stageEntry.BossId)
		end
	end

	for _, player in Players:GetPlayers() do
		local playerData = PlayerDataService.get(player)
		if playerData == nil then
			playerData = PlayerDataService.waitFor(player, 2)
		end
		if playerData ~= nil then
			for _, unitId in DeckDataUtil.getDeckUnitIds(playerData.Deck) do
				addPreloadUnitId(unitIds, seen, unitId)
			end
		end
	end

	return unitIds
end

local function waitForMap(): boolean
	local deadline = os.clock() + Constants.Match.MapLoadTimeoutSeconds
	while os.clock() < deadline do
		local core = MapLayoutUtil.getPhaseFolder(1)
		if core ~= nil
			and MapLayoutUtil.getGroundPart(1) ~= nil
			and MapLayoutUtil.getTower(1, Enums.TeamType.Red) ~= nil
			and MapLayoutUtil.getTower(1, Enums.TeamType.Blue) ~= nil
			and MapLayoutUtil.getTeamSummonPositionPart(1, Enums.TeamType.Red) ~= nil
			and MapLayoutUtil.getTeamSummonPositionPart(1, Enums.TeamType.Blue) ~= nil
		then
			MovementService.bindWalkEnvironment(false)
			PlacementGeometryUtil.invalidateCaches()
			return true
		end
		task.wait(0.1)
	end
	warn("[InGameService] Workspace.Map.GameplayCore (Ground, RedFaction/BlueFaction MainTower·SummonPosition) 준비 시간이 초과되었습니다.")
	return false
end

local function getTowerLevel(teamType: TeamType): number
	if teamType == Enums.TeamType.Red then
		return if currentAreaStageEntry ~= nil then currentAreaStageEntry.TowerTier else Constants.Unit.DefaultLevel
	end
	for _, player in Players:GetPlayers() do
		local data = PlayerDataService.get(player)
		if data ~= nil then return TowerTierUtil.getTowerTier(data) end
	end
	return Constants.Unit.DefaultLevel
end

local function stageEnergyGetRate(): number
	local entry = currentAreaStageEntry
	if entry == nil or entry.EnergyGetRate <= 0 then
		return 1
	end

	return entry.EnergyGetRate
end

local function resolvePlayerEnergyGetSec(): number
	for _, player in Players:GetPlayers() do
		local data = PlayerDataService.get(player)
		if data == nil then
			data = PlayerDataService.waitFor(player, 2)
		end
		if data ~= nil then
			return TowerTierUtil.getEnergyGetSec(data)
		end
	end

	local fallbackTier = AccountLevelData.getLevel(1)
	if fallbackTier == nil then
		error("[InGameService] TowerTierDataSheet 에 에너지 충전 시간이 없습니다.")
	end

	return fallbackTier.EnergyGetSec
end

local function resolveStageEnergyGetSec(towerTier: number): number
	local row = AccountLevelData.getLevel(towerTier)
	if row == nil then
		error(`[InGameService] TowerTier '{towerTier}' 의 EnergyGetSec 가 TowerTierDataSheet 에 없습니다.`)
	end

	return row.EnergyGetSec * stageEnergyGetRate()
end

local function getUnitLevel(unitId: number, teamType: TeamType): number
	if teamType == Enums.TeamType.Red then
		if currentAreaStageEntry ~= nil then
			local level = AreaStageData.getSummonLevel(currentAreaStageEntry, unitId)
			if level ~= nil then
				return level
			end
		end
		return Constants.Unit.DefaultLevel
	end
	for _, player in Players:GetPlayers() do
		local data = PlayerDataService.get(player)
		if data ~= nil then return TowerTierUtil.getUnitLevel(data, unitId) end
	end
	return Constants.Unit.DefaultLevel
end

local function getHp(unitId: number, level: number): number
	local stats = StatUtil.resolveCombatStats(unitId, level)
	return if stats ~= nil then stats.Hp else DEFAULT_TOWER_HP
end

local function getCFrame(instance: Instance): CFrame?
	if instance:IsA("BasePart") then return instance.CFrame end
	if instance:IsA("Model") then return instance:GetPivot() end
	return nil
end

local function setCFrame(instance: Instance, cframe: CFrame)
	if instance:IsA("BasePart") then instance.CFrame = cframe elseif instance:IsA("Model") then instance:PivotTo(cframe) end
end

local function getTowerRadius(tower: Instance): number
	if tower:IsA("BasePart") then return math.max(tower.Size.X, tower.Size.Z) * 0.5 end
	local _, size = (tower :: Model):GetBoundingBox()
	return math.max(size.X, size.Z) * 0.5
end

local function getTowerPosition(tower: Instance): Vector3
	local cframe = getCFrame(tower)
	assert(cframe ~= nil, "Tower must be a BasePart or Model")
	return Vector3.new(cframe.Position.X, TOWER_STAND_SURFACE_Y, cframe.Position.Z)
end

local function getSurfaceY(tower: Instance, position: Vector3): number
	local fallback: number
	if tower:IsA("BasePart") then
		fallback = tower.Position.Y + tower.Size.Y * 0.5
	else
		local bounds, size = (tower :: Model):GetBoundingBox()
		fallback = bounds.Position.Y + size.Y * 0.5
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { tower }
	local hit = Workspace:Raycast(Vector3.new(position.X, fallback + 50, position.Z), Vector3.new(0, -150, 0), params)
	return if hit ~= nil then hit.Position.Y else fallback
end

local function placeTowerUnit(model: Model, tower: Instance, yaw: number)
	local position = getTowerPosition(tower)
	local surfaceY = getSurfaceY(tower, position)
	UnitModelService.publishUnitModel(model, position.X, position.Z, yaw, surfaceY)
	local pivot = model:GetPivot()
	model:PivotTo(CFrame.new(position.X, pivot.Position.Y, position.Z) * CFrame.Angles(0, math.rad(yaw), 0))
end

local function bossMarchGoal(): Vector3?
	if not raidMatch and not redTowerDestroyed then
		return nil
	end
	for id in bossIds do
		local boss = UnitManager.getUnit(id)
		if boss ~= nil and boss.Health > 0 then
			return boss.Position
		end
	end
	return nil
end

local function redirectBlueUnitsToBoss(goal: Vector3)
	for _, unit in UnitManager.AliveUnits do
		if unit.TeamType ~= Enums.TeamType.Blue or unit.Health <= 0 then
			continue
		end
		local moveType = unit.MoveType
		if moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix then
			continue
		end
		MovementService.setUnitMarchGoal(unit.Id, goal)
	end
end

local function stopBlueBossMarch()
	local connection = blueBossMarchConnection
	blueBossMarchConnection = nil
	if connection ~= nil then
		connection:Disconnect()
	end
end

local function beginBlueBossMarch()
	local goal = bossMarchGoal()
	if goal == nil then
		return
	end
	redirectBlueUnitsToBoss(goal)
	if blueBossMarchConnection ~= nil then
		return
	end
	-- 보스가 움직이면 Blue 진군 목표를 현재 좌표로 다시 맞춥니다.
	-- 레이드는 전투 시작부터, 그 외 전장은 레드 타워가 없는 동안 유지합니다.
	blueBossMarchConnection = RunService.Heartbeat:Connect(function()
		local liveGoal = bossMarchGoal()
		if liveGoal == nil or not InGameService.IsMatchActive then
			stopBlueBossMarch()
			return
		end
		redirectBlueUnitsToBoss(liveGoal)
	end)
end

local function assignMarchGoal(unitId: number, teamType: TeamType)
	if teamType == Enums.TeamType.Blue then
		local liveBoss = bossMarchGoal()
		if liveBoss ~= nil then
			MovementService.setUnitMarchGoal(unitId, liveBoss)
			return
		end
	end
	local target = MapLayoutUtil.getTowerPosition(1, Enums.getOpposingTeamType(teamType))
	if target ~= nil then MovementService.setUnitMarchGoal(unitId, target) end
end

local function collapseTower(target: Instance)
	local start = getCFrame(target)
	if start == nil then return end
	for _, descendant in target:GetDescendants() do
		if descendant:IsA("BasePart") then descendant.Anchored = true; descendant.CanCollide = false; descendant.CanTouch = false end
	end
	local startTime = os.clock()
	local connection: RBXScriptConnection? = nil
	connection = RunService.Heartbeat:Connect(function()
		if target.Parent == nil then
			if connection then
				connection:Disconnect()
			end
			return
		end
		local alpha = math.clamp((os.clock() - startTime) / IngameConstants.TowerCollapse.DurationSeconds, 0, 1)
		setCFrame(target, CFrame.new(start.Position.X, start.Position.Y + (IngameConstants.TowerCollapse.TargetY - start.Position.Y) * alpha, start.Position.Z) * (start - start.Position))
		if alpha >= 1 and connection then connection:Disconnect() end
	end)
end

function discardPreparedBoss()
	bossPrepareGeneration += 1
	bossPrepareCancelled = true
	bossPrepareFinished = true
	local prepared = bossPreparedModels
	bossPreparedModels = {}
	for _, entry in prepared do
		UnitModelService.destroyUnitModel(entry.Model)
	end
end

endMatch = function(winner: TeamType?, reason: string)
	if not InGameService.IsMatchActive then return end
	RaidFocusService.stop()
	-- 마지막 타격은 이미 반영되어 있습니다. 집계를 지우기 전에 승리 시점 피해를 고정합니다.
	local raidDamageService = require(script.Parent:WaitForChild("RaidDamageService"))
	local raidDamageSnapshot = raidDamageService.snapshot()
	raidDamageService.stop(false)
	if raidPartyMatch then
		RaidMatchService.markEnded(if winner == Enums.TeamType.Blue then "Victory" else "Defeat")
	end
	SmartSummonService.stop(matchToken)
	local remaining = InGameService.getRemainingSeconds()
	InGameService.IsMatchActive = false
	InGameService.MatchResult = { Winner = winner, Reason = reason }
	safeCancel(matchTimerThread); matchTimerThread = nil
	safeCancel(bossSpawnThread); bossSpawnThread = nil
	stopBlueBossMarch()
	discardPreparedBoss()
	for _, thread in scheduledThreads do safeCancel(thread) end
	table.clear(scheduledThreads)
	CostManager.stopMatch(); DeckManager.clearMatch(); CombatService.stop(); CombatService.freezeAllUnitsIdle()
	local botModule = script.Parent:FindFirstChild("RaidBotService")
	if botModule ~= nil and botModule:IsA("ModuleScript") then
		local raidBots = require(botModule) :: { stop: () -> () }
		raidBots.stop()
	end
	simulationPauseBegan = nil
	simulationPauseBeganUnix = nil
	table.clear(presentationHolds)
	CostManager.setSimulationPaused(false)
	local state = ensureMatchState()
	state:SetAttribute("PresentationPaused", false)
	state:SetAttribute("MatchPhase", Enums.MatchPhase.Ended)
	state:SetAttribute("Winner", winner or "")
	state:SetAttribute("MatchResultPhase", "Result")
	publishMapActive(false)
	publishMatchState(false)
	if winner == Enums.TeamType.Blue then
		local areaId = InGameService.CurrentAreaId
		local stage = InGameService.CurrentStage
		local area = AreaData.getArea(areaId)
		local isElementDungeon = area ~= nil and area.AreaType == Enums.AreaType.Element
		local isRaid = area ~= nil and area.AreaType == Enums.AreaType.Raid
		if isElementDungeon then
			-- 전투 중 월요일이 지나도, 이 승리 확정 시각의 주차로 한 번만 귀속합니다.
			local victoryUnix = TimeUtil.getCurrentUnixTime()
			for _, player in Players:GetPlayers() do
				if player:GetAttribute("EntryAdmitted") == true and player:GetAttribute("TeamType") == Enums.TeamType.Blue then
					player:SetAttribute(MATCH_EARNED_STARS_ATTRIBUTE, AreaStageStars.formatEarnedStarsAttribute({ 1 }))
					ElementDungeonRewardService.grantAfterVictory(player, areaId, stage, matchId, victoryUnix)
				end
			end
		elseif isRaid then
			-- 대상은 출발 명단 중 누적 실제 피해 1 이상. 타워 파괴·이탈·끊김 뒤의 남은 유닛 피해도 포함됩니다.
			-- 미정산 기록을 먼저 저장소에 써서, 이 서버가 곧 꺼져도 로비 복귀 시 지급할 수 있게 합니다.
			local victoryUnix = TimeUtil.getCurrentUnixTime()
			local rosterSet = if raidPartyMatch then RaidMatchService.rosterSet() else nil
			local eligible = RaidSettlementRules.eligibleFromSnapshot(raidDamageSnapshot, rosterSet)
			if raidPartyMatch then
				RaidSettlementService.recordVictory(matchId, areaId, stage, victoryUnix, eligible)
			end
			for _, player in Players:GetPlayers() do
				if player:GetAttribute("EntryAdmitted") == true and player:GetAttribute("TeamType") == Enums.TeamType.Blue then
					player:SetAttribute(MATCH_EARNED_STARS_ATTRIBUTE, AreaStageStars.formatEarnedStarsAttribute({ 1 }))
					local damage = eligible[player.UserId]
					if damage ~= nil then
						task.spawn(RaidSettlementService.settleConnected, player, matchId, areaId, stage, damage, victoryUnix, function(result)
							RaidRewardService.publishResult(player, result, false)
						end)
					else
						RaidRewardService.publishResult(player, RaidRewardService.emptyResult(), true)
					end
				end
			end
		else
			DailyRewardService.grantOnStageClear()
			local stars = AreaStageStars.evaluateEarnedStars({
				RemainingSeconds = remaining,
				TowerUndamaged = not blueTowerDamaged,
			})
			for _, player in Players:GetPlayers() do
				if player:GetAttribute("EntryAdmitted") == true and player:GetAttribute("TeamType") == Enums.TeamType.Blue then
					player:SetAttribute(MATCH_EARNED_STARS_ATTRIBUTE, AreaStageStars.formatEarnedStarsAttribute(stars))
					DialogueCueService.noteStageClear(player, areaId, stage)
					AreaRewardService.grantAfterStageClear(player, areaId, stage, stars)
					StageClearGoldService.grantAfterStageClear(player, areaId, stage, matchId)
				end
			end
		end
	end
	local reported, reportError = pcall(function()
		local area = AreaData.getArea(InGameService.CurrentAreaId)
		if area == nil or area.AreaType ~= Enums.AreaType.Normal then
			return
		end
		local resultName = if winner == Enums.TeamType.Blue then "Win" elseif winner == Enums.TeamType.Red then "Lose" else nil
		if resultName == nil then
			return
		end
		for _, player in Players:GetPlayers() do
			if player:GetAttribute("EntryAdmitted") == true and player:GetAttribute("TeamType") == Enums.TeamType.Blue then
				AnalyticsEventService.noteStageResult(player, matchId, resultName)
			end
		end
	end)
	if not reported then
		warn(`[Analytics] StageData 결과 기록을 건너뜁니다: {reportError}`)
	end
	print(`[InGameService] Match ended: {winner or "Draw"} ({reason})`)
	pcall(function()
		require(script.Parent:WaitForChild("ServerUpdateService")).onCombatEnded()
	end)
	pcall(function()
		require(script.Parent:WaitForChild("ServerMatchDiagnostics")).record(
			"MatchEnded",
			matchId,
			InGameService.CurrentAreaId,
			InGameService.CurrentStage,
			nil
		)
	end)
end

function noteUnitHealth(unit: UnitManager.SpawnedUnit)
	if bossArmed or not bossRequired or not InGameService.IsMatchActive then
		return
	end
	local record = towerRecords[unit.Id]
	if record == nil or record.TeamType ~= Enums.TeamType.Red then
		return
	end
	if not BossRules.healthAtOrBelowThreshold(unit.Health, unit.MaxHealth) then
		return
	end
	beginBossCallout()
end

local function destroyPreparedBosses(prepared: { PreparedBoss })
	for _, entry in prepared do
		UnitModelService.destroyUnitModel(entry.Model)
	end
end

function spawnBoss(token: number, prepared: { PreparedBoss }, requireActive: boolean?)
	local mustBeActive = requireActive ~= false
	if token ~= matchToken or (mustBeActive and not InGameService.IsMatchActive) or next(bossIds) ~= nil or bossDefeated then
		destroyPreparedBosses(prepared)
		return
	end
	local grade = BossGradeData.get(bossGradeId)
	local stats = UnitData.getUnit(bossUnitType)
	local modelStats = UnitModelData.getModel(bossUnitType)
	local anchorX = 0
	local anchorZ = 0
	local yaw = IngameConstants.TeamYawDegrees.Red
	local goal: Vector3? = nil
	local anchorReady = false
	if raidMatch then
		local bossPart = MapLayoutUtil.getRaidBossPart()
		if bossPart ~= nil then
			anchorX = bossPart.Position.X
			anchorZ = bossPart.Position.Z
			yaw = RaidLayout.yawDegreesTowardOrigin(bossPart.Position)
			anchorReady = true
		end
	else
		local summon = MapLayoutUtil.getTeamSummonPositionPart(1, Enums.TeamType.Red)
		if summon ~= nil then
			anchorX = BossRules.spawnX(summon.Position.X)
			anchorZ = summon.Position.Z
			goal = MapLayoutUtil.getTowerPosition(1, Enums.TeamType.Blue)
			anchorReady = true
		end
	end
	if grade == nil or stats == nil or modelStats == nil or not anchorReady or #prepared == 0 then
		warn(`[InGameService] 보스 소환 데이터가 없습니다. Grade={bossGradeId} Unit={bossUnitType}`)
		destroyPreparedBosses(prepared)
		bossDefeated = true
		if redTowerDestroyed then
			endMatch(Enums.TeamType.Blue, "Red MainTower destroyed")
		end
		return
	end

	local level = getTowerLevel(Enums.TeamType.Red)
	local grown = StatUtil.resolveCombatStats(bossUnitType, level)
	local hp, damage, speed, attackSpeed, scaled = BossRules.applyRates(
		if grown ~= nil then grown.Hp else stats.Hp,
		if grown ~= nil then grown.Damage else stats.Damage,
		stats.Speed,
		stats.AttackSpeed,
		modelStats.Scale,
		grade.HpRate,
		grade.DamageRate,
		grade.SpeedRate,
		grade.AttackSpeedRate,
		grade.Scale
	)
	local aborted = false
	local function spawnStillCurrent(): boolean
		return token == matchToken and (not mustBeActive or InGameService.IsMatchActive)
	end
	for _, entry in prepared do
		if aborted or not spawnStillCurrent() then
			UnitModelService.destroyUnitModel(entry.Model)
			aborted = true
			continue
		end
		local offset = PlacementGeometryUtil.getSummonGroupOffset(bossUnitType, entry.Index) * grade.Scale
		local standX = anchorX + offset.X
		local standZ = anchorZ + offset.Z
		local bodyYaw = if raidMatch then RaidLayout.yawDegreesTowardOrigin(Vector3.new(standX, 0, standZ)) else yaw
		local model = entry.Model
		model:SetAttribute("BossGrade", grade.Id)
		model:SetAttribute("IsBoss", true)
		model:SetAttribute("BossGaugeColor", grade.GaugeColor)
		if raidMatch then
			model:SetAttribute("IsRaidBoss", true)
			CollectionService:AddTag(model, "RaidBoss")
		else
			model:SetAttribute("IsRaidBoss", nil)
			if CollectionService:HasTag(model, "RaidBoss") then
				CollectionService:RemoveTag(model, "RaidBoss")
			end
		end
		-- publish 가 시트 Scale 로 다시 맞추므로, 등급 배율은 그 다음에 적용합니다.
		UnitModelService.publishAndPlaceUnit(model, standX, standZ, bodyYaw, stats.MoveType)
		if not spawnStillCurrent() then
			UnitModelService.destroyUnitModel(model)
			aborted = true
			continue
		end
		local scaledOk, scaledErr = pcall(function()
			model:ScaleTo(scaled)
		end)
		if not scaledOk then
			warn(`[InGameService] 보스 Scale 적용 실패: {scaledErr}`)
		end
		UnitModelService.placeUnitOnGround(model, standX, standZ, bodyYaw)

		local placed = model:GetPivot().Position
		local spawned = UnitManager.SpawnUnit({
			InstanceId = entry.Id,
			UnitType = bossUnitType,
			Position = placed,
			MoveType = stats.MoveType,
			TeamType = Enums.TeamType.Red,
			Level = level,
			Model = model,
			HealthOverride = hp,
			DamageOverride = damage,
			SpeedOverride = speed,
			AttackSpeedOverride = attackSpeed,
			BossElementImmune = true,
			BossGaugeColor = grade.GaugeColor,
			BossGradeId = grade.Id,
			StartIdle = raidMatch,
		})
		if spawned == nil then
			UnitModelService.destroyUnitModel(model)
			continue
		end
		bossIds[spawned.Id] = true
		if raidMatch then
			UnitManager.setState(spawned, Enums.UnitState.Idle)
		elseif goal ~= nil then
			MovementService.setUnitMarchGoal(spawned.Id, goal)
		end
	end

	if next(bossIds) ~= nil then
		if not raidMatch and redTowerDestroyed then
			beginBlueBossMarch()
		end
		return
	end
	if token == matchToken and InGameService.IsMatchActive then
		bossDefeated = true
		if redTowerDestroyed then
			endMatch(Enums.TeamType.Blue, "Red MainTower destroyed")
		end
	end
end

local function beginRaidBoss(token: number): boolean
	if token ~= matchToken or not raidMatch or not bossRequired or bossUnitType <= 0 then
		return false
	end
	if MapLayoutUtil.getRaidBossPart() == nil then
		warn("[InGameService] Workspace.Map.GameplayCore.Raid.BossPosition 을 찾지 못했습니다.")
		return false
	end
	local sheet = UnitData.getUnit(bossUnitType)
	local summonCount = BossRules.summonCount(if sheet ~= nil then sheet.SummonUnitCount else 0)
	local prepared: { PreparedBoss } = {}
	for index = 1, summonCount do
		if token ~= matchToken then
			destroyPreparedBosses(prepared)
			return false
		end
		local instanceId = UnitManager.allocateInstanceId()
		local created: Model? = nil
		local createdOk, createdResult = pcall(function()
			return UnitModelService.createUnitModel(bossUnitType, instanceId)
		end)
		if createdOk and typeof(createdResult) == "Instance" and createdResult:IsA("Model") then
			created = createdResult
		elseif not createdOk then
			warn(`[InGameService] 레이드 보스 모델 생성 실패: {createdResult}`)
		end
		if created == nil then
			destroyPreparedBosses(prepared)
			return false
		end
		table.insert(prepared, { Id = instanceId, Index = index, Model = created })
	end
	spawnBoss(token, prepared, false)
	if next(bossIds) == nil then
		warn("[InGameService] 레이드 보스를 BossPosition 에 배치하지 못했습니다.")
		return false
	end
	bossArmed = true
	return true
end

function beginBossCallout()
	if bossArmed or not bossRequired or not InGameService.IsMatchActive then
		return
	end
	bossArmed = true
	bossCalloutSerial += 1
	bossPrepareCancelled = false
	bossPrepareFinished = false
	bossPrepareGeneration += 1
	local generation = bossPrepareGeneration
	local token = matchToken
	local sheet = UnitData.getUnit(bossUnitType)
	local summonCount = BossRules.summonCount(if sheet ~= nil then sheet.SummonUnitCount else 0)
	local startedAt = Workspace:GetServerTimeNow()
	local pausedFor = 0
	local pauseBegan = if simulationPauseBegan ~= nil then startedAt else 0
	local state = ensureMatchState()
	state:SetAttribute("BossCalloutStart", startedAt)
	state:SetAttribute("BossCalloutPaused", pausedFor)
	state:SetAttribute("BossCalloutPauseBegan", pauseBegan)
	state:SetAttribute("BossCalloutToken", bossCalloutSerial)
	-- 모델 생성은 카운트 중에 끝내 두고, "BOSS!" 가 되는 프레임에 SummonUnitCount 마리를 함께 냅니다.
	local pending = summonCount
	local createdModels: { PreparedBoss } = {}
	local function notePrepared()
		pending -= 1
		if pending > 0 then
			return
		end
		local stale = generation ~= bossPrepareGeneration
			or bossPrepareCancelled
			or token ~= matchToken
			or not InGameService.IsMatchActive
		if stale then
			destroyPreparedBosses(createdModels)
			table.clear(createdModels)
			if generation == bossPrepareGeneration then
				bossPrepareFinished = true
			end
			return
		end
		bossPreparedModels = createdModels
		bossPrepareFinished = true
	end
	for index = 1, summonCount do
		local instanceId = UnitManager.allocateInstanceId()
		task.spawn(function()
			local created: Model? = nil
			local createdOk, createdResult = pcall(function()
				return UnitModelService.createUnitModel(bossUnitType, instanceId)
			end)
			if createdOk and typeof(createdResult) == "Instance" and createdResult:IsA("Model") then
				created = createdResult
			elseif not createdOk then
				warn(`[InGameService] 보스 모델 생성 실패: {createdResult}`)
			end
			local keep = created ~= nil
				and generation == bossPrepareGeneration
				and not bossPrepareCancelled
				and token == matchToken
				and InGameService.IsMatchActive
			if created ~= nil and keep then
				table.insert(createdModels, { Id = instanceId, Index = index, Model = created })
			elseif created ~= nil then
				UnitModelService.destroyUnitModel(created)
			end
			notePrepared()
		end)
	end
	safeCancel(bossSpawnThread)
	bossSpawnThread = task.spawn(function()
		while true do
			if token ~= matchToken or not InGameService.IsMatchActive then
				return
			end
			local now = Workspace:GetServerTimeNow()
			local pausing = simulationPauseBegan ~= nil
			if pausing and pauseBegan <= 0 then
				pauseBegan = now
				state:SetAttribute("BossCalloutPauseBegan", pauseBegan)
			elseif not pausing and pauseBegan > 0 then
				pausedFor += math.max(0, now - pauseBegan)
				pauseBegan = 0
				state:SetAttribute("BossCalloutPaused", pausedFor)
				state:SetAttribute("BossCalloutPauseBegan", 0)
			end
			local elapsed = BossRules.elapsedSeconds(now, startedAt, pausedFor, pauseBegan)
			if BossRules.shouldSpawn(elapsed) then
				break
			end
			task.wait()
		end
		while not bossPrepareFinished do
			if generation ~= bossPrepareGeneration or token ~= matchToken or not InGameService.IsMatchActive then
				return
			end
			task.wait()
		end
		if generation ~= bossPrepareGeneration or token ~= matchToken or not InGameService.IsMatchActive then
			return
		end
		local prepared = bossPreparedModels
		bossPreparedModels = {}
		spawnBoss(token, prepared)
	end)
end

local function onUnitRemoved(unit: UnitManager.SpawnedUnit)
	if bossIds[unit.Id] == true then
		bossIds[unit.Id] = nil
		if next(bossIds) == nil then
			bossDefeated = true
			stopBlueBossMarch()
			if raidMatch and InGameService.IsMatchActive then
				endMatch(Enums.TeamType.Blue, "Raid boss defeated")
			elseif BossRules.stageCleared(bossRequired, redTowerDestroyed, true) and InGameService.IsMatchActive then
				endMatch(Enums.TeamType.Blue, "Red MainTower and Boss destroyed")
			end
		end
	end
	local record = towerRecords[unit.Id]
	if record == nil then return end
	towerRecords[unit.Id] = nil
	-- 매치가 끝난 뒤 재시작 정리는 타워 파괴가 아닙니다. 붕괴와 파괴 소리를 내지 않습니다.
	if not InGameService.IsMatchActive then
		return
	end
	local destroyPosition = getTowerPosition(record.TowerObject)
	local destroyUnitType = unit.UnitType
	local faction = if record.TeamType == Enums.TeamType.Red then "RedFaction" else "BlueFaction"
	local visualTarget = AreaVisualService.getPlacedTowerVisual(1, faction) or record.TowerObject
	if raidMatch and record.RaidSlot ~= nil then
		visualTarget = AreaVisualService.getPlacedTowerVisual(1, `User{record.RaidSlot}`) or visualTarget
	end
	collapseTower(visualTarget)
	if record.TeamType == Enums.TeamType.Red then
		redTowerDestroyed = true
		if BossRules.stageCleared(bossRequired, true, bossDefeated) then
			endMatch(Enums.TeamType.Blue, "Red MainTower destroyed")
		elseif next(bossIds) ~= nil then
			beginBlueBossMarch()
		end
	elseif raidMatch and record.OwnerUserId ~= nil then
		RaidFocusService.onTowerDestroyed(record.OwnerUserId)
	else
		endMatch(Enums.TeamType.Red, "Blue MainTower destroyed")
	end
	CombatService.playWorldEffect(IngameConstants.VFX.TowerDestroy, destroyPosition, 1, destroyUnitType)
end

local function raidBotApi(): {
	getTowerSetup: (number) -> (HumanoidDescription?, number?),
}?
	local botModule = script.Parent:FindFirstChild("RaidBotService")
	if botModule == nil or not botModule:IsA("ModuleScript") then
		return nil
	end
	return require(botModule) :: {
		getTowerSetup: (number) -> (HumanoidDescription?, number?),
	}
end

local function raidOwnerTowerLevel(ownerUserId: number): number
	local player = Players:GetPlayerByUserId(ownerUserId)
	if player ~= nil then
		local data = PlayerDataService.get(player)
		if data == nil then
			data = PlayerDataService.waitFor(player, 2)
		end
		if data ~= nil then
			return TowerTierUtil.getTowerTier(data)
		end
	end
	local bots = raidBotApi()
	if bots ~= nil then
		local _, tier = bots.getTowerSetup(ownerUserId)
		if typeof(tier) == "number" then
			return tier
		end
	end
	return Constants.Unit.DefaultLevel
end

local function createRaidOwnerTowerModel(unitId: number, instanceId: number, ownerUserId: number): Model?
	local description: HumanoidDescription? = nil
	local player = Players:GetPlayerByUserId(ownerUserId)
	if player ~= nil then
		description = UnitModelService.getPlayerAppearanceDescription(player)
	else
		local bots = raidBotApi()
		if bots ~= nil then
			description = bots.getTowerSetup(ownerUserId)
		end
	end
	if description == nil then
		return UnitModelService.createUnitModel(unitId, instanceId)
	end
	local model = UnitModelService.createPlayerAppearanceUnitModel(description, unitId, instanceId)
	description:Destroy()
	if model ~= nil then
		return model
	end
	return UnitModelService.createUnitModel(unitId, instanceId)
end

local function spawnMainTower(
	unitId: number,
	teamType: TeamType,
	token: number,
	ownerUserId: number?,
	raidSlot: number?
): boolean
	if token ~= matchToken then
		return false
	end
	local slot = if raidSlot ~= nil then raidSlot else IngameConstants.Raid.ActiveSlot
	local tower: Instance? = if raidMatch and teamType == Enums.TeamType.Blue
		then MapLayoutUtil.getRaidUserTower(slot)
		else MapLayoutUtil.getTower(1, teamType)
	if tower == nil then
		return false
	end
	local id = UnitManager.allocateInstanceId()
	local ownedRaidTower = raidMatch and teamType == Enums.TeamType.Blue and ownerUserId ~= nil
	local level = if ownedRaidTower then raidOwnerTowerLevel(ownerUserId :: number) else getTowerLevel(teamType)
	local modelUnitId = if teamType == Enums.TeamType.Blue then Constants.Unit.BluePlayerTowerUnitId else unitId
	local model = if ownedRaidTower
		then createRaidOwnerTowerModel(modelUnitId, id, ownerUserId :: number)
		else UnitModelService.createUnitModel(modelUnitId, id)
	if teamType == Enums.TeamType.Blue then
		unitId = Constants.Unit.BluePlayerTowerUnitId
	end
	if model == nil or token ~= matchToken then
		if model ~= nil then
			UnitModelService.destroyUnitModel(model)
		end
		return false
	end
	local yaw = if raidMatch and teamType == Enums.TeamType.Blue
		then RaidLayout.yawDegreesTowardOrigin(getTowerPosition(tower))
		elseif teamType == Enums.TeamType.Red then IngameConstants.TeamYawDegrees.Red
		else IngameConstants.TeamYawDegrees.Blue
	placeTowerUnit(model, tower, yaw)
	if teamType == Enums.TeamType.Red then
		local material, color = AreaVisualService.getGroundAppearance(InGameService.CurrentAreaId)
		if material ~= nil or color ~= nil then
			UnitModelBuilder.applyMeshSurface(model, material, color)
			model:SetAttribute("AreaThemeAppearance", true)
		end
	end
	if token ~= matchToken then
		UnitModelService.destroyUnitModel(model)
		return false
	end
	local spawned = UnitManager.SpawnUnit({
		InstanceId = id,
		UnitType = unitId,
		Position = getTowerPosition(tower),
		MaxHealth = getHp(unitId, level),
		MoveType = Enums.MoveType.Fix,
		TeamType = teamType,
		Level = level,
		Model = model,
		CollisionRadius = getTowerRadius(tower),
		OwnerUserId = ownerUserId,
	})
	if spawned == nil or token ~= matchToken then
		if spawned ~= nil then
			UnitManager.RemoveUnit(spawned.Id)
		end
		UnitModelService.destroyUnitModel(model)
		return false
	end
	towerRecords[id] = {
		UnitId = id,
		TeamType = teamType,
		TowerObject = tower,
		OwnerUserId = ownerUserId,
		RaidSlot = raidSlot,
	}
	return true
end

local function findMainTowerUnitId(summons: { AreaSummonData.AreaSummonEntry }?, teamType: TeamType): number?
	if summons == nil then
		return nil
	end
	for _, entry in summons do
		if entry.BaseTowerType == Enums.BaseTowerType.MainTower and entry.TeamType == teamType then
			return entry.UnitId
		end
	end
	return nil
end

-- AreaSummonDataSheet BaseTowerType=Unit 시간표 소환은 보류합니다.
--[[
local function spawnStageUnit(entry: AreaSummonData.AreaSummonEntry)
	if not InGameService.IsMatchActive then return end
	local position = MapLayoutUtil.getTeamSummonPositionPart(1, entry.TeamType)
	if position == nil then return end
	local stats = UnitData.getUnit(entry.UnitId)
	if stats == nil then return end
	local yaw = if entry.TeamType == Enums.TeamType.Red then IngameConstants.TeamYawDegrees.Red else IngameConstants.TeamYawDegrees.Blue
	for _, target in PlacementGeometryUtil.getSummonPositions(entry.UnitId, position.Position) do
		local id = UnitManager.allocateInstanceId()
		local model = UnitModelService.createUnitModel(entry.UnitId, id)
		if model == nil then continue end
		UnitModelService.publishAndPlaceUnit(model, target.X, target.Z, yaw, stats.MoveType)
		local spawned = UnitManager.SpawnUnit({ InstanceId = id, UnitType = entry.UnitId, Position = model:GetPivot().Position, MaxHealth = getHp(entry.UnitId, getUnitLevel(entry.UnitId, entry.TeamType)), MoveType = stats.MoveType, TeamType = entry.TeamType, Level = getUnitLevel(entry.UnitId, entry.TeamType), Model = model })
		if spawned == nil then UnitModelService.destroyUnitModel(model) else assignMarchGoal(spawned.Id, entry.TeamType) end
	end
end
]]

local function buildUnitRecords(level: number, levelByUnitId: { [number]: number }?): ({ SmartSummonPolicy.UnitRecord }, boolean)
	local records: { SmartSummonPolicy.UnitRecord } = {}
	local levelDefined = true
	for _, unitId in UnitData.getAllUnitIds() do
		local stats = UnitData.getUnit(unitId)
		if stats ~= nil then
			local unitLevel = level
			if levelByUnitId ~= nil then
				local override = levelByUnitId[unitId]
				if override ~= nil then
					unitLevel = override
				end
			end
			local levelStats = StatUtil.getUnitStats(unitId, unitLevel)
			if levelStats == nil then
				levelDefined = false
			end
			table.insert(records, {
				Id = unitId,
				ReqEnergy = stats.ReqEnergy,
				SummonUnitCount = stats.SummonUnitCount,
				Range = stats.Range,
				Damage = if levelStats ~= nil then levelStats.Damage else stats.Damage,
				Hp = if levelStats ~= nil then levelStats.Hp else stats.Hp,
				AttackSpeed = stats.AttackSpeed,
				AttackType = stats.AttackType,
				MoveType = stats.MoveType,
				Speed = stats.Speed,
				RangeType = stats.RangeType,
				DamageType = stats.DamageType,
				ProjectileDamageRange = stats.ProjectileDamageRange,
				ElementType = stats.ElementType,
				LevelDefined = levelStats ~= nil,
			})
		end
	end
	return records, levelDefined
end

local function towerViews(teamType: TeamType): { SmartSummonPolicy.TowerView }
	local views: { SmartSummonPolicy.TowerView } = {}
	for id, record in towerRecords do
		if record.TeamType == teamType then
			local unit = UnitManager.getUnit(id)
			local position = getTowerPosition(record.TowerObject)
			if unit ~= nil then
				table.insert(views, { Id = id, Hp = unit.Health, MaxHp = unit.MaxHealth, X = position.X, Z = position.Z, Radius = unit.CollisionRadius })
			end
		end
	end
	table.sort(views, function(a, b)
		return a.Id < b.Id
	end)
	return views
end

local function towerView(teamType: TeamType): SmartSummonPolicy.TowerView?
	return towerViews(teamType)[1]
end

local function stageCatalog(stageEntry: AreaStageData.AreaStageEntry): { SmartSummonPolicy.UnitRecord }
	local levelByUnitId: { [number]: number } = {}
	for _, summon in stageEntry.SummonUnits do
		levelByUnitId[summon.UnitId] = summon.Level
	end
	local records = buildUnitRecords(stageEntry.TowerTier, levelByUnitId)
	return records
end

local function startSmartSummon(token: number)
	local stageEntry = currentAreaStageEntry
	if stageEntry == nil or token ~= matchToken then
		return
	end
	local records = stageCatalog(stageEntry)
	SmartSummonService.start({
		MatchToken = token,
		Diagnostics = RunService:IsStudio(),
		Ability = stageEntry.ControlAbility,
		RedStartEnergy = stageEntry.RedStartEnergy,
		EnergyGetSec = resolveStageEnergyGetSec(stageEntry.TowerTier),
		AllowedIds = AreaStageData.getSummonUnitIds(stageEntry),
		Units = records,
		Seed = math.floor(os.clock() * 1000) % 2147483647 + 1,
		isTokenCurrent = function(): boolean
			return token == matchToken
		end,
		isPlaying = function(): boolean
			return token == matchToken and InGameService.IsMatchActive
		end,
		now = function(): number
			return simulationNow()
		end,
		getBattlefield = function(): SmartSummonService.Battlefield
			local units: { SmartSummonPolicy.BattlefieldUnit } = {}
			for _, unit in UnitManager.AliveUnits do
				local moveType = unit.MoveType or Enums.MoveType.Walk
				table.insert(units, {
					Id = unit.Id,
					UnitType = unit.UnitType,
					Team = unit.TeamType or Enums.TeamType.Red,
					Health = unit.Health,
					MaxHealth = unit.MaxHealth,
					Damage = unit.Damage,
					FireRate = unit.FireRate,
					MoveSpeed = unit.MoveSpeed,
					MoveType = moveType,
					X = unit.Position.X,
					Z = unit.Position.Z,
					TargetId = unit.TargetId,
					IsTower = moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix,
					ElementType = unit.ElementType,
				})
			end
			local redTowers = towerViews(Enums.TeamType.Red)
			return {
				Units = units,
				RedTower = redTowers[1],
				BlueTower = towerView(Enums.TeamType.Blue),
				Remaining = InGameService.getRemainingSeconds(),
				RedTowers = redTowers,
			}
		end,
		spawnOrder = function(unitId: number, summonCount: number, stamp: number): SmartSummonService.SpawnOrderResult
			local stats = UnitData.getUnit(unitId)
			if stats == nil or token ~= matchToken or not InGameService.IsMatchActive then
				return { Ok = false, SpawnedIds = {}, Failure = "token" }
			end
			return StageUnitSpawnService.spawnRedOrder({
				UnitId = unitId,
				SummonCount = summonCount,
				MoveType = stats.MoveType,
				MaxHealth = getHp(unitId, getUnitLevel(unitId, Enums.TeamType.Red)),
				Level = getUnitLevel(unitId, Enums.TeamType.Red),
				TeamType = Enums.TeamType.Red,
				Yaw = IngameConstants.TeamYawDegrees.Red,
				Stamp = stamp,
				IsTokenCurrent = function(): boolean
					return token == matchToken and InGameService.IsMatchActive
				end,
			})
		end,
		publishEnergy = function(energy: number, remainder: number)
			local state = ensureMatchState()
			state:SetAttribute("RedEnergy", energy)
			state:SetAttribute("RedEnergyRemainder", remainder)
		end,
	})
end

local function beginRaidCombatClock()
	if not isRaidTimerWaiting() or not InGameService.IsMatchActive then
		return
	end
	raidClockArmed = true
	matchStartClock = simulationNow()
	local state = ensureMatchState()
	state:SetAttribute("MatchEndUnix", TimeUtil.getCurrentUnixTime() + getMatchDurationSeconds())
	CostManager.setRegen(true, resolvePlayerEnergyGetSec())
	armMatchTimer(matchToken)
end

local function beginRaidDamageBoard()
	local damageService = require(script.Parent:WaitForChild("RaidDamageService")) :: {
		begin: (entries: { { Slot: number, UserId: number, Name: string, Damage: number } }) -> (),
	}
	local entries: { { Slot: number, UserId: number, Name: string, Damage: number } } = {}
	if raidPartyMatch then
		-- 아직 도착하지 않은 확정 명단도 행을 둡니다. 늦게 도착하거나 끊긴 뒤 남은 유닛의 피해도 같은 행에 쌓입니다.
		for _, entry in RaidMatchService.roster() do
			local present = Players:GetPlayerByUserId(entry.UserId)
			local name = entry.Name
			if present ~= nil then
				name = if present.DisplayName ~= "" then present.DisplayName else present.Name
			end
			table.insert(entries, {
				Slot = entry.Slot,
				UserId = entry.UserId,
				Name = name,
				Damage = 0,
			})
		end
	else
		for _, player in Players:GetPlayers() do
			local slot = player:GetAttribute("RaidSlot")
			if typeof(slot) == "number" then
				local displayName = player.DisplayName
				if displayName == "" then
					displayName = player.Name
				end
				table.insert(entries, {
					Slot = slot,
					UserId = player.UserId,
					Name = displayName,
					Damage = 0,
				})
			end
		end
	end
	local botModule = script.Parent:FindFirstChild("RaidBotService")
	if botModule ~= nil and botModule:IsA("ModuleScript") then
		local bots = require(botModule) :: {
			getParticipants: () -> { { UserId: number, Slot: number } },
		}
		for _, bot in bots.getParticipants() do
			table.insert(entries, {
				Slot = bot.Slot,
				UserId = bot.UserId,
				Name = `User{bot.Slot}`,
				Damage = 0,
			})
		end
	end
	damageService.begin(entries)
end

-- 속성 던전 전투가 시작된 뒤에만 남깁니다. 입장 실패나 로딩 중단은 기록이 아닙니다.
local function recordGuideElementDungeonPlay()
	local areaId = InGameService.CurrentAreaId
	local area = AreaData.getArea(areaId)
	if area == nil or area.AreaType ~= Enums.AreaType.Element or not ElementDungeonProgress.isGuideArea(areaId) then
		return
	end
	local unix = TimeUtil.getCurrentUnixTime()
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("TeamType") ~= Enums.TeamType.Blue then
			continue
		end
		PlayerDataService.update(player, function(data)
			ElementDungeonProgress.markPlayed(data, areaId, unix)
		end)
	end
end

local function startPlaying(_summons: { AreaSummonData.AreaSummonEntry }?, token: number)
	if token ~= matchToken or InGameService.IsMatchActive then return end
	if smartSummonBlockReason ~= nil then
		warn(`[InGameService] SmartSummon 데이터 오류로 매치를 시작하지 않습니다: {smartSummonBlockReason}`)
		return
	end
	InGameService.IsMatchActive = true
	local recorded, recordError = pcall(recordGuideElementDungeonPlay)
	if not recorded then
		warn(`[InGameService] 속성 던전 플레이 기록을 건너뜁니다: {recordError}`)
	end
	local captured, captureError = pcall(function()
		local stageArea = AreaData.getArea(InGameService.CurrentAreaId)
		local stageEntry = currentAreaStageEntry
		if stageArea == nil or stageArea.AreaType ~= Enums.AreaType.Normal or stageEntry == nil then
			return
		end
		local sheetId = tostring(stageEntry.Id)
		for _, player in Players:GetPlayers() do
			if player:GetAttribute("TeamType") ~= Enums.TeamType.Blue then
				continue
			end
			local unitIds = {}
			local deck = DeckManager.cloneMatchDeck(player)
			if deck ~= nil then
				local seen: { [number]: boolean } = {}
				local function addUnit(unitId: number)
					if unitId > 0 and seen[unitId] ~= true then
						seen[unitId] = true
						table.insert(unitIds, unitId)
					end
				end
				for _, unitId in deck.Hand do
					addUnit(unitId)
				end
				for _, unitId in deck.Queue do
					addUnit(unitId)
				end
				addUnit(deck.NextUnitId)
			end
			AnalyticsEventService.captureNormalStage(player, matchId, sheetId, unitIds)
		end
	end)
	if not captured then
		warn(`[Analytics] StageData 시작 스냅샷을 건너뜁니다: {captureError}`)
	end
	raidClockArmed = not raidMatch
	matchStartClock = if raidMatch then 0 else simulationNow()
	ensureMatchState():SetAttribute("MatchPhase", Enums.MatchPhase.Playing)
	if raidMatch then
		beginBlueBossMarch()
		local state = ensureMatchState()
		local now = TimeUtil.getCurrentUnixTime()
		state:SetAttribute("AreaId", InGameService.CurrentAreaId)
		state:SetAttribute("IsMatchActive", true)
		state:SetAttribute("MatchStartUnix", now)
		state:SetAttribute("MatchEndUnix", 0)
	else
		publishMatchState(true, getMatchDurationSeconds())
	end
	publishMapActive(true)
	if raidMatch then
		beginRaidDamageBoard()
	end
	CombatService.setEnabled(true)
	CombatService.start()
	if raidMatch then
		CostManager.startMatch(IngameConstants.Raid.StartingEnergy, true)
		CostManager.setRegen(false, resolvePlayerEnergyGetSec())
		local botModule = script.Parent:FindFirstChild("RaidBotService")
		if botModule ~= nil and botModule:IsA("ModuleScript") then
			local raidBots = require(botModule) :: { beginMatch: (number) -> () }
			raidBots.beginMatch(IngameConstants.Raid.StartingEnergy)
		end
	else
		CostManager.startMatch(IngameConstants.Energy.Starting)
		CostManager.setRegen(true, resolvePlayerEnergyGetSec())
	end
	if raidMatch then
		local bossUnitIdList = {}
		for unitId in bossIds do
			table.insert(bossUnitIdList, unitId)
		end
		RaidFocusService.start(bossUnitIdList, bossUnitType, function()
			endMatch(Enums.TeamType.Red, "Raid towers destroyed")
		end, beginRaidCombatClock)
	end
	local smartMode = SmartSummonConfig.Mode == "Smart" and not raidMatch
	if smartMode then
		startSmartSummon(token)
	end
	-- AreaSummonDataSheet 유닛 시간표 소환은 보류합니다. Red/Blue Unit 행 모두 예약하지 않습니다.
	--[[
	for _, entry in _summons or {} do
		if entry.BaseTowerType == Enums.BaseTowerType.Unit then
			if smartMode and entry.TeamType == Enums.TeamType.Red then
				continue
			end
			table.insert(scheduledThreads, task.delay(math.max(0, entry.SummonSec), function()
				if token ~= matchToken then
					return
				end
				spawnStageUnit(entry)
			end))
		end
	end
	]]
	if not isRaidTimerWaiting() then
		armMatchTimer(token)
	end
	print(`[InGameService] Match started. ({getMatchDurationSeconds()}s)`)
end

local function clearRaidCharacterPlacement()
	for _, connection in raidCharacterConnections do
		connection:Disconnect()
	end
	table.clear(raidCharacterConnections)
	table.clear(raidCharacterBound)
	for player in raidCharacterHoldSerial do
		raidCharacterHoldSerial[player] += 1
	end
	table.clear(raidCharacterHoldSerial)
	for _, player in Players:GetPlayers() do
		player:SetAttribute("RaidSlot", nil)
	end
end

local function findGameSpawn(): BasePart?
	local direct = Workspace:FindFirstChild("SpawnLocation")
	if direct ~= nil and direct:IsA("BasePart") then
		return direct
	end
	local map = Workspace:FindFirstChild("Map")
	local nested = if map ~= nil then map:FindFirstChild("SpawnLocation") else nil
	if nested ~= nil and nested:IsA("BasePart") then
		return nested
	end
	return nil
end

local function placePersonalCharacterAtSpawn(player: Player)
	local character = player.Character
	if character == nil then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return
	end
	local spawn = findGameSpawn()
	if spawn == nil then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local hip = if humanoid ~= nil then humanoid.HipHeight else 2
	local standY = spawn.Position.Y + spawn.Size.Y * 0.5 + hip + root.Size.Y * 0.5
	local rotation = spawn.CFrame - spawn.CFrame.Position
	root.CFrame = CFrame.new(spawn.Position.X, standY, spawn.Position.Z) * rotation
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
end

local function stopRaidCharacterMotion(root: BasePart)
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
end

-- 바닥이 없거나 크기가 바뀌는 동안은 Y 10에 두고, 바닥이 보이면 그 위에 붙입니다.
local function placeRaidCharacter(player: Player): boolean
	if not raidMatch or player.Parent == nil then
		return false
	end
	local character = player.Character
	if character == nil then
		return false
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return false
	end
	local slot = player:GetAttribute("RaidSlot")
	local summon = if typeof(slot) == "number" then MapLayoutUtil.getRaidUserSummon(slot) else nil
	local boss = MapLayoutUtil.getRaidBossPart()
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if summon == nil or boss == nil then
		local lifted = Vector3.new(root.Position.X, IngameConstants.Raid.CharacterSummonY, root.Position.Z)
		root.CFrame = CFrame.new(lifted) * (root.CFrame - root.CFrame.Position)
		stopRaidCharacterMotion(root)
		return false
	end
	local surface = PlacementGeometryUtil.getGroundSurfaceY(summon.Position.X, summon.Position.Z)
	local layoutReady = ensureMatchState():GetAttribute("RaidLayoutReady") == true
	local onGround = layoutReady and surface ~= nil
	local feet = if onGround then RaidLayout.characterFeetY(surface) else IngameConstants.Raid.CharacterSummonY
	local hip = if onGround then RaidLayout.rootLift(if humanoid ~= nil then humanoid.HipHeight else 0, root.Size.Y) else 0
	root.CFrame = RaidLayout.characterCFrame(summon.Position, boss.Position, hip, feet)
	stopRaidCharacterMotion(root)
	return onGround
end

local function ensureRaidCharacterHold(player: Player)
	local serial = (raidCharacterHoldSerial[player] or 0) + 1
	raidCharacterHoldSerial[player] = serial
	task.spawn(function()
		local started = os.clock()
		local seatedFrames = 0
		while raidCharacterHoldSerial[player] == serial and raidMatch and player.Parent ~= nil and os.clock() - started < 8 do
			if placeRaidCharacter(player) then
				seatedFrames += 1
				if seatedFrames >= 20 then
					return
				end
			else
				seatedFrames = 0
			end
			RunService.PreSimulation:Wait()
		end
	end)
end

local function bindRaidPlayer(player: Player, slot: number)
	player:SetAttribute("RaidSlot", slot)
	ensureRaidCharacterHold(player)
	if raidCharacterBound[player] == true then
		return
	end
	raidCharacterBound[player] = true
	table.insert(raidCharacterConnections, player.CharacterAdded:Connect(function()
		ensureRaidCharacterHold(player)
	end))
end

local function bindRaidPlayers(owner: Player)
	if raidPartyMatch then
		for _, player in Players:GetPlayers() do
			local slot = RaidMatchService.slotOf(player.UserId)
			if slot ~= nil then
				bindRaidPlayer(player, slot)
			end
		end
		return
	end
	local assigned = 0
	local function bind(player: Player)
		if assigned >= IngameConstants.Raid.SlotCount then
			return
		end
		assigned += 1
		bindRaidPlayer(player, assigned)
	end
	bind(owner)
	for _, player in Players:GetPlayers() do
		if player ~= owner then
			bind(player)
		end
	end
end

-- 슬롯 타워를 한 번만 만듭니다. 이미 만들었거나 파괴된 슬롯은 다시 만들지 않습니다.
local function spawnRaidSlotTower(userId: number, slot: number, token: number): boolean
	if raidTowerSpawnedSlots[slot] == true then
		return true
	end
	raidTowerSpawnedSlots[slot] = true
	local spawned = spawnMainTower(Constants.Unit.BluePlayerTowerUnitId, Enums.TeamType.Blue, token, userId, slot)
	if not spawned and token == matchToken then
		raidTowerSpawnedSlots[slot] = nil
	end
	return spawned
end

-- 슬롯 주인의 외형과 타워 티어로 기존 타워를 다시 맞춥니다. 파괴 처리로 보지 않습니다.
local function dressRaidTower(record: TowerRecord, unit: UnitManager.SpawnedUnit, ownerUserId: number)
	local level = raidOwnerTowerLevel(ownerUserId)
	local combat = StatUtil.resolveCombatStats(unit.UnitType, level)
	if combat ~= nil then
		local ratio = if unit.MaxHealth > 0 then math.clamp(unit.Health / unit.MaxHealth, 0, 1) else 1
		unit.MaxHealth = combat.Hp
		unit.Health = math.clamp(math.floor(combat.Hp * ratio + 0.5), 0, unit.MaxHealth)
		unit.BaseDamage = combat.Damage
		unit.Damage = combat.Damage
	end
	unit.Level = level
	unit.OwnerUserId = ownerUserId
	record.OwnerUserId = ownerUserId
	local model = createRaidOwnerTowerModel(unit.UnitType, unit.Id, ownerUserId)
	if model == nil then
		local current = unit.Model
		if current ~= nil then
			current:SetAttribute("OwnerUserId", ownerUserId)
			current:SetAttribute("UnitLevel", level)
		end
		return
	end
	local yaw = RaidLayout.yawDegreesTowardOrigin(getTowerPosition(record.TowerObject))
	placeTowerUnit(model, record.TowerObject, yaw)
	local old = unit.Model
	unit.Model = model
	model:SetAttribute("UnitLevel", level)
	model:SetAttribute("Health", unit.Health)
	model:SetAttribute("MaxHealth", unit.MaxHealth)
	model:SetAttribute("Damage", unit.Damage)
	model:SetAttribute("FireRate", unit.FireRate)
	model:SetAttribute("OwnerUserId", ownerUserId)
	if unit.TeamType ~= nil then
		model:SetAttribute("TeamType", unit.TeamType)
	end
	model:SetAttribute("UnitState", unit.State)
	local presentation = require(Services:WaitForChild("UnitPresentationService")) :: {
		untrack: (number, Model?) -> (),
		track: (Model, number, number, boolean?) -> (),
	}
	if old ~= nil then
		presentation.untrack(unit.Id, old)
	end
	presentation.track(model, unit.Id, unit.UnitType, true)
	local UnitAnimationUtil = require(Util:WaitForChild("UnitAnimationUtil"))
	UnitAnimationUtil.ensureStateAnimation(model, unit.State)
	if old ~= nil and old ~= model then
		UnitModelService.destroyUnitModel(old)
	end
end

-- 스튜디오 봇이 맡아 둔 슬롯에 명단 유저가 도착하면 그 유저의 외형과 타워 티어로 바꿉니다.
local function adoptRaidSlotTower(slot: number, userId: number)
	for unitId, record in towerRecords do
		if record.RaidSlot ~= slot or record.TeamType ~= Enums.TeamType.Blue then
			continue
		end
		local unit = UnitManager.getUnit(unitId)
		if unit ~= nil then
			dressRaidTower(record, unit, userId)
		else
			record.OwnerUserId = userId
		end
	end
end

-- 레이드 파티: 준비·전투 중 도착한 명단 유저입니다. 첫 도착이면 자기 슬롯 타워를 만들고,
-- 재접속이면 그대로 복귀합니다(에너지·손패는 CostManager·DeckManager 가 UserId 로 복원).
-- 난이도와 보스 체력은 다시 계산하지 않습니다.
onRaidPartyArrival = function(player: Player, _firstTime: boolean)
	if not raidMatch or not raidPartyMatch or player.Parent == nil then
		return
	end
	local phase = ensureMatchState():GetAttribute("MatchPhase")
	if phase ~= Enums.MatchPhase.Preparation and phase ~= Enums.MatchPhase.Playing then
		return
	end
	local slot = RaidMatchService.slotOf(player.UserId)
	if slot == nil then
		return
	end
	local botModule = script.Parent:FindFirstChild("RaidBotService")
	local releasedBotUserId: number? = nil
	if botModule ~= nil and botModule:IsA("ModuleScript") then
		local raidBots = require(botModule) :: { releaseSlot: (number) -> number? }
		releasedBotUserId = raidBots.releaseSlot(slot)
	end
	bindRaidPlayer(player, slot)
	if raidTowersPlaced then
		if releasedBotUserId ~= nil then
			adoptRaidSlotTower(slot, player.UserId)
		else
			spawnRaidSlotTower(player.UserId, slot, matchToken)
		end
	end
	if InGameService.IsMatchActive then
		if releasedBotUserId ~= nil then
			RaidFocusService.removeParticipant(releasedBotUserId)
		end
		RaidFocusService.addParticipant(player, slot)
		RaidFocusService.setAbsent(player.UserId, false)
	end
end

function InGameService.init(areaId: number, stage: number?, owner: Player, entryToken: number): boolean
	local stageNumber = if typeof(stage) == "number" and stage > 0 then math.floor(stage) else 1
	OperationConfigService.awaitSettled()
	if RaidMatchService.isPartyMatch() then
		local rosterIds: { number } = {}
		for _, entry in RaidMatchService.roster() do
			table.insert(rosterIds, entry.UserId)
		end
		if OperationConfigService.combatBlockForUserIds(rosterIds, areaId, stageNumber) ~= nil then
			return false
		end
	elseif OperationConfigService.combatBlockReason(owner, areaId, stageNumber) ~= nil then
		return false
	end
	clearRaidCharacterPlacement()
	RaidFocusService.stop()
	require(script.Parent:WaitForChild("RaidDamageService")).stop()
	local botModule = script.Parent:FindFirstChild("RaidBotService")
	if botModule ~= nil and botModule:IsA("ModuleScript") then
		local raidBots = require(botModule) :: { clear: () -> () }
		raidBots.clear()
	end
	raidMatch = false
	raidClockArmed = false
	if owner.Parent == nil or not LoadingGateService.attachMatch(entryToken, owner) then
		return false
	end
	local previousToken = matchToken
	SmartSummonService.stop(previousToken)
	matchToken = entryToken
	local token = matchToken
	matchId = HttpService:GenerateGUID(false)
	pcall(function()
		require(script.Parent:WaitForChild("ServerMatchDiagnostics")).record("MatchOpened", matchId, areaId, stageNumber, nil)
	end)
	require(script.Parent:WaitForChild("UnitMotionService")).reset()
	registerListeners()
	for _, thread in scheduledThreads do safeCancel(thread) end
	table.clear(scheduledThreads); safeCancel(matchTimerThread); safeCancel(prepCountdownThread)
	InGameService.CurrentAreaId = areaId
	InGameService.CurrentStage = if typeof(stage) == "number" and stage > 0 then math.floor(stage) else 1
	currentAreaStageEntry = AreaStageData.getStage(areaId, InGameService.CurrentStage)
	safeCancel(bossSpawnThread)
	bossSpawnThread = nil
	stopBlueBossMarch()
	discardPreparedBoss()
	bossPrepareCancelled = false
	bossArmed = false
	table.clear(bossIds)
	bossDefeated = false
	redTowerDestroyed = false
	bossRequired = false
	bossGradeId = 0
	bossUnitType = 0
	local area = AreaData.getArea(areaId)
	raidMatch = area ~= nil and area.AreaType == Enums.AreaType.Raid
	raidPartyMatch = raidMatch and RaidMatchService.isPartyMatch()
	table.clear(raidTowerSpawnedSlots)
	raidTowersPlaced = false
	-- 레이드는 전투 중 나갔다 돌아온 유저의 에너지·손패를 UserId 로 복원합니다.
	CostManager.setRetainAcrossRejoin(raidMatch, if raidMatch then IngameConstants.Raid.StartingEnergy else nil)
	DeckManager.setRetainAcrossRejoin(raidMatch)
	raidClockArmed = false
	if currentAreaStageEntry ~= nil and area ~= nil and BossRules.shouldArm(area.AreaType, currentAreaStageEntry.BossId) then
		bossRequired = true
		bossGradeId = currentAreaStageEntry.BossGrade
		bossUnitType = currentAreaStageEntry.BossId
	end
	InGameService.IsMatchActive = false; InGameService.MatchResult = nil; matchStartClock = 0
	isMapPrepared = false
	smartSummonBlockReason = nil
	table.clear(towerRecords); table.clear(animationPreloadReadyPlayers)
	blueTowerDamaged = false
	local state = ensureMatchState()
	state:SetAttribute("Stage", InGameService.CurrentStage); state:SetAttribute("Winner", ""); state:SetAttribute("MatchResultPhase", "")
	state:SetAttribute("MatchPhase", Enums.MatchPhase.Preparation); state:SetAttribute("MatchPrepStartUnix", 0); state:SetAttribute("LoadingApproved", false); state:SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, false)
	state:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, false)
	state:SetAttribute(UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE, 0)
	state:SetAttribute("RedEnergy", 0)
	state:SetAttribute("RedEnergyRemainder", 0)
	state:SetAttribute("SmartSummonBlockReason", "")
	state:SetAttribute("MatchGeneration", token)
	state:SetAttribute("BossCalloutToken", 0)
	state:SetAttribute("BossCalloutStart", 0)
	state:SetAttribute("BossCalloutPaused", 0)
	state:SetAttribute("BossCalloutPauseBegan", 0)
	state:SetAttribute("RaidLayoutReady", false)
	-- 입장 준비 화면부터 결과 화면 전까지 단일 전장 카메라를 고정합니다.
	publishMatchState(false); publishMapActive(true)
	CostManager.setRegen(false); CombatService.setEnabled(false); DeckManager.initMatchForAllPlayers(InGameService.CurrentAreaId)
	if not raidMatch then
		CostManager.resetToStartingEnergy(IngameConstants.Energy.Starting)
	end
	if owner.Parent == nil or token ~= entryToken then
		return false
	end
	local smartMode = SmartSummonConfig.Mode == "Smart" and not raidMatch
	local summons = AreaSummonData.getAreaSummons(areaId)
	local stageEntry = currentAreaStageEntry
	if raidMatch and (stageEntry == nil or stageEntry.BossId <= 0) then
		warn(`[InGameService] Raid Area '{areaId}' 보스 스테이지가 없습니다.`)
		ensureMatchState():SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, true)
		LoadingGateService.fail(token, "LD-AREA", "레이드 보스 정보를 찾지 못했습니다.")
		return false
	end
	if not raidMatch and not smartMode and summons == nil then
		warn(`[InGameService] Area '{areaId}' has no summon data.`)
		ensureMatchState():SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, true)
		LoadingGateService.fail(token, "LD-AREA", "지역 소환 정보가 없습니다.")
		return false
	end
	if smartMode and stageEntry == nil then
		smartSummonBlockReason = "missing-stage"
		warn(`[InGameService] SmartSummon 데이터 오류로 매치를 시작하지 않습니다: {smartSummonBlockReason}`)
		state:SetAttribute("SmartSummonBlockReason", smartSummonBlockReason)
		state:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, true)
		LoadingGateService.fail(token, "LD-AREA", "스테이지 정보를 찾지 못했습니다.")
		return false
	end
	if smartMode and stageEntry ~= nil then
		local report = SmartSummonPolicy.validateStage({
			RedTower = stageEntry.RedTower,
			SummonUnits = AreaStageData.getSummonUnitIds(stageEntry),
			RedStartEnergy = stageEntry.RedStartEnergy,
			EnergyGetSec = resolveStageEnergyGetSec(stageEntry.TowerTier),
			ControlAbility = stageEntry.ControlAbility,
			UnitLevel = if #stageEntry.SummonUnits > 0 then stageEntry.SummonUnits[1].Level else 1,
			TowerTier = stageEntry.TowerTier,
			Units = stageCatalog(stageEntry),
		})
		-- 대공 유닛이 없는 편성처럼 실행 가능한 경고는 매치를 막지 않고 출력하지도 않습니다.
		if not report.Ok then
			smartSummonBlockReason = table.concat(report.Errors, ",")
			warn(`[InGameService] SmartSummon 데이터 오류로 매치를 시작하지 않습니다: {smartSummonBlockReason}`)
			state:SetAttribute("SmartSummonBlockReason", smartSummonBlockReason)
			state:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, true)
		LoadingGateService.fail(token, "LD-AREA", "스테이지 전투 정보가 올바르지 않습니다.")
		return false
	end
	end
	local blueTowerId = Constants.Unit.BluePlayerTowerUnitId
	local redTowerId = if smartMode and stageEntry ~= nil then stageEntry.RedTower else (findMainTowerUnitId(summons, Enums.TeamType.Red) or 0)
	local requiredUnitIds = collectMatchPreloadUnitIds(areaId, stageEntry, blueTowerId, redTowerId)
	LoadingGateService.setRequiredUnits(token, requiredUnitIds)
	task.spawn(function()
		if token ~= matchToken then
			return
		end
		local preloadCount = 0
		local warmed, warmErr = pcall(function()
			preloadCount = UnitModelService.prepareMatchUnitPreload(requiredUnitIds)
		end)
		if token ~= matchToken then
			return
		end
		if not warmed then
			warn(`[InGameService] Unit model preload failed: {warmErr}`)
			LoadingGateService.fail(token, "LD-REPL", "유닛 모델을 준비하지 못했습니다.")
			return
		end
		local preloadState = ensureMatchState()
		preloadState:SetAttribute(UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE, preloadCount)
		if #requiredUnitIds > 0 and preloadCount < #requiredUnitIds then
			LoadingGateService.markUnitsReady(token, preloadCount)
			return
		end
		preloadState:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, true)
		LoadingGateService.markUnitsReady(token, preloadCount)
	end)
	if not callbackRegistered then
		UnitManager.onUnitRemoved(onUnitRemoved)
		callbackRegistered = true
	end
	task.spawn(function()
		if token ~= matchToken or not waitForMap() or token ~= matchToken then
			if token == matchToken then
				LoadingGateService.fail(token, "LD-AREA", "전장 배치를 준비하지 못했습니다.")
			end
			return
		end
		if raidMatch then
			for _, player in Players:GetPlayers() do
				ensureRaidCharacterHold(player)
			end
		end
		local visualOk = AreaVisualService.apply(areaId)
		if not raidMatch then
			for _, player in Players:GetPlayers() do
				placePersonalCharacterAtSpawn(player)
			end
		end
		-- 레이드·속성 전장은 바닥 크기를 바꾼 뒤라, 그 전에 잡은 보행 영역으로는 소환 위치가 바깥이 됩니다.
		MovementService.bindWalkEnvironment(false)
		PlacementGeometryUtil.invalidateCaches()
		if raidMatch then
			ensureMatchState():SetAttribute("RaidLayoutReady", true)
			bindRaidPlayers(owner)
			-- StudioTest.Enabled 인 스튜디오에서는 파티 매치의 빈 슬롯도 봇으로 채웁니다.
			-- 실제 서버는 RaidBotService 가 스튜디오가 아니면 바로 반환합니다.
			local botModule = script.Parent:FindFirstChild("RaidBotService")
			if botModule ~= nil and botModule:IsA("ModuleScript") then
				local raidBots = require(botModule) :: { spawn: (Player, number) -> () }
				raidBots.spawn(owner, areaId)
			end
		end
		local redOk = false
		local blueOk = false
		if raidMatch then
			local spawnedAny = false
			for _, player in Players:GetPlayers() do
				local slotValue = player:GetAttribute("RaidSlot")
				if typeof(slotValue) == "number" then
					local spawned = spawnRaidSlotTower(player.UserId, slotValue, token)
					spawnedAny = spawnedAny or spawned
				end
			end
			-- 위 반복 중 도착한 유저도 빠지지 않게, 표시를 켠 뒤 한 번 더 훑습니다.
			raidTowersPlaced = true
			for _, player in Players:GetPlayers() do
				local slotValue = player:GetAttribute("RaidSlot")
				if typeof(slotValue) == "number" and raidTowerSpawnedSlots[slotValue] ~= true then
					spawnedAny = spawnRaidSlotTower(player.UserId, slotValue, token) or spawnedAny
				end
			end
			blueOk = spawnedAny
			local botModule = script.Parent:FindFirstChild("RaidBotService")
			if botModule ~= nil and botModule:IsA("ModuleScript") then
				local raidBots = require(botModule) :: {
					getParticipants: () -> { { UserId: number, Slot: number } },
				}
				for _, bot in raidBots.getParticipants() do
					local spawned = spawnMainTower(
						blueTowerId,
						Enums.TeamType.Blue,
						token,
						bot.UserId,
						bot.Slot
					)
					spawnedAny = spawnedAny or spawned
				end
			end
			blueOk = spawnedAny
			redOk = blueOk and beginRaidBoss(token)
		elseif smartMode and stageEntry ~= nil then
			redOk = spawnMainTower(stageEntry.RedTower, Enums.TeamType.Red, token)
			blueOk = spawnMainTower(blueTowerId, Enums.TeamType.Blue, token)
		else
			local spawnedTowers: { [TeamType]: boolean } = {}
			for _, entry in summons or {} do
				if token ~= matchToken then
					return
				end
				if entry.BaseTowerType == Enums.BaseTowerType.MainTower and not spawnedTowers[entry.TeamType] then
					local spawned = spawnMainTower(entry.UnitId, entry.TeamType, token)
					spawnedTowers[entry.TeamType] = spawned
				end
			end
			redOk = spawnedTowers[Enums.TeamType.Red] == true
			blueOk = spawnedTowers[Enums.TeamType.Blue] == true
		end
		if token ~= matchToken then
			return
		end
		isMapPrepared = redOk and blueOk and visualOk
		if not isMapPrepared then
			if raidMatch then
				warn("[InGameService] Raid User1 타워 또는 보스 배치가 완료되지 않았습니다.")
			else
				warn("[InGameService] RedFaction/BlueFaction MainTower 생성이 완료되지 않았습니다.")
			end
			LoadingGateService.fail(token, "LD-AREA", "지역과 타워를 준비하지 못했습니다.")
			return
		end
		LoadingGateService.markAreaReady(token)
	end)
	prepCountdownThread = task.spawn(function()
		if token ~= matchToken then
			return
		end
		-- 고정 시간이나 프리로드 시간 초과를 준비 완료로 보지 않습니다.
		-- 전투·자원·타이머는 승인이 난 뒤 Ready/Go 연출이 끝난 다음에만 시작합니다.
		if not LoadingGateService.waitUntilApproved(token) or token ~= matchToken then
			return
		end
		ensureMatchState():SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, true)
		local prepStart = ensureMatchState():GetAttribute("MatchPrepStartUnix")
		if typeof(prepStart) ~= "number" or prepStart <= 0 then
			LoadingGateService.fail(token, "LD-TIMEOUT", "전투 시작 시각을 확인하지 못했습니다.")
			return
		end
		local readyEndsAt = prepStart + Constants.Match.PrepOverlaySeconds + Constants.Match.PrepReadySeconds
		while TimeUtil.getCurrentUnixTime() < readyEndsAt do
			if token ~= matchToken then
				return
			end
			readyEndsAt += waitWhilePresentationPaused(token)
			if token ~= matchToken then
				return
			end
			task.wait()
		end
		if token ~= matchToken or smartSummonBlockReason ~= nil then
			return
		end
		if #Players:GetPlayers() == 0 then
			warn("[InGameService] 스테이지 입장 플레이어가 없어 매치를 시작하지 않습니다.")
			SmartSummonService.stop(token)
			return
		end
		ensureMatchState():SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, true)
		local goStarted = os.clock()
		local goDelay = Constants.Match.PrepGoSeconds
		while os.clock() - goStarted < goDelay do
			if token ~= matchToken then
				return
			end
			if simulationPauseBegan ~= nil then
				local pausedAt = os.clock()
				waitWhilePresentationPaused(token)
				goStarted += os.clock() - pausedAt
			end
			task.wait(0.05)
		end
		if token ~= matchToken then
			return
		end
		startPlaying(summons, token)
	end)
	return true
end

function InGameService.getRemainingSeconds(): number
	if not InGameService.IsMatchActive then return 0 end
	return remainingMatchSeconds()
end
function InGameService.isMatchActive(): boolean return InGameService.IsMatchActive end
function InGameService.getMatchPhase(): MatchPhase return ensureMatchState():GetAttribute("MatchPhase") :: MatchPhase end
function InGameService.isPreparation(): boolean return InGameService.getMatchPhase() == Enums.MatchPhase.Preparation end
function InGameService.isPlacementAllowed(): boolean
	local phase = InGameService.getMatchPhase()
	return phase == Enums.MatchPhase.Preparation or phase == Enums.MatchPhase.Playing
end
function InGameService.getActiveMapPhase(): number return 1 end
function InGameService.assignUnitMarchGoal(unitId: number, teamType: TeamType, _phase: number?) assignMarchGoal(unitId, teamType) end
function InGameService.getMatchResult(): MatchResult? return InGameService.MatchResult end

-- 결과 확정 전, 일반 스테이지 전투 중에 로비로 돌아가겠다고 요청한 경우만 포기입니다.
-- 연결 종료와 서버 종료는 여기서 처리하지 않습니다.
function InGameService.noteExplicitAbandon(player: Player)
	if not InGameService.IsMatchActive or InGameService.getMatchPhase() == Enums.MatchPhase.Ended then
		return
	end
	local area = AreaData.getArea(InGameService.CurrentAreaId)
	if area == nil or area.AreaType ~= Enums.AreaType.Normal then
		return
	end
	AnalyticsEventService.noteStageResult(player, matchId, "Abandon")
end

ensureMatchState()
return InGameService
