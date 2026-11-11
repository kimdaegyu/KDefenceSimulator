--!strict
--[[
	LobbyHudController (Client)
	역할: Lobby MainDeckScreenGui 의 배치, 구슬 총량/상세, 재화 + , 설정 버튼을 맞춥니다.
	      요소의 디자인 크기는 rbxmx 가 갖고, 이 컨트롤러는 공통 배율과 그룹 위치만 갱신합니다.
	      우상단은 구슬, 골드, 공지, 설정 순서로 두고 골드 + 와 겹치지 않게 합니다.
	      안전 영역은 ScreenGui.ScreenInsets = DeviceSafeInsets 한 번만 적용합니다.
	      재화는 그 상단에서 12px, 하단 그룹은 그 하단에 두고 인셋을 다시 더하지 않습니다.
	      스마트폰 좌측 메뉴는 같은 크기로 Roblox 상단 메뉴 바로 아래에 둡니다.
	      골드·구슬 + 는 같은 통합 상점(CurrencyShopGui)을 열고 해당 행을 강조합니다.
	      구슬 상세(ToggleButton)와 구슬 +(PlusButton)는 서로 다른 버튼이라 입력이 겹치지 않습니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Util = Shared:WaitForChild("Util")

local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local Orb = require(Shared:WaitForChild("Orb"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SettingsUIController = require(Controllers:WaitForChild("SettingsUIController"))
local NotificationUIController = require(Controllers:WaitForChild("NotificationUIController"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local SafeHudPlacement = require(Util:WaitForChild("SafeHudPlacement"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))

export type PlayerData = PlayerDataSchema.PlayerData

local SCREEN_GUI_NAME = "MainDeckScreenGui"
local DETAIL_ACTION = "LobbyOrbDetailClose"
local ORB_DETAIL = LocalizationKeys.UI.OrbDetail
local ITEM_ID_ORB = 17
local DARK_ICON = Color3.fromRGB(33, 28, 48)

local LobbyHudController = {}

local isInitialized = false
local detailOpen = false
local orbDetailListeners: { (boolean) -> () } = {}
local screenGui: ScreenGui? = nil
local detailFrame: Frame? = nil
local blocker: GuiButton? = nil
local arrow: ImageLabel? = nil
local orbAmount: TextLabel? = nil
local orbIcon: ImageLabel? = nil
local orbOverride: number? = nil
local orbBaseline: number? = nil
local freeValue: TextLabel? = nil
local paidValue: TextLabel? = nil
local chargeValue: TextLabel? = nil

type StaticDetailLabel = { Label: TextLabel, Key: string }

local staticDetailLabels: { StaticDetailLabel } = {}
local placeDetail: () -> ()

local function translated(key: string): string?
	local text = Localization.getText(key)
	if text == key or string.find(text, "{", 1, true) ~= nil then
		return nil
	end
	return text
end

local function usageBodyText(): string
	local lead = translated(ORB_DETAIL.UsageLead) or ""
	local shortText = translated(ORB_DETAIL.UsageShort) or ""
	if lead ~= "" and shortText ~= "" then
		return lead .. "\n\n" .. shortText
	end
	return if lead ~= "" then lead else shortText
end

local function applyStaticDetail()
	for _, entry in staticDetailLabels do
		if entry.Label.Parent == nil then
			continue
		end
		local text = translated(entry.Key)
		if text ~= nil then
			entry.Label.Text = text
		end
	end
	if detailOpen then
		placeDetail()
	end
end

local function setDetailValue(label: TextLabel?, key: string)
	if label == nil or label.Parent == nil then
		return
	end
	label.AutoLocalize = false
	local text = translated(key)
	if text ~= nil then
		label.Text = text
	end
end

local function rememberStatic(parent: Instance, name: string, key: string)
	local label = parent:FindFirstChild(name)
	if label == nil or not label:IsA("TextLabel") then
		warn(`[LobbyHudController] OrbDetail.{name} TextLabel 을 찾지 못했습니다.`)
		return
	end
	label.AutoLocalize = false
	table.insert(staticDetailLabels, { Label = label, Key = key })
end

local function formatExact(amount: number): string
	return CurrencyUtil.format(math.floor(amount))
end

local function formatHud(amount: number): string
	local value = math.floor(amount)
	if value >= 1000000 then
		return string.format("%.1fM", value / 1000000)
	end
	if value >= 100000 then
		return string.format("%.1fK", value / 1000)
	end

	return formatExact(value)
end

local function applyChargeText(data: PlayerData, pendingFree: number)
	if chargeValue == nil then
		return
	end
	chargeValue.AutoLocalize = false

	local cap = Orb.getCap()
	if cap > 0 and Orb.getFree(data) + pendingFree >= cap then
		setDetailValue(chargeValue, ORB_DETAIL.ChargeFull)
		return
	end
	if Orb.getAddPerMinute() <= 0 or cap <= 0 then
		setDetailValue(chargeValue, ORB_DETAIL.ChargeDisabled)
		return
	end

	local seconds = Orb.getSecondsUntilNextClaim(data)
	local remain = if seconds == nil then 0 else math.max(0, math.floor(seconds))
	chargeValue.Text = string.format("%02d:%02d", math.floor(remain / 60), remain % 60)
end

local function restoreList(parent: Instance)
	local store = parent:FindFirstChild("LayoutStore")
	if store == nil then
		return
	end

	local list = store:FindFirstChildOfClass("UIListLayout")
	if list ~= nil then
		list.Parent = parent
	end
	store:Destroy()
end

local function setGroupScale(parent: Instance, scale: number)
	for _, child in parent:GetChildren() do
		if child:IsA("UIScale") and child.Name ~= "HudScale" then
			child:Destroy()
		end
	end

	local existing = parent:FindFirstChild("HudScale")
	local uiScale: UIScale
	if existing ~= nil and existing:IsA("UIScale") then
		uiScale = existing
	else
		uiScale = Instance.new("UIScale")
		uiScale.Name = "HudScale"
		uiScale.Parent = parent
	end
	uiScale.Scale = scale
end

local SAFE_EDGE = SafeHudPlacement.Edge
local CONTROL_GAP = 8
local MENU_TOP_GAP = 8
local PHONE_MENU_FACTOR = 0.9
local TOP_BAR_FACTOR = SafeHudPlacement.TopBarFactor
-- 덱과 양옆 버튼 사이. 디자인 픽셀이며 그룹 배율과 함께 커집니다.
local BOTTOM_GAP = 16
-- 오오라 노티스가 버튼 밖으로 나가는 거리. NoticeBadgeUtil 과 같습니다.
local BADGE_HANG = 4

local layoutQueued = false

-- ScreenGui 가 이미 기기 안전 영역 안에 있을 때, 그 위로 더 내려온 Roblox 상단 메뉴 높이.
local function topbarOverflow(screen: ScreenGui): number
	local screenTop = screen.AbsolutePosition.Y
	local ok, topbar = pcall(function()
		return GuiService.TopbarInset
	end)
	if ok and typeof(topbar) == "Rect" then
		return math.max(0, topbar.Max.Y - screenTop)
	end

	local inset = GuiService:GetGuiInset()
	return math.max(0, inset.Y - screenTop)
end

local function findTouchControl(name: string): GuiObject?
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	local touchGui = if playerGui ~= nil then playerGui:FindFirstChild("TouchGui") else nil
	local frame = if touchGui ~= nil then touchGui:FindFirstChild("TouchControlFrame") else nil
	local control = if frame ~= nil then frame:FindFirstChild(name) else nil
	if control ~= nil and control:IsA("GuiObject") and control.AbsoluteSize.X > 0 then
		return control
	end
	return nil
end

-- 터치 조작이 없으면 화면 전체를 쓴다. 있으면 코너 조작의 이동·터치 범위만큼 좌우를 비운다.
local function controlLimits(screen: ScreenGui): (number, number)
	local width = screen.AbsoluteSize.X
	local height = screen.AbsoluteSize.Y
	local left = SAFE_EDGE
	local right = width - SAFE_EDGE
	if not UserInputService.TouchEnabled then
		return left, right
	end

	local reserve = math.clamp(math.min(width, height) * 0.36, 124, 172)
	left = reserve
	right = width - reserve

	local jump = findTouchControl("JumpButton")
	if jump ~= nil then
		local jumpLeft = jump.AbsolutePosition.X - screen.AbsolutePosition.X
		right = math.min(right, jumpLeft - CONTROL_GAP)
	end

	local stick = findTouchControl("DynamicThumbstickFrame") or findTouchControl("ThumbstickFrame")
	if stick ~= nil and stick.AbsoluteSize.X <= width * 0.34 then
		local stickRight = stick.AbsolutePosition.X - screen.AbsolutePosition.X + stick.AbsoluteSize.X
		local travel = math.max(CONTROL_GAP, stick.AbsoluteSize.X * 0.5)
		left = math.max(left, stickRight + travel)
	end

	if right - left < 180 then
		local mid = width / 2
		left = mid - 90
		right = mid + 90
	end
	return left, right
end

local function bottomClearance(height: number, compact: boolean): number
	if compact then
		return SAFE_EDGE
	end
	if not UserInputService.TouchEnabled then
		return 18
	end
	if height < 520 then
		return SAFE_EDGE
	end
	return 64
end

-- 조이스틱 프레임이 화면의 대부분이면 아래쪽 조작 영역만 비웁니다.
local function movementZoneTop(screen: ScreenGui): number?
	if not UserInputService.TouchEnabled then
		return nil
	end
	local width = screen.AbsoluteSize.X
	local height = screen.AbsoluteSize.Y
	local reserve = math.clamp(math.min(width, height) * 0.36, 124, 172)
	local zoneTop = height - reserve
	local stick = findTouchControl("DynamicThumbstickFrame") or findTouchControl("ThumbstickFrame")
	if stick ~= nil and stick.AbsoluteSize.Y > 0 and stick.AbsoluteSize.Y <= height * 0.45 then
		zoneTop = stick.AbsolutePosition.Y - screen.AbsolutePosition.Y
	end
	return zoneTop
end

placeDetail = function()
	local screen = screenGui
	local detail = detailFrame
	if screen == nil or detail == nil or not detail.Visible then
		return
	end

	local toggle = screen:FindFirstChild("ToggleButton", true)
	if toggle == nil or not toggle:IsA("GuiObject") then
		return
	end

	local origin = screen.AbsolutePosition
	local size = screen.AbsoluteSize
	local width = math.min(math.clamp(size.X * 0.46, 260, 360), math.max(160, size.X - 16))
	local side = 16
	local inner = math.max(40, width - (side * 2))
	local chargeBottom = 164
	local footerHeight = 28
	local titleHeight = 18
	local bodyText = usageBodyText()
	local textSize = 13
	local function measuredBody(sizePx: number): number
		if bodyText == "" then
			return 0
		end
		local bounds = TextService:GetTextSize(bodyText, sizePx, Enum.Font.Gotham, Vector2.new(math.max(1, inner - 8), 2000))
		return math.ceil(bounds.Y) + 6
	end
	local bodyHeight = measuredBody(textSize)
	local gap = 8
	local height = chargeBottom + gap + titleHeight + 4 + bodyHeight + gap + footerHeight
	local maxHeight = math.max(220, size.Y - 16)
	if height > maxHeight then
		textSize = 12
		bodyHeight = measuredBody(textSize)
		height = chargeBottom + gap + titleHeight + 4 + bodyHeight + gap + footerHeight
	end
	if height > maxHeight then
		height = maxHeight
		bodyHeight = math.max(textSize + 4, height - chargeBottom - gap - titleHeight - 4 - gap - footerHeight)
	end
	detail.Size = UDim2.fromOffset(width, height)
	detail.AnchorPoint = Vector2.zero

	local usageTop = chargeBottom + gap
	local usageTitle = detail:FindFirstChild("UsageTitle")
	if usageTitle ~= nil and usageTitle:IsA("TextLabel") then
		usageTitle.Position = UDim2.fromOffset(side, usageTop)
		usageTitle.Size = UDim2.fromOffset(inner, titleHeight)
		usageTitle.TextWrapped = false
		usageTitle.TextTruncate = Enum.TextTruncate.None
		usageTitle.TextYAlignment = Enum.TextYAlignment.Center
	end
	local usageBody = detail:FindFirstChild("UsageBody")
	if usageBody ~= nil and usageBody:IsA("TextLabel") then
		usageBody.Text = bodyText
		usageBody.TextSize = textSize
		usageBody.TextWrapped = true
		usageBody.TextTruncate = Enum.TextTruncate.None
		usageBody.TextYAlignment = Enum.TextYAlignment.Top
		usageBody.Position = UDim2.fromOffset(side, usageTop + titleHeight + 4)
		usageBody.Size = UDim2.fromOffset(inner, math.max(textSize, bodyHeight))
	end

	local chip = toggle.AbsolutePosition
	local chipSize = toggle.AbsoluteSize
	local x = chip.X + chipSize.X - width
	local y = chip.Y + chipSize.Y + 8
	x = math.clamp(x, origin.X + 8, origin.X + size.X - width - 8)
	y = math.clamp(y, origin.Y + 8, origin.Y + size.Y - height - 8)
	detail.Position = UDim2.fromOffset(x - origin.X, y - origin.Y)
end

local function setDetailOpen(open: boolean)
	if detailOpen == open then
		return
	end

	detailOpen = open
	local detail = detailFrame
	local block = blocker
	if detail ~= nil then
		detail.Visible = open
	end
	if block ~= nil then
		block.Visible = open
	end
	if arrow ~= nil then
		arrow.Rotation = if open then 180 else 0
	end

	for _, listener in table.clone(orbDetailListeners) do
		listener(detailOpen)
	end

	if open then
		ContextActionService:BindActionAtPriority(DETAIL_ACTION, function(_name, state)
			if UserInputService:GetFocusedTextBox() ~= nil then
				return Enum.ContextActionResult.Pass
			end
			if state == Enum.UserInputState.Begin then
				setDetailOpen(false)
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.Escape, Enum.KeyCode.ButtonB)
		placeDetail()
	else
		ContextActionService:UnbindAction(DETAIL_ACTION)
	end
end

local function refreshOrb()
	local amountLabel = orbAmount
	local data = PlayerDataController.get()
	if amountLabel == nil then
		return
	end
	if data == nil then
		amountLabel.Text = "..."
		if detailOpen then
			setDetailValue(freeValue, ORB_DETAIL.Loading)
			setDetailValue(paidValue, ORB_DETAIL.Loading)
			setDetailValue(chargeValue, ORB_DETAIL.Loading)
		end
		return
	end

	local now = Orb.getNowUnix()
	local pending = Orb.getPendingAmount(data, now)
	local free = Orb.getFree(data) + pending
	local paid = Orb.getPaid(data)
	local liveTotal = free + paid
	if orbOverride ~= nil and orbBaseline ~= nil and liveTotal ~= orbBaseline then
		orbOverride = nil
		orbBaseline = nil
	end
	amountLabel.Text = formatHud(if orbOverride ~= nil then orbOverride else liveTotal)
	if not detailOpen then
		return
	end

	if freeValue ~= nil then
		freeValue.AutoLocalize = false
		freeValue.Text = `{formatExact(free)} / {formatExact(Orb.getCap())}`
	end
	if paidValue ~= nil then
		paidValue.AutoLocalize = false
		paidValue.Text = formatExact(paid)
	end
	applyChargeText(data, pending)
end

local function designSpanX(gui: GuiObject): number
	local width = math.max(gui.Size.X.Offset, 1)
	local button = gui:FindFirstChildWhichIsA("GuiButton")
	if button == nil then
		return width
	end
	local origin = gui.Size.X.Offset * button.Position.X.Scale + button.Position.X.Offset
	local left = origin - BADGE_HANG
	local right = origin + button.Size.X.Offset + BADGE_HANG
	return math.max(width, right, width - left)
end

local function buttonCenterFromTop(frame: GuiObject): number
	local button = frame:FindFirstChildWhichIsA("GuiButton")
	if button == nil then
		return frame.Size.Y.Offset * 0.5
	end
	local top = frame.Size.Y.Offset * button.Position.Y.Scale + button.Position.Y.Offset
	return top + button.Size.Y.Offset * 0.5
end

local function buttonBottomFromTop(frame: GuiObject): number
	local button = frame:FindFirstChildWhichIsA("GuiButton")
	if button == nil then
		return frame.Size.Y.Offset
	end
	local top = frame.Size.Y.Offset * button.Position.Y.Scale + button.Position.Y.Offset
	return top + button.Size.Y.Offset
end

-- 카드가 숨겨진 로비 하단에서는 게이지의 보이는 하단을 반환합니다.
local function gaugeBottomFromTop(deck: GuiObject): number?
	local slot = deck:FindFirstChild("UnitSlotContainer")
	if slot ~= nil and slot:IsA("GuiObject") and slot.Visible then
		return nil
	end
	local gauge = deck:FindFirstChild("ExpGaugeContainer")
	if gauge == nil or not gauge:IsA("GuiObject") then
		return nil
	end
	local gaugeH = math.max(gauge.Size.Y.Offset, 1)
	local gaugeTop = deck.Size.Y.Offset * gauge.Position.Y.Scale + gauge.Position.Y.Offset - gauge.AnchorPoint.Y * gaugeH
	local bottom = gaugeTop
	local found = false
	for _, child in gauge:GetChildren() do
		if child:IsA("GuiObject") and child.Visible and child.BackgroundTransparency < 1 then
			local childH = math.max(child.Size.Y.Offset, 0)
			local childTop = gaugeH * child.Position.Y.Scale + child.Position.Y.Offset - child.AnchorPoint.Y * childH
			bottom = math.max(bottom, gaugeTop + childTop + childH)
			found = true
		end
	end
	if not found then
		return gaugeTop + gaugeH
	end
	return bottom
end

local function cardCenterFromTop(deck: GuiObject): number
	local slot = deck:FindFirstChild("UnitSlotContainer")
	local gauge = deck:FindFirstChild("ExpGaugeContainer")
	if (slot == nil or not slot:IsA("GuiObject") or not slot.Visible) and gauge ~= nil and gauge:IsA("GuiObject") then
		local anchorLine = deck.Size.Y.Offset * gauge.Position.Y.Scale + gauge.Position.Y.Offset
		local gaugeH = math.max(gauge.Size.Y.Offset, 1)
		return anchorLine + (0.5 - gauge.AnchorPoint.Y) * gaugeH
	end
	if slot == nil or not slot:IsA("GuiObject") then
		return deck.Size.Y.Offset * 0.5
	end
	local top = deck.Size.Y.Offset * slot.Position.Y.Scale + slot.Position.Y.Offset
	local hostH = math.max(slot.Size.Y.Offset, 1)
	local cardH = hostH
	for _, child in slot:GetChildren() do
		if child:IsA("GuiObject") and child.Size.Y.Offset > 0 then
			cardH = child.Size.Y.Offset
			break
		end
	end
	local innerTop = top + math.max(0, hostH - cardH) * 0.5
	return innerTop + cardH * 0.5
end

local function applyLayout(screen: ScreenGui)
	local width = screen.AbsoluteSize.X
	local height = screen.AbsoluteSize.Y
	if width < 50 or height < 50 then
		return
	end

	local top = screen:FindFirstChild("TopBar")
	local menu = screen:FindFirstChild("LeftMenuFrame")
	local deck = screen:FindFirstChild("MainDeckUI")
	local shift = screen:FindFirstChild("Shift")
	local aura = screen:FindFirstChild("Aura")
	if top == nil or not top:IsA("Frame") or menu == nil or not menu:IsA("Frame") then
		return
	end
	if deck == nil or not deck:IsA("Frame") or shift == nil or not shift:IsA("Frame") or aura == nil or not aura:IsA("Frame") then
		return
	end

	restoreList(top)

	-- 기준 화면 1400x780 에서 배율 1. 가로·세로는 같은 배율만 쓴다.
	local edge = 16
	local deckW = math.max(deck.Size.X.Offset, 1)
	local deckH = math.max(deck.Size.Y.Offset, 1)
	local menuW = math.max(menu.Size.X.Offset, 1)
	local menuH = math.max(menu.Size.Y.Offset, 1)
	local shiftW = designSpanX(shift)
	local auraW = designSpanX(aura)
	local topW = math.max(top.Size.X.Offset, 1)
	local topH = math.max(top.Size.Y.Offset, 1)
	-- 빠르게 걷기, 간격, 덱, 간격, 오오라. 간격도 같은 배율로 줄어듭니다.
	local groupW = shiftW + BOTTOM_GAP + deckW + BOTTOM_GAP + auraW

	local function fits(scale: number): boolean
		local visualW = groupW * scale
		if edge * 2 + visualW > width then
			return false
		end
		if edge + menuH * scale + 8 + deckH * scale + 18 > height then
			return false
		end
		if edge * 2 + topW * scale > width then
			return false
		end
		return true
	end

	local scale = SafeHudPlacement.fitScale(width, height, fits)

	local leftLimit, rightLimit = controlLimits(screen)
	local centerW = math.max(180, rightLimit - leftLimit)
	local naturalW = groupW * scale
	local bottomScale = scale
	local compact = UserInputService.TouchEnabled and naturalW > centerW
	if compact then
		bottomScale = centerW / groupW
	end
	local clearance = bottomClearance(height, compact)
	local belowMenu = topbarOverflow(screen)

	local topScale = scale * TOP_BAR_FACTOR
	setGroupScale(top, topScale)
	setGroupScale(deck, bottomScale)
	setGroupScale(shift, bottomScale)
	setGroupScale(aura, bottomScale)

	-- ScreenGui 좌표는 이미 기기 안전 영역이다. 우상단은 그 모서리에서 12px.
	local topY = SAFE_EDGE
	top.AnchorPoint = Vector2.new(1, 0)
	top.Position = SafeHudPlacement.topRight()

	local visualW = groupW * bottomScale
	local half = visualW / 2
	local centerX = width / 2
	if centerX - half < leftLimit then
		centerX = leftLimit + half
	end
	if centerX + half > rightLimit then
		centerX = rightLimit - half
	end
	local deckVisualW = deckW * bottomScale
	local gap = BOTTOM_GAP * bottomScale
	local deckBottom = height - clearance
	local cardCenter = deckBottom - deckH * bottomScale + cardCenterFromTop(deck) * bottomScale
	local function sideBottom(frame: Frame): number
		local centerFromTop = buttonCenterFromTop(frame) * bottomScale
		local frameH = frame.Size.Y.Offset * bottomScale
		return cardCenter - centerFromTop + frameH
	end
	local shiftBottom = sideBottom(shift)
	local auraBottom = sideBottom(aura)
	local gaugeBottomInDeck = gaugeBottomFromTop(deck)
	if gaugeBottomInDeck ~= nil then
		local gaugeBottom = deckBottom - deckH * bottomScale + gaugeBottomInDeck * bottomScale
		local shiftButtonBottom = shiftBottom - shift.Size.Y.Offset * bottomScale + buttonBottomFromTop(shift) * bottomScale
		deckBottom += shiftButtonBottom - gaugeBottom
	end
	local lowest = math.max(deckBottom, shiftBottom, auraBottom)
	local lift = lowest - (height - clearance)
	if lift > 0 then
		deckBottom -= lift
		shiftBottom -= lift
		auraBottom -= lift
	end
	deck.AnchorPoint = Vector2.new(0.5, 1)
	deck.Position = UDim2.fromOffset(centerX, deckBottom)
	shift.AnchorPoint = Vector2.new(1, 1)
	shift.Position = UDim2.fromOffset(centerX - deckVisualW / 2 - gap, shiftBottom)
	aura.AnchorPoint = Vector2.new(0, 1)
	aura.Position = UDim2.fromOffset(centerX + deckVisualW / 2 + gap, auraBottom)

	local deckTop = deckBottom - deckH * bottomScale
	local menuRight = edge + menuW * scale
	local topLeft = width - SAFE_EDGE - topW * topScale
	local bandTop = belowMenu + 8
	if menuRight > topLeft - 8 then
		bandTop = math.max(bandTop, topY + topH * topScale + 8)
	end
	local bandBottom = math.max(bandTop, deckTop - 8)
	local visualMenuH = menuH * scale
	local centered = bandTop + math.max(0, bandBottom - bandTop - visualMenuH) * 0.5
	-- compact 는 터치 조작 사이보다 하단 HUD 가 넓은 화면이다.
	-- 스마트폰 메뉴는 가운데로 나누지 않고, Roblox 상단 메뉴 아래 8px에 상단을 맞춘다.
	local menuScale = scale
	local menuY = centered
	if compact then
		menuScale = scale * PHONE_MENU_FACTOR
		menuY = belowMenu + MENU_TOP_GAP
		local visualMenuRight = edge + menuW * menuScale
		if visualMenuRight > topLeft - MENU_TOP_GAP then
			menuY = topY + topH * topScale + MENU_TOP_GAP
		end
	end
	-- 터치 이동 영역과 겹치면 메뉴를 먼저 위로 올리고, 같은 HudScale 만 줄입니다.
	local zoneTop = movementZoneTop(screen)
	if zoneTop ~= nil then
		local limit = zoneTop - CONTROL_GAP
		local minY = belowMenu + MENU_TOP_GAP
		local visualH = menuH * menuScale
		if menuY + visualH > limit then
			local raised = limit - visualH
			if raised >= minY then
				menuY = raised
			else
				menuY = minY
				local available = limit - menuY
				if available > 0 then
					menuScale = math.min(menuScale, available / menuH)
				end
			end
		end
	end
	setGroupScale(menu, menuScale)
	menu.AnchorPoint = Vector2.zero
	menu.Position = UDim2.fromOffset(edge, menuY)
	task.defer(placeDetail)
end

local function requestLayout()
	local screen = screenGui
	if screen == nil or layoutQueued then
		return
	end
	layoutQueued = true
	task.defer(function()
		layoutQueued = false
		if screen.Parent ~= nil then
			applyLayout(screen)
		end
	end)
end

function LobbyHudController.relayout()
	requestLayout()
end

local function applyIcon(image: Instance, itemId: number, contextName: string, tint: Color3?)
	if not image:IsA("ImageLabel") and not image:IsA("ImageButton") then
		return
	end

	local applied = ItemIconUtil.apply(image, itemId)
	if not applied then
		warn(`[LobbyHudController] {contextName} 아이콘({itemId}) 적용에 실패했습니다.`)
	end
	image.ImageTransparency = if applied then 0 else 1
	if tint ~= nil and applied then
		image.ImageColor3 = tint
	end
end

local function ensureNoticeButton(settings: ImageButton): ImageButton
	local parent = settings.Parent
	local existing = if parent ~= nil then parent:FindFirstChild("NoticeButton") else nil
	if existing ~= nil and existing:IsA("ImageButton") then
		return existing
	end

	local button = settings:Clone()
	button.Name = "NoticeButton"
	button.LayoutOrder = settings.LayoutOrder
	settings.LayoutOrder += 1
	button.AutoButtonColor = true
	button.Parent = parent
	if parent ~= nil and parent:IsA("GuiObject") then
		local gap = 8
		parent.Size = UDim2.fromOffset(parent.Size.X.Offset + button.Size.X.Offset + gap, parent.Size.Y.Offset)
	end
	return button
end

local function openShop(focus: "Gold" | "Orb")
	setDetailOpen(false)
	GuiController.showShop(focus)
end

local function bindHud(screen: ScreenGui)
	screenGui = screen
	local toggle = screen:WaitForChild("TopBar", 5)
	toggle = if toggle ~= nil then toggle:WaitForChild("OrbChip", 5) else nil
	toggle = if toggle ~= nil then toggle:WaitForChild("ToggleButton", 5) else nil
	local detail = screen:WaitForChild("OrbDetail", 5)
	local block = screen:WaitForChild("OrbBlocker", 5)
	local orbChip = screen:FindFirstChild("OrbChip", true)
	local gold = screen:FindFirstChild("GoldInfoFrame", true)
	local settings = screen:FindFirstChild("SettingsButton", true)
	if toggle == nil or not toggle:IsA("ImageButton") or detail == nil or not detail:IsA("Frame") then
		warn(`[LobbyHudController] 구슬 상세 UI 를 찾지 못했습니다. ToggleButton={toggle ~= nil}, OrbDetail={detail ~= nil}`)
		return
	end
	if block == nil or not block:IsA("GuiButton") or orbChip == nil or gold == nil or settings == nil or not settings:IsA("ImageButton") then
		warn("[LobbyHudController] 상단 재화 UI 를 찾지 못했습니다.")
		return
	end

	detail.AutoLocalize = false
	detailFrame = detail
	blocker = block
	local function ensureUsageLabel(name: string, size: number, color: Color3, bold: boolean): TextLabel
		local existing = detail:FindFirstChild(name)
		if existing ~= nil and existing:IsA("TextLabel") then
			return existing
		end
		local label = Instance.new("TextLabel")
		label.Name = name
		label.BackgroundTransparency = 1
		label.BorderSizePixel = 0
		label.Font = if bold then Enum.Font.GothamBold else Enum.Font.Gotham
		label.TextSize = size
		label.TextColor3 = color
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Top
		label.TextWrapped = true
		label.TextTruncate = Enum.TextTruncate.None
		label.Text = ""
		label.AutoLocalize = false
		label.Active = false
		label.ZIndex = 2
		label.Parent = detail
		return label
	end
	ensureUsageLabel("UsageTitle", 14, Color3.fromRGB(245, 247, 251), true)
	ensureUsageLabel("UsageBody", 13, Color3.fromRGB(196, 186, 220), false)
	rememberStatic(detail, "Title", ORB_DETAIL.Title)
	rememberStatic(detail, "FreeLabel", ORB_DETAIL.FreeLabel)
	rememberStatic(detail, "PaidLabel", ORB_DETAIL.OwnedLabel)
	rememberStatic(detail, "PaidHint", ORB_DETAIL.OwnedHint)
	rememberStatic(detail, "ChargeLabel", ORB_DETAIL.ChargeLabel)
	rememberStatic(detail, "UsageTitle", ORB_DETAIL.UsageTitle)
	rememberStatic(detail, "Footer", ORB_DETAIL.Footer)
	local arrowImage = toggle:FindFirstChild("Arrow")
	arrow = if arrowImage ~= nil and arrowImage:IsA("ImageLabel") then arrowImage else nil
	local amount = toggle:FindFirstChild("AmountLabel")
	orbAmount = if amount ~= nil and amount:IsA("TextLabel") then amount else nil
	local free = detail:FindFirstChild("FreeValue")
	local paid = detail:FindFirstChild("PaidValue")
	local charge = detail:FindFirstChild("ChargeValue")
	freeValue = if free ~= nil and free:IsA("TextLabel") then free else nil
	paidValue = if paid ~= nil and paid:IsA("TextLabel") then paid else nil
	chargeValue = if charge ~= nil and charge:IsA("TextLabel") then charge else nil
	if freeValue ~= nil then
		freeValue.AutoLocalize = false
	end
	if paidValue ~= nil then
		paidValue.AutoLocalize = false
	end
	if chargeValue ~= nil then
		chargeValue.AutoLocalize = false
	end

	local orbIconSource = toggle:FindFirstChild("Icon")
	orbIcon = if orbIconSource ~= nil and orbIconSource:IsA("ImageLabel") then orbIconSource else nil
	if orbIcon ~= nil then
		applyIcon(orbIcon, ITEM_ID_ORB, "Orb")
	end
	if arrow ~= nil then
		applyIcon(arrow, UIIconIds.ArrowDown, "OrbArrow")
	end
	local orbPlus = orbChip:FindFirstChild("PlusButton")
	if orbPlus ~= nil then
		applyIcon(orbPlus, UIIconIds.Plus, "OrbPlus", DARK_ICON)
	end
	local goldPlus = gold:FindFirstChild("PlusButton", true)
	if goldPlus ~= nil then
		applyIcon(goldPlus, UIIconIds.Plus, "GoldPlus", DARK_ICON)
	end
	local settingsIcon = settings:FindFirstChild("Icon")
	if settingsIcon ~= nil then
		applyIcon(settingsIcon, UIIconIds.Settings, "Settings")
	end
	local notice = ensureNoticeButton(settings)
	local noticeIcon = notice:FindFirstChild("Icon")
	if noticeIcon ~= nil then
		applyIcon(noticeIcon, UIIconIds.Notice, "Notice")
	end
	local closeButton = detail:FindFirstChild("CloseButton")
	if closeButton ~= nil then
		if closeButton:IsA("GuiObject") then
			closeButton.Size = UDim2.fromOffset(44, 44)
		end
		applyIcon(closeButton, UIIconIds.Close, "OrbClose")
	end

	detail.Visible = false
	block.Visible = false
	SettingsUIController.setCornerButtonVisible(false)

	toggle.Activated:Connect(function()
		setDetailOpen(not detailOpen)
		refreshOrb()
	end)
	block.Activated:Connect(function()
		setDetailOpen(false)
	end)
	if closeButton ~= nil and closeButton:IsA("GuiButton") then
		closeButton.Activated:Connect(function()
			setDetailOpen(false)
		end)
	end
	if orbPlus ~= nil and orbPlus:IsA("GuiButton") then
		orbPlus.Activated:Connect(function()
			openShop("Orb")
		end)
	end
	if goldPlus ~= nil and goldPlus:IsA("GuiButton") then
		goldPlus.Activated:Connect(function()
			openShop("Gold")
		end)
	end
	settings.Activated:Connect(function()
		setDetailOpen(false)
		NotificationUIController.close()
		SettingsUIController.toggle()
	end)
	notice.Activated:Connect(function()
		setDetailOpen(false)
		SettingsUIController.close()
		NotificationUIController.openManual()
	end)

	GuiController.onChanged(function(current)
		if current ~= "MainDeck" then
			setDetailOpen(false)
		end
	end)

	applyLayout(screen)
	screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(requestLayout)
	task.delay(1, function()
		if screen.Parent ~= nil then
			requestLayout()
		end
	end)
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	if playerGui ~= nil then
		playerGui.ChildAdded:Connect(function(child)
			if child.Name == "TouchGui" then
				requestLayout()
			end
		end)
	end
	pcall(function()
		UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(requestLayout)
	end)
	applyStaticDetail()
	refreshOrb()
	local owner = Players.LocalPlayer
	if owner ~= nil then
		owner:GetPropertyChangedSignal("LocaleId"):Connect(function()
			Localization.invalidate(owner)
			applyStaticDetail()
		end)
	end
	task.spawn(function()
		Localization.preloadAsync()
		if screen.Parent == nil then
			return
		end
		applyStaticDetail()
		refreshOrb()
	end)
	PlayerDataController.onChanged(function()
		refreshOrb()
	end)
	task.spawn(function()
		while screen.Parent ~= nil do
			task.wait(1)
			refreshOrb()
		end
	end)
end

function LobbyHudController.closeOrbDetail()
	setDetailOpen(false)
end

function LobbyHudController.isOrbDetailOpen(): boolean
	return detailOpen
end

function LobbyHudController.onOrbDetailChanged(listener: (boolean) -> ()): () -> ()
	table.insert(orbDetailListeners, listener)
	return function()
		local index = table.find(orbDetailListeners, listener)
		if index ~= nil then
			table.remove(orbDetailListeners, index)
		end
	end
end

function LobbyHudController.getOrbIcon(): GuiObject?
	return orbIcon
end

function LobbyHudController.getDisplayedOrb(): number?
	local data = PlayerDataController.get()
	if data == nil then
		return nil
	end
	local pending = Orb.getPendingAmount(data, Orb.getNowUnix())
	return Orb.getFree(data) + pending + Orb.getPaid(data)
end

-- 연출이 보여주는 임시 구슬 합계입니다. 서버 표시값과 baseline 이 달라지면 서버 값을 씁니다.
function LobbyHudController.setOrbPresentation(amount: number?, baseline: number?)
	orbOverride = if amount ~= nil then math.floor(amount) else nil
	orbBaseline = if baseline ~= nil then math.floor(baseline) else nil
	refreshOrb()
end

function LobbyHudController.init()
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
			warn(`[LobbyHudController] {SCREEN_GUI_NAME} 을 찾지 못했습니다.`)
			return
		end

		bindHud(screen)
		local playerGui = screen.Parent
		if playerGui ~= nil then
			playerGui:SetAttribute("LobbyHudReady", true)
		end
		local session = Controllers:FindFirstChild("LoadingSessionController")
		if session ~= nil and session:IsA("ModuleScript") then
			require(session).markLobbyHudReady()
		end
	end)
end

return LobbyHudController
