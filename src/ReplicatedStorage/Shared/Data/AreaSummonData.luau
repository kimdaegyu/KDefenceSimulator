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

return AreaSummonData
