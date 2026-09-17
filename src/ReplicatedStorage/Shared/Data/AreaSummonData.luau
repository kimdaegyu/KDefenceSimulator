--!strict
--[[
	AreaSummonData
	역할: 지역별 유닛 소환 Config. AreaSummonDataSheet.xlsx에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type AreaSummonEntry = DataLoader.AreaSummonEntry

local AreaSummonData = {}

AreaSummonData.Areas = DataLoader.loadAreaSummonRows()

function AreaSummonData.getAreaSummons(areaId: number): { AreaSummonEntry }?
	return AreaSummonData.Areas[areaId]
end

function AreaSummonData.getEarlyUnitIds(areaId: number, maxSummonSec: number): { number }
	local summons = AreaSummonData.getAreaSummons(areaId)
	if summons == nil then
		return {}
	end

	local unitIds: { number } = {}
	local seen: { [number]: boolean } = {}
	for _, entry in summons do
		if entry.SummonSec <= maxSummonSec then
			local unitId = entry.UnitId
			if unitId > 0 and not seen[unitId] then
				seen[unitId] = true
				table.insert(unitIds, unitId)
			end
		end
	end

	return unitIds
end

function AreaSummonData.getAllUnitIds(areaId: number): { number }
	local summons = AreaSummonData.getAreaSummons(areaId)
	if summons == nil then
		return {}
	end

	local unitIds: { number } = {}
	local seen: { [number]: boolean } = {}
	for _, entry in summons do
		local unitId = entry.UnitId
		if unitId > 0 and not seen[unitId] then
			seen[unitId] = true
			table.insert(unitIds, unitId)
		end
	end

	return unitIds
end

return AreaSummonData
