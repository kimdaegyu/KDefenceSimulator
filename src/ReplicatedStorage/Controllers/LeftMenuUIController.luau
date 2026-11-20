--!strict
--[[
	LeftMenuUIController (Client)
	역할: StarterGui MainDeckScreenGui 좌측 메뉴와 골드 수량을 PlayerData 와 동기화합니다.
	      소환 버튼은 소환 화면을, 패스 버튼은 시즌 패스 화면을 엽니다.
	      유닛·소환·패스 버튼 우상단 배지는 업그레이드 가능 수, 일반 소환권, 받을 수 있는 패스 보상 수입니다.
]]

local Players = game:GetService("Players")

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
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local DeckScreenState = require(Util:WaitForChild("DeckScreenState"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local NoticeBadgeUtil = require(Util:WaitForChild("NoticeBadgeUtil"))
local TitlePopupController = require(Controllers:WaitForChild("TitlePopupController"))
local TitleProgress = require(Shared:WaitForChild("TitleProgress"))

export type PlayerData = PlayerDataSchema.PlayerData

local SCREEN_GUI_NAME = "MainDeckScreenGui"
local LEFT_MENU_FRAME_NAME = "LeftMenuFrame"

local ITEM_ID_GOLD = 1
local ITEM_ID_DECK = 10008
local ITEM_ID_SUMMON = 10039
local ITEM_ID_PASS = 10069
local ITEM_ID_CHEVRON = 10053
local ACTIVATED_BOUND_ATTRIBUTE = "LeftMenuActivatedBound"

type MenuButtonRefs = {
	Button: ImageButton,
	Icon: ImageLabel,
	Label: TextLabel,
	Badge: NoticeBadgeUtil.BadgeRefs,
	Key: string,
	Fallback: string,
}

type CurrencyInfoRefs = {
	Frame: Frame,
	Icon: ImageLabel,
	AmountLabel: TextLabel,
}

type ShortcutButtonRefs = {
	Button: ImageButton,
	Icon: ImageLabel,
	Label: TextLabel,
	Key: string,
	Fallback: string,
	ItemId: number,
	Badge: NoticeBadgeUtil.BadgeRefs?,
}

type LeftMenuUIRefs = {
	DeckButton: MenuButtonRefs,
	GoldInfo: CurrencyInfoRefs,
	SummonButton: MenuButtonRefs,
	PassButton: MenuButtonRefs,
	ArenaButton: ShortcutButtonRefs,
	PartyButton: ShortcutButtonRefs,
	TitleButton: ShortcutButtonRefs,
}

local LeftMenuUIController = {}

local uiRefs: LeftMenuUIRefs? = nil
local isInitialized = false
local disconnectChanged: (() -> ())? = nil
local goldOverride: number? = nil
local goldBaseline: number? = nil
local partyState: any = nil

local function resolveIcon(parent: Instance, contextName: string): ImageLabel?
	local icon = parent:FindFirstChild("Icon", true)
	if icon == nil or not icon:IsA("ImageLabel") then
		warn(`[LeftMenuUIController] {contextName} Icon(ImageLabel) 을 찾지 못했습니다.`)
		return nil
	end

	return icon
end

local function fixedText(key: string, fallback: string): string
	local text = Localization.getText(key)
	if text == "" or text == key or string.find(text, "{", 1, true) ~= nil then
		return fallback
	end
	return text
end

local SHORTCUT_TEXT_SIZE = 18

local function applyShortcutLabel(label: TextLabel, value: string)
	label.Text = value
	label.TextScaled = false
	label.TextTruncate = Enum.TextTruncate.None
	label.TextWrapped = false
	label.TextSize = SHORTCUT_TEXT_SIZE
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
	Localization.bind(label, key, nil, fallback)
	return {
		Button = button,
		Icon = icon,
		Label = label,
		Badge = NoticeBadgeUtil.create(button),
		Key = key,
		Fallback = fallback,
	}
end

local function resolveShortcutButton(button: Instance, key: string, fallback: string, itemId: number): ShortcutButtonRefs?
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

	label.AutoLocalize = false
	Localization.bind(label, key, nil, fallback)
	label.TextTruncate = Enum.TextTruncate.None
	label.TextWrapped = false
	label.TextScaled = false
	button.AutoButtonColor = true
	icon.ScaleType = Enum.ScaleType.Fit
	icon.BackgroundTransparency = 1
	MintTextStyle.showOnDark(label)
	return {
		Button = button,
		Icon = icon,
		Label = label,
		Key = key,
		Fallback = fallback,
		ItemId = itemId,
		Badge = nil,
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
	local arenaButton = leftMenuFrame:FindFirstChild("ArenaButton", true)
	local partyButton = leftMenuFrame:FindFirstChild("PartyButton", true)
	local titleButton = leftMenuFrame:FindFirstChild("TitleButton", true)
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
	if arenaButton == nil or partyButton == nil or titleButton == nil then
		local missingShortcuts = {}
		if arenaButton == nil then
			table.insert(missingShortcuts, "ArenaButton")
		end
		if partyButton == nil then
			table.insert(missingShortcuts, "PartyButton")
		end
		if titleButton == nil then
			table.insert(missingShortcuts, "TitleButton")
		end
		warn(`[LeftMenuUIController] LeftMenuFrame 원형 버튼을 찾지 못했습니다: {table.concat(missingShortcuts, ", ")}`)
		return nil
	end

	local deckButtonRefs = resolveMenuButton(deckButton, LocalizationKeys.UI.LeftMenu.UnitDeck, "Units · Deck")
	local goldInfoRefs = resolveCurrencyInfo(goldInfoFrame)
	local summonButtonRefs = resolveMenuButton(summonButton, LocalizationKeys.UI.LeftMenu.Summon, "Summon")
	local passButtonRefs = resolveMenuButton(passButton, LocalizationKeys.UI.LeftMenu.Pass, "Pass")
	local arenaButtonRefs = resolveShortcutButton(arenaButton, LocalizationKeys.UI.LeftMenu.Arena, "Arena", UIIconIds.Arena)
	local partyButtonRefs = resolveShortcutButton(partyButton, LocalizationKeys.UI.LeftMenu.Party, "Party", UIIconIds.Party)
	local titleButtonRefs = resolveShortcutButton(titleButton, LocalizationKeys.UI.LeftMenu.Title, "Title", UIIconIds.Title)
	if titleButtonRefs ~= nil then
		titleButtonRefs.Badge = NoticeBadgeUtil.create(titleButtonRefs.Button)
	end
	if deckButtonRefs == nil or goldInfoRefs == nil or summonButtonRefs == nil or passButtonRefs == nil then
		return nil
	end
	if arenaButtonRefs == nil or partyButtonRefs == nil or titleButtonRefs == nil then
		return nil
	end

	return {
		DeckButton = deckButtonRefs,
		GoldInfo = goldInfoRefs,
		SummonButton = summonButtonRefs,
		PassButton = passButtonRefs,
		ArenaButton = arenaButtonRefs,
		PartyButton = partyButtonRefs,
		TitleButton = titleButtonRefs,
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

	for _, shortcut in { refs.ArenaButton, refs.PartyButton, refs.TitleButton } do
		applyItemIcon(shortcut.Icon, shortcut.ItemId, shortcut.Button.Name)
		shortcut.Icon.ScaleType = Enum.ScaleType.Fit
		shortcut.Label.TextScaled = false
		shortcut.Label.TextTruncate = Enum.TextTruncate.None
		applyShortcutLabel(shortcut.Label, fixedText(shortcut.Key, shortcut.Fallback))
		MintTextStyle.showOnDark(shortcut.Label)
	end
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
	NoticeBadgeUtil.apply(refs.DeckButton.Badge, DeckScreenState.countUpgradeableUnits(data))
	NoticeBadgeUtil.apply(refs.SummonButton.Badge, math.max(0, math.floor(data.Items.NormalSummonTicket)))
	NoticeBadgeUtil.apply(refs.PassButton.Badge, if passId ~= nil then PassProgress.countActionableClaims(data, passId) else 0)
	local titleBadge = refs.TitleButton.Badge
	if titleBadge ~= nil then
		NoticeBadgeUtil.apply(titleBadge, TitleProgress.unseenCount(data))
	end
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

local function bindActivated(button: GuiButton, handler: () -> ())
	if button:GetAttribute(ACTIVATED_BOUND_ATTRIBUTE) == true then
		return
	end
	button:SetAttribute(ACTIVATED_BOUND_ATTRIBUTE, true)
	button.Activated:Connect(handler)
end

-- 콘텐츠 화면은 이후 작업에서 연결합니다. 지금은 입력 지점만 둡니다.
local function onArenaActivated()
end

local function onPartyActivated()
	require(Controllers:WaitForChild("RaidPartyUIController")).open(nil)
end

local PARTY_STROKE_NAME = "PartyStroke"
local PARTY_CROWN_NAME = "PartyCrown"
local PARTY_COUNT_NAME = "PartyCount"
local PARTY_HUD_COLOR = Color3.fromRGB(98, 234, 212)

local function partyCountLabel(label: TextLabel): TextLabel
	local parent = label.Parent
	local existing = if parent ~= nil then parent:FindFirstChild(PARTY_COUNT_NAME) else nil
	if existing ~= nil and existing:IsA("TextLabel") then
		return existing
	end
	local count = Instance.new("TextLabel")
	count.Name = PARTY_COUNT_NAME
	count.BackgroundTransparency = 1
	count.BorderSizePixel = 0
	count.AutoLocalize = false
	count.FontFace = label.FontFace
	count.TextColor3 = label.TextColor3
	count.TextXAlignment = Enum.TextXAlignment.Center
	count.TextYAlignment = Enum.TextYAlignment.Top
	count.TextScaled = false
	count.TextWrapped = false
	count.TextTruncate = Enum.TextTruncate.None
	count.ZIndex = label.ZIndex
	count.Visible = false
	local sourceStroke = label:FindFirstChild("TextStroke")
	if sourceStroke ~= nil and sourceStroke:IsA("UIStroke") then
		local stroke = sourceStroke:Clone()
		stroke.Parent = count
	end
	count.Parent = parent
	return count
end

-- 파티 소속이면 같은 버튼에 민트 테두리와 '내 파티 N/4'(N = 점유 자리 수), 파티장에게만 왕관을 표시합니다.
local function applyPartyHud(refs: LeftMenuUIRefs, party: any)
	local shortcut = refs.PartyButton
	local button = shortcut.Button
	local inParty = typeof(party) == "table" and typeof(party.Members) == "table"
	local partyStroke = button:FindFirstChild(PARTY_STROKE_NAME)
	if partyStroke == nil then
		local created = Instance.new("UIStroke")
		created.Name = PARTY_STROKE_NAME
		created.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		created.Color = PARTY_HUD_COLOR
		created.Thickness = 3
		created.Parent = button
		partyStroke = created
	end
	if partyStroke ~= nil and partyStroke:IsA("UIStroke") then
		partyStroke.Enabled = inParty
	end

	local crown = button:FindFirstChild(PARTY_CROWN_NAME)
	if crown == nil then
		local created = Instance.new("ImageLabel")
		created.Name = PARTY_CROWN_NAME
		created.BackgroundTransparency = 1
		created.AnchorPoint = Vector2.new(0.5, 0.5)
		created.Position = UDim2.fromScale(0.85, 0.12)
		created.Size = UDim2.fromScale(0.42, 0.42)
		created.ScaleType = Enum.ScaleType.Fit
		created.ZIndex = button.ZIndex + 5
		ItemIconUtil.apply(created, UIIconIds.Crown)
		created.Parent = button
		crown = created
	end
	local player = Players.LocalPlayer
	local isLeader = inParty and player ~= nil and party.LeaderUserId == player.UserId
	if crown ~= nil and crown:IsA("GuiObject") then
		crown.Visible = isLeader
	end

	local countLabel = partyCountLabel(shortcut.Label)
	applyShortcutLabel(shortcut.Label, fixedText(shortcut.Key, shortcut.Fallback))
	if inParty then
		local maxMembers = tonumber(party.MaxMembers) or 4
		countLabel.Text = `{#party.Members}/{maxMembers}`
		countLabel.TextSize = shortcut.Label.TextSize
		countLabel.Size = UDim2.fromOffset(shortcut.Label.Size.X.Offset, shortcut.Label.TextSize)
		countLabel.Position = UDim2.new(
			shortcut.Label.Position.X.Scale,
			shortcut.Label.Position.X.Offset,
			shortcut.Label.Position.Y.Scale,
			shortcut.Label.Position.Y.Offset + shortcut.Label.TextSize
		)
		countLabel.Visible = true
		MintTextStyle.showOnDark(countLabel)
	else
		countLabel.Visible = false
	end
	MintTextStyle.showOnDark(shortcut.Label)
end

local function bindPartyHud(refs: LeftMenuUIRefs)
	local RaidPartyUIController = require(Controllers:WaitForChild("RaidPartyUIController"))
	RaidPartyUIController.onStateChanged(function(party: any)
		partyState = party
		if uiRefs == refs then
			applyPartyHud(refs, party)
		end
	end)
end

local function onTitleActivated()
	TitlePopupController.open()
end

local function bindInteractions(refs: LeftMenuUIRefs)
	bindActivated(refs.DeckButton.Button, function()
		GuiController.showDeck()
	end)
	bindActivated(refs.SummonButton.Button, function()
		GuiController.showGacha()
	end)
	bindActivated(refs.PassButton.Button, function()
		GuiController.showSeasonPass()
	end)
	bindActivated(refs.ArenaButton.Button, onArenaActivated)
	bindActivated(refs.PartyButton.Button, onPartyActivated)
	bindActivated(refs.TitleButton.Button, onTitleActivated)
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
		bindInteractions(refs)
		local function refreshLanguage()
			local current = uiRefs
			if current == nil then
				return
			end
			applyStaticSection(current)
			applyPartyHud(current, partyState)
			local data = PlayerDataController.get()
			if data ~= nil then
				applyPlayerData(data)
			end
		end
		Localization.onChanged(refreshLanguage)
		task.spawn(function()
			-- 계정 로캘로 영어를 먼저 찍으면 AutoLocalize 가 꺼진 라벨에 영어가 남는다.
			Localization.preloadAsync()
			refreshLanguage()
			if uiRefs ~= nil then
				bindPartyHud(uiRefs)
			end
			if typeof(task) == "table" and typeof(task.delay) == "function" then
				task.delay(0.2, refreshLanguage)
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
