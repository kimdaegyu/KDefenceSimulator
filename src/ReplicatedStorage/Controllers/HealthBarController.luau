--!strict
--[[
	HealthBarController
	역할: 유닛 머리 위 HP 게이지·Level 표시 (클라이언트 연출).

	노출 규칙:
	  - MoveType Base / Fix: 항상 표시
	  - MoveType Walk / Fly: HP 변동 시점부터 표시
	  - Fly 는 타워를 내려다보며 모델이 기울어도 게이지는 피벗 위(월드 업)에 둔다.
	  - 게이지가 파괴되어도 다음 HP 변동에서 다시 만든다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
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
	Anchor: BasePart?,
	UprightOffsetY: number?,
	Releasing: boolean,
	RebuildScheduled: boolean,
	ModelHidden: boolean,
}

local ANCHOR_FOLDER_NAME = "UnitHealthBarAnchors"

local trackedModels: { [Model]: boolean } = {}
local barWidgets: { [Model]: BarWidgets } = {}
local revealedBars: { [Model]: boolean } = {}
local uprightModels: { Model } = {}
local uprightListed: { [Model]: boolean } = {}
local uprightRenderConnection: RBXScriptConnection? = nil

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
		Anchor = nil,
		UprightOffsetY = nil,
		Releasing = false,
		RebuildScheduled = false,
		ModelHidden = false,
	}
end

local function getHealthRatio(health: number, maxHealth: number): number
	if maxHealth <= 0 then
		return 0
	end

	return math.clamp(health / maxHealth, 0, 1)
end

local rebuildToken: { [Model]: number } = {}

local function isInstanceAlive(instance: Instance?): boolean
	if instance == nil then
		return false
	end

	local ok, parent = pcall(function()
		return instance.Parent
	end)
	return ok and parent ~= nil
end

local function applyVisibility(widgets: BarWidgets, model: Model)
	if not isInstanceAlive(widgets.Billboard) then
		return
	end

	local unitState = model:GetAttribute("UnitState")
	if unitState == Enums.UnitState.Dead or model.Parent == nil then
		widgets.Billboard.Enabled = false
		return
	end

	widgets.Billboard.Enabled = widgets.AlwaysVisible or widgets.Revealed
end

local function measureUprightOffsetY(model: Model): number
	local pivot = model:GetPivot()
	-- 임포트 모델은 피벗이 발밑이다. 루트 기준 머리 차이만 더하면 게이지가 머리 높이에 붙는다.
	local head = model:FindFirstChild("Head", true)
	if head ~= nil and head:IsA("BasePart") then
		local localHead = pivot:PointToObjectSpace(head.Position)
		return localHead.Y + HEAD_OFFSET.Y
	end

	return HEAD_OFFSET.Y
end

local function getAnchorFolder(): Folder
	local existing = Workspace:FindFirstChild(ANCHOR_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = ANCHOR_FOLDER_NAME
	folder.Parent = Workspace
	return folder
end

local function removeUprightModel(model: Model)
	uprightListed[model] = nil
	for index = #uprightModels, 1, -1 do
		if uprightModels[index] == model then
			table.remove(uprightModels, index)
		end
	end

	if #uprightModels == 0 and uprightRenderConnection ~= nil then
		uprightRenderConnection:Disconnect()
		uprightRenderConnection = nil
	end
end

local function stepUprightAnchors()
	for index = #uprightModels, 1, -1 do
		local model = uprightModels[index]
		local widgets = barWidgets[model]
		local anchor = if widgets ~= nil then widgets.Anchor else nil
		if widgets == nil or anchor == nil or not isInstanceAlive(anchor) then
			uprightListed[model] = nil
			table.remove(uprightModels, index)
			continue
		end

		if model.Parent == nil then
			if not widgets.ModelHidden and isInstanceAlive(widgets.Billboard) then
				widgets.ModelHidden = true
				widgets.Billboard.Enabled = false
			end
			continue
		end

		local offsetY = widgets.UprightOffsetY or HEAD_OFFSET.Y
		anchor.CFrame = CFrame.new(model:GetPivot().Position + Vector3.new(0, offsetY, 0))
		local shouldShow = widgets.AlwaysVisible or widgets.Revealed
		if model:GetAttribute("UnitState") == Enums.UnitState.Dead then
			shouldShow = false
		end
		if widgets.ModelHidden or (isInstanceAlive(widgets.Billboard) and widgets.Billboard.Enabled ~= shouldShow) then
			widgets.ModelHidden = false
			applyVisibility(widgets, model)
		end
	end

	if #uprightModels == 0 and uprightRenderConnection ~= nil then
		uprightRenderConnection:Disconnect()
		uprightRenderConnection = nil
	end
end

local function ensureUprightRender()
	if uprightRenderConnection ~= nil or #uprightModels == 0 then
		return
	end

	uprightRenderConnection = RunService.PreRender:Connect(stepUprightAnchors)
end

-- 비행 유닛은 공격 시 타워를 내려다보며 머리가 기울어진다. 게이지를 그 머리에 두면 타워 안으로 파묻힌다.
local function useUprightAnchor(model: Model, widgets: BarWidgets)
	if not isInstanceAlive(widgets.Anchor) then
		local offsetY = measureUprightOffsetY(model)
		local anchor = Instance.new("Part")
		anchor.Name = "HealthBarAnchor"
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.CastShadow = false
		anchor.Transparency = 1
		anchor.Size = Vector3.new(0.2, 0.2, 0.2)
		anchor.CFrame = CFrame.new(model:GetPivot().Position + Vector3.new(0, offsetY, 0))
		anchor.Parent = getAnchorFolder()
		widgets.Anchor = anchor
		widgets.UprightOffsetY = offsetY
	end

	local anchor = widgets.Anchor
	if anchor == nil or not isInstanceAlive(widgets.Billboard) then
		return
	end

	widgets.Billboard.StudsOffset = Vector3.zero
	widgets.Billboard.Adornee = anchor
	widgets.Billboard.Parent = anchor
	if not uprightListed[model] then
		uprightListed[model] = true
		table.insert(uprightModels, model)
		ensureUprightRender()
	end
end

local function ensureHeadAdornee(model: Model, widgets: BarWidgets)
	if widgets.Anchor ~= nil then
		if isInstanceAlive(widgets.Anchor) and widgets.Billboard.Adornee ~= widgets.Anchor then
			widgets.Billboard.Adornee = widgets.Anchor
			widgets.Billboard.Parent = widgets.Anchor
		end
		return
	end

	local current = widgets.Billboard.Adornee
	if current ~= nil and isInstanceAlive(current) and current:IsA("BasePart") and current:IsDescendantOf(model) then
		return
	end

	local nextAdornee = findAdornee(model)
	if nextAdornee ~= nil then
		widgets.Billboard.Adornee = nextAdornee
	end
end

local function widgetsNeedRebuild(widgets: BarWidgets): boolean
	if not isInstanceAlive(widgets.Billboard) then
		return true
	end

	if widgets.Anchor ~= nil and not isInstanceAlive(widgets.Anchor) then
		return true
	end

	return false
end

local function releaseWidgets(model: Model)
	local widgets = barWidgets[model]
	if widgets == nil then
		removeUprightModel(model)
		return
	end

	widgets.Releasing = true
	removeUprightModel(model)
	if isInstanceAlive(widgets.Anchor) then
		widgets.Anchor:Destroy()
	elseif isInstanceAlive(widgets.Billboard) then
		widgets.Billboard:Destroy()
	end
	barWidgets[model] = nil
end

local function updateHealthBar(model: Model, widgets: BarWidgets)
	if not isInstanceAlive(widgets.Billboard) then
		return
	end

	if resolveMoveType(model) == Enums.MoveType.Fly then
		useUprightAnchor(model, widgets)
	end
	ensureHeadAdornee(model, widgets)

	local healthValue = model:GetAttribute("Health")
	local maxHealthValue = model:GetAttribute("MaxHealth")
	local levelValue = model:GetAttribute("UnitLevel")
	if typeof(healthValue) ~= "number" or typeof(maxHealthValue) ~= "number" then
		applyVisibility(widgets, model)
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
		if revealedBars[model] == true then
			widgets.Revealed = true
		elseif widgets.LastHealth ~= nil and healthValue ~= widgets.LastHealth then
			widgets.Revealed = true
		elseif healthValue < maxHealthValue then
			widgets.Revealed = true
		end
		widgets.LastHealth = healthValue
		if widgets.Revealed then
			revealedBars[model] = true
		end
	end

	applyVisibility(widgets, model)
end

local rebuildHealthBar: (Model) -> ()
local scheduleRebuild: (Model, BarWidgets) -> ()

scheduleRebuild = function(model: Model, widgets: BarWidgets)
	if widgets.Releasing or widgets.RebuildScheduled then
		return
	end

	widgets.RebuildScheduled = true
	task.defer(function()
		if barWidgets[model] ~= widgets then
			return
		end
		widgets.RebuildScheduled = false
		if model.Parent == nil then
			return
		end
		rebuildHealthBar(model)
	end)
end

local function bindBillboardLifetime(model: Model, widgets: BarWidgets)
	widgets.Billboard.Destroying:Connect(function()
		scheduleRebuild(model, widgets)
	end)
	widgets.Billboard.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			scheduleRebuild(model, widgets)
		end
	end)
end

rebuildHealthBar = function(model: Model)
	local token = (rebuildToken[model] or 0) + 1
	rebuildToken[model] = token

	local previous = barWidgets[model]
	local revealed = revealedBars[model] == true or (previous ~= nil and previous.Revealed)
	local lastHealth = if previous ~= nil then previous.LastHealth else nil
	releaseWidgets(model)

	if model.Parent == nil or rebuildToken[model] ~= token then
		return
	end

	local moveType = resolveMoveType(model)
	local ok, widgetsOrErr = pcall(createHealthBar, model, moveType)
	if rebuildToken[model] ~= token or model.Parent == nil then
		if ok and widgetsOrErr ~= nil then
			local discarded = widgetsOrErr :: BarWidgets
			discarded.Releasing = true
			if isInstanceAlive(discarded.Billboard) then
				discarded.Billboard:Destroy()
			end
		end
		return
	end

	if not ok or widgetsOrErr == nil then
		if not ok then
			warn(`[HealthBarController] Failed to recreate health bar for '{model.Name}': {widgetsOrErr}`)
		end
		return
	end

	local widgets = widgetsOrErr :: BarWidgets
	widgets.Revealed = revealed
	widgets.LastHealth = lastHealth
	barWidgets[model] = widgets
	bindBillboardLifetime(model, widgets)
	updateHealthBar(model, widgets)
end

local function refreshHealthBar(model: Model)
	if not trackedModels[model] or model.Parent == nil then
		return
	end

	local widgets = barWidgets[model]
	if widgets == nil or widgetsNeedRebuild(widgets) then
		rebuildHealthBar(model)
		return
	end

	updateHealthBar(model, widgets)
end

local function destroyHealthBar(model: Model)
	rebuildToken[model] = (rebuildToken[model] or 0) + 1
	releaseWidgets(model)
	trackedModels[model] = nil
	revealedBars[model] = nil
	rebuildToken[model] = nil
end

local function trackUnitModel(unitModel: Model)
	if trackedModels[unitModel] then
		return
	end

	trackedModels[unitModel] = true
	local alive = true
	unitModel.Destroying:Connect(function()
		alive = false
		destroyHealthBar(unitModel)
	end)

	task.spawn(function()
		if not alive or unitModel.Parent == nil then
			trackedModels[unitModel] = nil
			return
		end

		if not waitForUnitReady(unitModel) or not alive or unitModel.Parent == nil then
			if alive then
				trackedModels[unitModel] = nil
			end
			return
		end

		local moveType = resolveMoveType(unitModel)
		local ok, widgetsOrErr = pcall(createHealthBar, unitModel, moveType :: Enums.MoveType?)
		if not alive or unitModel.Parent == nil then
			if ok and widgetsOrErr ~= nil then
				local discarded = widgetsOrErr :: BarWidgets
				discarded.Releasing = true
				if isInstanceAlive(discarded.Billboard) then
					discarded.Billboard:Destroy()
				end
			end
			return
		end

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
		bindBillboardLifetime(unitModel, widgets)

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
			refreshHealthBar(unitModel)
		end)

		unitModel:GetAttributeChangedSignal("MoveType"):Connect(function()
			refreshHealthBar(unitModel)
		end)

		unitModel.AncestryChanged:Connect(function(_, parent)
			if parent ~= nil then
				refreshHealthBar(unitModel)
			end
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
