--!strict
--[[
	ElementInfoPopupBuilder (Client)
	역할: 속성 정보 팝업의 GuiObject 트리를 만듭니다. 치수는 UIScale 적용 전 디자인 단위입니다.
	      두 탭은 같은 외곽·헤더·탭 줄을 쓰고, 탭마다 같은 크기의 본문 Frame 을 하나씩 가집니다.
	      상성 화살표는 이미지 없이 Frame 막대로 그려 배율이 바뀌어도 끊기지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))
local Enums = require(Shared:WaitForChild("Enums"))
local GradeData = require(Shared:WaitForChild("Data"):WaitForChild("GradeData"))
local UnitDeckGuiBuilder = require(script.Parent:WaitForChild("UnitDeckGuiBuilder"))

export type ElementLabelRefs = {
	Element: string,
	Name: TextLabel,
}

export type MatchupTabRefs = {
	Root: Frame,
	AdvantageTitle: TextLabel,
	AdvantageRule: TextLabel,
	ElementNames: { ElementLabelRefs },
	LightDarkRule: TextLabel,
	NoneRule: TextLabel,
	ImmunityTitle: TextLabel,
	ScopeTitle: TextLabel,
	ScopeList: TextLabel,
	ImmunityRule: TextLabel,
	ImmunityDamage: TextLabel,
	ImmunityExcluded: TextLabel,
	Footnote: TextLabel,
}

export type ElementButtonRefs = {
	Element: string,
	Button: TextButton,
	Stroke: UIStroke,
	Name: TextLabel,
}

export type GradeRowRefs = {
	Grade: string,
	Name: TextLabel,
	Value: TextLabel,
	Stroke: UIStroke,
}

export type EffectsTabRefs = {
	Root: Frame,
	ElementButtons: { ElementButtonRefs },
	TitleIcon: ImageLabel,
	Title: TextLabel,
	CardIcon: ImageLabel,
	Headline: TextLabel,
	Detail1: TextLabel,
	Detail2: TextLabel,
	AdvantageIcon: ImageLabel,
	AdvantageText: TextLabel,
	ImmuneText: TextLabel,
	TableTitle: TextLabel,
	GradeHeader: TextLabel,
	ValueHeader: TextLabel,
	GradeRows: { GradeRowRefs },
	Note: TextLabel,
}

export type ElementInfoPopupRefs = {
	ScreenGui: ScreenGui,
	DimGui: ScreenGui,
	SafeRoot: Frame,
	Panel: Frame,
	PanelScale: UIScale,
	TitleLabel: TextLabel,
	CloseButton: TextButton,
	MatchupTab: TextButton,
	MatchupTabLabel: TextLabel,
	EffectsTab: TextButton,
	EffectsTabLabel: TextLabel,
	Matchup: MatchupTabRefs,
	Effects: EffectsTabRefs,
}

local COLOR = ColorConstants.Hud
local PANEL_INNER_COLOR = Color3.fromRGB(41, 33, 58)
local BOX_COLOR = Color3.fromRGB(28, 23, 42)
local SCREEN_GUI_NAME = "ElementInfoGui"
local DIM_GUI_NAME = "ElementInfoDimGui"
local DISPLAY_ORDER = 23

local ITEM_ID_DAMAGE = 10023

local POPUP_WIDTH = 616
local POPUP_HEIGHT = 310
local HEADER_HEIGHT = 38
local CLOSE_SIZE = 30
local TAB_Y = 40
local TAB_WIDTH = 200
local TAB_HEIGHT = 26
local TAB_GAP = 8
local BODY_X = 8
local BODY_Y = 72
local BODY_WIDTH = POPUP_WIDTH - BODY_X * 2
local BODY_HEIGHT = POPUP_HEIGHT - BODY_Y - 8
local COLUMN_HEIGHT = 200
local LEFT_WIDTH = 316
local COLUMN_GAP = 8
local RIGHT_WIDTH = BODY_WIDTH - LEFT_WIDTH - COLUMN_GAP
local INNER_PAD = 6
local FOOTNOTE_Y = COLUMN_HEIGHT + 6
local FOOTNOTE_HEIGHT = BODY_HEIGHT - FOOTNOTE_Y

local TEXT_TITLE = 18
local TEXT_BODY = 14
local TEXT_SMALL = 12

local SELECTOR_HEIGHT = 40
local SELECTOR_BUTTON_WIDTH = 71
local SELECTOR_GAP = 4
local DETAIL_Y = SELECTOR_HEIGHT + 6
local DETAIL_HEIGHT = BODY_HEIGHT - DETAIL_Y
local GRADE_ROW_HEIGHT = 20

local CYCLE_WIDTH = LEFT_WIDTH - INNER_PAD * 2
local CYCLE_HEIGHT = 98
local NODE_ICON = 28
local NODE_WIDTH = 76
local NODE_LABEL_HEIGHT = 14
local ARROW_THICKNESS = 3
local ARROW_WING = 8
local ARROW_WING_ANGLE = math.rad(40)
local ARROW_NODE_GAP = 4

-- 일반 속성 상성 순환. ElementRules.ADVANTAGE 의 공격자 → 대상 방향과 같은 순서입니다.
local CYCLE_TOP_Y = 20
local CYCLE_BOTTOM_Y = 66
local CYCLE_CENTER_X = CYCLE_WIDTH / 2
local CYCLE_NODES: { { Element: string, X: number, Y: number } } = {
	{ Element = "Water", X = CYCLE_CENTER_X - 84, Y = CYCLE_TOP_Y },
	{ Element = "Fire", X = CYCLE_CENTER_X, Y = CYCLE_TOP_Y },
	{ Element = "Nature", X = CYCLE_CENTER_X + 84, Y = CYCLE_TOP_Y },
	{ Element = "Earth", X = CYCLE_CENTER_X + 42, Y = CYCLE_BOTTOM_Y },
	{ Element = "Lightning", X = CYCLE_CENTER_X - 42, Y = CYCLE_BOTTOM_Y },
}
local CYCLE_SIDE_X = 130

local ElementInfoPopupBuilder = {}

ElementInfoPopupBuilder.POPUP_WIDTH = POPUP_WIDTH
ElementInfoPopupBuilder.POPUP_HEIGHT = POPUP_HEIGHT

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

-- MaxTextSize 는 컨트롤러가 문구를 넣은 뒤 칸에 맞춰 줄일 때 시작 크기로 씁니다.
local function label(
	parent: Instance,
	name: string,
	position: UDim2,
	size: UDim2,
	textSize: number,
	xAlign: Enum.TextXAlignment,
	wrapped: boolean?
): TextLabel
	local textLabel = TextLabelUtil.create()
	textLabel.Name = name
	textLabel.BackgroundTransparency = 1
	textLabel.Position = position
	textLabel.Size = size
	textLabel.Font = Enum.Font.GothamBold
	textLabel.TextSize = textSize
	textLabel.TextScaled = false
	textLabel.TextWrapped = wrapped == true
	textLabel.TextTruncate = Enum.TextTruncate.AtEnd
	textLabel.TextColor3 = COLOR.Text
	textLabel.TextXAlignment = xAlign
	textLabel.TextYAlignment = Enum.TextYAlignment.Center
	textLabel.Text = ""
	textLabel:SetAttribute("MaxTextSize", textSize)
	UnitDeckGuiBuilder.applyTextStroke(textLabel)
	textLabel.Parent = parent
	return textLabel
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

local function elementIcon(parent: Instance, element: string, position: UDim2, size: number): ImageLabel
	return icon(parent, `{element}Icon`, position, size, UnitTemplateUtil.getElementItemId(element))
end

local function bar(parent: Instance, from: Vector2, to: Vector2, rounded: boolean)
	local delta = to - from
	local length = delta.Magnitude
	if length < 0.5 then
		return
	end
	local center = (from + to) / 2
	local line = frame(
		parent,
		"ArrowBar",
		UDim2.fromOffset(center.X, center.Y),
		UDim2.fromOffset(length, ARROW_THICKNESS),
		COLOR.Cost
	)
	line.AnchorPoint = Vector2.new(0.5, 0.5)
	line.Rotation = math.deg(math.atan2(delta.Y, delta.X))
	if rounded then
		corner(line, math.ceil(ARROW_THICKNESS / 2))
	end
end

local function rotate(vector: Vector2, angle: number): Vector2
	local cos = math.cos(angle)
	local sin = math.sin(angle)
	return Vector2.new(vector.X * cos - vector.Y * sin, vector.X * sin + vector.Y * cos)
end

local function arrowHead(parent: Instance, tip: Vector2, direction: Vector2)
	local back = -direction.Unit
	for _, sign in { 1, -1 } do
		local wing = rotate(back, ARROW_WING_ANGLE * sign)
		bar(parent, tip, tip + wing * ARROW_WING, true)
	end
end

-- 꺾인 선은 막대 끝을 두께 절반만큼 늘려 모서리가 비지 않게 잇습니다.
-- 마지막 막대는 화살촉 끝을 넘지 않도록 두께 절반만큼 줄입니다.
local function arrowPath(parent: Instance, points: { Vector2 }, bothEnds: boolean?)
	local half = ARROW_THICKNESS / 2
	local count = #points
	for index = 1, count - 1 do
		local from = points[index]
		local to = points[index + 1]
		local direction = (to - from).Unit
		local startPoint = if index > 1 then from - direction * half elseif bothEnds then from + direction * half else from
		local endPoint = if index < count - 1 then to + direction * half else to - direction * half
		bar(parent, startPoint, endPoint, false)
	end
	arrowHead(parent, points[count], points[count] - points[count - 1])
	if bothEnds then
		arrowHead(parent, points[1], points[1] - points[2])
	end
end

local function buildHeader(panel: Frame): (TextLabel, TextButton)
	local title = label(
		panel,
		"Title",
		UDim2.fromOffset(CLOSE_SIZE + 16, 0),
		UDim2.fromOffset(POPUP_WIDTH - (CLOSE_SIZE + 16) * 2, HEADER_HEIGHT),
		TEXT_TITLE,
		Enum.TextXAlignment.Center
	)
	local close = Instance.new("TextButton")
	close.Name = "CloseButton"
	close.AutoButtonColor = false
	close.BorderSizePixel = 0
	close.BackgroundColor3 = PANEL_INNER_COLOR
	close.Position = UDim2.fromOffset(POPUP_WIDTH - CLOSE_SIZE - 6, 4)
	close.Size = UDim2.fromOffset(CLOSE_SIZE, CLOSE_SIZE)
	close.Text = ""
	close.Selectable = false
	corner(close, 6)
	close.Parent = panel
	icon(close, "Icon", UDim2.fromOffset(6, 6), CLOSE_SIZE - 12, UIIconIds.Close)
	return title, close
end

local function tabButton(panel: Frame, name: string, x: number): (TextButton, TextLabel)
	local tab = Instance.new("TextButton")
	tab.Name = name
	tab.AutoButtonColor = false
	tab.BorderSizePixel = 0
	tab.BackgroundColor3 = PANEL_INNER_COLOR
	tab.Position = UDim2.fromOffset(x, TAB_Y)
	tab.Size = UDim2.fromOffset(TAB_WIDTH, TAB_HEIGHT)
	tab.Text = ""
	tab.Selectable = false
	corner(tab, 6)
	tab.Parent = panel
	local tabLabel = label(
		tab,
		"Label",
		UDim2.fromOffset(6, 0),
		UDim2.fromOffset(TAB_WIDTH - 12, TAB_HEIGHT),
		TEXT_SMALL,
		Enum.TextXAlignment.Center
	)
	return tab, tabLabel
end

local function box(parent: Instance, name: string, y: number, height: number, width: number): Frame
	local item = frame(parent, name, UDim2.fromOffset(INNER_PAD, y), UDim2.fromOffset(width, height), BOX_COLOR)
	corner(item, 6)
	return item
end

local function buildCycle(parent: Instance, names: { ElementLabelRefs })
	local cycle = box(parent, "Cycle", 30, CYCLE_HEIGHT, CYCLE_WIDTH)
	for _, node in CYCLE_NODES do
		local holder = frame(
			cycle,
			node.Element,
			UDim2.fromOffset(node.X - NODE_WIDTH / 2, node.Y - NODE_ICON / 2),
			UDim2.fromOffset(NODE_WIDTH, NODE_ICON + NODE_LABEL_HEIGHT)
		)
		holder.ZIndex = 2
		elementIcon(holder, node.Element, UDim2.fromOffset((NODE_WIDTH - NODE_ICON) / 2, 0), NODE_ICON)
		local nameLabel = label(
			holder,
			"Name",
			UDim2.fromOffset(0, NODE_ICON),
			UDim2.fromOffset(NODE_WIDTH, NODE_LABEL_HEIGHT),
			TEXT_SMALL,
			Enum.TextXAlignment.Center
		)
		table.insert(names, { Element = node.Element, Name = nameLabel })
	end

	local trim = NODE_ICON / 2 + ARROW_NODE_GAP
	local function point(index: number): Vector2
		local node = CYCLE_NODES[index]
		return Vector2.new(node.X, node.Y)
	end
	local water, fire, nature, earth, lightning = point(1), point(2), point(3), point(4), point(5)
	local right = CYCLE_CENTER_X + CYCLE_SIDE_X
	local left = CYCLE_CENTER_X - CYCLE_SIDE_X
	local function horizontal(from: Vector2, to: Vector2)
		local sign = if to.X > from.X then 1 else -1
		arrowPath(cycle, {
			Vector2.new(from.X + trim * sign, from.Y),
			Vector2.new(to.X - trim * sign, to.Y),
		})
	end
	horizontal(water, fire)
	horizontal(fire, nature)
	arrowPath(cycle, {
		Vector2.new(nature.X + trim, nature.Y),
		Vector2.new(right, nature.Y),
		Vector2.new(right, earth.Y),
		Vector2.new(earth.X + trim, earth.Y),
	})
	horizontal(earth, lightning)
	arrowPath(cycle, {
		Vector2.new(lightning.X - trim, lightning.Y),
		Vector2.new(left, lightning.Y),
		Vector2.new(left, water.Y),
		Vector2.new(water.X - trim, water.Y),
	})
end

local function buildLightDark(parent: Instance, names: { ElementLabelRefs }): TextLabel
	local row = box(parent, "LightDark", 132, 36, CYCLE_WIDTH)
	local iconSize = 24
	elementIcon(row, "Light", UDim2.fromOffset(8, 6), iconSize)
	local lightName =
		label(row, "LightName", UDim2.fromOffset(36, 0), UDim2.fromOffset(40, 36), TEXT_SMALL, Enum.TextXAlignment.Left)
	table.insert(names, { Element = "Light", Name = lightName })
	arrowPath(row, { Vector2.new(80, 18), Vector2.new(108, 18) }, true)
	elementIcon(row, "Dark", UDim2.fromOffset(114, 6), iconSize)
	local darkName =
		label(row, "DarkName", UDim2.fromOffset(142, 0), UDim2.fromOffset(40, 36), TEXT_SMALL, Enum.TextXAlignment.Left)
	table.insert(names, { Element = "Dark", Name = darkName })
	return label(
		row,
		"Rule",
		UDim2.fromOffset(186, 0),
		UDim2.fromOffset(CYCLE_WIDTH - 192, 36),
		TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
end

local function buildNone(parent: Instance, names: { ElementLabelRefs }): TextLabel
	local row = box(parent, "None", 172, 22, CYCLE_WIDTH)
	elementIcon(row, "None", UDim2.fromOffset(8, 2), 18)
	local noneName =
		label(row, "NoneName", UDim2.fromOffset(32, 0), UDim2.fromOffset(80, 22), TEXT_SMALL, Enum.TextXAlignment.Left)
	table.insert(names, { Element = "None", Name = noneName })
	local rule = label(
		row,
		"Rule",
		UDim2.fromOffset(116, 0),
		UDim2.fromOffset(CYCLE_WIDTH - 122, 22),
		TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	rule.TextColor3 = COLOR.TextMuted
	return rule
end

local function buildAdvantageColumn(body: Frame, names: { ElementLabelRefs }): (TextLabel, TextLabel, TextLabel, TextLabel)
	local column = frame(body, "Advantage", UDim2.fromOffset(0, 0), UDim2.fromOffset(LEFT_WIDTH, COLUMN_HEIGHT), PANEL_INNER_COLOR)
	corner(column, 8)
	outline(column, COLOR.TrayStroke, 1)

	icon(column, "TitleIcon", UDim2.fromOffset(INNER_PAD, 7), 18, ITEM_ID_DAMAGE)
	local titleWidth = 100
	local title = label(
		column,
		"Title",
		UDim2.fromOffset(INNER_PAD + 22, 6),
		UDim2.fromOffset(titleWidth, 20),
		TEXT_BODY,
		Enum.TextXAlignment.Left
	)
	local chipX = INNER_PAD + 22 + titleWidth + 4
	local chipWidth = LEFT_WIDTH - INNER_PAD - chipX
	local chip = frame(column, "RateChip", UDim2.fromOffset(chipX, 6), UDim2.fromOffset(chipWidth, 20), BOX_COLOR)
	corner(chip, 10)
	outline(chip, COLOR.TrayStroke, 1)
	local rule = label(
		chip,
		"Rule",
		UDim2.fromOffset(6, 0),
		UDim2.fromOffset(chipWidth - 12, 20),
		TEXT_SMALL,
		Enum.TextXAlignment.Center
	)
	rule.RichText = true

	buildCycle(column, names)
	local lightDarkRule = buildLightDark(column, names)
	lightDarkRule.RichText = true
	local noneRule = buildNone(column, names)
	return title, rule, lightDarkRule, noneRule
end

type ImmunityLabels = {
	Title: TextLabel,
	ScopeTitle: TextLabel,
	ScopeList: TextLabel,
	Rule: TextLabel,
	Damage: TextLabel,
	Excluded: TextLabel,
}

local function buildImmunityColumn(body: Frame): ImmunityLabels
	local column = frame(
		body,
		"Immunity",
		UDim2.fromOffset(LEFT_WIDTH + COLUMN_GAP, 0),
		UDim2.fromOffset(RIGHT_WIDTH, COLUMN_HEIGHT),
		PANEL_INNER_COLOR
	)
	corner(column, 8)
	outline(column, COLOR.TrayStroke, 1)

	local innerWidth = RIGHT_WIDTH - INNER_PAD * 2
	local textWidth = innerWidth - 16
	local title = label(
		column,
		"Title",
		UDim2.fromOffset(INNER_PAD + 2, 6),
		UDim2.fromOffset(innerWidth - 4, 20),
		TEXT_BODY,
		Enum.TextXAlignment.Left
	)

	local scope = box(column, "Scope", 30, 38, innerWidth)
	local scopeTitle =
		label(scope, "Title", UDim2.fromOffset(8, 3), UDim2.fromOffset(textWidth, 16), TEXT_SMALL, Enum.TextXAlignment.Left)
	scopeTitle.RichText = true
	local scopeList =
		label(scope, "List", UDim2.fromOffset(8, 19), UDim2.fromOffset(textWidth, 16), TEXT_SMALL, Enum.TextXAlignment.Left)
	scopeList.TextColor3 = COLOR.TextMuted

	local ruleBox = box(column, "Rule", 72, 46, innerWidth)
	local rule = label(
		ruleBox,
		"Text",
		UDim2.fromOffset(8, 2),
		UDim2.fromOffset(textWidth, 42),
		TEXT_SMALL,
		Enum.TextXAlignment.Left,
		true
	)
	rule.RichText = true

	local damageBox = box(column, "Damage", 122, 28, innerWidth)
	damageBox.BackgroundColor3 = PANEL_INNER_COLOR
	outline(damageBox, COLOR.Cost, 1)
	icon(damageBox, "Icon", UDim2.fromOffset(8, 5), 18, ITEM_ID_DAMAGE)
	local damage = label(
		damageBox,
		"Text",
		UDim2.fromOffset(32, 0),
		UDim2.fromOffset(innerWidth - 40, 28),
		TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	damage.RichText = true

	local excludedBox = box(column, "Excluded", 154, 40, innerWidth)
	local excluded = label(
		excludedBox,
		"Text",
		UDim2.fromOffset(8, 2),
		UDim2.fromOffset(textWidth, 36),
		TEXT_SMALL,
		Enum.TextXAlignment.Left,
		true
	)
	excluded.RichText = true

	return {
		Title = title,
		ScopeTitle = scopeTitle,
		ScopeList = scopeList,
		Rule = rule,
		Damage = damage,
		Excluded = excluded,
	}
end

local function buildFootnote(body: Frame): TextLabel
	local note = frame(body, "Footnote", UDim2.fromOffset(0, FOOTNOTE_Y), UDim2.fromOffset(BODY_WIDTH, FOOTNOTE_HEIGHT), BOX_COLOR)
	corner(note, 6)
	outline(note, COLOR.TrayStroke, 1)
	icon(note, "Icon", UDim2.fromOffset(8, (FOOTNOTE_HEIGHT - 16) / 2), 16, UIIconIds.Info)
	local text = label(
		note,
		"Text",
		UDim2.fromOffset(30, 0),
		UDim2.fromOffset(BODY_WIDTH - 38, FOOTNOTE_HEIGHT),
		TEXT_SMALL,
		Enum.TextXAlignment.Center
	)
	text.RichText = true
	return text
end

local function buildMatchupBody(panel: Frame): MatchupTabRefs
	local body = frame(panel, "MatchupBody", UDim2.fromOffset(BODY_X, BODY_Y), UDim2.fromOffset(BODY_WIDTH, BODY_HEIGHT))
	local names: { ElementLabelRefs } = {}
	local advantageTitle, advantageRule, lightDarkRule, noneRule = buildAdvantageColumn(body, names)
	local immunity = buildImmunityColumn(body)
	local footnote = buildFootnote(body)
	return {
		Root = body,
		AdvantageTitle = advantageTitle,
		AdvantageRule = advantageRule,
		ElementNames = names,
		LightDarkRule = lightDarkRule,
		NoneRule = noneRule,
		ImmunityTitle = immunity.Title,
		ScopeTitle = immunity.ScopeTitle,
		ScopeList = immunity.ScopeList,
		ImmunityRule = immunity.Rule,
		ImmunityDamage = immunity.Damage,
		ImmunityExcluded = immunity.Excluded,
		Footnote = footnote,
	}
end

local function sortedGradeIds(): { string }
	local ids: { string } = {}
	for id in GradeData.Grades do
		table.insert(ids, id)
	end
	table.sort(ids, function(a: string, b: string): boolean
		return GradeData.Grades[a].MinLevel < GradeData.Grades[b].MinLevel
	end)
	return ids
end

local function buildElementSelector(body: Frame): { ElementButtonRefs }
	local count = #Enums.AllElementTypes
	local totalWidth = SELECTOR_BUTTON_WIDTH * count + SELECTOR_GAP * (count - 1)
	local startX = (BODY_WIDTH - totalWidth) / 2
	local buttons: { ElementButtonRefs } = {}
	for index, element in Enums.AllElementTypes do
		local selector = Instance.new("TextButton")
		selector.Name = `Select_{element}`
		selector.AutoButtonColor = false
		selector.BorderSizePixel = 0
		selector.BackgroundColor3 = PANEL_INNER_COLOR
		selector.Position = UDim2.fromOffset(startX + (index - 1) * (SELECTOR_BUTTON_WIDTH + SELECTOR_GAP), 0)
		selector.Size = UDim2.fromOffset(SELECTOR_BUTTON_WIDTH, SELECTOR_HEIGHT)
		selector.Text = ""
		selector.Selectable = false
		corner(selector, 6)
		local stroke = outline(selector, COLOR.TrayStroke, 1)
		selector.Parent = body
		elementIcon(selector, element, UDim2.fromOffset((SELECTOR_BUTTON_WIDTH - 22) / 2, 3), 22)
		local nameLabel = label(
			selector,
			"Name",
			UDim2.fromOffset(2, 25),
			UDim2.fromOffset(SELECTOR_BUTTON_WIDTH - 4, 13),
			TEXT_SMALL,
			Enum.TextXAlignment.Center
		)
		table.insert(buttons, { Element = element, Button = selector, Stroke = stroke, Name = nameLabel })
	end
	return buttons
end

type EffectDetailRefs = {
	TitleIcon: ImageLabel,
	Title: TextLabel,
	CardIcon: ImageLabel,
	Headline: TextLabel,
	Detail1: TextLabel,
	Detail2: TextLabel,
	AdvantageIcon: ImageLabel,
	AdvantageText: TextLabel,
	ImmuneText: TextLabel,
}

local function buildEffectDetail(body: Frame): EffectDetailRefs
	local column = frame(
		body,
		"EffectDetail",
		UDim2.fromOffset(0, DETAIL_Y),
		UDim2.fromOffset(LEFT_WIDTH, DETAIL_HEIGHT),
		PANEL_INNER_COLOR
	)
	corner(column, 8)
	outline(column, COLOR.TrayStroke, 1)
	local innerWidth = LEFT_WIDTH - INNER_PAD * 2

	local titleIcon = icon(column, "TitleIcon", UDim2.fromOffset(INNER_PAD, 5), 22, nil)
	local title = label(
		column,
		"Title",
		UDim2.fromOffset(INNER_PAD + 28, 4),
		UDim2.fromOffset(innerWidth - 28, 24),
		16,
		Enum.TextXAlignment.Left
	)

	local card = box(column, "Card", 34, 92, innerWidth)
	outline(card, COLOR.TrayStroke, 1)
	local cardIcon = icon(card, "Icon", UDim2.fromOffset(8, 24), 44, nil)
	local textX = 60
	local textWidth = innerWidth - textX - 6
	local headline = label(
		card,
		"Headline",
		UDim2.fromOffset(textX, 6),
		UDim2.fromOffset(textWidth, 20),
		TEXT_BODY,
		Enum.TextXAlignment.Left
	)
	headline.RichText = true
	local detail1 = label(
		card,
		"Detail1",
		UDim2.fromOffset(textX, 28),
		UDim2.fromOffset(textWidth, 28),
		TEXT_SMALL,
		Enum.TextXAlignment.Left,
		true
	)
	detail1.RichText = true
	detail1.TextColor3 = COLOR.TextMuted
	local detail2 = label(
		card,
		"Detail2",
		UDim2.fromOffset(textX, 58),
		UDim2.fromOffset(textWidth, 28),
		TEXT_SMALL,
		Enum.TextXAlignment.Left,
		true
	)
	detail2.RichText = true
	detail2.TextColor3 = COLOR.TextMuted

	local advantageRow = box(column, "Advantage", 130, 22, innerWidth)
	outline(advantageRow, COLOR.Cost, 1)
	local advantageIcon = icon(advantageRow, "Icon", UDim2.fromOffset(6, 3), 16, nil)
	local advantageText = label(
		advantageRow,
		"Text",
		UDim2.fromOffset(28, 0),
		UDim2.fromOffset(innerWidth - 34, 22),
		TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	advantageText.RichText = true

	local immuneRow = box(column, "Immune", 156, 22, innerWidth)
	outline(immuneRow, COLOR.TrayStroke, 1)
	icon(immuneRow, "Icon", UDim2.fromOffset(6, 3), 16, UIIconIds.Lock)
	local immuneText = label(
		immuneRow,
		"Text",
		UDim2.fromOffset(28, 0),
		UDim2.fromOffset(innerWidth - 34, 22),
		TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	immuneText.RichText = true

	return {
		TitleIcon = titleIcon,
		Title = title,
		CardIcon = cardIcon,
		Headline = headline,
		Detail1 = detail1,
		Detail2 = detail2,
		AdvantageIcon = advantageIcon,
		AdvantageText = advantageText,
		ImmuneText = immuneText,
	}
end

type GradeTableRefs = {
	Title: TextLabel,
	GradeHeader: TextLabel,
	ValueHeader: TextLabel,
	Rows: { GradeRowRefs },
	Note: TextLabel,
}

local function buildGradeTable(body: Frame): GradeTableRefs
	local column = frame(
		body,
		"GradeTable",
		UDim2.fromOffset(LEFT_WIDTH + COLUMN_GAP, DETAIL_Y),
		UDim2.fromOffset(RIGHT_WIDTH, DETAIL_HEIGHT),
		PANEL_INNER_COLOR
	)
	corner(column, 8)
	outline(column, COLOR.TrayStroke, 1)
	local innerWidth = RIGHT_WIDTH - INNER_PAD * 2
	local gradeWidth = 112

	local title = label(
		column,
		"Title",
		UDim2.fromOffset(INNER_PAD + 2, 6),
		UDim2.fromOffset(innerWidth - 4, 20),
		TEXT_BODY,
		Enum.TextXAlignment.Left
	)

	local header = box(column, "Header", 30, 18, innerWidth)
	local gradeHeader = label(
		header,
		"Grade",
		UDim2.fromOffset(4, 0),
		UDim2.fromOffset(gradeWidth - 8, 18),
		TEXT_SMALL,
		Enum.TextXAlignment.Center
	)
	gradeHeader.TextColor3 = COLOR.TextMuted
	local valueHeader = label(
		header,
		"Value",
		UDim2.fromOffset(gradeWidth + 4, 0),
		UDim2.fromOffset(innerWidth - gradeWidth - 8, 18),
		TEXT_SMALL,
		Enum.TextXAlignment.Center
	)
	valueHeader.TextColor3 = COLOR.TextMuted

	local rows: { GradeRowRefs } = {}
	for index, gradeId in sortedGradeIds() do
		local row = box(column, `Row_{gradeId}`, 50 + (index - 1) * (GRADE_ROW_HEIGHT + 2), GRADE_ROW_HEIGHT, innerWidth)
		local stroke = outline(row, COLOR.Cost, 1.5)
		stroke.Enabled = false
		local nameLabel = label(
			row,
			"Name",
			UDim2.fromOffset(8, 0),
			UDim2.fromOffset(gradeWidth - 12, GRADE_ROW_HEIGHT),
			TEXT_SMALL,
			Enum.TextXAlignment.Left
		)
		local grade = GradeData.getGrade(gradeId)
		if grade ~= nil then
			nameLabel.TextColor3 = grade.Color
		end
		local value = label(
			row,
			"Value",
			UDim2.fromOffset(gradeWidth + 4, 0),
			UDim2.fromOffset(innerWidth - gradeWidth - 8, GRADE_ROW_HEIGHT),
			TEXT_BODY,
			Enum.TextXAlignment.Center
		)
		table.insert(rows, { Grade = gradeId, Name = nameLabel, Value = value, Stroke = stroke })
	end

	local noteY = 50 + #rows * (GRADE_ROW_HEIGHT + 2) + 2
	icon(column, "NoteIcon", UDim2.fromOffset(INNER_PAD + 2, noteY + 2), 14, UIIconIds.Info)
	local note = label(
		column,
		"Note",
		UDim2.fromOffset(INNER_PAD + 20, noteY),
		UDim2.fromOffset(innerWidth - 22, 18),
		TEXT_SMALL,
		Enum.TextXAlignment.Left
	)
	note.TextColor3 = COLOR.TextMuted

	return { Title = title, GradeHeader = gradeHeader, ValueHeader = valueHeader, Rows = rows, Note = note }
end

local function buildEffectsBody(panel: Frame): EffectsTabRefs
	local body = frame(panel, "EffectsBody", UDim2.fromOffset(BODY_X, BODY_Y), UDim2.fromOffset(BODY_WIDTH, BODY_HEIGHT))
	local buttons = buildElementSelector(body)
	local detail = buildEffectDetail(body)
	local gradeTable = buildGradeTable(body)
	return {
		Root = body,
		ElementButtons = buttons,
		TitleIcon = detail.TitleIcon,
		Title = detail.Title,
		CardIcon = detail.CardIcon,
		Headline = detail.Headline,
		Detail1 = detail.Detail1,
		Detail2 = detail.Detail2,
		AdvantageIcon = detail.AdvantageIcon,
		AdvantageText = detail.AdvantageText,
		ImmuneText = detail.ImmuneText,
		TableTitle = gradeTable.Title,
		GradeHeader = gradeTable.GradeHeader,
		ValueHeader = gradeTable.ValueHeader,
		GradeRows = gradeTable.Rows,
		Note = gradeTable.Note,
	}
end

function ElementInfoPopupBuilder.build(playerGui: PlayerGui): ElementInfoPopupRefs
	local dimGui = Instance.new("ScreenGui")
	dimGui.Name = DIM_GUI_NAME
	dimGui.ResetOnSpawn = false
	dimGui.IgnoreGuiInset = true
	dimGui.ScreenInsets = Enum.ScreenInsets.None
	dimGui.DisplayOrder = DISPLAY_ORDER - 1
	dimGui.Enabled = false
	dimGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	-- 뒤쪽 유닛·덱 화면의 클릭과 터치를 받아 막습니다.
	local dim = Instance.new("TextButton")
	dim.Name = "Dim"
	dim.AutoButtonColor = false
	dim.BorderSizePixel = 0
	dim.BackgroundColor3 = COLOR.KickoffOverlay
	dim.BackgroundTransparency = 0.4
	dim.Size = UDim2.fromScale(1, 1)
	dim.Text = ""
	dim.Selectable = false
	dim.Parent = dimGui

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
		UDim2.fromOffset(POPUP_WIDTH, POPUP_HEIGHT),
		COLOR.Tray
	)
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Active = true
	corner(panel, 10)
	outline(panel, COLOR.TrayStroke, 2)
	local panelScale = Instance.new("UIScale")
	panelScale.Parent = panel

	local title, closeButton = buildHeader(panel)
	local tabsX = (POPUP_WIDTH - TAB_WIDTH * 2 - TAB_GAP) / 2
	local matchupTab, matchupLabel = tabButton(panel, "MatchupTab", tabsX)
	local effectsTab, effectsLabel = tabButton(panel, "EffectsTab", tabsX + TAB_WIDTH + TAB_GAP)

	local matchup = buildMatchupBody(panel)
	local effects = buildEffectsBody(panel)
	effects.Root.Visible = false

	dimGui.Parent = playerGui
	gui.Parent = playerGui

	return {
		ScreenGui = gui,
		DimGui = dimGui,
		SafeRoot = safeRoot,
		Panel = panel,
		PanelScale = panelScale,
		TitleLabel = title,
		CloseButton = closeButton,
		MatchupTab = matchupTab,
		MatchupTabLabel = matchupLabel,
		EffectsTab = effectsTab,
		EffectsTabLabel = effectsLabel,
		Matchup = matchup,
		Effects = effects,
	}
end

return ElementInfoPopupBuilder
