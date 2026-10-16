--!strict
--[[
	SeasonPassLayout (Client)
	역할: 시즌 패스 화면과 보상 획득 창의 디자인 치수와 배율 계산을 한곳에서 관리합니다.
	      치수는 SeasonPassGui.rbxmx(_build_season_pass.ps1)의 디자인 단위와 같아야 합니다.
	      가로·세로 중 더 좁은 쪽에 맞춰 배율을 정하므로 PC·태블릿·저해상도 폰 가로에서 같은 구성과 비율을 유지합니다.
]]

local TextService = game:GetService("TextService")

local SeasonPassLayout = {}

local DESIGN_TEXT_SIZE_ATTRIBUTE = "DesignTextSize"
local MIN_TEXT_SIZE = 8
local fitCache: { [string]: number } = {}

SeasonPassLayout.PANEL_WIDTH = 640
SeasonPassLayout.PANEL_HEIGHT = 334
SeasonPassLayout.POPUP_WIDTH = 560
SeasonPassLayout.POPUP_HEIGHT = 300
SeasonPassLayout.SAFE_GUTTER = 12
SeasonPassLayout.MAX_SCALE = 2

SeasonPassLayout.TRACK_WIDTH = 530
SeasonPassLayout.TRACK_HEIGHT = 208
-- Body(8, 58) 안의 Track(94, 0). 패널 왼쪽 위 기준 디자인 좌표입니다.
SeasonPassLayout.TRACK_X = 102
SeasonPassLayout.TRACK_Y = 58
SeasonPassLayout.TRACK_PAD = 2
SeasonPassLayout.COLUMN_WIDTH = 92
SeasonPassLayout.COLUMN_GAP = 6
SeasonPassLayout.ARROW_SCROLL_COLUMNS = 3
SeasonPassLayout.CARDS_PER_PAGE = 4

local function isFiniteNumber(value: number): boolean
	return value == value and value ~= math.huge and value ~= -math.huge
end

function SeasonPassLayout.computeScale(safeWidth: number, safeHeight: number, designWidth: number, designHeight: number): number
	if not isFiniteNumber(safeWidth) or not isFiniteNumber(safeHeight) or safeWidth <= 0 or safeHeight <= 0 then
		return 1
	end
	local gutter = SeasonPassLayout.SAFE_GUTTER
	local usableWidth = math.max(1, safeWidth - gutter)
	local usableHeight = math.max(1, safeHeight - gutter)
	return math.min(SeasonPassLayout.MAX_SCALE, usableWidth / designWidth, usableHeight / designHeight)
end

function SeasonPassLayout.columnStride(): number
	return SeasonPassLayout.COLUMN_WIDTH + SeasonPassLayout.COLUMN_GAP
end

-- 열 전체 너비(디자인 단위). 스크롤 위치는 이 단위를 그대로 씁니다.
function SeasonPassLayout.contentWidth(columnCount: number): number
	if columnCount <= 0 then
		return 0
	end
	return columnCount * SeasonPassLayout.COLUMN_WIDTH
		+ (columnCount - 1) * SeasonPassLayout.COLUMN_GAP
		+ SeasonPassLayout.TRACK_PAD * 2
end

-- 트랙 CanvasPosition.X 의 최대값(디자인 단위).
function SeasonPassLayout.maxCanvasX(columnCount: number): number
	return math.max(0, SeasonPassLayout.contentWidth(columnCount) - SeasonPassLayout.TRACK_WIDTH)
end

-- 트랙에 UIScale 이 없을 때 캔버스 픽셀 너비. 칸을 같은 배율로 키운 실제 너비와 같습니다.
function SeasonPassLayout.canvasWidth(columnCount: number, scale: number): number
	local content = SeasonPassLayout.contentWidth(columnCount)
	local safeScale = if isFiniteNumber(scale) and scale > 0 then scale else 1
	return content * safeScale
end

-- 스크롤 막대 손잡이의 폭 비율과 왼쪽 위치 비율(막대 폭 기준 0~1).
function SeasonPassLayout.thumbRatios(columnCount: number, canvasX: number): (number, number)
	local maxX = SeasonPassLayout.maxCanvasX(columnCount)
	if maxX <= 0 then
		return 1, 0
	end
	local widthRatio = math.clamp(SeasonPassLayout.TRACK_WIDTH / (SeasonPassLayout.TRACK_WIDTH + maxX), 0.12, 1)
	local progress = math.clamp(canvasX / maxX, 0, 1)
	return widthRatio, progress * (1 - widthRatio)
end

-- index(1부터) 열이 트랙 왼쪽에서 한 칸 정도 여유를 두고 보이도록 하는 CanvasPosition.X.
function SeasonPassLayout.canvasXForColumn(index: number, columnCount: number): number
	local target = (math.max(1, index) - 2) * SeasonPassLayout.columnStride()
	return math.clamp(target, 0, SeasonPassLayout.maxCanvasX(columnCount))
end

local function resolveFont(name: string, fallback: Enum.Font): Enum.Font
	local ok, font = pcall(function()
		return (Enum.Font :: any)[name]
	end)
	return if ok and typeof(font) == "EnumItem" then font else fallback
end

local FONT_EXTRA_BOLD = resolveFont("BuilderSansExtraBold", Enum.Font.GothamBlack)
local FONT_BOLD = resolveFont("BuilderSansBold", Enum.Font.GothamBold)
local FONT_MEDIUM = resolveFont("BuilderSansMedium", Enum.Font.GothamMedium)

local function measureFont(label: TextLabel): Enum.Font
	local weight = label.FontFace.Weight
	if weight == Enum.FontWeight.ExtraBold or weight == Enum.FontWeight.Heavy then
		return FONT_EXTRA_BOLD
	elseif weight == Enum.FontWeight.Bold then
		return FONT_BOLD
	end
	return FONT_MEDIUM
end

--[[
	문구를 넣고, 디자인 글자 크기로 상자(디자인 단위)에 들어가지 않을 때만 글자 크기를 한 단계씩 줄입니다.
	UIScale 적용 전 치수로 측정하므로 화면 배율과 관계없이 같은 결과가 나옵니다.
]]
function SeasonPassLayout.fitText(label: TextLabel, value: string)
	local designSize = label:GetAttribute(DESIGN_TEXT_SIZE_ATTRIBUTE)
	if typeof(designSize) ~= "number" then
		designSize = label.TextSize
		label:SetAttribute(DESIGN_TEXT_SIZE_ATTRIBUTE, designSize)
	end
	local maxSize = math.floor(designSize :: number)
	label.Text = value
	local widthAttr = label:GetAttribute("DesignBoxWidth")
	local heightAttr = label:GetAttribute("DesignBoxHeight")
	local width = if typeof(widthAttr) == "number" then widthAttr else label.Size.X.Offset
	local height = if typeof(heightAttr) == "number" then heightAttr else label.Size.Y.Offset
	if value == "" or width <= 0 or height <= 0 then
		label.TextSize = maxSize
		return
	end

	local font = measureFont(label)
	local key = `{value}|{maxSize}|{width}|{height}|{font.Name}`
	local cached = fitCache[key]
	if cached == nil then
		local fitted = MIN_TEXT_SIZE
		local bounds = Vector2.new(if label.TextWrapped then width else math.huge, math.huge)
		for size = maxSize, MIN_TEXT_SIZE, -1 do
			local ok, measured = pcall(TextService.GetTextSize, TextService, value, size, font, bounds)
			if not ok then
				fitted = maxSize
				break
			end
			if measured.X <= width + 0.5 and measured.Y <= height + 0.5 then
				fitted = size
				break
			end
		end
		fitCache[key] = fitted
		cached = fitted
	end
	label:SetAttribute("FittedTextSize", cached)
	label.TextSize = cached :: number
end

return SeasonPassLayout
