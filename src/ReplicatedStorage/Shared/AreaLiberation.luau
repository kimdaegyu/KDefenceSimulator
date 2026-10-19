--!strict
--[[
	AreaLiberation
	역할: 로비 간판이 일반 지역 Area1~Area12 의 최종 스테이지 클리어를 보는지 판정합니다.
	      나이트 지역은 같은 AreaN 간판을 바꾸지 않습니다.
	      완료 여부는 저장된 진행도만 봅니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

local AreaLiberation = {}

export type EntranceState = "Locked" | "Available" | "Cleared"

local SIGN_AREA_MIN = 1
local SIGN_AREA_MAX = 12

function AreaLiberation.isLobbySignArea(areaId: number): boolean
	if areaId ~= math.floor(areaId) or areaId < SIGN_AREA_MIN or areaId > SIGN_AREA_MAX then
		return false
	end

	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Normal
end

function AreaLiberation.isFinalStage(areaId: number, stage: number): boolean
	local maxStage = AreaStageData.getMaxStage(areaId)
	return maxStage > 0 and stage == maxStage
end

function AreaLiberation.isSignCleared(playerData: PlayerDataSchema.PlayerData?, areaId: number): boolean
	if playerData == nil or not AreaLiberation.isLobbySignArea(areaId) then
		return false
	end

	local maxStage = AreaStageData.getMaxStage(areaId)
	if maxStage <= 0 then
		return false
	end

	return PlayerDataSchema.IsStageCleared(playerData, PlayerDataSchema.areaKey(areaId), maxStage)
end

-- 간판의 완료 판정과 같습니다. 잠김은 일반 지역의 기존 순차 입장 조건입니다.
-- 나이트 진행이나 나이트 모드 선택은 이 상태를 바꾸지 않습니다.
function AreaLiberation.getEntranceState(
	playerData: PlayerDataSchema.PlayerData?,
	areaId: number
): EntranceState?
	if playerData == nil or not AreaLiberation.isLobbySignArea(areaId) then
		return nil
	end

	if AreaLiberation.isSignCleared(playerData, areaId) then
		return "Cleared"
	end

	if AreaProgress.isAreaUnlocked(playerData, areaId) then
		return "Available"
	end

	return "Locked"
end

-- Area.AreaN.Name -> Area.AreaN.ClearedName. 표시 문자열은 자르지 않습니다.
function AreaLiberation.clearedNameKey(nameKey: string): string?
	if string.sub(nameKey, -5) ~= ".Name" then
		return nil
	end

	return string.sub(nameKey, 1, -6) .. ".ClearedName"
end

function AreaLiberation.readAreaId(value: unknown): number?
	if typeof(value) ~= "number" or value ~= value or value ~= math.floor(value) then
		return nil
	end

	if not AreaLiberation.isLobbySignArea(value) then
		return nil
	end

	return value
end

return AreaLiberation
