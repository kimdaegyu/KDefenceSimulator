--!strict
--[[
	TutorialCueService (Server)
	역할: 튜토리얼 후보를 고르고, 열람 확인과 행동 성공을 나누어 저장합니다.
	      행동 성공은 서버 처리 결과만 인정합니다. 별도 DataStore 는 만들지 않습니다.
	      BlockInput 은 저장만 하고 이동이나 전투를 막지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Services = ServerScriptService:WaitForChild("Services")

local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local TutorialData = require(Shared:WaitForChild("TutorialData"))
local TutorialRules = require(Shared:WaitForChild("TutorialRules"))
local AuraPowerUtil = require(Util:WaitForChild("AuraPowerUtil"))
local IngameDeckUtil = require(Util:WaitForChild("IngameDeckUtil"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local DialogueRules = require(Shared:WaitForChild("DialogueRules"))

type PlayerData = PlayerDataSchema.PlayerData
type Group = TutorialData.Group
type PlaceName = "Lobby" | "Game"

type UiReport = {
	LobbyReady: boolean,
	StageReady: boolean,
	RelevantUiReady: boolean,
	InputUnlocked: boolean,
	HasAffordableCard: boolean,
	EnergyButtonReady: boolean,
	SummonEntryReady: boolean,
	GachaBusy: boolean,
}

type Offer = {
	Token: number,
	GroupId: number,
	TutorialKey: string,
	ShownAt: number?,
	OfferedAt: number,
}

local REMOTE_FOLDER_NAME = "TutorialRemotes"
local REQUEST_REMOTE_NAME = "RequestTutorial"
local CONFIRM_REMOTE_NAME = "ConfirmTutorial"
local FIRST_AREA_KEY = "FirstArea"
local DEPLOY_KEY = "DeployUnit"
local CONFIRM_REASONS: { [string]: boolean } = {
	Shown = true,
	Dismissed = true,
	Timeout = true,
	Interrupted = true,
	Cancelled = true,
}

local TutorialCueService = {}

local placeName: PlaceName? = nil
local isInitialized = false
local nextToken = 0
local matchAreaId = 0
local matchStage = 0
local offers: { [Player]: Offer } = {}

local function ensureFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = REMOTE_FOLDER_NAME
	folder.Parent = ReplicatedStorage
	return folder
end

local function ensureRemoteEvent(name: string): RemoteEvent
	local folder = ensureFolder()
	local existing = folder:FindFirstChild(name)
	if existing ~= nil and existing:IsA("RemoteEvent") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end
	local remote = Instance.new("RemoteEvent")
	remote.Name = name
	remote.Parent = folder
	return remote
end

local function ensureRemoteFunction(name: string): RemoteFunction
	local folder = ensureFolder()
	local existing = folder:FindFirstChild(name)
	if existing ~= nil and existing:IsA("RemoteFunction") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end
	local remote = Instance.new("RemoteFunction")
	remote.Name = name
	remote.Parent = folder
	return remote
end

local function hasAnyNormalClear(data: PlayerData): boolean
	for _, areaId in AreaProgress.getNormalAreaIds() do
		if DialogueRules.areaHasClear(data, areaId) then
			return true
		end
	end
	return false
end

local function ensureRecord(data: PlayerData, tutorialKey: string): PlayerDataSchema.TutorialRecord
	local record = data.Tutorial.Records[tutorialKey]
	if record == nil then
		record = {
			Seen = false,
			ActionDone = false,
			Dismissed = false,
			EndReason = "",
		}
		data.Tutorial.Records[tutorialKey] = record
	end
	return record
end

local function migrate(data: PlayerData)
	if data.Tutorial.LegacyResolved == true then
		return
	end
	data.Tutorial.LegacyResolved = true
	if not hasAnyNormalClear(data) then
		return
	end

	local area = ensureRecord(data, FIRST_AREA_KEY)
	area.Seen = true
	area.ActionDone = true
	if area.EndReason == "" then
		area.EndReason = "ActionSucceeded"
	end

	local deploy = ensureRecord(data, DEPLOY_KEY)
	deploy.Seen = true
	if deploy.EndReason == "" then
		deploy.EndReason = "Dismissed"
	end
end

local function readReport(value: unknown): UiReport
	local source = if typeof(value) == "table" then value else {}
	local report = source :: { [string]: any }
	return {
		LobbyReady = report.LobbyReady == true,
		StageReady = report.StageReady == true,
		RelevantUiReady = report.RelevantUiReady == true,
		InputUnlocked = report.InputUnlocked == true,
		HasAffordableCard = report.HasAffordableCard == true,
		EnergyButtonReady = report.EnergyButtonReady == true,
		SummonEntryReady = report.SummonEntryReady == true,
		GachaBusy = report.GachaBusy == true,
	}
end

-- 로비 Place 에는 Managers 가 없습니다. 전투 매니저는 게임에서만 찾습니다.
local function gameManagers(): Folder?
	local managers = ServerScriptService:FindFirstChild("Managers")
	if managers ~= nil and managers:IsA("Folder") then
		return managers
	end
	return nil
end

local function hasAffordableCard(player: Player): boolean
	if placeName ~= "Game" then
		return false
	end
	local managers = gameManagers()
	if managers == nil then
		return false
	end
	local DeckManager = require(managers:WaitForChild("DeckManager"))
	local PlacementManager = require(managers:WaitForChild("PlacementManager"))
	for slotIndex = 1, IngameDeckUtil.HAND_SLOT_COUNT do
		local unitId = DeckManager.getHandUnitId(player, slotIndex)
		if unitId ~= nil
			and unitId > 0
			and DeckManager.validateHandUnit(player, slotIndex, unitId)
			and PlacementManager.canPlace(player, unitId)
		then
			return true
		end
	end
	return false
end

local function canUpgradeMaxEnergy(player: Player): boolean
	if placeName ~= "Game" then
		return false
	end
	local managers = gameManagers()
	if managers == nil then
		return false
	end
	local CostManager = require(managers:WaitForChild("CostManager"))
	return CostManager.canUpgradeMaxEnergy(player)
end

local function placementAllowed(): boolean
	if placeName ~= "Game" then
		return false
	end
	local InGameService = require(Services:WaitForChild("InGameService"))
	return InGameService.isPlacementAllowed()
end

local function buildContext(data: PlayerData, player: Player, report: UiReport, activeKey: string?): TutorialRules.SelectContext
	local place = placeName or "Lobby"
	local stageReady = place == "Game" and report.StageReady and placementAllowed()
	local energyReady = report.EnergyButtonReady and canUpgradeMaxEnergy(player)
	local cardReady = report.HasAffordableCard and report.InputUnlocked and hasAffordableCard(player)
	return {
		Place = place,
		Records = TutorialRules.recordsFromData(data),
		ActiveTutorialKey = activeKey,
		LobbyReady = report.LobbyReady,
		StageReady = stageReady,
		RelevantUiReady = report.RelevantUiReady,
		InputUnlocked = report.InputUnlocked,
		HasAffordableCard = cardReady,
		EnergyUpgradeReady = energyReady,
		SummonEntryReady = report.SummonEntryReady,
		GachaBusy = report.GachaBusy,
		MatchAreaId = matchAreaId,
		MatchStage = matchStage,
		TowerTier = TowerTierUtil.getTowerTier(data),
		DamageReductionAvailable = AuraPowerUtil.isAuraTypeAvailable(
			data.Account.AuraPower,
			Enums.AuraType.DamageReduction
		),
		NormalTicketCount = data.Items.NormalSummonTicket,
	}
end

local function payloadFor(offer: Offer): { [string]: any }
	local group = TutorialData.getGroup(offer.GroupId)
	return {
		Token = offer.Token,
		GroupId = offer.GroupId,
		TutorialKey = offer.TutorialKey,
		StartDelaySec = if group ~= nil then group.StartDelaySec else 0,
		MaxVisibleSec = if group ~= nil then group.MaxVisibleSec else 0,
		MinVisibleSec = if group ~= nil then group.MinVisibleSec else 0,
	}
end

local function writeEnd(data: PlayerData, group: Group, seen: boolean, dismissed: boolean, endReason: string)
	local record = ensureRecord(data, group.TutorialKey)
	if seen then
		record.Seen = true
	end
	if dismissed then
		record.Dismissed = true
	end
	if endReason ~= "" then
		record.EndReason = endReason
	end
end

local function finalize(player: Player, reason: string)
	local offer = offers[player]
	if offer == nil then
		return
	end
	offers[player] = nil

	local group = TutorialData.getGroup(offer.GroupId)
	if group == nil or reason == "Cancelled" or reason == "Shown" then
		return
	end

	local elapsed = if offer.ShownAt ~= nil then os.clock() - offer.ShownAt else 0
	local seen = false
	local dismissed = false
	local endReason = reason
	if reason == "Dismissed" then
		seen = true
		dismissed = true
		endReason = "Dismissed"
	elseif reason == "Timeout" or reason == "Interrupted" then
		seen = offer.ShownAt ~= nil and elapsed >= group.MinVisibleSec
		endReason = reason
	else
		return
	end

	if not seen and not dismissed then
		return
	end

	PlayerDataService.update(player, function(draft)
		migrate(draft)
		writeEnd(draft, group, seen, dismissed, endReason)
	end)
end

local function armShownWatchdog(player: Player, token: number, maxVisibleSec: number)
	task.delay(maxVisibleSec + 3, function()
		local offer = offers[player]
		if offer == nil or offer.Token ~= token or offer.ShownAt == nil then
			return
		end
		finalize(player, "Timeout")
	end)
end

local function selectFor(player: Player, report: UiReport): Group?
	local data = PlayerDataService.get(player)
	if data == nil or placeName == nil then
		return nil
	end
	local offer = offers[player]
	local activeKey = if offer ~= nil and offer.ShownAt ~= nil then offer.TutorialKey else nil
	return TutorialRules.select(TutorialData.getGroups(), buildContext(data, player, report, activeKey))
end

local function requestTutorial(player: Player, reportValue: unknown): { [string]: any }?
	if placeName == nil or not PlayerDataService.isLoaded(player) then
		return nil
	end

	local loaded = PlayerDataService.get(player)
	if loaded ~= nil and loaded.Tutorial.LegacyResolved ~= true then
		PlayerDataService.update(player, function(draft)
			migrate(draft)
		end)
	end

	local report = readReport(reportValue)
	local selected = selectFor(player, report)
	local current = offers[player]
	if current ~= nil and (selected == nil or selected.Id ~= current.GroupId) then
		finalize(player, if current.ShownAt ~= nil then "Interrupted" else "Cancelled")
		selected = selectFor(player, report)
		current = nil
	end

	if selected == nil then
		return nil
	end
	if current ~= nil and current.GroupId == selected.Id then
		return payloadFor(current)
	end

	nextToken += 1
	local offer: Offer = {
		Token = nextToken,
		GroupId = selected.Id,
		TutorialKey = selected.TutorialKey,
		ShownAt = nil,
		OfferedAt = os.clock(),
	}
	offers[player] = offer
	local token = offer.Token
	task.delay(120, function()
		local pending = offers[player]
		if pending ~= nil and pending.Token == token and pending.ShownAt == nil then
			offers[player] = nil
		end
	end)
	return payloadFor(offer)
end

local function confirmTutorial(player: Player, payload: unknown)
	if typeof(payload) ~= "table" then
		return
	end
	local body = payload :: { [string]: any }
	local token = body.Token
	local groupId = body.GroupId
	local reason = body.Reason
	if typeof(token) ~= "number" or typeof(groupId) ~= "number" or typeof(reason) ~= "string" then
		return
	end
	if CONFIRM_REASONS[reason] ~= true then
		return
	end

	local offer = offers[player]
	if offer == nil or offer.Token ~= token or offer.GroupId ~= groupId then
		return
	end

	if reason == "Shown" then
		if offer.ShownAt == nil then
			offer.ShownAt = os.clock()
			local group = TutorialData.getGroup(offer.GroupId)
			if group ~= nil then
				armShownWatchdog(player, offer.Token, group.MaxVisibleSec)
			end
		end
		return
	end

	finalize(player, reason)
end

local function applyAction(player: Player, actionEvent: string)
	if actionEvent == "" or not PlayerDataService.isLoaded(player) then
		return
	end

	local data = PlayerDataService.get(player)
	if data == nil then
		return
	end

	local already = true
	for _, group in TutorialData.getGroups() do
		if group.ActionEvent == actionEvent then
			local record = PlayerDataSchema.getTutorialRecord(data, group.TutorialKey)
			if not record.ActionDone then
				already = false
			end
		end
	end
	if already then
		return
	end

	local offer = offers[player]
	PlayerDataService.update(player, function(draft)
		migrate(draft)
		for _, group in TutorialData.getGroups() do
			if group.ActionEvent ~= actionEvent then
				continue
			end
			local record = ensureRecord(draft, group.TutorialKey)
			if record.ActionDone then
				continue
			end
			record.ActionDone = true
			record.EndReason = "ActionSucceeded"
			if offer ~= nil and offer.GroupId == group.Id and offer.ShownAt ~= nil then
				if os.clock() - offer.ShownAt >= group.MinVisibleSec then
					record.Seen = true
				end
			end
		end
	end)

	if offer ~= nil then
		local group = TutorialData.getGroup(offer.GroupId)
		if group ~= nil and group.ActionEvent == actionEvent then
			offers[player] = nil
		end
	end
end

local function noteArea(player: Player)
	if matchAreaId == 1 and AreaProgress.isNormalArea(1) then
		applyAction(player, "FirstAreaEntered")
	end
end

function TutorialCueService.noteAction(player: Player, actionEvent: string)
	if typeof(actionEvent) ~= "string" then
		return
	end
	if not PlayerDataService.isLoaded(player) then
		task.spawn(function()
			if PlayerDataService.waitFor(player, 20) ~= nil and player.Parent ~= nil then
				applyAction(player, actionEvent)
			end
		end)
		return
	end
	applyAction(player, actionEvent)
end

function TutorialCueService.noteMatchEntry(areaId: number, stage: number)
	matchAreaId = math.max(0, math.floor(areaId))
	matchStage = math.max(0, math.floor(stage))
	for _, player in Players:GetPlayers() do
		if PlayerDataService.isLoaded(player) then
			noteArea(player)
		end
	end
end

local function onPlayerReady(player: Player)
	if not PlayerDataService.isLoaded(player) then
		return
	end
	PlayerDataService.update(player, function(draft)
		migrate(draft)
	end)
	if placeName == "Game" then
		noteArea(player)
	end
end

function TutorialCueService.init(place: PlaceName)
	if isInitialized then
		return
	end
	isInitialized = true
	placeName = place

	ensureRemoteFunction(REQUEST_REMOTE_NAME).OnServerInvoke = requestTutorial
	ensureRemoteEvent(CONFIRM_REMOTE_NAME).OnServerEvent:Connect(confirmTutorial)

	PlayerDataService.onLoaded(onPlayerReady)
	task.spawn(function()
		for _, player in Players:GetPlayers() do
			if PlayerDataService.waitFor(player, 30) ~= nil then
				onPlayerReady(player)
			end
		end
	end)

	Players.PlayerRemoving:Connect(function(player)
		offers[player] = nil
	end)
end

return TutorialCueService
