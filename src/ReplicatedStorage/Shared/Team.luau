--!strict
--[[
	Team
	역할: Blue/Red 팀 규칙과 멤버 제한 Config.
	      Blue: 1~4명의 유저
	      Red:  PvE(NPC) 또는 1~4명의 유저
]]

local Enums = require(script.Parent:WaitForChild("Enums"))

export type RedTeamMode = "PvE" | "PvP"

export type TeamConfig = {
	TeamType: Enums.TeamType,
	MaxMembers: number,
	MinMembers: number,
	AllowsPlayers: boolean,
	AllowsNpc: boolean,
}

local Team = {}

Team.MAX_PLAYERS_PER_TEAM = 4
Team.MIN_PLAYERS_PER_TEAM = 1

Team.Configs = {
	Blue = {
		TeamType = Enums.TeamType.Blue,
		MaxMembers = Team.MAX_PLAYERS_PER_TEAM,
		MinMembers = Team.MIN_PLAYERS_PER_TEAM,
		AllowsPlayers = true,
		AllowsNpc = false,
	} :: TeamConfig,

	Red = {
		TeamType = Enums.TeamType.Red,
		MaxMembers = Team.MAX_PLAYERS_PER_TEAM,
		MinMembers = Team.MIN_PLAYERS_PER_TEAM,
		AllowsPlayers = true,
		AllowsNpc = true,
	} :: TeamConfig,
}

function Team.getConfig(teamType: Enums.TeamType): TeamConfig
	local config = Team.Configs[teamType]
	if config == nil then
		error(`[Team] Unknown team type: {teamType}`)
	end

	return config
end

function Team.canAddPlayer(teamType: Enums.TeamType, currentMemberCount: number): boolean
	local config = Team.getConfig(teamType)
	return currentMemberCount < config.MaxMembers
end

function Team.isValidPlayerCount(teamType: Enums.TeamType, memberCount: number): boolean
	local config = Team.getConfig(teamType)
	return memberCount >= config.MinMembers and memberCount <= config.MaxMembers
end

function Team.isRedTeamNpcMode(redTeamMode: RedTeamMode): boolean
	return redTeamMode == "PvE"
end

function Team.isRedTeamPlayerMode(redTeamMode: RedTeamMode): boolean
	return redTeamMode == "PvP"
end

function Team.getDefaultRedTeamMode(): RedTeamMode
	return "PvE"
end

return Team
