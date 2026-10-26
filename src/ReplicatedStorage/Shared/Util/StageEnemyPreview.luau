--!strict
--[[
	StageEnemyPreview
	역할: AreaStageData 한 스테이지의 출현 아이콘 슬롯을 만듭니다.
	      BossId 가 0보다 크면 보스 슬롯을 앞에 두고, 이어서 SummonUnits 를 정의 순서대로 둡니다.
	      보스와 같은 UnitId 가 일반 목록에 있어도 합치지 않습니다.
	      일반 목록 안의 같은 UnitId 만 처음 나온 순서를 유지해 하나 남깁니다.
	      SummonUnits 는 유닛 Id 배열입니다. 레벨은 호출하는 쪽이 빼고 넘깁니다.
]]

export type EnemySlot = {
	UnitId: number,
	IsBoss: boolean,
}

export type StageEnemySource = {
	BossId: number,
	SummonUnits: { number },
}

local StageEnemyPreview = {}

function StageEnemyPreview.build(source: StageEnemySource?): { EnemySlot }
	local slots: { EnemySlot } = {}
	if source == nil then
		return slots
	end

	if source.BossId > 0 then
		table.insert(slots, {
			UnitId = source.BossId,
			IsBoss = true,
		})
	end

	local seenNormal: { [number]: boolean } = {}
	for _, unitId in source.SummonUnits do
		if unitId > 0 and seenNormal[unitId] ~= true then
			seenNormal[unitId] = true
			table.insert(slots, {
				UnitId = unitId,
				IsBoss = false,
			})
		end
	end

	return slots
end

-- 8칸 이하는 4열, 그보다 많으면 5열입니다. 행 크기는 호출하는 쪽이 같은 정사각형으로 맞춥니다.
function StageEnemyPreview.columnCount(slotCount: number): number
	if slotCount > 8 then
		return 5
	end
	return 4
end

return StageEnemyPreview
