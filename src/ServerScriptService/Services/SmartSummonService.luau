--!strict
--[[
	SmartSummonService
	매치 토큰, Red 에너지, 스냅샷 기록, 결정 스케줄러.
	InGameService를 require하지 않고 context로만 전장을 봅니다.
]]

local SmartSummonConfig = require(script.Parent:WaitForChild("SmartSummonConfig"))
local SmartSummonPolicy = require(script.Parent:WaitForChild("SmartSummonPolicy"))

export type BattlefieldUnit = SmartSummonPolicy.BattlefieldUnit
export type TowerView = SmartSummonPolicy.TowerView
export type UnitRecord = SmartSummonPolicy.UnitRecord

export type Battlefield = {
	Units: { BattlefieldUnit },
	RedTower: TowerView?,
	BlueTower: TowerView?,
	Remaining: number,
}

export type SpawnOrderResult = {
	Ok: boolean,
	SpawnedIds: { number },
	Failure: string?,
}

export type SmartSummonContext = {
	MatchToken: number,
	ManualStep: boolean?,
	Diagnostics: boolean?,
	Ability: number,
	RedStartEnergy: number,
	EnergyGetSec: number,
	AllowedIds: { number },
	Units: { UnitRecord },
	AdvantageDamageRate: number?,
	LightDarkDamageRate: number?,
	Seed: number?,
	isTokenCurrent: () -> boolean,
	isPlaying: () -> boolean,
	now: () -> number,
	getBattlefield: () -> Battlefield,
	spawnOrder: (unitId: number, summonCount: number, stamp: number) -> SpawnOrderResult,
	publishEnergy: ((energy: number, remainder: number) -> ())?,
	trace: ((message: string) -> ())?,
}

export type DebugState = {
	Running: boolean,
	MatchToken: number,
	Energy: number,
	Remainder: number,
	Active: boolean,
	State: string,
	Reason: string,
	SummonCount: number,
	DecisionCount: number,
	PlanCancelled: string?,
	Failure: string?,
	LastDecisionMs: number,
	RefundCount: number,
	DiscardedEnergy: number,
}

local SmartSummonService = {}

local running = false
local activeToken = 0
local context: SmartSummonContext? = nil
local energyState: SmartSummonPolicy.EnergyState? = nil
local rolesById: { [number]: SmartSummonPolicy.UnitRoleProfile } = {}
local allowed: { SmartSummonPolicy.UnitRoleProfile } = {}
local history: { SmartSummonPolicy.Snapshot } = {}
local plan: SmartSummonPolicy.Plan? = nil
local stateName = "Observe"
local stateEnteredAt = 0
local threatClearSince: number? = nil
local lastDefendExitAt: number? = nil
local recentOrders: { number } = {}
local failedUntil: { [number]: number } = {}
local lastSummonAt = -1
local seed = 1
local nextDecisionAt = 0
local dirty = false
local previousAttackers = 0
local summonCount = 0
local decisionCount = 0
local lastReason = ""
local lastCancel: string? = nil
local lastFailure: string? = nil
local lastDecisionMs = 0
local refundCount = 0
local discardedEnergy = 0
local lastTraceKey = ""
local summonLock = false

local function trace(message: string)
	local current = context
	if current == nil or current.Diagnostics ~= true then
		return
	end
	if message == lastTraceKey then
		return
	end
	lastTraceKey = message
	if current.trace ~= nil then
		current.trace(message)
	else
		-- print(`[SmartSummon] {message}`)
	end
end

local function publish()
	local current = context
	if current == nil or energyState == nil or current.publishEnergy == nil then
		return
	end
	current.publishEnergy(energyState.Energy, energyState.Remainder)
end

local function resetMatch(current: SmartSummonContext, now: number)
	energyState = SmartSummonPolicy.beginEnergy(current.RedStartEnergy, now, SmartSummonConfig.RedMaxEnergy)
	energyState.Active = current.isPlaying()
	table.clear(history)
	plan = nil
	stateName = "Observe"
	stateEnteredAt = now
	threatClearSince = nil
	lastDefendExitAt = nil
	table.clear(recentOrders)
	table.clear(failedUntil)
	lastSummonAt = -1
	seed = current.Seed or 1
	nextDecisionAt = now
	dirty = false
	previousAttackers = 0
	summonCount = 0
	decisionCount = 0
	lastReason = ""
	lastCancel = nil
	lastFailure = nil
	lastDecisionMs = 0
	refundCount = 0
	discardedEnergy = 0
	lastTraceKey = ""
	summonLock = false
	rolesById = SmartSummonPolicy.classifyUnits(current.Units)
	table.clear(allowed)
	local seen: { [number]: boolean } = {}
	for _, unitId in current.AllowedIds do
		local role = rolesById[unitId]
		if role ~= nil and not seen[unitId] then
			seen[unitId] = true
			table.insert(allowed, role)
		end
	end
end

local function rememberSnapshot(snapshot: SmartSummonPolicy.Snapshot, now: number)
	table.insert(history, snapshot)
	while #history > 1 and now - history[1].Time > SmartSummonConfig.SnapshotHistorySeconds do
		table.remove(history, 1)
	end
end

local function observedSnapshot(now: number, reactionDelay: number): SmartSummonPolicy.Snapshot?
	local limit = now - reactionDelay
	local selected: SmartSummonPolicy.Snapshot? = nil
	for _, snapshot in history do
		if snapshot.Time <= limit and (selected == nil or snapshot.Time > selected.Time) then
			selected = snapshot
		end
	end
	return selected
end

local function profileById(unitId: number): SmartSummonPolicy.UnitRoleProfile?
	for _, role in allowed do
		if role.Id == unitId then
			return role
		end
	end
	return nil
end

local function executeSummon(unitId: number, decision: SmartSummonPolicy.Decision, now: number)
	local current = context
	local role = profileById(unitId)
	if current == nil or energyState == nil or role == nil or summonLock then
		return
	end
	if energyState.Energy < role.ReqEnergy then
		lastReason = "waiting-for-energy"
		return
	end
	if not current.isTokenCurrent() or not current.isPlaying() then
		return
	end

	local token = activeToken
	local spent = SmartSummonPolicy.trySpend(energyState, role.ReqEnergy)
	if spent == nil then
		lastReason = "waiting-for-energy"
		return
	end
	energyState = spent
	summonLock = true
	local callOk, result = pcall(function()
		return current.spawnOrder(unitId, role.SummonUnitCount, token)
	end)
	summonLock = false

	if activeToken ~= token or context ~= current or not running then
		lastFailure = "stale-match"
		trace(`stale-match token={token} unit={unitId}`)
		return
	end

	local failed = not callOk or typeof(result) ~= "table" or result.Ok ~= true
	if failed then
		energyState = SmartSummonPolicy.refundEnergy(energyState, role.ReqEnergy, SmartSummonConfig.RedMaxEnergy)
		refundCount += 1
		failedUntil[unitId] = now + SmartSummonConfig.FailedCandidateRetrySeconds
		lastFailure = if callOk and result ~= nil then (result :: any).Failure or "spawn-failed" else "exception"
		lastReason = lastFailure or "spawn-failed"
		trace(`fail unit={unitId} reason={lastReason} refunds={refundCount} energy={energyState.Energy}`)
		publish()
		return
	end

	lastSummonAt = now
	summonCount += 1
	table.insert(recentOrders, unitId)
	while #recentOrders > 3 do
		table.remove(recentOrders, 1)
	end
	local spawnedIds = (result :: any).SpawnedIds
	if decision.AdvancePlan and decision.Plan ~= nil then
		plan = decision.Plan
		if plan.LeaderUnitId == unitId and plan.LeaderInstanceId == nil and spawnedIds ~= nil and spawnedIds[1] ~= nil then
			plan.LeaderInstanceId = spawnedIds[1]
		end
		plan.NextIndex += 1
		if plan.NextIndex > #plan.Orders then
			plan = nil
		end
	else
		plan = decision.Plan
	end
	lastReason = decision.Reason
	trace(`summon unit={unitId} count={role.SummonUnitCount} cost={role.ReqEnergy} energy={energyState.Energy} reason={decision.Reason}`)
	publish()
end

local function bundleReady(now: number): boolean
	if plan == nil or energyState == nil then
		return false
	end
	local saveReady = plan.Kind == "Save" and plan.TargetCost ~= nil and energyState.Energy >= plan.TargetCost
	if plan.NextIndex <= 1 and not saveReady then
		return false
	end
	local order = plan.Orders[plan.NextIndex]
	if order == nil then
		return false
	end
	local role = rolesById[order.UnitId]
	if role == nil or energyState.Energy < role.ReqEnergy then
		return false
	end
	if lastSummonAt >= 0 and now - lastSummonAt < SmartSummonConfig.BundleInterval then
		return false
	end
	return true
end

local function lethalThreat(snapshot: SmartSummonPolicy.Snapshot): boolean
	if snapshot.RedTowerAttackers > 0 then
		return true
	end
	return snapshot.DefenseEnemyCount > 0
		and snapshot.DefenseEnemyEta <= SmartSummonConfig.EmergencyEtaSeconds
		and snapshot.RedTowerHpRatio <= SmartSummonConfig.EmergencyTowerHpRatio
end

function SmartSummonService.step(now: number)
	local current = context
	if not running or current == nil or energyState == nil then
		return
	end
	if activeToken ~= current.MatchToken or not current.isTokenCurrent() then
		running = false
		return
	end

	local playing = current.isPlaying()
	energyState.Active = playing
	local nextState, discarded = SmartSummonPolicy.accrueEnergy(energyState, now, current.EnergyGetSec, SmartSummonConfig.RedMaxEnergy)
	energyState = nextState
	discardedEnergy += discarded
	publish()
	if not playing then
		return
	end

	local battlefield = current.getBattlefield()
	local snapshotStarted = os.clock()
	local snapshot = SmartSummonPolicy.buildSnapshot(battlefield.Units, battlefield.RedTower, battlefield.BlueTower, rolesById, now)
	local snapshotMs = math.max(0, (os.clock() - snapshotStarted) * 1000)
	rememberSnapshot(snapshot, now)

	local abilityProfile = SmartSummonConfig.getProfile(current.Ability)
	if abilityProfile == nil then
		return
	end
	if snapshot.RedTowerAttackers > previousAttackers or lethalThreat(snapshot) then
		dirty = true
	end
	previousAttackers = snapshot.RedTowerAttackers
	if not dirty and bundleReady(now) and plan ~= nil then
		local order = plan.Orders[plan.NextIndex]
		if order ~= nil then
			executeSummon(order.UnitId, {
				State = stateName,
				StateEnteredAt = stateEnteredAt,
				Action = "Summon",
				UnitId = order.UnitId,
				Reason = "bundle",
				Plan = plan,
				PlanCancelled = nil,
				AdvancePlan = true,
				Seed = seed,
				ThreatClearSince = threatClearSince,
				LastDefendExitAt = lastDefendExitAt,
				SavePurpose = plan.Purpose,
				SaveTargetCost = plan.TargetCost,
				SaveDeadline = plan.Deadline,
			}, now)
			return
		end
	end
	if not dirty and now < nextDecisionAt then
		return
	end
	dirty = false
	nextDecisionAt = now + abilityProfile.DecisionInterval

	local started = os.clock()
	local observed = observedSnapshot(now, abilityProfile.ReactionDelay)
	local decision = SmartSummonPolicy.decide({
		Now = now,
		Ability = current.Ability,
		Seed = seed,
		Energy = energyState.Energy,
		EnergyGetSec = current.EnergyGetSec,
		Allowed = allowed,
		RolesById = rolesById,
		Live = snapshot,
		Observed = observed,
		HistoryReady = observed ~= nil,
		Plan = plan,
		RecentOrders = recentOrders,
		FailedUntil = failedUntil,
		LastSummonAt = lastSummonAt,
		AliveRedUnits = snapshot.RedCount,
		State = stateName,
		StateEnteredAt = stateEnteredAt,
		ThreatClearSince = threatClearSince,
		LastDefendExitAt = lastDefendExitAt,
		MatchRemaining = battlefield.Remaining,
		AdvantageDamageRate = current.AdvantageDamageRate,
		LightDarkDamageRate = current.LightDarkDamageRate,
	})
	lastDecisionMs = snapshotMs + math.max(0, (os.clock() - started) * 1000)
	decisionCount += 1
	if lastDecisionMs > SmartSummonConfig.DecisionBudgetMs and plan ~= nil and decision.Reason ~= "defend" then
		lastReason = "budget"
		trace(`budget ms={lastDecisionMs} kept={plan.Kind}`)
		return
	end
	seed = decision.Seed
	stateName = decision.State
	stateEnteredAt = decision.StateEnteredAt
	threatClearSince = decision.ThreatClearSince
	lastDefendExitAt = decision.LastDefendExitAt
	if decision.PlanCancelled ~= nil then
		lastCancel = decision.PlanCancelled
		trace(`cancel {decision.PlanCancelled}`)
	end
	if decision.Action ~= "Summon" then
		plan = decision.Plan
		lastReason = decision.Reason
		if decision.Reason == "save" or decision.Reason == "waiting-for-energy" or decision.Reason == "no-legal-candidate" then
			trace(`{decision.Reason} energy={energyState.Energy}/{SmartSummonConfig.RedMaxEnergy} target={decision.SaveTargetCost} deadline={decision.SaveDeadline} state={decision.State}`)
		end
		return
	end
	if decision.UnitId == nil then
		return
	end
	executeSummon(decision.UnitId, decision, now)
end

function SmartSummonService.notifyTowerThreat()
	dirty = true
end

function SmartSummonService.start(nextContext: SmartSummonContext)
	if running and activeToken == nextContext.MatchToken then
		return
	end
	if running then
		SmartSummonService.stop(activeToken)
	end
	context = nextContext
	activeToken = nextContext.MatchToken
	running = true
	print(`[SmartSummon] mode={SmartSummonConfig.Mode} ability={nextContext.Ability} redMax={SmartSummonConfig.RedMaxEnergy}`)
	resetMatch(nextContext, nextContext.now())
	publish()

	if nextContext.ManualStep == true then
		return
	end
	SmartSummonService.step(nextContext.now())
	local token = nextContext.MatchToken
	local schedulerOk, schedulerErr = pcall(function()
		if typeof(task) ~= "table" or typeof(task.spawn) ~= "function" then
			error("no-scheduler")
		end
		task.spawn(function()
			while running and activeToken == token do
				task.wait(SmartSummonConfig.SchedulerInterval)
				if running and activeToken == token then
					local current = context
					local now = if current ~= nil then current.now() else os.clock()
					SmartSummonService.step(now)
				end
			end
		end)
	end)
	if not schedulerOk and string.find(tostring(schedulerErr), "no-scheduler", 1, true) == nil then
		warn(`[SmartSummon] scheduler failed: {schedulerErr}`)
	end
end

function SmartSummonService.stop(matchToken: number)
	if running and matchToken ~= activeToken then
		return
	end
	if not running and matchToken ~= activeToken then
		return
	end
	running = false
	plan = nil
	dirty = false
	summonLock = false
	if energyState ~= nil then
		energyState.Active = false
	end
	stateName = "Observe"
end

function SmartSummonService.getDebugState(): DebugState
	return {
		Running = running,
		MatchToken = activeToken,
		Energy = if energyState ~= nil then energyState.Energy else 0,
		Remainder = if energyState ~= nil then energyState.Remainder else 0,
		Active = if energyState ~= nil then energyState.Active else false,
		State = stateName,
		Reason = lastReason,
		SummonCount = summonCount,
		DecisionCount = decisionCount,
		PlanCancelled = lastCancel,
		Failure = lastFailure,
		LastDecisionMs = lastDecisionMs,
		RefundCount = refundCount,
		DiscardedEnergy = discardedEnergy,
	}
end

return SmartSummonService
