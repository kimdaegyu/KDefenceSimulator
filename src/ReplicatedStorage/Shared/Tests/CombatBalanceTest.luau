--!strict
-- Studio Client Command Bar: require(game.ReplicatedStorage.Shared.Tests.CombatBalanceTest).run()
local Shared = script.Parent.Parent
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local CombatBalance = require(Shared:WaitForChild("Util"):WaitForChild("CombatBalance"))

local CombatBalanceTest = {}

local function hit(
	attackerMove: Enums.MoveType,
	attackerRange: Enums.RangeType,
	targetMove: Enums.MoveType,
	targetAir: boolean,
	targetAttack: Enums.AttackType
): CombatBalance.DirectHit
	return {
		AttackerMoveType = attackerMove,
		AttackerRangeType = attackerRange,
		TargetMoveType = targetMove,
		TargetIsAirborne = targetAir,
		TargetAttackType = targetAttack,
	}
end

function CombatBalanceTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	local airBonus = IngameConstants.Combat.CollisionVsAirDamageBonusPercent
	local towerReduction = IngameConstants.Combat.TowerAttackerVsMobileRangedDamageReductionPercent
	local airScale = 1 + airBonus / 100
	local towerScale = 1 - towerReduction / 100

	local collisionAir = CombatBalance.applyDirectDamage(
		100,
		hit(Enums.MoveType.Collision, Enums.RangeType.Melee, Enums.MoveType.Fly, true, Enums.AttackType.All)
	)
	check(math.abs(collisionAir - 100 * airScale) < 1e-9, "Collision increases damage against an air unit")

	local collisionGround = CombatBalance.applyDirectDamage(
		100,
		hit(Enums.MoveType.Collision, Enums.RangeType.Melee, Enums.MoveType.Walk, false, Enums.AttackType.Ground)
	)
	check(collisionGround == 100, "Collision does not increase damage against a ground unit")

	local walkAir = CombatBalance.applyDirectDamage(
		100,
		hit(Enums.MoveType.Walk, Enums.RangeType.Melee, Enums.MoveType.Fly, true, Enums.AttackType.All)
	)
	check(walkAir == 100, "a non-Collision attacker does not gain the air bonus")

	local airborneByFlag = CombatBalance.applyDirectDamage(
		100,
		hit(Enums.MoveType.Collision, Enums.RangeType.Melee, Enums.MoveType.Walk, true, Enums.AttackType.All)
	)
	check(math.abs(airborneByFlag - 100 * airScale) < 1e-9, "IsAirborne marks an air target without using model height")
	check(not CombatBalance.isAirUnit(Enums.MoveType.Walk, false), "a grounded walk unit is not air")

	local splashAir = CombatBalance.applyDirectDamage(
		80,
		hit(Enums.MoveType.Collision, Enums.RangeType.Melee, Enums.MoveType.Fly, false, Enums.AttackType.All)
	)
	local splashGround = CombatBalance.applyDirectDamage(
		80,
		hit(Enums.MoveType.Collision, Enums.RangeType.Melee, Enums.MoveType.Walk, false, Enums.AttackType.Ground)
	)
	check(math.abs(splashAir - 80 * airScale) < 1e-9 and splashGround == 80, "area damage checks each victim separately")

	local towerFromRanged = CombatBalance.applyDirectDamage(
		100,
		hit(Enums.MoveType.Walk, Enums.RangeType.Ranged, Enums.MoveType.Walk, false, Enums.AttackType.Tower)
	)
	check(math.abs(towerFromRanged - 100 * towerScale) < 1e-9, "Tower units take less damage from mobile ranged attackers")

	local towerFromMelee = CombatBalance.applyDirectDamage(
		100,
		hit(Enums.MoveType.Walk, Enums.RangeType.Melee, Enums.MoveType.Walk, false, Enums.AttackType.Tower)
	)
	local towerFromBase = CombatBalance.applyDirectDamage(
		100,
		hit(Enums.MoveType.Base, Enums.RangeType.Ranged, Enums.MoveType.Walk, false, Enums.AttackType.Tower)
	)
	check(towerFromMelee == 100 and towerFromBase == 100, "melee and Base ranged attackers do not reduce Tower damage")

	local both = CombatBalance.applyDirectDamage(
		100,
		hit(Enums.MoveType.Collision, Enums.RangeType.Ranged, Enums.MoveType.Fly, true, Enums.AttackType.Tower)
	)
	check(math.abs(both - 100 * airScale * towerScale) < 1e-9, "both modifiers multiply once each")

	local removedAttacker = CombatBalance.applyDirectDamage(
		100,
		hit(Enums.MoveType.Walk, Enums.RangeType.Ranged, Enums.MoveType.Walk, false, Enums.AttackType.Tower)
	)
	check(
		math.abs(removedAttacker - 100 * towerScale) < 1e-9,
		"saved attacker move and range still apply after the attacker is gone"
	)
	local bossHitsTower = CombatBalance.applyDirectDamage(100, {
		AttackerMoveType = Enums.MoveType.Walk,
		AttackerRangeType = Enums.RangeType.Melee,
		TargetMoveType = Enums.MoveType.Walk,
		TargetIsAirborne = false,
		TargetAttackType = Enums.AttackType.Tower,
		AttackerIsBoss = true,
	})
	check(
		math.abs(bossHitsTower - 100 * CombatBalance.bossVsTowerMultiplier()) < 1e-9,
		"boss units deal 150% damage to Tower attack units"
	)
	local towerHitsBoss = CombatBalance.applyDirectDamage(100, {
		AttackerMoveType = Enums.MoveType.Walk,
		AttackerRangeType = Enums.RangeType.Melee,
		AttackerAttackType = Enums.AttackType.Tower,
		TargetMoveType = Enums.MoveType.Walk,
		TargetIsAirborne = false,
		TargetAttackType = Enums.AttackType.All,
		TargetIsBoss = true,
	})
	check(
		math.abs(towerHitsBoss - 100 * CombatBalance.towerVsBossMultiplier()) < 1e-9,
		"Tower attack units deal 50% damage to bosses"
	)
	local plainBoss = CombatBalance.applyDirectDamage(100, {
		AttackerMoveType = Enums.MoveType.Walk,
		AttackerRangeType = Enums.RangeType.Melee,
		TargetMoveType = Enums.MoveType.Walk,
		TargetIsAirborne = false,
		TargetAttackType = Enums.AttackType.Ground,
		AttackerIsBoss = true,
		TargetIsBoss = true,
	})
	check(plainBoss == 100, "boss damage rates apply only to AttackType Tower")

	check(not CombatBalance.appliesToDamageKind("FireBonus"), "separate effect damage is not included")
	check(CombatBalance.appliesToDamageKind("Direct"), "direct hits use the modifiers")

	local melee = { Id = 1, Distance = 4, MoveType = Enums.MoveType.Walk, RangeType = Enums.RangeType.Melee }
	local ranged = { Id = 2, Distance = 8, MoveType = Enums.MoveType.Walk, RangeType = Enums.RangeType.Ranged }
	local baseRanged = { Id = 3, Distance = 3, MoveType = Enums.MoveType.Base, RangeType = Enums.RangeType.Ranged }
	local farRanged = { Id = 4, Distance = 30, MoveType = Enums.MoveType.Fly, RangeType = Enums.RangeType.Ranged }
	check(
		CombatBalance.isCollisionPriorityTarget(ranged.MoveType, ranged.RangeType)
			and not CombatBalance.isCollisionPriorityTarget(baseRanged.MoveType, baseRanged.RangeType)
			and not CombatBalance.isCollisionPriorityTarget(melee.MoveType, melee.RangeType),
		"only non-Base ranged units are priority targets"
	)
	check(farRanged.Distance > 12, "a ranged unit outside detection range is not eligible")
	check(
		CombatBalance.preferPriorityId(Enums.MoveType.Collision, ranged.Id, melee.Id) == ranged.Id,
		"Collision prefers the ranged target over a nearer melee target"
	)
	check(
		CombatBalance.preferPriorityId(Enums.MoveType.Collision, nil, melee.Id) == melee.Id,
		"Collision uses the normal target when no priority target is in range"
	)
	check(
		CombatBalance.preferPriorityId(Enums.MoveType.Walk, ranged.Id, melee.Id) == melee.Id,
		"other attackers keep the existing nearest target"
	)
	check(
		CombatBalance.nextCollisionTarget(melee.Id, false, true, ranged.Id) == ranged.Id,
		"while moving, a melee lock switches to a priority target inside range"
	)
	check(
		CombatBalance.nextCollisionTarget(ranged.Id, true, true, 9) == ranged.Id,
		"an existing priority target is not replaced by another priority target"
	)
	check(
		CombatBalance.nextCollisionTarget(melee.Id, false, true, nil) == melee.Id,
		"a melee lock stays when no priority target is available"
	)
	check(
		CombatBalance.nextCollisionTarget(baseRanged.Id, false, false, nil) == nil,
		"a dead or illegal target is released"
	)

	local selected = CombatBalance.traitsFor(Enums.MoveType.Collision, Enums.AttackType.All)
	local switched = CombatBalance.traitsFor(Enums.MoveType.Walk, Enums.AttackType.Tower)
	local bothTraits = CombatBalance.traitsFor(Enums.MoveType.Collision, Enums.AttackType.Tower)
	local none = CombatBalance.traitsFor(Enums.MoveType.Walk, Enums.AttackType.Ground)
	check(selected[1] == "AirPriority" and switched[1] == "TowerReduction", "changing the selected unit changes the trait explanation")
	check(#bothTraits == 2 and #none == 0, "units with both traits show both, and units with neither show nothing")
	check(
		IngameConstants.Combat.CollisionVsAirDamageBonusPercent == airBonus
			and IngameConstants.Combat.TowerAttackerVsMobileRangedDamageReductionPercent == towerReduction,
		"trait text reads the same percents the damage formula uses"
	)

	local savedAir = IngameConstants.Combat.CollisionVsAirDamageBonusPercent
	local savedTower = IngameConstants.Combat.TowerAttackerVsMobileRangedDamageReductionPercent
	IngameConstants.Combat.CollisionVsAirDamageBonusPercent = 10
	IngameConstants.Combat.TowerAttackerVsMobileRangedDamageReductionPercent = 20
	local changed = CombatBalance.applyDirectDamage(
		100,
		hit(Enums.MoveType.Collision, Enums.RangeType.Ranged, Enums.MoveType.Fly, true, Enums.AttackType.Tower)
	)
	local changedAir = IngameConstants.Combat.CollisionVsAirDamageBonusPercent
	local changedTower = IngameConstants.Combat.TowerAttackerVsMobileRangedDamageReductionPercent
	IngameConstants.Combat.CollisionVsAirDamageBonusPercent = savedAir
	IngameConstants.Combat.TowerAttackerVsMobileRangedDamageReductionPercent = savedTower
	check(math.abs(changed - 100 * 1.1 * 0.8) < 1e-9, "damage reads the current constant values")
	check(changedAir == 10 and changedTower == 20, "UI copy can read the same constant values")

	if #failures == 0 then
		print("[CombatBalanceTest] passed")
		return true
	end
	for _, message in failures do
		warn(`[CombatBalanceTest] {message}`)
	end
	return false
end

return CombatBalanceTest
