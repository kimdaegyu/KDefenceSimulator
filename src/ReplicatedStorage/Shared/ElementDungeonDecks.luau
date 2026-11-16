--!strict
--[[
	ElementDungeonDecks
	역할: 속성 던전마다 따로 두는 8칸 덱을 읽고 만듭니다.
	      보유·레벨은 유닛 기록을 그대로 쓰고, 슬롯 구성과 순서만 던전별로 저장합니다.
	      없는 덱은 빈 0/8 이며, 저장본에 일반 덱을 복사하지 않습니다.
	      Studio 에서 Game Place 를 직접 열 때 빈 덱이면 전투만 일반 덱을 씁니다.
]]

local Shared = script.Parent
local Data = Shared:WaitForChild("Data")

local AreaData = require(Data:WaitForChild("AreaData"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local DeckDataUtil = require(Shared:WaitForChild("Util"):WaitForChild("DeckDataUtil"))

export type DeckData = PlayerDataSchema.DeckData
export type PlayerData = PlayerDataSchema.PlayerData

local ElementDungeonDecks = {}

function ElementDungeonDecks.empty(): DeckData
	return {
		MainTower = 0,
		SubTower = 0,
		UnitSlot1 = 0,
		UnitSlot2 = 0,
		UnitSlot3 = 0,
		UnitSlot4 = 0,
		UnitSlot5 = 0,
		UnitSlot6 = 0,
		UnitSlot7 = 0,
		UnitSlot8 = 0,
	}
end

function ElementDungeonDecks.isElementArea(areaId: number): boolean
	if typeof(areaId) ~= "number" or areaId ~= math.floor(areaId) or areaId <= 0 then
		return false
	end
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Element
end

function ElementDungeonDecks.get(data: PlayerData, areaId: number): DeckData
	local stored = data.ElementDungeonDecks[PlayerDataSchema.areaKey(areaId)]
	if stored == nil then
		return ElementDungeonDecks.empty()
	end
	return stored
end

-- 저장할 덱이 없으면 빈 덱을 만들어 그 지역에만 붙입니다.
function ElementDungeonDecks.ensure(data: PlayerData, areaId: number): DeckData
	local key = PlayerDataSchema.areaKey(areaId)
	local stored = data.ElementDungeonDecks[key]
	if stored == nil then
		stored = ElementDungeonDecks.empty()
		data.ElementDungeonDecks[key] = stored
	end
	return stored
end

-- 칸에 유닛이 하나도 없으면 아직 셋팅하지 않은 덱입니다. 타워 칸은 보지 않습니다.
function ElementDungeonDecks.isEmpty(deck: DeckData): boolean
	for slotIndex = 1, DeckDataUtil.SLOT_COUNT do
		if DeckDataUtil.getSlotUnitId(deck, slotIndex) > 0 then
			return false
		end
	end
	return true
end

-- 일반 덱의 8칸을 그 속성 던전 덱으로 복사합니다. 다른 속성 덱과 일반 덱은 바꾸지 않습니다.
function ElementDungeonDecks.copyFrom(data: PlayerData, areaId: number, source: DeckData)
	if not ElementDungeonDecks.isElementArea(areaId) then
		return
	end
	local target = ElementDungeonDecks.ensure(data, areaId)
	target.MainTower = source.MainTower
	target.SubTower = source.SubTower
	for slotIndex = 1, DeckDataUtil.SLOT_COUNT do
		DeckDataUtil.setSlotUnitId(target, slotIndex, DeckDataUtil.getSlotUnitId(source, slotIndex))
	end
end

return ElementDungeonDecks
