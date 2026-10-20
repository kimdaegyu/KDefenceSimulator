--!strict
--[[
	LeftMenuUIController (Client)
	역할: StarterGui MainDeckScreenGui 좌측 메뉴와 골드 수량을 PlayerData 와 동기화합니다.
	      소환 버튼은 소환 화면을, 패스 버튼은 시즌 패스 화면을 엽니다.
	      유닛·소환·패스 버튼 우상단 배지는 업그레이드 가능 수, 일반 소환권, 받을 수 있는 패스 보상 수입니다.
]]

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Util = Shared:WaitForChild("Util")

local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local DeckScreenState = require(Util:WaitForChild("DeckScreenState"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local SCREEN_GUI_NAME = "MainDeckScreenGui"
local LEFT_MENU_FRAME_NAME = "LeftMenuFrame"

local ITEM_ID_GOLD = 1
local ITEM_ID_DECK = 10008
local ITEM_ID_SUMMON = 10039
local ITEM_ID_PASS = 10069
local ITEM_ID_CHEVRON = 10053

-- 버튼 높이 44 의 50%. 우상단에서 4px 만 밖으로 나가 버튼 사이 5px 간격 안에 둡니다.
local BADGE_HEIGHT = 22
local BADGE_HANG = 4
local MINT = Color3.fromRGB(98, 234, 212)
local INK = Color3.fromRGB(33, 22, 52)
local PULSE_UP = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local PULSE_DOWN = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)

type BadgeRefs = {
	Frame: Frame,
	Label: TextLabel,
	Scale: UIScale,
	Shown: number?,
	Pulse: Tween?,
}

type MenuButtonRefs = {
	Button: ImageButton,
	Icon: ImageLabel,
	Label: TextLabel,
	Badge: BadgeRefs,
	Key: string,
	Fallback: string,
}

type CurrencyInfoRefs = {
	Frame: Frame,
	Icon: ImageLabel,
	AmountLabel: TextLabel,
}

type LeftMenuUIRefs = {
	DeckButton: MenuButtonRefs,
	GoldInfo: CurrencyInfoRefs,
	SummonButton: MenuButtonRefs,
	PassButton: MenuButtonRefs,
}

local LeftMenuUIController = {}

local uiRefs: LeftMenuUIRefs? = nil
local isInitialized = false
local disconnectChanged: (() -> ())? = nil
local goldOverride: number? = nil
local goldBaseline: number? = nil

local function resolveIcon(parent: Instance, contextName: string): ImageLabel?
	local icon = parent:FindFirstChild("Icon", true)
	if icon == nil or not icon:IsA("ImageLabel") then
		warn(`[LeftMenuUIController] {contextName} Icon(ImageLabel) 을 찾지 못했습니다.`)
		return nil
	end

	return icon
end

local function createNoticeBadge(button: ImageButton): BadgeRefs
	local existing = button:FindFirstChild("NoticeBadge")
	if existing ~= nil then
		existing:Destroy()
	end

	local badge = Instance.new("Frame")
	badge.Name = "NoticeBadge"
	badge.AnchorPoint = Vector2.new(1, 0)
	badge.Position = UDim2.new(1, BADGE_HANG, 0, -BADGE_HANG)
	badge.Size = UDim2.fromOffset(BADGE_HEIGHT, BADGE_HEIGHT)
	badge.BackgroundColor3 = MINT
	badge.BorderSizePixel = 0
	badge.Active = false
	badge.Interactable = false
	badge.Visible = false
	badge.ZIndex = 4
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = badge
	local outline = Instance.new("UIStroke")
	outline.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	outline.Color = INK
	outline.Thickness = 1.5
	outline.Parent = badge

	local amount = TextLabelUtil.create()
	amount.Name = "Amount"
	amount.BackgroundTransparency = 1
	amount.Size = UDim2.fromScale(1, 1)
	amount.Font = Enum.Font.GothamBold
	amount.TextSize = 14
	amount.TextScaled = false
	amount.TextXAlignment = Enum.TextXAlignment.Center
	amount.TextYAlignment = Enum.TextYAlignment.Center
	amount.Text = ""
	amount.Active = false
	amount.Interactable = false
	amount.ZIndex = 5
	amount.Parent = badge
	MintTextStyle.apply(amount)

	local scale = Instance.new("UIScale")
	scale.Parent = badge
	badge.Parent = button
	return { Frame = badge, Label = amount, Scale = scale, Shown = nil, Pulse = nil }
end

local function badgeText(count: number): string?
	if count <= 0 then
		return nil
	end
	if count >= 100 then
		return "99+"
	end
	return tostring(count)
end

local function badgeWidth(text: string): number
	if #text <= 1 then
		return BADGE_HEIGHT
	end
	return BADGE_HEIGHT + 8 * (#text - 1)
end

local function pulseBadge(badge: BadgeRefs)
	if badge.Pulse ~= nil then
		badge.Pulse:Cancel()
		badge.Pulse = nil
	end
	badge.Scale.Scale = 1
	local up = TweenService:Create(badge.Scale, PULSE_UP, { Scale = 1.16 })
	badge.Pulse = up
	up.Completed:Once(function(state)
		if state ~= Enum.PlaybackState.Completed or badge.Frame.Parent == nil then
			return
		end
		local down = TweenService:Create(badge.Scale, PULSE_DOWN, { Scale = 1 })
		badge.Pulse = down
		down:Play()
	end)
	up:Play()
end

local function applyBadge(badge: BadgeRefs, count: number)
	local text = badgeText(count)
	local previous = badge.Shown
	badge.Shown = count
	if text == nil then
		badge.Frame.Visible = false
		badge.Scale.Scale = 1
		return
	end
	badge.Label.Text = text
	badge.Frame.Size = UDim2.fromOffset(badgeWidth(text), BADGE_HEIGHT)
	badge.Frame.Visible = true
	if previous ~= nil and count > previous then
		pulseBadge(badge)
	end
end

local function fixedText(key: string, fallback: string): string
	local text = Localization.getText(key)
	if text == "" or text == key or string.find(text, "{", 1, true) ~= nil then
		return fallback
	end
	return text
end

local function resolveMenuButton(button: Instance, key: string, fallback: string): MenuButtonRefs?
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

	local legacyBadge = button:FindFirstChild("Badge")
	if legacyBadge ~= nil and legacyBadge:IsA("GuiObject") then
		legacyBadge.Visible = false
	end

	label.AutoLocalize = false
	return {
		Button = button,
		Icon = icon,
		Label = label,
		Badge = createNoticeBadge(button),
		Key = key,
		Fallback = fallback,
	}
end

local function resolveCurrencyInfo(frame: Instance): CurrencyInfoRefs?
	if not frame:IsA("Frame") then
		warn(`[LeftMenuUIController] {frame.Name} Frame 형식이 올바르지 않습니다.`)
		return nil
	end

	local icon = frame:FindFirstChild("Icon", true)
	if icon == nil or not icon:IsA("ImageLabel") then
		warn(`[LeftMenuUIController] {frame.Name} Icon(ImageLabel) 을 찾지 못했습니다.`)
		return nil
	end
	local amountLabel = frame:FindFirstChild("AmountLabel", true)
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

	local deckButton = leftMenuFrame:WaitForChild("DeckButton", 5)
	local topBar = root:WaitForChild("TopBar", 5)
	local goldInfoFrame = if topBar ~= nil then topBar:WaitForChild("GoldInfoFrame", 5) else nil
	local summonButton = leftMenuFrame:WaitForChild("SummonButton", 5)
	local passButton = leftMenuFrame:WaitForChild("PassButton", 5)
	if deckButton == nil or goldInfoFrame == nil or summonButton == nil or passButton == nil then
		local missing = {}
		if deckButton == nil then
			table.insert(missing, "DeckButton")
		end
		if goldInfoFrame == nil then
			table.insert(missing, "GoldInfoFrame")
		end
		if summonButton == nil then
			table.insert(missing, "SummonButton")
		end
		if passButton == nil then
			table.insert(missing, "PassButton")
		end
		warn(`[LeftMenuUIController] LeftMenuFrame 필수 자식 요소를 찾지 못했습니다: {table.concat(missing, ", ")}`)
		return nil
	end

	local deckButtonRefs = resolveMenuButton(deckButton, LocalizationKeys.UI.LeftMenu.UnitDeck, "Units · Deck")
	local goldInfoRefs = resolveCurrencyInfo(goldInfoFrame)
	local summonButtonRefs = resolveMenuButton(summonButton, LocalizationKeys.UI.LeftMenu.Summon, "Summon")
	local passButtonRefs = resolveMenuButton(passButton, LocalizationKeys.UI.LeftMenu.Pass, "Pass")
	if deckButtonRefs == nil or goldInfoRefs == nil or summonButtonRefs == nil or passButtonRefs == nil then
		return nil
	end

	return {
		DeckButton = deckButtonRefs,
		GoldInfo = goldInfoRefs,
		SummonButton = summonButtonRefs,
		PassButton = passButtonRefs,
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

local function applyChevron(button: ImageButton)
	local chevron = button:FindFirstChild("Chevron")
	if chevron ~= nil and chevron:IsA("ImageLabel") then
		applyItemIcon(chevron, ITEM_ID_CHEVRON, `{button.Name}.Chevron`)
	end
end

local function applyStaticSection(refs: LeftMenuUIRefs)
	applyItemIcon(refs.DeckButton.Icon, ITEM_ID_DECK, "DeckButton")
	refs.DeckButton.Label.Text = fixedText(refs.DeckButton.Key, refs.DeckButton.Fallback)
	applyChevron(refs.DeckButton.Button)

	applyItemIcon(refs.GoldInfo.Icon, ITEM_ID_GOLD, "GoldInfoFrame")

	applyItemIcon(refs.SummonButton.Icon, ITEM_ID_SUMMON, "SummonButton")
	refs.SummonButton.Label.Text = fixedText(refs.SummonButton.Key, refs.SummonButton.Fallback)
	applyChevron(refs.SummonButton.Button)

	applyItemIcon(refs.PassButton.Icon, ITEM_ID_PASS, "PassButton")
	refs.PassButton.Label.Text = fixedText(refs.PassButton.Key, refs.PassButton.Fallback)
	applyChevron(refs.PassButton.Button)
end

local function applyCurrencySection(refs: LeftMenuUIRefs, data: PlayerData)
	if goldOverride ~= nil and goldBaseline ~= nil and data.Items.Gold ~= goldBaseline then
		goldOverride = nil
		goldBaseline = nil
	end
	local amount = if goldOverride ~= nil then goldOverride else data.Items.Gold
	refs.GoldInfo.AmountLabel.Text = CurrencyUtil.format(amount)
end

local function applyNotices(refs: LeftMenuUIRefs, data: PlayerData)
	local passId = PassProgress.getActivePassId(TimeUtil.getCurrentUnixTime())
	applyBadge(refs.DeckButton.Badge, DeckScreenState.countUpgradeableUnits(data))
	applyBadge(refs.SummonButton.Badge, math.max(0, math.floor(data.Items.NormalSummonTicket)))
	applyBadge(refs.PassButton.Badge, if passId ~= nil then PassProgress.countActionableClaims(data, passId) else 0)
end

local function applyPlayerData(data: PlayerData)
	local refs = uiRefs
	if refs == nil then
		return
	end

	applyCurrencySection(refs, data)
	applyNotices(refs, data)
end

local function bindPlayerData(refs: LeftMenuUIRefs)
	if disconnectChanged ~= nil then
		disconnectChanged()
		disconnectChanged = nil
	end
	disconnectChanged = PlayerDataController.onChanged(applyPlayerData)
	local screen = refs.DeckButton.Button:FindFirstAncestorOfClass("ScreenGui")
	if screen == nil then
		return
	end
	screen.Destroying:Connect(function()
		if disconnectChanged ~= nil then
			disconnectChanged()
			disconnectChanged = nil
		end
	end)
end

local function bindInteractions(refs: LeftMenuUIRefs)
	refs.DeckButton.Button.Activated:Connect(function()
		GuiController.showDeck()
	end)
	refs.SummonButton.Button.Activated:Connect(function()
		GuiController.showGacha()
	end)
	refs.PassButton.Button.Activated:Connect(function()
		GuiController.showSeasonPass()
	end)
end

function LeftMenuUIController.getGoldIcon(): GuiObject?
	local refs = uiRefs
	if refs == nil then
		return nil
	end
	return refs.GoldInfo.Icon
end

function LeftMenuUIController.getSummonButton(): GuiObject?
	local refs = uiRefs
	if refs == nil then
		return nil
	end
	return refs.SummonButton.Button
end

function LeftMenuUIController.getPassButton(): GuiObject?
	local refs = uiRefs
	if refs == nil then
		return nil
	end
	return refs.PassButton.Button
end

function LeftMenuUIController.getPassIcon(): GuiObject?
	local refs = uiRefs
	if refs == nil then
		return nil
	end
	return refs.PassButton.Icon
end

-- 연출이 보여주는 임시 골드입니다. baseline 과 서버 잔액이 달라지면 즉시 서버 값을 씁니다.
function LeftMenuUIController.setGoldPresentation(amount: number?, baseline: number?)
	goldOverride = if amount ~= nil then math.floor(amount) else nil
	goldBaseline = if baseline ~= nil then math.floor(baseline) else nil
	local refs = uiRefs
	local data = PlayerDataController.get()
	if refs ~= nil and data ~= nil then
		applyCurrencySection(refs, data)
	end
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
		applyStaticSection(refs)
		bindInteractions(refs)
		task.spawn(function()
			Localization.preloadAsync()
			if uiRefs ~= nil then
				applyStaticSection(uiRefs)
			end
		end)

		local data = PlayerDataController.waitFor()
		if data == nil then
			warn("[LeftMenuUIController] PlayerData 로드를 기다리지 못했습니다.")
			return
		end

		applyPlayerData(data)
		bindPlayerData(refs)
		GuiController.markMainDeckSectionReady("LeftMenuUI")
	end)
end

return LeftMenuUIController
