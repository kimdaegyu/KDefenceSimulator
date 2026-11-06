--!strict
--[[
	CombatBalance
	역할: Collision 의 공중 추가 피해, AttackType.Tower 의 이동형 원거리 피해 감소,
	      AttackType.Tower 와 보스 사이의 피해 배율, Collision 의 원거리 우선 타겟을 한곳에서 계산합니다.
	      직접 공격에만 적용하고 Fire 지연 피해 같은 별도 피해에는 적용하지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))

export type DirectHit = {
	AttackerMoveType: Enums.MoveType?,
	AttackerRangeType: Enums.RangeType?,
	TargetMoveType: Enums.MoveType?,
	TargetIsAirborne: boolean,
	TargetAttackType: Enums.AttackType?,
	AttackerAttackType: Enums.AttackType?,
	AttackerIsBoss: boolean?,
	TargetIsBoss: boolean?,
}

local CombatBalance = {}

function CombatBalance.isAirUnit(moveType: Enums.MoveType?, isAirborne: boolean): boolean
	return moveType == Enums.MoveType.Fly or isAirborne == true
end

function CombatBalance.isMobileRanged(moveType: Enums.MoveType?, rangeType: Enums.RangeType?): boolean
	return moveType ~= nil and moveType ~= Enums.MoveType.Base and rangeType == Enums.RangeType.Ranged
end

function CombatBalance.isCollisionPriorityTarget(moveType: Enums.MoveType?, rangeType: Enums.RangeType?): boolean
	return CombatBalance.isMobileRanged(moveType, rangeType)
end

function CombatBalance.appliesToDamageKind(damageKind: string): boolean
	return damageKind == "Direct"
end

function CombatBalance.traitsFor(moveType: Enums.MoveType?, attackType: Enums.AttackType?): { string }
	local traits = {}
	if moveType == Enums.MoveType.Collision then
		table.insert(traits, "AirPriority")
	end
	if attackType == Enums.AttackType.Tower then
		table.insert(traits, "TowerReduction")
	end
	return traits
end

function CombatBalance.airDamageMultiplier(): number
	return 1 + IngameConstants.Combat.CollisionVsAirDamageBonusPercent / 100
end

function CombatBalance.towerReductionMultiplier(): number
	return 1 - IngameConstants.Combat.TowerAttackerVsMobileRangedDamageReductionPercent / 100
end

function CombatBalance.bossVsTowerMultiplier(): number
	return IngameConstants.Combat.BossVsTowerAttackerDamagePercent / 100
end

function CombatBalance.towerVsBossMultiplier(): number
	return IngameConstants.Combat.TowerAttackerVsBossDamagePercent / 100
end

-- 직접 피해에 두 보정을 각각 한 번씩 곱합니다. 광역이면 호출자가 대상마다 넘깁니다.
function CombatBalance.applyDirectDamage(amount: number, hit: DirectHit): number
	local scaled = amount
	if hit.AttackerMoveType == Enums.MoveType.Collision and CombatBalance.isAirUnit(hit.TargetMoveType, hit.TargetIsAirborne) then
		scaled *= CombatBalance.airDamageMultiplier()
	end
	if hit.TargetAttackType == Enums.AttackType.Tower and CombatBalance.isMobileRanged(hit.AttackerMoveType, hit.AttackerRangeType) then
		scaled *= CombatBalance.towerReductionMultiplier()
	end
	if hit.TargetAttackType == Enums.AttackType.Tower and hit.AttackerIsBoss == true then
		scaled *= CombatBalance.bossVsTowerMultiplier()
	end
	if hit.AttackerAttackType == Enums.AttackType.Tower and hit.TargetIsBoss == true then
		scaled *= CombatBalance.towerVsBossMultiplier()
	end
	return scaled
end

-- 잠금이 없을 때의 시야 선택. Collision 은 범위 안 우선 대상이 있으면 그 대상을 고릅니다.
function CombatBalance.preferPriorityId(
	attackerMoveType: Enums.MoveType?,
	nearestPriorityId: number?,
	nearestAnyId: number?
): number?
	if attackerMoveType == Enums.MoveType.Collision and nearestPriorityId ~= nil then
		return nearestPriorityId
	end
	return nearestAnyId
end

-- 이미 우선 대상을 추적 중이면 다른 우선 대상으로 바꾸지 않습니다.
-- 우선이 아닌 대상을 추적 중이고 범위 안에 우선 대상이 있으면 그 대상으로 바꿉니다.
function CombatBalance.nextCollisionTarget(
	currentId: number?,
	currentIsPriority: boolean,
	currentValid: boolean,
	priorityCandidateId: number?
): number?
	if currentValid and currentIsPriority then
		return currentId
	end
	if priorityCandidateId ~= nil then
		return priorityCandidateId
	end
	if currentValid then
		return currentId
	end
	return nil
end

return CombatBalance
