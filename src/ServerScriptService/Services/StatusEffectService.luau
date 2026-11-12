--!strict
--[[
	StatusEffectService
	역할: 투사체 적중 시 UnitData.StatusEffectId 를 적용합니다.
	      시각 ElementType 과 분리되어, 같은 Arrow Visual 에 다른 효과를 붙일 수 있습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local HttpService = game:GetService("HttpService")
local Enums = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Enums"))
local UnitManager = require(ServerScriptService:WaitForChild("Managers"):WaitForChild("UnitManager"))
local StatusEffectService = {}

export type TimedEffect = {
	EffectInstanceId: string, TargetId: number, StatusEffectId: string, AttackerId: number,
	ElementType: Enums.ElementType, AppliedAt: number, EndTime: number,
}
local active: { [number]: { TimedEffect } } = {}
local nextId = 0
local lastStep = 0

local function findModel(targetId: number): Model?
	local unit = UnitManager.getUnit(targetId)
	if unit ~= nil and unit.Model ~= nil then
		return unit.Model
	end
	local units = workspace:FindFirstChild("Units")
	local model = if units ~= nil then units:FindFirstChild(tostring(targetId)) else nil
	if model ~= nil and model:IsA("Model") then
		return model
	end
	return nil
end

local function encodeVisual(effects: { TimedEffect }?): string?
	if effects == nil then
		return nil
	end
	-- 표시에 쓰는 필드만 실습니다. 전투 규칙은 getActive 의 원본 기록을 봅니다.
	local slim = table.create(#effects)
	for index, effect in effects do
		slim[index] = {
			EffectInstanceId = effect.EffectInstanceId,
			ElementType = effect.ElementType,
			AppliedAt = effect.AppliedAt,
			EndTime = effect.EndTime,
		}
	end
	return HttpService:JSONEncode(slim)
end

local function sync(targetId: number)
	local model = findModel(targetId)
	if model == nil then
		return
	end
	local encoded = encodeVisual(active[targetId])
	if model:GetAttribute("DebuffVFX") == encoded then
		return
	end
	model:SetAttribute("DebuffVFX", encoded)
end

-- Explicit server-owned duration only. Legacy apply() has no duration data and stays a log.
function StatusEffectService.applyTimed(targetId: number, statusEffectId: string, attackerId: number,
	element: Enums.ElementType, duration: number, effectInstanceId: string?): string
	assert(Enums.parseElementType(element) ~= nil, "Invalid status ElementType")
	assert(duration > 0 and duration < math.huge, "Status duration must be finite and positive")
	local now = workspace:GetServerTimeNow()
	local effects: { TimedEffect } = active[targetId] or {}
	active[targetId] = effects
	if effectInstanceId ~= nil then
		for _, effect in effects do
			if effect.EffectInstanceId == effectInstanceId then
				assert(effect.ElementType == element and effect.StatusEffectId == statusEffectId, "Refresh must keep status identity")
				effect.EndTime = now + duration
				sync(targetId)
				return effectInstanceId
			end
		end
	end
	nextId += 1
	local id = effectInstanceId or `status_{nextId}`
	table.insert(effects, { EffectInstanceId = id, TargetId = targetId, StatusEffectId = statusEffectId,
		AttackerId = attackerId, ElementType = element, AppliedAt = now, EndTime = now + duration })
	sync(targetId)
	return id
end

function StatusEffectService.remove(targetId: number, effectInstanceId: string)
	local effects = active[targetId]
	if effects == nil then return end
	for i = #effects, 1, -1 do
		if effects[i].EffectInstanceId == effectInstanceId then table.remove(effects, i) end
	end
	if #effects == 0 then active[targetId] = nil end
	sync(targetId)
end

function StatusEffectService.clearTarget(targetId: number)
	active[targetId] = nil
	sync(targetId)
end

function StatusEffectService.shiftTimes(seconds: number)
	if seconds == 0 then
		return
	end
	for targetId, effects in active do
		for _, effect in effects do
			effect.AppliedAt += seconds
			effect.EndTime += seconds
		end
		sync(targetId)
	end
	lastStep += seconds
end

function StatusEffectService.clearAll()
	for targetId in active do StatusEffectService.clearTarget(targetId) end
end

-- Called from the existing projectile scheduler. Gameplay expiry, no cosmetic animation.
function StatusEffectService.step()
	local now = workspace:GetServerTimeNow()
	if now - lastStep < 0.1 then return end
	lastStep = now
	for targetId, effects in active do
		local changed = false
		for i = #effects, 1, -1 do
			if effects[i].EndTime <= now then table.remove(effects, i); changed = true end
		end
		if #effects == 0 then active[targetId] = nil end
		if changed then sync(targetId) end
	end
end

function StatusEffectService.getActive(targetId: number): { TimedEffect }
	local result: { TimedEffect } = {}
	local now = workspace:GetServerTimeNow()
	local source: { TimedEffect } = active[targetId] or {}
	for _, effect in source do
		if effect.EndTime > now then table.insert(result, table.clone(effect)) end
	end
	return result
end

export type AppliedEffect = {
	TargetId: number,
	StatusEffectId: string,
	AttackerId: number,
	AppliedAt: number,
}

local lastApplied: { AppliedEffect } = {}
local MAX_LOG = 32

function StatusEffectService.init()
	table.clear(lastApplied)
	StatusEffectService.clearAll()
end

function StatusEffectService.apply(targetId: number, statusEffectId: string?, attackerId: number)
	if statusEffectId == nil then
		return
	end

	table.insert(lastApplied, {
		TargetId = targetId,
		StatusEffectId = statusEffectId,
		AttackerId = attackerId,
		AppliedAt = os.clock(),
	})
	while #lastApplied > MAX_LOG do
		table.remove(lastApplied, 1)
	end
end

function StatusEffectService.getLastApplied(): { AppliedEffect }
	return lastApplied
end

function StatusEffectService.clearLog()
	table.clear(lastApplied)
end

return StatusEffectService
