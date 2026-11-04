--!strict
--[[
	BadgeAwardRetry
	역할: 타이틀에 연결된 로블록스 배지 지급의 재시도 규칙입니다.
	      BadgeService 호출과 저장은 서버가 주입합니다.

	한 배지는 즉시 1회를 시도하고, 실패하면 5초, 30초, 120초 간격으로 최대 3회 더 시도합니다.
	네 번째 시도까지 실패하면 그 배지만 이번 접속의 자동 재시도를 끝냅니다.
	다른 배지와 새로 얻은 타이틀은 이 대기 때문에 막히지 않습니다.
]]

export type BadgeTarget = {
	TitleId: number,
	BadgeId: number,
}

export type AwardStatus = "awarded" | "owned" | "failed"

export type FailureInfo = {
	UserId: number,
	TitleId: number,
	BadgeId: number,
	Attempts: number,
	Reason: string,
}

export type AwardDeps = {
	now: () -> number,
	left: () -> boolean,
	userId: () -> number,
	links: () -> { BadgeTarget },
	tryAward: (BadgeTarget) -> (boolean, string),
	markGranted: ({ number }) -> (),
	onFailed: ((FailureInfo) -> ())?,
	onExhausted: (FailureInfo) -> (),
	onError: ((any) -> ())?,
}

export type DriveResult = {
	Started: boolean,
	Left: boolean,
	RetryIn: number?,
	TimerGeneration: number?,
}

export type Session = {
	Running: boolean,
	Rerun: boolean,
	Generation: number,
	TimerArmed: boolean,
	TimerGeneration: number,
	TimerDueAt: number?,
	NextAttemptAt: { [string]: number },
	Attempts: { [string]: number },
	Exhausted: { [string]: boolean },
	Granted: { [string]: boolean },
}

local RETRY_DELAYS = { 5, 30, 120 }

local BadgeAwardRetry = {}

BadgeAwardRetry.RetryDelays = RETRY_DELAYS

local function key(titleId: number): string
	return tostring(titleId)
end

local function idleResult(started: boolean, left: boolean): DriveResult
	return {
		Started = started,
		Left = left,
		RetryIn = nil,
		TimerGeneration = nil,
	}
end

function BadgeAwardRetry.newSession(): Session
	return {
		Running = false,
		Rerun = false,
		Generation = 0,
		TimerArmed = false,
		TimerGeneration = 0,
		TimerDueAt = nil,
		NextAttemptAt = {},
		Attempts = {},
		Exhausted = {},
		Granted = {},
	}
end

function BadgeAwardRetry.clear(session: Session)
	session.Running = false
	session.Rerun = false
	session.Generation += 1
	session.TimerArmed = false
	session.TimerGeneration = 0
	session.TimerDueAt = nil
	session.NextAttemptAt = {}
	session.Attempts = {}
	session.Exhausted = {}
	session.Granted = {}
end

function BadgeAwardRetry.disarm(session: Session)
	session.TimerArmed = false
	session.TimerDueAt = nil
end

function BadgeAwardRetry.acceptTimer(session: Session, generation: number): boolean
	return session.TimerArmed == true
		and session.TimerGeneration == generation
		and session.Generation == generation
		and not session.Running
end

function BadgeAwardRetry.exhaustionMessage(info: FailureInfo): string
	return `로블록스 배지 자동 재시도를 종료합니다. UserId={info.UserId} TitleId={info.TitleId} BadgeId={info.BadgeId} Attempts={info.Attempts} Reason={info.Reason}`
end

-- 지급 호출이 성공하면 보유 조회는 하지 않습니다. 예외나 false 만 보유 조회로 확인합니다.
function BadgeAwardRetry.resolve(awardAsync: () -> boolean, hasAsync: () -> boolean): (AwardStatus, string)
	local awardOk, awarded = pcall(awardAsync)
	if awardOk and awarded == true then
		return "awarded", ""
	end

	local hasOk, owns = pcall(hasAsync)
	if hasOk and owns == true then
		return "owned", ""
	end

	local awardDetail = if awardOk then "AwardBadgeAsync 가 false 를 반환했습니다." else tostring(awarded)
	local hasDetail = if not hasOk
		then `보유 조회 실패: {tostring(owns)}`
		elseif owns == false then "보유하지 않습니다."
		else "보유 조회 결과가 없습니다."
	return "failed", `{awardDetail} {hasDetail}`
end

local function selectDue(session: Session, links: { BadgeTarget }, now: number): { BadgeTarget }
	local due = {}
	for _, link in links do
		local idKey = key(link.TitleId)
		if session.Granted[idKey] == true or session.Exhausted[idKey] == true then
			continue
		end
		local nextAt = session.NextAttemptAt[idKey]
		if nextAt ~= nil and nextAt > now then
			continue
		end
		table.insert(due, link)
	end
	return due
end

local function noteSuccess(session: Session, titleId: number)
	local idKey = key(titleId)
	session.Granted[idKey] = true
	session.NextAttemptAt[idKey] = nil
	session.Exhausted[idKey] = nil
end

local function noteFailure(session: Session, deps: AwardDeps, link: BadgeTarget, now: number, reason: string)
	local idKey = key(link.TitleId)
	local attempts = (session.Attempts[idKey] or 0) + 1
	session.Attempts[idKey] = attempts
	local info: FailureInfo = {
		UserId = deps.userId(),
		TitleId = link.TitleId,
		BadgeId = link.BadgeId,
		Attempts = attempts,
		Reason = reason,
	}
	local delay = RETRY_DELAYS[attempts]
	if delay == nil then
		session.Exhausted[idKey] = true
		session.NextAttemptAt[idKey] = nil
		deps.onExhausted(info)
		return
	end
	session.NextAttemptAt[idKey] = now + delay
	if deps.onFailed ~= nil then
		deps.onFailed(info)
	end
end

local function runPass(session: Session, deps: AwardDeps)
	if deps.left() then
		return
	end
	local due = selectDue(session, deps.links(), deps.now())
	local confirmed = {}
	for _, link in due do
		if deps.left() then
			break
		end
		local callOk, awarded, reason = pcall(deps.tryAward, link)
		if callOk and awarded == true then
			noteSuccess(session, link.TitleId)
			table.insert(confirmed, link.TitleId)
		else
			local failureReason = if callOk
				then (if type(reason) == "string" then reason else "지급에 실패했습니다.")
				else tostring(awarded)
			noteFailure(session, deps, link, deps.now(), failureReason)
		end
	end
	if #confirmed == 0 then
		return
	end
	local saveOk, saveErr = pcall(deps.markGranted, confirmed)
	if not saveOk and deps.onError ~= nil then
		deps.onError(saveErr)
	end
end

local function computeDelay(session: Session, links: { BadgeTarget }, now: number): number?
	local alive: { [string]: boolean } = {}
	for _, link in links do
		alive[key(link.TitleId)] = true
	end

	local drop = {}
	local soonest: number? = nil
	for idKey, at in session.NextAttemptAt do
		if not alive[idKey] or session.Exhausted[idKey] == true or session.Granted[idKey] == true then
			table.insert(drop, idKey)
		else
			local dueAt = if at < now then now else at
			if soonest == nil or dueAt < soonest then
				soonest = dueAt
			end
		end
	end
	for _, idKey in drop do
		session.NextAttemptAt[idKey] = nil
	end
	if soonest == nil then
		return nil
	end
	return soonest - now
end

local function finishLeft(session: Session): DriveResult
	session.Running = false
	BadgeAwardRetry.clear(session)
	return idleResult(true, true)
end

function BadgeAwardRetry.drive(session: Session, deps: AwardDeps): DriveResult
	if session.Running then
		session.Rerun = true
		return idleResult(false, false)
	end
	if deps.left() then
		BadgeAwardRetry.clear(session)
		return idleResult(true, true)
	end

	session.Running = true
	session.Generation += 1
	session.TimerArmed = false
	local generation = session.Generation

	while true do
		if deps.left() then
			return finishLeft(session)
		end
		session.Rerun = false
		local passOk, passErr = pcall(runPass, session, deps)
		if not passOk and deps.onError ~= nil then
			deps.onError(passErr)
		end
		if deps.left() then
			return finishLeft(session)
		end
		if session.Rerun then
			continue
		end

		local now = deps.now()
		local pending = deps.links()
		if deps.left() then
			return finishLeft(session)
		end
		if session.Rerun then
			continue
		end

		local delay = computeDelay(session, pending, now)
		session.Running = false
		if session.Rerun and session.Generation == generation and not deps.left() then
			return BadgeAwardRetry.drive(session, deps)
		end
		if session.Generation ~= generation or deps.left() then
			return idleResult(true, deps.left())
		end
		if delay == nil then
			session.TimerArmed = false
			session.TimerDueAt = nil
			return idleResult(true, false)
		end
		session.TimerArmed = true
		session.TimerGeneration = session.Generation
		session.TimerDueAt = now + delay
		return {
			Started = true,
			Left = false,
			RetryIn = delay,
			TimerGeneration = session.TimerGeneration,
		}
	end
end

return BadgeAwardRetry
