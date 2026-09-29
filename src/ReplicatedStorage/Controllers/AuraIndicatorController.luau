--!strict
--[[
	AuraIndicatorController (Client)
	역할: 전투 유닛 머리 위에 현재 적용 중인 Aura를 작은 원형 슬롯으로 표시합니다.
	      서버 AuraTypes 속성만 구독하며, 전투/버프 판정은 변경하지 않습니다.

	배치: HealthRegen 0°(위), DamageReduction 90°(오른쪽),
	      AttackBonus 180°(아래), AttackSpeedBonus 270°(왼쪽).
	활성 개수와 관계없이 슬롯 위치는 고정입니다.

	애니메이션: 활성 Indicator의 OrbitFrame만 15Hz로 함께 회전합니다.
	유닛별 Heartbeat/Tween은 만들지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local AuraData = require(Data:WaitForChild("AuraData"))

local AuraIndicatorController = {}

local BILLBOARD_NAME = "AuraBillboard"
local UNIT_READY_TIMEOUT = 10
local BILLBOARD_SIZE_PX = 27
local ORB_SIZE_PX = 4.5
local ORB_OUTLINE_PX = 6
local ORBIT_RADIUS_PX = 8.25
local HEAD_OFFSET = Vector3.new(0, 1.2, 0)
local MAX_DISTANCE = 90
local UPDATE_INTERVAL = 1 / 15
local ORBIT_DEGREES_PER_SEC = 55
local OUTLINE_COLOR = Color3.fromRGB(28, 28, 28)

type SlotLayout = {
	AuraType: Enums.AuraType,
	Degrees: number,
}

type Indicator = {
	Billboard: BillboardGui,
	OrbitFrame: Frame,
	Slots: { [string]: GuiObject },
}

local SLOT_LAYOUT: { SlotLayout } = {
	{ AuraType = Enums.AuraType.HealthRegen, Degrees = 0 },
	{ AuraType = Enums.AuraType.DamageReduction, Degrees = 90 },
	{ AuraType = Enums.AuraType.AttackBonus, Degrees = 180 },
	{ AuraType = Enums.AuraType.AttackSpeedBonus, Degrees = 270 },
}

local trackedModels: { [Model]: boolean } = {}
local indicators: { [Model]: Indicator } = {}
local activeIndicators: { [Model]: Frame } = {}
local isInitialized = false
local heartbeat: RBXScriptConnection? = nil
local workspaceChildAdded: RBXScriptConnection? = nil
local folderConnections: { RBXScriptConnection } = {}
local orbitElapsed = 0
local orbitAngle = 0

local function findAdornee(model: Model): BasePart?
	local head = model:FindFirstChild("Head")
	if head ~= nil and head:IsA("BasePart") then
		return head
	end

	local root = model:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root
	end

	return model:FindFirstChildWhichIsA("BasePart", true)
end

local function waitForAdornee(model: Model): BasePart?
	local deadline = os.clock() + UNIT_READY_TIMEOUT
	while model.Parent ~= nil and os.clock() < deadline do
		local adornee = findAdornee(model)
		if adornee ~= nil then
			return adornee
		end
		task.wait(0.1)
	end
	return findAdornee(model)
end

local function slotPosition(degrees: number): UDim2
	local radians = math.rad(degrees)
	local center = BILLBOARD_SIZE_PX * 0.5
	local x = center + ORBIT_RADIUS_PX * math.sin(radians)
	local y = center - ORBIT_RADIUS_PX * math.cos(radians)
	return UDim2.fromOffset(x, y)
end

local function createOrb(auraType: Enums.AuraType, color: Color3, parent: Frame, degrees: number): ImageLabel
	local orb = Instance.new("ImageLabel")
	orb.Name = auraType
	orb.BackgroundTransparency = 1
	orb.BorderSizePixel = 0
	orb.AnchorPoint = Vector2.new(0.5, 0.5)
	orb.Position = slotPosition(degrees)
	orb.Size = UDim2.fromOffset(ORB_OUTLINE_PX, ORB_OUTLINE_PX)
	orb.Image = ""
	orb.ImageTransparency = 1
	orb.Visible = false
	orb.ZIndex = 2
	orb.Parent = parent

	local outline = Instance.new("Frame")
	outline.Name = "Outline"
	outline.BackgroundColor3 = OUTLINE_COLOR
	outline.BorderSizePixel = 0
	outline.Size = UDim2.fromScale(1, 1)
	outline.ZIndex = 2
	outline.Parent = orb

	local outlineCorner = Instance.new("UICorner")
	outlineCorner.CornerRadius = UDim.new(1, 0)
	outlineCorner.Parent = outline

	local fill = Instance.new("ImageLabel")
	fill.Name = "Fill"
	fill.AnchorPoint = Vector2.new(0.5, 0.5)
	fill.Position = UDim2.fromScale(0.5, 0.5)
	fill.Size = UDim2.fromOffset(ORB_SIZE_PX, ORB_SIZE_PX)
	fill.BorderSizePixel = 0
	fill.BackgroundTransparency = 0
	fill.BackgroundColor3 = color
	fill.Image = ""
	fill.ImageTransparency = 1
	fill.ImageColor3 = color
	fill.ZIndex = 3
	fill.Parent = orb

	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(1, 0)
	fillCorner.Parent = fill

	return orb
end

local function destroyIndicator(model: Model)
	activeIndicators[model] = nil
	local indicator = indicators[model]
	if indicator ~= nil then
		indicator.Billboard:Destroy()
		indicators[model] = nil
	end
end

local function ensureIndicator(model: Model): Indicator?
	local existing = indicators[model]
	if existing ~= nil and existing.Billboard.Parent ~= nil then
		return existing
	end
	if existing ~= nil then
		indicators[model] = nil
	end

	local adornee = findAdornee(model)
	if adornee == nil or adornee.Parent == nil or model.Parent == nil then
		return nil
	end

	local leftover = model:FindFirstChild(BILLBOARD_NAME)
	if leftover ~= nil then
		leftover:Destroy()
	end

	local billboard = Instance.new("BillboardGui")
	billboard.Name = BILLBOARD_NAME
	billboard.Adornee = adornee
	billboard.StudsOffsetWorldSpace = HEAD_OFFSET
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.MaxDistance = MAX_DISTANCE
	billboard.Size = UDim2.fromOffset(BILLBOARD_SIZE_PX, BILLBOARD_SIZE_PX)
	billboard.Enabled = false
	billboard.Parent = model

	local orbit = Instance.new("Frame")
	orbit.Name = "OrbitFrame"
	orbit.BackgroundTransparency = 1
	orbit.BorderSizePixel = 0
	orbit.AnchorPoint = Vector2.new(0.5, 0.5)
	orbit.Position = UDim2.fromScale(0.5, 0.5)
	orbit.Size = UDim2.fromScale(1, 1)
	orbit.Parent = billboard

	local slots: { [string]: GuiObject } = {}
	for _, layout in SLOT_LAYOUT do
		local stats = AuraData.getAura(layout.AuraType)
		if stats ~= nil then
			slots[layout.AuraType] = createOrb(layout.AuraType, stats.Color, orbit, layout.Degrees)
		end
	end

	local indicator: Indicator = {
		Billboard = billboard,
		OrbitFrame = orbit,
		Slots = slots,
	}
	indicators[model] = indicator
	return indicator
end

local function parseActiveTypes(value: unknown): { [string]: boolean }
	local active: { [string]: boolean } = {}
	if typeof(value) ~= "string" or value == "" then
		return active
	end

	for _, token in string.split(value, "|") do
		local auraType = Enums.parseAuraType(token)
		if auraType ~= nil then
			active[auraType] = true
		end
	end
	return active
end

local function hasAnyActive(active: { [string]: boolean }): boolean
	return next(active) ~= nil
end

local function refreshAuraIndicator(model: Model)
	if model.Parent == nil then
		destroyIndicator(model)
		trackedModels[model] = nil
		return
	end

	local unitState = model:GetAttribute("UnitState")
	local active = parseActiveTypes(model:GetAttribute("AuraTypes"))
	local shouldShow = unitState ~= Enums.UnitState.Dead and hasAnyActive(active)

	if not shouldShow then
		activeIndicators[model] = nil
		local indicator = indicators[model]
		if indicator ~= nil then
			indicator.Billboard.Enabled = false
			for _, slot in indicator.Slots do
				slot.Visible = false
			end
		end
		return
	end

	local indicator = ensureIndicator(model)
	if indicator == nil then
		return
	end

	indicator.Billboard.Enabled = true
	for auraType, slot in indicator.Slots do
		slot.Visible = active[auraType] == true
	end
	indicator.OrbitFrame.Rotation = orbitAngle
	activeIndicators[model] = indicator.OrbitFrame
end

local function onOrbitHeartbeat(dt: number)
	if next(activeIndicators) == nil then
		orbitElapsed = 0
		return
	end

	orbitElapsed += dt
	if orbitElapsed < UPDATE_INTERVAL then
		return
	end

	orbitAngle = (orbitAngle + orbitElapsed * ORBIT_DEGREES_PER_SEC) % 360
	orbitElapsed = 0

	for _, orbit in activeIndicators do
		orbit.Rotation = orbitAngle
	end
end

local function trackUnitModel(unitModel: Model)
	if trackedModels[unitModel] then
		refreshAuraIndicator(unitModel)
		return
	end

	trackedModels[unitModel] = true

	task.spawn(function()
		if unitModel.Parent == nil then
			trackedModels[unitModel] = nil
			return
		end

		waitForAdornee(unitModel)
		local parent: Instance? = unitModel.Parent
		if parent == nil then
			trackedModels[unitModel] = nil
			return
		end

		unitModel:GetAttributeChangedSignal("AuraTypes"):Connect(function()
			refreshAuraIndicator(unitModel)
		end)
		unitModel:GetAttributeChangedSignal("UnitState"):Connect(function()
			refreshAuraIndicator(unitModel)
		end)
		unitModel.Destroying:Connect(function()
			destroyIndicator(unitModel)
			trackedModels[unitModel] = nil
		end)

		refreshAuraIndicator(unitModel)
	end)
end

local function watchUnitsFolder(unitsFolder: Folder)
	for _, child in unitsFolder:GetChildren() do
		if child:IsA("Model") then
			trackUnitModel(child)
		end
	end

	table.insert(
		folderConnections,
		unitsFolder.ChildAdded:Connect(function(child)
			if child:IsA("Model") then
				trackUnitModel(child)
			end
		end)
	)
	table.insert(
		folderConnections,
		unitsFolder.ChildRemoved:Connect(function(child)
			if child:IsA("Model") then
				activeIndicators[child] = nil
				local indicator = indicators[child]
				if indicator ~= nil then
					indicator.Billboard.Enabled = false
				end
			end
		end)
	)
end

function AuraIndicatorController.clear()
	table.clear(activeIndicators)
	for model in indicators do
		local indicator = indicators[model]
		if indicator ~= nil then
			indicator.Billboard.Enabled = false
			for _, slot in indicator.Slots do
				slot.Visible = false
			end
		end
	end
end

function AuraIndicatorController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	heartbeat = RunService.Heartbeat:Connect(onOrbitHeartbeat)

	local existingFolder = Workspace:FindFirstChild("Units")
	if existingFolder ~= nil and existingFolder:IsA("Folder") then
		watchUnitsFolder(existingFolder)
	end

	workspaceChildAdded = Workspace.ChildAdded:Connect(function(child: Instance)
		if not child:IsA("Folder") then
			return
		end
		if child.Name ~= "Units" then
			return
		end
		watchUnitsFolder(child)
	end)
end

function AuraIndicatorController.destroy()
	if heartbeat ~= nil then
		heartbeat:Disconnect()
		heartbeat = nil
	end
	if workspaceChildAdded ~= nil then
		workspaceChildAdded:Disconnect()
		workspaceChildAdded = nil
	end
	for _, connection in folderConnections do
		connection:Disconnect()
	end
	table.clear(folderConnections)

	for model in indicators do
		destroyIndicator(model)
	end
	table.clear(trackedModels)
	table.clear(activeIndicators)
	orbitElapsed = 0
	orbitAngle = 0
	isInitialized = false
end

return AuraIndicatorController
