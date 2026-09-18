--!strict
--[[
	CostManager
	역할: 유저별 CurrentEnergy 관리. 시작 에너지 설정, Phase 중 재생, 유닛 소환 비용 차감.
	      자동 충전은 Phase 시작 시 켜지고, 해당 Phase Red MainTower 파괴 시 일시 중지됩니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))

local MATCH_STATE_NAME = "MatchState"
local REGEN_POLL_SECONDS = 0.1

local CostManager = {}

local playerEnergy: { [Player]: number } = {}
local regenThread: thread? = nil
local isRunning = false
local isMatchActive = false
local isRegenActive = false
local energyGetSec = 1
local matchStartClock = 0

local function getMatchState(): Folder?
	local existing = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	return nil
end

local function publishRegenState()
	local matchState = getMatchState()
	if matchState == nil then
		return
	end
	matchState:SetAttribute("EnergyRegenActive", isRegenActive)
	matchState:SetAttribute("EnergyGetSec", energyGetSec)
end

local function clampEnergy(amount: number): number
	return math.clamp(amount, Constants.Energy.Min, Constants.Energy.Max)
end

local function setPlayerEnergy(player: Player, amount: number)
	local clampedEnergy = clampEnergy(amount)
	playerEnergy[player] = clampedEnergy
	player:SetAttribute("CurrentEnergy", clampedEnergy)
end

function CostManager.getCurrentEnergy(player: Player): number
	return playerEnergy[player] or Constants.Energy.Min
end

function CostManager.canAfford(player: Player, cost: number): boolean
	return CostManager.getCurrentEnergy(player) >= cost
end

function CostManager.trySpend(player: Player, cost: number): boolean
	if not CostManager.canAfford(player, cost) then
		return false
	end

	setPlayerEnergy(player, CostManager.getCurrentEnergy(player) - cost)
	return true
end

function CostManager.addEnergy(player: Player, amount: number)
	setPlayerEnergy(player, CostManager.getCurrentEnergy(player) + amount)
end

function CostManager.initPlayer(player: Player)
	setPlayerEnergy(player, IngameConstants.Energy.Starting)
end

function CostManager.cleanupPlayer(player: Player)
	playerEnergy[player] = nil
end

function CostManager.setRegen(active: boolean, intervalSeconds: number?)
	isRegenActive = active
	if typeof(intervalSeconds) == "number" and intervalSeconds > 0 then
		energyGetSec = intervalSeconds
	end
	publishRegenState()
end

function CostManager.startMatch()
	isMatchActive = true
	matchStartClock = os.clock()
end

function CostManager.stopMatch()
	isMatchActive = false
	isRegenActive = false
	matchStartClock = 0
	publishRegenState()
end

function CostManager.isFeverActive(): boolean
	if not isMatchActive then
		return false
	end

	return os.clock() - matchStartClock >= Constants.Match.FeverStartSeconds
end

local function regenerateEnergy()
	for player in playerEnergy do
		if player.Parent == nil then
			continue
		end

		setPlayerEnergy(player, CostManager.getCurrentEnergy(player) + 1)
	end
end

local function stopEnergyRegen()
	isRunning = false
	if regenThread ~= nil then
		task.cancel(regenThread)
		regenThread = nil
	end
end

local function startEnergyRegen()
	stopEnergyRegen()

	isRunning = true
	regenThread = task.spawn(function()
		local elapsed = 0
		while isRunning do
			task.wait(REGEN_POLL_SECONDS)
			if not isRegenActive then
				elapsed = 0
				continue
			end

			elapsed += REGEN_POLL_SECONDS
			local interval = math.max(energyGetSec, REGEN_POLL_SECONDS)
			if elapsed >= interval then
				elapsed -= interval
				regenerateEnergy()
			end
		end
	end)
end

local connectionsBound = false

function CostManager.init()
	table.clear(playerEnergy)
	isMatchActive = false
	isRegenActive = false
	energyGetSec = 1
	matchStartClock = 0
	stopEnergyRegen()
	publishRegenState()

	if not connectionsBound then
		connectionsBound = true
		Players.PlayerAdded:Connect(function(player)
			CostManager.initPlayer(player)
		end)

		Players.PlayerRemoving:Connect(function(player)
			CostManager.cleanupPlayer(player)
		end)
	end

	for _, player in Players:GetPlayers() do
		CostManager.initPlayer(player)
	end

	startEnergyRegen()
end

return CostManager
