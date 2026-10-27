--!strict
--[[
	AreaPadController (Client)
	역할: Workspace.Areas.Area*.AreaBase (또는 Stage_*.Base) 위에
	      IngameConstants.AreaEntryPad.StandSeconds 동안 서 있으면
	      해당 AreaBase.Value(AreaDataSheet.Id) 로 AreaEntryGui 를 엽니다.
	      서 있는 동안 세로 캡슐 게이지가 아래에서 위로 녹색으로 채워지고,
	      GUI 가 열리거나 발판에서 내려오면 게이지가 사라지며 시간이 리셋됩니다.
	      AreaEntryGui 가 열린 뒤 해당 발판과 충돌이 끝나면 GUI 를 닫습니다.
	      Area* / Stage_* 폴더는 이후 추가되어도 ChildAdded 로 자동 바인딩합니다.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local AreaEntryUIController = require(Controllers:WaitForChild("AreaEntryUIController"))

local AREAS_FOLDER_NAME = "Areas"
local STAGE_FOLDER_PREFIXES = { "Area", "Stage_" }
local BASE_NAMES: { [string]: boolean } = {
	AreaBase = true,
	Base = true,
}
local VALUE_NAME = "Value"
local GAUGE_NAME = "StagePadStandGauge"
local STAND_SECONDS = IngameConstants.AreaEntryPad.StandSeconds
local STAGES_WAIT_SECONDS = 30
local RAY_EXTRA_LENGTH = 4
local PAD_XZ_PADDING = 1.5
local PAD_MAX_STAND_HEIGHT = 8
local GAUGE_WIDTH = 14
local GAUGE_HEIGHT = 44
local GAUGE_FILL_COLOR = ColorConstants.Gauge.Fill
local GAUGE_TRACK_COLOR = ColorConstants.Gauge.Track

type StagePad = {
	Folder: Instance,
	Base: BasePart,
	AreaId: number,
}

local AreaPadController = {}

local isInitialized = false
local padsByBase: { [BasePart]: StagePad } = {}
local folderConnections: { [Instance]: { RBXScriptConnection } } = {}
local heartbeatConnection: RBXScriptConnection? = nil
local standingBase: BasePart? = nil
local standingSince: number? = nil
local openedForBase: BasePart? = nil
local standGauge: BillboardGui? = nil
local gaugeFillGradient: UIGradient? = nil

local function disconnectFolder(folder: Instance)
	local connections = folderConnections[folder]
	if connections == nil then
		return
	end

	for _, connection in connections do
		connection:Disconnect()
	end
	folderConnections[folder] = nil
end

local function trackConnection(folder: Instance, connection: RBXScriptConnection)
	local connections = folderConnections[folder]
	if connections == nil then
		connections = {}
		folderConnections[folder] = connections
	end

	table.insert(connections, connection)
end

local function readValueNumber(valueObject: Instance): number?
	if valueObject:IsA("IntValue") or valueObject:IsA("NumberValue") then
		local value = valueObject.Value
		if value > 0 then
			return math.floor(value)
		end
		return nil
	end

	if valueObject:IsA("StringValue") then
		local parsed = tonumber(valueObject.Value)
		if parsed ~= nil and parsed > 0 then
			return math.floor(parsed)
		end
	end

	return nil
end

local function readAreaId(base: Instance): number?
	local valueObject = base:FindFirstChild(VALUE_NAME)
	if valueObject ~= nil then
		local fromChild = readValueNumber(valueObject)
		if fromChild ~= nil then
			return fromChild
		end
	end

	local attribute = base:GetAttribute(VALUE_NAME)
	if typeof(attribute) == "number" and attribute > 0 then
		return math.floor(attribute)
	end
	if typeof(attribute) == "string" then
		local parsed = tonumber(attribute)
		if parsed ~= nil and parsed > 0 then
			return math.floor(parsed)
		end
	end

	return nil
end

local function resolveBasePart(base: Instance): BasePart?
	if base:IsA("BasePart") then
		return base
	end

	if base:IsA("Model") then
		if base.PrimaryPart ~= nil then
			return base.PrimaryPart
		end

		return base:FindFirstChildWhichIsA("BasePart", true)
	end

	return nil
end

local function isStageFolder(instance: Instance): boolean
	local name = instance.Name
	for _, prefix in STAGE_FOLDER_PREFIXES do
		if string.sub(name, 1, #prefix) == prefix then
			return true
		end
	end

	return false
end

local function isBaseName(name: string): boolean
	return BASE_NAMES[name] == true
end

local function destroyStandGauge()
	if standGauge ~= nil then
		standGauge:Destroy()
		standGauge = nil
	end
	gaugeFillGradient = nil
end

local function createCapsuleFrame(name: string, color: Color3, transparency: number): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundColor3 = color
	frame.BackgroundTransparency = transparency
	frame.BorderSizePixel = 0
	frame.Size = UDim2.fromScale(1, 1)

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, math.floor(GAUGE_WIDTH * 0.5))
	corner.Parent = frame

	return frame
end

local function applyGaugeProgress(progress: number)
	local gradient = gaugeFillGradient
	if gradient == nil then
		return
	end

	local clamped = math.clamp(progress, 0, 1)
	if clamped <= 0 then
		gradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(1, 1),
		})
		return
	end

	if clamped >= 1 then
		gradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(1, 0),
		})
		return
	end

	-- 아래에서 위로 채웁니다. (가로 캡슐을 반시계 90° 회전한 형태)
	gradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(clamped, 0),
		NumberSequenceKeypoint.new(math.min(clamped + 0.001, 1), 1),
		NumberSequenceKeypoint.new(1, 1),
	})
end

local function ensureStandGauge(base: BasePart)
	if standGauge ~= nil and standGauge.Adornee == base and standGauge.Parent ~= nil then
		return
	end

	destroyStandGauge()

	local billboard = Instance.new("BillboardGui")
	billboard.Name = GAUGE_NAME
	billboard.Adornee = base
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.MaxDistance = 80
	billboard.ResetOnSpawn = false
	billboard.Size = UDim2.fromOffset(GAUGE_WIDTH, GAUGE_HEIGHT)
	billboard.StudsOffsetWorldSpace = Vector3.new(0, (base.Size.Y * 0.5) + 2.4, 0)

	local container = Instance.new("Frame")
	container.Name = "GaugeContainer"
	container.BackgroundTransparency = 1
	container.Size = UDim2.fromScale(1, 1)
	container.Parent = billboard

	local track = createCapsuleFrame("Track", GAUGE_TRACK_COLOR, 0.28)
	track.Parent = container

	local fill = createCapsuleFrame("Fill", GAUGE_FILL_COLOR, 0)
	fill.ZIndex = 2
	fill.Parent = container

	local fillGradient = Instance.new("UIGradient")
	fillGradient.Rotation = -90
	fillGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	fillGradient.Parent = fill
	gaugeFillGradient = fillGradient

	local trackStroke = Instance.new("UIStroke")
	trackStroke.Color = ColorConstants.Gauge.TrackStroke
	trackStroke.Thickness = 1
	trackStroke.Transparency = 0.25
	trackStroke.Parent = track

	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	billboard.Parent = if playerGui ~= nil then playerGui else base

	standGauge = billboard
	applyGaugeProgress(0)
end

local function unbindPad(base: BasePart)
	padsByBase[base] = nil
	if standingBase == base then
		standingBase = nil
		standingSince = nil
		destroyStandGauge()
	end
	if openedForBase == base then
		openedForBase = nil
	end
end

local function bindPad(stageFolder: Instance, baseInstance: Instance)
	local basePart = resolveBasePart(baseInstance)
	if basePart == nil then
		warn(`[AreaPadController] {stageFolder.Name}.{baseInstance.Name} 에서 발판 Part 를 찾지 못했습니다.`)
		return
	end

	local areaId = readAreaId(baseInstance)
	if areaId == nil and basePart ~= baseInstance then
		areaId = readAreaId(basePart)
	end
	if areaId == nil then
		trackConnection(
			stageFolder,
			baseInstance.ChildAdded:Connect(function(child: Instance)
				if child.Name == VALUE_NAME then
					bindPad(stageFolder, baseInstance)
				end
			end)
		)
		warn(`[AreaPadController] {stageFolder.Name}.{baseInstance.Name}.{VALUE_NAME} AreaDataSheet.Id 를 읽지 못했습니다.`)
		return
	end

	local existing = padsByBase[basePart]
	if existing ~= nil then
	existing.AreaId = areaId
		return
	end

	padsByBase[basePart] = {
		Folder = stageFolder,
		Base = basePart,
		AreaId = areaId,
	}

	trackConnection(
		stageFolder,
		basePart.AncestryChanged:Connect(function()
			if basePart.Parent == nil then
				unbindPad(basePart)
			end
		end)
	)

	local valueObject = baseInstance:FindFirstChild(VALUE_NAME)
	if valueObject ~= nil and (valueObject:IsA("IntValue") or valueObject:IsA("NumberValue") or valueObject:IsA("StringValue")) then
		trackConnection(
			stageFolder,
			valueObject:GetPropertyChangedSignal("Value"):Connect(function()
				local nextAreaId = readAreaId(baseInstance)
				local pad = padsByBase[basePart]
				if nextAreaId ~= nil and pad ~= nil then
					pad.AreaId = nextAreaId
				end
			end)
		)
	end
end

local function bindStageFolder(stageFolder: Instance)
	if not isStageFolder(stageFolder) then
		return
	end

	disconnectFolder(stageFolder)

	local function tryBindBase(child: Instance)
		if not isBaseName(child.Name) then
			return
		end

		bindPad(stageFolder, child)
	end

	for _, child in stageFolder:GetChildren() do
		tryBindBase(child)
	end

	trackConnection(stageFolder, stageFolder.ChildAdded:Connect(tryBindBase))
	trackConnection(
		stageFolder,
		stageFolder.AncestryChanged:Connect(function()
			if stageFolder.Parent == nil then
				disconnectFolder(stageFolder)
			end
		end)
	)
end

local function bindAreasFolder(areasFolder: Instance)
	for _, child in areasFolder:GetChildren() do
		bindStageFolder(child)
	end

	areasFolder.ChildAdded:Connect(bindStageFolder)
end

local function getLocalCharacter(): Model?
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end

	local character = player.Character
	if character == nil or not character:IsA("Model") then
		return nil
	end

	return character
end

local function isCharacterOnBase(character: Model, base: BasePart): boolean
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if hrp == nil or not hrp:IsA("BasePart") then
		return false
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = { character }
	rayParams.IgnoreWater = true

	local rayLength = (hrp.Size.Y * 0.5) + RAY_EXTRA_LENGTH
	local result = Workspace:Raycast(hrp.Position, Vector3.new(0, -rayLength, 0), rayParams)
	if result ~= nil then
		if result.Instance == base or result.Instance:IsDescendantOf(base) then
			return true
		end
		if isBaseName(result.Instance.Name) and result.Instance.Parent == base.Parent then
			return true
		end
	end

	local overlapParams = OverlapParams.new()
	overlapParams.FilterType = Enum.RaycastFilterType.Include
	overlapParams.FilterDescendantsInstances = { character }
	local touching = Workspace:GetPartsInPart(base, overlapParams)
	if #touching > 0 then
		return true
	end

	local localPosition = base.CFrame:PointToObjectSpace(hrp.Position)
	local half = base.Size * 0.5
	return math.abs(localPosition.X) <= half.X + PAD_XZ_PADDING
		and math.abs(localPosition.Z) <= half.Z + PAD_XZ_PADDING
		and localPosition.Y >= -1
		and localPosition.Y <= half.Y + PAD_MAX_STAND_HEIGHT
end

local function findStandingPad(character: Model): StagePad?
	for _, pad in padsByBase do
		if isCharacterOnBase(character, pad.Base) then
			return pad
		end
	end

	return nil
end

local function closeAreaEntryForBase(base: BasePart)
	if openedForBase ~= base then
		return
	end

	local currentScreen = GuiController.getCurrent()
	if currentScreen == "AreaEntry" then
		AreaEntryUIController.close()
	elseif currentScreen == "ElementDungeon" then
		require(Controllers:WaitForChild("ElementDungeonEntryUIController")).close()
	end
end

local function resetStandState()
	standingBase = nil
	standingSince = nil
	openedForBase = nil
	destroyStandGauge()
end

local function startPolling()
	if heartbeatConnection ~= nil then
		return
	end

	heartbeatConnection = RunService.Heartbeat:Connect(function()
		local character = getLocalCharacter()
		if character == nil then
			local opened = openedForBase
			if opened ~= nil then
				closeAreaEntryForBase(opened)
			end
			if standingBase ~= nil or opened ~= nil then
				resetStandState()
			end
			return
		end

		local pad = findStandingPad(character)
		if pad == nil then
			local opened = openedForBase
			if opened ~= nil then
				closeAreaEntryForBase(opened)
			end
			if standingBase ~= nil or opened ~= nil then
				resetStandState()
			end
			return
		end

		if standingBase ~= pad.Base then
			if openedForBase ~= nil then
				closeAreaEntryForBase(openedForBase)
			end

			standingBase = pad.Base
			standingSince = os.clock()
			openedForBase = nil
			ensureStandGauge(pad.Base)
			applyGaugeProgress(0)
			return
		end

		if openedForBase == pad.Base then
			return
		end

		local elapsed = if standingSince ~= nil then os.clock() - standingSince else 0
		ensureStandGauge(pad.Base)
		applyGaugeProgress(elapsed / STAND_SECONDS)

		if standingSince == nil then
			return
		end

		if elapsed < STAND_SECONDS then
			return
		end

		openedForBase = pad.Base
		AreaEntryUIController.open(pad.AreaId)
		destroyStandGauge()
	end)
end

function AreaPadController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	task.spawn(function()
		local areasFolder = Workspace:FindFirstChild(AREAS_FOLDER_NAME)
		if areasFolder == nil then
			areasFolder = Workspace:WaitForChild(AREAS_FOLDER_NAME, STAGES_WAIT_SECONDS)
		end

		if areasFolder == nil then
			warn("[AreaPadController] Workspace.Areas 를 찾지 못했습니다. 이후 추가되면 자동으로 연결합니다.")
			Workspace.ChildAdded:Connect(function(child: Instance)
				if child.Name == AREAS_FOLDER_NAME then
					bindAreasFolder(child)
				end
			end)
		else
			bindAreasFolder(areasFolder)
		end

		startPolling()
	end)
end

return AreaPadController
