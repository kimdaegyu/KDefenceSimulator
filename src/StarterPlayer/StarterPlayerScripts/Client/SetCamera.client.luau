--!strict
--[[
	SetCamera (Client)
	역할: 캐릭터를 따라가는 고정 오프셋 TopView 카메라.
	      - 위치: 캐릭터 기준 위 +70, 뒤 +5 (월드 고정 오프셋)
	      - 각도: 캐릭터를 바라보는 방향 고정 (회전 없음)
]]

--[[
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer
local camera = Workspace.CurrentCamera

-- 캐릭터 기준 카메라 오프셋 (월드 좌표, 회전 없음)
local OFFSET_UP = 80
local OFFSET_BACK = 10 -- Roblox 기준 뒤쪽(+Z)

local followTarget: BasePart? = nil

local function getCamera(): Camera
	local currentCamera = Workspace.CurrentCamera
	if currentCamera == nil then
		error("[SetCamera] CurrentCamera is nil.")
	end

	camera = currentCamera
	return camera
end

local function getCharacterRoot(): BasePart?
	local character = player.Character
	if character == nil then
		return nil
	end

	local root = character:FindFirstChild("HumanoidRootPart") :: BasePart?
	return root
end

local function applyFollowCamera()
	local root = followTarget
	if root == nil then
		root = getCharacterRoot()
	end

	if root == nil then
		return
	end

	local targetPosition = root.Position
	local cameraPosition = targetPosition + Vector3.new(0, OFFSET_UP, OFFSET_BACK)

	local activeCamera = getCamera()
	activeCamera.CameraType = Enum.CameraType.Scriptable
	activeCamera.CameraSubject = nil
	activeCamera.CFrame = CFrame.lookAt(cameraPosition, targetPosition)
end

local function onCharacterAdded(character: Model)
	local root = character:WaitForChild("HumanoidRootPart") :: BasePart
	followTarget = root

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.CameraOffset = Vector3.zero
	end

	applyFollowCamera()
end

local function onCharacterRemoving()
	followTarget = nil
end

RunService:BindToRenderStep("FollowCamera", Enum.RenderPriority.Camera.Value + 1, function()
	applyFollowCamera()
end)


player.CharacterAdded:Connect(onCharacterAdded)
player.CharacterRemoving:Connect(onCharacterRemoving)

Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	applyFollowCamera()
end)

if player.Character then
	onCharacterAdded(player.Character)
end
]]
