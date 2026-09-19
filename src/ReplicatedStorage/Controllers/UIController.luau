--!strict
--[[
	UIController
	역할: HUD, 유닛 선택 UI 등 클라이언트 화면 연출을 담당합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local CameraController = require(Controllers:WaitForChild("CameraController"))
local StageEndUIController = require(Controllers:WaitForChild("StageEndUIController"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local Enums = require(Shared:WaitForChild("Enums"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))
local AreaDisplayTextUtil = require(Shared:WaitForChild("Util"):WaitForChild("AreaDisplayTextUtil"))
local IngameDeckUtil = require(Shared:WaitForChild("Util"):WaitForChild("IngameDeckUtil"))
local UnitTemplateUtil = require(Shared:WaitForChild("Util"):WaitForChild("UnitTemplateUtil"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local Data = Shared:WaitForChild("Data")
local UnitData = require(Data:WaitForChild("UnitData"))
local HudBuilder = require(Controllers:WaitForChild("HudBuilder"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

export type BattleHud = HudBuilder.BattleHud

local MATCH_STATE_NAME = "MatchState"
local DECK_SLOT_COUNT = HudBuilder.CardSlotCount

local UIController = {}

-- Fighter (UnitDataSheet.Id = 101)
UIController.SelectedUnitId = 101

local hud: BattleHud? = nil
local deckUnitIds: { number? } = {}
local nextDeckUnitId: number? = nil
local lastDisplayedSecond: number? = nil
local hasShownMatchHud = false
local isMatchResultPlaying = false
local isMatchInputLocked = false
local lastCameraResetEnabled: boolean? = nil
local kickoffGeneration = 0
local cardPressedListeners: { (index: number, input: InputObject) -> () } = {}
local matchInputLockedListeners: { () -> () } = {}

export type HudDeckBridge = {
	setVisible: (visible: boolean) -> (),
	refresh: () -> (),
	refreshSelection: (selectedIndex: number?) -> (),
}

local refreshCards: (player: Player) -> ()
local refreshMatchChrome: (player: Player) -> ()

local hudDeckBridge: HudDeckBridge? = nil

local function setHudDeckVisible(visible: boolean)
	local bridge = hudDeckBridge
	if bridge ~= nil then
		bridge.setVisible(visible)
	end
end

local function refreshHudDeckSlots()
	local bridge = hudDeckBridge
	if bridge ~= nil then
		bridge.refresh()
	end
end

local function refreshHudDeckSelection(selectedIndex: number?)
	local bridge = hudDeckBridge
	if bridge ~= nil then
		bridge.refreshSelection(selectedIndex)
	end
end

local function readDeckUnitIdAttribute(player: Player, attributeName: string): number?
	local value = player:GetAttribute(attributeName)
	if typeof(value) ~= "number" or value <= 0 then
		return nil
	end

	return math.floor(value)
end

local function syncDeckFromAttributes(player: Player)
	for index = 1, DECK_SLOT_COUNT do
		deckUnitIds[index] = readDeckUnitIdAttribute(player, IngameDeckUtil.getHandAttributeName(index))
	end

	nextDeckUnitId = readDeckUnitIdAttribute(player, IngameDeckUtil.ATTRIBUTE_NEXT)
end

local function bindDeckAttributes(player: Player)
	syncDeckFromAttributes(player)

	for index = 1, DECK_SLOT_COUNT do
		player:GetAttributeChangedSignal(IngameDeckUtil.getHandAttributeName(index)):Connect(function()
			syncDeckFromAttributes(player)
			refreshCards(player)
		end)
	end

	player:GetAttributeChangedSignal(IngameDeckUtil.ATTRIBUTE_NEXT):Connect(function()
		syncDeckFromAttributes(player)
		refreshCards(player)
	end)
end

local function getCurrentEnergy(player: Player): number
	local energy = player:GetAttribute("CurrentEnergy")
	if typeof(energy) ~= "number" then
		return IngameConstants.Energy.Starting
	end

	return energy
end

local function getMatchState(): Folder?
	local existing = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	return nil
end

local function isMatchActive(): boolean
	local matchState = getMatchState()
	if matchState == nil then
		return false
	end

	return matchState:GetAttribute("IsMatchActive") == true
end

local function getRemainingSeconds(): number?
	local matchState = getMatchState()
	if matchState == nil then
		return nil
	end

	local matchEndUnix = matchState:GetAttribute("MatchEndUnix")
	if typeof(matchEndUnix) ~= "number" or matchEndUnix <= 0 then
		if matchState:GetAttribute("IsMatchActive") == true then
			return Constants.Match.DurationSeconds
		end
		return nil
	end

	return math.max(0, matchEndUnix - TimeUtil.getCurrentUnixTime())
end

local function getAreaId(): number?
	local matchState = getMatchState()
	if matchState == nil then
		return nil
	end

	local areaId = matchState:GetAttribute("AreaId")
	if typeof(areaId) ~= "number" or areaId <= 0 then
		return nil
	end

	return areaId
end

local function getStage(): number?
	local matchState = getMatchState()
	if matchState == nil then
		return nil
	end

	local stage = matchState:GetAttribute("Stage")
	if typeof(stage) ~= "number" or stage <= 0 then
		return nil
	end

	return stage
end

local function getWinner(): Enums.TeamType?
	local matchState = getMatchState()
	if matchState == nil then
		return nil
	end

	local value = matchState:GetAttribute("Winner")
	if typeof(value) ~= "string" then
		return nil
	end

	return Enums.parseTeamType(value)
end

local function getMatchPhase(): string?
	local matchState = getMatchState()
	if matchState == nil then
		return nil
	end

	local phase = matchState:GetAttribute("MatchPhase")
	if typeof(phase) ~= "string" or phase == "" then
		return nil
	end

	return phase
end

local function getPrepStartUnix(): number?
	local matchState = getMatchState()
	if matchState == nil then
		return nil
	end

	local startUnix = matchState:GetAttribute("MatchPrepStartUnix")
	if typeof(startUnix) ~= "number" or startUnix <= 0 then
		return nil
	end

	return startUnix
end

local function syncPhaseCameraResetButton()
	local currentHud = hud
	if currentHud == nil then
		return
	end

	local isEnabled = not CameraController.isPhaseLocked()
	if lastCameraResetEnabled == isEnabled then
		return
	end
	lastCameraResetEnabled = isEnabled
	currentHud.setCameraResetEnabled(isEnabled)
end

local function isAnimPreloadReady(): boolean
	local matchState = getMatchState()
	if matchState == nil then
		return false
	end

	return matchState:GetAttribute("AnimPreloadReady") == true
end

local function waitUntilUnix(generation: number, unixTime: number): boolean
	while TimeUtil.getCurrentUnixTime() < unixTime do
		if generation ~= kickoffGeneration or getMatchPhase() ~= Enums.MatchPhase.Preparation then
			return false
		end
		task.wait()
	end

	return generation == kickoffGeneration and getMatchPhase() == Enums.MatchPhase.Preparation
end

local function hideKickoffUi()
	local currentHud = hud
	if currentHud ~= nil then
		currentHud.hideKickoff()
	end
	if not isMatchResultPlaying and not isMatchInputLocked then
		CameraController.setInputLocked(false)
	end
end

local function lockMatchInput()
	if isMatchInputLocked then
		return
	end

	isMatchInputLocked = true
	CameraController.setInputLocked(true)

	for _, listener in matchInputLockedListeners do
		listener()
	end

	local currentHud = hud
	if currentHud ~= nil then
		currentHud.setInputEnabled(false)
	end
end

local function unlockMatchInput()
	if not isMatchInputLocked then
		return
	end

	isMatchInputLocked = false

	local currentHud = hud
	if currentHud ~= nil then
		currentHud.setInputEnabled(true)
	end
end

function UIController.isMatchInputLocked(): boolean
	return isMatchInputLocked
end

local function beginKickoffSequence(player: Player)
	if getMatchPhase() ~= Enums.MatchPhase.Preparation then
		return
	end

	local currentHud = hud
	if currentHud == nil then
		return
	end

	kickoffGeneration += 1
	local generation = kickoffGeneration
	currentHud.showKickoffOverlay()
	CameraController.setInputLocked(true)

	task.spawn(function()
		local startUnix = getPrepStartUnix() or TimeUtil.getCurrentUnixTime()
		local overlayEndsAt = startUnix + Constants.Match.PrepOverlaySeconds
		local preloadDeadline = startUnix + Constants.Match.AnimPreloadTimeoutSeconds
		local now = TimeUtil.getCurrentUnixTime()

		while now < overlayEndsAt or (not isAnimPreloadReady() and now < preloadDeadline) do
			if generation ~= kickoffGeneration or getMatchPhase() ~= Enums.MatchPhase.Preparation then
				return
			end
			task.wait()
			now = TimeUtil.getCurrentUnixTime()
		end

		if generation ~= kickoffGeneration or getMatchPhase() ~= Enums.MatchPhase.Preparation then
			return
		end

		local readyPlayedAt = TimeUtil.getCurrentUnixTime()
		currentHud.playKickoffCue(
			"Ready",
			Localization.getTextAsync(LocalizationKeys.UI.HUD.Ready, player)
		)
		if not waitUntilUnix(generation, readyPlayedAt + Constants.Match.PrepReadySeconds) then
			return
		end

		if generation ~= kickoffGeneration or getMatchPhase() ~= Enums.MatchPhase.Preparation then
			return
		end

		currentHud.playKickoffCue(
			"Go",
			Localization.getTextAsync(LocalizationKeys.UI.HUD.Go, player)
		)

		if not waitUntilUnix(generation, readyPlayedAt + Constants.Match.PrepReadySeconds + Constants.Match.PrepGoSeconds) then
			return
		end

		if generation == kickoffGeneration then
			hideKickoffUi()
		end
	end)
end

local function hideMatchHudChrome()
	local currentHud = hud
	if currentHud == nil then
		return
	end

	currentHud.setBottomUiVisible(false)
	currentHud.setTopRightUiVisible(false)
	setHudDeckVisible(false)
end

local function restoreMatchHudChrome(player: Player)
	local currentHud = hud
	if currentHud == nil then
		return
	end

	currentHud.setBottomUiVisible(true)
	currentHud.setTopRightUiVisible(true)
	setHudDeckVisible(true)
	refreshMatchChrome(player)
end

local function showStageEndUi(player: Player)
	hideMatchHudChrome()

	local isVictory = getWinner() == Enums.TeamType.Blue
	StageEndUIController.show(isVictory, player)
end

local function beginMatchResultSequence(player: Player)
	if isMatchResultPlaying then
		return
	end
	isMatchResultPlaying = true
	lockMatchInput()
	CameraController.tweenToDefault(0.5)

	task.spawn(function()
		task.wait(0.5)
		local deadline = os.clock() + 2
		while os.clock() < deadline do
			local matchState = getMatchState()
			if matchState ~= nil and matchState:GetAttribute("MatchResultPhase") == "Result" then
				break
			end
			task.wait(0.05)
		end
		showStageEndUi(player)
	end)
end

local function getUnitLevel(unitId: number): number
	local data = PlayerDataController.get()
	if data == nil then
		return 1
	end

	local unitRecord = data.Units[PlayerDataSchema.unitKey(unitId)]
	if unitRecord == nil then
		return 1
	end

	return unitRecord.Level
end

local function makeCardView(player: Player, unitId: number?, energy: number): HudBuilder.CardView?
	if unitId == nil then
		return nil
	end

	local stats = UnitData.getUnit(unitId)
	if stats == nil then
		return nil
	end

	return {
		UnitId = unitId,
		Name = UnitData.getLocalizedName(unitId, player) or tostring(unitId),
		Cost = stats.ReqEnergy,
		Affordable = energy >= stats.ReqEnergy,
		Level = getUnitLevel(unitId),
	}
end

function refreshCards(player: Player)
	local currentHud = hud
	if currentHud == nil then
		return
	end

	local energy = getCurrentEnergy(player)
	UnitTemplateUtil.syncEnergy(energy)
	for index = 1, DECK_SLOT_COUNT do
		currentHud.setCard(index, makeCardView(player, deckUnitIds[index], energy))
	end

	currentHud.setNextCard(makeCardView(player, nextDeckUnitId, energy))
	currentHud.setEnergy(energy, Constants.Energy.Max)
	refreshHudDeckSlots()
end

refreshMatchChrome = function(player: Player)
	local currentHud = hud
	if currentHud == nil then
		return
	end

	if isMatchActive() then
		hasShownMatchHud = true
		currentHud.setTimerVisible(true)

		local areaId = getAreaId()
		if areaId ~= nil then
			local stage = getStage() or 1
			currentHud.setStageName(AreaDisplayTextUtil.getEntryTitle(areaId, stage, player))
		end
		return
	end

	if not hasShownMatchHud then
		currentHud.setTimerVisible(false)
	end
end

local function refreshStage(player: Player)
	refreshMatchChrome(player)
end

local function refreshTimer()
	local currentHud = hud
	if currentHud == nil then
		return
	end

	if not isMatchActive() and not hasShownMatchHud then
		currentHud.setTimerVisible(false)
		return
	end

	local remainingSeconds = getRemainingSeconds()
	if remainingSeconds == nil then
		return
	end

	local remaining = math.floor(remainingSeconds + 0.5)
	if lastDisplayedSecond == remaining then
		return
	end

	lastDisplayedSecond = remaining
	currentHud.setRemainingSeconds(remaining)
end

function UIController.selectDeckIndex(index: number): number?
	local unitId = deckUnitIds[index]
	if unitId == nil then
		return nil
	end

	UIController.setSelectedUnit(unitId)
	return unitId
end

function UIController.getDeckUnitId(index: number): number?
	return deckUnitIds[index]
end

function UIController.getNextDeckUnitId(): number?
	return nextDeckUnitId
end

function UIController.onCardPressed(callback: (index: number, input: InputObject) -> ())
	table.insert(cardPressedListeners, callback)
end

function UIController.onMatchInputLocked(callback: () -> ())
	table.insert(matchInputLockedListeners, callback)
end

function UIController.registerHudDeckBridge(bridge: HudDeckBridge)
	hudDeckBridge = bridge
end

function UIController.init()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")

	Localization.preloadAsync(player)
	StageEndUIController.init()

	if hud ~= nil then
		hud.destroy()
	end

	hasShownMatchHud = false
	isMatchResultPlaying = false
	isMatchInputLocked = false
	lastDisplayedSecond = nil
	kickoffGeneration += 1

	local created = HudBuilder.create(playerGui)
	hud = created
	lastCameraResetEnabled = nil
	syncPhaseCameraResetButton()
	syncDeckFromAttributes(player)
	bindDeckAttributes(player)

	created.setCaptions(
		`{Localization.getTextAsync(LocalizationKeys.UI.HUD.Next, player)}:`,
		Localization.getTextAsync(LocalizationKeys.UI.HUD.EnergyMax, player)
	)

	created.onCardPressed(function(index: number, input: InputObject)
		UIController.pressCard(index, input)
	end)
	created.onCameraResetActivated(function()
		if isMatchInputLocked or CameraController.isPhaseLocked() then
			return
		end

		CameraController.resetToDefault()
	end)

	local selectedIndex: number? = nil
	for index = 1, DECK_SLOT_COUNT do
		if deckUnitIds[index] == UIController.SelectedUnitId then
			selectedIndex = index
			break
		end
	end
	created.setSelectedIndex(selectedIndex)

	refreshStage(player)
	refreshCards(player)
	refreshTimer()

	player:GetAttributeChangedSignal("CurrentEnergy"):Connect(function()
		refreshCards(player)
	end)

	PlayerDataController.onChanged(function(_data)
		refreshCards(player)
	end)

	task.spawn(function()
		local matchState = ReplicatedStorage:WaitForChild(MATCH_STATE_NAME, 15)
		if matchState == nil or not matchState:IsA("Folder") then
			return
		end

		refreshStage(player)
		refreshTimer()
		syncPhaseCameraResetButton()
		if getMatchPhase() == Enums.MatchPhase.Preparation then
			beginKickoffSequence(player)
		end

		matchState:GetAttributeChangedSignal("IsMatchActive"):Connect(function()
			lastDisplayedSecond = nil
			refreshStage(player)
			refreshTimer()
			if isMatchActive() then
				isMatchResultPlaying = false
				unlockMatchInput()
				StageEndUIController.hide()
				restoreMatchHudChrome(player)
				kickoffGeneration += 1
				hideKickoffUi()
			elseif hasShownMatchHud then
				lockMatchInput()
				beginMatchResultSequence(player)
			end
		end)
		matchState:GetAttributeChangedSignal("MatchPhase"):Connect(function()
			local phase = getMatchPhase()
			if phase == Enums.MatchPhase.Preparation then
				beginKickoffSequence(player)
			elseif phase == Enums.MatchPhase.Playing or phase == Enums.MatchPhase.Ended then
				kickoffGeneration += 1
				if phase == Enums.MatchPhase.Ended and hasShownMatchHud then
					lockMatchInput()
				end
				hideKickoffUi()
				if phase == Enums.MatchPhase.Ended and hasShownMatchHud then
					beginMatchResultSequence(player)
				end
			end
		end)
		matchState:GetAttributeChangedSignal("MatchResultPhase"):Connect(function()
			local phase = matchState:GetAttribute("MatchResultPhase")
			if phase == "Camera" or phase == "Result" then
				lockMatchInput()
				beginMatchResultSequence(player)
			end
		end)
		matchState:GetAttributeChangedSignal("AreaId"):Connect(function()
			refreshStage(player)
		end)
		matchState:GetAttributeChangedSignal("Stage"):Connect(function()
			refreshStage(player)
		end)
		matchState:GetAttributeChangedSignal("MatchEndUnix"):Connect(function()
			lastDisplayedSecond = nil
			refreshTimer()
		end)
		matchState:GetAttributeChangedSignal("CurrentMapPhase"):Connect(syncPhaseCameraResetButton)
		matchState:GetAttributeChangedSignal("IsMapPhaseActive"):Connect(syncPhaseCameraResetButton)
	end)

	RunService.Heartbeat:Connect(function()
		refreshTimer()
		syncPhaseCameraResetButton()
	end)
end

function UIController.setSelectedUnit(unitId: number)
	if UnitData.getUnit(unitId) == nil then
		warn(`[UIController] Invalid unit id: {unitId}`)
		return
	end

	UIController.SelectedUnitId = unitId

	local selectedIndex: number? = nil
	for index = 1, DECK_SLOT_COUNT do
		if deckUnitIds[index] == unitId then
			selectedIndex = index
			break
		end
	end

	local currentHud = hud
	if currentHud ~= nil then
		currentHud.setSelectedIndex(selectedIndex)
	end
	refreshHudDeckSelection(selectedIndex)
end

function UIController.clearSelectedUnit()
	local currentHud = hud
	if currentHud ~= nil then
		currentHud.setSelectedIndex(nil)
	end
	refreshHudDeckSelection(nil)
end

function UIController.pressCard(index: number, input: InputObject)
	if isMatchInputLocked then
		return
	end

	if UIController.selectDeckIndex(index) == nil then
		return
	end

	for _, listener in table.clone(cardPressedListeners) do
		listener(index, input)
	end
end

function UIController.setGeneratedDeckCardsVisible(isVisible: boolean)
	local currentHud = hud
	if currentHud ~= nil then
		currentHud.setDeckCardsVisible(isVisible)
	end
end

function UIController.updateGold(_amount: number)
	-- 전투 HUD 에는 골드를 표시하지 않습니다. 상점/로비 HUD 연동 시 사용합니다.
end

function UIController.updateWave(_waveNumber: number)
	local player = Players.LocalPlayer
	refreshStage(player)
end

function UIController.bindUnitButtons(player: Player)
	refreshCards(player)
end

return UIController
