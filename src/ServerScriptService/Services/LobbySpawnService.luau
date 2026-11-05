--!strict
--[[
	LobbySpawnService (Server, Lobby)
	역할: CharacterAutoLoads 가 꺼진 로비에서 진행도에 맞는 SpawnLocation 을 켜고 캐릭터를 불러옵니다.

	규칙:
	  - 속성 던전에서 돌아온 직후: Workspace.Areas.AreaN.SpawnLocation
	  - 레이드에서 돌아온 직후: Workspace.Areas.AreaN.SpawnLocation
	  - EnteredArea1Stage1 이 없으면 최초 진입: Workspace.SpawnLocation
	  - 1지역 1스테이지에 들어간 기록이 있으면 12지역 10스테이지 클리어 전: Workspace.Areas.AreaN.SpawnLocation
	    스테이지를 깨지 않았어도 다시 로비에 오면 진행 지역 스폰을 켭니다.
	  - 12지역 10스테이지 클리어 후: Workspace.SpawnLocation
	  - 고른 SpawnLocation 이 없으면 Workspace.SpawnLocation

	SpawnLocation.Enabled 는 서버에 하나뿐이라, 다른 유저의 스폰은 끄지 않습니다.
	이 유저는 Player.RespawnLocation 으로 자신의 위치에만 나타납니다.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
local Enums = require(Shared:WaitForChild("Enums"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local AREAS_FOLDER_NAME = "Areas"
local SPAWN_NAME = "SpawnLocation"
local ELEMENT_SPAWN_FIELD = "ElementSpawnAreaId"
local RAID_SPAWN_FIELD = "RaidSpawnAreaId"
local SPAWN_WAIT_SECONDS = 15

local LobbySpawnService = {}

local isInitialized = false
local loadingCharacter: { [Player]: boolean } = {}
local deathBound: { [Player]: boolean } = {}

local function findSpawnLocation(parent: Instance?): SpawnLocation?
	if parent == nil then
		return nil
	end

	local child = parent:FindFirstChild(SPAWN_NAME)
	if child ~= nil and child:IsA("SpawnLocation") then
		return child
	end

	return nil
end

local function waitForDefaultSpawn(): SpawnLocation?
	local existing = findSpawnLocation(Workspace)
	if existing ~= nil then
		return existing
	end

	local child = Workspace:WaitForChild(SPAWN_NAME, SPAWN_WAIT_SECONDS)
	if child ~= nil and child:IsA("SpawnLocation") then
		return child
	end

	return nil
end

local function waitForAreaSpawn(areaId: number): SpawnLocation?
	local areas = Workspace:FindFirstChild(AREAS_FOLDER_NAME)
	if areas == nil then
		areas = Workspace:WaitForChild(AREAS_FOLDER_NAME, SPAWN_WAIT_SECONDS)
	end
	if areas == nil then
		return nil
	end

	local folder = areas:FindFirstChild(`Area{areaId}`)
	if folder == nil then
		folder = areas:WaitForChild(`Area{areaId}`, SPAWN_WAIT_SECONDS)
	end
	if folder == nil then
		return nil
	end

	local existing = findSpawnLocation(folder)
	if existing ~= nil then
		return existing
	end

	local child = folder:WaitForChild(SPAWN_NAME, SPAWN_WAIT_SECONDS)
	if child ~= nil and child:IsA("SpawnLocation") then
		return child
	end

	return nil
end

local function readElementReturnAreaId(player: Player): number?
	local joinData = player:GetJoinData()
	local teleportData = joinData.TeleportData
	if typeof(teleportData) ~= "table" then
		return nil
	end

	local value = (teleportData :: { [string]: unknown })[ELEMENT_SPAWN_FIELD]
	if typeof(value) ~= "number" or value ~= math.floor(value) or value <= 0 then
		return nil
	end

	local area = AreaData.getArea(value)
	if area == nil or area.AreaType ~= Enums.AreaType.Element then
		return nil
	end

	return value
end

local function readRaidReturnAreaId(player: Player): number?
	local joinData = player:GetJoinData()
	local teleportData = joinData.TeleportData
	if typeof(teleportData) ~= "table" then
		return nil
	end

	local value = (teleportData :: { [string]: unknown })[RAID_SPAWN_FIELD]
	if typeof(value) ~= "number" or value ~= math.floor(value) or value <= 0 then
		return nil
	end

	local area = AreaData.getArea(value)
	if area == nil or area.AreaType ~= Enums.AreaType.Raid then
		return nil
	end

	return value
end

local function chooseSpawn(player: Player): SpawnLocation?
	local elementAreaId = readElementReturnAreaId(player)
	if elementAreaId ~= nil then
		local elementSpawn = waitForAreaSpawn(elementAreaId)
		if elementSpawn ~= nil then
			return elementSpawn
		end

		warn(`[LobbySpawn] Area{elementAreaId}.SpawnLocation 이 없어 Workspace.SpawnLocation 을 사용합니다.`)
	end

	local raidAreaId = readRaidReturnAreaId(player)
	if raidAreaId ~= nil then
		local raidSpawn = waitForAreaSpawn(raidAreaId)
		if raidSpawn ~= nil then
			return raidSpawn
		end

		warn(`[LobbySpawn] Area{raidAreaId}.SpawnLocation 이 없어 Workspace.SpawnLocation 을 사용합니다.`)
	end

	local areaId = AreaProgress.getLobbySpawnAreaId(PlayerDataService.get(player))
	if areaId ~= nil then
		local areaSpawn = waitForAreaSpawn(areaId)
		if areaSpawn ~= nil then
			return areaSpawn
		end

		warn(`[LobbySpawn] Area{areaId}.SpawnLocation 이 없어 Workspace.SpawnLocation 을 사용합니다.`)
	end

	return waitForDefaultSpawn()
end

local function bindDeathRespawn(player: Player)
	if deathBound[player] then
		return
	end
	deathBound[player] = true

	player.CharacterAdded:Connect(function(character: Model)
		local humanoid = character:WaitForChild("Humanoid", 10)
		if humanoid == nil or not humanoid:IsA("Humanoid") then
			return
		end

		humanoid.Died:Connect(function()
			task.delay(Players.RespawnTime, function()
				if player.Parent == nil then
					return
				end
				if player.Character ~= nil and player.Character ~= character then
					return
				end
				LobbySpawnService.loadCharacter(player)
			end)
		end)
	end)
end

function LobbySpawnService.loadCharacter(player: Player)
	if player.Parent == nil or loadingCharacter[player] then
		return
	end

	loadingCharacter[player] = true
	bindDeathRespawn(player)

	local spawn = chooseSpawn(player)
	if spawn ~= nil then
		spawn.Enabled = true
		player.RespawnLocation = spawn
	else
		warn(`[LobbySpawn] {player.Name} SpawnLocation 을 찾지 못해 기본 위치에 불러옵니다.`)
	end

	local loaded = pcall(function()
		player:LoadCharacter()
	end)
	loadingCharacter[player] = false

	if not loaded then
		warn(`[LobbySpawn] {player.Name} 캐릭터를 불러오지 못했습니다.`)
	end
end

function LobbySpawnService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	Players.CharacterAutoLoads = false
	PlayerDataService.onLoaded(function(player: Player)
		LobbySpawnService.loadCharacter(player)
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		loadingCharacter[player] = nil
		deathBound[player] = nil
	end)

	for _, player in Players:GetPlayers() do
		if PlayerDataService.get(player) ~= nil then
			task.spawn(LobbySpawnService.loadCharacter, player)
		end
	end
end

return LobbySpawnService
