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

local VFX_WATER = "ElementWater"
local VFX_NATURE = "ElementNature"
local VFX_LIGHTNING = "ElementLightning"
local VFX_EARTH = "ElementEarth"

local ElementService = {}

local config: ElementRules.ElementConfig? = nil
local states: { [number]: ElementRules.StatusState } = {}
local fireDamageHandler: FireDamageHandler? = nil
local auraService: any = nil

local healPool: { ElementRules.HealCandidate } = {}
local healList: { ElementRules.HealCandidate } = {}
local towerPool: { ElementRules.TowerPoint } = {}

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

function ElementService.clearUnit(unitId: number)
	states[unitId] = nil
end

function ElementService.clearAll()
	for unitId, state in states do
		if state.ActiveHardCC ~= nil then
			local unit = UnitManager.getUnit(unitId)
			if unit ~= nil and unit.State == Enums.UnitState.Stunned then
				UnitManager.setState(unit, Enums.UnitState.Idle)
			end
		end
	end
	table.clear(states)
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
	return moveType == Enums.MoveType.Walk or moveType == Enums.MoveType.Fly or moveType == Enums.MoveType.Fire
end

local function isTower(unit: UnitManager.SpawnedUnit): boolean
	local moveType = unit.MoveType
	return moveType == Enums.MoveType.Base or moveType == Enums.MoveType.Fix
end

local function canDisplace(unit: UnitManager.SpawnedUnit): boolean
	return isSummonedUnit(unit)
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
		end
	end
end

function ElementService.handleDamageResolved(event: DamageEvent)
	local now = serverNow()
	local target = event.Target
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
		ElementPower = event.ElementPower,
		AttackerX = origin.X,
		AttackerZ = origin.Z,
		TargetX = target.Position.X,
		TargetY = target.Position.Y,
		TargetZ = target.Position.Z,
		FallbackDirX = facing.X,
		FallbackDirZ = facing.Z,
		CanDisplace = canDisplace(target),
		Config = getConfig(),
	})

	if not event.TargetAlive then
		grantDarkStacks(state)
	end

	if result.HealAmount > 0 then
		healAllies(result.HealAmount, event.AttackerTeam)
	end

	if event.TargetAlive then
		if result.SlowApplied then
			showTimedVFX(target.Id, VFX_WATER, event.AttackerId, Enums.ElementTypes.Water, result.SlowDuration)
			requestStatRefresh(target)
		end
		if result.WitherApplied then
			showTimedVFX(target.Id, VFX_NATURE, event.AttackerId, Enums.ElementTypes.Nature, result.WitherDuration)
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
		if stepped.SlowExpired then
			StatusEffectService.remove(unit.Id, VFX_WATER)
			requestStatRefresh(unit)
		end
		if stepped.WitherExpired then
			StatusEffectService.remove(unit.Id, VFX_NATURE)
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

		releaseIfIdle(unitId, now)
	end
end

return ElementService
