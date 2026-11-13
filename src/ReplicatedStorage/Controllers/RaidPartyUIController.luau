--!strict
--[[
	RaidPartyUIController (Client, Lobby)
	역할: 좌측 Party 버튼과 레이드 입구가 여는 레이드 파티 화면입니다.
	      RaidPartyGui 하나에서 모집 목록 · 파티 만들기/목적지 변경 · 대기실을 바꿔 보여 줍니다.
	      확인 창, 받은 초대, 정산 안내, '같은 레이드로 재시도'는 RaidPartyOverlayGui 에 둡니다(다른 화면 위에서도 보입니다).
	      정원·권한·준비·비용은 서버(RaidPartyService)가 정합니다. 이 화면은 요청을 보내고 받은 상태만 그립니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SocialService = game:GetService("SocialService")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Controllers = script.Parent

local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local Enums = require(Shared:WaitForChild("Enums"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local Orb = require(Shared:WaitForChild("Orb"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local RaidDeck = require(Shared:WaitForChild("RaidDeck"))
local RaidDailyReward = require(Shared:WaitForChild("RaidDailyReward"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local RewardData = require(Data:WaitForChild("RewardData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local ThumbnailCache = require(Util:WaitForChild("ThumbnailCache"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local OperationConfigController = require(Controllers:WaitForChild("OperationConfigController"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitPortraitUtil = require(Util:WaitForChild("UnitPortraitUtil"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))

local Keys = LocalizationKeys.UI.RaidParty

local SCREEN_GUI_NAME = "RaidPartyGui"
local OVERLAY_GUI_NAME = "RaidPartyOverlayGui"
local REMOTE_FOLDER_NAME = "RaidPartyRemotes"
local SETTLEMENT_REMOTE_FOLDER_NAME = "RaidSettlementRemotes"
local DESIGN_WIDTH = 900
local DESIGN_HEIGHT = 660
-- 만들기 화면 슬롯. 기존 240×168 에서 가로의 150% 인 정사각형입니다.
local CREATE_SLOT_SIZE = 360
local CREATE_SLOT_PAD = 8
local CREATE_SCROLLBAR = 6
local HEADER_HEIGHT = 52
local FOOTER_HEIGHT = 64
local ROW_HEIGHT = 56
local MEMBER_ROW_HEIGHT = 50
-- 멤버 행 오른쪽 버튼의 원래 폭 0.24 를 70%로 줄인 값입니다. Leader, Invite, Transfer 가 이 폭을 같이 씁니다.
local ACTION_WIDTH = 0.168
local MAX_MEMBERS = 4
-- 이 지역들은 같은 UI 로 확장할 예정입니다. 스테이지 데이터가 없으면 '예정'만 보여 줍니다.
local UPCOMING_RAID_AREA_IDS = { 10002, 10003, 10004, 10005 }
local LIST_REFRESH_SECONDS = 6
local INVITE_CANDIDATE_LIMIT = 49
local INVITE_HIDE_SECONDS = 4
local INVITE_LIST_POLL_SECONDS = 8
local TOAST_SECONDS = 6

local COLOR_DIM = Color3.fromRGB(10, 6, 20)
local COLOR_PANEL = Color3.fromRGB(36, 24, 68)
local COLOR_PANEL_EDGE = Color3.fromRGB(118, 91, 159)
local COLOR_CARD = Color3.fromRGB(46, 36, 78)
local COLOR_CARD_DARK = Color3.fromRGB(28, 20, 50)
local COLOR_TEXT = Color3.fromRGB(245, 247, 251)
local COLOR_MUTED = Color3.fromRGB(176, 168, 198)
local COLOR_MINT = Color3.fromRGB(98, 234, 212)
local COLOR_CORAL = Color3.fromRGB(255, 156, 122)
local COLOR_GOLD = Color3.fromRGB(255, 214, 74)
local COLOR_PURPLE = Color3.fromRGB(88, 64, 150)
local COLOR_DISABLED = Color3.fromRGB(58, 50, 84)
local COLOR_INK = Color3.fromRGB(22, 18, 36)
local FONT = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)
local FONT_BLACK = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.ExtraBold)

type View = "Recruit" | "Create" | "Room"
type ButtonStyle = "Mint" | "Purple" | "Dark" | "Coral"
type DialogButton = { Text: string, Style: ButtonStyle, OnClick: (() -> ())? }

type MemberRow = {
	Frame: Frame,
	Avatar: ImageLabel,
	Name: TextLabel,
	Tag: TextLabel,
	Tier: TextLabel,
	Status: TextLabel,
	Transfer: TextButton,
	Invite: TextButton,
}

type Refs = {
	Gui: ScreenGui,
	Overlay: ScreenGui,
	Panel: Frame,
	PanelScale: UIScale,
	Title: TextLabel,
	TierLabel: TextLabel,
	VisibilityButton: TextButton,
	-- 모집
	Recruit: Frame,
	Chips: ScrollingFrame,
	EligibleButton: TextButton,
	List: ScrollingFrame,
	Empty: Frame,
	EmptyText: TextLabel,
	EmptyCreate: TextButton,
	RecruitFooter: Frame,
	RefreshButton: TextButton,
	QuickButton: TextButton,
	CreateButton: TextButton,
	-- 만들기 / 변경
	Create: Frame,
	StageCards: ScrollingFrame,
	PublicButton: TextButton,
	InviteOnlyButton: TextButton,
	VisibilityRow: Frame,
	CreateNotice: TextLabel,
	CreateFooter: Frame,
	BackButton: TextButton,
	ConfirmCreateButton: TextButton,
	-- 대기실
	Room: Frame,
	BossImage: ImageLabel,
	StageTitle: TextLabel,
	ChangeButton: TextButton,
	BossLabel: TextLabel,
	CondTier: TextLabel,
	CondCost: TextLabel,
	CondReward: TextLabel,
	CondPass: TextLabel,
	MembersTitle: TextLabel,
	MemberRows: { MemberRow },
	DeckIcons: { ImageLabel },
	DeckWarning: TextLabel,
	EditDeckButton: TextButton,
	DailyTitle: TextLabel,
	DailySlots: { { Icon: ImageLabel, Count: TextLabel, Status: TextLabel, Edge: UIStroke } },
	RoomFooter: Frame,
	LeaveButton: TextButton,
	CostNote: TextLabel,
	OrbNote: TextLabel,
	ActionButton: TextButton,
	-- 오버레이
	DialogLayer: Frame,
	InviteCard: Frame,
	Toast: Frame,
	ToastTitle: TextLabel,
	ToastBody: TextLabel,
	TicketBar: Frame,
	TicketText: TextLabel,
	TicketRetry: TextButton,
	TicketDismiss: TextButton,
}

local RaidPartyUIController = {}

local refs: Refs? = nil
local isInitialized = false
local requestRemote: RemoteFunction? = nil
local currentView: View = "Recruit"
local createMode: "Create" | "Change" = "Create"
local party: any = nil
local ticket: any = nil
local myTier = 0
local stateLoaded = false
local filterAreaId: number? = nil
local filterStage: number? = nil
local eligibleOnly = true
local listItems: { any } = {}
local listLoading = false
local listLoadedAt = -math.huge
local selectedStage: { AreaId: number, Stage: number }? = nil
local selectedVisibility = "Public"
-- 프로필에서 파티를 만든 뒤 한 번만 초대할 UserId. 닫기·뒤로·다른 생성에서는 비웁니다.
local pendingProfileInvite: number? = nil
local pendingRequirePublic = false
local busy: { [string]: boolean } = {}
local inviteQueue: { any } = {}
local showingInvite: any = nil
-- 방금 보낸 초대는 서버 슬롯이 보이기 전까지 잠시 목록에서 뺍니다. 실패하면 넣지 않습니다.
local inviteHideUntil: { [number]: number } = {}
-- 친구 여부는 유저마다 한 번만 확인하고, 실패해도 목록에서 빼지 않습니다.
local friendCache: { [number]: boolean } = {}
local friendLookup: { [number]: boolean } = {}
local friendMissAt: { [number]: number } = {}
local inviteListRefresh: (() -> ())? = nil
-- 성공 10분·최대 128개, 실패는 30초 뒤 재시도. 같은 유저 조회는 합치고 동시 조회는 4개까지입니다.
local thumbnailCache = ThumbnailCache.new({
	Fetch = function(userId: number): string?
		local ok, content = pcall(function()
			return Players:GetUserThumbnailAsync(userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
		end)
		return if ok and typeof(content) == "string" then content else nil
	end,
	Clock = os.clock,
})
local toastToken = 0
-- 만료 안내는 파티·만료 시각 기준으로 한 번만 띄웁니다. 활동으로 시각이 바뀌면 떠 있던 안내를 닫습니다.
local expiryWarnedKey: string? = nil
local expiryToastToken: number? = nil
local stateListeners: { (any) -> () } = {}

-- 공용

local function localPlayer(): Player
	return Players.LocalPlayer
end

local function t(key: string, args: Localization.TextArgs?): string
	local text = Localization.getTextAsync(key, localPlayer(), args)
	if text == key then
		return ""
	end
	return text
end

local function reasonText(reason: unknown): string
	local name = if typeof(reason) == "string" then reason else "Error"
	local key = (Keys.Reason :: any)[name]
	if typeof(key) == "string" then
		local text = t(key)
		if text ~= "" then
			return text
		end
	end
	return t(Keys.Reason.Error)
end

local function textWidth(source: string, textSize: number): number
	return TextService:GetTextSize(source, textSize, Enum.Font.GothamBold, Vector2.new(2000, 40)).X
end

-- 말줄임 없이 한 줄에 들어가도록 글자 크기만 줄입니다.
local function fitOneLine(label: TextLabel, source: string, maxWidth: number, maxSize: number)
	label.Text = source
	label.TextWrapped = false
	label.TextTruncate = Enum.TextTruncate.None
	local size = maxSize
	while size > 10 and textWidth(source, size) > maxWidth do
		size -= 1
	end
	label.TextSize = size
end

local function stageName(areaId: number, stage: number): string
	local areaName = AreaData.getLocalizedName(areaId) or ""
	return t(Keys.StageName, { area = areaName, stage = stage })
end

local function stageEntry(areaId: number, stage: number): any
	return AreaStageData.getStage(areaId, stage)
end

local function raidStages(): { any }
	local stages = {}
	for _, areaId in AreaData.getAreaIdsByType(Enums.AreaType.Raid) do
		for _, entry in AreaStageData.getSortedStages(areaId) do
			table.insert(stages, entry)
		end
	end
	return stages
end

local function upcomingAreaIds(): { number }
	local ids = {}
	for _, areaId in UPCOMING_RAID_AREA_IDS do
		if AreaStageData.getMaxStage(areaId) <= 0 then
			table.insert(ids, areaId)
		end
	end
	return ids
end

local function refreshMyTier()
	local data = PlayerDataController.get()
	if data ~= nil then
		myTier = TowerTierUtil.getTowerTier(data)
	end
end

local function isLeader(): boolean
	return party ~= nil and party.LeaderUserId == localPlayer().UserId
end

local function myMember(): any
	if party == nil then
		return nil
	end
	for _, member in party.Members do
		if member.UserId == localPlayer().UserId then
			return member
		end
	end
	return nil
end

local function request(action: string, payload: { [string]: any }?): any
	local remote = requestRemote
	if remote == nil then
		return { Ok = false, Reason = "Error" }
	end
	local ok, result = pcall(function()
		return remote:InvokeServer(action, payload or {})
	end)
	if not ok or typeof(result) ~= "table" then
		return { Ok = false, Reason = "Error" }
	end
	return result
end

-- 같은 요청이 끝나기 전에 다시 누르면 무시합니다(서버도 중복을 막습니다).
local function guarded(name: string, fn: () -> ())
	if busy[name] then
		return
	end
	busy[name] = true
	task.spawn(function()
		local ok, err = pcall(fn)
		busy[name] = false
		if not ok then
			warn(`[RaidPartyUIController] {name} 처리 중 오류: {err}`)
		end
	end)
end

local function fetchThumbnail(userId: number, image: ImageLabel)
	local cached = thumbnailCache:get(userId)
	if cached ~= nil then
		image.Image = cached
		return
	end
	image.Image = ""
	thumbnailCache:request(userId, function(content: string?)
		-- 행이 다른 유저로 재사용됐거나 사라졌으면 덮지 않습니다.
		if content ~= nil and image.Parent ~= nil and image:GetAttribute("UserId") == userId then
			image.Image = content
		end
	end)
end

-- 인스턴스 헬퍼

local function corner(parent: Instance, radius: number)
	local item = Instance.new("UICorner")
	item.CornerRadius = UDim.new(0, radius)
	item.Parent = parent
end

local function stroke(parent: Instance, color: Color3, thickness: number): UIStroke
	local item = Instance.new("UIStroke")
	item.Color = color
	item.Thickness = thickness
	item.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	item.Parent = parent
	return item
end

local function padding(parent: Instance, x: number, y: number)
	local item = Instance.new("UIPadding")
	item.PaddingLeft = UDim.new(0, x)
	item.PaddingRight = UDim.new(0, x)
	item.PaddingTop = UDim.new(0, y)
	item.PaddingBottom = UDim.new(0, y)
	item.Parent = parent
end

local function list(parent: Instance, direction: Enum.FillDirection, gap: number): UIListLayout
	local item = Instance.new("UIListLayout")
	item.FillDirection = direction
	item.Padding = UDim.new(0, gap)
	item.SortOrder = Enum.SortOrder.LayoutOrder
	item.Parent = parent
	return item
end

local function frame(parent: Instance, name: string, position: UDim2, size: UDim2, color: Color3?): Frame
	local item = Instance.new("Frame")
	item.Name = name
	item.Position = position
	item.Size = size
	item.BorderSizePixel = 0
	if color ~= nil then
		item.BackgroundColor3 = color
	else
		item.BackgroundTransparency = 1
	end
	item.Parent = parent
	return item
end

local function text(parent: Instance, name: string, size: number, color: Color3, align: Enum.TextXAlignment): TextLabel
	local item = Instance.new("TextLabel")
	item.Name = name
	item.AutoLocalize = false
	item.BackgroundTransparency = 1
	item.BorderSizePixel = 0
	item.FontFace = FONT
	item.TextSize = size
	item.TextColor3 = color
	item.TextXAlignment = align
	item.TextYAlignment = Enum.TextYAlignment.Center
	item.TextTruncate = Enum.TextTruncate.AtEnd
	item.Text = ""
	item.Parent = parent
	return item
end

local function styleButton(button: TextButton, style: ButtonStyle, enabled: boolean)
	button.Active = enabled
	button.AutoButtonColor = enabled
	if not enabled then
		button.BackgroundColor3 = COLOR_DISABLED
		button.TextColor3 = COLOR_MUTED
		MintTextStyle.showOnDark(button)
		return
	end
	if style == "Mint" then
		button.BackgroundColor3 = COLOR_MINT
		button.TextColor3 = COLOR_INK
		MintTextStyle.apply(button)
	elseif style == "Coral" then
		button.BackgroundColor3 = COLOR_CORAL
		button.TextColor3 = COLOR_INK
		MintTextStyle.showOnDark(button)
	elseif style == "Dark" then
		button.BackgroundColor3 = COLOR_CARD_DARK
		button.TextColor3 = COLOR_TEXT
		MintTextStyle.showOnDark(button)
	else
		button.BackgroundColor3 = COLOR_PURPLE
		button.TextColor3 = COLOR_TEXT
		MintTextStyle.showOnDark(button)
	end
end

local function button(parent: Instance, name: string, size: UDim2, style: ButtonStyle, textSize: number?): TextButton
	local item = Instance.new("TextButton")
	item.Name = name
	item.AutoLocalize = false
	item.BorderSizePixel = 0
	item.Size = size
	item.FontFace = FONT_BLACK
	item.TextSize = textSize or 16
	item.TextTruncate = Enum.TextTruncate.AtEnd
	item.Text = ""
	corner(item, 10)
	padding(item, 8, 2)
	styleButton(item, style, true)
	item.Parent = parent
	return item
end

local function isEnabled(target: TextButton): boolean
	return target.Active
end

local function bind(target: TextButton, handler: () -> ())
	target.Activated:Connect(function()
		if not isEnabled(target) then
			return
		end
		handler()
	end)
end

local function clearRows(container: Instance)
	for _, child in container:GetChildren() do
		if child:IsA("GuiObject") and child:GetAttribute("Row") == true then
			child:Destroy()
		end
	end
end

-- 오버레이: 토스트·확인 창

local function showToast(title: string, body: string?, color: Color3?)
	local ui = refs
	if ui == nil then
		return
	end
	toastToken += 1
	local token = toastToken
	ui.ToastTitle.Text = title
	ui.ToastTitle.TextColor3 = color or COLOR_TEXT
	ui.ToastBody.Text = body or ""
	ui.ToastBody.Visible = body ~= nil and body ~= ""
	ui.Toast.Visible = true
	task.delay(TOAST_SECONDS, function()
		if toastToken == token and refs ~= nil then
			refs.Toast.Visible = false
		end
	end)
end

local function dismissExpiryToast()
	if expiryToastToken ~= nil and expiryToastToken == toastToken and refs ~= nil then
		refs.Toast.Visible = false
	end
	expiryToastToken = nil
end

-- 서버가 보낸 만료 시각만 씁니다. 1초마다 불려도 같은 파티·만료 시각에는 한 번만 안내합니다.
local function checkExpiryWarning()
	local current = party
	local expiresAt = if current ~= nil then current.ExpiresAt else nil
	if typeof(expiresAt) ~= "number" then
		dismissExpiryToast()
		return
	end
	local serverNow = TimeUtil.getCurrentUnixTime()
	if not TimeUtil.isServerUnixReady(serverNow) then
		return
	end
	local warnSeconds = if typeof(current.WarnSeconds) == "number" then current.WarnSeconds else 60
	local remaining = expiresAt - serverNow
	if remaining > warnSeconds then
		dismissExpiryToast()
		return
	end
	local key = `{current.Id}:{expiresAt}`
	if remaining <= 0 or expiryWarnedKey == key then
		return
	end
	expiryWarnedKey = key
	local text = if current.ExpireReason == "MaxAgeExpired" then t(Keys.ExpiryWarnMaxAge) else t(Keys.ExpiryWarnIdle)
	showToast(text, nil, COLOR_GOLD)
	expiryToastToken = toastToken
end

local function closeDialog()
	local ui = refs
	if ui == nil then
		return
	end
	for _, child in ui.DialogLayer:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	ui.DialogLayer.Visible = false
end

local function dialogCard(width: number, showDim: boolean?): (Frame, Frame)
	local ui = refs :: Refs
	closeDialog()
	ui.DialogLayer.Visible = true
	if showDim ~= false then
		local dim = Instance.new("TextButton")
		dim.Name = "Dim"
		dim.AutoButtonColor = false
		dim.Text = ""
		dim.BackgroundColor3 = COLOR_DIM
		dim.BackgroundTransparency = 0.35
		dim.BorderSizePixel = 0
		dim.Size = UDim2.fromScale(1, 1)
		dim.Parent = ui.DialogLayer
	end
	local card = frame(ui.DialogLayer, "Card", UDim2.fromScale(0.5, 0.5), UDim2.fromOffset(width, 0), COLOR_PANEL)
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.AutomaticSize = Enum.AutomaticSize.Y
	corner(card, 16)
	stroke(card, COLOR_PANEL_EDGE, 2)
	padding(card, 18, 16)
	local scale = Instance.new("UIScale")
	scale.Parent = card
	local viewport = ui.Overlay.AbsoluteSize
	scale.Scale = math.clamp(math.min(viewport.X / (width + 40), viewport.Y / 360), 0.55, 1.2)
	local stack = frame(card, "Stack", UDim2.fromOffset(0, 0), UDim2.fromScale(1, 0))
	stack.AutomaticSize = Enum.AutomaticSize.Y
	list(stack, Enum.FillDirection.Vertical, 10)
	return card, stack
end

local function dialogText(stack: Frame, value: string, size: number, color: Color3, order: number): TextLabel
	local label = text(stack, `Line{order}`, size, color, Enum.TextXAlignment.Center)
	label.LayoutOrder = order
	label.Size = UDim2.fromScale(1, 0)
	label.AutomaticSize = Enum.AutomaticSize.Y
	label.TextWrapped = true
	label.TextTruncate = Enum.TextTruncate.None
	label.Text = value
	return label
end

local function dialogButtons(stack: Frame, buttons: { DialogButton }, order: number)
	local row = frame(stack, "Buttons", UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 44))
	row.LayoutOrder = order
	local layout = list(row, Enum.FillDirection.Horizontal, 10)
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	local count = #buttons
	for index, spec in buttons do
		local item = button(row, `Button{index}`, UDim2.new(1 / count, -10 * (count - 1) / count, 1, 0), spec.Style, 16)
		item.LayoutOrder = index
		item.Text = spec.Text
		bind(item, function()
			closeDialog()
			if spec.OnClick ~= nil then
				spec.OnClick()
			end
		end)
	end
end

local function showDialog(title: string, lines: { string }, buttons: { DialogButton })
	if refs == nil then
		return
	end
	local _, stack = dialogCard(440)
	dialogText(stack, title, 20, COLOR_TEXT, 1).FontFace = FONT_BLACK
	for index, line in lines do
		if line ~= "" then
			dialogText(stack, line, 15, if index == 1 then COLOR_MINT else COLOR_MUTED, index + 1)
		end
	end
	dialogButtons(stack, buttons, 100)
end

-- 상태 반영

local function showRaidInfo()
	if refs == nil then return end
	local card, stack = dialogCard(560)
	card.AutomaticSize = Enum.AutomaticSize.None
	card.Size = UDim2.fromOffset(560, 520)
	local scale = card:FindFirstChildOfClass("UIScale")
	if scale ~= nil then
		local viewport = refs.Overlay.AbsoluteSize
		if viewport.X > 0 and viewport.Y > 0 then
			scale.Scale = math.clamp(math.min(viewport.X / 600, viewport.Y / 560), 0.55, 1.2)
		end
	end
	stack.AutomaticSize = Enum.AutomaticSize.None
	stack.Size = UDim2.fromScale(1, 1)
	dialogText(stack, t("UI.RaidParty.InfoTitle"), 20, COLOR_TEXT, 1)
	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Guide"
	scroll.LayoutOrder = 2
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Size = UDim2.new(1, 0, 0, 384)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = 4
	scroll.Parent = stack
	local content = frame(scroll, "Content", UDim2.fromOffset(0, 0), UDim2.new(1, -12, 0, 0))
	content.AutomaticSize = Enum.AutomaticSize.Y
	list(content, Enum.FillDirection.Vertical, 8)
	local sections = {
		{ "InfoCoopTitle", "InfoCoop" },
		{ "InfoAuraTitle", "InfoAura" },
		{ "InfoRewardTitle", "InfoReward" },
		{ "InfoDailyTitle", "InfoDaily" },
		{ "InfoReconnectTitle", "InfoReconnect" },
	}
	for index, pair in sections do
		local heading = dialogText(content, t(`UI.RaidParty.{pair[1]}`), 16, COLOR_MINT, index * 2 - 1)
		heading.FontFace = FONT_BLACK
		heading.TextXAlignment = Enum.TextXAlignment.Left
		local args = nil
		if pair[2] == "InfoAura" then
			local bonus = IngameConstants.Raid.RaidBonus
			args = {
				attack = bonus.AttackBonus,
				speed = bonus.AttackSpeedBonus,
				reduction = bonus.DamageReduction,
				heal = bonus.HealthRegen,
			}
		end
		local body = dialogText(content, t(`UI.RaidParty.{pair[2]}`, args), 15, COLOR_TEXT, index * 2)
		body.TextXAlignment = Enum.TextXAlignment.Left
	end
	dialogButtons(stack, {
		{ Text = t(Keys.Dismiss), Style = "Dark" },
		{ Text = t(Keys.Confirm), Style = "Mint" },
	}, 3)
end

local renderAll: () -> ()
local loadList: (force: boolean) -> ()
local showView: (view: View) -> ()

local function notifyState()
	for _, listener in table.clone(stateListeners) do
		task.spawn(listener, party)
	end
end

local function applyParty(next: any)
	local hadParty = party ~= nil
	party = if typeof(next) == "table" and next.State == "Waiting" then next else nil
	if party ~= nil then
		if currentView ~= "Create" or createMode ~= "Change" then
			currentView = "Room"
		end
	elseif hadParty and currentView ~= "Recruit" then
		currentView = "Recruit"
		listLoadedAt = -math.huge
	end
	notifyState()
	renderAll()
	if inviteListRefresh ~= nil then
		inviteListRefresh()
	end
end

-- 모집 목록

local function renderChips(ui: Refs)
	clearRows(ui.Chips)
	local order = 0
	local function chip(label: string, selected: boolean, enabled: boolean, onClick: (() -> ())?)
		order += 1
		local item = button(ui.Chips, `Chip{order}`, UDim2.fromOffset(0, 32), if selected then "Mint" else "Dark", 14)
		item.AutomaticSize = Enum.AutomaticSize.X
		item.LayoutOrder = order
		item:SetAttribute("Row", true)
		item.Text = label
		corner(item, 16)
		if not enabled then
			styleButton(item, "Dark", false)
		end
		if onClick ~= nil then
			bind(item, onClick)
		end
	end
	chip(t(Keys.FilterAll), filterAreaId == nil, true, function()
		filterAreaId = nil
		filterStage = nil
		loadList(true)
	end)
	for _, entry in raidStages() do
		local selected = filterAreaId == entry.AreaId and filterStage == entry.StageId
		chip(stageName(entry.AreaId, entry.StageId), selected, true, function()
			filterAreaId = entry.AreaId
			filterStage = entry.StageId
			loadList(true)
		end)
	end
	for _, areaId in upcomingAreaIds() do
		local name = AreaData.getLocalizedName(areaId)
		chip(if name ~= nil then `{name} · {t(Keys.Upcoming)}` else t(Keys.Upcoming), false, false, nil)
	end
end

local function joinFlow(partyId: string, areaId: number?, stage: number?)
	guarded("Join", function()
		local result = request("Join", { PartyId = partyId, AreaId = areaId, Stage = stage })
		if result.Ok then
			SoundManager.playSfx("UIConfirm")
			applyParty(result.Party)
			return
		end
		if result.Reason == "DestinationChanged" and typeof(result.Info) == "table" then
			local info = result.Info
			showDialog(t(Keys.DestChangedTitle), {
				stageName(info.AreaId, info.Stage),
				t(Keys.MembersLine, { count = result.Occupied or 0, max = MAX_MEMBERS }),
				t(Keys.CondTierValue, { tier = info.TowerTier }),
				t(Keys.ClearCostLine, { orb = info.ReqOrb }),
			}, {
				{ Text = t(Keys.Cancel), Style = "Dark" },
				{
					Text = t(Keys.JoinRoom),
					Style = "Mint",
					OnClick = function()
						joinFlow(partyId, info.AreaId, info.Stage)
					end,
				},
			})
			return
		end
		SoundManager.playSfx("UIError")
		showToast(reasonText(result.Reason), nil, COLOR_CORAL)
		loadList(true)
	end)
end

local function renderList(ui: Refs)
	clearRows(ui.List)
	ui.Empty.Visible = not listLoading and #listItems == 0
	ui.EmptyText.Text = if listLoading then t(Keys.Loading) else t(Keys.EmptyList)
	ui.EmptyCreate.Text = t(Keys.CreateWithFilter)
	for index, item in listItems do
		local row = frame(ui.List, `Row{index}`, UDim2.fromOffset(0, 0), UDim2.new(1, -8, 0, ROW_HEIGHT), COLOR_CARD)
		row.LayoutOrder = index
		row:SetAttribute("Row", true)
		corner(row, 10)
		padding(row, 14, 6)
		local entry = stageEntry(item.AreaId, item.Stage)
		local name = text(row, "Stage", 17, COLOR_TEXT, Enum.TextXAlignment.Left)
		name.FontFace = FONT_BLACK
		name.Size = UDim2.new(0.38, 0, 0.55, 0)
		name.Text = stageName(item.AreaId, item.Stage)
		local sub = text(row, "Sub", 13, COLOR_MUTED, Enum.TextXAlignment.Left)
		sub.Position = UDim2.fromScale(0, 0.55)
		sub.Size = UDim2.new(0.38, 0, 0.45, 0)
		sub.Text = if entry ~= nil then t(Keys.CondTierValue, { tier = entry.TowerTier }) else ""
		local leader = text(row, "Leader", 15, COLOR_TEXT, Enum.TextXAlignment.Left)
		leader.Position = UDim2.fromScale(0.4, 0)
		leader.Size = UDim2.fromScale(0.3, 1)
		leader.Text = t(Keys.LeaderName, { name = item.LeaderName or "" })
		local count = text(row, "Count", 17, COLOR_MINT, Enum.TextXAlignment.Center)
		count.FontFace = FONT_BLACK
		count.Position = UDim2.fromScale(0.7, 0)
		count.Size = UDim2.fromScale(0.12, 1)
		count.Text = `{item.Occupied}/{MAX_MEMBERS}`
		local join = button(row, "Join", UDim2.new(0.16, 0, 0, 38), "Mint", 15)
		join.AnchorPoint = Vector2.new(1, 0.5)
		join.Position = UDim2.fromScale(1, 0.5)
		join.Text = t(Keys.Join)
		local canEnter = entry ~= nil and myTier >= entry.TowerTier and item.Occupied < MAX_MEMBERS
		styleButton(join, "Mint", canEnter)
		bind(join, function()
			joinFlow(item.Id, item.AreaId, item.Stage)
		end)
	end
end

loadList = function(force: boolean)
	if party ~= nil then
		return
	end
	if not force and os.clock() - listLoadedAt < LIST_REFRESH_SECONDS then
		return
	end
	listLoadedAt = os.clock()
	listLoading = true
	renderAll()
	guarded("List", function()
		local result = request("List", { AreaId = filterAreaId, Stage = filterStage, EligibleOnly = eligibleOnly })
		listLoading = false
		if result.Ok and typeof(result.Items) == "table" then
			listItems = result.Items
			if typeof(result.MyTier) == "number" then
				myTier = result.MyTier
			end
		elseif result.Reason ~= "Cooldown" then
			listItems = {}
		end
		renderAll()
	end)
end

local function quickJoin(exclude: { string })
	guarded("QuickPick", function()
		local result = request("QuickPick", {
			AreaId = filterAreaId,
			Stage = filterStage,
			EligibleOnly = true,
			Exclude = exclude,
		})
		if not result.Ok or typeof(result.Pick) ~= "table" then
			SoundManager.playSfx("UIError")
			showToast(reasonText(result.Reason), nil, COLOR_CORAL)
			return
		end
		local pick = result.Pick
		local info = result.Info or {}
		local nextExclude = table.clone(exclude)
		table.insert(nextExclude, pick.Id)
		showDialog(t(Keys.QuickTitle), {
			stageName(pick.AreaId, pick.Stage),
			t(Keys.LeaderName, { name = pick.LeaderName or "" }),
			t(Keys.MembersLine, { count = pick.Occupied, max = MAX_MEMBERS }),
			t(Keys.CondTierValue, { tier = info.TowerTier or 0 }),
			t(Keys.ClearCostLine, { orb = info.ReqOrb or 0 }),
		}, {
			{
				Text = t(Keys.Another),
				Style = "Dark",
				OnClick = function()
					quickJoin(nextExclude)
				end,
			},
			{ Text = t(Keys.Cancel), Style = "Dark" },
			{
				Text = t(Keys.JoinRoom),
				Style = "Mint",
				OnClick = function()
					joinFlow(pick.Id, pick.AreaId, pick.Stage)
				end,
			},
		})
	end)
end

-- 만들기 / 목적지 변경

local function defaultStage(): { AreaId: number, Stage: number }?
	if filterAreaId ~= nil and filterStage ~= nil then
		return { AreaId = filterAreaId, Stage = filterStage }
	end
	local best: any = nil
	for _, entry in raidStages() do
		if entry.TowerTier <= myTier then
			best = entry
		end
	end
	best = best or raidStages()[1]
	return if best ~= nil then { AreaId = best.AreaId, Stage = best.StageId } else nil
end

-- 슬롯 외곽선(최대 두께 3, 모서리 12) 안쪽에 둥근 초상화를 둡니다.
local CREATE_PORTRAIT_INSET = 6
local CREATE_PORTRAIT_CORNER = 8

local function addBossPortrait(card: GuiObject, bossId: number)
	local portrait = Instance.new("ImageLabel")
	portrait.Name = "BossPortrait"
	portrait.BackgroundTransparency = 1
	portrait.BorderSizePixel = 0
	portrait.Position = UDim2.fromOffset(CREATE_PORTRAIT_INSET, CREATE_PORTRAIT_INSET)
	portrait.Size = UDim2.new(1, -CREATE_PORTRAIT_INSET * 2, 1, -CREATE_PORTRAIT_INSET * 2)
	portrait.ScaleType = Enum.ScaleType.Crop
	portrait.ZIndex = 1
	portrait.Parent = card
	corner(portrait, CREATE_PORTRAIT_CORNER)
	local applied = bossId > 0 and UnitPortraitUtil.apply(portrait, bossId)
	portrait.ImageTransparency = if applied then 0 else 1

	local shade = Instance.new("Frame")
	shade.Name = "PortraitShade"
	shade.BackgroundColor3 = Color3.fromRGB(16, 10, 32)
	shade.BorderSizePixel = 0
	shade.Position = portrait.Position
	shade.Size = portrait.Size
	shade.ZIndex = 2
	shade.Parent = card
	corner(shade, CREATE_PORTRAIT_CORNER)
	local gradient = Instance.new("UIGradient")
	gradient.Rotation = 90
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.2),
		NumberSequenceKeypoint.new(0.42, 0.55),
		NumberSequenceKeypoint.new(1, 0.82),
	})
	gradient.Parent = shade
end

local function renderCreate(ui: Refs)
	clearRows(ui.StageCards)
	local order = 0
	local slotSize = UDim2.fromOffset(CREATE_SLOT_SIZE, CREATE_SLOT_SIZE)
	for _, entry in raidStages() do
		order += 1
		local selected = selectedStage ~= nil and selectedStage.AreaId == entry.AreaId and selectedStage.Stage == entry.StageId
		local tierOk = createMode == "Change" or myTier >= entry.TowerTier
		local card = Instance.new("TextButton")
		card.Name = `Stage{order}`
		card.AutoButtonColor = tierOk
		card.Active = tierOk
		card.Text = ""
		card.BorderSizePixel = 0
		card.BackgroundColor3 = if selected then COLOR_PURPLE else COLOR_CARD
		card.Size = slotSize
		card.LayoutOrder = order
		card:SetAttribute("Row", true)
		corner(card, 12)
		stroke(card, if selected then COLOR_MINT else COLOR_PANEL_EDGE, if selected then 3 else 1)
		card.Parent = ui.StageCards
		addBossPortrait(card, math.floor(entry.BossId))
		local stack = frame(card, "Stack", UDim2.fromOffset(16, 14), UDim2.new(1, -32, 1, -28))
		stack.ZIndex = 3
		list(stack, Enum.FillDirection.Vertical, 4)
		local title = text(stack, "Title", 18, COLOR_TEXT, Enum.TextXAlignment.Left)
		title.FontFace = FONT_BLACK
		title.LayoutOrder = 1
		title.Size = UDim2.new(1, 0, 0, 44)
		title.TextWrapped = true
		title.TextTruncate = Enum.TextTruncate.AtEnd
		title.ZIndex = 3
		title.Text = stageName(entry.AreaId, entry.StageId)
		local lines = {
			{ t(Keys.CondTierValue, { tier = entry.TowerTier }), if myTier >= entry.TowerTier then COLOR_MINT else COLOR_CORAL },
			{ t(Keys.ClearCostLine, { orb = entry.ReqOrb }), COLOR_MUTED },
			{ t(Keys.CondRewardValue, { gold = CurrencyUtil.format(entry.RewardGold) }), COLOR_GOLD },
			{ t(Keys.CondPassValue, { xp = PassProgress.getRaidClearXp() }), COLOR_TEXT },
		}
		for index, line in lines do
			local label = text(stack, `Line{index}`, 15, line[2], Enum.TextXAlignment.Left)
			label.LayoutOrder = index + 1
			label.Size = UDim2.new(1, 0, 0, 24)
			label.ZIndex = 3
			label.Text = line[1]
		end
		card.Activated:Connect(function()
			if not card.Active then
				return
			end
			selectedStage = { AreaId = entry.AreaId, Stage = entry.StageId }
			renderAll()
		end)
	end
	for _, areaId in upcomingAreaIds() do
		order += 1
		local card = frame(ui.StageCards, `Upcoming{order}`, UDim2.fromOffset(0, 0), slotSize, COLOR_CARD_DARK)
		card.LayoutOrder = order
		card:SetAttribute("Row", true)
		corner(card, 12)
		stroke(card, COLOR_PANEL_EDGE, 1)
		local label = text(card, "Label", 18, COLOR_MUTED, Enum.TextXAlignment.Center)
		label.Size = UDim2.fromScale(1, 1)
		label.ZIndex = 3
		local name = AreaData.getLocalizedName(areaId)
		label.Text = if name ~= nil then `{name}\n{t(Keys.Upcoming)}` else t(Keys.Upcoming)
		label.TextWrapped = true
	end
	local lockPublic = pendingProfileInvite ~= nil and pendingRequirePublic
	if lockPublic then
		selectedVisibility = "Public"
	end
	ui.VisibilityRow.Visible = createMode == "Create"
	styleButton(ui.PublicButton, if selectedVisibility == "Public" then "Mint" else "Dark", true)
	styleButton(ui.InviteOnlyButton, if selectedVisibility == "InviteOnly" then "Mint" else "Dark", not lockPublic)
	ui.PublicButton.Text = t(Keys.VisibilityPublicOption)
	ui.InviteOnlyButton.Text = if lockPublic then t(Keys.ProfilePublicRequired) else t(Keys.VisibilityInviteOption)
	ui.BackButton.Text = t(Keys.Back)
	ui.ConfirmCreateButton.Text = if createMode == "Change" then t(Keys.Change) else t(Keys.Create)
	local canConfirm = selectedStage ~= nil
	if canConfirm and createMode == "Create" and selectedStage ~= nil then
		local picked = stageEntry(selectedStage.AreaId, selectedStage.Stage)
		canConfirm = picked ~= nil and myTier >= picked.TowerTier
	end
	styleButton(ui.ConfirmCreateButton, "Mint", canConfirm)
	-- 가운데 '내 타워 티어' 문구는 헤더에만 둡니다. 목적지 변경 안내는 아래쪽에 남깁니다.
	ui.CreateNotice.Visible = createMode == "Change"
	ui.CreateNotice.Text = if createMode == "Change" then t(Keys.ChangeNotice) else ""
end

local function confirmCreate()
	local target = selectedStage
	if target == nil then
		return
	end
	if createMode == "Change" then
		guarded("SetDestination", function()
			local result = request("SetDestination", { AreaId = target.AreaId, Stage = target.Stage })
			if result.Ok then
				SoundManager.playSfx("UIConfirm")
				showToast(t(Keys.ChangeDone), nil, COLOR_MINT)
				createMode = "Create"
				showView("Room")
				return
			end
			SoundManager.playSfx("UIError")
			if result.Reason == "Tier" and typeof(result.Blockers) == "table" and #result.Blockers > 0 then
				showDialog(t(Keys.ChangeTitle), {
					t(Keys.ChangeBlocked, { names = table.concat(result.Blockers, ", "), tier = result.RequiredTier or 0 }),
				}, { { Text = t(Keys.Confirm), Style = "Mint" } })
				return
			end
			showToast(reasonText(result.Reason), nil, COLOR_CORAL)
		end)
		return
	end
	if pendingRequirePublic then
		selectedVisibility = "Public"
	end
	guarded("Create", function()
		local result = request("Create", { AreaId = target.AreaId, Stage = target.Stage, Visibility = selectedVisibility })
		if result.Ok then
			local targetUserId = pendingProfileInvite
			pendingProfileInvite = nil
			pendingRequirePublic = false
			SoundManager.playSfx("UIConfirm")
			applyParty(result.Party)
			if targetUserId ~= nil then
				local sent = request("ProfileInvite", { UserId = targetUserId })
				if sent.Ok then
					showToast(t(Keys.InviteSent), nil, COLOR_MINT)
				else
					SoundManager.playSfx("UIError")
					showToast(reasonText(sent.Reason), nil, COLOR_CORAL)
				end
			end
			return
		end
		SoundManager.playSfx("UIError")
		showToast(reasonText(result.Reason), nil, COLOR_CORAL)
	end)
end

-- 대기실

local function memberStatus(member: any, leaderId: number): (string, Color3)
	if not member.Connected then
		return t(Keys.StatusOffline), COLOR_CORAL
	end
	if not member.DeckReady then
		return t(Keys.DeckNeedsFix), COLOR_CORAL
	end
	if member.UserId == leaderId then
		return t(Keys.LeaderTag), COLOR_GOLD
	end
	if member.Ready then
		return t(Keys.StatusReady), COLOR_MINT
	end
	return t(Keys.StatusWaiting), COLOR_MUTED
end

local function canInviteNow(): boolean
	if party == nil or #party.Members >= MAX_MEMBERS then
		return false
	end
	return party.Visibility == "Public" or isLeader()
end

local openInviteSend: () -> ()

local function departCount(): number
	if party == nil then
		return 0
	end
	local count = 0
	for _, member in party.Members do
		if member.UserId == party.LeaderUserId then
			count += 1
		elseif member.Connected and member.Ready and member.DeckReady then
			count += 1
		end
	end
	return count
end

local MINE_STROKE_NAME = "MineStroke"

local function setMineOutline(row: Frame, enabled: boolean)
	local existing = row:FindFirstChild(MINE_STROKE_NAME)
	if not enabled then
		if existing ~= nil and existing:IsA("UIStroke") then
			existing.Enabled = false
		end
		return
	end
	local edge = if existing ~= nil and existing:IsA("UIStroke") then existing else nil
	if edge == nil then
		edge = stroke(row, COLOR_MINT, 1)
		edge.Name = MINE_STROKE_NAME
	end
	edge.Color = COLOR_MINT
	edge.Thickness = 1
	edge.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	edge.Enabled = true
end

local function renderRoom(ui: Refs)
	if party == nil then
		return
	end
	local entry = stageEntry(party.AreaId, party.Stage)
	ui.CostNote.Text = ""
	ui.CostNote.Visible = false
	ui.ChangeButton.Visible = isLeader()
	ui.ChangeButton.Text = t(Keys.Change)
	ui.BossLabel.Size = UDim2.new(1, if ui.ChangeButton.Visible then -96 else -24, 0, 18)
	local titleHost = ui.StageTitle.Parent
	local titleColumn = if titleHost ~= nil then titleHost.Parent else nil
	local columnWidth = if titleColumn ~= nil and titleColumn:IsA("GuiObject") and titleColumn.Size.X.Offset > 0
		then titleColumn.Size.X.Offset
		else 290
	ui.StageTitle.Size = UDim2.new(1, -24, 0, 26)
	fitOneLine(ui.StageTitle, stageName(party.AreaId, party.Stage), math.max(40, columnWidth - 24), 18)
	if entry ~= nil then
		local bossId = tonumber(entry.BossId) or 0
		UnitPortraitUtil.clear(ui.BossImage)
		local applied = bossId > 0 and UnitPortraitUtil.apply(ui.BossImage, bossId)
		ui.BossImage.ImageTransparency = if applied then 0 else 1
		local bossName = if bossId > 0 then UnitData.getLocalizedName(bossId, localPlayer()) else nil
		ui.BossLabel.Text = if bossName ~= nil then t(Keys.Boss, { name = bossName }) else ""
		ui.CondTier.Text = `{t(Keys.CondTier)}   {t(Keys.CondTierValue, { tier = entry.TowerTier })}`
		ui.CondCost.Text = `{t(Keys.CondCost)}   {t(Keys.CondCostValue, { orb = entry.ReqOrb })}`
		ui.CondReward.TextSize = 14
		ui.CondReward.TextTruncate = Enum.TextTruncate.AtEnd
		ui.CondReward.Text = `{t(Keys.CondReward)}   {t(Keys.CondRewardValue, { gold = CurrencyUtil.format(entry.RewardGold) })}`
		local rewardPad = ui.CondReward:FindFirstChildOfClass("UIPadding")
		if rewardPad ~= nil then
			rewardPad.PaddingLeft = UDim.new(0, 10)
			rewardPad.PaddingRight = UDim.new(0, 10)
		end
		ui.CondPass.TextSize = 14
		ui.CondPass.TextTruncate = Enum.TextTruncate.None
		ui.CondPass.TextWrapped = false
		ui.CondPass.Text = t(Keys.CondPassValue, { xp = PassProgress.getRaidClearXp() })
		local data = PlayerDataController.get()
		local have = if data ~= nil then Orb.getAvailable(data) else 0
		ui.OrbNote.Visible = have < entry.ReqOrb
		ui.OrbNote.Text = t(Keys.OrbShortNote, { have = have, orb = entry.ReqOrb })
	end

	ui.MembersTitle.Text = `{t(Keys.Members)}  {#party.Members}/{MAX_MEMBERS}`
	local me = localPlayer().UserId
	local inviteAllowed = canInviteNow()
	for index, row in ui.MemberRows do
		local member = party.Members[index]
		if member ~= nil then
			row.Avatar.Visible = true
			row.Avatar:SetAttribute("UserId", member.UserId)
			fetchThumbnail(member.UserId, row.Avatar)
			row.Name.Text = member.DisplayName
			row.Name.TextColor3 = if member.Connected then COLOR_TEXT else COLOR_MUTED
			local tags = {}
			local viewerIsLeader = isLeader()
			local mine = member.UserId == me
			if member.UserId == party.LeaderUserId then
				table.insert(tags, t(Keys.LeaderTag))
			elseif not viewerIsLeader then
				table.insert(tags, t(Keys.MemberTag))
			end
			setMineOutline(row.Frame, mine)
			row.Tier.Text = t(Keys.Tier, { tier = member.TowerTier })
			row.Tier.Visible = true
			row.Tier.AnchorPoint = Vector2.new(0, 0)
			row.Tier.Position = UDim2.fromScale(0.61, 0)
			row.Tier.Size = UDim2.fromScale(0.14, 1)
			row.Tag.Size = UDim2.fromScale(0.18, 0.56)
			local status, color = memberStatus(member, party.LeaderUserId)
			local showTransfer = viewerIsLeader and not mine
			row.Transfer.Visible = showTransfer
			row.Transfer.Text = t(Keys.Transfer)
			row.Transfer.Active = showTransfer and busy.TransferLeadership ~= true
			row.Transfer.Selectable = row.Transfer.Active
			row.Transfer.AutoButtonColor = row.Transfer.Active
			-- 오른쪽 버튼(Leader, Invite, Transfer)은 모두 기존 상태 폭의 70%로 오른쪽에 붙입니다.
			-- 위임 버튼이 있으면 Not Ready 는 Leader 태그와 같은 칸에 두고, 티어는 그 오른쪽 칸에 맞춥니다.
			row.Status.Text = status
			row.Status.TextColor3 = color
			row.Status.Visible = true
			if showTransfer then
				row.Transfer:SetAttribute("UserId", member.UserId)
				row.Transfer:SetAttribute("DisplayName", member.DisplayName)
				row.Transfer.Size = UDim2.new(ACTION_WIDTH, 0, 0, 34)
				row.Transfer.AnchorPoint = Vector2.new(1, 0.5)
				row.Transfer.Position = UDim2.fromScale(1, 0.5)
				row.Status.AnchorPoint = Vector2.new(0, 0)
				row.Status.Position = UDim2.fromScale(0.42, 0.22)
				row.Status.Size = UDim2.fromScale(0.18, 0.56)
				row.Status.TextSize = 12
			else
				row.Status.AnchorPoint = Vector2.new(1, 0.5)
				row.Status.Position = UDim2.fromScale(1, 0.5)
				row.Status.Size = UDim2.new(ACTION_WIDTH, 0, 0, 32)
				row.Status.TextSize = 14
			end
			row.Tag.Text = table.concat(tags, " · ")
			row.Tag.Visible = #tags > 0
			row.Invite.Visible = false
		else
			setMineOutline(row.Frame, false)
			row.Avatar.Visible = false
			row.Name.Text = t(Keys.EmptySeat)
			row.Name.TextColor3 = COLOR_MUTED
			row.Tag.Size = UDim2.fromScale(0.18, 0.56)
			row.Tier.AnchorPoint = Vector2.new(0, 0)
			row.Tier.Position = UDim2.fromScale(0.61, 0)
			row.Tag.Visible = false
			row.Tier.Visible = false
			row.Status.Visible = false
			row.Transfer.Visible = false
			row.Invite.Visible = inviteAllowed
			row.Invite.Size = UDim2.new(ACTION_WIDTH, 0, 0, 34)
			row.Invite.AnchorPoint = Vector2.new(1, 0.5)
			row.Invite.Position = UDim2.fromScale(1, 0.5)
			row.Invite.Text = t(Keys.InviteFriend)
		end
	end

	local data = PlayerDataController.get()
	local deck = if data ~= nil then RaidDeck.get(data) else nil
	local invalid: { [number]: boolean } = {}
	if data ~= nil then
		for _, slot in DeckRules.raidInvalidSlots(data) do
			invalid[slot] = true
		end
	end
	for index, icon in ui.DeckIcons do
		local unitId = if deck ~= nil then RaidDeck.slotUnitId(deck, index) else 0
		UnitIconUtil.clear(icon)
		local applied = unitId > 0 and UnitIconUtil.apply(icon, unitId)
		icon.ImageTransparency = if applied then 0 else 1
		local edge = icon:FindFirstChildOfClass("UIStroke")
		if edge ~= nil then
			edge.Color = if invalid[index] then COLOR_CORAL else COLOR_PANEL_EDGE
			edge.Thickness = if invalid[index] then 2 else 1
		end
	end
	local deckOk = data ~= nil and DeckRules.canEnterRaid(data)
	ui.DeckWarning.Text = if deckOk then "" else t(Keys.DeckNeedsFix)
	ui.DeckWarning.TextColor3 = if deckOk then COLOR_MUTED else COLOR_CORAL
	ui.EditDeckButton.Text = t(Keys.EditDeck)
	local claimed = RaidDailyReward.getClaimedCount(data, TimeUtil.getCurrentUnixTime())
	ui.DailyTitle.Text = t("UI.RaidParty.DailyTitle", { count = claimed })
	for index, slot in ui.DailySlots do
		local done = index <= claimed
		-- 수령 단계는 체크 문구로 구분하고, 아이콘과 수량은 RewardData 그대로 유지합니다.
		DailyReward.applySlot(slot.Icon, slot.Count, RaidDailyReward.getRewardId(index), false)
		slot.Status.Text = t(if done then "UI.RaidParty.DailyDone" elseif index == claimed + 1 then "UI.RaidParty.DailyNext" else "UI.RaidParty.DailyLater", { step = index })
		slot.Status.TextColor3 = if done or index == claimed + 1 then COLOR_MINT else COLOR_MUTED
		slot.Edge.Color = if index == claimed + 1 then COLOR_MINT else COLOR_PANEL_EDGE
	end
	ui.LeaveButton.Text = t(Keys.Leave)

	local member = myMember()
	if isLeader() then
		local count = departCount()
		ui.ActionButton.Text = t(Keys.DepartWith, { count = count })
		styleButton(ui.ActionButton, "Mint", deckOk and count >= 1 and not busy.Depart)
	else
		local ready = member ~= nil and member.Ready
		ui.ActionButton.Text = if ready then t(Keys.CancelReady) else t(Keys.Ready)
		styleButton(ui.ActionButton, if ready then "Purple" else "Mint", deckOk or ready)
	end
end

local function confirmTransfer(userId: number, displayName: string)
	if party == nil or not isLeader() or userId == localPlayer().UserId then
		return
	end
	showDialog(t(Keys.TransferTitle), {
		t(Keys.TransferBody, { name = displayName }),
		t(Keys.TransferNote),
	}, {
		{ Text = t(Keys.Cancel), Style = "Dark" },
		{
			Text = t(Keys.Transfer),
			Style = "Mint",
			OnClick = function()
				guarded("TransferLeadership", function()
					renderAll()
					local result = request("TransferLeadership", { UserId = userId })
					if result.Ok then
						SoundManager.playSfx("UIConfirm")
					else
						SoundManager.playSfx("UIError")
						local message = reasonText(result.Reason)
						if message == "" then
							message = t(Keys.TransferFailed)
						end
						showToast(message, nil, COLOR_CORAL)
					end
					renderAll()
				end)
			end,
		},
	})
end

local function leaveFlow()
	if party == nil then
		return
	end
	local function leave(mode: string?)
		guarded("Leave", function()
			local result = request("Leave", { Mode = mode })
			if result.Ok then
				applyParty(nil)
				return
			end
			SoundManager.playSfx("UIError")
			showToast(reasonText(result.Reason), nil, COLOR_CORAL)
		end)
	end
	if isLeader() and #party.Members > 1 then
		showDialog(t(Keys.LeaveTitle), { t(Keys.LeaveLeaderBody) }, {
			{ Text = t(Keys.Cancel), Style = "Dark" },
			{
				Text = t(Keys.LeaveDisband),
				Style = "Coral",
				OnClick = function()
					leave("Disband")
				end,
			},
			{
				Text = t(Keys.LeaveDelegate),
				Style = "Mint",
				OnClick = function()
					leave("Delegate")
				end,
			},
		})
		return
	end
	showDialog(t(Keys.LeaveTitle), {}, {
		{ Text = t(Keys.Cancel), Style = "Dark" },
		{
			Text = t(Keys.LeaveConfirm),
			Style = "Coral",
			OnClick = function()
				leave(if isLeader() then "Disband" else nil)
			end,
		},
	})
end

local function onAction()
	if party == nil then
		return
	end
	if isLeader() then
		local areaId = party.AreaId
		local stage = party.Stage
		guarded("Depart", function()
			renderAll()
			local blocked = OperationConfigController.combatBlock(areaId, stage)
			if blocked ~= nil then
				SoundManager.playSfx("UIError")
				OperationConfigController.show(blocked)
				return
			end
			local result = request("Depart")
			if not result.Ok then
				SoundManager.playSfx("UIError")
				showToast(reasonText(result.Reason), nil, COLOR_CORAL)
			end
			task.defer(renderAll)
		end)
		return
	end
	local member = myMember()
	local ready = member ~= nil and member.Ready
	guarded("Ready", function()
		local result = request("Ready", { Ready = not ready })
		if not result.Ok then
			SoundManager.playSfx("UIError")
			showToast(reasonText(result.Reason), nil, COLOR_CORAL)
		end
	end)
end

local function openVisibilityMenu()
	if party == nil or not isLeader() then
		return
	end
	local function set(visibility: string)
		guarded("SetVisibility", function()
			local result = request("SetVisibility", { Visibility = visibility })
			if not result.Ok then
				SoundManager.playSfx("UIError")
				showToast(reasonText(result.Reason), nil, COLOR_CORAL)
			end
		end)
	end
	showDialog(t(Keys.VisibilityTitle), {}, {
		{
			Text = t(Keys.VisibilityPublicOption),
			Style = if party.Visibility == "Public" then "Mint" else "Dark",
			OnClick = function()
				set("Public")
			end,
		},
		{
			Text = t(Keys.VisibilityInviteOption),
			Style = if party.Visibility == "InviteOnly" then "Mint" else "Dark",
			OnClick = function()
				set("InviteOnly")
			end,
		},
	})
end

-- 친구 초대 보내기

local function openRobloxInvite()
	local player = localPlayer()
	guarded("LaunchCode", function()
		local canOk, canSend = pcall(function()
			return SocialService:CanSendGameInviteAsync(player)
		end)
		if not canOk or canSend ~= true then
			showToast(t(Keys.RobloxInviteUnavailable), nil, COLOR_CORAL)
			return
		end
		local result = request("LaunchCode")
		if not result.Ok or typeof(result.Code) ~= "string" then
			SoundManager.playSfx("UIError")
			showToast(reasonText(result.Reason), nil, COLOR_CORAL)
			return
		end
		local options = Instance.new("ExperienceInviteOptions")
		options.LaunchData = result.Code
		options.PromptMessage = if party ~= nil then stageName(party.AreaId, party.Stage) else ""
		local promptOk, err = pcall(function()
			SocialService:PromptGameInvite(player, options)
		end)
		if not promptOk then
			warn(`[RaidPartyUIController] PromptGameInvite 실패: {err}`)
			showToast(t(Keys.RobloxInviteUnavailable), nil, COLOR_CORAL)
		end
	end)
end

openInviteSend = function()
	if party == nil or refs == nil then
		return
	end
	local card, stack = dialogCard(460, false)
	local header = frame(stack, "Header", UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 34))
	header.LayoutOrder = 1
	local title = text(header, "Title", 22, COLOR_TEXT, Enum.TextXAlignment.Center)
	title.FontFace = FONT_BLACK
	title.Size = UDim2.fromScale(1, 1)
	title.Text = t(Keys.InviteTitle)
	local close = button(header, "Close", UDim2.fromOffset(34, 34), "Dark", 18)
	close.AnchorPoint = Vector2.new(1, 0)
	close.Position = UDim2.fromScale(1, 0)
	close.Text = "X"
	bind(close, closeDialog)
	local summary = dialogText(stack, `{stageName(party.AreaId, party.Stage)}  |  {#party.Members}/{MAX_MEMBERS}`, 16, COLOR_MINT, 2)
	summary.FontFace = FONT_BLACK
	local sub = dialogText(stack, t(Keys.InviteLobbyFriends), 14, COLOR_MUTED, 3)
	sub.TextXAlignment = Enum.TextXAlignment.Left
	local rows = Instance.new("ScrollingFrame")
	rows.Name = "Friends"
	rows.LayoutOrder = 4
	rows.BackgroundTransparency = 1
	rows.BorderSizePixel = 0
	rows.Size = UDim2.new(1, 0, 0, 200)
	rows.ScrollBarThickness = 6
	rows.AutomaticCanvasSize = Enum.AutomaticSize.Y
	rows.CanvasSize = UDim2.fromOffset(0, 0)
	rows.Parent = stack
	list(rows, Enum.FillDirection.Vertical, 6)
	local status = dialogText(rows, t(Keys.Loading), 14, COLOR_MUTED, 0)
	local roblox = button(stack, "Roblox", UDim2.new(1, 0, 0, 42), "Dark", 15)
	roblox.LayoutOrder = 5
	roblox.Text = t(Keys.OpenRobloxInvite)
	stroke(roblox, COLOR_PANEL_EDGE, 1)
	bind(roblox, openRobloxInvite)

	-- 이 로비 서버의 플레이어만 보여 줍니다. 다른 로비 서버의 전체 명단은 서버에 없습니다.
	local running = false
	local queued = false
	local function kick()
		if card.Parent == nil then
			return
		end
		if party == nil then
			closeDialog()
			return
		end
		if running then
			queued = true
			return
		end
		running = true
		task.spawn(function()
			local player = localPlayer()
			local ids: { number } = {}
			local names: { [number]: string } = {}
			for _, other in Players:GetPlayers() do
				if other == player or other.UserId == 0 then
					continue
				end
				local member = false
				if party ~= nil then
					for _, seat in party.Members do
						if seat.UserId == other.UserId then
							member = true
							break
						end
					end
				end
				if member then
					continue
				end
				local label = if other.DisplayName ~= "" then other.DisplayName else other.Name
				names[other.UserId] = label
				table.insert(ids, other.UserId)
			end
			for _, userId in ids do
				if friendCache[userId] ~= nil or friendLookup[userId] == true then
					continue
				end
				local missedAt = friendMissAt[userId]
				if missedAt ~= nil and os.clock() - missedAt < 60 then
					continue
				end
				friendLookup[userId] = true
				task.spawn(function()
					local ok, result = pcall(function()
						return player:IsFriendsWith(userId)
					end)
					friendLookup[userId] = nil
					if ok and typeof(result) == "boolean" then
						friendCache[userId] = result
						friendMissAt[userId] = nil
					else
						friendMissAt[userId] = os.clock()
					end
				end)
			end
			local deadline = os.clock() + 1.2
			while os.clock() < deadline and card.Parent ~= nil do
				local waiting = false
				for _, userId in ids do
					if friendLookup[userId] == true then
						waiting = true
						break
					end
				end
				if not waiting then
					break
				end
				task.wait()
			end
			if card.Parent == nil then
				running = false
				queued = false
				return
			end
			table.sort(ids, function(a: number, b: number)
				local friendA = friendCache[a] == true
				local friendB = friendCache[b] == true
				if friendA ~= friendB then
					return friendA
				end
				return string.lower(names[a] or "") < string.lower(names[b] or "")
			end)
			while #ids > INVITE_CANDIDATE_LIMIT do
				table.remove(ids)
			end
			local result = request("InviteCandidates", { UserIds = ids })
			running = false
			if queued then
				queued = false
				task.delay(3.2, kick)
			end
			if card.Parent == nil then
				return
			end
			-- 서버가 같은 서버 접속자를 기준으로 거절한 사람만 뺍니다. 응답이 비거나 실패해도 이 서버에서 보이는 플레이어는 남깁니다.
			local blocked: { [number]: boolean } = {}
			local serverNames: { [number]: string } = {}
			if result.Ok and typeof(result.Items) == "table" then
				for _, item in result.Items :: { any } do
					local userId = item.UserId
					local state = item.Status
					if typeof(userId) ~= "number" or typeof(state) ~= "string" then
						continue
					end
					if typeof(item.Name) == "string" and item.Name ~= "" then
						serverNames[userId] = item.Name
					end
					if state == "Pending" or state == "Mine" or state == "InParty" or state == "Offline" then
						blocked[userId] = true
					elseif names[userId] == nil and (state == "Lobby" or state == "Unknown") then
						names[userId] = serverNames[userId] or tostring(userId)
						table.insert(ids, userId)
					end
				end
			end
			for _, child in rows:GetChildren() do
				if child:IsA("GuiObject") and child ~= status then
					child:Destroy()
				end
			end
			local shown: { { UserId: number, Name: string, Friend: boolean } } = {}
			local seen: { [number]: boolean } = {}
			for _, userId in ids do
				if seen[userId] or blocked[userId] then
					continue
				end
				seen[userId] = true
				local hideUntil = inviteHideUntil[userId]
				if hideUntil ~= nil and os.clock() < hideUntil then
					continue
				end
				inviteHideUntil[userId] = nil
				table.insert(shown, {
					UserId = userId,
					Name = names[userId] or serverNames[userId] or tostring(userId),
					Friend = friendCache[userId] == true,
				})
			end
			table.sort(shown, function(a, b)
				if a.Friend ~= b.Friend then
					return a.Friend
				end
				return string.lower(a.Name) < string.lower(b.Name)
			end)
			for index, item in shown do
				local row = frame(rows, `Player{item.UserId}`, UDim2.fromOffset(0, 0), UDim2.new(1, -8, 0, 54), COLOR_CARD)
				row.LayoutOrder = index
				corner(row, 10)
				padding(row, 10, 6)
				local avatar = Instance.new("ImageLabel")
				avatar.BackgroundColor3 = COLOR_CARD_DARK
				avatar.Size = UDim2.fromOffset(42, 42)
				avatar.Position = UDim2.new(0, 0, 0.5, -21)
				avatar:SetAttribute("UserId", item.UserId)
				corner(avatar, 21)
				avatar.Parent = row
				fetchThumbnail(item.UserId, avatar)
				local name = text(row, "Name", 17, COLOR_TEXT, Enum.TextXAlignment.Left)
				name.FontFace = FONT_BLACK
				name.Position = UDim2.fromOffset(54, 0)
				name.TextTruncate = Enum.TextTruncate.None
				-- 초대 버튼 0.224, 로비 0.112 는 기존 폭의 70%입니다. 둘 다 오른쪽에 붙여 이름 칸을 넓힙니다.
				name.Size = UDim2.new(0.664, -66, 1, 0)
				name.Text = item.Name
				if item.Friend then
					local icon = Instance.new("ImageLabel")
					icon.Name = "FriendIcon"
					icon.BackgroundTransparency = 1
					icon.AnchorPoint = Vector2.new(0.5, 0.5)
					icon.Position = UDim2.new(1, 0, 0, 0)
					icon.Size = UDim2.fromOffset(16, 16)
					icon.ZIndex = avatar.ZIndex + 2
					icon.Parent = avatar
					if not ItemIconUtil.apply(icon, UIIconIds.Player) then
						icon.Visible = false
					end
					icon.ImageColor3 = COLOR_MINT
				end
				local where = text(row, "Where", 14, COLOR_MUTED, Enum.TextXAlignment.Center)
				where.AnchorPoint = Vector2.new(1, 0.5)
				where.Position = UDim2.new(0.776, -6, 0.5, 0)
				where.Size = UDim2.new(0.112, 0, 1, 0)
				where.Text = t(Keys.StatusLobby)
				local send = button(row, "Send", UDim2.new(0.224, 0, 0, 42), "Mint", 13)
				send.AnchorPoint = Vector2.new(1, 0.5)
				send.Position = UDim2.fromScale(1, 0.5)
				send.TextTruncate = Enum.TextTruncate.None
				send.TextWrapped = true
				send.TextYAlignment = Enum.TextYAlignment.Center
				local sendPad = send:FindFirstChildOfClass("UIPadding")
				if sendPad ~= nil then
					sendPad.PaddingLeft = UDim.new(0, 4)
					sendPad.PaddingRight = UDim.new(0, 4)
				end
				send.Text = t(Keys.InviteSend)
				bind(send, function()
					guarded(`Invite{item.UserId}`, function()
						local sent = request("Invite", { UserId = item.UserId })
						if sent.Ok or sent.Reason == "AlreadyInvited" then
							inviteHideUntil[item.UserId] = os.clock() + INVITE_HIDE_SECONDS
							row:Destroy()
							local left = false
							for _, child in rows:GetChildren() do
								if child:IsA("GuiObject") and child ~= status then
									left = true
									break
								end
							end
							status.Visible = not left
							kick()
							return
						end
						SoundManager.playSfx("UIError")
						showToast(reasonText(sent.Reason), nil, COLOR_CORAL)
					end)
				end)
			end
			status.Text = t(Keys.InviteNone)
			status.Visible = #shown == 0
		end)
	end
	inviteListRefresh = kick
	local added = Players.PlayerAdded:Connect(function()
		kick()
	end)
	local removed = Players.PlayerRemoving:Connect(function()
		kick()
	end)
	card.Destroying:Connect(function()
		if inviteListRefresh == kick then
			inviteListRefresh = nil
		end
		added:Disconnect()
		removed:Disconnect()
	end)
	task.spawn(function()
		while card.Parent ~= nil do
			task.wait(INVITE_LIST_POLL_SECONDS)
			if card.Parent == nil then
				break
			end
			kick()
		end
	end)
	kick()
end

-- 받은 초대(하나씩)

local showNextInvite: () -> ()

local function answerInvite(invite: any, accept: boolean)
	showingInvite = nil
	if refs ~= nil then
		refs.InviteCard.Visible = false
	end
	guarded("InviteAnswer", function()
		local result = request("InviteAnswer", {
			InviteId = invite.Id,
			PartyId = invite.PartyId,
			Accept = accept,
			AreaId = invite.AreaId,
			Stage = invite.Stage,
		})
		if accept then
			if result.Ok then
				SoundManager.playSfx("UIConfirm")
				applyParty(result.Party)
				currentView = "Room"
				GuiController.showRaidParty()
				renderAll()
			elseif result.Reason == "DestinationChanged" and typeof(result.Info) == "table" then
				local info = result.Info
				local changed = table.clone(invite)
				changed.AreaId = info.AreaId
				changed.Stage = info.Stage
				changed.Info = info
				changed.Occupied = result.Occupied or invite.Occupied
				changed.Changed = true
				table.insert(inviteQueue, 1, changed)
			elseif result.Reason == "FriendCheck" or result.Reason == "Store" or result.Reason == "Unknown" then
				table.insert(inviteQueue, 1, invite)
				SoundManager.playSfx("UIError")
				showToast(reasonText(result.Reason), nil, COLOR_CORAL)
			else
				SoundManager.playSfx("UIError")
				showToast(reasonText(result.Reason), nil, COLOR_CORAL)
			end
		end
		task.defer(showNextInvite)
	end)
end

showNextInvite = function()
	local ui = refs
	if ui == nil or showingInvite ~= nil or party ~= nil then
		return
	end
	local invite = table.remove(inviteQueue, 1)
	if invite == nil then
		return
	end
	showingInvite = invite
	local card = ui.InviteCard
	for _, child in card:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	local stack = frame(card, "Stack", UDim2.fromOffset(0, 0), UDim2.fromScale(1, 0))
	stack.AutomaticSize = Enum.AutomaticSize.Y
	list(stack, Enum.FillDirection.Vertical, 8)
	local title = dialogText(stack, if invite.Changed then t(Keys.DestChangedTitle) else t(Keys.InviteReceiveTitle), 18, COLOR_TEXT, 1)
	title.FontFace = FONT_BLACK
	dialogText(stack, t(Keys.InviteFrom, { name = invite.FromName or "" }), 15, COLOR_MUTED, 2)
	local stage = dialogText(stack, stageName(invite.AreaId, invite.Stage), 20, COLOR_TEXT, 3)
	stage.FontFace = FONT_BLACK
	local info = invite.Info or {}
	dialogText(stack, t(Keys.InviteInfo, { count = invite.Occupied or 0, max = MAX_MEMBERS, tier = info.TowerTier or 0 }), 14, COLOR_MINT, 4)
	if invite.TierBlocked then
		dialogText(stack, t(Keys.InviteTierBlocked), 14, COLOR_CORAL, 6)
	end
	local row = frame(stack, "Buttons", UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 42))
	row.LayoutOrder = 10
	list(row, Enum.FillDirection.Horizontal, 8)
	local decline = button(row, "Decline", UDim2.new(0.5, -4, 1, 0), "Dark", 15)
	decline.LayoutOrder = 1
	decline.Text = t(Keys.Decline)
	bind(decline, function()
		answerInvite(invite, false)
	end)
	local accept = button(row, "Accept", UDim2.new(0.5, -4, 1, 0), "Mint", 15)
	accept.LayoutOrder = 2
	accept.Text = t(Keys.JoinRoom)
	styleButton(accept, "Mint", not invite.TierBlocked)
	bind(accept, function()
		answerInvite(invite, true)
	end)
	card.Visible = true
	SoundManager.playSfx("UIOpen")
	local expiresIn = (tonumber(invite.ExpiresAt) or 0) - os.time()
	if expiresIn > 0 then
		task.delay(math.min(expiresIn, 600), function()
			if showingInvite == invite then
				showingInvite = nil
				card.Visible = false
				showNextInvite()
			end
		end)
	end
end

-- 재시도 배너

local function renderTicket(ui: Refs)
	local active = ticket ~= nil and ticket.State ~= "Ended"
	ui.TicketBar.Visible = active and party == nil
	if active then
		ui.TicketText.Text = `{t(Keys.TicketTitle)}  {stageName(ticket.AreaId, ticket.Stage)}`
		ui.TicketRetry.Text = t(Keys.RetrySame)
		ui.TicketDismiss.Text = t(Keys.Dismiss)
	end
end

local function beginTravel(): boolean
	local LoadingSessionController = require(Controllers:WaitForChild("LoadingSessionController"))
	local function restore()
		local LobbyArrowController = require(Controllers:WaitForChild("LobbyArrowController"))
		LobbyArrowController.setTraveling(false)
	end
	if not LoadingSessionController.beginTravel(restore, "Game") then
		return false
	end
	closeDialog()
	if GuiController.getCurrent() == "RaidParty" then
		GuiController.showMainDeck()
	end
	task.spawn(function()
		require(Controllers:WaitForChild("SettingsController")).flushForTeleport()
	end)
	require(Controllers:WaitForChild("LobbyArrowController")).setTraveling(true)
	LoadingSessionController.markTraveling()
	return true
end

local function retryTicket()
	guarded("RetryMatch", function()
		local result = request("RetryMatch")
		if not result.Ok then
			SoundManager.playSfx("UIError")
			if result.Reason == "MatchEnded" or result.Reason == "NoTicket" then
				ticket = nil
				request("DismissTicket")
				showToast(t(Keys.Notice.MatchMatchEnded), nil, COLOR_CORAL)
			else
				showToast(reasonText(result.Reason), nil, COLOR_CORAL)
			end
			renderAll()
		end
	end)
end

-- 화면 전환

showView = function(view: View)
	currentView = view
	if view == "Create" and selectedStage == nil then
		selectedStage = defaultStage()
	end
	if view == "Recruit" then
		loadList(true)
	end
	renderAll()
end

renderAll = function()
	local ui = refs
	if ui == nil then
		return
	end
	refreshMyTier()
	if party ~= nil and currentView == "Recruit" then
		currentView = "Room"
	elseif party == nil and currentView == "Room" then
		currentView = "Recruit"
	end
	ui.Recruit.Visible = currentView == "Recruit"
	ui.RecruitFooter.Visible = currentView == "Recruit"
	ui.Create.Visible = currentView == "Create"
	ui.CreateFooter.Visible = currentView == "Create"
	ui.Room.Visible = currentView == "Room"
	ui.RoomFooter.Visible = currentView == "Room"
	ui.TierLabel.Text = t(Keys.MyTier, { tier = myTier })
	if currentView == "Room" then
		ui.Title.Text = t(Keys.TitleRoom)
		ui.VisibilityButton.Visible = party ~= nil
		if party ~= nil then
			local label = if party.Visibility == "Public" then t(Keys.VisibilityPublic) else t(Keys.VisibilityInviteOnly)
			ui.VisibilityButton.Text = if isLeader() then `{label} ▾` else label
			styleButton(ui.VisibilityButton, "Purple", isLeader())
		end
		renderRoom(ui)
	elseif currentView == "Create" then
		ui.Title.Text = if createMode == "Change" then t(Keys.ChangeTitle) else t(Keys.TitleCreate)
		ui.VisibilityButton.Visible = false
		renderCreate(ui)
	else
		ui.Title.Text = t(Keys.TitleRecruit)
		ui.VisibilityButton.Visible = false
		ui.EligibleButton.Text = `{if eligibleOnly then "☑" else "☐"} {t(Keys.EligibleOnly)}`
		ui.RefreshButton.Text = t(Keys.Refresh)
		ui.QuickButton.Text = t(Keys.QuickJoin)
		ui.CreateButton.Text = t(Keys.CreateParty)
		renderChips(ui)
		renderList(ui)
	end
	renderTicket(ui)
end

-- 빌드

local function applyScale(ui: Refs)
	local host = ui.Panel.Parent :: GuiObject
	local size = host.AbsoluteSize
	if size.X < 1 or size.Y < 1 then
		return
	end
	ui.PanelScale.Scale = math.clamp(math.min(size.X * 0.96 / DESIGN_WIDTH, size.Y * 0.94 / DESIGN_HEIGHT), 0.4, 1.3)
end

local function buildMemberRow(parent: Instance, index: number): MemberRow
	local row = frame(parent, `Member{index}`, UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, MEMBER_ROW_HEIGHT), COLOR_CARD)
	row.LayoutOrder = index
	corner(row, 10)
	padding(row, 10, 4)
	local avatar = Instance.new("ImageLabel")
	avatar.Name = "Avatar"
	avatar.BackgroundColor3 = COLOR_CARD_DARK
	avatar.Size = UDim2.fromOffset(40, 40)
	avatar.Position = UDim2.new(0, 0, 0.5, -20)
	corner(avatar, 20)
	avatar.Parent = row
	local name = text(row, "Name", 17, COLOR_TEXT, Enum.TextXAlignment.Left)
	name.FontFace = FONT_BLACK
	name.Position = UDim2.fromOffset(50, 0)
	name.Size = UDim2.new(0.42, -50, 1, 0)
	local tag = text(row, "Tag", 12, COLOR_GOLD, Enum.TextXAlignment.Center)
	tag.Position = UDim2.fromScale(0.42, 0.22)
	tag.Size = UDim2.fromScale(0.18, 0.56)
	tag.TextTruncate = Enum.TextTruncate.AtEnd
	tag.BackgroundColor3 = COLOR_PURPLE
	tag.BackgroundTransparency = 0
	corner(tag, 8)
	local tier = text(row, "Tier", 15, COLOR_MUTED, Enum.TextXAlignment.Center)
	tier.Position = UDim2.fromScale(0.61, 0)
	tier.Size = UDim2.fromScale(0.14, 1)
	local status = text(row, "Status", 14, COLOR_MINT, Enum.TextXAlignment.Center)
	status.FontFace = FONT_BLACK
	status.AnchorPoint = Vector2.new(1, 0.5)
	status.Position = UDim2.fromScale(1, 0.5)
	status.Size = UDim2.new(0.24, 0, 0, 32)
	status.BackgroundColor3 = COLOR_CARD_DARK
	status.BackgroundTransparency = 0
	corner(status, 8)
	local transfer = button(row, "Transfer", UDim2.new(0.168, 0, 0, 34), "Purple", 13)
	transfer.AnchorPoint = Vector2.new(1, 0.5)
	transfer.Position = UDim2.fromScale(1, 0.5)
	transfer.Visible = false
	transfer.TextTruncate = Enum.TextTruncate.AtEnd
	stroke(transfer, COLOR_MINT, 1)
	bind(transfer, function()
		local userId = transfer:GetAttribute("UserId")
		local displayName = transfer:GetAttribute("DisplayName")
		if typeof(userId) ~= "number" then
			return
		end
		confirmTransfer(userId, if typeof(displayName) == "string" then displayName else "")
	end)
	local invite = button(row, "Invite", UDim2.new(ACTION_WIDTH, 0, 0, 34), "Dark", 14)
	invite.AnchorPoint = Vector2.new(1, 0.5)
	invite.Position = UDim2.fromScale(1, 0.5)
	stroke(invite, COLOR_PANEL_EDGE, 1)
	bind(invite, function()
		openInviteSend()
	end)
	return { Frame = row, Avatar = avatar, Name = name, Tag = tag, Tier = tier, Status = status, Transfer = transfer, Invite = invite }
end

local function build(playerGui: PlayerGui): Refs
	for _, name in { SCREEN_GUI_NAME, OVERLAY_GUI_NAME } do
		local existing = playerGui:FindFirstChild(name)
		if existing ~= nil then
			existing:Destroy()
		end
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = SCREEN_GUI_NAME
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.ClipToDeviceSafeArea = true
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 30
	gui.Enabled = false

	local host = frame(gui, "SafeHost", UDim2.fromOffset(0, 0), UDim2.fromScale(1, 1))
	local panel = frame(host, "MainPanel", UDim2.fromScale(0.5, 0.5), UDim2.fromOffset(DESIGN_WIDTH, DESIGN_HEIGHT), COLOR_PANEL)
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	corner(panel, 18)
	stroke(panel, COLOR_PANEL_EDGE, 2)
	local panelScale = Instance.new("UIScale")
	panelScale.Parent = panel

	-- 헤더
	local header = frame(panel, "Header", UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, HEADER_HEIGHT))
	padding(header, 20, 8)
	local title = text(header, "Title", 24, COLOR_TEXT, Enum.TextXAlignment.Left)
	title.FontFace = FONT_BLACK
	title.Size = UDim2.new(0, 260, 1, 0)
	local infoButton = button(header, "RaidInfo", UDim2.fromOffset(30, 30), "Dark", 20)
	infoButton.Position = UDim2.new(0, 263, 0.5, -15)
	infoButton.Text = "i"
	infoButton.TextColor3 = COLOR_MINT
	corner(infoButton, 15)
	stroke(infoButton, COLOR_MINT, 1)
	bind(infoButton, function()
		showRaidInfo()
	end)
	local visibility = button(header, "Visibility", UDim2.fromOffset(170, 34), "Purple", 15)
	visibility.Position = UDim2.new(0, 300, 0.5, -17)
	corner(visibility, 17)
	local tierLabel = text(header, "Tier", 15, COLOR_MINT, Enum.TextXAlignment.Right)
	tierLabel.AnchorPoint = Vector2.new(1, 0)
	tierLabel.Position = UDim2.new(1, -50, 0, 0)
	tierLabel.Size = UDim2.new(0, 220, 1, 0)
	local close = button(header, "Close", UDim2.fromOffset(36, 36), "Dark", 20)
	close.AnchorPoint = Vector2.new(1, 0.5)
	close.Position = UDim2.fromScale(1, 0.5)
	close.Text = ""
	local closeIcon = Instance.new("ImageLabel")
	closeIcon.BackgroundTransparency = 1
	closeIcon.Size = UDim2.fromScale(0.7, 0.7)
	closeIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	closeIcon.Position = UDim2.fromScale(0.5, 0.5)
	closeIcon.ScaleType = Enum.ScaleType.Fit
	closeIcon.Parent = close
	if not ItemIconUtil.apply(closeIcon, UIIconIds.Close) then
		close.Text = "X"
	end

	local bodyPosition = UDim2.fromOffset(20, HEADER_HEIGHT)
	local bodySize = UDim2.new(1, -40, 1, -(HEADER_HEIGHT + FOOTER_HEIGHT))
	local footerPosition = UDim2.new(0, 20, 1, -FOOTER_HEIGHT)
	local footerSize = UDim2.new(1, -40, 0, FOOTER_HEIGHT - 12)

	-- 모집 목록
	local recruit = frame(panel, "Recruit", bodyPosition, bodySize)
	local chips = Instance.new("ScrollingFrame")
	chips.Name = "Chips"
	chips.BackgroundTransparency = 1
	chips.BorderSizePixel = 0
	chips.Size = UDim2.new(1, -200, 0, 40)
	chips.ScrollingDirection = Enum.ScrollingDirection.X
	chips.ScrollBarThickness = 0
	chips.AutomaticCanvasSize = Enum.AutomaticSize.X
	chips.CanvasSize = UDim2.fromOffset(0, 0)
	chips.Parent = recruit
	local chipLayout = list(chips, Enum.FillDirection.Horizontal, 8)
	chipLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	local eligible = button(recruit, "Eligible", UDim2.fromOffset(190, 34), "Dark", 14)
	eligible.AnchorPoint = Vector2.new(1, 0)
	eligible.Position = UDim2.new(1, 0, 0, 3)
	local listFrame = Instance.new("ScrollingFrame")
	listFrame.Name = "List"
	listFrame.BackgroundColor3 = COLOR_CARD_DARK
	listFrame.BorderSizePixel = 0
	listFrame.Position = UDim2.fromOffset(0, 48)
	listFrame.Size = UDim2.new(1, 0, 1, -56)
	listFrame.ScrollBarThickness = 6
	listFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
	listFrame.CanvasSize = UDim2.fromOffset(0, 0)
	listFrame.Parent = recruit
	corner(listFrame, 12)
	padding(listFrame, 8, 8)
	list(listFrame, Enum.FillDirection.Vertical, 6)
	local empty = frame(recruit, "Empty", UDim2.new(0.5, 0, 0.5, 24), UDim2.fromOffset(460, 110))
	empty.AnchorPoint = Vector2.new(0.5, 0.5)
	local emptyText = text(empty, "Text", 16, COLOR_MUTED, Enum.TextXAlignment.Center)
	emptyText.Size = UDim2.new(1, 0, 0, 40)
	emptyText.TextWrapped = true
	local emptyCreate = button(empty, "Create", UDim2.new(0.8, 0, 0, 44), "Mint", 16)
	emptyCreate.Position = UDim2.new(0.1, 0, 0, 56)

	local recruitFooter = frame(panel, "RecruitFooter", footerPosition, footerSize)
	local refresh = button(recruitFooter, "Refresh", UDim2.new(0, 140, 1, 0), "Dark", 15)
	stroke(refresh, COLOR_PANEL_EDGE, 1)
	local createButton = button(recruitFooter, "Create", UDim2.new(0, 220, 1, 0), "Mint", 18)
	createButton.AnchorPoint = Vector2.new(1, 0)
	createButton.Position = UDim2.fromScale(1, 0)
	local quick = button(recruitFooter, "Quick", UDim2.new(0, 200, 1, 0), "Purple", 18)
	quick.AnchorPoint = Vector2.new(1, 0)
	quick.Position = UDim2.new(1, -232, 0, 0)

	-- 만들기 / 변경
	local create = frame(panel, "Create", bodyPosition, bodySize)
	local stageCards = Instance.new("ScrollingFrame")
	stageCards.Name = "StageCards"
	stageCards.BackgroundTransparency = 1
	stageCards.BorderSizePixel = 0
	stageCards.Position = UDim2.fromOffset(0, 0)
	stageCards.Size = UDim2.new(1, 0, 0, CREATE_SLOT_SIZE + CREATE_SLOT_PAD * 2 + CREATE_SCROLLBAR)
	stageCards.ScrollingDirection = Enum.ScrollingDirection.X
	stageCards.ScrollBarThickness = CREATE_SCROLLBAR
	stageCards.AutomaticCanvasSize = Enum.AutomaticSize.X
	stageCards.CanvasSize = UDim2.fromOffset(0, 0)
	stageCards.Parent = create
	-- 스크롤 영역이 슬롯 외곽선(위·왼쪽)을 잘라내지 않도록 안쪽 여백을 둡니다.
	local stagePad = Instance.new("UIPadding")
	stagePad.PaddingTop = UDim.new(0, CREATE_SLOT_PAD)
	stagePad.PaddingBottom = UDim.new(0, CREATE_SLOT_PAD)
	stagePad.PaddingLeft = UDim.new(0, CREATE_SLOT_PAD)
	stagePad.PaddingRight = UDim.new(0, CREATE_SLOT_PAD)
	stagePad.Parent = stageCards
	local stageLayout = list(stageCards, Enum.FillDirection.Horizontal, 12)
	stageLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	local visibilityRow = frame(create, "VisibilityRow", UDim2.new(0, 0, 1, -44), UDim2.new(1, 0, 0, 44))
	local rowLayout = list(visibilityRow, Enum.FillDirection.Horizontal, 12)
	rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	local publicButton = button(visibilityRow, "Public", UDim2.new(0.5, -6, 1, 0), "Mint", 15)
	publicButton.LayoutOrder = 1
	local inviteOnlyButton = button(visibilityRow, "InviteOnly", UDim2.new(0.5, -6, 1, 0), "Dark", 15)
	inviteOnlyButton.LayoutOrder = 2
	inviteOnlyButton.TextWrapped = true
	inviteOnlyButton.TextTruncate = Enum.TextTruncate.AtEnd
	local createNotice = text(create, "Notice", 15, COLOR_MUTED, Enum.TextXAlignment.Center)
	createNotice.AnchorPoint = Vector2.new(0, 1)
	createNotice.Position = UDim2.new(0, 0, 1, 0)
	createNotice.Size = UDim2.new(1, 0, 0, 40)
	createNotice.TextWrapped = true
	createNotice.Visible = false
	local createFooter = frame(panel, "CreateFooter", footerPosition, footerSize)
	local back = button(createFooter, "Back", UDim2.new(0, 160, 1, 0), "Dark", 16)
	stroke(back, COLOR_PANEL_EDGE, 1)
	local confirmCreateButton = button(createFooter, "Confirm", UDim2.new(0, 240, 1, 0), "Mint", 18)
	confirmCreateButton.AnchorPoint = Vector2.new(1, 0)
	confirmCreateButton.Position = UDim2.fromScale(1, 0)

	-- 대기실
	local room = frame(panel, "Room", bodyPosition, bodySize)
	local ROOM_LEFT_WIDTH = 290
	local ROOM_INFO_HEIGHT = 172
	local ROOM_INFO_BOTTOM = 8
	local roomLeftHeight = DESIGN_HEIGHT - HEADER_HEIGHT - FOOTER_HEIGHT - 6
	-- 정보 묶음을 아래에 붙인 뒤, 남는 높이만큼 초상화를 키웁니다. 가로는 290이라 높이가 290이면 1:1 입니다.
	local portraitHeight = math.min(ROOM_LEFT_WIDTH, roomLeftHeight - ROOM_INFO_HEIGHT - ROOM_INFO_BOTTOM - 4)
	local left = frame(room, "Destination", UDim2.fromOffset(0, 0), UDim2.new(0, ROOM_LEFT_WIDTH, 1, -6), COLOR_CARD_DARK)
	corner(left, 14)
	stroke(left, COLOR_PANEL_EDGE, 1)
	local bossImage = Instance.new("ImageLabel")
	bossImage.Name = "Boss"
	bossImage.BackgroundColor3 = COLOR_CARD
	bossImage.Size = UDim2.new(1, 0, 0, portraitHeight)
	bossImage.ScaleType = Enum.ScaleType.Crop
	bossImage.Parent = left
	corner(bossImage, 14)
	local info = frame(left, "Info", UDim2.new(0, 0, 1, -ROOM_INFO_BOTTOM), UDim2.new(1, 0, 0, ROOM_INFO_HEIGHT))
	info.AnchorPoint = Vector2.new(0, 1)
	local stageTitle = text(info, "Stage", 18, COLOR_TEXT, Enum.TextXAlignment.Left)
	stageTitle.FontFace = FONT_BLACK
	stageTitle.Position = UDim2.fromOffset(12, 0)
	stageTitle.Size = UDim2.new(1, -24, 0, 26)
	stageTitle.TextTruncate = Enum.TextTruncate.None
	stageTitle.TextWrapped = false
	local change = button(info, "Change", UDim2.fromOffset(72, 26), "Purple", 14)
	change.AnchorPoint = Vector2.new(1, 0)
	change.Position = UDim2.new(1, -10, 0, 28)
	stroke(change, COLOR_MINT, 1)
	local bossLabel = text(info, "BossName", 14, COLOR_GOLD, Enum.TextXAlignment.Left)
	bossLabel.Position = UDim2.fromOffset(12, 28)
	bossLabel.Size = UDim2.new(1, -96, 0, 18)
	local conditions: { TextLabel } = {}
	for index = 1, 3 do
		local line = text(info, `Cond{index}`, 14, if index == 3 then COLOR_GOLD else COLOR_TEXT, Enum.TextXAlignment.Left)
		line.Position = UDim2.fromOffset(10, 56 + (index - 1) * 30)
		line.Size = UDim2.new(1, -20, 0, 26)
		line.BackgroundColor3 = COLOR_CARD
		line.BackgroundTransparency = 0
		corner(line, 8)
		padding(line, 10, 0)
		table.insert(conditions, line)
	end
	local passReward = text(info, "CondPass", 14, COLOR_TEXT, Enum.TextXAlignment.Left)
	passReward.Position = UDim2.fromOffset(10, 56 + 3 * 30)
	passReward.Size = UDim2.new(1, -20, 0, 26)
	passReward.BackgroundColor3 = COLOR_CARD
	passReward.BackgroundTransparency = 0
	passReward.TextTruncate = Enum.TextTruncate.None
	passReward.TextWrapped = false
	corner(passReward, 8)
	padding(passReward, 10, 0)

	local right = frame(room, "Right", UDim2.fromOffset(306, 0), UDim2.new(1, -306, 1, -6))
	local membersTitle = text(right, "MembersTitle", 18, COLOR_TEXT, Enum.TextXAlignment.Left)
	membersTitle.FontFace = FONT_BLACK
	membersTitle.Size = UDim2.new(1, 0, 0, 26)
	local memberList = frame(right, "Members", UDim2.fromOffset(0, 30), UDim2.new(1, 0, 0, MAX_MEMBERS * (MEMBER_ROW_HEIGHT + 6)))
	list(memberList, Enum.FillDirection.Vertical, 6)
	local memberRows: { MemberRow } = {}
	for index = 1, MAX_MEMBERS do
		table.insert(memberRows, buildMemberRow(memberList, index))
	end
	local deckTop = 30 + MAX_MEMBERS * (MEMBER_ROW_HEIGHT + 6) + 4
	local deckBlock = frame(right, "Deck", UDim2.fromOffset(0, deckTop), UDim2.new(1, 0, 0, 86), COLOR_CARD_DARK)
	corner(deckBlock, 12)
	stroke(deckBlock, COLOR_PANEL_EDGE, 1)
	padding(deckBlock, 12, 6)
	local deckTitle = text(deckBlock, "Title", 15, COLOR_TEXT, Enum.TextXAlignment.Left)
	deckTitle.FontFace = FONT_BLACK
	deckTitle.Size = UDim2.new(0.5, 0, 0, 20)
	deckTitle.Text = t(Keys.MyRaidDeck)
	local deckWarning = text(deckBlock, "Warning", 12, COLOR_MUTED, Enum.TextXAlignment.Left)
	deckWarning.Position = UDim2.fromScale(0.5, 0)
	deckWarning.Size = UDim2.new(0.5, 0, 0, 20)
	deckWarning.TextXAlignment = Enum.TextXAlignment.Right
	local iconRow = frame(deckBlock, "Icons", UDim2.fromOffset(0, 24), UDim2.new(1, -112, 1, -24))
	local iconLayout = list(iconRow, Enum.FillDirection.Horizontal, 4)
	iconLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	local deckIcons: { ImageLabel } = {}
	for index = 1, RaidDeck.SLOT_COUNT do
		local icon = Instance.new("ImageLabel")
		icon.Name = `Slot{index}`
		icon.LayoutOrder = index
		icon.BackgroundColor3 = COLOR_CARD
		icon.Size = UDim2.fromOffset(40, 40)
		icon.ScaleType = Enum.ScaleType.Fit
		corner(icon, 6)
		stroke(icon, COLOR_PANEL_EDGE, 1)
		icon.Parent = iconRow
		table.insert(deckIcons, icon)
	end
	local editDeck = button(deckBlock, "EditDeck", UDim2.fromOffset(104, 36), "Purple", 14)
	editDeck.AnchorPoint = Vector2.new(1, 0.5)
	editDeck.Position = UDim2.new(1, 0, 0.5, 10)

	local daily = frame(right, "DailyRewards", UDim2.fromOffset(0, deckTop + 94), UDim2.new(1, 0, 1, -deckTop - 94), COLOR_CARD_DARK)
	daily.ClipsDescendants = true
	corner(daily, 12)
	stroke(daily, COLOR_PANEL_EDGE, 1)
	padding(daily, 10, 6)
	local dailyTitle = text(daily, "Title", 15, COLOR_TEXT, Enum.TextXAlignment.Left)
	dailyTitle.Size = UDim2.new(1, 0, 0, 22)
	local dailySlots = {}
	for index = 1, RaidDailyReward.STEPS do
		local card = frame(daily, `Step{index}`, UDim2.new((index - 1) / 3, 2, 0, 28), UDim2.new(1 / 3, -6, 0, 70), COLOR_CARD)
		corner(card, 8)
		local edge = stroke(card, COLOR_PANEL_EDGE, 1)
		local iconHost = frame(card, "IconHost", UDim2.fromOffset(6, 6), UDim2.fromOffset(34, 34))
		iconHost.BackgroundTransparency = 1
		local icon = Instance.new("ImageLabel")
		icon.Name = "Icon"
		icon.BackgroundTransparency = 1
		icon.Size = UDim2.fromScale(1, 1)
		icon.Parent = iconHost
		local count = text(card, "Count", 14, COLOR_GOLD, Enum.TextXAlignment.Left)
		count.Position = UDim2.fromOffset(44, 6)
		count.Size = UDim2.new(1, -48, 0, 32)
		count.TextTruncate = Enum.TextTruncate.None
		local status = text(card, "Status", 12, COLOR_MUTED, Enum.TextXAlignment.Center)
		status.Position = UDim2.fromOffset(2, 44)
		status.Size = UDim2.new(1, -4, 0, 22)
		status.TextTruncate = Enum.TextTruncate.None
		status.TextWrapped = true
		table.insert(dailySlots, { Icon = icon, Count = count, Status = status, Edge = edge })
	end
	local dailyNote = text(daily, "Note", 11, COLOR_MUTED, Enum.TextXAlignment.Center)
	dailyNote.Position = UDim2.fromOffset(0, 102)
	dailyNote.Size = UDim2.new(1, 0, 0, 32)
	dailyNote.TextTruncate = Enum.TextTruncate.None
	dailyNote.TextWrapped = true
	dailyNote.Text = t("UI.RaidParty.DailyNote")

	local roomFooter = frame(panel, "RoomFooter", footerPosition, footerSize)
	local leave = button(roomFooter, "Leave", UDim2.new(0, 150, 1, 0), "Dark", 15)
	stroke(leave, COLOR_PANEL_EDGE, 1)
	local costNote = text(roomFooter, "CostNote", 14, COLOR_MUTED, Enum.TextXAlignment.Left)
	costNote.Position = UDim2.fromOffset(166, 0)
	costNote.Size = UDim2.new(1, -420, 0.5, 0)
	local orbNote = text(roomFooter, "OrbNote", 12, COLOR_CORAL, Enum.TextXAlignment.Left)
	orbNote.Position = UDim2.new(0, 166, 0.5, 0)
	orbNote.Size = UDim2.new(1, -420, 0.5, 0)
	local action = button(roomFooter, "Action", UDim2.new(0, 240, 1, 0), "Mint", 20)
	action.AnchorPoint = Vector2.new(1, 0)
	action.Position = UDim2.fromScale(1, 0)

	-- 오버레이
	local overlay = Instance.new("ScreenGui")
	overlay.Name = OVERLAY_GUI_NAME
	overlay.ResetOnSpawn = false
	overlay.IgnoreGuiInset = false
	overlay.ClipToDeviceSafeArea = true
	overlay.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	overlay.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	overlay.DisplayOrder = 40
	overlay.Enabled = true
	local dialogLayer = frame(overlay, "Dialog", UDim2.fromOffset(0, 0), UDim2.fromScale(1, 1))
	dialogLayer.Visible = false
	dialogLayer.ZIndex = 10

	local inviteCard = frame(overlay, "Invite", UDim2.new(1, -12, 0.5, 0), UDim2.fromOffset(330, 0), COLOR_PANEL)
	inviteCard.AnchorPoint = Vector2.new(1, 0.5)
	inviteCard.AutomaticSize = Enum.AutomaticSize.Y
	inviteCard.Visible = false
	corner(inviteCard, 14)
	stroke(inviteCard, COLOR_PANEL_EDGE, 2)
	padding(inviteCard, 14, 12)
	local inviteScale = Instance.new("UIScale")
	inviteScale.Parent = inviteCard

	local toast = frame(overlay, "Toast", UDim2.new(0.5, 0, 0, 12), UDim2.fromOffset(520, 0), COLOR_PANEL)
	toast.AnchorPoint = Vector2.new(0.5, 0)
	toast.AutomaticSize = Enum.AutomaticSize.Y
	toast.Visible = false
	corner(toast, 12)
	stroke(toast, COLOR_MINT, 2)
	padding(toast, 16, 10)
	list(toast, Enum.FillDirection.Vertical, 4)
	local toastTitle = text(toast, "Title", 17, COLOR_TEXT, Enum.TextXAlignment.Center)
	toastTitle.FontFace = FONT_BLACK
	toastTitle.LayoutOrder = 1
	toastTitle.Size = UDim2.fromScale(1, 0)
	toastTitle.AutomaticSize = Enum.AutomaticSize.Y
	toastTitle.TextWrapped = true
	toastTitle.TextTruncate = Enum.TextTruncate.None
	local toastBody = text(toast, "Body", 14, COLOR_MUTED, Enum.TextXAlignment.Center)
	toastBody.LayoutOrder = 2
	toastBody.Size = UDim2.fromScale(1, 0)
	toastBody.AutomaticSize = Enum.AutomaticSize.Y
	toastBody.TextWrapped = true
	toastBody.TextTruncate = Enum.TextTruncate.None

	local ticketBar = frame(overlay, "Ticket", UDim2.new(0.5, 0, 1, -12), UDim2.fromOffset(620, 52), COLOR_PANEL)
	ticketBar.AnchorPoint = Vector2.new(0.5, 1)
	ticketBar.Visible = false
	corner(ticketBar, 12)
	stroke(ticketBar, COLOR_CORAL, 2)
	padding(ticketBar, 12, 6)
	local ticketText = text(ticketBar, "Text", 14, COLOR_TEXT, Enum.TextXAlignment.Left)
	ticketText.Size = UDim2.new(1, -300, 1, 0)
	local ticketRetry = button(ticketBar, "Retry", UDim2.new(0, 190, 1, 0), "Mint", 14)
	ticketRetry.AnchorPoint = Vector2.new(1, 0)
	ticketRetry.Position = UDim2.new(1, -96, 0, 0)
	local ticketDismiss = button(ticketBar, "Dismiss", UDim2.new(0, 88, 1, 0), "Dark", 14)
	ticketDismiss.AnchorPoint = Vector2.new(1, 0)
	ticketDismiss.Position = UDim2.fromScale(1, 0)

	gui.Parent = playerGui
	overlay.Parent = playerGui

	local ui: Refs = {
		Gui = gui,
		Overlay = overlay,
		Panel = panel,
		PanelScale = panelScale,
		Title = title,
		TierLabel = tierLabel,
		VisibilityButton = visibility,
		Recruit = recruit,
		Chips = chips,
		EligibleButton = eligible,
		List = listFrame,
		Empty = empty,
		EmptyText = emptyText,
		EmptyCreate = emptyCreate,
		RecruitFooter = recruitFooter,
		RefreshButton = refresh,
		QuickButton = quick,
		CreateButton = createButton,
		Create = create,
		StageCards = stageCards,
		PublicButton = publicButton,
		InviteOnlyButton = inviteOnlyButton,
		VisibilityRow = visibilityRow,
		CreateNotice = createNotice,
		CreateFooter = createFooter,
		BackButton = back,
		ConfirmCreateButton = confirmCreateButton,
		Room = room,
		BossImage = bossImage,
		StageTitle = stageTitle,
		ChangeButton = change,
		BossLabel = bossLabel,
		CondTier = conditions[1],
		CondCost = conditions[2],
		CondReward = conditions[3],
		CondPass = passReward,
		MembersTitle = membersTitle,
		MemberRows = memberRows,
		DeckIcons = deckIcons,
		DeckWarning = deckWarning,
		EditDeckButton = editDeck,
		DailyTitle = dailyTitle,
		DailySlots = dailySlots,
		RoomFooter = roomFooter,
		LeaveButton = leave,
		CostNote = costNote,
		OrbNote = orbNote,
		ActionButton = action,
		DialogLayer = dialogLayer,
		InviteCard = inviteCard,
		Toast = toast,
		ToastTitle = toastTitle,
		ToastBody = toastBody,
		TicketBar = ticketBar,
		TicketText = ticketText,
		TicketRetry = ticketRetry,
		TicketDismiss = ticketDismiss,
	}

	local function fitOverlay()
		local size = overlay.AbsoluteSize
		inviteScale.Scale = math.clamp(math.min(size.X / 900, size.Y / 480), 0.6, 1.2)
	end
	overlay:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitOverlay)
	fitOverlay()
	host:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		applyScale(ui)
	end)
	applyScale(ui)

	bind(close, function()
		RaidPartyUIController.close()
	end)
	bind(visibility, openVisibilityMenu)
	bind(eligible, function()
		eligibleOnly = not eligibleOnly
		loadList(true)
	end)
	bind(refresh, function()
		loadList(true)
	end)
	bind(quick, function()
		quickJoin({})
	end)
	bind(createButton, function()
		pendingProfileInvite = nil
		pendingRequirePublic = false
		createMode = "Create"
		selectedStage = defaultStage()
		showView("Create")
	end)
	bind(emptyCreate, function()
		pendingProfileInvite = nil
		pendingRequirePublic = false
		createMode = "Create"
		selectedStage = defaultStage()
		showView("Create")
	end)
	bind(publicButton, function()
		selectedVisibility = "Public"
		renderAll()
	end)
	bind(inviteOnlyButton, function()
		if pendingRequirePublic then
			return
		end
		selectedVisibility = "InviteOnly"
		renderAll()
	end)
	bind(back, function()
		pendingProfileInvite = nil
		pendingRequirePublic = false
		local wasChange = createMode == "Change"
		createMode = "Create"
		showView(if wasChange and party ~= nil then "Room" else "Recruit")
	end)
	bind(confirmCreateButton, confirmCreate)
	bind(change, function()
		if party == nil then
			return
		end
		createMode = "Change"
		selectedStage = { AreaId = party.AreaId, Stage = party.Stage }
		showView("Create")
	end)
	bind(editDeck, function()
		if party == nil then
			return
		end
		require(Controllers:WaitForChild("UnitDeckScreenController")).openRaid(party.AreaId)
	end)
	bind(leave, leaveFlow)
	bind(action, onAction)
	bind(ticketRetry, retryTicket)
	bind(ticketDismiss, function()
		ticket = nil
		renderAll()
		task.spawn(request, "DismissTicket")
	end)
	return ui
end

-- 서버 알림

local function onPush(payload: any)
	if typeof(payload) ~= "table" then
		return
	end
	local kind = payload.K
	if kind == "State" then
		applyParty(payload.Party)
		if party ~= nil then
			ticket = nil
		end
		task.defer(showNextInvite)
	elseif kind == "Invite" and typeof(payload.Invite) == "table" then
		local invite = payload.Invite
		if showingInvite ~= nil and showingInvite.Id == invite.Id then
			return
		end
		for _, queued in inviteQueue do
			if queued.Id == invite.Id then
				return
			end
		end
		table.insert(inviteQueue, invite)
		showNextInvite()
	elseif kind == "Notice" and typeof(payload.Code) == "string" then
		local code = payload.Code
		local key = (Keys.Notice :: any)[code]
		if typeof(key) == "string" then
			local good = code == "Reconnected"
			showToast(t(key), nil, if good then COLOR_MINT else COLOR_CORAL)
		elseif string.sub(code, 1, 6) == "Invite" then
			showToast(reasonText(string.sub(code, 7)), nil, COLOR_CORAL)
		end
	elseif kind == "Depart" then
		ticket = nil
		beginTravel()
		task.spawn(function()
			request("TeleportGuiReady")
		end)
	elseif kind == "DepartFailed" then
		local LoadingSessionController = require(Controllers:WaitForChild("LoadingSessionController"))
		local message = if typeof(payload.Message) == "string" then payload.Message else "LD-TELEPORT|"
		LoadingSessionController.failTravel(message)
		ticket = nil
		renderAll()
	elseif kind == "Ticket" and typeof(payload.Ticket) == "table" then
		ticket = nil
		renderAll()
	end
end

local function onSettlement(payload: any)
	if typeof(payload) ~= "table" then
		return
	end
	local areaName = if typeof(payload.AreaName) == "string" then payload.AreaName else (AreaData.getLocalizedName(payload.AreaId) or "")
	local lines = {}
	local firstIds = if typeof(payload.FirstRewardIds) == "table" then payload.FirstRewardIds else {}
	if payload.Kind == "Granted" then
		if (payload.Gold or 0) > 0 then
			table.insert(lines, t(Keys.SettleGold, { amount = CurrencyUtil.format(payload.Gold) }))
		end
		if (payload.PassXp or 0) > 0 then
			table.insert(lines, t(Keys.SettlePassXp, { amount = payload.PassXp }))
		end
		if (payload.OrbSpent or 0) > 0 then
			table.insert(lines, t(Keys.SettleOrb, { amount = payload.OrbSpent }))
		end
		if #firstIds > 0 then
			table.insert(lines, t(Keys.SettleFirst))
		end
		local dailyId = payload.DailyRewardId
		if typeof(dailyId) == "number" and dailyId > 0 then
			local reward = RewardData.getReward(math.floor(dailyId))
			if reward ~= nil and reward.RewardType == Enums.RewardType.Item then
				table.insert(lines, t(Keys.SettleDaily, { amount = CurrencyUtil.format(reward.RewardValue) }))
			end
		end
		SoundManager.playSfx("UIConfirm")
		showToast(t(Keys.SettleGranted, { area = areaName }), table.concat(lines, "  ·  "), COLOR_MINT)
	else
		table.insert(lines, t(Keys.SettleNeedOrb, { amount = payload.ReqOrb or 0 }))
		if #firstIds > 0 then
			table.insert(lines, t(Keys.SettleFirst))
		end
		showToast(t(Keys.SettleShortage, { area = areaName }), table.concat(lines, "  ·  "), COLOR_GOLD)
	end
end

-- 공개 API

function RaidPartyUIController.onStateChanged(listener: (any) -> ()): () -> ()
	table.insert(stateListeners, listener)
	task.spawn(listener, party)
	return function()
		local index = table.find(stateListeners, listener)
		if index ~= nil then
			table.remove(stateListeners, index)
		end
	end
end

function RaidPartyUIController.getParty(): any
	return party
end

function RaidPartyUIController.isInParty(): boolean
	return party ~= nil
end

-- 소속이면 대기실, 아니면 모집 목록을 엽니다. 레이드 입구에서 열면 그 지역으로 목록을 거릅니다.
function RaidPartyUIController.requestAction(action: string, payload: { [string]: any }?): any
	return request(action, payload)
end

-- 프로필의 '파티 만들고 초대'. 성공하면 그 UserId 에게 초대를 한 번만 보냅니다.
function RaidPartyUIController.openCreateForInvite(userId: number, requirePublic: boolean)
	if refs == nil or userId <= 0 then
		return
	end
	pendingProfileInvite = userId
	pendingRequirePublic = requirePublic
	selectedVisibility = "Public"
	createMode = "Create"
	selectedStage = defaultStage()
	currentView = "Create"
	closeDialog()
	if not GuiController.showRaidParty() then
		return
	end
	renderAll()
	if requirePublic then
		local notice = t(Keys.ProfilePublicRequired)
		if notice ~= "" then
			showToast(notice, nil, COLOR_GOLD)
		end
	end
end

function RaidPartyUIController.open(areaId: number?)
	if refs == nil then
		return
	end
	closeDialog()
	if areaId ~= nil and RaidDeck.isRaidArea(areaId) and party == nil then
		if filterAreaId ~= areaId then
			filterAreaId = areaId
			filterStage = nil
		end
	end
	if party ~= nil then
		currentView = "Room"
	elseif currentView ~= "Create" then
		currentView = "Recruit"
	end
	if not GuiController.showRaidParty() then
		return
	end
	if not stateLoaded then
		task.spawn(function()
			local result = request("GetState")
			if result.Ok then
				stateLoaded = true
				if typeof(result.MyTier) == "number" then
					myTier = result.MyTier
				end
				ticket = result.Ticket
				applyParty(result.Party)
			end
		end)
	end
	if party == nil then
		loadList(true)
	end
	renderAll()
end

-- X 는 닫기만 합니다. 파티 소속은 그대로입니다.
function RaidPartyUIController.close()
	closeDialog()
	pendingProfileInvite = nil
	pendingRequirePublic = false
	if createMode == "Change" then
		createMode = "Create"
	end
	if GuiController.getCurrent() == "RaidParty" then
		GuiController.showMainDeck()
	end
end

function RaidPartyUIController.returnFromDeck()
	currentView = if party ~= nil then "Room" else "Recruit"
	GuiController.showRaidParty()
	renderAll()
end

-- 파티 소속 중 일반·나이트·속성 던전 입장을 누르면 '파티에 남기 / 파티 나가기'를 묻습니다.
-- 막았으면 true. 나가기에 성공하면 retry 로 원래 입장을 다시 시도합니다.
function RaidPartyUIController.guardSoloEntry(retry: (() -> ())?): boolean
	if not isInitialized or party == nil then
		return false
	end
	SoundManager.playSfx("UIError")
	showDialog(t(Keys.SoloTitle), { stageName(party.AreaId, party.Stage), t(Keys.SoloBody) }, {
		{ Text = t(Keys.Stay), Style = "Mint" },
		{
			Text = t(Keys.Leave),
			Style = "Coral",
			OnClick = function()
				guarded("Leave", function()
					local current = party
					if current == nil then
						if retry ~= nil then
							task.defer(retry)
						end
						return
					end
					local mode = if isLeader() then (if #current.Members > 1 then "Delegate" else "Disband") else nil
					local result = request("Leave", { Mode = mode })
					if not result.Ok then
						showToast(reasonText(result.Reason), nil, COLOR_CORAL)
						return
					end
					applyParty(nil)
					if retry ~= nil then
						task.defer(retry)
					end
				end)
			end,
		},
	})
	return true
end

-- 서버가 LD-PARTY 로 개인 입장을 거부했을 때 안내합니다.
function RaidPartyUIController.handleEntryError(message: string): boolean
	if not isInitialized or string.sub(message, 1, 8) ~= "LD-PARTY" then
		return false
	end
	if party ~= nil then
		RaidPartyUIController.guardSoloEntry(nil)
	else
		RaidPartyUIController.open(nil)
	end
	return true
end

function RaidPartyUIController.init()
	if isInitialized then
		return
	end
	isInitialized = true
	task.spawn(function()
		local player = localPlayer()
		local playerGui = player:WaitForChild("PlayerGui") :: PlayerGui
		refs = build(playerGui)
		Localization.preloadAsync()

		local folder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 60)
		if folder == nil then
			warn(`[RaidPartyUIController] {REMOTE_FOLDER_NAME} 를 찾지 못했습니다.`)
			return
		end
		local requestInstance = folder:WaitForChild("Request", 30)
		local pushInstance = folder:WaitForChild("Push", 30)
		if requestInstance == nil or not requestInstance:IsA("RemoteFunction") or pushInstance == nil or not pushInstance:IsA("RemoteEvent") then
			warn("[RaidPartyUIController] RaidPartyRemotes.Request/Push 를 찾지 못했습니다.")
			return
		end
		requestRemote = requestInstance
		pushInstance.OnClientEvent:Connect(onPush)

		task.spawn(function()
			local sweptAt = os.clock()
			local shownDailyStamp = TimeUtil.dateStampFromUnix(TimeUtil.getCurrentUnixTime())
			while true do
				task.wait(1)
				checkExpiryWarning()
				local stamp = TimeUtil.dateStampFromUnix(TimeUtil.getCurrentUnixTime())
				if stamp ~= shownDailyStamp then
					shownDailyStamp = stamp
					if refs ~= nil and refs.Gui.Enabled then
						renderAll()
					end
				end
				if os.clock() - sweptAt >= 60 then
					sweptAt = os.clock()
					thumbnailCache:sweep()
				end
			end
		end)

		task.spawn(function()
			local settlementFolder = ReplicatedStorage:WaitForChild(SETTLEMENT_REMOTE_FOLDER_NAME, 60)
			local notice = if settlementFolder ~= nil then settlementFolder:WaitForChild("Notice", 30) else nil
			if notice ~= nil and notice:IsA("RemoteEvent") then
				notice.OnClientEvent:Connect(onSettlement)
				-- 연결이 끝났음을 알리면 서버가 쌓아 둔 정산 안내를 보냅니다.
				notice:FireServer()
			end
		end)

		PlayerDataController.waitFor()
		refreshMyTier()
		local result = request("GetState")
		if result.Ok then
			stateLoaded = true
			if typeof(result.MyTier) == "number" then
				myTier = result.MyTier
			end
			if typeof(result.Ticket) == "table" then
				ticket = result.Ticket
			end
			applyParty(result.Party)
		end
		PlayerDataController.onChanged(function()
			if refs ~= nil and (refs.Gui.Enabled or refs.TicketBar.Visible) then
				renderAll()
			end
		end)
		GuiController.onChanged(function(current)
			if current == "RaidParty" then
				renderAll()
			end
		end)
		-- 목록은 열려 있을 때만 주기적으로 다시 받습니다.
		while true do
			task.wait(LIST_REFRESH_SECONDS)
			if refs ~= nil and refs.Gui.Enabled and currentView == "Recruit" and party == nil then
				loadList(false)
			end
			if refs ~= nil and refs.Gui.Enabled and currentView == "Room" then
				renderRoom(refs)
			end
		end
	end)
end

return RaidPartyUIController
