--!strict
--[[
	LobbyArrowController (Client)
	역할: 1지역 발판으로 향하는 바닥 화살표를 안내창과 따로 유지합니다.
	      안내를 닫아도 첫 입장 전에는 남고, 입장 성공 뒤에는 다시 나오지 않습니다.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")

local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local DialogueRules = require(Shared:WaitForChild("DialogueRules"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local TutorialData = require(Shared:WaitForChild("TutorialData"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local WAIT_SECONDS = 20
local FIRST_AREA_KEY = "FirstArea"
local MAX_CHEVRONS = 160
local SPACING = 3.4
local START_DISTANCE = 3.8
local END_GAP = 2
local ARM_LENGTH = 2.15
local ARM_ANGLE = math.rad(38)
local ARROW_COLOR = Color3.fromRGB(236, 206, 48)

local LobbyArrowController = {}

local isInitialized = false
local traveling = false
local buildToken = 0
local arrowFolder: Folder? = nil
local pathRetries = 0
local targetInstance: Instance? = nil
local followConnection: RBXScriptConnection? = nil
local chevrons: { Model } = {}

local function worldPosition(instance: Instance): Vector3?
	if instance:IsA("BasePart") then
		return instance.Position
	end
	if instance:IsA("Model") then
		return instance:GetPivot().Position
	end
	return nil
end

local function disconnectFollow()
	if followConnection ~= nil then
		followConnection:Disconnect()
		followConnection = nil
	end
	table.clear(chevrons)
	targetInstance = nil
end

local function clearArrow()
	buildToken += 1
	pathRetries = 0
	disconnectFollow()
	local folder = arrowFolder
	arrowFolder = nil
	if folder ~= nil then
		folder:Destroy()
	end
end

local function hasNormalClear(): boolean
	local data = PlayerDataController.get()
	if data == nil then
		return false
	end
	for _, areaId in AreaProgress.getNormalAreaIds() do
		if DialogueRules.areaHasClear(data, areaId) then
			return true
		end
	end
	return false
end

local function shouldShow(): boolean
	if traveling or hasNormalClear() then
		return false
	end
	local data = PlayerDataController.get()
	if data == nil then
		return false
	end
	return not PlayerDataSchema.getTutorialRecord(data, FIRST_AREA_KEY).ActionDone
end

local function arrowTargetPath(): string?
	local group = TutorialData.getGroupByKey(FIRST_AREA_KEY)
	if group == nil or group.ArrowPolicy ~= "UntilFirstAreaEntered" or group.ArrowTarget == "" then
		return nil
	end
	return group.ArrowTarget
end

local function resolvePath(path: string): Instance?
	local current: Instance = Workspace
	local parts = string.split(path, ".")
	local startIndex = if parts[1] == "Workspace" then 2 else 1
	for index = startIndex, #parts do
		local child = current:WaitForChild(parts[index], WAIT_SECONDS)
		if child == nil then
			return nil
		end
		current = child
	end
	return current
end

local function createChevron(parent: Folder, index: number): Model
	local model = Instance.new("Model")
	model.Name = `Chevron_{index}`

	local pivot = Instance.new("Part")
	pivot.Name = "Pivot"
	pivot.Size = Vector3.new(0.2, 0.2, 0.2)
	pivot.Transparency = 1
	pivot.Anchored = true
	pivot.CanCollide = false
	pivot.CanQuery = false
	pivot.CanTouch = false
	pivot.CastShadow = false
	pivot.CFrame = CFrame.new()
	pivot.Parent = model

	local tip = Vector3.new(0, 0.06, -0.15)
	for side = -1, 1, 2 do
		local wing = Instance.new("Part")
		wing.Name = if side < 0 then "Left" else "Right"
		wing.Size = Vector3.new(ARM_LENGTH, 0.1, 0.52)
		wing.Color = ARROW_COLOR
		wing.Material = Enum.Material.Neon
		wing.Anchored = true
		wing.CanCollide = false
		wing.CanQuery = false
		wing.CanTouch = false
		wing.CastShadow = false
		wing.TopSurface = Enum.SurfaceType.Smooth
		wing.BottomSurface = Enum.SurfaceType.Smooth
		local backward = Vector3.new(side * math.sin(ARM_ANGLE), 0, math.cos(ARM_ANGLE))
		local center = tip + backward * (ARM_LENGTH * 0.46)
		wing.CFrame = CFrame.lookAt(center, center + backward) * CFrame.Angles(0, math.rad(90), 0)
		wing.Parent = model
	end

	model.PrimaryPart = pivot
	model.Parent = parent
	return model
end

local function setChevronVisible(model: Model, visible: boolean)
	for _, child in model:GetChildren() do
		if child:IsA("BasePart") and child.Name ~= "Pivot" then
			child.Transparency = if visible then 0 else 1
		end
	end
end

local function groundAt(position: Vector3, ignore: { Instance }): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	local origin = Vector3.new(position.X, position.Y + 12, position.Z)
	local hit = Workspace:Raycast(origin, Vector3.new(0, -40, 0), params)
	if hit == nil then
		return Vector3.new(position.X, position.Y - 2.6, position.Z)
	end
	return hit.Position + Vector3.new(0, 0.04, 0)
end

local function updateChevrons()
	local folder = arrowFolder
	local target = targetInstance
	local player = Players.LocalPlayer
	local character = if player ~= nil then player.Character else nil
	local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil
	if folder == nil or target == nil or root == nil or not root:IsA("BasePart") or not shouldShow() then
		for _, chevron in chevrons do
			setChevronVisible(chevron, false)
		end
		return
	end

	local targetPosition = worldPosition(target)
	if targetPosition == nil then
		return
	end

	local flat = Vector3.new(targetPosition.X - root.Position.X, 0, targetPosition.Z - root.Position.Z)
	local distance = flat.Magnitude
	local count = 0
	local direction = Vector3.zero
	local available = distance - START_DISTANCE - END_GAP
	if distance > 0.5 and available > 0.4 then
		direction = flat.Unit
		count = math.min(MAX_CHEVRONS, math.floor(available / SPACING) + 1)
	end

	while #chevrons < count do
		local created = createChevron(folder, #chevrons + 1)
		setChevronVisible(created, false)
		table.insert(chevrons, created)
	end

	local ignore = { folder, character }
	for index, chevron in chevrons do
		if index > count then
			setChevronVisible(chevron, false)
			continue
		end
		local along = START_DISTANCE + (index - 1) * SPACING
		local flatPoint = Vector3.new(root.Position.X, root.Position.Y, root.Position.Z) + direction * along
		local ground = groundAt(flatPoint, ignore)
		local ahead = ground + direction
		chevron:PivotTo(CFrame.lookAt(ground, Vector3.new(ahead.X, ground.Y, ahead.Z)))
		setChevronVisible(chevron, true)
	end
end

local function build()
	if arrowFolder ~= nil or not shouldShow() then
		return
	end
	local path = arrowTargetPath()
	if path == nil then
		return
	end

	buildToken += 1
	local token = buildToken
	task.spawn(function()
		local player = Players.LocalPlayer
		local character = if player ~= nil then player.Character else nil
		if character == nil then
			return
		end
		local root = character:WaitForChild("HumanoidRootPart", WAIT_SECONDS)
		local target = resolvePath(path)
		if token ~= buildToken or not shouldShow() or root == nil or not root:IsA("BasePart") then
			return
		end
		if target == nil then
			if pathRetries < 1 then
				pathRetries += 1
				task.delay(5, function()
					if token == buildToken and shouldShow() and arrowFolder == nil then
						build()
					end
				end)
			end
			return
		end
		if worldPosition(target) == nil or token ~= buildToken then
			return
		end
		pathRetries = 0

		local folder = Instance.new("Folder")
		folder.Name = "TutorialAreaArrow"
		folder.Parent = Workspace
		if token ~= buildToken then
			folder:Destroy()
			return
		end

		arrowFolder = folder
		targetInstance = target
		table.clear(chevrons)
		followConnection = RunService.Heartbeat:Connect(updateChevrons)
		updateChevrons()
		root.Destroying:Connect(function()
			if arrowFolder == folder then
				clearArrow()
				if shouldShow() then
					build()
				end
			end
		end)
	end)
end

local function refresh()
	if shouldShow() then
		build()
	else
		clearArrow()
	end
end

function LobbyArrowController.setTraveling(isTraveling: boolean)
	traveling = isTraveling
	refresh()
end

function LobbyArrowController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	PlayerDataController.onChanged(function()
		refresh()
	end)

	local player = Players.LocalPlayer
	if player ~= nil then
		player.CharacterAdded:Connect(function()
			clearArrow()
			refresh()
		end)
		if player.Character ~= nil then
			refresh()
		end
	end
end

return LobbyArrowController
