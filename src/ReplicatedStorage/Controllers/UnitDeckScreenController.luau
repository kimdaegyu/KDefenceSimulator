--!strict
--[[
	UnitDeckScreenController (Client)
	역할: 유닛·덱 화면(UnitDeckGui)을 만들고 안전 영역 크기에 맞춰 배율을 적용합니다.
	      컬렉션 카드와 장착 슬롯에는 공용 UnitTemplate 을 복제해 넣고, PlayerData 로 표시를 갱신합니다.
	      필터·정렬·골드 구매·레벨업·장착 요청은 DeckRemotes 와 DeckService 검증 규칙을 그대로 사용합니다.
	      미보유 RobuxPurchase 유닛의 왼쪽 버튼은 ShopData 의 유닛 상품으로 Roblox 구매창을 엽니다.
	      가격은 DeveloperProductPrice 에서만 읽고, 지급은 구매창 완료가 아니라 서버 영수증이 반영합니다.
	      화면 안에서 일반·나이트, 레이드, 속성 던전 덱을 바꿀 수 있습니다. 닫으면 연 곳으로 돌아갑니다.
	      속성 던전 편집 중 Sort:None 이면 그 던전에 상성 우위인 속성 유닛을 앞에 둡니다.
	      장착된 유닛을 고르면 해당 슬롯이 선택이 유지되는 동안 계속 흔들립니다.
	      덱이 가득 차 교체할 때는 고를 수 있는 슬롯이 계속 흔들리고 안내 문구가 나옵니다.
	      장착이 서버에서 확인되면 포트레이트가 슬롯으로 이동하고, 목록에는 장착 배지가 붙습니다.
	      유닛 레벨업이 서버에 반영되면 LevelUP 버튼 위에 타워 티어 진행도를 짧게 띄웁니다.
	      레벨업을 한 번도 하지 않았고 Epic 을 올릴 골드가 있으면 LevelUP 버튼을 화살표로 가리킵니다.
	      GuiController.showDeck() 이 이 화면을 엽니다.
]]

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local GradeData = require(Data:WaitForChild("GradeData"))
local ShopData = require(Data:WaitForChild("ShopData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local AreaData = require(Data:WaitForChild("AreaData"))
local ElementDungeonDecks = require(Shared:WaitForChild("ElementDungeonDecks"))
local RaidDeck = require(Shared:WaitForChild("RaidDeck"))
local ElementRules = require(Util:WaitForChild("ElementRules"))
local ElementInfoBridge = require(Controllers:WaitForChild("ElementInfoBridge"))
local DeveloperProductPrice = require(Controllers:WaitForChild("DeveloperProductPrice"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local UnitDeckGuiBuilder = require(Controllers:WaitForChild("UnitDeckGuiBuilder"))
local UnitDeckGuiLayout = require(Controllers:WaitForChild("UnitDeckGuiLayout"))
local UnitDeckEquipCue = require(Controllers:WaitForChild("UnitDeckEquipCue"))
local UnitDeckLevelUpCue = require(Controllers:WaitForChild("UnitDeckLevelUpCue"))
local UnitDeckLevelSupport = require(Controllers:WaitForChild("UnitDeckLevelSupport"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local DeckDataUtil = require(Util:WaitForChild("DeckDataUtil"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local DeckScreenState = require(Util:WaitForChild("DeckScreenState"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local StatUtil = require(Util:WaitForChild("StatUtil"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitPortraitUtil = require(Util:WaitForChild("UnitPortraitUtil"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))

type UnitDeckGuiRefs = UnitDeckGuiBuilder.UnitDeckGuiRefs
type CollectionCardRefs = UnitDeckGuiBuilder.CollectionCardRefs
type PlayerData = PlayerDataSchema.PlayerData
type UnitCardRefs = UnitTemplateUtil.UnitCardRefs
type UpgradeView = DeckScreenState.UpgradeView
type FilterName = DeckScreenState.FilterName
type SortMode = "None" | "Level" | "Grade" | "Dps" | "Hp"

type CollectionEntry = {
	UnitId: number,
	Card: CollectionCardRefs,
	UnitCard: UnitCardRefs,
}

type DeckSlotState = {
	UnitId: number,
	UnitCard: UnitCardRefs?,
}

local CONTEXT_NAME = "UnitDeckScreenController"
local LOCKED_TRANSPARENCY = 0.55
local ACTION_TIMEOUT_SECONDS = 1.8
local FILTER_ORDER: { FilterName } = { "All", "Owned", "Equipped" }
local SORT_ORDER: { SortMode } = { "Level", "None", "Grade", "Dps", "Hp" }
-- GradeDataSheet.MaxLevel 은 전 등급이 같아서 정렬 키로 쓸 수 없습니다.
local GRADE_SORT_RANK: { [string]: number } = {
	[Enums.Grade.Common] = 1,
	[Enums.Grade.Rare] = 2,
	[Enums.Grade.Epic] = 3,
	[Enums.Grade.Legendary] = 4,
	[Enums.Grade.Champion] = 5,
}
local REMOTE_FOLDER_NAME = "DeckRemotes"

local COLOR = ColorConstants.Hud
local MINT_COLOR = COLOR.Cost
local READY_COLOR = COLOR.Ready
local PURPLE_COLOR = COLOR.TrayStroke
local GOLD_COLOR = Color3.fromRGB(255, 214, 74)
local INK_COLOR = Color3.fromRGB(22, 18, 36)
local DISABLED_BUTTON_COLOR = COLOR.CostLocked
local DISABLED_TEXT_COLOR = COLOR.TextMuted
local INSUFFICIENT_TEXT_COLOR = COLOR.ResultLose
local ADD_VALUE_HEX = "#62EAD4"

local UnitDeckScreenController = {}

local refs: UnitDeckGuiRefs? = nil
local unitTemplate: Frame? = nil
local collectionEntries: { CollectionEntry } = {}
local deckSlotStates: { DeckSlotState } = {}
local selectedUnitId: number? = nil
local portraitUnitId: number? = nil
local listFilter: FilterName = "All"
local sortMode: SortMode = "Level"
-- LevelUP 직후의 목록 순서. 정렬·필터를 바꾸기 전까지 이 순서를 유지합니다.
local pinnedOrder: { [number]: number }? = nil
local pickUnitId: number? = nil
local actionPending = false
local actionToken = 0
local actionSnapshot = ""
local saveFailed = false
local editingAreaId: number? = nil
local openedFrom: "Main" | "Raid" | "Element" = "Main"
local deckMenu: ScrollingFrame? = nil
local deckMenuCatcher: TextButton? = nil
local openDeckMenu: (UnitDeckGuiRefs, Player) -> ()
local closeDeckMenu: () -> ()
-- 레이드 덱에서 시트에 없거나 보유하지 않은 유닛이 남은 칸 수입니다.
local raidInvalidCount = 0
local saveListeners: { () -> () } = {}
local isInitialized = false
local lastLayoutReport = ""
local damageHelpOpen = false
local helpKind: "Damage" | "Attack"? = nil
local helpAnchor: GuiObject? = nil
local placeDamageHelp: (UnitDeckGuiRefs, number?) -> ()
local syncAttackTypeButton: (UnitDeckGuiRefs) -> ()
type RobuxPrompt = {
	UnitId: number,
	ProductId: number,
}

-- 열려 있는 Roblox 구매창. 닫히기 전에는 다시 열지 않습니다.
local robuxPrompt: RobuxPrompt? = nil
-- 결제가 끝난 뒤 서버 보유 데이터가 오기 전까지 같은 유닛의 재구매를 막습니다.
local robuxAwaiting: { [number]: boolean } = {}

local portraitExpanded = false
local portraitTween: Tween? = nil
local portraitIconTween: Tween? = nil
local portraitTweenToken = 0
local PORTRAIT_TWEEN = TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local afterLayout: (UnitDeckGuiRefs) -> () = function(_ui: UnitDeckGuiRefs) end

local function isRaidEdit(): boolean
	return editingAreaId ~= nil and RaidDeck.isRaidArea(editingAreaId)
end

local function isElementEdit(): boolean
	return editingAreaId ~= nil and ElementDungeonDecks.isElementArea(editingAreaId)
end

local function activeDeck(data: PlayerData): PlayerDataSchema.DeckData
	if editingAreaId ~= nil then
		if RaidDeck.isRaidArea(editingAreaId) then
			return RaidDeck.get(data)
		end
		return ElementDungeonDecks.get(data, editingAreaId)
	end
	return data.Deck
end

local function notifySaveListeners()
	for _, listener in table.clone(saveListeners) do
		task.spawn(listener)
	end
end

local function textOrEmpty(key: string, player: Player, args: Localization.TextArgs?): string
	local value = Localization.getTextAsync(key, player, args)
	if value == key then
		return ""
	end
	return value
end

local function elementName(areaId: number, player: Player): string
	local area = AreaData.getArea(areaId)
	if area ~= nil and RaidDeck.isRaidArea(areaId) then
		return textOrEmpty(area.NameKey, player)
	end
	local element = if area ~= nil then area.Element else nil
	if element == nil then
		return ""
	end
	return textOrEmpty(`Element.{element}.Name`, player)
end

local function applyLayout()
	local ui = refs
	if ui == nil then
		return
	end
	local safeSize = ui.SafeRoot.AbsoluteSize
	if safeSize.X < 1 or safeSize.Y < 1 then
		return
	end
	local result = UnitDeckGuiLayout.compute(safeSize.X, safeSize.Y)
	UnitDeckGuiLayout.apply({
		PanelScale = ui.PanelScale,
		Panel = ui.Panel,
		Body = ui.Body,
		LeftColumn = ui.LeftColumn,
		RightColumn = ui.RightColumn,
		Collection = ui.Collection,
		PortraitPanel = ui.PortraitPanel,
	}, result)
	afterLayout(ui)
	if damageHelpOpen then
		task.defer(function()
			if damageHelpOpen and refs == ui then
				placeDamageHelp(ui)
			end
		end)
	end
	local layoutData = PlayerDataController.get()
	if layoutData ~= nil then
		UnitDeckLevelUpCue.syncArrow(ui, layoutData, selectedUnitId)
	end

	if RunService:IsStudio() then
		local report = string.format(
			"safe %dx%d, scale %.3f, design height %d, collection %d, portrait %d",
			math.floor(safeSize.X),
			math.floor(safeSize.Y),
			result.Scale,
			result.Height,
			UnitDeckGuiLayout.collectionHeight(result.Height),
			UnitDeckGuiLayout.portraitHeight(result.Height)
		)
		if report ~= lastLayoutReport then
			lastLayoutReport = report
			print(`[{CONTEXT_NAME}] {report}`)
		end
	end
end

local function applyStaticText(ui: UnitDeckGuiRefs, player: Player)
	local keys = LocalizationKeys.UI.Deck
	ui.TitleLabel.Text = textOrEmpty(keys.Title, player)
	ui.FilterButtons[1].Text = textOrEmpty(keys.FilterAll, player)
	ui.FilterButtons[2].Text = textOrEmpty(keys.FilterOwned, player)
	ui.FilterButtons[3].Text = textOrEmpty(keys.FilterEquipped, player)
end

local function sortName(mode: SortMode, player: Player): string
	local keys = LocalizationKeys.UI.Deck
	if mode == "Level" then
		return textOrEmpty(keys.SortLevel, player)
	end
	if mode == "Grade" then
		return textOrEmpty(keys.SortGrade, player)
	end
	if mode == "Dps" then
		return textOrEmpty(keys.SortDps, player)
	end
	if mode == "Hp" then
		return textOrEmpty(keys.SortHp, player)
	end
	return textOrEmpty(keys.SortNone, player)
end

local function headerButton(parent: Instance, name: string): TextButton
	local existing = parent:FindFirstChild(name)
	if existing ~= nil and existing:IsA("TextButton") then
		return existing
	end
	local button = Instance.new("TextButton")
	button.Name = name
	button.AutoLocalize = false
	button.AutoButtonColor = false
	button.BorderSizePixel = 0
	button.BackgroundColor3 = Color3.fromRGB(41, 33, 58)
	button.TextColor3 = COLOR.Text
	button.Font = Enum.Font.GothamBold
	button.TextSize = 12
	button.TextTruncate = Enum.TextTruncate.AtEnd
	button.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = button
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = COLOR.TrayStroke
	stroke.Thickness = 1
	stroke.Parent = button
	return button
end

local function headerNotice(parent: Instance): TextLabel
	local existing = parent:FindFirstChild("DeckNotice")
	if existing ~= nil and existing:IsA("TextLabel") then
		existing.TextTruncate = Enum.TextTruncate.None
		existing.TextScaled = true
		existing.TextWrapped = true
		if existing:FindFirstChildOfClass("UITextSizeConstraint") == nil then
			local constraint = Instance.new("UITextSizeConstraint")
			constraint.MaxTextSize = 12
			constraint.MinTextSize = 8
			constraint.Parent = existing
		end
		return existing
	end
	local notice = Instance.new("TextLabel")
	notice.Name = "DeckNotice"
	notice.BackgroundTransparency = 1
	notice.Font = Enum.Font.GothamBold
	notice.TextSize = 12
	notice.TextXAlignment = Enum.TextXAlignment.Left
	notice.TextYAlignment = Enum.TextYAlignment.Center
	notice.TextTruncate = Enum.TextTruncate.None
	notice.TextScaled = true
	notice.TextWrapped = true
	notice.AutoLocalize = false
	notice.Parent = parent
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = 12
	constraint.MinTextSize = 8
	constraint.Parent = notice
	return notice
end

local function textWidth(text: string): number
	return math.ceil(TextService:GetTextSize(text, 12, Enum.Font.GothamBold, Vector2.new(400, 30)).X)
end

local function layoutDeckHeader(ui: UnitDeckGuiRefs, player: Player, noticeText: string, noticeColor: Color3)
	local block = ui.DeckLabel.Parent
	if block == nil or not block:IsA("GuiObject") then
		return
	end
	local rowHeight = math.max(ui.DeckLabel.Size.Y.Offset, 22)
	local gap = 6
	local edge = 2
	local countWidth = 92
	local selectText = textOrEmpty(LocalizationKeys.UI.Deck.SelectDeck, player)
	local selectWidth = math.max(64, textWidth(selectText) + 16)
	local preset = block:FindFirstChild("RaidPresetButton")
	local presetButton = if preset ~= nil and preset:IsA("TextButton") then preset else nil
	local presetVisible = presetButton ~= nil and presetButton.Visible
	local presetWidth = if presetVisible and presetButton ~= nil then math.max(64, textWidth(presetButton.Text) + 16) else 0
	local blockWidth = math.max(block.Size.X.Offset, 1)
	if presetWidth > 0 then
		local maxPreset = blockWidth - edge * 2 - countWidth - gap * 2 - 64
		presetWidth = math.min(presetWidth, math.max(64, maxPreset))
	end
	-- 오른쪽 끝은 평균 레벨, 그 왼쪽은 불러오기입니다. 덱 선택 버튼은 그 왼쪽에서 끝납니다.
	local selectRightMax = blockWidth - edge - countWidth - gap - if presetWidth > 0 then presetWidth + gap else 0
	local nameWidth = math.min(160, textWidth(ui.DeckLabel.Text) + 8)
	local selectX = edge + if nameWidth > 0 then nameWidth + gap else 0
	if selectX + selectWidth > selectRightMax then
		nameWidth = math.max(0, selectRightMax - selectWidth - gap - edge)
		selectX = edge + if nameWidth > 0 then nameWidth + gap else 0
	end
	if selectX + selectWidth > selectRightMax then
		selectWidth = math.max(1, selectRightMax - selectX)
	end
	local noticeX = selectX + selectWidth + gap
	local noticeWidth = math.max(0, selectRightMax - noticeX)
	if noticeText ~= "" then
		local wanted = math.min(textWidth(noticeText) + 8, math.floor(blockWidth * 0.62))
		local need = wanted - noticeWidth
		if need > 0 and nameWidth > 28 then
			local take = math.min(need, nameWidth - 28)
			nameWidth -= take
			selectX = edge + if nameWidth > 0 then nameWidth + gap else 0
		end
		noticeX = selectX + selectWidth + gap
		noticeWidth = math.max(0, selectRightMax - noticeX)
	end
	if noticeText ~= "" and noticeWidth < 48 and nameWidth > 0 then
		local given = math.min(nameWidth, 48 - noticeWidth)
		nameWidth -= given
		selectX = edge + if nameWidth > 0 then nameWidth + gap else 0
		noticeX = selectX + selectWidth + gap
		noticeWidth = math.max(0, selectRightMax - noticeX)
	end
	ui.DeckLabel.Position = UDim2.fromOffset(edge, 0)
	ui.DeckLabel.Size = UDim2.fromOffset(nameWidth, rowHeight)
	local selectButton = headerButton(block, "DeckSelectButton")
	selectButton.Text = selectText
	selectButton.Size = UDim2.fromOffset(selectWidth, rowHeight)
	selectButton.Position = UDim2.fromOffset(selectX, 0)
	if selectButton:GetAttribute("DeckSelectBound") ~= true then
		selectButton:SetAttribute("DeckSelectBound", true)
		selectButton.Activated:Connect(function()
			local currentPlayer = Players.LocalPlayer
			if currentPlayer ~= nil then
				openDeckMenu(ui, currentPlayer)
			end
		end)
	end
	ui.DeckCount.AnchorPoint = Vector2.new(1, 0)
	ui.DeckCount.Position = UDim2.new(1, -edge, 0, 0)
	ui.DeckCount.Size = UDim2.fromOffset(countWidth, rowHeight)
	if presetButton ~= nil then
		presetButton.TextScaled = false
		presetButton.TextSize = 12
		presetButton.TextTruncate = Enum.TextTruncate.AtEnd
		presetButton.Size = UDim2.fromOffset(if presetWidth > 0 then presetWidth else 112, rowHeight)
		presetButton.Position = UDim2.fromOffset(blockWidth - edge - countWidth - gap - presetButton.Size.X.Offset, 0)
	end
	local notice = headerNotice(block)
	notice.Text = noticeText
	notice.TextColor3 = noticeColor
	notice.Visible = noticeText ~= "" and noticeWidth > 0
	notice.Position = UDim2.fromOffset(noticeX, 0)
	notice.Size = UDim2.fromOffset(noticeWidth, rowHeight)
end

local function renderControls(ui: UnitDeckGuiRefs, player: Player)
	for index, button in ui.FilterButtons do
		local selected = FILTER_ORDER[index] == listFilter
		button.BackgroundColor3 = if selected then MINT_COLOR else Color3.fromRGB(41, 33, 58)
		if selected then
			MintTextStyle.apply(button)
		else
			button.TextColor3 = COLOR.Text
			MintTextStyle.showOnDark(button)
		end
	end
	ui.SortButton.Text = textOrEmpty(LocalizationKeys.UI.Deck.SortLabel, player, {
		sort = sortName(sortMode, player),
	})
	local keys = LocalizationKeys.UI.Deck
	local dungeonKeys = LocalizationKeys.UI.ElementDungeon
	local areaId = editingAreaId
	local deckName = textOrEmpty(keys.NormalNight, player)
	if areaId ~= nil and RaidDeck.isRaidArea(areaId) then
		deckName = textOrEmpty(keys.RaidDeck, player)
	elseif areaId ~= nil then
		deckName = textOrEmpty(keys.ElementDeck, player, { name = elementName(areaId, player) })
	end
	ui.DeckLabel.Text = deckName
	ui.DeckLabel.TextColor3 = COLOR.Text
	local notice = ""
	local noticeColor = COLOR.Text
	if saveFailed then
		notice = textOrEmpty(dungeonKeys.SaveFailed, player)
	elseif pickUnitId ~= nil then
		notice = textOrEmpty(keys.PickSlot, player)
		noticeColor = MINT_COLOR
	elseif isRaidEdit() and raidInvalidCount > 0 then
		notice = textOrEmpty(LocalizationKeys.UI.RaidParty.DeckNeedsFix, player)
		noticeColor = INSUFFICIENT_TEXT_COLOR
	end
	layoutDeckHeader(ui, player, notice, noticeColor)
	if areaId ~= nil and not RaidDeck.isRaidArea(areaId) then
		ui.TitleLabel.Text = textOrEmpty(dungeonKeys.EditTitle, player, { name = elementName(areaId, player) })
	else
		ui.TitleLabel.Text = textOrEmpty(keys.Title, player)
	end
end

local function applyIcon(image: ImageLabel, itemId: number?)
	if itemId == nil then
		ItemIconUtil.clear(image)
		image.ImageTransparency = 1
		return
	end
	local applied = ItemIconUtil.apply(image, itemId)
	image.ImageTransparency = if applied then 0 else 1
	image.ScaleType = Enum.ScaleType.Fit
end

local function formatStatNumber(value: number): string
	if value == math.floor(value) then
		return CurrencyUtil.format(value)
	end
	return string.format("%.1f", value)
end

local function withAddValue(current: number, nextValue: number?): string
	local text = formatStatNumber(current)
	if nextValue == nil or nextValue <= current then
		return text
	end
	return `{text} <font color="{ADD_VALUE_HEX}">+{formatStatNumber(nextValue - current)}</font>`
end

local function getRecordLevel(data: PlayerData, unitId: number): number?
	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	if record == nil then
		return nil
	end
	return record.Level
end

local function getOwnedFragments(data: PlayerData, unitId: number): number
	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	if record == nil then
		return 0
	end
	return math.max(math.floor(record.RemainingFragments), 0)
end

local function gradeSortRank(unitId: number): number
	local stats = UnitData.getUnit(unitId)
	local rank = if stats ~= nil then GRADE_SORT_RANK[stats.Grade] else nil
	return rank or 0
end

-- 상세 패널과 같은 전투 레벨입니다. 지원 중이면 적용 레벨, 미보유면 시작 레벨입니다.
local function displayedStatLevel(data: PlayerData, unitId: number): number
	local level = getRecordLevel(data, unitId)
	if level ~= nil then
		return UnitDeckLevelSupport.effectiveLevel(data, unitId)
	end
	return UnitData.getStartLevel(unitId)
end

local function combatSortValue(data: PlayerData, unitId: number, mode: "Dps" | "Hp"): number
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return 0
	end
	local resolved = StatUtil.resolveCombatStats(unitId, displayedStatLevel(data, unitId))
	local damage = if resolved ~= nil then resolved.Damage else stats.Damage
	local hp = if resolved ~= nil then resolved.Hp else stats.Hp
	-- 정렬 기준만 소환 마리 수를 곱합니다. 상세 패널에 보이는 숫자는 바꾸지 않습니다.
	local summonCount = math.max(1, math.floor(stats.SummonUnitCount))
	if mode == "Hp" then
		return hp * summonCount
	end
	local dps = if stats.MoveType == Enums.MoveType.Collision or stats.AttackSpeed <= 0 then damage else damage / stats.AttackSpeed
	-- DPS 정렬만 타워는 1/2, 충돌은 1/5 로 낮춘 뒤 마리 수를 곱합니다.
	if stats.AttackType == Enums.AttackType.Tower then
		dps *= 0.5
	end
	if stats.MoveType == Enums.MoveType.Collision then
		dps *= 0.2
	end
	return dps * summonCount
end

local function fragmentText(view: UpgradeView, player: Player, compact: boolean): string
	local separator = if compact then "/" else " / "
	if view.Status == "Unowned" then
		return if compact then "" else textOrEmpty(LocalizationKeys.UI.Deck.Unowned, player)
	end
	if view.Status == "MaxLevel" then
		return if compact
			then textOrEmpty(LocalizationKeys.UI.Deck.MaxShort, player)
			else textOrEmpty(LocalizationKeys.UI.Deck.MaxReached, player)
	end
	if view.OwnedFragments == nil then
		return ""
	end
	if view.RequiredFragments == nil then
		return tostring(view.OwnedFragments)
	end
	return `{view.OwnedFragments}{separator}{view.RequiredFragments}`
end

local function applyGauge(fill: Frame, view: UpgradeView)
	local ratio = view.GaugeRatio
	if view.Status == "MaxLevel" then
		ratio = 1
	end
	fill.Size = UDim2.fromScale(if ratio ~= nil then ratio else 0, 1)
	if view.Status == "MaxLevel" then
		fill.BackgroundColor3 = GOLD_COLOR
	elseif view.FragmentsReady then
		fill.BackgroundColor3 = READY_COLOR
	else
		fill.BackgroundColor3 = MINT_COLOR
	end
end

local function applyStatusIcon(image: ImageLabel, view: UpgradeView)
	image.Rotation = 0
	image.ImageColor3 = Color3.new(1, 1, 1)
	if view.Status == "Unowned" then
		applyIcon(image, UIIconIds.Lock)
	elseif view.Status == "MaxLevel" then
		applyIcon(image, UIIconIds.Crown)
	elseif view.Status == "CanLevelUp" then
		applyIcon(image, UIIconIds.ArrowDown)
		image.Rotation = 180
		image.ImageColor3 = READY_COLOR
	elseif view.FragmentsReady then
		applyIcon(image, UIIconIds.Check)
		image.ImageColor3 = READY_COLOR
	else
		applyIcon(image, nil)
	end
end

local function dimAttribute(card: UnitCardRefs, locked: boolean)
	local attribute = card.Frame:FindFirstChild("Attribute")
	if attribute == nil then
		return
	end
	local icon = attribute:FindFirstChild("ImageLabel")
	if icon == nil or not icon:IsA("ImageLabel") then
		return
	end
	if locked then
		icon.ImageTransparency = math.max(icon.ImageTransparency, LOCKED_TRANSPARENCY)
	elseif icon.Image ~= "" then
		icon.ImageTransparency = 0
	end
end

local function applyCardOwnership(card: UnitCardRefs, level: number?)
	if level ~= nil then
		UnitTemplateUtil.applyOwned(card, level)
		card.Frame.Active = false
		card.LevelText.Visible = true
		dimAttribute(card, false)
		return
	end
	UnitTemplateUtil.applyOwned(card, 1)
	card.Frame.Active = false
	card.LevelText.Text = ""
	card.LevelText.Visible = false
	card.PortraitImage.ImageTransparency = math.max(card.DefaultPortraitTransparency, LOCKED_TRANSPARENCY)
	card.EnergyIcon.ImageTransparency = math.max(card.DefaultEnergyIconTransparency, LOCKED_TRANSPARENCY)
	card.EnergyText.TextTransparency = 0.35
	dimAttribute(card, true)
	local stroke = card.Stroke
	if stroke ~= nil then
		stroke.Transparency = math.max(card.DefaultStrokeTransparency, LOCKED_TRANSPARENCY)
	end
end

local SLOT_OUTLINE_SCALE = 0.7

local function setHostStroke(stroke: UIStroke, selected: boolean)
	stroke.Color = if selected then MINT_COLOR else COLOR.CardIdleStroke
	stroke.Thickness = (if selected then 2 else 1) * SLOT_OUTLINE_SCALE
end

local function thinDeckSlotCardStroke(card: UnitCardRefs)
	local stroke = card.Stroke
	if stroke == nil then
		return
	end
	stroke.Thickness *= SLOT_OUTLINE_SCALE
	card.DefaultStrokeThickness *= SLOT_OUTLINE_SCALE
end

local function createUnitCard(host: Frame, template: Frame, unitId: number, level: number): UnitCardRefs?
	local unitCard = UnitTemplateUtil.createCard(host, template, unitId, level, {
		FillParent = true,
		Active = false,
		ShowLevel = true,
	})
	if unitCard == nil then
		warn(`[{CONTEXT_NAME}] 유닛 {unitId} 카드를 UnitTemplate 으로 만들지 못했습니다.`)
		return nil
	end
	UnitDeckGuiBuilder.applyTextStroke(unitCard.LevelText)
	return unitCard
end

local function capturePinnedOrder()
	local order: { [number]: number } = {}
	for _, entry in collectionEntries do
		if entry.Card.Button.Visible then
			order[entry.UnitId] = entry.Card.Button.LayoutOrder
		end
	end
	pinnedOrder = order
end

local function applyFilterAndSort(ui: UnitDeckGuiRefs, data: PlayerData)
	local visible: { CollectionEntry } = {}
	for _, entry in collectionEntries do
		local shown = DeckScreenState.matchesFilter(listFilter, data, entry.UnitId, activeDeck(data))
		entry.Card.Button.Visible = shown
		if shown then
			table.insert(visible, entry)
		end
	end
	local heldOrder = pinnedOrder
	local canLevelUp: { [number]: boolean } = {}
	local favoredElement: string? = nil
	if heldOrder == nil and sortMode == "None" then
		local areaId = editingAreaId
		if areaId ~= nil then
			local area = AreaData.getArea(areaId)
			local dungeonElement = if area ~= nil then area.Element else nil
			if dungeonElement ~= nil then
				-- 던전 속성을 이기는 유닛 속성입니다. 불은 물, 물은 전기, 전기는 땅, 자연은 불, 땅은 자연입니다.
				favoredElement = ElementRules.getImmuneTarget(dungeonElement)
			end
		end
		for _, entry in visible do
			canLevelUp[entry.UnitId] = DeckScreenState.getUpgradeView(data, entry.UnitId).Status == "CanLevelUp"
		end
	end
	local favoredUnit: { [number]: boolean } = {}
	if favoredElement ~= nil then
		for _, entry in visible do
			local stats = UnitData.getUnit(entry.UnitId)
			favoredUnit[entry.UnitId] = stats ~= nil and stats.ElementType == favoredElement
		end
	end
	local combatRank: { [number]: number } = {}
	if heldOrder == nil and (sortMode == "Dps" or sortMode == "Hp") then
		local mode = sortMode
		for _, entry in visible do
			combatRank[entry.UnitId] = combatSortValue(data, entry.UnitId, mode)
		end
	end
	table.sort(visible, function(a: CollectionEntry, b: CollectionEntry): boolean
		if heldOrder ~= nil then
			local orderA = heldOrder[a.UnitId]
			local orderB = heldOrder[b.UnitId]
			if orderA ~= nil and orderB ~= nil then
				if orderA ~= orderB then
					return orderA < orderB
				end
				return a.UnitId < b.UnitId
			end
			if orderA ~= nil or orderB ~= nil then
				return orderA ~= nil
			end
			return a.UnitId < b.UnitId
		end
		local levelA = if getRecordLevel(data, a.UnitId) ~= nil then UnitDeckLevelSupport.effectiveLevel(data, a.UnitId) else 0
		local levelB = if getRecordLevel(data, b.UnitId) ~= nil then UnitDeckLevelSupport.effectiveLevel(data, b.UnitId) else 0
		if sortMode == "None" then
			local favorA = favoredUnit[a.UnitId] == true
			local favorB = favoredUnit[b.UnitId] == true
			if favorA ~= favorB then
				return favorA
			end
			local upA = canLevelUp[a.UnitId] == true
			local upB = canLevelUp[b.UnitId] == true
			if upA ~= upB then
				return upA
			end
		elseif sortMode == "Grade" then
			local gradeA = gradeSortRank(a.UnitId)
			local gradeB = gradeSortRank(b.UnitId)
			if gradeA ~= gradeB then
				return gradeA > gradeB
			end
			if levelA ~= levelB then
				return levelA > levelB
			end
			local heldA = getOwnedFragments(data, a.UnitId)
			local heldB = getOwnedFragments(data, b.UnitId)
			if heldA ~= heldB then
				return heldA > heldB
			end
		elseif sortMode == "Level" and levelA ~= levelB then
			return levelA > levelB
		elseif sortMode == "Dps" or sortMode == "Hp" then
			local valueA = combatRank[a.UnitId] or 0
			local valueB = combatRank[b.UnitId] or 0
			if valueA ~= valueB then
				return valueA > valueB
			end
		end
		return a.UnitId < b.UnitId
	end)
	for order, entry in visible do
		entry.Card.Button.LayoutOrder = order
	end
	ui.Collection.CanvasSize = UDim2.fromOffset(0, UnitDeckGuiLayout.collectionCanvasHeight(#visible))
end

local function renderCollection(data: PlayerData, player: Player)
	for _, entry in collectionEntries do
		local view = DeckScreenState.getUpgradeView(data, entry.UnitId)
		local level = getRecordLevel(data, entry.UnitId)
		local shownLevel = if level ~= nil then UnitDeckLevelSupport.effectiveLevel(data, entry.UnitId) else nil
		applyCardOwnership(entry.UnitCard, shownLevel)
		if shownLevel ~= nil and data.Account.LevelSupportUnitId == entry.UnitId then
			entry.UnitCard.LevelText.TextColor3 = MINT_COLOR
		end
		local supportMark = entry.UnitCard.Frame:FindFirstChild("LevelSupportMark")
		if supportMark ~= nil then
			supportMark:Destroy()
		end
		entry.Card.CountLabel.Text = fragmentText(view, player, true)
		entry.Card.CountLabel.TextColor3 = if view.Status == "Unowned" then DISABLED_TEXT_COLOR else COLOR.Text
		local gaugeTrack = entry.Card.GaugeFill.Parent
		if gaugeTrack ~= nil and gaugeTrack:IsA("GuiObject") then
			gaugeTrack.Visible = view.Status ~= "Unowned"
		end
		entry.Card.FragmentIcon.ImageTransparency = if view.Status == "Unowned" then LOCKED_TRANSPARENCY else 0
		applyGauge(entry.Card.GaugeFill, view)
		applyStatusIcon(entry.Card.StatusIcon, view)
		setHostStroke(entry.Card.Stroke, entry.UnitId == selectedUnitId)
		UnitDeckEquipCue.applyBadge(entry.Card.SlotHost, DeckDataUtil.isUnitInDeck(activeDeck(data), entry.UnitId))
	end
end

-- 소환 에너지로 가중된 레벨 평균을 소수점 넷째 자리에서 반올림합니다. 끝의 0은 생략합니다.
local function formatDeckAverageLevel(weightedLevelSum: number, energySum: number): string
	if energySum <= 0 then
		return "Lv 0"
	end
	local milli = math.floor((weightedLevelSum * 2000 + energySum) / (energySum * 2))
	if milli % 1000 == 0 then
		return string.format("Lv %d", milli // 1000)
	end
	local text = string.format("%d.%03d", milli // 1000, milli % 1000)
	return "Lv " .. string.gsub(text, "0+$", "")
end

-- 슬롯 한가운데에 두고, 좌우는 외곽선 안쪽으로 띄웁니다.
local RAID_FIX_INSET = 4
local RAID_FIX_CORNER = 4

local function applyRaidSlotMark(slot: UnitDeckGuiBuilder.DeckSlotRefs, invalid: boolean)
	local mark = slot.Button:FindFirstChild("RaidFixMark")
	if not invalid then
		if mark ~= nil then
			mark:Destroy()
		end
		return
	end
	local label = if mark ~= nil and mark:IsA("TextLabel") then mark else nil
	if label == nil then
		if mark ~= nil then
			mark:Destroy()
		end
		local created = Instance.new("TextLabel")
		created.Name = "RaidFixMark"
		created.AutoLocalize = false
		created.BackgroundColor3 = INSUFFICIENT_TEXT_COLOR
		created.BackgroundTransparency = 0.1
		created.BorderSizePixel = 0
		created.TextColor3 = Color3.new(1, 1, 1)
		created.TextScaled = true
		created.Font = Enum.Font.GothamBold
		created.ZIndex = 20
		local badgeCorner = Instance.new("UICorner")
		badgeCorner.CornerRadius = UDim.new(0, RAID_FIX_CORNER)
		badgeCorner.Parent = created
		local badgePadding = Instance.new("UIPadding")
		badgePadding.PaddingLeft = UDim.new(0, 3)
		badgePadding.PaddingRight = UDim.new(0, 3)
		badgePadding.Parent = created
		created.Parent = slot.Button
		label = created
	end
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.Size = UDim2.new(1, -RAID_FIX_INSET * 2, 0.28, 0)
	local player = Players.LocalPlayer
	label.Text = if player ~= nil then textOrEmpty(LocalizationKeys.UI.RaidParty.SlotNeedsFix, player) else ""
end

local function renderDeckSlots(ui: UnitDeckGuiRefs, template: Frame, data: PlayerData)
	local weightedLevelSum = 0
	local energySum = 0
	local invalidSlots: { [number]: boolean } = {}
	if isRaidEdit() then
		for _, index in DeckRules.raidInvalidSlots(data) do
			invalidSlots[index] = true
		end
	end
	for slotIndex, slot in ui.DeckSlots do
		applyRaidSlotMark(slot, invalidSlots[slotIndex] == true)
		local unitId = DeckDataUtil.getSlotUnitId(activeDeck(data), slotIndex)
		if unitId > 0 then
			local level = getRecordLevel(data, unitId)
			local stats = UnitData.getUnit(unitId)
			local energy = if stats ~= nil then math.floor(stats.ReqEnergy) else 0
			if level ~= nil and energy > 0 then
				weightedLevelSum += UnitDeckLevelSupport.effectiveLevel(data, unitId) * energy
				energySum += energy
			end
		end
		local state = deckSlotStates[slotIndex]
		if state == nil then
			state = { UnitId = 0, UnitCard = nil }
			deckSlotStates[slotIndex] = state
		end
		if state.UnitId ~= unitId or state.UnitCard == nil or state.UnitCard.Frame.Parent == nil then
			UnitTemplateUtil.clearSlot(slot.SlotHost)
			local unitCard = if unitId > 0 then createUnitCard(slot.SlotHost, template, unitId, 1) else nil
			if unitCard ~= nil then
				thinDeckSlotCardStroke(unitCard)
			end
			state.UnitCard = unitCard
			state.UnitId = unitId
		end
		local unitCard = state.UnitCard
		if unitCard ~= nil then
			local ownedLevel = getRecordLevel(data, unitId)
			local shownLevel = if ownedLevel ~= nil then UnitDeckLevelSupport.effectiveLevel(data, unitId) else nil
			applyCardOwnership(unitCard, shownLevel)
			if shownLevel ~= nil and data.Account.LevelSupportUnitId == unitId then
				unitCard.LevelText.TextColor3 = MINT_COLOR
			end
			local supportMark = unitCard.Frame:FindFirstChild("LevelSupportMark")
			if supportMark ~= nil then
				supportMark:Destroy()
			end
			unitCard.Frame.Visible = UnitDeckEquipCue.concealedSlot() ~= slotIndex
		end
		setHostStroke(slot.Stroke, false)
	end
	ui.DeckCount.Text = formatDeckAverageLevel(weightedLevelSum, energySum)
end

local function applyExpandedArt(ui: UnitDeckGuiRefs, unitId: number)
	local image = ui.PortraitExpandedImage
	UnitPortraitUtil.clear(image)
	image.ImageTransparency = 1
	local applied = UnitPortraitUtil.apply(image, unitId)
	image.ScaleType = Enum.ScaleType.Stretch
	image.ImageTransparency = if applied then 0 else 1
end

local function applyPortrait(ui: UnitDeckGuiRefs, unitId: number)
	if portraitUnitId == unitId then
		return
	end
	portraitUnitId = unitId
	local portrait = ui.PortraitImage
	UnitPortraitUtil.clear(portrait)
	portrait.ImageTransparency = 1
	applyExpandedArt(ui, unitId)
	local applied = UnitPortraitUtil.apply(portrait, unitId)
	if not applied then
		applied = UnitIconUtil.apply(portrait, unitId)
	end
	if not applied then
		UnitPortraitUtil.clear(portrait)
	end
	portrait.ScaleType = Enum.ScaleType.Fit
	portrait.ImageTransparency = if applied then 0 else 1
end

local function syncExpandedChrome(ui: UnitDeckGuiRefs)
	ui.PortraitExpandedName.Text = ui.NameLabel.Text
	ui.PortraitExpandedName.TextColor3 = ui.NameLabel.TextColor3
	ui.PortraitExpandedLevel.Text = ui.LevelLabel.Text
	ui.PortraitExpandedLevel.TextColor3 = ui.LevelLabel.TextColor3
	ui.PortraitExpandedGrade.Text = ui.GradeLabel.Text
	ui.PortraitExpandedGrade.TextColor3 = ui.GradeLabel.TextColor3
	ui.PortraitExpandedStroke.Color = ui.PortraitStroke.Color
end

local function formatSpeed(value: number): string?
	if value ~= value or value == math.huge or value == -math.huge then
		return nil
	end
	if value == math.floor(value) then
		return tostring(math.floor(value))
	end
	return tostring(value)
end

local function deckText(key: string, player: Player, fallback: string, args: Localization.TextArgs?): string
	local value = textOrEmpty(key, player, args)
	if value == "" then
		if args == nil then
			return fallback
		end
		local filled = fallback
		for name, arg in args do
			filled = string.gsub(filled, `{` .. name .. `}`, tostring(arg))
		end
		return filled
	end
	return value
end

local function collisionStyleCopy(): { NameKey: string, NameFallback: string, HelpKey: string, HelpFallback: string }
	local keys = LocalizationKeys.UI.Deck
	return {
		NameKey = keys.CollisionDamage,
		NameFallback = "Collision",
		HelpKey = keys.CollisionDamageHelp,
		HelpFallback = "Collision: Charges once and damages enemies around the target.",
	}
end

local function damageStyleCopy(damageType: Enums.DamageType): { NameKey: string, NameFallback: string, HelpKey: string, HelpFallback: string }?
	local keys = LocalizationKeys.UI.Deck
	if damageType == Enums.DamageType.Single then
		return {
			NameKey = keys.DamageSingle,
			NameFallback = "Single",
			HelpKey = keys.DamageSingleHelp,
			HelpFallback = "Single attack: Damages one target.",
		}
	end
	if damageType == Enums.DamageType.Multi then
		return {
			NameKey = keys.DamageArea,
			NameFallback = "Area",
			HelpKey = keys.DamageAreaHelp,
			HelpFallback = "Area attack: Damages multiple targets in the area.",
		}
	end
	if damageType == Enums.DamageType.TargetMulti then
		return {
			NameKey = keys.DamageTargetArea,
			NameFallback = "Target Area",
			HelpKey = keys.DamageTargetAreaHelp,
			HelpFallback = "Target area attack: Also damages enemies around the struck target.",
		}
	end
	return nil
end

local function closeDamageHelp(ui: UnitDeckGuiRefs)
	damageHelpOpen = false
	helpKind = nil
	helpAnchor = nil
	ui.DamageHelp.Visible = false
	ui.DamageHelpLabel.Text = ""
	ui.DamageHelpCatcher.Visible = false
end

local function cancelPortraitTween()
	portraitTweenToken += 1
	if portraitTween ~= nil then
		portraitTween:Cancel()
		portraitTween = nil
	end
	if portraitIconTween ~= nil then
		portraitIconTween:Cancel()
		portraitIconTween = nil
	end
end

local function placeExpandButton(ui: UnitDeckGuiRefs, parent: Frame)
	ui.PortraitExpandButton.Parent = parent
end

local function portraitHeights(ui: UnitDeckGuiRefs): (number, number)
	local panelHeight = ui.Panel.Size.Y.Offset
	return UnitDeckGuiLayout.portraitHeight(panelHeight), UnitDeckGuiLayout.expandedPortraitHeight(panelHeight)
end

local function reducedPortraitMotion(): boolean
	return SettingsController.getEffective().ReducedVFX
end

local function resetPortraitExpand(ui: UnitDeckGuiRefs)
	cancelPortraitTween()
	portraitExpanded = false
	ui.PortraitExpandIcon.Rotation = 0
	placeExpandButton(ui, ui.PortraitPanel)
	ui.PortraitExpanded.Visible = false
end

local function finishPortraitTween(ui: UnitDeckGuiRefs, token: number)
	if token ~= portraitTweenToken then
		return
	end
	portraitTween = nil
	portraitIconTween = nil
	if portraitExpanded then
		return
	end
	ui.PortraitExpanded.Visible = false
	placeExpandButton(ui, ui.PortraitPanel)
	syncAttackTypeButton(ui)
end

local function tweenPortrait(ui: UnitDeckGuiRefs, expanded: boolean)
	cancelPortraitTween()
	portraitExpanded = expanded
	local collapsedHeight, expandedHeight = portraitHeights(ui)
	local target = if expanded then expandedHeight else collapsedHeight
	if expanded then
		closeDamageHelp(ui)
		ElementInfoBridge.Close()
		if not ui.PortraitExpanded.Visible then
			ui.PortraitExpanded.Size = UDim2.fromOffset(UnitDeckGuiLayout.RIGHT_WIDTH, collapsedHeight)
		end
		ui.PortraitExpanded.Visible = true
		placeExpandButton(ui, ui.PortraitExpanded)
	end
	local targetRotation = if expanded then 180 else 0
	if reducedPortraitMotion() then
		ui.PortraitExpanded.Size = UDim2.fromOffset(UnitDeckGuiLayout.RIGHT_WIDTH, target)
		ui.PortraitExpandIcon.Rotation = targetRotation
		if not expanded then
			ui.PortraitExpanded.Visible = false
			placeExpandButton(ui, ui.PortraitPanel)
		end
		syncAttackTypeButton(ui)
		return
	end
	local token = portraitTweenToken
	local sizeTween = TweenService:Create(ui.PortraitExpanded, PORTRAIT_TWEEN, {
		Size = UDim2.fromOffset(UnitDeckGuiLayout.RIGHT_WIDTH, target),
	})
	local iconTween = TweenService:Create(ui.PortraitExpandIcon, PORTRAIT_TWEEN, {
		Rotation = targetRotation,
	})
	portraitTween = sizeTween
	portraitIconTween = iconTween
	sizeTween.Completed:Connect(function(state)
		if state ~= Enum.PlaybackState.Completed then
			return
		end
		finishPortraitTween(ui, token)
	end)
	syncAttackTypeButton(ui)
	sizeTween:Play()
	iconTween:Play()
end

local function syncExpandedPortrait(ui: UnitDeckGuiRefs)
	if not portraitExpanded and portraitTween == nil then
		return
	end
	if portraitTween ~= nil then
		tweenPortrait(ui, portraitExpanded)
		return
	end
	local _, expandedHeight = portraitHeights(ui)
	ui.PortraitExpanded.Size = UDim2.fromOffset(UnitDeckGuiLayout.RIGHT_WIDTH, expandedHeight)
	ui.PortraitExpanded.Visible = true
	placeExpandButton(ui, ui.PortraitExpanded)
end

afterLayout = syncExpandedPortrait

placeDamageHelp = function(ui: UnitDeckGuiRefs, attempt: number?)
	local anchor = helpAnchor or ui.DamageTypeButton
	local bubble = ui.DamageHelp
	local screen = ui.ScreenGui
	if anchor.Parent == nil or not anchor.Visible then
		return
	end
	local screenSize = screen.AbsoluteSize
	local bubbleWidth = math.min(260, math.max(140, screenSize.X - 16))
	bubble.Size = UDim2.fromOffset(bubbleWidth, 0)
	ui.DamageHelpLabel.Size = UDim2.fromOffset(math.max(80, bubbleWidth - 16), 0)
	local bubbleHeight = math.max(bubble.AbsoluteSize.Y, ui.DamageHelpLabel.TextBounds.Y + 16)
	if bubbleHeight < 16 and (attempt or 0) < 2 then
		task.defer(function()
			if damageHelpOpen and refs == ui then
				placeDamageHelp(ui, (attempt or 0) + 1)
			end
		end)
		return
	end
	local origin = screen.AbsolutePosition
	local anchorTop = anchor.AbsolutePosition.Y - origin.Y
	local anchorBottom = anchorTop + anchor.AbsoluteSize.Y
	local x = anchor.AbsolutePosition.X - origin.X
	x = math.clamp(x, 8, math.max(8, screenSize.X - bubbleWidth - 8))
	local above = anchorTop - bubbleHeight - 6
	local y = if above >= 8 then above else anchorBottom + 6
	if y + bubbleHeight > screenSize.Y - 8 then
		y = math.max(8, screenSize.Y - bubbleHeight - 8)
	end
	bubble.Position = UDim2.fromOffset(x, y)
end

local function percentText(percent: number): string
	return tostring(math.floor(percent))
end

local function showHelp(ui: UnitDeckGuiRefs)
	ui.DamageHelpCatcher.Visible = true
	ui.DamageHelp.Visible = true
	task.defer(function()
		if damageHelpOpen and refs == ui then
			placeDamageHelp(ui)
		end
	end)
end

local function airTraitText(player: Player): string
	local keys = LocalizationKeys.UI.Deck
	local args = { percent = percentText(IngameConstants.Combat.CollisionVsAirDamageBonusPercent) }
	local short = deckText(keys.CombatTraitAirShort, player, `Air damage +{args.percent}% · Ranged priority`, args)
	local detail = deckText(
		keys.CombatTraitAirDetail,
		player,
		"Deals extra damage to air units. Prefers ranged enemies other than fixed structures such as towers and switches to one that enters detection range while moving."
	)
	return `{short}\n{detail}`
end

local function towerTraitText(player: Player): string
	local keys = LocalizationKeys.UI.Deck
	local args = {
		percent = percentText(IngameConstants.Combat.TowerAttackerVsMobileRangedDamageReductionPercent),
		taken = percentText(IngameConstants.Combat.BossVsTowerAttackerDamagePercent),
		dealt = percentText(IngameConstants.Combat.TowerAttackerVsBossDamagePercent),
	}
	local short = deckText(keys.CombatTraitTowerShort, player, `Mobile ranged damage -{args.percent}%`, args)
	local detail = deckText(
		keys.CombatTraitTowerDetail,
		player,
		"Takes less damage from ranged units other than fixed structures such as towers."
	)
	local bossTaken = deckText(
		keys.CombatTraitTowerBossTaken,
		player,
		`Takes {args.taken}% damage from bosses`,
		{ percent = args.taken }
	)
	local bossDealt = deckText(
		keys.CombatTraitTowerBossDealt,
		player,
		`Deals {args.dealt}% damage to bosses`,
		{ percent = args.dealt }
	)
	return `{short}\n{detail}\n{bossTaken}\n{bossDealt}`
end

local function openDamageHelp(ui: UnitDeckGuiRefs, player: Player, stats: UnitData.UnitStats)
	if portraitExpanded then
		closeDamageHelp(ui)
		return
	end
	local copy = if stats.MoveType == Enums.MoveType.Collision then collisionStyleCopy() else damageStyleCopy(stats.DamageType)
	if copy == nil then
		closeDamageHelp(ui)
		return
	end
	local text = deckText(copy.HelpKey, player, copy.HelpFallback)
	if stats.MoveType == Enums.MoveType.Collision then
		text = `{text}\n\n{airTraitText(player)}`
	end
	damageHelpOpen = true
	helpKind = "Damage"
	helpAnchor = ui.DamageTypeButton
	ui.DamageHelpLabel.Text = text
	showHelp(ui)
end

local function openAttackTypeHelp(ui: UnitDeckGuiRefs, player: Player, stats: UnitData.UnitStats)
	if portraitExpanded or stats.AttackType ~= Enums.AttackType.Tower then
		closeDamageHelp(ui)
		return
	end
	damageHelpOpen = true
	helpKind = "Attack"
	helpAnchor = ui.AttackTypeButton
	ui.DamageHelpLabel.Text = towerTraitText(player)
	showHelp(ui)
end

local function renderCombatInfo(ui: UnitDeckGuiRefs, stats: UnitData.UnitStats?, player: Player)
	local speedText = if stats ~= nil then formatSpeed(stats.Speed) else nil
	if speedText == nil then
		ui.MoveSpeedLabel.Text = ""
	else
		ui.MoveSpeedLabel.Text = deckText(LocalizationKeys.UI.Deck.MoveSpeed, player, `Move Speed {speedText}`, {
			speed = speedText,
		})
	end
	local summonCount = if stats ~= nil then stats.SummonUnitCount else nil
	local showSummon = typeof(summonCount) == "number"
		and summonCount == summonCount
		and summonCount > 1
		and summonCount == math.floor(summonCount)
	if showSummon and summonCount ~= nil then
		ui.SummonCell.Visible = true
		ui.SummonLabel.Text = deckText(LocalizationKeys.UI.Deck.SummonCount, player, `Summon ×{math.floor(summonCount)}`, {
			count = math.floor(summonCount),
		})
	else
		ui.SummonCell.Visible = false
		ui.SummonLabel.Text = ""
	end
end

local function renderDamageType(ui: UnitDeckGuiRefs, stats: UnitData.UnitStats?, player: Player)
	if stats == nil then
		ui.DamageTypeButton.Visible = false
		ui.DamageTypeLabel.Text = ""
		if helpKind == "Damage" then
			closeDamageHelp(ui)
		end
		return
	end
	local copy = if stats.MoveType == Enums.MoveType.Collision then collisionStyleCopy() else damageStyleCopy(stats.DamageType)
	if copy == nil then
		ui.DamageTypeButton.Visible = false
		ui.DamageTypeLabel.Text = ""
		if helpKind == "Damage" then
			closeDamageHelp(ui)
		end
		return
	end
	ui.DamageTypeButton.Visible = true
	ui.DamageTypeLabel.Text = deckText(copy.NameKey, player, copy.NameFallback)
	if helpKind == "Damage" then
		openDamageHelp(ui, player, stats)
	end
end

local function placeAttackTypeInfo(ui: UnitDeckGuiRefs, attempt: number?)
	local button = ui.AttackTypeButton
	local value = ui.StatCells[5].Value
	if not button.Visible then
		return
	end
	local textWidth = value.TextBounds.X
	if textWidth < 1 and (attempt or 0) < 3 then
		task.defer(function()
			if refs == ui and button.Visible then
				placeAttackTypeInfo(ui, (attempt or 0) + 1)
			end
		end)
		return
	end
	local textLeft = UnitDeckGuiLayout.STAT_ROW_HEIGHT
	local cell = value.Parent
	local cellWidth = if cell ~= nil then cell.AbsoluteSize.X else 0
	local cellHeight = if cell ~= nil then cell.AbsoluteSize.Y else UnitDeckGuiLayout.STAT_ROW_HEIGHT
	local hit = button.AbsoluteSize.X
	if hit < 1 then
		hit = UnitDeckGuiLayout.STAT_ROW_HEIGHT
	end
	local x = textLeft + textWidth + 2
	local maxX = math.max(0, cellWidth - hit - 2)
	button.Position = UDim2.fromOffset(math.min(x, maxX), math.max(0, math.floor((cellHeight - hit) / 2)))
	if helpKind == "Attack" then
		placeDamageHelp(ui)
	end
end

local function renderAttackType(ui: UnitDeckGuiRefs, stats: UnitData.UnitStats?, player: Player)
	local value = ui.StatCells[5].Value
	local textLeft = UnitDeckGuiLayout.STAT_ROW_HEIGHT
	local show = stats ~= nil and stats.AttackType == Enums.AttackType.Tower and not portraitExpanded
	ui.AttackTypeButton.Visible = show
	ui.AttackTypeButton.Active = show
	local reserved = if show then ui.AttackTypeButton.Size.X.Offset + 4 else 4
	value.Size = UDim2.new(1, -(textLeft + reserved), 1, 0)
	if not show then
		if helpKind == "Attack" then
			closeDamageHelp(ui)
		end
		return
	end
	placeAttackTypeInfo(ui)
	if helpKind == "Attack" and stats ~= nil then
		openAttackTypeHelp(ui, player, stats)
	end
end

syncAttackTypeButton = function(ui: UnitDeckGuiRefs)
	local player = Players.LocalPlayer
	local unitId = selectedUnitId
	local stats = if unitId ~= nil then UnitData.getUnit(unitId) else nil
	if player == nil then
		ui.AttackTypeButton.Visible = false
		ui.AttackTypeButton.Active = false
		return
	end
	renderAttackType(ui, stats, player)
end

local function clearDetail(ui: UnitDeckGuiRefs)
	portraitUnitId = nil
	UnitPortraitUtil.clear(ui.PortraitImage)
	ui.PortraitImage.ImageTransparency = 1
	UnitPortraitUtil.clear(ui.PortraitExpandedImage)
	ui.PortraitExpandedImage.ImageTransparency = 1
	ui.PortraitStroke.Color = COLOR.CardIdleStroke
	ui.NameLabel.Text = ""
	ui.NameLabel.Size = UDim2.fromOffset(150, 20)
	ui.LevelLabel.Text = ""
	ui.LevelLabel.TextSize = UnitDeckGuiLayout.TEXT_BODY
	ui.LevelLabel.Size = UDim2.fromOffset(70, 20)
	ui.LevelLabel.Position = UDim2.fromOffset(UnitDeckGuiLayout.RIGHT_WIDTH - 78, 4)
	ui.PortraitExpandedName.Size = UDim2.fromOffset(150, 22)
	ui.PortraitExpandedLevel.TextSize = UnitDeckGuiLayout.TEXT_BODY
	ui.PortraitExpandedLevel.Size = UDim2.fromOffset(70, 22)
	ui.PortraitExpandedLevel.Position = UDim2.fromOffset(UnitDeckGuiLayout.RIGHT_WIDTH - 78, 4)
	ui.GradeLabel.Text = ""
	ui.ElementName.Text = ""
	applyIcon(ui.ElementIcon, nil)
	ui.FragmentCount.Text = ""
	ui.FragmentGaugeFill.Size = UDim2.fromScale(0, 1)
	for _, cell in ui.StatCells do
		cell.Value.Text = ""
	end
	ui.MoveSpeedLabel.Text = ""
	ui.SummonCell.Visible = false
	ui.SummonLabel.Text = ""
	ui.DamageTypeButton.Visible = false
	ui.DamageTypeLabel.Text = ""
	ui.AttackTypeButton.Visible = false
	ui.AttackTypeButton.Active = false
	closeDamageHelp(ui)
	syncExpandedChrome(ui)
end

local function attackTypeText(attackType: Enums.AttackType, player: Player): string
	if attackType == Enums.AttackType.All then
		return textOrEmpty(LocalizationKeys.UI.Deck.All, player)
	end
	if attackType == Enums.AttackType.Tower then
		return textOrEmpty(LocalizationKeys.UI.Deck.Tower, player)
	end
	return textOrEmpty(LocalizationKeys.UI.Deck.Ground, player)
end

local function rangeText(stats: UnitData.UnitStats, player: Player): string
	if stats.RangeType == Enums.RangeType.Melee then
		local melee = textOrEmpty(LocalizationKeys.UI.Deck.Melee, player)
		return `{melee}({stats.Range})`
	end
	return tostring(stats.Range)
end

local function renderStats(
	ui: UnitDeckGuiRefs,
	stats: UnitData.UnitStats,
	unitId: number,
	level: number?,
	player: Player,
	nextLevel: number?
)
	local fireRate = stats.AttackSpeed
	local damage = stats.Damage
	local hp = stats.Hp
	local nextDamage: number? = nil
	local nextHp: number? = nil
	if level ~= nil then
		local current = StatUtil.getUnitStats(unitId, level)
		if current ~= nil then
			damage = current.Damage
			hp = current.Hp
		end
		if nextLevel ~= nil and nextLevel > level then
			local nextStats = StatUtil.getUnitStats(unitId, nextLevel)
			if nextStats ~= nil then
				nextDamage = nextStats.Damage
				nextHp = nextStats.Hp
			end
		end
	end
	local isCollision = stats.MoveType == Enums.MoveType.Collision
	local dps = if isCollision then damage elseif fireRate > 0 then damage / fireRate else damage
	local nextDps = if nextDamage == nil then nil elseif isCollision then nextDamage elseif fireRate > 0 then nextDamage / fireRate else nil
	local second = textOrEmpty(LocalizationKeys.UI.Deck.Second, player)

	ui.StatCells[1].Value.Text = withAddValue(damage, nextDamage)
	ui.StatCells[2].Value.Text = withAddValue(dps, nextDps)
	ui.StatCells[3].Value.Text = withAddValue(hp, nextHp)
	ui.StatCells[4].Value.Text = `{formatStatNumber(fireRate)} {second}`
	ui.StatCells[5].Value.Text = attackTypeText(stats.AttackType, player)
	ui.StatCells[6].Value.Text = rangeText(stats, player)
end

local function setButtonState(button: TextButton, enabled: boolean, color: Color3, textColor: Color3)
	button.Active = enabled
	button.AutoButtonColor = false
	button.BackgroundTransparency = 0
	button.BackgroundColor3 = if enabled then color else DISABLED_BUTTON_COLOR
	button.TextColor3 = if enabled then textColor else DISABLED_TEXT_COLOR
end

local function hideRobuxPrice(ui: UnitDeckGuiRefs)
	ui.LevelUpRobuxRow.Visible = false
end

local function fitLine(label: TextLabel, value: string, width: number)
	label.TextTruncate = Enum.TextTruncate.None
	label.TextWrapped = false
	label.Text = value
	local maxSize = UnitDeckGuiLayout.TEXT_SMALL
	local size = maxSize
	if value ~= "" and width > 0 then
		for candidate = maxSize, 8, -1 do
			local ok, measured = pcall(TextService.GetTextSize, TextService, value, candidate, label.Font, Vector2.new(1000, 40))
			size = candidate
			if ok and measured.X <= width + 0.5 then
				break
			end
		end
	end
	label.TextSize = size
end

local function robuxProductId(unitId: number): number
	local product = ShopData.getUnitProduct(unitId)
	if product == nil then
		return 0
	end
	return product.DeveloperProductId
end

local function refreshRobuxPrice(unitId: number?)
	if unitId == nil then
		return
	end
	local stats = UnitData.getUnit(unitId)
	if stats == nil or stats.UnitAcquisitionType ~= Enums.UnitAcquisitionType.RobuxPurchase then
		return
	end
	local productId = robuxProductId(unitId)
	if productId > 0 then
		DeveloperProductPrice.refresh(productId)
	end
end

-- 미보유 로벅스 유닛이면 왼쪽 버튼을 구매 상태로 그립니다. 처리했으면 true.
local function applyRobuxOffer(ui: UnitDeckGuiRefs, unitId: number, player: Player): boolean
	local productId = robuxProductId(unitId)
	if productId > 0 then
		DeveloperProductPrice.request(productId)
	end
	local state = if productId > 0 then DeveloperProductPrice.get(productId) else nil
	local ready = state ~= nil and state.Status == "Ready" and state.Price ~= nil
	local awaiting = robuxAwaiting[unitId] == true
	local prompting = robuxPrompt ~= nil and robuxPrompt.UnitId == unitId
	local shopKeys = LocalizationKeys.UI.Shop
	ui.LevelUpLabel.Text = textOrEmpty(LocalizationKeys.UI.Deck.Buy, player)
	ui.LevelUpRobuxRow.Visible = false
	ui.LevelUpPrice.Visible = true
	if prompting or awaiting then
		fitLine(ui.LevelUpPrice, textOrEmpty(shopKeys.Purchasing, player), ui.LevelUpPrice.Size.X.Offset)
		return false
	end
	if ready and state ~= nil and state.Price ~= nil then
		ui.LevelUpPrice.Visible = false
		ui.LevelUpPrice.Text = ""
		ui.LevelUpRobuxRow.Visible = true
		fitLine(ui.LevelUpRobuxPrice, CurrencyUtil.format(state.Price), ui.LevelUpRobuxRow.Size.X.Offset - 18)
		return robuxPrompt == nil
	end
	local priceStatus = if state ~= nil then state.Status else nil
	local statusKey = if productId > 0 and (priceStatus == nil or priceStatus == "Loading")
		then shopKeys.PriceLoading
		else shopKeys.PriceUnavailable
	fitLine(ui.LevelUpPrice, textOrEmpty(statusKey, player), ui.LevelUpPrice.Size.X.Offset)
	return false
end

local function renderButtons(ui: UnitDeckGuiRefs, data: PlayerData, unitId: number?, player: Player)
	local keys = LocalizationKeys.UI.Deck
	local stats = if unitId ~= nil then UnitData.getUnit(unitId) else nil
	if unitId == nil or stats == nil then
		hideRobuxPrice(ui)
		ui.LevelUpPrice.Visible = true
		ui.LevelUpLabel.Text = ""
		fitLine(ui.LevelUpPrice, "", ui.LevelUpPrice.Size.X.Offset)
		setButtonState(ui.LevelUpButton, false, MINT_COLOR, INK_COLOR)
		ui.LevelUpLabel.TextColor3 = DISABLED_TEXT_COLOR
		ui.LevelUpPrice.TextColor3 = DISABLED_TEXT_COLOR
		MintTextStyle.showOnDark(ui.LevelUpLabel)
		MintTextStyle.showOnDark(ui.LevelUpPrice)
		ui.EquipButton.Text = textOrEmpty(keys.Equip, player)
		setButtonState(ui.EquipButton, false, MINT_COLOR, INK_COLOR)
		MintTextStyle.showOnDark(ui.EquipButton)
		UnitDeckLevelSupport.syncButton(ui, data, nil, player)
		return
	end

	local view = DeckScreenState.getUpgradeView(data, unitId)
	local insufficient = view.GoldCost ~= nil and data.Items.Gold < view.GoldCost
	local owned = view.Status ~= "Unowned"
	local levelEnabled = false
	hideRobuxPrice(ui)
	ui.LevelUpPrice.Visible = true
	if not owned and stats.UnitAcquisitionType == Enums.UnitAcquisitionType.RobuxPurchase then
		levelEnabled = applyRobuxOffer(ui, unitId, player)
	elseif not owned then
		local purchasable = stats.UnitAcquisitionType == Enums.UnitAcquisitionType.GoldPurchase and view.GoldCost ~= nil
		ui.LevelUpLabel.Text = if purchasable then textOrEmpty(keys.Buy, player) else textOrEmpty(keys.Unowned, player)
		fitLine(
			ui.LevelUpPrice,
			if purchasable and view.GoldCost ~= nil then CurrencyUtil.format(view.GoldCost) else "",
			ui.LevelUpPrice.Size.X.Offset
		)
		levelEnabled = purchasable and view.CanSpendGold
	elseif view.Status == "MaxLevel" then
		ui.LevelUpLabel.Text = textOrEmpty(keys.MaxReached, player)
		fitLine(ui.LevelUpPrice, "", ui.LevelUpPrice.Size.X.Offset)
	else
		ui.LevelUpLabel.Text = textOrEmpty(keys.LevelUp, player)
		fitLine(
			ui.LevelUpPrice,
			if view.GoldCost ~= nil then CurrencyUtil.format(view.GoldCost) else "",
			ui.LevelUpPrice.Size.X.Offset
		)
		levelEnabled = view.CanSpendGold
	end
	levelEnabled = levelEnabled and not actionPending
	local levelColor = if owned and levelEnabled then READY_COLOR else MINT_COLOR
	setButtonState(ui.LevelUpButton, levelEnabled, levelColor, INK_COLOR)
	if levelEnabled then
		MintTextStyle.apply(ui.LevelUpLabel)
		MintTextStyle.apply(ui.LevelUpPrice)
		MintTextStyle.apply(ui.LevelUpRobuxPrice)
		ui.LevelUpRobuxIcon.ImageColor3 = MintTextStyle.Ink
	else
		ui.LevelUpLabel.TextColor3 = DISABLED_TEXT_COLOR
		ui.LevelUpPrice.TextColor3 = if insufficient then INSUFFICIENT_TEXT_COLOR else DISABLED_TEXT_COLOR
		ui.LevelUpRobuxPrice.TextColor3 = DISABLED_TEXT_COLOR
		ui.LevelUpRobuxIcon.ImageColor3 = DISABLED_TEXT_COLOR
		MintTextStyle.showOnDark(ui.LevelUpLabel)
		MintTextStyle.showOnDark(ui.LevelUpPrice)
		MintTextStyle.showOnDark(ui.LevelUpRobuxPrice)
	end

	UnitDeckLevelSupport.syncButton(ui, data, unitId, player)
	if pickUnitId ~= nil then
		ui.EquipButton.Text = textOrEmpty(keys.PickCancel, player)
		setButtonState(ui.EquipButton, true, PURPLE_COLOR, COLOR.Text)
		MintTextStyle.showOnDark(ui.EquipButton)
		return
	end
	local equipped = DeckDataUtil.isUnitInDeck(activeDeck(data), unitId)
	local raidBanned = isRaidEdit() and not equipped and not DeckRules.isRaidEquippable(unitId)
	ui.EquipButton.Text = if raidBanned
		then textOrEmpty(LocalizationKeys.UI.RaidParty.UnitBanned, player)
		elseif equipped then textOrEmpty(keys.Unequip, player)
		else textOrEmpty(keys.Equip, player)
	local equipEnabled = owned and not actionPending and not raidBanned
	local equipOnMint = equipEnabled and not equipped
	setButtonState(
		ui.EquipButton,
		equipEnabled,
		if equipped then PURPLE_COLOR else MINT_COLOR,
		if equipped then COLOR.Text else INK_COLOR
	)
	if equipOnMint then
		MintTextStyle.apply(ui.EquipButton)
	else
		MintTextStyle.showOnDark(ui.EquipButton)
	end
end

local function renderDetail(ui: UnitDeckGuiRefs, data: PlayerData, player: Player)
	local unitId = selectedUnitId
	local stats = if unitId ~= nil then UnitData.getUnit(unitId) else nil
	if unitId == nil or stats == nil then
		clearDetail(ui)
		renderButtons(ui, data, nil, player)
		return
	end

	local level = getRecordLevel(data, unitId)
	local supporting = level ~= nil and data.Account.LevelSupportUnitId == unitId
	local statLevel = if level ~= nil then UnitDeckLevelSupport.effectiveLevel(data, unitId) else UnitData.getStartLevel(unitId)
	local nextLevel = if level ~= nil then UnitDeckLevelSupport.previewAfterLevelUp(data, unitId) else nil
	local name = UnitData.getLocalizedName(unitId, player)
	ui.NameLabel.Text = if name ~= nil then name else ""
	local levelWidth = if supporting then 196 else 70
	ui.LevelLabel.TextSize = if supporting then UnitDeckGuiLayout.TEXT_SMALL else UnitDeckGuiLayout.TEXT_BODY
	ui.LevelLabel.Size = UDim2.fromOffset(levelWidth, 20)
	ui.LevelLabel.Position = UDim2.fromOffset(UnitDeckGuiLayout.RIGHT_WIDTH - levelWidth - 8, 4)
	ui.NameLabel.Size = UDim2.fromOffset(if supporting then UnitDeckGuiLayout.RIGHT_WIDTH - levelWidth - 24 else 150, 20)
	ui.PortraitExpandedLevel.TextSize = ui.LevelLabel.TextSize
	ui.PortraitExpandedLevel.Size = UDim2.fromOffset(levelWidth, 22)
	ui.PortraitExpandedLevel.Position = ui.LevelLabel.Position
	ui.PortraitExpandedName.Size = UDim2.fromOffset(ui.NameLabel.Size.X.Offset, 22)
	if supporting and level ~= nil then
		ui.LevelLabel.Text = textOrEmpty(LocalizationKeys.UI.Deck.LevelSupportLevels, player, {
			base = level,
			effective = statLevel,
		})
		ui.LevelLabel.TextColor3 = MINT_COLOR
	else
		ui.LevelLabel.Text = if level ~= nil then `Lv.{level}` else textOrEmpty(LocalizationKeys.UI.Deck.Unowned, player)
		ui.LevelLabel.TextColor3 = if level ~= nil then COLOR.Text else DISABLED_TEXT_COLOR
	end
	local gradeName = GradeData.getLocalizedName(stats.Grade, player)
	ui.GradeLabel.Text = if gradeName ~= nil then gradeName else ""
	local grade = GradeData.getGrade(stats.Grade)
	ui.GradeLabel.TextColor3 = if grade ~= nil then grade.Color else COLOR.Text
	ui.PortraitStroke.Color = if grade ~= nil then grade.Color else COLOR.CardIdleStroke
	applyPortrait(ui, unitId)

	applyIcon(ui.ElementIcon, UnitTemplateUtil.getElementItemId(stats.ElementType))
	ui.ElementName.Text = textOrEmpty(`Element.{stats.ElementType}.Name`, player)

	local view = DeckScreenState.getUpgradeView(data, unitId)
	ui.FragmentCount.Text = fragmentText(view, player, false)
	applyGauge(ui.FragmentGaugeFill, view)

	renderStats(ui, stats, unitId, statLevel, player, if nextLevel ~= nil and nextLevel > statLevel then nextLevel else nil)
	renderCombatInfo(ui, stats, player)
	renderDamageType(ui, stats, player)
	renderAttackType(ui, stats, player)
	renderButtons(ui, data, unitId, player)
	syncExpandedChrome(ui)
end

-- 레이드·속성 던전 덱을 편집하는 동안 보이는 '일반 덱 불러오기'입니다.
local function renderRaidPresetButton(ui: UnitDeckGuiRefs, player: Player)
	local block = ui.DeckLabel.Parent
	if block == nil then
		return
	end
	local existing = block:FindFirstChild("RaidPresetButton")
	local button: TextButton
	if existing ~= nil and existing:IsA("TextButton") then
		button = existing
	else
		button = Instance.new("TextButton")
		button.Name = "RaidPresetButton"
		button.AutoLocalize = false
		button.AutoButtonColor = true
		button.BorderSizePixel = 0
		button.BackgroundColor3 = PURPLE_COLOR
		button.TextColor3 = COLOR.Text
		button.Font = Enum.Font.GothamBold
		button.TextScaled = false
		button.TextSize = 12
		button.TextTruncate = Enum.TextTruncate.AtEnd
		local labelSize = ui.DeckLabel.Size
		button.Size = UDim2.fromOffset(132, labelSize.Y.Offset)
		button.Position = UDim2.fromOffset(ui.DeckCount.Position.X.Offset - 136, 0)
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 6)
		corner.Parent = button
		local padding = Instance.new("UIPadding")
		padding.PaddingLeft = UDim.new(0, 6)
		padding.PaddingRight = UDim.new(0, 6)
		padding.PaddingTop = UDim.new(0, 2)
		padding.PaddingBottom = UDim.new(0, 2)
		padding.Parent = button
		button.Activated:Connect(function()
			local areaId = editingAreaId
			if actionPending or areaId == nil or not (RaidDeck.isRaidArea(areaId) or ElementDungeonDecks.isElementArea(areaId)) then
				return
			end
			local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
			local remote = if folder ~= nil then folder:FindFirstChild("LoadRaidPreset") else nil
			if remote ~= nil and remote:IsA("RemoteEvent") then
				remote:FireServer(areaId)
			end
		end)
		button.Parent = block
	end
	button.Visible = isRaidEdit() or isElementEdit()
	button.Active = button.Visible
	button.Text = textOrEmpty(LocalizationKeys.UI.RaidParty.LoadNormalDeck, player)
end

local equipView = {} :: {
	deckKey: () -> string,
	flySource: (UnitDeckGuiRefs, number) -> UnitDeckEquipCue.FlySource,
	sync: (UnitDeckGuiRefs, PlayerData) -> (),
}

function equipView.deckKey(): string
	return if editingAreaId ~= nil then tostring(editingAreaId) else "main"
end

function equipView.flySource(ui: UnitDeckGuiRefs, unitId: number): UnitDeckEquipCue.FlySource
	local viewPos = ui.Collection.AbsolutePosition
	local viewSize = ui.Collection.AbsoluteSize
	for _, entry in collectionEntries do
		if entry.UnitId ~= unitId or not entry.Card.Button.Visible then
			continue
		end
		local image = entry.UnitCard.PortraitImage
		local size = image.AbsoluteSize
		local pos = image.AbsolutePosition
		local center = pos + size * 0.5
		local inside = size.X > 4
			and center.X >= viewPos.X
			and center.X <= viewPos.X + viewSize.X
			and center.Y >= viewPos.Y
			and center.Y <= viewPos.Y + viewSize.Y
		if inside then
			return {
				Position = pos,
				Size = size,
				Image = image.Image,
				ImageRectOffset = image.ImageRectOffset,
				ImageRectSize = image.ImageRectSize,
				UnitId = unitId,
			}
		end
	end
	local detail = ui.PortraitImage
	local side = math.min(detail.AbsoluteSize.X, detail.AbsoluteSize.Y)
	if side < 2 then
		side = 48
	end
	local origin = detail.AbsolutePosition + (detail.AbsoluteSize - Vector2.new(side, side)) * 0.5
	return {
		Position = origin,
		Size = Vector2.new(side, side),
		UnitId = unitId,
	}
end

function equipView.sync(ui: UnitDeckGuiRefs, data: PlayerData)
	local equippedSlot: number? = nil
	if pickUnitId == nil and selectedUnitId ~= nil then
		equippedSlot = DeckDataUtil.findSlotByUnitId(activeDeck(data), selectedUnitId)
	end
	local replaceable: { [number]: boolean } = {}
	if pickUnitId ~= nil then
		for slotIndex = 1, DeckDataUtil.SLOT_COUNT do
			replaceable[slotIndex] = true
		end
	end
	UnitDeckEquipCue.sync(
		ui,
		ui.ScreenGui.Enabled,
		SettingsController.getEffective().ReducedVFX,
		pickUnitId ~= nil,
		equipView.deckKey(),
		selectedUnitId,
		equippedSlot,
		replaceable
	)
end

local function render(data: PlayerData)
	local ui = refs
	local template = unitTemplate
	local player = Players.LocalPlayer
	if ui == nil or template == nil or player == nil then
		return
	end
	UnitDeckEquipCue.prepare(ui, ui.ScreenGui.Enabled, equipView.deckKey(), selectedUnitId)
	ui.GoldAmount.Text = CurrencyUtil.format(data.Items.Gold)
	raidInvalidCount = if isRaidEdit() then #DeckRules.raidInvalidSlots(data) else 0
	renderRaidPresetButton(ui, player)
	renderControls(ui, player)
	applyFilterAndSort(ui, data)
	renderCollection(data, player)
	renderDeckSlots(ui, template, data)
	renderDetail(ui, data, player)
	UnitDeckLevelUpCue.syncArrow(ui, data, selectedUnitId)
	equipView.sync(ui, data)
end

local function renderLatest()
	local data = PlayerDataController.get()
	if data ~= nil then
		render(data)
	end
end

local function getRemote(name: string): RemoteEvent?
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	local remote = if folder ~= nil then folder:FindFirstChild(name) else nil
	if remote ~= nil and remote:IsA("RemoteEvent") then
		return remote
	end
	warn(`[{CONTEXT_NAME}] {REMOTE_FOLDER_NAME}.{name} RemoteEvent 를 찾지 못했습니다.`)
	return nil
end

local function finishAction()
	local wasPending = actionPending
	actionPending = false
	actionToken += 1
	actionSnapshot = ""
	if wasPending then
		notifySaveListeners()
	end
end

local function sendAction(data: PlayerData, remoteName: string, ...: any): number?
	if actionPending then
		return nil
	end
	local remote = getRemote(remoteName)
	if remote == nil then
		return nil
	end
	actionPending = true
	notifySaveListeners()
	actionToken += 1
	local token = actionToken
	actionSnapshot = DeckScreenState.captureSnapshot(data, selectedUnitId, activeDeck(data))
	local payload = { ... }
	if editingAreaId ~= nil then
		table.insert(payload, editingAreaId)
	end
	remote:FireServer(table.unpack(payload))
	render(data)
	task.delay(ACTION_TIMEOUT_SECONDS, function()
		if actionToken ~= token then
			return
		end
		UnitDeckEquipCue.dropArmed(token)
		saveFailed = true
		SoundManager.playSfx("UIError")
		finishAction()
		renderLatest()
	end)
	return token
end

local function exitPick()
	pickUnitId = nil
end

closeDeckMenu = function()
	if deckMenu ~= nil then
		deckMenu.Visible = false
	end
	if deckMenuCatcher ~= nil then
		deckMenuCatcher.Visible = false
	end
end

openDeckMenu = function(ui: UnitDeckGuiRefs, player: Player)
	if actionPending then
		return
	end
	if deckMenu ~= nil and deckMenu.Visible then
		closeDeckMenu()
		return
	end
	local screen = ui.ScreenGui
	local catcher = deckMenuCatcher
	if catcher == nil then
		catcher = Instance.new("TextButton")
		catcher.Name = "DeckMenuCatcher"
		catcher.BackgroundTransparency = 1
		catcher.Text = ""
		catcher.AutoButtonColor = false
		catcher.Size = UDim2.fromScale(1, 1)
		catcher.ZIndex = 70
		catcher.Visible = false
		catcher.Parent = screen
		catcher.Activated:Connect(closeDeckMenu)
		deckMenuCatcher = catcher
	end
	local menu = deckMenu
	if menu == nil then
		menu = Instance.new("ScrollingFrame")
		menu.Name = "DeckMenu"
		menu.BackgroundColor3 = COLOR.Tray
		menu.BorderSizePixel = 0
		menu.ScrollBarThickness = 4
		menu.ScrollBarImageColor3 = COLOR.TrayStroke
		menu.ScrollingDirection = Enum.ScrollingDirection.Y
		menu.AutomaticCanvasSize = Enum.AutomaticSize.None
		menu.CanvasSize = UDim2.fromOffset(0, 0)
		menu.ElasticBehavior = Enum.ElasticBehavior.Never
		menu.ZIndex = 80
		menu.Visible = false
		menu.Parent = screen
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 8)
		corner.Parent = menu
		local stroke = Instance.new("UIStroke")
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Color = COLOR.TrayStroke
		stroke.Thickness = 1
		stroke.Parent = menu
		local list = Instance.new("UIListLayout")
		list.SortOrder = Enum.SortOrder.LayoutOrder
		list.Padding = UDim.new(0, 2)
		list.Parent = menu
		local padding = Instance.new("UIPadding")
		padding.PaddingTop = UDim.new(0, 4)
		padding.PaddingBottom = UDim.new(0, 4)
		padding.PaddingLeft = UDim.new(0, 4)
		padding.PaddingRight = UDim.new(0, 4)
		padding.Parent = menu
		deckMenu = menu
	end
	for _, child in menu:GetChildren() do
		if child:IsA("TextButton") then
			child:Destroy()
		end
	end
	local keys = LocalizationKeys.UI.Deck
	local options: { { AreaId: number?, Text: string } } = {
		{ AreaId = nil, Text = textOrEmpty(keys.NormalNight, player) },
	}
	local raidId = RaidDeck.firstRaidAreaId()
	if raidId ~= nil then
		table.insert(options, { AreaId = raidId, Text = textOrEmpty(keys.RaidDeck, player) })
	end
	local elementIds = AreaData.getAreaIdsByType(Enums.AreaType.Element)
	table.sort(elementIds)
	for _, areaId in elementIds do
		table.insert(options, {
			AreaId = areaId,
			Text = textOrEmpty(keys.ElementDeck, player, { name = elementName(areaId, player) }),
		})
	end
	local rowHeight = 28
	local menuWidth = 188
	for index, option in options do
		local row = Instance.new("TextButton")
		row.Name = `DeckOption_{index}`
		row.LayoutOrder = index
		row.AutoButtonColor = false
		row.AutoLocalize = false
		row.BackgroundTransparency = 1
		row.Size = UDim2.fromOffset(menuWidth - 8, rowHeight)
		row.Font = Enum.Font.GothamBold
		row.TextSize = 13
		row.TextXAlignment = Enum.TextXAlignment.Left
		row.TextTruncate = Enum.TextTruncate.AtEnd
		row.Text = option.Text
		local selected = option.AreaId == editingAreaId
		row.TextColor3 = if selected then MINT_COLOR else COLOR.Text
		row.ZIndex = 81
		local rowPad = Instance.new("UIPadding")
		rowPad.PaddingLeft = UDim.new(0, 8)
		rowPad.PaddingRight = UDim.new(0, 8)
		rowPad.Parent = row
		local areaId = option.AreaId
		row.Activated:Connect(function()
			if actionPending then
				closeDeckMenu()
				return
			end
			if areaId ~= editingAreaId then
				if pickUnitId ~= nil then
					exitPick()
				end
				editingAreaId = areaId
				saveFailed = false
				pinnedOrder = nil
			end
			closeDeckMenu()
			renderLatest()
		end)
		row.Parent = menu
	end
	local anchor = ui.DeckLabel.Parent
	local selectButton = if anchor ~= nil then anchor:FindFirstChild("DeckSelectButton") else nil
	local origin = screen.AbsolutePosition
	local point = if selectButton ~= nil and selectButton:IsA("GuiObject") then selectButton.AbsolutePosition else ui.DeckLabel.AbsolutePosition
	local anchorSize = if selectButton ~= nil and selectButton:IsA("GuiObject") then selectButton.AbsoluteSize else ui.DeckLabel.AbsoluteSize
	local contentHeight = 8 + #options * rowHeight + math.max(0, #options - 1) * 2
	local anchorTop = point.Y - origin.Y
	local below = screen.AbsoluteSize.Y - (anchorTop + anchorSize.Y + 8)
	local above = anchorTop - 8
	-- 덱 줄은 화면 하단에 있어 아래로 열면 물·번개·자연·땅 던전이 잘립니다.
	local openUp = contentHeight > below and above > below
	local menuHeight = math.min(contentHeight, math.max(rowHeight + 8, if openUp then above else below))
	local menuY = if openUp then anchorTop - 4 - menuHeight else anchorTop + anchorSize.Y + 4
	menu.ClipsDescendants = true
	menu.CanvasSize = UDim2.fromOffset(0, contentHeight)
	menu.CanvasPosition = Vector2.zero
	menu.ScrollingEnabled = contentHeight > menuHeight + 1
	menu.Position = UDim2.fromOffset(point.X - origin.X, math.max(8, menuY))
	menu.Size = UDim2.fromOffset(menuWidth, menuHeight)
	catcher.Visible = true
	menu.Visible = true
end

local function selectUnit(unitId: number)
	if unitId <= 0 or selectedUnitId == unitId then
		return
	end
	selectedUnitId = unitId
	exitPick()
	refreshRobuxPrice(unitId)
	renderLatest()
end

-- 미보유 RobuxPurchase 만 처리합니다. 골드 구매·레벨업은 false 를 돌려 기존 분기로 넘깁니다.
local function beginRobuxPurchase(unitId: number, data: PlayerData): boolean
	local stats = UnitData.getUnit(unitId)
	if stats == nil or stats.UnitAcquisitionType ~= Enums.UnitAcquisitionType.RobuxPurchase then
		return false
	end
	if data.Units[PlayerDataSchema.unitKey(unitId)] ~= nil then
		return false
	end
	local productId = robuxProductId(unitId)
	local state = if productId > 0 then DeveloperProductPrice.get(productId) else nil
	local ready = state ~= nil and state.Status == "Ready" and state.Price ~= nil
	if not ready or robuxPrompt ~= nil or robuxAwaiting[unitId] == true then
		if not ready and robuxPrompt == nil and robuxAwaiting[unitId] ~= true then
			SoundManager.playSfx("UIError")
		end
		return true
	end
	local product = ShopData.getUnitProduct(unitId)
	if product == nil then
		return true
	end
	robuxPrompt = { UnitId = unitId, ProductId = productId }
	SoundManager.playSfx("UIClick")
	renderLatest()
	local OperationConfigController = require(Controllers:WaitForChild("OperationConfigController"))
	local opened, promptedProductId = OperationConfigController.purchase("Shop", product.Id)
	if not opened or promptedProductId == nil then
		robuxPrompt = nil
		renderLatest()
		return true
	end
	robuxPrompt = { UnitId = unitId, ProductId = promptedProductId }
	renderLatest()
	return true
end

local function onLevelUp()
	local unitId = selectedUnitId
	local data = PlayerDataController.get()
	if unitId == nil or data == nil or actionPending then
		return
	end
	if beginRobuxPurchase(unitId, data) then
		return
	end
	local view = DeckScreenState.getUpgradeView(data, unitId)
	if not view.CanSpendGold then
		SoundManager.playSfx("UIError")
		return
	end
	local OperationConfigController = require(Controllers:WaitForChild("OperationConfigController"))
	local spendKind = if view.Status == "Unowned" then "GoldPurchase" else "LevelUp"
	local blocked = OperationConfigController.spendBlock(spendKind)
	if blocked ~= nil then
		OperationConfigController.show(blocked)
		SoundManager.playSfx("UIError")
		return
	end
	exitPick()
	local levelBefore = if view.Status ~= "Unowned" then getRecordLevel(data, unitId) or 0 else nil
	if levelBefore ~= nil then
		capturePinnedOrder()
	end
	sendAction(data, "PurchaseOrLevelUpUnit", unitId)
	if levelBefore ~= nil and actionPending then
		UnitDeckLevelUpCue.arm(unitId, levelBefore)
	end
end

local function onEquip()
	local unitId = selectedUnitId
	local data = PlayerDataController.get()
	if unitId == nil or data == nil then
		return
	end
	if pickUnitId ~= nil then
		exitPick()
		render(data)
		return
	end
	if UnitDeckEquipCue.isBusy() or actionPending or getRecordLevel(data, unitId) == nil then
		return
	end
	if DeckDataUtil.isUnitInDeck(activeDeck(data), unitId) then
		sendAction(data, "RemoveDeckUnit", unitId)
		return
	end
	local deck = activeDeck(data)
	local emptySlot = DeckDataUtil.findFirstEmptySlot(deck)
	if emptySlot ~= nil then
		local previousUnitId = DeckDataUtil.getSlotUnitId(deck, emptySlot)
		local token = sendAction(data, "AssignDeckUnit", unitId, emptySlot)
		if token ~= nil then
			UnitDeckEquipCue.arm(token, unitId, emptySlot, previousUnitId, equipView.deckKey())
		end
		return
	end
	pickUnitId = unitId
	render(data)
end

local function onDeckSlot(slotIndex: number)
	local data = PlayerDataController.get()
	if data == nil then
		return
	end
	local unitId = pickUnitId
	if unitId ~= nil then
		if UnitDeckEquipCue.isBusy() or actionPending then
			return
		end
		local deck = activeDeck(data)
		local previousUnitId = DeckDataUtil.getSlotUnitId(deck, slotIndex)
		exitPick()
		local token = sendAction(data, "AssignDeckUnit", unitId, slotIndex)
		if token ~= nil then
			UnitDeckEquipCue.arm(token, unitId, slotIndex, previousUnitId, equipView.deckKey())
		end
		return
	end
	local state = deckSlotStates[slotIndex]
	if state ~= nil then
		selectUnit(state.UnitId)
	end
end

local function onElementInfo()
	local ui = refs
	if ui ~= nil then
		closeDamageHelp(ui)
	end
	local unitId = selectedUnitId
	local stats = if unitId ~= nil then UnitData.getUnit(unitId) else nil
	if unitId == nil or stats == nil then
		return
	end
	ElementInfoBridge.Open({
		UnitId = unitId,
		ElementType = stats.ElementType,
		Grade = stats.Grade,
	})
end

local function onFilter(index: number)
	local filterName = FILTER_ORDER[index]
	if filterName == nil or filterName == listFilter then
		return
	end
	listFilter = filterName
	pinnedOrder = nil
	renderLatest()
end

local function onSort()
	local current = table.find(SORT_ORDER, sortMode) or 1
	sortMode = SORT_ORDER[current % #SORT_ORDER + 1]
	pinnedOrder = nil
	renderLatest()
end


local function pickInitialSelection(data: PlayerData?)
	if selectedUnitId ~= nil then
		return
	end
	if data ~= nil then
		for slotIndex = 1, DeckDataUtil.SLOT_COUNT do
			local unitId = DeckDataUtil.getSlotUnitId(activeDeck(data), slotIndex)
			if unitId > 0 then
				selectedUnitId = unitId
				return
			end
		end
	end
	local first = collectionEntries[1]
	if first ~= nil then
		selectedUnitId = first.UnitId
	end
end

local function buildCollection(ui: UnitDeckGuiRefs, template: Frame)
	for index, unitId in DeckScreenState.getCollectionUnitIds() do
		local card = UnitDeckGuiBuilder.createCollectionCard(ui.Collection, index)
		local unitCard = createUnitCard(card.SlotHost, template, unitId, 1)
		if unitCard == nil then
			card.Button:Destroy()
			continue
		end
		card.Button.Activated:Connect(function()
			selectUnit(unitId)
		end)
		table.insert(collectionEntries, {
			UnitId = unitId,
			Card = card,
			UnitCard = unitCard,
		})
	end
	ui.Collection.CanvasSize =
		UDim2.fromOffset(0, UnitDeckGuiLayout.collectionCanvasHeight(#collectionEntries))
end

local function onPlayerData(data: PlayerData)
	local ui = refs
	if ui ~= nil then
		UnitDeckLevelUpCue.noteResult(ui, data)
	end
	local granted: { number } = {}
	for unitId in robuxAwaiting do
		if data.Units[PlayerDataSchema.unitKey(unitId)] ~= nil then
			table.insert(granted, unitId)
		end
	end
	for _, unitId in granted do
		robuxAwaiting[unitId] = nil
	end
	local deck = activeDeck(data)
	local claimed = false
	if actionPending and DeckScreenState.captureSnapshot(data, selectedUnitId, deck) ~= actionSnapshot then
		claimed = UnitDeckEquipCue.claim(actionToken, equipView.deckKey(), function(slotIndex: number, unitId: number)
			return DeckDataUtil.getSlotUnitId(deck, slotIndex) == unitId
		end)
		saveFailed = false
		finishAction()
	end
	pickInitialSelection(data)
	render(data)
	if claimed and ui ~= nil and ui.ScreenGui.Enabled then
		local arrivedUnitId = UnitDeckEquipCue.flightUnitId()
		if arrivedUnitId ~= nil then
			UnitDeckEquipCue.begin(ui, equipView.flySource(ui, arrivedUnitId), SettingsController.getEffective().ReducedVFX, renderLatest)
		end
	end
end

local function bindControls(ui: UnitDeckGuiRefs)
	for slotIndex, slot in ui.DeckSlots do
		UnitDeckEquipCue.bindSlot(slotIndex, slot)
		slot.Button.Activated:Connect(function()
			onDeckSlot(slotIndex)
		end)
	end
	for index, button in ui.FilterButtons do
		button.Activated:Connect(function()
			onFilter(index)
		end)
	end
	ui.SortButton.Activated:Connect(onSort)
	ui.LevelUpButton.Activated:Connect(onLevelUp)
	ui.SupportButton.Activated:Connect(function()
		if actionPending or portraitExpanded then
			return
		end
		local data = PlayerDataController.get()
		local player = Players.LocalPlayer
		local unitId = selectedUnitId
		if data == nil or player == nil or unitId == nil then
			return
		end
		UnitDeckLevelSupport.open(ui, data, unitId, player, function()
			local latest = PlayerDataController.get()
			if latest ~= nil then
				render(latest)
			end
		end)
	end)
	ui.EquipButton.Activated:Connect(onEquip)
	ui.ElementInfoButton.Activated:Connect(onElementInfo)
	ui.DamageTypeButton.Activated:Connect(function()
		if portraitExpanded then
			return
		end
		local player = Players.LocalPlayer
		local unitId = selectedUnitId
		local stats = if unitId ~= nil then UnitData.getUnit(unitId) else nil
		if player == nil or stats == nil then
			return
		end
		if helpKind == "Damage" then
			closeDamageHelp(ui)
			return
		end
		openDamageHelp(ui, player, stats)
	end)
	ui.AttackTypeButton.Activated:Connect(function()
		if portraitExpanded then
			return
		end
		local player = Players.LocalPlayer
		local unitId = selectedUnitId
		local stats = if unitId ~= nil then UnitData.getUnit(unitId) else nil
		if player == nil or stats == nil then
			return
		end
		if helpKind == "Attack" then
			closeDamageHelp(ui)
			return
		end
		openAttackTypeHelp(ui, player, stats)
	end)
	ui.DamageHelpCatcher.Activated:Connect(function()
		closeDamageHelp(ui)
	end)
	ui.PortraitExpandButton.Activated:Connect(function()
		tweenPortrait(ui, not portraitExpanded)
	end)
end

function UnitDeckScreenController.prepareNormalEdit()
	openedFrom = "Main"
	if editingAreaId == nil and not saveFailed then
		return
	end
	editingAreaId = nil
	saveFailed = false
	renderLatest()
end

function UnitDeckScreenController.openElement(areaId: number)
	if not ElementDungeonDecks.isElementArea(areaId) then
		return
	end
	openedFrom = "Element"
	editingAreaId = areaId
	saveFailed = false
	pinnedOrder = nil
	if not GuiController.show("UnitDeck") then
		editingAreaId = nil
		return
	end
	renderLatest()
end

-- 레이드 파티 대기실의 '덱 편집'에서 엽니다. 닫으면 대기실로 돌아갑니다.
function UnitDeckScreenController.openRaid(areaId: number)
	if not RaidDeck.isRaidArea(areaId) then
		return
	end
	openedFrom = "Raid"
	editingAreaId = areaId
	saveFailed = false
	pinnedOrder = nil
	if not GuiController.show("UnitDeck") then
		editingAreaId = nil
		return
	end
	renderLatest()
end

function UnitDeckScreenController.isSaving(): boolean
	return actionPending
end

function UnitDeckScreenController.onSaveStateChanged(listener: () -> ()): () -> ()
	table.insert(saveListeners, listener)
	return function()
		local index = table.find(saveListeners, listener)
		if index ~= nil then
			table.remove(saveListeners, index)
		end
	end
end

function UnitDeckScreenController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	task.spawn(function()
		local player = Players.LocalPlayer
		local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
		local ui = UnitDeckGuiBuilder.build(playerGui)
		refs = ui
		ItemIconUtil.apply(ui.LevelUpRobuxIcon, UIIconIds.Robux)
		ui.LevelUpRobuxIcon.ImageColor3 = MintTextStyle.Ink

		DeveloperProductPrice.onChanged(function()
			if ui.ScreenGui.Enabled then
				renderLatest()
			end
		end)
		-- 구매창이 닫혀도 유닛을 주지 않습니다. 성공이면 서버 보유 데이터가 올 때까지 재구매만 막습니다.
		MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId: number, productId: number, isPurchased: boolean)
			local player = Players.LocalPlayer
			local prompt = robuxPrompt
			if player == nil or userId ~= player.UserId or prompt == nil or prompt.ProductId ~= productId then
				return
			end
			robuxPrompt = nil
			if isPurchased then
				robuxAwaiting[prompt.UnitId] = true
			end
			renderLatest()
		end)

		ui.ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(function()
			ui.DimGui.Enabled = ui.ScreenGui.Enabled
			if ui.ScreenGui.Enabled then
				task.defer(function()
					applyLayout()
					refreshRobuxPrice(selectedUnitId)
					renderLatest()
				end)
				return
			end
			ElementInfoBridge.Close()
			closeDeckMenu()
			closeDamageHelp(ui)
			resetPortraitExpand(ui)
			UnitDeckLevelUpCue.clear(ui)
			UnitDeckEquipCue.cancel(ui)
			if pickUnitId ~= nil then
				exitPick()
			end
			renderLatest()
		end)
		-- 팝업이 떠 있는 동안 휠 입력으로 뒤쪽 컬렉션이 움직이지 않게 합니다. 스크롤 위치는 그대로 둡니다.
		ElementInfoBridge.OpenChanged = function(isOpen: boolean)
			ui.Collection.ScrollingEnabled = not isOpen
		end
		ui.SafeRoot:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			local flying = UnitDeckEquipCue.hasFlight()
			applyLayout()
			if flying then
				UnitDeckEquipCue.cancel(ui)
				renderLatest()
			end
		end)
		ui.ScreenGui.Destroying:Connect(function()
			cancelPortraitTween()
			UnitDeckLevelUpCue.clear(ui)
			UnitDeckEquipCue.cancel(ui)
		end)
		ui.CloseButton.Activated:Connect(function()
			closeDeckMenu()
			local returnTo = openedFrom
			editingAreaId = nil
			saveFailed = false
			renderLatest()
			if returnTo == "Raid" then
				require(Controllers:WaitForChild("RaidPartyUIController")).returnFromDeck()
				return
			end
			if returnTo == "Element" then
				GuiController.showElementDungeon()
				local entry = require(Controllers:WaitForChild("ElementDungeonEntryUIController"))
				entry.refreshAfterDeckEdit()
				return
			end
			GuiController.showMainDeck()
		end)

		applyStaticText(ui, player)
		Localization.onChanged(function()
			if ui.ScreenGui.Parent == nil then
				return
			end
			applyStaticText(ui, player)
			renderLatest()
		end)
		clearDetail(ui)
		applyLayout()

		local template = UnitTemplateUtil.waitForTemplate()
		if template == nil then
			warn(`[{CONTEXT_NAME}] Shared.ui.UnitTemplate 을 찾지 못해 유닛 카드를 만들 수 없습니다.`)
			return
		end
		unitTemplate = template
		buildCollection(ui, template)
		bindControls(ui)
		PlayerDataController.onChanged(onPlayerData)
	end)
end

return UnitDeckScreenController
