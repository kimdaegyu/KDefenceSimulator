--!strict
--[[
	ApiUsageMeter (Server)
	역할: 분당 호출 횟수만 메모리에 모았다가 서버 스크립트 Attribute 로 남깁니다.
	      DataStore, Remote, 유저 데이터는 쓰지 않습니다. Attribute 이름은 Meter_ 로 시작합니다.
]]

local ApiUsageMeter = {}

local counts: { [string]: number } = {}
local published: { [string]: boolean } = {}
local started = false

local function publish()
	for name in published do
		if counts[name] == nil then
			script:SetAttribute("Meter_" .. name, 0)
		end
	end
	for name, value in counts do
		published[name] = true
		script:SetAttribute("Meter_" .. name, value)
	end
	table.clear(counts)
end

local function ensureLoop()
	if started then
		return
	end
	started = true
	task.spawn(function()
		while true do
			task.wait(60)
			publish()
		end
	end)
end

function ApiUsageMeter.add(name: string, amount: number?)
	local delta = if amount ~= nil then amount else 1
	if delta == 0 then
		return
	end
	counts[name] = (counts[name] or 0) + delta
	ensureLoop()
end

function ApiUsageMeter.snapshot(): { [string]: number }
	local copy: { [string]: number } = {}
	for name, value in counts do
		copy[name] = value
	end
	return copy
end

return ApiUsageMeter
