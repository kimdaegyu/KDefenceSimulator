--!strict
--[[
	AreaStageData
	역할: 지역·스테이지별 Tower Tier / 클리어 골드 / 입장 구슬 / Red 타워·소환 유닛·시작 에너지 / 보스 Config. AreaStageDataSheet.xlsx에서 로드합니다.
	      Red 유닛 레벨은 TowerTier, 에너지 충전 시간은 TowerTierDataSheet.EnergyGetSec 를 사용합니다.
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

return AreaStageData
