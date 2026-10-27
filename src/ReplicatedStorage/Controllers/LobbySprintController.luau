--!strict
--[[
	LobbySprintController (Client)
	역할: Lobby Place 에서 MainDeckScreenGui.Shift.ImageButton 으로
	      현재 타워 티어의 기본 이동속도(16 * Speed)를 2배와 1배로 전환합니다.
	      처음 읽은 WalkSpeed 를 고정하지 않고, 매번 그 기본 속도에서 다시 계산합니다.
	      키보드가 있는 PC 에서는 Left Shift 키가 같은 토글을 수행합니다.
]]

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")

local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local MintTextStyle = require(Util:WaitForChild("MintTextStyle"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))

local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local SCREEN_GUI_NAME = "MainDeckScreenGui"
local SHIFT_FRAME_NAME = "Shift"
local SHIFT_BUTTON_NAME = "ImageButton"
local ITEM_ID_SPRINT = 10002
local SPRINT_MULTIPLIER = 2
local SCREEN_GUI_WAIT_SECONDS = 30
local SPRINT_ACTION_NAME = "LobbySprintToggle"
local WALK_SPEED_EPSILON = 0.05

local LobbySprintController = {}

local isInitialized = false
local isSprinting = false
local applyingWalkSpeed = false
local characterConnections: { RBXScriptConnection } = {}

local function disconnectCharacter()
	for _, connection in characterConnections do
		connection:Disconnect()
	end
	table.clear(characterConnections)
end

local function currentBaseSpeed(): number?
	local data = PlayerDataController.get()
	if data == nil then
		return nil
	end
	return TowerTierUtil.getBaseMoveSpeed(data)
end

local function applyWalkSpeed(humanoid: Humanoid)
	if applyingWalkSpeed or humanoid.Parent == nil or humanoid.WalkSpeed <= 0 then
		return
	end

	local baseSpeed = currentBaseSpeed()
	if baseSpeed == nil then
		return
	end

	local target = baseSpeed * (if isSprinting then SPRINT_MULTIPLIER else 1)
	if math.abs(humanoid.WalkSpeed - target) < WALK_SPEED_EPSILON then
		return
	end

	applyingWalkSpeed = true
	humanoid.WalkSpeed = target
	applyingWalkSpeed = false
end

local function applyCurrentHumanoid()
	local player = Players.LocalPlayer
	local character = if player ~= nil then player.Character else nil
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid ~= nil then
		applyWalkSpeed(humanoid)
	end
end

local function bindHumanoid(humanoid: Humanoid)
	applyWalkSpeed(humanoid)
	table.insert(characterConnections, humanoid:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
		applyWalkSpeed(humanoid)
	end))
end

local function watchCharacter(character: Model)
	disconnectCharacter()

	local existing = character:FindFirstChildOfClass("Humanoid")
	if existing ~= nil then
		bindHumanoid(existing)
	end

	table.insert(characterConnections, character.ChildAdded:Connect(function(child: Instance)
		if child:IsA("Humanoid") then
			bindHumanoid(child)
		end
	end))
end

local shiftButton: ImageButton? = nil

local SPRINT_ON_COLOR = Color3.fromRGB(98, 234, 212)
local SPRINT_OFF_COLOR = Color3.fromRGB(118, 91, 159)
local SPRINT_OFF_TEXT = Color3.fromRGB(245, 247, 251)

local function syncSprintVisual()
	local button = shiftButton
	if button == nil then
		return
	end

	local stroke = button:FindFirstChildOfClass("UIStroke")
	if stroke ~= nil then
		stroke.Color = if isSprinting then SPRINT_ON_COLOR else SPRINT_OFF_COLOR
	end

	local badge = button:FindFirstChild("StateBadge")
	if badge ~= nil and badge:IsA("TextLabel") then
		badge.Text = if isSprinting then "ON" else "OFF"
		badge.BackgroundColor3 = if isSprinting then SPRINT_ON_COLOR else SPRINT_OFF_COLOR
		if isSprinting then
			MintTextStyle.apply(badge)
		else
			badge.TextColor3 = SPRINT_OFF_TEXT
			MintTextStyle.showOnDark(badge)
		end
	end
end

local function toggleSprint()
	local LoadingInputLock = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LoadingInputLock"))
	if LoadingInputLock.isLocked() then
		return
	end
	isSprinting = not isSprinting

	local player = Players.LocalPlayer
	local character = if player ~= nil then player.Character else nil
	local humanoid = if character ~= nil then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid ~= nil then
		applyWalkSpeed(humanoid)
	end
	syncSprintVisual()
end

local function bindSprintKey()
	-- GetPlatform 은 RobloxScript 권한이 없어 클라이언트에서 호출할 수 없습니다.
	-- Left Shift 는 키보드 입력이므로, 키보드가 있는 PC 에서만 연결합니다.
	if not UserInputService.KeyboardEnabled then
		return
	end

	ContextActionService:BindActionAtPriority(SPRINT_ACTION_NAME, function(
		_actionName: string,
		inputState: Enum.UserInputState,
		_input: InputObject
	)
		if UserInputService:GetFocusedTextBox() ~= nil or GuiService.MenuIsOpen then
			return Enum.ContextActionResult.Pass
		end

		if inputState == Enum.UserInputState.Begin then
			toggleSprint()
		end

		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.LeftShift)
end

local function applySprintIcon(button: ImageButton)
	local applied = ItemIconUtil.apply(button, ITEM_ID_SPRINT)
	if not applied then
		warn(`[LobbySprintController] Shift 아이템 아이콘({ITEM_ID_SPRINT}) 적용에 실패했습니다.`)
	end
	button.ImageTransparency = if applied then 0 else 1
end

local function waitForShiftButton()
	local player = Players.LocalPlayer
	if player == nil then
		return
	end

	local playerGui = player:WaitForChild("PlayerGui")
	local screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, SCREEN_GUI_WAIT_SECONDS)
	if screenGui == nil then
		warn(`[LobbySprintController] {SCREEN_GUI_NAME} 을 찾지 못했습니다.`)
		return
	end

	local shift = screenGui:WaitForChild(SHIFT_FRAME_NAME, SCREEN_GUI_WAIT_SECONDS)
	if shift == nil then
		warn(`[LobbySprintController] {SHIFT_FRAME_NAME} 을 찾지 못했습니다.`)
		return
	end

	local button = shift:WaitForChild(SHIFT_BUTTON_NAME, SCREEN_GUI_WAIT_SECONDS)
	if button == nil or not button:IsA("ImageButton") then
		warn(`[LobbySprintController] {SHIFT_FRAME_NAME}.{SHIFT_BUTTON_NAME} ImageButton 을 찾지 못했습니다.`)
		return
	end

	shiftButton = button
	applySprintIcon(button)
	syncSprintVisual()
	button.Activated:Connect(toggleSprint)
end

function LobbySprintController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	local player = Players.LocalPlayer
	if player == nil then
		return
	end

	if player.Character ~= nil then
		watchCharacter(player.Character)
	end
	player.CharacterAdded:Connect(watchCharacter)
	PlayerDataController.onChanged(applyCurrentHumanoid)
	task.spawn(waitForShiftButton)
	bindSprintKey()
end

return LobbySprintController
