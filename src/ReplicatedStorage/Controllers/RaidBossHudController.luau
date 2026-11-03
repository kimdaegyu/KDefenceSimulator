--!strict
--[[
	RaidBossHudController (Client)
	역할: 레이드 보스 체력 게이지와 참가자 누적 데미지를 표시합니다.
	보스가 있는 레이드 전투에서만 보이고, 종료되면 연결을 끊습니다.
]]

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Enums = require(Shared:WaitForChild("Enums"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local ItemIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("ItemIconUtil"))
local RaidDamageBoard = require(Shared:WaitForChild("Util"):WaitForChild("RaidDamageBoard"))
local SafeHudPlacement = require(Shared:WaitForChild("Util"):WaitForChild("SafeHudPlacement"))
local UnitTemplateUtil = require(Shared:WaitForChild("Util"):WaitForChild("UnitTemplateUtil"))
local UnitData = require(Shared:WaitForChild("Data"):WaitForChild("UnitData"))

local BOSS_TAG = "RaidBoss"
local BOARD_ATTRIBUTE = "RaidDamageBoard"
local ROW_LIMIT = 4

local COLOR = ColorConstants.Hud

type RowWidgets = {
	Root: Frame,
	Rank: TextLabel,
	Name: TextLabel,
	Damage: TextLabel,
	Fill: Frame,
}

local RaidBossHudController = {}

local started = false
local gui: ScreenGui? = nil
local bossRoot: Frame? = nil
local bossNameLabel: TextLabel? = nil
local bossIcon: ImageLabel? = nil
local bossFill: Frame? = nil
local bossValue: TextLabel? = nil
local boardRoot: Frame? = nil
local boardTitle: TextLabel? = nil
local rowWidgets: { RowWidgets } = {}
local connections: { RBXScriptConnection } = {}
local bossConnections: { RBXScriptConnection } = {}
local boundBoss: Model? = nil
local titleToken = 0
local nameToken = 0
local boardRowCount = 0

local function disconnectAll(list: { RBXScriptConnection })
	for _, connection in list do
		connection:Disconnect()
	end
	table.clear(list)
end

local function matchState(): Folder?
	local state = ReplicatedStorage:FindFirstChild("MatchState")
	if state ~= nil and state:IsA("Folder") then
		return state
	end
	return nil
end

local function combatOpen(): boolean
	local state = matchState()
	if state == nil then
		return false
	end
	local phase = state:GetAttribute("MatchPhase")
	return phase == Enums.MatchPhase.Preparation or phase == Enums.MatchPhase.Playing
end

local function livingBoss(): Model?
	for _, instance in CollectionService:GetTagged(BOSS_TAG) do
		if instance:IsA("Model") and instance:IsDescendantOf(Workspace) and instance:GetAttribute("IsRaidBoss") == true then
			local health = instance:GetAttribute("Health")
			if instance:GetAttribute("UnitState") ~= Enums.UnitState.Dead and (typeof(health) ~= "number" or health > 0) then
				return instance
			end
		end
	end
	return nil
end

local function readBoard(): { RaidDamageBoard.Entry }
	local state = matchState()
	if state == nil then
		return {}
	end
	local encoded = state:GetAttribute(BOARD_ATTRIBUTE)
	if typeof(encoded) ~= "string" or encoded == "" then
		return {}
	end
	local ok, decoded = pcall(HttpService.JSONDecode, HttpService, encoded)
	if not ok or typeof(decoded) ~= "table" then
		return {}
	end
	local entries: { RaidDamageBoard.Entry } = {}
	for _, raw in decoded do
		if typeof(raw) == "table" then
			local slot = raw.Slot
			local userId = raw.UserId
			local name = raw.Name
			local damage = raw.Damage
			if typeof(slot) == "number" and typeof(userId) == "number" and typeof(name) == "string" and typeof(damage) == "number" then
				table.insert(entries, {
					Slot = slot,
					UserId = userId,
					Name = name,
					Damage = math.max(0, damage),
				})
			end
		end
	end
	return entries
end

local function layout()
	local currentGui = gui
	local boss = bossRoot
	local board = boardRoot
	if currentGui == nil or boss == nil or board == nil then
		return
	end
	local camera = Workspace.CurrentCamera
	local viewport = if camera ~= nil then camera.ViewportSize else Vector2.new(1280, 720)
	local viewX = math.max(viewport.X, 1)
	local viewY = math.max(viewport.Y, 1)
	local edge = SafeHudPlacement.Edge
	local stageHeight = math.clamp(viewY * 0.046, 30, 48)
	local gear = SafeHudPlacement.SettingsDesignSize * SafeHudPlacement.settingsScale(viewX, viewY)
	local panelWidth = math.clamp(math.floor(viewX * 0.22), 168, 280)
	local gaugeWidth = math.floor(viewX * 0.4)
	local sideRoom = (viewX - gaugeWidth) * 0.5
	if sideRoom < panelWidth + edge + 10 then
		gaugeWidth = math.floor(viewX - (panelWidth + edge + 10) * 2)
	end
	gaugeWidth = math.clamp(gaugeWidth, 180, math.floor(viewX * 0.46))
	sideRoom = (viewX - gaugeWidth) * 0.5
	if sideRoom < panelWidth + edge + 6 then
		panelWidth = math.max(148, math.floor(sideRoom - edge - 6))
	end

	boss.Position = UDim2.new(0.5, 0, 0, edge + stageHeight + 8)
	boss.Size = UDim2.fromOffset(gaugeWidth, 58)
	board.Position = UDim2.new(1, -edge, 0, edge + gear + 8)
	local shownRows = math.clamp(boardRowCount, 0, ROW_LIMIT)
	board.Size = UDim2.fromOffset(panelWidth, if shownRows == 0 then 0 else 36 + shownRows * 28)
	local compact = gaugeWidth < 300
	if bossValue ~= nil then
		bossValue.TextSize = if compact then 13 else 16
	end
	if bossNameLabel ~= nil then
		bossNameLabel.TextSize = if compact then 15 else 18
	end
end

local function refreshBoss()
	local boss = boundBoss
	local fill = bossFill
	local value = bossValue
	local root = bossRoot
	if fill == nil or value == nil or root == nil then
		return
	end
	local visible = combatOpen() and boss ~= nil
	root.Visible = visible
	if boss == nil then
		return
	end
	local health = boss:GetAttribute("Health")
	local maxHealth = boss:GetAttribute("MaxHealth")
	local current = if typeof(health) == "number" then math.max(0, health) else 0
	local maximum = if typeof(maxHealth) == "number" then math.max(0, maxHealth) else 0
	local ratio = if maximum > 0 then math.clamp(current / maximum, 0, 1) else 0
	fill.Size = UDim2.fromScale(ratio, 1)
	value.Text = `{RaidDamageBoard.format(current)} / {RaidDamageBoard.format(maximum)}`
end

local function refreshBossIdentity()
	local boss = boundBoss
	local icon = bossIcon
	local nameLabel = bossNameLabel
	if boss == nil or icon == nil or nameLabel == nil then
		return
	end
	local unitType = boss:GetAttribute("UnitType")
	local stats = if typeof(unitType) == "number" then UnitData.getUnit(unitType) else nil
	local element = if stats ~= nil then stats.ElementType else nil
	local itemId = if element ~= nil and element ~= Enums.ElementTypes.None then UnitTemplateUtil.getElementItemId(element) else nil
	if itemId ~= nil and ItemIconUtil.apply(icon, itemId) then
		icon.Visible = true
		icon.ImageTransparency = 0
	else
		ItemIconUtil.clear(icon)
		icon.Visible = false
		icon.ImageTransparency = 1
	end
	nameToken += 1
	local token = nameToken
	local player = Players.LocalPlayer
	task.spawn(function()
		local name = if typeof(unitType) == "number" then UnitData.getLocalizedName(unitType, player) else nil
		if token ~= nameToken or nameLabel.Parent == nil then
			return
		end
		nameLabel.Text = if typeof(name) == "string" then name else ""
	end)
end

local function bindBoss(model: Model?)
	if boundBoss == model then
		refreshBoss()
		return
	end
	disconnectAll(bossConnections)
	boundBoss = model
	refreshBossIdentity()
	refreshBoss()
	if model == nil then
		return
	end
	local function onHealth()
		if boundBoss == model then
			refreshBoss()
		end
	end
	table.insert(bossConnections, model:GetAttributeChangedSignal("Health"):Connect(onHealth))
	table.insert(bossConnections, model:GetAttributeChangedSignal("MaxHealth"):Connect(onHealth))
	table.insert(bossConnections, model:GetAttributeChangedSignal("UnitType"):Connect(function()
		if boundBoss == model then
			refreshBossIdentity()
		end
	end))
	table.insert(bossConnections, model.AncestryChanged:Connect(function()
		if boundBoss == model and not model:IsDescendantOf(Workspace) then
			bindBoss(livingBoss())
		end
	end))
end

local function refreshBoard()
	local root = boardRoot
	if root == nil then
		return
	end
	local entries = readBoard()
	local visible = combatOpen() and #entries > 0
	root.Visible = visible
	local ranked = RaidDamageBoard.rank(entries)
	local leader = if ranked[1] ~= nil then ranked[1].Damage else 0
	local shownCount = 0
	for index, widgets in rowWidgets do
		local entry = ranked[index]
		local shown = visible and entry ~= nil and index <= ROW_LIMIT
		widgets.Root.Visible = shown
		if shown then
			shownCount += 1
		end
		if entry ~= nil and shown then
			widgets.Rank.Text = tostring(index)
			widgets.Name.Text = entry.Name
			widgets.Damage.Text = RaidDamageBoard.format(entry.Damage)
			local ratio = if leader > 0 then math.clamp(entry.Damage / leader, 0, 1) else 0
			widgets.Fill.Size = UDim2.fromScale(ratio, 1)
		end
	end
	boardRowCount = shownCount
	if visible then
		root.Size = UDim2.fromOffset(root.Size.X.Offset, 36 + shownCount * 28)
	end
end

local function refresh()
	bindBoss(if combatOpen() then livingBoss() else nil)
	refreshBoard()
	layout()
end

local function makeLabel(name: string, parent: Instance, textSize: number): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Font = Enum.Font.GothamBold
	label.TextColor3 = COLOR.Text
	label.TextSize = textSize
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.Text = ""
	label.Parent = parent
	return label
end

local function build(playerGui: PlayerGui)
	local screen = Instance.new("ScreenGui")
	screen.Name = "RaidBossHud"
	screen.ResetOnSpawn = false
	screen.ClipToDeviceSafeArea = true
	screen.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	screen.DisplayOrder = 22
	screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screen.Parent = playerGui
	gui = screen

	local boss = Instance.new("Frame")
	boss.Name = "BossHud"
	boss.AnchorPoint = Vector2.new(0.5, 0)
	boss.BackgroundTransparency = 1
	boss.Visible = false
	boss.Parent = screen
	bossRoot = boss

	local nameRow = Instance.new("Frame")
	nameRow.Name = "NameRow"
	nameRow.BackgroundTransparency = 1
	nameRow.Size = UDim2.new(1, 0, 0, 24)
	nameRow.Parent = boss

	local icon = Instance.new("ImageLabel")
	icon.Name = "ElementIcon"
	icon.BackgroundTransparency = 1
	icon.Size = UDim2.fromOffset(22, 22)
	icon.Position = UDim2.fromOffset(0, 1)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.Visible = false
	icon.Parent = nameRow
	bossIcon = icon

	local nameLabel = makeLabel("BossName", nameRow, 18)
	nameLabel.Position = UDim2.fromOffset(28, 0)
	nameLabel.Size = UDim2.new(1, -28, 1, 0)
	bossNameLabel = nameLabel

	local track = Instance.new("Frame")
	track.Name = "HealthTrack"
	track.BackgroundColor3 = COLOR.Card
	track.BackgroundTransparency = 0.05
	track.BorderSizePixel = 0
	track.Position = UDim2.fromOffset(0, 28)
	track.Size = UDim2.new(1, 0, 0, 26)
	track.ClipsDescendants = true
	track.Parent = boss
	local trackCorner = Instance.new("UICorner")
	trackCorner.CornerRadius = UDim.new(0, 8)
	trackCorner.Parent = track
	local trackStroke = Instance.new("UIStroke")
	trackStroke.Color = COLOR.TrayStroke
	trackStroke.Thickness = 1.5
	trackStroke.Parent = track

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = COLOR.KickoffReady
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(1, 1)
	fill.Parent = track
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 8)
	fillCorner.Parent = fill
	bossFill = fill

	local value = makeLabel("HealthValue", track, 16)
	value.Size = UDim2.fromScale(1, 1)
	value.TextXAlignment = Enum.TextXAlignment.Center
	value.TextStrokeColor3 = COLOR.EnergyEmpty
	value.TextStrokeTransparency = 0.35
	value.TextTruncate = Enum.TextTruncate.None
	value.ZIndex = 2
	bossValue = value

	local board = Instance.new("Frame")
	board.Name = "DamageBoard"
	board.AnchorPoint = Vector2.new(1, 0)
	board.BackgroundColor3 = COLOR.TopChip
	board.BackgroundTransparency = 0.12
	board.BorderSizePixel = 0
	board.Visible = false
	board.Parent = screen
	boardRoot = board
	local boardCorner = Instance.new("UICorner")
	boardCorner.CornerRadius = UDim.new(0, 12)
	boardCorner.Parent = board
	local boardStroke = Instance.new("UIStroke")
	boardStroke.Color = COLOR.TrayStroke
	boardStroke.Thickness = 1.25
	boardStroke.Parent = board
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 8)
	padding.PaddingBottom = UDim.new(0, 8)
	padding.PaddingLeft = UDim.new(0, 10)
	padding.PaddingRight = UDim.new(0, 10)
	padding.Parent = board

	local title = makeLabel("Title", board, 15)
	title.Position = UDim2.fromOffset(10, 8)
	title.Size = UDim2.new(1, -20, 0, 20)
	boardTitle = title

	for index = 1, ROW_LIMIT do
		local row = Instance.new("Frame")
		row.Name = `Row{index}`
		row.BackgroundTransparency = 1
		row.Position = UDim2.fromOffset(10, 30 + (index - 1) * 28)
		row.Size = UDim2.new(1, -20, 0, 26)
		row.Visible = false
		row.Parent = board

		local rank = makeLabel("Rank", row, 14)
		rank.Size = UDim2.fromOffset(18, 16)
		rank.TextXAlignment = Enum.TextXAlignment.Left
		local unitName = makeLabel("Name", row, 14)
		unitName.Position = UDim2.fromOffset(20, 0)
		unitName.Size = UDim2.new(1, -116, 0, 16)
		unitName.Font = Enum.Font.Gotham
		local damage = makeLabel("Damage", row, 14)
		damage.AnchorPoint = Vector2.new(1, 0)
		damage.Position = UDim2.new(1, 0, 0, 0)
		damage.Size = UDim2.fromOffset(88, 16)
		damage.TextTruncate = Enum.TextTruncate.None
		damage.TextXAlignment = Enum.TextXAlignment.Right
		local bar = Instance.new("Frame")
		bar.Name = "Track"
		bar.BackgroundColor3 = COLOR.EnergyEmpty
		bar.BackgroundTransparency = 0.15
		bar.BorderSizePixel = 0
		bar.Position = UDim2.fromOffset(0, 18)
		bar.Size = UDim2.new(1, 0, 0, 4)
		bar.ClipsDescendants = true
		bar.Parent = row
		local barCorner = Instance.new("UICorner")
		barCorner.CornerRadius = UDim.new(1, 0)
		barCorner.Parent = bar
		local barFill = Instance.new("Frame")
		barFill.Name = "Fill"
		barFill.BackgroundColor3 = COLOR.KickoffReady
		barFill.BorderSizePixel = 0
		barFill.Size = UDim2.fromScale(0, 1)
		barFill.Parent = bar
		table.insert(rowWidgets, {
			Root = row,
			Rank = rank,
			Name = unitName,
			Damage = damage,
			Fill = barFill,
		})
	end
end

local function watchMatchState(state: Folder)
	table.insert(connections, state:GetAttributeChangedSignal("MatchPhase"):Connect(refresh))
	table.insert(connections, state:GetAttributeChangedSignal(BOARD_ATTRIBUTE):Connect(refreshBoard))
end

function RaidBossHudController.init()
	if started then
		return
	end
	started = true
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")
	if not playerGui:IsA("PlayerGui") then
		return
	end
	build(playerGui)
	titleToken += 1
	local token = titleToken
	task.spawn(function()
		local title = Localization.getTextAsync(LocalizationKeys.UI.Raid.DamageBoard, player)
		if token ~= titleToken or boardTitle == nil then
			return
		end
		boardTitle.Text = title
	end)
	table.insert(connections, CollectionService:GetInstanceAddedSignal(BOSS_TAG):Connect(function()
		refresh()
	end))
	table.insert(connections, CollectionService:GetInstanceRemovedSignal(BOSS_TAG):Connect(function()
		refresh()
	end))
	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		table.insert(connections, camera:GetPropertyChangedSignal("ViewportSize"):Connect(layout))
	end
	table.insert(connections, Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		layout()
	end))
	local state = matchState()
	if state ~= nil then
		watchMatchState(state)
	else
		table.insert(connections, ReplicatedStorage.ChildAdded:Connect(function(child)
			if child.Name == "MatchState" and child:IsA("Folder") then
				watchMatchState(child)
				refresh()
			end
		end))
	end
	refresh()
end

return RaidBossHudController
