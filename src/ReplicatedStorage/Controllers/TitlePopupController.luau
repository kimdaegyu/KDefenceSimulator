--!strict
--[[
	TitlePopupController (Client)
	역할: 로비 Title 버튼으로 여는 타이틀 팝업입니다.
	      행을 직접 고른 보유 타이틀만 확인하고, 착용은 그 버튼으로만 바꿉니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local AchievementData = require(Data:WaitForChild("AchievementData"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local TitleProgress = require(Shared:WaitForChild("TitleProgress"))
local TitleRules = require(Shared:WaitForChild("TitleRules"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local TextLabelUtil = require(Util:WaitForChild("TextLabelUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))

type PlayerData = PlayerDataSchema.PlayerData
type FilterMode = "All" | "Owned"

local Keys = LocalizationKeys.UI.Title
local COLOR_MINT = Color3.fromRGB(98, 234, 212)
local COLOR_INK = Color3.fromRGB(33, 22, 52)
local COLOR_PANEL = Color3.fromRGB(48, 32, 82)
local COLOR_EDGE = Color3.fromRGB(176, 112, 236)
local COLOR_BODY = Color3.fromRGB(22, 14, 40)
local COLOR_ROW = Color3.fromRGB(38, 26, 62)
local COLOR_TEXT = Color3.fromRGB(245, 247, 251)
local COLOR_MUTED = Color3.fromRGB(186, 176, 210)
local COLOR_BADGE = Color3.fromRGB(126, 84, 176)
local COLOR_CLOSE = Color3.fromRGB(196, 72, 104)
local CLOSE_ACTION = "TitlePopupClose"
local REMOTE_FOLDER_NAME = "TitleRemotes"
local ACTION_REMOTE_NAME = "TitleAction"
-- 기존 920×580 에서 세로는 유지하고, 세이프 에어리어 안에서 가로만 20% 넓힙니다.
local PANEL_WIDTH = 1104
local PANEL_HEIGHT = 580
-- 맞춤 기준도 기존 960×600 과 같은 여백 비율로 가로만 넓혀, 좁은 화면에서는 잘리지 않게 줄입니다.
local LAYOUT_WIDTH = 1152
local LAYOUT_HEIGHT = 600

local TitlePopupController = {}

local isInitialized = false
local opened = false
local busy = false
local filterMode: FilterMode = "All"
local selectedId: number? = nil
local statusText = ""
local requestSerial = 0
local actionRemote: RemoteFunction? = nil
local screenGui: ScreenGui? = nil
local dimGui: ScreenGui? = nil
local panelFrame: Frame? = nil
local panelScale: UIScale? = nil
local listContent: Frame? = nil
local emptyLabel: TextLabel? = nil
local ownedCountLabel: TextLabel? = nil
local equippedLabel: TextLabel? = nil
local previewTitle: TextLabel? = nil
local previewName: TextLabel? = nil
local previewStatus: TextLabel? = nil
local conditionValue: TextLabel? = nil
local conditionState: TextLabel? = nil
local rewardValue: TextLabel? = nil
local rewardState: TextLabel? = nil
local rewardIcon: ImageLabel? = nil
local actionButton: TextButton? = nil
local actionHint: TextLabel? = nil
local statusLabel: TextLabel? = nil
local filterAll: TextButton? = nil
local filterOwned: TextButton? = nil
local closeButton: TextButton? = nil
local viewport: ViewportFrame? = nil
local previewModel: Model? = nil
local previewConnection: RBXScriptConnection? = nil
local rowButtons: { [number]: TextButton } = {}

local text: (string, { [string]: string | number }?) -> string
local render: () -> ()

local function corner(parent: Instance, radius: number)
	local existing = parent:FindFirstChildOfClass("UICorner")
	if existing == nil then
		existing = Instance.new("UICorner")
		existing.Parent = parent
	end
	existing.CornerRadius = UDim.new(0, radius)
end

local function stroke(parent: Instance, color: Color3, thickness: number): UIStroke
	local existing = parent:FindFirstChildOfClass("UIStroke")
	if existing == nil then
		existing = Instance.new("UIStroke")
		existing.Parent = parent
	end
	existing.Color = color
	existing.Thickness = thickness
	existing.Transparency = 0
	return existing
end

local function label(name: string, size: number, color: Color3): TextLabel
	local created = TextLabelUtil.create()
	created.Name = name
	created.BackgroundTransparency = 1
	created.Font = Enum.Font.GothamBold
	created.TextSize = size
	created.TextColor3 = color
	created.TextWrapped = true
	created.TextXAlignment = Enum.TextXAlignment.Left
	created.TextYAlignment = Enum.TextYAlignment.Center
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = size
	constraint.MinTextSize = 11
	constraint.Parent = created
	return created
end

text = function(key: string, args: { [string]: string | number }?): string
	return Localization.getTextAsync(key, Players.LocalPlayer, args)
end

local function currentData(): PlayerData?
	return PlayerDataController.get()
end

local function visibleIds(data: PlayerData): { number }
	local ids = AchievementData.getAllAchievementIds()
	if filterMode == "All" then
		return ids
	end
	local owned = {}
	for _, titleId in ids do
		if TitleProgress.owns(data, titleId) then
			table.insert(owned, titleId)
		end
	end
	return owned
end

local function contains(ids: { number }, titleId: number): boolean
	for _, id in ids do
		if id == titleId then
			return true
		end
	end
	return false
end

local function applyRewardIcon(icon: ImageLabel, kind: string, entryId: number)
	local applied = false
	if kind == "Item" then
		applied = ItemIconUtil.apply(icon, entryId)
	else
		applied = UnitIconUtil.apply(icon, entryId)
	end
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ImageTransparency = if applied then 0 else 1
end

local function clearPreview()
	if previewModel ~= nil then
		previewModel:Destroy()
		previewModel = nil
	end
	local current = viewport
	if current == nil then
		return
	end
	local world = current:FindFirstChild("PreviewWorld")
	if world ~= nil then
		for _, child in world:GetChildren() do
			if child:IsA("Model") or child:IsA("BasePart") then
				child:Destroy()
			end
		end
	end
end

local function mountPreview(character: Model?)
	clearPreview()
	local current = viewport
	if current == nil or not opened then
		return
	end
	if previewStatus ~= nil then
		previewStatus.Visible = character == nil
		previewStatus.Text = text(Keys.PreviewLoading)
	end
	if character == nil then
		return
	end

	local world = current:FindFirstChild("PreviewWorld")
	if world == nil or not world:IsA("WorldModel") then
		return
	end
	local wasArchivable = character.Archivable
	character.Archivable = true
	local clone = character:Clone()
	character.Archivable = wasArchivable
	if clone == nil then
		return
	end
	for _, descendant in clone:GetDescendants() do
		if descendant:IsA("BaseScript") or descendant:IsA("BillboardGui") then
			descendant:Destroy()
		elseif descendant:IsA("BasePart") then
			descendant.Anchored = true
			descendant.CanCollide = false
		end
	end
	local humanoid = clone:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	end
	-- 기본 캐릭터는 -Z를 보므로, +Z에 있는 카메라를 정면으로 바라보게 돌립니다.
	clone:PivotTo(CFrame.new(0, 3, 0) * CFrame.Angles(0, math.pi, 0))
	clone.Parent = world
	previewModel = clone

	local camera = current:FindFirstChild("PreviewCamera")
	if camera ~= nil and camera:IsA("Camera") then
		camera.CFrame = CFrame.new(Vector3.new(0, 5.4, 9), Vector3.new(0, 4.2, 0))
		current.CurrentCamera = camera
	end
end

local function bindPreview()
	if previewConnection ~= nil then
		previewConnection:Disconnect()
		previewConnection = nil
	end
	local player = Players.LocalPlayer
	if player == nil then
		return
	end
	mountPreview(player.Character)
	previewConnection = player.CharacterAdded:Connect(function(character)
		task.defer(function()
			if opened then
				mountPreview(character)
			end
		end)
	end)
end

local function layout()
	local scale = panelScale
	local gui = screenGui
	local panel = panelFrame
	if scale == nil or gui == nil or panel == nil then
		return
	end
	local safeX = gui.AbsoluteSize.X
	local safeY = gui.AbsoluteSize.Y
	if safeX < 32 or safeY < 32 then
		local camera = Workspace.CurrentCamera
		local viewportSize = if camera ~= nil then camera.ViewportSize else Vector2.new(1280, 720)
		local inset = GuiService:GetGuiInset()
		safeX = math.max(320, viewportSize.X - inset.X)
		safeY = math.max(240, viewportSize.Y - inset.Y)
	end
	-- 상단 바 아래 세이프 에어리어를 채우도록 맞춥니다. 상단 바를 한 번만 반영합니다.
	local fitted = math.min(safeX / LAYOUT_WIDTH, safeY / LAYOUT_HEIGHT, 1)
	if PANEL_WIDTH * fitted > safeX then
		fitted = safeX / PANEL_WIDTH
	end
	if PANEL_HEIGHT * fitted > safeY then
		fitted = math.min(fitted, safeY / PANEL_HEIGHT)
	end
	scale.Scale = math.max(fitted, 0.01)
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
end

local function setButtonText(button: TextButton, value: string, onMint: boolean, enabled: boolean)
	button.Text = value
	button.AutoButtonColor = enabled
	button.Active = enabled
	button.Selectable = enabled
	button.AutoLocalize = false
	button.TextTransparency = if enabled then 0 else 0.25
	button.BackgroundTransparency = if enabled then 0 else 0.35
	if onMint and enabled then
		MintTextStyle.apply(button)
	else
		button.TextColor3 = if enabled then COLOR_TEXT else COLOR_MUTED
		MintTextStyle.showOnDark(button)
	end
end

local function badge(parent: Instance, name: string, value: string, background: Color3, ink: boolean): TextLabel
	local created = label(name, 13, if ink then COLOR_INK else COLOR_TEXT)
	created.BackgroundColor3 = background
	created.BackgroundTransparency = 0
	created.Text = value
	created.TextWrapped = false
	created.TextTruncate = Enum.TextTruncate.None
	created.TextXAlignment = Enum.TextXAlignment.Center
	created.AutomaticSize = Enum.AutomaticSize.None
	local bounds = TextService:GetTextSize(value, 13, Enum.Font.GothamBold, Vector2.new(1000, 24))
	created.Size = UDim2.fromOffset(math.ceil(bounds.X) + 20, 24)
	created.Parent = parent
	corner(created, 12)
	if ink then
		MintTextStyle.apply(created)
	end
	return created
end

local function enlargeStatusBadge(target: TextLabel)
	if not UserInputService.TouchEnabled or UserInputService.KeyboardEnabled then
		return
	end
	local textSize = 14
	target.TextSize = textSize
	local constraint = target:FindFirstChildOfClass("UITextSizeConstraint")
	if constraint ~= nil then
		constraint.MaxTextSize = textSize
		constraint.MinTextSize = textSize
	end
	target.Size = UDim2.fromOffset(target.Size.X.Offset * 2, target.Size.Y.Offset * 2)
	corner(target, 24)
end

local function rebuildList(data: PlayerData?, ids: { number })
	local content = listContent
	if content == nil then
		return
	end
	for _, child in content:GetChildren() do
		if child:IsA("GuiObject") and child ~= emptyLabel then
			child:Destroy()
		end
	end
	table.clear(rowButtons)
	if emptyLabel ~= nil then
		emptyLabel.Visible = data == nil or #ids == 0
		emptyLabel.Text = if data == nil then text(Keys.Loading) else text(Keys.Empty)
	end
	if data == nil then
		return
	end

	for index, titleId in ids do
		local achievement = AchievementData.getAchievement(titleId)
		if achievement == nil then
			continue
		end
		local owned = TitleProgress.owns(data, titleId)
		local unseen = TitleRules.isUnseen(TitleProgress.read(data), titleId)
		local equipped = data.Account.EquippedTitle == titleId and owned
		local selected = selectedId == titleId
		local row = Instance.new("TextButton")
		row.Name = `Title_{titleId}`
		row.AutoButtonColor = not busy
		row.Active = not busy
		row.Selectable = not busy
		row.AutoLocalize = false
		row.Text = ""
		row.BackgroundColor3 = COLOR_ROW
		row.BorderSizePixel = 0
		row.Size = UDim2.new(1, -8, 0, 0)
		row.AutomaticSize = Enum.AutomaticSize.Y
		row.LayoutOrder = index
		row.Parent = content
		corner(row, 12)
		stroke(row, if selected then COLOR_MINT else COLOR_EDGE, if selected then 2 else 1)
		local minSize = Instance.new("UISizeConstraint")
		minSize.MinSize = Vector2.new(0, 72)
		minSize.Parent = row
		local padding = Instance.new("UIPadding")
		padding.PaddingTop = UDim.new(0, 8)
		padding.PaddingBottom = UDim.new(0, 8)
		padding.PaddingLeft = UDim.new(0, 12)
		padding.PaddingRight = UDim.new(0, 12)
		padding.Parent = row

		local textColumn = Instance.new("Frame")
		textColumn.Name = "Text"
		textColumn.BackgroundTransparency = 1
		textColumn.Position = UDim2.fromOffset(12, 8)
		textColumn.Size = UDim2.new(1, -200, 0, 0)
		textColumn.AutomaticSize = Enum.AutomaticSize.Y
		textColumn.Parent = row
		local textLayout = Instance.new("UIListLayout")
		textLayout.Padding = UDim.new(0, 4)
		textLayout.SortOrder = Enum.SortOrder.LayoutOrder
		textLayout.Parent = textColumn

		local name = label("Name", 18, if owned then COLOR_TEXT else COLOR_MUTED)
		name.Text = AchievementData.getDisplayTitle(titleId, Players.LocalPlayer)
		name.Size = UDim2.new(1, 0, 0, 0)
		name.AutomaticSize = Enum.AutomaticSize.Y
		name.LayoutOrder = 1
		name.Parent = textColumn

		if not owned then
			local condition = label("Condition", 15, COLOR_MUTED)
			local conditionText = TitleProgress.conditionText(achievement.Stage, Players.LocalPlayer)
			condition.Text = conditionText
			condition.Size = UDim2.new(1, 0, 0, 0)
			condition.AutomaticSize = Enum.AutomaticSize.Y
			condition.LayoutOrder = 2
			condition.Parent = textColumn
		end

		local badges = Instance.new("Frame")
		badges.Name = "Badges"
		badges.BackgroundTransparency = 1
		badges.ClipsDescendants = false
		badges.AnchorPoint = Vector2.new(1, 0.5)
		badges.Position = UDim2.new(1, -8, 0.5, 0)
		badges.AutomaticSize = Enum.AutomaticSize.X
		badges.Size = UDim2.fromOffset(0, 28)
		badges.Parent = row
		local badgeLayout = Instance.new("UIListLayout")
		badgeLayout.FillDirection = Enum.FillDirection.Horizontal
		badgeLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
		badgeLayout.Padding = UDim.new(0, 4)
		badgeLayout.SortOrder = Enum.SortOrder.LayoutOrder
		badgeLayout.Parent = badges
		if unseen then
			local newBadge = badge(badges, "New", text(Keys.New), COLOR_MINT, true)
			newBadge.LayoutOrder = 1
		end
		if equipped then
			local equippedBadge = badge(badges, "Equipped", text(Keys.Equipped), COLOR_MINT, true)
			enlargeStatusBadge(equippedBadge)
			equippedBadge.LayoutOrder = 2
		elseif owned then
			local ownedBadge = badge(badges, "Owned", text(Keys.Owned), COLOR_MINT, true)
			ownedBadge.LayoutOrder = 2
		else
			local unownedBadge = badge(badges, "Unowned", text(Keys.Unowned), COLOR_BADGE, false)
			enlargeStatusBadge(unownedBadge)
			unownedBadge.LayoutOrder = 2
		end

		rowButtons[titleId] = row
		row.Activated:Connect(function()
			if busy or not opened then
				return
			end
			selectedId = titleId
			local latest = currentData()
			local shouldAck = latest ~= nil and TitleRules.isUnseen(TitleProgress.read(latest), titleId)
			render()
			if shouldAck then
				TitlePopupController._ack(titleId)
			end
		end)
	end
end

local function renderDetail(data: PlayerData?)
	local titleId = selectedId
	local achievement = if titleId ~= nil then AchievementData.getAchievement(titleId) else nil
	local player = Players.LocalPlayer
	local displayName = if player ~= nil then player.DisplayName else ""
	if previewName ~= nil then
		previewName.Text = displayName
	end
	if achievement == nil or titleId == nil or data == nil then
		if previewTitle ~= nil then
			previewTitle.Text = ""
		end
		if conditionValue ~= nil then
			conditionValue.Text = ""
		end
		if conditionState ~= nil then
			conditionState.Text = ""
		end
		if rewardValue ~= nil then
			rewardValue.Text = ""
		end
		if rewardState ~= nil then
			rewardState.Text = ""
		end
		if actionHint ~= nil then
			actionHint.Text = ""
		end
		if actionButton ~= nil then
			setButtonText(actionButton, text(Keys.Unowned), false, false)
			actionButton.BackgroundColor3 = COLOR_BADGE
		end
		return
	end

	local owned = TitleProgress.owns(data, titleId)
	local equipped = owned and data.Account.EquippedTitle == titleId
	local paid = TitleProgress.rewardGranted(data, titleId)
	if previewTitle ~= nil then
		previewTitle.Text = AchievementData.getDisplayTitle(titleId, player)
		previewTitle.TextColor3 = COLOR_MINT
	end
	local condition, known = TitleProgress.conditionText(achievement.Stage, player)
	if conditionValue ~= nil then
		conditionValue.Text = condition
	end
	if conditionState ~= nil then
		conditionState.Text = if not known then "" elseif owned then text(Keys.Achieved) else text(Keys.NotAchieved)
	end
	local preview = TitleProgress.describeReward(achievement.RewardId)
	if rewardValue ~= nil and rewardIcon ~= nil then
		if preview == nil then
			rewardValue.Text = text(Keys.RewardMissing)
			rewardIcon.ImageTransparency = 1
		else
			rewardValue.Text = TitleProgress.rewardLabel(preview.Kind, preview.Id, preview.Amount, player)
			applyRewardIcon(rewardIcon, preview.Kind, preview.Id)
		end
	end
	if rewardState ~= nil then
		if preview == nil then
			rewardState.Text = ""
		elseif owned and paid then
			rewardState.Text = text(Keys.RewardGranted)
		else
			rewardState.Text = text(Keys.RewardPending)
		end
	end
	if actionHint ~= nil then
		actionHint.Text = if owned then "" else TitleProgress.unlockHint(achievement.Stage, player)
	end
	if actionButton ~= nil then
		if busy then
			actionButton.BackgroundColor3 = COLOR_MINT
			setButtonText(actionButton, text(Keys.Busy), true, false)
		elseif not owned then
			actionButton.BackgroundColor3 = COLOR_BADGE
			setButtonText(actionButton, text(Keys.Unowned), false, false)
		elseif equipped then
			actionButton.BackgroundColor3 = COLOR_BADGE
			setButtonText(actionButton, text(Keys.Unequip), false, true)
		else
			actionButton.BackgroundColor3 = COLOR_MINT
			setButtonText(actionButton, text(Keys.Equip), true, true)
		end
	end
end

local function renderChrome(data: PlayerData?)
	local ids = AchievementData.getAllAchievementIds()
	local owned = 0
	if data ~= nil then
		for _, titleId in ids do
			if TitleProgress.owns(data, titleId) then
				owned += 1
			end
		end
	end
	if ownedCountLabel ~= nil then
		ownedCountLabel.Text = text(Keys.OwnedCount, {
			owned = tostring(owned),
			total = tostring(#ids),
		})
	end
	if equippedLabel ~= nil then
		local equipped = if data ~= nil then TitleProgress.publicEquippedId(data) else 0
		if equipped == 0 then
			equippedLabel.Text = text(Keys.CurrentNone)
		else
			equippedLabel.Text = text(Keys.CurrentEquipped, {
				name = AchievementData.getDisplayTitle(equipped, Players.LocalPlayer),
			})
		end
	end
	if statusLabel ~= nil then
		statusLabel.Text = statusText
		statusLabel.Visible = statusText ~= ""
	end
	local function paintFilter(button: TextButton?, selected: boolean)
		if button == nil then
			return
		end
		button.BackgroundColor3 = if selected then COLOR_MINT else COLOR_ROW
		button.Text = if button == filterAll then text(Keys.FilterAll) else text(Keys.FilterOwned)
		setButtonText(button, button.Text, selected, not busy)
	end
	paintFilter(filterAll, filterMode == "All")
	paintFilter(filterOwned, filterMode == "Owned")
end

render = function()
	local data = currentData()
	local ids = if data ~= nil then visibleIds(data) else {}
	if data ~= nil and (selectedId == nil or not contains(ids, selectedId)) then
		selectedId = TitleProgress.defaultSelection(data, ids)
	end
	if data == nil then
		selectedId = nil
	end
	renderChrome(data)
	rebuildList(data, ids)
	renderDetail(data)
	layout()
	local selectedButton = if selectedId ~= nil then rowButtons[selectedId] else nil
	local selectedObject = GuiService.SelectedObject
	local inside = selectedObject ~= nil and screenGui ~= nil and selectedObject:IsDescendantOf(screenGui)
	if opened and selectedButton ~= nil and not inside then
		GuiService.SelectedObject = selectedButton
	end
end

local function setOpen(open: boolean)
	opened = open
	local gui = screenGui
	if gui ~= nil then
		gui.Enabled = open
	end
	if dimGui ~= nil then
		dimGui.Enabled = open
	end
	if open then
		ContextActionService:BindActionAtPriority(CLOSE_ACTION, function(_name, state)
			if state == Enum.UserInputState.Begin then
				TitlePopupController.close()
			end
			return Enum.ContextActionResult.Sink
		end, false, 3000, Enum.KeyCode.Escape, Enum.KeyCode.ButtonB)
		bindPreview()
		statusText = ""
		render()
		if closeButton ~= nil then
			GuiService.SelectedObject = closeButton
		end
	else
		ContextActionService:UnbindAction(CLOSE_ACTION)
		if previewConnection ~= nil then
			previewConnection:Disconnect()
			previewConnection = nil
		end
		clearPreview()
		if GuiService.SelectedObject ~= nil and screenGui ~= nil and GuiService.SelectedObject:IsDescendantOf(screenGui) then
			GuiService.SelectedObject = nil
		end
	end
end

local function request(action: string, titleId: number)
	local remote = actionRemote
	if remote == nil or busy then
		return
	end
	requestSerial += 1
	local serial = requestSerial
	busy = true
	statusText = text(Keys.Busy)
	render()
	local ok, result = pcall(function()
		return remote:InvokeServer({
			RequestId = serial,
			Action = action,
			TitleId = titleId,
		})
	end)
	if serial ~= requestSerial then
		return
	end
	busy = false
	local accepted = ok and typeof(result) == "table" and (result :: any).Ok == true and (result :: any).RequestId == serial
	if not accepted then
		statusText = text(Keys.Failed)
	else
		statusText = ""
	end
	if opened then
		render()
	end
end

function TitlePopupController._ack(titleId: number)
	request("Ack", titleId)
end

function TitlePopupController.isOpen(): boolean
	return opened
end

function TitlePopupController.close()
	if not opened then
		return
	end
	setOpen(false)
end

function TitlePopupController.open()
	if not isInitialized then
		TitlePopupController.init()
	end
	if opened then
		return
	end
	filterMode = "All"
	selectedId = nil
	setOpen(true)
end

local function makeButton(name: string, parent: Instance): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.AutoLocalize = false
	button.Font = Enum.Font.GothamBold
	button.TextSize = 16
	button.BorderSizePixel = 0
	button.Parent = parent
	corner(button, 12)
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = 18
	constraint.MinTextSize = 11
	constraint.Parent = button
	return button
end

local function build(parent: PlayerGui)
	local dimScreen = Instance.new("ScreenGui")
	dimScreen.Name = "TitlePopupDimGui"
	dimScreen.ResetOnSpawn = false
	dimScreen.Enabled = false
	dimScreen.DisplayOrder = 41
	dimScreen.IgnoreGuiInset = true
	dimScreen.ScreenInsets = Enum.ScreenInsets.None
	dimScreen.ClipToDeviceSafeArea = false
	dimScreen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	dimScreen.Parent = parent
	dimGui = dimScreen

	local dim = Instance.new("TextButton")
	dim.Name = "Dimmer"
	dim.AutoButtonColor = false
	dim.Text = ""
	dim.BackgroundColor3 = Color3.new(0, 0, 0)
	dim.BackgroundTransparency = 0.45
	dim.BorderSizePixel = 0
	dim.Size = UDim2.fromScale(1, 1)
	dim.Modal = true
	dim.Active = true
	dim.Parent = dimScreen
	dim.Activated:Connect(function()
		TitlePopupController.close()
	end)

	local gui = Instance.new("ScreenGui")
	gui.Name = "TitlePopupGui"
	gui.ResetOnSpawn = false
	gui.Enabled = false
	gui.DisplayOrder = 42
	gui.IgnoreGuiInset = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.ClipToDeviceSafeArea = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = parent
	screenGui = gui

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(PANEL_WIDTH, PANEL_HEIGHT)
	panel.BackgroundColor3 = COLOR_PANEL
	panel.BorderSizePixel = 0
	panel.Active = true
	panel.Parent = gui
	panelFrame = panel
	corner(panel, 18)
	stroke(panel, COLOR_EDGE, 2)
	local scale = Instance.new("UIScale")
	scale.Parent = panel
	panelScale = scale

	local header = label("Header", 28, COLOR_TEXT)
	header.Text = text(Keys.PopupTitle)
	header.TextXAlignment = Enum.TextXAlignment.Center
	header.Size = UDim2.new(1, -120, 0, 44)
	header.Position = UDim2.fromOffset(60, 12)
	header.Parent = panel

	local close = makeButton("Close", panel)
	close.Text = "X"
	close.BackgroundColor3 = COLOR_CLOSE
	close.TextColor3 = COLOR_TEXT
	close.Size = UDim2.fromOffset(44, 44)
	close.Position = UDim2.new(1, -56, 0, 12)
	close.Parent = panel
	-- 포커스가 닫기 버튼에 있어도 선택 테두리가 생기지 않게 합니다.
	local closeSelection = Instance.new("Frame")
	closeSelection.Name = "NoSelection"
	closeSelection.BackgroundTransparency = 1
	closeSelection.BorderSizePixel = 0
	closeSelection.Size = UDim2.fromOffset(0, 0)
	closeSelection.Active = false
	closeSelection.Parent = close
	close.SelectionImageObject = closeSelection
	closeButton = close
	close.Activated:Connect(function()
		TitlePopupController.close()
	end)

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundColor3 = COLOR_BODY
	body.Position = UDim2.fromOffset(16, 68)
	body.Size = UDim2.new(1, -32, 1, -84)
	body.BorderSizePixel = 0
	body.Parent = panel
	corner(body, 14)

	local listColumn = Instance.new("Frame")
	listColumn.Name = "ListColumn"
	listColumn.BackgroundTransparency = 1
	listColumn.Position = UDim2.fromOffset(12, 12)
	listColumn.Size = UDim2.new(0.48, -18, 1, -24)
	listColumn.Parent = body

	local listHeader = label("ListHeader", 20, COLOR_TEXT)
	listHeader.Text = text(Keys.List)
	listHeader.Size = UDim2.new(0.62, 0, 0, 28)
	listHeader.Parent = listColumn
	ownedCountLabel = label("OwnedCount", 16, COLOR_MINT)
	ownedCountLabel.TextXAlignment = Enum.TextXAlignment.Right
	ownedCountLabel.Size = UDim2.new(0.38, 0, 0, 28)
	ownedCountLabel.Position = UDim2.new(0.62, 0, 0, 0)
	ownedCountLabel.Parent = listColumn

	filterAll = makeButton("FilterAll", listColumn)
	filterAll.Size = UDim2.new(0.48, -4, 0, 36)
	filterAll.Position = UDim2.fromOffset(0, 36)
	filterAll.Activated:Connect(function()
		if busy then
			return
		end
		filterMode = "All"
		render()
	end)
	filterOwned = makeButton("FilterOwned", listColumn)
	filterOwned.Size = UDim2.new(0.48, -4, 0, 36)
	filterOwned.Position = UDim2.new(0.52, 0, 0, 36)
	filterOwned.Activated:Connect(function()
		if busy then
			return
		end
		filterMode = "Owned"
		render()
	end)

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "List"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Position = UDim2.fromOffset(0, 80)
	scroll.Size = UDim2.new(1, 0, 1, -124)
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
	scroll.ScrollBarThickness = 6
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ElasticBehavior = Enum.ElasticBehavior.Never
	scroll.Parent = listColumn
	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.Size = UDim2.new(1, 0, 0, 0)
	content.AutomaticSize = Enum.AutomaticSize.Y
	content.Parent = scroll
	local listLayout = Instance.new("UIListLayout")
	listLayout.Padding = UDim.new(0, 8)
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Parent = content
	listContent = content
	emptyLabel = label("Empty", 16, COLOR_MUTED)
	emptyLabel.TextXAlignment = Enum.TextXAlignment.Center
	emptyLabel.Size = UDim2.new(1, 0, 0, 40)
	emptyLabel.Visible = false
	emptyLabel.Parent = content

	equippedLabel = label("Equipped", 16, COLOR_TEXT)
	equippedLabel.TextXAlignment = Enum.TextXAlignment.Center
	equippedLabel.Position = UDim2.new(0, 0, 1, -36)
	equippedLabel.Size = UDim2.new(1, 0, 0, 32)
	equippedLabel.Parent = listColumn

	local detail = Instance.new("Frame")
	detail.Name = "Detail"
	detail.BackgroundTransparency = 1
	detail.Position = UDim2.new(0.48, 6, 0, 12)
	detail.Size = UDim2.new(0.52, -18, 1, -24)
	detail.Parent = body

	local previewHeader = label("PreviewHeader", 18, COLOR_TEXT)
	previewHeader.Text = text(Keys.Preview)
	previewHeader.Size = UDim2.new(1, 0, 0, 28)
	previewHeader.Parent = detail

	local previewCard = Instance.new("Frame")
	previewCard.Name = "PreviewCard"
	previewCard.BackgroundColor3 = COLOR_ROW
	previewCard.Position = UDim2.fromOffset(0, 32)
	previewCard.Size = UDim2.new(1, 0, 0, 190)
	previewCard.BorderSizePixel = 0
	previewCard.Parent = detail
	corner(previewCard, 12)

	local preview = Instance.new("ViewportFrame")
	preview.Name = "Preview"
	preview.BackgroundColor3 = Color3.fromRGB(28, 18, 52)
	preview.Position = UDim2.fromOffset(8, 8)
	preview.Size = UDim2.new(1, -16, 1, -16)
	preview.Ambient = Color3.fromRGB(190, 190, 210)
	preview.LightColor = Color3.fromRGB(255, 255, 255)
	preview.BorderSizePixel = 0
	preview.Parent = previewCard
	corner(preview, 10)
	viewport = preview
	local world = Instance.new("WorldModel")
	world.Name = "PreviewWorld"
	world.Parent = preview
	local camera = Instance.new("Camera")
	camera.Name = "PreviewCamera"
	camera.Parent = preview
	preview.CurrentCamera = camera

	previewTitle = label("PreviewTitle", 20, COLOR_MINT)
	previewTitle.TextXAlignment = Enum.TextXAlignment.Center
	previewTitle.TextStrokeColor3 = COLOR_INK
	previewTitle.TextStrokeTransparency = 0
	previewTitle.AnchorPoint = Vector2.new(0.5, 0)
	previewTitle.Position = UDim2.new(0.5, 0, 0, 8)
	previewTitle.Size = UDim2.new(1, -16, 0, 28)
	previewTitle.ZIndex = 2
	previewTitle.Parent = preview
	previewName = label("PreviewName", 14, COLOR_TEXT)
	previewName.TextXAlignment = Enum.TextXAlignment.Center
	previewName.AnchorPoint = Vector2.new(0.5, 0)
	previewName.Position = UDim2.new(0.5, 0, 0, 36)
	previewName.Size = UDim2.new(1, -16, 0, 20)
	previewName.ZIndex = 2
	previewName.Parent = preview
	previewStatus = label("PreviewStatus", 14, COLOR_MUTED)
	previewStatus.TextXAlignment = Enum.TextXAlignment.Center
	previewStatus.AnchorPoint = Vector2.new(0.5, 0.5)
	previewStatus.Position = UDim2.fromScale(0.5, 0.5)
	previewStatus.Size = UDim2.new(1, -16, 0, 24)
	previewStatus.Visible = false
	previewStatus.ZIndex = 2
	previewStatus.Parent = preview

	local function infoRow(name: string, y: number, captionKey: string): (TextLabel, TextLabel, ImageLabel?)
		local row = Instance.new("Frame")
		row.Name = name
		row.BackgroundColor3 = COLOR_ROW
		row.Position = UDim2.fromOffset(0, y)
		row.Size = UDim2.new(1, 0, 0, 48)
		row.BorderSizePixel = 0
		row.Parent = detail
		corner(row, 10)
		local caption = label("Caption", 14, COLOR_MUTED)
		caption.Text = text(captionKey)
		caption.Position = UDim2.fromOffset(12, 0)
		caption.Size = UDim2.fromOffset(88, 48)
		caption.Parent = row
		local value = label("Value", 15, COLOR_TEXT)
		value.Position = UDim2.fromOffset(104, 0)
		value.Size = UDim2.new(1, -220, 1, 0)
		value.Parent = row
		local state = label("State", 14, COLOR_MINT)
		state.TextXAlignment = Enum.TextXAlignment.Right
		state.AnchorPoint = Vector2.new(1, 0)
		state.Position = UDim2.new(1, -10, 0, 0)
		state.Size = UDim2.fromOffset(96, 48)
		state.Parent = row
		return value, state, nil
	end

	conditionValue, conditionState = infoRow("Condition", 230, Keys.Condition)
	rewardValue, rewardState = infoRow("Reward", 282, Keys.Reward)
	local rewardFrame = detail:FindFirstChild("Reward")
	local createdIcon = Instance.new("ImageLabel")
	createdIcon.Name = "Icon"
	createdIcon.BackgroundTransparency = 1
	createdIcon.AnchorPoint = Vector2.new(1, 0.5)
	createdIcon.Position = UDim2.new(1, -112, 0.5, 0)
	createdIcon.Size = UDim2.fromOffset(32, 32)
	createdIcon.ScaleType = Enum.ScaleType.Fit
	if rewardFrame ~= nil then
		createdIcon.Parent = rewardFrame
	end
	rewardIcon = createdIcon

	actionButton = makeButton("Action", detail)
	actionButton.Position = UDim2.fromOffset(0, 338)
	actionButton.Size = UDim2.new(1, 0, 0, 46)
	actionButton.TextSize = 20
	actionButton.Activated:Connect(function()
		local data = currentData()
		local titleId = selectedId
		if busy or data == nil or titleId == nil or not TitleProgress.owns(data, titleId) then
			return
		end
		if data.Account.EquippedTitle == titleId then
			request("Unequip", 0)
		else
			request("Equip", titleId)
		end
	end)
	actionHint = label("Hint", 13, COLOR_MUTED)
	actionHint.TextXAlignment = Enum.TextXAlignment.Center
	actionHint.Position = UDim2.fromOffset(0, 388)
	actionHint.Size = UDim2.new(1, 0, 0, 22)
	actionHint.Parent = detail
	statusLabel = label("Status", 14, Color3.fromRGB(255, 196, 120))
	statusLabel.TextXAlignment = Enum.TextXAlignment.Center
	statusLabel.Position = UDim2.new(0, 0, 1, -24)
	statusLabel.Size = UDim2.new(1, 0, 0, 22)
	statusLabel.Visible = false
	statusLabel.Parent = detail

	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(layout)
	end
end

function TitlePopupController.init()
	if isInitialized then
		return
	end
	isInitialized = true
	local player = Players.LocalPlayer
	if player == nil then
		return
	end
	local playerGui = player:WaitForChild("PlayerGui")
	build(playerGui :: PlayerGui)
	PlayerDataController.onChanged(function()
		if opened then
			render()
		end
	end)
	Localization.onChanged(function()
		if opened then
			render()
		end
	end)
	GuiController.onChanged(function(current)
		if current ~= "MainDeck" then
			TitlePopupController.close()
		end
	end)
	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 30)
		if folder == nil then
			warn("[TitlePopupController] TitleRemotes 를 찾지 못했습니다.")
			return
		end
		local remote = folder:WaitForChild(ACTION_REMOTE_NAME, 30)
		if remote ~= nil and remote:IsA("RemoteFunction") then
			actionRemote = remote
		end
	end)
end

return TitlePopupController
