--!strict
--[[
	ElementStatusVisualUtil
	역할: Fire/Water/Nature 는 체력바 아래, Dark 는 레벨 왼쪽에 세로로 표시합니다.
	      Dark 이미지는 반시계 방향으로 90도 돌립니다.
]]

local Workspace = game:GetService("Workspace")
local Shared = script.Parent.Parent
local ElementStatusVisualData = require(Shared:WaitForChild("Data"):WaitForChild("ElementStatusVisualData"))

type StatusKind = ElementStatusVisualData.StatusKind
type StageSnapshot = ElementStatusVisualData.StageSnapshot

local ElementStatusVisualUtil = {}
local warnedApproximate = false
local BACKING_TRANSPARENCY = 0.4

local function addBacking(parent: Frame, flushTop: boolean?)
	local color = ElementStatusVisualData.Backing
	local backing = Instance.new("Frame")
	backing.Name = "Backing"
	backing.BackgroundColor3 = Color3.fromRGB(color[1], color[2], color[3])
	backing.BackgroundTransparency = BACKING_TRANSPARENCY
	backing.BorderSizePixel = 0
	backing.ZIndex = 1
	if flushTop then
		backing.AnchorPoint = Vector2.new(0.5, 0)
		backing.Position = UDim2.new(0.5, 0, 0, -2)
		backing.Size = UDim2.new(1, 2, 0.8, 0.8)
	else
		backing.AnchorPoint = Vector2.new(0.5, 0.5)
		backing.Position = UDim2.fromScale(0.5, 0.5)
		backing.Size = UDim2.new(1, 2, 1, 2)
	end
	backing.Parent = parent

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = backing

	if flushTop then
		local cap = Instance.new("Frame")
		cap.Name = "TopCap"
		cap.BackgroundColor3 = backing.BackgroundColor3
		cap.BackgroundTransparency = BACKING_TRANSPARENCY
		cap.BorderSizePixel = 0
		cap.Size = UDim2.new(1, 0, 0, 4)
		cap.ZIndex = 1
		cap.Parent = backing
	end
end

local function addGlyph(parent: Frame, rotation: number)
	local glyph = Instance.new("ImageLabel")
	glyph.Name = "Glyph"
	glyph.BackgroundTransparency = 1
	glyph.BorderSizePixel = 0
	if rotation ~= 0 then
		glyph.AnchorPoint = Vector2.new(0.5, 0.5)
		glyph.Position = UDim2.fromScale(0.5, 0.5)
		glyph.Size = UDim2.fromOffset(parent.Size.Y.Offset, parent.Size.X.Offset)
	else
		local fittedHeight = math.max(math.floor(parent.Size.X.Offset / 2), 1)
		glyph.AnchorPoint = Vector2.new(0, 0)
		glyph.Position = UDim2.fromOffset(0, 0)
		glyph.Size = UDim2.fromOffset(parent.Size.X.Offset, fittedHeight)
	end
	glyph.Rotation = rotation
	glyph.ScaleType = Enum.ScaleType.Fit
	glyph.ResampleMode = Enum.ResamplerMode.Pixelated
	glyph.ImageColor3 = Color3.new(1, 1, 1)
	glyph.ImageTransparency = 0
	glyph.ZIndex = 2
	local url = ElementStatusVisualData.atlasUrl()
	glyph.Image = if url ~= nil then url else ""
	glyph.Parent = parent
end

function ElementStatusVisualUtil.buildRibbon(ribbon: Frame, width: number)
	if ribbon:FindFirstChild("Fire") ~= nil then
		return
	end
	ribbon.BackgroundTransparency = 1
	ribbon.Visible = false
	addBacking(ribbon, true)
	for _, slot in ElementStatusVisualData.slotFrames(width) do
		local frame = Instance.new("Frame")
		frame.Name = slot.Kind
		frame.BackgroundTransparency = 1
		frame.BorderSizePixel = 0
		frame.Position = UDim2.fromOffset(slot.X, 0)
		frame.Size = UDim2.fromOffset(slot.Width, ribbon.Size.Y.Offset)
		frame.Visible = false
		frame.ZIndex = 2
		frame.Parent = ribbon
		addGlyph(frame, 0)
	end
end

function ElementStatusVisualUtil.buildDarkColumn(column: Frame)
	if column:FindFirstChild("Glyph") ~= nil then
		return
	end
	column.BackgroundTransparency = 1
	column.Visible = false
	addBacking(column)
	addGlyph(column, ElementStatusVisualData.DarkRotation)
end

local function applyGlyph(slot: Frame, kind: StatusKind, stage: number)
	local glyph = slot:FindFirstChild("Glyph")
	if glyph == nil or not glyph:IsA("ImageLabel") then
		return
	end
	if slot:GetAttribute("Stage") == stage then
		return
	end
	slot:SetAttribute("Stage", stage)
	local x, y, width, height = ElementStatusVisualData.atlasRect(kind, stage)
	if x == nil or y == nil or width == nil or height == nil then
		glyph.ImageRectSize = Vector2.zero
		return
	end
	glyph.ImageRectOffset = Vector2.new(x, y)
	glyph.ImageRectSize = Vector2.new(width, height)
end

function ElementStatusVisualUtil.applyRibbon(ribbon: Frame, stages: StageSnapshot)
	local debuffs = stages.Fire > 0 or stages.Water > 0 or stages.Nature > 0
	if ribbon.Visible ~= debuffs then
		ribbon.Visible = debuffs
	end
	if ribbon.BackgroundTransparency ~= 1 then
		ribbon.BackgroundTransparency = 1
	end
	local parent = ribbon.Parent
	local darkColumn = if parent ~= nil then parent:FindFirstChild("ElementStatusDark") else nil
	if darkColumn ~= nil and darkColumn:IsA("Frame") then
		local showDark = stages.Dark > 0
		if darkColumn.Visible ~= showDark then
			darkColumn.Visible = showDark
		end
		if darkColumn.BackgroundTransparency ~= 1 then
			darkColumn.BackgroundTransparency = 1
		end
		if showDark then
			applyGlyph(darkColumn, "Dark", stages.Dark)
		end
	end
	if debuffs then
		for _, rawKind in ElementStatusVisualData.DebuffOrder do
			local kind = ElementStatusVisualData.statusKind(rawKind)
			if kind ~= nil then
				local slot = ribbon:FindFirstChild(kind)
				if slot ~= nil and slot:IsA("Frame") then
					local stage = stages[kind]
					local show = stage > 0
					if slot.Visible ~= show then
						slot.Visible = show
					end
					if show then
						applyGlyph(slot, kind, stage)
					end
				end
			end
		end
	end
	ribbon:SetAttribute("DiagFire", stages.Fire)
	ribbon:SetAttribute("DiagWater", stages.Water)
	ribbon:SetAttribute("DiagNature", stages.Nature)
	ribbon:SetAttribute("DiagDark", stages.Dark)
end

function ElementStatusVisualUtil.setRibbonPulse(_ribbon: Frame, _pulsing: boolean)
end

function ElementStatusVisualUtil.dismissPersistentParts()
	local folder = Workspace:FindFirstChild("ClientElementStatus")
	if folder ~= nil then
		folder:Destroy()
	end
end

function ElementStatusVisualUtil.warnIfApproximate(maxStack: number)
	if warnedApproximate or maxStack <= ElementStatusVisualData.AssetStages then
		return
	end
	warnedApproximate = true
	warn(
		`[ElementStatusVisual] 최대 스택 {maxStack} 은 5단계 이미지로만 표시됩니다. 정확한 개수가 아니므로 단계 이미지가 더 필요합니다.`
	)
end

return ElementStatusVisualUtil
