--!strict
--[[
	UnitPresentationService
	클라이언트 표시 모드에서 소환·상태·제거를 묶음으로 알립니다.
	전투 판정은 바꾸지 않고, 서버 진행을 클라이언트 준비 완료에 묶지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("IngameConstants")).UnitPresentation
local Rules = require(Shared:WaitForChild("Util"):WaitForChild("UnitPresentationRules"))
local Diagnostics = require(Shared:WaitForChild("Util"):WaitForChild("CombatDiagnostics"))

local Services = script.Parent
local UnitModelService = require(Services:WaitForChild("UnitModelService"))

local folder = ReplicatedStorage:FindFirstChild("CombatRemotes")
if folder == nil then
	folder = Instance.new("Folder")
	folder.Name = "CombatRemotes"
	folder.Parent = ReplicatedStorage
end
local existingRemote = folder:FindFirstChild(Config.RemoteName)
local remote: RemoteEvent = if existingRemote ~= nil and existingRemote:IsA("RemoteEvent")
	then existingRemote
	else Instance.new("RemoteEvent")
remote.Name = Config.RemoteName
remote.Parent = folder

type Live = {
	Id: number,
	UnitType: number,
	X: number,
	Y: number,
	Z: number,
	LookX: number,
	LookY: number,
	LookZ: number,
	Scale: number,
	SpawnedAt: number,
	Attributes: { [string]: any },
	Queued: boolean,
}

local UnitPresentationService = {}
local live: { [number]: Live } = {}
local watches: { [Model]: RBXScriptConnection } = {}
local spawnQueue: { Live } = {}
local despawnQueue: { number } = {}
local stateItems: { Rules.StateItem } = {}
local spawnFirst = 0
local stateFirst = 0
local despawnFirst = 0
local seenGeneration: number? = nil
local lastSnapshot: { [Player]: number } = {}
local resyncing = false

local function generation(): number
	local state = ReplicatedStorage:FindFirstChild("MatchState")
	local value = if state ~= nil then state:GetAttribute("MatchGeneration") else nil
	return if typeof(value) == "number" then value else 0
end

local function send(player: Player?, action: string, items: { any })
	local channel = if action == "Spawn" then "Spawn" elseif action == "Despawn" then "Despawn" else "State"
	local stamp = if Diagnostics.Enabled then Diagnostics.noteSend(channel, #items) else nil
	local message = {
		Action = action,
		Generation = generation(),
		SentAt = if stamp ~= nil then stamp.SentAt else Workspace:GetServerTimeNow(),
		Items = items,
	}
	if stamp ~= nil then
		message.Diagnostic = stamp
	end
	if player ~= nil then
		remote:FireClient(player, message)
	else
		remote:FireAllClients(message)
	end
end

local function captureAttributes(model: Model): { [string]: any }
	local attributes: { [string]: any } = {}
	for name in Rules.DisplayAttributes do
		local packed = Rules.pack(model:GetAttribute(name))
		if packed ~= nil and packed.Clear ~= true then
			attributes[name] = packed.Value
		end
	end
	return attributes
end

local function queueState(id: number, name: string, value: any)
	local packed = Rules.pack(value)
	if packed == nil then
		return
	end
	-- 스냅샷은 이 표를 다시 보냅니다. 소환 직후 값이 남으면 늦게 들어온 클라이언트가 예전 상태를 재생합니다.
	local record = live[id]
	if record ~= nil then
		if packed.Clear == true then
			record.Attributes[name] = nil
		else
			record.Attributes[name] = packed.Value
		end
	end
	local dropped: number
	stateItems, dropped = Rules.upsertState(stateItems, {
		Id = id,
		Name = name,
		Value = packed.Value,
		Clear = packed.Clear,
	}, Config.MaxQueuedStates)
	if stateFirst == 0 then
		stateFirst = os.clock()
	end
	if dropped > 0 then
		stateFirst = os.clock()
	end
end

local function flushOne(action: string, source: { any }, maxCount: number): { any }
	local batch = {}
	for _ = 1, maxCount do
		local item = table.remove(source, 1)
		if item == nil then
			break
		end
		table.insert(batch, item)
	end
	if #batch > 0 then
		send(nil, action, batch)
	end
	return source
end

local function enqueueSpawnRecord(record: Live)
	if record.Queued or #spawnQueue >= Config.MaxQueuedSpawns then
		return
	end
	record.Queued = true
	table.insert(spawnQueue, record)
	if spawnFirst == 0 then
		spawnFirst = os.clock()
	end
end

local function fillSpawnQueue()
	if #spawnQueue >= Config.MaxQueuedSpawns then
		return
	end
	for _, record in live do
		enqueueSpawnRecord(record)
		if #spawnQueue >= Config.MaxQueuedSpawns then
			return
		end
	end
end

local function flushSpawns()
	fillSpawnQueue()
	local now = os.clock()
	if not Rules.shouldFlush(#spawnQueue, spawnFirst, now, Config.SpawnBatchMax, Config.SpawnBatchDelay) then
		return
	end
	flushOne("Spawn", spawnQueue, Config.SpawnBatchMax)
	spawnFirst = if #spawnQueue > 0 then now else 0
	fillSpawnQueue()
end

local function flushStates()
	local now = os.clock()
	if not Rules.shouldFlush(#stateItems, stateFirst, now, Config.StateBatchMax, Config.StateBatchDelay) then
		return
	end
	flushOne("State", stateItems, Config.StateBatchMax)
	stateFirst = if #stateItems > 0 then now else 0
end

local function flushDespawns()
	local now = os.clock()
	if not Rules.shouldFlush(#despawnQueue, despawnFirst, now, Config.SpawnBatchMax, Config.SpawnBatchDelay) then
		return
	end
	flushOne("Despawn", despawnQueue, Config.SpawnBatchMax)
	despawnFirst = if #despawnQueue > 0 then now else 0
end

local function noteBuild(model: Model, replicated: boolean)
	local build = UnitModelService.consumeBuildRecord(model)
	Diagnostics.noteSpawn({
		Prepare = if build ~= nil then build.Prepare else nil,
		Parent = if build ~= nil then build.Parent else nil,
		Descendants = if build ~= nil then build.Descendants else nil,
		Kind = if build ~= nil then build.Kind else "Build",
		Replicated = replicated,
		Queue = #spawnQueue,
	})
end

function UnitPresentationService.track(model: Model, id: number, unitType: number, quiet: boolean?)
	if not UnitModelService.clientVisualsActive() then
		if quiet ~= true then
			noteBuild(model, true)
		end
		return
	end
	if UnitModelService.replicatesModel(model) then
		if quiet ~= true then
			noteBuild(model, true)
		end
		return
	end

	local previous = watches[model]
	if previous ~= nil then
		previous:Disconnect()
	end
	local pivot = model:GetPivot()
	local look = pivot.LookVector
	local record: Live = {
		Id = id,
		UnitType = unitType,
		X = pivot.Position.X,
		Y = pivot.Position.Y,
		Z = pivot.Position.Z,
		LookX = look.X,
		LookY = look.Y,
		LookZ = look.Z,
		Scale = model:GetScale(),
		SpawnedAt = Workspace:GetServerTimeNow(),
		Attributes = captureAttributes(model),
		Queued = false,
	}
	local kept: { Live } = {}
	for _, queued in spawnQueue do
		if queued.Id ~= id then
			table.insert(kept, queued)
		end
	end
	spawnQueue = kept
	if #spawnQueue == 0 then
		spawnFirst = 0
	end
	live[id] = record
	enqueueSpawnRecord(record)
	watches[model] = model.AttributeChanged:Connect(function(name)
		if Rules.DisplayAttributes[name] ~= true or live[id] == nil then
			return
		end
		queueState(id, name, model:GetAttribute(name))
	end)
	if quiet ~= true then
		noteBuild(model, false)
	end
end

function UnitPresentationService.untrack(id: number, model: Model?)
	if not UnitModelService.clientVisualsActive() then
		return
	end
	if model ~= nil and watches[model] ~= nil then
		watches[model]:Disconnect()
		watches[model] = nil
	end
	-- 복제되는 타워는 표시 이벤트를 보내지 않습니다. 제거 기억으로 이후 ID를 막지 않습니다.
	if live[id] == nil then
		return
	end
	live[id] = nil
	local kept: { Live } = {}
	for _, record in spawnQueue do
		if record.Id ~= id then
			table.insert(kept, record)
		end
	end
	spawnQueue = kept
	if #spawnQueue == 0 then
		spawnFirst = 0
	end
	stateItems = Rules.dropId(stateItems, id)
	if #stateItems == 0 then
		stateFirst = 0
	end
	table.insert(despawnQueue, id)
	if despawnFirst == 0 then
		despawnFirst = os.clock()
	end
end

function UnitPresentationService.reset()
	if not UnitModelService.clientVisualsActive() then
		return
	end
	for _, connection in watches do
		connection:Disconnect()
	end
	table.clear(watches)
	table.clear(live)
	table.clear(spawnQueue)
	table.clear(despawnQueue)
	table.clear(stateItems)
	spawnFirst, stateFirst, despawnFirst = 0, 0, 0
	send(nil, "Clear", {})
end

local function resync()
	if resyncing then
		return
	end
	resyncing = true
	for _, connection in watches do
		connection:Disconnect()
	end
	table.clear(watches)
	table.clear(live)
	table.clear(spawnQueue)
	table.clear(despawnQueue)
	table.clear(stateItems)
	spawnFirst, stateFirst, despawnFirst = 0, 0, 0
	send(nil, "Clear", {})
	local managers = ServerScriptService:FindFirstChild("Managers")
	local module = if managers ~= nil then managers:FindFirstChild("UnitManager") else nil
	if module ~= nil and module:IsA("ModuleScript") then
		local UnitManager = require(module)
		for _, unit in UnitManager.AliveUnits do
			local model = unit.Model
			if model ~= nil then
				UnitPresentationService.track(model, unit.Id, unit.UnitType, true)
			end
		end
	end
	resyncing = false
end

local function snapshotFor(player: Player)
	local now = os.clock()
	if now - (lastSnapshot[player] or 0) < 2 then
		return
	end
	lastSnapshot[player] = now
	local items: { Live } = {}
	for _, record in live do
		table.insert(items, record)
		if #items >= Config.SpawnBatchMax then
			send(player, "Spawn", items)
			items = {}
		end
	end
	if #items > 0 then
		send(player, "Spawn", items)
	end
	-- 정지 재전송을 기다리지 않고, 들어온 플레이어에게 현재 자세를 한 번 보냅니다.
	require(script.Parent:WaitForChild("UnitMotionService")).snapshotPlayer(player)
end

remote.OnServerEvent:Connect(function(player: Player, action: any)
	if action ~= "Snapshot" then
		return
	end
	snapshotFor(player)
end)

Players.PlayerRemoving:Connect(function(player)
	lastSnapshot[player] = nil
end)

if UnitModelService.clientVisualsActive() then
	UnitModelService.ensureUnitsFolder()
end

RunService.Heartbeat:Connect(function()
	if not UnitModelService.clientVisualsActive() then
		return
	end
	local current = generation()
	if seenGeneration == nil then
		seenGeneration = current
	elseif current ~= seenGeneration then
		seenGeneration = current
		resync()
	end
	flushDespawns()
	flushSpawns()
	flushStates()
end)

return UnitPresentationService
