--!strict
--[[
	EnemyData
	역할: 적 유닛 스탯을 ReplicatedStorage.Shared.Data.EnemyData(CSV)에서 로드합니다.
	      웨이브 구성은 EnemyId(Id)를 참조하며, 표시 이름은 LocalizationTable 키(NameKey)를 사용합니다.

	데이터 편집: src/shared/EnemyDataSheet.csv (Id, NameKey, MaxHealth, Speed, Reward)
]]

local Localization = require(script.Parent:WaitForChild("Localization"))
local DataLoader = require(script.Parent:WaitForChild("DataLoader"))

export type EnemyStats = {
	NameKey: string,
	MaxHealth: number,
	Speed: number,
	Reward: number,
}

export type WaveEntry = {
	EnemyId: string,
	Count: number,
	SpawnInterval: number,
}

local EnemyData = {}

EnemyData.Enemies = DataLoader.loadEnemyRows()

-- 웨이브 구성: EnemyId는 EnemyData.csv의 Id와 일치해야 합니다.
EnemyData.Waves = {
	[1] = {
		{ EnemyId = "Grunt", Count = 5, SpawnInterval = 1.5 },
	} :: { WaveEntry },

	[2] = {
		{ EnemyId = "Grunt", Count = 8, SpawnInterval = 1.2 },
		{ EnemyId = "Runner", Count = 3, SpawnInterval = 2.0 },
	} :: { WaveEntry },
}

function EnemyData.getEnemy(enemyId: string): EnemyStats?
	return EnemyData.Enemies[enemyId]
end

function EnemyData.getWave(waveNumber: number): { WaveEntry }?
	return EnemyData.Waves[waveNumber]
end

function EnemyData.getLocalizedName(enemyId: string, player: Player?): string?
	local enemy = EnemyData.getEnemy(enemyId)
	if enemy == nil then
		return nil
	end

	return Localization.getTextAsync(enemy.NameKey, player)
end

return EnemyData
