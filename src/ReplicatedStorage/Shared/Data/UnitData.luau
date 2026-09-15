--!strict
--[[
	UnitData
	역할: 유닛 Config. UnitDataSheet.xlsx에서 스탯을 로드합니다.
]]

local Shared = script.Parent.Parent
local Localization = require(Shared:WaitForChild("Localization"))
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))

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
	FireRate: number,
	AttackType: Enums.AttackType,
	MoveType: Enums.MoveType,
	Speed: number,
	RangeType: Enums.RangeType,
	ProjectileSpeed: number,
	DamageType: Enums.DamageType,
	-- 발사체 광역 데미지 범위. DamageType=Single 이면 0
	ProjectileDamageRange: number,
	UnitAcquisitionType: Enums.UnitAcquisitionType,
	Price: number,
}

local UnitData = {}

UnitData.Units = DataLoader.loadUnitRows() :: { [number]: UnitStats }

function UnitData.getUnit(unitId: number): UnitStats?
	return UnitData.Units[unitId]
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
