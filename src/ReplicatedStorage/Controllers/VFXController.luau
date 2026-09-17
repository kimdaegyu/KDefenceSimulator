--!strict
--[[
	VFXController
	역할: 월드 이펙트(타워 폭발 / 유닛 소멸) 클라이언트 연출을 담당합니다.
	      투사체 Visual 은 ProjectileVisualController 가 담당합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local WorldVFXUtil = require(Util:WaitForChild("WorldVFXUtil"))

local VFXController = {}

function VFXController.playAtPosition(effectId: string, position: Vector3, scale: number?)
	local resolvedScale = if typeof(scale) == "number" then scale else 1

	if effectId == IngameConstants.VFX.TowerDestroy then
		WorldVFXUtil.playTowerDestroy(position, resolvedScale)
	elseif effectId == IngameConstants.VFX.UnitDestroy then
		WorldVFXUtil.playUnitDestroy(position, resolvedScale)
	end
end

local function onWorldVfxEvent(payload: any)
	if typeof(payload) ~= "table" then
		return
	end
	if payload.Action ~= "Play" then
		return
	end

	local effectId = payload.EffectId
	local position = payload.Position
	local scale = payload.Scale
	if typeof(effectId) ~= "string" or typeof(position) ~= "Vector3" then
		return
	end

	VFXController.playAtPosition(
		effectId,
		position,
		if typeof(scale) == "number" then scale else 1
	)
end

function VFXController.init()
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

	worldVfxRemote.OnClientEvent:Connect(onWorldVfxEvent)
end

return VFXController
