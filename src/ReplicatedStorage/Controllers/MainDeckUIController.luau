--!strict
--[[
	MainDeckUIController (Client)
	역할: StarterGui MainDeckScreenGui 하단 UI를 PlayerData 와 동기화합니다.
]]

local Players = game:GetService("Players")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local GradeData = require(Data:WaitForChild("GradeData"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local UnitData = require(Data:WaitForChild("UnitData"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local SCREEN_GUI_NAME = "MainDeckScreenGui"
local MAIN_UI_NAME = "MainDeckUI"
local EXP_GAUGE_CONTAINER_NAME = "ExpGaugeContainer"
local EXP_BACKGROUND_NAME = "ExpBackground"
local EXP_FILL_NAME = "ExpFill"
local UNIT_SLOT_CONTAINER_NAME = "UnitSlotContainer"
local UNIT_SLOT_COUNT = 8
local TOWER_TIER_KEY = LocalizationKeys.UI.HUD.TowerTier
local TOWER_TIER_FALLBACK = "Tower Tier"

type UnitSlotRefs = {
	Frame: Frame,
	PortraitImage: ImageLabel,
	UnitLevelText: TextLabel,
	Stroke: UIStroke,
	DefaultStrokeColor: Color3,
}

type MainDeckUIRefs = {
	ExpGaugeContainer: Frame,
	ExpFill: Frame?,
	LevelLabel: TextLabel?,
	ExpLabel: TextLabel?,
	UnitSlots: { UnitSlotRefs },
}

local MainDeckUIController = {}

local uiRefs: MainDeckUIRefs? = nil
local isInitialized = false

local function resolveExpFill(expGaugeContainer: Frame): Frame?
	local expBackground = expGaugeContainer:FindFirstChild(EXP_BACKGROUND_NAME)
	if expBackground == nil or not expBackground:IsA("Frame") then
		warn(`[MainDeckUIController] {EXP_BACKGROUND_NAME} Frame 을 찾지 못했습니다.`)
		return nil
	end

	local expFill = expBackground:FindFirstChild(EXP_FILL_NAME)
	if expFill == nil or not expFill:IsA("Frame") then
		warn(`[MainDeckUIController] {EXP_FILL_NAME} Frame 을 찾지 못했습니다.`)
		return nil
	end

	return expFill
end

local function resolveUnitSlot(slotFrame: Frame): UnitSlotRefs?
	local portraitImage = slotFrame:FindFirstChild("PortraitImage")
	local unitLevelText = slotFrame:FindFirstChild("UnitLevelText")
	local stroke = slotFrame:FindFirstChildOfClass("UIStroke")
	if portraitImage == nil or not portraitImage:IsA("ImageLabel") then
		warn(`[MainDeckUIController] {slotFrame.Name} PortraitImage(ImageLabel) 을 찾지 못했습니다.`)
		return nil
	end
	if unitLevelText == nil or not unitLevelText:IsA("TextLabel") then
		warn(`[MainDeckUIController] {slotFrame.Name} UnitLevelText(TextLabel) 을 찾지 못했습니다.`)
		return nil
	end
	if stroke == nil or not stroke:IsA("UIStroke") then
		warn(`[MainDeckUIController] {slotFrame.Name} UIStroke 를 찾지 못했습니다.`)
		return nil
	end

	UnitTemplateUtil.scaleDeckSlotStroke(stroke)
	UnitTemplateUtil.fitPortraitToSlot(portraitImage)

	return {
		Frame = slotFrame,
		PortraitImage = portraitImage,
		UnitLevelText = unitLevelText,
		Stroke = stroke,
		DefaultStrokeColor = stroke.Color,
	}
end

local function resolveMainDeckUI(root: Instance): MainDeckUIRefs?
	local mainDeckUI = root:FindFirstChild(MAIN_UI_NAME)
	if mainDeckUI == nil or not mainDeckUI:IsA("Frame") then
		return nil
	end

	local expGaugeContainer = mainDeckUI:FindFirstChild(EXP_GAUGE_CONTAINER_NAME)
	local unitSlotContainer = mainDeckUI:FindFirstChild(UNIT_SLOT_CONTAINER_NAME)
	if expGaugeContainer == nil or not expGaugeContainer:IsA("Frame") then
		warn(`[MainDeckUIController] {EXP_GAUGE_CONTAINER_NAME} Frame 을 찾지 못했습니다.`)
		return nil
	end
	if unitSlotContainer == nil or not unitSlotContainer:IsA("Frame") then
		warn(`[MainDeckUIController] {UNIT_SLOT_CONTAINER_NAME} Frame 을 찾지 못했습니다.`)
		return nil
	end

	local levelLabel = expGaugeContainer:FindFirstChild("LevelLabel")
	local expLabel = expGaugeContainer:FindFirstChild("ExpLabel")
	if levelLabel ~= nil and not levelLabel:IsA("TextLabel") then
		warn(`[MainDeckUIController] LevelLabel(TextLabel) 형식이 올바르지 않습니다.`)
		levelLabel = nil
	end
	if expLabel ~= nil and not expLabel:IsA("TextLabel") then
		warn(`[MainDeckUIController] ExpLabel(TextLabel) 형식이 올바르지 않습니다.`)
		expLabel = nil
	end

	local unitSlots: { UnitSlotRefs } = {}
	for index = 1, UNIT_SLOT_COUNT do
		local slotFrame = unitSlotContainer:FindFirstChild(`UnitSlot_{index}`)
		if slotFrame == nil or not slotFrame:IsA("Frame") then
			warn(`[MainDeckUIController] UnitSlot_{index} Frame 을 찾지 못했습니다.`)
			return nil
		end

		local slotRefs = resolveUnitSlot(slotFrame)
		if slotRefs == nil then
			return nil
		end

		table.insert(unitSlots, slotRefs)
	end

	local expFill = resolveExpFill(expGaugeContainer)

	return {
		ExpGaugeContainer = expGaugeContainer,
		ExpFill = expFill,
		LevelLabel = if levelLabel ~= nil and levelLabel:IsA("TextLabel") then levelLabel else nil,
		ExpLabel = if expLabel ~= nil and expLabel:IsA("TextLabel") then expLabel else nil,
		UnitSlots = unitSlots,
	}
end

local function waitForMainDeckUI(): MainDeckUIRefs?
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end

	local playerGui = player:WaitForChild("PlayerGui")
	local screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	if screenGui == nil then
		return nil
	end

	return resolveMainDeckUI(screenGui)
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

local function applyAccountSection(refs: MainDeckUIRefs, data: PlayerData)
	local towerTier = TowerTierUtil.getTowerTier(data)
	local progress = TowerTierUtil.getExpProgress(data)

	local levelLabel = refs.LevelLabel
	if levelLabel ~= nil then
		levelLabel.AutoLocalize = false
		local prefix = Localization.getText(TOWER_TIER_KEY)
		if prefix == "" or prefix == TOWER_TIER_KEY or string.find(prefix, "{", 1, true) ~= nil then
			prefix = TOWER_TIER_FALLBACK
		end
		levelLabel.Text = `{prefix} {towerTier}`
	end

	local expLabel = refs.ExpLabel
	if expLabel ~= nil then
		if progress.IsMaxLevel then
			expLabel.Text = tostring(progress.CurrentExp)
		else
			expLabel.Text = `{progress.CurrentExp} / {progress.RequiredExp}`
		end
	end

	local expFill = refs.ExpFill
	if expFill ~= nil then
		local currentSize = expFill.Size
		expFill.Size = UDim2.new(progress.Ratio, currentSize.X.Offset, currentSize.Y.Scale, currentSize.Y.Offset)
	end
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

local function applyUnitSlot(slotRefs: UnitSlotRefs, unitId: number, units: PlayerDataSchema.UnitsData)
	if unitId <= 0 then
		UnitIconUtil.clear(slotRefs.PortraitImage)
		slotRefs.PortraitImage.ImageTransparency = 1
		slotRefs.UnitLevelText.Text = ""
		slotRefs.Stroke.Color = slotRefs.DefaultStrokeColor
		return
	end

	local applied = UnitIconUtil.apply(slotRefs.PortraitImage, unitId)
	slotRefs.PortraitImage.ImageTransparency = if applied then 0 else 1
	UnitTemplateUtil.fitPortraitToSlot(slotRefs.PortraitImage)

	local unitRecord = units[PlayerDataSchema.unitKey(unitId)]
	local unitLevel = if unitRecord ~= nil then unitRecord.Level else 1
	slotRefs.UnitLevelText.Text = `Lv.{unitLevel}`

	local gradeColor = getUnitGradeColor(unitId)
	if gradeColor ~= nil then
		slotRefs.Stroke.Color = gradeColor
	end
end

local function applyDeckSection(refs: MainDeckUIRefs, data: PlayerData)
	for index, slotRefs in refs.UnitSlots do
		local unitId = getDeckUnitId(data.Deck, index)
		applyUnitSlot(slotRefs, unitId, data.Units)
	end
end

local function applyPlayerData(data: PlayerData)
	local refs = uiRefs
	if refs == nil then
		return
	end

	applyAccountSection(refs, data)
	applyDeckSection(refs, data)
end

function MainDeckUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	task.spawn(function()
		local refs = waitForMainDeckUI()
		if refs == nil then
			return
		end

		uiRefs = refs

		local data = PlayerDataController.waitFor()
		if data == nil then
			warn("[MainDeckUIController] PlayerData 로드를 기다리지 못했습니다.")
			return
		end

		applyPlayerData(data)
		PlayerDataController.onChanged(applyPlayerData)
		task.spawn(function()
			Localization.preloadAsync()
			local latest = PlayerDataController.get()
			if latest ~= nil and uiRefs ~= nil then
				applyPlayerData(latest)
			end
		end)
		GuiController.markMainDeckSectionReady("MainDeckUI")
	end)
end

return MainDeckUIController
