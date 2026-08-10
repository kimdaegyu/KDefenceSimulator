--!strict
--[[
	TargetingService
	역할: 유닛 타겟팅(사거리 내 적 탐색, 우선순위) 연산을 담당합니다.

	AttackType 규칙:
	  - Ground: MoveType이 'Fly'이거나 공중 상태(IsAirborne)인 유닛은 타겟팅 제외
	  - All: 지상·공중 모든 유닛 타겟팅 가능

	TeamType 규칙:
	  - Blue / Red 팀이 다를 때만 적대 관계로 타겟팅합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Enums = require(Shared:WaitForChild("Enums"))
local UnitData = require(Data:WaitForChild("UnitData"))

export type TargetCandidate = {
	UnitId: string,
	Position: Vector3,
	Distance: number,
	MoveType: Enums.MoveType,
	TeamType: Enums.TeamType,
	IsAirborne: boolean?, -- MoveType과 무관하게 일시적으로 공중에 뜬 상태 (예: 넉백, 점프)
}

local TargetingService = {}

function TargetingService.init()
	-- TODO: 타겟 후보 갱신 주기 설정
end

function TargetingService.isHostile(attackerTeamType: Enums.TeamType, targetTeamType: Enums.TeamType): boolean
	return attackerTeamType ~= targetTeamType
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
	unitPosition: Vector3,
	unitId: string,
	attackerTeamType: Enums.TeamType,
	candidates: { TargetCandidate }
): { TargetCandidate }
	local unitStats = UnitData.getUnit(unitId)
	if unitStats == nil then
		return {}
	end

	local results: { TargetCandidate } = {}
	for _, candidate in candidates do
		if not TargetingService.isHostile(attackerTeamType, candidate.TeamType) then
			continue
		end

		if candidate.Distance > unitStats.Range then
			continue
		end

		if not TargetingService.canTarget(unitStats.AttackType, candidate) then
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
	unitPosition: Vector3,
	unitId: string,
	attackerTeamType: Enums.TeamType,
	candidates: { TargetCandidate }
): TargetCandidate?
	local inRange = TargetingService.findTargetsInRange(unitPosition, unitId, attackerTeamType, candidates)
	return inRange[1]
end

return TargetingService
