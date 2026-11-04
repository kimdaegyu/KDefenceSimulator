--!strict
--[[
	RaidDeck
	역할: 레이드 파티 전용 8칸 덱을 읽고 만듭니다. 일반 덱과 따로 저장합니다.
	      AttackType.Tower 유닛은 레이드 보스를 칠 수 없으므로 선택·편성·소환 모두 막습니다.
	      일반 덱을 불러와도 막힌 유닛은 그 칸에 그대로 두고 '덱 수정 필요'로 보여 줍니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")

local AreaData = require(Data:WaitForChild("AreaData"))
local UnitData = require(Data:WaitForChild("UnitData"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

export type DeckData = PlayerDataSchema.DeckData
export type PlayerData = PlayerDataSchema.PlayerData

local RaidDeck = {}

RaidDeck.SLOT_COUNT = 8

function RaidDeck.isRaidArea(areaId: number?): boolean
	if typeof(areaId) ~= "number" or areaId ~= math.floor(areaId) or areaId <= 0 then
		return false
	end
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Raid
end

-- 레이드 덱은 모든 레이드 지역이 함께 씁니다. 편집 대상 표시용으로 가장 작은 레이드 AreaId 를 돌려줍니다.
function RaidDeck.firstRaidAreaId(): number?
	local ids = AreaData.getAreaIdsByType(Enums.AreaType.Raid)
	table.sort(ids)
	return ids[1]
end

-- 레이드에서 쓸 수 없는 유닛인지(데이터에 없거나 AttackType.Tower)입니다.
function RaidDeck.isBannedUnit(unitId: number): boolean
	local stats = UnitData.getUnit(unitId)
	return stats == nil or stats.AttackType == Enums.AttackType.Tower
end

function RaidDeck.get(data: PlayerData): DeckData
	return data.RaidDeck
end

function RaidDeck.ensure(data: PlayerData): DeckData
	return data.RaidDeck
end

function RaidDeck.slotUnitId(deck: DeckData, slotIndex: number): number
	local value = (deck :: any)[`UnitSlot{slotIndex}`]
	if typeof(value) ~= "number" then
		return 0
	end
	return value
end

function RaidDeck.isEmpty(deck: DeckData): boolean
	for slotIndex = 1, RaidDeck.SLOT_COUNT do
		if RaidDeck.slotUnitId(deck, slotIndex) > 0 then
			return false
		end
	end
	return true
end

-- 일반 덱을 레이드 덱으로 그대로 복사합니다. 막힌 유닛도 칸에 남겨 수정이 필요함을 보여 줍니다.
function RaidDeck.copyFrom(data: PlayerData, source: DeckData)
	local target = data.RaidDeck
	target.MainTower = source.MainTower
	target.SubTower = source.SubTower
	for slotIndex = 1, RaidDeck.SLOT_COUNT do
		(target :: any)[`UnitSlot{slotIndex}`] = RaidDeck.slotUnitId(source, slotIndex)
	end
end

return RaidDeck
