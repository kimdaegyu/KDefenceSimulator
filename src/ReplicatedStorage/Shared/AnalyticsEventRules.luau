--!strict
--[[
	AnalyticsEventRules
	역할: TotalData, LevelUpData, AuraPowerUpData, StageData 의 값과 중복 판정을 계산합니다.
	      Roblox 서비스에 의존하지 않습니다. AnalyticsService 호출은 서버 서비스가 담당합니다.

	진행도:
	  호출자가 준 일반 지역 순서를 그대로 씁니다. StageId 숫자 크기로 다시 정렬하지 않습니다.
	  클리어된 단계 중 가장 큰 순번을 쓰고, 쉬운 스테이지를 다시 깨도 그 순번은 내려가지 않습니다.
	  하나도 없으면 "0" 입니다.

	평균레벨:
	  Σ(Level × Energy) / Σ(Energy). 에너지 0 은 가중치가 없어 분자·분모에 더해지지 않습니다.
	  빈 목록, 에너지 합 0, 누락·음수·비정상 숫자가 있으면 값을 만들지 않습니다.
	  최종 값만 소수점 둘째 자리에서 반올림합니다.

	일일 기록:
	  저장된 UTC 날짜와 오늘이 같으면 다시 보내지 않습니다. 자정 타이머는 두지 않습니다.
	  날짜를 먼저 저장하고 그 다음 전송합니다. 전송 실패로 날짜를 되돌리지 않습니다.

	전투:
	  시작 때 복사한 평균레벨과 타워 티어만 결과에 씁니다.
	  같은 MatchId 의 결과는 한 번만 보고합니다. 연결 종료는 여기서 포기로 바꾸지 않습니다.
]]

local AnalyticsEventConfig = require(script.Parent:WaitForChild("AnalyticsEventConfig"))

export type Band = {
	Max: number,
	Label: string,
}

export type WeightedUnit = {
	Level: number,
	Energy: number,
}

export type ProgressStep = {
	AreaId: number,
	Stage: number,
}

export type Payload = {
	Name: string,
	Field1: string,
	Field2: string,
	Field3: string,
	Value: number,
}

export type StageShot = {
	MatchId: string,
	SheetId: string,
	TowerTier: string,
	Average: number,
	Reported: boolean,
}

local EVENT_NAMES = {
	TotalData = true,
	LevelUpData = true,
	AuraPowerUpData = true,
	StageData = true,
}

local AnalyticsEventRules = {}

local function isFinite(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function isWhole(value: any): boolean
	return isFinite(value) and value >= 0 and value == math.floor(value)
end

local function round2(value: number): number
	if value >= 0 then
		return math.floor(value * 100 + 0.5) / 100
	end
	return math.ceil(value * 100 - 0.5) / 100
end

function AnalyticsEventRules.band(value: any, bands: { Band }): string?
	if not isWhole(value) then
		return nil
	end
	for _, row in bands do
		if value <= row.Max then
			return row.Label
		end
	end
	return nil
end

function AnalyticsEventRules.auraPowerBand(power: any): string?
	return AnalyticsEventRules.band(power, AnalyticsEventConfig.AuraPowerBands)
end

function AnalyticsEventRules.unitFragmentBand(fragments: any): string?
	return AnalyticsEventRules.band(fragments, AnalyticsEventConfig.UnitFragmentBands)
end

function AnalyticsEventRules.auraShardBand(shards: any): string?
	return AnalyticsEventRules.band(shards, AnalyticsEventConfig.AuraShardBands)
end

function AnalyticsEventRules.weightedAverage(units: { WeightedUnit }?): (number?, string?)
	if typeof(units) ~= "table" or #units == 0 then
		return nil, "Empty"
	end
	local weight = 0
	local weighted = 0
	for _, unit in units do
		if typeof(unit) ~= "table" or not isFinite(unit.Level) or not isFinite(unit.Energy) then
			return nil, "Invalid"
		end
		if unit.Level < 0 or unit.Energy < 0 then
			return nil, "Invalid"
		end
		weight += unit.Energy
		weighted += unit.Level * unit.Energy
	end
	if weight == 0 then
		return nil, "ZeroEnergy"
	end
	local average = weighted / weight
	if not isFinite(average) then
		return nil, "Invalid"
	end
	return round2(average), nil
end

function AnalyticsEventRules.arithmeticMean(levels: { number }): number?
	if #levels == 0 then
		return nil
	end
	local total = 0
	for _, level in levels do
		total += level
	end
	return total / #levels
end

-- steps 는 일반 지역 진행 순서입니다. 클리어 검사 결과가 참인 단계 중 가장 큰 순번을 고릅니다.
function AnalyticsEventRules.highestProgress(steps: { ProgressStep }, isCleared: (number, number) -> boolean): string
	local best = 0
	for ordinal, step in steps do
		if isCleared(step.AreaId, step.Stage) and ordinal > best then
			best = ordinal
		end
	end
	if best == 0 then
		return "0"
	end
	return tostring(best)
end

function AnalyticsEventRules.allowGrowth(testProfile: boolean): boolean
	return testProfile ~= true
end

function AnalyticsEventRules.claimDaily(stored: any, today: number): boolean
	if not isWhole(today) or today <= 0 then
		return false
	end
	local current = if isWhole(stored) then stored else 0
	return current ~= today
end

local function payload(name: string, field1: string, field2: string, field3: string, value: number): Payload
	return {
		Name = name,
		Field1 = field1,
		Field2 = field2,
		Field3 = field3,
		Value = value,
	}
end

function AnalyticsEventRules.totalPayload(tier: any, progress: string, auraBand: string?, gold: any): (Payload?, string?)
	if not isWhole(tier) or typeof(progress) ~= "string" or progress == "" or auraBand == nil then
		return nil, "Invalid"
	end
	if not isFinite(gold) or gold < 0 then
		return nil, "Invalid"
	end
	return payload("TotalData", tostring(tier), progress, auraBand, gold), nil
end

function AnalyticsEventRules.levelUpPayload(unitId: any, level: any, fragments: any, gold: any): (Payload?, string?)
	if not isWhole(unitId) or unitId <= 0 or not isWhole(level) then
		return nil, "Invalid"
	end
	if level < AnalyticsEventConfig.MinLevelUpLevel then
		return nil, "BelowMinimum"
	end
	local fragmentBand = AnalyticsEventRules.unitFragmentBand(fragments)
	if fragmentBand == nil or not isFinite(gold) or gold < 0 then
		return nil, "Invalid"
	end
	return payload("LevelUpData", tostring(unitId), tostring(level), fragmentBand, gold), nil
end

function AnalyticsEventRules.auraPayload(power: any, tier: any, shards: any, average: any): (Payload?, string?)
	local powerBand = AnalyticsEventRules.auraPowerBand(power)
	local shardBand = AnalyticsEventRules.auraShardBand(shards)
	if powerBand == nil or shardBand == nil or not isWhole(tier) or not isFinite(average) then
		return nil, "Invalid"
	end
	return payload("AuraPowerUpData", tostring(power), tostring(tier), shardBand, average), nil
end

function AnalyticsEventRules.captureStage(matchId: string, sheetId: string, towerTier: string, average: number): (StageShot?, string?)
	if matchId == "" or sheetId == "" or towerTier == "" or not isFinite(average) then
		return nil, "Invalid"
	end
	return {
		MatchId = matchId,
		SheetId = sheetId,
		TowerTier = towerTier,
		Average = average,
		Reported = false,
	}, nil
end

function AnalyticsEventRules.stageResult(shot: StageShot?, matchId: string, result: string): (StageShot?, Payload?)
	if shot == nil or shot.MatchId ~= matchId or shot.Reported == true then
		return shot, nil
	end
	if result ~= "Win" and result ~= "Lose" and result ~= "Abandon" then
		return shot, nil
	end
	local nextShot: StageShot = {
		MatchId = shot.MatchId,
		SheetId = shot.SheetId,
		TowerTier = shot.TowerTier,
		Average = shot.Average,
		Reported = true,
	}
	return nextShot, payload("StageData", shot.SheetId, shot.TowerTier, result, shot.Average)
end

function AnalyticsEventRules.validate(body: any): (boolean, string?)
	if typeof(body) ~= "table" or EVENT_NAMES[body.Name] ~= true then
		return false, "Name"
	end
	if typeof(body.Field1) ~= "string" or typeof(body.Field2) ~= "string" or typeof(body.Field3) ~= "string" then
		return false, "Field"
	end
	if body.Field1 == "" or body.Field2 == "" or body.Field3 == "" then
		return false, "Field"
	end
	if not isFinite(body.Value) then
		return false, "Value"
	end
	return true, nil
end

function AnalyticsEventRules.emit(send: (Payload) -> (), body: Payload): boolean
	local ok = pcall(send, body)
	return ok
end

return AnalyticsEventRules
