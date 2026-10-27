--!strict
--[[
	AreaStageData
	역할: 지역·스테이지별 Tower Tier / 클리어 골드 / 첫 클리어 보상 / 입장 구슬 / Red 타워·소환 유닛·시작 에너지 / 보스 Config. AreaStageDataSheet.xlsx에서 로드합니다.
	      소환 유닛 레벨은 SummonUnits 의 (UnitId:Level) 입니다. Red 타워 레벨은 TowerTier 입니다. Blue 에너지 충전 시간은 TowerTierDataSheet.EnergyGetSec 이고, Red 에너지 충전 시간은 그 시간에 EnergyGetRate 를 곱합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type AreaStageEntry = DataLoader.AreaStageEntry

local AreaStageData = {}

AreaStageData.Stages = DataLoader.loadAreaStageRows()

local stagesByArea: { [number]: { [number]: AreaStageEntry } } = {}
local maxStageByArea: { [number]: number } = {}

for _, entry in AreaStageData.Stages do
	if stagesByArea[entry.AreaId] == nil then
		stagesByArea[entry.AreaId] = {}
	end
	stagesByArea[entry.AreaId][entry.StageId] = entry

	local currentMax = maxStageByArea[entry.AreaId] or 0
	if entry.StageId > currentMax then
		maxStageByArea[entry.AreaId] = entry.StageId
	end
end

function AreaStageData.getMaxStage(areaId: number): number
	return maxStageByArea[areaId] or 0
end

function AreaStageData.getById(id: number): AreaStageEntry?
	return AreaStageData.Stages[id]
end

function AreaStageData.getStage(areaId: number, stageId: number): AreaStageEntry?
	local areaStages = stagesByArea[areaId]
	if areaStages == nil then
		return nil
	end

	return areaStages[stageId]
end

-- 시트 Id 가 비어 있는 구간이 있어도, 그 지역의 StageId 만 숫자 순으로 돌려줍니다.
function AreaStageData.getSortedStages(areaId: number): { AreaStageEntry }
	local areaStages = stagesByArea[areaId]
	local stages: { AreaStageEntry } = {}
	if areaStages == nil then
		return stages
	end

	for _, entry in areaStages do
		table.insert(stages, entry)
	end
	table.sort(stages, function(left: AreaStageEntry, right: AreaStageEntry)
		return left.StageId < right.StageId
	end)
	return stages
end

function AreaStageData.getSummonUnitIds(entry: AreaStageEntry): { number }
	local ids = table.create(#entry.SummonUnits)
	for index, summon in entry.SummonUnits do
		ids[index] = summon.UnitId
	end
	return ids
end

function AreaStageData.getSummonLevel(entry: AreaStageEntry, unitId: number): number?
	for _, summon in entry.SummonUnits do
		if summon.UnitId == unitId then
			return summon.Level
		end
	end
	return nil
end

return AreaStageData
