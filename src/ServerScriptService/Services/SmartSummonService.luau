--!strict
--[[
	SmartSummonService
	매치 토큰, Red 에너지, 스냅샷 기록, 결정 스케줄러.
	InGameService를 require하지 않고 context로만 전장을 봅니다.
]]

local SmartSummonConfig = require(script.Parent:WaitForChild("SmartSummonConfig"))
local SmartSummonPolicy = require(script.Parent:WaitForChild("SmartSummonPolicy"))
local IngameConstants = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("IngameConstants"))

export type BattlefieldUnit = SmartSummonPolicy.BattlefieldUnit
export type TowerView = SmartSummonPolicy.TowerView
export type UnitRecord = SmartSummonPolicy.UnitRecord

export type Battlefield = {
	Units: { BattlefieldUnit },
	RedTower: TowerView?,
	BlueTower: TowerView?,
	Remaining: number,
	RedTowers: { TowerView }?,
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
	OpeningEnergyTarget: number?,
	isTokenCurrent: () -> boolean,
	isPlaying: () -> boolean,
	now: () -> number,
	getBattlefield: () -> Battlefield,
	spawnOrder: (unitId: number, summonCount: number, stamp: number) -> SpawnOrderResult,
	publishEnergy: ((energy: number, remainder: number) -> ())?,
	trace: ((message: string) -> ())?,
}

export type WaveRecord = {
	Id: number,
	Orders: number,
	Bodies: number,
	OrdersDone: number,
	BodiesDone: number,
	Status: string,
	Reason: string,
	EnergySpent: number,
	FirstReveal: number?,
	LastReveal: number?,
	Tactical: string,
	JoinEta: number?,
	SiegeBodies: number,
	RangedBodies: number,
	MeleeBodies: number,
	FrontSiege: number,
	FrontRanged: number,
	MixReason: string,
	OpeningEnergyTarget: number?,
	LaunchEnergy: number?,
	ClearTowerId: number?,
	ClearHpRatio: number?,
	ClearGround: number?,
	ClearFly: number?,
	RevealOrder: { number },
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
	WaveLog: { WaveRecord },
	ActiveWave: WaveRecord?,
	OpeningEnergyTarget: number,
	ClearEnteredAt: number?,
	ClearFirstReveal: number?,
	ClearReleaseReason: string?,
	ElementalWindowCount: number,
	NextElementalAt: number,
	ElementalLimitReason: string?,
	OpeningAttackDone: boolean,
	InterceptAttackerId: number?,
	InterceptOrders: number,
	InterceptReason: string?,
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
local nextPlanId = 1
local waveLog: { WaveRecord } = {}
local activeWave: WaveRecord? = nil
local elementalReservations: { SmartSummonPolicy.ElementalReservation } = {}
local elementalRevealTimes: { number } = {}
local elementalLimitReason: string? = nil
local lastStepAt = 0
local latestSnapshot: SmartSummonPolicy.Snapshot? = nil
local openingAttackDone = false
local openingEnergyTarget = 0
local clearEnteredAt: number? = nil
local clearReleaseAt: number? = nil
local clearFirstRevealAt: number? = nil
local clearReleaseReason: string? = nil
local tacticalState = ""
local tacticalStateEntered = 0
local pendingFollow: SmartSummonPolicy.Plan? = nil
local pendingFollowAt = 0
local pendingLeader: number? = nil
local reservedBodies = 0

type PendingOrder = {
	UnitId: number,
	Left: number,
	Revealed: number,
	Cost: number,
	Refunded: boolean,
	Focus: boolean,
	Delay: number,
	Decision: SmartSummonPolicy.Decision,
}

local orderQueue: { PendingOrder } = {}
local deferredElementals: { PendingOrder } = {}
local revealConnection: any = nil

type InterceptLink = {
	Order: PendingOrder,
	SpawnedIds: { number },
	RevealedAt: number?,
}

local interceptLinks: { [number]: InterceptLink } = {}
local interceptOrders = 0
local interceptAttackerId: number? = nil
local interceptReason: string? = nil
local towerHits: { [number]: { Hp: number, HitAt: number? } } = {}

local function finishWave(status: string, reason: string)
	local wave = activeWave
	if wave == nil or wave.Status ~= "running" then
		return
	end
	wave.Status = status
	if reason ~= "" then
		wave.Reason = reason
	end
	table.insert(waveLog, wave)
	while #waveLog > 12 do
		table.remove(waveLog, 1)
	end
	activeWave = nil
end

local function noteWave(nextPlan: SmartSummonPolicy.Plan)
	if nextPlan.Id == nil or nextPlan.BodyCount == nil or nextPlan.Purpose ~= "wave" then
		return
	end
	if activeWave ~= nil and activeWave.Id == nextPlan.Id then
		return
	end
	if activeWave ~= nil then
		finishWave("replaced", "replan")
	end
	activeWave = {
		Id = nextPlan.Id,
		Orders = #nextPlan.Orders,
		Bodies = nextPlan.BodyCount,
		OrdersDone = 0,
		BodiesDone = 0,
		Status = "running",
		Reason = nextPlan.LaunchReason or nextPlan.Purpose or "wave",
		EnergySpent = 0,
		FirstReveal = nil,
		LastReveal = nil,
		Tactical = nextPlan.Tactical or "",
		JoinEta = nextPlan.FollowUpAt,
		SiegeBodies = nextPlan.SiegeBodies or 0,
		RangedBodies = nextPlan.RangedBodies or 0,
		MeleeBodies = nextPlan.MeleeBodies or 0,
		FrontSiege = nextPlan.FrontSiege or 0,
		FrontRanged = nextPlan.FrontRanged or 0,
		MixReason = nextPlan.MixReason or "",
		OpeningEnergyTarget = nextPlan.OpeningEnergyTarget,
		LaunchEnergy = nextPlan.LaunchEnergy,
		ClearTowerId = nextPlan.ClearTowerId,
		ClearHpRatio = nextPlan.ClearHpRatio,
		ClearGround = nextPlan.ClearGround,
		ClearFly = nextPlan.ClearFly,
		RevealOrder = {},
	}
	if nextPlan.Id >= nextPlanId then
		nextPlanId = nextPlan.Id + 1
	end
end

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
	nextPlanId = 1
	table.clear(waveLog)
	activeWave = nil
	table.clear(elementalReservations)
	table.clear(elementalRevealTimes)
	table.clear(deferredElementals)
	elementalLimitReason = nil
	lastStepAt = now
	latestSnapshot = nil
	openingAttackDone = false
	clearEnteredAt = nil
	clearReleaseAt = nil
	clearFirstRevealAt = nil
	clearReleaseReason = nil
	if current.OpeningEnergyTarget ~= nil then
		openingEnergyTarget = math.clamp(math.floor(current.OpeningEnergyTarget), SmartSummonConfig.OpeningEnergyTargetMin, SmartSummonConfig.OpeningEnergyTargetMax)
	elseif current.Ability >= SmartSummonConfig.WaveBundleMinAbility then
		openingEnergyTarget, seed = SmartSummonPolicy.rollOpeningEnergyTarget(seed)
	else
		openingEnergyTarget = 0
	end
	tacticalState = ""
	tacticalStateEntered = 0
	pendingFollow = nil
	pendingFollowAt = 0
	pendingLeader = nil
	reservedBodies = 0
	table.clear(orderQueue)
	table.clear(interceptLinks)
	interceptOrders = 0
	interceptAttackerId = nil
	interceptReason = nil
	table.clear(towerHits)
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

local function inboundSupport(): number
	local total = 0
	local function add(unitId: number, bodies: number)
		local role = rolesById[unitId]
		if role ~= nil and SmartSummonPolicy.isSupportRanged(role) then
			total += bodies
		end
	end
	for _, pending in orderQueue do
		add(pending.UnitId, pending.Left)
	end
	if pendingFollow ~= nil then
		for _, order in pendingFollow.Orders do
			local role = rolesById[order.UnitId]
			if role ~= nil then
				add(order.UnitId, role.SummonUnitCount)
			end
		end
	end
	return total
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
	if decision.Plan ~= nil then
		noteWave(decision.Plan)
	end
	local focus = decision.Plan ~= nil and decision.Plan.Purpose == "wave" and current.Ability >= SmartSummonConfig.WaveBundleMinAbility
	local delay = 0
	if decision.Plan ~= nil and decision.Plan.Orders[decision.Plan.NextIndex] ~= nil then
		delay = decision.Plan.Orders[decision.Plan.NextIndex].Delay
	end
	local queued: PendingOrder = {
		UnitId = unitId,
		Left = role.SummonUnitCount,
		Revealed = 0,
		Cost = role.ReqEnergy,
		Refunded = false,
		Focus = focus == true,
		Delay = delay,
		Decision = decision,
	}
	table.insert(orderQueue, queued)
	local attackerId = if decision.Plan ~= nil and decision.Plan.Tactical == "Intercept" then decision.Plan.InterceptAttackerId else nil
	if attackerId ~= nil then
		interceptLinks[attackerId] = { Order = queued, SpawnedIds = {} }
		interceptOrders += 1
	end
	reservedBodies += role.SummonUnitCount
	if activeWave ~= nil and decision.Plan ~= nil and activeWave.Id == decision.Plan.Id then
		activeWave.EnergySpent += role.ReqEnergy
	end
	if decision.AdvancePlan and decision.Plan ~= nil then
		plan = decision.Plan
		if plan.Purpose == "wave" then
			plan.Kind = "Wave"
			plan.Launching = true
		end
		plan.NextIndex += 1
	else
		plan = decision.Plan
	end
	lastReason = decision.Reason
	trace(`queue unit={unitId} count={role.SummonUnitCount} cost={role.ReqEnergy} energy={energyState.Energy} reason={decision.Reason}`)
	publish()
end

local function minSpawnInterval(): number
	return IngameConstants.Summon.MinSpawnIntervalSeconds
end

local function revealGap(pending: PendingOrder): number
	if pending.Revealed > 0 then
		return minSpawnInterval()
	end
	if pending.Focus then
		return math.max(minSpawnInterval(), pending.Delay)
	end
	return math.max(minSpawnInterval(), pending.Delay, SmartSummonConfig.BundleInterval)
end

local function intervalOpen(now: number, gap: number): boolean
	if lastSummonAt < 0 then
		return true
	end
	return now - lastSummonAt >= gap - 1e-4
end

local function isWaveElemental(unitId: number): boolean
	local current = context
	return current ~= nil
		and current.Ability >= SmartSummonConfig.WaveBundleMinAbility
		and SmartSummonConfig.isDefensiveElemental(unitId)
end

local function syncElementalWindow(now: number): { number }
	elementalRevealTimes = SmartSummonPolicy.pruneElementalReveals(
		elementalRevealTimes,
		now,
		SmartSummonConfig.ElementalSpawnWindowSeconds
	)
	return elementalRevealTimes
end

local function elementalWindowOpen(now: number): boolean
	local revealed = syncElementalWindow(now)
	return #revealed < SmartSummonConfig.ElementalSpawnMaxBodiesPerWindow
end

local function nextElementalLegalAt(now: number): number
	local revealed = syncElementalWindow(now)
	if #revealed < SmartSummonConfig.ElementalSpawnMaxBodiesPerWindow or revealed[1] == nil then
		return now
	end
	return revealed[1] + SmartSummonConfig.ElementalSpawnWindowSeconds
end

local function elementalThreatRemains(): boolean
	local snapshot = latestSnapshot
	if snapshot == nil then
		return true
	end
	return snapshot.RedTowerAttackers > 0 or snapshot.BlueNearRed > 0 or snapshot.EmergencyClear == true
end

local function refundPending(pending: PendingOrder)
	if pending.Revealed == 0 and not pending.Refunded and energyState ~= nil then
		energyState = SmartSummonPolicy.refundEnergy(energyState, pending.Cost, SmartSummonConfig.RedMaxEnergy)
		refundCount += 1
		pending.Refunded = true
		if activeWave ~= nil then
			activeWave.EnergySpent = math.max(0, activeWave.EnergySpent - pending.Cost)
		end
	end
	reservedBodies = math.max(0, reservedBodies - pending.Left)
end

local function dropWaitingElementals(reason: string)
	local dropped = #deferredElementals > 0
	while #deferredElementals > 0 do
		local pending = table.remove(deferredElementals, 1)
		if pending ~= nil then
			refundPending(pending)
		end
	end
	while plan ~= nil do
		local order = plan.Orders[plan.NextIndex]
		if order == nil or not isWaveElemental(order.UnitId) then
			break
		end
		plan.NextIndex += 1
		dropped = true
	end
	if dropped then
		elementalLimitReason = reason
		lastCancel = reason
		lastReason = reason
	end
end

local function onlyBlockedElementals(now: number): boolean
	if #orderQueue > 0 then
		return false
	end
	local waiting = #deferredElementals > 0
	if plan ~= nil and plan.Kind ~= "Save" then
		local order = plan.Orders[plan.NextIndex]
		if order ~= nil then
			if not isWaveElemental(order.UnitId) or elementalWindowOpen(now) then
				return false
			end
			waiting = true
		end
	end
	return waiting
end

local function tryFinishLaunch()
	if #orderQueue > 0 then
		return
	end
	if plan ~= nil and plan.Orders[plan.NextIndex] == nil then
		if plan.FollowUp ~= nil then
			pendingFollow = plan.FollowUp
			pendingFollowAt = plan.FollowUpAt or lastSummonAt
			pendingLeader = plan.LeaderUnitId
		end
		plan = nil
	end
	if plan == nil and activeWave ~= nil then
		finishWave("complete", activeWave.Reason)
	end
end

local function abortQueue(reason: string)
	local state = energyState
	if state == nil then
		table.clear(orderQueue)
		table.clear(deferredElementals)
		reservedBodies = 0
		return
	end
	local index = 1
	while index <= #orderQueue do
		local pending = orderQueue[index]
		if pending.Revealed == 0 and not pending.Refunded then
			state = SmartSummonPolicy.refundEnergy(state, pending.Cost, SmartSummonConfig.RedMaxEnergy)
			refundCount += 1
			pending.Refunded = true
			if activeWave ~= nil then
				activeWave.EnergySpent = math.max(0, activeWave.EnergySpent - pending.Cost)
			end
		end
		reservedBodies = math.max(0, reservedBodies - pending.Left)
		index += 1
	end
	while #deferredElementals > 0 do
		local pending = table.remove(deferredElementals, 1)
		if pending ~= nil and pending.Revealed == 0 and not pending.Refunded then
			state = SmartSummonPolicy.refundEnergy(state, pending.Cost, SmartSummonConfig.RedMaxEnergy)
			refundCount += 1
			pending.Refunded = true
			if activeWave ~= nil then
				activeWave.EnergySpent = math.max(0, activeWave.EnergySpent - pending.Cost)
			end
		end
		if pending ~= nil then
			reservedBodies = math.max(0, reservedBodies - pending.Left)
		end
	end
	energyState = state
	table.clear(orderQueue)
	lastReason = reason
end

local function revealDue(now: number): boolean
	local current = context
	local state = energyState
	if not running or current == nil or state == nil or summonLock then
		return true
	end
	local launching = plan ~= nil and plan.Purpose == "wave" and plan.Kind ~= "Save" and current.Ability >= SmartSummonConfig.WaveBundleMinAbility
	local defenseWait = (plan ~= nil and plan.Tactical == "Defend") or (#deferredElementals > 0 and deferredElementals[1].Decision.Plan ~= nil and deferredElementals[1].Decision.Plan.Tactical == "Defend")
	if defenseWait and not elementalThreatRemains() and (#deferredElementals > 0 or not elementalWindowOpen(now)) then
		dropWaitingElementals("elemental-window-cancel")
	end
	while orderQueue[1] ~= nil and isWaveElemental(orderQueue[1].UnitId) and not elementalWindowOpen(now) do
		local queuedPlan = orderQueue[1].Decision.Plan
		if queuedPlan ~= nil and queuedPlan.Tactical == "Defend" and not elementalThreatRemains() then
			dropWaitingElementals("elemental-window-cancel")
			break
		end
		local blocked = table.remove(orderQueue, 1)
		if blocked ~= nil then
			table.insert(deferredElementals, blocked)
			elementalLimitReason = "elemental-window"
			lastReason = "elemental-window"
		end
	end
	if orderQueue[1] == nil and #deferredElementals > 0 and elementalWindowOpen(now) then
		local ready = deferredElementals[1]
		local readyPlan = if ready ~= nil then ready.Decision.Plan else nil
		local defenseHold = readyPlan ~= nil and readyPlan.Tactical == "Defend"
		if ready ~= nil and (not defenseHold or elementalThreatRemains()) and intervalOpen(now, revealGap(ready)) then
			local resumed = table.remove(deferredElementals, 1)
			if resumed ~= nil then
				table.insert(orderQueue, 1, resumed)
			end
		end
	end
	if orderQueue[1] == nil and launching and plan ~= nil then
		local order = plan.Orders[plan.NextIndex]
		local nextRole = if order ~= nil then rolesById[order.UnitId] else nil
		local gap = minSpawnInterval()
		if order ~= nil then
			gap = math.max(gap, order.Delay)
		end
		local holdElemental = order ~= nil and isWaveElemental(order.UnitId) and (#deferredElementals > 0 or not elementalWindowOpen(now))
		if holdElemental then
			if plan.Tactical == "Defend" and not elementalThreatRemains() then
				dropWaitingElementals("elemental-window-cancel")
			else
				elementalLimitReason = "elemental-window"
				lastReason = "elemental-window"
			end
		end
		local alive = if latestSnapshot ~= nil then latestSnapshot.RedCount else 0
		if not holdElemental and order ~= nil and nextRole ~= nil and intervalOpen(now, gap) and state.Energy >= nextRole.ReqEnergy and alive + reservedBodies + nextRole.SummonUnitCount <= SmartSummonConfig.MaxRedAliveUnits then
			executeSummon(order.UnitId, {
				State = stateName,
				StateEnteredAt = stateEnteredAt,
				Action = "Summon",
				UnitId = order.UnitId,
				Reason = plan.LaunchReason or "wave",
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
			state = energyState or state
		end
	end
	local pending = orderQueue[1]
	if pending == nil then
		tryFinishLaunch()
		return true
	end
	if not intervalOpen(now, revealGap(pending)) then
		return true
	end
	local role = profileById(pending.UnitId)
	if role == nil then
		reservedBodies = math.max(0, reservedBodies - pending.Left)
		table.remove(orderQueue, 1)
		return true
	end
	local token = activeToken
	summonLock = true
	if isWaveElemental(pending.UnitId) and not elementalWindowOpen(now) then
		summonLock = false
		table.remove(orderQueue, 1)
		table.insert(deferredElementals, pending)
		elementalLimitReason = "elemental-window"
		lastReason = "elemental-window"
		return true
	end
	local callOk, result = pcall(function()
		return current.spawnOrder(pending.UnitId, 1, token)
	end)
	summonLock = false
	if activeToken ~= token or context ~= current or not running or energyState == nil then
		lastFailure = "stale-match"
		return false
	end
	local failed = not callOk or typeof(result) ~= "table" or result.Ok ~= true
	if failed then
		if pending.Revealed == 0 and not pending.Refunded then
			energyState = SmartSummonPolicy.refundEnergy(energyState, pending.Cost, SmartSummonConfig.RedMaxEnergy)
			refundCount += 1
			pending.Refunded = true
			if activeWave ~= nil then
				activeWave.EnergySpent = math.max(0, activeWave.EnergySpent - pending.Cost)
			end
		end
		failedUntil[pending.UnitId] = now + SmartSummonConfig.FailedCandidateRetrySeconds
		lastFailure = if callOk and result ~= nil then (result :: any).Failure or "spawn-failed" else "exception"
		lastReason = if pending.Decision.Reason == "emergency-clear" then "emergency-clear-prepare"
			elseif pending.Decision.Reason == "intercept" then "intercept-prepare"
			else (lastFailure or "spawn-failed")
		reservedBodies = math.max(0, reservedBodies - pending.Left)
		table.remove(orderQueue, 1)
		while #deferredElementals > 0 do
			local waiting = table.remove(deferredElementals, 1)
			if waiting ~= nil then
				refundPending(waiting)
			end
		end
		plan = nil
		pendingFollow = nil
		local status = if activeWave ~= nil and activeWave.BodiesDone > 0 then "partial" else "failed"
		finishWave(status, lastReason)
		publish()
		return false
	end
	pending.Left -= 1
	pending.Revealed += 1
	reservedBodies = math.max(0, reservedBodies - 1)
	lastSummonAt = now
	summonCount += 1
	if isWaveElemental(pending.UnitId) then
		table.insert(elementalRevealTimes, now)
		elementalLimitReason = nil
	end
	if pending.Decision.Reason == "emergency-clear" and clearFirstRevealAt == nil then
		clearFirstRevealAt = now
	end
	if activeWave ~= nil then
		table.insert(activeWave.RevealOrder, pending.UnitId)
	end
	table.insert(recentOrders, pending.UnitId)
	while #recentOrders > 3 do
		table.remove(recentOrders, 1)
	end
	local spawnedIds = (result :: any).SpawnedIds
	local decision = pending.Decision
	if plan ~= nil and plan.LeaderUnitId == pending.UnitId and plan.LeaderInstanceId == nil and spawnedIds ~= nil and spawnedIds[1] ~= nil then
		plan.LeaderInstanceId = spawnedIds[1]
	end
	local linkedAttacker = if decision.Plan ~= nil then decision.Plan.InterceptAttackerId else nil
	local link = if linkedAttacker ~= nil then interceptLinks[linkedAttacker] else nil
	if link ~= nil and link.Order == pending and spawnedIds ~= nil then
		link.RevealedAt = now
		for _, id in spawnedIds do
			table.insert(link.SpawnedIds, id)
		end
	end
	if activeWave ~= nil and decision.Plan ~= nil and activeWave.Id == decision.Plan.Id then
		activeWave.BodiesDone += 1
		if pending.Left == 0 then
			activeWave.OrdersDone += 1
		end
		if activeWave.FirstReveal == nil then
			activeWave.FirstReveal = now
		end
		activeWave.LastReveal = now
	end
	local tactical = if decision.Plan ~= nil then decision.Plan.Tactical else nil
	if decision.Plan ~= nil and tactical ~= "Defend" and tactical ~= "EmergencyClear" and tactical ~= "Intercept" and decision.Plan.Purpose == "wave" then
		openingAttackDone = true
	end
	local defending = decision.Reason == "defend" or decision.Reason == "defense-urgent" or (decision.Plan ~= nil and decision.Plan.Tactical == "Defend")
	if pending.Revealed == 1 and SmartSummonConfig.isDefensiveElemental(pending.UnitId) and defending and latestSnapshot ~= nil then
		local snapshot = latestSnapshot
		table.insert(elementalReservations, {
			UnitId = pending.UnitId,
			Zone = if snapshot.RedTowerAttackers > 0 then "tower" else "defense",
			At = now,
			Expires = now + SmartSummonConfig.ElementalReserveSeconds,
			EnemyCount = snapshot.DefenseEnemyCount,
			TowerAttackers = snapshot.RedTowerAttackers,
			Seen = false,
		})
	end
	if pending.Left <= 0 then
		table.remove(orderQueue, 1)
	end
	tryFinishLaunch()
	publish()
	return true
end

local function bundleReady(now: number, snapshot: SmartSummonPolicy.Snapshot): (boolean, string?)
	if plan == nil or energyState == nil then
		return false, nil
	end
	local launchEnergy = plan.LaunchEnergy or plan.TargetCost or 0
	local saveReady = plan.Kind == "Save" and energyState.Energy >= launchEnergy
	if plan.NextIndex <= 1 and not saveReady then
		return false, nil
	end
	local order = plan.Orders[plan.NextIndex]
	if order == nil then
		return false, nil
	end
	local role = rolesById[order.UnitId]
	if role == nil or energyState.Energy < role.ReqEnergy then
		return false, nil
	end
	if failedUntil[order.UnitId] ~= nil and now < failedUntil[order.UnitId] then
		return false, nil
	end
	if snapshot.RedCount + role.SummonUnitCount > SmartSummonConfig.MaxRedAliveUnits then
		return false, nil
	end
	if SmartSummonConfig.isDefensiveElemental(order.UnitId) and plan.LaunchReason ~= "elemental-only-roster" and plan.Exception ~= "native-multi-spawn" then
		local threatened = snapshot.RedTowerAttackers > 0 or snapshot.DefenseEnemyCount > 0
		if not threatened then
			return false, "threat-cleared"
		end
	end
	local gap = math.max(minSpawnInterval(), SmartSummonConfig.BundleInterval)
	if plan.Purpose == "wave" or plan.Kind == "Wave" then
		local tactical = order.Delay
		if context ~= nil and context.Ability < SmartSummonConfig.WaveBundleMinAbility then
			tactical = math.max(tactical, SmartSummonConfig.WaveOrderGap)
		end
		gap = math.max(minSpawnInterval(), tactical)
	end
	if lastSummonAt >= 0 and now - lastSummonAt < gap then
		return false, nil
	end
	return true, nil
end

local function trackTowerHits(towers: { TowerView }, now: number): { TowerView }
	local views: { TowerView } = {}
	for _, tower in towers do
		local record = towerHits[tower.Id]
		local hitAt = if record ~= nil then record.HitAt else nil
		if record ~= nil and tower.Hp < record.Hp then
			hitAt = now
		end
		towerHits[tower.Id] = { Hp = tower.Hp, HitAt = hitAt }
		local view = table.clone(tower)
		view.HitAt = tower.HitAt or hitAt
		table.insert(views, view)
	end
	return views
end

-- A body revealed after the snapshot was taken is not in RedInstanceIds yet.
local function linkHolds(link: InterceptLink, snapshot: SmartSummonPolicy.Snapshot): boolean
	if table.find(orderQueue, link.Order) ~= nil or table.find(deferredElementals, link.Order) ~= nil then
		return true
	end
	if link.RevealedAt ~= nil and link.RevealedAt >= snapshot.Time then
		return true
	end
	for _, id in link.SpawnedIds do
		if snapshot.RedInstanceIds[id] == true then
			return true
		end
	end
	return false
end

local function pruneInterceptLinks(units: { BattlefieldUnit }, snapshot: SmartSummonPolicy.Snapshot)
	local blueAlive: { [number]: boolean } = {}
	for _, unit in units do
		if unit.Team == "Blue" and unit.Health > 0 then
			blueAlive[unit.Id] = true
		end
	end
	for attackerId, link in interceptLinks do
		if blueAlive[attackerId] ~= true or not linkHolds(link, snapshot) then
			interceptLinks[attackerId] = nil
		end
	end
end

local function interceptCovered(snapshot: SmartSummonPolicy.Snapshot): boolean
	local attackerId = snapshot.InterceptAttackerId
	if attackerId == 0 then
		return false
	end
	local link = interceptLinks[attackerId]
	if link ~= nil and linkHolds(link, snapshot) then
		return true
	end
	local function answers(unitId: number): boolean
		local role = rolesById[unitId]
		return role ~= nil and SmartSummonPolicy.canIntercept(role, snapshot.InterceptFly)
	end
	for _, pending in orderQueue do
		if pending.Left > 0 and answers(pending.UnitId) then
			return true
		end
	end
	if plan ~= nil and plan.Purpose == "wave" and plan.Kind ~= "Save" then
		for index = plan.NextIndex, #plan.Orders do
			if answers(plan.Orders[index].UnitId) then
				return true
			end
		end
	end
	return false
end

local function interceptAnswerExists(fly: boolean): boolean
	for _, role in allowed do
		if SmartSummonPolicy.canIntercept(role, fly) then
			return true
		end
	end
	return false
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
	lastStepAt = now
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
	local redTowers = trackTowerHits(battlefield.RedTowers or (if battlefield.RedTower ~= nil then { battlefield.RedTower } else {}), now)
	-- Keep the release grace period tied to the tower that triggered it.
	local watchedId = if clearEnteredAt ~= nil and latestSnapshot ~= nil then latestSnapshot.EmergencyTowerId else nil
	local snapshot = SmartSummonPolicy.buildSnapshot(battlefield.Units, battlefield.RedTower, battlefield.BlueTower, rolesById, now, redTowers, watchedId)
	local snapshotMs = math.max(0, (os.clock() - snapshotStarted) * 1000)
	latestSnapshot = snapshot
	pruneInterceptLinks(battlefield.Units, snapshot)
	local keptReservations: { SmartSummonPolicy.ElementalReservation } = {}
	local aliveTypes: { [number]: boolean } = {}
	for _, unit in battlefield.Units do
		if unit.Team == "Red" and unit.Health > 0 then
			aliveTypes[unit.UnitType] = true
		end
	end
	for _, reservation in elementalReservations do
		if now < reservation.Expires then
			if aliveTypes[reservation.UnitId] == true then
				reservation.Seen = true
				table.insert(keptReservations, reservation)
			elseif reservation.Seen ~= true then
				table.insert(keptReservations, reservation)
			end
		end
	end
	elementalReservations = keptReservations
	rememberSnapshot(snapshot, now)

	local abilityProfile = SmartSummonConfig.getProfile(current.Ability)
	if abilityProfile == nil then
		return
	end
	local clearActive = snapshot.EmergencyClear == true and current.Ability >= SmartSummonConfig.WaveBundleMinAbility
	if current.Ability >= SmartSummonConfig.WaveBundleMinAbility then
		if snapshot.EmergencyClear then
			clearReleaseAt = nil
			clearReleaseReason = nil
			if clearEnteredAt == nil then
				clearEnteredAt = now
			end
			clearActive = true
		elseif clearEnteredAt ~= nil then
			if snapshot.EmergencyEnemies <= 0 then
				clearEnteredAt = nil
				clearReleaseAt = nil
				clearReleaseReason = "enemies-gone"
				clearActive = false
			elseif clearReleaseAt == nil then
				clearReleaseAt = now + SmartSummonConfig.EmergencyClearReleaseSeconds
				clearActive = true
			elseif now < clearReleaseAt then
				clearActive = true
			else
				clearEnteredAt = nil
				clearReleaseAt = nil
				clearReleaseReason = "hold-expired"
				clearActive = false
			end
		end
	end
	local interceptOpen = current.Ability >= SmartSummonConfig.WaveBundleMinAbility and not openingAttackDone and snapshot.InterceptTowerId ~= 0
	interceptAttackerId = if interceptOpen then snapshot.InterceptAttackerId else nil
	if interceptOpen and not interceptAnswerExists(snapshot.InterceptFly) then
		interceptReason = "intercept-no-answer"
	end
	local interceptNow = interceptOpen and not snapshot.InterceptCovered and not interceptCovered(snapshot)
	local emergencyNow = clearActive or interceptNow or snapshot.RedTowerAttackers > previousAttackers or lethalThreat(snapshot)
	if emergencyNow then
		dirty = true
	end
	previousAttackers = snapshot.RedTowerAttackers
	local revealedBefore = summonCount
	if revealDue(now) == false then
		return
	end
	if clearActive and not intervalOpen(now, minSpawnInterval()) then
		if summonCount == revealedBefore and lastSummonAt >= 0 then
			lastReason = "emergency-clear-interval"
		end
		return
	end
	if pendingFollow ~= nil and pendingLeader ~= nil and aliveTypes[pendingLeader] ~= true then
		lastCancel = "follow-lost"
		pendingFollow = nil
		pendingLeader = nil
	end
	local focusBusy = not onlyBlockedElementals(now) and (#orderQueue > 0 or (plan ~= nil and plan.Purpose == "wave" and plan.Kind ~= "Save" and current.Ability >= SmartSummonConfig.WaveBundleMinAbility and plan.Orders[plan.NextIndex] ~= nil))
	if focusBusy and not emergencyNow then
		return
	end
	local bundleOk, bundleCancel = bundleReady(now, snapshot)
	if bundleCancel ~= nil then
		finishWave("interrupted", bundleCancel)
		plan = nil
		dirty = true
	elseif not clearActive and not dirty and bundleOk and plan ~= nil then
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
			revealDue(now)
			return
		end
	end
	if not clearActive and plan == nil and pendingFollow ~= nil then
		if now >= pendingFollowAt and energyState.Energy >= (pendingFollow.TargetCost or 0) then
			plan = pendingFollow
			pendingFollow = nil
			pendingLeader = nil
			revealDue(now)
			return
		end
	end
	if not clearActive and not dirty and now < nextDecisionAt then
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
		Energy = math.max(0, energyState.Energy - (if pendingFollow ~= nil then (pendingFollow.TargetCost or 0) else 0)),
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
		AliveRedUnits = snapshot.RedCount + reservedBodies,
		State = stateName,
		StateEnteredAt = stateEnteredAt,
		ThreatClearSince = threatClearSince,
		LastDefendExitAt = lastDefendExitAt,
		MatchRemaining = battlefield.Remaining,
		AdvantageDamageRate = current.AdvantageDamageRate,
		LightDarkDamageRate = current.LightDarkDamageRate,
		ElementalReservations = elementalReservations,
		ElementalWindowOpen = elementalWindowOpen(now),
		NextPlanId = nextPlanId,
		OpeningAttackDone = openingAttackDone,
		TacticalState = tacticalState,
		TacticalStateEntered = tacticalStateEntered,
		InboundRanged = inboundSupport(),
		OpeningEnergyTarget = if current.Ability >= SmartSummonConfig.WaveBundleMinAbility then openingEnergyTarget else nil,
		EmergencyClearActive = clearActive,
		InterceptCovered = interceptOpen and interceptCovered(snapshot),
	})
	lastDecisionMs = snapshotMs + math.max(0, (os.clock() - started) * 1000)
	decisionCount += 1
	if not clearActive and lastDecisionMs > SmartSummonConfig.DecisionBudgetMs and plan ~= nil and decision.Reason ~= "defend" then
		lastReason = "budget"
		trace(`budget ms={lastDecisionMs} kept={plan.Kind}`)
		return
	end
	seed = decision.Seed
	stateName = decision.State
	stateEnteredAt = decision.StateEnteredAt
	threatClearSince = decision.ThreatClearSince
	lastDefendExitAt = decision.LastDefendExitAt
	if decision.State == "Intercept" then
		interceptReason = decision.Reason
	end
	if decision.Plan ~= nil and decision.Plan.Tactical ~= nil and decision.Plan.Tactical ~= "Intercept" and decision.Plan.Tactical ~= tacticalState then
		tacticalState = decision.Plan.Tactical
		tacticalStateEntered = now
	end
	if decision.PlanCancelled ~= nil then
		lastCancel = decision.PlanCancelled
		trace(`cancel {decision.PlanCancelled}`)
		if decision.PlanCancelled == "emergency" or decision.PlanCancelled == "threat-cleared" or decision.PlanCancelled == "intercept" then
			abortQueue(decision.PlanCancelled)
			finishWave("interrupted", decision.PlanCancelled)
			pendingFollow = nil
			pendingLeader = nil
			pendingFollowAt = 0
		end
	end
	if clearActive and decision.Action ~= "Summon" then
		plan = nil
		lastReason = decision.Reason
		return
	end
	if decision.Action ~= "Summon" then
		plan = decision.Plan
		if plan ~= nil then
			noteWave(plan)
		end
		lastReason = decision.Reason
		if decision.Reason == "save" or decision.Reason == "waiting-for-energy" or decision.Reason == "no-legal-candidate" then
			trace(`{decision.Reason} energy={energyState.Energy}/{SmartSummonConfig.RedMaxEnergy} target={decision.SaveTargetCost} deadline={decision.SaveDeadline} state={decision.State}`)
		end
		return
	end
	if decision.UnitId == nil then
		return
	end
	local summonId = decision.UnitId
	if isWaveElemental(summonId) and (#deferredElementals > 0 or not elementalWindowOpen(now)) then
		local replacement: number? = nil
		if decision.Plan ~= nil then
			for index = decision.Plan.NextIndex, #decision.Plan.Orders do
				local order = decision.Plan.Orders[index]
				if not isWaveElemental(order.UnitId) then
					decision.Plan.NextIndex = index
					replacement = order.UnitId
					break
				end
			end
		end
		if replacement == nil then
			elementalLimitReason = "elemental-window"
			lastReason = "elemental-window"
			if decision.Plan ~= nil then
				plan = decision.Plan
			end
			return
		end
		summonId = replacement
		decision.UnitId = replacement
		decision.AdvancePlan = true
	end
	executeSummon(summonId, decision, now)
	revealDue(now)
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
	pcall(function()
		local RunService = game:GetService("RunService")
		if revealConnection ~= nil then
			revealConnection:Disconnect()
		end
		revealConnection = RunService.Heartbeat:Connect(function()
			local current = context
			if running and current ~= nil and activeToken == token then
				revealDue(current.now())
			end
		end)
	end)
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
	table.clear(elementalRevealTimes)
	table.clear(deferredElementals)
	elementalLimitReason = nil
	if revealConnection ~= nil then
		revealConnection:Disconnect()
		revealConnection = nil
	end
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
		WaveLog = waveLog,
		ActiveWave = activeWave,
		OpeningEnergyTarget = openingEnergyTarget,
		ClearEnteredAt = clearEnteredAt,
		ClearFirstReveal = clearFirstRevealAt,
		ClearReleaseReason = clearReleaseReason,
		ElementalWindowCount = #syncElementalWindow(lastStepAt),
		NextElementalAt = nextElementalLegalAt(lastStepAt),
		ElementalLimitReason = elementalLimitReason,
		OpeningAttackDone = openingAttackDone,
		InterceptAttackerId = interceptAttackerId,
		InterceptOrders = interceptOrders,
		InterceptReason = interceptReason,
	}
end

return SmartSummonService
