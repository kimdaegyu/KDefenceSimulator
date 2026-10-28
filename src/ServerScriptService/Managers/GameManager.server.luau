--!strict
--[[
	GameManager (Server)
	역할: 매치 흐름을 총괄하고 Managers·Services를 초기화합니다.
]]

local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local StatUtil = require(Util:WaitForChild("StatUtil"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")

local UnitManager = require(Managers:WaitForChild("UnitManager"))
local DeckManager = require(Managers:WaitForChild("DeckManager"))
local PlacementManager = require(Managers:WaitForChild("PlacementManager"))
local CostManager = require(Managers:WaitForChild("CostManager"))
local CombatService = require(Services:WaitForChild("CombatService"))
local InGameService = require(Services:WaitForChild("InGameService"))
local MovementService = require(Services:WaitForChild("MovementService"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local TargetingService = require(Services:WaitForChild("TargetingService"))
local TeamService = require(Services:WaitForChild("TeamService"))
local CollisionService = require(Services:WaitForChild("CollisionService"))
local LobbyTeleportService = require(Services:WaitForChild("LobbyTeleportService"))
local AreaTeleportService = require(Services:WaitForChild("AreaTeleportService"))
local LoadingGateService = require(Services:WaitForChild("LoadingGateService"))
local AuraService = require(Services:WaitForChild("AuraService"))
local StudioCheatService = require(Services:WaitForChild("StudioCheatService"))
local ProjectileService = require(Services:WaitForChild("ProjectileService"))
local FreeOrbService = require(Services:WaitForChild("FreeOrbService"))

local GameManager = {}

function GameManager.init()
	StatUtil.init()
	-- 다른 시스템이 유저 데이터를 참조하기 전에 로드가 시작되도록 가장 먼저 초기화합니다.
	PlayerDataService.setApplyDefaultAuraOnLoad(true)
	require(Services:WaitForChild("PlayerMoveSpeedService")).init()
	PlayerDataService.init()
	require(Services:WaitForChild("TitleService")).init()
	require(Services:WaitForChild("DialogueCueService")).init("Game")
	require(Services:WaitForChild("SettingsService")).init()
	require(Services:WaitForChild("DeckService")).init()
	StudioCheatService.init()
	FreeOrbService.init()
	CollisionService.init()
	TeamService.init()
	CostManager.init()
	CombatService.init()
	ProjectileService.init()
	MovementService.init()
	TargetingService.init()
	UnitManager.init()
	AuraService.init()
	DeckManager.init()
	PlacementManager.init()
	LobbyTeleportService.init()
	AreaTeleportService.init()

	-- 로비 Play 버튼이 넘긴 AreaId / Stage 는 요청값입니다. 확정은 열린 저장 데이터 이후입니다.
	task.spawn(function()
		local owner = Players:GetPlayers()[1]
		if owner == nil then
			owner = Players.PlayerAdded:Wait()
		end
		if owner.Parent == nil then
			return
		end

		local function readPositiveInt(value: unknown): number?
			if typeof(value) ~= "number" or value <= 0 then
				return nil
			end

			return math.floor(value)
		end

		local requestedAreaId = 1
		local requestedStage = 1
		local usedStudioTest = false

		if RunService:IsStudio() and IngameConstants.StudioTest.Enabled then
			requestedAreaId = math.max(1, math.floor(IngameConstants.StudioTest.AreaId))
			requestedStage = math.max(1, math.floor(IngameConstants.StudioTest.Stage))
			usedStudioTest = true
		else
			local joinData = owner:GetJoinData()
			local teleportData = joinData.TeleportData
			if typeof(teleportData) == "table" then
				local incoming = teleportData :: { [string]: unknown }
				local incomingAreaId = readPositiveInt(incoming.AreaId) or readPositiveInt(incoming.StageId)
				local incomingStage = readPositiveInt(incoming.Stage) or readPositiveInt(incoming.Step)
				if incomingAreaId ~= nil then
					requestedAreaId = incomingAreaId
				end
				if incomingStage ~= nil then
					requestedStage = incomingStage
				end
			end
		end

		local entryToken = LoadingGateService.openEntry(owner, requestedAreaId, requestedStage)
		LoadingGateService.onApproved(function(approvedEntryId, approvedOwner, areaId, stage, token)
			if approvedOwner == nil then
				return
			end
			if token ~= entryToken or approvedOwner ~= owner or approvedOwner.Parent == nil then
				return
			end
			if not LoadingPolicy.shouldRecordFirstStageEntry({
				Approved = true,
				Failed = LoadingGateService.isFailed(),
				EntryId = approvedEntryId,
				CurrentEntryId = LoadingGateService.getEntryId(),
				OwnerUserId = owner.UserId,
				PlayerUserId = approvedOwner.UserId,
				PlayerPresent = true,
				AreaId = areaId,
				Stage = stage,
			}) then
				return
			end
			PlayerDataService.update(owner, function(draft)
				draft.Account.EnteredArea1Stage1 = true
			end)
		end)

		local function confirmAndStart(areaId: number, stage: number): boolean
			if owner.Parent == nil or not LoadingGateService.confirmEntry(entryToken, owner, areaId, stage) then
				return false
			end
			if areaId ~= requestedAreaId or stage ~= requestedStage then
				warn(
					`[GameManager] 입장 불가 Area {requestedAreaId} Stage {requestedStage} 을 `
						.. `Area {areaId} Stage {stage} 로 보정했습니다.`
				)
			end
			return InGameService.init(areaId, stage, owner, entryToken) == true
		end

		if usedStudioTest then
			print(`[GameManager] StudioTest Area {requestedAreaId} Stage {requestedStage} 로 매치를 시작합니다.`)
			if not LoadingGateService.markStudioDataReady(entryToken) then
				return
			end
			confirmAndStart(requestedAreaId, requestedStage)
			return
		end

		local outcome = PlayerDataService.waitForOpen(owner, Constants.Loading.ServerDataTimeoutSeconds)
		if not LoadingGateService.completeDataWait(entryToken, owner, outcome) or owner.Parent == nil then
			return
		end
		local playerData = outcome.Data
		if playerData == nil then
			return
		end
		if not DeckRules.allowsEntry(playerData, requestedAreaId) then
			local required, equipped = DeckRules.entryCounts(playerData, requestedAreaId)
			LoadingGateService.fail(
				entryToken,
				DeckRules.ENTRY_BLOCK_CODE,
				DeckRules.entryBlockToken(required, equipped)
			)
			return
		end
		local confirmedAreaId, confirmedStage = AreaProgress.resolveMatchEntry(playerData, requestedAreaId, requestedStage)
		confirmAndStart(confirmedAreaId, confirmedStage)
	end)
end

GameManager.init()
