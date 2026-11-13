--!strict
--[[
	AreaData
	역할: 지역 Config. AreaDataSheet.xlsx에서 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local Enums = require(Shared:WaitForChild("Enums"))
local Localization = require(Shared:WaitForChild("Localization"))

export type AreaRewardEntry = DataLoader.AreaRewardEntry

export type AreaStats = {
	NameKey: string,
	AreaType: Enums.AreaType,
	-- AreaDataSheet.Element. 속성 던전과 레이드에 값이 있습니다.
	Element: Enums.ElementType?,
	-- 기본 전투영역을 Z축으로 양 진영에 추가 확장하는 studs. 없으면 0.
	Distance: number,
	-- "r;g;b" (0~255). 빈 칸이면 Ground Color 를 바꾸지 않습니다.
	GroundColor: string,
	-- Enum.Material 이름. 빈 칸이면 Ground Material 을 바꾸지 않습니다.
	GroundMaterial: string,
	-- Workspace.Map.AreaN.Background.SurfaceGui.ImageLabel.Image. 빈 문자열이면 바꾸지 않습니다.
	Background: string,
	-- AreaDataSheet.Bgm. rbxassetid:// 형식. 빈 문자열이면 경기 기본곡 BgmMatch 를 사용합니다.
	Bgm: string,
	-- 로비 간판. 시트 값이 잘못되면 공통 기본색이 들어 있습니다.
	NameColor: Color3,
	ClearedNameColor: Color3,
	LiberationColor: Color3,
	-- 로비 발판. 시트 값이 잘못되면 공통 기본색이 들어 있습니다.
	EntranceLockedColor: Color3,
	EntranceAvailableColor: Color3,
	EntranceClearedColor: Color3,
	Rewards: { AreaRewardEntry },
}

local AreaData = {}

-- 나이트 지역 Id = 같은 맵의 일반 지역 Id + 이 값.
-- ServerStorage.AreaAssets.AreaN 은 나이트일 때 (AreaId - offset) 폴더를 사용합니다.
local NIGHT_AREA_ID_OFFSET = 100

AreaData.Areas = DataLoader.loadAreaRows() :: { [number]: AreaStats }

function AreaData.getArea(areaId: number): AreaStats?
	return AreaData.Areas[areaId]
end

function AreaData.getAllAreaIds(): { number }
	local areaIds = {}
	for areaId in AreaData.Areas do
		table.insert(areaIds, areaId)
	end
	table.sort(areaIds)
	return areaIds
end

function AreaData.getAreaIdsByType(areaType: Enums.AreaType): { number }
	local areaIds = {}
	for areaId, area in AreaData.Areas do
		if area.AreaType == areaType then
			table.insert(areaIds, areaId)
		end
	end
	table.sort(areaIds)
	return areaIds
end

-- 같은 맵의 일반 지역 Id와 나이트 지역 Id. 짝이 없으면 nil 입니다.
function AreaData.getModePair(areaId: number): (number?, number?)
	local area = AreaData.getArea(areaId)
	if area == nil then
		return nil, nil
	end

	if area.AreaType == Enums.AreaType.Night then
		local normalId = areaId - NIGHT_AREA_ID_OFFSET
		if AreaData.getArea(normalId) == nil then
			return nil, areaId
		end
		return normalId, areaId
	end

	if area.AreaType == Enums.AreaType.Normal then
		local nightId = areaId + NIGHT_AREA_ID_OFFSET
		if AreaData.getArea(nightId) == nil then
			return areaId, nil
		end
		return areaId, nightId
	end

	return nil, nil
end

function AreaData.getAssetAreaId(areaId: number): number
	local area = AreaData.getArea(areaId)
	if area == nil or area.AreaType ~= Enums.AreaType.Night then
		return areaId
	end

	return areaId - NIGHT_AREA_ID_OFFSET
end

function AreaData.getLocalizedName(areaId: number, player: Player?): string?
	local area = AreaData.getArea(areaId)
	if area == nil then
		return nil
	end

	local text = Localization.getTextAsync(area.NameKey, player)
	if text == "" or text == area.NameKey then
		return nil
	end

	return text
end

return AreaData
