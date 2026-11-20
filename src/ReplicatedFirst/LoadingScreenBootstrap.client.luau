--!strict
--[[
	LoadingScreenBootstrap (ReplicatedFirst)
	역할: 공통 모듈을 기다리지 않고 로딩 화면을 먼저 띄웁니다.
	배경 이미지 ID는 LoadingArt가 복제된 뒤에만 넣습니다. 그 전에는 단색입니다.
	커스텀 화면을 붙인 뒤 기본 로딩 화면을 제거합니다.
	TeleportService:SetTeleportGui 로 넘어온 화면이 있으면 그것을 이어서 씁니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local TeleportService = game:GetService("TeleportService")

local SCREEN_NAME = "LoadingScreen"
local statusBase = "준비하고 있습니다"

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local function loadingArtImage(): string
	local replicated = game:GetService("ReplicatedStorage")
	local shared = replicated:FindFirstChild("Shared")
	local moduleScript = if shared ~= nil then shared:FindFirstChild("LoadingArt") else nil
	if moduleScript == nil or not moduleScript:IsA("ModuleScript") then
		return ""
	end
	local ok, art = pcall(require, moduleScript)
	if not ok or typeof(art) ~= "table" or typeof((art :: any).getBackgroundImage) ~= "function" then
		return ""
	end
	local image = (art :: any).getBackgroundImage()
	if typeof(image) ~= "string" or image == "" then
		return ""
	end
	if string.find(image, "://", 1, true) ~= nil then
		return image
	end
	return `rbxassetid://{image}`
end

local function disableAutoLocalize(instance: Instance)
	if instance:IsA("GuiObject") then
		instance.AutoLocalize = false
	end
end

disableAutoLocalize(playerGui)
for _, descendant in playerGui:GetDescendants() do
	disableAutoLocalize(descendant)
end
playerGui.DescendantAdded:Connect(disableAutoLocalize)

local function backgroundImage(): string
	return loadingArtImage()
end

local function applyPlaceBackground(root: Instance)
	local image = backgroundImage()
	if image == "" then
		return
	end
	local background = root:FindFirstChild("Background")
	if background == nil then
		return
	end
	local art = background:FindFirstChild("BackgroundArt")
	if art ~= nil and art:IsA("ImageLabel") then
		art.Image = image
		art.ScaleType = Enum.ScaleType.Crop
	end
end

local function fallbackText(): string
	return statusBase
end

local function prepareScreen(screen: ScreenGui)
	screen.Name = SCREEN_NAME
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = true
	screen.ClipToDeviceSafeArea = false
	screen.DisplayOrder = 100000
	screen.Enabled = true
	screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	if screen.Parent ~= playerGui then
		screen.Parent = playerGui
	end
end

local function createScreen(): ScreenGui
	local screen = Instance.new("ScreenGui")
	screen.Name = SCREEN_NAME
	prepareScreen(screen)

	local background = Instance.new("Frame")
	background.Name = "Background"
	background.BackgroundColor3 = Color3.fromRGB(18, 16, 36)
	background.BorderSizePixel = 0
	background.Size = UDim2.fromScale(1, 1)
	background.Parent = screen

	local art = Instance.new("ImageLabel")
	art.Name = "BackgroundArt"
	art.BackgroundTransparency = 1
	art.Size = UDim2.fromScale(1, 1)
	art.ScaleType = Enum.ScaleType.Crop
	art.Image = backgroundImage()
	art.Parent = background

	local sink = Instance.new("TextButton")
	sink.Name = "InputSink"
	sink.AutoLocalize = false
	sink.Size = UDim2.fromScale(1, 1)
	sink.BackgroundTransparency = 1
	sink.Text = ""
	sink.Modal = true
	sink.Active = true
	sink.AutoButtonColor = false
	sink.ZIndex = 2
	sink.Parent = screen

	local status = Instance.new("TextLabel")
	status.Name = "Status"
	status.AutoLocalize = false
	status.AnchorPoint = Vector2.new(0.5, 1)
	status.Position = UDim2.new(0.5, 0, 1, -36)
	status.Size = UDim2.new(0.8, 0, 0, 32)
	status.BackgroundTransparency = 1
	status.Font = Enum.Font.GothamMedium
	status.TextSize = 20
	status.TextColor3 = Color3.fromRGB(244, 240, 255)
	status.TextStrokeTransparency = 0.6
	status.Text = fallbackText()
	status.Parent = screen

	task.spawn(function()
		local step = 0
		while screen.Parent ~= nil and screen:GetAttribute("PresenterOwned") ~= true do
			step += 1
			local dots = string.rep(".", (step % 3) + 1)
			status.Text = statusBase .. dots
			task.wait(0.4)
		end
	end)

	return screen
end

local existing = playerGui:FindFirstChild(SCREEN_NAME)
local arriving = TeleportService:GetArrivingTeleportGui()
if arriving ~= nil and arriving:IsA("ScreenGui") then
	prepareScreen(arriving)
	if existing ~= nil and existing ~= arriving then
		existing:Destroy()
	end
elseif existing ~= nil and existing:IsA("ScreenGui") then
	prepareScreen(existing)
elseif existing == nil then
	createScreen()
end

local shown = playerGui:FindFirstChild(SCREEN_NAME)
if shown ~= nil then
	applyPlaceBackground(shown)
end

pcall(function()
	ContextActionService:BindActionAtPriority("LoadingBootstrapSink", function()
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 1000, Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D, Enum.KeyCode.Space, Enum.KeyCode.LeftShift, Enum.KeyCode.ButtonA, Enum.KeyCode.ButtonB)
end)

pcall(function()
	ReplicatedFirst:RemoveDefaultLoadingScreen()
end)

task.spawn(function()
	local replicated = game:GetService("ReplicatedStorage")
	local shared = replicated:WaitForChild("Shared", 8)
	if shared == nil then
		return
	end
	local configScript = shared:WaitForChild("EnvironmentConfig", 8)
	if configScript ~= nil and configScript:IsA("ModuleScript") then
		local loaded, config = pcall(require, configScript)
		if loaded and typeof(config) == "table" then
			local lobbyPlaceId = (config :: any).GetLobbyPlaceId()
			local gamePlaceId = (config :: any).GetGamePlaceId()
			if game.PlaceId == gamePlaceId then
				statusBase = "지역을 준비하고 있습니다"
			elseif game.PlaceId == lobbyPlaceId then
				statusBase = "로비를 준비하고 있습니다"
			end
		end
	end
	local moduleScript = shared:WaitForChild("LoadingArt", 8)
	if moduleScript == nil then
		return
	end
	local shown = playerGui:FindFirstChild(SCREEN_NAME)
	if shown == nil or shown:GetAttribute("PresenterOwned") == true then
		return
	end
	applyPlaceBackground(shown)
end)
