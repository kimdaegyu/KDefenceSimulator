--!strict
--[[
	TargetingService
	역할: 타워 타겟팅(사거리 내 적 탐색, 우선순위) 연산을 담당합니다.

	AttackType 규칙:
	  - Ground: MoveType이 'Fly'이거나 공중 상태(IsAirborne)인 유닛은 타겟팅 제외
	  - All: 지상·공중 모든 유닛 타겟팅 가능
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))
local TowerData = require(Shared:WaitForChild("TowerData"))

export type TargetCandidate = {
	UnitId: string,
	Position: Vector3,
	Distance: number,
	MoveType: Enums.MoveType,
	IsAirborne: boolean?, -- MoveType과 무관하게 일시적으로 공중에 뜬 상태 (예: 넉백, 점프)
}

local TargetingService = {}

function TargetingService.init()
	-- TODO: 타겟 후보 갱신 주기 설정
end

-- AttackType 기준으로 해당 후보를 타겟팅할 수 있는지 판정합니다.
function TargetingService.canTarget(attackType: Enums.AttackType, candidate: TargetCandidate): boolean
	if attackType == Enums.AttackType.All then
		return true
	end

	-- Ground: 공중 유닛 제외
	if candidate.MoveType == Enums.MoveType.Fly then
		return false
	end

	if candidate.IsAirborne == true then
		return false
	end

	return true
end

function TargetingService.findTargetsInRange(
	towerPosition: Vector3,
	towerId: string,
	candidates: { TargetCandidate }
): { TargetCandidate }
	local towerStats = TowerData.getTower(towerId)
	if towerStats == nil then
		return {}
	end

	local results: { TargetCandidate } = {}
	for _, candidate in candidates do
		if candidate.Distance > towerStats.Range then
			continue
		end

		if not TargetingService.canTarget(towerStats.AttackType, candidate) then
			continue
		end

		table.insert(results, candidate)
	end

	table.sort(results, function(a, b)
		return a.Distance < b.Distance
	end)

	return results
end

function TargetingService.selectPrimaryTarget(
	towerPosition: Vector3,
	towerId: string,
	candidates: { TargetCandidate }
): TargetCandidate?
	local inRange = TargetingService.findTargetsInRange(towerPosition, towerId, candidates)
	return inRange[1]
end

return TargetingService
