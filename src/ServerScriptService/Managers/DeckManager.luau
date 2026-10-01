--!strict
--[[
	DeckManager
	역할: 매치별 플레이어 인게임 덱 상태(4 슬롯 + Next)를 관리하고 Player Attribute 로 동기화합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Enums = require(Shared:WaitForChild("Enums"))
local IngameDeckUtil = require(Util:WaitForChild("IngameDeckUtil"))
local SummonFeedbackData = require(Data:WaitForChild("SummonFeedbackData"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

type DeckState = IngameDeckUtil.DeckState

local DeckManager = {}

local playerStates: { [Player]: DeckState } = {}
local slotUnlockAt: { [Player]: { [number]: number } } = {}
local matchRandom = Random.new()
local isInitialized = false

local function clearSlotLocks(player: Player)
	slotUnlockAt[player] = nil
end

local function isSlotLocked(player: Player, slotIndex: number): boolean
	local locks = slotUnlockAt[player]
	if locks == nil then
		return false
	end

	local unlockAt = locks[slotIndex]
	return unlockAt ~= nil and os.clock() < unlockAt
end

local function lockSlotForTransition(player: Player, slotIndex: number)
	local locks = slotUnlockAt[player]
	if locks == nil then
		locks = {}
		slotUnlockAt[player] = locks
	end

	locks[slotIndex] = os.clock() + SummonFeedbackData.getEmptyDuration() + SummonFeedbackData.getMoveDuration()
end

local function publishState(player: Player, state: DeckState)
	for slotIndex = 1, IngameDeckUtil.HAND_SLOT_COUNT do
		player:SetAttribute(IngameDeckUtil.getHandAttributeName(slotIndex), state.HandSlots[slotIndex])
	end

	player:SetAttribute(IngameDeckUtil.ATTRIBUTE_NEXT, state.NextUnitId)
end

local function clearPublishedState(player: Player)
	for slotIndex = 1, IngameDeckUtil.HAND_SLOT_COUNT do
		player:SetAttribute(IngameDeckUtil.getHandAttributeName(slotIndex), 0)
	end

	player:SetAttribute(IngameDeckUtil.ATTRIBUTE_NEXT, 0)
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

	local sourceUnitIds = IngameDeckUtil.extractDeckUnitIds(playerData.Deck)
	local shuffledOrder = IngameDeckUtil.shuffleUnitIds(sourceUnitIds, matchRandom)
	local state = IngameDeckUtil.createInitialState(shuffledOrder)

	playerStates[player] = state
	clearSlotLocks(player)
	publishState(player, state)
end

function DeckManager.initMatchForAllPlayers()
	for _, player in Players:GetPlayers() do
		DeckManager.initMatchForPlayer(player)
	end
end

function DeckManager.clearMatch()
	table.clear(playerStates)
	table.clear(slotUnlockAt)

	for _, player in Players:GetPlayers() do
		clearPublishedState(player)
	end
end

function DeckManager.cleanupPlayer(player: Player)
	playerStates[player] = nil
	clearSlotLocks(player)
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

	if isSlotLocked(player, slotIndex) then
		return false
	end

	local handUnitId = DeckManager.getHandUnitId(player, slotIndex)
	return handUnitId ~= nil and handUnitId == unitId
end

function DeckManager.consumeHandSlot(player: Player, slotIndex: number)
	local state = playerStates[player]
	if state == nil then
		return
	end

	local nextState = IngameDeckUtil.advanceAfterSummon(state, slotIndex)
	playerStates[player] = nextState
	lockSlotForTransition(player, slotIndex)
	publishState(player, nextState)
end

function DeckManager.init()
	table.clear(playerStates)
	table.clear(slotUnlockAt)
	matchRandom = Random.new()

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
