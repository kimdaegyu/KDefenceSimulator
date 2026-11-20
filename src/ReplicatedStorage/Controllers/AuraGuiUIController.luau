--!strict
--[[
	AuraGuiUIController (Client)
	역할: Lobby Place StarterGui AuraGui MainPanel UI 를 PlayerData 와 동기화하고
	      오오라 타입 선택·파워 목록·파워업 UI 를 처리합니다.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Enums = require(Shared:WaitForChild("Enums"))
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AuraData = require(Data:WaitForChild("AuraData"))
local AuraPowerData = require(Data:WaitForChild("AuraPowerData"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local UnitDeckGuiLayout = require(Controllers:WaitForChild("UnitDeckGuiLayout"))
local AuraUIUtil = require(Util:WaitForChild("AuraUIUtil"))
local AuraPowerUtil = require(Util:WaitForChild("AuraPowerUtil"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local UIImageUtil = require(Util:WaitForChild("UIImageUtil"))

export type PlayerData = PlayerDataSchema.PlayerData
export type AuraType = Enums.AuraType

local CONTEXT_NAME = "AuraGuiUIController"
local SCREEN_GUI_NAME = "AuraGui"
local MAIN_PANEL_NAME = "MainPanel"
local LIST_FRAME_NAME = "List"
local TITLE_FRAME_NAME = "TitleFrame"
local SCROLLING_FRAME_NAME = "ScrollingFrame"
local LIST_ROW_TEMPLATE_NAME = "Template"
local CHOICE_FRAME_NAME = "Choice"
local CHOICE_GRID_FRAME_NAME = "Frame"
local POWER_UP_FRAME_NAME = "PowerUP"
local SELECTED_ROW_SCROLL_TOP_GAP = 8
local PANEL_WIDTH = 960
local PANEL_HEIGHT = 540
local FONT_SCALE = 1.3
local FONT_SCALED_ATTRIBUTE = "AuraFontScaled"
local SHARD_ROW_SCALE = 1.5
local SHARD_ROW_SCALED_ATTRIBUTE = "AuraShardRowScaled"
local SHARD_GAP = 6
local MINT = Color3.fromRGB(98, 234, 212)
local MINT_HEX = "62EAD4"

local ITEM_ID_AURA_SHARD = 16

local DISABLED_BUTTON_COLOR = ColorConstants.Hud.CostLocked
local DISABLED_TEXT_COLOR = ColorConstants.Hud.TextMuted
local INSUFFICIENT_TEXT_COLOR = ColorConstants.Hud.ResultLose

local REMOTE_FOLDER_NAME = "AuraRemotes"
local SET_AURA_TYPE_REMOTE_NAME = "SetAuraType"
local POWER_UP_AURA_REMOTE_NAME = "PowerUpAura"

local AURA_OPTION_TYPES: { AuraType } = {
	Enums.AuraType.HealthRegen,
	Enums.AuraType.DamageReduction,
	Enums.AuraType.AttackBonus,
	Enums.AuraType.AttackSpeedBonus,
}

type PowerListRowRefs = {
	Frame: Frame,
	Power: TextLabel,
	Radius: TextLabel,
	Stat: TextLabel,
	Badge: TextLabel?,
	Stroke: UIStroke,
	AuraPowerId: number,
}

type PowerUpButtonVisualRefs = {
	Button: TextButton,
	Label: TextLabel?,
	PriceLabel: TextLabel,
	GoldIcon: ImageLabel,
	Stroke: UIStroke?,
	DefaultBackgroundColor: Color3,
	DefaultBackgroundTransparency: number,
	DefaultLabelColor: Color3,
	DefaultStrokeColor: Color3?,
}

type PowerUpShardVisualRefs = {
	Icon: ImageLabel,
	Text: TextLabel,
	DefaultTextColor: Color3,
	DefaultIconColor: Color3,
}

type AuraGuiUIRefs = {
	ScreenGui: ScreenGui,
	MainPanel: Frame,
	Scale: UIScale?,
	TitleLabel: TextLabel?,
	PowerTitle: TextLabel?,
	ListFrame: Frame,
	ListTitle: TextLabel?,
	ListIcon: ImageLabel?,
	ListNote: TextLabel?,
	ListTitlePower: TextLabel?,
	NextTitle: TextLabel?,
	RadiusPreview: TextLabel?,
	StatPreview: TextLabel?,
	Hint: TextLabel?,
	CostFrame: Frame?,
	Ghost: ImageLabel?,
	ChangeButton: TextButton?,
	ChangeLabel: TextLabel?,
	ChangeHint: TextLabel?,
	ChoiceOptions: { AuraUIUtil.AuraChoiceOptionRefs }?,
	CloseButton: TextButton?,
	ListTitleRadius: TextLabel,
	ListTitleStat: TextLabel,
	ScrollingFrame: ScrollingFrame,
	ListRowTemplate: Frame,
	ListRowsById: { [number]: PowerListRowRefs },
	PowerUpShard: PowerUpShardVisualRefs,
	PowerUpButton: PowerUpButtonVisualRefs,
}

local AuraGuiUIController = {}

local uiRefs: AuraGuiUIRefs? = nil
local setAuraTypeRemote: RemoteEvent? = nil
local powerUpAuraRemote: RemoteEvent? = nil
local localPlayer: Player? = nil
local isInitialized = false
local isPlayerDataBound = false
local powerUpPending = false
local powerUpToken = 0
local changePending = false
local changeToken = 0
local pendingChangeType: AuraType? = nil
local previewAuraType: AuraType? = nil
local changeError = false
local trackedAuraPower: number? = nil
local applyPlayerData: (data: PlayerData) -> ()

local function resetPowerListScroll(scrollingFrame: ScrollingFrame)
	scrollingFrame.CanvasPosition = Vector2.new(0, 0)
end

local function scrollPowerListToAuraPower(refs: AuraGuiUIRefs, auraPower: number)
	if auraPower == 1 then
		resetPowerListScroll(refs.ScrollingFrame)
		return
	end

	local rowRefs = refs.ListRowsById[auraPower]
	if rowRefs == nil then
		resetPowerListScroll(refs.ScrollingFrame)
		return
	end

	local scrollingFrame = refs.ScrollingFrame
	local row = rowRefs.Frame
	local windowHeight = scrollingFrame.AbsoluteSize.Y
	if windowHeight <= 0 or row.AbsoluteSize.Y <= 0 then
		return
	end

	local rowTopInCanvas = (row.AbsolutePosition.Y - scrollingFrame.AbsolutePosition.Y) + scrollingFrame.CanvasPosition.Y
	local maxY = math.max(scrollingFrame.AbsoluteCanvasSize.Y - windowHeight, 0)
	local targetY = math.clamp(rowTopInCanvas - SELECTED_ROW_SCROLL_TOP_GAP, 0, maxY)
	scrollingFrame.CanvasPosition = Vector2.new(scrollingFrame.CanvasPosition.X, targetY)
end

local function asTextLabel(instance: Instance?, name: string): TextLabel?
	if instance == nil then
		warn(`[{CONTEXT_NAME}] {name}(TextLabel) 을 찾지 못했습니다.`)
		return nil
	end

	if not instance:IsA("TextLabel") then
		warn(`[{CONTEXT_NAME}] {name} TextLabel 형식이 올바르지 않습니다.`)
		return nil
	end

	return instance
end

local function asTextButton(instance: Instance?, name: string): TextButton?
	if instance == nil then
		warn(`[{CONTEXT_NAME}] {name}(TextButton) 을 찾지 못했습니다.`)
		return nil
	end

	if not instance:IsA("TextButton") then
		warn(`[{CONTEXT_NAME}] {name} TextButton 형식이 올바르지 않습니다.`)
		return nil
	end

	return instance
end

local function asFrame(instance: Instance?, name: string): Frame?
	if instance == nil then
		warn(`[{CONTEXT_NAME}] {name}(Frame) 을 찾지 못했습니다.`)
		return nil
	end

	if not instance:IsA("Frame") then
		warn(`[{CONTEXT_NAME}] {name} Frame 형식이 올바르지 않습니다.`)
		return nil
	end

	return instance
end

local function asScrollingFrame(instance: Instance?, name: string): ScrollingFrame?
	if instance == nil then
		warn(`[{CONTEXT_NAME}] {name}(ScrollingFrame) 을 찾지 못했습니다.`)
		return nil
	end

	if not instance:IsA("ScrollingFrame") then
		warn(`[{CONTEXT_NAME}] {name} ScrollingFrame 형식이 올바르지 않습니다.`)
		return nil
	end

	return instance
end

local function asImageLabel(instance: Instance?, name: string): ImageLabel?
	if instance == nil then
		warn(`[{CONTEXT_NAME}] {name}(ImageLabel) 을 찾지 못했습니다.`)
		return nil
	end

	if not instance:IsA("ImageLabel") then
		warn(`[{CONTEXT_NAME}] {name} ImageLabel 형식이 올바르지 않습니다.`)
		return nil
	end

	return instance
end

local function applyItemIcon(icon: ImageLabel, itemId: number, contextName: string)
	local applied = ItemIconUtil.apply(icon, itemId)
	if not applied then
		warn(`[{CONTEXT_NAME}] {contextName} 아이템 아이콘({itemId}) 적용에 실패했습니다.`)
	end
	icon.ImageTransparency = if applied then 0 else 1
end

local function getAuraTypeName(player: Player, auraType: AuraType): string
	local auraStats = AuraData.getAura(auraType)
	if auraStats == nil then
		return auraType
	end

	return Localization.getTextAsync(auraStats.NameKey, player)
end

local function formatStatValue(value: number): string
	if value == math.floor(value) then
		return tostring(math.floor(value))
	end

	local text = string.format("%.2f", value)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	return text
end

local function formatAuraStat(auraType: AuraType, value: number): string
	if auraType == Enums.AuraType.HealthRegen then
		return formatStatValue(value)
	end

	return `{formatStatValue(value)}%`
end

local function resolveListRowTemplate(template: Frame): (TextLabel?, TextLabel?, TextLabel?)
	local powerLabel = asTextLabel(template:FindFirstChild("Power"), "Template.Power")
	local radiusLabel = asTextLabel(template:FindFirstChild("Radius"), "Template.Radius")
	local statLabel = asTextLabel(template:FindFirstChild("Stat"), "Template.Stat")
	if powerLabel == nil or radiusLabel == nil or statLabel == nil then
		return nil, nil, nil
	end

	return powerLabel, radiusLabel, statLabel
end

local function resolveOptionalChoice(mainPanel: Frame): (TextLabel?, { AuraUIUtil.AuraChoiceOptionRefs }?, TextButton?)
	local choiceFrame = mainPanel:FindFirstChild(CHOICE_FRAME_NAME, true)
	if choiceFrame == nil or not choiceFrame:IsA("Frame") then
		return nil, nil, nil
	end

	local powerTitle = asTextLabel(choiceFrame:FindFirstChild("Title"), "Choice.Title")
	local choiceGridFrame = asFrame(choiceFrame:FindFirstChild(CHOICE_GRID_FRAME_NAME), "Choice.Frame")
	if powerTitle == nil or choiceGridFrame == nil then
		return nil, nil, nil
	end

	local choiceOptions: { AuraUIUtil.AuraChoiceOptionRefs } = {}
	for _, auraType in AURA_OPTION_TYPES do
		local optionRefs = AuraUIUtil.resolveChoiceOption(choiceGridFrame, auraType :: AuraType, CONTEXT_NAME)
		if optionRefs == nil then
			return nil, nil, nil
		end

		table.insert(choiceOptions, optionRefs)
	end

	local closeButton = asTextButton(mainPanel:FindFirstChild("CloseButton"), "CloseButton")
	return powerTitle, choiceOptions, closeButton
end

local function resolvePowerUpSection(mainPanel: Frame): (PowerUpShardVisualRefs?, PowerUpButtonVisualRefs?)
	local powerUpFrame = asFrame(mainPanel:FindFirstChild(POWER_UP_FRAME_NAME, true), POWER_UP_FRAME_NAME)
	if powerUpFrame == nil then
		return nil, nil
	end

	local shardFrame = asFrame(powerUpFrame:FindFirstChild("Frame"), "PowerUP.Frame")
	local powerUpButton = asTextButton(powerUpFrame:FindFirstChild("TextButton"), "PowerUP.TextButton")
	if shardFrame == nil or powerUpButton == nil then
		return nil, nil
	end

	local shardIcon = asImageLabel(shardFrame:FindFirstChild("ImageLabel"), "PowerUP.Frame.ImageLabel")
	local shardText = asTextLabel(shardFrame:FindFirstChild("TextLabel"), "PowerUP.Frame.TextLabel")
	local priceSource = shardFrame:FindFirstChild("PriceLabel")
	if priceSource == nil then
		priceSource = powerUpButton:FindFirstChild("PriceLabel")
	end
	local goldSource = shardFrame:FindFirstChild("GoldIcon")
	if goldSource == nil then
		goldSource = powerUpButton:FindFirstChild("ImageLabel")
	end
	local priceLabel = asTextLabel(priceSource, "PowerUP.PriceLabel")
	local goldIcon = asImageLabel(goldSource, "PowerUP.GoldIcon")
	if shardIcon == nil or shardText == nil or priceLabel == nil or goldIcon == nil then
		return nil, nil
	end

	local powerUpLabel = powerUpButton:FindFirstChild("PowerUPLabel")
	local label = if powerUpLabel ~= nil and powerUpLabel:IsA("TextLabel") then powerUpLabel else nil
	local stroke = powerUpButton:FindFirstChildOfClass("UIStroke")

	local shardVisual: PowerUpShardVisualRefs = {
		Icon = shardIcon,
		Text = shardText,
		DefaultTextColor = shardText.TextColor3,
		DefaultIconColor = shardIcon.ImageColor3,
	}

	priceLabel.Visible = false
	goldIcon.Visible = false
	priceLabel.Text = ""

	local buttonVisual: PowerUpButtonVisualRefs = {
		Button = powerUpButton,
		Label = label,
		PriceLabel = priceLabel,
		GoldIcon = goldIcon,
		Stroke = stroke,
		DefaultBackgroundColor = powerUpButton.BackgroundColor3,
		DefaultBackgroundTransparency = powerUpButton.BackgroundTransparency,
		DefaultLabelColor = if label ~= nil then label.TextColor3 else ColorConstants.Common.White,
		DefaultStrokeColor = if stroke ~= nil then stroke.Color else nil,
	}

	return shardVisual, buttonVisual
end

local function configureScrollingFramePadding(scrollingFrame: ScrollingFrame)
	local uiPadding = scrollingFrame:FindFirstChildOfClass("UIPadding")
	if uiPadding == nil then
		warn(`[{CONTEXT_NAME}] List.ScrollingFrame UIPadding 을 찾지 못했습니다.`)
		return
	end

	if uiPadding.PaddingTop.Scale == 0 and uiPadding.PaddingTop.Offset == 0 then
		uiPadding.PaddingTop = UDim.new(0.01, 0)
	end

	if uiPadding.PaddingBottom.Scale == 0 and uiPadding.PaddingBottom.Offset == 0 then
		uiPadding.PaddingBottom = UDim.new(0.01, 0)
	end
end

local SCROLL_BOTTOM_SPACER_COUNT = 2

local function getPaddingPixels(padding: UDim, absoluteSize: number): number
	return padding.Offset + (absoluteSize * padding.Scale)
end

-- 오오라 창의 UIScale 이 1보다 작으면 AbsoluteContentSize 는 줄어든 화면 픽셀이다.
-- ScrollingFrame.CanvasSize 는 배율 적용 전 크기라, 나누지 않으면 스마트폰에서 목록 중간에서 스크롤이 멈춘다.
local function ancestorUiScale(gui: Instance): number
	local current: Instance? = gui
	while current ~= nil do
		local scale = current:FindFirstChildOfClass("UIScale")
		if scale ~= nil and scale.Scale > 0 then
			return scale.Scale
		end
		current = current.Parent
	end
	return 1
end

local function toCanvasOffset(gui: Instance, screenPixels: number): number
	return math.ceil(screenPixels / ancestorUiScale(gui))
end

local function lockVerticalSizeToPixels(guiObject: GuiObject)
	local absoluteY = guiObject.AbsoluteSize.Y
	if absoluteY <= 0 or guiObject.Size.Y.Scale == 0 then
		return
	end

	guiObject.Size = UDim2.new(guiObject.Size.X.Scale, guiObject.Size.X.Offset, 0, absoluteY)
end

local function lockScalePaddingToPixels(scrollingFrame: ScrollingFrame)
	local windowHeight = scrollingFrame.AbsoluteSize.Y
	if windowHeight <= 0 then
		return
	end

	local listLayout = scrollingFrame:FindFirstChildOfClass("UIListLayout")
	if listLayout ~= nil and listLayout.Padding.Scale ~= 0 then
		listLayout.Padding = UDim.new(0, getPaddingPixels(listLayout.Padding, windowHeight))
	end

	local uiPadding = scrollingFrame:FindFirstChildOfClass("UIPadding")
	if uiPadding == nil then
		return
	end

	if uiPadding.PaddingTop.Scale ~= 0 then
		uiPadding.PaddingTop = UDim.new(0, getPaddingPixels(uiPadding.PaddingTop, windowHeight))
	end
	if uiPadding.PaddingBottom.Scale ~= 0 then
		uiPadding.PaddingBottom = UDim.new(0, getPaddingPixels(uiPadding.PaddingBottom, windowHeight))
	end
end

local function expandCanvasToShowLastRow(scrollingFrame: ScrollingFrame, lastRow: Frame)
	local windowHeight = scrollingFrame.AbsoluteSize.Y
	local rowHeight = lastRow.AbsoluteSize.Y
	if windowHeight <= 0 or rowHeight <= 0 then
		return
	end

	local lastRowBottom = (lastRow.AbsolutePosition.Y - scrollingFrame.AbsolutePosition.Y)
		+ scrollingFrame.CanvasPosition.Y
		+ rowHeight

	local paddingBottom = 0
	local uiPadding = scrollingFrame:FindFirstChildOfClass("UIPadding")
	if uiPadding ~= nil then
		paddingBottom = getPaddingPixels(uiPadding.PaddingBottom, windowHeight)
	end

	local requiredCanvasHeight = toCanvasOffset(scrollingFrame, lastRowBottom + paddingBottom + 8)
	if requiredCanvasHeight > scrollingFrame.CanvasSize.Y.Offset then
		scrollingFrame.CanvasSize = UDim2.fromOffset(0, requiredCanvasHeight)
	end
end

local function finalizePowerListCanvas(
	scrollingFrame: ScrollingFrame,
	listRowsById: { [number]: PowerListRowRefs },
	lastLayoutOrder: number
)
	for _, rowRefs in listRowsById do
		lockVerticalSizeToPixels(rowRefs.Frame)
	end

	for index = 1, SCROLL_BOTTOM_SPACER_COUNT do
		local spacer = scrollingFrame:FindFirstChild(`ScrollBottomSpacer_{index}`)
		if spacer ~= nil and spacer:IsA("GuiObject") then
			lockVerticalSizeToPixels(spacer)
		end
	end

	lockScalePaddingToPixels(scrollingFrame)

	scrollingFrame.AutomaticCanvasSize = Enum.AutomaticSize.None

	local layout = scrollingFrame:FindFirstChildOfClass("UIListLayout")
	local contentHeight = if layout ~= nil then layout.AbsoluteContentSize.Y else 0
	local paddingTop = 0
	local paddingBottom = 0
	local uiPadding = scrollingFrame:FindFirstChildOfClass("UIPadding")
	local windowHeight = scrollingFrame.AbsoluteSize.Y
	if uiPadding ~= nil and windowHeight > 0 then
		paddingTop = getPaddingPixels(uiPadding.PaddingTop, windowHeight)
		paddingBottom = getPaddingPixels(uiPadding.PaddingBottom, windowHeight)
	end
	local requiredCanvasHeight = toCanvasOffset(scrollingFrame, contentHeight + paddingTop + paddingBottom + 8)
	if requiredCanvasHeight > 0 then
		scrollingFrame.CanvasSize = UDim2.fromOffset(0, requiredCanvasHeight)
	end

	local lastRow = listRowsById[lastLayoutOrder]
	if lastRow ~= nil then
		expandCanvasToShowLastRow(scrollingFrame, lastRow.Frame)
	end
end

local function ensureNamedScrollBottomSpacer(
	scrollingFrame: ScrollingFrame,
	spacerName: string,
	layoutOrder: number,
	size: UDim2
)
	local existing = scrollingFrame:FindFirstChild(spacerName)
	local spacer: Frame
	if existing ~= nil and existing:IsA("Frame") then
		spacer = existing
	else
		if existing ~= nil then
			existing:Destroy()
		end
		spacer = Instance.new("Frame")
		spacer.Name = spacerName
		spacer.BackgroundTransparency = 1
		spacer.BorderSizePixel = 0
	end

	spacer.LayoutOrder = layoutOrder
	spacer.Size = size
	spacer.Parent = scrollingFrame
end

local function ensureScrollBottomSpacers(scrollingFrame: ScrollingFrame, template: Frame, lastLayoutOrder: number)
	local leftover = scrollingFrame:FindFirstChild("ScrollBottomSpacer")
	if leftover ~= nil then
		leftover:Destroy()
	end

	local spacerSize = UDim2.new(1, 0, template.Size.Y.Scale, template.Size.Y.Offset)
	for index = 1, SCROLL_BOTTOM_SPACER_COUNT do
		ensureNamedScrollBottomSpacer(
			scrollingFrame,
			`ScrollBottomSpacer_{index}`,
			lastLayoutOrder + index,
			spacerSize
		)
	end
end

local function configurePowerListScrolling(scrollingFrame: ScrollingFrame)
	local layout = scrollingFrame:FindFirstChildOfClass("UIListLayout")
	if layout == nil then
		warn(`[{CONTEXT_NAME}] List.ScrollingFrame UIListLayout 을 찾지 못했습니다.`)
		return
	end

	layout.SortOrder = Enum.SortOrder.LayoutOrder

	if layout.Padding.Scale == 0 and layout.Padding.Offset == 0 then
		layout.Padding = UDim.new(0.01, 0)
	end

	configureScrollingFramePadding(scrollingFrame)

	scrollingFrame.ScrollingDirection = Enum.ScrollingDirection.Y
	scrollingFrame.AutomaticCanvasSize = Enum.AutomaticSize.None
	scrollingFrame.ScrollingEnabled = true
	scrollingFrame.Active = true
end

local function buildPowerListRows(
	scrollingFrame: ScrollingFrame,
	template: Frame,
	screenGui: ScreenGui
): { [number]: PowerListRowRefs }
	local listRowsById: { [number]: PowerListRowRefs } = {}

	template.Visible = false
	if template.Parent == scrollingFrame then
		template.Parent = screenGui
	end

	for _, auraPowerId in AuraPowerData.getAllIds() do
		local stats = AuraPowerData.getAuraPower(auraPowerId)
		if stats == nil then
			continue
		end

		local row = template:Clone()
		row.Name = `PowerRow_{auraPowerId}`
		row.LayoutOrder = auraPowerId
		row.Visible = true
		row.Active = false
		row.Parent = scrollingFrame
		for _, descendant in row:GetDescendants() do
			if descendant:IsA("GuiObject") then
				descendant.Active = false
			end
		end

		local powerLabel = asTextLabel(row:FindFirstChild("Power"), `PowerRow_{auraPowerId}.Power`)
		local radiusLabel = asTextLabel(row:FindFirstChild("Radius"), `PowerRow_{auraPowerId}.Radius`)
		local statLabel = asTextLabel(row:FindFirstChild("Stat"), `PowerRow_{auraPowerId}.Stat`)
		if powerLabel == nil or radiusLabel == nil or statLabel == nil then
			row:Destroy()
			continue
		end

		local stroke = row:FindFirstChildOfClass("UIStroke")
		if stroke == nil then
			warn(`[{CONTEXT_NAME}] PowerRow_{auraPowerId} UIStroke 를 찾지 못했습니다.`)
			row:Destroy()
			continue
		end

		local badgeInstance = row:FindFirstChild("Badge")
		local badge = if badgeInstance ~= nil and badgeInstance:IsA("TextLabel") then badgeInstance else nil

		powerLabel.Text = tostring(auraPowerId)
		radiusLabel.Text = formatStatValue(stats.Radius)

		listRowsById[auraPowerId] = {
			Frame = row,
			Power = powerLabel,
			Radius = radiusLabel,
			Stat = statLabel,
			Badge = badge,
			Stroke = stroke,
			AuraPowerId = auraPowerId,
		}
	end

	local listLayout = scrollingFrame:FindFirstChildOfClass("UIListLayout")
	local lastLayoutOrder = 0
	if listLayout ~= nil then
		local allIds = AuraPowerData.getAllIds()
		lastLayoutOrder = if #allIds > 0 then allIds[#allIds] else 0
	end

	configurePowerListScrolling(scrollingFrame)

	if lastLayoutOrder > 0 then
		ensureScrollBottomSpacers(scrollingFrame, template, lastLayoutOrder)
		task.defer(function()
			RunService.Heartbeat:Wait()
			finalizePowerListCanvas(scrollingFrame, listRowsById, lastLayoutOrder)
		end)
	end

	return listRowsById
end

local function resolveAuraGuiUI(root: Instance): AuraGuiUIRefs?
	if not root:IsA("ScreenGui") then
		warn(`[{CONTEXT_NAME}] {SCREEN_GUI_NAME} ScreenGui 형식이 올바르지 않습니다.`)
		return nil
	end

	local mainPanel = asFrame(root:FindFirstChild(MAIN_PANEL_NAME), MAIN_PANEL_NAME)
	if mainPanel == nil then
		return nil
	end

	local listFrame = asFrame(mainPanel:FindFirstChild(LIST_FRAME_NAME, true), LIST_FRAME_NAME)
	if listFrame == nil then
		return nil
	end

	local titleFrame = asFrame(listFrame:FindFirstChild(TITLE_FRAME_NAME), "List.TitleFrame")
	local scrollingFrame = asScrollingFrame(listFrame:FindFirstChild(SCROLLING_FRAME_NAME), "List.ScrollingFrame")
	if titleFrame == nil or scrollingFrame == nil then
		return nil
	end
	local rowTemplate = asFrame(scrollingFrame:FindFirstChild(LIST_ROW_TEMPLATE_NAME), "List.ScrollingFrame.Template")
	if rowTemplate == nil then
		return nil
	end

	if resolveListRowTemplate(rowTemplate) == nil then
		return nil
	end

	local listTitleRadius = asTextLabel(titleFrame:FindFirstChild("Radius"), "List.TitleFrame.Radius")
	local listTitleStat = asTextLabel(titleFrame:FindFirstChild("Stat"), "List.TitleFrame.Stat")
	if listTitleRadius == nil or listTitleStat == nil then
		return nil
	end

	local powerUpShard, powerUpButton = resolvePowerUpSection(mainPanel)
	if powerUpShard == nil or powerUpButton == nil then
		return nil
	end

	local titleLabel = mainPanel:FindFirstChild("TitleLabel")
	local resolvedTitleLabel = if titleLabel ~= nil and titleLabel:IsA("TextLabel") then titleLabel else nil
	local powerTitle, choiceOptions, closeButton = resolveOptionalChoice(mainPanel)
	local scaleInstance = mainPanel:FindFirstChild("AuraScale")
	local ghostInstance = mainPanel:FindFirstChild("GhostOrnament")
	local listHeader = listFrame:FindFirstChild("ListHeader")
	local listTitleInstance = if listHeader ~= nil then listHeader:FindFirstChild("ListTitle") else nil
	local listIconInstance = if listHeader ~= nil then listHeader:FindFirstChild("ListIcon") else nil
	local listNoteInstance = listFrame:FindFirstChild("ListNote")
	local listTitlePowerInstance = titleFrame:FindFirstChild("Power")
	local powerUpFrame = mainPanel:FindFirstChild(POWER_UP_FRAME_NAME, true)
	local costFrame: Frame? = nil
	if powerUpFrame ~= nil then
		local costCandidate = powerUpFrame:FindFirstChild("Frame")
		if costCandidate ~= nil and costCandidate:IsA("Frame") then
			costFrame = costCandidate
		end
	end

	local function asOptionalLabel(instance: Instance?): TextLabel?
		if instance ~= nil and instance:IsA("TextLabel") then
			return instance
		end
		return nil
	end

	local changeFrame = mainPanel:FindFirstChild("ChangeAura", true)
	local changeButtonInstance = if changeFrame ~= nil then changeFrame:FindFirstChild("TextButton") else nil
	local changeButton = if changeButtonInstance ~= nil and changeButtonInstance:IsA("TextButton") then changeButtonInstance else nil
	local changeLabel = if changeButton ~= nil then asOptionalLabel(changeButton:FindFirstChild("Label")) else nil
	local changeHint = if changeFrame ~= nil then asOptionalLabel(changeFrame:FindFirstChild("Hint")) else nil

	return {
		ScreenGui = root,
		MainPanel = mainPanel,
		Scale = if scaleInstance ~= nil and scaleInstance:IsA("UIScale") then scaleInstance else nil,
		TitleLabel = resolvedTitleLabel,
		PowerTitle = powerTitle,
		ListFrame = listFrame,
		ListTitle = asOptionalLabel(listTitleInstance),
		ListIcon = if listIconInstance ~= nil and listIconInstance:IsA("ImageLabel") then listIconInstance else nil,
		ListNote = asOptionalLabel(listNoteInstance),
		ListTitlePower = asOptionalLabel(listTitlePowerInstance),
		NextTitle = if powerUpFrame ~= nil then asOptionalLabel(powerUpFrame:FindFirstChild("NextTitle")) else nil,
		RadiusPreview = if powerUpFrame ~= nil then asOptionalLabel(powerUpFrame:FindFirstChild("RadiusPreview")) else nil,
		StatPreview = if powerUpFrame ~= nil then asOptionalLabel(powerUpFrame:FindFirstChild("StatPreview")) else nil,
		Hint = if powerUpFrame ~= nil then asOptionalLabel(powerUpFrame:FindFirstChild("Hint")) else nil,
		CostFrame = costFrame,
		Ghost = if ghostInstance ~= nil and ghostInstance:IsA("ImageLabel") then ghostInstance else nil,
		ChangeButton = changeButton,
		ChangeLabel = changeLabel,
		ChangeHint = changeHint,
		ChoiceOptions = choiceOptions,
		CloseButton = closeButton,
		ListTitleRadius = listTitleRadius,
		ListTitleStat = listTitleStat,
		ScrollingFrame = scrollingFrame,
		ListRowTemplate = rowTemplate,
		ListRowsById = buildPowerListRows(scrollingFrame, rowTemplate, root),
		PowerUpShard = powerUpShard,
		PowerUpButton = powerUpButton,
	}
end

local function ensureRemote()
	if setAuraTypeRemote ~= nil and powerUpAuraRemote ~= nil then
		return
	end

	local remotesFolder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 30)
	if remotesFolder == nil then
		warn(`[{CONTEXT_NAME}] {REMOTE_FOLDER_NAME} Folder 를 찾지 못했습니다.`)
		return
	end

	if setAuraTypeRemote == nil then
		local setAuraType = remotesFolder:WaitForChild(SET_AURA_TYPE_REMOTE_NAME, 30)
		if setAuraType == nil or not setAuraType:IsA("RemoteEvent") then
			warn(`[{CONTEXT_NAME}] {SET_AURA_TYPE_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
		else
			setAuraTypeRemote = setAuraType
		end
	end

	if powerUpAuraRemote == nil then
		local powerUpAura = remotesFolder:WaitForChild(POWER_UP_AURA_REMOTE_NAME, 30)
		if powerUpAura == nil or not powerUpAura:IsA("RemoteEvent") then
			warn(`[{CONTEXT_NAME}] {POWER_UP_AURA_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
		else
			powerUpAuraRemote = powerUpAura
		end
	end
end

local function requestAuraType(auraType: AuraType)
	local remote = setAuraTypeRemote
	if remote == nil or changePending or powerUpPending then
		if remote == nil then
			warn(`[{CONTEXT_NAME}] {SET_AURA_TYPE_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
		end
		return
	end

	changePending = true
	changeError = false
	changeToken += 1
	local token = changeToken
	pendingChangeType = auraType
	remote:FireServer(auraType)

	local data = PlayerDataController.get()
	if data ~= nil then
		applyPlayerData(data)
	end

	task.delay(1.8, function()
		if not changePending or token ~= changeToken then
			return
		end

		changePending = false
		pendingChangeType = nil
		changeError = true
		local latest = PlayerDataController.get()
		if latest ~= nil then
			applyPlayerData(latest)
		end
	end)
end

local function requestPowerUpAura()
	local remote = powerUpAuraRemote
	if remote == nil or powerUpPending or changePending then
		if remote == nil then
			warn(`[{CONTEXT_NAME}] {POWER_UP_AURA_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
		end
		return
	end

	local OperationConfigController = require(Controllers:WaitForChild("OperationConfigController"))
	local blocked = OperationConfigController.spendBlock("Aura")
	if blocked ~= nil then
		OperationConfigController.show(blocked)
		return
	end

	powerUpPending = true
	powerUpToken += 1
	local token = powerUpToken
	remote:FireServer()

	local data = PlayerDataController.get()
	if data ~= nil then
		applyPlayerData(data)
	end

	task.delay(1.8, function()
		if not powerUpPending or token ~= powerUpToken then
			return
		end

		powerUpPending = false
		local latest = PlayerDataController.get()
		if latest ~= nil then
			applyPlayerData(latest)
		end
	end)
end

local function isPowerUpButtonEnabled(data: PlayerData): boolean
	return AuraPowerUtil.canPowerUp(data.Account.AuraPower, data.Items.AuraShard)
end

local function canPowerUp(data: PlayerData): boolean
	return isPowerUpButtonEnabled(data)
end

local function applyPowerUpButtonVisual(buttonRefs: PowerUpButtonVisualRefs, enabled: boolean)
	local button = buttonRefs.Button
	local defaults = buttonRefs

	button.Active = enabled
	button.AutoButtonColor = false
	button.Selectable = enabled
	defaults.PriceLabel.Visible = false
	defaults.GoldIcon.Visible = false
	defaults.PriceLabel.Text = ""

	if enabled then
		button.BackgroundColor3 = defaults.DefaultBackgroundColor
		button.BackgroundTransparency = defaults.DefaultBackgroundTransparency

		local label = defaults.Label
		if label ~= nil then
			label.TextColor3 = defaults.DefaultLabelColor
			label.TextTransparency = 0
		end

		local stroke = defaults.Stroke
		if stroke ~= nil and defaults.DefaultStrokeColor ~= nil then
			stroke.Color = defaults.DefaultStrokeColor
			stroke.Transparency = 0
			stroke.Enabled = true
		end

		return
	end

	button.BackgroundColor3 = DISABLED_BUTTON_COLOR
	button.BackgroundTransparency = math.clamp(defaults.DefaultBackgroundTransparency + 0.1, 0, 0.45)

	local label = defaults.Label
	if label ~= nil then
		label.TextColor3 = DISABLED_TEXT_COLOR
		label.TextTransparency = 0.15
	end

	local stroke = defaults.Stroke
	if stroke ~= nil then
		stroke.Color = DISABLED_TEXT_COLOR
		stroke.Transparency = 0.35
		stroke.Enabled = true
	end
end

local function applyPowerUpShardVisual(
	shardRefs: PowerUpShardVisualRefs,
	hasInsufficientShard: boolean,
	enabled: boolean
)
	if enabled then
		shardRefs.Text.TextColor3 = shardRefs.DefaultTextColor
		shardRefs.Text.TextTransparency = 0
		shardRefs.Icon.ImageColor3 = shardRefs.DefaultIconColor
		shardRefs.Icon.ImageTransparency = 0
		return
	end

	shardRefs.Text.TextColor3 = if hasInsufficientShard then INSUFFICIENT_TEXT_COLOR else shardRefs.DefaultTextColor
	shardRefs.Text.TextTransparency = 0
	shardRefs.Icon.ImageColor3 = shardRefs.DefaultIconColor
	shardRefs.Icon.ImageTransparency = 0
end

local function statColumnKey(auraType: AuraType): string
	if auraType == Enums.AuraType.HealthRegen then
		return LocalizationKeys.UI.Aura.StatHealthRegen
	elseif auraType == Enums.AuraType.AttackBonus then
		return LocalizationKeys.UI.Aura.StatAttack
	elseif auraType == Enums.AuraType.AttackSpeedBonus then
		return LocalizationKeys.UI.Aura.StatAttackSpeed
	end

	return LocalizationKeys.UI.Aura.StatReduction
end

local function displayedAuraType(data: PlayerData): AuraType
	if previewAuraType ~= nil then
		return previewAuraType
	end
	return data.Account.AuraType :: AuraType
end

local function applyListSection(refs: AuraGuiUIRefs, data: PlayerData, player: Player)
	local auraType = displayedAuraType(data)
	local currentAuraPower = data.Account.AuraPower
	local nextAuraPower = currentAuraPower + 1
	local hasNext = AuraPowerData.getAuraPower(nextAuraPower) ~= nil
	local auraName = getAuraTypeName(player, auraType)
	local columnTitle = Localization.getTextAsync(statColumnKey(auraType), player)
	local currentBadge = Localization.getTextAsync(LocalizationKeys.UI.Aura.Current, player)
	local nextBadge = Localization.getTextAsync(LocalizationKeys.UI.Aura.Next, player)

	refs.ListTitleStat.Text = columnTitle
	if refs.ListTitle ~= nil then
		refs.ListTitle.Text = Localization.getTextAsync(LocalizationKeys.UI.Aura.EffectsTitle, player, {
			name = auraName,
		})
	end
	if refs.ListIcon ~= nil then
		applyItemIcon(refs.ListIcon, AuraUIUtil.getAuraItemId(auraType), "List.ListIcon")
	end

	local auraStats = AuraData.getAura(auraType)
	if refs.ListNote ~= nil and auraStats ~= nil then
		local note = Localization.getTextAsync(auraStats.DescKey, player)
		if auraType == Enums.AuraType.HealthRegen then
			local fixedHeal = Localization.getTextAsync(LocalizationKeys.UI.Aura.FixedHeal, player)
			note = `{note}\n{fixedHeal}`
		end
		refs.ListNote.Text = note
	end

	for _, row in refs.ListRowsById do
		local isCurrent = row.AuraPowerId == currentAuraPower
		local isNext = hasNext and row.AuraPowerId == nextAuraPower
		row.Stat.Text = formatAuraStat(auraType, AuraPowerUtil.getAuraTypeValue(row.AuraPowerId, auraType))
		row.Stroke.Enabled = isCurrent
		row.Stroke.Color = MINT
		local badge = row.Badge
		if badge ~= nil then
			badge.Visible = isCurrent or isNext
			if isCurrent then
				badge.Text = currentBadge
				badge.BackgroundColor3 = MINT
				if badge:IsA("TextLabel") or badge:IsA("TextButton") then
					MintTextStyle.apply(badge)
				end
			elseif isNext then
				badge.Text = nextBadge
				badge.BackgroundColor3 = Color3.fromRGB(90, 78, 120)
				badge.TextColor3 = Color3.fromRGB(245, 247, 251)
				if badge:IsA("TextLabel") or badge:IsA("TextButton") then
					MintTextStyle.showOnDark(badge)
				end
			end
		end
	end
end

local function layoutShardRow(shardRefs: PowerUpShardVisualRefs, hint: TextLabel?)
	local icon = shardRefs.Icon
	local count = shardRefs.Text
	local frame = icon.Parent
	if icon:GetAttribute(SHARD_ROW_SCALED_ATTRIBUTE) ~= true then
		icon:SetAttribute(SHARD_ROW_SCALED_ATTRIBUTE, true)
		local side = math.max(1, math.floor(icon.Size.X.Offset * SHARD_ROW_SCALE + 0.5))
		icon:SetAttribute("ShardSide", side)
		count.TextSize = math.max(1, math.floor(count.TextSize * SHARD_ROW_SCALE + 0.5))
	end
	local side = icon:GetAttribute("ShardSide")
	local iconSide = if typeof(side) == "number" then side else math.max(1, math.floor(icon.Size.X.Offset))
	local rowHeight = iconSide + 1
	if frame ~= nil and frame:IsA("GuiObject") then
		frame.Size = UDim2.new(1, 0, 0, rowHeight)
	end
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, 0, 0.5, 0)
	icon.Size = UDim2.fromOffset(iconSide, iconSide)
	count.TextScaled = false
	count.TextWrapped = false
	count.TextTruncate = Enum.TextTruncate.None
	count.TextXAlignment = Enum.TextXAlignment.Left
	count.TextYAlignment = Enum.TextYAlignment.Center
	count.AutomaticSize = Enum.AutomaticSize.X
	count.AnchorPoint = Vector2.new(0, 0.5)
	count.Position = UDim2.new(0, iconSide + SHARD_GAP, 0.5, 0)
	count.Size = UDim2.fromOffset(0, rowHeight)
	if frame ~= nil and frame:IsA("GuiObject") then
		local gold = frame:FindFirstChild("GoldIcon")
		if gold ~= nil and gold:IsA("GuiObject") then
			gold.AnchorPoint = Vector2.new(0, 0.5)
			gold.Position = UDim2.new(gold.Position.X.Scale, gold.Position.X.Offset, 0.5, 0)
		end
		local price = frame:FindFirstChild("PriceLabel")
		if price ~= nil and price:IsA("GuiObject") then
			price.AnchorPoint = Vector2.new(0, 0.5)
			price.Position = UDim2.new(price.Position.X.Scale, price.Position.X.Offset, 0.5, 0)
			price.Size = UDim2.new(price.Size.X.Scale, price.Size.X.Offset, 0, rowHeight)
		end
	end
	if hint == nil or frame == nil then
		return
	end
	if hint.Parent ~= frame then
		hint.Parent = frame
	end
	local countWidth = TextService:GetTextSize(count.Text, count.TextSize, count.Font, Vector2.new(1000, rowHeight)).X
	local hintX = iconSide + SHARD_GAP + countWidth + SHARD_GAP
	hint.AnchorPoint = Vector2.new(0, 0.5)
	hint.Position = UDim2.new(0, hintX, 0.5, 0)
	hint.Size = UDim2.new(1, -(hintX + 4), 0, rowHeight)
	hint.TextWrapped = false
	hint.TextTruncate = Enum.TextTruncate.AtEnd
	hint.TextXAlignment = Enum.TextXAlignment.Left
	hint.TextYAlignment = Enum.TextYAlignment.Center
end

local function applyPowerUpSection(refs: AuraGuiUIRefs, data: PlayerData, player: Player)
	local auraPower = data.Account.AuraPower
	local auraType = displayedAuraType(data)
	local powerStats = AuraPowerData.getAuraPower(auraPower)
	local nextStats = AuraPowerData.getAuraPower(auraPower + 1)
	local buttonRefs = refs.PowerUpButton
	local shardRefs = refs.PowerUpShard
	local isMax = powerStats == nil or powerStats.ReqShard <= 0 or nextStats == nil
	local canUpgrade = isPowerUpButtonEnabled(data)
	local enabled = canUpgrade and not powerUpPending and not changePending

	if refs.CostFrame ~= nil then
		refs.CostFrame.Visible = not isMax
	end

	local label = buttonRefs.Label
	if label ~= nil then
		local labelKey = if isMax then LocalizationKeys.UI.Aura.MaxPower else LocalizationKeys.UI.Aura.PowerUp
		label.Text = Localization.getTextAsync(labelKey, player)
	end

	if refs.NextTitle ~= nil then
		if isMax or nextStats == nil then
			refs.NextTitle.Text = Localization.getTextAsync(LocalizationKeys.UI.Aura.MaxPower, player)
		else
			refs.NextTitle.Text = Localization.getTextAsync(LocalizationKeys.UI.Aura.NextPower, player, {
				power = tostring(auraPower + 1),
			})
		end
	end

	local radiusLabel = Localization.getTextAsync(LocalizationKeys.UI.Aura.Radius, player)
	local statLabel = Localization.getTextAsync(statColumnKey(auraType), player)
	if powerStats ~= nil and nextStats ~= nil and not isMax then
		local radiusText = Localization.getTextAsync(LocalizationKeys.UI.Aura.Preview, player, {
			label = radiusLabel,
			current = formatStatValue(powerStats.Radius),
			next = formatStatValue(nextStats.Radius),
		})
		local statText = Localization.getTextAsync(LocalizationKeys.UI.Aura.Preview, player, {
			label = statLabel,
			current = formatAuraStat(auraType, AuraPowerUtil.getAuraTypeValue(auraPower, auraType)),
			next = formatAuraStat(auraType, AuraPowerUtil.getAuraTypeValue(auraPower + 1, auraType)),
		})
		if refs.RadiusPreview ~= nil then
			refs.RadiusPreview.Text = radiusText
			refs.RadiusPreview.Visible = true
		end
		if refs.StatPreview ~= nil then
			refs.StatPreview.Text = statText
			refs.StatPreview.Visible = true
		end
	else
		if refs.RadiusPreview ~= nil then
			refs.RadiusPreview.Visible = false
			refs.RadiusPreview.Text = ""
		end
		if refs.StatPreview ~= nil then
			refs.StatPreview.Visible = false
			refs.StatPreview.Text = ""
		end
	end

	if powerStats == nil or isMax then
		shardRefs.Text.Text = ""
		buttonRefs.PriceLabel.Text = ""
		applyPowerUpShardVisual(shardRefs, false, false)
		applyPowerUpButtonVisual(buttonRefs, false)
		if refs.Hint ~= nil then
			refs.Hint.Text = ""
		end
		layoutShardRow(shardRefs, refs.Hint)
		return
	end

	local hasInsufficientShard = data.Items.AuraShard < powerStats.ReqShard

	shardRefs.Text.Text = `{data.Items.AuraShard}/{powerStats.ReqShard}`

	applyPowerUpShardVisual(shardRefs, hasInsufficientShard, enabled)
	applyPowerUpButtonVisual(buttonRefs, enabled)

	if refs.Hint ~= nil then
		refs.Hint.Text = if hasInsufficientShard
			then Localization.getTextAsync(LocalizationKeys.UI.Aura.NeedShard, player)
			else ""
	end
	layoutShardRow(shardRefs, refs.Hint)
end

local function applyChoiceSection(refs: AuraGuiUIRefs, data: PlayerData, player: Player)
	local choiceOptions = refs.ChoiceOptions
	if choiceOptions == nil then
		return
	end

	local equippedType = data.Account.AuraType :: AuraType
	local previewType = displayedAuraType(data)
	local auraPower = data.Account.AuraPower
	local inUseText = Localization.getTextAsync(LocalizationKeys.UI.Aura.InUse, player)
	local previewText = Localization.getTextAsync(LocalizationKeys.UI.Aura.PreviewBadge, player)
	local sharedPower = Localization.getTextAsync(LocalizationKeys.UI.Aura.SharedPower, player)
	local cardsLocked = changePending or powerUpPending

	if refs.PowerTitle ~= nil then
		refs.PowerTitle.Text = `{sharedPower} <font color="#{MINT_HEX}">{auraPower}</font>`
	end

	for _, option in choiceOptions do
		local available = AuraPowerUtil.isAuraTypeAvailable(auraPower, option.AuraType)
		AuraUIUtil.applyChoiceOption(option, equippedType, previewType, available, CONTEXT_NAME)
		option.Button.Active = not cardsLocked
		if option.NameLabel ~= nil then
			option.NameLabel.Text = getAuraTypeName(player, option.AuraType)
			option.NameLabel.TextTruncate = Enum.TextTruncate.None
			option.NameLabel.TextWrapped = true
			option.NameLabel.TextSize = 14
			option.NameLabel.TextYAlignment = Enum.TextYAlignment.Top
			option.NameLabel.Position = UDim2.fromOffset(6, 46)
			option.NameLabel.Size = UDim2.new(1, -12, 1, -68)
		end
		if option.InUseLabel ~= nil then
			option.InUseLabel.Text = if option.AuraType == equippedType then inUseText else previewText
		end

		local unlockLabel = option.UnlockLabel
		if unlockLabel == nil or available then
			continue
		end

		local unlockPower = AuraPowerUtil.getMinAuraPowerForType(option.AuraType)
		if unlockPower == nil then
			unlockLabel.Text = ""
			continue
		end

		unlockLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Aura.UnlockAt, player, {
			power = tostring(unlockPower),
		})
	end
end

local function applyChangeSection(refs: AuraGuiUIRefs, data: PlayerData, player: Player)
	local button = refs.ChangeButton
	if button == nil then
		return
	end

	local equippedType = data.Account.AuraType :: AuraType
	local previewType = displayedAuraType(data)
	local available = AuraPowerUtil.isAuraTypeAvailable(data.Account.AuraPower, previewType)
	local busy = changePending or powerUpPending
	local enabled = previewType ~= equippedType and available and not busy

	button.Active = enabled
	button.AutoButtonColor = false
	button.Selectable = enabled
	button.BackgroundColor3 = if enabled then MINT else DISABLED_BUTTON_COLOR

	if refs.ChangeLabel ~= nil then
		refs.ChangeLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Aura.Change, player)
		if enabled then
			MintTextStyle.apply(refs.ChangeLabel)
		else
			refs.ChangeLabel.TextColor3 = DISABLED_TEXT_COLOR
			MintTextStyle.showOnDark(refs.ChangeLabel)
		end
	end

	if refs.ChangeHint ~= nil then
		local hint = ""
		local hintColor = Color3.fromRGB(200, 204, 214)
		if changePending then
			hint = Localization.getTextAsync(LocalizationKeys.UI.Aura.Changing, player)
		elseif changeError then
			hint = Localization.getTextAsync(LocalizationKeys.UI.Aura.ChangeFailed, player)
			hintColor = INSUFFICIENT_TEXT_COLOR
		elseif not available then
			local unlockPower = AuraPowerUtil.getMinAuraPowerForType(previewType)
			if unlockPower ~= nil then
				hint = Localization.getTextAsync(LocalizationKeys.UI.Aura.Locked, player, {
					power = tostring(unlockPower),
				})
			end
		elseif previewType ~= equippedType then
			hint = Localization.getTextAsync(LocalizationKeys.UI.Aura.ChangeNote, player)
		end
		refs.ChangeHint.Text = hint
		refs.ChangeHint.TextColor3 = hintColor
	end
end

local function applyStaticSection(refs: AuraGuiUIRefs, player: Player)
	Localization.preloadAsync(player)

	if refs.TitleLabel ~= nil then
		refs.TitleLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Aura.Title, player)
	end

	refs.ListTitleRadius.Text = Localization.getTextAsync(LocalizationKeys.UI.Aura.Radius, player)
	if refs.ListTitlePower ~= nil then
		refs.ListTitlePower.Text = Localization.getTextAsync(LocalizationKeys.UI.Aura.Power, player)
	end

	applyItemIcon(refs.PowerUpShard.Icon, ITEM_ID_AURA_SHARD, "PowerUP.Frame.ImageLabel")

	if refs.CloseButton ~= nil then
		local closeIcon = refs.CloseButton:FindFirstChild("Icon")
		if closeIcon ~= nil and closeIcon:IsA("ImageLabel") then
			applyItemIcon(closeIcon, UIIconIds.Close, "CloseButton.Icon")
		end
	end
	if refs.Ghost ~= nil then
		UIImageUtil.apply(refs.Ghost, "ornament-ghost")
	end
	local choiceOptions = refs.ChoiceOptions
	if choiceOptions ~= nil then
		for _, option in choiceOptions do
			if option.CheckIcon ~= nil then
				applyItemIcon(option.CheckIcon, UIIconIds.Check, "Choice.Check")
			end
			if option.LockIcon ~= nil then
				applyItemIcon(option.LockIcon, UIIconIds.Lock, "Choice.LockIcon")
			end
		end
	end

	refs.PowerUpShard.DefaultIconColor = refs.PowerUpShard.Icon.ImageColor3
end

function applyPlayerData(data: PlayerData)
	local refs = uiRefs
	local player = localPlayer
	if refs == nil or player == nil then
		return
	end

	local previousPower = trackedAuraPower
	local nextPower = data.Account.AuraPower
	if powerUpPending and previousPower ~= nil and nextPower ~= previousPower then
		powerUpPending = false
	end
	if changePending and pendingChangeType ~= nil and data.Account.AuraType == pendingChangeType then
		changePending = false
		pendingChangeType = nil
		changeError = false
		previewAuraType = data.Account.AuraType :: AuraType
	end

	applyChoiceSection(refs, data, player)
	applyChangeSection(refs, data, player)
	applyListSection(refs, data, player)
	applyPowerUpSection(refs, data, player)

	local shouldScroll = GuiController.getCurrent() == "Aura" and previousPower ~= nil and previousPower ~= nextPower
	trackedAuraPower = nextPower
	if shouldScroll then
		task.defer(function()
			RunService.Heartbeat:Wait()
			if uiRefs ~= nil and GuiController.getCurrent() == "Aura" then
				scrollPowerListToAuraPower(uiRefs, nextPower)
			end
		end)
	end
end

local function onAuraOptionActivated(option: AuraUIUtil.AuraChoiceOptionRefs)
	if changePending or powerUpPending then
		return
	end

	previewAuraType = option.AuraType
	changeError = false
	local data = PlayerDataController.get()
	if data ~= nil then
		applyPlayerData(data)
	end
end

local function bindGuiVisibility()
	GuiController.onChanged(function(current: GuiController.GuiScreen)
		if current == "Aura" then
			local refs = uiRefs
			local data = PlayerDataController.get()
			if changePending and pendingChangeType ~= nil then
				previewAuraType = pendingChangeType
			elseif data ~= nil then
				previewAuraType = data.Account.AuraType :: AuraType
				changeError = false
			end
			if data ~= nil then
				applyPlayerData(data)
			end

			if refs ~= nil then
				local auraPower = if data ~= nil then data.Account.AuraPower else 1
				task.defer(function()
					RunService.Heartbeat:Wait()
					if uiRefs == nil or GuiController.getCurrent() ~= "Aura" then
						return
					end
					local lastId = 0
					for auraPowerId in uiRefs.ListRowsById do
						if auraPowerId > lastId then
							lastId = auraPowerId
						end
					end
					if lastId > 0 then
						finalizePowerListCanvas(uiRefs.ScrollingFrame, uiRefs.ListRowsById, lastId)
					end
					scrollPowerListToAuraPower(uiRefs, auraPower)
				end)
			end
		end
	end)
end

local function bindInteractions(refs: AuraGuiUIRefs)
	if refs.CloseButton ~= nil then
		refs.CloseButton.Activated:Connect(function()
			if GuiController.getCurrent() == "Aura" then
				GuiController.showMainDeck()
			end
		end)
	end

	local choiceOptions = refs.ChoiceOptions
	if choiceOptions ~= nil then
		for _, option in choiceOptions do
			option.Button.Activated:Connect(function()
				local data = PlayerDataController.get()
				if data == nil then
					return
				end

				onAuraOptionActivated(option)
			end)
		end
	end

	if refs.ChangeButton ~= nil then
		refs.ChangeButton.Activated:Connect(function()
			local data = PlayerDataController.get()
			local previewType = if data ~= nil then displayedAuraType(data) else nil
			if data == nil or previewType == nil or changePending or powerUpPending then
				return
			end
			if previewType == data.Account.AuraType or not AuraPowerUtil.isAuraTypeAvailable(data.Account.AuraPower, previewType) then
				SoundManager.playSfx("UIError")
				return
			end

			requestAuraType(previewType)
		end)
	end

	refs.PowerUpButton.Button.Activated:Connect(function()
		local data = PlayerDataController.get()
		if changePending or powerUpPending then
			return
		end
		if data == nil or not canPowerUp(data) then
			if data ~= nil then
				SoundManager.playSfx("UIError")
			end
			return
		end

		requestPowerUpAura()
	end)
end

local function ensurePlayerDataBinding()
	if isPlayerDataBound then
		return
	end

	isPlayerDataBound = true

	local data = PlayerDataController.waitFor()
	if data == nil then
		warn(`[{CONTEXT_NAME}] PlayerData 로드를 기다리지 못했습니다.`)
		return
	end

	applyPlayerData(data)
	PlayerDataController.onChanged(applyPlayerData)
end

local safeProbeHooked = false

local function readSafeRect(viewport: Vector2): (Vector2, Vector2)
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	if playerGui ~= nil then
		local probe = playerGui:FindFirstChild("AuraSafeProbe")
		if probe == nil or not probe:IsA("ScreenGui") then
			local created = Instance.new("ScreenGui")
			created.Name = "AuraSafeProbe"
			created.ResetOnSpawn = false
			created.DisplayOrder = 0
			created.Enabled = true
			created.Parent = playerGui
			probe = created
		end
		if probe:IsA("ScreenGui") then
			probe.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
			probe.ClipToDeviceSafeArea = true
			if probe.AbsoluteSize.X > 0 and probe.AbsoluteSize.Y > 0 then
				return probe.AbsolutePosition, Vector2.new(
					math.min(probe.AbsoluteSize.X, viewport.X),
					math.min(probe.AbsoluteSize.Y, viewport.Y)
				)
			end
		end
	end

	local inset = GuiService:GetGuiInset()
	return inset, Vector2.new(
		math.max(1, viewport.X - inset.X),
		math.max(1, viewport.Y - inset.Y)
	)
end

local function applyFontScale(root: Instance)
	if root:GetAttribute(FONT_SCALED_ATTRIBUTE) == true then
		return
	end
	root:SetAttribute(FONT_SCALED_ATTRIBUTE, true)
	for _, descendant in root:GetDescendants() do
		if descendant:IsA("TextLabel") or descendant:IsA("TextButton") or descendant:IsA("TextBox") then
			if not descendant.TextScaled then
				descendant.TextSize = math.max(1, math.floor(descendant.TextSize * FONT_SCALE + 0.5))
			end
			local constraint = descendant:FindFirstChildOfClass("UITextSizeConstraint")
			if constraint ~= nil then
				local minSize = math.max(1, math.floor(constraint.MinTextSize * FONT_SCALE + 0.5))
				constraint.MinTextSize = minSize
				constraint.MaxTextSize = math.max(minSize, math.floor(constraint.MaxTextSize * FONT_SCALE + 0.5))
			end
		end
	end
end

local function layoutAura(refs: AuraGuiUIRefs)
	local camera = Workspace.CurrentCamera
	local viewport = if camera ~= nil then camera.ViewportSize else Vector2.new(1280, 720)
	local safeOrigin, safeSize = readSafeRect(viewport)
	local guiSize = refs.ScreenGui.AbsoluteSize
	local safeW = safeSize.X
	local safeH = safeSize.Y
	if guiSize.X > 20 and guiSize.Y > 20 then
		safeW = math.min(safeW, guiSize.X)
		safeH = math.min(safeH, guiSize.Y)
	end

	local margin = 16
	local availW = math.max(1, safeW - margin * 2)
	local availH = math.max(1, safeH - margin * 2)
	applyFontScale(refs.MainPanel)
	-- 세로는 기존 540 디자인을 유지하고, 가로는 유닛·덱 패널의 화면 폭에 맞춘다.
	local deck = UnitDeckGuiLayout.compute(safeW, safeH)
	local deckVisualW = deck.Scale * UnitDeckGuiLayout.DESIGN_WIDTH
	local heightScale = math.min(1, availH / PANEL_HEIGHT)
	if heightScale <= 0 then
		heightScale = 1
	end
	local currentVisualW = PANEL_WIDTH * math.min(heightScale, availW / PANEL_WIDTH)
	local targetVisualW = math.min(availW, math.max(currentVisualW, deckVisualW))
	local designW = math.max(PANEL_WIDTH, targetVisualW / heightScale)
	refs.MainPanel.Size = UDim2.fromOffset(designW, PANEL_HEIGHT)
	if refs.Scale ~= nil then
		refs.Scale.Scale = math.min(heightScale, availW / designW)
	end

	local origin = refs.ScreenGui.AbsolutePosition
	refs.MainPanel.Position = UDim2.fromOffset(
		safeOrigin.X + safeW * 0.5 - origin.X,
		safeOrigin.Y + safeH * 0.5 - origin.Y
	)

	task.defer(function()
		if uiRefs ~= refs then
			return
		end
		local lastId = 0
		for auraPowerId in refs.ListRowsById do
			if auraPowerId > lastId then
				lastId = auraPowerId
			end
		end
		if lastId > 0 then
			finalizePowerListCanvas(refs.ScrollingFrame, refs.ListRowsById, lastId)
		end
	end)

	local title = refs.TitleLabel
	local ghost = refs.Ghost
	if title ~= nil and ghost ~= nil and title.TextBounds.X > 0 then
		ghost.AnchorPoint = Vector2.new(1, 0.5)
		ghost.Position = UDim2.new(0.5, -(title.TextBounds.X * 0.5 + 10), 0, 28)
	end
end

local function bindLayout(refs: AuraGuiUIRefs)
	local pending = false
	local function requestLayout()
		if pending then
			return
		end
		pending = true
		task.defer(function()
			pending = false
			if uiRefs ~= nil then
				layoutAura(uiRefs)
			end
		end)
	end

	refs.ScreenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(requestLayout)
	local function bindCamera(camera: Camera)
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(requestLayout)
	end
	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		bindCamera(camera)
	end
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		local nextCamera = Workspace.CurrentCamera
		if nextCamera ~= nil then
			bindCamera(nextCamera)
		end
		requestLayout()
	end)
	layoutAura(refs)
	local playerGui = if localPlayer ~= nil then localPlayer:FindFirstChild("PlayerGui") else nil
	local probe = if playerGui ~= nil then playerGui:FindFirstChild("AuraSafeProbe") else nil
	if probe ~= nil and probe:IsA("ScreenGui") and not safeProbeHooked then
		safeProbeHooked = true
		probe:GetPropertyChangedSignal("AbsoluteSize"):Connect(requestLayout)
	end
end

function AuraGuiUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end

		localPlayer = player
		ensureRemote()

		local playerGui = player:WaitForChild("PlayerGui")
		local screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
		if screenGui == nil then
			return
		end

		local refs = resolveAuraGuiUI(screenGui)
		if refs == nil then
			return
		end

		uiRefs = refs
		applyStaticSection(refs, player)
		Localization.onChanged(function()
			local current = uiRefs
			local owner = localPlayer
			if current == nil or owner == nil then
				return
			end
			applyStaticSection(current, owner)
			local data = PlayerDataController.get()
			if data ~= nil then
				applyPlayerData(data)
			end
		end)
		bindLayout(refs)
		bindInteractions(refs)
		bindGuiVisibility()
		ensurePlayerDataBinding()
	end)
end

return AuraGuiUIController
