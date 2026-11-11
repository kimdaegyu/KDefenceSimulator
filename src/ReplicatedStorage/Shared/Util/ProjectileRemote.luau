--!strict
--[[
	ProjectileRemote
	역할: 투사체 Visual 패킷 전송 레이어.
	      IngameConstants.Projectile.UseUnreliableRemote 만 바꾸면 RemoteEvent / UnreliableRemoteEvent 를 교체합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local Diagnostics = require(Shared:WaitForChild("Util"):WaitForChild("CombatDiagnostics"))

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
local pending: { { [string]: any } } = {}
local flushPending = false

local function flushReliable(remote: RemoteEvent)
	if #pending == 0 then return end
	local events = pending
	pending = {}
	local message = { Action = "Batch", Events = events }
	if Diagnostics.Enabled then
		local stamp = Diagnostics.noteSend("Projectile", #events)
		if stamp ~= nil then
			message.Diagnostic = stamp
		end
	end
	remote:FireAllClients(message)
end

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
		if payload.Action == "Clear" then
			-- 이전 스테이지의 발사 알림도 폐기합니다.
			table.clear(pending)
			if Diagnostics.Enabled then
				local stamp = Diagnostics.noteSend("Projectile", 1)
				if stamp ~= nil then
					payload.Diagnostic = stamp
				end
			end
			remote:FireAllClients(payload)
			return
		end
		table.insert(pending, payload)
		if #pending >= IngameConstants.Projectile.ReliableBatchSize then flushReliable(remote) end
		if not flushPending then
			flushPending = true
			task.defer(function()
				flushPending = false
				flushReliable(remote)
			end)
		end
	elseif remote:IsA("UnreliableRemoteEvent") then
		-- 유실 채널의 크기 제한에 맞지 않는 테이블 배치는 사용하지 않습니다.
		if Diagnostics.Enabled then
			local stamp = Diagnostics.noteSend("Projectile", 1)
			if stamp ~= nil then
				payload.Diagnostic = stamp
			end
		end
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

	local function receive(payload: any)
		local callbackAt = if Diagnostics.Enabled then Workspace:GetServerTimeNow() else nil
		local started = if Diagnostics.Enabled then os.clock() else 0
		local items = 1
		if typeof(payload) == "table" and payload.Action == "Batch" and typeof(payload.Events) == "table" then
			items = #payload.Events
			for _, event in payload.Events do callback(event) end
		else
			callback(payload)
		end
		-- 발사 시각은 비행 보간용이라 패킷 나이로 쓰지 않습니다.
		if Diagnostics.Enabled then
			local stamp = if typeof(payload) == "table" then payload.Diagnostic else nil
			Diagnostics.noteReceive("Projectile", if typeof(stamp) == "table" then stamp else nil, items, os.clock() - started, callbackAt, nil)
		end
	end
	if remote:IsA("RemoteEvent") then
		return remote.OnClientEvent:Connect(receive)
	end
	if remote:IsA("UnreliableRemoteEvent") then
		return remote.OnClientEvent:Connect(receive)
	end

	warn(`[ProjectileRemote] Unsupported remote class {remote.ClassName}.`)
	return nil
end

return ProjectileRemote
