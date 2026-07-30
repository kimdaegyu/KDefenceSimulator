--!strict
--[[
	TimeUtil
	역할: 모든 Place에서 동일하게 사용하는 현재 시간 조회 유틸리티.
]]

export type CurrentTime = {
	unix: number,
	dateTime: DateTime,
	iso: string,
}

local TimeUtil = {}

local KST_OFFSET_SECONDS = 9 * 60 * 60

local function formatComponents(year: number, month: number, day: number, hour: number, minute: number, second: number): string
	return string.format("%04d-%02d-%02d %02d:%02d:%02d", year, month, day, hour, minute, second)
end

local function formatUtc(dateTime: DateTime): string
	local utc = dateTime:ToUniversalTime()
	return formatComponents(utc.Year, utc.Month, utc.Day, utc.Hour, utc.Minute, utc.Second)
end

local function formatKst(unix: number): string
	local kstAsUtc = DateTime.fromUnixTimestamp(unix + KST_OFFSET_SECONDS):ToUniversalTime()
	return formatComponents(
		kstAsUtc.Year,
		kstAsUtc.Month,
		kstAsUtc.Day,
		kstAsUtc.Hour,
		kstAsUtc.Minute,
		kstAsUtc.Second
	)
end

function TimeUtil.getCurrentUnixTime(): number
	return workspace:GetServerTimeNow()
end

function TimeUtil.getCurrentDateTime(): DateTime
	return DateTime.fromUnixTimestamp(TimeUtil.getCurrentUnixTime())
end

function TimeUtil.getCurrentTime(): CurrentTime
	local unix = TimeUtil.getCurrentUnixTime()
	local dateTime = DateTime.fromUnixTimestamp(unix)

	return {
		unix = unix,
		dateTime = dateTime,
		iso = formatUtc(dateTime),
	}
end

function TimeUtil.getCurrentTimeKst(): CurrentTime
	local unix = TimeUtil.getCurrentUnixTime()
	local dateTime = DateTime.fromUnixTimestamp(unix)

	return {
		unix = unix,
		dateTime = dateTime,
		iso = formatKst(unix),
	}
end

return TimeUtil
