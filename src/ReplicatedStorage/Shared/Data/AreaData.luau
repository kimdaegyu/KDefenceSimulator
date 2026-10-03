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
	-- 기본 전투영역을 Z축으로 양 진영에 추가 확장하는 studs. 없으면 0.
	Distance: number,
	-- "r;g;b" (0~255). 빈 칸이면 Ground Color 를 바꾸지 않습니다.
	GroundColor: string,
	-- Enum.Material 이름. 빈 칸이면 Ground Material 을 바꾸지 않습니다.
	GroundMaterial: string,
	Rewards: { AreaRewardEntry },
}

local AreaData = {}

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

function AreaData.getLocalizedName(areaId: number, player: Player?): string?
	local area = AreaData.getArea(areaId)
	if area == nil then
		return nil
	end

	return Localization.getTextAsync(area.NameKey, player)
end

return AreaData
