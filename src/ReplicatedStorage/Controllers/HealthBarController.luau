--!strict
--[[
	HealthBarController
	역할: 유닛 머리 위 HP 게이지·Level 표시 (클라이언트 연출).

	노출 규칙:
	  - MoveType Base / Fix: 항상 표시
	  - MoveType Walk / Fly: HP 변동 시점부터 표시
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local Enums = require(Shared:WaitForChild("Enums"))

local HealthBarController = {}

local BILLBOARD_NAME = "UnitHealthBillboard"
local UNIT_READY_TIMEOUT = 10
local HEAD_OFFSET = Vector3.new(0, 3, 0)
local HP_FILL_COLOR_RED = ColorConstants.HealthBar.FillRed
local HP_FILL_COLOR_BLUE = ColorConstants.HealthBar.FillBlue

type BarWidgets = {
	Billboard: BillboardGui,
	LevelLabel: TextLabel,
	FillFrame: Frame,
	HealthValueLabel: TextLabel?,
	AlwaysVisible: boolean,
	ShowHealthValue: boolean,
	Revealed: boolean,
	LastHealth: number?,
}

local trackedModels: { [Model]: boolean } = {}
local barWidgets: { [Model]: BarWidgets } = {}

local function resolveMoveType(model: Model): Enums.MoveType?
	local moveTypeValue = model:GetAttribute("MoveType")
	if typeof(moveTypeValue) ~= "string" then
		return nil
	end

	return Enums.parseMoveType(moveTypeValue)
end

local function getHealthFillColor(model: Model): Color3
	local teamTypeValue = model:GetAttribute("TeamType")
	if typeof(teamTypeValue) == "string" and Enums.parseTeamType(teamTypeValue) == Enums.TeamType.Blue then
		return HP_FILL_COLOR_BLUE
	end

	return HP_FILL_COLOR_RED
end

local function shouldAlwaysShowGauge(moveType: Enums.MoveType?): boolean
	if moveType == nil then
		return false
	end

	return moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix
end

local function createHealthValueLabel(container: Frame): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = "HealthValue"
	label.BackgroundTransparency = 1
	label.AnchorPoint = Vector2.new(0.5, 1)
	-- 라벨 하단이 HP 게이지 상단(y=4)과 살짝 겹치도록 배치
	label.Position = UDim2.new(0.5, 0, 0, 5)
	label.Size = UDim2.fromOffset(50, 16)
	label.ZIndex = 3
	label.Font = Enum.Font.GothamBold
	label.TextSize = 16
	label.TextColor3 = ColorConstants.HealthBar.Text
	label.TextStrokeTransparency = 0.2
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Parent = container
	return label
end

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

local function waitForUnitReady(model: Model): boolean
	local deadline = os.clock() + UNIT_READY_TIMEOUT
	while model.Parent ~= nil and os.clock() < deadline do
		if typeof(model:GetAttribute("MaxHealth")) == "number" then
			local adornee = findAdornee(model)
			if adornee ~= nil and adornee.Parent ~= nil then
				return true
			end
		end

		task.wait(0.05)
	end

	if model.Parent == nil or typeof(model:GetAttribute("MaxHealth")) ~= "number" then
		return false
	end

	local adornee = findAdornee(model)
	return adornee ~= nil and adornee.Parent ~= nil
end

local function createHealthBar(model: Model, moveType: Enums.MoveType?): BarWidgets?
	if model.Parent == nil then
		return nil
	end

	local adornee = waitForAdornee(model)
	if adornee == nil or adornee.Parent == nil or not adornee:IsDescendantOf(model) then
		adornee = findAdornee(model)
	end
	if adornee == nil or adornee.Parent == nil then
		return nil
	end

	local existing = model:FindFirstChild(BILLBOARD_NAME)
	if existing ~= nil and existing:IsA("BillboardGui") then
		existing:Destroy()
	end

	local billboard = Instance.new("BillboardGui")
	billboard.Name = BILLBOARD_NAME
	billboard.Adornee = adornee
	billboard.StudsOffset = HEAD_OFFSET
	billboard.AlwaysOnTop = true
	billboard.LightInfluence = 0
	billboard.MaxDistance = 120
	billboard.Size = UDim2.fromOffset(50, 16)
	billboard.Parent = model

	local container = Instance.new("Frame")
	container.Name = "Container"
	container.BackgroundTransparency = 1
	container.Size = UDim2.fromScale(1, 1)
	container.Parent = billboard

	-- Level 숫자보다 조금 큰 배지 배경으로 가독성 확보
	local levelBadge = Instance.new("Frame")
	levelBadge.Name = "LevelBadge"
	levelBadge.BackgroundColor3 = ColorConstants.HealthBar.Background
	levelBadge.BackgroundTransparency = 0.45
	levelBadge.BorderSizePixel = 0
	levelBadge.Position = UDim2.fromOffset(0, 1)
	levelBadge.Size = UDim2.fromOffset(15, 14)
	levelBadge.Parent = container

	local levelBadgeCorner = Instance.new("UICorner")
	levelBadgeCorner.CornerRadius = UDim.new(0, 2)
	levelBadgeCorner.Parent = levelBadge

	local levelLabel = Instance.new("TextLabel")
	levelLabel.Name = "Level"
	levelLabel.BackgroundTransparency = 1
	levelLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	levelLabel.Position = UDim2.fromScale(0.5, 0.5)
	levelLabel.Size = UDim2.fromScale(1, 1)
	levelLabel.Font = Enum.Font.GothamBold
	levelLabel.TextSize = 11
	levelLabel.TextColor3 = ColorConstants.HealthBar.Text
	levelLabel.TextStrokeTransparency = 0.25
	levelLabel.TextXAlignment = Enum.TextXAlignment.Center
	levelLabel.TextYAlignment = Enum.TextYAlignment.Center
	levelLabel.Parent = levelBadge

	local barBackground = Instance.new("Frame")
	barBackground.Name = "BarBackground"
	barBackground.BackgroundColor3 = ColorConstants.HealthBar.Background
	barBackground.BackgroundTransparency = 0.45
	barBackground.BorderSizePixel = 0
	-- LevelBadge(15px) + HP 게이지(35px) = 50px
	barBackground.Position = UDim2.fromOffset(15, 4)
	barBackground.Size = UDim2.new(1, -15, 0, 8)
	barBackground.Parent = container

	local backgroundCorner = Instance.new("UICorner")
	backgroundCorner.CornerRadius = UDim.new(0, 2)
	backgroundCorner.Parent = barBackground

	local fillFrame = Instance.new("Frame")
	fillFrame.Name = "Fill"
	fillFrame.BackgroundColor3 = getHealthFillColor(model)
	fillFrame.BorderSizePixel = 0
	fillFrame.Size = UDim2.fromScale(1, 1)
	fillFrame.Parent = barBackground

	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 2)
	fillCorner.Parent = fillFrame

	local alwaysVisible = shouldAlwaysShowGauge(moveType)
	local showHealthValue = alwaysVisible
	local healthValueLabel: TextLabel? = nil
	if showHealthValue then
		healthValueLabel = createHealthValueLabel(container)
	end

	return {
		Billboard = billboard,
		LevelLabel = levelLabel,
		FillFrame = fillFrame,
		HealthValueLabel = healthValueLabel,
		AlwaysVisible = alwaysVisible,
		ShowHealthValue = showHealthValue,
		Revealed = alwaysVisible,
		LastHealth = nil,
	}
end

local function getHealthRatio(health: number, maxHealth: number): number
	if maxHealth <= 0 then
		return 0
	end

	return math.clamp(health / maxHealth, 0, 1)
end

local function applyVisibility(widgets: BarWidgets, model: Model)
	local unitState = model:GetAttribute("UnitState")
	if unitState == Enums.UnitState.Dead then
		widgets.Billboard.Enabled = false
		return
	end

	widgets.Billboard.Enabled = widgets.AlwaysVisible or widgets.Revealed
end

local function refreshHealthBar(model: Model)
	local widgets = barWidgets[model]
	if widgets == nil then
		return
	end

	local healthValue = model:GetAttribute("Health")
	local maxHealthValue = model:GetAttribute("MaxHealth")
	local levelValue = model:GetAttribute("UnitLevel")

	if typeof(healthValue) ~= "number" or typeof(maxHealthValue) ~= "number" then
		return
	end

	local ratio = getHealthRatio(healthValue, maxHealthValue)
	widgets.FillFrame.Size = UDim2.fromScale(ratio, 1)
	widgets.FillFrame.BackgroundColor3 = getHealthFillColor(model)

	if typeof(levelValue) == "number" then
		widgets.LevelLabel.Text = tostring(levelValue)
	end

	if widgets.ShowHealthValue and widgets.HealthValueLabel ~= nil then
		widgets.HealthValueLabel.Text = tostring(math.floor(healthValue + 0.5))
	end

	if not widgets.AlwaysVisible then
		if widgets.LastHealth ~= nil and healthValue ~= widgets.LastHealth then
			widgets.Revealed = true
		elseif healthValue < maxHealthValue then
			widgets.Revealed = true
		end
		widgets.LastHealth = healthValue
	end

	applyVisibility(widgets, model)
end

local function destroyHealthBar(model: Model)
	local widgets = barWidgets[model]
	if widgets ~= nil then
		widgets.Billboard:Destroy()
		barWidgets[model] = nil
	end

	trackedModels[model] = nil
end

local function trackUnitModel(unitModel: Model)
	if trackedModels[unitModel] then
		return
	end

	trackedModels[unitModel] = true

	task.spawn(function()
		if unitModel.Parent == nil then
			trackedModels[unitModel] = nil
			return
		end

		if not waitForUnitReady(unitModel) then
			trackedModels[unitModel] = nil
			return
		end

		local moveType = resolveMoveType(unitModel)
		local ok, widgetsOrErr = pcall(createHealthBar, unitModel, moveType :: Enums.MoveType?)
		if not ok then
			warn(`[HealthBarController] Failed to create health bar for '{unitModel.Name}': {widgetsOrErr}`)
			trackedModels[unitModel] = nil
			return
		end

		local widgets = widgetsOrErr :: BarWidgets?
		if widgets == nil then
			trackedModels[unitModel] = nil
			return
		end

		barWidgets[unitModel] = widgets

		local initialHealth = unitModel:GetAttribute("Health")
		if typeof(initialHealth) == "number" then
			widgets.LastHealth = initialHealth
		end

		unitModel:GetAttributeChangedSignal("Health"):Connect(function()
			refreshHealthBar(unitModel)
		end)

		unitModel:GetAttributeChangedSignal("MaxHealth"):Connect(function()
			refreshHealthBar(unitModel)
		end)

		unitModel:GetAttributeChangedSignal("UnitLevel"):Connect(function()
			refreshHealthBar(unitModel)
		end)

		unitModel:GetAttributeChangedSignal("TeamType"):Connect(function()
			refreshHealthBar(unitModel)
		end)

		unitModel:GetAttributeChangedSignal("UnitState"):Connect(function()
			applyVisibility(widgets, unitModel)
		end)

		unitModel.Destroying:Connect(function()
			destroyHealthBar(unitModel)
		end)

		refreshHealthBar(unitModel)
	end)
end

local function watchUnitsFolder(unitsFolder: Folder)
	for _, child in unitsFolder:GetChildren() do
		if child:IsA("Model") then
			trackUnitModel(child)
		end
	end

	unitsFolder.ChildAdded:Connect(function(child)
		if child:IsA("Model") then
			trackUnitModel(child)
		end
	end)
end

function HealthBarController.init()
	local existingFolder = Workspace:FindFirstChild("Units")
	if existingFolder and existingFolder:IsA("Folder") then
		watchUnitsFolder(existingFolder)
	end

	Workspace.ChildAdded:Connect(function(child: Instance)
		if not child:IsA("Folder") then
			return
		end

		if child.Name ~= "Units" then
			return
		end

		watchUnitsFolder(child)
	end)
end

return HealthBarController
