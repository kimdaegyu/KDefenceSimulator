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
-- 넘겨받은 Unix 시각의 UTC 날짜. 소탕 한 건은 이 값과 패스 기간을 같은 시각으로 판정합니다.
function TimeUtil.dateStampFromUnix(unix: number): number
	local utc = toUniversalParts(DateTime.fromUnixTimestamp(unix))
	return utc.Year * 10000 + utc.Month * 100 + utc.Day
end

function TimeUtil.getUtcDateStamp(): number
	return TimeUtil.dateStampFromUnix(TimeUtil.getCurrentUnixTime())
end

--[[
	다음 UTC 0시까지 남은 초. 일일 보상 UI 를 날짜 경계에서 다시 그릴 때 씁니다.
	설정창 카운트다운은 formatDailyResetCountdown 을 씁니다. 이 값은 경계 직후를
	넘긴 뒤에 다시 그리도록 최소 0.05초를 남깁니다.
]]
function TimeUtil.getSecondsUntilNextUtcMidnight(): number
	local utc = toUniversalParts(TimeUtil.getCurrentDateTime())
	local elapsed = utc.Hour * 3600 + utc.Minute * 60 + utc.Second + utc.Millisecond / 1000
	return math.max(0.05, 86400 - elapsed)
end

local DAY_SECONDS = 86400
local COUNTDOWN_PLACEHOLDER = "--:--:--"

-- GetServerTimeNow 가 아직 0이면 기기 시각으로 대신 세지 않습니다.
function TimeUtil.isServerUnixReady(unix: number): boolean
	return typeof(unix) == "number" and unix == unix and unix > 0 and unix < math.huge
end

-- 일일 보상 LastDailyReset 과 같은 다음 UTC 0시입니다.
function TimeUtil.getNextDailyResetUnix(unix: number): number
	return TimeUtil.getUtcMidnightUnix(unix) + DAY_SECONDS
end

function TimeUtil.getSecondsUntilDailyReset(unix: number): number
	local remaining = TimeUtil.getNextDailyResetUnix(unix) - unix
	if remaining <= 0 then
		remaining += DAY_SECONDS
	end
	if remaining <= 0 then
		return DAY_SECONDS
	end
	return remaining
end

-- 음수와 하루를 넘긴 값은 다음 주기로 맞추고, HH:MM:SS 두 자리로 표시합니다.
function TimeUtil.formatCountdownHms(seconds: number): string
	if typeof(seconds) ~= "number" or seconds ~= seconds or seconds == math.huge or seconds == -math.huge then
		return COUNTDOWN_PLACEHOLDER
	end

	local whole = math.floor(seconds)
	if whole < 0 or whole > DAY_SECONDS then
		whole = whole % DAY_SECONDS
		if whole == 0 then
			whole = DAY_SECONDS
		end
	end

	local hours = math.floor(whole / 3600)
	local minutes = math.floor((whole % 3600) / 60)
	local secs = whole % 60
	return string.format("%02d:%02d:%02d", hours, minutes, secs)
end

function TimeUtil.formatDailyResetCountdown(unix: number?): string
	if unix == nil or not TimeUtil.isServerUnixReady(unix) then
		return COUNTDOWN_PLACEHOLDER
	end

	local ok, remaining = pcall(TimeUtil.getSecondsUntilDailyReset, unix)
	if not ok or typeof(remaining) ~= "number" then
		return COUNTDOWN_PLACEHOLDER
	end
	return TimeUtil.formatCountdownHms(remaining)
end

-- 일일 보상과 같은 UTC 달력입니다. 요일은 Unix 일수와 1970-01-01(목)로 계산하고, 기기 시간대는 쓰지 않습니다.
-- 반환값은 그 주의 월요일 00:00 UTC 까지 지난 일수입니다.
local function utcDaysFromMonday(midnightUnix: number): number
	local days = math.floor(midnightUnix / 86400)
	local sundayBased = (4 + days) % 7
	local weekday = sundayBased + 1
	if weekday == 1 then
		return 6
	end
	return weekday - 2
end

function TimeUtil.getUtcMidnightUnix(unix: number): number
	local parts = toUniversalParts(DateTime.fromUnixTimestamp(unix))
	return DateTime.fromUniversalTime(parts.Year, parts.Month, parts.Day, 0, 0, 0, 0).UnixTimestamp
end

-- 일일 초기화와 같은 UTC에서 이번 주 월요일 00:00 의 Unix 시각입니다.
function TimeUtil.getUtcWeekStartUnix(unix: number): number
	local midnight = TimeUtil.getUtcMidnightUnix(unix)
	return midnight - utcDaysFromMonday(midnight) * 86400
end

-- 이번 주 월요일(UTC)을 YYYYMMDD 로 돌려줍니다. 속성 던전 주차 식별자입니다.
function TimeUtil.getUtcWeekId(unix: number): number
	local parts = toUniversalParts(DateTime.fromUnixTimestamp(TimeUtil.getUtcWeekStartUnix(unix)))
	return parts.Year * 10000 + parts.Month * 100 + parts.Day
end

-- 다음 월요일 00:00 UTC. 속성 던전 초기화 시각과 GUI 타이머가 이 값을 함께 씁니다.
function TimeUtil.getNextUtcWeekResetUnix(unix: number): number
	return TimeUtil.getUtcWeekStartUnix(unix) + 7 * 86400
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
