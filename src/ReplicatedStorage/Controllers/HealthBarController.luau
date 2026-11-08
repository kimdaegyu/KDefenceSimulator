--!strict
--[[
	HealthBarController
	역할: 유닛 머리 위 HP 게이지·Level 표시 (클라이언트 연출).

	노출 규칙:
	  - MoveType Base / Fix: 항상 표시
	  - MoveType Walk / Fly: HP 변동 시점부터 표시
	  - 게이지는 머리 파트가 아니라 유닛 중심축 위의 고정 높이에 둔다.
	  - Height 가 1 이면 기존 머리 기준 높이와 같고, 그보다 작으면 그 비율만큼 낮춥니다.
	  - 이동 중이 아니면 그 위치를 유지해서 대기·공격 애니메이션을 따라가지 않는다.
	  - 게이지가 파괴되어도 다음 HP 변동에서 다시 만든다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local ElementStatusVisualData = require(Shared:WaitForChild("Data"):WaitForChild("ElementStatusVisualData"))
local BossGradeData = require(Shared:WaitForChild("Data"):WaitForChild("BossGradeData"))
local UnitModelData = require(Shared:WaitForChild("Data"):WaitForChild("UnitModelData"))
local ElementStatusVisualUtil = require(Shared:WaitForChild("Util"):WaitForChild("ElementStatusVisualUtil"))
local ItemIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("ItemIconUtil"))
local BossRules = require(Shared:WaitForChild("Util"):WaitForChild("BossRules"))
local TextLabelUtil = require(Shared:WaitForChild("Util"):WaitForChild("TextLabelUtil"))

local HealthBarController = {}

local BILLBOARD_NAME = "UnitHealthBillboard"
local UNIT_READY_TIMEOUT = 10
local HEAD_OFFSET = Vector3.new(0, 3, 0)
local LARGE_UNIT_SCALE_THRESHOLD = 1.2
local LARGE_UNIT_HP_HEIGHT_SCALE = 1.2
local DESIGN_VIEWPORT = Vector2.new(1920, 1080)
local UNIT_HP_GAUGE_SCALE = 0.7
local HP_FILL_COLOR_RED = ColorConstants.HealthBar.FillRed
local HP_FILL_COLOR_BLUE = ColorConstants.HealthBar.FillBlue
local HP_TRACK_TRANSPARENCY = 0.12
local HP_TEXT_STROKE_COLOR = Color3.fromRGB(12, 10, 16)

type GaugeDesign = {
	BarW: number,
	BarH: number,
	BadgeW: number,
	BadgeH: number,
	LabelH: number,
	DarkW: number,
	DarkH: number,
	RowH: number,
	RowGap: number,
	DarkGap: number,
	HealthText: number,
	LevelText: number,
	Corner: number,
}

-- 1920×1080 에서 실제로 보이는 픽셀입니다. 해상도 배율은 이 값에 한 번만 곱합니다.
local UNIT_GAUGE: GaugeDesign = {
	BarW = 72,
	BarH = 8,
	BadgeW = 20,
	BadgeH = 18,
	LabelH = 18,
	DarkW = 18,
	DarkH = 36,
	RowH = 16,
	RowGap = 2,
	DarkGap = 2,
	HealthText = 16,
	LevelText = 13,
	Corner = 3,
}

local LARGE_GAUGE: GaugeDesign = {
	BarW = 128,
	BarH = 12,
	BadgeW = 26,
	BadgeH = 22,
	LabelH = 26,
	DarkW = 22,
	DarkH = 48,
	RowH = 20,
	RowGap = 2,
	DarkGap = 3,
	HealthText = 22,
	LevelText = 16,
	Corner = 4,
}

type BarWidgets = {
	Billboard: BillboardGui,
	LevelLabel: TextLabel,
	FillFrame: Frame,
	HealthValueLabel: TextLabel?,
	AlwaysVisible: boolean,
	ShowHealthValue: boolean,
	Revealed: boolean,
	LastHealth: number?,
	Anchor: BasePart?,
	UprightOffsetY: number?,
	-- 이동 중이 아닐 때 중심축 위 위치를 다시 잡지 않습니다.
	AnchorSettled: boolean,
	Releasing: boolean,
	RebuildScheduled: boolean,
	ModelHidden: boolean,
	SettledCenter: Vector3?,
	HasHead: boolean?,
	BoundsHeight: number?,
	-- 모델 안 앵커의 월드 위치만 따라갑니다. Adornee 는 스케일되지 않는 외부 파트입니다.
	NamedAnchor: boolean?,
	NamedTarget: Instance?,
	UseBoundsTop: boolean?,
	BoundsOffset: Vector3?,
	BoundsMeasuredAt: number?,
}

local ANCHOR_FOLDER_NAME = "UnitHealthBarAnchors"
local DESIGNED_WIDTH_ATTRIBUTE = "DesignedWidth"
local DESIGNED_HEIGHT_ATTRIBUTE = "DesignedHeight"
local DESIGNED_DISTANCE_ATTRIBUTE = "DesignedDistance"
local DESIGNED_UI_SCALE_ATTRIBUTE = "DesignedScale"

local getAnchorFolder: () -> Folder

local trackedModels: { [Model]: boolean } = {}
local barWidgets: { [Model]: BarWidgets } = {}
local showHealthNumbers = true
local settingsBound = false
local viewportBound = false
local MAX_SCREEN_CLEARANCE_STUDS = 3
local statusForced: { [Model]: boolean } = {}
local barReadyListener: ((Model) -> ())? = nil
local revealedBars: { [Model]: boolean } = {}
local uprightModels: { Model } = {}
local uprightListed: { [Model]: boolean } = {}
local uprightRenderConnection: RBXScriptConnection? = nil

local function resolveMoveType(model: Model): Enums.MoveType?
	local moveTypeValue = model:GetAttribute("MoveType")
	if typeof(moveTypeValue) ~= "string" then
		return nil
	end

	return Enums.parseMoveType(moveTypeValue)
end

local function resolveTeamType(model: Model): Enums.TeamType?
	local teamTypeValue = model:GetAttribute("TeamType")
	if typeof(teamTypeValue) ~= "string" then
		return nil
	end

	return Enums.parseTeamType(teamTypeValue)
end

local function getHealthFillColor(teamType: Enums.TeamType): Color3
	if teamType == Enums.TeamType.Blue then
		return HP_FILL_COLOR_BLUE
	end

	return HP_FILL_COLOR_RED
end

local function shouldAlwaysShowGauge(moveType: Enums.MoveType?): boolean
	if moveType == nil then
		return false
	end

	return moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix
end

local viewportScale = 1
local viewportConnection: RBXScriptConnection? = nil

-- 1920×1080 미만은 0입니다. 그 화면은 이전 게이지 크기를 유지합니다.
local function readPresentationScale(): number
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return 0
	end
	local viewport = camera.ViewportSize
	if viewport.X < 1 or viewport.Y < 1 then
		return 0
	end
	local scale = math.min(viewport.X / DESIGN_VIEWPORT.X, viewport.Y / DESIGN_VIEWPORT.Y)
	if scale ~= scale or scale < 1 then
		return 0
	end
	return scale
end

local function scaledPixels(value: number): number
	if value <= 0 then
		return 0
	end
	return math.max(1, math.floor(value * viewportScale + 0.5))
end

local function scaleLayout(layout: ElementStatusVisualData.WidgetLayout): ElementStatusVisualData.WidgetLayout
	return {
		BillboardWidth = scaledPixels(layout.BillboardWidth),
		BillboardHeight = scaledPixels(layout.BillboardHeight),
		BarX = scaledPixels(layout.BarX),
		BarY = scaledPixels(layout.BarY),
		BarW = scaledPixels(layout.BarW),
		BarH = scaledPixels(layout.BarH),
		BadgeX = scaledPixels(layout.BadgeX),
		BadgeY = scaledPixels(layout.BadgeY),
		BadgeW = scaledPixels(layout.BadgeW),
		BadgeH = scaledPixels(layout.BadgeH),
		DarkX = scaledPixels(layout.DarkX),
		DarkY = scaledPixels(layout.DarkY),
		DarkW = scaledPixels(layout.DarkW),
		DarkH = scaledPixels(layout.DarkH),
		RowX = scaledPixels(layout.RowX),
		RowY = scaledPixels(layout.RowY),
		RowW = scaledPixels(layout.RowW),
		RowH = scaledPixels(layout.RowH),
		LabelX = scaledPixels(layout.LabelX),
		LabelY = scaledPixels(layout.LabelY),
		LabelW = scaledPixels(layout.LabelW),
	}
end

-- UIScale 로 키우면 빌보드 왼쪽의 레벨과 왕관이 잘립니다. 배율을 칸 크기에 넣습니다.
local function scaleWidgetLayout(layout: ElementStatusVisualData.WidgetLayout, factor: number): ElementStatusVisualData.WidgetLayout
	local function s(value: number): number
		return math.max(0, math.floor(value * factor + 0.5))
	end

	return {
		BillboardWidth = s(layout.BillboardWidth),
		BillboardHeight = s(layout.BillboardHeight),
		BarX = s(layout.BarX),
		BarY = s(layout.BarY),
		BarW = s(layout.BarW),
		BarH = s(layout.BarH),
		BadgeX = s(layout.BadgeX),
		BadgeY = s(layout.BadgeY),
		BadgeW = s(layout.BadgeW),
		BadgeH = s(layout.BadgeH),
		DarkX = s(layout.DarkX),
		DarkY = s(layout.DarkY),
		DarkW = s(layout.DarkW),
		DarkH = s(layout.DarkH),
		RowX = s(layout.RowX),
		RowY = s(layout.RowY),
		RowW = s(layout.RowW),
		RowH = s(layout.RowH),
		LabelX = s(layout.LabelX),
		LabelY = s(layout.LabelY),
		LabelW = s(layout.LabelW),
	}
end

-- 레벨 배지 위에 보스 아이콘이 들어갈 칸을 빌보드 안에 잡습니다.
local function reserveBossIcon(layout: ElementStatusVisualData.WidgetLayout, gap: number): ElementStatusVisualData.WidgetLayout
	local pad = math.max(layout.BadgeW, layout.BadgeH) + gap
	return {
		BillboardWidth = layout.BillboardWidth,
		BillboardHeight = layout.BillboardHeight + pad,
		BarX = layout.BarX,
		BarY = layout.BarY + pad,
		BarW = layout.BarW,
		BarH = layout.BarH,
		BadgeX = layout.BadgeX,
		BadgeY = layout.BadgeY + pad,
		BadgeW = layout.BadgeW,
		BadgeH = layout.BadgeH,
		DarkX = layout.DarkX,
		DarkY = layout.DarkY + pad,
		DarkW = layout.DarkW,
		DarkH = layout.DarkH,
		RowX = layout.RowX,
		RowY = layout.RowY + pad,
		RowW = layout.RowW,
		RowH = layout.RowH,
		LabelX = layout.LabelX,
		LabelY = layout.LabelY + pad,
		LabelW = layout.LabelW,
	}
end

local function applyReadableText(label: TextLabel, textSize: number)
	label.TextScaled = false
	label.TextSize = scaledPixels(textSize)
	label.TextColor3 = ColorConstants.HealthBar.Text
	label.TextStrokeTransparency = 1
	label.TextTruncate = Enum.TextTruncate.None
	local stroke = Instance.new("UIStroke")
	stroke.Name = "TextStroke"
	stroke.Color = HP_TEXT_STROKE_COLOR
	stroke.Thickness = scaledPixels(1)
	stroke.Transparency = 0.15
	stroke.Parent = label
end

local function createHealthValueLabel(container: Frame): TextLabel
	local label = TextLabelUtil.create()
	label.Name = "HealthValue"
	label.BackgroundTransparency = 1
	label.AnchorPoint = Vector2.new(0.5, 1)
	-- 라벨 하단이 HP 게이지 상단(y=4)과 살짝 겹치도록 배치
	label.Position = UDim2.new(0.5, 0, 0, 5)
	label.Size = UDim2.fromOffset(50, 16)
	label.ZIndex = 3
	label.Font = Enum.Font.GothamBold
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Parent = container
	return label
end

local function findAdornee(model: Model): BasePart?
	local head = model:FindFirstChild("Head")
	if head ~= nil and head:IsA("BasePart") then
		return head
	end

	local root = model:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root
	end

	return model:FindFirstChildWhichIsA("BasePart", true)
end

local function waitForAdornee(model: Model): BasePart?
	local deadline = os.clock() + UNIT_READY_TIMEOUT
	while model.Parent ~= nil and os.clock() < deadline do
		local adornee = findAdornee(model)
		if adornee ~= nil then
			return adornee
		end

		task.wait(0.1)
	end

	return findAdornee(model)
end

local function waitForUnitReady(model: Model): boolean
	local deadline = os.clock() + UNIT_READY_TIMEOUT
	while model.Parent ~= nil and os.clock() < deadline do
		if typeof(model:GetAttribute("MaxHealth")) == "number" and resolveTeamType(model) ~= nil then
			local adornee = findAdornee(model)
			if adornee ~= nil and adornee.Parent ~= nil then
				return true
			end
		end

		task.wait(0.05)
	end

	if model.Parent == nil or typeof(model:GetAttribute("MaxHealth")) ~= "number" or resolveTeamType(model) == nil then
		return false
	end

	local adornee = findAdornee(model)
	return adornee ~= nil and adornee.Parent ~= nil
end

local function readLiveModelScale(model: Model): number
	local ok, scale = pcall(function()
		return model:GetScale()
	end)
	if ok and typeof(scale) == "number" and scale > 0 and scale == scale then
		return scale
	end
	return 1
end

-- 보스 등급 스케일은 큰 게이지가 맞습니다. 풀에 남은 스케일은 시트 크기로 되돌려 프로필을 고릅니다.
local function gaugeProfileHeight(model: Model, rawHeight: number): number
	if model:GetAttribute("IsBoss") == true then
		return rawHeight
	end

	local unitType = model:GetAttribute("UnitType")
	if typeof(unitType) ~= "number" then
		return rawHeight
	end

	local modelStats = UnitModelData.getModel(unitType)
	if modelStats == nil or modelStats.Scale <= 0 then
		return rawHeight
	end

	local authored = if model:GetAttribute("UsesUnitAsset") == true then modelStats.Scale else 1
	return ElementStatusVisualData.gaugeBoundsHeight(rawHeight, readLiveModelScale(model), authored)
end

local function restoreDesignedBillboardSize(billboard: BillboardGui)
	local width = billboard:GetAttribute(DESIGNED_WIDTH_ATTRIBUTE)
	local height = billboard:GetAttribute(DESIGNED_HEIGHT_ATTRIBUTE)
	local distance = billboard:GetAttribute(DESIGNED_DISTANCE_ATTRIBUTE)
	if typeof(width) == "number" and typeof(height) == "number" and width > 0 and height > 0 then
		local size = billboard.Size
		if size.X.Scale ~= 0 or size.Y.Scale ~= 0 or math.abs(size.X.Offset - width) > 0.5 or math.abs(size.Y.Offset - height) > 0.5 then
			billboard.Size = UDim2.fromOffset(width, height)
		end
	end
	if typeof(distance) == "number" and distance > 0 and billboard.MaxDistance ~= distance then
		billboard.MaxDistance = distance
	end
	if billboard.StudsOffset ~= Vector3.zero then
		billboard.StudsOffset = Vector3.zero
	end
	if billboard.StudsOffsetWorldSpace ~= Vector3.zero then
		billboard.StudsOffsetWorldSpace = Vector3.zero
	end
	local container = billboard:FindFirstChild("Container")
	local uiScale = if container ~= nil then container:FindFirstChild("UnitGaugeScale") else nil
	if uiScale ~= nil and uiScale:IsA("UIScale") then
		local designed = uiScale:GetAttribute(DESIGNED_UI_SCALE_ATTRIBUTE)
		if typeof(designed) == "number" and math.abs(uiScale.Scale - designed) > 0.001 then
			uiScale.Scale = designed
		end
	end
end

local function createHealthBar(model: Model, moveType: Enums.MoveType?): BarWidgets?
	if model.Parent == nil then
		return nil
	end

	local adornee = waitForAdornee(model)
	if adornee == nil or adornee.Parent == nil or not adornee:IsDescendantOf(model) then
		adornee = findAdornee(model)
	end
	if adornee == nil or adornee.Parent == nil then
		return nil
	end

	local existing = model:FindFirstChild(BILLBOARD_NAME, true)
	if existing ~= nil and existing:IsA("BillboardGui") then
		existing:Destroy()
	end

	local hasHead = model:FindFirstChild("Head", true) ~= nil
	local boundsHeight = 0
	local boundsOk, _boundsCFrame, boundsSize = pcall(model.GetBoundingBox, model)
	if boundsOk and typeof(boundsSize) == "Vector3" then
		boundsHeight = boundsSize.Y
	end
	local towerProfile = ElementStatusVisualData.useTowerProfile(moveType, hasHead, gaugeProfileHeight(model, boundsHeight))
	local isBossUnit = model:GetAttribute("IsBoss") == true
	local readableScale = readPresentationScale()
	local readable = readableScale >= 1
	if readable then
		viewportScale = readableScale
	end
	local enlargeGauge = ElementStatusVisualData.useLargeGauge(moveType, isBossUnit)
	local design = if enlargeGauge then LARGE_GAUGE else UNIT_GAUGE
	local layout = if readable
		then scaleLayout(ElementStatusVisualData.widgetLayout(design.BarW, {
			BarH = design.BarH,
			BadgeW = design.BadgeW,
			BadgeH = design.BadgeH,
			LabelH = design.LabelH,
			DarkW = design.DarkW,
			DarkH = design.DarkH,
			RowH = design.RowH,
			RowGap = design.RowGap,
			DarkGap = design.DarkGap,
		}))
		else ElementStatusVisualData.widgetLayout(ElementStatusVisualData.profile(enlargeGauge).Width - 15)
	local isRaidBoss = model:GetAttribute("IsRaidBoss") == true
	local showBossMark = isBossUnit and not isRaidBoss
	local bossIconGap = 0
	if showBossMark then
		bossIconGap = if readable then scaledPixels(2) else 2
		layout = reserveBossIcon(layout, bossIconGap)
	end
	-- 화면이 1920 보다 작으면 예전처럼 배율로 크기를 맞춥니다. 보스만 1.3배입니다.
	local gaugeFactor = 1
	if not readable and (isBossUnit or not enlargeGauge) then
		local baseScale = if enlargeGauge then 1 else UNIT_HP_GAUGE_SCALE
		gaugeFactor = if isBossUnit then baseScale * BossRules.GaugeScale else baseScale
	end
	if gaugeFactor ~= 1 then
		layout = scaleWidgetLayout(layout, gaugeFactor)
		if bossIconGap > 0 then
			bossIconGap = math.max(1, math.floor(bossIconGap * gaugeFactor + 0.5))
		end
	end
	local cornerRadius = if readable then scaledPixels(design.Corner) else math.max(1, math.floor(2 * gaugeFactor + 0.5))
	local trackTransparency = if readable then HP_TRACK_TRANSPARENCY else 0.45
	local compactText = math.max(1, math.floor(11 * gaugeFactor + 0.5))
	local healthText = math.max(1, math.floor(16 * gaugeFactor + 0.5))

	local billboard = Instance.new("BillboardGui")
	billboard.Name = BILLBOARD_NAME
	billboard.Adornee = adornee
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	-- 전장을 멀리 보면 소환 유닛이 120스터드를 넘긴다. 그 거리에서도 게이지가 보여야 한다.
	billboard.MaxDistance = 10000
	billboard.Size = UDim2.fromOffset(layout.BillboardWidth, layout.BillboardHeight)
	billboard.StudsOffset = Vector3.zero
	billboard.StudsOffsetWorldSpace = Vector3.zero
	billboard.ClipsDescendants = false
	local ownerUserId = model:GetAttribute("OwnerUserId")
	if typeof(ownerUserId) == "number" then
		billboard:SetAttribute("HealthBarOwnerUserId", ownerUserId)
	end
	local moveTypeValue = model:GetAttribute("MoveType")
	if typeof(moveTypeValue) == "string" then
		billboard:SetAttribute("HealthBarMoveType", moveTypeValue)
	end
	billboard:SetAttribute(DESIGNED_WIDTH_ATTRIBUTE, layout.BillboardWidth)
	billboard:SetAttribute(DESIGNED_HEIGHT_ATTRIBUTE, layout.BillboardHeight)
	billboard:SetAttribute(DESIGNED_DISTANCE_ATTRIBUTE, billboard.MaxDistance)
	-- 모델 아래에 두면 이후 ScaleTo 가 이 게이지의 Offset 크기를 함께 키웁니다.
	billboard.Parent = getAnchorFolder()

	local container = Instance.new("Frame")
	container.Name = "Container"
	container.BackgroundTransparency = 1
	container.Size = UDim2.fromScale(1, 1)
	container.ClipsDescendants = false
	container.Parent = billboard

	-- Level 숫자보다 조금 큰 배지 배경으로 가독성 확보
	local levelBadge = Instance.new("Frame")
	levelBadge.Name = "LevelBadge"
	levelBadge.BackgroundColor3 = ColorConstants.HealthBar.Background
	levelBadge.BackgroundTransparency = trackTransparency
	levelBadge.BorderSizePixel = 0
	levelBadge.Position = UDim2.fromOffset(layout.BadgeX, layout.BadgeY)
	levelBadge.Size = UDim2.fromOffset(layout.BadgeW, layout.BadgeH)
	levelBadge.Parent = container

	local levelBadgeCorner = Instance.new("UICorner")
	levelBadgeCorner.CornerRadius = UDim.new(0, cornerRadius)
	levelBadgeCorner.Parent = levelBadge

	local levelLabel = TextLabelUtil.create()
	levelLabel.Name = "Level"
	levelLabel.BackgroundTransparency = 1
	levelLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	levelLabel.Position = UDim2.fromScale(0.5, 0.5)
	levelLabel.Size = UDim2.fromScale(1, 1)
	levelLabel.Font = Enum.Font.GothamBold
	if readable then
		applyReadableText(levelLabel, design.LevelText)
	else
		levelLabel.TextSize = compactText
		levelLabel.TextColor3 = ColorConstants.HealthBar.Text
		levelLabel.TextStrokeTransparency = 0.25
	end
	levelLabel.TextXAlignment = Enum.TextXAlignment.Center
	levelLabel.TextYAlignment = Enum.TextYAlignment.Center
	levelLabel.Parent = levelBadge

	local barBackground = Instance.new("Frame")
	barBackground.Name = "BarBackground"
	barBackground.BackgroundColor3 = ColorConstants.HealthBar.Background
	barBackground.BackgroundTransparency = trackTransparency
	barBackground.BorderSizePixel = 0
	-- 레벨 배지 오른쪽 HP 게이지. 폭은 상태 유무와 상관없이 고정됩니다.
	barBackground.Position = UDim2.fromOffset(layout.BarX, layout.BarY)
	barBackground.Size = UDim2.fromOffset(layout.BarW, layout.BarH)
	barBackground.Parent = container

	local backgroundCorner = Instance.new("UICorner")
	backgroundCorner.CornerRadius = UDim.new(0, cornerRadius)
	backgroundCorner.Parent = barBackground

	local teamType = resolveTeamType(model)
	local bossColor = model:GetAttribute("BossGaugeColor")
	local fillFrame = Instance.new("Frame")
	fillFrame.Name = "Fill"
	fillFrame.BackgroundColor3 = if typeof(bossColor) == "Color3"
		then bossColor
		elseif teamType ~= nil then getHealthFillColor(teamType)
		else HP_FILL_COLOR_BLUE
	fillFrame.BorderSizePixel = 0
	fillFrame.Size = UDim2.fromScale(1, 1)
	fillFrame.Parent = barBackground

	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, cornerRadius)
	fillCorner.Parent = fillFrame

	local alwaysVisible = shouldAlwaysShowGauge(moveType) or isBossUnit
	local healthValueLabel = createHealthValueLabel(container)
	healthValueLabel.Visible = showHealthNumbers
	healthValueLabel.Position = UDim2.fromOffset(layout.LabelX, layout.LabelY)
	healthValueLabel.Size = UDim2.fromOffset(layout.LabelW, if readable then scaledPixels(design.LabelH) else healthText)
	if readable then
		applyReadableText(healthValueLabel, design.HealthText)
	else
		healthValueLabel.TextSize = healthText
		healthValueLabel.TextColor3 = ColorConstants.HealthBar.Text
		healthValueLabel.TextStrokeTransparency = 0.2
	end

	local darkColumn = Instance.new("Frame")
	darkColumn.Name = "ElementStatusDark"
	darkColumn.BackgroundTransparency = 1
	darkColumn.BorderSizePixel = 0
	darkColumn.Position = UDim2.fromOffset(layout.DarkX, layout.DarkY)
	darkColumn.Size = UDim2.fromOffset(layout.DarkW, layout.DarkH)
	darkColumn.Visible = false
	darkColumn.ZIndex = 2
	darkColumn.Parent = container
	ElementStatusVisualUtil.buildDarkColumn(darkColumn)

	local ribbon = Instance.new("Frame")
	ribbon.Name = "ElementStatusRibbon"
	ribbon.BackgroundTransparency = 1
	ribbon.BorderSizePixel = 0
	ribbon.Position = UDim2.fromOffset(layout.RowX, layout.RowY)
	ribbon.Size = UDim2.fromOffset(layout.RowW, layout.RowH)
	ribbon.Visible = false
	ribbon.ZIndex = 2
	ribbon.Parent = container
	ElementStatusVisualUtil.buildRibbon(ribbon, layout.RowW)

	-- 레이드가 아닌 던전 보스는 게이지 왼쪽 레벨과, 그 바로 위 보스 아이콘을 보여 줍니다.
	if showBossMark then
		levelBadge.ClipsDescendants = false
		local iconSize = math.max(layout.BadgeW, layout.BadgeH)
		local bossIcon = Instance.new("ImageLabel")
		bossIcon.Name = "BossIcon"
		bossIcon.BackgroundTransparency = 1
		bossIcon.AnchorPoint = Vector2.new(0.5, 1)
		bossIcon.Position = UDim2.fromOffset(layout.BadgeX + math.floor(layout.BadgeW * 0.5), layout.BadgeY - bossIconGap)
		bossIcon.Size = UDim2.fromOffset(iconSize, iconSize)
		bossIcon.ScaleType = Enum.ScaleType.Fit
		bossIcon.ZIndex = 6
		bossIcon.Parent = container
		ItemIconUtil.apply(bossIcon, BossRules.IconItemId)
		if typeof(bossColor) == "Color3" then
			bossIcon.ImageColor3 = bossColor
		end
	end

	-- 레이드 보스만 머리 위 체력 바와 숫자, 그 바의 레벨 칩을 숨깁니다. 상태 효과는 남깁니다.
	barBackground.Visible = not isRaidBoss
	levelBadge.Visible = not isRaidBoss
	healthValueLabel.Visible = not isRaidBoss
	darkColumn.Visible = not isRaidBoss

	return {
		Billboard = billboard,
		LevelLabel = levelLabel,
		FillFrame = fillFrame,
		HealthValueLabel = healthValueLabel,
		AlwaysVisible = alwaysVisible,
		ShowHealthValue = true,
		Revealed = alwaysVisible,
		LastHealth = nil,
		Anchor = nil,
		UprightOffsetY = nil,
		AnchorSettled = false,
		Releasing = false,
		RebuildScheduled = false,
		ModelHidden = false,
		SettledCenter = nil,
		HasHead = hasHead,
		BoundsHeight = boundsHeight,
		NamedAnchor = nil,
		NamedTarget = nil,
		UseBoundsTop = towerProfile,
		BoundsOffset = nil,
		BoundsMeasuredAt = nil,
	}
end

local function getHealthRatio(health: number, maxHealth: number): number
	if maxHealth <= 0 then
		return 0
	end

	return math.clamp(health / maxHealth, 0, 1)
end

local rebuildToken: { [Model]: number } = {}
local watchGeneration: { [Model]: number } = {}
local destroyHealthBar: (Model) -> ()

local function isInstanceAlive(instance: Instance?): boolean
	if instance == nil then
		return false
	end

	local ok, parent = pcall(function()
		return instance.Parent
	end)
	return ok and parent ~= nil
end

local function isUnderUnits(model: Model): boolean
	local parent = model.Parent
	return parent ~= nil and parent:IsA("Folder") and parent.Name == "Units" and parent:IsDescendantOf(Workspace)
end

local function applyVisibility(widgets: BarWidgets, model: Model)
	if not isInstanceAlive(widgets.Billboard) then
		return
	end

	local unitState = model:GetAttribute("UnitState")
	if unitState == Enums.UnitState.Dead or model.Parent == nil then
		widgets.Billboard.Enabled = false
		return
	end

	widgets.Billboard.Enabled = widgets.AlwaysVisible or widgets.Revealed or statusForced[model] == true
	local hideRaidBossHp = model:GetAttribute("IsRaidBoss") == true
	if widgets.HealthValueLabel ~= nil then
		widgets.HealthValueLabel.Visible = showHealthNumbers and not hideRaidBossHp
	end
	local bar = widgets.FillFrame.Parent
	if bar ~= nil and bar:IsA("GuiObject") and bar.Name == "BarBackground" then
		bar.Visible = not hideRaidBossHp
	end
	local badge = widgets.LevelLabel.Parent
	if badge ~= nil and badge:IsA("GuiObject") and badge.Name == "LevelBadge" then
		badge.Visible = not hideRaidBossHp
	end
	local container = widgets.Billboard:FindFirstChild("Container")
	local bossIcon = if container ~= nil then container:FindFirstChild("BossIcon") else nil
	if bossIcon ~= nil and bossIcon:IsA("GuiObject") then
		bossIcon.Visible = not hideRaidBossHp
	end
	if hideRaidBossHp then
		local container = widgets.Billboard:FindFirstChild("Container")
		local darkColumn = if container ~= nil then container:FindFirstChild("ElementStatusDark") else nil
		if darkColumn ~= nil and darkColumn:IsA("GuiObject") then
			darkColumn.Visible = false
		end
	end
end

local function getCenterPosition(model: Model): Vector3
	local root = model:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root.Position
	end

	return model:GetPivot().Position
end

local function readSheetScale(model: Model): number
	local unitType = model:GetAttribute("UnitType")
	if typeof(unitType) == "number" then
		local modelStats = UnitModelData.getModel(unitType)
		if modelStats ~= nil and modelStats.Scale > 0 then
			return modelStats.Scale
		end
	end

	local ok, scale = pcall(function()
		return model:GetScale()
	end)
	if ok and typeof(scale) == "number" and scale > 0 then
		return scale
	end

	return 1
end

-- Height 1 은 기존 높이와 같습니다. 1보다 작으면 스케일이 적용된 높이를 그 비율만큼 낮춥니다.
local function readSheetHeightRatio(model: Model): number
	local unitType = model:GetAttribute("UnitType")
	if typeof(unitType) ~= "number" then
		return 1
	end

	local modelStats = UnitModelData.getModel(unitType)
	if modelStats == nil or modelStats.Height <= 0 then
		return 1
	end

	return modelStats.Height
end

local function readBossHeightLift(model: Model): number
	if model:GetAttribute("IsBoss") ~= true then
		return 0
	end

	local gradeId = model:GetAttribute("BossGrade")
	if typeof(gradeId) ~= "number" then
		return 0
	end

	local grade = BossGradeData.get(math.floor(gradeId))
	if grade == nil then
		return 0
	end

	return grade.Height
end

local function measureUprightOffsetY(model: Model): number
	local root = model:FindFirstChild("HumanoidRootPart")
	local head = model:FindFirstChild("Head", true)
	local offsetY = HEAD_OFFSET.Y
	if root ~= nil and root:IsA("BasePart") and head ~= nil and head:IsA("BasePart") then
		offsetY = (head.Position.Y - root.Position.Y) + HEAD_OFFSET.Y
	end

	if readSheetScale(model) >= LARGE_UNIT_SCALE_THRESHOLD then
		offsetY *= LARGE_UNIT_HP_HEIGHT_SCALE
	end
	offsetY *= readSheetHeightRatio(model)
	return offsetY + readBossHeightLift(model)
end

-- 짧은 화면에서 픽셀 게이지가 유닛을 더 덮는 만큼만 월드 위로 올립니다.
-- StudsOffset 은 빌보드 크기를 0으로 만들어 게이지가 사라지므로 쓰지 않습니다.
local function screenClearanceStuds(worldPosition: Vector3, halfPixels: number): number
	local camera = Workspace.CurrentCamera
	if camera == nil or halfPixels <= 0 then
		return 0
	end

	local viewportY = camera.ViewportSize.Y
	if viewportY < 100 then
		return 0
	end

	local depth = (worldPosition - camera.CFrame.Position):Dot(camera.CFrame.LookVector)
	if depth <= 0.1 then
		return 0
	end

	local actual = IngameConstants.verticalStudsPerPixel(depth, camera.FieldOfView, viewportY)
	local reference = IngameConstants.referenceVerticalStudsPerPixel(depth)
	local lift = (actual - reference) * halfPixels
	if lift ~= lift then
		return 0
	end
	return math.clamp(lift, 0, MAX_SCREEN_CLEARANCE_STUDS)
end

function getAnchorFolder(): Folder
	local existing = Workspace:FindFirstChild(ANCHOR_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = ANCHOR_FOLDER_NAME
	folder.Parent = Workspace
	return folder
end

local function removeUprightModel(model: Model)
	uprightListed[model] = nil
	for index = #uprightModels, 1, -1 do
		if uprightModels[index] == model then
			table.remove(uprightModels, index)
		end
	end

	if #uprightModels == 0 and uprightRenderConnection ~= nil then
		uprightRenderConnection:Disconnect()
		uprightRenderConnection = nil
	end
end

local function stepUprightAnchors()
	local staleModels: { Model } = {}
	for index = #uprightModels, 1, -1 do
		local model = uprightModels[index]
		local widgets = barWidgets[model]
		local anchor = if widgets ~= nil then widgets.Anchor else nil
		if widgets == nil then
			uprightListed[model] = nil
			table.remove(uprightModels, index)
			continue
		end

		if model.Parent == nil or model:GetAttribute("UnitState") == Enums.UnitState.Dead or not isUnderUnits(model) then
			table.insert(staleModels, model)
			uprightListed[model] = nil
			table.remove(uprightModels, index)
			continue
		end

		if widgets.NamedAnchor == true then
			local named = widgets.NamedTarget
			local namedAnchor = widgets.Anchor
			if named ~= nil and namedAnchor ~= nil and isInstanceAlive(named) and isInstanceAlive(namedAnchor) then
				local world: Vector3? = nil
				if named:IsA("Attachment") then
					world = named.WorldPosition
				elseif named:IsA("BasePart") then
					world = named.Position
				end
				if world ~= nil then
					namedAnchor.CFrame = CFrame.new(world)
				end
				if isInstanceAlive(widgets.Billboard) then
					widgets.Billboard.Adornee = namedAnchor
					widgets.Billboard.Parent = namedAnchor
					restoreDesignedBillboardSize(widgets.Billboard)
				end
			elseif isInstanceAlive(widgets.Billboard) then
				restoreDesignedBillboardSize(widgets.Billboard)
			end
			continue
		end
		if anchor == nil or not isInstanceAlive(anchor) then
			uprightListed[model] = nil
			table.remove(uprightModels, index)
			continue
		end

		local locomoting = model:GetAttribute("UnitState") == Enums.UnitState.Moving
		local center = getCenterPosition(model)
		local moved = widgets.SettledCenter == nil
			or (center - widgets.SettledCenter).Magnitude > ElementStatusVisualData.AnchorMoveThreshold
		if widgets.UseBoundsTop == true and (widgets.BoundsOffset == nil or os.clock() - (widgets.BoundsMeasuredAt or 0) >= 1) then
			local ok, boxCFrame, boxSize = pcall(model.GetBoundingBox, model)
			if ok and typeof(boxCFrame) == "CFrame" and typeof(boxSize) == "Vector3" then
				local top = boxCFrame.Position + Vector3.new(0, boxSize.Y * 0.5 + ElementStatusVisualData.TowerAnchorPadding, 0)
				widgets.BoundsOffset = top - center
				widgets.BoundsHeight = boxSize.Y
				widgets.BoundsMeasuredAt = os.clock()
			end
		end
		local offset = if widgets.UseBoundsTop == true and widgets.BoundsOffset ~= nil
			then widgets.BoundsOffset
			else Vector3.new(0, widgets.UprightOffsetY or HEAD_OFFSET.Y, 0)
		local base = center + offset
		if not locomoting and widgets.AnchorSettled and not moved and widgets.SettledCenter ~= nil then
			base = widgets.SettledCenter + offset
		end
		local clearance = 0
		if isInstanceAlive(widgets.Billboard) then
			restoreDesignedBillboardSize(widgets.Billboard)
			clearance = screenClearanceStuds(base, widgets.Billboard.Size.Y.Offset * 0.5)
		end
		anchor.CFrame = CFrame.new(base + Vector3.new(0, clearance, 0))
		if locomoting or not widgets.AnchorSettled or moved then
			widgets.AnchorSettled = not locomoting
			widgets.SettledCenter = center
		end
		local shouldShow = widgets.AlwaysVisible or widgets.Revealed or statusForced[model] == true
		if widgets.ModelHidden or (isInstanceAlive(widgets.Billboard) and widgets.Billboard.Enabled ~= shouldShow) then
			widgets.ModelHidden = false
			applyVisibility(widgets, model)
		end
	end

	if #uprightModels == 0 and uprightRenderConnection ~= nil then
		uprightRenderConnection:Disconnect()
		uprightRenderConnection = nil
	end

	for _, model in staleModels do
		destroyHealthBar(model)
	end
end

local function ensureUprightRender()
	if uprightRenderConnection ~= nil or #uprightModels == 0 then
		return
	end

	uprightRenderConnection = RunService.PreRender:Connect(stepUprightAnchors)
end

local function findNamedStatusAnchor(model: Model): Instance?
	local healthAnchor = model:FindFirstChild("HealthStatusAnchor", true)
	if healthAnchor ~= nil and (healthAnchor:IsA("BasePart") or healthAnchor:IsA("Attachment")) then
		return healthAnchor
	end
	local statusAnchor = model:FindFirstChild("StatusAnchor", true)
	if statusAnchor ~= nil and (statusAnchor:IsA("BasePart") or statusAnchor:IsA("Attachment")) then
		return statusAnchor
	end
	return nil
end

-- 일반 유닛은 중심축 위 고정 높이, 대형 모델은 시각 바운드 상단 또는 지정 앵커를 씁니다.
local function useUprightAnchor(model: Model, widgets: BarWidgets)
	local named = findNamedStatusAnchor(model)
	if named ~= nil then
		local world: Vector3? = nil
		if named:IsA("Attachment") then
			world = named.WorldPosition
		elseif named:IsA("BasePart") then
			world = named.Position
		end
		if world ~= nil then
			if not isInstanceAlive(widgets.Anchor) then
				local anchor = Instance.new("Part")
				anchor.Name = "HealthBarAnchor"
				anchor.Anchored = true
				anchor.CanCollide = false
				anchor.CanQuery = false
				anchor.CanTouch = false
				anchor.CastShadow = false
				anchor.Transparency = 1
				anchor.Size = Vector3.new(0.2, 0.2, 0.2)
				anchor.CFrame = CFrame.new(world)
				anchor.Parent = getAnchorFolder()
				widgets.Anchor = anchor
			elseif widgets.Anchor ~= nil then
				widgets.Anchor.CFrame = CFrame.new(world)
			end
			widgets.UseBoundsTop = false
			widgets.NamedAnchor = true
			widgets.NamedTarget = named
			local anchor = widgets.Anchor
			if anchor ~= nil and isInstanceAlive(widgets.Billboard) then
				-- 모델 파트를 Adornee 로 두면 그 모델의 Scale 만큼 게이지가 커집니다.
				widgets.Billboard.Adornee = anchor
				widgets.Billboard.Parent = anchor
				restoreDesignedBillboardSize(widgets.Billboard)
			end
			if not uprightListed[model] then
				uprightListed[model] = true
				table.insert(uprightModels, model)
				ensureUprightRender()
			end
			return
		end
	end

	widgets.NamedAnchor = nil
	widgets.NamedTarget = nil
	local hasHead = if widgets.HasHead ~= nil then widgets.HasHead else model:FindFirstChild("Head", true) ~= nil
	local boundsHeight = widgets.BoundsHeight or 0
	widgets.UseBoundsTop = ElementStatusVisualData.useTowerProfile(
		resolveMoveType(model),
		hasHead == true,
		gaugeProfileHeight(model, boundsHeight)
	)
	if not isInstanceAlive(widgets.Anchor) then
		local offsetY = measureUprightOffsetY(model)
		local center = getCenterPosition(model)
		local offset = Vector3.new(0, offsetY, 0)
		if widgets.UseBoundsTop == true then
			local ok, boxCFrame, boxSize = pcall(model.GetBoundingBox, model)
			if ok and typeof(boxCFrame) == "CFrame" and typeof(boxSize) == "Vector3" then
				local topY = ElementStatusVisualData.towerAnchorY(boxCFrame.Position.Y, boxSize.Y)
				offset = Vector3.new(boxCFrame.Position.X - center.X, topY - center.Y, boxCFrame.Position.Z - center.Z)
				widgets.BoundsOffset = offset
				widgets.BoundsHeight = boxSize.Y
				widgets.BoundsMeasuredAt = os.clock()
			end
		end
		local anchor = Instance.new("Part")
		anchor.Name = "HealthBarAnchor"
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.CastShadow = false
		anchor.Transparency = 1
		anchor.Size = Vector3.new(0.2, 0.2, 0.2)
		anchor.CFrame = CFrame.new(center + offset)
		anchor.Parent = getAnchorFolder()
		widgets.Anchor = anchor
		widgets.UprightOffsetY = offsetY
		widgets.AnchorSettled = model:GetAttribute("UnitState") ~= Enums.UnitState.Moving
		widgets.SettledCenter = center
	end

	local anchor = widgets.Anchor
	if anchor == nil or not isInstanceAlive(widgets.Billboard) then
		return
	end

	widgets.Billboard.StudsOffset = Vector3.zero
	widgets.Billboard.StudsOffsetWorldSpace = Vector3.zero
	widgets.Billboard.Adornee = anchor
	widgets.Billboard.Parent = anchor
	if not uprightListed[model] then
		uprightListed[model] = true
		table.insert(uprightModels, model)
		ensureUprightRender()
	end
end

local function ensureHeadAdornee(model: Model, widgets: BarWidgets)
	if widgets.Anchor ~= nil then
		if isInstanceAlive(widgets.Anchor) and widgets.Billboard.Adornee ~= widgets.Anchor then
			widgets.Billboard.Adornee = widgets.Anchor
			widgets.Billboard.Parent = widgets.Anchor
		end
		return
	end

	local current = widgets.Billboard.Adornee
	if current ~= nil and isInstanceAlive(current) and current:IsA("BasePart") and current:IsDescendantOf(model) then
		return
	end

	local nextAdornee = findAdornee(model)
	if nextAdornee ~= nil then
		widgets.Billboard.Adornee = nextAdornee
	end
end

local function widgetsNeedRebuild(widgets: BarWidgets): boolean
	if not isInstanceAlive(widgets.Billboard) then
		return true
	end

	if widgets.Anchor ~= nil and not isInstanceAlive(widgets.Anchor) then
		return true
	end

	return false
end

local function releaseWidgets(model: Model)
	local widgets = barWidgets[model]
	if widgets == nil then
		removeUprightModel(model)
		return
	end

	widgets.Releasing = true
	removeUprightModel(model)
	local anchor = widgets.Anchor
	local billboard = widgets.Billboard
	widgets.Anchor = nil
	if isInstanceAlive(anchor) then
		anchor:Destroy()
	end
	if isInstanceAlive(billboard) then
		billboard:Destroy()
	end
	barWidgets[model] = nil
end

local function updateHealthBar(model: Model, widgets: BarWidgets)
	if not isInstanceAlive(widgets.Billboard) then
		return
	end

	restoreDesignedBillboardSize(widgets.Billboard)
	useUprightAnchor(model, widgets)
	ensureHeadAdornee(model, widgets)

	local healthValue = model:GetAttribute("Health")
	local maxHealthValue = model:GetAttribute("MaxHealth")
	local levelValue = model:GetAttribute("UnitLevel")
	if model:GetAttribute("UnitState") == Enums.UnitState.Dead or not isUnderUnits(model) then
		destroyHealthBar(model)
		return
	end
	if typeof(healthValue) ~= "number" or typeof(maxHealthValue) ~= "number" then
		widgets.Revealed = false
		widgets.LastHealth = nil
		revealedBars[model] = nil
		widgets.Billboard.Enabled = false
		return
	end

	local ratio = getHealthRatio(healthValue, maxHealthValue)
	widgets.FillFrame.Size = UDim2.fromScale(ratio, 1)
	local bossColor = model:GetAttribute("BossGaugeColor")
	local teamType = resolveTeamType(model)
	if typeof(bossColor) == "Color3" then
		widgets.FillFrame.BackgroundColor3 = bossColor
	elseif teamType ~= nil then
		widgets.FillFrame.BackgroundColor3 = getHealthFillColor(teamType)
	end

	if typeof(levelValue) == "number" then
		widgets.LevelLabel.Text = tostring(levelValue)
	end

	if widgets.ShowHealthValue and widgets.HealthValueLabel ~= nil then
		widgets.HealthValueLabel.Text = tostring(math.floor(healthValue + 0.5))
	end

	if not widgets.AlwaysVisible then
		if revealedBars[model] == true then
			widgets.Revealed = true
		elseif widgets.LastHealth ~= nil and healthValue ~= widgets.LastHealth then
			widgets.Revealed = true
		elseif healthValue < maxHealthValue then
			widgets.Revealed = true
		end
		widgets.LastHealth = healthValue
		if widgets.Revealed then
			revealedBars[model] = true
		end
	end

	applyVisibility(widgets, model)
end

local rebuildHealthBar: (Model) -> ()
local scheduleRebuild: (Model, BarWidgets) -> ()

scheduleRebuild = function(model: Model, widgets: BarWidgets)
	if widgets.Releasing or widgets.RebuildScheduled then
		return
	end

	widgets.RebuildScheduled = true
	task.defer(function()
		if barWidgets[model] ~= widgets then
			return
		end
		widgets.RebuildScheduled = false
		if model.Parent == nil then
			return
		end
		rebuildHealthBar(model)
	end)
end

local function bindBillboardLifetime(model: Model, widgets: BarWidgets)
	widgets.Billboard.Destroying:Connect(function()
		scheduleRebuild(model, widgets)
	end)
	widgets.Billboard.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			scheduleRebuild(model, widgets)
		end
	end)
end

rebuildHealthBar = function(model: Model)
	local token = (rebuildToken[model] or 0) + 1
	rebuildToken[model] = token

	local previous = barWidgets[model]
	local revealed = revealedBars[model] == true or (previous ~= nil and previous.Revealed)
	local lastHealth = if previous ~= nil then previous.LastHealth else nil
	releaseWidgets(model)

	if model.Parent == nil or rebuildToken[model] ~= token then
		return
	end

	local moveType = resolveMoveType(model)
	local ok, widgetsOrErr = pcall(createHealthBar, model, moveType)
	if rebuildToken[model] ~= token or model.Parent == nil then
		if ok and widgetsOrErr ~= nil then
			local discarded = widgetsOrErr :: BarWidgets
			discarded.Releasing = true
			if isInstanceAlive(discarded.Billboard) then
				discarded.Billboard:Destroy()
			end
		end
		return
	end

	if not ok or widgetsOrErr == nil then
		if not ok then
			warn(`[HealthBarController] Failed to recreate health bar for '{model.Name}': {widgetsOrErr}`)
		end
		return
	end

	local widgets = widgetsOrErr :: BarWidgets
	widgets.Revealed = revealed
	widgets.LastHealth = lastHealth
	barWidgets[model] = widgets
	bindBillboardLifetime(model, widgets)
	if barReadyListener ~= nil then
		barReadyListener(model)
	end
	updateHealthBar(model, widgets)
end

local function refreshHealthBar(model: Model)
	if not trackedModels[model] or model.Parent == nil then
		return
	end

	local widgets = barWidgets[model]
	if widgets == nil or widgetsNeedRebuild(widgets) then
		rebuildHealthBar(model)
		return
	end

	updateHealthBar(model, widgets)
end

destroyHealthBar = function(model: Model)
	watchGeneration[model] = (watchGeneration[model] or 0) + 1
	rebuildToken[model] = (rebuildToken[model] or 0) + 1
	releaseWidgets(model)
	trackedModels[model] = nil
	statusForced[model] = nil
	revealedBars[model] = nil
	rebuildToken[model] = nil
end

local function trackUnitModel(unitModel: Model)
	if trackedModels[unitModel] then
		return
	end

	trackedModels[unitModel] = true
	local generation = watchGeneration[unitModel] or 0
	watchGeneration[unitModel] = generation
	local function isCurrentWatch(): boolean
		return watchGeneration[unitModel] == generation and trackedModels[unitModel] == true
	end

	unitModel.Destroying:Connect(function()
		if watchGeneration[unitModel] ~= generation then
			return
		end
		destroyHealthBar(unitModel)
	end)

	task.spawn(function()
		if not isCurrentWatch() or not isUnderUnits(unitModel) then
			if watchGeneration[unitModel] == generation then
				trackedModels[unitModel] = nil
			end
			return
		end

		if not waitForUnitReady(unitModel) or not isCurrentWatch() or not isUnderUnits(unitModel) then
			if watchGeneration[unitModel] == generation then
				trackedModels[unitModel] = nil
			end
			return
		end

		local moveType = resolveMoveType(unitModel)
		local ok, widgetsOrErr = pcall(createHealthBar, unitModel, moveType :: Enums.MoveType?)
		if not isCurrentWatch() or not isUnderUnits(unitModel) then
			if ok and widgetsOrErr ~= nil then
				local discarded = widgetsOrErr :: BarWidgets
				discarded.Releasing = true
				if isInstanceAlive(discarded.Billboard) then
					discarded.Billboard:Destroy()
				end
			end
			return
		end

		if not ok then
			warn(`[HealthBarController] Failed to create health bar for '{unitModel.Name}': {widgetsOrErr}`)
			trackedModels[unitModel] = nil
			return
		end

		local widgets = widgetsOrErr :: BarWidgets?
		if widgets == nil then
			trackedModels[unitModel] = nil
			return
		end

		barWidgets[unitModel] = widgets
		bindBillboardLifetime(unitModel, widgets)
		if barReadyListener ~= nil then
			barReadyListener(unitModel)
		end

		local initialHealth = unitModel:GetAttribute("Health")
		if typeof(initialHealth) == "number" then
			widgets.LastHealth = initialHealth
		end

		unitModel:GetAttributeChangedSignal("Health"):Connect(function()
			if isCurrentWatch() then
				refreshHealthBar(unitModel)
			end
		end)

		unitModel:GetAttributeChangedSignal("MaxHealth"):Connect(function()
			if isCurrentWatch() then
				refreshHealthBar(unitModel)
			end
		end)

		unitModel:GetAttributeChangedSignal("UnitLevel"):Connect(function()
			if isCurrentWatch() then
				refreshHealthBar(unitModel)
			end
		end)

		unitModel:GetAttributeChangedSignal("TeamType"):Connect(function()
			if isCurrentWatch() then
				refreshHealthBar(unitModel)
			end
		end)

		unitModel:GetAttributeChangedSignal("IsBoss"):Connect(function()
			if isCurrentWatch() then
				rebuildHealthBar(unitModel)
			end
		end)

		unitModel:GetAttributeChangedSignal("IsRaidBoss"):Connect(function()
			if isCurrentWatch() then
				rebuildHealthBar(unitModel)
			end
		end)

		unitModel:GetAttributeChangedSignal("BossGrade"):Connect(function()
			if isCurrentWatch() then
				rebuildHealthBar(unitModel)
			end
		end)

		unitModel:GetAttributeChangedSignal("BossGaugeColor"):Connect(function()
			if isCurrentWatch() then
				rebuildHealthBar(unitModel)
			end
		end)

		unitModel:GetAttributeChangedSignal("UnitState"):Connect(function()
			if isCurrentWatch() then
				refreshHealthBar(unitModel)
			end
		end)

		unitModel:GetAttributeChangedSignal("MoveType"):Connect(function()
			if isCurrentWatch() then
				rebuildHealthBar(unitModel)
			end
		end)

		unitModel.AncestryChanged:Connect(function()
			if watchGeneration[unitModel] ~= generation then
				return
			end
			if not isUnderUnits(unitModel) then
				destroyHealthBar(unitModel)
				return
			end
			refreshHealthBar(unitModel)
		end)

		if isCurrentWatch() then
			refreshHealthBar(unitModel)
		end
	end)
end

local function watchUnitsFolder(unitsFolder: Folder)
	for _, child in unitsFolder:GetChildren() do
		if child:IsA("Model") then
			trackUnitModel(child)
		end
	end

	unitsFolder.ChildAdded:Connect(function(child)
		if child:IsA("Model") then
			trackUnitModel(child)
		end
	end)
end

function HealthBarController.setElementStatusActive(model: Model, active: boolean)
	if active then
		statusForced[model] = true
	else
		statusForced[model] = nil
	end
	local widgets = barWidgets[model]
	if widgets ~= nil then
		applyVisibility(widgets, model)
	end
end

function HealthBarController.getStatusRibbon(model: Model): Frame?
	local widgets = barWidgets[model]
	if widgets == nil or not isInstanceAlive(widgets.Billboard) then
		return nil
	end
	local container = widgets.Billboard:FindFirstChild("Container")
	local ribbon = if container ~= nil then container:FindFirstChild("ElementStatusRibbon") else nil
	if ribbon ~= nil and ribbon:IsA("Frame") then
		return ribbon
	end
	return nil
end

function HealthBarController.getAnchorPosition(model: Model): Vector3?
	local widgets = barWidgets[model]
	if widgets == nil then
		return nil
	end
	if isInstanceAlive(widgets.Anchor) then
		return widgets.Anchor.Position
	end
	local adornee = widgets.Billboard.Adornee
	if adornee ~= nil and adornee:IsA("BasePart") then
		return adornee.Position
	end
	if adornee ~= nil and adornee:IsA("Attachment") then
		return adornee.WorldPosition
	end
	return nil
end

function HealthBarController.setBarReadyListener(listener: ((Model) -> ())?)
	barReadyListener = listener
end

function HealthBarController.setShowHealthNumbers(enabled: boolean)
	showHealthNumbers = enabled
	for _, widgets in barWidgets do
		if widgets.HealthValueLabel ~= nil then
			widgets.HealthValueLabel.Visible = enabled
		end
	end
end

function HealthBarController.init()
	if not settingsBound then
		settingsBound = true
		local SettingsController = require(script.Parent:WaitForChild("SettingsController"))
		SettingsController.onEffectiveChanged(function(settings)
			HealthBarController.setShowHealthNumbers(settings.ShowHealthNumbers)
		end)
	end

	viewportScale = readPresentationScale()
	if viewportScale < 1 then
		viewportScale = 1
	end
	if not viewportBound then
		viewportBound = true
		local appliedPresentation = if readPresentationScale() >= 1 then readPresentationScale() else 0
		local function applyViewportScale()
			local nextScale = readPresentationScale()
			local nextPresentation = if nextScale >= 1 then nextScale else 0
			if math.abs(nextPresentation - appliedPresentation) < 0.01 then
				return
			end
			appliedPresentation = nextPresentation
			viewportScale = if nextScale >= 1 then nextScale else 1
			local models = {}
			for model in trackedModels do
				table.insert(models, model)
			end
			for _, model in models do
				if barWidgets[model] ~= nil and model.Parent ~= nil then
					rebuildHealthBar(model)
				end
			end
		end
		local function bindViewport(camera: Camera)
			if viewportConnection ~= nil then
				viewportConnection:Disconnect()
				viewportConnection = nil
			end
			viewportConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(applyViewportScale)
		end
		local camera = Workspace.CurrentCamera
		if camera ~= nil then
			bindViewport(camera)
		end
		Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
			local nextCamera = Workspace.CurrentCamera
			if nextCamera ~= nil then
				bindViewport(nextCamera)
				applyViewportScale()
			end
		end)
	end

	local existingFolder = Workspace:FindFirstChild("Units")
	if existingFolder and existingFolder:IsA("Folder") then
		watchUnitsFolder(existingFolder)
	end

	Workspace.ChildAdded:Connect(function(child: Instance)
		if not child:IsA("Folder") then
			return
		end

		if child.Name ~= "Units" then
			return
		end

		watchUnitsFolder(child)
	end)
end

return HealthBarController
