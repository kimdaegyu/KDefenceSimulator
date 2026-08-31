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

-- DateTime:ToUniversalTime() 은 타입 정의상 { any } 라서 필드 접근이 막힙니다.
-- 실제 반환값은 아래 구조이므로 여기서 한 번만 형변환해 씁니다.
export type DateParts = {
	Year: number,
	Month: number,
	Day: number,
	Hour: number,
	Minute: number,
	Second: number,
	Millisecond: number,
}

local TimeUtil = {}

local KST_OFFSET_SECONDS = 9 * 60 * 60

local function toUniversalParts(dateTime: DateTime): DateParts
	return dateTime:ToUniversalTime() :: any
end

local function formatComponents(year: number, month: number, day: number, hour: number, minute: number, second: number): string
	return string.format("%04d-%02d-%02d %02d:%02d:%02d", year, month, day, hour, minute, second)
end

local function formatUtc(dateTime: DateTime): string
	local utc = toUniversalParts(dateTime)
	return formatComponents(utc.Year, utc.Month, utc.Day, utc.Hour, utc.Minute, utc.Second)
end

local function formatKst(unix: number): string
	local kstAsUtc = toUniversalParts(DateTime.fromUnixTimestamp(unix + KST_OFFSET_SECONDS))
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

--[[
	오늘 날짜(UTC)를 YYYYMMDD 정수로 돌려줍니다. 예) 20260823
	일일 초기화처럼 '날짜가 바뀌었는지'를 비교할 때 씁니다.
]]
function TimeUtil.getUtcDateStamp(): number
	local utc = toUniversalParts(TimeUtil.getCurrentDateTime())
	return utc.Year * 10000 + utc.Month * 100 + utc.Day
end

--[[
	다음 UTC 0시까지 남은 초. 일일 보상 UI 를 날짜 경계에서 다시 그릴 때 씁니다.
]]
function TimeUtil.getSecondsUntilNextUtcMidnight(): number
	local utc = toUniversalParts(TimeUtil.getCurrentDateTime())
	local elapsed = utc.Hour * 3600 + utc.Minute * 60 + utc.Second + utc.Millisecond / 1000
	return math.max(0.05, 86400 - elapsed)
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
