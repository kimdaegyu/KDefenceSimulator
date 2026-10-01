--!strict
--[[
	InGameService
	단일 전장(GameplayCore) 매치를 제어합니다. Red MainTower 파괴 시 승리,
	Blue MainTower 파괴 또는 7분 종료 시 패배합니다.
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
local Enums = require(Shared:WaitForChild("Enums"))
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local MapLayoutUtil = require(Util:WaitForChild("MapLayoutUtil"))
local PlacementGeometryUtil = require(Util:WaitForChild("PlacementGeometryUtil"))
local IngameDeckUtil = require(Util:WaitForChild("IngameDeckUtil"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local StatUtil = require(Util:WaitForChild("StatUtil"))
local AreaSummonData = require(Data:WaitForChild("AreaSummonData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local UnitData = require(Data:WaitForChild("UnitData"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local CostManager = require(Managers:WaitForChild("CostManager"))
local DeckManager = require(Managers:WaitForChild("DeckManager"))
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local CombatService = require(Services:WaitForChild("CombatService"))
local MovementService = require(Services:WaitForChild("MovementService"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local DailyRewardService = require(Services:WaitForChild("DailyRewardService"))
local AreaRewardService = require(Services:WaitForChild("AreaRewardService"))
local StageClearGoldService = require(Services:WaitForChild("StageClearGoldService"))
local FreeOrbService = require(Services:WaitForChild("FreeOrbService"))
local LobbyTeleportService = require(Services:WaitForChild("LobbyTeleportService"))
local UnitModelService = require(Services:WaitForChild("UnitModelService"))
local AreaVisualService = require(Services:WaitForChild("AreaVisualService"))

type TeamType = Enums.TeamType
type MatchPhase = Enums.MatchPhase
export type TowerRecord = { UnitId: number, TeamType: TeamType, TowerObject: Instance }
export type MatchResult = { Winner: TeamType?, Reason: string }

local InGameService = {}
InGameService.IsMatchActive = false
InGameService.CurrentAreaId = 0
InGameService.CurrentStage = 0
InGameService.MatchResult = nil :: MatchResult?

local MATCH_STATE_NAME = "MatchState"
local MATCH_EARNED_STARS_ATTRIBUTE = "MatchEarnedStars"
local ANIM_PRELOAD_READY_REMOTE_NAME = "AnimationPreloadReady"
local ANIM_PRELOAD_READY_ATTRIBUTE = "AnimPreloadReady"
local UNIT_MODEL_PRELOAD_READY_ATTRIBUTE = "UnitModelPreloadReady"
local UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE = "UnitModelPreloadCount"
local TOWER_STAND_SURFACE_Y = 5
local DEFAULT_TOWER_HP = 1000
local animationPreloadReadyPlayers: { [Player]: boolean } = {}
local towerRecords: { [number]: TowerRecord } = {}
local scheduledThreads: { thread } = {}
local matchTimerThread: thread? = nil
local prepCountdownThread: thread? = nil
local matchStartClock = 0
local currentAreaStageEntry: AreaStageData.AreaStageEntry? = nil
local callbackRegistered = false
local listenerRegistered = false
local isMapPrepared = false

local function safeCancel(thread: thread?)
	if thread ~= nil and coroutine.running() ~= thread then
		pcall(task.cancel, thread)
	end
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
	folder:SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, false)
	folder:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, false)
	folder:SetAttribute(UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE, 0)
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

local function registerListeners()
	if listenerRegistered then return end
	listenerRegistered = true
	local remote = Instance.new("RemoteEvent")
	remote.Name = ANIM_PRELOAD_READY_REMOTE_NAME
	remote.Parent = ensureMatchState()
	remote.OnServerEvent:Connect(function(player: Player)
		animationPreloadReadyPlayers[player] = true
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		animationPreloadReadyPlayers[player] = nil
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

local function collectMatchPreloadUnitIds(areaId: number): { number }
	local unitIds: { number } = {}
	local seen: { [number]: boolean } = {}

	for _, unitId in AreaSummonData.getAllUnitIds(areaId) do
		addPreloadUnitId(unitIds, seen, unitId)
	end

	for _, player in Players:GetPlayers() do
		local playerData = PlayerDataService.get(player)
		if playerData == nil then
			playerData = PlayerDataService.waitFor(player, 2)
		end
		if playerData ~= nil then
			for _, unitId in IngameDeckUtil.extractDeckUnitIds(playerData.Deck) do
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

local function getUnitLevel(unitId: number, teamType: TeamType): number
	if teamType == Enums.TeamType.Red then
		return if currentAreaStageEntry ~= nil then currentAreaStageEntry.UnitLevel else Constants.Unit.DefaultLevel
	end
	for _, player in Players:GetPlayers() do
		local data = PlayerDataService.get(player)
		if data ~= nil then return TowerTierUtil.getUnitLevel(data, unitId) end
	end
	return Constants.Unit.DefaultLevel
end

local function getHp(unitId: number, level: number): number
	local stats = StatUtil.getUnitStats(unitId, level)
	if stats ~= nil then return stats.Hp end
	local base = UnitData.getUnit(unitId)
	return if base ~= nil then base.Hp else DEFAULT_TOWER_HP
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

local function assignMarchGoal(unitId: number, teamType: TeamType)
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

local function endMatch(winner: TeamType?, reason: string)
	if not InGameService.IsMatchActive then return end
	local remaining = InGameService.getRemainingSeconds()
	InGameService.IsMatchActive = false
	InGameService.MatchResult = { Winner = winner, Reason = reason }
	safeCancel(matchTimerThread); matchTimerThread = nil
	for _, thread in scheduledThreads do safeCancel(thread) end
	table.clear(scheduledThreads)
	CostManager.stopMatch(); DeckManager.clearMatch(); CombatService.stop(); CombatService.freezeAllUnitsIdle()
	local state = ensureMatchState()
	state:SetAttribute("MatchPhase", Enums.MatchPhase.Ended)
	state:SetAttribute("Winner", winner or "")
	state:SetAttribute("MatchResultPhase", "Result")
	publishMapActive(false)
	publishMatchState(false)
	if winner == Enums.TeamType.Blue then
		DailyRewardService.grantOnStageClear()
		local stars = AreaStageStars.evaluateEarnedStars({ RemainingSeconds = remaining })
		for _, player in Players:GetPlayers() do
			if player:GetAttribute("TeamType") == Enums.TeamType.Blue then
				player:SetAttribute(MATCH_EARNED_STARS_ATTRIBUTE, AreaStageStars.formatEarnedStarsAttribute(stars))
				AreaRewardService.grantAfterStageClear(player, InGameService.CurrentAreaId, InGameService.CurrentStage, stars)
				StageClearGoldService.grantAfterStageClear(player, InGameService.CurrentAreaId, InGameService.CurrentStage)
			end
		end
	end
	print(`[InGameService] Match ended: {winner or "Draw"} ({reason})`)
end

local function onUnitRemoved(unit: UnitManager.SpawnedUnit)
	local record = towerRecords[unit.Id]
	if record == nil then return end
	towerRecords[unit.Id] = nil
	CombatService.playWorldEffect(IngameConstants.VFX.TowerDestroy, getTowerPosition(record.TowerObject), 1)
	local faction = if record.TeamType == Enums.TeamType.Red then "RedFaction" else "BlueFaction"
	collapseTower(AreaVisualService.getPlacedTowerVisual(1, faction) or record.TowerObject)
	if record.TeamType == Enums.TeamType.Red then
		endMatch(Enums.TeamType.Blue, "Red MainTower destroyed")
	else
		endMatch(Enums.TeamType.Red, "Blue MainTower destroyed")
	end
end

local function spawnTower(entry: AreaSummonData.AreaSummonEntry)
	local tower = MapLayoutUtil.getTower(1, entry.TeamType)
	if tower == nil then return end
	local id = UnitManager.allocateInstanceId()
	local level = getTowerLevel(entry.TeamType)
	local model = UnitModelService.createUnitModel(entry.UnitId, id)
	if model == nil then return end
	local yaw = if entry.TeamType == Enums.TeamType.Red then IngameConstants.TeamYawDegrees.Red else IngameConstants.TeamYawDegrees.Blue
	placeTowerUnit(model, tower, yaw)
	local spawned = UnitManager.SpawnUnit({ InstanceId = id, UnitType = entry.UnitId, Position = getTowerPosition(tower), MaxHealth = getHp(entry.UnitId, level), MoveType = Enums.MoveType.Fix, TeamType = entry.TeamType, Level = level, Model = model, CollisionRadius = getTowerRadius(tower) })
	if spawned == nil then
		UnitModelService.destroyUnitModel(model)
		return
	end
	towerRecords[id] = { UnitId = id, TeamType = entry.TeamType, TowerObject = tower }
end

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

local function startPlaying(summons: { AreaSummonData.AreaSummonEntry })
	if InGameService.IsMatchActive then return end
	InGameService.IsMatchActive = true
	matchStartClock = os.clock()
	ensureMatchState():SetAttribute("MatchPhase", Enums.MatchPhase.Playing)
	publishMatchState(true, Constants.Match.DurationSeconds)
	publishMapActive(true)
	CombatService.setEnabled(true); CombatService.start(); CostManager.startMatch()
	CostManager.setRegen(true, IngameConstants.Energy.NormalEnergyGetSec)
	for _, entry in summons do
		if entry.BaseTowerType == Enums.BaseTowerType.Unit then
			table.insert(scheduledThreads, task.delay(math.max(0, entry.SummonSec), function() spawnStageUnit(entry) end))
		end
	end
	matchTimerThread = task.delay(Constants.Match.DurationSeconds, function() endMatch(Enums.TeamType.Red, "TimeUp: Blue defeated") end)
	print(`[InGameService] Match started. ({Constants.Match.DurationSeconds}s)`)
end

local function returnPlayersToLobby(reason: string)
	warn(`[InGameService] {reason}`)
	for _, player in Players:GetPlayers() do
		local ok, err = LobbyTeleportService.returnToLobby(player)
		if not ok then
			warn(`[InGameService] {player.Name} Lobby 강제 이동 실패: {err}`)
			player:Kick("구슬이 부족하여 로비로 이동합니다.")
		end
	end
end

local function consumeStageOrbsOrReturnToLobby(): boolean
	local areaId = InGameService.CurrentAreaId
	local stage = InGameService.CurrentStage
	local players = Players:GetPlayers()
	if #players == 0 then
		returnPlayersToLobby("스테이지 입장 플레이어가 없어 로비로 이동합니다.")
		return false
	end

	for _, player in players do
		local canEnter, err = FreeOrbService.canEnterStage(player, areaId, stage)
		if not canEnter then
			returnPlayersToLobby(err or "구슬이 부족하여 로비로 이동합니다.")
			return false
		end
	end

	for _, player in players do
		local spent, err = FreeOrbService.trySpendForStage(player, areaId, stage)
		if not spent then
			returnPlayersToLobby(err or "구슬 차감에 실패하여 로비로 이동합니다.")
			return false
		end
	end

	return true
end

function InGameService.init(areaId: number, stage: number?)
	registerListeners()
	for _, thread in scheduledThreads do safeCancel(thread) end
	table.clear(scheduledThreads); safeCancel(matchTimerThread); safeCancel(prepCountdownThread)
	InGameService.CurrentAreaId = areaId
	InGameService.CurrentStage = if typeof(stage) == "number" and stage > 0 then math.floor(stage) else 1
	currentAreaStageEntry = AreaStageData.getStage(areaId, InGameService.CurrentStage)
	InGameService.IsMatchActive = false; InGameService.MatchResult = nil; matchStartClock = 0
	isMapPrepared = false
	table.clear(towerRecords); table.clear(animationPreloadReadyPlayers)
	local state = ensureMatchState()
	state:SetAttribute("Stage", InGameService.CurrentStage); state:SetAttribute("Winner", ""); state:SetAttribute("MatchResultPhase", "")
	state:SetAttribute("MatchPhase", Enums.MatchPhase.Preparation); state:SetAttribute("MatchPrepStartUnix", TimeUtil.getCurrentUnixTime()); state:SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, false)
	state:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, false)
	state:SetAttribute(UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE, 0)
	-- 입장 준비 화면부터 결과 화면 전까지 단일 전장 카메라를 고정합니다.
	publishMatchState(false); publishMapActive(true)
	CostManager.setRegen(false); CombatService.setEnabled(false); DeckManager.initMatchForAllPlayers()
	local summons = AreaSummonData.getAreaSummons(areaId)
	if summons == nil then
		warn(`[InGameService] Area '{areaId}' has no summon data.`)
		ensureMatchState():SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, true)
		return
	end
	task.spawn(function()
		local preloadCount = 0
		local warmed, warmErr = pcall(function()
			preloadCount = UnitModelService.prepareMatchUnitPreload(collectMatchPreloadUnitIds(areaId))
		end)
		if not warmed then
			warn(`[InGameService] Unit model preload failed: {warmErr}`)
		end
		local state = ensureMatchState()
		state:SetAttribute(UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE, preloadCount)
		state:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, true)
	end)
	if not callbackRegistered then
		UnitManager.onUnitRemoved(onUnitRemoved)
		callbackRegistered = true
	end
	task.spawn(function()
		if not waitForMap() then return end
		AreaVisualService.apply(areaId)
		local spawnedTowers: { [TeamType]: boolean } = {}
		for _, entry in summons do
			if entry.BaseTowerType == Enums.BaseTowerType.MainTower and not spawnedTowers[entry.TeamType] then
				spawnTower(entry); spawnedTowers[entry.TeamType] = true
			end
		end
		isMapPrepared = spawnedTowers[Enums.TeamType.Red] == true and spawnedTowers[Enums.TeamType.Blue] == true
		if not isMapPrepared then
			warn("[InGameService] RedFaction/BlueFaction MainTower 소환 데이터를 모두 찾지 못했습니다.")
		end
	end)
	prepCountdownThread = task.spawn(function()
		local preloadDeadline = os.clock() + Constants.Match.AnimPreloadTimeoutSeconds
		local mapDeadline = os.clock() + Constants.Match.MapLoadTimeoutSeconds
		while not isMapPrepared and os.clock() < mapDeadline do task.wait() end
		if not isMapPrepared then return end
		-- Ready 는 오버레이가 끝나면 바로 나갑니다. Go 는 Ready 최소 시간 이후, 프리로드가 끝난 뒤에 시작합니다.
		local prepStart = ensureMatchState():GetAttribute("MatchPrepStartUnix")
		if typeof(prepStart) ~= "number" then
			return
		end
		local readyEndsAt = prepStart + Constants.Match.PrepOverlaySeconds + Constants.Match.PrepReadySeconds
		while TimeUtil.getCurrentUnixTime() < readyEndsAt do task.wait() end
		waitForMatchPreload(preloadDeadline)
		if not consumeStageOrbsOrReturnToLobby() then
			return
		end
		ensureMatchState():SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, true)
		task.wait(Constants.Match.PrepGoSeconds)
		startPlaying(summons)
	end)
end

function InGameService.getRemainingSeconds(): number
	if not InGameService.IsMatchActive then return 0 end
	return math.max(0, Constants.Match.DurationSeconds - (os.clock() - matchStartClock))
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

ensureMatchState()
return InGameService
