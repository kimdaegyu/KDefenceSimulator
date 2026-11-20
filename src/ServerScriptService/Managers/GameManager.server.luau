--!strict
--[[
	GameManager (Server)
	역할: 매치 흐름을 총괄하고 Managers·Services를 초기화합니다.
]]

local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local StatUtil = require(Util:WaitForChild("StatUtil"))
local AreaProgress = require(Shared:WaitForChild("AreaProgress"))
local DeckRules = require(Util:WaitForChild("DeckRules"))
local Constants = require(Shared:WaitForChild("Constants"))
local IngameConstants = require(Shared:WaitForChild("IngameConstants"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local Enums = require(Shared:WaitForChild("Enums"))
local AreaData = require(Shared:WaitForChild("Data"):WaitForChild("AreaData"))
local GamePlaceSessionRules = require(Shared:WaitForChild("GamePlaceSessionRules"))

local Managers = ServerScriptService:WaitForChild("Managers")
local Services = ServerScriptService:WaitForChild("Services")

local UnitManager = require(Managers:WaitForChild("UnitManager"))
local DeckManager = require(Managers:WaitForChild("DeckManager"))
local PlacementManager = require(Managers:WaitForChild("PlacementManager"))
local CostManager = require(Managers:WaitForChild("CostManager"))
local CombatService = require(Services:WaitForChild("CombatService"))
local InGameService = require(Services:WaitForChild("InGameService"))
local MovementService = require(Services:WaitForChild("MovementService"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local TargetingService = require(Services:WaitForChild("TargetingService"))
local TeamService = require(Services:WaitForChild("TeamService"))
local CollisionService = require(Services:WaitForChild("CollisionService"))
local LobbyTeleportService = require(Services:WaitForChild("LobbyTeleportService"))
local AreaTeleportService = require(Services:WaitForChild("AreaTeleportService"))
local LoadingGateService = require(Services:WaitForChild("LoadingGateService"))
local AuraService = require(Services:WaitForChild("AuraService"))
local StudioCheatService = require(Services:WaitForChild("StudioCheatService"))
local ProjectileService = require(Services:WaitForChild("ProjectileService"))
local FreeOrbService = require(Services:WaitForChild("FreeOrbService"))
local RaidMatchService = require(Services:WaitForChild("RaidMatchService"))
local RaidSettlementService = require(Services:WaitForChild("RaidSettlementService"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))
local GamePlaceAdmissionService = require(Services:WaitForChild("GamePlaceAdmissionService"))
local PersonalMatchRestartService = require(Services:WaitForChild("PersonalMatchRestartService"))

local GameManager = {}

-- 레이드 파티 예약 서버 입장입니다. 지역·스테이지·명단은 로비가 확정한 매치 기록만 씁니다.
-- 일부만 도착해도 시작하고, 승인 전에 오너가 나가면 다음 명단 유저가 오너를 이어받습니다.
local function runRaidPartyEntry(match: RaidMatchService.Match)
	RaidMatchService.processPresentPlayers()
	if RaidMatchService.isEnded() then
		return
	end
	RaidMatchService.waitForArrivals(RaidMatchService.ARRIVAL_WAIT_SECONDS)
	local owner = RaidMatchService.waitForAnyRosterPlayer(120)
	if owner == nil then
		warn(`[GameManager] 레이드 매치 {match.MatchId} 에 도착한 명단 유저가 없어 종료합니다.`)
		RaidMatchService.markEnded("Abandoned")
		return
	end
	LoadingGateService.setOwnerHandoff(function(leaving: Player): Player?
		return RaidMatchService.pickOwner(leaving)
	end)
	local entryToken = LoadingGateService.openEntry(owner, match.AreaId, match.Stage)
	local current: Player = owner
	while true do
		local outcome = PlayerDataService.waitForOpen(current, Constants.Loading.ServerDataTimeoutSeconds)
		local latest = LoadingGateService.getOwner()
		if latest ~= nil and latest ~= current and latest.Parent ~= nil and not LoadingGateService.isFailed() then
			current = latest
			continue
		end
		if not LoadingGateService.completeDataWait(entryToken, current, outcome) or current.Parent == nil then
			RaidMatchService.markEnded("LoadFailed")
			return
		end
		break
	end
	local starter = LoadingGateService.getOwner() or current
	local rosterIds: { number } = {}
	for _, entry in match.Roster do
		table.insert(rosterIds, entry.UserId)
	end
	OperationConfigService.awaitSettled()
	local ServerUpdateService = require(Services:WaitForChild("ServerUpdateService"))
	local ServerUpdateRules = require(Shared:WaitForChild("ServerUpdateRules"))
	local operationBlocked = OperationConfigService.combatBlockForUserIds(rosterIds, match.AreaId, match.Stage) ~= nil
	local disposition = ServerUpdateRules.raidStartDisposition({
		CombatStarted = RaidMatchService.isStarted(),
		Draining = ServerUpdateService.isDraining(),
		RestartBlocks = ServerUpdateService.blocksNewMatch(Constants.getMatchDurationSeconds("Raid")),
		OperationBlocked = operationBlocked,
	})
	if disposition == "Abort" then
		LoadingGateService.fail(entryToken, "LD-OPERATION", "지금은 전투를 시작할 수 없습니다.")
		local reason = if ServerUpdateService.isDraining()
			then "Update"
			elseif ServerUpdateService.blocksNewMatch(Constants.getMatchDurationSeconds("Raid")) then "Restart"
			else "Operation"
		local continuation = require(Services:WaitForChild("RaidContinuationService"))
		if continuation.abortUnstarted(reason) ~= true then
			warn(`[GameManager] 레이드 {match.MatchId} 시작 실패를 파티에 반영하지 못했습니다.`)
		end
		return
	end
	if not LoadingGateService.confirmEntry(entryToken, starter, match.AreaId, match.Stage) then
		RaidMatchService.markEnded("LoadFailed")
		return
	end
	local allowedIds = {}
	for _, entry in match.Roster do
		table.insert(allowedIds, entry.UserId)
	end
	local decision = GamePlaceSessionRules.evaluate({
		Record = {
			Kind = "Raid",
			PrivateServerId = match.PrivateServerId,
			PlaceId = game.PlaceId,
			AllowedUserIds = allowedIds,
			State = "Departing",
			CreatedAt = match.CreatedAt,
			ArrivalDeadline = match.ArrivalDeadline,
		},
		UserId = starter.UserId,
		PlaceId = game.PlaceId,
		PrivateServerId = game.PrivateServerId,
		PrivateServerOwnerId = game.PrivateServerOwnerId,
		Now = workspace:GetServerTimeNow(),
		AlreadyArrived = RaidMatchService.hasArrived(starter.UserId),
		CombatStarted = false,
	})
	if not decision.Admit or not decision.StartCombat then
		LoadingGateService.fail(entryToken, "LD-ENTRY", "이 전투에 입장할 수 없습니다.")
		return
	end
	if InGameService.init(match.AreaId, match.Stage, starter, entryToken) == true then
		RaidMatchService.markStarted()
	else
		RaidMatchService.markEnded("LoadFailed")
	end
end

function GameManager.init()
	StatUtil.init()
	-- 다른 시스템이 유저 데이터를 참조하기 전에 로드가 시작되도록 가장 먼저 초기화합니다.
	PlayerDataService.setApplyDefaultAuraOnLoad(true)
	require(Services:WaitForChild("PlayerMoveSpeedService")).init()
	require(Services:WaitForChild("AdminTestSessionService")).init()
	PlayerDataService.init()
	OperationConfigService.init("Game")
	require(Services:WaitForChild("TitleService")).init()
	require(Services:WaitForChild("DialogueCueService")).init("Game")
	require(Services:WaitForChild("SettingsService")).init()
	require(Services:WaitForChild("DeckService")).init()
	StudioCheatService.init()
	FreeOrbService.init()
	CollisionService.init()
	TeamService.init()
	CostManager.init()
	CombatService.init()
	ProjectileService.init()
	MovementService.init()
	TargetingService.init()
	UnitManager.init()
	AuraService.init()
	DeckManager.init()
	PlacementManager.init()
	LobbyTeleportService.init()
	AreaTeleportService.init()
	RaidSettlementService.init("Game")
	RaidMatchService.init()
	PersonalMatchRestartService.init()
	require(Services:WaitForChild("ServerUpdateService")).init("Game")

	-- 로비 Play 버튼이 넘긴 AreaId / Stage 는 요청값입니다. 확정은 열린 저장 데이터 이후입니다.
	task.spawn(function()
		local owner = Players:GetPlayers()[1]
		if owner == nil then
			owner = Players.PlayerAdded:Wait()
		end
		if owner.Parent == nil and game.PrivateServerId == "" then
			return
		end

		local raidPartyMatch = RaidMatchService.resolve(owner)
		if raidPartyMatch ~= nil then
			if not RaidMatchService.isEnded() then
				require(Services:WaitForChild("RaidContinuationService")).init(raidPartyMatch)
			end
			runRaidPartyEntry(raidPartyMatch)
			return
		end
		-- An expired/missing raid record must never fall through to ordinary fresh-game entry.
		local raidJoin = owner:GetJoinData().TeleportData
		if typeof(raidJoin) == "table" and raidJoin.RaidMatchId ~= nil then
			for _, stranded in Players:GetPlayers() do
				GamePlaceAdmissionService.reject(stranded, "Missing", "Raid")
			end
			Players.PlayerAdded:Connect(function(stranded)
				GamePlaceAdmissionService.reject(stranded, "Missing", "Raid")
			end)
			return
		end
		if owner.Parent == nil then
			return
		end

		local requestedAreaId = 1
		local requestedStage = 1
		local usedStudioTest = false

		if GamePlaceSessionRules.allowStudioBypass(
			RunService:IsStudio(),
			IngameConstants.StudioTest.Enabled,
			game.PrivateServerId
		) then
			requestedAreaId = math.max(1, math.floor(IngameConstants.StudioTest.AreaId))
			requestedStage = math.max(1, math.floor(IngameConstants.StudioTest.Stage))
			usedStudioTest = true
			owner:SetAttribute("EntryAdmitted", true)
		else
			local admitted = GamePlaceAdmissionService.waitForPersonal(120)
			local admittedOwner = admitted.Owner
			if not admitted.Ok or admittedOwner == nil or typeof(admitted.Record) ~= "table" then
				GamePlaceAdmissionService.rejectPresent(admitted.Reason)
				return
			end
			owner = admittedOwner
			owner:SetAttribute("EntryAdmitted", true)
			requestedAreaId = math.max(1, math.floor(tonumber(admitted.Record.AreaId) or 1))
			requestedStage = math.max(1, math.floor(tonumber(admitted.Record.Stage) or 1))
			local sessionId = admitted.Record.SessionId
			if typeof(sessionId) == "string" then
				GamePlaceAdmissionService.markPersonalArrived(sessionId, owner.UserId)
			end
			local sessionUserId = owner.UserId
			Players.PlayerAdded:Connect(function(joining)
				if joining.UserId == sessionUserId then
					GamePlaceAdmissionService.reject(joining, "Reconnect")
					return
				end
				GamePlaceAdmissionService.reject(joining, "NotAllowed")
			end)
		end

		local entryToken = LoadingGateService.openEntry(owner, requestedAreaId, requestedStage)
		local requestedArea = AreaData.getArea(requestedAreaId)
		if not usedStudioTest and requestedArea ~= nil and requestedArea.AreaType == Enums.AreaType.Raid then
			-- 레이드는 파티 출발로 열린 예약 서버에서만 시작합니다. 개인 입장 TeleportData 는 받지 않습니다.
			owner:SetAttribute("EntryAdmitted", false)
			LoadingGateService.fail(entryToken, "LD-PARTY", "레이드는 파티 대기실에서 출발해야 합니다.")
			GamePlaceAdmissionService.reject(owner, "NotAllowed")
			return
		end
		LoadingGateService.onApproved(function(approvedEntryId, approvedOwner, areaId, stage, token)
			if approvedOwner == nil then
				return
			end
			if token ~= entryToken or approvedOwner ~= owner or approvedOwner.Parent == nil then
				return
			end
			if not LoadingPolicy.shouldRecordFirstStageEntry({
				Approved = true,
				Failed = LoadingGateService.isFailed(),
				EntryId = approvedEntryId,
				CurrentEntryId = LoadingGateService.getEntryId(),
				OwnerUserId = owner.UserId,
				PlayerUserId = approvedOwner.UserId,
				PlayerPresent = true,
				AreaId = areaId,
				Stage = stage,
			}) then
				return
			end
			PlayerDataService.update(owner, function(draft)
				draft.Account.EnteredArea1Stage1 = true
			end)
		end)

		local function confirmAndStart(areaId: number, stage: number): boolean
			OperationConfigService.awaitSettled()
			local ServerUpdateService = require(Services:WaitForChild("ServerUpdateService"))
			if ServerUpdateService.isDraining() then
				-- 구버전 서버에서 새 개인전을 시작하지 않습니다. 진행 중 전투는 이 함수에 다시 들어오지 않습니다.
				task.spawn(ServerUpdateService.redirectPersonalArrival, owner, areaId, stage, function(message: string?)
					if owner.Parent == nil then return end
					if message == nil and not ServerUpdateService.isDraining() then
						task.spawn(confirmAndStart, areaId, stage)
					elseif message ~= nil then
						LoadingGateService.fail(entryToken, "LD-TELEPORT", message)
					end
				end)
				return false
			end
			local area = AreaData.getArea(areaId)
			local duration = Constants.getMatchDurationSeconds(if area ~= nil then area.AreaType else nil)
			if ServerUpdateService.blocksNewMatch(duration) then
				LoadingGateService.fail(entryToken, "LD-OPERATION", "서버 재시작이 가까워 새 전투를 시작하지 않습니다.")
				task.spawn(ServerUpdateService.returnAfterRestart, owner)
				return false
			end
			local blocked = OperationConfigService.combatBlockReason(owner, areaId, stage)
			if blocked ~= nil then
				LoadingGateService.fail(entryToken, "LD-OPERATION", "지금은 전투를 시작할 수 없습니다.")
				task.spawn(LobbyTeleportService.returnToLobby, owner)
				return false
			end
			if owner.Parent == nil or not LoadingGateService.confirmEntry(entryToken, owner, areaId, stage) then
				return false
			end
			if areaId ~= requestedAreaId or stage ~= requestedStage then
				warn(
					`[GameManager] 입장 불가 Area {requestedAreaId} Stage {requestedStage} 을 `
						.. `Area {areaId} Stage {stage} 로 보정했습니다.`
				)
			end
			return InGameService.init(areaId, stage, owner, entryToken) == true
		end

		if usedStudioTest then
			print(`[GameManager] StudioTest Area {requestedAreaId} Stage {requestedStage} 로 매치를 시작합니다.`)
			if not LoadingGateService.markStudioDataReady(entryToken) then
				return
			end
			confirmAndStart(requestedAreaId, requestedStage)
			return
		end

		local outcome = PlayerDataService.waitForOpen(owner, Constants.Loading.ServerDataTimeoutSeconds)
		if not LoadingGateService.completeDataWait(entryToken, owner, outcome) or owner.Parent == nil then
			return
		end
		local playerData = outcome.Data
		if playerData == nil then
			return
		end
		if not DeckRules.allowsEntry(playerData, requestedAreaId) then
			local required, equipped = DeckRules.entryCounts(playerData, requestedAreaId)
			LoadingGateService.fail(
				entryToken,
				DeckRules.ENTRY_BLOCK_CODE,
				DeckRules.entryBlockToken(required, equipped)
			)
			return
		end
		local confirmedAreaId, confirmedStage = AreaProgress.resolveMatchEntry(playerData, requestedAreaId, requestedStage)
		confirmAndStart(confirmedAreaId, confirmedStage)
	end)
end

GameManager.init()
