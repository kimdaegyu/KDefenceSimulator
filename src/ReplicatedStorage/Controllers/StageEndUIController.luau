--!strict
--[[
	StageEndUIController (Client)
	역할: StarterGui StageEndGui 를 매치 결과에 맞게 구성하고 표시합니다.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
local AreaReward = require(Shared:WaitForChild("AreaReward"))
local AreaData = require(Data:WaitForChild("AreaData"))
local ElementDungeonProgress = require(Shared:WaitForChild("ElementDungeonProgress"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local AchievementData = require(Data:WaitForChild("AchievementData"))
local AreaDisplayTextUtil = require(Shared:WaitForChild("Util"):WaitForChild("AreaDisplayTextUtil"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local TitleRules = require(Shared:WaitForChild("TitleRules"))
local ResultRewardCells = require(Controllers:WaitForChild("ResultRewardCells"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local ItemIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("ItemIconUtil"))
local UnitIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("UnitIconUtil"))
local MintTextStyle = require(Shared:WaitForChild("Util"):WaitForChild("MintTextStyle"))
local TextLabelUtil = require(Shared:WaitForChild("Util"):WaitForChild("TextLabelUtil"))

local SCREEN_GUI_NAME = "StageEndGui"
local MAIN_PANEL_NAME = "MainPanel"
local UI_FOLDER_NAME = "ui"
local REWARD_TEMPLATE_NAME = "RewardTemplate"
local MATCH_STATE_NAME = "MatchState"
local STAGE_CLEAR_REWARD_ATTRIBUTE = "StageClearDailyRewardId"
local STAGE_CLEAR_AREA_REWARD_ATTRIBUTE = "StageClearAreaRewardIds"
local STAGE_CLEAR_FIRST_REWARD_ATTRIBUTE = "StageClearFirstRewardIds"
local STAGE_CLEAR_LOBBY_ONLY_ATTRIBUTE = "StageClearLobbyOnly"
local STAGE_CLEAR_GOLD_ATTRIBUTE = "StageClearRewardGold"
local STAGE_CLEAR_PASS_XP_ATTRIBUTE = "StageClearPassXP"
local STAGE_CLEAR_ORB_GAIN_ATTRIBUTE = "StageClearRewardOrb"
local STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE = "StageClearOrbShortage"
local ITEM_ID_PASS_XP = ResultRewardCells.PassXpItemId
local MATCH_EARNED_STARS_ATTRIBUTE = "MatchEarnedStars"
local STAR_COUNT = AreaStageStars.StarCount
local ITEM_ID_STAR_EARNED = 10011
local ITEM_ID_STAR_UNEARNED = 10012

local PERSONAL_RESTART_FOLDER_NAME = "PersonalMatchRemotes"
local PERSONAL_RESTART_REMOTE_NAME = "RequestRestart"
local TELEPORT_REMOTE_FOLDER_NAME = "AreaTeleportRemotes"
local TELEPORT_REQUEST_REMOTE_NAME = "RequestTeleport"
local LOBBY_TELEPORT_REMOTE_FOLDER_NAME = "LobbyTeleportRemotes"
local LOBBY_TELEPORT_REQUEST_REMOTE_NAME = "RequestReturnToLobby"

local DEFEAT_TITLE_COLOR = ColorConstants.HealthBar.FillRed
local COLOR_PURPLE = Color3.fromRGB(118, 91, 159)
local COLOR_MINT = Color3.fromRGB(98, 234, 212)
local COLOR_INK = Color3.fromRGB(33, 28, 48)
local COLOR_RAISED = Color3.fromRGB(48, 38, 63)
local COLOR_TEXT = Color3.fromRGB(245, 247, 251)
local RESULT_DISPLAY_ORDER = 30
local REWARD_CELL_WIDTH = ResultRewardCells.CellWidth
local REWARD_CELL_HEIGHT = ResultRewardCells.CellHeight
local REWARD_CELL_PADDING = 8
local REWARD_COLUMNS = 5
local REWARD_FRAME_PADDING = 10
local PANEL_PADDING = 16
-- 한 줄 5칸과 보상 영역·패널 여백이 들어가도록 결과 창 너비를 잡습니다.
local REWARD_ROW_WIDTH = REWARD_CELL_WIDTH * REWARD_COLUMNS + REWARD_CELL_PADDING * (REWARD_COLUMNS - 1)
local PANEL_DESIGN_WIDTH = REWARD_ROW_WIDTH + REWARD_FRAME_PADDING * 2 + PANEL_PADDING * 2 + 12
local REWARD_SCROLL_HEIGHT = REWARD_CELL_HEIGHT + 4
local COLOR_WARNING = Color3.fromRGB(255, 200, 96)
local COLOR_GUIDE = Color3.fromRGB(46, 36, 72)
local COLOR_GUIDE_HINT = Color3.fromRGB(176, 166, 198)
local ORB_SHORTAGE_LABEL_HEIGHT = 40
local ELEMENT_GUIDE_HEIGHT = 264
local ELEMENT_GUIDE_ICON_IDS = { 10032, 10033, 10034, 10035, 10036 }

type StageEndUIRefs = {
	ScreenGui: ScreenGui,
	MainPanel: Frame,
	TitleLabel: TextLabel,
	InfoLabel: TextLabel,
	ClearRewardFrame: Frame,
	OrbShortageLabel: TextLabel,
	RewardScroll: ScrollingFrame,
	RewardFrame: Frame,
	TitleRewardFrame: Frame,
	TitleRewardScroll: ScrollingFrame,
	ButtonFrame: Frame,
	ButtonTemplate: TextButton,
	ElementGuideFrame: Frame,
	ElementGuideTitle: TextLabel,
	ElementGuideBody: TextLabel,
	ElementGuideHint: TextLabel,
	StarFrame: Frame?,
	StarIcons: { ImageLabel },
	PanelScale: UIScale,
}

local StageEndUIController = {}

local uiRefs: StageEndUIRefs? = nil
local isInitialized = false
local shownVictory: boolean? = nil
local rewardRefreshBound = false
local guideDataBound = false
local layoutBound = false
local buttonConnections: { RBXScriptConnection } = {}
local rewardCells: { Frame } = {}
local titleRewardCells: { Frame } = {}
local titleRewardRows = 0
local isTeleportingToGame = false
local isReturningToLobby = false
local lobbyTravelVersion = 0
local gameTeleportRemote: RemoteEvent? = nil
local personalRestartRemote: RemoteEvent? = nil
local personalRestartPending = false
local lobbyTeleportRemote: RemoteEvent? = nil

local function disconnectButtonConnections()
	for _, connection in buttonConnections do
		connection:Disconnect()
	end
	table.clear(buttonConnections)
end

local function asTextLabel(instance: Instance?, contextName: string): TextLabel?
	if instance == nil or not instance:IsA("TextLabel") then
		warn(`[StageEndUIController] {contextName} TextLabel 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function asTextButton(instance: Instance?, contextName: string): TextButton?
	if instance == nil or not instance:IsA("TextButton") then
		warn(`[StageEndUIController] {contextName} TextButton 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function asFrame(instance: Instance?, contextName: string): Frame?
	if instance == nil or not instance:IsA("Frame") then
		warn(`[StageEndUIController] {contextName} Frame 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function applyItemIcon(icon: ImageLabel, itemId: number, contextName: string)
	local applied = ItemIconUtil.apply(icon, itemId)
	if not applied then
		warn(`[StageEndUIController] {contextName} 아이템 아이콘({itemId}) 적용에 실패했습니다.`)
	end
	icon.ImageTransparency = if applied then 0 else 1
end

local function resolveStarIcons(starFrame: Frame): { ImageLabel }?
	local stars: { ImageLabel } = {}
	for starIndex = 1, STAR_COUNT do
		local star = starFrame:FindFirstChild(`Star{starIndex}`)
		if star == nil or not star:IsA("ImageLabel") then
			warn(`[StageEndUIController] StarFrame.Star{starIndex} ImageLabel 을 찾지 못했습니다.`)
			return nil
		end

		table.insert(stars, star)
	end

	return stars
end

local function parseEarnedStarsAttribute(value: unknown): { [number]: boolean }
	local earned: { [number]: boolean } = {}
	if typeof(value) ~= "string" or value == "" then
		return earned
	end

	for token in string.gmatch(value, "[^,]+") do
		local starIndex = tonumber(token)
		if starIndex ~= nil and starIndex >= 1 and starIndex <= STAR_COUNT then
			earned[math.floor(starIndex)] = true
		end
	end

	return earned
end

local function modeLocalizationKey(areaType: string): string?
	if areaType == Enums.AreaType.Normal then
		return LocalizationKeys.UI.Result.ModeNormal
	end
	if areaType == Enums.AreaType.Night then
		return LocalizationKeys.UI.Result.ModeNight
	end
	if areaType == Enums.AreaType.Event then
		return LocalizationKeys.UI.Result.ModeEvent
	end
	return nil
end

local function applyCorner(parent: Instance, radius: number)
	local corner = parent:FindFirstChildOfClass("UICorner")
	if corner == nil then
		corner = Instance.new("UICorner")
		corner.Parent = parent
	end
	corner.CornerRadius = UDim.new(0, radius)
end

local function applyStroke(parent: Instance, color: Color3, thickness: number)
	local stroke = parent:FindFirstChildOfClass("UIStroke")
	if stroke == nil then
		stroke = Instance.new("UIStroke")
		stroke.Parent = parent
	end
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Transparency = 0
end

local function styleText(label: TextLabel, textSize: number, color: Color3)
	label.AutoLocalize = false
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = color
	label.TextScaled = false
	label.TextSize = textSize
	label.TextWrapped = true
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
end

local function ensureTextLabel(parent: Instance, name: string, layoutOrder: number): TextLabel
	local existing = parent:FindFirstChild(name)
	if existing ~= nil and existing:IsA("TextLabel") then
		existing.LayoutOrder = layoutOrder
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end

	local label = TextLabelUtil.create()
	label.Name = name
	label.LayoutOrder = layoutOrder
	label.Size = UDim2.new(1, 0, 0, 28)
	label.Parent = parent
	return label
end

local function resolveRewardTemplate(template: Frame): boolean
	local count = template:FindFirstChild("Count")
	local icon = template:FindFirstChild("Icon")
	if count == nil or not count:IsA("TextLabel") then
		warn("[StageEndUIController] RewardTemplate.Count TextLabel 을 찾지 못했습니다.")
		return false
	end
	if icon == nil or not icon:IsA("ImageLabel") then
		warn("[StageEndUIController] RewardTemplate.Icon ImageLabel 을 찾지 못했습니다.")
		return false
	end

	return true
end

local function waitForRewardTemplate(): Frame?
	local uiFolder = Shared:WaitForChild(UI_FOLDER_NAME, 30)
	if uiFolder == nil then
		warn(`[StageEndUIController] Shared.{UI_FOLDER_NAME} 를 찾지 못했습니다.`)
		return nil
	end

	local template = uiFolder:WaitForChild(REWARD_TEMPLATE_NAME, 30)
	if template == nil or not template:IsA("Frame") then
		warn(`[StageEndUIController] Shared.{UI_FOLDER_NAME}.{REWARD_TEMPLATE_NAME} Frame 을 찾지 못했습니다.`)
		return nil
	end

	if not resolveRewardTemplate(template) then
		return nil
	end

	template.Visible = false
	return template
end

local rewardTemplate: Frame? = nil

local function richHighlight(body: string, highlight: string): string
	if highlight == "" then
		return body
	end
	local startIndex, endIndex = string.find(body, highlight, 1, true)
	if startIndex == nil or endIndex == nil then
		return body
	end
	local highlighted = string.sub(body, startIndex, endIndex)
	return string.sub(body, 1, startIndex - 1)
		.. `<font color="#62EAD4">{highlighted}</font>`
		.. string.sub(body, endIndex + 1)
end

local function ensureGuideLabel(parent: Instance, name: string, layoutOrder: number, height: number, textSize: number, color: Color3): TextLabel
	local label = ensureTextLabel(parent, name, layoutOrder)
	styleText(label, textSize, color)
	label.Size = UDim2.new(1, 0, 0, height)
	label.RichText = true
	return label
end

-- 실패 화면에서만 쓰는 속성 던전 안내. 결과창을 다시 열어도 같은 프레임을 재사용합니다.
local function ensureElementGuide(mainPanel: Frame): (Frame, TextLabel, TextLabel, TextLabel)
	local existing = mainPanel:FindFirstChild("ElementGuideFrame")
	local guide: Frame
	if existing ~= nil and existing:IsA("Frame") then
		guide = existing
	else
		if existing ~= nil then
			existing:Destroy()
		end
		guide = Instance.new("Frame")
		guide.Name = "ElementGuideFrame"
		guide.Parent = mainPanel
	end

	guide.LayoutOrder = 4
	guide.AnchorPoint = Vector2.zero
	guide.BackgroundColor3 = COLOR_GUIDE
	guide.BackgroundTransparency = 0
	guide.BorderSizePixel = 0
	guide.Size = UDim2.new(1, 0, 0, ELEMENT_GUIDE_HEIGHT)
	guide.Visible = false
	guide.Active = false
	applyCorner(guide, 16)
	applyStroke(guide, COLOR_MINT, 1.5)

	local padding = guide:FindFirstChild("ResultPadding")
	if padding == nil then
		padding = Instance.new("UIPadding")
		padding.Name = "ResultPadding"
		padding.Parent = guide
	end
	if padding:IsA("UIPadding") then
		padding.PaddingTop = UDim.new(0, 16)
		padding.PaddingBottom = UDim.new(0, 16)
		padding.PaddingLeft = UDim.new(0, 16)
		padding.PaddingRight = UDim.new(0, 16)
	end

	local list = guide:FindFirstChild("ResultLayout")
	if list == nil or not list:IsA("UIListLayout") then
		if list ~= nil then
			list:Destroy()
		end
		list = Instance.new("UIListLayout")
		list.Name = "ResultLayout"
		list.Parent = guide
	end
	if list:IsA("UIListLayout") then
		list.FillDirection = Enum.FillDirection.Vertical
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.VerticalAlignment = Enum.VerticalAlignment.Top
		list.SortOrder = Enum.SortOrder.LayoutOrder
		list.Padding = UDim.new(0, 8)
	end

	local title = ensureGuideLabel(guide, "ElementGuideTitle", 1, 30, 22, COLOR_TEXT)
	local body = ensureGuideLabel(guide, "ElementGuideBody", 3, 58, 18, COLOR_TEXT)
	local hint = ensureGuideLabel(guide, "ElementGuideHint", 4, 40, 14, COLOR_GUIDE_HINT)
	hint.Font = Enum.Font.Gotham

	local iconRowInstance = guide:FindFirstChild("ElementGuideIcons")
	local iconRow: Frame
	if iconRowInstance ~= nil and iconRowInstance:IsA("Frame") then
		iconRow = iconRowInstance
	else
		if iconRowInstance ~= nil then
			iconRowInstance:Destroy()
		end
		iconRow = Instance.new("Frame")
		iconRow.Name = "ElementGuideIcons"
		iconRow.Parent = guide
	end
	iconRow.LayoutOrder = 2
	iconRow.BackgroundTransparency = 1
	iconRow.BorderSizePixel = 0
	iconRow.Size = UDim2.new(1, 0, 0, 80)
	iconRow.Active = false
	local iconLayout = iconRow:FindFirstChild("ResultLayout")
	if iconLayout == nil or not iconLayout:IsA("UIListLayout") then
		if iconLayout ~= nil then
			iconLayout:Destroy()
		end
		iconLayout = Instance.new("UIListLayout")
		iconLayout.Name = "ResultLayout"
		iconLayout.Parent = iconRow
	end
	if iconLayout:IsA("UIListLayout") then
		iconLayout.FillDirection = Enum.FillDirection.Horizontal
		iconLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		iconLayout.VerticalAlignment = Enum.VerticalAlignment.Center
		iconLayout.SortOrder = Enum.SortOrder.LayoutOrder
		iconLayout.Padding = UDim.new(0, 18)
	end

	for index, itemId in ELEMENT_GUIDE_ICON_IDS do
		local iconName = `ElementGuideIcon{index}`
		local iconInstance = iconRow:FindFirstChild(iconName)
		local icon: ImageLabel
		if iconInstance ~= nil and iconInstance:IsA("ImageLabel") then
			icon = iconInstance
		else
			if iconInstance ~= nil then
				iconInstance:Destroy()
			end
			icon = Instance.new("ImageLabel")
			icon.Name = iconName
			icon.Parent = iconRow
		end
		icon.LayoutOrder = index
		icon.BackgroundTransparency = 1
		icon.BorderSizePixel = 0
		icon.AnchorPoint = Vector2.new(0.5, 0.5)
		icon.Size = UDim2.fromOffset(72, 72)
		icon.ScaleType = Enum.ScaleType.Fit
		icon.Active = false
		icon.ZIndex = 3
		applyItemIcon(icon, itemId, iconName)
	end

	return guide, title, body, hint
end

local function resolveStageEndUI(root: Instance): StageEndUIRefs?
	if not root:IsA("ScreenGui") then
		warn("[StageEndUIController] StageEndGui ScreenGui 형식이 올바르지 않습니다.")
		return nil
	end

	local mainPanel = asFrame(root:FindFirstChild(MAIN_PANEL_NAME), MAIN_PANEL_NAME)
	if mainPanel == nil then
		return nil
	end

	local titleLabel = asTextLabel(mainPanel:FindFirstChild("TitleLabel"), "TitleLabel")
	local clearRewardFrame = asFrame(mainPanel:FindFirstChild("ClearRewardFrame"), "ClearRewardFrame")
	local buttonFrame = asFrame(mainPanel:FindFirstChild("ButtonFrame"), "ButtonFrame")
	if titleLabel == nil or clearRewardFrame == nil or buttonFrame == nil then
		return nil
	end

	local rewardFrame = asFrame(clearRewardFrame:FindFirstChild("RewardFrame", true), "ClearRewardFrame.RewardFrame")
	local buttonTemplate = asTextButton(buttonFrame:FindFirstChild("ButtonTemplate"), "ButtonTemplate")
	if rewardFrame == nil or buttonTemplate == nil then
		return nil
	end

	local starFrame = asFrame(mainPanel:FindFirstChild("StarFrame"), "StarFrame")
	local starIcons: { ImageLabel } = {}
	if starFrame ~= nil then
		local resolvedStars = resolveStarIcons(starFrame)
		if resolvedStars == nil then
			starFrame = nil
		else
			starIcons = resolvedStars
		end
	end

	root.DisplayOrder = RESULT_DISPLAY_ORDER
	root.ResetOnSpawn = false
	root.IgnoreGuiInset = true
	root.ScreenInsets = Enum.ScreenInsets.None
	root.ClipToDeviceSafeArea = false

	local letterbox = root:FindFirstChild("LetterboxBackdrop")
	if letterbox ~= nil and letterbox:IsA("GuiObject") then
		letterbox.Active = true
		letterbox.AnchorPoint = Vector2.zero
		letterbox.Position = UDim2.fromScale(0, 0)
		letterbox.Size = UDim2.fromScale(1, 1)
		letterbox.BackgroundColor3 = Color3.new(0, 0, 0)
		letterbox.BackgroundTransparency = 0.45
		letterbox.BorderSizePixel = 0
		letterbox.ZIndex = 1
	end

	mainPanel.AnchorPoint = Vector2.new(0.5, 0.5)
	mainPanel.Position = UDim2.fromScale(0.5, 0.5)
	mainPanel.AutomaticSize = Enum.AutomaticSize.Y
	mainPanel.Size = UDim2.fromOffset(PANEL_DESIGN_WIDTH, 0)
	mainPanel.BackgroundColor3 = COLOR_INK
	mainPanel.BackgroundTransparency = 0
	mainPanel.BorderSizePixel = 0
	mainPanel.Active = true
	mainPanel.ClipsDescendants = true
	mainPanel.ZIndex = 2
	applyCorner(mainPanel, 18)
	applyStroke(mainPanel, COLOR_PURPLE, 1.5)

	local panelPadding = mainPanel:FindFirstChild("ResultPadding")
	if panelPadding == nil then
		panelPadding = Instance.new("UIPadding")
		panelPadding.Name = "ResultPadding"
		panelPadding.Parent = mainPanel
	end
	if panelPadding:IsA("UIPadding") then
		panelPadding.PaddingTop = UDim.new(0, PANEL_PADDING)
		panelPadding.PaddingBottom = UDim.new(0, PANEL_PADDING)
		panelPadding.PaddingLeft = UDim.new(0, PANEL_PADDING)
		panelPadding.PaddingRight = UDim.new(0, PANEL_PADDING)
	end

	local panelLayout = mainPanel:FindFirstChild("ResultLayout")
	if panelLayout == nil then
		panelLayout = Instance.new("UIListLayout")
		panelLayout.Name = "ResultLayout"
		panelLayout.Parent = mainPanel
	end
	if panelLayout:IsA("UIListLayout") then
		panelLayout.FillDirection = Enum.FillDirection.Vertical
		panelLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		panelLayout.VerticalAlignment = Enum.VerticalAlignment.Top
		panelLayout.SortOrder = Enum.SortOrder.LayoutOrder
		panelLayout.Padding = UDim.new(0, 10)
	end

	local existingScale = mainPanel:FindFirstChild("ResultScale")
	local panelScale: UIScale
	if existingScale ~= nil and existingScale:IsA("UIScale") then
		panelScale = existingScale
	else
		if existingScale ~= nil then
			existingScale:Destroy()
		end
		panelScale = Instance.new("UIScale")
		panelScale.Name = "ResultScale"
		panelScale.Parent = mainPanel
	end

	titleLabel.LayoutOrder = 1
	titleLabel.AnchorPoint = Vector2.zero
	titleLabel.Size = UDim2.new(1, 0, 0, 52)
	titleLabel.BackgroundColor3 = COLOR_PURPLE
	titleLabel.BackgroundTransparency = 0
	titleLabel.TextColor3 = COLOR_TEXT
	titleLabel.Font = Enum.Font.GothamBlack
	titleLabel.TextScaled = false
	titleLabel.TextSize = 28
	titleLabel.TextWrapped = true
	titleLabel.AutoLocalize = false
	applyCorner(titleLabel, 14)

	local infoLabel = ensureTextLabel(mainPanel, "InfoLabel", 2)
	styleText(infoLabel, 15, COLOR_TEXT)
	infoLabel.TextScaled = true
	local infoTextSize = infoLabel:FindFirstChild("ResultTextSize")
	if infoTextSize == nil then
		infoTextSize = Instance.new("UITextSizeConstraint")
		infoTextSize.Name = "ResultTextSize"
		infoTextSize.Parent = infoLabel
	end
	if infoTextSize:IsA("UITextSizeConstraint") then
		infoTextSize.MaxTextSize = 15
		infoTextSize.MinTextSize = 11
	end
	infoLabel.Size = UDim2.new(1, 0, 0, 28)
	infoLabel.BackgroundColor3 = COLOR_RAISED
	infoLabel.BackgroundTransparency = 0.15
	applyCorner(infoLabel, 12)

	if starFrame ~= nil then
		starFrame.LayoutOrder = 3
		starFrame.AnchorPoint = Vector2.zero
		starFrame.BackgroundTransparency = 1
		starFrame.Size = UDim2.new(1, 0, 0, 56)
		local starLayout = starFrame:FindFirstChildOfClass("UIGridLayout")
		if starLayout == nil then
			starLayout = Instance.new("UIGridLayout")
			starLayout.Parent = starFrame
		end
		starLayout.FillDirection = Enum.FillDirection.Horizontal
		starLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		starLayout.VerticalAlignment = Enum.VerticalAlignment.Center
		starLayout.SortOrder = Enum.SortOrder.LayoutOrder
		starLayout.CellSize = UDim2.fromOffset(48, 48)
		starLayout.CellPadding = UDim2.fromOffset(8, 0)
		starLayout.FillDirectionMaxCells = 5
	end

	local existingStarCount = mainPanel:FindFirstChild("StarCountLabel")
	if existingStarCount ~= nil then
		existingStarCount:Destroy()
	end

	clearRewardFrame.LayoutOrder = 5
	clearRewardFrame.AnchorPoint = Vector2.zero
	clearRewardFrame.AutomaticSize = Enum.AutomaticSize.Y
	clearRewardFrame.Size = UDim2.new(1, 0, 0, 0)
	clearRewardFrame.BackgroundColor3 = COLOR_RAISED
	clearRewardFrame.BackgroundTransparency = 0.2
	clearRewardFrame.BorderSizePixel = 0
	applyCorner(clearRewardFrame, 14)
	local rewardPadding = clearRewardFrame:FindFirstChild("ResultPadding")
	if rewardPadding == nil then
		rewardPadding = Instance.new("UIPadding")
		rewardPadding.Name = "ResultPadding"
		rewardPadding.Parent = clearRewardFrame
	end
	if rewardPadding:IsA("UIPadding") then
		rewardPadding.PaddingTop = UDim.new(0, REWARD_FRAME_PADDING)
		rewardPadding.PaddingBottom = UDim.new(0, REWARD_FRAME_PADDING)
		rewardPadding.PaddingLeft = UDim.new(0, REWARD_FRAME_PADDING)
		rewardPadding.PaddingRight = UDim.new(0, REWARD_FRAME_PADDING)
	end
	local rewardLayout = clearRewardFrame:FindFirstChild("ResultLayout")
	if rewardLayout == nil then
		rewardLayout = Instance.new("UIListLayout")
		rewardLayout.Name = "ResultLayout"
		rewardLayout.Parent = clearRewardFrame
	end
	if rewardLayout:IsA("UIListLayout") then
		rewardLayout.FillDirection = Enum.FillDirection.Vertical
		rewardLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		rewardLayout.SortOrder = Enum.SortOrder.LayoutOrder
		rewardLayout.Padding = UDim.new(0, 8)
	end

	local existingHeading = clearRewardFrame:FindFirstChild("RewardHeading")
	if existingHeading ~= nil then
		existingHeading:Destroy()
	end

	local orbShortageLabel = ensureTextLabel(clearRewardFrame, "OrbShortageLabel", 1)
	styleText(orbShortageLabel, 15, COLOR_WARNING)
	orbShortageLabel.TextScaled = true
	orbShortageLabel.Size = UDim2.new(1, 0, 0, ORB_SHORTAGE_LABEL_HEIGHT)
	orbShortageLabel.Visible = false
	local orbShortageTextSize = orbShortageLabel:FindFirstChild("ResultTextSize")
	if orbShortageTextSize == nil then
		orbShortageTextSize = Instance.new("UITextSizeConstraint")
		orbShortageTextSize.Name = "ResultTextSize"
		orbShortageTextSize.Parent = orbShortageLabel
	end
	if orbShortageTextSize:IsA("UITextSizeConstraint") then
		orbShortageTextSize.MaxTextSize = 15
		orbShortageTextSize.MinTextSize = 11
	end
	applyStroke(orbShortageLabel, COLOR_INK, 1)

	local existingScroll = clearRewardFrame:FindFirstChild("RewardScroll")
	local rewardScroll: ScrollingFrame
	if existingScroll ~= nil and existingScroll:IsA("ScrollingFrame") then
		rewardScroll = existingScroll
	else
		if existingScroll ~= nil then
			existingScroll:Destroy()
		end
		rewardScroll = Instance.new("ScrollingFrame")
		rewardScroll.Name = "RewardScroll"
		rewardScroll.Parent = clearRewardFrame
	end
	rewardScroll.LayoutOrder = 2
	rewardScroll.BackgroundTransparency = 1
	rewardScroll.BorderSizePixel = 0
	rewardScroll.Size = UDim2.new(1, 0, 0, REWARD_SCROLL_HEIGHT)
	rewardScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	rewardScroll.CanvasSize = UDim2.fromOffset(0, 0)
	rewardScroll.ScrollBarThickness = 4
	rewardScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	rewardScroll.ElasticBehavior = Enum.ElasticBehavior.Never
	if rewardFrame.Parent ~= rewardScroll then
		rewardFrame.Parent = rewardScroll
	end
	rewardFrame.BackgroundTransparency = 1
	rewardFrame.Size = UDim2.new(1, 0, 0, 0)
	rewardFrame.AutomaticSize = Enum.AutomaticSize.Y
	rewardFrame.AnchorPoint = Vector2.zero
	rewardFrame.Position = UDim2.fromOffset(0, 0)
	local rewardAspect = rewardFrame:FindFirstChildOfClass("UIAspectRatioConstraint")
	if rewardAspect ~= nil then
		rewardAspect:Destroy()
	end
	local rewardGrid = rewardFrame:FindFirstChildOfClass("UIGridLayout")
	if rewardGrid == nil then
		rewardGrid = Instance.new("UIGridLayout")
		rewardGrid.Parent = rewardFrame
	end
	rewardGrid.FillDirection = Enum.FillDirection.Horizontal
	rewardGrid.HorizontalAlignment = Enum.HorizontalAlignment.Center
	rewardGrid.SortOrder = Enum.SortOrder.LayoutOrder
	rewardGrid.CellSize = UDim2.fromOffset(REWARD_CELL_WIDTH, REWARD_CELL_HEIGHT)
	rewardGrid.CellPadding = UDim2.fromOffset(REWARD_CELL_PADDING, REWARD_CELL_PADDING)
	rewardGrid.FillDirectionMaxCells = REWARD_COLUMNS
	if rewardGrid:GetAttribute("ResultSizeBound") ~= true then
		rewardGrid:SetAttribute("ResultSizeBound", true)
		rewardGrid:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
			rewardFrame.Size = UDim2.new(1, 0, 0, rewardGrid.AbsoluteContentSize.Y)
		end)
	end
	rewardFrame.Size = UDim2.new(1, 0, 0, rewardGrid.AbsoluteContentSize.Y)

	buttonFrame.LayoutOrder = 7
	buttonFrame.AnchorPoint = Vector2.zero
	buttonFrame.BackgroundTransparency = 1
	buttonFrame.Size = UDim2.new(1, 0, 0, 48)
	local buttonGrid = buttonFrame:FindFirstChildOfClass("UIGridLayout")
	if buttonGrid ~= nil then
		buttonGrid:Destroy()
	end
	local existingButtonLayout = buttonFrame:FindFirstChild("ResultButtonLayout")
	local buttonLayout: UIListLayout
	if existingButtonLayout ~= nil and existingButtonLayout:IsA("UIListLayout") then
		buttonLayout = existingButtonLayout
	else
		if existingButtonLayout ~= nil then
			existingButtonLayout:Destroy()
		end
		buttonLayout = Instance.new("UIListLayout")
		buttonLayout.Name = "ResultButtonLayout"
		buttonLayout.Parent = buttonFrame
	end
	buttonLayout.FillDirection = Enum.FillDirection.Horizontal
	buttonLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	buttonLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	buttonLayout.SortOrder = Enum.SortOrder.LayoutOrder
	buttonLayout.Padding = UDim.new(0, 8)

	buttonTemplate.Visible = false
	buttonTemplate.AutoLocalize = false
	buttonTemplate.Font = Enum.Font.GothamBold
	buttonTemplate.TextSize = 18
	buttonTemplate.TextScaled = false
	applyCorner(buttonTemplate, 12)

	local guideFrame, guideTitle, guideBody, guideHint = ensureElementGuide(mainPanel)

	local titleRewardInstance = mainPanel:FindFirstChild("TitleRewardFrame")
	if titleRewardInstance ~= nil and not titleRewardInstance:IsA("Frame") then
		titleRewardInstance:Destroy()
		titleRewardInstance = nil
	end
	local titleRewardFrame: Frame = if titleRewardInstance ~= nil and titleRewardInstance:IsA("Frame")
		then titleRewardInstance
		else Instance.new("Frame")
	if titleRewardFrame.Parent == nil then
		titleRewardFrame.Name = "TitleRewardFrame"
		titleRewardFrame.Parent = mainPanel
	end
	titleRewardFrame.LayoutOrder = 6
	titleRewardFrame.BackgroundColor3 = COLOR_RAISED
	titleRewardFrame.BackgroundTransparency = 0.2
	titleRewardFrame.BorderSizePixel = 0
	titleRewardFrame.AutomaticSize = Enum.AutomaticSize.Y
	titleRewardFrame.Size = UDim2.new(1, 0, 0, 0)
	titleRewardFrame.Visible = false
	applyCorner(titleRewardFrame, 14)
	local titlePadding = titleRewardFrame:FindFirstChild("ResultPadding")
	if titlePadding == nil then
		titlePadding = Instance.new("UIPadding")
		titlePadding.Name = "ResultPadding"
		titlePadding.Parent = titleRewardFrame
	end
	if titlePadding:IsA("UIPadding") then
		titlePadding.PaddingTop = UDim.new(0, REWARD_FRAME_PADDING)
		titlePadding.PaddingBottom = UDim.new(0, REWARD_FRAME_PADDING)
		titlePadding.PaddingLeft = UDim.new(0, REWARD_FRAME_PADDING)
		titlePadding.PaddingRight = UDim.new(0, REWARD_FRAME_PADDING)
	end
	local titleLayout = titleRewardFrame:FindFirstChild("ResultLayout")
	if titleLayout == nil or not titleLayout:IsA("UIListLayout") then
		if titleLayout ~= nil then
			titleLayout:Destroy()
		end
		titleLayout = Instance.new("UIListLayout")
		titleLayout.Name = "ResultLayout"
		titleLayout.Parent = titleRewardFrame
	end
	if titleLayout:IsA("UIListLayout") then
		titleLayout.FillDirection = Enum.FillDirection.Vertical
		titleLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		titleLayout.SortOrder = Enum.SortOrder.LayoutOrder
		titleLayout.Padding = UDim.new(0, 8)
	end
	local titleHeading = ensureTextLabel(titleRewardFrame, "TitleRewardHeading", 1)
	styleText(titleHeading, 16, COLOR_MINT)
	titleHeading.Size = UDim2.new(1, 0, 0, 24)
	local titleScrollInstance = titleRewardFrame:FindFirstChild("TitleRewardScroll")
	if titleScrollInstance ~= nil and not titleScrollInstance:IsA("ScrollingFrame") then
		titleScrollInstance:Destroy()
		titleScrollInstance = nil
	end
	local titleScroll: ScrollingFrame = if titleScrollInstance ~= nil and titleScrollInstance:IsA("ScrollingFrame")
		then titleScrollInstance
		else Instance.new("ScrollingFrame")
	if titleScroll.Parent == nil then
		titleScroll.Name = "TitleRewardScroll"
		titleScroll.Parent = titleRewardFrame
	end
	titleScroll.LayoutOrder = 2
	titleScroll.BackgroundTransparency = 1
	titleScroll.BorderSizePixel = 0
	titleScroll.Size = UDim2.new(1, 0, 0, REWARD_SCROLL_HEIGHT)
	titleScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	titleScroll.CanvasSize = UDim2.fromOffset(0, 0)
	titleScroll.ScrollBarThickness = 4
	titleScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	titleScroll.ElasticBehavior = Enum.ElasticBehavior.Never
	local titleContentInstance = titleScroll:FindFirstChild("TitleRewardContent")
	if titleContentInstance ~= nil and not titleContentInstance:IsA("Frame") then
		titleContentInstance:Destroy()
		titleContentInstance = nil
	end
	local titleContent: Frame = if titleContentInstance ~= nil and titleContentInstance:IsA("Frame")
		then titleContentInstance
		else Instance.new("Frame")
	if titleContent.Parent == nil then
		titleContent.Name = "TitleRewardContent"
		titleContent.Parent = titleScroll
	end
	titleContent.BackgroundTransparency = 1
	titleContent.Size = UDim2.new(1, 0, 0, 0)
	titleContent.AutomaticSize = Enum.AutomaticSize.Y
	local titleGrid = titleContent:FindFirstChildOfClass("UIGridLayout")
	if titleGrid == nil then
		titleGrid = Instance.new("UIGridLayout")
		titleGrid.Parent = titleContent
	end
	titleGrid.FillDirection = Enum.FillDirection.Horizontal
	titleGrid.HorizontalAlignment = Enum.HorizontalAlignment.Center
	titleGrid.SortOrder = Enum.SortOrder.LayoutOrder
	titleGrid.CellSize = UDim2.fromOffset(REWARD_CELL_WIDTH, REWARD_CELL_HEIGHT)
	titleGrid.CellPadding = UDim2.fromOffset(REWARD_CELL_PADDING, REWARD_CELL_PADDING)
	titleGrid.FillDirectionMaxCells = REWARD_COLUMNS

	return {
		ScreenGui = root,
		MainPanel = mainPanel,
		TitleLabel = titleLabel,
		InfoLabel = infoLabel,
		ClearRewardFrame = clearRewardFrame,
		OrbShortageLabel = orbShortageLabel,
		RewardScroll = rewardScroll,
		RewardFrame = rewardFrame,
		TitleRewardFrame = titleRewardFrame,
		TitleRewardScroll = titleScroll,
		ButtonFrame = buttonFrame,
		ButtonTemplate = buttonTemplate,
		ElementGuideFrame = guideFrame,
		ElementGuideTitle = guideTitle,
		ElementGuideBody = guideBody,
		ElementGuideHint = guideHint,
		StarFrame = starFrame,
		StarIcons = starIcons,
		PanelScale = panelScale,
	}
end

local function waitForStageEndUI(): StageEndUIRefs?
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end

	local playerGui = player:WaitForChild("PlayerGui")
	local screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	if screenGui == nil then
		warn("[StageEndUIController] StageEndGui 를 찾지 못했습니다.")
		return nil
	end

	return resolveStageEndUI(screenGui)
end

local function readSafeRect(viewport: Vector2): (Vector2, Vector2)
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	if playerGui ~= nil then
		local probe = playerGui:FindFirstChild("StageEndSafeProbe")
		if probe == nil or not probe:IsA("ScreenGui") then
			local created = Instance.new("ScreenGui")
			created.Name = "StageEndSafeProbe"
			created.ResetOnSpawn = false
			created.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
			created.ClipToDeviceSafeArea = true
			created.DisplayOrder = 0
			created.Enabled = true
			created.Parent = playerGui
			probe = created
		end
		if probe:IsA("ScreenGui") and probe.AbsoluteSize.X > 0 and probe.AbsoluteSize.Y > 0 then
			return probe.AbsolutePosition, probe.AbsoluteSize
		end
	end

	local inset = GuiService:GetGuiInset()
	return inset, Vector2.new(math.max(0, viewport.X - inset.X), math.max(0, viewport.Y - inset.Y))
end

local function layoutResult(refs: StageEndUIRefs)
	local gui = refs.ScreenGui
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.ClipToDeviceSafeArea = false

	local viewport = Vector2.new(1280, 720)
	local camera = Workspace.CurrentCamera
	if camera ~= nil and camera.ViewportSize.X > 0 and camera.ViewportSize.Y > 0 then
		viewport = camera.ViewportSize
	end

	local letterbox = gui:FindFirstChild("LetterboxBackdrop")
	if letterbox ~= nil and letterbox:IsA("GuiObject") then
		letterbox.AnchorPoint = Vector2.zero
		letterbox.Position = UDim2.fromScale(0, 0)
		letterbox.Size = UDim2.fromScale(1, 1)
	end

	local safePosition, safeSize = readSafeRect(viewport)
	if safeSize.X <= 0 or safeSize.Y <= 0 then
		safePosition = Vector2.zero
		safeSize = viewport
	end
	local origin = gui.AbsolutePosition
	refs.MainPanel.AnchorPoint = Vector2.new(0.5, 0.5)
	refs.MainPanel.Position = UDim2.fromOffset(
		safePosition.X - origin.X + safeSize.X * 0.5,
		safePosition.Y - origin.Y + safeSize.Y * 0.5
	)
	local chromeHeight = if shownVictory == false then 180 else 286
	if shownVictory == false and refs.ElementGuideFrame.Visible then
		chromeHeight += ELEMENT_GUIDE_HEIGHT + 10
	end
	if shownVictory ~= false and refs.OrbShortageLabel.Visible then
		chromeHeight += ORB_SHORTAGE_LABEL_HEIGHT + 8
	end
	if shownVictory ~= false and titleRewardRows > 0 then
		local visibleRows = math.min(2, titleRewardRows)
		chromeHeight += 36 + visibleRows * (REWARD_CELL_HEIGHT + REWARD_CELL_PADDING)
	end
	local widthScale = safeSize.X / (PANEL_DESIGN_WIDTH + 24)
	local heightScale = safeSize.Y / (chromeHeight + REWARD_SCROLL_HEIGHT + 24)
	local scale = math.clamp(math.min(widthScale, heightScale), 0.62, 1.15)
	refs.PanelScale.Scale = scale
	if shownVictory ~= false then
		local fitsOneRow = #rewardCells <= REWARD_COLUMNS
		refs.RewardScroll.Size = UDim2.new(1, 0, 0, REWARD_SCROLL_HEIGHT)
		refs.RewardScroll.ScrollingEnabled = not fitsOneRow
		refs.RewardScroll.ScrollBarThickness = if fitsOneRow then 0 else 4
		if fitsOneRow then
			refs.RewardScroll.CanvasPosition = Vector2.zero
		end
	end

	local buttons = {}
	for _, child in refs.ButtonFrame:GetChildren() do
		if child:IsA("TextButton") and child.Visible and string.sub(child.Name, 1, 7) == "Result_" then
			table.insert(buttons, child)
		end
	end
	local buttonCount = #buttons
	if buttonCount > 0 then
		local totalGap = 8 * (buttonCount - 1)
		local baseGap = math.floor(totalGap / buttonCount)
		local remainder = totalGap - (baseGap * buttonCount)
		for index, button in buttons do
			local subtract = baseGap + (if index <= remainder then 1 else 0)
			button.Size = UDim2.new(1 / buttonCount, -subtract, 1, 0)
		end
	end
end

local function getMatchState(): Folder?
	local existing = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	return nil
end

local function readMatchAreaStage(): (number?, number?)
	local matchState = getMatchState()
	if matchState == nil then
		return nil, nil
	end

	local areaId = matchState:GetAttribute("AreaId")
	local stage = matchState:GetAttribute("Stage")
	if typeof(areaId) ~= "number" or areaId <= 0 then
		return nil, nil
	end
	if typeof(stage) ~= "number" or stage <= 0 then
		return areaId, 1
	end

	return areaId, stage
end

local function applyInfoLabel(player: Player)
	local refs = uiRefs
	if refs == nil then
		return
	end

	local areaId, stage = readMatchAreaStage()
	if areaId == nil or stage == nil then
		refs.InfoLabel.Text = ""
		return
	end

	local parts = { AreaDisplayTextUtil.getLocalizedAreaName(areaId, player) }
	local area = AreaData.getArea(areaId)
	if area ~= nil then
		local modeKey = modeLocalizationKey(area.AreaType)
		if modeKey ~= nil then
			table.insert(parts, Localization.getTextAsync(modeKey, player))
		end
	end
	table.insert(parts, AreaDisplayTextUtil.getStageDisplayName(stage, player))
	refs.InfoLabel.Text = table.concat(parts, " · ")
end

local function clearRewardDisplay()
	for _, cell in rewardCells do
		cell:Destroy()
	end
	table.clear(rewardCells)
end

local function mountRewardCell(
	name: string,
	layoutOrder: number,
	caption: string,
	fill: (ImageLabel, TextLabel, UIStroke?) -> (),
	parent: Frame?,
	bucket: { Frame }?
)
	local refs = uiRefs
	local template = rewardTemplate
	if refs == nil or template == nil then
		return
	end

	-- 로비 소탕 결과도 ResultRewardCells 를 씁니다. 여기의 확인 버튼만 로비로 이동합니다.
	local cell = ResultRewardCells.mount(parent or refs.RewardFrame, template, name, layoutOrder, caption, fill)
	if cell == nil then
		return
	end
	table.insert(bucket or rewardCells, cell)
end

local function populateItemReward(name: string, itemId: number, amount: number, layoutOrder: number, caption: string)
	mountRewardCell(name, layoutOrder, caption, function(icon, count, _stroke: UIStroke?)
		count.Visible = true
		count.Text = `x{amount}`
		applyItemIcon(icon, itemId, name)
	end)
end

local function populateGoldReward(amount: number, layoutOrder: number, caption: string)
	populateItemReward(`StageClearReward_Gold_{layoutOrder}`, Constants.ItemId.Gold, amount, layoutOrder, caption)
end

local function populateClearReward(rewardId: number, layoutOrder: number, caption: string)
	mountRewardCell(`StageClearReward_{rewardId}_{layoutOrder}`, layoutOrder, caption, function(icon, count, stroke)
		DailyReward.applySlot(icon, count, rewardId, false, stroke, if stroke ~= nil then stroke.Color else nil)
	end)
end

local function applyClearRewardFrame(isVictory: boolean, player: Player)
	local refs = uiRefs
	if refs == nil then
		return
	end

	local clearRewardFrame = refs.ClearRewardFrame
	-- 지급 완료 문구는 두지 않습니다. 골드·일일·지역 보상 속성은 지급 결과이고,
	-- 서버가 모든 지급을 마쳤다는 별도 신호는 없습니다.
	clearRewardDisplay()

	if not isVictory then
		clearRewardFrame.Visible = false
		return
	end

	clearRewardFrame.Visible = true
	clearRewardFrame.BackgroundTransparency = 0.2

	local rewardIdValue = player:GetAttribute(STAGE_CLEAR_REWARD_ATTRIBUTE)
	local layoutOrder = 1
	local function rewardCaption(source: string): string
		local key = if source == "ClearGold"
			then LocalizationKeys.UI.Result.ClearGold
			elseif source == "ClearOrb" then LocalizationKeys.UI.Result.ClearOrb
			elseif source == "PassXp" then LocalizationKeys.UI.Result.PassXp
			elseif source == "DailyReward" then LocalizationKeys.UI.Result.DailyReward
			elseif source == "StarReward" then LocalizationKeys.UI.Result.StarReward
			elseif source == "ClearReward" then LocalizationKeys.UI.Result.ClearReward
			else LocalizationKeys.UI.Result.Reward
		return Localization.getTextAsync(key, player)
	end
	local goldAmount = player:GetAttribute(STAGE_CLEAR_GOLD_ATTRIBUTE)
	if typeof(goldAmount) == "number" and goldAmount > 0 then
		populateGoldReward(math.floor(goldAmount), layoutOrder, rewardCaption("ClearGold"))
		layoutOrder += 1
	end
	local orbGained = player:GetAttribute(STAGE_CLEAR_ORB_GAIN_ATTRIBUTE)
	if typeof(orbGained) == "number" and orbGained > 0 then
		populateItemReward(
			`StageClearReward_Orb_{layoutOrder}`,
			Constants.ItemId.Orb,
			math.floor(orbGained),
			layoutOrder,
			rewardCaption("ClearOrb")
		)
		layoutOrder += 1
	end
	local passXp = player:GetAttribute(STAGE_CLEAR_PASS_XP_ATTRIBUTE)
	if typeof(passXp) == "number" and passXp > 0 then
		populateItemReward(
			`StageClearReward_PassXp_{layoutOrder}`,
			ITEM_ID_PASS_XP,
			math.floor(passXp),
			layoutOrder,
			rewardCaption("PassXp")
		)
		layoutOrder += 1
	end

	if typeof(rewardIdValue) == "number" and rewardIdValue > 0 then
		populateClearReward(math.floor(rewardIdValue), layoutOrder, rewardCaption("DailyReward"))
		layoutOrder += 1
	end

	for _, rewardId in AreaReward.parseGrantedRewardIdsAttribute(
		player:GetAttribute(STAGE_CLEAR_FIRST_REWARD_ATTRIBUTE)
	) do
		populateClearReward(rewardId, layoutOrder, rewardCaption("ClearReward"))
		layoutOrder += 1
	end

	for _, rewardId in AreaReward.parseGrantedRewardIdsAttribute(
		player:GetAttribute(STAGE_CLEAR_AREA_REWARD_ATTRIBUTE)
	) do
		populateClearReward(rewardId, layoutOrder, rewardCaption("StarReward"))
		layoutOrder += 1
	end

	local requiredOrb = player:GetAttribute(STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE)
	local orbShortage = typeof(requiredOrb) == "number" and requiredOrb > 0
	refs.OrbShortageLabel.Visible = orbShortage
	if orbShortage then
		refs.OrbShortageLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Result.OrbShortage, player, {
			count = tostring(math.floor(requiredOrb :: number)),
		})
	end
	refs.RewardScroll.Visible = not orbShortage or #rewardCells > 0
	layoutResult(refs)
end

local function clearTitleRewardDisplay()
	for _, cell in titleRewardCells do
		cell:Destroy()
	end
	table.clear(titleRewardCells)
	titleRewardRows = 0
end

local function applyTitleRewardIcon(icon: ImageLabel, kind: string, entryId: number, contextName: string)
	local applied = if kind == "Item" then ItemIconUtil.apply(icon, entryId) else UnitIconUtil.apply(icon, entryId)
	if not applied then
		warn(`[StageEndUIController] {contextName} 보상 아이콘({kind} {entryId}) 적용에 실패했습니다.`)
	end
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ImageTransparency = if applied then 0 else 1
end

local function applyTitleRewardFrame(isVictory: boolean, player: Player)
	local refs = uiRefs
	if refs == nil then
		return
	end
	clearTitleRewardDisplay()
	local titleFrame = refs.TitleRewardFrame
	local function finish(visible: boolean)
		titleFrame.Visible = visible
		layoutResult(refs)
	end
	if not isVictory then
		finish(false)
		return
	end

	local lines = TitleRules.parseGrants(player:GetAttribute(TitleRules.RESULT_ATTRIBUTE))
	if #lines == 0 then
		finish(false)
		return
	end

	local content = refs.TitleRewardScroll:FindFirstChild("TitleRewardContent")
	if content == nil or not content:IsA("Frame") then
		finish(false)
		return
	end
	local heading = titleFrame:FindFirstChild("TitleRewardHeading")
	if heading ~= nil and heading:IsA("TextLabel") then
		heading.Text = Localization.getTextAsync(LocalizationKeys.UI.Result.TitleReward, player)
	end

	for index, grantLine in lines do
		local caption = AchievementData.getDisplayTitle(grantLine.TitleId, player)
		mountRewardCell(`TitleReward_{grantLine.TitleId}_{index}`, index, caption, function(icon, count, _stroke)
			count.Visible = true
			count.Text = `x{grantLine.Amount}`
			applyTitleRewardIcon(icon, grantLine.Kind, grantLine.Id, "TitleReward")
		end, content, titleRewardCells)
	end

	titleRewardRows = math.max(1, math.ceil(#titleRewardCells / REWARD_COLUMNS))
	local visibleRows = math.min(2, titleRewardRows)
	refs.TitleRewardScroll.Size = UDim2.new(1, 0, 0, visibleRows * (REWARD_CELL_HEIGHT + REWARD_CELL_PADDING))
	refs.TitleRewardScroll.ScrollingEnabled = titleRewardRows > 2
	refs.TitleRewardScroll.ScrollBarThickness = if titleRewardRows > 2 then 4 else 0
	finish(#titleRewardCells > 0)
end

local function applyStarFrame(isVictory: boolean, player: Player)
	local refs = uiRefs
	if refs == nil then
		return
	end

	local starFrame = refs.StarFrame
	local earnedThisMatch = parseEarnedStarsAttribute(player:GetAttribute(MATCH_EARNED_STARS_ATTRIBUTE))
	if not isVictory or starFrame == nil then
		if starFrame ~= nil then
			starFrame.Visible = false
		end
		return
	end

	starFrame.Visible = true
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	local areaId = if matchState ~= nil then matchState:GetAttribute("AreaId") else nil
	local area = if typeof(areaId) == "number" then AreaData.getArea(areaId) else nil
	local singleStarClear = area ~= nil
		and (area.AreaType == Enums.AreaType.Element or area.AreaType == Enums.AreaType.Raid)

	for starIndex, icon in refs.StarIcons do
		if singleStarClear and starIndex ~= 1 then
			icon.Visible = false
			continue
		end
		icon.Visible = true
		local earned = if singleStarClear then earnedThisMatch[1] == true else earnedThisMatch[starIndex] == true
		applyItemIcon(
			icon,
			if earned then ITEM_ID_STAR_EARNED else ITEM_ID_STAR_UNEARNED,
			`Star{starIndex}`
		)
	end
end

local function clearResultButtons(refs: StageEndUIRefs)
	disconnectButtonConnections()

	for _, child in refs.ButtonFrame:GetChildren() do
		if child:IsA("TextButton") and child ~= refs.ButtonTemplate and string.sub(child.Name, 1, 7) == "Result_" then
			child:Destroy()
		end
	end
end

local function applyButtonText(button: TextButton, text: string)
	button.AutoLocalize = false
	button.Text = text
	button.TextTransparency = 0

	local namedLabel = button:FindFirstChild("Label") or button:FindFirstChild("Text")
	if namedLabel ~= nil and namedLabel:IsA("TextLabel") then
		namedLabel.AutoLocalize = false
		namedLabel.Text = text
		namedLabel.TextTransparency = 0
		return
	end

	for _, descendant in button:GetDescendants() do
		if descendant:IsA("TextLabel") then
			descendant.AutoLocalize = false
			descendant.Text = text
			descendant.TextTransparency = 0
		end
	end
end

local function createResultButton(
	refs: StageEndUIRefs,
	nameSuffix: string,
	text: string,
	backgroundColor: Color3,
	layoutOrder: number,
	onActivated: () -> (),
	enabled: boolean
)
	local button = refs.ButtonTemplate:Clone()
	button.Name = `Result_{nameSuffix}`
	button.Visible = true
	button.LayoutOrder = layoutOrder
	applyButtonText(button, text)
	button.BackgroundColor3 = backgroundColor
	button.TextColor3 = if backgroundColor == COLOR_MINT then COLOR_INK else COLOR_TEXT
	local onMint = enabled and backgroundColor == COLOR_MINT
	local textTargets: { TextLabel | TextButton } = { button }
	local namedLabel = button:FindFirstChild("Label") or button:FindFirstChild("Text")
	if namedLabel ~= nil and namedLabel:IsA("TextLabel") then
		table.insert(textTargets, namedLabel)
	else
		for _, descendant in button:GetDescendants() do
			if descendant:IsA("TextLabel") then
				table.insert(textTargets, descendant)
			end
		end
	end
	for _, target in textTargets do
		if onMint then
			MintTextStyle.apply(target)
		else
			if target ~= button and backgroundColor ~= COLOR_MINT then
				target.TextColor3 = COLOR_TEXT
			end
			MintTextStyle.showOnDark(target)
		end
	end
	button.AutoButtonColor = enabled
	button.Active = enabled
	button.Selectable = enabled
	button.TextTransparency = if enabled then 0 else 0.45
	button.BackgroundTransparency = if enabled then 0 else 0.45
	button.Font = Enum.Font.GothamBold
	button.TextScaled = true
	local textSize = button:FindFirstChild("ResultTextSize")
	if textSize == nil then
		textSize = Instance.new("UITextSizeConstraint")
		textSize.Name = "ResultTextSize"
		textSize.Parent = button
	end
	if textSize:IsA("UITextSizeConstraint") then
		textSize.MaxTextSize = 18
		textSize.MinTextSize = 12
	end
	applyCorner(button, 12)
	local stroke = button:FindFirstChildOfClass("UIStroke")
	if stroke ~= nil then
		stroke.Color = if backgroundColor == COLOR_MINT then COLOR_TEXT else Color3.fromRGB(143, 116, 184)
		stroke.Thickness = 1.5
		stroke.Transparency = 0
	end
	for _, descendant in button:GetDescendants() do
		if descendant:IsA("TextLabel") then
			descendant.TextColor3 = button.TextColor3
			if not enabled then
				descendant.TextTransparency = 0.45
			end
		end
	end
	button.Parent = refs.ButtonFrame

	if enabled then
		table.insert(buttonConnections, button.Activated:Connect(onActivated))
	end
end

local function setResultButtonsLocked(locked: boolean)
	local refs = uiRefs
	if refs == nil then
		return
	end
	for _, child in refs.ButtonFrame:GetChildren() do
		if child:IsA("TextButton") and string.sub(child.Name, 1, 7) == "Result_" then
			child.Active = not locked
			child.Selectable = not locked
			child.AutoButtonColor = not locked
		end
	end
end

local function restoreResultTravel()
	lobbyTravelVersion += 1
	isTeleportingToGame = false
	isReturningToLobby = false
	setResultButtonsLocked(false)
end

local teleportToLobby: () -> ()

local function beginResultTravel(destination: string): boolean
	if isTeleportingToGame or isReturningToLobby then
		return false
	end
	local LoadingSessionController = require(Controllers:WaitForChild("LoadingSessionController"))
	local function retryTravel()
		restoreResultTravel()
		if destination == "Lobby" then teleportToLobby() end
	end
	if not LoadingSessionController.beginTravel(retryTravel, destination) then
		return false
	end
	setResultButtonsLocked(true)
	return true
end

local function teleportToGame(areaId: number, stage: number)
	local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
	local DeckRules = require(Shared:WaitForChild("Util"):WaitForChild("DeckRules"))
	local deckData = PlayerDataController.get()
	if deckData == nil or not DeckRules.allowsEntry(deckData, areaId) then
		SoundManager.playSfx("UIError")
		if deckData ~= nil then
			local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
			local Enums = require(Shared:WaitForChild("Enums"))
			local area = AreaData.getArea(areaId)
			if area == nil or area.AreaType ~= Enums.AreaType.Element then
				local required, equipped = DeckRules.entryCounts(deckData, areaId)
				local DeckEntryPrompt = require(Controllers:WaitForChild("DeckEntryPrompt"))
				DeckEntryPrompt.show(required, equipped, function()
					teleportToLobby()
				end)
			end
		end
		return
	end
	if not beginResultTravel("Game") then
		return
	end

	local requestRemote = gameTeleportRemote
	if requestRemote == nil then
		warn("[StageEndUIController] 인게임 Place 이동 RemoteEvent 를 찾지 못했습니다.")
		local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
		require(Controllers:WaitForChild("LoadingSessionController")).failTravel(
			LoadingPolicy.formatError("LD-TELEPORT", "인게임 Place 이동 연결을 찾지 못했습니다.")
		)
		return
	end

	isTeleportingToGame = true
	task.spawn(function()
		local LoadingSessionController = require(Controllers:WaitForChild("LoadingSessionController"))
		local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
		local SettingsController = require(Controllers:WaitForChild("SettingsController"))
		if not SettingsController.flushForTeleport() then
			warn("[StageEndUIController] 설정 동기화에 실패해 이동하지 않습니다.")
			LoadingSessionController.failTravel(LoadingPolicy.formatError("LD-SETTINGS", "설정 동기화에 실패했습니다."))
			return
		end
		local OperationConfigController = require(Controllers:WaitForChild("OperationConfigController"))
		local blocked = OperationConfigController.combatBlock(areaId, stage)
		if blocked ~= nil then
			OperationConfigController.show(blocked)
			LoadingSessionController.cancelTravel()
			return
		end
		LoadingSessionController.markTraveling()
		requestRemote:FireServer(areaId, stage)
	end)
end

local function requestPersonalRestart(action: string)
	if personalRestartPending or isTeleportingToGame or isReturningToLobby then
		return
	end
	if personalRestartRemote == nil then
		SoundManager.playSfx("UIError")
		return
	end
	personalRestartPending = true
	setResultButtonsLocked(true)
	personalRestartRemote:FireServer(action)
end

teleportToLobby = function()
	if not beginResultTravel("Lobby") then
		return
	end

	local requestRemote = lobbyTeleportRemote
	if requestRemote == nil then
		warn("[StageEndUIController] Lobby Place 이동 RemoteEvent 를 찾지 못했습니다.")
		local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
		require(Controllers:WaitForChild("LoadingSessionController")).failTravel(
			LoadingPolicy.formatError("LD-TELEPORT", "로비 이동 연결을 찾지 못했습니다.")
		)
		return
	end

	isReturningToLobby = true
	lobbyTravelVersion += 1
	local travelVersion = lobbyTravelVersion
	task.spawn(function()
		local LoadingSessionController = require(Controllers:WaitForChild("LoadingSessionController"))
		local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
		local SettingsController = require(Controllers:WaitForChild("SettingsController"))
		if not SettingsController.flushForTeleport() then
			warn("[StageEndUIController] 설정 동기화에 실패해 로비로 이동하지 않습니다.")
			LoadingSessionController.failTravel(LoadingPolicy.formatError("LD-SETTINGS", "설정 동기화에 실패했습니다."))
			return
		end
		LoadingSessionController.markTraveling()
		requestRemote:FireServer()
		local placeId = game.PlaceId
		task.delay(50, function()
			if travelVersion ~= lobbyTravelVersion or game.PlaceId ~= placeId or not isReturningToLobby then
				return
			end
			if LoadingSessionController.isTraveling ~= nil and LoadingSessionController.isTraveling() then
				LoadingSessionController.failTravel(LoadingPolicy.formatError(
					"LD-TELEPORT",
					"로비 이동이 끝나지 않았습니다. 다시 시도해 주세요."
				))
			end
		end)
	end)
end

local function applyElementGuide(isVictory: boolean, player: Player)
	local refs = uiRefs
	if refs == nil then
		return
	end

	local guide = refs.ElementGuideFrame
	if isVictory then
		guide.Visible = false
		return
	end
	-- 문구를 읽는 동안 이전 결과의 카드가 남지 않게 먼저 숨깁니다.
	guide.Visible = false

	Localization.preloadAsync(player)
	local highlight = Localization.getTextAsync(LocalizationKeys.UI.Result.ElementGuideHighlight, player)
	local body = Localization.getTextAsync(LocalizationKeys.UI.Result.ElementGuideBody, player, {
		highlight = highlight,
	})
	refs.ElementGuideTitle.Text = Localization.getTextAsync(LocalizationKeys.UI.Result.ElementGuideTitle, player)
	refs.ElementGuideBody.Text = richHighlight(body, highlight)
	refs.ElementGuideHint.Text = Localization.getTextAsync(LocalizationKeys.UI.Result.ElementGuideHint, player)

	-- 데이터가 오기 전에는 미경험으로 보지 않습니다. 카드는 숨긴 채 결과창만 엽니다.
	local data = PlayerDataController.get()
	guide.Visible = data ~= nil and not ElementDungeonProgress.hasPlayedAnyGuideArea(data)
end

local function populateButtons(isVictory: boolean, player: Player)
	local refs = uiRefs
	if refs == nil then
		return
	end

	clearResultButtons(refs)
	refs.ButtonTemplate.Visible = false

	Localization.preloadAsync(player)

	local areaId, stage = readMatchAreaStage()
	if areaId == nil or stage == nil then
		warn("[StageEndUIController] MatchState AreaId / Stage 를 읽지 못했습니다.")
		return
	end

	-- 인게임 확인은 로비로 이동시킵니다. 소탕 결과의 확인은 SweepUIController 가 진입창만 다시 엽니다.
	local playAgainText = Localization.getTextAsync(LocalizationKeys.UI.Result.PlayAgain, player)
	local confirmText = Localization.getTextAsync(LocalizationKeys.UI.Result.Confirm, player)
	local resultArea = AreaData.getArea(areaId)
	-- 레이드는 로비 파티 대기실에서만 다시 출발합니다.
	local isRaid = resultArea ~= nil and resultArea.AreaType == Enums.AreaType.Raid
	if isRaid then
		local continuation = require(Controllers:WaitForChild("RaidContinuationController"))
		continuation.init()
		local canChoose = player:GetAttribute("RaidPartyActive") == true
			and player:GetAttribute("RaidPartyLeader") == player.UserId
			and player:GetAttribute("RaidPartyBusy") == false
		createResultButton(refs, "Leave", Localization.getTextAsync(LocalizationKeys.UI.Options.Leave, player), COLOR_PURPLE, 1, function()
			teleportToLobby()
		end, true)
		createResultButton(refs, "Retry", Localization.getTextAsync(LocalizationKeys.UI.Result.PlayAgain, player), COLOR_MINT, 2, function() continuation.request("Retry") end, canChoose)
		createResultButton(refs, "Lobby", Localization.getTextAsync(LocalizationKeys.UI.Loading.ReturnLobby, player), COLOR_PURPLE, 3, function()
			continuation.request("Lobby")
		end, canChoose)
		layoutResult(refs)
		return
	end
	local lobbyOnly = isRaid or (isVictory and player:GetAttribute(STAGE_CLEAR_LOBBY_ONLY_ATTRIBUTE) == true)
	local layoutOrder = 1

	createResultButton(refs, "PlayAgain", playAgainText, COLOR_PURPLE, layoutOrder, function()
		requestPersonalRestart("Retry")
	end, not lobbyOnly)
	layoutOrder += 1

	if isVictory then
		local nextAreaId, nextStage = AreaProgress.getNextSameModeAreaStage(areaId, stage)
		local playNextText = Localization.getTextAsync(LocalizationKeys.UI.Result.PlayNext, player)
		local hasNext = nextAreaId ~= nil and nextStage ~= nil and not lobbyOnly
		createResultButton(refs, "PlayNext", playNextText, COLOR_PURPLE, layoutOrder, function()
			if nextAreaId ~= nil and nextStage ~= nil then
				requestPersonalRestart("Next")
			end
		end, hasNext)
		layoutOrder += 1
	end

	createResultButton(refs, "Confirm", confirmText, COLOR_MINT, layoutOrder, teleportToLobby, true)
	layoutResult(refs)
end

function StageEndUIController.isShowing(): boolean
	local refs = uiRefs
	return refs ~= nil and refs.ScreenGui.Enabled
end

function StageEndUIController.hide()
	local refs = uiRefs
	if refs == nil then
		return
	end

	clearResultButtons(refs)
	clearRewardDisplay()
	clearTitleRewardDisplay()
	refs.ElementGuideFrame.Visible = false
	if refs.TitleRewardFrame ~= nil then
		refs.TitleRewardFrame.Visible = false
	end
	refs.ScreenGui.Enabled = false
end

function StageEndUIController.show(isVictory: boolean, player: Player)
	personalRestartPending = false
	local refs: StageEndUIRefs
	if uiRefs ~= nil then
		refs = uiRefs
	else
		local loadedRefs = waitForStageEndUI()
		if loadedRefs == nil then
			return
		end
		uiRefs = loadedRefs
		loadedRefs.ButtonTemplate.Visible = false
		if loadedRefs.ButtonTemplate.Parent == loadedRefs.ButtonFrame then
			loadedRefs.ButtonTemplate.Parent = loadedRefs.ScreenGui
		end
		refs = loadedRefs
	end

	SoundManager.playMatchResult(isVictory)

	shownVictory = isVictory
	refs.TitleLabel.Text = if isVictory
		then Localization.getTextAsync(LocalizationKeys.UI.Result.StageClear, player)
		else Localization.getTextAsync(LocalizationKeys.UI.Result.Defeated, player)
	refs.TitleLabel.TextColor3 = if isVictory then COLOR_TEXT else DEFEAT_TITLE_COLOR
	refs.TitleLabel.BackgroundColor3 = if isVictory then COLOR_PURPLE else COLOR_RAISED
	applyInfoLabel(player)
	applyClearRewardFrame(isVictory, player)
	applyTitleRewardFrame(isVictory, player)
	applyStarFrame(isVictory, player)
	applyElementGuide(isVictory, player)
	populateButtons(isVictory, player)
	layoutResult(refs)
	refs.ScreenGui.Enabled = true
	require(Shared:WaitForChild("Util"):WaitForChild("CombatDiagnostics")).attachResult(refs.ScreenGui)
	task.defer(layoutResult, refs)
end

local function bindResultLayout(refs: StageEndUIRefs)
	if layoutBound then
		return
	end
	layoutBound = true

	local function relayout()
		if uiRefs ~= nil then
			layoutResult(uiRefs)
		end
	end

	refs.ScreenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout)
	refs.ScreenGui:GetPropertyChangedSignal("AbsolutePosition"):Connect(relayout)
	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(relayout)
	end
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		local nextCamera = Workspace.CurrentCamera
		if nextCamera ~= nil then
			nextCamera:GetPropertyChangedSignal("ViewportSize"):Connect(relayout)
		end
		relayout()
	end)
end

local function bindRewardRefresh(player: Player)
	if rewardRefreshBound then
		return
	end
	rewardRefreshBound = true
	for _, attribute in { "RaidPartyLeader", "RaidPartyActive", "RaidPartyBusy" } do
		player:GetAttributeChangedSignal(attribute):Connect(function()
			if uiRefs and uiRefs.ScreenGui.Enabled and shownVictory ~= nil then
				populateButtons(shownVictory, player)
			end
		end)
	end

	local function refresh()
		local refs = uiRefs
		if refs == nil or not refs.ScreenGui.Enabled or shownVictory ~= true then
			return
		end
		applyClearRewardFrame(true, player)
		applyTitleRewardFrame(true, player)
		applyStarFrame(true, player)
	end

	player:GetAttributeChangedSignal(STAGE_CLEAR_GOLD_ATTRIBUTE):Connect(refresh)
	player:GetAttributeChangedSignal(STAGE_CLEAR_PASS_XP_ATTRIBUTE):Connect(refresh)
	player:GetAttributeChangedSignal(STAGE_CLEAR_ORB_GAIN_ATTRIBUTE):Connect(refresh)
	player:GetAttributeChangedSignal(STAGE_CLEAR_ORB_SHORTAGE_ATTRIBUTE):Connect(refresh)
	player:GetAttributeChangedSignal(STAGE_CLEAR_REWARD_ATTRIBUTE):Connect(refresh)
	player:GetAttributeChangedSignal(STAGE_CLEAR_AREA_REWARD_ATTRIBUTE):Connect(refresh)
	player:GetAttributeChangedSignal(STAGE_CLEAR_FIRST_REWARD_ATTRIBUTE):Connect(refresh)
	player:GetAttributeChangedSignal(TitleRules.RESULT_ATTRIBUTE):Connect(refresh)
	player:GetAttributeChangedSignal(MATCH_EARNED_STARS_ATTRIBUTE):Connect(refresh)
	player:GetAttributeChangedSignal(STAGE_CLEAR_LOBBY_ONLY_ATTRIBUTE):Connect(function()
		local refs = uiRefs
		if refs == nil or not refs.ScreenGui.Enabled or shownVictory ~= true then
			return
		end
		populateButtons(true, player)
	end)
end

local function refreshLanguage()
	local refs = uiRefs
	local player = Players.LocalPlayer
	if refs == nil or player == nil or not refs.ScreenGui.Enabled or shownVictory == nil then
		return
	end
	local victory = shownVictory
	refs.TitleLabel.Text = if victory
		then Localization.getTextAsync(LocalizationKeys.UI.Result.StageClear, player)
		else Localization.getTextAsync(LocalizationKeys.UI.Result.Defeated, player)
	applyInfoLabel(player)
	applyClearRewardFrame(victory, player)
	applyTitleRewardFrame(victory, player)
	applyStarFrame(victory, player)
	applyElementGuide(victory, player)
	populateButtons(victory, player)
	layoutResult(refs)
end

function StageEndUIController.init()
	if isInitialized then
		return
	end
	isInitialized = true
	Localization.onChanged(refreshLanguage)

	task.spawn(function()
		local restartFolder = ReplicatedStorage:WaitForChild(PERSONAL_RESTART_FOLDER_NAME, 30)
		if restartFolder ~= nil then
			local restartRemote = restartFolder:WaitForChild(PERSONAL_RESTART_REMOTE_NAME, 30)
			if restartRemote ~= nil and restartRemote:IsA("RemoteEvent") then
				personalRestartRemote = restartRemote
				restartRemote.OnClientEvent:Connect(function(payload: unknown)
					personalRestartPending = false
					local body: { Ok: boolean?, Message: string?, Epoch: number?, EntryId: string? }? = nil
					if typeof(payload) == "table" then
						body = payload :: { Ok: boolean?, Message: string?, Epoch: number?, EntryId: string? }
					end
					if body == nil or body.Ok ~= true then
						setResultButtonsLocked(false)
						local message = if body ~= nil and typeof(body.Message) == "string" then body.Message else ""
						local DeckEntryPrompt = require(Controllers:WaitForChild("DeckEntryPrompt"))
						if message ~= "" and DeckEntryPrompt.showFromMessage(message, function()
							teleportToLobby()
						end) then
							return
						end
						if message ~= "" then
							SoundManager.playSfx("UIError")
						end
						return
					end
					local epoch = body.Epoch
					local entryId = body.EntryId
					if typeof(epoch) ~= "number" or typeof(entryId) ~= "string" or entryId == "" then
						setResultButtonsLocked(false)
						SoundManager.playSfx("UIError")
						return
					end
					StageEndUIController.hide()
					require(Controllers:WaitForChild("LoadingSessionController")).beginRematch(epoch, entryId)
				end)
			end
		end

		local remotesFolder = ReplicatedStorage:WaitForChild(TELEPORT_REMOTE_FOLDER_NAME, 30)
		if remotesFolder ~= nil then
			local requestRemote = remotesFolder:WaitForChild(TELEPORT_REQUEST_REMOTE_NAME, 30)
			if requestRemote ~= nil and requestRemote:IsA("RemoteEvent") then
				gameTeleportRemote = requestRemote
				requestRemote.OnClientEvent:Connect(function(err: unknown)
					local message = if typeof(err) == "string" then err else "LD-TELEPORT|인게임 Place 이동에 실패했습니다."
					local LoadingSessionController = require(Controllers:WaitForChild("LoadingSessionController"))
					local DeckEntryPrompt = require(Controllers:WaitForChild("DeckEntryPrompt"))
					if DeckEntryPrompt.showFromMessage(message, function()
						teleportToLobby()
					end) then
						LoadingSessionController.cancelTravel()
						return
					end
					warn(`[StageEndUIController] 인게임 Place 이동에 실패했습니다: {message}`)
					LoadingSessionController.failTravel(message)
				end)
			else
				warn(`[StageEndUIController] {TELEPORT_REQUEST_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
			end
		else
			warn(`[StageEndUIController] {TELEPORT_REMOTE_FOLDER_NAME} 을 찾지 못했습니다.`)
		end
	end)

	task.spawn(function()
		local remotesFolder = ReplicatedStorage:WaitForChild(LOBBY_TELEPORT_REMOTE_FOLDER_NAME, 30)
		if remotesFolder ~= nil then
			local requestRemote = remotesFolder:WaitForChild(LOBBY_TELEPORT_REQUEST_REMOTE_NAME, 30)
			if requestRemote ~= nil and requestRemote:IsA("RemoteEvent") then
				lobbyTeleportRemote = requestRemote
				requestRemote.OnClientEvent:Connect(function(err: unknown)
					local message = if typeof(err) == "string" then err else "LD-TELEPORT|로비 이동에 실패했습니다."
					warn(`[StageEndUIController] Lobby Place 이동에 실패했습니다: {message}`)
					require(Controllers:WaitForChild("LoadingSessionController")).failTravel(message)
				end)
			else
				warn(`[StageEndUIController] {LOBBY_TELEPORT_REQUEST_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
			end
		else
			warn(`[StageEndUIController] {LOBBY_TELEPORT_REMOTE_FOLDER_NAME} 을 찾지 못했습니다.`)
		end
	end)

	task.spawn(function()
		rewardTemplate = waitForRewardTemplate()
		local refs = waitForStageEndUI()
		if refs == nil then
			return
		end

		uiRefs = refs
		refs.ButtonTemplate.Visible = false
		if refs.ButtonTemplate.Parent == refs.ButtonFrame then
			refs.ButtonTemplate.Parent = refs.ScreenGui
		end
		refs.ScreenGui.Enabled = false
		layoutResult(refs)
		bindResultLayout(refs)
		local player = Players.LocalPlayer
		if player ~= nil then
			bindRewardRefresh(player)
			if not guideDataBound then
				guideDataBound = true
				PlayerDataController.onChanged(function()
					local current = uiRefs
					local localPlayer = Players.LocalPlayer
					if current == nil or localPlayer == nil or not current.ScreenGui.Enabled or shownVictory ~= false then
						return
					end
					applyElementGuide(false, localPlayer)
					layoutResult(current)
				end)
			end
		end
	end)
end

return StageEndUIController
