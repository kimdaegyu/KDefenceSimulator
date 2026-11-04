--!strict
--[[
	GuiController (Client)
	역할: 로비 ScreenGui 표시 상태를 중앙에서 관리합니다.
	      평상시 MainDeckScreenGui 를 표시하고, StageEntry·Shop·Deck·Achievement·Aura·소환·시즌 패스 등
	      오버레이 화면 활성화 시 MainDeckScreenGui 를 숨긴 뒤 해당 화면을 표시합니다.
	      MainDeckScreenGui 는 PlayerData·UI 바인딩이 끝난 뒤에만 표시합니다.
]]

local Players = game:GetService("Players")

export type GuiScreen =
	"MainDeck"
	| "AreaEntry"
	| "ElementDungeon"
	| "Shop"
	| "UnitDeck"
	| "Achievement"
	| "Aura"
	| "Gacha"
	| "SeasonPass"
	| "RaidParty"
export type MainDeckContentSection = "MainDeckUI" | "LeftMenuUI" | "AuraUI"

type ScreenGuiConfig = {
	screenGuiName: string,
	hidesMainDeck: boolean,
}

type Listener = (current: GuiScreen, previous: GuiScreen?) -> ()

local MAIN_DECK_SCREEN: GuiScreen = "MainDeck" :: GuiScreen
local SCREEN_GUI_WAIT_SECONDS = 30

local SCREEN_CONFIG: { [GuiScreen]: ScreenGuiConfig } = {
	MainDeck = { screenGuiName = "MainDeckScreenGui", hidesMainDeck = false },
	AreaEntry = { screenGuiName = "AreaEntryGui", hidesMainDeck = true },
	ElementDungeon = { screenGuiName = "ElementDungeonEntryGui", hidesMainDeck = true },
	Shop = { screenGuiName = "CurrencyShopGui", hidesMainDeck = true },
	UnitDeck = { screenGuiName = "UnitDeckGui", hidesMainDeck = true },
	Achievement = { screenGuiName = "AchievementGui", hidesMainDeck = true },
	Aura = { screenGuiName = "AuraGui", hidesMainDeck = true },
	Gacha = { screenGuiName = "GachaSummonGui", hidesMainDeck = true },
	SeasonPass = { screenGuiName = "SeasonPassGui", hidesMainDeck = true },
	RaidParty = { screenGuiName = "RaidPartyGui", hidesMainDeck = true },
}

local OVERLAY_SCREENS: { GuiScreen } = {
	"RaidParty" :: GuiScreen,
	"AreaEntry" :: GuiScreen,
	"ElementDungeon" :: GuiScreen,
	"Shop" :: GuiScreen,
	"UnitDeck" :: GuiScreen,
	"Achievement" :: GuiScreen,
	"Aura" :: GuiScreen,
	"Gacha" :: GuiScreen,
	"SeasonPass" :: GuiScreen,
}

local MAIN_DECK_CONTENT_SECTIONS: { MainDeckContentSection } = {
	"MainDeckUI" :: MainDeckContentSection,
	"LeftMenuUI" :: MainDeckContentSection,
	"AuraUI" :: MainDeckContentSection,
}

local GuiController = {}

local currentScreen: GuiScreen = MAIN_DECK_SCREEN
local screenGuis: { [GuiScreen]: ScreenGui? } = {}
local listeners: { Listener } = {}
local mainDeckContentReadySections: { [MainDeckContentSection]: boolean } = {}
local isMainDeckContentReady = false
local isInitialized = false
local playerGuiChildAddedConnection: RBXScriptConnection? = nil

local setScreenGuiEnabled: (screen: GuiScreen, enabled: boolean) -> ()
local hideAllOverlays: () -> ()
local applyScreenVisibility: (screen: GuiScreen) -> ()

local function notifyListeners(previous: GuiScreen?)
	for _, listener in table.clone(listeners) do
		task.spawn(listener, currentScreen, previous)
	end
end

setScreenGuiEnabled = function(screen: GuiScreen, enabled: boolean)
	local screenGui = screenGuis[screen]
	if screenGui ~= nil then
		screenGui.Enabled = enabled
	end
end

hideAllOverlays = function()
	for _, screen in OVERLAY_SCREENS do
		setScreenGuiEnabled(screen :: GuiScreen, false)
	end
end

applyScreenVisibility = function(screen: GuiScreen)
	local config = SCREEN_CONFIG[screen]
	if config == nil then
		return
	end

	if config.hidesMainDeck then
		setScreenGuiEnabled(MAIN_DECK_SCREEN, false)
		hideAllOverlays()
		setScreenGuiEnabled(screen, true)
		return
	end

	hideAllOverlays()
	if isMainDeckContentReady then
		setScreenGuiEnabled(MAIN_DECK_SCREEN, true)
	else
		setScreenGuiEnabled(MAIN_DECK_SCREEN, false)
	end
end

local function isAllMainDeckContentReady(): boolean
	for _, section in MAIN_DECK_CONTENT_SECTIONS do
		if not mainDeckContentReadySections[section :: MainDeckContentSection] then
			return false
		end
	end

	return true
end

local function tryRevealMainDeck()
	if not isMainDeckContentReady or currentScreen ~= MAIN_DECK_SCREEN then
		return
	end

	applyScreenVisibility(MAIN_DECK_SCREEN)
end

local function registerScreenGui(screen: GuiScreen, screenGui: ScreenGui)
	screenGuis[screen] = screenGui

	if screen == MAIN_DECK_SCREEN then
		if not isMainDeckContentReady or currentScreen ~= MAIN_DECK_SCREEN then
			screenGui.Enabled = false
		end
		return
	end

	if currentScreen ~= screen then
		screenGui.Enabled = false
	end
end

local function onPlayerGuiChildAdded(instance: Instance)
	if not instance:IsA("ScreenGui") then
		return
	end

	for screen, config in SCREEN_CONFIG do
		if instance.Name == config.screenGuiName then
			registerScreenGui(screen :: GuiScreen, instance)
			return
		end
	end
end

local function bindPlayerGui(playerGui: PlayerGui)
	for _, child in playerGui:GetChildren() do
		onPlayerGuiChildAdded(child)
	end

	if playerGuiChildAddedConnection ~= nil then
		playerGuiChildAddedConnection:Disconnect()
	end

	playerGuiChildAddedConnection = playerGui.ChildAdded:Connect(onPlayerGuiChildAdded)
end

local function resolveScreenGui(playerGui: PlayerGui, screen: GuiScreen, waitForGui: boolean): ScreenGui?
	local config = SCREEN_CONFIG[screen]
	if config == nil then
		return nil
	end

	local existing = playerGui:FindFirstChild(config.screenGuiName)
	if existing ~= nil then
		if existing:IsA("ScreenGui") then
			return existing
		end

		warn(`[GuiController] {config.screenGuiName} ScreenGui 형식이 올바르지 않습니다.`)
		return nil
	end

	if not waitForGui then
		return nil
	end

	local instance = playerGui:WaitForChild(config.screenGuiName, SCREEN_GUI_WAIT_SECONDS)
	if instance == nil then
		warn(`[GuiController] {config.screenGuiName} ScreenGui 를 찾지 못했습니다.`)
		return nil
	end

	if not instance:IsA("ScreenGui") then
		warn(`[GuiController] {config.screenGuiName} ScreenGui 형식이 올바르지 않습니다.`)
		return nil
	end

	return instance
end

function GuiController.getCurrent(): GuiScreen
	return currentScreen
end

function GuiController.isMainDeckContentReady(): boolean
	return isMainDeckContentReady
end

function GuiController.isOverlay(screen: GuiScreen): boolean
	local config = SCREEN_CONFIG[screen]
	return config ~= nil and config.hidesMainDeck
end

function GuiController.onChanged(listener: Listener): () -> ()
	table.insert(listeners, listener)
	task.spawn(listener, currentScreen, nil)

	return function()
		local index = table.find(listeners, listener)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

function GuiController.markMainDeckSectionReady(section: MainDeckContentSection)
	if mainDeckContentReadySections[section] then
		return
	end

	mainDeckContentReadySections[section] = true

	if not isMainDeckContentReady and isAllMainDeckContentReady() then
		isMainDeckContentReady = true
		tryRevealMainDeck()
	end
end

function GuiController.show(screen: GuiScreen): boolean
	if not isInitialized then
		warn(`[GuiController] init() 이전에 show("{screen}") 를 호출했습니다.`)
		return false
	end

	if screen == MAIN_DECK_SCREEN and not isMainDeckContentReady then
		local previous: GuiScreen? = currentScreen :: GuiScreen
		currentScreen = MAIN_DECK_SCREEN
		hideAllOverlays()
		setScreenGuiEnabled(MAIN_DECK_SCREEN, false)
		notifyListeners(previous)
		if previous ~= nil and previous ~= screen then
			require(script.Parent:WaitForChild("SoundManager")).playSfx("UIClose")
		end
		return true
	end

	if screen ~= MAIN_DECK_SCREEN and screenGuis[screen] == nil then
		local player = Players.LocalPlayer
		if player == nil then
			return false
		end

		local playerGui = player:FindFirstChild("PlayerGui")
		if playerGui == nil or not playerGui:IsA("PlayerGui") then
			return false
		end

		local resolved = resolveScreenGui(playerGui, screen, false)
		if resolved == nil then
			warn(`[GuiController] "{screen}" 화면({SCREEN_CONFIG[screen].screenGuiName})이 없어 표시할 수 없습니다.`)
			return false
		end

		registerScreenGui(screen, resolved)
	end

	local previous: GuiScreen? = currentScreen :: GuiScreen
	currentScreen = screen
	applyScreenVisibility(screen)
	notifyListeners(previous)
	if previous ~= nil and previous ~= screen then
		local soundManager = require(script.Parent:WaitForChild("SoundManager"))
		if screen == MAIN_DECK_SCREEN then
			soundManager.playSfx("UIClose")
		else
			soundManager.playSfx("UIOpen")
		end
	end
	return true
end

function GuiController.showMainDeck(): boolean
	return GuiController.show(MAIN_DECK_SCREEN)
end

function GuiController.showAreaEntry(): boolean
	return GuiController.show("AreaEntry")
end

function GuiController.showRaidParty(): boolean
	return GuiController.show("RaidParty")
end

function GuiController.showElementDungeon(): boolean
	return GuiController.show("ElementDungeon")
end

-- focus 는 상점이 열릴 때 강조할 행입니다. Enabled 가 켜지기 전에 넣어 두어 상점이 열리면서 읽습니다.
function GuiController.showShop(focus: ("Gold" | "Orb")?): boolean
	local shopGui = screenGuis.Shop
	if shopGui ~= nil then
		shopGui:SetAttribute("ShopFocus", focus)
	end
	local shown = GuiController.show("Shop")
	local resolved = screenGuis.Shop
	if shown and resolved ~= nil and resolved ~= shopGui then
		resolved:SetAttribute("ShopFocus", focus)
	end
	return shown
end

function GuiController.showDeck(): boolean
	require(script.Parent:WaitForChild("UnitDeckScreenController")).prepareNormalEdit()
	return GuiController.show("UnitDeck")
end

function GuiController.showUnitDeck(): boolean
	require(script.Parent:WaitForChild("UnitDeckScreenController")).prepareNormalEdit()
	return GuiController.show("UnitDeck")
end

function GuiController.showAchievement(): boolean
	return GuiController.show("Achievement")
end

function GuiController.showAura(): boolean
	return GuiController.show("Aura")
end

function GuiController.showGacha(): boolean
	return GuiController.show("Gacha")
end

function GuiController.showSeasonPass(): boolean
	return GuiController.show("SeasonPass")
end

function GuiController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	local player = Players.LocalPlayer
	if player ~= nil then
		local playerGui = player:FindFirstChild("PlayerGui")
		if playerGui ~= nil and playerGui:IsA("PlayerGui") then
			bindPlayerGui(playerGui)
		end
	end

	task.spawn(function()
		if player == nil then
			player = Players.LocalPlayer
		end
		if player == nil then
			return
		end

		local playerGui = player:WaitForChild("PlayerGui")
		bindPlayerGui(playerGui)

		local mainDeckGui = resolveScreenGui(playerGui, MAIN_DECK_SCREEN, true)
		if mainDeckGui == nil then
			return
		end

		registerScreenGui(MAIN_DECK_SCREEN, mainDeckGui)

		for _, screen in OVERLAY_SCREENS do
			local overlayGui = resolveScreenGui(playerGui, screen :: GuiScreen, false)
			if overlayGui ~= nil then
				registerScreenGui(screen :: GuiScreen, overlayGui)
			end
		end

		currentScreen = MAIN_DECK_SCREEN
		applyScreenVisibility(MAIN_DECK_SCREEN)
		notifyListeners(nil)
	end)
end

return GuiController
