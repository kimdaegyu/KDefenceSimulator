--!strict
--[[
	EnergyUpgradeData
	역할: 전투 중 최대 에너지 증가 단계.
	      비용은 Const 에서만 읽고, 최대 에너지는 기본값에서 단계마다 같은 폭으로 올라갑니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Constants = require(Shared:WaitForChild("Constants"))
local ConstData = require(Data:WaitForChild("ConstData"))

local BASE_MAX_ENERGY = Constants.Energy.Max
local MAX_ENERGY_PER_LEVEL = 5
local MAX_UPGRADE_LEVEL = 4

local COST_IDS = {
	"ENERGY_MAX_UPGRADE_COST_1",
	"ENERGY_MAX_UPGRADE_COST_2",
	"ENERGY_MAX_UPGRADE_COST_3",
	"ENERGY_MAX_UPGRADE_COST_4",
}

export type EnergyUpgradeOffer = {
	Level: number,
	MaxEnergy: number,
	NextMaxEnergy: number,
	Cost: number,
}

local function requireCost(constId: string): number
	local cost = ConstData.getNumber(constId)
	if cost == nil then
		error(`[EnergyUpgradeData] Const '{constId}' 가 없습니다.`)
	end

	return cost
end

local offers: { [number]: EnergyUpgradeOffer } = {}
for index, constId in COST_IDS do
	local level = index - 1
	offers[level] = {
		Level = level,
		MaxEnergy = BASE_MAX_ENERGY + MAX_ENERGY_PER_LEVEL * level,
		NextMaxEnergy = BASE_MAX_ENERGY + MAX_ENERGY_PER_LEVEL * (level + 1),
		Cost = requireCost(constId),
	}
end

local EnergyUpgradeData = {}

EnergyUpgradeData.BaseMaxEnergy = BASE_MAX_ENERGY
EnergyUpgradeData.MaxLevel = MAX_UPGRADE_LEVEL

function EnergyUpgradeData.getMaxEnergy(level: number): number
	local clampedLevel = math.clamp(math.floor(level), 0, MAX_UPGRADE_LEVEL)
	return BASE_MAX_ENERGY + MAX_ENERGY_PER_LEVEL * clampedLevel
end

function EnergyUpgradeData.getOffer(level: number): EnergyUpgradeOffer?
	return offers[math.floor(level)]
end

return EnergyUpgradeData
