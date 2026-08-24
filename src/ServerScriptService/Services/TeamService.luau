--!strict
--[[
	TeamService
	역할: Blue/Red 팀 멤버 배정 및 Red 팀 PvE(NPC)/PvP(유저) 모드 관리.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Enums = require(Shared:WaitForChild("Enums"))
local Team = require(Shared:WaitForChild("Team"))

export type TeamState = {
	Members: { Player },
}

local TeamService = {}

TeamService.BlueTeam = {
	Members = {},
} :: TeamState

TeamService.RedTeam = {
	Members = {},
} :: TeamState

TeamService.RedTeamMode = Team.getDefaultRedTeamMode() :: Team.RedTeamMode

local function getTeamState(teamType: Enums.TeamType): TeamState
	if teamType == Enums.TeamType.Blue then
		return TeamService.BlueTeam
	end

	return TeamService.RedTeam
end

local function setPlayerTeamAttribute(player: Player, teamType: Enums.TeamType?)
	if teamType == nil then
		player:SetAttribute("TeamType", nil)
		return
	end

	player:SetAttribute("TeamType", teamType)
end

local function removePlayerFromAllTeams(player: Player)
	local blueIndex = table.find(TeamService.BlueTeam.Members, player)
	if blueIndex then
		table.remove(TeamService.BlueTeam.Members, blueIndex)
	end

	local redIndex = table.find(TeamService.RedTeam.Members, player)
	if redIndex then
		table.remove(TeamService.RedTeam.Members, redIndex)
	end

	setPlayerTeamAttribute(player, nil)
end

local isInitialized = false

function TeamService.init()
	table.clear(TeamService.BlueTeam.Members)
	table.clear(TeamService.RedTeam.Members)
	TeamService.RedTeamMode = Team.getDefaultRedTeamMode()

	if not isInitialized then
		isInitialized = true
		Players.PlayerAdded:Connect(function(player)
			TeamService.tryAssignPlayerToBlue(player)
		end)

		Players.PlayerRemoving:Connect(function(player)
			TeamService.removePlayer(player)
		end)
	end

	for _, player in Players:GetPlayers() do
		TeamService.tryAssignPlayerToBlue(player)
	end
end

function TeamService.getRedTeamMode(): Team.RedTeamMode
	return TeamService.RedTeamMode
end

function TeamService.isRedTeamNpcControlled(): boolean
	return Team.isRedTeamNpcMode(TeamService.RedTeamMode)
end

function TeamService.setRedTeamMode(mode: Team.RedTeamMode): boolean
	if mode == "PvE" then
		if #TeamService.RedTeam.Members > 0 then
			warn("[TeamService] Cannot switch Red team to PvE while players are assigned.")
			return false
		end

		TeamService.RedTeamMode = "PvE"
		return true
	end

	if #TeamService.RedTeam.Members == 0 then
		warn("[TeamService] Red team PvP mode requires at least one player.")
		return false
	end

	TeamService.RedTeamMode = "PvP"
	return true
end

function TeamService.getTeamMembers(teamType: Enums.TeamType): { Player }
	local teamState = getTeamState(teamType)
	return table.clone(teamState.Members)
end

function TeamService.getTeamMemberCount(teamType: Enums.TeamType): number
	return #getTeamState(teamType).Members
end

function TeamService.getPlayerTeam(player: Player): Enums.TeamType?
	local teamType = player:GetAttribute("TeamType")
	if typeof(teamType) ~= "string" then
		return nil
	end

	return Enums.parseTeamType(teamType)
end

function TeamService.areHostile(teamA: Enums.TeamType, teamB: Enums.TeamType): boolean
	return teamA ~= teamB
end

function TeamService.tryAssignPlayerToBlue(player: Player): boolean
	if TeamService.getPlayerTeam(player) ~= nil then
		return true
	end

	return TeamService.addPlayerToTeam(player, Enums.TeamType.Blue)
end

function TeamService.addPlayerToTeam(player: Player, teamType: Enums.TeamType): boolean
	local config = Team.getConfig(teamType)

	if not config.AllowsPlayers then
		warn(`[TeamService] Team '{teamType}' does not allow players.`)
		return false
	end

	if teamType == Enums.TeamType.Red and TeamService.isRedTeamNpcControlled() then
		warn("[TeamService] Red team is NPC-controlled (PvE). Switch to PvP before assigning players.")
		return false
	end

	local teamState = getTeamState(teamType)
	if not Team.canAddPlayer(teamType, #teamState.Members) then
		warn(`[TeamService] Team '{teamType}' is full (max {config.MaxMembers}).`)
		return false
	end

	removePlayerFromAllTeams(player)
	table.insert(teamState.Members, player)
	setPlayerTeamAttribute(player, teamType)

	if teamType == Enums.TeamType.Red then
		TeamService.RedTeamMode = "PvP"
	end

	return true
end

function TeamService.removePlayer(player: Player)
	removePlayerFromAllTeams(player)

	if #TeamService.RedTeam.Members == 0 and TeamService.RedTeamMode == "PvP" then
		TeamService.RedTeamMode = Team.getDefaultRedTeamMode()
	end
end

function TeamService.movePlayerToTeam(player: Player, teamType: Enums.TeamType): boolean
	if teamType == Enums.TeamType.Red and TeamService.isRedTeamNpcControlled() then
		TeamService.RedTeamMode = "PvP"
	end

	return TeamService.addPlayerToTeam(player, teamType)
end

return TeamService
