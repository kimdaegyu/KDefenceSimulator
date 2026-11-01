--!strict
--[[
	DialogueUIController (Client)
	역할: 진 초상과 9-slice 대화창을 표시합니다.
	      표정만 같은 ImageLabel 안에서 바꾸고, 이름과 대사는 로컬키로 그립니다.
	      Game Place 에서는 대화가 떠 있는 동안 경기를 일시정지합니다.
	      답변 선택지는 만들지 않습니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Util = Shared:WaitForChild("Util")

local DialogueData = require(Shared:WaitForChild("DialogueData"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PresentationSlot = require(Shared:WaitForChild("PresentationSlot"))
local UIImageUtil = require(Util:WaitForChild("UIImageUtil"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))

-- 1920x1080 에서 패널은 화면의 약 96%, 본문은 39px. 직전 크기 대비 1.5배입니다.
local DESIGN_WIDTH = 1920
local DESIGN_HEIGHT = 1080
local SIZE_FACTOR = 1.5
local PANEL_WIDTH_RATIO = 0.64 * SIZE_FACTOR
local BODY_TEXT = 26 * SIZE_FACTOR
local NAME_EXTRA = 6 * SIZE_FACTOR
local BUTTON_TEXT_DELTA = 2 * SIZE_FACTOR
local BUTTON_HEIGHT = 42 * SIZE_FACTOR
local PORTRAIT_SIZE = 168 * SIZE_FACTOR
local PANEL_PAD = 20 * SIZE_FACTOR
local BOTTOM_MARGIN = 24
local MAX_SCALE = 1.5
local DIALOGUE_DISPLAY_ORDER = 80
local DIM_DISPLAY_ORDER = 79
local MATCH_STATE_NAME = "MatchState"
local PAUSE_REMOTE_NAME = "PresentationPause"
-- 임시로 자동 넘김을 끕니다. 다시 켤 때는 true 로 되돌립니다.
local AUTO_ADVANCE_ENABLED = false
local ADVANCE_ACTION = "DialogueAdvance"
local PANEL_KEY = "dialogue-panel-9slice"
local SLICE_CENTER = Rect.new(48, 48, 208, 208)
local NAME_COLOR = Color3.fromRGB(126, 232, 196)
local BODY_COLOR = Color3.fromRGB(244, 240, 255)
local NEXT_COLOR = Color3.fromRGB(126, 214, 190)
local NEXT_TEXT = Color3.fromRGB(28, 24, 42)
local HINT_COLOR = Color3.fromRGB(186, 214, 206)

local DialogueUIController = {}

type Line = DialogueData.Line

type ShowOptions = {
	AllowSkip: boolean,
	DisplayMode: string,
	OnStarted: (() -> ())?,
	OnClosed: (() -> ())?,
}

local session = 0
local renderGeneration = 0
local lineToken = 0
local advancing = false
local shown = false
local dialogueOpened = false
local displayMode = "Dialogue"
local currentIndex = 0
local currentLines: { Line } = {}
local startedNotified = false
local onStarted: (() -> ())? = nil
local onClosed: (() -> ())? = nil
local allowSkip = true
local hintText = ""

local screenGui: ScreenGui? = nil
local dimGui: ScreenGui? = nil
local matchPauseHeld = false
local panel: Frame? = nil
local portrait: ImageButton? = nil
local portraitHolder: Frame? = nil
local textColumn: Frame? = nil
local nameLabel: TextLabel? = nil
local bodyLabel: TextLabel? = nil
local bodyScroll: ScrollingFrame? = nil
local hintLabel: TextLabel? = nil
local hintRow: Frame? = nil
local hintPc: TextLabel? = nil
local hintKeycap: TextLabel? = nil
local pageLabel: TextLabel? = nil
local nextButton: TextButton? = nil
local viewportConnection: RBXScriptConnection? = nil
local screenSizeConnection: RBXScriptConnection? = nil
local cameraConnection: RBXScriptConnection? = nil
local layoutQueued = false
local spaceBound = false
local lastAdvanceAt = 0

local function setMatchPaused(paused: boolean)
	if matchPauseHeld == paused then
		return
	end
	local state = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if state == nil then
		return
	end
	local remote = state:FindFirstChild(PAUSE_REMOTE_NAME)
	if remote == nil or not remote:IsA("RemoteEvent") then
		return
	end
	matchPauseHeld = paused
	remote:FireServer(paused)
end

local function syncMatchPause()
	setMatchPaused(shown)
end

local function applyDim()
	local dim = dimGui
	if dim == nil then
		return
	end
	dim.Enabled = shown
end

local function currentViewport(): Vector2
	local gui = screenGui
	if gui ~= nil and gui.AbsoluteSize.X > 50 and gui.AbsoluteSize.Y > 50 then
		return gui.AbsoluteSize
	end
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return Vector2.new(1280, 720)
	end
	return camera.ViewportSize
end

-- 높이가 낮으면 세로 비율이 이깁니다. ScreenGui 가 이미 안전 영역이므로 인셋을 다시 빼지 않습니다.
local function dialogueScale(viewport: Vector2): number
	if viewport.X < 1 or viewport.Y < 1 then
		return 1
	end
	local scale = math.min(viewport.X / DESIGN_WIDTH, viewport.Y / DESIGN_HEIGHT, MAX_SCALE)
	local margin = BOTTOM_MARGIN * 2
	local targetWidth = DESIGN_WIDTH * PANEL_WIDTH_RATIO * scale
	local maxWidth = math.max(160, viewport.X - margin)
	if targetWidth > maxWidth then
		scale *= maxWidth / targetWidth
	end
	return math.max(scale, 0.01)
end

local function layoutMetrics(viewport: Vector2, includePortrait: boolean): (number, number, number, number, number)
	local scale = dialogueScale(viewport)
	local margin = math.floor(BOTTOM_MARGIN * scale)
	local width = math.floor(DESIGN_WIDTH * PANEL_WIDTH_RATIO * scale)
	width = math.min(width, math.max(32, viewport.X - margin))
	local portraitSize = if includePortrait then math.floor(PORTRAIT_SIZE * scale) else 0
	local inner = width - math.floor(PANEL_PAD * 2 * scale)
	local columnGap = math.floor(8 * SIZE_FACTOR)
	local minColumn = math.floor(160 * SIZE_FACTOR * scale)
	if includePortrait and inner - portraitSize - columnGap < minColumn then
		portraitSize = math.max(math.floor(72 * SIZE_FACTOR * scale), inner - columnGap - minColumn)
	end
	local textWidth = if includePortrait
		then math.max(math.floor(120 * SIZE_FACTOR * scale), inner - portraitSize - columnGap)
		else math.max(math.floor(120 * SIZE_FACTOR * scale), inner)
	local bodyDesign = if displayMode == "Toast" then BODY_TEXT - 2 * SIZE_FACTOR else BODY_TEXT
	local textSize = math.max(1, math.floor(bodyDesign * scale + 0.5))
	return width, portraitSize, textWidth, textSize, scale
end

local function applyPortrait(expression: string)
	local image = portrait
	if image == nil then
		return
	end
	local anchor = image.AnchorPoint
	local position = image.Position
	local size = image.Size
	UIImageUtil.apply(image, DialogueData.expressionImageKey(expression))
	image.ScaleType = Enum.ScaleType.Fit
	image.BackgroundTransparency = 1
	image.AnchorPoint = anchor
	image.Position = position
	image.Size = size
	image.AutoButtonColor = false
end

local function measureBody(text: string, textSize: number, innerWidth: number): number
	local width = math.max(32, innerWidth)
	local sample = if text == "" then "가" else text
	local ok, bounds = pcall(function()
		return TextService:GetTextSize(sample, textSize, Enum.Font.Gotham, Vector2.new(width, 10000))
	end)
	local height = if ok and typeof(bounds) == "Vector2" then bounds.Y else textSize * 2
	return math.max(height, textSize + 4)
end

local function layout()
	local frame = panel
	local holder = portraitHolder
	local column = textColumn
	local body = bodyLabel
	local scroll = bodyScroll
	if frame == nil or holder == nil or column == nil or body == nil or scroll == nil then
		return
	end

	local includePortrait = holder.Visible
	local viewport = currentViewport()
	local width, portraitSize, textWidth, textSize, scale = layoutMetrics(viewport, includePortrait)
	column.Size = UDim2.fromOffset(textWidth, 0)
	body.TextScaled = false
	body.TextWrapped = true
	body.TextTruncate = Enum.TextTruncate.None
	body.TextSize = textSize
	if nameLabel ~= nil then
		nameLabel.TextSize = textSize + NAME_EXTRA
	end

	local sidePad = math.max(4, math.floor(8 * SIZE_FACTOR * scale))
	local rightPad = sidePad
	local buttonHeight = math.max(textSize + 8, math.floor(BUTTON_HEIGHT * scale))
	local buttonText = math.max(1, textSize - BUTTON_TEXT_DELTA)
	if nextButton ~= nil then
		nextButton.TextSize = buttonText
		nextButton.Size = UDim2.fromOffset(0, buttonHeight)
	end

	local scrollWidth = math.max(32, textWidth - sidePad - rightPad)
	-- 출력 중 글자 수로 크기가 흔들리지 않게, 이미 들어 있는 전체 대사를 기준으로 높이를 잡습니다.
	local fullHeight = measureBody(body.Text, textSize, scrollWidth)
	local visibleHeight = fullHeight
	scroll.Size = UDim2.fromOffset(scrollWidth, visibleHeight)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.None
	scroll.ScrollingEnabled = fullHeight > visibleHeight + 1
	scroll.CanvasSize = UDim2.fromOffset(0, fullHeight)
	body.AutomaticSize = Enum.AutomaticSize.None
	body.Size = UDim2.fromOffset(math.max(32, scrollWidth - 4), fullHeight)

	local hintHeight = 0
	if hintRow ~= nil and hintLabel ~= nil and hintText ~= "" and hintLabel.Visible then
		local hintSize = math.max(math.floor(13 * scale), textSize - 2)
		hintLabel.TextSize = hintSize
		local prefix = 0
		if hintPc ~= nil and hintPc.Visible then
			hintPc.TextSize = hintSize
			hintPc.Position = UDim2.new(0, 0, 0, 0)
			prefix = math.floor(30 * scale)
		end
		local keyWidth = 0
		if hintKeycap ~= nil and hintKeycap.Visible then
			hintKeycap.TextSize = math.max(12, hintSize - 1)
			local ok, bounds = pcall(function()
				return TextService:GetTextSize(hintKeycap.Text, hintKeycap.TextSize, hintKeycap.Font, Vector2.new(200, 40))
			end)
			keyWidth = if ok and typeof(bounds) == "Vector2" then math.max(22, bounds.X + 14) else math.floor(28 * scale)
			hintKeycap.Size = UDim2.fromOffset(keyWidth, hintSize + 6)
			hintKeycap.Position = UDim2.fromOffset(prefix, 0)
			prefix += keyWidth + 8
		end
		local hintFull = measureBody(hintLabel.Text, hintSize, math.max(32, scrollWidth - prefix))
		hintHeight = math.min(hintFull, hintSize * 3)
		hintLabel.Position = UDim2.fromOffset(prefix, 0)
		hintLabel.Size = UDim2.new(1, -prefix, 0, hintHeight)
		local rowHeight = math.max(hintHeight, hintSize + 6)
		hintRow.Size = UDim2.new(1, 0, 0, rowHeight)
		hintHeight = rowHeight + math.floor(6 * SIZE_FACTOR * scale)
	end

	local header = column:FindFirstChild("Header")
	local footer = column:FindFirstChild("Footer")
	local nextVisible = nextButton ~= nil and nextButton.Visible
	local nameVisible = nameLabel ~= nil and nameLabel.Visible
	local nameRow = textSize + NAME_EXTRA + 4
	if header ~= nil and header:IsA("Frame") then
		header.Visible = nameVisible
		header.Size = UDim2.new(1, 0, 0, if header.Visible then nameRow else 0)
	end
	if nameLabel ~= nil then
		nameLabel.Size = UDim2.new(1, 0, 1, 0)
		nameLabel.TextSize = textSize + NAME_EXTRA
	end
	if footer ~= nil and footer:IsA("Frame") then
		footer.Visible = nextVisible
		footer.Size = UDim2.new(1, 0, 0, if footer.Visible then buttonHeight else 0)
	end
	if pageLabel ~= nil then
		local pages = #currentLines
		pageLabel.Visible = nextVisible and pages > 1
		pageLabel.Text = `{currentIndex} / {pages}`
		pageLabel.TextSize = buttonText
		pageLabel.Size = UDim2.fromOffset(0, buttonHeight)
	end

	local nameHeight = if header ~= nil and header:IsA("GuiObject") and header.Visible then nameRow + math.floor(6 * SIZE_FACTOR * scale) else 0
	local buttonRow = if nextVisible then buttonHeight + math.floor(4 * SIZE_FACTOR * scale) else 0
	local textBlock = nameHeight + visibleHeight + hintHeight + buttonRow
	local pad = math.floor(PANEL_PAD * scale)
	local contentHeight = math.max(if includePortrait then portraitSize else 0, textBlock) + pad * 2
	local margin = math.floor(BOTTOM_MARGIN * scale)
	local maxPanel = math.max(textSize * 3, viewport.Y - margin * 2)
	if contentHeight > maxPanel then
		local overflow = contentHeight - maxPanel
		visibleHeight = math.max(textSize + 4, visibleHeight - overflow)
		scroll.Size = UDim2.fromOffset(scrollWidth, visibleHeight)
		scroll.ScrollingEnabled = fullHeight > visibleHeight + 1
		textBlock = nameHeight + visibleHeight + hintHeight + buttonRow
		contentHeight = math.max(if includePortrait then portraitSize else 0, textBlock) + pad * 2
	end
	holder.Size = UDim2.fromOffset(math.max(portraitSize, 0), math.max(portraitSize, 0))
	local contentFrame = frame:FindFirstChild("Content")
	if contentFrame ~= nil then
		local contentPadding = contentFrame:FindFirstChildOfClass("UIPadding")
		if contentPadding ~= nil then
			contentPadding.PaddingTop = UDim.new(0, pad)
			contentPadding.PaddingBottom = UDim.new(0, pad)
			contentPadding.PaddingLeft = UDim.new(0, pad)
			contentPadding.PaddingRight = UDim.new(0, pad)
		end
		local row = contentFrame:FindFirstChildOfClass("UIListLayout")
		if row ~= nil then
			row.Padding = UDim.new(0, math.max(4, math.floor(12 * SIZE_FACTOR * scale)))
			row.VerticalAlignment = Enum.VerticalAlignment.Center
		end
	end
	local textLayout = column:FindFirstChildOfClass("UIListLayout")
	if textLayout ~= nil then
		textLayout.Padding = UDim.new(0, math.max(4, math.floor(8 * SIZE_FACTOR * scale)))
	end
	local textPadding = column:FindFirstChildOfClass("UIPadding")
	if textPadding ~= nil then
		textPadding.PaddingLeft = UDim.new(0, sidePad)
		textPadding.PaddingRight = UDim.new(0, rightPad)
	end
	local background = frame:FindFirstChild("Background")
	local usePanelImage = true
	if background ~= nil and background:IsA("ImageLabel") then
		if usePanelImage then
			local applied = UIImageUtil.apply(background, PANEL_KEY)
			background.Visible = applied
			background.ScaleType = Enum.ScaleType.Slice
			background.SliceCenter = SLICE_CENTER
			background.SliceScale = scale
			background.BackgroundTransparency = 1
		else
			background.Visible = false
		end
	end
	frame.BackgroundTransparency = if usePanelImage then 1 else 0.06
	local panelStroke = frame:FindFirstChildOfClass("UIStroke")
	if panelStroke ~= nil then
		panelStroke.Enabled = not usePanelImage
	end
	local panelCorner = frame:FindFirstChildOfClass("UICorner")
	if panelCorner ~= nil then
		panelCorner.CornerRadius = if usePanelImage then UDim.new() else UDim.new(0, 18)
	end
	for _, child in frame:GetChildren() do
		if child.Name == "BracketH" or child.Name == "BracketV" then
			if child:IsA("GuiObject") then
				child.Visible = not usePanelImage
			end
		end
	end
	frame.Size = UDim2.fromOffset(width, contentHeight)
	frame.AnchorPoint = Vector2.new(0.5, 1)
	frame.Position = UDim2.new(0.5, 0, 1, -margin)
	local content = frame:FindFirstChild("Content")
	if content ~= nil and content:IsA("Frame") then
		content.AutomaticSize = Enum.AutomaticSize.None
		content.Size = UDim2.fromScale(1, 1)
	end
end

local function requestLayout()
	if not shown or layoutQueued then
		return
	end
	layoutQueued = true
	task.defer(function()
		layoutQueued = false
		if shown then
			layout()
		end
	end)
end

local function bindCamera()
	if viewportConnection ~= nil then
		viewportConnection:Disconnect()
		viewportConnection = nil
	end
	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		viewportConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(requestLayout)
	end
end

local function bindResize(gui: ScreenGui)
	if screenSizeConnection == nil then
		screenSizeConnection = gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(requestLayout)
	end
	if cameraConnection == nil then
		cameraConnection = Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera)
	end
	if viewportConnection == nil then
		bindCamera()
	end
end

local function renderLine(line: Line)
	local name = nameLabel
	local body = bodyLabel
	if name == nil or body == nil then
		return
	end
	name.Visible = true
	name.Text = Localization.getTextAsync(line.SpeakerNameKey)
	body.Text = Localization.getTextAsync(line.TextKey)
	if portraitHolder ~= nil then
		portraitHolder.Visible = true
	end
	if hintRow ~= nil then
		hintRow.Visible = false
	end
	if hintLabel ~= nil then
		hintLabel.Visible = false
	end
	applyPortrait(line.Expression)
	layout()
end

local setSpaceAdvance: (boolean) -> ()

local function dismissInternal()
	if not shown then
		return
	end
	session += 1
	lineToken += 1
	advancing = false
	shown = false
	currentIndex = 0
	currentLines = {}
	startedNotified = false
	onStarted = nil
	local closed = onClosed
	onClosed = nil
	local gui = screenGui
	if gui ~= nil then
		gui.Enabled = false
	end
	PresentationSlot.release("Dialogue")
	setSpaceAdvance(false)
	applyDim()
	syncMatchPause()
	if closed ~= nil then
		closed()
	end
end

local function armAuto(line: Line)
	if not AUTO_ADVANCE_ENABLED then
		return
	end
	lineToken += 1
	local token = lineToken
	local sessionAt = session
	local seconds = math.min(line.AutoAdvanceSec, 10)
	if seconds <= 0 then
		return
	end
	task.delay(seconds, function()
		if sessionAt ~= session or token ~= lineToken or advancing then
			return
		end
		DialogueUIController.advance()
	end)
end

local function showIndex(index: number)
	local line = currentLines[index]
	if line == nil then
		dismissInternal()
		return
	end
	renderGeneration += 1
	local generation = renderGeneration
	local sessionAt = session
	currentIndex = index
	if not startedNotified then
		startedNotified = true
		local callback = onStarted
		if callback ~= nil then
			callback()
		end
	end
	renderLine(line)
	if generation ~= renderGeneration or sessionAt ~= session then
		return
	end
	armAuto(line)
end

local function requestAdvance()
	if not shown then
		return
	end
	-- 모바일 에뮬레이터는 한 번에 터치와 마우스 입력을 같이 보냅니다.
	local now = os.clock()
	if now - lastAdvanceAt < 0.08 then
		return
	end
	lastAdvanceAt = now
	DialogueUIController.advance()
end

local function bindAdvanceTap(guiObject: GuiObject)
	local starts: { [InputObject]: Vector2 } = {}
	guiObject.InputBegan:Connect(function(input: InputObject)
		if not shown then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		starts[input] = Vector2.new(input.Position.X, input.Position.Y)
	end)
	guiObject.InputEnded:Connect(function(input: InputObject)
		local began = starts[input]
		starts[input] = nil
		if began == nil or not shown then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local delta = Vector2.new(input.Position.X, input.Position.Y) - began
		if delta.Magnitude > 16 then
			return
		end
		requestAdvance()
	end)
end

function setSpaceAdvance(enabled: boolean)
	if enabled == spaceBound then
		return
	end
	spaceBound = enabled
	if not enabled then
		ContextActionService:UnbindAction(ADVANCE_ACTION)
		return
	end

	ContextActionService:BindActionAtPriority(ADVANCE_ACTION, function(_actionName: string, state: Enum.UserInputState, _input: InputObject)
		if UserInputService:GetFocusedTextBox() ~= nil then
			return Enum.ContextActionResult.Pass
		end
		if state ~= Enum.UserInputState.Begin or not shown then
			return Enum.ContextActionResult.Sink
		end
		requestAdvance()
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 50, Enum.KeyCode.Space)
end

function DialogueUIController.advance()
	if not shown or advancing then
		return
	end
	local sessionAt = session
	advancing = true
	local nextIndex = currentIndex + 1
	if currentLines[nextIndex] == nil then
		advancing = false
		dismissInternal()
		return
	end
	showIndex(nextIndex)
	if sessionAt == session then
		advancing = false
	end
end

function DialogueUIController.skip()
	if not shown or not allowSkip then
		return
	end
	dismissInternal()
end

function DialogueUIController.dismiss()
	dismissInternal()
end

function DialogueUIController.isShowing(): boolean
	return shown
end

function DialogueUIController.hasOpenedDialogue(): boolean
	return dialogueOpened
end

-- 대화 플래그만 남고 창은 꺼진 경우 표시 자리를 되돌립니다.
function DialogueUIController.recoverStuckDialogue(): boolean
	if not shown then
		return false
	end
	local gui = screenGui
	-- 창을 만드는 중에는 screenGui 가 아직 없습니다.
	if gui == nil or gui.Enabled then
		return false
	end
	dismissInternal()
	return true
end

local function makeButton(name: string, color: Color3, textColor: Color3): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.AutoButtonColor = true
	button.BackgroundColor3 = color
	button.BackgroundTransparency = 0
	button.BorderSizePixel = 0
	button.Font = Enum.Font.GothamBold
	button.TextSize = 14
	button.TextColor3 = textColor
	button.TextWrapped = false
	button.AutomaticSize = Enum.AutomaticSize.X
	button.Size = UDim2.fromOffset(0, 36)
	button.Modal = false
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = button
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.Parent = button
	return button
end

local function ensureGui(): ScreenGui
	local existing = screenGui
	if existing ~= nil then
		return existing
	end

	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")

	local gui = Instance.new("ScreenGui")
	gui.Name = "DialogueGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ClipToDeviceSafeArea = true
	gui.DisplayOrder = DIALOGUE_DISPLAY_ORDER
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Enabled = false
	gui.Parent = playerGui

	local dim = Instance.new("ScreenGui")
	dim.Name = "DialogueDimGui"
	dim.ResetOnSpawn = false
	dim.IgnoreGuiInset = true
	dim.ScreenInsets = Enum.ScreenInsets.None
	dim.DisplayOrder = DIM_DISPLAY_ORDER
	dim.Enabled = false
	dim.Parent = playerGui
	local dimFrame = Instance.new("Frame")
	dimFrame.Name = "Dim"
	dimFrame.BackgroundColor3 = Color3.fromRGB(8, 6, 16)
	dimFrame.BackgroundTransparency = 0.45
	dimFrame.BorderSizePixel = 0
	dimFrame.Size = UDim2.fromScale(1, 1)
	dimFrame.Active = true
	dimFrame.Parent = dim
	dimGui = dim

	local root = Instance.new("Frame")
	root.Name = "Root"
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Size = UDim2.fromScale(1, 1)
	root.Active = false
	root.Parent = gui

	local frame = Instance.new("Frame")
	frame.Name = "Panel"
	frame.AnchorPoint = Vector2.new(0.5, 1)
	frame.Position = UDim2.new(0.5, 0, 1, -8)
	frame.AutomaticSize = Enum.AutomaticSize.None
	frame.BackgroundColor3 = Color3.fromRGB(34, 24, 58)
	frame.BackgroundTransparency = 0.06
	frame.BorderSizePixel = 0
	frame.Active = true
	frame.ZIndex = 2
	frame.Parent = root
	bindAdvanceTap(frame)
	local panelCorner = Instance.new("UICorner")
	panelCorner.CornerRadius = UDim.new(0, 18)
	panelCorner.Parent = frame
	local panelStroke = Instance.new("UIStroke")
	panelStroke.Color = Color3.fromRGB(176, 150, 214)
	panelStroke.Thickness = 1.5
	panelStroke.Transparency = 0.35
	panelStroke.Parent = frame

	local function addBracket(anchorX: number, anchorY: number)
		local horizontal = Instance.new("Frame")
		horizontal.Name = "BracketH"
		horizontal.AnchorPoint = Vector2.new(anchorX, anchorY)
		horizontal.Position = UDim2.new(anchorX, if anchorX == 0 then 12 else -12, anchorY, if anchorY == 0 then 12 else -12)
		horizontal.Size = UDim2.fromOffset(18, 3)
		horizontal.BackgroundColor3 = Color3.fromRGB(198, 176, 232)
		horizontal.BorderSizePixel = 0
		horizontal.Active = false
		horizontal.ZIndex = 4
		horizontal.Parent = frame
		local vertical = horizontal:Clone()
		vertical.Name = "BracketV"
		vertical.Size = UDim2.fromOffset(3, 18)
		vertical.Parent = frame
	end
	addBracket(0, 0)
	addBracket(1, 0)
	addBracket(0, 1)
	addBracket(1, 1)

	local background = Instance.new("ImageLabel")
	background.Name = "Background"
	background.BackgroundTransparency = 1
	background.BorderSizePixel = 0
	background.Size = UDim2.fromScale(1, 1)
	background.Active = false
	background.ZIndex = 1
	background.Visible = false
	background.Parent = frame

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Size = UDim2.new(1, 0, 0, 0)
	content.AutomaticSize = Enum.AutomaticSize.Y
	content.ZIndex = 2
	content.Active = false
	content.Parent = frame
	local contentPad = Instance.new("UIPadding")
	contentPad.PaddingTop = UDim.new(0, 12)
	contentPad.PaddingBottom = UDim.new(0, 12)
	contentPad.PaddingLeft = UDim.new(0, 12)
	contentPad.PaddingRight = UDim.new(0, 12)
	contentPad.Parent = content
	local row = Instance.new("UIListLayout")
	row.FillDirection = Enum.FillDirection.Horizontal
	row.VerticalAlignment = Enum.VerticalAlignment.Bottom
	row.Padding = UDim.new(0, 8)
	row.SortOrder = Enum.SortOrder.LayoutOrder
	row.Parent = content

	local holder = Instance.new("Frame")
	holder.Name = "Portrait"
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.LayoutOrder = 1
	holder.Active = false
	holder.Parent = content

	local image = Instance.new("ImageButton")
	image.Name = "Expression"
	image.AnchorPoint = Vector2.new(0.5, 0.5)
	image.Position = UDim2.fromScale(0.5, 0.5)
	image.Size = UDim2.fromScale(1, 1)
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.AutoButtonColor = false
	image.ScaleType = Enum.ScaleType.Fit
	image.Parent = holder
	image.Activated:Connect(function()
		requestAdvance()
	end)

	local column = Instance.new("Frame")
	column.Name = "Text"
	column.BackgroundTransparency = 1
	column.BorderSizePixel = 0
	column.AutomaticSize = Enum.AutomaticSize.Y
	column.LayoutOrder = 2
	column.Active = false
	column.Parent = content
	local textPad = Instance.new("UIPadding")
	textPad.PaddingLeft = UDim.new(0, 24)
	textPad.PaddingRight = UDim.new(0, 24)
	textPad.PaddingTop = UDim.new(0, 2)
	textPad.PaddingBottom = UDim.new(0, 2)
	textPad.Parent = column
	local textLayout = Instance.new("UIListLayout")
	textLayout.FillDirection = Enum.FillDirection.Vertical
	textLayout.Padding = UDim.new(0, 6)
	textLayout.SortOrder = Enum.SortOrder.LayoutOrder
	textLayout.Parent = column

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.BorderSizePixel = 0
	header.Size = UDim2.new(1, 0, 0, 26)
	header.LayoutOrder = 1
	header.Active = false
	header.Parent = column

	local name = TextLabelUtil.create()
	name.Name = "Speaker"
	name.BackgroundTransparency = 1
	name.Font = Enum.Font.GothamBold
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextYAlignment = Enum.TextYAlignment.Center
	name.TextColor3 = NAME_COLOR
	name.TextSize = 18
	name.TextWrapped = false
	name.TextTruncate = Enum.TextTruncate.AtEnd
	name.AnchorPoint = Vector2.new(0, 0.5)
	name.Position = UDim2.new(0, 0, 0.5, 0)
	name.Size = UDim2.new(1, -8, 1, 0)
	name.Active = false
	name.AutoLocalize = false
	name.Parent = header

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "BodyScroll"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.ScrollBarThickness = 4
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.CanvasSize = UDim2.new()
	scroll.LayoutOrder = 2
	scroll.Active = true
	scroll.Parent = column
	bindAdvanceTap(scroll)

	local body = TextLabelUtil.create()
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.Font = Enum.Font.Gotham
	body.TextXAlignment = Enum.TextXAlignment.Left
	body.TextYAlignment = Enum.TextYAlignment.Top
	body.TextColor3 = BODY_COLOR
	body.TextSize = 17
	body.TextWrapped = true
	body.Size = UDim2.fromOffset(32, 20)
	body.Active = false
	body.AutoLocalize = false
	body.Parent = scroll

	local hint = Instance.new("Frame")
	hint.Name = "KeyboardHint"
	hint.BackgroundTransparency = 1
	hint.BorderSizePixel = 0
	hint.Visible = false
	hint.Size = UDim2.new(1, 0, 0, 0)
	hint.LayoutOrder = 3
	hint.Active = false
	hint.Parent = column

	local hintPcLabel = TextLabelUtil.create()
	hintPcLabel.Name = "Pc"
	hintPcLabel.BackgroundTransparency = 1
	hintPcLabel.Font = Enum.Font.GothamBold
	hintPcLabel.Text = "PC"
	hintPcLabel.TextColor3 = Color3.fromRGB(168, 156, 196)
	hintPcLabel.TextSize = 13
	hintPcLabel.TextXAlignment = Enum.TextXAlignment.Left
	hintPcLabel.Size = UDim2.fromOffset(28, 20)
	hintPcLabel.Active = false
	hintPcLabel.AutoLocalize = false
	hintPcLabel.Parent = hint

	local keycap = TextLabelUtil.create()
	keycap.Name = "Keycap"
	keycap.BackgroundColor3 = Color3.fromRGB(58, 46, 92)
	keycap.BackgroundTransparency = 0
	keycap.BorderSizePixel = 0
	keycap.Font = Enum.Font.GothamBold
	keycap.Text = ""
	keycap.TextColor3 = Color3.fromRGB(236, 232, 248)
	keycap.TextSize = 13
	keycap.Size = UDim2.fromOffset(28, 22)
	keycap.Visible = false
	keycap.Active = false
	keycap.AutoLocalize = false
	keycap.Parent = hint
	local keyCorner = Instance.new("UICorner")
	keyCorner.CornerRadius = UDim.new(0, 6)
	keyCorner.Parent = keycap
	local keyStroke = Instance.new("UIStroke")
	keyStroke.Color = Color3.fromRGB(186, 170, 220)
	keyStroke.Thickness = 1
	keyStroke.Transparency = 0.2
	keyStroke.Parent = keycap

	local hintTextLabel = TextLabelUtil.create()
	hintTextLabel.Name = "Text"
	hintTextLabel.BackgroundTransparency = 1
	hintTextLabel.Font = Enum.Font.Gotham
	hintTextLabel.TextXAlignment = Enum.TextXAlignment.Left
	hintTextLabel.TextYAlignment = Enum.TextYAlignment.Top
	hintTextLabel.TextColor3 = HINT_COLOR
	hintTextLabel.TextSize = 13
	hintTextLabel.TextWrapped = true
	hintTextLabel.Text = ""
	hintTextLabel.Size = UDim2.new(1, -40, 0, 18)
	hintTextLabel.Active = false
	hintTextLabel.AutoLocalize = false
	hintTextLabel.Parent = hint

	local footer = Instance.new("Frame")
	footer.Name = "Footer"
	footer.BackgroundTransparency = 1
	footer.BorderSizePixel = 0
	footer.Size = UDim2.new(1, 0, 0, 36)
	footer.LayoutOrder = 4
	footer.Active = false
	footer.Parent = column
	local footerLayout = Instance.new("UIListLayout")
	footerLayout.FillDirection = Enum.FillDirection.Horizontal
	footerLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	footerLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	footerLayout.Padding = UDim.new(0, 8)
	footerLayout.SortOrder = Enum.SortOrder.LayoutOrder
	footerLayout.Parent = footer

	local page = TextLabelUtil.create()
	page.Name = "Page"
	page.BackgroundTransparency = 1
	page.AnchorPoint = Vector2.new(0, 0)
	page.AutomaticSize = Enum.AutomaticSize.X
	page.Size = UDim2.fromOffset(0, 24)
	page.Font = Enum.Font.Gotham
	page.TextXAlignment = Enum.TextXAlignment.Right
	page.TextYAlignment = Enum.TextYAlignment.Center
	page.TextColor3 = Color3.fromRGB(168, 158, 196)
	page.TextSize = 14
	page.Text = ""
	page.Visible = false
	page.LayoutOrder = 1
	page.Active = false
	page.ZIndex = 3
	page.AutoLocalize = false
	page.Parent = footer

	local nextButtonLocal = makeButton("Next", NEXT_COLOR, NEXT_TEXT)
	nextButtonLocal.AnchorPoint = Vector2.new(0, 0)
	nextButtonLocal.LayoutOrder = 3
	nextButtonLocal.AutoLocalize = false
	nextButtonLocal.ZIndex = 3
	nextButtonLocal.Parent = footer
	nextButtonLocal.Activated:Connect(function()
		requestAdvance()
	end)

	screenGui = gui
	panel = frame
	portrait = image
	portraitHolder = holder
	textColumn = column
	nameLabel = name
	bodyLabel = body
	bodyScroll = scroll
	hintLabel = hintTextLabel
	hintRow = hint
	hintPc = hintPcLabel
	hintKeycap = keycap
	pageLabel = page
	nextButton = nextButtonLocal

	bindResize(gui)

	return gui
end

function DialogueUIController.show(lines: { Line }, options: ShowOptions)
	if #lines == 0 then
		dismissInternal()
		return
	end

	PresentationSlot.acquire("Dialogue")
	session += 1
	shown = true
	dialogueOpened = true
	advancing = false
	startedNotified = false
	currentLines = lines
	allowSkip = options.AllowSkip
	displayMode = options.DisplayMode
	onStarted = options.OnStarted
	onClosed = options.OnClosed

	local gui = ensureGui()
	gui.Enabled = true
	applyDim()
	syncMatchPause()
	local nextLabel = nextButton
	if nextLabel ~= nil then
		nextLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.HUD.Next)
	end
	showIndex(1)
	applyDim()
	syncMatchPause()
	setSpaceAdvance(true)
end


return DialogueUIController
