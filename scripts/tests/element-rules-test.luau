-- Prepended with ElementRules.luau (return removed) so local ElementRules is in scope.
local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed = passed + 1
		return
	end
	failures = failures + 1
	print("FAIL " .. message)
end

local function config(
	fireDelay: number,
	fireMax: number,
	waterDuration: number,
	natureDuration: number,
	knockbackDuration: number,
	darkMax: number,
	immunity: number,
	advantage: number,
	lightDark: number
): ElementRules.ElementConfig
	return {
		FireDelay = fireDelay,
		FireMaxStack = fireMax,
		WaterDuration = waterDuration,
		NatureDuration = natureDuration,
		EarthKnockbackDuration = knockbackDuration,
		DarkMaxStack = darkMax,
		HardCCImmunityDuration = immunity,
		AdvantageDamageRate = advantage,
		LightDarkDamageRate = lightDark,
	}
end

local shipped = config(1, 5, 2, 2, 0.5, 5, 0.5, 20, 30)

local function multiplier(attacker: ElementRules.ElementType, target: ElementRules.ElementType, rates: ElementRules.ElementConfig): number
	return ElementRules.GetElementDamageMultiplier(attacker, target, rates.AdvantageDamageRate, rates.LightDarkDamageRate)
end

check(multiplier("Water", "Fire", shipped) == 1.2, "Water -> Fire +20%")
check(multiplier("Fire", "Nature", shipped) == 1.2, "Fire -> Nature +20%")
check(multiplier("Nature", "Earth", shipped) == 1.2, "Nature -> Earth +20%")
check(multiplier("Earth", "Lightning", shipped) == 1.2, "Earth -> Lightning +20%")
check(multiplier("Lightning", "Water", shipped) == 1.2, "Lightning -> Water +20%")
check(multiplier("Light", "Dark", shipped) == 1.3, "Light -> Dark +30%")
check(multiplier("Dark", "Light", shipped) == 1.3, "Dark -> Light +30%")
check(multiplier("Fire", "Fire", shipped) == 1, "same element has no bonus")
check(multiplier("Water", "Water", shipped) == 1, "Water vs Water has no bonus")
check(multiplier("Fire", "Water", shipped) == 1, "Fire does not beat Water")
check(multiplier("Nature", "Lightning", shipped) == 1, "unrelated elements have no bonus")
check(multiplier("None", "Fire", shipped) == 1, "None has no bonus")
check(multiplier("Light", "Fire", shipped) == 1, "Light vs Fire has no bonus")
check(multiplier("Earth", "Water", shipped) == 1, "Earth vs Water has no bonus")

local customRates = config(1, 5, 2, 2, 0.5, 5, 0.5, 40, 10)
check(multiplier("Water", "Fire", customRates) == 1.4, "advantage rate comes from config")
check(multiplier("Light", "Dark", customRates) == 1.1, "light/dark rate comes from config")

local direct = 100 * multiplier("Fire", "Nature", shipped)
check(direct == 120, "Fire -> Nature direct damage")
local fireBonus = direct * 20 / 100
check(fireBonus == 24, "Fire bonus is 20% of direct damage")

local lightDirect = 100 * multiplier("Light", "Dark", shipped)
check(lightDirect == 130, "Light -> Dark direct damage")
check(lightDirect * 20 / 100 == 26, "Light heal uses advantaged direct damage")

local function hit(state: ElementRules.StatusState, now: number, element: ElementRules.ElementType, power: number, damage: number, rules: ElementRules.ElementConfig, alive: boolean, canTrigger: boolean, targetElement: ElementRules.ElementType?): ElementRules.HitEffectResult
	return ElementRules.applyHitEffects(state, {
		Now = now,
		CanTriggerElement = canTrigger,
		DidDealDamage = damage > 0,
		TargetAlive = alive,
		DirectDamage = damage,
		AttackerId = 7,
		AttackerElement = element,
		TargetElement = if targetElement ~= nil then targetElement else "None",
		ElementPower = power,
		AttackerX = 0,
		AttackerZ = 0,
		TargetX = 10,
		TargetY = 4,
		TargetZ = 0,
		FallbackDirX = 0,
		FallbackDirZ = -1,
		CanDisplace = true,
		Config = rules,
	})
end

local fireState = ElementRules.newStatus()
local fireDelay = config(4.25, 5, 2, 2, 0.5, 5, 0.5, 20, 30)
local firstFire = hit(fireState, 10, "Fire", 20, 120, fireDelay, true, true)
check(firstFire.FireStacked, "1 fire stack")
check(#fireState.FireStacks == 1, "fire stack stored")
check(fireState.FireStacks[1].ExecuteTime == 14.25, "fire delay uses config")
check(fireState.FireStacks[1].CapturedDamage == 120, "fire captures direct damage")
check(fireState.FireStacks[1].BonusDamage == 24, "fire bonus captured at hit")

local early = ElementRules.stepStatus(fireState, 14, 0.1, fireDelay.HardCCImmunityDuration)
check(#early.DueFire == 0 and #fireState.FireStacks == 1, "fire waits for delay")
local due = ElementRules.stepStatus(fireState, 14.25, 0.1, fireDelay.HardCCImmunityDuration)
check(#due.DueFire == 1 and due.DueFire[1].BonusDamage == 24, "fire executes once")
check(#fireState.FireStacks == 0, "executed fire stack is removed")

local capped = ElementRules.newStatus()
local cappedConfig = config(1, 5, 2, 2, 0.5, 5, 0.5, 20, 30)
for index = 1, 5 do
	local added = hit(capped, index, "Fire", 20, 100, cappedConfig, true, true)
	check(added.FireStacked, "fire stack " .. tostring(index))
end
local blocked = hit(capped, 6, "Fire", 20, 100, cappedConfig, true, true)
check(not blocked.FireStacked and #capped.FireStacks == 5, "6th fire stack blocked")

local deadBefore = ElementRules.newStatus()
hit(deadBefore, 0, "Fire", 20, 50, cappedConfig, false, true)
check(#deadBefore.FireStacks == 0, "no fire stack when target already dead")
deadBefore.FireStacks = {
	{ SourceUnitId = 7, CapturedDamage = 50, BonusDamage = 10, ExecuteTime = 1 },
}
deadBefore.FireStacks = {}
local skipped = ElementRules.stepStatus(deadBefore, 2, 0.1, 0.5)
check(#skipped.DueFire == 0, "cleared fire does not execute after death")

local retrigger = ElementRules.newStatus()
hit(retrigger, 0, "Fire", 20, 24, cappedConfig, true, false)
check(#retrigger.FireStacks == 0 and retrigger.Contributors[7] == true, "fire bonus does not retrigger and still records contributor")

local slowState = ElementRules.newStatus()
local slowConfig = config(1, 5, 3.5, 2, 0.5, 5, 0.5, 20, 30)
hit(slowState, 0, "Water", 10, 10, slowConfig, true, true)
check(slowState.Slow ~= nil and slowState.Slow.Value == 10 and slowState.Slow.ExpireTime == 3.5, "water 10% uses config duration")
local weakExpire = slowState.Slow.ExpireTime
hit(slowState, 1, "Water", 20, 10, slowConfig, true, true)
check(slowState.Slow ~= nil and slowState.Slow.Value == 20 and slowState.Slow.ExpireTime == 4.5, "stronger water replaces and restarts duration")
local strongExpire = slowState.Slow.ExpireTime
hit(slowState, 2, "Water", 15, 10, slowConfig, true, true)
check(slowState.Slow ~= nil and slowState.Slow.Value == 20 and slowState.Slow.ExpireTime == strongExpire, "weaker water does not replace or refresh")
hit(slowState, 2, "Water", 20, 10, slowConfig, true, true)
check(slowState.Slow ~= nil and slowState.Slow.Value == 20 and slowState.Slow.ExpireTime == 5.5, "equal water refreshes duration")
local slowDamage, periodMul, moveMul = ElementRules.getStatMultipliers(slowState, 2, 0)
check(slowDamage == 1 and moveMul == 0.8 and periodMul == 1.25, "20% water slows move rate and attack rate")
check(weakExpire == 3.5, "initial water duration retained until replaced")

local witherState = ElementRules.newStatus()
local witherConfig = config(1, 5, 2, 4.5, 0.5, 5, 0.5, 20, 30)
hit(witherState, 0, "Nature", 10, 10, witherConfig, true, true)
hit(witherState, 1, "Nature", 20, 10, witherConfig, true, true)
local witherExpire = if witherState.Wither ~= nil then witherState.Wither.ExpireTime else 0
hit(witherState, 2, "Nature", 15, 10, witherConfig, true, true)
check(witherState.Wither ~= nil and witherState.Wither.Value == 20 and witherState.Wither.ExpireTime == witherExpire, "weaker wither does not replace")
hit(witherState, 2, "Nature", 20, 10, witherConfig, true, true)
check(witherState.Wither ~= nil and witherState.Wither.ExpireTime == 6.5, "equal wither refreshes config duration")
local witherDamage = ElementRules.getStatMultipliers(witherState, 2, 0)
check(witherDamage == 1, "wither stays out of the stored stat multiplier")
check(ElementRules.applyPercentReduction(100, 20) == 80, "20% wither reduces attack damage")
check(ElementRules.applyPercentReduction(11, 6) == 10, "small wither still reduces")
local darkBuffed = math.ceil(100 * ElementRules.getDarkDamageMultiplier(10, 1))
local witheredDark = ElementRules.applyPercentReduction(darkBuffed, 20)
check(witheredDark == darkBuffed - math.ceil(darkBuffed * 20 / 100), "wither reduces a dark attack buff")
check(witheredDark < darkBuffed, "nature debuff applies on top of the dark buff")

local function hardCCInput(state: ElementRules.StatusState, now: number, element: ElementRules.ElementType, power: number, rules: ElementRules.ElementConfig): ElementRules.HitEffectResult
	return ElementRules.applyHitEffects(state, {
		Now = now,
		CanTriggerElement = true,
		DidDealDamage = true,
		TargetAlive = true,
		DirectDamage = 10,
		AttackerId = 3,
		AttackerElement = element,
		TargetElement = "None",
		ElementPower = power,
		AttackerX = 0,
		AttackerZ = 0,
		TargetX = 10,
		TargetY = 4,
		TargetZ = 0,
		FallbackDirX = 1,
		FallbackDirZ = 0,
		CanDisplace = true,
		Config = rules,
	})
end

local stunState = ElementRules.newStatus()
local ccConfig = config(1, 5, 2, 2, 0.5, 5, 0.35, 20, 30)
local stun = hardCCInput(stunState, 0, "Lightning", 1, ccConfig)
check(stun.HardCC == "Stun" and stun.StunDuration == 1 and ElementRules.isMovementLocked(stunState), "stun locks actions")
local stunStep = ElementRules.stepStatus(stunState, 1, 0.016, ccConfig.HardCCImmunityDuration)
check(stunStep.HardCCEnded and not ElementRules.isMovementLocked(stunState), "stun end clears hard CC")
check(stunState.HardCCImmuneUntil == 1.35, "immunity duration comes from config")
local blockedKnock = hardCCInput(stunState, 1.2, "Earth", 12, ccConfig)
check(blockedKnock.HardCC == nil and stunState.ActiveHardCC == nil and stunState.HardCCImmuneUntil == 1.35, "knockback fails during immunity and does not refresh it")
local knock = hardCCInput(stunState, 1.35, "Earth", 12, ccConfig)
check(knock.HardCC == "Knockback" and knock.KnockbackDistance == 12 and knock.KnockbackDuration == 0.5, "knockback after immunity uses grade distance and const duration")

local knockState = ElementRules.newStatus()
hardCCInput(knockState, 0, "Earth", 10, ccConfig)
check(ElementRules.isMovementLocked(knockState), "knockback pauses normal movement")
local half = ElementRules.stepStatus(knockState, 0.25, 0.25, ccConfig.HardCCImmunityDuration)
check(half.KnockbackX == 17.5 and half.KnockbackY == 4 and half.KnockbackZ == 0, "half knockback is ease-out and keeps Y")
check(ElementRules.isMovementLocked(knockState), "knockback still owns movement at halfway")
local full = ElementRules.stepStatus(knockState, 0.5, 0.25, ccConfig.HardCCImmunityDuration)
check(full.HardCCEnded and full.KnockbackX == 20 and full.KnockbackY == 4, "knockback ends at full distance")
check(not ElementRules.isMovementLocked(knockState) and knockState.HardCCImmuneUntil == 0.85, "movement resumes and immunity starts")
local blockedStun = hardCCInput(knockState, 0.6, "Lightning", 2, ccConfig)
check(blockedStun.HardCC == nil and knockState.HardCCImmuneUntil == 0.85, "stun fails during knockback immunity")
local stunAgain = hardCCInput(knockState, 0.85, "Lightning", 2, ccConfig)
check(stunAgain.HardCC == "Stun" and stunAgain.StunDuration == 2, "stun succeeds after knockback immunity")

check(ElementRules.distanceSquaredXZ(0, 0, 3, 4) == 25, "distance compare uses squared length")
local tower = { { X = 0, Z = 0 } }
local allies = {
	{ Id = 1, Health = 100, MaxHealth = 100, X = 10, Z = 0, IsSummon = true, Alive = true },
	{ Id = 2, Health = 60, MaxHealth = 100, X = 15, Z = 0, IsSummon = true, Alive = true },
	{ Id = 3, Health = 30, MaxHealth = 100, X = 20, Z = 0, IsSummon = true, Alive = true },
}
check(ElementRules.pickHealTarget(allies, tower) == 2, "heal skips full HP and picks closest damaged ally")
allies[1].Health = 100
allies[2].Health = 100
allies[3].Health = 100
check(ElementRules.pickHealTarget(allies, tower) == nil, "no heal when every ally is full")
check(ElementRules.applyHeal(60, 100, 50) == 100, "heal does not exceed max HP")
check(ElementRules.applyHeal(60, 100, 10) == 70, "heal adds amount under max HP")
allies[1].Health = 40
check(ElementRules.pickHealTarget(allies, tower) == 1, "damaged attacker can be the heal target")
allies[1].IsSummon = false
check(ElementRules.pickHealTarget(allies, tower) == nil, "towers are not heal targets")

local dark = ElementRules.newStatus()
dark.Contributors[4] = true
dark.Contributors[4] = true
dark.Contributors[9] = true
local contributors = ElementRules.collectContributorIds(dark)
check(#contributors == 2 and next(dark.Contributors) == nil, "contributors are unique and cleared on death")
check(ElementRules.addDarkStack(0, 5) == 1, "kill grants one dark stack")
check(ElementRules.addDarkStack(5, 5) == 5, "dark stack respects max from config")
local darkState = ElementRules.newStatus()
darkState.DarkStack = 1
check(ElementRules.getStatMultipliers(darkState, 0, 5) == 1.05, "dark stack 1 is +5%")
darkState.DarkStack = 2
check(ElementRules.getStatMultipliers(darkState, 0, 5) == 1.1, "dark stack 2 is +10%")
darkState.DarkStack = 3
check(ElementRules.getStatMultipliers(darkState, 0, 5) == 1.15, "dark stack 3 is +15%")
darkState.DarkStack = 4
check(ElementRules.getStatMultipliers(darkState, 0, 5) == 1.2, "dark stack 4 is +20%")
darkState.DarkStack = 5
check(ElementRules.getStatMultipliers(darkState, 0, 5) == 1.25, "dark stack 5 is +25%")
local reset = ElementRules.newStatus()
check(reset.DarkStack == 0 and ElementRules.getStatMultipliers(reset, 0, 5) == 1, "new status clears dark stacks")

local immuneRules = config(1, 5, 3, 4, 0.5, 5, 0.35, 20, 30)
check(ElementRules.isSecondaryEffectImmune("Water", "Fire"), "Water is immune to Fire effects")
check(ElementRules.isSecondaryEffectImmune("Fire", "Nature"), "Fire is immune to Nature effects")
check(ElementRules.isSecondaryEffectImmune("Nature", "Earth"), "Nature is immune to Earth effects")
check(ElementRules.isSecondaryEffectImmune("Earth", "Lightning"), "Earth is immune to Lightning effects")
check(ElementRules.isSecondaryEffectImmune("Lightning", "Water"), "Lightning is immune to Water effects")
check(not ElementRules.isSecondaryEffectImmune("Fire", "Water"), "reverse Water into Fire is not immune")
check(not ElementRules.isSecondaryEffectImmune("Fire", "Fire"), "same element is not immune")
check(not ElementRules.isSecondaryEffectImmune("Lightning", "Nature"), "unrelated pair is not immune")
check(not ElementRules.isSecondaryEffectImmune("None", "Fire"), "None has no secondary immunity")
check(not ElementRules.isSecondaryEffectImmune("Light", "Dark"), "Light and Dark keep their own rules")
check(multiplier("Fire", "Water", shipped) == 1, "Fire into Water keeps base damage")
check(multiplier("Water", "Fire", shipped) == 1.2, "reverse advantage damage stays")
check(multiplier("Light", "Dark", shipped) == 1.3, "Light Dark damage rate stays")

local fireImmune = ElementRules.newStatus()
local blockedFire = hit(fireImmune, 1, "Fire", 20, 100, immuneRules, true, true, "Water")
check(not blockedFire.FireStacked and #fireImmune.FireStacks == 0, "immune Water gains no fire stack")
local noDelayed = ElementRules.stepStatus(fireImmune, 3, 0.1, immuneRules.HardCCImmunityDuration)
check(#noDelayed.DueFire == 0, "immune Water schedules no delayed fire")
check(fireImmune.Contributors[7] == true, "blocked fire still records the attacker")

local keptFire = ElementRules.newStatus()
keptFire.FireStacks = {
	{ SourceUnitId = 3, CapturedDamage = 40, BonusDamage = 8, ExecuteTime = 5 },
}
hit(keptFire, 1, "Fire", 20, 100, immuneRules, true, true, "Water")
check(#keptFire.FireStacks == 1 and keptFire.FireStacks[1].ExecuteTime == 5 and keptFire.FireStacks[1].BonusDamage == 8, "immunity does not change an existing fire stack")
local keptDue = ElementRules.stepStatus(keptFire, 5, 0.1, immuneRules.HardCCImmunityDuration)
check(#keptDue.DueFire == 1 and keptDue.DueFire[1].BonusDamage == 8, "existing fire still executes")

local witherImmune = ElementRules.newStatus()
witherImmune.Wither = { Value = 12, ExpireTime = 9 }
local blockedWither = hit(witherImmune, 2, "Nature", 20, 10, immuneRules, true, true, "Fire")
check(not blockedWither.WitherApplied, "immune Fire does not refresh wither")
check(witherImmune.Wither ~= nil and witherImmune.Wither.Value == 12 and witherImmune.Wither.ExpireTime == 9, "existing wither stays unchanged")

local slowImmune = ElementRules.newStatus()
slowImmune.Slow = { Value = 15, ExpireTime = 8 }
local blockedSlow = hit(slowImmune, 2, "Water", 25, 10, immuneRules, true, true, "Lightning")
check(not blockedSlow.SlowApplied, "immune Lightning does not refresh slow")
check(slowImmune.Slow ~= nil and slowImmune.Slow.Value == 15 and slowImmune.Slow.ExpireTime == 8, "existing slow stays unchanged")

local earthImmune = ElementRules.newStatus()
earthImmune.HardCCImmuneUntil = 4
local blockedKnockback = hit(earthImmune, 1, "Earth", 12, 10, immuneRules, true, true, "Nature")
check(blockedKnockback.HardCC == nil and earthImmune.ActiveHardCC == nil and earthImmune.Knockback == nil, "immune Nature is not knocked back")
check(earthImmune.HardCCImmuneUntil == 4, "blocked knockback does not change hard CC immunity")

local lightningImmune = ElementRules.newStatus()
lightningImmune.HardCCImmuneUntil = 6
local blockedStunImmune = hit(lightningImmune, 1, "Lightning", 2, 10, immuneRules, true, true, "Earth")
check(blockedStunImmune.HardCC == nil and lightningImmune.ActiveHardCC == nil and lightningImmune.StunExpireTime == 0, "immune Earth is not stunned")
check(lightningImmune.HardCCImmuneUntil == 6, "blocked stun does not change hard CC immunity")

local reverseSlow = ElementRules.newStatus()
local reverseHit = hit(reverseSlow, 0, "Water", 10, 10, immuneRules, true, true, "Fire")
check(reverseHit.SlowApplied and reverseSlow.Slow ~= nil and reverseSlow.Slow.Value == 10, "Water still slows Fire")
local sameFire = ElementRules.newStatus()
check(hit(sameFire, 0, "Fire", 20, 100, immuneRules, true, true, "Fire").FireStacked, "Fire still stacks on Fire")
local unrelated = ElementRules.newStatus()
check(hit(unrelated, 0, "Nature", 10, 10, immuneRules, true, true, "Lightning").WitherApplied, "Nature still withers Lightning")

local lightState = ElementRules.newStatus()
local lightHit = hit(lightState, 0, "Light", 20, 130, immuneRules, true, true, "Dark")
check(lightHit.HealAmount == 26, "Light heal stays on Dark")
local darkHit = hit(ElementRules.newStatus(), 0, "Dark", 10, 50, immuneRules, true, true, "Light")
check(not darkHit.FireStacked and not darkHit.SlowApplied and not darkHit.WitherApplied and darkHit.HardCC == nil and darkHit.HealAmount == 0, "Dark adds no secondary effect")
local noneHit = hit(ElementRules.newStatus(), 0, "None", 10, 50, immuneRules, true, true, "Fire")
check(not noneHit.FireStacked and noneHit.HardCC == nil, "None adds no secondary effect")

local splashWater = ElementRules.newStatus()
local splashNature = ElementRules.newStatus()
hit(splashWater, 0, "Fire", 20, 100, immuneRules, true, true, "Water")
hit(splashNature, 0, "Fire", 20, 100, immuneRules, true, true, "Nature")
check(#splashWater.FireStacks == 0 and #splashNature.FireStacks == 1, "splash immunity follows each target")

local killed = ElementRules.newStatus()
hit(killed, 0, "Fire", 20, 100, immuneRules, false, true, "Water")
check(killed.Contributors[7] == true and #killed.FireStacks == 0, "blocked lethal hit still records the attacker")
local claimed = ElementRules.collectContributorIds(killed)
check(#claimed == 1 and claimed[1] == 7, "blocked lethal hit can still grant credit")

local function earthHit(attackerScale: number?, targetScale: number?): (ElementRules.HitEffectResult, ElementRules.StatusState)
	local state = ElementRules.newStatus()
	local result = ElementRules.applyHitEffects(state, {
		Now = 0,
		CanTriggerElement = true,
		DidDealDamage = true,
		TargetAlive = true,
		DirectDamage = 10,
		AttackerId = 3,
		AttackerElement = "Earth",
		TargetElement = "None",
		ElementPower = 12,
		AttackerX = 0,
		AttackerZ = 0,
		TargetX = 10,
		TargetY = 4,
		TargetZ = 0,
		FallbackDirX = 1,
		FallbackDirZ = 0,
		CanDisplace = true,
		AttackerScale = attackerScale,
		TargetScale = targetScale,
		Config = ccConfig,
	})
	return result, state
end

local biggerResult, biggerState = earthHit(1, 1.5)
check(biggerResult.HardCC == nil and biggerResult.KnockbackDistance == 0 and biggerState.Knockback == nil and biggerState.ActiveHardCC == nil and biggerState.HardCCImmuneUntil == 0, "larger target scale blocks Earth knockback")
local smallerResult, smallerState = earthHit(1.5, 1)
check(smallerResult.HardCC == "Knockback" and smallerState.Knockback ~= nil, "smaller target scale still knocks back")
local equalResult = earthHit(1, 1)
check(equalResult.HardCC == "Knockback", "equal scale still knocks back")
check(not ElementRules.knockbackBlockedByScale(1, 1) and ElementRules.knockbackBlockedByScale(1, 1.01), "scale block is only when the target is larger")

local bossState = ElementRules.newStatus()
local bossFire = ElementRules.applyHitEffects(bossState, {
	Now = 10,
	CanTriggerElement = true,
	DidDealDamage = true,
	TargetAlive = true,
	DirectDamage = 120,
	AttackerId = 7,
	AttackerElement = "Fire",
	TargetElement = "Nature",
	ElementPower = 20,
	AttackerX = 0,
	AttackerZ = 0,
	TargetX = 10,
	TargetY = 4,
	TargetZ = 0,
	FallbackDirX = 0,
	FallbackDirZ = -1,
	CanDisplace = true,
	SuppressSecondaryEffects = true,
	Config = shipped,
})
check(bossFire.FireStacked == false and #bossState.FireStacks == 0 and bossState.Contributors[7] == true, "boss skips fire bonus stacks and still records the hit")
check(multiplier("Fire", "Nature", shipped) == 1.2, "boss still takes element advantage damage")

local bossLight = ElementRules.applyHitEffects(ElementRules.newStatus(), {
	Now = 10,
	CanTriggerElement = true,
	DidDealDamage = true,
	TargetAlive = true,
	DirectDamage = 100,
	AttackerId = 8,
	AttackerElement = "Light",
	TargetElement = "None",
	ElementPower = 20,
	AttackerX = 0,
	AttackerZ = 0,
	TargetX = 10,
	TargetY = 4,
	TargetZ = 0,
	FallbackDirX = 0,
	FallbackDirZ = -1,
	CanDisplace = true,
	SuppressSecondaryEffects = true,
	Config = shipped,
})
check(bossLight.HealAmount == 20, "light heal still resolves when secondary effects are suppressed")

if failures > 0 then
	error(tostring(failures) .. " element rule checks failed")
end
print("OK " .. tostring(passed) .. " element rule checks")
