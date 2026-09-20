--!strict
-- Existing Aura entry point: head particles replace orbiting parts/lights.
-- AuraTypes replicates actual server buffs. Player preview remains available in Lobby.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))
local AuraData = require(Shared:WaitForChild("Data"):WaitForChild("AuraData"))
local AuraPowerData = require(Shared:WaitForChild("Data"):WaitForChild("AuraPowerData"))
local VFXData = require(Shared:WaitForChild("Data"):WaitForChild("VFXData"))
local CombatVFXUtil = require(Shared:WaitForChild("Util"):WaitForChild("CombatVFXUtil"))

type Visual = { Attachment: Attachment, Emitters: { [string]: ParticleEmitter }, Active: { [string]: boolean }, InstanceId: any }
local AuraEffectController = {}
local visuals: { [Model]: Visual } = {}
local connection: RBXScriptConnection? = nil
local elapsed = 0

local function remove(model: Model)
	local visual = visuals[model]
	if visual == nil then return end
	for _, emitter in visual.Emitters do CombatVFXUtil.releaseEmitter(emitter, true) end
	-- Retiring emitters are owned by the shared pool scheduler until their expiry.
	for _, child in visual.Attachment:GetChildren() do
		if child:IsA("ParticleEmitter") then child.Parent = nil end
	end
	visual.Attachment:Destroy()
	visuals[model] = nil
end

local function getAttachment(model: Model): Attachment?
	local head = model:FindFirstChild("Head")
	local root = if head ~= nil and head:IsA("BasePart") then head else model.PrimaryPart
	if root == nil then
		local candidate = model:FindFirstChild("HumanoidRootPart")
		if candidate ~= nil and candidate:IsA("BasePart") then root = candidate end
	end
	if root == nil then return nil end
	local origin = Instance.new("Attachment")
	origin.Name = "CombatAuraOrigin"
	local offset = VFXData.Aura.None.OffsetY
	local worldPosition = root.Position + Vector3.new(0, offset, 0)
	if root ~= head then
		local cf, size = model:GetBoundingBox()
		worldPosition = Vector3.new(root.Position.X, cf.Position.Y + size.Y / 2 + offset, root.Position.Z)
	end
	origin.Parent = root
	origin.WorldCFrame = CFrame.new(worldPosition)
	return origin
end

local function sync(model: Model, types: { string })
	local visual = visuals[model]
	if visual ~= nil and visual.InstanceId ~= model:GetAttribute("InstanceId") then
		remove(model)
		visual = nil
	end
	if visual == nil and #types > 0 then
		local origin = getAttachment(model)
		if origin == nil then return end
		visual = { Attachment = origin, Emitters = {}, Active = {}, InstanceId = model:GetAttribute("InstanceId") }
		visuals[model] = visual
	end
	if visual == nil then return end
	local desired: { [string]: boolean } = {}
	for index, value in types do
		if index > 4 then break end
		local auraType = Enums.parseAuraType(value)
		if auraType == nil then continue end
		desired[auraType] = true
		if visual.Emitters[auraType] == nil then
			local binding = VFXData.AuraBinding[auraType]
			local row = VFXData.Aura[binding.ElementType]
			local aura = AuraData.getAura(auraType)
			assert(aura ~= nil, "Missing AuraData")
			visual.Emitters[auraType] = CombatVFXUtil.acquireEmitter(visual.Attachment, row.ParticlePresetId, row.Rate, aura.Color)
		elseif not visual.Active[auraType] then
			local row = VFXData.Aura[VFXData.AuraBinding[auraType].ElementType]
			CombatVFXUtil.startEmitter(visual.Emitters[auraType], row.Rate)
		end
		visual.Active[auraType] = true
	end
	for auraType, emitter in visual.Emitters do
		if not desired[auraType] and visual.Active[auraType] then
			-- Keep one emitter per type (at most four), including while old particles fade.
			CombatVFXUtil.stopEmitter(emitter)
			visual.Active[auraType] = nil
		end
	end
end

local function update()
	local seen: { [Model]: boolean } = {}
	local matchState = ReplicatedStorage:FindFirstChild("MatchState")
	local ended = matchState ~= nil and matchState:GetAttribute("MatchPhase") == Enums.MatchPhase.Ended
	if ended then AuraEffectController.clear(); return end
	local units = workspace:FindFirstChild("Units")
	if units ~= nil then
		for _, child in units:GetChildren() do
			if child:IsA("Model") and child:GetAttribute("UnitState") ~= Enums.UnitState.Dead then
				seen[child] = true
				local value = child:GetAttribute("AuraTypes")
				sync(child, if typeof(value) == "string" and value ~= "" then string.split(value, "|") else {})
			end
		end
	end
	for _, player in Players:GetPlayers() do
		local model = player.Character
		if model == nil then continue end
		seen[model] = true
		local auraType = player:GetAttribute("AuraType")
		local power = player:GetAttribute("AuraPower")
		local stats = if typeof(power) == "number" then AuraPowerData.getAuraPower(power) else nil
		sync(model, if typeof(auraType) == "string" and stats ~= nil and stats.Radius > 0 then { auraType } else {})
	end
	for model, visual in visuals do
		if not seen[model] or not visual.Attachment:IsDescendantOf(model) then
			remove(model)
		elseif next(visual.Emitters) == nil and #visual.Attachment:GetChildren() == 0 then
			remove(model)
		end
	end
end

function AuraEffectController.clear()
	for model in visuals do remove(model) end
end

function AuraEffectController.init()
	if connection ~= nil then return end
	connection = RunService.Heartbeat:Connect(function(dt)
		elapsed += dt
		if elapsed >= 0.1 then elapsed = 0; update() end
	end)
end

function AuraEffectController.destroy()
	if connection ~= nil then connection:Disconnect(); connection = nil end
	AuraEffectController.clear()
end

return AuraEffectController
