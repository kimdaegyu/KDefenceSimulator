--!strict
-- One reusable Highlight per model. All timing is driven by VFXController's single scheduler.
local TweenService = game:GetService("TweenService")
local Shared = script.Parent.Parent
local Enums = require(Shared:WaitForChild("Enums"))
local VFXData = require(Shared:WaitForChild("Data"):WaitForChild("VFXData"))
local CombatVFXUtil = require(script.Parent:WaitForChild("CombatVFXUtil"))

export type Effect = { EffectInstanceId: string, ElementType: Enums.ElementType, AppliedAt: number, EndTime: number }
type QueuedEffect = Effect & { Shown: boolean }
type State = {
	Highlight: Highlight, Queue: { QueuedEffect }, ActiveId: string?, NextPulse: number,
	HitEndTime: number, Tween: Tween?,
	InstanceId: any,
	BossOutline: boolean,
	BossColor: Color3,
}
local states: { [Model]: State } = {}
local hitFlashEnabled = true
local UnitFlashVFX = {}

function UnitFlashVFX.setHitFlashEnabled(enabled: boolean)
	hitFlashEnabled = enabled
end

local function stateFor(model: Model): State
	local existing = states[model]
	if existing ~= nil then
		if existing.InstanceId == model:GetAttribute("InstanceId") then return existing end
		if existing.Tween ~= nil then existing.Tween:Cancel() end
		existing.Highlight:Destroy()
	end
	local highlight = Instance.new("Highlight")
	highlight.Name = "CombatHighlight"
	highlight.Adornee = model
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Enabled = false
	highlight.Parent = model
	local state: State = { Highlight = highlight, Queue = {}, ActiveId = nil, NextPulse = 0, HitEndTime = 0, Tween = nil,
		InstanceId = model:GetAttribute("InstanceId"), BossOutline = false, BossColor = Color3.fromRGB(220, 170, 255) }
	states[model] = state
	return state
end

local function cancel(state: State)
	if state.Tween ~= nil then state.Tween:Cancel(); state.Tween = nil end
	state.Highlight.Enabled = state.BossOutline
	state.Highlight.FillTransparency = 1
	state.Highlight.OutlineTransparency = if state.BossOutline then 0.15 else 1
	state.Highlight.OutlineColor = state.BossColor
	state.HitEndTime = 0
end

function UnitFlashVFX.ensureBossOutline(model: Model)
	if model:GetAttribute("IsBoss") ~= true or model:GetAttribute("UnitState") == Enums.UnitState.Dead then return end
	local state = stateFor(model)
	state.BossOutline = true
	local color = model:GetAttribute("BossGaugeColor")
	if typeof(color) == "Color3" then state.BossColor = color end
	state.Highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	if state.ActiveId == nil and state.HitEndTime == 0 then cancel(state) end
end

local function flash(state: State, element: Enums.ElementType, duration: number)
	cancel(state)
	local row = VFXData.UnitFlash[element]
	local color = VFXData.Element[element]
	local highlight = state.Highlight
	highlight.FillColor = color.Color
	highlight.OutlineColor = color.AccentColor
	highlight.FillTransparency = row.HighlightFillTransparency
	highlight.OutlineTransparency = row.HighlightOutlineTransparency
	highlight.Enabled = true
	local tween = TweenService:Create(highlight, TweenInfo.new(duration, Enum.EasingStyle.Linear),
		{ FillTransparency = 1, OutlineTransparency = if state.BossOutline then 0.15 else 1 })
	state.Tween = tween
	tween:Play()
end

-- Pure timing helper is also exercised by the Studio tests.
function UnitFlashVFX.pulseDuration(element: Enums.ElementType, endTime: number, now: number): number
	local row = VFXData.UnitFlash[element]
	return math.max(0, math.min(row.FlashDuration, row.PulseInterval, endTime - now))
end

function UnitFlashVFX.hit(model: Model, now: number)
	if not hitFlashEnabled then
		return
	end
	local state = stateFor(model)
	if state.HitEndTime > now then return end
	for _, effect in state.Queue do if effect.EndTime > now then return end end
	flash(state, Enums.ElementTypes.None, VFXData.UnitFlash.None.FlashDuration)
	state.HitEndTime = now + VFXData.UnitFlash.None.FlashDuration
end

-- Reconcile authoritative snapshots. Refreshing the same ID preserves FIFO order and Shown.
function UnitFlashVFX.sync(model: Model, effects: { Effect }, now: number)
	if #effects == 0 and states[model] == nil then return end
	local state = stateFor(model)
	local byId: { [string]: Effect } = {}
	for _, effect in effects do
		if effect.EndTime > now then byId[effect.EffectInstanceId] = effect end
	end
	for i = #state.Queue, 1, -1 do
		local effect = state.Queue[i]
		local updated = byId[effect.EffectInstanceId]
		if updated == nil then
			table.remove(state.Queue, i)
		else
			effect.EndTime = updated.EndTime
			byId[effect.EffectInstanceId] = nil
		end
	end
	-- Snapshot already has server application order (stable insertion order for ties).
	for _, effect in effects do
		if byId[effect.EffectInstanceId] ~= nil then
			table.insert(state.Queue, { EffectInstanceId = effect.EffectInstanceId, ElementType = effect.ElementType,
				AppliedAt = effect.AppliedAt, EndTime = effect.EndTime, Shown = false })
			byId[effect.EffectInstanceId] = nil
		end
	end
end

function UnitFlashVFX.remove(model: Model)
	local state = states[model]
	if state == nil then return end
	cancel(state)
	state.Highlight:Destroy()
	states[model] = nil
end

function UnitFlashVFX.update(now: number)
	for model, state in states do
		if not model:IsDescendantOf(workspace) or model:GetAttribute("UnitState") == Enums.UnitState.Dead
			or state.InstanceId ~= model:GetAttribute("InstanceId") then
			UnitFlashVFX.remove(model)
			continue
		end
		for i = #state.Queue, 1, -1 do
			if state.Queue[i].EndTime <= now then table.remove(state.Queue, i) end
		end
		local effect = state.Queue[1]
		if effect ~= nil then
			if state.ActiveId ~= effect.EffectInstanceId then
				cancel(state)
				state.ActiveId = effect.EffectInstanceId
				state.NextPulse = now
			end
			if not effect.Shown then
				effect.Shown = true
				local row = VFXData.UnitFlash[effect.ElementType]
				CombatVFXUtil.burst(row.StartBurstPresetId, row.StartBurstCount, model:GetPivot().Position)
			end
			if now >= state.NextPulse then
				flash(state, effect.ElementType, UnitFlashVFX.pulseDuration(effect.ElementType, effect.EndTime, now))
				local interval = VFXData.UnitFlash[effect.ElementType].PulseInterval
				-- Skip missed pulses under load; never extend the gameplay expiry.
				state.NextPulse += (math.floor((now - state.NextPulse) / interval) + 1) * interval
			end
		elseif state.ActiveId ~= nil then
			cancel(state)
			state.ActiveId = nil
		elseif state.HitEndTime > 0 and now >= state.HitEndTime then
			cancel(state)
		end
	end
end

function UnitFlashVFX.clear()
	for model in states do UnitFlashVFX.remove(model) end
end

function UnitFlashVFX.getState(model: Model): { ActiveId: string?, QueueCount: number, HitEndTime: number }?
	local state = states[model]
	return if state ~= nil then { ActiveId = state.ActiveId, QueueCount = #state.Queue, HitEndTime = state.HitEndTime } else nil
end

return UnitFlashVFX
