--!strict
--[[
	UIController
	역할: HUD, 유닛 선택 UI 등 클라이언트 화면 연출을 담당합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local CameraController = require(Controllers:WaitForChild("CameraController"))
local StageEndUIController = require(Controllers:WaitForChild("StageEndUIController"))
local DialoguePresenterController = require(Controllers:WaitForChild("DialoguePresenterController"))
local SoundManager = require(Controllers:WaitForChild("SoundManager"))
local Localization = require(Shared:WaitForChild("Localization"))
local LocalizationKeys = require(Shared:WaitForChild("LocalizationKeys"))
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local Enums = require(Shared:WaitForChild("Enums"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))
local BossRules = require(Shared:WaitForChild("Util"):WaitForChild("BossRules"))
local AreaDisplayTextUtil = require(Shared:WaitForChild("Util"):WaitForChild("AreaDisplayTextUtil"))
local IngameDeckUtil = require(Shared:WaitForChild("Util"):WaitForChild("IngameDeckUtil"))
local UnitTemplateUtil = require(Shared:WaitForChild("Util"):WaitForChild("UnitTemplateUtil"))
local TowerTierUtil = require(Shared:WaitForChild("Util"):WaitForChild("TowerTierUtil"))
local Data = Shared:WaitForChild("Data")
local UnitData = require(Data:WaitForChild("UnitData"))
local AreaData = require(Data:WaitForChild("AreaData"))
local EnergyUpgradeData = require(Data:WaitForChild("EnergyUpgradeData"))
local SummonFeedbackData = require(Data:WaitForChild("SummonFeedbackData"))
local HudBuilder = require(Controllers:WaitForChild("HudBuilder"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

export type BattleHud = HudBuilder.BattleHud

local MATCH_STATE_NAME = "MatchState"
local ENERGY_REMOTE_FOLDER_NAME = "EnergyRemotes"
local REQUEST_ENERGY_MAX_UPGRADE_REMOTE_NAME = "RequestEnergyMaxUpgrade"
local DECK_SLOT_COUNT = HudBuilder.CardSlotCount

local UIController = {}

-- Fighter (UnitDataSheet.Id = 101)
UIController.SelectedUnitId = 101

local hud: BattleHud? = nil
local deckUnitIds: { number? } = {}
local nextUnitId: number? = nil
local guideMoveArmed = false
local guideEntryId: string? = nil
local cycleGuide: Frame? = nil
type SlotPhase = "Ready" | "Awaiting" | "EmptyWait" | "MovingNext"

local slotPhase: { SlotPhase } = {}
local slotToken: { number } = {}
local awaitingUnitId: { number? } = {}
local flyUnitId: { number? } = {}
local slotWasAvailable: { boolean? } = {}
local transitionOrder: { number } = {}
local upgradeWasAvailable: boolean? = nil
local lastSeenEnergy: number? = nil

for slotIndex = 1, DECK_SLOT_COUNT do
	slotPhase[slotIndex] = "Ready"
	slotToken[slotIndex] = 0
end
local lastDisplayedSecond: number? = nil
local hasShownMatchHud = false
local isMatchResultPlaying = false
local isMatchInputLocked = false
local kickoffGeneration = 0
local VICTORY_CLEAR_TEXT = "VICTORY"
local VICTORY_CLEAR_SECONDS = 2
local cardPressedListeners: { (index: number, input: InputObject) -> () } = {}
local matchInputLockedListeners: { () -> () } = {}
local hudPromptListeners: { () -> () } = {}
local hudDestroyedListeners: { () -> () } = {}

export type HudDeckBridge = {
	setVisible: (visible: boolean) -> (),
	refresh: () -> (),
	refreshSelection: (selectedIndex: number?) -> (),
}

local refreshCards: (player: Player) -> ()
local refreshMatchChrome: (player: Player) -> ()
local tryConfirmSummons: (player: Player) -> ()
local resetSummonPresentation: () -> ()
local beginSlotReplacement: (player: Player, slotIndex: number, arrivedUnitId: number) -> ()
local upgradeRequestLevel: number? = nil
local upgradeDismissed = false
local seenMaxEnergy: number? = nil
local energyUpgradeRemote: RemoteEvent? = nil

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
	local previous = table.clone(deckUnitIds)
	for index = 1, DECK_SLOT_COUNT do
		deckUnitIds[index] = readDeckUnitIdAttribute(player, IngameDeckUtil.getHandAttributeName(index))
	end
	nextUnitId = readDeckUnitIdAttribute(player, IngameDeckUtil.ATTRIBUTE_NEXT)

	if not guideMoveArmed then
		return
	end
	for index = 1, DECK_SLOT_COUNT do
		local arrived = deckUnitIds[index]
		local before = previous[index]
		if before ~= nil and arrived ~= nil and before ~= arrived then
			guideMoveArmed = false
			beginSlotReplacement(player, index, arrived)
			return
		end
	end
end

local function bindDeckAttributes(player: Player)
	syncDeckFromAttributes(player)

	for index = 1, DECK_SLOT_COUNT do
		player:GetAttributeChangedSignal(IngameDeckUtil.getHandAttributeName(index)):Connect(function()
			syncDeckFromAttributes(player)
			tryConfirmSummons(player)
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

local function readMaxEnergy(player: Player): number
	local maxEnergy = player:GetAttribute("MaxEnergy")
	if typeof(maxEnergy) == "number" and maxEnergy > 0 then
		return maxEnergy
	end

	return Constants.Energy.Max
end

local function readUpgradeLevel(player: Player): number
	local level = player:GetAttribute("EnergyUpgradeLevel")
	if typeof(level) ~= "number" then
		return 0
	end

	return math.clamp(math.floor(level), 0, EnergyUpgradeData.MaxLevel)
end

local function isEnergyUpgradeLocked(player: Player): boolean
	return player:GetAttribute("EnergyUpgradeLocked") == true
end

local function refreshEnergyUpgrade(player: Player)
	local currentHud = hud
	if currentHud == nil then
		return
	end

	local level = readUpgradeLevel(player)
	local offer = EnergyUpgradeData.getOffer(level)
	if offer == nil then
		upgradeDismissed = true
		upgradeWasAvailable = false
		local lastOffer = EnergyUpgradeData.getOffer(EnergyUpgradeData.MaxLevel - 1)
		local cost = if lastOffer ~= nil then lastOffer.Cost else 0
		currentHud.setEnergyUpgrade(cost, false, false)
		return
	end

	local affordable = not isEnergyUpgradeLocked(player)
		and getCurrentEnergy(player) >= offer.Cost
		and upgradeRequestLevel == nil
	upgradeDismissed = false
	currentHud.setEnergyUpgrade(offer.Cost, affordable)
	local wasAvailable = upgradeWasAvailable
	upgradeWasAvailable = affordable
	if wasAvailable == false and affordable then
		currentHud.pulseUpgradeButton()
	end
end

function UIController.requestEnergyMaxUpgrade()
	if upgradeDismissed or upgradeRequestLevel ~= nil or isEnergyUpgradeLocked(Players.LocalPlayer) then
		return
	end

	local player = Players.LocalPlayer
	local level = readUpgradeLevel(player)
	local offer = EnergyUpgradeData.getOffer(level)
	if offer == nil or getCurrentEnergy(player) < offer.Cost then
		if offer ~= nil and getCurrentEnergy(player) < offer.Cost then
			SoundManager.playSfx("UIError")
		end
		return
	end

	local remote = energyUpgradeRemote
	if remote == nil then
		return
	end

	upgradeRequestLevel = level
	remote:FireServer()
	local pressedHud = hud
	if pressedHud ~= nil then
		pressedHud.playUpgradePress()
	end
	task.delay(0.6, function()
		if upgradeRequestLevel == level then
			upgradeRequestLevel = nil
		end
	end)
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

	if matchState:GetAttribute("PresentationPaused") == true then
		local pausedRemaining = matchState:GetAttribute("PausedRemainingSeconds")
		if typeof(pausedRemaining) == "number" then
			return math.max(0, pausedRemaining)
		end
	end

	local matchEndUnix = matchState:GetAttribute("MatchEndUnix")
	if typeof(matchEndUnix) ~= "number" or matchEndUnix <= 0 then
		if matchState:GetAttribute("IsMatchActive") == true then
			local areaId = matchState:GetAttribute("AreaId")
			local area = if typeof(areaId) == "number" then AreaData.getArea(areaId) else nil
			local areaType = if area ~= nil then area.AreaType else nil
			return Constants.getMatchDurationSeconds(areaType)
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

local function isAnimPreloadReady(): boolean
	local matchState = getMatchState()
	if matchState == nil then
		return false
	end

	return matchState:GetAttribute("AnimPreloadReady") == true
end

local function isPresentationPaused(): boolean
	local matchState = getMatchState()
	return matchState ~= nil and matchState:GetAttribute("PresentationPaused") == true
end

local function consumePauseDrift(generation: number): number?
	if not isPresentationPaused() then
		return 0
	end
	local frozen = TimeUtil.getCurrentUnixTime()
	while isPresentationPaused() do
		if generation ~= kickoffGeneration or getMatchPhase() ~= Enums.MatchPhase.Preparation then
			return nil
		end
		task.wait()
	end
	return math.max(0, TimeUtil.getCurrentUnixTime() - frozen)
end

local function waitUntilUnix(generation: number, unixTime: number): boolean
	while TimeUtil.getCurrentUnixTime() < unixTime do
		if generation ~= kickoffGeneration or getMatchPhase() ~= Enums.MatchPhase.Preparation then
			return false
		end
		local drift = consumePauseDrift(generation)
		if drift == nil then
			return false
		end
		unixTime += drift
		task.wait()
	end

	return generation == kickoffGeneration and getMatchPhase() == Enums.MatchPhase.Preparation
end

local function notifyHudPrompt()
	for _, listener in table.clone(hudPromptListeners) do
		listener()
	end
end

local function hideKickoffUi()
	local currentHud = hud
	if currentHud ~= nil then
		currentHud.hideKickoff()
	end
	if not isMatchResultPlaying and not isMatchInputLocked then
		CameraController.setInputLocked(false)
	end
	notifyHudPrompt()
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

local function isLoadingApproved(): boolean
	local matchState = getMatchState()
	return matchState ~= nil and matchState:GetAttribute("LoadingApproved") == true
end

local function beginKickoffSequence(player: Player)
	local prepStart = getPrepStartUnix()
	if getMatchPhase() ~= Enums.MatchPhase.Preparation or not isLoadingApproved() then
		return
	end
	if typeof(prepStart) ~= "number" or prepStart <= 0 then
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
		SoundManager.prepareMatchCues()
		local startUnix = getPrepStartUnix() or TimeUtil.getCurrentUnixTime()
		local overlayEndsAt = startUnix + Constants.Match.PrepOverlaySeconds
		local preloadDeadline = startUnix + Constants.Match.AnimPreloadTimeoutSeconds
		local now = TimeUtil.getCurrentUnixTime()

		while now < overlayEndsAt do
			if generation ~= kickoffGeneration or getMatchPhase() ~= Enums.MatchPhase.Preparation then
				return
			end
			local drift = consumePauseDrift(generation)
			if drift == nil then
				return
			end
			overlayEndsAt += drift
			preloadDeadline += drift
			task.wait()
			now = TimeUtil.getCurrentUnixTime()
		end

		if generation ~= kickoffGeneration or getMatchPhase() ~= Enums.MatchPhase.Preparation then
			return
		end

		local readyPlayedAt = TimeUtil.getCurrentUnixTime()
		local readyEndsAt = readyPlayedAt + Constants.Match.PrepReadySeconds
		currentHud.playKickoffCue(
			"Ready",
			Localization.getTextAsync(LocalizationKeys.UI.HUD.Ready, player)
		)
		SoundManager.playMatchCue("MatchReady")
		CameraController.playReadyFovSweep()

		now = TimeUtil.getCurrentUnixTime()
		while now < readyEndsAt or (not isAnimPreloadReady() and now < preloadDeadline) do
			if generation ~= kickoffGeneration or getMatchPhase() ~= Enums.MatchPhase.Preparation then
				return
			end
			local drift = consumePauseDrift(generation)
			if drift == nil then
				return
			end
			readyEndsAt += drift
			preloadDeadline += drift
			task.wait()
			now = TimeUtil.getCurrentUnixTime()
		end

		if generation ~= kickoffGeneration or getMatchPhase() ~= Enums.MatchPhase.Preparation then
			return
		end

		local goPlayedAt = TimeUtil.getCurrentUnixTime()
		currentHud.playKickoffCue(
			"Go",
			Localization.getTextAsync(LocalizationKeys.UI.HUD.Go, player)
		)
		SoundManager.playMatchCue("MatchStart")

		if not waitUntilUnix(generation, goPlayedAt + Constants.Match.PrepGoSeconds) then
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

local function settingsUi()
	local moduleScript = Controllers:FindFirstChild("SettingsUIController")
	if moduleScript == nil or not moduleScript:IsA("ModuleScript") then
		return nil
	end
	return require(moduleScript)
end

local function showStageEndUi(player: Player)
	hideMatchHudChrome()
	local options = settingsUi()
	if options ~= nil then
		options.suspendForResult()
	end

	local isVictory = getWinner() == Enums.TeamType.Blue
	StageEndUIController.show(isVictory, player)
	if not isVictory then
		DialoguePresenterController.dismissPlayback()
	end
end

local function isResultSequenceCurrent(): boolean
	return isMatchResultPlaying and getMatchPhase() == Enums.MatchPhase.Ended
end

local function waitResultSeconds(seconds: number): boolean
	local deadline = os.clock() + seconds
	while os.clock() < deadline do
		if not isResultSequenceCurrent() then
			return false
		end
		task.wait(0.05)
	end
	return isResultSequenceCurrent()
end

local function waitForStageClearDialogue(): boolean
	DialoguePresenterController.notifyRewardPresented()
	local deadline = os.clock() + 40
	while DialoguePresenterController.isPlaybackActive() do
		if not isResultSequenceCurrent() or os.clock() >= deadline then
			return isResultSequenceCurrent()
		end
		task.wait(0.05)
	end
	return isResultSequenceCurrent()
end

local function beginMatchResultSequence(player: Player)
	if isMatchResultPlaying then
		return
	end
	isMatchResultPlaying = true
	lockMatchInput()

	task.spawn(function()
		local deadline = os.clock() + 2
		while os.clock() < deadline do
			local matchState = getMatchState()
			if matchState ~= nil and matchState:GetAttribute("MatchResultPhase") == "Result" then
				break
			end
			if not isMatchResultPlaying then
				return
			end
			task.wait(0.05)
		end
		if not isResultSequenceCurrent() then
			return
		end

		local isVictory = getWinner() == Enums.TeamType.Blue
		local currentHud = hud
		if isVictory and currentHud ~= nil then
			currentHud.playKickoffCue("Go", VICTORY_CLEAR_TEXT)
			if not waitResultSeconds(VICTORY_CLEAR_SECONDS) then
				return
			end
			local flyFinished = false
			currentHud.dismissKickoffUpward(function()
				flyFinished = true
			end)
			while not flyFinished do
				if not isResultSequenceCurrent() then
					return
				end
				task.wait(0.05)
			end
		end

		if isVictory and not waitForStageClearDialogue() then
			return
		end
		if isResultSequenceCurrent() then
			showStageEndUi(player)
		end
	end)
end

local function getUnitLevel(unitId: number): number
	local data = PlayerDataController.get()
	if data == nil then
		return 1
	end
	return TowerTierUtil.getEffectiveUnitLevel(data, unitId)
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

local function removeTransition(slotIndex: number)
	for index, stored in transitionOrder do
		if stored == slotIndex then
			table.remove(transitionOrder, index)
			return
		end
	end
end

resetSummonPresentation = function()
	table.clear(transitionOrder)
	for index = 1, DECK_SLOT_COUNT do
		slotToken[index] += 1
		slotPhase[index] = "Ready"
		awaitingUnitId[index] = nil
		flyUnitId[index] = nil
		slotWasAvailable[index] = nil
	end
	upgradeWasAvailable = nil
	local currentHud = hud
	if currentHud ~= nil then
		currentHud.cancelSummonMoves()
	end
end

beginSlotReplacement = function(player: Player, slotIndex: number, arrivedUnitId: number)
	local currentHud = hud
	if currentHud == nil then
		return
	end

	slotToken[slotIndex] += 1
	local token = slotToken[slotIndex]
	slotPhase[slotIndex] = "EmptyWait"
	flyUnitId[slotIndex] = arrivedUnitId
	table.insert(transitionOrder, slotIndex)
	local level = getUnitLevel(arrivedUnitId)

	task.delay(SummonFeedbackData.getEmptyDuration(), function()
		if slotToken[slotIndex] ~= token or slotPhase[slotIndex] ~= "EmptyWait" then
			return
		end

		slotPhase[slotIndex] = "MovingNext"
		refreshCards(player)
		currentHud.playSummonMove(arrivedUnitId, level, slotIndex, SummonFeedbackData.getMoveDuration(), function()
			if slotToken[slotIndex] ~= token then
				return
			end

			slotPhase[slotIndex] = "Ready"
			flyUnitId[slotIndex] = nil
			awaitingUnitId[slotIndex] = nil
			removeTransition(slotIndex)
			refreshCards(player)
		end)
	end)
end

tryConfirmSummons = function(player: Player)
	for index = 1, DECK_SLOT_COUNT do
		if slotPhase[index] ~= "Awaiting" then
			continue
		end

		local arrived = deckUnitIds[index]
		local sent = awaitingUnitId[index]
		if arrived == nil or sent == nil or arrived == sent then
			continue
		end

		beginSlotReplacement(player, index, arrived)
	end
end

local function hideCycleGuide()
	if cycleGuide ~= nil then
		cycleGuide.Visible = false
	end
	notifyHudPrompt()
end

local function ensureCycleGuide(player: Player): Frame
	local existing = cycleGuide
	if existing ~= nil then
		return existing
	end

	local playerGui = player:WaitForChild("PlayerGui")
	local screen = Instance.new("ScreenGui")
	screen.Name = "CardCycleGuide"
	screen.ResetOnSpawn = false
	screen.DisplayOrder = 40
	screen.IgnoreGuiInset = true
	screen.Parent = playerGui

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0)
	panel.Position = UDim2.new(0.5, 0, 0, 16)
	panel.Size = UDim2.new(0.86, 0, 0, 108)
	panel.BackgroundColor3 = Color3.fromRGB(28, 22, 42)
	panel.BackgroundTransparency = 0.08
	panel.BorderSizePixel = 0
	panel.Parent = screen
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 12)
	corner.Parent = panel
	local sizeLimit = Instance.new("UISizeConstraint")
	sizeLimit.MaxSize = Vector2.new(560, 140)
	sizeLimit.Parent = panel

	local body = Instance.new("TextLabel")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(16, 10)
	body.Size = UDim2.new(1, -32, 0, 52)
	body.Font = Enum.Font.GothamMedium
	body.TextSize = 16
	body.TextWrapped = true
	body.TextColor3 = Color3.fromRGB(245, 247, 251)
	body.TextXAlignment = Enum.TextXAlignment.Center
	body.TextYAlignment = Enum.TextYAlignment.Center
	body.Text = Localization.getText(LocalizationKeys.UI.Deck.CycleGuide, player)
	body.Parent = panel

	local confirm = Instance.new("TextButton")
	confirm.Name = "Confirm"
	confirm.AnchorPoint = Vector2.new(0.5, 1)
	confirm.Position = UDim2.new(0.5, 0, 1, -10)
	confirm.Size = UDim2.fromOffset(120, 32)
	confirm.BackgroundColor3 = Color3.fromRGB(98, 234, 212)
	confirm.BorderSizePixel = 0
	confirm.Font = Enum.Font.GothamBold
	confirm.TextSize = 16
	confirm.TextColor3 = Color3.fromRGB(20, 16, 32)
	confirm.Text = Localization.getText(LocalizationKeys.UI.Deck.CycleConfirm, player)
	confirm.Parent = panel
	local confirmCorner = Instance.new("UICorner")
	confirmCorner.CornerRadius = UDim.new(0, 8)
	confirmCorner.Parent = confirm
	confirm.Activated:Connect(function()
		hideCycleGuide()
		local folder = ReplicatedStorage:FindFirstChild("DeckRemotes")
		local remote = if folder ~= nil then folder:FindFirstChild("AckCardCycleGuide") else nil
		if remote ~= nil and remote:IsA("RemoteEvent") then
			remote:FireServer()
		end
	end)

	cycleGuide = panel
	return panel
end

local function refreshCycleGuide(player: Player)
	local data = PlayerDataController.get()
	if data ~= nil and data.Account.SeenCardCycleGuide == true then
		hideCycleGuide()
		return
	end
	if nextUnitId == nil or not isMatchActive() then
		return
	end
	local matchState = getMatchState()
	local entryId = if matchState ~= nil then matchState:GetAttribute("EntryId") else nil
	if typeof(entryId) ~= "string" or entryId == "" or guideEntryId == entryId then
		return
	end
	guideEntryId = entryId
	guideMoveArmed = true
	local panel = ensureCycleGuide(player)
	panel.Visible = true
	notifyHudPrompt()
end

function refreshCards(player: Player)
	local currentHud = hud
	if currentHud == nil then
		return
	end

	local energy = getCurrentEnergy(player)
	local maxEnergy = readMaxEnergy(player)
	UnitTemplateUtil.syncEnergy(energy, maxEnergy)
	local handLocked = Localization.getText(LocalizationKeys.UI.Deck.HandLocked, player)
	local nextLocked = Localization.getText(LocalizationKeys.UI.Deck.NextLocked, player)
	for index = 1, DECK_SLOT_COUNT do
		local phase = slotPhase[index]
		if phase == "EmptyWait" or phase == "MovingNext" then
			currentHud.setCard(index, nil)
			currentHud.setSlotLocked(index, false, "")
			currentHud.setSlotSummonable(index, false)
			slotWasAvailable[index] = false
		elseif deckUnitIds[index] == nil then
			currentHud.setCard(index, nil)
			currentHud.setSlotLocked(index, true, handLocked)
			currentHud.setSlotSummonable(index, false)
			slotWasAvailable[index] = false
		elseif phase == "Awaiting" then
			currentHud.setSlotLocked(index, false, "")
			currentHud.setCard(index, makeCardView(player, awaitingUnitId[index], energy))
			currentHud.setSlotSummonable(index, false)
			slotWasAvailable[index] = false
		else
			currentHud.setSlotLocked(index, false, "")
			local view = makeCardView(player, deckUnitIds[index], energy)
			local available = view ~= nil and view.Affordable
			currentHud.setCard(index, view)
			currentHud.setSlotSummonable(index, view ~= nil)
			local wasAvailable = slotWasAvailable[index]
			slotWasAvailable[index] = available
			if wasAvailable == false and available then
				currentHud.pulseSummonCard(index)
			end
		end
	end
	if nextUnitId == nil then
		currentHud.setNextCard(nil)
		currentHud.setNextLocked(true, nextLocked)
	else
		currentHud.setNextLocked(false, "")
		currentHud.setNextCard(makeCardView(player, nextUnitId, energy))
	end
	refreshCycleGuide(player)

	currentHud.setEnergy(energy, maxEnergy)
	refreshEnergyUpgrade(player)
	refreshHudDeckSlots()
end

function UIController.canSummonSlot(slotIndex: number): boolean
	if isMatchInputLocked then
		return false
	end

	local phase = getMatchPhase()
	if phase ~= Enums.MatchPhase.Preparation and phase ~= Enums.MatchPhase.Playing then
		return false
	end
	if slotIndex < 1 or slotIndex > DECK_SLOT_COUNT or slotPhase[slotIndex] ~= "Ready" then
		return false
	end

	local unitId = deckUnitIds[slotIndex]
	if unitId == nil then
		return false
	end

	local stats = UnitData.getUnit(unitId)
	local player = Players.LocalPlayer
	if stats == nil or stats.ReqEnergy <= 0 or getCurrentEnergy(player) < stats.ReqEnergy then
		return false
	end

	return UIController.getSummonCardButton(slotIndex) ~= nil
end

function UIController.getSummonCardButton(slotIndex: number): GuiButton?
	local currentHud = hud
	if currentHud == nil then
		return nil
	end

	return currentHud.getCardButton(slotIndex)
end

function UIController.isKickoffVisible(): boolean
	local currentHud = hud
	return currentHud ~= nil and currentHud.isKickoffVisible()
end

function UIController.isCycleGuideShowing(): boolean
	return cycleGuide ~= nil and cycleGuide.Visible
end

function UIController.onHudPromptChanged(listener: () -> ()): () -> ()
	table.insert(hudPromptListeners, listener)
	return function()
		local index = table.find(hudPromptListeners, listener)
		if index ~= nil then
			table.remove(hudPromptListeners, index)
		end
	end
end

function UIController.onHudDestroyed(listener: () -> ()): () -> ()
	table.insert(hudDestroyedListeners, listener)
	return function()
		local index = table.find(hudDestroyedListeners, listener)
		if index ~= nil then
			table.remove(hudDestroyedListeners, index)
		end
	end
end

function UIController.emphasizeHotkeyBadges()
	local currentHud = hud
	if currentHud ~= nil then
		currentHud.emphasizeHotkeyBadges()
	end
end

function UIController.isSummonPresentationPlaying(): boolean
	for index = 1, DECK_SLOT_COUNT do
		local phase = slotPhase[index]
		if phase == "EmptyWait" or phase == "MovingNext" then
			return true
		end
	end

	return false
end

function UIController.tryBeginSummon(slotIndex: number): number?
	if not UIController.canSummonSlot(slotIndex) then
		return nil
	end

	return deckUnitIds[slotIndex]
end

refreshMatchChrome = function(player: Player)
	local currentHud = hud
	if currentHud == nil then
		return
	end

	if isMatchActive() then
		hasShownMatchHud = true
		DialoguePresenterController.notifyStageReady()
		currentHud.setTimerVisible(true)

		local areaId = getAreaId()
		if areaId ~= nil then
			local stage = getStage() or 1
			currentHud.setStageName(AreaDisplayTextUtil.getHudAreaStage(areaId, stage, player))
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
	return nextUnitId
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

local localeRefreshBound = false

local function refreshLocalizedText(player: Player)
	local currentHud = hud
	if currentHud == nil then
		return
	end
	local function localizedCaption(key: string, fallback: string): string
		local text = Localization.getTextAsync(key, player)
		if text == "" or text == key or string.find(text, "{", 1, true) ~= nil then
			return fallback
		end
		return text
	end
	currentHud.setCaptions(
		localizedCaption(LocalizationKeys.UI.HUD.Next, "Next"),
		localizedCaption(LocalizationKeys.UI.HUD.Energy, "Energy"),
		localizedCaption(LocalizationKeys.UI.HUD.Upgrade, "Upgrade")
	)
	refreshStage(player)
	refreshCards(player)
	local guide = cycleGuide
	if guide ~= nil and guide.Visible then
		local body = guide:FindFirstChild("Body")
		local confirm = guide:FindFirstChild("Confirm")
		if body ~= nil and body:IsA("TextLabel") then
			body.AutoLocalize = false
			body.Text = Localization.getText(LocalizationKeys.UI.Deck.CycleGuide, player)
		end
		if confirm ~= nil and confirm:IsA("TextButton") then
			confirm.AutoLocalize = false
			confirm.Text = Localization.getText(LocalizationKeys.UI.Deck.CycleConfirm, player)
		end
	end
end

function UIController.init()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")

	Localization.preloadAsync(player)
	StageEndUIController.init()

	if hud ~= nil then
		for _, listener in table.clone(hudDestroyedListeners) do
			listener()
		end
		hud.destroy()
		hud = nil
	end

	hasShownMatchHud = false
	isMatchResultPlaying = false
	isMatchInputLocked = false
	lastDisplayedSecond = nil
	kickoffGeneration += 1
	upgradeRequestLevel = nil
	upgradeDismissed = false
	seenMaxEnergy = nil
	lastSeenEnergy = nil
	resetSummonPresentation()

	local created = HudBuilder.create(playerGui)
	hud = created
	syncDeckFromAttributes(player)
	bindDeckAttributes(player)

	local function localizedCaption(key: string, fallback: string): string
		local text = Localization.getTextAsync(key, player)
		if text == "" or text == key or string.find(text, "{", 1, true) ~= nil then
			return fallback
		end
		return text
	end

	created.setCaptions(
		localizedCaption(LocalizationKeys.UI.HUD.Next, "Next"),
		localizedCaption(LocalizationKeys.UI.HUD.Energy, "Energy"),
		localizedCaption(LocalizationKeys.UI.HUD.Upgrade, "Upgrade")
	)

	created.onCardPressed(function(index: number, input: InputObject)
		UIController.pressCard(index, input)
	end)
	created.onEnergyUpgradeActivated(UIController.requestEnergyMaxUpgrade)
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
	if not localeRefreshBound then
		localeRefreshBound = true
		Localization.onChanged(function()
			local owner = Players.LocalPlayer
			if owner ~= nil and hud ~= nil then
				refreshLocalizedText(owner)
			end
		end)
	end

	seenMaxEnergy = readMaxEnergy(player)
	lastSeenEnergy = getCurrentEnergy(player)

	player:GetAttributeChangedSignal("CurrentEnergy"):Connect(function()
		local energy = getCurrentEnergy(player)
		local currentHud = hud
		if currentHud ~= nil and lastSeenEnergy ~= nil and energy > lastSeenEnergy then
			currentHud.pulseEnergyLabel()
		end
		lastSeenEnergy = energy
		refreshCards(player)
	end)

	player:GetAttributeChangedSignal("EnergyUpgradeLevel"):Connect(function()
		upgradeRequestLevel = nil
		refreshCards(player)
	end)

	player:GetAttributeChangedSignal("EnergyUpgradeLocked"):Connect(function()
		refreshCards(player)
	end)

	player:GetAttributeChangedSignal("MaxEnergy"):Connect(function()
		local maxEnergy = readMaxEnergy(player)
		local previousMax = seenMaxEnergy
		seenMaxEnergy = maxEnergy
		refreshCards(player)
		local currentHud = hud
		if currentHud ~= nil and previousMax ~= nil and maxEnergy > previousMax then
			currentHud.pulseEnergy()
		end
	end)

	task.spawn(function()
		local remotesFolder = ReplicatedStorage:WaitForChild(ENERGY_REMOTE_FOLDER_NAME, 30)
		if remotesFolder == nil or not remotesFolder:IsA("Folder") then
			return
		end

		local remote = remotesFolder:WaitForChild(REQUEST_ENERGY_MAX_UPGRADE_REMOTE_NAME, 30)
		if remote ~= nil and remote:IsA("RemoteEvent") then
			energyUpgradeRemote = remote
		end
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
		if getMatchPhase() == Enums.MatchPhase.Preparation and isLoadingApproved() then
			beginKickoffSequence(player)
		end
		local function tryKickoff()
			if isLoadingApproved() and getMatchPhase() == Enums.MatchPhase.Preparation then
				beginKickoffSequence(player)
			end
		end
		matchState:GetAttributeChangedSignal("LoadingApproved"):Connect(tryKickoff)
		matchState:GetAttributeChangedSignal("MatchPrepStartUnix"):Connect(tryKickoff)

		matchState:GetAttributeChangedSignal("IsMatchActive"):Connect(function()
			lastDisplayedSecond = nil
			refreshStage(player)
			refreshTimer()
			if isMatchActive() then
				isMatchResultPlaying = false
				unlockMatchInput()
				StageEndUIController.hide()
				local options = settingsUi()
				if options ~= nil then
					options.resumeAfterResult()
				end
				restoreMatchHudChrome(player)
				kickoffGeneration += 1
				hideKickoffUi()
				refreshCards(player)
			elseif hasShownMatchHud then
				lockMatchInput()
				beginMatchResultSequence(player)
			end
		end)
		matchState:GetAttributeChangedSignal("MatchPhase"):Connect(function()
			local phase = getMatchPhase()
			if phase == Enums.MatchPhase.Preparation then
				resetSummonPresentation()
				refreshCards(player)
				if isLoadingApproved() then
					beginKickoffSequence(player)
				end
			elseif phase == Enums.MatchPhase.Playing or phase == Enums.MatchPhase.Ended then
				kickoffGeneration += 1
				if phase == Enums.MatchPhase.Ended then
					resetSummonPresentation()
					refreshCards(player)
				end
				if phase == Enums.MatchPhase.Ended and hasShownMatchHud then
					lockMatchInput()
				end
				hideKickoffUi()
				if hud ~= nil then
					hud.hideBossCallout()
				end
				if phase == Enums.MatchPhase.Ended and hasShownMatchHud then
					beginMatchResultSequence(player)
				end
			end
		end)
		matchState:GetAttributeChangedSignal("MatchResultPhase"):Connect(function()
			local phase = matchState:GetAttribute("MatchResultPhase")
			if phase == "Result" then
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
		local function syncBossCallout()
			local token = matchState:GetAttribute("BossCalloutToken")
			if hud == nil then
				return
			end
			if typeof(token) == "number" and token > 0 then
				hud.playBossCallout(function(): number
					local startedAt = matchState:GetAttribute("BossCalloutStart")
					if typeof(startedAt) ~= "number" or startedAt <= 0 then
						return 0
					end
					local paused = matchState:GetAttribute("BossCalloutPaused")
					local pauseBegan = matchState:GetAttribute("BossCalloutPauseBegan")
					return BossRules.elapsedSeconds(
						Workspace:GetServerTimeNow(),
						startedAt,
						if typeof(paused) == "number" then paused else 0,
						if typeof(pauseBegan) == "number" then pauseBegan else 0
					)
				end)
			else
				hud.hideBossCallout()
			end
		end
		matchState:GetAttributeChangedSignal("BossCalloutToken"):Connect(syncBossCallout)
		syncBossCallout()
		matchState:GetAttributeChangedSignal("MatchEndUnix"):Connect(function()
			lastDisplayedSecond = nil
			refreshTimer()
		end)
	end)

	RunService.Heartbeat:Connect(function()
		refreshTimer()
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

local SUMMON_PRESS_LOCK_SECONDS = 0.1
local slotPressLockedUntil: { [number]: number } = {}

function UIController.noteSummonPressed(slotIndex: number)
	slotPressLockedUntil[slotIndex] = os.clock() + SUMMON_PRESS_LOCK_SECONDS
	local currentHud = hud
	if currentHud ~= nil then
		currentHud.playSummonPress(slotIndex)
	end
end

function UIController.pressCard(index: number, input: InputObject)
	local lockedUntil = slotPressLockedUntil[index]
	if lockedUntil ~= nil and os.clock() < lockedUntil then
		return
	end

	local LoadingInputLock = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("LoadingInputLock"))
	if LoadingInputLock.isLocked() then
		return
	end
	local settings = Controllers:FindFirstChild("SettingsController")
	if settings ~= nil and settings:IsA("ModuleScript") and require(settings).isModalOpen() then
		return
	end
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
