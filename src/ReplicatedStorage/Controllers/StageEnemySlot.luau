--!strict
--[[
	StageEnemySlot (Client)
	역할: 일반·나이트 입장창과 속성 던전 입장창이 같은 출현 유닛 슬롯을 씁니다.
	      정사각형 초상화, 등급 테두리, 하단 레벨, 좌상단 BOSS 배지, 우상단 속성 아이콘을 맞춥니다.
	      슬롯을 누르면 그 레벨의 스탯 팝업을 하나만 띄웁니다.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Enums = require(Shared:WaitForChild("Enums"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local BossGradeData = require(Data:WaitForChild("BossGradeData"))
local BossRules = require(Util:WaitForChild("BossRules"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local StageEnemyPreview = require(Util:WaitForChild("StageEnemyPreview"))
local StatUtil = require(Util:WaitForChild("StatUtil"))
local UnitData = require(Data:WaitForChild("UnitData"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))

local COLOR_INK = Color3.fromRGB(33, 28, 48)
local COLOR_TEXT = Color3.fromRGB(245, 247, 251)
local COLOR_GOLD = Color3.fromRGB(255, 214, 74)
local COLOR_PURPLE = Color3.fromRGB(118, 91, 159)
local BOSS_STROKE_COLOR = Color3.fromRGB(255, 176, 64)
local FONT_BLACK = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.ExtraBold)
local SLOT_CLICK_ATTRIBUTE = "StageEnemySlotClick"
local STAT_ITEM_IDS = { 10023, 10024, 10025, 10026, 10027, 10028, 10002 }
-- 스탯 팝업의 기준 크기는 이전 크기의 120% 입니다.
local POPUP_FACTOR = 1.2
local function popupPx(value: number): number
	return math.max(1, math.floor(value * POPUP_FACTOR + 0.5))
end
local POPUP_WIDTH = popupPx(280)
local POPUP_CELL_H = popupPx(24)
local POPUP_DAMAGE_H = popupPx(36)
local POPUP_PAD = popupPx(8)
local POPUP_GAP = popupPx(4)
local POPUP_ICON = popupPx(16)
local POPUP_ICON_PAD = popupPx(4)
local POPUP_TEXT = popupPx(13)
local POPUP_TEXT_TALL = popupPx(12)
local POPUP_HEIGHT = POPUP_PAD * 2 + POPUP_DAMAGE_H + POPUP_CELL_H * 3 + POPUP_GAP * 3
local POPUP_MARGIN = 8
local SAFE_PROBE_NAME = "StageEnemyStatSafeProbe"

local warned: { [string]: boolean } = {}
local statPopup: Frame? = nil
local statRows: { TextLabel } = {}
local popupAnchor: GuiObject? = nil
local pointerBound = false
local placementBound = false
local placementQueued = false
local pressOrigin: Vector2? = nil

local StageEnemySlot = {}

local function warnOnce(key: string, message: string)
	if warned[key] == true then
		return
	end
	warned[key] = true
	warn(message)
end

local function setPassive(gui: GuiObject)
	gui.Active = false
	gui.Interactable = false
	gui.Selectable = false
end

local function caption(parent: Instance, name: string): TextLabel
	local label = TextLabelUtil.create()
	label.Name = name
	label.BackgroundColor3 = Color3.new(0, 0, 0)
	label.BackgroundTransparency = 0.35
	label.BorderSizePixel = 0
	label.FontFace = FONT_BLACK
	label.Text = ""
	label.TextColor3 = COLOR_TEXT
	label.TextScaled = false
	label.TextWrapped = false
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Active = false
	label.ZIndex = 6
	label.Parent = parent
	local stroke = Instance.new("UIStroke")
	stroke.Name = "TextStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Color = Color3.new(0, 0, 0)
	stroke.Thickness = 1
	stroke.Parent = label
	MintTextStyle.showOnDark(label)
	return label
end

local function roundCaption(label: TextLabel, cornerName: string, radius: number)
	local corner = label:FindFirstChild(cornerName)
	if corner == nil or not corner:IsA("UICorner") then
		local created = Instance.new("UICorner")
		created.Name = cornerName
		created.Parent = label
		corner = created
	end
	if corner ~= nil and corner:IsA("UICorner") then
		corner.CornerRadius = UDim.new(0, radius)
	end
	label.ClipsDescendants = true
end

local function findCaption(slot: Instance, name: string): TextLabel?
	local portrait = slot:FindFirstChild("Portrait")
	local found = if portrait ~= nil then portrait:FindFirstChild(name) else nil
	if found == nil then
		found = slot:FindFirstChild(name)
	end
	if found ~= nil and found:IsA("TextLabel") then
		return found
	end
	return nil
end

local function captionInset(strokeThickness: number, cornerRadius: number): number
	return math.max(2, math.ceil(strokeThickness), math.ceil(cornerRadius * 0.35))
end

function StageEnemySlot.layoutChrome(slot: GuiObject, icon: number, fitBossLabel: boolean?)
	local isBoss = string.sub(slot.Name, 1, 5) == "Boss_"
	local portrait = slot:FindFirstChild("Portrait")
	local cornerRadius = 4
	local strokeThickness = if isBoss then 2.5 else 1.5
	if portrait ~= nil and portrait:IsA("ImageLabel") then
		portrait.ClipsDescendants = true
		local corner = portrait:FindFirstChildOfClass("UICorner")
		if corner ~= nil then
			cornerRadius = corner.CornerRadius.Offset
		end
		local portraitStroke = portrait:FindFirstChild("PortraitStroke")
		if portraitStroke ~= nil and portraitStroke:IsA("UIStroke") then
			strokeThickness = portraitStroke.Thickness
		end
	end

	local inset = captionInset(strokeThickness, cornerRadius)
	local elementSize = 0
	local element = if portrait ~= nil then portrait:FindFirstChild("ElementIcon") else nil
	if element ~= nil and element:IsA("ImageLabel") and element.Visible then
		elementSize = math.clamp(math.floor(icon * 0.32), 12, 28)
		element.AnchorPoint = Vector2.new(1, 0)
		element.Position = UDim2.new(1, -inset, 0, inset)
		element.Size = UDim2.fromOffset(elementSize, elementSize)
	end
	local elementReserve = if elementSize > 0 then elementSize + 4 else 0
	local staleCrown = slot:FindFirstChild("Crown")
	if staleCrown ~= nil then
		staleCrown:Destroy()
	end
	if portrait ~= nil then
		local portraitCrown = portrait:FindFirstChild("Crown")
		if portraitCrown ~= nil then
			portraitCrown:Destroy()
		end
	end

	local level = findCaption(slot, "Level")
	if level ~= nil then
		local edgeInset = math.max(1, math.ceil(strokeThickness / 2))
		local sideInset = edgeInset
		if cornerRadius > edgeInset then
			local remaining = cornerRadius - edgeInset
			local cut = cornerRadius - math.sqrt(math.max(0, cornerRadius * cornerRadius - remaining * remaining))
			sideInset = math.max(edgeInset, math.ceil(cut))
		end
		local inner = math.max(1, icon - (sideInset * 2))
		local barMin = if fitBossLabel == true then 14 else 12
		local barHeight = math.min(inner, math.clamp(math.floor(icon * 0.2), barMin, 18))
		local barRadius = math.min(math.floor(barHeight * 0.45), math.max(2, cornerRadius - edgeInset))
		level.AnchorPoint = Vector2.new(0.5, 1)
		level.Position = UDim2.new(0.5, 0, 1, -edgeInset)
		level.Size = UDim2.fromOffset(inner, barHeight)
		local textTrim = if fitBossLabel == true then 2 else 4
		level.TextSize = math.clamp(barHeight - textTrim, 10, 14)
		level.BackgroundTransparency = 0.5
		if fitBossLabel == true then
			level.TextTruncate = Enum.TextTruncate.None
			level.TextWrapped = false
		end
		roundCaption(level, "LevelCorner", barRadius)
	end

	local topRoom = math.max(1, icon - (inset * 2) - elementReserve)
	local bossMark = findCaption(slot, "BossMark")
	if bossMark ~= nil then
		local available = topRoom
		local badgeHeight = math.min(available, math.clamp(math.floor(icon * 0.22), 12, 18))
		local badgeWidth = math.max(1, math.min(math.floor(icon * 0.46), available))
		local textSize = math.clamp(badgeHeight - 2, 10, 14)
		if fitBossLabel == true then
			local function measured(size: number): number
				return TextService:GetTextSize(bossMark.Text, size, Enum.Font.GothamBold, Vector2.new(240, 40)).X + 2
			end
			local padX = 6
			textSize = math.clamp(math.floor(icon * 0.22), 11, 16)
			while textSize > 9 and measured(textSize) + padX > available do
				if padX > 2 then
					padX -= 2
				else
					textSize -= 1
				end
			end
			badgeWidth = math.min(available, measured(textSize) + padX)
			local levelReserve = math.clamp(math.floor(icon * 0.24), 14, 20)
			local inner = math.max(1, icon - (inset * 2))
			badgeHeight = math.min(math.max(textSize + 4, 12), math.max(12, inner - levelReserve - 2))
			bossMark.TextTruncate = Enum.TextTruncate.None
			bossMark.TextWrapped = false
		end
		local badgeRadius = math.min(math.floor(badgeHeight * 0.45), math.max(2, cornerRadius - inset))
		bossMark.AnchorPoint = Vector2.new(0, 0)
		bossMark.Position = UDim2.fromOffset(inset, inset)
		bossMark.Size = UDim2.fromOffset(badgeWidth, badgeHeight)
		bossMark.TextSize = textSize
		bossMark.ZIndex = 6
		roundCaption(bossMark, "BossMarkCorner", badgeRadius)
	end
end

local function localized(player: Player, key: string, fallback: string, args: Localization.TextArgs?): string
	local text = Localization.getTextAsync(key, player, args)
	if text == "" or text == key then
		if args == nil then
			return fallback
		end
		local filled = fallback
		for name, arg in args do
			filled = string.gsub(filled, `%{` .. name .. `}`, tostring(arg))
		end
		return filled
	end
	return text
end

local function formatStatNumber(value: number): string
	if value ~= value or value == math.huge or value == -math.huge then
		return "0"
	end
	if value == math.floor(value) then
		return CurrencyUtil.format(value)
	end
	return string.format("%.1f", value)
end

local function formatSpeed(value: number): string?
	if value ~= value or value == math.huge or value == -math.huge then
		return nil
	end
	if value == math.floor(value) then
		return tostring(math.floor(value))
	end
	return string.format("%.1f", value)
end

local function damageTypeText(stats: UnitData.UnitStats, player: Player, damageType: Enums.DamageType?): string
	local keys = LocalizationKeys.UI.Deck
	local applied = if damageType ~= nil then damageType else stats.DamageType
	if damageType == nil and stats.MoveType == Enums.MoveType.Collision then
		return localized(player, keys.CollisionDamage, "Collision")
	end
	if applied == Enums.DamageType.Multi then
		return localized(player, keys.DamageArea, "Area")
	end
	if applied == Enums.DamageType.TargetMulti then
		return localized(player, keys.DamageTargetArea, "Target Area")
	end
	return localized(player, keys.DamageSingle, "Single")
end

local function attackTypeText(attackType: Enums.AttackType, player: Player): string
	local keys = LocalizationKeys.UI.Deck
	if attackType == Enums.AttackType.All then
		return localized(player, keys.All, "All")
	end
	if attackType == Enums.AttackType.Tower then
		return localized(player, keys.Tower, "Tower")
	end
	return localized(player, keys.Ground, "Ground")
end

local function rangeText(stats: UnitData.UnitStats, player: Player, range: number?): string
	local value = if range ~= nil then range else stats.Range
	if stats.RangeType == Enums.RangeType.Melee then
		local melee = localized(player, LocalizationKeys.UI.Deck.Melee, "Melee")
		return `{melee}({value})`
	end
	return tostring(value)
end

local function statValue(parent: Frame, itemId: number?): TextLabel
	local icon = Instance.new("ImageLabel")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, POPUP_ICON_PAD, 0.5, 0)
	icon.Size = UDim2.fromOffset(POPUP_ICON, POPUP_ICON)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ZIndex = 82
	icon.Active = false
	icon.Parent = parent
	if itemId ~= nil then
		local applied = ItemIconUtil.apply(icon, itemId)
		icon.ImageTransparency = if applied then 0 else 1
	end

	local value = Instance.new("TextLabel")
	value.Name = "Value"
	value.BackgroundTransparency = 1
	value.BorderSizePixel = 0
	local textLeft = POPUP_ICON_PAD + POPUP_ICON + POPUP_ICON_PAD
	value.Position = UDim2.fromOffset(textLeft, 0)
	value.Size = UDim2.new(1, -(textLeft + POPUP_ICON_PAD), 1, 0)
	value.FontFace = FONT_BLACK
	value.Text = ""
	value.TextColor3 = COLOR_TEXT
	value.TextSize = POPUP_TEXT
	value.TextScaled = false
	value.TextWrapped = false
	value.TextTruncate = Enum.TextTruncate.AtEnd
	value.TextXAlignment = Enum.TextXAlignment.Left
	value.TextYAlignment = Enum.TextYAlignment.Center
	value.ZIndex = 82
	value.Active = false
	value.Parent = parent
	MintTextStyle.showOnDark(value)
	return value
end

local function statCell(parent: Frame, name: string, itemId: number?): (Frame, TextLabel)
	local cell = Instance.new("Frame")
	cell.Name = name
	cell.BackgroundColor3 = Color3.fromRGB(41, 33, 58)
	cell.BorderSizePixel = 0
	cell.Size = UDim2.new(0.5, -3, 1, 0)
	cell.ZIndex = 81
	cell.Active = false
	cell.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = cell
	return cell, statValue(cell, itemId)
end

local function statRow(parent: Frame, name: string, order: number, height: number): Frame
	local row = Instance.new("Frame")
	row.Name = name
	row.BackgroundTransparency = 1
	row.BorderSizePixel = 0
	row.LayoutOrder = order
	row.Size = UDim2.new(1, 0, 0, height)
	row.ZIndex = 81
	row.Active = false
	row.Parent = parent
	return row
end

local function popupScreen(anchor: Instance): ScreenGui?
	local current: Instance? = anchor
	while current ~= nil do
		if current:IsA("ScreenGui") then
			return current
		end
		current = current.Parent
	end
	return nil
end

local function panelScale(screen: ScreenGui): number
	local panel = screen:FindFirstChild("MainPanel", true)
	if panel == nil then
		return 1
	end
	local uiScale = panel:FindFirstChildOfClass("UIScale")
	if uiScale ~= nil and uiScale.Scale > 0 then
		return uiScale.Scale
	end
	return 1
end

local function safeRect(): (Vector2, Vector2)
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	if playerGui ~= nil and playerGui:IsA("PlayerGui") then
		local probe = playerGui:FindFirstChild(SAFE_PROBE_NAME)
		if probe == nil or not probe:IsA("ScreenGui") then
			local created = Instance.new("ScreenGui")
			created.Name = SAFE_PROBE_NAME
			created.ResetOnSpawn = false
			created.Enabled = true
			created.DisplayOrder = 0
			created.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
			created.ClipToDeviceSafeArea = true
			created.Parent = playerGui
			probe = created
		end
		if probe:IsA("ScreenGui") and probe.AbsoluteSize.X > 0 and probe.AbsoluteSize.Y > 0 then
			return probe.AbsolutePosition, probe.AbsoluteSize
		end
	end

	local camera = Workspace.CurrentCamera
	local viewport = if camera ~= nil then camera.ViewportSize else Vector2.new(1280, 720)
	local inset = GuiService:GetGuiInset()
	return inset, Vector2.new(math.max(1, viewport.X - inset.X), math.max(1, viewport.Y - inset.Y))
end

local function popupScaleObject(popup: Frame): UIScale
	local scaleObject = popup:FindFirstChild("PopupScale")
	if scaleObject == nil or not scaleObject:IsA("UIScale") then
		local created = Instance.new("UIScale")
		created.Name = "PopupScale"
		created.Parent = popup
		scaleObject = created
	end
	return scaleObject :: UIScale
end

-- 입장창 배율을 유지한 120% 크기에서 시작하고, 안전 영역보다 크면 그 안에 들어가도록 줄입니다.
local function placeStatPopup(anchor: GuiObject, screen: ScreenGui)
	local popup = statPopup
	if popup == nil or anchor.Parent == nil then
		return
	end
	local safeOrigin, safeSize = safeRect()
	local availW = math.max(1, safeSize.X - POPUP_MARGIN * 2)
	local availH = math.max(1, safeSize.Y - POPUP_MARGIN * 2)
	local base = panelScale(screen)
	local fit = math.min(base, availW / POPUP_WIDTH, availH / POPUP_HEIGHT)
	if fit ~= fit or fit <= 0 then
		fit = base
	end
	popupScaleObject(popup).Scale = fit

	local visualW = POPUP_WIDTH * fit
	local visualH = POPUP_HEIGHT * fit
	local minX = safeOrigin.X + POPUP_MARGIN
	local minY = safeOrigin.Y + POPUP_MARGIN
	local maxX = math.max(minX, safeOrigin.X + safeSize.X - POPUP_MARGIN - visualW)
	local maxY = math.max(minY, safeOrigin.Y + safeSize.Y - POPUP_MARGIN - visualH)
	local x = anchor.AbsolutePosition.X
	local above = anchor.AbsolutePosition.Y - visualH - 6
	local y = if above < minY then anchor.AbsolutePosition.Y + anchor.AbsoluteSize.Y + 6 else above
	x = math.clamp(x, minX, maxX)
	y = math.clamp(y, minY, maxY)
	local origin = screen.AbsolutePosition
	popup.Position = UDim2.fromOffset(x - origin.X, y - origin.Y)
end

local function requestPlacement()
	if placementQueued then
		return
	end
	placementQueued = true
	task.defer(function()
		placementQueued = false
		local popup = statPopup
		local anchor = popupAnchor
		local parent = if popup ~= nil then popup.Parent else nil
		if popup == nil or not popup.Visible or anchor == nil or parent == nil or not parent:IsA("ScreenGui") then
			return
		end
		placeStatPopup(anchor, parent)
	end)
end

local function bindPlacement()
	if placementBound then
		return
	end
	placementBound = true
	local viewportConnection: RBXScriptConnection? = nil
	local function bindViewport(camera: Camera?)
		if viewportConnection ~= nil then
			viewportConnection:Disconnect()
			viewportConnection = nil
		end
		if camera == nil then
			return
		end
		viewportConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(requestPlacement)
	end
	bindViewport(Workspace.CurrentCamera)
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		bindViewport(Workspace.CurrentCamera)
		requestPlacement()
	end)
	safeRect()
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	local probe = if playerGui ~= nil then playerGui:FindFirstChild(SAFE_PROBE_NAME) else nil
	if probe ~= nil and probe:IsA("ScreenGui") then
		probe:GetPropertyChangedSignal("AbsoluteSize"):Connect(requestPlacement)
	end
	GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(requestPlacement)
end

local function pointHitsPopupOrSlot(position: Vector2): boolean
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	if playerGui == nil or not playerGui:IsA("PlayerGui") then
		return false
	end
	local popup = statPopup
	for _, obj in playerGui:GetGuiObjectsAtPosition(position.X, position.Y) do
		if popup ~= nil and obj:IsDescendantOf(popup) then
			return true
		end
		local cursor: Instance? = obj
		while cursor ~= nil do
			if cursor:GetAttribute(SLOT_CLICK_ATTRIBUTE) == true then
				return true
			end
			cursor = cursor.Parent
		end
	end
	return false
end

local function bindPopupHide(host: GuiObject)
	local screen: Instance? = host
	while screen ~= nil and not screen:IsA("ScreenGui") do
		screen = screen.Parent
	end
	if screen == nil or not screen:IsA("ScreenGui") or screen:GetAttribute("StageEnemyStatHideBound") == true then
		return
	end
	local entryScreen = screen
	entryScreen:SetAttribute("StageEnemyStatHideBound", true)
	entryScreen:GetPropertyChangedSignal("Enabled"):Connect(function()
		local current = statPopup
		if current ~= nil and not entryScreen.Enabled then
			current.Visible = false
		end
	end)
end

local function ensureStatPopup(screen: ScreenGui): Frame
	bindPopupHide(screen)
	local existing = statPopup
	if existing ~= nil and existing.Parent ~= nil then
		if existing.Parent ~= screen then
			existing.Parent = screen
		end
		return existing
	end

	table.clear(statRows)
	local popup = Instance.new("Frame")
	popup.Name = "StageEnemyStatPopup"
	popup.AnchorPoint = Vector2.new(0, 0)
	popup.BackgroundColor3 = Color3.fromRGB(28, 20, 44)
	popup.BorderSizePixel = 0
	popup.Visible = false
	popup.Active = true
	popup.Size = UDim2.fromOffset(POPUP_WIDTH, POPUP_HEIGHT)
	popup.ZIndex = 80
	popup.Parent = screen
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, popupPx(8))
	corner.Parent = popup
	local stroke = Instance.new("UIStroke")
	stroke.Color = COLOR_PURPLE
	stroke.Thickness = 1.5
	stroke.Parent = popup
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, POPUP_PAD)
	padding.PaddingBottom = UDim.new(0, POPUP_PAD)
	padding.PaddingLeft = UDim.new(0, POPUP_PAD)
	padding.PaddingRight = UDim.new(0, POPUP_PAD)
	padding.Parent = popup
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.Padding = UDim.new(0, POPUP_GAP)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = popup

	local rowSpecs: { { Height: number, Left: number, Right: number? } } = {
		{ Height = POPUP_DAMAGE_H, Left = STAT_ITEM_IDS[1], Right = STAT_ITEM_IDS[2] },
		{ Height = POPUP_CELL_H, Left = STAT_ITEM_IDS[3], Right = STAT_ITEM_IDS[4] },
		{ Height = POPUP_CELL_H, Left = STAT_ITEM_IDS[5], Right = STAT_ITEM_IDS[6] },
		{ Height = POPUP_CELL_H, Left = STAT_ITEM_IDS[7], Right = nil },
	}
	for index, spec in rowSpecs do
		local row = statRow(popup, `Row_{index}`, index, spec.Height)
		local leftCell, left = statCell(row, "Left", spec.Left)
		leftCell.Position = UDim2.fromOffset(0, 0)
		table.insert(statRows, left)
		local rightId = spec.Right
		if rightId ~= nil then
			local rightCell, right = statCell(row, "Right", rightId)
			rightCell.Position = UDim2.new(0.5, 3, 0, 0)
			table.insert(statRows, right)
		end
	end

	statPopup = popup
	return popup
end

-- 보스 HP·피해는 그 레벨의 성장값을 구한 뒤 BossGradeDataSheet 배율을 곱합니다.
-- 이동·공격 주기는 시트 기본값에 같은 등급 배율을 곱합니다.
local function bossCombat(
	stats: UnitData.UnitStats,
	unitId: number,
	level: number,
	bossGrade: number
): { Hp: number, Damage: number, Speed: number, AttackSpeed: number }?
	if bossGrade < 1 then
		return nil
	end
	local grade = BossGradeData.get(bossGrade)
	if grade == nil then
		warnOnce(
			`boss-grade-{bossGrade}`,
			`[StageEnemySlot] BossGradeDataSheet.Id({bossGrade}) 를 찾지 못했습니다.`
		)
		return nil
	end
	local grown = StatUtil.resolveCombatStats(unitId, math.max(level, 1))
	local hp, damage, speed, attackSpeed = BossRules.applyRates(
		if grown ~= nil then grown.Hp else stats.Hp,
		if grown ~= nil then grown.Damage else stats.Damage,
		stats.Speed,
		stats.AttackSpeed,
		1,
		grade.HpRate,
		grade.DamageRate,
		grade.SpeedRate,
		grade.AttackSpeedRate,
		grade.Scale
	)
	return {
		Hp = hp,
		Damage = damage,
		Speed = speed,
		AttackSpeed = attackSpeed,
	}
end

local function showStatPopup(anchor: GuiObject, unitId: number, level: number, bossGrade: number)
	local screen = popupScreen(anchor)
	local player = Players.LocalPlayer
	local stats = UnitData.getUnit(unitId)
	if screen == nil or player == nil or stats == nil then
		return
	end
	local popup = ensureStatPopup(screen)
	local graded = bossCombat(stats, unitId, level, bossGrade)
	local damage = stats.Damage
	local hp = stats.Hp
	local fireRate = stats.AttackSpeed
	local moveSpeed = stats.Speed
	if graded ~= nil then
		damage = graded.Damage
		hp = graded.Hp
		fireRate = graded.AttackSpeed
		moveSpeed = graded.Speed
	else
		local combat = StatUtil.resolveCombatStats(unitId, math.max(level, 1))
		if combat ~= nil then
			damage = combat.Damage
			hp = combat.Hp
		end
	end
	local isCollision = stats.MoveType == Enums.MoveType.Collision
	local dps = if isCollision then damage elseif fireRate > 0 then damage / fireRate else damage
	local second = localized(player, LocalizationKeys.UI.Deck.Second, "sec")
	local speed = formatSpeed(moveSpeed)
	local move = if speed ~= nil
		then localized(player, LocalizationKeys.UI.Deck.MoveSpeed, `Move Speed {speed}`, { speed = speed })
		else ""
	local attackType = stats.AttackType
	local attackRange = stats.Range
	local damageType = stats.DamageType
	if bossGrade >= 1 then
		local grade = BossGradeData.get(bossGrade)
		local attackRangeBonus = if grade ~= nil then grade.AttackRangeBonus else 0
		local areaDamageRange = if grade ~= nil then grade.AreaDamageRange else 0
		-- 지상 보스는 전체를 타겟하고, 사거리에는 그 등급의 보너스를 더합니다.
		-- 단일 근접은 타겟 기준 광역, 단일 원거리는 공격자 기준 광역이 됩니다.
		attackType = BossRules.attackType(stats.AttackType) :: Enums.AttackType
		attackRange = BossRules.attackRange(stats.Range, attackRangeBonus)
		local sheetRadius = if stats.DamageType == Enums.DamageType.Multi and stats.RangeType == Enums.RangeType.Melee
			then stats.Range
			else stats.ProjectileDamageRange
		local converted = BossRules.areaDamage(stats.DamageType, stats.RangeType, sheetRadius, areaDamageRange)
		damageType = converted :: Enums.DamageType
	end

	local values = {
		`{formatStatNumber(damage)}\n{damageTypeText(stats, player, damageType)}`,
		formatStatNumber(dps),
		formatStatNumber(hp),
		`{formatStatNumber(fireRate)} {second}`,
		attackTypeText(attackType, player),
		rangeText(stats, player, attackRange),
		move,
	}
	for index, value in values do
		local label = statRows[index]
		if label ~= nil then
			label.Text = value
			label.TextSize = if index == 1 then POPUP_TEXT_TALL else POPUP_TEXT
			label.TextTruncate = if index == 1 then Enum.TextTruncate.None else Enum.TextTruncate.AtEnd
		end
	end
	popupAnchor = anchor
	popup.Visible = true
	bindPlacement()
	placeStatPopup(anchor, screen)
	requestPlacement()
end

local function slotFromPoint(position: Vector2): GuiObject?
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	if playerGui == nil or not playerGui:IsA("PlayerGui") then
		return nil
	end
	local popup = statPopup
	for _, obj in playerGui:GetGuiObjectsAtPosition(position.X, position.Y) do
		if popup ~= nil and popup.Visible and obj:IsDescendantOf(popup) then
			return nil
		end
		local cursor: Instance? = obj
		while cursor ~= nil do
			if cursor:IsA("GuiObject") and cursor:GetAttribute(SLOT_CLICK_ATTRIBUTE) == true then
				return cursor
			end
			cursor = cursor.Parent
		end
	end
	return nil
end

local function isPointer(input: InputObject): boolean
	local kind = input.UserInputType
	return kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch
end

local function bindPointer()
	if pointerBound then
		return
	end
	pointerBound = true
	UserInputService.InputBegan:Connect(function(input: InputObject)
		if not isPointer(input) then
			return
		end
		local position = Vector2.new(input.Position.X, input.Position.Y)
		pressOrigin = position
		local current = statPopup
		if current == nil or not current.Visible then
			return
		end
		if pointHitsPopupOrSlot(position) then
			return
		end
		current.Visible = false
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		if not isPointer(input) then
			return
		end
		local origin = pressOrigin
		pressOrigin = nil
		local position = Vector2.new(input.Position.X, input.Position.Y)
		if origin ~= nil and (position - origin).Magnitude > 16 then
			return
		end
		local slot = slotFromPoint(position)
		if slot == nil then
			return
		end
		local unitId = slot:GetAttribute("EnemyUnitId")
		local level = slot:GetAttribute("EnemyLevel")
		local gradeValue = slot:GetAttribute("EnemyBossGrade")
		if typeof(unitId) ~= "number" or typeof(level) ~= "number" then
			return
		end
		local bossGrade = if typeof(gradeValue) == "number" then gradeValue else 0
		showStatPopup(slot, unitId, level, bossGrade)
	end)
end

local function applyElementIcon(portrait: ImageLabel, unitId: number)
	local icon = Instance.new("ImageLabel")
	icon.Name = "ElementIcon"
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.AnchorPoint = Vector2.new(1, 0)
	icon.Position = UDim2.new(1, -4, 0, 4)
	icon.Size = UDim2.fromScale(0.32, 0.32)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ZIndex = 6
	setPassive(icon)
	icon.Parent = portrait

	local stats = UnitData.getUnit(unitId)
	local element = if stats ~= nil then stats.ElementType else nil
	local itemId = if element ~= nil and element ~= Enums.ElementTypes.None then UnitTemplateUtil.getElementItemId(element) else nil
	if itemId == nil then
		icon.Visible = false
		ItemIconUtil.clear(icon)
		return
	end
	local applied = ItemIconUtil.apply(icon, itemId)
	icon.Visible = applied
	icon.ImageTransparency = if applied then 0 else 1
end

local function bindSlotClick(host: Frame, unitId: number, level: number, bossGrade: number)
	host:SetAttribute(SLOT_CLICK_ATTRIBUTE, true)
	host:SetAttribute("EnemyUnitId", unitId)
	host:SetAttribute("EnemyLevel", level)
	host:SetAttribute("EnemyBossGrade", bossGrade)
	local hit = Instance.new("TextButton")
	hit.Name = "Hit"
	hit.BackgroundTransparency = 1
	hit.BorderSizePixel = 0
	hit.Text = ""
	hit.Active = true
	hit.Interactable = true
	hit.AutoButtonColor = false
	hit.Selectable = false
	hit.Size = UDim2.fromScale(1, 1)
	hit.ZIndex = 7
	hit.Parent = host
	hit.Activated:Connect(function()
		showStatPopup(host, unitId, level, bossGrade)
	end)
	bindPointer()
end

function StageEnemySlot.create(
	parent: Instance,
	areaId: number,
	stage: number,
	slot: StageEnemyPreview.EnemySlot,
	index: number,
	level: number
): Frame
	local host = Instance.new("Frame")
	host.Name = if slot.IsBoss then `Boss_{index}` else `Unit_{index}`
	host.BackgroundTransparency = 1
	host.BorderSizePixel = 0
	host.LayoutOrder = index
	host.Size = UDim2.fromOffset(48, 48)
	host.ClipsDescendants = false
	setPassive(host)
	host.Interactable = true
	host.Parent = parent

	local portrait = Instance.new("ImageLabel")
	portrait.Name = "Portrait"
	portrait.AnchorPoint = Vector2.new(0.5, 0.5)
	portrait.Position = UDim2.fromScale(0.5, 0.5)
	portrait.Size = UDim2.fromScale(1, 1)
	portrait.BackgroundColor3 = COLOR_INK
	portrait.BackgroundTransparency = 0
	portrait.BorderSizePixel = 0
	portrait.ScaleType = Enum.ScaleType.Crop
	portrait.ZIndex = 2
	portrait.ClipsDescendants = true
	setPassive(portrait)
	portrait.Parent = host

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = portrait

	local stroke = Instance.new("UIStroke")
	stroke.Name = "PortraitStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Thickness = if slot.IsBoss then 2.5 else 1.5
	stroke.Color = COLOR_PURPLE
	stroke.Parent = portrait
	if slot.IsBoss then
		stroke.Color = BOSS_STROKE_COLOR
	else
		local gradeColor = UnitTemplateUtil.getUnitGradeColor(slot.UnitId)
		if gradeColor == nil then
			warnOnce(
				`grade-{slot.UnitId}`,
				`[StageEnemySlot] 지역 {areaId} 스테이지 {stage} 유닛 {slot.UnitId} 등급색을 찾지 못했습니다.`
			)
		else
			stroke.Color = gradeColor
		end
	end

	local applied = UnitIconUtil.apply(portrait, slot.UnitId)
	if applied then
		UnitIconUtil.useContentRect(portrait)
		portrait.ScaleType = Enum.ScaleType.Crop
		portrait.ImageTransparency = 0
	else
		portrait.ImageTransparency = 1
		warnOnce(
			`icon-{slot.UnitId}`,
			`[StageEnemySlot] 지역 {areaId} 스테이지 {stage} 유닛 {slot.UnitId} 초상화를 적용하지 못했습니다.`
		)
	end

	local player = Players.LocalPlayer
	local levelLabel = caption(portrait, "Level")
	levelLabel.Text = if level > 0 and player ~= nil
		then Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.EnemyLevel, player, { level = level })
		else ""
	levelLabel.Visible = levelLabel.Text ~= ""
	levelLabel.AnchorPoint = Vector2.new(0.5, 1)
	levelLabel.Position = UDim2.new(0.5, 0, 1, -1)
	levelLabel.Size = UDim2.new(1, -8, 0.2, 0)
	levelLabel.BackgroundTransparency = 0.5
	levelLabel.ZIndex = 6
	roundCaption(levelLabel, "LevelCorner", 4)
	applyElementIcon(portrait, slot.UnitId)
	local bossGrade = 0
	if slot.IsBoss then
		local entry = AreaStageData.getStage(areaId, stage)
		if entry ~= nil and entry.BossGrade > 0 then
			bossGrade = entry.BossGrade
		else
			warnOnce(
				`boss-grade-{areaId}-{stage}`,
				`[StageEnemySlot] 지역 {areaId} 스테이지 {stage} 보스의 BossGrade 가 없습니다.`
			)
		end
	end
	bindSlotClick(host, slot.UnitId, level, bossGrade)

	if not slot.IsBoss then
		return host
	end

	local bossMark = caption(portrait, "BossMark")
	bossMark.Text = if player ~= nil
		then Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.BossMark, player)
		else "BOSS"
	bossMark.Visible = true
	bossMark.TextColor3 = COLOR_GOLD
	bossMark.AnchorPoint = Vector2.new(0, 0)
	bossMark.Position = UDim2.fromOffset(4, 4)
	bossMark.ZIndex = 6
	roundCaption(bossMark, "BossMarkCorner", 4)
	return host
end

function StageEnemySlot.clear(parent: Instance)
	if statPopup ~= nil then
		statPopup.Visible = false
	end
	for _, child in parent:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

function StageEnemySlot.collect(parent: Instance): { Frame }
	local slots: { Frame } = {}
	local function take(child: Instance)
		if child:IsA("Frame") and (string.sub(child.Name, 1, 5) == "Boss_" or string.sub(child.Name, 1, 5) == "Unit_") then
			table.insert(slots, child)
		end
	end
	for _, child in parent:GetChildren() do
		take(child)
		if child.Name == "EnemyLine" then
			for _, nested in child:GetChildren() do
				take(nested)
			end
		end
	end
	table.sort(slots, function(left, right)
		return left.LayoutOrder < right.LayoutOrder
	end)
	return slots
end

-- 슬롯을 같은 크기의 행으로 나누고, 주어진 칸 안에 마지막 슬롯까지 맞춥니다.
function StageEnemySlot.arrange(grid: Frame, width: number, height: number, gap: number, fitBossLabel: boolean?): number
	local slots = StageEnemySlot.collect(grid)
	for _, slot in slots do
		slot.Parent = grid
	end
	for _, child in grid:GetChildren() do
		if child.Name == "EnemyLine" then
			child:Destroy()
		end
	end

	local columns = StageEnemyPreview.columnCount(#slots)
	local usedRows = if #slots == 0 then 0 else math.ceil(#slots / columns)
	local icon = 1
	if columns > 0 then
		icon = math.max(1, math.floor((width - (gap * math.max(0, columns - 1))) / columns))
	end
	if usedRows > 0 then
		local byHeight = math.floor((height - (gap * math.max(0, usedRows - 1))) / usedRows)
		icon = math.max(1, math.min(icon, byHeight))
	end
	local gridLayout = grid:FindFirstChild("EnemyGridLayout")
	if gridLayout ~= nil and gridLayout:IsA("UIListLayout") then
		gridLayout.Padding = UDim.new(0, gap)
		gridLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		gridLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	end
	grid.Size = UDim2.fromOffset(width, if usedRows == 0 then 0 else (usedRows * icon) + (gap * math.max(0, usedRows - 1)))
	if usedRows == 0 then
		return 0
	end

	for rowIndex = 1, usedRows do
		local row = Instance.new("Frame")
		row.Name = "EnemyLine"
		row.BackgroundTransparency = 1
		row.BorderSizePixel = 0
		row.LayoutOrder = rowIndex
		row.Size = UDim2.fromOffset(width, icon)
		row.Parent = grid
		local rowList = Instance.new("UIListLayout")
		rowList.FillDirection = Enum.FillDirection.Horizontal
		rowList.HorizontalAlignment = Enum.HorizontalAlignment.Center
		rowList.VerticalAlignment = Enum.VerticalAlignment.Center
		rowList.SortOrder = Enum.SortOrder.LayoutOrder
		rowList.Padding = UDim.new(0, gap)
		rowList.Parent = row

		for column = 1, columns do
			local slot = slots[(rowIndex - 1) * columns + column]
			if slot == nil then
				break
			end
			slot.Parent = row
			slot.Size = UDim2.fromOffset(icon, icon)
			local portrait = slot:FindFirstChild("Portrait")
			if portrait ~= nil and portrait:IsA("ImageLabel") then
				portrait.AnchorPoint = Vector2.new(0.5, 0.5)
				portrait.Position = UDim2.fromScale(0.5, 0.5)
				portrait.Size = UDim2.fromOffset(icon, icon)
				local corner = portrait:FindFirstChildOfClass("UICorner")
				if corner ~= nil then
					corner.CornerRadius = UDim.new(0, math.max(4, math.floor(icon * 0.16)))
				end
				local portraitStroke = portrait:FindFirstChild("PortraitStroke")
				if portraitStroke ~= nil and portraitStroke:IsA("UIStroke") then
					local isBoss = string.sub(slot.Name, 1, 5) == "Boss_"
					portraitStroke.Thickness = if isBoss then 2.5 else 1.5
				end
			end
			StageEnemySlot.layoutChrome(slot, icon, fitBossLabel)
		end
	end
	return #slots
end

return StageEnemySlot
