--!strict
--[[
	UnitViewportPreviewUtil
	역할: ViewportFrame 에 UnitModelBuilder 기반 3D 유닛 미리보기를 표시합니다.
	      카메라는 유닛 정면 약간 위에서 시작하며, UnitFrame 드래그로 Orbit 회전합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")

local UnitModelBuilder = require(Util:WaitForChild("UnitModelBuilder"))
local UnitAnimationUtil = require(Util:WaitForChild("UnitAnimationUtil"))
local UnitFaceUtil = require(Util:WaitForChild("UnitFaceUtil"))

local UnitViewportPreviewUtil = {}

local WORLD_MODEL_NAME = "PreviewWorldModel"
local CAMERA_NAME = "PreviewCamera"
local PREVIEW_INSTANCE_ID = -1

local CAMERA_DISTANCE = 6
local INITIAL_YAW_DEGREES = 0
local INITIAL_PITCH_DEGREES = 12
local MIN_PITCH_DEGREES = -75
local MAX_PITCH_DEGREES = 75
local YAW_SENSITIVITY = 0.45
local PITCH_SENSITIVITY = 0.45

type PreviewState = {
	WorldModel: WorldModel,
	Camera: Camera,
	Model: Model?,
	YawDegrees: number,
	PitchDegrees: number,
	Distance: number,
	DragInput: InputObject?,
	LastMousePosition: Vector2?,
	Connections: { RBXScriptConnection },
}

local previews: { [ViewportFrame]: PreviewState } = {}

local function disconnectAll(connections: { RBXScriptConnection })
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
end

local function getRootPart(model: Model): BasePart?
	local primaryPart = model.PrimaryPart
	if primaryPart ~= nil then
		return primaryPart
	end

	local rootPart = model:FindFirstChild("HumanoidRootPart")
	if rootPart ~= nil and rootPart:IsA("BasePart") then
		return rootPart
	end

	return nil
end

local function getLookTarget(model: Model): Vector3
	local rootPart = getRootPart(model)
	if rootPart ~= nil then
		return rootPart.Position
	end

	local boundingCFrame, _boundingSize = model:GetBoundingBox()
	return boundingCFrame.Position
end

local function getCharacterCFrame(model: Model): CFrame
	local rootPart = getRootPart(model)
	if rootPart ~= nil then
		return rootPart.CFrame
	end

	return CFrame.new(getLookTarget(model))
end

local function clampPitch(pitchDegrees: number): number
	return math.clamp(pitchDegrees, MIN_PITCH_DEGREES, MAX_PITCH_DEGREES)
end

local function getLocalCameraOffset(yawDegrees: number, pitchDegrees: number, distance: number): Vector3
	local yawRadians = math.rad(yawDegrees)
	local pitchRadians = math.rad(pitchDegrees)
	local horizontalRadius = math.cos(pitchRadians) * distance

	-- R15 local -Z is LookVector (face). yaw=0, pitch>0 => 정면 약간 위.
	return Vector3.new(
		horizontalRadius * math.sin(yawRadians),
		math.sin(pitchRadians) * distance,
		-horizontalRadius * math.cos(yawRadians)
	)
end

local function updateOrbitCamera(state: PreviewState)
	local model = state.Model
	if model == nil then
		return
	end

	local target = getLookTarget(model)
	local characterCFrame = getCharacterCFrame(model)
	local worldOffset = characterCFrame:VectorToWorldSpace(
		getLocalCameraOffset(state.YawDegrees, state.PitchDegrees, state.Distance)
	)
	state.Camera.CFrame = CFrame.lookAt(target + worldOffset, target)
end

local function isDragInputType(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch
end

local function resolveDragHost(viewportFrame: ViewportFrame, dragHost: GuiObject?): GuiObject
	if dragHost ~= nil then
		return dragHost
	end

	local parent = viewportFrame.Parent
	if parent ~= nil and parent:IsA("GuiObject") then
		return parent
	end

	return viewportFrame
end

local function prepareInputGui(guiObject: GuiObject)
	guiObject.Active = true
	guiObject.Selectable = false
end

local function bindOrbitDrag(viewportFrame: ViewportFrame, dragHost: GuiObject, state: PreviewState)
	local function applyDragDelta(delta: Vector3)
		if delta.X == 0 and delta.Y == 0 then
			return
		end

		state.YawDegrees -= delta.X * YAW_SENSITIVITY
		state.PitchDegrees = clampPitch(state.PitchDegrees - delta.Y * PITCH_SENSITIVITY)
		updateOrbitCamera(state)
	end

	local function resolveDelta(input: InputObject): Vector3
		if input.Delta.Magnitude > 0 then
			return input.Delta
		end

		local current = UserInputService:GetMouseLocation()
		local last = state.LastMousePosition
		state.LastMousePosition = current
		if last == nil then
			return Vector3.zero
		end

		local diff = current - last
		return Vector3.new(diff.X, diff.Y, 0)
	end

	local function onDragBegan(input: InputObject)
		if not isDragInputType(input) then
			return
		end

		state.DragInput = input
		state.LastMousePosition = UserInputService:GetMouseLocation()
	end

	local function onDragEnded(input: InputObject)
		if state.DragInput == input then
			state.DragInput = nil
			state.LastMousePosition = nil
		end
	end

	prepareInputGui(dragHost)
	prepareInputGui(viewportFrame)

	table.insert(state.Connections, dragHost.InputBegan:Connect(onDragBegan))
	table.insert(state.Connections, viewportFrame.InputBegan:Connect(onDragBegan))
	table.insert(state.Connections, dragHost.InputEnded:Connect(onDragEnded))
	table.insert(state.Connections, viewportFrame.InputEnded:Connect(onDragEnded))
	table.insert(
		state.Connections,
		UserInputService.InputEnded:Connect(onDragEnded)
	)
	table.insert(
		state.Connections,
		UserInputService.InputChanged:Connect(function(input: InputObject)
			if state.DragInput == nil then
				return
			end

			if input.UserInputType == Enum.UserInputType.MouseMovement then
				applyDragDelta(resolveDelta(input))
				return
			end

			if input.UserInputType == Enum.UserInputType.Touch and input == state.DragInput then
				applyDragDelta(resolveDelta(input))
			end
		end)
	)
end

local function ensurePreviewWorld(viewportFrame: ViewportFrame, dragHost: GuiObject?): PreviewState
	local existing = previews[viewportFrame]
	if existing ~= nil then
		return existing
	end

	local worldModelInstance = viewportFrame:FindFirstChild(WORLD_MODEL_NAME)
	local worldModel: WorldModel
	if worldModelInstance ~= nil and worldModelInstance:IsA("WorldModel") then
		worldModel = worldModelInstance
	else
		local created = Instance.new("WorldModel")
		created.Name = WORLD_MODEL_NAME
		created.Parent = viewportFrame
		worldModel = created
	end

	local cameraInstance = viewportFrame:FindFirstChild(CAMERA_NAME)
	local camera: Camera
	if cameraInstance ~= nil and cameraInstance:IsA("Camera") then
		camera = cameraInstance
	else
		local created = Instance.new("Camera")
		created.Name = CAMERA_NAME
		created.Parent = viewportFrame
		camera = created
	end
	viewportFrame.CurrentCamera = camera

	local state: PreviewState = {
		WorldModel = worldModel,
		Camera = camera,
		Model = nil,
		YawDegrees = INITIAL_YAW_DEGREES,
		PitchDegrees = INITIAL_PITCH_DEGREES,
		Distance = CAMERA_DISTANCE,
		DragInput = nil,
		LastMousePosition = nil,
		Connections = {},
	}
	previews[viewportFrame] = state
	bindOrbitDrag(viewportFrame, resolveDragHost(viewportFrame, dragHost), state)

	return state
end

function UnitViewportPreviewUtil.clear(viewportFrame: ViewportFrame)
	local state = previews[viewportFrame]
	if state == nil then
		return
	end

	disconnectAll(state.Connections)

	if state.Model ~= nil then
		UnitAnimationUtil.stopUnitAnimation(state.Model)
		UnitFaceUtil.stopSmileExpression(state.Model)
		state.Model:Destroy()
	end

	state.WorldModel:Destroy()
	if state.Camera.Parent ~= nil then
		state.Camera:Destroy()
	end
	previews[viewportFrame] = nil
end

function UnitViewportPreviewUtil.setVisible(viewportFrame: ViewportFrame, visible: boolean)
	viewportFrame.Visible = visible
end

function UnitViewportPreviewUtil.showUnit(viewportFrame: ViewportFrame, unitId: number, dragHost: GuiObject?)
	local state = ensurePreviewWorld(viewportFrame, dragHost)

	if state.Model ~= nil then
		UnitAnimationUtil.stopUnitAnimation(state.Model)
		UnitFaceUtil.stopSmileExpression(state.Model)
		state.Model:Destroy()
		state.Model = nil
	end

	local model = UnitModelBuilder.createUnitModel(unitId, PREVIEW_INSTANCE_ID)
	if model == nil then
		return
	end

	state.YawDegrees = INITIAL_YAW_DEGREES
	state.PitchDegrees = INITIAL_PITCH_DEGREES

	UnitModelBuilder.presentModel(model, state.WorldModel, {
		surfaceY = 0,
		yawDegrees = 0,
		standX = 0,
		standZ = 0,
	})
	state.Model = model

	updateOrbitCamera(state)
	UnitAnimationUtil.playIdleAnimation(model)
	UnitFaceUtil.applySmileExpression(model)
end

function UnitViewportPreviewUtil.preloadUnits(unitIds: { number })
	task.spawn(function()
		for _, unitId in unitIds do
			UnitModelBuilder.preloadUnit(unitId)
		end
	end)
end

return UnitViewportPreviewUtil
