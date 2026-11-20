--!strict
--[[
	GachaSummonUIController (Client)
	역할: StarterGui.GachaSummonGui 의 문구, 보유량, 입력, 결과와 확률을 갱신합니다.
	      화면 구조는 rbxmx 가 갖고, 여기서 다시 만들지 않습니다.
	      추첨과 지급은 서버 RequestSummon 응답만 표시합니다.
	      Game Place에서 이미 지급된 유닛 보상은 같은 연출로 보여 주고, 가차권과 재지급은 하지 않습니다.
]]

local GuiService = game:GetService("GuiService")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Constants = require(Shared:WaitForChild("Constants"))
local Gacha = require(Shared:WaitForChild("Gacha"))
local GachaRevealController = require(Controllers:WaitForChild("GachaRevealController"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local GradeData = require(Data:WaitForChild("GradeData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local CombatVFXUtil = require(Util:WaitForChild("CombatVFXUtil"))
local Enums = require(Shared:WaitForChild("Enums"))
local DeckScreenState = require(Util:WaitForChild("DeckScreenState"))
local FragmentIconMask = require(Util:WaitForChild("FragmentIconMask"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local UIImageUtil = require(Util:WaitForChild("UIImageUtil"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))

type PlayerData = PlayerDataSchema.PlayerData
type ResultEntry = Gacha.GachaResultEntry

type PullRefs = {
	Button: TextButton,
	Title: TextLabel,
	Cost: TextLabel,
	EnabledColor: Color3,
	EnabledTitleColor: Color3,
	EnabledCostColor: Color3,
	CostCount: number,
}

type GachaRefs = {
	ScreenGui: ScreenGui,
	Panel: Frame,
	Content: Frame,
	Scale: UIScale,
	TitleLabel: TextLabel,
	CloseButton: TextButton,
	CloudLeft: ImageLabel,
	CloudRight: ImageLabel,
	GhostOrnament: ImageLabel,
	BannerTitle: TextLabel,
	TicketIcon: ImageLabel,
	TicketCount: TextLabel,
	BodyScroll: ScrollingFrame,
	Body: Frame,
	BodyLayout: UIListLayout,
	RightColumn: Frame,
	HeroFrame: Frame,
	HeroImage: ImageLabel,
	InfoPanel: ScrollingFrame,
	GuideTitle: TextLabel,
	GuideOr: TextLabel,
	ExampleRow: Frame,
	ExampleUnit: ImageLabel,
	ExampleFragment: Frame,
	OrMark: TextLabel,
	FragmentPortrait: ImageLabel,
	FragmentBadge: ImageLabel,
	FragmentNote: TextLabel,
	OddsButton: TextButton,
	OddsLabel: TextLabel,
	PullRow: Frame,
	PullOnce: PullRefs,
	PullTen: PullRefs,
	FooterNote: TextLabel,
	StatusLabel: TextLabel,
	RevealPanel: Frame,
	ResultPanel: Frame,
	ResultTitle: TextLabel,
	ResultSubtitle: TextLabel,
	ResultClose: TextButton,
	ResultGhost: ImageLabel,
	ResultScroll: ScrollingFrame,
	ResultList: Frame,
	ResultGrid: UIGridLayout,
	ResultNote: TextLabel,
	ResultStatus: TextLabel,
	ResultAgain: TextButton,
	AgainTitle: TextLabel,
	AgainCost: TextLabel,
	AgainIcon: ImageLabel,
	ResultConfirm: TextButton,
	OddsPanel: Frame,
	OddsTitle: TextLabel,
	OddsNotes: Frame,
	OddsNotesLayout: UIListLayout,
	OddsNote: TextLabel,
	OddsEqual: TextLabel,
	OddsOwnership: TextLabel,
	OddsOwnedOnly: TextLabel,
	OddsRounding: TextLabel,
	OddsStatus: TextLabel,
	OddsScroll: ScrollingFrame,
	OddsList: Frame,
	OddsListLayout: UIListLayout,
	OddsClose: TextButton,
	ResultTemplate: Frame,
	OddsGradeTemplate: Frame,
	OddsUnitTemplate: Frame,
}

local Keys = LocalizationKeys.UI.Gacha
local TICKET_ID = Constants.ItemId.NormalSummonTicket
local FRAGMENT_BADGE_ID = 10041
local MINT = Color3.fromRGB(98, 234, 212)
local CARD_DARK = Color3.fromRGB(33, 28, 48)
local REMOTE_FOLDER_NAME = "GachaRemotes"
local REQUEST_REMOTE_NAME = "RequestSummon"
local GachaSummonUIController = {}

local isInitialized = false
local isBusy = false
local isRevealing = false
local statusOverride: string? = nil
local pendingResults: { ResultEntry }? = nil
local pendingPullCount = 1
local resultRewardsSynced = false
-- Game Place에서 지급이 끝난 유닛 보상. nil이면 일반 가차입니다.
local rewardBatchIds: { string }? = nil
local rewardOpenedFromOtherScreen = false
local rewardDismissed = false
local ackedRewardIds: { [string]: boolean } = {}
local rewardRetryToken = 0
local revealGeneration = 0
local uiRefs: GachaRefs? = nil
local layoutGeneration = 0
local safeProbeHooked = false
local cloudsReady = false
local ghostReady = false
local warnedKeys: { [string]: boolean } = {}

local refresh: (refs: GachaRefs) -> ()
local layout: (refs: GachaRefs) -> ()

local function warnOnce(key: string, message: string)
	if warnedKeys[key] then
		return
	end

	warnedKeys[key] = true
	warn(message)
end

local function text(key: string, args: { [string]: string }?): string
	return Localization.getTextAsync(key, nil, args)
end

local function ticketText(count: number): string
	local key = if count == 1 then Keys.TicketAmountOne else Keys.TicketAmount
	return text(key, { count = tostring(count) })
end

local function formatPercent(chance: number): string
	return string.format("%.2f%%", chance * 100)
end

local function findRemote(): RemoteFunction?
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil then
		return nil
	end

	local remote = folder:FindFirstChild(REQUEST_REMOTE_NAME)
	if remote ~= nil and remote:IsA("RemoteFunction") then
		return remote
	end

	return nil
end

local function requireChild(parent: Instance, name: string, className: string): Instance?
	local child = parent:WaitForChild(name, 5)
	if child == nil or not child:IsA(className) then
		warn(`[GachaSummonUIController] {parent.Name}.{name} {className} 을 찾지 못했습니다.`)
		return nil
	end

	return child
end

local function readPull(button: TextButton, titleName: string, costName: string, costCount: number): PullRefs?
	local title = button:FindFirstChild(titleName, true)
	local cost = button:FindFirstChild(costName, true)
	if title == nil or not title:IsA("TextLabel") or cost == nil or not cost:IsA("TextLabel") then
		warn(`[GachaSummonUIController] {button.Name} 문구를 찾지 못했습니다.`)
		return nil
	end

	return {
		Button = button,
		Title = title,
		Cost = cost,
		EnabledColor = button.BackgroundColor3,
		EnabledTitleColor = title.TextColor3,
		EnabledCostColor = cost.TextColor3,
		CostCount = costCount,
	}
end

local function readRefs(screenGui: ScreenGui): GachaRefs?
	local panel = requireChild(screenGui, "MainPanel", "Frame")
	local content = if panel ~= nil then requireChild(panel, "Content", "Frame") else nil
	local header = if content ~= nil then requireChild(content, "Header", "Frame") else nil
	local banner = if content ~= nil then requireChild(content, "Banner", "Frame") else nil
	local bodyScroll = if content ~= nil then requireChild(content, "BodyScroll", "ScrollingFrame") else nil
	local body = if bodyScroll ~= nil then requireChild(bodyScroll, "Body", "Frame") else nil
	local hero = if body ~= nil then requireChild(body, "HeroFrame", "Frame") else nil
	local rightColumn = if body ~= nil then requireChild(body, "RightColumn", "Frame") else nil
	local info = if rightColumn ~= nil then requireChild(rightColumn, "InfoPanel", "ScrollingFrame") else nil
	local example = if info ~= nil then requireChild(info, "ExampleRow", "Frame") else nil
	local fragment = if example ~= nil then requireChild(example, "ExampleFragment", "Frame") else nil
	local pullRow = if rightColumn ~= nil then requireChild(rightColumn, "PullRow", "Frame") else nil
	local resultPanel = if panel ~= nil then requireChild(panel, "ResultPanel", "Frame") else nil
	local revealPanel = if panel ~= nil then requireChild(panel, "RevealPanel", "Frame") else nil
	local resultScroll = if resultPanel ~= nil then requireChild(resultPanel, "ResultScroll", "ScrollingFrame") else nil
	local oddsPanel = if panel ~= nil then requireChild(panel, "OddsPanel", "Frame") else nil
	local oddsScroll = if oddsPanel ~= nil then requireChild(oddsPanel, "OddsScroll", "ScrollingFrame") else nil
	local templates = requireChild(screenGui, "Templates", "Folder")
	if panel == nil or content == nil or header == nil or banner == nil or bodyScroll == nil or body == nil then
		return nil
	end
	if hero == nil or rightColumn == nil or info == nil or example == nil or fragment == nil or pullRow == nil then
		return nil
	end
	if resultPanel == nil or revealPanel == nil or resultScroll == nil or oddsPanel == nil or oddsScroll == nil or templates == nil then
		return nil
	end

	local scale = requireChild(panel, "ResultScale", "UIScale")
	local titleLabel = requireChild(header, "TitleLabel", "TextLabel")
	local closeButton = requireChild(header, "CloseButton", "TextButton")
	local cloudLeft = requireChild(header, "CloudLeft", "ImageLabel")
	local cloudRight = requireChild(header, "CloudRight", "ImageLabel")
	local ghost = requireChild(header, "GhostOrnament", "ImageLabel")
	local bannerTitle = requireChild(banner, "BannerTitle", "TextLabel")
	local ticketIcon = requireChild(banner, "TicketIcon", "ImageLabel")
	local ticketCount = requireChild(banner, "TicketCount", "TextLabel")
	local bodyLayout = requireChild(body, "BodyLayout", "UIListLayout")
	local heroImage = requireChild(hero, "HeroImage", "ImageLabel")
	local guideTitle = requireChild(info, "GuideTitle", "TextLabel")
	local guideOr = requireChild(info, "GuideOr", "TextLabel")
	local exampleUnit = requireChild(example, "ExampleUnit", "ImageLabel")
	local orMark = requireChild(example, "OrMark", "TextLabel")
	local fragmentPortrait = requireChild(fragment, "FragmentPortrait", "ImageLabel")
	local fragmentBadge = requireChild(fragment, "FragmentBadge", "ImageLabel")
	local fragmentNote = requireChild(info, "FragmentNote", "TextLabel")
	local oddsButton = requireChild(info, "OddsButton", "TextButton")
	local oddsLabel = if oddsButton ~= nil then requireChild(oddsButton, "OddsLabel", "TextLabel") else nil
	local pullOnceButton = requireChild(pullRow, "PullOnce", "TextButton")
	local pullTenButton = requireChild(pullRow, "PullTen", "TextButton")
	local footer = requireChild(content, "FooterNote", "TextLabel")
	local status = requireChild(content, "StatusLabel", "TextLabel")
	local resultHeader = if resultPanel ~= nil then requireChild(resultPanel, "ResultHeader", "Frame") else nil
	local resultTitle = if resultHeader ~= nil then requireChild(resultHeader, "ResultTitle", "TextLabel") else nil
	local resultSubtitle = if resultPanel ~= nil then requireChild(resultPanel, "ResultSubtitle", "TextLabel") else nil
	local resultClose = if resultHeader ~= nil then requireChild(resultHeader, "ResultClose", "TextButton") else nil
	local resultGhost = if resultHeader ~= nil then requireChild(resultHeader, "ResultGhost", "ImageLabel") else nil
	local resultList = requireChild(resultScroll, "ResultList", "Frame")
	local resultGrid = if resultList ~= nil then requireChild(resultList, "ResultGrid", "UIGridLayout") else nil
	local resultFooter = if resultPanel ~= nil then requireChild(resultPanel, "ResultFooter", "Frame") else nil
	local resultNote = if resultFooter ~= nil then requireChild(resultFooter, "ResultNote", "TextLabel") else nil
	local resultStatus = if resultFooter ~= nil then requireChild(resultFooter, "ResultStatus", "TextLabel") else nil
	local resultActions = if resultFooter ~= nil then requireChild(resultFooter, "ResultActions", "Frame") else nil
	local resultAgain = if resultActions ~= nil then requireChild(resultActions, "ResultAgain", "TextButton") else nil
	local againTitle = if resultAgain ~= nil then resultAgain:FindFirstChild("AgainTitle", true) else nil
	local againCost = if resultAgain ~= nil then resultAgain:FindFirstChild("AgainCost", true) else nil
	local againIcon = if resultAgain ~= nil then resultAgain:FindFirstChild("AgainIcon", true) else nil
	local resultConfirm = if resultActions ~= nil then requireChild(resultActions, "ResultConfirm", "TextButton") else nil
	if againTitle ~= nil and not againTitle:IsA("TextLabel") then
		againTitle = nil
	end
	if againCost ~= nil and not againCost:IsA("TextLabel") then
		againCost = nil
	end
	if againIcon ~= nil and not againIcon:IsA("ImageLabel") then
		againIcon = nil
	end
	local oddsHeader = if oddsPanel ~= nil then requireChild(oddsPanel, "OddsHeader", "Frame") else nil
	local oddsNotes = if oddsPanel ~= nil then requireChild(oddsPanel, "OddsNotes", "Frame") else nil
	local oddsTitle = if oddsHeader ~= nil then requireChild(oddsHeader, "OddsTitle", "TextLabel") else nil
	local oddsNotesLayout = if oddsNotes ~= nil then requireChild(oddsNotes, "OddsNotesLayout", "UIListLayout") else nil
	local oddsNote = if oddsNotes ~= nil then requireChild(oddsNotes, "OddsNote", "TextLabel") else nil
	local oddsDetails = if oddsScroll ~= nil then oddsScroll:FindFirstChild("OddsDetails", true) else nil
	local oddsEqual = if oddsDetails ~= nil then requireChild(oddsDetails, "OddsEqual", "TextLabel") else nil
	local oddsOwnership = if oddsDetails ~= nil then requireChild(oddsDetails, "OddsOwnership", "TextLabel") else nil
	local oddsOwnedOnly = if oddsDetails ~= nil then requireChild(oddsDetails, "OddsOwnedOnly", "TextLabel") else nil
	local oddsRounding = if oddsDetails ~= nil then requireChild(oddsDetails, "OddsRounding", "TextLabel") else nil
	local oddsStatus = if oddsPanel ~= nil then requireChild(oddsPanel, "OddsStatus", "TextLabel") else nil
	local oddsList = requireChild(oddsScroll, "OddsList", "Frame")
	local oddsListLayout = if oddsList ~= nil then requireChild(oddsList, "OddsListLayout", "UIListLayout") else nil
	local oddsClose = if oddsHeader ~= nil then requireChild(oddsHeader, "OddsClose", "TextButton") else nil
	local resultTemplate = requireChild(templates, "ResultRowTemplate", "Frame")
	local oddsGradeTemplate = requireChild(templates, "OddsGradeTemplate", "Frame")
	local oddsUnitTemplate = requireChild(templates, "OddsUnitTemplate", "Frame")
	if scale == nil or titleLabel == nil or closeButton == nil or cloudLeft == nil or cloudRight == nil or ghost == nil then
		return nil
	end
	if bannerTitle == nil or ticketIcon == nil or ticketCount == nil or bodyLayout == nil or heroImage == nil then
		return nil
	end
	if guideTitle == nil or guideOr == nil or exampleUnit == nil or orMark == nil or fragmentPortrait == nil then
		return nil
	end
	if fragmentBadge == nil or fragmentNote == nil or oddsButton == nil or oddsLabel == nil then
		return nil
	end
	if pullOnceButton == nil or pullTenButton == nil or footer == nil or status == nil then
		return nil
	end
	if resultTitle == nil or resultSubtitle == nil or resultClose == nil or resultGhost == nil or resultList == nil then
		return nil
	end
	if resultGrid == nil or resultNote == nil or resultStatus == nil or resultAgain == nil or againTitle == nil then
		return nil
	end
	if againCost == nil or againIcon == nil or resultConfirm == nil or oddsTitle == nil or oddsNotes == nil then
		return nil
	end
	if oddsNotesLayout == nil or oddsNote == nil or oddsEqual == nil or oddsOwnership == nil or oddsOwnedOnly == nil then
		return nil
	end
	if oddsRounding == nil or oddsStatus == nil or oddsList == nil or oddsListLayout == nil or oddsClose == nil then
		return nil
	end
	if resultTemplate == nil or oddsGradeTemplate == nil or oddsUnitTemplate == nil then
		return nil
	end

	local pullOnce = readPull(pullOnceButton :: TextButton, "OnceTitle", "OnceCost", 1)
	local pullTen = readPull(pullTenButton :: TextButton, "TenTitle", "TenCost", 10)
	if pullOnce == nil or pullTen == nil then
		return nil
	end

	return {
		ScreenGui = screenGui,
		Panel = panel :: Frame,
		Content = content :: Frame,
		Scale = scale :: UIScale,
		TitleLabel = titleLabel :: TextLabel,
		CloseButton = closeButton :: TextButton,
		CloudLeft = cloudLeft :: ImageLabel,
		CloudRight = cloudRight :: ImageLabel,
		GhostOrnament = ghost :: ImageLabel,
		BannerTitle = bannerTitle :: TextLabel,
		TicketIcon = ticketIcon :: ImageLabel,
		TicketCount = ticketCount :: TextLabel,
		BodyScroll = bodyScroll :: ScrollingFrame,
		Body = body :: Frame,
		BodyLayout = bodyLayout :: UIListLayout,
		RightColumn = rightColumn :: Frame,
		HeroFrame = hero :: Frame,
		HeroImage = heroImage :: ImageLabel,
		InfoPanel = info :: ScrollingFrame,
		GuideTitle = guideTitle :: TextLabel,
		GuideOr = guideOr :: TextLabel,
		ExampleRow = example :: Frame,
		ExampleUnit = exampleUnit :: ImageLabel,
		ExampleFragment = fragment :: Frame,
		OrMark = orMark :: TextLabel,
		FragmentPortrait = fragmentPortrait :: ImageLabel,
		FragmentBadge = fragmentBadge :: ImageLabel,
		FragmentNote = fragmentNote :: TextLabel,
		OddsButton = oddsButton :: TextButton,
		OddsLabel = oddsLabel :: TextLabel,
		PullRow = pullRow :: Frame,
		PullOnce = pullOnce,
		PullTen = pullTen,
		FooterNote = footer :: TextLabel,
		StatusLabel = status :: TextLabel,
		RevealPanel = revealPanel :: Frame,
		ResultPanel = resultPanel :: Frame,
		ResultTitle = resultTitle :: TextLabel,
		ResultSubtitle = resultSubtitle :: TextLabel,
		ResultClose = resultClose :: TextButton,
		ResultGhost = resultGhost :: ImageLabel,
		ResultScroll = resultScroll :: ScrollingFrame,
		ResultList = resultList :: Frame,
		ResultGrid = resultGrid :: UIGridLayout,
		ResultNote = resultNote :: TextLabel,
		ResultStatus = resultStatus :: TextLabel,
		ResultAgain = resultAgain :: TextButton,
		AgainTitle = againTitle :: TextLabel,
		AgainCost = againCost :: TextLabel,
		AgainIcon = againIcon :: ImageLabel,
		ResultConfirm = resultConfirm :: TextButton,
		OddsPanel = oddsPanel :: Frame,
		OddsTitle = oddsTitle :: TextLabel,
		OddsNotes = oddsNotes :: Frame,
		OddsNotesLayout = oddsNotesLayout :: UIListLayout,
		OddsNote = oddsNote :: TextLabel,
		OddsEqual = oddsEqual :: TextLabel,
		OddsOwnership = oddsOwnership :: TextLabel,
		OddsOwnedOnly = oddsOwnedOnly :: TextLabel,
		OddsRounding = oddsRounding :: TextLabel,
		OddsStatus = oddsStatus :: TextLabel,
		OddsScroll = oddsScroll :: ScrollingFrame,
		OddsList = oddsList :: Frame,
		OddsListLayout = oddsListLayout :: UIListLayout,
		OddsClose = oddsClose :: TextButton,
		ResultTemplate = resultTemplate :: Frame,
		OddsGradeTemplate = oddsGradeTemplate :: Frame,
		OddsUnitTemplate = oddsUnitTemplate :: Frame,
	}
end

local HERO_ASPECT = 1016 / 677
local HERO_RECT_INSET = 2

local function fitHeroImage(image: ImageLabel)
	image.AnchorPoint = Vector2.new(0.5, 0.5)
	image.Position = UDim2.fromScale(0.5, 0.5)
	image.Size = UDim2.fromScale(1, 1)
	image.BackgroundTransparency = 1
	image.ScaleType = Enum.ScaleType.Crop
end

local function applyHeroImage(image: ImageLabel)
	local applied = UIImageUtil.apply(image, "summon-portal-hero")
	fitHeroImage(image)
	if not applied then
		warnOnce("hero", "[GachaSummonUIController] summon-portal-hero 이미지를 적용하지 못했습니다.")
		return
	end

	local info = UIImageUtil.get("summon-portal-hero")
	if info ~= nil and info.ImageRectSize.X > HERO_RECT_INSET * 2 and info.ImageRectSize.Y > HERO_RECT_INSET * 2 then
		image.ImageRectOffset = info.ImageRectOffset + Vector2.new(HERO_RECT_INSET, HERO_RECT_INSET)
		image.ImageRectSize = info.ImageRectSize - Vector2.new(HERO_RECT_INSET * 2, HERO_RECT_INSET * 2)
		image.ScaleType = Enum.ScaleType.Crop
	end
end

local function applyStaticImages(refs: GachaRefs)
	applyHeroImage(refs.HeroImage)

	cloudsReady = UIImageUtil.apply(refs.CloudLeft, "ornament-cloud")
	if cloudsReady then
		UIImageUtil.apply(refs.CloudRight, "ornament-cloud")
	else
		warnOnce("cloud", "[GachaSummonUIController] ornament-cloud 이미지를 적용하지 못했습니다.")
	end
	refs.CloudLeft.Visible = cloudsReady
	refs.CloudRight.Visible = cloudsReady

	ghostReady = UIImageUtil.apply(refs.GhostOrnament, "ornament-ghost")
	if ghostReady then
		UIImageUtil.apply(refs.ResultGhost, "ornament-ghost")
	else
		warnOnce("ghost", "[GachaSummonUIController] ornament-ghost 이미지를 적용하지 못했습니다.")
	end
	refs.GhostOrnament.Visible = ghostReady
	refs.ResultGhost.Visible = ghostReady

	if not ItemIconUtil.apply(refs.TicketIcon, TICKET_ID) then
		warnOnce("ticket", "[GachaSummonUIController] 일반 소환권 아이콘(Id=18)을 적용하지 못했습니다.")
	end

	local onceIcon = refs.PullOnce.Button:FindFirstChild("OnceIcon", true)
	local tenIcon = refs.PullTen.Button:FindFirstChild("TenIcon", true)
	if onceIcon ~= nil and onceIcon:IsA("ImageLabel") then
		ItemIconUtil.apply(onceIcon, TICKET_ID)
	end
	if tenIcon ~= nil and tenIcon:IsA("ImageLabel") then
		ItemIconUtil.apply(tenIcon, TICKET_ID)
	end
	if not ItemIconUtil.apply(refs.AgainIcon, TICKET_ID) then
		warnOnce("again-ticket", "[GachaSummonUIController] 다시 뽑기 소환권 아이콘을 적용하지 못했습니다.")
	end

	if not ItemIconUtil.apply(refs.FragmentBadge, FRAGMENT_BADGE_ID) then
		warnOnce("badge", "[GachaSummonUIController] 유닛 조각 배지(Id=10041)를 적용하지 못했습니다.")
	end
	refs.FragmentBadge.ScaleType = Enum.ScaleType.Fit

	local closeIcon = refs.CloseButton:FindFirstChild("Icon")
	local oddsIcon = refs.OddsButton:FindFirstChild("OddsIcon")
	local oddsArrow = refs.OddsButton:FindFirstChild("OddsArrow")
	local oddsCloseIcon = refs.OddsClose:FindFirstChild("Icon")
	local resultCloseIcon = refs.ResultClose:FindFirstChild("Icon")
	if closeIcon ~= nil and closeIcon:IsA("ImageLabel") then
		ItemIconUtil.apply(closeIcon, UIIconIds.Close)
	end
	if oddsCloseIcon ~= nil and oddsCloseIcon:IsA("ImageLabel") then
		ItemIconUtil.apply(oddsCloseIcon, UIIconIds.Close)
	end
	if resultCloseIcon ~= nil and resultCloseIcon:IsA("ImageLabel") then
		ItemIconUtil.apply(resultCloseIcon, UIIconIds.Close)
	end
	if oddsIcon ~= nil and oddsIcon:IsA("ImageLabel") then
		ItemIconUtil.apply(oddsIcon, UIIconIds.Info)
	end
	if oddsArrow ~= nil and oddsArrow:IsA("ImageLabel") then
		ItemIconUtil.apply(oddsArrow, UIIconIds.ArrowRight)
	end
end

local function applyStaticText(refs: GachaRefs)
	refs.TitleLabel.Text = text(Keys.Title)
	refs.BannerTitle.Text = text(Keys.Normal)
	refs.GuideTitle.Text = text(Keys.GuideTitle)
	refs.GuideOr.Text = text(Keys.GuideOr)
	refs.OrMark.Text = text(Keys.Or)
	refs.FragmentNote.Text = text(Keys.FragmentNote)
	refs.OddsLabel.Text = text(Keys.Odds)
	refs.FooterNote.Text = text(Keys.UsesNormalTicket)
	refs.ResultTitle.Text = text(Keys.ResultTitle)
	refs.ResultNote.Text = text(Keys.GrantApplied)
	refs.ResultConfirm.Text = text(Keys.Confirm)
	GachaRevealController.applyText(refs.RevealPanel)
	refs.OddsTitle.Text = text(Keys.OddsTitle)
	refs.OddsTitle.TextXAlignment = Enum.TextXAlignment.Center
	refs.OddsNote.Text = text(Keys.OddsNote)
	refs.OddsEqual.Text = text(Keys.EqualUnits)
	refs.OddsOwnership.Text = text(Keys.OddsOwnership)
	refs.OddsOwnedOnly.Text = text(Keys.OddsOwnedOnly)
	refs.OddsRounding.Text = text(Keys.OddsRounding)
	refs.PullOnce.Title.Text = text(Keys.PullOnce)
	refs.PullTen.Title.Text = text(Keys.PullTen)
	refs.PullOnce.Cost.Text = ticketText(1)
	refs.PullTen.Cost.Text = ticketText(10)
end

local function applyUnitPortrait(image: ImageLabel, unitId: number)
	if not UnitIconUtil.apply(image, unitId) then
		warnOnce(`unit-{unitId}`, `[GachaSummonUIController] 유닛 {unitId} 초상화를 적용하지 못했습니다.`)
		return
	end

	UnitIconUtil.useContentRect(image)
	image.ScaleType = Enum.ScaleType.Crop
end

local function fragmentCover(icon: ImageLabel): Color3
	local cover = Color3.fromRGB(48, 38, 63)
	local portrait = icon.Parent
	if portrait ~= nil and portrait:IsA("GuiObject") then
		cover = portrait.BackgroundColor3
	end
	return cover
end

local function fragmentOutlineColor(unitId: number): Color3
	local unit = UnitData.getUnit(unitId)
	local grade = if unit ~= nil then GradeData.getGrade(unit.Grade) else nil
	if grade ~= nil then
		return grade.Color
	end
	return Color3.fromRGB(114, 168, 222)
end

local function applyFragmentOutline(icon: ImageLabel, unitId: number): boolean
	return FragmentIconMask.apply(icon, fragmentCover(icon), fragmentOutlineColor(unitId))
end

local function applyExample(refs: GachaRefs, data: PlayerData?)
	if data == nil then
		refs.ExampleRow.Visible = false
		return
	end

	local unitIds = Gacha.getEligibleUnitIds(data, TICKET_ID)
	local unitId = unitIds[1]
	if unitId == nil then
		refs.ExampleRow.Visible = false
		return
	end

	refs.ExampleRow.Visible = true
	applyUnitPortrait(refs.ExampleUnit, unitId)
	applyUnitPortrait(refs.FragmentPortrait, unitId)
end

local function mutedColor(color: Color3): Color3
	local hue, saturation, value = color:ToHSV()
	return Color3.fromHSV(hue, saturation * 0.22, value * 0.34)
end

local function setPullEnabled(pull: PullRefs, enabled: boolean)
	pull.Button.Active = enabled
	pull.Button.Selectable = enabled
	pull.Button.Interactable = enabled
	pull.Button.AutoButtonColor = enabled
	pull.Button.BackgroundColor3 = if enabled then pull.EnabledColor else mutedColor(pull.EnabledColor)
	local readable = Color3.fromRGB(245, 247, 251)
	local onMint = enabled and pull.Button.Name == "PullTen"
	if onMint then
		MintTextStyle.apply(pull.Title)
		MintTextStyle.apply(pull.Cost)
	else
		pull.Title.TextColor3 = if enabled then pull.EnabledTitleColor else readable
		pull.Cost.TextColor3 = if enabled then pull.EnabledCostColor else readable
		pull.Title.TextTransparency = 0
		pull.Cost.TextTransparency = 0
		MintTextStyle.showOnDark(pull.Title)
		MintTextStyle.showOnDark(pull.Cost)
	end
	local iconName = if pull.CostCount == 1 then "OnceIcon" else "TenIcon"
	local icon = pull.Button:FindFirstChild(iconName, true)
	if icon ~= nil and icon:IsA("ImageLabel") then
		icon.ImageTransparency = if enabled then 0 else 0.15
	end
	local stroke = pull.Button:FindFirstChildOfClass("UIStroke")
	if stroke ~= nil then
		stroke.Transparency = if enabled then 0.35 else 0.75
		stroke.Color = if enabled then pull.EnabledColor else mutedColor(pull.EnabledColor)
	end
end

local function clearGenerated(list: Frame)
	for _, child in list:GetChildren() do
		if child:IsA("Frame") and (child.Name == "ResultRow" or child.Name == "OddsGrade") then
			child:Destroy()
		end
	end
end

local function displayUnitName(unitId: number): string
	local unit = UnitData.getUnit(unitId)
	if unit == nil then
		return text(Keys.UnnamedUnit, { id = tostring(unitId) })
	end

	local resolved = UnitData.getLocalizedName(unitId)
	if resolved == nil or resolved == "" or resolved == unit.NameKey then
		warnOnce(
			`unit-name-{unitId}`,
			`[GachaSummonUIController] {unit.NameKey} 번역이 없어 유닛 {unitId} 이름을 대체 표시합니다.`
		)
		return text(Keys.UnnamedUnit, { id = tostring(unitId) })
	end

	return resolved
end

local function finalOwnedCounts(results: { ResultEntry }): { [number]: number }
	local owned: { [number]: number } = {}
	for _, entry in results do
		owned[entry.UnitId] = entry.RemainingFragments
	end
	return owned
end

local function setCardShown(card: Frame, shown: boolean)
	local transparency = if shown then 0 else 1
	card.BackgroundTransparency = if shown then 0 else 1
	for _, child in card:GetDescendants() do
		if child:IsA("TextLabel") then
			child.TextTransparency = transparency
		elseif child:IsA("ImageLabel") then
			child.ImageTransparency = transparency
		end
	end
	local glow = card:FindFirstChild("Glow")
	if glow ~= nil and glow:IsA("Frame") and glow.Visible then
		glow.BackgroundTransparency = if shown then 0.82 else 1
	end
	local ownedCount = card:FindFirstChild("OwnedCount")
	if ownedCount ~= nil and ownedCount:IsA("Frame") then
		ownedCount.BackgroundTransparency = if shown then 0 else 1
	end
	local levelBadge = card:FindFirstChild("LevelUpBadge")
	if levelBadge ~= nil and levelBadge:IsA("Frame") then
		local ready = levelBadge:GetAttribute("LevelUpVisible") == true
		levelBadge.Visible = ready
		levelBadge.BackgroundTransparency = if shown and ready then 0 else 1
	end
end

local function revealCards(cards: { Frame })
	revealGeneration += 1
	local generation = revealGeneration
	local allowPulse = CombatVFXUtil.burstCount(1) > 0 and CombatVFXUtil.getQuality() ~= Enums.VFXQualities.Low
	for index, card in cards do
		setCardShown(card, false)
		local delay = (index - 1) * 0.045
		task.delay(delay, function()
			if generation ~= revealGeneration or card.Parent == nil then
				return
			end
			setCardShown(card, true)
			local stroke = card:FindFirstChild("CardStroke")
			local glow = card:FindFirstChild("Glow")
			if allowPulse and glow ~= nil and glow:IsA("Frame") and glow.Visible and stroke ~= nil and stroke:IsA("UIStroke") then
				local tween = TweenService:Create(glow, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 1, true), {
					BackgroundTransparency = 0.55,
				})
				tween:Play()
			end
		end)
	end
end

local function skipReveal(cards: { Frame })
	revealGeneration += 1
	for _, card in cards do
		setCardShown(card, true)
	end
end

local function resultCards(list: Frame): { Frame }
	local cards: { Frame } = {}
	for _, child in list:GetChildren() do
		if child:IsA("Frame") and child.Name == "ResultRow" then
			table.insert(cards, child)
		end
	end
	table.sort(cards, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	return cards
end

local function summonRewardsApplied(data: PlayerDataSchema.PlayerData, results: { ResultEntry }): boolean
	for unitId, fragments in finalOwnedCounts(results) do
		local record = data.Units[PlayerDataSchema.unitKey(unitId)]
		if record == nil or record.RemainingFragments < fragments then
			return false
		end
	end
	return true
end

local function resultUpgradeView(data: PlayerDataSchema.PlayerData, unitId: number, finalFragments: number): DeckScreenState.UpgradeView
	if resultRewardsSynced then
		return DeckScreenState.getUpgradeView(data, unitId)
	end
	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	if record ~= nil and record.RemainingFragments >= finalFragments then
		return DeckScreenState.getUpgradeView(data, unitId)
	end
	return DeckScreenState.previewOwnedFragments(data, unitId, finalFragments)
end

local function ensureLevelUpBadge(card: Frame): Frame
	local existing = card:FindFirstChild("LevelUpBadge")
	if existing ~= nil and existing:IsA("Frame") then
		return existing
	end

	local badge = Instance.new("Frame")
	badge.Name = "LevelUpBadge"
	badge.Active = false
	badge.BackgroundColor3 = ColorConstants.Hud.Ready
	badge.BorderSizePixel = 0
	badge.Visible = false
	badge.ZIndex = 5
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = badge
	local label = TextLabelUtil.create()
	label.Name = "Label"
	label.Active = false
	label.AutoLocalize = false
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBold
	label.Text = `↑ {text(LocalizationKeys.UI.Deck.LevelUp)}`
	label.TextColor3 = MintTextStyle.Ink
	label.TextStrokeTransparency = 1
	label.TextScaled = true
	label.TextWrapped = false
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.ZIndex = 6
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = 13
	limit.MinTextSize = 8
	limit.Parent = label
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 3)
	padding.PaddingRight = UDim.new(0, 3)
	padding.Parent = label
	label.Parent = badge
	badge.Parent = card
	return badge
end

local function applyLevelUpBadge(card: Frame, data: PlayerDataSchema.PlayerData?, finals: { [number]: number }, badgeH: number)
	local badge = ensureLevelUpBadge(card)
	local unitId = card:GetAttribute("ResultUnitId")
	local ready = false
	if data ~= nil and typeof(unitId) == "number" then
		local finalFragments = finals[unitId]
		if typeof(finalFragments) == "number" then
			ready = resultUpgradeView(data, unitId, finalFragments).Status == "CanLevelUp"
		end
	end
	local cardShown = card.BackgroundTransparency < 0.5
	badge:SetAttribute("LevelUpVisible", ready)
	badge.Visible = ready
	badge.BackgroundTransparency = if ready and cardShown then 0 else 1
	badge.AnchorPoint = Vector2.new(0.5, 1)
	badge.Position = UDim2.new(0.5, 0, 1, -3)
	badge.Size = UDim2.new(1, -8, 0, badgeH)
end

local function syncResultLevelBadges(refs: GachaRefs)
	local data = PlayerDataController.get()
	local results = pendingResults
	if data ~= nil and results ~= nil and summonRewardsApplied(data, results) then
		resultRewardsSynced = true
	end
	local finals = if results ~= nil then finalOwnedCounts(results) else {}
	for _, card in resultCards(refs.ResultList) do
		local badge = card:FindFirstChild("LevelUpBadge")
		local badgeH = 16
		if badge ~= nil and badge:IsA("GuiObject") and badge.Size.Y.Offset >= 12 then
			badgeH = badge.Size.Y.Offset
		end
		applyLevelUpBadge(card, data, finals, badgeH)
	end
end

local function ensureOwnedCount(card: Frame): Frame
	local existing = card:FindFirstChild("OwnedCount")
	if existing ~= nil and existing:IsA("Frame") then
		return existing
	end

	local frame = Instance.new("Frame")
	frame.Name = "OwnedCount"
	frame.Active = false
	frame.BackgroundColor3 = Color3.fromRGB(16, 12, 26)
	frame.BorderSizePixel = 0
	frame.ZIndex = 4
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = frame
	local icon = Instance.new("ImageLabel")
	icon.Name = "Icon"
	icon.Active = false
	icon.BackgroundTransparency = 1
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Position = UDim2.fromScale(0.5, 0.5)
	icon.Size = UDim2.fromScale(0.82, 0.82)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ZIndex = 5
	icon.Parent = frame
	ItemIconUtil.apply(icon, FRAGMENT_BADGE_ID)
	icon.ScaleType = Enum.ScaleType.Fit
	local count = TextLabelUtil.create()
	count.Name = "Count"
	count.Active = false
	count.AutoLocalize = false
	count.BackgroundTransparency = 1
	count.Size = UDim2.fromScale(1, 1)
	count.Font = Enum.Font.GothamBold
	count.TextColor3 = Color3.fromRGB(245, 247, 251)
	count.TextStrokeColor3 = Color3.fromRGB(12, 8, 20)
	count.TextStrokeTransparency = 0.25
	count.TextXAlignment = Enum.TextXAlignment.Center
	count.TextYAlignment = Enum.TextYAlignment.Center
	count.ZIndex = 6
	count.Parent = frame
	frame.Parent = card
	return frame
end

local function showResults(refs: GachaRefs, results: { ResultEntry })
	clearGenerated(refs.ResultList)
	local owned = finalOwnedCounts(results)
	local cards: { Frame } = {}
	for index, entry in results do
		local card = refs.ResultTemplate:Clone()
		card.Name = "ResultRow"
		card.Visible = true
		card.Active = false
		card.LayoutOrder = index
		card:SetAttribute("ResultUnitId", entry.UnitId)
		card.BackgroundColor3 = CARD_DARK
		local isUnit = entry.Kind == "Unit"
		card:SetAttribute("IsFragment", not isUnit)
		card:SetAttribute("FragmentUnitId", if isUnit then 0 else entry.UnitId)
		local icon = card:FindFirstChild("UnitIcon", true)
		local badge = card:FindFirstChild("FragmentBadge", true)
		local gain = card:FindFirstChild("GainLabel", true)
		local newBadge = card:FindFirstChild("NewBadge", true)
		local glow = card:FindFirstChild("Glow")
		local nameLabel = card:FindFirstChild("NameLabel", true)
		local kindLabel = card:FindFirstChild("KindLabel", true)
		local fragmentLabel = card:FindFirstChild("FragmentLabel", true)
		local stroke = card:FindFirstChild("CardStroke")
		if icon ~= nil and icon:IsA("ImageLabel") then
			applyUnitPortrait(icon, entry.UnitId)
			if isUnit then
				FragmentIconMask.clear(icon)
			elseif not applyFragmentOutline(icon, entry.UnitId) then
				warnOnce("fragment-mask", "[GachaSummonUIController] 조각 모양으로 유닛 아이콘을 자르지 못했습니다.")
			end
		end
		if badge ~= nil and badge:IsA("ImageLabel") then
			badge.Visible = false
		end
		if gain ~= nil and gain:IsA("TextLabel") then
			gain.Visible = false
			gain.Text = ""
		end
		if newBadge ~= nil and newBadge:IsA("TextLabel") then
			newBadge.Visible = isUnit
			newBadge.Text = text(Keys.NewBadge)
		end
		if glow ~= nil and glow:IsA("Frame") then
			glow.Visible = isUnit
			glow.BackgroundColor3 = MINT
		end
		if nameLabel ~= nil and nameLabel:IsA("TextLabel") then
			nameLabel.Text = displayUnitName(entry.UnitId)
		end
		local finalCount = owned[entry.UnitId] or entry.RemainingFragments
		if rewardBatchIds ~= nil then
			finalCount = entry.RemainingFragments
		end
		if kindLabel ~= nil and kindLabel:IsA("TextLabel") then
			kindLabel.Visible = false
			kindLabel.Text = ""
		end
		if fragmentLabel ~= nil and fragmentLabel:IsA("TextLabel") then
			fragmentLabel.Visible = false
			fragmentLabel.Text = ""
		end
		ensureLevelUpBadge(card)
		local ownedCount = ensureOwnedCount(card)
		local countLabel = ownedCount:FindFirstChild("Count")
		if countLabel ~= nil and countLabel:IsA("TextLabel") then
			countLabel.Text = tostring(math.floor(finalCount))
		end
		if stroke ~= nil and stroke:IsA("UIStroke") then
			if isUnit then
				stroke.Color = MINT
			else
				local unit = UnitData.getUnit(entry.UnitId)
				local grade = if unit ~= nil then GradeData.getGrade(unit.Grade) else nil
				stroke.Color = if grade ~= nil then grade.Color else Color3.fromRGB(114, 168, 222)
			end
		end
		card.Parent = refs.ResultList
		if not isUnit and icon ~= nil and icon:IsA("ImageLabel") then
			if not applyFragmentOutline(icon, entry.UnitId) then
				warnOnce("fragment-mask", "[GachaSummonUIController] 조각 모양으로 유닛 아이콘을 자르지 못했습니다.")
			end
		end
		table.insert(cards, card)
	end

	if rewardBatchIds ~= nil then
		refs.ResultTitle.Text = text(Keys.RewardTitle)
		refs.ResultSubtitle.Text = text(Keys.RewardSubtitle)
		refs.ResultAgain.Visible = false
	else
		refs.ResultTitle.Text = text(Keys.ResultTitle)
		refs.ResultSubtitle.Text = text(Keys.ResultCount, { count = tostring(pendingPullCount) })
		refs.ResultAgain.Visible = true
	end
	local againOnce = pendingPullCount == 1
	refs.AgainTitle.Text = if againOnce then text(Keys.PullAgainOnce) else text(Keys.PullAgainTen)
	refs.AgainCost.Text = if againOnce
		then text(Keys.AgainTicketOne)
		else text(Keys.AgainTicket, { count = tostring(pendingPullCount) })
	refs.ResultStatus.Visible = false
	refs.ResultStatus.Text = ""
	refs.OddsPanel.Visible = false
	refs.RevealPanel.Visible = false
	refs.ResultPanel.Visible = true
	refs.ResultScroll.CanvasPosition = Vector2.zero
	layout(refs)
	revealCards(cards)
end

local function hideResults(refs: GachaRefs)
	revealGeneration += 1
	pendingResults = nil
	resultRewardsSynced = false
	isRevealing = false
	GachaRevealController.cancel()
	refs.ResultPanel.Visible = false
	refs.ResultStatus.Visible = false
	refs.ResultStatus.Text = ""
	clearGenerated(refs.ResultList)
end

local function showResultError(refs: GachaRefs, key: string)
	refs.ResultStatus.Visible = true
	refs.ResultStatus.Text = text(key)
	refs.ResultStatus.Size = UDim2.new(1, 0, 0, 18)
end

local function colorFromHex(hex: string): Color3?
	local body = string.gsub(hex, "^#", "")
	if string.len(body) ~= 6 then
		return nil
	end

	local red = tonumber(string.sub(body, 1, 2), 16)
	local green = tonumber(string.sub(body, 3, 4), 16)
	local blue = tonumber(string.sub(body, 5, 6), 16)
	if red == nil or green == nil or blue == nil then
		return nil
	end

	return Color3.fromRGB(red, green, blue)
end

local function normalPoolHasOwnedOnly(): boolean
	for _, unitId in UnitData.getAllUnitIds() do
		local unit = UnitData.getUnit(unitId)
		if unit == nil or unit.GachaCondition ~= "OwnedOnly" then
			continue
		end

		local grade = GradeData.getGrade(unit.Grade)
		if grade ~= nil and grade.NormalGachaRate > 0 then
			return true
		end
	end

	return false
end

local function wrappedTextHeight(label: TextLabel, width: number): number
	local bounds = TextService:GetTextSize(
		label.Text,
		label.TextSize,
		Enum.Font.GothamMedium,
		Vector2.new(math.max(80, width), 4000)
	)
	return math.max(28, bounds.Y + 10)
end

local function layoutOdds(refs: GachaRefs)
	if not refs.OddsPanel.Visible then
		return
	end

	local scale = math.max(refs.Scale.Scale, 0.001)
	local panelH = refs.Panel.Size.Y.Offset
	local measuredNotes = refs.OddsNotesLayout.AbsoluteContentSize.Y / scale
	local notesH = if measuredNotes > 24 then measuredNotes else 64
	local top = 12 + 44 + 8 + notesH + 8
	local scrollH = math.max(120, panelH - top - 16)
	refs.OddsNotes.Position = UDim2.fromOffset(16, 64)
	refs.OddsScroll.Position = UDim2.fromOffset(16, top)
	refs.OddsScroll.Size = UDim2.new(1, -32, 0, scrollH)
	refs.OddsScroll.AutomaticCanvasSize = Enum.AutomaticSize.None
	refs.OddsScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	refs.OddsScroll.ScrollingEnabled = true
	refs.OddsScroll.Active = true
	refs.OddsStatus.Position = UDim2.fromOffset(16, top)
	refs.OddsStatus.Size = UDim2.new(1, -32, 0, math.min(80, scrollH))

	local textWidth = math.max(160, panelH > 0 and (refs.Panel.Size.X.Offset - 80) or 480)
	local detailsH = 0
	local visibleNotes = 0
	for _, note in { refs.OddsEqual, refs.OddsOwnership, refs.OddsOwnedOnly, refs.OddsRounding } do
		if note.Visible then
			local height = wrappedTextHeight(note, textWidth)
			note.Size = UDim2.new(1, 0, 0, height)
			detailsH += height
			visibleNotes += 1
		else
			note.Size = UDim2.new(1, 0, 0, 0)
		end
	end
	if visibleNotes > 1 then
		detailsH += (visibleNotes - 1) * 8
	end
	local details = refs.OddsEqual.Parent
	if details ~= nil and details:IsA("Frame") then
		details.AutomaticSize = Enum.AutomaticSize.None
		details.Size = UDim2.new(1, 0, 0, detailsH)
	end

	local listH = detailsH
	local gradeCount = 0
	for _, child in refs.OddsList:GetChildren() do
		if child:IsA("Frame") and child.Name == "OddsGrade" then
			listH += child.Size.Y.Offset
			gradeCount += 1
		end
	end
	if gradeCount > 0 then
		listH += gradeCount * 10
	end
	listH += 28
	refs.OddsList.AutomaticSize = Enum.AutomaticSize.None
	refs.OddsList.Size = UDim2.new(1, -8, 0, listH)
	refs.OddsScroll.CanvasSize = UDim2.fromOffset(0, listH)
end

local function showOdds(refs: GachaRefs, data: PlayerData?)
	clearGenerated(refs.OddsList)
	refs.ResultPanel.Visible = false
	refs.OddsPanel.Visible = true
	refs.OddsScroll.CanvasPosition = Vector2.zero
	refs.OddsOwnedOnly.Visible = normalPoolHasOwnedOnly()

	if data == nil then
		refs.OddsStatus.Text = text(Keys.Loading)
		refs.OddsStatus.Visible = true
		refs.OddsScroll.Visible = false
		layoutOdds(refs)
		return
	end

	local odds = Gacha.getCurrentOdds(data, TICKET_ID)
	if #odds == 0 then
		refs.OddsStatus.Text = text(Keys.EmptyPool)
		refs.OddsStatus.Visible = true
		refs.OddsScroll.Visible = false
		layoutOdds(refs)
		return
	end

	refs.OddsStatus.Visible = false
	refs.OddsScroll.Visible = true
	for index, rowOdds in odds do
		local gradeCard = refs.OddsGradeTemplate:Clone()
		gradeCard.Name = "OddsGrade"
		gradeCard.Visible = true
		gradeCard.Active = false
		gradeCard.LayoutOrder = index
		local grade = GradeData.getGrade(rowOdds.GradeId)
		local gradeName = if grade ~= nil then GradeData.getLocalizedName(rowOdds.GradeId) else nil
		local gradeColor = if grade ~= nil then grade.Color else nil
		if gradeColor == nil and grade ~= nil then
			gradeColor = colorFromHex(grade.ColorHex)
		end
		local gradeNameLabel = gradeCard:FindFirstChild("GradeName", true)
		local gradeChanceLabel = gradeCard:FindFirstChild("GradeChance", true)
		if gradeNameLabel ~= nil and gradeNameLabel:IsA("TextLabel") then
			local shownGrade = if gradeName ~= nil and gradeName ~= "" and (grade == nil or gradeName ~= grade.NameKey)
				then gradeName
				else rowOdds.GradeId
			gradeNameLabel.Text = shownGrade
			if gradeColor ~= nil then
				gradeNameLabel.TextColor3 = gradeColor
			end
		end
		if gradeChanceLabel ~= nil and gradeChanceLabel:IsA("TextLabel") then
			gradeChanceLabel.Text = formatPercent(rowOdds.Chance)
			if gradeColor ~= nil then
				gradeChanceLabel.TextColor3 = gradeColor
			end
		end

		local unitCount = #rowOdds.UnitIds
		local unitChance = if unitCount > 0 then rowOdds.Chance / unitCount else 0
		local header = gradeCard:FindFirstChild("GradeHeader")
		if header ~= nil and header:IsA("GuiObject") then
			header.Size = UDim2.new(1, 0, 0, 32)
		end
		if gradeNameLabel ~= nil and gradeNameLabel:IsA("TextLabel") then
			gradeNameLabel.Position = UDim2.fromOffset(44, 0)
			gradeNameLabel.Size = UDim2.new(1, -148, 1, 0)
			gradeNameLabel.TextSize = 18
		end
		if gradeChanceLabel ~= nil and gradeChanceLabel:IsA("TextLabel") then
			gradeChanceLabel.Size = UDim2.fromOffset(96, 32)
			gradeChanceLabel.TextSize = 18
		end
		for unitIndex, unitId in rowOdds.UnitIds do
			local unitRow = refs.OddsUnitTemplate:Clone()
			unitRow.Name = "OddsUnit"
			unitRow.Visible = true
			unitRow.Active = false
			unitRow.LayoutOrder = unitIndex + 1
			unitRow.Size = UDim2.new(1, 0, 0, 40)
			local icon = unitRow:FindFirstChild("UnitIcon")
			local nameLabel = unitRow:FindFirstChild("UnitName")
			local chanceLabel = unitRow:FindFirstChild("UnitChance")
			if icon ~= nil and icon:IsA("ImageLabel") then
				icon.Active = false
				icon.Size = UDim2.fromOffset(36, 36)
				if not UnitIconUtil.apply(icon, unitId) then
					warnOnce(`odds-unit-{unitId}`, `[GachaSummonUIController] 유닛 {unitId} 초상화를 적용하지 못했습니다.`)
				else
					UnitIconUtil.useContentRect(icon)
					icon.ScaleType = Enum.ScaleType.Crop
				end
			end
			if nameLabel ~= nil and nameLabel:IsA("TextLabel") then
				nameLabel.Active = false
				nameLabel.Position = UDim2.new(0, 44, 0.5, 0)
				nameLabel.Size = UDim2.new(1, -148, 0, 24)
				nameLabel.TextSize = 16
				nameLabel.Text = displayUnitName(unitId)
				nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
			end
			if chanceLabel ~= nil and chanceLabel:IsA("TextLabel") then
				chanceLabel.Active = false
				chanceLabel.Size = UDim2.fromOffset(96, 24)
				chanceLabel.TextSize = 16
				chanceLabel.Text = formatPercent(unitChance)
			end
			unitRow.Parent = gradeCard
		end
		local gradeH = 20 + 32 + unitCount * 40 + unitCount * 4
		gradeCard.AutomaticSize = Enum.AutomaticSize.None
		gradeCard.Size = UDim2.new(1, 0, 0, gradeH)
		gradeCard.Parent = refs.OddsList
	end

	layoutOdds(refs)
	task.defer(layoutOdds, refs)
end

local function readResults(value: unknown): { ResultEntry }?
	if typeof(value) ~= "table" then
		return nil
	end

	local parsed: { ResultEntry } = {}
	for _, entry in value :: { unknown } do
		if typeof(entry) ~= "table" then
			return nil
		end

		local unitId = (entry :: any).UnitId
		local kind = (entry :: any).Kind
		local remaining = (entry :: any).RemainingFragments
		if typeof(unitId) ~= "number" or unitId ~= math.floor(unitId) then
			return nil
		end
		if kind ~= "Unit" and kind ~= "Fragment" then
			return nil
		end
		if typeof(remaining) ~= "number" then
			return nil
		end

		table.insert(parsed, {
			UnitId = unitId,
			Kind = kind,
			RemainingFragments = remaining,
		})
	end

	return parsed
end

local function readResponse(value: unknown): (boolean?, string?, { ResultEntry }?)
	if typeof(value) ~= "table" then
		return nil, nil, nil
	end

	local success = (value :: any).Success
	local reason = (value :: any).Reason
	if typeof(success) ~= "boolean" or typeof(reason) ~= "string" then
		return nil, nil, nil
	end

	local results = readResults((value :: any).Results)
	if results == nil then
		return nil, nil, nil
	end

	return success, reason, results
end

local presentationId = 0
local releaseScreenWatch: (() -> ())? = nil

local function revealEntries(results: { ResultEntry }): { GachaRevealController.RevealUnit }
	local entries: { GachaRevealController.RevealUnit } = {}
	for _, entry in Gacha.newUnitResults(results) do
		table.insert(entries, { UnitId = entry.UnitId })
	end
	return entries
end

local function presentResults(refs: GachaRefs, results: { ResultEntry })
	presentationId += 1
	local id = presentationId
	local entries = revealEntries(results)
	GachaRevealController.cancel()
	isRevealing = false
	if #entries == 0 or GuiController.getCurrent() ~= "Gacha" then
		if GuiController.getCurrent() == "Gacha" then
			showResults(refs, results)
		end
		return
	end

	isRevealing = true
	refs.ResultPanel.Visible = false
	refs.OddsPanel.Visible = false
	refresh(refs)
	layout(refs)
	GachaRevealController.start(refs.RevealPanel, entries, function()
		if id ~= presentationId then
			return
		end
		local current = uiRefs
		if current == nil or pendingResults ~= results then
			isRevealing = false
			return
		end
		showResults(current, results)
		isRevealing = false
		refresh(current)
		layout(current)
	end)
	layout(refs)
end

local function rewardEntries(): { PlayerDataSchema.RewardRevealEntry }
	local data = PlayerDataController.get()
	if data == nil or data.RewardReveal == nil or typeof(data.RewardReveal.Pending) ~= "table" then
		return {}
	end
	return data.RewardReveal.Pending
end

local function collectRewardBatch(): ({ string }?, { ResultEntry }?)
	local ids: { string } = {}
	local results: { ResultEntry } = {}
	for _, entry in rewardEntries() do
		if ackedRewardIds[entry.Id] == true then
			continue
		end
		if entry.Kind ~= "Unit" and entry.Kind ~= "Fragment" then
			continue
		end
		table.insert(ids, entry.Id)
		table.insert(results, {
			UnitId = entry.UnitId,
			Kind = if entry.Kind == "Unit" then "Unit" else "Fragment",
			RemainingFragments = if entry.Kind == "Unit" then 0 else entry.Amount,
		})
		if #ids >= Gacha.MAX_PULL_COUNT then
			break
		end
	end
	if #ids == 0 then
		return nil, nil
	end
	return ids, results
end

local function rewardBlocked(): boolean
	local dialogue = require(Controllers:WaitForChild("DialoguePresenterController"))
	if dialogue.isPlaybackActive() then
		return true
	end
	local pass = require(Controllers:WaitForChild("PassRewardPopupController"))
	if pass.isBusy() then
		return true
	end
	local fly = require(Controllers:WaitForChild("RewardFlyController"))
	if fly.isBusy() then
		return true
	end
	return false
end

local function nudgePassPopup()
	local pass = require(Controllers:WaitForChild("PassRewardPopupController"))
	pass.tryShowPending()
end

local function ackRewardReveal(ids: { string })
	for _, id in ids do
		ackedRewardIds[id] = true
	end
	local folder = ReplicatedStorage:FindFirstChild("RewardRevealRemotes")
	local remote = if folder ~= nil then folder:FindFirstChild("AckRewardReveal") else nil
	if remote == nil or not remote:IsA("RemoteEvent") then
		warnOnce("reward-ack", "[GachaSummonUIController] RewardRevealRemotes.AckRewardReveal 을 찾지 못했습니다.")
		return
	end
	remote:FireServer(ids)
end

local tryPresentRewardReveal: () -> ()

local function scheduleRewardRetry()
	rewardRetryToken += 1
	local token = rewardRetryToken
	task.delay(0.6, function()
		if token ~= rewardRetryToken then
			return
		end
		tryPresentRewardReveal()
	end)
end

tryPresentRewardReveal = function()
	if rewardDismissed or rewardBatchIds ~= nil or isBusy or isRevealing then
		return
	end
	local refs = uiRefs
	if refs == nil or PlayerDataController.get() == nil then
		return
	end
	if refs.ResultPanel.Visible or refs.RevealPanel.Visible or refs.OddsPanel.Visible then
		if collectRewardBatch() ~= nil then
			scheduleRewardRetry()
		end
		return
	end
	if rewardBlocked() then
		if collectRewardBatch() ~= nil then
			scheduleRewardRetry()
		end
		return
	end
	local ids, results = collectRewardBatch()
	if ids == nil or results == nil then
		return
	end
	local openedFromOtherScreen = GuiController.getCurrent() ~= "Gacha"
	if openedFromOtherScreen and not GuiController.showGacha() then
		return
	end
	rewardOpenedFromOtherScreen = openedFromOtherScreen
	rewardBatchIds = ids
	pendingResults = results
	pendingPullCount = #results
	resultRewardsSynced = true
	presentResults(refs, results)
	refresh(refs)
end

local function finishRewardBatch(refs: GachaRefs)
	local returnToDeck = rewardOpenedFromOtherScreen
	local ids, results = collectRewardBatch()
	if ids ~= nil and results ~= nil then
		rewardBatchIds = ids
		pendingResults = results
		pendingPullCount = #results
		resultRewardsSynced = true
		presentResults(refs, results)
		refresh(refs)
		return
	end
	rewardBatchIds = nil
	rewardOpenedFromOtherScreen = false
	refresh(refs)
	layout(refs)
	if returnToDeck and GuiController.getCurrent() == "Gacha" then
		GuiController.showMainDeck()
	end
	nudgePassPopup()
end

local function requestSummon(count: number, fromResult: boolean?)
	local refs = uiRefs
	if rewardBatchIds ~= nil or refs == nil or isBusy or isRevealing or refs.OddsPanel.Visible or refs.RevealPanel.Visible then
		return
	end
	if refs.ResultPanel.Visible and fromResult ~= true then
		return
	end

	local data = PlayerDataController.get()
	if data == nil or data.Items.NormalSummonTicket < count then
		return
	end

	local OperationConfigController = require(Controllers:WaitForChild("OperationConfigController"))
	local blocked = OperationConfigController.spendBlock("Gacha")
	if blocked ~= nil then
		OperationConfigController.show(blocked)
		return
	end

	local remote = findRemote()
	if remote == nil then
		statusOverride = Keys.Unconfirmed
		warnOnce("remote", "[GachaSummonUIController] GachaRemotes.RequestSummon 을 찾지 못해 요청하지 않습니다.")
		refresh(refs)
		return
	end

	isBusy = true
	statusOverride = nil
	refresh(refs)

	task.spawn(function()
		local ok, response = pcall(function()
			return remote:InvokeServer(TICKET_ID, count)
		end)

		isBusy = false
		local current = uiRefs
		local function failResult(key: string?)
			if fromResult == true and current ~= nil and current.ResultPanel.Visible and pendingResults ~= nil then
				if key ~= nil then
					showResultError(current, key)
				end
				refresh(current)
				return
			end
			statusOverride = key
			if current ~= nil then
				refresh(current)
			end
		end
		if not ok then
			warn("[GachaSummonUIController] 소환 응답을 받지 못했습니다. 재요청하지 않습니다.")
			failResult(Keys.Unconfirmed)
			return
		end

		local success, reason, results = readResponse(response)
		if success == nil or reason == nil or results == nil then
			failResult(Keys.Unconfirmed)
			return
		end

		if not success or #results == 0 then
			if reason == "ConfigPending" or reason == "GachaOff" or reason == "Maintenance" then
				require(Controllers:WaitForChild("OperationConfigController")).show(reason)
				failResult(nil)
			elseif reason == Gacha.Reason.NotEnoughTickets then
				failResult(nil)
			elseif reason == Gacha.Reason.Busy then
				failResult(Keys.Busy)
			elseif reason == Gacha.Reason.DataNotLoaded then
				failResult(Keys.Loading)
			else
				failResult(Keys.Failed)
			end
			return
		end

		pendingPullCount = count
		pendingResults = results
		resultRewardsSynced = false
		statusOverride = nil
		if current ~= nil and GuiController.getCurrent() == "Gacha" then
			presentResults(current, results)
			refresh(current)
		end
	end)
end

refresh = function(refs: GachaRefs)
	local data = PlayerDataController.get()
	local count = if data ~= nil then data.Items.NormalSummonTicket else nil
	local overlayOpen = refs.ResultPanel.Visible or refs.OddsPanel.Visible or refs.RevealPanel.Visible or isRevealing
	local canPull = data ~= nil and not isBusy and not overlayOpen
	setPullEnabled(refs.PullOnce, canPull and count ~= nil and count >= 1)
	setPullEnabled(refs.PullTen, canPull and count ~= nil and count >= 10)
	refs.OddsButton.Active = data ~= nil and not isBusy and not isRevealing and not refs.ResultPanel.Visible and not refs.RevealPanel.Visible
	refs.OddsButton.Selectable = refs.OddsButton.Active
	refs.OddsButton.Interactable = refs.OddsButton.Active
	refs.OddsButton.AutoButtonColor = refs.OddsButton.Active
	local rewardMode = rewardBatchIds ~= nil
	refs.PullRow.Visible = not rewardMode
	refs.TicketIcon.Visible = not rewardMode
	refs.TicketCount.Visible = not rewardMode
	refs.ResultAgain.Visible = not rewardMode
	if rewardMode then
		refs.ResultTitle.Text = text(Keys.RewardTitle)
		refs.ResultSubtitle.Text = text(Keys.RewardSubtitle)
	else
		refs.ResultTitle.Text = text(Keys.ResultTitle)
	end
	local againEnabled = not rewardMode and data ~= nil and not isBusy and count ~= nil and count >= pendingPullCount
	local againColor = Color3.fromRGB(118, 91, 159)
	refs.ResultAgain.Active = againEnabled
	refs.ResultAgain.Selectable = againEnabled
	refs.ResultAgain.Interactable = againEnabled
	refs.ResultAgain.AutoButtonColor = againEnabled
	refs.ResultAgain.BackgroundColor3 = if againEnabled then againColor else mutedColor(againColor)
	refs.AgainIcon.ImageTransparency = if againEnabled then 0 else 0.15

	if count == nil then
		refs.TicketCount.Text = text(Keys.Loading)
	else
		refs.TicketCount.Text = ticketText(count)
	end
	MintTextStyle.apply(refs.BannerTitle)
	MintTextStyle.apply(refs.TicketCount)
	refs.TicketIcon.Size = UDim2.fromOffset(34, 34)
	refs.TicketCount.AutomaticSize = Enum.AutomaticSize.X
	local function placeTicketIcon()
		local ticketWidth = math.max(48, refs.TicketCount.TextBounds.X)
		refs.TicketIcon.Position = UDim2.new(1, -(ticketWidth + 10), 0.5, 0)
	end
	placeTicketIcon()
	task.defer(placeTicketIcon)

	applyExample(refs, data)
	if refs.OddsPanel.Visible then
		showOdds(refs, data)
	end

	local statusKey = statusOverride
	local showStatus = statusKey == Keys.Failed
		or statusKey == Keys.Unconfirmed
		or statusKey == Keys.Busy
		or statusKey == Keys.Loading
	local statusChanged = refs.StatusLabel.Visible ~= showStatus
	refs.StatusLabel.Visible = showStatus
	refs.StatusLabel.Text = if showStatus and statusKey ~= nil then text(statusKey) else ""
	if statusChanged then
		layout(refs)
	end
end

local function readSafeRect(viewport: Vector2): (Vector2, Vector2)
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	if playerGui ~= nil then
		local probe = playerGui:FindFirstChild("GachaSummonSafeProbe")
		if probe == nil or not probe:IsA("ScreenGui") then
			local created = Instance.new("ScreenGui")
			created.Name = "GachaSummonSafeProbe"
			created.ResetOnSpawn = false
			created.DisplayOrder = 0
			created.Enabled = true
			created.Parent = playerGui
			probe = created
		end
		if probe:IsA("ScreenGui") then
			probe.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
			probe.ClipToDeviceSafeArea = true
			if not safeProbeHooked then
				safeProbeHooked = true
				probe:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
					if uiRefs ~= nil then
						layout(uiRefs)
					end
				end)
			end
			if probe.AbsoluteSize.X > 0 and probe.AbsoluteSize.Y > 0 then
				local size = Vector2.new(
					math.min(probe.AbsoluteSize.X, viewport.X),
					math.min(probe.AbsoluteSize.Y, viewport.Y)
				)
				return probe.AbsolutePosition, size
			end
		end
	end

	local inset = GuiService:GetGuiInset()
	return inset, Vector2.new(
		math.max(1, math.min(viewport.X, viewport.X - inset.X)),
		math.max(1, math.min(viewport.Y, viewport.Y - inset.Y))
	)
end

local function applyResultLayout(refs: GachaRefs, availW: number, availH: number): (number, number)
	local count = if pendingResults ~= nil then #pendingResults else 0
	local compact = availH < 640 or availW < 900
	local phoneRow = compact and availW >= availH and count > 1
	local columns = if count <= 1 then 1 elseif phoneRow then math.min(count, 10) else 5
	local rows = math.max(1, math.ceil(count / columns))
	local pad = 14
	local titleRowH = if compact then 34 else 42
	local headerTop = 8
	local headerH = headerTop + titleRowH + 24
	local footerH = if refs.ResultStatus.Visible then 112 else if compact then 90 else 108
	local gap = if columns >= 8 then 4 elseif compact then 6 else 8
	local inset = 8
	local panelW = math.min(if columns == 1 then 520 else 1080, availW)
	local innerW = math.max(120, panelW - pad * 2)
	local chrome = headerH + footerH
	local panelH = math.min(availH, if compact then availH else chrome + 520)
	local viewH = math.max(48, panelH - chrome)
	local maxCardW = math.floor((innerW - inset * 2 - gap * (columns - 1)) / columns)
	local maxCardH = math.floor((viewH - inset * 2 - gap * math.max(0, rows - 1)) / rows)
	local cardCapH = if compact then 132 else 210
	local cardH = math.max(64, math.min(cardCapH, maxCardH))
	local cardW = math.min(maxCardW, math.floor(cardH / 1.22))
	cardH = math.min(maxCardH, math.floor(cardW * 1.32))
	if phoneRow then
		cardH = math.min(maxCardH, math.floor(cardH * 1.6))
	end
	if UserInputService.TouchEnabled then
		cardH = math.max(1, math.floor(cardH * 0.8))
	end
	-- 이름, 조각 수량, 레벨업 배지가 카드 안에서 겹치지 않게 최소 높이를 확보합니다.
	local minCardH = (if phoneRow then 4 else 8) + 22 + 2 + 12 + 4 + 16 + 3 + 16 + 3
	if cardH < minCardH then
		cardH = minCardH
	end
	local gridH = rows * cardH + gap * math.max(0, rows - 1)
	local gridW = columns * cardW + gap * math.max(0, columns - 1)
	local scroll = gridH + inset * 2 > viewH + 2
	refs.ResultGrid.FillDirectionMaxCells = columns
	refs.ResultGrid.CellPadding = UDim2.fromOffset(gap, gap)
	refs.ResultGrid.CellSize = UDim2.fromOffset(cardW, cardH)
	refs.ResultGrid.HorizontalAlignment = Enum.HorizontalAlignment.Center
	refs.ResultGrid.VerticalAlignment = Enum.VerticalAlignment.Top
	refs.ResultScroll.Position = UDim2.fromOffset(pad, headerH)
	refs.ResultScroll.Size = UDim2.new(1, -pad * 2, 0, viewH)
	refs.ResultScroll.AutomaticCanvasSize = Enum.AutomaticSize.None
	refs.ResultScroll.CanvasSize = UDim2.fromOffset(0, gridH + inset * 2)
	refs.ResultScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	refs.ResultScroll.ScrollingEnabled = scroll
	refs.ResultScroll.ScrollBarThickness = if scroll then 6 else 0
	if not scroll then
		refs.ResultScroll.CanvasPosition = Vector2.zero
	end
	local titleSize = if compact then 22 else 26
	refs.ResultTitle.TextSize = titleSize
	local titleBounds = TextService:GetTextSize(
		refs.ResultTitle.Text,
		titleSize,
		Enum.Font.GothamBlack,
		Vector2.new(1000, titleRowH)
	)
	local ghostSize = if compact then 26 else 34
	local ghostGap = 6
	local headerW = math.max(120, panelW - pad * 2)
	local ghostOffset = -(math.ceil(titleBounds.X / 2) + ghostGap)
	local minGhostOffset = -(math.floor(headerW / 2) - ghostSize - 4)
	if ghostOffset < minGhostOffset then
		ghostOffset = minGhostOffset
	end
	refs.ResultGhost.Size = UDim2.fromOffset(ghostSize, ghostSize)
	refs.ResultGhost.AnchorPoint = Vector2.new(1, 0.5)
	refs.ResultGhost.Position = UDim2.new(0.5, ghostOffset, 0.5, 0)
	local resultHeader = refs.ResultTitle.Parent
	if resultHeader ~= nil and resultHeader:IsA("GuiObject") then
		resultHeader.Position = UDim2.fromOffset(pad, headerTop)
		resultHeader.Size = UDim2.new(1, -pad * 2, 0, titleRowH)
	end
	refs.ResultSubtitle.Position = UDim2.fromOffset(pad, headerTop + titleRowH)
	refs.ResultSubtitle.Size = UDim2.new(1, -pad * 2, 0, 20)
	refs.ResultScroll.Active = true
	refs.ResultList.AnchorPoint = Vector2.new(0.5, 0)
	refs.ResultList.Position = UDim2.new(0.5, 0, 0, inset)
	refs.ResultList.Size = UDim2.fromOffset(gridW, gridH)
	local side = if phoneRow then 4 else 8
	local nameH = math.clamp(math.floor(cardH * 0.11), 12, 18)
	local chipSize = math.clamp(math.floor(nameH * 1.35), 20, 34)
	local chipGap = 4
	local ownedH = chipSize + chipGap
	local badgeH = if phoneRow then 16 else 18
	local badgeGap = 3
	local badgeBlock = badgeH + badgeGap
	local portrait = math.min(cardW - side * 2, math.max(1, cardH - nameH - ownedH - badgeBlock - 12))
	if phoneRow then
		local room = math.max(1, cardH - 8)
		local portraitTarget = math.min(cardW - side * 2, math.floor(room * 0.62))
		local textRoom = math.max(chipSize + badgeBlock + 14, room - portraitTarget)
		nameH = math.max(14, textRoom - chipSize - chipGap - badgeBlock)
		chipSize = math.clamp(math.floor(nameH * 1.35), 16, 26)
		ownedH = chipSize + chipGap
		portrait = math.max(1, room - nameH - ownedH - badgeBlock - 2)
	end
	local bottomPad = 3
	local function restack()
		local room = cardH - side - 2 - nameH - chipGap - chipSize - badgeGap - badgeH - bottomPad
		portrait = math.min(math.max(1, cardW - side * 2), math.max(1, room))
	end
	restack()
	local portraitGoal = math.min(if phoneRow then 24 else 36, math.max(1, cardW - side * 2))
	while portrait < portraitGoal do
		if badgeH > 14 then
			badgeH -= 1
		elseif nameH > 10 then
			nameH -= 1
		elseif chipSize > 12 then
			chipSize -= 1
		else
			break
		end
		restack()
	end
	local resultData = PlayerDataController.get()
	local resultList = pendingResults
	if resultData ~= nil and resultList ~= nil and summonRewardsApplied(resultData, resultList) then
		resultRewardsSynced = true
	end
	local finalFragments = if resultList ~= nil then finalOwnedCounts(resultList) else {}
	for _, card in resultCards(refs.ResultList) do
		local portraitFrame = card:FindFirstChild("Portrait")
		if portraitFrame ~= nil and portraitFrame:IsA("GuiObject") then
			-- 조각 마스크는 정사각 알파입니다. 가로로 넓은 칸에 맞추면 스마트폰에서 조각이 눌립니다.
			portraitFrame.AnchorPoint = Vector2.new(0.5, 0)
			portraitFrame.Position = UDim2.new(0.5, 0, 0, side)
			portraitFrame.Size = UDim2.fromOffset(portrait, portrait)
		end
		local badge = card:FindFirstChild("FragmentBadge", true)
		if badge ~= nil and badge:IsA("GuiObject") then
			badge.Visible = false
		end
		local fragmentIcon = card:FindFirstChild("UnitIcon", true)
		local fragmentUnitId = card:GetAttribute("FragmentUnitId")
		if card:GetAttribute("IsFragment") == true and fragmentIcon ~= nil and fragmentIcon:IsA("ImageLabel") and typeof(fragmentUnitId) == "number" then
			applyFragmentOutline(fragmentIcon, fragmentUnitId)
		end
		local gain = card:FindFirstChild("GainLabel", true)
		if gain ~= nil and gain:IsA("TextLabel") then
			gain.Visible = false
			gain.Text = ""
		end
		local nameLabel = card:FindFirstChild("NameLabel", true)
		local nameY = side + portrait + 2
		if nameLabel ~= nil and nameLabel:IsA("TextLabel") then
			nameLabel.TextSize = if phoneRow
				then math.clamp(math.floor(nameH * 0.7), 10, 14)
				else math.clamp(math.floor(cardW * 0.12), 11, 16)
			nameLabel.TextWrapped = false
			nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
			nameLabel.TextXAlignment = Enum.TextXAlignment.Center
			nameLabel.TextYAlignment = Enum.TextYAlignment.Center
			nameLabel.Position = UDim2.fromOffset(side, nameY)
			nameLabel.Size = UDim2.new(1, -side * 2, 0, nameH)
		end
		local ownedCount = card:FindFirstChild("OwnedCount")
		if ownedCount ~= nil and ownedCount:IsA("Frame") then
			ownedCount.AnchorPoint = Vector2.new(0.5, 0)
			ownedCount.Position = UDim2.new(0.5, 0, 0, nameY + nameH + chipGap)
			ownedCount.Size = UDim2.fromOffset(chipSize, chipSize)
			local corner = ownedCount:FindFirstChildOfClass("UICorner")
			if corner ~= nil then
				corner.CornerRadius = UDim.new(0, math.max(4, math.floor(chipSize * 0.28)))
			end
			local countLabel = ownedCount:FindFirstChild("Count")
			if countLabel ~= nil and countLabel:IsA("TextLabel") then
				countLabel.TextSize = math.clamp(math.floor(chipSize * 0.46), 10, 16)
			end
		end
		local kindLabel = card:FindFirstChild("KindLabel", true)
		if kindLabel ~= nil and kindLabel:IsA("TextLabel") then
			kindLabel.Visible = false
			kindLabel.Text = ""
		end
		local ownedLabel = card:FindFirstChild("FragmentLabel", true)
		if ownedLabel ~= nil and ownedLabel:IsA("TextLabel") then
			ownedLabel.Visible = false
			ownedLabel.Text = ""
		end
		applyLevelUpBadge(card, resultData, finalFragments, badgeH)
	end
	local footer = refs.ResultNote.Parent
	if footer ~= nil and footer:IsA("GuiObject") then
		footer.Position = UDim2.new(0, pad, 1, -10)
		footer.Size = UDim2.new(1, -pad * 2, 0, footerH - 12)
	end
	local actionW = math.max(160, panelW - pad * 2)
	local againW = math.floor(actionW * 0.58)
	local rewardMode = rewardBatchIds ~= nil
	refs.ResultAgain.Visible = not rewardMode
	refs.ResultAgain.Size = UDim2.fromOffset(againW, 52)
	refs.ResultConfirm.Size = UDim2.fromOffset(if rewardMode then math.min(280, actionW) else math.floor(actionW * 0.36), 52)
	local actions = refs.ResultConfirm.Parent
	local actionList = if actions ~= nil then actions:FindFirstChildOfClass("UIListLayout") else nil
	if actionList ~= nil then
		actionList.HorizontalAlignment = if rewardMode then Enum.HorizontalAlignment.Center else Enum.HorizontalAlignment.Left
	end
	local againCopy = refs.AgainTitle.Parent
	if againCopy ~= nil and againCopy:IsA("GuiObject") then
		againCopy.Size = UDim2.fromOffset(math.max(72, againW - 56), 40)
	end
	return panelW, panelH
end

layout = function(refs: GachaRefs)
	local gui = refs.ScreenGui
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.ClipToDeviceSafeArea = false

	local viewport = Vector2.new(1280, 720)
	local camera = Workspace.CurrentCamera
	if camera ~= nil and camera.ViewportSize.X > 0 and camera.ViewportSize.Y > 0 then
		viewport = camera.ViewportSize
	end

	local safePosition, safeSize = readSafeRect(viewport)
	if safeSize.X <= 0 or safeSize.Y <= 0 then
		safePosition = Vector2.zero
		safeSize = viewport
	end

	local guiSize = gui.AbsoluteSize
	if guiSize.X > 20 and guiSize.Y > 20 then
		safeSize = Vector2.new(math.min(safeSize.X, guiSize.X), math.min(safeSize.Y, guiSize.Y))
	end
	safeSize = Vector2.new(math.min(safeSize.X, viewport.X), math.min(safeSize.Y, viewport.Y))
	local margin = 12
	local availW = math.max(1, safeSize.X - margin)
	local availH = math.max(1, safeSize.Y - margin)
	local compact = safeSize.Y < 640 or safeSize.X < 900
	local panelW = math.min(1000, availW)
	if compact then
		panelW = math.min(panelW, 680, math.floor(availH * 1.55))
		panelW = math.max(math.min(availW, 460), panelW)
	end
	local wide = panelW >= 520
	local contentW = math.max(200, panelW - if compact then 20 else 32)
	local rightMin = if compact then 210 else 300
	local rightW = if wide then math.clamp(math.floor(contentW * 0.48), rightMin, 440) else contentW
	local heroW = if wide then math.max(96, contentW - 12 - rightW) else contentW
	local headerH = if compact then 36 else 52
	local bannerH = if compact then 32 else 46
	local footerH = if compact then 16 else 22
	local gap = if compact then 4 else 8
	local padTop = if compact then 6 else 12
	local padBottom = if compact then 6 else 10
	local pullGap = if compact then 4 else 8
	local pullH = if compact then 52 else 64
	local statusH = if refs.StatusLabel.Visible then 28 else 0
	local pullChrome = if wide then 0 else pullH + gap
	local gapCount = if refs.StatusLabel.Visible then 4 else 3
	local chrome = padTop + padBottom + headerH + bannerH + footerH + statusH + (gap * gapCount) + pullChrome
	local bodyBudget = availH - chrome
	local maxBody = if wide then 400 else 640
	local bodyH = math.min(maxBody, math.max(1, bodyBudget))
	local infoRoom = if wide then math.max(88, bodyH - pullH - pullGap) else math.max(120, bodyH)
	local infoPadTop = if compact then 4 else 12
	local infoPadBottom = if compact then 4 else 10
	local infoGap = if compact then 3 else 8
	local titleH = if compact then 20 else 32
	local descH = if compact then 28 else 24
	local noteH = if compact then 26 else 22
	local oddsH = if compact then 30 else 44
	local exampleSize = if compact then 40 elseif wide then 88 else 72
	local function measureGuide(): number
		return infoPadTop + infoPadBottom + titleH + descH + exampleSize + noteH + oddsH + infoGap * 4
	end
	local shrinkSteps = 0
	while wide and measureGuide() > infoRoom and shrinkSteps < 12 do
		shrinkSteps += 1
		if exampleSize > 32 then
			exampleSize -= 4
		elseif descH > 16 then
			descH -= 2
		elseif noteH > 14 then
			noteH -= 2
		elseif infoGap > 2 then
			infoGap -= 1
		elseif titleH > 16 then
			titleH -= 2
		elseif oddsH > 26 then
			oddsH -= 2
		else
			break
		end
	end
	local guideH = measureGuide()
	refs.GuideTitle.Size = UDim2.new(1, 0, 0, titleH)
	refs.GuideTitle.TextSize = if compact then 16 else 20
	refs.GuideTitle.TextYAlignment = Enum.TextYAlignment.Center
	refs.GuideOr.TextSize = if compact then 13 else 16
	refs.FragmentNote.TextSize = if compact then 12 else 15
	refs.GuideOr.Size = UDim2.new(1, 0, 0, descH)
	refs.FragmentNote.Size = UDim2.new(1, 0, 0, noteH)
	refs.OddsButton.Size = UDim2.new(1, 0, 0, oddsH)
	refs.ExampleUnit.Size = UDim2.fromOffset(exampleSize, exampleSize)
	refs.ExampleUnit.ScaleType = Enum.ScaleType.Crop
	refs.ExampleFragment.Size = UDim2.fromOffset(exampleSize, exampleSize)
	refs.ExampleFragment.ClipsDescendants = true
	refs.FragmentPortrait.AnchorPoint = Vector2.zero
	refs.FragmentPortrait.Position = UDim2.fromOffset(0, 0)
	refs.FragmentPortrait.Size = UDim2.fromScale(1, 1)
	refs.FragmentPortrait.ScaleType = Enum.ScaleType.Crop
	refs.ExampleRow.Size = UDim2.new(1, 0, 0, exampleSize)
	refs.OrMark.Size = UDim2.fromOffset(36, exampleSize)
	local badgeSize = math.floor(exampleSize * 0.38)
	refs.FragmentBadge.AnchorPoint = Vector2.new(1, 1)
	refs.FragmentBadge.Position = UDim2.new(1, -4, 1, -4)
	refs.FragmentBadge.Size = UDim2.fromOffset(badgeSize, badgeSize)
	local exampleLayout = refs.ExampleRow:FindFirstChildOfClass("UIListLayout")
	if exampleLayout ~= nil then
		exampleLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		exampleLayout.VerticalAlignment = Enum.VerticalAlignment.Center
		exampleLayout.Padding = UDim.new(0, 10)
	end
	local infoPadding = refs.InfoPanel:FindFirstChildOfClass("UIPadding")
	if infoPadding ~= nil then
		infoPadding.PaddingTop = UDim.new(0, infoPadTop)
		infoPadding.PaddingBottom = UDim.new(0, infoPadBottom)
		infoPadding.PaddingLeft = UDim.new(0, 12)
		infoPadding.PaddingRight = UDim.new(0, 12)
	end
	local infoLayout = refs.InfoPanel:FindFirstChildOfClass("UIListLayout")
	if infoLayout ~= nil then
		infoLayout.Padding = UDim.new(0, infoGap)
		infoLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		infoLayout.VerticalAlignment = Enum.VerticalAlignment.Top
	end

	local header = refs.TitleLabel.Parent
	if header ~= nil and header:IsA("GuiObject") then
		header.Size = UDim2.new(1, 0, 0, headerH)
	end
	local banner = refs.BannerTitle.Parent
	if banner ~= nil and banner:IsA("GuiObject") then
		banner.Size = UDim2.new(1, 0, 0, bannerH)
	end
	refs.TitleLabel.TextSize = if compact then 24 else 34
	refs.GuideOr.TextWrapped = true
	refs.FragmentNote.TextWrapped = true
	refs.GuideTitle.TextXAlignment = Enum.TextXAlignment.Center
	refs.GuideOr.TextXAlignment = Enum.TextXAlignment.Center
	refs.FragmentNote.TextXAlignment = Enum.TextXAlignment.Center
	refs.OrMark.TextXAlignment = Enum.TextXAlignment.Center
	refs.OrMark.TextYAlignment = Enum.TextYAlignment.Center

	if wide then
		if refs.PullRow.Parent ~= refs.RightColumn then
			refs.PullRow.Parent = refs.RightColumn
		end
		refs.PullRow.AnchorPoint = Vector2.new(0, 1)
		refs.PullRow.Position = UDim2.new(0, 0, 1, 0)
		refs.FooterNote.LayoutOrder = 4
		refs.StatusLabel.LayoutOrder = 5
	else
		if refs.PullRow.Parent ~= refs.Content then
			refs.PullRow.Parent = refs.Content
		end
		refs.PullRow.AnchorPoint = Vector2.zero
		refs.PullRow.Position = UDim2.fromOffset(0, 0)
		refs.PullRow.LayoutOrder = 4
		refs.FooterNote.LayoutOrder = 5
		refs.StatusLabel.LayoutOrder = 6
	end
	refs.PullRow.Size = UDim2.new(1, 0, 0, pullH)

	refs.StatusLabel.Size = UDim2.new(1, 0, 0, statusH)
	local heroH = if wide then bodyH else math.min(140, math.max(72, bodyH * 0.42))
	local infoView = if wide then infoRoom else guideH
	local bodyContent = if wide then bodyH else heroH + guideH + 12
	local scrollH = if wide then bodyH else math.min(bodyContent, math.max(72, bodyH))
	local panelH = chrome + scrollH

	refs.BodyLayout.FillDirection = if wide then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical
	refs.BodyLayout.VerticalAlignment = Enum.VerticalAlignment.Top
	refs.HeroFrame.Size = if wide then UDim2.fromOffset(heroW, heroH) else UDim2.new(1, 0, 0, heroH)
	refs.HeroFrame.ClipsDescendants = true
	fitHeroImage(refs.HeroImage)
	refs.ExampleUnit.Active = false
	refs.FragmentPortrait.Active = false
	refs.FragmentBadge.Active = false
	local heroCorner = refs.HeroFrame:FindFirstChildOfClass("UICorner")
	local imageCorner = refs.HeroImage:FindFirstChildOfClass("UICorner")
	if heroCorner ~= nil then
		heroCorner.CornerRadius = UDim.new(0, 14)
	end
	if imageCorner ~= nil then
		imageCorner.CornerRadius = UDim.new(0, 14)
	end
	if wide then
		refs.RightColumn.Size = UDim2.fromOffset(rightW, heroH)
		refs.InfoPanel.Position = UDim2.fromOffset(0, 0)
		refs.InfoPanel.Size = UDim2.fromOffset(rightW, infoView)
	else
		refs.RightColumn.Size = UDim2.new(1, 0, 0, guideH)
		refs.InfoPanel.Position = UDim2.fromOffset(0, 0)
		refs.InfoPanel.Size = UDim2.new(1, 0, 0, guideH)
	end
	local contentPad = refs.Content:FindFirstChildOfClass("UIPadding")
	if contentPad ~= nil then
		contentPad.PaddingTop = UDim.new(0, padTop)
		contentPad.PaddingBottom = UDim.new(0, padBottom)
	end
	local contentLayout = refs.Content:FindFirstChildOfClass("UIListLayout")
	if contentLayout ~= nil then
		contentLayout.Padding = UDim.new(0, gap)
		contentLayout.VerticalAlignment = Enum.VerticalAlignment.Top
	end
	refs.FooterNote.Size = UDim2.new(1, 0, 0, footerH)

	if refs.ResultPanel.Visible then
		local resultW, resultH = applyResultLayout(refs, availW, availH)
		panelW = resultW
		panelH = resultH
	end

	refs.Panel.AutomaticSize = Enum.AutomaticSize.None
	refs.Panel.ClipsDescendants = true
	refs.Scale.Scale = math.min(1, availW / math.max(1, panelW), availH / math.max(1, panelH))
	refs.Panel.AnchorPoint = Vector2.new(0.5, 0.5)
	refs.Panel.Size = UDim2.fromOffset(panelW, panelH)
	GachaRevealController.layout(refs.RevealPanel)
	local origin = gui.AbsolutePosition
	refs.Panel.Position = UDim2.fromOffset(
		safePosition.X - origin.X + safeSize.X * 0.5,
		safePosition.Y - origin.Y + safeSize.Y * 0.5
	)

	refs.Body.Size = UDim2.new(1, 0, 0, bodyContent)
	refs.BodyScroll.Size = UDim2.new(1, 0, 0, scrollH)
	refs.BodyScroll.CanvasPosition = Vector2.zero
	refs.BodyScroll.AutomaticCanvasSize = Enum.AutomaticSize.None
	refs.BodyScroll.CanvasSize = UDim2.fromOffset(0, bodyContent)
	refs.BodyScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	refs.BodyScroll.ScrollingEnabled = not wide and scrollH + 2 < bodyContent
	refs.BodyScroll.Active = true
	refs.BodyScroll.ClipsDescendants = refs.BodyScroll.ScrollingEnabled
	refs.InfoPanel.ClipsDescendants = true
	refs.InfoPanel.Active = false
	refs.InfoPanel.AutomaticCanvasSize = Enum.AutomaticSize.None
	refs.InfoPanel.ScrollingDirection = Enum.ScrollingDirection.Y
	refs.InfoPanel.ScrollingEnabled = false
	refs.InfoPanel.ScrollBarThickness = 0
	refs.InfoPanel.CanvasPosition = Vector2.zero
	refs.InfoPanel.CanvasSize = UDim2.fromOffset(0, infoView)
	local showOrnaments = cloudsReady and not compact
	refs.CloudLeft.Visible = showOrnaments
	refs.CloudRight.Visible = showOrnaments
	refs.GhostOrnament.Visible = ghostReady and not compact
	layoutOdds(refs)
	layoutGeneration += 1
	local generation = layoutGeneration
	local fitScale = refs.Scale
	local fitPanel = refs.Panel
	local fitGui = gui
	task.spawn(function()
		for _ = 1, 8 do
			RunService.Heartbeat:Wait()
			if generation ~= layoutGeneration then
				return
			end

			local cameraNow = Workspace.CurrentCamera
			local viewNow = if cameraNow ~= nil and cameraNow.ViewportSize.X > 0 and cameraNow.ViewportSize.Y > 0
				then cameraNow.ViewportSize
				else viewport
			local _, safeNow = readSafeRect(viewNow)
			local guiNow = fitGui.AbsoluteSize
			local limitW = math.min(viewNow.X, if safeNow.X > 0 then safeNow.X else viewNow.X) - margin
			local limitH = math.min(viewNow.Y, if safeNow.Y > 0 then safeNow.Y else viewNow.Y) - margin
			if guiNow.X > 20 then
				limitW = math.min(limitW, guiNow.X - margin)
			end
			if guiNow.Y > 20 then
				limitH = math.min(limitH, guiNow.Y - margin)
			end
			limitW = math.max(1, limitW)
			limitH = math.max(1, limitH)

			local width = fitPanel.AbsoluteSize.X
			local height = fitPanel.AbsoluteSize.Y
			if width < 2 or height < 2 then
				continue
			end
			if width <= limitW + 1 and height <= limitH + 1 then
				layoutOdds(refs)
				return
			end

			local factor = math.min(limitW / width, limitH / height)
			fitScale.Scale = math.max(0.45, fitScale.Scale * factor)
		end
		if generation == layoutGeneration then
			layoutOdds(refs)
		end
	end)
end

local unbindScreen: (() -> ())? = nil
local unbindData: (() -> ())? = nil
local viewportConnection: RBXScriptConnection? = nil
local cameraConnection: RBXScriptConnection? = nil

local function bind(refs: GachaRefs)
	applyStaticImages(refs)
	applyStaticText(refs)
	refs.ResultPanel.Visible = false
	refs.RevealPanel.Visible = false
	refs.OddsPanel.Visible = false
	refs.ScreenGui.Enabled = GuiController.getCurrent() == "Gacha"
	GachaRevealController.bind(refs.RevealPanel)

	refs.CloseButton.Activated:Connect(function()
		GuiController.showMainDeck()
	end)
	refs.OddsClose.Activated:Connect(function()
		refs.OddsPanel.Visible = false
		refresh(refs)
	end)
	local function closeResults()
		if isBusy or isRevealing then
			return
		end
		local shownIds = rewardBatchIds
		rewardBatchIds = nil
		hideResults(refs)
		statusOverride = nil
		if shownIds ~= nil then
			ackRewardReveal(shownIds)
			finishRewardBatch(refs)
			return
		end
		refresh(refs)
		layout(refs)
		task.defer(tryPresentRewardReveal)
		nudgePassPopup()
	end
	refs.ResultConfirm.Activated:Connect(closeResults)
	refs.ResultClose.Activated:Connect(closeResults)
	refs.ResultAgain.Activated:Connect(function()
		requestSummon(pendingPullCount, true)
	end)
	refs.ResultScroll.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			skipReveal(resultCards(refs.ResultList))
		end
	end)
	refs.OddsButton.Activated:Connect(function()
		if isBusy or isRevealing or refs.ResultPanel.Visible or refs.RevealPanel.Visible or PlayerDataController.get() == nil then
			return
		end

		showOdds(refs, PlayerDataController.get())
		refresh(refs)
	end)
	refs.PullOnce.Button.Activated:Connect(function()
		requestSummon(1)
	end)
	refs.PullTen.Button.Activated:Connect(function()
		requestSummon(10)
	end)

	if unbindScreen ~= nil then
		unbindScreen()
	end
	if unbindData ~= nil then
		unbindData()
	end
	if viewportConnection ~= nil then
		viewportConnection:Disconnect()
		viewportConnection = nil
	end
	if cameraConnection ~= nil then
		cameraConnection:Disconnect()
		cameraConnection = nil
	end

	unbindScreen = GuiController.onChanged(function(current)
		if current ~= "Gacha" then
			if rewardBatchIds ~= nil then
				rewardDismissed = true
				rewardBatchIds = nil
				pendingResults = nil
				resultRewardsSynced = false
				rewardOpenedFromOtherScreen = false
			end
			if isRevealing then
				presentationId += 1
				isRevealing = false
				GachaRevealController.cancel()
			end
			nudgePassPopup()
			return
		end

		layout(refs)
		if pendingResults ~= nil and not isRevealing then
			showResults(refs, pendingResults)
		elseif pendingResults == nil then
			refs.ResultPanel.Visible = false
			refs.OddsPanel.Visible = false
			refs.RevealPanel.Visible = false
		end
		refresh(refs)
	end)

	unbindData = PlayerDataController.onChanged(function()
		if uiRefs ~= nil then
			refresh(uiRefs)
			if uiRefs.ResultPanel.Visible and pendingResults ~= nil then
				syncResultLevelBadges(uiRefs)
			end
		end
		tryPresentRewardReveal()
	end)

	local function bindViewport(camera: Camera)
		if viewportConnection ~= nil then
			viewportConnection:Disconnect()
		end
		viewportConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			layout(refs)
		end)
	end
	if Workspace.CurrentCamera ~= nil then
		bindViewport(Workspace.CurrentCamera)
	end
	cameraConnection = Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		local nextCamera = Workspace.CurrentCamera
		if nextCamera ~= nil then
			bindViewport(nextCamera)
		end
		layout(refs)
	end)
	local lastScreenSize = refs.ScreenGui.AbsoluteSize
	refs.ScreenGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		local size = refs.ScreenGui.AbsoluteSize
		if math.abs(size.X - lastScreenSize.X) < 2 and math.abs(size.Y - lastScreenSize.Y) < 2 then
			return
		end
		lastScreenSize = size
		layout(refs)
	end)

	refresh(refs)
	layout(refs)
	task.defer(function()
		if uiRefs ~= nil then
			layout(uiRefs)
		end
	end)
end

local function firstPlayableUnit(grade: Enums.Grade): number?
	for _, unitId in UnitData.getAllUnitIds() do
		local unit = UnitData.getUnit(unitId)
		if unit ~= nil and unit.Grade == grade and unit.GachaCondition ~= Enums.GachaCondition.Never then
			return unitId
		end
	end
	return nil
end

function GachaSummonUIController.previewStudioReveal(): (boolean, string)
	if not RunService:IsStudio() then
		return false, "Studio 에서만 미리볼 수 있습니다."
	end

	local refs = uiRefs
	if refs == nil then
		return false, "소환 화면이 아직 준비되지 않았습니다."
	end
	if isBusy or isRevealing then
		return false, "소환 처리 중에는 미리보기를 열 수 없습니다."
	end

	local commonId = firstPlayableUnit(Enums.Grade.Common)
	local rareId = firstPlayableUnit(Enums.Grade.Rare)
	local epicId = firstPlayableUnit(Enums.Grade.Epic)
	if commonId == nil or rareId == nil or epicId == nil then
		return false, "미리보기에 쓸 유닛이 없습니다."
	end

	GuiController.showGacha()
	presentationId += 1
	local id = presentationId
	isRevealing = true
	refs.ResultPanel.Visible = false
	refs.OddsPanel.Visible = false
	refresh(refs)
	layout(refs)
	GachaRevealController.start(refs.RevealPanel, {
		{ UnitId = commonId, Grade = Enums.Grade.Common },
		{ UnitId = rareId, Grade = Enums.Grade.Rare },
		{ UnitId = epicId, Grade = Enums.Grade.Epic },
		{ UnitId = commonId, Grade = Enums.Grade.Common },
		{ UnitId = epicId, Grade = Enums.Grade.Legendary },
	}, function()
		if id ~= presentationId then
			return
		end
		local current = uiRefs
		if current == nil then
			isRevealing = false
			return
		end
		current.RevealPanel.Visible = false
		if pendingResults ~= nil then
			showResults(current, pendingResults)
		end
		isRevealing = false
		refresh(current)
		layout(current)
	end)
	layout(refs)
	return true, "지급 없이 Common → Rare → Epic → Common → Legendary 연출을 재생합니다."
end

function GachaSummonUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true
	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end

		local playerGui = player:WaitForChild("PlayerGui")
		local screenGui = playerGui:WaitForChild("GachaSummonGui", 30)
		if screenGui == nil or not screenGui:IsA("ScreenGui") then
			warn("[GachaSummonUIController] GachaSummonGui ScreenGui 를 찾지 못했습니다.")
			return
		end

		local refs = readRefs(screenGui)
		if refs == nil then
			return
		end

		uiRefs = refs
		bind(refs)
		local dialogue = require(Controllers:WaitForChild("DialoguePresenterController"))
		dialogue.onIdle(tryPresentRewardReveal)
		tryPresentRewardReveal()
		if releaseScreenWatch ~= nil then
			releaseScreenWatch()
		end
		local playerGui = screenGui.Parent
		local destroying = screenGui.Destroying:Connect(function()
			if uiRefs == nil or uiRefs.ScreenGui ~= screenGui then
				return
			end
			presentationId += 1
			isRevealing = false
			GachaRevealController.cancel()
			uiRefs = nil
		end)
		local added: RBXScriptConnection? = nil
		if playerGui ~= nil then
			added = playerGui.ChildAdded:Connect(function(child)
				if child.Name ~= "GachaSummonGui" or not child:IsA("ScreenGui") or child == screenGui then
					return
				end
				task.defer(function()
					if not child:IsDescendantOf(game) then
						return
					end
					local nextRefs = readRefs(child)
					if nextRefs == nil then
						return
					end
					uiRefs = nextRefs
					bind(nextRefs)
					if pendingResults ~= nil and not isRevealing and GuiController.getCurrent() == "Gacha" then
						showResults(nextRefs, pendingResults)
						refresh(nextRefs)
						layout(nextRefs)
					end
				end)
			end)
		end
		releaseScreenWatch = function()
			destroying:Disconnect()
			if added ~= nil then
				added:Disconnect()
			end
		end
		Localization.onChanged(function()
			local current = uiRefs
			if current == nil then
				return
			end
			applyStaticText(current)
			refresh(current)
		end)
		task.spawn(function()
			Localization.preloadAsync()
			if uiRefs ~= nil then
				applyStaticText(uiRefs)
				refresh(uiRefs)
			end
		end)
	end)
end

function GachaSummonUIController.isPresentationBusy(): boolean
	if isBusy or isRevealing then
		return true
	end
	local refs = uiRefs
	if refs == nil or not refs.ScreenGui.Enabled then
		return false
	end
	return refs.ResultPanel.Visible or refs.RevealPanel.Visible or refs.OddsPanel.Visible
end

function GachaSummonUIController.getPullOnceButton(): TextButton?
	if GachaSummonUIController.isPresentationBusy() then
		return nil
	end
	local refs = uiRefs
	if refs == nil then
		return nil
	end
	local button = refs.PullOnce.Button
	local gui = button:FindFirstAncestorOfClass("ScreenGui")
	if gui == nil or not gui.Enabled or not button.Visible then
		return nil
	end
	return button
end

return GachaSummonUIController
