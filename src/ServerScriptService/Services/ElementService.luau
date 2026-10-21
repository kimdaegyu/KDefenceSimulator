--!strict
--[[
	ElementService
	역할: 서버 권한 속성 전투. 상성 배율, Fire 지연 피해, Slow/Wither,
	      Hard CC, Light 힐, Dark 중첩을 중앙 틱에서 처리합니다.

	Unit 마다 Heartbeat 를 만들지 않습니다.
	스탯은 Base 를 직접 고치지 않고 AuraService 재계산에 배율을 곱합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Enums = require(Shared:WaitForChild("Enums"))
local ConstData = require(Data:WaitForChild("ConstData"))
local UnitModelData = require(Data:WaitForChild("UnitModelData"))
local ElementRules = require(Util:WaitForChild("ElementRules"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local StatusEffectService = require(Services:WaitForChild("StatusEffectService"))
local TargetingService = require(Services:WaitForChild("TargetingService"))

export type DamageKind = ElementRules.DamageKind

export type DamageEvent = {
	Target: UnitManager.SpawnedUnit,
	AttackerId: number,
	AttackerElement: Enums.ElementType,
	TargetElement: Enums.ElementType,
	ElementPower: number,
	DirectDamage: number,
	DidDealDamage: boolean,
	CanTriggerElement: boolean,
	TargetAlive: boolean,
	Origin: Vector3?,
	Facing: Vector3?,
	AttackerTeam: Enums.TeamType?,
}

export type FireDamageHandler = (targetId: number, amount: number, sourceUnitId: number) -> ()

local CONST_IDS = {
	FireDelay = "ElementFireDelay",
	FireMaxStack = "ElementFireMaxStack",
	WaterDuration = "ElementWaterDuration",
	NatureDuration = "ElementNatureDuration",
	EarthKnockbackDuration = "ElementEarthKnockbackDuration",
	DarkMaxStack = "ElementDarkMaxStack",
	HardCCImmunityDuration = "ElementHardCCImmunityDuration",
	AdvantageDamageRate = "ElementAdvantageDamageRate",
	LightDarkDamageRate = "ElementLightDarkDamageRate",
}

local VFX_LIGHTNING = "ElementLightning"
local VFX_EARTH = "ElementEarth"
local VISUAL_FLUSH_INTERVAL = 0.1
local ATTR_FIRE = "ElementFireStacks"
local ATTR_DARK = "ElementDarkStacks"
local ATTR_WATER = "ElementWaterUntil"
local ATTR_NATURE = "ElementNatureUntil"

local ElementService = {}

local config: ElementRules.ElementConfig? = nil
local states: { [number]: ElementRules.StatusState } = {}
local fireDamageHandler: FireDamageHandler? = nil
local auraService: any = nil

local healPool: { ElementRules.HealCandidate } = {}
local healList: { ElementRules.HealCandidate } = {}
local towerPool: { ElementRules.TowerPoint } = {}

type VisualSnapshot = { Fire: number, Dark: number, WaterUntil: number, NatureUntil: number }
local visualDirty: { [number]: boolean } = {}
local visualPublished: { [number]: VisualSnapshot } = {}
local lastVisualFlush = 0

local function readConfig(): ElementRules.ElementConfig
	local function must(id: string): number
		local value = ConstData.getNumber(id)
		if value == nil then
			error(`[ElementService] Const.xlsx 에 Number '{id}' 가 없습니다.`)
		end
		return value
	end

	return {
		FireDelay = must(CONST_IDS.FireDelay),
		FireMaxStack = must(CONST_IDS.FireMaxStack),
		WaterDuration = must(CONST_IDS.WaterDuration),
		NatureDuration = must(CONST_IDS.NatureDuration),
		EarthKnockbackDuration = must(CONST_IDS.EarthKnockbackDuration),
		DarkMaxStack = must(CONST_IDS.DarkMaxStack),
		HardCCImmunityDuration = must(CONST_IDS.HardCCImmunityDuration),
		AdvantageDamageRate = must(CONST_IDS.AdvantageDamageRate),
		LightDarkDamageRate = must(CONST_IDS.LightDarkDamageRate),
	}
end

local function getConfig(): ElementRules.ElementConfig
	if config == nil then
		config = readConfig()
	end
	return config
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function ensureState(unitId: number): ElementRules.StatusState
	local existing = states[unitId]
	if existing ~= nil then
		return existing
	end

	local created = ElementRules.newStatus()
	states[unitId] = created
	return created
end

local function releaseIfIdle(unitId: number, now: number)
	local state = states[unitId]
	if state == nil or not ElementRules.isStatusIdle(state, now) then
		return
	end
	states[unitId] = nil
end

local function readVisual(unitId: number, now: number): VisualSnapshot
	local state = states[unitId]
	local fire = 0
	local dark = 0
	local waterUntil = 0
	local natureUntil = 0
	if state ~= nil then
		fire = #state.FireStacks
		dark = state.DarkStack
		local slow = state.Slow
		if slow ~= nil and slow.Value > 0 and slow.ExpireTime > now then
			waterUntil = slow.ExpireTime
		end
		local wither = state.Wither
		if wither ~= nil and wither.Value > 0 and wither.ExpireTime > now then
			natureUntil = wither.ExpireTime
		end
	end
	return { Fire = fire, Dark = dark, WaterUntil = waterUntil, NatureUntil = natureUntil }
end

local function writeVisualAttribute(model: Model, name: string, value: number)
	if model:GetAttribute(name) == value then
		return
	end
	model:SetAttribute(name, value)
end

local function writeVisual(model: Model, snapshot: VisualSnapshot)
	writeVisualAttribute(model, ATTR_FIRE, snapshot.Fire)
	writeVisualAttribute(model, ATTR_DARK, snapshot.Dark)
	writeVisualAttribute(model, ATTR_WATER, snapshot.WaterUntil)
	writeVisualAttribute(model, ATTR_NATURE, snapshot.NatureUntil)
end

local function modelForVisual(unitId: number): Model?
	local unit = UnitManager.getUnit(unitId)
	if unit == nil or unit.Model == nil or unit.Health <= 0 or unit.State == Enums.UnitState.Dead then
		return nil
	end
	if unit.Model:GetAttribute("InstanceId") ~= unitId then
		return nil
	end
	return unit.Model
end

local function publishVisual(unitId: number, now: number, force: boolean)
	local snapshot = readVisual(unitId, now)
	local previous = visualPublished[unitId]
	local unchanged = previous ~= nil
		and previous.Fire == snapshot.Fire
		and previous.Dark == snapshot.Dark
		and previous.WaterUntil == snapshot.WaterUntil
		and previous.NatureUntil == snapshot.NatureUntil
	if unchanged and not force then
		visualDirty[unitId] = nil
		return
	end
	local model = modelForVisual(unitId)
	if model == nil then
		return
	end
	writeVisual(model, snapshot)
	visualPublished[unitId] = snapshot
	visualDirty[unitId] = nil
end

local function clearVisual(unitId: number)
	visualDirty[unitId] = nil
	visualPublished[unitId] = nil
	local zeros = { Fire = 0, Dark = 0, WaterUntil = 0, NatureUntil = 0 }
	local unit = UnitManager.getUnit(unitId)
	if unit ~= nil and unit.Model ~= nil then
		writeVisual(unit.Model, zeros)
		return
	end
	local units = workspace:FindFirstChild("Units")
	local model = if units ~= nil then units:FindFirstChild(tostring(unitId)) else nil
	if model ~= nil and model:IsA("Model") then
		writeVisual(model, zeros)
	end
end

local function markVisualDirty(unitId: number)
	visualDirty[unitId] = true
end

local function flushVisuals(now: number, forceAll: boolean)
	if forceAll then
		for unitId in states do
			visualDirty[unitId] = true
		end
	end
	local pending: { number } = {}
	for unitId in visualDirty do
		table.insert(pending, unitId)
	end
	for _, unitId in pending do
		local unit = UnitManager.getUnit(unitId)
		if unit == nil or unit.Health <= 0 or unit.State == Enums.UnitState.Dead then
			clearVisual(unitId)
		else
			publishVisual(unitId, now, false)
		end
	end
end

function ElementService.clearUnit(unitId: number)
	states[unitId] = nil
	clearVisual(unitId)
end

function ElementService.clearAll()
	for unitId, state in states do
		if state.ActiveHardCC ~= nil then
			local unit = UnitManager.getUnit(unitId)
			if unit ~= nil and unit.State == Enums.UnitState.Stunned then
				UnitManager.setState(unit, Enums.UnitState.Idle)
			end
		end
		clearVisual(unitId)
	end
	table.clear(states)
	table.clear(visualDirty)
	table.clear(visualPublished)
	lastVisualFlush = 0
end

function ElementService.init()
	config = readConfig()
end

function ElementService.setFireDamageHandler(handler: FireDamageHandler)
	fireDamageHandler = handler
end

function ElementService.GetElementDamageMultiplier(attackerElement: Enums.ElementType, targetElement: Enums.ElementType): number
	local current = getConfig()
	return ElementRules.GetElementDamageMultiplier(
		attackerElement,
		targetElement,
		current.AdvantageDamageRate,
		current.LightDarkDamageRate
	)
end

function ElementService.resolveAttackDamage(unitId: number, buffedDamage: number): number
	local state = states[unitId]
	if state == nil then
		return math.max(0, math.ceil(buffedDamage))
	end
	local wither = state.Wither
	if wither == nil or wither.ExpireTime <= serverNow() or wither.Value <= 0 then
		return math.max(0, math.ceil(buffedDamage))
	end
	return ElementRules.applyPercentReduction(buffedDamage, wither.Value)
end

function ElementService.getStatMultipliers(unitId: number): (number, number, number)
	local state = states[unitId]
	if state == nil then
		return 1, 1, 1
	end

	local darkPercent = 0
	local unit = UnitManager.getUnit(unitId)
	if unit ~= nil and unit.ElementType == Enums.ElementTypes.Dark then
		darkPercent = unit.ElementPower
	end
	return ElementRules.getStatMultipliers(state, serverNow(), darkPercent)
end

local function requestStatRefresh(unit: UnitManager.SpawnedUnit)
	if auraService == nil then
		local moduleScript = Services:FindFirstChild("AuraService")
		if moduleScript ~= nil and moduleScript:IsA("ModuleScript") then
			auraService = require(moduleScript)
		end
	end
	if auraService ~= nil and auraService.refreshUnit ~= nil then
		auraService.refreshUnit(unit)
	end
end

local function isSummonedUnit(unit: UnitManager.SpawnedUnit): boolean
	local moveType = unit.MoveType
	return moveType == Enums.MoveType.Walk
		or moveType == Enums.MoveType.Fly
		or moveType == Enums.MoveType.Fire
		or moveType == Enums.MoveType.Collision
end

local function isTower(unit: UnitManager.SpawnedUnit): boolean
	local moveType = unit.MoveType
	return moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix
end

local function canDisplace(unit: UnitManager.SpawnedUnit): boolean
	return isSummonedUnit(unit)
end

local function modelScale(unitType: number): number?
	local modelStats = UnitModelData.getModel(unitType)
	if modelStats == nil then
		return nil
	end
	local scale = modelStats.Scale
	if scale ~= scale or scale <= 0 or scale == math.huge then
		return nil
	end
	return scale
end

local function lockHardCC(unit: UnitManager.SpawnedUnit)
	TargetingService.clearTarget(unit.Id)
	unit.TargetId = nil
	unit.AttackElapsed = 0
	unit.DamageAppliedThisSwing = false
	unit.AttackTargetId = nil
	UnitManager.setState(unit, Enums.UnitState.Stunned)
end

local function showTimedVFX(targetId: number, effectId: string, attackerId: number, element: Enums.ElementType, duration: number)
	if duration <= 0 then
		return
	end
	StatusEffectService.applyTimed(targetId, effectId, attackerId, element, duration, effectId)
end

local function healAllies(amount: number, attackerTeam: Enums.TeamType?)
	if amount <= 0 or attackerTeam == nil then
		return
	end

	local towerCount = 0
	for _, unit in UnitManager.AliveUnits do
		if unit.Health <= 0 or unit.State == Enums.UnitState.Dead or unit.TeamType == nil then
			continue
		end
		if isTower(unit) and TargetingService.isHostile(attackerTeam, unit.TeamType) then
			towerCount += 1
			local point = towerPool[towerCount]
			if point == nil then
				point = { X = 0, Z = 0 }
				towerPool[towerCount] = point
			end
			point.X = unit.Position.X
			point.Z = unit.Position.Z
		end
	end
	if towerCount == 0 then
		return
	end

	local candidateCount = 0
	for _, unit in UnitManager.AliveUnits do
		candidateCount += 1
		local candidate = healPool[candidateCount]
		if candidate == nil then
			candidate = {
				Id = 0,
				Health = 0,
				MaxHealth = 0,
				X = 0,
				Z = 0,
				IsSummon = false,
				Alive = false,
			}
			healPool[candidateCount] = candidate
		end
		local sameTeam = unit.TeamType == attackerTeam
		candidate.Id = unit.Id
		candidate.Health = unit.Health
		candidate.MaxHealth = unit.MaxHealth
		candidate.X = unit.Position.X
		candidate.Z = unit.Position.Z
		candidate.IsSummon = sameTeam and isSummonedUnit(unit)
		candidate.Alive = sameTeam and unit.Health > 0 and unit.State ~= Enums.UnitState.Dead
	end

	table.clear(healList)
	for index = 1, candidateCount do
		healList[index] = healPool[index]
	end
	local towers: { ElementRules.TowerPoint } = {}
	for index = 1, towerCount do
		towers[index] = towerPool[index]
	end

	local healTargetId = ElementRules.pickHealTarget(healList, towers)
	if healTargetId == nil then
		return
	end

	local healTarget = UnitManager.getUnit(healTargetId)
	if healTarget == nil or healTarget.Health <= 0 or healTarget.Health >= healTarget.MaxHealth then
		return
	end

	healTarget.Health = ElementRules.applyHeal(healTarget.Health, healTarget.MaxHealth, amount)
	UnitManager.syncModelHealth(healTarget)
end

local function grantDarkStacks(targetState: ElementRules.StatusState)
	local current = getConfig()
	local contributorIds = ElementRules.collectContributorIds(targetState)
	for _, sourceId in contributorIds do
		local source = UnitManager.getUnit(sourceId)
		if source == nil or source.Health <= 0 or source.State == Enums.UnitState.Dead then
			continue
		end
		if source.ElementType ~= Enums.ElementTypes.Dark then
			continue
		end

		local darkState = ensureState(source.Id)
		local updated = ElementRules.addDarkStack(darkState.DarkStack, current.DarkMaxStack)
		if updated ~= darkState.DarkStack then
			darkState.DarkStack = updated
			requestStatRefresh(source)
			markVisualDirty(source.Id)
		end
	end
end

function ElementService.handleDamageResolved(event: DamageEvent)
	local now = serverNow()
	local target = event.Target
	local attacker = UnitManager.getUnit(event.AttackerId)
	local state = ensureState(target.Id)
	local origin = event.Origin or target.Position
	local facing = event.Facing or Vector3.new(0, 0, -1)
	local result = ElementRules.applyHitEffects(state, {
		Now = now,
		CanTriggerElement = event.CanTriggerElement,
		DidDealDamage = event.DidDealDamage,
		TargetAlive = event.TargetAlive,
		DirectDamage = event.DirectDamage,
		AttackerId = event.AttackerId,
		AttackerElement = event.AttackerElement,
		TargetElement = event.TargetElement,
		ElementPower = event.ElementPower,
		AttackerX = origin.X,
		AttackerZ = origin.Z,
		TargetX = target.Position.X,
		TargetY = target.Position.Y,
		TargetZ = target.Position.Z,
		FallbackDirX = facing.X,
		FallbackDirZ = facing.Z,
		CanDisplace = canDisplace(target),
		AttackerScale = if attacker ~= nil then modelScale(attacker.UnitType) else nil,
		TargetScale = modelScale(target.UnitType),
		SuppressSecondaryEffects = target.BossElementImmune == true,
		Config = getConfig(),
	})

	if not event.TargetAlive then
		grantDarkStacks(state)
	end

	if result.HealAmount > 0 then
		healAllies(result.HealAmount, event.AttackerTeam)
	end

	if event.TargetAlive then
		if result.FireStacked or result.SlowApplied or result.WitherApplied then
			markVisualDirty(target.Id)
		end
		if result.SlowApplied or result.WitherApplied then
			requestStatRefresh(target)
		end
		if result.HardCC == "Stun" then
			lockHardCC(target)
			showTimedVFX(target.Id, VFX_LIGHTNING, event.AttackerId, Enums.ElementTypes.Lightning, result.StunDuration)
		elseif result.HardCC == "Knockback" then
			lockHardCC(target)
			showTimedVFX(target.Id, VFX_EARTH, event.AttackerId, Enums.ElementTypes.Earth, result.KnockbackDuration)
		end
		releaseIfIdle(target.Id, now)
	end
end

function ElementService.step(deltaTime: number)
	local now = serverNow()
	local current = getConfig()
	-- 효과가 있는 유닛만 모아서 한 번 순회합니다. 순회 중 추가/삭제와 겹치지 않게 스냅샷을 씁니다.
	local snapshot: { number } = {}
	for unitId in states do
		table.insert(snapshot, unitId)
	end
	for _, unitId in snapshot do
		local state = states[unitId]
		local unit = UnitManager.getUnit(unitId)
		if state == nil or unit == nil then
			states[unitId] = nil
			clearVisual(unitId)
			continue
		end

		local stepped = ElementRules.stepStatus(state, now, deltaTime, current.HardCCImmunityDuration)
		local knockbackX = stepped.KnockbackX
		local knockbackZ = stepped.KnockbackZ
		if knockbackX ~= nil and knockbackZ ~= nil then
			local knockbackY = stepped.KnockbackY
			if knockbackY == nil then
				knockbackY = unit.Position.Y
			end
			unit.Position = Vector3.new(knockbackX, knockbackY, knockbackZ)
		end

		if stepped.HardCCEnded and unit.State == Enums.UnitState.Stunned then
			UnitManager.setState(unit, Enums.UnitState.Idle)
			StatusEffectService.remove(unit.Id, VFX_LIGHTNING)
			StatusEffectService.remove(unit.Id, VFX_EARTH)
		end
		if stepped.SlowExpired or stepped.WitherExpired or #stepped.DueFire > 0 then
			markVisualDirty(unit.Id)
		end
		if stepped.SlowExpired or stepped.WitherExpired then
			requestStatRefresh(unit)
		end

		local handler = fireDamageHandler
		if handler ~= nil then
			for _, stack in stepped.DueFire do
				local living = UnitManager.getUnit(unitId)
				if living == nil or living.Health <= 0 or living.State == Enums.UnitState.Dead then
					break
				end
				handler(unitId, stack.BonusDamage, stack.SourceUnitId)
			end
		end

		local fireLeft = if states[unitId] ~= nil then #states[unitId].FireStacks else 0
		if fireLeft == 0 then
			local previous = visualPublished[unitId]
			if previous ~= nil and previous.Fire > 0 then
				publishVisual(unitId, now, true)
			end
		end

		releaseIfIdle(unitId, now)
	end

	if now - lastVisualFlush >= VISUAL_FLUSH_INTERVAL then
		lastVisualFlush = now
		flushVisuals(now, false)
	end
end

return ElementService
