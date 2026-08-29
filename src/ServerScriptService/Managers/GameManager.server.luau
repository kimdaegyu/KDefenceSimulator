--!strict
--[[
	GameManager (Server)
	역할: 매치 흐름을 총괄하고 Managers·Services를 초기화합니다.
]]

local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local StatUtil = require(Util:WaitForChild("StatUtil"))
local StageData = require(Data:WaitForChild("StageData"))
local StageProgress = require(Shared:WaitForChild("StageProgress"))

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

local GameManager = {}

function GameManager.init()
	StatUtil.init()
	-- 다른 시스템이 유저 데이터를 참조하기 전에 로드가 시작되도록 가장 먼저 초기화합니다.
	PlayerDataService.init()
	CollisionService.init()
	TeamService.init()
	CostManager.init()
	CombatService.init()
	MovementService.init()
	TargetingService.init()
	UnitManager.init()
	DeckManager.init()
	PlacementManager.init()

	-- 로비 Play 버튼이 넘긴 StageId / Step 을 첫 입장 플레이어 JoinData 에서 읽습니다.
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

		local stageId = 1
		local step = 1
		local joinData = player:GetJoinData()
		local teleportData = joinData.TeleportData
		if typeof(teleportData) == "table" then
			local incoming = teleportData :: { [string]: unknown }
			local incomingStageId = readPositiveInt(incoming.StageId)
			local incomingStep = readPositiveInt(incoming.Step)
			if incomingStageId ~= nil then
				stageId = incomingStageId
			end
			if incomingStep ~= nil then
				step = incomingStep
			end
		end

		if StageData.getStage(stageId) == nil then
			warn(`[GameManager] Teleport StageId({stageId}) 가 StageDataSheet 에 없어 기본 입장으로 보정합니다.`)
		end

		local playerData = PlayerDataService.waitFor(player)
		local resolvedStageId, resolvedStep = StageProgress.resolveMatchEntry(playerData, stageId, step)
		if resolvedStageId ~= stageId or resolvedStep ~= step then
			warn(
				`[GameManager] 입장 불가 Stage {stageId} Step {step} 을 `
					.. `Stage {resolvedStageId} Step {resolvedStep} 로 보정했습니다.`
			)
		end

		InGameService.init(resolvedStageId, resolvedStep)
	end)
end

GameManager.init()
