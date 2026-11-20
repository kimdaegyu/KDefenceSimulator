--!strict
-- 위치는 유실 가능한 작은 배치, 제거/순간이동/세대 전환은 신뢰 채널로 전달합니다.
-- 이 서비스에는 클라이언트가 서버 전투 좌표를 변경하는 수신 핸들러가 없습니다.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared:WaitForChild("IngameConstants")).UnitMotion
local Codec = require(Shared:WaitForChild("Util"):WaitForChild("UnitMotionCodec"))
local Diagnostics = require(Shared:WaitForChild("Util"):WaitForChild("CombatDiagnostics"))

local folder = ReplicatedStorage:FindFirstChild("CombatRemotes")
if folder == nil then
	folder = Instance.new("Folder")
	folder.Name = "CombatRemotes"
	folder.Parent = ReplicatedStorage
end
local function remote(name: string, class: string): any
	local value = folder:FindFirstChild(name)
	if value == nil then
		value = Instance.new(class)
		value.Name = name
		value.Parent = folder
	end
	assert(value:IsA(class))
	return value
end
local motion = remote(Config.RemoteName, "UnreliableRemoteEvent") :: UnreliableRemoteEvent
local control = remote(Config.ControlRemoteName, "RemoteEvent") :: RemoteEvent
local facingDot = math.cos(math.rad(Config.FacingSendDegrees))
local positionEpsilonSq = Config.PositionSendEpsilon * Config.PositionSendEpsilon

local function withinSendTolerance(previous: CFrame, nextPose: CFrame): boolean
	local delta = nextPose.Position - previous.Position
	if delta.X * delta.X + delta.Y * delta.Y + delta.Z * delta.Z > positionEpsilonSq then
		return false
	end
	return previous.LookVector:Dot(nextPose.LookVector) >= facingDot
		and previous.UpVector:Dot(nextPose.UpVector) >= facingDot
end
local function sendMotion(packet: buffer, entries: number)
	if Diagnostics.Enabled then
		motion:FireAllClients(packet, Diagnostics.packetSent(buffer.len(packet), entries))
	else
		motion:FireAllClients(packet)
	end
end
local UnitMotionService = {}
type Record = {
	Model: Model, Revision: number, Scale: number, Owned: boolean,
	ReadPose: () -> CFrame, IsReady: () -> boolean,
	LastPose: CFrame?, LastScale: number?, LastSent: number, StableSamples: number,
}
local records: { [number]: Record } = {}
local epoch = 0
local accumulator = 0
local removals: { number } = {}
local removalPending = false

function UnitMotionService.reset(clearRecords: boolean?)
	if clearRecords then table.clear(records) end
	epoch += 1
	accumulator = 0
	table.clear(removals)
	for _, record in records do
		record.Model:SetAttribute("MotionEpoch", epoch)
		record.LastPose = nil
		record.StableSamples = 0
	end
	control:FireAllClients("Reset", epoch)
end

function UnitMotionService.register(id: number, model: Model, readPose: () -> CFrame, isReady: () -> boolean)
	records[id] = { Model = model, Revision = 0, Scale = model:GetScale(), Owned = false,
		ReadPose = readPose, IsReady = isReady, LastSent = 0, StableSamples = 0 }
	model:SetAttribute("MotionEpoch", epoch)
	model:SetAttribute("MotionId", id)
end

function UnitMotionService.setScale(id: number, scale: number)
	local record = records[id]
	if record ~= nil then record.Scale = scale end
end

function UnitMotionService.remove(id: number)
	local record = records[id]
	if record == nil then return end
	records[id] = nil
	record.Model:SetAttribute("MotionId", nil)
	table.insert(removals, id)
	if removalPending then return end
	removalPending = true
	task.defer(function()
		removalPending = false
		if #removals > 0 then
			local stamp = if Diagnostics.Enabled then Diagnostics.noteSend("Remove", #removals) else nil
			if stamp ~= nil then
				control:FireAllClients("Remove", epoch, removals, stamp)
			else
				control:FireAllClients("Remove", epoch, removals)
			end
		end
		removals = {}
	end)
end

function UnitMotionService.snapshotPlayer(player: Player)
	local now = Workspace:GetServerTimeNow()
	local batch: { Codec.Entry } = {}
	local function flush()
		if #batch == 0 then
			return
		end
		control:FireClient(player, "Snapshot", epoch, Codec.encode(epoch, now, batch))
		table.clear(batch)
	end
	for id, record in records do
		if record.Model.Parent == nil or not record.IsReady() then
			continue
		end
		table.insert(batch, { Id = id, Revision = record.Revision, Pose = record.ReadPose(), Scale = record.Scale })
		if #batch >= Config.MaxUnitsPerPacket then
			flush()
		end
	end
	flush()
end

-- 비신뢰 채널이 아직 없을 때 클라이언트가 현재 자세를 다시 받습니다.
local snapshotCooldown = 0.4
local snapshotAt: { [Player]: number } = setmetatable({}, { __mode = "k" })

control.OnServerEvent:Connect(function(player: Player, action: any)
	if action ~= "Snapshot" then
		return
	end
	local now = os.clock()
	if now - (snapshotAt[player] or 0) < snapshotCooldown then
		return
	end
	snapshotAt[player] = now
	UnitMotionService.snapshotPlayer(player)
end)

function UnitMotionService.teleport(id: number)
	local record = records[id]
	if record == nil then return end
	record.Revision += 1
	record.LastPose = nil
	control:FireAllClients("Teleport", epoch, id, record.Revision, Workspace:GetServerTimeNow(), record.ReadPose(), record.Scale)
end

RunService.Heartbeat:Connect(function(dt: number)
	accumulator += dt
	local interval = 1 / Config.SendRate
	if accumulator < interval then return end
	debug.profilebegin("Combat.MotionSnapshots")
	-- 긴 서버 프레임 뒤 과거 틱을 한꺼번에 전송하지 않습니다.
	accumulator %= interval
	local now = Workspace:GetServerTimeNow()
	local batch: { Codec.Entry } = {}
	local ready, moving, stationary, suppressed = 0, 0, 0, 0
	for id, record in records do
		if record.Model.Parent == nil or not record.IsReady() then continue end
		ready += 1
		if not record.Owned then
			local root = record.Model:FindFirstChild("HumanoidRootPart") or record.Model.PrimaryPart
			if root ~= nil and root:IsA("BasePart") then root.Anchored = true end
			record.Owned = true
		end
		local pose = record.ReadPose()
		local previous = record.LastPose
		local exact = previous == pose and record.LastScale == record.Scale
		local micro = (not exact)
			and previous ~= nil
			and record.LastScale ~= nil
			and math.abs(record.LastScale - record.Scale) <= 0.001
			and withinSendTolerance(previous, pose)
		-- 기준은 마지막 송신 자세입니다. 생략 중에는 기준을 옮기지 않아 오차가 허용치에 머뭅니다.
		if exact or micro then
			stationary += 1
			record.StableSamples += 1
			if record.StableSamples > Config.StationaryConfirmSends and now - record.LastSent < Config.StationaryRefreshSeconds then
				if micro then
					suppressed += 1
				end
				continue
			end
		else
			moving += 1
			record.StableSamples = 0
		end
		record.LastPose, record.LastScale, record.LastSent = pose, record.Scale, now
		table.insert(batch, { Id = id, Revision = record.Revision, Pose = pose, Scale = record.Scale })
		if #batch >= Config.MaxUnitsPerPacket then
			Diagnostics.motion(now)
			sendMotion(Codec.encode(epoch, now, batch), #batch)
			table.clear(batch)
		end
	end
	if #batch > 0 then
		Diagnostics.motion(now)
		sendMotion(Codec.encode(epoch, now, batch), #batch)
	end
	if Diagnostics.Enabled then
		Diagnostics.noteMotionTick(ready, moving, stationary, suppressed)
	end
	debug.profileend()
end)

return UnitMotionService
