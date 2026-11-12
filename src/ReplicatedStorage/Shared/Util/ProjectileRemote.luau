--!strict
--[[
	ProjectileRemote
	역할: 투사체 Visual 패킷 전송 레이어.
	      IngameConstants.Projectile.UseUnreliableRemote 만 바꾸면 RemoteEvent / UnreliableRemoteEvent 를 교체합니다.
]]

local Players = game:GetService("Players")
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
local readyBound = false
local readyPlayers: { [Player]: boolean } = {}
local queuedForPlayer: { [Player]: { { [string]: any } } } = {}
local batchAudience: { [Player]: boolean }? = nil
local QUEUE_LIMIT = 32

local function readyRemoteName(): string
	return `{IngameConstants.Projectile.RemoteName}Ready`
end

local function send(remote: Instance, player: Player, message: { [string]: any })
	if player.Parent == nil then
		return
	end
	if remote:IsA("RemoteEvent") or remote:IsA("UnreliableRemoteEvent") then
		remote:FireClient(player, message)
	end
end

local function remember(player: Player, payload: { [string]: any })
	local queue = queuedForPlayer[player]
	if queue == nil then
		queue = {}
		queuedForPlayer[player] = queue
	end
	if payload.Action == "Clear" then
		table.clear(queue)
	end
	table.insert(queue, payload)
	while #queue > QUEUE_LIMIT do
		table.remove(queue, 1)
	end
end

local function flushQueued(remote: Instance, player: Player)
	local queue = queuedForPlayer[player]
	if queue == nil or #queue == 0 then
		queuedForPlayer[player] = nil
		return
	end
	queuedForPlayer[player] = nil
	if remote:IsA("RemoteEvent") then
		send(remote, player, { Action = "Batch", Events = queue })
		return
	end
	for _, payload in queue do
		send(remote, player, payload)
	end
end

local function flushReliable(remote: RemoteEvent)
	if #pending == 0 then
		batchAudience = nil
		return
	end
	local events = pending
	local audience = batchAudience
	pending = {}
	batchAudience = nil
	local message = { Action = "Batch", Events = events }
	if Diagnostics.Enabled then
		local stamp = Diagnostics.noteSend("Projectile", #events)
		if stamp ~= nil then
			message.Diagnostic = stamp
		end
	end
	if audience == nil then
		return
	end
	for player in audience do
		if readyPlayers[player] then
			send(remote, player, message)
		end
	end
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

local function ensureReadyRemote(): RemoteEvent
	local folder = getFolder()
	local name = readyRemoteName()
	local existing = folder:FindFirstChild(name)
	if existing ~= nil and existing:IsA("RemoteEvent") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end
	local created = Instance.new("RemoteEvent")
	created.Name = name
	created.Parent = folder
	return created
end

local function bindReady()
	if not RunService:IsServer() or readyBound then
		return
	end
	readyBound = true
	ensureReadyRemote().OnServerEvent:Connect(function(player: Player)
		if player.Parent == nil then
			return
		end
		readyPlayers[player] = true
		if queuedForPlayer[player] ~= nil and batchAudience ~= nil then
			batchAudience[player] = nil
		end
		flushQueued(ProjectileRemote.getOrCreate(), player)
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		readyPlayers[player] = nil
		queuedForPlayer[player] = nil
		if batchAudience ~= nil then
			batchAudience[player] = nil
		end
	end)
end

function ProjectileRemote.getOrCreate(): Instance
	if RunService:IsServer() then
		bindReady()
	end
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
	local reliable = remote:IsA("RemoteEvent")
	local unreliable = remote:IsA("UnreliableRemoteEvent")
	if not reliable and not unreliable then
		return
	end

	-- 수신 연결이 서버에 알려지기 전에 FireAllClients 하면 Studio 가 이벤트를 버립니다.
	for _, player in Players:GetPlayers() do
		if not readyPlayers[player] then
			remember(player, payload)
		end
	end

	if reliable and payload.Action == "Clear" then
		table.clear(pending)
		batchAudience = nil
		if Diagnostics.Enabled then
			local stamp = Diagnostics.noteSend("Projectile", 1)
			if stamp ~= nil then
				payload.Diagnostic = stamp
			end
		end
		for _, player in Players:GetPlayers() do
			if readyPlayers[player] then
				send(remote, player, payload)
			end
		end
		return
	end

	if unreliable then
		if Diagnostics.Enabled then
			local stamp = Diagnostics.noteSend("Projectile", 1)
			if stamp ~= nil then
				payload.Diagnostic = stamp
			end
		end
		for _, player in Players:GetPlayers() do
			if readyPlayers[player] then
				send(remote, player, payload)
			end
		end
		return
	end

	local anyReady = false
	for _, player in Players:GetPlayers() do
		if readyPlayers[player] then
			anyReady = true
			if batchAudience == nil then
				batchAudience = {}
			end
			batchAudience[player] = true
		end
	end
	if not anyReady or not remote:IsA("RemoteEvent") then
		return
	end
	table.insert(pending, payload)
	if #pending >= IngameConstants.Projectile.ReliableBatchSize then
		flushReliable(remote)
	end
	if not flushPending then
		flushPending = true
		task.defer(function()
			flushPending = false
			if remote:IsA("RemoteEvent") then
				flushReliable(remote)
			end
		end)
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
	if remote:IsA("RemoteEvent") or remote:IsA("UnreliableRemoteEvent") then
		local connection = remote.OnClientEvent:Connect(receive)
		local readyRemote = folder:WaitForChild(readyRemoteName(), 30)
		if readyRemote ~= nil and readyRemote:IsA("RemoteEvent") then
			readyRemote:FireServer()
		end
		return connection
	end

	warn(`[ProjectileRemote] Unsupported remote class {remote.ClassName}.`)
	return nil
end

return ProjectileRemote
