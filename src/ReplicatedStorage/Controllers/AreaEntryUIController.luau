--!strict
--[[
	StageEntryUIController (Client)
	역할: StarterGui StageEntryGui 를 StageData / PlayerData 와 동기화하고
	      단계 선택·인게임 Place 이동·닫기를 처리합니다.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local StageProgress = require(Shared:WaitForChild("StageProgress"))
local StageData = require(Data:WaitForChild("StageData"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local StageDisplayTextUtil = require(Util:WaitForChild("StageDisplayTextUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local SCREEN_GUI_NAME = "StageEntryGui"
local MAIN_PANEL_NAME = "MainPanel"
local TELEPORT_REMOTE_FOLDER_NAME = "StageTeleportRemotes"
local TELEPORT_REQUEST_REMOTE_NAME = "RequestTeleport"
local STAR_COUNT = 5
local CONDITION_COUNT = 5
local ITEM_ID_STAR_EARNED = 10011
local ITEM_ID_STAR_UNEARNED = 10012
local SELECTED_STROKE_COLOR = Color3.fromRGB(255, 214, 74)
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
	Step: number,
	IsEnterable: boolean,
}

type StageEntryUIRefs = {
	ScreenGui: ScreenGui,
	TitleLabel: TextLabel,
	StageGrid: Frame,
	CellTemplate: Frame,
	Cells: { StageCellRefs },
	ConditionsTitle: TextLabel?,
	ConditionLabels: { TextLabel },
	PlayButton: TextButton,
	CloseButton: TextButton,
}

local StageEntryUIController = {}

local uiRefs: StageEntryUIRefs? = nil
local isInitialized = false
local currentStageId: number? = nil
local selectedStep = 1
local pendingStageId: number? = nil
local isTeleporting = false
local teleportRequestRemote: RemoteEvent? = nil
local cellActivatedConnections: { RBXScriptConnection } = {}

local function disconnectCellConnections()
	for _, connection in cellActivatedConnections do
		connection:Disconnect()
	end
	table.clear(cellActivatedConnections)
end

local function asTextLabel(instance: Instance?, contextName: string): TextLabel?
	if instance == nil or not instance:IsA("TextLabel") then
		warn(`[StageEntryUIController] {contextName} TextLabel 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function asTextButton(instance: Instance?, contextName: string): TextButton?
	if instance == nil or not instance:IsA("TextButton") then
		warn(`[StageEntryUIController] {contextName} TextButton 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function asFrame(instance: Instance?, contextName: string): Frame?
	if instance == nil or not instance:IsA("Frame") then
		warn(`[StageEntryUIController] {contextName} Frame 을 찾지 못했습니다.`)
		return nil
	end

	return instance
end

local function resolveStars(starsContainer: Instance): { ImageLabel }?
	local stars: { ImageLabel } = {}
	for starIndex = 1, STAR_COUNT do
		local star = starsContainer:FindFirstChild(`Star{starIndex}`)
		if star == nil or not star:IsA("ImageLabel") then
			warn(`[StageEntryUIController] StarsContainer.Star{starIndex} ImageLabel 을 찾지 못했습니다.`)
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
		warn("[StageEntryUIController] StageCellTemplate.StageName TextLabel 을 찾지 못했습니다.")
		return false
	end
	if starsContainer == nil or not starsContainer:IsA("Frame") then
		warn("[StageEntryUIController] StageCellTemplate.StarsContainer Frame 을 찾지 못했습니다.")
		return false
	end

	return resolveStars(starsContainer) ~= nil
end

local function resolveStageEntryUI(root: Instance): StageEntryUIRefs?
	if not root:IsA("ScreenGui") then
		warn("[StageEntryUIController] StageEntryGui ScreenGui 형식이 올바르지 않습니다.")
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
	}
end

local function waitForStageEntryUI(): StageEntryUIRefs?
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end

	local playerGui = player:WaitForChild("PlayerGui")
	local screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	if screenGui == nil then
		warn("[StageEntryUIController] StageEntryGui 를 찾지 못했습니다.")
		return nil
	end

	return resolveStageEntryUI(screenGui)
end

local function applyItemIcon(icon: ImageLabel, itemId: number, contextName: string)
	local applied = ItemIconUtil.apply(icon, itemId)
	if not applied then
		warn(`[StageEntryUIController] {contextName} 아이템 아이콘({itemId}) 적용에 실패했습니다.`)
	end
	icon.ImageTransparency = if applied then 0 else 1
end

local function getConditionKey(conditionIndex: number): string
	if conditionIndex == 1 then
		return LocalizationKeys.UI.StageEntry.Condition1
	elseif conditionIndex == 2 then
		return LocalizationKeys.UI.StageEntry.Condition2
	elseif conditionIndex == 3 then
		return LocalizationKeys.UI.StageEntry.Condition3
	elseif conditionIndex == 4 then
		return LocalizationKeys.UI.StageEntry.Condition4
	end

	return LocalizationKeys.UI.StageEntry.Condition5
end

local function applyStaticTexts(refs: StageEntryUIRefs, player: Player)
	Localization.preloadAsync(player)

	local conditionsTitle = refs.ConditionsTitle
	if conditionsTitle ~= nil then
		conditionsTitle.Text = Localization.getTextAsync(LocalizationKeys.UI.StageEntry.ConditionsTitle, player)
	end

	for index, conditionLabel in refs.ConditionLabels do
		conditionLabel.Text = Localization.getTextAsync(getConditionKey(index), player)
	end
end

local function applyCellStars(cell: StageCellRefs, stageId: number, playerData: PlayerData?)
	local stageKey = PlayerDataSchema.stageKey(stageId)
	for starIndex, star in cell.Stars do
		local earned = PlayerDataSchema.IsStarEarned(playerData, stageKey, cell.Step, starIndex)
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

local function applyPlayButtonState(refs: StageEntryUIRefs, stageId: number, playerData: PlayerData?)
	local canPlay = selectedStep > 0 and StageProgress.canEnter(playerData, stageId, selectedStep)
	refs.PlayButton.Active = canPlay
	refs.PlayButton.AutoButtonColor = canPlay
	refs.PlayButton.TextTransparency = if canPlay then 0 else 0.45
end

local function applyTitle(refs: StageEntryUIRefs, stageId: number, player: Player)
	if selectedStep > 0 then
		refs.TitleLabel.Text = StageDisplayTextUtil.getEntryTitle(stageId, selectedStep, player)
	else
		refs.TitleLabel.Text = StageDisplayTextUtil.getLocalizedStageName(stageId, player)
	end
end

local function applySelectionVisuals(refs: StageEntryUIRefs)
	for _, cell in refs.Cells do
		applyCellSelection(cell, cell.Step == selectedStep)
	end
end

local function clearGeneratedCells(refs: StageEntryUIRefs)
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
		if currentStageId == nil or selectedStep == cell.Step or not cell.IsEnterable then
			return
		end

		selectedStep = cell.Step
		local refs = uiRefs
		local player = Players.LocalPlayer
		if refs == nil or player == nil then
			return
		end

		applySelectionVisuals(refs)
		applyTitle(refs, currentStageId, player)
		applyPlayButtonState(refs, currentStageId, PlayerDataController.get())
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

local function buildCells(refs: StageEntryUIRefs, stageId: number, player: Player, playerData: PlayerData?)
	local stage = StageData.getStage(stageId)
	if stage == nil then
		warn(`[StageEntryUIController] StageDataSheet.Id({stageId}) 를 찾지 못했습니다.`)
		return
	end

	clearGeneratedCells(refs)
	refs.CellTemplate.Visible = false

	local maxStep = math.max(1, math.floor(stage.MaxStep))

	for step = 1, maxStep do
		local frame = refs.CellTemplate:Clone()
		frame.Name = `StageCell_{step}`
		frame.Visible = true
		frame.Active = true
		frame.LayoutOrder = step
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

		stageName.Text = StageDisplayTextUtil.getStepDisplayName(step, player)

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
			Step = step,
			IsEnterable = false,
		}

		applyCellStars(cell, stageId, playerData)
		applyCellAccess(cell, StageProgress.canEnter(playerData, stageId, step))
		bindCellInput(cell)
		table.insert(refs.Cells, cell)
	end

	local highestEnterable = StageProgress.getHighestEnterableStep(playerData, stageId)
	if highestEnterable ~= nil then
		selectedStep = highestEnterable
	else
		selectedStep = 0
	end

	applySelectionVisuals(refs)
	applyTitle(refs, stageId, player)
	applyPlayButtonState(refs, stageId, playerData)
end

local function refreshOpenStage()
	local refs = uiRefs
	local stageId = currentStageId
	local player = Players.LocalPlayer
	if refs == nil or stageId == nil or player == nil then
		return
	end

	local playerData = PlayerDataController.get()
	for _, cell in refs.Cells do
		applyCellStars(cell, stageId, playerData)
		applyCellAccess(cell, StageProgress.canEnter(playerData, stageId, cell.Step))
	end

	if selectedStep <= 0 or not StageProgress.canEnter(playerData, stageId, selectedStep) then
		selectedStep = StageProgress.getHighestEnterableStep(playerData, stageId) or 0
	end

	applySelectionVisuals(refs)
	applyTitle(refs, stageId, player)
	applyPlayButtonState(refs, stageId, playerData)
end

local function applyOpenStage(stageId: number)
	local refs = uiRefs
	local player = Players.LocalPlayer
	if refs == nil or player == nil then
		pendingStageId = stageId
		return
	end

	currentStageId = stageId
	pendingStageId = nil
	buildCells(refs, stageId, player, PlayerDataController.get())
	GuiController.showStageEntry()
end

function StageEntryUIController.open(stageId: number)
	if typeof(stageId) ~= "number" or stageId <= 0 then
		warn("[StageEntryUIController] 유효하지 않은 StageId 입니다.")
		return
	end

	if StageData.getStage(stageId) == nil then
		warn(`[StageEntryUIController] StageDataSheet.Id({stageId}) 를 찾지 못했습니다.`)
		return
	end

	if currentStageId == stageId and GuiController.getCurrent() == "StageEntry" then
		return
	end

	applyOpenStage(math.floor(stageId))
end

function StageEntryUIController.close()
	if GuiController.getCurrent() == "StageEntry" then
		GuiController.showMainDeck()
	end
end

local function teleportToGame()
	local player = Players.LocalPlayer
	local stageId = currentStageId
	if player == nil or stageId == nil or isTeleporting then
		return
	end

	if StageData.getStage(stageId) == nil then
		warn(`[StageEntryUIController] 이동할 StageDataSheet.Id({stageId}) 가 없습니다.`)
		return
	end

	if not StageProgress.canEnter(PlayerDataController.get(), stageId, selectedStep) then
		warn(`[StageEntryUIController] Stage {stageId} Step {selectedStep} 은 아직 입장할 수 없습니다.`)
		return
	end

	local requestRemote = teleportRequestRemote
	if requestRemote == nil then
		warn("[StageEntryUIController] 인게임 Place 이동 RemoteEvent 를 찾지 못했습니다.")
		return
	end

	isTeleporting = true
	requestRemote:FireServer(stageId, selectedStep)
end

function StageEntryUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	task.spawn(function()
		local remotesFolder = ReplicatedStorage:WaitForChild(TELEPORT_REMOTE_FOLDER_NAME, 30)
		if remotesFolder == nil then
			warn(`[StageEntryUIController] {TELEPORT_REMOTE_FOLDER_NAME} 을 찾지 못했습니다.`)
			return
		end

		local requestRemote = remotesFolder:WaitForChild(TELEPORT_REQUEST_REMOTE_NAME, 30)
		if requestRemote == nil or not requestRemote:IsA("RemoteEvent") then
			warn(`[StageEntryUIController] {TELEPORT_REQUEST_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
			return
		end

		teleportRequestRemote = requestRemote
		requestRemote.OnClientEvent:Connect(function(err: unknown)
			isTeleporting = false
			warn(`[StageEntryUIController] 인게임 Place 이동에 실패했습니다: {err}`)
		end)
	end)

	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end

		local refs = waitForStageEntryUI()
		if refs == nil then
			return
		end

		uiRefs = refs
		refs.CellTemplate.Visible = false
		if refs.CellTemplate.Parent == refs.StageGrid then
			refs.CellTemplate.Parent = refs.ScreenGui
		end
		applyStaticTexts(refs, player)

		refs.CloseButton.Activated:Connect(function()
			StageEntryUIController.close()
		end)
		refs.PlayButton.Activated:Connect(teleportToGame)

		PlayerDataController.onChanged(function()
			if GuiController.getCurrent() == "StageEntry" then
				refreshOpenStage()
			end
		end)

		local queuedStageId = pendingStageId
		if queuedStageId ~= nil then
			applyOpenStage(queuedStageId)
		end
	end)
end

return StageEntryUIController
