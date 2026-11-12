--!strict
--[[
	CollisionService
	역할: 플레이어·소환 유닛 충돌 그룹을 등록하고 할당합니다.
	      Player 는 Unit 과 충돌하지 않습니다.
]]

local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")

local CollisionService = {}

local PLAYER_GROUP = "Player"
local UNIT_GROUP = "Unit"

local isInitialized = false
local unitCollisionConnections: { [Model]: RBXScriptConnection } = {}

local function ensureCollisionGroup(groupName: string)
	if not PhysicsService:IsCollisionGroupRegistered(groupName) then
		PhysicsService:RegisterCollisionGroup(groupName)
	end
end

local function registerCollisionGroups()
	ensureCollisionGroup(PLAYER_GROUP)
	ensureCollisionGroup(UNIT_GROUP)

	PhysicsService:CollisionGroupSetCollidable(PLAYER_GROUP, UNIT_GROUP, false)
end

local function assignPartCollisionGroup(part: BasePart, groupName: string)
	part.CollisionGroup = groupName
end

local function assignInstanceCollisionGroup(instance: Instance, groupName: string)
	if instance:IsA("BasePart") then
		assignPartCollisionGroup(instance, groupName)
	end

	for _, descendant in instance:GetDescendants() do
		if descendant:IsA("BasePart") then
			assignPartCollisionGroup(descendant, groupName)
		end
	end
end

local function bindCharacterCollision(character: Model)
	assignInstanceCollisionGroup(character, PLAYER_GROUP)

	character.DescendantAdded:Connect(function(descendant)
		if descendant:IsA("BasePart") then
			assignPartCollisionGroup(descendant, PLAYER_GROUP)
		end
	end)
end

local function onPlayerAdded(player: Player)
	player.CharacterAdded:Connect(bindCharacterCollision)
	if player.Character then
		bindCharacterCollision(player.Character)
	end
end

function CollisionService.assignUnitCollision(model: Model)
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.CanCollide = false
			descendant.CanTouch = false
			assignPartCollisionGroup(descendant, UNIT_GROUP)
		end
	end

	local existing = unitCollisionConnections[model]
	if existing ~= nil then
		return
	end

	local connection = model.DescendantAdded:Connect(function(descendant)
		if descendant:IsA("BasePart") then
			descendant.CanCollide = false
			descendant.CanTouch = false
			assignPartCollisionGroup(descendant, UNIT_GROUP)
		end
	end)
	unitCollisionConnections[model] = connection
	model.Destroying:Connect(function()
		local current = unitCollisionConnections[model]
		if current ~= nil then
			current:Disconnect()
			unitCollisionConnections[model] = nil
		end
	end)
end

function CollisionService.connectionCount(): number
	local stale: { Model } = {}
	local count = 0
	for model, connection in unitCollisionConnections do
		if model.Parent == nil or not connection.Connected then
			table.insert(stale, model)
		else
			count += 1
		end
	end
	for _, model in stale do
		local connection = unitCollisionConnections[model]
		if connection ~= nil then
			connection:Disconnect()
		end
		unitCollisionConnections[model] = nil
	end
	return count
end

function CollisionService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	registerCollisionGroups()

	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

return CollisionService
