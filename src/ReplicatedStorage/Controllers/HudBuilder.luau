--!strict
--[[
	HudBuilder (Client)
	역할: 랜드스케이프 전투 HUD 를 코드로 생성합니다.
	      손패·에너지·강화는 여기서 만들고, HudGui.Right 오오라는 같은 하단 그룹에 맞춥니다.
	      안전 영역은 ScreenGui.ScreenInsets = DeviceSafeInsets 한 번만 적용합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Constants = require(Shared:WaitForChild("Constants"))
local DesignViewport = require(Shared:WaitForChild("Util"):WaitForChild("DesignViewport"))
local UnitIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("UnitIconUtil"))
local ItemIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("ItemIconUtil"))
local UIIconIds = require(Shared:WaitForChild("Util"):WaitForChild("UIIconIds"))
local UnitTemplateUtil = require(Shared:WaitForChild("Util"):WaitForChild("UnitTemplateUtil"))
local MintTextStyle = require(Shared:WaitForChild("Util"):WaitForChild("MintTextStyle"))
local TextLabelUtil = require(Shared:WaitForChild("Util"):WaitForChild("TextLabelUtil"))
local BossRules = require(Shared:WaitForChild("Util"):WaitForChild("BossRules"))
local CombatHotkeys = require(Shared:WaitForChild("CombatHotkeys"))
local HotkeyBadge = require(Shared:WaitForChild("Util"):WaitForChild("HotkeyBadge"))
local InputMode = require(Shared:WaitForChild("Util"):WaitForChild("InputMode"))
local SoundManager = require(ReplicatedStorage:WaitForChild("Controllers"):WaitForChild("SoundManager"))
local SummonFeedbackData = require(Shared:WaitForChild("Data"):WaitForChild("SummonFeedbackData"))

local CARD_SLOT_COUNT = Constants.Deck.HandSlotCount
local CARD_ASPECT_RATIO = 1
local ENERGY_SEGMENT_COUNT = 10
local ENERGY_CHARGE_FILL_TRANSPARENCY = 0.52

-- 상단 스테이지 정보. 안전 영역 안에서만 두고, 화면 비율로 다시 내리지 않습니다.
local STAGE_INFO_HEIGHT_SCALE = 0.046
local SAFE_EDGE = 12
local STAGE_INFO_MIN_HEIGHT = 30
local STAGE_INFO_MAX_HEIGHT = 48
local STAGE_INFO_MAX_WIDTH_SCALE = 0.92
local STAGE_INFO_BACKGROUND_TRANSPARENCY = 0.08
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
-- 다음 카드와 손패 4장 사이. 카드 가로의 20%로, 다섯 버튼에 같은 값을 씁니다.
local DECK_BUTTON_GAP_SCALE = 0.2
-- 중앙 덱 패널과 좌우 버튼 사이. 표시된 카드 가로의 14%로, 해상도와 상관없이 같은 비율입니다.
local SIDE_BUTTON_GAP_SCALE = 0.14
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
-- 하단 그룹 가로·세로. 직전 표시(기준의 50%) 대비 150%이고, 배치마다 기준 크기에서 한 번만 곱합니다.
local BOTTOM_GROUP_SCALE = 0.75
local NEXT_CAPTION_TEXT_MAX = 14
local NEXT_CAPTION_TEXT_SCALE = 2.7
-- 1920×1080 에서 다음 글자 크기. 그보다 큰 화면은 이 값에 해상도 비율을 곱합니다.
local NEXT_CAPTION_REFERENCE_SIZE = 22
-- 1920×1080 이상에서 커지던 Next 글자를 그 크기의 70%로 둡니다.
local NEXT_CAPTION_LARGE_SCALE = 0.7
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
	LockIcon: ImageLabel,
	UnitCard: UnitTemplateUtil.UnitCardRefs?,
}

export type BattleHud = {
	ScreenGui: ScreenGui,
	setCaptions: (nextCaptionText: string, energyLabelText: string, upgradeCaptionText: string) -> (),
	setTimerVisible: (boolean) -> (),
	setBottomUiVisible: (boolean) -> (),
	setTopRightUiVisible: (boolean) -> (),
	setInputEnabled: (boolean) -> (),
	setStageName: (string) -> (),
	setRemainingSeconds: (number) -> (),
	setEnergy: (current: number, maxEnergy: number) -> (),
	setCard: (index: number, card: CardView?) -> (),
	setNextCard: (card: CardView?) -> (),
	setSlotLocked: (index: number, locked: boolean, caption: string) -> (),
	setNextLocked: (locked: boolean, caption: string) -> (),
	setSelectedIndex: (index: number?) -> (),
	setDeckCardsVisible: (boolean) -> (),
	onCardActivated: ((index: number) -> ()) -> (),
	onCardPressed: ((index: number, input: InputObject) -> ()) -> (),
	setEnergyUpgrade: (cost: number, affordable: boolean, charge: boolean?) -> (),
	hideEnergyUpgrade: () -> (),
	dismissEnergyUpgrade: () -> (),
	pulseEnergy: () -> (),
	pulseEnergyLabel: () -> (),
	pulseSummonCard: (index: number) -> (),
	playSummonPress: (index: number) -> (),
	playUpgradePress: () -> (),
	emphasizeHotkeyBadges: () -> (),
	pulseUpgradeButton: () -> (),
	setSlotSummonable: (index: number, summonable: boolean) -> (),
	getCardButton: (index: number) -> GuiButton?,
	isKickoffVisible: () -> boolean,
	playSummonMove: (unitId: number, level: number, slotIndex: number, duration: number, onComplete: () -> ()) -> (),
	cancelSummonMoves: () -> (),
	onEnergyUpgradeActivated: (callback: () -> ()) -> (),
	showKickoffOverlay: () -> (),
	playKickoffCue: (kind: "Ready" | "Go", text: string) -> (),
	hideKickoff: () -> (),
	dismissKickoffUpward: (onComplete: () -> ()) -> (),
	playBossCallout: (getElapsed: () -> number) -> (),
	hideBossCallout: () -> (),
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
	local label = TextLabelUtil.create()
	label.Name = name
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = COLOR.Text
	label.TextStrokeColor3 = ColorConstants.Common.Black
	label.TextStrokeTransparency = 0.35
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.AutoLocalize = false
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
	emptyLabel.TextWrapped = true
	emptyLabel.Visible = false
	applyTextSize(emptyLabel, 10, 18)

	local lockIcon = Instance.new("ImageLabel")
	lockIcon.Name = "LockIcon"
	lockIcon.Active = false
	lockIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	lockIcon.BackgroundTransparency = 1
	lockIcon.BorderSizePixel = 0
	lockIcon.Position = UDim2.fromScale(0.5, 0.38)
	lockIcon.Size = UDim2.fromScale(0.42, 0.42)
	lockIcon.ScaleType = Enum.ScaleType.Fit
	lockIcon.Visible = false
	lockIcon.ZIndex = 5
	lockIcon.Parent = button
	ItemIconUtil.apply(lockIcon, UIIconIds.Lock)

	button:SetAttribute("SelectionStroke", true)
	selectionStroke.Name = "SelectionStroke"

	return {
		Button = button,
		Portrait = portrait,
		CostBadge = costBadge,
		CostLabel = costLabel,
		EmptyLabel = emptyLabel,
		LockIcon = lockIcon,
		UnitCard = nil,
	}
end

local function applyLegacyCardView(widgets: CardWidgets, card: CardView?, emptyText: string)
	local hasUnit = card ~= nil and card.UnitId ~= nil
	widgets.EmptyLabel.Visible = not hasUnit and emptyText ~= ""
	widgets.EmptyLabel.Text = if hasUnit then "" else emptyText
	widgets.LockIcon.Visible = false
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
	if card.Affordable then
		MintTextStyle.apply(widgets.CostLabel)
	else
		widgets.CostLabel.TextColor3 = COLOR.Text
		MintTextStyle.showOnDark(widgets.CostLabel)
	end
end

local function applyCardView(widgets: CardWidgets, card: CardView?, emptyText: string, unitTemplate: Frame?)
	local existingCard = widgets.UnitCard
	if existingCard ~= nil and card ~= nil and card.UnitId ~= nil and existingCard.UnitId == card.UnitId then
		UnitTemplateUtil.applyAffordable(existingCard, card.Affordable)
		return
	end

	UnitTemplateUtil.clearSlot(widgets.Button)
	widgets.UnitCard = nil
	widgets.LockIcon.Visible = false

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

local function createEnergyBar(parent: Instance): (Frame, Frame, Frame, Frame, TextLabel, TextLabel)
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

	local caption = createShadowText("Caption", row)
	caption.Name = "EnergyCaption"
	caption.BackgroundTransparency = 1
	caption.Font = Enum.Font.GothamBold
	caption.Text = "Energy"
	caption.TextColor3 = COLOR.Text
	caption.TextXAlignment = Enum.TextXAlignment.Center
	caption.TextYAlignment = Enum.TextYAlignment.Center
	caption.TextScaled = false
	caption.TextWrapped = false
	caption.ZIndex = 6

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
	ticks.Visible = false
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
	applyStroke(outline, COLOR.TrayStroke, 1.5, 0.35)

	local value = createShadowText("Value", row)
	value.Name = "EnergyValue"
	value.BackgroundTransparency = 1
	value.Size = UDim2.fromScale(1, 1)
	value.Font = Enum.Font.GothamBold
	value.Text = "0 / 1"
	value.TextColor3 = COLOR.Text
	value.TextStrokeColor3 = ColorConstants.Common.Black
	value.TextStrokeTransparency = 0.35
	value.TextXAlignment = Enum.TextXAlignment.Center
	value.TextYAlignment = Enum.TextYAlignment.Center
	value.TextScaled = false
	value.ZIndex = 6

	return section, row, fill, chargeFill, caption, value
end

local HudBuilder = {}

HudBuilder.CardSlotCount = CARD_SLOT_COUNT

function HudBuilder.create(playerGui: PlayerGui): BattleHud
	local unitTemplate = UnitTemplateUtil.waitForTemplate(5)

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "BattleHud"
	screenGui.ClipToDeviceSafeArea = true
	screenGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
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

	local stageInfo = Instance.new("Frame")
	stageInfo.Name = "TopStageInfoFrame"
	stageInfo.AnchorPoint = Vector2.new(0.5, 0)
	stageInfo.Position = UDim2.new(0.5, 0, 0, SAFE_EDGE)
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
	applyCorner(stageInfo, 0.5)
	applyStroke(stageInfo, COLOR.TrayStroke, 1.5, 0.2)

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

	local stageDivider = createShadowText("Divider", stageInfo)
	stageDivider.LayoutOrder = 2
	stageDivider.Active = false
	stageDivider.AutomaticSize = Enum.AutomaticSize.X
	stageDivider.Size = UDim2.fromScale(0, 1)
	stageDivider.Text = "|"
	stageDivider.TextColor3 = COLOR.TextMuted
	stageDivider.TextXAlignment = Enum.TextXAlignment.Center

	local areaStageConstraint = Instance.new("UISizeConstraint")
	areaStageConstraint.MaxSize = Vector2.new(640, STAGE_INFO_MAX_HEIGHT)
	areaStageConstraint.Parent = areaStageLabel

	local remainTimeLabel = createShadowText("RemainTimeLabel", stageInfo)
	remainTimeLabel.LayoutOrder = 3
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
		local reserved = 48 + SAFE_EDGE + 16
		stageInfo.Position = UDim2.new(0.5, 0, 0, SAFE_EDGE)

		local height = math.clamp(viewY * STAGE_INFO_HEIGHT_SCALE, STAGE_INFO_MIN_HEIGHT, STAGE_INFO_MAX_HEIGHT)
		local textSize = math.clamp(
			math.floor(height * STAGE_INFO_TEXT_HEIGHT_RATIO + 0.5),
			STAGE_INFO_TEXT_MIN,
			STAGE_INFO_TEXT_MAX
		)
		local timeWidth = math.ceil(textSize * STAGE_TIME_WIDTH_EM)
		local pad = math.clamp(math.floor(height * 0.22), 8, 14)
		local gap = math.clamp(math.floor(height * 0.28), 10, 18)
		local parentWidth = viewX
		local stageParent = stageInfo.Parent
		if stageParent ~= nil and stageParent:IsA("GuiObject") and stageParent.AbsoluteSize.X > 1 then
			parentWidth = stageParent.AbsoluteSize.X
		end
		local maxWidth = math.max(160, parentWidth - reserved * 2)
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
	tray.Position = UDim2.new(0.5, 0, 1, -SAFE_EDGE)
	tray.BackgroundTransparency = 1
	tray.BorderSizePixel = 0
	tray.ClipsDescendants = false
	tray.Parent = root

	local trayPadding = Instance.new("UIPadding")
	trayPadding.PaddingTop = UDim.new(0, 10)
	trayPadding.PaddingBottom = UDim.new(0, 10)
	trayPadding.PaddingLeft = UDim.new(0, 10)
	trayPadding.PaddingRight = UDim.new(0, 10)
	trayPadding.Parent = tray

	local deckRow = Instance.new("Frame")
	deckRow.Name = "DeckRow"
	deckRow.BackgroundTransparency = 1
	deckRow.Parent = tray

	local deckLayout = Instance.new("UIListLayout")
	deckLayout.FillDirection = Enum.FillDirection.Horizontal
	deckLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	deckLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	deckLayout.SortOrder = Enum.SortOrder.LayoutOrder
	deckLayout.Padding = UDim.new(0, 8)
	deckLayout.Parent = deckRow

	local upgradeColumn = Instance.new("Frame")
	upgradeColumn.Name = "UpgradeColumn"
	upgradeColumn.BackgroundTransparency = 1
	upgradeColumn.LayoutOrder = 1
	upgradeColumn.Visible = false
	upgradeColumn.Parent = deckRow

	local upgradeWidgets = createCard("EnergyUpgradeButton", upgradeColumn, false)
	local upgradeButton = upgradeWidgets.Button
	upgradeButton.AnchorPoint = Vector2.new(0.5, 1)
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

	local centerColumn = Instance.new("Frame")
	centerColumn.Name = "CenterColumn"
	centerColumn.BackgroundColor3 = COLOR.Tray
	centerColumn.BackgroundTransparency = 0.08
	centerColumn.BorderSizePixel = 0
	centerColumn.LayoutOrder = 2
	centerColumn.Parent = deckRow
	applyCorner(centerColumn, 0.08)
	applyStroke(centerColumn, COLOR.TrayStroke, 1.5, 0.25)
	trayPadding.Parent = centerColumn

	local cardsRow = Instance.new("Frame")
	cardsRow.Name = "CardsRow"
	cardsRow.BackgroundTransparency = 1
	cardsRow.Parent = centerColumn

	local cardsRowLayout = Instance.new("UIListLayout")
	cardsRowLayout.FillDirection = Enum.FillDirection.Horizontal
	cardsRowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	cardsRowLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	cardsRowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	cardsRowLayout.Padding = UDim.new(0, 8)
	cardsRowLayout.Parent = cardsRow

	local nextSpacer = Instance.new("Frame")
	nextSpacer.Name = "NextSpacer"
	nextSpacer.BackgroundTransparency = 1
	nextSpacer.ClipsDescendants = false
	nextSpacer.LayoutOrder = 1
	nextSpacer.Visible = false
	nextSpacer.Parent = cardsRow

	local nextCard = createCard("NextCard", nextSpacer, true)
	nextCard.Button.Active = false
	nextCard.Button.Interactable = false
	nextCard.Button.Selectable = false
	nextCard.Button.Visible = false
	nextCard.Button.AutoButtonColor = false

	local nextCaption = createShadowText("NextCaption", nextSpacer)
	nextCaption.AnchorPoint = Vector2.new(0.5, 1)
	nextCaption.BackgroundTransparency = 1
	nextCaption.Text = "Next"
	nextCaption.TextColor3 = COLOR.Text
	nextCaption.TextScaled = false
	nextCaption.TextTruncate = Enum.TextTruncate.None
	nextCaption.TextWrapped = false
	nextCaption.TextXAlignment = Enum.TextXAlignment.Center
	nextCaption.ZIndex = 6

	local cardsColumn = Instance.new("Frame")
	cardsColumn.Name = "CardsColumn"
	cardsColumn.BackgroundTransparency = 1
	cardsColumn.LayoutOrder = 2
	cardsColumn.Parent = cardsRow

	local cardsLayout = Instance.new("UIListLayout")
	cardsLayout.FillDirection = Enum.FillDirection.Horizontal
	cardsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	cardsLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	cardsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	cardsLayout.Padding = UDim.new(0, 8)
	cardsLayout.Parent = cardsColumn

	local cards: { CardWidgets } = {}
	local cardSlots: { Frame } = {}
	local cardScales: { UIScale } = {}
	for index = 1, CARD_SLOT_COUNT do
		-- 목록은 이 고정 칸만 본다. 버튼의 UIScale 은 옆 칸 위치를 바꾸지 않는다.
		local slot = Instance.new("Frame")
		slot.Name = `Slot_{index}`
		slot.BackgroundTransparency = 1
		slot.BorderSizePixel = 0
		slot.ClipsDescendants = false
		slot.LayoutOrder = index
		slot.Parent = cardsColumn

		local card = createCard(`Card_{index}`, slot, false)
		card.Button.AnchorPoint = Vector2.new(0.5, 0.5)
		card.Button.Position = UDim2.fromScale(0.5, 0.5)
		card.Button.Size = UDim2.fromScale(1, 1)
		card.Button.Active = false
		card.Button.Interactable = false
		local cardScale = Instance.new("UIScale")
		cardScale.Parent = card.Button
		cardSlots[index] = slot
		cardScales[index] = cardScale
		table.insert(cards, card)
	end

	local hotkeyBadges: { TextLabel } = {}
	for index, card in cards do
		table.insert(hotkeyBadges, HotkeyBadge.ensure(card.Button, CombatHotkeys.summonSlotLabel(index)))
	end
	table.insert(hotkeyBadges, HotkeyBadge.ensure(upgradeButton, CombatHotkeys.EnergyUpgradeLabel))

	local function refreshHotkeyBadges()
		local show = InputMode.isKeyboard()
		for _, badge in hotkeyBadges do
			HotkeyBadge.setShown(badge, show)
		end
	end

	local disconnectHotkeys = InputMode.onChanged(function()
		refreshHotkeyBadges()
	end)
	refreshHotkeyBadges()

	local energySection, energyRow, energyFill, energyChargeFill, energyCaptionLabel, energyCurrentLabel =
		createEnergyBar(centerColumn)
		energySection.AnchorPoint = Vector2.new(0.5, 1)
		energySection.Position = UDim2.new(0.5, 0, 1, 0)

	local auraColumn = Instance.new("Frame")
	auraColumn.Name = "AuraColumn"
	auraColumn.BackgroundTransparency = 1
	auraColumn.LayoutOrder = 3
	auraColumn.Parent = deckRow

	local auraAnchor = Instance.new("Frame")
	auraAnchor.Name = "AuraAnchor"
	auraAnchor.BackgroundTransparency = 1
	auraAnchor.AnchorPoint = Vector2.new(0.5, 1)
	auraAnchor.Parent = auraColumn

	local fillScale = Instance.new("UIScale")
	fillScale.Name = "FillScale"
	fillScale.Parent = energyFill
	local energyFillBump = Instance.new("NumberValue")
	energyFillBump.Name = "EnergyFillBump"
	energyFillBump.Value = 0
	energyFillBump.Parent = energyFill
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

	local kickoffLabel = TextLabelUtil.create()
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

	-- 전투 HUD 는 안전 영역만 쓰므로, 등장 알림은 화면 전체 높이를 기준으로 둡니다.
	local bossCalloutGui = Instance.new("ScreenGui")
	bossCalloutGui.Name = "BossCalloutGui"
	bossCalloutGui.ClipToDeviceSafeArea = false
	bossCalloutGui.ScreenInsets = Enum.ScreenInsets.None
	bossCalloutGui.ResetOnSpawn = false
	bossCalloutGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	bossCalloutGui.DisplayOrder = 21
	bossCalloutGui.Parent = playerGui

	local bossCallout = TextLabelUtil.create()
	bossCallout.Name = "BossCallout"
	bossCallout.BackgroundTransparency = 1
	bossCallout.AnchorPoint = Vector2.new(0.5, 0.5)
	bossCallout.Position = UDim2.fromScale(0.5, 0.42)
	bossCallout.Size = UDim2.fromScale(0.72, 0.16)
	bossCallout.Font = Enum.Font.GothamBlack
	bossCallout.Text = ""
	bossCallout.TextColor3 = COLOR.KickoffReady
	bossCallout.TextTransparency = 1
	bossCallout.TextStrokeColor3 = COLOR.KickoffReadyLabelStroke
	bossCallout.TextStrokeTransparency = 1
	bossCallout.TextScaled = true
	bossCallout.Visible = false
	bossCallout.ZIndex = 42
	bossCallout.Parent = bossCalloutGui

	local bossCalloutTextSize = Instance.new("UITextSizeConstraint")
	bossCalloutTextSize.MinTextSize = 42
	bossCalloutTextSize.MaxTextSize = 96
	bossCalloutTextSize.Parent = bossCallout

	local bossCalloutStroke = Instance.new("UIStroke")
	bossCalloutStroke.Color = COLOR.KickoffReadyStroke
	bossCalloutStroke.Thickness = 6
	bossCalloutStroke.Transparency = 1
	bossCalloutStroke.Parent = bossCallout

	local bossCalloutScale = Instance.new("UIScale")
	bossCalloutScale.Scale = 1
	bossCalloutScale.Parent = bossCallout

	local kickoffToken = 0
	local bossCalloutToken = 0
	local BOSS_CALLOUT_HOME = UDim2.fromScale(0.5, 0.42)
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

	local function waitIfBossCallout(token: number, seconds: number): boolean
		local deadline = os.clock() + seconds
		while os.clock() < deadline do
			if bossCalloutToken ~= token then
				return false
			end
			task.wait()
		end
		return bossCalloutToken == token
	end

	local function hideBossCallout()
		bossCalloutToken += 1
		bossCallout.Visible = false
		bossCallout.Text = ""
		bossCallout.Position = BOSS_CALLOUT_HOME
		bossCallout.Rotation = 0
		bossCallout.TextTransparency = 1
		bossCallout.TextStrokeTransparency = 1
		bossCalloutStroke.Transparency = 1
		bossCalloutScale.Scale = 1
	end

	local function showBossBeat(text: string)
		bossCallout.Text = text
		bossCallout.Visible = true
		bossCallout.Position = BOSS_CALLOUT_HOME
		bossCallout.Rotation = -16
		bossCallout.TextTransparency = 1
		bossCallout.TextStrokeTransparency = 1
		bossCalloutStroke.Transparency = 1
		bossCalloutScale.Scale = 3.2
		tween(
			bossCallout,
			TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ TextTransparency = 0, TextStrokeTransparency = 0.28, Rotation = 8 }
		)
		tween(
			bossCalloutStroke,
			TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Transparency = 0.15 }
		)
		tween(
			bossCalloutScale,
			TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
			{ Scale = 1 }
		)
	end

	local function playBossCallout(getElapsed: () -> number)
		bossCalloutToken += 1
		local token = bossCalloutToken
		-- 문구 시각은 서버 경과를 따르고, 효과음은 이 순간부터 클라이언트 시계로만 진행합니다.
		local bossSfx = {
			-- { Delay = 0, Key = "BossSpawned2" },
			-- { Delay = BossRules.CalloutStepSeconds, Key = "BossSpawned1" },
			{ Delay = BossRules.CalloutStepSeconds + 0.6, Key = "BossSpawned" },
		}
		for _, cue in bossSfx do
			local function playCue()
				if bossCalloutToken ~= token then
					return
				end
				SoundManager.playSfx(cue.Key)
			end
			if cue.Delay <= 0 then
				playCue()
			else
				task.delay(cue.Delay, playCue)
			end
		end
		task.spawn(function()
			local shown: string? = nil
			while bossCalloutToken == token do
				local text = BossRules.calloutText(getElapsed())
				if text == nil then
					if shown ~= "BOSS!" then
						return
					end
					tween(
						bossCallout,
						TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
						{ Position = UDim2.fromScale(0.5, -0.12), TextTransparency = 1, TextStrokeTransparency = 1 }
					)
					tween(
						bossCalloutStroke,
						TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
						{ Transparency = 1 }
					)
					if not waitIfBossCallout(token, 0.35) then
						return
					end
					if bossCalloutToken ~= token then
						return
					end
					bossCallout.Visible = false
					bossCallout.Text = ""
					bossCallout.Position = BOSS_CALLOUT_HOME
					return
				end
				if text ~= shown then
					shown = text
					showBossBeat(text)
				end
				task.wait()
			end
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

	local bottomUiVisible = true

	local function findTouchControl(name: string): GuiObject?
		local player = Players.LocalPlayer
		local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
		local touchGui = if playerGui ~= nil then playerGui:FindFirstChild("TouchGui") else nil
		local frame = if touchGui ~= nil then touchGui:FindFirstChild("TouchControlFrame") else nil
		local control = if frame ~= nil then frame:FindFirstChild(name) else nil
		if control ~= nil and control:IsA("GuiObject") and control.AbsoluteSize.X > 0 then
			return control
		end
		return nil
	end

	local function controlLimits(): (number, number)
		local width = screenGui.AbsoluteSize.X
		local height = screenGui.AbsoluteSize.Y
		if width < 1 then
			local viewport = getViewportSize()
			width = viewport.X
			height = viewport.Y
		end

		local left = SAFE_EDGE
		local right = math.max(left + 1, width - SAFE_EDGE)
		if not UserInputService.TouchEnabled then
			return left, right
		end

		local reserve = math.clamp(math.min(width, height) * 0.36, 124, 172)
		left = reserve
		right = width - reserve
		local jump = findTouchControl("JumpButton")
		if jump ~= nil then
			local jumpLeft = jump.AbsolutePosition.X - screenGui.AbsolutePosition.X
			right = math.min(right, jumpLeft - 8)
		end
		local stick = findTouchControl("DynamicThumbstickFrame") or findTouchControl("ThumbstickFrame")
		if stick ~= nil and stick.AbsoluteSize.X <= width * 0.34 then
			local stickRight = stick.AbsolutePosition.X - screenGui.AbsolutePosition.X + stick.AbsoluteSize.X
			local travel = math.max(8, stick.AbsoluteSize.X * 0.5)
			left = math.max(left, stickRight + travel)
		end
		if right - left < 180 then
			local mid = width / 2
			left = mid - 90
			right = mid + 90
		end
		return left, right
	end

	local preparedHudGui: Instance? = nil
	local function placeAura()
		local playerGui = screenGui.Parent
		if playerGui == nil then
			return
		end
		local hudGui = playerGui:FindFirstChild("HudGui")
		if hudGui == nil or not hudGui:IsA("ScreenGui") then
			return
		end

		hudGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
		hudGui.ClipToDeviceSafeArea = true
		hudGui.DisplayOrder = 21
		local right = hudGui:FindFirstChild("Right")
		if right == nil or not right:IsA("GuiObject") then
			return
		end

		if preparedHudGui ~= hudGui then
			preparedHudGui = hudGui
			local rightAspect = right:FindFirstChildOfClass("UIAspectRatioConstraint")
			if rightAspect ~= nil then
				rightAspect:Destroy()
			end
			local aura = right:FindFirstChild("Aura")
			if aura ~= nil and aura:IsA("GuiObject") then
				local auraAspect = aura:FindFirstChildOfClass("UIAspectRatioConstraint")
				if auraAspect ~= nil then
					auraAspect:Destroy()
				end
				aura.AnchorPoint = Vector2.new(0, 1)
				aura.Position = UDim2.new(0, 0, 1, 0)
				aura.Size = UDim2.fromScale(1, 1)
				local button = aura:FindFirstChildOfClass("ImageButton")
				if button ~= nil then
					button.BackgroundColor3 = Color3.fromRGB(118, 91, 159)
					button.BackgroundTransparency = 0
				end
			end
			local list = right:FindFirstChild("AuraList")
			if list ~= nil and list:IsA("GuiObject") then
				local listAspect = list:FindFirstChildOfClass("UIAspectRatioConstraint")
				if listAspect ~= nil then
					listAspect:Destroy()
				end
			end
		end

		local anchorSize = auraAnchor.AbsoluteSize
		if anchorSize.X < 1 or anchorSize.Y < 1 then
			right.Visible = bottomUiVisible
			return
		end

		local list = right:FindFirstChild("AuraList")
		if list ~= nil and list:IsA("GuiObject") then
			list.AnchorPoint = Vector2.new(1, 1)
			list.Position = UDim2.new(1, 0, 0, -6)
			list.Size = UDim2.fromOffset(anchorSize.X, anchorSize.Y * 4 + 8)
		end

		local origin = hudGui.AbsolutePosition
		local anchorPos = auraAnchor.AbsolutePosition
		right.AnchorPoint = Vector2.zero
		right.Position = UDim2.fromOffset(anchorPos.X - origin.X, anchorPos.Y - origin.Y)
		right.Size = UDim2.fromOffset(anchorSize.X, anchorSize.Y)
		right.Visible = bottomUiVisible
	end

	-- 카드는 정사각형 비율을 유지하고, 하단 그룹은 안전 영역 바로 위에 둡니다.
	local deckCardsVisible = true
	local function layoutTray()
		local viewport = getViewportSize()
		local baseScale = math.clamp(DesignViewport.getScale(viewport), 0.72, 1.2)
		local design = computeDesignTrayLayout()

		local function measure(scale: number)
			local function sx(pixels: number): number
				return math.max(1, math.floor(pixels * scale + 0.5))
			end

			local cardSize = math.max(1, sx(design.cardSize))
			local nextSize = math.max(1, math.floor(cardSize * 0.72 + 0.5))
			local upgradeSize = math.max(1, math.floor(cardSize * ENERGY_UPGRADE_SIZE_SCALE + 0.5))
			local gap = math.max(4, sx(8))
			local buttonGap = math.max(gap, math.floor(cardSize * DECK_BUTTON_GAP_SCALE + 0.5))
			local sideGap = math.max(1, math.floor(cardSize * SIDE_BUTTON_GAP_SCALE + 0.5))
			local energyHeight = math.clamp(math.floor(cardSize * 0.2 + 0.5), 18, 28)
			local pad = math.max(8, sx(10))
			local textSize = math.clamp(math.floor(energyHeight * 0.62 + 0.5), 12, 18)
			local upgradeWidth = math.max(upgradeSize, textSize * 7)
			local cardsWidth = cardSize * CARD_SLOT_COUNT + buttonGap * (CARD_SLOT_COUNT - 1)
			local centerWidth = nextSize + buttonGap + cardsWidth
			local showUpgrade = upgradeButton.Visible
			local contentWidth = centerWidth + sideGap + upgradeSize
			if showUpgrade then
				contentWidth += sideGap + upgradeSize
			end

			return {
				cardSize = cardSize,
				nextSize = nextSize,
				upgradeSize = upgradeSize,
				upgradeWidth = upgradeWidth,
				gap = gap,
				buttonGap = buttonGap,
				sideGap = sideGap,
				energyHeight = energyHeight,
				pad = pad,
				textSize = textSize,
				cardsWidth = cardsWidth,
				centerWidth = centerWidth,
				contentWidth = contentWidth,
				contentHeight = cardSize + gap + energyHeight,
				showUpgrade = showUpgrade,
			}
		end

		local natural = measure(baseScale)
		local leftLimit, rightLimit = controlLimits()
		local available = math.max(160, rightLimit - leftLimit)
		local fitted = baseScale
		local naturalWidth = natural.contentWidth + natural.pad * 2
		if naturalWidth > available then
			fitted = baseScale * (available / naturalWidth)
		end
		local fullMetrics = if math.abs(fitted - baseScale) < 1e-3 then natural else measure(fitted)
		local function bottomSize(value: number): number
			return math.max(1, math.floor(value * BOTTOM_GROUP_SCALE + 0.5))
		end
		layoutScale = fitted * BOTTOM_GROUP_SCALE

		local cardSize = bottomSize(fullMetrics.cardSize)
		local nextSize = bottomSize(fullMetrics.nextSize)
		local gap = bottomSize(fullMetrics.gap)
		local buttonGap = bottomSize(fullMetrics.buttonGap)
		local sideGap = math.max(1, math.floor(cardSize * SIDE_BUTTON_GAP_SCALE + 0.5))
		local energyHeight = bottomSize(fullMetrics.energyHeight)
		local pad = bottomSize(fullMetrics.pad)
		local textSize = bottomSize(fullMetrics.textSize)
		local upgradeSize = bottomSize(fullMetrics.upgradeSize)
		local cardsWidth = cardSize * CARD_SLOT_COUNT + buttonGap * (CARD_SLOT_COUNT - 1)
		local centerWidth = nextSize + buttonGap + cardsWidth
		local innerHeight = cardSize + gap + energyHeight
		local panelWidth = centerWidth + pad * 2
		local panelHeight = innerHeight + pad * 2
		local showUpgrade = fullMetrics.showUpgrade
		local groupWidth = panelWidth + sideGap + upgradeSize
		if showUpgrade then
			groupWidth += sideGap + upgradeSize
		end
		local sideDrop = pad + energyHeight + gap
		deckLayout.Padding = UDim.new(0, sideGap)
		cardsRowLayout.Padding = UDim.new(0, buttonGap)
		cardsLayout.Padding = UDim.new(0, buttonGap)
		trayPadding.PaddingTop = UDim.new(0, pad)
		trayPadding.PaddingBottom = UDim.new(0, pad)
		trayPadding.PaddingLeft = UDim.new(0, pad)
		trayPadding.PaddingRight = UDim.new(0, pad)

		nextCard.Button.Size = UDim2.fromOffset(nextSize, nextSize)
		setDesignStroke(nextCard.CostBadge, COST_STROKE_THICKNESS)
		setTextBounds(nextCard.CostLabel, 10, 22)
		setTextBounds(nextCard.EmptyLabel, 10, 18)
		for index, card in cards do
			local slot = cardSlots[index]
			slot.Size = UDim2.fromOffset(cardSize, cardSize)
			card.Button.Size = UDim2.fromScale(1, 1)
			setDesignStroke(card.CostBadge, COST_STROKE_THICKNESS)
			setTextBounds(card.CostLabel, 10, 22)
			setTextBounds(card.EmptyLabel, 10, 18)
		end

		upgradeColumn.Visible = showUpgrade
		upgradeColumn.Size = UDim2.fromOffset(upgradeSize, panelHeight)
		upgradeButton.Size = UDim2.fromOffset(upgradeSize, upgradeSize)
		upgradeButton.Position = UDim2.new(0.5, 0, 1, -sideDrop)

		nextCard.Button.Visible = deckCardsVisible
		nextCaption.Visible = deckCardsVisible
		-- 가로·세로 중 하나라도 1920×1080 이상이면 확대된 Next 의 70%입니다.
		-- 높이만 상단바로 조금 줄어도 작은 화면 공식을 쓰지 않습니다.
		local resolutionScale = DesignViewport.getScale(viewport)
		local designCaptionSize = NEXT_CAPTION_TEXT_MAX * NEXT_CAPTION_TEXT_SCALE
		local highResolution = viewport.X >= DesignViewport.Size.X or viewport.Y >= DesignViewport.Size.Y
		local nextCaptionSize = if highResolution
			then math.max(1, math.floor(NEXT_CAPTION_REFERENCE_SIZE * math.max(resolutionScale, 1) * NEXT_CAPTION_LARGE_SCALE + 0.5))
			else math.max(1, math.floor(designCaptionSize * resolutionScale + 0.5))
		nextCaption.TextScaled = false
		nextCaption.TextSize = nextCaptionSize
		local captionGap = math.max(14, cardSize - nextSize)
		nextCaption.Size = UDim2.fromOffset(nextSize + 8, math.max(captionGap, math.ceil(nextCaptionSize)))
		nextCaption.Position = UDim2.new(0.5, 0, 0, captionGap)
		nextSpacer.Visible = deckCardsVisible
		nextSpacer.Size = UDim2.fromOffset(nextSize, cardSize)

		energyCaptionLabel.Visible = false
		energyCurrentLabel.AnchorPoint = Vector2.new(0.5, 0.5)
		energyCurrentLabel.Position = UDim2.fromScale(0.5, 0.5)
		energyCurrentLabel.Size = UDim2.fromScale(1, 1)
		energyCurrentLabel.TextSize = textSize
		energyCurrentLabel.TextXAlignment = Enum.TextXAlignment.Center
		energyCurrentLabel.TextYAlignment = Enum.TextYAlignment.Center
		local track = energyRow:FindFirstChild("Track")
		if track ~= nil and track:IsA("GuiObject") then
			track.AnchorPoint = Vector2.new(0.5, 0.5)
			track.Position = UDim2.fromScale(0.5, 0.5)
			track.Size = UDim2.fromScale(1, 1)
		end
		local outline = energyRow:FindFirstChild("Outline")
		if outline ~= nil and outline:IsA("GuiObject") then
			outline.AnchorPoint = Vector2.new(0.5, 0.5)
			outline.Position = UDim2.fromScale(0.5, 0.5)
			outline.Size = UDim2.fromScale(1, 1)
			setDesignStroke(outline, ENERGY_OUTLINE_THICKNESS)
		end

		nextSpacer.Size = UDim2.fromOffset(nextSize, cardSize)
		cardsColumn.Size = UDim2.fromOffset(cardsWidth, cardSize)
		cardsRow.Size = UDim2.fromOffset(centerWidth, cardSize)
		centerColumn.Size = UDim2.fromOffset(panelWidth, panelHeight)
		energyRow.Size = UDim2.fromOffset(centerWidth, energyHeight)
		energySection.Size = UDim2.fromOffset(centerWidth, energyHeight)
		auraColumn.Size = UDim2.fromOffset(upgradeSize, panelHeight)
		auraAnchor.Size = UDim2.fromOffset(upgradeSize, upgradeSize)
		auraAnchor.AnchorPoint = Vector2.new(0.5, 1)
		auraAnchor.Position = UDim2.new(0.5, 0, 1, -sideDrop)
		deckRow.Size = UDim2.fromOffset(groupWidth, panelHeight)
		tray.Size = UDim2.fromOffset(groupWidth, panelHeight)
		local mid = math.floor((leftLimit + rightLimit) * 0.5 + 0.5)
		tray.Position = UDim2.new(0, mid, 1, -SAFE_EDGE)

		refreshSelection()
		task.defer(placeAura)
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
	local playerGui = screenGui.Parent
	if playerGui ~= nil then
		playerGui.ChildAdded:Connect(function(child)
			if child.Name == "TouchGui" or child.Name == "HudGui" then
				task.defer(layoutViewport)
				task.delay(1, layoutViewport)
			end
		end)
	end
	local player = Players.LocalPlayer
	if player ~= nil then
		player.CharacterAdded:Connect(function()
			task.defer(layoutViewport)
		end)
	end
	task.delay(1, layoutViewport)
	local selectedIndex: number? = nil
	local cardActivated: ((number) -> ())? = nil
	local cardPressed: ((number, InputObject) -> ())? = nil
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
	local availableButtonPulseScale = SummonFeedbackData.getAvailableButtonPulseScale()
	local PULSE_GROW_SECONDS = 0.08
	local PULSE_SETTLE_SECONDS = 0.1
	local SUMMON_PRESS_SECONDS = 0.1
	local SUMMON_PRESS_SCALE = 0.8
	-- 한 칸이 찼을 때 게이지가 그 값보다 0.1칸만 넘었다가 돌아옵니다.
	local ENERGY_FILL_BUMP = 0.1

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
		fillScale.Scale = 1
		energyFillBump.Value = 0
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

	local function slotForScale(scaleObject: UIScale): Frame?
		for index, cardScale in cardScales do
			if cardScale == scaleObject then
				return cardSlots[index]
			end
		end
		return nil
	end

	local function raiseSlot(scaleObject: UIScale)
		local slot = slotForScale(scaleObject)
		if slot ~= nil then
			slot.ZIndex = 5
		end
	end

	local function restoreSlot(scaleObject: UIScale, token: number)
		if scaleTweenTokens[scaleObject] ~= token then
			return
		end
		scaleObject.Scale = 1
		local slot = slotForScale(scaleObject)
		if slot ~= nil then
			slot.ZIndex = 1
		end
	end

	local function pulseScale(scaleObject: UIScale, peak: number)
		cancelScaleTweens(scaleObject)
		local token = scaleTweenTokens[scaleObject]
		local tweens: { Tween } = {}
		scaleTweens[scaleObject] = tweens
		raiseSlot(scaleObject)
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
			settle.Completed:Connect(function(settleState: Enum.PlaybackState)
				if settleState ~= Enum.PlaybackState.Completed then
					return
				end
				restoreSlot(scaleObject, token)
			end)
			settle:Play()
		end)
		grow:Play()
	end

	local function playSummonPressScale(scaleObject: UIScale)
		cancelScaleTweens(scaleObject)
		local token = scaleTweenTokens[scaleObject]
		local tweens: { Tween } = {}
		scaleTweens[scaleObject] = tweens
		raiseSlot(scaleObject)
		local half = SUMMON_PRESS_SECONDS * 0.5
		local shrink = TweenService:Create(
			scaleObject,
			TweenInfo.new(half, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Scale = SUMMON_PRESS_SCALE }
		)
		table.insert(tweens, shrink)
		shrink.Completed:Connect(function(playbackState: Enum.PlaybackState)
			if scaleTweenTokens[scaleObject] ~= token or playbackState ~= Enum.PlaybackState.Completed then
				return
			end

			local restore = TweenService:Create(
				scaleObject,
				TweenInfo.new(half, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Scale = 1 }
			)
			table.insert(tweens, restore)
			restore.Completed:Connect(function(restoreState: Enum.PlaybackState)
				if restoreState ~= Enum.PlaybackState.Completed then
					return
				end
				restoreSlot(scaleObject, token)
			end)
			restore:Play()
		end)
		shrink:Play()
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
		local shownEnergy = displayedOwnedEnergy + energyFillBump.Value
		local ownedRatio = math.clamp(shownEnergy / maxEnergy, 0, 1)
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
		placeAura()
	end

	local function refreshInputEnabled()
		for index, card in cards do
			card.Button.Active = false
			card.Button.Interactable = false
			cardSlots[index].Active = inputEnabled and slotSummonable[index] == true
		end

		local upgradeEnabled = inputEnabled and upgradeAvailable and upgradeAffordable
		upgradeButton.Active = upgradeEnabled
		upgradeButton.Interactable = upgradeEnabled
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

	for index, _card in cards do
		cardSlots[index].InputBegan:Connect(function(input: InputObject)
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
		setCaptions = function(nextCaptionText: string, energyLabelText: string, _upgradeCaptionText: string)
			nextCaption.Text = nextCaptionText
			energyCaptionLabel.Text = energyLabelText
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
			energyCurrentLabel.Text = string.format("%d / %d", math.floor(clampedCurrent + 0.001), clampedMax)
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
		setSlotLocked = function(index: number, locked: boolean, caption: string)
			local widgets = cards[index]
			if widgets == nil then
				return
			end
			widgets.LockIcon.Visible = locked
			widgets.LockIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			widgets.LockIcon.Position = UDim2.fromScale(0.5, 0.5)
			if not locked then
				return
			end
			UnitTemplateUtil.clearSlot(widgets.Button)
			widgets.UnitCard = nil
			widgets.Portrait.Visible = false
			widgets.CostBadge.Visible = false
			widgets.EmptyLabel.Visible = false
			widgets.EmptyLabel.Text = ""
			widgets.Button.BackgroundColor3 = COLOR.CardEmpty
			widgets.Button.BackgroundTransparency = 0.05
		end,
		setNextLocked = function(locked: boolean, caption: string)
			nextCard.LockIcon.Visible = locked
			if not locked then
				return
			end
			UnitTemplateUtil.clearSlot(nextCard.Button)
			nextCard.UnitCard = nil
			nextCard.Portrait.Visible = false
			nextCard.CostBadge.Visible = false
			nextCard.EmptyLabel.Visible = caption ~= ""
			nextCard.EmptyLabel.Text = caption
			nextCard.EmptyLabel.AnchorPoint = Vector2.new(0.5, 1)
			nextCard.EmptyLabel.Position = UDim2.new(0.5, 0, 1, -2)
			nextCard.EmptyLabel.Size = UDim2.new(1, -6, 0.46, 0)
			nextCard.Button.BackgroundColor3 = COLOR.CardEmpty
			nextCard.Button.BackgroundTransparency = 0.05
		end,
		setSelectedIndex = function(index: number?)
			selectedIndex = index
			refreshSelection()
		end,
		setDeckCardsVisible = function(isVisible: boolean)
			deckCardsVisible = isVisible
			nextSpacer.Visible = isVisible
			nextCard.Button.Visible = isVisible
			nextCaption.Visible = isVisible
			cardsColumn.Visible = isVisible
		end,
		onCardActivated = function(callback: (number) -> ())
			cardActivated = callback
		end,
		onCardPressed = function(callback: (number, InputObject) -> ())
			cardPressed = callback
		end,
		setEnergyUpgrade = function(cost: number, affordable: boolean, charge: boolean?)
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
				UnitTemplateUtil.setChargeSuppressed(upgradeCard, charge == false)
				UnitTemplateUtil.applyAffordable(upgradeCard, affordable)
			end
			refreshInputEnabled()
			layoutTray()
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
			layoutTray()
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
				layoutTray()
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

			pulseGauge(fillScale)
		end,
		pulseEnergyLabel = function()
			energyPulseToken += 1
			local token = energyPulseToken
			stopEnergyPulse()
			energyFillBump.Value = 0
			local grow = TweenService:Create(
				energyFillBump,
				TweenInfo.new(PULSE_GROW_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Value = ENERGY_FILL_BUMP }
			)
			table.insert(energyPulseTweens, grow)
			grow.Completed:Connect(function(playbackState: Enum.PlaybackState)
				if token ~= energyPulseToken or playbackState ~= Enum.PlaybackState.Completed then
					return
				end

				local settle = TweenService:Create(
					energyFillBump,
					TweenInfo.new(PULSE_SETTLE_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
					{ Value = 0 }
				)
				table.insert(energyPulseTweens, settle)
				settle.Completed:Connect(function()
					if token ~= energyPulseToken then
						return
					end
					energyFillBump.Value = 0
				end)
				settle:Play()
			end)
			grow:Play()
		end,
		pulseSummonCard = function(index: number)
			local cardScale: UIScale? = cardScales[index]
			if cardScale == nil then
				return
			end

			pulseScale(cardScale, availableButtonPulseScale)
		end,
		playSummonPress = function(index: number)
			local cardScale: UIScale? = cardScales[index]
			if cardScale == nil then
				return
			end

			playSummonPressScale(cardScale)
		end,
		playUpgradePress = function()
			if not upgradeButton.Visible then
				return
			end

			playSummonPressScale(upgradeScale)
		end,
		emphasizeHotkeyBadges = function()
			for _, badge in hotkeyBadges do
				HotkeyBadge.emphasize(badge)
			end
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
		getCardButton = function(index: number): GuiButton?
			local widgets = cards[index]
			if widgets == nil or not bottomUiVisible or not cardsColumn.Visible or not tray.Visible then
				return nil
			end

			local button = widgets.Button
			if not button.Visible or button.AbsoluteSize.X < 2 or button.AbsoluteSize.Y < 2 then
				return nil
			end

			local gui = button:FindFirstAncestorWhichIsA("ScreenGui")
			if gui == nil or not gui.Enabled then
				return nil
			end

			return button
		end,
		isKickoffVisible = function(): boolean
			return kickoffOverlay.Visible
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
		playBossCallout = playBossCallout,
		hideBossCallout = hideBossCallout,
		destroy = function()
			kickoffToken += 1
			bossCalloutToken += 1
			cancelSummonMoves()
			disconnectHotkeys()
			energyFillHeartbeat:Disconnect()
			screenGui:Destroy()
		end,
	}

	return hud
end

return HudBuilder
