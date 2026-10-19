--!strict
--[[
	TutorialPresenterController (Client)
	역할: 서버가 고른 튜토리얼을 기존 대화창의 안내 모드로 표시합니다.
	      이동과 전투를 막지 않고, 안내를 닫아도 행동을 강제하지 않습니다.
	      키보드 힌트는 마지막 입력이 키보드일 때만 대화창이 보여 줍니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Data = Shared:WaitForChild("Data")
local Util = Shared:WaitForChild("Util")

local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PresentationSlot = require(Shared:WaitForChild("PresentationSlot"))
local TutorialData = require(Shared:WaitForChild("TutorialData"))
local TutorialRules = require(Shared:WaitForChild("TutorialRules"))
local AuraPowerUtil = require(Util:WaitForChild("AuraPowerUtil"))
local TowerTierUtil = require(Util:WaitForChild("TowerTierUtil"))
local EnergyUpgradeData = require(Data:WaitForChild("EnergyUpgradeData"))
local DialoguePresenterController = require(Controllers:WaitForChild("DialoguePresenterController"))
local DialogueUIController = require(Controllers:WaitForChild("DialogueUIController"))
local GachaSummonUIController = require(Controllers:WaitForChild("GachaSummonUIController"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local LeftMenuUIController = require(Controllers:WaitForChild("LeftMenuUIController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

type PlaceName = "Lobby" | "Game"
type PlayerData = PlayerDataSchema.PlayerData

type Offer = {
	Token: number,
	GroupId: number,
	TutorialKey: string,
	StartDelaySec: number,
	MaxVisibleSec: number,
	MinVisibleSec: number,
}

local REMOTE_FOLDER_NAME = "TutorialRemotes"
local REQUEST_REMOTE_NAME = "RequestTutorial"
local CONFIRM_REMOTE_NAME = "ConfirmTutorial"
local MATCH_STATE_NAME = "MatchState"

local TutorialPresenterController = {}

local placeName: PlaceName = "Lobby"
local isInitialized = false
local generation = 0
local requestLock = false
local evaluateQueued = false
local scheduled = false
local scheduleAgain = false
local pending: Offer? = nil
local shownAt = 0
local requestRemote: RemoteFunction? = nil
local confirmRemote: RemoteEvent? = nil
local highlightFrame: Frame? = nil
local highlightConnection: RBXScriptConnection? = nil

local function isShown(guiObject: GuiObject): boolean
	if not guiObject.Visible then
		return false
	end
	local current: Instance? = guiObject
	while current ~= nil do
		if current:IsA("ScreenGui") then
			return current.Enabled
		end
		if current:IsA("GuiObject") and not current.Visible then
			return false
		end
		current = current.Parent
	end
	return false
end

local function playerGui(): PlayerGui?
	local player = Players.LocalPlayer
	if player == nil then
		return nil
	end
	local gui = player:FindFirstChild("PlayerGui")
	if gui ~= nil and gui:IsA("PlayerGui") then
		return gui
	end
	return nil
end

local function findShown(name: string, className: string): GuiObject?
	local gui = playerGui()
	if gui == nil then
		return nil
	end
	for _, descendant in gui:GetDescendants() do
		if descendant.Name == name and descendant:IsA(className) and descendant:IsA("GuiObject") and isShown(descendant) then
			return descendant
		end
	end
	return nil
end

local function firstAffordableCard(): GuiObject?
	local gui = playerGui()
	if gui == nil then
		return nil
	end
	for index = 1, 4 do
		for _, descendant in gui:GetDescendants() do
			if descendant.Name == `Card_{index}` and descendant:IsA("GuiButton") and descendant.Active and isShown(descendant) then
				return descendant
			end
		end
	end
	return nil
end

local function energyButtonReady(): boolean
	local button = findShown("EnergyUpgradeButton", "GuiButton")
	if button == nil then
		return false
	end
	local player = Players.LocalPlayer
	if player == nil then
		return false
	end
	local level = player:GetAttribute("EnergyUpgradeLevel")
	local energy = player:GetAttribute("CurrentEnergy")
	if typeof(level) ~= "number" or typeof(energy) ~= "number" then
		return false
	end
	local offer = EnergyUpgradeData.getOffer(level)
	return offer ~= nil and energy >= offer.Cost
end

local function auraTarget(): GuiObject?
	local option = findShown("DamageReduction", "ImageButton")
	if option ~= nil then
		return option
	end
	local gui = playerGui()
	if gui == nil then
		return nil
	end
	for _, descendant in gui:GetDescendants() do
		if descendant.Name == "Aura" and descendant:IsA("Frame") and isShown(descendant) then
			local button = descendant:FindFirstChildWhichIsA("ImageButton")
			if button ~= nil and isShown(button) then
				return button
			end
		end
	end
	return nil
end

local function summonTarget(): GuiObject?
	local pull = GachaSummonUIController.getPullOnceButton()
	if pull ~= nil and isShown(pull) then
		return pull
	end
	local menu = LeftMenuUIController.getSummonButton()
	if menu ~= nil and isShown(menu) then
		return menu
	end
	return nil
end

local function resolveTarget(highlight: string): GuiObject?
	if highlight == "None" then
		return nil
	end
	if highlight == "AffordableUnitCard" then
		return firstAffordableCard()
	end
	if highlight == "EnergyUpgradeButton" then
		return findShown("EnergyUpgradeButton", "GuiButton")
	end
	if highlight == "AuraSelector" then
		return auraTarget()
	end
	if highlight == "LobbySummonButton" then
		return summonTarget()
	end
	return nil
end

local function matchAttribute(name: string): any
	local state = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if state == nil then
		return nil
	end
	return state:GetAttribute(name)
end

local function inputLocked(): boolean
	if placeName ~= "Game" then
		return false
	end
	local UIController = require(Controllers:WaitForChild("UIController"))
	return UIController.isMatchInputLocked()
end

local function stageReady(): boolean
	if placeName ~= "Game" then
		return false
	end
	local phase = matchAttribute("MatchPhase")
	if phase ~= Enums.MatchPhase.Preparation and phase ~= Enums.MatchPhase.Playing then
		return false
	end
	return not inputLocked()
end

local function lobbyReady(): boolean
	if placeName ~= "Lobby" then
		return false
	end
	if PlayerDataController.get() == nil then
		return false
	end
	local player = Players.LocalPlayer
	local character = if player ~= nil then player.Character else nil
	if character == nil or character:FindFirstChild("HumanoidRootPart") == nil then
		return false
	end
	-- 메인 덱 준비 신호가 늦어도, 첫 대화가 끝난 로비에서는 안내를 막지 않습니다.
	return GuiController.isMainDeckContentReady() or DialoguePresenterController.isGateSettled()
end

local function buildContext(activeKey: string?): TutorialRules.SelectContext
	local data = PlayerDataController.get()
	local phase = matchAttribute("MatchPhase")
	local areaId = matchAttribute("AreaId")
	local stage = matchAttribute("Stage")
	local rewardsOpen = phase == Enums.MatchPhase.Ended or GachaSummonUIController.isPresentationBusy()
	return {
		Place = placeName,
		Records = TutorialRules.recordsFromData(data),
		ActiveTutorialKey = activeKey,
		LobbyReady = lobbyReady(),
		StageReady = stageReady(),
		RelevantUiReady = auraTarget() ~= nil and phase ~= Enums.MatchPhase.Ended,
		InputUnlocked = not inputLocked(),
		HasAffordableCard = firstAffordableCard() ~= nil,
		EnergyUpgradeReady = energyButtonReady(),
		SummonEntryReady = summonTarget() ~= nil,
		GachaBusy = rewardsOpen,
		MatchAreaId = if typeof(areaId) == "number" then areaId else 0,
		MatchStage = if typeof(stage) == "number" then stage else 0,
		TowerTier = if data ~= nil then TowerTierUtil.getTowerTier(data) else 1,
		DamageReductionAvailable = data ~= nil
			and AuraPowerUtil.isAuraTypeAvailable(data.Account.AuraPower, Enums.AuraType.DamageReduction),
		NormalTicketCount = if data ~= nil then data.Items.NormalSummonTicket else 0,
	}
end

local function readOffer(value: any): Offer?
	if typeof(value) ~= "table" then
		return nil
	end
	local token = value.Token
	local groupId = value.GroupId
	local tutorialKey = value.TutorialKey
	local startDelay = value.StartDelaySec
	local maxVisible = value.MaxVisibleSec
	local minVisible = value.MinVisibleSec
	if typeof(token) ~= "number"
		or typeof(groupId) ~= "number"
		or typeof(tutorialKey) ~= "string"
		or typeof(startDelay) ~= "number"
		or typeof(maxVisible) ~= "number"
		or typeof(minVisible) ~= "number"
	then
		return nil
	end
	local group = TutorialData.getGroup(groupId)
	if group == nil or group.TutorialKey ~= tutorialKey then
		return nil
	end
	return {
		Token = token,
		GroupId = groupId,
		TutorialKey = tutorialKey,
		StartDelaySec = math.max(0, startDelay),
		MaxVisibleSec = math.max(0, maxVisible),
		MinVisibleSec = math.max(0, minVisible),
	}
end

local function uiReport(): { [string]: boolean }
	local context = buildContext(nil)
	return {
		LobbyReady = context.LobbyReady,
		StageReady = context.StageReady,
		RelevantUiReady = context.RelevantUiReady,
		InputUnlocked = context.InputUnlocked,
		HasAffordableCard = context.HasAffordableCard,
		EnergyButtonReady = context.EnergyUpgradeReady,
		SummonEntryReady = context.SummonEntryReady,
		GachaBusy = context.GachaBusy,
	}
end

local function clearHighlight()
	if highlightConnection ~= nil then
		highlightConnection:Disconnect()
		highlightConnection = nil
	end
	if highlightFrame ~= nil then
		highlightFrame.Visible = false
	end
end

local function ensureHighlight(): Frame?
	if highlightFrame ~= nil then
		return highlightFrame
	end
	local guiParent = playerGui()
	if guiParent == nil then
		return nil
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "TutorialHighlightGui"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.DisplayOrder = 39
	gui.Enabled = true
	gui.Parent = guiParent
	local frame = Instance.new("Frame")
	frame.Name = "Highlight"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Active = false
	frame.Visible = false
	frame.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(126, 232, 196)
	stroke.Thickness = 3
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = frame
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = frame
	highlightFrame = frame
	return frame
end

local function follow(target: GuiObject)
	clearHighlight()
	local frame = ensureHighlight()
	if frame == nil then
		return
	end
	highlightConnection = RunService.RenderStepped:Connect(function()
		if target.Parent == nil or not isShown(target) then
			frame.Visible = false
			return
		end
		frame.Visible = true
		frame.Position = UDim2.fromOffset(target.AbsolutePosition.X, target.AbsolutePosition.Y)
		frame.Size = UDim2.fromOffset(target.AbsoluteSize.X, target.AbsoluteSize.Y)
	end)
end

local function confirm(offer: Offer, reason: string)
	local remote = confirmRemote
	if remote == nil then
		return
	end
	remote:FireServer({
		Token = offer.Token,
		GroupId = offer.GroupId,
		Reason = reason,
	})
end

local function invokeOffer(): Offer?
	local remote = requestRemote
	if remote == nil then
		return nil
	end
	while requestLock do
		task.wait()
	end
	requestLock = true
	local ok, result = pcall(function()
		return remote:InvokeServer(uiReport())
	end)
	requestLock = false
	if not ok then
		warn(`[TutorialPresenterController] 안내 요청에 실패했습니다: {result}`)
		return nil
	end
	return readOffer(result)
end

local function stopPresentation()
	generation += 1
	pending = nil
	shownAt = 0
	clearHighlight()
	DialogueUIController.dismissGuide()
end

local dialogueSeenOnScreen = false
local emptyOfferWarned = false

local function dialogueBlocking(): boolean
	if DialogueUIController.isShowing() then
		dialogueSeenOnScreen = true
		return true
	end
	-- 대화창이 한 번 열렸다가 닫히면, 재생 플래그가 남아 있어도 안내를 막지 않습니다.
	if dialogueSeenOnScreen then
		return false
	end
	return DialoguePresenterController.isPlaybackActive()
end

local function stillEligible(offer: Offer): boolean
	local group = TutorialData.getGroup(offer.GroupId)
	if group == nil then
		return false
	end
	local activeKey = if DialogueUIController.isGuideShowing() then offer.TutorialKey else nil
	return TutorialRules.isEligible(group, buildContext(activeKey))
end

local schedule: () -> ()

local function begin(offer: Offer)
	generation += 1
	local gen = generation
	pending = offer
	shownAt = 0
	task.spawn(function()
		local delaySec = offer.StartDelaySec
		local elapsed = 0
		local showFailures = 0
		while gen == generation do
			if not stillEligible(offer) or dialogueBlocking() then
				if dialogueBlocking() or not PresentationSlot.isTutorialReady() then
					elapsed = 0
					task.wait(0.1)
					continue
				end
				confirm(offer, "Cancelled")
				if gen == generation then
					stopPresentation()
				end
				schedule()
				return
			end
			if not PresentationSlot.isTutorialReady() then
				elapsed = 0
				task.wait(0.1)
				continue
			end
			if elapsed < delaySec then
				task.wait(0.1)
				elapsed += 0.1
				continue
			end

			local fresh = invokeOffer()
			if gen ~= generation then
				return
			end
			if fresh == nil or fresh.Token ~= offer.Token then
				if gen == generation then
					stopPresentation()
				end
				if fresh ~= nil then
					begin(fresh)
				else
					schedule()
				end
				return
			end

			local group = TutorialData.getGroup(offer.GroupId)
			local line = if group ~= nil then TutorialData.getPrimaryLine(group.Id) else nil
			if group == nil or line == nil then
				confirm(offer, "Cancelled")
				stopPresentation()
				return
			end
			local target = if group.HighlightTarget == "None" then nil else resolveTarget(group.HighlightTarget)
			if group.HighlightTarget ~= "None" and target == nil then
				confirm(offer, "Cancelled")
				stopPresentation()
				schedule()
				return
			end

			local opened = DialogueUIController.showGuide({
				TextKey = line.TextKey,
				KeyboardHintKey = line.KeyboardHintKey,
				IconKey = group.IconKey,
				AllowDismiss = group.AllowDismiss,
				OnClose = function()
					if gen ~= generation then
						return
					end
					confirm(offer, "Dismissed")
					stopPresentation()
					schedule()
				end,
				OnShown = function()
					shownAt = os.clock()
					confirm(offer, "Shown")
				end,
			})
			if gen ~= generation then
				return
			end
			if not opened then
				showFailures += 1
				if showFailures >= 8 then
					confirm(offer, "Cancelled")
					stopPresentation()
					schedule()
					return
				end
				task.wait(0.4)
				continue
			end
			if target ~= nil then
				follow(target)
			end

			local visible = 0
			while gen == generation and DialogueUIController.isGuideShowing() do
				local phase = matchAttribute("MatchPhase")
				local covered = GachaSummonUIController.isPresentationBusy() or phase == Enums.MatchPhase.Ended
				if covered then
					confirm(offer, "Interrupted")
					if gen == generation then
						stopPresentation()
					end
					schedule()
					return
				end

				local data = PlayerDataController.get()
				local record = PlayerDataSchema.getTutorialRecord(data, offer.TutorialKey)
				if record.ActionDone or record.Seen then
					if gen == generation then
						stopPresentation()
					end
					schedule()
					return
				end

				if group.HighlightTarget ~= "None" then
					local nextTarget = resolveTarget(group.HighlightTarget)
					if nextTarget == nil then
						clearHighlight()
						target = nil
					elseif nextTarget ~= target then
						target = nextTarget
						follow(nextTarget)
					end
				end
				task.wait(0.1)
				visible += 0.1
				if visible >= group.MaxVisibleSec then
					confirm(offer, "Timeout")
					if gen == generation then
						stopPresentation()
					end
					schedule()
					return
				end
			end
			return
		end
	end)
end

local function evaluate()
	if requestRemote == nil then
		evaluateQueued = true
		return
	end
	task.spawn(function()
		local fresh = invokeOffer()
		if fresh == nil then
			if dialogueSeenOnScreen and not emptyOfferWarned then
				emptyOfferWarned = true
				local data = PlayerDataController.get()
				local record = PlayerDataSchema.getTutorialRecord(data, "FirstArea")
				warn(`[TutorialPresenter] 첫 지역 안내 후보가 없습니다. Seen={record.Seen} ActionDone={record.ActionDone} LobbyReady={lobbyReady()}`)
			end
			if pending ~= nil and not DialogueUIController.isGuideShowing() and not dialogueBlocking() then
				stopPresentation()
			end
			return
		end
		if pending ~= nil and pending.Token == fresh.Token then
			return
		end
		if pending ~= nil then
			stopPresentation()
		end
		begin(fresh)
	end)
end

schedule = function()
	if scheduled then
		scheduleAgain = true
		return
	end
	scheduled = true
	task.delay(0.25, function()
		scheduled = false
		evaluate()
		if scheduleAgain then
			scheduleAgain = false
			schedule()
		end
	end)
end

local function bindSignals()
	PlayerDataController.onChanged(function(_data: PlayerData)
		schedule()
	end)
	GuiController.onChanged(function()
		schedule()
	end)

	local player = Players.LocalPlayer
	if player ~= nil then
		player.CharacterAdded:Connect(function()
			schedule()
		end)
		player:GetAttributeChangedSignal("CurrentEnergy"):Connect(schedule)
		player:GetAttributeChangedSignal("EnergyUpgradeLevel"):Connect(schedule)
	end

	task.spawn(function()
		local state = ReplicatedStorage:WaitForChild(MATCH_STATE_NAME, 15)
		if state == nil then
			return
		end
		state:GetAttributeChangedSignal("MatchPhase"):Connect(schedule)
		state:GetAttributeChangedSignal("IsMatchActive"):Connect(schedule)
		state:GetAttributeChangedSignal("AreaId"):Connect(schedule)
		state:GetAttributeChangedSignal("Stage"):Connect(schedule)
		schedule()
	end)
end

function TutorialPresenterController.init(options: { Place: PlaceName })
	if isInitialized then
		return
	end
	isInitialized = true
	placeName = options.Place

	DialoguePresenterController.onIdle(function()
		schedule()
	end)

	PresentationSlot.onLost("Tutorial", function()
		local offer = pending
		if offer == nil then
			return
		end
		confirm(offer, if shownAt > 0 then "Interrupted" else "Cancelled")
		stopPresentation()
		schedule()
	end)

	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 20)
		if folder == nil then
			warn("[TutorialPresenterController] TutorialRemotes 를 찾지 못했습니다.")
			return
		end
		local request = folder:WaitForChild(REQUEST_REMOTE_NAME, 10)
		local confirmEvent = folder:WaitForChild(CONFIRM_REMOTE_NAME, 10)
		if request == nil or not request:IsA("RemoteFunction") or confirmEvent == nil or not confirmEvent:IsA("RemoteEvent") then
			warn("[TutorialPresenterController] 튜토리얼 Remote 가 없습니다.")
			return
		end
		requestRemote = request
		confirmRemote = confirmEvent
		bindSignals()
		evaluateQueued = false
		schedule()
		for _, seconds in { 1, 3, 8, 15 } do
			task.delay(seconds, schedule)
		end
	end)
end

return TutorialPresenterController
