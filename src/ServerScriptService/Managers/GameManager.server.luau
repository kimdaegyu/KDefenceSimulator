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
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local StatUtil = require(Util:WaitForChild("StatUtil"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))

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
local AuraService = require(Services:WaitForChild("AuraService"))
local StudioCheatService = require(Services:WaitForChild("StudioCheatService"))
local ProjectileService = require(Services:WaitForChild("ProjectileService"))
local FreeOrbService = require(Services:WaitForChild("FreeOrbService"))

local GameManager = {}

function GameManager.init()
	StatUtil.init()
	-- 다른 시스템이 유저 데이터를 참조하기 전에 로드가 시작되도록 가장 먼저 초기화합니다.
	PlayerDataService.setApplyDefaultAuraOnLoad(true)
	PlayerDataService.init()
	require(Services:WaitForChild("DialogueCueService")).init("Game")
	require(Services:WaitForChild("SettingsService")).init()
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

	-- 로비 Play 버튼이 넘긴 AreaId / Stage 를 첫 입장 플레이어 JoinData 에서 읽습니다.
	task.spawn(function()
		local player = Players:GetPlayers()[1]
		if player == nil then
			player = Players.PlayerAdded:Wait()
		end

		local function readPositiveInt(value: unknown): number?
			if typeof(value) ~= "number" or value <= 0 then
				return nil
			end

			return math.floor(value)
		end

		local areaId = 1
		local stage = 1
		local usedStudioTest = false

		if RunService:IsStudio() and IngameConstants.StudioTest.Enabled then
			areaId = math.max(1, math.floor(IngameConstants.StudioTest.AreaId))
			stage = math.max(1, math.floor(IngameConstants.StudioTest.Stage))
			usedStudioTest = true
		else
			local joinData = player:GetJoinData()
			local teleportData = joinData.TeleportData
			if typeof(teleportData) == "table" then
				local incoming = teleportData :: { [string]: unknown }
				local incomingAreaId = readPositiveInt(incoming.AreaId) or readPositiveInt(incoming.StageId)
				local incomingStage = readPositiveInt(incoming.Stage) or readPositiveInt(incoming.Step)
				if incomingAreaId ~= nil then
					areaId = incomingAreaId
				end
				if incomingStage ~= nil then
					stage = incomingStage
				end
			end
		end

		if usedStudioTest then
			print(`[GameManager] StudioTest Area {areaId} Stage {stage} 로 매치를 시작합니다.`)
		end

		if AreaData.getArea(areaId) == nil then
			warn(`[GameManager] AreaId({areaId}) 가 AreaDataSheet 에 없어 Area 1 Stage 1 로 보정합니다.`)
			areaId = 1
			stage = 1
		end

		local resolvedAreaId = areaId
		local resolvedStage = stage
		if not usedStudioTest then
			local playerData = PlayerDataService.waitFor(player)
			resolvedAreaId, resolvedStage = AreaProgress.resolveMatchEntry(playerData, areaId, stage)
			if resolvedAreaId ~= areaId or resolvedStage ~= stage then
				warn(
					`[GameManager] 입장 불가 Area {areaId} Stage {stage} 을 `
						.. `Area {resolvedAreaId} Stage {resolvedStage} 로 보정했습니다.`
				)
			end
		end

		InGameService.init(resolvedAreaId, resolvedStage)
		if resolvedAreaId == 1 and resolvedStage == 1 then
			local function markEntered(target: Player)
				task.spawn(function()
					if PlayerDataService.waitFor(target, 30) == nil or target.Parent == nil then
						return
					end
					PlayerDataService.update(target, function(draft)
						draft.Account.EnteredArea1Stage1 = true
					end)
				end)
			end
			for _, target in Players:GetPlayers() do
				markEntered(target)
			end
			Players.PlayerAdded:Connect(markEntered)
		end
	end)
end

GameManager.init()
