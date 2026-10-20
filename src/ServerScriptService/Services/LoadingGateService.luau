--!strict
--[[
	LoadingGateService (Server)
	역할: 이번 입장 식별자를 만들고, 서버 준비와 오너의 준비 신호를 맞춘 뒤에만 시작을 승인합니다.

	클라이언트 준비 신호는 전투를 시작해도 되는지 알릴 뿐입니다.
	보상, 스테이지 해금, 저장값은 이 신호로 바뀌지 않습니다.
	데이터 로드 실패를 기본 데이터로 바꾸거나 세션 잠금을 풀지 않습니다.

	대기 정책:
	인게임 이동은 플레이어 한 명의 솔로 세션입니다.
	매치 오너만 준비 신호가 필요하고, 다른 플레이어의 무응답으로 기다리지 않습니다.
	오너가 제한 시간 안에 준비되지 않으면 매치를 시작하지 않습니다.
	이전 입장의 늦은 신호는 무시합니다.
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local Constants = require(Shared:WaitForChild("Constants"))
local LoadingDiagnostics = require(Shared:WaitForChild("LoadingDiagnostics"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))
local AreaData = require(Data:WaitForChild("AreaData"))

local ServerScriptService = game:GetService("ServerScriptService")
local PlayerDataService = require(ServerScriptService:WaitForChild("Services"):WaitForChild("PlayerDataService"))

local FOLDER_NAME = "LoadingState"
local REMOTE_NAME = "ClientReady"
local MATCH_STATE_NAME = "MatchState"

local LoadingGateService = {}

local currentToken = 0
local entryId = ""
local ownerUserId = 0
local serverDataReady = false
local serverAreaReady = false
local unitsReady = false
local failed = false
local approved = false
local pendingReady = false
local requiredUnitIds: { number } = {}
local phaseStartedAt = 0
local remoteBound = false
local removingBound = false

local function folder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	local created = Instance.new("Folder")
	created.Name = FOLDER_NAME
	created.Parent = ReplicatedStorage
	return created
end

local function matchState(): Folder?
	local state = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if state ~= nil and state:IsA("Folder") then
		return state
	end
	return nil
end

local function log(phase: string, extra: { [string]: any }?)
	local fields: { [string]: any } = {
		EntryId = entryId,
		PlaceId = game.PlaceId,
		JobId = game.JobId,
		Build = game.PlaceVersion,
		Phase = phase,
		Elapsed = math.max(0, os.clock() - phaseStartedAt),
	}
	if extra ~= nil then
		for key, value in extra do
			fields[key] = value
		end
	end
	LoadingDiagnostics.record("server", fields)
	phaseStartedAt = os.clock()
end

local function publish(name: string, value: any)
	folder():SetAttribute(name, value)
end

local function setPhase(phase: string)
	publish("Phase", phase)
	log(phase)
end

local function tryApprove()
	if approved or failed or not pendingReady then
		return
	end
	local ok, reason = LoadingPolicy.canApproveStart({
		EntryId = entryId,
		CurrentEntryId = entryId,
		MatchToken = currentToken,
		CurrentMatchToken = currentToken,
		PlayerUserId = ownerUserId,
		OwnerUserId = ownerUserId,
		AlreadyStarted = approved,
		AlreadyFailed = failed,
		ServerDataReady = serverDataReady,
		ServerAreaReady = serverAreaReady,
		UnitsReplicated = unitsReady,
	})
	if not ok then
		log("ReadyWaiting", { Result = reason })
		return
	end

	approved = true
	local now = TimeUtil.getCurrentUnixTime()
	publish("Approved", true)
	publish("Phase", "Approved")
	local state = matchState()
	if state ~= nil then
		state:SetAttribute("MatchPrepStartUnix", now)
		state:SetAttribute("LoadingApproved", true)
	end
	log("Approved", { Result = "ok" })
end

local function onClientReady(player: Player, incomingEntry: unknown, _attempt: unknown)
	if typeof(incomingEntry) ~= "string" then
		return
	end
	local ok, reason = LoadingPolicy.canApproveStart({
		EntryId = incomingEntry,
		CurrentEntryId = entryId,
		MatchToken = currentToken,
		CurrentMatchToken = currentToken,
		PlayerUserId = player.UserId,
		OwnerUserId = ownerUserId,
		AlreadyStarted = approved,
		AlreadyFailed = failed,
		ServerDataReady = serverDataReady,
		ServerAreaReady = serverAreaReady,
		UnitsReplicated = unitsReady,
	})
	if incomingEntry ~= entryId or player.UserId ~= ownerUserId or approved or failed then
		log("ReadyIgnored", {
			Result = if incomingEntry ~= entryId then "stale-entry" else reason,
			PlayerUserId = player.UserId,
		})
		return
	end
	if not LoadingPolicy.ownerMustReady(player.UserId, ownerUserId) then
		log("ReadyIgnored", { Result = "not-owner", PlayerUserId = player.UserId })
		return
	end
	pendingReady = true
	log("ClientReady", { Result = if ok then "ok" else reason, PlayerUserId = player.UserId })
	tryApprove()
end

local function bindRemote()
	if remoteBound then
		return
	end
	remoteBound = true
	local remote = folder():FindFirstChild(REMOTE_NAME)
	if remote == nil or not remote:IsA("RemoteEvent") then
		local created = Instance.new("RemoteEvent")
		created.Name = REMOTE_NAME
		created.Parent = folder()
		remote = created
	end
	if remote ~= nil and remote:IsA("RemoteEvent") then
		remote.OnServerEvent:Connect(onClientReady)
	end
end

local function bindRemoving()
	if removingBound then
		return
	end
	removingBound = true
	Players.PlayerRemoving:Connect(function(player: Player)
		if player.UserId ~= ownerUserId or approved or failed or currentToken == 0 then
			return
		end
		LoadingGateService.fail(currentToken, "LD-TIMEOUT", "매치 오너가 준비 전에 나갔습니다.")
	end)
end

local function readEntryId(player: Player): string
	local joinData = player:GetJoinData()
	local teleportData = joinData.TeleportData
	if typeof(teleportData) == "table" then
		local incoming = (teleportData :: any).LoadingEntryId
		if typeof(incoming) == "string" and incoming ~= "" then
			return incoming
		end
	end
	return HttpService:GenerateGUID(false)
end

function LoadingGateService.begin(owner: Player, token: number, areaId: number, stage: number): boolean
	currentToken = token
	entryId = readEntryId(owner)
	ownerUserId = owner.UserId
	serverDataReady = false
	serverAreaReady = false
	unitsReady = false
	failed = false
	approved = false
	pendingReady = false
	requiredUnitIds = {}
	phaseStartedAt = os.clock()
	bindRemote()
	bindRemoving()

	local state = folder()
	state:SetAttribute("EntryId", entryId)
	state:SetAttribute("PlaceId", game.PlaceId)
	state:SetAttribute("JobId", game.JobId)
	state:SetAttribute("Build", game.PlaceVersion)
	state:SetAttribute("AreaId", areaId)
	state:SetAttribute("Stage", stage)
	state:SetAttribute("Approved", false)
	state:SetAttribute("FailureCode", "")
	state:SetAttribute("FailureMessage", "")
	state:SetAttribute("ServerDataReady", false)
	state:SetAttribute("ServerAreaReady", false)
	state:SetAttribute("UnitsReady", false)
	state:SetAttribute("RequiredUnitIds", "")
	state:SetAttribute("AreaFolderName", "")
	local match = matchState()
	if match ~= nil then
		match:SetAttribute("LoadingApproved", false)
	end
	setPhase("ServerData")

	local data = PlayerDataService.get(owner)
	if data == nil then
		data = PlayerDataService.waitFor(owner, Constants.Loading.ServerDataTimeoutSeconds)
	end
	if token ~= currentToken then
		return false
	end
	if data == nil or owner.Parent == nil then
		LoadingGateService.fail(token, "LD-DATA", "유저 데이터를 불러오지 못했습니다.")
		return false
	end

	serverDataReady = true
	publish("ServerDataReady", true)
	local assetAreaId = AreaData.getAssetAreaId(areaId)
	publish("AreaFolderName", `Area{assetAreaId}`)
	log("ServerDataReady", { Result = "ok", AreaId = areaId, Stage = stage })
	return true
end

function LoadingGateService.setRequiredUnits(token: number, unitIds: { number })
	if token ~= currentToken or failed then
		return
	end
	requiredUnitIds = table.clone(unitIds)
	local parts: { string } = {}
	for _, unitId in requiredUnitIds do
		table.insert(parts, tostring(unitId))
	end
	publish("RequiredUnitIds", table.concat(parts, ","))
	publish("ExpectedUnitModels", #requiredUnitIds)
	log("RequiredUnits", { ContentRequested = #requiredUnitIds })
end

function LoadingGateService.markAreaReady(token: number)
	if token ~= currentToken or failed then
		return
	end
	serverAreaReady = true
	publish("ServerAreaReady", true)
	log("ServerAreaReady", { Result = "ok" })
	tryApprove()
end

function LoadingGateService.markUnitsReady(token: number, publishedCount: number)
	if token ~= currentToken or failed then
		return
	end
	publish("PublishedUnitModels", publishedCount)
	if #requiredUnitIds > 0 and publishedCount < #requiredUnitIds then
		LoadingGateService.fail(token, "LD-REPL", "필요한 유닛 모델이 준비되지 않았습니다.")
		return
	end
	unitsReady = true
	publish("UnitsReady", true)
	log("UnitsReady", {
		Result = "ok",
		ContentRequested = #requiredUnitIds,
		ContentSucceeded = publishedCount,
	})
	tryApprove()
end

function LoadingGateService.fail(token: number, code: string, message: string)
	if token ~= currentToken or failed or approved then
		return
	end
	failed = true
	publish("FailureCode", code)
	publish("FailureMessage", message)
	publish("Phase", "Failed")
	log("Failed", { Result = code, Detail = message })
end

function LoadingGateService.waitUntilApproved(token: number): boolean
	local areaDeadline = os.clock() + Constants.Loading.ServerAreaTimeoutSeconds
	local unitDeadline = os.clock() + Constants.Loading.ReplicationTimeoutSeconds
	while token == currentToken and not failed do
		if serverAreaReady and unitsReady then
			break
		end
		if not serverAreaReady and os.clock() >= areaDeadline then
			LoadingGateService.fail(token, "LD-AREA", "지역을 준비하지 못했습니다.")
			return false
		end
		if not unitsReady and os.clock() >= unitDeadline then
			LoadingGateService.fail(token, "LD-REPL", "유닛을 준비하지 못했습니다.")
			return false
		end
		task.wait(0.05)
	end
	if token ~= currentToken or failed then
		return false
	end

	local readyDeadline = os.clock() + Constants.Loading.OwnerReadyTimeoutSeconds
	while token == currentToken and not approved and not failed and os.clock() < readyDeadline do
		task.wait(0.05)
	end
	if approved and token == currentToken then
		return true
	end
	if token == currentToken and not failed then
		LoadingGateService.fail(token, "LD-TIMEOUT", "전투 준비가 제한 시간 안에 끝나지 않았습니다.")
	end
	return false
end

return LoadingGateService
