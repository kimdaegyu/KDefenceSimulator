--!strict
--[[
	VersionLabelController (Client)
	역할: IngameConstants.Version 을 Lobby Place 와 Game Place 화면 우하단에 작게 표시합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))

local SCREEN_NAME = "VersionLabel"
local TEXT_SIZE = 12
local MARGIN = 8

local VersionLabelController = {}

local started = false

function VersionLabelController.init()
	if started then
		return
	end
	started = true

	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")
	if not playerGui:IsA("PlayerGui") or playerGui:FindFirstChild(SCREEN_NAME) ~= nil then
		return
	end

	local screen = Instance.new("ScreenGui")
	screen.Name = SCREEN_NAME
	screen.ResetOnSpawn = false
	screen.DisplayOrder = 50
	screen.ClipToDeviceSafeArea = true
	screen.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screen.Parent = playerGui

	local label = Instance.new("TextLabel")
	label.Name = "Version"
	label.AnchorPoint = Vector2.new(1, 1)
	label.Position = UDim2.new(1, -MARGIN, 1, -MARGIN)
	label.AutomaticSize = Enum.AutomaticSize.XY
	label.Size = UDim2.fromOffset(0, 0)
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Font = Enum.Font.Gotham
	label.TextSize = TEXT_SIZE
	label.TextXAlignment = Enum.TextXAlignment.Right
	label.TextYAlignment = Enum.TextYAlignment.Bottom
	label.TextColor3 = Color3.fromRGB(220, 220, 228)
	label.TextTransparency = 0.15
	label.TextStrokeTransparency = 0.55
	label.Text = IngameConstants.Version
	label.AutoLocalize = false
	label.Active = false
	label.Interactable = false
	label.Parent = screen
end

return VersionLabelController
