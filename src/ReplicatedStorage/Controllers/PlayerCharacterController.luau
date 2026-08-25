--!strict
--[[
	PlayerCharacterController (Client)
	역할: 인게임에서 로컬 플레이어 캐릭터를 반투명하게 표시합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local PlayerCharacterController = {}

local MATCH_STATE_NAME = "MatchState"
local PLAYER_LOCAL_TRANSPARENCY = 0.5

local player = Players.LocalPlayer
local isInitialized = false
local isMatchActive = false
local activeCharacter: Model? = nil
local descendantConnection: RBXScriptConnection? = nil

local function getMatchState(): Folder?
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState and matchState:IsA("Folder") then
		return matchState
	end
	return nil
end

local function readMatchActive(): boolean
	local matchState = getMatchState()
	return matchState ~= nil and matchState:GetAttribute("IsMatchActive") == true
end

local function applyPartTransparency(part: BasePart)
	part.LocalTransparencyModifier = if isMatchActive then PLAYER_LOCAL_TRANSPARENCY else 0
end

local function applyCharacterTransparency(character: Model)
	for _, descendant in character:GetDescendants() do
		if descendant:IsA("BasePart") then
			applyPartTransparency(descendant)
		end
	end
end

local function clearCharacterBindings()
	if descendantConnection then
		descendantConnection:Disconnect()
		descendantConnection = nil
	end
	activeCharacter = nil
end

local function refreshCharacterTransparency()
	local character = activeCharacter
	if character == nil then
		return
	end
	applyCharacterTransparency(character)
end

local function onCharacterAdded(character: Model)
	clearCharacterBindings()
	activeCharacter = character
	refreshCharacterTransparency()

	descendantConnection = character.DescendantAdded:Connect(function(descendant)
		if descendant:IsA("BasePart") then
			applyPartTransparency(descendant)
		end
	end)
end

local function onCharacterRemoving()
	clearCharacterBindings()
end

local function bindMatchState()
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState == nil then
		matchState = ReplicatedStorage:WaitForChild(MATCH_STATE_NAME, 15)
	end
	if matchState == nil or not matchState:IsA("Folder") then
		return
	end

	isMatchActive = readMatchActive()
	refreshCharacterTransparency()

	matchState:GetAttributeChangedSignal("IsMatchActive"):Connect(function()
		isMatchActive = readMatchActive()
		refreshCharacterTransparency()
	end)
end

function PlayerCharacterController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	player.CharacterAdded:Connect(onCharacterAdded)
	player.CharacterRemoving:Connect(onCharacterRemoving)

	if player.Character then
		onCharacterAdded(player.Character)
	end

	task.defer(bindMatchState)
end

return PlayerCharacterController
