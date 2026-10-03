--!strict
--[[
	AreaDisplayTextUtil
	역할: AreaDataSheet 기반 지역·스테이지 표시 문자열을 생성합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")

local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local AreaData = require(Data:WaitForChild("AreaData"))

local AreaDisplayTextUtil = {}

function AreaDisplayTextUtil.getLocalizedAreaName(areaId: number, player: Player?): string
	local areaName = AreaData.getLocalizedName(areaId, player)
	if areaName == nil or areaName == "" then
		return Localization.getTextAsync(LocalizationKeys.UI.HUD.Area, player)
	end

	return areaName
end

function AreaDisplayTextUtil.getStageDisplayName(stage: number, player: Player?): string
	local stageLabel = Localization.getTextAsync(LocalizationKeys.UI.AreaEntry.Stage, player)
	return `{stageLabel} {stage}`
end

function AreaDisplayTextUtil.getEntryTitle(areaId: number, stage: number, player: Player?): string
	local areaName = AreaDisplayTextUtil.getLocalizedAreaName(areaId, player)
	local stageDisplayName = AreaDisplayTextUtil.getStageDisplayName(stage, player)
	return `{areaName}[{stageDisplayName}]`
end

function AreaDisplayTextUtil.getHudAreaStage(areaId: number, stage: number, player: Player?): string
	local areaName = AreaDisplayTextUtil.getLocalizedAreaName(areaId, player)
	if areaName == nil or areaName == "" then
		areaName = Localization.getTextAsync(LocalizationKeys.UI.HUD.Area, player)
	end

	local stageNo = stage
	if typeof(stageNo) ~= "number" or stageNo < 1 then
		stageNo = 1
	end

	return `{areaName}-{math.floor(stageNo)}`
end

return AreaDisplayTextUtil
