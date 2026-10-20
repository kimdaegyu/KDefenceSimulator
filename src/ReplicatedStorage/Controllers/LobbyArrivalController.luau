--!strict
--[[
	LobbyArrivalController (Client)
	역할: 로비에 들어온 뒤, 이 플레이어의 일반 지역 진행에 맞는 AreaBase 를 바라보게 합니다.
	      위치가 아니라 방향만 바꿉니다. 12지역 10스테이지 클리어 후에는 바꾸지 않습니다.
	      캐릭터 회전과 카메라 고정은 잠시 주석 처리되어 있습니다.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")

local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local AREAS_FOLDER_NAME = "Areas"
local AREA_BASE_NAME = "AreaBase"
local WAIT_SECONDS = 20
-- local CAMERA_STEP_NAME = "LobbyArrivalFacing"
-- local CAMERA_HOLD_FRAMES = 5
local MIN_FLAT_DISTANCE = 1
-- local DEFAULT_CAMERA_DISTANCE = 12

local LobbyArrivalController = {}

local isInitialized = false
local didApply = false
local facingReady = false
local readyListeners: { () -> () } = {}

local function notifyReady()
	if facingReady then
		return
	end
	facingReady = true
	local pending = readyListeners
	readyListeners = {}
	for _, listener in pending do
		task.spawn(listener)
	end
end

local function baseWorldPosition(instance: Instance): Vector3?
	if instance:IsA("BasePart") then
		return instance.Position
	end
	if instance:IsA("Model") then
		return instance:GetPivot().Position
	end

	return nil
end

local function waitForAreaBase(areaId: number): Instance?
	local areas = Workspace:WaitForChild(AREAS_FOLDER_NAME, WAIT_SECONDS)
	if areas == nil then
		return nil
	end

	local folder = areas:WaitForChild(`Area{areaId}`, WAIT_SECONDS)
	if folder == nil then
		return nil
	end

	local base = folder:WaitForChild(AREA_BASE_NAME, WAIT_SECONDS)
	if base == nil then
		return nil
	end

	return base
end

local function faceAreaBase(character: Model, target: Vector3)
	local pivot = character:GetPivot()
	local flatTarget = Vector3.new(target.X, pivot.Position.Y, target.Z)
	if (flatTarget - pivot.Position).Magnitude < MIN_FLAT_DISTANCE then
		return
	end

	-- 진행 중인 지역에 맞춰 캐릭터와 카메라를 돌리는 처리는 잠시 끕니다.
	-- local facing = CFrame.lookAt(pivot.Position, flatTarget)
	-- character:PivotTo(facing)
	--
	-- local root = character:FindFirstChild("HumanoidRootPart")
	-- if root == nil or not root:IsA("BasePart") then
	-- 	return
	-- end
	--
	-- local humanoid = character:FindFirstChildOfClass("Humanoid")
	-- local camera = Workspace.CurrentCamera
	-- local focus = root.Position + Vector3.new(0, 2, 0)
	-- local look = facing.LookVector
	-- local distance = DEFAULT_CAMERA_DISTANCE
	-- if camera ~= nil then
	-- 	local currentDistance = (camera.CFrame.Position - focus).Magnitude
	-- 	if currentDistance >= 6 and currentDistance <= 28 then
	-- 		distance = currentDistance
	-- 	end
	-- end
	-- local cameraPosition = focus - look * distance + Vector3.new(0, math.clamp(distance * 0.35, 4, 10), 0)
	-- local cameraCFrame = CFrame.lookAt(cameraPosition, focus + look * 24)
	--
	-- local frames = 0
	-- RunService:BindToRenderStep(CAMERA_STEP_NAME, Enum.RenderPriority.Camera.Value + 1, function()
	-- 	frames += 1
	-- 	local currentCamera = Workspace.CurrentCamera
	-- 	if currentCamera ~= nil and character.Parent ~= nil then
	-- 		if humanoid ~= nil then
	-- 			currentCamera.CameraSubject = humanoid
	-- 		end
	-- 		currentCamera.CFrame = cameraCFrame
	-- 	end
	-- 	if frames >= CAMERA_HOLD_FRAMES then
	-- 		RunService:UnbindFromRenderStep(CAMERA_STEP_NAME)
	-- 	end
	-- end)
end

local function applyFacing(areaId: number)
	task.spawn(function()
		local base = waitForAreaBase(areaId)
		if base == nil then
			warn(`[LobbyArrivalController] Workspace.Areas.Area{areaId}.AreaBase 를 찾지 못했습니다.`)
			notifyReady()
			return
		end

		local target = baseWorldPosition(base)
		if target == nil then
			warn(`[LobbyArrivalController] Area{areaId}.AreaBase 의 위치를 읽지 못했습니다.`)
			notifyReady()
			return
		end

		local player = Players.LocalPlayer
		local character = player.Character
		if character == nil then
			character = player.CharacterAdded:Wait()
		end

		local root = character:WaitForChild("HumanoidRootPart", WAIT_SECONDS)
		if root == nil or player.Character ~= character then
			notifyReady()
			return
		end

		RunService.Heartbeat:Wait()
		RunService.Heartbeat:Wait()
		if player.Character ~= character then
			notifyReady()
			return
		end

		faceAreaBase(character, target)
		notifyReady()
	end)
end

local function applyFromData(data: PlayerDataController.PlayerData)
	if didApply then
		return
	end
	didApply = true

	local areaId = AreaProgress.getLobbyFacingAreaId(data)
	if areaId == nil then
		notifyReady()
		return
	end

	applyFacing(areaId)
end

function LobbyArrivalController.onReady(listener: () -> ())
	if facingReady then
		task.spawn(listener)
		return
	end
	table.insert(readyListeners, listener)
end

function LobbyArrivalController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	local existing = PlayerDataController.get()
	if existing ~= nil then
		applyFromData(existing)
		return
	end

	local disconnect: (() -> ())? = nil
	disconnect = PlayerDataController.onChanged(function(data)
		if disconnect ~= nil then
			disconnect()
			disconnect = nil
		end
		applyFromData(data)
	end)
end

return LobbyArrivalController
