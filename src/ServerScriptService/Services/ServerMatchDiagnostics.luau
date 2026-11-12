--!strict
--[[
	같은 Game 서버에서 개인전을 반복할 때 메모리와 인스턴스 수를 남깁니다.
	수치는 매치 경계의 기록이며, 처음 풀이 채워지는 증가와 그 이후의 증가를 구분해서 봅니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local ServerStorage = game:GetService("ServerStorage")
local Stats = game:GetService("Stats")
local Workspace = game:GetService("Workspace")

local ServerMatchDiagnostics = {}

local peakMb = 0
local restartCount = 0

local function childCount(parent: Instance?): number
	if parent == nil then
		return 0
	end
	return #parent:GetChildren()
end

local function descendantCount(parent: Instance?): number
	if parent == nil then
		return 0
	end
	return #parent:GetDescendants()
end

function ServerMatchDiagnostics.noteRestart()
	restartCount += 1
end

function ServerMatchDiagnostics.record(phase: string, matchId: string, areaId: number, stage: number, elapsed: number?)
	local memoryMb = 0
	pcall(function()
		memoryMb = Stats:GetTotalMemoryUsageMb()
	end)
	if memoryMb > peakMb then
		peakMb = memoryMb
	end

	local Services = ServerScriptService:WaitForChild("Services")
	local Managers = ServerScriptService:WaitForChild("Managers")
	local pool = require(Services:WaitForChild("UnitModelService")).poolSnapshot()
	local alive = #require(Managers:WaitForChild("UnitManager")).AliveUnits
	local collisions = require(Services:WaitForChild("CollisionService")).connectionCount()
	local combatHeartbeat = require(Services:WaitForChild("CombatService")).hasHeartbeat()
	local projectileHeartbeat = require(Services:WaitForChild("ProjectileService")).hasHeartbeat()
	local authority = ServerStorage:FindFirstChild("UnitAuthorityModels")
	local preload = ReplicatedStorage:FindFirstChild("UnitModelPreload")
	local map = Workspace:FindFirstChild("Map")
	local elapsedText = if typeof(elapsed) == "number" then string.format("%.3f", elapsed) else "-"

	print(
		`[MatchReuse] Phase={phase} JobId={game.JobId} MatchId={matchId} Area={areaId} Stage={stage} `
			.. `Restarts={restartCount} MemoryMb={string.format("%.2f", memoryMb)} PeakMb={string.format("%.2f", peakMb)} `
			.. `AuthorityDescendants={descendantCount(authority)} PoolIdle={pool.Idle}/{pool.IdleCap} PoolTypes={pool.Types} `
			.. `PoolTypeCap={pool.TypeCap} PreloadChildren={childCount(preload)} MapDescendants={descendantCount(map)} `
			.. `AliveUnits={alive} CollisionConnections={collisions} CombatHeartbeat={combatHeartbeat} `
			.. `ProjectileHeartbeat={projectileHeartbeat} Elapsed={elapsedText}`
	)
end

return ServerMatchDiagnostics
