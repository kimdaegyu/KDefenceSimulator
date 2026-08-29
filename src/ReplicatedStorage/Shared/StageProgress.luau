--!strict
--[[
	StageProgress
	역할: 일반(Normal) 스테이지의 단계 클리어·입장 가능 여부를 계산합니다.

	규칙:
	  - StageType=Normal 에만 적용합니다.
	  - 단계는 1 ~ MaxStep.
	  - 이전 단계 SubStages 기록이 있어야 다음 단계 또는 다음 스테이지에 입장합니다.
	  - 클리어 기록이 없으면 첫 일반 스테이지의 1단계만 입장할 수 있습니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")

local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local StageData = require(Data:WaitForChild("StageData"))

export type PlayerData = PlayerDataSchema.PlayerData

local StageProgress = {}

function StageProgress.getNormalStageIds(): { number }
	return StageData.getStageIdsByType(Enums.StageType.Normal)
end

function StageProgress.getFirstNormalStageId(): number?
	return StageProgress.getNormalStageIds()[1]
end

function StageProgress.isStepCleared(playerData: PlayerData?, stageId: number, step: number): boolean
	return PlayerDataSchema.IsSubStageCleared(playerData, PlayerDataSchema.stageKey(stageId), step)
end

local function getPreviousNormalStageId(stageId: number): number?
	local normalIds = StageProgress.getNormalStageIds()
	for index, currentId in normalIds do
		if currentId == stageId then
			if index <= 1 then
				return nil
			end

			return normalIds[index - 1]
		end
	end

	return nil
end

function StageProgress.isNormalStage(stageId: number): boolean
	local stage = StageData.getStage(stageId)
	return stage ~= nil and stage.StageType == Enums.StageType.Normal
end

function StageProgress.isStageUnlocked(playerData: PlayerData?, stageId: number): boolean
	local stage = StageData.getStage(stageId)
	if stage == nil then
		return false
	end

	if stage.StageType ~= Enums.StageType.Normal then
		return true
	end

	local previousStageId = getPreviousNormalStageId(stageId)
	if previousStageId == nil then
		return true
	end

	local previousStage = StageData.getStage(previousStageId)
	if previousStage == nil then
		return false
	end

	return StageProgress.isStepCleared(playerData, previousStageId, previousStage.MaxStep)
end

function StageProgress.canEnter(playerData: PlayerData?, stageId: number, step: number): boolean
	local stage = StageData.getStage(stageId)
	if stage == nil then
		return false
	end

	if typeof(step) ~= "number" or step < 1 or step > stage.MaxStep then
		return false
	end

	if stage.StageType ~= Enums.StageType.Normal then
		return true
	end

	if not StageProgress.isStageUnlocked(playerData, stageId) then
		return false
	end

	if step <= 1 then
		return true
	end

	return StageProgress.isStepCleared(playerData, stageId, step - 1)
end

function StageProgress.getHighestEnterableStep(playerData: PlayerData?, stageId: number): number?
	local stage = StageData.getStage(stageId)
	if stage == nil then
		return nil
	end

	if stage.StageType ~= Enums.StageType.Normal then
		return 1
	end

	if not StageProgress.isStageUnlocked(playerData, stageId) then
		return nil
	end

	local highest = 1
	for currentStep = 1, stage.MaxStep do
		if not StageProgress.isStepCleared(playerData, stageId, currentStep) then
			break
		end

		highest = math.min(currentStep + 1, stage.MaxStep)
	end

	return highest
end

function StageProgress.getDefaultEntry(): (number, number)
	local firstStageId = StageProgress.getFirstNormalStageId()
	if firstStageId == nil then
		return 1, 1
	end

	return firstStageId, 1
end

function StageProgress.resolveMatchEntry(
	playerData: PlayerData?,
	requestedStageId: number,
	requestedStep: number
): (number, number)
	if StageProgress.canEnter(playerData, requestedStageId, requestedStep) then
		return requestedStageId, requestedStep
	end

	local highestStep = StageProgress.getHighestEnterableStep(playerData, requestedStageId)
	if highestStep ~= nil then
		return requestedStageId, highestStep
	end

	return StageProgress.getDefaultEntry()
end

return StageProgress
