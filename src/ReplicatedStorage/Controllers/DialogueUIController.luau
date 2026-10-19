--!strict
--[[
	DialogueUIController (Client)
	역할: 진 초상과 9-slice 대화창을 표시합니다.
	      표정만 같은 ImageLabel 안에서 바꾸고, 이름과 대사는 로컬키로 그립니다.
	      튜토리얼은 같은 창에서 화자 이름 없이 아이콘과 안내 문장만 보여 줍니다.
	      답변 선택지는 만들지 않습니다.
]]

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

local DIALOGUE_SCALE = 1.2
local PANEL_KEY = "dialogue-panel-9slice"
local SLICE_CENTER = Rect.new(48, 48, 208, 208)
local NAME_COLOR = Color3.fromRGB(126, 232, 196)
local BODY_COLOR = Color3.fromRGB(244, 240, 255)
local NEXT_COLOR = Color3.fromRGB(126, 214, 190)
local SKIP_COLOR = Color3.fromRGB(72, 52, 112)
local NEXT_TEXT = Color3.fromRGB(28, 24, 42)
local HINT_COLOR = Color3.fromRGB(186, 214, 206)

export type GuideOptions = {
	TextKey: string,
	KeyboardHintKey: string,
	IconKey: string,
	AllowDismiss: boolean,
	OnClose: () -> (),
	OnShown: () -> (),
}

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
local displayMode = "Dialogue"
local currentIndex = 0
local currentLines: { Line } = {}
local startedNotified = false
local onStarted: (() -> ())? = nil
local onClosed: (() -> ())? = nil
local allowSkip = true
local guideShown = false
local guideCloseHandler: (() -> ())? = nil
local hintKey = ""
local hintText = ""
local inputConnection: RBXScriptConnection? = nil

local screenGui: ScreenGui? = nil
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
local guideCloseButton: TextButton? = nil
local nextButton: TextButton? = nil
local skipButton: TextButton? = nil
local viewportConnection: RBXScriptConnection? = nil

local function currentViewport(): Vector2
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return Vector2.new(1280, 720)
	end
	return camera.ViewportSize
end

local function uiScale(): number
	return if displayMode == "Guide" then 1 else DIALOGUE_SCALE
end

local function layoutMetrics(viewport: Vector2, includePortrait: boolean): (number, number, number, number)
	local scale = uiScale()
	local margin = math.floor(24 * scale)
	local maxWidth = math.floor((if displayMode == "Guide" then 760 else 680) * scale)
	local minWidth = math.min(math.floor(280 * scale), math.max(160, viewport.X - margin))
	local width = math.clamp(viewport.X - margin, minWidth, maxWidth)
	local compact = displayMode == "Toast" or viewport.Y < 520 or viewport.X < 420
	local portraitBase = if displayMode == "Guide" then 120 else (if compact then 84 else 112)
	local portraitSize = if includePortrait then math.floor(portraitBase * scale) else 0
	local inner = width - math.floor(24 * scale)
	local minColumn = math.floor((24 + 24 + 96) * scale)
	if includePortrait and inner - portraitSize - 8 < minColumn then
		portraitSize = math.max(math.floor(64 * scale), inner - 8 - minColumn)
	end
	local textWidth = if includePortrait then math.max(math.floor(120 * scale), inner - portraitSize - 8) else math.max(math.floor(120 * scale), inner)
	local textSize = math.floor((if viewport.Y < 520 or viewport.X < 420 or displayMode == "Toast" then 15 else 17) * scale)
	return width, portraitSize, textWidth, textSize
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

local function measureBody(text: string, textSize: number, innerWidth: number): (number, number)
	local width = math.max(32, innerWidth)
	local ok, bounds = pcall(function()
		return TextService:GetTextSize(text, textSize, Enum.Font.Gotham, Vector2.new(width, 10000))
	end)
	local height = if ok and typeof(bounds) == "Vector2" then bounds.Y else textSize * 2
	local full = math.max(height, textSize + 4)
	local viewport = currentViewport()
	local maxHeight = math.max(textSize * 2, math.floor(viewport.Y * 0.32))
	return math.min(full, maxHeight), full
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
	local width, portraitSize, textWidth, textSize = layoutMetrics(currentViewport(), includePortrait)
	column.Size = UDim2.fromOffset(textWidth, 0)
	body.TextSize = textSize
	if nameLabel ~= nil then
		nameLabel.TextSize = textSize + 1
	end

	local scale = uiScale()
	local sidePad = math.max(24, math.floor(24 * scale))
	local rightPad = if guideShown then sidePad + 40 else sidePad
	local buttonHeight = math.floor(36 * scale * 0.6)
	local buttonText = math.floor(14 * scale)
	local function fitButton(button: TextButton?)
		if button == nil then
			return
		end
		button.TextSize = buttonText
		button.Size = UDim2.fromOffset(0, buttonHeight)
	end
	fitButton(skipButton)
	fitButton(nextButton)

	local scrollWidth = math.max(32, textWidth - sidePad - rightPad)
	local visibleHeight, fullHeight = measureBody(body.Text, textSize, scrollWidth)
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
		local _, hintFull = measureBody(hintLabel.Text, hintSize, math.max(32, scrollWidth - prefix))
		hintHeight = math.min(hintFull, hintSize * 3)
		hintLabel.Position = UDim2.fromOffset(prefix, 0)
		hintLabel.Size = UDim2.new(1, -prefix, 0, hintHeight)
		local rowHeight = math.max(hintHeight, hintSize + 6)
		hintRow.Size = UDim2.new(1, 0, 0, rowHeight)
		hintHeight = rowHeight + math.floor(6 * scale)
	end

	local header = column:FindFirstChild("Header")
	local footer = column:FindFirstChild("Footer")
	local skipVisible = skipButton ~= nil and skipButton.Visible
	local nextVisible = nextButton ~= nil and nextButton.Visible
	local nameVisible = nameLabel ~= nil and nameLabel.Visible
	local nameRow = math.floor(22 * scale)
	if header ~= nil and header:IsA("Frame") then
		header.Visible = nameVisible
		header.Size = UDim2.new(1, 0, 0, if header.Visible then nameRow else 0)
	end
	if nameLabel ~= nil then
		nameLabel.Size = UDim2.new(1, 0, 1, 0)
		nameLabel.TextSize = textSize + 1
	end

	local function buttonWidth(button: TextButton?): number
		if button == nil then
			return math.floor(96 * scale)
		end
		local ok, bounds = pcall(function()
			return TextService:GetTextSize(button.Text, button.TextSize, button.Font, Vector2.new(1000, buttonHeight))
		end)
		local textWidth = if ok and typeof(bounds) == "Vector2" then bounds.X else math.floor(72 * scale)
		return textWidth + math.floor(28 * scale)
	end

	local gap = math.floor(8 * scale)
	local nextWidth = if nextVisible then buttonWidth(nextButton) else 0
	local skipWidth = if skipVisible then buttonWidth(skipButton) else 0
	if nextButton ~= nil then
		nextButton.AnchorPoint = Vector2.new(1, 0.5)
		nextButton.Position = UDim2.new(1, 0, 0.5, 0)
	end
	if skipButton ~= nil then
		local skipOffset = if nextVisible then nextWidth + gap else 0
		skipButton.AnchorPoint = Vector2.new(1, 0.5)
		skipButton.Position = UDim2.new(1, -skipOffset, 0.5, 0)
	end
	local buttonsWidth = nextWidth + skipWidth
	if nextVisible and skipVisible then
		buttonsWidth += gap
	end
	if footer ~= nil and footer:IsA("Frame") then
		footer.Visible = nextVisible or skipVisible
		footer.Size = UDim2.new(1, 0, 0, if footer.Visible then buttonHeight else 0)
	end
	if pageLabel ~= nil then
		local pages = #currentLines
		pageLabel.Visible = not guideShown and (nextVisible or skipVisible) and pages > 1
		pageLabel.Text = `{currentIndex} / {pages}`
		pageLabel.TextSize = buttonText
		pageLabel.Position = UDim2.new(1, -(buttonsWidth + 14), 0.5, 0)
	end

	local nameHeight = if header ~= nil and header:IsA("GuiObject") and header.Visible then nameRow + math.floor(6 * scale) else 0
	local buttonRow = if nextVisible or skipVisible then buttonHeight + math.floor(4 * scale) else 0
	local textBlock = nameHeight + visibleHeight + hintHeight + buttonRow
	holder.Size = UDim2.fromOffset(math.max(portraitSize, 0), math.max(portraitSize, textBlock))
	local contentHeight = math.max(if includePortrait then portraitSize else 0, textBlock) + math.floor(24 * scale)
	local contentFrame = frame:FindFirstChild("Content")
	if contentFrame ~= nil then
		local contentPadding = contentFrame:FindFirstChildOfClass("UIPadding")
		if contentPadding ~= nil then
			local pad = math.floor(12 * scale)
			contentPadding.PaddingTop = UDim.new(0, pad)
			contentPadding.PaddingBottom = UDim.new(0, pad)
			contentPadding.PaddingLeft = UDim.new(0, pad)
			contentPadding.PaddingRight = UDim.new(0, pad)
		end
	end
	local textPadding = column:FindFirstChildOfClass("UIPadding")
	if textPadding ~= nil then
		textPadding.PaddingLeft = UDim.new(0, sidePad)
		textPadding.PaddingRight = UDim.new(0, rightPad)
	end
	local background = frame:FindFirstChild("Background")
	local usePanelImage = not guideShown
	if background ~= nil and background:IsA("ImageLabel") then
		if usePanelImage then
			local applied = UIImageUtil.apply(background, PANEL_KEY)
			background.Visible = applied
			background.ScaleType = Enum.ScaleType.Slice
			background.SliceCenter = SLICE_CENTER
			background.SliceScale = 1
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
	if guideShown then
		frame.AnchorPoint = Vector2.new(0.5, 0)
		frame.Position = UDim2.new(0.5, 0, 0, 64)
	else
		frame.AnchorPoint = Vector2.new(0.5, 1)
		frame.Position = UDim2.new(0.5, 0, 1, -8)
	end
	local content = frame:FindFirstChild("Content")
	if content ~= nil and content:IsA("Frame") then
		content.AutomaticSize = Enum.AutomaticSize.None
		content.Size = UDim2.fromScale(1, 1)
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
	if gui ~= nil and not guideShown then
		gui.Enabled = false
	end
	PresentationSlot.release("Dialogue")
	if closed ~= nil then
		closed()
	end
end

local function armAuto(line: Line)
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
	gui.DisplayOrder = 40
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Enabled = false
	gui.Parent = playerGui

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
	frame.Parent = root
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
		if guideShown then
			return
		end
		DialogueUIController.advance()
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

	local name = Instance.new("TextLabel")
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

	local body = Instance.new("TextLabel")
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

	local hintPcLabel = Instance.new("TextLabel")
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

	local keycap = Instance.new("TextLabel")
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

	local hintTextLabel = Instance.new("TextLabel")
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

	local page = Instance.new("TextLabel")
	page.Name = "Page"
	page.BackgroundTransparency = 1
	page.AnchorPoint = Vector2.new(1, 0.5)
	page.Position = UDim2.new(1, -120, 0.5, 0)
	page.Size = UDim2.fromOffset(72, 24)
	page.Font = Enum.Font.Gotham
	page.TextXAlignment = Enum.TextXAlignment.Right
	page.TextYAlignment = Enum.TextYAlignment.Center
	page.TextColor3 = Color3.fromRGB(168, 158, 196)
	page.TextSize = 14
	page.Text = ""
	page.Visible = false
	page.Active = false
	page.ZIndex = 3
	page.AutoLocalize = false
	page.Parent = footer

	local skip = makeButton("Skip", SKIP_COLOR, BODY_COLOR)
	skip.AnchorPoint = Vector2.new(1, 0.5)
	skip.Position = UDim2.new(1, -96, 0.5, 0)
	skip.AutoLocalize = false
	skip.ZIndex = 3
	skip.Parent = footer
	skip.Activated:Connect(function()
		if guideShown then
			local handler = guideCloseHandler
			if handler ~= nil then
				handler()
			end
			return
		end
		DialogueUIController.skip()
	end)

	local nextButtonLocal = makeButton("Next", NEXT_COLOR, NEXT_TEXT)
	nextButtonLocal.AnchorPoint = Vector2.new(1, 0.5)
	nextButtonLocal.Position = UDim2.new(1, 0, 0.5, 0)
	nextButtonLocal.AutoLocalize = false
	nextButtonLocal.ZIndex = 3
	nextButtonLocal.Parent = footer
	nextButtonLocal.Activated:Connect(function()
		DialogueUIController.advance()
	end)

	local guideClose = Instance.new("TextButton")
	guideClose.Name = "GuideClose"
	guideClose.AnchorPoint = Vector2.new(1, 0)
	guideClose.Position = UDim2.new(1, -12, 0, 12)
	guideClose.Size = UDim2.fromOffset(32, 32)
	guideClose.BackgroundColor3 = Color3.fromRGB(54, 42, 88)
	guideClose.BackgroundTransparency = 0
	guideClose.BorderSizePixel = 0
	guideClose.Font = Enum.Font.GothamBold
	guideClose.Text = "×"
	guideClose.TextSize = 20
	guideClose.TextColor3 = Color3.fromRGB(226, 218, 242)
	guideClose.AutoButtonColor = true
	guideClose.Visible = false
	guideClose.ZIndex = 5
	guideClose.AutoLocalize = false
	guideClose.Parent = frame
	local closeCorner = Instance.new("UICorner")
	closeCorner.CornerRadius = UDim.new(1, 0)
	closeCorner.Parent = guideClose
	local closeStroke = Instance.new("UIStroke")
	closeStroke.Color = Color3.fromRGB(186, 170, 220)
	closeStroke.Thickness = 1.5
	closeStroke.Transparency = 0.15
	closeStroke.Parent = guideClose
	guideClose.Activated:Connect(function()
		local handler = guideCloseHandler
		if handler ~= nil then
			handler()
		end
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
	guideCloseButton = guideClose
	nextButton = nextButtonLocal
	skipButton = skip

	local camera = Workspace.CurrentCamera
	if camera ~= nil and viewportConnection == nil then
		viewportConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			if shown or guideShown then
				layout()
			end
		end)
	end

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
	advancing = false
	startedNotified = false
	currentLines = lines
	allowSkip = options.AllowSkip
	displayMode = options.DisplayMode
	onStarted = options.OnStarted
	onClosed = options.OnClosed

	local gui = ensureGui()
	gui.Enabled = true
	if guideCloseButton ~= nil then
		guideCloseButton.Visible = false
	end
	local nextLabel = nextButton
	local skipLabel = skipButton
	if nextLabel ~= nil then
		nextLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.HUD.Next)
	end
	if skipLabel ~= nil then
		skipLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Gacha.RevealSkipAll)
		skipLabel.Visible = options.AllowSkip
	end
	showIndex(1)
end

local function disconnectHintInput()
	if inputConnection ~= nil then
		inputConnection:Disconnect()
		inputConnection = nil
	end
end

local function applyGuideIcon(iconKey: string): boolean
	local image = portrait
	local holder = portraitHolder
	if image == nil or holder == nil then
		return false
	end
	if iconKey == "" then
		holder.Visible = false
		return false
	end
	local anchor = image.AnchorPoint
	local position = image.Position
	local size = image.Size
	local applied = UIImageUtil.apply(image, iconKey)
	image.ScaleType = Enum.ScaleType.Fit
	image.BackgroundTransparency = 1
	image.AnchorPoint = anchor
	image.Position = position
	image.Size = size
	image.AutoButtonColor = false
	holder.Visible = applied
	return applied
end

local function keycapFromHint(text: string): string?
	if string.find(text, "1", 1, true) ~= nil and string.find(text, "4", 1, true) ~= nil then
		return "1-4"
	end
	if string.find(text, "Q", 1, true) ~= nil or string.find(text, "q", 1, true) ~= nil then
		return "Q"
	end
	return nil
end

local function refreshHint()
	local row = hintRow
	local label = hintLabel
	if row == nil or label == nil then
		return
	end
	local keyboard = UserInputService:GetLastInputType() == Enum.UserInputType.Keyboard
	local visible = hintText ~= "" and keyboard
	row.Visible = visible
	label.Visible = visible
	label.Text = hintText
	local key = if visible then keycapFromHint(hintText) else nil
	if hintPc ~= nil then
		hintPc.Visible = visible
	end
	if hintKeycap ~= nil then
		hintKeycap.Visible = key ~= nil
		hintKeycap.Text = if key ~= nil then key else ""
	end
	if guideShown then
		layout()
	end
end

function DialogueUIController.dismissGuide()
	if not guideShown then
		return
	end
	guideShown = false
	session += 1
	guideCloseHandler = nil
	hintKey = ""
	hintText = ""
	disconnectHintInput()
	if nameLabel ~= nil then
		nameLabel.Visible = true
	end
	if portraitHolder ~= nil then
		portraitHolder.Visible = true
	end
	if hintLabel ~= nil then
		hintLabel.Visible = false
		hintLabel.Text = ""
	end
	if hintRow ~= nil then
		hintRow.Visible = false
	end
	if hintKeycap ~= nil then
		hintKeycap.Visible = false
		hintKeycap.Text = ""
	end
	if nextButton ~= nil then
		nextButton.Visible = true
	end
	if guideCloseButton ~= nil then
		guideCloseButton.Visible = false
	end
	local gui = screenGui
	if gui ~= nil and not shown then
		gui.Enabled = false
	end
	PresentationSlot.release("Tutorial")
end

function DialogueUIController.isGuideShowing(): boolean
	return guideShown
end

function DialogueUIController.showGuide(options: GuideOptions): boolean
	if shown or guideShown then
		return false
	end
	if not PresentationSlot.acquire("Tutorial") then
		return false
	end

	session += 1
	local sessionAt = session
	guideShown = true
	displayMode = "Guide"
	guideCloseHandler = options.OnClose
	hintKey = options.KeyboardHintKey
	hintText = ""

	local gui = ensureGui()
	gui.Enabled = true
	local bodyText = Localization.getTextAsync(options.TextKey)
	local loadedHint = if hintKey ~= "" then Localization.getTextAsync(hintKey) else ""
	if sessionAt ~= session or not guideShown then
		if guideShown then
			DialogueUIController.dismissGuide()
		end
		return false
	end

	if nameLabel ~= nil then
		nameLabel.Visible = false
		nameLabel.Text = ""
	end
	if nextButton ~= nil then
		nextButton.Visible = false
	end
	if skipButton ~= nil then
		skipButton.Visible = false
	end
	if guideCloseButton ~= nil then
		guideCloseButton.Visible = options.AllowDismiss
	end
	applyGuideIcon(options.IconKey)
	local body = bodyLabel
	if body ~= nil then
		body.Text = bodyText
	end
	hintText = loadedHint
	refreshHint()
	disconnectHintInput()
	inputConnection = UserInputService.LastInputTypeChanged:Connect(refreshHint)
	options.OnShown()
	return true
end

return DialogueUIController
