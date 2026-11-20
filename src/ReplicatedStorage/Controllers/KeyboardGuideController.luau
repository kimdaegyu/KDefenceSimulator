--!strict
--[[
	KeyboardGuideController (Client, Game)
	역할: 키보드·마우스로 전투에 처음 들어왔을 때 단축키 안내를 한 번 보여 줍니다.
	      실제로 안내가 보인 뒤에만 기존 PlayerData 저장으로 기록합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")

local InputMode = require(Shared:WaitForChild("Util"):WaitForChild("InputMode"))
local LoadingInputLock = require(Shared:WaitForChild("LoadingInputLock"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local MATCH_STATE_NAME = "MatchState"
local REMOTE_FOLDER_NAME = "PlayerDataRemotes"
local ACK_REMOTE_NAME = "AckKeyboardGuide"
local HOLD_SECONDS = 7
local FADE_IN_SECONDS = 0.25
local FADE_OUT_SECONDS = 0.35
local TITLE_FALLBACK = "Play faster with keyboard shortcuts!"
local BODY_FALLBACK = "1-4 Summon units · Q Upgrade energy · E R T Y Use auras"

local KeyboardGuideController = {}

local started = false
local screen: ScreenGui? = nil
local canvas: CanvasGroup? = nil
local titleLabel: TextLabel? = nil
local bodyLabel: TextLabel? = nil
local showToken = 0
local guideOpening = false
local fadeInComplete = false
local sessionRecorded = false
local ackRemote: RemoteEvent? = nil

local function localized(key: string, fallback: string): string
	local player = Players.LocalPlayer
	local value = Localization.getText(key, player)
	if value == "" or value == key then
		return fallback
	end
	return value
end

local function matchState(): Instance?
	return ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
end

local function moduleFlag(moduleName: string, methodName: string): boolean
	local moduleScript = Controllers:FindFirstChild(moduleName)
	if moduleScript == nil or not moduleScript:IsA("ModuleScript") then
		return false
	end
	local loaded = require(moduleScript)
	local method = loaded[methodName]
	if typeof(method) ~= "function" then
		return false
	end
	return method() == true
end

local function guideSeenInData(): boolean
	local data = PlayerDataController.get()
	return data ~= nil and data.Account.SeenKeyboardGuide == true
end

local function presentationBlocked(): boolean
	if not InputMode.isKeyboard() or LoadingInputLock.isLocked() then
		return true
	end
	if moduleFlag("UIController", "isMatchInputLocked")
		or moduleFlag("UIController", "isKickoffVisible")
		or moduleFlag("UIController", "isCycleGuideShowing")
	then
		return true
	end
	if moduleFlag("SettingsController", "isModalOpen")
		or moduleFlag("DialogueUIController", "isShowing")
		or moduleFlag("DialoguePresenterController", "isPlaybackActive")
		or moduleFlag("StageEndUIController", "isShowing")
	then
		return true
	end

	local state = matchState()
	if state == nil or state:GetAttribute("IsMatchActive") ~= true then
		return true
	end
	local phase = state:GetAttribute("MatchPhase")
	return phase ~= "Preparation" and phase ~= "Playing"
end

local function ensureAckRemote()
	if ackRemote ~= nil then
		return
	end
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	local remote = if folder ~= nil then folder:FindFirstChild(ACK_REMOTE_NAME) else nil
	if remote ~= nil and remote:IsA("RemoteEvent") then
		ackRemote = remote
	end
end

local function recordShown()
	if sessionRecorded or guideSeenInData() then
		sessionRecorded = true
		return
	end
	if not fadeInComplete then
		return
	end
	ensureAckRemote()
	local remote = ackRemote
	if remote == nil then
		return
	end
	sessionRecorded = true
	remote:FireServer()
end

local function hideGuide(record: boolean)
	showToken += 1
	guideOpening = false
	local token = showToken
	local current = canvas
	if current == nil then
		fadeInComplete = false
		return
	end
	if record and fadeInComplete then
		recordShown()
	end
	fadeInComplete = false
	local fade = TweenService:Create(
		current,
		TweenInfo.new(FADE_OUT_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ GroupTransparency = 1 }
	)
	fade.Completed:Connect(function()
		if showToken ~= token or current.Parent == nil then
			return
		end
		current.Visible = false
	end)
	fade:Play()
end

local function layoutWidth()
	local camera = workspace.CurrentCamera
	local viewportX = if camera ~= nil then camera.ViewportSize.X else 1280
	local width = math.clamp(math.floor(viewportX * 0.72), 240, 520)
	if titleLabel ~= nil then
		titleLabel.Size = UDim2.fromOffset(width, 0)
	end
	if bodyLabel ~= nil then
		bodyLabel.Size = UDim2.fromOffset(width, 0)
	end
end

local function ensureGuide(): CanvasGroup
	local existing = canvas
	if existing ~= nil then
		return existing
	end

	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "KeyboardGuide"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 28
	gui.IgnoreGuiInset = true
	gui.Parent = playerGui
	screen = gui

	local group = Instance.new("CanvasGroup")
	group.Name = "Panel"
	group.AnchorPoint = Vector2.new(0.5, 0)
	group.Position = UDim2.new(0.5, 0, 0.16, 0)
	group.AutomaticSize = Enum.AutomaticSize.XY
	group.BackgroundTransparency = 1
	group.GroupTransparency = 1
	group.Visible = false
	group.Active = false
	group.Interactable = false
	group.Parent = gui

	local panel = Instance.new("Frame")
	panel.Name = "Body"
	panel.AutomaticSize = Enum.AutomaticSize.XY
	panel.BackgroundColor3 = Color3.fromRGB(24, 18, 36)
	panel.BackgroundTransparency = 0.08
	panel.BorderSizePixel = 0
	panel.Active = false
	panel.Interactable = false
	panel.Parent = group
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 12)
	corner.Parent = panel
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(186, 170, 214)
	stroke.Thickness = 1
	stroke.Transparency = 0.35
	stroke.Parent = panel
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 10)
	padding.PaddingBottom = UDim.new(0, 10)
	padding.PaddingLeft = UDim.new(0, 14)
	padding.PaddingRight = UDim.new(0, 14)
	padding.Parent = panel
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 4)
	layout.Parent = panel
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(560, 150)
	limit.Parent = panel

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.AutomaticSize = Enum.AutomaticSize.Y
	title.Font = Enum.Font.GothamBold
	title.TextSize = 16
	title.TextWrapped = true
	title.TextColor3 = Color3.fromRGB(245, 247, 251)
	title.TextXAlignment = Enum.TextXAlignment.Center
	title.LayoutOrder = 1
	title.Active = false
	title.Interactable = false
	title.Parent = panel

	local body = Instance.new("TextLabel")
	body.Name = "Detail"
	body.BackgroundTransparency = 1
	body.AutomaticSize = Enum.AutomaticSize.Y
	body.Font = Enum.Font.GothamMedium
	body.TextSize = 14
	body.TextWrapped = true
	body.TextColor3 = Color3.fromRGB(214, 206, 230)
	body.TextXAlignment = Enum.TextXAlignment.Center
	body.LayoutOrder = 2
	body.Active = false
	body.Interactable = false
	body.Parent = panel

	titleLabel = title
	bodyLabel = body
	canvas = group
	layoutWidth()
	return group
end

local function emphasizeBadges()
	local ui = Controllers:FindFirstChild("UIController")
	if ui ~= nil and ui:IsA("ModuleScript") then
		local emphasize = require(ui).emphasizeHotkeyBadges
		if typeof(emphasize) == "function" then
			emphasize()
		end
	end
	local aura = Controllers:FindFirstChild("AuraUIController")
	if aura ~= nil and aura:IsA("ModuleScript") then
		local emphasizeAura = require(aura).emphasizeHotkeyBadge
		if typeof(emphasizeAura) == "function" then
			emphasizeAura()
		end
	end
end

local function showGuide()
	if guideOpening or sessionRecorded or guideSeenInData() or presentationBlocked() then
		return
	end
	guideOpening = true
	local group = ensureGuide()
	if group.Visible and group.GroupTransparency < 1 then
		guideOpening = false
		return
	end

	showToken += 1
	local token = showToken
	fadeInComplete = false
	layoutWidth()
	if titleLabel ~= nil then
		titleLabel.AutoLocalize = false
		titleLabel.Text = localized(LocalizationKeys.UI.HUD.KeyboardGuideTitle, TITLE_FALLBACK)
	end
	if bodyLabel ~= nil then
		bodyLabel.AutoLocalize = false
		bodyLabel.Text = localized(LocalizationKeys.UI.HUD.KeyboardGuideBody, BODY_FALLBACK)
	end
	group.Visible = true
	group.GroupTransparency = 1
	local fadeIn = TweenService:Create(
		group,
		TweenInfo.new(FADE_IN_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ GroupTransparency = 0 }
	)
	fadeIn.Completed:Connect(function(playbackState: Enum.PlaybackState)
		if showToken ~= token or playbackState ~= Enum.PlaybackState.Completed then
			return
		end
		if presentationBlocked() then
			hideGuide(false)
			return
		end
		fadeInComplete = true
		recordShown()
		emphasizeBadges()
		task.delay(HOLD_SECONDS, function()
			if showToken ~= token then
				return
			end
			hideGuide(true)
		end)
	end)
	fadeIn:Play()
end

local function refresh()
	if presentationBlocked() then
		if canvas ~= nil and canvas.Visible then
			hideGuide(false)
		end
		return
	end
	if guideSeenInData() and not sessionRecorded then
		sessionRecorded = true
		if canvas ~= nil and canvas.Visible then
			hideGuide(false)
		end
		return
	end
	if sessionRecorded or guideSeenInData() then
		return
	end
	showGuide()
end

local function watchMatch(state: Instance)
	state:GetAttributeChangedSignal("IsMatchActive"):Connect(refresh)
	state:GetAttributeChangedSignal("MatchPhase"):Connect(refresh)
end

function KeyboardGuideController.cancelPresentation()
	showToken += 1
	guideOpening = false
	fadeInComplete = false
	local current = canvas
	if current ~= nil then
		current.GroupTransparency = 1
		current.Visible = false
	end
end

function KeyboardGuideController.init()
	if started then
		return
	end
	started = true
	Localization.onChanged(function()
		if titleLabel ~= nil then
			titleLabel.Text = localized(LocalizationKeys.UI.HUD.KeyboardGuideTitle, TITLE_FALLBACK)
		end
		if bodyLabel ~= nil then
			bodyLabel.Text = localized(LocalizationKeys.UI.HUD.KeyboardGuideBody, BODY_FALLBACK)
		end
	end)

	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end

		local folder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 30)
		if folder ~= nil then
			local remote = folder:WaitForChild(ACK_REMOTE_NAME, 30)
			if remote ~= nil and remote:IsA("RemoteEvent") then
				ackRemote = remote
				recordShown()
			end
		end

		InputMode.onChanged(function()
			refresh()
		end)
		LoadingInputLock.onChanged(function()
			refresh()
		end)
		PlayerDataController.onChanged(function()
			refresh()
		end)

		local settings = Controllers:WaitForChild("SettingsController", 30)
		if settings ~= nil and settings:IsA("ModuleScript") then
			require(settings).onModalChanged(refresh)
		end
		local dialogue = Controllers:WaitForChild("DialoguePresenterController", 30)
		if dialogue ~= nil and dialogue:IsA("ModuleScript") then
			local presenter = require(dialogue)
			presenter.onStarted(refresh)
			presenter.onIdle(refresh)
		end
		local ui = Controllers:WaitForChild("UIController", 30)
		if ui ~= nil and ui:IsA("ModuleScript") then
			local controller = require(ui)
			controller.onHudPromptChanged(refresh)
			controller.onHudDestroyed(function()
				KeyboardGuideController.cancelPresentation()
			end)
		end

		local state = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
		if state == nil then
			state = ReplicatedStorage:WaitForChild(MATCH_STATE_NAME, 30)
		end
		if state ~= nil then
			watchMatch(state)
		end
		refresh()
	end)
end

return KeyboardGuideController
