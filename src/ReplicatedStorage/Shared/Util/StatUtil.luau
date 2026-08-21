--!strict
--[[
	StatUtil
	역할: UnitDataSheet + UnitLevelDataSheet를 조합한 레벨별 유닛 스탯을
	      게임 시작 시 1회 계산해 캐시하고, 조회 시 연산 없이 반환합니다.

	계산:
	  Damage = round(UnitData.Damage * UnitLevelData.StatValue)
	  Hp     = round(UnitData.Hp * UnitLevelData.StatValue)

	사용 예:
	  StatUtil.init()
	  local stats = StatUtil.getUnitStats(101, 11) -- Basic, TemporaryLevel
	  print(stats.Damage, stats.Hp)
]]

local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")
local UnitData = require(Data:WaitForChild("UnitData"))
local UnitLevelData = require(Data:WaitForChild("UnitLevelData"))

export type UnitLevelStats = {
	Damage: number,
	Hp: number,
}

local StatUtil = {}

local cache: { [number]: { [number]: UnitLevelStats } } = {}
local isInitialized = false

local function roundToInteger(value: number): number
	return math.floor(value + 0.5)
end

function StatUtil.init()
	if isInitialized then
		return
	end

	local unitLevelRows = UnitLevelData.Levels
	table.clear(cache)

	for unitId, unit in UnitData.Units do
		cache[unitId] = {}

		for level, levelRow in unitLevelRows do
			local statValue = levelRow.StatValue

			cache[unitId][level] = {
				Damage = roundToInteger(unit.Damage * statValue),
				Hp = roundToInteger(unit.Hp * statValue),
			}
		end
	end

	isInitialized = true
end

function StatUtil.getUnitStats(unitId: number, level: number): UnitLevelStats?
	if not isInitialized then
		StatUtil.init()
	end

	local unitCache = cache[unitId]
	if unitCache == nil then
		warn(`[StatUtil] Unknown unit id: {unitId}`)
		return nil
	end

	local stats = unitCache[level]
	if stats == nil then
		warn(`[StatUtil] Unknown level for unit '{unitId}': {level}`)
		return nil
	end

	return stats
end

function StatUtil.isInitialized(): boolean
	return isInitialized
end

return StatUtil
