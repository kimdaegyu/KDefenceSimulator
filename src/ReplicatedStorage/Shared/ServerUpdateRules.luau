--!strict
--[[
	ServerUpdateRules
	역할: Place 버전과 Normal/Drain 설정으로 서버 상태와 이동 중단을 판정합니다.
	      Roblox 서비스에 의존하지 않습니다. Immediate 는 모드로 인정하지 않습니다.
]]

local ServerUpdateRules = {}

ServerUpdateRules.MaxHops = 2
ServerUpdateRules.MigrateLockSeconds = 45
-- 전투 제한 시간 뒤에 정산과 저장을 마칠 여유입니다.
ServerUpdateRules.RestartMarginSeconds = 90

export type ServerState = "Active" | "Draining"
export type TravelState = "Idle" | "Migrating" | "Held"

export type PolicyInput = {
	PlaceVersion: number,
	IsStudio: boolean,
	ConfigReady: boolean,
	UpdateValid: boolean,
	MinPlaceVersion: number,
	UpdateMode: string,
}

export type ArrivalInput = {
	Hops: number,
	SourceVersion: number,
	ArrivalVersion: number,
	ServerState: ServerState,
	ConfigReady: boolean,
	UpdateValid: boolean,
}

function ServerUpdateRules.serverState(input: PolicyInput): ServerState
	if input.IsStudio == true or input.PlaceVersion == 0 then
		return "Active"
	end
	if input.ConfigReady ~= true or input.UpdateValid ~= true then
		return "Active"
	end
	if typeof(input.MinPlaceVersion) ~= "number" or input.MinPlaceVersion <= 0 or input.MinPlaceVersion ~= math.floor(input.MinPlaceVersion) then
		return "Active"
	end
	if typeof(input.PlaceVersion) ~= "number" or input.PlaceVersion >= input.MinPlaceVersion then
		return "Active"
	end
	if input.UpdateMode == "Drain" then
		return "Draining"
	end
	return "Active"
end

-- Play: 이 서버에서 기존 흐름을 계속한다.
-- Migrate: 저장 확인 뒤 한 번 더 옮길 수 있다.
-- Hold: 자동 이동을 멈춘다.
function ServerUpdateRules.arrivalAction(input: ArrivalInput): (string, string)
	if input.ServerState ~= "Draining" or input.ConfigReady ~= true or input.UpdateValid ~= true then
		return "Play", "Active"
	end
	if input.Hops >= ServerUpdateRules.MaxHops then
		return "Hold", "HopLimit"
	end
	if input.SourceVersion > 0 and input.ArrivalVersion <= input.SourceVersion then
		return "Hold", "VersionStalled"
	end
	return "Migrate", "Ok"
end

function ServerUpdateRules.mayStart(state: string, startedAt: number, now: number): boolean
	if state == "Held" then
		return false
	end
	if state == "Migrating" and now - startedAt < ServerUpdateRules.MigrateLockSeconds then
		return false
	end
	return true
end

-- 실패한 횟수 기준. 1회차는 3초, 2회차는 8초, 그 다음은 중단. Flooded 는 15초.
function ServerUpdateRules.retryDelay(failures: number, flooded: boolean): number?
	if failures >= 3 then
		return nil
	end
	if flooded then
		return 15
	end
	if failures <= 1 then
		return 3
	end
	return 8
end

-- 재시작 시각을 모르면 새 전투를 시작하지 않습니다. 이미 시작한 전투는 여기서 판단하지 않습니다.
function ServerUpdateRules.restartBlocksNewMatch(remainingSeconds: number?, matchSeconds: number, marginSeconds: number?): boolean
	if typeof(matchSeconds) ~= "number" or matchSeconds < 0 or matchSeconds ~= matchSeconds then
		return true
	end
	if typeof(remainingSeconds) ~= "number" or remainingSeconds ~= remainingSeconds or remainingSeconds == math.huge then
		return true
	end
	local margin = if typeof(marginSeconds) == "number" and marginSeconds >= 0 then marginSeconds else 0
	return remainingSeconds < matchSeconds + margin
end

-- Continue: 이미 시작한 레이드는 유지합니다.
-- Abort: 시작 전 매치를 파티 단위로 되돌립니다.
-- Start: 기존 출발을 진행합니다.
function ServerUpdateRules.raidStartDisposition(input: {
	CombatStarted: boolean,
	Draining: boolean,
	RestartBlocks: boolean,
	OperationBlocked: boolean,
}): string
	if input.CombatStarted == true then
		return "Continue"
	end
	if input.Draining == true or input.RestartBlocks == true or input.OperationBlocked == true then
		return "Abort"
	end
	return "Start"
end

function ServerUpdateRules.readHint(data: any): (number, number)
	if typeof(data) ~= "table" then
		return 0, 0
	end
	local hops = (data :: any).UpdateHops
	local source = (data :: any).UpdateSourceVersion
	if typeof(hops) ~= "number" or hops < 0 or hops ~= math.floor(hops) or hops > 100 then
		hops = 0
	end
	if typeof(source) ~= "number" or source < 0 or source ~= math.floor(source) then
		source = 0
	end
	return hops, source
end

return ServerUpdateRules
