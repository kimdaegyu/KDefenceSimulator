--!strict
--[[
	UnitTemplateUtil
	역할: Shared.ui.UnitTemplate 을 Clone 해 슬롯에 배치하고,
	      Lobby 유닛·덱 화면과 동일한 초상화·에너지·레벨·등급 스트로크를 적용합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Constants = require(Shared:WaitForChild("Constants"))
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local GradeData = require(Data:WaitForChild("GradeData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))

local UI_FOLDER_NAME = "ui"
local UNIT_TEMPLATE_NAME = "UnitTemplate"
local ITEM_ID_ENERGY = 10009
local ELEMENT_ITEM_IDS: { [string]: number } = {
	None = 10031,
	Fire = 10032,
	Water = 10033,
	Lightning = 10034,
	Nature = 10035,
	Earth = 10036,
	Light = 10037,
	Dark = 10038,
}
local UNAFFORDABLE_OVERLAY_NAME = "UnaffordableOverlay"
local PORTRAIT_CHARGE_NAME = "PortraitCharge"
local CHARGE_FILL_NAME = "ChargeFill"
local MATCH_STATE_NAME = "MatchState"

local SELECTED_STROKE_COLOR = Color3.fromRGB(255, 255, 255)
local SELECTED_STROKE_THICKNESS = 3
local DECK_SLOT_STROKE_SCALE = 1.5
local UNAFFORDABLE_OVERLAY_COLOR = Color3.fromRGB(96, 96, 96)
local UNAFFORDABLE_OVERLAY_TRANSPARENCY = 0.28
local UNAFFORDABLE_IMAGE_TINT = Color3.fromRGB(148, 148, 148)
local PORTRAIT_CHARGE_TRANSPARENCY = 0.88

type ColorRestore = {
	Background: Color3?,
	Border: Color3?,
	Image: Color3?,
	Text: Color3?,
	TextStroke: Color3?,
	Stroke: Color3?,
	Gradient: ColorSequence?,
}

export type UnitCardRefs = {
	Frame: Frame,
	EnergyIcon: ImageLabel,
	EnergyText: TextLabel,
	PortraitImage: ImageLabel,
	LevelText: TextLabel,
	Stroke: UIStroke?,
	DefaultBackgroundTransparency: number,
	DefaultStrokeColor: Color3?,
	DefaultStrokeThickness: number,
	DefaultStrokeTransparency: number,
	DefaultLevelTextColor: Color3,
	DefaultLevelTextTransparency: number,
	DefaultPortraitTransparency: number,
	DefaultEnergyTextColor: Color3,
	DefaultEnergyTextTransparency: number,
	DefaultEnergyIconTransparency: number,
	ColorRestores: { [Instance]: ColorRestore },
	IsAffordable: boolean,
	UnitId: number,
	ReqEnergy: number,
	ChargeClip: Frame?,
	ChargeFill: Frame?,
	ChargeSuppressed: boolean?,
}

export type CreateCardOptions = {
	FillParent: boolean?,
	Active: boolean?,
	ShowLevel: boolean?,
}

local UnitTemplateUtil = {}

UnitTemplateUtil.TEMPLATE_NAME = UNIT_TEMPLATE_NAME
UnitTemplateUtil.ITEM_ID_ENERGY = ITEM_ID_ENERGY

local trackedChargeCards: { UnitCardRefs } = {}
local placedCards: { [Frame]: UnitCardRefs } = {}
local chargeHeartbeat: RBXScriptConnection? = nil
local syncedEnergy = 0
local syncedMaxEnergy = Constants.Energy.Max
local energySyncClock = 0
local lastRegenActive = false
local predictionPausedAt: number? = nil

local function isPresentationPaused(): boolean
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	return matchState ~= nil and matchState:IsA("Folder") and matchState:GetAttribute("PresentationPaused") == true
end

local function syncPredictionPause(paused: boolean)
	local now = os.clock()
	if paused then
		if predictionPausedAt == nil then
			predictionPausedAt = now
		end
		return
	end

	if predictionPausedAt ~= nil then
		energySyncClock += now - predictionPausedAt
		predictionPausedAt = nil
	end
end

local function isEnergyRegenActive(): boolean
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState == nil or not matchState:IsA("Folder") then
		return false
	end

	return matchState:GetAttribute("EnergyRegenActive") == true
end

local function getEnergyGetSec(): number
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState == nil or not matchState:IsA("Folder") then
		return 0
	end

	local interval = matchState:GetAttribute("EnergyGetSec")
	if typeof(interval) ~= "number" or interval <= 0 then
		return 0
	end

	return interval
end

local function getPredictedEnergy(): number
	local regenActive = isEnergyRegenActive()
	local paused = isPresentationPaused()
	if regenActive ~= lastRegenActive then
		lastRegenActive = regenActive
		energySyncClock = os.clock()
		predictionPausedAt = if paused then energySyncClock else nil
	end
	syncPredictionPause(paused)

	if not regenActive then
		return syncedEnergy
	end

	local interval = getEnergyGetSec()
	if interval <= 0 then
		return syncedEnergy
	end

	local elapsedEnd = if predictionPausedAt ~= nil then predictionPausedAt else os.clock()
	local regenPerSecond = 1 / interval
	return math.clamp(
		syncedEnergy + (elapsedEnd - energySyncClock) * regenPerSecond,
		Constants.Energy.Min,
		syncedMaxEnergy
	)
end

function UnitTemplateUtil.syncEnergy(energy: number, maxEnergy: number?)
	if typeof(maxEnergy) == "number" and maxEnergy > 0 then
		syncedMaxEnergy = maxEnergy
	end

	if energy == syncedEnergy then
		return
	end

	syncedEnergy = energy
	energySyncClock = os.clock()
	if predictionPausedAt ~= nil then
		predictionPausedAt = energySyncClock
	end
end

function UnitTemplateUtil.getPredictedEnergy(): number
	return getPredictedEnergy()
end

function UnitTemplateUtil.getRegenPerSecond(): number
	if isPresentationPaused() or not isEnergyRegenActive() then
		return 0
	end

	local interval = getEnergyGetSec()
	if interval <= 0 then
		return 0
	end

	return 1 / interval
end

function UnitTemplateUtil.getSecondsUntilAffordable(reqEnergy: number, currentEnergy: number?): number
	local energy = currentEnergy or getPredictedEnergy()
	local missing = reqEnergy - energy
	if missing <= 0 then
		return 0
	end

	local regenPerSecond = UnitTemplateUtil.getRegenPerSecond()
	if regenPerSecond <= 0 then
		return math.huge
	end

	return missing / regenPerSecond
end

local function asFrame(instance: Instance?, name: string): Frame?
	if instance == nil then
		warn(`[UnitTemplateUtil] {name}(Frame) 을 찾지 못했습니다.`)
		return nil
	end

	if not instance:IsA("Frame") then
		warn(`[UnitTemplateUtil] {name} Frame 형식이 올바르지 않습니다.`)
		return nil
	end

	return instance
end

local function asImageLabel(instance: Instance?, name: string): ImageLabel?
	if instance == nil then
		warn(`[UnitTemplateUtil] {name}(ImageLabel) 을 찾지 못했습니다.`)
		return nil
	end

	if not instance:IsA("ImageLabel") then
		warn(`[UnitTemplateUtil] {name} ImageLabel 형식이 올바르지 않습니다.`)
		return nil
	end

	return instance
end

local function asTextLabel(instance: Instance?, name: string): TextLabel?
	if instance == nil then
		warn(`[UnitTemplateUtil] {name}(TextLabel) 을 찾지 못했습니다.`)
		return nil
	end

	if not instance:IsA("TextLabel") then
		warn(`[UnitTemplateUtil] {name} TextLabel 형식이 올바르지 않습니다.`)
		return nil
	end

	return instance
end

local function applyItemIcon(icon: ImageLabel, itemId: number, contextName: string)
	local applied = ItemIconUtil.apply(icon, itemId)
	if not applied then
		warn(`[UnitTemplateUtil] {contextName} 아이템 아이콘({itemId}) 적용에 실패했습니다.`)
	end
	icon.ImageTransparency = if applied then 0 else 1
end

function UnitTemplateUtil.getElementItemId(elementType: string?): number?
	if elementType == nil then
		return nil
	end

	return ELEMENT_ITEM_IDS[elementType]
end

function UnitTemplateUtil.applyAttributeIcon(card: Frame, elementType: string?)
	local attribute = card:FindFirstChild("Attribute")
	if attribute == nil or not attribute:IsA("GuiObject") then
		return
	end

	local icon = attribute:FindFirstChild("ImageLabel")
	if icon == nil or not icon:IsA("ImageLabel") then
		return
	end

	-- 무속성은 우상단 배지를 비웁니다. 속성 정보 화면의 무속성 아이콘은 이 함수를 쓰지 않습니다.
	local itemId = if elementType ~= nil and elementType ~= "None" then ELEMENT_ITEM_IDS[elementType] else nil
	if itemId == nil then
		attribute.Visible = false
		ItemIconUtil.clear(icon)
		return
	end

	attribute.Visible = true
	local applied = ItemIconUtil.apply(icon, itemId)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ImageTransparency = if applied then 0 else 1
	if not applied then
		warn(`[UnitTemplateUtil] UnitTemplate.Attribute.ImageLabel 속성 아이콘({itemId}) 적용에 실패했습니다.`)
	end
end

function UnitTemplateUtil.isUnitCardFrame(instance: Instance): boolean
	if not instance:IsA("Frame") then
		return false
	end

	return instance.Name == UNIT_TEMPLATE_NAME or string.sub(instance.Name, 1, 5) == "Unit_"
end

function UnitTemplateUtil.getUnitGradeColor(unitId: number): Color3?
	local unitStats = UnitData.getUnit(unitId)
	if unitStats == nil then
		return nil
	end

	local gradeStats = GradeData.getGrade(unitStats.Grade)
	if gradeStats == nil then
		return nil
	end

	return gradeStats.Color
end

function UnitTemplateUtil.resolveParts(template: Frame): (ImageLabel?, TextLabel?, ImageLabel?, TextLabel?)
	local energyFrame = asFrame(template:FindFirstChild("Energy"), "UnitTemplate.Energy")
	if energyFrame == nil then
		return nil, nil, nil, nil
	end

	local energyIcon = asImageLabel(energyFrame:FindFirstChild("ImageLabel"), "UnitTemplate.Energy.ImageLabel")
	local energyText = asTextLabel(energyFrame:FindFirstChild("TextLabel"), "UnitTemplate.Energy.TextLabel")
	local portraitImage = asImageLabel(template:FindFirstChild("ImageLabel"), "UnitTemplate.ImageLabel")
	local levelText = asTextLabel(template:FindFirstChild("TextLabel"), "UnitTemplate.TextLabel")
	if energyIcon == nil or energyText == nil or portraitImage == nil or levelText == nil then
		return nil, nil, nil, nil
	end

	return energyIcon, energyText, portraitImage, levelText
end

function UnitTemplateUtil.waitForTemplate(timeoutSeconds: number?): Frame?
	local timeout = timeoutSeconds or 30
	local uiFolder = Shared:WaitForChild(UI_FOLDER_NAME, timeout)
	if uiFolder == nil then
		warn(`[UnitTemplateUtil] Shared.{UI_FOLDER_NAME} 를 찾지 못했습니다.`)
		return nil
	end

	local template = uiFolder:WaitForChild(UNIT_TEMPLATE_NAME, timeout)
	if template == nil or not template:IsA("Frame") then
		warn(`[UnitTemplateUtil] Shared.{UI_FOLDER_NAME}.{UNIT_TEMPLATE_NAME} Frame 을 찾지 못했습니다.`)
		return nil
	end

	if UnitTemplateUtil.resolveParts(template) == nil then
		return nil
	end

	template.Visible = false
	return template
end

function UnitTemplateUtil.clearSlot(slotParent: Instance)
	for _, child in slotParent:GetChildren() do
		if UnitTemplateUtil.isUnitCardFrame(child) then
			child:Destroy()
		end
	end
end

local function toGrayscale(color: Color3): Color3
	local gray = color.R * 0.299 + color.G * 0.587 + color.B * 0.114
	gray = math.clamp(gray * 0.78, 0, 1)
	return Color3.new(gray, gray, gray)
end

local function toGrayscaleSequence(sequence: ColorSequence): ColorSequence
	local keypoints = {}
	for _, keypoint in sequence.Keypoints do
		table.insert(keypoints, ColorSequenceKeypoint.new(keypoint.Time, toGrayscale(keypoint.Value)))
	end
	return ColorSequence.new(keypoints)
end

local function shouldSkipColorTarget(instance: Instance): boolean
	local name = instance.Name
	if name == UNAFFORDABLE_OVERLAY_NAME or name == PORTRAIT_CHARGE_NAME or name == CHARGE_FILL_NAME then
		return true
	end

	return instance:FindFirstAncestor(PORTRAIT_CHARGE_NAME) ~= nil
		or instance:FindFirstAncestor(UNAFFORDABLE_OVERLAY_NAME) ~= nil
end

local function collectColorTargets(root: Frame): { Instance }
	local targets: { Instance } = { root }
	for _, descendant in root:GetDescendants() do
		if not shouldSkipColorTarget(descendant) then
			table.insert(targets, descendant)
		end
	end
	return targets
end

local function captureColorRestores(root: Frame): { [Instance]: ColorRestore }
	local restores: { [Instance]: ColorRestore } = {}

	for _, instance in collectColorTargets(root) do
		local restore: ColorRestore = {}
		local hasValue = false

		if instance:IsA("GuiObject") then
			restore.Background = instance.BackgroundColor3
			restore.Border = instance.BorderColor3
			hasValue = true
		end
		if instance:IsA("ImageLabel") or instance:IsA("ImageButton") then
			restore.Image = (instance :: ImageLabel).ImageColor3
			hasValue = true
		end
		if instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox") then
			local textGui = instance :: TextLabel
			restore.Text = textGui.TextColor3
			restore.TextStroke = textGui.TextStrokeColor3
			hasValue = true
		end
		if instance:IsA("UIStroke") then
			restore.Stroke = instance.Color
			hasValue = true
		end
		if instance:IsA("UIGradient") then
			restore.Gradient = instance.Color
			hasValue = true
		end

		if hasValue then
			restores[instance] = restore
		end
	end

	return restores
end

local function restoreCapturedColors(restores: { [Instance]: ColorRestore })
	for instance, restore in restores do
		if instance.Parent == nil then
			continue
		end

		if restore.Background ~= nil and instance:IsA("GuiObject") then
			instance.BackgroundColor3 = restore.Background
		end
		if restore.Border ~= nil and instance:IsA("GuiObject") then
			instance.BorderColor3 = restore.Border
		end
		if restore.Image ~= nil and (instance:IsA("ImageLabel") or instance:IsA("ImageButton")) then
			(instance :: ImageLabel).ImageColor3 = restore.Image
		end
		if instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox") then
			local textGui = instance :: TextLabel
			if restore.Text ~= nil then
				textGui.TextColor3 = restore.Text
			end
			if restore.TextStroke ~= nil then
				textGui.TextStrokeColor3 = restore.TextStroke
			end
		end
		if restore.Stroke ~= nil and instance:IsA("UIStroke") then
			instance.Color = restore.Stroke
		end
		if restore.Gradient ~= nil and instance:IsA("UIGradient") then
			instance.Color = restore.Gradient
		end
	end
end

local function applyGrayscaleColors(restores: { [Instance]: ColorRestore })
	for instance, restore in restores do
		if instance.Parent == nil then
			continue
		end

		if restore.Background ~= nil and instance:IsA("GuiObject") then
			instance.BackgroundColor3 = toGrayscale(restore.Background)
		end
		if restore.Border ~= nil and instance:IsA("GuiObject") then
			instance.BorderColor3 = toGrayscale(restore.Border)
		end
		if instance:IsA("ImageLabel") or instance:IsA("ImageButton") then
			(instance :: ImageLabel).ImageColor3 = UNAFFORDABLE_IMAGE_TINT
		end
		if instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox") then
			local textGui = instance :: TextLabel
			if restore.Text ~= nil then
				textGui.TextColor3 = toGrayscale(restore.Text)
			end
			if restore.TextStroke ~= nil then
				textGui.TextStrokeColor3 = toGrayscale(restore.TextStroke)
			end
		end
		if restore.Stroke ~= nil and instance:IsA("UIStroke") then
			instance.Color = toGrayscale(restore.Stroke)
		end
		if restore.Gradient ~= nil and instance:IsA("UIGradient") then
			instance.Color = toGrayscaleSequence(restore.Gradient)
		end
	end
end

local function getUnaffordableOverlay(frame: Frame): Frame?
	local existing = frame:FindFirstChild(UNAFFORDABLE_OVERLAY_NAME)
	if existing ~= nil and existing:IsA("Frame") then
		return existing
	end
	return nil
end

local function ensureUnaffordableOverlay(frame: Frame): Frame
	local overlay = getUnaffordableOverlay(frame)
	if overlay ~= nil then
		overlay.Visible = true
		return overlay
	end

	local created = Instance.new("Frame")
	created.Name = UNAFFORDABLE_OVERLAY_NAME
	created.BackgroundColor3 = UNAFFORDABLE_OVERLAY_COLOR
	created.BackgroundTransparency = UNAFFORDABLE_OVERLAY_TRANSPARENCY
	created.BorderSizePixel = 0
	created.Size = UDim2.fromScale(1, 1)
	created.ZIndex = 50
	created.Active = false
	created.Parent = frame

	local corner = frame:FindFirstChildOfClass("UICorner")
	if corner ~= nil then
		corner:Clone().Parent = created
	end

	return created
end

local function setUnaffordableOverlayVisible(frame: Frame, isVisible: boolean)
	if isVisible then
		ensureUnaffordableOverlay(frame)
		return
	end

	local overlay = getUnaffordableOverlay(frame)
	if overlay ~= nil then
		overlay.Visible = false
	end
end

local function copyPortraitLayout(source: GuiObject, target: GuiObject)
	target.AnchorPoint = source.AnchorPoint
	target.Position = source.Position
	target.Size = source.Size
end

local function createPortraitCharge(row: UnitCardRefs)
	local existing = row.Frame:FindFirstChild(PORTRAIT_CHARGE_NAME)
	if existing ~= nil and existing:IsA("Frame") then
		local fill = existing:FindFirstChild(CHARGE_FILL_NAME)
		row.ChargeClip = existing
		row.ChargeFill = if fill ~= nil and fill:IsA("Frame") then fill else nil
		return
	end

	local clip = Instance.new("Frame")
	clip.Name = PORTRAIT_CHARGE_NAME
	clip.BackgroundTransparency = 1
	clip.BorderSizePixel = 0
	clip.ClipsDescendants = true
	clip.Active = false
	clip.Visible = false
	clip.ZIndex = 51
	copyPortraitLayout(row.PortraitImage, clip)
	clip.Parent = row.Frame

	local portraitCorner = row.PortraitImage:FindFirstChildOfClass("UICorner")
	if portraitCorner == nil then
		portraitCorner = row.Frame:FindFirstChildOfClass("UICorner")
	end
	if portraitCorner ~= nil then
		portraitCorner:Clone().Parent = clip
	end

	local fill = Instance.new("Frame")
	fill.Name = CHARGE_FILL_NAME
	fill.AnchorPoint = Vector2.new(0.5, 1)
	fill.Position = UDim2.fromScale(0.5, 1)
	fill.Size = UDim2.fromScale(1, 0)
	fill.BackgroundColor3 = ColorConstants.Common.White
	fill.BackgroundTransparency = PORTRAIT_CHARGE_TRANSPARENCY
	fill.BorderSizePixel = 0
	fill.Active = false
	fill.ZIndex = 1
	fill.Parent = clip

	row.ChargeClip = clip
	row.ChargeFill = fill
end

local function setChargeFillRatio(row: UnitCardRefs, ratio: number)
	local fill = row.ChargeFill
	if fill == nil then
		return
	end

	fill.Size = UDim2.fromScale(1, math.clamp(ratio, 0, 1))
end

local function updateChargeFill(row: UnitCardRefs, predictedEnergy: number)
	local clip = row.ChargeClip
	if clip == nil then
		return
	end

	if row.ChargeSuppressed or row.IsAffordable or row.ReqEnergy <= 0 then
		clip.Visible = false
		setChargeFillRatio(row, 0)
		return
	end

	clip.Visible = true
	setChargeFillRatio(row, predictedEnergy / row.ReqEnergy)
end

local function pruneTrackedChargeCards()
	local writeIndex = 1
	for _, row in trackedChargeCards do
		if row.Frame.Parent ~= nil then
			trackedChargeCards[writeIndex] = row
			writeIndex += 1
		end
	end

	for index = writeIndex, #trackedChargeCards do
		trackedChargeCards[index] = nil
	end
end

local function updateTrackedChargeCards()
	pruneTrackedChargeCards()
	if #trackedChargeCards == 0 then
		if chargeHeartbeat ~= nil then
			chargeHeartbeat:Disconnect()
			chargeHeartbeat = nil
		end
		return
	end

	local predictedEnergy = getPredictedEnergy()
	for _, row in trackedChargeCards do
		updateChargeFill(row, predictedEnergy)
	end
end

local function ensureChargeHeartbeat()
	if chargeHeartbeat ~= nil then
		return
	end

	chargeHeartbeat = RunService.Heartbeat:Connect(updateTrackedChargeCards)
end

local function trackChargeCard(row: UnitCardRefs)
	table.insert(trackedChargeCards, row)
	ensureChargeHeartbeat()
	updateChargeFill(row, getPredictedEnergy())
end

local function resolveUnitRow(template: Frame, unitId: number): UnitCardRefs?
	local energyIcon, energyText, portraitImage, levelText = UnitTemplateUtil.resolveParts(template)
	if energyIcon == nil or energyText == nil or portraitImage == nil or levelText == nil then
		return nil
	end

	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return nil
	end

	local stroke = template:FindFirstChildOfClass("UIStroke")
	local gradeColor = UnitTemplateUtil.getUnitGradeColor(unitId)
	if stroke ~= nil and gradeColor ~= nil then
		stroke.Color = gradeColor
	end
	if stroke ~= nil then
		UnitTemplateUtil.scaleDeckSlotStroke(stroke)
	end

	return {
		Frame = template,
		EnergyIcon = energyIcon,
		EnergyText = energyText,
		PortraitImage = portraitImage,
		LevelText = levelText,
		Stroke = stroke,
		DefaultBackgroundTransparency = template.BackgroundTransparency,
		DefaultStrokeColor = if gradeColor ~= nil
			then gradeColor
			elseif stroke ~= nil then stroke.Color
			else nil,
		DefaultStrokeThickness = if stroke ~= nil then stroke.Thickness else 1,
		DefaultStrokeTransparency = if stroke ~= nil then stroke.Transparency else 0,
		DefaultLevelTextColor = levelText.TextColor3,
		DefaultLevelTextTransparency = levelText.TextTransparency,
		DefaultPortraitTransparency = portraitImage.ImageTransparency,
		DefaultEnergyTextColor = energyText.TextColor3,
		DefaultEnergyTextTransparency = energyText.TextTransparency,
		DefaultEnergyIconTransparency = energyIcon.ImageTransparency,
		ColorRestores = {},
		IsAffordable = true,
		UnitId = unitId,
		ReqEnergy = stats.ReqEnergy,
		ChargeClip = nil,
		ChargeFill = nil,
	}
end

local function setupUnitCardVisuals(rowRefs: UnitCardRefs, unitId: number)
	local stats = UnitData.getUnit(unitId)
	if stats ~= nil then
		rowRefs.EnergyText.Text = tostring(stats.ReqEnergy)
	end

	applyItemIcon(rowRefs.EnergyIcon, ITEM_ID_ENERGY, `{rowRefs.Frame.Name}.Energy.ImageLabel`)
	rowRefs.DefaultEnergyIconTransparency = rowRefs.EnergyIcon.ImageTransparency

	local applied = UnitIconUtil.apply(rowRefs.PortraitImage, unitId)
	rowRefs.PortraitImage.ImageTransparency = if applied then rowRefs.DefaultPortraitTransparency else 1
	UnitTemplateUtil.fitPortraitToSlot(rowRefs.PortraitImage)

	local elementType = if stats ~= nil then stats.ElementType else nil
	UnitTemplateUtil.applyAttributeIcon(rowRefs.Frame, elementType)
end

function UnitTemplateUtil.scaleDeckSlotStroke(stroke: UIStroke): number
	stroke.Thickness *= DECK_SLOT_STROKE_SCALE
	return stroke.Thickness
end

function UnitTemplateUtil.fitPortraitToSlot(image: ImageLabel)
	image.AnchorPoint = Vector2.new(0.5, 0.5)
	image.Position = UDim2.fromScale(0.5, 0.5)
	image.Size = UDim2.fromScale(1, 1)
	image.ScaleType = Enum.ScaleType.Crop
	UnitIconUtil.useContentRect(image)
end

function UnitTemplateUtil.applyOwned(row: UnitCardRefs, level: number)
	local frame = row.Frame

	frame.BackgroundTransparency = row.DefaultBackgroundTransparency
	frame.Active = true

	row.PortraitImage.ImageTransparency = row.DefaultPortraitTransparency
	row.LevelText.Text = `Lv.{level}`
	row.LevelText.TextColor3 = row.DefaultLevelTextColor
	row.LevelText.TextTransparency = row.DefaultLevelTextTransparency

	row.EnergyText.TextColor3 = row.DefaultEnergyTextColor
	row.EnergyText.TextTransparency = row.DefaultEnergyTextTransparency
	row.EnergyIcon.ImageTransparency = row.DefaultEnergyIconTransparency

	local stroke = row.Stroke
	if stroke ~= nil then
		if row.DefaultStrokeColor ~= nil then
			stroke.Color = row.DefaultStrokeColor
		end
		stroke.Transparency = row.DefaultStrokeTransparency
		stroke.Enabled = true
	end
end

function UnitTemplateUtil.applyAffordable(row: UnitCardRefs, affordable: boolean)
	row.IsAffordable = affordable

	if next(row.ColorRestores) ~= nil then
		restoreCapturedColors(row.ColorRestores)
	end

	if affordable then
		setUnaffordableOverlayVisible(row.Frame, false)
		updateChargeFill(row, getPredictedEnergy())
		return
	end

	applyGrayscaleColors(row.ColorRestores)
	setUnaffordableOverlayVisible(row.Frame, true)
	updateChargeFill(row, getPredictedEnergy())
end

function UnitTemplateUtil.applySelection(row: UnitCardRefs, isSelected: boolean)
	local stroke = row.Stroke
	if stroke == nil then
		return
	end

	if isSelected then
		stroke.Color = SELECTED_STROKE_COLOR
		stroke.Thickness = math.max(SELECTED_STROKE_THICKNESS, row.DefaultStrokeThickness)
		stroke.Transparency = 0
		stroke.Enabled = true
		return
	end

	if row.DefaultStrokeColor ~= nil then
		stroke.Color = if row.IsAffordable then row.DefaultStrokeColor else toGrayscale(row.DefaultStrokeColor)
	end
	stroke.Thickness = row.DefaultStrokeThickness
	stroke.Transparency = row.DefaultStrokeTransparency
	stroke.Enabled = true
end

function UnitTemplateUtil.createCard(
	slotParent: Instance,
	template: Frame,
	unitId: number,
	level: number,
	options: CreateCardOptions?
): UnitCardRefs?
	local fillParent = if options ~= nil then options.FillParent == true else false
	local active = if options ~= nil then options.Active else true
	local showLevel = if options ~= nil then options.ShowLevel ~= false else true

	local card = template:Clone()
	card.Name = UNIT_TEMPLATE_NAME
	card.Visible = true
	if fillParent and card:IsA("GuiObject") then
		local gui = card :: GuiObject
		gui.AnchorPoint = Vector2.new(0.5, 0.5)
		gui.Position = UDim2.fromScale(0.5, 0.5)
		gui.Size = UDim2.fromScale(1, 1)
	end
	if active ~= nil then
		card.Active = active
	end
	card.Parent = slotParent

	local rowRefs = resolveUnitRow(card, unitId)
	if rowRefs == nil then
		card:Destroy()
		return nil
	end

	setupUnitCardVisuals(rowRefs, unitId)
	UnitTemplateUtil.applyOwned(rowRefs, level)
	rowRefs.LevelText.Visible = showLevel
	rowRefs.ColorRestores = captureColorRestores(rowRefs.Frame)
	createPortraitCharge(rowRefs)
	trackChargeCard(rowRefs)
	if active ~= nil then
		rowRefs.Frame.Active = active
	end
	return rowRefs
end

function UnitTemplateUtil.bindPlacedCard(
	card: Frame,
	unitId: number,
	level: number,
	options: CreateCardOptions?
): UnitCardRefs?
	local active = if options ~= nil then options.Active else false
	local showLevel = if options ~= nil then options.ShowLevel ~= false else true
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		card.Visible = false
		return nil
	end

	local rowRefs = placedCards[card]
	if rowRefs == nil then
		rowRefs = resolveUnitRow(card, unitId)
		if rowRefs == nil then
			card.Visible = false
			return nil
		end
		setupUnitCardVisuals(rowRefs, unitId)
		rowRefs.ColorRestores = captureColorRestores(rowRefs.Frame)
		createPortraitCharge(rowRefs)
		trackChargeCard(rowRefs)
		placedCards[card] = rowRefs
	elseif rowRefs.UnitId ~= unitId then
		rowRefs.UnitId = unitId
		rowRefs.ReqEnergy = stats.ReqEnergy
		local gradeColor = UnitTemplateUtil.getUnitGradeColor(unitId)
		local stroke = rowRefs.Stroke
		if stroke ~= nil and gradeColor ~= nil then
			stroke.Color = gradeColor
			rowRefs.DefaultStrokeColor = gradeColor
		end
		setupUnitCardVisuals(rowRefs, unitId)
	end

	UnitTemplateUtil.applyOwned(rowRefs, level)
	rowRefs.LevelText.Visible = showLevel
	rowRefs.Frame.Visible = true
	if active ~= nil then
		rowRefs.Frame.Active = active
	end
	return rowRefs
end

function UnitTemplateUtil.setChargeSuppressed(row: UnitCardRefs, suppressed: boolean)
	row.ChargeSuppressed = suppressed
	updateChargeFill(row, getPredictedEnergy())
end

function UnitTemplateUtil.setCardCost(row: UnitCardRefs, cost: number)
	row.ReqEnergy = cost
	row.EnergyText.Text = tostring(cost)
	updateChargeFill(row, getPredictedEnergy())
end

local function resolveItemRow(template: Frame, cost: number): UnitCardRefs?
	local energyIcon, energyText, portraitImage, levelText = UnitTemplateUtil.resolveParts(template)
	if energyIcon == nil or energyText == nil or portraitImage == nil or levelText == nil then
		return nil
	end

	local stroke = template:FindFirstChildOfClass("UIStroke")
	return {
		Frame = template,
		EnergyIcon = energyIcon,
		EnergyText = energyText,
		PortraitImage = portraitImage,
		LevelText = levelText,
		Stroke = stroke,
		DefaultBackgroundTransparency = template.BackgroundTransparency,
		DefaultStrokeColor = if stroke ~= nil then stroke.Color else nil,
		DefaultStrokeThickness = if stroke ~= nil then stroke.Thickness else 1,
		DefaultStrokeTransparency = if stroke ~= nil then stroke.Transparency else 0,
		DefaultLevelTextColor = levelText.TextColor3,
		DefaultLevelTextTransparency = levelText.TextTransparency,
		DefaultPortraitTransparency = portraitImage.ImageTransparency,
		DefaultEnergyTextColor = energyText.TextColor3,
		DefaultEnergyTextTransparency = energyText.TextTransparency,
		DefaultEnergyIconTransparency = energyIcon.ImageTransparency,
		ColorRestores = {},
		IsAffordable = true,
		UnitId = 0,
		ReqEnergy = cost,
		ChargeClip = nil,
		ChargeFill = nil,
	}
end

function UnitTemplateUtil.createItemCostCard(
	slotParent: Instance,
	template: Frame,
	itemId: number,
	cost: number,
	options: CreateCardOptions?
): UnitCardRefs?
	local fillParent = if options ~= nil then options.FillParent == true else false
	local active = if options ~= nil then options.Active else true
	local showLevel = if options ~= nil then options.ShowLevel ~= false else true

	local card = template:Clone()
	card.Name = UNIT_TEMPLATE_NAME
	card.Visible = true
	if fillParent and card:IsA("GuiObject") then
		local gui = card :: GuiObject
		gui.AnchorPoint = Vector2.new(0.5, 0.5)
		gui.Position = UDim2.fromScale(0.5, 0.5)
		gui.Size = UDim2.fromScale(1, 1)
	end
	if active ~= nil then
		card.Active = active
	end
	card.Parent = slotParent

	local rowRefs = resolveItemRow(card, cost)
	if rowRefs == nil then
		card:Destroy()
		return nil
	end

	rowRefs.EnergyText.Text = tostring(cost)
	applyItemIcon(rowRefs.EnergyIcon, ITEM_ID_ENERGY, `{rowRefs.Frame.Name}.Energy.ImageLabel`)
	rowRefs.DefaultEnergyIconTransparency = rowRefs.EnergyIcon.ImageTransparency
	applyItemIcon(rowRefs.PortraitImage, itemId, `{rowRefs.Frame.Name}.ImageLabel`)
	rowRefs.DefaultPortraitTransparency = rowRefs.PortraitImage.ImageTransparency
	UnitTemplateUtil.applyAttributeIcon(rowRefs.Frame, nil)

	rowRefs.LevelText.Visible = showLevel
	rowRefs.ColorRestores = captureColorRestores(rowRefs.Frame)
	createPortraitCharge(rowRefs)
	trackChargeCard(rowRefs)
	if active ~= nil then
		rowRefs.Frame.Active = active
	end
	return rowRefs
end

return UnitTemplateUtil
