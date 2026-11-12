--!strict
--[[
	NotificationUIController (Client, Lobby)
	역할: 로비 공지 팝업. 왼쪽은 공지 탭, 오른쪽은 본문입니다.
	      타워티어 3 이상인 입장에서 아직 자동 표시하지 않은 공지 하나만 띄웁니다.
	      수동으로 연 조회는 자동 표시 이력을 남기지 않습니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local Data = Shared:WaitForChild("Data")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local NotificationData = require(Data:WaitForChild("NotificationData"))
local NotificationRules = require(Shared:WaitForChild("NotificationRules"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))
local TowerTierUtil = require(Shared:WaitForChild("Util"):WaitForChild("TowerTierUtil"))

local HUD = ColorConstants.Hud
local CLOSE_ACTION = "GhostRushNotificationClose"
local REMOTE_FOLDER_NAME = "NotificationRemotes"
local ACK_REMOTE_NAME = "AckNotificationShown"
local PANEL_W = 1080
local PANEL_H = 640
local HEADER_H = 72
local FOOTER_H = 76
local PAD = 20
local GAP = 12
local CONTENT_W = PANEL_W - PAD * 2
local LEFT_W = math.floor(CONTENT_W * 0.30)
local RIGHT_W = CONTENT_W - LEFT_W - GAP
local CONTENT_H = PANEL_H - HEADER_H - FOOTER_H
local TEXT_ATTEMPT_LIMIT = 8

type Notice = NotificationRules.Notice
type OpenMode = "manual" | "auto"

type TabRefs = {
	Button: TextButton,
	Stroke: UIStroke,
}

local NotificationUIController = {}

local initialized = false
local isOpen = false
local holdingModal = false
local openMode: OpenMode? = nil
local selectedId: number? = nil
local selectToken = 0
local snapshotted = false
local autoConsumed = false
local autoLoopStarted = false
local entryCandidates: { [number]: boolean } = {}
local sessionShown: { [number]: boolean } = {}
local confirmed: { [number]: boolean } = {}
local built = false
local dimGui: ScreenGui? = nil
local popupGui: ScreenGui? = nil
local panelScale: UIScale? = nil
local safeRoot: Frame? = nil
local tabScroll: ScrollingFrame? = nil
local bodyScroll: ScrollingFrame? = nil
local titleLabel: TextLabel? = nil
local historyLabel: TextLabel? = nil
local metaLabel: TextLabel? = nil
local bodyTitleLabel: TextLabel? = nil
local bodyLabel: TextLabel? = nil
local emptyLabel: TextLabel? = nil
local closeButton: TextButton? = nil
local tabs: { [number]: TabRefs } = {}
local connections: { RBXScriptConnection } = {}

local function connect(connection: RBXScriptConnection)
	table.insert(connections, connection)
end

local function translated(key: string): string
	return Localization.getTextAsync(key)
end

local function moduleBusy(moduleName: string, methodName: string): boolean
	local moduleScript = Controllers:FindFirstChild(moduleName)
	if moduleScript == nil or not moduleScript:IsA("ModuleScript") then
		return false
	end
	local ok, loaded = pcall(require, moduleScript)
	if not ok or typeof(loaded) ~= "table" then
		return false
	end
	local method = (loaded :: any)[methodName]
	if typeof(method) ~= "function" then
		return false
	end
	local called, busy = pcall(method)
	return called and busy == true
end

-- 입장·보상·티어 알림이 끝나기 전에는 자동 공지를 열지 않습니다.
local function priorityBlocked(): boolean
	if not GuiController.isMainDeckContentReady() then
		return true
	end
	if GuiController.getCurrent() ~= "MainDeck" then
		return true
	end
	if SettingsController.isModalOpen() and not holdingModal then
		return true
	end
	return moduleBusy("PassRewardPopupController", "isBusy")
		or moduleBusy("RewardFlyController", "isBusy")
		or moduleBusy("GachaSummonUIController", "isPresentationBusy")
		or moduleBusy("DialogueUIController", "isShowing")
		or moduleBusy("DialoguePresenterController", "isPlaybackActive")
		or moduleBusy("TowerTierHudController", "isNoticeShowing")
		or moduleBusy("TitlePopupController", "isOpen")
		or moduleBusy("ElementInfoPopupController", "isOpen")
end

local function snapshot(data: PlayerDataController.PlayerData)
	if snapshotted then
		return
	end
	snapshotted = true
	entryCandidates = NotificationRules.candidateIdSet(
		NotificationData.getAll(),
		TowerTierUtil.getTowerTier(data),
		data.Account.AutoShownNotificationIds
	)
end

local function corner(parent: Instance, radius: number)
	local uiCorner = Instance.new("UICorner")
	uiCorner.CornerRadius = UDim.new(0, radius)
	uiCorner.Parent = parent
end

local function stroke(parent: Instance, color: Color3, thickness: number): UIStroke
	local uiStroke = Instance.new("UIStroke")
	uiStroke.Color = color
	uiStroke.Thickness = thickness
	uiStroke.Parent = parent
	return uiStroke
end

local function label(parent: Instance, name: string, textSize: number, bold: boolean): TextLabel
	local textLabel = Instance.new("TextLabel")
	textLabel.Name = name
	textLabel.BackgroundTransparency = 1
	textLabel.BorderSizePixel = 0
	textLabel.Font = if bold then Enum.Font.GothamBold else Enum.Font.Gotham
	textLabel.TextSize = textSize
	textLabel.TextColor3 = HUD.Text
	textLabel.TextXAlignment = Enum.TextXAlignment.Left
	textLabel.TextYAlignment = Enum.TextYAlignment.Top
	textLabel.TextWrapped = true
	textLabel.TextScaled = false
	textLabel.RichText = false
	textLabel.AutoLocalize = false
	textLabel.Text = ""
	textLabel.Parent = parent
	return textLabel
end

local function applyLayout()
	local root = safeRoot
	local scale = panelScale
	if root == nil or scale == nil then
		return
	end
	local width = root.AbsoluteSize.X
	local height = root.AbsoluteSize.Y
	if width < 50 or height < 50 then
		return
	end
	local margin = 24
	local innerW = math.max(width - margin * 2, 1)
	local innerH = math.max(height - margin * 2, 1)
	-- 최소 배율로 키우면 로블록스 상단 메뉴 영역까지 다시 넘어갑니다.
	scale.Scale = math.min(1, innerW / PANEL_W, innerH / PANEL_H)
end

local function paintTabs()
	for id, tab in tabs do
		local selected = id == selectedId
		tab.Stroke.Color = if selected then HUD.CardSelected else HUD.TrayStroke
		tab.Stroke.Thickness = if selected then 2.5 else 1.5
		tab.Button.BackgroundColor3 = if selected then HUD.Card else HUD.Tray
	end
end

local function confirmShown(noticeId: number, ready: boolean)
	if not ready or openMode ~= "auto" or confirmed[noticeId] == true then
		return
	end
	if not NotificationRules.shouldConfirm(true, noticeId, entryCandidates) then
		return
	end
	confirmed[noticeId] = true
	sessionShown[noticeId] = true
	task.spawn(function()
		local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
		if folder == nil then
			folder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 10)
		end
		local remote = if folder ~= nil then folder:FindFirstChild(ACK_REMOTE_NAME) else nil
		if remote == nil or not remote:IsA("RemoteEvent") then
			warn("[NotificationUIController] AckNotificationShown RemoteEvent 를 찾지 못했습니다.")
			return
		end
		remote:FireServer(noticeId)
	end)
end

local function resetBodyScroll()
	local scroll = bodyScroll
	if scroll == nil then
		return
	end
	scroll.CanvasPosition = Vector2.zero
	task.defer(function()
		if scroll.Parent ~= nil then
			scroll.CanvasPosition = Vector2.zero
		end
	end)
end

local function showEmpty()
	selectedId = nil
	selectToken += 1
	paintTabs()
	if metaLabel ~= nil then
		metaLabel.Text = ""
		metaLabel.Visible = false
	end
	if bodyTitleLabel ~= nil then
		bodyTitleLabel.Text = ""
		bodyTitleLabel.Visible = false
	end
	if bodyLabel ~= nil then
		bodyLabel.Text = ""
		bodyLabel.Visible = false
	end
	if emptyLabel ~= nil then
		emptyLabel.Visible = true
		task.spawn(function()
			local text = translated(LocalizationKeys.UI.Notification.Empty)
			if emptyLabel ~= nil and emptyLabel.Parent ~= nil then
				emptyLabel.Text = text
			end
		end)
	end
	resetBodyScroll()
end

local function applyNoticeText(notice: Notice, title: string, body: string, ready: boolean)
	if metaLabel ~= nil then
		metaLabel.Visible = true
		metaLabel.Text = `{notice.Version}    {notice.Date}`
	end
	if bodyTitleLabel ~= nil then
		bodyTitleLabel.Visible = true
		bodyTitleLabel.Text = title
	end
	if bodyLabel ~= nil then
		bodyLabel.Visible = true
		bodyLabel.Text = body
	end
	if emptyLabel ~= nil then
		emptyLabel.Visible = false
	end
	resetBodyScroll()
	if isOpen then
		confirmShown(notice.Id, ready)
	end
end

local function selectNotice(notice: Notice, titleText: string?, rawBody: string?)
	selectedId = notice.Id
	selectToken += 1
	local token = selectToken
	paintTabs()
	resetBodyScroll()
	local tabList = tabScroll
	if tabList ~= nil then
		local tab = tabs[notice.Id]
		if tab ~= nil then
			local relative = tab.Button.AbsolutePosition.Y - tabList.AbsolutePosition.Y + tabList.CanvasPosition.Y
			tabList.CanvasPosition = Vector2.new(0, math.max(0, relative - 8))
		end
	end
	local function publish(title: string, rawBody: string)
		if token ~= selectToken or selectedId ~= notice.Id then
			return
		end
		local ready = NotificationRules.textReady(notice.TitleKey, title)
			and NotificationRules.textReady(notice.BodyKey, rawBody)
		applyNoticeText(notice, title, NotificationRules.formatBody(rawBody), ready)
	end
	if titleText ~= nil and rawBody ~= nil then
		publish(titleText, rawBody)
		return
	end
	task.spawn(function()
		publish(translated(notice.TitleKey), translated(notice.BodyKey))
	end)
end

local function clearTabs()
	local scroll = tabScroll
	if scroll == nil then
		return
	end
	for _, child in scroll:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	table.clear(tabs)
end

local function buildTabs(notices: { Notice })
	local scroll = tabScroll
	if scroll == nil then
		return
	end
	clearTabs()
	for index, notice in notices do
		local button = Instance.new("TextButton")
		button.Name = `Notice_{notice.Id}`
		button.LayoutOrder = index
		button.AutoButtonColor = true
		button.AutoLocalize = false
		button.RichText = false
		button.Text = ""
		button.Size = UDim2.new(1, -8, 0, 96)
		button.BackgroundColor3 = HUD.Tray
		button.BorderSizePixel = 0
		button.Parent = scroll
		corner(button, 12)
		local tabStroke = stroke(button, HUD.TrayStroke, 1.5)
		local title = label(button, "Title", 18, true)
		title.Position = UDim2.fromOffset(12, 10)
		title.Size = UDim2.new(1, -24, 0, 48)
		local meta = label(button, "Meta", 14, false)
		meta.TextColor3 = HUD.TextMuted
		meta.Position = UDim2.fromOffset(12, 62)
		meta.Size = UDim2.new(1, -24, 0, 24)
		meta.Text = `{notice.Version}  {notice.Date}`
		local noticeId = notice.Id
		button.Activated:Connect(function()
			if selectedId == noticeId then
				return
			end
			local current = NotificationData.getById(noticeId)
			if current ~= nil then
				selectNotice(current)
			end
		end)
		tabs[notice.Id] = { Button = button, Stroke = tabStroke }
		task.spawn(function()
			local text = translated(notice.TitleKey)
			if title.Parent ~= nil then
				title.Text = text
			end
		end)
	end
end

local function refreshChrome()
	task.spawn(function()
		local title = translated(LocalizationKeys.UI.Notification.Title)
		local history = translated(LocalizationKeys.UI.Notification.History)
		local closeText = translated(LocalizationKeys.UI.Options.Close)
		if titleLabel ~= nil and titleLabel.Parent ~= nil then
			titleLabel.Text = title
		end
		if historyLabel ~= nil and historyLabel.Parent ~= nil then
			historyLabel.Text = history
		end
		if closeButton ~= nil and closeButton.Parent ~= nil then
			closeButton.Text = closeText
		end
	end)
end

local function unbindClose()
	ContextActionService:UnbindAction(CLOSE_ACTION)
end

local function bindClose()
	unbindClose()
	ContextActionService:BindActionAtPriority(CLOSE_ACTION, function(_name, state)
		if state ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Sink
		end
		if GuiService.MenuIsOpen then
			return Enum.ContextActionResult.Pass
		end
		NotificationUIController.close()
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonB)
end

function NotificationUIController.isOpen(): boolean
	return isOpen
end

function NotificationUIController.close()
	if not isOpen then
		return
	end
	isOpen = false
	openMode = nil
	holdingModal = false
	SettingsController.setModalOpen(false)
	unbindClose()
	if dimGui ~= nil then
		dimGui.Enabled = false
	end
	if popupGui ~= nil then
		popupGui.Enabled = false
	end
	GuiService.SelectedObject = nil
end

local pendingManual = false

local function present(mode: OpenMode, notices: { Notice }, initial: Notice?, titleText: string?, rawBody: string?)
	if popupGui == nil then
		return
	end
	openMode = mode
	holdingModal = true
	SettingsController.setModalOpen(true)
	isOpen = true
	if dimGui ~= nil then
		dimGui.Enabled = true
	end
	popupGui.Enabled = true
	buildTabs(notices)
	refreshChrome()
	applyLayout()
	bindClose()
	GuiService.SelectedObject = nil
	if initial == nil then
		showEmpty()
		return
	end
	selectNotice(initial, titleText, rawBody)
end

function NotificationUIController.openManual()
	if not built then
		pendingManual = true
		return
	end
	pendingManual = false
	local notices = NotificationRules.enabledNotices(NotificationData.getAll())
	present("manual", notices, notices[1], nil, nil)
end

local function nextAutoNotice(): Notice?
	local pending: { Notice } = {}
	local data = PlayerDataController.get()
	local shown = if data ~= nil then data.Account.AutoShownNotificationIds else nil
	for _, notice in NotificationData.getAll() do
		if entryCandidates[notice.Id] == true and sessionShown[notice.Id] ~= true and notice.Enabled then
			if not NotificationRules.isShown(shown, notice.Id) then
				table.insert(pending, notice)
			end
		end
	end
	return NotificationRules.sortNewest(pending)[1]
end

local function watchAuto()
	if autoLoopStarted then
		return
	end
	autoLoopStarted = true
	task.spawn(function()
		local attempts = 0
		while not autoConsumed do
			local data = PlayerDataController.get()
			if data ~= nil then
				snapshot(data)
			end
			if not snapshotted or priorityBlocked() or isOpen then
				task.wait(0.2)
				continue
			end
			local notice = nextAutoNotice()
			if notice == nil then
				autoConsumed = true
				return
			end
			local title = translated(notice.TitleKey)
			local rawBody = translated(notice.BodyKey)
			local ready = NotificationRules.textReady(notice.TitleKey, title)
				and NotificationRules.textReady(notice.BodyKey, rawBody)
			if not ready then
				attempts += 1
				if attempts >= TEXT_ATTEMPT_LIMIT then
					warn("[NotificationUIController] 공지 문구가 준비되지 않아 이번 입장의 자동 표시를 보류합니다.")
					autoConsumed = true
					return
				end
				task.wait(0.5)
				continue
			end
			if isOpen or priorityBlocked() or autoConsumed then
				task.wait(0.2)
				continue
			end
			local notices = NotificationRules.enabledNotices(NotificationData.getAll())
			present("auto", notices, notice, title, rawBody)
			while isOpen do
				if GuiController.getCurrent() ~= "MainDeck" or priorityBlocked() then
					NotificationUIController.close()
					break
				end
				task.wait(0.2)
			end
			if sessionShown[notice.Id] == true then
				autoConsumed = true
			end
		end
	end)
end

local function build(playerGui: PlayerGui)
	if built then
		return
	end
	built = true

	local dim = Instance.new("ScreenGui")
	dim.Name = "NotificationDimGui"
	dim.ResetOnSpawn = false
	dim.IgnoreGuiInset = true
	dim.ScreenInsets = Enum.ScreenInsets.None
	dim.DisplayOrder = 43
	dim.Enabled = false
	dim.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local dimButton = Instance.new("TextButton")
	dimButton.Name = "InputBlocker"
	dimButton.AutoButtonColor = false
	dimButton.Text = ""
	dimButton.Modal = true
	dimButton.Active = true
	dimButton.Selectable = false
	dimButton.BackgroundColor3 = Color3.fromRGB(8, 6, 16)
	dimButton.BackgroundTransparency = 0.4
	dimButton.BorderSizePixel = 0
	dimButton.Size = UDim2.fromScale(1, 1)
	dimButton.Parent = dim
	dimButton.Activated:Connect(function() end)
	dim.Parent = playerGui
	dimGui = dim

	local gui = Instance.new("ScreenGui")
	gui.Name = "NotificationGui"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.ClipToDeviceSafeArea = true
	gui.DisplayOrder = 44
	gui.Enabled = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local root = Instance.new("Frame")
	root.Name = "SafeRoot"
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Size = UDim2.fromScale(1, 1)
	root.Parent = gui
	safeRoot = root

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(PANEL_W, PANEL_H)
	panel.BackgroundColor3 = HUD.Card
	panel.BorderSizePixel = 0
	panel.Active = true
	panel.Parent = root
	corner(panel, 18)
	stroke(panel, HUD.TrayStroke, 1.5)
	local scale = Instance.new("UIScale")
	scale.Name = "PanelScale"
	scale.Parent = panel
	panelScale = scale

	local headerTitle = label(panel, "Title", 28, true)
	headerTitle.Position = UDim2.fromOffset(PAD, 16)
	headerTitle.Size = UDim2.fromOffset(PANEL_W - 120, 32)
	titleLabel = headerTitle
	local headerHistory = label(panel, "History", 16, false)
	headerHistory.TextColor3 = HUD.TextMuted
	headerHistory.Position = UDim2.fromOffset(PAD, 46)
	headerHistory.Size = UDim2.fromOffset(PANEL_W - 120, 20)
	historyLabel = headerHistory

	local closeX = Instance.new("TextButton")
	closeX.Name = "Close"
	closeX.AutoButtonColor = true
	closeX.AutoLocalize = false
	closeX.Font = Enum.Font.GothamBold
	closeX.TextSize = 22
	closeX.TextColor3 = HUD.Text
	closeX.Text = "X"
	closeX.BackgroundColor3 = HUD.Tray
	closeX.BorderSizePixel = 0
	closeX.AnchorPoint = Vector2.new(1, 0)
	closeX.Position = UDim2.new(1, -PAD, 0, 12)
	closeX.Size = UDim2.fromOffset(48, 48)
	closeX.Parent = panel
	corner(closeX, 12)
	closeX.Activated:Connect(function()
		NotificationUIController.close()
	end)

	local list = Instance.new("ScrollingFrame")
	list.Name = "Tabs"
	list.Position = UDim2.fromOffset(PAD, HEADER_H)
	list.Size = UDim2.fromOffset(LEFT_W, CONTENT_H)
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.ScrollBarThickness = 6
	list.ScrollBarImageColor3 = HUD.CardSelected
	list.ScrollingDirection = Enum.ScrollingDirection.Y
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.CanvasSize = UDim2.fromOffset(0, 0)
	list.Parent = panel
	local listLayout = Instance.new("UIListLayout")
	listLayout.Padding = UDim.new(0, 8)
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Parent = list
	tabScroll = list

	local body = Instance.new("ScrollingFrame")
	body.Name = "Body"
	body.Position = UDim2.fromOffset(PAD + LEFT_W + GAP, HEADER_H)
	body.Size = UDim2.fromOffset(RIGHT_W, CONTENT_H)
	body.BackgroundColor3 = HUD.Tray
	body.BackgroundTransparency = 0.15
	body.BorderSizePixel = 0
	body.ScrollBarThickness = 6
	body.ScrollBarImageColor3 = HUD.CardSelected
	body.ScrollingDirection = Enum.ScrollingDirection.Y
	body.AutomaticCanvasSize = Enum.AutomaticSize.Y
	body.CanvasSize = UDim2.fromOffset(0, 0)
	body.Parent = panel
	corner(body, 14)
	local bodyPad = Instance.new("UIPadding")
	bodyPad.PaddingTop = UDim.new(0, 16)
	bodyPad.PaddingBottom = UDim.new(0, 16)
	bodyPad.PaddingLeft = UDim.new(0, 16)
	bodyPad.PaddingRight = UDim.new(0, 16)
	bodyPad.Parent = body
	local bodyLayout = Instance.new("UIListLayout")
	bodyLayout.Padding = UDim.new(0, 12)
	bodyLayout.SortOrder = Enum.SortOrder.LayoutOrder
	bodyLayout.Parent = body
	bodyScroll = body

	local meta = label(body, "Meta", 16, false)
	meta.LayoutOrder = 1
	meta.Size = UDim2.new(1, 0, 0, 22)
	meta.TextColor3 = HUD.CardSelected
	metaLabel = meta
	local detailTitle = label(body, "DetailTitle", 26, true)
	detailTitle.LayoutOrder = 2
	detailTitle.Size = UDim2.new(1, 0, 0, 0)
	detailTitle.AutomaticSize = Enum.AutomaticSize.Y
	bodyTitleLabel = detailTitle
	local detailBody = label(body, "DetailBody", 20, false)
	detailBody.LayoutOrder = 3
	detailBody.Size = UDim2.new(1, 0, 0, 0)
	detailBody.AutomaticSize = Enum.AutomaticSize.Y
	bodyLabel = detailBody
	local empty = label(body, "Empty", 20, false)
	empty.LayoutOrder = 4
	empty.Size = UDim2.new(1, 0, 0, 80)
	empty.TextYAlignment = Enum.TextYAlignment.Center
	empty.Visible = false
	emptyLabel = empty

	local footer = Instance.new("TextButton")
	footer.Name = "CloseButton"
	footer.AutoButtonColor = true
	footer.AutoLocalize = false
	footer.Font = Enum.Font.GothamBold
	footer.TextSize = 20
	footer.TextColor3 = Color3.fromRGB(18, 24, 32)
	footer.BackgroundColor3 = HUD.CardSelected
	footer.BorderSizePixel = 0
	footer.AnchorPoint = Vector2.new(1, 1)
	footer.Position = UDim2.new(1, -PAD, 1, -16)
	footer.Size = UDim2.fromOffset(180, 44)
	footer.Parent = panel
	corner(footer, 12)
	footer.Activated:Connect(function()
		NotificationUIController.close()
	end)
	closeButton = footer

	gui.Parent = playerGui
	popupGui = gui
	connect(root:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyLayout))
	connect(GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(applyLayout))
	applyLayout()
end

function NotificationUIController.init()
	if initialized then
		return
	end
	initialized = true
	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end
		local playerGui = player:WaitForChild("PlayerGui")
		if not playerGui:IsA("PlayerGui") then
			return
		end
		build(playerGui)
		local existing = PlayerDataController.get()
		if existing ~= nil then
			snapshot(existing)
		end
		connect(PlayerDataController.onChanged(function(data)
			snapshot(data)
		end))
		connect(GuiController.onChanged(function(current)
			if current ~= "MainDeck" and isOpen then
				NotificationUIController.close()
			end
		end))
		if pendingManual then
			NotificationUIController.openManual()
		end
		connect(player:GetPropertyChangedSignal("LocaleId"):Connect(function()
			Localization.invalidate(player)
			if not isOpen then
				return
			end
			refreshChrome()
			local currentId = selectedId
			local notice = if currentId ~= nil then NotificationData.getById(currentId) else nil
			if notice ~= nil then
				selectNotice(notice)
			elseif selectedId == nil then
				showEmpty()
			end
		end))
		watchAuto()
	end)
end

return NotificationUIController
