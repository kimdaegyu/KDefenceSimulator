--!strict
-- 서버 모델의 메타데이터/애니메이션은 그대로 사용하고, 착지 후 표시는 클라이언트가 소유합니다.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Config = require(Shared:WaitForChild("IngameConstants")).UnitMotion
local Enums = require(Shared:WaitForChild("Enums"))
local Codec = require(Util:WaitForChild("UnitMotionCodec"))
local MapLayoutUtil = require(Util:WaitForChild("MapLayoutUtil"))
local MotionBuffer = require(Util:WaitForChild("UnitMotionBuffer"))
local RaidSpawnFacing = require(Util:WaitForChild("RaidSpawnFacing"))
local Diagnostics = require(Util:WaitForChild("CombatDiagnostics"))
local UnitMotionController = {}
local initialized = false
local epoch = -1
local histories: { [number]: MotionBuffer.History } = {}
local removed: { [number]: boolean } = {}
local displayed: { [number]: CFrame } = {}
local models: { [Model]: boolean } = {}
local modelIds: { [Model]: number } = {}
local corrections: { [number]: Vector3 } = {}
local rotationCorrections: { [number]: CFrame } = {}
local appliedScale: { [Model]: number } = {}
local departClosed: { [number]: boolean } = {}
local departTower: { [number]: Vector3 } = {}
local departUntil: { [number]: number } = {}
local raidCached: boolean? = nil
local DEPART_ALIGN = math.cos(math.rad(18))
local DEPART_HOLD = 0.45

local function acceptEpoch(value: number): boolean
	if value < epoch then return false end
	if value > epoch then
		epoch = value
		table.clear(histories)
		table.clear(removed)
		table.clear(displayed)
		table.clear(corrections)
		table.clear(rotationCorrections)
		table.clear(departClosed)
		table.clear(departTower)
		table.clear(departUntil)
		raidCached = nil
	end
	return true
end

local function receive(id: number, revision: number, time: number, pose: CFrame, scale: number)
	if removed[id] then return end
	local previous = histories[id]
	local latest = if previous ~= nil then previous.Samples[#previous.Samples] else nil
	if previous ~= nil and (revision < previous.Revision or (revision == previous.Revision and latest ~= nil and time <= latest.Time)) then return end
	local now = Workspace:GetServerTimeNow() - Config.InterpolationDelay
	local before = if previous ~= nil then MotionBuffer.sample(previous, now, Config.MaxExtrapolation) else nil
	local history, reset = MotionBuffer.push(previous, revision, time, pose, scale)
	histories[id] = history
	if reset then
		displayed[id] = nil
		corrections[id] = nil
		rotationCorrections[id] = nil
	elseif before ~= nil and displayed[id] ~= nil then
		local after = MotionBuffer.sample(history, now, Config.MaxExtrapolation)
		if after ~= nil then
			corrections[id] = (corrections[id] or Vector3.zero) + before.Position - after.Position
			if Diagnostics.Enabled then Diagnostics.correction(corrections[id].Magnitude, id) end
			rotationCorrections[id] = after.Rotation:Inverse() * before.Rotation * (rotationCorrections[id] or CFrame.identity)
		end
	end
end

local function samePose(a: CFrame, b: CFrame): boolean
	return (a.Position - b.Position).Magnitude < 0.0001
		and a.LookVector:Dot(b.LookVector) > 0.999999
		and a.UpVector:Dot(b.UpVector) > 0.999999
end

local function visualRoot(model: Model): BasePart?
	local root = model:FindFirstChild("HumanoidRootPart")
	if root ~= nil and root:IsA("BasePart") then
		return root
	end
	return model.PrimaryPart
end

type LooseBind = { Carrier: BasePart, Offset: CFrame }
type PoseCache = {
	loose: { [BasePart]: LooseBind },
	connected: { [BasePart]: boolean },
	rest: { [BasePart]: CFrame },
	scale: number,
	lift: number,
}
local poseCache: { [Model]: PoseCache } = {}

local function bottomOf(frame: CFrame, size: Vector3): number
	return frame.Position.Y
		- (math.abs(frame.RightVector.Y) * size.X + math.abs(frame.UpVector.Y) * size.Y + math.abs(frame.LookVector.Y) * size.Z) * 0.5
end

local function destroyVisualWelds(model: Model)
	local welds: { Instance } = {}
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("WeldConstraint") and descendant.Name == "ClientVisualWeld" then
			table.insert(welds, descendant)
		end
	end
	for _, weld in welds do
		weld:Destroy()
	end
end

-- 같은 두 파트를 잇는 모터가 둘이면 서로 다른 높이로 당깁니다. 보정용으로 만든 쪽을 지웁니다.
local function dropDuplicateMotors(model: Model)
	local seen: { [BasePart]: { [BasePart]: Motor6D } } = {}
	local extra: { Motor6D } = {}
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Motor6D") and descendant.Part0 ~= nil and descendant.Part1 ~= nil then
			local part0 = descendant.Part0 :: BasePart
			local part1 = descendant.Part1 :: BasePart
			local row = seen[part0]
			if row == nil then
				row = {}
				seen[part0] = row
			end
			local first = row[part1]
			if first == nil then
				row[part1] = descendant
			elseif first:GetAttribute("FallbackJoint") == true or first.Name == "RootJoint" then
				table.insert(extra, first)
				row[part1] = descendant
			else
				table.insert(extra, descendant)
			end
		end
	end
	for _, motor in extra do
		motor:Destroy()
	end
end

local function jointLinks(model: Model): { [BasePart]: { BasePart } }
	local links: { [BasePart]: { BasePart } } = {}
	local function connect(a: BasePart, b: BasePart)
		local list = links[a]
		if list == nil then
			list = {}
			links[a] = list
		end
		table.insert(list, b)
	end
	for _, descendant in model:GetDescendants() do
		local holds = descendant:IsA("JointInstance") or descendant:IsA("WeldConstraint")
		if holds and descendant.Name ~= "ClientVisualWeld" and (descendant :: any).Enabled ~= false then
			local part0 = (descendant :: any).Part0
			local part1 = (descendant :: any).Part1
			if typeof(part0) == "Instance" and part0:IsA("BasePart") and typeof(part1) == "Instance" and part1:IsA("BasePart") then
				connect(part0, part1)
				connect(part1, part0)
			end
		end
	end
	return links
end

local function connectedToRoot(root: BasePart, links: { [BasePart]: { BasePart } }): { [BasePart]: boolean }
	local seen: { [BasePart]: boolean } = { [root] = true }
	local stack: { BasePart } = { root }
	while #stack > 0 do
		local part = table.remove(stack)
		if part ~= nil then
			for _, other in links[part] or {} do
				if seen[other] ~= true then
					seen[other] = true
					table.insert(stack, other)
				end
			end
		end
	end
	return seen
end

-- 관절 기본 자세(Transform 없음)에서 뿌리 기준 각 파트의 위치입니다.
-- 재생 중인 클립이나 풀에서 남은 자세와 무관하게 항상 같은 값이 나옵니다.
local function restFrames(model: Model, root: BasePart): { [BasePart]: CFrame }
	local rest: { [BasePart]: CFrame } = { [root] = CFrame.identity }
	local joints: { Instance } = {}
	for _, descendant in model:GetDescendants() do
		if (descendant:IsA("JointInstance") or descendant:IsA("WeldConstraint")) and descendant.Name ~= "ClientVisualWeld" then
			table.insert(joints, descendant)
		end
	end
	local progressed = true
	while progressed do
		progressed = false
		for _, joint in joints do
			local part0 = (joint :: any).Part0
			local part1 = (joint :: any).Part1
			if typeof(part0) ~= "Instance" or typeof(part1) ~= "Instance" then
				continue
			end
			local p0 = part0 :: BasePart
			local p1 = part1 :: BasePart
			local relative: CFrame
			if joint:IsA("JointInstance") then
				relative = joint.C0 * joint.C1:Inverse()
			else
				relative = p0.CFrame:ToObjectSpace(p1.CFrame)
			end
			if rest[p0] ~= nil and rest[p1] == nil then
				rest[p1] = rest[p0] * relative
				progressed = true
			elseif rest[p1] ~= nil and rest[p0] == nil then
				rest[p0] = rest[p1] * relative:Inverse()
				progressed = true
			end
		end
	end
	return rest
end

-- 서버는 템플릿에 저장된 발 위치로 지면 높이를 맞춥니다. 화면에서는 관절이 몸을 매달아 발이 그보다 낮게 놓입니다.
-- Workspace 밖(저장 자세 그대로)에서 두 발 높이 차이를 한 번 재고, 표시 위치를 그만큼 올립니다. 매 프레임 재지 않으므로 흔들리지 않습니다.
local function jointDrop(model: Model, root: BasePart, rest: { [BasePart]: CFrame }): number
	local stored: number? = nil
	local jointed: number? = nil
	for _, name in { "LeftFoot", "RightFoot" } do
		local foot = model:FindFirstChild(name)
		if foot ~= nil and foot:IsA("BasePart") and rest[foot] ~= nil then
			local storedY = bottomOf(foot.CFrame, foot.Size)
			local jointedY = bottomOf(root.CFrame * rest[foot], foot.Size)
			stored = if stored == nil then storedY else math.min(stored, storedY)
			jointed = if jointed == nil then jointedY else math.min(jointed, jointedY)
		end
	end
	if stored == nil or jointed == nil then
		return 0
	end
	return stored - jointed
end

local function nearestCarrier(part: BasePart, root: BasePart, connected: { [BasePart]: boolean }): BasePart
	local current: Instance? = part.Parent
	while current ~= nil and not current:IsA("Model") do
		if current:IsA("BasePart") and connected[current] == true then
			return current
		end
		current = current.Parent
	end
	return root
end

-- 뿌리와 관절로 이어진 파트는 고정하지 않습니다. 고정하면 Animator 가 팔다리를 움직이지 못합니다.
-- 뿌리가 고정되어 있으므로 이어진 파트는 떨어지지 않습니다.
-- 뿌리에 닿지 않는 조각만 고정하고, 가까운 몸 파트를 따라 직접 옮깁니다. 떨어지거나 사라지지 않습니다.
local function rigVisual(model: Model)
	local root = visualRoot(model)
	if root == nil then
		poseCache[model] = nil
		return
	end
	destroyVisualWelds(model)
	dropDuplicateMotors(model)
	local connected = connectedToRoot(root, jointLinks(model))
	local loose: { [BasePart]: LooseBind } = {}
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.CanCollide = false
			descendant.CanTouch = false
			descendant.Massless = true
			descendant.LocalTransparencyModifier = 0
			descendant.AssemblyLinearVelocity = Vector3.zero
			descendant.AssemblyAngularVelocity = Vector3.zero
			if descendant == root then
				descendant.Anchored = true
			elseif connected[descendant] == true then
				descendant.Anchored = false
			else
				descendant.Anchored = true
				local carrier = nearestCarrier(descendant, root, connected)
				loose[descendant] = { Carrier = carrier, Offset = carrier.CFrame:ToObjectSpace(descendant.CFrame) }
			end
		end
	end
	local rest = restFrames(model, root)
	local scale = model:GetScale()
	local previous = poseCache[model]
	local lift = 0
	if not model:IsDescendantOf(Workspace) then
		lift = jointDrop(model, root, rest)
	elseif previous ~= nil and previous.scale > 0 then
		lift = previous.lift * scale / previous.scale
	end
	poseCache[model] = {
		loose = loose,
		connected = connected,
		rest = rest,
		scale = scale,
		lift = lift,
	}
end

local function currentCache(model: Model): PoseCache?
	local cache = poseCache[model]
	if cache ~= nil and math.abs(cache.scale - model:GetScale()) > 0.001 then
		rigVisual(model)
		cache = poseCache[model]
	end
	return cache
end

-- 관절이 끊겨 땅 밑으로 떨어진 파트만 고정합니다.
-- 소환 직후 조립체가 아직 뿌리로 붙지 않은 팔다리를 기본 자세로 고정하면, 걷는 트랙이 재생돼도 T-Pose 로 미끄러집니다.
local function rescueDetached(model: Model, root: BasePart, cache: PoseCache)
	if not model:IsDescendantOf(Workspace) then
		return
	end
	for part in cache.connected do
		if part == root or part.Parent == nil or part.Anchored or part.AssemblyRootPart == root then
			continue
		end
		local rest = cache.rest[part]
		if rest == nil then
			continue
		end
		local expected = root.CFrame * rest
		local drop = expected.Position.Y - part.Position.Y
		local limit = math.max(root.Size.Y, part.Size.Y) * 3
		if drop <= limit then
			continue
		end
		cache.connected[part] = nil
		part.Anchored = true
		part.AssemblyLinearVelocity = Vector3.zero
		part.AssemblyAngularVelocity = Vector3.zero
		cache.loose[part] = { Carrier = root, Offset = rest }
	end
end

local function poseVisual(model: Model)
	local cache = currentCache(model)
	if cache == nil then
		return
	end
	local root = visualRoot(model)
	if root ~= nil then
		rescueDetached(model, root, cache)
	end
	for part, bind in cache.loose do
		if part.Parent ~= nil and bind.Carrier.Parent ~= nil then
			part.CFrame = bind.Carrier.CFrame * bind.Offset
		end
	end
end

local function moveModelTo(model: Model, target: CFrame)
	if model:GetAttribute("ClientVisual") ~= true then
		model:PivotTo(target)
		return
	end
	-- 서버는 같은 템플릿의 피벗 자세를 보냅니다. 같은 피벗으로 옮겨야 서버가 맞춘 지면 높이와 같아집니다.
	-- 뿌리를 피벗 위치에 직접 두거나 피벗을 바꾸면 PivotOffset(스케일에 비례) 만큼 뜨거나 가라앉습니다.
	-- 고정된 뿌리 기준 피벗이라 클립 재생 중에도 값이 흔들리지 않습니다.
	local cache = currentCache(model)
	local placed = if cache ~= nil and cache.lift ~= 0 then target + Vector3.new(0, cache.lift, 0) else target
	if not samePose(model:GetPivot(), placed) then
		model:PivotTo(placed)
	end
	poseVisual(model)
end

local function holdClientRoot(model: Model)
	if model:GetAttribute("ClientVisual") ~= true then
		return
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil and (humanoid.PlatformStand ~= true or humanoid.EvaluateStateMachine ~= false) then
		humanoid.PlatformStand = true
		humanoid.EvaluateStateMachine = false
		humanoid.AutoRotate = false
	end
	local root = visualRoot(model)
	if root ~= nil and root.Anchored ~= true then
		root.Anchored = true
	end
	poseVisual(model)
end

local function watchFolder(folder: Instance)
	for _, child in folder:GetChildren() do if child:IsA("Model") then models[child] = true end end
	folder.ChildAdded:Connect(function(child) if child:IsA("Model") then models[child] = true end end)
	folder.ChildRemoved:Connect(function(child)
		if child:IsA("Model") then
			local id = modelIds[child]
			models[child], modelIds[child], poseCache[child], appliedScale[child] = nil, nil, nil, nil
			if id ~= nil then
				histories[id], displayed[id], corrections[id] = nil, nil, nil
				rotationCorrections[id] = nil
				departClosed[id] = nil
				departTower[id] = nil
				departUntil[id] = nil
			end
		end
	end)
end

local function raidMatchActive(): boolean
	if raidCached ~= nil then
		return raidCached
	end
	local state = ReplicatedStorage:FindFirstChild("MatchState")
	if state == nil or typeof(state:GetAttribute("AreaId")) ~= "number" then
		return false
	end
	raidCached = MapLayoutUtil.isRaidMatch()
	return raidCached
end

local function raidTowerPosition(model: Model, position: Vector3): Vector3?
	local ownerId = model:GetAttribute("OwnerUserId")
	if typeof(ownerId) == "number" then
		local player = Players:GetPlayerByUserId(ownerId)
		if player ~= nil then
			local slot = player:GetAttribute("RaidSlot")
			if typeof(slot) == "number" then
				local tower = MapLayoutUtil.getRaidUserTower(slot)
				if tower ~= nil then
					return tower.Position
				end
			end
		end
	end
	local best: Vector3? = nil
	local bestDistance = math.huge
	for slot = 1, 4 do
		local tower = MapLayoutUtil.getRaidUserTower(slot)
		if tower ~= nil then
			local offsetX = position.X - tower.Position.X
			local offsetZ = position.Z - tower.Position.Z
			local distance = offsetX * offsetX + offsetZ * offsetZ
			if distance < bestDistance then
				bestDistance = distance
				best = tower.Position
			end
		end
	end
	return best
end

-- 레이드에서 타워를 보고 나온 뒤 돌아서는 표시를 건너뜁니다. 공격이 시작되면 서버 시선을 따릅니다.
function UnitMotionController.faceRaidDeparture(model: Model, id: number, pose: CFrame): CFrame
	if departClosed[id] == true or not raidMatchActive() then
		return pose
	end
	local moveType = model:GetAttribute("MoveType")
	if moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix
		or model:GetAttribute("IsBoss") == true
		or model:GetAttribute("IsRaidBoss") == true
	then
		departClosed[id] = true
		return pose
	end
	local team = model:GetAttribute("TeamType")
	if team ~= nil and team ~= Enums.TeamType.Blue then
		departClosed[id] = true
		return pose
	end
	local state = model:GetAttribute("UnitState")
	if state == Enums.UnitState.Attacking or state == Enums.UnitState.Dead or state == Enums.UnitState.Stunned then
		departClosed[id] = true
		return pose
	end
	local tower = departTower[id]
	if tower == nil then
		tower = raidTowerPosition(model, pose.Position)
		if tower == nil then
			return pose
		end
		departTower[id] = tower
	end
	local now = os.clock()
	local deadline = departUntil[id]
	if deadline == nil then
		deadline = now + DEPART_HOLD
		departUntil[id] = deadline
	elseif now > deadline then
		departClosed[id] = true
		departTower[id] = nil
		departUntil[id] = nil
		return pose
	end
	local previous = displayed[id]
	local corrected, done = RaidSpawnFacing.correct(
		pose,
		if previous ~= nil then previous.Position else nil,
		tower,
		DEPART_ALIGN
	)
	if done then
		departClosed[id] = true
		departTower[id] = nil
		departUntil[id] = nil
		return pose
	end
	return corrected
end

function UnitMotionController.moveModelTo(model: Model, target: CFrame)
	moveModelTo(model, target)
end

function UnitMotionController.restFrame(model: Model, part: BasePart): CFrame?
	local cache = poseCache[model]
	local root = visualRoot(model)
	if cache == nil or root == nil or cache.rest[part] == nil then
		return nil
	end
	return root.CFrame * cache.rest[part]
end

function UnitMotionController.targetPose(model: Model): CFrame?
	local id = modelIds[model]
	return if id ~= nil then displayed[id] else nil
end

function UnitMotionController.holdClientRoot(model: Model)
	holdClientRoot(model)
end

function UnitMotionController.rigVisual(model: Model)
	rigVisual(model)
end

function UnitMotionController.rememberScale(model: Model, scale: number)
	appliedScale[model] = scale
end

function UnitMotionController.sample(id: number): (CFrame?, number?)
	if removed[id] then
		return nil, nil
	end
	local history = histories[id]
	if history == nil then
		return nil, nil
	end
	local now = Workspace:GetServerTimeNow() - Config.InterpolationDelay
	return MotionBuffer.sample(history, now, Config.MaxExtrapolation)
end

function UnitMotionController.init()
	Diagnostics.init()
	if initialized then return end
	initialized = true
	local existing = Workspace:FindFirstChild("Units")
	if existing ~= nil then watchFolder(existing) end
	Workspace.ChildAdded:Connect(function(child) if child.Name == "Units" then watchFolder(child) end end)
	RunService.PreRender:Connect(function(dt: number)
		local diagnosticStart = if Diagnostics.Enabled then os.clock() else 0
		local moving, starved, total, bufferShort = 0, 0, 0, 0
		debug.profilebegin("Combat.UnitInterpolation")
		local now = Workspace:GetServerTimeNow() - Config.InterpolationDelay
		for model in models do
			holdClientRoot(model)
			local id = model:GetAttribute("MotionId")
			if typeof(id) ~= "number" or model:GetAttribute("MotionEpoch") ~= epoch then continue end
			modelIds[model] = id
			if removed[id] or model:GetAttribute("UnitState") == "Dead" or model:GetAttribute("IsLanded") ~= true then
				histories[id], displayed[id], corrections[id] = nil, nil, nil
				rotationCorrections[id] = nil
				continue
			end
			local history = histories[id]
			if history == nil then continue end
			if Diagnostics.Enabled then
				total += 1
				local samples = history.Samples
				local latest, prior = samples[#samples], samples[#samples - 1]
				-- 최근 수신 위치 차이로 추정합니다. 수신이 끊긴 동안의 서버 실제 이동 수는 아닙니다.
				if latest and prior and (latest.Pose.Position - prior.Pose.Position).Magnitude > 0.01 then
					moving += 1
					if now - latest.Time > Config.MaxExtrapolation then starved += 1 end
				end
				if latest ~= nil and now > latest.Time and (prior == nil or now - latest.Time > Config.MaxExtrapolation or latest.Time - prior.Time > Config.MaxVelocitySampleGap) then
					bufferShort += 1
				end
			end
			local pose, scale = MotionBuffer.sample(history, now, Config.MaxExtrapolation)
			if pose == nil then continue end
			local correctionDecay = math.exp(-dt * Config.CorrectionDecay / Config.CorrectionSeconds)
			local offset = corrections[id]
			if offset ~= nil then
				offset *= correctionDecay
				corrections[id] = if offset.Magnitude > 0.001 then offset else nil
				pose += offset
			end
			local rotationOffset = rotationCorrections[id]
			if rotationOffset ~= nil then
				rotationOffset = rotationOffset:Lerp(CFrame.identity, 1 - correctionDecay)
				local _, angle = rotationOffset:ToAxisAngle()
				rotationCorrections[id] = if math.abs(angle) > 0.0001 then rotationOffset else nil
				pose *= rotationOffset
			end
			pose = UnitMotionController.faceRaidDeparture(model, id, pose)
			local previous = displayed[id]
			local baseline = appliedScale[model]
			if baseline == nil then
				baseline = model:GetScale()
			end
			local scaleChanged = scale ~= nil and math.abs(baseline - scale) > 0.001
			-- 공격 중 제자리 유닛은 매 화면 프레임마다 전체 모델을 다시 이동하지 않습니다.
			if previous ~= nil and not scaleChanged
				and (previous.Position - pose.Position).Magnitude < 0.0001
				and previous.LookVector:Dot(pose.LookVector) > 0.9999999
				and previous.UpVector:Dot(pose.UpVector) > 0.9999999 then
				-- 정지 중에는 같은 지면 높이를 다시 확인만 합니다. 이미 그 자리면 아무것도 쓰지 않습니다.
				if model:GetAttribute("ClientVisual") == true then
					moveModelTo(model, pose)
				end
				continue
			end
			displayed[id] = pose
			if scaleChanged and scale ~= nil then
				model:ScaleTo(scale)
				appliedScale[model] = scale
			end
			moveModelTo(model, pose)
			holdClientRoot(model)
		end
		debug.profileend()
		if Diagnostics.Enabled then
			Diagnostics.frame(moving, starved, total, os.clock() - diagnosticStart)
			Diagnostics.noteBufferShort(bufferShort)
		end
	end)
	-- 초기화가 모델 프리로드/UI 준비를 막지 않도록 채널 대기는 별도 실행합니다.
	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild("CombatRemotes")
		local control = folder:WaitForChild(Config.ControlRemoteName) :: RemoteEvent
		local function ingest(packet: buffer, metadata: any?)
			local stamped = Diagnostics.Enabled and metadata ~= nil
			if stamped then Diagnostics.markCallback() end
			local diagnosticStart = if stamped then os.clock() else 0
			local generation, time, entries = Codec.decode(packet)
			if generation == nil or time == nil or entries == nil or not acceptEpoch(generation) then
				if stamped then Diagnostics.cancelCallback() end
				return
			end
			if stamped then Diagnostics.packetReceived(metadata) end
			Diagnostics.motion(time)
			for _, entry in entries do receive(entry.Id, entry.Revision, time, entry.Pose, entry.Scale) end
			if stamped then Diagnostics.receiveWork(os.clock() - diagnosticStart, buffer.len(packet)) end
		end
		control.OnClientEvent:Connect(function(action, generation, a, b, c, d, e)
			if action == "Snapshot" then
				if typeof(a) == "buffer" then
					ingest(a, nil)
				end
				return
			end
			if not acceptEpoch(generation) then
				return
			end
			if action == "Remove" then
				local callbackAt = if Diagnostics.Enabled then Workspace:GetServerTimeNow() else nil
				local started = if Diagnostics.Enabled then os.clock() else 0
				for _, id in a do
					removed[id] = true
					histories[id], displayed[id], corrections[id] = nil, nil, nil
					rotationCorrections[id] = nil
				end
				if Diagnostics.Enabled then
					local items = if typeof(a) == "table" then #a else 0
					-- 위치 제거는 표시 제거와 다른 채널입니다. 스탬프가 없으면 나이를 만들지 않습니다.
					Diagnostics.noteReceive("Remove", if typeof(b) == "table" then b else nil, items, os.clock() - started, callbackAt, nil)
				end
			elseif action == "Teleport" then
				receive(a, b, c, d, e)
			end
		end)
		local motionBound = false
		local function onMotionPacket(packet: any, metadata: any?)
			if typeof(packet) ~= "buffer" then
				if Diagnostics.Enabled then Diagnostics.cancelCallback() end
				return
			end
			ingest(packet, metadata)
		end
		local function bindMotion(remote: Instance)
			if motionBound or not remote:IsA("UnreliableRemoteEvent") then
				return
			end
			motionBound = true
			remote.OnClientEvent:Connect(onMotionPacket)
		end

		-- 실행 중에 만든 UnreliableRemoteEvent 는 클라이언트에 안 붙는 경우가 있습니다.
		-- 그때는 신뢰 채널의 현재 자세로 화면을 따라가게 하고, 리모트가 생기면 그 채널로 바꿉니다.
		local existing = folder:FindFirstChild(Config.RemoteName)
		if existing ~= nil then
			bindMotion(existing)
		end
		if motionBound then
			control:FireServer("Snapshot")
		else
			warn("[UnitMotionController] UnitMotion is missing. Unit positions follow the reliable snapshot.")
			task.spawn(function()
				while not motionBound do
					local found = folder:FindFirstChild(Config.RemoteName)
					if found ~= nil then
						bindMotion(found)
						break
					end
					control:FireServer("Snapshot")
					task.wait(0.5)
				end
				control:FireServer("Snapshot")
			end)
		end
	end)
end

return UnitMotionController
