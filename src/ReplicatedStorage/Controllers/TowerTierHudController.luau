--!strict
--[[
	TowerTierHudController (Client, Lobby)
	역할: 하단 타워 티어를 버튼으로 열고, 메인 타워 기본 스탯을 보여 줍니다.
	      티어가 오르면 유닛·덱, 소환, 패스가 닫힌 뒤에 상승 알림을 띄웁니다.
	      알림은 입력 대상이 아니며, 끝난 목표 티어만 서버에 확인합니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local Util = Shared:WaitForChild("Util")

local Constants = require(Shared:WaitForChild("Constants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local TowerTierNoticePlan = require(Shared:WaitForChild("TowerTierNoticePlan"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))

local GachaSummonUIController = require(Controllers:WaitForChild("GachaSummonUIController"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local LobbyHudController = require(Controllers:WaitForChild("LobbyHudController"))
local PassRewardPopupController = require(Controllers:WaitForChild("PassRewardPopupController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local RewardFlyController = require(Controllers:WaitForChild("RewardFlyController"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))

local SCREEN_GUI_NAME = "MainDeckScreenGui"
local DETAIL_ACTION = "LobbyTowerTierDetailClose"
local ACK_FOLDER = "TowerTierNoticeRemotes"
local ACK_REMOTE = "AckTowerTierNotice"

local ITEM_ENERGY = 10009
local ITEM_HEALTH = 10025
local ITEM_ATTACK = 10023
local ITEM_ATTACK_SPEED = 10026

local PANEL_COLOR = Color3.fromRGB(32, 20, 58)
local STROKE_COLOR = Color3.fromRGB(118, 91, 159)
local MINT_STROKE = Color3.fromRGB(94, 232, 196)
local MINT = Color3.fromRGB(126, 240, 198)
local TEXT = Color3.fromRGB(244, 246, 252)
local MUTED = Color3.fromRGB(186, 178, 214)
local STROKE_TEXT = Color3.fromRGB(18, 10, 32)

local TITLE_FONT = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.ExtraBold)
local BODY_FONT = Font.new("rbxasset://fonts/families/BuilderSans.json", Enum.FontWeight.Bold)

type Phase = "idle" | "hold" | "fade"
type Card = TowerTierNoticePlan.Card
type StatRow = {
	Label: TextLabel,
	Value: TextLabel,
	NewValue: TextLabel?,
	Arrow: TextLabel?,
}

local TowerTierHudController = {}

local isInitialized = false
local detailOpen = false
local tierButton: TextButton? = nil
local detailFrame: Frame? = nil
local noticeScreen: ScreenGui? = nil
local noticeCard: CanvasGroup? = nil
local noticeTitle: TextLabel? = nil
local noticeTierOld: TextLabel? = nil
local noticeTierNew: TextLabel? = nil
local noticeDecor: { GuiObject } = {}
local detailRows: { [string]: StatRow } = {}
local noticeRows: { [string]: StatRow } = {}
local bodyLabels: { TextLabel } = {}
local phase: Phase = "idle"
local showing: Card? = nil
local phaseEndsAt = 0
local ackFloor = 0
local fadeTween: Tween? = nil
local ackToken = 0

local function readable(label: TextLabel, color: Color3)
	label.TextColor3 = color
	label.TextStrokeColor3 = STROKE_TEXT
	label.TextStrokeTransparency = 0.4
	label.FontFace = BODY_FONT
end

local function pointInside(gui: GuiObject, position: Vector3): boolean
	local origin = gui.AbsolutePosition
	local size = gui.AbsoluteSize
	return position.X >= origin.X
		and position.X <= origin.X + size.X
		and position.Y >= origin.Y
		and position.Y <= origin.Y + size.Y
end

local function formatSeconds(value: number): string
	if value ~= value then
		return "0"
	end
	local rounded = math.floor(value * 1000 + 0.5) / 1000
	local text = string.format("%.3f", rounded)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	if text == "" then
		return "0"
	end
	return text
end

local function translated(key: string, args: { [string]: string | number }?, fallback: string): string
	local value = Localization.getText(key, nil, args)
	if value == key or string.find(value, "{", 1, true) ~= nil then
		return fallback
	end
	return value
end

local function secondsText(seconds: number): string
	local shown = formatSeconds(seconds)
	return translated(LocalizationKeys.UI.TowerTier.Seconds, { seconds = shown }, `{shown}초`)
end

local function energyText(seconds: number): string
	local shown = formatSeconds(seconds)
	return translated(LocalizationKeys.UI.TowerTier.EnergyValue, { seconds = shown }, `1 획득 / {shown}초`)
end

local function attackSpeedText(seconds: number): string
	local shown = formatSeconds(seconds)
	return translated(LocalizationKeys.UI.TowerTier.AttackSpeedValue, { seconds = shown }, `{shown}초 / 회`)
end

local function applyBodySize(textSize: number)
	for _, label in bodyLabels do
		if label.Parent ~= nil then
			label.TextSize = textSize
		end
	end
end

local function makeLabel(parent: Instance, name: string, size: UDim2, order: number): TextLabel
	local label = TextLabelUtil.create()
	label.Name = name
	label.BackgroundTransparency = 1
	label.Size = size
	label.LayoutOrder = order
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextSize = 18
	label.TextWrapped = false
	label.Active = false
	label.Interactable = false
	label.Selectable = false
	label.ZIndex = 2
	readable(label, TEXT)
	label.Parent = parent
	table.insert(bodyLabels, label)
	return label
end

local function makeIcon(parent: Instance, itemId: number)
	local icon = Instance.new("ImageLabel")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.Size = UDim2.fromOffset(22, 22)
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, 0, 0.5, 0)
	icon.Active = false
	icon.Interactable = false
	icon.Selectable = false
	icon.ZIndex = 2
	icon.Parent = parent
	ItemIconUtil.apply(icon, itemId)
end

local function makeRow(parent: Instance, name: string, order: number, itemId: number, splitValue: boolean): StatRow
	local row = Instance.new("Frame")
	row.Name = name
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, 28)
	row.LayoutOrder = order
	row.Active = false
	row.Interactable = false
	row.Selectable = false
	row.Parent = parent

	makeIcon(row, itemId)
	local label = makeLabel(row, "Label", UDim2.new(0.42, -28, 1, 0), 1)
	label.Position = UDim2.fromOffset(28, 0)
	local value = makeLabel(row, "Value", UDim2.new(0.58, 0, 1, 0), 2)
	value.AnchorPoint = Vector2.new(1, 0)
	value.Position = UDim2.new(1, 0, 0, 0)
	value.TextXAlignment = Enum.TextXAlignment.Right
	local arrow: TextLabel? = nil
	local newValue: TextLabel? = nil
	if splitValue then
		value.Size = UDim2.new(0.28, 0, 1, 0)
		value.Position = UDim2.new(0.68, 0, 0, 0)
		value.AnchorPoint = Vector2.new(1, 0)
		arrow = makeLabel(row, "Arrow", UDim2.new(0, 16, 1, 0), 3)
		arrow.AnchorPoint = Vector2.new(1, 0)
		arrow.Position = UDim2.new(0.74, 0, 0, 0)
		arrow.Text = "→"
		arrow.TextXAlignment = Enum.TextXAlignment.Center
		newValue = makeLabel(row, "NewValue", UDim2.new(0.26, 0, 1, 0), 4)
		newValue.AnchorPoint = Vector2.new(1, 0)
		newValue.Position = UDim2.new(1, 0, 0, 0)
		newValue.TextXAlignment = Enum.TextXAlignment.Right
	end

	return {
		Label = label,
		Value = value,
		Arrow = arrow,
		NewValue = newValue,
	}
end

local function paintChange(row: StatRow, beforeText: string, afterText: string, changed: boolean)
	local nextLabel = row.NewValue
	local arrow = row.Arrow
	if nextLabel == nil or arrow == nil then
		row.Value.Text = afterText
		return
	end
	if changed then
		row.Value.Text = beforeText
		arrow.Text = "→"
		nextLabel.Text = afterText
		nextLabel.TextColor3 = MINT
		return
	end
	row.Value.Text = ""
	arrow.Text = ""
	nextLabel.Text = afterText
	nextLabel.TextColor3 = TEXT
end

local function setDecorVisible(visible: boolean)
	for _, decor in noticeDecor do
		decor.Visible = visible
	end
end

local function layoutNotice()
	local screen = noticeScreen
	local card = noticeCard
	if screen == nil or card == nil then
		return
	end
	local width = screen.AbsoluteSize.X
	local height = screen.AbsoluteSize.Y
	if width < 1 or height < 1 then
		return
	end

	local textSize = if width < 760 then 15 else 18
	applyBodySize(textSize)
	if noticeTitle ~= nil then
		noticeTitle.TextSize = textSize + 4
	end
	if noticeTierOld ~= nil then
		noticeTierOld.TextSize = textSize + 8
	end
	if noticeTierNew ~= nil then
		noticeTierNew.TextSize = textSize + 8
	end

	local cardWidth = math.min(460, math.max(300, width - 16))
	card.Size = UDim2.fromOffset(cardWidth, 0)
	local cardHeight = math.max(card.AbsoluteSize.Y, 150)
	local top = 8
	local playerGui = screen.Parent
	local main = if playerGui ~= nil then playerGui:FindFirstChild(SCREEN_GUI_NAME) else nil
	local topBar = if main ~= nil then main:FindFirstChild("TopBar") else nil
	if topBar ~= nil and topBar:IsA("GuiObject") and topBar.AbsoluteSize.Y > 0 then
		top = math.max(top, topBar.AbsolutePosition.Y + topBar.AbsoluteSize.Y - screen.AbsolutePosition.Y + 8)
	else
		local ok, inset = pcall(function()
			return GuiService.TopbarInset
		end)
		if ok and typeof(inset) == "Rect" then
			top = math.max(top, inset.Height + 8)
		end
	end
	local maxTop = math.max(8, height - cardHeight - 8)
	top = math.clamp(top, 8, maxTop)
	card.Position = UDim2.new(0.5, 0, 0, top)
end

local function layoutDetail()
	local screen = if detailFrame ~= nil then detailFrame:FindFirstAncestorOfClass("ScreenGui") else nil
	local button = tierButton
	local panel = detailFrame
	if screen == nil or button == nil or panel == nil or not detailOpen then
		return
	end

	local width = screen.AbsoluteSize.X
	local textSize = if width < 760 then 15 else 18
	for _, row in detailRows do
		row.Label.TextSize = textSize
		row.Value.TextSize = textSize
	end
	local panelWidth = math.min(340, math.max(220, width - 16))
	panel.Size = UDim2.fromOffset(panelWidth, 0)

	local origin = screen.AbsolutePosition
	local view = screen.AbsoluteSize
	local panelSize = panel.AbsoluteSize
	if panelSize.Y < 1 then
		panelSize = Vector2.new(panelWidth, 180)
	end
	local margin = 8
	local x = button.AbsolutePosition.X
	local y = button.AbsolutePosition.Y - panelSize.Y - 8
	local minX = origin.X + margin
	local maxX = origin.X + view.X - panelSize.X - margin
	local minY = origin.Y + margin
	local maxY = origin.Y + view.Y - panelSize.Y - margin
	x = math.clamp(x, minX, math.max(minX, maxX))
	y = math.clamp(y, minY, math.max(minY, maxY))
	panel.AnchorPoint = Vector2.zero
	panel.Position = UDim2.fromOffset(x - origin.X, y - origin.Y)
end

local function refreshDetail()
	local data = PlayerDataController.get()
	if data == nil then
		return
	end
	local tier = TowerTierUtil.getTowerTier(data)
	local stats = TowerTierUtil.getPlayerMainTowerStats(tier)
	if stats == nil then
		return
	end
	local title = detailFrame and detailFrame:FindFirstChild("Title", true)
	if title ~= nil and title:IsA("TextLabel") then
		local prefix = translated(LocalizationKeys.UI.HUD.TowerTier, nil, "타워 티어")
		title.Text = `{prefix} {tier}`
	end
	local energy = detailRows.Energy
	local health = detailRows.Health
	local attack = detailRows.Attack
	local speed = detailRows.AttackSpeed
	if energy ~= nil then
		energy.Value.Text = energyText(stats.EnergyGetSec)
		energy.Value.TextColor3 = MINT
	end
	if health ~= nil then
		health.Value.Text = CurrencyUtil.format(stats.Hp)
	end
	if attack ~= nil then
		attack.Value.Text = CurrencyUtil.format(stats.Damage)
	end
	if speed ~= nil then
		speed.Value.Text = attackSpeedText(stats.AttackSpeed)
	end
end

local function refreshNoticeText(card: Card)
	local before = TowerTierUtil.getPlayerMainTowerStats(card.fromTier)
	local after = TowerTierUtil.getPlayerMainTowerStats(card.toTier)
	if before == nil or after == nil then
		return
	end
	if noticeTitle ~= nil then
		noticeTitle.Text = translated(LocalizationKeys.UI.TowerTier.NoticeTitle, nil, "타워 티어 상승!")
	end
	if noticeTierOld ~= nil then
		noticeTierOld.Text = tostring(card.fromTier)
	end
	if noticeTierNew ~= nil then
		noticeTierNew.Text = tostring(card.toTier)
		noticeTierNew.TextColor3 = if card.toTier ~= card.fromTier then MINT else TEXT
	end

	local function rowText(key: string, row: StatRow?, beforeValue: string, afterValue: string, changed: boolean)
		if row == nil then
			return
		end
		row.Label.Text = translated(key, nil, row.Label.Text)
		paintChange(row, beforeValue, afterValue, changed)
	end

	rowText(
		LocalizationKeys.UI.TowerTier.Energy,
		noticeRows.Energy,
		secondsText(before.EnergyGetSec),
		secondsText(after.EnergyGetSec),
		after.EnergyGetSec ~= before.EnergyGetSec
	)
	rowText(
		LocalizationKeys.UI.TowerTier.Health,
		noticeRows.Health,
		CurrencyUtil.format(before.Hp),
		CurrencyUtil.format(after.Hp),
		after.Hp ~= before.Hp
	)
	rowText(
		LocalizationKeys.UI.TowerTier.Attack,
		noticeRows.Attack,
		CurrencyUtil.format(before.Damage),
		CurrencyUtil.format(after.Damage),
		after.Damage ~= before.Damage
	)
end

local function refreshStaticLabels()
	local keys = {
		Energy = LocalizationKeys.UI.TowerTier.Energy,
		Health = LocalizationKeys.UI.TowerTier.Health,
		Attack = LocalizationKeys.UI.TowerTier.Attack,
		AttackSpeed = LocalizationKeys.UI.TowerTier.AttackSpeed,
	}
	local fallbacks = {
		Energy = "에너지 획득 시간",
		Health = "타워 체력",
		Attack = "타워 공격력",
		AttackSpeed = "타워 공격 속도",
	}
	for name, row in detailRows do
		row.Label.Text = translated(keys[name], nil, fallbacks[name])
	end
	for name, row in noticeRows do
		if keys[name] ~= nil then
			row.Label.Text = translated(keys[name], nil, fallbacks[name])
		end
	end
end

local function canShowNotice(): boolean
	if noticeCard == nil or not GuiController.isMainDeckContentReady() then
		return false
	end
	if detailOpen then
		return false
	end
	local current = GuiController.getCurrent()
	if current == "UnitDeck" or current == "Gacha" or current == "SeasonPass" then
		return false
	end
	if GachaSummonUIController.isPresentationBusy() then
		return false
	end
	if PassRewardPopupController.isBusy() or RewardFlyController.isBusy() then
		return false
	end
	local data = PlayerDataController.get()
	return data ~= nil and data.Account.AcknowledgedTowerTier > 0
end

local function clearNoticeVisual()
	if fadeTween ~= nil then
		fadeTween:Cancel()
		fadeTween = nil
	end
	local card = noticeCard
	if card ~= nil then
		card.Visible = false
		card.GroupTransparency = 1
	end
end

local function invokeAck(target: number): boolean
	local folder = ReplicatedStorage:FindFirstChild(ACK_FOLDER)
	local remote = if folder ~= nil then folder:FindFirstChild(ACK_REMOTE) else nil
	if remote == nil or not remote:IsA("RemoteFunction") then
		return false
	end
	local ok, accepted = pcall(function()
		return remote:InvokeServer(target)
	end)
	return ok and accepted == true
end

local function completeNotice(target: number)
	ackFloor = math.max(ackFloor, target)
	ackToken += 1
	local token = ackToken
	task.spawn(function()
		local accepted = invokeAck(target)
		if token ~= ackToken then
			return
		end
		if not accepted and ackFloor == target then
			local data = PlayerDataController.get()
			local live = if data ~= nil then data.Account.AcknowledgedTowerTier else 0
			if live < target then
				ackFloor = live
				if showing ~= nil and showing.fromTier >= target then
					phase = "idle"
					showing = nil
					clearNoticeVisual()
				end
			end
		end
	end)
end

local function stepNotice()
	local data = PlayerDataController.get()
	local acked = if data ~= nil then math.max(data.Account.AcknowledgedTowerTier, ackFloor) else ackFloor
	local current = if data ~= nil then TowerTierUtil.getTowerTier(data) else acked
	local card = TowerTierNoticePlan.card(acked, current, canShowNotice(), showing)

	if card == nil then
		if phase ~= "idle" then
			phase = "idle"
			showing = nil
			clearNoticeVisual()
		end
		return
	end

	if phase == "idle" then
		phase = "hold"
		showing = card
		phaseEndsAt = os.clock() + Constants.TowerTierNotice.HoldSeconds
		refreshNoticeText(card)
		setDecorVisible(not SettingsController.getEffective().ReducedVFX)
		local visual = noticeCard
		if visual ~= nil then
			visual.GroupTransparency = 0
			visual.Visible = true
		end
		layoutNotice()
		task.defer(layoutNotice)
		return
	end

	local now = os.clock()
	if phase == "hold" and now >= phaseEndsAt then
		phase = "fade"
		phaseEndsAt = now + Constants.TowerTierNotice.FadeSeconds
		local visual = noticeCard
		if visual ~= nil then
			fadeTween = TweenService:Create(
				visual,
				TweenInfo.new(Constants.TowerTierNotice.FadeSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ GroupTransparency = 1 }
			)
			fadeTween:Play()
		end
		return
	end

	if phase == "fade" and now >= phaseEndsAt then
		local target = card.toTier
		phase = "idle"
		showing = nil
		clearNoticeVisual()
		completeNotice(target)
	end
end

local function setDetailOpen(open: boolean)
	if detailOpen == open then
		return
	end
	detailOpen = open
	local panel = detailFrame
	if panel ~= nil then
		panel.Visible = open
	end
	if open then
		LobbyHudController.closeOrbDetail()
		refreshDetail()
		refreshStaticLabels()
		layoutDetail()
		task.defer(layoutDetail)
		ContextActionService:BindActionAtPriority(DETAIL_ACTION, function(_name, state)
			if UserInputService:GetFocusedTextBox() ~= nil then
				return Enum.ContextActionResult.Pass
			end
			if state == Enum.UserInputState.Begin then
				setDetailOpen(false)
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.Escape, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(DETAIL_ACTION)
	end
end

local function stylePanel(panel: GuiObject, strokeColor: Color3): Frame
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 16)
	corner.Parent = panel
	local stroke = Instance.new("UIStroke")
	stroke.Color = strokeColor
	stroke.Thickness = 1.5
	stroke.Parent = panel
	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.Size = UDim2.fromScale(1, 0)
	content.AutomaticSize = Enum.AutomaticSize.Y
	content.Active = false
	content.Interactable = false
	content.Selectable = false
	content.Parent = panel
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 12)
	padding.PaddingBottom = UDim.new(0, 12)
	padding.PaddingLeft = UDim.new(0, 14)
	padding.PaddingRight = UDim.new(0, 14)
	padding.Parent = content
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 4)
	list.Parent = content
	return content
end

local function convertTierButton(label: TextLabel): TextButton
	local button = Instance.new("TextButton")
	button.Name = "LevelLabel"
	button.AutoButtonColor = false
	button.Text = ""
	button.AutoLocalize = false
	button.Size = label.Size
	button.Position = label.Position
	button.AnchorPoint = label.AnchorPoint
	button.BackgroundColor3 = label.BackgroundColor3
	button.BackgroundTransparency = label.BackgroundTransparency
	button.BorderSizePixel = 0
	button.LayoutOrder = label.LayoutOrder
	button.ZIndex = label.ZIndex
	button.Active = true
	button.Selectable = true
	button.Parent = label.Parent

	for _, child in label:GetChildren() do
		if child:IsA("UICorner") or child:IsA("UIStroke") then
			child.Parent = button
		end
	end

	local caption = TextLabelUtil.create()
	caption.Name = "Caption"
	caption.BackgroundTransparency = 1
	caption.Size = UDim2.new(1, -22, 1, 0)
	caption.Position = UDim2.fromOffset(8, 0)
	caption.FontFace = label.FontFace
	caption.TextSize = math.min(label.TextSize, 16)
	caption.TextXAlignment = Enum.TextXAlignment.Left
	caption.TextYAlignment = Enum.TextYAlignment.Center
	caption.Text = label.Text
	caption.Active = false
	caption.Interactable = false
	caption.Selectable = false
	caption.ZIndex = button.ZIndex + 1
	readable(caption, label.TextColor3)
	caption.Parent = button

	local icon = Instance.new("ImageLabel")
	icon.Name = "InfoIcon"
	icon.BackgroundTransparency = 1
	icon.AnchorPoint = Vector2.new(1, 0.5)
	icon.Position = UDim2.new(1, -4, 0.5, 0)
	icon.Size = UDim2.fromOffset(14, 14)
	icon.Active = false
	icon.Interactable = false
	icon.Selectable = false
	icon.ZIndex = caption.ZIndex
	icon.Parent = button
	ItemIconUtil.apply(icon, UIIconIds.Info)

	label:Destroy()
	return button
end

local function buildDetail(screen: ScreenGui)
	local panel = Instance.new("Frame")
	panel.Name = "TowerTierDetail"
	panel.BackgroundColor3 = PANEL_COLOR
	panel.BorderSizePixel = 0
	panel.Visible = false
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.Size = UDim2.fromOffset(320, 0)
	panel.ZIndex = 40
	panel.Active = true
	panel.Parent = screen
	local content = stylePanel(panel, STROKE_COLOR)

	local title = makeLabel(content, "Title", UDim2.new(1, -28, 0, 24), 1)
	title.FontFace = TITLE_FONT
	title.TextSize = 18
	local close = Instance.new("ImageButton")
	close.Name = "CloseButton"
	close.BackgroundTransparency = 1
	close.AnchorPoint = Vector2.new(1, 0)
	close.Position = UDim2.new(1, 0, 0, 0)
	close.Size = UDim2.fromOffset(24, 24)
	close.ZIndex = 3
	close.Parent = panel
	close.Position = UDim2.new(1, -14, 0, 12)
	ItemIconUtil.apply(close, UIIconIds.Close)
	close.Activated:Connect(function()
		setDetailOpen(false)
	end)

	detailRows.Energy = makeRow(content, "Energy", 2, ITEM_ENERGY, false)
	detailRows.Health = makeRow(content, "Health", 3, ITEM_HEALTH, false)
	detailRows.Attack = makeRow(content, "Attack", 4, ITEM_ATTACK, false)
	detailRows.AttackSpeed = makeRow(content, "AttackSpeed", 5, ITEM_ATTACK_SPEED, false)
	detailFrame = panel
end

local function buildNotice(playerGui: PlayerGui)
	local screen = Instance.new("ScreenGui")
	screen.Name = "TowerTierNoticeGui"
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = false
	screen.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	screen.DisplayOrder = 12
	screen.Enabled = true
	screen.Parent = playerGui

	local card = Instance.new("CanvasGroup")
	card.Name = "Notice"
	card.BackgroundColor3 = PANEL_COLOR
	card.BorderSizePixel = 0
	card.AnchorPoint = Vector2.new(0.5, 0)
	card.Position = UDim2.new(0.5, 0, 0, 8)
	card.AutomaticSize = Enum.AutomaticSize.Y
	card.Size = UDim2.fromOffset(420, 0)
	card.Visible = false
	card.GroupTransparency = 1
	card.Active = false
	card.Interactable = false
	card.Selectable = false
	card.Parent = screen
	local content = stylePanel(card, MINT_STROKE)

	local function decor(name: string, position: UDim2): ImageLabel
		local image = Instance.new("ImageLabel")
		image.Name = name
		image.BackgroundTransparency = 1
		image.Size = UDim2.fromOffset(18, 18)
		image.Position = position
		image.AnchorPoint = Vector2.new(0.5, 0.5)
		image.Active = false
		image.Interactable = false
		image.Selectable = false
		image.ZIndex = 3
		image.Parent = card
		ItemIconUtil.apply(image, UIIconIds.Effects)
		table.insert(noticeDecor, image)
		return image
	end
	decor("SparkleLeft", UDim2.new(0, 18, 0, 8))
	decor("SparkleRight", UDim2.new(1, -18, 0, 8))

	noticeTitle = makeLabel(content, "Title", UDim2.new(1, 0, 0, 26), 1)
	noticeTitle.FontFace = TITLE_FONT
	noticeTitle.TextXAlignment = Enum.TextXAlignment.Center
	noticeTitle.TextSize = 22

	local tierRow = Instance.new("Frame")
	tierRow.Name = "Tier"
	tierRow.BackgroundTransparency = 1
	tierRow.Size = UDim2.new(1, 0, 0, 32)
	tierRow.LayoutOrder = 2
	tierRow.Active = false
	tierRow.Interactable = false
	tierRow.Parent = content
	local tierList = Instance.new("UIListLayout")
	tierList.FillDirection = Enum.FillDirection.Horizontal
	tierList.HorizontalAlignment = Enum.HorizontalAlignment.Center
	tierList.VerticalAlignment = Enum.VerticalAlignment.Center
	tierList.SortOrder = Enum.SortOrder.LayoutOrder
	tierList.Padding = UDim.new(0, 8)
	tierList.Parent = tierRow
	noticeTierOld = makeLabel(tierRow, "From", UDim2.fromOffset(48, 32), 1)
	noticeTierOld.TextXAlignment = Enum.TextXAlignment.Center
	noticeTierOld.FontFace = TITLE_FONT
	local arrow = makeLabel(tierRow, "Arrow", UDim2.fromOffset(24, 32), 2)
	arrow.Text = "→"
	arrow.TextXAlignment = Enum.TextXAlignment.Center
	noticeTierNew = makeLabel(tierRow, "To", UDim2.fromOffset(48, 32), 3)
	noticeTierNew.TextXAlignment = Enum.TextXAlignment.Center
	noticeTierNew.FontFace = TITLE_FONT
	noticeTierNew.TextColor3 = MINT

	noticeRows.Energy = makeRow(content, "Energy", 3, ITEM_ENERGY, true)
	noticeRows.Health = makeRow(content, "Health", 4, ITEM_HEALTH, true)
	noticeRows.Attack = makeRow(content, "Attack", 5, ITEM_ATTACK, true)

	local function passInput(root: Instance)
		if root:IsA("GuiObject") then
			root.Active = false
			root.Interactable = false
			root.Selectable = false
		end
		for _, child in root:GetDescendants() do
			if child:IsA("GuiObject") then
				child.Active = false
				child.Interactable = false
				child.Selectable = false
			end
		end
	end
	passInput(card)

	noticeScreen = screen
	noticeCard = card
	screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutNotice)
end

local function bind(screen: ScreenGui)
	local container = screen:FindFirstChild("MainDeckUI", true)
	container = if container ~= nil then container:FindFirstChild("ExpGaugeContainer", true) else nil
	local label = if container ~= nil then container:FindFirstChild("LevelLabel") else nil
	if label ~= nil and label:IsA("TextButton") then
		tierButton = label
	elseif label ~= nil and label:IsA("TextLabel") then
		tierButton = convertTierButton(label)
	else
		warn("[TowerTierHudController] LevelLabel 을 찾지 못했습니다.")
		return
	end

	buildDetail(screen)
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	if playerGui ~= nil and playerGui:IsA("PlayerGui") then
		buildNotice(playerGui)
	end

	local button = tierButton
	if button ~= nil then
		button.Activated:Connect(function()
			setDetailOpen(not detailOpen)
		end)
	end

	UserInputService.InputBegan:Connect(function(input: InputObject)
		if not detailOpen then
			return
		end
		local kind = input.UserInputType
		if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch then
			return
		end
		local panel = detailFrame
		local host = tierButton
		if panel ~= nil and pointInside(panel, input.Position) then
			return
		end
		if host ~= nil and pointInside(host, input.Position) then
			return
		end
		setDetailOpen(false)
	end)

	screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		layoutDetail()
		layoutNotice()
	end)
end

function TowerTierHudController.init()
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
		local screen = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
		if screen == nil or not screen:IsA("ScreenGui") then
			return
		end
		bind(screen)
		refreshStaticLabels()
		refreshDetail()
		task.spawn(function()
			Localization.preloadAsync()
			if screen.Parent == nil then
				return
			end
			refreshStaticLabels()
			refreshDetail()
			if showing ~= nil then
				refreshNoticeText(showing)
			end
		end)

		player:GetPropertyChangedSignal("LocaleId"):Connect(function()
			Localization.invalidate(player)
			refreshStaticLabels()
			refreshDetail()
			if showing ~= nil then
				refreshNoticeText(showing)
			end
		end)
	end)

	PlayerDataController.onChanged(function()
		refreshDetail()
		if showing ~= nil then
			refreshNoticeText(showing)
		end
	end)
	GuiController.onChanged(function(current)
		if current ~= "MainDeck" then
			setDetailOpen(false)
		end
	end)
	LobbyHudController.onOrbDetailChanged(function(open: boolean)
		if open then
			setDetailOpen(false)
		end
	end)
	SettingsController.onEffectiveChanged(function(settings)
		setDecorVisible(not settings.ReducedVFX)
	end)

	RunService.Heartbeat:Connect(function()
		stepNotice()
	end)
end

return TowerTierHudController
