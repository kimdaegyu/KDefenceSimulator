--!strict
--[[
	UnitVisualController
	클라이언트 표시 모드에서만 로컬 유닛 모델을 만들고 풀에 되돌립니다.
	서버 복제 모드에서는 아무 모델도 만들지 않습니다.
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent
local Util = Shared:WaitForChild("Util")
local Config = require(Shared:WaitForChild("IngameConstants")).UnitPresentation
local Rules = require(Util:WaitForChild("UnitPresentationRules"))
local Diagnostics = require(Util:WaitForChild("CombatDiagnostics"))
local UnitAnimationUtil = require(Util:WaitForChild("UnitAnimationUtil"))
local UnitFlashVFX = require(Util:WaitForChild("UnitFlashVFX"))
local UnitMotionController = require(Controllers:WaitForChild("UnitMotionController"))

local UnitVisualController = {}
local started = false
local matchGeneration = -1
local units: Folder? = nil
local poolFolder: Folder? = nil
local idle: { [number]: { Model } } = {}
local idleTotal = 0
local shown: { [number]: Model } = {}
local originals: { [Model]: { [Instance]: boolean } } = {}
local jobs: { any } = {}
local removals: { Rules.Removal } = {}
local pending: { [number]: { [string]: Rules.StateItem } } = {}
local pendingOrder: { number } = {}
local held: { any } = {}
local warmed: { [number]: boolean } = {}
local partGuards: { [Model]: RBXScriptConnection } = {}
local completeTemplates: { [Instance]: boolean } = {}

local UNIT_GROUP = "Unit"
local FALLEN_STATES = {
	Enum.HumanoidStateType.FallingDown,
	Enum.HumanoidStateType.Ragdoll,
	Enum.HumanoidStateType.Physics,
	Enum.HumanoidStateType.GettingUp,
	Enum.HumanoidStateType.Freefall,
	Enum.HumanoidStateType.Jumping,
	Enum.HumanoidStateType.Climbing,
	Enum.HumanoidStateType.Swimming,
}

local function assignUnitGroup(part: BasePart)
	pcall(function()
		part.CollisionGroup = UNIT_GROUP
	end)
end

local function silencePart(part: BasePart)
	part.CanCollide = false
	part.CanTouch = false
	part.Massless = true
	assignUnitGroup(part)
end

local function silenceModel(model: Model)
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			silencePart(descendant)
		end
	end
	if partGuards[model] == nil then
		partGuards[model] = model.DescendantAdded:Connect(function(descendant)
			if descendant:IsA("BasePart") then
				silencePart(descendant)
			end
		end)
	end
end

local function clearPhysicsGuards(model: Model)
	local parts = partGuards[model]
	if parts ~= nil then
		parts:Disconnect()
		partGuards[model] = nil
	end
end

local function simplified(): boolean
	return Config.VisualFidelity == "Simplified"
end

local function poolRoot(): Folder
	if poolFolder ~= nil and poolFolder.Parent ~= nil then
		return poolFolder
	end
	local folder = Instance.new("Folder")
	folder.Name = "ClientUnitPool"
	folder.Parent = ReplicatedStorage
	poolFolder = folder
	return folder
end

type MotorRest = { C0: CFrame, C1: CFrame, Enabled: boolean }
type ModelEffect = ParticleEmitter | Trail | Beam
type Pristine = {
	Scale: number,
	Frames: { [BasePart]: CFrame },
	Anchored: { [BasePart]: boolean },
	Motors: { [Motor6D]: MotorRest },
	Effects: { [ModelEffect]: boolean },
}
local pristine: { [Model]: Pristine } = {}
local pooled: { [Model]: boolean } = {}

-- 막 복제한 모델의 자세를 기억합니다. 반납할 때 이 상태로 되돌려 재사용 모델이 새 모델과 같게 보입니다.
local function rememberOriginals(model: Model)
	local known: { [Instance]: boolean } = {}
	local pivot = model:GetPivot()
	local state: Pristine = { Scale = model:GetScale(), Frames = {}, Anchored = {}, Motors = {}, Effects = {} }
	for _, descendant in model:GetDescendants() do
		known[descendant] = true
		if descendant:IsA("BasePart") then
			state.Frames[descendant] = pivot:ToObjectSpace(descendant.CFrame)
			state.Anchored[descendant] = descendant.Anchored
		elseif descendant:IsA("Motor6D") then
			state.Motors[descendant] = { C0 = descendant.C0, C1 = descendant.C1, Enabled = descendant.Enabled }
		elseif descendant:IsA("ParticleEmitter") or descendant:IsA("Trail") or descendant:IsA("Beam") then
			state.Effects[descendant] = descendant.Enabled
		end
	end
	originals[model] = known
	pristine[model] = state
end

local function discardModel(model: Model)
	originals[model] = nil
	pristine[model] = nil
	pooled[model] = nil
	model:Destroy()
end

local function stopAllTracks(model: Model)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local animator = if humanoid ~= nil then humanoid:FindFirstChildOfClass("Animator") else nil
	if animator == nil then
		return
	end
	for _, track in animator:GetPlayingAnimationTracks() do
		track:Stop(0)
	end
end

-- 풀 밖(Workspace 밖)에서는 Animator 가 관절을 갱신하지 않아 마지막 클립 자세(사망 클립 등)가 그대로 남습니다.
-- 남은 Transform 은 다음 소환에서 몸 전체를 내리거나 화면 밖으로 옮깁니다. 반납할 때 복제 직후 상태로 되돌립니다.
local function resetPristine(model: Model): boolean
	local state = pristine[model]
	if state == nil then
		return false
	end
	for part in state.Frames do
		if not part:IsDescendantOf(model) then
			return false
		end
	end
	if math.abs(model:GetScale() - state.Scale) > 0.001 then
		model:ScaleTo(state.Scale)
	end
	for motor, rest in state.Motors do
		if motor:IsDescendantOf(model) then
			motor.Transform = CFrame.identity
			motor.C0 = rest.C0
			motor.C1 = rest.C1
			motor.Enabled = rest.Enabled
		else
			state.Motors[motor] = nil
		end
	end
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Motor6D") then
			descendant.Transform = CFrame.identity
		end
	end
	local pivot = model:GetPivot()
	for part, offset in state.Frames do
		part.Anchored = true
		part.AssemblyLinearVelocity = Vector3.zero
		part.AssemblyAngularVelocity = Vector3.zero
		part.CFrame = pivot * offset
	end
	for part, anchored in state.Anchored do
		part.Anchored = anchored
	end
	return true
end

local function buildSimplified(unitType: number): Model
	local model = Instance.new("Model")
	model.Name = "Pooled"
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(2, 4, 2)
	root.Anchored = true
	root.CanCollide = false
	root.CanTouch = false
	root.CanQuery = false
	root.Color = Color3.fromRGB(180, 190, 200)
	root.Parent = model
	local head = Instance.new("Part")
	head.Name = "Head"
	head.Size = Vector3.new(1.4, 1.4, 1.4)
	head.Anchored = true
	head.CanCollide = false
	head.CanTouch = false
	head.CanQuery = false
	head.CFrame = CFrame.new(0, 2.6, 0)
	head.Parent = model
	local humanoid = Instance.new("Humanoid")
	humanoid.Parent = model
	local animator = Instance.new("Animator")
	animator.Parent = humanoid
	model.PrimaryPart = root
	model:SetAttribute("UnitType", unitType)
	rememberOriginals(model)
	return model
end

local function templateFor(unitType: number): Model?
	local folder = ReplicatedStorage:FindFirstChild("UnitModelPreload")
	if folder == nil then
		return nil
	end
	local template = folder:FindFirstChild(tostring(unitType))
	if template == nil or not template:IsA("Model") then
		return nil
	end
	if completeTemplates[template] == true then
		return template
	end
	-- 템플릿이 보인 직후에는 뿌리·몸통 파트가 아직 복제 중일 수 있습니다. 덜 받은 템플릿을 복제하면 뿌리 없는 모델이 땅 밑으로 떨어집니다.
	local expected = template:GetAttribute("PreloadPartCount")
	if typeof(expected) ~= "number" or template:FindFirstChild("HumanoidRootPart") == nil then
		return nil
	end
	local parts = 0
	for _, descendant in template:GetDescendants() do
		if descendant:IsA("BasePart") then
			parts += 1
		end
	end
	if parts < expected then
		return nil
	end
	completeTemplates[template] = true
	return template
end

local function hasRoot(model: Model): boolean
	local root = model:FindFirstChild("HumanoidRootPart")
	return root ~= nil and root:IsA("BasePart")
end

local function createModel(unitType: number): Model?
	if simplified() then
		return buildSimplified(unitType)
	end
	local template = templateFor(unitType)
	if template == nil then
		return nil
	end
	local ok, cloned = pcall(function()
		return template:Clone()
	end)
	if not ok or typeof(cloned) ~= "Instance" or not cloned:IsA("Model") then
		return nil
	end
	local model = cloned :: Model
	if not hasRoot(model) then
		model:Destroy()
		return nil
	end
	rememberOriginals(model)
	return model
end

local function storeIdle(model: Model, unitType: number)
	if pooled[model] == true then
		return
	end
	if not Rules.canStore(#(idle[unitType] or {}), idleTotal, Config.PoolPerType, Config.PoolTotal) then
		discardModel(model)
		return
	end
	local bucket = idle[unitType]
	if bucket == nil then
		bucket = {}
		idle[unitType] = bucket
	end
	model.Name = "Pooled"
	model.Parent = poolRoot()
	pooled[model] = true
	table.insert(bucket, model)
	idleTotal += 1
end

local function releaseModel(model: Model)
	if pooled[model] == true then
		return
	end
	clearPhysicsGuards(model)
	local unitType = model:GetAttribute("UnitType")
	UnitAnimationUtil.stopUnitAnimation(model)
	stopAllTracks(model)
	UnitFlashVFX.remove(model)
	if CollectionService:HasTag(model, "RaidBoss") then
		CollectionService:RemoveTag(model, "RaidBoss")
	end
	local known = originals[model]
	if known ~= nil then
		local extras: { Instance } = {}
		for _, descendant in model:GetDescendants() do
			if known[descendant] ~= true then
				table.insert(extras, descendant)
			end
		end
		for _, extra in extras do
			extra:Destroy()
		end
	end
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Sound") then
			descendant:Stop()
		elseif descendant:IsA("ParticleEmitter") or descendant:IsA("Trail") or descendant:IsA("Beam") then
			descendant.Enabled = false
		end
		if descendant:IsA("BasePart") then
			descendant.LocalTransparencyModifier = 0
		end
	end
	for name in Rules.DisplayAttributes do
		model:SetAttribute(name, nil)
	end
	model:SetAttribute("ClientVisual", nil)
	model:SetAttribute("PlantedGroundY", nil)
	model:SetAttribute("VisualLift", nil)
	-- 원래 파트가 빠졌거나 되돌릴 수 없는 모델은 다시 쓰지 않습니다. 다음 소환은 새로 복제합니다.
	if typeof(unitType) ~= "number" or not resetPristine(model) then
		discardModel(model)
		return
	end
	storeIdle(model, unitType)
end

local function releaseAll()
	local models: { Model } = {}
	for _, model in shown do
		table.insert(models, model)
	end
	table.clear(shown)
	for _, model in models do
		releaseModel(model)
	end
end

local function applyAttributes(model: Model, attributes: { [string]: any })
	-- UnitState 신호보다 먼저 켜야, 풀에 있는 동안 들어온 재생 요청이 Workspace 로 미뤄집니다.
	model:SetAttribute("ClientVisual", true)
	for name in Rules.DisplayAttributes do
		-- 서버 묶음에 클립 ID 가 없어도 템플릿에 있는 재생 ID 는 지우지 않습니다.
		if string.sub(name, 1, 5) == "Anim_" and attributes[name] == nil and typeof(model:GetAttribute(name)) == "number" then
			continue
		end
		model:SetAttribute(name, nil)
	end
	for name, value in attributes do
		if Rules.DisplayAttributes[name] == true and value ~= nil then
			model:SetAttribute(name, value)
		end
	end
	model:SetAttribute("ClientVisual", true)
	if model:GetAttribute("IsRaidBoss") == true then
		CollectionService:AddTag(model, "RaidBoss")
	elseif CollectionService:HasTag(model, "RaidBoss") then
		CollectionService:RemoveTag(model, "RaidBoss")
	end
end

local function mergedAttributes(id: number, attributes: { [string]: any }): { [string]: any }
	local copy: { [string]: any } = table.clone(attributes)
	local extra = pending[id]
	if extra ~= nil then
		for name, item in extra do
			copy[name] = if item.Clear == true then nil else item.Value
		end
	end
	pending[id] = nil
	return copy
end

local function prepareVisualRig(model: Model)
	-- 뿌리만 고정하고 관절로 이어진 팔다리는 Animator 가 움직입니다. 관절 없는 조각만 고정해 몸을 따라가게 합니다.
	silenceModel(model)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil then
		humanoid.AutoRotate = false
		humanoid.PlatformStand = true
		humanoid.EvaluateStateMachine = false
		humanoid.AutomaticScalingEnabled = false
		humanoid.BreakJointsOnDeath = false
		humanoid:ChangeState(Enum.HumanoidStateType.PlatformStanding)
		for _, state in FALLEN_STATES do
			humanoid:SetStateEnabled(state, false)
		end
		if humanoid:FindFirstChildOfClass("Animator") == nil then
			local animator = Instance.new("Animator")
			animator.Parent = humanoid
		end
	end
	UnitMotionController.rigVisual(model)
end

local function anchorRoot(model: Model)
	local root = model:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		local primary = model.PrimaryPart
		if primary == nil then
			return
		end
		root = primary
	end
	root.Anchored = true
	root.CanCollide = false
	root.CanTouch = false
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	assignUnitGroup(root)
end

local function place(model: Model, id: number, position: Vector3, look: Vector3, scale: number)
	local pose, sampledScale = UnitMotionController.sample(id)
	local resolved = if typeof(sampledScale) == "number" then sampledScale else scale
	if resolved > 0 and math.abs(model:GetScale() - resolved) > 0.001 then
		model:ScaleTo(resolved)
	end
	if resolved > 0 then
		UnitMotionController.rememberScale(model, resolved)
	end
	if pose == nil then
		local flat = if look.Magnitude > 1e-4 then look.Unit else Vector3.new(0, 0, -1)
		pose = CFrame.lookAt(position, position + flat)
	end
	UnitMotionController.moveModelTo(model, UnitMotionController.faceRaidDeparture(model, id, pose))
end

-- 높이 진단: 유닛 종류마다 새 모델·재사용 모델 각각 처음 두 번만 출력합니다. 원인을 확인하면 지웁니다.
local heightProbeCount: { [number]: number } = {}

local function bottomOf(frame: CFrame, size: Vector3): number
	return frame.Position.Y
		- (math.abs(frame.RightVector.Y) * size.X + math.abs(frame.UpVector.Y) * size.Y + math.abs(frame.LookVector.Y) * size.Z) * 0.5
end

local function lowestFoot(model: Model, frameOf: (BasePart) -> CFrame?): number?
	local lowest: number? = nil
	for _, name in { "LeftFoot", "RightFoot" } do
		local foot = model:FindFirstChild(name)
		if foot ~= nil and foot:IsA("BasePart") then
			local frame = frameOf(foot)
			if frame ~= nil then
				local y = bottomOf(frame, foot.Size)
				if lowest == nil or y < lowest then
					lowest = y
				end
			end
		end
	end
	return lowest
end

local function fmt(value: number?): string
	return if value == nil then "nil" else string.format("%.2f", value)
end

local function heightReport(model: Model, id: number, label: string): string
	local pivot = model:GetPivot()
	local root = model:FindFirstChild("HumanoidRootPart")
	local state = pristine[model]
	local stored = lowestFoot(model, function(foot)
		local offset = if state ~= nil then state.Frames[foot] else nil
		return if offset ~= nil then pivot * offset else nil
	end)
	local rest = lowestFoot(model, function(foot)
		return UnitMotionController.restFrame(model, foot)
	end)
	local live = lowestFoot(model, function(foot)
		return foot.CFrame
	end)
	local target = UnitMotionController.targetPose(model)
	local map = Workspace:FindFirstChild("Map")
	local core = if map ~= nil then map:FindFirstChild("GameplayCore") else nil
	local groundPart = if core ~= nil then core:FindFirstChild("Ground") else nil
	local origin = Vector3.new(pivot.Position.X, pivot.Position.Y + 100, pivot.Position.Z)
	local groundY: number? = nil
	if groundPart ~= nil and groundPart:IsA("BasePart") then
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { groundPart }
		local hit = Workspace:Raycast(origin, Vector3.new(0, -300, 0), params)
		groundY = if hit ~= nil then hit.Position.Y else nil
	end
	local visibleParams = RaycastParams.new()
	visibleParams.FilterType = Enum.RaycastFilterType.Exclude
	visibleParams.FilterDescendantsInstances = { units or model }
	local visibleHit = Workspace:Raycast(origin, Vector3.new(0, -300, 0), visibleParams)
	local rootMotor = "none"
	local lower = model:FindFirstChild("LowerTorso")
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Motor6D") and descendant.Part0 == root and descendant.Part1 == lower then
			rootMotor = `{descendant.Name} en={descendant.Enabled} act={descendant.Active} tY={fmt(descendant.Transform.Position.Y)}`
		end
	end
	local lowerInfo = if lower ~= nil and lower:IsA("BasePart")
		then `lowerAnch={lower.Anchored} lowerAsm={if lower.AssemblyRootPart ~= nil then lower.AssemblyRootPart.Name else "nil"}`
		else "lower=nil"
	local rootY = if root ~= nil and root:IsA("BasePart") then root.Position.Y else nil
	return string.format(
		"[HeightProbe] id=%d type=%s %s scale=%.2f targetY=%s pivotY=%.2f rootY=%s storedFoot=%s restFoot=%s liveFoot=%s groundPartY=%s visibleY=%s visibleHit=%s rootMotor=[%s] %s",
		id,
		tostring(model:GetAttribute("UnitType")),
		label,
		model:GetScale(),
		fmt(if target ~= nil then target.Position.Y else nil),
		pivot.Position.Y,
		fmt(rootY),
		fmt(stored),
		fmt(rest),
		fmt(live),
		fmt(groundY),
		fmt(if visibleHit ~= nil then visibleHit.Position.Y else nil),
		if visibleHit ~= nil then visibleHit.Instance:GetFullName() else "nil",
		rootMotor,
		lowerInfo
	)
end

local function probeHeight(model: Model, id: number, unitType: number, created: boolean)
	local key = unitType * 2 + (if created then 0 else 1)
	local count = heightProbeCount[key] or 0
	if count >= 2 then
		return
	end
	heightProbeCount[key] = count + 1
	local label = if created then "new" else "reused"
	for _, delay in { 0.2, 3 } do
		task.delay(delay, function()
			if shown[id] == model and model.Parent ~= nil then
				print(heightReport(model, id, `{label} t={delay}`))
			end
		end)
	end
end

local function restoreModelEffects(model: Model)
	local state = pristine[model]
	if state == nil then
		return
	end
	for effect, enabled in state.Effects do
		if effect:IsDescendantOf(model) then
			effect.Enabled = enabled
		end
	end
end

local function show(job: any, model: Model, created: boolean)
	local id = job.Id
	local existing = shown[id]
	if existing ~= nil and existing ~= model then
		shown[id] = nil
		releaseModel(existing)
	end
	applyAttributes(model, mergedAttributes(id, job.Attributes))
	model.Name = tostring(id)
	prepareVisualRig(model)
	place(model, id, job.Position, job.Look, job.Scale)
	anchorRoot(model)
	local folder = units
	if folder == nil then
		storeIdle(model, job.UnitType)
		return
	end
	-- Pool release disables effects; restore their template state only when showing again.
	restoreModelEffects(model)
	model.Parent = folder
	prepareVisualRig(model)
	place(model, id, job.Position, job.Look, job.Scale)
	anchorRoot(model)
	shown[id] = model
	local state = model:GetAttribute("UnitState")
	if typeof(state) == "string" then
		UnitAnimationUtil.ensureStateAnimation(model, state :: any)
		if state == "Moving" or state == "Idle" then
			UnitAnimationUtil.warmStateAnimation(model, "Attacking" :: any)
		end
	end
	Diagnostics.noteVisual({
		Ready = os.clock() - job.QueuedAt,
		Queue = #jobs,
		Reused = not created,
		Created = created,
	})
	probeHeight(model, id, job.UnitType, created)
	if model:GetAttribute("IsBoss") == true then
		for _, delay in { 0.5, 2 } do
			task.delay(delay, function()
				if shown[id] == model then
					print(`[BossAnimProbe] t={delay} id={id} {UnitAnimationUtil.describePose(model)}`)
				end
			end)
		end
	end
end

local function takeIdle(unitType: number): Model?
	local bucket = idle[unitType]
	if bucket == nil then
		return nil
	end
	while #bucket > 0 do
		local model = table.remove(bucket) :: Model
		idleTotal = math.max(0, idleTotal - 1)
		pooled[model] = nil
		if model.Parent == poolFolder and pristine[model] ~= nil and hasRoot(model) then
			return model
		end
		if model.Parent == poolFolder then
			discardModel(model)
		else
			originals[model] = nil
			pristine[model] = nil
		end
	end
	return nil
end

local function processFrame()
	local found = Workspace:FindFirstChild("Units")
	if found ~= nil and found:IsA("Folder") then
		units = found
	end
	if units == nil then
		return
	end
	if Diagnostics.Enabled and #jobs > 0 then
		local oldest: number? = nil
		for _, job in jobs do
			if typeof(job.QueuedAt) == "number" and (oldest == nil or job.QueuedAt < oldest) then
				oldest = job.QueuedAt
			end
		end
		if oldest ~= nil then
			Diagnostics.noteQueue(#jobs, os.clock() - oldest)
		end
	end
	local descriptors: { Rules.Job } = {}
	local reserved: { [number]: number } = {}
	for index, job in jobs do
		local available = 0
		if job.Kind == "Spawn" then
			local bucket = idle[job.UnitType]
			available = (if bucket ~= nil then #bucket else 0) - (reserved[job.UnitType] or 0)
		end
		local clone = job.Kind ~= "Spawn" or available <= 0
		if job.Kind == "Spawn" and not clone then
			reserved[job.UnitType] = (reserved[job.UnitType] or 0) + 1
		end
		table.insert(descriptors, { Kind = job.Kind, NeedsClone = clone, Id = index })
	end
	local take, restDescriptors = Rules.planFrame(descriptors, {
		Creates = Config.CreatesPerFrame,
		Reuses = Config.ReusesPerFrame,
	})
	local selected: { any } = {}
	for _, desc in take do
		local index = desc.Id
		if index ~= nil then
			table.insert(selected, jobs[index])
		end
	end
	local deferred: { any } = {}
	for _, desc in restDescriptors do
		local index = desc.Id
		if index ~= nil then
			table.insert(deferred, jobs[index])
		end
	end
	jobs = deferred
	for _, job in selected do
		if job.Kind == "Warm" then
			local model = createModel(job.UnitType)
			if model ~= nil then
				storeIdle(model, job.UnitType)
			elseif (job.Tries or 0) < 300 then
				job.Tries = (job.Tries or 0) + 1
				table.insert(jobs, job)
			end
		else
			local now = Workspace:GetServerTimeNow()
			if Rules.removalTime(removals, job.Id, now, Config.PendingTtl) ~= nil then
				continue
			end
			local reusedModel = takeIdle(job.UnitType)
			local created = reusedModel == nil
			local model = reusedModel
			if model == nil then
				local buildStart = if Diagnostics.Enabled then os.clock() else 0
				model = createModel(job.UnitType)
				if Diagnostics.Enabled and model ~= nil then
					Diagnostics.noteBuild(os.clock() - buildStart)
				end
			end
			if model == nil then
				table.insert(jobs, 1, job)
			else
				show(job, model, created)
			end
		end
	end
end

local function queuePending(id: number, item: Rules.StateItem)
	if pending[id] == nil then
		pending[id] = {}
		table.insert(pendingOrder, id)
		while #pendingOrder > Config.MaxRememberedRemovals do
			local old = table.remove(pendingOrder, 1)
			if old ~= nil then
				pending[old] = nil
			end
		end
	end
	pending[id][item.Name] = item
end

local function dropJob(id: number)
	local kept = {}
	for _, job in jobs do
		if not (job.Kind == "Spawn" and job.Id == id) then
			table.insert(kept, job)
		end
	end
	jobs = kept
end

local function forget(id: number, now: number)
	dropJob(id)
	pending[id] = nil
	local model = shown[id]
	shown[id] = nil
	if model ~= nil then
		releaseModel(model)
	end
	removals = Rules.rememberRemoval(removals, id, now, Config.MaxRememberedRemovals, Config.PendingTtl)
end

local function enqueueSpawn(record: any, sentAt: number)
	local id = record.Id
	if typeof(id) ~= "number" or typeof(record.UnitType) ~= "number" then
		return
	end
	local now = Workspace:GetServerTimeNow()
	if Rules.removalTime(removals, id, now, Config.PendingTtl) ~= nil then
		return
	end
	local job = {
		Kind = "Spawn",
		Id = id,
		UnitType = record.UnitType,
		Position = Vector3.new(record.X or 0, record.Y or 0, record.Z or 0),
		Look = Vector3.new(record.LookX or 0, record.LookY or 0, record.LookZ or -1),
		Scale = if typeof(record.Scale) == "number" then record.Scale else 1,
		Attributes = if typeof(record.Attributes) == "table" then record.Attributes else {},
		SentAt = sentAt,
		QueuedAt = os.clock(),
	}
	for index, existing in jobs do
		if existing.Kind == "Spawn" and existing.Id == id then
			jobs[index] = job
			return
		end
	end
	if shown[id] ~= nil then
		local model = shown[id]
		applyAttributes(model, mergedAttributes(id, job.Attributes))
		place(model, id, job.Position, job.Look, job.Scale)
		return
	end
	table.insert(jobs, job)
end

local function applyMessage(message: any)
	if typeof(message) ~= "table" then
		return
	end
	local sentAt = if typeof(message.SentAt) == "number" then message.SentAt else Workspace:GetServerTimeNow()
	local callbackAt = if Diagnostics.Enabled then Workspace:GetServerTimeNow() else nil
	local started = if Diagnostics.Enabled then os.clock() else 0
	local function finishReceive()
		if not Diagnostics.Enabled then
			return
		end
		local items = if typeof(message.Items) == "table" then #message.Items else 0
		local channel = if message.Action == "Spawn" then "Spawn"
			elseif message.Action == "Despawn" then "Despawn"
			elseif message.Action == "State" then "State"
			else "Clear"
		-- 소환 알림 나이는 noteVisual 한 곳에서만 기록합니다.
		local stamp = if channel == "Spawn" then nil elseif typeof(message.Diagnostic) == "table" then message.Diagnostic else nil
		Diagnostics.noteReceive(channel, stamp, items, os.clock() - started, callbackAt, nil)
	end
	if message.Action == "Clear" then
		releaseAll()
		local warmJobs = {}
		for _, job in jobs do
			if job.Kind == "Warm" then
				table.insert(warmJobs, job)
			end
		end
		jobs = warmJobs
		table.clear(removals)
		table.clear(pending)
		table.clear(pendingOrder)
		finishReceive()
		return
	end
	if message.Action == "Despawn" and typeof(message.Items) == "table" then
		local now = Workspace:GetServerTimeNow()
		for _, id in message.Items do
			if typeof(id) == "number" then
				forget(id, now)
			end
		end
		finishReceive()
		return
	end
	if message.Action == "State" and typeof(message.Items) == "table" then
		for _, item in message.Items do
			if typeof(item) == "table" and typeof(item.Id) == "number" and typeof(item.Name) == "string" then
				local model = shown[item.Id]
				if model ~= nil then
					if item.Clear == true then
						model:SetAttribute(item.Name, nil)
					else
						model:SetAttribute(item.Name, item.Value)
					end
					if item.Name == "IsRaidBoss" then
						if model:GetAttribute("IsRaidBoss") == true then
							CollectionService:AddTag(model, "RaidBoss")
						elseif CollectionService:HasTag(model, "RaidBoss") then
							CollectionService:RemoveTag(model, "RaidBoss")
						end
					end
				else
					queuePending(item.Id, item)
				end
			end
		end
		finishReceive()
		return
	end
	if message.Action == "Spawn" and typeof(message.Items) == "table" then
		if Diagnostics.Enabled then
			local stamp = message.Diagnostic
			local ageAt = if typeof(callbackAt) == "number" then callbackAt else Workspace:GetServerTimeNow()
			Diagnostics.noteVisual({
				NoticeAge = math.max(0, ageAt - sentAt),
				Queue = #jobs,
				Sequence = if typeof(stamp) == "table" then stamp.Sequence else nil,
				Generation = if typeof(stamp) == "table" then stamp.Generation else message.Generation,
			})
		end
		for _, record in message.Items do
			if typeof(record) == "table" then
				enqueueSpawn(record, sentAt)
			end
		end
	end
	finishReceive()
end

local function handle(message: any)
	if typeof(message) ~= "table" or typeof(message.Generation) ~= "number" then
		return
	end
	local action = Rules.generationAction(matchGeneration, message.Generation)
	if matchGeneration < 0 then
		action = "hold"
	end
	if action == "ignore" then
		return
	end
	if action == "hold" then
		table.insert(held, message)
		while #held > 8 do
			table.remove(held, 1)
		end
		return
	end
	applyMessage(message)
end

local function queueWarm(unitType: number)
	if simplified() or warmed[unitType] then
		return
	end
	warmed[unitType] = true
	local have = if idle[unitType] ~= nil then #idle[unitType] else 0
	for _ = 1, math.max(0, Config.WarmPerType - have) do
		table.insert(jobs, { Kind = "Warm", UnitType = unitType })
	end
end

local function refreshWarm()
	table.clear(warmed)
	if simplified() then
		return
	end
	local preload = ReplicatedStorage:FindFirstChild("UnitModelPreload")
	if preload == nil or not preload:IsA("Folder") then
		return
	end
	for _, child in preload:GetChildren() do
		local unitType = tonumber(child.Name)
		if child:IsA("Model") and unitType ~= nil then
			queueWarm(unitType)
		end
	end
end

local function watchPreload(folder: Folder)
	local function consider(child: Instance)
		local unitType = tonumber(child.Name)
		if child:IsA("Model") and unitType ~= nil then
			queueWarm(unitType)
		end
	end
	for _, child in folder:GetChildren() do
		consider(child)
	end
	folder.ChildAdded:Connect(consider)
end

function UnitVisualController.init()
	if started or Config.Mode ~= "ClientVisual" then
		return
	end
	started = true
	Diagnostics.init()
	RunService.Heartbeat:Connect(processFrame)
	task.spawn(function()
		local combat = ReplicatedStorage:WaitForChild("CombatRemotes", 30)
		if combat == nil then
			return
		end
		local event = combat:WaitForChild(Config.RemoteName, 30)
		if event == nil or not event:IsA("RemoteEvent") then
			return
		end
		event.OnClientEvent:Connect(handle)
		local motion = combat:WaitForChild("UnitMotionControl", 30)
		if motion ~= nil and motion:IsA("RemoteEvent") then
			motion.OnClientEvent:Connect(function(action, epoch, ids)
				if action == "Remove" and typeof(ids) == "table" then
					local now = Workspace:GetServerTimeNow()
					for _, id in ids do
						if typeof(id) == "number" then
							forget(id, now)
						end
					end
				elseif action == "Reset" and typeof(epoch) == "number" then
					for _, model in shown do
						model:SetAttribute("MotionEpoch", epoch)
					end
				end
			end)
		end
		event:FireServer("Snapshot")
	end)
	task.spawn(function()
		local preload = ReplicatedStorage:WaitForChild("UnitModelPreload", 30)
		if preload ~= nil and preload:IsA("Folder") then
			watchPreload(preload)
		end
	end)
	task.spawn(function()
		local match = ReplicatedStorage:WaitForChild("MatchState", 30)
		if match == nil then
			return
		end
		local function syncGeneration()
			local value = match:GetAttribute("MatchGeneration")
			local generation = if typeof(value) == "number" then value else 0
			if generation == matchGeneration then
				return
			end
			matchGeneration = generation
			releaseAll()
			table.clear(jobs)
			table.clear(removals)
			table.clear(pending)
			table.clear(pendingOrder)
			local keep = {}
			for _, message in held do
				local action = Rules.generationAction(generation, message.Generation)
				if action == "accept" then
					applyMessage(message)
				elseif action == "hold" then
					table.insert(keep, message)
				end
			end
			held = keep
			refreshWarm()
			local combat = ReplicatedStorage:FindFirstChild("CombatRemotes")
			local event = if combat ~= nil then combat:FindFirstChild(Config.RemoteName) else nil
			if event ~= nil and event:IsA("RemoteEvent") then
				event:FireServer("Snapshot")
			end
		end
		match:GetAttributeChangedSignal("MatchGeneration"):Connect(syncGeneration)
		syncGeneration()
	end)
end

return UnitVisualController
