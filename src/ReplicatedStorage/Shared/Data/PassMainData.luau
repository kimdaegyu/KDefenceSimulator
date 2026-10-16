--!strict
--[[
	PassMainData
	역할: 패스 기간 Config. PassMainDataSheet.xlsx에서 로드합니다.
	      Id 는 PassDataSheet.Id, StartDate·EndDate 는 YYYYMMDD 정수입니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type PassSchedule = DataLoader.PassSchedule

local PassMainData = {}

PassMainData.Schedules = DataLoader.loadPassMainRows()

function PassMainData.getSchedule(passId: number): PassSchedule?
	return PassMainData.Schedules[passId]
end

function PassMainData.getAllPassIds(): { number }
	local passIds = {}
	for passId in PassMainData.Schedules do
		table.insert(passIds, passId)
	end
	table.sort(passIds)
	return passIds
end

return PassMainData
