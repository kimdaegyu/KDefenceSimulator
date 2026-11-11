--!strict
--[[
	LoadingSessionController (Client)
	역할: 로비 최초 접속, 인게임 준비, 장소 이동 중 로딩 화면을 한 세션으로 잇습니다.
	Game Place 리소스는 로비 최초 접속에서 받지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Constants = require(Shared:WaitForChild("Constants"))
local LoadingArt = require(Shared:WaitForChild("LoadingArt"))
local LoadingDiagnostics = require(Shared:WaitForChild("LoadingDiagnostics"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local DeckRules = require(Shared:WaitForChild("Util"):WaitForChild("DeckRules"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local LoadingContentController = require(Controllers:WaitForChild("LoadingContentController"))
local LoadingPresenter = require(Controllers:WaitForChild("LoadingPresenter"))

local LOADING_STATE_NAME = "LoadingState"
local CLIENT_READY_REMOTE_NAME = "ClientReady"
local UNIT_PRELOAD_FOLDER = "UnitModelPreload"

local LoadingSessionController = {}

local generation = 0
local travelInProgress = false
local clientSystemsReady = false
local lobbyHudReady = false
local restoreTravel: (() -> ())? = nil

local function context(extra: { [string]: any }?): { [string]: any }
	local fields: { [string]: any } = {
		PlaceId = game.PlaceId,
		JobId = game.JobId,
		Build = game.PlaceVersion,
	}
	if extra ~= nil then
		for key, value in extra do
			fields[key] = value
		end
	end
	return fields
end

local function log(phase: string, extra: { [string]: any }?)
	local fields = context(extra)
	fields.Phase = phase
	LoadingDiagnostics.record("client", fields)
end

local function loadingState(): Folder?
	local folder = ReplicatedStorage:FindFirstChild(LOADING_STATE_NAME)
	if folder ~= nil and folder:IsA("Folder") then
		return folder
	end
	return nil
end

local function failureOf(state: Folder): (string?, string?)
	local code = state:GetAttribute("FailureCode")
	if typeof(code) ~= "string" or code == "" then
		return nil, nil
	end
	local message = state:GetAttribute("FailureMessage")
	return code, if typeof(message) == "string" then message else ""
end

local function waitForAttribute(state: Folder, name: string, deadline: number, token: number): boolean
	while generation == token and os.clock() < deadline do
		if state:GetAttribute(name) == true then
			return true
		end
		local code = failureOf(state)
		if code ~= nil then
			return false
		end
		task.wait(0.05)
	end
	return state:GetAttribute(name) == true and generation == token
end

local function parseUnitIds(text: string): { number }
	local ids: { number } = {}
	local seen: { [number]: boolean } = {}
	for token in string.gmatch(text, "[^,]+") do
		local value = tonumber(token)
		if value ~= nil then
			LoadingPolicy.addUnique(ids, seen, math.floor(value))
		end
	end
	return ids
end

local function presentNames(): { [string]: boolean }
	local names: { [string]: boolean } = {}
	local folder = ReplicatedStorage:FindFirstChild(UNIT_PRELOAD_FOLDER)
	if folder == nil then
		return names
	end
	for _, child in folder:GetChildren() do
		if child:IsA("Model") then
			names[child.Name] = true
		end
	end
	return names
end

local function showFailure(
	token: number,
	code: string,
	message: string,
	retry: (() -> ())?,
	canReturnLobby: boolean
)
	if generation ~= token then
		return
	end
	local required, equipped = DeckRules.readEntryBlock(if code == "LD-DECK" then message else "")
	if code == "LD-DECK" and required ~= nil and equipped ~= nil then
		log("Failed", {
			Result = code,
			Detail = message,
		})
		LoadingPresenter.dismiss()
		local DeckEntryPrompt = require(Controllers:WaitForChild("DeckEntryPrompt"))
		DeckEntryPrompt.show(required, equipped, function()
			LoadingSessionController.requestReturnToLobby()
		end)
		return
	end
	log("Failed", {
		Result = code,
		Detail = message,
	})
	LoadingPresenter.fail(code, message, {
		CanRetry = retry ~= nil,
		CanReturnLobby = canReturnLobby,
		OnRetry = retry,
		OnReturnLobby = if canReturnLobby
			then function()
				LoadingSessionController.requestReturnToLobby()
			end
			else nil,
	})
end

local function runLobby(token: number)
	local started = os.clock()
	log("LobbyPreparing", { Elapsed = 0 })
	local dataDeadline = os.clock() + Constants.Loading.LobbyDataTimeoutSeconds
	PlayerDataController.refetch()
	local data = PlayerDataController.waitFor(math.max(0.1, dataDeadline - os.clock()))
	if generation ~= token then
		return
	end
	if data == nil then
		showFailure(token, "LD-DATA", "유저 데이터를 불러오지 못했습니다.", function()
			LoadingSessionController.beginLobby()
		end, false)
		return
	end
	log("PlayerDataReady", { Elapsed = os.clock() - started, Result = "ok" })

	local hudDeadline = os.clock() + Constants.Loading.LobbyHudTimeoutSeconds
	while generation == token and not lobbyHudReady and os.clock() < hudDeadline do
		task.wait(0.05)
	end
	if generation ~= token then
		return
	end
	if not lobbyHudReady then
		showFailure(token, "LD-HUD", "로비 화면을 준비하지 못했습니다.", function()
			LoadingSessionController.beginLobby()
		end, false)
		return
	end
	log("LobbyReady", { Elapsed = os.clock() - started, Result = "ok" })
	LoadingPresenter.fadeOut()
end

local function fireReady(state: Folder, attempt: number)
	local remote = state:FindFirstChild(CLIENT_READY_REMOTE_NAME)
	if remote == nil or not remote:IsA("RemoteEvent") then
		remote = state:WaitForChild(CLIENT_READY_REMOTE_NAME, 5)
	end
	if remote == nil or not remote:IsA("RemoteEvent") then
		return false
	end
	local entryId = state:GetAttribute("EntryId")
	if typeof(entryId) ~= "string" or entryId == "" then
		return false
	end
	remote:FireServer(entryId, attempt)
	return true
end

local function runGame(token: number)
	local started = os.clock()
	LoadingPresenter.setPhase(LoadingPolicy.Phase.PreparingArea)
	log("PreparingArea", { Elapsed = 0 })

	local dataBudget = Constants.Loading.ServerDataTimeoutSeconds
	local state = ReplicatedStorage:WaitForChild(LOADING_STATE_NAME, dataBudget)
	if generation ~= token then
		return
	end
	if state == nil or not state:IsA("Folder") then
		showFailure(token, "LD-DATA", "유저 데이터를 불러오지 못했습니다.", nil, true)
		return
	end

	local entryId = state:GetAttribute("EntryId")
	local requestedAreaId = state:GetAttribute("RequestedAreaId")
	local requestedStage = state:GetAttribute("RequestedStage")
	log("Entry", {
		EntryId = if typeof(entryId) == "string" then entryId else "",
		RequestedAreaId = if typeof(requestedAreaId) == "number" then requestedAreaId else 0,
		RequestedStage = if typeof(requestedStage) == "number" then requestedStage else 0,
		Elapsed = os.clock() - started,
	})

	-- 입장 폴더가 생긴 뒤의 데이터 대기 한 번입니다. 서버의 문서 열기 한도와 같습니다.
	local dataDeadline = os.clock() + dataBudget
	if not waitForAttribute(state, "ServerDataReady", dataDeadline, token) then
		if generation ~= token then
			return
		end
		local code, message = failureOf(state)
		showFailure(token, code or "LD-DATA", message or "유저 데이터를 불러오지 못했습니다.", function()
			LoadingSessionController.beginGame()
		end, true)
		return
	end

	local areaDeadline = os.clock() + Constants.Loading.ServerAreaTimeoutSeconds
	if not waitForAttribute(state, "ServerAreaReady", areaDeadline, token) then
		if generation ~= token then
			return
		end
		local code, message = failureOf(state)
		showFailure(token, code or "LD-AREA", message or "지역을 준비하지 못했습니다.", nil, true)
		return
	end
	log("ServerAreaReady", { Elapsed = os.clock() - started, Result = "ok" })

	LoadingPresenter.setPhase(LoadingPolicy.Phase.PreparingUnits)
	local unitDeadline = os.clock() + Constants.Loading.ReplicationTimeoutSeconds
	if not waitForAttribute(state, "UnitsReady", unitDeadline, token) then
		if generation ~= token then
			return
		end
		local code, message = failureOf(state)
		showFailure(token, code or "LD-REPL", message or "유닛을 준비하지 못했습니다.", nil, true)
		return
	end

	local requiredText = state:GetAttribute("RequiredUnitIds")
	local areaFolderName = state:GetAttribute("AreaFolderName")
	local requiredUnitIds = parseUnitIds(if typeof(requiredText) == "string" then requiredText else "")
	local areaName = if typeof(areaFolderName) == "string" then areaFolderName else ""
	local replicated = false
	local missing: { string } = {}
	local replicationDeadline = os.clock() + Constants.Loading.ReplicationTimeoutSeconds
	while generation == token and os.clock() < replicationDeadline do
		replicated, missing = LoadingPolicy.replicationReady(requiredUnitIds, presentNames())
		if replicated then
			break
		end
		local code = failureOf(state)
		if code ~= nil then
			break
		end
		task.wait(0.05)
	end
	if generation ~= token then
		return
	end
	if not replicated then
		log("ReplicationFailed", {
			Result = "LD-REPL",
			FailedAssetIds = missing,
		})
		showFailure(token, "LD-REPL", "필요한 유닛 모델이 도착하지 않았습니다.", function()
			LoadingSessionController.beginGame()
		end, true)
		return
	end
	log("ReplicationReady", {
		Elapsed = os.clock() - started,
		Result = "ok",
		ContentRequested = #requiredUnitIds,
	})

	if Workspace.StreamingEnabled then
		local player = Players.LocalPlayer
		local mapForStream = Workspace:FindFirstChild("Map")
		local core = if mapForStream ~= nil then mapForStream:FindFirstChild("GameplayCore") else nil
		local origin = if core ~= nil then core:FindFirstChild("MapOrigin") else nil
		if origin ~= nil and origin:IsA("BasePart") then
			pcall(function()
				player:RequestStreamAroundAsync(origin.Position, Constants.Loading.StreamingTimeoutSeconds)
			end)
		end
	end

	local map = Workspace:FindFirstChild("Map")
	local visuals = if map ~= nil then map:FindFirstChild("AreaVisuals") else nil
	local areaRoot = if visuals ~= nil and areaName ~= "" then visuals:FindFirstChild(areaName) else nil
	if areaRoot == nil then
		showFailure(token, "LD-REPL", "지역 장면이 도착하지 않았습니다.", function()
			LoadingSessionController.beginGame()
		end, true)
		return
	end

	local contentResult: LoadingPolicy.PreloadEvaluation? = nil
	local streamReady = true
	local streamingEnabled = false
	for attempt = 1, Constants.Loading.MaxContentAttempts do
		if generation ~= token or not LoadingPolicy.allowContentAttempt(attempt, Constants.Loading.MaxContentAttempts) then
			break
		end
		log("ContentAttempt", { Attempt = attempt, Elapsed = os.clock() - started })
		local loaded = LoadingContentController.load(requiredUnitIds, areaName, token)
		contentResult = loaded.Preload
		streamReady = loaded.StreamReady
		streamingEnabled = loaded.StreamingEnabled
		log("ContentResult", {
			Attempt = attempt,
			Result = if loaded.Preload.Ok then "ok" else loaded.Preload.Reason,
			ContentRequested = loaded.Preload.Requested,
			ContentSucceeded = loaded.Preload.Succeeded,
			ContentFailed = loaded.Preload.Failed,
			FailedAssetIds = loaded.Preload.FailedIds,
			Streaming = if streamingEnabled then tostring(streamReady) else "off",
		})
		if loaded.Preload.Ok then
			break
		end
	end

	if generation ~= token then
		return
	end
	if contentResult == nil or not contentResult.Ok then
		local reason = if contentResult ~= nil then contentResult.Reason else "LD-CONTENT"
		showFailure(token, reason, "전투에 필요한 리소스를 불러오지 못했습니다.", nil, true)
		return
	end

	LoadingPresenter.setPhase(LoadingPolicy.Phase.PreparingBattle)
	local systemsDeadline = os.clock() + Constants.Loading.ClientSystemsTimeoutSeconds
	while generation == token and os.clock() < systemsDeadline do
		if clientSystemsReady and Workspace.CurrentCamera ~= nil then
			break
		end
		task.wait(0.05)
	end
	if generation ~= token then
		return
	end
	if not clientSystemsReady or Workspace.CurrentCamera == nil then
		showFailure(token, "LD-HUD", "전투 화면과 입력을 준비하지 못했습니다.", function()
			LoadingSessionController.beginGame()
		end, true)
		return
	end
	log("ClientSystemsReady", { Elapsed = os.clock() - started, Result = "ok" })

	if not fireReady(state, 1) then
		showFailure(token, "LD-TIMEOUT", "준비 완료를 서버에 알리지 못했습니다.", function()
			LoadingSessionController.beginGame()
		end, true)
		return
	end
	log("ClientReadySent", {
		EntryId = if typeof(entryId) == "string" then entryId else "",
		Elapsed = os.clock() - started,
	})

	local approvalDeadline = os.clock() + Constants.Loading.OwnerReadyTimeoutSeconds
	while generation == token and os.clock() < approvalDeadline do
		if state:GetAttribute("Approved") == true then
			log("Approved", { Elapsed = os.clock() - started, Result = "ok" })
			LoadingPresenter.fadeOut()
			return
		end
		local code, message = failureOf(state)
		if code ~= nil then
			showFailure(token, code, message or "전투를 시작하지 못했습니다.", nil, true)
			return
		end
		task.wait(0.05)
	end
	if generation ~= token then
		return
	end
	showFailure(token, "LD-TIMEOUT", "전투 준비가 제한 시간 안에 끝나지 않았습니다.", nil, true)
end

function LoadingSessionController.beginLobby()
	generation += 1
	local token = generation
	travelInProgress = false
	local playerGui = Players.LocalPlayer:FindFirstChild("PlayerGui")
	lobbyHudReady = playerGui ~= nil and playerGui:GetAttribute("LobbyHudReady") == true
	LoadingContentController.cancel()
	LoadingPresenter.show(LoadingPolicy.Phase.LobbyPreparing)
	task.spawn(function()
		runLobby(token)
	end)
end

function LoadingSessionController.markLobbyHudReady()
	lobbyHudReady = true
	local playerGui = Players.LocalPlayer:FindFirstChild("PlayerGui")
	if playerGui ~= nil then
		playerGui:SetAttribute("LobbyHudReady", true)
	end
end

function LoadingSessionController.beginGame()
	generation += 1
	local token = generation
	travelInProgress = false
	local player = Players.LocalPlayer
	local rejectCode = player:GetAttribute("EntryRejectCode")
	if typeof(rejectCode) == "string" and rejectCode ~= "" then
		local rejectMessage = player:GetAttribute("EntryRejectMessage")
		showFailure(
			token,
			rejectCode,
			if typeof(rejectMessage) == "string" then rejectMessage else "이 전투에 입장할 수 없습니다.",
			nil,
			false
		)
		return
	end
	player:GetAttributeChangedSignal("EntryRejectCode"):Connect(function()
		local code = player:GetAttribute("EntryRejectCode")
		if typeof(code) ~= "string" or code == "" then
			return
		end
		local message = player:GetAttribute("EntryRejectMessage")
		local active = generation
		showFailure(
			active,
			code,
			if typeof(message) == "string" then message else "이 전투에 입장할 수 없습니다.",
			nil,
			false
		)
		if generation == active then
			generation += 1
		end
	end)
	clientSystemsReady = player:GetAttribute("ClientSystemsReady") == true
	LoadingContentController.cancel()
	LoadingPresenter.show(LoadingPolicy.Phase.PreparingArea)
	task.spawn(function()
		runGame(token)
	end)
end

function LoadingSessionController.markClientSystemsReady()
	clientSystemsReady = true
	Players.LocalPlayer:SetAttribute("ClientSystemsReady", true)
end

function LoadingSessionController.beginTravel(onRestore: () -> (), destination: string)
	if not LoadingPolicy.allowNewTravelRequest(travelInProgress) then
		return false
	end
	generation += 1
	travelInProgress = true
	restoreTravel = onRestore
	LoadingPresenter.show(LoadingPolicy.Phase.SavingProgress, LoadingArt.getBackgroundImageForPlace(destination))
	LoadingPresenter.prepareTeleportGui()
	log("SavingProgress")
	return true
end

function LoadingSessionController.markTraveling()
	if not travelInProgress then
		return
	end
	LoadingPresenter.setPhase(LoadingPolicy.Phase.Traveling)
	LoadingPresenter.prepareTeleportGui()
	log("Traveling")
end

function LoadingSessionController.cancelTravel()
	if not travelInProgress then
		return
	end
	travelInProgress = false
	local restore = restoreTravel
	restoreTravel = nil
	LoadingPresenter.dismiss()
	if restore ~= nil then
		restore()
	end
end

function LoadingSessionController.failTravel(payload: string)
	if not travelInProgress then
		return
	end
	local code, message = LoadingPolicy.splitError(payload)
	log("TeleportFailed", {
		Result = code,
		Detail = message,
	})
	LoadingPresenter.fail(code, message, {
		CanRetry = true,
		CanReturnLobby = false,
		OnRetry = function()
			travelInProgress = false
			local restore = restoreTravel
			restoreTravel = nil
			LoadingPresenter.dismiss()
			if restore ~= nil then
				restore()
			end
		end,
	})
end

function LoadingSessionController.requestReturnToLobby()
	if not LoadingPolicy.allowNewTravelRequest(travelInProgress) then
		return
	end
	travelInProgress = true
	restoreTravel = function()
		LoadingSessionController.requestReturnToLobby()
	end
	LoadingPresenter.show(LoadingPolicy.Phase.Traveling, LoadingArt.getBackgroundImageForPlace("Lobby"))
	LoadingPresenter.prepareTeleportGui()
	local folder = ReplicatedStorage:FindFirstChild("LobbyTeleportRemotes")
	local remote = if folder ~= nil then folder:FindFirstChild("RequestReturnToLobby") else nil
	if remote == nil or not remote:IsA("RemoteEvent") then
		LoadingSessionController.failTravel(LoadingPolicy.formatError("LD-TELEPORT", "로비로 돌아가는 연결을 찾지 못했습니다."))
		return
	end
	remote:FireServer()
	if remote:GetAttribute("LoadingFailureBound") ~= true then
		remote:SetAttribute("LoadingFailureBound", true)
		remote.OnClientEvent:Connect(function(err: unknown)
			if typeof(err) == "string" then
				LoadingSessionController.failTravel(err)
			end
		end)
	end
end

return LoadingSessionController
