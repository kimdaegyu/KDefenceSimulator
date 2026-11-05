--!strict
-- Studio: require(game.ReplicatedStorage.Shared.Tests.TimeUtilTest).run()
local Shared = script.Parent.Parent
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))

local TimeUtilTest = {}

local function isClock(text: string): boolean
	return string.match(text, "^%d%d:%d%d:%d%d$") ~= nil
end

function TimeUtilTest.run()
	local failures = {}
	local function check(ok: boolean, message: string)
		if not ok then
			table.insert(failures, message)
		end
	end

	check(TimeUtil.formatCountdownHms(5 * 3600 + 23 * 60 + 18) == "05:23:18", "formats HH:MM:SS")
	check(TimeUtil.formatCountdownHms(61) == "00:01:01", "pads each field to two digits")
	check(TimeUtil.formatCountdownHms(0.4) == "00:00:00", "a fraction under one second shows zero")
	check(TimeUtil.formatCountdownHms(86400) == "24:00:00", "an exact day is 24:00:00")
	check(TimeUtil.formatCountdownHms(86399) == "23:59:59", "one second under a day")
	check(TimeUtil.formatCountdownHms(-0.4) == "23:59:59", "a fraction past the boundary rolls forward")
	check(TimeUtil.formatCountdownHms(-1) == "23:59:59", "one negative second rolls forward")
	check(TimeUtil.formatCountdownHms(-86400) == "24:00:00", "an exact missed day is the next full day")
	check(string.find(TimeUtil.formatCountdownHms(-4), "-", 1, true) == nil, "negative input does not render a minus")
	check(isClock(TimeUtil.formatCountdownHms(86401)), "a second over a day stays two digits")

	check(TimeUtil.formatDailyResetCountdown(nil) == "--:--:--", "missing time is a placeholder")
	check(TimeUtil.formatDailyResetCountdown(0) == "--:--:--", "unsynced server time is a placeholder")
	check(TimeUtil.formatDailyResetCountdown(0 / 0) == "--:--:--", "NaN time is a placeholder")
	check(TimeUtil.isServerUnixReady(0) == false, "zero is not server time")
	check(TimeUtil.isServerUnixReady(1_700_000_000) == true, "a real unix time is ready")

	-- 2026-11-06 00:00:00 UTC. 기기 시간대와 무관한 Unix 시각입니다.
	local midnight = DateTime.fromUniversalTime(2026, 11, 6, 0, 0, 0, 0).UnixTimestamp
	check(midnight == 1793923200, "UTC midnight ignores the device time zone")
	check(TimeUtil.dateStampFromUnix(midnight) == 20261106, "the sweep date uses the same UTC instant")
	check(TimeUtil.dateStampFromUnix(midnight - 1) == 20261105, "one second before UTC midnight is the previous date")
	check(TimeUtil.getUtcMidnightUnix(midnight) == midnight, "midnight maps to itself")
	check(TimeUtil.getSecondsUntilDailyReset(midnight) == 86400, "at reset the next reset is one day away")
	check(TimeUtil.formatDailyResetCountdown(midnight) == "24:00:00", "the reset instant is not negative")
	check(TimeUtil.formatDailyResetCountdown(midnight - 1) == "00:00:01", "one second before reset")
	check(TimeUtil.formatDailyResetCountdown(midnight + 1) == "23:59:59", "one second after reset starts the next day")
	check(TimeUtil.getSecondsUntilDailyReset(midnight + 1) > 0, "after the boundary the remainder stays positive")

	local afternoon = DateTime.fromUniversalTime(2026, 11, 5, 18, 36, 42, 0).UnixTimestamp
	check(TimeUtil.formatDailyResetCountdown(afternoon) == "05:23:18", "example countdown uses the next UTC midnight")
	check(TimeUtil.getUtcMidnightUnix(afternoon) == midnight - 86400, "afternoon still belongs to that UTC date")

	-- 2026-11-06 15:00 UTC 는 KST 자정입니다. 일일 보상은 여기서 초기화하지 않습니다.
	local kstMidnight = DateTime.fromUniversalTime(2026, 11, 6, 15, 0, 0, 0).UnixTimestamp
	check(TimeUtil.formatDailyResetCountdown(kstMidnight) == "09:00:00", "KST midnight is not the daily reset")

	for offset = -3, 3 do
		local text = TimeUtil.formatDailyResetCountdown(midnight + offset)
		check(isClock(text), `boundary offset {offset} stays HH:MM:SS`)
		check(string.find(text, "-", 1, true) == nil, `boundary offset {offset} has no minus`)
	end

	if #failures > 0 then
		error(`[TimeUtilTest] {#failures} failed: {table.concat(failures, " | ")}`)
	end
	print("[TimeUtilTest] passed")
end

return TimeUtilTest
