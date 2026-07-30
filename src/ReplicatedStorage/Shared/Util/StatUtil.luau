--!strict
--[[
	StatUtil
	역할: TowerDataSheet + TowerLevelDataSheet를 조합한 레벨별 타워 스탯을
	      게임 시작 시 1회 계산해 캐시하고, 조회 시 연산 없이 반환합니다.

	사용 예:
	  StatUtil.init()
	  local stats = StatUtil.getTowerStats("Basic", 5)
	  print(stats.Damage, stats.Hp)
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))
local TowerData = require(Shared:WaitForChild("TowerData"))

export type TowerLevelStats = {
	Damage: number,
	Hp: number,
}

local StatUtil = {}

local cache: { [string]: { [number]: TowerLevelStats } } = {}
local isInitialized = false

local function roundToInteger(value: number): number
	return math.floor(value + 0.5)
end

function StatUtil.init()
	if isInitialized then
		return
	end

	local towerLevelRows = DataLoader.loadTowerLevelRows()
	table.clear(cache)

	for towerId, tower in TowerData.Towers do
		cache[towerId] = {}

		for level, levelRow in towerLevelRows do
			local statValue = levelRow.StatValue

			cache[towerId][level] = {
				Damage = roundToInteger(tower.Damage * statValue),
				Hp = roundToInteger(tower.Hp * statValue),
			}
		end
	end

	isInitialized = true
end

function StatUtil.getTowerStats(towerId: string, level: number): TowerLevelStats?
	if not isInitialized then
		StatUtil.init()
	end

	local towerCache = cache[towerId]
	if towerCache == nil then
		warn(`[StatUtil] Unknown tower id: {towerId}`)
		return nil
	end

	local stats = towerCache[level]
	if stats == nil then
		warn(`[StatUtil] Unknown level for tower '{towerId}': {level}`)
		return nil
	end

	return stats
end

function StatUtil.isInitialized(): boolean
	return isInitialized
end

return StatUtil
