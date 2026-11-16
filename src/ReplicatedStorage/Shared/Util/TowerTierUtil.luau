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
local GradeData = require(Data:WaitForChild("GradeData"))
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

-- 저장 레벨입니다. 타워 티어 경험치는 이 값만 더합니다. 지원 레벨을 넣지 않습니다.
function TowerTierUtil.getUnitLevel(data: PlayerData, unitId: number): number
	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	if record == nil then
		return DEFAULT_UNIT_LEVEL
	end

	return record.Level
end

function TowerTierUtil.ownsUnit(data: PlayerData, unitId: number): boolean
	return data.Units[PlayerDataSchema.unitKey(unitId)] ~= nil
end

local function maxUnitLevel(unitId: number): number?
	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return nil
	end
	local grade = GradeData.getGrade(stats.Grade)
	if grade == nil then
		return nil
	end
	return grade.MaxLevel
end

local function capLevel(unitId: number, level: number): number
	local maxLevel = maxUnitLevel(unitId)
	if maxLevel == nil then
		return level
	end
	return math.min(level, maxLevel)
end

-- 이 유닛을 지원 대상으로 두었을 때의 레벨입니다. 등급 최대 레벨을 넘지 않습니다.
function TowerTierUtil.getSupportedLevel(data: PlayerData, unitId: number): number
	local base = TowerTierUtil.getUnitLevel(data, unitId)
	if not TowerTierUtil.ownsUnit(data, unitId) then
		return base
	end
	return capLevel(unitId, math.max(base, TowerTierUtil.getTowerTier(data)))
end

-- 전투·표시에 쓰는 레벨입니다. 지원 대상만 max(기본 레벨, 타워 티어)이고, 등급 최대 레벨을 넘지 않습니다.
-- 타워 티어는 저장 레벨 합으로만 구하므로 지원 레벨이 티어를 다시 올리지 않습니다.
function TowerTierUtil.getEffectiveUnitLevel(data: PlayerData, unitId: number): number
	if not TowerTierUtil.ownsUnit(data, unitId) or data.Account.LevelSupportUnitId ~= unitId then
		return TowerTierUtil.getUnitLevel(data, unitId)
	end
	return TowerTierUtil.getSupportedLevel(data, unitId)
end

-- 기본 레벨이 1 오른 뒤의 적용 레벨입니다. 티어 경험치도 1만 가정하고, 지원 레벨은 경험치에 넣지 않습니다.
function TowerTierUtil.previewEffectiveAfterBaseLevelUp(data: PlayerData, unitId: number): number?
	if not TowerTierUtil.ownsUnit(data, unitId) then
		return nil
	end
	local base = TowerTierUtil.getUnitLevel(data, unitId)
	local maxLevel = maxUnitLevel(unitId)
	if maxLevel ~= nil and base >= maxLevel then
		return nil
	end
	local nextBase = base + 1
	local nextTier = AccountLevelData.getLevelByExp(TowerTierUtil.getTowerExperience(data) + 1) or DEFAULT_TOWER_TIER
	local effective = nextBase
	if data.Account.LevelSupportUnitId == unitId then
		effective = math.max(nextBase, nextTier)
	end
	return capLevel(unitId, effective)
end

return TowerTierUtil
