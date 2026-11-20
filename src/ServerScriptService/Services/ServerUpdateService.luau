--!strict
--[[
	ServerUpdateService
	역할: 이 Place 의 PlaceVersion 과 Normal/Drain 설정으로 Active/Draining 을 정합니다.
	      이동은 기존 저장·Teleport 경로만 호출합니다. Immediate 와 전투 강제 종료는 하지 않습니다.
	      최소 버전과 모드는 이 Experience 의 ConfigService 만 읽습니다. 다른 Universe 설정으로 바꾸지 않고,
	      설정이 없거나 잘못되면 Active 를 유지합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")
local HttpService = game:GetService("HttpService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local ServerUpdateRules = require(Shared:WaitForChild("ServerUpdateRules"))

local Services = script.Parent
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local PlaceTeleportUtil = require(Services:WaitForChild("PlaceTeleportUtil"))

type TravelState = ServerUpdateRules.TravelState

type Travel = {
	State: TravelState,
	Started: number,
	Token: number,
	NetworkFailures: number,
	RetryQueued: boolean,
	Accepted: boolean,
	Kind: string,
	Options: TeleportOptions?,
	SessionId: string?,
	OnFinished: ((string?) -> ())?,
	AttemptId: string?,
}

local ServerUpdateService = {}

local REMOTE_FOLDER = "ServerUpdateRemotes"
local initialized = false
local placeKind = "Lobby"
local serverState: ServerUpdateRules.ServerState = "Active"
local seenMode = ""
local seenMin = -1
local seenValid = false
local loggedState = ""
local restartNoted = false
local restartKnown = false
local restartUnix: number? = nil
local TELEPORT_TIMEOUT = 45
local lobbyDestination: string? = nil
local stateRemote: RemoteEvent? = nil
local travels: { [Player]: Travel } = {}
local saveTries: { [Player]: number } = {}
local recoveryAt: { [Player]: number } = {}
local phases: { [Player]: string } = {}
local enqueueLobby: (Player) -> ()

local function updateOf(config: any): any
	if placeKind == "Game" then
		return config.GameUpdate
	end
	return config.LobbyUpdate
end

local function logEvent(action: string, result: string, userId: number?)
	local config = OperationConfigService.getState()
	local update = updateOf(config)
	local actor = if userId ~= nil then tostring(userId) else "-"
	warn(
		`[ServerUpdate] place={placeKind} version={game.PlaceVersion} min={update.MinPlaceVersion} mode={update.Mode} state={serverState} t={os.time()} actor={actor} action={action} result={result}`
	)
end

local function push(player: Player, phase: string?)
	phases[player] = phase
	local remote = stateRemote
	if remote == nil or player.Parent == nil then
		return
	end
	if phase == nil then
		remote:FireClient(player, nil)
		return
	end
	local travel = travels[player]
	remote:FireClient(player, {
		Phase = phase,
		CanRecover = travel ~= nil and (travel.State == "Held" or travel.State == "Idle"),
	})
end

local function finish(travel: Travel, message: string?)
	local callback = travel.OnFinished
	travel.OnFinished = nil
	if callback ~= nil then
		callback(message)
	end
end

local function retire(travel: Travel)
	local sessionId = travel.SessionId
	if sessionId == nil or travel.Accepted then
		return
	end
	travel.SessionId = nil
	local AreaTeleportService = require(Services:WaitForChild("AreaTeleportService"))
	AreaTeleportService.retireUnusedSession(sessionId)
end

local function hold(player: Player, travel: Travel, reason: string, message: string)
	travel.AttemptId = nil
	travel.State = "Held"
	travel.RetryQueued = false
	retire(travel)
	push(player, "Held")
	logEvent("Held", reason, player.UserId)
	finish(travel, message)
end

local function release(player: Player, travel: Travel)
	travel.AttemptId = nil
	travel.Token += 1
	travel.State = "Idle"
	travel.RetryQueued = false
	retire(travel)
	push(player, nil)
	finish(travel, nil)
end

function ServerUpdateService.getState(): string
	return serverState
end

function ServerUpdateService.isDraining(): boolean
	return serverState == "Draining"
end

function ServerUpdateService.isRestartScheduled(): boolean
	return restartKnown
end

function ServerUpdateService.wantsRestartLobby(): boolean
	return restartKnown
end

local function readRestartUnix(restartTime: any): number?
	if typeof(restartTime) == "DateTime" then
		local ok, unix = pcall(function()
			return restartTime.UnixTimestamp
		end)
		if ok and typeof(unix) == "number" then
			return unix
		end
	end
	if typeof(restartTime) == "number" and restartTime > 0 and restartTime == math.floor(restartTime) then
		return restartTime
	end
	return nil
end

local function restartRemaining(): number?
	local unix = restartUnix
	if unix == nil then
		return nil
	end
	local ok, nowUnix = pcall(function()
		return DateTime.now().UnixTimestamp
	end)
	if not ok or typeof(nowUnix) ~= "number" then
		return nil
	end
	return unix - nowUnix
end

function ServerUpdateService.blocksNewMatch(matchSeconds: number): boolean
	if not restartKnown then
		return false
	end
	return ServerUpdateRules.restartBlocksNewMatch(restartRemaining(), matchSeconds, ServerUpdateRules.RestartMarginSeconds)
end

local function policyNow(): ServerUpdateRules.ServerState
	local config = OperationConfigService.getState()
	local update = updateOf(config)
	return ServerUpdateRules.serverState({
		PlaceVersion = game.PlaceVersion,
		IsStudio = RunService:IsStudio(),
		ConfigReady = config.Ready,
		UpdateValid = update.Valid,
		MinPlaceVersion = update.MinPlaceVersion,
		UpdateMode = update.Mode,
	})
end

local function joinHint(player: Player): (number, number)
	local ok, joinData = pcall(function()
		return player:GetJoinData()
	end)
	if not ok or typeof(joinData) ~= "table" then
		return 0, 0
	end
	return ServerUpdateRules.readHint((joinData :: any).TeleportData)
end

local function still(player: Player, travel: Travel, token: number): boolean
	return player.Parent ~= nil and travels[player] == travel and travel.Token == token
		and travel.State == "Migrating"
		and (serverState == "Draining" or travel.Kind == "Recovery" or (travel.Kind == "Restart" and restartKnown))
end

local function scheduleNetworkRetry(player: Player, travel: Travel, token: number, err: string, send: (Player, Travel, number) -> ())
	if not still(player, travel, token) or travel.RetryQueued then
		return
	end
	travel.NetworkFailures += 1
	travel.AttemptId = nil
	local flooded = string.find(string.lower(err), "flood", 1, true) ~= nil
	local delaySeconds = ServerUpdateRules.retryDelay(travel.NetworkFailures, flooded)
	if delaySeconds == nil then
		hold(player, travel, "TeleportFailed", "자동 이동을 완료하지 못했습니다. 게임을 다시 실행해 주세요.")
		return
	end
	travel.RetryQueued = true
	push(player, "Failed")
	logEvent("TeleportFailed", if flooded then "Flooded" else "Retry", player.UserId)
	task.delay(delaySeconds, function()
		if travels[player] ~= travel then
			return
		end
		travel.RetryQueued = false
		if not still(player, travel, token) then
			if player.Parent ~= nil and travels[player] == travel and serverState ~= "Draining" then
				release(player, travel)
			end
			return
		end
		send(player, travel, token)
	end)
end

local function sendTravel(player: Player, travel: Travel, token: number)
	local options = travel.Options
	if options == nil or not still(player, travel, token) then
		return
	end
	local attemptId = HttpService:GenerateGUID(false)
	travel.AttemptId = attemptId
	local data = options:GetTeleportData() or {}
	data.UpdateAttemptId = attemptId
	options:SetTeleportData(data)
	local target = if travel.Kind == "Personal" then Constants.PlaceId.Game else Constants.PlaceId.Lobby
	push(player, "Teleporting")
	-- Register the deadline before the yielding API call. A timeout does not prove
	-- non-arrival, so preserve any personal admission record until its normal TTL.
	task.delay(TELEPORT_TIMEOUT, function()
		if still(player, travel, token) and travel.AttemptId == attemptId then
			travel.Accepted = true
			scheduleNetworkRetry(player, travel, token, "Timeout", sendTravel)
		end
	end)
	local ok, err = PlaceTeleportUtil.teleportAsync(target, { player }, options, 1)
	if not still(player, travel, token) or travel.AttemptId ~= attemptId then
		return
	end
	if ok then
		travel.Accepted = true
		logEvent("Teleport", "ok", player.UserId)
		return
	end
	scheduleNetworkRetry(player, travel, token, tostring(err), sendTravel)
end

local function newLobbyOptions(): TeleportOptions
	-- One fresh destination per source server, shared by its migrating players.
	if lobbyDestination == nil then
		lobbyDestination = HttpService:GenerateGUID(false)
	end
	local options = Instance.new("TeleportOptions")
	options.ReservedServerId = lobbyDestination :: string
	return options
end

local function beginTravel(player: Player, kind: string, onFinished: ((string?) -> ())?): Travel?
	local current = travels[player]
	local now = os.clock()
	if current ~= nil and current.State ~= "Idle" then
		if onFinished ~= nil then
			local message = if current.State == "Held"
				then "자동 이동을 완료하지 못했습니다. 게임을 다시 실행해 주세요."
				else "다음 전투를 준비 중입니다."
			onFinished(message)
		end
		return nil
	end
	local travel: Travel = {
		State = "Migrating",
		Started = now,
		Token = if current ~= nil then current.Token + 1 else 1,
		NetworkFailures = 0,
		RetryQueued = false,
		Accepted = false,
		Kind = kind,
		Options = nil,
		SessionId = nil,
		OnFinished = onFinished,
		AttemptId = nil,
	}
	travels[player] = travel
	return travel
end

local function lobbyReady(player: Player, travel: Travel, token: number): boolean
	local deadline = os.clock() + 90
	while still(player, travel, token) and os.clock() < deadline do
		local RaidPartyService = require(Services:WaitForChild("RaidPartyService"))
		if RaidPartyService.isRaidDeparting(player) then
			travel.State = "Idle"
			push(player, nil)
			finish(travel, nil)
			return false
		end
		local RaidSettlementService = require(Services:WaitForChild("RaidSettlementService"))
		if PlayerDataService.isLoaded(player) and not RaidSettlementService.isClaimInProgress(player) then
			return true
		end
		push(player, "Prepare")
		task.wait(0.5)
	end
	if still(player, travel, token) then
		hold(player, travel, "Data", "자동 이동을 완료하지 못했습니다. 게임을 다시 실행해 주세요.")
	end
	return false
end

local function savedForMove(player: Player, travel: Travel, token: number): boolean
	push(player, "Saving")
	local status = PlayerDataService.saveNowAwaitStatus(player, 20)
	if not still(player, travel, token) then
		if player.Parent ~= nil and travels[player] == travel and serverState ~= "Draining" then
			release(player, travel)
		end
		return false
	end
	if status == "Pending" then
		status = PlayerDataService.saveNowAwaitStatus(player, 20)
	end
	if not still(player, travel, token) then
		return false
	end
	logEvent("Save", status, player.UserId)
	if status ~= "Saved" then
		-- 저장이 끝나기 전에는 옮기지 않는다. 개인전 버튼은 다시 누를 수 있다.
		saveTries[player] = (saveTries[player] or 0) + 1
		local message = "게임 데이터를 저장하지 못했습니다. 잠시 후 다시 시도해 주세요."
		if (saveTries[player] or 0) >= 3 then
			hold(player, travel, `Save{status}`, message)
			return false
		end
		travel.State = "Idle"
		travel.RetryQueued = false
		push(player, if travel.Kind == "Personal" and travel.OnFinished ~= nil then nil else "Failed")
		finish(travel, message)
		if travel.Kind == "Lobby" then
			task.delay(8, function()
				if player.Parent ~= nil and serverState == "Draining" then
					local current = travels[player]
					if current == nil or current.State == "Idle" then
						enqueueLobby(player)
					end
				end
			end)
		end
		return false
	end
	saveTries[player] = nil
	return true
end

enqueueLobby = function(player: Player)
	if serverState ~= "Draining" or player.Parent == nil then
		return
	end
	local travel = beginTravel(player, "Lobby", nil)
	if travel == nil then
		return
	end
	local token = travel.Token
	push(player, "Prepare")
	logEvent("Move", "Lobby", player.UserId)
	task.spawn(function()
		if not lobbyReady(player, travel, token) then
			return
		end
		if not savedForMove(player, travel, token) then
			return
		end
		local config = OperationConfigService.getState()
		local update = updateOf(config)
		local hops, source = joinHint(player)
		local action, reason = ServerUpdateRules.arrivalAction({
			Hops = hops,
			SourceVersion = source,
			ArrivalVersion = game.PlaceVersion,
			ServerState = "Draining",
			ConfigReady = config.Ready,
			UpdateValid = update.Valid,
		})
		if not still(player, travel, token) then
			return
		end
		if action ~= "Migrate" then
			hold(player, travel, reason, "자동 이동을 완료하지 못했습니다. 게임을 다시 실행해 주세요.")
			return
		end
		local options = newLobbyOptions()
		options:SetTeleportData({
			UpdateHops = hops + 1,
			UpdateSourceVersion = game.PlaceVersion,
		})
		travel.Options = options
		sendTravel(player, travel, token)
	end)
end

local function enqueuePersonal(player: Player, areaId: number, stage: number, onFinished: ((string?) -> ())?)
	local travel = beginTravel(player, "Personal", onFinished)
	if travel == nil then
		return
	end
	local token = travel.Token
	push(player, "Prepare")
	logEvent("Move", "Personal", player.UserId)
	task.spawn(function()
		if not savedForMove(player, travel, token) then
			return
		end
		local config = OperationConfigService.getState()
		local update = updateOf(config)
		local hops, source = joinHint(player)
		local action, reason = ServerUpdateRules.arrivalAction({
			Hops = hops,
			SourceVersion = source,
			ArrivalVersion = game.PlaceVersion,
			ServerState = "Draining",
			ConfigReady = config.Ready,
			UpdateValid = update.Valid,
		})
		if not still(player, travel, token) then
			return
		end
		if action ~= "Migrate" then
			hold(player, travel, reason, "자동 이동을 완료하지 못했습니다. 게임을 다시 실행해 주세요.")
			return
		end
		local AreaTeleportService = require(Services:WaitForChild("AreaTeleportService"))
		local reserved, err, reservation = AreaTeleportService.reservePersonalMove(player, areaId, stage, {
			UpdateHops = hops + 1,
			UpdateSourceVersion = game.PlaceVersion,
		})
		if not still(player, travel, token) then
			if reservation ~= nil then
				AreaTeleportService.retireUnusedSession(reservation.SessionId)
			end
			return
		end
		if not reserved or reservation == nil then
			hold(player, travel, "Reserve", err or "새 Game Place 서버를 만들지 못했습니다.")
			return
		end
		travel.Options = reservation.Options
		travel.SessionId = reservation.SessionId
		sendTravel(player, travel, token)
	end)
end

function ServerUpdateService.tryPersonalMigration(player: Player, areaId: number, stage: number, onFinished: (string?) -> ()): boolean
	if serverState ~= "Draining" then
		return false
	end
	enqueuePersonal(player, areaId, stage, onFinished)
	return true
end

function ServerUpdateService.redirectPersonalArrival(player: Player, areaId: number, stage: number, onFinished: ((string?) -> ())?)
	if serverState ~= "Draining" or player.Parent == nil then
		return
	end
	enqueuePersonal(player, areaId, stage, onFinished)
end

local function applyPolicy()
	local config = OperationConfigService.getState()
	local update = updateOf(config)
	local nextState = policyNow()
	if nextState == serverState and update.Mode == seenMode and update.MinPlaceVersion == seenMin and update.Valid == seenValid then
		return
	end
	local previous = serverState
	if previous ~= "Draining" and nextState == "Draining" then
		lobbyDestination = nil
	end
	serverState = nextState
	seenMode = update.Mode
	seenMin = update.MinPlaceVersion
	seenValid = update.Valid
	if previous ~= nextState and loggedState ~= nextState then
		loggedState = nextState
		logEvent("State", `{previous}->{nextState}`, nil)
	end
	if nextState == "Draining" and placeKind == "Lobby" then
		local index = 0
		for _, player in Players:GetPlayers() do
			local waitSeconds = index * 0.4
			index += 1
			task.delay(waitSeconds, function()
				if serverState == "Draining" and player.Parent ~= nil then
					enqueueLobby(player)
				end
			end)
		end
	elseif nextState ~= "Draining" then
		for player, travel in travels do
			if player.Parent ~= nil and travel.Kind ~= "Restart" and travel.Kind ~= "Recovery" then
				release(player, travel)
			end
		end
	end
end

local function startLobbyReturn(player: Player, kind: string)
	if player.Parent == nil then return end
	local travel = beginTravel(player, kind, nil)
	if travel == nil then return end
	local token = travel.Token
	task.spawn(function()
		for attempt = 1, 3 do
			if not still(player, travel, token) then return end
			push(player, "Saving")
			local status = PlayerDataService.saveNowAwaitStatus(player, 20)
			if not still(player, travel, token) then return end
			logEvent("Save", `Restart:{status}`, player.UserId)
			if status == "Saved" then
				local options = newLobbyOptions()
				options:SetTeleportData({ RestartReturn = true })
				travel.Options = options
				sendTravel(player, travel, token)
				return
			end
			local delaySeconds = ServerUpdateRules.retryDelay(attempt, false)
			if delaySeconds == nil then break end
			push(player, "Failed")
			task.wait(delaySeconds)
		end
		if still(player, travel, token) then
			hold(player, travel, "RestartSave", "게임 데이터를 저장하지 못했습니다. 게임을 다시 실행해 주세요.")
		end
	end)
end

function ServerUpdateService.returnAfterRestart(player: Player)
	if restartKnown then startLobbyReturn(player, "Restart") end
end

local function combatStillRunning(): boolean
	local inCombat = false
	local ok, active = pcall(function()
		local InGameService = require(Services:WaitForChild("InGameService"))
		return InGameService.IsMatchActive == true
	end)
	if ok and active == true then
		inCombat = true
	end
	local raidRunning = false
	local raidOk, raidActive = pcall(function()
		local RaidMatchService = require(Services:WaitForChild("RaidMatchService"))
		return RaidMatchService.isPartyMatch() and RaidMatchService.isStarted() and not RaidMatchService.isEnded()
	end)
	if raidOk and raidActive == true then
		raidRunning = true
	end
	return inCombat or raidRunning
end

local function applyRestartExit()
	if not restartKnown or placeKind ~= "Game" then
		return
	end
	if combatStillRunning() then
		logEvent("RestartDuringCombat", "NoForcedResult", nil)
		return
	end
	local raidOk, raidParty = pcall(function()
		local RaidMatchService = require(Services:WaitForChild("RaidMatchService"))
		return RaidMatchService.isPartyMatch()
	end)
	if raidOk and raidParty == true then
		local continuation = require(Services:WaitForChild("RaidContinuationService"))
		if continuation.returnTogetherToLobby() == true then
			logEvent("Move", "RestartRaid", nil)
			return
		end
	end
	if serverState == "Draining" and not ServerUpdateService.blocksNewMatch(0) then
		return
	end
	for _, player in Players:GetPlayers() do
		ServerUpdateService.returnAfterRestart(player)
	end
end

function ServerUpdateService.onCombatEnded()
	applyRestartExit()
end

local function noteRestart(restartTime: any, source: any)
	if restartNoted then
		return
	end
	restartNoted = true
	local sourceName = if typeof(source) == "EnumItem" then source.Name else tostring(source)
	local when = ""
	pcall(function()
		when = restartTime:ToIsoDate()
	end)
	logEvent("RestartScheduled", `{sourceName}:{when}`, nil)
	if sourceName ~= "DeveloperUpdate" and sourceName ~= "RobloxMaintenance" then
		return
	end
	restartKnown = true
	restartUnix = readRestartUnix(restartTime)
	if restartUnix == nil then
		logEvent("RestartScheduled", "TimeUnread", nil)
	end
	applyRestartExit()
end

local function bindRestart()
	local ok, signal = pcall(function()
		return (game :: any).ServerRestartScheduled
	end)
	if not ok or typeof(signal) ~= "RBXScriptSignal" then
		warn("[ServerUpdate] ServerRestartScheduled 를 이 환경에서 읽지 못했습니다. 플랫폼 재시작은 기존 BindToClose 저장에 맡깁니다.")
		return
	end
	signal:Connect(function(restartTime: any, source: any, _attributes: any)
		noteRestart(restartTime, source)
	end)
end

function ServerUpdateService.init(place: string)
	if initialized then
		return
	end
	initialized = true
	placeKind = if place == "Game" then "Game" else "Lobby"

	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER)
	if folder == nil or not folder:IsA("Folder") then
		local created = Instance.new("Folder")
		created.Name = REMOTE_FOLDER
		created.Parent = ReplicatedStorage
		folder = created
	end
	local existing = folder:FindFirstChild("State")
	if existing ~= nil and existing:IsA("RemoteEvent") then
		stateRemote = existing
	else
		local remote = Instance.new("RemoteEvent")
		remote.Name = "State"
		remote.Parent = folder
		stateRemote = remote
	end
	local request = Instance.new("RemoteEvent")
	request.Name = "Request"
	request.Parent = folder
	request.OnServerEvent:Connect(function(player: Player, action: any)
		local now = os.clock()
		if now - (recoveryAt[player] or -math.huge) < 3 then return end
		recoveryAt[player] = now
		if action == "State" then push(player, phases[player]); return end
		local travel = travels[player]
		if action ~= "ReturnLobby" or travel == nil or (travel.State ~= "Held" and travel.State ~= "Idle") then return end
		if phases[player] ~= "Held" and phases[player] ~= "Failed" then return end
		if placeKind == "Game" and combatStillRunning() then return end
		-- Re-save before recovery. Clients cannot choose a destination or user.
		finish(travel, "로비로 돌아갑니다.")
		release(player, travel)
		saveTries[player] = nil
		lobbyDestination = nil
		startLobbyReturn(player, "Recovery")
	end)

	if placeKind == "Lobby" then
		OperationConfigService.setActivityBlock(function(_player: Player): boolean
			return serverState == "Draining"
		end)
	end

	OperationConfigService.bindApplied(function()
		applyPolicy()
	end)
	applyPolicy()

	Players.PlayerAdded:Connect(function(player: Player)
		if placeKind == "Lobby" and serverState == "Draining" then
			enqueueLobby(player)
		end
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		local travel = travels[player]
		travels[player] = nil
		saveTries[player] = nil
		recoveryAt[player] = nil
		phases[player] = nil
		if travel ~= nil then
			if not travel.Accepted then
				retire(travel)
			end
			finish(travel, nil)
		end
	end)

	TeleportService.TeleportInitFailed:Connect(function(player: Player, teleportResult: Enum.TeleportResult, _errorMessage: string, targetPlaceId: number, teleportOptions: Instance)
		local travel = travels[player]
		if travel == nil or travel.State ~= "Migrating" or travel.Options == nil then
			return
		end
		local expectedPlace = if travel.Kind == "Personal" then Constants.PlaceId.Game else Constants.PlaceId.Lobby
		if targetPlaceId ~= expectedPlace or not teleportOptions:IsA("TeleportOptions") then
			return
		end
		local data = teleportOptions:GetTeleportData()
		if travel.AttemptId == nil or typeof(data) ~= "table" or data.UpdateAttemptId ~= travel.AttemptId then return end
		-- Roblox supplies a NEW object; use the request stamp, not Instance identity.
		travel.Options = teleportOptions :: TeleportOptions
		local token = travel.Token
		scheduleNetworkRetry(player, travel, token, teleportResult.Name, sendTravel)
	end)

	bindRestart()
end

return ServerUpdateService
