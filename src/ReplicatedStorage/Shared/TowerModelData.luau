--!strict
--[[
	TowerModelData
	역할: 타워 R15 BlockAvatar 외형·애니메이션 Config. TowerModelDataSheet.csv에서 로드합니다.
]]

local DataLoader = require(script.Parent:WaitForChild("DataLoader"))

export type TowerModelStats = {
	ShirtID: number,
	PantsID: number,
	FaceID: number,
	AccessoryIDs: { number },
	Scale: number,
	Anim_Idle: number,
	Anim_Walk: number,
	Anim_Attack: number,
	Anim_Death: number,
	ProjectileID: string?,
}

local TowerModelData = {}

TowerModelData.Models = DataLoader.loadTowerModelRows()

function TowerModelData.getModel(towerId: string): TowerModelStats?
	return TowerModelData.Models[towerId]
end

function TowerModelData.getAllModelIds(): { string }
	local ids = {}
	for id in TowerModelData.Models do
		table.insert(ids, id)
	end
	table.sort(ids)
	return ids
end

return TowerModelData
