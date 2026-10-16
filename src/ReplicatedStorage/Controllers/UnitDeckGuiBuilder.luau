--!strict
--[[
	UnitDeckGuiBuilder (Client)
	역할: 유닛·덱 화면의 GuiObject 트리를 만듭니다.
	      치수는 UnitDeckGuiLayout 의 디자인 단위만 쓰며, 높이가 바뀌는 영역은 UnitDeckGuiLayout.apply 가 정합니다.
	      컬렉션·덱 슬롯 안의 유닛 카드는 공용 UnitTemplate 을 호출자가 SlotHost 에 복제해 넣습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local ItemIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("ItemIconUtil"))
local Layout = require(script.Parent:WaitForChild("UnitDeckGuiLayout"))

export type CollectionCardRefs = {
	Button: TextButton,
	Stroke: UIStroke,
	SlotHost: Frame,
	Footer: Frame,
	FragmentIcon: ImageLabel,
	CountLabel: TextLabel,
	GaugeFill: Frame,
	StatusIcon: ImageLabel,
}

export type DeckSlotRefs = {
	Button: TextButton,
	Stroke: UIStroke,
	SlotHost: Frame,
}

export type StatCellRefs = {
	Icon: ImageLabel,
	Value: TextLabel,
}

export type UnitDeckGuiRefs = {
	ScreenGui: ScreenGui,
	DimGui: ScreenGui,
	SafeRoot: Frame,
	Panel: Frame,
	PanelScale: UIScale,
	Body: Frame,
	LeftColumn: Frame,
	RightColumn: Frame,
	TitleLabel: TextLabel,
	GoldIcon: ImageLabel,
	GoldAmount: TextLabel,
	CloseButton: TextButton,
	FilterButtons: { TextButton },
	SortButton: TextButton,
	Collection: ScrollingFrame,
	DeckLabel: TextLabel,
	DeckCount: TextLabel,
	DeckSlots: { DeckSlotRefs },
	PortraitPanel: Frame,
	PortraitImage: ImageLabel,
	PortraitStroke: UIStroke,
	NameLabel: TextLabel,
	LevelLabel: TextLabel,
	GradeLabel: TextLabel,
	ElementIcon: ImageLabel,
	ElementName: TextLabel,
	ElementInfoButton: TextButton,
	FragmentIcon: ImageLabel,
	FragmentGaugeFill: Frame,
	FragmentCount: TextLabel,
	StatCells: { StatCellRefs },
	LevelUpButton: TextButton,
	LevelUpLabel: TextLabel,
	LevelUpPrice: TextLabel,
	EquipButton: TextButton,
}

local COLOR = ColorConstants.Hud
local TEXT_STROKE_COLOR = Color3.fromRGB(16, 12, 26)
local PANEL_INNER_COLOR = Color3.fromRGB(41, 33, 58)
local PORTRAIT_FOCUS_Y = 0.3
local SCREEN_GUI_NAME = "UnitDeckGui"
local DIM_GUI_NAME = "UnitDeckDimGui"
local DISPLAY_ORDER = 21

local ITEM_ID_GOLD = 1
local ITEM_ID_CLOSE = 10050
local ITEM_ID_INFO = 10056
local ITEM_ID_FRAGMENT = 10041
local STAT_ITEM_IDS = { 10023, 10024, 10025, 10026, 10027, 10028 }

local UnitDeckGuiBuilder = {}

local function corner(parent: Instance, radius: number)
	local uiCorner = Instance.new("UICorner")
	uiCorner.CornerRadius = UDim.new(0, radius)
	uiCorner.Parent = parent
end

local function outline(parent: Instance, color: Color3, thickness: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Parent = parent
	return stroke
end

local function textStroke(parent: Instance)
	if parent:FindFirstChild("TextStroke") ~= nil then
		return
	end
	local stroke = Instance.new("UIStroke")
	stroke.Name = "TextStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Color = TEXT_STROKE_COLOR
	stroke.Thickness = 1
	stroke.Transparency = 0.35
	stroke.LineJoinMode = Enum.LineJoinMode.Round
	stroke.Parent = parent
end

local function frame(parent: Instance, name: string, position: UDim2, size: UDim2, color: Color3?): Frame
	local item = Instance.new("Frame")
	item.Name = name
	item.BorderSizePixel = 0
	item.Position = position
	item.Size = size
	if color ~= nil then
		item.BackgroundColor3 = color
		item.BackgroundTransparency = 0
	else
		item.BackgroundTransparency = 1
	end
	item.Parent = parent
	return item
end

local function label(
	parent: Instance,
	name: string,
	position: UDim2,
	size: UDim2,
	textSize: number,
	xAlign: Enum.TextXAlignment
): TextLabel
	local textLabel = Instance.new("TextLabel")
	textLabel.Name = name
	textLabel.BackgroundTransparency = 1
	textLabel.Position = position
	textLabel.Size = size
	textLabel.Font = Enum.Font.GothamBold
	textLabel.TextSize = textSize
	textLabel.TextScaled = false
	textLabel.TextWrapped = false
	textLabel.TextTruncate = Enum.TextTruncate.AtEnd
	textLabel.TextColor3 = COLOR.Text
	textLabel.TextXAlignment = xAlign
	textLabel.TextYAlignment = Enum.TextYAlignment.Center
	textLabel.Text = ""
	textStroke(textLabel)
	textLabel.Parent = parent
	return textLabel
end

local function button(parent: Instance, name: string, position: UDim2, size: UDim2, color: Color3): TextButton
	local textButton = Instance.new("TextButton")
	textButton.Name = name
	textButton.AutoButtonColor = false
	textButton.BorderSizePixel = 0
	textButton.BackgroundColor3 = color
	textButton.Position = position
	textButton.Size = size
	textButton.Font = Enum.Font.GothamBold
	textButton.TextSize = Layout.TEXT_SMALL
	textButton.TextScaled = false
	textButton.TextTruncate = Enum.TextTruncate.AtEnd
	textButton.TextColor3 = COLOR.Text
	textButton.Text = ""
	textButton.Selectable = false
	textStroke(textButton)
	corner(textButton, 6)
	textButton.Parent = parent
	return textButton
end

local function icon(parent: Instance, name: string, position: UDim2, size: number, itemId: number?): ImageLabel
	local image = Instance.new("ImageLabel")
	image.Name = name
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.Position = position
	image.Size = UDim2.fromOffset(size, size)
	image.ScaleType = Enum.ScaleType.Fit
	image.Parent = parent
	if itemId ~= nil then
		ItemIconUtil.apply(image, itemId)
	end
	return image
end

local function listLayout(parent: Instance, direction: Enum.FillDirection, padding: number): UIListLayout
	local list = Instance.new("UIListLayout")
	list.FillDirection = direction
	list.Padding = UDim.new(0, padding)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = parent
	return list
end

local function gauge(parent: Instance, position: UDim2, size: UDim2): Frame
	local track = frame(parent, "Gauge", position, size, COLOR.EnergyEmpty)
	corner(track, 2)
	local fill = frame(track, "Fill", UDim2.fromOffset(0, 0), UDim2.fromScale(0, 1), COLOR.EnergyFill)
	corner(fill, 2)
	return fill
end

local function buildHeader(panel: Frame): (TextLabel, ImageLabel, TextLabel, TextButton)
	local header = frame(
		panel,
		"Header",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.DESIGN_WIDTH, Layout.HEADER_HEIGHT)
	)
	local title = label(
		header,
		"Title",
		UDim2.fromOffset(12, 0),
		UDim2.fromOffset(300, Layout.HEADER_HEIGHT),
		Layout.TEXT_TITLE,
		Enum.TextXAlignment.Left
	)

	local closeSize = Layout.HEADER_HEIGHT
	local close = button(
		header,
		"CloseButton",
		UDim2.fromOffset(Layout.DESIGN_WIDTH - closeSize, 0),
		UDim2.fromOffset(closeSize, closeSize),
		PANEL_INNER_COLOR
	)
	icon(close, "Icon", UDim2.fromOffset(7, 7), closeSize - 14, ITEM_ID_CLOSE)

	local chipWidth = 120
	local chip = frame(
		header,
		"Currency",
		UDim2.fromOffset(Layout.DESIGN_WIDTH - closeSize - 8 - chipWidth, 4),
		UDim2.fromOffset(chipWidth, Layout.HEADER_HEIGHT - 8),
		PANEL_INNER_COLOR
	)
	corner(chip, 13)
	local goldIcon = icon(chip, "GoldIcon", UDim2.fromOffset(4, 3), 20, ITEM_ID_GOLD)
	local goldAmount = label(
		chip,
		"Amount",
		UDim2.fromOffset(28, 0),
		UDim2.fromOffset(chipWidth - 36, Layout.HEADER_HEIGHT - 8),
		Layout.TEXT_BODY,
		Enum.TextXAlignment.Right
	)
	return title, goldIcon, goldAmount, close
end

local function buildFilterRow(left: Frame): ({ TextButton }, TextButton)
	local row = frame(
		left,
		"FilterRow",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.LEFT_WIDTH, Layout.FILTER_HEIGHT)
	)
	row.LayoutOrder = 1
	listLayout(row, Enum.FillDirection.Horizontal, Layout.STACK_GAP)
	local filters: { TextButton } = {}
	for index = 1, 3 do
		local filterButton = button(
			row,
			`Filter_{index}`,
			UDim2.fromOffset(0, 0),
			UDim2.fromOffset(Layout.FILTER_WIDTH, Layout.FILTER_HEIGHT),
			PANEL_INNER_COLOR
		)
		filterButton.LayoutOrder = index
		table.insert(filters, filterButton)
	end
	local sortButton = button(
		row,
		"SortButton",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.SORT_WIDTH, Layout.FILTER_HEIGHT),
		PANEL_INNER_COLOR
	)
	sortButton.LayoutOrder = 4
	return filters, sortButton
end

local function buildCollection(left: Frame): ScrollingFrame
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Collection"
	scroll.LayoutOrder = 2
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Size = UDim2.fromOffset(Layout.LEFT_WIDTH, Layout.collectionHeight(Layout.MIN_HEIGHT))
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = Layout.SCROLL_BAR
	scroll.ScrollBarImageColor3 = COLOR.TrayStroke
	scroll.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.None
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.ElasticBehavior = Enum.ElasticBehavior.Never
	scroll.Selectable = false
	scroll.Parent = left

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, Layout.GRID_PAD)
	padding.PaddingBottom = UDim.new(0, Layout.GRID_PAD)
	padding.Parent = scroll

	local grid = Instance.new("UIGridLayout")
	grid.CellSize = UDim2.fromOffset(Layout.CARD_WIDTH, Layout.CARD_HEIGHT)
	grid.CellPadding = UDim2.fromOffset(Layout.GRID_GAP, Layout.GRID_GAP)
	grid.FillDirection = Enum.FillDirection.Horizontal
	grid.FillDirectionMaxCells = Layout.COLUMNS
	grid.HorizontalAlignment = Enum.HorizontalAlignment.Center
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.Parent = scroll
	return scroll
end

local function buildDeckBlock(left: Frame): (TextLabel, TextLabel, { DeckSlotRefs })
	local block = frame(
		left,
		"DeckBlock",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.LEFT_WIDTH, Layout.DECK_BLOCK_HEIGHT)
	)
	block.LayoutOrder = 3
	local deckLabel = label(
		block,
		"DeckLabel",
		UDim2.fromOffset(2, 0),
		UDim2.fromOffset(240, Layout.DECK_LABEL_HEIGHT),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	local deckCount = label(
		block,
		"DeckCount",
		UDim2.fromOffset(Layout.LEFT_WIDTH - 82, 0),
		UDim2.fromOffset(80, Layout.DECK_LABEL_HEIGHT),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Right
	)

	local slotRow = frame(
		block,
		"SlotRow",
		UDim2.fromOffset(0, Layout.DECK_BLOCK_HEIGHT - Layout.DECK_SLOT_SIZE),
		UDim2.fromOffset(Layout.LEFT_WIDTH, Layout.DECK_SLOT_SIZE)
	)
	local rowList = listLayout(slotRow, Enum.FillDirection.Horizontal, Layout.DECK_SLOT_GAP)
	rowList.HorizontalAlignment = Enum.HorizontalAlignment.Center

	local slots: { DeckSlotRefs } = {}
	for index = 1, Layout.DECK_SLOT_COUNT do
		local slotButton = Instance.new("TextButton")
		slotButton.Name = `Slot_{index}`
		slotButton.LayoutOrder = index
		slotButton.AutoButtonColor = false
		slotButton.BorderSizePixel = 0
		slotButton.BackgroundColor3 = COLOR.CardEmpty
		slotButton.Size = UDim2.fromOffset(Layout.DECK_SLOT_SIZE, Layout.DECK_SLOT_SIZE)
		slotButton.Text = ""
		slotButton.Selectable = false
		corner(slotButton, 6)
		local slotStroke = outline(slotButton, COLOR.CardIdleStroke, 1)
		slotButton.Parent = slotRow
		local host = frame(
			slotButton,
			"SlotHost",
			UDim2.fromOffset(0, 0),
			UDim2.fromScale(1, 1)
		)
		table.insert(slots, { Button = slotButton, Stroke = slotStroke, SlotHost = host })
	end
	return deckLabel, deckCount, slots
end

local function buildPortraitPanel(right: Frame): (Frame, ImageLabel, UIStroke, TextLabel, TextLabel, TextLabel)
	local panel = frame(
		right,
		"PortraitPanel",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH, Layout.portraitHeight(Layout.MIN_HEIGHT)),
		PANEL_INNER_COLOR
	)
	panel.LayoutOrder = 1
	panel.ClipsDescendants = true
	corner(panel, 8)
	local stroke = outline(panel, COLOR.CardIdleStroke, 2)

	-- Frame.ClipsDescendants 는 UICorner 둥근 모서리로 자르지 않아 CanvasGroup 으로 잘라 냅니다.
	local clip = Instance.new("CanvasGroup")
	clip.Name = "PortraitClip"
	clip.BackgroundTransparency = 1
	clip.BorderSizePixel = 0
	clip.Size = UDim2.fromScale(1, 1)
	clip.ZIndex = 1
	clip.Parent = panel
	corner(clip, 8)

	local image = Instance.new("ImageLabel")
	image.Name = "Portrait"
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	-- 패널 너비 크기의 정사각형을 잘라 보여 줍니다. 얼굴이 이미지 상단 쪽에 있어 위쪽 30% 지점을 기준으로 맞춥니다.
	image.AnchorPoint = Vector2.new(0.5, PORTRAIT_FOCUS_Y)
	image.Position = UDim2.fromScale(0.5, PORTRAIT_FOCUS_Y)
	image.Size = UDim2.fromOffset(Layout.RIGHT_WIDTH, Layout.RIGHT_WIDTH)
	image.ScaleType = Enum.ScaleType.Stretch
	image.ZIndex = 1
	image.Parent = clip

	local shade = Instance.new("Frame")
	shade.Name = "PortraitShade"
	shade.BackgroundColor3 = TEXT_STROKE_COLOR
	shade.BorderSizePixel = 0
	shade.Size = UDim2.fromScale(1, 1)
	shade.ZIndex = 2
	shade.Parent = clip
	local shadeGradient = Instance.new("UIGradient")
	shadeGradient.Rotation = 90
	shadeGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.45),
		NumberSequenceKeypoint.new(0.3, 1),
		NumberSequenceKeypoint.new(0.6, 1),
		NumberSequenceKeypoint.new(1, 0.2),
	})
	shadeGradient.Parent = shade

	local name = label(
		panel,
		"Name",
		UDim2.fromOffset(8, 4),
		UDim2.fromOffset(150, 20),
		Layout.TEXT_BODY,
		Enum.TextXAlignment.Left
	)
	name.ZIndex = 3
	local level = label(
		panel,
		"Level",
		UDim2.fromOffset(Layout.RIGHT_WIDTH - 78, 4),
		UDim2.fromOffset(70, 20),
		Layout.TEXT_BODY,
		Enum.TextXAlignment.Right
	)
	level.ZIndex = 3
	local grade = label(
		panel,
		"Grade",
		UDim2.new(0, 8, 1, -22),
		UDim2.fromOffset(120, 18),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	grade.ZIndex = 3
	return panel, image, stroke, name, level, grade
end

local function buildElementRow(right: Frame): (ImageLabel, TextLabel, TextButton)
	local row = frame(
		right,
		"ElementRow",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH, Layout.ELEMENT_HEIGHT),
		PANEL_INNER_COLOR
	)
	row.LayoutOrder = 2
	corner(row, 6)
	local elementIcon = icon(row, "ElementIcon", UDim2.fromOffset(4, 2), 20, nil)
	local elementName = label(
		row,
		"ElementName",
		UDim2.fromOffset(28, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH - 60, Layout.ELEMENT_HEIGHT),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	local infoButton = button(
		row,
		"InfoButton",
		UDim2.fromOffset(Layout.RIGHT_WIDTH - Layout.ELEMENT_HEIGHT, 0),
		UDim2.fromOffset(Layout.ELEMENT_HEIGHT, Layout.ELEMENT_HEIGHT),
		COLOR.TrayStroke
	)
	icon(infoButton, "Icon", UDim2.fromOffset(4, 4), Layout.ELEMENT_HEIGHT - 8, ITEM_ID_INFO)
	return elementIcon, elementName, infoButton
end

local function buildFragmentRow(right: Frame): (ImageLabel, Frame, TextLabel)
	local row = frame(
		right,
		"FragmentRow",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH, Layout.FRAGMENT_HEIGHT)
	)
	row.LayoutOrder = 3
	local fragmentIcon = icon(row, "FragmentIcon", UDim2.fromOffset(2, 1), 18, ITEM_ID_FRAGMENT)
	local fill = gauge(row, UDim2.fromOffset(24, 7), UDim2.fromOffset(Layout.RIGHT_WIDTH - 24 - 74, 6))
	local count = label(
		row,
		"Count",
		UDim2.fromOffset(Layout.RIGHT_WIDTH - 70, 0),
		UDim2.fromOffset(70, Layout.FRAGMENT_HEIGHT),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Right
	)
	return fragmentIcon, fill, count
end

local function buildStats(right: Frame): { StatCellRefs }
	local grid = frame(
		right,
		"Stats",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH, Layout.STATS_HEIGHT)
	)
	grid.LayoutOrder = 4
	local cellWidth = (Layout.RIGHT_WIDTH - Layout.STACK_GAP) / 2
	local layout = Instance.new("UIGridLayout")
	layout.CellSize = UDim2.fromOffset(cellWidth, Layout.STAT_ROW_HEIGHT)
	layout.CellPadding = UDim2.fromOffset(Layout.STACK_GAP, Layout.STAT_GAP)
	layout.FillDirectionMaxCells = 2
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = grid

	local cells: { StatCellRefs } = {}
	for index, itemId in STAT_ITEM_IDS do
		local cell = frame(grid, `Stat_{index}`, UDim2.fromOffset(0, 0), UDim2.fromOffset(0, 0), PANEL_INNER_COLOR)
		cell.LayoutOrder = index
		corner(cell, 4)
		local statIcon = icon(cell, "Icon", UDim2.fromOffset(3, 3), Layout.STAT_ROW_HEIGHT - 6, itemId)
		local value = label(
			cell,
			"Value",
			UDim2.fromOffset(Layout.STAT_ROW_HEIGHT, 0),
			UDim2.fromOffset(cellWidth - Layout.STAT_ROW_HEIGHT - 4, Layout.STAT_ROW_HEIGHT),
			Layout.TEXT_SMALL,
			Enum.TextXAlignment.Left
		)
		value.RichText = true
		table.insert(cells, { Icon = statIcon, Value = value })
	end
	return cells
end

local function buildButtons(right: Frame): (TextButton, TextLabel, TextLabel, TextButton)
	local row = frame(
		right,
		"Buttons",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH, Layout.BUTTON_HEIGHT)
	)
	row.LayoutOrder = 5
	local levelUpWidth = 140
	local levelUp = button(
		row,
		"LevelUpButton",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(levelUpWidth, Layout.BUTTON_HEIGHT),
		COLOR.Cost
	)
	local levelUpLabel = label(
		levelUp,
		"Label",
		UDim2.fromOffset(4, 2),
		UDim2.fromOffset(levelUpWidth - 8, 16),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Center
	)
	local levelUpPrice = label(
		levelUp,
		"Price",
		UDim2.fromOffset(4, 18),
		UDim2.fromOffset(levelUpWidth - 8, 16),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Center
	)
	local equip = button(
		row,
		"EquipButton",
		UDim2.fromOffset(levelUpWidth + Layout.STACK_GAP, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH - levelUpWidth - Layout.STACK_GAP, Layout.BUTTON_HEIGHT),
		COLOR.TrayStroke
	)
	equip.TextSize = Layout.TEXT_BODY
	return levelUp, levelUpLabel, levelUpPrice, equip
end

function UnitDeckGuiBuilder.applyTextStroke(target: TextLabel)
	textStroke(target)
end

function UnitDeckGuiBuilder.createCollectionCard(parent: Instance, order: number): CollectionCardRefs
	local card = Instance.new("TextButton")
	card.Name = `Card_{order}`
	card.LayoutOrder = order
	card.AutoButtonColor = false
	card.BorderSizePixel = 0
	card.BackgroundColor3 = COLOR.Card
	card.Text = ""
	card.Selectable = false
	corner(card, 6)
	local cardStroke = outline(card, COLOR.CardIdleStroke, 1)

	local pad = Layout.CARD_PAD
	local slotHost = frame(
		card,
		"SlotHost",
		UDim2.fromOffset(pad, pad),
		UDim2.fromOffset(Layout.TEMPLATE_SIZE, Layout.TEMPLATE_SIZE)
	)
	local footerY = pad + Layout.TEMPLATE_SIZE + 2
	local footer = frame(
		card,
		"Footer",
		UDim2.fromOffset(pad, footerY),
		UDim2.fromOffset(Layout.TEMPLATE_SIZE, Layout.FOOTER_HEIGHT)
	)
	local iconSize = 12
	local fragmentIcon = icon(footer, "FragmentIcon", UDim2.fromOffset(0, 2), iconSize, ITEM_ID_FRAGMENT)
	local middleWidth = Layout.TEMPLATE_SIZE - iconSize * 2 - 4
	local count = label(
		footer,
		"Count",
		UDim2.fromOffset(iconSize + 2, 0),
		UDim2.fromOffset(middleWidth, 11),
		Layout.TEXT_TINY,
		Enum.TextXAlignment.Center
	)
	local fill = gauge(footer, UDim2.fromOffset(iconSize + 2, 12), UDim2.fromOffset(middleWidth, 3))
	local statusIcon = icon(
		footer,
		"StatusIcon",
		UDim2.fromOffset(Layout.TEMPLATE_SIZE - iconSize, 2),
		iconSize,
		nil
	)
	card.Parent = parent
	return {
		Button = card,
		Stroke = cardStroke,
		SlotHost = slotHost,
		Footer = footer,
		FragmentIcon = fragmentIcon,
		CountLabel = count,
		GaugeFill = fill,
		StatusIcon = statusIcon,
	}
end

function UnitDeckGuiBuilder.build(playerGui: PlayerGui): UnitDeckGuiRefs
	local dimGui = Instance.new("ScreenGui")
	dimGui.Name = DIM_GUI_NAME
	dimGui.ResetOnSpawn = false
	dimGui.IgnoreGuiInset = true
	dimGui.ScreenInsets = Enum.ScreenInsets.None
	dimGui.DisplayOrder = DISPLAY_ORDER - 1
	dimGui.Enabled = false
	dimGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local dim = frame(dimGui, "Dim", UDim2.fromOffset(0, 0), UDim2.fromScale(1, 1), COLOR.KickoffOverlay)
	dim.BackgroundTransparency = 0.35
	dim.Active = true

	local gui = Instance.new("ScreenGui")
	gui.Name = SCREEN_GUI_NAME
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.DisplayOrder = DISPLAY_ORDER
	gui.Enabled = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local safeRoot = frame(gui, "SafeRoot", UDim2.fromOffset(0, 0), UDim2.fromScale(1, 1))

	local panel = frame(
		safeRoot,
		"Panel",
		UDim2.fromScale(0.5, 0.5),
		UDim2.fromOffset(Layout.DESIGN_WIDTH, Layout.MIN_HEIGHT),
		COLOR.Tray
	)
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Active = true
	corner(panel, 10)
	outline(panel, COLOR.TrayStroke, 2)
	local panelScale = Instance.new("UIScale")
	panelScale.Parent = panel

	local title, goldIcon, goldAmount, closeButton = buildHeader(panel)

	local body = frame(
		panel,
		"Body",
		UDim2.fromOffset(Layout.BODY_PAD, Layout.HEADER_HEIGHT),
		UDim2.fromOffset(Layout.DESIGN_WIDTH - Layout.BODY_PAD * 2, Layout.bodyHeight(Layout.MIN_HEIGHT))
	)
	local bodyHeight = Layout.bodyHeight(Layout.MIN_HEIGHT)
	local left = frame(body, "LeftColumn", UDim2.fromOffset(0, 0), UDim2.fromOffset(Layout.LEFT_WIDTH, bodyHeight))
	listLayout(left, Enum.FillDirection.Vertical, Layout.STACK_GAP)
	local right = frame(
		body,
		"RightColumn",
		UDim2.fromOffset(Layout.LEFT_WIDTH + Layout.COLUMN_GAP, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH, bodyHeight)
	)
	listLayout(right, Enum.FillDirection.Vertical, Layout.STACK_GAP)

	local filters, sortButton = buildFilterRow(left)
	local collection = buildCollection(left)
	local deckLabel, deckCount, deckSlots = buildDeckBlock(left)

	local portraitPanel, portraitImage, portraitStroke, nameLabel, levelLabel, gradeLabel = buildPortraitPanel(right)
	local elementIcon, elementName, elementInfoButton = buildElementRow(right)
	local fragmentIcon, fragmentFill, fragmentCount = buildFragmentRow(right)
	local statCells = buildStats(right)
	local levelUp, levelUpLabel, levelUpPrice, equip = buildButtons(right)

	dimGui.Parent = playerGui
	gui.Parent = playerGui

	return {
		ScreenGui = gui,
		DimGui = dimGui,
		SafeRoot = safeRoot,
		Panel = panel,
		PanelScale = panelScale,
		Body = body,
		LeftColumn = left,
		RightColumn = right,
		TitleLabel = title,
		GoldIcon = goldIcon,
		GoldAmount = goldAmount,
		CloseButton = closeButton,
		FilterButtons = filters,
		SortButton = sortButton,
		Collection = collection,
		DeckLabel = deckLabel,
		DeckCount = deckCount,
		DeckSlots = deckSlots,
		PortraitPanel = portraitPanel,
		PortraitImage = portraitImage,
		PortraitStroke = portraitStroke,
		NameLabel = nameLabel,
		LevelLabel = levelLabel,
		GradeLabel = gradeLabel,
		ElementIcon = elementIcon,
		ElementName = elementName,
		ElementInfoButton = elementInfoButton,
		FragmentIcon = fragmentIcon,
		FragmentGaugeFill = fragmentFill,
		FragmentCount = fragmentCount,
		StatCells = statCells,
		LevelUpButton = levelUp,
		LevelUpLabel = levelUpLabel,
		LevelUpPrice = levelUpPrice,
		EquipButton = equip,
	}
end

return UnitDeckGuiBuilder
