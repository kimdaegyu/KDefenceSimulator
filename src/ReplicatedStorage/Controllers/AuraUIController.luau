--!strict
--[[
	AuraUIController (Client)
	역할: StarterGui MainDeckScreenGui.Aura UI를 PlayerData 와 동기화합니다.
]]

local Players = game:GetService("Players")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Enums = require(Shared:WaitForChild("Enums"))
local AuraData = require(Data:WaitForChild("AuraData"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))

export type PlayerData = PlayerDataSchema.PlayerData
export type AuraType = Enums.AuraType

local SCREEN_GUI_NAME = "MainDeckScreenGui"
local AURA_FRAME_NAME = "Aura"

local AURA_TYPE_ITEM_IDS: { [AuraType]: number } = {
	[Enums.AuraType.AttackBonus] = 10018,
	[Enums.AuraType.AttackSpeedBonus] = 10019,
	[Enums.AuraType.DamageReduction] = 10020,
	[Enums.AuraType.HealthRegen] = 10021,
}

type AuraUIRefs = {
	Frame: Frame,
	Button: ImageButton,
	PowerText: TextLabel,
	Stroke: UIStroke,
	DefaultStrokeColor: Color3,
}

local AuraUIController = {}

local uiRefs: AuraUIRefs? = nil
local isInitialized = false

local function getAuraItemId(auraType: AuraType): number
	return AURA_TYPE_ITEM_IDS[auraType] or AURA_TYPE_ITEM_IDS[Enums.AuraType.HealthRegen]
end

local function resolveAuraUI(root: Instance): AuraUIRefs?
	local auraFrame = root:FindFirstChild(AURA_FRAME_NAME)
	if auraFrame == nil or not auraFrame:IsA("Frame") then
		return nil
	end

	local button = auraFrame:FindFirstChildOfClass("ImageButton")
	if button == nil then
		warn(`[AuraUIController] {AURA_FRAME_NAME} ImageButton 을 찾지 못했습니다.`)
		return nil
	end

	local powerText = button:FindFirstChild("PowerText")
	if powerText == nil or not powerText:IsA("TextLabel") then
		warn(`[AuraUIController] {AURA_FRAME_NAME} PowerText(TextLabel) 을 찾지 못했습니다.`)
		return nil
	end

	local stroke = button:FindFirstChildOfClass("UIStroke")
	if stroke == nil then
		warn(`[AuraUIController] {AURA_FRAME_NAME} ImageButton UIStroke 를 찾지 못했습니다.`)
		return nil
	end

	return {
		Frame = auraFrame,
		Button = button,
		PowerText = powerText,
		Stroke = stroke,
		DefaultStrokeColor = stroke.Color,
	}
end

local function waitForAuraUI(): AuraUIRefs?
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end

	local playerGui = player:WaitForChild("PlayerGui")
	local screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	if screenGui == nil then
		return nil
	end

	return resolveAuraUI(screenGui)
end

local function applyAuraIcon(button: ImageButton, auraType: AuraType)
	local itemId = getAuraItemId(auraType)
	local applied = ItemIconUtil.apply(button, itemId)
	if not applied then
		warn(`[AuraUIController] Aura 아이템 아이콘({itemId}) 적용에 실패했습니다.`)
	end
	button.ImageTransparency = if applied then 0 else 1
end

local function applyAuraStroke(stroke: UIStroke, defaultColor: Color3, auraType: AuraType)
	local auraStats = AuraData.getAura(auraType)
	if auraStats == nil then
		warn(`[AuraUIController] AuraData 를 찾지 못했습니다: {auraType}`)
		stroke.Color = defaultColor
		return
	end

	stroke.Color = auraStats.Color
end

local function applyPlayerData(data: PlayerData)
	local refs = uiRefs
	if refs == nil then
		return
	end

	local account = data.Account
	applyAuraIcon(refs.Button, account.AuraType)
	applyAuraStroke(refs.Stroke, refs.DefaultStrokeColor, account.AuraType)
	refs.PowerText.Text = tostring(account.AuraPower)
end

function AuraUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	task.spawn(function()
		local refs = waitForAuraUI()
		if refs == nil then
			return
		end

		uiRefs = refs

		local data = PlayerDataController.waitFor()
		if data == nil then
			warn("[AuraUIController] PlayerData 로드를 기다리지 못했습니다.")
			return
		end

		applyPlayerData(data)
		PlayerDataController.onChanged(applyPlayerData)
		GuiController.markMainDeckSectionReady("AuraUI")
	end)
end

return AuraUIController
