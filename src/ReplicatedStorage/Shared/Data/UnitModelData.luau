--!strict
--[[
	UnitModelData
	역할: 유닛 R15 Mesh Avatar(2016) 외형·애니메이션 Config. UnitModelDataSheet.xlsx에서 로드합니다.
	      FaceID 는 Dynamic Head Face Animation rbxassetid 입니다.
	      ServerStorage.UnitAssets 가 있는 유닛은 ShirtID/PantsID 를 비워둘 수 있습니다(Asset 원본 유지).
	      FaceID/AccessoryIDs 는 UnitAssets 여부와 관계없이 데이터시트 값을 사용합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type MaterialMeshTarget = {
	-- true 이면 R15 부위와 관계없이 유닛 전체에 재질을 입힙니다.
	All: boolean,
	-- MeshPart 이름(소문자). 중첩 모델 안의 같은 이름도 포함합니다. All 이 아니면 이 이름만 바꿉니다.
	Parts: { [string]: boolean },
}

export type UnitModelStats = {
	ShirtID: number,
	PantsID: number,
	FaceID: number,
	AccessoryIDs: { number },
	Scale: number,
	-- Scale 대비 키. 1 이면 기존 HP 게이지 높이와 같고, 작으면 그만큼 낮춥니다.
	Height: number,
	Anim_Idle: number,
	Anim_Walk: number,
	-- Anim_Walk 클립 재생 배율. 1.5면 150% 속도로 재생합니다. 유닛 이동 속도는 Speed 입니다.
	Anim_Walk_Speed: number,
	Anim_Attack: number,
	-- 공격 애니 Y 값. 애셋 아이디가 아니며 0 이거나 음수일 수 있습니다.
	Anim_AttackY: number,
	-- 공격 애니 재생 중 데미지가 들어가는 비율(0~1). 0.5면 애니의 중간입니다.
	HitTime: number,
	-- 빈 칸이면 근거리 임팩트 없음. 양수면 그 값을 파티클 크기에 곱합니다. 0 이면 재생하지 않습니다.
	HitImpact: number?,
	-- Enum.Material 이름. 빈 칸이면 모델 원본 Material 을 유지합니다.
	Material: Enum.Material?,
	-- Material 이 있을 때 대상 MeshPart 에 칠하는 Color3. 빈 칸이면 색은 유지합니다.
	MaterialColor: Color3?,
	-- 재질을 입힐 MeshPart 이름. 빈 칸이면 재질을 적용하지 않습니다.
	MaterialMesh: MaterialMeshTarget?,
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
