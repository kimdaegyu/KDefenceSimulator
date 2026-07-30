--!strict
--[[
	CombatService
	역할: 전투 판정(데미지 계산, 사망 처리) 연산을 담당합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local EnemyData = require(Shared:WaitForChild("EnemyData"))

local CombatService = {}

function CombatService.init()
	-- TODO: 전투 이벤트 바인딩
end

function CombatService.calculateDamage(baseDamage: number, _defense: number?): number
	return baseDamage
end

function CombatService.applyDamage(unitId: string, damage: number, currentHealth: number): (number, boolean)
	local newHealth = math.max(0, currentHealth - damage)
	local isDead = newHealth <= 0
	return newHealth, isDead
end

function CombatService.getUnitMaxHealth(unitId: string): number?
	local stats = EnemyData.getEnemy(unitId)
	if stats == nil then
		return nil
	end

	return stats.MaxHealth
end

return CombatService
