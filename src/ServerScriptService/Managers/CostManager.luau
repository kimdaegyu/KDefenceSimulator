--!strict
--[[
	CostManager
	역할: 유저별 CurrentEnergy 관리. 시작 에너지 설정, Phase 중 재생, 유닛 소환 비용 차감.
	      전투 중 최대 에너지 증가도 같은 에너지 상태에서 처리합니다.
	      레이드는 유닛 소환으로 에너지를 한 번 쓰기 전에는 강화를 막습니다.
	      자동 충전은 Phase 시작 시 켜지고, 해당 Phase Red MainTower 파괴 시 일시 중지됩니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local EnergyUpgradeData = require(Data:WaitForChild("EnergyUpgradeData"))

local Services = ServerScriptService:WaitForChild("Services")

local MATCH_STATE_NAME = "MatchState"
local ENERGY_REMOTE_FOLDER_NAME = "EnergyRemotes"
local REQUEST_ENERGY_MAX_UPGRADE_REMOTE_NAME = "RequestEnergyMaxUpgrade"
local REGEN_POLL_SECONDS = 0.1

local CostManager = {}

local playerEnergy: { [Player]: number } = {}
local summonBlocked: { [Player]: boolean } = {}
local playerMaxEnergy: { [Player]: number } = {}
local playerUpgradeLevel: { [Player]: number } = {}
local upgradeBusy: { [Player]: boolean } = {}
-- 레이드에서 이번 매치에 소환으로 에너지를 쓴 유저. 쓰기 전에는 강화를 거절합니다.
local spentOnSummon: { [Player]: boolean } = {}
local upgradeRequiresPriorSummon = false
local regenThread: thread? = nil
local simulationPauseBegan: number? = nil
local isRunning = false
local isMatchActive = false
local isRegenActive = false
local energyGetSec = 1
local matchStartClock = 0
local extraRegen: (() -> ())? = nil

-- 레이드 재접속용. 전투 중 나간 유저의 에너지·최대치·강화 단계·소환 차단을 UserId 로 보관합니다.
type RetainedEnergy = {
	Energy: number,
	MaxEnergy: number,
	UpgradeLevel: number,
	Blocked: boolean,
	SpentOnSummon: boolean,
}
local retainAcrossRejoin = false
local lateStartingEnergy: number? = nil
local retainedByUserId: { [number]: RetainedEnergy } = {}
-- 이번 매치에서 에너지를 한 번이라도 초기화한 UserId. 늦은 첫 도착도 초기화는 한 번뿐입니다.
local initializedUserIds: { [number]: boolean } = {}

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

local function getPlayerMaxEnergy(player: Player): number
	return playerMaxEnergy[player] or EnergyUpgradeData.BaseMaxEnergy
end

local function clampEnergy(player: Player, amount: number): number
	return math.clamp(amount, Constants.Energy.Min, getPlayerMaxEnergy(player))
end

local function publishUpgradeState(player: Player)
	player:SetAttribute("MaxEnergy", getPlayerMaxEnergy(player))
	player:SetAttribute("EnergyUpgradeLevel", playerUpgradeLevel[player] or 0)
	player:SetAttribute("EnergyUpgradeLocked", upgradeRequiresPriorSummon and spentOnSummon[player] ~= true)
end

local function resetUpgradeState(player: Player)
	playerUpgradeLevel[player] = 0
	playerMaxEnergy[player] = EnergyUpgradeData.getMaxEnergy(0)
	upgradeBusy[player] = false
	publishUpgradeState(player)
end

local function setPlayerEnergy(player: Player, amount: number)
	local clampedEnergy = clampEnergy(player, amount)
	playerEnergy[player] = clampedEnergy
	player:SetAttribute("CurrentEnergy", clampedEnergy)
end

function CostManager.getCurrentEnergy(player: Player): number
	return playerEnergy[player] or Constants.Energy.Min
end

function CostManager.canAfford(player: Player, cost: number): boolean
	return CostManager.getCurrentEnergy(player) >= cost
end

function CostManager.setSummonBlocked(player: Player, blocked: boolean)
	summonBlocked[player] = if blocked then true else nil
end

function CostManager.isSummonBlocked(player: Player): boolean
	return summonBlocked[player] == true
end

function CostManager.noteSummonEnergySpent(player: Player)
	if spentOnSummon[player] == true then
		return
	end

	spentOnSummon[player] = true
	publishUpgradeState(player)
end

function CostManager.trySpend(player: Player, cost: number): boolean
	if CostManager.isSummonBlocked(player) or not CostManager.canAfford(player, cost) then
		return false
	end

	setPlayerEnergy(player, CostManager.getCurrentEnergy(player) - cost)
	return true
end

function CostManager.addEnergy(player: Player, amount: number)
	setPlayerEnergy(player, CostManager.getCurrentEnergy(player) + amount)
end

function CostManager.tryUpgradeMaxEnergy(player: Player): boolean
	if not isMatchActive or player.Parent == nil then
		return false
	end

	if upgradeBusy[player] == true or (upgradeRequiresPriorSummon and spentOnSummon[player] ~= true) then
		return false
	end

	upgradeBusy[player] = true

	local level = playerUpgradeLevel[player]
	if level == nil then
		upgradeBusy[player] = false
		return false
	end

	local offer = EnergyUpgradeData.getOffer(level)
	if offer == nil or getPlayerMaxEnergy(player) ~= offer.MaxEnergy then
		upgradeBusy[player] = false
		return false
	end

	if not CostManager.trySpend(player, offer.Cost) then
		upgradeBusy[player] = false
		return false
	end

	playerUpgradeLevel[player] = level + 1
	playerMaxEnergy[player] = offer.NextMaxEnergy
	publishUpgradeState(player)
	upgradeBusy[player] = false
	return true
end

function CostManager.canUpgradeMaxEnergy(player: Player): boolean
	if not isMatchActive or player.Parent == nil or upgradeBusy[player] == true then
		return false
	end
	if upgradeRequiresPriorSummon and spentOnSummon[player] ~= true then
		return false
	end

	local level = playerUpgradeLevel[player]
	if level == nil then
		return false
	end

	local offer = EnergyUpgradeData.getOffer(level)
	if offer == nil or getPlayerMaxEnergy(player) ~= offer.MaxEnergy then
		return false
	end

	return CostManager.canAfford(player, offer.Cost)
end

function CostManager.initPlayer(player: Player)
	local retained = if retainAcrossRejoin and isMatchActive then retainedByUserId[player.UserId] else nil
	if retained ~= nil then
		retainedByUserId[player.UserId] = nil
		playerUpgradeLevel[player] = retained.UpgradeLevel
		playerMaxEnergy[player] = retained.MaxEnergy
		spentOnSummon[player] = if retained.SpentOnSummon then true else nil
		upgradeBusy[player] = false
		publishUpgradeState(player)
		setPlayerEnergy(player, retained.Energy)
		summonBlocked[player] = if retained.Blocked then true else nil
		return
	end
	resetUpgradeState(player)
	if retainAcrossRejoin and isMatchActive and lateStartingEnergy ~= nil and initializedUserIds[player.UserId] ~= true then
		setPlayerEnergy(player, lateStartingEnergy)
	else
		setPlayerEnergy(player, IngameConstants.Energy.Starting)
	end
	if isMatchActive then
		initializedUserIds[player.UserId] = true
	end
end

function CostManager.cleanupPlayer(player: Player)
	if retainAcrossRejoin and isMatchActive and playerEnergy[player] ~= nil then
		retainedByUserId[player.UserId] = {
			Energy = playerEnergy[player],
			MaxEnergy = getPlayerMaxEnergy(player),
			UpgradeLevel = playerUpgradeLevel[player] or 0,
			Blocked = summonBlocked[player] == true,
			SpentOnSummon = spentOnSummon[player] == true,
		}
	end
	playerEnergy[player] = nil
	playerMaxEnergy[player] = nil
	playerUpgradeLevel[player] = nil
	upgradeBusy[player] = nil
	summonBlocked[player] = nil
	spentOnSummon[player] = nil
end

-- 레이드 파티 매치에서만 켭니다. lateEnergy 는 전투 중 처음 도착한 유저의 시작 에너지입니다.
function CostManager.setRetainAcrossRejoin(enabled: boolean, lateEnergy: number?)
	retainAcrossRejoin = enabled
	lateStartingEnergy = lateEnergy
	if not enabled then
		table.clear(retainedByUserId)
		table.clear(initializedUserIds)
	end
end

function CostManager.setSimulationPaused(paused: boolean)
	if paused then
		if simulationPauseBegan == nil then
			simulationPauseBegan = os.clock()
		end
		return
	end
	if simulationPauseBegan ~= nil and isMatchActive then
		matchStartClock += os.clock() - simulationPauseBegan
	end
	simulationPauseBegan = nil
end

function CostManager.setExtraRegen(callback: (() -> ())?)
	extraRegen = callback
end

function CostManager.setRegen(active: boolean, intervalSeconds: number?)
	isRegenActive = active
	if typeof(intervalSeconds) == "number" and intervalSeconds > 0 then
		energyGetSec = intervalSeconds
	end
	publishRegenState()
end

function CostManager.resetToStartingEnergy(startingEnergy: number)
	for player in playerEnergy do
		resetUpgradeState(player)
		setPlayerEnergy(player, startingEnergy)
	end
end

function CostManager.startMatch(startingEnergy: number?, lockUpgradeUntilSummon: boolean?)
	isMatchActive = true
	upgradeRequiresPriorSummon = lockUpgradeUntilSummon == true
	matchStartClock = os.clock()
	table.clear(retainedByUserId)
	table.clear(initializedUserIds)
	table.clear(spentOnSummon)

	for player in playerEnergy do
		resetUpgradeState(player)
		local energy = if startingEnergy ~= nil then startingEnergy else CostManager.getCurrentEnergy(player)
		setPlayerEnergy(player, energy)
		initializedUserIds[player.UserId] = true
	end
end

function CostManager.stopMatch()
	isMatchActive = false
	upgradeRequiresPriorSummon = false
	isRegenActive = false
	matchStartClock = 0
	table.clear(summonBlocked)
	table.clear(spentOnSummon)
	table.clear(retainedByUserId)
	table.clear(initializedUserIds)
	extraRegen = nil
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
		if player.Parent == nil or summonBlocked[player] == true then
			continue
		end

		setPlayerEnergy(player, CostManager.getCurrentEnergy(player) + 1)
	end
	if extraRegen ~= nil then
		extraRegen()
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
			if simulationPauseBegan ~= nil then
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

local function ensureEnergyRemoteFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(ENERGY_REMOTE_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = ENERGY_REMOTE_FOLDER_NAME
	folder.Parent = ReplicatedStorage
	return folder
end

local function ensureRequestEnergyMaxUpgradeRemote(): RemoteEvent
	local folder = ensureEnergyRemoteFolder()
	local existing = folder:FindFirstChild(REQUEST_ENERGY_MAX_UPGRADE_REMOTE_NAME)
	if existing ~= nil then
		assert(existing:IsA("RemoteEvent"), `{REQUEST_ENERGY_MAX_UPGRADE_REMOTE_NAME} must be a RemoteEvent`)
		return existing
	end

	local remote = Instance.new("RemoteEvent")
	remote.Name = REQUEST_ENERGY_MAX_UPGRADE_REMOTE_NAME
	remote.Parent = folder
	return remote
end

function CostManager.init()
	table.clear(playerEnergy)
	table.clear(playerMaxEnergy)
	table.clear(playerUpgradeLevel)
	table.clear(upgradeBusy)
	table.clear(spentOnSummon)
	upgradeRequiresPriorSummon = false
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

		local requestUpgrade = ensureRequestEnergyMaxUpgradeRemote()
		requestUpgrade.OnServerEvent:Connect(function(player: Player)
			CostManager.tryUpgradeMaxEnergy(player)
		end)
	end

	for _, player in Players:GetPlayers() do
		CostManager.initPlayer(player)
	end

	startEnergyRegen()
end

return CostManager
