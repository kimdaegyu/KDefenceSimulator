--!strict
--[[
	DeckService (Server)
	역할: Lobby 유닛·덱 화면(UnitDeckGui)의 유닛 구매·레벨업·덱 편집 요청을 검증하고 PlayerData 를 갱신합니다.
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
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))
local UnitData = require(Data:WaitForChild("UnitData"))
local UnitLevelData = require(Data:WaitForChild("UnitLevelData"))
local GradeData = require(Data:WaitForChild("GradeData"))
local DeckDataUtil = require(Util:WaitForChild("DeckDataUtil"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local ElementDungeonDecks = require(Shared:WaitForChild("ElementDungeonDecks"))
local RaidDeck = require(Shared:WaitForChild("RaidDeck"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))

export type PlayerData = PlayerDataSchema.PlayerData

local REMOTE_FOLDER_NAME = "DeckRemotes"
local PURCHASE_OR_LEVEL_UP_REMOTE_NAME = "PurchaseOrLevelUpUnit"
local ASSIGN_DECK_UNIT_REMOTE_NAME = "AssignDeckUnit"
local REMOVE_DECK_UNIT_REMOTE_NAME = "RemoveDeckUnit"
local ACK_AUTO_EQUIP_REMOTE_NAME = "AckAutoEquip"
local ACK_CARD_CYCLE_REMOTE_NAME = "AckCardCycleGuide"
local LOAD_RAID_PRESET_REMOTE_NAME = "LoadRaidPreset"
local SET_LEVEL_SUPPORT_REMOTE_NAME = "SetLevelSupport"
local REQUEST_COOLDOWN_SECONDS = 0.15

local DEFAULT_UNIT_RECORD = {
	TotalFragments = 0,
	RemainingFragments = 0,
}

local DeckService = {}

local lastRequestAt: { [Player]: number } = {}
local isRequestHandlingInitialized = false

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

local function ensureRemoteFunction(name: string): RemoteFunction
	local folder = ensureRemoteFolder()
	local existing = folder:FindFirstChild(name)
	if existing ~= nil then
		assert(existing:IsA("RemoteFunction"), `{name} must be a RemoteFunction`)
		return existing
	end
	local remote = Instance.new("RemoteFunction")
	remote.Name = name
	remote.Parent = folder
	return remote
end

local function ensureRemoteEvent(name: string): RemoteEvent
	local folder = ensureRemoteFolder()

	local existing = folder:FindFirstChild(name)
	if existing ~= nil then
		assert(existing:IsA("RemoteEvent"), `{name} must be a RemoteEvent`)
		return existing
	end

	local remote = Instance.new("RemoteEvent")
	remote.Name = name
	remote.Parent = folder

	return remote
end

local function parseUnitId(value: unknown): number?
	if typeof(value) ~= "number" then
		return nil
	end

	local unitId = math.floor(value)
	if unitId <= 0 or UnitData.getUnit(unitId) == nil then
		return nil
	end

	return unitId
end

local function parseSlotIndex(value: unknown): number?
	if typeof(value) ~= "number" then
		return nil
	end

	local slotIndex = math.floor(value)
	if slotIndex < 1 or slotIndex > DeckDataUtil.SLOT_COUNT then
		return nil
	end

	return slotIndex
end

local function shouldAcceptRequest(player: Player): boolean
	local now = os.clock()
	local previous = lastRequestAt[player]
	if previous ~= nil and now - previous < REQUEST_COOLDOWN_SECONDS then
		return false
	end

	lastRequestAt[player] = now
	return true
end

local function getUnitMaxLevel(unitStats: UnitData.UnitStats): number
	local gradeStats = GradeData.getGrade(unitStats.Grade)
	if gradeStats == nil then
		return 1
	end

	return gradeStats.MaxLevel
end

local function tryPurchaseOrLevelUp(player: Player, unitIdValue: unknown): boolean
	local unitId = parseUnitId(unitIdValue)
	if unitId == nil then
		return false
	end

	local data = PlayerDataService.get(player)
	if data == nil then
		return false
	end

	local unitStats = UnitData.getUnit(unitId)
	if unitStats == nil then
		return false
	end

	local unitKey = PlayerDataSchema.unitKey(unitId)
	local unitRecord = data.Units[unitKey]

	if unitRecord == nil then
		if unitStats.UnitAcquisitionType ~= Enums.UnitAcquisitionType.GoldPurchase then
			return false
		end

		OperationConfigService.awaitSettled()
		local purchaseBlocked = OperationConfigService.spendBlock(player, "GoldPurchase")
		if purchaseBlocked ~= nil then
			OperationConfigService.notify(player, purchaseBlocked)
			return false
		end

		local price = math.max(math.floor(unitStats.Price), 0)
		if data.Items.Gold < price then
			return false
		end

		local purchased = false
		local updated = PlayerDataService.update(player, function(draft)
			if OperationConfigService.spendBlock(player, "GoldPurchase") ~= nil then
				return
			end
			if draft.Units[unitKey] ~= nil then
				return
			end

			if price > 0 and not RewardGrantUtil.MinusItem(draft, Constants.ItemId.Gold, price) then
				return
			end
			draft.Units[unitKey] = {
				Level = UnitData.getStartLevel(unitId),
				TotalFragments = DEFAULT_UNIT_RECORD.TotalFragments,
				RemainingFragments = DEFAULT_UNIT_RECORD.RemainingFragments,
			}
			DeckRules.tryAutoEquip(draft, unitId)
			purchased = true
		end)

		return updated ~= nil and purchased
	end

	OperationConfigService.awaitSettled()
	local levelBlocked = OperationConfigService.spendBlock(player, "LevelUp")
	if levelBlocked ~= nil then
		OperationConfigService.notify(player, levelBlocked)
		return false
	end

	local maxLevel = getUnitMaxLevel(unitStats)
	if unitRecord.Level >= maxLevel then
		return false
	end

	local nextLevel = unitRecord.Level + 1
	local nextLevelRow = UnitLevelData.getLevel(nextLevel)
	if nextLevelRow == nil then
		return false
	end

	local reqGold = math.max(math.floor(nextLevelRow.ReqGold), 0)
	local reqFragments = UnitLevelData.getRequiredFragments(nextLevel, unitStats.Grade)
	if reqFragments == nil then
		return false
	end
	reqFragments = math.max(math.floor(reqFragments), 0)
	if data.Items.Gold < reqGold or unitRecord.RemainingFragments < reqFragments then
		return false
	end

	local leveledUp = false
	local updated = PlayerDataService.update(player, function(draft)
		if OperationConfigService.spendBlock(player, "LevelUp") ~= nil then
			return
		end
		local record = draft.Units[unitKey]
		if record == nil or record.Level >= maxLevel then
			return
		end

		local pendingLevel = record.Level + 1
		local levelRow = UnitLevelData.getLevel(pendingLevel)
		local fragments = UnitLevelData.getRequiredFragments(pendingLevel, unitStats.Grade)
		if levelRow == nil or fragments == nil then
			return
		end
		fragments = math.max(math.floor(fragments), 0)
		if record.RemainingFragments < fragments then
			return
		end

		local cost = math.max(math.floor(levelRow.ReqGold), 0)
		if cost > 0 and not RewardGrantUtil.MinusItem(draft, Constants.ItemId.Gold, cost) then
			return
		end

		record.RemainingFragments -= fragments
		record.Level = pendingLevel
		leveledUp = true
	end)

	if updated ~= nil and leveledUp then
		local recorded, recordError = pcall(function()
			require(Services:WaitForChild("AnalyticsEventService")).noteUnitLevelUp(player, updated, unitId)
		end)
		if not recorded then
			warn(`[Analytics] LevelUpData 기록을 건너뜁니다: {recordError}`)
		end
	end
	return updated ~= nil and leveledUp
end

-- 클라이언트가 보낸 레벨은 쓰지 않습니다. 보유 여부와 로비 여부만 확인합니다.
local function trySetLevelSupport(player: Player, unitIdValue: unknown): { Ok: boolean, Reason: string? }
	if game.PlaceId == Constants.PlaceId.Game then
		return { Ok = false, Reason = "InMatch" }
	end
	local requested = 0
	if unitIdValue ~= nil and unitIdValue ~= 0 then
		local unitId = parseUnitId(unitIdValue)
		if unitId == nil then
			return { Ok = false, Reason = "Invalid" }
		end
		requested = unitId
	end
	local applied = false
	local updated = PlayerDataService.update(player, function(draft)
		if requested == 0 then
			draft.Account.LevelSupportUnitId = 0
			applied = true
			return
		end
		if draft.Units[PlayerDataSchema.unitKey(requested)] == nil or UnitData.getUnit(requested) == nil then
			return
		end
		draft.Account.LevelSupportUnitId = requested
		applied = true
	end)
	if updated == nil then
		return { Ok = false, Reason = "Save" }
	end
	if not applied or (requested > 0 and updated.Account.LevelSupportUnitId ~= requested) then
		return { Ok = false, Reason = "Unowned" }
	end
	return { Ok = true }
end

local deckChangedListeners: { (Player, number?) -> () } = {}

local function notifyDeckChanged(player: Player, areaId: number?)
	for _, listener in deckChangedListeners do
		task.spawn(listener, player, areaId)
	end
end

-- 덱 편집 대상: nil 은 일반 덱, 속성 던전 AreaId 는 그 지역 덱, 레이드 AreaId 는 공용 레이드 덱입니다.
local function readAreaTarget(value: unknown): (boolean, number?)
	if value == nil then
		return true, nil
	end
	if typeof(value) ~= "number" then
		return false, nil
	end
	local areaId = math.floor(value)
	if not ElementDungeonDecks.isElementArea(areaId) and not RaidDeck.isRaidArea(areaId) then
		return false, nil
	end
	return true, areaId
end

local function targetDeck(draft: PlayerData, areaId: number?): PlayerDataSchema.DeckData?
	if areaId == nil then
		return draft.Deck
	end
	if RaidDeck.isRaidArea(areaId) then
		return RaidDeck.ensure(draft)
	end
	if not ElementDungeonDecks.isElementArea(areaId) then
		return nil
	end
	return ElementDungeonDecks.ensure(draft, areaId)
end

local function previewDeck(data: PlayerData, areaId: number?): PlayerDataSchema.DeckData
	if areaId == nil then
		return data.Deck
	end
	if RaidDeck.isRaidArea(areaId) then
		return RaidDeck.get(data)
	end
	return ElementDungeonDecks.get(data, areaId)
end

-- 레이드 덱은 장착 가능한 유닛을 받습니다. AttackType.Tower 도 포함합니다.
local function canEquipInto(unitId: number, areaId: number?): boolean
	if areaId ~= nil and RaidDeck.isRaidArea(areaId) then
		return DeckRules.isRaidEquippable(unitId)
	end
	return DeckRules.isEquippable(unitId)
end

local function tryAssignDeckUnit(player: Player, unitIdValue: unknown, slotIndexValue: unknown, areaIdValue: unknown): boolean
	local unitId = parseUnitId(unitIdValue)
	local slotIndex = parseSlotIndex(slotIndexValue)
	local areaOk, areaId = readAreaTarget(areaIdValue)
	if unitId == nil or slotIndex == nil or not areaOk then
		return false
	end

	local data = PlayerDataService.get(player)
	if data == nil then
		return false
	end

	local unitKey = PlayerDataSchema.unitKey(unitId)
	if data.Units[unitKey] == nil then
		return false
	end

	local assigned = false
	local updated = PlayerDataService.update(player, function(draft)
		local deck = targetDeck(draft, areaId)
		if deck == nil or draft.Units[unitKey] == nil or not canEquipInto(unitId :: number, areaId) then
			return
		end

		local occupied = DeckDataUtil.findSlotByUnitId(deck, unitId :: number)
		if occupied ~= nil and occupied ~= slotIndex then
			return
		end

		DeckDataUtil.setSlotUnitId(deck, slotIndex :: number, unitId :: number)
		assigned = true
	end)

	if updated ~= nil and assigned then
		notifyDeckChanged(player, areaId)
	end
	return updated ~= nil and assigned
end

-- 레이드 덱 또는 속성 던전 덱에 일반 덱을 불러옵니다. 다른 덱은 바꾸지 않습니다.
local function tryLoadRaidPreset(player: Player, areaIdValue: unknown): boolean
	local areaOk, areaId = readAreaTarget(areaIdValue)
	if not areaOk then
		return false
	end
	local elementArea = areaId ~= nil and ElementDungeonDecks.isElementArea(areaId)
	local loaded = false
	local updated = PlayerDataService.update(player, function(draft)
		if elementArea and areaId ~= nil then
			ElementDungeonDecks.copyFrom(draft, areaId, draft.Deck)
		else
			RaidDeck.copyFrom(draft, draft.Deck)
		end
		loaded = true
	end)
	if updated ~= nil and loaded then
		notifyDeckChanged(player, if elementArea then areaId else RaidDeck.firstRaidAreaId())
	end
	return updated ~= nil and loaded
end

function DeckService.onDeckChanged(listener: (Player, number?) -> ())
	table.insert(deckChangedListeners, listener)
end

local function tryRemoveDeckUnit(player: Player, unitIdValue: unknown, areaIdValue: unknown): boolean
	local unitId = parseUnitId(unitIdValue)
	local areaOk, areaId = readAreaTarget(areaIdValue)
	if unitId == nil or not areaOk then
		return false
	end

	local data = PlayerDataService.get(player)
	if data == nil then
		return false
	end

	local preview = previewDeck(data, areaId)
	local slotIndex = DeckDataUtil.findSlotByUnitId(preview, unitId)
	if slotIndex == nil then
		return false
	end

	local updated = PlayerDataService.update(player, function(draft)
		local deck = targetDeck(draft, areaId)
		if deck == nil then
			return
		end
		local resolvedSlotIndex = DeckDataUtil.findSlotByUnitId(deck, unitId :: number)
		if resolvedSlotIndex == nil then
			return
		end

		DeckDataUtil.setSlotUnitId(deck, resolvedSlotIndex, 0)
	end)

	if updated ~= nil then
		notifyDeckChanged(player, areaId)
	end
	return updated ~= nil
end

local function initRequestHandling()
	if isRequestHandlingInitialized then
		return
	end

	isRequestHandlingInitialized = true

	ensureRemoteEvent(PURCHASE_OR_LEVEL_UP_REMOTE_NAME).OnServerEvent:Connect(function(player: Player, unitIdValue: unknown)
		if not shouldAcceptRequest(player) then
			return
		end

		tryPurchaseOrLevelUp(player, unitIdValue)
	end)

	ensureRemoteEvent(ASSIGN_DECK_UNIT_REMOTE_NAME).OnServerEvent:Connect(function(
		player: Player,
		unitIdValue: unknown,
		slotIndexValue: unknown,
		areaIdValue: unknown
	)
		if not shouldAcceptRequest(player) then
			return
		end

		tryAssignDeckUnit(player, unitIdValue, slotIndexValue, areaIdValue)
	end)

	ensureRemoteEvent(REMOVE_DECK_UNIT_REMOTE_NAME).OnServerEvent:Connect(function(
		player: Player,
		unitIdValue: unknown,
		areaIdValue: unknown
	)
		if not shouldAcceptRequest(player) then
			return
		end

		tryRemoveDeckUnit(player, unitIdValue, areaIdValue)
	end)

	ensureRemoteEvent(ACK_AUTO_EQUIP_REMOTE_NAME).OnServerEvent:Connect(function(player: Player, unitIdValue: unknown)
		local unitId = parseUnitId(unitIdValue)
		if unitId == nil then
			return
		end
		PlayerDataService.update(player, function(draft)
			DeckRules.acknowledgeAutoEquip(draft, unitId)
		end)
	end)

	ensureRemoteEvent(LOAD_RAID_PRESET_REMOTE_NAME).OnServerEvent:Connect(function(player: Player, areaIdValue: unknown)
		if not shouldAcceptRequest(player) then
			return
		end
		tryLoadRaidPreset(player, areaIdValue)
	end)

	ensureRemoteFunction(SET_LEVEL_SUPPORT_REMOTE_NAME).OnServerInvoke = function(player: Player, unitIdValue: unknown)
		if not shouldAcceptRequest(player) then
			return { Ok = false, Reason = "Busy" }
		end
		return trySetLevelSupport(player, unitIdValue)
	end

	ensureRemoteEvent(ACK_CARD_CYCLE_REMOTE_NAME).OnServerEvent:Connect(function(player: Player)
		PlayerDataService.update(player, function(draft)
			draft.Account.SeenCardCycleGuide = true
		end)
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		lastRequestAt[player] = nil
	end)
end

function DeckService.init()
	initRequestHandling()
end

return DeckService
