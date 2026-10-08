--!strict
--[[
	AreaEntryUIController (Client)
	역할: StarterGui StageEntryGui 를 AreaData / PlayerData 와 동기화하고
	      스테이지 선택·인게임 Place 이동·닫기를 처리합니다.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local Orb = require(Shared:WaitForChild("Orb"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local AreaDisplayTextUtil = require(Util:WaitForChild("AreaDisplayTextUtil"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local SCREEN_GUI_NAME = "AreaEntryGui"
local MAIN_PANEL_NAME = "MainPanel"
local UI_FOLDER_NAME = "ui"
local REWARD_TEMPLATE_NAME = "RewardTemplate"
local TELEPORT_REMOTE_FOLDER_NAME = "AreaTeleportRemotes"
local TELEPORT_REQUEST_REMOTE_NAME = "RequestTeleport"
local REWARDS_TITLE_LAYOUT_ORDER = 0
local REWARDS_ROWS_FRAME_LAYOUT_ORDER = 1
local REWARDS_ROW_LAYOUT_ORDER_START = 1
local CONDITION_COUNT = 5
local STAR_COUNT = AreaStageStars.StarCount
local ITEM_ID_STAR_EARNED = 10011
local ITEM_ID_STAR_UNEARNED = 10012
local SELECTED_STROKE_COLOR = ColorConstants.Entry.SelectedStroke
local LOCKED_TEXT_TRANSPARENCY = 0.45
local LOCKED_BACKGROUND_BONUS = 0.28

type StageCellRefs = {
	Frame: Frame,
	StageName: TextLabel,
	Stars: { ImageLabel },
	Stroke: UIStroke?,
	DefaultStrokeColor: Color3?,
	DefaultStrokeThickness: number?,
	DefaultBackgroundTransparency: number,
	DefaultTextTransparency: number,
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
	DailyRewardFrame: Frame?,
	DailyRewardGrid: Frame?,
	DailyRewardTemplate: Frame?,
	DailyRewardCells: { DailyRewardCellRefs },
	RewardsFrame: Frame?,
	RewardsTitle: TextLabel?,
	RewardRowsFrame: Frame?,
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
local dailyResetThread: thread? = nil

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
	local stageName = template:FindFirstChild("StageName")
	local starsContainer = template:FindFirstChild("StarsContainer")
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

local function resolveRewardsFrameUI(mainPanel: Frame): (Frame?, TextLabel?, Frame?, Frame?)
	local rewardsFrame = findFrameByName(mainPanel, "RewardsFrame")
	if rewardsFrame == nil then
		warn("[AreaEntryUIController] RewardsFrame 을 찾지 못했습니다.")
		return nil, nil, nil, nil
	end

	local rewardsTitle = asTextLabel(rewardsFrame:FindFirstChild("Title"), "RewardsFrame.Title")

	local rewardRowTemplateInstance = rewardsFrame:FindFirstChild("RewardRowTemplate", true)
	local rewardRowTemplate = asFrame(rewardRowTemplateInstance, "RewardsFrame.RewardRowTemplate")
	if rewardRowTemplate == nil or not resolveRewardRowTemplate(rewardRowTemplate) then
		return rewardsFrame, rewardsTitle, nil, nil
	end

	local rewardRowsFrame = rewardRowTemplate.Parent
	if rewardRowsFrame == nil or not rewardRowsFrame:IsA("Frame") then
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

	local titleLabel = asTextLabel(mainPanel:FindFirstChild("TitleLabel"), "TitleLabel")
	local stageGrid = asFrame(mainPanel:FindFirstChild("StageGrid"), "StageGrid")
	local playButton = asTextButton(mainPanel:FindFirstChild("PlayButton"), "PlayButton")
	local closeButton = asTextButton(mainPanel:FindFirstChild("CloseButton"), "CloseButton")
	if titleLabel == nil or stageGrid == nil or playButton == nil or closeButton == nil then
		return nil
	end

	playButton.BackgroundColor3 = ColorConstants.Button.Play

	local cellTemplate = asFrame(stageGrid:FindFirstChild("StageCellTemplate"), "StageCellTemplate")
	if cellTemplate == nil or not resolveCellTemplate(cellTemplate) then
		return nil
	end

	local conditionsFrame = mainPanel:FindFirstChild("ConditionsFrame")
	local conditionsTitle: TextLabel? = nil
	local conditionLabels: { TextLabel } = {}
	if conditionsFrame ~= nil and conditionsFrame:IsA("Frame") then
		local title = conditionsFrame:FindFirstChild("ConditionsTitle")
		if title ~= nil and title:IsA("TextLabel") then
			conditionsTitle = title
		end

		for conditionIndex = 1, CONDITION_COUNT do
			local conditionLabel = conditionsFrame:FindFirstChild(`Condition{conditionIndex}`)
			if conditionLabel ~= nil and conditionLabel:IsA("TextLabel") then
				table.insert(conditionLabels, conditionLabel)
			end
		end
	end

	local dailyRewardFrame, dailyRewardGrid = resolveDailyRewardUI(root)
	local rewardsFrame, rewardsTitle, rewardRowsFrame, rewardRowTemplate = resolveRewardsFrameUI(mainPanel)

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
		rewardsTitle.LayoutOrder = REWARDS_TITLE_LAYOUT_ORDER
		rewardsTitle.Text = Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.StarReward, player)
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

		requirementText.Text = `★ x{math.floor(entry.ReqStar)}`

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

local function refreshAreaRewards()
	local refs = uiRefs
	local areaId = currentAreaId
	if refs == nil or areaId == nil then
		return
	end

	local playerData = PlayerDataController.get()
	local areaKey = PlayerDataSchema.areaKey(areaId)
	for _, row in refs.AreaRewardRows do
		local claimed = PlayerDataSchema.IsRewardClaimed(playerData, areaKey, row.RewardIndex)
		DailyReward.applySlot(
			row.Icon,
			row.Count,
			row.RewardId,
			claimed,
			row.Stroke,
			row.DefaultStrokeColor
		)
	end
end

local function refreshDailyRewards()
	local refs = uiRefs
	if refs == nil then
		return
	end

	local playerData = PlayerDataController.get()
	for _, cell in refs.DailyRewardCells do
		DailyReward.applySlot(
			cell.Icon,
			cell.Count,
			cell.RewardId,
			DailyReward.isClaimed(playerData, cell.RewardId),
			cell.Stroke,
			cell.DefaultStrokeColor
		)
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

local function applyCellStars(cell: StageCellRefs, areaId: number, playerData: PlayerData?)
	local areaKey = PlayerDataSchema.areaKey(areaId)
	for starIndex, star in cell.Stars do
		local earned = PlayerDataSchema.IsStarEarned(playerData, areaKey, cell.Stage, starIndex)
		applyItemIcon(star, if earned then ITEM_ID_STAR_EARNED else ITEM_ID_STAR_UNEARNED, `Star{starIndex}`)
	end
end

local function applyCellAccess(cell: StageCellRefs, isEnterable: boolean)
	cell.IsEnterable = isEnterable
	cell.Frame.BackgroundTransparency = if isEnterable
		then cell.DefaultBackgroundTransparency
		else math.clamp(cell.DefaultBackgroundTransparency + LOCKED_BACKGROUND_BONUS, 0, 1)
	cell.StageName.TextTransparency = if isEnterable then cell.DefaultTextTransparency else LOCKED_TEXT_TRANSPARENCY

	for _, star in cell.Stars do
		if not isEnterable and star.ImageTransparency < 1 then
			star.ImageTransparency = math.max(star.ImageTransparency, 0.35)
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
		stroke.Thickness = math.max(cell.DefaultStrokeThickness or stroke.Thickness, 2)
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
	local canPlay = selectedStage > 0 and AreaProgress.canEnter(playerData, areaId, selectedStage)
	if canPlay then
		canPlay = Orb.canAfford(playerData, Orb.getReqOrb(areaId, selectedStage))
	end
	refs.PlayButton.Active = canPlay
	refs.PlayButton.AutoButtonColor = canPlay
	refs.PlayButton.TextTransparency = if canPlay then 0 else 0.45
end

local function applyTitle(refs: AreaEntryUIRefs, areaId: number, player: Player)
	if selectedStage > 0 then
		refs.TitleLabel.Text = AreaDisplayTextUtil.getEntryTitle(areaId, selectedStage, player)
	else
		refs.TitleLabel.Text = AreaDisplayTextUtil.getLocalizedAreaName(areaId, player)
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

		applySelectionVisuals(refs)
		applyTitle(refs, currentAreaId, player)
		applyPlayButtonState(refs, currentAreaId, PlayerDataController.get())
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

		local stageName = frame:FindFirstChild("StageName")
		local starsContainer = frame:FindFirstChild("StarsContainer")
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
		local cell: StageCellRefs = {
			Frame = frame,
			StageName = stageName,
			Stars = stars,
			Stroke = stroke,
			DefaultStrokeColor = if stroke ~= nil then stroke.Color else nil,
			DefaultStrokeThickness = if stroke ~= nil then stroke.Thickness else nil,
			DefaultBackgroundTransparency = frame.BackgroundTransparency,
			DefaultTextTransparency = stageName.TextTransparency,
			Stage = stage,
			IsEnterable = false,
		}

		applyCellStars(cell, areaId, playerData)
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
		applyCellStars(cell, areaId, playerData)
		applyCellAccess(cell, AreaProgress.canEnter(playerData, areaId, cell.Stage))
	end

	if selectedStage <= 0 or not AreaProgress.canEnter(playerData, areaId, selectedStage) then
		selectedStage = AreaProgress.getHighestEnterableStage(playerData, areaId) or 0
	end

	applySelectionVisuals(refs)
	applyTitle(refs, areaId, player)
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
	if GuiController.getCurrent() == "AreaEntry" then
		GuiController.showMainDeck()
	end
end

local function teleportToGame()
	local player = Players.LocalPlayer
	local areaId = currentAreaId
	if player == nil or areaId == nil or isTeleporting then
		return
	end

	if AreaData.getArea(areaId) == nil then
		warn(`[AreaEntryUIController] 이동할 AreaDataSheet.Id({areaId}) 가 없습니다.`)
		return
	end

	if not AreaProgress.canEnter(PlayerDataController.get(), areaId, selectedStage) then
		warn(`[AreaEntryUIController] Area {areaId} Stage {selectedStage} 은 아직 입장할 수 없습니다.`)
		SoundManager.playSfx("UIError")
		return
	end

	local reqOrb = Orb.getReqOrb(areaId, selectedStage)
	if not Orb.canAfford(PlayerDataController.get(), reqOrb) then
		warn(`[AreaEntryUIController] 구슬이 부족합니다. (필요 {reqOrb})`)
		SoundManager.playSfx("UIError")
		return
	end

	local requestRemote = teleportRequestRemote
	if requestRemote == nil then
		warn("[AreaEntryUIController] 인게임 Place 이동 RemoteEvent 를 찾지 못했습니다.")
		return
	end

	isTeleporting = true
	task.spawn(function()
		local SettingsController = require(Controllers:WaitForChild("SettingsController"))
		if not SettingsController.flushForTeleport() then
			isTeleporting = false
			SoundManager.playSfx("UIError")
			warn("[AreaEntryUIController] 설정 동기화에 실패해 이동하지 않습니다.")
			return
		end
		requestRemote:FireServer(areaId, selectedStage)
	end)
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
			isTeleporting = false
			warn(`[AreaEntryUIController] 인게임 Place 이동에 실패했습니다: {err}`)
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

		if refs.RewardRowsFrame ~= nil then
			refs.RewardRowsFrame.LayoutOrder = REWARDS_ROWS_FRAME_LAYOUT_ORDER
		end

		buildDailyRewardCells(refs)
		refreshDailyRewards()
		scheduleDailyResetRefresh()
		applyStaticTexts(refs, player)

		refs.CloseButton.Activated:Connect(function()
			AreaEntryUIController.close()
		end)
		refs.PlayButton.Activated:Connect(teleportToGame)

		PlayerDataController.onChanged(function()
			refreshDailyRewards()
			refreshAreaRewards()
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
