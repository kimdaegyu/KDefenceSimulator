--!strict
--[[
	VFXController
	역할: 이펙트(VFX), 피격·스폰·투사체 연출 등 클라이언트 VFX를 담당합니다.

	투사체: 서버는 수학 판정만 하고, 클라이언트는 Spawn 패킷으로 시각 보간만 수행합니다.
	제거 이펙트: 서버 WorldVFX 패킷을 받아 타워 폭발 / 유닛 소멸 공용 연출을 재생합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local ColorConstants = require(Shared:WaitForChild("ColorConstants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local WorldVFXUtil = require(Util:WaitForChild("WorldVFXUtil"))

local VFXController = {}

type VisualProjectile = {
	Part: BasePart,
	Origin: Vector3,
	Goal: Vector3,
	Speed: number,
	Elapsed: number,
	Duration: number,
	OrientToGoal: boolean,
}

local visualProjectiles: { [string]: VisualProjectile } = {}
local folder: Folder? = nil
local heartbeatConnection: RBXScriptConnection? = nil
local PISTOL_MUZZLE_FORWARD_OFFSET = 2.4

local function getVfxFolder(): Folder
	if folder ~= nil and folder.Parent ~= nil then
		return folder
	end

	local existing = Workspace:FindFirstChild("ClientProjectiles")
	if existing ~= nil and existing:IsA("Folder") then
		folder = existing
		return folder
	end

	local created = Instance.new("Folder")
	created.Name = "ClientProjectiles"
	created.Parent = Workspace
	folder = created
	return created
end

local function destroyVisual(id: string)
	local visual = visualProjectiles[id]
	if visual == nil then
		return
	end

	visual.Part:Destroy()
	visualProjectiles[id] = nil
end

local function lookAtOrIdentity(origin: Vector3, goal: Vector3): CFrame
	if (goal - origin).Magnitude < 1e-4 then
		return CFrame.new(origin)
	end

	return CFrame.lookAt(origin, goal)
end

local function createProjectilePart(projectileId: string, origin: Vector3, goal: Vector3): BasePart
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Massless = true

	if projectileId == "Bullet" then
		part.Name = "Bullet"
		part.Shape = Enum.PartType.Block
		part.Size = Vector3.new(0.12, 0.12, 0.55)
		part.Color = ColorConstants.VFX.Projectile.Bullet
		part.Material = Enum.Material.Metal
		part.CFrame = lookAtOrIdentity(origin, goal)
	else
		part.Shape = Enum.PartType.Ball
		part.Size = Vector3.new(0.6, 0.6, 0.6)
		part.Color = ColorConstants.VFX.Projectile.Default
		part.Material = Enum.Material.Neon
		part.CFrame = CFrame.new(origin)
	end

	return part
end

local function resolveVisualOrigin(payload: { [string]: any }, fallback: Vector3, goal: Vector3): Vector3
	if payload.ProjectileID ~= "Bullet" or typeof(payload.OwnerId) ~= "number" then
		return fallback
	end

	local unitsFolder = Workspace:FindFirstChild("Units")
	if unitsFolder == nil then
		return fallback
	end

	local ownerModel = unitsFolder:FindFirstChild(tostring(payload.OwnerId))
	if ownerModel == nil or not ownerModel:IsA("Model") then
		return fallback
	end

	-- 서버에는 클라이언트 AnimationTrack의 손 위치가 반영되지 않습니다.
	-- 이 클라이언트에서 렌더링된 오른손을 기준으로 총구 위치를 계산합니다.
	local rightHand = ownerModel:FindFirstChild("RightHand")
	if rightHand == nil or not rightHand:IsA("BasePart") then
		return fallback
	end

	local direction = goal - rightHand.Position
	if direction.Magnitude <= 1e-4 then
		return fallback
	end

	return rightHand.Position + direction.Unit * PISTOL_MUZZLE_FORWARD_OFFSET
end

local function spawnVisual(payload: { [string]: any })
	local id = payload.Id
	local origin = payload.Origin
	local goal = payload.Goal
	local speed = payload.Speed
	if typeof(id) ~= "string" or typeof(origin) ~= "Vector3" or typeof(goal) ~= "Vector3" then
		return
	end
	if typeof(speed) ~= "number" or speed <= 0 then
		speed = 60
	end
	origin = resolveVisualOrigin(payload, origin, goal)

	destroyVisual(id)

	local distance = (goal - origin).Magnitude
	local duration = if distance > 0 then distance / speed else 0.05
	local projectileId = payload.ProjectileID
	if typeof(projectileId) ~= "string" then
		projectileId = "Arrow"
	end

	local part = createProjectilePart(projectileId, origin, goal)
	part.Name = id
	part.Parent = getVfxFolder()

	visualProjectiles[id] = {
		Part = part,
		Origin = origin,
		Goal = goal,
		Speed = speed,
		Elapsed = 0,
		Duration = math.max(duration, 0.05),
		OrientToGoal = projectileId == "Bullet",
	}
end

local function onHeartbeat(deltaTime: number)
	for id, visual in visualProjectiles do
		visual.Elapsed += deltaTime
		local alpha = math.clamp(visual.Elapsed / visual.Duration, 0, 1)
		local position = visual.Origin:Lerp(visual.Goal, alpha)
		if visual.OrientToGoal then
			visual.Part.CFrame = lookAtOrIdentity(position, visual.Goal)
		else
			visual.Part.CFrame = CFrame.new(position)
		end

		if alpha >= 1 then
			destroyVisual(id)
		end
	end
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

	local projectileRemote = remotesFolder:WaitForChild("ProjectileVisual", 30)
	if projectileRemote == nil or not projectileRemote:IsA("RemoteEvent") then
		warn("[VFXController] ProjectileVisual RemoteEvent not found.")
		return
	end

	projectileRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then
			return
		end

		if payload.Action == "Spawn" then
			spawnVisual(payload)
		elseif payload.Action == "Despawn" and typeof(payload.Id) == "string" then
			destroyVisual(payload.Id)
		end
	end)

	local worldVfxRemote = remotesFolder:WaitForChild("WorldVFX", 30)
	if worldVfxRemote == nil or not worldVfxRemote:IsA("RemoteEvent") then
		warn("[VFXController] WorldVFX RemoteEvent not found.")
	else
		worldVfxRemote.OnClientEvent:Connect(onWorldVfxEvent)
	end

	if heartbeatConnection == nil then
		heartbeatConnection = RunService.Heartbeat:Connect(onHeartbeat)
	end
end

return VFXController
