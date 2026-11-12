--!strict
--[[
	LoadingGateService (Server)
	역할: 이번 입장 식별자를 만들고, 서버 준비와 오너의 준비 신호를 맞춘 뒤에만 시작을 승인합니다.

	클라이언트 준비 신호는 전투를 시작해도 되는지 알릴 뿐입니다.
	보상, 스테이지 해금, 저장값은 이 신호로 바뀌지 않습니다.
	데이터 로드 실패를 기본 데이터로 바꾸거나 세션 잠금을 풀지 않습니다.
	문서 열기는 PlayerDataService 만 담당하고, 이 서비스는 그 결과를 기다립니다.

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
local loadingEpoch = 0
local entryId = ""
local ownerUserId = 0
local ownerPlayer: Player? = nil
local requestedAreaId = 0
local requestedStage = 0
local confirmedAreaId: number? = nil
local confirmedStage: number? = nil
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
local approvedListeners: { (string, Player?, number, number, number) -> () } = {}
-- 이번 입장에 준비 신호를 보낸 유저. 레이드 파티에서 오너가 바뀌면 새 오너의 신호를 다시 받지 않고 씁니다.
local readyUserIds: { [number]: boolean } = {}
-- 레이드 파티 매치에서 오너가 승인 전에 나가면 다음 오너를 고릅니다. nil 이면 기존처럼 실패합니다.
local ownerHandoff: ((leaving: Player) -> Player?)? = nil

local DATA_FAILURE_MESSAGE = "유저 데이터를 불러오지 못했습니다."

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
	local approvedEntryId = entryId
	local approvedOwner = ownerPlayer
	local areaId = confirmedAreaId or 0
	local stage = confirmedStage or 0
	local token = currentToken
	log("Approved", {
		Result = "ok",
		RequestedAreaId = requestedAreaId,
		RequestedStage = requestedStage,
		AreaId = areaId,
		Stage = stage,
	})
	local listeners = table.clone(approvedListeners)
	task.spawn(function()
		if token ~= currentToken or approvedEntryId ~= entryId or failed then
			return
		end
		for _, listener in listeners do
			if token ~= currentToken or approvedEntryId ~= entryId or failed then
				return
			end
			listener(approvedEntryId, approvedOwner, areaId, stage, token)
		end
	end)
end

local function onClientReady(player: Player, incomingEntry: unknown, _attempt: unknown)
	if typeof(incomingEntry) ~= "string" then
		return
	end
	if incomingEntry == entryId then
		readyUserIds[player.UserId] = true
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
		local handoff = ownerHandoff
		if handoff ~= nil then
			local nextOwner = handoff(player)
			if nextOwner ~= nil and nextOwner.Parent ~= nil then
				LoadingGateService.transferOwner(currentToken, nextOwner)
				return
			end
		end
		if not serverDataReady then
			publish("DataOpenResult", "Left")
			log("DataOpen", {
				RequestedAreaId = requestedAreaId,
				RequestedStage = requestedStage,
				OpenResult = "Left",
				Result = "LD-DATA",
			})
			LoadingGateService.fail(currentToken, "LD-DATA", DATA_FAILURE_MESSAGE, {
				RequestedAreaId = requestedAreaId,
				RequestedStage = requestedStage,
				OpenResult = "Left",
			})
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

local function entryStillCurrent(token: number, owner: Player): boolean
	return token == currentToken
		and owner.UserId == ownerUserId
		and owner == ownerPlayer
		and not failed
		and owner.Parent ~= nil
end

function LoadingGateService.getEntryId(): string
	return entryId
end

function LoadingGateService.isFailed(): boolean
	return failed
end

function LoadingGateService.onApproved(callback: (string, Player?, number, number, number) -> ())
	table.insert(approvedListeners, callback)
end

function LoadingGateService.setOwnerHandoff(handoff: ((leaving: Player) -> Player?)?)
	ownerHandoff = handoff
end

function LoadingGateService.getOwner(): Player?
	return ownerPlayer
end

-- 같은 입장 식별자를 유지한 채 오너만 바꿉니다. 새 오너가 이미 준비 신호를 보냈으면 그대로 승인을 시도합니다.
function LoadingGateService.transferOwner(token: number, nextOwner: Player): boolean
	if token ~= currentToken or failed or approved then
		return false
	end
	ownerUserId = nextOwner.UserId
	ownerPlayer = nextOwner
	pendingReady = readyUserIds[nextOwner.UserId] == true
	log("OwnerTransferred", { PlayerUserId = nextOwner.UserId })
	tryApprove()
	return true
end

-- 지역을 확정하기 전에 입장 식별자와 준비 중 상태만 만듭니다.
-- 요청 지역은 올리되, 확정 지역은 1지역 1스테이지로 채우지 않습니다.
function LoadingGateService.getEpoch(): number
	return loadingEpoch
end

function LoadingGateService.openEntry(owner: Player, areaId: number, stage: number, freshEntryId: boolean?): number
	currentToken += 1
	loadingEpoch += 1
	local token = currentToken
	entryId = if freshEntryId == true then HttpService:GenerateGUID(false) else readEntryId(owner)
	ownerUserId = owner.UserId
	ownerPlayer = owner
	requestedAreaId = areaId
	requestedStage = stage
	confirmedAreaId = nil
	confirmedStage = nil
	serverDataReady = false
	serverAreaReady = false
	unitsReady = false
	failed = false
	approved = false
	pendingReady = false
	table.clear(readyUserIds)
	requiredUnitIds = {}
	phaseStartedAt = os.clock()
	bindRemote()
	bindRemoving()

	local state = folder()
	state:SetAttribute("EntryId", entryId)
	state:SetAttribute("LoadingEpoch", loadingEpoch)
	state:SetAttribute("PlaceId", game.PlaceId)
	state:SetAttribute("JobId", game.JobId)
	state:SetAttribute("Build", game.PlaceVersion)
	state:SetAttribute("RequestedAreaId", areaId)
	state:SetAttribute("RequestedStage", stage)
	state:SetAttribute("AreaId", 0)
	state:SetAttribute("Stage", 0)
	state:SetAttribute("ConfirmedAreaId", 0)
	state:SetAttribute("ConfirmedStage", 0)
	state:SetAttribute("DataOpenResult", "Pending")
	state:SetAttribute("DataWaitSeconds", 0)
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
	log("EntryOpened", {
		RequestedAreaId = areaId,
		RequestedStage = stage,
		OpenResult = "Pending",
		Result = "pending",
	})
	return token
end

function LoadingGateService.completeDataWait(
	token: number,
	owner: Player,
	outcome: PlayerDataService.DataOpenResult
): boolean
	if token ~= currentToken or owner.UserId ~= ownerUserId then
		return false
	end

	publish("DataOpenResult", outcome.Status)
	publish("DataWaitSeconds", outcome.Elapsed)
	local failureCode = LoadingPolicy.dataFailureCode(outcome.Status, outcome.Data ~= nil)
	log("DataOpen", {
		RequestedAreaId = requestedAreaId,
		RequestedStage = requestedStage,
		OpenResult = outcome.Status,
		OpenReason = outcome.Reason,
		Elapsed = outcome.Elapsed,
		Result = failureCode or "ok",
	})

	local canContinue = LoadingPolicy.canContinueEntry(entryId, entryId, failed, owner.Parent ~= nil)
	if not canContinue or failureCode ~= nil or outcome.Data == nil then
		if not failed then
			LoadingGateService.fail(token, "LD-DATA", DATA_FAILURE_MESSAGE, {
				RequestedAreaId = requestedAreaId,
				RequestedStage = requestedStage,
				OpenResult = outcome.Status,
				OpenReason = outcome.Reason,
				Elapsed = outcome.Elapsed,
			})
		end
		return false
	end

	serverDataReady = true
	publish("ServerDataReady", true)
	log("ServerDataReady", {
		Result = "ok",
		RequestedAreaId = requestedAreaId,
		RequestedStage = requestedStage,
		OpenResult = outcome.Status,
		Elapsed = outcome.Elapsed,
	})
	return true
end

-- Studio 테스트 입장은 저장 문서 없이 요청 지역을 확정합니다. 라이브 입장에서는 쓰지 않습니다.
function LoadingGateService.markStudioDataReady(token: number): boolean
	if token ~= currentToken or failed then
		return false
	end
	serverDataReady = true
	publish("DataOpenResult", "StudioTest")
	publish("DataWaitSeconds", 0)
	publish("ServerDataReady", true)
	log("DataOpen", {
		RequestedAreaId = requestedAreaId,
		RequestedStage = requestedStage,
		OpenResult = "StudioTest",
		Elapsed = 0,
		Result = "ok",
	})
	return true
end

function LoadingGateService.confirmEntry(token: number, owner: Player, areaId: number, stage: number): boolean
	if not entryStillCurrent(token, owner) or not serverDataReady or confirmedAreaId ~= nil then
		return false
	end

	confirmedAreaId = areaId
	confirmedStage = stage
	publish("AreaId", areaId)
	publish("Stage", stage)
	publish("ConfirmedAreaId", areaId)
	publish("ConfirmedStage", stage)
	local assetAreaId = AreaData.getAssetAreaId(areaId)
	publish("AreaFolderName", `Area{assetAreaId}`)
	log("EntryConfirmed", {
		RequestedAreaId = requestedAreaId,
		RequestedStage = requestedStage,
		AreaId = areaId,
		Stage = stage,
		OpenResult = folder():GetAttribute("DataOpenResult"),
		Result = "ok",
	})
	return true
end

function LoadingGateService.attachMatch(token: number, owner: Player): boolean
	if not entryStillCurrent(token, owner) or not serverDataReady then
		return false
	end
	return confirmedAreaId ~= nil and confirmedStage ~= nil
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

function LoadingGateService.fail(token: number, code: string, message: string, extra: { [string]: any }?)
	if token ~= currentToken or failed or approved then
		return
	end
	failed = true
	publish("FailureCode", code)
	publish("FailureMessage", message)
	publish("Phase", "Failed")
	local fields: { [string]: any } = {
		Result = code,
		Detail = message,
		RequestedAreaId = requestedAreaId,
		RequestedStage = requestedStage,
	}
	if extra ~= nil then
		for key, value in extra do
			fields[key] = value
		end
	end
	if confirmedAreaId ~= nil and confirmedStage ~= nil then
		fields.AreaId = confirmedAreaId
		fields.Stage = confirmedStage
	end
	log("Failed", fields)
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
