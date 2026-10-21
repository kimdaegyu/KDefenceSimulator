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

local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local AreaLiberation = require(Shared:WaitForChild("AreaLiberation"))
local AreaSignStyle = require(Shared:WaitForChild("AreaSignStyle"))
local AreaReward = require(Shared:WaitForChild("AreaReward"))
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local BossRules = require(Util:WaitForChild("BossRules"))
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
local ENEMY_ICON_MAX = 32
local BOSS_ICON_SCALE = 1.2
local ENEMY_ROW_NAME = "EnemyRow"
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

local function createEnemySlot(row: Frame, areaId: number, stage: number, slot: StageEnemyPreview.EnemySlot, index: number)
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

	if not slot.IsBoss then
		return
	end

	local crown = Instance.new("ImageLabel")
	crown.Name = "Crown"
	crown.BackgroundTransparency = 1
	crown.BorderSizePixel = 0
	crown.AnchorPoint = Vector2.new(0.5, 1)
	crown.Position = UDim2.new(0.5, 0, 0, 2)
	crown.Size = UDim2.fromScale(0.42, 0.42)
	crown.ScaleType = Enum.ScaleType.Fit
	crown.ZIndex = 5
	setEnemyPassive(crown)
	crown.Parent = host
	applyEnemyCrown(crown)
end

local function formatSummonUnits(unitIds: { number }): string
	local parts = table.create(#unitIds)
	for index, unitId in unitIds do
		parts[index] = tostring(unitId)
	end
	return table.concat(parts, ";")
end

local function applyCellEnemies(frame: Frame, areaId: number, stage: number)
	local body = frame:FindFirstChild("Body")
	if body == nil or not body:IsA("Frame") then
		warnEnemyOnce(`body-{areaId}-{stage}`, `[AreaEntryUIController] 스테이지 {stage} 카드 Body 를 찾지 못했습니다.`)
		return
	end

	local row = ensureEnemyRow(body)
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
			SummonUnits = entry.SummonUnits,
		})
	if #slots > DESIGN_ENEMY_SLOTS and entry ~= nil then
		warnEnemyOnce(
			`overflow-{areaId}-{stage}`,
			`[AreaEntryUIController] 지역 {areaId} 스테이지 {stage} 출현 표시 슬롯이 {#slots}개입니다. BossId={entry.BossId}, SummonUnits={formatSummonUnits(entry.SummonUnits)}`
		)
	end

	for index, slot in slots do
		createEnemySlot(row, areaId, stage, slot, index)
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

local function enemyIconSize(cellWidth: number, bodyPadX: number, iconGap: number, slotCount: number): number
	local slots = math.max(DESIGN_ENEMY_SLOTS, slotCount)
	local budget = cellWidth - (bodyPadX * 2) - (iconGap * math.max(0, slots - 1))
	return math.clamp(math.floor(budget / slots), 1, ENEMY_ICON_MAX)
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
end

local function applyPlayButtonState(refs: AreaEntryUIRefs, areaId: number, playerData: PlayerData?)
	local player = Players.LocalPlayer
	local canPlay = not isTeleporting and selectedStage > 0 and AreaProgress.canEnter(playerData, areaId, selectedStage)
	refs.PlayButton.Active = canPlay
	refs.PlayButton.AutoButtonColor = canPlay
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
	local panelWidth = math.clamp(safeSize.X - 8, 360, PANEL_DESIGN_WIDTH)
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
	local modeTextSize = if compact then 15 else 18
	for _, tab in { refs.NormalTab, refs.NightTab } do
		local modeLabel = if tab ~= nil then tab:FindFirstChild("Label", true) else nil
		if modeLabel ~= nil and modeLabel:IsA("TextLabel") then
			modeLabel.TextScaled = false
			modeLabel.TextSize = modeTextSize
		end
	end

	local innerWidth = math.max(160, panelWidth - (pad * 2))
	local cellGap = if compact then 6 else 8
	local stageColumns = 5
	local stageRows = 2
	local cellWidth = math.floor((innerWidth - (cellGap * (stageColumns - 1))) / stageColumns)
	local bodyPadTop = 4
	local bodyPadBottom = 16
	local bodyPadX = 4
	local listGap = 4
	local nameHeight = if compact then 16 else 18
	local nameTextSize = if compact then 12 else 15
	local iconGap = 6
	local iconSize = enemyIconSize(cellWidth, bodyPadX, iconGap, DESIGN_ENEMY_SLOTS)
	local _, _, crownLift = enemyCrownMetrics(bossIconSize(iconSize))
	local rowHeight = bossIconSize(iconSize) + crownLift
	local starSize = math.clamp(math.floor((cellWidth - 16) / STAR_COUNT), 10, 18)
	local contentHeight = bodyPadTop + bodyPadBottom + nameHeight + listGap + starSize + listGap + rowHeight
	local cellHeight = math.max(
		math.clamp(math.floor(cellWidth * 96 / 180), if compact then 58 else 72, 100),
		contentHeight
	)
	local grid = refs.StageGrid:FindFirstChildOfClass("UIGridLayout")
	if grid ~= nil then
		grid.FillDirectionMaxCells = stageColumns
		grid.CellPadding = UDim2.fromOffset(cellGap, cellGap)
		grid.CellSize = UDim2.fromOffset(cellWidth, cellHeight)
	end
	local stageHeight = (stageRows * cellHeight) + ((stageRows - 1) * cellGap)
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
				for _, star in stars:GetChildren() do
					if star:IsA("ImageLabel") then
						star.Size = UDim2.fromOffset(starSize, starSize)
					end
				end
			end
			local stageName = child:FindFirstChild("StageName", true)
			if stageName ~= nil and stageName:IsA("TextLabel") then
				stageName.Size = UDim2.new(1, 0, 0, nameHeight)
				stageName.TextScaled = false
				stageName.TextWrapped = false
				stageName.TextSize = nameTextSize
			end
			local enemyRow = child:FindFirstChild(ENEMY_ROW_NAME, true)
			if enemyRow ~= nil and enemyRow:IsA("Frame") then
				local slotCount = countEnemySlots(enemyRow)
				local rowIconSize = if slotCount > DESIGN_ENEMY_SLOTS
					then enemyIconSize(cellWidth, bodyPadX, iconGap, slotCount)
					else iconSize
				layoutEnemyRow(enemyRow, rowIconSize, iconGap, rowHeight)
			end
		end
	end
	refs.StageGrid.AutomaticSize = Enum.AutomaticSize.None
	refs.StageGrid.Size = UDim2.fromOffset(innerWidth, stageHeight)
	local stageHost = refs.StageGrid.Parent
	if stageHost ~= nil and stageHost:IsA("GuiObject") then
		stageHost.ClipsDescendants = false
		stageHost.AutomaticSize = Enum.AutomaticSize.None
		stageHost.Size = UDim2.new(1, 0, 0, stageHeight)
		if stageHost:IsA("ScrollingFrame") then
			local scrolling = stageHost :: ScrollingFrame
			scrolling.ScrollingEnabled = false
			scrolling.ScrollBarThickness = 0
			scrolling.AutomaticCanvasSize = Enum.AutomaticSize.None
			scrolling.CanvasSize = UDim2.fromOffset(0, stageHeight)
		end
	end

	local columnGap = gap
	local rewardsWidth = math.floor(innerWidth * 0.4)
	local dailyWidth = math.floor(innerWidth * 0.3)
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

	local sectionSize = if compact then 15 else 16
	local bodySize = if compact then 12 else 13
	if refs.ConditionsTitle ~= nil then
		refs.ConditionsTitle.TextScaled = false
		refs.ConditionsTitle.TextSize = sectionSize
	end
	for _, conditionLabel in refs.ConditionLabels do
		conditionLabel.TextScaled = false
		conditionLabel.TextSize = bodySize
		conditionLabel.TextWrapped = true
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
		refs.AutoGrant.TextSize = if compact then 11 else 12
		refs.AutoGrant.Size = UDim2.new(1, 0, 0, if compact then 28 else 32)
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
	local rewardSlots = 5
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
	local requirementHeight = if compact then 14 else 16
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

	local enterHeight = if compact then 42 else 52
	refs.PlayButton.Size = UDim2.new(1, 0, 0, enterHeight)
	refs.PlayButton.TextScaled = false
	refs.PlayButton.TextWrapped = false
	refs.PlayButton.TextSize = if compact then 18 else 22
	refs.PlayButton.TextXAlignment = Enum.TextXAlignment.Center
	refs.PlayButton.TextYAlignment = Enum.TextYAlignment.Center

	if refs.PanelScale ~= nil then
		refs.PanelScale.Scale = 1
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
		local margin = 8
		fitScale.Scale = math.min(1, (fitSafeSize.X - margin) / width, (fitSafeSize.Y - margin) / height)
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
