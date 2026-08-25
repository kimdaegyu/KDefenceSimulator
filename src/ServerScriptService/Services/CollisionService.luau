--!strict
--[[
	CollisionService
	역할: 플레이어 캐릭터와 소환 유닛(Blue/Red) 간 물리 충돌을 비활성화합니다.
]]

local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")

local CollisionService = {}

local PLAYER_GROUP = "Player"
local UNITS_GROUP = "Units"

local isInitialized = false

local function registerCollisionGroups()
	if not PhysicsService:IsCollisionGroupRegistered(PLAYER_GROUP) then
		PhysicsService:RegisterCollisionGroup(PLAYER_GROUP)
	end
	if not PhysicsService:IsCollisionGroupRegistered(UNITS_GROUP) then
		PhysicsService:RegisterCollisionGroup(UNITS_GROUP)
	end

	PhysicsService:CollisionGroupSetCollidable(PLAYER_GROUP, UNITS_GROUP, false)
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
			assignPartCollisionGroup(descendant, UNITS_GROUP)
		end
	end

	model.DescendantAdded:Connect(function(descendant)
		if descendant:IsA("BasePart") then
			descendant.CanCollide = false
			descendant.CanTouch = false
			assignPartCollisionGroup(descendant, UNITS_GROUP)
		end
	end)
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
