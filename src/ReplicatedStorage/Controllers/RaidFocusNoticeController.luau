--!strict
--[[
	RaidFocusNoticeController (Client)
	역할: 레이드 보스 주시 안내를 화면 중앙 상단에 표시합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Localization = require(Shared:WaitForChild("Localization"))
local RaidBossHudController = require(Controllers:WaitForChild("RaidBossHudController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local Workspace = game:GetService("Workspace")

local MATCH_STATE_NAME = "MatchState"
local KEY_WATCH = "UI.Raid.FocusWatch"
local KEY_SOON = "UI.Raid.FocusSoon"
local FOCUS_VISIBLE_SECONDS = 3
local FOCUS_FADE_SECONDS = 1
local NOTICE_BACKGROUND_TRANSPARENCY = 1

local RaidFocusNoticeController = {}

local label: TextLabel? = nil
local boundState: Folder? = nil
local isInitialized = false
local renderSerial = 0
local fadeToken = 0
local activeFade: Tween? = nil
local cameraConnection: RBXScriptConnection? = nil
local playedSoundToken: number? = nil

local function layoutNotice()
	local notice = label
	if notice == nil then
		return
	end
	local camera = Workspace.CurrentCamera
	local viewY = if camera ~= nil then camera.ViewportSize.Y else 720
	notice.Position = UDim2.new(0.5, 0, 0, RaidBossHudController.getNoticeTopOffset(viewY))
end

local function ensureLabel(): TextLabel
	local existing = label
	if existing ~= nil then
		return existing
	end

	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local screen = Instance.new("ScreenGui")
	screen.Name = "RaidFocusNotice"
	screen.ResetOnSpawn = false
	screen.ClipToDeviceSafeArea = true
	screen.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	screen.DisplayOrder = 40
	screen.Parent = playerGui

	local created = Instance.new("TextLabel")
	created.Name = "Notice"
	created.AnchorPoint = Vector2.new(0.5, 0)
	created.Position = UDim2.fromOffset(0, 0)
	created.AutomaticSize = Enum.AutomaticSize.XY
	created.Size = UDim2.fromOffset(0, 0)
	created.BackgroundColor3 = Color3.fromRGB(28, 22, 42)
	created.BackgroundTransparency = NOTICE_BACKGROUND_TRANSPARENCY
	created.BorderSizePixel = 0
	created.Font = Enum.Font.GothamBold
	created.TextSize = 22
	created.TextColor3 = ColorConstants.Common.White
	created.TextStrokeColor3 = ColorConstants.Common.Black
	created.TextStrokeTransparency = 0
	created.TextWrapped = false
	created.Visible = false
	created.Parent = screen

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = created
	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 8)
	padding.PaddingBottom = UDim.new(0, 8)
	padding.PaddingLeft = UDim.new(0, 16)
	padding.PaddingRight = UDim.new(0, 16)
	padding.Parent = created

	label = created
	layoutNotice()
	return created
end

local function cancelFade()
	fadeToken += 1
	local fade = activeFade
	activeFade = nil
	if fade ~= nil then
		fade:Cancel()
	end
end

local function showOpaque(notice: TextLabel)
	notice.TextTransparency = 0
	notice.TextStrokeTransparency = 0
	notice.BackgroundTransparency = NOTICE_BACKGROUND_TRANSPARENCY
	notice.Visible = true
end

local function playFocusFade(serial: number, notice: TextLabel)
	local token = fadeToken
	task.delay(FOCUS_VISIBLE_SECONDS, function()
		if token ~= fadeToken or serial ~= renderSerial then
			return
		end
		local tween = TweenService:Create(notice, TweenInfo.new(FOCUS_FADE_SECONDS, Enum.EasingStyle.Linear), {
			TextTransparency = 1,
			TextStrokeTransparency = 1,
			BackgroundTransparency = 1,
		})
		activeFade = tween
		tween:Play()
		tween.Completed:Wait()
		if token ~= fadeToken or serial ~= renderSerial or activeFade ~= tween then
			return
		end
		activeFade = nil
		notice.Visible = false
	end)
end

local function showText(serial: number, key: string, args: { [string]: string | number }?, fadeOut: boolean)
	task.spawn(function()
		local text = Localization.getTextAsync(key, nil, args)
		if serial ~= renderSerial then
			return
		end
		cancelFade()
		local notice = ensureLabel()
		showOpaque(notice)
		notice.Text = text
		if fadeOut then
			playFocusFade(serial, notice)
		end
	end)
end

local function playFocusSound(kind: string)
	local state = boundState
	if state == nil then
		return
	end
	local token = state:GetAttribute("RaidFocusNoticeToken")
	if typeof(token) ~= "number" or token == playedSoundToken then
		return
	end
	playedSoundToken = token
	local soundKey = if kind == "Watch" then "RaidFocusWatch" else "RaidFocusSoon"
	SoundManager.playSfx(soundKey)
end

local function refreshLanguage()
	local state = boundState
	local notice = if state ~= nil then ensureLabel() else nil
	if state == nil or notice == nil or not notice.Visible then
		return
	end
	local kind = state:GetAttribute("RaidFocusNotice")
	local focusLabel = state:GetAttribute("RaidFocusLabel")
	renderSerial += 1
	local serial = renderSerial
	if kind == "Watch" and typeof(focusLabel) == "string" and focusLabel ~= "" then
		showText(serial, KEY_WATCH, { userId = focusLabel }, false)
	elseif kind == "Soon" then
		showText(serial, KEY_SOON, nil, false)
	end
end

local function render()
	renderSerial += 1
	local serial = renderSerial
	local notice = ensureLabel()
	local state = boundState
	if state == nil then
		notice.Visible = false
		return
	end

	local kind = state:GetAttribute("RaidFocusNotice")
	local focusLabel = state:GetAttribute("RaidFocusLabel")
	if kind == "Watch" and typeof(focusLabel) == "string" and focusLabel ~= "" then
		playFocusSound("Watch")
		showText(serial, KEY_WATCH, { userId = focusLabel }, true)
	elseif kind == "Soon" then
		playFocusSound("Soon")
		cancelFade()
		showText(serial, KEY_SOON, nil, false)
	else
		cancelFade()
		notice.Visible = false
	end
end

local function bind(state: Folder)
	if boundState == state then
		render()
		return
	end
	boundState = state
	state:GetAttributeChangedSignal("RaidFocusNotice"):Connect(render)
	state:GetAttributeChangedSignal("RaidFocusNoticeToken"):Connect(render)
	state:GetAttributeChangedSignal("RaidFocusLabel"):Connect(render)
	render()
end

function RaidFocusNoticeController.init()
	if isInitialized then
		return
	end
	isInitialized = true
	Localization.onChanged(refreshLanguage)

	local function watchCamera(camera: Camera)
		if cameraConnection ~= nil then
			cameraConnection:Disconnect()
		end
		cameraConnection = camera:GetPropertyChangedSignal("ViewportSize"):Connect(layoutNotice)
		layoutNotice()
	end
	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		watchCamera(camera)
	end
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		local nextCamera = Workspace.CurrentCamera
		if nextCamera ~= nil then
			watchCamera(nextCamera)
		end
	end)

	local existing = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		bind(existing)
	end
	ReplicatedStorage.ChildAdded:Connect(function(child)
		if child.Name == MATCH_STATE_NAME and child:IsA("Folder") then
			bind(child)
		end
	end)
end

return RaidFocusNoticeController
