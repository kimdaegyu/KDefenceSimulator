--!strict
--[[
	AreaProgress
	역할: 일반(Normal) / 나이트(Night) 지역의 스테이지 클리어·입장 가능 여부를 계산합니다.

	규칙:
	  - AreaType=Normal, Night 에 순차 입장을 적용합니다. Event 와 Element 는 제한하지 않습니다.
	  - 스테이지는 1 ~ AreaStageDataSheet 기준 MaxStage.
	  - 이전 스테이지 기록이 있어야 다음 스테이지에 입장합니다.
	  - 현재 지역의 마지막 스테이지를 클리어하면 같은 타입의 다음 지역 1스테이지에 입장합니다.
	  - 클리어 기록이 없으면 첫 일반 지역의 1스테이지만 입장할 수 있습니다.
	  - 일반 지역 1스테이지부터 마지막 지역 마지막 스테이지까지 모두 클리어하면
	    첫 나이트 지역 1스테이지가 열립니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")

local Enums = require(Shared:WaitForChild("Enums"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))

export type PlayerData = PlayerDataSchema.PlayerData

local SEQUENTIAL_AREA_TYPES: { [Enums.AreaType]: boolean } = {
	[Enums.AreaType.Normal] = true,
	[Enums.AreaType.Night] = true,
}

local AreaProgress = {}

function AreaProgress.getNormalAreaIds(): { number }
	return AreaData.getAreaIdsByType(Enums.AreaType.Normal)
end

function AreaProgress.getNightAreaIds(): { number }
	return AreaData.getAreaIdsByType(Enums.AreaType.Night)
end

function AreaProgress.getFirstNormalAreaId(): number?
	return AreaProgress.getNormalAreaIds()[1]
end

function AreaProgress.getFirstNightAreaId(): number?
	return AreaProgress.getNightAreaIds()[1]
end

function AreaProgress.isStageCleared(playerData: PlayerData?, areaId: number, stage: number): boolean
	return PlayerDataSchema.IsStageCleared(playerData, PlayerDataSchema.areaKey(areaId), stage)
end

local function isSequentialAreaType(areaType: Enums.AreaType): boolean
	return SEQUENTIAL_AREA_TYPES[areaType] == true
end

local function indexOfAreaId(areaIds: { number }, areaId: number): number?
	for index, currentId in areaIds do
		if currentId == areaId then
			return index
		end
	end

	return nil
end

local function isStageClearedNow(
	playerData: PlayerData?,
	areaId: number,
	stage: number,
	assumedClearedAreaId: number?,
	assumedClearedStage: number?
): boolean
	if assumedClearedAreaId == areaId and assumedClearedStage == stage then
		return true
	end

	return AreaProgress.isStageCleared(playerData, areaId, stage)
end

function AreaProgress.isNormalCampaignCleared(
	playerData: PlayerData?,
	assumedClearedAreaId: number?,
	assumedClearedStage: number?
): boolean
	local normalIds = AreaProgress.getNormalAreaIds()
	if #normalIds < 1 then
		return false
	end

	for _, areaId in normalIds do
		local maxStage = AreaStageData.getMaxStage(areaId)
		if maxStage < 1 then
			return false
		end

		for stage = 1, maxStage do
			if not isStageClearedNow(playerData, areaId, stage, assumedClearedAreaId, assumedClearedStage) then
				return false
			end
		end
	end

	return true
end

function AreaProgress.isNormalArea(areaId: number): boolean
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Normal
end

-- 별 기록이 생기기 전에 호출합니다. 일반 지역 마지막 스테이지의 첫 클리어인지 봅니다.
function AreaProgress.isFirstNormalAreaFinaleClear(playerData: PlayerData?, areaId: number, stage: number): boolean
	if not AreaProgress.isNormalArea(areaId) then
		return false
	end
	local maxStage = AreaStageData.getMaxStage(areaId)
	if maxStage < 1 or stage ~= maxStage then
		return false
	end
	return not AreaProgress.isStageCleared(playerData, areaId, stage)
end

function AreaProgress.isNightArea(areaId: number): boolean
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Night
end

function AreaProgress.isAreaUnlocked(
	playerData: PlayerData?,
	areaId: number,
	assumedClearedAreaId: number?,
	assumedClearedStage: number?
): boolean
	local area = AreaData.getArea(areaId)
	if area == nil then
		return false
	end

	if not isSequentialAreaType(area.AreaType) then
		return true
	end

	local areaIds = AreaData.getAreaIdsByType(area.AreaType)
	local index = indexOfAreaId(areaIds, areaId)
	if index == nil then
		return false
	end

	if index > 1 then
		local previousAreaId = areaIds[index - 1]
		local maxStage = AreaStageData.getMaxStage(previousAreaId)
		if maxStage < 1 then
			return false
		end

		return isStageClearedNow(playerData, previousAreaId, maxStage, assumedClearedAreaId, assumedClearedStage)
	end

	if area.AreaType == Enums.AreaType.Night then
		return AreaProgress.isNormalCampaignCleared(playerData, assumedClearedAreaId, assumedClearedStage)
	end

	return true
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

	if not isSequentialAreaType(area.AreaType) then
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

	if not isSequentialAreaType(area.AreaType) then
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

-- 열린 문서의 PlayerData 만 받습니다. nil 은 미준비이므로 호출하지 않습니다.
function AreaProgress.resolveMatchEntry(
	playerData: PlayerData,
	requestedAreaId: number,
	requestedStage: number
): (number, number)
	assert(typeof(playerData) == "table", "resolveMatchEntry는 열린 PlayerData가 필요합니다.")

	local canEnter = AreaProgress.canEnter(playerData, requestedAreaId, requestedStage)
	local highestStage = if canEnter then nil else AreaProgress.getHighestEnterableStage(playerData, requestedAreaId)
	local defaultAreaId, defaultStage = AreaProgress.getDefaultEntry()
	return LoadingPolicy.resolveConfirmedEntry(
		requestedAreaId,
		requestedStage,
		canEnter,
		highestStage,
		defaultAreaId,
		defaultStage
	)
end

local function getFollowingAreaId(areaId: number): number?
	local area = AreaData.getArea(areaId)
	if area == nil or not isSequentialAreaType(area.AreaType) then
		return nil
	end

	local areaIds = AreaData.getAreaIdsByType(area.AreaType)
	local index = indexOfAreaId(areaIds, areaId)
	if index == nil then
		return nil
	end

	if index < #areaIds then
		return areaIds[index + 1]
	end

	if area.AreaType == Enums.AreaType.Normal then
		return AreaProgress.getFirstNightAreaId()
	end

	return nil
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

	local nextAreaId = getFollowingAreaId(currentAreaId)
	if nextAreaId == nil or AreaStageData.getStage(nextAreaId, 1) == nil then
		return nil, nil
	end

	if AreaProgress.isAreaUnlocked(playerData, nextAreaId, currentAreaId, currentStage) then
		return nextAreaId, 1
	end

	return nil, nil
end

-- 같은 AreaType 안에서만 다음 입장을 고릅니다. 일반 모드에서 나이트로 넘어가지 않습니다.
function AreaProgress.getNextSameModeAreaStage(currentAreaId: number, currentStage: number): (number?, number?)
	local area = AreaData.getArea(currentAreaId)
	if area == nil then
		return nil, nil
	end

	local maxStage = AreaStageData.getMaxStage(currentAreaId)
	if currentStage < maxStage and AreaStageData.getStage(currentAreaId, currentStage + 1) ~= nil then
		return currentAreaId, currentStage + 1
	end

	local areaIds = AreaData.getAreaIdsByType(area.AreaType)
	local index = indexOfAreaId(areaIds, currentAreaId)
	if index == nil or index >= #areaIds then
		return nil, nil
	end

	local nextAreaId = areaIds[index + 1]
	if AreaStageData.getStage(nextAreaId, 1) == nil then
		return nil, nil
	end

	return nextAreaId, 1
end

-- 로비 진입 시 바라볼 일반 지역. 기록이 없으면 1지역입니다.
-- 12지역 10스테이지를 클리어했으면 nil 이며, 이때는 방향을 바꾸지 않습니다.
function AreaProgress.getLobbyFacingAreaId(playerData: PlayerData?): number?
	if playerData == nil or AreaProgress.isStageCleared(playerData, 12, 10) then
		return nil
	end

	for _, areaId in AreaProgress.getNormalAreaIds() do
		if areaId >= 1 and areaId <= 12 then
			local maxStage = AreaStageData.getMaxStage(areaId)
			if maxStage < 1 or not AreaProgress.isStageCleared(playerData, areaId, maxStage) then
				return areaId
			end
		end
	end

	return nil
end

-- 로비 캐릭터를 세울 일반 지역.
-- 노란 화살표와 같은 EnteredArea1Stage1 이 없으면 최초 진입이라 nil 이고, Workspace.SpawnLocation 을 씁니다.
-- 1지역 1스테이지에 한 번이라도 들어간 뒤부터 12지역 10스테이지 클리어 전까지는 진행 중인 지역입니다.
-- 12지역 10스테이지 클리어 후에는 nil 입니다.
function AreaProgress.getLobbySpawnAreaId(playerData: PlayerData?): number?
	if playerData == nil or playerData.Account.EnteredArea1Stage1 ~= true then
		return nil
	end

	return AreaProgress.getLobbyFacingAreaId(playerData)
end

return AreaProgress
