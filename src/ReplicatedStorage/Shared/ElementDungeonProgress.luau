--!strict
--[[
	ElementDungeonProgress
	역할: 속성 던전의 주간 직접 클리어와 FirstClearReward 수령을 구분합니다.
	      주차는 일일 보상과 같은 UTC 달력의 월요일 00:00 입니다.
	      지난 주 기록은 조회·정산 때 비우고, 일반·나이트 기록과 이미 지급한 재화는 건드리지 않습니다.
	      던전별 전용 덱은 이 기록과 따로 두어 주간 초기화로 비우지 않습니다.
	      Played 는 안내 대상 던전에서 플레이를 시작한 영구 기록입니다. 주간 초기화로 지우지 않습니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local TimeUtil = require(Util:WaitForChild("TimeUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

local ElementDungeonProgress = {}

-- 실패 화면 안내를 끄는 속성 던전. 하나라도 플레이를 시작하면 안내를 숨깁니다.
ElementDungeonProgress.GuideAreaIds = { 1001, 1002, 1003, 1004, 1005 }

function ElementDungeonProgress.isGuideArea(areaId: number): boolean
	for _, guideAreaId in ElementDungeonProgress.GuideAreaIds do
		if guideAreaId == areaId then
			return true
		end
	end
	return false
end

local function stageKey(stageId: number): string?
	if stageId ~= stageId or stageId <= 0 or stageId ~= math.floor(stageId) then
		return nil
	end
	return tostring(stageId)
end

local function areaRecord(
	playerData: PlayerData?,
	areaId: number
): PlayerDataSchema.ElementDungeonAreaRecord?
	if playerData == nil or playerData.ElementDungeons == nil then
		return nil
	end
	return playerData.ElementDungeons.Areas[PlayerDataSchema.areaKey(areaId)]
end

function ElementDungeonProgress.roll(playerData: PlayerData, unix: number)
	local weekId = TimeUtil.getUtcWeekId(unix)
	local areas = playerData.ElementDungeons.Areas
	for _, record in areas do
		if record.WeekId ~= weekId then
			record.WeekId = weekId
			record.Cleared = {}
			record.Claimed = {}
		end
	end
end

local function ensureArea(playerData: PlayerData, areaId: number, unix: number): PlayerDataSchema.ElementDungeonAreaRecord
	ElementDungeonProgress.roll(playerData, unix)
	local weekId = TimeUtil.getUtcWeekId(unix)
	local key = PlayerDataSchema.areaKey(areaId)
	local record = playerData.ElementDungeons.Areas[key]
	if record == nil or record.WeekId ~= weekId then
		local played = record ~= nil and record.Played == true
		record = {
			WeekId = weekId,
			Cleared = {},
			Claimed = {},
			Played = played,
		}
		playerData.ElementDungeons.Areas[key] = record
	end
	return record
end

-- 이번 주에 직접 클리어한 가장 높은 스테이지입니다. 한 번도 없으면 0입니다.
function ElementDungeonProgress.getClearedStage(playerData: PlayerData?, areaId: number, unix: number): number
	local record = areaRecord(playerData, areaId)
	if record == nil or record.WeekId ~= TimeUtil.getUtcWeekId(unix) then
		return 0
	end
	local highest = 0
	for key, cleared in record.Cleared do
		if cleared ~= true then
			continue
		end
		local stageId = tonumber(key)
		if stageId ~= nil and stageId > highest then
			highest = stageId
		end
	end
	return highest
end

function ElementDungeonProgress.isCleared(playerData: PlayerData?, areaId: number, stageId: number, unix: number): boolean
	local key = stageKey(stageId)
	local record = areaRecord(playerData, areaId)
	if key == nil or record == nil or record.WeekId ~= TimeUtil.getUtcWeekId(unix) then
		return false
	end
	return record.Cleared[key] == true
end

function ElementDungeonProgress.isClaimed(playerData: PlayerData?, areaId: number, stageId: number, unix: number): boolean
	local key = stageKey(stageId)
	local record = areaRecord(playerData, areaId)
	if key == nil or record == nil or record.WeekId ~= TimeUtil.getUtcWeekId(unix) then
		return false
	end
	return record.Claimed[key] == true
end

function ElementDungeonProgress.markCleared(playerData: PlayerData, areaId: number, stageId: number, unix: number)
	local key = stageKey(stageId)
	if key == nil then
		return
	end
	ensureArea(playerData, areaId, unix).Cleared[key] = true
end

-- 안내 대상 던전에서 전투가 시작되면 남깁니다. 실패해도 지우지 않습니다.
function ElementDungeonProgress.markPlayed(playerData: PlayerData, areaId: number, unix: number)
	if not ElementDungeonProgress.isGuideArea(areaId) then
		return
	end
	ensureArea(playerData, areaId, unix).Played = true
end

-- 1001~1005 중 하나라도 플레이를 시작했으면 true 입니다.
function ElementDungeonProgress.hasPlayedAnyGuideArea(playerData: PlayerData?): boolean
	if playerData == nil or playerData.ElementDungeons == nil then
		return false
	end
	for _, areaId in ElementDungeonProgress.GuideAreaIds do
		local record = areaRecord(playerData, areaId)
		if record ~= nil and record.Played == true then
			return true
		end
	end
	return false
end

function ElementDungeonProgress.markClaimed(playerData: PlayerData, areaId: number, stageId: number, unix: number)
	local key = stageKey(stageId)
	if key == nil then
		return
	end
	ensureArea(playerData, areaId, unix).Claimed[key] = true
end

-- 같은 지역에서 선택 단계 이하이고, 이번 주에 FirstClearReward 를 아직 받지 않은 스테이지입니다.
function ElementDungeonProgress.unclaimedStageIds(
	playerData: PlayerData?,
	areaId: number,
	throughStage: number,
	unix: number
): { number }
	local stageIds: { number } = {}
	for _, entry in AreaStageData.getSortedStages(areaId) do
		if entry.StageId <= throughStage and not ElementDungeonProgress.isClaimed(playerData, areaId, entry.StageId, unix) then
			table.insert(stageIds, entry.StageId)
		end
	end
	return stageIds
end

return ElementDungeonProgress
