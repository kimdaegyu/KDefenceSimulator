--!strict
--[[
	CostManager
	역할: 유저별 CurrentEnergy 관리. 시작 에너지 설정, 초당 재생, 유닛 소환 비용 차감.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))

local CostManager = {}

local playerEnergy: { [Player]: number } = {}
local regenThread: thread? = nil
local isRunning = false
local isMatchActive = false
local matchStartClock = 0

local FEVER_REGEN_MULTIPLIER = 2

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

local function getRegenPerSecond(): number
	local baseRegen = Constants.Energy.RegenPerSecond

	if not isMatchActive then
		return baseRegen
	end

	local elapsedSeconds = os.clock() - matchStartClock
	if elapsedSeconds >= Constants.Match.FeverStartSeconds then
		return baseRegen * FEVER_REGEN_MULTIPLIER
	end

	return baseRegen
end

function CostManager.startMatch()
	isMatchActive = true
	matchStartClock = os.clock()
end

function CostManager.stopMatch()
	isMatchActive = false
	matchStartClock = 0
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

		setPlayerEnergy(player, CostManager.getCurrentEnergy(player) + getRegenPerSecond())
	end
end

local function startEnergyRegen()
	if regenThread ~= nil then
		return
	end

	isRunning = true
	regenThread = task.spawn(function()
		while isRunning do
			task.wait(1)
			regenerateEnergy()
		end
	end)
end

local connectionsBound = false

function CostManager.init()
	table.clear(playerEnergy)
	isRunning = false
	isMatchActive = false
	matchStartClock = 0

	if regenThread ~= nil then
		task.cancel(regenThread)
		regenThread = nil
	end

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
