--!strict
--[[
	ElementDungeonState
	역할: 속성 던전 입장창이 읽는 이번 주 기록과 다음 초기화 시각입니다.
	      초기화는 일일 보상과 같은 UTC 달력의 월요일 00:00 입니다.
	      지난 주 수령 기록은 받지 않은 것으로 표시하고, 예시 시각은 만들지 않습니다.
]]

local Shared = script.Parent
local Util = Shared:WaitForChild("Util")

local ElementDungeonProgress = require(Shared:WaitForChild("ElementDungeonProgress"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

export type PlayerData = PlayerDataSchema.PlayerData
export type ResetStatus = "Pending" | "Missing" | "Ready"

local ElementDungeonState = {}

function ElementDungeonState.isFirstClearClaimed(playerData: PlayerData?, areaId: number, stageId: number): boolean
	return ElementDungeonProgress.isClaimed(playerData, areaId, stageId, TimeUtil.getCurrentUnixTime())
end

function ElementDungeonState.isCleared(playerData: PlayerData?, areaId: number, stageId: number): boolean
	return ElementDungeonProgress.isCleared(playerData, areaId, stageId, TimeUtil.getCurrentUnixTime())
end

function ElementDungeonState.queryReset(): (ResetStatus, number?)
	return "Ready", TimeUtil.getNextUtcWeekResetUnix(TimeUtil.getCurrentUnixTime())
end

function ElementDungeonState.getNextResetUnix(): number?
	local status, resetUnix = ElementDungeonState.queryReset()
	if status == "Ready" then
		return resetUnix
	end
	return nil
end

return ElementDungeonState
