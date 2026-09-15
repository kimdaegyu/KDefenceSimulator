--!strict
--[[
	AuraPowerData
	역할: 오오라 파워 단계 Config. AuraPowerDataSheet.xlsx에서 스탯을 로드합니다.
]]

local Shared = script.Parent.Parent
local DataLoader = require(Shared:WaitForChild("DataLoader"))

export type AuraPowerStats = {
	ReqShard: number,
	PowerUpGold: number,
	Radius: number,
	AttackBonus: number,
	AttackSpeedBonus: number,
	DamageReduction: number,
	HealthRegen: number,
}

local AuraPowerData = {}

AuraPowerData.AuraPowers = DataLoader.loadAuraPowerRows() :: { [number]: AuraPowerStats }

function AuraPowerData.getAuraPower(auraPower: number): AuraPowerStats?
	if auraPower ~= math.floor(auraPower) or auraPower < 1 then
		return nil
	end

	return AuraPowerData.AuraPowers[auraPower]
end

function AuraPowerData.getAllIds(): { number }
	local ids: { number } = {}

	for auraPowerId in AuraPowerData.AuraPowers do
		table.insert(ids, auraPowerId)
	end

	table.sort(ids)
	return ids
end

return AuraPowerData
