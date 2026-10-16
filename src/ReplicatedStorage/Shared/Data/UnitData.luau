--!strict
--[[
	UnitData
	역할: 유닛 Config. UnitDataSheet.xlsx에서 스탯을 로드합니다.
]]

local Shared = script.Parent.Parent
local Localization = require(Shared:WaitForChild("Localization"))
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))
local GradeData = require(script.Parent:WaitForChild("GradeData"))
local ProjectileData = require(script.Parent:WaitForChild("ProjectileData"))

export type UnitStats = {
	NameKey: string,
	Concept: string,
	Grade: Enums.Grade,
	-- 인게임 소환에 필요한 에너지
	ReqEnergy: number,
	-- 소환 시 생성되는 유닛 수
	SummonUnitCount: number,
	Range: number,
	AggroRadius: number,
	Damage: number,
	Hp: number,
	-- 공격 1회의 전체 시간(초). 공격 애니 재생과 AttackIdleTime 을 모두 포함합니다.
	AttackSpeed: number,
	-- AttackSpeed 안에서 공격 애니가 끝난 뒤 Idle 로 있는 시간(초).
	AttackIdleTime: number,
	AttackType: Enums.AttackType,
	MoveType: Enums.MoveType,
	Speed: number,
	RangeType: Enums.RangeType,
	DamageType: Enums.DamageType,
	-- 광역 반경. Single 이면 0. TargetMulti 이면 피격 대상 중심 반경.
	ProjectileDamageRange: number,
	-- ProjectileDataSheet.Id. 속도와 크기는 그 행의 Speed, Scale 을 사용합니다. 없으면 발사체 없음
	ProjectileID: number?,
	UnitAcquisitionType: Enums.UnitAcquisitionType,
	Price: number,
	-- 발사 Attachment 이름. 없으면 ProjectileOrigin fallback
	ProjectileSpawnAttachment: string?,
	-- 공격 시작 후 발사까지 대기(초). 0 이면 UnitModelData.HitTime 사용
	ProjectileFireDelay: number,
	ElementType: Enums.ElementType,
	StatusEffectId: string?,
	-- 전투 역할. 빈 칸은 0.
	BattleRole: number,
	-- 가차 포함 조건. Never 는 제외, Always 는 항상, OwnedOnly 는 보유 중에만 포함.
	GachaCondition: Enums.GachaCondition,
	-- ServerStorage.UnitAssets 모델 이름. User 면 유저 캐릭터 외형을 복사합니다.
	UnitAsset: string,
}

local UnitData = {}

UnitData.Units = DataLoader.loadUnitRows() :: { [number]: UnitStats }

for unitId, stats in UnitData.Units do
	if stats.ProjectileID ~= nil and ProjectileData.getById(stats.ProjectileID) == nil then
		error(
			`[UnitData] Unit '{unitId}' ProjectileID={stats.ProjectileID} 는 ProjectileDataSheet.Id 에 없습니다.`
		)
	end
end

local MIN_ATTACK_ANIM_DURATION = 0.05

function UnitData.getUnit(unitId: number): UnitStats?
	return UnitData.Units[unitId]
end

-- 공격 1회의 전체 시간(초). AttackSpeed 가 너무 짧아도 애니 창은 남깁니다.
function UnitData.getAttackCycleDuration(attackSpeed: number): number
	return math.max(MIN_ATTACK_ANIM_DURATION, attackSpeed)
end

-- 오오라·감속로 주기가 바뀌면 Idle 시간도 같은 비율로 줄이거나 늘립니다.
function UnitData.scaleAttackIdleTime(baseCycle: number, cycle: number, attackIdleTime: number): number
	local idle = math.max(0, attackIdleTime)
	if baseCycle <= 0 then
		return idle
	end
	return idle * (cycle / baseCycle)
end

-- Anim_Attack 을 1회 재생하는 창(초). AttackSpeed - AttackIdleTime.
function UnitData.getAttackAnimDuration(attackSpeed: number, attackIdleTime: number): number
	local cycle = UnitData.getAttackCycleDuration(attackSpeed)
	local idle = math.clamp(attackIdleTime, 0, math.max(0, cycle - MIN_ATTACK_ANIM_DURATION))
	return cycle - idle
end

function UnitData.getAllUnitIds(): { number }
	local ids = {}
	for id in UnitData.Units do
		table.insert(ids, id)
	end
	table.sort(ids)
	return ids
end

-- 유닛을 처음 획득했을 때의 레벨. GradeDataSheet.MinLevel 이며, 등급을 찾지 못하면 1 입니다.
function UnitData.getStartLevel(unitId: number): number
	local unit = UnitData.getUnit(unitId)
	local grade = if unit ~= nil then GradeData.getGrade(unit.Grade) else nil
	if grade == nil then
		return 1
	end
	return math.max(1, math.floor(grade.MinLevel))
end

function UnitData.getLocalizedName(unitId: number, player: Player?): string?
	local unit = UnitData.getUnit(unitId)
	if unit == nil then
		return nil
	end

	return Localization.getTextAsync(unit.NameKey, player)
end

return UnitData
