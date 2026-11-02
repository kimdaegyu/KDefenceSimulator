--!strict
--[[
	AreaNameSignController (Client)
	역할: Workspace.Areas.Area1~Area12 의 간판을 이 플레이어의 일반 지역
	      최종 스테이지 진행도에 맞게 바꿉니다.
	      변경은 이 클라이언트에만 있고, 다른 플레이어의 간판은 바뀌지 않습니다.
]]

local Players = game:GetService("Players")
local TextService = game:GetService("TextService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")

local AreaData = require(Data:WaitForChild("AreaData"))
local AreaLiberation = require(Shared:WaitForChild("AreaLiberation"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local AreaSignStyle = require(Shared:WaitForChild("AreaSignStyle"))
local Localization = require(Shared:WaitForChild("Localization"))
local AreaDisplayTextUtil = require(Shared:WaitForChild("Util"):WaitForChild("AreaDisplayTextUtil"))
local ItemIconUtil = require(Shared:WaitForChild("Util"):WaitForChild("ItemIconUtil"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local AREAS_FOLDER_NAME = "Areas"
local NAME_PART_NAME = "Name"
local SURFACE_GUI_NAME = "SurfaceGui"
local WAIT_SECONDS = 15
local CURRENT_AREA_TEXT_COLOR = Color3.fromRGB(98, 234, 212)

type Runtime = {
	areaId: number,
	surface: SurfaceGui,
	part: BasePart?,
	original: TextLabel,
	host: Frame,
	content: Frame,
	list: UIListLayout,
	numberLabel: TextLabel,
	separatorLabel: TextLabel,
	nameLabel: TextLabel,
	icon: ImageLabel,
	outline: UIStroke,
	glow: UIStroke,
	area: AreaData.AreaStats,
	resizing: boolean,
	fetching: boolean,
	fetchFailed: boolean,
	widthScale: number,
	expectedSurfaceWidth: number?,
}

local AreaNameSignController = {}

local isInitialized = false
local runtimes: { [number]: Runtime } = {}
local watchedFolders: { [Instance]: boolean } = {}
local baseSizeByPart: { [BasePart]: Vector3 } = {}

local function areaIdFromFolderName(name: string): number?
	local matched = string.match(name, "^Area(%d+)$")
	if matched == nil then
		return nil
	end

	return AreaLiberation.readAreaId(tonumber(matched))
end

local function measureWidth(text: string, textSize: number): number
	local ok, bounds = pcall(TextService.GetTextSize, TextService, text, textSize, AreaSignStyle.Font, Vector2.new(10000, 200))
	if not ok or typeof(bounds) ~= "Vector2" then
		return textSize * math.max(utf8.len(text) or #text, 1)
	end

	return bounds.X
end

local function keepBackground(original: TextLabel)
	if original.AutomaticSize ~= Enum.AutomaticSize.None then
		original.AutomaticSize = Enum.AutomaticSize.None
		if original.Parent ~= nil and original.Parent:IsA("SurfaceGui") then
			original.Size = UDim2.fromScale(1, 1)
		end
	end
	original.Visible = true
	original.Text = ""
	original.TextTransparency = 1
	original.TextStrokeTransparency = 1
	original.TextScaled = false
end

local function readBackground(runtime: Runtime): Color3
	if runtime.original.BackgroundTransparency < 0.95 then
		return runtime.original.BackgroundColor3
	end
	local part = runtime.part
	if part ~= nil then
		return part.Color
	end
	return Color3.new(1, 1, 1)
end

local function horizontalAxis(surface: SurfaceGui): string
	local face = surface.Face
	if face == Enum.NormalId.Left or face == Enum.NormalId.Right then
		return "Z"
	end
	return "X"
end

local function sizeOnAxis(base: Vector3, axis: string, scale: number): Vector3
	if axis == "Z" then
		return Vector3.new(base.X, base.Y, base.Z * scale)
	end
	if axis == "Y" then
		return Vector3.new(base.X, base.Y * scale, base.Z)
	end
	return Vector3.new(base.X * scale, base.Y, base.Z)
end

local function contentPixelWidth(runtime: Runtime): number
	local measured = runtime.content.AbsoluteSize.X
	local expected = runtime.expectedSurfaceWidth
	if expected ~= nil and runtime.surface.AbsoluteSize.X >= expected - 1 then
		runtime.expectedSurfaceWidth = nil
		expected = nil
	end
	local predicted = if expected ~= nil then expected * AreaSignStyle.ContentWidthScale else 0
	if predicted > measured then
		return predicted
	end
	if measured > 0 then
		return measured
	end
	return runtime.surface.AbsoluteSize.X * AreaSignStyle.ContentWidthScale
end

local function contentPixelHeight(runtime: Runtime): number
	local height = runtime.content.AbsoluteSize.Y
	if height > 0 then
		return height
	end
	return runtime.surface.AbsoluteSize.Y
end

local function desiredTextSize(runtime: Runtime, cleared: boolean): number
	local size = math.floor(contentPixelHeight(runtime) * AreaSignStyle.MaxHeightRatio)
	if cleared then
		size = math.floor(size * AreaSignStyle.ClearedScale)
	end
	return math.clamp(size, AreaSignStyle.MinTextSize, AreaSignStyle.MaxTextSize)
end

local function iconSizeFor(textSize: number, cleared: boolean): number
	if not cleared then
		return 0
	end
	return math.max(12, math.floor(textSize * AreaSignStyle.IconScale))
end

local function groupWidth(areaId: number, text: string, textSize: number, cleared: boolean): number
	local index = AreaDisplayTextUtil.formatAreaIndex(areaId) or string.format("%02d", areaId)
	local numberSize = AreaSignStyle.numberSize(textSize)
	local gap = AreaSignStyle.pieceGap(textSize)
	local iconSize = iconSizeFor(textSize, cleared)
	-- 번호, 구분자, 이름, 그리고 완료 시 문양. 윤곽이 상자 밖으로 나가므로 여유를 포함한다.
	local gapCount = if cleared then 3 else 2
	return measureWidth(index, numberSize)
		+ measureWidth(AreaDisplayTextUtil.Separator, numberSize)
		+ measureWidth(text, textSize)
		+ iconSize
		+ gap * gapCount
		+ AreaSignStyle.OutlineThickness * 2
		+ 4
end

local function fittedTextSize(runtime: Runtime, text: string, cleared: boolean, maxWidth: number): number
	local textSize = desiredTextSize(runtime, cleared)
	while textSize > AreaSignStyle.MinTextSize and groupWidth(runtime.areaId, text, textSize, cleared) > maxWidth do
		textSize -= 1
	end
	while textSize > 8 and groupWidth(runtime.areaId, text, textSize, cleared) > maxWidth do
		textSize -= 1
	end
	return textSize
end

local function usableText(key: string): string?
	local text = Localization.getText(key)
	if text == "" or text == key then
		return nil
	end
	return text
end

local function ensureBoardWidth(runtime: Runtime)
	local part = runtime.part
	if part == nil then
		return
	end
	if runtime.expectedSurfaceWidth ~= nil and runtime.surface.AbsoluteSize.X < runtime.expectedSurfaceWidth - 1 then
		return
	end

	local formalKey = AreaDisplayTextUtil.getSelectableNameKey(runtime.areaId, false)
	local clearedKey = AreaDisplayTextUtil.getSelectableNameKey(runtime.areaId, true)
	local formal = if formalKey ~= nil then usableText(formalKey) else nil
	local clearedText = if clearedKey ~= nil then usableText(clearedKey) else nil
	if formal == nil and clearedText == nil then
		return
	end

	local scaleNow = if runtime.widthScale > 0 then runtime.widthScale else 1
	local basePixels = runtime.surface.AbsoluteSize.X / scaleNow
	local available = basePixels * AreaSignStyle.ContentWidthScale
	if available <= 0 then
		return
	end

	local neededScale = 1
	if formal ~= nil then
		local comfort = math.max(AreaSignStyle.MinTextSize, math.floor(desiredTextSize(runtime, false) * AreaSignStyle.ComfortRatio))
		neededScale = math.max(neededScale, groupWidth(runtime.areaId, formal, comfort, false) / available)
	end
	if clearedText ~= nil then
		local comfort = math.max(
			AreaSignStyle.MinTextSize,
			math.floor(desiredTextSize(runtime, true) * AreaSignStyle.ComfortRatio)
		)
		neededScale = math.max(neededScale, groupWidth(runtime.areaId, clearedText, comfort, true) / available)
	end
	neededScale = math.clamp(neededScale, 1, AreaSignStyle.MaxWidthScale)

	local base = baseSizeByPart[part]
	if base == nil then
		base = part.Size
		baseSizeByPart[part] = base
	end

	local axis = horizontalAxis(runtime.surface)
	local newSize = sizeOnAxis(base, axis, neededScale)
	runtime.widthScale = neededScale
	if runtime.surface.SizingMode == Enum.SurfaceGuiSizingMode.PixelsPerStud and neededScale > 1 then
		runtime.expectedSurfaceWidth = basePixels * neededScale
	else
		runtime.expectedSurfaceWidth = nil
	end
	if (part.Size - newSize).Magnitude <= 0.02 then
		return
	end

	runtime.resizing = true
	part.Size = newSize
	runtime.resizing = false
	if (part.Size - newSize).Magnitude > 0.05 then
		runtime.widthScale = scaleNow
		runtime.expectedSurfaceWidth = nil
	end
end

local function sharpenSurface(surface: SurfaceGui)
	if surface.SizingMode == Enum.SurfaceGuiSizingMode.PixelsPerStud then
		if surface.PixelsPerStud < AreaSignStyle.PixelsPerStud then
			surface.PixelsPerStud = AreaSignStyle.PixelsPerStud
		end
		return
	end

	local canvas = surface.CanvasSize
	local longest = math.max(canvas.X, canvas.Y)
	if longest > 0 and longest < AreaSignStyle.MinCanvasSize then
		local scale = AreaSignStyle.MinCanvasSize / longest
		surface.CanvasSize = Vector2.new(math.floor(canvas.X * scale + 0.5), math.floor(canvas.Y * scale + 0.5))
	end
end

local function layoutName(runtime: Runtime, cleared: boolean, text: string): number
	local maxWidth = contentPixelWidth(runtime)
	if maxWidth < 40 then
		maxWidth = 40
	end

	local textSize = fittedTextSize(runtime, text, cleared, maxWidth)
	local numberSize = AreaSignStyle.numberSize(textSize)
	local gap = AreaSignStyle.pieceGap(textSize)
	local iconSize = iconSizeFor(textSize, cleared)
	local index = AreaDisplayTextUtil.formatAreaIndex(runtime.areaId) or string.format("%02d", runtime.areaId)
	local indexWidth = math.max(1, math.floor(measureWidth(index, numberSize) + 0.5))
	local separatorWidth = math.max(1, math.floor(measureWidth(AreaDisplayTextUtil.Separator, numberSize) + 0.5))
	local textWidth = math.max(1, math.floor(measureWidth(text, textSize) + 0.5))

	runtime.list.Padding = UDim.new(0, gap)
	runtime.numberLabel.Text = index
	runtime.numberLabel.TextSize = numberSize
	runtime.numberLabel.TextWrapped = false
	runtime.numberLabel.AutomaticSize = Enum.AutomaticSize.None
	runtime.numberLabel.Size = UDim2.fromOffset(indexWidth, numberSize)
	runtime.separatorLabel.Text = AreaDisplayTextUtil.Separator
	runtime.separatorLabel.TextSize = numberSize
	runtime.separatorLabel.TextWrapped = false
	runtime.separatorLabel.AutomaticSize = Enum.AutomaticSize.None
	runtime.separatorLabel.Size = UDim2.fromOffset(separatorWidth, numberSize)
	runtime.nameLabel.TextSize = textSize
	runtime.nameLabel.TextWrapped = false
	runtime.nameLabel.AutomaticSize = Enum.AutomaticSize.None
	runtime.nameLabel.Size = UDim2.fromOffset(textWidth, textSize)
	runtime.icon.Size = UDim2.fromOffset(iconSize, iconSize)
	return textSize
end

local function applyVisual(runtime: Runtime, cleared: boolean, text: string)
	layoutName(runtime, cleared, text)
	local background = readBackground(runtime)
	local sheetColor = if cleared then runtime.area.ClearedNameColor else runtime.area.NameColor
	local calm = AreaSignStyle.withContrast(AreaSignStyle.numberColor(runtime.area.NameColor), background)
	local currentArea = AreaProgress.getLobbyFacingAreaId(PlayerDataController.get()) == runtime.areaId
	local textColor = if currentArea then CURRENT_AREA_TEXT_COLOR else nil
	runtime.numberLabel.TextTransparency = 0
	runtime.numberLabel.TextColor3 = textColor or calm
	runtime.separatorLabel.TextTransparency = 0
	runtime.separatorLabel.TextColor3 = textColor or calm
	runtime.nameLabel.Text = text
	runtime.nameLabel.TextTransparency = 0
	runtime.nameLabel.TextColor3 = textColor or AreaSignStyle.withContrast(sheetColor, background)
	runtime.outline.Transparency = AreaSignStyle.OutlineTransparency
	runtime.outline.Color = AreaSignStyle.OutlineColor
	runtime.glow.Enabled = cleared
	runtime.glow.Color = runtime.area.LiberationColor
	runtime.glow.Transparency = AreaSignStyle.GlowTransparency
	runtime.icon.Visible = cleared
	runtime.icon.ImageColor3 = runtime.area.LiberationColor
	runtime.icon.ImageTransparency = if cleared then 0 else 1
end

local syncRuntime: (runtime: Runtime) -> ()

local function textFor(runtime: Runtime, key: string): string?
	local translated = Localization.getText(key)
	if translated ~= "" and translated ~= key then
		return translated
	end
	if runtime.fetchFailed then
		return ""
	end
	if runtime.fetching then
		return nil
	end

	runtime.fetching = true
	task.spawn(function()
		local fetched = Localization.getTextAsync(key)
		runtime.fetching = false
		if fetched == "" or fetched == key then
			runtime.fetchFailed = true
		end
		local current = runtimes[runtime.areaId]
		if current == runtime then
			syncRuntime(runtime)
		end
	end)
	return nil
end

syncRuntime = function(runtime: Runtime)
	keepBackground(runtime.original)
	local data = PlayerDataController.get()
	if data == nil or runtime.surface.AbsoluteSize.X <= 0 or runtime.surface.AbsoluteSize.Y <= 0 then
		runtime.host.Visible = false
		return
	end

	local cleared = AreaLiberation.isSignCleared(data, runtime.areaId)
	-- 간판 문구는 클리어 후에도 Area.AreaN.Name 을 유지합니다.
	local key = AreaDisplayTextUtil.getSelectableNameKey(runtime.areaId, false)
	if key == nil then
		return
	end

	local text = textFor(runtime, key)
	if text == nil then
		return
	end

	ensureBoardWidth(runtime)
	applyVisual(runtime, cleared, text)
	runtime.host.Visible = true
end

local function createRuntime(areaId: number, surface: SurfaceGui, original: TextLabel): Runtime
	local area = AreaData.getArea(areaId)
	assert(area ~= nil, "lobby sign area is missing")

	keepBackground(original)
	surface.LightInfluence = 0
	sharpenSurface(surface)

	local part: BasePart? = nil
	local adornee = surface.Adornee
	if adornee ~= nil and adornee:IsA("BasePart") then
		part = adornee
	elseif surface.Parent ~= nil and surface.Parent:IsA("BasePart") then
		part = surface.Parent
	end

	local host = Instance.new("Frame")
	host.Name = "LiberationSign"
	host.BackgroundTransparency = 1
	host.BorderSizePixel = 0
	host.Size = UDim2.fromScale(1, 1)
	host.Active = false
	host.Visible = false
	host.ZIndex = original.ZIndex + 1
	host.Parent = original

	-- 배경이 있는 TextLabel 은 그대로 두고, 글자만 너비의 82% 안에 둔다.
	local content = Instance.new("Frame")
	content.Name = "TextArea"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.AnchorPoint = Vector2.new(0.5, 0.5)
	content.Position = UDim2.fromScale(0.5, 0.5)
	content.Size = UDim2.fromScale(AreaSignStyle.ContentWidthScale, 1)
	content.Active = false
	content.Parent = host

	local row = Instance.new("Frame")
	row.Name = "Row"
	row.BackgroundTransparency = 1
	row.BorderSizePixel = 0
	row.AnchorPoint = Vector2.new(0.5, 0.5)
	row.Position = UDim2.fromScale(0.5, 0.5)
	row.AutomaticSize = Enum.AutomaticSize.XY
	row.Size = UDim2.fromOffset(0, 0)
	row.Active = false
	row.Parent = content

	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Horizontal
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 0)
	list.Parent = row

	local function addIndexLabel(name: string, layoutOrder: number): TextLabel
		local label = Instance.new("TextLabel")
		label.Name = name
		label.BackgroundTransparency = 1
		label.BorderSizePixel = 0
		label.Font = AreaSignStyle.Font
		label.Text = ""
		label.TextScaled = false
		label.TextWrapped = false
		label.TextXAlignment = Enum.TextXAlignment.Center
		label.TextYAlignment = Enum.TextYAlignment.Center
		label.TextStrokeTransparency = 1
		label.AutomaticSize = Enum.AutomaticSize.None
		label.Size = UDim2.fromOffset(0, 0)
		label.Active = false
		label.LayoutOrder = layoutOrder
		label.Parent = row

		local stroke = Instance.new("UIStroke")
		stroke.Name = "QuietOutline"
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
		stroke.Color = AreaSignStyle.OutlineColor
		stroke.Thickness = AreaSignStyle.OutlineThickness
		stroke.Transparency = AreaSignStyle.NumberOutlineTransparency
		stroke.StrokeSizingMode = Enum.StrokeSizingMode.FixedSize
		stroke.LineJoinMode = Enum.LineJoinMode.Round
		stroke.Parent = label
		return label
	end

	local numberLabel = addIndexLabel("AreaIndex", 1)
	local separatorLabel = addIndexLabel("Separator", 2)

	local icon = Instance.new("ImageLabel")
	icon.Name = "LiberationMark"
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.Size = UDim2.fromOffset(16, 16)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.Visible = false
	icon.Active = false
	icon.LayoutOrder = 4
	icon.Parent = row
	ItemIconUtil.apply(icon, AreaSignStyle.IconItemId)

	local nameLabel = Instance.new("TextLabel")
	nameLabel.Name = "PlaceName"
	nameLabel.BackgroundTransparency = 1
	nameLabel.BorderSizePixel = 0
	nameLabel.Font = AreaSignStyle.Font
	nameLabel.Text = ""
	nameLabel.TextScaled = false
	nameLabel.TextWrapped = false
	nameLabel.TextXAlignment = Enum.TextXAlignment.Center
	nameLabel.TextYAlignment = Enum.TextYAlignment.Center
	nameLabel.TextStrokeTransparency = 1
	nameLabel.AutomaticSize = Enum.AutomaticSize.XY
	nameLabel.Size = UDim2.fromOffset(0, 0)
	nameLabel.Active = false
	nameLabel.LayoutOrder = 3
	nameLabel.Parent = row

	local outline = Instance.new("UIStroke")
	outline.Name = "Outline"
	outline.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	outline.Color = AreaSignStyle.OutlineColor
	outline.Thickness = AreaSignStyle.OutlineThickness
	outline.Transparency = AreaSignStyle.OutlineTransparency
	outline.StrokeSizingMode = Enum.StrokeSizingMode.FixedSize
	outline.LineJoinMode = Enum.LineJoinMode.Round
	outline.Parent = nameLabel

	local glow = Instance.new("UIStroke")
	glow.Name = "Glow"
	glow.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	glow.Thickness = AreaSignStyle.GlowThickness
	glow.Transparency = AreaSignStyle.GlowTransparency
	glow.Enabled = false
	glow.StrokeSizingMode = Enum.StrokeSizingMode.FixedSize
	glow.LineJoinMode = Enum.LineJoinMode.Round
	glow.Parent = nameLabel

	local runtime: Runtime = {
		areaId = areaId,
		surface = surface,
		part = part,
		original = original,
		host = host,
		content = content,
		list = list,
		numberLabel = numberLabel,
		separatorLabel = separatorLabel,
		nameLabel = nameLabel,
		icon = icon,
		outline = outline,
		glow = glow,
		area = area,
		resizing = false,
		fetching = false,
		fetchFailed = false,
		widthScale = 1,
		expectedSurfaceWidth = nil,
	}

	local sizeConnection = surface:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if runtimes[areaId] ~= runtime or runtime.resizing then
			return
		end
		task.defer(function()
			if runtimes[areaId] ~= runtime or runtime.resizing then
				return
			end
			syncRuntime(runtime)
		end)
	end)

	host.Destroying:Connect(function()
		sizeConnection:Disconnect()
		stopPlayback(runtime)
		if runtimes[areaId] == runtime then
			runtimes[areaId] = nil
		end
	end)

	return runtime
end

local function bindFolder(folder: Instance)
	local areaId = areaIdFromFolderName(folder.Name)
	if areaId == nil then
		return
	end

	local existing = runtimes[areaId]
	if existing ~= nil and existing.host.Parent ~= nil then
		syncRuntime(existing)
		return
	end

	local namePart = folder:FindFirstChild(NAME_PART_NAME)
	if namePart == nil then
		return
	end

	local surface = namePart:FindFirstChild(SURFACE_GUI_NAME, true)
	if surface == nil or not surface:IsA("SurfaceGui") then
		return
	end

	local label = surface:FindFirstChildWhichIsA("TextLabel")
	if label == nil then
		return
	end

	local runtime = createRuntime(areaId, surface, label)
	runtimes[areaId] = runtime
	syncRuntime(runtime)
end

local function watchFolder(folder: Instance)
	if watchedFolders[folder] then
		bindFolder(folder)
		return
	end
	watchedFolders[folder] = true
	bindFolder(folder)

	local function watchName(namePart: Instance)
		namePart.DescendantAdded:Connect(function()
			bindFolder(folder)
		end)
	end

	local namePart = folder:FindFirstChild(NAME_PART_NAME)
	if namePart ~= nil then
		watchName(namePart)
	end

	folder.ChildAdded:Connect(function(child)
		if child.Name == NAME_PART_NAME then
			watchName(child)
		end
		bindFolder(folder)
	end)
	folder.Destroying:Connect(function()
		watchedFolders[folder] = nil
	end)
end

local function syncAll()
	for _, runtime in runtimes do
		syncRuntime(runtime)
	end
end

function AreaNameSignController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	PlayerDataController.onChanged(function()
		syncAll()
	end)

	Players.LocalPlayer:GetPropertyChangedSignal("LocaleId"):Connect(function()
		Localization.invalidate(Players.LocalPlayer)
		for _, runtime in runtimes do
			runtime.fetchFailed = false
		end
		syncAll()
	end)

	task.spawn(function()
		local areasFolder = Workspace:WaitForChild(AREAS_FOLDER_NAME, WAIT_SECONDS)
		if areasFolder == nil then
			return
		end

		-- 번역을 기다리기 전에 원본 글자를 가려, 진행도가 오기 전 이름이 보이지 않게 합니다.
		for _, child in areasFolder:GetChildren() do
			watchFolder(child)
		end
		areasFolder.ChildAdded:Connect(watchFolder)
		Localization.preloadAsync(Players.LocalPlayer)
		syncAll()
	end)
end

return AreaNameSignController
