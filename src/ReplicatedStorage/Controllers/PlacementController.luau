--!strict
--[[
	PlacementController
	역할: 카드/키보드 소환 시도를 받아 현재 Phase 의 BluePosition 소환을 서버에 요청합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Controllers = ReplicatedStorage:WaitForChild("Controllers")

local UIController = require(Controllers:WaitForChild("UIController"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))
local LoadingInputLock = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LoadingInputLock"))

local MATCH_STATE_NAME = "MatchState"
local REMOTE_FOLDER_NAME = "PlacementRemotes"
local REQUEST_REMOTE_NAME = "RequestPlacement"

local PlacementController = {}

PlacementController.IsPlacing = false
PlacementController.PreviewPart = nil :: Part?

local requestRemote: RemoteEvent? = nil
local isInitialized = false

local function getMatchState(): Folder?
	local value = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if value ~= nil and value:IsA("Folder") then
		return value
	end
	return nil
end

local function isPlacementAllowed(): boolean
	if SettingsController.isModalOpen() or UIController.isMatchInputLocked() then
		return false
	end

	local matchState = getMatchState()
	if matchState == nil then
		return false
	end

	local resultPhase = matchState:GetAttribute("MatchResultPhase")
	if resultPhase == "Result" then
		return false
	end

	local phase = matchState:GetAttribute("MatchPhase")
	return phase == "Preparation" or phase == "Playing"
end

local function requestSummon(deckIndex: number)
	if not isPlacementAllowed() then
		return
	end

	local unitId = UIController.tryBeginSummon(deckIndex)
	if unitId == nil then
		return
	end

	local remote = requestRemote
	if remote == nil then
		return
	end

	remote:FireServer(unitId, deckIndex)
	UIController.clearSelectedUnit()
end

function PlacementController.cancelPlacement()
	PlacementController.IsPlacing = false
	UIController.clearSelectedUnit()
end

function PlacementController.startPlacement(_unitId: number, deckIndex: number?)
	if deckIndex == nil then
		return
	end
	requestSummon(deckIndex)
end

local function beginCardInteraction(index: number, _input: InputObject)
	requestSummon(index)
end

local function selectKeyboardSlot(index: number)
	requestSummon(index)
end

local function bindInput()
	UIController.onCardPressed(beginCardInteraction)

	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if LoadingInputLock.isLocked() or gameProcessed then
			return
		end

		if input.KeyCode == Enum.KeyCode.One then
			selectKeyboardSlot(1)
		elseif input.KeyCode == Enum.KeyCode.Two then
			selectKeyboardSlot(2)
		elseif input.KeyCode == Enum.KeyCode.Three then
			selectKeyboardSlot(3)
		elseif input.KeyCode == Enum.KeyCode.Four then
			selectKeyboardSlot(4)
		elseif input.KeyCode == Enum.KeyCode.Q then
			if UIController.isMatchInputLocked() then
				return
			end

			UIController.requestEnergyMaxUpgrade()
		end
	end)
end

function PlacementController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	local remotes = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 15)
	if remotes ~= nil then
		local remote = remotes:FindFirstChild(REQUEST_REMOTE_NAME)
		if remote ~= nil and remote:IsA("RemoteEvent") then
			requestRemote = remote
		end
	end

	UIController.onMatchInputLocked(function()
		PlacementController.cancelPlacement()
	end)
	bindInput()
end

return PlacementController
