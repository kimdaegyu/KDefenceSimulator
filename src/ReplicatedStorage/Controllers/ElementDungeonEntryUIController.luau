--!strict
--[[
	ElementDungeonEntryUIController (Client)
	역할: StarterGui.ElementDungeonEntryGui 를 속성 던전 데이터와 맞춥니다.
	      일반·나이트 입장창은 열지 않습니다. 수령 상태와 초기화 시각은 서버 기록을 표시만 합니다.
	      제목 아래 상성 안내는 ElementRules 와 Const 수치를 표시만 합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Constants = require(Shared:WaitForChild("Constants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local RewardData = require(Data:WaitForChild("RewardData"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local ElementDungeonNotice = require(Shared:WaitForChild("ElementDungeonNotice"))
local ElementDungeonState = require(Shared:WaitForChild("ElementDungeonState"))
local Enums = require(Shared:WaitForChild("Enums"))
local Orb = require(Shared:WaitForChild("Orb"))
local PassProgress = require(Shared:WaitForChild("PassProgress"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local UnitDeckScreenController = require(Controllers:WaitForChild("UnitDeckScreenController"))
local UnitDeckGuiLayout = require(Controllers:WaitForChild("UnitDeckGuiLayout"))
local StageEnemySlot = require(Controllers:WaitForChild("StageEnemySlot"))
local StageEnemyPanel = require(Controllers:WaitForChild("StageEnemyPanel"))
local CurrencyUtil = require(Util:WaitForChild("CurrencyUtil"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local ElementRules = require(Util:WaitForChild("ElementRules"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitTemplateUtil = require(Util:WaitForChild("UnitTemplateUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local UIIconIds = require(Util:WaitForChild("UIIconIds"))
local AreaDisplayTextUtil = require(Util:WaitForChild("AreaDisplayTextUtil"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

local SCREEN_GUI_NAME = "ElementDungeonEntryGui"
local TELEPORT_REMOTE_FOLDER_NAME = "AreaTeleportRemotes"
local TELEPORT_REQUEST_REMOTE_NAME = "RequestTeleport"
local ITEM_ID_PASS_XP = 10069
local DESIGN_WIDTH = 760
local DESIGN_HEIGHT = 440
local LEFT_WIDTH = UnitDeckGuiLayout.LEFT_WIDTH
local RIGHT_WIDTH = UnitDeckGuiLayout.RIGHT_WIDTH
local COLUMN_GAP = UnitDeckGuiLayout.COLUMN_GAP
local ROW_HEIGHT = 42
local ROW_INSET = 8
local COL_NAME_X = 8
local COL_GOLD_X = 112
local COL_REWARD_X = 198
local BADGE_W = 64
local PRESS_SLOP = 18
local COLOR_PANEL = Color3.fromRGB(36, 24, 68)
local COLOR_PANEL_EDGE = Color3.fromRGB(118, 91, 159)
local COLOR_ROW = Color3.fromRGB(46, 36, 78)
local COLOR_HEADER = Color3.fromRGB(176, 168, 198)
local COLOR_TEXT = Color3.fromRGB(245, 247, 251)
local COLOR_MINT = Color3.fromRGB(98, 234, 212)
local COLOR_CORAL = Color3.fromRGB(255, 156, 122)
local COLOR_GOLD = Color3.fromRGB(255, 214, 74)
local COLOR_INFO = Color3.fromRGB(24, 18, 42)
local FONT = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Bold)
local FONT_BLACK = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.ExtraBold)
local TIMER_FONT = Font.new("rbxasset://fonts/families/RobotoMono.json", Enum.FontWeight.Bold)

type PlayerData = PlayerDataSchema.PlayerData

type StageRow = {
	StageId: number,
	Button: TextButton,
	Stroke: UIStroke,
	NameLabel: TextLabel,
	GoldLabel: TextLabel,
	RewardCount: TextLabel,
	RewardIcon: ImageLabel,
	ClaimedOverlay: Frame,
	SelectedBadge: TextLabel,
}

type DailyCell = {
	Frame: Frame,
	Icon: ImageLabel,
	Count: TextLabel,
	Stroke: UIStroke,
	RewardId: number,
}

type MatchupRow = {
	Frame: Frame,
	Role: TextLabel,
	Icon: ImageLabel,
	Name: TextLabel,
}

type MatchupGuide = {
	Frame: Frame,
	Advantage: MatchupRow,
	Disadvantage: MatchupRow,
}

type BuiltGui = {
	ScreenGui: ScreenGui,
	SafeHost: Frame,
	Panel: Frame,
	PanelScale: UIScale,
	ElementIcon: ImageLabel,
	Title: TextLabel,
	CloseButton: TextButton,
	Matchup: MatchupGuide,
	SectionTitle: TextLabel,
	StageCount: TextLabel,
	HeaderStage: TextLabel,
	HeaderGold: TextLabel,
	HeaderReward: TextLabel,
	StageScroll: ScrollingFrame,
	InfoFree: TextLabel,
	InfoGrant: TextLabel,
	InfoDuplicate: TextLabel,
	ResetLabel: TextLabel,
	TimerDigits: TextLabel,
	TimerUnit: TextLabel,
	EnemyPanel: Frame,
	ClearTitle: TextLabel,
	ClearNote: TextLabel,
	ClearShortage: TextLabel,
	ClearGold: TextLabel,
	PassLabel: TextLabel,
	PassAmount: TextLabel,
	DailyTitle: TextLabel,
	DailyRow: Frame,
	ActionColumn: Frame,
	DeckNotice: TextLabel,
	DeckButton: TextButton,
	DeckIcon: ImageLabel,
	DeckCount: TextLabel,
	DeckCheck: ImageLabel,
	PlayButton: TextButton,
	DailyCells: { DailyCell },
}

local ElementDungeonEntryUIController = {}

local built: BuiltGui? = nil
local rows: { StageRow } = {}
local connections: { RBXScriptConnection } = {}
local dataConnection: (() -> ())? = nil
local saveConnection: (() -> ())? = nil
local timerThread: thread? = nil
local isInitialized = false
local isTeleporting = false
local currentAreaId: number? = nil
local selectedStage = 1
local teleportRequestRemote: RemoteEvent? = nil
local zeroRefreshArmed = false
local function text(parent: Instance, name: string, size: number, color: Color3, align: Enum.TextXAlignment): TextLabel
	local label = TextLabelUtil.create()
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.FontFace = FONT
	label.TextSize = size
	label.TextColor3 = color
	label.TextXAlignment = align
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextWrapped = true
	label.Text = ""
	local stroke = Instance.new("UIStroke")
	stroke.Name = "TextStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Color = Color3.new(0, 0, 0)
	stroke.Thickness = 1
	stroke.Parent = label
	label.Parent = parent
	return label
end

local function corner(parent: Instance, radius: number)
	local uiCorner = Instance.new("UICorner")
	uiCorner.CornerRadius = UDim.new(0, radius)
	uiCorner.Parent = parent
end

local function panelStroke(parent: Instance, color: Color3, thickness: number): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Name = "PanelStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Parent = parent
	return stroke
end

local function disconnectAll()
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
	if dataConnection ~= nil then
		dataConnection()
		dataConnection = nil
	end
	if saveConnection ~= nil then
		saveConnection()
		saveConnection = nil
	end
	if timerThread ~= nil then
		pcall(task.cancel, timerThread)
		timerThread = nil
	end
end

local function track(connection: RBXScriptConnection)
	table.insert(connections, connection)
end

local function applyRewardIcon(icon: ImageLabel, countLabel: TextLabel, rewardId: number)
	local reward = RewardData.getReward(rewardId)
	if reward == nil then
		ItemIconUtil.clear(icon)
		icon.ImageTransparency = 1
		countLabel.Text = ""
		return
	end

	if reward.RewardType == Enums.RewardType.Item then
		local applied = ItemIconUtil.apply(icon, reward.RewardId)
		icon.ScaleType = Enum.ScaleType.Fit
		icon.ImageTransparency = if applied then 0 else 1
		countLabel.Text = `x{CurrencyUtil.format(reward.RewardValue)}`
		return
	end

	if reward.RewardType == Enums.RewardType.Unit then
		local applied = UnitIconUtil.apply(icon, math.floor(reward.RewardValue))
		if applied then
			UnitIconUtil.useContentRect(icon)
		end
		icon.ScaleType = Enum.ScaleType.Crop
		icon.ImageTransparency = if applied then 0 else 1
		countLabel.Text = ""
		return
	end

	ItemIconUtil.clear(icon)
	icon.ImageTransparency = 1
	countLabel.Text = ""
end

local function stageIds(areaId: number): { number }
	local ids = {}
	for _, entry in AreaStageData.getSortedStages(areaId) do
		table.insert(ids, entry.StageId)
	end
	return ids
end

local function claimedNow(playerData: PlayerData?, areaId: number, stageId: number): boolean
	return ElementDungeonState.isFirstClearClaimed(playerData, areaId, stageId)
end

-- 이번 주 직접 클리어한 스테이지 중 가장 높은 단계의 다음 스테이지입니다. 마지막까지 클리어했으면 마지막 스테이지입니다.
local function defaultStageId(areaId: number, playerData: PlayerData?): number
	local ids = stageIds(areaId)
	local lastStage = ids[#ids]
	if lastStage == nil then
		return 1
	end
	local highestClearedIndex = 0
	for index, stageId in ids do
		if ElementDungeonState.isCleared(playerData, areaId, stageId) then
			highestClearedIndex = index
		end
	end
	if highestClearedIndex <= 0 then
		return ids[1]
	end
	return ids[math.min(highestClearedIndex + 1, #ids)]
end

local function scrollSelectedIntoView(gui: BuiltGui)
	local index: number? = nil
	local rowHeight = ROW_HEIGHT
	for rowIndex, row in rows do
		if row.StageId == selectedStage then
			index = rowIndex
			if row.Button.Size.Y.Offset > 0 then
				rowHeight = row.Button.Size.Y.Offset
			end
			break
		end
	end
	if index == nil or #rows == 0 then
		return
	end
	local gap = 6
	local paddingTop = 4
	local paddingBottom = 12
	local listLayout = gui.StageScroll:FindFirstChildOfClass("UIListLayout")
	if listLayout ~= nil then
		gap = listLayout.Padding.Offset
	end
	local listPadding = gui.StageScroll:FindFirstChildOfClass("UIPadding")
	if listPadding ~= nil then
		paddingTop = listPadding.PaddingTop.Offset
		paddingBottom = listPadding.PaddingBottom.Offset
	end
	local rowTop = paddingTop + (index - 1) * (rowHeight + gap)
	local rowBottom = rowTop + rowHeight
	local viewHeight = gui.StageScroll.Size.Y.Offset
	local canvasHeight = paddingTop + paddingBottom + (#rows * rowHeight) + (math.max(#rows - 1, 0) * gap)
	local maxScroll = math.max(0, canvasHeight - viewHeight)
	local position = gui.StageScroll.CanvasPosition.Y
	if rowTop < position or rowBottom > position + viewHeight then
		position = rowTop
	end
	gui.StageScroll.CanvasPosition = Vector2.new(0, math.clamp(position, 0, maxScroll))
end

local function grantText(player: Player, areaId: number, stageId: number, playerData: PlayerData?): string
	local keys = LocalizationKeys.UI.ElementDungeon
	local notice = ElementDungeonNotice.describeGrant(stageIds(areaId), stageId, function(candidate: number)
		return claimedNow(playerData, areaId, candidate)
	end)
	if notice.Kind == "AllClaimed" then
		return Localization.getTextAsync(keys.GrantAllClaimed, player)
	end
	if notice.Kind == "One" then
		return Localization.getTextAsync(keys.GrantOne, player, { stage = notice.Stage, only = notice.Only })
	end
	if notice.Kind == "Range" then
		return Localization.getTextAsync(keys.GrantRange, player, {
			stage = notice.Stage,
			from = notice.From,
			to = notice.To,
		})
	end
	return Localization.getTextAsync(keys.GrantCount, player, { stage = notice.Stage, count = notice.Count })
end

local function copyLobbyDeckIcon(icon: ImageLabel)
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	local main = if playerGui ~= nil then playerGui:FindFirstChild("MainDeckScreenGui") else nil
	if main == nil then
		return
	end
	local sourceButton = main:FindFirstChild("DeckButton", true)
	local source = if sourceButton ~= nil then sourceButton:FindFirstChild("Icon", true) else nil
	if source ~= nil and source:IsA("ImageLabel") and source.Image ~= "" then
		icon.Image = source.Image
		icon.ImageRectOffset = source.ImageRectOffset
		icon.ImageRectSize = source.ImageRectSize
		icon.ScaleType = source.ScaleType
		icon.ImageColor3 = Color3.new(1, 1, 1)
	end
end

local function applyStaticText(gui: BuiltGui, player: Player)
	local keys = LocalizationKeys.UI.ElementDungeon
	local entry = LocalizationKeys.UI.AreaEntry
	gui.SectionTitle.Text = Localization.getTextAsync(keys.SelectStages, player)
	gui.HeaderStage.Text = Localization.getTextAsync(entry.Stage, player)
	gui.HeaderGold.Text = Localization.getTextAsync(LocalizationKeys.UI.Result.ClearGold, player)
	gui.HeaderReward.Text = Localization.getTextAsync(entry.FirstClearReward, player)
	gui.InfoFree.Text = Localization.getTextAsync(keys.FreeChallenge, player)
	gui.InfoDuplicate.Text = Localization.getTextAsync(keys.DuplicateReward, player)
	gui.ResetLabel.Text = Localization.getTextAsync(keys.WeeklyReset, player)
	gui.ClearTitle.Text = Localization.getTextAsync(entry.ClearReward, player)
	gui.ClearTitle.TextColor3 = COLOR_TEXT
	gui.PassLabel.Text = Localization.getTextAsync(keys.PassXp, player)
	gui.DailyTitle.Text = Localization.getTextAsync(entry.DailyReward, player)
	gui.PlayButton.Text = Localization.getTextAsync(keys.Challenge, player)
	local deckTitle = gui.DeckButton:FindFirstChild("Title")
	if deckTitle ~= nil and deckTitle:IsA("TextLabel") then
		deckTitle.Text = Localization.getTextAsync(keys.DeckSetup, player)
		deckTitle.TextTruncate = Enum.TextTruncate.None
		deckTitle.TextWrapped = false
		local titleWidth = math.ceil(TextService:GetTextSize(deckTitle.Text, 14, Enum.Font.GothamBold, Vector2.new(4000, 22)).X)
		deckTitle.Size = UDim2.fromOffset(titleWidth + 4, 18)
		local buttonWidth = titleWidth + 58
		gui.DeckButton.Size = UDim2.fromOffset(buttonWidth, 44)
		gui.PlayButton.Position = UDim2.fromOffset(buttonWidth + 6, 0)
		gui.PlayButton.Size = UDim2.new(1, -(buttonWidth + 6), 1, 0)
	end
	copyLobbyDeckIcon(gui.DeckIcon)
end

local function applyTimer(gui: BuiltGui, player: Player)
	local keys = LocalizationKeys.UI.ElementDungeon
	local status, resetUnix = ElementDungeonState.queryReset()
	gui.TimerDigits.TextWrapped = false
	gui.TimerDigits.TextTruncate = Enum.TextTruncate.AtEnd
	gui.TimerDigits.TextXAlignment = Enum.TextXAlignment.Right
	if status ~= "Ready" or resetUnix == nil then
		local key = if status == "Pending" then keys.TimerPending else keys.TimerUnavailable
		gui.TimerDigits.FontFace = FONT
		gui.TimerDigits.Text = Localization.getTextAsync(key, player)
		gui.TimerUnit.Text = ""
		return
	end
	gui.TimerDigits.FontFace = TIMER_FONT

	local remaining = resetUnix - TimeUtil.getCurrentUnixTime()
	if remaining <= 0 then
		local clock = ElementDungeonNotice.formatRemaining(0)
		gui.TimerDigits.Text = clock.Digits
		gui.TimerUnit.Text = Localization.getTextAsync(keys.TimeClock, player)
		if not zeroRefreshArmed then
			zeroRefreshArmed = true
			task.spawn(PlayerDataController.refetch)
		end
		return
	end

	zeroRefreshArmed = false
	local clock = ElementDungeonNotice.formatRemaining(remaining)
	gui.TimerDigits.Text = clock.Digits
	local unitKey = if clock.Unit == "Days" then keys.TimeDays else keys.TimeClock
	gui.TimerUnit.Text = Localization.getTextAsync(unitKey, player)
end

local function clearRows()
	local gui = built
	if gui == nil then
		return
	end
	for _, child in gui.StageScroll:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	table.clear(rows)
end

local function clearEnemies()
	local gui = built
	if gui == nil then
		return
	end
	StageEnemyPanel.clear(gui.EnemyPanel)
end

local layout: (BuiltGui) -> ()
local applyClearReward: (BuiltGui, Player, number, number, PlayerData?) -> ()

local function selectStage(stageId: number, silent: boolean?)
	if isTeleporting then
		return
	end
	selectedStage = stageId
	if silent ~= true then
		SoundManager.playSfx("UIClick")
	end
	local gui = built
	local areaId = currentAreaId
	local player = Players.LocalPlayer
	if gui == nil or areaId == nil or player == nil then
		return
	end
	local playerData = PlayerDataController.get()
	for _, row in rows do
		local selected = row.StageId == stageId
		row.Stroke.Color = if selected then COLOR_MINT else COLOR_PANEL_EDGE
		row.Stroke.Thickness = if selected then 2 else 1
		row.SelectedBadge.Visible = selected
		row.ClaimedOverlay.Visible = claimedNow(playerData, areaId, row.StageId)
	end
	gui.InfoGrant.Text = grantText(player, areaId, stageId, playerData)
	applyClearReward(gui, player, areaId, stageId, playerData)
	StageEnemyPanel.refresh(gui.EnemyPanel, areaId, stageId, player)
	layout(gui)
end

local function buildRows(areaId: number, player: Player, playerData: PlayerData?)
	local gui = built
	if gui == nil then
		return
	end
	clearRows()
	local stages = AreaStageData.getSortedStages(areaId)
	gui.StageCount.Text = Localization.getTextAsync(LocalizationKeys.UI.ElementDungeon.StageCount, player, {
		count = #stages,
	})
	for _, entry in stages do
		local button = Instance.new("TextButton")
		button.Name = `Stage_{entry.StageId}`
		button.AutoButtonColor = false
		button.Text = ""
		button.BackgroundColor3 = COLOR_ROW
		button.BorderSizePixel = 0
		button.Size = UDim2.new(1, -16, 0, ROW_HEIGHT)
		button.LayoutOrder = entry.StageId
		corner(button, 8)
		local stroke = panelStroke(button, COLOR_PANEL_EDGE, 1)
		stroke.BorderStrokePosition = Enum.BorderStrokePosition.Inner
		button.Parent = gui.StageScroll

		local nameLabel = text(button, "StageName", 18, COLOR_TEXT, Enum.TextXAlignment.Left)
		nameLabel.Position = UDim2.fromOffset(COL_NAME_X, 0)
		nameLabel.Size = UDim2.fromOffset(100, ROW_HEIGHT)
		nameLabel.TextWrapped = false
		nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
		nameLabel.Text = AreaDisplayTextUtil.getStageDisplayName(entry.StageId, player)

		local goldIcon = Instance.new("ImageLabel")
		goldIcon.Name = "GoldIcon"
		goldIcon.BackgroundTransparency = 1
		goldIcon.BorderSizePixel = 0
		goldIcon.Position = UDim2.fromOffset(COL_GOLD_X, 12)
		goldIcon.Size = UDim2.fromOffset(24, 24)
		goldIcon.ScaleType = Enum.ScaleType.Fit
		goldIcon.Parent = button
		ItemIconUtil.apply(goldIcon, Constants.ItemId.Gold)

		local goldLabel = text(button, "Gold", 18, COLOR_GOLD, Enum.TextXAlignment.Left)
		goldLabel.Position = UDim2.fromOffset(COL_GOLD_X + 26, 0)
		goldLabel.Size = UDim2.fromOffset(56, ROW_HEIGHT)
		goldLabel.Text = `+{CurrencyUtil.format(entry.RewardGold)}`

		local rewardIcon = Instance.new("ImageLabel")
		rewardIcon.Name = "RewardIcon"
		rewardIcon.BackgroundTransparency = 1
		rewardIcon.BorderSizePixel = 0
		rewardIcon.Position = UDim2.fromOffset(COL_REWARD_X, 10)
		rewardIcon.Size = UDim2.fromOffset(28, 28)
		rewardIcon.Parent = button
		local rewardCount = text(button, "RewardCount", 16, COLOR_TEXT, Enum.TextXAlignment.Left)
		rewardCount.Position = UDim2.fromOffset(COL_REWARD_X + 30, 0)
		rewardCount.Size = UDim2.fromOffset(52, ROW_HEIGHT)
		applyRewardIcon(rewardIcon, rewardCount, entry.FirstClearReward)

		local overlay = Instance.new("Frame")
		overlay.Name = "ClaimedOverlay"
		overlay.BackgroundColor3 = Color3.new(0, 0, 0)
		overlay.BackgroundTransparency = 0.45
		overlay.BorderSizePixel = 0
		overlay.Position = UDim2.fromOffset(COL_REWARD_X - 4, 8)
		overlay.Size = UDim2.fromOffset(84, 32)
		overlay.Visible = claimedNow(playerData, areaId, entry.StageId)
		overlay.ZIndex = 4
		corner(overlay, 6)
		overlay.Parent = button
		local check = Instance.new("ImageLabel")
		check.Name = "Check"
		check.BackgroundTransparency = 1
		check.AnchorPoint = Vector2.new(0.5, 0.5)
		check.Position = UDim2.fromScale(0.5, 0.5)
		check.Size = UDim2.fromOffset(16, 16)
		check.ScaleType = Enum.ScaleType.Fit
		check.ZIndex = 5
		check.Parent = overlay
		ItemIconUtil.apply(check, DailyReward.ItemIdClaimed)

		local badge = text(button, "Selected", 13, Color3.fromRGB(33, 26, 48), Enum.TextXAlignment.Center)
		badge.AnchorPoint = Vector2.new(1, 0.5)
		badge.Position = UDim2.new(1, -6, 0.5, 0)
		badge.Size = UDim2.fromOffset(BADGE_W, 24)
		badge.TextSize = 14
		badge.BackgroundColor3 = COLOR_MINT
		badge.BackgroundTransparency = 0
		badge.Text = Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.Selected, player)
		badge.TextTruncate = Enum.TextTruncate.None
		badge.TextWrapped = true
		badge.Visible = false
		badge.ZIndex = 2
		corner(badge, 8)
		MintTextStyle.apply(badge)

		local row: StageRow = {
			StageId = entry.StageId,
			Button = button,
			Stroke = stroke,
			NameLabel = nameLabel,
			GoldLabel = goldLabel,
			RewardCount = rewardCount,
			RewardIcon = rewardIcon,
			ClaimedOverlay = overlay,
			SelectedBadge = badge,
		}
		table.insert(rows, row)
		local stageId = entry.StageId
		local pressOrigin: Vector2? = nil
		local pressMoved = false
		track(button.InputBegan:Connect(function(input: InputObject)
			if input.UserInputType ~= Enum.UserInputType.Touch and input.UserInputType ~= Enum.UserInputType.MouseButton1 then
				return
			end
			pressOrigin = Vector2.new(input.Position.X, input.Position.Y)
			pressMoved = false
		end))
		track(button.InputChanged:Connect(function(input: InputObject)
			if pressOrigin == nil then
				return
			end
			if input.UserInputType ~= Enum.UserInputType.Touch and input.UserInputType ~= Enum.UserInputType.MouseMovement then
				return
			end
			local delta = Vector2.new(input.Position.X, input.Position.Y) - pressOrigin
			if delta.Magnitude > PRESS_SLOP then
				pressMoved = true
			end
		end))
		track(button.Activated:Connect(function()
			if pressMoved then
				return
			end
			selectStage(stageId)
		end))
	end
end

local function ensureDailyCells(gui: BuiltGui)
	if #gui.DailyCells > 0 then
		return
	end
	for index, rewardId in DailyReward.getRewardIds() do
		local frame = Instance.new("Frame")
		frame.Name = `DailyReward_{rewardId}`
		frame.BackgroundColor3 = COLOR_ROW
		frame.BorderSizePixel = 0
		frame.LayoutOrder = index
		corner(frame, 8)
		local stroke = panelStroke(frame, COLOR_PANEL_EDGE, 1.5)
		frame.Parent = gui.DailyRow
		local icon = Instance.new("ImageLabel")
		icon.Name = "Icon"
		icon.BackgroundTransparency = 1
		icon.BorderSizePixel = 0
		icon.AnchorPoint = Vector2.new(0.5, 0)
		icon.Position = UDim2.new(0.5, 0, 0, 4)
		icon.Size = UDim2.new(1, -8, 1, -22)
		icon.ScaleType = Enum.ScaleType.Fit
		icon.Parent = frame
		local count = text(frame, "Count", 12, COLOR_TEXT, Enum.TextXAlignment.Center)
		count.AnchorPoint = Vector2.new(0.5, 1)
		count.Position = UDim2.new(0.5, 0, 1, -2)
		count.Size = UDim2.new(1, -4, 0, 16)
		local overlay = Instance.new("Frame")
		overlay.Name = "ClaimedOverlay"
		overlay.BackgroundColor3 = Color3.new(0, 0, 0)
		overlay.BackgroundTransparency = 0.45
		overlay.BorderSizePixel = 0
		overlay.Size = UDim2.fromScale(1, 1)
		overlay.Visible = false
		overlay.ZIndex = 4
		corner(overlay, 8)
		overlay.Parent = frame
		local check = Instance.new("ImageLabel")
		check.Name = "Check"
		check.BackgroundTransparency = 1
		check.AnchorPoint = Vector2.new(0.5, 0.5)
		check.Position = UDim2.fromScale(0.5, 0.5)
		check.Size = UDim2.fromOffset(22, 22)
		check.ZIndex = 5
		check.Parent = overlay
		ItemIconUtil.apply(check, DailyReward.ItemIdClaimed)
		table.insert(gui.DailyCells, {
			Frame = frame,
			Icon = icon,
			Count = count,
			Stroke = stroke,
			RewardId = rewardId,
		})
	end
end

local function refreshDaily(gui: BuiltGui, playerData: PlayerData?)
	for _, cell in gui.DailyCells do
		DailyReward.applySlot(cell.Icon, cell.Count, cell.RewardId, false, cell.Stroke, COLOR_PANEL_EDGE)
		local overlay = cell.Frame:FindFirstChild("ClaimedOverlay")
		if overlay ~= nil and overlay:IsA("GuiObject") then
			overlay.Visible = playerData ~= nil and DailyReward.isClaimed(playerData, cell.RewardId)
		end
	end
end

local function wrappedHeight(source: string, width: number, textSize: number): number
	local bounds = TextService:GetTextSize(source, textSize, Enum.Font.GothamBold, Vector2.new(math.max(1, width), 1000))
	return math.max(textSize + 4, bounds.Y + 2)
end

local function clearLineHeight(source: string, width: number, textSize: number): number
	local bounds = TextService:GetTextSize(source, textSize, Enum.Font.GothamBold, Vector2.new(math.max(1, width - 16), 1000))
	return math.max(textSize + 6, bounds.Y + 6)
end

local function measureTextWidth(source: string, textSize: number): number
	return math.ceil(TextService:GetTextSize(source, textSize, Enum.Font.GothamBold, Vector2.new(4000, textSize + 8)).X)
end

local function countText(value: number): string
	return tostring(math.max(0, math.floor(value)))
end

-- 지급에 쓸 수 있는 수량은 무료 구슬, 보유 구슬, 아직 반영 전인 무료 충전을 합친 값입니다.
applyClearReward = function(gui: BuiltGui, player: Player, areaId: number, stageId: number, playerData: PlayerData?)
	local keys = LocalizationKeys.UI.AreaEntry
	local entry = AreaStageData.getStage(areaId, stageId)
	local gold = if entry ~= nil then CurrencyUtil.format(entry.RewardGold) else "0"
	local cost = Orb.getReqOrb(areaId, stageId)
	local available = Orb.getAvailable(playerData)
	local short = available < cost
	gui.ClearGold.Text = Localization.getTextAsync(keys.ClearGoldLine, player, { gold = gold })
	gui.PassAmount.Text = Localization.getTextAsync(keys.ClearPassLine, player, {
		xp = countText(PassProgress.getStageClearXp()),
	})
	gui.ClearNote.Text = Localization.getTextAsync(keys.ClearOrbCost, player, { cost = countText(cost) })
	gui.ClearShortage.Visible = short
	gui.ClearShortage.Text = if short
		then Localization.getTextAsync(keys.OrbShortage, player, {
			available = countText(available),
			cost = countText(cost),
		})
		else ""
end

local MATCHUP_TEXT = 16
local MATCHUP_ICON = 22

local function matchupTextWidth(source: string): number
	return math.ceil(TextService:GetTextSize(source, MATCHUP_TEXT, Enum.Font.GothamBold, Vector2.new(4000, 40)).X) + 2
end

local function layoutMatchupCluster(row: MatchupRow): (number, number)
	local gap = 6
	local padX = 10
	local padY = 4
	local contentHeight = math.max(MATCHUP_ICON, MATCHUP_TEXT + 4)
	local rowHeight = contentHeight + (padY * 2)
	local roleWidth = math.max(28, matchupTextWidth(row.Role.Text))
	local nameWidth = math.max(24, matchupTextWidth(row.Name.Text))
	row.Role.TextSize = MATCHUP_TEXT
	row.Role.TextWrapped = false
	row.Role.TextTruncate = Enum.TextTruncate.None
	row.Role.Position = UDim2.fromOffset(padX, padY)
	row.Role.Size = UDim2.fromOffset(roleWidth, contentHeight)
	local iconX = padX + roleWidth + gap
	row.Icon.Position = UDim2.fromOffset(iconX, padY + math.floor((contentHeight - MATCHUP_ICON) / 2))
	row.Icon.Size = UDim2.fromOffset(MATCHUP_ICON, MATCHUP_ICON)
	local nameX = iconX + MATCHUP_ICON + gap
	row.Name.TextSize = MATCHUP_TEXT
	row.Name.TextWrapped = false
	row.Name.TextTruncate = Enum.TextTruncate.None
	row.Name.Position = UDim2.fromOffset(nameX, padY)
	row.Name.Size = UDim2.fromOffset(nameWidth, contentHeight)
	local width = nameX + nameWidth + padX
	row.Frame.Size = UDim2.fromOffset(width, rowHeight)
	return width, rowHeight
end

local function layoutMatchup(gui: BuiltGui, width: number): number
	local guide = gui.Matchup
	if not guide.Frame.Visible then
		guide.Frame.Size = UDim2.fromOffset(width, 0)
		return 0
	end
	local pad = 8
	local clusterGap = 12
	local advantageWidth, advantageHeight = layoutMatchupCluster(guide.Advantage)
	local disadvantageWidth, disadvantageHeight = layoutMatchupCluster(guide.Disadvantage)
	local rowHeight = math.max(advantageHeight, disadvantageHeight)
	local groupWidth = advantageWidth + clusterGap + disadvantageWidth
	local startX = math.max(pad, math.floor((width - groupWidth) / 2))
	guide.Advantage.Frame.Position = UDim2.fromOffset(startX, pad)
	guide.Advantage.Frame.Size = UDim2.fromOffset(advantageWidth, rowHeight)
	guide.Disadvantage.Frame.Position = UDim2.fromOffset(startX + advantageWidth + clusterGap, pad)
	guide.Disadvantage.Frame.Size = UDim2.fromOffset(disadvantageWidth, rowHeight)
	local height = pad + rowHeight + pad
	guide.Frame.Size = UDim2.fromOffset(width, height)
	return height
end

local function minimumContentBody(gui: BuiltGui, rightWidth: number): number
	local enemyHeight = StageEnemyPanel.preferredHeight(rightWidth, 8, { Compact = true, FitBossLabel = true })
	local inner = math.max(40, rightWidth - 8)
	local note = clearLineHeight(if gui.ClearNote.Text ~= "" then gui.ClearNote.Text else "Uses 20 Orbs automatically on clear", inner, 13)
	local shortage = clearLineHeight(
		if gui.ClearShortage.Text ~= "" then gui.ClearShortage.Text else "Not enough Orbs · 19/20",
		inner,
		13
	)
	local clearHeight = 8 + 20 + note + 26 + shortage + 8
	local dailyTitleHeight = 16
	local dailyMin = 16 + 24
	local actionHeight = 16 + 2 + 44
	local sectionGap = 6
	return enemyHeight + clearHeight + dailyTitleHeight + actionHeight + (sectionGap * 3) + dailyMin
end

function layout(gui: BuiltGui)
	local safeSize = gui.SafeHost.AbsoluteSize
	if safeSize.X < 2 or safeSize.Y < 2 then
		return
	end
	-- 모든 해상도에서 같은 디자인 크기를 하나의 UIScale 로만 키우고 줄입니다.
	local gutter = UnitDeckGuiLayout.SAFE_GUTTER
	local usableWidth = math.max(1, safeSize.X - gutter)
	local usableHeight = math.max(1, safeSize.Y - gutter)
	local panelWidth = DESIGN_WIDTH
	local titleBar = 36
	local bodyPad = 4
	local columnGap = 12
	local bodyWidth = panelWidth - (bodyPad * 2)
	local matchupHeight = layoutMatchup(gui, bodyWidth)
	local matchupGap = if matchupHeight > 0 then 4 else 0
	local contentBody = DESIGN_HEIGHT - titleBar - bodyPad
	local panelHeight = titleBar + matchupHeight + matchupGap + contentBody + bodyPad
	local leftWidth = math.floor((bodyWidth - columnGap) * 0.58)
	local rightWidth = bodyWidth - columnGap - leftWidth
	local widthScale = math.min(UnitDeckGuiLayout.MAX_SCALE, usableWidth / panelWidth)
	local maxPanelHeight = usableHeight / math.max(widthScale, 0.05)
	local overflow = panelHeight - maxPanelHeight
	if overflow > 1 then
		local spare = math.max(0, contentBody - minimumContentBody(gui, rightWidth))
		local shrink = math.min(overflow, spare)
		contentBody -= shrink
		panelHeight -= shrink
	end
	local scale = math.min(UnitDeckGuiLayout.MAX_SCALE, usableWidth / panelWidth, usableHeight / panelHeight)
	gui.PanelScale.Scale = scale
	gui.Panel.Size = UDim2.fromOffset(panelWidth, panelHeight)

	local bodyHeight = contentBody
	local titleHeader = gui.Panel:FindFirstChild("Header")
	if titleHeader ~= nil and titleHeader:IsA("Frame") then
		titleHeader.Size = UDim2.new(1, 0, 0, titleBar)
	end
	gui.Matchup.Frame.Position = UDim2.fromOffset(bodyPad, titleBar)
	local body = gui.Panel:FindFirstChild("Body")
	if body ~= nil and body:IsA("Frame") then
		body.Position = UDim2.fromOffset(bodyPad, titleBar + matchupHeight + matchupGap)
		body.Size = UDim2.fromOffset(bodyWidth, bodyHeight)
	end
	local left = gui.StageScroll.Parent
	if left ~= nil and left:IsA("Frame") then
		left.Size = UDim2.fromOffset(leftWidth, bodyHeight)
	end
	local right = gui.EnemyPanel.Parent
	if right ~= nil and right:IsA("Frame") then
		right.Position = UDim2.fromOffset(leftWidth + columnGap, 0)
		right.Size = UDim2.fromOffset(rightWidth, bodyHeight)
		right.AnchorPoint = Vector2.zero
	end

	local textWidth = leftWidth - 16
	local freeHeight = math.min(36, wrappedHeight(gui.InfoFree.Text, textWidth - 22, 15))
	local grantHeight = math.min(36, wrappedHeight(gui.InfoGrant.Text, textWidth, 14))
	local duplicateHeight = math.min(36, wrappedHeight(gui.InfoDuplicate.Text, textWidth, 14))
	local timerHeight = 22
	local infoGap = 2
	local infoTop = 2
	local infoHeight = infoTop + freeHeight + infoGap + grantHeight + infoGap + duplicateHeight + infoGap + timerHeight + 2
	local sectionHeight = 20
	local headerTextSize = 14
	local headerHeight = 18
	local listTop = sectionHeight + 2 + headerHeight
	local countWidth = 108
	gui.SectionTitle.Position = UDim2.fromOffset(0, 0)
	gui.SectionTitle.Size = UDim2.new(1, -countWidth, 0, sectionHeight)
	gui.SectionTitle.TextSize = 16
	gui.SectionTitle.TextTruncate = Enum.TextTruncate.AtEnd
	gui.SectionTitle.TextWrapped = false
	gui.StageCount.Position = UDim2.new(1, -countWidth, 0, 0)
	gui.StageCount.Size = UDim2.fromOffset(countWidth, sectionHeight)
	gui.StageCount.TextSize = 15
	gui.StageCount.TextWrapped = false
	gui.StageCount.TextXAlignment = Enum.TextXAlignment.Right
	local scrollBar = gui.StageScroll.ScrollBarThickness
	local rowInset = 8
	local contentWidth = math.max(120, leftWidth - rowInset - scrollBar)
	local header = gui.HeaderStage.Parent
	if header ~= nil and header:IsA("Frame") then
		header.Position = UDim2.fromOffset(rowInset, sectionHeight + 2)
		header.Size = UDim2.fromOffset(contentWidth, headerHeight)
	end
	local listHeight = math.max(44, bodyHeight - listTop - infoHeight - 4)
	local rowGap = 6
	local listChrome = 16
	local rowsOfFour = math.floor((listHeight - listChrome - (rowGap * 3)) / 4)
	local rowHeight = if rowsOfFour >= 44 then 44 elseif rowsOfFour >= 34 then rowsOfFour else 42
	gui.StageScroll.Position = UDim2.fromOffset(0, listTop)
	gui.StageScroll.Size = UDim2.fromOffset(leftWidth, listHeight)
	local listLayout = gui.StageScroll:FindFirstChildOfClass("UIListLayout")
	if listLayout ~= nil then
		listLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
		listLayout.Padding = UDim.new(0, rowGap)
	end
	local listPadding = gui.StageScroll:FindFirstChildOfClass("UIPadding")
	if listPadding ~= nil then
		listPadding.PaddingLeft = UDim.new(0, rowInset)
		listPadding.PaddingRight = UDim.new(0, 0)
		listPadding.PaddingTop = UDim.new(0, 4)
		listPadding.PaddingBottom = UDim.new(0, 12)
	end
	local badgeSample = if rows[1] ~= nil then rows[1].SelectedBadge.Text else ""
	local badgeWidth = math.max(72, measureTextWidth(badgeSample, 14) + 18)
	local goldIconSize = 22
	local goldTextWidth = 64
	local rewardIconSize = 26
	local rewardTextWidth = 64
	local function lineWidth(source: string): number
		return math.ceil(TextService:GetTextSize(source, headerTextSize, Enum.Font.GothamBold, Vector2.new(2000, 40)).X)
	end
	local rewardFull = lineWidth(gui.HeaderReward.Text)
	local rewardLine = wrappedHeight(gui.HeaderReward.Text, 2000, headerTextSize)
	local rewardNeed = rewardFull + 6
	if rewardFull > 96 then
		local probe = rewardFull
		while probe > 72 do
			probe -= 4
			if wrappedHeight(gui.HeaderReward.Text, probe, headerTextSize) <= rewardLine * 2 + 4 then
				rewardNeed = probe + 6
			else
				break
			end
		end
	end
	local goldNeed = math.max(lineWidth(gui.HeaderGold.Text) + 6, goldIconSize + 6 + goldTextWidth)
	local nameNeed = math.max(lineWidth(gui.HeaderStage.Text) + 6, 72)
	rewardNeed = math.max(rewardNeed, rewardIconSize + 4 + rewardTextWidth)
	local pads = 8 + 8
	local used = pads + nameNeed + goldNeed + rewardNeed + badgeWidth
	if used > contentWidth then
		local overflow = used - contentWidth
		badgeWidth = math.max(measureTextWidth(badgeSample, 14) + 18, badgeWidth - overflow)
		used = pads + nameNeed + goldNeed + rewardNeed + badgeWidth
		if used > contentWidth then
			nameNeed = math.max(56, nameNeed - (used - contentWidth))
		end
	end
	local extra = math.max(0, contentWidth - (pads + nameNeed + goldNeed + rewardNeed + badgeWidth))
	local nameWidth = nameNeed + math.floor(extra * 0.4)
	local rewardWidth = rewardNeed + math.floor(extra * 0.35)
	local goldWidth = goldNeed + (extra - math.floor(extra * 0.4) - math.floor(extra * 0.35))
	local innerWidth = math.max(1, contentWidth - pads)
	local columnSum = nameWidth + goldWidth + rewardWidth + badgeWidth
	if columnSum > innerWidth and columnSum > 0 then
		local fitted = innerWidth / columnSum
		nameWidth = math.max(36, math.floor(nameWidth * fitted))
		goldWidth = math.max(44, math.floor(goldWidth * fitted))
		rewardWidth = math.max(44, math.floor(rewardWidth * fitted))
		badgeWidth = math.max(measureTextWidth(badgeSample, 14) + 18, innerWidth - nameWidth - goldWidth - rewardWidth)
		if nameWidth + goldWidth + rewardWidth + badgeWidth > innerWidth then
			rewardWidth = math.max(36, innerWidth - nameWidth - goldWidth - badgeWidth)
		end
	end
	local nameX = 8
	local goldX = nameX + nameWidth
	local rewardX = goldX + goldWidth
	goldTextWidth = math.max(40, goldWidth - goldIconSize - 6)
	rewardTextWidth = math.max(40, rewardWidth - rewardIconSize - 4)
	gui.HeaderStage.TextSize = headerTextSize
	gui.HeaderGold.TextSize = headerTextSize
	gui.HeaderReward.TextSize = headerTextSize
	gui.HeaderStage.TextWrapped = true
	gui.HeaderGold.TextWrapped = true
	gui.HeaderReward.TextWrapped = true
	gui.HeaderStage.TextTruncate = Enum.TextTruncate.None
	gui.HeaderGold.TextTruncate = Enum.TextTruncate.None
	gui.HeaderReward.TextTruncate = Enum.TextTruncate.None
	gui.HeaderStage.TextYAlignment = Enum.TextYAlignment.Center
	gui.HeaderGold.TextYAlignment = Enum.TextYAlignment.Center
	gui.HeaderReward.TextYAlignment = Enum.TextYAlignment.Center
	headerHeight = math.max(
		18,
		wrappedHeight(gui.HeaderStage.Text, nameWidth, headerTextSize),
		wrappedHeight(gui.HeaderGold.Text, goldWidth, headerTextSize),
		wrappedHeight(gui.HeaderReward.Text, rewardWidth, headerTextSize)
	)
	listTop = sectionHeight + 2 + headerHeight
	listHeight = math.max(44, bodyHeight - listTop - infoHeight - 4)
	gui.StageScroll.Position = UDim2.fromOffset(0, listTop)
	gui.StageScroll.Size = UDim2.fromOffset(leftWidth, listHeight)
	if header ~= nil and header:IsA("Frame") then
		header.Position = UDim2.fromOffset(rowInset, sectionHeight + 2)
		header.Size = UDim2.fromOffset(contentWidth, headerHeight)
	end
	gui.HeaderStage.Position = UDim2.fromOffset(nameX, 0)
	gui.HeaderStage.Size = UDim2.fromOffset(nameWidth, headerHeight)
	gui.HeaderGold.Position = UDim2.fromOffset(goldX, 0)
	gui.HeaderGold.Size = UDim2.fromOffset(goldWidth, headerHeight)
	gui.HeaderReward.Position = UDim2.fromOffset(rewardX, 0)
	gui.HeaderReward.Size = UDim2.fromOffset(rewardWidth, headerHeight)
	for _, row in rows do
		row.Button.Size = UDim2.fromOffset(contentWidth, rowHeight)
		row.NameLabel.Position = UDim2.fromOffset(nameX, 0)
		row.NameLabel.Size = UDim2.fromOffset(nameWidth, rowHeight)
		local rowGoldIcon = row.Button:FindFirstChild("GoldIcon")
		if rowGoldIcon ~= nil and rowGoldIcon:IsA("GuiObject") then
			rowGoldIcon.Position = UDim2.fromOffset(goldX, math.floor((rowHeight - goldIconSize) / 2))
			rowGoldIcon.Size = UDim2.fromOffset(goldIconSize, goldIconSize)
		end
		row.GoldLabel.Position = UDim2.fromOffset(goldX + goldIconSize + 6, 0)
		row.GoldLabel.Size = UDim2.fromOffset(goldTextWidth, rowHeight)
		row.RewardIcon.Position = UDim2.fromOffset(rewardX, math.floor((rowHeight - rewardIconSize) / 2))
		row.RewardIcon.Size = UDim2.fromOffset(rewardIconSize, rewardIconSize)
		row.RewardCount.Position = UDim2.fromOffset(rewardX + rewardIconSize + 4, 0)
		row.RewardCount.Size = UDim2.fromOffset(rewardTextWidth, rowHeight)
		local overlayHeight = 28
		row.ClaimedOverlay.Position = UDim2.fromOffset(rewardX, math.floor((rowHeight - overlayHeight) / 2))
		row.ClaimedOverlay.Size = UDim2.fromOffset(rewardWidth, overlayHeight)
		row.SelectedBadge.Size = UDim2.fromOffset(badgeWidth, 22)
		row.SelectedBadge.Position = UDim2.new(1, -6, 0.5, 0)
	end

	local info = gui.InfoFree.Parent
	if info ~= nil and info:IsA("Frame") then
		info.AnchorPoint = Vector2.new(0, 1)
		info.Position = UDim2.new(0, 0, 1, 0)
		info.Size = UDim2.new(1, 0, 0, infoHeight)
	end
	local infoIcon = if info ~= nil then info:FindFirstChildWhichIsA("ImageLabel") else nil
	if infoIcon ~= nil then
		infoIcon.Position = UDim2.fromOffset(8, infoTop + 1)
		infoIcon.Size = UDim2.fromOffset(16, 16)
	end
	gui.InfoFree.Position = UDim2.fromOffset(28, infoTop)
	gui.InfoFree.Size = UDim2.new(1, -36, 0, freeHeight)
	gui.InfoFree.TextSize = 15
	gui.InfoFree.TextWrapped = true
	gui.InfoFree.TextYAlignment = Enum.TextYAlignment.Top
	local grantY = infoTop + freeHeight + infoGap
	gui.InfoGrant.Position = UDim2.fromOffset(8, grantY)
	gui.InfoGrant.Size = UDim2.new(1, -16, 0, grantHeight)
	gui.InfoGrant.TextSize = 14
	gui.InfoGrant.TextWrapped = true
	gui.InfoGrant.TextYAlignment = Enum.TextYAlignment.Top
	local duplicateY = grantY + grantHeight + infoGap
	gui.InfoDuplicate.Position = UDim2.fromOffset(8, duplicateY)
	gui.InfoDuplicate.Size = UDim2.new(1, -16, 0, duplicateHeight)
	gui.InfoDuplicate.TextSize = 14
	gui.InfoDuplicate.TextWrapped = true
	gui.InfoDuplicate.TextYAlignment = Enum.TextYAlignment.Top
	local timerY = duplicateY + duplicateHeight + infoGap
	local timerBlock = 132 + 4 + 72
	gui.ResetLabel.Position = UDim2.fromOffset(8, timerY)
	gui.ResetLabel.Size = UDim2.new(1, -(8 + timerBlock + 8), 0, timerHeight)
	gui.ResetLabel.TextSize = 14
	gui.ResetLabel.TextWrapped = false
	gui.ResetLabel.TextTruncate = Enum.TextTruncate.AtEnd
	gui.ResetLabel.TextYAlignment = Enum.TextYAlignment.Center
	gui.TimerDigits.TextSize = 15
	gui.TimerDigits.TextWrapped = false
	gui.TimerDigits.TextYAlignment = Enum.TextYAlignment.Center
	gui.TimerDigits.Position = UDim2.new(1, -(8 + timerBlock), 0, timerY)
	gui.TimerDigits.Size = UDim2.fromOffset(132, timerHeight)
	gui.TimerUnit.TextSize = 13
	gui.TimerUnit.TextWrapped = false
	gui.TimerUnit.TextYAlignment = Enum.TextYAlignment.Center
	gui.TimerUnit.Position = UDim2.new(1, -(8 + 72), 0, timerY)
	gui.TimerUnit.Size = UDim2.fromOffset(72, timerHeight)

	local enemyOptions: StageEnemyPanel.Options = { Compact = true, FitBossLabel = true }
	local enemyGrid = StageEnemyPanel.getGrid(gui.EnemyPanel)
	local slotCount = if enemyGrid ~= nil then #StageEnemySlot.collect(enemyGrid) else 0
	local enemyPreferred = StageEnemyPanel.preferredHeight(rightWidth, math.max(slotCount, 8), enemyOptions)
	local dailyGap = 8
	local dailyCardWidth = math.floor((rightWidth - (dailyGap * 3)) / 4)
	local sectionGap = 6
	local clearPad = 4
	local clearTitleHeight = 20
	local noteSize = 13
	local valueSize = 15
	local valueIcon = 22
	local rowHeight = 26
	local lineGap = 2
	local innerWidth = math.max(40, rightWidth - (clearPad * 2))
	local noteHeight = clearLineHeight(gui.ClearNote.Text, innerWidth, noteSize)
	local showShortage = gui.ClearShortage.Visible and gui.ClearShortage.Text ~= ""
	local shortageHeight = if showShortage then clearLineHeight(gui.ClearShortage.Text, innerWidth, noteSize) else 0
	local halfText = math.max(40, math.floor(rightWidth * 0.5) - clearPad - valueIcon - 12)
	local stackValues = measureTextWidth(gui.ClearGold.Text, valueSize) > halfText
		or measureTextWidth(gui.PassAmount.Text, valueSize) > halfText
	local clearValueHeight = if stackValues then (rowHeight * 2) + lineGap else rowHeight
	local clearHeight = (clearPad * 2) + clearTitleHeight + lineGap + noteHeight + lineGap + clearValueHeight
	if shortageHeight > 0 then
		clearHeight += lineGap + shortageHeight
	end
	local dailyTitleHeight = 16
	local countHeight = 16
	local buttonHeight = 44
	local noticeHeight = 16
	local actionHeight = noticeHeight + 2 + buttonHeight
	local dailyFloor = countHeight + 24
	local reserved = sectionGap + clearHeight + sectionGap + dailyTitleHeight + sectionGap + actionHeight + dailyFloor
	local enemyHeight = math.min(enemyPreferred, math.max(64, bodyHeight - reserved))
	local dailyRoom = bodyHeight - enemyHeight - sectionGap - clearHeight - sectionGap - dailyTitleHeight - sectionGap - actionHeight
	local dailyCap = math.max(1, math.floor(dailyCardWidth * 72 / 64))
	local dailyHeight = math.clamp(dailyRoom, math.min(dailyFloor, math.max(1, dailyRoom)), dailyCap)
	local cardIcon = math.max(1, math.min(dailyCardWidth - 12, dailyHeight - countHeight - 8))
	gui.EnemyPanel.Position = UDim2.fromOffset(0, 0)
	gui.EnemyPanel.Size = UDim2.fromOffset(rightWidth, enemyHeight)
	StageEnemyPanel.layout(gui.EnemyPanel, enemyOptions)

	local clearY = enemyHeight + sectionGap
	gui.ClearTitle.Position = UDim2.fromOffset(clearPad, clearPad)
	gui.ClearTitle.Size = UDim2.fromOffset(innerWidth, clearTitleHeight)
	gui.ClearTitle.TextSize = 15
	gui.ClearTitle.TextWrapped = true
	gui.ClearTitle.TextTruncate = Enum.TextTruncate.None
	gui.ClearTitle.TextYAlignment = Enum.TextYAlignment.Center
	gui.ClearTitle.TextXAlignment = Enum.TextXAlignment.Left
	local clearPanel = gui.ClearTitle.Parent
	if clearPanel ~= nil and clearPanel:IsA("Frame") then
		clearPanel.AnchorPoint = Vector2.zero
		clearPanel.Position = UDim2.fromOffset(0, clearY)
		clearPanel.Size = UDim2.fromOffset(rightWidth, clearHeight)
	end
	local noteY = clearPad + clearTitleHeight + lineGap
	gui.ClearNote.Position = UDim2.fromOffset(clearPad, noteY)
	gui.ClearNote.Size = UDim2.fromOffset(innerWidth, noteHeight)
	gui.ClearNote.TextSize = noteSize
	gui.ClearNote.TextWrapped = true
	gui.ClearNote.TextTruncate = Enum.TextTruncate.None
	gui.ClearNote.TextYAlignment = Enum.TextYAlignment.Top
	gui.ClearNote.TextXAlignment = Enum.TextXAlignment.Left
	local valueY = noteY + noteHeight + lineGap
	gui.PassLabel.Visible = false
	local function placeValue(iconName: string, label: TextLabel, x: number, y: number, labelWidth: number)
		local icon = if clearPanel ~= nil then clearPanel:FindFirstChild(iconName) else nil
		if icon ~= nil and icon:IsA("ImageLabel") then
			icon.Position = UDim2.fromOffset(x, y + math.floor((rowHeight - valueIcon) / 2))
			icon.Size = UDim2.fromOffset(valueIcon, valueIcon)
		end
		label.Position = UDim2.fromOffset(x + valueIcon + 6, y)
		label.Size = UDim2.fromOffset(labelWidth, rowHeight)
		label.TextSize = valueSize
		label.TextWrapped = false
		label.TextTruncate = Enum.TextTruncate.None
		label.TextYAlignment = Enum.TextYAlignment.Center
		label.TextXAlignment = Enum.TextXAlignment.Left
	end
	if stackValues then
		placeValue("GoldIcon", gui.ClearGold, clearPad, valueY, math.max(40, innerWidth - valueIcon - 6))
		placeValue("PassIcon", gui.PassAmount, clearPad, valueY + rowHeight + lineGap, math.max(40, innerWidth - valueIcon - 6))
	else
		local mid = math.floor(rightWidth * 0.5)
		placeValue("GoldIcon", gui.ClearGold, clearPad, valueY, math.max(40, mid - clearPad - valueIcon - 12))
		placeValue("PassIcon", gui.PassAmount, mid, valueY, math.max(40, rightWidth - mid - valueIcon - 6 - clearPad))
	end
	gui.ClearShortage.Position = UDim2.fromOffset(clearPad, valueY + clearValueHeight + lineGap)
	gui.ClearShortage.Size = UDim2.fromOffset(innerWidth, shortageHeight)
	gui.ClearShortage.TextSize = noteSize
	gui.ClearShortage.TextWrapped = true
	gui.ClearShortage.TextTruncate = Enum.TextTruncate.None
	gui.ClearShortage.TextYAlignment = Enum.TextYAlignment.Top
	gui.ClearShortage.TextXAlignment = Enum.TextXAlignment.Left

	local dailyY = clearY + clearHeight + sectionGap
	gui.DailyTitle.AnchorPoint = Vector2.zero
	gui.DailyTitle.Position = UDim2.fromOffset(0, dailyY)
	gui.DailyTitle.Size = UDim2.fromOffset(rightWidth, dailyTitleHeight)
	gui.DailyTitle.TextSize = 15
	gui.DailyRow.AnchorPoint = Vector2.zero
	gui.DailyRow.Position = UDim2.fromOffset(0, dailyY + dailyTitleHeight)
	gui.DailyRow.Size = UDim2.fromOffset(rightWidth, dailyHeight)
	local dailyGrid = gui.DailyRow:FindFirstChildOfClass("UIGridLayout")
	if dailyGrid ~= nil then
		dailyGrid.FillDirection = Enum.FillDirection.Horizontal
		dailyGrid.FillDirectionMaxCells = 4
		dailyGrid.CellPadding = UDim2.fromOffset(dailyGap, 0)
		dailyGrid.CellSize = UDim2.fromOffset(dailyCardWidth, dailyHeight)
	end
	local iconTop = math.max(4, math.floor((dailyHeight - cardIcon - countHeight) / 2))
	for _, cell in gui.DailyCells do
		cell.Icon.AnchorPoint = Vector2.new(0.5, 0)
		cell.Icon.Position = UDim2.new(0.5, 0, 0, iconTop)
		cell.Icon.Size = UDim2.fromOffset(cardIcon, cardIcon)
		cell.Icon.ScaleType = Enum.ScaleType.Fit
		cell.Count.AnchorPoint = Vector2.new(0.5, 0)
		cell.Count.Position = UDim2.new(0.5, 0, 0, iconTop + cardIcon)
		cell.Count.Size = UDim2.new(1, -4, 0, countHeight)
		cell.Count.TextSize = math.clamp(countHeight - 2, 12, 16)
		local overlay = cell.Frame:FindFirstChild("ClaimedOverlay")
		local check = if overlay ~= nil then overlay:FindFirstChild("Check") else nil
		if check ~= nil and check:IsA("ImageLabel") then
			local checkSize = math.clamp(math.floor(cardIcon * 0.5), 16, 28)
			check.Size = UDim2.fromOffset(checkSize, checkSize)
		end
	end
	gui.ActionColumn.AnchorPoint = Vector2.new(0, 1)
	gui.ActionColumn.Position = UDim2.new(0, 0, 1, 0)
	gui.ActionColumn.Size = UDim2.fromOffset(rightWidth, actionHeight)
	gui.DeckNotice.Size = UDim2.new(1, 0, 0, noticeHeight)
	gui.DeckNotice.TextSize = 12
	local actionRow = gui.ActionColumn:FindFirstChild("ActionRow")
	if actionRow ~= nil and actionRow:IsA("Frame") then
		actionRow.Position = UDim2.fromOffset(0, noticeHeight + 2)
		actionRow.Size = UDim2.new(1, 0, 0, buttonHeight)
	end
	gui.PlayButton.TextSize = 18
end

local COLOR_CHALLENGE_DISABLED = Color3.fromRGB(58, 50, 84)
local COLOR_CHALLENGE_DISABLED_TEXT = Color3.fromRGB(168, 160, 188)

local function applyDeckAction(gui: BuiltGui, player: Player, data: PlayerData?)
	local keys = LocalizationKeys.UI.ElementDungeon
	local areaId = currentAreaId
	local count = if data ~= nil and areaId ~= nil then DeckRules.elementValidCount(data, areaId) else 0
	local complete = count >= DeckRules.MAX_EQUIPPED
	local canChallenge = complete and not UnitDeckScreenController.isSaving() and not isTeleporting
	gui.DeckCount.Text = `{count}/{DeckRules.MAX_EQUIPPED}`
	gui.DeckCheck.Visible = complete
	gui.DeckNotice.Text = if complete
		then Localization.getTextAsync(keys.DeckReady, player)
		else Localization.getTextAsync(keys.EquipEight, player)
	gui.DeckButton.Active = true
	gui.DeckButton.Selectable = true
	gui.PlayButton.Active = canChallenge
	gui.PlayButton.Selectable = canChallenge
	gui.PlayButton.AutoButtonColor = false
	if canChallenge then
		gui.PlayButton.BackgroundColor3 = COLOR_MINT
		MintTextStyle.apply(gui.PlayButton)
	else
		gui.PlayButton.BackgroundColor3 = COLOR_CHALLENGE_DISABLED
		gui.PlayButton.TextColor3 = COLOR_CHALLENGE_DISABLED_TEXT
		MintTextStyle.showOnDark(gui.PlayButton)
	end
end

local function resolvedText(key: string, player: Player, args: Localization.TextArgs?): string?
	local value = Localization.getTextAsync(key, player, args)
	if value == "" or value == key or string.find(value, "{", 1, true) ~= nil then
		return nil
	end
	return value
end

local function hideMatchup(gui: BuiltGui)
	local guide = gui.Matchup
	guide.Frame.Visible = false
	guide.Advantage.Role.Text = ""
	guide.Advantage.Name.Text = ""
	guide.Disadvantage.Role.Text = ""
	guide.Disadvantage.Name.Text = ""
	ItemIconUtil.clear(guide.Advantage.Icon)
	ItemIconUtil.clear(guide.Disadvantage.Icon)
end

local function applyGuideIcon(icon: ImageLabel, element: string): boolean
	local itemId = UnitTemplateUtil.getElementItemId(element)
	if itemId == nil or not ItemIconUtil.apply(icon, itemId) then
		ItemIconUtil.clear(icon)
		icon.ImageTransparency = 1
		return false
	end
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ImageTransparency = 0
	return true
end

local function applyMatchup(gui: BuiltGui, player: Player, element: Enums.ElementType?)
	if element == nil or element == Enums.ElementTypes.None then
		hideMatchup(gui)
		return
	end
	local dungeonElement = element :: ElementRules.ElementType
	local advantage = ElementRules.getAdvantageSource(dungeonElement)
	local disadvantage = ElementRules.getAdvantageTarget(dungeonElement)
	if advantage == nil or disadvantage == nil then
		hideMatchup(gui)
		return
	end
	if not ElementRules.isSecondaryEffectImmune(advantage, dungeonElement) or not ElementRules.isSecondaryEffectImmune(dungeonElement, disadvantage) then
		hideMatchup(gui)
		return
	end

	local keys = LocalizationKeys.UI.ElementDungeon
	local advantageName = resolvedText(`Element.{advantage}.Name`, player)
	local disadvantageName = resolvedText(`Element.{disadvantage}.Name`, player)
	local advantageLabel = resolvedText(keys.MatchupAdvantage, player)
	local disadvantageLabel = resolvedText(keys.MatchupDisadvantage, player)
	if advantageName == nil
		or disadvantageName == nil
		or advantageLabel == nil
		or disadvantageLabel == nil
		or not applyGuideIcon(gui.Matchup.Advantage.Icon, advantage)
		or not applyGuideIcon(gui.Matchup.Disadvantage.Icon, disadvantage)
	then
		hideMatchup(gui)
		return
	end

	local guide = gui.Matchup
	guide.Advantage.Role.Text = advantageLabel
	guide.Advantage.Name.Text = advantageName
	guide.Disadvantage.Role.Text = disadvantageLabel
	guide.Disadvantage.Name.Text = disadvantageName
	guide.Frame.Visible = true
end

local function refreshOpen()
	local gui = built
	local areaId = currentAreaId
	local player = Players.LocalPlayer
	if gui == nil or areaId == nil or player == nil then
		return
	end
	local playerData = PlayerDataController.get()
	local area = AreaData.getArea(areaId)
	gui.Title.Text = AreaDisplayTextUtil.getLocalizedAreaName(areaId, player) or ""
	local elementId = if area ~= nil then UnitTemplateUtil.getElementItemId(area.Element) else nil
	if elementId ~= nil and ItemIconUtil.apply(gui.ElementIcon, elementId) then
		gui.ElementIcon.ImageTransparency = 0
	else
		ItemIconUtil.clear(gui.ElementIcon)
		gui.ElementIcon.ImageTransparency = 1
	end
	applyStaticText(gui, player)
	applyMatchup(gui, player, if area ~= nil then area.Element else nil)
	applyTimer(gui, player)
	buildRows(areaId, player, playerData)
	local ids = stageIds(areaId)
	if table.find(ids, selectedStage) == nil then
		selectedStage = ids[1] or 1
	end
	selectStage(selectedStage, true)
	refreshDaily(gui, playerData)
	applyDeckAction(gui, player, playerData)
	layout(gui)
end

local function startTimer()
	if timerThread ~= nil then
		pcall(task.cancel, timerThread)
		timerThread = nil
	end
	timerThread = task.spawn(function()
		local refreshedAtReset = false
		while built ~= nil and built.ScreenGui.Enabled do
			local player = Players.LocalPlayer
			if player ~= nil and built ~= nil then
				applyTimer(built, player)
				local _, resetUnix = ElementDungeonState.queryReset()
				local remaining = if resetUnix ~= nil then resetUnix - TimeUtil.getCurrentUnixTime() else 1
				if remaining <= 0 and not refreshedAtReset and currentAreaId ~= nil then
					refreshedAtReset = true
					selectStage(selectedStage, true)
				elseif remaining > 0 then
					refreshedAtReset = false
				end
			end
			task.wait(1)
		end
	end)
end

local function createMatchupRow(parent: Frame, name: string, roleColor: Color3, background: Color3): MatchupRow
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundColor3 = background
	frame.BackgroundTransparency = 0
	frame.BorderSizePixel = 0
	frame.Size = UDim2.fromOffset(120, 30)
	frame.Parent = parent
	corner(frame, 8)
	local edge = Instance.new("UIStroke")
	edge.Name = "PanelStroke"
	edge.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	edge.Color = roleColor
	edge.Thickness = 1
	edge.Transparency = 0.45
	edge.Parent = frame
	local role = text(frame, "Role", MATCHUP_TEXT, roleColor, Enum.TextXAlignment.Left)
	role.TextTruncate = Enum.TextTruncate.None
	MintTextStyle.showOnDark(role)
	local icon = Instance.new("ImageLabel")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.ScaleType = Enum.ScaleType.Fit
	icon.Parent = frame
	local nameLabel = text(frame, "ElementName", MATCHUP_TEXT, COLOR_TEXT, Enum.TextXAlignment.Left)
	nameLabel.TextTruncate = Enum.TextTruncate.None
	MintTextStyle.showOnDark(nameLabel)
	return {
		Frame = frame,
		Role = role,
		Icon = icon,
		Name = nameLabel,
	}
end

local function createMatchup(parent: Frame): MatchupGuide
	local frame = Instance.new("Frame")
	frame.Name = "MatchupGuide"
	frame.BackgroundColor3 = COLOR_INFO
	frame.BorderSizePixel = 0
	frame.Visible = false
	frame.ClipsDescendants = false
	frame.ZIndex = 3
	frame.Parent = parent
	corner(frame, 10)
	panelStroke(frame, COLOR_PANEL_EDGE, 1)
	local advantage = createMatchupRow(frame, "Advantage", COLOR_MINT, Color3.fromRGB(28, 56, 60))
	local disadvantage = createMatchupRow(frame, "Disadvantage", COLOR_CORAL, Color3.fromRGB(68, 36, 44))
	return {
		Frame = frame,
		Advantage = advantage,
		Disadvantage = disadvantage,
	}
end

local function build(screenGui: ScreenGui): BuiltGui
	screenGui.ResetOnSpawn = false
	screenGui.IgnoreGuiInset = false
	screenGui.ClipToDeviceSafeArea = true
	screenGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.DisplayOrder = 30
	screenGui.Enabled = false

	local safeHost = Instance.new("Frame")
	safeHost.Name = "SafeHost"
	safeHost.BackgroundTransparency = 1
	safeHost.BorderSizePixel = 0
	safeHost.Position = UDim2.fromOffset(0, 0)
	safeHost.Size = UDim2.fromScale(1, 1)
	safeHost.Parent = screenGui

	local panel = Instance.new("Frame")
	panel.Name = "MainPanel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.BackgroundColor3 = COLOR_PANEL
	panel.BorderSizePixel = 0
	panel.Parent = safeHost
	corner(panel, 16)
	panelStroke(panel, COLOR_PANEL_EDGE, 2)
	local panelScale = Instance.new("UIScale")
	panelScale.Name = "PanelScale"
	panelScale.Parent = panel

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, 48)
	header.Parent = panel
	local titleGroup = Instance.new("Frame")
	titleGroup.Name = "TitleGroup"
	titleGroup.BackgroundTransparency = 1
	titleGroup.AnchorPoint = Vector2.new(0.5, 0.5)
	titleGroup.Position = UDim2.fromScale(0.5, 0.5)
	titleGroup.AutomaticSize = Enum.AutomaticSize.X
	titleGroup.Size = UDim2.fromOffset(0, 28)
	titleGroup.Parent = header
	local titleLayout = Instance.new("UIListLayout")
	titleLayout.FillDirection = Enum.FillDirection.Horizontal
	titleLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	titleLayout.Padding = UDim.new(0, 8)
	titleLayout.SortOrder = Enum.SortOrder.LayoutOrder
	titleLayout.Parent = titleGroup
	local titleLimit = Instance.new("UISizeConstraint")
	titleLimit.MaxSize = Vector2.new(480, 28)
	titleLimit.Parent = titleGroup
	local elementIcon = Instance.new("ImageLabel")
	elementIcon.Name = "ElementIcon"
	elementIcon.BackgroundTransparency = 1
	elementIcon.LayoutOrder = 1
	elementIcon.Size = UDim2.fromOffset(28, 28)
	elementIcon.ScaleType = Enum.ScaleType.Fit
	elementIcon.Parent = titleGroup
	local title = text(titleGroup, "Title", 20, COLOR_TEXT, Enum.TextXAlignment.Left)
	title.LayoutOrder = 2
	title.AutomaticSize = Enum.AutomaticSize.X
	title.Size = UDim2.fromOffset(0, 28)
	title.TextWrapped = false
	title.TextTruncate = Enum.TextTruncate.AtEnd
	title.FontFace = FONT_BLACK
	local titleTextLimit = Instance.new("UISizeConstraint")
	titleTextLimit.MaxSize = Vector2.new(440, 28)
	titleTextLimit.Parent = title
	local closeButton = Instance.new("TextButton")
	closeButton.Name = "CloseButton"
	closeButton.AutoButtonColor = false
	closeButton.Text = ""
	closeButton.AnchorPoint = Vector2.new(1, 0.5)
	closeButton.Position = UDim2.new(1, -12, 0.5, 0)
	closeButton.Size = UDim2.fromOffset(32, 32)
	closeButton.BackgroundColor3 = COLOR_ROW
	closeButton.BorderSizePixel = 0
	closeButton.Parent = header
	corner(closeButton, 8)
	local closeIcon = Instance.new("ImageLabel")
	closeIcon.Name = "Icon"
	closeIcon.BackgroundTransparency = 1
	closeIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	closeIcon.Position = UDim2.fromScale(0.5, 0.5)
	closeIcon.Size = UDim2.fromOffset(16, 16)
	closeIcon.Parent = closeButton
	ItemIconUtil.apply(closeIcon, UIIconIds.Close)

	local matchup = createMatchup(panel)

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(8, 48)
	body.Size = UDim2.new(1, -16, 1, -56)
	body.Parent = panel

	local left = Instance.new("Frame")
	left.Name = "StageColumn"
	left.BackgroundTransparency = 1
	left.Size = UDim2.fromOffset(LEFT_WIDTH, 300)
	left.Parent = body
	local sectionTitle = text(left, "SectionTitle", 16, COLOR_TEXT, Enum.TextXAlignment.Left)
	sectionTitle.Size = UDim2.new(0.58, 0, 0, 26)
	sectionTitle.TextSize = 18
	sectionTitle.FontFace = FONT_BLACK
	local stageCount = text(left, "StageCount", 16, COLOR_HEADER, Enum.TextXAlignment.Right)
	stageCount.Position = UDim2.new(0.6, 0, 0, 0)
	stageCount.Size = UDim2.new(0.4, 0, 0, 22)

	local headerRow = Instance.new("Frame")
	headerRow.Name = "ColumnHeader"
	headerRow.BackgroundTransparency = 1
	headerRow.Position = UDim2.fromOffset(ROW_INSET, 30)
	headerRow.Size = UDim2.new(1, -(ROW_INSET * 2), 0, 22)
	headerRow.Parent = left
	local headerStage = text(headerRow, "Stage", 16, COLOR_HEADER, Enum.TextXAlignment.Left)
	headerStage.Position = UDim2.fromOffset(COL_NAME_X, 0)
	headerStage.Size = UDim2.fromOffset(100, 22)
	local headerGold = text(headerRow, "ClearGold", 16, COLOR_HEADER, Enum.TextXAlignment.Left)
	headerGold.Position = UDim2.fromOffset(COL_GOLD_X, 0)
	headerGold.Size = UDim2.fromOffset(82, 22)
	local headerReward = text(headerRow, "FirstClear", 16, COLOR_HEADER, Enum.TextXAlignment.Left)
	headerReward.Position = UDim2.fromOffset(COL_REWARD_X, 0)
	headerReward.Size = UDim2.new(1, -COL_REWARD_X, 0, 22)
	headerStage.TextWrapped = false
	headerGold.TextWrapped = false
	headerReward.TextWrapped = false
	headerStage.TextTruncate = Enum.TextTruncate.AtEnd
	headerGold.TextTruncate = Enum.TextTruncate.AtEnd
	headerReward.TextTruncate = Enum.TextTruncate.AtEnd

	local stageScroll = Instance.new("ScrollingFrame")
	stageScroll.Name = "StageList"
	stageScroll.BackgroundTransparency = 1
	stageScroll.BorderSizePixel = 0
	stageScroll.ScrollBarThickness = 6
	stageScroll.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar
	stageScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	stageScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	stageScroll.CanvasSize = UDim2.new()
	stageScroll.Parent = left
	local listPad = Instance.new("UIPadding")
	listPad.PaddingTop = UDim.new(0, 4)
	listPad.PaddingBottom = UDim.new(0, 12)
	listPad.PaddingLeft = UDim.new(0, 0)
	listPad.PaddingRight = UDim.new(0, 0)
	listPad.Parent = stageScroll
	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, 6)
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = stageScroll

	local info = Instance.new("Frame")
	info.Name = "Info"
	info.AnchorPoint = Vector2.new(0, 1)
	info.Position = UDim2.new(0, 0, 1, 0)
	info.Size = UDim2.new(1, 0, 0, 116)
	info.BackgroundColor3 = COLOR_INFO
	info.BorderSizePixel = 0
	info.Parent = left
	corner(info, 10)
	local infoIcon = Instance.new("ImageLabel")
	infoIcon.BackgroundTransparency = 1
	infoIcon.Position = UDim2.fromOffset(8, 8)
	infoIcon.Size = UDim2.fromOffset(16, 16)
	infoIcon.Parent = info
	ItemIconUtil.apply(infoIcon, UIIconIds.Info)
	local infoFree = text(info, "FreeChallenge", 14, COLOR_TEXT, Enum.TextXAlignment.Left)
	infoFree.Position = UDim2.fromOffset(30, 4)
	infoFree.Size = UDim2.new(1, -38, 0, 20)
	local infoGrant = text(info, "GrantNotice", 13, COLOR_MINT, Enum.TextXAlignment.Left)
	infoGrant.Position = UDim2.fromOffset(8, 22)
	infoGrant.Size = UDim2.new(1, -16, 0, 48)
	infoGrant.TextYAlignment = Enum.TextYAlignment.Top
	local infoDuplicate = text(info, "Duplicate", 12, COLOR_HEADER, Enum.TextXAlignment.Left)
	infoDuplicate.Position = UDim2.fromOffset(8, 72)
	infoDuplicate.Size = UDim2.new(1, -16, 0, 16)
	local resetLabel = text(info, "WeeklyReset", 12, COLOR_HEADER, Enum.TextXAlignment.Left)
	resetLabel.Position = UDim2.fromOffset(8, 90)
	resetLabel.Size = UDim2.new(0.48, 0, 0, 20)
	local timerDigits = text(info, "TimerDigits", 14, COLOR_TEXT, Enum.TextXAlignment.Right)
	timerDigits.FontFace = TIMER_FONT
	timerDigits.Position = UDim2.new(0.48, 0, 0, 90)
	timerDigits.Size = UDim2.fromOffset(88, 20)
	timerDigits.TextWrapped = false
	local timerUnit = text(info, "TimerUnit", 12, COLOR_HEADER, Enum.TextXAlignment.Left)
	timerUnit.Position = UDim2.new(0.48, 92, 0, 90)
	timerUnit.Size = UDim2.new(0.52, -100, 0, 20)
	timerUnit.TextWrapped = false

	local right = Instance.new("Frame")
	right.Name = "DetailColumn"
	right.BackgroundTransparency = 1
	right.AnchorPoint = Vector2.zero
	right.Position = UDim2.fromOffset(LEFT_WIDTH + COLUMN_GAP, 0)
	right.Size = UDim2.fromOffset(RIGHT_WIDTH, 300)
	right.Parent = body
	local enemyPanel = StageEnemyPanel.ensure(right, 1)
	enemyPanel.Size = UDim2.fromOffset(RIGHT_WIDTH, 180)

	local clearPanel = Instance.new("Frame")
	clearPanel.Name = "OrbClearReward"
	clearPanel.BackgroundColor3 = COLOR_INFO
	clearPanel.BorderSizePixel = 0
	clearPanel.AnchorPoint = Vector2.new(0, 1)
	clearPanel.Position = UDim2.new(0, 0, 1, -118)
	clearPanel.Size = UDim2.new(1, 0, 0, 58)
	clearPanel.Parent = right
	corner(clearPanel, 10)
	local clearTitle = text(clearPanel, "Title", 15, COLOR_TEXT, Enum.TextXAlignment.Left)
	clearTitle.Position = UDim2.fromOffset(8, 4)
	clearTitle.Size = UDim2.new(1, -16, 0, 20)
	local clearNote = text(clearPanel, "ClearNote", 13, COLOR_HEADER, Enum.TextXAlignment.Left)
	clearNote.Position = UDim2.fromOffset(8, 26)
	clearNote.Size = UDim2.new(1, -16, 0, 18)
	clearNote.TextYAlignment = Enum.TextYAlignment.Top
	local clearShortage = text(clearPanel, "ClearShortage", 13, COLOR_CORAL, Enum.TextXAlignment.Left)
	clearShortage.Position = UDim2.fromOffset(8, 72)
	clearShortage.Size = UDim2.new(1, -16, 0, 18)
	clearShortage.TextYAlignment = Enum.TextYAlignment.Top
	clearShortage.Visible = false
	local clearGoldIcon = Instance.new("ImageLabel")
	clearGoldIcon.Name = "GoldIcon"
	clearGoldIcon.BackgroundTransparency = 1
	clearGoldIcon.Position = UDim2.fromOffset(8, 26)
	clearGoldIcon.Size = UDim2.fromOffset(22, 22)
	clearGoldIcon.Parent = clearPanel
	ItemIconUtil.apply(clearGoldIcon, Constants.ItemId.Gold)
	local clearGold = text(clearPanel, "Gold", 16, COLOR_GOLD, Enum.TextXAlignment.Left)
	clearGold.Position = UDim2.fromOffset(34, 24)
	clearGold.Size = UDim2.fromOffset(70, 24)
	local passIcon = Instance.new("ImageLabel")
	passIcon.Name = "PassIcon"
	passIcon.BackgroundTransparency = 1
	passIcon.Position = UDim2.fromOffset(112, 26)
	passIcon.Size = UDim2.fromOffset(22, 22)
	passIcon.Parent = clearPanel
	ItemIconUtil.apply(passIcon, ITEM_ID_PASS_XP)
	local passLabel = text(clearPanel, "PassLabel", 12, COLOR_HEADER, Enum.TextXAlignment.Left)
	passLabel.Position = UDim2.fromOffset(136, 4)
	passLabel.Size = UDim2.new(1, -144, 0, 16)
	local passAmount = text(clearPanel, "PassAmount", 16, COLOR_TEXT, Enum.TextXAlignment.Left)
	passAmount.Position = UDim2.fromOffset(136, 24)
	passAmount.Size = UDim2.fromOffset(70, 24)

	local dailyTitle = text(right, "DailyTitle", 14, COLOR_TEXT, Enum.TextXAlignment.Left)
	dailyTitle.AnchorPoint = Vector2.new(0, 1)
	dailyTitle.Position = UDim2.new(0, 0, 1, -108)
	dailyTitle.Size = UDim2.new(1, 0, 0, 18)
	local dailyRow = Instance.new("Frame")
	dailyRow.Name = "DailyRewards"
	dailyRow.BackgroundTransparency = 1
	dailyRow.AnchorPoint = Vector2.new(0, 1)
	dailyRow.Position = UDim2.new(0, 0, 1, -48)
	dailyRow.Size = UDim2.new(1, 0, 0, 56)
	dailyRow.Parent = right
	local dailyLayout = Instance.new("UIGridLayout")
	dailyLayout.CellPadding = UDim2.fromOffset(6, 0)
	dailyLayout.CellSize = UDim2.new(0.25, -5, 1, 0)
	dailyLayout.FillDirectionMaxCells = 4
	dailyLayout.SortOrder = Enum.SortOrder.LayoutOrder
	dailyLayout.Parent = dailyRow

	local actionColumn = Instance.new("Frame")
	actionColumn.Name = "ActionColumn"
	actionColumn.AnchorPoint = Vector2.new(0, 1)
	actionColumn.Position = UDim2.new(0, 0, 1, 0)
	actionColumn.Size = UDim2.new(1, 0, 0, 64)
	actionColumn.BackgroundTransparency = 1
	actionColumn.Parent = right

	local deckNotice = Instance.new("TextLabel")
	deckNotice.Name = "DeckNotice"
	deckNotice.BackgroundTransparency = 1
	deckNotice.Size = UDim2.new(1, 0, 0, 16)
	deckNotice.Position = UDim2.fromOffset(0, 0)
	deckNotice.FontFace = FONT
	deckNotice.TextSize = 12
	deckNotice.TextXAlignment = Enum.TextXAlignment.Left
	deckNotice.TextYAlignment = Enum.TextYAlignment.Center
	deckNotice.TextColor3 = COLOR_HEADER
	deckNotice.TextTruncate = Enum.TextTruncate.AtEnd
	deckNotice.AutoLocalize = false
	deckNotice.Parent = actionColumn

	local actionRow = Instance.new("Frame")
	actionRow.Name = "ActionRow"
	actionRow.BackgroundTransparency = 1
	actionRow.Position = UDim2.fromOffset(0, 18)
	actionRow.Size = UDim2.new(1, 0, 0, 44)
	actionRow.Parent = actionColumn

	local deckButton = Instance.new("TextButton")
	deckButton.Name = "DeckButton"
	deckButton.Size = UDim2.new(0.4, -4, 1, 0)
	deckButton.BackgroundColor3 = Color3.fromRGB(88, 64, 150)
	deckButton.BorderSizePixel = 0
	deckButton.AutoButtonColor = false
	deckButton.Text = ""
	deckButton.AutoLocalize = false
	deckButton.Parent = actionRow
	corner(deckButton, 10)

	local deckIcon = Instance.new("ImageLabel")
	deckIcon.Name = "Icon"
	deckIcon.BackgroundTransparency = 1
	deckIcon.AnchorPoint = Vector2.new(0, 0.5)
	deckIcon.Position = UDim2.new(0, 8, 0.5, 0)
	deckIcon.Size = UDim2.fromOffset(22, 22)
	deckIcon.ScaleType = Enum.ScaleType.Fit
	deckIcon.Parent = deckButton

	local deckTitle = Instance.new("TextLabel")
	deckTitle.Name = "Title"
	deckTitle.BackgroundTransparency = 1
	deckTitle.Position = UDim2.new(0, 34, 0, 4)
	deckTitle.Size = UDim2.new(1, -58, 0, 18)
	deckTitle.FontFace = FONT_BLACK
	deckTitle.TextSize = 14
	deckTitle.TextXAlignment = Enum.TextXAlignment.Left
	deckTitle.TextColor3 = COLOR_TEXT
	deckTitle.TextTruncate = Enum.TextTruncate.AtEnd
	deckTitle.AutoLocalize = false
	deckTitle.Parent = deckButton
	local deckTitleStroke = Instance.new("UIStroke")
	deckTitleStroke.Name = "TextStroke"
	deckTitleStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	deckTitleStroke.Thickness = 1
	deckTitleStroke.Parent = deckTitle

	local deckCount = Instance.new("TextLabel")
	deckCount.Name = "Count"
	deckCount.BackgroundTransparency = 1
	deckCount.Position = UDim2.new(0, 34, 0, 22)
	deckCount.Size = UDim2.new(1, -58, 0, 16)
	deckCount.FontFace = FONT
	deckCount.TextSize = 12
	deckCount.TextXAlignment = Enum.TextXAlignment.Left
	deckCount.TextColor3 = COLOR_HEADER
	deckCount.Text = "0/8"
	deckCount.AutoLocalize = false
	deckCount.Parent = deckButton

	local deckCheck = Instance.new("ImageLabel")
	deckCheck.Name = "Check"
	deckCheck.BackgroundTransparency = 1
	deckCheck.AnchorPoint = Vector2.new(1, 0.5)
	deckCheck.Position = UDim2.new(1, -8, 0.5, 0)
	deckCheck.Size = UDim2.fromOffset(16, 16)
	deckCheck.ScaleType = Enum.ScaleType.Fit
	deckCheck.Visible = false
	deckCheck.Parent = deckButton
	ItemIconUtil.apply(deckCheck, UIIconIds.Check)

	local playButton = Instance.new("TextButton")
	playButton.Name = "ChallengeButton"
	playButton.Position = UDim2.new(0.4, 4, 0, 0)
	playButton.Size = UDim2.new(0.6, -4, 1, 0)
	playButton.BackgroundColor3 = COLOR_MINT
	playButton.BorderSizePixel = 0
	playButton.AutoButtonColor = false
	playButton.FontFace = FONT_BLACK
	playButton.TextSize = 18
	playButton.TextColor3 = Color3.fromRGB(33, 26, 48)
	playButton.AutoLocalize = false
	playButton.Parent = actionRow
	corner(playButton, 10)
	local playStroke = Instance.new("UIStroke")
	playStroke.Name = "TextStroke"
	playStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	playStroke.Thickness = 1
	playStroke.Parent = playButton

	return {
		ScreenGui = screenGui,
		SafeHost = safeHost,
		Panel = panel,
		PanelScale = panelScale,
		ElementIcon = elementIcon,
		Title = title,
		CloseButton = closeButton,
		Matchup = matchup,
		SectionTitle = sectionTitle,
		StageCount = stageCount,
		HeaderStage = headerStage,
		HeaderGold = headerGold,
		HeaderReward = headerReward,
		StageScroll = stageScroll,
		InfoFree = infoFree,
		InfoGrant = infoGrant,
		InfoDuplicate = infoDuplicate,
		ResetLabel = resetLabel,
		TimerDigits = timerDigits,
		TimerUnit = timerUnit,
		EnemyPanel = enemyPanel,
		ClearTitle = clearTitle,
		ClearNote = clearNote,
		ClearShortage = clearShortage,
		ClearGold = clearGold,
		PassLabel = passLabel,
		PassAmount = passAmount,
		DailyTitle = dailyTitle,
		DailyRow = dailyRow,
		ActionColumn = actionColumn,
		DeckNotice = deckNotice,
		DeckButton = deckButton,
		DeckIcon = deckIcon,
		DeckCount = deckCount,
		DeckCheck = deckCheck,
		PlayButton = playButton,
		DailyCells = {},
	}
end

local function ensureGui(): BuiltGui?
	if built ~= nil and built.ScreenGui.Parent ~= nil then
		return built
	end
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end
	local playerGui = player:FindFirstChild("PlayerGui")
	if playerGui == nil then
		return nil
	end
	local screenGui = playerGui:FindFirstChild(SCREEN_GUI_NAME)
	if screenGui == nil or not screenGui:IsA("ScreenGui") then
		return nil
	end
	local existing = screenGui:FindFirstChild("SafeHost")
	if existing ~= nil then
		existing:Destroy()
	end
	built = build(screenGui)
	ensureDailyCells(built)
	return built
end

local function teleport()
	local player = Players.LocalPlayer
	local areaId = currentAreaId
	if player == nil or areaId == nil or isTeleporting then
		return
	end
	if require(Controllers:WaitForChild("RaidPartyUIController")).guardSoloEntry(teleport) then
		return
	end
	local deckData = PlayerDataController.get()
	if deckData == nil or areaId == nil or not DeckRules.canEnterElement(deckData, areaId) or UnitDeckScreenController.isSaving() then
		SoundManager.playSfx("UIError")
		return
	end
	if not AreaProgress.canEnter(deckData, areaId, selectedStage) then
		SoundManager.playSfx("UIError")
		return
	end

	local LoadingSessionController = require(Controllers:WaitForChild("LoadingSessionController"))
	local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
	local function restore()
		isTeleporting = false
		local LobbyArrowController = require(Controllers:WaitForChild("LobbyArrowController"))
		LobbyArrowController.setTraveling(false)
		if built ~= nil then
			local playerNow = Players.LocalPlayer
			if playerNow ~= nil then
				applyDeckAction(built, playerNow, PlayerDataController.get())
			end
		end
	end
	if not LoadingSessionController.beginTravel(restore, "Game") then
		return
	end
	isTeleporting = true
	if built ~= nil then
		applyDeckAction(built, player, deckData)
	end
	local requestRemote = teleportRequestRemote
	if requestRemote == nil then
		LoadingSessionController.failTravel(LoadingPolicy.formatError("LD-TELEPORT", "인게임 Place 이동 연결을 찾지 못했습니다."))
		return
	end
	task.spawn(function()
		local SettingsController = require(Controllers:WaitForChild("SettingsController"))
		if not SettingsController.flushForTeleport() then
			SoundManager.playSfx("UIError")
			LoadingSessionController.failTravel(LoadingPolicy.formatError("LD-SETTINGS", "설정 동기화에 실패했습니다."))
			return
		end
		local LobbyArrowController = require(Controllers:WaitForChild("LobbyArrowController"))
		LobbyArrowController.setTraveling(true)
		LoadingSessionController.markTraveling()
		requestRemote:FireServer(areaId, selectedStage)
	end)
end

function ElementDungeonEntryUIController.open(areaId: number)
	if typeof(areaId) ~= "number" or areaId <= 0 then
		return
	end
	local area = AreaData.getArea(areaId)
	if area == nil or area.AreaType ~= Enums.AreaType.Element then
		warn(`[ElementDungeonEntryUIController] AreaDataSheet.Id({areaId}) 는 속성 던전이 아닙니다.`)
		return
	end
	local gui = ensureGui()
	if gui == nil then
		warn("[ElementDungeonEntryUIController] ElementDungeonEntryGui 를 찾지 못했습니다.")
		return
	end
	disconnectAll()
	currentAreaId = math.floor(areaId)
	selectedStage = defaultStageId(currentAreaId, PlayerDataController.get())
	zeroRefreshArmed = false
	isTeleporting = false
	gui.StageScroll.CanvasPosition = Vector2.zero
	refreshOpen()
	scrollSelectedIntoView(gui)
	GuiController.show("ElementDungeon")
	dataConnection = PlayerDataController.onChanged(function()
		if built ~= nil and currentAreaId ~= nil then
			local player = Players.LocalPlayer
			if player ~= nil and built.ScreenGui.Enabled then
				local playerData = PlayerDataController.get()
				for _, row in rows do
					row.ClaimedOverlay.Visible = claimedNow(playerData, currentAreaId, row.StageId)
				end
				built.InfoGrant.Text = grantText(player, currentAreaId, selectedStage, playerData)
				applyClearReward(built, player, currentAreaId, selectedStage, playerData)
				refreshDaily(built, playerData)
				applyTimer(built, player)
				applyDeckAction(built, player, playerData)
				layout(built)
			end
		end
	end)
	saveConnection = UnitDeckScreenController.onSaveStateChanged(function()
		local player = Players.LocalPlayer
		if built ~= nil and player ~= nil and currentAreaId ~= nil then
			applyDeckAction(built, player, PlayerDataController.get())
		end
	end)
	startTimer()
	track(gui.CloseButton.Activated:Connect(function()
		ElementDungeonEntryUIController.close()
	end))
	track(gui.DeckButton.Activated:Connect(function()
		local area = currentAreaId
		if area == nil then
			return
		end
		UnitDeckScreenController.openElement(area)
	end))
	track(gui.PlayButton.Activated:Connect(teleport))
	track(gui.SafeHost:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if built ~= nil then
			layout(built)
		end
	end))
	task.defer(function()
		if built == gui then
			layout(gui)
			scrollSelectedIntoView(gui)
		end
	end)
end

function ElementDungeonEntryUIController.refreshAfterDeckEdit()
	local gui = built
	local player = Players.LocalPlayer
	if gui == nil or player == nil or currentAreaId == nil then
		return
	end
	applyDeckAction(gui, player, PlayerDataController.get())
	applyTimer(gui, player)
	layout(gui)
	startTimer()
end

function ElementDungeonEntryUIController.close()
	if isTeleporting then
		return
	end
	disconnectAll()
	currentAreaId = nil
	if GuiController.getCurrent() == "ElementDungeon" then
		GuiController.showMainDeck()
	elseif built ~= nil then
		built.ScreenGui.Enabled = false
	end
end

function ElementDungeonEntryUIController.init()
	if isInitialized then
		return
	end
	isInitialized = true
	task.spawn(function()
		local remotesFolder = ReplicatedStorage:WaitForChild(TELEPORT_REMOTE_FOLDER_NAME, 30)
		local requestRemote = if remotesFolder ~= nil
			then remotesFolder:WaitForChild(TELEPORT_REQUEST_REMOTE_NAME, 30)
			else nil
		if requestRemote ~= nil and requestRemote:IsA("RemoteEvent") then
			teleportRequestRemote = requestRemote
		end
		local player = Players.LocalPlayer
		if player == nil then
			return
		end
		local playerGui = player:WaitForChild("PlayerGui")
		playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
		ensureGui()
		Localization.onChanged(function()
			if built ~= nil and built.ScreenGui.Enabled then
				refreshOpen()
			end
		end)
	end)
end

return ElementDungeonEntryUIController
