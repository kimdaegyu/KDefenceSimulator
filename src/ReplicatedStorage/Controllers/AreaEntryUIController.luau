--!strict
--[[
	AreaEntryUIController (Client)
	역할: StarterGui StageEntryGui 를 AreaData / PlayerData 와 동기화하고
	      스테이지 선택·인게임 Place 이동·닫기를 처리합니다.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Constants = require(Shared:WaitForChild("Constants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local AreaLiberation = require(Shared:WaitForChild("AreaLiberation"))
local AreaSignStyle = require(Shared:WaitForChild("AreaSignStyle"))
local AreaReward = require(Shared:WaitForChild("AreaReward"))
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local Enums = require(Shared:WaitForChild("Enums"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local ItemData = require(Data:WaitForChild("ItemData"))
local RewardData = require(Data:WaitForChild("RewardData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local UnitDeckGuiLayout = require(Controllers:WaitForChild("UnitDeckGuiLayout"))
local BossRules = require(Util:WaitForChild("BossRules"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local StageEnemyPreview = require(Util:WaitForChild("StageEnemyPreview"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local AreaDisplayTextUtil = require(Util:WaitForChild("AreaDisplayTextUtil"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local SCREEN_GUI_NAME = "AreaEntryGui"
local MAIN_PANEL_NAME = "MainPanel"
local UI_FOLDER_NAME = "ui"
local REWARD_TEMPLATE_NAME = "RewardTemplate"
local TELEPORT_REMOTE_FOLDER_NAME = "AreaTeleportRemotes"
local TELEPORT_REQUEST_REMOTE_NAME = "RequestTeleport"
local REWARDS_ROW_LAYOUT_ORDER_START = 1
local CONDITION_COUNT = 5
local STAR_COUNT = AreaStageStars.StarCount
local ITEM_ID_STAR_EARNED = 10011
local ITEM_ID_STAR_UNEARNED = 10012
local SELECTED_STROKE_COLOR = Color3.fromRGB(98, 234, 212)
local COLOR_MINT = Color3.fromRGB(98, 234, 212)
local COLOR_PURPLE = Color3.fromRGB(118, 91, 159)
local COLOR_INK = Color3.fromRGB(33, 28, 48)
local COLOR_TEXT = Color3.fromRGB(245, 247, 251)
local BOSS_STROKE_COLOR = Color3.fromRGB(255, 176, 64)
local DESIGN_ENEMY_SLOTS = 5
local MAX_NORMAL_ENEMIES = 4
local ENEMY_ICON_MAX = 32
local NORMAL_STAGE_COLUMNS = 3
local BOSS_ICON_SCALE = 1.2
local ENEMY_ROW_NAME = "EnemyRow"
local STAGE_ROW_LAYOUT_NAME = "StageRowLayout"
local STAGE_COLUMN_NAME = "StageColumn"
local ENEMY_PANEL_NAME = "StageEnemyPanel"
local ENEMY_GRID_NAME = "EnemyGrid"
local CLEAR_REWARD_NAME = "StageFirstClearReward"
local GOLD_REWARD_NAME = "StageGoldReward"
local AREA_BOSS_REWARD_NAME = "AreaBossReward"
local COLOR_GOLD = Color3.fromRGB(255, 214, 74)
local CLEAR_FONT = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)
local CLEAR_FONT_BLACK = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.ExtraBold)
local STAR_YELLOW_HEX = "#FFD64A"
local LOCKED_BACKGROUND = Color3.fromRGB(22, 18, 32)
local PANEL_DESIGN_WIDTH = 980
local RESULT_DISPLAY_ORDER = 30
local ENTRY_NUMBER_COLOR = Color3.fromRGB(176, 168, 198)
local ENTRY_MIN_TITLE_SIZE = 14

type AreaTitleRow = {
	Row: Frame,
	NumberLabel: TextLabel,
	SeparatorLabel: TextLabel,
	NameLabel: TextLabel,
	Icon: ImageLabel,
	Index: string,
	Name: string,
	Cleared: boolean,
}

local areaTitleRow: AreaTitleRow? = nil
local titleRequestId = 0

type StageCellRefs = {
	Frame: Frame,
	StageName: TextLabel,
	Stars: { ImageLabel },
	Stroke: UIStroke?,
	DefaultStrokeColor: Color3?,
	DefaultStrokeThickness: number?,
	DefaultBackgroundColor: Color3,
	DefaultBackgroundTransparency: number,
	DefaultTextTransparency: number,
	LockIcon: ImageLabel?,
	Stage: number,
	IsEnterable: boolean,
}

type DailyRewardCellRefs = {
	Frame: Frame,
	Count: TextLabel,
	Icon: ImageLabel,
	Stroke: UIStroke?,
	DefaultStrokeColor: Color3?,
	RewardId: number,
}

type AreaRewardRowRefs = {
	Frame: Frame,
	RequirementText: TextLabel,
	Count: TextLabel,
	Icon: ImageLabel,
	Stroke: UIStroke?,
	DefaultStrokeColor: Color3?,
	RewardIndex: number,
	RewardId: number,
	ReqStar: number,
}

type AreaEntryUIRefs = {
	ScreenGui: ScreenGui,
	TitleLabel: TextLabel,
	StageGrid: Frame,
	CellTemplate: Frame,
	Cells: { StageCellRefs },
	ConditionsTitle: TextLabel?,
	ConditionLabels: { TextLabel },
	PlayButton: TextButton,
	CloseButton: TextButton,
	NormalTab: TextButton?,
	NightTab: TextButton?,
	StarProgress: TextLabel?,
	AutoGrant: TextLabel?,
	DailyTitle: TextLabel?,
	PanelScale: UIScale?,
	DailyRewardFrame: Frame?,
	DailyRewardGrid: Frame?,
	DailyRewardTemplate: Frame?,
	DailyRewardCells: { DailyRewardCellRefs },
	RewardsFrame: Frame?,
	RewardsTitle: TextLabel?,
	RewardRowsFrame: GuiObject?,
	RewardRowTemplate: Frame?,
	AreaRewardRows: { AreaRewardRowRefs },
}

local AreaEntryUIController = {}

local uiRefs: AreaEntryUIRefs? = nil
local isInitialized = false
local currentAreaId: number? = nil
local selectedStage = 1
local pendingAreaId: number? = nil
local isTeleporting = false
local teleportRequestRemote: RemoteEvent? = nil
local cellActivatedConnections: { RBXScriptConnection } = {}
local modeBound = false
local layoutEntry: (AreaEntryUIRefs) -> ()
local layoutFitGeneration = 0
local entryLayoutCompact = false
local dailyResetThread: thread? = nil
local warnedEnemyKeys: { [string]: boolean } = {}

local function disconnectCellConnections()
	for _, connection in cellActivatedConnections do
		connection:Disconnect()
	end
	table.clear(cellActivatedConnections)
end

local function asTextLabel(instance: Instance?, contextName: string): TextLabel?
	if instance == nil or not instance:IsA("TextLabel") then
		warn(`[AreaEntryUIController] {contextName} TextLabel 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function asTextButton(instance: Instance?, contextName: string): TextButton?
	if instance == nil or not instance:IsA("TextButton") then
		warn(`[AreaEntryUIController] {contextName} TextButton 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function asFrame(instance: Instance?, contextName: string): Frame?
	if instance == nil or not instance:IsA("Frame") then
		warn(`[AreaEntryUIController] {contextName} Frame 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function resolveStars(starsContainer: Instance): { ImageLabel }?
	local stars: { ImageLabel } = {}
	for starIndex = 1, STAR_COUNT do
		local star = starsContainer:FindFirstChild(`Star{starIndex}`)
		if star == nil or not star:IsA("ImageLabel") then
			warn(`[AreaEntryUIController] StarsContainer.Star{starIndex} ImageLabel 을 찾지 못했습니다.`)
			return nil
		end

		table.insert(stars, star)
	end

	return stars
end

local function resolveCellTemplate(template: Frame): boolean
	local stageName = template:FindFirstChild("StageName", true)
	local starsContainer = template:FindFirstChild("StarsContainer", true)
	if stageName == nil or not stageName:IsA("TextLabel") then
		warn("[AreaEntryUIController] StageCellTemplate.StageName TextLabel 을 찾지 못했습니다.")
		return false
	end
	if starsContainer == nil or not starsContainer:IsA("Frame") then
		warn("[AreaEntryUIController] StageCellTemplate.StarsContainer Frame 을 찾지 못했습니다.")
		return false
	end

	return resolveStars(starsContainer) ~= nil
end

local function findFrameByName(root: Instance, name: string): Frame?
	local found = root:FindFirstChild(name)
	if found ~= nil and found:IsA("Frame") then
		return found
	end

	found = root:FindFirstChild(name, true)
	if found ~= nil and found:IsA("Frame") then
		return found
	end

	return nil
end

local function resolveRewardRowTemplate(template: Frame): boolean
	local requirementText = template:FindFirstChild("RequirementText")
	local rewardIcon = template:FindFirstChild("RewardIcon")
	if requirementText == nil or not requirementText:IsA("TextLabel") then
		warn("[AreaEntryUIController] RewardRowTemplate.RequirementText TextLabel 을 찾지 못했습니다.")
		return false
	end
	if rewardIcon == nil or not rewardIcon:IsA("Frame") then
		warn("[AreaEntryUIController] RewardRowTemplate.RewardIcon Frame 을 찾지 못했습니다.")
		return false
	end

	return true
end

local function resolveRewardsFrameUI(mainPanel: Frame): (Frame?, TextLabel?, GuiObject?, Frame?)
	local rewardsFrame = findFrameByName(mainPanel, "RewardsFrame")
	if rewardsFrame == nil then
		warn("[AreaEntryUIController] RewardsFrame 을 찾지 못했습니다.")
		return nil, nil, nil, nil
	end

	local rewardsTitle = asTextLabel(rewardsFrame:FindFirstChild("Title", true), "RewardsFrame.Title")

	local rewardRowTemplateInstance = rewardsFrame:FindFirstChild("RewardRowTemplate", true)
	local rewardRowTemplate = asFrame(rewardRowTemplateInstance, "RewardsFrame.RewardRowTemplate")
	if rewardRowTemplate == nil or not resolveRewardRowTemplate(rewardRowTemplate) then
		return rewardsFrame, rewardsTitle, nil, nil
	end

	local rewardRowsFrame = rewardRowTemplate.Parent
	if rewardRowsFrame == nil or not rewardRowsFrame:IsA("GuiObject") then
		warn("[AreaEntryUIController] RewardRowTemplate 의 부모 Frame 을 찾지 못했습니다.")
		return rewardsFrame, rewardsTitle, nil, nil
	end
	if rewardRowsFrame.Parent ~= rewardsFrame then
		warn("[AreaEntryUIController] RewardRowTemplate 컨테이너 Frame 이 RewardsFrame 직계 자식이 아닙니다.")
		return rewardsFrame, rewardsTitle, nil, nil
	end

	return rewardsFrame, rewardsTitle, rewardRowsFrame, rewardRowTemplate
end

local function clearRewardIconContents(rewardIcon: Frame)
	for _, child in rewardIcon:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

local function mountRewardSlot(
	rewardIcon: Frame,
	slotTemplate: Frame,
	rewardId: number
): (TextLabel?, ImageLabel?, UIStroke?, Color3?)
	clearRewardIconContents(rewardIcon)

	local slot = slotTemplate:Clone()
	slot.Name = `RewardSlot_{rewardId}`
	slot.Visible = true
	slot.Size = UDim2.fromScale(1, 1)
	slot.Position = UDim2.fromScale(0.5, 0.5)
	slot.AnchorPoint = Vector2.new(0.5, 0.5)
	slot.Parent = rewardIcon

	local count = slot:FindFirstChild("Count")
	local icon = slot:FindFirstChild("Icon")
	if count == nil or not count:IsA("TextLabel") or icon == nil or not icon:IsA("ImageLabel") then
		slot:Destroy()
		return nil, nil, nil, nil
	end

	local stroke = slot:FindFirstChildOfClass("UIStroke")
	return count, icon, stroke, if stroke ~= nil then stroke.Color else nil
end

local function resolveDailyRewardTemplate(template: Frame): boolean
	local count = template:FindFirstChild("Count")
	local icon = template:FindFirstChild("Icon")
	if count == nil or not count:IsA("TextLabel") then
		warn("[AreaEntryUIController] RewardTemplate.Count TextLabel 을 찾지 못했습니다.")
		return false
	end
	if icon == nil or not icon:IsA("ImageLabel") then
		warn("[AreaEntryUIController] RewardTemplate.Icon ImageLabel 을 찾지 못했습니다.")
		return false
	end

	return true
end

local function resolveDailyRewardUI(root: ScreenGui): (Frame?, Frame?)
	local dailyRewardFrame = findFrameByName(root, "DailyRewardFrame")
	if dailyRewardFrame == nil then
		warn("[AreaEntryUIController] DailyRewardFrame 을 찾지 못했습니다.")
		return nil, nil
	end

	local rewardFrame = asFrame(dailyRewardFrame:FindFirstChild("RewardFrame"), "DailyRewardFrame.RewardFrame")
	if rewardFrame == nil then
		return dailyRewardFrame, nil
	end

	return dailyRewardFrame, rewardFrame
end

local function waitForDailyRewardTemplate(): Frame?
	local uiFolder = Shared:WaitForChild(UI_FOLDER_NAME, 30)
	if uiFolder == nil then
		warn(`[AreaEntryUIController] Shared.{UI_FOLDER_NAME} 를 찾지 못했습니다.`)
		return nil
	end

	local template = uiFolder:WaitForChild(REWARD_TEMPLATE_NAME, 30)
	if template == nil or not template:IsA("Frame") then
		warn(`[AreaEntryUIController] Shared.{UI_FOLDER_NAME}.{REWARD_TEMPLATE_NAME} Frame 을 찾지 못했습니다.`)
		return nil
	end

	if not resolveDailyRewardTemplate(template) then
		return nil
	end

	template.Visible = false
	return template
end

local function resolveAreaEntryUI(root: Instance): AreaEntryUIRefs?
	if not root:IsA("ScreenGui") then
		warn("[AreaEntryUIController] AreaEntryGui ScreenGui 형식이 올바르지 않습니다.")
		return nil
	end

	local mainPanel = asFrame(root:FindFirstChild(MAIN_PANEL_NAME), MAIN_PANEL_NAME)
	if mainPanel == nil then
		return nil
	end

	root.IgnoreGuiInset = true
	root.ScreenInsets = Enum.ScreenInsets.None
	root.ClipToDeviceSafeArea = false
	root.DisplayOrder = RESULT_DISPLAY_ORDER

	local titleLabel = asTextLabel(mainPanel:FindFirstChild("TitleLabel", true), "TitleLabel")
	local stageGrid = asFrame(mainPanel:FindFirstChild("StageGrid", true), "StageGrid")
	local playButton = asTextButton(mainPanel:FindFirstChild("PlayButton", true), "PlayButton")
	local closeButton = asTextButton(mainPanel:FindFirstChild("CloseButton", true), "CloseButton")
	if titleLabel == nil or stageGrid == nil or playButton == nil or closeButton == nil then
		return nil
	end

	local cellTemplate = asFrame(stageGrid:FindFirstChild("StageCellTemplate"), "StageCellTemplate")
	if cellTemplate == nil or not resolveCellTemplate(cellTemplate) then
		return nil
	end

	local conditionsFrame = mainPanel:FindFirstChild("ConditionsFrame", true)
	local conditionsTitle: TextLabel? = nil
	local conditionLabels: { TextLabel } = {}
	if conditionsFrame ~= nil and conditionsFrame:IsA("Frame") then
		local title = conditionsFrame:FindFirstChild("ConditionsTitle", true)
		if title ~= nil and title:IsA("TextLabel") then
			conditionsTitle = title
		end

		for conditionIndex = 1, CONDITION_COUNT do
			local conditionLabel = conditionsFrame:FindFirstChild(`Condition{conditionIndex}`, true)
			if conditionLabel ~= nil and conditionLabel:IsA("TextLabel") then
				table.insert(conditionLabels, conditionLabel)
			end
		end
	end

	local dailyRewardFrame, dailyRewardGrid = resolveDailyRewardUI(root)
	local rewardsFrame, rewardsTitle, rewardRowsFrame, rewardRowTemplate = resolveRewardsFrameUI(mainPanel)
	local normalTab = mainPanel:FindFirstChild("NormalTab", true)
	local nightTab = mainPanel:FindFirstChild("NightTab", true)
	local starProgress = mainPanel:FindFirstChild("StarProgress", true)
	local autoGrant = mainPanel:FindFirstChild("AutoGrant", true)
	local dailyTitle = mainPanel:FindFirstChild("DailyTitle", true)
	local panelScale = mainPanel:FindFirstChild("ResultScale")

	return {
		ScreenGui = root,
		TitleLabel = titleLabel,
		StageGrid = stageGrid,
		CellTemplate = cellTemplate,
		Cells = {},
		ConditionsTitle = conditionsTitle,
		ConditionLabels = conditionLabels,
		PlayButton = playButton,
		CloseButton = closeButton,
		NormalTab = if normalTab ~= nil and normalTab:IsA("TextButton") then normalTab else nil,
		NightTab = if nightTab ~= nil and nightTab:IsA("TextButton") then nightTab else nil,
		StarProgress = if starProgress ~= nil and starProgress:IsA("TextLabel") then starProgress else nil,
		AutoGrant = if autoGrant ~= nil and autoGrant:IsA("TextLabel") then autoGrant else nil,
		DailyTitle = if dailyTitle ~= nil and dailyTitle:IsA("TextLabel") then dailyTitle else nil,
		PanelScale = if panelScale ~= nil and panelScale:IsA("UIScale") then panelScale else nil,
		DailyRewardFrame = dailyRewardFrame,
		DailyRewardGrid = dailyRewardGrid,
		DailyRewardTemplate = nil,
		DailyRewardCells = {},
		RewardsFrame = rewardsFrame,
		RewardsTitle = rewardsTitle,
		RewardRowsFrame = rewardRowsFrame,
		RewardRowTemplate = rewardRowTemplate,
		AreaRewardRows = {},
	}
end

local function waitForAreaEntryUI(): AreaEntryUIRefs?
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end

	local playerGui = player:WaitForChild("PlayerGui")
	local screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	if screenGui == nil then
		warn("[AreaEntryUIController] AreaEntryGui 를 찾지 못했습니다.")
		return nil
	end

	return resolveAreaEntryUI(screenGui)
end

local function applyItemIcon(icon: ImageLabel, itemId: number, contextName: string)
	local applied = ItemIconUtil.apply(icon, itemId)
	if not applied then
		warn(`[AreaEntryUIController] {contextName} 아이템 아이콘({itemId}) 적용에 실패했습니다.`)
	end
	icon.ImageTransparency = if applied then 0 else 1
end

local function getConditionKey(conditionIndex: number): string
	if conditionIndex == 1 then
		return LocalizationKeys.UI.AreaEntry.Condition1
	elseif conditionIndex == 2 then
		return LocalizationKeys.UI.AreaEntry.Condition2
	elseif conditionIndex == 3 then
		return LocalizationKeys.UI.AreaEntry.Condition3
	elseif conditionIndex == 4 then
		return LocalizationKeys.UI.AreaEntry.Condition4
	end

	return LocalizationKeys.UI.AreaEntry.Condition5
end

local function applySiblingIcon(label: TextLabel, itemId: number, contextName: string)
	local parent = label.Parent
	local icon = if parent ~= nil then parent:FindFirstChild("Icon") else nil
	if icon ~= nil and icon:IsA("ImageLabel") then
		applyItemIcon(icon, itemId, contextName)
	end
end

local function applyStaticTexts(refs: AreaEntryUIRefs, player: Player)
	Localization.preloadAsync(player)

	local conditionsTitle = refs.ConditionsTitle
	if conditionsTitle ~= nil then
		conditionsTitle.Text = Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.ConditionsTitle, player)
	end

	for index, conditionLabel in refs.ConditionLabels do
		conditionLabel.Text = Localization.getTextAsync(getConditionKey(index), player)
	end

	local rewardsTitle = refs.RewardsTitle
	if rewardsTitle ~= nil then
		rewardsTitle.AutoLocalize = false
		rewardsTitle.Text = Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.StarReward, player)
	end

	if refs.AutoGrant ~= nil then
		refs.AutoGrant.AutoLocalize = false
		refs.AutoGrant.Text = Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.AutoGrant, player)
	end
	if refs.DailyTitle ~= nil then
		refs.DailyTitle.AutoLocalize = false
		refs.DailyTitle.Text = Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.DailyReward, player)
	end

	if conditionsTitle ~= nil then
		applySiblingIcon(conditionsTitle, ITEM_ID_STAR_EARNED, "ConditionsTitle")
	end
	if rewardsTitle ~= nil then
		applySiblingIcon(rewardsTitle, UIIconIds.Gift, "RewardsTitle")
	end
	if refs.DailyTitle ~= nil then
		applySiblingIcon(refs.DailyTitle, UIIconIds.DailyReward, "DailyTitle")
	end
	for _, conditionLabel in refs.ConditionLabels do
		local star = if conditionLabel.Parent ~= nil then conditionLabel.Parent:FindFirstChild("Star") else nil
		if star ~= nil and star:IsA("ImageLabel") then
			applyItemIcon(star, ITEM_ID_STAR_UNEARNED, "ConditionStar")
		end
	end

	local normalLabel = if refs.NormalTab ~= nil then refs.NormalTab:FindFirstChild("Label", true) else nil
	local nightLabel = if refs.NightTab ~= nil then refs.NightTab:FindFirstChild("Label", true) else nil
	if normalLabel ~= nil and normalLabel:IsA("TextLabel") then
		normalLabel.AutoLocalize = false
		normalLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Result.ModeNormal, player)
	end
	if nightLabel ~= nil and nightLabel:IsA("TextLabel") then
		nightLabel.AutoLocalize = false
		nightLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Result.ModeNight, player)
	end

	local closeIcon = refs.CloseButton:FindFirstChild("Icon")
	if closeIcon ~= nil and closeIcon:IsA("ImageLabel") then
		applyItemIcon(closeIcon, UIIconIds.Close, "CloseButton")
	end
	local normalIcon = if refs.NormalTab ~= nil then refs.NormalTab:FindFirstChild("Icon", true) else nil
	local nightIcon = if refs.NightTab ~= nil then refs.NightTab:FindFirstChild("Icon", true) else nil
	if normalIcon ~= nil and normalIcon:IsA("ImageLabel") then
		applyItemIcon(normalIcon, UIIconIds.ModeNormal, "NormalTab")
	end
	if nightIcon ~= nil and nightIcon:IsA("ImageLabel") then
		applyItemIcon(nightIcon, UIIconIds.ModeNight, "NightTab")
	end
end

local function clearDailyRewardCells(refs: AreaEntryUIRefs)
	local grid = refs.DailyRewardGrid
	if grid ~= nil then
		for _, child in grid:GetChildren() do
			if child:IsA("Frame") and child ~= refs.DailyRewardTemplate and string.sub(child.Name, 1, 13) == "DailyReward_" then
				child:Destroy()
			end
		end
	end

	table.clear(refs.DailyRewardCells)
end

local function buildDailyRewardCells(refs: AreaEntryUIRefs)
	local grid = refs.DailyRewardGrid
	local template = refs.DailyRewardTemplate
	if grid == nil or template == nil then
		return
	end

	clearDailyRewardCells(refs)
	template.Visible = false

	for index, rewardId in DailyReward.getRewardIds() do
		local frame = template:Clone()
		frame.Name = `DailyReward_{rewardId}`
		frame.Visible = true
		frame.LayoutOrder = index
		frame.Parent = grid

		local count = frame:FindFirstChild("Count")
		local icon = frame:FindFirstChild("Icon")
		if count == nil or not count:IsA("TextLabel") or icon == nil or not icon:IsA("ImageLabel") then
			frame:Destroy()
			continue
		end

		local stroke = frame:FindFirstChildOfClass("UIStroke")

		table.insert(refs.DailyRewardCells, {
			Frame = frame,
			Count = count,
			Icon = icon,
			Stroke = stroke,
			DefaultStrokeColor = if stroke ~= nil then stroke.Color else nil,
			RewardId = rewardId,
		})
	end
end

local function clearAreaRewardRows(refs: AreaEntryUIRefs)
	local rewardRowsFrame = refs.RewardRowsFrame
	if rewardRowsFrame ~= nil then
		for _, child in rewardRowsFrame:GetChildren() do
			if child:IsA("Frame") and string.sub(child.Name, 1, 14) == "AreaRewardRow_" then
				child:Destroy()
			end
		end
	end

	table.clear(refs.AreaRewardRows)
end

local function buildAreaRewardRows(refs: AreaEntryUIRefs, areaId: number)
	local rewardRowsFrame = refs.RewardRowsFrame
	local rowTemplate = refs.RewardRowTemplate
	local slotTemplate = refs.DailyRewardTemplate
	if rewardRowsFrame == nil or rowTemplate == nil or slotTemplate == nil then
		return
	end

	local area = AreaData.getArea(areaId)
	if area == nil then
		return
	end

	clearAreaRewardRows(refs)
	rowTemplate.Visible = false

	local layoutOrder = REWARDS_ROW_LAYOUT_ORDER_START
	for rewardIndex, entry in area.Rewards do
		if entry.ReqStar <= 0 then
			continue
		end

		local row = rowTemplate:Clone()
		row.Name = `AreaRewardRow_{rewardIndex}`
		row.Visible = true
		row.LayoutOrder = layoutOrder
		row.Parent = rewardRowsFrame
		layoutOrder += 1

		local requirementText = row:FindFirstChild("RequirementText")
		local rewardIcon = row:FindFirstChild("RewardIcon")
		if requirementText == nil or not requirementText:IsA("TextLabel") then
			row:Destroy()
			continue
		end
		if rewardIcon == nil or not rewardIcon:IsA("Frame") then
			row:Destroy()
			continue
		end

		requirementText.Text = tostring(math.floor(entry.ReqStar))

		local count, icon, stroke, defaultStrokeColor = mountRewardSlot(rewardIcon, slotTemplate, entry.RewardId)
		if count == nil or icon == nil then
			row:Destroy()
			continue
		end

		table.insert(refs.AreaRewardRows, {
			Frame = row,
			RequirementText = requirementText,
			Count = count,
			Icon = icon,
			Stroke = stroke,
			DefaultStrokeColor = defaultStrokeColor,
			RewardIndex = rewardIndex,
			RewardId = entry.RewardId,
			ReqStar = entry.ReqStar,
		})
	end
end

local function setClaimOverlay(card: GuiObject, claimed: boolean)
	local overlay = card:FindFirstChild("ClaimedOverlay")
	if overlay == nil or not overlay:IsA("Frame") then
		local created = Instance.new("Frame")
		created.Name = "ClaimedOverlay"
		created.BackgroundColor3 = Color3.new(0, 0, 0)
		created.BackgroundTransparency = 0.45
		created.BorderSizePixel = 0
		created.Size = UDim2.fromScale(1, 1)
		created.Active = false
		created.Interactable = false
		created.ZIndex = 10
		created.Parent = card
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 10)
		corner.Parent = created
		local check = Instance.new("ImageLabel")
		check.Name = "Check"
		check.BackgroundTransparency = 1
		check.AnchorPoint = Vector2.new(0.5, 0.5)
		check.Position = UDim2.fromScale(0.5, 0.5)
		check.Size = UDim2.fromOffset(28, 28)
		check.Active = false
		check.Interactable = false
		check.ZIndex = 11
		check.Parent = created
		applyItemIcon(check, DailyReward.ItemIdClaimed, "ClaimedOverlay")
		overlay = created
	end
	overlay.Visible = claimed
end

local function isNormalLayout(areaId: number?): boolean
	if areaId == nil then
		return false
	end
	local area = AreaData.getArea(areaId)
	-- 일반과 나이트는 같은 와이드 배치입니다. 나이트 잠금과 선택만 기존 규칙을 따릅니다.
	return area ~= nil and (area.AreaType == Enums.AreaType.Normal or area.AreaType == Enums.AreaType.Night)
end

local function styleClearText(label: TextLabel, textSize: number, wrapped: boolean)
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.FontFace = if textSize >= 18 then CLEAR_FONT_BLACK else CLEAR_FONT
	label.TextScaled = false
	label.TextSize = textSize
	label.TextWrapped = wrapped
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

local function ensureClearLabel(parent: Instance, name: string, layoutOrder: number): TextLabel
	local existing = parent:FindFirstChild(name)
	if existing ~= nil and existing:IsA("TextLabel") then
		existing.LayoutOrder = layoutOrder
		return existing
	end

	local label = TextLabelUtil.create()
	label.Name = name
	label.LayoutOrder = layoutOrder
	label.Size = UDim2.new(1, 0, 0, 20)
	label.Parent = parent
	return label
end

local placeClearRewardIcon: (Frame, ImageLabel) -> ()

local function ensureAreaClearReward(host: Instance, cardName: string?): Frame
	local name = if cardName ~= nil then cardName else CLEAR_REWARD_NAME
	local existing = host:FindFirstChild(name)
	if (existing == nil or not existing:IsA("Frame")) and name == CLEAR_REWARD_NAME then
		local legacy = host:FindFirstChild("AreaClearReward")
		if legacy ~= nil and legacy:IsA("Frame") then
			legacy.Name = name
			existing = legacy
		end
	end
	local panel = if existing ~= nil and existing:IsA("Frame") then existing else nil
	if panel == nil then
		local created = Instance.new("Frame")
		created.Name = name
		created.BorderSizePixel = 0
		created.Parent = host
		panel = created
	end

	panel.LayoutOrder = 2
	panel.BackgroundColor3 = COLOR_INK
	panel.BackgroundTransparency = 0.08
	panel.BorderSizePixel = 0
	panel.ClipsDescendants = false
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

	local list = panel:FindFirstChild("ClearRewardLayout")
	if list == nil or not list:IsA("UIListLayout") then
		local createdList = Instance.new("UIListLayout")
		createdList.Name = "ClearRewardLayout"
		createdList.Parent = panel
		list = createdList
	end
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Top
	list.VerticalFlex = Enum.UIFlexAlignment.None
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 6)

	local title = ensureClearLabel(panel, "Title", 1)
	title.TextXAlignment = Enum.TextXAlignment.Center

	local iconHost = panel:FindFirstChild("IconHost", true)
	if iconHost == nil or not iconHost:IsA("Frame") then
		local createdHost = Instance.new("Frame")
		createdHost.Name = "IconHost"
		createdHost.Parent = panel
		iconHost = createdHost
	end
	iconHost.LayoutOrder = 2
	iconHost.BackgroundColor3 = Color3.fromRGB(22, 18, 32)
	iconHost.BackgroundTransparency = 0
	iconHost.BorderSizePixel = 0
	iconHost.ClipsDescendants = false
	iconHost.Active = false
	local iconCorner = iconHost:FindFirstChildOfClass("UICorner")
	if iconCorner == nil then
		iconCorner = Instance.new("UICorner")
		iconCorner.Parent = iconHost
	end
	iconCorner.CornerRadius = UDim.new(0, 12)
	local iconStroke = iconHost:FindFirstChildOfClass("UIStroke")
	if iconStroke == nil then
		iconStroke = Instance.new("UIStroke")
		iconStroke.Parent = iconHost
	end
	iconStroke.Thickness = 2.5
	iconStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	iconStroke.Color = BOSS_STROKE_COLOR

	local icon = iconHost:FindFirstChild("Icon", true)
	if icon == nil or not icon:IsA("ImageLabel") then
		local createdIcon = Instance.new("ImageLabel")
		createdIcon.Name = "Icon"
		createdIcon.Parent = iconHost
		icon = createdIcon
	end
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.Active = false
	icon.Interactable = false
	icon.Selectable = false
	placeClearRewardIcon(iconHost, icon)

	local count = iconHost:FindFirstChild("Count")
	if count == nil or not count:IsA("TextLabel") then
		local createdCount = TextLabelUtil.create()
		createdCount.Name = "Count"
		createdCount.Parent = iconHost
		count = createdCount
	end
	count.AnchorPoint = Vector2.new(1, 1)
	count.Position = UDim2.new(1, -4, 1, -2)
	count.Size = UDim2.fromOffset(64, 18)
	count.BackgroundTransparency = 1
	count.TextXAlignment = Enum.TextXAlignment.Right
	count.ZIndex = 5
	count.Active = false

	local fragmentBadge = iconHost:FindFirstChild("FragmentBadge")
	if fragmentBadge == nil or not fragmentBadge:IsA("ImageLabel") then
		local createdBadge = Instance.new("ImageLabel")
		createdBadge.Name = "FragmentBadge"
		createdBadge.BackgroundTransparency = 1
		createdBadge.BorderSizePixel = 0
		createdBadge.AnchorPoint = Vector2.new(1, 1)
		createdBadge.Position = UDim2.new(1, -4, 1, -2)
		createdBadge.Size = UDim2.fromOffset(18, 18)
		createdBadge.ScaleType = Enum.ScaleType.Fit
		createdBadge.Visible = false
		createdBadge.ZIndex = 4
		createdBadge.Active = false
		createdBadge.Interactable = false
		createdBadge.Parent = iconHost
		fragmentBadge = createdBadge
		applyItemIcon(fragmentBadge, UIIconIds.UnitShardBadge, "AreaBossFragment")
	end

	local crown = iconHost:FindFirstChild("Crown")
	if crown == nil or not crown:IsA("ImageLabel") then
		local createdCrown = Instance.new("ImageLabel")
		createdCrown.Name = "Crown"
		createdCrown.BackgroundTransparency = 1
		createdCrown.BorderSizePixel = 0
		createdCrown.AnchorPoint = Vector2.new(0.5, 1)
		createdCrown.Position = UDim2.new(0.5, 0, 0, 2)
		createdCrown.Size = UDim2.fromOffset(18, 18)
		createdCrown.ScaleType = Enum.ScaleType.Fit
		createdCrown.Visible = false
		createdCrown.ZIndex = 6
		createdCrown.Active = false
		createdCrown.Interactable = false
		createdCrown.Parent = iconHost
		crown = createdCrown
		applyItemIcon(crown, BossRules.IconItemId, "AreaBossCrown")
	end

	local rewardBody = panel:FindFirstChild("RewardBody")
	if rewardBody == nil or not rewardBody:IsA("Frame") then
		local createdBody = Instance.new("Frame")
		createdBody.Name = "RewardBody"
		createdBody.BackgroundTransparency = 1
		createdBody.BorderSizePixel = 0
		createdBody.Parent = panel
		rewardBody = createdBody
	end
	rewardBody.LayoutOrder = 2
	rewardBody.BackgroundTransparency = 1
	rewardBody.ClipsDescendants = false
	local bodyPadding = rewardBody:FindFirstChild("RewardBodyPadding")
	if bodyPadding == nil or not bodyPadding:IsA("UIPadding") then
		local createdPadding = Instance.new("UIPadding")
		createdPadding.Name = "RewardBodyPadding"
		createdPadding.Parent = rewardBody
		bodyPadding = createdPadding
	end
	bodyPadding.PaddingTop = UDim.new(0, 0)
	bodyPadding.PaddingBottom = UDim.new(0, 0)
	bodyPadding.PaddingLeft = UDim.new(0, 0)
	bodyPadding.PaddingRight = UDim.new(0, 0)
	local bodyList = rewardBody:FindFirstChild("RewardBodyLayout")
	if bodyList == nil or not bodyList:IsA("UIListLayout") then
		local createdList = Instance.new("UIListLayout")
		createdList.Name = "RewardBodyLayout"
		createdList.Parent = rewardBody
		bodyList = createdList
	end
	bodyList.FillDirection = Enum.FillDirection.Horizontal
	bodyList.HorizontalAlignment = Enum.HorizontalAlignment.Left
	bodyList.VerticalAlignment = Enum.VerticalAlignment.Center
	bodyList.SortOrder = Enum.SortOrder.LayoutOrder
	bodyList.Padding = UDim.new(0, 10)
	bodyList.Wraps = false

	iconHost.Parent = rewardBody
	iconHost.LayoutOrder = 1

	local textColumn = rewardBody:FindFirstChild("TextColumn")
	if textColumn == nil or not textColumn:IsA("Frame") then
		local createdColumn = Instance.new("Frame")
		createdColumn.Name = "TextColumn"
		createdColumn.BackgroundTransparency = 1
		createdColumn.BorderSizePixel = 0
		createdColumn.Parent = rewardBody
		textColumn = createdColumn
	end
	textColumn.LayoutOrder = 2
	textColumn.BackgroundTransparency = 1
	local textList = textColumn:FindFirstChild("TextColumnLayout")
	if textList == nil or not textList:IsA("UIListLayout") then
		local createdList = Instance.new("UIListLayout")
		createdList.Name = "TextColumnLayout"
		createdList.Parent = textColumn
		textList = createdList
	end
	textList.FillDirection = Enum.FillDirection.Vertical
	textList.HorizontalAlignment = Enum.HorizontalAlignment.Left
	textList.VerticalAlignment = Enum.VerticalAlignment.Center
	textList.SortOrder = Enum.SortOrder.LayoutOrder
	textList.Padding = UDim.new(0, 4)
	textList.Wraps = false

	local rewardName = panel:FindFirstChild("RewardName", true)
	if rewardName == nil or not rewardName:IsA("TextLabel") then
		rewardName = ensureClearLabel(textColumn, "RewardName", 1)
	end
	rewardName.Parent = textColumn
	rewardName.LayoutOrder = 1
	rewardName.TextXAlignment = Enum.TextXAlignment.Left
	rewardName.TextTruncate = Enum.TextTruncate.AtEnd
	rewardName.TextWrapped = false

	local amount = panel:FindFirstChild("Amount", true)
	if amount == nil or not amount:IsA("TextLabel") then
		amount = ensureClearLabel(textColumn, "Amount", 2)
	end
	amount.Parent = textColumn
	amount.LayoutOrder = 2
	amount.TextXAlignment = Enum.TextXAlignment.Left
	amount.TextTruncate = Enum.TextTruncate.AtEnd
	amount.TextWrapped = false

	local grant = panel:FindFirstChild("GrantNote", true)
	if grant == nil or not grant:IsA("TextLabel") then
		grant = ensureClearLabel(textColumn, "GrantNote", 2)
	end
	grant.Parent = textColumn
	grant.LayoutOrder = 3
	grant.TextXAlignment = Enum.TextXAlignment.Left
	grant.TextTruncate = Enum.TextTruncate.None
	grant.TextWrapped = true
	return panel
end

placeClearRewardIcon = function(host: Frame, icon: ImageLabel)
	local stroke = host:FindFirstChildOfClass("UIStroke")
	local thickness = if stroke ~= nil then stroke.Thickness else 2
	local inset = math.max(2, math.ceil(thickness))
	local hostCorner = host:FindFirstChildOfClass("UICorner")
	local outerRadius = if hostCorner ~= nil and hostCorner.CornerRadius.Offset > 0 then hostCorner.CornerRadius.Offset else 12
	local innerRadius = math.max(0, outerRadius - inset)

	local clip = host:FindFirstChild("UnitIconClip")
	if clip == nil or not clip:IsA("Frame") then
		local created = Instance.new("Frame")
		created.Name = "UnitIconClip"
		created.BackgroundTransparency = 1
		created.BorderSizePixel = 0
		created.Active = false
		local corner = Instance.new("UICorner")
		corner.Parent = created
		created.Parent = host
		clip = created
	end
	clip.ClipsDescendants = true
	clip.ZIndex = 1
	clip.Position = UDim2.fromOffset(inset, inset)
	clip.Size = UDim2.new(1, -inset * 2, 1, -inset * 2)
	local clipCorner = clip:FindFirstChildOfClass("UICorner")
	if clipCorner ~= nil then
		clipCorner.CornerRadius = UDim.new(0, innerRadius)
	end

	icon.Parent = clip
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Position = UDim2.fromScale(0.5, 0.5)
	icon.Size = UDim2.fromScale(1, 1)
	icon.ZIndex = 1
	local iconCorner = icon:FindFirstChild("IconCorner")
	if iconCorner == nil or not iconCorner:IsA("UICorner") then
		local createdCorner = Instance.new("UICorner")
		createdCorner.Name = "IconCorner"
		createdCorner.Parent = icon
		iconCorner = createdCorner
	end
	iconCorner.CornerRadius = UDim.new(0, innerRadius)
	if stroke ~= nil then
		stroke.ZIndex = 5
	end
end

local function applyClearRewardIcon(icon: ImageLabel, stroke: UIStroke?, rewardId: number)
	local reward = RewardData.getReward(rewardId)
	if reward == nil then
		ItemIconUtil.clear(icon)
		icon.ImageTransparency = 1
		return
	end

	if reward.RewardType == Enums.RewardType.Item then
		local applied = ItemIconUtil.apply(icon, reward.RewardId)
		icon.ScaleType = Enum.ScaleType.Fit
		icon.ImageTransparency = if applied then 0 else 1
		if stroke ~= nil then
			stroke.Color = COLOR_PURPLE
		end
		return
	end

	if reward.RewardType == Enums.RewardType.Unit then
		local unitId = math.floor(reward.RewardValue)
		local applied = UnitIconUtil.apply(icon, unitId)
		if applied then
			UnitIconUtil.useContentRect(icon)
		end
		icon.ScaleType = Enum.ScaleType.Crop
		icon.ImageTransparency = if applied then 0 else 1
		if stroke ~= nil then
			stroke.Color = BOSS_STROKE_COLOR
			stroke.Thickness = 2.5
		end
		return
	end

	ItemIconUtil.clear(icon)
	icon.ImageTransparency = 1
end

local function clearRewardText(rewardId: number, player: Player): (string, string)
	local reward = RewardData.getReward(rewardId)
	if reward == nil then
		warn(`[AreaEntryUIController] RewardDataSheet.Id({rewardId}) 를 찾지 못했습니다.`)
		return "", ""
	end

	if reward.RewardType == Enums.RewardType.Item then
		local name = ItemData.getLocalizedName(reward.RewardId, player) or ""
		return name, `x{math.floor(reward.RewardValue)}`
	end

	if reward.RewardType == Enums.RewardType.Unit then
		local unitId = math.floor(reward.RewardValue)
		local name = UnitData.getLocalizedName(unitId, player) or ""
		return name, `x{RewardGrantUtil.unitRewardAmount()}`
	end

	warn(`[AreaEntryUIController] RewardDataSheet.Id({rewardId}) RewardType 을 표시할 수 없습니다.`)
	return "", ""
end

local function panelCrownMetrics(iconSize: number): (number, number)
	local crownSize = math.clamp(math.floor(iconSize * 0.34), 12, 28)
	local lift = math.max(0, crownSize - 2)
	return crownSize, lift
end

local function syncAreaBossCrown(iconHost: GuiObject, showCrown: boolean)
	local iconSide = math.max(1, iconHost.Size.X.Offset)
	local crownSize, crownLift = panelCrownMetrics(iconSide)
	local crown = iconHost:FindFirstChild("Crown")
	if crown ~= nil and crown:IsA("ImageLabel") then
		crown.Visible = showCrown
		crown.AnchorPoint = Vector2.new(0.5, 1)
		crown.Position = UDim2.new(0.5, 0, 0, 2)
		crown.Size = UDim2.fromOffset(crownSize, crownSize)
		crown.ZIndex = 6
	end
	local rewardBody = iconHost.Parent
	local bodyPadding = if rewardBody ~= nil then rewardBody:FindFirstChild("RewardBodyPadding") else nil
	if bodyPadding ~= nil and bodyPadding:IsA("UIPadding") then
		bodyPadding.PaddingTop = UDim.new(0, if showCrown then crownLift else 0)
	end
	if showCrown then
		local stroke = iconHost:FindFirstChildOfClass("UIStroke")
		if stroke ~= nil then
			stroke.Color = BOSS_STROKE_COLOR
			stroke.Thickness = 2.5
		end
	end
end

local function placeClearRewardCount(count: TextLabel, badge: ImageLabel?, showFragmentBadge: boolean)
	local badgeWidth = if badge ~= nil then badge.Size.X.Offset else 0
	if showFragmentBadge and badgeWidth > 0 then
		count.Position = UDim2.new(1, -(4 + badgeWidth), 1, -2)
		count.Size = UDim2.fromOffset(math.max(28, 64 - badgeWidth), 18)
	else
		count.Position = UDim2.new(1, -4, 1, -2)
		count.Size = UDim2.fromOffset(64, 18)
	end
end

local function stageFirstClearId(areaId: number, stage: number): number
	local entry = if stage > 0 then AreaStageData.getStage(areaId, stage) else nil
	if entry == nil then
		return 0
	end
	return math.floor(entry.FirstClearReward)
end

local function fillRewardCard(
	panel: Frame,
	_player: Player?,
	rewardId: number,
	claimed: boolean,
	nameText: string,
	amountText: string,
	noteText: string,
	amountColor: Color3,
	showCrown: boolean,
	showFragmentBadge: boolean
)
	local title = panel:FindFirstChild("Title")
	local rewardName = panel:FindFirstChild("RewardName", true)
	local amount = panel:FindFirstChild("Amount", true)
	local grantNote = panel:FindFirstChild("GrantNote", true)
	local iconHost = panel:FindFirstChild("IconHost", true)
	local icon = if iconHost ~= nil then iconHost:FindFirstChild("Icon", true) else nil
	local count = if iconHost ~= nil then iconHost:FindFirstChild("Count") else nil
	local fragmentBadge = if iconHost ~= nil then iconHost:FindFirstChild("FragmentBadge") else nil
	local stroke = if iconHost ~= nil then iconHost:FindFirstChildOfClass("UIStroke") else nil
	if title ~= nil and title:IsA("TextLabel") then
		title.Visible = false
		title.Text = ""
	end
	if icon ~= nil and icon:IsA("ImageLabel") then
		if rewardId > 0 then
			applyClearRewardIcon(icon, stroke, rewardId)
		elseif panel.Name == GOLD_REWARD_NAME then
			local applied = ItemIconUtil.apply(icon, Constants.ItemId.Gold)
			icon.ScaleType = Enum.ScaleType.Fit
			icon.ImageTransparency = if applied then 0 else 1
			if stroke ~= nil then
				stroke.Color = COLOR_GOLD
				stroke.Thickness = 2
			end
		else
			ItemIconUtil.clear(icon)
			icon.ImageTransparency = 1
		end
	end
	if rewardName ~= nil and rewardName:IsA("TextLabel") then
		rewardName.Text = nameText
	end
	if amount ~= nil and amount:IsA("TextLabel") then
		amount.Text = amountText
		amount.Visible = amountText ~= ""
		amount.TextColor3 = amountColor
	end
	if fragmentBadge ~= nil and fragmentBadge:IsA("ImageLabel") then
		fragmentBadge.Visible = showFragmentBadge
	end
	if count ~= nil and count:IsA("TextLabel") then
		count.Text = ""
		count.Visible = false
	end
	if grantNote ~= nil and grantNote:IsA("TextLabel") then
		grantNote.Text = noteText
	end
	if iconHost ~= nil and iconHost:IsA("GuiObject") then
		setClaimOverlay(iconHost, claimed)
		syncAreaBossCrown(iconHost, showCrown)
	end
end

local function refreshAreaClearReward()
	local refs = uiRefs
	local areaId = currentAreaId
	if refs == nil or areaId == nil then
		return
	end

	local host = refs.StageGrid.Parent
	if host == nil then
		return
	end

	local wide = isNormalLayout(areaId)
	local staleBoss = host:FindFirstChild(AREA_BOSS_REWARD_NAME)
	if staleBoss ~= nil then
		staleBoss:Destroy()
	end
	local gold = ensureAreaClearReward(host, GOLD_REWARD_NAME)
	local firstClear = ensureAreaClearReward(host, CLEAR_REWARD_NAME)
	gold.Visible = false
	firstClear.Visible = false
	if not wide then
		return
	end

	local player = Players.LocalPlayer
	local playerData = PlayerDataController.get()
	local stageEntry = if selectedStage > 0 then AreaStageData.getStage(areaId, selectedStage) else nil
	local keys = LocalizationKeys.UI.AreaEntry
	if stageEntry ~= nil and player ~= nil then
		gold.Visible = true
		fillRewardCard(
			gold,
			player,
			0,
			false,
			Localization.getTextAsync(keys.StageClearGold, player),
			`+{CurrencyUtil.format(stageEntry.RewardGold)}`,
			Localization.getTextAsync(keys.OrbGrant, player),
			COLOR_GOLD,
			false,
			false
		)
	end

	local rewardId = stageFirstClearId(areaId, selectedStage)
	local reward = if rewardId > 0 then RewardData.getReward(rewardId) else nil
	-- 수령 기록은 현재 지역과 선택한 스테이지입니다. 보유 유닛만으로 수령 완료로 보지 않습니다.
	local claimed = rewardId > 0
		and selectedStage > 0
		and playerData ~= nil
		and PlayerDataSchema.IsStageCleared(playerData, PlayerDataSchema.areaKey(areaId), selectedStage)
	local fragmentAmount = RewardGrantUtil.duplicateUnitFragmentAmount()
	local nameText = ""
	local countText = ""
	local showFragmentBadge = false
	if reward ~= nil and player ~= nil then
		nameText, countText = clearRewardText(rewardId, player)
		if reward.RewardType == Enums.RewardType.Unit and not claimed and playerData ~= nil then
			local unitId = math.floor(reward.RewardValue)
			if DeckRules.ownsUnit(playerData, unitId) then
				countText = `x{fragmentAmount}`
				showFragmentBadge = true
			end
		end
	end
	if rewardId > 0 and player ~= nil then
		firstClear.Visible = true
		local note = if claimed
			then Localization.getTextAsync(keys.FirstClearClaimed, player)
			else Localization.getTextAsync(keys.FirstClearGrant, player)
		if nameText == "" then
			nameText = Localization.getTextAsync(keys.FirstClearReward, player)
		end
		fillRewardCard(firstClear, player, rewardId, claimed, nameText, countText, note, COLOR_TEXT, false, showFragmentBadge)
	end
end

local function layoutAreaClearReward(panel: Frame, clearWidth: number, panelHeight: number, compact: boolean, showTitle: boolean)
	local pad = 8
	local padding = panel:FindFirstChildOfClass("UIPadding")
	if padding ~= nil then
		local padDim = UDim.new(0, pad)
		padding.PaddingTop = padDim
		padding.PaddingBottom = padDim
		padding.PaddingLeft = padDim
		padding.PaddingRight = padDim
	end

	local titleHeight = if showTitle then (if compact then 20 else 22) else 0
	local nameHeight = 20
	local amountHeight = 20
	local grantHeight = 20
	local title = panel:FindFirstChild("Title")
	if title ~= nil and title:IsA("TextLabel") then
		title.Visible = showTitle
		title.Size = UDim2.new(1, 0, 0, titleHeight)
		if showTitle then
			styleClearText(title, 18, false)
			title.TextTruncate = Enum.TextTruncate.AtEnd
		end
	end

	local innerWidth = math.max(1, clearWidth - (pad * 2))
	local titleGap = if showTitle then 4 else 0
	local bodyHeight = math.max(1, panelHeight - (pad * 2) - titleHeight - titleGap)
	local iconSide = math.clamp(bodyHeight, 36, if compact then 52 else 60)
	local textWidth = math.max(40, innerWidth - iconSide - 10)
	local rewardBody = panel:FindFirstChild("RewardBody")
	if rewardBody ~= nil and rewardBody:IsA("GuiObject") then
		rewardBody.Size = UDim2.fromOffset(innerWidth, bodyHeight)
	end
	local iconHost = panel:FindFirstChild("IconHost", true)
	if iconHost ~= nil and iconHost:IsA("GuiObject") then
		iconHost.Size = UDim2.fromOffset(iconSide, iconSide)
	end
	local textColumn = if rewardBody ~= nil then rewardBody:FindFirstChild("TextColumn") else nil
	if textColumn ~= nil and textColumn:IsA("GuiObject") then
		textColumn.Size = UDim2.fromOffset(textWidth, math.max(iconSide, nameHeight + amountHeight + grantHeight))
	end
	local rewardName = panel:FindFirstChild("RewardName", true)
	if rewardName ~= nil and rewardName:IsA("TextLabel") then
		rewardName.Size = UDim2.fromOffset(textWidth, nameHeight)
		styleClearText(rewardName, 18, false)
		rewardName.TextXAlignment = Enum.TextXAlignment.Left
		rewardName.TextTruncate = Enum.TextTruncate.AtEnd
	end
	local amount = panel:FindFirstChild("Amount", true)
	if amount ~= nil and amount:IsA("TextLabel") then
		amount.Size = UDim2.fromOffset(textWidth, amountHeight)
		styleClearText(amount, 18, false)
		amount.TextXAlignment = Enum.TextXAlignment.Left
		if panel.Name == GOLD_REWARD_NAME then
			amount.TextColor3 = COLOR_GOLD
		end
	end
	local grant = panel:FindFirstChild("GrantNote", true)
	if grant ~= nil and grant:IsA("TextLabel") then
		grant.Size = UDim2.fromOffset(textWidth, grantHeight)
		styleClearText(grant, 18, false)
		grant.TextXAlignment = Enum.TextXAlignment.Left
		grant.TextYAlignment = Enum.TextYAlignment.Top
		grant.TextTruncate = Enum.TextTruncate.AtEnd
	end

	local fragmentBadge = if iconHost ~= nil then iconHost:FindFirstChild("FragmentBadge") else nil
	if fragmentBadge ~= nil and fragmentBadge:IsA("ImageLabel") then
		local badgeSize = math.clamp(math.floor(iconSide * 0.34), 14, 24)
		fragmentBadge.Size = UDim2.fromOffset(badgeSize, badgeSize)
		fragmentBadge.Position = UDim2.new(1, -4, 1, -2)
	end

	if iconHost ~= nil then
		local overlay = iconHost:FindFirstChild("ClaimedOverlay")
		local check = if overlay ~= nil then overlay:FindFirstChild("Check") else nil
		if check ~= nil and check:IsA("GuiObject") then
			local checkSize = math.clamp(math.floor(iconSide * 0.38), 16, 36)
			check.Size = UDim2.fromOffset(checkSize, checkSize)
		end
	end
end

local function refreshAreaRewards()
	local refs = uiRefs
	local areaId = currentAreaId
	if refs == nil or areaId == nil then
		return
	end

	local playerData = PlayerDataController.get()
	local areaKey = PlayerDataSchema.areaKey(areaId)
	local dataReady = playerData ~= nil
	for _, row in refs.AreaRewardRows do
		DailyReward.applySlot(row.Icon, row.Count, row.RewardId, false, row.Stroke, row.DefaultStrokeColor)
		local claimed = dataReady and PlayerDataSchema.IsRewardClaimed(playerData, areaKey, row.RewardIndex)
		local card = row.Icon.Parent
		if card ~= nil and card:IsA("GuiObject") then
			setClaimOverlay(card, claimed)
		end
	end

	local progress = refs.StarProgress
	local progressPlayer = Players.LocalPlayer
	if progress ~= nil and progressPlayer ~= nil then
		local label = Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.EarnedStars, progressPlayer)
		progress.RichText = true
		if not dataReady then
			progress.Text = label
		else
			local earned = AreaReward.getEarnedStarCount(playerData, areaId)
			local total = math.max(1, AreaStageData.getMaxStage(areaId)) * STAR_COUNT
			progress.Text = `{label} <font color="{STAR_YELLOW_HEX}">{earned} / {total}</font>`
		end
	end
end

local function refreshDailyRewards()
	local refs = uiRefs
	if refs == nil then
		return
	end

	local playerData = PlayerDataController.get()
	local dataReady = playerData ~= nil
	for _, cell in refs.DailyRewardCells do
		DailyReward.applySlot(cell.Icon, cell.Count, cell.RewardId, false, cell.Stroke, cell.DefaultStrokeColor)
		setClaimOverlay(cell.Frame, dataReady and DailyReward.isClaimed(playerData, cell.RewardId))
	end
end

local function scheduleDailyResetRefresh()
	if dailyResetThread ~= nil then
		pcall(task.cancel, dailyResetThread)
		dailyResetThread = nil
	end

	dailyResetThread = task.delay(TimeUtil.getSecondsUntilNextUtcMidnight(), function()
		dailyResetThread = nil
		refreshDailyRewards()
		scheduleDailyResetRefresh()
	end)
end

local function warnEnemyOnce(key: string, message: string)
	if warnedEnemyKeys[key] == true then
		return
	end
	warnedEnemyKeys[key] = true
	warn(message)
end

local function setEnemyPassive(gui: GuiObject)
	gui.Active = false
	gui.Interactable = false
	gui.Selectable = false
end

local function ensureEnemyRow(body: Frame): Frame
	local existing = body:FindFirstChild(ENEMY_ROW_NAME)
	if existing ~= nil and existing:IsA("Frame") then
		existing.LayoutOrder = 3
		return existing
	end

	local row = Instance.new("Frame")
	row.Name = ENEMY_ROW_NAME
	row.BackgroundTransparency = 1
	row.BorderSizePixel = 0
	row.Size = UDim2.new(1, 0, 0, ENEMY_ICON_MAX)
	row.LayoutOrder = 3
	row.ClipsDescendants = false
	setEnemyPassive(row)
	row.Parent = body

	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Bottom
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 2)
	list.Parent = row
	return row
end

local function clearEnemySlots(row: Frame)
	for _, child in row:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

local function applyEnemyCrown(crown: ImageLabel)
	local applied = ItemIconUtil.apply(crown, BossRules.IconItemId)
	crown.ImageTransparency = if applied then 0 else 1
	if not applied then
		warnEnemyOnce(
			"boss-crown",
			`[AreaEntryUIController] 보스 왕관 아이템 아이콘({BossRules.IconItemId}) 적용에 실패했습니다.`
		)
	end
end

local function enemyStrokeColor(areaId: number, stage: number, slot: StageEnemyPreview.EnemySlot): Color3
	if slot.IsBoss then
		return BOSS_STROKE_COLOR
	end

	local gradeColor = UnitTemplateUtil.getUnitGradeColor(slot.UnitId)
	if gradeColor == nil then
		warnEnemyOnce(
			`grade-{slot.UnitId}`,
			`[AreaEntryUIController] 지역 {areaId} 스테이지 {stage} 유닛 {slot.UnitId} 등급색을 찾지 못했습니다.`
		)
		return COLOR_PURPLE
	end

	return gradeColor
end

local function enemyLevelText(player: Player?, level: number): string
	if level <= 0 or player == nil then
		return ""
	end
	return Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.EnemyLevel, player, { level = level })
end

local function ensureEnemyCaption(parent: Instance, name: string): TextLabel
	local existing = parent:FindFirstChild(name)
	if existing ~= nil and existing:IsA("TextLabel") then
		return existing
	end
	local label = TextLabelUtil.create()
	label.Name = name
	label.BackgroundColor3 = Color3.new(0, 0, 0)
	label.BackgroundTransparency = 0.35
	label.BorderSizePixel = 0
	label.FontFace = CLEAR_FONT_BLACK
	label.Text = ""
	label.TextColor3 = COLOR_TEXT
	label.TextScaled = false
	label.TextWrapped = false
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.AutoLocalize = false
	label.Active = false
	label.ZIndex = 6
	label.Parent = parent
	local stroke = Instance.new("UIStroke")
	stroke.Name = "TextStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Color = Color3.new(0, 0, 0)
	stroke.Thickness = 1
	stroke.Parent = label
	MintTextStyle.showOnDark(label)
	return label
end

local function roundCaption(label: TextLabel, cornerName: string, radius: number)
	local corner = label:FindFirstChild(cornerName)
	if corner == nil or not corner:IsA("UICorner") then
		local created = Instance.new("UICorner")
		created.Name = cornerName
		created.Parent = label
		corner = created
	end
	if corner ~= nil and corner:IsA("UICorner") then
		corner.CornerRadius = UDim.new(0, radius)
	end
	label.ClipsDescendants = true
end

local function enemyCaption(slot: Instance, name: string): TextLabel?
	local portrait = slot:FindFirstChild("Portrait")
	local found = if portrait ~= nil then portrait:FindFirstChild(name) else nil
	if found == nil then
		found = slot:FindFirstChild(name)
	end
	if found ~= nil and found:IsA("TextLabel") then
		return found
	end
	return nil
end

-- 배지가 슬롯 라운드와 테두리 안쪽에 남도록 띄울 간격입니다.
local function enemyCaptionInset(strokeThickness: number, cornerRadius: number): number
	return math.max(2, math.ceil(strokeThickness), math.ceil(cornerRadius * 0.35))
end

local function layoutEnemySlotChrome(slot: GuiObject, icon: number)
	local isBoss = string.sub(slot.Name, 1, 5) == "Boss_"
	local portrait = slot:FindFirstChild("Portrait")
	local cornerRadius = 4
	local strokeThickness = if isBoss then 2.5 else 1.5
	if portrait ~= nil and portrait:IsA("ImageLabel") then
		portrait.ClipsDescendants = true
		local corner = portrait:FindFirstChildOfClass("UICorner")
		if corner ~= nil then
			cornerRadius = corner.CornerRadius.Offset
		end
		local portraitStroke = portrait:FindFirstChild("PortraitStroke")
		if portraitStroke ~= nil and portraitStroke:IsA("UIStroke") then
			strokeThickness = portraitStroke.Thickness
		end
	end

	local inset = enemyCaptionInset(strokeThickness, cornerRadius)
	local crownSize = math.clamp(math.floor(icon * 0.32), 12, 22)
	local crown = slot:FindFirstChild("Crown")
	if crown ~= nil and crown:IsA("ImageLabel") then
		crown.AnchorPoint = Vector2.new(0, 0)
		crown.Position = UDim2.fromOffset(inset, inset)
		crown.Size = UDim2.fromOffset(crownSize, crownSize)
	end

	local level = enemyCaption(slot, "Level")
	if level ~= nil then
		-- 외곽선 안쪽 면에 하단을 붙입니다. 선 두께의 절반이 슬롯 안쪽으로 그려집니다.
		local edgeInset = math.max(1, math.ceil(strokeThickness / 2))
		local sideInset = edgeInset
		if cornerRadius > edgeInset then
			local remaining = cornerRadius - edgeInset
			local cut = cornerRadius - math.sqrt(math.max(0, cornerRadius * cornerRadius - remaining * remaining))
			sideInset = math.max(edgeInset, math.ceil(cut))
		end
		local inner = math.max(1, icon - (sideInset * 2))
		local barHeight = math.min(inner, math.clamp(math.floor(icon * 0.2), 12, 18))
		local barRadius = math.min(math.floor(barHeight * 0.45), math.max(2, cornerRadius - edgeInset))
		level.AnchorPoint = Vector2.new(0.5, 1)
		level.Position = UDim2.new(0.5, 0, 1, -edgeInset)
		level.Size = UDim2.fromOffset(inner, barHeight)
		level.TextSize = math.clamp(barHeight - 4, 10, 14)
		level.BackgroundTransparency = 0.5
		roundCaption(level, "LevelCorner", barRadius)
	end

	local bossMark = enemyCaption(slot, "BossMark")
	if bossMark ~= nil then
		local inner = math.max(1, icon - (inset * 2))
		local badgeHeight = math.min(inner, math.clamp(math.floor(icon * 0.22), 12, 16))
		local badgeWidth = math.max(1, math.min(math.floor(icon * 0.46), inner - crownSize - 4))
		local badgeRadius = math.min(math.floor(badgeHeight * 0.45), math.max(2, cornerRadius - inset))
		bossMark.AnchorPoint = Vector2.new(1, 0)
		bossMark.Position = UDim2.new(1, -inset, 0, inset)
		bossMark.Size = UDim2.fromOffset(badgeWidth, badgeHeight)
		bossMark.TextSize = math.clamp(badgeHeight - 2, 10, 14)
		roundCaption(bossMark, "BossMarkCorner", badgeRadius)
	end
end

local function createEnemySlot(
	row: Frame,
	areaId: number,
	stage: number,
	slot: StageEnemyPreview.EnemySlot,
	index: number,
	level: number
)
	local host = Instance.new("Frame")
	host.Name = if slot.IsBoss then `Boss_{index}` else `Unit_{index}`
	host.BackgroundTransparency = 1
	host.BorderSizePixel = 0
	host.LayoutOrder = index
	host.Size = UDim2.fromOffset(ENEMY_ICON_MAX, ENEMY_ICON_MAX)
	host.ClipsDescendants = false
	setEnemyPassive(host)
	host.Parent = row

	local portrait = Instance.new("ImageLabel")
	portrait.Name = "Portrait"
	portrait.AnchorPoint = Vector2.new(0.5, 1)
	portrait.Position = UDim2.new(0.5, 0, 1, 0)
	portrait.Size = UDim2.fromScale(1, 1)
	portrait.BackgroundColor3 = COLOR_INK
	portrait.BackgroundTransparency = 0
	portrait.BorderSizePixel = 0
	portrait.ScaleType = Enum.ScaleType.Crop
	portrait.ZIndex = 2
	portrait.ClipsDescendants = true
	setEnemyPassive(portrait)
	portrait.Parent = host

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = portrait

	local stroke = Instance.new("UIStroke")
	stroke.Name = "PortraitStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Thickness = 1.5
	stroke.Color = enemyStrokeColor(areaId, stage, slot)
	stroke.Parent = portrait

	local applied = UnitIconUtil.apply(portrait, slot.UnitId)
	if applied then
		UnitIconUtil.useContentRect(portrait)
		portrait.ScaleType = Enum.ScaleType.Crop
		portrait.ImageTransparency = 0
	else
		portrait.ImageTransparency = 1
		warnEnemyOnce(
			`icon-{slot.UnitId}`,
			`[AreaEntryUIController] 지역 {areaId} 스테이지 {stage} 유닛 {slot.UnitId} 초상화를 적용하지 못했습니다.`
		)
	end

	local player = Players.LocalPlayer
	local levelLabel = ensureEnemyCaption(portrait, "Level")
	levelLabel.Text = enemyLevelText(player, level)
	levelLabel.Visible = levelLabel.Text ~= ""
	levelLabel.AnchorPoint = Vector2.new(0.5, 1)
	levelLabel.Position = UDim2.new(0.5, 0, 1, -1)
	levelLabel.Size = UDim2.new(1, -8, 0.2, 0)
	levelLabel.BackgroundTransparency = 0.5
	levelLabel.ZIndex = 6
	roundCaption(levelLabel, "LevelCorner", 4)

	if not slot.IsBoss then
		local staleBoss = portrait:FindFirstChild("BossMark")
		if staleBoss ~= nil then
			staleBoss:Destroy()
		end
		local staleCrown = host:FindFirstChild("Crown")
		if staleCrown ~= nil then
			staleCrown:Destroy()
		end
		return
	end

	local bossMark = ensureEnemyCaption(portrait, "BossMark")
	bossMark.Text = if player ~= nil then Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.BossMark, player) else "BOSS"
	bossMark.Visible = true
	bossMark.TextColor3 = COLOR_GOLD
	bossMark.AnchorPoint = Vector2.new(1, 0)
	bossMark.Position = UDim2.new(1, -4, 0, 4)
	bossMark.ZIndex = 6
	roundCaption(bossMark, "BossMarkCorner", 4)

	local crown = Instance.new("ImageLabel")
	crown.Name = "Crown"
	crown.BackgroundTransparency = 1
	crown.BorderSizePixel = 0
	crown.AnchorPoint = Vector2.new(0, 0)
	crown.Position = UDim2.fromOffset(2, 2)
	crown.Size = UDim2.fromScale(0.34, 0.34)
	crown.ScaleType = Enum.ScaleType.Fit
	crown.ZIndex = 5
	setEnemyPassive(crown)
	crown.Parent = host
	applyEnemyCrown(crown)
end

local function formatSummonUnits(summons: { { UnitId: number, Level: number } }): string
	local parts = table.create(#summons)
	for index, summon in summons do
		parts[index] = `({summon.UnitId}:{summon.Level})`
	end
	return table.concat(parts, ";")
end

local function applyCellEnemies(frame: Frame, areaId: number, stage: number)
	local body = frame:FindFirstChild("Body")
	if body == nil or not body:IsA("Frame") then
		warnEnemyOnce(`body-{areaId}-{stage}`, `[AreaEntryUIController] 스테이지 {stage} 카드 Body 를 찾지 못했습니다.`)
		return
	end

	if isNormalLayout(areaId) then
		local existing = body:FindFirstChild(ENEMY_ROW_NAME)
		if existing ~= nil and existing:IsA("Frame") then
			clearEnemySlots(existing)
			existing.Visible = false
			existing.Size = UDim2.fromOffset(0, 0)
		end
		return
	end

	local row = ensureEnemyRow(body)
	row.Visible = true
	clearEnemySlots(row)

	local entry = AreaStageData.getStage(areaId, stage)
	if entry == nil then
		warnEnemyOnce(
			`stage-{areaId}-{stage}`,
			`[AreaEntryUIController] 지역 {areaId} 스테이지 {stage} 데이터를 찾지 못했습니다.`
		)
	end
	local slots = if entry == nil
		then StageEnemyPreview.build(nil)
		else StageEnemyPreview.build({
			BossId = entry.BossId,
			SummonUnits = AreaStageData.getSummonUnitIds(entry),
		})
	local shown = table.create(#slots)
	local normalShown = 0
	for _, slot in slots do
		if slot.IsBoss then
			table.insert(shown, slot)
		elseif normalShown < MAX_NORMAL_ENEMIES then
			normalShown += 1
			table.insert(shown, slot)
		end
	end
	if #shown < #slots and entry ~= nil then
		warnEnemyOnce(
			`overflow-{areaId}-{stage}`,
			`[AreaEntryUIController] 지역 {areaId} 스테이지 {stage} 출현 표시가 보스 1개와 일반 {MAX_NORMAL_ENEMIES}종을 넘습니다. BossId={entry.BossId}, SummonUnits={formatSummonUnits(entry.SummonUnits)}`
		)
	end

	for index, slot in shown do
		local level = 0
		if entry ~= nil then
			level = if slot.IsBoss then entry.TowerTier else (AreaStageData.getSummonLevel(entry, slot.UnitId) or 0)
		end
		createEnemySlot(row, areaId, stage, slot, index, level)
	end
end

local function countEnemySlots(row: Frame): number
	local count = 0
	for _, child in row:GetChildren() do
		if child:IsA("GuiObject") then
			count += 1
		end
	end
	return count
end

local function enemyIconSize(cellWidth: number, bodyPadX: number, iconGap: number, slotCount: number, maxSize: number): number
	local slots = math.max(DESIGN_ENEMY_SLOTS, slotCount)
	local budget = cellWidth - (bodyPadX * 2) - (iconGap * math.max(0, slots - 1))
	return math.clamp(math.floor(budget / slots), 1, maxSize)
end

local function bossIconSize(iconSize: number): number
	return math.max(iconSize + 1, math.floor(iconSize * BOSS_ICON_SCALE + 0.5))
end

local function enemyCrownMetrics(iconSize: number): (number, number, number)
	local crownSize = math.max(6, math.floor(iconSize * 0.42))
	local crownOverlap = 2
	local crownLift = math.max(0, crownSize - crownOverlap)
	return crownSize, crownOverlap, crownLift
end

local function layoutEnemyRow(row: Frame, iconSize: number, iconGap: number, rowHeight: number)
	row.Size = UDim2.new(1, 0, 0, rowHeight)
	local list = row:FindFirstChildOfClass("UIListLayout")
	if list ~= nil then
		list.Padding = UDim.new(0, iconGap)
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.VerticalAlignment = Enum.VerticalAlignment.Center
	end

	local crownSize, crownOverlap = enemyCrownMetrics(bossIconSize(iconSize))
	for _, slot in row:GetChildren() do
		if slot:IsA("GuiObject") then
			local isBoss = string.sub(slot.Name, 1, 5) == "Boss_"
			local slotSize = if isBoss then bossIconSize(iconSize) else iconSize
			slot.Size = UDim2.fromOffset(slotSize, slotSize)
			local portrait = slot:FindFirstChild("Portrait")
			if portrait ~= nil and portrait:IsA("ImageLabel") then
				local corner = portrait:FindFirstChildOfClass("UICorner")
				if corner ~= nil then
					corner.CornerRadius = UDim.new(0, math.max(3, math.floor(slotSize * 0.22)))
				end
				local stroke = portrait:FindFirstChild("PortraitStroke")
				if stroke ~= nil and stroke:IsA("UIStroke") then
					stroke.Thickness = if slotSize < 24 then 1 else 1.5
				end
			end
			local crown = slot:FindFirstChild("Crown")
			if crown ~= nil and crown:IsA("ImageLabel") then
				crown.AnchorPoint = Vector2.new(0.5, 1)
				crown.Position = UDim2.new(0.5, 0, 0, crownOverlap)
				crown.Size = UDim2.fromOffset(crownSize, crownSize)
			end
		end
	end
end

local function ensureStageColumn(stageHost: Instance, grid: Frame): Frame
	local column = stageHost:FindFirstChild(STAGE_COLUMN_NAME)
	if column == nil or not column:IsA("Frame") then
		local created = Instance.new("Frame")
		created.Name = STAGE_COLUMN_NAME
		created.BackgroundTransparency = 1
		created.BorderSizePixel = 0
		created.Parent = stageHost
		column = created
	end
	column.LayoutOrder = 1
	column.ClipsDescendants = false
	column.AutomaticSize = Enum.AutomaticSize.None
	local list = column:FindFirstChild("StageColumnLayout")
	if list == nil or not list:IsA("UIListLayout") then
		local created = Instance.new("UIListLayout")
		created.Name = "StageColumnLayout"
		created.Parent = column
		list = created
	end
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Left
	list.VerticalAlignment = Enum.VerticalAlignment.Top
	list.VerticalFlex = Enum.UIFlexAlignment.None
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Wraps = false
	if grid.Parent ~= column then
		grid.Parent = column
	end
	grid.LayoutOrder = 1
	local strayReward = stageHost:FindFirstChild(CLEAR_REWARD_NAME)
	if strayReward == nil then
		strayReward = stageHost:FindFirstChild("AreaClearReward")
	end
	if strayReward ~= nil and strayReward.Parent ~= column then
		strayReward.Parent = column
	end
	return column
end

local function ensureEnemyPanel(stageHost: Instance): Frame
	local panel = stageHost:FindFirstChild(ENEMY_PANEL_NAME)
	if panel == nil or not panel:IsA("Frame") then
		local created = Instance.new("Frame")
		created.Name = ENEMY_PANEL_NAME
		created.BorderSizePixel = 0
		created.Parent = stageHost
		panel = created
	end
	panel.LayoutOrder = 2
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
		title = ensureClearLabel(panel, "Title", 1)
	end
	title.LayoutOrder = 1
	title.TextXAlignment = Enum.TextXAlignment.Center
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.TextWrapped = false

	local grid = panel:FindFirstChild(ENEMY_GRID_NAME)
	if grid == nil or not grid:IsA("Frame") then
		local createdGrid = Instance.new("Frame")
		createdGrid.Name = ENEMY_GRID_NAME
		createdGrid.BackgroundTransparency = 1
		createdGrid.BorderSizePixel = 0
		createdGrid.Parent = panel
		grid = createdGrid
	end
	grid.LayoutOrder = 2
	grid.BackgroundTransparency = 1
	grid.ClipsDescendants = false
	grid.AutomaticSize = Enum.AutomaticSize.None
	setEnemyPassive(grid)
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

local function stageHostOf(grid: Frame): Instance?
	local parent = grid.Parent
	if parent ~= nil and parent.Name == STAGE_COLUMN_NAME then
		return parent.Parent
	end
	return parent
end

local function collectStageEnemies(areaId: number, stage: number): { StageEnemyPreview.EnemySlot }
	local entry = AreaStageData.getStage(areaId, stage)
	if entry == nil then
		warnEnemyOnce(
			`stage-{areaId}-{stage}`,
			`[AreaEntryUIController] 지역 {areaId} 스테이지 {stage} 데이터를 찾지 못했습니다.`
		)
		return {}
	end

	return StageEnemyPreview.build({
		BossId = entry.BossId,
		SummonUnits = AreaStageData.getSummonUnitIds(entry),
	})
end

local function layoutEnemyPanel(panel: Frame, compact: boolean)
	local width = panel.Size.X.Offset
	local height = panel.Size.Y.Offset
	if width < 2 or height < 2 then
		return
	end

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
	local title = panel:FindFirstChild("Title")
	if title ~= nil and title:IsA("TextLabel") then
		title.Size = UDim2.new(1, 0, 0, titleHeight)
		styleClearText(title, if compact then 15 else 18, false)
		title.TextXAlignment = Enum.TextXAlignment.Center
		title.TextTruncate = Enum.TextTruncate.AtEnd
	end
	local list = panel:FindFirstChild("EnemyPanelLayout")
	if list ~= nil and list:IsA("UIListLayout") then
		list.Padding = UDim.new(0, titleGap)
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.VerticalAlignment = Enum.VerticalAlignment.Top
	end

	local grid = panel:FindFirstChild(ENEMY_GRID_NAME)
	if grid == nil or not grid:IsA("Frame") then
		return
	end
	local gridWidth = math.max(1, width - (pad * 2))
	local gridHeight = math.max(1, height - (pad * 2) - titleHeight - titleGap)
	local gap = if compact then 6 else 8

	local slots: { Frame } = {}
	local function collectSlot(child: Instance)
		if child:IsA("Frame") and (string.sub(child.Name, 1, 5) == "Boss_" or string.sub(child.Name, 1, 5) == "Unit_") then
			table.insert(slots, child)
		end
	end
	for _, child in grid:GetChildren() do
		collectSlot(child)
		if child.Name == "EnemyLine" then
			for _, nested in child:GetChildren() do
				collectSlot(nested)
			end
		end
	end
	table.sort(slots, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for _, slot in slots do
		slot.Parent = grid
	end
	for _, child in grid:GetChildren() do
		if child.Name == "EnemyLine" then
			child:Destroy()
		end
	end

	local columns = StageEnemyPreview.columnCount(#slots)
	local usedRows = if #slots == 0 then 0 else math.ceil(#slots / columns)
	local icon = math.max(1, math.floor((gridWidth - (gap * (columns - 1))) / columns))
	if usedRows > 0 then
		local byHeight = math.floor((gridHeight - (gap * (usedRows - 1))) / usedRows)
		icon = math.max(1, math.min(icon, byHeight))
	end
	local cellHeight = icon
	local gridLayout = grid:FindFirstChild("EnemyGridLayout")
	if gridLayout ~= nil and gridLayout:IsA("UIListLayout") then
		gridLayout.Padding = UDim.new(0, gap)
		gridLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		gridLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	end
	grid.Size = UDim2.fromOffset(gridWidth, if usedRows == 0 then 0 else (usedRows * cellHeight) + (gap * (usedRows - 1)))
	if usedRows == 0 then
		return
	end

	for rowIndex = 1, usedRows do
		local row = Instance.new("Frame")
		row.Name = "EnemyLine"
		row.BackgroundTransparency = 1
		row.BorderSizePixel = 0
		row.LayoutOrder = rowIndex
		row.Size = UDim2.fromOffset(gridWidth, cellHeight)
		row.Parent = grid
		local rowList = Instance.new("UIListLayout")
		rowList.FillDirection = Enum.FillDirection.Horizontal
		rowList.HorizontalAlignment = Enum.HorizontalAlignment.Center
		rowList.VerticalAlignment = Enum.VerticalAlignment.Center
		rowList.SortOrder = Enum.SortOrder.LayoutOrder
		rowList.Padding = UDim.new(0, gap)
		rowList.Parent = row

		for column = 1, columns do
			local slot = slots[(rowIndex - 1) * columns + column]
			if slot == nil then
				break
			end
			slot.Parent = row
			slot.Size = UDim2.fromOffset(icon, icon)
			local portrait = slot:FindFirstChild("Portrait")
			if portrait ~= nil and portrait:IsA("ImageLabel") then
				portrait.AnchorPoint = Vector2.new(0.5, 0.5)
				portrait.Position = UDim2.fromScale(0.5, 0.5)
				portrait.Size = UDim2.fromOffset(icon, icon)
				local corner = portrait:FindFirstChildOfClass("UICorner")
				if corner ~= nil then
					corner.CornerRadius = UDim.new(0, math.max(4, math.floor(icon * 0.16)))
				end
				local portraitStroke = portrait:FindFirstChild("PortraitStroke")
				if portraitStroke ~= nil and portraitStroke:IsA("UIStroke") then
					local isBoss = string.sub(slot.Name, 1, 5) == "Boss_"
					portraitStroke.Thickness = if isBoss then 2.5 else 1.5
					portraitStroke.Color = if isBoss then BOSS_STROKE_COLOR else portraitStroke.Color
				end
			end
			layoutEnemySlotChrome(slot, icon)
		end
	end
end

local function refreshStageEnemies()
	local refs = uiRefs
	local areaId = currentAreaId
	if refs == nil then
		return
	end
	local host = stageHostOf(refs.StageGrid)
	if host == nil then
		return
	end

	local panel = ensureEnemyPanel(host)
	local showPanel = isNormalLayout(areaId)
	panel.Visible = showPanel
	local grid = panel:FindFirstChild(ENEMY_GRID_NAME)
	if grid == nil or not grid:IsA("Frame") then
		return
	end
	clearEnemySlots(grid)
	local title = panel:FindFirstChild("Title")
	if not showPanel then
		if title ~= nil and title:IsA("TextLabel") then
			title.Text = ""
		end
		return
	end

	local player = Players.LocalPlayer
	local stage = selectedStage
	if areaId == nil or stage <= 0 or player == nil then
		if title ~= nil and title:IsA("TextLabel") then
			title.Text = ""
		end
		return
	end

	if title ~= nil and title:IsA("TextLabel") then
		title.Text = Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.StageEnemies, player, {
			stage = stage,
		})
	end

	local slots = collectStageEnemies(areaId, stage)
	local entry = AreaStageData.getStage(areaId, stage)
	for index, slot in slots do
		local level = if entry == nil
			then 0
			elseif slot.IsBoss then entry.TowerTier
			else (AreaStageData.getSummonLevel(entry, slot.UnitId) or 0)
		createEnemySlot(grid, areaId, stage, slot, index, level)
	end
	layoutEnemyPanel(panel, entryLayoutCompact)
end

local function applyCellStars(cell: StageCellRefs, areaId: number, playerData: PlayerData?)
	local areaKey = PlayerDataSchema.areaKey(areaId)
	for starIndex, star in cell.Stars do
		local earned = PlayerDataSchema.IsStarEarned(playerData, areaKey, cell.Stage, starIndex)
		applyItemIcon(star, if earned then ITEM_ID_STAR_EARNED else ITEM_ID_STAR_UNEARNED, `Star{starIndex}`)
	end
end

local function applyCellAccess(cell: StageCellRefs, isEnterable: boolean)
	cell.IsEnterable = isEnterable
	cell.Frame.Active = isEnterable
	cell.Frame.Selectable = isEnterable
	cell.Frame.BackgroundColor3 = if isEnterable then cell.DefaultBackgroundColor else LOCKED_BACKGROUND
	cell.Frame.BackgroundTransparency = cell.DefaultBackgroundTransparency
	cell.StageName.TextTransparency = if isEnterable then cell.DefaultTextTransparency else 0.45
	if cell.LockIcon ~= nil then
		cell.LockIcon.Visible = not isEnterable
		if not isEnterable then
			applyItemIcon(cell.LockIcon, UIIconIds.Lock, "StageLock")
		end
	end
end

local function applyCellSelection(cell: StageCellRefs, isSelected: boolean)
	local stroke = cell.Stroke
	if stroke == nil then
		return
	end

	if isSelected and cell.IsEnterable then
		stroke.Color = SELECTED_STROKE_COLOR
		stroke.Thickness = cell.DefaultStrokeThickness or stroke.Thickness
		stroke.BorderStrokePosition = Enum.BorderStrokePosition.Inner
		return
	end

	if cell.DefaultStrokeColor ~= nil then
		stroke.Color = cell.DefaultStrokeColor
	end
	if cell.DefaultStrokeThickness ~= nil then
		stroke.Thickness = cell.DefaultStrokeThickness
	end
	stroke.BorderStrokePosition = Enum.BorderStrokePosition.Inner
end

local function applyPlayButtonState(refs: AreaEntryUIRefs, areaId: number, playerData: PlayerData?)
	local player = Players.LocalPlayer
	local canPlay = not isTeleporting and selectedStage > 0 and AreaProgress.canEnter(playerData, areaId, selectedStage)
	refs.PlayButton.Active = canPlay
	refs.PlayButton.AutoButtonColor = false
	MintTextStyle.apply(refs.PlayButton)
	refs.PlayButton.TextTransparency = if canPlay then 0 else 0.45
	refs.PlayButton.Text = Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.Enter, player)
end

local function measureEntryWidth(text: string, textSize: number): number
	local ok, bounds = pcall(TextService.GetTextSize, TextService, text, textSize, Enum.Font.GothamBlack, Vector2.new(10000, 200))
	if not ok or typeof(bounds) ~= "Vector2" then
		return textSize * math.max(utf8.len(text) or #text, 1) * 0.55
	end

	return bounds.X
end

local function titleContentWidth(title: TextLabel): number
	local width = 0
	local header = title.Parent
	local panel = if header ~= nil then header.Parent else nil
	if panel ~= nil and panel:IsA("GuiObject") and panel.Size.X.Offset > 0 then
		width = panel.Size.X.Offset
	else
		width = title.AbsoluteSize.X
	end

	local padding = title:FindFirstChildOfClass("UIPadding")
	if padding ~= nil then
		width -= padding.PaddingLeft.Offset + padding.PaddingRight.Offset
	end

	return math.max(0, width)
end

local function entryTextWidth(text: string, textSize: number): number
	return math.max(1, math.floor(measureEntryWidth(text, textSize) + textSize * 0.08 + 1))
end

local function titleGroupWidth(index: string, name: string, nameSize: number, cleared: boolean): number
	local numberSize = AreaSignStyle.numberSize(nameSize)
	local gap = AreaSignStyle.pieceGap(nameSize)
	local iconSize = if cleared then math.max(12, math.floor(nameSize * AreaSignStyle.IconScale)) else 0
	local gapCount = if cleared then 3 else 2
	return entryTextWidth(index, numberSize)
		+ entryTextWidth(AreaDisplayTextUtil.Separator, numberSize)
		+ entryTextWidth(name, nameSize)
		+ iconSize
		+ gap * gapCount
end

local function makeTitleLabel(name: string, layoutOrder: number, parent: Instance, fontFace: Font): TextLabel
	local label = TextLabelUtil.create()
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.FontFace = fontFace
	label.Text = ""
	label.AutoLocalize = false
	label.TextDirection = Enum.TextDirection.LeftToRight
	label.TextScaled = false
	label.TextWrapped = false
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextStrokeTransparency = 1
	label.AutomaticSize = Enum.AutomaticSize.None
	label.Size = UDim2.fromOffset(0, 0)
	label.Active = false
	label.LayoutOrder = layoutOrder
	label.Parent = parent
	return label
end

local function ensureAreaTitleRow(title: TextLabel): AreaTitleRow
	local existing = areaTitleRow
	if existing ~= nil and existing.Row.Parent == title then
		return existing
	end

	local row = Instance.new("Frame")
	row.Name = "AreaTitleRow"
	row.BackgroundTransparency = 1
	row.BorderSizePixel = 0
	row.AnchorPoint = Vector2.new(0.5, 0.5)
	row.Position = UDim2.fromScale(0.5, 0.5)
	row.AutomaticSize = Enum.AutomaticSize.XY
	row.Size = UDim2.fromOffset(0, 0)
	row.Active = false
	row.ZIndex = 2
	row.Visible = false
	row.Parent = title

	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 0)
	list.Parent = row

	local fontFace = title.FontFace
	local numberLabel = makeTitleLabel("AreaIndex", 1, row, fontFace)
	numberLabel.TextColor3 = ENTRY_NUMBER_COLOR
	local separatorLabel = makeTitleLabel("Separator", 2, row, fontFace)
	separatorLabel.Text = AreaDisplayTextUtil.Separator
	separatorLabel.TextColor3 = ENTRY_NUMBER_COLOR
	local nameLabel = makeTitleLabel("PlaceName", 3, row, fontFace)
	nameLabel.TextColor3 = title.TextColor3

	local icon = Instance.new("ImageLabel")
	icon.Name = "LiberationMark"
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.Size = UDim2.fromOffset(16, 16)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.Visible = false
	icon.Active = false
	icon.LayoutOrder = 4
	icon.Parent = row
	ItemIconUtil.apply(icon, AreaSignStyle.IconItemId)

	local created: AreaTitleRow = {
		Row = row,
		NumberLabel = numberLabel,
		SeparatorLabel = separatorLabel,
		NameLabel = nameLabel,
		Icon = icon,
		Index = "",
		Name = "",
		Cleared = false,
	}
	areaTitleRow = created
	return created
end

local function layoutAreaTitle(refs: AreaEntryUIRefs)
	local row = areaTitleRow
	if row == nil or row.Name == "" or row.Row.Parent ~= refs.TitleLabel then
		return
	end

	local nameSize = refs.TitleLabel.TextSize
	local available = titleContentWidth(refs.TitleLabel)
	if available >= 40 then
		while nameSize > ENTRY_MIN_TITLE_SIZE and titleGroupWidth(row.Index, row.Name, nameSize, row.Cleared) > available do
			nameSize -= 1
		end
	end

	local numberSize = AreaSignStyle.numberSize(nameSize)
	local gap = AreaSignStyle.pieceGap(nameSize)
	local list = row.Row:FindFirstChildOfClass("UIListLayout")
	if list ~= nil then
		list.Padding = UDim.new(0, gap)
	end

	local indexWidth = entryTextWidth(row.Index, numberSize)
	local separatorWidth = entryTextWidth(AreaDisplayTextUtil.Separator, numberSize)
	local nameWidth = entryTextWidth(row.Name, nameSize)
	row.NumberLabel.Text = row.Index
	row.NumberLabel.TextSize = numberSize
	row.NumberLabel.Size = UDim2.fromOffset(indexWidth, numberSize)
	row.SeparatorLabel.TextSize = numberSize
	row.SeparatorLabel.Size = UDim2.fromOffset(separatorWidth, numberSize)
	row.NameLabel.Text = row.Name
	row.NameLabel.TextSize = nameSize
	row.NameLabel.TextColor3 = refs.TitleLabel.TextColor3
	row.NameLabel.Size = UDim2.fromOffset(nameWidth, nameSize)

	local iconSize = if row.Cleared then math.max(12, math.floor(nameSize * AreaSignStyle.IconScale)) else 0
	row.Icon.Size = UDim2.fromOffset(iconSize, iconSize)
	row.Icon.Visible = row.Cleared
	row.Icon.ImageTransparency = 0
end

local function applyTitle(refs: AreaEntryUIRefs, areaId: number, player: Player)
	titleRequestId += 1
	local requestId = titleRequestId
	local lobbyId = AreaDisplayTextUtil.getLobbyAreaId(areaId)
	if lobbyId == nil then
		local fallback = AreaDisplayTextUtil.getLocalizedAreaName(areaId, player)
		if requestId ~= titleRequestId then
			return
		end
		if areaTitleRow ~= nil then
			areaTitleRow.Row.Visible = false
		end
		refs.TitleLabel.Text = fallback
		return
	end

	local playerData = PlayerDataController.get()
	local row = ensureAreaTitleRow(refs.TitleLabel)
	refs.TitleLabel.Text = ""
	if playerData == nil then
		row.Row.Visible = false
		return
	end

	local cleared = AreaDisplayTextUtil.isNightArea(areaId) or AreaLiberation.isSignCleared(playerData, lobbyId)
	local key = AreaDisplayTextUtil.getSelectableNameKey(areaId, cleared)
	local name = if key ~= nil then Localization.getTextAsync(key, player) else nil
	if requestId ~= titleRequestId then
		return
	end

	local index = AreaDisplayTextUtil.formatAreaIndex(areaId)
	if key == nil or index == nil or name == nil or name == "" or name == key then
		row.Row.Visible = false
		return
	end

	local area = AreaData.getArea(lobbyId)
	row.Index = index
	row.Name = name
	row.Cleared = cleared
	row.Icon.ImageColor3 = if area ~= nil then area.LiberationColor else Color3.new(1, 1, 1)
	row.Row.Visible = true
	layoutAreaTitle(refs)
end

local function applyConditionState(refs: AreaEntryUIRefs, areaId: number, playerData: PlayerData?)
	local areaKey = PlayerDataSchema.areaKey(areaId)
	for index, label in refs.ConditionLabels do
		local earned = selectedStage > 0 and playerData ~= nil and PlayerDataSchema.IsStarEarned(playerData, areaKey, selectedStage, index)
		label.TextTransparency = if playerData == nil then 0.35 elseif earned then 0 else 0.35
		label.TextColor3 = if earned then COLOR_MINT else COLOR_TEXT
		local star = if label.Parent ~= nil then label.Parent:FindFirstChild("Star") else nil
		if star ~= nil and star:IsA("ImageLabel") then
			applyItemIcon(star, if earned then ITEM_ID_STAR_EARNED else ITEM_ID_STAR_UNEARNED, "ConditionStar")
			star.ImageTransparency = if playerData == nil then 0.35 elseif earned then 0 else 0.35
		end
	end
end

local function styleModeTab(tab: TextButton, selected: boolean, locked: boolean)
	local label = tab:FindFirstChild("Label", true)
	local icon = tab:FindFirstChild("Icon", true)
	local lockIcon = tab:FindFirstChild("LockIcon", true)
	local stroke = tab:FindFirstChildOfClass("UIStroke")
	tab.Active = not locked
	tab.Selectable = not locked
	tab.Interactable = not locked
	tab.AutoButtonColor = false
	if locked then
		tab.BackgroundColor3 = COLOR_INK
		if label ~= nil and label:IsA("TextLabel") then
			label.TextTransparency = 0.5
			MintTextStyle.showOnDark(label)
			label.TextStrokeTransparency = 1
		end
		if icon ~= nil and icon:IsA("ImageLabel") then
			icon.ImageTransparency = 0.55
		end
		if lockIcon ~= nil and lockIcon:IsA("ImageLabel") then
			lockIcon.Visible = false
		end
		if stroke ~= nil then
			stroke.Transparency = 0.45
			stroke.Color = Color3.fromRGB(64, 56, 82)
		end
		return
	end

	tab.BackgroundColor3 = if selected then COLOR_MINT else COLOR_PURPLE
	if label ~= nil and label:IsA("TextLabel") then
		if selected then
			MintTextStyle.apply(label)
		else
			label.TextTransparency = 0
			label.TextColor3 = COLOR_TEXT
			MintTextStyle.showOnDark(label)
		end
	end
	if icon ~= nil and icon:IsA("ImageLabel") then
		icon.ImageTransparency = 0
	end
	if lockIcon ~= nil and lockIcon:IsA("ImageLabel") then
		lockIcon.Visible = false
	end
	if stroke ~= nil then
		stroke.Transparency = 0
		stroke.Color = if selected then COLOR_MINT else COLOR_PURPLE
	end
end

local function applyModeTabs(refs: AreaEntryUIRefs, areaId: number, playerData: PlayerData?)
	local normalId, nightId = AreaData.getModePair(areaId)
	local showTabs = normalId ~= nil or nightId ~= nil
	local modeBar = if refs.NormalTab ~= nil then refs.NormalTab.Parent elseif refs.NightTab ~= nil then refs.NightTab.Parent else nil
	if modeBar ~= nil and modeBar:IsA("GuiObject") then
		modeBar.Visible = showTabs
	end
	if refs.NormalTab ~= nil then
		refs.NormalTab.Visible = showTabs and normalId ~= nil
		if normalId ~= nil then
			styleModeTab(refs.NormalTab, areaId == normalId, false)
		end
	end
	if refs.NightTab ~= nil then
		refs.NightTab.Visible = showTabs
		local locked = nightId == nil or not AreaProgress.isAreaUnlocked(playerData, nightId)
		styleModeTab(refs.NightTab, nightId ~= nil and areaId == nightId, locked)
	end
end

local function applySelectionVisuals(refs: AreaEntryUIRefs)
	for _, cell in refs.Cells do
		applyCellSelection(cell, cell.Stage == selectedStage)
	end
end

local function clearGeneratedCells(refs: AreaEntryUIRefs)
	disconnectCellConnections()

	for _, child in refs.StageGrid:GetChildren() do
		if child:IsA("Frame") and child ~= refs.CellTemplate and string.sub(child.Name, 1, 10) == "StageCell_" then
			child:Destroy()
		end
	end

	table.clear(refs.Cells)
end

local function bindCellInput(cell: StageCellRefs)
	local function selectThisCell()
		if currentAreaId == nil or selectedStage == cell.Stage or not cell.IsEnterable then
			return
		end

		selectedStage = cell.Stage
		local refs = uiRefs
		local player = Players.LocalPlayer
		if refs == nil or player == nil then
			return
		end

		local playerData = PlayerDataController.get()
		applySelectionVisuals(refs)
		applyTitle(refs, currentAreaId, player)
		applyConditionState(refs, currentAreaId, playerData)
		applyPlayButtonState(refs, currentAreaId, playerData)
		refreshStageEnemies()
		refreshAreaClearReward()
		layoutEntry(refs)
	end

	table.insert(
		cellActivatedConnections,
		cell.Frame.InputBegan:Connect(function(input: InputObject)
			if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
				return
			end

			if UserInputService:GetFocusedTextBox() ~= nil then
				return
			end

			selectThisCell()
		end)
	)
end

local function buildCells(refs: AreaEntryUIRefs, areaId: number, player: Player, playerData: PlayerData?)
	local area = AreaData.getArea(areaId)
	if area == nil then
		warn(`[AreaEntryUIController] AreaDataSheet.Id({areaId}) 를 찾지 못했습니다.`)
		return
	end

	clearGeneratedCells(refs)
	refs.CellTemplate.Visible = false

	local maxStage = math.max(1, AreaStageData.getMaxStage(areaId))

	for stage = 1, maxStage do
		local frame = refs.CellTemplate:Clone()
		frame.Name = `StageCell_{stage}`
		frame.Visible = true
		frame.Active = true
		frame.LayoutOrder = stage
		frame.Parent = refs.StageGrid

		local stageName = frame:FindFirstChild("StageName", true)
		local starsContainer = frame:FindFirstChild("StarsContainer", true)
		if stageName == nil or not stageName:IsA("TextLabel") then
			frame:Destroy()
			continue
		end
		if starsContainer == nil or not starsContainer:IsA("Frame") then
			frame:Destroy()
			continue
		end

		local stars = resolveStars(starsContainer)
		if stars == nil then
			frame:Destroy()
			continue
		end

		stageName.Text = AreaDisplayTextUtil.getStageDisplayName(stage, player)

		local stroke = frame:FindFirstChildOfClass("UIStroke")
		if stroke ~= nil then
			stroke.BorderStrokePosition = Enum.BorderStrokePosition.Inner
		end
		local lockIcon = frame:FindFirstChild("LockIcon")
		local cell: StageCellRefs = {
			Frame = frame,
			StageName = stageName,
			Stars = stars,
			Stroke = stroke,
			DefaultStrokeColor = if stroke ~= nil then stroke.Color else nil,
			DefaultStrokeThickness = if stroke ~= nil then stroke.Thickness else nil,
			DefaultBackgroundColor = frame.BackgroundColor3,
			DefaultBackgroundTransparency = frame.BackgroundTransparency,
			DefaultTextTransparency = stageName.TextTransparency,
			LockIcon = if lockIcon ~= nil and lockIcon:IsA("ImageLabel") then lockIcon else nil,
			Stage = stage,
			IsEnterable = false,
		}

		applyCellStars(cell, areaId, playerData)
		applyCellEnemies(frame, areaId, stage)
		applyCellAccess(cell, AreaProgress.canEnter(playerData, areaId, stage))
		bindCellInput(cell)
		table.insert(refs.Cells, cell)
	end

	local highestEnterable = AreaProgress.getHighestEnterableStage(playerData, areaId)
	if highestEnterable ~= nil then
		selectedStage = highestEnterable
	else
		selectedStage = 0
	end

	applySelectionVisuals(refs)
	applyTitle(refs, areaId, player)
	applyConditionState(refs, areaId, playerData)
	applyModeTabs(refs, areaId, playerData)
	applyPlayButtonState(refs, areaId, playerData)
	refreshStageEnemies()
end

local function refreshOpenArea()
	local refs = uiRefs
	local areaId = currentAreaId
	local player = Players.LocalPlayer
	if refs == nil or areaId == nil or player == nil then
		return
	end

	local playerData = PlayerDataController.get()
	for _, cell in refs.Cells do
		cell.StageName.Text = AreaDisplayTextUtil.getStageDisplayName(cell.Stage, player)
		applyCellStars(cell, areaId, playerData)
		applyCellAccess(cell, AreaProgress.canEnter(playerData, areaId, cell.Stage))
	end

	if selectedStage <= 0 or not AreaProgress.canEnter(playerData, areaId, selectedStage) then
		selectedStage = AreaProgress.getHighestEnterableStage(playerData, areaId) or 0
	end

	applySelectionVisuals(refs)
	applyTitle(refs, areaId, player)
	applyConditionState(refs, areaId, playerData)
	applyModeTabs(refs, areaId, playerData)
	applyPlayButtonState(refs, areaId, playerData)
	refreshDailyRewards()
	refreshAreaRewards()
	refreshAreaClearReward()
	refreshStageEnemies()
	layoutEntry(refs)
end

local function applyOpenArea(areaId: number)
	local refs = uiRefs
	local player = Players.LocalPlayer
	if refs == nil or player == nil then
		pendingAreaId = areaId
		return
	end

	currentAreaId = areaId
	pendingAreaId = nil
	buildCells(refs, areaId, player, PlayerDataController.get())
	buildAreaRewardRows(refs, areaId)
	refreshDailyRewards()
	refreshAreaRewards()
	layoutEntry(refs)
	GuiController.showAreaEntry()
end

function AreaEntryUIController.open(areaId: number)
	if typeof(areaId) ~= "number" or areaId <= 0 then
		warn("[AreaEntryUIController] 유효하지 않은 AreaId 입니다.")
		return
	end

	if AreaData.getArea(areaId) == nil then
		warn(`[AreaEntryUIController] AreaDataSheet.Id({areaId}) 를 찾지 못했습니다.`)
		return
	end

	if currentAreaId == areaId and GuiController.getCurrent() == "AreaEntry" then
		return
	end

	applyOpenArea(math.floor(areaId))
end

function AreaEntryUIController.close()
	if isTeleporting then
		return
	end
	if GuiController.getCurrent() == "AreaEntry" then
		GuiController.showMainDeck()
	end
end

local function restoreEntryTravel()
	isTeleporting = false
	local LobbyArrowController = require(Controllers:WaitForChild("LobbyArrowController"))
	LobbyArrowController.setTraveling(false)
	local refs = uiRefs
	if refs ~= nil and currentAreaId ~= nil then
		applyPlayButtonState(refs, currentAreaId, PlayerDataController.get())
	end
end

local function teleportToGame()
	local player = Players.LocalPlayer
	local areaId = currentAreaId
	if player == nil or areaId == nil or isTeleporting then
		return
	end

	local LoadingSessionController = require(Controllers:WaitForChild("LoadingSessionController"))
	local LoadingPolicy = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LoadingPolicy"))
	local deckData = PlayerDataController.get()
	if deckData == nil or not DeckRules.canEnter(deckData) then
		SoundManager.playSfx("UIError")
		if deckData ~= nil then
			local DeckEntryPrompt = require(Controllers:WaitForChild("DeckEntryPrompt"))
			DeckEntryPrompt.show(DeckRules.requiredEquipCount(deckData), DeckRules.equippedCount(deckData), function()
				GuiController.showUnitDeck()
			end)
		end
		return
	end
	if not LoadingSessionController.beginTravel(restoreEntryTravel, "Game") then
		return
	end
	isTeleporting = true
	local refs = uiRefs
	if refs ~= nil then
		applyPlayButtonState(refs, areaId, PlayerDataController.get())
	end

	if AreaData.getArea(areaId) == nil then
		warn(`[AreaEntryUIController] 이동할 AreaDataSheet.Id({areaId}) 가 없습니다.`)
		LoadingSessionController.cancelTravel()
		return
	end

	if not AreaProgress.canEnter(PlayerDataController.get(), areaId, selectedStage) then
		warn(`[AreaEntryUIController] Area {areaId} Stage {selectedStage} 은 아직 입장할 수 없습니다.`)
		SoundManager.playSfx("UIError")
		LoadingSessionController.cancelTravel()
		return
	end

	local requestRemote = teleportRequestRemote
	if requestRemote == nil then
		warn("[AreaEntryUIController] 인게임 Place 이동 RemoteEvent 를 찾지 못했습니다.")
		LoadingSessionController.failTravel(LoadingPolicy.formatError("LD-TELEPORT", "인게임 Place 이동 연결을 찾지 못했습니다."))
		return
	end

	task.spawn(function()
		local SettingsController = require(Controllers:WaitForChild("SettingsController"))
		if not SettingsController.flushForTeleport() then
			SoundManager.playSfx("UIError")
			warn("[AreaEntryUIController] 설정 동기화에 실패해 이동하지 않습니다.")
			LoadingSessionController.failTravel(LoadingPolicy.formatError("LD-SETTINGS", "설정 동기화에 실패했습니다."))
			return
		end
		local LobbyArrowController = require(Controllers:WaitForChild("LobbyArrowController"))
		LobbyArrowController.setTraveling(true)
		LoadingSessionController.markTraveling()
		requestRemote:FireServer(areaId, selectedStage)
	end)
end

local function readSafeRect(viewport: Vector2): (Vector2, Vector2)
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	if playerGui ~= nil then
		local probe = playerGui:FindFirstChild("AreaEntrySafeProbe")
		if probe == nil or not probe:IsA("ScreenGui") then
			local created = Instance.new("ScreenGui")
			created.Name = "AreaEntrySafeProbe"
			created.ResetOnSpawn = false
			created.DisplayOrder = 0
			created.Enabled = true
			created.Parent = playerGui
			probe = created
		end
		if probe:IsA("ScreenGui") then
			probe.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
			probe.ClipToDeviceSafeArea = true
		end
		if probe:IsA("ScreenGui") and probe.AbsoluteSize.X > 0 and probe.AbsoluteSize.Y > 0 then
			return probe.AbsolutePosition, probe.AbsoluteSize
		end
	end

	local inset = GuiService:GetGuiInset()
	return inset, Vector2.new(math.max(0, viewport.X - inset.X), math.max(0, viewport.Y - inset.Y))
end

layoutEntry = function(refs: AreaEntryUIRefs)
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

	local mainPanel = gui:FindFirstChild(MAIN_PANEL_NAME)
	if mainPanel == nil or not mainPanel:IsA("Frame") then
		return
	end

	local compact = safeSize.Y < 640 or safeSize.X < 900
	local pad = if compact then 8 else 14
	local gap = if compact then 6 else 8
	local headerHeight = if compact then 40 else 50
	local modeHeight = if compact then 38 else 46
	local panelWidth = PANEL_DESIGN_WIDTH
	mainPanel.AnchorPoint = Vector2.new(0.5, 0.5)
	mainPanel.AutomaticSize = Enum.AutomaticSize.Y
	mainPanel.Size = UDim2.fromOffset(panelWidth, 0)
	mainPanel.ClipsDescendants = false
	local origin = gui.AbsolutePosition
	mainPanel.Position = UDim2.fromOffset(
		safePosition.X - origin.X + safeSize.X * 0.5,
		safePosition.Y - origin.Y + safeSize.Y * 0.5
	)

	local panelPadding = mainPanel:FindFirstChild("ResultPadding")
	if panelPadding ~= nil and panelPadding:IsA("UIPadding") then
		local padDim = UDim.new(0, pad)
		panelPadding.PaddingTop = padDim
		panelPadding.PaddingBottom = padDim
		panelPadding.PaddingLeft = padDim
		panelPadding.PaddingRight = padDim
	end
	local panelLayout = mainPanel:FindFirstChild("ResultLayout")
	if panelLayout ~= nil and panelLayout:IsA("UIListLayout") then
		panelLayout.Padding = UDim.new(0, gap)
	end

	refs.TitleLabel.TextScaled = false
	refs.TitleLabel.TextSize = if compact then 22 else 28
	refs.TitleLabel.TextWrapped = false
	layoutAreaTitle(refs)
	local header = mainPanel:FindFirstChild("Header")
	if header ~= nil and header:IsA("GuiObject") then
		header.Size = UDim2.new(1, 0, 0, headerHeight)
	end
	local modeBar = mainPanel:FindFirstChild("ModeBar")
	if modeBar ~= nil and modeBar:IsA("GuiObject") then
		modeBar.Size = UDim2.new(1, 0, 0, modeHeight)
	end
	local modeTextSize = if isNormalLayout(currentAreaId) then 18 else (if compact then 15 else 18)
	for _, tab in { refs.NormalTab, refs.NightTab } do
		local modeLabel = if tab ~= nil then tab:FindFirstChild("Label", true) else nil
		if modeLabel ~= nil and modeLabel:IsA("TextLabel") then
			modeLabel.TextScaled = false
			modeLabel.TextSize = modeTextSize
		end
	end

	local innerWidth = math.max(160, panelWidth - (pad * 2))
	local normalLayout = isNormalLayout(currentAreaId)
	entryLayoutCompact = compact
	local stageCount = math.max(1, #refs.Cells)
	if normalLayout and stageCount ~= NORMAL_STAGE_COLUMNS and currentAreaId ~= nil then
		warnEnemyOnce(
			`stage-count-{currentAreaId}`,
			`[AreaEntryUIController] 지역 {currentAreaId} 일반 스테이지가 {stageCount}개입니다. 3개 레이아웃으로 잘라 숨기지 않습니다.`
		)
	end
	local cellGap = if normalLayout then (if compact then 8 else 10) else (if compact then 6 else 8)
	local stageColumns = if normalLayout then stageCount else 5
	local stageRows = if normalLayout then 1 else 2
	local middleGap = if normalLayout then (if compact then 8 else 10) else 0
	local enemyWidth = 0
	if normalLayout then
		enemyWidth = math.clamp(math.floor(innerWidth * 0.42), 220, 420)
		if innerWidth - enemyWidth - middleGap < 240 then
			enemyWidth = math.max(160, math.floor((innerWidth - middleGap) * 0.4))
		end
	end
	local leftWidth = if normalLayout then math.max(stageColumns, innerWidth - enemyWidth - middleGap) else innerWidth
	local cellWidth = math.floor((leftWidth - (cellGap * (stageColumns - 1))) / stageColumns)
	local bodyPadTop = if normalLayout then (if compact then 8 else 10) else 4
	local bodyPadBottom = if normalLayout then (if compact then 8 else 10) else 16
	local bodyPadX = if normalLayout then 8 else 4
	local listGap = if normalLayout then 4 else 4
	local nameHeight = if normalLayout then (if compact then 22 else 26) else (if compact then 16 else 18)
	local nameTextSize = if normalLayout then 18 else (if compact then 12 else 15)
	local iconGap = 6
	local iconSize = 1
	local enemyRowHeight = 0
	if not normalLayout then
		iconSize = enemyIconSize(cellWidth, bodyPadX, iconGap, DESIGN_ENEMY_SLOTS, ENEMY_ICON_MAX)
		local _, _, crownLift = enemyCrownMetrics(bossIconSize(iconSize))
		enemyRowHeight = bossIconSize(iconSize) + crownLift
	end
	local starGap = 2
	local starCap = if normalLayout then (if compact then 16 else 18) else 18
	local starBudget = math.max(STAR_COUNT, cellWidth - (bodyPadX * 2) - (starGap * (STAR_COUNT - 1)))
	local starSize = math.clamp(math.floor(starBudget / STAR_COUNT), 10, starCap)
	local contentHeight = bodyPadTop + bodyPadBottom + nameHeight + listGap + starSize
	if not normalLayout then
		contentHeight += listGap + enemyRowHeight
	end
	local cellHeight = if normalLayout
		then math.max(if compact then 64 else 72, contentHeight)
		else math.max(math.clamp(math.floor(cellWidth * 96 / 180), if compact then 58 else 72, 100), contentHeight)
	local grid = refs.StageGrid:FindFirstChildOfClass("UIGridLayout")
	if grid ~= nil then
		grid.FillDirectionMaxCells = stageColumns
		grid.CellPadding = UDim2.fromOffset(cellGap, cellGap)
		grid.CellSize = UDim2.fromOffset(cellWidth, cellHeight)
	end
	local stageInset = 0
	local stageHeight = (stageRows * cellHeight) + ((stageRows - 1) * cellGap) + (stageInset * 2)
	local function rewardStripHeight(): number
		local pad = 16
		local body = math.max(if compact then 52 else 60, 60)
		return pad + body
	end
	local showGold = false
	local showFirst = false
	if normalLayout and currentAreaId ~= nil and selectedStage > 0 then
		showGold = AreaStageData.getStage(currentAreaId, selectedStage) ~= nil
		showFirst = stageFirstClearId(currentAreaId, selectedStage) > 0
	end
	local infoGap = if compact then 6 else 8
	local infoHeight = 0
	local infoCount = 0
	if showGold then
		infoHeight += rewardStripHeight()
		infoCount += 1
	end
	if showFirst then
		infoHeight += rewardStripHeight()
		infoCount += 1
	end
	if infoCount > 1 then
		infoHeight += infoGap * (infoCount - 1)
	end
	local middleHeight = if normalLayout then stageHeight + (if infoHeight > 0 then middleGap + infoHeight else 0) else stageHeight
	for _, child in refs.StageGrid:GetChildren() do
		if child:IsA("Frame") then
			local body = child:FindFirstChild("Body")
			if body ~= nil and body:IsA("Frame") then
				local bodyPadding = body:FindFirstChildOfClass("UIPadding")
				if bodyPadding ~= nil then
					bodyPadding.PaddingTop = UDim.new(0, bodyPadTop)
					bodyPadding.PaddingBottom = UDim.new(0, bodyPadBottom)
					bodyPadding.PaddingLeft = UDim.new(0, bodyPadX)
					bodyPadding.PaddingRight = UDim.new(0, bodyPadX)
				end
				local bodyList = body:FindFirstChildOfClass("UIListLayout")
				if bodyList ~= nil then
					bodyList.Padding = UDim.new(0, listGap)
					bodyList.HorizontalAlignment = Enum.HorizontalAlignment.Center
					bodyList.VerticalAlignment = Enum.VerticalAlignment.Top
					bodyList.VerticalFlex = Enum.UIFlexAlignment.None
				end
			end
			local stars = child:FindFirstChild("StarsContainer", true)
			if stars ~= nil and stars:IsA("GuiObject") then
				stars.Size = UDim2.new(1, 0, 0, starSize)
				local starLayout = stars:FindFirstChildOfClass("UIListLayout")
				if starLayout ~= nil then
					starLayout.Padding = UDim.new(0, starGap)
					starLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
				end
				for _, star in stars:GetChildren() do
					if star:IsA("ImageLabel") then
						star.Size = UDim2.fromOffset(starSize, starSize)
					end
				end
			end
			local stageName = child:FindFirstChild("StageName", true)
			if stageName ~= nil and stageName:IsA("TextLabel") then
				local nameInset = if normalLayout then 22 else 0
				stageName.Size = UDim2.new(1, -nameInset, 0, nameHeight)
				stageName.TextScaled = false
				stageName.TextWrapped = false
				stageName.TextTruncate = Enum.TextTruncate.AtEnd
				stageName.TextSize = nameTextSize
			end
			local lockIcon = child:FindFirstChild("LockIcon")
			if lockIcon ~= nil and lockIcon:IsA("ImageLabel") then
				if normalLayout then
					lockIcon.Size = UDim2.fromOffset(20, 20)
					lockIcon.Position = UDim2.new(1, -8, 0, 8)
				else
					lockIcon.Size = UDim2.fromOffset(18, 18)
					lockIcon.Position = UDim2.new(1, -8, 0, 8)
				end
			end
			local enemyRow = child:FindFirstChild(ENEMY_ROW_NAME, true)
			if enemyRow ~= nil and enemyRow:IsA("Frame") then
				if normalLayout then
					enemyRow.Visible = false
					enemyRow.Size = UDim2.fromOffset(0, 0)
				else
					enemyRow.Visible = true
					local slotCount = countEnemySlots(enemyRow)
					local rowIconSize = if slotCount > DESIGN_ENEMY_SLOTS
						then enemyIconSize(cellWidth, bodyPadX, iconGap, slotCount, ENEMY_ICON_MAX)
						else iconSize
					layoutEnemyRow(enemyRow, rowIconSize, iconGap, enemyRowHeight)
				end
			end
		end
	end
	refs.StageGrid.LayoutOrder = 1
	refs.StageGrid.AutomaticSize = Enum.AutomaticSize.None
	refs.StageGrid.ClipsDescendants = false
	refs.StageGrid.Size = UDim2.fromOffset(leftWidth, stageHeight)
	local stagePadding = refs.StageGrid:FindFirstChild("StageGridPadding")
	if stagePadding == nil or not stagePadding:IsA("UIPadding") then
		local createdPadding = Instance.new("UIPadding")
		createdPadding.Name = "StageGridPadding"
		createdPadding.Parent = refs.StageGrid
		stagePadding = createdPadding
	end
	if stagePadding ~= nil and stagePadding:IsA("UIPadding") then
		local inset = UDim.new(0, stageInset)
		stagePadding.PaddingTop = inset
		stagePadding.PaddingBottom = inset
		stagePadding.PaddingLeft = inset
		stagePadding.PaddingRight = inset
	end
	local scrollHost = stageHostOf(refs.StageGrid)
	if scrollHost ~= nil and scrollHost:IsA("GuiObject") then
		scrollHost.ClipsDescendants = false
		scrollHost.AutomaticSize = Enum.AutomaticSize.None
		scrollHost.Size = UDim2.new(1, 0, 0, middleHeight)
		local rowLayout = scrollHost:FindFirstChild(STAGE_ROW_LAYOUT_NAME)
		if rowLayout == nil or not rowLayout:IsA("UIListLayout") then
			local createdLayout = Instance.new("UIListLayout")
			createdLayout.Name = STAGE_ROW_LAYOUT_NAME
			createdLayout.Parent = scrollHost
			rowLayout = createdLayout
		end
		if rowLayout ~= nil and rowLayout:IsA("UIListLayout") then
			rowLayout.FillDirection = Enum.FillDirection.Horizontal
			rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
			rowLayout.VerticalAlignment = Enum.VerticalAlignment.Top
			rowLayout.VerticalFlex = Enum.UIFlexAlignment.None
			rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
			rowLayout.Padding = UDim.new(0, middleGap)
			rowLayout.Wraps = false
		end
		local stageColumn = ensureStageColumn(scrollHost, refs.StageGrid)
		stageColumn.Size = UDim2.fromOffset(leftWidth, middleHeight)
		local columnLayout = stageColumn:FindFirstChild("StageColumnLayout")
		if columnLayout ~= nil and columnLayout:IsA("UIListLayout") then
			columnLayout.Padding = UDim.new(0, infoGap)
		end
		refreshAreaClearReward()
		local staleBoss = stageColumn:FindFirstChild(AREA_BOSS_REWARD_NAME)
		if staleBoss ~= nil then
			staleBoss:Destroy()
		end
		local function placeRewardCard(cardName: string, order: number, shown: boolean)
			local card = ensureAreaClearReward(stageColumn, cardName)
			card.LayoutOrder = order
			card.Visible = shown
			card.AutomaticSize = Enum.AutomaticSize.None
			local cardHeight = if shown then rewardStripHeight() else 0
			card.Size = UDim2.fromOffset(if shown then leftWidth else 0, cardHeight)
			if shown then
				layoutAreaClearReward(card, leftWidth, cardHeight, compact, false)
			end
		end
		placeRewardCard(GOLD_REWARD_NAME, 2, showGold)
		placeRewardCard(CLEAR_REWARD_NAME, 3, showFirst)
		local enemyPanel = ensureEnemyPanel(scrollHost)
		enemyPanel.Visible = normalLayout
		enemyPanel.Size = if normalLayout then UDim2.fromOffset(enemyWidth, middleHeight) else UDim2.fromOffset(0, 0)
		if normalLayout then
			layoutEnemyPanel(enemyPanel, compact)
		end
		if scrollHost:IsA("ScrollingFrame") then
			local scrolling = scrollHost :: ScrollingFrame
			scrolling.ScrollingEnabled = false
			scrolling.ScrollBarThickness = 0
			scrolling.AutomaticCanvasSize = Enum.AutomaticSize.None
			scrolling.CanvasSize = UDim2.fromOffset(0, middleHeight)
		end
	end

	local columnGap = gap
	local rewardsWidth = math.floor(innerWidth * (if normalLayout then 0.28 else 0.4))
	local dailyWidth = math.floor(innerWidth * (if normalLayout then 0.28 else 0.3))
	local conditionsWidth = innerWidth - rewardsWidth - dailyWidth - (columnGap * 2)
	local bottom = mainPanel:FindFirstChild("BottomRow")
	if bottom ~= nil and bottom:IsA("GuiObject") then
		bottom.AutomaticSize = Enum.AutomaticSize.Y
		bottom.Size = UDim2.new(1, 0, 0, 0)
		local bottomLayout = bottom:FindFirstChildOfClass("UIListLayout")
		if bottomLayout ~= nil then
			bottomLayout.Padding = UDim.new(0, columnGap)
			bottomLayout.VerticalAlignment = Enum.VerticalAlignment.Top
		end
	end

	local sectionSize = if normalLayout then 18 else (if compact then 15 else 16)
	local bodySize = if normalLayout then 18 else (if compact then 12 else 13)
	local titleStar = if normalLayout then (if compact then 18 else 22) else 16
	local rowStar = if normalLayout then (if compact then 14 else 16) else 12
	if refs.ConditionsTitle ~= nil then
		refs.ConditionsTitle.TextScaled = false
		refs.ConditionsTitle.TextSize = sectionSize
		local titleIcon = if refs.ConditionsTitle.Parent ~= nil then refs.ConditionsTitle.Parent:FindFirstChild("Icon") else nil
		if titleIcon ~= nil and titleIcon:IsA("ImageLabel") then
			titleIcon.Size = UDim2.fromOffset(titleStar, titleStar)
		end
	end
	local conditionsFrame = if bottom ~= nil then bottom:FindFirstChild("ConditionsFrame") else nil
	if conditionsFrame ~= nil then
		local conditionsList = conditionsFrame:FindFirstChildOfClass("UIListLayout")
		if conditionsList ~= nil then
			conditionsList.Padding = UDim.new(0, if normalLayout then 6 else 4)
		end
	end
	for _, conditionLabel in refs.ConditionLabels do
		conditionLabel.TextScaled = false
		conditionLabel.TextSize = bodySize
		conditionLabel.TextWrapped = true
		local keptStroke = false
		for _, child in conditionLabel:GetChildren() do
			if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Contextual then
				if keptStroke then
					child.Enabled = false
				else
					keptStroke = true
					child.Thickness = 1
					child.Name = "TextStroke"
					MintTextStyle.showOnDark(conditionLabel)
				end
			end
		end
		conditionLabel.LineHeight = if normalLayout then 1.05 else 1
		conditionLabel.AutomaticSize = Enum.AutomaticSize.Y
		conditionLabel.Size = UDim2.new(1, -(rowStar + 8), 0, bodySize)
		conditionLabel.TextYAlignment = Enum.TextYAlignment.Center
		local conditionRow = conditionLabel.Parent
		if conditionRow ~= nil then
			local conditionStar = conditionRow:FindFirstChild("Star")
			if conditionStar ~= nil and conditionStar:IsA("ImageLabel") then
				conditionStar.Size = UDim2.fromOffset(rowStar, rowStar)
			end
			local conditionLayout = conditionRow:FindFirstChildOfClass("UIListLayout")
			if conditionLayout ~= nil then
				conditionLayout.VerticalAlignment = Enum.VerticalAlignment.Center
				conditionLayout.Padding = UDim.new(0, 6)
			end
		end
	end
	if refs.RewardsTitle ~= nil then
		refs.RewardsTitle.TextScaled = false
		refs.RewardsTitle.TextSize = sectionSize
	end
	if refs.StarProgress ~= nil then
		refs.StarProgress.TextScaled = false
		refs.StarProgress.TextSize = bodySize
		refs.StarProgress.TextXAlignment = Enum.TextXAlignment.Center
	end
	if refs.DailyTitle ~= nil then
		refs.DailyTitle.TextScaled = false
		refs.DailyTitle.TextSize = sectionSize
	end
	if refs.AutoGrant ~= nil then
		refs.AutoGrant.TextScaled = false
		refs.AutoGrant.TextWrapped = true
		refs.AutoGrant.TextSize = if normalLayout then (if compact then 12 else 14) else (if compact then 11 else 12)
		refs.AutoGrant.Size = UDim2.new(1, 0, 0, if normalLayout then (if compact then 32 else 36) else (if compact then 28 else 32))
	end

	local function setColumn(frame: GuiObject?, width: number)
		if frame == nil then
			return
		end
		frame.AutomaticSize = Enum.AutomaticSize.Y
		frame.Size = UDim2.fromOffset(width, 0)
	end
	setColumn(if bottom ~= nil then bottom:FindFirstChild("ConditionsFrame") :: GuiObject? else nil, conditionsWidth)
	setColumn(refs.RewardsFrame, rewardsWidth)
	setColumn(if bottom ~= nil then bottom:FindFirstChild("DailyColumn") :: GuiObject? else nil, dailyWidth)

	local rewardItemGap = 8
	local rewardSlots = if normalLayout then 3 else 5
	local rewardPadding = 0
	if refs.RewardsFrame ~= nil then
		local rewardInset = refs.RewardsFrame:FindFirstChildOfClass("UIPadding")
		if rewardInset ~= nil then
			rewardPadding = rewardInset.PaddingLeft.Offset + rewardInset.PaddingRight.Offset
		end
	end
	local rewardInner = math.max(rewardSlots, rewardsWidth - rewardPadding)
	local rewardGaps = rewardItemGap * (rewardSlots - 1)
	local cardWidth = math.max(1, math.floor((rewardInner - rewardGaps) / rewardSlots))
	local iconHeight = math.max(1, math.floor(cardWidth * 72 / 64))
	local requirementHeight = if normalLayout then (if compact then 18 else 22) else (if compact then 14 else 16)
	local rowHeight = requirementHeight + 2 + iconHeight
	if refs.RewardRowsFrame ~= nil then
		refs.RewardRowsFrame.AutomaticSize = Enum.AutomaticSize.None
		refs.RewardRowsFrame.ClipsDescendants = false
		refs.RewardRowsFrame.Size = UDim2.new(1, 0, 0, rowHeight)
		local rewardLayout = refs.RewardRowsFrame:FindFirstChildOfClass("UIListLayout")
		if rewardLayout ~= nil then
			rewardLayout.FillDirection = Enum.FillDirection.Horizontal
			rewardLayout.Wraps = false
			rewardLayout.Padding = UDim.new(0, rewardItemGap)
			rewardLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		end
		if refs.RewardRowsFrame:IsA("ScrollingFrame") then
			local rewardScroll = refs.RewardRowsFrame :: ScrollingFrame
			rewardScroll.ScrollingEnabled = false
			rewardScroll.ScrollBarThickness = 0
			rewardScroll.AutomaticCanvasSize = Enum.AutomaticSize.None
			rewardScroll.CanvasSize = UDim2.fromOffset(rewardInner, rowHeight)
		end
	end
	for _, row in refs.AreaRewardRows do
		row.Frame.Size = UDim2.fromOffset(cardWidth, rowHeight)
		row.RequirementText.Size = UDim2.new(1, 0, 0, requirementHeight)
		row.RequirementText.TextSize = bodySize
		row.RequirementText.TextXAlignment = Enum.TextXAlignment.Center
		local rewardIcon = row.Frame:FindFirstChild("RewardIcon")
		if rewardIcon ~= nil and rewardIcon:IsA("GuiObject") then
			rewardIcon.Size = UDim2.fromOffset(cardWidth, iconHeight)
		end
	end

	local dailyItemGap = 8
	local dailySlots = 4
	local dailyPadding = 0
	if refs.DailyRewardFrame ~= nil then
		local dailyInset = refs.DailyRewardFrame:FindFirstChildOfClass("UIPadding")
		if dailyInset ~= nil then
			dailyPadding = dailyInset.PaddingLeft.Offset + dailyInset.PaddingRight.Offset
		end
	end
	local dailyInner = math.max(dailySlots, dailyWidth - dailyPadding)
	local dailyCardWidth = math.max(1, math.floor((dailyInner - (dailyItemGap * (dailySlots - 1))) / dailySlots))
	local dailyCardHeight = math.max(1, math.floor(dailyCardWidth * 72 / 64))
	if refs.DailyRewardGrid ~= nil then
		refs.DailyRewardGrid.AutomaticSize = Enum.AutomaticSize.None
		refs.DailyRewardGrid.ClipsDescendants = false
		refs.DailyRewardGrid.Size = UDim2.new(1, 0, 0, dailyCardHeight)
		local dailyGrid = refs.DailyRewardGrid:FindFirstChildOfClass("UIGridLayout")
		if dailyGrid ~= nil then
			dailyGrid.FillDirectionMaxCells = dailySlots
			dailyGrid.FillDirection = Enum.FillDirection.Horizontal
			dailyGrid.CellPadding = UDim2.fromOffset(dailyItemGap, 0)
			dailyGrid.CellSize = UDim2.fromOffset(dailyCardWidth, dailyCardHeight)
		end
	end
	local dailyFrame = refs.DailyRewardFrame
	if dailyFrame ~= nil then
		dailyFrame.AutomaticSize = Enum.AutomaticSize.Y
		dailyFrame.Size = UDim2.new(1, 0, 0, 0)
	end

	local enterHeight = if normalLayout then (if compact then 46 else 58) else (if compact then 42 else 52)
	refs.PlayButton.Size = UDim2.new(1, 0, 0, enterHeight)
	refs.PlayButton.TextScaled = false
	refs.PlayButton.TextWrapped = false
	refs.PlayButton.TextSize = if compact then 18 else 22
	refs.PlayButton.TextXAlignment = Enum.TextXAlignment.Center
	refs.PlayButton.TextYAlignment = Enum.TextYAlignment.Center

	local gutter = UnitDeckGuiLayout.SAFE_GUTTER
	local usableWidth = math.max(1, safeSize.X - gutter)
	local usableHeight = math.max(1, safeSize.Y - gutter)
	local estimatedHeight = headerHeight + modeHeight + middleHeight + 230 + (pad * 2) + (gap * 4)
	local function fitScaleFor(unscaledWidth: number, unscaledHeight: number): number
		return math.min(
			UnitDeckGuiLayout.MAX_SCALE,
			usableWidth / math.max(1, unscaledWidth),
			usableHeight / math.max(1, unscaledHeight)
		)
	end
	if refs.PanelScale ~= nil then
		refs.PanelScale.Scale = fitScaleFor(panelWidth, estimatedHeight)
	end
	layoutFitGeneration += 1
	local fitGeneration = layoutFitGeneration
	local fitPanel = mainPanel
	local fitScale = refs.PanelScale
	local fitSafeSize = safeSize
	task.spawn(function()
		RunService.Heartbeat:Wait()
		if fitGeneration ~= layoutFitGeneration or fitScale == nil then
			return
		end
		for _, tab in { refs.NormalTab, refs.NightTab } do
			local modeLabel = if tab ~= nil then tab:FindFirstChild("Label", true) else nil
			if modeLabel ~= nil and modeLabel:IsA("TextLabel") and modeLabel.TextBounds.X > 0 then
				modeLabel.AutomaticSize = Enum.AutomaticSize.None
				modeLabel.Size = UDim2.fromOffset(math.ceil(modeLabel.TextBounds.X) + 2, 24)
			end
		end
		RunService.Heartbeat:Wait()
		if fitGeneration ~= layoutFitGeneration then
			return
		end
		local width = fitPanel.AbsoluteSize.X
		local height = fitPanel.AbsoluteSize.Y
		if width < 2 or height < 2 then
			return
		end
		local current = math.max(fitScale.Scale, 0.05)
		local safeGutter = UnitDeckGuiLayout.SAFE_GUTTER
		fitScale.Scale = math.min(
			UnitDeckGuiLayout.MAX_SCALE,
			(fitSafeSize.X - safeGutter) / (width / current),
			(fitSafeSize.Y - safeGutter) / (height / current)
		)
	end)
end

local function selectModeArea(targetAreaId: number?)
	if targetAreaId == nil or isTeleporting or currentAreaId == targetAreaId then
		return
	end
	if AreaData.getArea(targetAreaId) == nil then
		return
	end
	if not AreaProgress.isAreaUnlocked(PlayerDataController.get(), targetAreaId) then
		return
	end

	applyOpenArea(targetAreaId)
end

function AreaEntryUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	task.spawn(function()
		local remotesFolder = ReplicatedStorage:WaitForChild(TELEPORT_REMOTE_FOLDER_NAME, 30)
		if remotesFolder == nil then
			warn(`[AreaEntryUIController] {TELEPORT_REMOTE_FOLDER_NAME} 을 찾지 못했습니다.`)
			return
		end

		local requestRemote = remotesFolder:WaitForChild(TELEPORT_REQUEST_REMOTE_NAME, 30)
		if requestRemote == nil or not requestRemote:IsA("RemoteEvent") then
			warn(`[AreaEntryUIController] {TELEPORT_REQUEST_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
			return
		end

		teleportRequestRemote = requestRemote
				requestRemote.OnClientEvent:Connect(function(err: unknown)
					local LoadingSessionController = require(Controllers:WaitForChild("LoadingSessionController"))
					local message = if typeof(err) == "string" then err else "LD-TELEPORT|인게임 Place 이동에 실패했습니다."
					local DeckEntryPrompt = require(Controllers:WaitForChild("DeckEntryPrompt"))
					if DeckEntryPrompt.showFromMessage(message, function()
						GuiController.showUnitDeck()
					end) then
						LoadingSessionController.cancelTravel()
						return
					end
					warn(`[AreaEntryUIController] 인게임 Place 이동에 실패했습니다: {message}`)
					LoadingSessionController.failTravel(message)
				end)
	end)

	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end

		local refs = waitForAreaEntryUI()
		if refs == nil then
			return
		end

		uiRefs = refs
		refs.CellTemplate.Visible = false
		if refs.CellTemplate.Parent == refs.StageGrid then
			refs.CellTemplate.Parent = refs.ScreenGui
		end

		refs.DailyRewardTemplate = waitForDailyRewardTemplate()

		if refs.RewardRowTemplate ~= nil then
			refs.RewardRowTemplate.Visible = false
			if refs.RewardRowTemplate.Parent ~= refs.ScreenGui then
				refs.RewardRowTemplate.Parent = refs.ScreenGui
			end
		end

		buildDailyRewardCells(refs)
		refreshDailyRewards()
		scheduleDailyResetRefresh()
		applyStaticTexts(refs, player)

		refs.CloseButton.Activated:Connect(function()
			AreaEntryUIController.close()
		end)
		refs.PlayButton.Activated:Connect(teleportToGame)
		if not modeBound then
			modeBound = true
			if refs.NormalTab ~= nil then
				refs.NormalTab.Activated:Connect(function()
					if currentAreaId == nil then
						return
					end
					local normalId = AreaData.getModePair(currentAreaId)
					selectModeArea(normalId)
				end)
			end
			if refs.NightTab ~= nil then
				refs.NightTab.Activated:Connect(function()
					if currentAreaId == nil then
						return
					end
					local _normalId, nightId = AreaData.getModePair(currentAreaId)
					selectModeArea(nightId)
				end)
			end
		end

		layoutEntry(refs)
		task.defer(function()
			if uiRefs ~= nil then
				layoutEntry(uiRefs)
			end
		end)

		local viewportConnection: RBXScriptConnection? = nil
		local function bindViewport(camera: Camera)
			if viewportConnection ~= nil then
				viewportConnection:Disconnect()
			end
			viewportConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				if uiRefs ~= nil then
					layoutEntry(uiRefs)
				end
			end)
		end
		if Workspace.CurrentCamera ~= nil then
			bindViewport(Workspace.CurrentCamera)
		end
		Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
			local nextCamera = Workspace.CurrentCamera
			if nextCamera ~= nil then
				bindViewport(nextCamera)
			end
			if uiRefs ~= nil then
				layoutEntry(uiRefs)
			end
		end)

		PlayerDataController.onChanged(function()
			refreshDailyRewards()
			refreshAreaRewards()
			if GuiController.getCurrent() == "AreaEntry" then
				refreshOpenArea()
			end
		end)

		Players.LocalPlayer:GetPropertyChangedSignal("LocaleId"):Connect(function()
			Localization.invalidate(Players.LocalPlayer)
			if GuiController.getCurrent() == "AreaEntry" then
				refreshOpenArea()
			end
		end)

		local queuedAreaId = pendingAreaId
		if queuedAreaId ~= nil then
			applyOpenArea(queuedAreaId)
		end
	end)
end

return AreaEntryUIController
