--!strict
--[[
	PlayerMoveSpeedService (Server, Lobby·Game)
	역할: 16 * TowerTierDataSheet.Speed 를 플레이어 캐릭터의 기본 WalkSpeed 로 적용합니다.
	      소환 유닛의 MoveSpeed 와 타워 공격 속도는 바꾸지 않습니다.
	      이동 불가(WalkSpeed 0)와, 마지막으로 적용한 기본 속도와 다른 임시 속도는 유지합니다.
	      그 속도가 이전 기본 속도로 돌아오면 현재 티어 속도로 다시 맞춥니다.
	      알림 팝업이 대기 중이어도 속도 갱신은 미루지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Services = script.Parent
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local TowerTierUtil = require(Shared:WaitForChild("Util"):WaitForChild("TowerTierUtil"))

local BASE_ATTRIBUTE = "BaseWalkSpeed"
local APPLIED_ATTRIBUTE = "AppliedBaseWalkSpeed"
local WALK_SPEED_EPSILON = 0.05
-- 스폰 직후 엔진이 되돌리는 기본값입니다. 티어 Speed 가 이 값이면 구분하지 않습니다.
local ENGINE_DEFAULT_WALK_SPEED = 16
local SPAWN_FORCE_SECONDS = 1

local PlayerMoveSpeedService = {}

local isInitialized = false
local applying: { [Humanoid]: boolean } = {}
local playerConnections: { [Player]: { RBXScriptConnection } } = {}
local characterConnections: { [Player]: { RBXScriptConnection } } = {}
local spawnForceUntil: { [Model]: number } = {}

local function isForcing(humanoid: Humanoid): boolean
	local character = humanoid.Parent
	if character == nil or not character:IsA("Model") then
		return false
	end
	return os.clock() < (spawnForceUntil[character] or 0)
end

local function writeBase(humanoid: Humanoid, speed: number, replaceDefault: boolean?)
	humanoid:SetAttribute(BASE_ATTRIBUTE, speed)
	local current = humanoid.WalkSpeed
	local applied = humanoid:GetAttribute(APPLIED_ATTRIBUTE)
	if current <= 0 and typeof(applied) == "number" then
		return
	end
	-- 빠르게 걷기나 가속·감속이 기본 속도와 다른 값을 쓰고 있으면 그 값을 유지합니다.
	if
		not replaceDefault
		and typeof(applied) == "number"
		and applied > 0
		and current > 0
		and math.abs(current - applied) >= WALK_SPEED_EPSILON
	then
		return
	end
	if math.abs(current - speed) < WALK_SPEED_EPSILON then
		humanoid:SetAttribute(APPLIED_ATTRIBUTE, speed)
		return
	end

	applying[humanoid] = true
	humanoid.WalkSpeed = speed
	humanoid:SetAttribute(APPLIED_ATTRIBUTE, speed)
	applying[humanoid] = nil
end

local function onWalkSpeedChanged(player: Player, humanoid: Humanoid)
	if applying[humanoid] or humanoid.Parent == nil or player.Character ~= humanoid.Parent then
		return
	end
	local base = humanoid:GetAttribute(BASE_ATTRIBUTE)
	if typeof(base) ~= "number" or base <= 0 then
		return
	end
	local current = humanoid.WalkSpeed
	if current <= 0 then
		return
	end
	if math.abs(current - base) < WALK_SPEED_EPSILON then
		humanoid:SetAttribute(APPLIED_ATTRIBUTE, base)
		return
	end
	local applied = humanoid:GetAttribute(APPLIED_ATTRIBUTE)
	local restoredPrevious = typeof(applied) == "number"
		and math.abs(current - applied) < WALK_SPEED_EPSILON
		and math.abs(applied - base) >= WALK_SPEED_EPSILON
	local spawnDefault = isForcing(humanoid)
		and math.abs(current - ENGINE_DEFAULT_WALK_SPEED) < WALK_SPEED_EPSILON
		and math.abs(base - ENGINE_DEFAULT_WALK_SPEED) >= WALK_SPEED_EPSILON
	if restoredPrevious or spawnDefault then
		writeBase(humanoid, base, true)
	end
end

local function apply(player: Player)
	local data = PlayerDataService.get(player)
	local character = player.Character
	if data == nil or character == nil then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return
	end

	writeBase(humanoid, TowerTierUtil.getBaseMoveSpeed(data), false)
end

local function clearCharacterConnections(player: Player)
	local list = characterConnections[player]
	if list == nil then
		return
	end
	for _, connection in list do
		connection:Disconnect()
	end
	table.clear(list)
end

local function bindCharacter(player: Player, character: Model)
	clearCharacterConnections(player)
	local previous = spawnForceUntil
	for model in previous do
		if model.Parent == nil then
			previous[model] = nil
		end
	end
	spawnForceUntil[character] = os.clock() + SPAWN_FORCE_SECONDS

	local list = characterConnections[player]
	if list == nil then
		list = {}
		characterConnections[player] = list
	end

	local function bindHumanoid(humanoid: Humanoid)
		table.insert(list, humanoid:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
			onWalkSpeedChanged(player, humanoid)
		end))
		apply(player)
		task.defer(function()
			if player.Parent ~= nil and player.Character == character then
				apply(player)
			end
		end)
	end

	local existing = character:FindFirstChildOfClass("Humanoid")
	if existing ~= nil then
		bindHumanoid(existing)
	end
	table.insert(list, character.ChildAdded:Connect(function(child: Instance)
		if child:IsA("Humanoid") then
			bindHumanoid(child)
		end
	end))
end

local function watch(player: Player)
	if playerConnections[player] ~= nil then
		return
	end
	local list = {}
	playerConnections[player] = list
	characterConnections[player] = {}
	if player.Character ~= nil then
		bindCharacter(player, player.Character)
	end
	table.insert(list, player.CharacterAdded:Connect(function(character: Model)
		bindCharacter(player, character)
	end))
end

local function unwatch(player: Player)
	local list = playerConnections[player]
	if list ~= nil then
		for _, connection in list do
			connection:Disconnect()
		end
	end
	clearCharacterConnections(player)
	playerConnections[player] = nil
	characterConnections[player] = nil
	local character = player.Character
	if character ~= nil then
		spawnForceUntil[character] = nil
	end
end

function PlayerMoveSpeedService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	PlayerDataService.onLoaded(function(player: Player)
		apply(player)
	end)
	PlayerDataService.onUpdated(function(player: Player)
		apply(player)
	end)

	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(unwatch)
end

return PlayerMoveSpeedService
