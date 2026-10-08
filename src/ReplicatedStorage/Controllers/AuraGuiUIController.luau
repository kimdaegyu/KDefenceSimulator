--!strict
--[[
	AuraGuiUIController (Client)
	역할: Lobby Place StarterGui AuraGui MainPanel UI 를 PlayerData 와 동기화하고
	      오오라 타입 선택·파워 목록·파워업 UI 를 처리합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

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
local AuraUIUtil = require(Util:WaitForChild("AuraUIUtil"))
local AuraPowerUtil = require(Util:WaitForChild("AuraPowerUtil"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))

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
local POWER_TITLE_PREFIX = "Power "
local SELECTED_ROW_SCROLL_TOP_GAP = 8

local ITEM_ID_GOLD = 1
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
	DefaultPriceColor: Color3,
	DefaultGoldIconColor: Color3,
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
	TitleLabel: TextLabel?,
	PowerTitle: TextLabel?,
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
		return tostring(value)
	end

	return tostring(value)
end

local function formatAuraStatPercent(value: number): string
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
	local choiceFrame = mainPanel:FindFirstChild(CHOICE_FRAME_NAME)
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
	local powerUpFrame = asFrame(mainPanel:FindFirstChild(POWER_UP_FRAME_NAME), POWER_UP_FRAME_NAME)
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
	local priceLabel = asTextLabel(powerUpButton:FindFirstChild("PriceLabel"), "PowerUP.TextButton.PriceLabel")
	local goldIcon = asImageLabel(powerUpButton:FindFirstChild("ImageLabel"), "PowerUP.TextButton.ImageLabel")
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

	local buttonVisual: PowerUpButtonVisualRefs = {
		Button = powerUpButton,
		Label = label,
		PriceLabel = priceLabel,
		GoldIcon = goldIcon,
		Stroke = stroke,
		DefaultBackgroundColor = powerUpButton.BackgroundColor3,
		DefaultBackgroundTransparency = powerUpButton.BackgroundTransparency,
		DefaultLabelColor = if label ~= nil then label.TextColor3 else ColorConstants.Common.White,
		DefaultPriceColor = priceLabel.TextColor3,
		DefaultGoldIconColor = goldIcon.ImageColor3,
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

	local requiredCanvasHeight = lastRowBottom + paddingBottom
	if requiredCanvasHeight > scrollingFrame.AbsoluteCanvasSize.Y then
		scrollingFrame.CanvasSize = UDim2.new(0, 0, 0, requiredCanvasHeight)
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

	scrollingFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y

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
	scrollingFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scrollingFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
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
		row.Parent = scrollingFrame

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

		powerLabel.Text = tostring(auraPowerId)
		radiusLabel.Text = formatStatValue(stats.Radius)

		listRowsById[auraPowerId] = {
			Frame = row,
			Power = powerLabel,
			Radius = radiusLabel,
			Stat = statLabel,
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

	local listFrame = asFrame(mainPanel:FindFirstChild(LIST_FRAME_NAME), LIST_FRAME_NAME)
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

	return {
		ScreenGui = root,
		TitleLabel = resolvedTitleLabel,
		PowerTitle = powerTitle,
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
	if remote == nil then
		warn(`[{CONTEXT_NAME}] {SET_AURA_TYPE_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
		return
	end

	remote:FireServer(auraType)
end

local function requestPowerUpAura()
	local remote = powerUpAuraRemote
	if remote == nil then
		warn(`[{CONTEXT_NAME}] {POWER_UP_AURA_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
		return
	end

	remote:FireServer()
end

local function isPowerUpButtonEnabled(data: PlayerData): boolean
	local auraPower = data.Account.AuraPower
	local powerStats = AuraPowerData.getAuraPower(auraPower)
	if powerStats == nil or powerStats.ReqShard <= 0 then
		return false
	end

	if AuraPowerUtil.hasInsufficientPowerUpResources(auraPower, data.Items.AuraShard, data.Items.Gold) then
		return false
	end

	return AuraPowerData.getAuraPower(auraPower + 1) ~= nil
end

local function canPowerUp(data: PlayerData): boolean
	return isPowerUpButtonEnabled(data)
end

local function applyPowerUpButtonVisual(
	buttonRefs: PowerUpButtonVisualRefs,
	enabled: boolean,
	hasInsufficientGold: boolean
)
	local button = buttonRefs.Button
	local defaults = buttonRefs

	button.Active = enabled
	button.AutoButtonColor = false
	button.Selectable = enabled

	if enabled then
		button.BackgroundColor3 = defaults.DefaultBackgroundColor
		button.BackgroundTransparency = defaults.DefaultBackgroundTransparency

		local label = defaults.Label
		if label ~= nil then
			label.TextColor3 = defaults.DefaultLabelColor
			label.TextTransparency = 0
		end

		defaults.PriceLabel.TextColor3 = defaults.DefaultPriceColor
		defaults.PriceLabel.TextTransparency = 0
		defaults.GoldIcon.ImageColor3 = defaults.DefaultGoldIconColor
		defaults.GoldIcon.ImageTransparency = 0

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

	defaults.PriceLabel.TextColor3 = if hasInsufficientGold then INSUFFICIENT_TEXT_COLOR else DISABLED_TEXT_COLOR
	defaults.PriceLabel.TextTransparency = if hasInsufficientGold then 0 else 0.15
	defaults.GoldIcon.ImageColor3 = defaults.DefaultGoldIconColor
	defaults.GoldIcon.ImageTransparency = 0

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

	shardRefs.Text.TextColor3 = if hasInsufficientShard then INSUFFICIENT_TEXT_COLOR else DISABLED_TEXT_COLOR
	shardRefs.Text.TextTransparency = if hasInsufficientShard then 0 else 0.15
	shardRefs.Icon.ImageColor3 = shardRefs.DefaultIconColor
	shardRefs.Icon.ImageTransparency = 0
end

local function applyListSection(refs: AuraGuiUIRefs, data: PlayerData, player: Player)
	local auraType = data.Account.AuraType
	local currentAuraPower = data.Account.AuraPower

	refs.ListTitleStat.Text = getAuraTypeName(player, auraType :: AuraType)

	for _, row in refs.ListRowsById do
		row.Stat.Text = formatAuraStatPercent(AuraPowerUtil.getAuraTypeValue(row.AuraPowerId, auraType :: AuraType))
		row.Stroke.Enabled = row.AuraPowerId == currentAuraPower
	end
end

local function applyPowerUpSection(refs: AuraGuiUIRefs, data: PlayerData)
	local auraPower = data.Account.AuraPower
	local powerStats = AuraPowerData.getAuraPower(auraPower)
	local buttonRefs = refs.PowerUpButton
	local shardRefs = refs.PowerUpShard

	if powerStats == nil then
		shardRefs.Text.Text = "0/0"
		buttonRefs.PriceLabel.Text = "0"
		applyPowerUpShardVisual(shardRefs, true, false)
		applyPowerUpButtonVisual(buttonRefs, false, true)
		return
	end

	local hasInsufficientShard = data.Items.AuraShard < powerStats.ReqShard
	local hasInsufficientGold = data.Items.Gold < powerStats.PowerUpGold
	local enabled = isPowerUpButtonEnabled(data)

	shardRefs.Text.Text = `{data.Items.AuraShard}/{powerStats.ReqShard}`
	buttonRefs.PriceLabel.Text = CurrencyUtil.format(powerStats.PowerUpGold)

	applyPowerUpShardVisual(shardRefs, hasInsufficientShard, enabled)
	applyPowerUpButtonVisual(buttonRefs, enabled, hasInsufficientGold)
end

local function applyChoiceSection(refs: AuraGuiUIRefs, data: PlayerData, player: Player)
	local choiceOptions = refs.ChoiceOptions
	if choiceOptions == nil then
		return
	end

	local auraType = data.Account.AuraType
	local auraPower = data.Account.AuraPower
	local activateText = Localization.getTextAsync(LocalizationKeys.UI.Aura.Activate, player)

	if refs.PowerTitle ~= nil then
		refs.PowerTitle.Text = `{POWER_TITLE_PREFIX}{auraPower}`
	end

	for _, option in choiceOptions do
		local available = AuraPowerUtil.isAuraTypeAvailable(auraPower, option.AuraType)
		AuraUIUtil.applyChoiceOption(option, auraType :: AuraType, available, CONTEXT_NAME)

		local unlockLabel = option.UnlockLabel
		if unlockLabel == nil then
			continue
		end

		if available then
			continue
		end

		local unlockPower = AuraPowerUtil.getMinAuraPowerForType(option.AuraType)
		if unlockPower == nil then
			unlockLabel.Text = ""
			continue
		end

		unlockLabel.Text = `{POWER_TITLE_PREFIX}{unlockPower} {activateText}`
	end
end

local function applyStaticSection(refs: AuraGuiUIRefs, player: Player)
	Localization.preloadAsync(player)

	if refs.TitleLabel ~= nil then
		refs.TitleLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Aura.Title, player)
	end

	refs.ListTitleRadius.Text = Localization.getTextAsync(LocalizationKeys.UI.Aura.Radius, player)

	applyItemIcon(refs.PowerUpShard.Icon, ITEM_ID_AURA_SHARD, "PowerUP.Frame.ImageLabel")
	applyItemIcon(refs.PowerUpButton.GoldIcon, ITEM_ID_GOLD, "PowerUP.TextButton.ImageLabel")

	refs.PowerUpShard.DefaultIconColor = refs.PowerUpShard.Icon.ImageColor3
	refs.PowerUpButton.DefaultGoldIconColor = refs.PowerUpButton.GoldIcon.ImageColor3
end

local function applyPlayerData(data: PlayerData)
	local refs = uiRefs
	local player = localPlayer
	if refs == nil or player == nil then
		return
	end

	applyChoiceSection(refs, data, player)
	applyListSection(refs, data, player)
	applyPowerUpSection(refs, data)
end

local function onAuraOptionActivated(option: AuraUIUtil.AuraChoiceOptionRefs, auraPower: number)
	if not AuraPowerUtil.isAuraTypeAvailable(auraPower, option.AuraType) then
		return
	end

	requestAuraType(option.AuraType)
end

local function bindGuiVisibility()
	GuiController.onChanged(function(current: GuiController.GuiScreen)
		if current == "Aura" then
			local refs = uiRefs
			local data = PlayerDataController.get()
			if data ~= nil then
				applyPlayerData(data)
			end

			if refs ~= nil then
				local auraPower = if data ~= nil then data.Account.AuraPower else 1
				task.defer(function()
					RunService.Heartbeat:Wait()
					if uiRefs ~= nil and GuiController.getCurrent() == "Aura" then
						scrollPowerListToAuraPower(uiRefs, auraPower)
					end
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

				onAuraOptionActivated(option, data.Account.AuraPower)
			end)
		end
	end

	refs.PowerUpButton.Button.Activated:Connect(function()
		local data = PlayerDataController.get()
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
		bindInteractions(refs)
		bindGuiVisibility()
		ensurePlayerDataBinding()
	end)
end

return AuraGuiUIController
