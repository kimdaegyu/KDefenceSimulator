--!strict
--[[
	HudBuilder (Client)
	역할: 랜드스케이프 전투 HUD 를 코드로 생성합니다.
	      레이아웃은 Clash Royale 전투 화면을 참고하되, 모바일·PC 가로 화면에 맞춰
	      Scale + UISizeConstraint 로 4:3 ~ 22:9 비율을 소화합니다.
	      덱 트레이는 하단 중앙에 배경/테두리 없이 올려 전장 시야를 가리지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local UnitPortraitUtil = require(Shared:WaitForChild("Util"):WaitForChild("UnitPortraitUtil"))
local UnitTemplateUtil = require(Shared:WaitForChild("Util"):WaitForChild("UnitTemplateUtil"))

local CARD_SLOT_COUNT = 4
local CARD_ASPECT_RATIO = 1
local ENERGY_SEGMENT_COUNT = 10
local ENERGY_CHARGE_FILL_TRANSPARENCY = 0.52

-- 중앙 상단 / 우상단 패널이 같은 값을 씁니다. 0 = 불투명, 1 = 완전 투명
local PANEL_BACKGROUND_TRANSPARENCY = 0.22

-- 중앙 상단 · 우상단 칩의 화면 상단 여백
local HUD_PAD_TOP = UDim.new(0.01, 2)
-- 우상단 칩·카메라 리셋 버튼의 화면 우측 여백
local HUD_PAD_RIGHT = UDim.new(0.01, 2)

local TOP_CHIP_WIDTH_SCALE = 0.22
local TOP_CHIP_HEIGHT_SCALE = 0.075
local TOP_CHIP_MAX_WIDTH = 420
local TOP_CHIP_MIN_WIDTH = 140
-- 스테이지 이름 + 남은 시간을 한 칩에 넣습니다.
local TIMER_CHIP_WIDTH_SCALE = 0.3

-- 하단 덱 트레이: 카드 슬롯 영역은 기존 화면 비율을 유지합니다.
-- 이전 트레이(0.344 x 0.33, 패딩 좌우 1.8% / 상하 4%, 덱 행 70%, 카드 열 82%, 게이지 행 18%)에서 환산했습니다.
local TRAY_GAP_PX = 5
local DECK_ENERGY_GAP_PX = 5
local CARD_SLOT_GAP_PX = 24
local CARD_AREA_WIDTH_SCALE = 0.344 * (1 - 0.036) * 0.82
local CARD_AREA_HEIGHT_SCALE = 0.33 * (1 - 0.08) * 0.7
local NEXT_COL_WIDTH_SCALE = 0.344 * (1 - 0.036) * 0.16
local ENERGY_ROW_HEIGHT_SCALE = 0.33 * (1 - 0.08) * 0.18 * 1.5
-- 다음 카드 영역은 가로·세로 모두 현재 대비 120%, 게이지 가로는 현재 대비 90%
local NEXT_AREA_SCALE = 0.6 * 1.2
local ENERGY_WIDTH_SCALE = 0.9
-- 게이지는 기존 계산값 대비 넓이 150%, 높이 20%
local ENERGY_WIDTH_MULTIPLIER = 1.5
local ENERGY_HEIGHT_MULTIPLIER = 0.2
local CARD_IDLE_STROKE_TRANSPARENCY = 0.35
local CARD_SELECTED_STROKE_TRANSPARENCY = 0.05
local CARD_SLOT_SIZE_SCALE = 0.64
local NEXT_CAPTION_OVERLAP_PX = 3
local MAX_LABEL_UP_OFFSET_PX = 2
local NEXT_SPACER_EXTRA_PX = 12

local COLOR = ColorConstants.Hud

export type CardView = {
	UnitId: number?,
	Name: string,
	Cost: number,
	Affordable: boolean,
	Level: number,
}

export type CardWidgets = {
	Button: ImageButton,
	Portrait: ImageLabel,
	CostBadge: Frame,
	CostLabel: TextLabel,
	EmptyLabel: TextLabel,
	UnitCard: UnitTemplateUtil.UnitCardRefs?,
}

export type BattleHud = {
	ScreenGui: ScreenGui,
	setCaptions: (nextCaptionText: string, energyMaxText: string) -> (),
	setTimerVisible: (boolean) -> (),
	setBottomUiVisible: (boolean) -> (),
	setTopRightUiVisible: (boolean) -> (),
	setInputEnabled: (boolean) -> (),
	setCameraResetEnabled: (boolean) -> (),
	setStageName: (string) -> (),
	setRemainingSeconds: (number) -> (),
	setEnergy: (current: number, maxEnergy: number) -> (),
	setCard: (index: number, card: CardView?) -> (),
	setNextCard: (card: CardView?) -> (),
	setSelectedIndex: (index: number?) -> (),
	setDeckCardsVisible: (boolean) -> (),
	onCardActivated: ((index: number) -> ()) -> (),
	onCardPressed: ((index: number, input: InputObject) -> ()) -> (),
	onCameraResetActivated: (() -> ()) -> (),
	showKickoffOverlay: () -> (),
	playKickoffCue: (kind: "Ready" | "Go", text: string) -> (),
	hideKickoff: () -> (),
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
	label.TextStrokeColor3 = ColorConstants.Common.Black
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
	applyStroke(chip, ColorConstants.Common.White, 1, 0.82)

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.06, 0)
	padding.PaddingRight = UDim.new(0.06, 0)
	padding.Parent = chip

	return chip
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
	button.ClipsDescendants = false
	button.Parent = parent

	if isPreview then
		button.AnchorPoint = Vector2.new(0.5, 1)
		button.Position = UDim2.new(0.5, 0, 1, 0)
	else
		button.LayoutOrder = 0
	end

	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = CARD_ASPECT_RATIO
	aspect.DominantAxis = Enum.DominantAxis.Height
	aspect.Parent = button

	applyCorner(button, 0.1)
	local selectionStroke = applyStroke(button, COLOR.CardIdleStroke, 2, CARD_IDLE_STROKE_TRANSPARENCY)

	local portrait = Instance.new("ImageLabel")
	portrait.Name = "Portrait"
	portrait.BackgroundColor3 = COLOR.CardEmpty
	portrait.BackgroundTransparency = 0
	portrait.BorderSizePixel = 0
	portrait.Image = ""
	portrait.ScaleType = Enum.ScaleType.Fit
	portrait.Active = false
	portrait.ClipsDescendants = true
	portrait.Size = UDim2.fromScale(1, 1)
	portrait.ZIndex = 1
	portrait.Parent = button
	applyCorner(portrait, 0.08)

	local costBadge = Instance.new("Frame")
	costBadge.Name = "CostBadge"
	costBadge.AnchorPoint = Vector2.new(0.5, 1)
	costBadge.Position = UDim2.fromScale(0.5, 1)
	costBadge.Size = UDim2.fromScale(0.38, 0.26)
	costBadge.BackgroundColor3 = COLOR.Cost
	costBadge.BorderSizePixel = 0
	costBadge.ZIndex = 3
	costBadge.Parent = button

	local costAspect = Instance.new("UIAspectRatioConstraint")
	costAspect.AspectRatio = 1
	costAspect.Parent = costBadge
	applyCorner(costBadge, 1)
	applyStroke(costBadge, ColorConstants.Common.White, 1.4, 0.25)

	local costLabel = createShadowText("Cost", costBadge)
	costLabel.Size = UDim2.fromScale(1, 1)
	costLabel.Text = ""
	costLabel.TextXAlignment = Enum.TextXAlignment.Center
	applyTextSize(costLabel, 10, 22)

	local emptyLabel = createShadowText("Empty", button)
	emptyLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	emptyLabel.Position = UDim2.fromScale(0.5, 0.46)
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
		CostBadge = costBadge,
		CostLabel = costLabel,
		EmptyLabel = emptyLabel,
		UnitCard = nil,
	}
end

local function applyLegacyCardView(widgets: CardWidgets, card: CardView?, emptyText: string)
	local hasUnit = card ~= nil and card.UnitId ~= nil
	widgets.EmptyLabel.Visible = not hasUnit and emptyText ~= ""
	widgets.EmptyLabel.Text = if hasUnit then "" else emptyText
	widgets.CostBadge.Visible = hasUnit
	widgets.Portrait.Visible = true
	widgets.Button.BackgroundTransparency = 0.05
	widgets.Button.AutoButtonColor = widgets.Button.Name ~= "NextCard"
	local selectionStroke = widgets.Button:FindFirstChild("SelectionStroke")
	if selectionStroke ~= nil and selectionStroke:IsA("UIStroke") then
		selectionStroke.Enabled = true
	end

	if not hasUnit or card == nil then
		UnitPortraitUtil.clear(widgets.Portrait)
		widgets.Portrait.BackgroundColor3 = COLOR.CardEmpty
		widgets.Portrait.BackgroundTransparency = 0
		widgets.Portrait.ImageTransparency = 1
		widgets.Button.BackgroundColor3 = COLOR.CardEmpty
		widgets.CostLabel.Text = ""
		return
	end

	local applied = UnitPortraitUtil.apply(widgets.Portrait, card.UnitId)
	widgets.Portrait.BackgroundColor3 = COLOR.CardEmpty
	widgets.Portrait.BackgroundTransparency = if applied then 1 else 0
	widgets.Portrait.ImageTransparency = if card.Affordable then 0 else 0.28
	widgets.Button.BackgroundColor3 = COLOR.Card
	widgets.CostLabel.Text = tostring(card.Cost)
	widgets.CostBadge.BackgroundColor3 = if card.Affordable then COLOR.Cost else COLOR.CostLocked
end

local function applyCardView(widgets: CardWidgets, card: CardView?, emptyText: string, unitTemplate: Frame?)
	local existingCard = widgets.UnitCard
	if existingCard ~= nil and card ~= nil and card.UnitId ~= nil and existingCard.UnitId == card.UnitId then
		UnitTemplateUtil.applyAffordable(existingCard, card.Affordable)
		return
	end

	UnitTemplateUtil.clearSlot(widgets.Button)
	widgets.UnitCard = nil

	if unitTemplate == nil then
		applyLegacyCardView(widgets, card, emptyText)
		return
	end

	widgets.EmptyLabel.Visible = false
	widgets.CostBadge.Visible = false
	widgets.Portrait.Visible = false
	widgets.Button.BackgroundTransparency = 1
	widgets.Button.ImageTransparency = 1
	widgets.Button.AutoButtonColor = false
	local selectionStroke = widgets.Button:FindFirstChild("SelectionStroke")
	if selectionStroke ~= nil and selectionStroke:IsA("UIStroke") then
		selectionStroke.Enabled = false
	end

	local hasUnit = card ~= nil and card.UnitId ~= nil
	if not hasUnit or card == nil or card.UnitId == nil then
		return
	end

	local rowRefs = UnitTemplateUtil.createCard(widgets.Button, unitTemplate, card.UnitId, card.Level, {
		FillParent = true,
		Active = false,
		ShowLevel = false,
	})
	if rowRefs == nil then
		applyLegacyCardView(widgets, card, emptyText)
		return
	end

	UnitTemplateUtil.applyAffordable(rowRefs, card.Affordable)
	widgets.UnitCard = rowRefs
end

local function createEnergyCurrentColumn(parent: Instance): (Frame, TextLabel)
	local column = Instance.new("Frame")
	column.Name = "EnergyValues"
	column.BackgroundTransparency = 1
	column.ClipsDescendants = false
	column.LayoutOrder = 1
	column.Parent = parent

	local currentLabel = createShadowText("Current", column)
	currentLabel.AnchorPoint = Vector2.new(0, 1)
	currentLabel.Position = UDim2.new(0, 4, 1, 0)
	currentLabel.Size = UDim2.new(1, -8, 0.58, 0)
	currentLabel.Font = Enum.Font.GothamBold
	currentLabel.Text = "0"
	currentLabel.TextColor3 = COLOR.Text
	currentLabel.TextStrokeColor3 = ColorConstants.Common.Black
	currentLabel.TextStrokeTransparency = 0.15
	currentLabel.TextXAlignment = Enum.TextXAlignment.Left
	currentLabel.TextYAlignment = Enum.TextYAlignment.Bottom
	applyTextSize(currentLabel, 24, 48)

	return column, currentLabel
end

local function createEnergyBar(parent: Instance): (Frame, Frame, Frame, Frame, TextLabel)
	local section = Instance.new("Frame")
	section.Name = "EnergySection"
	section.BackgroundTransparency = 1
	section.ClipsDescendants = false
	section.LayoutOrder = 2
	section.Parent = parent

	local row = Instance.new("Frame")
	row.Name = "EnergyRow"
	row.BackgroundTransparency = 1
	row.ClipsDescendants = false
	row.Size = UDim2.fromScale(1, 1)
	row.Parent = section

	-- CanvasGroup + UICorner 가 자식 Fill 을 캡슐 형태로 잘라, 사각형 Fill 이
	-- 트랙의 둥근 양 끝을 덮지 않게 합니다. 외곽선은 그 위에 따로 올립니다.
	local track = Instance.new("CanvasGroup")
	track.Name = "Track"
	track.BackgroundColor3 = COLOR.EnergyEmpty
	track.BorderSizePixel = 0
	track.Size = UDim2.fromScale(1, 1)
	track.ZIndex = 1
	track.Parent = row
	applyCorner(track, 0.5)

	local chargeFill = Instance.new("Frame")
	chargeFill.Name = "ChargeFill"
	chargeFill.BackgroundColor3 = COLOR.EnergyFill
	chargeFill.BackgroundTransparency = ENERGY_CHARGE_FILL_TRANSPARENCY
	chargeFill.BorderSizePixel = 0
	chargeFill.Size = UDim2.fromScale(0, 1)
	chargeFill.ZIndex = 1
	chargeFill.Parent = track
	applyCorner(chargeFill, 0.5)

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = COLOR.EnergyFill
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(0, 1)
	fill.ZIndex = 2
	fill.Parent = track
	applyCorner(fill, 0.5)

	local ticks = Instance.new("Frame")
	ticks.Name = "Ticks"
	ticks.BackgroundTransparency = 1
	ticks.Size = UDim2.fromScale(1, 1)
	ticks.ZIndex = 3
	ticks.Parent = track

	for index = 1, ENERGY_SEGMENT_COUNT - 1 do
		local tick = Instance.new("Frame")
		tick.Name = `Tick_{index}`
		tick.AnchorPoint = Vector2.new(0.5, 0.5)
		tick.Position = UDim2.fromScale(index / ENERGY_SEGMENT_COUNT, 0.5)
		tick.Size = UDim2.new(0, 1, 0.7, 0)
		tick.BackgroundColor3 = COLOR.TopChip
		tick.BackgroundTransparency = 0.35
		tick.BorderSizePixel = 0
		tick.ZIndex = 3
		tick.Parent = ticks
	end

	local outline = Instance.new("Frame")
	outline.Name = "Outline"
	outline.BackgroundTransparency = 1
	outline.Size = UDim2.fromScale(1, 1)
	outline.ZIndex = 3
	outline.Parent = row
	applyCorner(outline, 0.5)
	applyStroke(outline, ColorConstants.Common.White, 1, 0.75)

	local overlay = Instance.new("Frame")
	overlay.Name = "LabelOverlay"
	overlay.BackgroundTransparency = 1
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.ZIndex = 5
	overlay.Parent = row

	local overlayPadding = Instance.new("UIPadding")
	overlayPadding.PaddingLeft = UDim.new(0, 8)
	overlayPadding.Parent = overlay

	local maxLabel = createShadowText("Max", overlay)
	maxLabel.AnchorPoint = Vector2.new(0, 0.5)
	maxLabel.Position = UDim2.new(0, 0, 0.5, -MAX_LABEL_UP_OFFSET_PX)
	maxLabel.Size = UDim2.fromOffset(0, 0)
	maxLabel.AutomaticSize = Enum.AutomaticSize.XY
	maxLabel.Font = Enum.Font.GothamBold
	maxLabel.Text = ""
	maxLabel.TextColor3 = COLOR.EnergyFill
	maxLabel.TextStrokeColor3 = ColorConstants.Common.Black
	maxLabel.TextStrokeTransparency = 0
	maxLabel.TextXAlignment = Enum.TextXAlignment.Left
	maxLabel.TextYAlignment = Enum.TextYAlignment.Center
	applyTextSize(maxLabel, 10, 18)

	return section, row, fill, chargeFill, maxLabel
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
	local unitTemplate = UnitTemplateUtil.waitForTemplate(5)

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

	local timerText = createShadowText("TimerText", timerLabels)
	timerText.Size = UDim2.fromScale(1, 1)
	timerText.Text = ""
	timerText.TextXAlignment = Enum.TextXAlignment.Center
	timerText.TextWrapped = false
	timerText.RichText = false
	timerText.TextTruncate = Enum.TextTruncate.AtEnd
	applyHeightLockedTextSize(timerText, 12, 22, 0.45)

	local timerStageTitle = ""
	local timerRemainingText = ""

	local function refreshTimerText()
		if timerRemainingText == "" then
			timerText.Text = timerStageTitle
			return
		end

		if timerStageTitle == "" then
			timerText.Text = timerRemainingText
			return
		end

		timerText.Text = `{timerStageTitle} {timerRemainingText}`
	end

	local tray = Instance.new("Frame")
	tray.Name = "DeckTray"
	tray.AnchorPoint = Vector2.new(0.5, 1)
	tray.Position = UDim2.fromScale(0.5, 1)
	tray.BackgroundTransparency = 1
	tray.BorderSizePixel = 0
	tray.ClipsDescendants = false
	tray.Parent = root

	local trayLayout = Instance.new("UIListLayout")
	trayLayout.FillDirection = Enum.FillDirection.Vertical
	trayLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	trayLayout.SortOrder = Enum.SortOrder.LayoutOrder
	trayLayout.Padding = UDim.new(0, DECK_ENERGY_GAP_PX)
	trayLayout.Parent = tray

	local deckRow = Instance.new("Frame")
	deckRow.Name = "DeckRow"
	deckRow.BackgroundTransparency = 1
	deckRow.LayoutOrder = 1
	deckRow.Parent = tray

	local deckLayout = Instance.new("UIListLayout")
	deckLayout.FillDirection = Enum.FillDirection.Horizontal
	deckLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	deckLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	deckLayout.SortOrder = Enum.SortOrder.LayoutOrder
	deckLayout.Padding = UDim.new(0, TRAY_GAP_PX)
	deckLayout.Parent = deckRow

	local energyValues, energyCurrentLabel = createEnergyCurrentColumn(deckRow)

	local nextSpacer = Instance.new("Frame")
	nextSpacer.Name = "NextSpacer"
	nextSpacer.BackgroundTransparency = 1
	nextSpacer.ClipsDescendants = false
	nextSpacer.LayoutOrder = 2
	nextSpacer.Parent = deckRow

	local nextCard = createCard("NextCard", nextSpacer, true)
	nextCard.Button.Active = false

	local nextCaption = createShadowText("NextCaption", nextCard.Button)
	nextCaption.AnchorPoint = Vector2.new(0.5, 1)
	nextCaption.Position = UDim2.new(0.5, 0, 0, NEXT_CAPTION_OVERLAP_PX)
	nextCaption.AutomaticSize = Enum.AutomaticSize.XY
	nextCaption.Size = UDim2.fromOffset(0, 0)
	nextCaption.Text = ""
	nextCaption.TextColor3 = COLOR.TextMuted
	nextCaption.TextXAlignment = Enum.TextXAlignment.Center
	nextCaption.ZIndex = 5
	applyTextSize(nextCaption, 8, 14)

	local cardsColumn = Instance.new("Frame")
	cardsColumn.Name = "CardsColumn"
	cardsColumn.BackgroundTransparency = 1
	cardsColumn.LayoutOrder = 3
	cardsColumn.Parent = deckRow

	local cardsLayout = Instance.new("UIListLayout")
	cardsLayout.FillDirection = Enum.FillDirection.Horizontal
	cardsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	cardsLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	cardsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	cardsLayout.Padding = UDim.new(0, CARD_SLOT_GAP_PX)
	cardsLayout.Parent = cardsColumn

	local cards: { CardWidgets } = {}
	for index = 1, CARD_SLOT_COUNT do
		local card = createCard(`Card_{index}`, cardsColumn, false)
		card.Button.LayoutOrder = index
		table.insert(cards, card)
	end

	local energySection, energyRow, energyFill, energyChargeFill, energyMaxLabel = createEnergyBar(tray)
	local energyMaxCaption = ""
	local displayedMaxEnergy = ENERGY_SEGMENT_COUNT
	local displayedOwnedEnergy = 0
	local cameraResetButton = createCameraResetButton(root)

	local kickoffOverlay = Instance.new("Frame")
	kickoffOverlay.Name = "KickoffOverlay"
	kickoffOverlay.BackgroundColor3 = COLOR.KickoffOverlay
	kickoffOverlay.BackgroundTransparency = 1
	kickoffOverlay.BorderSizePixel = 0
	kickoffOverlay.Size = UDim2.fromScale(1, 1)
	kickoffOverlay.Visible = false
	kickoffOverlay.ZIndex = 40
	kickoffOverlay.Active = true
	kickoffOverlay.Parent = screenGui

	local kickoffLabel = Instance.new("TextLabel")
	kickoffLabel.Name = "Cue"
	kickoffLabel.BackgroundTransparency = 1
	kickoffLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	kickoffLabel.Position = UDim2.fromScale(0.5, 0.46)
	kickoffLabel.Size = UDim2.fromScale(0.92, 0.28)
	kickoffLabel.Font = Enum.Font.GothamBlack
	kickoffLabel.Text = ""
	kickoffLabel.TextColor3 = COLOR.KickoffReady
	kickoffLabel.TextTransparency = 1
	kickoffLabel.TextStrokeColor3 = COLOR.KickoffReadyTextStroke
	kickoffLabel.TextStrokeTransparency = 1
	kickoffLabel.TextScaled = true
	kickoffLabel.Rotation = 0
	kickoffLabel.ZIndex = 41
	kickoffLabel.Visible = false
	kickoffLabel.Parent = kickoffOverlay

	local kickoffTextSize = Instance.new("UITextSizeConstraint")
	kickoffTextSize.MinTextSize = 42
	kickoffTextSize.MaxTextSize = 128
	kickoffTextSize.Parent = kickoffLabel

	local kickoffStroke = Instance.new("UIStroke")
	kickoffStroke.Name = "PunchStroke"
	kickoffStroke.Color = ColorConstants.Common.White
	kickoffStroke.Thickness = 0
	kickoffStroke.Transparency = 1
	kickoffStroke.Parent = kickoffLabel

	local kickoffScale = Instance.new("UIScale")
	kickoffScale.Scale = 0.2
	kickoffScale.Parent = kickoffLabel

	local kickoffToken = 0
	local KICKOFF_OVERLAY_TRANSPARENCY = 0.42

	local function tween(instance: Instance, info: TweenInfo, properties: { [string]: any }): Tween
		local created = TweenService:Create(instance, info, properties)
		created:Play()
		return created
	end

	local function waitIfCurrent(token: number, seconds: number): boolean
		local deadline = os.clock() + seconds
		while os.clock() < deadline do
			if kickoffToken ~= token then
				return false
			end
			task.wait()
		end
		return kickoffToken == token
	end

	local function pulseKickoff(token: number, peakScale: number, period: number)
		task.spawn(function()
			while kickoffToken == token and kickoffLabel.Visible do
				tween(
					kickoffScale,
					TweenInfo.new(period, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
					{ Scale = peakScale }
				)
				if not waitIfCurrent(token, period) then
					return
				end
				tween(
					kickoffScale,
					TweenInfo.new(period, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
					{ Scale = 1 }
				)
				if not waitIfCurrent(token, period) then
					return
				end
			end
		end)
	end

	local function showKickoffOverlay()
		kickoffOverlay.Visible = true
		kickoffOverlay.Active = true
		tween(
			kickoffOverlay,
			TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ BackgroundTransparency = KICKOFF_OVERLAY_TRANSPARENCY }
		)
	end

	local function playKickoffCue(kind: "Ready" | "Go", text: string)
		kickoffToken += 1
		local token = kickoffToken
		showKickoffOverlay()

		local isGo = kind == "Go"
		kickoffLabel.Text = text
		kickoffLabel.Font = if isGo then Enum.Font.FredokaOne else Enum.Font.GothamBlack
		kickoffLabel.TextColor3 = if isGo then COLOR.KickoffGo else COLOR.KickoffReady
		kickoffLabel.TextStrokeColor3 = if isGo then COLOR.KickoffGoTextStroke else COLOR.KickoffReadyLabelStroke
		kickoffStroke.Color = if isGo then COLOR.KickoffGoStroke else COLOR.KickoffReadyStroke
		kickoffLabel.Visible = true
		kickoffLabel.TextTransparency = 1
		kickoffLabel.TextStrokeTransparency = 1
		kickoffStroke.Transparency = 1
		kickoffStroke.Thickness = if isGo then 10 else 6
		kickoffScale.Scale = if isGo then 4.6 else 3.2
		kickoffLabel.Rotation = if isGo then 18 else -16
		kickoffLabel.Position = UDim2.fromScale(0.5, if isGo then 0.5 else 0.46)

		task.spawn(function()
			tween(
				kickoffLabel,
				TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ TextTransparency = 0, TextStrokeTransparency = 0.28, Rotation = if isGo then -8 else 8 }
			)
			tween(
				kickoffStroke,
				TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Transparency = 0.15 }
			)
			tween(
				kickoffScale,
				TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ Scale = if isGo then 0.82 else 0.9 }
			)
			if not waitIfCurrent(token, 0.22) then
				return
			end

			tween(
				kickoffScale,
				TweenInfo.new(0.16, Enum.EasingStyle.Bounce, Enum.EasingDirection.Out),
				{ Scale = if isGo then 1.18 else 1.08 }
			)
			tween(
				kickoffLabel,
				TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Rotation = if isGo then 4 else -3 }
			)
			if not waitIfCurrent(token, 0.16) then
				return
			end

			tween(
				kickoffScale,
				TweenInfo.new(0.18, Enum.EasingStyle.Elastic, Enum.EasingDirection.Out),
				{ Scale = 1 }
			)
			tween(
				kickoffLabel,
				TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Rotation = 0 }
			)
			if not waitIfCurrent(token, 0.18) then
				return
			end

			pulseKickoff(token, if isGo then 1.12 else 1.06, if isGo then 0.18 else 0.32)
		end)
	end

	local function hideKickoff()
		kickoffToken += 1
		local token = kickoffToken
		task.spawn(function()
			tween(
				kickoffLabel,
				TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.In),
				{ TextTransparency = 1, TextStrokeTransparency = 1, Rotation = 8 }
			)
			tween(
				kickoffScale,
				TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ Scale = 1.7 }
			)
			tween(
				kickoffStroke,
				TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ Transparency = 1 }
			)
			tween(
				kickoffOverlay,
				TweenInfo.new(0.32, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ BackgroundTransparency = 1 }
			)
			if not waitIfCurrent(token, 0.32) then
				return
			end
			if kickoffToken ~= token then
				return
			end
			kickoffLabel.Visible = false
			kickoffLabel.Text = ""
			kickoffOverlay.Visible = false
			kickoffOverlay.Active = false
		end)
	end

	local function getViewportSize(): Vector2
		local camera = workspace.CurrentCamera
		if camera ~= nil and camera.ViewportSize.X > 0 and camera.ViewportSize.Y > 0 then
			return camera.ViewportSize
		end

		return Vector2.new(1280, 720)
	end

	-- 카드·Next 는 정사각형(기준 대비 64%)이며, 슬롯 하단과 에너지 게이지 사이는 5px 입니다.
	local function layoutTray()
		local viewport = getViewportSize()
		local cardsHeight = CARD_AREA_HEIGHT_SCALE * viewport.Y
		local cardSize = math.floor(cardsHeight * CARD_SLOT_SIZE_SCALE)
		local cardsWidth = cardSize * CARD_SLOT_COUNT + CARD_SLOT_GAP_PX * (CARD_SLOT_COUNT - 1)
		local nextSize = math.floor(cardsHeight * NEXT_AREA_SCALE * CARD_SLOT_SIZE_SCALE)
		local spacerWidth = nextSize + NEXT_SPACER_EXTRA_PX
		local deckRowHeight = cardSize
		local previousCardsWidth = CARD_AREA_WIDTH_SCALE * viewport.X
		local previousNextWidth = NEXT_COL_WIDTH_SCALE * viewport.X
		local previousContentWidth = previousNextWidth + TRAY_GAP_PX + previousCardsWidth
		local previousDeckWidth = previousNextWidth * NEXT_AREA_SCALE + TRAY_GAP_PX + previousCardsWidth
		local previousEnergyWidth = math.min(previousContentWidth * ENERGY_WIDTH_SCALE, previousDeckWidth)
		local energyWidth = previousEnergyWidth * ENERGY_WIDTH_MULTIPLIER
		local energyHeight = ENERGY_ROW_HEIGHT_SCALE * viewport.Y * ENERGY_HEIGHT_MULTIPLIER
		local cardRowWidth = spacerWidth + TRAY_GAP_PX + cardsWidth
		local energyLabelWidth = math.max(energyWidth - cardRowWidth - TRAY_GAP_PX, 56)
		local deckWidth = energyLabelWidth + TRAY_GAP_PX + cardRowWidth
		local trayWidth = math.max(deckWidth, energyWidth)
		local leftPad = safePadding.PaddingLeft.Scale * viewport.X + safePadding.PaddingLeft.Offset

		nextCard.Button.Size = UDim2.fromOffset(nextSize, nextSize)
		for _, card in cards do
			card.Button.Size = UDim2.fromOffset(cardSize, cardSize)
		end

		energyValues.Size = UDim2.fromOffset(energyLabelWidth, deckRowHeight)
		nextSpacer.Size = UDim2.fromOffset(spacerWidth, deckRowHeight)
		cardsColumn.Size = UDim2.fromOffset(cardsWidth, deckRowHeight)
		deckRow.Size = UDim2.fromOffset(deckWidth, deckRowHeight)
		energyRow.Size = UDim2.fromOffset(energyWidth, energyHeight)
		energySection.Size = UDim2.fromOffset(energyWidth, energyHeight)
		tray.Size = UDim2.fromOffset(trayWidth, deckRowHeight + DECK_ENERGY_GAP_PX + energyHeight)
		tray.Position = UDim2.new(0.5, -math.floor(leftPad * 0.5 + 0.5), 1, 0)

		local buttonSize = math.floor(math.clamp(ENERGY_ROW_HEIGHT_SCALE * viewport.Y + 22, 52, 72) * 0.6)
		cameraResetButton.Size = UDim2.fromOffset(buttonSize, buttonSize)
		cameraResetButton.Position = UDim2.new(1 - HUD_PAD_RIGHT.Scale, -HUD_PAD_RIGHT.Offset, 1, 0)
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
	local bottomUiVisible = true
	local topRightUiVisible = true
	local inputEnabled = true
	local cameraResetEnabled = true
	local timerVisibleByMatch = false

	local function refreshEnergyFill()
		local maxEnergy = math.max(1, displayedMaxEnergy)
		local ownedRatio = math.clamp(math.floor(displayedOwnedEnergy + 0.001) / maxEnergy, 0, 1)
		local predicted = UnitTemplateUtil.getPredictedEnergy()
		local chargeRatio = math.clamp(predicted / maxEnergy, 0, 1)
		energyFill.Size = UDim2.fromScale(ownedRatio, 1)
		energyChargeFill.Size = UDim2.fromScale(chargeRatio, 1)
	end

	local energyFillHeartbeat = RunService.Heartbeat:Connect(refreshEnergyFill)

	local function refreshTopRightUiVisibility()
		timerChip.Visible = topRightUiVisible and timerVisibleByMatch
	end

	local function refreshBottomUiVisibility()
		tray.Visible = bottomUiVisible
		cameraResetButton.Visible = bottomUiVisible
	end

	local function refreshCameraResetAppearance()
		local isEnabled = inputEnabled and cameraResetEnabled
		cameraResetButton.Active = isEnabled
		cameraResetButton.AutoButtonColor = isEnabled
		cameraResetButton.BackgroundTransparency = if isEnabled then PANEL_BACKGROUND_TRANSPARENCY else 0.62
		local iconTransparency = if isEnabled then 0 else 0.45
		local cameraIcon = cameraResetButton:FindFirstChild("CameraIcon")
		if cameraIcon == nil then
			return
		end
		for _, descendant in cameraIcon:GetDescendants() do
			if descendant:IsA("GuiObject") then
				if descendant.Name == "Lens" then
					descendant.BackgroundTransparency = if isEnabled then 0 else 0.45
				else
					descendant.BackgroundTransparency = iconTransparency
				end
			end
		end
	end

	local function refreshInputEnabled()
		for _, card in cards do
			card.Button.Active = inputEnabled
		end
		refreshCameraResetAppearance()
	end

	local function refreshSelection()
		for index, card in cards do
			if card.UnitCard ~= nil then
				UnitTemplateUtil.applySelection(card.UnitCard, selectedIndex == index)
			end

			local stroke = card.Button:FindFirstChild("SelectionStroke")
			if stroke ~= nil and stroke:IsA("UIStroke") then
				if card.UnitCard ~= nil then
					stroke.Enabled = false
					continue
				end

				local isSelected = selectedIndex == index
				stroke.Enabled = true
				stroke.Color = if isSelected then COLOR.CardSelected else COLOR.CardIdleStroke
				stroke.Thickness = if isSelected then 2.5 else 2
				stroke.Transparency = if isSelected then CARD_SELECTED_STROKE_TRANSPARENCY else CARD_IDLE_STROKE_TRANSPARENCY
			end
		end
	end

	for index, card in cards do
		card.Button.InputBegan:Connect(function(input: InputObject)
			if not inputEnabled then
				return
			end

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
			if not inputEnabled then
				return
			end

			local callback = cardActivated
			if callback ~= nil then
				callback(index)
			end
		end)
	end

	cameraResetButton.Activated:Connect(function()
		if not inputEnabled or not cameraResetEnabled then
			return
		end

		local callback = cameraResetActivated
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
			timerVisibleByMatch = isVisible
			refreshTopRightUiVisibility()
		end,
		setBottomUiVisible = function(isVisible: boolean)
			bottomUiVisible = isVisible
			refreshBottomUiVisibility()
		end,
		setTopRightUiVisible = function(isVisible: boolean)
			topRightUiVisible = isVisible
			refreshTopRightUiVisibility()
		end,
		setInputEnabled = function(isEnabled: boolean)
			inputEnabled = isEnabled
			refreshInputEnabled()
		end,
		setCameraResetEnabled = function(isEnabled: boolean)
			cameraResetEnabled = isEnabled
			refreshCameraResetAppearance()
		end,
		setStageName = function(name: string)
			timerStageTitle = string.gsub(name, "[\r\n]+", " ")
			refreshTimerText()
		end,
		setRemainingSeconds = function(seconds: number)
			local remaining = math.max(0, math.floor(seconds + 0.5))
			local minutes = math.floor(remaining / 60)
			local secs = remaining % 60
			timerRemainingText = string.format("%02d:%02d", minutes, secs)
			refreshTimerText()
		end,
		setEnergy = function(current: number, maxEnergy: number)
			local clampedMax = math.max(1, math.floor(maxEnergy))
			local clampedCurrent = math.clamp(current, 0, clampedMax)
			displayedMaxEnergy = clampedMax
			displayedOwnedEnergy = clampedCurrent
			energyCurrentLabel.Text = tostring(math.floor(clampedCurrent + 0.001))
			energyMaxLabel.Text = `{energyMaxCaption}: {clampedMax}`
			refreshEnergyFill()
		end,
		setCard = function(index: number, card: CardView?)
			local widgets = cards[index]
			if widgets == nil then
				return
			end

			applyCardView(widgets, card, "", unitTemplate)
			refreshSelection()
		end,
		setNextCard = function(card: CardView?)
			applyCardView(nextCard, card, "", unitTemplate)
		end,
		setSelectedIndex = function(index: number?)
			selectedIndex = index
			refreshSelection()
		end,
		setDeckCardsVisible = function(isVisible: boolean)
			nextSpacer.Visible = isVisible
			cardsColumn.Visible = isVisible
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
		showKickoffOverlay = showKickoffOverlay,
		playKickoffCue = playKickoffCue,
		hideKickoff = hideKickoff,
		destroy = function()
			kickoffToken += 1
			energyFillHeartbeat:Disconnect()
			screenGui:Destroy()
		end,
	}

	return hud
end

return HudBuilder
