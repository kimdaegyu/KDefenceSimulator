--!strict
--[[
	UnitDeckEquipCue (Client)
	역할: 유닛·덱 화면의 장착 인지 연출입니다.
	      선택한 장착 슬롯과 교체 대기 슬롯은 그 상태가 유지되는 동안 계속 흔들립니다.
	      장착 성공이 확인된 뒤에만 포트레이트를 슬롯으로 옮깁니다.
	      실제 덱 데이터는 이 연출이 끝나기 전에 이미 확정됩니다.
]]

local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local Util = Shared:WaitForChild("Util")

local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local ItemIconUtil = require(Util:WaitForChild("ItemIconUtil"))
local UnitIconUtil = require(Util:WaitForChild("UnitIconUtil"))
local UnitDeckGuiBuilder = require(Controllers:WaitForChild("UnitDeckGuiBuilder"))

type UnitDeckGuiRefs = UnitDeckGuiBuilder.UnitDeckGuiRefs
type DeckSlotRefs = UnitDeckGuiBuilder.DeckSlotRefs

export type FlySource = {
	Position: Vector2,
	Size: Vector2,
	Image: string?,
	ImageRectOffset: Vector2?,
	ImageRectSize: Vector2?,
	UnitId: number,
}

type ArmedAssign = {
	Token: number,
	UnitId: number,
	SlotIndex: number,
	PreviousUnitId: number,
	DeckKey: string,
}

type Flight = {
	Token: number,
	UnitId: number,
	SlotIndex: number,
	PreviousUnitId: number,
	DeckKey: string,
	SelectedUnitId: number,
	Generation: number,
	Overlay: ImageLabel?,
	Ghost: ImageLabel?,
	Tweens: { Tween },
}

type ShakeKind = "Focus" | "Replace"

type SlotMotion = {
	ShakeToken: number,
	ShakeTween: Tween?,
	ShakeKind: ShakeKind?,
	Pulse: Tween?,
	Hovered: boolean,
}

local MINT = ColorConstants.Hud.Cost
local EQUIPPED_BADGE_ICON_ID = 10013
local SELECT_SHAKE_DEGREES = 5
local SELECT_SHAKE_SWINGS = 2
local SELECT_SHAKE_SECONDS = 0.62
local REPLACE_SHAKE_DEGREES = 4
local REPLACE_SHAKE_SWINGS = 2
local REPLACE_SHAKE_SECONDS = 0.5
local FLY_SECONDS = 0.24
local GHOST_SECONDS = 0.12
local POP_SECONDS = 0.12

local UnitDeckEquipCue = {}

local motions: { [number]: SlotMotion } = {}
local suppressRing = false
local armed: ArmedAssign? = nil
local flight: Flight? = nil
local flightGeneration = 0
local concealedSlot: number? = nil
local hoverBound: { [number]: boolean } = {}
local replaceHover = false
local poppingSlot: number? = nil
local popTweens: { Tween } = {}

local function motionOf(slotIndex: number): SlotMotion
	local current = motions[slotIndex]
	if current == nil then
		current = { ShakeToken = 0, ShakeTween = nil, ShakeKind = nil, Pulse = nil, Hovered = false }
		motions[slotIndex] = current
	end
	return current
end

function UnitDeckEquipCue.isBusy(): boolean
	return armed ~= nil or flight ~= nil
end

function UnitDeckEquipCue.hasFlight(): boolean
	return flight ~= nil
end

function UnitDeckEquipCue.flightUnitId(): number?
	return if flight ~= nil then flight.UnitId else nil
end

function UnitDeckEquipCue.concealedSlot(): number?
	return concealedSlot
end

local function stopPulse(slotIndex: number)
	local motion = motions[slotIndex]
	if motion == nil or motion.Pulse == nil then
		return
	end
	motion.Pulse:Cancel()
	motion.Pulse = nil
end

local function cancelTweens(list: { Tween })
	for _, tween in list do
		tween:Cancel()
	end
	table.clear(list)
end

local function destroyFlyer(current: Flight)
	cancelTweens(current.Tweens)
	if current.Overlay ~= nil then
		current.Overlay:Destroy()
		current.Overlay = nil
	end
	if current.Ghost ~= nil then
		current.Ghost:Destroy()
		current.Ghost = nil
	end
end

function UnitDeckEquipCue.dropArmed(token: number?)
	if armed == nil then
		return
	end
	if token == nil or armed.Token == token then
		armed = nil
		if flight == nil then
			suppressRing = false
			concealedSlot = nil
		end
	end
end

local function stopPop()
	for _, tween in popTweens do
		tween:Cancel()
	end
	table.clear(popTweens)
	poppingSlot = nil
end

local function resetHost(host: GuiObject)
	host.Rotation = 0
	local scale = host:FindFirstChild("SlotVisualScale")
	if scale ~= nil and scale:IsA("UIScale") then
		scale.Scale = 1
	end
end

local function ensureScale(host: GuiObject): UIScale
	local existing = host:FindFirstChild("SlotVisualScale")
	if existing ~= nil and existing:IsA("UIScale") then
		return existing
	end
	local created = Instance.new("UIScale")
	created.Name = "SlotVisualScale"
	created.Scale = 1
	created.Parent = host
	return created
end

local function ringStroke(ring: Frame): UIStroke?
	local stroke = ring:FindFirstChild("Stroke")
	if stroke ~= nil and stroke:IsA("UIStroke") then
		return stroke
	end
	return nil
end

local function hideRing(slot: DeckSlotRefs, name: string)
	local ring = slot.Button:FindFirstChild(name)
	if ring ~= nil and ring:IsA("Frame") then
		ring.Visible = false
		local stroke = ringStroke(ring)
		if stroke ~= nil then
			stroke.Transparency = 0
			stroke.Color = MINT
		end
	end
end

local function stopShake(slotIndex: number)
	local motion = motions[slotIndex]
	if motion == nil then
		return
	end
	motion.ShakeToken += 1
	motion.ShakeKind = nil
	if motion.ShakeTween ~= nil then
		motion.ShakeTween:Cancel()
		motion.ShakeTween = nil
	end
end

local function ensureShake(
	slotIndex: number,
	host: GuiObject,
	kind: ShakeKind,
	degrees: number,
	swings: number,
	seconds: number,
	reduced: boolean
)
	local motion = motionOf(slotIndex)
	if reduced then
		if motion.ShakeKind ~= nil or motion.ShakeTween ~= nil or host.Rotation ~= 0 then
			stopShake(slotIndex)
			host.Rotation = 0
		end
		return
	end
	if motion.ShakeKind == kind then
		return
	end
	stopShake(slotIndex)
	local token = motion.ShakeToken
	motion.ShakeKind = kind
	host.Rotation = 0
	local steps = swings * 2 + 1
	local stepSeconds = seconds / steps
	local sequence = table.create(steps)
	for _ = 1, swings do
		table.insert(sequence, degrees)
		table.insert(sequence, -degrees)
	end
	table.insert(sequence, 0)
	local function run(index: number)
		if motion.ShakeToken ~= token then
			return
		end
		local tween = TweenService:Create(host, TweenInfo.new(stepSeconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
			Rotation = sequence[index],
		})
		motion.ShakeTween = tween
		tween.Completed:Connect(function(state)
			if motion.ShakeTween == tween then
				motion.ShakeTween = nil
			end
			if motion.ShakeToken ~= token or state ~= Enum.PlaybackState.Completed then
				return
			end
			run(if index < #sequence then index + 1 else 1)
		end)
		tween:Play()
	end
	run(1)
end

local function centerHost(host: GuiObject)
	host.AnchorPoint = Vector2.new(0.5, 0.5)
	host.Position = UDim2.fromScale(0.5, 0.5)
	host.Size = UDim2.fromScale(1, 1)
	ensureScale(host)
end

local function setHover(slot: DeckSlotRefs, slotIndex: number, hovered: boolean)
	local motion = motionOf(slotIndex)
	local scale = ensureScale(slot.SlotHost)
	local pointer = UserInputService.MouseEnabled and not UserInputService.TouchEnabled
	if not replaceHover or flight ~= nil or not pointer then
		motion.Hovered = false
		if slotIndex ~= poppingSlot then
			scale.Scale = 1
		end
		return
	end
	motion.Hovered = hovered
	scale.Scale = if hovered then 1.05 else 1
end

function UnitDeckEquipCue.bindSlot(slotIndex: number, slot: DeckSlotRefs)
	if hoverBound[slotIndex] == true then
		return
	end
	hoverBound[slotIndex] = true
	centerHost(slot.SlotHost)
	slot.Button.MouseEnter:Connect(function()
		if flight ~= nil or not UserInputService.MouseEnabled or UserInputService.TouchEnabled then
			return
		end
		setHover(slot, slotIndex, true)
	end)
	slot.Button.MouseLeave:Connect(function()
		setHover(slot, slotIndex, false)
	end)
end

local function clearSlotVisual(slot: DeckSlotRefs, slotIndex: number, keepShake: boolean)
	local motion = motionOf(slotIndex)
	if not keepShake then
		stopShake(slotIndex)
		resetHost(slot.SlotHost)
	end
	motion.Hovered = false
	stopPulse(slotIndex)
	hideRing(slot, "FocusRing")
	hideRing(slot, "ReplaceRing")
	local scale = slot.SlotHost:FindFirstChild("SlotVisualScale")
	if scale ~= nil and scale:IsA("UIScale") then
		scale.Scale = 1
	end
end

function UnitDeckEquipCue.cancel(ui: UnitDeckGuiRefs?)
	armed = nil
	suppressRing = false
	concealedSlot = nil
	replaceHover = false
	stopPop()
	local current = flight
	flight = nil
	flightGeneration += 1
	if current ~= nil then
		destroyFlyer(current)
	end
	if ui == nil then
		return
	end
	for slotIndex, slot in ui.DeckSlots do
		clearSlotVisual(slot, slotIndex, false)
	end
end

function UnitDeckEquipCue.prepare(ui: UnitDeckGuiRefs, open: boolean, deckKey: string, selectedUnitId: number?)
	local current = flight
	if current == nil then
		if not open then
			UnitDeckEquipCue.cancel(ui)
		end
		return
	end
	local changed = not open or current.DeckKey ~= deckKey or current.SelectedUnitId ~= selectedUnitId
	if changed then
		UnitDeckEquipCue.cancel(ui)
	end
end

function UnitDeckEquipCue.arm(token: number, unitId: number, slotIndex: number, previousUnitId: number, deckKey: string)
	armed = {
		Token = token,
		UnitId = unitId,
		SlotIndex = slotIndex,
		PreviousUnitId = previousUnitId,
		DeckKey = deckKey,
	}
end

function UnitDeckEquipCue.claim(token: number, deckKey: string, slotHasUnit: (number, number) -> boolean): boolean
	local pending = armed
	if pending == nil or pending.Token ~= token then
		return false
	end
	if pending.DeckKey ~= deckKey or not slotHasUnit(pending.SlotIndex, pending.UnitId) then
		armed = nil
		return false
	end
	armed = nil
	suppressRing = true
	concealedSlot = pending.SlotIndex
	flight = {
		Token = pending.Token,
		UnitId = pending.UnitId,
		SlotIndex = pending.SlotIndex,
		PreviousUnitId = pending.PreviousUnitId,
		DeckKey = deckKey,
		SelectedUnitId = pending.UnitId,
		Generation = flightGeneration,
		Overlay = nil,
		Ghost = nil,
		Tweens = {},
	}
	return true
end

local function screenOffset(gui: ScreenGui, absolute: Vector2): Vector2
	return absolute - gui.AbsolutePosition
end

local function makeFlyer(parent: Instance, source: FlySource, zIndex: number): ImageLabel
	local image = Instance.new("ImageLabel")
	image.Name = "EquipFlyer"
	image.BackgroundTransparency = 1
	image.BorderSizePixel = 0
	image.AnchorPoint = Vector2.zero
	image.Active = false
	image.Interactable = false
	image.ScaleType = Enum.ScaleType.Crop
	image.ZIndex = zIndex
	image.Size = UDim2.fromOffset(source.Size.X, source.Size.Y)
	if source.Image ~= nil and source.Image ~= "" then
		image.Image = source.Image
		image.ImageRectOffset = source.ImageRectOffset or Vector2.zero
		image.ImageRectSize = source.ImageRectSize or Vector2.zero
	else
		UnitIconUtil.apply(image, source.UnitId)
	end
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = image
	image.Parent = parent
	return image
end

local function finishFlight(ui: UnitDeckGuiRefs, generation: number, onSettled: () -> ())
	local current = flight
	if current == nil or current.Generation ~= generation then
		return
	end
	destroyFlyer(current)
	flight = nil
	concealedSlot = nil
	suppressRing = false
	local slot = ui.DeckSlots[current.SlotIndex]
	local arrivedSlot = current.SlotIndex
	if slot ~= nil then
		local scale = ensureScale(slot.SlotHost)
		scale.Scale = 1
		stopPop()
		poppingSlot = arrivedSlot
		local up = TweenService:Create(scale, TweenInfo.new(POP_SECONDS * 0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Scale = 1.06,
		})
		local back = TweenService:Create(scale, TweenInfo.new(POP_SECONDS * 0.55, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Scale = 1,
		})
		table.insert(popTweens, up)
		table.insert(popTweens, back)
		up.Completed:Connect(function(state)
			if state ~= Enum.PlaybackState.Completed or poppingSlot ~= arrivedSlot or scale.Parent == nil then
				return
			end
			back:Play()
		end)
		back.Completed:Connect(function(state)
			if state == Enum.PlaybackState.Completed and poppingSlot == arrivedSlot then
				poppingSlot = nil
				scale.Scale = 1
			end
		end)
		up:Play()
	end
	onSettled()
end

function UnitDeckEquipCue.begin(ui: UnitDeckGuiRefs, source: FlySource, reduced: boolean, onSettled: () -> ())
	local current = flight
	if current == nil or not ui.ScreenGui.Enabled then
		concealedSlot = nil
		suppressRing = false
		flight = nil
		onSettled()
		return
	end
	local slot = ui.DeckSlots[current.SlotIndex]
	if slot == nil or reduced or source.Size.X < 2 or source.Size.Y < 2 then
		flight = nil
		concealedSlot = nil
		suppressRing = false
		onSettled()
		return
	end
	local generation = current.Generation
	local gui = ui.ScreenGui
	if current.PreviousUnitId > 0 then
		local ghostSource: FlySource = {
			Position = slot.Button.AbsolutePosition,
			Size = slot.Button.AbsoluteSize,
			UnitId = current.PreviousUnitId,
		}
		local ghost = makeFlyer(gui, ghostSource, 40)
		local origin = screenOffset(gui, ghostSource.Position)
		ghost.Position = UDim2.fromOffset(origin.X, origin.Y)
		current.Ghost = ghost
		local fade = TweenService:Create(ghost, TweenInfo.new(GHOST_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			ImageTransparency = 1,
		})
		table.insert(current.Tweens, fade)
		fade.Completed:Connect(function()
			if current.Ghost == ghost then
				ghost:Destroy()
				current.Ghost = nil
			end
		end)
		fade:Play()
	end
	local flyer = makeFlyer(gui, source, 41)
	current.Overlay = flyer
	local start = screenOffset(gui, source.Position)
	flyer.Position = UDim2.fromOffset(start.X, start.Y)
	local destination = screenOffset(gui, slot.Button.AbsolutePosition)
	local goal = slot.Button.AbsoluteSize
	local move = TweenService:Create(flyer, TweenInfo.new(FLY_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = UDim2.fromOffset(destination.X, destination.Y),
		Size = UDim2.fromOffset(math.max(1, goal.X), math.max(1, goal.Y)),
	})
	table.insert(current.Tweens, move)
	move.Completed:Connect(function(state)
		if state ~= Enum.PlaybackState.Completed then
			return
		end
		finishFlight(ui, generation, onSettled)
	end)
	move:Play()
end

function UnitDeckEquipCue.sync(
	ui: UnitDeckGuiRefs,
	open: boolean,
	reduced: boolean,
	isPicking: boolean,
	deckKey: string,
	selectedUnitId: number?,
	equippedSlot: number?,
	replaceable: { [number]: boolean }
)
	if not open then
		UnitDeckEquipCue.cancel(ui)
		return
	end
	replaceHover = isPicking
	local selectedEquipped = equippedSlot ~= nil and selectedUnitId ~= nil and not isPicking
	for slotIndex, slot in ui.DeckSlots do
		centerHost(slot.SlotHost)
		local replacing = isPicking and replaceable[slotIndex] == true
		local focusing = selectedEquipped and slotIndex == equippedSlot and not suppressRing
		if not replacing and slotIndex ~= poppingSlot then
			motionOf(slotIndex).Hovered = false
			local scale = slot.SlotHost:FindFirstChild("SlotVisualScale")
			if scale ~= nil and scale:IsA("UIScale") and flight == nil then
				scale.Scale = 1
			end
		end
		hideRing(slot, "ReplaceRing")
		hideRing(slot, "FocusRing")
		if replacing then
			ensureShake(slotIndex, slot.SlotHost, "Replace", REPLACE_SHAKE_DEGREES, REPLACE_SHAKE_SWINGS, REPLACE_SHAKE_SECONDS, reduced)
		elseif focusing then
			ensureShake(slotIndex, slot.SlotHost, "Focus", SELECT_SHAKE_DEGREES, SELECT_SHAKE_SWINGS, SELECT_SHAKE_SECONDS, reduced)
		else
			local motion = motions[slotIndex]
			if motion ~= nil and (motion.ShakeKind ~= nil or motion.ShakeTween ~= nil or slot.SlotHost.Rotation ~= 0) then
				stopShake(slotIndex)
				slot.SlotHost.Rotation = 0
			end
		end
	end
end

function UnitDeckEquipCue.applyBadge(host: Frame, equipped: boolean)
	local existing = host:FindFirstChild("EquippedBadge")
	local badge = if existing ~= nil and existing:IsA("Frame") then existing else nil
	if not equipped then
		if badge ~= nil then
			badge.Visible = false
		end
		return
	end
	if badge == nil then
		local created = Instance.new("Frame")
		created.Name = "EquippedBadge"
		created.Active = false
		created.Interactable = false
		created.AnchorPoint = Vector2.new(1, 1)
		created.Position = UDim2.new(1, -1, 0.76, 0)
		created.Size = UDim2.fromOffset(14, 14)
		created.BackgroundColor3 = Color3.new(0, 0, 0)
		created.BackgroundTransparency = 0.4
		created.BorderSizePixel = 0
		created.ZIndex = 60
		created.Parent = host
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(1, 0)
		corner.Parent = created
		local icon = Instance.new("ImageLabel")
		icon.Name = "Check"
		icon.BackgroundTransparency = 1
		icon.AnchorPoint = Vector2.new(0.5, 0.5)
		icon.Position = UDim2.fromScale(0.5, 0.5)
		icon.Size = UDim2.new(1, -3, 1, -3)
		icon.ScaleType = Enum.ScaleType.Fit
		icon.Active = false
		icon.Interactable = false
		icon.ZIndex = 61
		icon.Parent = created
		ItemIconUtil.apply(icon, EQUIPPED_BADGE_ICON_ID)
		icon.ImageColor3 = MINT
		badge = created
	end
	badge.Position = UDim2.new(1, -1, 0.76, 0)
	badge.Size = UDim2.fromOffset(14, 14)
	badge.BackgroundColor3 = Color3.new(0, 0, 0)
	badge.BackgroundTransparency = 0.4
	local icon = badge:FindFirstChild("Check")
	if icon ~= nil and icon:IsA("ImageLabel") then
		icon.Size = UDim2.new(1, -3, 1, -3)
		ItemIconUtil.apply(icon, EQUIPPED_BADGE_ICON_ID)
		icon.ImageColor3 = MINT
	end
	badge.Visible = true
end

return UnitDeckEquipCue
