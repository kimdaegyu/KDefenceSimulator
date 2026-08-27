--!strict
--[[
	UnitModelData
	역할: 유닛 R15 Mesh Avatar(2016) 외형·애니메이션 Config. UnitModelDataSheet.csv에서 로드합니다.
	      FaceID 는 Dynamic Head Face Animation rbxassetid 입니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type UnitModelStats = {
	ShirtID: number,
	PantsID: number,
	FaceID: number,
	AccessoryIDs: { number },
	Scale: number,
	Anim_Idle: number,
	Anim_Walk: number,
	Anim_Attack: number,
	Anim_Death: number,
	-- 공격 애니메이션 진행률(0~1). Melee 데미지 적용 / Ranged 발사 시점
	HitTime: number,
	ProjectileID: string?,
}

local UnitModelData = {}

UnitModelData.Models = DataLoader.loadUnitModelRows() :: { [number]: UnitModelStats }

function UnitModelData.getModel(unitId: number): UnitModelStats?
	return UnitModelData.Models[unitId]
end

function UnitModelData.getAllModelIds(): { number }
	local ids = {}
	for id in UnitModelData.Models do
		table.insert(ids, id)
	end
	table.sort(ids)
	return ids
end

return UnitModelData
