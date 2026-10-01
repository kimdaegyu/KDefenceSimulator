--!strict
--[[
	HudDeckUIController (Client)
	역할: Game Place HudGui 하단 유닛 슬롯(slot1~4, next)에
	      Shared.ui.UnitTemplate 을 Lobby DeckGui 와 같은 로직으로 배치합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Util = Shared:WaitForChild("Util")

local Data = Shared:WaitForChild("Data")

local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local UnitData = require(Data:WaitForChild("UnitData"))
local IngameDeckUtil = require(Util:WaitForChild("IngameDeckUtil"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

export type PlayerData = PlayerDataSchema.PlayerData

local CONTEXT_NAME = "HudDeckUIController"
local SCREEN_GUI_NAME = "HudGui"
local HAND_SLOT_COUNT = IngameDeckUtil.HAND_SLOT_COUNT

local HAND_SLOT_NAME_CANDIDATES: { { string } } = {
	{ "slot1", "Slot1", "Slot_1" },
	{ "slot2", "Slot2", "Slot_2" },
	{ "slot3", "Slot3", "Slot_3" },
	{ "slot4", "Slot4", "Slot_4" },
}

local NEXT_SLOT_NAME_CANDIDATES = { "next", "Next", "NEXT" }

type SlotBinding = {
	SlotFrame: GuiObject,
	SlotIndex: number?,
	UnitId: number?,
	UnitCard: UnitTemplateUtil.UnitCardRefs?,
	ClickConnection: RBXScriptConnection?,
}

local HudDeckUIController = {}

local unitTemplate: Frame? = nil
local handSlots: { SlotBinding } = {}
local nextSlot: SlotBinding? = nil
local isInitialized = false
local isVisible = true
local generatedDeckCardsHidden = false
local selectedHandIndex: number? = nil

local function getUIController()
	return require(Controllers:WaitForChild("UIController"))
end

local function findNamedGuiObject(root: Instance, names: { string }): GuiObject?
	for _, name in names do
		local found = root:FindFirstChild(name, true)
		if found == nil then
			continue
		end

		if found:IsA("GuiObject") then
			return found
		end

		warn(`[{CONTEXT_NAME}] {SCREEN_GUI_NAME}.{name} GuiObject 형식이 올바르지 않습니다.`)
		return nil
	end

	return nil
end

local function waitForHudGui(playerGui: PlayerGui): ScreenGui?
	local existing = playerGui:FindFirstChild(SCREEN_GUI_NAME)
	if existing ~= nil and existing:IsA("ScreenGui") then
		return existing
	end

	local waited = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	if waited == nil or not waited:IsA("ScreenGui") then
		warn(`[{CONTEXT_NAME}] {SCREEN_GUI_NAME} ScreenGui 를 찾지 못했습니다.`)
		return nil
	end

	return waited
end

local function disconnectSlotClick(slot: SlotBinding)
	if slot.ClickConnection ~= nil then
		slot.ClickConnection:Disconnect()
		slot.ClickConnection = nil
	end
end

local function bindHandSlotClick(slot: SlotBinding)
	disconnectSlotClick(slot)

	local slotIndex = slot.SlotIndex
	local card = slot.UnitCard
	if slotIndex == nil or card == nil then
		return
	end

	slot.ClickConnection = card.Frame.InputBegan:Connect(function(input: InputObject)
		if not isVisible then
			return
		end

		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch
		then
			return
		end

		getUIController().pressCard(slotIndex, input)
	end)
end

local function readDeckUnitIdAttribute(player: Player, attributeName: string): number?
	local value = player:GetAttribute(attributeName)
	if typeof(value) ~= "number" or value <= 0 then
		return nil
	end

	return math.floor(value)
end

local function getUnitLevel(unitId: number): number
	local data = PlayerDataController.get()
	if data == nil then
		return 1
	end

	local unitRecord = data.Units[PlayerDataSchema.unitKey(unitId)]
	if unitRecord == nil then
		return 1
	end

	return unitRecord.Level
end

local function getCurrentEnergy(player: Player): number
	local energy = player:GetAttribute("CurrentEnergy")
	if typeof(energy) ~= "number" then
		return IngameConstants.Energy.Starting
	end

	return energy
end

local function applySlotEnergy(slot: SlotBinding, energy: number)
	local card = slot.UnitCard
	if card == nil then
		return
	end

	local stats = UnitData.getUnit(card.UnitId)
	if stats == nil then
		return
	end

	UnitTemplateUtil.applyAffordable(card, energy >= stats.ReqEnergy)
	UnitTemplateUtil.applySelection(
		card,
		slot.SlotIndex ~= nil and selectedHandIndex == slot.SlotIndex
	)
end

local function applySlotUnit(slot: SlotBinding, unitId: number?, energy: number)
	if unitId ~= nil and slot.UnitId == unitId and slot.UnitCard ~= nil then
		applySlotEnergy(slot, energy)
		return
	end

	disconnectSlotClick(slot)
	UnitTemplateUtil.clearSlot(slot.SlotFrame)
	slot.UnitCard = nil
	slot.UnitId = nil

	if unitId == nil then
		return
	end

	local template = unitTemplate
	if template == nil then
		return
	end

	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return
	end

	local level = getUnitLevel(unitId)
	local card = UnitTemplateUtil.createCard(slot.SlotFrame, template, unitId, level, {
		FillParent = true,
		Active = slot.SlotIndex ~= nil,
		ShowLevel = false,
	})
	if card == nil then
		return
	end

	UnitTemplateUtil.applyAffordable(card, energy >= stats.ReqEnergy)
	UnitTemplateUtil.applySelection(
		card,
		slot.SlotIndex ~= nil and selectedHandIndex == slot.SlotIndex
	)
	slot.UnitCard = card
	slot.UnitId = unitId

	if slot.SlotIndex ~= nil then
		bindHandSlotClick(slot)
	end
end

local function refreshSlots()
	if unitTemplate == nil or #handSlots == 0 then
		return
	end

	local player = Players.LocalPlayer
	if player == nil then
		return
	end

	local energy = getCurrentEnergy(player)
	local maxEnergy = player:GetAttribute("MaxEnergy")
	UnitTemplateUtil.syncEnergy(energy, if typeof(maxEnergy) == "number" then maxEnergy else nil)
	for _, slot in handSlots do
		local slotIndex = slot.SlotIndex
		local unitId = if slotIndex ~= nil
			then readDeckUnitIdAttribute(player, IngameDeckUtil.getHandAttributeName(slotIndex))
			else nil
		applySlotUnit(slot, unitId, energy)
	end

	local nextBinding = nextSlot
	if nextBinding ~= nil then
		local nextUnitId = readDeckUnitIdAttribute(player, IngameDeckUtil.ATTRIBUTE_NEXT)
		applySlotUnit(nextBinding, nextUnitId, energy)
	end
end

local function hideGeneratedDeckCards()
	if generatedDeckCardsHidden then
		return
	end

	generatedDeckCardsHidden = true
	getUIController().setGeneratedDeckCardsVisible(false)
end

local function applyVisibility()
	for _, slot in handSlots do
		if slot.UnitCard ~= nil then
			slot.UnitCard.Frame.Visible = isVisible
		end
	end

	local nextBinding = nextSlot
	if nextBinding ~= nil and nextBinding.UnitCard ~= nil then
		nextBinding.UnitCard.Frame.Visible = isVisible
	end
end

function HudDeckUIController.setVisible(visible: boolean)
	isVisible = visible
	applyVisibility()
end

function HudDeckUIController.refreshSelection(selectedIndex: number?)
	selectedHandIndex = selectedIndex
	if #handSlots == 0 then
		return
	end

	for _, slot in handSlots do
		local card = slot.UnitCard
		if card ~= nil then
			UnitTemplateUtil.applySelection(card, selectedIndex ~= nil and slot.SlotIndex == selectedIndex)
		end
	end
end

function HudDeckUIController.refresh()
	refreshSlots()
	applyVisibility()
end

function HudDeckUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	getUIController().registerHudDeckBridge({
		setVisible = HudDeckUIController.setVisible,
		refresh = HudDeckUIController.refresh,
		refreshSelection = HudDeckUIController.refreshSelection,
	})

	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end

		local playerGui = player:WaitForChild("PlayerGui")
		local hudGui = waitForHudGui(playerGui)
		if hudGui == nil then
			return
		end

		local template = UnitTemplateUtil.waitForTemplate()
		if template == nil then
			return
		end

		unitTemplate = template

		local resolvedHands: { SlotBinding } = {}
		for index, names in HAND_SLOT_NAME_CANDIDATES do
			local slotFrame = findNamedGuiObject(hudGui, names)
			if slotFrame == nil then
				if index == 1 then
					return
				end

				warn(`[{CONTEXT_NAME}] {SCREEN_GUI_NAME} slot{index} 을 찾지 못했습니다.`)
				return
			end

			table.insert(resolvedHands, {
				SlotFrame = slotFrame,
				SlotIndex = index,
				UnitId = nil,
				UnitCard = nil,
				ClickConnection = nil,
			})
		end

		local nextFrame = findNamedGuiObject(hudGui, NEXT_SLOT_NAME_CANDIDATES)
		if nextFrame == nil then
			warn(`[{CONTEXT_NAME}] {SCREEN_GUI_NAME} next 을 찾지 못했습니다.`)
			return
		end

		handSlots = resolvedHands
		nextSlot = {
			SlotFrame = nextFrame,
			SlotIndex = nil,
			UnitId = nil,
			UnitCard = nil,
			ClickConnection = nil,
		}

		hideGeneratedDeckCards()
		refreshSlots()

		for index = 1, HAND_SLOT_COUNT do
			player:GetAttributeChangedSignal(IngameDeckUtil.getHandAttributeName(index)):Connect(refreshSlots)
		end
		player:GetAttributeChangedSignal(IngameDeckUtil.ATTRIBUTE_NEXT):Connect(refreshSlots)
		player:GetAttributeChangedSignal("CurrentEnergy"):Connect(refreshSlots)
		PlayerDataController.onChanged(function(_data: PlayerData)
			refreshSlots()
		end)
	end)
end

return HudDeckUIController
