--!strict
--[[
	DeckGuiUIController (Client)
	역할: Lobby Place StarterGui DeckGui MainPanel UI 를 PlayerData 와 동기화하고
	      덱 슬롯·보유/미보유 유닛 목록·선택 유닛 Info 패널을 표시합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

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
local UnitLevelData = require(Data:WaitForChild("UnitLevelData"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local StatUtil = require(Util:WaitForChild("StatUtil"))
local DeckDataUtil = require(Util:WaitForChild("DeckDataUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))
local UnitViewportPreviewUtil = require(Util:WaitForChild("UnitViewportPreviewUtil"))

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
local INFO_FRAME_NAME = "Info"
local DECK_FRAME_NAME = "Deck"
local DECK_SLOT_COUNT = 8

local ITEM_ID_GOLD = 1
local ITEM_ID_GOLD_INFO = 10010
local ITEM_ID_ENERGY = 10009
local ITEM_ID_TOGGLE = 10022
local ITEM_ID_STAT_DAMAGE = 10023
local ITEM_ID_STAT_DPS = 10024
local ITEM_ID_STAT_HP = 10025
local ITEM_ID_STAT_ATTACK_SPEED = 10026
local ITEM_ID_STAT_ATTACK_TARGET = 10027
local ITEM_ID_STAT_RANGE = 10028

local SELECTED_STROKE_COLOR = Color3.fromRGB(255, 255, 255)
local SELECTED_STROKE_THICKNESS = 3

local DISABLED_BUTTON_COLOR = ColorConstants.Hud.CostLocked
local INSUFFICIENT_TEXT_COLOR = ColorConstants.Hud.ResultLose
local ETC_REMOVE_BUTTON_COLOR = Color3.fromRGB(220, 0, 0)
local ETC_USE_BUTTON_COLOR = Color3.fromRGB(255, 215, 90)

local REMOTE_FOLDER_NAME = "DeckRemotes"
local PURCHASE_OR_LEVEL_UP_REMOTE_NAME = "PurchaseOrLevelUpUnit"
local ASSIGN_DECK_UNIT_REMOTE_NAME = "AssignDeckUnit"
local REMOVE_DECK_UNIT_REMOTE_NAME = "RemoveDeckUnit"

local DECK_SLOT_SHAKE_OFFSET = 8
local DECK_SLOT_SHAKE_STEP_SECONDS = 0.08

local LOCKED_TEXT_TRANSPARENCY = 0.45
local LOCKED_BACKGROUND_BONUS = 0.28
local LOCKED_PORTRAIT_TRANSPARENCY = 0.45
local LOCKED_STROKE_TRANSPARENCY = 0.35
local DISABLED_TEXT_COLOR = ColorConstants.Hud.TextMuted

type ImageGui = ImageLabel | ImageButton

type UnitRowRefs = {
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
	UnitId: number,
}

type InfoValueRefs = {
	TitleLabel: TextLabel,
	ValueLabel: TextLabel,
}

type InfoStatRefs = {
	Frame: Frame,
	Icon: ImageLabel,
	TitleLabel: TextLabel,
	ValueLabel: TextLabel,
	AddValueLabel: TextLabel?,
}

type InfoPanelRefs = {
	Frame: Frame,
	UnitFrame: ViewportFrame?,
	UnitFrameInput: GuiObject?,
	NameLabel: TextLabel,
	LevelLabel: TextLabel,
	Grade: InfoValueRefs,
	UnitType: InfoValueRefs,
	Stats: { InfoStatRefs },
}

type CurrencyInfoRefs = {
	Frame: Frame,
	Icon: ImageLabel,
	ImageButton: ImageButton,
	AmountLabel: TextLabel,
}

type LevelUpButtonRefs = {
	Button: TextButton,
	LevelUpLabel: TextLabel,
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

type InfoButtonFrameRefs = {
	ButtonFrame: Frame,
	LevelUpButton: LevelUpButtonRefs,
	EtcButton: TextButton,
	EtcStroke: UIStroke?,
	DefaultEtcBackgroundColor: Color3,
	DefaultEtcBackgroundTransparency: number,
	DefaultEtcTextColor: Color3,
	DefaultEtcStrokeColor: Color3?,
}

type DeckSlotRefs = {
	SlotFrame: Frame,
	SlotIndex: number,
	UnitCard: UnitRowRefs?,
	DefaultPosition: UDim2,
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
	Info: InfoPanelRefs?,
	InfoButtonFrame: InfoButtonFrameRefs?,
}

local DeckGuiUIController = {}

local uiRefs: DeckGuiUIRefs? = nil
local localPlayer: Player? = nil
local selectedUnitId: number? = nil
local isInitialized = false
local isPlayerDataBound = false
local listRowSelectionConnections: { RBXScriptConnection } = {}
local deckSlotPickConnections: { RBXScriptConnection } = {}
local deckSlotShakeTweens: { Tween } = {}

local purchaseOrLevelUpRemote: RemoteEvent? = nil
local assignDeckUnitRemote: RemoteEvent? = nil
local removeDeckUnitRemote: RemoteEvent? = nil

local loadedPreviewUnitId: number? = nil
local previewRequestId = 0

local isDeckSlotPickMode = false
local deckSlotPickUnitId: number? = nil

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
	(icon :: ImageLabel).ImageTransparency = if applied then 0 else 1
end

local function resolveCurrencyInfo(frame: Instance): CurrencyInfoRefs?
	if not frame:IsA("Frame") then
		warn(`[{CONTEXT_NAME}] {frame.Name} Frame 형식이 올바르지 않습니다.`)
		return nil
	end

	local icon = asImageLabel(frame:FindFirstChild("Icon"), `{frame.Name}.Icon`)
	local imageButton = asImageButton(frame:FindFirstChild("ImageButton"), `{frame.Name}.ImageButton`)
	local amountLabel = frame:FindFirstChild("AmountLabel")
	if icon == nil or imageButton == nil then
		return nil
	end
	if amountLabel == nil or not amountLabel:IsA("TextLabel") then
		warn(`[{CONTEXT_NAME}] {frame.Name} AmountLabel(TextLabel) 을 찾지 못했습니다.`)
		return nil
	end

	return {
		Frame = frame,
		Icon = icon,
		ImageButton = imageButton,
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
	return DeckDataUtil.getSlotUnitId(deck, slotIndex)
end

local function formatStatNumber(value: number): string
	if value == math.floor(value) then
		return tostring(math.floor(value))
	end

	return string.format("%.1f", value)
end

local function formatAddValue(currentValue: number, nextValue: number): string?
	local delta = nextValue - currentValue
	if delta <= 0 then
		return nil
	end

	return `+{formatStatNumber(delta)}`
end

local function getOwnedUnitLevel(data: PlayerData, unitId: number): number?
	local unitRecord = data.Units[PlayerDataSchema.unitKey(unitId)]
	if unitRecord == nil then
		return nil
	end

	return unitRecord.Level
end

local function getUnitMaxLevel(unitId: number): number?
	local unitStats = UnitData.getUnit(unitId)
	if unitStats == nil then
		return nil
	end

	local gradeStats = GradeData.getGrade(unitStats.Grade)
	if gradeStats == nil then
		return nil
	end

	return gradeStats.MaxLevel
end

local function isUnitAtMaxLevel(unitId: number, level: number): boolean
	local maxLevel = getUnitMaxLevel(unitId)
	if maxLevel == nil then
		return false
	end

	return level >= maxLevel
end

local function getLocalizedMoveTypeText(moveType: Enums.MoveType, player: Player): string
	if moveType == Enums.MoveType.Fix then
		return Localization.getTextAsync(LocalizationKeys.UI.Deck.Building, player)
	end

	if moveType == Enums.MoveType.Fire then
		return Localization.getTextAsync(LocalizationKeys.UI.Deck.Skill, player)
	end

	return Localization.getTextAsync(LocalizationKeys.UI.Deck.Unit, player)
end

local function getLocalizedAttackTypeText(attackType: Enums.AttackType, player: Player): string
	if attackType == Enums.AttackType.All then
		return Localization.getTextAsync(LocalizationKeys.UI.Deck.All, player)
	end

	if attackType == Enums.AttackType.Tower then
		return Localization.getTextAsync(LocalizationKeys.UI.Deck.Tower, player)
	end

	return Localization.getTextAsync(LocalizationKeys.UI.Deck.Ground, player)
end

local function getLocalizedRangeText(unitStats: UnitData.UnitStats, player: Player): string
	if unitStats.RangeType == Enums.RangeType.Melee then
		local meleeText = Localization.getTextAsync(LocalizationKeys.UI.Deck.Melee, player)
		return `{meleeText}({unitStats.Range})`
	end

	return tostring(unitStats.Range)
end

local function clearStatAddValues(info: InfoPanelRefs)
	for _, stat in info.Stats do
		if stat.AddValueLabel ~= nil then
			stat.AddValueLabel.Text = ""
		end
	end
end

local function applyInfoFixedStats(info: InfoPanelRefs, unitStats: UnitData.UnitStats, player: Player)
	local secondText = Localization.getTextAsync(LocalizationKeys.UI.Deck.Second, player)
	info.Stats[4].ValueLabel.Text = `{formatStatNumber(unitStats.AttackSpeed)} {secondText}`
	info.Stats[5].ValueLabel.Text = getLocalizedAttackTypeText(unitStats.AttackType, player)
	info.Stats[6].ValueLabel.Text = getLocalizedRangeText(unitStats, player)
end

local function applyInfoBaseStats(info: InfoPanelRefs, unitStats: UnitData.UnitStats)
	local fireRate = unitStats.AttackSpeed
	local baseDamage = unitStats.Damage
	local baseHp = unitStats.Hp
	local baseDps = if fireRate > 0 then baseDamage / fireRate else baseDamage

	info.Stats[1].ValueLabel.Text = formatStatNumber(baseDamage)
	info.Stats[2].ValueLabel.Text = formatStatNumber(baseDps)
	info.Stats[3].ValueLabel.Text = formatStatNumber(baseHp)
	clearStatAddValues(info)
end

local function resolveInfoValueGroup(frame: Instance, groupName: string): InfoValueRefs?
	if not frame:IsA("Frame") then
		warn(`[{CONTEXT_NAME}] {groupName} Frame 형식이 올바르지 않습니다.`)
		return nil
	end

	local titleLabel = asTextLabel(frame:FindFirstChild("TitleLabel"), `{groupName}.TitleLabel`)
	local valueLabel = asTextLabel(frame:FindFirstChild("ValueLabel"), `{groupName}.ValueLabel`)
	if titleLabel == nil or valueLabel == nil then
		return nil
	end

	return {
		TitleLabel = titleLabel,
		ValueLabel = valueLabel,
	}
end

local function resolveInfoStat(statFrame: Instance, statName: string): InfoStatRefs?
	if not statFrame:IsA("Frame") then
		warn(`[{CONTEXT_NAME}] {statName} Frame 형식이 올바르지 않습니다.`)
		return nil
	end

	local iconFrame = asFrame(statFrame:FindFirstChild("IconFrame"), `{statName}.IconFrame`)
	if iconFrame == nil then
		return nil
	end

	local icon = asImageLabel(iconFrame:FindFirstChild("ImageLabel"), `{statName}.IconFrame.ImageLabel`)
	local titleLabel = asTextLabel(statFrame:FindFirstChild("DamageTitleLabel"), `{statName}.DamageTitleLabel`)
	local valueLabel = asTextLabel(statFrame:FindFirstChild("DamageValueLabel"), `{statName}.DamageValueLabel`)
	if icon == nil or titleLabel == nil or valueLabel == nil then
		return nil
	end

	local addValueLabel = statFrame:FindFirstChild("AddValueLabel")
	local resolvedAddValueLabel = if addValueLabel ~= nil and addValueLabel:IsA("TextLabel") then addValueLabel else nil

	return {
		Frame = statFrame,
		Icon = icon,
		TitleLabel = titleLabel,
		ValueLabel = valueLabel,
		AddValueLabel = resolvedAddValueLabel,
	}
end

local function resolveInfoPanel(mainPanel: Frame): InfoPanelRefs?
	local infoFrame = mainPanel:FindFirstChild(INFO_FRAME_NAME)
	if infoFrame == nil or not infoFrame:IsA("Frame") then
		warn(`[{CONTEXT_NAME}] MainPanel.{INFO_FRAME_NAME} Frame 을 찾지 못했습니다.`)
		return nil
	end

	local titleFrame = asFrame(infoFrame:FindFirstChild("TitleFrame"), "Info.TitleFrame")
	local statFrame = asFrame(infoFrame:FindFirstChild("StatFrame"), "Info.StatFrame")
	if titleFrame == nil or statFrame == nil then
		return nil
	end

	local nameLabel = asTextLabel(titleFrame:FindFirstChild("Name"), "Info.TitleFrame.Name")
	local levelLabel = asTextLabel(titleFrame:FindFirstChild("Level"), "Info.TitleFrame.Level")
	if nameLabel == nil or levelLabel == nil then
		return nil
	end

	local gradeFrame = titleFrame:FindFirstChild("Grade")
	local unitTypeFrame = titleFrame:FindFirstChild("UnitType")
	local gradeGroup = if gradeFrame ~= nil then resolveInfoValueGroup(gradeFrame, "Info.TitleFrame.Grade") else nil
	local unitTypeGroup = if unitTypeFrame ~= nil then resolveInfoValueGroup(unitTypeFrame, "Info.TitleFrame.UnitType") else nil
	if gradeGroup == nil or unitTypeGroup == nil then
		return nil
	end

	local unitFrameContainer = infoFrame:FindFirstChild("UnitFrame")
	local unitViewport: ViewportFrame? = nil
	if unitFrameContainer == nil then
		warn(`[{CONTEXT_NAME}] Info.UnitFrame 를 찾지 못했습니다.`)
	elseif unitFrameContainer:IsA("ViewportFrame") then
		unitViewport = unitFrameContainer
	elseif unitFrameContainer:IsA("Frame") then
		local viewportChild = unitFrameContainer:FindFirstChildWhichIsA("ViewportFrame", true)
		if viewportChild ~= nil then
			unitViewport = viewportChild
		else
			warn(`[{CONTEXT_NAME}] Info.UnitFrame ViewportFrame 을 찾지 못했습니다.`)
		end
	else
		warn(`[{CONTEXT_NAME}] Info.UnitFrame 형식이 올바르지 않습니다.`)
	end

	if unitFrameContainer ~= nil and unitFrameContainer:IsA("GuiObject") then
		unitFrameContainer.Visible = true
	end

	local stats: { InfoStatRefs } = {}
	for statIndex = 1, 6 do
		local statChild = statFrame:FindFirstChild(`Stat{statIndex}`)
		if statChild == nil then
			warn(`[{CONTEXT_NAME}] Info.StatFrame.Stat{statIndex} Frame 을 찾지 못했습니다.`)
			return nil
		end

		local statRefs = resolveInfoStat(statChild, `Info.StatFrame.Stat{statIndex}`)
		if statRefs == nil then
			return nil
		end

		table.insert(stats, statRefs)
	end

	local unitFrameInput: GuiObject? = nil
	if unitFrameContainer ~= nil and unitFrameContainer:IsA("GuiObject") then
		unitFrameInput = unitFrameContainer
	elseif unitViewport ~= nil then
		unitFrameInput = unitViewport :: GuiObject
	end

	return {
		Frame = infoFrame,
		UnitFrame = unitViewport,
		UnitFrameInput = unitFrameInput,
		NameLabel = nameLabel,
		LevelLabel = levelLabel,
		Grade = gradeGroup,
		UnitType = unitTypeGroup,
		Stats = stats,
	}
end

local function clearInfoDynamicTexts(info: InfoPanelRefs)
	info.NameLabel.Text = ""
	info.LevelLabel.Text = ""
	info.Grade.ValueLabel.Text = ""
	info.UnitType.ValueLabel.Text = ""

	for _, stat in info.Stats do
		stat.ValueLabel.Text = ""
		if stat.AddValueLabel ~= nil then
			stat.AddValueLabel.Text = ""
		end
	end
end

local function applyInfoStaticLabels(info: InfoPanelRefs, player: Player)
	info.Grade.TitleLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Deck.Grade, player)
	info.UnitType.TitleLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Deck.UnitType, player)

	local statItemIds = {
		ITEM_ID_STAT_DAMAGE,
		ITEM_ID_STAT_DPS,
		ITEM_ID_STAT_HP,
		ITEM_ID_STAT_ATTACK_SPEED,
		ITEM_ID_STAT_ATTACK_TARGET,
		ITEM_ID_STAT_RANGE,
	}
	local statTitleKeys = {
		LocalizationKeys.UI.Deck.Damage,
		LocalizationKeys.UI.Deck.DamagePerSecond,
		LocalizationKeys.UI.Deck.Hp,
		LocalizationKeys.UI.Deck.AttackSpeed,
		LocalizationKeys.UI.Deck.AttackTarget,
		LocalizationKeys.UI.Deck.Range,
	}

	for index, stat in info.Stats do
		stat.TitleLabel.Text = Localization.getTextAsync(statTitleKeys[index], player)
		applyItemIcon(stat.Icon, statItemIds[index], `Info.StatFrame.Stat{index}.IconFrame.ImageLabel`)
	end
end

local function applyInfoPanel(refs: DeckGuiUIRefs, data: PlayerData?)
	local info = refs.Info
	if info == nil then
		return
	end

	local player = localPlayer
	if player == nil then
		clearInfoDynamicTexts(info)
		return
	end

	local unitId = selectedUnitId
	if unitId == nil or data == nil then
		clearInfoDynamicTexts(info)
		return
	end

	local unitStats = UnitData.getUnit(unitId)
	if unitStats == nil then
		clearInfoDynamicTexts(info)
		return
	end

	local unitName = UnitData.getLocalizedName(unitId, player)
	info.NameLabel.Text = if unitName ~= nil then unitName else ""

	local ownedLevel = getOwnedUnitLevel(data, unitId)
	info.LevelLabel.Text = if ownedLevel ~= nil then `Lv.{ownedLevel}` else ""

	local gradeName = GradeData.getLocalizedName(unitStats.Grade, player)
	info.Grade.ValueLabel.Text = if gradeName ~= nil then gradeName else ""
	info.UnitType.ValueLabel.Text = getLocalizedMoveTypeText(unitStats.MoveType, player)

	if ownedLevel == nil then
		applyInfoBaseStats(info, unitStats)
		applyInfoFixedStats(info, unitStats, player)
		return
	end

	local currentStats = StatUtil.getUnitStats(unitId, ownedLevel)
	local nextStats = StatUtil.getUnitStats(unitId, ownedLevel + 1)
	if currentStats == nil then
		clearInfoDynamicTexts(info)
		return
	end

	local fireRate = unitStats.AttackSpeed
	local atMaxLevel = isUnitAtMaxLevel(unitId, ownedLevel)

	local currentDamage = currentStats.Damage
	local currentHp = currentStats.Hp
	local currentDps = if fireRate > 0 then currentDamage / fireRate else currentDamage

	info.Stats[1].ValueLabel.Text = formatStatNumber(currentDamage)
	local damageAddLabel = info.Stats[1].AddValueLabel
	if damageAddLabel ~= nil then
		if atMaxLevel or nextStats == nil then
			damageAddLabel.Text = ""
		else
			local addText = formatAddValue(currentDamage, nextStats.Damage)
			damageAddLabel.Text = if addText ~= nil then addText else ""
		end
	end

	info.Stats[2].ValueLabel.Text = formatStatNumber(currentDps)
	local dpsAddLabel = info.Stats[2].AddValueLabel
	if dpsAddLabel ~= nil then
		if atMaxLevel or nextStats == nil or fireRate <= 0 then
			dpsAddLabel.Text = ""
		else
			local nextDps = nextStats.Damage / fireRate
			local addText = formatAddValue(currentDps, nextDps)
			dpsAddLabel.Text = if addText ~= nil then addText else ""
		end
	end

	info.Stats[3].ValueLabel.Text = formatStatNumber(currentHp)
	local hpAddLabel = info.Stats[3].AddValueLabel
	if hpAddLabel ~= nil then
		if atMaxLevel or nextStats == nil then
			hpAddLabel.Text = ""
		else
			local addText = formatAddValue(currentHp, nextStats.Hp)
			hpAddLabel.Text = if addText ~= nil then addText else ""
		end
	end

	applyInfoFixedStats(info, unitStats, player)
end

local function ensureUnitFrameVisible(refs: DeckGuiUIRefs)
	local info = refs.Info
	if info == nil then
		return
	end

	local unitFrame = info.Frame:FindFirstChild("UnitFrame")
	if unitFrame ~= nil and unitFrame:IsA("GuiObject") then
		unitFrame.Visible = true
	end
end

local function clearUnitPreview(refs: DeckGuiUIRefs)
	previewRequestId += 1
	loadedPreviewUnitId = nil

	local info = refs.Info
	if info ~= nil and info.UnitFrame ~= nil then
		UnitViewportPreviewUtil.clear(info.UnitFrame)
	end
end

local function applyUnitPreview(refs: DeckGuiUIRefs, unitId: number)
	local info = refs.Info
	if info == nil or info.UnitFrame == nil then
		return
	end

	UnitViewportPreviewUtil.showUnit(info.UnitFrame, unitId, info.UnitFrameInput)
	loadedPreviewUnitId = unitId
end

local function scheduleDeferredUnitPreview(refs: DeckGuiUIRefs)
	local unitId = selectedUnitId
	if unitId == nil then
		clearUnitPreview(refs)
		return
	end

	if loadedPreviewUnitId == unitId then
		return
	end

	previewRequestId += 1
	local requestId = previewRequestId

	task.defer(function()
		if requestId ~= previewRequestId then
			return
		end

		if uiRefs ~= refs then
			return
		end

		if selectedUnitId ~= unitId then
			return
		end

		local info = refs.Info
		if info == nil or info.UnitFrame == nil or not info.Frame.Visible then
			return
		end

		applyUnitPreview(refs, unitId)
	end)
end

local function applyInfoVisibility(refs: DeckGuiUIRefs)
	local info = refs.Info
	if info == nil then
		return
	end

	local hasSelection = selectedUnitId ~= nil
	info.Frame.Visible = hasSelection

	if hasSelection then
		ensureUnitFrameVisible(refs)
	else
		clearUnitPreview(refs)
	end
end

local function ensureDeckRemotes()
	if purchaseOrLevelUpRemote ~= nil then
		return
	end

	local folder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 30)
	if folder == nil then
		warn(`[{CONTEXT_NAME}] {REMOTE_FOLDER_NAME} Folder 를 찾지 못했습니다.`)
		return
	end

	local purchaseRemote = folder:WaitForChild(PURCHASE_OR_LEVEL_UP_REMOTE_NAME, 30)
	local assignRemote = folder:WaitForChild(ASSIGN_DECK_UNIT_REMOTE_NAME, 30)
	local removeRemote = folder:WaitForChild(REMOVE_DECK_UNIT_REMOTE_NAME, 30)
	if purchaseRemote == nil or assignRemote == nil or removeRemote == nil then
		warn(`[{CONTEXT_NAME}] Deck RemoteEvent 를 찾지 못했습니다.`)
		return
	end

	if
		not purchaseRemote:IsA("RemoteEvent")
		or not assignRemote:IsA("RemoteEvent")
		or not removeRemote:IsA("RemoteEvent")
	then
		warn(`[{CONTEXT_NAME}] Deck RemoteEvent 형식이 올바르지 않습니다.`)
		return
	end

	purchaseOrLevelUpRemote = purchaseRemote
	assignDeckUnitRemote = assignRemote
	removeDeckUnitRemote = removeRemote
end

local function resolveLevelUpButton(button: TextButton): LevelUpButtonRefs?
	local levelUpLabel = asTextLabel(button:FindFirstChild("LevelUpLabel"), "LevelUpButton.LevelUpLabel")
	local priceLabel = asTextLabel(button:FindFirstChild("PriceLabel"), "LevelUpButton.PriceLabel")
	local goldIcon = asImageLabel(button:FindFirstChild("ImageLabel"), "LevelUpButton.ImageLabel")
	if levelUpLabel == nil or priceLabel == nil or goldIcon == nil then
		return nil
	end

	local stroke = button:FindFirstChildOfClass("UIStroke")

	return {
		Button = button,
		LevelUpLabel = levelUpLabel,
		PriceLabel = priceLabel,
		GoldIcon = goldIcon,
		Stroke = stroke,
		DefaultBackgroundColor = button.BackgroundColor3,
		DefaultBackgroundTransparency = button.BackgroundTransparency,
		DefaultLabelColor = levelUpLabel.TextColor3,
		DefaultPriceColor = priceLabel.TextColor3,
		DefaultGoldIconColor = goldIcon.ImageColor3,
		DefaultStrokeColor = if stroke ~= nil then stroke.Color else nil,
	}
end

local function resolveInfoButtonFrame(infoFrame: Frame): InfoButtonFrameRefs?
	local buttonFrame = asFrame(infoFrame:FindFirstChild("ButtonFrame"), "Info.ButtonFrame")
	if buttonFrame == nil then
		return nil
	end

	local levelUpButton = asTextButton(buttonFrame:FindFirstChild("LevelUpButton"), "Info.ButtonFrame.LevelUpButton")
	local etcButton = asTextButton(buttonFrame:FindFirstChild("EtcButton"), "Info.ButtonFrame.EtcButton")
	if levelUpButton == nil or etcButton == nil then
		return nil
	end

	local levelUpRefs = resolveLevelUpButton(levelUpButton)
	if levelUpRefs == nil then
		return nil
	end

	local etcStroke = etcButton:FindFirstChildOfClass("UIStroke")

	return {
		ButtonFrame = buttonFrame,
		LevelUpButton = levelUpRefs,
		EtcButton = etcButton,
		EtcStroke = etcStroke,
		DefaultEtcBackgroundColor = etcButton.BackgroundColor3,
		DefaultEtcBackgroundTransparency = etcButton.BackgroundTransparency,
		DefaultEtcTextColor = etcButton.TextColor3,
		DefaultEtcStrokeColor = if etcStroke ~= nil then etcStroke.Color else nil,
	}
end

local function getLevelUpCost(data: PlayerData, unitId: number, unitStats: UnitData.UnitStats): number?
	local unitKey = PlayerDataSchema.unitKey(unitId)
	local unitRecord = data.Units[unitKey]

	if unitRecord == nil then
		if unitStats.UnitAcquisitionType ~= Enums.UnitAcquisitionType.GoldPurchase then
			return nil
		end

		return math.max(math.floor(unitStats.Price), 0)
	end

	local ownedLevel = unitRecord.Level
	if isUnitAtMaxLevel(unitId, ownedLevel) then
		return nil
	end

	local nextLevelRow = UnitLevelData.getLevel(ownedLevel + 1)
	if nextLevelRow == nil then
		return nil
	end

	return math.max(math.floor(nextLevelRow.ReqGold), 0)
end

local function applyLevelUpButtonVisual(buttonRefs: LevelUpButtonRefs, enabled: boolean, hasInsufficientGold: boolean)
	local button = buttonRefs.Button

	button.Active = enabled
	button.AutoButtonColor = false
	button.Selectable = enabled

	if enabled then
		button.BackgroundColor3 = buttonRefs.DefaultBackgroundColor
		button.BackgroundTransparency = buttonRefs.DefaultBackgroundTransparency
		buttonRefs.LevelUpLabel.TextColor3 = buttonRefs.DefaultLabelColor
		buttonRefs.LevelUpLabel.TextTransparency = 0
		buttonRefs.PriceLabel.TextColor3 = buttonRefs.DefaultPriceColor
		buttonRefs.PriceLabel.TextTransparency = 0
		buttonRefs.GoldIcon.ImageColor3 = buttonRefs.DefaultGoldIconColor
		buttonRefs.GoldIcon.ImageTransparency = 0

		local stroke = buttonRefs.Stroke
		if stroke ~= nil and buttonRefs.DefaultStrokeColor ~= nil then
			stroke.Color = buttonRefs.DefaultStrokeColor
			stroke.Transparency = 0
			stroke.Enabled = true
		end

		return
	end

	button.BackgroundColor3 = DISABLED_BUTTON_COLOR
	button.BackgroundTransparency = math.clamp(buttonRefs.DefaultBackgroundTransparency + 0.1, 0, 0.45)
	buttonRefs.LevelUpLabel.TextColor3 = DISABLED_TEXT_COLOR
	buttonRefs.LevelUpLabel.TextTransparency = 0.15
	buttonRefs.PriceLabel.TextColor3 = if hasInsufficientGold then INSUFFICIENT_TEXT_COLOR else DISABLED_TEXT_COLOR
	buttonRefs.PriceLabel.TextTransparency = if hasInsufficientGold then 0 else 0.15
	buttonRefs.GoldIcon.ImageColor3 = buttonRefs.DefaultGoldIconColor
	buttonRefs.GoldIcon.ImageTransparency = 0

	local stroke = buttonRefs.Stroke
	if stroke ~= nil then
		stroke.Color = DISABLED_TEXT_COLOR
		stroke.Transparency = 0.35
		stroke.Enabled = true
	end
end

local function applyEtcButtonVisual(
	buttonRefs: InfoButtonFrameRefs,
	enabled: boolean,
	isRemoveMode: boolean,
	player: Player
)
	local etcButton = buttonRefs.EtcButton

	etcButton.Active = enabled
	etcButton.AutoButtonColor = false
	etcButton.Selectable = enabled

	if not enabled then
		etcButton.BackgroundColor3 = DISABLED_BUTTON_COLOR
		etcButton.BackgroundTransparency = math.clamp(buttonRefs.DefaultEtcBackgroundTransparency + 0.1, 0, 0.45)
		etcButton.TextColor3 = DISABLED_TEXT_COLOR
		etcButton.TextTransparency = 0.15

		local stroke = buttonRefs.EtcStroke
		if stroke ~= nil then
			stroke.Color = DISABLED_TEXT_COLOR
			stroke.Transparency = 0.35
			stroke.Enabled = true
		end

		return
	end

	if isRemoveMode then
		etcButton.Text = Localization.getTextAsync(LocalizationKeys.UI.Deck.Remove, player)
		etcButton.BackgroundColor3 = ETC_REMOVE_BUTTON_COLOR
	else
		etcButton.Text = Localization.getTextAsync(LocalizationKeys.UI.Deck.Use, player)
		etcButton.BackgroundColor3 = ETC_USE_BUTTON_COLOR
	end

	etcButton.BackgroundTransparency = buttonRefs.DefaultEtcBackgroundTransparency
	etcButton.TextColor3 = buttonRefs.DefaultEtcTextColor
	etcButton.TextTransparency = 0

	local stroke = buttonRefs.EtcStroke
	if stroke ~= nil then
		if buttonRefs.DefaultEtcStrokeColor ~= nil then
			stroke.Color = buttonRefs.DefaultEtcStrokeColor
		end
		stroke.Transparency = 0
		stroke.Enabled = true
	end
end

local function applyInfoButtonFrame(refs: DeckGuiUIRefs, data: PlayerData?)
	local infoButton = refs.InfoButtonFrame
	if infoButton == nil then
		return
	end

	local player = localPlayer
	local unitId = selectedUnitId
	local hasSelection = unitId ~= nil and data ~= nil and player ~= nil

	infoButton.ButtonFrame.Active = hasSelection

	if not hasSelection or unitId == nil or data == nil or player == nil then
		infoButton.LevelUpButton.LevelUpLabel.Text = ""
		infoButton.LevelUpButton.PriceLabel.Text = ""
		applyLevelUpButtonVisual(infoButton.LevelUpButton, false, false)
		if player ~= nil then
			applyEtcButtonVisual(infoButton, false, false, player)
		end
		return
	end

	local unitStats = UnitData.getUnit(unitId)
	if unitStats == nil then
		infoButton.LevelUpButton.LevelUpLabel.Text = ""
		infoButton.LevelUpButton.PriceLabel.Text = ""
		applyLevelUpButtonVisual(infoButton.LevelUpButton, false, false)
		applyEtcButtonVisual(infoButton, false, false, player)
		return
	end

	local unitKey = PlayerDataSchema.unitKey(unitId)
	local unitRecord = data.Units[unitKey]
	local ownedLevel = if unitRecord ~= nil then unitRecord.Level else nil
	local isOwned = unitRecord ~= nil
	local isInDeck = DeckDataUtil.isUnitInDeck(data.Deck, unitId)
	local cost = getLevelUpCost(data, unitId, unitStats)
	local hasInsufficientGold = cost ~= nil and data.Items.Gold < cost

	if not isOwned then
		if unitStats.UnitAcquisitionType == Enums.UnitAcquisitionType.GoldPurchase then
			infoButton.LevelUpButton.LevelUpLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Deck.Buy, player)
			infoButton.LevelUpButton.PriceLabel.Text = if cost ~= nil then CurrencyUtil.format(cost) else ""
			applyLevelUpButtonVisual(infoButton.LevelUpButton, not hasInsufficientGold, hasInsufficientGold)
		else
			infoButton.LevelUpButton.LevelUpLabel.Text = ""
			infoButton.LevelUpButton.PriceLabel.Text = ""
			applyLevelUpButtonVisual(infoButton.LevelUpButton, false, false)
		end

		applyEtcButtonVisual(infoButton, false, false, player)
		return
	end

	if ownedLevel ~= nil and isUnitAtMaxLevel(unitId, ownedLevel) then
		infoButton.LevelUpButton.LevelUpLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Deck.MaxLevel, player)
		infoButton.LevelUpButton.PriceLabel.Text = ""
		applyLevelUpButtonVisual(infoButton.LevelUpButton, false, false)
	else
		infoButton.LevelUpButton.LevelUpLabel.Text = Localization.getTextAsync(LocalizationKeys.UI.Deck.LevelUp, player)
		infoButton.LevelUpButton.PriceLabel.Text = if cost ~= nil then CurrencyUtil.format(cost) else ""
		applyLevelUpButtonVisual(infoButton.LevelUpButton, not hasInsufficientGold, hasInsufficientGold)
	end

	applyEtcButtonVisual(infoButton, true, isInDeck, player)
end

local function stopDeckSlotShake(refs: DeckGuiUIRefs)
	for _, tween in deckSlotShakeTweens do
		tween:Cancel()
	end
	table.clear(deckSlotShakeTweens)

	for _, slot in refs.DeckSlots do
		slot.SlotFrame.Position = slot.DefaultPosition
	end
end

local function startDeckSlotShake(refs: DeckGuiUIRefs)
	stopDeckSlotShake(refs)

	for _, slot in refs.DeckSlots do
		local slotFrame = slot.SlotFrame
		local defaultPosition = slot.DefaultPosition
		local leftPosition = UDim2.new(
			defaultPosition.X.Scale,
			defaultPosition.X.Offset - DECK_SLOT_SHAKE_OFFSET,
			defaultPosition.Y.Scale,
			defaultPosition.Y.Offset
		)
		local rightPosition = UDim2.new(
			defaultPosition.X.Scale,
			defaultPosition.X.Offset + DECK_SLOT_SHAKE_OFFSET,
			defaultPosition.Y.Scale,
			defaultPosition.Y.Offset
		)

		local leftTween = TweenService:Create(
			slotFrame,
			TweenInfo.new(DECK_SLOT_SHAKE_STEP_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
			{ Position = leftPosition }
		)
		local rightTween = TweenService:Create(
			slotFrame,
			TweenInfo.new(DECK_SLOT_SHAKE_STEP_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut),
			{ Position = rightPosition }
		)

		leftTween.Completed:Connect(function(playbackState)
			if playbackState == Enum.PlaybackState.Completed and isDeckSlotPickMode then
				rightTween:Play()
			end
		end)
		rightTween.Completed:Connect(function(playbackState)
			if playbackState == Enum.PlaybackState.Completed and isDeckSlotPickMode then
				leftTween:Play()
			end
		end)

		table.insert(deckSlotShakeTweens, leftTween)
		table.insert(deckSlotShakeTweens, rightTween)
		leftTween:Play()
	end
end

local function clearDeckSlotPickConnections()
	for _, connection in deckSlotPickConnections do
		connection:Disconnect()
	end
	table.clear(deckSlotPickConnections)
end

local function exitDeckSlotPickMode(refs: DeckGuiUIRefs?)
	isDeckSlotPickMode = false
	deckSlotPickUnitId = nil

	if refs ~= nil then
		stopDeckSlotShake(refs)
	end
end

local function enterDeckSlotPickMode(refs: DeckGuiUIRefs, unitId: number)
	isDeckSlotPickMode = true
	deckSlotPickUnitId = unitId
	startDeckSlotShake(refs)
end

local function requestAssignDeckUnit(unitId: number, slotIndex: number)
	ensureDeckRemotes()
	if assignDeckUnitRemote ~= nil then
		assignDeckUnitRemote:FireServer(unitId, slotIndex)
	end
end

local function requestRemoveDeckUnit(unitId: number)
	ensureDeckRemotes()
	if removeDeckUnitRemote ~= nil then
		removeDeckUnitRemote:FireServer(unitId)
	end
end

local function requestPurchaseOrLevelUp(unitId: number)
	ensureDeckRemotes()
	if purchaseOrLevelUpRemote ~= nil then
		purchaseOrLevelUpRemote:FireServer(unitId)
	end
end

local function onDeckSlotPickActivated(refs: DeckGuiUIRefs, slotIndex: number)
	if not isDeckSlotPickMode or deckSlotPickUnitId == nil then
		return
	end

	local unitId = deckSlotPickUnitId
	exitDeckSlotPickMode(refs)
	requestAssignDeckUnit(unitId, slotIndex)
end

local function bindDeckSlotPickInputs(refs: DeckGuiUIRefs)
	clearDeckSlotPickConnections()

	for _, slot in refs.DeckSlots do
		table.insert(
			deckSlotPickConnections,
			slot.SlotFrame.InputBegan:Connect(function(input: InputObject)
				if not isDeckSlotPickMode then
					return
				end

				if
					input.UserInputType ~= Enum.UserInputType.MouseButton1
					and input.UserInputType ~= Enum.UserInputType.Touch
				then
					return
				end

				onDeckSlotPickActivated(refs, slot.SlotIndex)
			end)
		)
	end
end

local function onLevelUpButtonActivated(refs: DeckGuiUIRefs)
	local unitId = selectedUnitId
	if unitId == nil then
		return
	end

	local data = PlayerDataController.get()
	if data == nil then
		return
	end

	local unitStats = UnitData.getUnit(unitId)
	if unitStats == nil then
		return
	end

	local cost = getLevelUpCost(data, unitId, unitStats)
	if cost == nil or data.Items.Gold < cost then
		if cost ~= nil and data.Items.Gold < cost then
			SoundManager.playSfx("UIError")
		end
		return
	end

	requestPurchaseOrLevelUp(unitId)
end

local function onEtcButtonActivated(refs: DeckGuiUIRefs)
	local unitId = selectedUnitId
	if unitId == nil then
		return
	end

	local data = PlayerDataController.get()
	if data == nil then
		return
	end

	local unitKey = PlayerDataSchema.unitKey(unitId)
	if data.Units[unitKey] == nil then
		return
	end

	if DeckDataUtil.isUnitInDeck(data.Deck, unitId) then
		exitDeckSlotPickMode(refs)
		requestRemoveDeckUnit(unitId)
		return
	end

	local emptySlotIndex = DeckDataUtil.findFirstEmptySlot(data.Deck)
	if emptySlotIndex ~= nil then
		exitDeckSlotPickMode(refs)
		requestAssignDeckUnit(unitId, emptySlotIndex)
		return
	end

	enterDeckSlotPickMode(refs, unitId)
end

local function applyUnitRowSelectionVisual(row: UnitRowRefs, isSelected: boolean)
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
		stroke.Color = row.DefaultStrokeColor
	end
	stroke.Thickness = row.DefaultStrokeThickness
	stroke.Transparency = row.DefaultStrokeTransparency
	stroke.Enabled = true
end

local function applySelectionVisuals(refs: DeckGuiUIRefs)
	for unitId, row in refs.UnitRowsById do
		applyUnitRowSelectionVisual(row, unitId == selectedUnitId)
	end

	for _, slot in refs.DeckSlots do
		local card = slot.UnitCard
		if card ~= nil then
			applyUnitRowSelectionVisual(card, card.UnitId == selectedUnitId)
		end
	end
end

local function setSelectedUnit(refs: DeckGuiUIRefs, unitId: number?)
	if unitId ~= selectedUnitId then
		exitDeckSlotPickMode(refs)
	end

	selectedUnitId = unitId
	applySelectionVisuals(refs)
	applyInfoVisibility(refs)

	local data = PlayerDataController.get()
	applyInfoPanel(refs, data)
	applyInfoButtonFrame(refs, data)
	scheduleDeferredUnitPreview(refs)
end

local function bindUnitCardSelection(refs: DeckGuiUIRefs, row: UnitRowRefs, deckSlotIndex: number?)
	row.Frame.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end

		if isDeckSlotPickMode and deckSlotIndex ~= nil then
			onDeckSlotPickActivated(refs, deckSlotIndex)
			return
		end

		setSelectedUnit(refs, row.UnitId)
	end)
end

local function bindListRowSelections(refs: DeckGuiUIRefs)
	for _, connection in listRowSelectionConnections do
		connection:Disconnect()
	end
	table.clear(listRowSelectionConnections)

	for _, row in refs.UnitRowsById do
		table.insert(listRowSelectionConnections, row.Frame.InputBegan:Connect(function(input: InputObject)
			if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
				return
			end

			if isDeckSlotPickMode then
				return
			end

			setSelectedUnit(refs, row.UnitId)
		end))
	end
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

	local applied = UnitIconUtil.apply(rowRefs.PortraitImage, unitId)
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
			UnitCard = nil,
			DefaultPosition = slotFrame.Position,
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
		DefaultStrokeThickness = if stroke ~= nil then stroke.Thickness else 1,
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

	local infoPanel = resolveInfoPanel(mainPanel)
	local infoButtonFrame = if infoPanel ~= nil then resolveInfoButtonFrame(infoPanel.Frame) else nil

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
		Info = infoPanel,
		InfoButtonFrame = infoButtonFrame,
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
	frame.Active = true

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
	refs: DeckGuiUIRefs,
	slotFrame: Frame,
	template: Frame,
	unitId: number,
	level: number,
	slotIndex: number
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
	if rowRefs.Stroke ~= nil then
		rowRefs.DefaultStrokeThickness = UnitTemplateUtil.scaleDeckSlotStroke(rowRefs.Stroke)
	end
	UnitTemplateUtil.fitPortraitToSlot(rowRefs.PortraitImage)
	applyOwnedUnitRow(rowRefs, level)
	bindUnitCardSelection(refs, rowRefs, slotIndex)
	return rowRefs
end

local function applyDeckSlots(refs: DeckGuiUIRefs, data: PlayerData)
	for _, slot in refs.DeckSlots do
		clearDeckSlot(slot.SlotFrame)
		slot.UnitCard = nil

		local unitId = getDeckUnitId(data.Deck, slot.SlotIndex)
		if unitId <= 0 then
			continue
		end

		local unitRecord = data.Units[PlayerDataSchema.unitKey(unitId)]
		local unitLevel = if unitRecord ~= nil then unitRecord.Level else 1
		slot.UnitCard = createDeckSlotUnitCard(refs, slot.SlotFrame, refs.UnitTemplate, unitId, unitLevel, slot.SlotIndex)
	end

	applySelectionVisuals(refs)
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
	applyItemIcon(refs.GoldInfo.ImageButton, ITEM_ID_GOLD_INFO, "GoldInfoFrame.ImageButton")

	if refs.Info ~= nil then
		applyInfoStaticLabels(refs.Info, player)
	end

	if refs.InfoButtonFrame ~= nil then
		applyItemIcon(
			refs.InfoButtonFrame.LevelUpButton.GoldIcon,
			ITEM_ID_GOLD,
			"Info.ButtonFrame.LevelUpButton.ImageLabel"
		)
	end
end

local function applyPlayerData(data: PlayerData)
	local refs = uiRefs
	if refs == nil then
		return
	end

	applyDeckSlots(refs, data)
	applyUnitList(refs, data)
	applyGoldInfo(refs, data)
	applyInfoVisibility(refs)
	applyInfoPanel(refs, data)
	applyInfoButtonFrame(refs, data)

	if selectedUnitId ~= nil and loadedPreviewUnitId ~= selectedUnitId then
		scheduleDeferredUnitPreview(refs)
	end

	local deckUnitIds = DeckDataUtil.getDeckUnitIds(data.Deck)
	if #deckUnitIds > 0 then
		UnitViewportPreviewUtil.preloadUnits(deckUnitIds)
	end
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
		exitDeckSlotPickMode(uiRefs)
	end)
end

local function bindInteractions(refs: DeckGuiUIRefs)
	if refs.CloseButton ~= nil then
		refs.CloseButton.Activated:Connect(function()
			if GuiController.getCurrent() == "Deck" then
				exitDeckSlotPickMode(refs)
				GuiController.showMainDeck()
			end
		end)
	end

	if refs.InfoButtonFrame ~= nil then
		refs.InfoButtonFrame.LevelUpButton.Button.Activated:Connect(function()
			onLevelUpButtonActivated(refs)
		end)

		refs.InfoButtonFrame.EtcButton.Activated:Connect(function()
			onEtcButtonActivated(refs)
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
		applyInfoVisibility(refs)
		setDeckGuiContentVisible(false)
		applyStaticSection(refs, player)
		bindListRowSelections(refs)
		bindDeckSlotPickInputs(refs)
		bindInteractions(refs)
		ensureDeckRemotes()
		bindGuiVisibility()
		ensurePlayerDataBinding()
	end)
end

return DeckGuiUIController
