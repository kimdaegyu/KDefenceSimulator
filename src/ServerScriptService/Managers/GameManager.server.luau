--!strict
--[[
	GameManager (Server)
	역할: 매치 흐름을 총괄하고 Managers·Services를 초기화합니다.
]]

local ServerScriptService = game:GetService("ServerScriptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local StatUtil = require(Util:WaitForChild("StatUtil"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")

local UnitManager = require(Managers:WaitForChild("UnitManager"))
local PlacementManager = require(Managers:WaitForChild("PlacementManager"))
local CostManager = require(Managers:WaitForChild("CostManager"))
local CombatService = require(Services:WaitForChild("CombatService"))
local InGameService = require(Services:WaitForChild("InGameService"))
local MovementService = require(Services:WaitForChild("MovementService"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local TargetingService = require(Services:WaitForChild("TargetingService"))
local TeamService = require(Services:WaitForChild("TeamService"))

local GameManager = {}

function GameManager.init()
	StatUtil.init()
	-- 다른 시스템이 유저 데이터를 참조하기 전에 로드가 시작되도록 가장 먼저 초기화합니다.
	PlayerDataService.init()
	TeamService.init()
	CostManager.init()
	CombatService.init()
	MovementService.init()
	TargetingService.init()
	UnitManager.init()
	PlacementManager.init(1) -- StageDataSheet.Id = 1 (Stage1)

	-- TODO: 맵 로드 후 실제 본진 위치로 교체 (Workspace의 BasePoint 파트 참조)
	MovementService.setBasePoints({
		Vector3.new(-40, 0, 0),
		Vector3.new(0, 0, -40),
		Vector3.new(40, 0, 0),
	})

	-- 인게임 매치 시작 (초기 타워 배치 + 3분 타이머)
	InGameService.init(1) -- StageDataSheet.Id = 1 (Stage1)
end

GameManager.init()
