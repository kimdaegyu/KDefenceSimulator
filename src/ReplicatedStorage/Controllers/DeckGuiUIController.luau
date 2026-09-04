--!strict
--[[
	DeckGuiUIController (Client)
	역할: Lobby Place StarterGui DeckGui MainPanel UI 를 PlayerData 와 동기화하고
	      덱 슬롯·보유/미보유 유닛 목록을 표시합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Enums = require(Shared:WaitForChild("Enums"))
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local UnitData = require(Data:WaitForChild("UnitData"))
local GradeData = require(Data:WaitForChild("GradeData"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UnitPortraitUtil = require(Util:WaitForChild("UnitPortraitUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local CONTEXT_NAME = "DeckGuiUIController"
local SCREEN_GUI_NAME = "DeckGui"
local MAIN_PANEL_NAME = "MainPanel"
local LETTERBOX_BACKDROP_NAME = "LetterboxBackdrop"
local UI_FOLDER_NAME = "ui"
local LIST_FRAME_NAME = "List"
local TITLE_FRAME_NAME = "TitleFrame"
local SCROLLING_FRAME_NAME = "ScrollingFrame"
local UNIT_TEMPLATE_NAME = "UnitTemplate"
local GOLD_INFO_FRAME_NAME = "GoldInfoFrame"
local DECK_FRAME_NAME = "Deck"
local DECK_SLOT_COUNT = 8

local ITEM_ID_GOLD = 1
local ITEM_ID_ENERGY = 10009
local ITEM_ID_TOGGLE = 10022

local LOCKED_TEXT_TRANSPARENCY = 0.45
local LOCKED_BACKGROUND_BONUS = 0.28
local LOCKED_PORTRAIT_TRANSPARENCY = 0.45
local LOCKED_STROKE_TRANSPARENCY = 0.35
local DISABLED_TEXT_COLOR = ColorConstants.Hud.TextMuted

type UnitRowRefs = {
	Frame: Frame,
	EnergyIcon: ImageLabel,
	EnergyText: TextLabel,
	PortraitImage: ImageLabel,
	LevelText: TextLabel,
	Stroke: UIStroke?,
	DefaultBackgroundTransparency: number,
	DefaultStrokeColor: Color3?,
	DefaultStrokeTransparency: number,
	DefaultLevelTextColor: Color3,
	DefaultLevelTextTransparency: number,
	DefaultPortraitTransparency: number,
	DefaultEnergyTextColor: Color3,
	DefaultEnergyTextTransparency: number,
	DefaultEnergyIconTransparency: number,
	UnitId: number,
}

type CurrencyInfoRefs = {
	Frame: Frame,
	Icon: ImageLabel,
	AmountLabel: TextLabel,
}

type DeckSlotRefs = {
	SlotFrame: Frame,
	SlotIndex: number,
}

type DeckGuiUIRefs = {
	ScreenGui: ScreenGui,
	MainPanel: Frame,
	LetterboxBackdrop: GuiObject?,
	TitleLabel: TextLabel?,
	CloseButton: TextButton?,
	UnitTitle: TextLabel,
	ToggleButton: ImageButton,
	ScrollingFrame: ScrollingFrame,
	UnitTemplate: Frame,
	UnitRowsById: { [number]: UnitRowRefs },
	DeckSlots: { DeckSlotRefs },
	GoldInfo: CurrencyInfoRefs,
}

local DeckGuiUIController = {}

local uiRefs: DeckGuiUIRefs? = nil
local localPlayer: Player? = nil
local isInitialized = false
local isPlayerDataBound = false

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

local function asImageButton(instance: Instance?, name: string): ImageButton?
	if instance == nil then
		warn(`[{CONTEXT_NAME}] {name}(ImageButton) 을 찾지 못했습니다.`)
		return nil
	end

	if not instance:IsA("ImageButton") then
		warn(`[{CONTEXT_NAME}] {name} ImageButton 형식이 올바르지 않습니다.`)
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

local function applyItemIcon(icon: ImageGui, itemId: number, contextName: string)
	local applied = ItemIconUtil.apply(icon, itemId)
	if not applied then
		warn(`[{CONTEXT_NAME}] {contextName} 아이템 아이콘({itemId}) 적용에 실패했습니다.`)
	end
	icon.ImageTransparency = if applied then 0 else 1
end

local function resolveCurrencyInfo(frame: Instance): CurrencyInfoRefs?
	if not frame:IsA("Frame") then
		warn(`[{CONTEXT_NAME}] {frame.Name} Frame 형식이 올바르지 않습니다.`)
		return nil
	end

	local icon = frame:FindFirstChild("Icon")
	local amountLabel = frame:FindFirstChild("AmountLabel")
	if icon == nil or not icon:IsA("ImageLabel") then
		warn(`[{CONTEXT_NAME}] {frame.Name} Icon(ImageLabel) 을 찾지 못했습니다.`)
		return nil
	end
	if amountLabel == nil or not amountLabel:IsA("TextLabel") then
		warn(`[{CONTEXT_NAME}] {frame.Name} AmountLabel(TextLabel) 을 찾지 못했습니다.`)
		return nil
	end

	return {
		Frame = frame,
		Icon = icon,
		AmountLabel = amountLabel,
	}
end

local function resolveUnitTemplate(template: Frame): (ImageLabel?, TextLabel?, ImageLabel?, TextLabel?)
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

local function waitForUnitTemplate(): Frame?
	local uiFolder = Shared:WaitForChild(UI_FOLDER_NAME, 30)
	if uiFolder == nil then
		warn(`[{CONTEXT_NAME}] Shared.{UI_FOLDER_NAME} 를 찾지 못했습니다.`)
		return nil
	end

	local template = uiFolder:WaitForChild(UNIT_TEMPLATE_NAME, 30)
	if template == nil or not template:IsA("Frame") then
		warn(`[{CONTEXT_NAME}] Shared.{UI_FOLDER_NAME}.{UNIT_TEMPLATE_NAME} Frame 을 찾지 못했습니다.`)
		return nil
	end

	if resolveUnitTemplate(template) == nil then
		return nil
	end

	template.Visible = false
	return template
end

local function getDeckUnitIds(): { number }
	local ids: { number } = {}

	for _, unitId in UnitData.getAllUnitIds() do
		local stats = UnitData.getUnit(unitId)
		if stats ~= nil and stats.MoveType ~= Enums.MoveType.Base then
			table.insert(ids, unitId)
		end
	end

	table.sort(ids)
	return ids
end

local function getUnitGradeColor(unitId: number): Color3?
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

local function getDeckUnitId(deck: PlayerDataSchema.DeckData, slotIndex: number): number
	if slotIndex == 1 then
		return deck.UnitSlot1
	elseif slotIndex == 2 then
		return deck.UnitSlot2
	elseif slotIndex == 3 then
		return deck.UnitSlot3
	elseif slotIndex == 4 then
		return deck.UnitSlot4
	elseif slotIndex == 5 then
		return deck.UnitSlot5
	elseif slotIndex == 6 then
		return deck.UnitSlot6
	elseif slotIndex == 7 then
		return deck.UnitSlot7
	elseif slotIndex == 8 then
		return deck.UnitSlot8
	end

	return 0
end

local function isUnitCardFrame(frame: Instance): boolean
	if not frame:IsA("Frame") then
		return false
	end

	return frame.Name == UNIT_TEMPLATE_NAME or string.sub(frame.Name, 1, 5) == "Unit_"
end

local function setupUnitCardVisuals(rowRefs: UnitRowRefs, unitId: number)
	local stats = UnitData.getUnit(unitId)
	if stats ~= nil then
		rowRefs.EnergyText.Text = tostring(stats.ReqEnergy)
	end

	applyItemIcon(rowRefs.EnergyIcon, ITEM_ID_ENERGY, `{rowRefs.Frame.Name}.Energy.ImageLabel`)
	rowRefs.DefaultEnergyIconTransparency = rowRefs.EnergyIcon.ImageTransparency

	local applied = UnitPortraitUtil.apply(rowRefs.PortraitImage, unitId)
	rowRefs.PortraitImage.ImageTransparency = if applied then rowRefs.DefaultPortraitTransparency else 1
end

local function clearDeckSlot(slotFrame: Frame)
	for _, child in slotFrame:GetChildren() do
		if isUnitCardFrame(child) then
			child:Destroy()
		end
	end
end

local function resolveDeckSlots(deckFrame: Frame): { DeckSlotRefs }?
	local deckSlots: { DeckSlotRefs } = {}

	for slotIndex = 1, DECK_SLOT_COUNT do
		local slotFrame = deckFrame:FindFirstChild(`Slot_{slotIndex}`)
		if slotFrame == nil or not slotFrame:IsA("Frame") then
			warn(`[{CONTEXT_NAME}] Deck.Slot_{slotIndex} Frame 을 찾지 못했습니다.`)
			return nil
		end

		table.insert(deckSlots, {
			SlotFrame = slotFrame,
			SlotIndex = slotIndex,
		})
	end

	return deckSlots
end

local function resolveUnitRow(template: Frame, unitId: number): UnitRowRefs?
	local energyIcon, energyText, portraitImage, levelText = resolveUnitTemplate(template)
	if energyIcon == nil or energyText == nil or portraitImage == nil or levelText == nil then
		return nil
	end

	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return nil
	end

	local stroke = template:FindFirstChildOfClass("UIStroke")
	local gradeColor = getUnitGradeColor(unitId)
	if stroke ~= nil and gradeColor ~= nil then
		stroke.Color = gradeColor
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
		DefaultStrokeTransparency = if stroke ~= nil then stroke.Transparency else 0,
		DefaultLevelTextColor = levelText.TextColor3,
		DefaultLevelTextTransparency = levelText.TextTransparency,
		DefaultPortraitTransparency = portraitImage.ImageTransparency,
		DefaultEnergyTextColor = energyText.TextColor3,
		DefaultEnergyTextTransparency = energyText.TextTransparency,
		DefaultEnergyIconTransparency = energyIcon.ImageTransparency,
		UnitId = unitId,
	}
end

local function buildUnitRows(scrollingFrame: ScrollingFrame, template: Frame): { [number]: UnitRowRefs }
	local unitRowsById: { [number]: UnitRowRefs } = {}

	template.Visible = false

	for layoutOrder, unitId in getDeckUnitIds() do
		local row = template:Clone()
		row.Name = `Unit_{unitId}`
		row.LayoutOrder = layoutOrder
		row.Visible = true
		row.Parent = scrollingFrame

		local rowRefs = resolveUnitRow(row, unitId)
		if rowRefs == nil then
			row:Destroy()
			continue
		end

		setupUnitCardVisuals(rowRefs, unitId)

		unitRowsById[unitId] = rowRefs
	end

	scrollingFrame.ScrollingDirection = Enum.ScrollingDirection.Y
	scrollingFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y

	return unitRowsById
end

local function resolveDeckGuiUI(root: Instance, unitTemplate: Frame): DeckGuiUIRefs?
	if not root:IsA("ScreenGui") then
		warn(`[{CONTEXT_NAME}] {SCREEN_GUI_NAME} ScreenGui 형식이 올바르지 않습니다.`)
		return nil
	end

	local mainPanel = asFrame(root:FindFirstChild(MAIN_PANEL_NAME), MAIN_PANEL_NAME)
	if mainPanel == nil then
		return nil
	end

	local listFrame = asFrame(mainPanel:FindFirstChild(LIST_FRAME_NAME), LIST_FRAME_NAME)
	local deckFrame = asFrame(mainPanel:FindFirstChild(DECK_FRAME_NAME), DECK_FRAME_NAME)
	if listFrame == nil or deckFrame == nil then
		return nil
	end

	local scrollingFrame = asScrollingFrame(listFrame:FindFirstChild(SCROLLING_FRAME_NAME), "List.ScrollingFrame")
	local goldInfoFrame = mainPanel:FindFirstChild(GOLD_INFO_FRAME_NAME)
	if scrollingFrame == nil or goldInfoFrame == nil then
		return nil
	end

	local deckSlots = resolveDeckSlots(deckFrame)
	if deckSlots == nil then
		return nil
	end

	local titleFrame = asFrame(listFrame:FindFirstChild(TITLE_FRAME_NAME), "List.TitleFrame")
	if titleFrame == nil then
		return nil
	end

	local unitTitle = asTextLabel(titleFrame:FindFirstChild("UnitTitle"), "List.TitleFrame.UnitTitle")
	local toggleButton = asImageButton(titleFrame:FindFirstChild("ToggleButton"), "List.TitleFrame.ToggleButton")
	local goldInfo = resolveCurrencyInfo(goldInfoFrame)
	if unitTitle == nil or toggleButton == nil or goldInfo == nil then
		return nil
	end

	local titleLabel = mainPanel:FindFirstChild("TitleLabel")
	local resolvedTitleLabel = if titleLabel ~= nil and titleLabel:IsA("TextLabel") then titleLabel else nil
	local closeButton = asTextButton(mainPanel:FindFirstChild("CloseButton"), "CloseButton")
	local letterboxBackdrop = root:FindFirstChild(LETTERBOX_BACKDROP_NAME)
	local resolvedLetterboxBackdrop = if letterboxBackdrop ~= nil and letterboxBackdrop:IsA("GuiObject")
		then letterboxBackdrop
		else nil
	if letterboxBackdrop ~= nil and resolvedLetterboxBackdrop == nil then
		warn(`[{CONTEXT_NAME}] {LETTERBOX_BACKDROP_NAME} GuiObject 형식이 올바르지 않습니다.`)
	end

	return {
		ScreenGui = root,
		MainPanel = mainPanel,
		LetterboxBackdrop = resolvedLetterboxBackdrop,
		TitleLabel = resolvedTitleLabel,
		CloseButton = closeButton,
		UnitTitle = unitTitle,
		ToggleButton = toggleButton,
		ScrollingFrame = scrollingFrame,
		UnitTemplate = unitTemplate,
		UnitRowsById = buildUnitRows(scrollingFrame, unitTemplate),
		DeckSlots = deckSlots,
		GoldInfo = goldInfo,
	}
end

local function applyOwnedUnitRow(row: UnitRowRefs, level: number)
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

local function applyLockedUnitRow(row: UnitRowRefs)
	local frame = row.Frame

	frame.BackgroundTransparency = math.clamp(row.DefaultBackgroundTransparency + LOCKED_BACKGROUND_BONUS, 0, 1)
	frame.Active = false

	row.PortraitImage.ImageTransparency = math.max(row.DefaultPortraitTransparency, LOCKED_PORTRAIT_TRANSPARENCY)
	row.LevelText.Text = ""
	row.LevelText.TextColor3 = DISABLED_TEXT_COLOR
	row.LevelText.TextTransparency = LOCKED_TEXT_TRANSPARENCY

	row.EnergyText.TextColor3 = DISABLED_TEXT_COLOR
	row.EnergyText.TextTransparency = LOCKED_TEXT_TRANSPARENCY
	row.EnergyIcon.ImageTransparency = math.max(row.DefaultEnergyIconTransparency, LOCKED_PORTRAIT_TRANSPARENCY)

	local stroke = row.Stroke
	if stroke ~= nil then
		if row.DefaultStrokeColor ~= nil then
			stroke.Color = row.DefaultStrokeColor
		else
			stroke.Color = DISABLED_TEXT_COLOR
		end
		stroke.Transparency = LOCKED_STROKE_TRANSPARENCY
		stroke.Enabled = true
	end
end

local function createDeckSlotUnitCard(
	slotFrame: Frame,
	template: Frame,
	unitId: number,
	level: number
): UnitRowRefs?
	local card = template:Clone()
	card.Name = UNIT_TEMPLATE_NAME
	card.Visible = true
	card.Parent = slotFrame

	local rowRefs = resolveUnitRow(card, unitId)
	if rowRefs == nil then
		card:Destroy()
		return nil
	end

	setupUnitCardVisuals(rowRefs, unitId)
	applyOwnedUnitRow(rowRefs, level)
	return rowRefs
end

local function applyDeckSlots(refs: DeckGuiUIRefs, data: PlayerData)
	for _, slot in refs.DeckSlots do
		clearDeckSlot(slot.SlotFrame)

		local unitId = getDeckUnitId(data.Deck, slot.SlotIndex)
		if unitId <= 0 then
			continue
		end

		local unitRecord = data.Units[PlayerDataSchema.unitKey(unitId)]
		local unitLevel = if unitRecord ~= nil then unitRecord.Level else 1
		createDeckSlotUnitCard(slot.SlotFrame, refs.UnitTemplate, unitId, unitLevel)
	end
end

local function applyUnitList(refs: DeckGuiUIRefs, data: PlayerData)
	for unitId, row in refs.UnitRowsById do
		local unitRecord = data.Units[PlayerDataSchema.unitKey(unitId)]
		if unitRecord ~= nil then
			applyOwnedUnitRow(row, unitRecord.Level)
		else
			applyLockedUnitRow(row)
		end
	end
end

local function applyGoldInfo(refs: DeckGuiUIRefs, data: PlayerData)
	refs.GoldInfo.AmountLabel.Text = CurrencyUtil.format(data.Items.Gold)
end

local function applyStaticSection(refs: DeckGuiUIRefs, player: Player)
	Localization.preloadAsync(player)

	if refs.TitleLabel ~= nil then
		refs.TitleLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.LeftMenu.Deck, player)
	end

	refs.UnitTitle.Text = Localization.getTextAsync(LocalizationKeys.UI.Deck.UnitTitle, player)
	applyItemIcon(refs.ToggleButton, ITEM_ID_TOGGLE, "List.TitleFrame.ToggleButton")
	applyItemIcon(refs.GoldInfo.Icon, ITEM_ID_GOLD, "GoldInfoFrame.Icon")
end

local function applyPlayerData(data: PlayerData)
	local refs = uiRefs
	if refs == nil then
		return
	end

	applyDeckSlots(refs, data)
	applyUnitList(refs, data)
	applyGoldInfo(refs, data)
end

local function setDeckGuiContentVisible(visible: boolean)
	local refs = uiRefs
	if refs == nil then
		return
	end

	for _, child in refs.ScreenGui:GetChildren() do
		if not child:IsA("GuiObject") then
			continue
		end

		local shouldShow = visible and (child == refs.MainPanel or child == refs.LetterboxBackdrop)
		child.Visible = shouldShow
	end
end

local function bindGuiVisibility()
	GuiController.onChanged(function(current: GuiController.GuiScreen)
		if current == "Deck" then
			setDeckGuiContentVisible(true)

			local data = PlayerDataController.get()
			if data ~= nil then
				applyPlayerData(data)
			end
			return
		end

		setDeckGuiContentVisible(false)
	end)
end

local function bindInteractions(refs: DeckGuiUIRefs)
	if refs.CloseButton ~= nil then
		refs.CloseButton.Activated:Connect(function()
			if GuiController.getCurrent() == "Deck" then
				GuiController.showMainDeck()
			end
		end)
	end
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

function DeckGuiUIController.init()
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

		local playerGui = player:WaitForChild("PlayerGui")
		local screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
		if screenGui == nil then
			return
		end

		local unitTemplate = waitForUnitTemplate()
		if unitTemplate == nil then
			return
		end

		local refs = resolveDeckGuiUI(screenGui, unitTemplate)
		if refs == nil then
			return
		end

		uiRefs = refs
		setDeckGuiContentVisible(false)
		applyStaticSection(refs, player)
		bindInteractions(refs)
		bindGuiVisibility()
		ensurePlayerDataBinding()
	end)
end

return DeckGuiUIController
