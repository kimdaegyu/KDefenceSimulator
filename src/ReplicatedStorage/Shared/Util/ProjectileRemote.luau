--!strict
--[[
	ProjectileRemote
	역할: 투사체 Visual 패킷 전송 레이어.
	      IngameConstants.Projectile.UseUnreliableRemote 만 바꾸면 RemoteEvent / UnreliableRemoteEvent 를 교체합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))

export type VisualSpawnPayload = {
	ElementType: string?,
	ProjectileId: string,
	InstanceId: string,
	AttackerNetId: number,
	AttackerUnitType: number?,
	TargetNetId: number?,
	StartPosition: Vector3,
	LaunchServerTime: number,
	FlightTime: number,
	FallbackTargetPosition: Vector3,
	Scale: number?,
}

export type VisualDespawnPayload = {
	InstanceId: string,
}

local ProjectileRemote = {}

local cachedRemote: Instance? = nil

local function getFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild("CombatRemotes")
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = "CombatRemotes"
	folder.Parent = ReplicatedStorage
	return folder
end

local function createRemote(): Instance
	local name = IngameConstants.Projectile.RemoteName
	if IngameConstants.Projectile.UseUnreliableRemote then
		local remote = Instance.new("UnreliableRemoteEvent")
		remote.Name = name
		return remote
	end

	local remote = Instance.new("RemoteEvent")
	remote.Name = name
	return remote
end

function ProjectileRemote.getOrCreate(): Instance
	local cached = cachedRemote
	if cached ~= nil and cached.Parent ~= nil then
		return cached
	end

	local folder = getFolder()
	local name = IngameConstants.Projectile.RemoteName
	local existing = folder:FindFirstChild(name)
	if existing ~= nil then
		cachedRemote = existing
		return existing
	end

	local created = createRemote()
	created.Parent = folder
	cachedRemote = created
	return created
end

function ProjectileRemote.fireAllClients(payload: { [string]: any })
	if not RunService:IsServer() then
		return
	end

	local remote = ProjectileRemote.getOrCreate()
	if remote:IsA("RemoteEvent") then
		remote:FireAllClients(payload)
	elseif remote:IsA("UnreliableRemoteEvent") then
		remote:FireAllClients(payload)
	end
end

function ProjectileRemote.connectClient(callback: (payload: any) -> ()): RBXScriptConnection?
	if RunService:IsServer() then
		return nil
	end

	local folder = ReplicatedStorage:WaitForChild("CombatRemotes", 30)
	if folder == nil then
		warn("[ProjectileRemote] CombatRemotes not found.")
		return nil
	end

	local remote = folder:WaitForChild(IngameConstants.Projectile.RemoteName, 30)
	if remote == nil then
		warn(`[ProjectileRemote] {IngameConstants.Projectile.RemoteName} not found.`)
		return nil
	end

	if remote:IsA("RemoteEvent") then
		return remote.OnClientEvent:Connect(callback)
	end
	if remote:IsA("UnreliableRemoteEvent") then
		return remote.OnClientEvent:Connect(callback)
	end

	warn(`[ProjectileRemote] Unsupported remote class {remote.ClassName}.`)
	return nil
end

return ProjectileRemote
