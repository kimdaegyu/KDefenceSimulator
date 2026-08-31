--!strict
--[[
	AreaProgress
	역할: 일반(Normal) 지역의 스테이지 클리어·입장 가능 여부를 계산합니다.

	규칙:
	  - AreaType=Normal 에만 적용합니다.
	  - 스테이지는 1 ~ AreaStageDataSheet 기준 MaxStage.
	  - 이전 스테이지 기록이 있어야 다음 스테이지 또는 다음 지역에 입장합니다.
	  - 클리어 기록이 없으면 첫 일반 지역의 1스테이지만 입장할 수 있습니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")

local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))

export type PlayerData = PlayerDataSchema.PlayerData

local AreaProgress = {}

function AreaProgress.getNormalAreaIds(): { number }
	return AreaData.getAreaIdsByType(Enums.AreaType.Normal)
end

function AreaProgress.getFirstNormalAreaId(): number?
	return AreaProgress.getNormalAreaIds()[1]
end

function AreaProgress.isStageCleared(playerData: PlayerData?, areaId: number, stage: number): boolean
	return PlayerDataSchema.IsStageCleared(playerData, PlayerDataSchema.areaKey(areaId), stage)
end

local function getPreviousNormalAreaId(areaId: number): number?
	local normalIds = AreaProgress.getNormalAreaIds()
	for index, currentId in normalIds do
		if currentId == areaId then
			if index <= 1 then
				return nil
			end

			return normalIds[index - 1]
		end
	end

	return nil
end

function AreaProgress.isNormalArea(areaId: number): boolean
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Normal
end

function AreaProgress.isAreaUnlocked(playerData: PlayerData?, areaId: number): boolean
	local area = AreaData.getArea(areaId)
	if area == nil then
		return false
	end

	if area.AreaType ~= Enums.AreaType.Normal then
		return true
	end

	local previousAreaId = getPreviousNormalAreaId(areaId)
	if previousAreaId == nil then
		return true
	end

	local previousArea = AreaData.getArea(previousAreaId)
	if previousArea == nil then
		return false
	end

	return AreaProgress.isStageCleared(playerData, previousAreaId, AreaStageData.getMaxStage(previousAreaId))
end

function AreaProgress.canEnter(playerData: PlayerData?, areaId: number, stage: number): boolean
	local area = AreaData.getArea(areaId)
	if area == nil then
		return false
	end

	local maxStage = AreaStageData.getMaxStage(areaId)
	if typeof(stage) ~= "number" or stage < 1 or stage > maxStage then
		return false
	end

	if area.AreaType ~= Enums.AreaType.Normal then
		return true
	end

	if not AreaProgress.isAreaUnlocked(playerData, areaId) then
		return false
	end

	if stage <= 1 then
		return true
	end

	return AreaProgress.isStageCleared(playerData, areaId, stage - 1)
end

function AreaProgress.getHighestEnterableStage(playerData: PlayerData?, areaId: number): number?
	local area = AreaData.getArea(areaId)
	if area == nil then
		return nil
	end

	if area.AreaType ~= Enums.AreaType.Normal then
		return 1
	end

	if not AreaProgress.isAreaUnlocked(playerData, areaId) then
		return nil
	end

	local maxStage = AreaStageData.getMaxStage(areaId)
	if maxStage < 1 then
		return nil
	end

	local highest = 1
	for currentStage = 1, maxStage do
		if not AreaProgress.isStageCleared(playerData, areaId, currentStage) then
			break
		end

		highest = math.min(currentStage + 1, maxStage)
	end

	return highest
end

function AreaProgress.getDefaultEntry(): (number, number)
	local firstAreaId = AreaProgress.getFirstNormalAreaId()
	if firstAreaId == nil then
		return 1, 1
	end

	return firstAreaId, 1
end

function AreaProgress.resolveMatchEntry(
	playerData: PlayerData?,
	requestedAreaId: number,
	requestedStage: number
): (number, number)
	if AreaProgress.canEnter(playerData, requestedAreaId, requestedStage) then
		return requestedAreaId, requestedStage
	end

	local highestStage = AreaProgress.getHighestEnterableStage(playerData, requestedAreaId)
	if highestStage ~= nil then
		return requestedAreaId, highestStage
	end

	return AreaProgress.getDefaultEntry()
end

--[[
	현재 Area/Stage 기준 다음으로 플레이 가능한 AreaStage 를 반환합니다.
	justClearedStage 가 true 이면 currentStage 를 방금 클리어한 것으로 간주합니다.
]]
function AreaProgress.getNextPlayableAreaStage(
	playerData: PlayerData?,
	currentAreaId: number,
	currentStage: number,
	justClearedStage: boolean
): (number?, number?)
	if AreaStageData.getStage(currentAreaId, currentStage + 1) ~= nil then
		local previousStageCleared = AreaProgress.isStageCleared(playerData, currentAreaId, currentStage)
			or justClearedStage
		if previousStageCleared and AreaProgress.isAreaUnlocked(playerData, currentAreaId) then
			if AreaProgress.canEnter(playerData, currentAreaId, currentStage + 1) or justClearedStage then
				return currentAreaId, currentStage + 1
			end
		end
	end

	if not justClearedStage then
		return nil, nil
	end

	local maxStage = AreaStageData.getMaxStage(currentAreaId)
	if currentStage < maxStage then
		return nil, nil
	end

	local normalIds = AreaProgress.getNormalAreaIds()
	for index, areaId in normalIds do
		if areaId ~= currentAreaId then
			continue
		end

		if index >= #normalIds then
			return nil, nil
		end

		local nextAreaId = normalIds[index + 1]
		if AreaStageData.getStage(nextAreaId, 1) == nil then
			return nil, nil
		end

		if AreaProgress.canEnter(playerData, nextAreaId, 1) then
			return nextAreaId, 1
		end

		if AreaProgress.isAreaUnlocked(playerData, nextAreaId) then
			return nextAreaId, 1
		end

		return nil, nil
	end

	return nil, nil
end

return AreaProgress
