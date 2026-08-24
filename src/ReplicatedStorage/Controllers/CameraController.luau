--!strict
--[[
	CameraController (Client)
	역할: 인게임 카메라를 기본 뷰로 시작하고, 줌·회전 입력을 받습니다.
	      리셋 시 지정된 기본 높이·각도로 되돌립니다.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer

-- 인게임 시작 기본 뷰. 카메라는 캐릭터 뒤(+Z)에서 적 진영(-Z)을 봅니다.
local DEFAULT_HEIGHT = 45
local DEFAULT_PITCH_DEGREES = 50
local DEFAULT_YAW_DEGREES = 0
local DEFAULT_RADIUS = DEFAULT_HEIGHT / math.sin(math.rad(DEFAULT_PITCH_DEGREES))

local MIN_PITCH_DEGREES = 20
local MAX_PITCH_DEGREES = 80
local MIN_RADIUS = DEFAULT_RADIUS * 0.45
local MAX_RADIUS = DEFAULT_RADIUS * 2.4
local ZOOM_STEP = 0.12
local ROTATE_SENSITIVITY = 0.28
local TOUCH_ROTATE_SENSITIVITY = 0.35

local CameraController = {}

local isInitialized = false
local followTarget: BasePart? = nil
local pitchDegrees = DEFAULT_PITCH_DEGREES
local yawDegrees = DEFAULT_YAW_DEGREES
local radius = DEFAULT_RADIUS
local isRotating = false
local activeTouches: { [InputObject]: boolean } = {}
local lastPinchDistance: number? = nil
local lastPinchAngle: number? = nil
local lastTouchPosition: Vector2? = nil
local lastTouchInput: InputObject? = nil
local isPlacementInputActive = false
local isInputLocked = false
local cameraTween: {
	StartPitch: number,
	StartYaw: number,
	StartRadius: number,
	StartClock: number,
	Duration: number,
}? = nil

local function getCamera(): Camera
	local currentCamera = Workspace.CurrentCamera
	if currentCamera == nil then
		error("[CameraController] CurrentCamera is nil.")
	end

	return currentCamera
end

local function getCharacterRoot(): BasePart?
	local character = player.Character
	if character == nil then
		return nil
	end

	return character:FindFirstChild("HumanoidRootPart") :: BasePart?
end

local function getFocusPosition(): Vector3?
	local root = followTarget
	if root == nil then
		root = getCharacterRoot()
	end

	if root == nil then
		return nil
	end

	return root.Position
end

local function lerpDegrees(from: number, to: number, alpha: number): number
	local delta = (to - from + 180) % 360 - 180
	return from + delta * alpha
end

local function resetToDefaultValues()
	pitchDegrees = DEFAULT_PITCH_DEGREES
	yawDegrees = DEFAULT_YAW_DEGREES
	radius = DEFAULT_RADIUS
end

local function stepCameraTween()
	local tween = cameraTween
	if tween == nil then
		return
	end

	local alpha = if tween.Duration <= 0
		then 1
		else math.clamp((os.clock() - tween.StartClock) / tween.Duration, 0, 1)
	local eased = 1 - (1 - alpha) * (1 - alpha)
	pitchDegrees = tween.StartPitch + (DEFAULT_PITCH_DEGREES - tween.StartPitch) * eased
	yawDegrees = lerpDegrees(tween.StartYaw, DEFAULT_YAW_DEGREES, eased)
	radius = tween.StartRadius + (DEFAULT_RADIUS - tween.StartRadius) * eased
	if alpha >= 1 then
		resetToDefaultValues()
		cameraTween = nil
	end
end

local function applyCamera()
	stepCameraTween()
	local focus = getFocusPosition()
	if focus == nil then
		return
	end

	local pitch = math.rad(pitchDegrees)
	local yaw = math.rad(yawDegrees)
	local offset = Vector3.new(
		math.sin(yaw) * math.cos(pitch),
		math.sin(pitch),
		math.cos(yaw) * math.cos(pitch)
	) * radius

	local activeCamera = getCamera()
	activeCamera.CameraType = Enum.CameraType.Scriptable
	activeCamera.CameraSubject = nil
	activeCamera.CFrame = CFrame.lookAt(focus + offset, focus)
end

local function applyZoom(scrollSteps: number)
	local zoomFactor = 1 - scrollSteps * ZOOM_STEP
	radius = math.clamp(radius * zoomFactor, MIN_RADIUS, MAX_RADIUS)
	applyCamera()
end

local function applyRotate(deltaPixels: Vector2, sensitivity: number)
	yawDegrees -= deltaPixels.X * sensitivity
	pitchDegrees = math.clamp(pitchDegrees + deltaPixels.Y * sensitivity, MIN_PITCH_DEGREES, MAX_PITCH_DEGREES)
	applyCamera()
end

local function countTouches(): number
	local count = 0
	for _ in activeTouches do
		count += 1
	end
	return count
end

local function getTouchPositions(): { Vector2 }
	local positions = {}
	for input in activeTouches do
		table.insert(positions, Vector2.new(input.Position.X, input.Position.Y))
	end
	return positions
end

local function setRotating(nextRotating: boolean)
	isRotating = nextRotating
	if isRotating then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
	else
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end
end

local function onCharacterAdded(character: Model)
	local root = character:WaitForChild("HumanoidRootPart") :: BasePart
	followTarget = root

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.CameraOffset = Vector3.zero
	end

	resetToDefaultValues()
	applyCamera()
end

local function bindInput()
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if isInputLocked or gameProcessed then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			setRotating(true)
		elseif input.UserInputType == Enum.UserInputType.Touch then
			if isPlacementInputActive then
				return
			end
			activeTouches[input] = true
			if countTouches() == 1 then
				lastTouchInput = input
				lastTouchPosition = Vector2.new(input.Position.X, input.Position.Y)
			else
				lastTouchInput = nil
				lastTouchPosition = nil
			end
		end
	end)

	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton2 then
			setRotating(false)
		elseif input.UserInputType == Enum.UserInputType.Touch then
			activeTouches[input] = nil
			if input == lastTouchInput then
				lastTouchInput = nil
				lastTouchPosition = nil
			end
			if countTouches() < 2 then
				lastPinchDistance = nil
				lastPinchAngle = nil
			end
		end
	end)

	UserInputService.InputChanged:Connect(function(input, gameProcessed)
		if isInputLocked then
			return
		end

		if input.UserInputType == Enum.UserInputType.MouseWheel then
			applyZoom(input.Position.Z)
			return
		end

		if gameProcessed then
			return
		end

		if isRotating and input.UserInputType == Enum.UserInputType.MouseMovement then
			applyRotate(Vector2.new(input.Delta.X, input.Delta.Y), ROTATE_SENSITIVITY)
			return
		end

		if input.UserInputType ~= Enum.UserInputType.Touch or activeTouches[input] == nil then
			return
		end
		if isPlacementInputActive then
			return
		end

		local positions = getTouchPositions()
		if #positions >= 2 then
			local delta = positions[1] - positions[2]
			local distance = delta.Magnitude
			local angle = math.atan2(delta.Y, delta.X)

			if lastPinchDistance ~= nil and lastPinchDistance > 0 then
				radius = math.clamp(radius * (lastPinchDistance / distance), MIN_RADIUS, MAX_RADIUS)
			end
			if lastPinchAngle ~= nil then
				yawDegrees += math.deg(angle - lastPinchAngle)
			end

			lastPinchDistance = distance
			lastPinchAngle = angle
			applyCamera()
			return
		end

		if lastTouchInput == input and lastTouchPosition ~= nil then
			local current = Vector2.new(input.Position.X, input.Position.Y)
			applyRotate(current - lastTouchPosition, TOUCH_ROTATE_SENSITIVITY)
			lastTouchPosition = current
		end
	end)
end

function CameraController.resetToDefault()
	if isInputLocked then
		return
	end
	cameraTween = nil
	resetToDefaultValues()
	applyCamera()
end

function CameraController.setInputLocked(isLocked: boolean)
	isInputLocked = isLocked
	if isLocked then
		setRotating(false)
		table.clear(activeTouches)
		lastPinchDistance = nil
		lastPinchAngle = nil
		lastTouchPosition = nil
		lastTouchInput = nil
	end
end

function CameraController.tweenToDefault(duration: number)
	cameraTween = {
		StartPitch = pitchDegrees,
		StartYaw = yawDegrees,
		StartRadius = radius,
		StartClock = os.clock(),
		Duration = math.max(0, duration),
	}
	applyCamera()
end

function CameraController.setPlacementInputActive(isActive: boolean)
	isPlacementInputActive = isActive
	if isActive then
		table.clear(activeTouches)
		lastPinchDistance = nil
		lastPinchAngle = nil
		lastTouchPosition = nil
		lastTouchInput = nil
	end
end

function CameraController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	resetToDefaultValues()
	bindInput()

	RunService:BindToRenderStep("IngameCamera", Enum.RenderPriority.Camera.Value + 1, applyCamera)

	player.CharacterAdded:Connect(onCharacterAdded)
	player.CharacterRemoving:Connect(function()
		followTarget = nil
	end)

	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(applyCamera)

	if player.Character then
		onCharacterAdded(player.Character)
	end
end

return CameraController
