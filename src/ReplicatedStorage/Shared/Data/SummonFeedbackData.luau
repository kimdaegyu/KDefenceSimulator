--!strict
--[[
	SummonFeedbackData
	역할: 소환 슬롯 교체와 전투 HUD Pulse 에 쓰는 Const 값.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local ConstData = require(Data:WaitForChild("ConstData"))

local EMPTY_DURATION_ID = "SUMMON_SLOT_EMPTY_DURATION"
local MOVE_DURATION_ID = "SUMMON_NEXT_MOVE_DURATION"
local ENERGY_PULSE_SCALE_ID = "ENERGY_LABEL_PULSE_SCALE"
local BUTTON_PULSE_SCALE_ID = "AVAILABLE_BUTTON_PULSE_SCALE"

local function requireNumber(constId: string): number
	local value = ConstData.getNumber(constId)
	if value == nil then
		error(`[SummonFeedbackData] Const '{constId}' 가 없습니다.`)
	end

	return value
end

local SummonFeedbackData = {}

function SummonFeedbackData.getEmptyDuration(): number
	return requireNumber(EMPTY_DURATION_ID)
end

function SummonFeedbackData.getMoveDuration(): number
	return requireNumber(MOVE_DURATION_ID)
end

function SummonFeedbackData.getEnergyLabelPulseScale(): number
	return requireNumber(ENERGY_PULSE_SCALE_ID)
end

function SummonFeedbackData.getAvailableButtonPulseScale(): number
	return requireNumber(BUTTON_PULSE_SCALE_ID)
end

return SummonFeedbackData
