--!strict
--[[
	TowerTierUtil
	역할: PlayerData.Units 기반 Tower 경험치·Tower Tier 계산.
	      Tower 경험치 = 보유 UnitRecord.Level 합.
	      Tower Tier = TowerTierDataSheet 범위 조회.
]]

local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")
local AccountLevelData = require(Data:WaitForChild("AccountLevelData"))
local Constants = require(Shared:WaitForChild("Constants"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local UnitData = require(Data:WaitForChild("UnitData"))
local StatUtil = require(script.Parent:WaitForChild("StatUtil"))

export type PlayerData = PlayerDataSchema.PlayerData
export type ExpProgress = AccountLevelData.ExpProgress

export type PlayerMainTowerStats = {
	Tier: number,
	-- 에너지 1을 얻는 데 필요한 초.
	EnergyGetSec: number,
	Hp: number,
	Damage: number,
	-- 공격 1회의 전체 주기(초). AttackIdleTime 을 더하지 않습니다.
	AttackSpeed: number,
	-- 16 * TowerTierDataSheet.Speed. 빠르게 걷기와 임시 효과는 포함하지 않습니다.
	Speed: number,
}

local DEFAULT_TOWER_TIER = 1
local DEFAULT_UNIT_LEVEL = 1
-- Humanoid.WalkSpeed 가 스폰 때 가지는 기본값입니다.
local DEFAULT_WALK_SPEED = 16

local function toWalkSpeed(sheetSpeed: number): number
	return DEFAULT_WALK_SPEED * sheetSpeed
end

local TowerTierUtil = {}

function TowerTierUtil.getTowerExperience(data: PlayerData): number
	local total = 0

	for _, record in data.Units do
		total += record.Level
	end

	return total
end

function TowerTierUtil.getTowerTier(data: PlayerData): number
	local towerExperience = TowerTierUtil.getTowerExperience(data)
	return AccountLevelData.getLevelByExp(towerExperience) or DEFAULT_TOWER_TIER
end

function TowerTierUtil.getEnergyGetSec(data: PlayerData): number
	local tierId = TowerTierUtil.getTowerTier(data)
	local row = AccountLevelData.getLevel(tierId)
	if row == nil then
		error(`[TowerTierUtil] Tower tier '{tierId}' 행이 TowerTierDataSheet 에 없습니다.`)
	end

	return row.EnergyGetSec
end

-- 정보창과 실제 이동이 함께 쓰는 기본 이동속도입니다. 16 * 시트 Speed 이고, 빠르게 걷기는 포함하지 않습니다.
function TowerTierUtil.getBaseMoveSpeed(data: PlayerData): number
	local tierId = TowerTierUtil.getTowerTier(data)
	local row = AccountLevelData.getLevel(tierId)
	if row == nil then
		error(`[TowerTierUtil] Tower tier '{tierId}' 행이 TowerTierDataSheet 에 없습니다.`)
	end

	return toWalkSpeed(row.Speed)
end

function TowerTierUtil.getExpProgress(data: PlayerData): ExpProgress
	local towerTier = TowerTierUtil.getTowerTier(data)
	local towerExperience = TowerTierUtil.getTowerExperience(data)
	return AccountLevelData.getExpProgress(towerTier, towerExperience)
end

-- 플레이어 메인 타워(BluePlayerTowerUnitId)에 그 티어로 실제로 들어가는 기본 스탯.
-- 일시 버프와 오오라는 포함하지 않습니다.
function TowerTierUtil.getPlayerMainTowerStats(tierId: number): PlayerMainTowerStats?
	local row = AccountLevelData.getLevel(tierId)
	local unitId = Constants.Unit.BluePlayerTowerUnitId
	local unit = UnitData.getUnit(unitId)
	local combat = StatUtil.resolveCombatStats(unitId, tierId)
	if row == nil or unit == nil or combat == nil then
		return nil
	end

	return {
		Tier = tierId,
		EnergyGetSec = row.EnergyGetSec,
		Hp = combat.Hp,
		Damage = combat.Damage,
		AttackSpeed = unit.AttackSpeed,
		Speed = toWalkSpeed(row.Speed),
	}
end

function TowerTierUtil.getUnitLevel(data: PlayerData, unitId: number): number
	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	if record == nil then
		return DEFAULT_UNIT_LEVEL
	end

	return record.Level
end

return TowerTierUtil
