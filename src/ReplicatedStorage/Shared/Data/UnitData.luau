--!strict
--[[
	UnitData
	역할: 유닛 Config. UnitDataSheet.xlsx에서 스탯을 로드합니다.
]]

local Shared = script.Parent.Parent
local Localization = require(Shared:WaitForChild("Localization"))
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))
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
	-- 공격 1회의 전체 시간(초). 애니 재생 + AttackIdleTime 을 포함합니다.
	AttackSpeed: number,
	-- 공격 애니 종료 후 다음 공격까지 가만히 대기하는 시간(초)
	AttackIdleTime: number,
	AttackType: Enums.AttackType,
	MoveType: Enums.MoveType,
	Speed: number,
	RangeType: Enums.RangeType,
	ProjectileSpeed: number,
	DamageType: Enums.DamageType,
	-- 발사체 광역 데미지 범위. DamageType=Single 이면 0
	ProjectileDamageRange: number,
	-- ProjectileDataSheet.Id. 없으면 발사체 없음
	ProjectileID: number?,
	-- 투사체 메시 배율. 1 = 원본, 0.1 = 10%, 2 = 200%
	ProjectileScale: number,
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
	-- Enum.Material 이름. 빈 칸이면 모델 원본 Material 을 유지합니다.
	Material: Enum.Material?,
	-- Material 이 있을 때 MeshPart 에 칠하는 Color3. 빈 칸이면 색은 유지합니다.
	MaterialColor: Color3?,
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

function UnitData.getLocalizedName(unitId: number, player: Player?): string?
	local unit = UnitData.getUnit(unitId)
	if unit == nil then
		return nil
	end

	return Localization.getTextAsync(unit.NameKey, player)
end

return UnitData
