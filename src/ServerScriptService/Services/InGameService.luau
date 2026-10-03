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
local SmartSummonConfig = require(Services:WaitForChild("SmartSummonConfig"))
local SmartSummonPolicy = require(Services:WaitForChild("SmartSummonPolicy"))
local SmartSummonService = require(Services:WaitForChild("SmartSummonService"))
local StageUnitSpawnService = require(Services:WaitForChild("StageUnitSpawnService"))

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
local matchToken = 0
local smartSummonBlockReason: string? = nil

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
		for _, unitId in stageEntry.SummonUnits do
			addPreloadUnitId(unitIds, seen, unitId)
		end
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
	SmartSummonService.stop(matchToken)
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

local APPEARANCE_WAIT_SECONDS = 8

local function getBluePlayer(): Player?
	for _, player in Players:GetPlayers() do
		if player:GetAttribute("TeamType") == Enums.TeamType.Blue then
			return player
		end
	end
	local players = Players:GetPlayers()
	return players[1]
end

local function waitForAppearanceDescription(player: Player): HumanoidDescription?
	if not player:HasAppearanceLoaded() then
		local loaded = false
		local connection = player.CharacterAppearanceLoaded:Connect(function()
			loaded = true
		end)
		local deadline = os.clock() + APPEARANCE_WAIT_SECONDS
		while not loaded and player.Parent ~= nil and os.clock() < deadline do
			task.wait(0.1)
		end
		connection:Disconnect()
	end

	local character = player.Character
	if character ~= nil then
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid ~= nil then
			local appliedOk, applied = pcall(function()
				return humanoid:GetAppliedDescription()
			end)
			if appliedOk and typeof(applied) == "Instance" and applied:IsA("HumanoidDescription") then
				return applied
			end
		end
	end

	if player.UserId > 0 then
		local userOk, fromUser = pcall(function()
			return Players:GetHumanoidDescriptionFromUserId(player.UserId)
		end)
		if userOk and typeof(fromUser) == "Instance" and fromUser:IsA("HumanoidDescription") then
			return fromUser
		end
	end

	return nil
end

local function createBluePlayerTowerModel(instanceId: number): Model?
	local unitId = Constants.Unit.BluePlayerTowerUnitId
	local player = getBluePlayer()
	if player ~= nil then
		local description = waitForAppearanceDescription(player)
		if description ~= nil then
			local model = UnitModelService.createPlayerAppearanceUnitModel(description, unitId, instanceId)
			description:Destroy()
			if model ~= nil then
				return model
			end
		end
	end

	warn("[InGameService] Blue 타워에 유저 외형을 적용하지 못했습니다. 유닛 2 기본 모델을 사용합니다.")
	local fallback = UnitModelService.createUnitModel(unitId, instanceId)
	if fallback ~= nil then
		fallback:SetAttribute("ProjectileSpawnAttachment", "RightHand")
	end
	return fallback
end

local function spawnMainTower(unitId: number, teamType: TeamType, token: number): boolean
	if token ~= matchToken then
		return false
	end
	local tower = MapLayoutUtil.getTower(1, teamType)
	if tower == nil then
		return false
	end
	local id = UnitManager.allocateInstanceId()
	local level = getTowerLevel(teamType)
	local model = if teamType == Enums.TeamType.Blue
		then createBluePlayerTowerModel(id)
		else UnitModelService.createUnitModel(unitId, id)
	if teamType == Enums.TeamType.Blue then
		unitId = Constants.Unit.BluePlayerTowerUnitId
	end
	if model == nil or token ~= matchToken then
		if model ~= nil then
			UnitModelService.destroyUnitModel(model)
		end
		return false
	end
	local yaw = if teamType == Enums.TeamType.Red then IngameConstants.TeamYawDegrees.Red else IngameConstants.TeamYawDegrees.Blue
	placeTowerUnit(model, tower, yaw)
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
	})
	if spawned == nil or token ~= matchToken then
		if spawned ~= nil then
			UnitManager.RemoveUnit(spawned.Id)
		end
		UnitModelService.destroyUnitModel(model)
		return false
	end
	towerRecords[id] = { UnitId = id, TeamType = teamType, TowerObject = tower }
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

local function buildUnitRecords(level: number): ({ SmartSummonPolicy.UnitRecord }, boolean)
	local records: { SmartSummonPolicy.UnitRecord } = {}
	local levelDefined = true
	for _, unitId in UnitData.getAllUnitIds() do
		local stats = UnitData.getUnit(unitId)
		if stats ~= nil then
			local levelStats = StatUtil.getUnitStats(unitId, level)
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

local function towerView(teamType: TeamType): SmartSummonPolicy.TowerView?
	for id, record in towerRecords do
		if record.TeamType == teamType then
			local unit = UnitManager.getUnit(id)
			local position = getTowerPosition(record.TowerObject)
			if unit ~= nil then
				return { Id = id, Hp = unit.Health, MaxHp = unit.MaxHealth, X = position.X, Z = position.Z }
			end
		end
	end
	return nil
end

local function stageCatalog(stageEntry: AreaStageData.AreaStageEntry): { SmartSummonPolicy.UnitRecord }
	local records = buildUnitRecords(stageEntry.UnitLevel)
	local towerRecordsForTier = buildUnitRecords(stageEntry.TowerTier)
	for _, record in towerRecordsForTier do
		if record.Id == stageEntry.RedTower then
			local replaced = false
			for index, existing in records do
				if existing.Id == record.Id then
					records[index] = record
					replaced = true
				end
			end
			if not replaced then
				table.insert(records, record)
			end
		end
	end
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
		EnergyGetSec = stageEntry.EnergyGetSec,
		AllowedIds = stageEntry.SummonUnits,
		Units = records,
		Seed = math.floor(os.clock() * 1000) % 2147483647 + 1,
		isTokenCurrent = function(): boolean
			return token == matchToken
		end,
		isPlaying = function(): boolean
			return token == matchToken and InGameService.IsMatchActive
		end,
		now = function(): number
			return os.clock()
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
			return {
				Units = units,
				RedTower = towerView(Enums.TeamType.Red),
				BlueTower = towerView(Enums.TeamType.Blue),
				Remaining = InGameService.getRemainingSeconds(),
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

local function startPlaying(_summons: { AreaSummonData.AreaSummonEntry }?, token: number)
	if token ~= matchToken or InGameService.IsMatchActive then return end
	if smartSummonBlockReason ~= nil then
		warn(`[InGameService] SmartSummon 데이터 오류로 매치를 시작하지 않습니다: {smartSummonBlockReason}`)
		return
	end
	InGameService.IsMatchActive = true
	matchStartClock = os.clock()
	ensureMatchState():SetAttribute("MatchPhase", Enums.MatchPhase.Playing)
	publishMatchState(true, Constants.Match.DurationSeconds)
	publishMapActive(true)
	CombatService.setEnabled(true); CombatService.start(); CostManager.startMatch()
	CostManager.setRegen(true, IngameConstants.Energy.NormalEnergyGetSec)
	local smartMode = SmartSummonConfig.Mode == "Smart"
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
	matchTimerThread = task.delay(Constants.Match.DurationSeconds, function()
		if token ~= matchToken then
			return
		end
		endMatch(Enums.TeamType.Red, "TimeUp: Blue defeated")
	end)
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
	local previousToken = matchToken
	SmartSummonService.stop(previousToken)
	matchToken += 1
	local token = matchToken
	registerListeners()
	for _, thread in scheduledThreads do safeCancel(thread) end
	table.clear(scheduledThreads); safeCancel(matchTimerThread); safeCancel(prepCountdownThread)
	InGameService.CurrentAreaId = areaId
	InGameService.CurrentStage = if typeof(stage) == "number" and stage > 0 then math.floor(stage) else 1
	currentAreaStageEntry = AreaStageData.getStage(areaId, InGameService.CurrentStage)
	InGameService.IsMatchActive = false; InGameService.MatchResult = nil; matchStartClock = 0
	isMapPrepared = false
	smartSummonBlockReason = nil
	table.clear(towerRecords); table.clear(animationPreloadReadyPlayers)
	local state = ensureMatchState()
	state:SetAttribute("Stage", InGameService.CurrentStage); state:SetAttribute("Winner", ""); state:SetAttribute("MatchResultPhase", "")
	state:SetAttribute("MatchPhase", Enums.MatchPhase.Preparation); state:SetAttribute("MatchPrepStartUnix", TimeUtil.getCurrentUnixTime()); state:SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, false)
	state:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, false)
	state:SetAttribute(UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE, 0)
	state:SetAttribute("RedEnergy", 0)
	state:SetAttribute("RedEnergyRemainder", 0)
	state:SetAttribute("SmartSummonBlockReason", "")
	-- 입장 준비 화면부터 결과 화면 전까지 단일 전장 카메라를 고정합니다.
	publishMatchState(false); publishMapActive(true)
	CostManager.setRegen(false); CombatService.setEnabled(false); DeckManager.initMatchForAllPlayers()
	local smartMode = SmartSummonConfig.Mode == "Smart"
	local summons = AreaSummonData.getAreaSummons(areaId)
	local stageEntry = currentAreaStageEntry
	if not smartMode and summons == nil then
		warn(`[InGameService] Area '{areaId}' has no summon data.`)
		ensureMatchState():SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, true)
		return
	end
	if smartMode and stageEntry == nil then
		smartSummonBlockReason = "missing-stage"
		warn(`[InGameService] SmartSummon 데이터 오류로 매치를 시작하지 않습니다: {smartSummonBlockReason}`)
		state:SetAttribute("SmartSummonBlockReason", smartSummonBlockReason)
		state:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, true)
		return
	end
	if smartMode and stageEntry ~= nil then
		local report = SmartSummonPolicy.validateStage({
			RedTower = stageEntry.RedTower,
			SummonUnits = stageEntry.SummonUnits,
			RedStartEnergy = stageEntry.RedStartEnergy,
			EnergyGetSec = stageEntry.EnergyGetSec,
			ControlAbility = stageEntry.ControlAbility,
			UnitLevel = stageEntry.UnitLevel,
			TowerTier = stageEntry.TowerTier,
			Units = stageCatalog(stageEntry),
		})
		-- 대공 유닛이 없는 편성처럼 실행 가능한 경고는 매치를 막지 않고 출력하지도 않습니다.
		if not report.Ok then
			smartSummonBlockReason = table.concat(report.Errors, ",")
			warn(`[InGameService] SmartSummon 데이터 오류로 매치를 시작하지 않습니다: {smartSummonBlockReason}`)
			state:SetAttribute("SmartSummonBlockReason", smartSummonBlockReason)
			state:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, true)
			return
		end
	end
	local blueTowerId = Constants.Unit.BluePlayerTowerUnitId
	local redTowerId = if smartMode and stageEntry ~= nil then stageEntry.RedTower else (findMainTowerUnitId(summons, Enums.TeamType.Red) or 0)
	task.spawn(function()
		if token ~= matchToken then
			return
		end
		local preloadCount = 0
		local warmed, warmErr = pcall(function()
			preloadCount = UnitModelService.prepareMatchUnitPreload(collectMatchPreloadUnitIds(areaId, stageEntry, blueTowerId, redTowerId))
		end)
		if token ~= matchToken then
			return
		end
		if not warmed then
			warn(`[InGameService] Unit model preload failed: {warmErr}`)
		end
		local preloadState = ensureMatchState()
		preloadState:SetAttribute(UNIT_MODEL_PRELOAD_COUNT_ATTRIBUTE, preloadCount)
		preloadState:SetAttribute(UNIT_MODEL_PRELOAD_READY_ATTRIBUTE, true)
	end)
	if not callbackRegistered then
		UnitManager.onUnitRemoved(onUnitRemoved)
		callbackRegistered = true
	end
	task.spawn(function()
		if token ~= matchToken or not waitForMap() or token ~= matchToken then
			return
		end
		AreaVisualService.apply(areaId)
		PlacementGeometryUtil.invalidateCaches()
		local redOk = false
		local blueOk = false
		if smartMode and stageEntry ~= nil then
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
		isMapPrepared = redOk and blueOk
		if not isMapPrepared then
			warn("[InGameService] RedFaction/BlueFaction MainTower 생성이 완료되지 않았습니다.")
		end
	end)
	prepCountdownThread = task.spawn(function()
		if token ~= matchToken then
			return
		end
		local preloadDeadline = os.clock() + Constants.Match.AnimPreloadTimeoutSeconds
		local mapDeadline = os.clock() + Constants.Match.MapLoadTimeoutSeconds
		while not isMapPrepared and os.clock() < mapDeadline do
			if token ~= matchToken then
				return
			end
			task.wait()
		end
		if token ~= matchToken or not isMapPrepared then return end
		-- Ready 는 오버레이가 끝나면 바로 나갑니다. Go 는 Ready 최소 시간 이후, 프리로드가 끝난 뒤에 시작합니다.
		local prepStart = ensureMatchState():GetAttribute("MatchPrepStartUnix")
		if typeof(prepStart) ~= "number" then
			return
		end
		local readyEndsAt = prepStart + Constants.Match.PrepOverlaySeconds + Constants.Match.PrepReadySeconds
		while TimeUtil.getCurrentUnixTime() < readyEndsAt do
			if token ~= matchToken then
				return
			end
			task.wait()
		end
		waitForMatchPreload(preloadDeadline)
		if token ~= matchToken or smartSummonBlockReason ~= nil then
			return
		end
		if not consumeStageOrbsOrReturnToLobby() then
			SmartSummonService.stop(token)
			return
		end
		if token ~= matchToken then
			return
		end
		ensureMatchState():SetAttribute(ANIM_PRELOAD_READY_ATTRIBUTE, true)
		task.wait(Constants.Match.PrepGoSeconds)
		if token ~= matchToken then
			return
		end
		startPlaying(summons, token)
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
