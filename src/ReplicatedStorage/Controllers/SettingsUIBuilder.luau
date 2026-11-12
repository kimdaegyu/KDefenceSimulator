--!strict
--[[
	SettingsUIBuilder (Client)
	역할: 설정 버튼과 설정 창을 Roblox GuiObject 로 만듭니다.
	      치수는 배율 적용 전 디자인 단위이며, UIScale 은 호출자가 한 번만 겁니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local ItemIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("ItemIconUtil"))
local UIIconIds = require(Shared:WaitForChild("Util"):WaitForChild("UIIconIds"))
local SettingsRules = require(Shared:WaitForChild("SettingsRules"))
local TextLabelUtil = require(Shared:WaitForChild("Util"):WaitForChild("TextLabelUtil"))

export type SliderRefs = {
	Key: string,
	Hit: TextButton,
	Track: Frame,
	Fill: Frame,
	Knob: Frame,
	Percent: TextLabel,
}

export type ToggleRefs = {
	Key: string,
	Row: TextButton,
	Track: Frame,
	Knob: Frame,
	Check: TextLabel,
}

export type OptionsRefs = {
	Blocker: TextButton,
	Host: Frame,
	Panel: Frame,
	PanelScale: UIScale,
	Gear: TextButton,
	GearScale: UIScale,
	Title: TextLabel,
	Close: TextButton,
	DailyResetTitle: TextLabel,
	DailyResetHint: TextLabel,
	DailyResetCountdown: TextLabel,
	SoundTab: TextButton,
	DisplayTab: TextButton,
	SoundPage: Frame,
	DisplayPage: Frame,
	Bgm: SliderRefs,
	Sfx: SliderRefs,
	Damage: ToggleRefs,
	Health: ToggleRefs,
	Effects: ToggleRefs,
	Reset: TextButton,
	Leave: TextButton,
	Status: TextButton,
	Confirm: Frame,
	ConfirmText: TextLabel,
	ConfirmCancel: TextButton,
	ConfirmAccept: TextButton,
	UserIdRow: Frame,
	UserIdLabel: TextLabel,
	UserIdBox: TextBox,
	CopyButton: TextButton,
	CopyHint: TextLabel,
	CopySheet: Frame,
	CopySheetScale: UIScale,
	CopyDone: TextButton,
}

local COLOR = ColorConstants.Options

local SettingsUIBuilder = {}

local function corner(parent: Instance, radius: number)
	local uiCorner = Instance.new("UICorner")
	uiCorner.CornerRadius = UDim.new(0, radius)
	uiCorner.Parent = parent
end

local function label(
	parent: Instance,
	name: string,
	position: UDim2,
	size: UDim2,
	textSize: number,
	color: Color3,
	xAlign: Enum.TextXAlignment
): TextLabel
	local textLabel = TextLabelUtil.create()
	textLabel.Name = name
	textLabel.BackgroundTransparency = 1
	textLabel.Position = position
	textLabel.Size = size
	textLabel.Font = Enum.Font.Gotham
	textLabel.TextSize = textSize
	textLabel.TextScaled = false
	textLabel.TextWrapped = true
	textLabel.TextColor3 = color
	textLabel.TextXAlignment = xAlign
	textLabel.TextYAlignment = Enum.TextYAlignment.Center
	textLabel.Text = ""
	textLabel.ZIndex = 3
	textLabel.Parent = parent
	return textLabel
end

local function button(
	parent: Instance,
	name: string,
	position: UDim2,
	size: UDim2,
	color: Color3,
	suppressClick: boolean?
): TextButton
	local textButton = Instance.new("TextButton")
	textButton.Name = name
	textButton.AutoButtonColor = false
	textButton.BorderSizePixel = 0
	textButton.BackgroundColor3 = color
	textButton.Position = position
	textButton.Size = size
	textButton.Font = Enum.Font.Gotham
	textButton.TextSize = 18
	textButton.TextScaled = false
	textButton.TextWrapped = true
	textButton.TextColor3 = COLOR.Text
	textButton.Text = ""
	textButton.Selectable = false
	textButton.ZIndex = 3
	-- 클릭해도 GuiService 선택 테두리가 생기지 않게 빈 선택 이미지를 붙입니다.
	local selection = Instance.new("Frame")
	selection.Name = "NoSelection"
	selection.BackgroundTransparency = 1
	selection.BorderSizePixel = 0
	selection.Size = UDim2.fromOffset(0, 0)
	selection.Active = false
	selection.Parent = textButton
	textButton.SelectionImageObject = selection
	-- SoundManager 는 Parent 시점에 클릭음을 연결하므로, 예외는 부모에 넣기 전에 표시합니다.
	if suppressClick == true then
		textButton:SetAttribute("SuppressUIClick", true)
	end
	textButton.Parent = parent
	return textButton
end

local function slider(parent: Frame, name: string, key: string, rowY: number, iconText: string): SliderRefs
	local row = Instance.new("Frame")
	row.Name = name
	row.BackgroundColor3 = COLOR.PanelInner
	row.BorderSizePixel = 0
	row.Position = UDim2.fromOffset(0, rowY)
	row.Size = UDim2.fromOffset(328, 76)
	row.ZIndex = 3
	row.Parent = parent
	corner(row, 12)

	local icon = label(row, "Icon", UDim2.fromOffset(8, 4), UDim2.fromOffset(32, 28), 18, COLOR.Active, Enum.TextXAlignment.Center)
	icon.Font = Enum.Font.GothamBold
	icon.Text = iconText

	label(row, "Caption", UDim2.fromOffset(40, 4), UDim2.fromOffset(180, 28), 18, COLOR.Text, Enum.TextXAlignment.Left)
	local percent = label(row, "Percent", UDim2.fromOffset(220, 4), UDim2.fromOffset(96, 28), 18, COLOR.Text, Enum.TextXAlignment.Right)
	percent.Font = Enum.Font.GothamBold
	percent.Text = "100%"

	local hit = button(row, "Hit", UDim2.fromOffset(32, 28), UDim2.fromOffset(264, 48), COLOR.PanelInner, true)
	hit.BackgroundTransparency = 1
	hit.Text = ""
	hit.Selectable = false

	local track = Instance.new("Frame")
	track.Name = "Track"
	track.BackgroundColor3 = COLOR.Track
	track.BorderSizePixel = 0
	track.Position = UDim2.fromOffset(0, 20)
	track.Size = UDim2.fromOffset(264, 8)
	track.Active = false
	track.ZIndex = 4
	track.Parent = hit
	corner(track, 4)

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = COLOR.Active
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(1, 1)
	fill.Active = false
	fill.ZIndex = 5
	fill.Parent = track
	corner(fill, 4)

	local knob = Instance.new("Frame")
	knob.Name = "Knob"
	knob.BackgroundColor3 = COLOR.Knob
	knob.BorderSizePixel = 0
	knob.AnchorPoint = Vector2.new(0, 0.5)
	knob.Position = UDim2.new(1, -24, 0.5, 0)
	knob.Size = UDim2.fromOffset(24, 24)
	knob.Active = false
	knob.ZIndex = 6
	knob.Parent = hit
	corner(knob, 12)

	return {
		Key = key,
		Hit = hit,
		Track = track,
		Fill = fill,
		Knob = knob,
		Percent = percent,
	}
end

local function toggle(parent: Frame, name: string, key: string, rowY: number, iconText: string): ToggleRefs
	local row = button(parent, name, UDim2.fromOffset(0, rowY), UDim2.fromOffset(328, 48), COLOR.PanelInner)
	row.Text = ""
	corner(row, 12)

	local icon = label(row, "Icon", UDim2.fromOffset(8, 0), UDim2.fromOffset(32, 48), 16, COLOR.Active, Enum.TextXAlignment.Center)
	icon.Font = Enum.Font.GothamBold
	icon.Text = iconText

	label(row, "Caption", UDim2.fromOffset(40, 2), UDim2.fromOffset(200, 24), 18, COLOR.Text, Enum.TextXAlignment.Left)
	local hint = label(row, "Hint", UDim2.fromOffset(40, 24), UDim2.fromOffset(200, 20), 16, COLOR.TextMuted, Enum.TextXAlignment.Left)
	hint.Name = "Hint"

	local track = Instance.new("Frame")
	track.Name = "Track"
	track.BackgroundColor3 = COLOR.Active
	track.BorderSizePixel = 0
	track.Position = UDim2.fromOffset(268, 10)
	track.Size = UDim2.fromOffset(52, 28)
	track.Active = false
	track.ZIndex = 4
	track.Parent = row
	corner(track, 14)

	local knob = Instance.new("Frame")
	knob.Name = "Knob"
	knob.BackgroundColor3 = COLOR.Knob
	knob.BorderSizePixel = 0
	knob.Position = UDim2.fromOffset(26, 2)
	knob.Size = UDim2.fromOffset(24, 24)
	knob.Active = false
	knob.ZIndex = 5
	knob.Parent = track
	corner(knob, 12)

	local check = label(track, "Check", UDim2.fromOffset(4, 0), UDim2.fromOffset(22, 28), 14, COLOR.Panel, Enum.TextXAlignment.Center)
	check.Font = Enum.Font.GothamBold
	check.Text = "✓"
	check.ZIndex = 5

	return {
		Key = key,
		Row = row,
		Track = track,
		Knob = knob,
		Check = check,
	}
end

local function plainLabel(textLabel: TextLabel)
	textLabel.TextWrapped = false
	textLabel.TextTruncate = Enum.TextTruncate.None
	textLabel.ZIndex = 4
end

-- 제목과 탭 사이의 공통 카드입니다. Sound / Display 페이지 밖에 두어 두 탭에서 같이 보입니다.
-- 등록된 시계 아이콘이 없어 글자만 둡니다.
local function dailyResetCard(panel: Frame): (TextLabel, TextLabel, TextLabel)
	local card = Instance.new("Frame")
	card.Name = "DailyReset"
	card.BackgroundColor3 = COLOR.PanelInner
	card.BorderSizePixel = 0
	card.Position = UDim2.fromOffset(SettingsRules.CONTENT_X, SettingsRules.DAILY_RESET_Y)
	card.Size = UDim2.fromOffset(SettingsRules.CONTENT_WIDTH, SettingsRules.DAILY_RESET_HEIGHT)
	card.Active = false
	card.ZIndex = 3
	card.Parent = panel
	corner(card, 16)

	local title = label(
		card,
		"Title",
		UDim2.fromOffset(SettingsRules.DAILY_RESET_TITLE_X, 0),
		UDim2.fromOffset(SettingsRules.DAILY_RESET_TITLE_WIDTH, SettingsRules.DAILY_RESET_HEIGHT),
		16,
		COLOR.Text,
		Enum.TextXAlignment.Left
	)
	title.Font = Enum.Font.GothamBold
	plainLabel(title)

	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.BackgroundColor3 = COLOR.Active
	divider.BackgroundTransparency = 0.25
	divider.BorderSizePixel = 0
	divider.AnchorPoint = Vector2.new(0.5, 0.5)
	divider.Position = UDim2.new(0, SettingsRules.DAILY_RESET_VALUE_X - 10, 0.5, 0)
	divider.Size = UDim2.fromOffset(1, 28)
	divider.Active = false
	divider.ZIndex = 4
	divider.Parent = card

	local hint = label(
		card,
		"Hint",
		UDim2.fromOffset(SettingsRules.DAILY_RESET_VALUE_X, SettingsRules.DAILY_RESET_HINT_Y),
		UDim2.fromOffset(SettingsRules.DAILY_RESET_VALUE_WIDTH, SettingsRules.DAILY_RESET_HINT_HEIGHT),
		12,
		COLOR.TextMuted,
		Enum.TextXAlignment.Right
	)
	plainLabel(hint)

	local countdown = label(
		card,
		"Countdown",
		UDim2.fromOffset(SettingsRules.DAILY_RESET_VALUE_X, SettingsRules.DAILY_RESET_COUNT_Y),
		UDim2.fromOffset(SettingsRules.DAILY_RESET_VALUE_WIDTH, SettingsRules.DAILY_RESET_COUNT_HEIGHT),
		18,
		COLOR.Active,
		Enum.TextXAlignment.Right
	)
	countdown.Font = Enum.Font.GothamBold
	countdown.Text = "--:--:--"
	plainLabel(countdown)

	return title, hint, countdown
end

function SettingsUIBuilder.build(safeRoot: Frame): OptionsRefs
	local blocker = button(safeRoot, "InputBlocker", UDim2.fromScale(0, 0), UDim2.fromScale(1, 1), COLOR.Dim, true)
	blocker.BackgroundTransparency = 1
	blocker.Text = ""
	blocker.Visible = false
	blocker.Selectable = false
	blocker.ZIndex = 1

	local host = Instance.new("Frame")
	host.Name = "OptionsHost"
	host.BackgroundTransparency = 1
	host.BorderSizePixel = 0
	host.Size = UDim2.fromScale(1, 1)
	host.Visible = false
	host.Active = false
	host.ClipsDescendants = false
	host.ZIndex = 2
	host.Parent = safeRoot

	local panel = Instance.new("Frame")
	panel.Name = "OptionsPanel"
	panel.BackgroundColor3 = COLOR.Panel
	panel.BorderSizePixel = 0
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(SettingsRules.PANEL_WIDTH, SettingsRules.PANEL_HEIGHT)
	panel.Visible = false
	panel.ZIndex = 3
	panel.Parent = host
	corner(panel, 16)
	local panelStroke = Instance.new("UIStroke")
	panelStroke.Color = COLOR.TextMuted
	panelStroke.Transparency = 0.65
	panelStroke.Thickness = 1
	panelStroke.Parent = panel

	local panelScale = Instance.new("UIScale")
	panelScale.Name = "PanelScale"
	panelScale.Scale = 1
	panelScale.Parent = panel

	local title = label(
		panel,
		"Title",
		UDim2.fromOffset(48, 0),
		UDim2.fromOffset(264, SettingsRules.TITLE_HEIGHT),
		24,
		COLOR.Text,
		Enum.TextXAlignment.Center
	)
	title.Font = Enum.Font.GothamBold

	local closeButton = button(panel, "Close", UDim2.fromOffset(304, 0), UDim2.fromOffset(48, SettingsRules.TITLE_HEIGHT), COLOR.Panel)
	closeButton.BackgroundTransparency = 1
	closeButton.Font = Enum.Font.GothamBold
	closeButton.TextSize = 24
	closeButton.Text = "X"
	closeButton.ZIndex = 5

	local dailyResetTitle, dailyResetHint, dailyResetCountdown = dailyResetCard(panel)

	local tabWidth = 160
	local tabGap = 8
	local soundTab = button(
		panel,
		"SoundTab",
		UDim2.fromOffset(SettingsRules.CONTENT_X, SettingsRules.TAB_Y),
		UDim2.fromOffset(tabWidth, SettingsRules.TAB_HIT),
		COLOR.Panel
	)
	soundTab.BackgroundTransparency = 1
	soundTab.TextSize = 18
	local soundPill = Instance.new("Frame")
	soundPill.Name = "Pill"
	soundPill.BackgroundColor3 = COLOR.Active
	soundPill.BorderSizePixel = 0
	soundPill.Size = UDim2.fromOffset(tabWidth, 44)
	soundPill.Active = false
	soundPill.ZIndex = 3
	soundPill.Parent = soundTab
	corner(soundPill, 10)
	local soundLabel = label(soundPill, "Caption", UDim2.fromScale(0, 0), UDim2.fromScale(1, 1), 18, COLOR.Panel, Enum.TextXAlignment.Center)
	soundLabel.Font = Enum.Font.GothamBold
	soundLabel.ZIndex = 4

	local displayTab = button(
		panel,
		"DisplayTab",
		UDim2.fromOffset(SettingsRules.CONTENT_X + tabWidth + tabGap, SettingsRules.TAB_Y),
		UDim2.fromOffset(tabWidth, SettingsRules.TAB_HIT),
		COLOR.Panel
	)
	displayTab.BackgroundTransparency = 1
	displayTab.TextSize = 18
	local displayPill = Instance.new("Frame")
	displayPill.Name = "Pill"
	displayPill.BackgroundColor3 = COLOR.PanelInner
	displayPill.BorderSizePixel = 0
	displayPill.Size = UDim2.fromOffset(tabWidth, 44)
	displayPill.Active = false
	displayPill.ZIndex = 3
	displayPill.Parent = displayTab
	corner(displayPill, 10)
	local displayLabel = label(displayPill, "Caption", UDim2.fromScale(0, 0), UDim2.fromScale(1, 1), 18, COLOR.TextMuted, Enum.TextXAlignment.Center)
	displayLabel.Font = Enum.Font.GothamBold
	displayLabel.ZIndex = 4

	local soundPage = Instance.new("Frame")
	soundPage.Name = "SoundPage"
	soundPage.BackgroundTransparency = 1
	soundPage.Position = UDim2.fromOffset(SettingsRules.CONTENT_X, SettingsRules.PAGE_Y)
	soundPage.Size = UDim2.fromOffset(SettingsRules.CONTENT_WIDTH, SettingsRules.PAGE_HEIGHT)
	soundPage.ZIndex = 3
	soundPage.Parent = panel

	local displayPage = Instance.new("Frame")
	displayPage.Name = "DisplayPage"
	displayPage.BackgroundTransparency = 1
	displayPage.Position = UDim2.fromOffset(SettingsRules.CONTENT_X, SettingsRules.PAGE_Y)
	displayPage.Size = UDim2.fromOffset(SettingsRules.CONTENT_WIDTH, SettingsRules.PAGE_HEIGHT)
	displayPage.Visible = false
	displayPage.ZIndex = 3
	displayPage.Parent = panel

	local bgm = slider(soundPage, "BgmRow", "BGMVolume", 0, "♪")
	local sfx = slider(soundPage, "SfxRow", "SFXVolume", 84, "S")
	local damage = toggle(displayPage, "DamageRow", "ShowDamageText", 0, "*")
	local health = toggle(displayPage, "HealthRow", "ShowHealthNumbers", 56, "+")
	local effects = toggle(displayPage, "EffectsRow", "ReducedVFX", 112, "~")

	local reset = button(
		panel,
		"Reset",
		UDim2.fromOffset(SettingsRules.CONTENT_X, SettingsRules.FOOTER_Y),
		UDim2.fromOffset(104, SettingsRules.FOOTER_HEIGHT),
		COLOR.PanelInner
	)
	reset.Font = Enum.Font.GothamBold
	reset.TextSize = 16
	corner(reset, 10)

	local leave = button(
		panel,
		"Leave",
		UDim2.fromOffset(128, SettingsRules.FOOTER_Y),
		UDim2.fromOffset(96, SettingsRules.FOOTER_HEIGHT),
		COLOR.PanelInner
	)
	leave.Font = Enum.Font.GothamBold
	leave.TextSize = 16
	leave.Text = ""
	leave.Visible = false
	corner(leave, 10)
	local leaveOutline = Instance.new("UIStroke")
	leaveOutline.Name = "Outline"
	leaveOutline.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	leaveOutline.Color = COLOR.Active
	leaveOutline.Thickness = 1.5
	leaveOutline.Parent = leave
	local leaveRow = Instance.new("Frame")
	leaveRow.Name = "LabelRow"
	leaveRow.BackgroundTransparency = 1
	leaveRow.Size = UDim2.fromScale(1, 1)
	leaveRow.ZIndex = 4
	leaveRow.Active = false
	leaveRow.Parent = leave
	local leaveLayout = Instance.new("UIListLayout")
	leaveLayout.FillDirection = Enum.FillDirection.Horizontal
	leaveLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	leaveLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	leaveLayout.Padding = UDim.new(0, 6)
	leaveLayout.SortOrder = Enum.SortOrder.LayoutOrder
	leaveLayout.Parent = leaveRow
	local leaveIcon = Instance.new("ImageLabel")
	leaveIcon.Name = "Icon"
	leaveIcon.BackgroundTransparency = 1
	leaveIcon.Size = UDim2.fromOffset(20, 20)
	leaveIcon.ScaleType = Enum.ScaleType.Fit
	leaveIcon.LayoutOrder = 1
	leaveIcon.ZIndex = 5
	leaveIcon.Active = false
	leaveIcon.Parent = leaveRow
	ItemIconUtil.apply(leaveIcon, UIIconIds.Leave)
	local leaveCaption = label(leaveRow, "Caption", UDim2.fromOffset(0, 0), UDim2.fromOffset(0, 20), 16, COLOR.Text, Enum.TextXAlignment.Left)
	leaveCaption.Font = Enum.Font.GothamBold
	leaveCaption.TextWrapped = false
	leaveCaption.AutomaticSize = Enum.AutomaticSize.X
	leaveCaption.LayoutOrder = 2
	leaveCaption.ZIndex = 5
	leaveCaption.Text = "Leave"

	local status = button(
		panel,
		"Status",
		UDim2.fromOffset(128, SettingsRules.FOOTER_Y),
		UDim2.fromOffset(216, SettingsRules.FOOTER_HEIGHT),
		COLOR.Panel
	)
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.Gotham
	status.TextSize = 16
	status.TextXAlignment = Enum.TextXAlignment.Right
	status.Active = false
	status.Selectable = false

	local confirm = Instance.new("Frame")
	confirm.Name = "Confirm"
	confirm.BackgroundColor3 = COLOR.Dim
	confirm.BackgroundTransparency = 0.35
	confirm.BorderSizePixel = 0
	confirm.Size = UDim2.fromScale(1, 1)
	confirm.Visible = false
	confirm.Active = true
	confirm.ZIndex = 8
	confirm.Parent = panel

	local confirmCard = Instance.new("Frame")
	confirmCard.Name = "Card"
	confirmCard.BackgroundColor3 = COLOR.Panel
	confirmCard.BorderSizePixel = 0
	confirmCard.AnchorPoint = Vector2.new(0.5, 0.5)
	confirmCard.Position = UDim2.fromScale(0.5, 0.5)
	confirmCard.Size = UDim2.fromOffset(300, 150)
	confirmCard.ZIndex = 9
	confirmCard.Parent = confirm
	corner(confirmCard, 14)

	local confirmText = label(confirmCard, "Prompt", UDim2.fromOffset(16, 12), UDim2.fromOffset(268, 72), 18, COLOR.Text, Enum.TextXAlignment.Center)
	confirmText.ZIndex = 10

	local confirmCancel = button(confirmCard, "Cancel", UDim2.fromOffset(16, 96), UDim2.fromOffset(128, 40), COLOR.PanelInner)
	confirmCancel.Font = Enum.Font.GothamBold
	confirmCancel.ZIndex = 10
	corner(confirmCancel, 10)

	local confirmAccept = button(confirmCard, "Accept", UDim2.fromOffset(156, 96), UDim2.fromOffset(128, 40), COLOR.Active)
	confirmAccept.Font = Enum.Font.GothamBold
	confirmAccept.TextColor3 = COLOR.Panel
	confirmAccept.ZIndex = 10
	corner(confirmAccept, 10)

	local userRow = Instance.new("Frame")
	userRow.Name = "UserIdRow"
	userRow.BackgroundTransparency = 1
	userRow.BorderSizePixel = 0
	userRow.Position = UDim2.fromOffset(SettingsRules.CONTENT_X, SettingsRules.USER_ID_Y)
	userRow.Size = UDim2.fromOffset(SettingsRules.CONTENT_WIDTH, SettingsRules.USER_ID_HEIGHT)
	userRow.Active = false
	userRow.ZIndex = 4
	userRow.Parent = panel

	local userIdLabel = label(userRow, "UserIdLabel", UDim2.fromOffset(0, 0), UDim2.fromOffset(72, 46), 16, COLOR.TextMuted, Enum.TextXAlignment.Left)
	userIdLabel.Font = Enum.Font.GothamBold
	userIdLabel.TextWrapped = false
	userIdLabel.TextTruncate = Enum.TextTruncate.None
	userIdLabel.Text = "UserId:"

	local userIdBox = Instance.new("TextBox")
	userIdBox.Name = "UserId"
	userIdBox.BackgroundColor3 = COLOR.PanelInner
	userIdBox.BorderSizePixel = 0
	userIdBox.Position = UDim2.fromOffset(80, 0)
	userIdBox.Size = UDim2.fromOffset(140, 46)
	userIdBox.Font = Enum.Font.GothamMedium
	userIdBox.TextSize = 18
	userIdBox.TextScaled = false
	userIdBox.TextWrapped = false
	userIdBox.TextTruncate = Enum.TextTruncate.None
	userIdBox.TextXAlignment = Enum.TextXAlignment.Left
	userIdBox.TextYAlignment = Enum.TextYAlignment.Center
	userIdBox.TextColor3 = COLOR.Text
	userIdBox.PlaceholderText = ""
	userIdBox.Text = ""
	userIdBox.ClearTextOnFocus = false
	userIdBox.MultiLine = false
	userIdBox.TextEditable = false
	userIdBox.Selectable = true
	userIdBox.ZIndex = 5
	userIdBox.Parent = userRow
	corner(userIdBox, 8)
	local userIdPadding = Instance.new("UIPadding")
	userIdPadding.PaddingLeft = UDim.new(0, 8)
	userIdPadding.PaddingRight = UDim.new(0, 4)
	userIdPadding.Parent = userIdBox

	local copyButton = button(userRow, "Copy", UDim2.fromOffset(228, 0), UDim2.fromOffset(100, 46), COLOR.PanelInner)
	copyButton.Font = Enum.Font.GothamBold
	copyButton.TextSize = 16
	copyButton.ZIndex = 5
	corner(copyButton, 10)

	local copyHint = label(
		userRow,
		"CopyHint",
		UDim2.fromOffset(0, 46),
		UDim2.fromOffset(SettingsRules.CONTENT_WIDTH, SettingsRules.USER_ID_HINT_HEIGHT),
		13,
		COLOR.TextMuted,
		Enum.TextXAlignment.Left
	)
	copyHint.TextSize = 13
	copyHint.TextYAlignment = Enum.TextYAlignment.Top
	copyHint.Visible = false

	local copySheet = Instance.new("Frame")
	copySheet.Name = "CopySheet"
	copySheet.BackgroundColor3 = COLOR.Panel
	copySheet.BorderSizePixel = 0
	copySheet.AnchorPoint = Vector2.new(0.5, 0)
	copySheet.Position = UDim2.new(0.5, 0, 0, 8)
	copySheet.Size = UDim2.fromOffset(352, 140)
	copySheet.Visible = false
	copySheet.Active = true
	copySheet.ZIndex = 20
	copySheet.Parent = host
	corner(copySheet, 16)
	local copyStroke = Instance.new("UIStroke")
	copyStroke.Color = COLOR.TextMuted
	copyStroke.Transparency = 0.65
	copyStroke.Thickness = 1
	copyStroke.Parent = copySheet
	local copySheetScale = Instance.new("UIScale")
	copySheetScale.Name = "CopySheetScale"
	copySheetScale.Scale = 1
	copySheetScale.Parent = copySheet

	local copyDone = button(copySheet, "Done", UDim2.fromOffset(12, 86), UDim2.fromOffset(328, 44), COLOR.PanelInner)
	copyDone.Font = Enum.Font.GothamBold
	copyDone.TextSize = 16
	copyDone.ZIndex = 21
	corner(copyDone, 10)

	local gear = button(safeRoot, "OptionsButton", UDim2.fromOffset(0, 0), UDim2.fromOffset(48, 48), Color3.fromRGB(48, 38, 63))
	gear.AnchorPoint = Vector2.new(1, 0)
	gear.AutoButtonColor = true
	gear.Font = Enum.Font.GothamBold
	gear.Text = ""
	gear.ZIndex = 10
	corner(gear, 14)
	local gearStroke = Instance.new("UIStroke")
	gearStroke.Color = Color3.fromRGB(118, 91, 159)
	gearStroke.Thickness = 1.5
	gearStroke.Parent = gear
	local icon = Instance.new("ImageLabel")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Position = UDim2.fromScale(0.5, 0.5)
	icon.Size = UDim2.fromScale(0.58, 0.58)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ZIndex = 11
	icon.Parent = gear
	ItemIconUtil.apply(icon, UIIconIds.Settings)
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.AspectRatio = 1
	aspect.Parent = gear
	local gearScale = Instance.new("UIScale")
	gearScale.Name = "ButtonScale"
	gearScale.Parent = gear

	return {
		Blocker = blocker,
		Host = host,
		Panel = panel,
		PanelScale = panelScale,
		Gear = gear,
		GearScale = gearScale,
		Title = title,
		Close = closeButton,
		DailyResetTitle = dailyResetTitle,
		DailyResetHint = dailyResetHint,
		DailyResetCountdown = dailyResetCountdown,
		SoundTab = soundTab,
		DisplayTab = displayTab,
		SoundPage = soundPage,
		DisplayPage = displayPage,
		Bgm = bgm,
		Sfx = sfx,
		Damage = damage,
		Health = health,
		Effects = effects,
		Reset = reset,
		Leave = leave,
		Status = status,
		Confirm = confirm,
		ConfirmText = confirmText,
		ConfirmCancel = confirmCancel,
		ConfirmAccept = confirmAccept,
		UserIdRow = userRow,
		UserIdLabel = userIdLabel,
		UserIdBox = userIdBox,
		CopyButton = copyButton,
		CopyHint = copyHint,
		CopySheet = copySheet,
		CopySheetScale = copySheetScale,
		CopyDone = copyDone,
	}
end

return SettingsUIBuilder
