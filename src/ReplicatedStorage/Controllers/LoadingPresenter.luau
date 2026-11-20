--!strict
--[[
	LoadingPresenter (Client)
	역할: 로딩 화면, 상태 문구, 페이드, 실패 안내, 입력 잠금을 한 화면에서 다룹니다.
	이미지 ID가 없거나 다운로드에 실패해도 단색 배경과 문구는 바로 보입니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local LoadingArt = require(Shared:WaitForChild("LoadingArt"))
local LoadingInputLock = require(Shared:WaitForChild("LoadingInputLock"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))

local SCREEN_NAME = "LoadingScreen"
local SINK_ACTION = "LoadingInputSink"
local BACKGROUND_COLOR = Color3.fromRGB(18, 16, 36)
local TEXT_COLOR = Color3.fromRGB(244, 240, 255)
local PANEL_COLOR = Color3.fromRGB(36, 28, 58)
local BUTTON_COLOR = Color3.fromRGB(92, 64, 148)

local SINK_INPUTS = {
	Enum.KeyCode.W,
	Enum.KeyCode.A,
	Enum.KeyCode.S,
	Enum.KeyCode.D,
	Enum.KeyCode.Space,
	Enum.KeyCode.LeftShift,
	Enum.KeyCode.RightShift,
	Enum.KeyCode.Q,
	Enum.KeyCode.E,
	Enum.KeyCode.R,
	Enum.KeyCode.T,
	Enum.KeyCode.Y,
	Enum.KeyCode.F,
	Enum.KeyCode.One,
	Enum.KeyCode.Two,
	Enum.KeyCode.Three,
	Enum.KeyCode.Four,
	Enum.KeyCode.Up,
	Enum.KeyCode.Down,
	Enum.KeyCode.Left,
	Enum.KeyCode.Right,
	Enum.KeyCode.ButtonA,
	Enum.KeyCode.ButtonB,
	Enum.KeyCode.ButtonX,
	Enum.KeyCode.ButtonY,
	Enum.KeyCode.ButtonL1,
	Enum.KeyCode.ButtonR1,
	Enum.KeyCode.ButtonL2,
	Enum.KeyCode.ButtonR2,
	Enum.KeyCode.ButtonL3,
	Enum.KeyCode.ButtonR3,
	Enum.KeyCode.Thumbstick1,
	Enum.KeyCode.Thumbstick2,
	Enum.KeyCode.DPadUp,
	Enum.KeyCode.DPadDown,
	Enum.KeyCode.DPadLeft,
	Enum.KeyCode.DPadRight,
	Enum.UserInputType.MouseButton1,
	Enum.UserInputType.MouseButton2,
	Enum.UserInputType.Touch,
}

type FailOptions = {
	CanRetry: boolean,
	CanReturnLobby: boolean,
	OnRetry: (() -> ())?,
	OnReturnLobby: (() -> ())?,
}

local LoadingPresenter = {}

local screen: ScreenGui? = nil
local statusLabel: TextLabel? = nil
local logoLabel: ImageLabel? = nil
local failurePanel: Frame? = nil
local retryButton: TextButton? = nil
local lobbyButton: TextButton? = nil
local failureMessage: TextLabel? = nil
local failureCode: TextLabel? = nil
local phrase = LoadingPolicy.FallbackText.LobbyPreparing
local phaseName = LoadingPolicy.Phase.LobbyPreparing
local backgroundOverride: string? = nil
local showGeneration = 0
local fadeStarted = false
local dotsRunning = false
local sinkBound = false
local controlsDisabled = false
local layoutConnection: RBXScriptConnection? = nil
local viewportConnections: { RBXScriptConnection } = {}
local retryConnection: RBXScriptConnection? = nil
local lobbyConnection: RBXScriptConnection? = nil

local function assetUri(value: string): string
	if value == "" then
		return ""
	end
	if string.find(value, "://", 1, true) ~= nil then
		return value
	end
	return `rbxassetid://{value}`
end

local function localized(key: string?, fallback: string, args: { [string]: string }?): string
	if key == nil then
		return fallback
	end
	local ok, text = pcall(function()
		return Localization.getTextAsync(key, Players.LocalPlayer, args)
	end)
	if not ok or typeof(text) ~= "string" or text == "" or text == key then
		return fallback
	end
	return text
end

local function phaseKey(phase: string): string?
	local ui = (LocalizationKeys :: any).UI
	local loading = if typeof(ui) == "table" then ui.Loading else nil
	if typeof(loading) ~= "table" then
		return nil
	end
	local key = loading[phase]
	if typeof(key) ~= "string" then
		return nil
	end
	return key
end

local function setPhrase(phase: string)
	phaseName = phase
	local fallback = LoadingPolicy.FallbackText[phase] or LoadingPolicy.FallbackText.LobbyPreparing
	phrase = fallback
	local label = statusLabel
	if label ~= nil then
		label.Text = phrase
	end
	local requested = phase
	task.spawn(function()
		local text = localized(phaseKey(requested), fallback)
		if phaseName ~= requested or fadeStarted then
			return
		end
		phrase = text
		local currentLabel = statusLabel
		if currentLabel ~= nil then
			currentLabel.Text = phrase
		end
	end)
end

local function playerModuleControls(): any
	local player = Players.LocalPlayer
	local scripts = player:FindFirstChild("PlayerScripts")
	if scripts == nil then
		return nil
	end
	local moduleScript = scripts:FindFirstChild("PlayerModule")
	if moduleScript == nil or not moduleScript:IsA("ModuleScript") then
		return nil
	end
	local ok, playerModule = pcall(require, moduleScript)
	if not ok or typeof(playerModule) ~= "table" or (playerModule :: any).GetControls == nil then
		return nil
	end
	return (playerModule :: any):GetControls()
end

local function setControlsEnabled(enabled: boolean)
	local controls = playerModuleControls()
	if controls == nil then
		if not enabled then
			task.spawn(function()
				local player = Players.LocalPlayer
				local scripts = player:WaitForChild("PlayerScripts", 5)
				if scripts == nil or not LoadingInputLock.isLocked() then
					return
				end
				local moduleScript = scripts:FindFirstChild("PlayerModule")
				if moduleScript == nil or not moduleScript:IsA("ModuleScript") then
					return
				end
				local ok, playerModule = pcall(require, moduleScript)
				if not ok or typeof(playerModule) ~= "table" or (playerModule :: any).GetControls == nil then
					return
				end
				if not LoadingInputLock.isLocked() then
					return
				end
				local lateControls = (playerModule :: any):GetControls()
				lateControls:Disable()
				controlsDisabled = true
			end)
		end
		return
	end
	if enabled then
		controls:Enable()
		controlsDisabled = false
	else
		controls:Disable()
		controlsDisabled = true
	end
end

local function bindSink()
	if sinkBound then
		return
	end
	sinkBound = true
	local ok, err = pcall(function()
		ContextActionService:BindActionAtPriority(
			SINK_ACTION,
			function()
				return Enum.ContextActionResult.Sink
			end,
			false,
			Enum.ContextActionPriority.High.Value + 1000,
			table.unpack(SINK_INPUTS)
		)
	end)
	if not ok then
		sinkBound = false
		warn(`[LoadingPresenter] 입력 잠금 연결에 실패했습니다: {err}`)
	end
end

local function unbindSink()
	if not sinkBound then
		return
	end
	sinkBound = false
	ContextActionService:UnbindAction(SINK_ACTION)
end

local function lockInput()
	LoadingInputLock.setLocked(true)
	bindSink()
	setControlsEnabled(false)
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
end

local function unlockInput()
	LoadingInputLock.setLocked(false)
	unbindSink()
	pcall(function()
		ContextActionService:UnbindAction("LoadingBootstrapSink")
	end)
	if controlsDisabled then
		setControlsEnabled(true)
	end
end

local function safeRect(): (Vector2, Vector2)
	local camera = Workspace.CurrentCamera
	local viewport = if camera ~= nil then camera.ViewportSize else Vector2.new(1280, 720)
	local inset = GuiService:GetGuiInset()
	local topLeft = Vector2.new(math.max(12, inset.X), math.max(12, inset.Y))
	local size = Vector2.new(
		math.max(0, viewport.X - topLeft.X - math.max(12, inset.X)),
		math.max(0, viewport.Y - topLeft.Y - math.max(12, inset.Y))
	)
	return topLeft, size
end

local function layout()
	local current = screen
	local status = statusLabel
	local logo = logoLabel
	if current == nil or status == nil or logo == nil then
		return
	end
	local origin, size = safeRect()
	local compact = size.Y < 640 or size.X < 700
	status.TextSize = if compact then 16 else 22
	status.Position = UDim2.fromOffset(origin.X + size.X * 0.5, origin.Y + size.Y - (if compact then 18 else 28))
	status.Size = UDim2.fromOffset(math.max(120, size.X - 24), if compact then 28 else 36)

	local panel = failurePanel
	local failed = panel ~= nil and panel.Visible
	status.Visible = not failed
	local host = if panel ~= nil then panel.Parent else nil
	if host ~= nil and host:IsA("GuiObject") then
		host.ZIndex = if failed then 6 else 2
	end
	logo.ZIndex = 3

	if failed and panel ~= nil then
		local panelWidth = math.min(size.X - 24, if compact then 420 else 480)
		local panelHeight = math.min(if compact then 248 else 268, math.max(180, size.Y - 24))
		local bottom = origin.Y + size.Y - 12
		panel.AnchorPoint = Vector2.new(0.5, 1)
		panel.Size = UDim2.fromOffset(panelWidth, panelHeight)
		panel.Position = UDim2.fromOffset(origin.X + size.X * 0.5, bottom)
		local available = math.max(48, bottom - panelHeight - origin.Y - 16)
		local height = math.min(available * 0.72, if compact then 96 else 140)
		local width = math.min(height * 2, size.X - 32)
		height = width / 2
		logo.Size = UDim2.fromOffset(width, height)
		logo.Position = UDim2.fromOffset(origin.X + size.X * 0.5, origin.Y + 12 + height * 0.5)
		return
	end

	local maxWidth = math.min(size.X * 0.72, 560)
	local maxHeight = math.min(size.Y * 0.34, 280)
	local width = maxWidth
	local height = width / 2
	if height > maxHeight then
		height = maxHeight
		width = height * 2
	end
	logo.Size = UDim2.fromOffset(width, height)
	logo.Position = UDim2.fromOffset(origin.X + size.X * 0.5, origin.Y + size.Y * 0.42)
	if panel ~= nil then
		local panelWidth = math.min(size.X - 24, if compact then 360 else 460)
		local panelHeight = if compact then 220 else 250
		panel.AnchorPoint = Vector2.new(0.5, 0.5)
		panel.Size = UDim2.fromOffset(panelWidth, panelHeight)
		panel.Position = UDim2.fromOffset(origin.X + size.X * 0.5, origin.Y + size.Y * 0.62)
	end
end

local function watchLayout(current: ScreenGui)
	if layoutConnection ~= nil then
		layoutConnection:Disconnect()
		layoutConnection = nil
	end
	for _, connection in viewportConnections do
		connection:Disconnect()
	end
	table.clear(viewportConnections)

	layoutConnection = current:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
	local function bindCamera(camera: Camera)
		table.insert(viewportConnections, camera:GetPropertyChangedSignal("ViewportSize"):Connect(layout))
	end
	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		bindCamera(camera)
	end
	table.insert(viewportConnections, Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		local nextCamera = Workspace.CurrentCamera
		if nextCamera ~= nil then
			bindCamera(nextCamera)
		end
		layout()
	end))
end

local function ensureDots()
	if dotsRunning then
		return
	end
	dotsRunning = true
	task.spawn(function()
		local step = 0
		while dotsRunning do
			step += 1
			local label = statusLabel
			local current = screen
			if label ~= nil and current ~= nil and current.Enabled and not fadeStarted then
				label.Text = phrase .. string.rep(".", (step % 3) + 1)
			end
			task.wait(Constants.Loading.StatusDotIntervalSeconds)
		end
	end)
end

local function applyArt(backgroundArt: ImageLabel, logo: ImageLabel)
	local backgroundUri = assetUri(backgroundOverride or LoadingArt.getBackgroundImage())
	local logoUri = assetUri(LoadingArt.LogoImage)
	backgroundArt.Image = backgroundUri
	backgroundArt.ScaleType = Enum.ScaleType.Crop
	logo.Image = logoUri
	logo.ScaleType = Enum.ScaleType.Fit
	logo.Visible = logoUri ~= ""
	local ratio = logo:FindFirstChild("LogoAspect")
	if ratio == nil then
		local created = Instance.new("UIAspectRatioConstraint")
		created.Name = "LogoAspect"
		created.AspectRatio = 2
		created.Parent = logo
	end
end

local function makeButton(name: string, parent: Instance): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.AutoLocalize = false
	button.Size = UDim2.new(0.5, -8, 0, 40)
	button.BackgroundColor3 = BUTTON_COLOR
	button.TextColor3 = TEXT_COLOR
	button.Font = Enum.Font.GothamBold
	button.TextSize = 16
	button.AutoButtonColor = true
	button.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = button
	return button
end

local function ensureFailure(parent: Instance)
	if failurePanel ~= nil and failurePanel.Parent == parent then
		return
	end
	local panel = Instance.new("Frame")
	panel.Name = "Failure"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.BackgroundColor3 = PANEL_COLOR
	panel.Visible = false
	panel.ZIndex = 5
	panel.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 16)
	corner.Parent = panel

	local message = Instance.new("TextLabel")
	message.Name = "Message"
	message.AutoLocalize = false
	message.BackgroundTransparency = 1
	message.Position = UDim2.fromOffset(16, 16)
	message.Size = UDim2.new(1, -32, 0, 72)
	message.Font = Enum.Font.GothamMedium
	message.TextSize = 18
	message.TextColor3 = TEXT_COLOR
	message.TextWrapped = true
	message.Text = LoadingPolicy.FallbackText.Failed
	message.ZIndex = 6
	message.Parent = panel

	local code = Instance.new("TextLabel")
	code.Name = "Code"
	code.AutoLocalize = false
	code.BackgroundTransparency = 1
	code.Position = UDim2.fromOffset(16, 96)
	code.Size = UDim2.new(1, -32, 0, 24)
	code.Font = Enum.Font.Gotham
	code.TextSize = 14
	code.TextColor3 = Color3.fromRGB(196, 186, 214)
	code.Text = ""
	code.ZIndex = 6
	code.Parent = panel

	local row = Instance.new("Frame")
	row.Name = "Buttons"
	row.BackgroundTransparency = 1
	row.AnchorPoint = Vector2.new(0.5, 1)
	row.Position = UDim2.new(0.5, 0, 1, -16)
	row.Size = UDim2.new(1, -32, 0, 40)
	row.ZIndex = 6
	row.Parent = panel
	local layoutRow = Instance.new("UIListLayout")
	layoutRow.FillDirection = Enum.FillDirection.Horizontal
	layoutRow.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layoutRow.Padding = UDim.new(0, 8)
	layoutRow.Parent = row

	failurePanel = panel
	failureMessage = message
	failureCode = code
	retryButton = makeButton("Retry", row)
	lobbyButton = makeButton("ReturnLobby", row)
end

local function findScreen(): ScreenGui?
	local player = Players.LocalPlayer
	local playerGui = player:FindFirstChild("PlayerGui")
	if playerGui == nil then
		playerGui = player:WaitForChild("PlayerGui")
	end
	local found = playerGui:FindFirstChild(SCREEN_NAME)
	if found ~= nil and found:IsA("ScreenGui") then
		return found
	end
	return nil
end

local function buildScreen(): ScreenGui
	local found = findScreen()
	if found ~= nil then
		screen = found
	else
		local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
		local created = Instance.new("ScreenGui")
		created.Name = SCREEN_NAME
		created.Parent = playerGui
		screen = created
	end

	local current = screen :: ScreenGui
	current.ResetOnSpawn = false
	current.IgnoreGuiInset = true
	current.ClipToDeviceSafeArea = false
	current.DisplayOrder = 100000
	current.Enabled = true
	current.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	current:SetAttribute("PresenterOwned", true)

	local background = current:FindFirstChild("Background")
	if background == nil or not background:IsA("Frame") then
		local created = Instance.new("Frame")
		created.Name = "Background"
		created.Parent = current
		background = created
	end
	background.BackgroundColor3 = BACKGROUND_COLOR
	background.BorderSizePixel = 0
	background.Size = UDim2.fromScale(1, 1)
	background.BackgroundTransparency = 0

	local art = background:FindFirstChild("BackgroundArt")
	if art == nil or not art:IsA("ImageLabel") then
		local created = Instance.new("ImageLabel")
		created.Name = "BackgroundArt"
		created.BackgroundTransparency = 1
		created.Size = UDim2.fromScale(1, 1)
		created.Parent = background
		art = created
	end

	local sink = current:FindFirstChild("InputSink")
	if sink == nil or not sink:IsA("TextButton") then
		local created = Instance.new("TextButton")
		created.Name = "InputSink"
		created.Parent = current
		sink = created
	end
	sink.AutoLocalize = false
	sink.Size = UDim2.fromScale(1, 1)
	sink.BackgroundTransparency = 1
	sink.Text = ""
	sink.Modal = true
	sink.Active = true
	sink.Selectable = false
	sink.AutoButtonColor = false
	sink.ZIndex = 2

	local logo = current:FindFirstChild("Logo")
	if logo == nil or not logo:IsA("ImageLabel") then
		local created = Instance.new("ImageLabel")
		created.Name = "Logo"
		created.BackgroundTransparency = 1
		created.AnchorPoint = Vector2.new(0.5, 0.5)
		created.Parent = current
		logo = created
	end
	logo.ZIndex = 3
	logoLabel = logo

	local status = current:FindFirstChild("Status")
	if status == nil or not status:IsA("TextLabel") then
		local created = Instance.new("TextLabel")
		created.Name = "Status"
		created.Parent = current
		status = created
	end
	status.AutoLocalize = false
	status.AnchorPoint = Vector2.new(0.5, 1)
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.GothamMedium
	status.TextColor3 = TEXT_COLOR
	status.TextStrokeTransparency = 0.6
	status.TextXAlignment = Enum.TextXAlignment.Center
	status.ZIndex = 4
	statusLabel = status

	applyArt(art :: ImageLabel, logo :: ImageLabel)
	ensureFailure(sink :: TextButton)
	watchLayout(current)
	layout()
	ensureDots()
	return current
end

local function hideFailure()
	if failurePanel ~= nil then
		failurePanel.Visible = false
	end
	if retryConnection ~= nil then
		retryConnection:Disconnect()
		retryConnection = nil
	end
	if lobbyConnection ~= nil then
		lobbyConnection:Disconnect()
		lobbyConnection = nil
	end
end

Localization.onChanged(function()
	if screen ~= nil and screen.Enabled then
		setPhrase(phaseName)
	end
end)

function LoadingPresenter.show(phase: string, backgroundAssetId: string?)
	showGeneration += 1
	fadeStarted = false
	backgroundOverride = backgroundAssetId
	local current = buildScreen()
	current.Enabled = true
	local background = current:FindFirstChild("Background")
	if background ~= nil and background:IsA("Frame") then
		background.BackgroundTransparency = 0
	end
	if statusLabel ~= nil then
		statusLabel.TextTransparency = 0
	end
	if logoLabel ~= nil then
		logoLabel.ImageTransparency = 0
	end
	hideFailure()
	setPhrase(phase)
	lockInput()
	layout()
end

function LoadingPresenter.setPhase(phase: string)
	if screen == nil or not screen.Enabled then
		LoadingPresenter.show(phase)
		return
	end
	setPhrase(phase)
end

function LoadingPresenter.prepareTeleportGui()
	local current = buildScreen()
	pcall(function()
		TeleportService:SetTeleportGui(current)
	end)
end

function LoadingPresenter.fadeOut()
	if fadeStarted then
		return
	end
	local current = screen
	if current == nil or not current.Enabled then
		unlockInput()
		return
	end
	fadeStarted = true
	local generation = showGeneration
	local targets: { Instance } = {}
	local background = current:FindFirstChild("Background")
	if background ~= nil then
		table.insert(targets, background)
	end
	if statusLabel ~= nil then
		table.insert(targets, statusLabel)
	end
	if logoLabel ~= nil then
		table.insert(targets, logoLabel)
	end
	local info = TweenInfo.new(Constants.Loading.FadeOutSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	for _, target in targets do
		if target:IsA("Frame") then
			TweenService:Create(target, info, { BackgroundTransparency = 1 }):Play()
		elseif target:IsA("ImageLabel") then
			TweenService:Create(target, info, { ImageTransparency = 1 }):Play()
		elseif target:IsA("TextLabel") then
			TweenService:Create(target, info, { TextTransparency = 1 }):Play()
		end
	end
	task.delay(Constants.Loading.FadeOutSeconds, function()
		if generation ~= showGeneration then
			return
		end
		current.Enabled = false
		unlockInput()
	end)
end

function LoadingPresenter.fail(code: string, message: string, options: FailOptions)
	local current = buildScreen()
	current.Enabled = true
	fadeStarted = false
	lockInput()
	setPhrase(LoadingPolicy.Phase.Failed)
	if statusLabel ~= nil then
		statusLabel.Text = phrase
	end
	hideFailure()
	local panel = failurePanel
	local messageLabel = failureMessage
	local codeLabel = failureCode
	if panel == nil or messageLabel == nil or codeLabel == nil then
		return
	end
	messageLabel.Text = if message ~= "" then message else LoadingPolicy.FallbackText.Failed
	local codeFallback = string.gsub(LoadingPolicy.FallbackText.ErrorCode, "{code}", code)
	codeLabel.Text = localized(phaseKey("ErrorCode"), codeFallback, { code = code })
	if string.find(codeLabel.Text, "{code}", 1, true) ~= nil then
		codeLabel.Text = codeFallback
	end
	panel.Visible = true

	local retry = retryButton
	local lobby = lobbyButton
	if retry ~= nil then
		retry.Visible = options.CanRetry
		retry.Text = localized(phaseKey("Retry"), LoadingPolicy.FallbackText.Retry)
		if options.CanRetry and options.OnRetry ~= nil then
			local callback = options.OnRetry
			retryConnection = retry.Activated:Connect(function()
				hideFailure()
				callback()
			end)
		end
	end
	if lobby ~= nil then
		lobby.Visible = options.CanReturnLobby
		lobby.Text = localized(phaseKey("ReturnLobby"), LoadingPolicy.FallbackText.ReturnLobby)
		if options.CanReturnLobby and options.OnReturnLobby ~= nil then
			local callback = options.OnReturnLobby
			lobbyConnection = lobby.Activated:Connect(function()
				hideFailure()
				callback()
			end)
		end
	end
	layout()
	if options.CanRetry and retry ~= nil then
		GuiService.SelectedObject = retry
	elseif lobby ~= nil then
		GuiService.SelectedObject = lobby
	end
end

function LoadingPresenter.dismiss()
	showGeneration += 1
	fadeStarted = false
	hideFailure()
	local current = screen
	if current ~= nil then
		current.Enabled = false
	end
	unlockInput()
end

function LoadingPresenter.isVisible(): boolean
	return screen ~= nil and screen.Enabled
end

return LoadingPresenter
