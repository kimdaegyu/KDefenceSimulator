--!strict
--[[
	InputMode
	역할: 지금 전투 조작에 쓰는 입력 장치를 알려 줍니다.
	      터치 지원 여부만으로 PC를 판단하지 않습니다.
	      마우스 이동과 스틱의 미세한 흔들림은 모드를 바꾸지 않습니다.
]]

local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

export type Mode = "Keyboard" | "Touch" | "Gamepad"

type Listener = (Mode) -> ()

local THUMBSTICK_DEADZONE = 0.35

local InputMode = {}

local mode: Mode = "Keyboard"
local listeners: { Listener } = {}
local started = false

local function isGamepad(inputType: Enum.UserInputType): boolean
	return string.sub(inputType.Name, 1, 7) == "Gamepad"
end

local function thumbstickEngaged(input: InputObject): boolean
	if input.KeyCode ~= Enum.KeyCode.Thumbstick1 and input.KeyCode ~= Enum.KeyCode.Thumbstick2 then
		return true
	end

	local position = input.Position
	return math.sqrt(position.X * position.X + position.Y * position.Y) >= THUMBSTICK_DEADZONE
end

local function classify(input: InputObject): Mode?
	local inputType = input.UserInputType
	if inputType == Enum.UserInputType.Touch then
		return "Touch"
	end
	if inputType == Enum.UserInputType.Keyboard then
		return "Keyboard"
	end
	if inputType == Enum.UserInputType.MouseButton1
		or inputType == Enum.UserInputType.MouseButton2
		or inputType == Enum.UserInputType.MouseButton3
		or inputType == Enum.UserInputType.MouseWheel
	then
		return "Keyboard"
	end
	if inputType == Enum.UserInputType.MouseMovement then
		return nil
	end
	if isGamepad(inputType) and thumbstickEngaged(input) then
		return "Gamepad"
	end
	return nil
end

local function preferredMode(): Mode
	local preferred = UserInputService.PreferredInput
	if preferred == Enum.PreferredInput.Touch then
		return "Touch"
	end
	if preferred == Enum.PreferredInput.Gamepad then
		return "Gamepad"
	end
	return "Keyboard"
end

local function notify(nextMode: Mode)
	if mode == nextMode then
		return
	end

	mode = nextMode
	for _, listener in table.clone(listeners) do
		task.spawn(listener, nextMode)
	end
end

local function consider(input: InputObject)
	local nextMode = classify(input)
	if nextMode ~= nil then
		notify(nextMode)
	end
end

local function start()
	if started or not RunService:IsClient() then
		return
	end

	started = true
	mode = preferredMode()
	UserInputService.InputBegan:Connect(function(input: InputObject, _gameProcessed: boolean)
		consider(input)
	end)
	UserInputService.InputChanged:Connect(function(input: InputObject, _gameProcessed: boolean)
		consider(input)
	end)
end

function InputMode.get(): Mode
	start()
	return mode
end

function InputMode.isKeyboard(): boolean
	return InputMode.get() == "Keyboard"
end

function InputMode.onChanged(listener: Listener): () -> ()
	start()
	table.insert(listeners, listener)
	task.defer(listener, mode)
	return function()
		local index = table.find(listeners, listener)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

return InputMode
