--!strict
--[[
	FirstGachaPointerController (Client, Lobby)
	역할: 일반 소환권이 있고 가차를 한 번도 성공하지 않았으면 HUD 가차 버튼의 아이콘을 가리킵니다.
	      화살표는 Game Place 첫 유닛 소환 안내와 같은 민트색 ▼ 이고, 그 크기의 5배입니다.
	      메뉴 목록 레이아웃 밖인 아이콘에 붙여 끝이 아이콘 가운데에 있고, 위아래로 움직입니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Controllers = script.Parent
local DialogueUIController = require(Controllers:WaitForChild("DialogueUIController"))
local LeftMenuUIController = require(Controllers:WaitForChild("LeftMenuUIController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local SettingsController = require(Controllers:WaitForChild("SettingsController"))
local TextLabelUtil = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Util"):WaitForChild("TextLabelUtil"))

type Pointer = {
	Arrow: TextLabel,
	Bob: NumberValue,
	Tween: Tween?,
}

local POINTER_SCALE = 5
local BOB_PIXELS = 5 * POINTER_SCALE
local BOB_SECONDS = 0.9
local MINT = Color3.fromRGB(98, 234, 212)
local OUTLINE = Color3.fromRGB(8, 18, 20)

local FirstGachaPointerController = {}

local initialized = false
local stopped = false
local pointer: Pointer? = nil
local heartbeat: RBXScriptConnection? = nil

local function disableInput(guiObject: GuiObject)
	guiObject.Active = false
	guiObject.Interactable = false
	guiObject.Selectable = false
end

local function stopBob(current: Pointer)
	local tween = current.Tween
	if tween ~= nil then
		tween:Cancel()
		current.Tween = nil
	end
	current.Bob.Value = 0
end

local function startBob(current: Pointer)
	if current.Tween ~= nil then
		return
	end

	current.Bob.Value = 0
	local tween = TweenService:Create(
		current.Bob,
		TweenInfo.new(BOB_SECONDS, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ Value = -BOB_PIXELS }
	)
	current.Tween = tween
	tween:Play()
end

local function summonIcon(): GuiObject?
	local button = LeftMenuUIController.getSummonButton()
	if button == nil then
		return nil
	end

	local icon = button:FindFirstChild("Icon")
	if icon == nil or not icon:IsA("GuiObject") or icon.Parent == nil then
		return nil
	end

	return icon
end

local function createPointer(icon: GuiObject): Pointer
	local arrow = TextLabelUtil.create()
	arrow.Name = "FirstGachaPointer"
	arrow.AnchorPoint = Vector2.new(0.5, 1)
	arrow.BackgroundTransparency = 1
	arrow.Font = Enum.Font.GothamBold
	arrow.Text = "▼"
	arrow.TextColor3 = MINT
	arrow.TextSize = 28 * POINTER_SCALE
	arrow.TextXAlignment = Enum.TextXAlignment.Center
	arrow.TextYAlignment = Enum.TextYAlignment.Bottom
	arrow.Size = UDim2.fromOffset(36 * POINTER_SCALE, 32 * POINTER_SCALE)
	arrow.ZIndex = 20
	arrow.AutoLocalize = false
	disableInput(arrow)
	arrow.Parent = icon

	local arrowStroke = Instance.new("UIStroke")
	arrowStroke.Color = OUTLINE
	arrowStroke.Thickness = 2 * POINTER_SCALE
	arrowStroke.Parent = arrow

	local bob = Instance.new("NumberValue")
	bob.Name = "Bob"
	bob.Value = 0
	bob.Parent = arrow

	return {
		Arrow = arrow,
		Bob = bob,
		Tween = nil,
	}
end

local function releasePointer()
	local current = pointer
	if current == nil then
		return
	end

	pointer = nil
	stopBob(current)
	current.Arrow:Destroy()
end

local function hidePointer()
	local current = pointer
	if current == nil then
		return
	end

	stopBob(current)
	current.Arrow.Visible = false
end

local function layoutPointer(current: Pointer)
	-- 화살표 끝이 아이콘 가운데에 있고, Bob 이 그 위치를 위아래로 움직입니다.
	current.Arrow.Position = UDim2.new(0.5, 0, 0.5, current.Bob.Value)
end

local function showPointer(icon: GuiObject)
	local button = icon.Parent
	local menu = if button ~= nil then button.Parent else nil
	if menu ~= nil then
		local stale = menu:FindFirstChild("FirstGachaPointer")
		if stale ~= nil then
			stale:Destroy()
		end
	end

	local current = pointer
	if current == nil or current.Arrow.Parent ~= icon then
		releasePointer()
		current = createPointer(icon)
		pointer = current
	end

	current.Arrow.Visible = true
	startBob(current)
	layoutPointer(current)
end

local function shutdown()
	if stopped then
		return
	end

	stopped = true
	if heartbeat ~= nil then
		heartbeat:Disconnect()
		heartbeat = nil
	end
	releasePointer()
end

local function isCovered(): boolean
	return DialogueUIController.isShowing() or SettingsController.isModalOpen()
end

local function refresh()
	if stopped then
		return
	end

	local data = PlayerDataController.get()
	if data == nil then
		hidePointer()
		return
	end
	if data.Account.FirstGachaSummoned == true then
		shutdown()
		return
	end
	if data.Items.NormalSummonTicket < 1 or isCovered() then
		hidePointer()
		return
	end

	local icon = summonIcon()
	if icon == nil then
		hidePointer()
		return
	end

	showPointer(icon)
end

function FirstGachaPointerController.init()
	if initialized then
		return
	end
	initialized = true
	heartbeat = RunService.Heartbeat:Connect(refresh)
end

return FirstGachaPointerController
