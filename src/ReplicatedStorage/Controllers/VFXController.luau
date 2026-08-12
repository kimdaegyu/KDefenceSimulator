--!strict
--[[
	VFXController
	역할: 이펙트(VFX), 피격·스폰·투사체 연출 등 클라이언트 VFX를 담당합니다.

	투사체: 서버는 수학 판정만 하고, 클라이언트는 Spawn 패킷으로 시각 보간만 수행합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local VFXController = {}

type VisualProjectile = {
	Part: BasePart,
	Origin: Vector3,
	Goal: Vector3,
	Speed: number,
	Elapsed: number,
	Duration: number,
}

local visualProjectiles: { [string]: VisualProjectile } = {}
local folder: Folder? = nil
local heartbeatConnection: RBXScriptConnection? = nil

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

	destroyVisual(id)

	local distance = (goal - origin).Magnitude
	local duration = if distance > 0 then distance / speed else 0.05

	local part = Instance.new("Part")
	part.Name = id
	part.Shape = Enum.PartType.Ball
	part.Size = Vector3.new(0.6, 0.6, 0.6)
	part.Color = Color3.fromRGB(255, 220, 80)
	part.Material = Enum.Material.Neon
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.CFrame = CFrame.new(origin)
	part.Parent = getVfxFolder()

	-- ProjectileID 는 프리팹 연동 시 사용. 현재는 단순 구체 연출.
	local _projectileId = payload.ProjectileID

	visualProjectiles[id] = {
		Part = part,
		Origin = origin,
		Goal = goal,
		Speed = speed,
		Elapsed = 0,
		Duration = math.max(duration, 0.05),
	}
end

local function onHeartbeat(deltaTime: number)
	for id, visual in visualProjectiles do
		visual.Elapsed += deltaTime
		local alpha = math.clamp(visual.Elapsed / visual.Duration, 0, 1)
		visual.Part.CFrame = CFrame.new(visual.Origin:Lerp(visual.Goal, alpha))

		if alpha >= 1 then
			destroyVisual(id)
		end
	end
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

	if heartbeatConnection == nil then
		heartbeatConnection = RunService.Heartbeat:Connect(onHeartbeat)
	end
end

function VFXController.playAtPosition(_effectId: string, _position: Vector3)
	-- TODO: 지정 위치에 VFX 재생
end

return VFXController
