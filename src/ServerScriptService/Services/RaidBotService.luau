--!strict
--[[
	RaidBotService (Server)
	역할: Studio 레이드 테스트에서 입장한 유저와 같은 스펙의 봇을 빈 슬롯에 둡니다.
	      파티 매치도 StudioTest.Enabled 이면 같은 방식으로 채웁니다.
	      봇은 이동하지 않고, 자신의 에너지를 랜덤하게 써 소환만 합니다.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local UnitData = require(Data:WaitForChild("UnitData"))
local AuraPowerData = require(Data:WaitForChild("AuraPowerData"))
local EnergyUpgradeData = require(Data:WaitForChild("EnergyUpgradeData"))
local IngameDeckUtil = require(Util:WaitForChild("IngameDeckUtil"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local RaidDeck = require(Shared:WaitForChild("RaidDeck"))
local MapLayoutUtil = require(Util:WaitForChild("MapLayoutUtil"))
local PlacementGeometryUtil = require(Util:WaitForChild("PlacementGeometryUtil"))
local RaidLayout = require(Util:WaitForChild("RaidLayout"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local Managers = ServerScriptService:WaitForChild("Managers")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local BOT_USER_ID_BASE = -1000
local SUMMON_WAIT_MIN_SECONDS = 0.5
local SUMMON_WAIT_MAX_SECONDS = 1.6

type PlayerData = PlayerDataSchema.PlayerData

type Bot = {
	Slot: number,
	UserId: number,
	Model: Model,
	Energy: number,
	MaxEnergy: number,
	SummonBlocked: boolean,
	Deck: DeckRules.MatchDeck,
	SourceData: PlayerData,
	AuraType: Enums.AuraType,
	AuraPower: number,
}

local RaidBotService = {}

local bots: { Bot } = {}
local rng = Random.new()
local summonRunning = false
local summonThread: thread? = nil

local function placementManager()
	return require(Managers:WaitForChild("PlacementManager"))
end

local function deckManager()
	return require(Managers:WaitForChild("DeckManager"))
end

local function costManager()
	return require(Managers:WaitForChild("CostManager"))
end

local function botCount(): number
	return math.clamp(math.floor(IngameConstants.StudioTest.RaidBotCount), 1, IngameConstants.Raid.SlotCount - 1)
end

local function enabled(): boolean
	return RunService:IsStudio()
		and IngameConstants.StudioTest.Enabled
		and IngameConstants.StudioTest.RaidMember
end

local function clampEnergy(bot: Bot, amount: number): number
	return math.clamp(amount, Constants.Energy.Min, bot.MaxEnergy)
end

local function stopSummonLoop()
	summonRunning = false
	local thread = summonThread
	summonThread = nil
	if thread ~= nil and thread ~= coroutine.running() then
		task.cancel(thread)
	end
end

local function destroyBots()
	for _, bot in bots do
		if bot.Model.Parent ~= nil then
			bot.Model:Destroy()
		end
	end
	table.clear(bots)
end

local function freezeModel(model: Model)
	local scripts: { Instance } = {}
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("Script") or descendant:IsA("LocalScript") then
			table.insert(scripts, descendant)
		end
	end
	for _, scriptInstance in scripts do
		scriptInstance:Destroy()
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid ~= nil then
		humanoid.WalkSpeed = 0
		humanoid.JumpPower = 0
		humanoid.JumpHeight = 0
		humanoid.AutoRotate = false
		humanoid.PlatformStand = true
	end
	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Anchored = true
			descendant.CanCollide = false
			descendant.AssemblyLinearVelocity = Vector3.zero
			descendant.AssemblyAngularVelocity = Vector3.zero
		end
	end
end

local function createModel(owner: Player, slot: number): Model
	local source = owner.Character
	local model: Model? = nil
	if source ~= nil then
		local archivable = source.Archivable
		source.Archivable = true
		local cloned = source:Clone()
		source.Archivable = archivable
		if cloned ~= nil and cloned:IsA("Model") then
			model = cloned
		end
	end
	local created: Model = if model ~= nil then model else Instance.new("Model")
	if created:FindFirstChild("HumanoidRootPart") == nil then
		local root = Instance.new("Part")
		root.Name = "HumanoidRootPart"
		root.Size = Vector3.new(2, 2, 1)
		root.Anchored = true
		root.CanCollide = false
		root.Parent = created
		created.PrimaryPart = root
	end
	if created:FindFirstChildOfClass("Humanoid") == nil then
		local humanoid = Instance.new("Humanoid")
		humanoid.Parent = created
	end
	created.Name = `User{slot}`
	created:SetAttribute("RaidBot", true)
	created:SetAttribute("RaidSlot", slot)
	return created
end

local function placeModel(model: Model, slot: number)
	local summon = MapLayoutUtil.getRaidUserSummon(slot)
	local boss = MapLayoutUtil.getRaidBossPart()
	local root = model:FindFirstChild("HumanoidRootPart")
	if summon == nil or boss == nil or root == nil or not root:IsA("BasePart") then
		return
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local surface = PlacementGeometryUtil.getGroundSurfaceY(summon.Position.X, summon.Position.Z)
	local feet = RaidLayout.characterFeetY(surface)
	local hip = RaidLayout.rootLift(if humanoid ~= nil then humanoid.HipHeight else 0, root.Size.Y)
	if model.PrimaryPart == nil then
		model.PrimaryPart = root
	end
	model:PivotTo(RaidLayout.characterCFrame(summon.Position, boss.Position, hip, feet))
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
end

local function tryRandomSummon(bot: Bot)
	if bot.SummonBlocked then
		return
	end
	local affordable: { number } = {}
	for slotIndex = 1, IngameDeckUtil.HAND_SLOT_COUNT do
		local unitId = bot.Deck.Hand[slotIndex]
		if unitId == nil or unitId <= 0 then
			continue
		end
		local stats = UnitData.getUnit(unitId)
		if
			stats ~= nil
			and stats.ReqEnergy > 0
			and bot.Energy >= stats.ReqEnergy
		then
			table.insert(affordable, slotIndex)
		end
	end
	if #affordable == 0 then
		return
	end
	local handSlot = affordable[rng:NextInteger(1, #affordable)]
	local unitId = bot.Deck.Hand[handSlot]
	local stats = if unitId ~= nil then UnitData.getUnit(unitId) else nil
	if unitId == nil or stats == nil then
		return
	end
	bot.Energy = clampEnergy(bot, bot.Energy - stats.ReqEnergy)
	local level = TowerTierUtil.getEffectiveUnitLevel(bot.SourceData, unitId)
	local placed = placementManager().spawnOwnedSummon(bot.UserId, bot.Slot, unitId, level)
	if not placed then
		bot.Energy = clampEnergy(bot, bot.Energy + stats.ReqEnergy)
		return
	end
	DeckRules.commitSummon(bot.Deck, handSlot)
end

local function regenBots()
	for _, bot in bots do
		if not bot.SummonBlocked then
			bot.Energy = clampEnergy(bot, bot.Energy + 1)
		end
	end
end

function RaidBotService.getParticipants(): { { UserId: number, Slot: number } }
	local listed: { { UserId: number, Slot: number } } = {}
	for _, bot in bots do
		table.insert(listed, {
			UserId = bot.UserId,
			Slot = bot.Slot,
		})
	end
	return listed
end

function RaidBotService.getTowerSetup(userId: number): (HumanoidDescription?, number?)
	for _, bot in bots do
		if bot.UserId ~= userId then
			continue
		end
		local tier = TowerTierUtil.getTowerTier(bot.SourceData)
		local humanoid = bot.Model:FindFirstChildOfClass("Humanoid")
		if humanoid ~= nil then
			local appliedOk, applied = pcall(function()
				return humanoid:GetAppliedDescription()
			end)
			if appliedOk and typeof(applied) == "Instance" and applied:IsA("HumanoidDescription") then
				return applied:Clone(), tier
			end
		end
		return nil, tier
	end
	return nil, nil
end

function RaidBotService.getActiveAuras(): { { Position: Vector3, Radius: number, AuraType: Enums.AuraType, AuraPower: number, TeamType: Enums.TeamType } }
	local auras = {}
	for _, bot in bots do
		local powerStats = AuraPowerData.getAuraPower(bot.AuraPower)
		local root = bot.Model:FindFirstChild("HumanoidRootPart")
		if powerStats == nil or powerStats.Radius <= 0 or root == nil or not root:IsA("BasePart") or bot.Model.Parent == nil then
			continue
		end
		table.insert(auras, {
			Position = root.Position,
			Radius = powerStats.Radius,
			AuraType = bot.AuraType,
			AuraPower = bot.AuraPower,
			TeamType = Enums.TeamType.Blue,
		})
	end
	return auras
end

function RaidBotService.setSummonBlocked(userId: number, blocked: boolean)
	for _, bot in bots do
		if bot.UserId == userId then
			bot.SummonBlocked = blocked
			return
		end
	end
end

function RaidBotService.clear()
	stopSummonLoop()
	local manager = costManager()
	manager.setExtraRegen(nil)
	destroyBots()
end

-- 이미 접속한 유저가 선 슬롯은 봇이 쓰지 않습니다. 파티에서 아직 없는 슬롯은 채웁니다.
local function occupiedSlots(): { [number]: boolean }
	local occupied: { [number]: boolean } = {}
	for _, player in Players:GetPlayers() do
		local slotValue = player:GetAttribute("RaidSlot")
		if typeof(slotValue) == "number" then
			occupied[slotValue] = true
		end
	end
	return occupied
end

function RaidBotService.releaseSlot(slot: number): number?
	local released: number? = nil
	local kept: { Bot } = {}
	for _, bot in bots do
		if bot.Slot == slot then
			released = bot.UserId
			if bot.Model.Parent ~= nil then
				bot.Model:Destroy()
			end
		else
			table.insert(kept, bot)
		end
	end
	bots = kept
	return released
end

function RaidBotService.spawn(owner: Player, areaId: number)
	RaidBotService.clear()
	if not enabled() or owner.Parent == nil then
		return
	end
	local data = PlayerDataService.waitFor(owner)
	if data == nil then
		warn("[RaidBotService] 입장 유저 데이터를 찾지 못해 레이드 봇을 만들지 않습니다.")
		return
	end
	local count = botCount()
	local occupied = occupiedSlots()
	local maxEnergy = EnergyUpgradeData.getMaxEnergy(0)
	local deck = deckManager().cloneMatchDeck(owner)
	if deck == nil then
		deck = IngameDeckUtil.createMatchState(data, areaId)
		if RaidDeck.isRaidArea(areaId) and RaidDeck.isEmpty(data.RaidDeck) then
			deck = IngameDeckUtil.createMatchStateFromUnits(DeckRules.collectStudioRaidFallbackUnits(data))
		end
	end
	local hasUnit = false
	for _, unitId in deck.Hand do
		if unitId > 0 then
			hasUnit = true
			break
		end
	end
	if not hasUnit then
		warn("[RaidBotService] 소환할 유닛이 없어 레이드 봇이 소환하지 않습니다.")
	end
	local placed = 0
	for slot = 1, IngameConstants.Raid.SlotCount do
		if placed >= count or occupied[slot] == true then
			continue
		end
		local model = createModel(owner, slot)
		model:SetAttribute("AuraType", data.Account.AuraType)
		model:SetAttribute("AuraPower", data.Account.AuraPower)
		freezeModel(model)
		placeModel(model, slot)
		model.Parent = workspace
		freezeModel(model)
		table.insert(bots, {
			Slot = slot,
			UserId = BOT_USER_ID_BASE - slot,
			Model = model,
			Energy = 0,
			MaxEnergy = maxEnergy,
			SummonBlocked = false,
			Deck = {
				Hand = table.clone(deck.Hand),
				Queue = table.clone(deck.Queue),
				NextUnitId = deck.NextUnitId,
				Rotates = deck.Rotates,
			},
			SourceData = data,
			AuraType = data.Account.AuraType,
			AuraPower = data.Account.AuraPower,
		})
		placed += 1
	end
	if placed > 0 then
		print(`[RaidBotService] Studio 레이드 봇 {placed}명을 빈 슬롯에 입장 유저 스펙으로 배치했습니다.`)
	end
end

function RaidBotService.beginMatch(startingEnergy: number)
	if #bots == 0 then
		return
	end
	for _, bot in bots do
		bot.SummonBlocked = false
		bot.Energy = clampEnergy(bot, startingEnergy)
	end
	costManager().setExtraRegen(regenBots)
	stopSummonLoop()
	summonRunning = true
	summonThread = task.spawn(function()
		while summonRunning do
			task.wait(rng:NextNumber(SUMMON_WAIT_MIN_SECONDS, SUMMON_WAIT_MAX_SECONDS))
			if not summonRunning then
				return
			end
			for _, bot in bots do
				tryRandomSummon(bot)
			end
		end
	end)
end

function RaidBotService.stop()
	RaidBotService.clear()
end

return RaidBotService
