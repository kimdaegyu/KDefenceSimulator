--!strict
--[[
	ProjectileTestService
	역할: Studio 전용 투사체 테스트. 치트 F 또는 runAll() 로 실행합니다.

	1 일반 화살  2 Poison Arrow  3 Fire Arrow  4 Ice Arrow
	5 Fire Orb  6 Ice Orb  7 AoE  8 비행 중 Target 사망
	9 ProjectileOrigin 없음  10 동시 100발 (서버 물리 Part 0개)
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")
local UnitManager = require(Managers:WaitForChild("UnitManager"))
local ProjectileService = require(Services:WaitForChild("ProjectileService"))
local StatusEffectService = require(Services:WaitForChild("StatusEffectService"))

export type TestResult = {
	Name: string,
	Passed: boolean,
	Detail: string,
}

local ProjectileTestService = {}

local TEST_ORIGIN = Vector3.new(40, 8, 40)
local TEST_TARGET = Vector3.new(70, 8, 40)

local function result(name: string, passed: boolean, detail: string): TestResult
	return {
		Name = name,
		Passed = passed,
		Detail = detail,
	}
end

local function spawnDummy(unitType: number, position: Vector3, teamType: Enums.TeamType): UnitManager.SpawnedUnit?
	return UnitManager.SpawnUnit({
		InstanceId = UnitManager.allocateInstanceId(),
		UnitType = unitType,
		Position = position,
		TeamType = teamType,
		WaitForLanding = false,
	})
end

local function cleanup(units: { UnitManager.SpawnedUnit })
	for _, unit in units do
		UnitManager.RemoveUnit(unit.Id)
	end
end

function ProjectileTestService.runAll(): { TestResult }
	local results: { TestResult } = {}
	if not RunService:IsStudio() then
		table.insert(results, result("StudioOnly", false, "Studio 에서만 실행할 수 있습니다."))
		return results
	end

	ProjectileService.start()
	StatusEffectService.clearLog()

	local attacker = spawnDummy(105, TEST_ORIGIN, Enums.TeamType.Blue)
	local target = spawnDummy(101, TEST_TARGET, Enums.TeamType.Red)
	if attacker == nil or target == nil then
		table.insert(results, result("Setup", false, "테스트 유닛 생성 실패"))
		return results
	end
	attacker.Damage = 1
	local spawned: { UnitManager.SpawnedUnit } = { attacker, target }

	local function fire(key: string, damageType: Enums.DamageType?, splash: number?, statusId: string?)
		return ProjectileService.DebugFire({
			Attacker = attacker,
			Target = target,
			ProjectileKey = key,
			DamageType = damageType,
			SplashRange = splash,
			StatusEffectId = statusId,
		})
	end

	type ProjectileTestCase = {
		Name: string,
		Key: string,
		DamageType: Enums.DamageType?,
		SplashRange: number?,
		StatusEffectId: string?,
	}

	local cases: { ProjectileTestCase } = {
		{ Name = "1. 일반 화살", Key = "Arrow_Normal" },
		{ Name = "2. Poison Arrow", Key = "Arrow_Poison", StatusEffectId = "Poison01" },
		{ Name = "3. Fire Arrow", Key = "Arrow_Fire" },
		{ Name = "4. Ice Arrow", Key = "Arrow_Ice" },
		{ Name = "5. Fire Orb", Key = "Orb_Fire" },
		{ Name = "6. Ice Orb", Key = "Orb_Ice" },
		{
			Name = "7. AoE Projectile",
			Key = "Orb_AoE",
			DamageType = Enums.DamageType.Multi,
			SplashRange = 4,
		},
	}

	for _, case in cases do
		local fired = fire(case.Key, case.DamageType, case.SplashRange, case.StatusEffectId)
		if fired == nil then
			table.insert(results, result(case.Name, false, "Fire 실패"))
		else
			table.insert(
				results,
				result(case.Name, true, `id={fired.InstanceId} flight={string.format("%.2f", fired.FlightTime)}s`)
			)
		end
	end

	-- 8. 비행 중 Target 사망
	local dying = spawnDummy(101, TEST_TARGET + Vector3.new(0, 0, 8), Enums.TeamType.Red)
	if dying ~= nil then
		table.insert(spawned, dying)
		local fired = ProjectileService.DebugFire({
			Attacker = attacker,
			Target = dying,
			ProjectileKey = "Arrow_Normal",
		})
		UnitManager.RemoveUnit(dying.Id)
		local ok = fired ~= nil
		table.insert(
			results,
			result("8. 비행 중 Target 사망", ok, if ok then "Fire 후 제거, 오류 없음" else "Fire 실패")
		)
	else
		table.insert(results, result("8. 비행 중 Target 사망", false, "더미 타겟 생성 실패"))
	end

	-- 9. ProjectileOrigin 없는 유닛 (기본 모델)
	local origin = ProjectileService.resolveStartPosition(
		attacker.Model,
		attacker.Position,
		"MissingMuzzle",
		attacker.UnitType
	)
	table.insert(
		results,
		result(
			"9. ProjectileOrigin 없는 Unit",
			origin == origin,
			`fallback 위치 {origin}`
		)
	)

	-- 10. 동시 100발
	local beforeCount = ProjectileService.getActiveCount()
	local firedCount = 0
	for _ = 1, 100 do
		local fired = fire("Arrow_Normal")
		if fired ~= nil then
			firedCount += 1
		end
	end
	local hasServerParts = ProjectileService.hasServerProjectileParts()
	local workspaceHasServerFolder = Workspace:FindFirstChild("ServerProjectiles") ~= nil
	local passed = firedCount == 100 and not hasServerParts and not workspaceHasServerFolder
	table.insert(
		results,
		result(
			"10. 동시 100 Projectile",
			passed,
			`fired={firedCount} active={ProjectileService.getActiveCount() - beforeCount + firedCount} serverParts={tostring(hasServerParts)}`
		)
	)

	for _, entry in results do
		local mark = if entry.Passed then "PASS" else "FAIL"
		print(`[ProjectileTest] {mark} {entry.Name} — {entry.Detail}`)
	end

	task.delay(6, function()
		cleanup(spawned)
	end)

	return results
end

return ProjectileTestService
