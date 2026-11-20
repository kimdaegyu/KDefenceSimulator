--!strict
--[[
	SeasonPassUIController (Client)
	역할: StarterGui SeasonPassGui 를 시즌 패스 데이터·PlayerData 와 동기화합니다.
	      진행 중인 패스(PassMainDataSheet 기간)의 무료/프리미엄 트랙을 단계별로 세로 정렬하고 가로로 스크롤합니다.
	      마지막 단계 뒤에는 반복 보상 열(StepId 999)을 두고 달성·수령 횟수와 다음 반복 진행도를 보여 줍니다.
	      수령 가능 여부는 표시용으로만 계산하며, 실제 지급 판정은 서버 PassService 가 합니다.
	      지급 결과 창은 PassRewardPopupController 가 저장된 지급 기록으로 띄웁니다.
	      보상 트랙에는 UIScale 을 쓰지 않습니다. 배율이 1보다 크면 엔진이 스크롤 거리를 줄여 큰 화면에서 끝이 막힙니다.
	      칸 크기를 픽셀로 맞추고, 드래그는 화면 픽셀과 1:1 로 옮깁니다. PC 마우스는 슬롯 버튼에 잡히므로 직접 처리합니다.
	      트랙을 끌어 스크롤한 입력(이동 거리·직전 스크롤)은 받기로 처리하지 않습니다.
	      프리미엄 구매는 PassMainDataSheet.PremiumProductID 가 있을 때만 구매창을 열고, 권한은 서버 영수증 처리로만 켜집니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local Enums = require(Shared:WaitForChild("Enums"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PassData = require(Data:WaitForChild("PassData"))
local PassMainData = require(Data:WaitForChild("PassMainData"))
local RewardData = require(Data:WaitForChild("RewardData"))
local ItemData = require(Data:WaitForChild("ItemData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UIImageUtil = require(Util:WaitForChild("UIImageUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local Layout = require(Controllers:WaitForChild("SeasonPassLayout"))

type PlayerData = PlayerDataSchema.PlayerData
type PassStep = PassData.PassStep
type SlotState = PassProgress.SlotState

type SlotRefs = {
	Frame: Frame,
	Stroke: UIStroke,
	RewardHost: Frame,
	RewardId: number,
	RewardIcon: ImageLabel?,
	ClaimedOverlay: Frame,
	NameLabel: TextLabel,
	InfoLabel: TextLabel,
	Action: TextButton,
	HitArea: TextButton,
	ActionStroke: UIStroke,
	ActionIcon: ImageLabel,
	ActionLabel: TextLabel,
}

type ColumnRefs = {
	Frame: Frame,
	LineLeft: Frame,
	LineRight: Frame,
	Node: Frame,
	NodeStroke: UIStroke,
	StepLabel: TextLabel,
	RepeatInfoLabel: TextLabel,
	Free: SlotRefs,
	Paid: SlotRefs,
	Step: PassStep,
	IsRepeat: boolean,
}

type ScreenRefs = {
	Gui: ScreenGui,
	DimGui: ScreenGui,
	SafeRoot: Frame,
	Panel: Frame,
	PanelScale: UIScale,
	TitleLabel: TextLabel,
	SubtitleLabel: TextLabel,
	LevelCaption: TextLabel,
	LevelValue: TextLabel,
	XpBox: Frame,
	XpLabel: TextLabel,
	PercentLabel: TextLabel,
	XpFill: Frame,
	CloseButton: TextButton,
	FreeTrackLabel: TextLabel,
	PaidTrackLabel: TextLabel,
	PaidStatusIcon: ImageLabel,
	PaidStatusLabel: TextLabel,
	LeftArrow: TextButton,
	RightArrow: TextButton,
	ScrollThumb: Frame,
	Track: ScrollingFrame,
	EmptyLabel: TextLabel,
	PremiumButton: TextButton,
	PremiumLabel: TextLabel,
	HintLabel: TextLabel,
	ClaimAllButton: TextButton,
	ClaimAllLabel: TextLabel,
	ClaimAllSubLabel: TextLabel,
	ColumnTemplate: Frame,
	RewardTemplate: Frame,
}

local Keys = LocalizationKeys.UI.Pass
local COLOR = ColorConstants.Hud

local SCREEN_GUI_NAME = "SeasonPassGui"
local DIM_GUI_NAME = "SeasonPassDimGui"
local REMOTE_FOLDER_NAME = "PassRemotes"
local CLAIM_REMOTE_NAME = "RequestPassClaim"
local UI_FOLDER_NAME = "ui"
local REWARD_TEMPLATE_NAME = "RewardTemplate"
local REPEAT_COLUMN_ORDER = 100000
local CLAIMED_CHECK_ITEM_ID = 10013
local HINT_OVERRIDE_SECONDS = 3
local PERIOD_REFRESH_SECONDS = 30

local MINT = COLOR.Cost
local INK = Color3.fromRGB(22, 34, 44)
local MINT_DARK = Color3.fromRGB(24, 80, 74)
local DARK = Color3.fromRGB(18, 14, 28)
local GOLD = Color3.fromRGB(255, 196, 84)
local TRACK_STROKE = COLOR.TrayStroke
local CARD = COLOR.Card
local TEXT = COLOR.Text
local TEXT_MUTED = COLOR.TextMuted

local SeasonPassUIController = {}

local isInitialized = false
local refs: ScreenRefs? = nil
local claimRemote: RemoteFunction? = nil
local columns: { ColumnRefs } = {}
local builtPassId: number? = nil
local needsInitialScroll = false
local requestInFlight = false
local hintOverride: string? = nil
local hintOverrideToken = 0
local renderQueued = false
local renderRunning = false
local lastTrackScrollAt = 0
local pointerStart: Vector2? = nil
local pointerTravel = 0
local pendingPremiumProductId: number? = nil
-- 트랙 칸에 마지막으로 적용한 픽셀 배율. 스크롤 위치는 이 배율의 픽셀입니다.
local trackPixelScale = 0

local TAP_AFTER_SCROLL_SECONDS = 0.3
-- 누른 뒤 이만큼(화면 픽셀) 이상 움직였으면 스크롤 드래그로 보고 받기·구매로 처리하지 않습니다.
local DRAG_CANCEL_PIXELS = 12
local SECONDS_PER_DAY = 86400
local SECONDS_PER_HOUR = 3600

local function text(key: string, args: { [string]: any }?): string
	return Localization.getTextAsync(key, Players.LocalPlayer, args)
end

local setText = Layout.fitText

local function child(parent: Instance, name: string, className: string): any
	local found = parent:WaitForChild(name, 10)
	assert(found ~= nil and found:IsA(className), `[SeasonPassUIController] {parent:GetFullName()}.{name} ({className}) 를 찾지 못했습니다.`)
	return found
end

local function findStroke(instance: Instance): UIStroke
	return child(instance, "UIStroke", "UIStroke")
end

local scheduleRender: () -> ()

-- ------------------------------------------------------------------ refs

local function buildRefs(playerGui: PlayerGui): ScreenRefs?
	local gui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	if gui == nil or not gui:IsA("ScreenGui") then
		warn(`[SeasonPassUIController] {SCREEN_GUI_NAME} ScreenGui 를 찾지 못했습니다.`)
		return nil
	end
	local uiFolder = Shared:WaitForChild(UI_FOLDER_NAME, 30)
	local rewardTemplate = if uiFolder ~= nil then uiFolder:WaitForChild(REWARD_TEMPLATE_NAME, 30) else nil
	if rewardTemplate == nil or not rewardTemplate:IsA("Frame") then
		warn(`[SeasonPassUIController] Shared.{UI_FOLDER_NAME}.{REWARD_TEMPLATE_NAME} 을 찾지 못했습니다.`)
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
	dim.BackgroundColor3 = COLOR.KickoffOverlay
	dim.BackgroundTransparency = 0.35
	dim.BorderSizePixel = 0
	dim.Active = true
	dim.Parent = dimGui
	dimGui.Parent = playerGui

	local safeRoot = child(gui, "SafeRoot", "Frame")
	local panel = child(safeRoot, "Panel", "Frame")
	local header = child(panel, "Header", "Frame")
	local levelBox = child(header, "LevelBox", "Frame")
	local xpBox = child(header, "XpBox", "Frame")
	local body = child(panel, "Body", "Frame")
	local freeTrack = child(body, "FreeTrackLabel", "Frame")
	local paidTrack = child(body, "PaidTrackLabel", "Frame")
	local statusPill = child(paidTrack, "StatusPill", "Frame")
	local scrollRow = child(body, "ScrollRow", "Frame")
	local footer = child(panel, "Footer", "Frame")
	local premiumButton = child(footer, "PremiumButton", "TextButton")
	local claimAllButton = child(footer, "ClaimAllButton", "TextButton")
	local templates = child(gui, "Templates", "Folder")
	local track = child(body, "Track", "ScrollingFrame")
	-- UIScale 아래의 ScrollingFrame 은 화면이 커질수록 스크롤 끝이 짧아집니다.
	-- 트랙은 배율 없는 SafeRoot 에 두고, 칸 크기만 픽셀로 키웁니다.
	track.Parent = safeRoot
	track.AnchorPoint = Vector2.zero
	track.ZIndex = 8
	local existingScale = track:FindFirstChild("TrackScale")
	if existingScale ~= nil then
		existingScale:Destroy()
	end

	return {
		Gui = gui,
		DimGui = dimGui,
		SafeRoot = safeRoot,
		Panel = panel,
		PanelScale = child(panel, "PanelScale", "UIScale"),
		TitleLabel = child(header, "TitleLabel", "TextLabel"),
		SubtitleLabel = child(header, "SubtitleLabel", "TextLabel"),
		LevelCaption = child(levelBox, "LevelCaption", "TextLabel"),
		LevelValue = child(child(levelBox, "LevelBadge", "Frame"), "LevelValue", "TextLabel"),
		XpBox = xpBox,
		XpLabel = child(xpBox, "XpLabel", "TextLabel"),
		PercentLabel = child(xpBox, "PercentLabel", "TextLabel"),
		XpFill = child(child(xpBox, "XpBar", "Frame"), "XpFill", "Frame"),
		CloseButton = child(header, "CloseButton", "TextButton"),
		FreeTrackLabel = child(freeTrack, "Label", "TextLabel"),
		PaidTrackLabel = child(paidTrack, "Label", "TextLabel"),
		PaidStatusIcon = child(statusPill, "StatusIcon", "ImageLabel"),
		PaidStatusLabel = child(statusPill, "StatusLabel", "TextLabel"),
		LeftArrow = child(scrollRow, "LeftArrow", "TextButton"),
		RightArrow = child(scrollRow, "RightArrow", "TextButton"),
		ScrollThumb = child(child(scrollRow, "ScrollBar", "Frame"), "Thumb", "Frame"),
		Track = track,
		EmptyLabel = child(body, "EmptyLabel", "TextLabel"),
		PremiumButton = premiumButton,
		PremiumLabel = child(premiumButton, "Label", "TextLabel"),
		HintLabel = child(footer, "HintLabel", "TextLabel"),
		ClaimAllButton = claimAllButton,
		ClaimAllLabel = child(claimAllButton, "Label", "TextLabel"),
		ClaimAllSubLabel = child(claimAllButton, "SubLabel", "TextLabel"),
		ColumnTemplate = child(templates, "ColumnTemplate", "Frame"),
		RewardTemplate = rewardTemplate,
	}
end

local function applyStaticVisuals(ui: ScreenRefs)
	local header = child(ui.Panel, "Header", "Frame")
	local body = child(ui.Panel, "Body", "Frame")
	local footer = child(ui.Panel, "Footer", "Frame")
	UIImageUtil.apply(child(header, "GhostIcon", "ImageLabel"), "ornament-ghost")
	ItemIconUtil.apply(child(ui.CloseButton, "Icon", "ImageLabel"), UIIconIds.Close)
	UIImageUtil.apply(child(child(body, "FreeTrackLabel", "Frame"), "Icon", "ImageLabel"), "ornament-ghost")
	ItemIconUtil.apply(child(child(body, "PaidTrackLabel", "Frame"), "Icon", "ImageLabel"), UIIconIds.Crown)
	ui.Track.ScrollBarThickness = 0
	ItemIconUtil.apply(child(ui.LeftArrow, "Icon", "ImageLabel"), UIIconIds.ArrowLeft)
	ItemIconUtil.apply(child(ui.RightArrow, "Icon", "ImageLabel"), UIIconIds.ArrowRight)
	ItemIconUtil.apply(child(child(footer, "PremiumButton", "TextButton"), "Icon", "ImageLabel"), UIIconIds.Crown)

	setText(ui.TitleLabel, text(Keys.Title))
	setText(ui.LevelCaption, text(Keys.CurrentLevel))
	setText(ui.FreeTrackLabel, text(Keys.FreeTrack))
	setText(ui.PaidTrackLabel, text(Keys.PremiumTrack))
	setText(ui.ClaimAllLabel, text(Keys.ClaimAll))
	setText(ui.EmptyLabel, text(Keys.NoActive))
end

local CANVAS_SLACK = 8

local function trackScaleOf(ui: ScreenRefs): number
	local scale = if trackPixelScale > 0 then trackPixelScale else ui.PanelScale.Scale
	if scale ~= scale or scale <= 0 then
		return 1
	end
	return scale
end

local function designOffset(instance: Instance, attribute: string, current: number): number
	local stored = instance:GetAttribute(attribute)
	if typeof(stored) ~= "number" then
		instance:SetAttribute(attribute, current)
		return current
	end
	return stored
end

local function layoutOwnsPosition(gui: GuiObject): boolean
	local parent = gui.Parent
	return parent ~= nil and parent:FindFirstChildOfClass("UIListLayout") ~= nil
end

-- 디자인 크기(오프셋)를 한 번만 기억하고, 이후에는 그 값에 배율을 곱합니다.
local function scaleTrackInstance(instance: Instance, scale: number)
	if instance:IsA("GuiObject") then
		local designX = designOffset(instance, "PassDesignX", instance.Position.X.Offset)
		local designY = designOffset(instance, "PassDesignY", instance.Position.Y.Offset)
		local designW = designOffset(instance, "PassDesignW", instance.Size.X.Offset)
		local designH = designOffset(instance, "PassDesignH", instance.Size.Y.Offset)
		if instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox") then
			instance:SetAttribute("DesignBoxWidth", designW)
			instance:SetAttribute("DesignBoxHeight", designH)
		end
		if not layoutOwnsPosition(instance) and instance.Position.X.Scale == 0 and instance.Position.Y.Scale == 0 then
			instance.Position = UDim2.fromOffset(designX * scale, designY * scale)
		end
		if instance.Size.X.Scale == 0 and instance.Size.Y.Scale == 0 then
			instance.Size = UDim2.fromOffset(designW * scale, designH * scale)
		end
		if instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox") then
			local fitted = instance:GetAttribute("FittedTextSize")
			local designText = instance:GetAttribute("DesignTextSize")
			local base = if typeof(fitted) == "number" then fitted elseif typeof(designText) == "number" then designText else instance.TextSize
			if typeof(designText) ~= "number" then
				instance:SetAttribute("DesignTextSize", base)
			end
			instance.TextSize = math.max(1, base * scale)
		end
	elseif instance:IsA("UIStroke") then
		local thickness = designOffset(instance, "PassDesignThickness", instance.Thickness)
		instance.Thickness = thickness * scale
	elseif instance:IsA("UICorner") then
		local radius = designOffset(instance, "PassDesignRadius", instance.CornerRadius.Offset)
		if instance.CornerRadius.Scale == 0 then
			instance.CornerRadius = UDim.new(0, radius * scale)
		end
	elseif instance:IsA("UIListLayout") then
		local padding = designOffset(instance, "PassDesignPad", instance.Padding.Offset)
		instance.Padding = UDim.new(instance.Padding.Scale, padding * scale)
	elseif instance:IsA("UIPadding") then
		local left = designOffset(instance, "PassDesignPadL", instance.PaddingLeft.Offset)
		local right = designOffset(instance, "PassDesignPadR", instance.PaddingRight.Offset)
		local top = designOffset(instance, "PassDesignPadT", instance.PaddingTop.Offset)
		local bottom = designOffset(instance, "PassDesignPadB", instance.PaddingBottom.Offset)
		instance.PaddingLeft = UDim.new(instance.PaddingLeft.Scale, left * scale)
		instance.PaddingRight = UDim.new(instance.PaddingRight.Scale, right * scale)
		instance.PaddingTop = UDim.new(instance.PaddingTop.Scale, top * scale)
		instance.PaddingBottom = UDim.new(instance.PaddingBottom.Scale, bottom * scale)
	end
end

local function scaleTrackContents(ui: ScreenRefs)
	local scale = trackScaleOf(ui)
	for _, instance in ui.Track:GetDescendants() do
		scaleTrackInstance(instance, scale)
	end
end

local function canvasSlack(): number
	return #columns + CANVAS_SLACK
end

local function syncTrackCanvas(ui: ScreenRefs)
	ui.Track.AutomaticCanvasSize = Enum.AutomaticSize.None
	ui.Track.ScrollingEnabled = false
	local needed = Layout.canvasWidth(#columns, trackScaleOf(ui)) + canvasSlack()
	local window = ui.Track.AbsoluteWindowSize.X
	if window ~= window or window < 0 then
		window = 0
	end
	-- 이미 늘려 둔 캔버스를 줄이면 엔진이 현재 위치를 다시 잘라 냅니다.
	needed = math.max(needed, ui.Track.CanvasPosition.X + window + CANVAS_SLACK)
	if ui.Track.CanvasSize.X.Offset < needed then
		ui.Track.CanvasSize = UDim2.fromOffset(needed, 0)
	end
end

local function maxCanvasPixels(ui: ScreenRefs): number
	return Layout.maxCanvasX(#columns) * trackScaleOf(ui) + canvasSlack()
end

-- 캔버스는 목표 위치 + 창 너비보다 길어야 엔진이 그 위치를 그대로 둡니다.
local function setCanvasX(ui: ScreenRefs, target: number)
	local goal = math.clamp(math.max(0, target), 0, maxCanvasPixels(ui))
	local window = ui.Track.AbsoluteWindowSize.X
	if window ~= window or window < 0 then
		window = ui.Track.AbsoluteSize.X
	end
	local needed = goal + window + CANVAS_SLACK
	if ui.Track.CanvasSize.X.Offset < needed then
		ui.Track.CanvasSize = UDim2.fromOffset(needed, 0)
	end
	ui.Track.CanvasPosition = Vector2.new(goal, 0)
end

local function applyLayout(ui: ScreenRefs)
	local size = ui.SafeRoot.AbsoluteSize
	local scale = Layout.computeScale(size.X, size.Y, Layout.PANEL_WIDTH, Layout.PANEL_HEIGHT)
	local designX = if trackPixelScale > 0 then ui.Track.CanvasPosition.X / trackPixelScale else 0
	ui.PanelScale.Scale = scale
	trackPixelScale = scale
	-- 패널은 중앙 기준이라, 트랙은 그 왼쪽 위로부터 디자인 좌표만큼 떨어진 곳에 둡니다.
	local left = (size.X - Layout.PANEL_WIDTH * scale) / 2 + Layout.TRACK_X * scale
	local top = (size.Y - Layout.PANEL_HEIGHT * scale) / 2 + Layout.TRACK_Y * scale
	ui.Track.Position = UDim2.fromOffset(left, top)
	ui.Track.Size = UDim2.fromOffset(Layout.TRACK_WIDTH * scale, Layout.TRACK_HEIGHT * scale)
	scaleTrackContents(ui)
	syncTrackCanvas(ui)
	setCanvasX(ui, math.clamp(designX, 0, Layout.maxCanvasX(#columns)) * scale)
end

-- ------------------------------------------------------------------ columns

--[[
	슬롯 아래 '이름 ×수량' 문구. 수량은 RewardDataSheet 값입니다.
	아직 받지 않은 유닛 보상인데 이미 보유한 유닛이면 서버가 같은 유닛 조각 1개로 바꿔 지급하므로 조각으로 표시합니다.
]]
local function slotTitle(rewardId: number, data: PlayerData?, claimed: boolean): string
	local reward = RewardData.getReward(rewardId)
	if reward == nil then
		return ""
	end
	if reward.RewardType == Enums.RewardType.Item then
		local name = ItemData.getLocalizedName(reward.RewardId, Players.LocalPlayer) or ""
		return `{name} ×{CurrencyUtil.format(math.floor(reward.RewardValue))}`
	end
	if reward.RewardType == Enums.RewardType.Unit then
		local unitId = math.floor(reward.RewardValue)
		local name = UnitData.getLocalizedName(unitId, Players.LocalPlayer) or ""
		local owned = data ~= nil and data.Units[PlayerDataSchema.unitKey(unitId)] ~= nil
		if owned and not claimed then
			return `{text(Keys.UnitFragmentName, { unit = name })} ×1`
		end
		return name
	end
	return ""
end

local function resolveSlot(frame: Frame): SlotRefs
	local action = child(frame, "ActionButton", "TextButton")
	local overlay = child(frame, "ClaimedOverlay", "Frame")
	ItemIconUtil.apply(child(overlay, "Check", "ImageLabel"), CLAIMED_CHECK_ITEM_ID)
	return {
		Frame = frame,
		Stroke = findStroke(frame),
		RewardHost = child(frame, "RewardHost", "Frame"),
		RewardId = 0,
		RewardIcon = nil,
		ClaimedOverlay = overlay,
		NameLabel = child(frame, "NameLabel", "TextLabel"),
		InfoLabel = child(frame, "InfoLabel", "TextLabel"),
		Action = action,
		HitArea = child(frame, "HitArea", "TextButton"),
		ActionStroke = findStroke(action),
		ActionIcon = child(action, "ActionIcon", "ImageLabel"),
		ActionLabel = child(action, "ActionLabel", "TextLabel"),
	}
end

-- 공용 RewardTemplate 을 아이콘으로 씁니다. 수량은 시안처럼 슬롯 이름 줄(slotTitle)에 표시합니다.
-- 템플릿 원본은 부모 비율(Scale) 크기입니다. 가로 스크롤 안에서는 그 비율이 0으로 계산되어
-- 아이콘이 안 보이므로, 슬롯에 넣은 뒤에는 고정 크기(RewardHost)로 바꿉니다.
local function mountReward(ui: ScreenRefs, slot: SlotRefs, rewardId: number)
	slot.RewardId = rewardId
	if rewardId <= 0 then
		slot.NameLabel.Text = ""
		return
	end
	local template = ui.RewardTemplate:Clone()
	template.Name = "Reward"
	template.AnchorPoint = Vector2.zero
	template.Position = UDim2.fromScale(0, 0)
	template.Size = UDim2.fromOffset(slot.RewardHost.Size.X.Offset, slot.RewardHost.Size.Y.Offset)
	template.BackgroundTransparency = 1
	template.ZIndex = 4
	template.Visible = true
	template.Parent = slot.RewardHost
	local icon: ImageLabel = child(template, "Icon", "ImageLabel")
	local count: TextLabel = child(template, "Count", "TextLabel")
	local stroke = template:FindFirstChildOfClass("UIStroke")
	DailyReward.applySlot(icon, count, rewardId, false, stroke, if stroke ~= nil then stroke.Color else nil)
	count.Visible = false
	icon.Visible = true
	icon.ZIndex = 5
	local reward = RewardData.getReward(rewardId)
	if stroke ~= nil and (reward == nil or reward.RewardType ~= Enums.RewardType.Unit) then
		stroke.Enabled = false
	end
	if icon.Parent == template then
		icon.AnchorPoint = Vector2.new(0.5, 0.5)
		icon.Position = UDim2.fromScale(0.5, 0.5)
		icon.Size = UDim2.fromOffset(template.Size.X.Offset, template.Size.Y.Offset)
	end
	slot.RewardIcon = icon
end

local function clearColumns(ui: ScreenRefs)
	for _, column in columns do
		column.Frame:Destroy()
	end
	table.clear(columns)
	for _, existing in ui.Track:GetChildren() do
		if existing:IsA("Frame") then
			existing:Destroy()
		end
	end
end

local requestClaim: (request: { [string]: any }) -> ()

local function isSlotClaimable(column: ColumnRefs, track: PassProgress.Track): boolean
	local passId = builtPassId
	if passId == nil then
		return false
	end
	local data = PlayerDataController.get()
	if column.IsRepeat then
		local info = PassProgress.getRepeatInfo(data, passId)
		if info == nil or not info.Unlocked then
			return false
		end
		if track == "Free" then
			return info.UnclaimedFree > 0
		end
		return info.UnclaimedPaid > 0 and PassProgress.isPremium(data, passId)
	end
	return PassProgress.getSlotState(data, passId, column.Step, track) == "Claimable"
end

local function wasDragged(): boolean
	return pointerTravel > DRAG_CANCEL_PIXELS or os.clock() - lastTrackScrollAt < TAP_AFTER_SCROLL_SECONDS
end

-- 트랙을 끌어 스크롤하다 손을 뗀 탭, 수령할 수 없는 슬롯의 탭은 요청하지 않습니다.
local function onSlotActivated(column: ColumnRefs, track: PassProgress.Track)
	if wasDragged() then
		return
	end
	if not isSlotClaimable(column, track) then
		return
	end
	if column.IsRepeat then
		requestClaim({ Kind = "Repeat" })
	else
		requestClaim({ Kind = "Step", StepId = column.Step.StepId, Track = track })
	end
end

local function createColumn(ui: ScreenRefs, step: PassStep, order: number, isRepeat: boolean): ColumnRefs
	local frame = ui.ColumnTemplate:Clone()
	frame.Name = if isRepeat then "Repeat" else string.format("Step_%03d", step.StepId)
	frame.LayoutOrder = order
	frame.Visible = true
	local header = child(frame, "Header", "Frame")
	local node = child(header, "Node", "Frame")
	local column: ColumnRefs = {
		Frame = frame,
		LineLeft = child(header, "LineLeft", "Frame"),
		LineRight = child(header, "LineRight", "Frame"),
		Node = node,
		NodeStroke = findStroke(node),
		StepLabel = child(header, "StepLabel", "TextLabel"),
		RepeatInfoLabel = child(header, "RepeatInfoLabel", "TextLabel"),
		Free = resolveSlot(child(frame, "FreeSlot", "Frame")),
		Paid = resolveSlot(child(frame, "PaidSlot", "Frame")),
		Step = step,
		IsRepeat = isRepeat,
	}
	column.RepeatInfoLabel.Visible = isRepeat
	column.Node.Visible = not isRepeat
	if isRepeat then
		column.LineLeft.Visible = false
		column.LineRight.Visible = false
	end
	setText(column.StepLabel, if isRepeat then text(Keys.RepeatReward) else text(Keys.Step, { step = tostring(step.StepId) }))
	frame.Parent = ui.Track
	mountReward(ui, column.Free, step.StepRewardId)
	mountReward(ui, column.Paid, step.StepPaidRewardId)

	for _, entry in { { Slot = column.Free, Track = "Free" }, { Slot = column.Paid, Track = "Paid" } } do
		local track: PassProgress.Track = entry.Track :: PassProgress.Track
		entry.Slot.HitArea.AutoButtonColor = false
		entry.Slot.HitArea.Activated:Connect(function()
			onSlotActivated(column, track)
		end)
		entry.Slot.Action.Activated:Connect(function()
			onSlotActivated(column, track)
		end)
	end

	return column
end

local function buildColumns(ui: ScreenRefs, passId: number)
	clearColumns(ui)
	local steps = PassData.getNormalSteps(passId)
	for index, step in steps do
		table.insert(columns, createColumn(ui, step, index, false))
	end
	local repeatStep = PassData.getRepeatStep(passId)
	if repeatStep ~= nil and #steps > 0 then
		table.insert(columns, createColumn(ui, repeatStep, REPEAT_COLUMN_ORDER, true))
	end
	builtPassId = passId
	needsInitialScroll = true
	syncTrackCanvas(ui)
	ui.Track.CanvasPosition = Vector2.zero
end

-- ------------------------------------------------------------------ render

type ActionStyle = {
	Label: string,
	IconId: number?,
	Background: Color3,
	TextColor: Color3,
	Clickable: boolean,
}

local function applyAction(slot: SlotRefs, style: ActionStyle)
	slot.Action.Visible = true
	slot.Action.BackgroundColor3 = style.Background
	slot.Action.Active = style.Clickable and not requestInFlight
	slot.Action.AutoButtonColor = style.Clickable and not requestInFlight
	if style.Background == MINT then
		MintTextStyle.apply(slot.ActionLabel)
	else
		slot.ActionLabel.TextColor3 = style.TextColor
		MintTextStyle.showOnDark(slot.ActionLabel)
	end
	if style.IconId ~= nil then
		slot.ActionIcon.Visible = true
		ItemIconUtil.apply(slot.ActionIcon, style.IconId)
		slot.ActionLabel.Position = UDim2.fromOffset(16, 0)
		slot.ActionLabel.Size = UDim2.fromOffset(66, 16)
	else
		slot.ActionIcon.Visible = false
		slot.ActionLabel.Position = UDim2.fromOffset(2, 0)
		slot.ActionLabel.Size = UDim2.fromOffset(80, 16)
	end
	setText(slot.ActionLabel, style.Label)
end

local function setRewardDim(slot: SlotRefs, dimmed: boolean)
	local icon = slot.RewardIcon
	if icon ~= nil and icon.Image ~= "" then
		icon.ImageTransparency = if dimmed then 0.45 else 0
	end
	slot.NameLabel.TextTransparency = if dimmed then 0.35 else 0
end

local function applyEmptySlot(slot: SlotRefs, info: string)
	slot.RewardHost.Visible = false
	slot.ClaimedOverlay.Visible = false
	slot.NameLabel.Visible = false
	slot.Action.Visible = false
	slot.InfoLabel.Visible = true
	setText(slot.InfoLabel, info)
	slot.Frame.BackgroundTransparency = 0.5
	slot.Stroke.Color = TRACK_STROKE
end

local function applySlotState(slot: SlotRefs, state: SlotState, isPaid: boolean, override: ActionStyle?)
	if state == "Empty" then
		applyEmptySlot(slot, "-")
		return
	end
	slot.RewardHost.Visible = true
	slot.NameLabel.Visible = true
	setText(slot.NameLabel, slotTitle(slot.RewardId, PlayerDataController.get(), state == "Claimed"))
	slot.InfoLabel.Visible = false
	slot.Frame.BackgroundTransparency = 0
	slot.ClaimedOverlay.Visible = state == "Claimed"
	setRewardDim(slot, state == "Locked" or state == "NeedPremium")
	slot.Stroke.Color = if state == "Claimable" then MINT elseif isPaid then GOLD else TRACK_STROKE
	slot.Stroke.Transparency = if state == "Locked" then 0.5 else 0

	if override ~= nil then
		applyAction(slot, override)
		return
	end
	if state == "Claimable" then
		applyAction(slot, { Label = text(Keys.Claim), IconId = nil, Background = MINT, TextColor = INK, Clickable = true })
	elseif state == "Claimed" then
		applyAction(slot, { Label = text(Keys.Claimed), IconId = UIIconIds.Check, Background = MINT_DARK, TextColor = TEXT, Clickable = false })
	elseif state == "NeedPremium" then
		applyAction(slot, { Label = text(Keys.NeedPremium), IconId = UIIconIds.Lock, Background = DARK, TextColor = TEXT_MUTED, Clickable = false })
	else
		applyAction(slot, { Label = text(Keys.NotReached), IconId = UIIconIds.Lock, Background = DARK, TextColor = TEXT_MUTED, Clickable = false })
	end
end

local function applyHeaderNode(column: ColumnRefs, reached: boolean, nextReached: boolean)
	column.Node.BackgroundColor3 = if reached then MINT else DARK
	column.NodeStroke.Color = if reached then MINT else TRACK_STROKE
	column.LineLeft.BackgroundColor3 = if reached then MINT else TRACK_STROKE
	column.LineRight.BackgroundColor3 = if nextReached then MINT else TRACK_STROKE
	column.StepLabel.TextColor3 = if reached then TEXT else TEXT_MUTED
end

local function renderRepeatColumn(column: ColumnRefs, data: PlayerData?, passId: number)
	local maybeInfo = PassProgress.getRepeatInfo(data, passId)
	local maybeLastStep = PassData.getLastNormalStep(passId)
	if maybeInfo == nil or maybeLastStep == nil then
		column.Frame.Visible = false
		return
	end
	local info: PassProgress.RepeatInfo = maybeInfo
	local lastStep: PassStep = maybeLastStep
	column.Frame.Visible = true
	local xp = PassProgress.getXp(data, passId)
	local reachedLast = xp >= info.BaseExp
	column.StepLabel.TextColor3 = if reachedLast then TEXT else TEXT_MUTED

	-- 달성 횟수 중 이미 받은 횟수. 무료 반복 보상이 없으면 프리미엄 반복 기준입니다.
	local record = PassProgress.getRecord(data, passId)
	local claimedRepeat = if record == nil then 0 elseif info.RewardId > 0 then record.ClaimedRepeat else record.ClaimedRepeatPaid
	if reachedLast then
		column.RepeatInfoLabel.TextColor3 = if info.Achieved > claimedRepeat then MINT else TEXT_MUTED
		setText(column.RepeatInfoLabel, text(Keys.RepeatClaimedOf, {
			claimed = tostring(math.min(claimedRepeat, info.Achieved)),
			achieved = tostring(info.Achieved),
		}))
	else
		column.RepeatInfoLabel.TextColor3 = TEXT_MUTED
		setText(column.RepeatInfoLabel, text(Keys.RepeatLocked, { step = tostring(lastStep.StepId) }))
	end

	local progressText = `{info.ProgressXp} / {info.Need} XP`
	local premium = PassProgress.isPremium(data, passId)

	local function repeatStyle(unclaimed: number, needsPremium: boolean): (SlotState, ActionStyle)
		if not reachedLast then
			return "Locked", { Label = text(Keys.NotReached), IconId = UIIconIds.Lock, Background = DARK, TextColor = TEXT_MUTED, Clickable = false }
		end
		if unclaimed > 0 and needsPremium then
			return "NeedPremium", { Label = text(Keys.NeedPremium), IconId = UIIconIds.Lock, Background = DARK, TextColor = TEXT_MUTED, Clickable = false }
		end
		if unclaimed > 0 and not info.Unlocked then
			return "Locked", {
				Label = text(Keys.RepeatLocked, { step = tostring(lastStep.StepId) }),
				IconId = UIIconIds.Lock,
				Background = DARK,
				TextColor = TEXT_MUTED,
				Clickable = false,
			}
		end
		if unclaimed > 0 then
			return "Claimable", { Label = text(Keys.ClaimTimes, { count = tostring(unclaimed) }), IconId = nil, Background = MINT, TextColor = INK, Clickable = true }
		end
		return "Locked", { Label = progressText, IconId = UIIconIds.Reset, Background = DARK, TextColor = TEXT_MUTED, Clickable = false }
	end

	if info.RewardId > 0 then
		local state, style = repeatStyle(info.UnclaimedFree, false)
		applySlotState(column.Free, state, false, style)
	else
		applyEmptySlot(column.Free, "-")
	end

	if info.PaidRewardId > 0 then
		local state, style = repeatStyle(info.UnclaimedPaid, not premium)
		applySlotState(column.Paid, state, true, style)
	else
		applyEmptySlot(column.Paid, if reachedLast then `{text(Keys.NextRepeat)}\n{progressText}` else "-")
	end
end

-- 남은 기간. 하루 이상이면 일(올림), 하루 미만이면 시간(올림)으로 표시합니다.
local function remainText(passId: number): string?
	local _, endUnix = PassProgress.getPeriod(passId)
	if endUnix == nil then
		return nil
	end
	local remain = math.max(0, endUnix - TimeUtil.getCurrentUnixTime())
	if remain >= SECONDS_PER_DAY then
		return text(Keys.RemainDays, { days = tostring(math.ceil(remain / SECONDS_PER_DAY)) })
	end
	return text(Keys.RemainHours, { hours = tostring(math.max(1, math.ceil(remain / SECONDS_PER_HOUR))) })
end

local function renderHeader(ui: ScreenRefs, data: PlayerData?, passId: number)
	local subtitle = text(Keys.Subtitle)
	local remain = remainText(passId)
	if remain ~= nil then
		subtitle = `{subtitle} · {remain}`
	end
	setText(ui.SubtitleLabel, subtitle)

	local xp = PassProgress.getXp(data, passId)
	local level = PassProgress.getLevelInfo(passId, xp)
	setText(ui.LevelValue, tostring(level.Level))

	-- 마지막 단계 이후에는 다음 반복까지의 진행도를 보여 줍니다. 누적 XP 는 그대로 두고 표시만 나눕니다.
	local current, need = level.SegmentXp, level.SegmentNeed
	local prefix = ""
	if level.IsMaxed then
		local info = PassProgress.getRepeatInfo(data, passId)
		current = if info ~= nil then info.ProgressXp else 0
		need = if info ~= nil then info.Need else 0
		prefix = if info ~= nil then `{text(Keys.RepeatReward)} ` else ""
	end
	ui.XpBox.Visible = true
	setText(ui.XpLabel, `{prefix}{current} / {need} XP`)
	local ratio = if need > 0 then math.clamp(current / need, 0, 1) else 1
	setText(ui.PercentLabel, `{math.floor(ratio * 100)}%`)
	ui.XpFill.Size = UDim2.new(ratio, 0, 1, 0)
	ui.XpFill.Visible = ratio > 0
end

local function renderFooter(ui: ScreenRefs, data: PlayerData?, passId: number?)
	local premium = passId ~= nil and PassProgress.isPremium(data, passId)
	local purchasing = not premium and pendingPremiumProductId ~= nil
	local premiumLabel = if premium
		then text(Keys.PremiumActive)
		elseif purchasing then text(LocalizationKeys.UI.Shop.Purchasing)
		else text(Keys.BuyPremium)
	setText(ui.PremiumLabel, premiumLabel)
	setText(ui.PaidStatusLabel, if premium then text(Keys.Purchased) else text(Keys.NotPurchased))
	ItemIconUtil.apply(ui.PaidStatusIcon, if premium then UIIconIds.Check else UIIconIds.Lock)
	ui.PremiumButton.AutoButtonColor = passId ~= nil and not premium and not purchasing
	ui.PremiumButton.BackgroundTransparency = if purchasing then 0.35 else 0

	if hintOverride ~= nil then
		setText(ui.HintLabel, hintOverride)
	elseif passId == nil then
		setText(ui.HintLabel, "")
	else
		setText(ui.HintLabel, if premium then text(Keys.HintClaim) else text(Keys.HintPremium))
	end

	local count = if passId ~= nil then PassProgress.countClaimable(data, passId) else 0
	local enabled = count > 0 and not requestInFlight
	ui.ClaimAllButton.Active = enabled
	ui.ClaimAllButton.AutoButtonColor = enabled
	ui.ClaimAllButton.BackgroundColor3 = if count > 0 then MINT else CARD
	if count > 0 then
		MintTextStyle.apply(ui.ClaimAllLabel)
		MintTextStyle.apply(ui.ClaimAllSubLabel)
	else
		ui.ClaimAllLabel.TextColor3 = TEXT_MUTED
		ui.ClaimAllSubLabel.TextColor3 = TEXT_MUTED
		MintTextStyle.showOnDark(ui.ClaimAllLabel)
		MintTextStyle.showOnDark(ui.ClaimAllSubLabel)
		-- Disabled labels need a clean silhouette rather than a bright text outline.
		for _, label in { ui.ClaimAllLabel, ui.ClaimAllSubLabel } do
			label.TextStrokeTransparency = 1
			for _, child in label:GetChildren() do
				if child:IsA("UIStroke") and child.ApplyStrokeMode == Enum.ApplyStrokeMode.Contextual then
					child.Enabled = false
				end
			end
		end
	end
	setText(
		ui.ClaimAllSubLabel,
		if count > 0 then text(Keys.ClaimableCount, { count = tostring(count) }) else text(Keys.NothingToClaim)
	)
end

local function scrollToCurrent(ui: ScreenRefs, data: PlayerData?, passId: number)
	local xp = PassProgress.getXp(data, passId)
	local target = PassProgress.getLevelInfo(passId, xp).Level + 1
	for index, column in columns do
		if column.IsRepeat then
			continue
		end
		local free = PassProgress.getSlotState(data, passId, column.Step, "Free")
		local paid = PassProgress.getSlotState(data, passId, column.Step, "Paid")
		if free == "Claimable" or paid == "Claimable" then
			target = index
			break
		end
	end
	setCanvasX(ui, Layout.canvasXForColumn(target, #columns) * trackScaleOf(ui))
end

local function updateScrollThumb(ui: ScreenRefs)
	local scale = trackScaleOf(ui)
	local widthRatio, leftRatio = Layout.thumbRatios(#columns, ui.Track.CanvasPosition.X / scale)
	ui.ScrollThumb.Size = UDim2.fromScale(widthRatio, 1)
	ui.ScrollThumb.Position = UDim2.fromScale(leftRatio, 0)
end

local function render()
	local ui = refs
	if ui == nil then
		return
	end
	local data = PlayerDataController.get()
	local passId = PassProgress.getActivePassId(TimeUtil.getCurrentUnixTime())

	local hasPass = passId ~= nil
	ui.Track.Visible = hasPass
	local scrollRow = ui.LeftArrow.Parent
	if scrollRow ~= nil and scrollRow:IsA("GuiObject") then
		scrollRow.Visible = hasPass
	end
	ui.EmptyLabel.Visible = not hasPass

	if passId == nil then
		if builtPassId ~= nil then
			clearColumns(ui)
			builtPassId = nil
		end
		setText(ui.SubtitleLabel, text(Keys.Subtitle))
		setText(ui.LevelValue, "-")
		ui.XpBox.Visible = false
		renderFooter(ui, data, nil)
		return
	end

	if builtPassId ~= passId then
		buildColumns(ui, passId)
	end

	renderHeader(ui, data, passId)
	local xp = PassProgress.getXp(data, passId)
	for index, column in columns do
		if column.IsRepeat then
			renderRepeatColumn(column, data, passId)
			continue
		end
		local nextColumn = columns[index + 1]
		local nextReached = nextColumn ~= nil and not nextColumn.IsRepeat and xp >= nextColumn.Step.StepExp
		applyHeaderNode(column, xp >= column.Step.StepExp, nextReached)
		column.LineLeft.BackgroundTransparency = if index == 1 then 1 else 0
		applySlotState(column.Free, PassProgress.getSlotState(data, passId, column.Step, "Free"), false, nil)
		applySlotState(column.Paid, PassProgress.getSlotState(data, passId, column.Step, "Paid"), true, nil)
	end
	renderFooter(ui, data, passId)
	scaleTrackContents(ui)
	syncTrackCanvas(ui)

	if needsInitialScroll and ui.Gui.Enabled then
		needsInitialScroll = false
		scrollToCurrent(ui, data, passId)
	end
	updateScrollThumb(ui)
end

scheduleRender = function()
	renderQueued = true
	if renderRunning then
		return
	end
	renderRunning = true
	task.spawn(function()
		while renderQueued do
			renderQueued = false
			local ok, err = pcall(render)
			if not ok then
				warn(`[SeasonPassUIController] 화면 갱신 실패: {err}`)
			end
		end
		renderRunning = false
	end)
end

-- ------------------------------------------------------------------ interactions

local function showHint(message: string)
	hintOverrideToken += 1
	local token = hintOverrideToken
	hintOverride = message
	scheduleRender()
	task.delay(HINT_OVERRIDE_SECONDS, function()
		if hintOverrideToken == token then
			hintOverride = nil
			scheduleRender()
		end
	end)
end

requestClaim = function(request: { [string]: any })
	local remote = claimRemote
	if requestInFlight or remote == nil then
		return
	end
	local passId = PassProgress.getActivePassId(TimeUtil.getCurrentUnixTime())
	if passId == nil then
		scheduleRender()
		return
	end
	request.PassId = passId
	requestInFlight = true
	SoundManager.playSfx("UIClick")
	scheduleRender()

	local invokeRemote: RemoteFunction = remote
	task.spawn(function()
		local ok, result = pcall(function()
			return invokeRemote:InvokeServer(request)
		end)
		requestInFlight = false
		local success = ok and typeof(result) == "table" and result.Success == true
		if not success then
			local reason = if ok and typeof(result) == "table" then result.Reason else nil
			-- 이전 응답이 유실된 뒤 이미 받은 보상을 다시 누른 경우입니다. 결과 창은 저장된 지급 기록으로 뜹니다.
			local alreadyHandled = reason == "Claimed" or reason == PassProgress.Reason.NothingToClaim
			if reason ~= PassProgress.Reason.Busy and not alreadyHandled then
				SoundManager.playSfx("UIError")
				showHint(text(Keys.ClaimFailed))
			end
		end
		scheduleRender()
	end)
end

local function scrollBy(ui: ScreenRefs, direction: number)
	local scale = trackScaleOf(ui)
	local current = ui.Track.CanvasPosition.X
	local target = math.clamp(current + direction * Layout.columnStride() * scale * Layout.ARROW_SCROLL_COLUMNS, 0, maxCanvasPixels(ui))
	SoundManager.playSfx("UIClick")
	setCanvasX(ui, target)
end

local function overTrack(ui: ScreenRefs, x: number, y: number): boolean
	local origin = ui.Track.AbsolutePosition
	local size = ui.Track.AbsoluteSize
	return x >= origin.X and y >= origin.Y and x <= origin.X + size.X and y <= origin.Y + size.Y
end

-- 트랙에 UIScale 이 없으므로 화면 픽셀과 캔버스 픽셀이 같습니다.
local function scrollFromDrag(ui: ScreenRefs, startCanvas: number, startX: number, currentX: number)
	local nextX = math.clamp(startCanvas - (currentX - startX), 0, maxCanvasPixels(ui))
	setCanvasX(ui, nextX)
end

local function bind(ui: ScreenRefs)
	ui.CloseButton.Activated:Connect(function()
		GuiController.showMainDeck()
	end)
	ui.LeftArrow.Activated:Connect(function()
		scrollBy(ui, -1)
	end)
	ui.RightArrow.Activated:Connect(function()
		scrollBy(ui, 1)
	end)
	ui.ClaimAllButton.Activated:Connect(function()
		local passId = builtPassId
		if passId == nil or PassProgress.countClaimable(PlayerDataController.get(), passId) <= 0 then
			return
		end
		requestClaim({ Kind = "All" })
	end)
	ui.Track:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		lastTrackScrollAt = os.clock()
		updateScrollThumb(ui)
	end)

	-- 엔진 드래그는 슬롯 버튼(PC)과 부모 UIScale(큰 해상도)에서 동작하지 않아 직접 옮깁니다.
	local dragStartX: number? = nil
	local dragStartCanvas = 0
	UserInputService.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		pointerStart = Vector2.new(input.Position.X, input.Position.Y)
		pointerTravel = 0
		if ui.Gui.Enabled and ui.Track.Visible and overTrack(ui, input.Position.X, input.Position.Y) then
			syncTrackCanvas(ui)
			dragStartX = input.Position.X
			dragStartCanvas = ui.Track.CanvasPosition.X
		end
	end)
	UserInputService.InputChanged:Connect(function(input: InputObject)
		local origin = pointerStart
		if origin == nil then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local distance = (Vector2.new(input.Position.X, input.Position.Y) - origin).Magnitude
			pointerTravel = math.max(pointerTravel, distance)
			local startX = dragStartX
			-- 짧은 흔들림은 클릭으로 두고, 드래그가 된 뒤에만 트랙을 옮깁니다.
			if startX ~= nil and pointerTravel > DRAG_CANCEL_PIXELS then
				scrollFromDrag(ui, dragStartCanvas, startX, input.Position.X)
			end
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			pointerStart = nil
			dragStartX = nil
		end
	end)

	-- 휠은 트랙 위에 있을 때만 가로로 옮기고, 카메라 줌으로 넘어가지 않게 삼킵니다.
	ContextActionService:BindActionAtPriority("SeasonPassTrackWheel", function(_actionName: string, state: Enum.UserInputState, input: InputObject)
		if state ~= Enum.UserInputState.Change or not ui.Gui.Enabled or not ui.Track.Visible then
			return Enum.ContextActionResult.Pass
		end
		if not overTrack(ui, input.Position.X, input.Position.Y) then
			return Enum.ContextActionResult.Pass
		end
		local direction = if input.Position.Z > 0 then -1 else 1
		local scale = trackScaleOf(ui)
		local target = math.clamp(ui.Track.CanvasPosition.X + direction * Layout.columnStride() * scale * 2, 0, maxCanvasPixels(ui))
		setCanvasX(ui, target)
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.UserInputType.MouseWheel)

	-- 결제 확정은 서버 영수증 처리(PassService → ReceiptService)에서만 반영됩니다.
	ui.PremiumButton.Activated:Connect(function()
		local passId = PassProgress.getActivePassId(TimeUtil.getCurrentUnixTime())
		if passId == nil or pendingPremiumProductId ~= nil or PassProgress.isPremium(PlayerDataController.get(), passId) then
			return
		end
		local schedule = PassMainData.getSchedule(passId)
		local productId = if schedule ~= nil then schedule.PremiumProductId else 0
		if productId <= 0 then
			SoundManager.playSfx("UIError")
			showHint(text(Keys.PremiumNotReady))
			return
		end
		pendingPremiumProductId = productId
		SoundManager.playSfx("UIClick")
		scheduleRender()
		local OperationConfigController = require(Controllers:WaitForChild("OperationConfigController"))
		local opened, promptedProductId = OperationConfigController.purchase("Pass", passId)
		if not opened or promptedProductId == nil then
			pendingPremiumProductId = nil
			scheduleRender()
			return
		end
		pendingPremiumProductId = promptedProductId
		scheduleRender()
	end)
	-- 구매창 종료는 버튼 대기 상태만 풉니다. 성공 표시는 서버가 Premium 을 저장한 데이터로만 바뀝니다.
	MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId: number, productId: number, _isPurchased: boolean)
		if userId ~= Players.LocalPlayer.UserId or productId ~= pendingPremiumProductId then
			return
		end
		pendingPremiumProductId = nil
		scheduleRender()
	end)

	ui.SafeRoot:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		applyLayout(ui)
	end)
	ui.Gui:GetPropertyChangedSignal("Enabled"):Connect(function()
		ui.DimGui.Enabled = ui.Gui.Enabled
		if ui.Gui.Enabled then
			applyLayout(ui)
			scheduleRender()
		end
	end)
	-- 닫혀 있는 동안의 데이터 변경은 다음에 열 때(Enabled 변경) 한 번에 반영합니다.
	PlayerDataController.onChanged(function()
		if ui.Gui.Enabled then
			scheduleRender()
		end
	end)
end

function SeasonPassUIController.init()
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
		applyLayout(ui)
		ui.DimGui.Enabled = ui.Gui.Enabled

		local folder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 30)
		local remote = if folder ~= nil then folder:WaitForChild(CLAIM_REMOTE_NAME, 30) else nil
		if remote ~= nil and remote:IsA("RemoteFunction") then
			claimRemote = remote
		else
			warn("[SeasonPassUIController] RequestPassClaim RemoteFunction 을 찾지 못했습니다.")
		end

		bind(ui)
		scheduleRender()
		Localization.onChanged(function()
			if refs ~= nil then
				scheduleRender()
			end
		end)

		-- 기간 시작·종료를 화면에 반영합니다.
		while true do
			task.wait(PERIOD_REFRESH_SECONDS)
			if ui.Gui.Enabled then
				scheduleRender()
			end
		end
	end)
end

return SeasonPassUIController
