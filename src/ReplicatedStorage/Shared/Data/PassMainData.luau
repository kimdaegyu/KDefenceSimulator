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

PassMainData.Schedules = {} :: { [number]: PassSchedule }
local loaded, loadError = pcall(function()
	local schedules = DataLoader.loadPassMainRows()
	for _, schedule in schedules do
		for _, stamp in { schedule.StartDate, schedule.EndDate } do
			local year = math.floor(stamp / 10000)
			local month = math.floor(stamp / 100) % 100
			local day = stamp % 100
			local parts = DateTime.fromUniversalTime(year, month, day):ToUniversalTime()
			assert(parts.Year == year and parts.Month == month and parts.Day == day, "Invalid pass calendar date")
		end
	end
	PassMainData.Schedules = schedules
end)
PassMainData.Available = loaded
if not loaded then
	warn(`[PassMainData] 패스 기능 비활성화; 기존 기록 보존: {loadError}`)
end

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
