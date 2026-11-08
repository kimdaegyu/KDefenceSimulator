--!strict
--[[
	AuraPowerUtil
	역할: AuraPowerDataSheet 기준으로 오오라 타입 선택 가능 여부를 판정합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")

local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local AuraPowerData = require(Data:WaitForChild("AuraPowerData"))

export type AuraType = Enums.AuraType

local AURA_TYPE_VALUE_GETTERS: { [AuraType]: (AuraPowerData.AuraPowerStats) -> number } = {
	[Enums.AuraType.AttackBonus] = function(stats)
		return stats.AttackBonus
	end,
	[Enums.AuraType.AttackSpeedBonus] = function(stats)
		return stats.AttackSpeedBonus
	end,
	[Enums.AuraType.DamageReduction] = function(stats)
		return stats.DamageReduction
	end,
	[Enums.AuraType.HealthRegen] = function(stats)
		return stats.HealthRegen
	end,
}

local AuraPowerUtil = {}

local function toNonNegativeInteger(value: number): number
	return math.max(0, math.ceil(value))
end

-- 시트 수치에 레이드 보너스를 더한, 전투에 실제로 들어가는 값입니다.
function AuraPowerUtil.getAppliedValue(auraPower: number, auraType: AuraType, inRaid: boolean): number
	local value = AuraPowerUtil.getAuraTypeValue(auraPower, auraType)
	if not inRaid then
		return value
	end
	return value + IngameConstants.Raid.RaidBonus[auraType]
end

function AuraPowerUtil.getAuraTypeValue(auraPower: number, auraType: AuraType): number
	local stats = AuraPowerData.getAuraPower(auraPower)
	if stats == nil then
		return 0
	end

	local getter = AURA_TYPE_VALUE_GETTERS[auraType]
	if getter == nil then
		return 0
	end

	return getter(stats)
end

function AuraPowerUtil.isAuraTypeAvailable(auraPower: number, auraType: AuraType): boolean
	return AuraPowerUtil.getAuraTypeValue(auraPower, auraType) > 0
end

function AuraPowerUtil.getMinAuraPowerForType(auraType: AuraType): number?
	for _, auraPowerId in AuraPowerData.getAllIds() do
		if AuraPowerUtil.getAuraTypeValue(auraPowerId, auraType) > 0 then
			return auraPowerId
		end
	end

	return nil
end

function AuraPowerUtil.hasInsufficientPowerUpResources(auraPower: number, auraShard: number): boolean
	local powerStats = AuraPowerData.getAuraPower(auraPower)
	if powerStats == nil then
		return true
	end

	return auraShard < powerStats.ReqShard
end

function AuraPowerUtil.canPowerUp(auraPower: number, auraShard: number): boolean
	local powerStats = AuraPowerData.getAuraPower(auraPower)
	if powerStats == nil then
		return false
	end

	if powerStats.ReqShard <= 0 then
		return false
	end

	if AuraPowerUtil.hasInsufficientPowerUpResources(auraPower, auraShard) then
		return false
	end

	return AuraPowerData.getAuraPower(auraPower + 1) ~= nil
end

-- 공격력과 피해 감소는 현재값이 아닌 기본값을 기준으로 하며,
-- 퍼센트로 계산된 변화량을 먼저 올림한 뒤 정수로 적용합니다.
-- 공격 속도는 AttackSpeed(초)를 비율로 줄입니다. 20%면 전체 시간·Idle·애니 창이 모두 0.8배가 됩니다.
-- 체력 재생은 최대 HP 비율이 아니라 AuraPowerDataSheet.HealthRegen 만큼의 HP를 초당 회복합니다.
function AuraPowerUtil.applyAttackBonus(baseDamage: number, percent: number): number
	local base = toNonNegativeInteger(baseDamage)
	return base + math.ceil(base * math.max(0, percent) / 100)
end

function AuraPowerUtil.applyAttackSpeedBonus(baseFireRate: number, percent: number): number
	local base = math.max(0, baseFireRate)
	local bonus = math.clamp(percent, 0, 100)
	-- 20% 상승 → 주기 1초가 0.8초. Idle 시간도 같은 비율로 줄어듭니다.
	return math.max(0.05, base * (1 - bonus / 100))
end

function AuraPowerUtil.applyDamageReduction(incomingDamage: number, percent: number): number
	local incoming = toNonNegativeInteger(incomingDamage)
	local reduction = math.ceil(incoming * math.max(0, percent) / 100)
	return math.max(0, incoming - reduction)
end

-- HealthRegen 시트 값만큼의 HP를 초당 회복합니다. 경과 시간만큼 곱한 정확한 양을 반환합니다.
function AuraPowerUtil.calculateHeal(healPerSecond: number, elapsedSeconds: number?): number
	local elapsed = if elapsedSeconds == nil then 1 else elapsedSeconds
	if healPerSecond <= 0 or elapsed <= 0 then
		return 0
	end

	return healPerSecond * elapsed
end

-- 소수점 회복을 이월해, 장기적으로 시트 HP와 같은 양만 지급합니다.
function AuraPowerUtil.applyHealFraction(savedFraction: number, exactHeal: number): (number, number)
	local pending = math.max(0, savedFraction) + math.max(0, exactHeal)
	local whole = math.floor(pending)
	return whole, pending - whole
end

return AuraPowerUtil
