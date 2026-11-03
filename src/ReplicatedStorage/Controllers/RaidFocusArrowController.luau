--!strict
--[[
	RaidFocusArrowController (Client, Game)
	역할: 레이드 주시 대상 타워의 HP 게이지 위에 튜토리얼과 같은 화살표를 띄웁니다.
	      화살표는 아래를 가리키며 위아래로 움직이고, 색은 IngameConstants.Raid.FocusArrowColor 입니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local TextLabelUtil = require(Shared:WaitForChild("Util"):WaitForChild("TextLabelUtil"))

local MATCH_STATE_NAME = "MatchState"
local HEALTH_BILLBOARD_NAME = "UnitHealthBillboard"
local ANCHOR_FOLDER_NAME = "UnitHealthBarAnchors"
local ARROW_NAME = "RaidFocusArrow"
local OUTLINE = Color3.fromRGB(8, 18, 20)
local BOB_PIXELS = 5

local RaidFocusArrowController = {}

local started = false
local arrow: TextLabel? = nil
local bobTween: Tween? = nil
local bobConnection: RBXScriptConnection? = nil
local arrowBillboard: BillboardGui? = nil
local basePosition = UDim2.fromOffset(0, 0)

local function clearArrow()
	if bobConnection ~= nil then
		bobConnection:Disconnect()
		bobConnection = nil
	end
	if bobTween ~= nil then
		bobTween:Cancel()
		bobTween = nil
	end
	if arrow ~= nil then
		arrow:Destroy()
		arrow = nil
	end
	arrowBillboard = nil
end

local function matchesFocus(billboard: BillboardGui, userId: number): boolean
	return billboard.Name == HEALTH_BILLBOARD_NAME
		and billboard:GetAttribute("HealthBarOwnerUserId") == userId
		and billboard:GetAttribute("HealthBarMoveType") == Enums.MoveType.Fix
end

local function findHealthBillboard(userId: number): BillboardGui?
	local folder = Workspace:FindFirstChild(ANCHOR_FOLDER_NAME)
	if folder ~= nil then
		for _, descendant in folder:GetDescendants() do
			if descendant:IsA("BillboardGui") and matchesFocus(descendant, userId) then
				return descendant
			end
		end
	end
	for _, descendant in Workspace:GetDescendants() do
		if descendant:IsA("BillboardGui") and matchesFocus(descendant, userId) then
			return descendant
		end
	end
	return nil
end

local function ensureArrow(billboard: BillboardGui)
	local color = IngameConstants.Raid.FocusArrowColor
	if arrow ~= nil and arrow.Parent ~= nil and arrowBillboard == billboard then
		arrow.TextColor3 = color
		return
	end
	clearArrow()

	local container = billboard:FindFirstChild("Container")
	local bar = if container ~= nil then container:FindFirstChild("BarBackground") else nil
	if container == nil or bar == nil or not container:IsA("GuiObject") or not bar:IsA("GuiObject") then
		return
	end
	billboard.ClipsDescendants = false

	local centerX = bar.Position.X.Offset + bar.Size.X.Offset * 0.5
	local topY = bar.Position.Y.Offset - 6
	local healthValue = container:FindFirstChild("HealthValue")
	if healthValue ~= nil and healthValue:IsA("GuiObject") and healthValue.Visible then
		topY = healthValue.Position.Y.Offset - healthValue.Size.Y.Offset - 6
	end
	basePosition = UDim2.fromOffset(centerX, topY)

	local label = TextLabelUtil.create()
	label.Name = ARROW_NAME
	label.AnchorPoint = Vector2.new(0.5, 1)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamBold
	label.Text = "▼"
	label.TextColor3 = color
	label.TextSize = 56
	label.TextYAlignment = Enum.TextYAlignment.Bottom
	label.Position = basePosition
	label.Size = UDim2.fromOffset(72, 64)
	label.ZIndex = 20
	label.Parent = container

	local stroke = Instance.new("UIStroke")
	stroke.Color = OUTLINE
	stroke.Thickness = 4
	stroke.Parent = label

	local bob = Instance.new("NumberValue")
	bob.Name = "Bob"
	bob.Value = 0
	bob.Parent = label
	bobConnection = bob.Changed:Connect(function(value: number)
		label.Position = basePosition + UDim2.fromOffset(0, value)
	end)
	local tween = TweenService:Create(
		bob,
		TweenInfo.new(IngameConstants.Raid.FocusArrowBobSeconds * 0.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Value = -BOB_PIXELS }
	)
	tween:Play()

	arrow = label
	arrowBillboard = billboard
	bobTween = tween
end

local function sync()
	local state = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	local userId = if state ~= nil then state:GetAttribute("RaidFocusUserId") else nil
	if typeof(userId) ~= "number" or userId == 0 then
		clearArrow()
		return
	end
	local billboard = findHealthBillboard(userId)
	if billboard == nil then
		clearArrow()
		return
	end
	ensureArrow(billboard)
end

function RaidFocusArrowController.init()
	if started then
		return
	end
	started = true
	local elapsed = 0
	RunService.Heartbeat:Connect(function(deltaTime: number)
		elapsed += deltaTime
		if elapsed < 0.2 then
			return
		end
		elapsed = 0
		sync()
	end)
	task.defer(sync)
end

return RaidFocusArrowController
