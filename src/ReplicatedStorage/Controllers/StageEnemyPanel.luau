--!strict
--[[
	StageEnemyPanel (Client)
	역할: 입장창의 "Stage N · 출현 유닛" 패널입니다.
	      일반·나이트 입장창과 속성 던전 입장창이 같은 패널·제목·4열 슬롯 배치를 씁니다.
	      보스는 첫 칸, 보스 레벨은 TowerTier, 일반 유닛 레벨은 SummonUnits 의 Level 입니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local StageEnemyPreview = require(Util:WaitForChild("StageEnemyPreview"))
local StageEnemySlot = require(Controllers:WaitForChild("StageEnemySlot"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))

local PANEL_NAME = "StageEnemyPanel"
local GRID_NAME = "EnemyGrid"
local COLOR_INK = Color3.fromRGB(33, 28, 48)
local COLOR_PURPLE = Color3.fromRGB(118, 91, 159)
local COLOR_TEXT = Color3.fromRGB(245, 247, 251)
local TITLE_FONT = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)
local TITLE_FONT_BLACK = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.ExtraBold)

export type Options = {
	Compact: boolean?,
	FitBossLabel: boolean?,
}

local warned: { [string]: boolean } = {}

local StageEnemyPanel = {}

StageEnemyPanel.PANEL_NAME = PANEL_NAME
StageEnemyPanel.GRID_NAME = GRID_NAME

local function warnOnce(key: string, message: string)
	if warned[key] == true then
		return
	end
	warned[key] = true
	warn(message)
end

local function setPassive(gui: GuiObject)
	gui.Active = false
	gui.Interactable = false
	gui.Selectable = false
end

local function styleTitle(label: TextLabel, textSize: number)
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.FontFace = if textSize >= 18 then TITLE_FONT_BLACK else TITLE_FONT
	label.TextScaled = false
	label.TextSize = textSize
	label.TextWrapped = false
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextColor3 = COLOR_TEXT
	label.AutoLocalize = false
	label.Active = false
	local outline = label:FindFirstChild("TextStroke")
	if outline == nil or not outline:IsA("UIStroke") then
		local created = Instance.new("UIStroke")
		created.Name = "TextStroke"
		created.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
		created.Color = Color3.new(0, 0, 0)
		created.Thickness = 1
		created.Parent = label
	end
	MintTextStyle.showOnDark(label)
end

-- host 아래에 패널을 만들거나 기존 패널을 정리해 돌려줍니다.
function StageEnemyPanel.ensure(host: Instance, layoutOrder: number?): Frame
	local panel = host:FindFirstChild(PANEL_NAME)
	if panel == nil or not panel:IsA("Frame") then
		local created = Instance.new("Frame")
		created.Name = PANEL_NAME
		created.BorderSizePixel = 0
		created.Parent = host
		panel = created
	end
	panel.LayoutOrder = layoutOrder or 2
	panel.BackgroundColor3 = COLOR_INK
	panel.BackgroundTransparency = 0.08
	panel.BorderSizePixel = 0
	panel.ClipsDescendants = false
	panel.AutomaticSize = Enum.AutomaticSize.None
	panel.Active = false

	local corner = panel:FindFirstChildOfClass("UICorner")
	if corner == nil then
		corner = Instance.new("UICorner")
		corner.Parent = panel
	end
	corner.CornerRadius = UDim.new(0, 14)

	local stroke = panel:FindFirstChild("PanelStroke")
	if stroke == nil or not stroke:IsA("UIStroke") then
		local createdStroke = Instance.new("UIStroke")
		createdStroke.Name = "PanelStroke"
		createdStroke.Parent = panel
		stroke = createdStroke
	end
	stroke.Color = COLOR_PURPLE
	stroke.Thickness = 1.5
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border

	local padding = panel:FindFirstChildOfClass("UIPadding")
	if padding == nil then
		padding = Instance.new("UIPadding")
		padding.Parent = panel
	end

	local list = panel:FindFirstChild("EnemyPanelLayout")
	if list == nil or not list:IsA("UIListLayout") then
		local createdList = Instance.new("UIListLayout")
		createdList.Name = "EnemyPanelLayout"
		createdList.Parent = panel
		list = createdList
	end
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Top
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Wraps = false

	local title = panel:FindFirstChild("Title")
	if title == nil or not title:IsA("TextLabel") then
		local createdTitle = TextLabelUtil.create()
		createdTitle.Name = "Title"
		createdTitle.Size = UDim2.new(1, 0, 0, 20)
		createdTitle.Parent = panel
		title = createdTitle
	end
	title.LayoutOrder = 1
	title.TextXAlignment = Enum.TextXAlignment.Center
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.TextWrapped = false

	local grid = panel:FindFirstChild(GRID_NAME)
	if grid == nil or not grid:IsA("Frame") then
		local createdGrid = Instance.new("Frame")
		createdGrid.Name = GRID_NAME
		createdGrid.BackgroundTransparency = 1
		createdGrid.BorderSizePixel = 0
		createdGrid.Parent = panel
		grid = createdGrid
	end
	grid.LayoutOrder = 2
	grid.BackgroundTransparency = 1
	grid.ClipsDescendants = false
	grid.AutomaticSize = Enum.AutomaticSize.None
	setPassive(grid)
	local staleGrid = grid:FindFirstChildOfClass("UIGridLayout")
	if staleGrid ~= nil then
		staleGrid:Destroy()
	end
	local gridLayout = grid:FindFirstChild("EnemyGridLayout")
	if gridLayout == nil or not gridLayout:IsA("UIListLayout") then
		local createdLayout = Instance.new("UIListLayout")
		createdLayout.Name = "EnemyGridLayout"
		createdLayout.Parent = grid
		gridLayout = createdLayout
	end
	gridLayout.FillDirection = Enum.FillDirection.Vertical
	gridLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	gridLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
	gridLayout.Wraps = false
	return panel
end

function StageEnemyPanel.getGrid(panel: Frame): Frame?
	local grid = panel:FindFirstChild(GRID_NAME)
	if grid ~= nil and grid:IsA("Frame") then
		return grid
	end
	return nil
end

function StageEnemyPanel.getTitle(panel: Frame): TextLabel?
	local title = panel:FindFirstChild("Title")
	if title ~= nil and title:IsA("TextLabel") then
		return title
	end
	return nil
end

function StageEnemyPanel.clear(panel: Frame)
	local grid = StageEnemyPanel.getGrid(panel)
	if grid ~= nil then
		StageEnemySlot.clear(grid)
	end
	local title = StageEnemyPanel.getTitle(panel)
	if title ~= nil then
		title.Text = ""
	end
end

-- 제목과 슬롯을 선택 스테이지 데이터로 채웁니다. 배치는 layout 이 맡습니다.
function StageEnemyPanel.refresh(panel: Frame, areaId: number?, stage: number, player: Player?)
	StageEnemyPanel.clear(panel)
	local grid = StageEnemyPanel.getGrid(panel)
	if grid == nil or areaId == nil or stage <= 0 or player == nil then
		return
	end
	local title = StageEnemyPanel.getTitle(panel)
	if title ~= nil then
		title.Text = Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.StageEnemies, player, {
			stage = stage,
		})
	end

	local entry = AreaStageData.getStage(areaId, stage)
	if entry == nil then
		warnOnce(`stage-{areaId}-{stage}`, `[StageEnemyPanel] 지역 {areaId} 스테이지 {stage} 데이터를 찾지 못했습니다.`)
		return
	end
	local slots = StageEnemyPreview.build({
		BossId = entry.BossId,
		SummonUnits = AreaStageData.getSummonUnitIds(entry),
	})
	if #slots > 8 then
		warnOnce(
			`overflow-{areaId}-{stage}`,
			`[StageEnemyPanel] 지역 {areaId} 스테이지 {stage} 출현 유닛이 {#slots}개입니다. 슬롯을 자르지 않고 열 수를 늘립니다.`
		)
	end
	for index, slot in slots do
		local level = if slot.IsBoss then entry.TowerTier else (AreaStageData.getSummonLevel(entry, slot.UnitId) or 0)
		StageEnemySlot.create(grid, areaId, stage, slot, index, level)
	end
end

-- panel.Size(오프셋) 안에 제목과 정사각형 슬롯 격자를 배치합니다.
function StageEnemyPanel.layout(panel: Frame, options: Options?)
	local width = panel.Size.X.Offset
	local height = panel.Size.Y.Offset
	if width < 2 or height < 2 then
		return
	end
	local compact = options ~= nil and options.Compact == true
	local fitBossLabel = options ~= nil and options.FitBossLabel == true

	local pad = if compact then 8 else 10
	local padding = panel:FindFirstChildOfClass("UIPadding")
	if padding ~= nil then
		local padDim = UDim.new(0, pad)
		padding.PaddingTop = padDim
		padding.PaddingBottom = padDim
		padding.PaddingLeft = padDim
		padding.PaddingRight = padDim
	end
	local titleHeight = if compact then 22 else 26
	local titleGap = 6
	local title = StageEnemyPanel.getTitle(panel)
	if title ~= nil then
		title.Size = UDim2.new(1, 0, 0, titleHeight)
		styleTitle(title, if compact then 15 else 18)
	end
	local list = panel:FindFirstChild("EnemyPanelLayout")
	if list ~= nil and list:IsA("UIListLayout") then
		list.Padding = UDim.new(0, titleGap)
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.VerticalAlignment = Enum.VerticalAlignment.Top
	end

	local grid = StageEnemyPanel.getGrid(panel)
	if grid == nil then
		return
	end
	local gridWidth = math.max(1, width - (pad * 2))
	local gridHeight = math.max(1, height - (pad * 2) - titleHeight - titleGap)
	local gap = if compact then 6 else 8
	StageEnemySlot.arrange(grid, gridWidth, gridHeight, gap, fitBossLabel)
end

-- 같은 옵션으로 슬롯이 너비를 다 쓰려면 패널이 가져야 할 높이입니다.
function StageEnemyPanel.preferredHeight(width: number, slotCount: number, options: Options?): number
	local compact = options ~= nil and options.Compact == true
	local pad = if compact then 8 else 10
	local titleHeight = if compact then 22 else 26
	local titleGap = 6
	local gap = if compact then 6 else 8
	local columns = math.max(1, StageEnemyPreview.columnCount(math.max(slotCount, 1)))
	local rows = math.max(1, math.ceil(math.max(slotCount, 1) / columns))
	local icon = math.floor((width - (pad * 2) - (gap * (columns - 1))) / columns)
	return (pad * 2) + titleHeight + titleGap + (rows * icon) + (gap * (rows - 1))
end

return StageEnemyPanel
