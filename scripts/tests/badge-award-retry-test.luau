-- Prepend BadgeAwardRetry.luau with its final `return BadgeAwardRetry` removed.
-- 타이머 슬롯은 TitleService 와 같습니다. 플레이어당 하나이고, 새 지급이 시작되면 이전 예약을 취소합니다.
-- 콜백은 세대가 같을 때만 지급을 다시 시작합니다.
local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
		return
	end
	failures += 1
	print("FAIL " .. message)
end

check(BadgeAwardRetry.RetryDelays[1] == 5, "first retry waits 5 seconds")
check(BadgeAwardRetry.RetryDelays[2] == 30, "second retry waits 30 seconds")
check(BadgeAwardRetry.RetryDelays[3] == 120, "third retry waits 120 seconds")
check(BadgeAwardRetry.RetryDelays[4] == nil, "there is no fourth retry delay")

local function contains(text: string, part: string): boolean
	return string.find(text, part, 1, true) ~= nil
end

local hasCalls = 0
local status, reason = BadgeAwardRetry.resolve(function()
	return true
end, function()
	hasCalls += 1
	return false
end)
check(status == "awarded" and reason == "" and hasCalls == 0, "successful award does not query ownership")

status, reason = BadgeAwardRetry.resolve(function()
	return false
end, function()
	hasCalls += 1
	return true
end)
check(status == "owned" and reason == "" and hasCalls == 1, "false award with ownership is complete")

status, reason = BadgeAwardRetry.resolve(function()
	error("award broke")
end, function()
	hasCalls += 1
	return true
end)
check(status == "owned" and hasCalls == 2, "thrown award with ownership is complete")

status, reason = BadgeAwardRetry.resolve(function()
	return false
end, function()
	return false
end)
check(status == "failed" and contains(reason, "AwardBadgeAsync") and contains(reason, "보유하지 않습니다."), "rejected award stays ungranted when the player does not own it")

status, reason = BadgeAwardRetry.resolve(function()
	error("award broke")
end, function()
	error("has broke")
end)
check(status == "failed" and contains(reason, "award broke") and contains(reason, "has broke"), "both failures stay ungranted and keep both reasons")

local function harness()
	local clock = 0
	local left = false
	local session = BadgeAwardRetry.newSession()
	local links = {}
	local calls = {}
	local saved = {}
	local exhausted = {}
	local failed = {}
	local active = 0
	local maxActive = 0
	local schedules = 0
	local timer = nil
	local awardImpl = function(_link)
		return false, "down"
	end

	local deps
	local function schedule(result)
		timer = nil
		if not result.Started or result.Left or result.RetryIn == nil or result.TimerGeneration == nil then
			return
		end
		schedules += 1
		timer = {
			due = clock + result.RetryIn,
			generation = result.TimerGeneration,
		}
	end

	local function award()
		timer = nil
		local result = BadgeAwardRetry.drive(session, deps)
		if not result.Started or result.Left or left then
			timer = nil
			return result
		end
		schedule(result)
		return result
	end

	local function fire()
		if timer == nil or clock < timer.due then
			return false
		end
		local generation = timer.generation
		timer = nil
		if not BadgeAwardRetry.acceptTimer(session, generation) then
			return false
		end
		BadgeAwardRetry.disarm(session)
		local result = BadgeAwardRetry.drive(session, deps)
		if result.Started and not result.Left and not left then
			schedule(result)
		end
		return true
	end

	deps = {
		now = function()
			return clock
		end,
		left = function()
			return left
		end,
		userId = function()
			return 4242
		end,
		links = function()
			local copy = {}
			for _, link in links do
				table.insert(copy, { TitleId = link.TitleId, BadgeId = link.BadgeId })
			end
			return copy
		end,
		tryAward = function(link)
			active += 1
			if active > maxActive then
				maxActive = active
			end
			table.insert(calls, { BadgeId = link.BadgeId, Clock = clock })
			local ok, value, extra = pcall(awardImpl, link)
			active -= 1
			if not ok then
				error(value)
			end
			return value, extra
		end,
		markGranted = function(ids)
			for _, titleId in ids do
				saved[titleId] = true
			end
		end,
		onFailed = function(info)
			table.insert(failed, info)
		end,
		onExhausted = function(info)
			table.insert(exhausted, info)
		end,
	}

	return {
		setClock = function(value)
			clock = value
		end,
		setLinks = function(value)
			links = value
		end,
		setAward = function(fn)
			awardImpl = fn
		end,
		calls = calls,
		saved = saved,
		exhausted = exhausted,
		failed = failed,
		maxActive = function()
			return maxActive
		end,
		timer = function()
			return timer
		end,
		schedules = function()
			return schedules
		end,
		award = award,
		fire = fire,
		leave = function()
			left = true
			timer = nil
			BadgeAwardRetry.clear(session)
		end,
		rejoin = function()
			left = false
			session = BadgeAwardRetry.newSession()
		end,
		session = function()
			return session
		end,
		clearCalls = function()
			table.clear(calls)
		end,
	}
end

local function callIds(calls): { number }
	local ids = {}
	for _, call in calls do
		table.insert(ids, call.BadgeId)
	end
	return ids
end

-- 첫 실패 뒤 API 가 돌아오면 같은 접속에서 저장됩니다.
local recovery = harness()
recovery.setLinks({ { TitleId = 1, BadgeId = 10 } })
local down = true
recovery.setAward(function()
	if down then
		return false, "Service unavailable"
	end
	return true, ""
end)
local first = recovery.award()
check(first.Started and first.RetryIn == 5, "first failure schedules the 5 second retry")
check(#recovery.calls == 1 and recovery.saved[1] ~= true, "failed award is not saved")
check(recovery.fire() == false, "retry does not run before 5 seconds")
recovery.setClock(4)
check(recovery.fire() == false, "retry does not run at 4 seconds")
recovery.setClock(5)
down = false
check(recovery.fire() == true, "retry runs at 5 seconds")
check(#recovery.calls == 2 and recovery.calls[2].BadgeId == 10, "recovered badge is awarded once more")
check(recovery.saved[1] == true, "recovered badge is saved")
check(recovery.timer() == nil and #recovery.exhausted == 0, "recovered badge does not schedule another retry")
check(recovery.fire() == false and #recovery.calls == 2, "a second timer fire does not award again")

-- 지급 응답은 실패했지만 이미 보유 중이면 완료하고 재시도하지 않습니다.
local owned = harness()
owned.setLinks({ { TitleId = 1, BadgeId = 10 } })
local ownedHasCalls = 0
owned.setAward(function()
	local ownedStatus = BadgeAwardRetry.resolve(function()
		return false
	end, function()
		ownedHasCalls += 1
		return true
	end)
	return ownedStatus ~= "failed", ""
end)
local ownedResult = owned.award()
check(ownedResult.RetryIn == nil and owned.saved[1] == true and ownedHasCalls == 1, "confirmed ownership is saved without a retry")
owned.clearCalls()
owned.award()
check(#owned.calls == 0, "confirmed ownership is not sent to the API again")

-- 두 배지 중 하나만 실패하면 성공한 배지는 다시 호출하지 않습니다.
local partial = harness()
partial.setLinks({
	{ TitleId = 1, BadgeId = 10 },
	{ TitleId = 2, BadgeId = 20 },
})
partial.setAward(function(link)
	if link.BadgeId == 10 then
		return true, ""
	end
	return false, "badge 20 down"
end)
partial.award()
local partialIds = callIds(partial.calls)
check(partialIds[1] == 10 and partialIds[2] == 20, "one failure still awards the other badge in the same pass")
check(partial.saved[1] == true and partial.saved[2] ~= true, "only the successful badge is saved")
partial.clearCalls()
partial.setClock(5)
check(partial.fire() == true, "failed badge retries after 5 seconds")
partialIds = callIds(partial.calls)
check(#partialIds == 1 and partialIds[1] == 20, "retry calls only the failed badge even if the saved list is stale")

-- 예외가 난 배지도 같은 패스의 다른 배지를 막지 않습니다.
local isolated = harness()
isolated.setLinks({
	{ TitleId = 1, BadgeId = 10 },
	{ TitleId = 2, BadgeId = 20 },
})
isolated.setAward(function(link)
	if link.BadgeId == 10 then
		error("boom")
	end
	return true, ""
end)
isolated.award()
local isolatedIds = callIds(isolated.calls)
check(isolatedIds[1] == 10 and isolatedIds[2] == 20 and isolated.saved[2] == true, "an API exception does not block the next badge")
check(#isolated.failed == 1 and contains(isolated.failed[1].Reason, "boom"), "the exception is kept as the retry reason")

-- 대기 중 새 타이틀은 기존 타이머를 기다리지 않고, 실패한 배지의 간격은 유지됩니다.
local stagger = harness()
stagger.setLinks({ { TitleId = 1, BadgeId = 10 } })
stagger.setAward(function()
	return false, "down"
end)
local staleResult = stagger.award()
local staleGeneration = staleResult.TimerGeneration
stagger.setClock(3)
stagger.setLinks({
	{ TitleId = 1, BadgeId = 10 },
	{ TitleId = 2, BadgeId = 20 },
})
stagger.clearCalls()
local schedulesBefore = stagger.schedules()
stagger.award()
check(callIds(stagger.calls)[1] == 20 and #stagger.calls == 1, "a new badge is awarded immediately during another badge's wait")
check(not BadgeAwardRetry.acceptTimer(stagger.session(), staleGeneration), "the old timer cannot start a second run")
check(stagger.timer().due == 5, "the earlier badge keeps its original retry time")
check(stagger.schedules() == schedulesBefore + 1, "the player still has one timer")
stagger.clearCalls()
stagger.setClock(5)
stagger.fire()
check(#stagger.calls == 1 and stagger.calls[1].BadgeId == 10, "only the badge whose interval elapsed is retried")
check(stagger.timer().due == 8, "the newer badge retries on its own 5 second interval")
stagger.clearCalls()
stagger.setClock(8)
stagger.fire()
check(#stagger.calls == 1 and stagger.calls[1].BadgeId == 20, "the newer badge is retried when its own interval elapses")

-- 지급 작업은 한 번에 하나이고, 진행 중 요청은 같은 작업이 이어서 처리합니다.
local nested = harness()
nested.setLinks({ { TitleId = 1, BadgeId = 10 } })
local nestedStarted = true
nested.setAward(function(link)
	if link.BadgeId == 10 then
		nested.setLinks({
			{ TitleId = 1, BadgeId = 10 },
			{ TitleId = 2, BadgeId = 20 },
		})
		local queued = nested.award()
		nestedStarted = queued.Started
		return false, "down"
	end
	return true, ""
end)
nested.award()
check(nestedStarted == false, "a request during an award does not start a second run")
check(nested.maxActive() == 1, "only one award call is active")
local nestedIds = callIds(nested.calls)
check(nestedIds[1] == 10 and nestedIds[2] == 20 and nested.saved[2] == true, "the queued title is awarded by the run already in progress")
check(nested.saved[1] ~= true and nested.timer().due == 5, "the failed badge still waits for its first retry")

-- 세 번의 재시도가 모두 실패하면 그 배지만 이번 접속의 자동 재시도를 끝냅니다.
local exhausted = harness()
exhausted.setLinks({ { TitleId = 7, BadgeId = 77 } })
local attempt = 0
exhausted.setAward(function()
	attempt += 1
	return false, "reason-" .. tostring(attempt)
end)
exhausted.award()
exhausted.setClock(5)
exhausted.fire()
exhausted.setClock(35)
exhausted.fire()
exhausted.setClock(155)
exhausted.fire()
check(#exhausted.calls == 4 and #exhausted.exhausted == 1, "the badge is tried once plus three retries")
local finalInfo = exhausted.exhausted[1]
local finalMessage = BadgeAwardRetry.exhaustionMessage(finalInfo)
check(finalInfo.UserId == 4242 and finalInfo.TitleId == 7 and finalInfo.BadgeId == 77, "the final log names the user, title, and badge")
check(finalInfo.Attempts == 4 and finalInfo.Reason == "reason-4", "the final log records the attempt count and last reason")
check(contains(finalMessage, "UserId=4242") and contains(finalMessage, "TitleId=7") and contains(finalMessage, "BadgeId=77"), "the server message includes the ids")
check(contains(finalMessage, "Attempts=4") and contains(finalMessage, "Reason=reason-4"), "the server message includes the attempt count and reason")
local callsAtStop = #exhausted.calls
exhausted.setClock(10000)
exhausted.award()
check(#exhausted.calls == callsAtStop and exhausted.timer() == nil, "an exhausted badge is not retried again this session")

-- 마지막 재시도에서 복구되면 종료 로그 없이 저장됩니다.
local lastChance = harness()
lastChance.setLinks({ { TitleId = 1, BadgeId = 10 } })
local lastAttempt = 0
lastChance.setAward(function()
	lastAttempt += 1
	if lastAttempt < 4 then
		return false, "still down"
	end
	return true, ""
end)
lastChance.award()
lastChance.setClock(5)
lastChance.fire()
lastChance.setClock(35)
lastChance.fire()
lastChance.setClock(155)
lastChance.fire()
check(lastChance.saved[1] == true and #lastChance.exhausted == 0 and lastChance.timer() == nil, "the third retry can still save the badge")

-- 대기 중 퇴장하면 타이머가 지급하지 않고, 재접속하면 다시 대상이 됩니다.
local lifecycle = harness()
lifecycle.setLinks({
	{ TitleId = 1, BadgeId = 10 },
	{ TitleId = 2, BadgeId = 20 },
})
lifecycle.setAward(function(link)
	if link.BadgeId == 20 then
		return true, ""
	end
	return false, "down"
end)
lifecycle.award()
check(lifecycle.saved[2] == true and lifecycle.timer() ~= nil, "a mixed award leaves one retry timer")
lifecycle.leave()
lifecycle.setClock(5)
check(lifecycle.fire() == false, "leaving cancels the pending retry")
local callsAfterLeave = #lifecycle.calls
lifecycle.rejoin()
lifecycle.setLinks({ { TitleId = 1, BadgeId = 10 } })
lifecycle.setAward(function()
	return true, ""
end)
lifecycle.award()
check(#lifecycle.calls == callsAfterLeave + 1 and lifecycle.saved[1] == true, "rejoin awards the badge that reached no saved grant")
check(lifecycle.maxActive() == 1, "leave and rejoin do not overlap award work")

-- 한도에 닿은 배지는 다음 접속에서만 다시 지급 대상입니다.
local rejoinExhausted = harness()
rejoinExhausted.setLinks({ { TitleId = 3, BadgeId = 30 } })
rejoinExhausted.setAward(function()
	return false, "down"
end)
rejoinExhausted.award()
rejoinExhausted.setClock(5)
rejoinExhausted.fire()
rejoinExhausted.setClock(35)
rejoinExhausted.fire()
rejoinExhausted.setClock(155)
rejoinExhausted.fire()
check(#rejoinExhausted.exhausted == 1, "the session stops after the third retry")
rejoinExhausted.leave()
rejoinExhausted.rejoin()
rejoinExhausted.clearCalls()
rejoinExhausted.setClock(0)
rejoinExhausted.award()
check(#rejoinExhausted.calls == 1 and rejoinExhausted.calls[1].BadgeId == 30, "the next session tries the exhausted badge again")

-- 지급할 배지가 없으면 타이머를 만들지 않습니다.
local empty = harness()
empty.award()
check(#empty.calls == 0 and empty.timer() == nil, "no pending badge does nothing")

print(`badge-award-retry: {passed} passed, {failures} failed`)
if failures > 0 then
	error("badge-award-retry test failed")
end
