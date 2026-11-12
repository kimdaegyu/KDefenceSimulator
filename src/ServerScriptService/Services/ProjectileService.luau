--!strict
--[[
	ProjectileService
	역할: 서버 투사체 판정. 물리 Part 를 만들지 않고 ImpactTime 큐만 관리합니다.
	      시각은 ProjectileRemote 로 클라이언트에만 전달합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local ProjectileEnums = require(Shared:WaitForChild("ProjectileEnums"))
local ProjectileData = require(Data:WaitForChild("ProjectileData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local ProjectileRemote = require(Util:WaitForChild("ProjectileRemote"))
local UnitModelBuilder = require(Util:WaitForChild("UnitModelBuilder"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local StatusEffectService = require(Services:WaitForChild("StatusEffectService"))
local ElementService = require(Services:WaitForChild("ElementService"))

export type FireResult = {
	InstanceId: string,
	ProjectileId: string,
	StartPosition: Vector3,
	TargetPosition: Vector3,
	Speed: number,
	Distance: number,
	FlightTime: number,
	ImpactTime: number,
}

export type ImpactContext = {
	ElementType: Enums.ElementType,
	VisualElementType: Enums.ElementType,
	InstanceId: string,
	OwnerId: number,
	OwnerTeam: Enums.TeamType,
	TargetId: number?,
	Position: Vector3,
	Damage: number,
	DamageType: Enums.DamageType,
	SplashRange: number,
	AttackType: Enums.AttackType,
	StatusEffectId: string?,
	ImpactMode: ProjectileEnums.ProjectileImpactMode,
	ElementPower: number,
	OwnerPosition: Vector3,
	OwnerMoveType: Enums.MoveType?,
	OwnerRangeType: Enums.RangeType?,
}

type ActiveImpact = {
	ElementType: Enums.ElementType,
	VisualElementType: Enums.ElementType,
	InstanceId: string,
	ImpactTime: number,
	OwnerId: number,
	OwnerTeam: Enums.TeamType,
	TargetId: number?,
	TargetPosition: Vector3,
	Damage: number,
	DamageType: Enums.DamageType,
	SplashRange: number,
	AttackType: Enums.AttackType,
	StatusEffectId: string?,
	ImpactMode: ProjectileEnums.ProjectileImpactMode,
	MoveType: ProjectileEnums.ProjectileMoveType,
	ElementPower: number,
	OwnerPosition: Vector3,
	OwnerMoveType: Enums.MoveType?,
	OwnerRangeType: Enums.RangeType?,
	Cancelled: boolean,
}

local ProjectileService = {}

local TARGET_ATTACHMENT_NAME = "ProjectileTarget"
local DEFAULT_PROJECTILE_KEY = "Arrow_Normal"

local nextInstanceId = 0
local impactHeap: { ActiveImpact } = {}
local heartbeatConnection: RBXScriptConnection? = nil
local isEnabled = false
local warnedKeys: { [string]: boolean } = {}
local serverPartWatchFolder: Folder? = nil

local damageApplier: ((ImpactContext) -> ())? = nil

local function warnOnce(key: string, message: string)
	if warnedKeys[key] then
		return
	end
	warnedKeys[key] = true
	warn(message)
end

local function heapSwap(i: number, j: number)
	impactHeap[i], impactHeap[j] = impactHeap[j], impactHeap[i]
end

local function siftUp(index: number)
	local i = index
	while i > 1 do
		local parent = math.floor(i / 2)
		if impactHeap[parent].ImpactTime <= impactHeap[i].ImpactTime then
			break
		end
		heapSwap(i, parent)
		i = parent
	end
end

local function siftDown(index: number)
	local i = index
	local count = #impactHeap
	while true do
		local left = i * 2
		local right = left + 1
		local smallest = i
		if left <= count and impactHeap[left].ImpactTime < impactHeap[smallest].ImpactTime then
			smallest = left
		end
		if right <= count and impactHeap[right].ImpactTime < impactHeap[smallest].ImpactTime then
			smallest = right
		end
		if smallest == i then
			break
		end
		heapSwap(i, smallest)
		i = smallest
	end
end

local function heapPush(item: ActiveImpact)
	table.insert(impactHeap, item)
	siftUp(#impactHeap)
end

local function heapPop(): ActiveImpact?
	local count = #impactHeap
	if count == 0 then
		return nil
	end

	local top = impactHeap[1]
	impactHeap[1] = impactHeap[count]
	impactHeap[count] = nil
	if count > 1 then
		siftDown(1)
	end
	return top
end

local function findNamedAttachment(model: Model?, name: string): Attachment?
	if model == nil then
		return nil
	end

	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Attachment") and descendant.Name == name then
			return descendant
		end
	end

	return nil
end

local function findNamedBasePart(model: Model?, name: string): BasePart?
	if model == nil then
		return nil
	end

	local named = model:FindFirstChild(name, true)
	if named ~= nil and named:IsA("BasePart") then
		return named
	end

	return nil
end

local function authoritativePoint(model: Model?, point: Vector3): Vector3
	if model ~= nil then
		local id = model:GetAttribute("MotionId")
		local unit = if typeof(id) == "number" then UnitManager.getUnit(id) else nil
		if unit ~= nil then return UnitManager.modelPointToWorld(unit, point) end
	end
	return point
end

function ProjectileService.resolveStartPosition(
	model: Model?,
	fallback: Vector3,
	preferredAttachmentName: string?,
	unitType: number
): Vector3
	if model ~= nil then
		local fromSpawn = UnitModelBuilder.getProjectileSpawnWorldPosition(model, preferredAttachmentName)
		if fromSpawn ~= nil then
			return authoritativePoint(model, fromSpawn)
		end
		if preferredAttachmentName ~= nil and preferredAttachmentName ~= "" then
			warnOnce(
				`spawn:{unitType}:{preferredAttachmentName}`,
				`[ProjectileService] UnitType {unitType} 에 '{preferredAttachmentName}' 가 없습니다. Head.ProjectileOrigin / fallback 을 사용합니다.`
			)
		end
	end

	local rightHand = findNamedBasePart(model, "RightHand")
	if rightHand ~= nil then
		return authoritativePoint(model, rightHand.Position)
	end

	local root = findNamedBasePart(model, "HumanoidRootPart")
	if root ~= nil then
		return authoritativePoint(model, root.Position)
	end

	return fallback
end

function ProjectileService.resolveTargetPosition(model: Model?, fallback: Vector3): Vector3
	local upperTorso = findNamedBasePart(model, "UpperTorso")
	if upperTorso ~= nil then
		return authoritativePoint(model, upperTorso.Position)
	end

	local torso = findNamedBasePart(model, "Torso")
	if torso ~= nil then
		return authoritativePoint(model, torso.Position)
	end

	local attachment = findNamedAttachment(model, TARGET_ATTACHMENT_NAME)
	if attachment ~= nil then
		return authoritativePoint(model, attachment.WorldCFrame.Position)
	end

	local head = findNamedBasePart(model, "Head")
	if head ~= nil then
		return authoritativePoint(model, head.Position - head.CFrame.UpVector * (head.Size.Y * 0.5 + 0.4))
	end

	local root = findNamedBasePart(model, "HumanoidRootPart")
	if root ~= nil then
		return authoritativePoint(model, root.Position + root.CFrame.UpVector * math.max(root.Size.Y * 0.35, 0.6))
	end

	return fallback
end

local function resolveProjectileKey(stats: UnitData.UnitStats, unitType: number): string?
	if stats.RangeType == Enums.RangeType.Melee then
		return nil
	end

	if stats.ProjectileID ~= nil then
		local fromId = ProjectileData.getById(stats.ProjectileID)
		if fromId ~= nil then
			return fromId.Key
		end
		warnOnce(
			`unknownId:{stats.ProjectileID}`,
			`[ProjectileService] UnitType {unitType} ProjectileID={stats.ProjectileID} 는 ProjectileDataSheet.Id 에 없습니다.`
		)
	end

	return DEFAULT_PROJECTILE_KEY
end

local function resolveSpeed(projectileStats: ProjectileData.ProjectileStats): number
	if projectileStats.Speed > 0 then
		return projectileStats.Speed
	end
	return IngameConstants.Projectile.FallbackSpeed
end

local function raycastOnce(origin: Vector3, goal: Vector3, ignoreModel: Model?): Vector3
	local delta = goal - origin
	if delta.Magnitude < 1e-4 then
		return goal
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	-- 유닛 명중은 서버 전투 좌표로 판정합니다. 정지된 복제 모델은 지형 Raycast에서 제외합니다.
	local exclusions: { Instance } = {}
	if ignoreModel ~= nil then table.insert(exclusions, ignoreModel) end
	local units = Workspace:FindFirstChild("Units")
	if units ~= nil then table.insert(exclusions, units) end
	params.FilterDescendantsInstances = exclusions

	local result = Workspace:Raycast(origin, delta, params)
	if result ~= nil then
		return result.Position
	end

	return goal
end

local function allocateInstanceId(): string
	nextInstanceId += 1
	return `proj_{nextInstanceId}`
end

local function enqueueImpact(impact: ActiveImpact)
	heapPush(impact)
end

local function resolveImpact(impact: ActiveImpact)
	if impact.Cancelled then
		return
	end

	local applier = damageApplier
	if applier == nil then
		return
	end

	local target = if impact.TargetId ~= nil then UnitManager.getUnit(impact.TargetId) else nil
	if impact.TargetId ~= nil then
		if target == nil or target.Health <= 0 or target.State == Enums.UnitState.Dead then
			return
		end
	end

	local position = impact.TargetPosition
	if impact.MoveType == ProjectileEnums.MoveType.Arc and impact.ImpactMode == ProjectileEnums.ImpactMode.Target and target ~= nil then
		local fallback = target.Position + Vector3.new(0, IngameConstants.Projectile.TargetHeightOffset, 0)
		position = ProjectileService.resolveTargetPosition(target.Model, fallback)
	end

	applier({
		ElementType = impact.ElementType,
		VisualElementType = impact.VisualElementType,
		InstanceId = impact.InstanceId,
		OwnerId = impact.OwnerId,
		OwnerTeam = impact.OwnerTeam,
		TargetId = impact.TargetId,
		Position = position,
		Damage = impact.Damage,
		DamageType = impact.DamageType,
		SplashRange = impact.SplashRange,
		AttackType = impact.AttackType,
		StatusEffectId = impact.StatusEffectId,
		ImpactMode = impact.ImpactMode,
		ElementPower = impact.ElementPower,
		OwnerPosition = impact.OwnerPosition,
		OwnerMoveType = impact.OwnerMoveType,
		OwnerRangeType = impact.OwnerRangeType,
	})
end

local function processDueImpacts()
	local now = Workspace:GetServerTimeNow()
	while #impactHeap > 0 do
		local nextImpact = impactHeap[1]
		if nextImpact.ImpactTime > now then
			break
		end
		heapPop()
		resolveImpact(nextImpact)
	end
end

local function isPresentationPaused(): boolean
	local state = ReplicatedStorage:FindFirstChild("MatchState")
	return state ~= nil and state:GetAttribute("PresentationPaused") == true
end

local function onHeartbeat()
	if not isEnabled or isPresentationPaused() then
		return
	end
	debug.profilebegin("Combat.ProjectileImpacts")
	processDueImpacts()
	debug.profileend()
	StatusEffectService.step()
end

function ProjectileService.shiftImpactTimes(seconds: number)
	if seconds == 0 then
		return
	end
	for _, impact in impactHeap do
		impact.ImpactTime += seconds
	end
end

function ProjectileService.setDamageApplier(applier: (ImpactContext) -> ())
	damageApplier = applier
end

function ProjectileService.init()
	ProjectileRemote.getOrCreate()
	StatusEffectService.init()
	table.clear(impactHeap)
	table.clear(warnedKeys)
	nextInstanceId = 0
	isEnabled = false

	if serverPartWatchFolder == nil then
		local existing = Workspace:FindFirstChild("ServerProjectiles")
		if existing ~= nil and existing:IsA("Folder") then
			serverPartWatchFolder = existing
		end
	end
end

function ProjectileService.hasHeartbeat(): boolean
	return heartbeatConnection ~= nil
end

function ProjectileService.start()
	isEnabled = true
	if heartbeatConnection == nil then
		heartbeatConnection = RunService.Heartbeat:Connect(onHeartbeat)
	end
end

function ProjectileService.stop()
	isEnabled = false
	if heartbeatConnection ~= nil then
		heartbeatConnection:Disconnect()
		heartbeatConnection = nil
	end
	ProjectileService.clear()
end

function ProjectileService.clear()
	table.clear(impactHeap)
	ProjectileRemote.fireAllClients({ Action = "Clear" })
end

function ProjectileService.getActiveCount(): number
	return #impactHeap
end

function ProjectileService.hasServerProjectileParts(): boolean
	local folder = serverPartWatchFolder
	if folder ~= nil then
		return #folder:GetChildren() > 0
	end
	return Workspace:FindFirstChild("ServerProjectiles") ~= nil
end

function ProjectileService.Fire(
	attacker: UnitManager.SpawnedUnit,
	target: UnitManager.SpawnedUnit,
	stats: UnitData.UnitStats
): FireResult?
	if attacker.TeamType == nil then
		return nil
	end
	if stats.RangeType == Enums.RangeType.Melee then
		return nil
	end

	local projectileKey = resolveProjectileKey(stats, attacker.UnitType)
	if projectileKey == nil then
		warnOnce(`missingKey:{attacker.UnitType}`, `[ProjectileService] UnitType {attacker.UnitType} 에 ProjectileId 가 없습니다.`)
		return nil
	end

	local attackDamage = ElementService.resolveAttackDamage(attacker.Id, attacker.Damage)
	local projectileStats = ProjectileData.getByKey(projectileKey)
	if projectileStats == nil then
		warnOnce(`unknown:{projectileKey}`, `[ProjectileService] 존재하지 않는 ProjectileId '{projectileKey}'. 즉시 판정합니다.`)
		local fallbackNow = Workspace:GetServerTimeNow()
		enqueueImpact({
			ElementType = stats.ElementType,
			VisualElementType = stats.ElementType,
			InstanceId = allocateInstanceId(),
			ImpactTime = fallbackNow,
			OwnerId = attacker.Id,
			OwnerTeam = attacker.TeamType,
			TargetId = target.Id,
			TargetPosition = target.Position,
			Damage = attackDamage,
			DamageType = stats.DamageType,
			SplashRange = stats.ProjectileDamageRange,
			AttackType = stats.AttackType,
			StatusEffectId = stats.StatusEffectId,
			ImpactMode = ProjectileEnums.ImpactMode.Target,
			MoveType = ProjectileEnums.MoveType.Linear,
			ElementPower = attacker.ElementPower,
			OwnerPosition = attacker.Position,
			OwnerMoveType = attacker.MoveType or stats.MoveType,
			OwnerRangeType = stats.RangeType,
			Cancelled = false,
		})
		return nil
	end

	local fallbackStart = attacker.Position + Vector3.new(0, IngameConstants.Projectile.TargetHeightOffset, 0)
	local fallbackTarget = target.Position + Vector3.new(0, IngameConstants.Projectile.TargetHeightOffset, 0)
	local preferredSpawn = stats.ProjectileSpawnAttachment
	if attacker.Model ~= nil then
		local fromModel = attacker.Model:GetAttribute("ProjectileSpawnAttachment")
		if typeof(fromModel) == "string" and fromModel ~= "" then
			preferredSpawn = fromModel
		end
	end
	local startPosition = ProjectileService.resolveStartPosition(
		attacker.Model,
		fallbackStart,
		preferredSpawn,
		attacker.UnitType
	)
	local targetPosition = ProjectileService.resolveTargetPosition(target.Model, fallbackTarget)
	if target.MoveType ~= Enums.MoveType.Fly then
		local flyHeight = IngameConstants.Fly.Height
		if math.abs(targetPosition.Y - flyHeight) <= 0.25 then
			local groundY = target.Position.Y
			if target.Model ~= nil then
				local modelY = target.Model:GetPivot().Position.Y
				if math.abs(modelY - flyHeight) > 0.25 then
					groundY = modelY
				end
			end
			targetPosition = Vector3.new(targetPosition.X, groundY, targetPosition.Z)
		end
	end

	if projectileStats.ImpactMode == ProjectileEnums.ImpactMode.Raycast then
		targetPosition = raycastOnce(startPosition, targetPosition, attacker.Model)
	end

	local speed = resolveSpeed(projectileStats)
	if speed <= 0 then
		speed = IngameConstants.Projectile.FallbackSpeed
		warnOnce(`speed:{projectileKey}`, `[ProjectileService] Speed <= 0 이라 FallbackSpeed 를 사용합니다. ({projectileKey})`)
	end

	local distance = (targetPosition - startPosition).Magnitude
	local flightTime = if distance > 0 then distance / speed else IngameConstants.Projectile.MinFlightTime
	flightTime = math.clamp(flightTime, IngameConstants.Projectile.MinFlightTime, projectileStats.MaxLifeTime)
	local launchTime = Workspace:GetServerTimeNow()
	local impactTime = launchTime + flightTime
	local instanceId = allocateInstanceId()

	enqueueImpact({
		ElementType = stats.ElementType,
		VisualElementType = stats.ElementType,
		InstanceId = instanceId,
		ImpactTime = impactTime,
		OwnerId = attacker.Id,
		OwnerTeam = attacker.TeamType,
		TargetId = target.Id,
		TargetPosition = targetPosition,
		Damage = attackDamage,
		DamageType = stats.DamageType,
		SplashRange = stats.ProjectileDamageRange,
		AttackType = stats.AttackType,
		StatusEffectId = stats.StatusEffectId,
		ImpactMode = projectileStats.ImpactMode,
		MoveType = projectileStats.MoveType,
		ElementPower = attacker.ElementPower,
		OwnerPosition = attacker.Position,
		OwnerMoveType = attacker.MoveType or stats.MoveType,
		OwnerRangeType = stats.RangeType,
		Cancelled = false,
	})

	ProjectileRemote.fireAllClients({
		Action = "Spawn",
		ElementType = stats.ElementType,
		ProjectileId = projectileKey,
		InstanceId = instanceId,
		AttackerNetId = attacker.Id,
		AttackerUnitType = attacker.UnitType,
		TargetNetId = target.Id,
		StartPosition = startPosition,
		LaunchServerTime = launchTime,
		FlightTime = flightTime,
		FallbackTargetPosition = targetPosition,
		Scale = math.max(0.01, projectileStats.Scale),
	})

	return {
		InstanceId = instanceId,
		ProjectileId = projectileKey,
		StartPosition = startPosition,
		TargetPosition = targetPosition,
		Speed = speed,
		Distance = distance,
		FlightTime = flightTime,
		ImpactTime = impactTime,
	}
end

function ProjectileService.DebugFire(params: {
	Attacker: UnitManager.SpawnedUnit,
	Target: UnitManager.SpawnedUnit,
	ProjectileKey: string,
	DamageType: Enums.DamageType?,
	SplashRange: number?,
	StatusEffectId: string?,
}): FireResult?
	local attacker = params.Attacker
	if attacker.TeamType == nil then
		return nil
	end

	local stats = UnitData.getUnit(attacker.UnitType)
	if stats == nil then
		return nil
	end

	local overridden: UnitData.UnitStats = table.clone(stats) :: any
	local debugStats = ProjectileData.getByKey(params.ProjectileKey)
	overridden.ProjectileID = if debugStats ~= nil then debugStats.Id else nil
	overridden.RangeType = Enums.RangeType.Ranged
	if params.DamageType ~= nil then
		overridden.DamageType = params.DamageType
	end
	if params.SplashRange ~= nil then
		overridden.ProjectileDamageRange = params.SplashRange
	end
	if params.StatusEffectId ~= nil then
		overridden.StatusEffectId = params.StatusEffectId
	end

	return ProjectileService.Fire(attacker, params.Target, overridden)
end

return ProjectileService
