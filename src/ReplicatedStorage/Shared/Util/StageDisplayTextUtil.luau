--!strict
--[[
	StageDisplayTextUtil
	역할: StageDataSheet 기반 스테이지 표시 문자열을 생성합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")

local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local StageData = require(Data:WaitForChild("StageData"))

local StageDisplayTextUtil = {}

function StageDisplayTextUtil.getLocalizedStageName(stageId: number, player: Player?): string
	local stageName = StageData.getLocalizedName(stageId, player)
	if stageName == nil or stageName == "" then
		return Localization.getTextAsync(LocalizationKeys.UI.HUD.Stage, player)
	end

	return stageName
end

function StageDisplayTextUtil.getStepDisplayName(step: number, player: Player?): string
	local stepLabel = Localization.getTextAsync(LocalizationKeys.UI.StageEntry.Step, player)
	return `{stepLabel} {step}`
end

function StageDisplayTextUtil.getEntryTitle(stageId: number, step: number, player: Player?): string
	local stageName = StageDisplayTextUtil.getLocalizedStageName(stageId, player)
	local stepDisplayName = StageDisplayTextUtil.getStepDisplayName(step, player)
	return `{stageName}[{stepDisplayName}]`
end

return StageDisplayTextUtil
