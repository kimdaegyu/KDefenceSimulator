--!strict
--[[
	AuraService (Server)
	역할: 오오라 타입 교체 요청을 검증하고, 1초마다 범위 내 아군 유닛의
	      오오라 버프를 기본 스탯 기준으로 갱신합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local AuraPowerData = require(Data:WaitForChild("AuraPowerData"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AuraPowerUtil = require(Util:WaitForChild("AuraPowerUtil"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local AuraAttributeService = require(Services:WaitForChild("AuraAttributeService"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))

type AuraBuffUnit = {
	Id: number,
	Model: Model?,
	MoveType: Enums.MoveType,
	BaseDamage: number,
	BaseFireRate: number,
	Damage: number,
	FireRate: number,
	DamageReduction: number,
	Health: number,
	MaxHealth: number,
	TeamType: Enums.TeamType?,
	Position: Vector3,
	State: Enums.UnitState,
	MoveSpeed: number,
	BaseMoveSpeed: number,
}

type UnitManagerModule = {
	AliveUnits: { AuraBuffUnit },
	setDamage: (AuraBuffUnit, number) -> (),
	setFireRate: (AuraBuffUnit, number) -> (),
	setDamageReduction: (AuraBuffUnit, number) -> (),
	setMoveSpeed: (AuraBuffUnit, number) -> (),
	syncModelHealth: (AuraBuffUnit) -> (),
}

type ElementStatModule = {
	getStatMultipliers: (unitId: number) -> (number, number, number),
}

local unitManager: UnitManagerModule? = nil
local elementService: ElementStatModule? = nil

local function getElementService(): ElementStatModule?
	if elementService ~= nil then
		return elementService
	end

	-- Lobby 에는 Managers 가 없습니다. 여기서 require 하면 ElementService 가 그 폴더를 계속 기다립니다.
	if ServerScriptService:FindFirstChild("Managers") == nil then
		return nil
	end

	local moduleScript = Services:FindFirstChild("ElementService")
	if moduleScript == nil or not moduleScript:IsA("ModuleScript") then
		return nil
	end

	elementService = require(moduleScript) :: ElementStatModule
	return elementService
end

local function getUnitManager(): UnitManagerModule?
	if unitManager ~= nil then
		return unitManager
	end

	local managers = ServerScriptService:FindFirstChild("Managers")
	if managers == nil then
		return nil
	end

	local unitManagerModule = managers:FindFirstChild("UnitManager")
	if unitManagerModule == nil or not unitManagerModule:IsA("ModuleScript") then
		return nil
	end

	unitManager = require(unitManagerModule) :: UnitManagerModule
	return unitManager
end

export type PlayerData = PlayerDataSchema.PlayerData

local REMOTE_FOLDER_NAME = "AuraRemotes"
local SET_AURA_TYPE_REMOTE_NAME = "SetAuraType"
local POWER_UP_AURA_REMOTE_NAME = "PowerUpAura"
local REQUEST_COOLDOWN_SECONDS = 0.15
local BUFF_TICK_SECONDS = 1
-- 일시 정지나 긴 히치에서 한 틱에 여러 초치 회복이 몰리지 않게 제한합니다.
local MAX_REGEN_STEP_SECONDS = BUFF_TICK_SECONDS * 2
local MATCH_STATE_NAME = "MatchState"

type ActiveAura = {
	Position: Vector3,
	Radius: number,
	AuraType: Enums.AuraType,
	AuraPower: number,
	TeamType: Enums.TeamType,
}

type BestPowersByType = { [string]: number }

local AuraService = {}

local lastRequestAt: { [Player]: number } = {}
local regenFractionByUnitId: { [number]: number } = {}
local isInitialized = false
local isRequestHandlingInitialized = false

local function isRaidMatch(): boolean
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState == nil or not matchState:IsA("Folder") then
		return false
	end
	local areaId = matchState:GetAttribute("AreaId")
	if typeof(areaId) ~= "number" then
		return false
	end
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Raid
end

local function isMatchAuraActive(): boolean
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState == nil or not matchState:IsA("Folder") then
		return false
	end

	local phase = matchState:GetAttribute("MatchPhase")
	return phase == Enums.MatchPhase.Preparation or phase == Enums.MatchPhase.Playing
end

local function isTower(unit: AuraBuffUnit): boolean
	return unit.MoveType == Enums.MoveType.Base or unit.MoveType == Enums.MoveType.Fix
end

local function isWithinRadiusXZ(a: Vector3, b: Vector3, radius: number): boolean
	local dx = a.X - b.X
	local dz = a.Z - b.Z
	return dx * dx + dz * dz <= radius * radius
end

local function ensureRemoteFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = REMOTE_FOLDER_NAME
	folder.Parent = ReplicatedStorage

	return folder
end

local function ensureSetAuraTypeRemote(): RemoteEvent
	local folder = ensureRemoteFolder()

	local existing = folder:FindFirstChild(SET_AURA_TYPE_REMOTE_NAME)
	if existing ~= nil then
		assert(existing:IsA("RemoteEvent"), `{SET_AURA_TYPE_REMOTE_NAME} must be a RemoteEvent`)
		return existing
	end

	local remote = Instance.new("RemoteEvent")
	remote.Name = SET_AURA_TYPE_REMOTE_NAME
	remote.Parent = folder

	return remote
end

local function ensurePowerUpAuraRemote(): RemoteEvent
	local folder = ensureRemoteFolder()

	local existing = folder:FindFirstChild(POWER_UP_AURA_REMOTE_NAME)
	if existing ~= nil then
		assert(existing:IsA("RemoteEvent"), `{POWER_UP_AURA_REMOTE_NAME} must be a RemoteEvent`)
		return existing
	end

	local remote = Instance.new("RemoteEvent")
	remote.Name = POWER_UP_AURA_REMOTE_NAME
	remote.Parent = folder

	return remote
end

local function collectActiveAuras(): { ActiveAura }
	local activeAuras: { ActiveAura } = {}

	if not isMatchAuraActive() then
		return activeAuras
	end

	for _, player in Players:GetPlayers() do
		local data = PlayerDataService.get(player)
		if data == nil then
			continue
		end

		local auraPower = data.Account.AuraPower
		local powerStats = AuraPowerData.getAuraPower(auraPower)
		local teamTypeValue = player:GetAttribute("TeamType")
		local teamType: Enums.TeamType? = if typeof(teamTypeValue) == "string"
			then Enums.parseTeamType(teamTypeValue)
			else nil
		local character = player.Character
		local root = if character ~= nil then character:FindFirstChild("HumanoidRootPart") else nil

		if powerStats == nil or teamType == nil or powerStats.Radius <= 0 or root == nil or not root:IsA("BasePart") then
			continue
		end

		table.insert(activeAuras, {
			Position = root.Position,
			Radius = powerStats.Radius,
			AuraType = data.Account.AuraType,
			AuraPower = auraPower,
			TeamType = teamType,
		})
	end

	local services = ServerScriptService:FindFirstChild("Services")
	local botModule = if services ~= nil then services:FindFirstChild("RaidBotService") else nil
	if botModule ~= nil and botModule:IsA("ModuleScript") then
		local raidBots = require(botModule) :: {
			getActiveAuras: () -> { ActiveAura },
		}
		for _, aura in raidBots.getActiveAuras() do
			table.insert(activeAuras, aura)
		end
	end

	return activeAuras
end

local function setRuntimeStats(
	unitManagerModule: UnitManagerModule,
	unit: AuraBuffUnit,
	damage: number,
	fireRate: number,
	damageReduction: number,
	moveSpeed: number
)
	if unit.Damage ~= damage then
		unitManagerModule.setDamage(unit, damage)
	end
	if unit.FireRate ~= fireRate then
		unitManagerModule.setFireRate(unit, fireRate)
	end
	if unit.DamageReduction ~= damageReduction then
		unitManagerModule.setDamageReduction(unit, damageReduction)
	end
	if unit.MoveSpeed ~= moveSpeed then
		unitManagerModule.setMoveSpeed(unit, moveSpeed)
	end
end

local function applyBestAuras(
	unitManagerModule: UnitManagerModule,
	unit: AuraBuffUnit,
	bestPowers: BestPowersByType?,
	applyRegen: boolean,
	elapsedSeconds: number
)
	local damage = unit.BaseDamage
	local fireRate = unit.BaseFireRate
	local damageReduction = 0

	if bestPowers ~= nil then
		local inRaid = isRaidMatch()
		local function effectValue(auraPower: number, auraType: Enums.AuraType): number
			return AuraPowerUtil.getAppliedValue(auraPower, auraType, inRaid)
		end

		local attackPower = bestPowers[Enums.AuraType.AttackBonus]
		if attackPower ~= nil then
			local percent = effectValue(attackPower, Enums.AuraType.AttackBonus)
			damage = AuraPowerUtil.applyAttackBonus(unit.BaseDamage, percent)
		end

		local attackSpeedPower = bestPowers[Enums.AuraType.AttackSpeedBonus]
		if attackSpeedPower ~= nil then
			local percent = effectValue(attackSpeedPower, Enums.AuraType.AttackSpeedBonus)
			fireRate = AuraPowerUtil.applyAttackSpeedBonus(unit.BaseFireRate, percent)
		end

		local reductionPower = bestPowers[Enums.AuraType.DamageReduction]
		if reductionPower ~= nil then
			damageReduction = effectValue(reductionPower, Enums.AuraType.DamageReduction)
		end

		local regenPower = bestPowers[Enums.AuraType.HealthRegen]
		if applyRegen and regenPower ~= nil and unit.Health > 0 and unit.Health < unit.MaxHealth then
			local healPerSecond = effectValue(regenPower, Enums.AuraType.HealthRegen)
			local exactHeal = AuraPowerUtil.calculateHeal(healPerSecond, elapsedSeconds)
			local savedFraction = regenFractionByUnitId[unit.Id] or 0
			local wholeHeal, fraction = AuraPowerUtil.applyHealFraction(savedFraction, exactHeal)
			if fraction > 1e-6 then
				regenFractionByUnitId[unit.Id] = fraction
			else
				regenFractionByUnitId[unit.Id] = nil
			end
			if wholeHeal > 0 then
				-- local healthBefore = unit.Health
				unit.Health = math.min(unit.MaxHealth, unit.Health + wholeHeal)
				unitManagerModule.syncModelHealth(unit)
				-- local modelName = if unit.Model ~= nil then unit.Model.Name else "?"
				-- print(
				-- 	`[AuraService] 오오라 회복 unit={unit.Id}({modelName}) power={regenPower} 시트={healPerSecond}HP/초 경과={string.format("%.3f", elapsedSeconds)}초 계산={string.format("%.2f", exactHeal)} 적용={wholeHeal} HP {healthBefore}->{unit.Health}/{unit.MaxHealth}`
				-- )
			end
		elseif applyRegen then
			regenFractionByUnitId[unit.Id] = nil
		end
	elseif applyRegen then
		regenFractionByUnitId[unit.Id] = nil
	end

	local damageMultiplier = 1
	local attackPeriodMultiplier = 1
	local moveSpeedMultiplier = 1
	local elementModule = getElementService()
	if elementModule ~= nil then
		damageMultiplier, attackPeriodMultiplier, moveSpeedMultiplier = elementModule.getStatMultipliers(unit.Id)
	end
	damage *= damageMultiplier
	fireRate *= attackPeriodMultiplier
	local moveSpeed = unit.BaseMoveSpeed * moveSpeedMultiplier

	setRuntimeStats(unitManagerModule, unit, damage, fireRate, damageReduction, moveSpeed)
	-- Replicate only changes to actual server-applied buffs.
	local model = unit.Model
	if model ~= nil then
		local activeTypes: { string } = {}
		if bestPowers ~= nil then
			for auraType in bestPowers do table.insert(activeTypes, auraType) end
		end
		table.sort(activeTypes)
		local encoded = table.concat(activeTypes, "|")
		if model:GetAttribute("AuraTypes") ~= encoded then model:SetAttribute("AuraTypes", encoded) end
	end
end

local function refreshOne(
	unitManagerModule: UnitManagerModule,
	unit: AuraBuffUnit,
	activeAuras: { ActiveAura },
	applyRegen: boolean,
	elapsedSeconds: number
)
	local bestPowers: BestPowersByType? = nil

	if
		not isTower(unit)
		and unit.TeamType ~= nil
		and unit.Health > 0
		and unit.State ~= Enums.UnitState.Dead
	then
		for _, aura in activeAuras do
			if aura.TeamType == unit.TeamType and isWithinRadiusXZ(aura.Position, unit.Position, aura.Radius) then
				local unitBestPowers: BestPowersByType
				if bestPowers == nil then
					unitBestPowers = {}
					bestPowers = unitBestPowers
				else
					unitBestPowers = bestPowers
				end

				local currentPower = unitBestPowers[aura.AuraType]
				if currentPower == nil or aura.AuraPower > currentPower then
					unitBestPowers[aura.AuraType] = aura.AuraPower
				end
			end
		end
	end

	applyBestAuras(unitManagerModule, unit, bestPowers, applyRegen, elapsedSeconds)
end

function AuraService.refreshUnit(unit: AuraBuffUnit)
	local unitManagerModule = getUnitManager()
	if unitManagerModule == nil then
		return
	end
	-- 속성 스탯만 즉시 맞춥니다. 체력 재생은 기존 1초 주기를 유지합니다.
	refreshOne(unitManagerModule, unit, collectActiveAuras(), false, 0)
end

function AuraService.refreshBuffs(elapsedSeconds: number?)
	local unitManagerModule = getUnitManager()
	if unitManagerModule == nil then
		return
	end

	local elapsed = if typeof(elapsedSeconds) == "number" then elapsedSeconds else BUFF_TICK_SECONDS
	elapsed = math.clamp(elapsed, 0, MAX_REGEN_STEP_SECONDS)

	local activeAuras = collectActiveAuras()
	local aliveIds: { [number]: boolean } = {}
	for _, unit in unitManagerModule.AliveUnits do
		aliveIds[unit.Id] = true
		refreshOne(unitManagerModule, unit, activeAuras, true, elapsed)
	end

	for unitId in regenFractionByUnitId do
		if not aliveIds[unitId] then
			regenFractionByUnitId[unitId] = nil
		end
	end
end

local function runBuffLoop()
	local lastRegenAt = os.clock()
	while isInitialized do
		local now = os.clock()
		local elapsed = now - lastRegenAt
		lastRegenAt = now
		AuraService.refreshBuffs(elapsed)
		task.wait(BUFF_TICK_SECONDS)
	end
end

local function trySetAuraType(player: Player, auraTypeValue: unknown): boolean
	if typeof(auraTypeValue) ~= "string" then
		return false
	end

	local auraType: Enums.AuraType? = Enums.parseAuraType(auraTypeValue)
	if auraType == nil then
		return false
	end

	local data = PlayerDataService.get(player)
	if data == nil then
		return false
	end

	local auraPower = data.Account.AuraPower
	if not AuraPowerUtil.isAuraTypeAvailable(auraPower, auraType) then
		return false
	end

	if data.Account.AuraType == auraType then
		AuraAttributeService.sync(player, data)
		return true
	end

	local updated = PlayerDataService.update(player, function(draft)
		draft.Account.AuraType = auraType
	end)

	if updated == nil then
		return false
	end

	AuraAttributeService.sync(player, updated)
	return true
end

local function tryPowerUpAura(player: Player): boolean
	OperationConfigService.awaitSettled()
	local blocked = OperationConfigService.spendBlock(player, "Aura")
	if blocked ~= nil then
		OperationConfigService.notify(player, blocked)
		return false
	end

	local data = PlayerDataService.get(player)
	if data == nil then
		return false
	end

	local auraPower = data.Account.AuraPower
	local powerStats = AuraPowerData.getAuraPower(auraPower)
	if powerStats == nil then
		return false
	end

	if not AuraPowerUtil.canPowerUp(auraPower, data.Items.AuraShard) then
		return false
	end

	local reqShard = powerStats.ReqShard

	local poweredUp = false
	local updated = PlayerDataService.update(player, function(draft)
		if OperationConfigService.spendBlock(player, "Aura") ~= nil then
			return
		end
		if reqShard > 0 and not RewardGrantUtil.MinusItem(draft, Constants.ItemId.AuraShard, reqShard) then
			return
		end

		draft.Account.AuraPower += 1
		poweredUp = true
	end)

	if updated == nil or not poweredUp then
		return false
	end

	AuraAttributeService.sync(player, updated)
	local recorded, recordError = pcall(function()
		require(Services:WaitForChild("AnalyticsEventService")).noteAuraPowerUp(player, updated)
	end)
	if not recorded then
		warn(`[Analytics] AuraPowerUpData 기록을 건너뜁니다: {recordError}`)
	end
	return true
end

local function initAuraRequestHandling()
	if isRequestHandlingInitialized then
		return
	end

	isRequestHandlingInitialized = true

	local setAuraTypeRemote = ensureSetAuraTypeRemote()
	setAuraTypeRemote.OnServerEvent:Connect(function(player: Player, auraTypeValue: unknown)
		local now = os.clock()
		local previous = lastRequestAt[player]
		if previous ~= nil and now - previous < REQUEST_COOLDOWN_SECONDS then
			return
		end
		lastRequestAt[player] = now

		trySetAuraType(player, auraTypeValue)
	end)

	local powerUpAuraRemote = ensurePowerUpAuraRemote()
	powerUpAuraRemote.OnServerEvent:Connect(function(player: Player)
		local now = os.clock()
		local previous = lastRequestAt[player]
		if previous ~= nil and now - previous < REQUEST_COOLDOWN_SECONDS then
			return
		end
		lastRequestAt[player] = now

		tryPowerUpAura(player)
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		lastRequestAt[player] = nil
	end)
end

function AuraService.initRequestHandling()
	initAuraRequestHandling()
end

function AuraService.init()
	if isInitialized then
		return
	end

	isInitialized = true

	AuraAttributeService.init()
	initAuraRequestHandling()

	task.spawn(runBuffLoop)
end

return AuraService
