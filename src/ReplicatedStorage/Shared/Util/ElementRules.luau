--!strict
--[[
	ElementRules
	역할: 속성 상성, 상태 중첩, 넉백, 힐 대상 선택의 순수 규칙.
	      숫자 밸런스는 호출자가 Const / Grade 에서 넘깁니다.
]]

export type ElementType = "None" | "Fire" | "Water" | "Lightning" | "Nature" | "Earth" | "Light" | "Dark"
export type HardCCKind = "Stun" | "Knockback"
export type DamageKind = "Direct" | "FireBonus"

export type ElementConfig = {
	FireDelay: number,
	FireMaxStack: number,
	WaterDuration: number,
	NatureDuration: number,
	EarthKnockbackDuration: number,
	DarkMaxStack: number,
	HardCCImmunityDuration: number,
	AdvantageDamageRate: number,
	LightDarkDamageRate: number,
}

export type FireStack = {
	SourceUnitId: number,
	CapturedDamage: number,
	BonusDamage: number,
	ExecuteTime: number,
}

export type TimedValue = {
	Value: number,
	ExpireTime: number,
}

export type KnockbackState = {
	StartX: number,
	StartY: number,
	StartZ: number,
	DirX: number,
	DirZ: number,
	Distance: number,
	Duration: number,
	Elapsed: number,
}

export type StatusState = {
	FireStacks: { FireStack },
	Slow: TimedValue?,
	Wither: TimedValue?,
	ActiveHardCC: HardCCKind?,
	HardCCImmuneUntil: number,
	StunExpireTime: number,
	Knockback: KnockbackState?,
	DarkStack: number,
	Contributors: { [number]: boolean },
}

export type HealCandidate = {
	Id: number,
	Health: number,
	MaxHealth: number,
	X: number,
	Z: number,
	IsSummon: boolean,
	Alive: boolean,
}

export type TowerPoint = {
	X: number,
	Z: number,
}

export type HitEffectInput = {
	Now: number,
	CanTriggerElement: boolean,
	DidDealDamage: boolean,
	TargetAlive: boolean,
	DirectDamage: number,
	AttackerId: number,
	AttackerElement: ElementType,
	ElementPower: number,
	AttackerX: number,
	AttackerZ: number,
	TargetX: number,
	TargetY: number,
	TargetZ: number,
	FallbackDirX: number,
	FallbackDirZ: number,
	CanDisplace: boolean,
	-- UnitModelData.Scale. 대상이 시전자보다 크면 Earth 넉백만 건너뜁니다.
	AttackerScale: number?,
	TargetScale: number?,
	Config: ElementConfig,
	-- 전투 판정 속성. 시각 효과 속성과 분리합니다.
	TargetElement: ElementType,
	-- 보스처럼 부가 효과만 받지 않는 대상. 상성 추가 피해는 이 함수 밖에서 적용됩니다.
	SuppressSecondaryEffects: boolean?,
}

export type HitEffectResult = {
	FireStacked: boolean,
	SlowApplied: boolean,
	SlowValue: number,
	SlowDuration: number,
	WitherApplied: boolean,
	WitherValue: number,
	WitherDuration: number,
	HardCC: HardCCKind?,
	StunDuration: number,
	KnockbackDistance: number,
	KnockbackDuration: number,
	HealAmount: number,
}

export type StatusStep = {
	DueFire: { FireStack },
	SlowExpired: boolean,
	WitherExpired: boolean,
	HardCCEnded: boolean,
	KnockbackX: number?,
	KnockbackY: number?,
	KnockbackZ: number?,
}

local ElementRules = {}

local ADVANTAGE: { [string]: ElementType } = {
	Water = "Fire",
	Fire = "Nature",
	Nature = "Earth",
	Earth = "Lightning",
	Lightning = "Water",
}

local OPPOSING_PAIR: { [string]: ElementType } = {
	Light = "Dark",
	Dark = "Light",
}

local EMPTY_HIT: HitEffectResult = {
	FireStacked = false,
	SlowApplied = false,
	SlowValue = 0,
	SlowDuration = 0,
	WitherApplied = false,
	WitherValue = 0,
	WitherDuration = 0,
	HardCC = nil,
	StunDuration = 0,
	KnockbackDistance = 0,
	KnockbackDuration = 0,
	HealAmount = 0,
}

-- A > B 이면 A 대상은 B 공격의 부가 효과를 받지 않습니다.
-- ADVANTAGE[대상] == 공격자 일 때 면역입니다.
function ElementRules.isSecondaryEffectImmune(targetElement: ElementType, attackerElement: ElementType): boolean
	return ADVANTAGE[targetElement] == attackerElement
end

-- 공격받는 유닛의 Scale 이 시전 유닛보다 크면 Earth 넉백을 발동하지 않습니다.
function ElementRules.knockbackBlockedByScale(attackerScale: number?, targetScale: number?): boolean
	if typeof(attackerScale) ~= "number" or typeof(targetScale) ~= "number" then
		return false
	end
	if attackerScale ~= attackerScale or targetScale ~= targetScale then
		return false
	end
	if attackerScale <= 0 or targetScale <= 0 or attackerScale == math.huge or targetScale == math.huge then
		return false
	end
	return targetScale > attackerScale
end

-- 이 속성이 상성 추가 피해를 주는 일반 속성 대상입니다.
function ElementRules.getAdvantageTarget(attackerElement: ElementType): ElementType?
	return ADVANTAGE[attackerElement]
end

-- 서로 상성 추가 피해를 주는 짝(빛·어둠)입니다.
function ElementRules.getOpposingElement(element: ElementType): ElementType?
	return OPPOSING_PAIR[element]
end

-- 이 속성 공격의 부가 효과를 받지 않는 대상 속성입니다.
function ElementRules.getImmuneTarget(attackerElement: ElementType): ElementType?
	for targetElement, beaten in ADVANTAGE do
		if beaten == attackerElement then
			return (targetElement :: any) :: ElementType
		end
	end
	return nil
end

-- 이 속성을 상성 대상으로 추가 피해를 주는 속성입니다.
function ElementRules.getAdvantageSource(targetElement: ElementType): ElementType?
	return ElementRules.getImmuneTarget(targetElement)
end

function ElementRules.GetElementDamageMultiplier(
	attackerElement: ElementType,
	targetElement: ElementType,
	advantageRate: number,
	lightDarkRate: number
): number
	if ADVANTAGE[attackerElement] == targetElement then
		return 1 + advantageRate / 100
	end
	if OPPOSING_PAIR[attackerElement] == targetElement then
		return 1 + lightDarkRate / 100
	end
	return 1
end

function ElementRules.newStatus(): StatusState
	return {
		FireStacks = {},
		Slow = nil,
		Wither = nil,
		ActiveHardCC = nil,
		HardCCImmuneUntil = 0,
		StunExpireTime = 0,
		Knockback = nil,
		DarkStack = 0,
		Contributors = {},
	}
end

function ElementRules.distanceSquaredXZ(x1: number, z1: number, x2: number, z2: number): number
	local dx = x1 - x2
	local dz = z1 - z2
	return dx * dx + dz * dz
end

function ElementRules.horizontalDirection(
	fromX: number,
	fromZ: number,
	toX: number,
	toZ: number,
	fallbackX: number,
	fallbackZ: number
): (number, number)
	local dx = toX - fromX
	local dz = toZ - fromZ
	local lengthSquared = dx * dx + dz * dz
	if lengthSquared > 1e-8 then
		local length = math.sqrt(lengthSquared)
		return dx / length, dz / length
	end

	local fallbackLengthSquared = fallbackX * fallbackX + fallbackZ * fallbackZ
	if fallbackLengthSquared > 1e-8 then
		local fallbackLength = math.sqrt(fallbackLengthSquared)
		return fallbackX / fallbackLength, fallbackZ / fallbackLength
	end

	return 0, 1
end

-- Ease-Out Quadratic. t=0 이면 0, t=1 이면 1.
function ElementRules.easeOut(alpha: number): number
	local t = math.clamp(alpha, 0, 1)
	local inverse = 1 - t
	return 1 - inverse * inverse
end

function ElementRules.tryApplyStrongest(
	current: TimedValue?,
	value: number,
	now: number,
	duration: number
): (TimedValue?, boolean)
	if value <= 0 or duration <= 0 then
		return current, false
	end

	if current ~= nil and current.ExpireTime > now then
		if value < current.Value then
			return current, false
		end
		if value == current.Value then
			current.ExpireTime = now + duration
			return current, true
		end
	end

	return {
		Value = value,
		ExpireTime = now + duration,
	}, true
end

function ElementRules.canBeginHardCC(state: StatusState, now: number): boolean
	if state.ActiveHardCC ~= nil then
		return false
	end
	return now >= state.HardCCImmuneUntil
end

function ElementRules.finishHardCC(state: StatusState, now: number, immunityDuration: number)
	state.ActiveHardCC = nil
	state.StunExpireTime = 0
	state.Knockback = nil
	state.HardCCImmuneUntil = now + immunityDuration
end

function ElementRules.isMovementLocked(state: StatusState): boolean
	return state.ActiveHardCC ~= nil
end

function ElementRules.tryAddFire(state: StatusState, stack: FireStack, maxStack: number): boolean
	if stack.BonusDamage <= 0 or maxStack <= 0 then
		return false
	end
	if #state.FireStacks >= maxStack then
		return false
	end
	table.insert(state.FireStacks, stack)
	return true
end

function ElementRules.addDarkStack(current: number, maxStack: number): number
	if current >= maxStack then
		return current
	end
	return current + 1
end

function ElementRules.collectContributorIds(state: StatusState): { number }
	local ids: { number } = {}
	for unitId in state.Contributors do
		table.insert(ids, unitId)
	end
	table.clear(state.Contributors)
	return ids
end

function ElementRules.getDarkDamageMultiplier(percent: number, stacks: number): number
	return 1 + (percent / 100) * stacks
end

-- 퍼센트 감소는 현재 공격력에서 올림한 만큼을 뺍니다.
-- Dark 중첩이나 오라로 공격력이 오른 뒤에도 최소 1은 줄어듭니다.
function ElementRules.applyPercentReduction(damage: number, percent: number): number
	local current = math.max(0, math.ceil(damage))
	if percent <= 0 or current <= 0 then
		return current
	end
	local reduction = math.ceil(current * percent / 100)
	return math.max(0, current - reduction)
end

function ElementRules.getStatMultipliers(state: StatusState, now: number, darkPercent: number): (number, number, number)
	local damageMultiplier = 1
	local attackPeriodMultiplier = 1
	local moveSpeedMultiplier = 1

	local slow = state.Slow
	if slow ~= nil and slow.ExpireTime > now and slow.Value > 0 then
		-- AttackSpeed 는 공격 주기(초)다. 공격 횟수를 N% 줄이려면 주기를 1/(1-N) 로 늘린다.
		local remain = 1 - slow.Value / 100
		if remain < 1e-4 then
			remain = 1e-4
		end
		moveSpeedMultiplier = remain
		attackPeriodMultiplier = 1 / remain
	end

	-- Wither 는 여기서 배율에 넣지 않습니다. 공격 시점에 버프된 공격력에서 따로 뺍니다.
	if darkPercent > 0 and state.DarkStack > 0 then
		damageMultiplier *= ElementRules.getDarkDamageMultiplier(darkPercent, state.DarkStack)
	end

	return damageMultiplier, attackPeriodMultiplier, moveSpeedMultiplier
end

function ElementRules.applyHeal(currentHealth: number, maxHealth: number, amount: number): number
	if amount <= 0 then
		return currentHealth
	end
	return math.min(maxHealth, currentHealth + amount)
end

function ElementRules.pickHealTarget(candidates: { HealCandidate }, towers: { TowerPoint }): number?
	if #towers == 0 then
		return nil
	end

	local bestId: number? = nil
	local bestDistance = math.huge
	for _, unit in candidates do
		if not unit.Alive or not unit.IsSummon or unit.Health >= unit.MaxHealth then
			continue
		end

		local nearest = math.huge
		for _, tower in towers do
			local distance = ElementRules.distanceSquaredXZ(unit.X, unit.Z, tower.X, tower.Z)
			if distance < nearest then
				nearest = distance
			end
		end

		if bestId == nil or nearest < bestDistance or (nearest == bestDistance and unit.Id < bestId) then
			bestDistance = nearest
			bestId = unit.Id
		end
	end

	return bestId
end

function ElementRules.isStatusIdle(state: StatusState, now: number): boolean
	if #state.FireStacks > 0 or state.ActiveHardCC ~= nil or state.DarkStack > 0 then
		return false
	end
	if state.HardCCImmuneUntil > now then
		return false
	end
	local slow = state.Slow
	if slow ~= nil and slow.ExpireTime > now then
		return false
	end
	local wither = state.Wither
	if wither ~= nil and wither.ExpireTime > now then
		return false
	end
	return next(state.Contributors) == nil
end

local function copyHit(source: HitEffectResult): HitEffectResult
	return {
		FireStacked = source.FireStacked,
		SlowApplied = source.SlowApplied,
		SlowValue = source.SlowValue,
		SlowDuration = source.SlowDuration,
		WitherApplied = source.WitherApplied,
		WitherValue = source.WitherValue,
		WitherDuration = source.WitherDuration,
		HardCC = source.HardCC,
		StunDuration = source.StunDuration,
		KnockbackDistance = source.KnockbackDistance,
		KnockbackDuration = source.KnockbackDuration,
		HealAmount = source.HealAmount,
	}
end

function ElementRules.applyHitEffects(state: StatusState, input: HitEffectInput): HitEffectResult
	if input.DidDealDamage then
		state.Contributors[input.AttackerId] = true
	end

	local result = copyHit(EMPTY_HIT)
	if not input.CanTriggerElement then
		return result
	end

	if input.AttackerElement == "Light" and input.ElementPower > 0 and input.DirectDamage > 0 then
		result.HealAmount = input.DirectDamage * input.ElementPower / 100
	end

	if not input.TargetAlive or input.ElementPower <= 0 then
		return result
	end

	-- 부가 효과만 건너뜁니다. 기여도 기록과 Light 회복은 위에서 이미 반영했습니다.
	if input.SuppressSecondaryEffects == true or ElementRules.isSecondaryEffectImmune(input.TargetElement, input.AttackerElement) then
		return result
	end

	local config = input.Config
	if input.AttackerElement == "Fire" then
		result.FireStacked = ElementRules.tryAddFire(state, {
			SourceUnitId = input.AttackerId,
			CapturedDamage = input.DirectDamage,
			BonusDamage = input.DirectDamage * input.ElementPower / 100,
			ExecuteTime = input.Now + config.FireDelay,
		}, config.FireMaxStack)
	elseif input.AttackerElement == "Water" then
		local nextSlow, applied = ElementRules.tryApplyStrongest(state.Slow, input.ElementPower, input.Now, config.WaterDuration)
		state.Slow = nextSlow
		result.SlowApplied = applied
		result.SlowValue = if nextSlow ~= nil then nextSlow.Value else 0
		result.SlowDuration = config.WaterDuration
	elseif input.AttackerElement == "Nature" then
		local nextWither, applied = ElementRules.tryApplyStrongest(state.Wither, input.ElementPower, input.Now, config.NatureDuration)
		state.Wither = nextWither
		result.WitherApplied = applied
		result.WitherValue = if nextWither ~= nil then nextWither.Value else 0
		result.WitherDuration = config.NatureDuration
	elseif input.AttackerElement == "Lightning" then
		if ElementRules.canBeginHardCC(state, input.Now) then
			state.ActiveHardCC = "Stun"
			state.StunExpireTime = input.Now + input.ElementPower
			result.HardCC = "Stun"
			result.StunDuration = input.ElementPower
		end
	elseif input.AttackerElement == "Earth" and input.CanDisplace
		and not ElementRules.knockbackBlockedByScale(input.AttackerScale, input.TargetScale) then
		if ElementRules.canBeginHardCC(state, input.Now) then
			local dirX, dirZ = ElementRules.horizontalDirection(
				input.AttackerX,
				input.AttackerZ,
				input.TargetX,
				input.TargetZ,
				input.FallbackDirX,
				input.FallbackDirZ
			)
			state.ActiveHardCC = "Knockback"
			state.Knockback = {
				StartX = input.TargetX,
				StartY = input.TargetY,
				StartZ = input.TargetZ,
				DirX = dirX,
				DirZ = dirZ,
				Distance = input.ElementPower,
				Duration = config.EarthKnockbackDuration,
				Elapsed = 0,
			}
			result.HardCC = "Knockback"
			result.KnockbackDistance = input.ElementPower
			result.KnockbackDuration = config.EarthKnockbackDuration
		end
	end

	return result
end

function ElementRules.knockbackPosition(knockback: KnockbackState): (number, number, number)
	local duration = knockback.Duration
	local alpha = if duration <= 0 then 1 else math.clamp(knockback.Elapsed / duration, 0, 1)
	local eased = ElementRules.easeOut(alpha)
	local travel = knockback.Distance * eased
	return knockback.StartX + knockback.DirX * travel, knockback.StartY, knockback.StartZ + knockback.DirZ * travel
end

function ElementRules.stepStatus(state: StatusState, now: number, deltaTime: number, immunityDuration: number): StatusStep
	local dueFire: { FireStack } = {}
	local remaining: { FireStack } = {}
	for _, stack in state.FireStacks do
		if stack.ExecuteTime <= now then
			table.insert(dueFire, stack)
		else
			table.insert(remaining, stack)
		end
	end
	state.FireStacks = remaining

	local slowExpired = false
	local slow = state.Slow
	if slow ~= nil and slow.ExpireTime <= now then
		state.Slow = nil
		slowExpired = true
	end

	local witherExpired = false
	local wither = state.Wither
	if wither ~= nil and wither.ExpireTime <= now then
		state.Wither = nil
		witherExpired = true
	end

	local hardCCEnded = false
	local knockbackX: number? = nil
	local knockbackY: number? = nil
	local knockbackZ: number? = nil
	if state.ActiveHardCC == "Stun" and now >= state.StunExpireTime then
		ElementRules.finishHardCC(state, now, immunityDuration)
		hardCCEnded = true
	elseif state.ActiveHardCC == "Knockback" and state.Knockback ~= nil then
		local knockback = state.Knockback
		knockback.Elapsed += deltaTime
		knockbackX, knockbackY, knockbackZ = ElementRules.knockbackPosition(knockback)
		if knockback.Duration <= 0 or knockback.Elapsed >= knockback.Duration then
			ElementRules.finishHardCC(state, now, immunityDuration)
			hardCCEnded = true
		end
	end

	return {
		DueFire = dueFire,
		SlowExpired = slowExpired,
		WitherExpired = witherExpired,
		HardCCEnded = hardCCEnded,
		KnockbackX = knockbackX,
		KnockbackY = knockbackY,
		KnockbackZ = knockbackZ,
	}
end

return ElementRules
