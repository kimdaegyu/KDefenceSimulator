--!strict
--[[
	DeckManager
	역할: 매치별 플레이어 인게임 덱을 저장된 5칸 순서 그대로 Player Attribute 에 올립니다.
	      소환 후에도 칸의 유닛은 유지됩니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Enums = require(Shared:WaitForChild("Enums"))
local IngameDeckUtil = require(Util:WaitForChild("IngameDeckUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

type DeckState = IngameDeckUtil.DeckState

local DeckManager = {}

local playerStates: { [Player]: DeckState } = {}
local isInitialized = false

local function publishState(player: Player, state: DeckState)
	for slotIndex = 1, IngameDeckUtil.HAND_SLOT_COUNT do
		player:SetAttribute(IngameDeckUtil.getHandAttributeName(slotIndex), state.HandSlots[slotIndex])
	end

	player:SetAttribute(IngameDeckUtil.ATTRIBUTE_NEXT, nil)
end

local function clearPublishedState(player: Player)
	for slotIndex = 1, IngameDeckUtil.HAND_SLOT_COUNT do
		player:SetAttribute(IngameDeckUtil.getHandAttributeName(slotIndex), 0)
	end

	player:SetAttribute(IngameDeckUtil.ATTRIBUTE_NEXT, nil)
end

local function shouldManagePlayer(player: Player): boolean
	local teamType = player:GetAttribute("TeamType")
	return typeof(teamType) == "string" and teamType == Enums.TeamType.Blue
end

function DeckManager.initMatchForPlayer(player: Player)
	if not shouldManagePlayer(player) then
		return
	end

	local playerData = PlayerDataService.waitFor(player)
	if playerData == nil then
		warn(`[DeckManager] {player.Name} PlayerData 를 불러오지 못해 덱 초기화를 건너뜁니다.`)
		return
	end

	local state = IngameDeckUtil.createMatchState(playerData.Deck)
	playerStates[player] = state
	publishState(player, state)
end

function DeckManager.initMatchForAllPlayers()
	for _, player in Players:GetPlayers() do
		DeckManager.initMatchForPlayer(player)
	end
end

function DeckManager.clearMatch()
	table.clear(playerStates)

	for _, player in Players:GetPlayers() do
		clearPublishedState(player)
	end
end

function DeckManager.cleanupPlayer(player: Player)
	playerStates[player] = nil
	clearPublishedState(player)
end

function DeckManager.getHandUnitId(player: Player, slotIndex: number): number?
	local state = playerStates[player]
	if state == nil then
		return nil
	end

	return state.HandSlots[slotIndex]
end

function DeckManager.validateHandUnit(player: Player, slotIndex: number, unitId: number): boolean
	if slotIndex < 1 or slotIndex > IngameDeckUtil.HAND_SLOT_COUNT then
		return false
	end

	local handUnitId = DeckManager.getHandUnitId(player, slotIndex)
	return handUnitId ~= nil and handUnitId > 0 and handUnitId == unitId
end

function DeckManager.init()
	table.clear(playerStates)

	if not isInitialized then
		isInitialized = true

		Players.PlayerRemoving:Connect(function(player: Player)
			DeckManager.cleanupPlayer(player)
		end)

		Players.PlayerAdded:Connect(function(player: Player)
			task.defer(function()
				local matchState = ReplicatedStorage:FindFirstChild("MatchState")
				if matchState == nil then
					return
				end

				local phase = matchState:GetAttribute("MatchPhase")
				if phase ~= "Preparation" and phase ~= "Playing" then
					return
				end

				DeckManager.initMatchForPlayer(player)
			end)
		end)
	end
end

return DeckManager
