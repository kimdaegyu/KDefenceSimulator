--!strict
--[[
	RaidSettlementRules
	역할: 레이드 승리 보상 자동 정산의 순수 규칙입니다.
	- 대상: 출발 명단 유저 중 서버가 잰 보스 실제 HP 감소 누적이 MinDamage(1) 이상인 유저.
	- 수령 기한: 승리 시각 + ClaimWindowSeconds(600) 이내(포함)에 Ghost Rush 로비 서버에 접속한 시각 기준.
	  프로필 로드 완료 시각이 아니라 접속 시각을 씁니다. 기한 안에 접속이 확인된 기록(Accepted)은
	  저장 재시도가 기한을 넘겨도 계속 보류합니다.
	- 지급은 matchId + userId 기준 1회입니다. 프로필의 정산 장부(RaidSettled)에 matchId 가 있으면 다시 주지 않습니다.
]]

export type RecordState = "Pending" | "Accepted" | "Expired" | "Settled"

export type Record = {
	MatchId: string,
	UserId: number,
	AreaId: number,
	Stage: number,
	Damage: number,
	VictoryUnix: number,
	State: string,
	AcceptedJoinUnix: number,
	UpdatedAt: number,
}

export type LedgerEntry = {
	MatchId: string,
	SettledAt: number,
}

local RaidSettlementRules = {}

RaidSettlementRules.Config = {
	ClaimWindowSeconds = 600,
	MinDamage = 1,
	MaxLedger = 64,
	-- 기한 안 접속이 확인됐지만 지급 저장을 못 끝낸 기록의 최대 보관 시간(초).
	RecordKeepSeconds = 2 * 24 * 60 * 60,
	-- 기한이 지난 미수령 기록을 지우기 전 여유(초). 기한 뒤 접속은 어차피 만료입니다.
	PendingGraceSeconds = 60 * 60,
}

RaidSettlementRules.State = {
	Pending = "Pending",
	Accepted = "Accepted",
	Expired = "Expired",
	Settled = "Settled",
}

local State = RaidSettlementRules.State

function RaidSettlementRules.isEligible(damage: number?): boolean
	return typeof(damage) == "number" and damage >= RaidSettlementRules.Config.MinDamage
end

function RaidSettlementRules.deadline(victoryUnix: number): number
	return victoryUnix + RaidSettlementRules.Config.ClaimWindowSeconds
end

-- 승리 시점 피해 스냅샷에서 지급 대상만 고릅니다. 봇(음수 UserId)과 명단 밖 유저는 뺍니다.
function RaidSettlementRules.eligibleFromSnapshot(
	damageByUser: { [number]: number },
	roster: { [number]: boolean }?
): { [number]: number }
	local eligible: { [number]: number } = {}
	for userId, damage in damageByUser do
		if userId <= 0 then
			continue
		end
		if roster ~= nil and roster[userId] ~= true then
			continue
		end
		if RaidSettlementRules.isEligible(damage) then
			eligible[userId] = math.floor(damage)
		end
	end
	return eligible
end

function RaidSettlementRules.newRecord(
	matchId: string,
	userId: number,
	areaId: number,
	stage: number,
	damage: number,
	victoryUnix: number
): Record
	return {
		MatchId = matchId,
		UserId = userId,
		AreaId = areaId,
		Stage = stage,
		Damage = damage,
		VictoryUnix = victoryUnix,
		State = State.Pending,
		AcceptedJoinUnix = 0,
		UpdatedAt = victoryUnix,
	}
end

-- 로비 접속 시각으로 기록을 판정합니다. "Accept" 면 지급 진행, "Expire" 면 만료, "Keep" 이면 손대지 않습니다.
function RaidSettlementRules.decide(record: Record, joinUnix: number): string
	if record.State == State.Accepted then
		return "Accept"
	end
	if record.State ~= State.Pending then
		return "Keep"
	end
	if joinUnix <= RaidSettlementRules.deadline(record.VictoryUnix) then
		return "Accept"
	end
	return "Expire"
end

-- 저장소의 기록 묶음에 접속 시각을 적용합니다. 수락된 matchId 목록을 돌려줍니다.
function RaidSettlementRules.applyJoin(records: { [string]: Record }, joinUnix: number, now: number): { string }
	local accepted: { string } = {}
	for matchId, record in records do
		local decision = RaidSettlementRules.decide(record, joinUnix)
		if decision == "Accept" then
			if record.State ~= State.Accepted then
				record.State = State.Accepted
				record.AcceptedJoinUnix = joinUnix
				record.UpdatedAt = now
			end
			table.insert(accepted, matchId)
		elseif decision == "Expire" then
			record.State = State.Expired
			record.UpdatedAt = now
		end
	end
	table.sort(accepted)
	return accepted
end

-- 끝난 기록은 바로 지우고, 기한이 지난 미수령 기록은 여유를 두고 지웁니다.
-- 수락된 기록은 지급 저장이 끝날 때까지 남기되 보관 기간이 지나면 버립니다.
-- TTL 이 아니라 그 유저 키를 읽고 쓸 때만 도는 지연 정리입니다(DataStore 전체 스캔 없음).
-- 반환: 지운 기록이 있는지.
function RaidSettlementRules.prune(records: { [string]: Record }, now: number): boolean
	local config = RaidSettlementRules.Config
	local pruned = false
	for matchId, record in records do
		if record.State == State.Settled or record.State == State.Expired then
			records[matchId] = nil
			pruned = true
		elseif record.State == State.Pending and now - RaidSettlementRules.deadline(record.VictoryUnix) > config.PendingGraceSeconds then
			records[matchId] = nil
			pruned = true
		elseif record.State == State.Accepted and now - record.VictoryUnix > config.RecordKeepSeconds then
			records[matchId] = nil
			pruned = true
		end
	end
	return pruned
end

-- UpdateAsync transform 에서 쓰는 순서입니다. 변경이나 정리 중 하나라도 있으면 저장합니다.
function RaidSettlementRules.applyUpdate(
	records: { [string]: Record },
	now: number,
	transform: ({ [string]: Record }) -> boolean
): boolean
	local changed = transform(records)
	local pruned = RaidSettlementRules.prune(records, now)
	return changed or pruned
end

function RaidSettlementRules.hasSettled(ledger: { LedgerEntry }, matchId: string): boolean
	for _, entry in ledger do
		if entry.MatchId == matchId then
			return true
		end
	end
	return false
end

-- 최근 정산을 앞에 넣고 개수 제한을 넘는 오래된 항목을 버립니다.
-- 버려지는 항목은 수령 기한(10분)과 기록 보관 기간보다 훨씬 오래된 매치뿐입니다.
function RaidSettlementRules.addSettled(ledger: { LedgerEntry }, matchId: string, now: number): boolean
	if RaidSettlementRules.hasSettled(ledger, matchId) then
		return false
	end
	table.insert(ledger, 1, { MatchId = matchId, SettledAt = now })
	while #ledger > RaidSettlementRules.Config.MaxLedger do
		table.remove(ledger)
	end
	return true
end

-- 정산 시점의 개인 구슬 잔액으로 반복 보상 지급 여부를 정합니다.
function RaidSettlementRules.canPayRepeat(orbAvailable: number, reqOrb: number): boolean
	return orbAvailable >= reqOrb
end

return RaidSettlementRules
