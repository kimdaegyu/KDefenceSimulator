--!strict
--[[
	Constants
	역할: 프로젝트 전반에서 참조하는 게임플레이 상수 모음.
]]

export type EnergyConstants = {
	Starting: number,
	Min: number,
	Max: number,
	RegenPerSecond: number,
}

export type MatchConstants = {
	DurationSeconds: number,
	FeverStartSeconds: number,
}

local Constants = {}

Constants.Energy = {
	Starting = 5,
	Min = 0,
	Max = 10,
	RegenPerSecond = 1,
} :: EnergyConstants

Constants.Match = {
	DurationSeconds = 180,
	FeverStartSeconds = 120,
} :: MatchConstants

return Constants
