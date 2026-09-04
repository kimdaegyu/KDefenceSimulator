--!strict
--[[
	PlacementController
	역할: 카드/키보드 선택, 클릭·드래그 소환 시도, 영역 미리보기와 서버 요청을 담당합니다.
	      하단 덱 트레이의 투명 영역(에너지 라벨·게이지 등)은 월드 소환 입력을 막지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local CameraController = require(Controllers:WaitForChild("CameraController"))
local UIController = require(Controllers:WaitForChild("UIController"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlacementGeometryUtil = require(Util:WaitForChild("PlacementGeometryUtil"))
local Data = Shared:WaitForChild("Data")
local UnitData = require(Data:WaitForChild("UnitData"))

type PlacementState = "Idle" | "Armed" | "Dragging"

local MATCH_STATE_NAME = "MatchState"
local REMOTE_FOLDER_NAME = "PlacementRemotes"
local REQUEST_REMOTE_NAME = "RequestPlacement"
local DRAG_THRESHOLD_PIXELS = 8
local RAY_DISTANCE = 2000
local PREVIEW_THICKNESS = 0.16
local SUMMON_HEIGHT = 10
local PREVIEW_VALID_COLOR = ColorConstants.Placement.Valid
local PREVIEW_INVALID_COLOR = ColorConstants.Placement.Invalid

local PlacementController = {}

PlacementController.IsPlacing = false
PlacementController.PreviewPart = nil :: Part?

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
local state: PlacementState = "Idle"
local selectedUnitId: number? = nil
local selectedDeckIndex: number? = nil
local cardInput: InputObject? = nil
local worldInput: InputObject? = nil
local pressPosition: Vector2? = nil
local pointerPosition: Vector2? = nil
local lastPreviewScreen: Vector2? = nil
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
	if UIController.isMatchInputLocked() then
		return false
	end

	local matchState = getMatchState()
	if matchState == nil then
		return false
	end

	local resultPhase = matchState:GetAttribute("MatchResultPhase")
	if resultPhase == "Camera" or resultPhase == "Result" then
		return false
	end

	local phase = matchState:GetAttribute("MatchPhase")
	return phase == "Preparation" or phase == "Playing"
end

local function getNoSpawnZoneMode(): PlacementGeometryUtil.NoSpawnZoneMode?
	local matchState = getMatchState()
	if matchState == nil then
		return nil
	end
	return PlacementGeometryUtil.parseNoSpawnZoneMode(
		matchState:GetAttribute("RedNoSpawnZoneMode")
	) :: PlacementGeometryUtil.NoSpawnZoneMode?
end

local function setNoSpawnZoneVisible(isVisible: boolean)
	if isVisible then
		PlacementGeometryUtil.prepareNoSpawnZoneCollision()
	end
	local activeMode = getNoSpawnZoneMode()
	local activeParts: { [BasePart]: boolean } = {}
	if activeMode ~= nil then
		for _, part in PlacementGeometryUtil.getNoSpawnZoneModeParts(activeMode) do
			activeParts[part] = true
		end
	end
	for _, part in PlacementGeometryUtil.getNoSpawnZoneParts() do
		part.LocalTransparencyModifier = if isVisible and activeParts[part] then 0 else 1
	end
end

local function isHudDeckSlotName(name: string): boolean
	local lower = string.lower(name)
	return lower == "slot1"
		or lower == "slot2"
		or lower == "slot3"
		or lower == "slot4"
		or lower == "slot_1"
		or lower == "slot_2"
		or lower == "slot_3"
		or lower == "slot_4"
		or lower == "next"
		or lower == "unittemplate"
end

local function isUnderDeckTray(instance: Instance): boolean
	local current: Instance? = instance
	local sawHudGui = false
	local sawHudDeckSlot = false
	while current ~= nil do
		if current.Name == "DeckTray" then
			return true
		end
		if current.Name == "HudGui" then
			sawHudGui = true
		end
		if isHudDeckSlotName(current.Name) then
			sawHudDeckSlot = true
		end
		current = current.Parent
	end
	return sawHudGui and sawHudDeckSlot
end

local function isPlacementGuiObject(guiObject: GuiObject): boolean
	-- 소환 중 하단 덱(카드·에너지·게이지·투명 프레임 포함)은 월드 표기를 막지 않습니다.
	if isUnderDeckTray(guiObject) then
		return false
	end

	local current: Instance? = guiObject
	while current ~= nil do
		if current.Name == "TimerChip" or current.Name == "CameraReset" then
			return true
		end
		if current:IsA("GuiButton") then
			local button = current :: GuiButton
			if button.Active and current:FindFirstAncestor("StageEndGui") ~= nil then
				return true
			end
		end
		current = current.Parent
	end
	return false
end

local function getScreenMouseLocation(): Vector2
	return UserInputService:GetMouseLocation()
end

local function getGroundPositionFromScreen(screenPosition: Vector2): Vector3?
	return PlacementGeometryUtil.getGroundPositionFromScreen(screenPosition.X, screenPosition.Y, RAY_DISTANCE)
end

local function isPointerOverGui(position: Vector2): boolean
	for _, guiObject in playerGui:GetGuiObjectsAtPosition(position.X, position.Y) do
		if isPlacementGuiObject(guiObject) then
			return true
		end
	end
	return false
end

local function screenPositionForInput(input: InputObject?): Vector2
	if input ~= nil and input.UserInputType == Enum.UserInputType.Touch then
		return Vector2.new(input.Position.X, input.Position.Y)
	end
	return getScreenMouseLocation()
end

local function ensurePreviewPart(unitId: number): Part?
	local radius = PlacementGeometryUtil.getPlacementRadius(unitId)
	if radius == nil then
		return nil
	end

	local preview = PlacementController.PreviewPart
	if preview == nil then
		local newPreview = Instance.new("Part")
		newPreview.Name = "SummonPlacementPreview"
		newPreview.Shape = Enum.PartType.Cylinder
		newPreview.Material = Enum.Material.Neon
		newPreview.Anchored = true
		newPreview.CanCollide = false
		newPreview.CanQuery = false
		newPreview.CanTouch = false
		newPreview.CastShadow = false
		newPreview.Transparency = 0.45
		newPreview.Parent = Workspace
		PlacementController.PreviewPart = newPreview
		preview = newPreview
	end

	local resolvedPreview = preview :: Part
	resolvedPreview.Size = Vector3.new(PREVIEW_THICKNESS, radius * 2, radius * 2)
	return resolvedPreview
end

local function hidePreview()
	local preview = PlacementController.PreviewPart
	if preview ~= nil then
		preview.Transparency = 1
	end
end

local function updatePreviewAt(position: Vector2): Vector3?
	local unitId = selectedUnitId
	if unitId == nil or isPointerOverGui(position) then
		hidePreview()
		return nil
	end

	local desired = getGroundPositionFromScreen(position)
	if desired == nil then
		hidePreview()
		return nil
	end

	local mode = getNoSpawnZoneMode()
	local adjusted = PlacementGeometryUtil.findClosestValidPosition(unitId, desired, mode)
	local preview = ensurePreviewPart(unitId)
	if preview == nil then
		return nil
	end

	local displayPosition = adjusted or desired
	preview.Color = if adjusted ~= nil then PREVIEW_VALID_COLOR else PREVIEW_INVALID_COLOR
	preview.Transparency = 0.45
	preview.CFrame = CFrame.new(displayPosition + Vector3.new(0, PREVIEW_THICKNESS * 0.5, 0))
		* CFrame.Angles(0, 0, math.rad(90))
	return adjusted
end

local function setState(nextState: PlacementState)
	state = nextState
	PlacementController.IsPlacing = nextState ~= "Idle"
	CameraController.setPlacementInputActive(PlacementController.IsPlacing)
	setNoSpawnZoneVisible(PlacementController.IsPlacing)
end

function PlacementController.cancelPlacement()
	setState("Idle")
	selectedUnitId = nil
	selectedDeckIndex = nil
	cardInput = nil
	worldInput = nil
	pressPosition = nil
	pointerPosition = nil
	lastPreviewScreen = nil
	UIController.clearSelectedUnit()

	local preview = PlacementController.PreviewPart
	if preview ~= nil then
		preview:Destroy()
		PlacementController.PreviewPart = nil
	end
end

function PlacementController.startPlacement(unitId: number, deckIndex: number?)
	if UnitData.getUnit(unitId) == nil or not isPlacementAllowed() then
		return
	end

	selectedUnitId = unitId
	selectedDeckIndex = deckIndex
	cardInput = nil
	worldInput = nil
	pressPosition = nil
	pointerPosition = nil
	setState("Armed")
	ensurePreviewPart(unitId)
end

local function completeAt(position: Vector2)
	local unitId = selectedUnitId
	local deckIndex = selectedDeckIndex
	if unitId == nil or deckIndex == nil or isPointerOverGui(position) then
		PlacementController.cancelPlacement()
		return
	end

	local adjusted = updatePreviewAt(position)
	local remote = requestRemote
	PlacementController.cancelPlacement()
	if adjusted ~= nil and remote ~= nil then
		remote:FireServer(unitId, Vector3.new(adjusted.X, SUMMON_HEIGHT, adjusted.Z), deckIndex)
	end
end

local function beginCardInteraction(index: number, input: InputObject)
	local unitId = UIController.getDeckUnitId(index)
	if unitId == nil or not isPlacementAllowed() then
		return
	end

	PlacementController.startPlacement(unitId, index)
	cardInput = input
	local position = screenPositionForInput(input)
	pressPosition = position
	pointerPosition = position
end

local function selectKeyboardSlot(index: number)
	if not isPlacementAllowed() then
		return
	end

	if PlacementController.IsPlacing and selectedDeckIndex == index then
		PlacementController.cancelPlacement()
		return
	end

	local unitId = UIController.selectDeckIndex(index)
	if unitId ~= nil then
		PlacementController.startPlacement(unitId, index)
	end
end

local function inputIsPrimary(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch
end

local function bindInput()
	UIController.onCardPressed(beginCardInteraction)

	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if input.KeyCode == Enum.KeyCode.Escape and PlacementController.IsPlacing then
			PlacementController.cancelPlacement()
			return
		end

		if not gameProcessed then
			if input.KeyCode == Enum.KeyCode.One then
				selectKeyboardSlot(1)
				return
			elseif input.KeyCode == Enum.KeyCode.Two then
				selectKeyboardSlot(2)
				return
			elseif input.KeyCode == Enum.KeyCode.Three then
				selectKeyboardSlot(3)
				return
			elseif input.KeyCode == Enum.KeyCode.Four then
				selectKeyboardSlot(4)
				return
			end
		end

		if not PlacementController.IsPlacing or not inputIsPrimary(input) or input == cardInput then
			return
		end

		local position = screenPositionForInput(input)
		if gameProcessed or isPointerOverGui(position) then
			PlacementController.cancelPlacement()
			return
		end

		worldInput = input
		pointerPosition = position
	end)

	UserInputService.InputChanged:Connect(function(input: InputObject)
		if not PlacementController.IsPlacing then
			return
		end

		local activeCardInput = cardInput
		if activeCardInput ~= nil then
			local current = screenPositionForInput(activeCardInput)
			pointerPosition = current
			local start = pressPosition
			if start ~= nil and (current - start).Magnitude >= DRAG_THRESHOLD_PIXELS then
				setState("Dragging")
			end
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseMovement then
			pointerPosition = screenPositionForInput(nil)
		elseif input.UserInputType == Enum.UserInputType.Touch and input == worldInput then
			pointerPosition = screenPositionForInput(input)
		end
	end)

	UserInputService.InputEnded:Connect(function(input: InputObject)
		if not PlacementController.IsPlacing then
			return
		end

		if input == cardInput then
			local releasePosition = screenPositionForInput(input)
			cardInput = nil
			pressPosition = nil
			pointerPosition = releasePosition
			if state == "Dragging" then
				completeAt(releasePosition)
			else
				setState("Armed")
			end
			return
		end

		if input == worldInput then
			local releasePosition = screenPositionForInput(input)
			worldInput = nil
			completeAt(releasePosition)
		end
	end)

	RunService.RenderStepped:Connect(function()
		if not PlacementController.IsPlacing then
			return
		end
		if not isPlacementAllowed() then
			PlacementController.cancelPlacement()
			return
		end

		local currentPosition = pointerPosition
		if cardInput ~= nil then
			currentPosition = screenPositionForInput(cardInput)
		elseif worldInput ~= nil then
			currentPosition = screenPositionForInput(worldInput)
		elseif not UserInputService.TouchEnabled then
			currentPosition = getScreenMouseLocation()
		end

		if currentPosition ~= nil then
			local last = lastPreviewScreen
			if last == nil or last.X ~= currentPosition.X or last.Y ~= currentPosition.Y then
				lastPreviewScreen = currentPosition
				updatePreviewAt(currentPosition)
			end
		end
	end)
end

local function refreshPlacementAfterZoneModeChanged()
	PlacementGeometryUtil.invalidateCaches()
	lastPreviewScreen = nil
	if PlacementController.IsPlacing then
		setNoSpawnZoneVisible(true)
		local currentPosition = pointerPosition
		if currentPosition == nil and not UserInputService.TouchEnabled then
			currentPosition = getScreenMouseLocation()
		end
		if currentPosition ~= nil then
			updatePreviewAt(currentPosition)
		end
	end
end

local function onMatchInputGateChanged()
	if not isPlacementAllowed() then
		PlacementController.cancelPlacement()
	end
end

local function bindMatchState()
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState == nil then
		matchState = ReplicatedStorage:WaitForChild(MATCH_STATE_NAME, 15)
	end
	if matchState == nil or not matchState:IsA("Folder") then
		return
	end

	matchState:GetAttributeChangedSignal("RedNoSpawnZoneMode"):Connect(refreshPlacementAfterZoneModeChanged)
	matchState:GetAttributeChangedSignal("IsMatchActive"):Connect(onMatchInputGateChanged)
	matchState:GetAttributeChangedSignal("MatchPhase"):Connect(onMatchInputGateChanged)
	matchState:GetAttributeChangedSignal("MatchResultPhase"):Connect(onMatchInputGateChanged)
end

function PlacementController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	Localization.preloadAsync(player)
	local _cancelHint = Localization.getTextAsync(LocalizationKeys.UI.Placement.Cancel, player)

	local remotes = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 15)
	if remotes ~= nil then
		local remote = remotes:FindFirstChild(REQUEST_REMOTE_NAME)
		if remote ~= nil and remote:IsA("RemoteEvent") then
			requestRemote = remote
		end
	end

	setNoSpawnZoneVisible(false)
	UIController.onMatchInputLocked(function()
		PlacementController.cancelPlacement()
	end)
	bindMatchState()
	bindInput()
end

return PlacementController
