--!strict
--[[
	PassData
	역할: 패스 Config. PassDataSheet.xlsx에서 로드합니다.
	      일반 단계의 StepExp 는 누적 경험치 도달 기준입니다.
	      StepId = REPEAT_STEP_ID 행은 일반 단계가 아닌 마지막 단계 이후 반복 보상 정의이며,
	      그 행의 StepExp 는 반복 1회당 필요한 경험치입니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type PassStep = DataLoader.PassStep

local REPEAT_STEP_ID = 999

local PassData = {}

PassData.REPEAT_STEP_ID = REPEAT_STEP_ID
PassData.Passes = DataLoader.loadPassRows()

local normalStepsByPass: { [number]: { PassStep } } = {}
local repeatStepByPass: { [number]: PassStep } = {}
local stepByPass: { [number]: { [number]: PassStep } } = {}

for passId, steps in PassData.Passes do
	local normal: { PassStep } = {}
	local byId: { [number]: PassStep } = {}
	for _, step in steps do
		if byId[step.StepId] ~= nil then
			error(`[PassData] Pass {passId} has duplicate StepId {step.StepId}.`)
		end
		byId[step.StepId] = step
		if step.StepId == REPEAT_STEP_ID then
			repeatStepByPass[passId] = step
		else
			table.insert(normal, step)
		end
	end

	local previousExp = -1
	for _, step in normal do
		if step.StepExp <= previousExp then
			warn(
				`[PassData] Pass {passId} StepId {step.StepId} StepExp({step.StepExp}) 가 이전 단계({previousExp}) 이하입니다. `
					.. "누적 경험치 기준 데이터를 확인하세요."
			)
		end
		previousExp = math.max(previousExp, step.StepExp)
	end

	normalStepsByPass[passId] = normal
	stepByPass[passId] = byId
end

function PassData.getPassSteps(passId: number): { PassStep }?
	return PassData.Passes[passId]
end

-- 반복 보상 행을 제외한 일반 단계. StepId 오름차순.
function PassData.getNormalSteps(passId: number): { PassStep }
	return normalStepsByPass[passId] or {}
end

function PassData.getRepeatStep(passId: number): PassStep?
	return repeatStepByPass[passId]
end

function PassData.getLastNormalStep(passId: number): PassStep?
	local steps = normalStepsByPass[passId]
	if steps == nil or #steps == 0 then
		return nil
	end
	return steps[#steps]
end

function PassData.getStep(passId: number, stepId: number): PassStep?
	local byId = stepByPass[passId]
	return if byId ~= nil then byId[stepId] else nil
end

function PassData.getAllPassIds(): { number }
	local passIds = {}
	for passId in PassData.Passes do
		table.insert(passIds, passId)
	end
	table.sort(passIds)
	return passIds
end

return PassData
