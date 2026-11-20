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
local TextLabelUtil = require(Shared:WaitForChild("Util"):WaitForChild("TextLabelUtil"))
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
	PortraitExpandButton: TextButton,
	PortraitExpandIcon: ImageLabel,
	PortraitExpanded: Frame,
	PortraitExpandedImage: ImageLabel,
	PortraitExpandedStroke: UIStroke,
	PortraitExpandedName: TextLabel,
	PortraitExpandedLevel: TextLabel,
	PortraitExpandedGrade: TextLabel,
	ElementIcon: ImageLabel,
	ElementName: TextLabel,
	ElementInfoButton: TextButton,
	FragmentIcon: ImageLabel,
	FragmentGaugeFill: Frame,
	FragmentCount: TextLabel,
	StatCells: { StatCellRefs },
	MoveSpeedIcon: ImageLabel,
	MoveSpeedLabel: TextLabel,
	SummonCell: Frame,
	SummonLabel: TextLabel,
	DamageTypeButton: TextButton,
	DamageTypeLabel: TextLabel,
	AttackTypeButton: TextButton,
	DamageHelpCatcher: TextButton,
	DamageHelp: Frame,
	DamageHelpLabel: TextLabel,
	LevelUpButton: TextButton,
	LevelUpLabel: TextLabel,
	LevelUpPrice: TextLabel,
	LevelUpRobuxRow: Frame,
	LevelUpRobuxIcon: ImageLabel,
	LevelUpRobuxPrice: TextLabel,
	SupportButton: TextButton,
	SupportNote: TextLabel,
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
local ITEM_ID_MOVE_SPEED = 10002
local ITEM_ID_EXPAND = 10054
local EXPAND_BUTTON = 28
local EXPAND_ICON = 16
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
	local textLabel = TextLabelUtil.create()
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
	-- 창 모서리(10)보다 더 둥글게 해서 우상단 테두리를 버튼이 덮지 않게 합니다.
	local closeCorner = close:FindFirstChildOfClass("UICorner")
	if closeCorner ~= nil then
		closeCorner.CornerRadius = UDim.new(0, 16)
	end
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
	local groupWidth = Layout.FILTER_WIDTH * 3 + Layout.STACK_GAP * 2
	local group = frame(
		row,
		"FilterGroup",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(groupWidth, Layout.FILTER_HEIGHT),
		COLOR.EnergyEmpty
	)
	group.LayoutOrder = 1
	corner(group, 8)
	outline(group, COLOR.TrayStroke, 1)
	local inset = 2
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, inset)
	padding.PaddingBottom = UDim.new(0, inset)
	padding.PaddingLeft = UDim.new(0, inset)
	padding.PaddingRight = UDim.new(0, inset)
	padding.Parent = group
	listLayout(group, Enum.FillDirection.Horizontal, inset)
	local filters: { TextButton } = {}
	local filterHeight = Layout.FILTER_HEIGHT - inset * 2
	for index = 1, 3 do
		local filterButton = button(
			group,
			`Filter_{index}`,
			UDim2.fromOffset(0, 0),
			UDim2.fromOffset(Layout.FILTER_WIDTH, filterHeight),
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
	sortButton.LayoutOrder = 2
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
		UDim2.fromOffset(Layout.LEFT_WIDTH - 112, 0),
		UDim2.fromOffset(110, Layout.DECK_LABEL_HEIGHT),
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
		local slotStroke = outline(slotButton, COLOR.CardIdleStroke, 0.7)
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

local function buildExpandButton(parent: Instance): (TextButton, ImageLabel)
	local expandButton = button(
		parent,
		"ExpandButton",
		UDim2.new(1, -(EXPAND_BUTTON + 6), 1, -(EXPAND_BUTTON + 6)),
		UDim2.fromOffset(EXPAND_BUTTON, EXPAND_BUTTON),
		TEXT_STROKE_COLOR
	)
	expandButton.BackgroundTransparency = 0.35
	expandButton.ZIndex = 6
	local border = outline(expandButton, Color3.fromRGB(245, 247, 251), 1)
	border.Transparency = 0.4
	local expandCorner = expandButton:FindFirstChildOfClass("UICorner")
	if expandCorner ~= nil then
		expandCorner.CornerRadius = UDim.new(0, 8)
	end
	local expandIcon = icon(expandButton, "Icon", UDim2.fromOffset(6, 6), EXPAND_ICON, ITEM_ID_EXPAND)
	expandIcon.ZIndex = 7
	expandIcon.Active = false
	return expandButton, expandIcon
end

local function buildPortraitPanel(right: Frame): (Frame, ImageLabel, UIStroke, TextLabel, TextLabel, TextLabel, TextButton, ImageLabel)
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
	local expandButton, expandIcon = buildExpandButton(panel)
	return panel, image, stroke, name, level, grade, expandButton, expandIcon
end

local function buildExpandedPortrait(body: Frame): (Frame, ImageLabel, UIStroke, TextLabel, TextLabel, TextLabel)
	local overlay = frame(
		body,
		"PortraitExpanded",
		UDim2.fromOffset(Layout.LEFT_WIDTH + Layout.COLUMN_GAP, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH, Layout.portraitHeight(Layout.MIN_HEIGHT)),
		PANEL_INNER_COLOR
	)
	overlay.Visible = false
	overlay.Active = true
	overlay.ClipsDescendants = true
	overlay.ZIndex = 5
	corner(overlay, 8)
	local stroke = outline(overlay, COLOR.CardIdleStroke, 2)

	local clip = Instance.new("CanvasGroup")
	clip.Name = "PortraitClip"
	clip.BackgroundTransparency = 1
	clip.BorderSizePixel = 0
	clip.Size = UDim2.fromScale(1, 1)
	clip.ZIndex = 1
	clip.Parent = overlay
	corner(clip, 8)

	local image = Instance.new("ImageLabel")
	image.Name = "Portrait"
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.AnchorPoint = Vector2.new(0.5, 0.5)
	image.Position = UDim2.fromScale(0.5, 0.5)
	image.Size = UDim2.fromScale(1, 1)
	image.ScaleType = Enum.ScaleType.Stretch
	image.ZIndex = 1
	image.Active = false
	image.Parent = clip
	local function updateCover()
		local boundsW = overlay.Size.X.Offset
		local boundsH = overlay.Size.Y.Offset
		if boundsW < 1 or boundsH < 1 then
			return
		end
		local rect = image.ImageRectSize
		local aspect = if rect.X > 0 and rect.Y > 0 then rect.X / rect.Y else 1
		local width = boundsW
		local height = width / aspect
		if height < boundsH then
			height = boundsH
			width = height * aspect
		end
		image.Size = UDim2.fromOffset(math.ceil(width), math.ceil(height))
	end
	overlay:GetPropertyChangedSignal("Size"):Connect(updateCover)
	image:GetPropertyChangedSignal("ImageRectSize"):Connect(updateCover)
	updateCover()

	local shade = Instance.new("Frame")
	shade.Name = "PortraitShade"
	shade.BackgroundColor3 = TEXT_STROKE_COLOR
	shade.BackgroundTransparency = 0
	shade.BorderSizePixel = 0
	shade.Size = UDim2.fromScale(1, 1)
	shade.ZIndex = 2
	shade.Active = false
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
		clip,
		"Name",
		UDim2.fromOffset(8, 4),
		UDim2.fromOffset(150, 22),
		Layout.TEXT_BODY,
		Enum.TextXAlignment.Left
	)
	name.ZIndex = 3
	local level = label(
		clip,
		"Level",
		UDim2.fromOffset(Layout.RIGHT_WIDTH - 78, 4),
		UDim2.fromOffset(70, 22),
		Layout.TEXT_BODY,
		Enum.TextXAlignment.Right
	)
	level.ZIndex = 3
	local grade = label(
		clip,
		"Grade",
		UDim2.new(0, 8, 1, -24),
		UDim2.fromOffset(160, 20),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	grade.ZIndex = 3
	return overlay, image, stroke, name, level, grade
end

local function buildDetailMetaRow(right: Frame): (ImageLabel, TextLabel, TextButton, ImageLabel, Frame, TextLabel)
	local rowHeight = Layout.ELEMENT_HEIGHT
	local row = frame(right, "DetailMeta", UDim2.fromOffset(0, 0), UDim2.fromOffset(Layout.RIGHT_WIDTH, rowHeight))
	row.LayoutOrder = 2
	local iconSize = 16
	local infoSize = 20
	local fragmentIcon = icon(row, "FragmentIcon", UDim2.fromOffset(0, 3), iconSize, ITEM_ID_FRAGMENT)
	local fill = gauge(row, UDim2.fromOffset(18, 8), UDim2.fromOffset(58, 6))
	local count = label(
		row,
		"Count",
		UDim2.fromOffset(78, 0),
		UDim2.fromOffset(48, rowHeight),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	local elementIcon = icon(row, "ElementIcon", UDim2.fromOffset(132, 3), iconSize, nil)
	local elementName = label(
		row,
		"ElementName",
		UDim2.fromOffset(150, 0),
		UDim2.fromOffset(64, rowHeight),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	local infoButton = button(
		row,
		"InfoButton",
		UDim2.fromOffset(Layout.RIGHT_WIDTH - infoSize, 1),
		UDim2.fromOffset(infoSize, infoSize),
		COLOR.TrayStroke
	)
	local infoCorner = infoButton:FindFirstChildOfClass("UICorner")
	if infoCorner ~= nil then
		infoCorner.CornerRadius = UDim.new(1, 0)
	end
	icon(infoButton, "Icon", UDim2.fromOffset(3, 3), 14, ITEM_ID_INFO)
	return elementIcon, elementName, infoButton, fragmentIcon, fill, count
end

local STAT_ICON_SIZE = Layout.STAT_ROW_HEIGHT - 6
local DAMAGE_BADGE_HEIGHT = 11
local DAMAGE_BADGE_TEXT = 8
local DAMAGE_BADGE_ICON = 10

local function buildStatCell(
	parent: Frame,
	name: string,
	position: UDim2,
	width: number,
	height: number,
	itemId: number?
): (Frame, ImageLabel, TextLabel)
	local cell = frame(parent, name, position, UDim2.fromOffset(width, height), PANEL_INNER_COLOR)
	corner(cell, 4)
	local statIcon = icon(
		cell,
		"Icon",
		UDim2.fromOffset(3, math.floor((height - STAT_ICON_SIZE) / 2)),
		STAT_ICON_SIZE,
		itemId
	)
	local textLeft = Layout.STAT_ROW_HEIGHT
	local textAlign = Enum.TextXAlignment.Left
	if itemId == nil then
		statIcon.Visible = false
		textLeft = 4
		textAlign = Enum.TextXAlignment.Center
	end
	local value = label(
		cell,
		"Value",
		UDim2.fromOffset(textLeft, 0),
		UDim2.fromOffset(width - textLeft - 4, height),
		Layout.TEXT_SMALL,
		textAlign
	)
	value.RichText = true
	value.TextTruncate = Enum.TextTruncate.None
	value.TextWrapped = true
	return cell, statIcon, value
end

local function buildDamageBadge(cell: Frame): (TextButton, TextLabel)
	local hit = button(
		cell,
		"DamageType",
		UDim2.new(0.5, 0, 1, -2),
		UDim2.fromOffset(0, DAMAGE_BADGE_HEIGHT),
		PANEL_INNER_COLOR
	)
	hit.BackgroundTransparency = 1
	hit.AnchorPoint = Vector2.new(0.5, 0)
	hit.Position = UDim2.new(0.5, 0, 0, 14)
	hit.AutomaticSize = Enum.AutomaticSize.X
	hit.Text = ""
	hit.AutoButtonColor = false
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0, 2)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = hit
	local pill = frame(hit, "Badge", UDim2.fromOffset(0, 0), UDim2.fromOffset(0, DAMAGE_BADGE_HEIGHT), Color3.fromRGB(24, 18, 36))
	pill.AutomaticSize = Enum.AutomaticSize.X
	pill.LayoutOrder = 1
	pill.Active = false
	corner(pill, 6)
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 4)
	padding.PaddingRight = UDim.new(0, 4)
	padding.Parent = pill
	local caption = label(
		pill,
		"Value",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(0, DAMAGE_BADGE_HEIGHT),
		DAMAGE_BADGE_TEXT,
		Enum.TextXAlignment.Center
	)
	caption.AutomaticSize = Enum.AutomaticSize.X
	caption.TextTruncate = Enum.TextTruncate.None
	caption.Active = false
	local infoIcon = icon(hit, "Info", UDim2.fromOffset(0, 0), DAMAGE_BADGE_ICON, ITEM_ID_INFO)
	infoIcon.LayoutOrder = 2
	infoIcon.Active = false
	return hit, caption
end

local ATTACK_INFO_ICON = 12
local ATTACK_INFO_HIT = 22

local function buildAttackTypeInfo(cell: Frame): TextButton
	local hit = button(
		cell,
		"AttackTypeInfo",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(ATTACK_INFO_HIT, ATTACK_INFO_HIT),
		PANEL_INNER_COLOR
	)
	hit.BackgroundTransparency = 1
	hit.Text = ""
	hit.Visible = false
	hit.Active = false
	hit.ZIndex = 4
	local glyph = icon(
		hit,
		"Info",
		UDim2.fromOffset(math.floor((ATTACK_INFO_HIT - ATTACK_INFO_ICON) / 2), math.floor((ATTACK_INFO_HIT - ATTACK_INFO_ICON) / 2)),
		ATTACK_INFO_ICON,
		ITEM_ID_INFO
	)
	glyph.Active = false
	glyph.ZIndex = 4
	return hit
end

local function buildStats(right: Frame): ( { StatCellRefs }, ImageLabel, TextLabel, Frame, TextLabel, TextButton, TextLabel, TextButton)
	local grid = frame(
		right,
		"Stats",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH, Layout.STATS_HEIGHT)
	)
	grid.LayoutOrder = 3
	local rows = Instance.new("UIListLayout")
	rows.FillDirection = Enum.FillDirection.Vertical
	rows.Padding = UDim.new(0, Layout.STAT_GAP)
	rows.SortOrder = Enum.SortOrder.LayoutOrder
	rows.Parent = grid

	local cellWidth = (Layout.RIGHT_WIDTH - Layout.STACK_GAP) / 2
	local rowHeights = {
		Layout.STAT_DAMAGE_ROW_HEIGHT,
		Layout.STAT_ROW_HEIGHT,
		Layout.STAT_ROW_HEIGHT,
		Layout.STAT_ROW_HEIGHT,
	}
	local itemIds: { number? } = {
		STAT_ITEM_IDS[1],
		STAT_ITEM_IDS[2],
		STAT_ITEM_IDS[3],
		STAT_ITEM_IDS[4],
		STAT_ITEM_IDS[5],
		STAT_ITEM_IDS[6],
		ITEM_ID_MOVE_SPEED,
		nil,
	}
	local cells: { StatCellRefs } = {}
	local moveIcon: ImageLabel
	local moveLabel: TextLabel
	local summonCell: Frame
	local summonLabel: TextLabel
	local damageButton: TextButton
	local damageLabel: TextLabel
	local attackTypeButton: TextButton
	for rowIndex, height in rowHeights do
		local row = frame(grid, `Row_{rowIndex}`, UDim2.fromOffset(0, 0), UDim2.fromOffset(Layout.RIGHT_WIDTH, height))
		row.LayoutOrder = rowIndex
		for column = 1, 2 do
			local index = (rowIndex - 1) * 2 + column
			local x = if column == 1 then 0 else cellWidth + Layout.STACK_GAP
			local cell, statIcon, value = buildStatCell(
				row,
				`Stat_{index}`,
				UDim2.fromOffset(x, 0),
				cellWidth,
				height,
				itemIds[index]
			)
			if index == 1 or index == 2 then
				statIcon.Position = UDim2.fromOffset(3, 2)
				value.Position = UDim2.fromOffset(Layout.STAT_ROW_HEIGHT, 2)
				value.Size = UDim2.fromOffset(cellWidth - Layout.STAT_ROW_HEIGHT - 4, if index == 1 then 12 else 14)
			end
			if index == 1 then
				cell.ClipsDescendants = true
				damageButton, damageLabel = buildDamageBadge(cell)
				damageButton.Visible = false
				table.insert(cells, { Icon = statIcon, Value = value })
			elseif index == 2 then
				table.insert(cells, { Icon = statIcon, Value = value })
			elseif index == 5 then
				attackTypeButton = buildAttackTypeInfo(cell)
				table.insert(cells, { Icon = statIcon, Value = value })
			elseif index == 7 then
				moveIcon = statIcon
				moveLabel = value
			elseif index == 8 then
				summonCell = cell
				summonLabel = value
				cell.Visible = false
			else
				table.insert(cells, { Icon = statIcon, Value = value })
			end
		end
	end
	if moveIcon == nil
		or moveLabel == nil
		or summonCell == nil
		or summonLabel == nil
		or damageButton == nil
		or damageLabel == nil
		or attackTypeButton == nil
	then
		error("Unit deck stat row is incomplete")
	end
	return cells, moveIcon, moveLabel, summonCell, summonLabel, damageButton, damageLabel, attackTypeButton
end

local function buildDamageHelp(screenGui: ScreenGui): (TextButton, Frame, TextLabel)
	local catcher = Instance.new("TextButton")
	catcher.Name = "DamageHelpCatcher"
	catcher.BackgroundTransparency = 1
	catcher.BorderSizePixel = 0
	catcher.Text = ""
	catcher.AutoButtonColor = false
	catcher.Size = UDim2.fromScale(1, 1)
	catcher.ZIndex = 20
	catcher.Visible = false
	catcher.Active = true
	catcher.Selectable = false
	catcher.Parent = screenGui

	local bubble = frame(screenGui, "DamageHelp", UDim2.fromOffset(8, 8), UDim2.fromOffset(220, 0), PANEL_INNER_COLOR)
	bubble.AutomaticSize = Enum.AutomaticSize.Y
	bubble.ZIndex = 21
	bubble.Visible = false
	bubble.Active = true
	corner(bubble, 8)
	outline(bubble, COLOR.TrayStroke, 1)
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 8)
	padding.PaddingBottom = UDim.new(0, 8)
	padding.PaddingLeft = UDim.new(0, 8)
	padding.PaddingRight = UDim.new(0, 8)
	padding.Parent = bubble
	local helpLabel = label(
		bubble,
		"Text",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(204, 0),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	helpLabel.AutomaticSize = Enum.AutomaticSize.Y
	helpLabel.TextTruncate = Enum.TextTruncate.None
	helpLabel.TextWrapped = true
	helpLabel.TextYAlignment = Enum.TextYAlignment.Top
	helpLabel.ZIndex = 22
	helpLabel.Active = false
	return catcher, bubble, helpLabel
end

local function buildButtons(right: Frame): (TextLabel, TextButton, TextLabel, TextLabel, Frame, ImageLabel, TextLabel, TextButton, TextButton)
	local note = label(
		right,
		"SupportNote",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH, Layout.SUPPORT_NOTE_HEIGHT),
		Layout.TEXT_TINY,
		Enum.TextXAlignment.Left
	)
	note.LayoutOrder = 4
	note.Visible = false
	note.AutoLocalize = false
	note.TextTruncate = Enum.TextTruncate.AtEnd
	note.TextColor3 = COLOR.Cost
	local row = frame(
		right,
		"Buttons",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(Layout.RIGHT_WIDTH, Layout.BUTTON_HEIGHT)
	)
	row.LayoutOrder = 5
	local gap = Layout.STACK_GAP
	local usable = Layout.RIGHT_WIDTH - gap * 2
	local levelUpWidth = math.floor(usable * 0.38)
	local supportWidth = math.floor(usable * 0.34)
	local equipWidth = usable - levelUpWidth - supportWidth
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
		UDim2.fromOffset(levelUpWidth - 8, 14),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Center
	)
	local levelUpPrice = label(
		levelUp,
		"Price",
		UDim2.fromOffset(2, Layout.BUTTON_HEIGHT - 16),
		UDim2.fromOffset(levelUpWidth - 4, 14),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Center
	)
	levelUpPrice.TextTruncate = Enum.TextTruncate.None
	local robuxRow = frame(
		levelUp,
		"RobuxPrice",
		UDim2.fromOffset(2, Layout.BUTTON_HEIGHT - 16),
		UDim2.fromOffset(levelUpWidth - 4, 14)
	)
	robuxRow.Visible = false
	robuxRow.Active = false
	robuxRow.ZIndex = 2
	local robuxLayout = listLayout(robuxRow, Enum.FillDirection.Horizontal, 3)
	robuxLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	robuxLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	local robuxIcon = icon(robuxRow, "Icon", UDim2.fromOffset(0, 1), 14, nil)
	robuxIcon.LayoutOrder = 1
	robuxIcon.Active = false
	robuxIcon.ZIndex = 2
	local robuxPrice = label(
		robuxRow,
		"Amount",
		UDim2.fromOffset(0, 0),
		UDim2.fromOffset(0, 14),
		Layout.TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	robuxPrice.AutomaticSize = Enum.AutomaticSize.X
	robuxPrice.TextTruncate = Enum.TextTruncate.None
	robuxPrice.LayoutOrder = 2
	robuxPrice.Active = false
	robuxPrice.ZIndex = 2
	local support = button(
		row,
		"SupportButton",
		UDim2.fromOffset(levelUpWidth + gap, 0),
		UDim2.fromOffset(supportWidth, Layout.BUTTON_HEIGHT),
		COLOR.TrayStroke
	)
	support.AutoLocalize = false
	support.TextSize = Layout.TEXT_SMALL
	support.TextTruncate = Enum.TextTruncate.AtEnd
	local supportTextStroke = support:FindFirstChild("TextStroke")
	if supportTextStroke ~= nil then
		supportTextStroke:Destroy()
	end
	local supportStroke = outline(support, COLOR.Cost, 1.5)
	supportStroke.Name = "SupportStroke"
	local equip = button(
		row,
		"EquipButton",
		UDim2.fromOffset(levelUpWidth + supportWidth + gap * 2, 0),
		UDim2.fromOffset(equipWidth, Layout.BUTTON_HEIGHT),
		COLOR.TrayStroke
	)
	equip.TextSize = Layout.TEXT_SMALL
	equip.TextTruncate = Enum.TextTruncate.AtEnd
	return note, levelUp, levelUpLabel, levelUpPrice, robuxRow, robuxIcon, robuxPrice, support, equip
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

	local portraitPanel, portraitImage, portraitStroke, nameLabel, levelLabel, gradeLabel, expandButton, expandIcon =
		buildPortraitPanel(right)
	local expandedPanel, expandedImage, expandedStroke, expandedName, expandedLevel, expandedGrade =
		buildExpandedPortrait(body)
	local elementIcon, elementName, elementInfoButton, fragmentIcon, fragmentFill, fragmentCount =
		buildDetailMetaRow(right)
	local statCells, moveSpeedIcon, moveSpeedLabel, summonCell, summonLabel, damageTypeButton, damageTypeLabel, attackTypeButton =
		buildStats(right)
	local supportNote, levelUp, levelUpLabel, levelUpPrice, robuxRow, robuxIcon, robuxPrice, support, equip = buildButtons(right)
	local damageHelpCatcher, damageHelp, damageHelpLabel = buildDamageHelp(gui)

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
		PortraitExpandButton = expandButton,
		PortraitExpandIcon = expandIcon,
		PortraitExpanded = expandedPanel,
		PortraitExpandedImage = expandedImage,
		PortraitExpandedStroke = expandedStroke,
		PortraitExpandedName = expandedName,
		PortraitExpandedLevel = expandedLevel,
		PortraitExpandedGrade = expandedGrade,
		ElementIcon = elementIcon,
		ElementName = elementName,
		ElementInfoButton = elementInfoButton,
		FragmentIcon = fragmentIcon,
		FragmentGaugeFill = fragmentFill,
		FragmentCount = fragmentCount,
		StatCells = statCells,
		MoveSpeedIcon = moveSpeedIcon,
		MoveSpeedLabel = moveSpeedLabel,
		SummonCell = summonCell,
		SummonLabel = summonLabel,
		DamageTypeButton = damageTypeButton,
		DamageTypeLabel = damageTypeLabel,
		AttackTypeButton = attackTypeButton,
		DamageHelpCatcher = damageHelpCatcher,
		DamageHelp = damageHelp,
		DamageHelpLabel = damageHelpLabel,
		LevelUpButton = levelUp,
		LevelUpLabel = levelUpLabel,
		LevelUpPrice = levelUpPrice,
		LevelUpRobuxRow = robuxRow,
		LevelUpRobuxIcon = robuxIcon,
		LevelUpRobuxPrice = robuxPrice,
		SupportButton = support,
		SupportNote = supportNote,
		EquipButton = equip,
	}
end

return UnitDeckGuiBuilder
