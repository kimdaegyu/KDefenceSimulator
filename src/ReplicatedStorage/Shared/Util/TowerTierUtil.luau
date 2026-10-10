--!strict
--[[
	TowerTierUtil
	역할: PlayerData.Units 기반 Tower 경험치·Tower Tier 계산.
	      Tower 경험치 = 보유 UnitRecord.Level 합.
	      Tower Tier = TowerTierDataSheet 범위 조회.
]]

local Shared = script.Parent.Parent
local Data = Shared:WaitForChild("Data")
local AccountLevelData = require(Data:WaitForChild("AccountLevelData"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

export type PlayerData = PlayerDataSchema.PlayerData
export type ExpProgress = AccountLevelData.ExpProgress

local DEFAULT_TOWER_TIER = 1
local DEFAULT_UNIT_LEVEL = 1

local TowerTierUtil = {}

function TowerTierUtil.getTowerExperience(data: PlayerData): number
	local total = 0

	for _, record in data.Units do
		total += record.Level
	end

	return total
end

function TowerTierUtil.getTowerTier(data: PlayerData): number
	local towerExperience = TowerTierUtil.getTowerExperience(data)
	return AccountLevelData.getLevelByExp(towerExperience) or DEFAULT_TOWER_TIER
end

function TowerTierUtil.getEnergyGetSec(data: PlayerData): number
	local tierId = TowerTierUtil.getTowerTier(data)
	local row = AccountLevelData.getLevel(tierId)
	if row == nil then
		error(`[TowerTierUtil] Tower tier '{tierId}' 행이 TowerTierDataSheet 에 없습니다.`)
	end

	return row.EnergyGetSec
end

function TowerTierUtil.getExpProgress(data: PlayerData): ExpProgress
	local towerTier = TowerTierUtil.getTowerTier(data)
	local towerExperience = TowerTierUtil.getTowerExperience(data)
	return AccountLevelData.getExpProgress(towerTier, towerExperience)
end

function TowerTierUtil.getUnitLevel(data: PlayerData, unitId: number): number
	local record = data.Units[PlayerDataSchema.unitKey(unitId)]
	if record == nil then
		return DEFAULT_UNIT_LEVEL
	end

	return record.Level
end

return TowerTierUtil
