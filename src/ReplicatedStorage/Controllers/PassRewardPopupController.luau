--!strict
--[[
	PassRewardPopupController (Client)
	역할: 서버가 지급을 확정해 PlayerData.Pass.Notices(시즌 패스)·Shop.Notices(상점 구매)에 남긴 지급 결과를
	      '보상 획득' 창으로 보여 줍니다. 상점 기록은 상점 구매 부제를 쓰고 AckShopNotice 로 확인합니다.
	      수령 요청 응답이 아니라 저장된 기록을 기준으로 표시하므로, 응답이 유실돼도 확정된 결과만 보입니다.
	      확인·닫기는 AckPassNotice 로 기록만 지우며 다시 지급하지 않습니다.
	      카드는 같은 아이템 ID / 같은 유닛 조각끼리 합산하고, 4장씩 페이지로 나눕니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local ItemData = require(Data:WaitForChild("ItemData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UIImageUtil = require(Util:WaitForChild("UIImageUtil"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local Layout = require(Controllers:WaitForChild("SeasonPassLayout"))

type PlayerData = PlayerDataSchema.PlayerData
type SummaryCard = PassProgress.SummaryCard

-- Pass.Notices(패스 수령·정산)와 Shop.Notices(상점 구매)의 공통 표시 부분
type NoticeSource = "Pass" | "Shop"
type RewardNotice = {
	Id: string,
	Reason: string,
	Entries: { PlayerDataSchema.PassNoticeEntry },
}

type CardRefs = {
	Frame: Frame,
	IconHost: Frame,
	NewBadge: Frame,
	NameLabel: TextLabel,
	AmountLabel: TextLabel,
	TagPill: Frame,
	TagLabel: TextLabel,
}

type PopupRefs = {
	DimGui: ScreenGui,
	Gui: ScreenGui,
	SafeRoot: Frame,
	Popup: Frame,
	PopupScale: UIScale,
	Glow: ImageLabel,
	TitleLabel: TextLabel,
	SubtitleLabel: TextLabel,
	CloseButton: TextButton,
	Cards: Frame,
	CardTemplate: Frame,
	PrevButton: TextButton,
	NextButton: TextButton,
	KindsLabel: TextLabel,
	InfoLabel: TextLabel,
	ConfirmButton: TextButton,
	ConfirmLabel: TextLabel,
}

local Keys = LocalizationKeys.UI.Pass
local GachaKeys = LocalizationKeys.UI.Gacha

local SOURCE_GUI_NAME = "SeasonPassGui"
local POPUP_GUI_NAME = "SeasonPassRewardGui"
local POPUP_DIM_GUI_NAME = "SeasonPassRewardDimGui"
local DISPLAY_ORDER = 52
local REMOTE_FOLDER_NAME = "PassRemotes"
local ACK_REMOTE_NAME = "AckPassNotice"
local SHOP_REMOTE_FOLDER_NAME = "ShopRemotes"
local SHOP_ACK_REMOTE_NAME = "AckShopNotice"
local DIM_COLOR = Color3.fromRGB(10, 8, 18)
local CARD_ICON_FRAGMENT_BADGE = 26

local PassRewardPopupController = {}

local isInitialized = false
local refs: PopupRefs? = nil
local ackRemote: RemoteEvent? = nil
local shopAckRemote: RemoteEvent? = nil
local currentNotice: RewardNotice? = nil
local currentSource: NoticeSource = "Pass"
local currentCards: { SummaryCard } = {}
local currentPage = 1
local handledNoticeIds: { [string]: boolean } = {}
local showToken = 0

local function text(key: string, args: { [string]: any }?): string
	return Localization.getTextAsync(key, Players.LocalPlayer, args)
end

local setText = Layout.fitText

local function child(parent: Instance, name: string, className: string): any
	local found = parent:WaitForChild(name, 10)
	assert(found ~= nil and found:IsA(className), `[PassRewardPopupController] {parent:GetFullName()}.{name} ({className}) 를 찾지 못했습니다.`)
	return found
end

local function buildRefs(playerGui: PlayerGui): PopupRefs?
	local sourceGui = playerGui:WaitForChild(SOURCE_GUI_NAME, 30)
	if sourceGui == nil then
		warn(`[PassRewardPopupController] {SOURCE_GUI_NAME} 를 찾지 못했습니다.`)
		return nil
	end
	local templates = sourceGui:WaitForChild("Templates", 10)
	local popup = if templates ~= nil then templates:WaitForChild("RewardPopup", 10) else nil
	if popup == nil or not popup:IsA("Frame") then
		warn("[PassRewardPopupController] SeasonPassGui.Templates.RewardPopup 을 찾지 못했습니다.")
		return nil
	end

	local dimGui = Instance.new("ScreenGui")
	dimGui.Name = POPUP_DIM_GUI_NAME
	dimGui.ResetOnSpawn = false
	dimGui.IgnoreGuiInset = true
	dimGui.ScreenInsets = Enum.ScreenInsets.None
	dimGui.DisplayOrder = DISPLAY_ORDER - 1
	dimGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	dimGui.Enabled = false
	local dim = Instance.new("Frame")
	dim.Name = "Dim"
	dim.Size = UDim2.fromScale(1, 1)
	dim.BackgroundColor3 = DIM_COLOR
	dim.BackgroundTransparency = 0.3
	dim.BorderSizePixel = 0
	dim.Active = true
	dim.Parent = dimGui
	dimGui.Parent = playerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = POPUP_GUI_NAME
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.ClipToDeviceSafeArea = true
	gui.DisplayOrder = DISPLAY_ORDER
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Enabled = false
	local safeRoot = Instance.new("Frame")
	safeRoot.Name = "SafeRoot"
	safeRoot.Size = UDim2.fromScale(1, 1)
	safeRoot.BackgroundTransparency = 1
	safeRoot.Parent = gui
	popup.Parent = safeRoot
	popup.Visible = true
	gui.Parent = playerGui

	local confirmButton = child(popup, "ConfirmButton", "TextButton") :: TextButton
	return {
		DimGui = dimGui,
		Gui = gui,
		SafeRoot = safeRoot,
		Popup = popup,
		PopupScale = child(popup, "PopupScale", "UIScale"),
		Glow = child(popup, "Glow", "ImageLabel"),
		TitleLabel = child(popup, "TitleLabel", "TextLabel"),
		SubtitleLabel = child(child(popup, "SubtitlePill", "Frame"), "SubtitleLabel", "TextLabel"),
		CloseButton = child(popup, "CloseButton", "TextButton"),
		Cards = child(popup, "Cards", "Frame"),
		CardTemplate = child(popup, "CardTemplate", "Frame"),
		PrevButton = child(popup, "PrevButton", "TextButton"),
		NextButton = child(popup, "NextButton", "TextButton"),
		KindsLabel = child(popup, "KindsLabel", "TextLabel"),
		InfoLabel = child(child(popup, "InfoPill", "Frame"), "InfoLabel", "TextLabel"),
		ConfirmButton = confirmButton,
		ConfirmLabel = child(confirmButton, "Label", "TextLabel"),
	}
end

local function applyStaticVisuals(ui: PopupRefs)
	local popup = ui.Popup
	UIImageUtil.apply(child(popup, "GhostIcon", "ImageLabel"), "ornament-ghost")
	UIImageUtil.apply(ui.Glow, "summon-glow-neutral")
	ui.Glow.ImageTransparency = 0.35
	ItemIconUtil.apply(child(ui.CloseButton, "Icon", "ImageLabel"), UIIconIds.Close)
	ItemIconUtil.apply(child(ui.PrevButton, "Icon", "ImageLabel"), UIIconIds.ArrowLeft)
	ItemIconUtil.apply(child(ui.NextButton, "Icon", "ImageLabel"), UIIconIds.ArrowRight)
	ItemIconUtil.apply(child(child(popup, "InfoPill", "Frame"), "CheckIcon", "ImageLabel"), UIIconIds.Check)
end

local function applyLayout(ui: PopupRefs)
	local size = ui.SafeRoot.AbsoluteSize
	ui.PopupScale.Scale = Layout.computeScale(size.X, size.Y, Layout.POPUP_WIDTH, Layout.POPUP_HEIGHT)
end

local function reasonText(source: NoticeSource, reason: string): string
	if source == "Shop" then
		return text(LocalizationKeys.UI.Shop.ReasonPurchase)
	end
	if reason == "ClaimAll" then
		return text(Keys.ReasonAll)
	elseif reason == "ClaimStep" then
		return text(Keys.ReasonStep)
	elseif reason == "ClaimRepeat" then
		return text(Keys.RepeatReward)
	end
	return text(Keys.ReasonSettlement)
end

local function unitName(unitId: number): string
	return UnitData.getLocalizedName(unitId, Players.LocalPlayer) or tostring(unitId)
end

local function fillCard(card: CardRefs, entry: SummaryCard)
	local icon = Instance.new("ImageLabel")
	icon.Name = "Icon"
	icon.Size = UDim2.fromScale(1, 1)
	icon.BackgroundTransparency = 1
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ZIndex = 4
	icon.Parent = card.IconHost

	card.NewBadge.Visible = false
	card.TagPill.Visible = false
	setText(card.AmountLabel, `×{CurrencyUtil.format(entry.Amount)}`)

	if entry.Kind == "Item" then
		ItemIconUtil.apply(icon, entry.Id)
		setText(card.NameLabel, ItemData.getLocalizedName(entry.Id, Players.LocalPlayer) or tostring(entry.Id))
		return
	end

	if UnitIconUtil.apply(icon, entry.Id) then
		UnitIconUtil.useContentRect(icon)
	end
	icon.ScaleType = Enum.ScaleType.Crop
	local iconCorner = Instance.new("UICorner")
	iconCorner.CornerRadius = UDim.new(0, 10)
	iconCorner.Parent = icon

	if entry.Kind == "Unit" then
		setText(card.NameLabel, unitName(entry.Id))
		setText(card.TagLabel, text(GachaKeys.UnitObtained))
		card.TagPill.Visible = true
		card.NewBadge.Visible = entry.IsNew
		return
	end

	setText(card.NameLabel, text(Keys.UnitFragmentName, { unit = unitName(entry.Id) }))
	setText(card.TagLabel, text(GachaKeys.Fragment))
	card.TagPill.Visible = true
	local badge = Instance.new("ImageLabel")
	badge.Name = "FragmentBadge"
	badge.AnchorPoint = Vector2.new(1, 1)
	badge.Position = UDim2.fromScale(1, 1)
	badge.Size = UDim2.fromOffset(CARD_ICON_FRAGMENT_BADGE, CARD_ICON_FRAGMENT_BADGE)
	badge.BackgroundTransparency = 1
	badge.ScaleType = Enum.ScaleType.Fit
	badge.ZIndex = 6
	ItemIconUtil.apply(badge, UIIconIds.UnitShardBadge)
	badge.Parent = card.IconHost
end

local function createCard(ui: PopupRefs, entry: SummaryCard, order: number)
	local frame = ui.CardTemplate:Clone()
	frame.Name = `Card_{order}`
	frame.LayoutOrder = order
	frame.Visible = true
	local newBadge = child(frame, "NewBadge", "Frame") :: Frame
	local tagPill = child(frame, "TagPill", "Frame") :: Frame
	local refsForCard: CardRefs = {
		Frame = frame,
		IconHost = child(frame, "IconHost", "Frame"),
		NewBadge = newBadge,
		NameLabel = child(frame, "NameLabel", "TextLabel"),
		AmountLabel = child(frame, "AmountLabel", "TextLabel"),
		TagPill = tagPill,
		TagLabel = child(tagPill, "TagLabel", "TextLabel"),
	}
	setText(child(newBadge, "NewLabel", "TextLabel"), text(GachaKeys.NewBadge))
	fillCard(refsForCard, entry)
	frame.Parent = ui.Cards
end

local function pageCount(): number
	return math.max(1, math.ceil(#currentCards / Layout.CARDS_PER_PAGE))
end

local function renderPage(ui: PopupRefs)
	for _, existing in ui.Cards:GetChildren() do
		if existing:IsA("Frame") then
			existing:Destroy()
		end
	end
	local pages = pageCount()
	currentPage = math.clamp(currentPage, 1, pages)
	local first = (currentPage - 1) * Layout.CARDS_PER_PAGE + 1
	local last = math.min(#currentCards, first + Layout.CARDS_PER_PAGE - 1)
	for index = first, last do
		createCard(ui, currentCards[index], index)
	end

	local kinds = text(Keys.RewardKinds, { count = tostring(#currentCards) })
	setText(ui.KindsLabel, if pages > 1 then `{kinds}  {currentPage} / {pages}` else kinds)
	ui.PrevButton.Visible = pages > 1
	ui.NextButton.Visible = pages > 1
	ui.PrevButton.Active = currentPage > 1
	ui.NextButton.Active = currentPage < pages
	ui.PrevButton.AutoButtonColor = currentPage > 1
	ui.NextButton.AutoButtonColor = currentPage < pages
end

local function playOpenEffect(ui: PopupRefs)
	local targetScale = ui.PopupScale.Scale
	if SettingsController.getEffective().ReducedVFX then
		ui.Glow.Visible = false
		return
	end
	ui.Glow.Visible = true
	ui.PopupScale.Scale = targetScale * 0.92
	TweenService:Create(ui.PopupScale, TweenInfo.new(0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
		Scale = targetScale,
	}):Play()
end

local function setVisible(ui: PopupRefs, visible: boolean)
	ui.Gui.Enabled = visible
	ui.DimGui.Enabled = visible
end

local function toRewardNotice(notice: { Id: string, Reason: string, Entries: { PlayerDataSchema.PassNoticeEntry } }): RewardNotice
	return { Id = notice.Id, Reason = notice.Reason, Entries = notice.Entries }
end

local function findPendingNotice(data: PlayerData?): (RewardNotice?, NoticeSource)
	if data == nil then
		return nil, "Pass"
	end
	for _, notice in data.Pass.Notices do
		if not handledNoticeIds[notice.Id] and #notice.Entries > 0 then
			return toRewardNotice(notice), "Pass"
		end
	end
	for _, notice in data.Shop.Notices do
		if not handledNoticeIds[notice.Id] and #notice.Entries > 0 then
			return toRewardNotice(notice), "Shop"
		end
	end
	return nil, "Pass"
end

local function showNotice(ui: PopupRefs, notice: RewardNotice, source: NoticeSource)
	showToken += 1
	currentNotice = notice
	currentSource = source
	currentCards = PassProgress.summarize(notice.Entries)
	currentPage = 1
	if #currentCards == 0 then
		handledNoticeIds[notice.Id] = true
		currentNotice = nil
		return
	end

	setText(ui.TitleLabel, text(Keys.RewardTitle))
	setText(ui.SubtitleLabel, reasonText(source, notice.Reason))
	setText(ui.InfoLabel, text(GachaKeys.GrantApplied))
	setText(ui.ConfirmLabel, text(GachaKeys.Confirm))
	renderPage(ui)
	applyLayout(ui)
	setVisible(ui, true)
	playOpenEffect(ui)
	SoundManager.playSfx("Reward")
end

local function tryShowNext()
	local ui = refs
	if ui == nil or currentNotice ~= nil then
		return
	end
	local gacha = require(Controllers:WaitForChild("GachaSummonUIController"))
	if gacha.isPresentationBusy() then
		return
	end
	local notice, source = findPendingNotice(PlayerDataController.get())
	if notice ~= nil then
		showNotice(ui, notice, source)
	end
end

local function closeCurrent()
	local ui = refs
	local notice = currentNotice
	if ui == nil or notice == nil then
		return
	end
	handledNoticeIds[notice.Id] = true
	currentNotice = nil
	setVisible(ui, false)
	SoundManager.playSfx("UIClose")
	-- 확인은 기록만 지웁니다. 어느 서버 처리기도 이 신호로 지급하지 않습니다.
	local remote = if currentSource == "Shop" then shopAckRemote else ackRemote
	if remote ~= nil then
		remote:FireServer(notice.Id)
	end
	task.defer(tryShowNext)
end

local function bind(ui: PopupRefs)
	ui.ConfirmButton.Activated:Connect(closeCurrent)
	ui.CloseButton.Activated:Connect(closeCurrent)
	ui.PrevButton.Activated:Connect(function()
		if currentPage > 1 then
			currentPage -= 1
			SoundManager.playSfx("UIClick")
			renderPage(ui)
		end
	end)
	ui.NextButton.Activated:Connect(function()
		if currentPage < pageCount() then
			currentPage += 1
			SoundManager.playSfx("UIClick")
			renderPage(ui)
		end
	end)
	ui.SafeRoot:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if ui.Gui.Enabled then
			applyLayout(ui)
		end
	end)
end

function PassRewardPopupController.tryShowPending()
	tryShowNext()
end

function PassRewardPopupController.isBusy(): boolean
	if currentNotice ~= nil then
		return true
	end
	local notice = findPendingNotice(PlayerDataController.get())
	return notice ~= nil
end

function PassRewardPopupController.init()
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
		refs = ui
		applyStaticVisuals(ui)
		bind(ui)

		task.spawn(function()
			local shopFolder = ReplicatedStorage:WaitForChild(SHOP_REMOTE_FOLDER_NAME, 30)
			local shopRemote = if shopFolder ~= nil then shopFolder:WaitForChild(SHOP_ACK_REMOTE_NAME, 30) else nil
			if shopRemote ~= nil and shopRemote:IsA("RemoteEvent") then
				shopAckRemote = shopRemote
			else
				warn("[PassRewardPopupController] AckShopNotice RemoteEvent 를 찾지 못했습니다.")
			end
		end)

		local folder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 30)
		local remote = if folder ~= nil then folder:WaitForChild(ACK_REMOTE_NAME, 30) else nil
		if remote ~= nil and remote:IsA("RemoteEvent") then
			ackRemote = remote
		else
			warn("[PassRewardPopupController] AckPassNotice RemoteEvent 를 찾지 못했습니다.")
		end

		Localization.preloadAsync()
		PlayerDataController.onChanged(function()
			tryShowNext()
		end)
	end)
end

return PassRewardPopupController
