--!strict
--[[
	WaveManager (Server)
	역할: 웨이브 진행, 적 스폰 스케줄링, 웨이브 클리어/실패 판정을 서버에서 관리합니다.
	      EnemyData를 참조하여 각 웨이브의 적 구성을 불러옵니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local EnemyData = require(Shared:WaitForChild("EnemyData"))

local WaveManager = {}

WaveManager.CurrentWave = 0
WaveManager.IsActive = false
WaveManager.AliveEnemies = 0

function WaveManager.startWave(waveNumber: number): boolean
	local waveEntries = EnemyData.getWave(waveNumber)
	if waveEntries == nil then
		warn(`[WaveManager] Wave {waveNumber} is not defined.`)
		return false
	end

	if WaveManager.IsActive then
		warn("[WaveManager] A wave is already in progress.")
		return false
	end

	WaveManager.CurrentWave = waveNumber
	WaveManager.IsActive = true

	task.spawn(function()
		for _, entry in waveEntries do
			local enemyStats = EnemyData.getEnemy(entry.EnemyId)
			if enemyStats == nil then
				warn(`[WaveManager] Unknown enemy: {entry.EnemyId}`)
				continue
			end

			for _ = 1, entry.Count do
				WaveManager.AliveEnemies += 1
				-- TODO: 실제 적 모델 스폰 로직 연결
				task.wait(entry.SpawnInterval)
			end
		end

		WaveManager.IsActive = false
	end)

	return true
end

function WaveManager.onEnemyDefeated()
	WaveManager.AliveEnemies = math.max(0, WaveManager.AliveEnemies - 1)

	if WaveManager.AliveEnemies == 0 and not WaveManager.IsActive then
		-- TODO: 웨이브 클리어 보상 및 다음 웨이브 준비
	end
end

function WaveManager.init()
	WaveManager.CurrentWave = 0
	WaveManager.IsActive = false
	WaveManager.AliveEnemies = 0
end

WaveManager.init()
