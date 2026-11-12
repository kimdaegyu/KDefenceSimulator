--!strict
--[[
	SettingsUIController (Client)
	역할: Lobby 와 Game 이 함께 쓰는 설정 버튼·설정 창.
	      전투는 계속되고, 창이 열린 동안 배치·소환·카메라 입력만 막습니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local SettingsRules = require(Shared:WaitForChild("SettingsRules"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))
local SafeHudPlacement = require(Shared:WaitForChild("Util"):WaitForChild("SafeHudPlacement"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))
local SettingsUIBuilder = require(Controllers:WaitForChild("SettingsUIBuilder"))

local COLOR = ColorConstants.Options
local OPTIONS = LocalizationKeys.UI.Options
local CLOSE_ACTION = "GhostRushSettingsClose"
local GEAR_SIZE = SafeHudPlacement.SettingsDesignSize

type Drag = {
	Kind: string,
	Input: InputObject?,
	Key: string,
	Hit: TextButton,
}

local SettingsUIController = {}

local initialized = false
local starting = false
local isOpen = false
local cornerButtonSuppressed = false
local suspended = false
local confirmOpen = false
local selectedTab = "sound"
local leaveEnabled = false
local leaving = false
local refs: SettingsUIBuilder.OptionsRefs? = nil
local dimGui: ScreenGui? = nil
local optionsGui: ScreenGui? = nil
local buttonGui: ScreenGui? = nil
local safeRoot: Frame? = nil
local drag: Drag? = nil
local clearingSelection = false
local connections: { RBXScriptConnection } = {}
local disconnectors: { () -> () } = {}
local cameraConnection: RBXScriptConnection? = nil
local statusToken = 0
local renderedStatus = ""
local dailyResetToken = 0
local dailyResetThread: thread? = nil
local copyMode = false
local copyHintToken = 0
local selectToken = 0
local lockingUserId = false
local currentLayout: SettingsRules.OptionsLayout? = nil

local function currentRefs(): SettingsUIBuilder.OptionsRefs?
	return refs
end

local function ratioFromPointer(hit: GuiObject, x: number): number
	local width = hit.AbsoluteSize.X
	if width <= 0 then
		return 0
	end
	return math.clamp((x - hit.AbsolutePosition.X) / width, 0, 1)
end

local function setTextAsync(target: TextLabel | TextButton, key: string, token: number?)
	task.spawn(function()
		local text = Localization.getTextAsync(key)
		if token ~= nil and token ~= statusToken then
			return
		end
		if target.Parent ~= nil then
			target.Text = text
		end
	end)
end

local function paintDailyReset()
	local ui = currentRefs()
	if ui == nil or ui.DailyResetCountdown.Parent == nil then
		return
	end
	ui.DailyResetCountdown.Text = TimeUtil.formatDailyResetCountdown(TimeUtil.getCurrentUnixTime())
end

local function stopDailyResetClock()
	dailyResetToken += 1
	local thread = dailyResetThread
	dailyResetThread = nil
	if thread ~= nil then
		pcall(task.cancel, thread)
	end
end

-- 창이 열려 있는 동안만 한 줄로 갱신합니다. 다시 열면 이전 갱신을 끊고 바로 최신 값을 그립니다.
local function startDailyResetClock()
	stopDailyResetClock()
	local token = dailyResetToken
	paintDailyReset()
	dailyResetThread = task.spawn(function()
		while token == dailyResetToken do
			local unix = TimeUtil.getCurrentUnixTime()
			local delaySeconds = 0.2
			if TimeUtil.isServerUnixReady(unix) then
				delaySeconds = math.max(1 - (unix % 1), 0.03)
			end
			task.wait(delaySeconds)
			if token ~= dailyResetToken then
				return
			end
			paintDailyReset()
		end
	end)
end

local refreshIdHint: () -> () = function() end

local function refreshCopy()
	local ui = currentRefs()
	if ui == nil then
		return
	end
	setTextAsync(ui.Title, OPTIONS.Title)
	setTextAsync(ui.DailyResetTitle, OPTIONS.DailyReset)
	setTextAsync(ui.DailyResetHint, OPTIONS.DailyResetIn)
	ui.Close.Text = "X"
	local soundCaption = ui.SoundTab:FindFirstChild("Pill")
	local soundLabel = if soundCaption ~= nil then soundCaption:FindFirstChild("Caption") else nil
	if soundLabel ~= nil and soundLabel:IsA("TextLabel") then
		setTextAsync(soundLabel, OPTIONS.TabSound)
	end
	local displayCaption = ui.DisplayTab:FindFirstChild("Pill")
	local displayLabel = if displayCaption ~= nil then displayCaption:FindFirstChild("Caption") else nil
	if displayLabel ~= nil and displayLabel:IsA("TextLabel") then
		setTextAsync(displayLabel, OPTIONS.TabDisplay)
	end
	for _, sliderRefs in { ui.Bgm, ui.Sfx } do
		local caption = sliderRefs.Hit.Parent and sliderRefs.Hit.Parent:FindFirstChild("Caption")
		if caption ~= nil and caption:IsA("TextLabel") then
			setTextAsync(caption, if sliderRefs.Key == "BGMVolume" then OPTIONS.Bgm else OPTIONS.Sfx)
		end
	end
	for _, toggleRefs in { ui.Damage, ui.Health, ui.Effects } do
		local caption = toggleRefs.Row:FindFirstChild("Caption")
		local hint = toggleRefs.Row:FindFirstChild("Hint")
		if caption ~= nil and caption:IsA("TextLabel") then
			local key = if toggleRefs.Key == "ShowDamageText"
				then OPTIONS.DamageText
				elseif toggleRefs.Key == "ShowHealthNumbers" then OPTIONS.HealthNumbers
				else OPTIONS.ReducedVfx
			setTextAsync(caption, key)
		end
		if hint ~= nil and hint:IsA("TextLabel") then
			setTextAsync(hint, OPTIONS.CombatHint)
		end
	end
	setTextAsync(ui.Reset, OPTIONS.Reset)
	local leaveCaption = ui.Leave:FindFirstChild("LabelRow")
	local leaveText = if leaveCaption ~= nil then leaveCaption:FindFirstChild("Caption") else nil
	if leaveText ~= nil and leaveText:IsA("TextLabel") then
		setTextAsync(leaveText, OPTIONS.Leave)
	end
	setTextAsync(ui.ConfirmText, OPTIONS.ResetPrompt)
	setTextAsync(ui.ConfirmCancel, OPTIONS.Cancel)
	setTextAsync(ui.ConfirmAccept, OPTIONS.ConfirmReset)
	setTextAsync(ui.CopyButton, OPTIONS.Copy)
	setTextAsync(ui.CopyDone, OPTIONS.Close)
	task.spawn(function()
		local text = Localization.getTextAsync(OPTIONS.UserId)
		if ui.UserIdLabel.Parent == nil then
			return
		end
		ui.UserIdLabel.Text = `{text}:`
	end)
	if copyMode then
		refreshIdHint()
	end
end

local function applySlider(sliderRefs: SettingsUIBuilder.SliderRefs, volume: number)
	local ratio = math.clamp(volume, 0, 1)
	sliderRefs.Percent.Text = `{SettingsRules.volumeToPercent(ratio)}%`
	sliderRefs.Fill.Size = UDim2.fromScale(ratio, 1)
	local trackWidth = sliderRefs.Track.Size.X.Offset
	local knobSize = sliderRefs.Knob.Size.X.Offset
	sliderRefs.Knob.Position = UDim2.new(0, SettingsRules.knobOffset(ratio, trackWidth, knobSize), 0.5, 0)
end

local function applyToggle(toggleRefs: SettingsUIBuilder.ToggleRefs, enabled: boolean)
	toggleRefs.Track.BackgroundColor3 = if enabled then COLOR.Active else COLOR.ToggleOff
	toggleRefs.Knob.Position = UDim2.fromOffset(if enabled then 26 else 2, 2)
	toggleRefs.Check.Visible = enabled
end

local function applyTab(tab: TextButton, selected: boolean)
	local pill = tab:FindFirstChild("Pill")
	local caption = if pill ~= nil then pill:FindFirstChild("Caption") else nil
	if pill ~= nil and pill:IsA("Frame") then
		pill.BackgroundColor3 = if selected then COLOR.Active else COLOR.PanelInner
	end
	if caption ~= nil and caption:IsA("TextLabel") then
		caption.TextColor3 = if selected then COLOR.Panel else COLOR.TextMuted
	end
end

local function refreshFromSettings()
	local ui = currentRefs()
	if ui == nil then
		return
	end
	local settings = SettingsController.getEffective()
	local loaded = SettingsController.isLoaded()
	applySlider(ui.Bgm, settings.BGMVolume)
	applySlider(ui.Sfx, settings.SFXVolume)
	applyToggle(ui.Damage, settings.ShowDamageText)
	applyToggle(ui.Health, settings.ShowHealthNumbers)
	applyToggle(ui.Effects, settings.ReducedVFX)
	for _, control in { ui.SoundTab, ui.DisplayTab, ui.Bgm.Hit, ui.Sfx.Hit, ui.Damage.Row, ui.Health.Row, ui.Effects.Row, ui.Reset } do
		control.Active = loaded and not confirmOpen
		control.Selectable = false
	end
	ui.Leave.Active = leaveEnabled and not confirmOpen and not leaving
	ui.Leave.Selectable = false
	local status = SettingsController.getStatus()
	local statusKey = if not loaded or status == "loading"
		then "loading"
		elseif status == "failed" then "failed"
		elseif status == "applying" then "applying"
		else "applied"
	if statusKey == renderedStatus then
		return
	end
	renderedStatus = statusKey
	statusToken += 1
	local token = statusToken
	ui.Status.Font = Enum.Font.Gotham
	ui.Status.TextColor3 = COLOR.TextMuted
	ui.Status.Active = false
	ui.Status.Selectable = false
	if statusKey == "loading" then
		setTextAsync(ui.Status, OPTIONS.Loading, token)
	elseif statusKey == "failed" then
		setTextAsync(ui.Status, OPTIONS.SyncFailed, token)
		ui.Status.TextColor3 = COLOR.Danger
		ui.Status.Active = true
		ui.Status.Selectable = false
	elseif statusKey == "applying" then
		setTextAsync(ui.Status, OPTIONS.Applying, token)
	else
		task.spawn(function()
			local text = Localization.getTextAsync(OPTIONS.Applied)
			if token ~= statusToken or ui.Status.Parent == nil then
				return
			end
			ui.Status.Text = `✓ {text}`
			ui.Status.TextColor3 = COLOR.Active
		end)
	end
end

local function showTab(tab: string)
	local ui = currentRefs()
	if ui == nil then
		return
	end
	selectedTab = tab
	-- 일일 초기화 카드는 두 페이지 밖에 있어 Sound / Display 모두에서 보입니다.
	ui.SoundPage.Visible = tab == "sound"
	ui.DisplayPage.Visible = tab == "display"
	applyTab(ui.SoundTab, tab == "sound")
	applyTab(ui.DisplayTab, tab == "display")
end

local function applyLeaveLayout()
	local ui = currentRefs()
	if ui == nil then
		return
	end
	local layout = currentLayout or SettingsRules.regularLayout()
	ui.Leave.Visible = leaveEnabled
	local footerY = layout.FooterY
	local footerH = layout.FooterHeight
	local left = layout.ContentX
	local right = layout.ContentX + layout.ContentWidth
	ui.Reset.Position = UDim2.fromOffset(left, footerY)
	ui.Reset.Size = UDim2.fromOffset(104, footerH)
	if leaveEnabled then
		ui.Leave.Position = UDim2.fromOffset(left + 112, footerY)
		ui.Leave.Size = UDim2.fromOffset(112, footerH)
		local statusX = left + 232
		ui.Status.Position = UDim2.fromOffset(statusX, footerY)
		ui.Status.Size = UDim2.fromOffset(math.max(80, right - statusX), footerH)
	else
		local statusX = left + 112
		ui.Status.Position = UDim2.fromOffset(statusX, footerY)
		ui.Status.Size = UDim2.fromOffset(math.max(80, right - statusX), footerH)
	end
end

local function leaveToLobby()
	if not leaveEnabled or leaving or confirmOpen then
		return
	end
	leaving = true
	local ui = currentRefs()
	if ui ~= nil then
		ui.Leave.Active = false
	end
	task.spawn(function()
		if not SettingsController.flushForTeleport() then
			leaving = false
			applyLeaveLayout()
			refreshFromSettings()
			warn("[SettingsUIController] 설정 동기화에 실패해 로비로 이동하지 않습니다.")
			return
		end
		require(Controllers:WaitForChild("LoadingSessionController")).requestReturnToLobby()
	end)
end

local function setConfirm(open: boolean)
	local ui = currentRefs()
	if ui == nil then
		return
	end
	confirmOpen = open
	ui.Confirm.Visible = open
	refreshFromSettings()
end

local function unbindActions()
	ContextActionService:UnbindAction(CLOSE_ACTION)
end

local function clearOptionsSelection()
	if clearingSelection then
		return
	end
	local selected = GuiService.SelectedObject
	if selected == nil then
		return
	end
	local ui = currentRefs()
	if ui ~= nil and (selected == ui.UserIdBox or selected:IsDescendantOf(ui.UserIdBox)) then
		return
	end
	local insideOptions = optionsGui ~= nil and (selected == optionsGui or selected:IsDescendantOf(optionsGui))
	local insideButton = buttonGui ~= nil and (selected == buttonGui or selected:IsDescendantOf(buttonGui))
	if not insideOptions and not insideButton then
		return
	end
	clearingSelection = true
	GuiService.SelectedObject = nil
	clearingSelection = false
end

local function bindCloseAction()
	ContextActionService:UnbindAction(CLOSE_ACTION)
	if not isOpen then
		return
	end
	ContextActionService:BindActionAtPriority(CLOSE_ACTION, function(_name, state)
		if state ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Sink
		end
		if GuiService.MenuIsOpen then
			return Enum.ContextActionResult.Pass
		end
		if confirmOpen then
			setConfirm(false)
			return Enum.ContextActionResult.Sink
		end
		SettingsUIController.close()
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.ButtonB)
end

local function endDrag(commit: boolean)
	local current = drag
	if current == nil then
		return
	end
	local previewSfx = current.Key == "SFXVolume"
	drag = nil
	if not commit then
		return
	end
	SettingsController.commitVolumes()
	if previewSfx and SettingsController.getEffective().SFXVolume > 0 then
		local soundManager = require(Controllers:WaitForChild("SoundManager"))
		soundManager.playSfx("UIClick")
	end
end

local function previewDrag(x: number)
	local current = drag
	if current == nil then
		return
	end
	SettingsController.previewVolume(current.Key, ratioFromPointer(current.Hit, x))
	refreshFromSettings()
end

local function signedInUserId(): string
	local player = Players.LocalPlayer
	if player == nil then
		return ""
	end
	return tostring(player.UserId)
end

local function useTouchCopy(): boolean
	-- GetPlatform 은 경험 스크립트에서 호출할 수 없습니다. 현재 입력이 터치일 때만 복사 시트를 씁니다.
	return UserInputService.TouchEnabled and UserInputService.PreferredInput == Enum.PreferredInput.Touch
end

local function fitUserIdTextSize(text: string, boxWidth: number): number
	local limit = math.max(boxWidth - 12, 1)
	local size = 18
	while size > 12 do
		local bounds = TextService:GetTextSize(text, size, Enum.Font.GothamMedium, Vector2.new(10000, 40))
		if bounds.X <= limit then
			return size
		end
		size -= 1
	end
	return 12
end

local function selectUserIdText(box: TextBox)
	local length = utf8.len(box.Text) or #box.Text
	if length < 1 then
		return
	end
	-- CursorPosition 을 나중에 쓰면 방금 만든 선택이 풀립니다. 끝 위치를 먼저 두고 시작을 덮습니다.
	box.CursorPosition = length + 1
	box.SelectionStart = 1
	box.CursorPosition = length + 1
	box.SelectionStart = 1
end

local function restoreUserIdText()
	local ui = currentRefs()
	if ui == nil or ui.UserIdBox:IsFocused() then
		return
	end
	local id = signedInUserId()
	if ui.UserIdBox.Text ~= id then
		ui.UserIdBox.Text = id
	end
	local boxWidth = ui.UserIdBox.Size.X.Offset
	if boxWidth > 0 then
		ui.UserIdBox.TextSize = fitUserIdTextSize(id, boxWidth)
	end
end

refreshIdHint = function()
	local ui = currentRefs()
	if ui == nil then
		return
	end
	copyHintToken += 1
	local token = copyHintToken
	local touch = useTouchCopy()
	task.spawn(function()
		local text = if touch
			then Localization.getTextAsync(OPTIONS.CopyHintTouch)
			else `{Localization.getTextAsync(OPTIONS.CopyHintWindows)} · {Localization.getTextAsync(OPTIONS.CopyHintMac)}`
		if token ~= copyHintToken or ui.CopyHint.Parent == nil then
			return
		end
		ui.CopyHint.Text = text
	end)
end

local function placeSlider(sliderRefs: SettingsUIBuilder.SliderRefs, x: number, y: number, width: number, height: number)
	local row = sliderRefs.Hit.Parent
	if row == nil or not row:IsA("Frame") then
		return
	end
	row.Position = UDim2.fromOffset(x, y)
	row.Size = UDim2.fromOffset(width, height)
	local trackWidth = math.max(48, width - 64)
	local hitHeight = math.min(48, height)
	sliderRefs.Hit.Position = UDim2.fromOffset(32, height - hitHeight)
	sliderRefs.Hit.Size = UDim2.fromOffset(trackWidth, hitHeight)
	sliderRefs.Track.Position = UDim2.fromOffset(0, math.floor((hitHeight - 8) / 2))
	sliderRefs.Track.Size = UDim2.fromOffset(trackWidth, 8)
	local captionHeight = math.max(20, height - hitHeight)
	local percentWidth = 72
	sliderRefs.Percent.Position = UDim2.fromOffset(width - percentWidth - 12, 4)
	sliderRefs.Percent.Size = UDim2.fromOffset(percentWidth, math.max(20, captionHeight - 4))
	local caption = row:FindFirstChild("Caption")
	if caption ~= nil and caption:IsA("TextLabel") then
		caption.Position = UDim2.fromOffset(40, 4)
		caption.Size = UDim2.fromOffset(math.max(40, width - percentWidth - 64), math.max(20, captionHeight - 4))
	end
end

local function placeToggle(toggleRefs: SettingsUIBuilder.ToggleRefs, x: number, y: number, width: number, height: number)
	toggleRefs.Row.Position = UDim2.fromOffset(x, y)
	toggleRefs.Row.Size = UDim2.fromOffset(width, height)
	local trackX = width - 60
	toggleRefs.Track.Position = UDim2.fromOffset(trackX, math.max(0, math.floor((height - 28) / 2)))
	local textWidth = math.max(40, trackX - 48)
	local icon = toggleRefs.Row:FindFirstChild("Icon")
	if icon ~= nil and icon:IsA("TextLabel") then
		icon.Size = UDim2.fromOffset(32, height)
	end
	local caption = toggleRefs.Row:FindFirstChild("Caption")
	local hint = toggleRefs.Row:FindFirstChild("Hint")
	local captionHeight = math.floor(height * 0.5)
	if caption ~= nil and caption:IsA("TextLabel") then
		caption.Size = UDim2.fromOffset(textWidth, captionHeight)
	end
	if hint ~= nil and hint:IsA("TextLabel") then
		hint.Position = UDim2.fromOffset(40, captionHeight)
		hint.Size = UDim2.fromOffset(textWidth, height - captionHeight)
	end
end

local function placeUserIdRow(ui: SettingsUIBuilder.OptionsRefs, layout: SettingsRules.OptionsLayout, rowWidth: number)
	local lineHeight = layout.UserHeight - layout.HintHeight
	local buttonWidth = 100
	local labelWidth = 72
	ui.UserIdRow.Size = UDim2.fromOffset(rowWidth, layout.UserHeight)
	ui.UserIdLabel.Position = UDim2.fromOffset(0, 0)
	ui.UserIdLabel.Size = UDim2.fromOffset(labelWidth, lineHeight)
	ui.CopyButton.Position = UDim2.fromOffset(rowWidth - buttonWidth, 0)
	ui.CopyButton.Size = UDim2.fromOffset(buttonWidth, lineHeight)
	local boxX = labelWidth + 8
	local boxWidth = math.max(48, rowWidth - buttonWidth - 8 - boxX)
	ui.UserIdBox.Position = UDim2.fromOffset(boxX, 0)
	ui.UserIdBox.Size = UDim2.fromOffset(boxWidth, lineHeight)
	ui.CopyHint.Position = UDim2.fromOffset(0, lineHeight)
	ui.CopyHint.Size = UDim2.fromOffset(rowWidth, layout.HintHeight)
	ui.CopyHint.TextSize = if layout.HintHeight < 24 then 12 else 13
	restoreUserIdText()
end

local function applyLayout()
	local root = safeRoot
	local ui = currentRefs()
	if root == nil or ui == nil then
		return
	end
	local width = root.AbsoluteSize.X
	local height = root.AbsoluteSize.Y
	if width < 1 or height < 1 then
		return
	end
	local layout = SettingsRules.optionsLayout(width, height)
	currentLayout = layout
	local scale = SettingsRules.fitScale(width, height, layout.PanelWidth, layout.PanelHeight)
	ui.PanelScale.Scale = scale
	-- 기어 버튼 배율은 패널과 분리합니다. 로비 HUD 배치를 바꾸지 않습니다.
	ui.GearScale.Scale = SafeHudPlacement.settingsScale(width, height)
	ui.Gear.Size = UDim2.fromOffset(GEAR_SIZE, GEAR_SIZE)
	ui.Gear.AnchorPoint = Vector2.new(1, 0)
	ui.Gear.Position = SafeHudPlacement.topRight()

	ui.Panel.AnchorPoint = Vector2.new(0.5, 0.5)
	ui.Panel.Position = UDim2.fromScale(0.5, 0.5)
	ui.Panel.Size = UDim2.fromOffset(layout.PanelWidth, layout.PanelHeight)
	ui.Title.Position = UDim2.fromOffset(48, 0)
	ui.Title.Size = UDim2.fromOffset(layout.PanelWidth - 96, layout.TitleHeight)
	ui.Title.TextSize = if layout.TitleHeight < 48 then 20 else 24
	ui.Close.Position = UDim2.fromOffset(layout.PanelWidth - 48, 0)
	ui.Close.Size = UDim2.fromOffset(48, layout.TitleHeight)

	local card = ui.DailyResetTitle.Parent
	if card ~= nil and card:IsA("Frame") then
		card.Position = UDim2.fromOffset(layout.ContentX, layout.DailyY)
		card.Size = UDim2.fromOffset(layout.ContentWidth, layout.DailyHeight)
		ui.DailyResetTitle.Position = UDim2.fromOffset(layout.DailyTitleX, 0)
		ui.DailyResetTitle.Size = UDim2.fromOffset(layout.DailyTitleWidth, layout.DailyHeight)
		ui.DailyResetTitle.TextWrapped = true
		ui.DailyResetTitle.TextSize = if layout.DailyHeight < 40 then 14 else 16
		local divider = card:FindFirstChild("Divider")
		if divider ~= nil and divider:IsA("Frame") then
			divider.Position = UDim2.new(0, layout.DailyValueX - 10, 0.5, 0)
			divider.Size = UDim2.fromOffset(1, math.max(16, layout.DailyHeight - 16))
		end
		local compactDaily = layout.DailyHeight < 40
		ui.DailyResetHint.Position = UDim2.fromOffset(layout.DailyValueX, if compactDaily then 1 else SettingsRules.DAILY_RESET_HINT_Y)
		ui.DailyResetHint.Size = UDim2.fromOffset(layout.DailyValueWidth, if compactDaily then 12 else SettingsRules.DAILY_RESET_HINT_HEIGHT)
		ui.DailyResetHint.TextSize = if compactDaily then 11 else 12
		ui.DailyResetCountdown.Position = UDim2.fromOffset(layout.DailyValueX, if compactDaily then 14 else SettingsRules.DAILY_RESET_COUNT_Y)
		ui.DailyResetCountdown.Size = UDim2.fromOffset(layout.DailyValueWidth, if compactDaily then 16 else SettingsRules.DAILY_RESET_COUNT_HEIGHT)
		ui.DailyResetCountdown.TextSize = if compactDaily then 14 else 18
	end

	local tabGap = 8
	local tabWidth = math.floor((layout.ContentWidth - tabGap) / 2)
	local pillHeight = math.min(44, layout.TabHeight)
	local function placeTab(tab: TextButton, x: number)
		tab.Position = UDim2.fromOffset(x, layout.TabY)
		tab.Size = UDim2.fromOffset(tabWidth, layout.TabHeight)
		local pill = tab:FindFirstChild("Pill")
		if pill ~= nil and pill:IsA("Frame") then
			pill.AnchorPoint = Vector2.new(0, 0.5)
			pill.Position = UDim2.new(0, 0, 0.5, 0)
			pill.Size = UDim2.fromOffset(tabWidth, pillHeight)
		end
	end
	placeTab(ui.SoundTab, layout.ContentX)
	placeTab(ui.DisplayTab, layout.ContentX + tabWidth + tabGap)

	ui.SoundPage.Position = UDim2.fromOffset(layout.ContentX, layout.PageY)
	ui.SoundPage.Size = UDim2.fromOffset(layout.ContentWidth, layout.PageHeight)
	ui.DisplayPage.Position = UDim2.fromOffset(layout.ContentX, layout.PageY)
	ui.DisplayPage.Size = UDim2.fromOffset(layout.ContentWidth, layout.PageHeight)

	local gap = layout.RowGap
	local columnWidth = if layout.Columns == 2 then math.floor((layout.ContentWidth - gap) / 2) else layout.ContentWidth
	local sliders = { ui.Bgm, ui.Sfx }
	for index, sliderRefs in sliders do
		local column = if layout.Columns == 2 then index - 1 else 0
		local line = if layout.Columns == 2 then 0 else index - 1
		placeSlider(
			sliderRefs,
			column * (columnWidth + gap),
			line * (layout.SliderRowHeight + gap),
			columnWidth,
			layout.SliderRowHeight
		)
	end
	local toggles = { ui.Damage, ui.Health, ui.Effects }
	for index, toggleRefs in toggles do
		local column = if layout.Columns == 2 then (index - 1) % 2 else 0
		local line = if layout.Columns == 2 then math.floor((index - 1) / 2) else index - 1
		placeToggle(
			toggleRefs,
			column * (columnWidth + gap),
			line * (layout.ToggleRowHeight + gap),
			columnWidth,
			layout.ToggleRowHeight
		)
	end

	applyLeaveLayout()

	local touchSheet = copyMode and useTouchCopy()
	ui.CopySheet.Visible = touchSheet
	ui.CopyHint.Visible = copyMode
	ui.Panel.Visible = isOpen and not touchSheet
	ui.Host.Visible = isOpen
	if touchSheet then
		local pad = 12
		local sheetWidth = layout.ContentWidth + pad * 2
		local sheetHeight = layout.UserHeight + pad + 52
		if ui.UserIdRow.Parent ~= ui.CopySheet then
			ui.UserIdRow.Parent = ui.CopySheet
		end
		ui.UserIdRow.Position = UDim2.fromOffset(pad, pad)
		placeUserIdRow(ui, layout, layout.ContentWidth)
		ui.CopySheet.Size = UDim2.fromOffset(sheetWidth, sheetHeight)
		ui.CopyDone.Position = UDim2.fromOffset(pad, layout.UserHeight + pad)
		ui.CopyDone.Size = UDim2.fromOffset(layout.ContentWidth, 44)
		ui.CopySheet.AnchorPoint = Vector2.new(0.5, 0)
		ui.CopySheet.Position = UDim2.new(0.5, 0, 0, 8)
		-- 키보드 높이는 스크립트에서 읽을 수 없어, 시트는 안전 영역 위쪽 절반 안에 맞춥니다.
		local topBand = math.max(height * 0.5, 1)
		local widthRoom = math.max(width - SettingsRules.SAFE_GUTTER, 1)
		ui.CopySheetScale.Scale = math.min(scale, widthRoom / sheetWidth, topBand / sheetHeight)
	else
		if ui.UserIdRow.Parent ~= ui.Panel then
			ui.UserIdRow.Parent = ui.Panel
		end
		ui.UserIdRow.Position = UDim2.fromOffset(layout.ContentX, layout.UserY)
		placeUserIdRow(ui, layout, layout.ContentWidth)
		ui.CopySheetScale.Scale = 1
	end

	local settings = SettingsController.getEffective()
	applySlider(ui.Bgm, settings.BGMVolume)
	applySlider(ui.Sfx, settings.SFXVolume)
end

local function releaseGameplayPointer()
	local camera = Controllers:FindFirstChild("CameraController")
	if camera ~= nil and camera:IsA("ModuleScript") then
		require(camera).releasePointer()
	end
	local placement = Controllers:FindFirstChild("PlacementController")
	if placement ~= nil and placement:IsA("ModuleScript") then
		require(placement).cancelPlacement()
	end
end

local function endIdCopy()
	local ui = currentRefs()
	copyMode = false
	copyHintToken += 1
	selectToken += 1
	if ui == nil then
		return
	end
	if ui.UserIdBox:IsFocused() then
		ui.UserIdBox:ReleaseFocus()
	end
	ui.UserIdBox.TextEditable = false
	ui.CopyHint.Text = ""
	-- 복사 시트에 올려 둔 (12, 12) 좌표가 패널에 남으면 Copy 가 제목 옆으로 올라갑니다.
	applyLayout()
	restoreUserIdText()
end

local function focusAndSelectUserId(token: number)
	if token ~= selectToken or not copyMode then
		return
	end
	local ui = currentRefs()
	if ui == nil or ui.UserIdBox.Parent == nil then
		return
	end
	local box = ui.UserIdBox
	-- 안드로이드는 TextEditable 이 꺼져 있으면 CaptureFocus 와 선택 범위를 무시합니다.
	box.TextEditable = true
	local id = signedInUserId()
	if box.Text ~= id then
		lockingUserId = true
		box.Text = id
		lockingUserId = false
	end
	if not box:IsFocused() then
		box:CaptureFocus()
	end
	selectUserIdText(box)
end

local function beginIdCopy()
	local ui = currentRefs()
	if ui == nil or not isOpen or confirmOpen or copyMode then
		return
	end
	copyMode = true
	selectToken += 1
	local token = selectToken
	ui.UserIdBox.TextEditable = true
	restoreUserIdText()
	ui.CopyHint.Visible = true
	refreshIdHint()
	applyLayout()
	local function attempt()
		focusAndSelectUserId(token)
	end
	task.defer(attempt)
	-- 키보드가 올라오며 선택을 지우는 기기가 있어 포커스 이후에도 다시 선택합니다.
	task.delay(0.15, attempt)
	task.delay(0.4, attempt)
end

local function setOpen(open: boolean)
	local ui = currentRefs()
	if ui == nil then
		return
	end
	if open and (suspended or isOpen) then
		if open and isOpen then
			setOpen(false)
		end
		return
	end
	if not open and not isOpen then
		return
	end
	if not open then
		endDrag(true)
		SettingsController.commitVolumes()
	end
	isOpen = open
	SettingsController.setModalOpen(open)
	ui.Blocker.Visible = open
	ui.Host.Visible = open
	ui.Panel.Visible = open
	if not open then
		endIdCopy()
	end
	if dimGui ~= nil then
		dimGui.Enabled = open
	end
	if open then
		showTab(selectedTab)
		refreshCopy()
		refreshFromSettings()
		applyLayout()
		bindCloseAction()
		releaseGameplayPointer()
		-- 선택 테두리를 만들지 않고, 열려 있던 게임 UI 선택도 남기지 않습니다.
		clearingSelection = true
		GuiService.SelectedObject = nil
		clearingSelection = false
		startDailyResetClock()
	else
		stopDailyResetClock()
		setConfirm(false)
		unbindActions()
		clearOptionsSelection()
	end
end

function SettingsUIController.setLeaveEnabled(enabled: boolean)
	leaveEnabled = enabled
	applyLeaveLayout()
	refreshFromSettings()
end

function SettingsUIController.close()
	setOpen(false)
end

function SettingsUIController.toggle()
	if suspended then
		return
	end

	setOpen(not isOpen)
end

function SettingsUIController.setCornerButtonVisible(visible: boolean)
	cornerButtonSuppressed = not visible
	if buttonGui ~= nil then
		buttonGui.Enabled = visible
	end
end

function SettingsUIController.suspendForResult()
	suspended = true
	setOpen(false)
	local ui = currentRefs()
	if ui ~= nil then
		ui.Gear.Visible = false
	end
end

function SettingsUIController.resumeAfterResult()
	suspended = false
	local ui = currentRefs()
	if ui ~= nil and not cornerButtonSuppressed then
		ui.Gear.Visible = true
	end
end

local function watchCamera()
	if cameraConnection ~= nil then
		cameraConnection:Disconnect()
		cameraConnection = nil
	end
	local camera = Workspace.CurrentCamera
	if camera == nil then
		return
	end
	cameraConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
		endDrag(true)
		applyLayout()
	end)
end

function SettingsUIController.destroy()
	if not initialized then
		return
	end
	initialized = false
	starting = false
	isOpen = false
	stopDailyResetClock()
	endDrag(true)
	endIdCopy()
	unbindActions()
	SettingsController.setModalOpen(false)
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
	for _, disconnect in disconnectors do
		disconnect()
	end
	table.clear(disconnectors)
	if cameraConnection ~= nil then
		cameraConnection:Disconnect()
		cameraConnection = nil
	end
	if dimGui ~= nil then
		dimGui:Destroy()
		dimGui = nil
	end
	if optionsGui ~= nil then
		optionsGui:Destroy()
		optionsGui = nil
	end
	if buttonGui ~= nil then
		buttonGui:Destroy()
		buttonGui = nil
	end
	safeRoot = nil
	refs = nil
	isOpen = false
end

function SettingsUIController.init()
	if initialized or starting then
		return
	end
	starting = true
	local player = Players.LocalPlayer
	if player == nil then
		starting = false
		return
	end
	local playerGui = player:FindFirstChildOfClass("PlayerGui") or player:WaitForChild("PlayerGui")
	if not playerGui:IsA("PlayerGui") then
		starting = false
		return
	end
	initialized = true

	local dim = Instance.new("ScreenGui")
	dim.Name = "OptionsDimGui"
	dim.ResetOnSpawn = false
	dim.IgnoreGuiInset = true
	dim.ScreenInsets = Enum.ScreenInsets.None
	dim.DisplayOrder = 45
	dim.Enabled = false
	dim.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local dimFrame = Instance.new("Frame")
	dimFrame.Name = "Dim"
	dimFrame.BackgroundColor3 = COLOR.Dim
	dimFrame.BackgroundTransparency = 0.45
	dimFrame.BorderSizePixel = 0
	dimFrame.Size = UDim2.fromScale(1, 1)
	dimFrame.Active = false
	dimFrame.Parent = dim
	dim.Parent = playerGui
	dimGui = dim

	local gui = Instance.new("ScreenGui")
	gui.Name = "OptionsGui"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.DisplayOrder = 46
	gui.Enabled = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local root = Instance.new("Frame")
	root.Name = "SafeRoot"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	root.Active = false
	root.Parent = gui
	gui.Parent = playerGui
	optionsGui = gui
	safeRoot = root

	local cornerGui = Instance.new("ScreenGui")
	cornerGui.Name = "OptionsButtonGui"
	cornerGui.ResetOnSpawn = false
	cornerGui.ClipToDeviceSafeArea = true
	cornerGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	cornerGui.DisplayOrder = 47
	cornerGui.Enabled = true
	cornerGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local cornerRoot = Instance.new("Frame")
	cornerRoot.Name = "CornerRoot"
	cornerRoot.BackgroundTransparency = 1
	cornerRoot.Size = UDim2.fromScale(1, 1)
	cornerRoot.Active = false
	cornerRoot.Parent = cornerGui
	cornerGui.Parent = playerGui
	buttonGui = cornerGui

	local built = SettingsUIBuilder.build(root)
	built.Gear.Parent = cornerRoot
	refs = built
	applyLeaveLayout()
	showTab(selectedTab)
	refreshCopy()
	refreshFromSettings()
	applyLayout()
	task.defer(applyLayout)

	local function bind(connection: RBXScriptConnection)
		table.insert(connections, connection)
	end

	bind(player:GetPropertyChangedSignal("LocaleId"):Connect(function()
		Localization.invalidate(player)
		refreshCopy()
	end))
	bind(built.Gear.Activated:Connect(function()
		if suspended then
			return
		end
		setOpen(not isOpen)
	end))
	bind(built.Close.Activated:Connect(function()
		SettingsUIController.close()
	end))
	bind(built.CopyButton.Activated:Connect(function()
		beginIdCopy()
	end))
	bind(built.CopyDone.Activated:Connect(function()
		endIdCopy()
	end))
	bind(built.UserIdBox.Focused:Connect(function()
		if not copyMode then
			built.UserIdBox.TextEditable = false
			return
		end
		selectUserIdText(built.UserIdBox)
	end))
	bind(built.UserIdBox:GetPropertyChangedSignal("Text"):Connect(function()
		if lockingUserId then
			return
		end
		local id = signedInUserId()
		local box = built.UserIdBox
		if box.Text == id then
			return
		end
		lockingUserId = true
		box.Text = id
		lockingUserId = false
		if copyMode then
			selectUserIdText(box)
		end
	end))
	bind(built.UserIdBox.FocusLost:Connect(function()
		-- 터치 복사 메뉴가 뜨는 동안에는 선택과 시트를 유지합니다. 닫기는 Done 이나 설정 창 닫기가 담당합니다.
		if useTouchCopy() then
			return
		end
		if copyMode then
			endIdCopy()
		else
			restoreUserIdText()
		end
	end))
	bind(UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(function()
		if not copyMode then
			return
		end
		refreshIdHint()
		applyLayout()
	end))
	bind(built.Blocker.Activated:Connect(function() end))
	bind(built.SoundTab.Activated:Connect(function()
		if SettingsController.isLoaded() then
			showTab("sound")
		end
	end))
	bind(built.DisplayTab.Activated:Connect(function()
		if SettingsController.isLoaded() then
			showTab("display")
		end
	end))
	bind(built.Reset.Activated:Connect(function()
		if SettingsController.isLoaded() then
			setConfirm(true)
		end
	end))
	bind(built.Leave.Activated:Connect(leaveToLobby))
	bind(built.ConfirmCancel.Activated:Connect(function()
		setConfirm(false)
	end))
	bind(built.ConfirmAccept.Activated:Connect(function()
		setConfirm(false)
		SettingsController.restoreDefaults()
	end))
	bind(built.Status.Activated:Connect(function()
		if SettingsController.getStatus() == "failed" then
			SettingsController.retry()
		end
	end))

	local function bindToggle(toggleRefs: SettingsUIBuilder.ToggleRefs)
		bind(toggleRefs.Row.Activated:Connect(function()
			if not SettingsController.isLoaded() or confirmOpen then
				return
			end
			local settings = SettingsController.getEffective()
			local current = if toggleRefs.Key == "ShowDamageText"
				then settings.ShowDamageText
				elseif toggleRefs.Key == "ShowHealthNumbers" then settings.ShowHealthNumbers
				else settings.ReducedVFX
			SettingsController.setBoolean(toggleRefs.Key, not current)
		end))
	end
	bindToggle(built.Damage)
	bindToggle(built.Health)
	bindToggle(built.Effects)

	local function beginSlider(sliderRefs: SettingsUIBuilder.SliderRefs, input: InputObject)
		if drag ~= nil or not SettingsController.isLoaded() or confirmOpen or not isOpen then
			return
		end
		if input.UserInputType ~= Enum.UserInputType.MouseButton1 and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		drag = {
			Kind = if input.UserInputType == Enum.UserInputType.Touch then "touch" else "mouse",
			Input = input,
			Key = sliderRefs.Key,
			Hit = sliderRefs.Hit,
		}
		previewDrag(input.Position.X)
	end
	bind(built.Bgm.Hit.InputBegan:Connect(function(input)
		beginSlider(built.Bgm, input)
	end))
	bind(built.Sfx.Hit.InputBegan:Connect(function(input)
		beginSlider(built.Sfx, input)
	end))

	bind(UserInputService.InputChanged:Connect(function(input)
		local current = drag
		if current == nil then
			return
		end
		if current.Kind == "touch" and input == current.Input then
			previewDrag(input.Position.X)
		elseif current.Kind == "mouse" and input.UserInputType == Enum.UserInputType.MouseMovement then
			previewDrag(input.Position.X)
		end
	end))
	bind(UserInputService.InputEnded:Connect(function(input)
		local current = drag
		if current == nil then
			return
		end
		if current.Kind == "touch" and input == current.Input then
			endDrag(true)
		elseif current.Kind == "mouse" and input.UserInputType == Enum.UserInputType.MouseButton1 then
			endDrag(true)
		end
	end))
	bind(UserInputService.WindowFocusReleased:Connect(function()
		endDrag(true)
	end))
	bind(root:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		endDrag(true)
		applyLayout()
	end))
	bind(cornerRoot:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		applyLayout()
	end))
	bind(Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		endDrag(true)
		watchCamera()
		applyLayout()
	end))
	bind(GuiService:GetPropertyChangedSignal("SelectedObject"):Connect(clearOptionsSelection))
	bind(GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(function()
		applyLayout()
	end))
	watchCamera()

	table.insert(disconnectors, SettingsController.onEffectiveChanged(function()
		refreshFromSettings()
	end))
	table.insert(disconnectors, SettingsController.onStatusChanged(function()
		refreshFromSettings()
	end))
end

return SettingsUIController
