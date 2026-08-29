--!strict
--[[
	LeftMenuUIController (Client)
	역할: StarterGui MainDeckScreenGui.LeftMenuFrame UI를 PlayerData 와 동기화합니다.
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
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local SCREEN_GUI_NAME = "MainDeckScreenGui"
local LEFT_MENU_FRAME_NAME = "LeftMenuFrame"

local ITEM_ID_GOLD = 1
local ITEM_ID_RUBY = 2
local ITEM_ID_ACHIEVEMENT = 10001
local ITEM_ID_SHOP = 10010
local ITEM_ID_DECK = 10008

type MenuButtonRefs = {
	Button: ImageButton,
	Icon: ImageLabel,
	Label: TextLabel,
	LocalizationKey: string,
}

type CurrencyInfoRefs = {
	Frame: Frame,
	Icon: ImageLabel,
	AmountLabel: TextLabel,
}

type LeftMenuUIRefs = {
	DeckButton: MenuButtonRefs,
	GoldInfo: CurrencyInfoRefs,
	GemInfo: CurrencyInfoRefs,
	AchievementButton: MenuButtonRefs,
	ShopButton: MenuButtonRefs,
}

local LeftMenuUIController = {}

local uiRefs: LeftMenuUIRefs? = nil
local isInitialized = false

local function resolveIcon(parent: Instance, contextName: string): ImageLabel?
	local icon = parent:FindFirstChild("Icon")
	if icon == nil or not icon:IsA("ImageLabel") then
		warn(`[LeftMenuUIController] {contextName} Icon(ImageLabel) 을 찾지 못했습니다.`)
		return nil
	end

	return icon
end

local function resolveMenuButton(button: Instance, localizationKey: string): MenuButtonRefs?
	if not button:IsA("ImageButton") then
		warn(`[LeftMenuUIController] {button.Name} ImageButton 형식이 올바르지 않습니다.`)
		return nil
	end

	local icon = resolveIcon(button, button.Name)
	local label = button:FindFirstChild("Label")
	if icon == nil then
		return nil
	end
	if label == nil or not label:IsA("TextLabel") then
		warn(`[LeftMenuUIController] {button.Name} Label(TextLabel) 을 찾지 못했습니다.`)
		return nil
	end

	return {
		Button = button,
		Icon = icon,
		Label = label,
		LocalizationKey = localizationKey,
	}
end

local function resolveCurrencyInfo(frame: Instance): CurrencyInfoRefs?
	if not frame:IsA("Frame") then
		warn(`[LeftMenuUIController] {frame.Name} Frame 형식이 올바르지 않습니다.`)
		return nil
	end

	local icon = resolveIcon(frame, frame.Name)
	local amountLabel = frame:FindFirstChild("AmountLabel")
	if icon == nil then
		return nil
	end
	if amountLabel == nil or not amountLabel:IsA("TextLabel") then
		warn(`[LeftMenuUIController] {frame.Name} AmountLabel(TextLabel) 을 찾지 못했습니다.`)
		return nil
	end

	return {
		Frame = frame,
		Icon = icon,
		AmountLabel = amountLabel,
	}
end

local function resolveLeftMenuUI(root: Instance): LeftMenuUIRefs?
	local leftMenuFrame = root:FindFirstChild(LEFT_MENU_FRAME_NAME)
	if leftMenuFrame == nil or not leftMenuFrame:IsA("Frame") then
		return nil
	end

	local deckButton = leftMenuFrame:FindFirstChild("DeckButton")
	local goldInfoFrame = leftMenuFrame:FindFirstChild("GoldInfoFrame")
	local gemInfoFrame = leftMenuFrame:FindFirstChild("GemInfoFrame")
	local achievementButton = leftMenuFrame:FindFirstChild("AchievementButton")
	local shopButton = leftMenuFrame:FindFirstChild("ShopButton")
	if deckButton == nil or goldInfoFrame == nil or gemInfoFrame == nil or achievementButton == nil or shopButton == nil then
		warn(`[LeftMenuUIController] LeftMenuFrame 필수 자식 요소를 찾지 못했습니다.`)
		return nil
	end

	local deckButtonRefs = resolveMenuButton(deckButton, LocalizationKeys.UI.LeftMenu.Deck)
	local goldInfoRefs = resolveCurrencyInfo(goldInfoFrame)
	local gemInfoRefs = resolveCurrencyInfo(gemInfoFrame)
	local achievementButtonRefs = resolveMenuButton(achievementButton, LocalizationKeys.UI.LeftMenu.Achievement)
	local shopButtonRefs = resolveMenuButton(shopButton, LocalizationKeys.UI.LeftMenu.Shop)
	if deckButtonRefs == nil
		or goldInfoRefs == nil
		or gemInfoRefs == nil
		or achievementButtonRefs == nil
		or shopButtonRefs == nil
	then
		return nil
	end

	return {
		DeckButton = deckButtonRefs,
		GoldInfo = goldInfoRefs,
		GemInfo = gemInfoRefs,
		AchievementButton = achievementButtonRefs,
		ShopButton = shopButtonRefs,
	}
end

local function waitForLeftMenuUI(): LeftMenuUIRefs?
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end

	local playerGui = player:WaitForChild("PlayerGui")
	local screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	if screenGui == nil then
		return nil
	end

	return resolveLeftMenuUI(screenGui)
end

local function applyItemIcon(icon: ImageLabel, itemId: number, contextName: string)
	local applied = ItemIconUtil.apply(icon, itemId)
	if not applied then
		warn(`[LeftMenuUIController] {contextName} 아이템 아이콘({itemId}) 적용에 실패했습니다.`)
	end
	icon.ImageTransparency = if applied then 0 else 1
end

local function applyStaticSection(refs: LeftMenuUIRefs, player: Player)
	Localization.preloadAsync(player)

	applyItemIcon(refs.DeckButton.Icon, ITEM_ID_DECK, "DeckButton")
	refs.DeckButton.Label.Text = Localization.getTextAsync(refs.DeckButton.LocalizationKey, player)

	applyItemIcon(refs.GoldInfo.Icon, ITEM_ID_GOLD, "GoldInfoFrame")
	applyItemIcon(refs.GemInfo.Icon, ITEM_ID_RUBY, "GemInfoFrame")

	applyItemIcon(refs.AchievementButton.Icon, ITEM_ID_ACHIEVEMENT, "AchievementButton")
	refs.AchievementButton.Label.Text = Localization.getTextAsync(refs.AchievementButton.LocalizationKey, player)

	applyItemIcon(refs.ShopButton.Icon, ITEM_ID_SHOP, "ShopButton")
	refs.ShopButton.Label.Text = Localization.getTextAsync(refs.ShopButton.LocalizationKey, player)
end

local function applyCurrencySection(refs: LeftMenuUIRefs, data: PlayerData)
	refs.GoldInfo.AmountLabel.Text = tostring(data.Items.Gold)
	refs.GemInfo.AmountLabel.Text = tostring(data.Items.Ruby)
end

local function applyPlayerData(data: PlayerData)
	local refs = uiRefs
	if refs == nil then
		return
	end

	applyCurrencySection(refs, data)
end

function LeftMenuUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end

		local refs = waitForLeftMenuUI()
		if refs == nil then
			return
		end

		uiRefs = refs
		applyStaticSection(refs, player)

		local data = PlayerDataController.waitFor()
		if data == nil then
			warn("[LeftMenuUIController] PlayerData 로드를 기다리지 못했습니다.")
			return
		end

		applyPlayerData(data)
		PlayerDataController.onChanged(applyPlayerData)
		GuiController.markMainDeckSectionReady("LeftMenuUI")
	end)
end

return LeftMenuUIController
