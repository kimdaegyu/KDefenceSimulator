--!strict
--[[
	UnitDeckGuiUIController (Client)
	역할: StarterGui.UnitDeckGui 를 PlayerData 와 동기화합니다.
	      컬렉션 카드와 장착 슬롯은 Shared.ui.UnitTemplate 을 복제해 넣습니다.
	      구매·레벨업·장착 조건과 RemoteEvent 는 기존 DeckService 규칙을 그대로 사용합니다.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Enums = require(Shared:WaitForChild("Enums"))
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local GradeData = require(Data:WaitForChild("GradeData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local ElementInfoBridge = require(Controllers:WaitForChild("ElementInfoBridge"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local DeckDataUtil = require(Util:WaitForChild("DeckDataUtil"))
local DeckScreenState = require(Util:WaitForChild("DeckScreenState"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local StatUtil = require(Util:WaitForChild("StatUtil"))
local UIImageUtil = require(Util:WaitForChild("UIImageUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitPortraitUtil = require(Util:WaitForChild("UnitPortraitUtil"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))

type PlayerData = DeckScreenState.PlayerData
type FilterName = DeckScreenState.FilterName
type UpgradeView = DeckScreenState.UpgradeView
type UnitCardRefs = UnitTemplateUtil.UnitCardRefs

type DeckSlotRefs = {
	Button: TextButton,
	Host: Frame,
	Stroke: UIStroke,
	Card: UnitCardRefs?,
	UnitId: number,
	BasePosition: UDim2,
}

type CollectionCardRefs = {
	Button: TextButton,
	Host: Frame,
	Stroke: UIStroke,
	Footer: Frame,
	Card: UnitCardRefs,
	UnitId: number,
}

type StatRefs = {
	TitleLabel: TextLabel,
	ValueLabel: TextLabel,
	AddValueLabel: TextLabel,
	Icon: ImageLabel,
}

type UnitDeckRefs = {
	ScreenGui: ScreenGui,
	MainPanel: Frame,
	TitleLabel: TextLabel,
	GoldIcon: ImageLabel,
	GoldAmount: TextLabel,
	PlusButton: ImageButton,
	CloseButton: TextButton,
	GhostOrnament: ImageLabel?,
	FilterButtons: { [FilterName]: TextButton },
	SortButton: TextButton,
	FilterRow: Frame,
	CollectionScroll: ScrollingFrame,
	CollectionGrid: UIGridLayout,
	DeckTitle: TextLabel,
	DeckCount: TextLabel,
	DeckHeader: Frame,
	DeckScroll: GuiObject,
	DeckSlots: { DeckSlotRefs },
	InfoColumn: Frame,
	DetailScroll: GuiObject,
	NameLabel: TextLabel,
	LevelLabel: TextLabel,
	GradeTitle: TextLabel,
	GradeValue: TextLabel,
	UnitTypeTitle: TextLabel,
	UnitTypeValue: TextLabel,
	Portrait: ImageLabel,
	PortraitFallback: TextLabel,
	ElementIcon: ImageLabel,
	ElementName: TextLabel,
	ElementInfoButton: TextButton,
	FragmentRow: Frame,
	Stats: { StatRefs },
	StatFrame: Frame,
	StatGrid: UIGridLayout,
	LevelUpButton: TextButton,
	LevelUpLabel: TextLabel,
	LevelUpPrice: TextLabel,
	LevelUpIcon: ImageLabel,
	EquipButton: TextButton,
	CollectionTemplate: TextButton,
}

local CONTEXT_NAME = "UnitDeckGuiUIController"
local SCREEN_GUI_NAME = "UnitDeckGui"
local MIN_TEXT_SIZE = 18
local CARD_PAD = 8
local ACTION_TIMEOUT_SECONDS = 1.8
local MIN_CELL_WIDTH = 108
local DECK_SLOT_PREFER = 96
local LOCKED_TRANSPARENCY = 0.45
local FOOTER_HEIGHT_WIDE = 68
local FOOTER_HEIGHT_NARROW = 84

local MINT_COLOR = Color3.fromRGB(98, 234, 212)
local INK_COLOR = Color3.fromRGB(22, 18, 36)
local TEXT_COLOR = Color3.fromRGB(245, 247, 251)
local CARD_COLOR = Color3.fromRGB(33, 28, 48)
local PURPLE_COLOR = Color3.fromRGB(118, 91, 159)
local TEXT_STROKE_COLOR = Color3.fromRGB(16, 12, 26)
local UNEQUIP_COLOR = Color3.fromRGB(98, 70, 168)
local DISABLED_BUTTON_COLOR = ColorConstants.Hud.CostLocked
local DISABLED_TEXT_COLOR = ColorConstants.Hud.TextMuted
local INSUFFICIENT_TEXT_COLOR = ColorConstants.Hud.ResultLose

local ITEM_ID_GOLD = 1
local ITEM_ID_PLUS = 10051
local ITEM_ID_CLOSE = 10050
local ITEM_ID_INFO = 10056
local ITEM_ID_CHECK = 10057
local ITEM_ID_LOCK = 10055
local ITEM_ID_FRAGMENT = 10041
local STAT_ITEM_IDS = { 10023, 10024, 10025, 10026, 10027, 10028 }

local FILTER_ORDER: { FilterName } = { "All", "Owned", "Equipped" }

local UnitDeckGuiUIController = {}

local uiRefs: UnitDeckRefs? = nil
local collectionCards: { CollectionCardRefs } = {}
local selectedUnitId: number? = nil
local listFilter: FilterName = "All"
local actionPending = false
local actionToken = 0
local actionSnapshot = ""
local previewRequestId = 0
local loadedPreviewUnitId: number? = nil
local isPickMode = false
local pickUnitId: number? = nil
local shakeTweens: { Tween } = {}
local isInitialized = false
local isDataBound = false
local listLayoutsRemoved = false
local unitTemplateSource: Frame? = nil

local function textOrEmpty(key: string, player: Player): string
	local value = Localization.getTextAsync(key, player)
	if value == key then
		return ""
	end
	return value
end

local function ensureTextStroke(gui: TextLabel | TextButton | TextBox)
	local stroke = gui:FindFirstChild("TextStroke")
	if stroke == nil or not stroke:IsA("UIStroke") then
		local created = Instance.new("UIStroke")
		created.Name = "TextStroke"
		created.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
		created.Parent = gui
		stroke = created
	end
	if stroke:IsA("UIStroke") then
		stroke.Color = TEXT_STROKE_COLOR
		stroke.Thickness = 1
		stroke.Transparency = 0.2
	end
end

local function isInsideUnitTemplate(instance: Instance): boolean
	local current = instance.Parent
	while current ~= nil do
		if current.Name == "UnitTemplate" then
			return true
		end
		current = current.Parent
	end
	return false
end

local function enforceReadableText(root: Instance)
	for _, descendant in root:GetDescendants() do
		if isInsideUnitTemplate(descendant) then
			continue
		end
		if descendant:IsA("TextLabel") or descendant:IsA("TextButton") or descendant:IsA("TextBox") then
			descendant.TextScaled = false
			if descendant.TextSize < MIN_TEXT_SIZE then
				descendant.TextSize = MIN_TEXT_SIZE
			end
			ensureTextStroke(descendant)
		end
	end
end

local function warnMissing(path: string): nil
	warn(`[{CONTEXT_NAME}] {path} 을 찾지 못했습니다.`)
	return nil
end

local function asFrame(parent: Instance, name: string): Frame?
	local child = parent:FindFirstChild(name)
	if child ~= nil and child:IsA("Frame") then
		return child
	end
	return warnMissing(`{parent.Name}.{name}`)
end

local function asTextLabel(parent: Instance, name: string): TextLabel?
	local child = parent:FindFirstChild(name)
	if child ~= nil and child:IsA("TextLabel") then
		return child
	end
	return warnMissing(`{parent.Name}.{name}`)
end

local function asTextButton(parent: Instance, name: string): TextButton?
	local child = parent:FindFirstChild(name)
	if child ~= nil and child:IsA("TextButton") then
		return child
	end
	return warnMissing(`{parent.Name}.{name}`)
end

local function asPane(parent: Instance, name: string): GuiObject?
	local child = parent:FindFirstChild(name)
	if child ~= nil and (child:IsA("Frame") or child:IsA("ScrollingFrame")) then
		return child
	end
	return warnMissing(`{parent.Name}.{name}`)
end

local function lockPane(pane: GuiObject)
	if not pane:IsA("ScrollingFrame") then
		return
	end
	pane.ScrollingEnabled = false
	pane.ScrollBarThickness = 0
	pane.AutomaticCanvasSize = Enum.AutomaticSize.None
	pane.CanvasSize = UDim2.fromScale(1, 0)
	pane.CanvasPosition = Vector2.zero
	pane.ElasticBehavior = Enum.ElasticBehavior.Never
end

local function asImageLabel(parent: Instance, name: string): ImageLabel?
	local child = parent:FindFirstChild(name)
	if child ~= nil and child:IsA("ImageLabel") then
		return child
	end
	return warnMissing(`{parent.Name}.{name}`)
end

local function applyIcon(image: ImageLabel | ImageButton, itemId: number)
	local applied = ItemIconUtil.apply(image, itemId)
	image.ImageTransparency = if applied then 0 else 1
	image.ScaleType = Enum.ScaleType.Fit
end

local function formatStatNumber(value: number): string
	if value == math.floor(value) then
		return tostring(math.floor(value))
	end
	return string.format("%.1f", value)
end

local function formatAddValue(currentValue: number, nextValue: number): string?
	local delta = nextValue - currentValue
	if delta <= 0 then
		return nil
	end
	return `+{formatStatNumber(delta)}`
end

local function moveTypeText(moveType: Enums.MoveType, player: Player): string
	if moveType == Enums.MoveType.Fix then
		return textOrEmpty(LocalizationKeys.UI.Deck.Building, player)
	end
	if moveType == Enums.MoveType.Fire then
		return textOrEmpty(LocalizationKeys.UI.Deck.Skill, player)
	end
	return textOrEmpty(LocalizationKeys.UI.Deck.Unit, player)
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

local function statusText(view: UpgradeView, player: Player): (string, Color3)
	if view.Status == "Unowned" then
		return textOrEmpty(LocalizationKeys.UI.Deck.Unowned, player), TEXT_COLOR
	end
	if view.Status == "MaxLevel" then
		return textOrEmpty(LocalizationKeys.UI.Deck.MaxReached, player), TEXT_COLOR
	end
	if view.Status == "CanLevelUp" then
		return textOrEmpty(LocalizationKeys.UI.Deck.LevelUpReady, player), MINT_COLOR
	end
	if view.FragmentsReady then
		return textOrEmpty(LocalizationKeys.UI.Deck.FragmentsReady, player), MINT_COLOR
	end
	return "", TEXT_COLOR
end

local function fragmentCountText(view: UpgradeView): string
	if view.OwnedFragments == nil then
		return ""
	end
	if view.RequiredFragments == nil then
		return tostring(view.OwnedFragments)
	end
	return `{view.OwnedFragments} / {view.RequiredFragments}`
end

local function applyFragmentBlock(root: Instance, view: UpgradeView, player: Player, equipped: boolean)
	local countLabel = root:FindFirstChild("CountLabel")
	if countLabel ~= nil and countLabel:IsA("TextLabel") then
		countLabel.Text = fragmentCountText(view)
		countLabel.TextSize = MIN_TEXT_SIZE
		countLabel.TextScaled = false
	end

	local statusLabel = root:FindFirstChild("StatusLabel")
	if statusLabel ~= nil and statusLabel:IsA("TextLabel") then
		local label, color = statusText(view, player)
		statusLabel.Text = label
		statusLabel.TextColor3 = color
		statusLabel.TextSize = MIN_TEXT_SIZE
		statusLabel.TextScaled = false
	end

	local gauge = root:FindFirstChild("Gauge")
	if gauge ~= nil and gauge:IsA("Frame") then
		local ratio = view.GaugeRatio
		gauge.Visible = ratio ~= nil
		gauge.BackgroundColor3 = Color3.fromRGB(54, 46, 78)
		gauge.BackgroundTransparency = 0
		gauge.ClipsDescendants = true
		local fill = gauge:FindFirstChild("Fill")
		if fill ~= nil and fill:IsA("Frame") and ratio ~= nil then
			fill.Size = UDim2.fromScale(ratio, 1)
			fill.BackgroundColor3 = if view.FragmentsReady or view.Status == "CanLevelUp" then MINT_COLOR else PURPLE_COLOR
		end
	end
	if countLabel ~= nil and countLabel:IsA("TextLabel") then
		countLabel.TextXAlignment = if view.RequiredFragments ~= nil then Enum.TextXAlignment.Right else Enum.TextXAlignment.Left
	end

	local lockIcon = root:FindFirstChild("LockIcon")
	if lockIcon ~= nil and lockIcon:IsA("ImageLabel") then
		lockIcon.Visible = view.Status == "Unowned"
	end
	local equippedIcon = root:FindFirstChild("EquippedIcon")
	if equippedIcon ~= nil and equippedIcon:IsA("ImageLabel") then
		equippedIcon.Visible = equipped and view.Status ~= "Unowned"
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

local function applyCardOwnership(card: UnitCardRefs, owned: boolean, level: number)
	if owned then
		UnitTemplateUtil.applyOwned(card, level)
		card.LevelText.Visible = true
		dimAttribute(card, false)
		return
	end

	UnitTemplateUtil.applyOwned(card, 1)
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

local function setOuterStroke(stroke: UIStroke, selected: boolean)
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	if selected then
		stroke.Color = MINT_COLOR
		stroke.Thickness = 3
		stroke.Transparency = 0
		return
	end
	stroke.Color = PURPLE_COLOR
	stroke.Thickness = 2
	stroke.Transparency = 1
end

local purchaseRemote: RemoteEvent? = nil
local assignRemote: RemoteEvent? = nil
local removeRemote: RemoteEvent? = nil

local function ensureRemotes()
	if purchaseRemote ~= nil and assignRemote ~= nil and removeRemote ~= nil then
		return
	end
	local folder = ReplicatedStorage:FindFirstChild("DeckRemotes")
	if folder == nil then
		folder = ReplicatedStorage:WaitForChild("DeckRemotes", 30)
	end
	if folder == nil then
		return
	end
	local purchase = folder:FindFirstChild("PurchaseOrLevelUpUnit")
	local assign = folder:FindFirstChild("AssignDeckUnit")
	local remove = folder:FindFirstChild("RemoveDeckUnit")
	if purchase ~= nil and purchase:IsA("RemoteEvent") then
		purchaseRemote = purchase
	end
	if assign ~= nil and assign:IsA("RemoteEvent") then
		assignRemote = assign
	end
	if remove ~= nil and remove:IsA("RemoteEvent") then
		removeRemote = remove
	end
end

local function finishAction()
	actionPending = false
	actionToken += 1
	actionSnapshot = ""
end

local applyButtons: (PlayerData) -> ()
local render: (PlayerData) -> ()

local function beginAction(data: PlayerData): boolean
	if actionPending then
		return false
	end
	actionPending = true
	actionToken += 1
	local token = actionToken
	actionSnapshot = DeckScreenState.captureSnapshot(data, selectedUnitId)
	applyButtons(data)
	task.delay(ACTION_TIMEOUT_SECONDS, function()
		if actionToken ~= token then
			return
		end
		actionPending = false
		local latest = PlayerDataController.get()
		if latest ~= nil then
			applyButtons(latest)
		end
	end)
	return true
end

local function stopShake(refs: UnitDeckRefs)
	for _, tween in shakeTweens do
		tween:Cancel()
	end
	table.clear(shakeTweens)
	for _, slot in refs.DeckSlots do
		slot.Button.Position = slot.BasePosition
	end
end

local function startShake(refs: UnitDeckRefs)
	stopShake(refs)
	for _, slot in refs.DeckSlots do
		local base = slot.BasePosition
		local left = UDim2.fromOffset(base.X.Offset - 5, base.Y.Offset)
		local right = UDim2.fromOffset(base.X.Offset + 5, base.Y.Offset)
		local leftTween = TweenService:Create(slot.Button, TweenInfo.new(0.12, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), { Position = left })
		local rightTween = TweenService:Create(slot.Button, TweenInfo.new(0.12, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), { Position = right })
		leftTween.Completed:Connect(function(state)
			if state == Enum.PlaybackState.Completed and isPickMode then
				rightTween:Play()
			end
		end)
		rightTween.Completed:Connect(function(state)
			if state == Enum.PlaybackState.Completed and isPickMode then
				leftTween:Play()
			end
		end)
		table.insert(shakeTweens, leftTween)
		table.insert(shakeTweens, rightTween)
		leftTween:Play()
	end
end

local function exitPick(refs: UnitDeckRefs?)
	isPickMode = false
	pickUnitId = nil
	if refs ~= nil then
		stopShake(refs)
	end
end

local function requestAssign(unitId: number, slotIndex: number)
	ensureRemotes()
	if assignRemote == nil then
		finishAction()
		return
	end
	assignRemote:FireServer(unitId, slotIndex)
end

local function requestRemove(unitId: number)
	ensureRemotes()
	if removeRemote == nil then
		finishAction()
		return
	end
	removeRemote:FireServer(unitId)
end

local function requestLevel(unitId: number)
	ensureRemotes()
	if purchaseRemote == nil then
		finishAction()
		return
	end
	purchaseRemote:FireServer(unitId)
end

local function layoutFooter(footer: Frame, explicitWidth: number?)
	local icon = footer:FindFirstChild("FragmentIcon")
	local count = footer:FindFirstChild("CountLabel")
	local status = footer:FindFirstChild("StatusLabel")
	local gauge = footer:FindFirstChild("Gauge")
	local equipped = footer:FindFirstChild("EquippedIcon")
	local lockIcon = footer:FindFirstChild("LockIcon")
	local width = if explicitWidth ~= nil then explicitWidth else footer.AbsoluteSize.X
	local narrow = width >= 8 and width < 170
	local countWidth = 88
	if icon ~= nil and icon:IsA("GuiObject") then
		icon.Position = UDim2.fromOffset(4, 4)
		icon.Size = UDim2.fromOffset(28, 28)
	end
	if narrow then
		if count ~= nil and count:IsA("GuiObject") then
			count.AnchorPoint = Vector2.zero
			count.Position = UDim2.fromOffset(36, 4)
			count.Size = UDim2.new(1, -40, 0, 28)
		end
		if gauge ~= nil and gauge:IsA("GuiObject") then
			gauge.Position = UDim2.fromOffset(4, 36)
			gauge.Size = UDim2.new(1, -8, 0, 14)
			gauge.ZIndex = 2
		end
	else
		if count ~= nil and count:IsA("GuiObject") then
			count.AnchorPoint = Vector2.zero
			count.Position = UDim2.new(1, -(countWidth + 4), 0, 4)
			count.Size = UDim2.fromOffset(countWidth, 28)
		end
		if gauge ~= nil and gauge:IsA("GuiObject") then
			gauge.Position = UDim2.fromOffset(36, 11)
			gauge.Size = UDim2.new(1, -(36 + countWidth + 12), 0, 14)
			gauge.ZIndex = 2
		end
	end
	local statusY = if narrow then 56 else 36
	if equipped ~= nil and equipped:IsA("GuiObject") then
		equipped.AnchorPoint = Vector2.zero
		equipped.Position = UDim2.fromOffset(4, statusY)
		equipped.Size = UDim2.fromOffset(24, 24)
	end
	if lockIcon ~= nil and lockIcon:IsA("GuiObject") then
		lockIcon.Position = UDim2.fromOffset(4, statusY)
		lockIcon.Size = UDim2.fromOffset(24, 24)
	end
	if status ~= nil and status:IsA("GuiObject") then
		local statusX = if lockIcon ~= nil or equipped ~= nil then 32 else 0
		status.Position = UDim2.fromOffset(statusX, statusY)
		status.Size = UDim2.new(1, -(statusX + 4), 0, 24)
	end
end

local function footerHeight(width: number): number
	if width >= 8 and width < 170 then
		return FOOTER_HEIGHT_NARROW
	end
	return FOOTER_HEIGHT_WIDE
end

local function layoutCollectionCard(card: TextButton)
	local host = card:FindFirstChild("SlotHost")
	local footer = card:FindFirstChild("FragmentFooter")
	if host == nil or footer == nil or not host:IsA("GuiObject") or not footer:IsA("Frame") then
		return
	end
	local width = card.AbsoluteSize.X
	if width < 16 then
		return
	end
	local side = width - CARD_PAD * 2
	local footerH = footerHeight(side)
	host.Position = UDim2.fromOffset(CARD_PAD, CARD_PAD)
	host.Size = UDim2.fromOffset(side, side)
	footer.Position = UDim2.fromOffset(CARD_PAD, CARD_PAD + side + 6)
	footer.Size = UDim2.fromOffset(side, footerH)
	layoutFooter(footer, side)
end

local function safeMarker(playerGui: PlayerGui): Frame
	local probe = playerGui:FindFirstChild("UnitDeckSafeProbe")
	if probe == nil or not probe:IsA("ScreenGui") then
		local created = Instance.new("ScreenGui")
		created.Name = "UnitDeckSafeProbe"
		created.ResetOnSpawn = false
		created.DisplayOrder = 0
		created.Enabled = true
		created.IgnoreGuiInset = false
		created.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
		created.ClipToDeviceSafeArea = true
		created.Parent = playerGui
		probe = created
	end
	local marker = probe:FindFirstChild("SafeRect")
	if marker == nil or not marker:IsA("Frame") then
		local created = Instance.new("Frame")
		created.Name = "SafeRect"
		created.BackgroundTransparency = 1
		created.BorderSizePixel = 0
		created.Size = UDim2.fromScale(1, 1)
		created.Parent = probe
		marker = created
	end
	return marker
end

local function readSafeRect(): (Vector2?, Vector2?)
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	if playerGui == nil or not playerGui:IsA("PlayerGui") then
		return nil, nil
	end
	local marker = safeMarker(playerGui)
	local size = marker.AbsoluteSize
	if size.X < 1 or size.Y < 1 then
		return nil, nil
	end
	local origin = marker.AbsolutePosition
	local camera = workspace.CurrentCamera
	local viewport = if camera ~= nil then camera.ViewportSize else size
	local missingX = viewport.X - size.X
	local missingY = viewport.Y - size.Y
	if origin.X < 1 and origin.Y < 1 and (missingX > 8 or missingY > 8) then
		local topLeft = GuiService:GetGuiInset()
		local shiftX = topLeft.X
		local shiftY = topLeft.Y
		if missingX - shiftX > 8 then
			shiftX += (missingX - shiftX) / 2
		end
		origin = Vector2.new(shiftX, shiftY)
	end
	local screen = playerGui:FindFirstChild(SCREEN_GUI_NAME)
	if screen ~= nil and screen:IsA("GuiObject") then
		origin -= screen.AbsolutePosition
	end
	return origin, size
end

local function layoutFilters(refs: UnitDeckRefs, width: number): number
	local buttons: { TextButton } = {}
	for _, filterName in FILTER_ORDER do
		table.insert(buttons, refs.FilterButtons[filterName])
	end
	table.insert(buttons, refs.SortButton)
	local gap = 8
	local count = #buttons
	local buttonW = math.floor((width - gap * (count - 1)) / count)
	local rows = 1
	if buttonW < 88 then
		rows = 2
		buttonW = math.floor((width - gap) / 2)
	end
	buttonW = math.max(72, buttonW)
	local buttonH = 40
	for index, button in buttons do
		local column = if rows == 1 then index - 1 else (index - 1) % 2
		local row = if rows == 1 then 0 else math.floor((index - 1) / 2)
		button.Position = UDim2.fromOffset(column * (buttonW + gap), row * (buttonH + gap))
		button.Size = UDim2.fromOffset(buttonW, buttonH)
	end
	local height = rows * buttonH + (rows - 1) * gap
	refs.FilterRow.Size = UDim2.fromOffset(width, height)
	return height
end

local function layoutDeckSlots(refs: UnitDeckRefs, viewWidth: number, viewHeight: number)
	local pane = refs.DeckScroll
	lockPane(pane)
	local gap = 6
	local count = DeckDataUtil.SLOT_COUNT
	local slot = math.floor((viewWidth - 12 - gap * (count - 1)) / count)
	slot = math.min(slot, math.max(1, viewHeight - 8), DECK_SLOT_PREFER)
	slot = math.max(1, slot)
	local total = slot * count + gap * (count - 1)
	local x0 = math.max(6, math.floor((viewWidth - total) / 2))
	local y = math.max(4, math.floor((viewHeight - slot) / 2))
	for index, deckSlot in refs.DeckSlots do
		local pos = UDim2.fromOffset(x0 + (index - 1) * (slot + gap), y)
		deckSlot.BasePosition = pos
		deckSlot.Button.Size = UDim2.fromOffset(slot, slot)
		if not isPickMode then
			deckSlot.Button.Position = pos
		end
	end
	if isPickMode then
		startShake(refs)
	end
end

local function layoutCollectionGrid(refs: UnitDeckRefs, viewWidth: number?)
	local scroll = refs.CollectionScroll
	local viewW = if viewWidth ~= nil then viewWidth - 16 else scroll.AbsoluteSize.X - 16
	if viewW < MIN_CELL_WIDTH then
		viewW = math.max(MIN_CELL_WIDTH, refs.FilterRow.AbsoluteSize.X - 16)
	end
	local gap = 8
	local columns = math.clamp(math.floor((viewW + gap) / (MIN_CELL_WIDTH + gap)), 2, 5)
	local cellW = math.floor((viewW - gap * (columns - 1)) / columns)
	local side = math.max(1, cellW - CARD_PAD * 2)
	local cellH = CARD_PAD + side + 6 + footerHeight(side) + CARD_PAD
	refs.CollectionGrid.CellSize = UDim2.fromOffset(cellW, cellH)
	refs.CollectionGrid.CellPadding = UDim2.fromOffset(gap, gap)
	for _, card in collectionCards do
		layoutCollectionCard(card.Button)
	end
end

local function layoutStatCell(stat: Instance, rowH: number)
	if stat:IsA("GuiObject") then
		stat.ClipsDescendants = true
	end
	local iconFrame = stat:FindFirstChild("IconFrame")
	local title = stat:FindFirstChild("DamageTitleLabel")
	local value = stat:FindFirstChild("DamageValueLabel")
	local add = stat:FindFirstChild("AddValueLabel")
	local icon = if iconFrame ~= nil then iconFrame:FindFirstChild("ImageLabel") else nil
	local iconSize = math.clamp(rowH - 8, 16, 22)
	if iconFrame ~= nil and iconFrame:IsA("GuiObject") then
		iconFrame.AnchorPoint = Vector2.zero
		iconFrame.Position = UDim2.fromOffset(4, math.floor((rowH - iconSize) / 2))
		iconFrame.Size = UDim2.fromOffset(iconSize, iconSize)
	end
	if icon ~= nil and icon:IsA("GuiObject") then
		icon.Size = UDim2.fromScale(1, 1)
		icon.Position = UDim2.fromOffset(0, 0)
	end
	if title == nil or value == nil or add == nil then
		return
	end
	if not title:IsA("GuiObject") or not value:IsA("GuiObject") or not add:IsA("GuiObject") then
		return
	end
	local textX = iconSize + 8
	if rowH >= 52 then
		title.Position = UDim2.fromOffset(textX, 2)
		title.Size = UDim2.new(1, -(textX + 4), 0, 20)
		value.Position = UDim2.fromOffset(textX, 24)
		value.Size = UDim2.new(0.55, -(textX + 4), 0, 22)
		add.Position = UDim2.new(0.55, 0, 0, 24)
		add.Size = UDim2.new(0.45, -4, 0, 22)
	else
		title.Position = UDim2.fromOffset(textX, 0)
		title.Size = UDim2.new(0.38, -4, 1, 0)
		value.Position = UDim2.new(0.38, 0, 0, 0)
		value.Size = UDim2.new(0.3, 0, 1, 0)
		add.Position = UDim2.new(0.68, 0, 0, 0)
		add.Size = UDim2.new(0.32, -4, 1, 0)
	end
end

local function layoutDetail(refs: UnitDeckRefs, infoW: number, infoH: number)
	local detail = refs.DetailScroll
	lockPane(detail)
	local buttonH = if infoH >= 520 then 64 else 48
	local buttons = refs.LevelUpButton.Parent
	if buttons ~= nil and buttons:IsA("GuiObject") then
		buttons.AnchorPoint = Vector2.new(0, 1)
		buttons.Position = UDim2.new(0, 8, 1, -6)
		buttons.Size = UDim2.new(1, -16, 0, buttonH)
	end
	refs.LevelUpLabel.Position = UDim2.fromOffset(6, 2)
	refs.LevelUpLabel.Size = UDim2.new(1, -12, 0, 20)
	refs.LevelUpIcon.Position = UDim2.fromOffset(8, buttonH - 24)
	refs.LevelUpIcon.Size = UDim2.fromOffset(18, 18)
	refs.LevelUpPrice.Position = UDim2.fromOffset(30, buttonH - 26)
	refs.LevelUpPrice.Size = UDim2.new(1, -36, 0, 22)
	refs.EquipButton.TextYAlignment = Enum.TextYAlignment.Center

	local innerH = math.max(120, infoH - buttonH - 14)
	detail.Position = UDim2.fromOffset(8, 4)
	detail.Size = UDim2.fromOffset(math.max(40, infoW - 16), innerH)
	local padding = detail:FindFirstChildOfClass("UIPadding")
	if padding ~= nil then
		padding.PaddingTop = UDim.new(0, 0)
		padding.PaddingBottom = UDim.new(0, 0)
		padding.PaddingLeft = UDim.new(0, 0)
		padding.PaddingRight = UDim.new(0, 0)
	end
	local tight = innerH < 340
	local gap = if tight then 2 else 6
	local list = detail:FindFirstChildOfClass("UIListLayout")
	if list ~= nil then
		list.Padding = UDim.new(0, gap)
		list.FillDirection = Enum.FillDirection.Vertical
		list.SortOrder = Enum.SortOrder.LayoutOrder
	end

	local titleH = if tight then 58 else 72
	local elementH = if tight then 30 else 40
	local fragmentH = 62
	local gaps = gap * 4
	local rest = math.max(0, innerH - titleH - elementH - fragmentH - gaps)
	local minStatH = 22 * 3 + 4
	local maxStatH = 52 * 3 + 8
	local portraitH = math.clamp(math.floor(rest * 0.45), if tight then 28 else 72, 200)
	local statH = rest - portraitH
	if statH > maxStatH then
		statH = maxStatH
		portraitH = rest - statH
	elseif statH < minStatH then
		statH = math.min(minStatH, rest)
		portraitH = math.max(0, rest - statH)
	end

	local title = refs.NameLabel.Parent
	if title ~= nil and title:IsA("GuiObject") then
		title.Size = UDim2.new(1, 0, 0, titleH)
	end
	refs.NameLabel.Position = UDim2.fromOffset(0, 0)
	refs.NameLabel.Size = UDim2.new(1, 0, 0, 20)
	refs.NameLabel.TextSize = 20
	refs.LevelLabel.Position = UDim2.fromOffset(0, 20)
	refs.LevelLabel.Size = UDim2.new(1, 0, 0, 18)
	local grade = refs.GradeTitle.Parent
	local unitType = refs.UnitTypeTitle.Parent
	if grade ~= nil and grade:IsA("GuiObject") then
		grade.Position = UDim2.fromOffset(0, titleH - 20)
		grade.Size = UDim2.new(0.5, -4, 0, 20)
	end
	if unitType ~= nil and unitType:IsA("GuiObject") then
		unitType.Position = UDim2.new(0.5, 4, 0, titleH - 20)
		unitType.Size = UDim2.new(0.5, -4, 0, 20)
	end

	local portraitFrame = refs.Portrait.Parent
	if portraitFrame ~= nil and portraitFrame:IsA("GuiObject") then
		portraitFrame.Size = UDim2.new(1, 0, 0, portraitH)
	end
	refs.Portrait.Size = UDim2.fromScale(1, 1)
	refs.Portrait.Position = UDim2.fromOffset(0, 0)

	local element = refs.ElementName.Parent
	if element ~= nil and element:IsA("GuiObject") then
		element.Size = UDim2.new(1, 0, 0, elementH)
	end
	local iconSize = math.min(24, elementH - 6)
	refs.ElementIcon.AnchorPoint = Vector2.new(0, 0.5)
	refs.ElementIcon.Position = UDim2.new(0, 6, 0.5, 0)
	refs.ElementIcon.Size = UDim2.fromOffset(iconSize, iconSize)
	local infoButtonW = math.min(132, math.max(72, math.floor(infoW * 0.38)))
	refs.ElementInfoButton.AnchorPoint = Vector2.new(1, 0.5)
	refs.ElementInfoButton.Position = UDim2.new(1, -4, 0.5, 0)
	refs.ElementInfoButton.Size = UDim2.fromOffset(infoButtonW, math.max(28, elementH - 6))
	refs.ElementName.Position = UDim2.fromOffset(iconSize + 12, 0)
	refs.ElementName.Size = UDim2.new(1, -(iconSize + infoButtonW + 24), 1, 0)

	refs.FragmentRow.Size = UDim2.new(1, 0, 0, fragmentH)
	layoutFooter(refs.FragmentRow, math.max(0, infoW - 16))

	local rowH = math.max(18, math.floor((statH - 8) / 3))
	refs.StatFrame.Size = UDim2.new(1, 0, 0, statH)
	local cellW = math.max(40, math.floor((math.max(80, infoW - 16) - 4) / 2))
	refs.StatGrid.CellPadding = UDim2.fromOffset(4, 4)
	refs.StatGrid.CellSize = UDim2.fromOffset(cellW, rowH)
	refs.StatGrid.FillDirectionMaxCells = 2
	for index = 1, 6 do
		local stat = refs.StatFrame:FindFirstChild(`Stat{index}`)
		if stat ~= nil then
			layoutStatCell(stat, rowH)
		end
	end
end

local function layout(refs: UnitDeckRefs)
	local origin, safeSize = readSafeRect()
	if origin == nil or safeSize == nil then
		task.defer(function()
			if uiRefs == refs then
				layout(refs)
			end
		end)
		return
	end

	local margin = 12
	local panelW = math.max(280, math.min(1080, safeSize.X - margin * 2))
	local panelH = math.max(280, math.min(700, safeSize.Y - margin * 2))
	local panelX = origin.X + math.floor((safeSize.X - panelW) / 2)
	local panelY = origin.Y + math.floor((safeSize.Y - panelH) / 2)
	local panel = refs.MainPanel
	panel.AnchorPoint = Vector2.zero
	panel.Position = UDim2.fromOffset(panelX, panelY)
	panel.Size = UDim2.fromOffset(panelW, panelH)

	local headerBand = if panelH < 560 then 52 else 64
	local header = panel:FindFirstChild("Header")
	if header ~= nil and header:IsA("GuiObject") then
		header.Position = UDim2.fromOffset(12, 8)
		header.Size = UDim2.fromOffset(panelW - 24, headerBand)
	end
	refs.CloseButton.AnchorPoint = Vector2.new(1, 0.5)
	refs.CloseButton.Position = UDim2.new(1, 0, 0.5, 0)
	refs.CloseButton.Size = UDim2.fromOffset(44, 44)
	local goldW = math.clamp(panelW - 240, 150, 200)
	local gold = refs.GoldAmount.Parent
	if gold ~= nil and gold:IsA("GuiObject") then
		gold.AnchorPoint = Vector2.new(1, 0.5)
		gold.Position = UDim2.new(1, -52, 0.5, 0)
		gold.Size = UDim2.fromOffset(goldW, 44)
	end
	refs.TitleLabel.Position = UDim2.fromOffset(56, math.max(0, math.floor((headerBand - 32) / 2)))
	refs.TitleLabel.Size = UDim2.new(1, -(goldW + 120), 0, 32)

	local bodyTop = headerBand + 16
	local bodyW = panelW - 24
	local bodyH = math.max(160, panelH - bodyTop - 12)
	local body = panel:FindFirstChild("Body")
	if body ~= nil and body:IsA("GuiObject") then
		body.Position = UDim2.fromOffset(12, bodyTop)
		body.Size = UDim2.fromOffset(bodyW, bodyH)
	end

	local collection = refs.CollectionScroll.Parent
	if collection == nil or not collection:IsA("GuiObject") then
		return
	end
	collection.ClipsDescendants = true
	local infoW = math.clamp(math.floor(bodyW * 0.36), 240, 420)
	if bodyW - infoW - 12 < 220 then
		infoW = math.max(200, bodyW - 220 - 12)
	end
	local columnW = bodyW - infoW - 12
	local columnH = bodyH
	collection.Position = UDim2.fromOffset(0, 0)
	collection.Size = UDim2.fromOffset(columnW, columnH)
	refs.InfoColumn.Position = UDim2.fromOffset(columnW + 12, 0)
	refs.InfoColumn.Size = UDim2.fromOffset(infoW, columnH)

	local filterH = layoutFilters(refs, columnW)
	local deckHeaderH = 28
	local deckGap = 6
	local deckSlot = math.floor((columnW - 12 - deckGap * (DeckDataUtil.SLOT_COUNT - 1)) / DeckDataUtil.SLOT_COUNT)
	deckSlot = math.clamp(deckSlot, 28, DECK_SLOT_PREFER)
	local deckScrollH = deckSlot + 10
	local scrollH = math.max(36, columnH - filterH - 8 - deckHeaderH - deckScrollH)
	refs.CollectionScroll.ScrollingEnabled = true
	refs.CollectionScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	refs.CollectionScroll.ScrollBarThickness = 6
	refs.FilterRow.Position = UDim2.fromOffset(0, 0)
	refs.CollectionScroll.Position = UDim2.fromOffset(0, filterH + 8)
	refs.CollectionScroll.Size = UDim2.fromOffset(columnW, scrollH)
	refs.DeckHeader.AnchorPoint = Vector2.zero
	refs.DeckHeader.Position = UDim2.fromOffset(0, filterH + 8 + scrollH)
	refs.DeckHeader.Size = UDim2.fromOffset(columnW, deckHeaderH)
	refs.DeckScroll.AnchorPoint = Vector2.zero
	refs.DeckScroll.Position = UDim2.fromOffset(0, filterH + 8 + scrollH + deckHeaderH)
	refs.DeckScroll.Size = UDim2.fromOffset(columnW, deckScrollH)

	layoutCollectionGrid(refs, columnW)
	layoutDeckSlots(refs, columnW, deckScrollH)
	layoutDetail(refs, infoW, columnH)
	task.defer(function()
		if uiRefs ~= refs then
			return
		end
		layoutCollectionGrid(refs, columnW)
		layoutDeckSlots(refs, columnW, deckScrollH)
		layoutDetail(refs, infoW, columnH)
	end)
end

local function clearInfo(refs: UnitDeckRefs)
	refs.NameLabel.Text = ""
	refs.LevelLabel.Text = ""
	refs.GradeValue.Text = ""
	refs.UnitTypeValue.Text = ""
	refs.ElementName.Text = ""
	previewRequestId += 1
	loadedPreviewUnitId = nil
	UnitPortraitUtil.clear(refs.Portrait)
	refs.Portrait.ImageTransparency = 1
	refs.PortraitFallback.Visible = false
	refs.PortraitFallback.Text = ""
	for _, stat in refs.Stats do
		stat.ValueLabel.Text = ""
		stat.AddValueLabel.Text = ""
	end
end

local function applyPortrait(refs: UnitDeckRefs, unitId: number, player: Player)
	previewRequestId += 1
	local requestId = previewRequestId
	local portrait = refs.Portrait
	local applied = UnitPortraitUtil.apply(portrait, unitId)
	if requestId ~= previewRequestId or selectedUnitId ~= unitId then
		return
	end
	if not applied then
		applied = UnitIconUtil.apply(portrait, unitId)
	end
	if requestId ~= previewRequestId or selectedUnitId ~= unitId then
		return
	end
	portrait.ScaleType = Enum.ScaleType.Fit
	if applied then
		portrait.ImageTransparency = 0
		refs.PortraitFallback.Visible = false
		refs.PortraitFallback.Text = ""
	else
		UnitPortraitUtil.clear(portrait)
		portrait.Image = ""
		portrait.ImageTransparency = 1
		local failed = textOrEmpty(LocalizationKeys.UI.Deck.PortraitFailed, player)
		refs.PortraitFallback.Text = failed
		refs.PortraitFallback.Visible = failed ~= ""
	end
	loadedPreviewUnitId = unitId
end

local function applyInfo(refs: UnitDeckRefs, data: PlayerData, player: Player)
	local unitId = selectedUnitId
	if unitId == nil then
		clearInfo(refs)
		local emptyView: UpgradeView = {
			Status = "Unowned",
			OwnedFragments = nil,
			RequiredFragments = nil,
			GaugeRatio = nil,
			FragmentsReady = false,
			GoldCost = nil,
			CanSpendGold = false,
		}
		applyFragmentBlock(refs.FragmentRow, emptyView, player, false)
		return
	end

	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		clearInfo(refs)
		return
	end

	local name = UnitData.getLocalizedName(unitId, player)
	refs.NameLabel.Text = if name ~= nil then name else ""
	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	refs.LevelLabel.Text = if record ~= nil then `Lv.{record.Level}` else ""
	local gradeName = GradeData.getLocalizedName(stats.Grade, player)
	refs.GradeValue.Text = if gradeName ~= nil then gradeName else ""
	local grade = GradeData.getGrade(stats.Grade)
	if grade ~= nil then
		refs.GradeValue.TextColor3 = grade.Color
	end
	refs.UnitTypeValue.Text = moveTypeText(stats.MoveType, player)

	local elementId = UnitTemplateUtil.getElementItemId(stats.ElementType)
	if elementId ~= nil then
		applyIcon(refs.ElementIcon, elementId)
		refs.ElementIcon.Visible = true
	else
		ItemIconUtil.clear(refs.ElementIcon)
		refs.ElementIcon.Visible = false
	end
	refs.ElementName.Text = textOrEmpty(`Element.{stats.ElementType}.Name`, player)
	refs.ElementInfoButton:SetAttribute("UnitId", unitId)
	refs.ElementInfoButton:SetAttribute("ElementType", stats.ElementType)
	refs.ElementInfoButton:SetAttribute("Grade", stats.Grade)
	ElementInfoBridge.Latest = {
		UnitId = unitId,
		ElementType = stats.ElementType,
		Grade = stats.Grade,
	}

	local view = DeckScreenState.getUpgradeView(data, unitId)
	applyFragmentBlock(refs.FragmentRow, view, player, DeckDataUtil.isUnitInDeck(data.Deck, unitId))

	local ownedLevel = if record ~= nil then record.Level else nil
	if ownedLevel == nil then
		local fireRate = stats.AttackSpeed
		local dps = if fireRate > 0 then stats.Damage / fireRate else stats.Damage
		refs.Stats[1].ValueLabel.Text = formatStatNumber(stats.Damage)
		refs.Stats[2].ValueLabel.Text = formatStatNumber(dps)
		refs.Stats[3].ValueLabel.Text = formatStatNumber(stats.Hp)
		for _, stat in refs.Stats do
			stat.AddValueLabel.Text = ""
		end
	else
		local currentStats = StatUtil.getUnitStats(unitId, ownedLevel)
		local nextStats = StatUtil.getUnitStats(unitId, ownedLevel + 1)
		local atMax = DeckScreenState.isMaxLevel(unitId, ownedLevel)
		if currentStats ~= nil then
			local fireRate = stats.AttackSpeed
			local dps = if fireRate > 0 then currentStats.Damage / fireRate else currentStats.Damage
			refs.Stats[1].ValueLabel.Text = formatStatNumber(currentStats.Damage)
			refs.Stats[2].ValueLabel.Text = formatStatNumber(dps)
			refs.Stats[3].ValueLabel.Text = formatStatNumber(currentStats.Hp)
			local damageAdd = if atMax or nextStats == nil then nil else formatAddValue(currentStats.Damage, nextStats.Damage)
			local hpAdd = if atMax or nextStats == nil then nil else formatAddValue(currentStats.Hp, nextStats.Hp)
			local dpsAdd = if atMax or nextStats == nil or fireRate <= 0 then nil else formatAddValue(dps, nextStats.Damage / fireRate)
			refs.Stats[1].AddValueLabel.Text = if damageAdd ~= nil then damageAdd else ""
			refs.Stats[2].AddValueLabel.Text = if dpsAdd ~= nil then dpsAdd else ""
			refs.Stats[3].AddValueLabel.Text = if hpAdd ~= nil then hpAdd else ""
		end
	end

	local second = textOrEmpty(LocalizationKeys.UI.Deck.Second, player)
	refs.Stats[4].ValueLabel.Text = `{formatStatNumber(stats.AttackSpeed)} {second}`
	refs.Stats[5].ValueLabel.Text = attackTypeText(stats.AttackType, player)
	refs.Stats[6].ValueLabel.Text = rangeText(stats, player)
	for _, stat in refs.Stats do
		stat.AddValueLabel.TextColor3 = MINT_COLOR
	end

	if loadedPreviewUnitId ~= unitId then
		applyPortrait(refs, unitId, player)
	end
end

local function setLevelButtonEnabled(refs: UnitDeckRefs, enabled: boolean, insufficientGold: boolean)
	local button = refs.LevelUpButton
	button.Active = enabled
	button.AutoButtonColor = false
	button.Selectable = enabled
	if enabled then
		button.BackgroundColor3 = MINT_COLOR
		refs.LevelUpLabel.TextColor3 = INK_COLOR
		refs.LevelUpPrice.TextColor3 = INK_COLOR
		return
	end
	button.BackgroundColor3 = DISABLED_BUTTON_COLOR
	refs.LevelUpLabel.TextColor3 = DISABLED_TEXT_COLOR
	refs.LevelUpPrice.TextColor3 = if insufficientGold then INSUFFICIENT_TEXT_COLOR else DISABLED_TEXT_COLOR
end

applyButtons = function(data: PlayerData)
	local refs = uiRefs
	local player = Players.LocalPlayer
	if refs == nil or player == nil then
		return
	end
	local unitId = selectedUnitId
	if unitId == nil or UnitData.getUnit(unitId) == nil then
		refs.LevelUpLabel.Text = ""
		refs.LevelUpPrice.Text = ""
		setLevelButtonEnabled(refs, false, false)
		refs.EquipButton.Text = textOrEmpty(LocalizationKeys.UI.Deck.Equip, player)
		refs.EquipButton.Active = false
		refs.EquipButton.Selectable = false
		refs.EquipButton.BackgroundColor3 = DISABLED_BUTTON_COLOR
		refs.EquipButton.TextColor3 = DISABLED_TEXT_COLOR
		return
	end

	local view = DeckScreenState.getUpgradeView(data, unitId)
	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	local insufficient = view.GoldCost ~= nil and data.Items.Gold < view.GoldCost
	if record == nil then
		local stats = UnitData.getUnit(unitId)
		if stats ~= nil and stats.UnitAcquisitionType == Enums.UnitAcquisitionType.GoldPurchase and view.GoldCost ~= nil then
			refs.LevelUpLabel.Text = textOrEmpty(LocalizationKeys.UI.Deck.Buy, player)
			refs.LevelUpPrice.Text = CurrencyUtil.format(view.GoldCost)
			setLevelButtonEnabled(refs, view.CanSpendGold and not actionPending, insufficient)
		else
			refs.LevelUpLabel.Text = ""
			refs.LevelUpPrice.Text = ""
			setLevelButtonEnabled(refs, false, false)
		end
		refs.EquipButton.Active = false
		refs.EquipButton.Selectable = false
		refs.EquipButton.BackgroundColor3 = DISABLED_BUTTON_COLOR
		refs.EquipButton.TextColor3 = DISABLED_TEXT_COLOR
		refs.EquipButton.Text = textOrEmpty(LocalizationKeys.UI.Deck.Equip, player)
		return
	end

	if view.Status == "MaxLevel" then
		refs.LevelUpLabel.Text = textOrEmpty(LocalizationKeys.UI.Deck.MaxReached, player)
		refs.LevelUpPrice.Text = ""
		setLevelButtonEnabled(refs, false, false)
	else
		refs.LevelUpLabel.Text = textOrEmpty(LocalizationKeys.UI.Deck.LevelUp, player)
		refs.LevelUpPrice.Text = if view.GoldCost ~= nil then CurrencyUtil.format(view.GoldCost) else ""
		setLevelButtonEnabled(refs, view.CanSpendGold and not actionPending, insufficient)
	end

	local equipped = DeckDataUtil.isUnitInDeck(data.Deck, unitId)
	refs.EquipButton.Active = not actionPending
	refs.EquipButton.Selectable = not actionPending
	refs.EquipButton.AutoButtonColor = false
	if equipped then
		refs.EquipButton.Text = textOrEmpty(LocalizationKeys.UI.Deck.Unequip, player)
		refs.EquipButton.BackgroundColor3 = UNEQUIP_COLOR
		refs.EquipButton.TextColor3 = TEXT_COLOR
	else
		refs.EquipButton.Text = textOrEmpty(LocalizationKeys.UI.Deck.Equip, player)
		refs.EquipButton.BackgroundColor3 = MINT_COLOR
		refs.EquipButton.TextColor3 = INK_COLOR
	end
end

local function applySelection(refs: UnitDeckRefs)
	for _, card in collectionCards do
		setOuterStroke(card.Stroke, card.UnitId == selectedUnitId)
	end
	for _, slot in refs.DeckSlots do
		local selected = slot.UnitId > 0 and slot.UnitId == selectedUnitId
		local highlight = selected or (isPickMode and slot.UnitId ~= pickUnitId)
		setOuterStroke(slot.Stroke, highlight)
	end
end

local function styleFilters(refs: UnitDeckRefs)
	for filterName, button in refs.FilterButtons do
		local selected = filterName == listFilter
		button.BackgroundColor3 = if selected then MINT_COLOR else CARD_COLOR
		button.TextColor3 = if selected then INK_COLOR else TEXT_COLOR
		button.TextSize = MIN_TEXT_SIZE
		button.TextScaled = false
	end
	refs.SortButton.BackgroundColor3 = MINT_COLOR
	refs.SortButton.TextColor3 = INK_COLOR
	refs.SortButton.TextSize = MIN_TEXT_SIZE
	refs.SortButton.TextScaled = false
end

render = function(data: PlayerData)
	local refs = uiRefs
	local player = Players.LocalPlayer
	if refs == nil or player == nil then
		return
	end

	refs.GoldAmount.Text = CurrencyUtil.format(data.Items.Gold)
	local equippedCount = 0
	for index, slot in refs.DeckSlots do
		local unitId = DeckDataUtil.getSlotUnitId(data.Deck, index)
		if unitId > 0 then
			equippedCount += 1
		end
		slot.UnitId = unitId
		if unitId <= 0 then
			if slot.Card ~= nil then
				slot.Card.Frame:Destroy()
				slot.Card = nil
			end
		else
			local record = data.Units[PlayerDataSchema.unitKey(unitId)]
			local level = if record ~= nil then record.Level else 1
			local card = slot.Card
			local source = unitTemplateSource
			if source ~= nil and (card == nil or card.UnitId ~= unitId or card.Frame.Parent == nil) then
				if card ~= nil then
					card.Frame:Destroy()
				end
				card = UnitTemplateUtil.createCard(slot.Host, source, unitId, level, {
					FillParent = true,
					Active = false,
					ShowLevel = true,
				})
				slot.Card = card
			end
			if card ~= nil then
				applyCardOwnership(card, record ~= nil, level)
			end
		end
	end
	refs.DeckCount.Text = `{equippedCount}/{DeckDataUtil.SLOT_COUNT}`

	for _, card in collectionCards do
		local view = DeckScreenState.getUpgradeView(data, card.UnitId)
		local record = data.Units[PlayerDataSchema.unitKey(card.UnitId)]
		local equipped = DeckDataUtil.isUnitInDeck(data.Deck, card.UnitId)
		card.Button.Visible = DeckScreenState.matchesFilter(listFilter, data, card.UnitId)
		card.Button.LayoutOrder = card.UnitId
		applyCardOwnership(card.Card, record ~= nil, if record ~= nil then record.Level else 1)
		applyFragmentBlock(card.Footer, view, player, equipped)
	end

	applySelection(refs)
	applyInfo(refs, data, player)
	applyButtons(data)
	styleFilters(refs)
end

local function setSelected(unitId: number?)
	local refs = uiRefs
	if unitId ~= selectedUnitId then
		exitPick(refs)
		loadedPreviewUnitId = nil
	end
	selectedUnitId = unitId
	local data = PlayerDataController.get()
	if refs ~= nil and data ~= nil then
		applySelection(refs)
		local player = Players.LocalPlayer
		if player ~= nil then
			applyInfo(refs, data, player)
		end
		applyButtons(data)
	end
end

local function onLevelUp()
	local refs = uiRefs
	local unitId = selectedUnitId
	local data = PlayerDataController.get()
	if refs == nil or unitId == nil or data == nil then
		return
	end
	local view = DeckScreenState.getUpgradeView(data, unitId)
	if not view.CanSpendGold then
		if view.GoldCost ~= nil and data.Items.Gold < view.GoldCost then
			SoundManager.playSfx("UIError")
		end
		return
	end
	if not beginAction(data) then
		return
	end
	exitPick(refs)
	requestLevel(unitId)
end

local function onEquip()
	local refs = uiRefs
	local unitId = selectedUnitId
	local data = PlayerDataController.get()
	if refs == nil or unitId == nil or data == nil then
		return
	end
	if data.Units[PlayerDataSchema.unitKey(unitId)] == nil then
		return
	end
	if DeckDataUtil.isUnitInDeck(data.Deck, unitId) then
		if not beginAction(data) then
			return
		end
		exitPick(refs)
		requestRemove(unitId)
		return
	end
	local emptySlot = DeckDataUtil.findFirstEmptySlot(data.Deck)
	if emptySlot ~= nil then
		if not beginAction(data) then
			return
		end
		exitPick(refs)
		requestAssign(unitId, emptySlot)
		return
	end
	isPickMode = true
	pickUnitId = unitId
	startShake(refs)
	applySelection(refs)
end

local function onDeckSlot(index: number)
	local refs = uiRefs
	if refs == nil then
		return
	end
	if isPickMode and pickUnitId ~= nil then
		local data = PlayerDataController.get()
		if data == nil or not beginAction(data) then
			return
		end
		local unitId = pickUnitId
		exitPick(refs)
		requestAssign(unitId, index)
		return
	end
	local slot = refs.DeckSlots[index]
	if slot ~= nil and slot.UnitId > 0 then
		setSelected(slot.UnitId)
	end
end

local function onData(data: PlayerData)
	if actionPending and DeckScreenState.captureSnapshot(data, selectedUnitId) ~= actionSnapshot then
		finishAction()
	end
	render(data)
end

local function resolveStat(statFrame: Instance): StatRefs?
	local iconFrame = statFrame:FindFirstChild("IconFrame")
	local icon = if iconFrame ~= nil then iconFrame:FindFirstChild("ImageLabel") else nil
	local title = statFrame:FindFirstChild("DamageTitleLabel")
	local value = statFrame:FindFirstChild("DamageValueLabel")
	local add = statFrame:FindFirstChild("AddValueLabel")
	if icon == nil or not icon:IsA("ImageLabel") or title == nil or not title:IsA("TextLabel") then
		return nil
	end
	if value == nil or not value:IsA("TextLabel") or add == nil or not add:IsA("TextLabel") then
		return nil
	end
	return {
		Icon = icon,
		TitleLabel = title,
		ValueLabel = value,
		AddValueLabel = add,
	}
end

local function resolve(screenGui: ScreenGui): UnitDeckRefs?
	local main = asFrame(screenGui, "MainPanel")
	local header = if main ~= nil then asFrame(main, "Header") else nil
	local body = if main ~= nil then asFrame(main, "Body") else nil
	if main == nil or header == nil or body == nil then
		return nil
	end
	local title = asTextLabel(header, "TitleLabel")
	local gold = asFrame(header, "GoldInfoFrame")
	local closeButton = asTextButton(header, "CloseButton")
	if title == nil or gold == nil or closeButton == nil then
		return nil
	end
	local goldIcon = asImageLabel(gold, "Icon")
	local goldAmount = asTextLabel(gold, "AmountLabel")
	local plus = gold:FindFirstChild("PlusButton")
	if goldIcon == nil or goldAmount == nil or plus == nil or not plus:IsA("ImageButton") then
		return warnMissing("Header.GoldInfoFrame")
	end
	local collection = asFrame(body, "CollectionColumn")
	local info = asFrame(body, "InfoColumn")
	if collection == nil or info == nil then
		return nil
	end
	local filterRow = asFrame(collection, "FilterRow")
	local collectionScroll = collection:FindFirstChild("CollectionScroll")
	local deckHeader = asFrame(collection, "DeckHeader")
	local deckScroll = asPane(collection, "DeckScroll")
	if filterRow == nil or deckHeader == nil or collectionScroll == nil or not collectionScroll:IsA("ScrollingFrame") then
		return nil
	end
	if deckScroll == nil then
		return warnMissing("CollectionColumn.DeckScroll")
	end
	local grid = collectionScroll:FindFirstChild("UIGridLayout")
	if grid == nil or not grid:IsA("UIGridLayout") then
		return warnMissing("CollectionScroll.UIGridLayout")
	end
	local filters: { [FilterName]: TextButton } = {
		All = nil :: any,
		Owned = nil :: any,
		Equipped = nil :: any,
	}
	local filterAll = asTextButton(filterRow, "FilterAll")
	local filterOwned = asTextButton(filterRow, "FilterOwned")
	local filterEquipped = asTextButton(filterRow, "FilterEquipped")
	local sortButton = asTextButton(filterRow, "SortButton")
	if filterAll == nil or filterOwned == nil or filterEquipped == nil or sortButton == nil then
		return nil
	end
	filters.All = filterAll
	filters.Owned = filterOwned
	filters.Equipped = filterEquipped
	local deckTitle = asTextLabel(deckHeader, "DeckTitle")
	local deckCount = asTextLabel(deckHeader, "DeckCount")
	if deckTitle == nil or deckCount == nil then
		return nil
	end

	local slots: { DeckSlotRefs } = {}
	for index = 1, DeckDataUtil.SLOT_COUNT do
		local button = asTextButton(deckScroll, `Slot_{index}`)
		if button == nil then
			return nil
		end
		local host = asFrame(button, "SlotHost")
		local stroke = button:FindFirstChild("SelectionStroke")
		if host == nil or stroke == nil or not stroke:IsA("UIStroke") then
			return warnMissing(`Slot_{index}.SlotHost`)
		end
		slots[index] = {
			Button = button,
			Host = host,
			Stroke = stroke,
			Card = nil,
			UnitId = 0,
			BasePosition = button.Position,
		}
	end

	local detail = asPane(info, "DetailScroll")
	local buttons = asFrame(info, "ButtonFrame")
	if detail == nil or buttons == nil then
		return warnMissing("InfoColumn.DetailScroll")
	end
	local titleFrame = asFrame(detail, "TitleFrame")
	local portraitFrame = asFrame(detail, "PortraitFrame")
	local elementRow = asFrame(detail, "ElementRow")
	local fragmentRow = asFrame(detail, "FragmentRow")
	local statFrame = asFrame(detail, "StatFrame")
	if titleFrame == nil or portraitFrame == nil or elementRow == nil or fragmentRow == nil or statFrame == nil then
		return nil
	end
	local nameLabel = asTextLabel(titleFrame, "Name")
	local levelLabel = asTextLabel(titleFrame, "Level")
	local gradeFrame = asFrame(titleFrame, "Grade")
	local unitTypeFrame = asFrame(titleFrame, "UnitType")
	if nameLabel == nil or levelLabel == nil or gradeFrame == nil or unitTypeFrame == nil then
		return nil
	end
	local gradeTitle = asTextLabel(gradeFrame, "TitleLabel")
	local gradeValue = asTextLabel(gradeFrame, "ValueLabel")
	local unitTypeTitle = asTextLabel(unitTypeFrame, "TitleLabel")
	local unitTypeValue = asTextLabel(unitTypeFrame, "ValueLabel")
	local portrait = asImageLabel(portraitFrame, "Portrait")
	local portraitFallback = asTextLabel(portraitFrame, "PortraitFallback")
	local elementIcon = asImageLabel(elementRow, "ElementIcon")
	local elementName = asTextLabel(elementRow, "ElementName")
	local elementButton = asTextButton(elementRow, "ElementInfoButton")
	if gradeTitle == nil or gradeValue == nil or unitTypeTitle == nil or unitTypeValue == nil then
		return nil
	end
	if portrait == nil or portraitFallback == nil or elementIcon == nil or elementName == nil or elementButton == nil then
		return nil
	end
	local statGrid = statFrame:FindFirstChild("UIGridLayout")
	if statGrid == nil or not statGrid:IsA("UIGridLayout") then
		return warnMissing("StatFrame.UIGridLayout")
	end
	local stats: { StatRefs } = {}
	for index = 1, 6 do
		local stat = statFrame:FindFirstChild(`Stat{index}`)
		if stat == nil then
			return warnMissing(`StatFrame.Stat{index}`)
		end
		local resolved = resolveStat(stat)
		if resolved == nil then
			return warnMissing(`StatFrame.Stat{index}`)
		end
		stats[index] = resolved
	end
	local levelUp = asTextButton(buttons, "LevelUpButton")
	local equip = asTextButton(buttons, "EquipButton")
	if levelUp == nil or equip == nil then
		return nil
	end
	local levelUpLabel = asTextLabel(levelUp, "LevelUpLabel")
	local levelUpPrice = asTextLabel(levelUp, "PriceLabel")
	local levelUpIcon = asImageLabel(levelUp, "ImageLabel")
	if levelUpLabel == nil or levelUpPrice == nil or levelUpIcon == nil then
		return nil
	end
	local templates = screenGui:FindFirstChild("Templates")
	if templates == nil then
		templates = main:FindFirstChild("Templates")
	end
	local cardTemplate = if templates ~= nil then templates:FindFirstChild("UnitCollectionCard") else nil
	if cardTemplate == nil or not cardTemplate:IsA("TextButton") then
		return warnMissing("Templates.UnitCollectionCard")
	end
	local ghost = header:FindFirstChild("GhostOrnament")
	return {
		ScreenGui = screenGui,
		MainPanel = main,
		TitleLabel = title,
		GoldIcon = goldIcon,
		GoldAmount = goldAmount,
		PlusButton = plus,
		CloseButton = closeButton,
		GhostOrnament = if ghost ~= nil and ghost:IsA("ImageLabel") then ghost else nil,
		FilterButtons = filters,
		SortButton = sortButton,
		FilterRow = filterRow,
		CollectionScroll = collectionScroll,
		CollectionGrid = grid,
		DeckTitle = deckTitle,
		DeckCount = deckCount,
		DeckHeader = deckHeader,
		DeckScroll = deckScroll,
		DeckSlots = slots,
		InfoColumn = info,
		DetailScroll = detail,
		NameLabel = nameLabel,
		LevelLabel = levelLabel,
		GradeTitle = gradeTitle,
		GradeValue = gradeValue,
		UnitTypeTitle = unitTypeTitle,
		UnitTypeValue = unitTypeValue,
		Portrait = portrait,
		PortraitFallback = portraitFallback,
		ElementIcon = elementIcon,
		ElementName = elementName,
		ElementInfoButton = elementButton,
		FragmentRow = fragmentRow,
		Stats = stats,
		StatFrame = statFrame,
		StatGrid = statGrid,
		LevelUpButton = levelUp,
		LevelUpLabel = levelUpLabel,
		LevelUpPrice = levelUpPrice,
		LevelUpIcon = levelUpIcon,
		EquipButton = equip,
		CollectionTemplate = cardTemplate,
	}
end

local function suppressLegacyDeck(playerGui: PlayerGui)
	local function lock(gui: ScreenGui)
		if gui:GetAttribute("UnitDeckSuppressed") == true then
			return
		end
		gui:SetAttribute("UnitDeckSuppressed", true)
		gui.Enabled = false
		gui:GetPropertyChangedSignal("Enabled"):Connect(function()
			if gui.Enabled then
				gui.Enabled = false
			end
		end)
	end
	local existing = playerGui:FindFirstChild("DeckGui")
	if existing ~= nil and existing:IsA("ScreenGui") then
		lock(existing)
	end
	playerGui.ChildAdded:Connect(function(child)
		if child.Name == "DeckGui" and child:IsA("ScreenGui") then
			lock(child)
		end
	end)
end

local function removeFightingLayouts(refs: UnitDeckRefs)
	if listLayoutsRemoved then
		return
	end
	listLayoutsRemoved = true
	local filterLayout = refs.FilterRow:FindFirstChildOfClass("UIListLayout")
	if filterLayout ~= nil then
		filterLayout:Destroy()
	end
	local deckLayout = refs.DeckScroll:FindFirstChildOfClass("UIListLayout")
	if deckLayout ~= nil then
		deckLayout:Destroy()
	end
	local deckPadding = refs.DeckScroll:FindFirstChildOfClass("UIPadding")
	if deckPadding ~= nil then
		deckPadding:Destroy()
	end
end

local function buildCollection(refs: UnitDeckRefs, template: Frame)
	if #collectionCards > 0 then
		return
	end
	for _, unitId in DeckScreenState.getCollectionUnitIds() do
		local card = refs.CollectionTemplate:Clone()
		card.Visible = true
		card.Name = "UnitCollectionCard"
		card.LayoutOrder = unitId
		card.Parent = refs.CollectionScroll
		local host = card:FindFirstChild("SlotHost")
		local footer = card:FindFirstChild("FragmentFooter")
		local stroke = card:FindFirstChild("SelectionStroke")
		if host == nil or not host:IsA("Frame") or footer == nil or not footer:IsA("Frame") or stroke == nil or not stroke:IsA("UIStroke") then
			card:Destroy()
			warnMissing("UnitCollectionCard.SlotHost")
			continue
		end
		local unitCard = UnitTemplateUtil.createCard(host, template, unitId, 1, {
			FillParent = true,
			Active = false,
			ShowLevel = true,
		})
		if unitCard == nil then
			card:Destroy()
			continue
		end
		local refsCard: CollectionCardRefs = {
			Button = card,
			Host = host,
			Stroke = stroke,
			Footer = footer,
			Card = unitCard,
			UnitId = unitId,
		}
		table.insert(collectionCards, refsCard)
		card:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			layoutCollectionCard(card)
		end)
		card.Activated:Connect(function()
			setSelected(unitId)
		end)
		local fragmentIcon = footer:FindFirstChild("FragmentIcon")
		local equippedIcon = footer:FindFirstChild("EquippedIcon")
		local lockIcon = footer:FindFirstChild("LockIcon")
		if fragmentIcon ~= nil and fragmentIcon:IsA("ImageLabel") then
			applyIcon(fragmentIcon, ITEM_ID_FRAGMENT)
		end
		if equippedIcon ~= nil and equippedIcon:IsA("ImageLabel") then
			applyIcon(equippedIcon, ITEM_ID_CHECK)
			equippedIcon.Visible = false
		end
		if lockIcon ~= nil and lockIcon:IsA("ImageLabel") then
			applyIcon(lockIcon, ITEM_ID_LOCK)
			lockIcon.Visible = false
		end
	end
	enforceReadableText(refs.CollectionScroll)
end

local function applyStatic(refs: UnitDeckRefs, player: Player)
	Localization.preloadAsync(player)
	refs.TitleLabel.Text = textOrEmpty(LocalizationKeys.UI.Deck.Title, player)
	refs.DeckTitle.Text = textOrEmpty(LocalizationKeys.UI.Deck.EquippedDeck, player)
	refs.FilterButtons.All.Text = textOrEmpty(LocalizationKeys.UI.Deck.FilterAll, player)
	refs.FilterButtons.Owned.Text = textOrEmpty(LocalizationKeys.UI.Deck.FilterOwned, player)
	refs.FilterButtons.Equipped.Text = textOrEmpty(LocalizationKeys.UI.Deck.FilterEquipped, player)
	refs.SortButton.Text = textOrEmpty(LocalizationKeys.UI.Deck.SortId, player)
	refs.GradeTitle.Text = textOrEmpty(LocalizationKeys.UI.Deck.Grade, player)
	refs.UnitTypeTitle.Text = textOrEmpty(LocalizationKeys.UI.Deck.UnitType, player)
	local statKeys = {
		LocalizationKeys.UI.Deck.Damage,
		LocalizationKeys.UI.Deck.DamagePerSecond,
		LocalizationKeys.UI.Deck.Hp,
		LocalizationKeys.UI.Deck.AttackSpeed,
		LocalizationKeys.UI.Deck.AttackTarget,
		LocalizationKeys.UI.Deck.Range,
	}
	for index, key in statKeys do
		refs.Stats[index].TitleLabel.Text = textOrEmpty(key, player)
		applyIcon(refs.Stats[index].Icon, STAT_ITEM_IDS[index])
	end
	applyIcon(refs.GoldIcon, ITEM_ID_GOLD)
	applyIcon(refs.PlusButton, ITEM_ID_PLUS)
	local closeIcon = refs.CloseButton:FindFirstChild("Icon")
	if closeIcon ~= nil and closeIcon:IsA("ImageLabel") then
		applyIcon(closeIcon, ITEM_ID_CLOSE)
	end
	if refs.GhostOrnament ~= nil then
		refs.GhostOrnament.Visible = UIImageUtil.apply(refs.GhostOrnament, "ornament-ghost")
	end
	local fragmentIcon = refs.FragmentRow:FindFirstChild("FragmentIcon")
	if fragmentIcon ~= nil and fragmentIcon:IsA("ImageLabel") then
		applyIcon(fragmentIcon, ITEM_ID_FRAGMENT)
	end
	local infoIcon = refs.ElementInfoButton:FindFirstChild("Icon")
	if infoIcon ~= nil and infoIcon:IsA("ImageLabel") then
		applyIcon(infoIcon, ITEM_ID_INFO)
	end
	applyIcon(refs.LevelUpIcon, ITEM_ID_GOLD)
	refs.ElementInfoButton.Text = textOrEmpty(LocalizationKeys.UI.Deck.ElementInfo, player)
	refs.ElementInfoButton.Active = false
	refs.ElementInfoButton.Selectable = false
	refs.ElementInfoButton.AutoButtonColor = false
	refs.ElementInfoButton.TextXAlignment = Enum.TextXAlignment.Center
	if refs.ElementInfoButton:FindFirstChildOfClass("UIPadding") == nil then
		local padding = Instance.new("UIPadding")
		padding.PaddingLeft = UDim.new(0, 32)
		padding.PaddingRight = UDim.new(0, 8)
		padding.Parent = refs.ElementInfoButton
	end
	refs.Portrait.ScaleType = Enum.ScaleType.Fit
	refs.PortraitFallback.Visible = false
	styleFilters(refs)
end

local function bind(refs: UnitDeckRefs)
	refs.CloseButton.Activated:Connect(function()
		exitPick(refs)
		GuiController.showMainDeck()
	end)
	refs.PlusButton.Activated:Connect(function()
		GuiController.showShop("Gold")
	end)
	refs.LevelUpButton.Activated:Connect(onLevelUp)
	refs.EquipButton.Activated:Connect(onEquip)
	for index, slot in refs.DeckSlots do
		slot.Button.Activated:Connect(function()
			onDeckSlot(index)
		end)
	end
	local function selectFilter(filterName: FilterName)
		listFilter = filterName
		local data = PlayerDataController.get()
		if data ~= nil then
			render(data)
		else
			styleFilters(refs)
		end
	end
	refs.FilterButtons.All.Activated:Connect(function()
		selectFilter("All")
	end)
	refs.FilterButtons.Owned.Activated:Connect(function()
		selectFilter("Owned")
	end)
	refs.FilterButtons.Equipped.Activated:Connect(function()
		selectFilter("Equipped")
	end)
	refs.SortButton.Activated:Connect(function()
		styleFilters(refs)
	end)
	refs.ScreenGui:GetPropertyChangedSignal("Enabled"):Connect(function()
		if not refs.ScreenGui.Enabled then
			exitPick(refs)
		end
		task.defer(function()
			if uiRefs == refs then
				layout(refs)
			end
		end)
	end)
end

local function bindData()
	if isDataBound then
		return
	end
	isDataBound = true
	PlayerDataController.onChanged(onData)
end

function UnitDeckGuiUIController.init()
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
		if not playerGui:IsA("PlayerGui") then
			return
		end
		suppressLegacyDeck(playerGui)
		local screen = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
		if screen == nil or not screen:IsA("ScreenGui") then
			warnMissing(SCREEN_GUI_NAME)
			return
		end
		local sharedUi = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("ui")
		local template = sharedUi:WaitForChild("UnitTemplate", 30)
		if template == nil or not template:IsA("Frame") then
			warnMissing("Shared.ui.UnitTemplate")
			return
		end
		local refs = resolve(screen)
		if refs == nil then
			return
		end
		uiRefs = refs
		unitTemplateSource = template
		removeFightingLayouts(refs)
		enforceReadableText(refs.MainPanel)
		applyStatic(refs, player)
		buildCollection(refs, template)
		bind(refs)
		layout(refs)
		bindData()
		ensureRemotes()
		local camera = workspace.CurrentCamera
		if camera ~= nil then
			camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				if uiRefs == refs then
					layout(refs)
				end
			end)
		end
		local marker = safeMarker(playerGui)
		local function relayout()
			if uiRefs == refs then
				layout(refs)
			end
		end
		marker:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout)
		marker:GetPropertyChangedSignal("AbsolutePosition"):Connect(relayout)
	end)
end

return UnitDeckGuiUIController
