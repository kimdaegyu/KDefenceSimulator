--!strict
--[[
	FirstSummonPointerController (Client, Game)
	역할: 일반 1지역 1스테이지에서 첫 유닛 소환 성공 전까지 소환 가능한 슬롯 하나를 가리킵니다.
	      예전 DeployUnit 안내의 완료 기록(Account.FirstUnitSummoned)만 사용하고,
	      안내 문구를 봤거나 닫은 것과는 따로 동작합니다. 표시 자리는 차지하지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local Enums = require(Shared:WaitForChild("Enums"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local TextLabelUtil = require(Shared:WaitForChild("Util"):WaitForChild("TextLabelUtil"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AreaStageData = require(Shared:WaitForChild("Data"):WaitForChild("AreaStageData"))
local DialogueUIController = require(Controllers:WaitForChild("DialogueUIController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))
local StageEndUIController = require(Controllers:WaitForChild("StageEndUIController"))
local UIController = require(Controllers:WaitForChild("UIController"))

type PlayerData = PlayerDataSchema.PlayerData

type PointerGui = {
	Root: Frame,
	Highlight: Frame,
	Arrow: TextLabel,
	Bubble: Frame,
	Message: TextLabel,
	Hint: TextLabel,
	Bob: NumberValue,
	Tween: Tween?,
}

local FIRST_AREA_ID = 1
local FIRST_STAGE = 1
local HOTKEY_SLOT_MAX = 4
local BOB_PIXELS = 5
-- 한 방향 0.36초. 기존 0.9초보다 재생 속도가 250%입니다.
local BOB_SECONDS = 0.36
local ARROW_GAP = 6
local BUBBLE_GAP = 4
local SCREEN_MARGIN = 8
local MINT = Color3.fromRGB(98, 234, 212)
local BUBBLE_INK = Color3.fromRGB(16, 28, 32)
local OUTLINE = Color3.fromRGB(8, 18, 20)
local FALLBACK_TEXT = "Select this unit!"

local MATCH_STATE_NAME = "MatchState"
local POINTER_TEXT_KEY = LocalizationKeys.Tutorial.DeployUnit.PointerText
local POINTER_HINT_KEY = LocalizationKeys.Tutorial.DeployUnit.PointerKeyboardHint

local FirstSummonPointerController = {}

local initialized = false
local stopped = false
local textsReady = false
local pointerText = FALLBACK_TEXT
local hintBySlot: { [number]: string } = {}
local targetSlot: number? = nil
local visuals: PointerGui? = nil
local heartbeat: RBXScriptConnection? = nil
local ancestryConnection: RBXScriptConnection? = nil

local function hasAnyNormalClear(data: PlayerData): boolean
	for _, areaId in AreaProgress.getNormalAreaIds() do
		local maxStage = AreaStageData.getMaxStage(areaId)
		for stage = 1, maxStage do
			if AreaProgress.isStageCleared(data, areaId, stage) then
				return true
			end
		end
	end

	return false
end

local function isCompleted(data: PlayerData?): boolean
	if data == nil then
		return false
	end

	return data.Account.FirstUnitSummoned == true or hasAnyNormalClear(data)
end

local function isFirstSummonStage(): boolean
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState == nil then
		return false
	end

	local areaId = matchState:GetAttribute("AreaId")
	local stage = matchState:GetAttribute("Stage")
	local phase = matchState:GetAttribute("MatchPhase")
	if areaId ~= FIRST_AREA_ID or stage ~= FIRST_STAGE then
		return false
	end
	if not AreaProgress.isNormalArea(FIRST_AREA_ID) then
		return false
	end

	return phase == Enums.MatchPhase.Preparation or phase == Enums.MatchPhase.Playing
end

local function isCovered(): boolean
	return DialogueUIController.isShowing()
		or SettingsController.isModalOpen()
		or StageEndUIController.isShowing()
		or UIController.isKickoffVisible()
		or UIController.isSummonPresentationPlaying()
end

local function usesKeyboard(): boolean
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return false
	end

	return UserInputService:GetLastInputType() == Enum.UserInputType.Keyboard
end

local function leftmostSummonableSlot(): number?
	for index = 1, 8 do
		if UIController.canSummonSlot(index) then
			return index
		end
		if index >= HOTKEY_SLOT_MAX and UIController.getSummonCardButton(index + 1) == nil then
			return nil
		end
	end

	return nil
end

local function stopBob(pointer: PointerGui)
	local tween = pointer.Tween
	if tween ~= nil then
		tween:Cancel()
		pointer.Tween = nil
	end
	pointer.Bob.Value = 0
end

local function startBob(pointer: PointerGui)
	if pointer.Tween ~= nil then
		return
	end

	pointer.Bob.Value = 0
	local tween = TweenService:Create(
		pointer.Bob,
		TweenInfo.new(BOB_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Value = -BOB_PIXELS }
	)
	pointer.Tween = tween
	tween:Play()
end

local function disableInput(guiObject: GuiObject)
	guiObject.Active = false
	guiObject.Interactable = false
	guiObject.Selectable = false
end

local function createPointer(button: GuiButton): PointerGui
	local root = Instance.new("Frame")
	root.Name = "FirstSummonPointer"
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Size = UDim2.fromScale(1, 1)
	root.ZIndex = 100
	root.ClipsDescendants = false
	disableInput(root)
	root.Parent = button

	local highlight = Instance.new("Frame")
	highlight.Name = "SlotHighlight"
	highlight.BackgroundTransparency = 1
	highlight.BorderSizePixel = 0
	highlight.Size = UDim2.fromScale(1, 1)
	highlight.ZIndex = 1
	disableInput(highlight)
	highlight.Parent = root

	local highlightCorner = Instance.new("UICorner")
	highlightCorner.CornerRadius = UDim.new(0.1, 0)
	highlightCorner.Parent = highlight

	local highlightStroke = Instance.new("UIStroke")
	highlightStroke.Color = MINT
	highlightStroke.Thickness = 2
	highlightStroke.Transparency = 0.15
	highlightStroke.Parent = highlight

	local arrow = TextLabelUtil.create()
	arrow.Name = "Arrow"
	arrow.AnchorPoint = Vector2.new(0.5, 1)
	arrow.BackgroundTransparency = 1
	arrow.Font = Enum.Font.GothamBold
	arrow.Text = "▼"
	arrow.TextColor3 = MINT
	arrow.TextSize = 28
	arrow.TextYAlignment = Enum.TextYAlignment.Bottom
	arrow.Size = UDim2.fromOffset(36, 32)
	arrow.ZIndex = 3
	arrow.AutoLocalize = false
	disableInput(arrow)
	arrow.Parent = root

	local arrowStroke = Instance.new("UIStroke")
	arrowStroke.Color = OUTLINE
	arrowStroke.Thickness = 2
	arrowStroke.Parent = arrow

	local bubble = Instance.new("Frame")
	bubble.Name = "Bubble"
	bubble.AnchorPoint = Vector2.new(0.5, 1)
	bubble.AutomaticSize = Enum.AutomaticSize.XY
	bubble.BackgroundColor3 = BUBBLE_INK
	bubble.BackgroundTransparency = 0.12
	bubble.BorderSizePixel = 0
	bubble.Size = UDim2.fromOffset(0, 0)
	bubble.ZIndex = 4
	disableInput(bubble)
	bubble.Parent = root

	local bubbleCorner = Instance.new("UICorner")
	bubbleCorner.CornerRadius = UDim.new(0, 10)
	bubbleCorner.Parent = bubble

	local bubbleStroke = Instance.new("UIStroke")
	bubbleStroke.Color = MINT
	bubbleStroke.Thickness = 1.5
	bubbleStroke.Transparency = 0.2
	bubbleStroke.Parent = bubble

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 8)
	padding.PaddingBottom = UDim.new(0, 8)
	padding.PaddingLeft = UDim.new(0, 12)
	padding.PaddingRight = UDim.new(0, 12)
	padding.Parent = bubble

	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 2)
	list.Parent = bubble

	local message = TextLabelUtil.create()
	message.Name = "Message"
	message.BackgroundTransparency = 1
	message.Font = Enum.Font.GothamBold
	message.Text = ""
	message.TextColor3 = MINT
	message.TextSize = 16
	message.TextWrapped = true
	message.TextXAlignment = Enum.TextXAlignment.Center
	message.AutomaticSize = Enum.AutomaticSize.Y
	message.Size = UDim2.fromOffset(168, 0)
	message.LayoutOrder = 1
	message.ZIndex = 5
	message.AutoLocalize = false
	disableInput(message)
	message.Parent = bubble

	local hint = TextLabelUtil.create()
	hint.Name = "KeyboardHint"
	hint.BackgroundTransparency = 1
	hint.Font = Enum.Font.Gotham
	hint.Text = ""
	hint.TextColor3 = Color3.fromRGB(186, 236, 226)
	hint.TextSize = 13
	hint.TextXAlignment = Enum.TextXAlignment.Center
	hint.AutomaticSize = Enum.AutomaticSize.Y
	hint.Size = UDim2.fromOffset(168, 0)
	hint.LayoutOrder = 2
	hint.Visible = false
	hint.ZIndex = 5
	hint.AutoLocalize = false
	disableInput(hint)
	hint.Parent = bubble

	local bob = Instance.new("NumberValue")
	bob.Name = "Bob"
	bob.Value = 0
	bob.Parent = root

	return {
		Root = root,
		Highlight = highlight,
		Arrow = arrow,
		Bubble = bubble,
		Message = message,
		Hint = hint,
		Bob = bob,
		Tween = nil,
	}
end

local function releasePointer()
	local pointer = visuals
	if pointer == nil then
		return
	end

	visuals = nil
	stopBob(pointer)
	pointer.Root:Destroy()
end

local function hidePointer()
	local pointer = visuals
	if pointer == nil then
		return
	end

	stopBob(pointer)
	pointer.Root.Visible = false
end

local function layoutPointer(pointer: PointerGui, button: GuiButton)
	local bob = pointer.Bob.Value
	local arrowHeight = math.max(pointer.Arrow.AbsoluteSize.Y, pointer.Arrow.TextSize)
	pointer.Arrow.Position = UDim2.new(0.5, 0, 0, -ARROW_GAP + bob)

	local bubbleWidth = math.max(pointer.Bubble.AbsoluteSize.X, 1)
	local centerX = button.AbsolutePosition.X + button.AbsoluteSize.X * 0.5
	local camera = Workspace.CurrentCamera
	local viewportX = if camera ~= nil then camera.ViewportSize.X else centerX * 2
	local desiredLeft = centerX - bubbleWidth * 0.5
	local maxLeft = math.max(SCREEN_MARGIN, viewportX - bubbleWidth - SCREEN_MARGIN)
	local shift = math.clamp(desiredLeft, SCREEN_MARGIN, maxLeft) - desiredLeft
	local pixelsPerLocal = 1
	if button.AbsoluteSize.X > 1 and button.Size.X.Offset > 0 then
		pixelsPerLocal = button.AbsoluteSize.X / button.Size.X.Offset
	end
	pointer.Bubble.Position = UDim2.new(0.5, shift / pixelsPerLocal, 0, -ARROW_GAP - arrowHeight - BUBBLE_GAP + bob)
end

local function showPointer(slotIndex: number, button: GuiButton)
	local pointer = visuals
	if pointer == nil or pointer.Root.Parent == nil then
		releasePointer()
		pointer = createPointer(button)
		visuals = pointer
	elseif pointer.Root.Parent ~= button then
		pointer.Root.Parent = button
	end

	local showHint = slotIndex >= 1 and slotIndex <= HOTKEY_SLOT_MAX and usesKeyboard()
	pointer.Message.Text = pointerText
	pointer.Hint.Visible = showHint
	pointer.Hint.Text = if showHint then hintBySlot[slotIndex] or "" else ""
	pointer.Root.Visible = true
	startBob(pointer)
	layoutPointer(pointer, button)
end

local function shutdown()
	if stopped then
		return
	end

	stopped = true
	if heartbeat ~= nil then
		heartbeat:Disconnect()
		heartbeat = nil
	end
	if ancestryConnection ~= nil then
		ancestryConnection:Disconnect()
		ancestryConnection = nil
	end
	targetSlot = nil
	releasePointer()
end

local function refresh()
	if stopped then
		return
	end

	local data = PlayerDataController.get()
	if data == nil then
		hidePointer()
		return
	end
	if isCompleted(data) or not isFirstSummonStage() then
		targetSlot = nil
		releasePointer()
		if isCompleted(data) then
			shutdown()
		end
		return
	end

	if not textsReady or isCovered() then
		hidePointer()
		return
	end

	if targetSlot ~= nil and not UIController.canSummonSlot(targetSlot) then
		targetSlot = nil
	end
	if targetSlot == nil then
		targetSlot = leftmostSummonableSlot()
	end
	if targetSlot == nil then
		hidePointer()
		return
	end

	local button = UIController.getSummonCardButton(targetSlot)
	if button == nil then
		hidePointer()
		return
	end

	showPointer(targetSlot, button)
end

local function loadTexts()
	local player = Players.LocalPlayer
	local loaded = Localization.getTextAsync(POINTER_TEXT_KEY, player)
	if loaded == "" or loaded == POINTER_TEXT_KEY then
		loaded = FALLBACK_TEXT
	end
	pointerText = loaded

	for slotIndex = 1, HOTKEY_SLOT_MAX do
		local hint = Localization.getTextAsync(POINTER_HINT_KEY, player, { key = slotIndex })
		if hint == "" or hint == POINTER_HINT_KEY or string.find(hint, "{", 1, true) ~= nil then
			hint = `PC: {slotIndex}`
		end
		hintBySlot[slotIndex] = hint
	end
	textsReady = true
end

function FirstSummonPointerController.init()
	if initialized then
		return
	end
	initialized = true

	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")
	if not playerGui:IsA("PlayerGui") then
		return
	end

	task.spawn(loadTexts)
	Localization.onChanged(function()
		task.spawn(function()
			loadTexts()
			local pointer = visuals
			if pointer ~= nil and pointer.Root.Visible and targetSlot ~= nil then
				pointer.Message.Text = pointerText
				local showHint = targetSlot >= 1 and targetSlot <= HOTKEY_SLOT_MAX and usesKeyboard()
				pointer.Hint.Visible = showHint
				pointer.Hint.Text = if showHint then hintBySlot[targetSlot] or "" else ""
			end
		end)
	end)
	ancestryConnection = playerGui.AncestryChanged:Connect(function()
		if not playerGui:IsDescendantOf(game) then
			shutdown()
		end
	end)
	heartbeat = RunService.Heartbeat:Connect(refresh)
end

return FirstSummonPointerController
