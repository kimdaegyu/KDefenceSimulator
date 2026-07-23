--!strict
--[[
	TimeUtil
	역할: Lobby / Game 등 유니버스 내 모든 Place에서 동일하게 사용하는 현재 시간 조회 유틸리티.
	      Workspace:GetServerTimeNow()를 사용해 서버·클라이언트·Place 간 시간을 동기화합니다.

	사용 예:
	  local TimeUtil = require(ReplicatedStorage.Shared.TimeUtil)
	  local utc = TimeUtil.getCurrentTime()      -- UTC+0
	  local kst = TimeUtil.getCurrentTimeKst()   -- UTC+9 (한국 시간)
	  print(utc.iso, kst.iso)
]]

export type CurrentTime = {
	unix: number,
	dateTime: DateTime,
	iso: string,
}

local TimeUtil = {}

-- 한국 표준시(KST)는 일광절약시간 없이 항상 UTC+9
local KST_OFFSET_SECONDS = 9 * 60 * 60

local function formatComponents(year: number, month: number, day: number, hour: number, minute: number, second: number): string
	return string.format("%04d-%02d-%02d %02d:%02d:%02d", year, month, day, hour, minute, second)
end

local function formatUtc(dateTime: DateTime): string
	local utc = dateTime:ToUniversalTime()
	return formatComponents(utc.Year, utc.Month, utc.Day, utc.Hour, utc.Minute, utc.Second)
end

local function formatKst(unix: number): string
	-- unix에 +9시간을 더한 뒤 UTC 컴포넌트를 읽으면 KST 벽시계와 동일합니다.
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

-- UTC+0 기준 현재 시간
function TimeUtil.getCurrentTime(): CurrentTime
	local unix = TimeUtil.getCurrentUnixTime()
	local dateTime = DateTime.fromUnixTimestamp(unix)

	return {
		unix = unix,
		dateTime = dateTime,
		iso = formatUtc(dateTime),
	}
end

-- UTC+9 (한국 표준시) 기준 현재 시간
function TimeUtil.getCurrentTimeKst(): CurrentTime
	local unix = TimeUtil.getCurrentUnixTime()
	local dateTime = DateTime.fromUnixTimestamp(unix)

	return {
		unix = unix,
		dateTime = dateTime,
		iso = formatKst(unix),
	}
end

function TimeUtil.formatCurrentTime(format: string, locale: string?): string
	local dateTime = TimeUtil.getCurrentDateTime()
	return dateTime:FormatLocalTime(format, locale or "en-us")
end

return TimeUtil
