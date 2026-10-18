--!strict
--[[
	CurrencyShopUIController (Client)
	역할: StarterGui CurrencyShopGui(통합 재화 상점)를 ShopDataSheet·RewardDataSheet·Developer Product 정보로 채웁니다.
	      위 행은 골드 상품, 아래 행은 구슬 상품이며 각 행은 SortOrder 순으로 왼쪽부터 놓입니다.
	      지급 수량은 상품의 RewardDataSheet 행(ShopData.getGrant)에서만 읽고, 가격은 Roblox 에서 조회한 값만 씁니다.
	      상품 ID 가 없거나, 보상 행이 지급할 수 없거나, 보유량 + 지급량이 상한을 넘거나,
	      가격 조회 전·실패 상태면 구매 버튼을 막습니다.
	      구매창 종료(PromptProductPurchaseFinished)는 버튼 상태만 되돌리며 성공 표시나 지급을 하지 않습니다.
	      지급 결과는 서버 영수증 처리가 남긴 Shop.Notices 로 PassRewardPopupController 가 띄웁니다.
]]

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Constants = require(Shared:WaitForChild("Constants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local Orb = require(Shared:WaitForChild("Orb"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local ShopPurchase = require(Shared:WaitForChild("ShopPurchase"))
local ItemData = require(Data:WaitForChild("ItemData"))
local ShopData = require(Data:WaitForChild("ShopData"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local UIImageUtil = require(Util:WaitForChild("UIImageUtil"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local Layout = require(Controllers:WaitForChild("SeasonPassLayout"))

type PlayerData = PlayerDataSchema.PlayerData
type ShopProduct = ShopData.ShopProduct
type ShopCategory = ShopData.ShopCategory

type CardState = "NotReady" | "CapReached" | "Loading" | "Failed" | "Ready" | "Purchasing"

type CardRefs = {
	Product: ShopProduct,
	Frame: Frame,
	NameLabel: TextLabel,
	Art: ImageLabel,
	AmountLabel: TextLabel,
	BuyButton: TextButton,
	BuyStroke: UIStroke,
	PriceRow: Frame,
	RobuxIcon: ImageLabel,
	PriceLabel: TextLabel,
	StatusLabel: TextLabel,
	StatusStroke: UIStroke,
}

type PriceState = {
	Status: "Loading" | "Ready" | "Failed",
	Price: number?,
}

type ScreenRefs = {
	Gui: ScreenGui,
	DimGui: ScreenGui,
	SafeRoot: Frame,
	PanelScale: UIScale,
	TitleLabel: TextLabel,
	CloseButton: TextButton,
	GoldHighlight: Frame,
	OrbHighlight: Frame,
	GoldTitle: TextLabel,
	GoldCaption: TextLabel,
	GoldValue: TextLabel,
	OrbTitle: TextLabel,
	FreeCaption: TextLabel,
	FreeValue: TextLabel,
	OwnedCaption: TextLabel,
	OwnedValue: TextLabel,
	ChargeCaption: TextLabel,
	ChargeValue: TextLabel,
	FooterLabel: TextLabel,
	Rows: { [string]: Frame },
	CardTemplate: Frame,
}

local Keys = LocalizationKeys.UI.Shop
local ORB_DETAIL = LocalizationKeys.UI.OrbDetail

local SCREEN_GUI_NAME = "CurrencyShopGui"
local DIM_GUI_NAME = "CurrencyShopDimGui"
local FOCUS_ATTRIBUTE = "ShopFocus"
local PANEL_WIDTH = 640
local PANEL_HEIGHT = 408
local CARDS_PER_ROW = 4
local BALANCE_REFRESH_SECONDS = 1

local DIM_COLOR = Color3.fromRGB(10, 8, 18)
local MINT = Color3.fromRGB(98, 234, 212)
local MINT_LIGHT = Color3.fromRGB(200, 255, 245)
local CARD = Color3.fromRGB(48, 38, 63)
local TRAY_STROKE = Color3.fromRGB(118, 91, 159)
local INK = Color3.fromRGB(22, 34, 44)
local TEXT_MUTED = Color3.fromRGB(196, 186, 220)
local STROKE_DARK = Color3.fromRGB(16, 12, 26)
local GOLD_TEXT = Color3.fromRGB(255, 196, 84)
local ORB_TEXT = Color3.fromRGB(128, 222, 255)

local CurrencyShopUIController = {}

local isInitialized = false
local refs: ScreenRefs? = nil
local cards: { CardRefs } = {}
local priceStates: { [number]: PriceState } = {}
local pendingProductId: number? = nil
local highlightTweens: { Tween } = {}
local renderQueued = false
local renderRunning = false

local function text(key: string, args: { [string]: any }?): string
	return Localization.getTextAsync(key, Players.LocalPlayer, args)
end

local setText = Layout.fitText

local function child(parent: Instance, name: string, className: string): any
	local found = parent:WaitForChild(name, 10)
	assert(found ~= nil and found:IsA(className), `[CurrencyShopUIController] {parent:GetFullName()}.{name} ({className}) 를 찾지 못했습니다.`)
	return found
end

local scheduleRender: () -> ()

-- ------------------------------------------------------------------ refs

local function buildRefs(playerGui: PlayerGui): ScreenRefs?
	local gui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	if gui == nil or not gui:IsA("ScreenGui") then
		warn(`[CurrencyShopUIController] {SCREEN_GUI_NAME} ScreenGui 를 찾지 못했습니다.`)
		return nil
	end

	local dimGui = Instance.new("ScreenGui")
	dimGui.Name = DIM_GUI_NAME
	dimGui.ResetOnSpawn = false
	dimGui.IgnoreGuiInset = true
	dimGui.ScreenInsets = Enum.ScreenInsets.None
	dimGui.DisplayOrder = gui.DisplayOrder - 1
	dimGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	dimGui.Enabled = gui.Enabled
	local dim = Instance.new("Frame")
	dim.Name = "Dim"
	dim.Size = UDim2.fromScale(1, 1)
	dim.BackgroundColor3 = DIM_COLOR
	dim.BackgroundTransparency = 0.35
	dim.BorderSizePixel = 0
	dim.Active = true
	dim.Parent = dimGui
	dimGui.Parent = playerGui

	local safeRoot = child(gui, "SafeRoot", "Frame")
	local panel = child(safeRoot, "Panel", "Frame")
	local header = child(panel, "Header", "Frame")
	local goldSection = child(panel, "GoldSection", "Frame")
	local goldPill = child(goldSection, "BalancePill", "Frame")
	local orbSection = child(panel, "OrbSection", "Frame")
	local orbPill = child(orbSection, "BalancePill", "Frame")
	local templates = child(gui, "Templates", "Folder")

	return {
		Gui = gui,
		DimGui = dimGui,
		SafeRoot = safeRoot,
		PanelScale = child(panel, "PanelScale", "UIScale"),
		TitleLabel = child(header, "TitleLabel", "TextLabel"),
		CloseButton = child(header, "CloseButton", "TextButton"),
		GoldHighlight = child(panel, "GoldHighlight", "Frame"),
		OrbHighlight = child(panel, "OrbHighlight", "Frame"),
		GoldTitle = child(goldSection, "TitleLabel", "TextLabel"),
		GoldCaption = child(goldPill, "Caption", "TextLabel"),
		GoldValue = child(goldPill, "Value", "TextLabel"),
		OrbTitle = child(orbSection, "TitleLabel", "TextLabel"),
		FreeCaption = child(orbPill, "FreeCaption", "TextLabel"),
		FreeValue = child(orbPill, "FreeValue", "TextLabel"),
		OwnedCaption = child(orbPill, "OwnedCaption", "TextLabel"),
		OwnedValue = child(orbPill, "OwnedValue", "TextLabel"),
		ChargeCaption = child(orbPill, "ChargeCaption", "TextLabel"),
		ChargeValue = child(orbPill, "ChargeValue", "TextLabel"),
		FooterLabel = child(panel, "FooterLabel", "TextLabel"),
		Rows = {
			Gold = child(panel, "GoldRow", "Frame"),
			Orb = child(panel, "OrbRow", "Frame"),
		},
		CardTemplate = child(templates, "ProductCard", "Frame"),
	}
end

local function applyStaticVisuals(ui: ScreenRefs)
	local panel = child(ui.SafeRoot, "Panel", "Frame")
	local header = child(panel, "Header", "Frame")
	UIImageUtil.apply(child(header, "GhostLeft", "ImageLabel"), "ornament-ghost")
	UIImageUtil.apply(child(header, "GhostRight", "ImageLabel"), "ornament-ghost")
	ItemIconUtil.apply(child(ui.CloseButton, "Icon", "ImageLabel"), UIIconIds.Close)
	local goldSection = child(panel, "GoldSection", "Frame")
	local orbSection = child(panel, "OrbSection", "Frame")
	UIImageUtil.apply(child(goldSection, "Icon", "ImageLabel"), "ornament-ghost")
	UIImageUtil.apply(child(orbSection, "Icon", "ImageLabel"), "ornament-ghost")
	ItemIconUtil.apply(child(child(goldSection, "BalancePill", "Frame"), "Icon", "ImageLabel"), Constants.ItemId.Gold)
	ItemIconUtil.apply(child(child(orbSection, "BalancePill", "Frame"), "Icon", "ImageLabel"), Constants.ItemId.Orb)
end

local function applyLayout(ui: ScreenRefs)
	local size = ui.SafeRoot.AbsoluteSize
	ui.PanelScale.Scale = Layout.computeScale(size.X, size.Y, PANEL_WIDTH, PANEL_HEIGHT)
end

-- ------------------------------------------------------------------ price

local function fetchPrice(developerProductId: number)
	local existing = priceStates[developerProductId]
	if existing ~= nil and existing.Status ~= "Failed" then
		return
	end
	priceStates[developerProductId] = { Status = "Loading" }
	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfo(developerProductId, Enum.InfoType.Product)
		end)
		local price = if ok and typeof(info) == "table" then info.PriceInRobux else nil
		local forSale = not (ok and typeof(info) == "table" and info.IsForSale == false)
		if typeof(price) == "number" and price > 0 and forSale then
			priceStates[developerProductId] = { Status = "Ready", Price = math.floor(price) }
		else
			if not ok then
				warn(`[CurrencyShopUIController] Developer Product {developerProductId} 가격 조회 실패: {info}`)
			else
				warn(`[CurrencyShopUIController] Developer Product {developerProductId} 가격 정보가 없거나 판매 중이 아닙니다.`)
			end
			priceStates[developerProductId] = { Status = "Failed" }
		end
		scheduleRender()
	end)
end

-- 실패한 조회는 상점을 다시 열 때 한 번 더 시도합니다.
local function requestPrices()
	for _, card in cards do
		local productId = card.Product.DeveloperProductId
		if productId > 0 and ShopData.getGrant(card.Product) ~= nil then
			fetchPrice(productId)
		end
	end
end

local function getCardState(card: CardRefs): (CardState, number?)
	local product = card.Product
	if not ShopData.isPurchasable(product) then
		return "NotReady", nil
	end
	local data = PlayerDataController.get()
	if data ~= nil and not ShopPurchase.fitsCap(data, product) then
		return "CapReached", nil
	end
	local priceState = priceStates[product.DeveloperProductId]
	if priceState == nil or priceState.Status == "Loading" then
		return "Loading", nil
	end
	if priceState.Status == "Failed" or priceState.Price == nil then
		return "Failed", nil
	end
	if pendingProductId == product.DeveloperProductId then
		return "Purchasing", priceState.Price
	end
	return "Ready", priceState.Price
end

-- ------------------------------------------------------------------ cards

local function amountText(product: ShopProduct): string
	local grant = ShopData.getGrant(product)
	if grant == nil then
		return "-"
	end
	local amount = CurrencyUtil.format(grant.Amount)
	if grant.ItemId == Constants.ItemId.Gold then
		return text(Keys.GoldAmount, { amount = amount })
	elseif grant.ItemId == Constants.ItemId.Orb then
		return text(Keys.OrbAmount, { amount = amount })
	end
	local itemName = ItemData.getLocalizedName(grant.ItemId, Players.LocalPlayer) or tostring(grant.ItemId)
	return text(Keys.ItemAmount, { amount = amount, item = itemName })
end

local requestPurchase: (card: CardRefs) -> ()

local function createCard(ui: ScreenRefs, product: ShopProduct, row: Frame): CardRefs
	local frame = ui.CardTemplate:Clone()
	frame.Name = `Product_{product.Id}`
	frame.LayoutOrder = product.SortOrder
	frame.Visible = true
	local buyButton = child(frame, "BuyButton", "TextButton") :: TextButton
	local priceRow = child(buyButton, "PriceRow", "Frame") :: Frame
	local statusLabel = child(buyButton, "StatusLabel", "TextLabel") :: TextLabel
	local card: CardRefs = {
		Product = product,
		Frame = frame,
		NameLabel = child(frame, "NameLabel", "TextLabel"),
		Art = child(frame, "Art", "ImageLabel"),
		AmountLabel = child(frame, "AmountLabel", "TextLabel"),
		BuyButton = buyButton,
		BuyStroke = child(buyButton, "UIStroke", "UIStroke"),
		PriceRow = priceRow,
		RobuxIcon = child(priceRow, "RobuxIcon", "ImageLabel"),
		PriceLabel = child(priceRow, "PriceLabel", "TextLabel"),
		StatusLabel = statusLabel,
		StatusStroke = child(statusLabel, "TextStroke", "UIStroke"),
	}

	UIImageUtil.apply(card.Art, product.ImageId)
	ItemIconUtil.apply(card.RobuxIcon, UIIconIds.Robux)
	card.RobuxIcon.ImageColor3 = INK
	local grant = ShopData.getGrant(product)
	card.AmountLabel.TextColor3 = if grant ~= nil and grant.ItemId == Constants.ItemId.Orb then ORB_TEXT else GOLD_TEXT

	buyButton.Activated:Connect(function()
		requestPurchase(card)
	end)
	frame.Parent = row
	return card
end

local function buildCards(ui: ScreenRefs)
	for _, category in ShopData.CATEGORIES do
		local products = ShopData.getByCategory(category)
		for index, product in products do
			if index > CARDS_PER_ROW then
				warn(`[CurrencyShopUIController] {category} 상품이 {CARDS_PER_ROW}개를 넘어 ShopDataSheet {product.Id} 를 표시하지 않습니다.`)
				continue
			end
			table.insert(cards, createCard(ui, product, ui.Rows[category]))
		end
	end
end

local function applyCardState(card: CardRefs)
	local state, price = getCardState(card)
	local enabled = state == "Ready"
	local button = card.BuyButton
	button.Active = enabled
	button.AutoButtonColor = enabled
	button.Selectable = enabled

	if state == "Ready" or state == "Purchasing" then
		button.BackgroundColor3 = MINT
		button.BackgroundTransparency = if state == "Purchasing" then 0.35 else 0
		card.BuyStroke.Color = MINT_LIGHT
	else
		button.BackgroundColor3 = CARD
		button.BackgroundTransparency = 0
		card.BuyStroke.Color = TRAY_STROKE
	end

	local showPrice = state == "Ready"
	card.PriceRow.Visible = showPrice
	card.StatusLabel.Visible = not showPrice
	if showPrice and price ~= nil then
		card.PriceLabel.Text = CurrencyUtil.format(price)
		MintTextStyle.apply(card.PriceLabel)
		return
	end
	MintTextStyle.showOnDark(card.PriceLabel)

	local statusKey = if state == "Loading"
		then Keys.PriceLoading
		elseif state == "Failed" then Keys.PriceUnavailable
		elseif state == "Purchasing" then Keys.Purchasing
		elseif state == "CapReached" then Keys.CapReached
		else Keys.NotReady
	local onMint = state == "Purchasing"
	if onMint then
		MintTextStyle.apply(card.StatusLabel)
	else
		card.StatusLabel.TextColor3 = TEXT_MUTED
		MintTextStyle.showOnDark(card.StatusLabel)
	end
	card.StatusStroke.Enabled = not onMint
	card.StatusStroke.Color = if onMint then MINT_LIGHT else STROKE_DARK
	setText(card.StatusLabel, text(statusKey))
end

-- ------------------------------------------------------------------ balances

local function renderBalances(ui: ScreenRefs, data: PlayerData?)
	if data == nil then
		setText(ui.GoldValue, "...")
		setText(ui.FreeValue, "...")
		setText(ui.OwnedValue, "...")
		setText(ui.ChargeValue, "")
		return
	end
	setText(ui.GoldValue, CurrencyUtil.format(data.Items.Gold))

	local now = Orb.getNowUnix()
	local pending = Orb.getPendingAmount(data, now)
	local free = Orb.getFree(data) + pending
	local cap = Orb.getCap()
	setText(ui.FreeValue, `{CurrencyUtil.format(free)} / {CurrencyUtil.format(cap)}`)
	setText(ui.OwnedValue, CurrencyUtil.format(Orb.getPaid(data)))

	if cap > 0 and free >= cap then
		setText(ui.ChargeValue, text(ORB_DETAIL.ChargeFull))
	elseif Orb.getAddPerMinute() <= 0 or cap <= 0 then
		setText(ui.ChargeValue, text(ORB_DETAIL.ChargeDisabled))
	else
		local seconds = Orb.getSecondsUntilNextClaim(data, now)
		local remain = if seconds == nil then 0 else math.max(0, math.floor(seconds))
		setText(ui.ChargeValue, string.format("%02d:%02d", math.floor(remain / 60), remain % 60))
	end
end

local function renderStatic(ui: ScreenRefs)
	setText(ui.TitleLabel, text(Keys.Title))
	setText(ui.GoldTitle, text(Keys.GoldSection))
	setText(ui.GoldCaption, text(Keys.OwnedGold))
	setText(ui.OrbTitle, text(Keys.OrbSection))
	setText(ui.FreeCaption, text(ORB_DETAIL.FreeLabel))
	setText(ui.OwnedCaption, text(ORB_DETAIL.OwnedLabel))
	setText(ui.ChargeCaption, text(ORB_DETAIL.ChargeLabel))
	setText(ui.FooterLabel, text(Keys.Footer))
	for _, card in cards do
		setText(card.NameLabel, text(card.Product.NameKey))
		setText(card.AmountLabel, amountText(card.Product))
	end
end

local function render()
	local ui = refs
	if ui == nil then
		return
	end
	renderStatic(ui)
	renderBalances(ui, PlayerDataController.get())
	for _, card in cards do
		applyCardState(card)
	end
end

-- Localization.getTextAsync 가 yield 할 수 있어 렌더를 한 번에 하나씩만 돌립니다.
scheduleRender = function()
	if renderRunning then
		renderQueued = true
		return
	end
	renderRunning = true
	task.spawn(function()
		repeat
			renderQueued = false
			local ok, err = pcall(render)
			if not ok then
				warn(`[CurrencyShopUIController] render 실패: {err}`)
			end
		until not renderQueued
		renderRunning = false
	end)
end

-- ------------------------------------------------------------------ highlight

local function playHighlight(ui: ScreenRefs, category: ShopCategory)
	for _, tween in highlightTweens do
		tween:Cancel()
	end
	table.clear(highlightTweens)
	for _, frame in { ui.GoldHighlight, ui.OrbHighlight } do
		frame.BackgroundTransparency = 1
		local stroke = frame:FindFirstChild("HighlightStroke")
		if stroke ~= nil and stroke:IsA("UIStroke") then
			stroke.Transparency = 1
		end
	end

	local target = if category == "Gold" then ui.GoldHighlight else ui.OrbHighlight
	local stroke = target:FindFirstChild("HighlightStroke")
	target.BackgroundTransparency = 0.82
	local info = TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 0.7)
	table.insert(highlightTweens, TweenService:Create(target, info, { BackgroundTransparency = 1 }))
	if stroke ~= nil and stroke:IsA("UIStroke") then
		stroke.Transparency = 0
		table.insert(highlightTweens, TweenService:Create(stroke, info, { Transparency = 1 }))
	end
	for _, tween in highlightTweens do
		tween:Play()
	end
end

local function consumeFocus(ui: ScreenRefs)
	if not ui.Gui.Enabled then
		return
	end
	local focus = ui.Gui:GetAttribute(FOCUS_ATTRIBUTE)
	if focus == nil then
		return
	end
	ui.Gui:SetAttribute(FOCUS_ATTRIBUTE, nil)
	if focus == "Gold" or focus == "Orb" then
		playHighlight(ui, focus :: ShopCategory)
	end
end

-- ------------------------------------------------------------------ purchase

requestPurchase = function(card: CardRefs)
	if pendingProductId ~= nil then
		return
	end
	local state = getCardState(card)
	if state ~= "Ready" then
		return
	end
	local productId = card.Product.DeveloperProductId
	pendingProductId = productId
	SoundManager.playSfx("UIClick")
	scheduleRender()
	local ok, err = pcall(function()
		MarketplaceService:PromptProductPurchase(Players.LocalPlayer, productId)
	end)
	if not ok then
		warn(`[CurrencyShopUIController] Developer Product {productId} 구매창을 열지 못했습니다: {err}`)
		pendingProductId = nil
		scheduleRender()
	end
end

-- ------------------------------------------------------------------ bind

local function bind(ui: ScreenRefs)
	ui.CloseButton.Activated:Connect(function()
		GuiController.showMainDeck()
	end)
	ui.SafeRoot:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		applyLayout(ui)
	end)
	ui.Gui:GetPropertyChangedSignal("Enabled"):Connect(function()
		ui.DimGui.Enabled = ui.Gui.Enabled
		if ui.Gui.Enabled then
			applyLayout(ui)
			requestPrices()
			scheduleRender()
			task.defer(consumeFocus, ui)
		else
			pendingProductId = nil
		end
	end)
	ui.Gui:GetAttributeChangedSignal(FOCUS_ATTRIBUTE):Connect(function()
		consumeFocus(ui)
	end)

	-- 결제 결과는 서버 영수증 처리로만 반영됩니다. 여기서는 버튼 대기 상태만 풉니다.
	MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId: number, productId: number, _isPurchased: boolean)
		if userId ~= Players.LocalPlayer.UserId or productId ~= pendingProductId then
			return
		end
		pendingProductId = nil
		scheduleRender()
	end)

	PlayerDataController.onChanged(function()
		if ui.Gui.Enabled then
			scheduleRender()
		end
	end)
end

function CurrencyShopUIController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	task.spawn(function()
		local player = Players.LocalPlayer
		local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
		local ui = buildRefs(playerGui)
		if ui == nil then
			return
		end
		Localization.preloadAsync()
		refs = ui
		applyStaticVisuals(ui)
		buildCards(ui)
		applyLayout(ui)
		ui.DimGui.Enabled = ui.Gui.Enabled
		bind(ui)
		if ui.Gui.Enabled then
			requestPrices()
			task.defer(consumeFocus, ui)
		end
		scheduleRender()

		while true do
			task.wait(BALANCE_REFRESH_SECONDS)
			if ui.Gui.Enabled then
				renderBalances(ui, PlayerDataController.get())
			end
		end
	end)
end

return CurrencyShopUIController
