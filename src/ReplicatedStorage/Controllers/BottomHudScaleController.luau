--!strict
--[[
	BottomHudScaleController (Client)
	역할: Game Place 하단 UI(조이스틱, 점프, HudGui 우측 오오라)를
	      1920x1080 window 화면과 같은 비율로 맞춥니다.
	      덱 카드는 HudBuilder 가 같은 기준으로 배치합니다.
]]

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local DesignViewport = require(Shared:WaitForChild("Util"):WaitForChild("DesignViewport"))

local HUD_GUI_NAME = "HudGui"
local TOUCH_GUI_NAME = "TouchGui"

-- 1920x1080 에서 Roblox 가 쓰는 큰 화면 터치 컨트롤입니다. (짧은 변 > 500)
local TOUCH_DESIGN_SIZE = 120
local TOUCH_PRESET_SMALL = 70
local TOUCH_PRESET_LARGE = 120

local BOTTOM_ROOT_NAMES = {
	Right = true,
	Left = true,
	Bottom = true,
}

type GuiSnap = {
	size: UDim2,
	position: UDim2,
	isRoot: boolean,
}

type ExtraSnap = {
	stroke: number?,
	textSize: number?,
	minText: number?,
	maxText: number?,
	padLeft: UDim?,
	padRight: UDim?,
	padTop: UDim?,
	padBottom: UDim?,
	listPadding: UDim?,
	cellSize: UDim2?,
	cellPadding: UDim2?,
	minSize: Vector2?,
	maxSize: Vector2?,
}

type TouchSnap = {
	size: UDim2,
	position: UDim2,
	descendants: { [GuiObject]: GuiSnap },
}

local BottomHudScaleController = {}

local guiSnaps: { [GuiObject]: GuiSnap } = {}
local extraSnaps: { [Instance]: ExtraSnap } = {}
local touchSnaps: { [GuiObject]: TouchSnap } = {}
local applying = false
local started = false
local boundScreens: { [Instance]: boolean } = {}

local function scaleUDim(udim: UDim, scale: number): UDim
	return UDim.new(udim.Scale, udim.Offset * scale)
end

local function scaleUDim2(udim: UDim2, scale: number): UDim2
	return UDim2.new(udim.X.Scale, udim.X.Offset * scale, udim.Y.Scale, udim.Y.Offset * scale)
end

local function getViewportSize(): Vector2
	local camera = Workspace.CurrentCamera
	if camera ~= nil and camera.ViewportSize.X > 0 and camera.ViewportSize.Y > 0 then
		return camera.ViewportSize
	end

	return DesignViewport.Size
end

local function authoredUDim(gui: GuiObject, component: "size" | "position"): UDim2
	local snap = guiSnaps[gui]
	if snap == nil then
		return if component == "size" then gui.Size else gui.Position
	end

	return if component == "size" then snap.size else snap.position
end

local function isFullScreen(gui: GuiObject): boolean
	local size = DesignViewport.toPixels(authoredUDim(gui, "size"))
	return size.X >= DesignViewport.Size.X * 0.85 and size.Y >= DesignViewport.Size.Y * 0.85
end

local function isBottomWidget(gui: GuiObject): boolean
	if BOTTOM_ROOT_NAMES[gui.Name] == true then
		return true
	end

	local size = DesignViewport.toPixels(authoredUDim(gui, "size"))
	local position = DesignViewport.toPixels(authoredUDim(gui, "position"))
	if size.X <= 0 or size.Y <= 0 then
		return false
	end

	local top = position.Y - size.Y * gui.AnchorPoint.Y
	local centerY = top + size.Y * 0.5
	return centerY >= DesignViewport.Size.Y * 0.58
end

local function captureExtras(instance: Instance)
	if extraSnaps[instance] ~= nil then
		return
	end

	local snap: ExtraSnap = {}
	if instance:IsA("UIStroke") then
		snap.stroke = instance.Thickness
	elseif instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox") then
		snap.textSize = instance.TextSize
		local constraint = instance:FindFirstChildOfClass("UITextSizeConstraint")
		if constraint ~= nil then
			snap.minText = constraint.MinTextSize
			snap.maxText = constraint.MaxTextSize
		end
	elseif instance:IsA("UIPadding") then
		snap.padLeft = instance.PaddingLeft
		snap.padRight = instance.PaddingRight
		snap.padTop = instance.PaddingTop
		snap.padBottom = instance.PaddingBottom
	elseif instance:IsA("UIListLayout") then
		snap.listPadding = instance.Padding
	elseif instance:IsA("UIGridLayout") then
		snap.cellSize = instance.CellSize
		snap.cellPadding = instance.CellPadding
	elseif instance:IsA("UISizeConstraint") then
		snap.minSize = instance.MinSize
		snap.maxSize = instance.MaxSize
	else
		return
	end

	extraSnaps[instance] = snap
end

local function captureGui(gui: GuiObject, isRoot: boolean)
	if guiSnaps[gui] == nil then
		guiSnaps[gui] = {
			size = gui.Size,
			position = gui.Position,
			isRoot = isRoot,
		}
	end

	captureExtras(gui)
	for _, descendant in gui:GetDescendants() do
		if descendant:IsA("GuiObject") and guiSnaps[descendant] == nil then
			guiSnaps[descendant] = {
				size = descendant.Size,
				position = descendant.Position,
				isRoot = false,
			}
		end
		captureExtras(descendant)
	end
end

local function applyExtras(instance: Instance, scale: number, restore: boolean)
	local snap = extraSnaps[instance]
	if snap == nil then
		return
	end

	if instance:IsA("UIStroke") and snap.stroke ~= nil then
		instance.Thickness = if restore then snap.stroke else snap.stroke * scale
	elseif (instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox")) and snap.textSize ~= nil then
		if not instance.TextScaled then
			instance.TextSize = if restore then snap.textSize else math.max(1, snap.textSize * scale)
		end
		local constraint = instance:FindFirstChildOfClass("UITextSizeConstraint")
		if constraint ~= nil and snap.minText ~= nil and snap.maxText ~= nil then
			if restore then
				constraint.MinTextSize = snap.minText
				constraint.MaxTextSize = snap.maxText
			else
				local minSize = math.max(1, math.floor(snap.minText * scale + 0.5))
				constraint.MinTextSize = minSize
				constraint.MaxTextSize = math.max(minSize, math.floor(snap.maxText * scale + 0.5))
			end
		end
	elseif instance:IsA("UIPadding") and snap.padLeft ~= nil and snap.padRight ~= nil and snap.padTop ~= nil and snap.padBottom ~= nil then
		if restore then
			instance.PaddingLeft = snap.padLeft
			instance.PaddingRight = snap.padRight
			instance.PaddingTop = snap.padTop
			instance.PaddingBottom = snap.padBottom
		else
			instance.PaddingLeft = scaleUDim(snap.padLeft, scale)
			instance.PaddingRight = scaleUDim(snap.padRight, scale)
			instance.PaddingTop = scaleUDim(snap.padTop, scale)
			instance.PaddingBottom = scaleUDim(snap.padBottom, scale)
		end
	elseif instance:IsA("UIListLayout") and snap.listPadding ~= nil then
		instance.Padding = if restore then snap.listPadding else scaleUDim(snap.listPadding, scale)
	elseif instance:IsA("UIGridLayout") and snap.cellSize ~= nil and snap.cellPadding ~= nil then
		if restore then
			instance.CellSize = snap.cellSize
			instance.CellPadding = snap.cellPadding
		else
			instance.CellSize = scaleUDim2(snap.cellSize, scale)
			instance.CellPadding = scaleUDim2(snap.cellPadding, scale)
		end
	elseif instance:IsA("UISizeConstraint") and snap.minSize ~= nil and snap.maxSize ~= nil then
		if restore then
			instance.MinSize = snap.minSize
			instance.MaxSize = snap.maxSize
		else
			instance.MinSize = snap.minSize * scale
			instance.MaxSize = snap.maxSize * scale
		end
	end
end

local function parentPixelSize(gui: GuiObject, viewport: Vector2): Vector2
	local parent = gui.Parent
	if parent ~= nil and parent:IsA("GuiBase2d") and parent.AbsoluteSize.X > 0 and parent.AbsoluteSize.Y > 0 then
		return parent.AbsoluteSize
	end

	return viewport
end

local function applyGuiSnap(gui: GuiObject, scale: number, viewport: Vector2, restore: boolean)
	local snap = guiSnaps[gui]
	if snap == nil then
		return
	end

	if restore or DesignViewport.isReferenceScale(scale) then
		gui.Size = snap.size
		gui.Position = snap.position
	elseif snap.isRoot then
		local designSize = DesignViewport.toPixels(snap.size)
		local designPosition = DesignViewport.toPixels(snap.position)
		local origin = DesignViewport.fitOrigin(parentPixelSize(gui, viewport), scale)
		gui.Size = UDim2.fromOffset(designSize.X * scale, designSize.Y * scale)
		gui.Position = UDim2.fromOffset(origin.X + designPosition.X * scale, origin.Y + designPosition.Y * scale)
	else
		gui.Size = scaleUDim2(snap.size, scale)
		gui.Position = scaleUDim2(snap.position, scale)
	end
end

local function collectBottomRoots(screenGui: ScreenGui): { GuiObject }
	local roots: { GuiObject } = {}

	local function walk(parent: Instance)
		for _, child in parent:GetChildren() do
			if not child:IsA("GuiObject") then
				continue
			end

			if isFullScreen(child) then
				walk(child)
				continue
			end

			if isBottomWidget(child) then
				table.insert(roots, child)
			end
		end
	end

	walk(screenGui)
	return roots
end

local scheduleApply: () -> ()

local function bindScreen(screen: Instance)
	if boundScreens[screen] or not screen:IsA("GuiBase2d") then
		return
	end

	boundScreens[screen] = true
	screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		scheduleApply()
	end)
end

local function applyHudGui(screenGui: ScreenGui, scale: number, viewport: Vector2)
	local restore = DesignViewport.isReferenceScale(scale)
	for _, root in collectBottomRoots(screenGui) do
		captureGui(root, true)
		applyGuiSnap(root, scale, viewport, restore)
		applyExtras(root, scale, restore)
		for _, descendant in root:GetDescendants() do
			if descendant:IsA("GuiObject") then
				applyGuiSnap(descendant, scale, viewport, restore)
			end
			applyExtras(descendant, scale, restore)
		end
	end
end

local function isPresetSize(pixels: number): boolean
	return math.abs(pixels - TOUCH_PRESET_SMALL) <= 1 or math.abs(pixels - TOUCH_PRESET_LARGE) <= 1
end

local function currentPixels(gui: GuiObject): number
	if gui.Size.X.Scale == 0 and gui.Size.Y.Scale == 0 then
		local offset = math.max(math.abs(gui.Size.X.Offset), math.abs(gui.Size.Y.Offset))
		if offset > 0 then
			return offset
		end
	end

	return math.max(gui.AbsoluteSize.X, gui.AbsoluteSize.Y)
end

local function captureTouch(gui: GuiObject)
	local snap = touchSnaps[gui]
	local pixels = currentPixels(gui)
	local stored = if snap ~= nil then math.max(snap.size.X.Offset, snap.size.Y.Offset) else 0
	-- 크기가 잡히기 전에 스냅샷하면 0 으로 고정되므로, 실제 크기가 생긴 뒤에 다시 잡습니다.
	if snap == nil or (stored <= 0 and pixels > 0) then
		snap = {
			size = gui.Size,
			position = gui.Position,
			descendants = {},
		}
		touchSnaps[gui] = snap
	end

	if snap == nil then
		return
	end

	for _, descendant in gui:GetDescendants() do
		if descendant:IsA("GuiObject") and snap.descendants[descendant] == nil then
			snap.descendants[descendant] = {
				size = descendant.Size,
				position = descendant.Position,
				isRoot = false,
			}
		end
	end
end

local function touchPosition(guiName: string, scale: number): UDim2
	local size = TOUCH_DESIGN_SIZE * scale
	if guiName == "JumpButton" then
		return UDim2.new(1, -(size * 1.5 - 10 * scale), 1, -size * 1.75)
	end

	return UDim2.new(0, size * 0.5, 1, -size * 1.75)
end

local function applyTouchFrame(gui: GuiObject, scale: number, lockPosition: boolean)
	captureTouch(gui)
	local snap = touchSnaps[gui]
	if snap == nil then
		return
	end

	local current = currentPixels(gui)
	local target = TOUCH_DESIGN_SIZE * scale
	if DesignViewport.isReferenceScale(scale) then
		if isPresetSize(current) then
			return
		end
		target = TOUCH_DESIGN_SIZE
	elseif math.abs(current - target) <= 1 then
		return
	end

	local original = math.max(snap.size.X.Offset, snap.size.Y.Offset)
	if original <= 0 then
		original = if isPresetSize(current) then current else TOUCH_DESIGN_SIZE
	end

	gui.Size = UDim2.fromOffset(target, target)
	if lockPosition then
		gui.Position = touchPosition(gui.Name, if DesignViewport.isReferenceScale(scale) then 1 else scale)
	end

	local factor = target / original
	for descendant, descendantSnap in snap.descendants do
		if descendant.Parent == nil then
			continue
		end
		descendant.Size = scaleUDim2(descendantSnap.size, factor)
		if lockPosition then
			descendant.Position = scaleUDim2(descendantSnap.position, factor)
		end
	end
end

local function applyDynamicImages(frame: GuiObject, scale: number)
	for _, descendant in frame:GetDescendants() do
		if not descendant:IsA("GuiObject") then
			continue
		end
		if descendant.Size.X.Scale ~= 0 or descendant.Size.Y.Scale ~= 0 then
			continue
		end

		local offset = math.max(descendant.Size.X.Offset, descendant.Size.Y.Offset)
		local key = "TouchDesignOffset"
		local design = descendant:GetAttribute(key)
		if typeof(design) ~= "number" then
			if offset < 60 or offset > 160 then
				continue
			end
			design = offset
			descendant:SetAttribute(key, design)
		end

		local preset = if design < 95 then TOUCH_PRESET_SMALL else TOUCH_PRESET_LARGE
		local target = TOUCH_DESIGN_SIZE * scale * (design / preset)
		if math.abs(offset - target) <= 1 then
			continue
		end
		descendant.Size = UDim2.fromOffset(target, target)
	end
end

local function applyTouchGui(touchGui: Instance, scale: number)
	for _, descendant in touchGui:GetDescendants() do
		if not descendant:IsA("GuiObject") then
			continue
		end

		if descendant.Name == "JumpButton" or descendant.Name == "ThumbstickFrame" then
			applyTouchFrame(descendant, scale, true)
		elseif descendant.Name == "DynamicThumbstickFrame" then
			applyDynamicImages(descendant, scale)
		end
	end
end

local function applyAll()
	if applying then
		return
	end

	local viewport = getViewportSize()
	local scale = DesignViewport.getScale(viewport)
	local player = Players.LocalPlayer
	local playerGui = if player ~= nil then player:FindFirstChild("PlayerGui") else nil
	if playerGui == nil then
		return
	end

	applying = true
	local hudGui = playerGui:FindFirstChild(HUD_GUI_NAME)
	if hudGui ~= nil and hudGui:IsA("ScreenGui") then
		bindScreen(hudGui)
		applyHudGui(hudGui, scale, viewport)
	end

	local touchGui = playerGui:FindFirstChild(TOUCH_GUI_NAME)
	if touchGui ~= nil then
		bindScreen(touchGui)
		applyTouchGui(touchGui, scale)
	end
	applying = false
end

scheduleApply = function()
	applyAll()
	task.defer(applyAll)
	task.delay(0.2, applyAll)
end

function BottomHudScaleController.init()
	if started then
		return
	end
	started = true

	local player = Players.LocalPlayer
	if player == nil then
		return
	end

	local playerGui = player:WaitForChild("PlayerGui")
	playerGui.ChildAdded:Connect(function(child)
		if child.Name == HUD_GUI_NAME or child.Name == TOUCH_GUI_NAME then
			scheduleApply()
		end
	end)
	playerGui.DescendantAdded:Connect(function(descendant)
		local parent = descendant.Parent
		if parent == nil then
			return
		end
		if descendant.Name == "JumpButton" or descendant.Name == "ThumbstickFrame" or descendant.Name == "DynamicThumbstickFrame" then
			scheduleApply()
		end
	end)

	local function bindCamera(camera: Camera)
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(scheduleApply)
	end

	local camera = Workspace.CurrentCamera
	if camera ~= nil then
		bindCamera(camera)
	end
	Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		local nextCamera = Workspace.CurrentCamera
		if nextCamera ~= nil then
			bindCamera(nextCamera)
			scheduleApply()
		end
	end)

	scheduleApply()
end

return BottomHudScaleController
