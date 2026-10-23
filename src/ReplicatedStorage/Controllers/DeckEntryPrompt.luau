--!strict
--[[
	DeckEntryPrompt (Client)
	역할: 장착 수가 부족할 때 입장 경고와 덱 설정 버튼을 띄웁니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local DeckRules = require(Shared:WaitForChild("Util"):WaitForChild("DeckRules"))

local DeckEntryPrompt = {}

local screen: ScreenGui? = nil
local openDeckAction: (() -> ())? = nil

local function ensureScreen(): ScreenGui
	local existing = screen
	if existing ~= nil then
		return existing
	end

	local player = game:GetService("Players").LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")
	local created = Instance.new("ScreenGui")
	created.Name = "DeckEntryPrompt"
	created.ResetOnSpawn = false
	created.DisplayOrder = 200000
	created.IgnoreGuiInset = true
	created.Enabled = false
	created.Parent = playerGui

	local dim = Instance.new("TextButton")
	dim.Name = "Dim"
	dim.AutoButtonColor = false
	dim.BackgroundColor3 = Color3.new(0, 0, 0)
	dim.BackgroundTransparency = 0.45
	dim.BorderSizePixel = 0
	dim.Size = UDim2.fromScale(1, 1)
	dim.Text = ""
	dim.Parent = created
	dim.Activated:Connect(function()
		created.Enabled = false
	end)

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(420, 180)
	panel.BackgroundColor3 = Color3.fromRGB(33, 28, 48)
	panel.BorderSizePixel = 0
	panel.Parent = created
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 14)
	corner.Parent = panel

	local body = Instance.new("TextLabel")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(18, 16)
	body.Size = UDim2.new(1, -36, 0, 88)
	body.Font = Enum.Font.GothamMedium
	body.TextSize = 18
	body.TextWrapped = true
	body.TextColor3 = Color3.fromRGB(245, 247, 251)
	body.TextXAlignment = Enum.TextXAlignment.Center
	body.TextYAlignment = Enum.TextYAlignment.Center
	body.Parent = panel

	local openDeck = Instance.new("TextButton")
	openDeck.Name = "OpenDeck"
	openDeck.AnchorPoint = Vector2.new(0.5, 1)
	openDeck.Position = UDim2.new(0.5, 0, 1, -16)
	openDeck.Size = UDim2.fromOffset(160, 40)
	openDeck.BackgroundColor3 = Color3.fromRGB(98, 234, 212)
	openDeck.BorderSizePixel = 0
	openDeck.Font = Enum.Font.GothamBold
	openDeck.TextSize = 18
	openDeck.TextColor3 = Color3.fromRGB(20, 16, 32)
	openDeck.Parent = panel
	local buttonCorner = Instance.new("UICorner")
	buttonCorner.CornerRadius = UDim.new(0, 10)
	buttonCorner.Parent = openDeck
	openDeck.Activated:Connect(function()
		created.Enabled = false
		local action = openDeckAction
		if action ~= nil then
			action()
		end
	end)

	screen = created
	return created
end

function DeckEntryPrompt.show(required: number, equipped: number, onOpenDeck: () -> ())
	local player = game:GetService("Players").LocalPlayer
	local gui = ensureScreen()
	local panel = gui:FindFirstChild("Panel")
	local body = if panel ~= nil then panel:FindFirstChild("Body") else nil
	local button = if panel ~= nil then panel:FindFirstChild("OpenDeck") else nil
	if body ~= nil and body:IsA("TextLabel") then
		body.Text = Localization.getText(LocalizationKeys.UI.Deck.EntryShort, player, {
			required = tostring(required),
			equipped = tostring(equipped),
		})
	end
	if button ~= nil and button:IsA("TextButton") then
		button.Text = Localization.getText(LocalizationKeys.UI.Deck.OpenDeck, player)
	end
	openDeckAction = onOpenDeck
	gui.Enabled = true
end

function DeckEntryPrompt.showFromMessage(message: string, onOpenDeck: () -> ()): boolean
	local required, equipped = DeckRules.readEntryBlock(message)
	if required == nil or equipped == nil then
		return false
	end
	DeckEntryPrompt.show(required, equipped, onOpenDeck)
	return true
end

return DeckEntryPrompt
