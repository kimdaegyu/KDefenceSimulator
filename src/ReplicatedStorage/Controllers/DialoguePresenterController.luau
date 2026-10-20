--!strict
--[[
	DialoguePresenterController (Client)
	역할: LobbyReady / StageReady / RewardPresented 시점에 서버가 고른 대사를 재생합니다.
	      이동과 전투 시작을 막지 않고, 장소를 벗어나면 말풍선을 닫습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local DialogueData = require(Shared:WaitForChild("DialogueData"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local DialogueUIController = require(Controllers:WaitForChild("DialogueUIController"))
local LobbyArrivalController = require(Controllers:WaitForChild("LobbyArrivalController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local REMOTE_FOLDER_NAME = "DialogueRemotes"
local REQUEST_REMOTE_NAME = "RequestDialogue"
local PLAY_REMOTE_NAME = "PlayDialogue"
local CONFIRM_REMOTE_NAME = "ConfirmDialogue"
local MATCH_STATE_NAME = "MatchState"

export type PlaceName = "Lobby" | "Game"

local DialoguePresenterController = {}

local isInitialized = false
local placeName: PlaceName = "Lobby"
local requestToken = 0
local expectingToken = 0
local requestRemote: RemoteEvent? = nil
local confirmRemote: RemoteEvent? = nil
local lastStageKey = ""
local lastRewardKey = ""
local queuedGate: string? = nil
local playbackActive = false
local holdForFirstGate = false
local gateSettled = false
local idleListeners: { () -> () } = {}
local startedListeners: { () -> () } = {}

local function finishPlayback(token: number)
	if token ~= requestToken or not playbackActive then
		return
	end
	playbackActive = false
	gateSettled = true
	local listeners = table.clone(idleListeners)
	for _, listener in listeners do
		task.spawn(listener)
	end
end

function DialoguePresenterController.isPlaybackActive(): boolean
	return playbackActive or holdForFirstGate
end

function DialoguePresenterController.isGateSettled(): boolean
	return gateSettled
end

function DialoguePresenterController.onIdle(listener: () -> ())
	table.insert(idleListeners, listener)
end

function DialoguePresenterController.onStarted(listener: () -> ())
	table.insert(startedListeners, listener)
end

local function stageKey(): string?
	local matchState = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if matchState == nil then
		return nil
	end
	local areaId = matchState:GetAttribute("AreaId")
	local stage = matchState:GetAttribute("Stage")
	if typeof(areaId) ~= "number" or typeof(stage) ~= "number" or areaId <= 0 or stage <= 0 then
		return nil
	end
	return `{math.floor(areaId)}:{math.floor(stage)}`
end

local function cancelPlayback()
	requestToken += 1
	expectingToken = 0
	queuedGate = nil
	playbackActive = false
	DialogueUIController.dismiss()
end

local function request(gate: string)
	local remote = requestRemote
	if remote == nil then
		queuedGate = gate
		return
	end
	queuedGate = nil
	requestToken += 1
	expectingToken = requestToken
	local token = requestToken
	holdForFirstGate = false
	playbackActive = true
	DialogueUIController.dismiss()
	remote:FireServer(gate)
	task.delay(25, function()
		if expectingToken == token then
			expectingToken = 0
			finishPlayback(token)
		end
	end)
end

local function onPlay(payload: unknown)
	local token = expectingToken
	if token == 0 or token ~= requestToken then
		return
	end
	expectingToken = 0
	if typeof(payload) ~= "table" then
		finishPlayback(token)
		return
	end
	local record = payload :: { [string]: any }
	local groupId = record.GroupId
	local allowSkip = record.AllowSkip
	local startDelay = record.StartDelaySec
	local displayMode = record.DisplayMode
	if typeof(groupId) ~= "number" or groupId <= 0 or typeof(allowSkip) ~= "boolean" then
		finishPlayback(token)
		return
	end
	if typeof(startDelay) ~= "number" or startDelay < 0 then
		startDelay = 0
	end
	if typeof(displayMode) ~= "string" then
		displayMode = "Dialogue"
	end
	local lines = DialogueData.getLines(groupId)
	if #lines == 0 then
		finishPlayback(token)
		return
	end
	task.delay(math.min(startDelay, 30), function()
		if token ~= requestToken then
			return
		end
		if #lines == 0 then
			finishPlayback(token)
			return
		end
		DialogueUIController.show(lines, {
			AllowSkip = allowSkip,
			DisplayMode = displayMode,
			OnStarted = function()
				local confirm = confirmRemote
				if confirm ~= nil then
					confirm:FireServer(groupId)
				end
				local listeners = table.clone(startedListeners)
				for _, listener in listeners do
					task.spawn(listener)
				end
			end,
			OnClosed = function()
				finishPlayback(token)
			end,
		})
	end)
end

local function bindRemotes()
	local folder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 30)
	if folder == nil then
		warn("[DialoguePresenterController] DialogueRemotes 를 찾지 못했습니다.")
		return
	end
	local requestEvent = folder:WaitForChild(REQUEST_REMOTE_NAME, 10)
	local playEvent = folder:WaitForChild(PLAY_REMOTE_NAME, 10)
	local confirmEvent = folder:WaitForChild(CONFIRM_REMOTE_NAME, 10)
	if requestEvent ~= nil and requestEvent:IsA("RemoteEvent") then
		requestRemote = requestEvent
	end
	if playEvent ~= nil and playEvent:IsA("RemoteEvent") then
		playEvent.OnClientEvent:Connect(onPlay)
	end
	if confirmEvent ~= nil and confirmEvent:IsA("RemoteEvent") then
		confirmRemote = confirmEvent
	end
	local gate = queuedGate
	if gate ~= nil and requestRemote ~= nil then
		queuedGate = nil
		request(gate)
	end
end

local function waitUntil(predicate: () -> boolean, timeoutSeconds: number): boolean
	local deadline = os.clock() + timeoutSeconds
	while not predicate() and os.clock() < deadline do
		task.wait(0.05)
	end
	return predicate()
end

local function runLobby()
	bindRemotes()
	PlayerDataController.waitFor(20)

	local player = Players.LocalPlayer
	local character = player.Character
	if character == nil then
		local appeared = false
		local connection = player.CharacterAdded:Connect(function(spawned)
			character = spawned
			appeared = true
		end)
		waitUntil(function()
			return appeared or player.Character ~= nil
		end, 15)
		connection:Disconnect()
		character = player.Character
	end
	if character ~= nil then
		character:WaitForChild("HumanoidRootPart", 15)
	end

	waitUntil(function()
		return GuiController.isMainDeckContentReady()
	end, 15)

	local cameraReady = false
	LobbyArrivalController.onReady(function()
		cameraReady = true
	end)
	waitUntil(function()
		return cameraReady
	end, 8)

	if requestRemote == nil then
		holdForFirstGate = false
		gateSettled = true
		local listeners = table.clone(idleListeners)
		for _, listener in listeners do
			task.spawn(listener)
		end
		return
	end
	request("LobbyReady")
end

function DialoguePresenterController.dismissPlayback()
	lastStageKey = ""
	cancelPlayback()
end

function DialoguePresenterController.notifyStageReady()
	if not isInitialized or placeName ~= "Game" then
		return
	end
	local key = stageKey()
	if key == nil or key == lastStageKey then
		return
	end
	lastStageKey = key
	request("StageReady")
end

function DialoguePresenterController.notifyRewardPresented()
	if not isInitialized or placeName ~= "Game" then
		return
	end
	local key = stageKey()
	if key == nil then
		return
	end
	local rewardKey = `reward:{key}`
	if rewardKey == lastRewardKey then
		return
	end
	lastRewardKey = rewardKey
	request("RewardPresented")
end

function DialoguePresenterController.init(options: { Place: PlaceName })
	if isInitialized then
		return
	end
	isInitialized = true
	placeName = options.Place

	if placeName == "Lobby" then
		holdForFirstGate = true
		task.spawn(runLobby)
		return
	end

	task.spawn(bindRemotes)
end

return DialoguePresenterController
