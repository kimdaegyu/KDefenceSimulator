--!strict
--[[
	VFXController
	역할: 월드 이펙트(타워 폭발 / 유닛 소멸) 클라이언트 연출을 담당합니다.
	      투사체 Visual 은 ProjectileVisualController 가 담당합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local Diagnostics = require(Util:WaitForChild("CombatDiagnostics"))
local WorldVFXUtil = require(Util:WaitForChild("WorldVFXUtil"))
local Enums = require(Shared:WaitForChild("Enums"))
local CombatVFXUtil = require(Util:WaitForChild("CombatVFXUtil"))
local UnitFlashVFX = require(Util:WaitForChild("UnitFlashVFX"))
local ElementStatusVisualData = require(Shared:WaitForChild("Data"):WaitForChild("ElementStatusVisualData"))
local ElementStatusVisualController = require(script.Parent:WaitForChild("ElementStatusVisualController"))
local SummonVFXUtil = require(Util:WaitForChild("SummonVFXUtil"))

local VFXController = {}
local remoteConnection: RBXScriptConnection? = nil
local heartbeat: RBXScriptConnection? = nil
local settingsBound = false
local snapshots: { [Model]: string } = {}
local identities: { [Model]: any } = {}
local seenImpacts: { [string]: number } = {}
local pendingHits: { [number]: number } = {}
local ended = false
local elapsed = 0

local function findUnit(id: number): Model?
	local units = workspace:FindFirstChild("Units")
	local model = if units ~= nil then units:FindFirstChild(tostring(id)) else nil
	return if model ~= nil and model:IsA("Model") then model else nil
end

local function findImpactHost(targetId: number): BasePart?
	local model = findUnit(targetId)
	if model == nil then
		return nil
	end
	for _, name in { "UpperTorso", "Torso" } do
		local torso = model:FindFirstChild(name, true)
		if torso ~= nil and torso:IsA("BasePart") then
			return torso
		end
	end
	return nil
end

local function syncDebuffs(model: Model, now: number)
	local identity = model:GetAttribute("InstanceId")
	if identities[model] ~= identity then
		UnitFlashVFX.remove(model)
		snapshots[model] = nil
		identities[model] = identity
	end
	UnitFlashVFX.ensureBossOutline(model)
	local raw = model:GetAttribute("DebuffVFX")
	local encoded = if typeof(raw) == "string" then raw else ""
	if snapshots[model] == encoded then return end
	snapshots[model] = encoded
	local effects: { UnitFlashVFX.Effect } = {}
	if encoded ~= "" then
		local ok, decoded = pcall(function() return HttpService:JSONDecode(encoded) end)
		if ok and typeof(decoded) == "table" then
			for _, effect in decoded do
				if typeof(effect) == "table" and typeof(effect.EffectInstanceId) == "string"
					and not ElementStatusVisualData.isPersistentStatusEffect(effect.EffectInstanceId)
					and typeof(effect.ElementType) == "string" and Enums.parseElementType(effect.ElementType) ~= nil
					and typeof(effect.EndTime) == "number" and effect.EndTime < math.huge
					and typeof(effect.AppliedAt) == "number" and effect.AppliedAt <= now
					and effect.EndTime > now then
					table.insert(effects, effect)
				end
			end
		end
	end
	UnitFlashVFX.sync(model, effects, now)
end

function VFXController.clearCombat()
	UnitFlashVFX.clear()
	table.clear(snapshots)
	table.clear(identities)
	table.clear(seenImpacts)
	table.clear(pendingHits)
	require(script.Parent:WaitForChild("ProjectileVisualController")).clear()
	require(script.Parent:WaitForChild("AuraEffectController")).clear()
	require(script.Parent:WaitForChild("AuraIndicatorController")).clear()
	ElementStatusVisualController.clear()
	CombatVFXUtil.clear()
	SummonVFXUtil.clear()
end

function VFXController.setQuality(value: Enums.VFXQuality)
	CombatVFXUtil.setQuality(value)
	SummonVFXUtil.setQuality(value)
end

function VFXController.setReduced(enabled: boolean)
	SummonVFXUtil.setReduced(enabled)
	CombatVFXUtil.setReducedDecorative(enabled)
	WorldVFXUtil.setDecorativeMultiplier(if enabled then 0.5 else 1)
	UnitFlashVFX.setHitFlashEnabled(not enabled)
end

local function handleCombatEvent(payload: any)
	if ended then return end
	local now = workspace:GetServerTimeNow()
	if payload.Action == "Summon" then
		SummonVFXUtil.queue(payload)
		return
	end
	if payload.Action == "Hit" and typeof(payload.TargetId) == "number" then
		local model = findUnit(payload.TargetId)
		if model ~= nil then
			syncDebuffs(model, now)
			UnitFlashVFX.hit(model, now)
		else
			pendingHits[payload.TargetId] = now + 0.25
		end
		return
	end
	local element = if typeof(payload.ElementType) == "string" then Enums.parseElementType(payload.ElementType) else nil
	if payload.Action == "Impact" and typeof(payload.InstanceId) == "string" then
		if element == nil or typeof(payload.Position) ~= "Vector3" then
			print(`[ImpactVFX] {payload.InstanceId} skipped invalid payload element={payload.ElementType}`)
			return
		end
		if seenImpacts[payload.InstanceId] ~= nil then
			print(`[ImpactVFX] {payload.InstanceId} skipped duplicate`)
			return
		end
		seenImpacts[payload.InstanceId] = now + 10
		local follow = if typeof(payload.TargetId) == "number" then findImpactHost(payload.TargetId) else nil
		local scale = if typeof(payload.Scale) == "number" then payload.Scale else nil
		local detail = CombatVFXUtil.impact(element, payload.Position, follow, scale)
		-- print(`[ImpactVFX] {payload.InstanceId} element={element} target={payload.TargetId} {detail}`)
		return
	end
	if element == nil or typeof(payload.Position) ~= "Vector3" then return end
	if payload.Action == "Area" and typeof(payload.Radius) == "number" then
		local position = payload.Position
		if typeof(payload.TargetId) == "number" then
			local model = findUnit(payload.TargetId)
			if model ~= nil then
				position = model:GetPivot().Position
			end
		end
		CombatVFXUtil.area(element, position, payload.Radius)
	end
end

local function update(dt: number)
	local matchState = ReplicatedStorage:FindFirstChild("MatchState")
	local isEnded = matchState ~= nil and matchState:GetAttribute("MatchPhase") == Enums.MatchPhase.Ended
	if isEnded and not ended then
		SummonVFXUtil.seal()
		VFXController.clearCombat()
	end
	ended = isEnded
	if ended then return end
	local now = workspace:GetServerTimeNow()
	elapsed += dt
	if elapsed >= 0.05 then
		elapsed = 0
		local units = workspace:FindFirstChild("Units")
		if units ~= nil then
			for _, model in units:GetChildren() do
				if model:IsA("Model") then syncDebuffs(model, now) end
			end
		end
		for model in snapshots do
			if not model:IsDescendantOf(workspace) then
				snapshots[model] = nil
				identities[model] = nil
				UnitFlashVFX.remove(model)
			end
		end
		for id, expiry in pendingHits do
			local model = findUnit(id)
			if expiry <= now then pendingHits[id] = nil
			elseif model ~= nil then
				UnitFlashVFX.hit(model, now)
				pendingHits[id] = nil
			end
		end
		for id, expiry in seenImpacts do if expiry <= now then seenImpacts[id] = nil end end
	end
	UnitFlashVFX.update(now)
	ElementStatusVisualController.update(dt)
end

function VFXController.playAtPosition(effectId: string, position: Vector3, scale: number?)
	local resolvedScale = if typeof(scale) == "number" then scale else 1

	if effectId == IngameConstants.VFX.TowerDestroy then
		WorldVFXUtil.playTowerDestroy(position, resolvedScale)
	elseif effectId == IngameConstants.VFX.UnitDestroy then
		WorldVFXUtil.playUnitDestroy(position, resolvedScale)
	end
end

local function onWorldVfxEvent(payload: any)
	local callbackAt = if Diagnostics.Enabled then Workspace:GetServerTimeNow() else nil
	local started = if Diagnostics.Enabled then os.clock() else 0
	local items = 0
	if typeof(payload) ~= "table" then
		if Diagnostics.Enabled then
			Diagnostics.noteReceive("Combat", nil, 0, os.clock() - started, callbackAt, nil)
		end
		return
	end
	items = if payload.Action == "Batch" and typeof(payload.Events) == "table" then #payload.Events else 1
	if payload.Action == "ClearCombat" then
		VFXController.clearCombat()
	elseif payload.Action == "Batch" and typeof(payload.Events) == "table" then
		for _, event in payload.Events do
			if typeof(event) == "table" then handleCombatEvent(event) end
		end
		SummonVFXUtil.flush()
	elseif payload.Action == "Play" then
		local effectId = payload.EffectId
		local position = payload.Position
		local scale = payload.Scale
		if typeof(effectId) == "string" and typeof(position) == "Vector3" then
			VFXController.playAtPosition(
				effectId,
				position,
				if typeof(scale) == "number" then scale else 1
			)
		end
	end
	if Diagnostics.Enabled then
		local stamp = payload.Diagnostic
		Diagnostics.noteReceive("Combat", if typeof(stamp) == "table" then stamp else nil, items, os.clock() - started, callbackAt, nil)
	end
end

function VFXController.init()
	if not settingsBound then
		settingsBound = true
		local SettingsController = require(script.Parent:WaitForChild("SettingsController"))
		SettingsController.onEffectiveChanged(function(settings)
			VFXController.setReduced(settings.ReducedVFX)
		end)
	end
	if heartbeat ~= nil then return end
	ElementStatusVisualController.start()
	SummonVFXUtil.start()
	heartbeat = RunService.Heartbeat:Connect(update)
	local remotesFolder = ReplicatedStorage:WaitForChild("CombatRemotes", 30)
	if remotesFolder == nil then
		warn("[VFXController] CombatRemotes not found.")
		return
	end

	local worldVfxRemote = remotesFolder:WaitForChild("WorldVFX", 30)
	if worldVfxRemote == nil or not worldVfxRemote:IsA("RemoteEvent") then
		warn("[VFXController] WorldVFX RemoteEvent not found.")
		return
	end

	remoteConnection = worldVfxRemote.OnClientEvent:Connect(onWorldVfxEvent)
end

function VFXController.destroy()
	if heartbeat ~= nil then heartbeat:Disconnect(); heartbeat = nil end
	if remoteConnection ~= nil then remoteConnection:Disconnect(); remoteConnection = nil end
	VFXController.clearCombat()
end

return VFXController
