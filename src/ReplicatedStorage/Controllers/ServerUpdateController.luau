--!strict
--[[
	ServerUpdateController (Client)
	역할: 서버가 보낸 버전 이동 상태만 보여 줍니다. 점검 확인처럼 접속을 끊지 않습니다.
]]

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))

local Keys = LocalizationKeys.UI.ServerUpdate

local ServerUpdateController = {}

local started = false
local gui: ScreenGui? = nil
local bodyLabel: TextLabel? = nil

local function text(key: string, fallback: string): string
	local value = Localization.getText(key, Players.LocalPlayer)
	if value == key or value == "" then
		return fallback
	end
	return value
end

local function bodyFor(phase: string): string
	if phase == "Saving" then
		return text(Keys.Saving, "게임 데이터를 저장하고 있습니다.")
	end
	if phase == "Teleporting" then
		return text(Keys.Teleporting, "최신 서버로 이동하고 있습니다.")
	end
	if phase == "Failed" then
		return text(Keys.Failed, "서버 이동에 실패했습니다. 다시 시도해 주세요.")
	end
	if phase == "Held" then
		return text(Keys.Held, "자동 이동을 완료하지 못했습니다. 게임을 다시 실행해 주세요.")
	end
	return text(Keys.Prepare, "새로운 버전으로 업데이트 중입니다.")
end

local function ensureGui(): ScreenGui
	local existing = gui
	if existing ~= nil then
		return existing
	end
	local screen = Instance.new("ScreenGui")
	screen.Name = "ServerUpdate"
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = true
	screen.DisplayOrder = 320
	screen.Enabled = false
	screen.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	local cover = Instance.new("TextButton")
	cover.Size = UDim2.fromScale(1, 1)
	cover.BackgroundColor3 = Color3.fromRGB(12, 10, 18)
	cover.BackgroundTransparency = 0.28
	cover.BorderSizePixel = 0
	cover.Text = ""
	cover.AutoButtonColor = false
	cover.Active = true
	cover.Parent = screen

	local panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromScale(0.86, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.BackgroundColor3 = Color3.fromRGB(28, 22, 42)
	panel.BorderSizePixel = 0
	panel.Parent = screen
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 16)
	corner.Parent = panel
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(480, 320)
	limit.Parent = panel
	local inset = GuiService:GetGuiInset()
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, math.max(16, inset.Y))
	pad.PaddingBottom = UDim.new(0, 20)
	pad.PaddingLeft = UDim.new(0, 18)
	pad.PaddingRight = UDim.new(0, 18)
	pad.Parent = panel

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.Size = UDim2.new(1, 0, 0, 32)
	title.Font = Enum.Font.GothamBold
	title.TextSize = 22
	title.TextWrapped = true
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Color3.fromRGB(245, 247, 251)
	title.Text = text(Keys.Title, "버전 업데이트")
	title.Parent = panel

	local body = Instance.new("TextLabel")
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(0, 40)
	body.Size = UDim2.new(1, 0, 0, 72)
	body.Font = Enum.Font.Gotham
	body.TextSize = 16
	body.TextWrapped = true
	body.TextXAlignment = Enum.TextXAlignment.Left
	body.TextYAlignment = Enum.TextYAlignment.Top
	body.TextColor3 = Color3.fromRGB(220, 224, 232)
	body.Parent = panel
	bodyLabel = body
	gui = screen
	return screen
end

local function show(phase: string?)
	local screen = ensureGui()
	if phase == nil or phase == "" then
		screen.Enabled = false
		return
	end
	local label = bodyLabel
	if label ~= nil then
		label.Text = bodyFor(phase)
	end
	screen.Enabled = true
end

function ServerUpdateController.init()
	if started then
		return
	end
	started = true
	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild("ServerUpdateRemotes", 30)
		if folder == nil then
			return
		end
		local remote = folder:WaitForChild("State", 10)
		if remote == nil or not remote:IsA("RemoteEvent") then
			return
		end
		remote.OnClientEvent:Connect(function(payload: any)
			if typeof(payload) ~= "table" then
				show(nil)
				return
			end
			local phase = payload.Phase
			if typeof(phase) ~= "string" then
				show(nil)
				return
			end
			show(phase)
		end)
	end)
end

return ServerUpdateController
