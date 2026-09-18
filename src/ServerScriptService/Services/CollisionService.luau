--!strict
--[[
	CollisionService
	역할: 플레이어·소환 유닛·유닛 차단벽 충돌 그룹을 등록하고 할당합니다.
	      Player 는 Unit 과 충돌하지 않습니다.
	      UnitBlocker 는 Player 와만 충돌해 유저 캐릭터 이동을 막고, Unit 은 통과시킵니다.
]]

local PhysicsService = game:GetService("PhysicsService")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local CollisionService = {}

local PLAYER_GROUP = "Player"
local UNIT_GROUP = "Unit"
local UNIT_BLOCKER_GROUP = "UnitBlocker"

local isInitialized = false

local function ensureCollisionGroup(groupName: string)
	if not PhysicsService:IsCollisionGroupRegistered(groupName) then
		PhysicsService:RegisterCollisionGroup(groupName)
	end
end

local function registerCollisionGroups()
	ensureCollisionGroup(PLAYER_GROUP)
	ensureCollisionGroup(UNIT_GROUP)
	ensureCollisionGroup(UNIT_BLOCKER_GROUP)

	PhysicsService:CollisionGroupSetCollidable(PLAYER_GROUP, UNIT_GROUP, false)
	PhysicsService:CollisionGroupSetCollidable(UNIT_GROUP, UNIT_BLOCKER_GROUP, false)
	PhysicsService:CollisionGroupSetCollidable(PLAYER_GROUP, UNIT_BLOCKER_GROUP, true)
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

local function hasUnitBlockerAncestor(instance: Instance): boolean
	local current: Instance? = instance
	while current ~= nil and current ~= Workspace do
		if current.Name == UNIT_BLOCKER_GROUP then
			return true
		end
		current = current.Parent
	end
	return false
end

local function assignUnitBlockerPart(part: BasePart)
	part.CanCollide = true
	assignPartCollisionGroup(part, UNIT_BLOCKER_GROUP)
end

local function assignUnitBlockerInstance(instance: Instance)
	if instance:IsA("BasePart") then
		assignUnitBlockerPart(instance)
	end

	if instance.Name ~= UNIT_BLOCKER_GROUP then
		return
	end

	for _, descendant in instance:GetDescendants() do
		if descendant:IsA("BasePart") then
			assignUnitBlockerPart(descendant)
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

local function bindExistingUnitBlockers(root: Instance)
	if root.Name == UNIT_BLOCKER_GROUP then
		assignUnitBlockerInstance(root)
	end

	for _, descendant in root:GetDescendants() do
		if descendant.Name == UNIT_BLOCKER_GROUP then
			assignUnitBlockerInstance(descendant)
		end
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

	model.DescendantAdded:Connect(function(descendant)
		if descendant:IsA("BasePart") then
			descendant.CanCollide = false
			descendant.CanTouch = false
			assignPartCollisionGroup(descendant, UNIT_GROUP)
		end
	end)
end

function CollisionService.assignUnitBlocker(instance: Instance)
	assignUnitBlockerInstance(instance)
end

function CollisionService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	registerCollisionGroups()

	Workspace.DescendantAdded:Connect(function(descendant)
		if descendant.Name == UNIT_BLOCKER_GROUP then
			assignUnitBlockerInstance(descendant)
		elseif descendant:IsA("BasePart") and hasUnitBlockerAncestor(descendant) then
			assignUnitBlockerPart(descendant)
		end
	end)
	bindExistingUnitBlockers(Workspace)

	Players.PlayerAdded:Connect(onPlayerAdded)
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

return CollisionService
