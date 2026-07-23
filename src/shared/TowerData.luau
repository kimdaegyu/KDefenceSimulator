--!strict
--[[
	TowerData
	역할: 타워 종류별 스탯을 ReplicatedStorage.Shared.Data.TowerData(CSV)에서 로드합니다.
	      표시 이름(NameKey)은 LocalizationTable 키이며, Localization 모듈로 번역 문자열을 조회합니다.

	데이터 편집: src/shared/TowerDataSheet.csv (Id, NameKey, Cost, Range, Damage, FireRate)
]]

local Localization = require(script.Parent:WaitForChild("Localization"))
local DataLoader = require(script.Parent:WaitForChild("DataLoader"))

export type TowerStats = {
	NameKey: string,
	Cost: number,
	Range: number,
	Damage: number,
	FireRate: number,
}

local TowerData = {}

TowerData.Towers = DataLoader.loadTowerRows()

function TowerData.getTower(towerId: string): TowerStats?
	return TowerData.Towers[towerId]
end

function TowerData.getAllTowerIds(): { string }
	local ids = {}
	for id in TowerData.Towers do
		table.insert(ids, id)
	end
	table.sort(ids)
	return ids
end

function TowerData.getLocalizedName(towerId: string, player: Player?): string?
	local tower = TowerData.getTower(towerId)
	if tower == nil then
		return nil
	end

	return Localization.getTextAsync(tower.NameKey, player)
end

return TowerData
