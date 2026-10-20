--!strict
--[[
	MainDeckUIController (Client)
	역할: StarterGui MainDeckScreenGui 하단 UI를 PlayerData 와 동기화합니다.
]]

local Players = game:GetService("Players")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Util = Shared:WaitForChild("Util")

local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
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
	CardFrame: Frame,
	Card: UnitTemplateUtil.UnitCardRefs?,
	UnitId: number,
	Level: number,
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

local function collectUnitSlots(container: Frame): { UnitSlotRefs }?
	local holders: { Frame } = {}
	for _, child in container:GetChildren() do
		if child:IsA("Frame") then
			table.insert(holders, child)
		end
	end
	table.sort(holders, function(a: Frame, b: Frame)
		return a.LayoutOrder < b.LayoutOrder
	end)

	if #holders ~= UNIT_SLOT_COUNT then
		warn(`[MainDeckUIController] {UNIT_SLOT_CONTAINER_NAME} Frame 이 {UNIT_SLOT_COUNT}개가 아닙니다. ({#holders})`)
	end

	local slots: { UnitSlotRefs } = {}
	for index, holder in holders do
		if index > UNIT_SLOT_COUNT then
			break
		end
		holder.LayoutOrder = index
		local cardFrame = holder:FindFirstChild(UnitTemplateUtil.TEMPLATE_NAME)
		if cardFrame == nil or not cardFrame:IsA("Frame") then
			warn(`[MainDeckUIController] 덱 칸 {index} 에 {UnitTemplateUtil.TEMPLATE_NAME} 이 없습니다.`)
			continue
		end
		cardFrame.Visible = false
		table.insert(slots, {
			Frame = holder,
			CardFrame = cardFrame,
			Card = nil,
			UnitId = 0,
			Level = 0,
		})
	end

	if #slots == 0 then
		return nil
	end
	return slots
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
	if levelLabel ~= nil and not levelLabel:IsA("TextLabel") and not levelLabel:IsA("TextButton") then
		warn(`[MainDeckUIController] LevelLabel 형식이 올바르지 않습니다.`)
		levelLabel = nil
	end
	if expLabel ~= nil and not expLabel:IsA("TextLabel") then
		warn(`[MainDeckUIController] ExpLabel(TextLabel) 형식이 올바르지 않습니다.`)
		expLabel = nil
	end

	local unitSlots = collectUnitSlots(unitSlotContainer)
	if unitSlots == nil then
		return nil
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

local function liveLevelLabel(refs: MainDeckUIRefs): TextLabel?
	local host = refs.ExpGaugeContainer:FindFirstChild("LevelLabel")
	if host ~= nil and host:IsA("TextLabel") then
		return host
	end
	if host ~= nil then
		local caption = host:FindFirstChild("Caption")
		if caption ~= nil and caption:IsA("TextLabel") then
			return caption
		end
	end
	return refs.LevelLabel
end

local function applyAccountSection(refs: MainDeckUIRefs, data: PlayerData)
	local towerTier = TowerTierUtil.getTowerTier(data)
	local progress = TowerTierUtil.getExpProgress(data)

	local levelLabel = liveLevelLabel(refs)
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

local function applyUnitSlot(slotRefs: UnitSlotRefs, unitId: number, units: PlayerDataSchema.UnitsData)
	local unitRecord = if unitId > 0 then units[PlayerDataSchema.unitKey(unitId)] else nil
	local unitLevel = if unitRecord ~= nil then unitRecord.Level else 0
	if unitId <= 0 then
		slotRefs.CardFrame.Visible = false
		slotRefs.UnitId = 0
		slotRefs.Level = 0
		return
	end
	if slotRefs.Card ~= nil and slotRefs.UnitId == unitId and slotRefs.Level == unitLevel and slotRefs.CardFrame.Visible then
		return
	end

	local card = UnitTemplateUtil.bindPlacedCard(slotRefs.CardFrame, unitId, math.max(unitLevel, 1), {
		Active = false,
		ShowLevel = true,
	})
	if card == nil then
		slotRefs.CardFrame.Visible = false
		slotRefs.Card = nil
		slotRefs.UnitId = 0
		slotRefs.Level = 0
		return
	end

	slotRefs.Card = card
	slotRefs.UnitId = unitId
	slotRefs.Level = unitLevel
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
