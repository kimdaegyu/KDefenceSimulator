--!strict
--[[
	UnitDeckGuiLayout (Client)
	역할: 유닛·덱 화면의 디자인 치수와 배율 계산을 한곳에서 관리합니다.
	      모든 치수는 UIScale 적용 전 디자인 단위이며, 최소 지원 화면(667×375, 상단 인셋 포함)에
	      배율 약 1로 들어가도록 잡았습니다. 남는 세로 공간은 컬렉션과 포트레이트에만 더합니다.
]]

export type LayoutResult = {
	Scale: number,
	Height: number,
}

export type LayoutTargets = {
	PanelScale: UIScale,
	Panel: Frame,
	Body: Frame,
	LeftColumn: Frame,
	RightColumn: Frame,
	Collection: ScrollingFrame,
	PortraitPanel: Frame,
}

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Constants = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Constants"))

local UnitDeckGuiLayout = {}

UnitDeckGuiLayout.DESIGN_WIDTH = 704
UnitDeckGuiLayout.MIN_HEIGHT = 310
UnitDeckGuiLayout.MAX_HEIGHT = 420
UnitDeckGuiLayout.SAFE_GUTTER = 12
UnitDeckGuiLayout.MAX_SCALE = 2

UnitDeckGuiLayout.HEADER_HEIGHT = 34
UnitDeckGuiLayout.BODY_PAD = 8
UnitDeckGuiLayout.COLUMN_GAP = 8
UnitDeckGuiLayout.LEFT_WIDTH = 380
UnitDeckGuiLayout.RIGHT_WIDTH = 300
UnitDeckGuiLayout.STACK_GAP = 4

UnitDeckGuiLayout.FILTER_HEIGHT = 28
UnitDeckGuiLayout.FILTER_WIDTH = 80
UnitDeckGuiLayout.SORT_WIDTH = 128

UnitDeckGuiLayout.DECK_LABEL_HEIGHT = 22
-- 8칸이 왼쪽 열 안에서 끝나도록 간격과 칸 크기를 나눕니다.
UnitDeckGuiLayout.DECK_SLOT_GAP = 6
UnitDeckGuiLayout.DECK_SLOT_COUNT = Constants.Deck.SlotCount
UnitDeckGuiLayout.DECK_ROW_INSET = 4
UnitDeckGuiLayout.DECK_SLOT_SIZE = math.floor(
	(
		UnitDeckGuiLayout.LEFT_WIDTH
		- UnitDeckGuiLayout.DECK_ROW_INSET * 2
		- UnitDeckGuiLayout.DECK_SLOT_GAP * math.max(UnitDeckGuiLayout.DECK_SLOT_COUNT - 1, 0)
	) / UnitDeckGuiLayout.DECK_SLOT_COUNT
)
UnitDeckGuiLayout.DECK_BLOCK_HEIGHT = UnitDeckGuiLayout.DECK_LABEL_HEIGHT + UnitDeckGuiLayout.DECK_SLOT_SIZE + 6

UnitDeckGuiLayout.COLUMNS = 5
UnitDeckGuiLayout.CARD_WIDTH = 70
UnitDeckGuiLayout.CARD_PAD = 3
UnitDeckGuiLayout.TEMPLATE_SIZE = 64
UnitDeckGuiLayout.FOOTER_HEIGHT = 16
UnitDeckGuiLayout.CARD_HEIGHT = 88
UnitDeckGuiLayout.GRID_GAP = 4
UnitDeckGuiLayout.GRID_PAD = 2
-- UIScale 이 1보다 크면 스크롤 끝이 마지막 칸 하단을 살짝 자릅니다.
UnitDeckGuiLayout.CANVAS_TAIL = 8
UnitDeckGuiLayout.SCROLL_BAR = 6

UnitDeckGuiLayout.ELEMENT_HEIGHT = 22
UnitDeckGuiLayout.STAT_ROWS = 4
UnitDeckGuiLayout.STAT_ROW_HEIGHT = 22
-- 1행은 공격력 숫자 바로 아래의 작은 피해 방식 배지만큼만 더 높다.
UnitDeckGuiLayout.STAT_DAMAGE_ROW_HEIGHT = 29
UnitDeckGuiLayout.STAT_GAP = 3
UnitDeckGuiLayout.STATS_HEIGHT = UnitDeckGuiLayout.STAT_DAMAGE_ROW_HEIGHT
	+ UnitDeckGuiLayout.STAT_ROW_HEIGHT * (UnitDeckGuiLayout.STAT_ROWS - 1)
	+ UnitDeckGuiLayout.STAT_GAP * (UnitDeckGuiLayout.STAT_ROWS - 1)
UnitDeckGuiLayout.BUTTON_HEIGHT = 44
UnitDeckGuiLayout.SUPPORT_NOTE_HEIGHT = 16

UnitDeckGuiLayout.TEXT_TITLE = 18
UnitDeckGuiLayout.TEXT_BODY = 14
UnitDeckGuiLayout.TEXT_SMALL = 12
UnitDeckGuiLayout.TEXT_TINY = 10

local function isFiniteNumber(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

function UnitDeckGuiLayout.compute(safeWidth: number, safeHeight: number): LayoutResult
	local gutter = UnitDeckGuiLayout.SAFE_GUTTER
	if not isFiniteNumber(safeWidth) or not isFiniteNumber(safeHeight) then
		return { Scale = 1, Height = UnitDeckGuiLayout.MIN_HEIGHT }
	end
	local usableWidth = math.max(1, safeWidth - gutter)
	local usableHeight = math.max(1, safeHeight - gutter)
	local scale = math.min(
		UnitDeckGuiLayout.MAX_SCALE,
		usableWidth / UnitDeckGuiLayout.DESIGN_WIDTH,
		usableHeight / UnitDeckGuiLayout.MIN_HEIGHT
	)
	local height = math.clamp(
		math.floor(usableHeight / scale),
		UnitDeckGuiLayout.MIN_HEIGHT,
		UnitDeckGuiLayout.MAX_HEIGHT
	)
	return { Scale = scale, Height = height }
end

function UnitDeckGuiLayout.bodyHeight(panelHeight: number): number
	return panelHeight - UnitDeckGuiLayout.HEADER_HEIGHT - UnitDeckGuiLayout.BODY_PAD
end

function UnitDeckGuiLayout.collectionHeight(panelHeight: number): number
	return UnitDeckGuiLayout.bodyHeight(panelHeight)
		- UnitDeckGuiLayout.FILTER_HEIGHT
		- UnitDeckGuiLayout.DECK_BLOCK_HEIGHT
		- UnitDeckGuiLayout.STACK_GAP * 2
end

function UnitDeckGuiLayout.portraitHeight(panelHeight: number): number
	return UnitDeckGuiLayout.bodyHeight(panelHeight)
		- UnitDeckGuiLayout.ELEMENT_HEIGHT
		- UnitDeckGuiLayout.STATS_HEIGHT
		- UnitDeckGuiLayout.SUPPORT_NOTE_HEIGHT
		- UnitDeckGuiLayout.BUTTON_HEIGHT
		- UnitDeckGuiLayout.STACK_GAP * 4
end

function UnitDeckGuiLayout.expandedPortraitHeight(panelHeight: number): number
	return UnitDeckGuiLayout.bodyHeight(panelHeight) - UnitDeckGuiLayout.BUTTON_HEIGHT
end

function UnitDeckGuiLayout.collectionCanvasHeight(cardCount: number): number
	if cardCount <= 0 then
		return 0
	end
	local rows = math.ceil(cardCount / UnitDeckGuiLayout.COLUMNS)
	return rows * UnitDeckGuiLayout.CARD_HEIGHT
		+ (rows - 1) * UnitDeckGuiLayout.GRID_GAP
		+ UnitDeckGuiLayout.GRID_PAD * 2
		+ UnitDeckGuiLayout.CANVAS_TAIL
end

function UnitDeckGuiLayout.apply(targets: LayoutTargets, result: LayoutResult)
	local height = result.Height
	local bodyHeight = UnitDeckGuiLayout.bodyHeight(height)
	targets.PanelScale.Scale = result.Scale
	targets.Panel.Size = UDim2.fromOffset(UnitDeckGuiLayout.DESIGN_WIDTH, height)
	targets.Body.Size = UDim2.fromOffset(
		UnitDeckGuiLayout.DESIGN_WIDTH - UnitDeckGuiLayout.BODY_PAD * 2,
		bodyHeight
	)
	targets.LeftColumn.Size = UDim2.fromOffset(UnitDeckGuiLayout.LEFT_WIDTH, bodyHeight)
	targets.RightColumn.Size = UDim2.fromOffset(UnitDeckGuiLayout.RIGHT_WIDTH, bodyHeight)
	targets.Collection.Size =
		UDim2.fromOffset(UnitDeckGuiLayout.LEFT_WIDTH, UnitDeckGuiLayout.collectionHeight(height))
	targets.PortraitPanel.Size =
		UDim2.fromOffset(UnitDeckGuiLayout.RIGHT_WIDTH, UnitDeckGuiLayout.portraitHeight(height))
end

return UnitDeckGuiLayout
