--!strict
--[[
	HudBuilder (Client)
	역할: 랜드스케이프 전투 HUD 를 코드로 생성합니다.
	      레이아웃은 Clash Royale 전투 화면을 참고하되, 모바일·PC 가로 화면에 맞춰
	      Scale + UISizeConstraint 로 4:3 ~ 22:9 비율을 소화합니다.
]]

local TweenService = game:GetService("TweenService")

local CARD_SLOT_COUNT = 4
local CARD_ASPECT_RATIO = 0.72 -- width / height
local ENERGY_SEGMENT_COUNT = 10

-- 중앙 상단 / 우상단 / 우하단 패널이 같은 값을 씁니다. 0 = 불투명, 1 = 완전 투명
local PANEL_BACKGROUND_TRANSPARENCY = 0.22

-- 중앙 상단 · 우상단 칩의 화면 상단 여백
local HUD_PAD_TOP = UDim.new(0.01, 2)
-- 우상단 · 우하단 패널의 화면 우측 여백
local HUD_PAD_RIGHT = UDim.new(0.01, 2)

local TOP_CHIP_WIDTH_SCALE = 0.22
local TOP_CHIP_HEIGHT_SCALE = 0.075
local TOP_CHIP_MAX_WIDTH = 420
local TOP_CHIP_MIN_WIDTH = 140
-- 스테이지 이름 + 남은 시간을 한 칩에 넣습니다. 현재 대비 20% 축소.
local TIMER_CHIP_WIDTH_SCALE = TOP_CHIP_WIDTH_SCALE * 0.85 * 0.8

-- 우하단 트레이: 카드 슬롯 영역은 기존 화면 비율을 유지하고, 나머지 여백은 5px 로 조입니다.
-- 이전 트레이(0.344 x 0.33, 패딩 좌우 1.8% / 상하 4%, 덱 행 70%, 카드 열 82%, 게이지 행 18%)에서 환산했습니다.
local TRAY_GAP_PX = 5
local CARD_AREA_WIDTH_SCALE = 0.344 * (1 - 0.036) * 0.82
local CARD_AREA_HEIGHT_SCALE = 0.33 * (1 - 0.08) * 0.7
local NEXT_COL_WIDTH_SCALE = 0.344 * (1 - 0.036) * 0.16
local ENERGY_ROW_HEIGHT_SCALE = 0.33 * (1 - 0.08) * 0.18 * 1.5
-- 다음 카드 영역은 가로·세로 모두 현재 대비 120%, 게이지 가로는 현재 대비 90%
local NEXT_AREA_SCALE = 0.6 * 1.2
local ENERGY_WIDTH_SCALE = 0.9
-- 카드 슬롯과 트레이 오른쪽 테두리 사이
local CARD_AREA_RIGHT_GAP_PX = 2
-- 우하단 트레이와 카메라 리셋 버튼 사이
local CAMERA_RESET_GAP_PX = 8

local COLOR = {
	Tray = Color3.fromRGB(16, 28, 64),
	TrayStroke = Color3.fromRGB(70, 110, 190),
	TopChip = Color3.fromRGB(12, 18, 36),
	Card = Color3.fromRGB(36, 58, 110),
	CardEmpty = Color3.fromRGB(22, 32, 58),
	CardSelected = Color3.fromRGB(255, 214, 96),
	PortraitA = Color3.fromRGB(72, 118, 196),
	PortraitB = Color3.fromRGB(176, 132, 64),
	Cost = Color3.fromRGB(168, 72, 230),
	CostLocked = Color3.fromRGB(86, 86, 110),
	EnergyFill = Color3.fromRGB(186, 78, 232),
	EnergyEmpty = Color3.fromRGB(42, 28, 72),
	Text = Color3.fromRGB(255, 255, 255),
	TextMuted = Color3.fromRGB(196, 206, 230),
	ResultWin = Color3.fromRGB(60, 100, 200),
	ResultLose = Color3.fromRGB(220, 60, 60),
	ResultButton = Color3.fromRGB(36, 58, 110),
}

export type CardView = {
	UnitId: number?,
	Name: string,
	Cost: number,
	Affordable: boolean,
}

export type CardWidgets = {
	Button: ImageButton,
	Portrait: Frame,
	NameLabel: TextLabel,
	CostBadge: Frame,
	CostLabel: TextLabel,
	EmptyLabel: TextLabel,
}

export type BattleHud = {
	ScreenGui: ScreenGui,
	setCaptions: (nextCaptionText: string, energyMaxText: string) -> (),
	setTimerVisible: (boolean) -> (),
	setStageName: (string) -> (),
	setRemainingSeconds: (number) -> (),
	setEnergy: (current: number, maxEnergy: number) -> (),
	setCard: (index: number, card: CardView?) -> (),
	setNextCard: (card: CardView?) -> (),
	setSelectedIndex: (index: number?) -> (),
	onCardActivated: ((index: number) -> ()) -> (),
	onCardPressed: ((index: number, input: InputObject) -> ()) -> (),
	onCameraResetActivated: (() -> ()) -> (),
	showMatchResult: (isVictory: boolean, title: string, confirmText: string) -> (),
	onMatchResultConfirm: (() -> ()) -> (),
	destroy: () -> (),
}

local function applyCorner(parent: Instance, scale: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(scale, 0)
	corner.Parent = parent
end

local function applyStroke(parent: Instance, color: Color3, thickness: number, transparency: number)
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Transparency = transparency
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
	return stroke
end

local function applyTextSize(label: TextLabel, minSize: number, maxSize: number)
	label.TextScaled = true
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = minSize
	constraint.MaxTextSize = maxSize
	constraint.Parent = label
end

-- TextScaled 는 글자 폭에 맞춰 크기가 바뀌므로, 인게임 타이머처럼
-- 값은 변해도 크기는 유지해야 하는 라벨은 높이만 보고 고정합니다.
local function applyHeightLockedTextSize(label: TextLabel, minSize: number, maxSize: number, heightRatio: number)
	label.TextScaled = false

	local function syncTextSize()
		local height = label.AbsoluteSize.Y
		if height <= 0 then
			return
		end

		label.TextSize = math.clamp(math.floor(height * heightRatio + 0.5), minSize, maxSize)
	end

	label:GetPropertyChangedSignal("AbsoluteSize"):Connect(syncTextSize)
	syncTextSize()
end

local function createShadowText(name: string, parent: Instance): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = COLOR.Text
	label.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	label.TextStrokeTransparency = 0.35
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Parent = parent
	return label
end

local function createTopChip(name: string, parent: Instance, anchor: Vector2, position: UDim2, widthScale: number): Frame
	local chip = Instance.new("Frame")
	chip.Name = name
	chip.AnchorPoint = anchor
	chip.Position = position
	chip.Size = UDim2.fromScale(widthScale, TOP_CHIP_HEIGHT_SCALE)
	chip.BackgroundColor3 = COLOR.TopChip
	chip.BackgroundTransparency = PANEL_BACKGROUND_TRANSPARENCY
	chip.BorderSizePixel = 0
	chip.Parent = parent

	local widthRatio = widthScale / TOP_CHIP_WIDTH_SCALE
	local sizeConstraint = Instance.new("UISizeConstraint")
	sizeConstraint.MinSize = Vector2.new(math.floor(TOP_CHIP_MIN_WIDTH * widthRatio), 36)
	sizeConstraint.MaxSize = Vector2.new(math.floor(TOP_CHIP_MAX_WIDTH * widthRatio), 64)
	sizeConstraint.Parent = chip

	applyCorner(chip, 0.22)
	applyStroke(chip, Color3.fromRGB(255, 255, 255), 1, 0.82)

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.06, 0)
	padding.PaddingRight = UDim.new(0.06, 0)
	padding.Parent = chip

	return chip
end

local function portraitColor(unitId: number?): Color3
	if unitId == nil then
		return COLOR.CardEmpty
	end

	if unitId % 2 == 0 then
		return COLOR.PortraitB
	end

	return COLOR.PortraitA
end

local function createCard(name: string, parent: Instance, isPreview: boolean): CardWidgets
	local button = Instance.new("ImageButton")
	button.Name = name
	button.AutoButtonColor = not isPreview
	button.BackgroundColor3 = if isPreview then COLOR.CardEmpty else COLOR.Card
	button.BackgroundTransparency = 0.05
	button.BorderSizePixel = 0
	button.Image = ""
	button.ImageTransparency = 1
	button.ScaleType = Enum.ScaleType.Fit
	button.Parent = parent

	if isPreview then
		button.Size = UDim2.fromScale(1, 0.72)
		button.AnchorPoint = Vector2.new(0.5, 0.5)
		button.Position = UDim2.fromScale(0.5, 0.58)
	else
		button.Size = UDim2.fromScale(0.2, 0.92)
		button.LayoutOrder = 0
	end

	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = CARD_ASPECT_RATIO
	aspect.DominantAxis = Enum.DominantAxis.Height
	aspect.Parent = button

	applyCorner(button, 0.1)
	local selectionStroke = applyStroke(button, COLOR.CardSelected, 2.5, 1)

	local portrait = Instance.new("Frame")
	portrait.Name = "Portrait"
	portrait.BackgroundColor3 = COLOR.CardEmpty
	portrait.BorderSizePixel = 0
	portrait.Size = UDim2.fromScale(1, 0.72)
	portrait.Parent = button
	applyCorner(portrait, 0.08)

	local nameLabel = createShadowText("Name", button)
	nameLabel.AnchorPoint = Vector2.new(0.5, 1)
	nameLabel.Position = UDim2.fromScale(0.5, 0.86)
	nameLabel.Size = UDim2.fromScale(0.9, 0.16)
	nameLabel.Text = ""
	nameLabel.TextXAlignment = Enum.TextXAlignment.Center
	applyTextSize(nameLabel, 8, 16)

	local costBadge = Instance.new("Frame")
	costBadge.Name = "CostBadge"
	costBadge.AnchorPoint = Vector2.new(0.5, 1)
	costBadge.Position = UDim2.fromScale(0.5, 1.02)
	costBadge.Size = UDim2.fromScale(0.42, 0.22)
	costBadge.BackgroundColor3 = COLOR.Cost
	costBadge.BorderSizePixel = 0
	costBadge.ZIndex = 3
	costBadge.Parent = button

	local costAspect = Instance.new("UIAspectRatioConstraint")
	costAspect.AspectRatio = 1
	costAspect.Parent = costBadge
	applyCorner(costBadge, 1)
	applyStroke(costBadge, Color3.fromRGB(255, 255, 255), 1.4, 0.25)

	local costLabel = createShadowText("Cost", costBadge)
	costLabel.Size = UDim2.fromScale(1, 1)
	costLabel.Text = ""
	costLabel.TextXAlignment = Enum.TextXAlignment.Center
	applyTextSize(costLabel, 10, 22)

	local emptyLabel = createShadowText("Empty", button)
	emptyLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	emptyLabel.Position = UDim2.fromScale(0.5, 0.42)
	emptyLabel.Size = UDim2.fromScale(0.7, 0.24)
	emptyLabel.Text = ""
	emptyLabel.TextColor3 = COLOR.TextMuted
	emptyLabel.TextXAlignment = Enum.TextXAlignment.Center
	emptyLabel.Visible = false
	applyTextSize(emptyLabel, 10, 18)

	button:SetAttribute("SelectionStroke", true)
	selectionStroke.Name = "SelectionStroke"

	return {
		Button = button,
		Portrait = portrait,
		NameLabel = nameLabel,
		CostBadge = costBadge,
		CostLabel = costLabel,
		EmptyLabel = emptyLabel,
	}
end

local function applyCardView(widgets: CardWidgets, card: CardView?, emptyText: string)
	local hasUnit = card ~= nil and card.UnitId ~= nil
	widgets.EmptyLabel.Visible = not hasUnit and emptyText ~= ""
	widgets.EmptyLabel.Text = if hasUnit then "" else emptyText
	widgets.NameLabel.Visible = hasUnit
	widgets.CostBadge.Visible = hasUnit

	if not hasUnit or card == nil then
		widgets.Portrait.BackgroundColor3 = COLOR.CardEmpty
		widgets.Button.BackgroundColor3 = COLOR.CardEmpty
		widgets.NameLabel.Text = ""
		widgets.CostLabel.Text = ""
		return
	end

	widgets.Portrait.BackgroundColor3 = portraitColor(card.UnitId)
	widgets.Button.BackgroundColor3 = COLOR.Card
	widgets.NameLabel.Text = card.Name
	widgets.CostLabel.Text = tostring(card.Cost)
	widgets.CostBadge.BackgroundColor3 = if card.Affordable then COLOR.Cost else COLOR.CostLocked
	widgets.Portrait.BackgroundTransparency = if card.Affordable then 0 else 0.28
end

local function createEnergyBar(parent: Instance): (Frame, Frame, TextLabel, TextLabel)
	local row = Instance.new("Frame")
	row.Name = "EnergyRow"
	row.BackgroundTransparency = 1
	row.ClipsDescendants = false
	row.LayoutOrder = 2
	row.Parent = parent

	-- CanvasGroup + UICorner 가 자식 Fill 을 캡슐 형태로 잘라, 사각형 Fill 이
	-- 트랙의 둥근 양 끝을 덮지 않게 합니다. 외곽선은 그 위에 따로 올립니다.
	local track = Instance.new("CanvasGroup")
	track.Name = "Track"
	track.BackgroundColor3 = COLOR.EnergyEmpty
	track.BorderSizePixel = 0
	track.Size = UDim2.fromScale(1, 1)
	track.ZIndex = 1
	track.Parent = row
	applyCorner(track, 0.2)

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = COLOR.EnergyFill
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(0, 1)
	fill.ZIndex = 1
	fill.Parent = track
	applyCorner(fill, 0.2)

	local ticks = Instance.new("Frame")
	ticks.Name = "Ticks"
	ticks.BackgroundTransparency = 1
	ticks.Size = UDim2.fromScale(1, 1)
	ticks.ZIndex = 2
	ticks.Parent = track

	for index = 1, ENERGY_SEGMENT_COUNT - 1 do
		local tick = Instance.new("Frame")
		tick.Name = `Tick_{index}`
		tick.AnchorPoint = Vector2.new(0.5, 0.5)
		tick.Position = UDim2.fromScale(index / ENERGY_SEGMENT_COUNT, 0.5)
		tick.Size = UDim2.new(0, 1, 0.7, 0)
		tick.BackgroundColor3 = Color3.fromRGB(12, 18, 36)
		tick.BackgroundTransparency = 0.35
		tick.BorderSizePixel = 0
		tick.ZIndex = 2
		tick.Parent = ticks
	end

	local outline = Instance.new("Frame")
	outline.Name = "Outline"
	outline.BackgroundTransparency = 1
	outline.Size = UDim2.fromScale(1, 1)
	outline.ZIndex = 3
	outline.Parent = row
	applyCorner(outline, 0.2)
	applyStroke(outline, Color3.fromRGB(255, 255, 255), 1, 0.75)

	-- 참조 이미지처럼 현재 수량은 바 앞쪽 위에 겹치고, 최대값은 그 바로 아래에 둡니다.
	local values = Instance.new("Frame")
	values.Name = "Values"
	values.BackgroundTransparency = 1
	values.AnchorPoint = Vector2.new(-0.1, 0.3)
	values.Position = UDim2.new(0, 6, 0, 0)
	values.Size = UDim2.new(0.28, 0, 1.55, 0)
	values.ZIndex = 5
	values.Parent = row

	local currentLabel = createShadowText("Current", values)
	currentLabel.Size = UDim2.fromScale(1, 0.62)
	currentLabel.Font = Enum.Font.GothamBold
	currentLabel.Text = "0"
	currentLabel.TextColor3 = COLOR.Text
	currentLabel.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	currentLabel.TextStrokeTransparency = 0.15
	currentLabel.TextXAlignment = Enum.TextXAlignment.Left
	currentLabel.TextYAlignment = Enum.TextYAlignment.Bottom
	applyTextSize(currentLabel, 24, 48)

	local maxLabel = createShadowText("Max", values)
	maxLabel.Position = UDim2.fromScale(0, 0.62)
	maxLabel.Size = UDim2.fromScale(1, 0.38)
	maxLabel.Font = Enum.Font.GothamBold
	maxLabel.Text = ""
	maxLabel.TextColor3 = COLOR.EnergyFill
	maxLabel.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	maxLabel.TextStrokeTransparency = 0
	maxLabel.TextXAlignment = Enum.TextXAlignment.Left
	maxLabel.TextYAlignment = Enum.TextYAlignment.Top
	applyTextSize(maxLabel, 8, 14)

	return row, fill, currentLabel, maxLabel
end

local function createCameraIcon(parent: Instance)
	local icon = Instance.new("Frame")
	icon.Name = "CameraIcon"
	icon.BackgroundTransparency = 1
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Position = UDim2.fromScale(0.5, 0.5)
	icon.Size = UDim2.fromScale(0.58, 0.58)
	icon.Parent = parent

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundColor3 = COLOR.Text
	body.BorderSizePixel = 0
	body.AnchorPoint = Vector2.new(0.5, 0.5)
	body.Position = UDim2.fromScale(0.46, 0.56)
	body.Size = UDim2.fromScale(0.78, 0.56)
	body.Parent = icon
	applyCorner(body, 0.22)

	local lens = Instance.new("Frame")
	lens.Name = "Lens"
	lens.BackgroundColor3 = COLOR.Tray
	lens.BorderSizePixel = 0
	lens.AnchorPoint = Vector2.new(0.5, 0.5)
	lens.Position = UDim2.fromScale(0.5, 0.5)
	lens.Size = UDim2.fromScale(0.42, 0.62)
	lens.Parent = body
	applyCorner(lens, 1)
	applyStroke(lens, COLOR.Text, 1.4, 0.15)

	local viewfinder = Instance.new("Frame")
	viewfinder.Name = "Viewfinder"
	viewfinder.BackgroundColor3 = COLOR.Text
	viewfinder.BorderSizePixel = 0
	viewfinder.AnchorPoint = Vector2.new(0.5, 1)
	viewfinder.Position = UDim2.fromScale(0.32, 0.3)
	viewfinder.Size = UDim2.fromScale(0.22, 0.18)
	viewfinder.Parent = icon
	applyCorner(viewfinder, 0.3)

	local shutter = Instance.new("Frame")
	shutter.Name = "Shutter"
	shutter.BackgroundColor3 = COLOR.Text
	shutter.BorderSizePixel = 0
	shutter.AnchorPoint = Vector2.new(0, 0.5)
	shutter.Position = UDim2.fromScale(0.82, 0.56)
	shutter.Size = UDim2.fromScale(0.16, 0.28)
	shutter.Parent = icon
	applyCorner(shutter, 0.4)
end

local function createCameraResetButton(parent: Instance): ImageButton
	local button = Instance.new("ImageButton")
	button.Name = "CameraReset"
	button.AutoButtonColor = true
	button.Image = ""
	button.BackgroundColor3 = COLOR.Tray
	button.BackgroundTransparency = PANEL_BACKGROUND_TRANSPARENCY
	button.BorderSizePixel = 0
	button.AnchorPoint = Vector2.new(1, 1)
	button.Position = UDim2.new(1 - HUD_PAD_RIGHT.Scale, -HUD_PAD_RIGHT.Offset, 1, 0)
	button.Size = UDim2.fromOffset(34, 34)
	button.Parent = parent

	applyCorner(button, 1)
	applyStroke(button, COLOR.TrayStroke, 1.6, 0.35)
	createCameraIcon(button)

	return button
end

local HudBuilder = {}

HudBuilder.CardSlotCount = CARD_SLOT_COUNT

function HudBuilder.create(playerGui: PlayerGui): BattleHud
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "BattleHud"
	screenGui.IgnoreGuiInset = true
	screenGui.ResetOnSpawn = false
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.DisplayOrder = 20
	screenGui.Parent = playerGui

	local root = Instance.new("Frame")
	root.Name = "Root"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	root.Parent = screenGui

	local safePadding = Instance.new("UIPadding")
	safePadding.PaddingBottom = UDim.new(0.015, 8)
	safePadding.PaddingLeft = UDim.new(0.02, 10)
	safePadding.Parent = root

	local timerChip = createTopChip(
		"TimerChip",
		root,
		Vector2.new(1, 0),
		UDim2.new(1 - HUD_PAD_RIGHT.Scale, -HUD_PAD_RIGHT.Offset, HUD_PAD_TOP.Scale, HUD_PAD_TOP.Offset),
		TIMER_CHIP_WIDTH_SCALE
	)
	timerChip.Visible = false

	local timerLabels = Instance.new("Frame")
	timerLabels.Name = "Labels"
	timerLabels.BackgroundTransparency = 1
	timerLabels.AnchorPoint = Vector2.new(0.5, 0.5)
	timerLabels.Position = UDim2.fromScale(0.5, 0.5)
	timerLabels.Size = UDim2.fromScale(0.92, 1)
	timerLabels.Parent = timerChip

	local timerLayout = Instance.new("UIListLayout")
	timerLayout.FillDirection = Enum.FillDirection.Horizontal
	timerLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	timerLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	timerLayout.SortOrder = Enum.SortOrder.LayoutOrder
	timerLayout.Padding = UDim.new(0, 8)
	timerLayout.Parent = timerLabels

	local stageName = createShadowText("StageName", timerLabels)
	stageName.Size = UDim2.fromScale(0.52, 1)
	stageName.LayoutOrder = 1
	stageName.Text = ""
	stageName.TextXAlignment = Enum.TextXAlignment.Right
	applyTextSize(stageName, 12, 22)

	local timerValue = createShadowText("Value", timerLabels)
	timerValue.Size = UDim2.fromScale(0.42, 1)
	timerValue.LayoutOrder = 2
	timerValue.Text = ""
	timerValue.TextXAlignment = Enum.TextXAlignment.Left
	applyHeightLockedTextSize(timerValue, 16, 28, 0.5)

	local tray = Instance.new("Frame")
	tray.Name = "DeckTray"
	tray.AnchorPoint = Vector2.new(1, 1)
	tray.Position = UDim2.new(1 - HUD_PAD_RIGHT.Scale, -HUD_PAD_RIGHT.Offset, 1, 0)
	tray.BackgroundColor3 = COLOR.Tray
	tray.BackgroundTransparency = PANEL_BACKGROUND_TRANSPARENCY
	tray.BorderSizePixel = 0
	tray.ClipsDescendants = false
	tray.Parent = root

	applyCorner(tray, 0.06)
	applyStroke(tray, COLOR.TrayStroke, 1.6, 0.35)

	local trayPadding = Instance.new("UIPadding")
	trayPadding.PaddingTop = UDim.new(0, TRAY_GAP_PX)
	trayPadding.PaddingBottom = UDim.new(0, TRAY_GAP_PX)
	trayPadding.PaddingLeft = UDim.new(0, TRAY_GAP_PX)
	trayPadding.PaddingRight = UDim.new(0, CARD_AREA_RIGHT_GAP_PX)
	trayPadding.Parent = tray

	local trayLayout = Instance.new("UIListLayout")
	trayLayout.FillDirection = Enum.FillDirection.Vertical
	trayLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	trayLayout.SortOrder = Enum.SortOrder.LayoutOrder
	trayLayout.Padding = UDim.new(0, TRAY_GAP_PX)
	trayLayout.Parent = tray

	local deckRow = Instance.new("Frame")
	deckRow.Name = "DeckRow"
	deckRow.BackgroundTransparency = 1
	deckRow.LayoutOrder = 1
	deckRow.Parent = tray

	local deckLayout = Instance.new("UIListLayout")
	deckLayout.FillDirection = Enum.FillDirection.Horizontal
	deckLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	deckLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	deckLayout.SortOrder = Enum.SortOrder.LayoutOrder
	deckLayout.Padding = UDim.new(0, TRAY_GAP_PX)
	deckLayout.Parent = deckRow

	local nextColumn = Instance.new("Frame")
	nextColumn.Name = "NextColumn"
	nextColumn.BackgroundTransparency = 1
	nextColumn.LayoutOrder = 1
	nextColumn.Parent = deckRow

	local nextCaption = createShadowText("NextCaption", nextColumn)
	nextCaption.Size = UDim2.fromScale(1, 0.18)
	nextCaption.Text = ""
	nextCaption.TextColor3 = COLOR.TextMuted
	nextCaption.TextXAlignment = Enum.TextXAlignment.Center
	applyTextSize(nextCaption, 8, 14)

	local nextCard = createCard("NextCard", nextColumn, true)
	nextCard.Button.Active = false

	local cardsColumn = Instance.new("Frame")
	cardsColumn.Name = "CardsColumn"
	cardsColumn.BackgroundTransparency = 1
	cardsColumn.LayoutOrder = 2
	cardsColumn.Parent = deckRow

	local cardsLayout = Instance.new("UIListLayout")
	cardsLayout.FillDirection = Enum.FillDirection.Horizontal
	cardsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	cardsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	cardsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	cardsLayout.Padding = UDim.new(0.01, 0)
	cardsLayout.Parent = cardsColumn

	local cards: { CardWidgets } = {}
	for index = 1, CARD_SLOT_COUNT do
		local card = createCard(`Card_{index}`, cardsColumn, false)
		card.Button.LayoutOrder = index
		table.insert(cards, card)
	end

	local energyRow, energyFill, energyCurrentLabel, energyMaxLabel = createEnergyBar(tray)
	local energyMaxCaption = ""
	local cameraResetButton = createCameraResetButton(root)

	local resultOverlay = Instance.new("Frame")
	resultOverlay.Name = "MatchResultOverlay"
	resultOverlay.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	resultOverlay.BackgroundTransparency = 0.35
	resultOverlay.BorderSizePixel = 0
	resultOverlay.Size = UDim2.fromScale(1, 1)
	resultOverlay.Visible = false
	resultOverlay.ZIndex = 50
	resultOverlay.Active = true
	resultOverlay.Parent = screenGui

	local resultContent = Instance.new("Frame")
	resultContent.Name = "Content"
	resultContent.AnchorPoint = Vector2.new(0.5, 0.5)
	resultContent.Position = UDim2.fromScale(0.5, 0.48)
	resultContent.Size = UDim2.fromScale(0.72, 0.28)
	resultContent.BackgroundTransparency = 1
	resultContent.ZIndex = 51
	resultContent.Parent = resultOverlay

	local resultTitle = Instance.new("TextLabel")
	resultTitle.Name = "Title"
	resultTitle.BackgroundTransparency = 1
	resultTitle.AnchorPoint = Vector2.new(0.5, 0.5)
	resultTitle.Position = UDim2.fromScale(0.5, 0.38)
	resultTitle.Size = UDim2.fromScale(1, 0.55)
	resultTitle.Font = Enum.Font.GothamBlack
	resultTitle.Text = ""
	resultTitle.TextColor3 = COLOR.ResultWin
	resultTitle.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	resultTitle.TextStrokeTransparency = 0.4
	resultTitle.TextScaled = true
	resultTitle.ZIndex = 52
	resultTitle.Parent = resultContent

	local resultTitleSize = Instance.new("UITextSizeConstraint")
	resultTitleSize.MinTextSize = 28
	resultTitleSize.MaxTextSize = 72
	resultTitleSize.Parent = resultTitle

	local resultTitleScale = Instance.new("UIScale")
	resultTitleScale.Scale = 0.2
	resultTitleScale.Parent = resultTitle

	local confirmButton = Instance.new("TextButton")
	confirmButton.Name = "Confirm"
	confirmButton.AnchorPoint = Vector2.new(0.5, 0.5)
	confirmButton.Position = UDim2.fromScale(0.5, 0.88)
	confirmButton.Size = UDim2.fromScale(0.28, 0.28)
	confirmButton.BackgroundColor3 = COLOR.ResultButton
	confirmButton.BorderSizePixel = 0
	confirmButton.AutoButtonColor = true
	confirmButton.Font = Enum.Font.GothamBold
	confirmButton.Text = ""
	confirmButton.TextColor3 = COLOR.Text
	confirmButton.TextScaled = true
	confirmButton.ZIndex = 52
	confirmButton.Parent = resultContent
	applyCorner(confirmButton, 0.18)
	applyStroke(confirmButton, COLOR.TrayStroke, 2, 0.15)

	local confirmTextSize = Instance.new("UITextSizeConstraint")
	confirmTextSize.MinTextSize = 16
	confirmTextSize.MaxTextSize = 28
	confirmTextSize.Parent = confirmButton

	local confirmSizeConstraint = Instance.new("UISizeConstraint")
	confirmSizeConstraint.MinSize = Vector2.new(140, 44)
	confirmSizeConstraint.MaxSize = Vector2.new(280, 64)
	confirmSizeConstraint.Parent = confirmButton

	local function getViewportSize(): Vector2
		local camera = workspace.CurrentCamera
		if camera ~= nil and camera.ViewportSize.X > 0 and camera.ViewportSize.Y > 0 then
			return camera.ViewportSize
		end

		return Vector2.new(1280, 720)
	end

	-- 카드 슬롯은 화면 비율로 크기를 고정하고, 트레이는 그 둘레를 5px 로만 감쌉니다.
	-- 왼쪽 여백은 요청에 없어 우측·상단과 같이 5px 로 맞춰 빈 공간을 만들지 않습니다.
	local function layoutTray()
		local viewport = getViewportSize()
		local cardsWidth = CARD_AREA_WIDTH_SCALE * viewport.X
		local cardsHeight = CARD_AREA_HEIGHT_SCALE * viewport.Y
		local previousNextWidth = NEXT_COL_WIDTH_SCALE * viewport.X
		local nextWidth = previousNextWidth * NEXT_AREA_SCALE
		local nextHeight = cardsHeight * NEXT_AREA_SCALE
		local energyHeight = ENERGY_ROW_HEIGHT_SCALE * viewport.Y
		local previousContentWidth = previousNextWidth + TRAY_GAP_PX + cardsWidth
		local deckWidth = nextWidth + TRAY_GAP_PX + cardsWidth
		local energyWidth = previousContentWidth * ENERGY_WIDTH_SCALE
		-- 게이지가 카드 행보다 넓어지면 트레이가 다시 커지므로, 덱 행 너비를 넘지 않게 합니다.
		energyWidth = math.min(energyWidth, deckWidth)

		cardsColumn.Size = UDim2.fromOffset(cardsWidth, cardsHeight)
		nextColumn.Size = UDim2.fromOffset(nextWidth, nextHeight)
		deckRow.Size = UDim2.fromOffset(deckWidth, cardsHeight)
		energyRow.Size = UDim2.fromOffset(energyWidth, energyHeight)
		local trayWidth = deckWidth + TRAY_GAP_PX + CARD_AREA_RIGHT_GAP_PX
		local trayHeight = cardsHeight + energyHeight + TRAY_GAP_PX * 3
		tray.Size = UDim2.fromOffset(trayWidth, trayHeight)

		local buttonSize = math.floor(math.clamp(energyHeight + 22, 52, 72) * 0.6)
		cameraResetButton.Size = UDim2.fromOffset(buttonSize, buttonSize)
		cameraResetButton.Position = UDim2.new(
			1 - HUD_PAD_RIGHT.Scale,
			-HUD_PAD_RIGHT.Offset - trayWidth - CAMERA_RESET_GAP_PX,
			1,
			0
		)
	end

	layoutTray()

	local camera = workspace.CurrentCamera
	if camera ~= nil then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(layoutTray)
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		local nextCamera = workspace.CurrentCamera
		if nextCamera ~= nil then
			nextCamera:GetPropertyChangedSignal("ViewportSize"):Connect(layoutTray)
			layoutTray()
		end
	end)

	local selectedIndex: number? = nil
	local cardActivated: ((number) -> ())? = nil
	local cardPressed: ((number, InputObject) -> ())? = nil
	local cameraResetActivated: (() -> ())? = nil
	local matchResultConfirm: (() -> ())? = nil

	local function refreshSelection()
		for index, card in cards do
			local stroke = card.Button:FindFirstChild("SelectionStroke")
			if stroke ~= nil and stroke:IsA("UIStroke") then
				stroke.Transparency = if selectedIndex == index then 0.05 else 1
			end
		end
	end

	for index, card in cards do
		card.Button.InputBegan:Connect(function(input: InputObject)
			if input.UserInputType ~= Enum.UserInputType.MouseButton1
				and input.UserInputType ~= Enum.UserInputType.Touch
			then
				return
			end

			local callback = cardPressed
			if callback ~= nil then
				callback(index, input)
			end
		end)

		card.Button.Activated:Connect(function()
			local callback = cardActivated
			if callback ~= nil then
				callback(index)
			end
		end)
	end

	cameraResetButton.Activated:Connect(function()
		local callback = cameraResetActivated
		if callback ~= nil then
			callback()
		end
	end)

	confirmButton.Activated:Connect(function()
		local callback = matchResultConfirm
		if callback ~= nil then
			callback()
		end
	end)

	local hud: BattleHud = {
		ScreenGui = screenGui,
		setCaptions = function(nextCaptionText: string, energyMaxText: string)
			nextCaption.Text = nextCaptionText
			energyMaxCaption = energyMaxText
		end,
		setTimerVisible = function(isVisible: boolean)
			timerChip.Visible = isVisible
		end,
		setStageName = function(name: string)
			stageName.Text = name
		end,
		setRemainingSeconds = function(seconds: number)
			local remaining = math.max(0, math.floor(seconds + 0.5))
			local minutes = math.floor(remaining / 60)
			local secs = remaining % 60
			timerValue.Text = string.format("%02d:%02d", minutes, secs)
		end,
		setEnergy = function(current: number, maxEnergy: number)
			local clampedMax = math.max(1, math.floor(maxEnergy))
			local clampedCurrent = math.clamp(current, 0, clampedMax)
			energyCurrentLabel.Text = tostring(math.floor(clampedCurrent + 0.001))
			energyMaxLabel.Text = `{energyMaxCaption}: {clampedMax}`
			energyFill.Size = UDim2.fromScale(clampedCurrent / clampedMax, 1)
		end,
		setCard = function(index: number, card: CardView?)
			local widgets = cards[index]
			if widgets == nil then
				return
			end

			applyCardView(widgets, card, "")
		end,
		setNextCard = function(card: CardView?)
			applyCardView(nextCard, card, "")
		end,
		setSelectedIndex = function(index: number?)
			selectedIndex = index
			refreshSelection()
		end,
		onCardActivated = function(callback: (number) -> ())
			cardActivated = callback
		end,
		onCardPressed = function(callback: (number, InputObject) -> ())
			cardPressed = callback
		end,
		onCameraResetActivated = function(callback: () -> ())
			cameraResetActivated = callback
		end,
		showMatchResult = function(isVictory: boolean, title: string, confirmText: string)
			resultTitle.Text = title
			resultTitle.TextColor3 = if isVictory then COLOR.ResultWin else COLOR.ResultLose
			confirmButton.Text = confirmText
			resultTitleScale.Scale = 0.2
			resultOverlay.Visible = true
			TweenService:Create(
				resultTitleScale,
				TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ Scale = 1 }
			):Play()
		end,
		onMatchResultConfirm = function(callback: () -> ())
			matchResultConfirm = callback
		end,
		destroy = function()
			screenGui:Destroy()
		end,
	}

	return hud
end

return HudBuilder
