--!strict
--[[
	Enums
	역할: 데이터시트(CSV) 문자열 값과 1:1로 대응하는 Enum 정의 및 파싱 함수 모음.
	      CSV에 새 타입 값을 추가할 때 이 모듈의 정의·파서도 함께 갱신하세요.
]]

export type AttackType = "All" | "Ground"
export type MoveType = "Base" | "Fix" | "Walk" | "Fly" | "Fire"
export type TeamType = "Blue" | "Red"
export type UnitState = "Idle" | "Moving" | "Attacking" | "Dead"
export type BaseTowerType = "MainTower" | "LeftTower" | "RightTower" | "Unit"
export type SummonPositionType = "Left" | "Right"

local Enums = {}

-- 공격 타입: 타겟팅 가능한 대상 범위
Enums.AttackType = {
	All = "All" :: AttackType, -- 지상·공중 모두 타겟팅 가능
	Ground = "Ground" :: AttackType, -- 지상 유닛만 타겟팅 가능
}

-- 이동 타입: 배치·이동 AI 동작 방식
Enums.MoveType = {
	Base = "Base" :: MoveType, -- 지정된 본진(BasePoints) 중 한 곳에 배치
	Fix = "Fix" :: MoveType, -- 소환 위치에 고정 (이동 없음)
	Walk = "Walk" :: MoveType, -- 경로 노드를 따라 지상 이동
	Fly = "Fly" :: MoveType, -- 경로 무시, 공중 고도 유지 직선 이동
	Fire = "Fire" :: MoveType, -- 경로 무시, 목표를 향해 포물선 이동
}

-- 팀 타입: Blue(아군), Red(적군)
Enums.TeamType = {
	Blue = "Blue" :: TeamType,
	Red = "Red" :: TeamType,
}

-- 유닛 상태: 대기, 이동, 공격, 사망
Enums.UnitState = {
	Idle = "Idle" :: UnitState,
	Moving = "Moving" :: UnitState,
	Attacking = "Attacking" :: UnitState,
	Dead = "Dead" :: UnitState,
}

-- 초기 배치 타워 타입
Enums.BaseTowerType = {
	MainTower = "MainTower" :: BaseTowerType,
	LeftTower = "LeftTower" :: BaseTowerType,
	RightTower = "RightTower" :: BaseTowerType,
	Unit = "Unit" :: BaseTowerType,
}

-- 소환 위치 타입: 좌/우 레인
Enums.SummonPositionType = {
	Left = "Left" :: SummonPositionType,
	Right = "Right" :: SummonPositionType,
}

local VALID_ATTACK_TYPES: { [string]: AttackType } = {
	All = "All",
	Ground = "Ground",
}

local VALID_MOVE_TYPES: { [string]: MoveType } = {
	Base = "Base",
	Fix = "Fix",
	Walk = "Walk",
	Fly = "Fly",
	Fire = "Fire",
}

local VALID_TEAM_TYPES: { [string]: TeamType } = {
	Blue = "Blue",
	Red = "Red",
}

local VALID_UNIT_STATES: { [string]: UnitState } = {
	Idle = "Idle",
	Moving = "Moving",
	Attacking = "Attacking",
	Dead = "Dead",
}

local VALID_BASE_TOWER_TYPES: { [string]: BaseTowerType } = {
	MainTower = "MainTower",
	LeftTower = "LeftTower",
	RightTower = "RightTower",
	Unit = "Unit",
}

local VALID_SUMMON_POSITION_TYPES: { [string]: SummonPositionType } = {
	Left = "Left",
	Right = "Right",
}

function Enums.parseAttackType(value: string): AttackType?
	return VALID_ATTACK_TYPES[value]
end

function Enums.parseMoveType(value: string): MoveType?
	return VALID_MOVE_TYPES[value]
end

function Enums.parseTeamType(value: string): TeamType?
	return VALID_TEAM_TYPES[value]
end

function Enums.parseUnitState(value: string): UnitState?
	return VALID_UNIT_STATES[value]
end

function Enums.parseBaseTowerType(value: string): BaseTowerType?
	return VALID_BASE_TOWER_TYPES[value]
end

function Enums.parseSummonPositionType(value: string): SummonPositionType?
	return VALID_SUMMON_POSITION_TYPES[value]
end

function Enums.getOpposingTeamType(teamType: TeamType): TeamType
	if teamType == "Blue" then
		return "Red"
	end

	return "Blue"
end

return Enums
