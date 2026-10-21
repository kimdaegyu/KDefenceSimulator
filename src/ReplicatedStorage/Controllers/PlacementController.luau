--!strict
--[[
	PlacementController
	역할: 카드/키보드 소환 시도를 받아 현재 Phase 의 BluePosition 소환을 서버에 요청합니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Controllers = ReplicatedStorage:WaitForChild("Controllers")

local UIController = require(Controllers:WaitForChild("UIController"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))
local LoadingInputLock = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LoadingInputLock"))

local MATCH_STATE_NAME = "MatchState"
local REMOTE_FOLDER_NAME = "PlacementRemotes"
local REQUEST_REMOTE_NAME = "RequestPlacement"
local SUMMON_SLOT_ACTION = "GameSummonSlot"

local SLOT_KEY_TO_INDEX: { [Enum.KeyCode]: number } = {
	[Enum.KeyCode.One] = 1,
	[Enum.KeyCode.KeypadOne] = 1,
	[Enum.KeyCode.Two] = 2,
	[Enum.KeyCode.KeypadTwo] = 2,
	[Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.KeypadThree] = 3,
	[Enum.KeyCode.Four] = 4,
	[Enum.KeyCode.KeypadFour] = 4,
	[Enum.KeyCode.Five] = 5,
	[Enum.KeyCode.KeypadFive] = 5,
}

local PlacementController = {}

PlacementController.IsPlacing = false
PlacementController.PreviewPart = nil :: Part?

local requestRemote: RemoteEvent? = nil
local isInitialized = false
local nextRequestId = 0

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

	nextRequestId += 1
	remote:FireServer(unitId, deckIndex, nextRequestId)
	UIController.noteSummonPressed(deckIndex)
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

local function onSummonSlot(_actionName: string, state: Enum.UserInputState, input: InputObject)
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end

	local slotIndex = SLOT_KEY_TO_INDEX[input.KeyCode]
	if slotIndex == nil or LoadingInputLock.isLocked() or UserInputService:GetFocusedTextBox() ~= nil then
		return Enum.ContextActionResult.Pass
	end

	UIController.pressCard(slotIndex, input)
	return Enum.ContextActionResult.Sink
end

local function bindInput()
	UIController.onCardPressed(beginCardInteraction)
	ContextActionService:BindActionAtPriority(
		SUMMON_SLOT_ACTION,
		onSummonSlot,
		false,
		Enum.ContextActionPriority.High.Value,
		Enum.KeyCode.One,
		Enum.KeyCode.KeypadOne,
		Enum.KeyCode.Two,
		Enum.KeyCode.KeypadTwo,
		Enum.KeyCode.Three,
		Enum.KeyCode.KeypadThree,
		Enum.KeyCode.Four,
		Enum.KeyCode.KeypadFour,
		Enum.KeyCode.Five,
		Enum.KeyCode.KeypadFive
	)

	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if LoadingInputLock.isLocked() or gameProcessed then
			return
		end

		if input.KeyCode == Enum.KeyCode.Q then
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
