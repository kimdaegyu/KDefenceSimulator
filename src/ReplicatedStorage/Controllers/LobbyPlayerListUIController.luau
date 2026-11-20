--!strict
--[[
	LobbyPlayerListUIController (Client, Lobby 전용)
	역할: 설정 버튼 아래 유저리스트와, 선택 시 왼쪽 읽기 전용 프로필을 MainDeckScreenGui 안에 만듭니다.
	      데이터·선택 상태는 LobbyPlayerDirectoryController 가 갖고, 이 모듈은 그리기와 입력만 합니다.

	표시: Lobby 에 들어오면 Players N/50 버튼만 보입니다. 버튼을 누르면 목록을 펼치고,
	      목록 하단의 줄이기로 다시 접습니다. 펼침은 이 컨트롤러 수명의 로컬 상태이며 저장하지 않습니다.
	      접힌 버튼은 목록의 자식이 아니므로, 목록을 숨겨도 목록 크기 입력 영역이 남지 않습니다.
	배치: SettingsButton·TopBar 의 실제 위치 아래, 하단 HUD·터치 버튼 위까지.
	      MainDeckScreenGui 가 이미 DeviceSafeInsets 안이라 인셋을 다시 더하지 않습니다.
	      프로필 둘 자리가 왼쪽에 없으면 프로필이 목록 자리를 대신하고, 닫으면 목록과 스크롤이 돌아옵니다.
	      모바일에서는 왼쪽 메뉴와 목록 사이, 그 열의 하단 HUD 위까지 프로필을 늘려 레이드 덱과 초대 버튼이 스크롤 없이 들어갑니다.
	스크롤: 스크롤바 두께 0. 휠·터치는 ScrollingFrame 기본 스크롤, 마우스 드래그만 직접 움직여 두 번 적용되지 않습니다.
	        누른 곳에서 6px 를 넘게 움직인 입력은 놓아도 선택하지 않습니다.
	        드래그 중 정렬 변경은 놓은 뒤 반영하고, 퇴장 행 제거는 즉시 반영합니다.
	모달: 다른 화면·설정·구슬 상세가 열리면 접힌 버튼까지 숨기고 입력을 정리합니다. 닫히면 이전 펼침 상태를 되돌립니다.
	파티 초대: 초대할 수 있을 때만 Activated 버튼입니다. 상태 문구는 버튼을 켜지 않습니다.
	      자기 프로필은 이름 옆의 나 표시만 두고 초대 줄은 숨깁니다.
	월드 선택: LobbyCharacterHoverController 가 openProfileFor(userId) 로 이 프로필을 엽니다.
	      목록이 접혀 있으면 펼친 뒤 그 UserId 를 선택합니다. 프로필 UI 는 새로 만들지 않습니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Util = Shared:WaitForChild("Util")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Constants = require(Shared:WaitForChild("Constants"))
local LobbyPlayerDirectory = require(Shared:WaitForChild("LobbyPlayerDirectory"))
local LobbyPlayerListChrome = require(Shared:WaitForChild("LobbyPlayerListChrome"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local SafeHudPlacement = require(Util:WaitForChild("SafeHudPlacement"))
local ThumbnailCache = require(Util:WaitForChild("ThumbnailCache"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local LobbyHudController = require(Controllers:WaitForChild("LobbyHudController"))
local LobbyPlayerDirectoryController = require(Controllers:WaitForChild("LobbyPlayerDirectoryController"))
local RaidPartyUIController = require(Controllers:WaitForChild("RaidPartyUIController"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))

type Entry = LobbyPlayerDirectory.Entry
type View = LobbyPlayerDirectoryController.View

local KEYS = LocalizationKeys.UI.LobbyPlayers
local HUD = ColorConstants.Hud

local SCREEN_GUI_NAME = "MainDeckScreenGui"
local LIST_NAME = "LobbyPlayerList"
local PROFILE_NAME = "LobbyPlayerProfile"
local TOGGLE_NAME = "LobbyPlayerToggle"
local CLOSE_ACTION = "LobbyPlayerProfileClose"
local SCREEN_WAIT_SECONDS = 30
local SETUP_ATTEMPTS = 3
local CORE_GUI_ATTEMPTS = 6
local FACE_ATTEMPTS = 2
local FACE_SWEEP_SECONDS = 60
local MODAL_POLL_SECONDS = 0.2
local DRAG_THRESHOLD = 6
local DASH = "—"

-- 디자인 기준값(배율 1). 목록은 픽셀로 환산해 쓰고, 프로필은 UIScale 로 줄입니다.
local LIST_W = 264
local PROFILE_W = 232
local PANEL_GAP = 6
local PANEL_H = 360
local MIN_PANEL_H = 190
local TOP_GAP = 8
local HUD_GAP = 8
local HEADER_H = 34
local ROW_H = 32
local FOOTER_H = 56
local TOGGLE_W = 166
local TOGGLE_H = 44
local COLLAPSE_W = 84
local COLLAPSE_H = 44
-- 우상단 Players 버튼과 목록의 줄이기 버튼만 기준 크기의 절반입니다.
local PLAYER_BUTTON_SCALE = 0.5
-- 우상단 Players 버튼 글자만 줄어든 크기에서 다시 키웁니다.
local TOGGLE_TEXT_SCALE = 1.3
local PAD = 10
local TIER_W = 68
local AURA_W = 84
local TEXT = 14
local TEXT_SMALL = 12
-- 목록 글자가 12px 아래로 내려가지 않도록 배율 하한을 둡니다.
local MIN_SCALE = 0.86
local MAX_SCALE = 1.25

local PROFILE_PAD = 10
local PROFILE_TITLE_H = 40
local FACE_SIZE = 56
local FACE_CORNER = 10
local STATS_H = 58
local SLOT_GAP = 6
local SLOT_CORNER = 6
local PARTY_H = 36

local SLOT_COUNT = Constants.Deck.SlotCount
local SLOT_COLUMNS = 4
-- 모바일 프로필 덱 칸. 남는 높이에 맞추면 점이 되거나 초대 버튼에 가려집니다.
local DECK_CELL_MAX = 72
-- 이 칸 크기부터는 아이콘이 보입니다. 모자라면 초대 버튼·얼굴·스탯을 먼저 줄입니다.
local MOBILE_CELL_TARGET = 24
-- 패널 UICorner 와 헤더·푸터 바깥 모서리가 같은 값이어야 칠이 외곽선 밖으로 나가지 않습니다.
local PANEL_CORNER = 10

type MobileChrome = {
	TitleH: number,
	Close: number,
	PartyH: number,
	Face: number,
	Stats: number,
	Header: number,
	Gap: number,
	Pad: number,
	SlotGap: number,
	StatusH: number,
}

-- 느슨한 배치부터 봅니다. 칸이 목표보다 작아지면 다음 단계로 다른 요소를 줄입니다.
local MOBILE_PRESETS: { MobileChrome } = {
	{
		TitleH = 44,
		Close = 40,
		PartyH = 40,
		Face = 56,
		Stats = 58,
		Header = 18,
		Gap = 10,
		Pad = 10,
		SlotGap = 6,
		StatusH = 28,
	},
	{
		TitleH = 44,
		Close = 40,
		PartyH = 40,
		Face = 44,
		Stats = 44,
		Header = 16,
		Gap = 6,
		Pad = 10,
		SlotGap = 6,
		StatusH = 24,
	},
	{
		TitleH = 36,
		Close = 32,
		PartyH = 20,
		Face = 40,
		Stats = 36,
		Header = 16,
		Gap = 4,
		Pad = 8,
		SlotGap = 4,
		StatusH = 18,
	},
	{
		TitleH = 32,
		Close = 28,
		PartyH = 20,
		Face = 32,
		Stats = 28,
		Header = 14,
		Gap = 3,
		Pad = 6,
		SlotGap = 3,
		StatusH = 16,
	},
	{
		TitleH = 26,
		Close = 24,
		PartyH = 18,
		Face = 26,
		Stats = 24,
		Header = 13,
		Gap = 2,
		Pad = 4,
		SlotGap = 2,
		StatusH = 14,
	},
	{
		TitleH = 24,
		Close = 22,
		PartyH = 16,
		Face = 22,
		Stats = 20,
		Header = 12,
		Gap = 2,
		Pad = 3,
		SlotGap = 2,
		StatusH = 12,
	},
}

type Metrics = {
	Scale: number,
	ListW: number,
	RowH: number,
	HeaderH: number,
	FooterH: number,
	Pad: number,
	TierW: number,
	AuraW: number,
	Text: number,
	TextSmall: number,
}

type Row = {
	UserId: number,
	Button: TextButton,
	Name: TextLabel,
	Tier: TextLabel,
	Aura: TextLabel,
	TierLimit: UITextSizeConstraint,
	AuraLimit: UITextSizeConstraint,
	Stroke: UIStroke,
	Index: number,
	Signature: string,
}

type Slot = {
	Frame: Frame,
	Stroke: UIStroke,
	Icon: ImageLabel,
	Level: TextLabel,
	Empty: TextLabel,
	Signature: string,
}

type Press = {
	Input: InputObject,
	IsTouch: boolean,
	Start: Vector2,
	StartCanvasY: number,
	Dragging: boolean,
	UserId: number?,
}

type Ui = {
	Screen: ScreenGui,
	Settings: GuiObject,
	TopBar: GuiObject?,
	List: Frame,
	Header: Frame,
	HeaderName: TextLabel,
	HeaderTier: TextLabel,
	HeaderAura: TextLabel,
	HeaderNameLimit: UITextSizeConstraint,
	HeaderTierLimit: UITextSizeConstraint,
	HeaderAuraLimit: UITextSizeConstraint,
	HeaderLine: Frame,
	SeparatorTier: Frame,
	SeparatorAura: Frame,
	Rows: ScrollingFrame,
	Footer: Frame,
	Hint: TextLabel,
	Retry: TextButton,
	Collapse: TextButton,
	Toggle: TextButton,
	Profile: Frame,
	ProfileScale: UIScale,
	ProfileTitle: TextLabel,
	Close: GuiButton,
	Body: ScrollingFrame,
	FaceImage: ImageLabel,
	FaceFallback: Frame,
	Username: TextLabel,
	UserIdCaption: TextLabel,
	TierCaption: TextLabel,
	TierValue: TextLabel,
	AuraCaption: TextLabel,
	AuraValue: TextLabel,
	DeckTitle: TextLabel,
	DeckCount: TextLabel,
	DeckEmpty: TextLabel,
	DeckGrid: Frame,
	Slots: { Slot },
	ProfileStatus: TextLabel,
	You: TextLabel,
	Party: TextButton,
}

local LobbyPlayerListUIController = {}

local isInitialized = false
local alive = false
local uiGeneration = 0
local ui: Ui? = nil
local metrics: Metrics? = nil
local currentView: View = LobbyPlayerDirectoryController.getView()
local rows: { [number]: Row } = {}
local order: { number } = {}
local press: Press? = nil
local pendingOrder = false
local blocked = true
local replaceMode = false
local mobileProfileLayout = false
local mobileProfileTop = 0
local mobileProfileRight = 0
local mobileProfileWidth = 0
local mobileProfileMaxH = 0
local mobileChrome: MobileChrome? = nil
local windowHeight = 0
-- 재부착은 이 값을 유지합니다. destroy 와 새 init 에서만 접힘으로 돌아갑니다.
local chrome = LobbyPlayerListChrome.create()
local savedAnchorUserId: number? = nil
local savedAnchorOffset = 0
local anchorRight = 0
local anchorTop = 0
local profileUserId: number? = nil
local inviteToken = 0
local inviteBusy = false
local inviteRefreshAt = 0
local inviteRefreshUserId: number? = nil

type InviteRow = {
	UserId: number,
	State: string,
	Reason: string?,
	RequirePublic: boolean,
}

local inviteView: InviteRow? = nil
local closeBound = false
local corePlayerListPrevious: boolean? = nil
-- 성공 10분·최대 128개, 실패는 30초 뒤 다시 시도합니다. 같은 유저 조회는 합치고 동시 조회는 4개까지입니다.
local faceCache = ThumbnailCache.new({
	Fetch = function(userId: number): string?
		local result: string? = nil
		for attempt = 1, FACE_ATTEMPTS do
			local ok, content, ready = pcall(function()
				return Players:GetUserThumbnailAsync(userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size150x150)
			end)
			if ok and typeof(content) == "string" and content ~= "" then
				result = content
				if ready then
					break
				end
			end
			if attempt < FACE_ATTEMPTS then
				task.wait(attempt)
			end
		end
		return result
	end,
	Clock = os.clock,
})
local faceSweepToken = 0
local connections: { RBXScriptConnection } = {}
local uiConnections: { RBXScriptConnection } = {}
local cleanups: { () -> () } = {}

local renderList: () -> ()
local refreshVisibility: () -> ()

-- 번역이 아직 없으면 한국어 기본 문구를 씁니다. 키 문자열을 화면에 그대로 보이지 않습니다.
local function copy(key: string, fallback: string, args: Localization.TextArgs?): string
	local text = Localization.getText(key, nil, args)
	if text == key or text == "" then
		if args == nil then
			return fallback
		end
		local filled = fallback
		for name, value in args do
			filled = string.gsub(filled, "{" .. name .. "}", function()
				return tostring(value)
			end)
		end
		return filled
	end
	return text
end

local function metricsFor(scale: number): Metrics
	local function px(value: number): number
		return math.max(1, math.round(value * scale))
	end
	return {
		Scale = scale,
		ListW = px(LIST_W),
		RowH = px(ROW_H),
		HeaderH = px(HEADER_H),
		-- 푸터는 줄이기 버튼(최소 44px)이 들어가도록 56px 아래로 줄이지 않습니다.
		FooterH = math.max(FOOTER_H, px(FOOTER_H)),
		Pad = px(PAD),
		TierW = px(TIER_W),
		AuraW = px(AURA_W),
		Text = px(TEXT),
		TextSmall = px(TEXT_SMALL),
	}
end

local function newFrame(name: string, parent: Instance): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Active = false
	frame.Parent = parent
	return frame
end

local function newLabel(name: string, parent: Instance, font: Enum.Font, size: number, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.AutoLocalize = false
	label.Font = font
	label.TextSize = size
	label.TextColor3 = color
	label.Text = ""
	label.Parent = parent
	return label
end

local function addCorner(parent: Instance, radius: number)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = parent
end

-- 위·아래 띠의 바깥 모서리만 패널과 같은 라운드로 칠합니다.
-- ClipsDescendants 는 둥근 모서리가 아니라 사각형으로 자르므로, 모서리 픽셀을 아예 칠하지 않습니다.
-- UICorner 는 네 모서리를 모두 둥글리므로 안쪽은 같은 색 사각형으로 덮어 맞닿는 변을 직선으로 둡니다.
local function fillOuterCorners(band: Frame, edge: "Top" | "Bottom")
	band.BackgroundTransparency = 1
	local fill = newFrame("CornerFill", band)
	fill.BackgroundColor3 = HUD.Card
	fill.BackgroundTransparency = 0
	fill.Size = UDim2.fromScale(1, 1)
	fill.ZIndex = 0
	addCorner(fill, PANEL_CORNER)

	local cover = newFrame("StraightEdge", band)
	cover.BackgroundColor3 = HUD.Card
	cover.BackgroundTransparency = 0
	cover.ZIndex = 0
	if edge == "Top" then
		cover.Position = UDim2.fromOffset(0, PANEL_CORNER)
		cover.Size = UDim2.new(1, 0, 1, -PANEL_CORNER)
	else
		cover.Size = UDim2.new(1, 0, 1, -PANEL_CORNER)
	end
end

local function addStroke(parent: Instance, color: Color3, thickness: number, transparency: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Transparency = transparency
	stroke.Parent = parent
	return stroke
end

local function bindSelectionStroke(button: GuiButton, stroke: UIStroke)
	button.SelectionGained:Connect(function()
		stroke.Color = HUD.CardSelected
	end)
	button.SelectionLost:Connect(function()
		stroke.Color = HUD.TrayStroke
	end)
end

local function addSizeLimit(label: TextLabel, maxSize: number): UITextSizeConstraint
	label.TextScaled = true
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = maxSize
	limit.MinTextSize = 1
	limit.Parent = label
	return limit
end

local function isInside(instance: Instance?, root: Instance?): boolean
	return instance ~= nil and root ~= nil and (instance == root or instance:IsDescendantOf(root))
end

local function formatValue(value: number?): string
	if value == nil then
		return DASH
	end
	return LobbyPlayerDirectory.formatNumber(value)
end

-- 목록 -----------------------------------------------------------------

-- Absolute* 값은 같은 프레임 안에서 아직 갱신되지 않았을 수 있어 직접 계산한 크기로 제한합니다.
local function clampCanvas(y: number): number
	local m = metrics
	if m == nil then
		return 0
	end
	local maxY = math.max(0, #order * m.RowH + 2 - windowHeight)
	return math.clamp(y, 0, maxY)
end

local function setCanvasY(y: number)
	local current = ui
	if current == nil then
		return
	end
	current.Rows.CanvasPosition = Vector2.new(0, clampCanvas(y))
end

local function cancelPress()
	if press == nil then
		return
	end
	press = nil
	if pendingOrder then
		pendingOrder = false
		renderList()
	end
end

local function beginPress(input: InputObject, userId: number?)
	if press ~= nil or blocked or ui == nil then
		return
	end
	local kind = input.UserInputType
	if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch then
		return
	end
	local current = ui :: Ui
	press = {
		Input = input,
		IsTouch = kind == Enum.UserInputType.Touch,
		Start = Vector2.new(input.Position.X, input.Position.Y),
		StartCanvasY = current.Rows.CanvasPosition.Y,
		Dragging = false,
		UserId = userId,
	}
end

local function onInputChanged(input: InputObject)
	local active = press
	if active == nil then
		return
	end
	if active.IsTouch then
		if input ~= active.Input then
			return
		end
	elseif input.UserInputType ~= Enum.UserInputType.MouseMovement then
		return
	end

	local delta = Vector2.new(input.Position.X, input.Position.Y) - active.Start
	if not active.Dragging and delta.Magnitude > DRAG_THRESHOLD then
		active.Dragging = true
	end
	-- 터치는 ScrollingFrame 기본 스크롤이 움직입니다. 여기서는 마우스 드래그만 옮깁니다.
	if active.Dragging and not active.IsTouch then
		setCanvasY(active.StartCanvasY - delta.Y)
	end
end

local function onInputEnded(input: InputObject)
	local active = press
	if active == nil then
		return
	end
	if active.IsTouch then
		if input ~= active.Input then
			return
		end
	elseif input.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end

	local commit = input.UserInputState ~= Enum.UserInputState.Cancel and not active.Dragging and not blocked
	local userId = active.UserId
	cancelPress()
	if commit and userId ~= nil then
		LobbyPlayerDirectoryController.select(userId)
	end
end

local function onRowActivated(userId: number, input: InputObject?)
	-- 마우스·터치는 드래그 판정을 거친 onInputEnded 에서만 선택합니다.
	if input ~= nil then
		local kind = input.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
			return
		end
	end
	if blocked then
		return
	end
	LobbyPlayerDirectoryController.select(userId)
end

local function applyRowMetrics(row: Row, m: Metrics)
	local inset = math.floor(m.Pad / 2)
	row.Button.Position = UDim2.fromOffset(inset, (row.Index - 1) * m.RowH + 1)
	row.Button.Size = UDim2.new(1, -inset * 2, 0, m.RowH - 2)

	row.Name.Position = UDim2.fromOffset(m.Pad - inset, 0)
	row.Name.Size = UDim2.new(1, -((m.Pad - inset) * 2 + m.TierW + m.AuraW + 4), 1, 0)
	row.Name.TextSize = m.Text

	row.Tier.AnchorPoint = Vector2.new(1, 0.5)
	row.Tier.Position = UDim2.new(1, -(m.Pad - inset + m.AuraW), 0.5, 0)
	row.Tier.Size = UDim2.new(0, m.TierW, 1, -math.floor(m.RowH * 0.3))
	row.TierLimit.MaxTextSize = m.Text

	row.Aura.AnchorPoint = Vector2.new(1, 0.5)
	row.Aura.Position = UDim2.new(1, -(m.Pad - inset), 0.5, 0)
	row.Aura.Size = UDim2.new(0, m.AuraW, 1, -math.floor(m.RowH * 0.3))
	row.AuraLimit.MaxTextSize = m.Text
end

local function createRow(current: Ui, userId: number): Row
	local button = Instance.new("TextButton")
	button.Name = `Player_{userId}`
	button.Text = ""
	button.AutoLocalize = false
	button.AutoButtonColor = false
	button.BackgroundColor3 = HUD.CardSelected
	button.BackgroundTransparency = 1
	button.BorderSizePixel = 0
	button.Selectable = true
	button.Parent = current.Rows
	addCorner(button, 6)
	local stroke = addStroke(button, HUD.CardSelected, 1.5, 0)
	stroke.Enabled = false

	local name = newLabel("Name", button, Enum.Font.GothamBold, TEXT, HUD.Text)
	name.TextXAlignment = Enum.TextXAlignment.Left
	name.TextTruncate = Enum.TextTruncate.AtEnd

	local tier = newLabel("Tier", button, Enum.Font.GothamBold, TEXT, HUD.Text)
	tier.TextXAlignment = Enum.TextXAlignment.Center
	local tierLimit = addSizeLimit(tier, TEXT)

	local aura = newLabel("Aura", button, Enum.Font.GothamBold, TEXT, HUD.Cost)
	aura.TextXAlignment = Enum.TextXAlignment.Right
	local auraLimit = addSizeLimit(aura, TEXT)

	local row: Row = {
		UserId = userId,
		Button = button,
		Name = name,
		Tier = tier,
		Aura = aura,
		TierLimit = tierLimit,
		AuraLimit = auraLimit,
		Stroke = stroke,
		Index = 0,
		Signature = "",
	}

	button.InputBegan:Connect(function(input)
		beginPress(input, userId)
	end)
	button.Activated:Connect(function(input)
		onRowActivated(userId, input)
	end)
	return row
end

local function rowSignature(entry: Entry): string
	return `{entry.Username}|{entry.LoadState}|{entry.TowerTier or -1}|{entry.AuraPower or -1}`
end

local function applyRowContent(row: Row, entry: Entry)
	local signature = rowSignature(entry)
	if row.Signature == signature then
		return
	end
	row.Signature = signature
	row.Name.Text = entry.Username
	row.Name.TextColor3 = if entry.Loaded then HUD.Text else HUD.TextMuted
	row.Tier.Text = formatValue(entry.TowerTier)
	row.Aura.Text = formatValue(entry.AuraPower)
	row.Aura.TextColor3 = if entry.Loaded then HUD.Cost else HUD.TextMuted
end

local function applyRowSelection(row: Row, selected: boolean)
	row.Stroke.Enabled = selected
	row.Button.BackgroundTransparency = if selected then 0.86 elseif row.Index % 2 == 0 then 0.97 else 1
end

local function captureAnchor(m: Metrics): (number?, number)
	local current = ui
	if current == nil then
		return nil, 0
	end
	local y = current.Rows.CanvasPosition.Y
	if y <= 0 or #order == 0 then
		return nil, 0
	end
	local index = math.clamp(math.floor(y / m.RowH) + 1, 1, #order)
	return order[index], y - (index - 1) * m.RowH
end

local function textWidth(text: string, textSize: number, font: Enum.Font): number
	return TextService:GetTextSize(text, textSize, font, Vector2.new(2000, 40)).X
end

local function playersLabel(count: number, capacity: number): string
	return copy(KEYS.Toggle, "Players {count}/{capacity}", { count = count, capacity = capacity })
end

-- 인원 자릿수가 바뀌어도 버튼 폭이 줄지 않게, 현재 인원과 정원 중 더 긴 숫자로 폭을 잡습니다.
local function placeToggle(scale: number)
	local current = ui
	local m = metrics
	if current == nil or m == nil then
		return
	end
	local count = #currentView.Entries
	local capacity = math.max(currentView.Capacity, 0)
	current.Toggle.Text = playersLabel(count, capacity)
	local widestCount = math.max(count, capacity)
	local sample = playersLabel(widestCount, capacity)
	local textSize = math.max(TEXT, m.Text)
	local width = math.max(TOGGLE_W, math.round(TOGGLE_W * scale), textWidth(sample, textSize, Enum.Font.GothamBold) + 28)
	local height = math.max(TOGGLE_H, math.round(TOGGLE_H * scale))
	width = math.max(1, math.round(width * PLAYER_BUTTON_SCALE))
	height = math.max(1, math.round(height * PLAYER_BUTTON_SCALE))
	local shownTextSize = math.max(1, math.round(textSize * PLAYER_BUTTON_SCALE * TOGGLE_TEXT_SCALE))
	local textPad = math.max(8, math.round(28 * PLAYER_BUTTON_SCALE))
	width = math.max(width, textWidth(sample, shownTextSize, Enum.Font.GothamBold) + textPad)
	current.Toggle.TextSize = shownTextSize
	current.Toggle.AnchorPoint = Vector2.new(1, 0)
	current.Toggle.Position = UDim2.fromOffset(anchorRight, anchorTop)
	current.Toggle.Size = UDim2.fromOffset(width, height)
end

local function applyHeaderCount()
	local current = ui
	if current == nil then
		return
	end
	local count = #currentView.Entries
	current.HeaderName.Text = copy(KEYS.Header, "플레이어({count}/{max})", { count = count, max = currentView.Capacity })
	if metrics ~= nil then
		placeToggle(metrics.Scale)
	end
end

local function hintFits(label: TextLabel, text: string, width: number): boolean
	if width <= 0 then
		return false
	end
	return textWidth(text, label.TextSize, label.Font) <= width
end

local function applyFooter()
	local current = ui
	local m = metrics
	if current == nil or m == nil then
		return
	end
	local status = currentView.Status
	local failed = status == "Failed"
	current.Retry.Visible = failed

	local collapseW = current.Collapse.Size.X.Offset
	local left = if failed then current.Retry.Size.X.Offset + 12 else 8
	local hintWidth = m.ListW - collapseW - 12 - left
	current.Hint.Position = UDim2.fromOffset(left, 0)
	current.Hint.Size = UDim2.fromOffset(math.max(hintWidth, 0), m.FooterH)
	current.Hint.TextXAlignment = Enum.TextXAlignment.Left

	if failed then
		current.Hint.Visible = false
		return
	end

	local fullHint = if status == "Loading"
		then copy(KEYS.Loading, "플레이어 정보를 불러오는 중...")
		else copy(KEYS.Hint, "끌어서 스크롤 · 플레이어 선택")
	local shortHint = copy(KEYS.HintShort, "플레이어 선택")
	current.Hint.TextColor3 = HUD.TextMuted
	if hintFits(current.Hint, fullHint, hintWidth) then
		current.Hint.Text = fullHint
		current.Hint.Visible = true
	elseif status ~= "Loading" and hintFits(current.Hint, shortHint, hintWidth) then
		current.Hint.Text = shortHint
		current.Hint.Visible = true
	else
		current.Hint.Visible = false
	end
end

-- 값만 바꿉니다. 행 순서와 위치는 그대로 둡니다(드래그 중 갱신).
local function updateRowsInPlace()
	for _, entry in currentView.Entries do
		local row = rows[entry.UserId]
		if row ~= nil then
			applyRowContent(row, entry)
		end
	end
end

renderList = function()
	local current = ui
	local m = metrics
	if current == nil or m == nil then
		return
	end

	local anchorUserId, anchorOffset = captureAnchor(m)
	local selected = currentView.SelectedUserId
	local seen: { [number]: boolean } = {}
	local nextOrder: { number } = table.create(#currentView.Entries)

	for index, entry in currentView.Entries do
		local row = rows[entry.UserId]
		if row == nil then
			row = createRow(current, entry.UserId)
			rows[entry.UserId] = row
		end
		seen[entry.UserId] = true
		table.insert(nextOrder, entry.UserId)
		applyRowContent(row, entry)
		if row.Index ~= index then
			row.Index = index
			row.Button.LayoutOrder = index
			applyRowMetrics(row, m)
		end
		applyRowSelection(row, entry.UserId == selected)
	end

	for userId, row in rows do
		if not seen[userId] then
			if GuiService.SelectedObject == row.Button then
				GuiService.SelectedObject = nil
			end
			row.Button:Destroy()
			rows[userId] = nil
		end
	end
	order = nextOrder

	current.Rows.CanvasSize = UDim2.fromOffset(0, #order * m.RowH + 2)
	if anchorUserId ~= nil then
		local index = table.find(order, anchorUserId)
		if index ~= nil then
			setCanvasY((index - 1) * m.RowH + anchorOffset)
		else
			setCanvasY(current.Rows.CanvasPosition.Y)
		end
	end
	applyHeaderCount()
	applyFooter()
end

local function ensureRowVisible(row: Row)
	local current = ui
	local m = metrics
	if current == nil or m == nil then
		return
	end
	local top = (row.Index - 1) * m.RowH
	local bottom = top + m.RowH
	local y = current.Rows.CanvasPosition.Y
	if top < y then
		setCanvasY(top)
	elseif bottom > y + windowHeight then
		setCanvasY(bottom - windowHeight)
	end
end

-- 프로필 ---------------------------------------------------------------

local function applyFace(userId: number)
	local current = ui
	if current == nil then
		return
	end
	local entry = currentView.ByUserId[userId]
	if entry ~= nil and entry.LoadTest == true then
		current.FaceImage.Image = ""
		current.FaceImage.Visible = false
		current.FaceFallback.Visible = true
		return
	end
	local url = faceCache:get(userId)
	if url ~= nil then
		current.FaceImage.Image = url
		current.FaceImage.Visible = true
		current.FaceFallback.Visible = false
		return
	end
	current.FaceImage.Image = ""
	current.FaceImage.Visible = false
	current.FaceFallback.Visible = true

	local generation = uiGeneration
	faceCache:request(userId, function(content: string?)
		-- 느린 이전 대상 응답이 현재 프로필 얼굴을 덮지 않게 대상과 UI 세대를 함께 확인합니다.
		if content ~= nil and alive and generation == uiGeneration and chrome.Expanded and profileUserId == userId then
			local latest = ui
			if latest ~= nil then
				latest.FaceImage.Image = content
				latest.FaceImage.Visible = true
				latest.FaceFallback.Visible = false
			end
		end
	end)
end

local function slotSignature(entry: Entry, index: number): string
	if not entry.Loaded then
		return "loading"
	end
	local slot = entry.DeckSlots[index]
	if slot == nil or slot.UnitId <= 0 then
		return "empty"
	end
	return `{slot.UnitId}:{slot.Level}`
end

local function applySlot(slot: Slot, entry: Entry, index: number)
	local signature = slotSignature(entry, index)
	if slot.Signature == signature then
		return
	end
	slot.Signature = signature

	local data = entry.DeckSlots[index]
	if not entry.Loaded or data == nil or data.UnitId <= 0 then
		UnitIconUtil.clear(slot.Icon)
		slot.Icon.Visible = false
		slot.Level.Visible = false
		slot.Empty.Text = if entry.Loaded then DASH else ""
		slot.Empty.Visible = true
		slot.Frame.BackgroundColor3 = HUD.CardEmpty
		slot.Stroke.Color = HUD.TrayStroke
		slot.Stroke.Transparency = if entry.Loaded then 0.45 else 0.7
		return
	end

	local applied = UnitIconUtil.apply(slot.Icon, data.UnitId)
	if applied then
		UnitIconUtil.useContentRect(slot.Icon)
	end
	slot.Icon.Visible = applied
	slot.Empty.Text = "?"
	slot.Empty.Visible = not applied
	slot.Level.Text = `Lv.{math.max(data.Level, 1)}`
	slot.Level.Visible = true
	slot.Frame.BackgroundColor3 = HUD.Card
	slot.Stroke.Color = UnitTemplateUtil.getUnitGradeColor(data.UnitId) or HUD.TrayStroke
	slot.Stroke.Transparency = 0
end

local function unbindClose()
	if closeBound then
		closeBound = false
		ContextActionService:UnbindAction(CLOSE_ACTION)
	end
end

local function closeProfile()
	local current = ui
	local previous = currentView.SelectedUserId
	local restoreFocus = current ~= nil
		and (isInside(GuiService.SelectedObject, current.Profile) or isInside(GuiService.SelectedObject, current.List))
	-- 프로필만 닫습니다. 목록의 펼침 상태는 유지합니다.
	chrome = LobbyPlayerListChrome.closeProfile(chrome)
	LobbyPlayerDirectoryController.clearSelection()
	if restoreFocus and previous ~= nil then
		task.defer(function()
			local row = rows[previous]
			if row ~= nil and row.Button.Parent ~= nil and row.Button.Visible then
				GuiService.SelectedObject = row.Button
			end
		end)
	end
end

local function bindClose()
	if closeBound then
		return
	end
	closeBound = true
	-- Esc 는 Roblox 메뉴에 그대로 둡니다. 게임패드 B 는 포커스가 이 패널 안에 있을 때만 받습니다.
	ContextActionService:BindActionAtPriority(CLOSE_ACTION, function(_name, state)
		local current = ui
		if current == nil then
			return Enum.ContextActionResult.Pass
		end
		local focus = GuiService.SelectedObject
		if not isInside(focus, current.Profile) and not isInside(focus, current.List) then
			return Enum.ContextActionResult.Pass
		end
		if state == Enum.UserInputState.Begin then
			closeProfile()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonB)
end

local RETRYABLE_INVITE: { [string]: boolean } = {
	Store = true,
	Unknown = true,
	FriendCheck = true,
	Error = true,
	Cooldown = true,
}

local function inviteReasonCopy(reason: string?): string
	if reason == "Mine" or reason == "AlreadyMember" then
		return copy(KEYS.InMyParty, "내 파티원")
	end
	if reason == "InParty" then
		return copy(KEYS.InOtherParty, "다른 파티에 참가 중")
	end
	if reason == "Full" then
		return copy(KEYS.InviteFull, "정원이 찼습니다")
	end
	if reason == "Closed" or reason == "Departed" or reason == "NotFound" then
		return copy(KEYS.InviteClosed, "모집이 끝났습니다")
	end
	if reason == "NotLeader" or reason == "NotMember" or reason == "InviteRevoked" then
		return copy(KEYS.InviteNoPermission, "초대할 수 없습니다")
	end
	if reason == "NotFriend" then
		return copy(KEYS.InviteNotFriend, "친구만 초대할 수 있습니다")
	end
	if reason == "OtherLobby" then
		return copy(KEYS.InviteOtherLobby, "이 로비에 없습니다")
	end
	if reason == "Offline" then
		return copy(KEYS.InviteOffline, "로비에 없습니다")
	end
	if reason == "Departing" then
		return copy(KEYS.InviteDeparting, "출발 중입니다")
	end
	if reason == "LoadTest" then
		return copy(KEYS.InviteNoPermission, "테스트 캐릭터")
	end
	return copy(KEYS.InviteRetry, "확인하지 못했습니다. 다시 시도")
end

local layoutProfileContent: (current: Ui, designW: number) -> ()
local fitMobileProfile: (current: Ui) -> ()
local renderInviteRow: () -> ()
local refreshInviteStatus: (number, boolean?) -> ()

local function onPartyInvite()
	local userId = profileUserId
	local view = inviteView
	if userId == nil or view == nil or view.UserId ~= userId or inviteBusy then
		return
	end
	if view.State == "Create" then
		RaidPartyUIController.openCreateForInvite(userId, view.RequirePublic)
		return
	end
	if view.State == "Blocked" and RETRYABLE_INVITE[view.Reason or ""] == true then
		refreshInviteStatus(userId, true)
		return
	end
	if view.State ~= "Invite" then
		return
	end
	inviteBusy = true
	renderInviteRow()
	local token = inviteToken
	task.spawn(function()
		local result = RaidPartyUIController.requestAction("ProfileInvite", { UserId = userId })
		if token ~= inviteToken or profileUserId ~= userId then
			inviteBusy = false
			return
		end
		inviteBusy = false
		if typeof(result) == "table" and (result.Ok == true or result.Reason == "AlreadyInvited") then
			inviteView = { UserId = userId, State = "Sent", Reason = nil, RequirePublic = false }
		else
			local reason = if typeof(result) == "table" and typeof(result.Reason) == "string" then result.Reason else "Error"
			inviteView = { UserId = userId, State = "Blocked", Reason = reason, RequirePublic = false }
		end
		renderInviteRow()
	end)
end

renderInviteRow = function()
	local current = ui
	if current == nil then
		return
	end
	local userId = profileUserId
	local isSelf = userId ~= nil and Players.LocalPlayer ~= nil and userId == Players.LocalPlayer.UserId
	local youText = if isSelf then copy(KEYS.You, "나") else ""
	current.You.Visible = isSelf
	current.You.Text = youText
	current.You.AutomaticSize = Enum.AutomaticSize.None
	local youW = if isSelf then textWidth(youText, 12, Enum.Font.GothamBold) + 14 else 0
	current.You.Size = UDim2.fromOffset(math.max(youW, 0), 18)
	current.Username.Size = UDim2.new(1, if youW > 0 then -(youW + 6) else 0, 0, 22)
	if userId == nil or isSelf then
		current.Party.Visible = false
		current.Party.Active = false
		current.Party.Selectable = false
		fitMobileProfile(current)
		layoutProfileContent(current, current.Profile.Size.X.Offset)
		return
	end
	local view = inviteView
	local state = if view ~= nil and view.UserId == userId then view.State else ""
	local actionable = not inviteBusy and (state == "Invite" or state == "Create" or (state == "Blocked" and RETRYABLE_INVITE[if view ~= nil then view.Reason or "" else ""] == true))
	local text = ""
	if state == "Invite" then
		text = copy(KEYS.PartyInvite, "파티 초대")
	elseif state == "Create" then
		text = copy(KEYS.CreateAndInvite, "파티 만들고 초대")
	elseif state == "Sent" then
		text = copy(KEYS.InviteSent, "초대 보냄")
	elseif state == "Member" then
		text = copy(KEYS.InMyParty, "내 파티원")
	elseif state == "OtherParty" then
		text = copy(KEYS.InOtherParty, "다른 파티에 참가 중")
	elseif state == "Blocked" then
		text = inviteReasonCopy(if view ~= nil then view.Reason else nil)
	end
	current.Party.Visible = true
	current.Party.Text = text
	current.Party.Active = actionable
	current.Party.Selectable = actionable
	current.Party.AutoButtonColor = actionable and (state == "Invite" or state == "Create")
	if state == "Invite" or state == "Create" then
		current.Party.BackgroundColor3 = HUD.Cost
		current.Party.BackgroundTransparency = 0
		current.Party.TextColor3 = HUD.EnergyEmpty
	elseif state == "Sent" then
		current.Party.BackgroundColor3 = HUD.Card
		current.Party.BackgroundTransparency = 0.35
		current.Party.TextColor3 = HUD.Cost
	else
		current.Party.BackgroundColor3 = HUD.Card
		current.Party.BackgroundTransparency = 0.35
		current.Party.TextColor3 = HUD.TextMuted
	end
	fitMobileProfile(current)
	layoutProfileContent(current, current.Profile.Size.X.Offset)
end

refreshInviteStatus = function(userId: number, force: boolean?)
	local nowClock = os.clock()
	if not force and inviteRefreshUserId == userId and nowClock - inviteRefreshAt < 0.4 then
		return
	end
	inviteRefreshAt = nowClock
	inviteRefreshUserId = userId
	inviteToken += 1
	local token = inviteToken
	inviteBusy = false
	local listed = currentView.ByUserId[userId]
	if listed ~= nil and listed.LoadTest == true then
		inviteView = { UserId = userId, State = "Blocked", Reason = "LoadTest", RequirePublic = false }
		renderInviteRow()
		return
	end
	if Players.LocalPlayer ~= nil and userId == Players.LocalPlayer.UserId then
		inviteView = { UserId = userId, State = "Hidden", Reason = nil, RequirePublic = false }
		renderInviteRow()
		return
	end
	inviteView = nil
	renderInviteRow()
	task.spawn(function()
		local result = RaidPartyUIController.requestAction("ProfileInviteStatus", { UserId = userId })
		if token ~= inviteToken or profileUserId ~= userId then
			return
		end
		if typeof(result) == "table" and result.Ok == true and typeof(result.State) == "string" then
			if result.Reason == "Cooldown" and inviteView ~= nil and inviteView.UserId == userId then
				return
			end
			inviteView = {
				UserId = userId,
				State = result.State,
				Reason = if typeof(result.Reason) == "string" then result.Reason else nil,
				RequirePublic = result.RequirePublic == true,
			}
		elseif typeof(result) == "table" and result.Reason == "Cooldown" and inviteView ~= nil and inviteView.UserId == userId then
			return
		else
			local reason = if typeof(result) == "table" and typeof(result.Reason) == "string" then result.Reason else "Error"
			inviteView = { UserId = userId, State = "Blocked", Reason = reason, RequirePublic = false }
		end
		renderInviteRow()
	end)
end

local function renderProfile()
	local current = ui
	if current == nil then
		return
	end
	local userId = currentView.SelectedUserId
	local entry = if userId ~= nil then currentView.ByUserId[userId] else nil
	-- 접힌 뒤에는 아직 도착하지 않은 선택 알림이 프로필을 다시 열지 않습니다.
	if not chrome.Expanded or userId == nil or entry == nil then
		profileUserId = nil
		if chrome.ProfileOpen then
			chrome = LobbyPlayerListChrome.closeProfile(chrome)
		end
		refreshVisibility()
		return
	end
	chrome = LobbyPlayerListChrome.openProfile(chrome)

	local switchedUser = profileUserId ~= userId
	if switchedUser then
		profileUserId = userId
		inviteView = nil
		inviteBusy = false
		current.Body.CanvasPosition = Vector2.zero
		applyFace(userId)
		-- 좁은 화면은 목록이 숨으므로 게임패드 포커스를 닫기 버튼으로 옮깁니다.
		if replaceMode and isInside(GuiService.SelectedObject, current.List) then
			task.defer(function()
				if ui == current and current.Profile.Visible then
					GuiService.SelectedObject = current.Close
				end
			end)
		end
	end

	current.Username.Text = entry.Username
	current.TierValue.Text = formatValue(entry.TowerTier)
	current.AuraValue.Text = formatValue(entry.AuraPower)
	local equippedCount = if entry.Loaded then LobbyPlayerDirectory.countEquipped(entry) else nil
	current.DeckCount.Text = if equippedCount ~= nil then `{equippedCount} / {SLOT_COUNT}` else DASH
	local raidDeckEmpty = entry.Loaded and equippedCount == 0
	current.DeckGrid.Visible = not raidDeckEmpty
	current.DeckEmpty.Visible = raidDeckEmpty
	current.DeckEmpty.Size = if raidDeckEmpty then UDim2.new(1, 0, 0, 36) else UDim2.new(1, 0, 0, 0)
	current.DeckEmpty.Text = if raidDeckEmpty then copy(KEYS.RaidDeckEmpty, "레이드 덱 미편성") else ""
	if not raidDeckEmpty then
		for index, slot in current.Slots do
			applySlot(slot, entry, index)
		end
	end

	if entry.LoadState == "Failed" then
		current.ProfileStatus.Text = copy(KEYS.ProfileFailed, "이 플레이어 정보를 불러오지 못했습니다")
		current.ProfileStatus.Visible = true
	elseif not entry.Loaded then
		current.ProfileStatus.Text = copy(KEYS.ProfileLoading, "프로필을 불러오는 중...")
		current.ProfileStatus.Visible = true
	else
		current.ProfileStatus.Visible = false
	end
	renderInviteRow()
	if switchedUser then
		refreshInviteStatus(userId, true)
	end
	refreshVisibility()
end

-- 배치·표시 -------------------------------------------------------------

local function isBlocked(): boolean
	return GuiController.getCurrent() ~= "MainDeck"
		or SettingsController.isModalOpen()
		or LobbyHudController.isOrbDetailOpen()
end

local function isShown(object: Instance?): boolean
	local current = object
	while current ~= nil do
		if current:IsA("GuiObject") and not (current :: GuiObject).Visible then
			return false
		end
		if current:IsA("ScreenGui") then
			return (current :: ScreenGui).Enabled
		end
		current = current.Parent
	end
	return false
end

local function releaseHiddenFocus(current: Ui)
	local selected = GuiService.SelectedObject
	if selected == nil then
		return
	end
	local ours = selected == current.Toggle or isInside(selected, current.List) or isInside(selected, current.Profile)
	if ours and not isShown(selected) then
		GuiService.SelectedObject = nil
	end
end

refreshVisibility = function()
	local current = ui
	if current == nil then
		return
	end
	blocked = isBlocked()
	if blocked then
		cancelPress()
	end
	local shown = LobbyPlayerListChrome.visibility(chrome, blocked, replaceMode)
	current.Toggle.Visible = shown.ShowToggle
	current.Toggle.Selectable = shown.ShowToggle
	current.List.Visible = shown.ShowList
	current.List.Active = shown.ShowList
	current.Profile.Visible = shown.ShowProfile
	current.Collapse.Selectable = shown.ShowList
	if shown.ShowProfile then
		bindClose()
	else
		unbindClose()
	end
	releaseHiddenFocus(current)
end

local function rememberScroll()
	local current = ui
	local m = metrics
	if current == nil or m == nil then
		return
	end
	savedAnchorUserId, savedAnchorOffset = captureAnchor(m)
	chrome = LobbyPlayerListChrome.rememberScroll(chrome, current.Rows.CanvasPosition.Y)
end

local function restoreScroll()
	local current = ui
	local m = metrics
	if current == nil or m == nil then
		return
	end
	local anchorIndex = if savedAnchorUserId ~= nil then table.find(order, savedAnchorUserId) else nil
	local y = LobbyPlayerListChrome.resolveScroll(
		chrome.ScrollY,
		anchorIndex,
		savedAnchorOffset,
		m.RowH,
		#order,
		windowHeight
	)
	current.Rows.CanvasPosition = Vector2.new(0, y)
end

local function expandList()
	local current = ui
	if current == nil or chrome.Expanded or blocked then
		return
	end
	local fromToggle = GuiService.SelectedObject == current.Toggle
	chrome = LobbyPlayerListChrome.expand(chrome)
	refreshVisibility()
	restoreScroll()
	if not fromToggle then
		return
	end
	local firstId = order[1]
	local row = if firstId ~= nil then rows[firstId] else nil
	if row ~= nil and isShown(row.Button) then
		GuiService.SelectedObject = row.Button
		ensureRowVisible(row)
	else
		GuiService.SelectedObject = nil
	end
end

local function collapseList()
	local current = ui
	if current == nil or not chrome.Expanded then
		return
	end
	local focusInside = isInside(GuiService.SelectedObject, current.List) or isInside(GuiService.SelectedObject, current.Profile)
	cancelPress()
	rememberScroll()
	chrome = LobbyPlayerListChrome.collapse(chrome, chrome.ScrollY)
	profileUserId = nil
	refreshVisibility()
	-- 선택 해제의 알림은 비동기로 도착합니다. expanded 를 먼저 접어 두어 그 알림이 목록을 다시 열지 않습니다.
	LobbyPlayerDirectoryController.clearSelection()
	if focusInside and current.Toggle.Visible then
		GuiService.SelectedObject = current.Toggle
	elseif focusInside then
		GuiService.SelectedObject = nil
	end
end

local function obstacleTop(screen: ScreenGui, object: Instance?, left: number, right: number): number?
	if object == nil or not object:IsA("GuiObject") or not object.Visible then
		return nil
	end
	local gui = object :: GuiObject
	local x = gui.AbsolutePosition.X - screen.AbsolutePosition.X
	local w = gui.AbsoluteSize.X
	if w <= 0 or x + w <= left or x >= right then
		return nil
	end
	return gui.AbsolutePosition.Y - screen.AbsolutePosition.Y
end

local function findTouchControl(name: string): Instance?
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	local touchGui = if playerGui ~= nil then playerGui:FindFirstChild("TouchGui") else nil
	local frame = if touchGui ~= nil then touchGui:FindFirstChild("TouchControlFrame") else nil
	return if frame ~= nil then frame:FindFirstChild(name) else nil
end

local function bottomLimit(screen: ScreenGui, left: number, right: number): number
	local limit = screen.AbsoluteSize.Y - SafeHudPlacement.Edge
	local obstacles: { Instance? } = {
		screen:FindFirstChild("MainDeckUI"),
		screen:FindFirstChild("Shift"),
		screen:FindFirstChild("Aura"),
		findTouchControl("JumpButton"),
	}
	for _, object in obstacles do
		local top = obstacleTop(screen, object, left, right)
		if top ~= nil then
			limit = math.min(limit, top - HUD_GAP)
		end
	end
	return limit
end

local function leftLimit(screen: ScreenGui, top: number, bottom: number): number
	local limit = SafeHudPlacement.Edge
	local menu = screen:FindFirstChild("LeftMenuFrame")
	if menu ~= nil and menu:IsA("GuiObject") and menu.Visible then
		local y = menu.AbsolutePosition.Y - screen.AbsolutePosition.Y
		local h = menu.AbsoluteSize.Y
		if y < bottom and y + h > top then
			limit = math.max(limit, menu.AbsolutePosition.X - screen.AbsolutePosition.X + menu.AbsoluteSize.X + HUD_GAP)
		end
	end
	return limit
end

local function stackMetrics(): (number, number, number, number, number)
	return FACE_SIZE, STATS_H, 18, 10, 28
end

local function mobileOverhead(chrome: MobileChrome, showParty: boolean, showStatus: boolean): number
	local partyInset = if showParty then chrome.PartyH + chrome.Pad * 2 else 0
	local fixed = chrome.Pad * 2 + chrome.Face + chrome.Stats + chrome.Header
	local blocks = 4
	if showStatus then
		blocks += 1
		fixed += chrome.StatusH
	end
	local gaps = math.max(0, blocks - 1) * chrome.Gap
	return chrome.TitleH + 1 + partyInset + fixed + gaps
end

local function mobileCellWidth(width: number, pad: number, slotGap: number): number
	local inner = width - pad * 2
	if inner <= 0 then
		return 1
	end
	return math.clamp(math.floor((inner - slotGap * (SLOT_COLUMNS - 1)) / SLOT_COLUMNS), 1, DECK_CELL_MAX)
end

local function deckEmptyHeight(header: number): number
	return math.clamp(header * 2, 16, 36)
end

-- 칸이 보이도록, 화면 높이에 맞는 가장 느슨한 크기를 고릅니다.
local function chooseMobileChrome(
	maxH: number,
	width: number,
	showParty: boolean,
	showStatus: boolean,
	showGrid: boolean
): (MobileChrome, number)
	local rowsCount = math.ceil(SLOT_COUNT / SLOT_COLUMNS)
	local tightest = MOBILE_PRESETS[#MOBILE_PRESETS] :: MobileChrome
	local chosen = tightest
	local chosenHeight = maxH
	for _, preset in MOBILE_PRESETS do
		local overhead = mobileOverhead(preset, showParty, showStatus)
		if showGrid then
			local cellW = mobileCellWidth(width, preset.Pad, preset.SlotGap)
			local cellH = math.floor((maxH - overhead - preset.SlotGap * (rowsCount - 1)) / rowsCount)
			local cell = math.min(cellW, cellH)
			if cell >= MOBILE_CELL_TARGET then
				local gridH = rowsCount * cell + (rowsCount - 1) * preset.SlotGap
				return preset, math.min(maxH, overhead + gridH)
			end
			chosen = preset
			local fittedCell = math.max(1, math.min(cellW, cellH))
			local gridH = rowsCount * fittedCell + (rowsCount - 1) * preset.SlotGap
			chosenHeight = math.min(maxH, overhead + gridH)
		else
			local emptyH = deckEmptyHeight(preset.Header)
			if overhead + emptyH <= maxH then
				return preset, overhead + emptyH
			end
			chosen = preset
			chosenHeight = maxH
		end
	end
	return chosen, math.max(1, chosenHeight)
end

local function applyProfileStack(current: Ui, face: number, stats: number, header: number, gap: number)
	local body = current.Body
	local list = body:FindFirstChildOfClass("UIListLayout")
	if list ~= nil then
		list.Padding = UDim.new(0, gap)
	end
	local identity = body:FindFirstChild("Identity")
	if identity ~= nil and identity:IsA("GuiObject") then
		identity.Size = UDim2.new(1, 0, 0, face)
		local faceFrame = identity:FindFirstChild("Face")
		if faceFrame ~= nil and faceFrame:IsA("GuiObject") then
			faceFrame.Size = UDim2.fromOffset(face, face)
		end
		local nameBlock = identity:FindFirstChild("NameBlock")
		if nameBlock ~= nil and nameBlock:IsA("GuiObject") then
			nameBlock.Position = UDim2.fromOffset(face + 10, 0)
			nameBlock.Size = UDim2.new(1, -(face + 10), 0, face)
		end
	end
	local statsFrame = body:FindFirstChild("Stats")
	if statsFrame ~= nil and statsFrame:IsA("GuiObject") then
		statsFrame.Size = UDim2.new(1, 0, 0, stats)
	end
	local deckHeader = body:FindFirstChild("DeckHeader")
	if deckHeader ~= nil and deckHeader:IsA("GuiObject") then
		deckHeader.Size = UDim2.new(1, 0, 0, header)
	end
end

local function placeLevelBadge(level: TextLabel, cell: number)
	local sideInset = math.min(SLOT_CORNER, math.max(2, math.floor(cell * 0.16)))
	local badgeH = math.min(math.clamp(math.floor(cell * 0.32), 8, 18), math.max(8, cell - sideInset - 2))
	local stroke = level.Parent and level.Parent:FindFirstChildOfClass("UIStroke")
	local strokeInset = if stroke ~= nil then math.ceil(stroke.Thickness / 2) else 1
	level.AnchorPoint = Vector2.new(0.5, 1)
	level.Position = UDim2.new(0.5, 0, 1, -strokeInset)
	level.Size = UDim2.fromOffset(math.max(12, cell - sideInset * 2), badgeH)
	level.TextXAlignment = Enum.TextXAlignment.Center
	level.TextYAlignment = Enum.TextYAlignment.Center
	level.TextScaled = true
	level.TextWrapped = false
	local limit = level:FindFirstChildOfClass("UITextSizeConstraint")
	if limit == nil then
		limit = Instance.new("UITextSizeConstraint")
		limit.Parent = level
	end
	limit.MaxTextSize = math.clamp(math.floor(cell * 0.28), 8, 13)
	limit.MinTextSize = math.min(8, limit.MaxTextSize)
end

fitMobileProfile = function(current: Ui)
	if not mobileProfileLayout or mobileProfileWidth <= 0 then
		return
	end
	local showParty = current.Party.Visible
	local showStatus = current.ProfileStatus.Visible
	local showGrid = current.DeckGrid.Visible
	local maxH = if mobileProfileMaxH > 0 then mobileProfileMaxH else 320
	local chrome, height = chooseMobileChrome(maxH, mobileProfileWidth, showParty, showStatus, showGrid)
	mobileChrome = chrome
	current.ProfileScale.Scale = 1
	current.Profile.Position = UDim2.fromOffset(mobileProfileRight, mobileProfileTop)
	current.Profile.Size = UDim2.fromOffset(mobileProfileWidth, height)
end

local function layoutIdentityText(body: Instance, face: number)
	local identity = body:FindFirstChild("Identity")
	if identity == nil then
		return
	end
	local nameBlock = identity:FindFirstChild("NameBlock")
	if nameBlock == nil then
		return
	end
	local nameRowH = math.clamp(math.floor(face * 0.55), 12, 22)
	local captionH = face - nameRowH - 2
	if captionH > 14 then
		captionH = 14
	elseif captionH < 8 then
		captionH = 8
		nameRowH = math.max(12, face - captionH - 2)
	end
	local nameRow = nameBlock:FindFirstChild("NameRow")
	if nameRow ~= nil and nameRow:IsA("GuiObject") then
		nameRow.Size = UDim2.new(1, 0, 0, nameRowH)
		local username = nameRow:FindFirstChild("Username")
		if username ~= nil and username:IsA("TextLabel") then
			username.Size = UDim2.new(username.Size.X.Scale, username.Size.X.Offset, 0, nameRowH)
			username.TextSize = math.clamp(nameRowH - 2, 10, 16)
		end
		local you = nameRow:FindFirstChild("You")
		if you ~= nil and you:IsA("TextLabel") then
			you.Size = UDim2.fromOffset(you.Size.X.Offset, math.min(18, nameRowH))
		end
	end
	local caption = nameBlock:FindFirstChild("UserIdCaption")
	if caption ~= nil and caption:IsA("TextLabel") then
		caption.Size = UDim2.new(1, 0, 0, captionH)
		caption.TextSize = math.clamp(captionH - 1, 8, 12)
	end
end

local function layoutStatText(body: Instance, statsH: number)
	local stats = body:FindFirstChild("Stats")
	if stats == nil then
		return
	end
	local captionH = math.clamp(math.floor(statsH * 0.38), 8, 14)
	local topPad = math.max(1, math.floor(statsH * 0.06))
	for _, name in { "TierCell", "AuraCell" } do
		local cell = stats:FindFirstChild(name)
		if cell == nil then
			continue
		end
		local caption = cell:FindFirstChild("Caption")
		if caption ~= nil and caption:IsA("TextLabel") then
			caption.Position = UDim2.fromOffset(4, topPad)
			caption.Size = UDim2.new(1, -8, 0, captionH)
			caption.TextSize = math.clamp(captionH - 1, 8, 11)
		end
		local value = cell:FindFirstChild("Value")
		if value ~= nil and value:IsA("TextLabel") then
			local valueY = topPad + captionH
			local valueH = math.max(8, statsH - valueY - topPad)
			value.Position = UDim2.fromOffset(4, valueY)
			value.Size = UDim2.new(1, -8, 0, valueH)
			local limit = value:FindFirstChildOfClass("UITextSizeConstraint")
			if limit ~= nil then
				limit.MaxTextSize = math.clamp(valueH, 10, 22)
			end
		end
	end
end

local function layoutClosePadding(close: GuiButton, closeSize: number)
	local padding = close:FindFirstChildOfClass("UIPadding")
	if padding == nil then
		return
	end
	local inset = if closeSize <= 30 then 4 else 9
	local pad = UDim.new(0, inset)
	padding.PaddingTop = pad
	padding.PaddingBottom = pad
	padding.PaddingLeft = pad
	padding.PaddingRight = pad
end

layoutProfileContent = function(current: Ui, designW: number)
	local chrome = if mobileProfileLayout then mobileChrome else nil
	local pad = if chrome ~= nil then chrome.Pad else PROFILE_PAD
	local innerW = designW - pad * 2
	if innerW <= 0 then
		return
	end
	local titleH = if chrome ~= nil then chrome.TitleH else PROFILE_TITLE_H
	local partyH = if chrome ~= nil then chrome.PartyH else PARTY_H
	local closeSize = if chrome ~= nil then chrome.Close else 36
	local slotGap = if chrome ~= nil then chrome.SlotGap else SLOT_GAP
	local face: number, statsH: number, deckHeaderH: number, stackGap: number, statusH: number
	if chrome ~= nil then
		face = chrome.Face
		statsH = chrome.Stats
		deckHeaderH = chrome.Header
		stackGap = chrome.Gap
		statusH = chrome.StatusH
	else
		face, statsH, deckHeaderH, stackGap, statusH = stackMetrics()
	end
	current.Close.Size = UDim2.fromOffset(closeSize, closeSize)
	layoutClosePadding(current.Close, closeSize)
	current.ProfileTitle.Size = UDim2.new(1, -(pad + closeSize + 8), 0, titleH)
	current.ProfileTitle.TextSize = math.clamp(titleH - 8, 12, TEXT)
	local titleLine = current.Profile:FindFirstChild("TitleLine")
	if titleLine ~= nil and titleLine:IsA("GuiObject") then
		titleLine.Position = UDim2.fromOffset(0, titleH)
	end
	applyProfileStack(current, face, statsH, deckHeaderH, stackGap)
	layoutIdentityText(current.Body, face)
	layoutStatText(current.Body, statsH)
	current.DeckTitle.TextSize = math.clamp(deckHeaderH, 11, 13)
	current.DeckCount.TextSize = math.clamp(deckHeaderH - 1, 10, 12)
	current.Party.TextSize = if partyH <= 22 then 11 else 13
	local cellW = math.floor((innerW - slotGap * (SLOT_COLUMNS - 1)) / SLOT_COLUMNS)
	local rowsCount = math.ceil(SLOT_COUNT / SLOT_COLUMNS)
	local partyInset = if current.Party.Visible then partyH + pad * 2 else 0
	current.Party.Size = UDim2.new(1, -pad * 2, 0, partyH)
	current.Party.Position = UDim2.new(0, pad, 1, -pad)
	local body = current.Body
	local bodyPadding = body:FindFirstChildOfClass("UIPadding")
	if bodyPadding ~= nil then
		local bodyPad = UDim.new(0, pad)
		bodyPadding.PaddingTop = bodyPad
		bodyPadding.PaddingBottom = bodyPad
		bodyPadding.PaddingLeft = bodyPad
		bodyPadding.PaddingRight = bodyPad
	end
	body.Position = UDim2.fromOffset(0, titleH + 1)
	body.Size = UDim2.new(1, 0, 1, -(titleH + 1 + partyInset))
	local bodyH = math.max(0, current.Profile.Size.Y.Offset - (titleH + 1 + partyInset))
	local blocks = 3
	local fixed = pad * 2 + face + statsH + deckHeaderH
	local emptyH = deckEmptyHeight(deckHeaderH)
	if current.DeckEmpty.Visible then
		blocks += 1
		fixed += emptyH
		current.DeckEmpty.Size = UDim2.new(1, 0, 0, emptyH)
	elseif current.DeckGrid.Visible then
		blocks += 1
	end
	if current.ProfileStatus.Visible then
		blocks += 1
		fixed += statusH
		current.ProfileStatus.AutomaticSize = Enum.AutomaticSize.None
		current.ProfileStatus.Size = UDim2.new(1, 0, 0, statusH)
		current.ProfileStatus.TextWrapped = true
	end
	local gaps = math.max(0, blocks - 1) * stackGap
	if current.DeckGrid.Visible then
		local gridBudget = bodyH - fixed - gaps
		local cellH = math.floor((gridBudget - slotGap * (rowsCount - 1)) / rowsCount)
		-- 가로로만 키우면 칸이 커져 두 번째 줄이 잘립니다. 남은 높이와 함께 정사각형으로 맞춥니다.
		local cell = math.max(1, math.min(cellW, cellH))
		local gridW = SLOT_COLUMNS * cell + (SLOT_COLUMNS - 1) * slotGap
		local gridH = rowsCount * cell + (rowsCount - 1) * slotGap
		current.DeckGrid.Size = UDim2.fromOffset(gridW, gridH)
		for index, slot in current.Slots do
			local column = (index - 1) % SLOT_COLUMNS
			local row = math.floor((index - 1) / SLOT_COLUMNS)
			slot.Frame.Size = UDim2.fromOffset(cell, cell)
			slot.Frame.Position = UDim2.fromOffset(column * (cell + slotGap), row * (cell + slotGap))
			placeLevelBadge(slot.Level, cell)
		end
	else
		current.DeckGrid.Size = UDim2.new(1, 0, 0, 0)
	end
end

local function applyLayout()
	local current = ui
	if current == nil then
		return
	end
	local screen = current.Screen
	local size = screen.AbsoluteSize
	local settings = current.Settings
	if size.X < 50 or size.Y < 50 or settings.AbsoluteSize.X <= 0 then
		return
	end

	local scale = math.clamp(SafeHudPlacement.groupScale(size.X, size.Y), MIN_SCALE, MAX_SCALE)
	local m = metricsFor(scale)
	local origin = screen.AbsolutePosition
	local right = settings.AbsolutePosition.X + settings.AbsoluteSize.X - origin.X
	local barBottom = settings.AbsolutePosition.Y + settings.AbsoluteSize.Y
	local topBar = current.TopBar
	if topBar ~= nil and topBar.Visible then
		barBottom = math.max(barBottom, topBar.AbsolutePosition.Y + topBar.AbsoluteSize.Y)
	end
	local top = barBottom - origin.Y + math.round(TOP_GAP * scale)
	right = math.min(right, size.X - SafeHudPlacement.Edge)

	local listW = math.min(m.ListW, right - SafeHudPlacement.Edge)
	local listLeft = right - listW
	local gap = math.round(PANEL_GAP * scale)
	local profileW = math.round(PROFILE_W * scale)
	local sideLeft = listLeft - gap - profileW

	local bottom = bottomLimit(screen, sideLeft, right)
	local height = math.min(math.round(PANEL_H * scale), bottom - top)
	local sideFits = sideLeft >= leftLimit(screen, top, top + height)
	if not sideFits then
		bottom = bottomLimit(screen, listLeft, right)
		height = math.min(math.round(PANEL_H * scale), bottom - top)
	end
	height = math.max(height, math.min(math.round(MIN_PANEL_H * scale), size.Y - top - SafeHudPlacement.Edge))
	replaceMode = not sideFits

	local scaleChanged = metrics == nil or (metrics :: Metrics).Scale ~= scale or (metrics :: Metrics).ListW ~= listW
	m.ListW = listW
	metrics = m

	local list = current.List
	list.AnchorPoint = Vector2.new(1, 0)
	list.Position = UDim2.fromOffset(right, top)
	list.Size = UDim2.fromOffset(listW, height)

	current.Header.Size = UDim2.new(1, 0, 0, m.HeaderH)
	current.HeaderName.AnchorPoint = Vector2.new(0, 0.5)
	current.HeaderName.Position = UDim2.new(0, m.Pad, 0.5, 0)
	current.HeaderName.Size = UDim2.new(1, -(m.Pad * 2 + m.TierW + m.AuraW), 0.5, 0)
	current.HeaderNameLimit.MaxTextSize = m.TextSmall + 1
	current.HeaderTier.AnchorPoint = Vector2.new(1, 0.5)
	current.HeaderTier.Position = UDim2.new(1, -(m.Pad + m.AuraW), 0.5, 0)
	current.HeaderTier.Size = UDim2.new(0, m.TierW, 0.5, 0)
	current.HeaderTierLimit.MaxTextSize = m.TextSmall
	current.HeaderAura.AnchorPoint = Vector2.new(1, 0.5)
	current.HeaderAura.Position = UDim2.new(1, -m.Pad, 0.5, 0)
	current.HeaderAura.Size = UDim2.new(0, m.AuraW, 0.5, 0)
	current.HeaderAuraLimit.MaxTextSize = m.TextSmall
	current.SeparatorTier.Position = UDim2.new(1, -(m.Pad + m.AuraW + m.TierW), 0.25, 0)
	current.SeparatorTier.Size = UDim2.new(0, 1, 0.5, 0)
	current.SeparatorAura.Position = UDim2.new(1, -(m.Pad + m.AuraW), 0.25, 0)
	current.SeparatorAura.Size = UDim2.new(0, 1, 0.5, 0)
	current.HeaderLine.Position = UDim2.fromOffset(0, m.HeaderH)

	current.Rows.Position = UDim2.fromOffset(0, m.HeaderH + 1)
	current.Rows.Size = UDim2.new(1, 0, 1, -(m.HeaderH + 1 + m.FooterH))
	windowHeight = math.max(0, height - (m.HeaderH + 1 + m.FooterH))
	current.Footer.Size = UDim2.new(1, 0, 0, m.FooterH)
	current.Hint.TextSize = m.TextSmall

	local collapseTextSize = math.max(TEXT, m.Text)
	local collapseLabel = copy(KEYS.Collapse, "줄이기")
	local collapseW = math.max(
		COLLAPSE_W,
		math.round(COLLAPSE_W * scale),
		textWidth(collapseLabel, collapseTextSize, Enum.Font.GothamBold) + 20
	)
	collapseW = math.min(collapseW, math.max(COLLAPSE_W, listW - 12))
	local collapseH = math.max(COLLAPSE_H, math.round(COLLAPSE_H * scale))
	collapseH = math.min(collapseH, math.max(COLLAPSE_H, m.FooterH - 8))
	collapseW = math.max(1, math.round(collapseW * PLAYER_BUTTON_SCALE))
	collapseH = math.max(1, math.round(collapseH * PLAYER_BUTTON_SCALE))
	current.Collapse.Text = collapseLabel
	current.Collapse.TextSize = math.max(1, math.round(collapseTextSize * PLAYER_BUTTON_SCALE))
	current.Collapse.AnchorPoint = Vector2.new(1, 0.5)
	current.Collapse.Position = UDim2.new(1, -6, 0.5, 0)
	current.Collapse.Size = UDim2.fromOffset(collapseW, collapseH)

	local retryH = math.max(COLLAPSE_H, math.round(COLLAPSE_H * scale))
	retryH = math.min(retryH, math.max(COLLAPSE_H, m.FooterH - 8))
	local retryW = math.max(math.round(76 * scale), textWidth(current.Retry.Text, m.TextSmall, Enum.Font.GothamBold) + 16)
	retryW = math.min(retryW, math.max(44, listW - collapseW - 18))
	current.Retry.TextSize = m.TextSmall
	current.Retry.AnchorPoint = Vector2.new(0, 0.5)
	current.Retry.Position = UDim2.new(0, 6, 0.5, 0)
	current.Retry.Size = UDim2.fromOffset(retryW, retryH)

	anchorRight = right
	anchorTop = top
	placeToggle(scale)

	if scaleChanged then
		for _, row in rows do
			applyRowMetrics(row, m)
		end
	end

	local profile = current.Profile
	profile.AnchorPoint = Vector2.new(1, 0)
	-- 폰은 목록과 메뉴 사이 빈칸을 카드로 채우지 않습니다. PC와 같은 폭으로 두고, 높이가 모자라면 칸만 줄입니다.
	local mobileProfile = UserInputService.TouchEnabled and (size.X < 1200 or size.Y < 820)
	if mobileProfile then
		local menuEdge = leftLimit(screen, top, size.Y)
		local slotRight = listLeft - gap
		local slotW = slotRight - menuEdge
		local slotH = bottomLimit(screen, menuEdge, slotRight) - top
		local cardW = math.max(160, math.round(PROFILE_W * scale))
		local designW: number
		local designRight: number
		local designH: number
		if slotW >= 200 and slotH >= 220 then
			replaceMode = false
			designW = math.min(slotW, cardW)
			designRight = slotRight
			designH = slotH
		else
			replaceMode = true
			designW = math.min(listW, cardW)
			designRight = right
			designH = height
		end
		mobileProfileLayout = true
		mobileProfileTop = top
		mobileProfileRight = designRight
		mobileProfileWidth = designW
		mobileProfileMaxH = math.max(160, designH)
		fitMobileProfile(current)
		layoutProfileContent(current, designW)
	else
		mobileProfileLayout = false
		mobileProfileMaxH = 0
		mobileChrome = nil
		local profileScale = scale
		current.ProfileScale.Scale = profileScale
		local designW: number
		if replaceMode then
			designW = listW / profileScale
			profile.Position = UDim2.fromOffset(right, top)
		else
			designW = PROFILE_W
			profile.Position = UDim2.fromOffset(listLeft - gap, top)
		end
		profile.Size = UDim2.fromOffset(designW, height / profileScale)
		layoutProfileContent(current, designW)
	end

	if press ~= nil and (press :: Press).Dragging then
		pendingOrder = true
	else
		renderList()
	end
	refreshVisibility()
end

-- 생성 -----------------------------------------------------------------

local function applyStaticCopy()
	local current = ui
	if current == nil then
		return
	end
	current.HeaderTier.Text = copy(KEYS.TowerTier, "TowerTier")
	current.HeaderAura.Text = copy(KEYS.AuraPower, "AuraPower")
	current.Retry.Text = copy(KEYS.Retry, "다시 시도")
	current.Collapse.Text = copy(KEYS.Collapse, "줄이기")
	current.ProfileTitle.Text = copy(KEYS.ProfileTitle, "플레이어 프로필")
	current.UserIdCaption.Text = copy(KEYS.UserId, "유저ID")
	current.TierCaption.Text = copy(KEYS.TowerTier, "TowerTier")
	current.AuraCaption.Text = copy(KEYS.AuraPower, "AuraPower")
	current.DeckTitle.Text = copy(KEYS.DeckTitle, "레이드 덱")
	current.You.Text = copy(KEYS.You, "나")
	applyHeaderCount()
	applyFooter()
	renderProfile()
end

local function buildPanel(name: string, parent: Instance): Frame
	local panel = newFrame(name, parent)
	panel.Active = true
	panel.BackgroundColor3 = HUD.Tray
	panel.BackgroundTransparency = 0.04
	panel.ClipsDescendants = true
	panel.Visible = false
	panel.ZIndex = 5
	addCorner(panel, PANEL_CORNER)
	addStroke(panel, HUD.TrayStroke, 1.5, 0)
	return panel
end

local function buildFallbackFace(parent: Instance): Frame
	local holder = newFrame("Fallback", parent)
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.Size = UDim2.new(1, -2, 1, -2)
	holder.ClipsDescendants = true
	addCorner(holder, FACE_CORNER - 1)
	local head = newFrame("Head", holder)
	head.BackgroundTransparency = 0
	head.BackgroundColor3 = HUD.TrayStroke
	head.AnchorPoint = Vector2.new(0.5, 0)
	head.Position = UDim2.fromScale(0.5, 0.18)
	head.Size = UDim2.fromScale(0.4, 0.4)
	addCorner(head, 100)
	local body = newFrame("Body", holder)
	body.BackgroundTransparency = 0
	body.BackgroundColor3 = HUD.TrayStroke
	body.AnchorPoint = Vector2.new(0.5, 0)
	body.Position = UDim2.fromScale(0.5, 0.64)
	body.Size = UDim2.fromScale(0.72, 0.5)
	addCorner(body, 100)
	return holder
end

local function buildProfile(screen: ScreenGui): (Frame, UIScale, { [string]: Instance }, { Slot })
	local profile = buildPanel(PROFILE_NAME, screen)
	local scale = Instance.new("UIScale")
	scale.Parent = profile
	local refs: { [string]: Instance } = {}

	local title = newLabel("Title", profile, Enum.Font.GothamBold, TEXT, HUD.Text)
	title.Position = UDim2.fromOffset(PROFILE_PAD + 2, 0)
	title.Size = UDim2.new(1, -(PROFILE_PAD + 50), 0, PROFILE_TITLE_H)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextTruncate = Enum.TextTruncate.AtEnd
	refs.Title = title

	local close = Instance.new("ImageButton")
	close.Name = "CloseButton"
	close.AnchorPoint = Vector2.new(1, 0)
	close.Position = UDim2.new(1, -4, 0, 2)
	close.Size = UDim2.fromOffset(36, 36)
	close.BackgroundTransparency = 1
	close.ScaleType = Enum.ScaleType.Fit
	close.Selectable = true
	close.Parent = profile
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 9)
	padding.PaddingBottom = UDim.new(0, 9)
	padding.PaddingLeft = UDim.new(0, 9)
	padding.PaddingRight = UDim.new(0, 9)
	padding.Parent = close
	if not ItemIconUtil.apply(close, UIIconIds.Close) then
		close.Image = ""
		local glyph = newLabel("Glyph", close, Enum.Font.GothamBold, 16, HUD.Text)
		glyph.Size = UDim2.fromScale(1, 1)
		glyph.Text = "X"
	end
	refs.Close = close

	local line = newFrame("TitleLine", profile)
	line.BackgroundTransparency = 0
	line.BackgroundColor3 = HUD.TrayStroke
	line.Position = UDim2.fromOffset(0, PROFILE_TITLE_H)
	line.Size = UDim2.new(1, 0, 0, 1)

	local body = Instance.new("ScrollingFrame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.BorderSizePixel = 0
	body.Position = UDim2.fromOffset(0, PROFILE_TITLE_H + 1)
	body.Size = UDim2.new(1, 0, 1, -(PROFILE_TITLE_H + 1))
	body.ScrollBarThickness = 0
	body.ScrollingEnabled = false
	body.ScrollingDirection = Enum.ScrollingDirection.Y
	body.CanvasSize = UDim2.fromScale(1, 1)
	body.AutomaticCanvasSize = Enum.AutomaticSize.None
	body.Selectable = false
	body.Parent = profile
	refs.Body = body
	local bodyPadding = Instance.new("UIPadding")
	bodyPadding.PaddingTop = UDim.new(0, PROFILE_PAD)
	bodyPadding.PaddingBottom = UDim.new(0, PROFILE_PAD)
	bodyPadding.PaddingLeft = UDim.new(0, PROFILE_PAD)
	bodyPadding.PaddingRight = UDim.new(0, PROFILE_PAD)
	bodyPadding.Parent = body
	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.Padding = UDim.new(0, 10)
	layout.Parent = body

	-- 얼굴·사용자명
	local identity = newFrame("Identity", body)
	identity.LayoutOrder = 1
	identity.Size = UDim2.new(1, 0, 0, FACE_SIZE)
	identity.AutomaticSize = Enum.AutomaticSize.None
	local face = newFrame("Face", identity)
	face.BackgroundTransparency = 0
	face.BackgroundColor3 = HUD.Card
	face.Size = UDim2.fromOffset(FACE_SIZE, FACE_SIZE)
	face.ClipsDescendants = true
	addCorner(face, FACE_CORNER)
	local faceStroke = addStroke(face, HUD.TrayStroke, 1, 0)
	faceStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	local faceImage = Instance.new("ImageLabel")
	faceImage.Name = "Image"
	faceImage.BackgroundTransparency = 1
	faceImage.AnchorPoint = Vector2.new(0.5, 0.5)
	faceImage.Position = UDim2.fromScale(0.5, 0.5)
	faceImage.Size = UDim2.new(1, -2, 1, -2)
	faceImage.ScaleType = Enum.ScaleType.Crop
	faceImage.ZIndex = 1
	faceImage.Visible = false
	faceImage.Parent = face
	addCorner(faceImage, FACE_CORNER - 1)
	refs.FaceImage = faceImage
	refs.FaceFallback = buildFallbackFace(face)

	local nameBlock = newFrame("NameBlock", identity)
	nameBlock.Position = UDim2.fromOffset(FACE_SIZE + 10, 0)
	nameBlock.Size = UDim2.new(1, -(FACE_SIZE + 10), 0, FACE_SIZE)
	nameBlock.AutomaticSize = Enum.AutomaticSize.None
	local nameLayout = Instance.new("UIListLayout")
	nameLayout.SortOrder = Enum.SortOrder.LayoutOrder
	nameLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	nameLayout.Padding = UDim.new(0, 2)
	nameLayout.Parent = nameBlock
	local nameRow = newFrame("NameRow", nameBlock)
	nameRow.LayoutOrder = 1
	nameRow.Size = UDim2.new(1, 0, 0, 22)
	local username = newLabel("Username", nameRow, Enum.Font.GothamBold, 16, HUD.Text)
	username.Size = UDim2.new(1, 0, 1, 0)
	username.TextTruncate = Enum.TextTruncate.AtEnd
	username.TextXAlignment = Enum.TextXAlignment.Left
	refs.Username = username
	local you = newLabel("You", nameRow, Enum.Font.GothamBold, 12, HUD.EnergyEmpty)
	you.AnchorPoint = Vector2.new(1, 0.5)
	you.Position = UDim2.new(1, 0, 0.5, 0)
	you.Size = UDim2.fromOffset(0, 18)
	you.AutomaticSize = Enum.AutomaticSize.X
	you.BackgroundColor3 = HUD.Cost
	you.BackgroundTransparency = 0
	you.TextXAlignment = Enum.TextXAlignment.Center
	you.Visible = false
	local youPadding = Instance.new("UIPadding")
	youPadding.PaddingLeft = UDim.new(0, 6)
	youPadding.PaddingRight = UDim.new(0, 6)
	youPadding.Parent = you
	addCorner(you, 4)
	refs.You = you
	local caption = newLabel("UserIdCaption", nameBlock, Enum.Font.Gotham, TEXT_SMALL, HUD.TextMuted)
	caption.LayoutOrder = 2
	caption.Size = UDim2.new(1, 0, 0, 14)
	caption.TextXAlignment = Enum.TextXAlignment.Left
	refs.UserIdCaption = caption

	-- TowerTier · AuraPower
	local stats = newFrame("Stats", body)
	stats.LayoutOrder = 2
	stats.BackgroundTransparency = 0
	stats.BackgroundColor3 = HUD.Card
	stats.Size = UDim2.new(1, 0, 0, STATS_H)
	addCorner(stats, 8)
	local divider = newFrame("Divider", stats)
	divider.BackgroundTransparency = 0
	divider.BackgroundColor3 = HUD.TrayStroke
	divider.AnchorPoint = Vector2.new(0.5, 0.5)
	divider.Position = UDim2.fromScale(0.5, 0.5)
	divider.Size = UDim2.new(0, 1, 0.6, 0)
	local cells: { { Key: string, X: number, Color: Color3 } } = {
		{ Key = "Tier", X = 0, Color = HUD.Text },
		{ Key = "Aura", X = 0.5, Color = HUD.Cost },
	}
	for _, info in cells do
		local key = info.Key
		local color = info.Color
		local cell = newFrame(`{key}Cell`, stats)
		cell.Position = UDim2.fromScale(info.X, 0)
		cell.Size = UDim2.fromScale(0.5, 1)
		local cellCaption = newLabel("Caption", cell, Enum.Font.GothamMedium, 11, HUD.TextMuted)
		cellCaption.Position = UDim2.fromOffset(4, 6)
		cellCaption.Size = UDim2.new(1, -8, 0, 14)
		cellCaption.TextTruncate = Enum.TextTruncate.AtEnd
		local value = newLabel("Value", cell, Enum.Font.GothamBlack, 22, color)
		value.Position = UDim2.fromOffset(4, 22)
		value.Size = UDim2.new(1, -8, 0, 28)
		addSizeLimit(value, 22)
		refs[`{key}Caption`] = cellCaption
		refs[`{key}Value`] = value
	end

	local deckHeader = newFrame("DeckHeader", body)
	deckHeader.LayoutOrder = 3
	deckHeader.Size = UDim2.new(1, 0, 0, 18)
	local deckTitle = newLabel("Title", deckHeader, Enum.Font.GothamBold, 13, HUD.Text)
	deckTitle.Size = UDim2.new(0.7, 0, 1, 0)
	deckTitle.TextXAlignment = Enum.TextXAlignment.Left
	deckTitle.TextTruncate = Enum.TextTruncate.AtEnd
	refs.DeckTitle = deckTitle
	local deckCount = newLabel("Count", deckHeader, Enum.Font.GothamMedium, TEXT_SMALL, HUD.TextMuted)
	deckCount.AnchorPoint = Vector2.new(1, 0)
	deckCount.Position = UDim2.fromScale(1, 0)
	deckCount.Size = UDim2.new(0.3, 0, 1, 0)
	deckCount.TextXAlignment = Enum.TextXAlignment.Right
	refs.DeckCount = deckCount

	local deckEmpty = newLabel("DeckEmpty", body, Enum.Font.GothamMedium, TEXT_SMALL, HUD.TextMuted)
	deckEmpty.LayoutOrder = 4
	deckEmpty.Size = UDim2.new(1, 0, 0, 0)
	deckEmpty.TextWrapped = true
	deckEmpty.TextXAlignment = Enum.TextXAlignment.Left
	deckEmpty.TextYAlignment = Enum.TextYAlignment.Center
	deckEmpty.Visible = false
	refs.DeckEmpty = deckEmpty

	local grid = newFrame("DeckGrid", body)
	grid.LayoutOrder = 4
	refs.DeckGrid = grid
	local slots: { Slot } = {}
	for index = 1, SLOT_COUNT do
		local frame = newFrame(`Slot{index}`, grid)
		frame.BackgroundTransparency = 0
		frame.BackgroundColor3 = HUD.CardEmpty
		frame.ClipsDescendants = true
		addCorner(frame, SLOT_CORNER)
		local stroke = addStroke(frame, HUD.TrayStroke, 1.5, 0.45)
		local icon = Instance.new("ImageLabel")
		icon.Name = "Icon"
		icon.BackgroundTransparency = 1
		icon.AnchorPoint = Vector2.new(0.5, 0.5)
		icon.Position = UDim2.fromScale(0.5, 0.5)
		icon.Size = UDim2.new(1, -2, 1, -2)
		icon.ScaleType = Enum.ScaleType.Crop
		icon.Visible = false
		icon.ZIndex = 1
		icon.Parent = frame
		addCorner(icon, SLOT_CORNER - 1)
		local level = newLabel("Level", frame, Enum.Font.GothamBold, 11, HUD.Text)
		level.AnchorPoint = Vector2.new(0.5, 1)
		level.Position = UDim2.new(0.5, 0, 1, -1)
		level.Size = UDim2.fromOffset(40, 14)
		level.BackgroundTransparency = 0.35
		level.BackgroundColor3 = HUD.Tray
		level.TextXAlignment = Enum.TextXAlignment.Center
		level.TextYAlignment = Enum.TextYAlignment.Center
		level.Visible = false
		level.ZIndex = 3
		addCorner(level, 4)
		local empty = newLabel("Empty", frame, Enum.Font.GothamBold, 14, HUD.TextMuted)
		empty.Size = UDim2.fromScale(1, 1)
		empty.Text = ""
		table.insert(slots, {
			Frame = frame,
			Stroke = stroke,
			Icon = icon,
			Level = level,
			Empty = empty,
			Signature = "",
		})
	end

	local status = newLabel("Status", body, Enum.Font.GothamMedium, TEXT_SMALL, HUD.TextMuted)
	status.LayoutOrder = 5
	status.Size = UDim2.new(1, 0, 0, 0)
	status.AutomaticSize = Enum.AutomaticSize.Y
	status.TextWrapped = true
	status.Visible = false
	refs.ProfileStatus = status

	-- 초대할 수 있을 때만 Active 입니다. 마우스와 터치 모두 Activated 로 받습니다.
	local party = Instance.new("TextButton")
	party.Name = "PartyInvite"
	party.AnchorPoint = Vector2.new(0, 1)
	party.Position = UDim2.new(0, PROFILE_PAD, 1, -PROFILE_PAD)
	party.ZIndex = 6
	party.AutoLocalize = false
	party.AutoButtonColor = false
	party.Font = Enum.Font.GothamBold
	party.TextSize = 13
	party.Text = ""
	party.TextTruncate = Enum.TextTruncate.AtEnd
	party.BackgroundColor3 = HUD.Card
	party.BackgroundTransparency = 0.35
	party.BorderSizePixel = 0
	party.Size = UDim2.new(1, -PROFILE_PAD * 2, 0, PARTY_H)
	party.Active = false
	party.Selectable = false
	party.Parent = profile
	addCorner(party, 8)
	addStroke(party, HUD.TrayStroke, 1, 0.5)
	party.Activated:Connect(onPartyInvite)
	refs.Party = party

	return profile, scale, refs, slots
end

local function buildList(screen: ScreenGui): (Frame, { [string]: Instance })
	local list = buildPanel(LIST_NAME, screen)
	local refs: { [string]: Instance } = {}

	local header = newFrame("Header", list)
	fillOuterCorners(header, "Top")
	refs.Header = header
	local headerName = newLabel("Players", header, Enum.Font.GothamBold, TEXT_SMALL, HUD.Text)
	headerName.TextXAlignment = Enum.TextXAlignment.Left
	refs.HeaderName = headerName
	refs.HeaderNameLimit = addSizeLimit(headerName, TEXT_SMALL)
	local headerTier = newLabel("TowerTier", header, Enum.Font.GothamBold, TEXT_SMALL, HUD.TextMuted)
	refs.HeaderTier = headerTier
	refs.HeaderTierLimit = addSizeLimit(headerTier, TEXT_SMALL)
	local headerAura = newLabel("AuraPower", header, Enum.Font.GothamBold, TEXT_SMALL, HUD.TextMuted)
	headerAura.TextXAlignment = Enum.TextXAlignment.Right
	refs.HeaderAura = headerAura
	refs.HeaderAuraLimit = addSizeLimit(headerAura, TEXT_SMALL)
	for _, name in { "SeparatorTier", "SeparatorAura" } do
		local separator = newFrame(name, header)
		separator.BackgroundTransparency = 0.3
		separator.BackgroundColor3 = HUD.TrayStroke
		refs[name] = separator
	end
	local headerLine = newFrame("HeaderLine", list)
	headerLine.BackgroundTransparency = 0
	headerLine.BackgroundColor3 = HUD.TrayStroke
	headerLine.Size = UDim2.new(1, 0, 0, 1)
	refs.HeaderLine = headerLine

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Rows"
	scroll.Active = true
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.ScrollBarThickness = 0
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ElasticBehavior = Enum.ElasticBehavior.Never
	scroll.CanvasSize = UDim2.new()
	scroll.Selectable = false
	scroll.SelectionGroup = true
	scroll.Parent = list
	refs.Rows = scroll

	local footer = newFrame("Footer", list)
	footer.AnchorPoint = Vector2.new(0, 1)
	footer.Position = UDim2.fromScale(0, 1)
	fillOuterCorners(footer, "Bottom")
	refs.Footer = footer
	local hint = newLabel("Hint", footer, Enum.Font.GothamMedium, TEXT_SMALL, HUD.TextMuted)
	hint.Size = UDim2.new(1, -8, 1, 0)
	hint.Position = UDim2.fromOffset(8, 0)
	hint.TextXAlignment = Enum.TextXAlignment.Left
	hint.TextTruncate = Enum.TextTruncate.AtEnd
	refs.Hint = hint
	local retry = Instance.new("TextButton")
	retry.Name = "Retry"
	retry.AutoLocalize = false
	retry.AnchorPoint = Vector2.new(0, 0.5)
	retry.Position = UDim2.new(0, 6, 0.5, 0)
	retry.BackgroundColor3 = HUD.CardSelected
	retry.BorderSizePixel = 0
	retry.Font = Enum.Font.GothamBold
	retry.TextColor3 = HUD.Tray
	retry.Visible = false
	retry.Parent = footer
	addCorner(retry, 6)
	refs.Retry = retry

	local collapse = Instance.new("TextButton")
	collapse.Name = "Collapse"
	collapse.AutoLocalize = false
	collapse.AutoButtonColor = false
	collapse.AnchorPoint = Vector2.new(1, 0.5)
	collapse.Position = UDim2.new(1, -6, 0.5, 0)
	collapse.Size = UDim2.fromOffset(
		math.max(1, math.round(COLLAPSE_W * PLAYER_BUTTON_SCALE)),
		math.max(1, math.round(COLLAPSE_H * PLAYER_BUTTON_SCALE))
	)
	collapse.BackgroundColor3 = HUD.Card
	collapse.BorderSizePixel = 0
	collapse.Font = Enum.Font.GothamBold
	collapse.TextSize = math.max(1, math.round(TEXT * PLAYER_BUTTON_SCALE))
	collapse.TextColor3 = HUD.Text
	collapse.Text = "줄이기"
	collapse.Active = true
	collapse.Selectable = true
	collapse.ZIndex = 2
	collapse.Parent = footer
	addCorner(collapse, math.max(1, math.round(8 * PLAYER_BUTTON_SCALE)))
	bindSelectionStroke(collapse, addStroke(collapse, HUD.TrayStroke, 1.5, 0))
	refs.Collapse = collapse

	return list, refs
end

local function buildToggle(parent: Instance): TextButton
	local button = Instance.new("TextButton")
	button.Name = TOGGLE_NAME
	button.AutoLocalize = false
	button.AutoButtonColor = false
	button.Font = Enum.Font.GothamBold
	button.TextSize = math.max(1, math.round(TEXT * PLAYER_BUTTON_SCALE * TOGGLE_TEXT_SCALE))
	button.TextColor3 = HUD.Text
	button.Text = "Players 0/50"
	button.BackgroundColor3 = HUD.Tray
	button.BackgroundTransparency = 0.04
	button.BorderSizePixel = 0
	button.Active = true
	button.Selectable = false
	button.Visible = false
	button.ZIndex = 5
	button.Parent = parent
	addCorner(button, math.max(1, math.round(PANEL_CORNER * PLAYER_BUTTON_SCALE)))
	bindSelectionStroke(button, addStroke(button, HUD.TrayStroke, 1.5, 0))
	return button
end

local function disconnectAll(list: { RBXScriptConnection })
	for _, connection in list do
		connection:Disconnect()
	end
	table.clear(list)
end

local function teardownUi()
	cancelPress()
	if chrome.Expanded then
		rememberScroll()
	end
	unbindClose()
	disconnectAll(uiConnections)
	local current = ui
	ui = nil
	metrics = nil
	uiGeneration += 1
	table.clear(rows)
	table.clear(order)
	profileUserId = nil
	inviteToken += 1
	inviteBusy = false
	inviteView = nil
	if current ~= nil then
		local selected = GuiService.SelectedObject
		if selected == current.Toggle or isInside(selected, current.List) or isInside(selected, current.Profile) then
			GuiService.SelectedObject = nil
		end
		current.Toggle:Destroy()
		current.List:Destroy()
		current.Profile:Destroy()
	end
end

local function setupUi(screen: ScreenGui): boolean
	local settings = screen:FindFirstChild("SettingsButton", true)
	if settings == nil or not settings:IsA("GuiObject") then
		warn("[LobbyPlayerListUIController] SettingsButton 을 찾지 못했습니다.")
		return false
	end
	local topBarInstance = screen:FindFirstChild("TopBar")
	local topBar = if topBarInstance ~= nil and topBarInstance:IsA("GuiObject") then topBarInstance else nil

	-- 이전 초기화가 남긴 UI 가 있으면 지우고 다시 만듭니다.
	for _, child in screen:GetChildren() do
		if child.Name == LIST_NAME or child.Name == PROFILE_NAME or child.Name == TOGGLE_NAME then
			child:Destroy()
		end
	end

	local list, listRefs = buildList(screen)
	local toggle = buildToggle(screen)
	local profile, profileScale, profileRefs, slots = buildProfile(screen)

	local current: Ui = {
		Screen = screen,
		Settings = settings,
		TopBar = topBar,
		List = list,
		Header = listRefs.Header :: Frame,
		HeaderName = listRefs.HeaderName :: TextLabel,
		HeaderTier = listRefs.HeaderTier :: TextLabel,
		HeaderAura = listRefs.HeaderAura :: TextLabel,
		HeaderNameLimit = listRefs.HeaderNameLimit :: UITextSizeConstraint,
		HeaderTierLimit = listRefs.HeaderTierLimit :: UITextSizeConstraint,
		HeaderAuraLimit = listRefs.HeaderAuraLimit :: UITextSizeConstraint,
		HeaderLine = listRefs.HeaderLine :: Frame,
		SeparatorTier = listRefs.SeparatorTier :: Frame,
		SeparatorAura = listRefs.SeparatorAura :: Frame,
		Rows = listRefs.Rows :: ScrollingFrame,
		Footer = listRefs.Footer :: Frame,
		Hint = listRefs.Hint :: TextLabel,
		Retry = listRefs.Retry :: TextButton,
		Collapse = listRefs.Collapse :: TextButton,
		Toggle = toggle,
		Profile = profile,
		ProfileScale = profileScale,
		ProfileTitle = profileRefs.Title :: TextLabel,
		Close = profileRefs.Close :: GuiButton,
		Body = profileRefs.Body :: ScrollingFrame,
		FaceImage = profileRefs.FaceImage :: ImageLabel,
		FaceFallback = profileRefs.FaceFallback :: Frame,
		Username = profileRefs.Username :: TextLabel,
		UserIdCaption = profileRefs.UserIdCaption :: TextLabel,
		TierCaption = profileRefs.TierCaption :: TextLabel,
		TierValue = profileRefs.TierValue :: TextLabel,
		AuraCaption = profileRefs.AuraCaption :: TextLabel,
		AuraValue = profileRefs.AuraValue :: TextLabel,
		DeckTitle = profileRefs.DeckTitle :: TextLabel,
		DeckCount = profileRefs.DeckCount :: TextLabel,
		DeckEmpty = profileRefs.DeckEmpty :: TextLabel,
		DeckGrid = profileRefs.DeckGrid :: Frame,
		Slots = slots,
		ProfileStatus = profileRefs.ProfileStatus :: TextLabel,
		You = profileRefs.You :: TextLabel,
		Party = profileRefs.Party :: TextButton,
	}
	ui = current
	uiGeneration += 1

	table.insert(
		uiConnections,
		current.Rows.InputBegan:Connect(function(input)
			beginPress(input, nil)
		end)
	)
	table.insert(
		uiConnections,
		current.Retry.Activated:Connect(function()
			LobbyPlayerDirectoryController.retry()
		end)
	)
	table.insert(uiConnections, current.Toggle.Activated:Connect(expandList))
	table.insert(uiConnections, current.Collapse.Activated:Connect(collapseList))
	table.insert(uiConnections, current.Close.Activated:Connect(closeProfile))
	table.insert(
		uiConnections,
		screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			cancelPress()
			applyLayout()
		end)
	)
	for _, source in { settings, topBar } do
		if source ~= nil then
			table.insert(uiConnections, source:GetPropertyChangedSignal("AbsolutePosition"):Connect(applyLayout))
			table.insert(uiConnections, source:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyLayout))
		end
	end
	for _, name in { "MainDeckUI", "Aura", "Shift", "LeftMenuFrame" } do
		local object = screen:FindFirstChild(name)
		if object ~= nil and object:IsA("GuiObject") then
			table.insert(uiConnections, object:GetPropertyChangedSignal("AbsolutePosition"):Connect(applyLayout))
		end
	end
	table.insert(
		uiConnections,
		screen.AncestryChanged:Connect(function()
			if screen.Parent ~= nil or not alive then
				return
			end
			-- MainDeckScreenGui 가 교체되면 새 화면에 다시 붙입니다.
			teardownUi()
			task.defer(function()
				if alive and ui == nil then
					LobbyPlayerListUIController.attach()
				end
			end)
		end)
	)

	applyStaticCopy()
	applyLayout()
	if chrome.Expanded then
		restoreScroll()
	end
	task.delay(1, function()
		if ui == current then
			applyLayout()
		end
	end)
	return true
end

local function hideCorePlayerList()
	task.spawn(function()
		for attempt = 1, CORE_GUI_ATTEMPTS do
			if not alive then
				return
			end
			local ok, previous = pcall(function()
				return StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.PlayerList)
			end)
			local setOk = ok and pcall(function()
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)
			end)
			if setOk then
				if corePlayerListPrevious == nil then
					corePlayerListPrevious = previous
				end
				return
			end
			task.wait(0.5 * attempt)
		end
		warn("[LobbyPlayerListUIController] 기본 플레이어 목록을 끄지 못했습니다.")
	end)
end

local function restoreCorePlayerList()
	local previous = corePlayerListPrevious
	corePlayerListPrevious = nil
	if previous == nil then
		return
	end
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, previous)
	end)
end

local function onViewChanged(nextView: View)
	local previous = currentView
	currentView = nextView
	chrome = LobbyPlayerListChrome.onDirectoryUpdate(chrome)
	if ui == nil then
		return
	end

	local active = press
	if active ~= nil and active.Dragging then
		local removed = false
		for userId in rows do
			if nextView.ByUserId[userId] == nil then
				removed = true
				break
			end
		end
		if removed then
			renderList()
		else
			updateRowsInPlace()
			pendingOrder = true
			for _, row in rows do
				applyRowSelection(row, row.UserId == nextView.SelectedUserId)
			end
			applyHeaderCount()
			applyFooter()
		end
	else
		renderList()
	end

	renderProfile()
	if nextView.SelectedUserId ~= nil and nextView.SelectedUserId ~= previous.SelectedUserId then
		local row = rows[nextView.SelectedUserId]
		if row ~= nil then
			ensureRowVisible(row)
		end
	end
end

-- 다른 화면·설정·구슬 상세가 목록을 숨기는 동안에는 월드 선택으로 프로필을 열지 않습니다.
function LobbyPlayerListUIController.canOpenProfile(): boolean
	if not alive or ui == nil then
		return false
	end
	return not isBlocked()
end

-- 캐릭터 선택으로 기존 프로필을 엽니다. 접힌 목록은 프로필이 펼쳐진 상태에서만 보이므로 먼저 펼칩니다.
function LobbyPlayerListUIController.openProfileFor(userId: number): boolean
	if typeof(userId) ~= "number" or userId ~= userId or userId <= 0 or userId ~= math.floor(userId) then
		return false
	end
	local localPlayer = Players.LocalPlayer
	if localPlayer ~= nil and localPlayer.UserId == userId then
		return false
	end
	if not LobbyPlayerListUIController.canOpenProfile() then
		return false
	end
	if LobbyPlayerDirectoryController.getView().ByUserId[userId] == nil then
		return false
	end

	blocked = isBlocked()
	if blocked then
		return false
	end
	if not chrome.Expanded then
		expandList()
	end
	if not chrome.Expanded or isBlocked() then
		return false
	end

	local selected = LobbyPlayerDirectoryController.getView().SelectedUserId
	if selected == userId and chrome.ProfileOpen then
		return true
	end
	-- 선택은 남아 있는데 패널이 닫혀 있으면 select 가 같은 UserId 를 무시합니다. 한 번 지우고 다시 고릅니다.
	if selected == userId then
		LobbyPlayerDirectoryController.clearSelection()
	end
	LobbyPlayerDirectoryController.select(userId)
	return LobbyPlayerDirectoryController.getView().SelectedUserId == userId
end

-- MainDeckScreenGui 를 찾아 UI 를 붙입니다. 실패하면 제한된 횟수만 다시 시도합니다.
function LobbyPlayerListUIController.attach()
	task.spawn(function()
		for attempt = 1, SETUP_ATTEMPTS do
			if not alive or ui ~= nil then
				return
			end
			local player = Players.LocalPlayer
			local playerGui = if player ~= nil then player:WaitForChild("PlayerGui", SCREEN_WAIT_SECONDS) else nil
			local screen = if playerGui ~= nil then playerGui:WaitForChild(SCREEN_GUI_NAME, SCREEN_WAIT_SECONDS) else nil
			if not alive or ui ~= nil then
				return
			end
			if screen ~= nil and screen:IsA("ScreenGui") and setupUi(screen) then
				return
			end
			task.wait(attempt)
		end
		warn(`[LobbyPlayerListUIController] {SCREEN_GUI_NAME} 에 유저리스트를 붙이지 못했습니다.`)
	end)
end

function LobbyPlayerListUIController.destroy()
	if not isInitialized then
		return
	end
	isInitialized = false
	alive = false
	faceSweepToken += 1
	faceCache:destroy()
	chrome = LobbyPlayerListChrome.create()
	savedAnchorUserId = nil
	savedAnchorOffset = 0
	teardownUi()
	disconnectAll(connections)
	for _, cleanup in cleanups do
		cleanup()
	end
	table.clear(cleanups)
	restoreCorePlayerList()
end

function LobbyPlayerListUIController.init()
	if isInitialized then
		return
	end
	isInitialized = true
	alive = true
	chrome = LobbyPlayerListChrome.create()
	savedAnchorUserId = nil
	savedAnchorOffset = 0
	faceSweepToken += 1
	local sweepToken = faceSweepToken
	task.spawn(function()
		while faceSweepToken == sweepToken do
			task.wait(FACE_SWEEP_SECONDS)
			if faceSweepToken == sweepToken then
				faceCache:sweep()
			end
		end
	end)

	LobbyPlayerDirectoryController.init()
	currentView = LobbyPlayerDirectoryController.getView()
	table.insert(cleanups, LobbyPlayerDirectoryController.onChanged(onViewChanged))
	table.insert(cleanups, GuiController.onChanged(function()
		refreshVisibility()
	end))
	table.insert(cleanups, LobbyHudController.onOrbDetailChanged(function()
		refreshVisibility()
	end))
	table.insert(cleanups, RaidPartyUIController.onStateChanged(function()
		local userId = profileUserId
		if alive and userId ~= nil then
			refreshInviteStatus(userId)
		end
	end))

	table.insert(connections, UserInputService.InputChanged:Connect(onInputChanged))
	table.insert(connections, UserInputService.InputEnded:Connect(onInputEnded))
	table.insert(connections, UserInputService.WindowFocusReleased:Connect(cancelPress))
	table.insert(
		connections,
		GuiService:GetPropertyChangedSignal("SelectedObject"):Connect(function()
			local selected = GuiService.SelectedObject
			local current = ui
			if selected == nil or current == nil or selected.Parent ~= current.Rows then
				return
			end
			for _, row in rows do
				if row.Button == selected then
					ensureRowVisible(row)
					return
				end
			end
		end)
	)
	task.spawn(function()
		while alive do
			task.wait(MODAL_POLL_SECONDS)
			if ui ~= nil and isBlocked() ~= blocked then
				refreshVisibility()
			end
		end
	end)
	Localization.onChanged(function()
		if not alive then
			return
		end
		applyStaticCopy()
		if chrome.ProfileOpen and chrome.Expanded then
			renderProfile()
		end
	end)
	task.spawn(function()
		Localization.preloadAsync()
		if alive then
			applyStaticCopy()
		end
	end)

	hideCorePlayerList()
	LobbyPlayerListUIController.attach()
end

return LobbyPlayerListUIController
