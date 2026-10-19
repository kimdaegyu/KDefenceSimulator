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
local AreaLiberation = require(Shared:WaitForChild("AreaLiberation"))
local Enums = require(Shared:WaitForChild("Enums"))
local AreaData = require(Data:WaitForChild("AreaData"))

local AreaDisplayTextUtil = {}

-- 번호와 이름 사이의 구분자. 번역문에는 넣지 않습니다.
AreaDisplayTextUtil.Separator = "·"

-- 나이트 101~112 는 같은 일반 지역 1~12 로 맞춥니다.
function AreaDisplayTextUtil.getLobbyAreaId(areaId: number): number?
	if typeof(areaId) ~= "number" or areaId ~= math.floor(areaId) then
		return nil
	end

	local assetId = AreaData.getAssetAreaId(areaId)
	if not AreaLiberation.isLobbySignArea(assetId) then
		return nil
	end

	return assetId
end

function AreaDisplayTextUtil.formatAreaIndex(areaId: number): string?
	local lobbyId = AreaDisplayTextUtil.getLobbyAreaId(areaId)
	if lobbyId == nil then
		return nil
	end

	return string.format("%02d", lobbyId)
end

function AreaDisplayTextUtil.isNightArea(areaId: number): boolean
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Night
end

-- 클리어 전 Area.AreaN.Name, 클리어 후 Area.AreaN.ClearedName.
-- 나이트 지역은 진행도와 관계없이 항상 클리어 후 이름을 씁니다.
function AreaDisplayTextUtil.getSelectableNameKey(areaId: number, cleared: boolean): string?
	local lobbyId = AreaDisplayTextUtil.getLobbyAreaId(areaId)
	if lobbyId == nil then
		return nil
	end

	local area = AreaData.getArea(lobbyId)
	if area == nil then
		return nil
	end

	local showClearedName = cleared or AreaDisplayTextUtil.isNightArea(areaId)
	if not showClearedName then
		return area.NameKey
	end

	return AreaLiberation.clearedNameKey(area.NameKey)
end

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
