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
local DeckDataUtil = require(Util:WaitForChild("DeckDataUtil"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local SCREEN_GUI_NAME = "MainDeckScreenGui"
local MAIN_UI_NAME = "MainDeckUI"
local EXP_GAUGE_CONTAINER_NAME = "ExpGaugeContainer"
local EXP_BACKGROUND_NAME = "ExpBackground"
local EXP_FILL_NAME = "ExpFill"
local UNIT_SLOT_CONTAINER_NAME = "UnitSlotContainer"
local UNIT_SLOT_COUNT = DeckDataUtil.SLOT_COUNT
-- 8칸이 화면 너비를 넘지 않도록 74 이하로 맞춥니다.
local SLOT_PIXEL_SIZE = 74
local SLOT_MIN_SIZE = 28
local SLOT_GAP = 8
local SIDE_BUTTON_GAP = 8
-- 양끝 슬롯과 프레임 외곽선 사이 여백.
local FRAME_SIDE_PADDING = 14
-- 프리팹 LevelLabel 크기. 화면에는 가로 배율 후 20%를 더하고, 늘어난 픽셀만큼 게이지를 줄입니다.
local TIER_BUTTON_WIDTH = 148
local TIER_BUTTON_HEIGHT = 22
local TIER_BUTTON_X = 8
local TIER_GAUGE_GAP = 8
local TIER_BUTTON_WIDTH_SCALE = 0.6
local TIER_SIZE_SCALE = 1.2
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

	if #holders < UNIT_SLOT_COUNT then
		warn(`[MainDeckUIController] {UNIT_SLOT_CONTAINER_NAME} Frame 이 {UNIT_SLOT_COUNT}개보다 적습니다. ({#holders})`)
	end

	local slots: { UnitSlotRefs } = {}
	for index, holder in holders do
		if index > UNIT_SLOT_COUNT then
			holder.Visible = false
			holder.Active = false
			holder.Interactable = false
			holder.Selectable = false
			continue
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

local layoutLobbyDeck: (ScreenGui, MainDeckUIRefs) -> ()

local function waitForMainDeckUI(): MainDeckUIRefs?
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end

	local playerGui = player:WaitForChild("PlayerGui")
	local screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	if screenGui == nil or not screenGui:IsA("ScreenGui") then
		return nil
	end

	local refs = resolveMainDeckUI(screenGui)
	if refs ~= nil then
		layoutLobbyDeck(screenGui, refs)
		screenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			layoutLobbyDeck(screenGui, refs)
		end)
	end
	return refs
end

layoutLobbyDeck = function(screen: ScreenGui, refs: MainDeckUIRefs)
	local panel = refs.ExpGaugeContainer.Parent
	local firstSlot = refs.UnitSlots[1]
	if panel == nil or not panel:IsA("GuiObject") or firstSlot == nil then
		return
	end

	local container = firstSlot.Frame.Parent
	if container == nil or not container:IsA("GuiObject") then
		return
	end

	local list = container:FindFirstChildOfClass("UIListLayout")
	if list ~= nil then
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.Padding = UDim.new(0, SLOT_GAP)
	end

	local viewportX = screen.AbsoluteSize.X
	if viewportX < 8 then
		local camera = workspace.CurrentCamera
		viewportX = if camera ~= nil then camera.ViewportSize.X else 640
	end
	local available = math.max(160, viewportX - FRAME_SIDE_PADDING * 2 - 16)
	local gaps = math.max(UNIT_SLOT_COUNT - 1, 0) * SLOT_GAP
	local slotSize = math.clamp(math.floor((available - gaps) / UNIT_SLOT_COUNT), SLOT_MIN_SIZE, SLOT_PIXEL_SIZE)

	for _, slot in refs.UnitSlots do
		slot.Frame.Size = UDim2.fromOffset(slotSize, slotSize)
	end

	local slotRowWidth = UNIT_SLOT_COUNT * slotSize + gaps
	local panelWidth = slotRowWidth + FRAME_SIDE_PADDING * 2
	container.AnchorPoint = Vector2.new(0.5, container.AnchorPoint.Y)
	container.Position = UDim2.new(0.5, 0, container.Position.Y.Scale, container.Position.Y.Offset)
	container.Size = UDim2.fromOffset(slotRowWidth, container.Size.Y.Offset)
	panel.Size = UDim2.fromOffset(panelWidth, panel.Size.Y.Offset)

	local baseTierWidth = math.floor(TIER_BUTTON_WIDTH * TIER_BUTTON_WIDTH_SCALE + 0.5)
	local tierWidth = math.floor(baseTierWidth * TIER_SIZE_SCALE + 0.5)
	local tierHeight = math.floor(TIER_BUTTON_HEIGHT * TIER_SIZE_SCALE + 0.5)
	local gaugeHeight = math.max(1, TIER_BUTTON_HEIGHT - (tierHeight - TIER_BUTTON_HEIGHT))
	local gaugeX = TIER_BUTTON_X + tierWidth + TIER_GAUGE_GAP
	local tierHost = refs.ExpGaugeContainer:FindFirstChild("LevelLabel")
	if tierHost ~= nil and tierHost:IsA("GuiObject") then
		tierHost.Size = UDim2.fromOffset(tierWidth, tierHeight)
	end
	local function stretchGauge(name: string)
		local gauge = refs.ExpGaugeContainer:FindFirstChild(name)
		if gauge == nil or not gauge:IsA("GuiObject") then
			return
		end
		gauge.Position = UDim2.new(gauge.Position.X.Scale, gaugeX, gauge.Position.Y.Scale, gauge.Position.Y.Offset)
		gauge.Size = UDim2.new(1, -gaugeX, 0, gaugeHeight)
	end
	stretchGauge(EXP_BACKGROUND_NAME)
	stretchGauge("ExpLabel")

	local function placeSideButton(name: string, side: number)
		local button = screen:FindFirstChild(name)
		if button == nil or not button:IsA("GuiObject") then
			return
		end
		button.Position = UDim2.new(0.5, side * (panelWidth * 0.5 + SIDE_BUTTON_GAP), button.Position.Y.Scale, button.Position.Y.Offset)
	end

	placeSideButton("Shift", -1)
	placeSideButton("Aura", 1)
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
		local unitId = DeckDataUtil.getSlotUnitId(data.Deck, index)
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
