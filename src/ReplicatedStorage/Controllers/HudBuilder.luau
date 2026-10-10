--!strict
--[[
	HudBuilder (Client)
	역할: 랜드스케이프 전투 HUD 를 코드로 생성합니다.
	      하단 덱 트레이의 픽셀 규격은 1920x1080(window) 화면을 기준으로 하고,
	      다른 해상도에서는 그 비율을 유지한 채 맞춥니다.
	      덱 트레이는 하단 중앙에 배경/테두리 없이 올려 전장 시야를 가리지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local DesignViewport = require(Shared:WaitForChild("Util"):WaitForChild("DesignViewport"))
local UnitIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("UnitIconUtil"))
local UnitTemplateUtil = require(Shared:WaitForChild("Util"):WaitForChild("UnitTemplateUtil"))
local SummonFeedbackData = require(Shared:WaitForChild("Data"):WaitForChild("SummonFeedbackData"))

local CARD_SLOT_COUNT = 4
local CARD_ASPECT_RATIO = 1
local ENERGY_SEGMENT_COUNT = 10
local ENERGY_CHARGE_FILL_TRANSPARENCY = 0.52

-- 상단 스테이지 정보. 높이는 화면 비율, 너무 크거나 작아지지 않게 최소·최대만 제한합니다.
local STAGE_INFO_HEIGHT_SCALE = 0.046
-- 화면 맨 위(Y=0)에서 얼마나 떨어질지. 0.04는 화면 높이의 4%입니다.
local STAGE_INFO_TOP_SCALE = 0.04
local STAGE_INFO_MIN_HEIGHT = 30
local STAGE_INFO_MAX_HEIGHT = 48
local STAGE_INFO_MAX_WIDTH_SCALE = 0.92
local STAGE_INFO_BACKGROUND_TRANSPARENCY = 0.68
local STAGE_INFO_TEXT_MIN = 12
local STAGE_INFO_TEXT_MAX = 22
local STAGE_INFO_TEXT_HEIGHT_RATIO = 0.52
-- MM:SS 는 글자 수가 같아서, 숫자 폭만큼 고정해 매초 가로로 흔들리지 않게 합니다.
local STAGE_TIME_WIDTH_EM = 3.2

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
local ENERGY_UPGRADE_SIZE_SCALE = 0.8
local NEXT_CAPTION_TEXT_MAX = 14
local NEXT_CAPTION_TEXT_SCALE = 2.7
local ENERGY_CURRENT_TEXT_SIZE = 48
local ENERGY_CURRENT_TEXT_SCALE = 1.44
local ENERGY_MAX_TEXT_MIN = 10
local ENERGY_MAX_TEXT_MAX = 18
local ENERGY_MAX_TEXT_SCALE = 2
local MAX_LABEL_UP_OFFSET_PX = 2
local NEXT_SPACER_EXTRA_PX = 12
local ENERGY_LABEL_MIN_WIDTH = 56
local ENERGY_CURRENT_INSET_PX = 4
local ENERGY_OVERLAY_PAD_PX = 8
local COST_STROKE_THICKNESS = 1.4
local ENERGY_OUTLINE_THICKNESS = 1
local ROOT_PAD_LEFT = UDim.new(0.02, 10)
local ROOT_PAD_BOTTOM = UDim.new(0.015, 8)

type DesignTrayLayout = {
	cardSize: number,
	nextSize: number,
	energyWidth: number,
	energyHeight: number,
	energyLabelWidth: number,
	leftPad: number,
	bottomPad: number,
}

local function computeDesignTrayLayout(): DesignTrayLayout
	local viewport = DesignViewport.Size
	local cardsHeight = CARD_AREA_HEIGHT_SCALE * viewport.Y
	local cardSize = math.floor(cardsHeight * CARD_SLOT_SIZE_SCALE)
	local cardsWidth = cardSize * CARD_SLOT_COUNT + CARD_SLOT_GAP_PX * (CARD_SLOT_COUNT - 1)
	local nextSize = math.floor(cardsHeight * NEXT_AREA_SCALE * CARD_SLOT_SIZE_SCALE)
	local spacerWidth = nextSize + NEXT_SPACER_EXTRA_PX
	local previousCardsWidth = CARD_AREA_WIDTH_SCALE * viewport.X
	local previousNextWidth = NEXT_COL_WIDTH_SCALE * viewport.X
	local previousContentWidth = previousNextWidth + TRAY_GAP_PX + previousCardsWidth
	local previousDeckWidth = previousNextWidth * NEXT_AREA_SCALE + TRAY_GAP_PX + previousCardsWidth
	local previousEnergyWidth = math.min(previousContentWidth * ENERGY_WIDTH_SCALE, previousDeckWidth)
	local energyWidth = previousEnergyWidth * ENERGY_WIDTH_MULTIPLIER
	local energyHeight = ENERGY_ROW_HEIGHT_SCALE * viewport.Y * ENERGY_HEIGHT_MULTIPLIER
	local cardRowWidth = spacerWidth + TRAY_GAP_PX + cardsWidth
	local energyLabelWidth = math.max(energyWidth - cardRowWidth - TRAY_GAP_PX, ENERGY_LABEL_MIN_WIDTH)

	return {
		cardSize = cardSize,
		nextSize = nextSize,
		energyWidth = energyWidth,
		energyHeight = energyHeight,
		energyLabelWidth = energyLabelWidth,
		leftPad = ROOT_PAD_LEFT.Scale * viewport.X + ROOT_PAD_LEFT.Offset,
		bottomPad = ROOT_PAD_BOTTOM.Scale * viewport.Y + ROOT_PAD_BOTTOM.Offset,
	}
end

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
	setStageName: (string) -> (),
	setRemainingSeconds: (number) -> (),
	setEnergy: (current: number, maxEnergy: number) -> (),
	setCard: (index: number, card: CardView?) -> (),
	setNextCard: (card: CardView?) -> (),
	setSelectedIndex: (index: number?) -> (),
	setDeckCardsVisible: (boolean) -> (),
	onCardActivated: ((index: number) -> ()) -> (),
	onCardPressed: ((index: number, input: InputObject) -> ()) -> (),
	setEnergyUpgrade: (cost: number, affordable: boolean) -> (),
	hideEnergyUpgrade: () -> (),
	dismissEnergyUpgrade: () -> (),
	pulseEnergy: () -> (),
	pulseEnergyLabel: () -> (),
	pulseSummonCard: (index: number) -> (),
	pulseUpgradeButton: () -> (),
	setSlotSummonable: (index: number, summonable: boolean) -> (),
	playSummonMove: (unitId: number, level: number, slotIndex: number, duration: number, onComplete: () -> ()) -> (),
	cancelSummonMoves: () -> (),
	onEnergyUpgradeActivated: (callback: () -> ()) -> (),
	showKickoffOverlay: () -> (),
	playKickoffCue: (kind: "Ready" | "Go", text: string) -> (),
	hideKickoff: () -> (),
	dismissKickoffUpward: (onComplete: () -> ()) -> (),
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
		UnitIconUtil.clear(widgets.Portrait)
		widgets.Portrait.BackgroundColor3 = COLOR.CardEmpty
		widgets.Portrait.BackgroundTransparency = 0
		widgets.Portrait.ImageTransparency = 1
		widgets.Button.BackgroundColor3 = COLOR.CardEmpty
		widgets.CostLabel.Text = ""
		return
	end

	local applied = UnitIconUtil.apply(widgets.Portrait, card.UnitId)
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
	currentLabel.TextScaled = false
	currentLabel.TextSize = ENERGY_CURRENT_TEXT_SIZE * ENERGY_CURRENT_TEXT_SCALE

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
	applyTextSize(maxLabel, ENERGY_MAX_TEXT_MIN * ENERGY_MAX_TEXT_SCALE, ENERGY_MAX_TEXT_MAX * ENERGY_MAX_TEXT_SCALE)

	return section, row, fill, chargeFill, maxLabel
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

	local moveLayer = Instance.new("Frame")
	moveLayer.Name = "SummonMoveLayer"
	moveLayer.BackgroundTransparency = 1
	moveLayer.BorderSizePixel = 0
	moveLayer.Size = UDim2.fromScale(1, 1)
	moveLayer.ClipsDescendants = false
	moveLayer.ZIndex = 35
	moveLayer.Active = false
	moveLayer.Parent = screenGui

	local safePadding = Instance.new("UIPadding")
	safePadding.PaddingBottom = ROOT_PAD_BOTTOM
	safePadding.PaddingLeft = ROOT_PAD_LEFT
	safePadding.Parent = root

	-- Root 의 좌측 패딩에 끌려가지 않도록, 화면 전체 기준인 ScreenGui 에 둡니다.
	local stageInfo = Instance.new("Frame")
	stageInfo.Name = "TopStageInfoFrame"
	stageInfo.AnchorPoint = Vector2.new(0.5, 0)
	stageInfo.Position = UDim2.fromScale(0.5, STAGE_INFO_TOP_SCALE)
	stageInfo.Size = UDim2.fromScale(0, STAGE_INFO_HEIGHT_SCALE)
	stageInfo.AutomaticSize = Enum.AutomaticSize.X
	stageInfo.BackgroundColor3 = COLOR.TopChip
	stageInfo.BackgroundTransparency = STAGE_INFO_BACKGROUND_TRANSPARENCY
	stageInfo.BorderSizePixel = 0
	stageInfo.Active = false
	stageInfo.ClipsDescendants = false
	stageInfo.Visible = false
	stageInfo.ZIndex = 4
	stageInfo.Parent = screenGui
	applyCorner(stageInfo, 0.4)

	local stageInfoConstraint = Instance.new("UISizeConstraint")
	stageInfoConstraint.MinSize = Vector2.new(0, STAGE_INFO_MIN_HEIGHT)
	stageInfoConstraint.MaxSize = Vector2.new(1920, STAGE_INFO_MAX_HEIGHT)
	stageInfoConstraint.Parent = stageInfo

	local stagePadding = Instance.new("UIPadding")
	stagePadding.PaddingLeft = UDim.new(0, 10)
	stagePadding.PaddingRight = UDim.new(0, 10)
	stagePadding.Parent = stageInfo

	local stageLayout = Instance.new("UIListLayout")
	stageLayout.FillDirection = Enum.FillDirection.Horizontal
	stageLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	stageLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	stageLayout.SortOrder = Enum.SortOrder.LayoutOrder
	stageLayout.Padding = UDim.new(0, 12)
	stageLayout.Parent = stageInfo

	local areaStageLabel = createShadowText("AreaStageLabel", stageInfo)
	areaStageLabel.LayoutOrder = 1
	areaStageLabel.Active = false
	areaStageLabel.AutomaticSize = Enum.AutomaticSize.X
	areaStageLabel.Size = UDim2.fromScale(0, 1)
	areaStageLabel.Text = ""
	areaStageLabel.TextXAlignment = Enum.TextXAlignment.Left
	areaStageLabel.TextWrapped = false
	areaStageLabel.RichText = false
	areaStageLabel.TextTruncate = Enum.TextTruncate.AtEnd
	applyHeightLockedTextSize(areaStageLabel, STAGE_INFO_TEXT_MIN, STAGE_INFO_TEXT_MAX, STAGE_INFO_TEXT_HEIGHT_RATIO)

	local areaStageConstraint = Instance.new("UISizeConstraint")
	areaStageConstraint.MaxSize = Vector2.new(640, STAGE_INFO_MAX_HEIGHT)
	areaStageConstraint.Parent = areaStageLabel

	local remainTimeLabel = createShadowText("RemainTimeLabel", stageInfo)
	remainTimeLabel.LayoutOrder = 2
	remainTimeLabel.Active = false
	remainTimeLabel.Size = UDim2.fromOffset(72, 0)
	remainTimeLabel.Text = ""
	remainTimeLabel.TextXAlignment = Enum.TextXAlignment.Center
	remainTimeLabel.TextWrapped = false
	remainTimeLabel.RichText = false
	applyHeightLockedTextSize(remainTimeLabel, STAGE_INFO_TEXT_MIN, STAGE_INFO_TEXT_MAX, STAGE_INFO_TEXT_HEIGHT_RATIO)

	local function layoutStageInfo()
		if stageInfo.Parent == nil then
			return
		end

		local camera = workspace.CurrentCamera
		local viewport = if camera ~= nil then camera.ViewportSize else Vector2.new(1920, 1080)
		local viewX = math.max(viewport.X, 1)
		local viewY = math.max(viewport.Y, 1)
		stageInfo.Position = UDim2.fromScale(0.5, STAGE_INFO_TOP_SCALE)

		local height = math.clamp(viewY * STAGE_INFO_HEIGHT_SCALE, STAGE_INFO_MIN_HEIGHT, STAGE_INFO_MAX_HEIGHT)
		local textSize = math.clamp(
			math.floor(height * STAGE_INFO_TEXT_HEIGHT_RATIO + 0.5),
			STAGE_INFO_TEXT_MIN,
			STAGE_INFO_TEXT_MAX
		)
		local timeWidth = math.ceil(textSize * STAGE_TIME_WIDTH_EM)
		local pad = math.clamp(math.floor(height * 0.22), 8, 14)
		local gap = math.clamp(math.floor(height * 0.28), 10, 18)
		local maxWidth = math.floor(viewX * STAGE_INFO_MAX_WIDTH_SCALE)
		local maxAreaWidth = math.max(48, maxWidth - timeWidth - pad * 2 - gap)

		stageInfoConstraint.MinSize = Vector2.new(0, STAGE_INFO_MIN_HEIGHT)
		stageInfoConstraint.MaxSize = Vector2.new(maxWidth, STAGE_INFO_MAX_HEIGHT)
		areaStageConstraint.MaxSize = Vector2.new(maxAreaWidth, STAGE_INFO_MAX_HEIGHT)
		stagePadding.PaddingLeft = UDim.new(0, pad)
		stagePadding.PaddingRight = UDim.new(0, pad)
		stageLayout.Padding = UDim.new(0, gap)
		remainTimeLabel.Size = UDim2.new(0, timeWidth, 1, 0)
	end

	layoutStageInfo()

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

	local upgradeWidgets = createCard("EnergyUpgradeButton", energyValues, false)
	local upgradeButton = upgradeWidgets.Button
	upgradeButton.AnchorPoint = Vector2.new(1, 1)
	upgradeButton.Position = UDim2.new(0, -CARD_SLOT_GAP_PX, 1, 0)
	upgradeButton.Active = false
	upgradeButton.Visible = false
	upgradeButton.AutoButtonColor = false
	upgradeButton.BackgroundTransparency = 1
	upgradeButton.ImageTransparency = 1
	upgradeButton.ZIndex = 4
	upgradeWidgets.EmptyLabel.Visible = false
	upgradeWidgets.CostBadge.Visible = false
	upgradeWidgets.Portrait.Visible = false
	local upgradeSelection = upgradeButton:FindFirstChild("SelectionStroke")
	if upgradeSelection ~= nil and upgradeSelection:IsA("UIStroke") then
		upgradeSelection.Enabled = false
	end

	local upgradeScale = Instance.new("UIScale")
	upgradeScale.Parent = upgradeButton

	local upgradeCard = if unitTemplate ~= nil
		then UnitTemplateUtil.createItemCostCard(upgradeButton, unitTemplate, UnitTemplateUtil.ITEM_ID_ENERGY, 0, {
			FillParent = true,
			Active = false,
			ShowLevel = false,
		})
		else nil

	local nextSpacer = Instance.new("Frame")
	nextSpacer.Name = "NextSpacer"
	nextSpacer.BackgroundTransparency = 1
	nextSpacer.ClipsDescendants = false
	nextSpacer.LayoutOrder = 2
	nextSpacer.Parent = deckRow

	local nextCard = createCard("NextCard", nextSpacer, true)
	nextCard.Button.Active = false

	-- 카드 안에 두면 TextScaled 가 슬롯 너비에 맞춰져 'Next' 끝이 잘립니다.
	local nextCaption = createShadowText("NextCaption", nextSpacer)
	nextCaption.AnchorPoint = Vector2.new(0.5, 1)
	nextCaption.Position = UDim2.new(0.5, 0, 1, 0)
	nextCaption.AutomaticSize = Enum.AutomaticSize.XY
	nextCaption.Size = UDim2.fromOffset(0, 0)
	nextCaption.Text = ""
	nextCaption.TextColor3 = COLOR.TextMuted
	nextCaption.TextScaled = false
	nextCaption.TextTruncate = Enum.TextTruncate.None
	nextCaption.TextSize = NEXT_CAPTION_TEXT_MAX * NEXT_CAPTION_TEXT_SCALE
	nextCaption.TextXAlignment = Enum.TextXAlignment.Center
	nextCaption.ZIndex = 6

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
	local cardScales: { UIScale } = {}
	for index = 1, CARD_SLOT_COUNT do
		local card = createCard(`Card_{index}`, cardsColumn, false)
		card.Button.LayoutOrder = index
		local cardScale = Instance.new("UIScale")
		cardScale.Parent = card.Button
		cardScales[index] = cardScale
		table.insert(cards, card)
	end

	local energySection, energyRow, energyFill, energyChargeFill, energyMaxLabel = createEnergyBar(tray)

	local energyValueScale = Instance.new("UIScale")
	energyValueScale.Parent = energyCurrentLabel
	local energySectionScale = Instance.new("UIScale")
	energySectionScale.Parent = energySection
	local energyMaxCaption = ""
	local displayedMaxEnergy = ENERGY_SEGMENT_COUNT
	local displayedOwnedEnergy = 0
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

	local CLEAR_FLY_SECONDS = 0.22

	local function dismissKickoffUpward(onComplete: () -> ())
		kickoffToken += 1
		local token = kickoffToken
		task.spawn(function()
			tween(
				kickoffScale,
				TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Scale = 1 }
			)
			tween(
				kickoffLabel,
				TweenInfo.new(CLEAR_FLY_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ Position = UDim2.fromScale(0.5, -0.42) }
			)
			tween(
				kickoffOverlay,
				TweenInfo.new(CLEAR_FLY_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ BackgroundTransparency = 1 }
			)
			if not waitIfCurrent(token, CLEAR_FLY_SECONDS) then
				return
			end
			kickoffLabel.Visible = false
			kickoffLabel.Text = ""
			kickoffLabel.Position = UDim2.fromScale(0.5, 0.5)
			kickoffOverlay.Visible = false
			kickoffOverlay.Active = false
			if kickoffToken == token then
				onComplete()
			end
		end)
	end

	local function getViewportSize(): Vector2
		local camera = workspace.CurrentCamera
		if camera ~= nil and camera.ViewportSize.X > 0 and camera.ViewportSize.Y > 0 then
			return camera.ViewportSize
		end

		return Vector2.new(1280, 720)
	end

	local layoutScale = 1
	local refreshSelection: () -> () = function() end

	local function setTextBounds(label: TextLabel, minSize: number, maxSize: number)
		local constraint = label:FindFirstChildOfClass("UITextSizeConstraint")
		if constraint == nil then
			return
		end

		if DesignViewport.isReferenceScale(layoutScale) then
			constraint.MinTextSize = minSize
			constraint.MaxTextSize = maxSize
			return
		end

		local minScaled = math.max(1, math.floor(minSize * layoutScale + 0.5))
		local maxScaled = math.max(minScaled, math.floor(maxSize * layoutScale + 0.5))
		constraint.MinTextSize = minScaled
		constraint.MaxTextSize = maxScaled
	end

	local function setDesignStroke(parent: Instance, designThickness: number)
		local stroke = parent:FindFirstChildOfClass("UIStroke")
		if stroke ~= nil then
			stroke.Thickness = designThickness * layoutScale
		end
	end

	-- 카드·Next 는 정사각형(기준 대비 64%)이며, 슬롯 하단과 에너지 게이지 사이는 5px 입니다.
	-- 픽셀 값은 1920x1080 에서 계산한 뒤, 짧은 축 비율로만 줄이거나 늘립니다.
	local function layoutTray()
		local viewport = getViewportSize()
		layoutScale = DesignViewport.getScale(viewport)

		local function sx(pixels: number): number
			if DesignViewport.isReferenceScale(layoutScale) then
				return pixels
			end

			return math.floor(pixels * layoutScale + 0.5)
		end

		local design = computeDesignTrayLayout()
		local cardSize = math.max(1, sx(design.cardSize))
		local nextSize = math.max(1, sx(design.nextSize))
		local cardGap = math.max(0, sx(CARD_SLOT_GAP_PX))
		local trayGap = math.max(0, sx(TRAY_GAP_PX))
		local energyGap = math.max(0, sx(DECK_ENERGY_GAP_PX))
		local spacerExtra = math.max(0, sx(NEXT_SPACER_EXTRA_PX))
		local cardsWidth = cardSize * CARD_SLOT_COUNT + cardGap * (CARD_SLOT_COUNT - 1)
		local spacerWidth = nextSize + spacerExtra
		local deckRowHeight = cardSize
		local energyWidth = math.max(1, sx(design.energyWidth))
		local energyHeight = math.max(1, sx(design.energyHeight))
		local energyLabelWidth = math.max(1, sx(design.energyLabelWidth))
		local cardRowWidth = spacerWidth + trayGap + cardsWidth
		local deckWidth = energyLabelWidth + trayGap + cardRowWidth
		local trayWidth = math.max(deckWidth, energyWidth)
		local leftPad = sx(design.leftPad)
		local bottomPad = sx(design.bottomPad)
		local currentInset = sx(ENERGY_CURRENT_INSET_PX)

		if DesignViewport.isReferenceScale(layoutScale) then
			safePadding.PaddingLeft = ROOT_PAD_LEFT
			safePadding.PaddingBottom = ROOT_PAD_BOTTOM
		else
			safePadding.PaddingLeft = UDim.new(0, leftPad)
			safePadding.PaddingBottom = UDim.new(0, bottomPad)
		end

		trayLayout.Padding = UDim.new(0, energyGap)
		deckLayout.Padding = UDim.new(0, trayGap)
		cardsLayout.Padding = UDim.new(0, cardGap)

		nextCard.Button.Size = UDim2.fromOffset(nextSize, nextSize)
		setDesignStroke(nextCard.CostBadge, COST_STROKE_THICKNESS)
		setTextBounds(nextCard.CostLabel, 10, 22)
		setTextBounds(nextCard.EmptyLabel, 10, 18)
		for _, card in cards do
			card.Button.Size = UDim2.fromOffset(cardSize, cardSize)
			setDesignStroke(card.CostBadge, COST_STROKE_THICKNESS)
			setTextBounds(card.CostLabel, 10, 22)
			setTextBounds(card.EmptyLabel, 10, 18)
		end

		local upgradeSize = math.max(1, math.floor(cardSize * ENERGY_UPGRADE_SIZE_SCALE + 0.5))
		upgradeButton.Size = UDim2.fromOffset(upgradeSize, upgradeSize)
		upgradeButton.Position = UDim2.new(0, -cardGap, 1, 0)

		local nextCaptionSize = if DesignViewport.isReferenceScale(layoutScale)
			then NEXT_CAPTION_TEXT_MAX * NEXT_CAPTION_TEXT_SCALE
			else math.max(1, math.floor(NEXT_CAPTION_TEXT_MAX * NEXT_CAPTION_TEXT_SCALE * layoutScale + 0.5))
		nextCaption.TextSize = nextCaptionSize
		nextCaption.Position = UDim2.new(0.5, 0, 1, -nextSize)

		energyCurrentLabel.Position = UDim2.new(0, currentInset, 1, 0)
		energyCurrentLabel.Size = UDim2.new(1, -currentInset * 2, 0.58, 0)
		energyCurrentLabel.TextScaled = false
		local energyNumberDesign = ENERGY_CURRENT_TEXT_SIZE * ENERGY_CURRENT_TEXT_SCALE
		local energyNumberSize = if DesignViewport.isReferenceScale(layoutScale)
			then energyNumberDesign
			else math.max(1, math.floor(energyNumberDesign * layoutScale + 0.5))
		energyCurrentLabel.TextSize = energyNumberSize

		local overlay = energyRow:FindFirstChild("LabelOverlay")
		local overlayPadding = if overlay ~= nil then overlay:FindFirstChildOfClass("UIPadding") else nil
		if overlayPadding ~= nil then
			overlayPadding.PaddingLeft = UDim.new(0, sx(ENERGY_OVERLAY_PAD_PX))
		end
		energyMaxLabel.Position = UDim2.new(0, 0, 0.5, -sx(MAX_LABEL_UP_OFFSET_PX))
		setTextBounds(
			energyMaxLabel,
			ENERGY_MAX_TEXT_MIN * ENERGY_MAX_TEXT_SCALE,
			ENERGY_MAX_TEXT_MAX * ENERGY_MAX_TEXT_SCALE
		)

		local outline = energyRow:FindFirstChild("Outline")
		if outline ~= nil then
			setDesignStroke(outline, ENERGY_OUTLINE_THICKNESS)
		end

		energyValues.Size = UDim2.fromOffset(energyLabelWidth, deckRowHeight)
		nextSpacer.Size = UDim2.fromOffset(spacerWidth, deckRowHeight)
		cardsColumn.Size = UDim2.fromOffset(cardsWidth, deckRowHeight)
		deckRow.Size = UDim2.fromOffset(deckWidth, deckRowHeight)
		energyRow.Size = UDim2.fromOffset(energyWidth, energyHeight)
		energySection.Size = UDim2.fromOffset(energyWidth, energyHeight)
		tray.Size = UDim2.fromOffset(trayWidth, deckRowHeight + energyGap + energyHeight)
		tray.Position = UDim2.new(0.5, -math.floor(leftPad * 0.5 + 0.5), 1, 0)

		refreshSelection()
	end

	local function layoutViewport()
		layoutTray()
		layoutStageInfo()
	end

	layoutViewport()

	local camera = workspace.CurrentCamera
	if camera ~= nil then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(layoutViewport)
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		local nextCamera = workspace.CurrentCamera
		if nextCamera ~= nil then
			nextCamera:GetPropertyChangedSignal("ViewportSize"):Connect(layoutViewport)
			layoutViewport()
		end
	end)
	local selectedIndex: number? = nil
	local cardActivated: ((number) -> ())? = nil
	local cardPressed: ((number, InputObject) -> ())? = nil
	local bottomUiVisible = true
	local topRightUiVisible = true
	local inputEnabled = true
	local timerVisibleByMatch = false
	local upgradeAvailable = false
	local upgradeAffordable = false
	local upgradeDismissToken = 0
	local energyPulseToken = 0
	local upgradeShrinkTween: Tween? = nil
	local energyPulseTweens: { Tween } = {}
	local upgradeActivated: (() -> ())? = nil
	local slotSummonable: { boolean } = table.create(CARD_SLOT_COUNT, true)
	local scaleTweenTokens: { [UIScale]: number } = {}
	local scaleTweens: { [UIScale]: { Tween } } = {}
	local moveTokens: { [number]: number } = {}
	local moveTweens: { [number]: Tween? } = {}
	local moveClones: { [number]: Frame? } = {}
	local energyLabelPulseScale = SummonFeedbackData.getEnergyLabelPulseScale()
	local availableButtonPulseScale = SummonFeedbackData.getAvailableButtonPulseScale()
	local PULSE_GROW_SECONDS = 0.08
	local PULSE_SETTLE_SECONDS = 0.1

	local function stopUpgradeShrink()
		local tween = upgradeShrinkTween
		if tween == nil then
			return
		end

		upgradeShrinkTween = nil
		tween:Cancel()
	end

	local function stopEnergyPulse()
		for _, tween in energyPulseTweens do
			tween:Cancel()
		end
		table.clear(energyPulseTweens)
		energySectionScale.Scale = 1
	end

	local function cancelScaleTweens(scaleObject: UIScale)
		scaleTweenTokens[scaleObject] = (scaleTweenTokens[scaleObject] or 0) + 1
		local tweens = scaleTweens[scaleObject]
		if tweens == nil then
			return
		end

		for _, tween in tweens do
			tween:Cancel()
		end
		table.clear(tweens)
	end

	local function pulseScale(scaleObject: UIScale, peak: number)
		cancelScaleTweens(scaleObject)
		local token = scaleTweenTokens[scaleObject]
		local tweens: { Tween } = {}
		scaleTweens[scaleObject] = tweens
		scaleObject.Scale = 1
		local grow = TweenService:Create(
			scaleObject,
			TweenInfo.new(PULSE_GROW_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Scale = peak }
		)
		table.insert(tweens, grow)
		grow.Completed:Connect(function(playbackState: Enum.PlaybackState)
			if scaleTweenTokens[scaleObject] ~= token or playbackState ~= Enum.PlaybackState.Completed then
				return
			end

			local settle = TweenService:Create(
				scaleObject,
				TweenInfo.new(PULSE_SETTLE_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ Scale = 1 }
			)
			table.insert(tweens, settle)
			settle:Play()
		end)
		grow:Play()
	end

	local function destroySummonMove(slotIndex: number)
		moveTokens[slotIndex] = (moveTokens[slotIndex] or 0) + 1
		local tween = moveTweens[slotIndex]
		moveTweens[slotIndex] = nil
		if tween ~= nil then
			tween:Cancel()
		end

		local clone = moveClones[slotIndex]
		moveClones[slotIndex] = nil
		if clone ~= nil then
			clone:Destroy()
		end
	end

	local function cancelSummonMoves()
		for index = 1, CARD_SLOT_COUNT do
			destroySummonMove(index)
		end
	end

	local function offsetInLayer(gui: GuiObject): UDim2
		local delta = gui.AbsolutePosition - moveLayer.AbsolutePosition
		return UDim2.fromOffset(delta.X, delta.Y)
	end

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
		stageInfo.Visible = topRightUiVisible and timerVisibleByMatch
	end

	local function refreshBottomUiVisibility()
		tray.Visible = bottomUiVisible
	end

	local function refreshInputEnabled()
		for index, card in cards do
			card.Button.Active = inputEnabled and slotSummonable[index] == true
		end

		upgradeButton.Active = inputEnabled and upgradeAvailable and upgradeAffordable
	end

	local function scaleSlotStroke(row: UnitTemplateUtil.UnitCardRefs, isSelected: boolean)
		UnitTemplateUtil.applySelection(row, isSelected)
		local unitStroke = row.Stroke
		if unitStroke ~= nil and not DesignViewport.isReferenceScale(layoutScale) then
			unitStroke.Thickness *= layoutScale
		end
	end

	refreshSelection = function()
		for index, card in cards do
			if card.UnitCard ~= nil then
				scaleSlotStroke(card.UnitCard, selectedIndex == index)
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
				stroke.Thickness = (if isSelected then 2.5 else 2) * layoutScale
				stroke.Transparency = if isSelected then CARD_SELECTED_STROKE_TRANSPARENCY else CARD_IDLE_STROKE_TRANSPARENCY
			end
		end

		if nextCard.UnitCard ~= nil then
			scaleSlotStroke(nextCard.UnitCard, false)
		end
	end
	refreshSelection()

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

	upgradeButton.Activated:Connect(function()
		if not inputEnabled or not upgradeAvailable or not upgradeAffordable then
			return
		end

		local callback = upgradeActivated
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
		setStageName = function(name: string)
			local title = if typeof(name) == "string" then name else ""
			areaStageLabel.Text = string.gsub(title, "[\r\n]+", " ")
		end,
		setRemainingSeconds = function(seconds: number)
			if typeof(seconds) ~= "number" then
				remainTimeLabel.Text = ""
				return
			end

			local remaining = math.max(0, math.floor(seconds + 0.5))
			local minutes = math.floor(remaining / 60)
			local secs = remaining % 60
			remainTimeLabel.Text = string.format("%02d:%02d", minutes, secs)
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
			refreshSelection()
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
		setEnergyUpgrade = function(cost: number, affordable: boolean)
			local showAgain = not upgradeButton.Visible or upgradeScale.Scale < 1
			upgradeDismissToken += 1
			stopUpgradeShrink()
			if showAgain then
				cancelScaleTweens(upgradeScale)
				upgradeScale.Scale = 1
			end
			upgradeAvailable = true
			upgradeAffordable = affordable
			upgradeButton.Visible = true
			if upgradeCard ~= nil then
				UnitTemplateUtil.setCardCost(upgradeCard, cost)
				UnitTemplateUtil.applyAffordable(upgradeCard, affordable)
			end
			refreshInputEnabled()
		end,
		hideEnergyUpgrade = function()
			upgradeDismissToken += 1
			stopUpgradeShrink()
			cancelScaleTweens(upgradeScale)
			upgradeScale.Scale = 1
			upgradeAvailable = false
			upgradeAffordable = false
			upgradeButton.Active = false
			upgradeButton.Visible = false
		end,
		dismissEnergyUpgrade = function()
			upgradeAvailable = false
			upgradeAffordable = false
			upgradeButton.Active = false
			upgradeDismissToken += 1
			stopUpgradeShrink()
			cancelScaleTweens(upgradeScale)
			local token = upgradeDismissToken
			local shrink = TweenService:Create(
				upgradeScale,
				TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
				{ Scale = 0 }
			)
			upgradeShrinkTween = shrink
			shrink.Completed:Connect(function(playbackState: Enum.PlaybackState)
				if token ~= upgradeDismissToken or playbackState ~= Enum.PlaybackState.Completed then
					return
				end

				upgradeButton.Visible = false
				upgradeScale.Scale = 1
			end)
			shrink:Play()
		end,
		pulseEnergy = function()
			energyPulseToken += 1
			local token = energyPulseToken
			stopEnergyPulse()
			local downInfo = TweenInfo.new(0.07, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			local upInfo = TweenInfo.new(0.09, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

			local function pulseGauge(scaleObject: UIScale)
				scaleObject.Scale = 1
				local down = TweenService:Create(scaleObject, downInfo, { Scale = 0.9 })
				table.insert(energyPulseTweens, down)
				down.Completed:Connect(function(playbackState: Enum.PlaybackState)
					if token ~= energyPulseToken then
						return
					end
					if playbackState ~= Enum.PlaybackState.Completed then
						scaleObject.Scale = 1
						return
					end

					local up = TweenService:Create(scaleObject, upInfo, { Scale = 1 })
					table.insert(energyPulseTweens, up)
					up.Completed:Connect(function()
						if token ~= energyPulseToken then
							return
						end
						scaleObject.Scale = 1
					end)
					up:Play()
				end)
				down:Play()
			end

			pulseGauge(energyValueScale)
			pulseGauge(energySectionScale)
		end,
		pulseEnergyLabel = function()
			pulseScale(energyValueScale, energyLabelPulseScale)
		end,
		pulseSummonCard = function(index: number)
			local cardScale: UIScale? = cardScales[index]
			if cardScale == nil then
				return
			end

			pulseScale(cardScale, availableButtonPulseScale)
		end,
		pulseUpgradeButton = function()
			if not upgradeButton.Visible then
				return
			end

			pulseScale(upgradeScale, availableButtonPulseScale)
		end,
		setSlotSummonable = function(index: number, summonable: boolean)
			slotSummonable[index] = summonable
			refreshInputEnabled()
		end,
		playSummonMove = function(unitId: number, level: number, slotIndex: number, duration: number, onComplete: () -> ())
			local target = cards[slotIndex]
			if target == nil or unitTemplate == nil then
				onComplete()
				return
			end

			destroySummonMove(slotIndex)
			local token = moveTokens[slotIndex]
			local clone = Instance.new("Frame")
			clone.Name = "SummonMoveClone"
			clone.BackgroundTransparency = 1
			clone.BorderSizePixel = 0
			clone.AnchorPoint = Vector2.zero
			clone.Position = offsetInLayer(nextCard.Button)
			clone.Size = UDim2.fromOffset(nextCard.Button.AbsoluteSize.X, nextCard.Button.AbsoluteSize.Y)
			clone.ZIndex = 36
			clone.Parent = moveLayer
			moveClones[slotIndex] = clone

			UnitTemplateUtil.createCard(clone, unitTemplate, unitId, level, {
				FillParent = true,
				Active = false,
				ShowLevel = false,
			})

			local goal = target.Button
			local move = TweenService:Create(
				clone,
				TweenInfo.new(duration, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{
					Position = offsetInLayer(goal),
					Size = UDim2.fromOffset(goal.AbsoluteSize.X, goal.AbsoluteSize.Y),
				}
			)
			moveTweens[slotIndex] = move
			move.Completed:Connect(function(playbackState: Enum.PlaybackState)
				if moveTokens[slotIndex] ~= token then
					return
				end

				moveTweens[slotIndex] = nil
				moveClones[slotIndex] = nil
				clone:Destroy()
				if playbackState == Enum.PlaybackState.Completed then
					onComplete()
				end
			end)
			move:Play()
		end,
		cancelSummonMoves = function()
			cancelSummonMoves()
		end,
		onEnergyUpgradeActivated = function(callback: () -> ())
			upgradeActivated = callback
		end,
		showKickoffOverlay = showKickoffOverlay,
		playKickoffCue = playKickoffCue,
		hideKickoff = hideKickoff,
		dismissKickoffUpward = dismissKickoffUpward,
		destroy = function()
			kickoffToken += 1
			cancelSummonMoves()
			energyFillHeartbeat:Disconnect()
			screenGui:Destroy()
		end,
	}

	return hud
end

return HudBuilder
