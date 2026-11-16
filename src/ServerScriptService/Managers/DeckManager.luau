--!strict
--[[
	DeckManager
	역할: 매치 시작 때 검증한 덱을 한 번 섞어 손패 4칸과 Next 로 고정합니다.
	      속성 던전은 입장한 지역의 전용 덱 8칸을 이 손패와 대기열에 고정합니다.
	      Studio 에서 그 지역 덱이 비어 있으면 저장하지 않고 일반 덱으로 전투를 시작합니다.
	      전투 중 덱이 바뀌어도 이 손패와 대기열은 바꾸지 않습니다.
	      소환이 성공한 뒤에만 5종 이상 대기열을 돌립니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Enums = require(Shared:WaitForChild("Enums"))
local IngameDeckUtil = require(Util:WaitForChild("IngameDeckUtil"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local RaidDeck = require(Shared:WaitForChild("RaidDeck"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

type DeckState = IngameDeckUtil.DeckState

type RuntimeState = {
	Deck: DeckState,
	Busy: { [number]: boolean },
}

local DeckManager = {}

local playerStates: { [Player]: RuntimeState } = {}
-- 레이드 재접속용. 전투 중 나간 유저의 손패·대기열을 UserId 로 보관했다가 돌아오면 그대로 돌려줍니다.
local retainedStates: { [number]: RuntimeState } = {}
local retainAcrossRejoin = false
local isInitialized = false

local function publishState(player: Player, state: DeckState)
	for slotIndex = 1, IngameDeckUtil.HAND_SLOT_COUNT do
		player:SetAttribute(IngameDeckUtil.getHandAttributeName(slotIndex), state.Hand[slotIndex] or 0)
	end
	for slotIndex = IngameDeckUtil.HAND_SLOT_COUNT + 1, DeckRules.MAX_EQUIPPED do
		player:SetAttribute(IngameDeckUtil.getHandAttributeName(slotIndex), nil)
	end
	local nextUnitId = state.NextUnitId
	player:SetAttribute(IngameDeckUtil.ATTRIBUTE_NEXT, if nextUnitId > 0 then nextUnitId else nil)
end

local function clearPublishedState(player: Player)
	for slotIndex = 1, DeckRules.MAX_EQUIPPED do
		player:SetAttribute(IngameDeckUtil.getHandAttributeName(slotIndex), nil)
	end
	player:SetAttribute(IngameDeckUtil.ATTRIBUTE_NEXT, nil)
end

local function shouldManagePlayer(player: Player): boolean
	local teamType = player:GetAttribute("TeamType")
	return typeof(teamType) == "string" and teamType == Enums.TeamType.Blue
end

function DeckManager.initMatchForPlayer(player: Player, areaId: number?)
	if not shouldManagePlayer(player) then
		return
	end

	local resolvedAreaId = areaId
	if resolvedAreaId == nil then
		local matchState = ReplicatedStorage:FindFirstChild("MatchState")
		local published = if matchState ~= nil then matchState:GetAttribute("AreaId") else nil
		if typeof(published) == "number" then
			resolvedAreaId = published
		end
	end

	local retained = retainedStates[player.UserId]
	if retained ~= nil then
		retainedStates[player.UserId] = nil
		table.clear(retained.Busy)
		playerStates[player] = retained
		publishState(player, retained.Deck)
		return
	end

	local playerData = PlayerDataService.waitFor(player)
	if playerData == nil then
		warn(`[DeckManager] {player.Name} PlayerData 를 불러오지 못해 덱 초기화를 건너뜁니다.`)
		return
	end

	local state = IngameDeckUtil.createMatchState(playerData, resolvedAreaId)
	if RunService:IsStudio() and resolvedAreaId ~= nil then
		if RaidDeck.isRaidArea(resolvedAreaId) and RaidDeck.isEmpty(playerData.RaidDeck) then
			state = IngameDeckUtil.createMatchStateFromUnits(DeckRules.collectStudioRaidFallbackUnits(playerData))
		else
			local elementFallback = DeckRules.collectStudioElementFallbackUnits(playerData, resolvedAreaId)
			if elementFallback ~= nil then
				state = IngameDeckUtil.createMatchStateFromUnits(elementFallback)
			end
		end
	end
	playerStates[player] = {
		Deck = state,
		Busy = {},
	}
	publishState(player, state)
end

function DeckManager.initMatchForAllPlayers(areaId: number?)
	for _, player in Players:GetPlayers() do
		DeckManager.initMatchForPlayer(player, areaId)
	end
end

function DeckManager.clearMatch()
	table.clear(playerStates)
	table.clear(retainedStates)
	-- 손패 속성은 그대로 둡니다. 승패 결과 뒤에도 하단 슬롯에 마지막 유닛이 남습니다.
	-- 서버 런타임은 비우므로 결과 화면에서 추가 소환은 되지 않습니다.
end

function DeckManager.setRetainAcrossRejoin(enabled: boolean)
	retainAcrossRejoin = enabled
	if not enabled then
		table.clear(retainedStates)
	end
end

function DeckManager.cleanupPlayer(player: Player)
	local runtime = playerStates[player]
	if retainAcrossRejoin and runtime ~= nil then
		retainedStates[player.UserId] = runtime
	end
	playerStates[player] = nil
	clearPublishedState(player)
end

function DeckManager.cloneMatchDeck(player: Player): DeckRules.MatchDeck?
	local runtime = playerStates[player]
	if runtime == nil then
		return nil
	end
	local deck = runtime.Deck
	return {
		Hand = table.clone(deck.Hand),
		Queue = table.clone(deck.Queue),
		NextUnitId = deck.NextUnitId,
		Rotates = deck.Rotates,
	}
end

function DeckManager.getHandUnitId(player: Player, slotIndex: number): number?
	local runtime = playerStates[player]
	if runtime == nil then
		return nil
	end
	return runtime.Deck.Hand[slotIndex]
end

function DeckManager.validateHandUnit(player: Player, slotIndex: number, unitId: number): boolean
	if slotIndex < 1 or slotIndex > IngameDeckUtil.HAND_SLOT_COUNT then
		return false
	end
	local handUnitId = DeckManager.getHandUnitId(player, slotIndex)
	return handUnitId ~= nil and handUnitId > 0 and handUnitId == unitId
end

-- 같은 손패 칸의 중복 요청은 첫 처리가 끝나기 전에 거절합니다. 실패하면 카드를 돌리지 않습니다.
function DeckManager.beginHandSummon(player: Player, slotIndex: number, unitId: number): boolean
	if not DeckManager.validateHandUnit(player, slotIndex, unitId) then
		return false
	end
	local runtime = playerStates[player]
	if runtime == nil or runtime.Busy[slotIndex] == true then
		return false
	end
	runtime.Busy[slotIndex] = true
	return true
end

function DeckManager.finishHandSummon(player: Player, slotIndex: number, success: boolean)
	local runtime = playerStates[player]
	if runtime == nil then
		return
	end
	if success then
		DeckRules.commitSummon(runtime.Deck, slotIndex)
		publishState(player, runtime.Deck)
	end
	runtime.Busy[slotIndex] = false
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
