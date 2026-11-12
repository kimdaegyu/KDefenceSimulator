--!nonstrict
-- One Game server owns a match. MemoryStore is authoritative; client consent never chooses a destination.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")
local HttpService = game:GetService("HttpService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Rules = require(Shared.RaidPartyRules)
local Flow = require(Shared.RaidContinuationRules)
local SessionRules = require(Shared.GamePlaceSessionRules)
local Constants = require(Shared.Constants)
local TimeUtil = require(Shared.Util.TimeUtil)
local Store = require(script.Parent.RaidPartyStore)
local MatchService = require(script.Parent.RaidMatchService)
local PlayerData = require(script.Parent.PlayerDataService)
local Settlement = require(script.Parent.RaidSettlementService)
local Teleport = require(script.Parent.PlaceTeleportUtil)
local Lobby = require(script.Parent.LobbyTeleportService)
local Gate = require(script.Parent.RequestGate)
local OperationConfig = require(script.Parent.OperationConfigService)
local Service = {}
local match, snapshot, remote
local started = false
local busy = false
local moving = {}
local disconnected = {}
local nextPoll = 0
local gate = Gate.new({ Actions = { GetState = 0.5, Leave = 0.5, Retry = 0.5, Lobby = 0.5, Answer = 0.3, TeleportGuiReady = 0 },
	Capacity = 12, RefillPerSecond = 3, MaxActionLength = 24, Clock = os.clock })
local guiReady = {}
local waitForTeleportGuis
local function now() return TimeUtil.getCurrentUnixTime() end

local function retryBlocked(party)
	local ids = {}
	for _, member in party.Members do
		table.insert(ids, member.UserId)
	end
	OperationConfig.awaitSettled()
	return OperationConfig.combatBlockForUserIds(ids, match.AreaId, match.Stage) ~= nil
end

local function contains(party, userId)
	return party and party.State ~= "Closed" and Rules.findMember(party, userId) ~= nil
end

local function publish(party)
	snapshot = party
	for _, player in Players:GetPlayers() do
		local member = contains(party, player.UserId)
		player:SetAttribute("RaidPartyLeader", if member then party.LeaderUserId else 0)
		player:SetAttribute("RaidPartyActive", member == true)
		player:SetAttribute("RaidPartyBusy", member and party.Phase ~= "Result")
		player:SetAttribute("RaidPartyExpiresAt", if member then Rules.expiryOf(party) else 0)
		local vote = if member then party.Vote else nil
		local view = nil
		if vote and party.Phase == "Voting" then
			local rows = {}
			for _, entry in party.Members do
				table.insert(rows, { UserId = entry.UserId, Name = entry.DisplayName, Leader = entry.UserId == party.LeaderUserId,
					Answer = vote.Answers[tostring(entry.UserId)] })
			end
			view = { Id = vote.Id, Action = vote.Action, Deadline = vote.Deadline, Members = rows }
		end
		remote:FireClient(player, { Vote = view, Active = member == true })
	end
end

local function mutate(fn)
	local readOk, before = Store.getParty(match.PartyId)
	if not readOk then return false end
	if not before then publish(nil); return false end
	if before.State == "Closed" then publish(before); return false end
	if before.State ~= "Departed" or before.MatchId ~= match.MatchId then return false end
	local accepted = false
	local removed = {}
	local ok, stored = Store.updateParty(match.PartyId, Rules.storageTtl(before, now()), function(party)
		accepted = false
		removed = {}
		if not party or party.State ~= "Departed" or party.MatchId ~= match.MatchId then return nil end
		local expired, ids = Rules.expireIfDue(party, now())
		if expired then removed = ids; Rules.touch(party, now()); return party end
		accepted = fn(party) == true
		if accepted then Rules.touch(party, now()); return party end
		return nil
	end)
	if ok and stored then
		for _, id in removed do Store.releaseMember(id, match.PartyId) end
		if stored.State == "Closed" then
			Store.indexRemove(match.PartyId)
			Store.retainParty(stored.Id, stored.Version, Rules.storageTtl(stored, now()))
		end
		publish(stored)
	end
	return ok and accepted
end

local function personalLobby(player)
	if player.Parent then
		waitForTeleportGuis({ player }, "Lobby")
		if player.Parent then
			Lobby.returnToLobby(player)
		end
	end
end

local function leave(player)
	if not moving[player] then
		mutate(function(party) return Flow.remove(party, player.UserId, now()) end)
		Store.releaseMember(player.UserId, match.PartyId)
	end
	task.spawn(personalLobby, player)
	return true
end

local function applyTransferRoute(options, transfer)
	local route = SessionRules.routeOf(transfer)
	if route == nil then
		return false
	end
	if route.Field == "ReservedServerId" then
		options.ReservedServerId = route.Value
	else
		options.ReservedServerAccessCode = route.Value
	end
	return true
end

local function transferOptions(transfer)
	local options = Instance.new("TeleportOptions")
	if not applyTransferRoute(options, transfer) then
		return nil
	end
	options:SetTeleportData({ RaidPartyId = match.PartyId, RaidTransferId = transfer.Id,
		RaidMatchId = transfer.MatchId, AreaId = match.AreaId, Stage = match.Stage,
		RaidSpawnAreaId = match.AreaId, ReturnPlaceId = Constants.PlaceId.Lobby,
		GameSessionId = transfer.MatchId })
	return options
end

local send
local function queueTransfer(player, record)
	if record.Pending or record.Attempts >= SessionRules.MaxTravelAttempts or now() >= record.Transfer.Deadline then
		return
	end
	record.Pending = true
	task.delay(3, function()
		if moving[player] ~= record then
			return
		end
		record.Pending = false
		send(player, record.Transfer)
	end)
end

local function markMoving(player, transfer)
	local record = moving[player]
	if not record then
		record = { Transfer = transfer, Attempts = 0, Running = false, Pending = false }
		moving[player] = record
	end
	return record
end

local function finishMoving(player, record)
	if moving[player] == record then
		record.Running = false
		record.Pending = false
	end
end

waitForTeleportGuis = function(players, actionName)
	for _, player in players do
		if player.Parent and remote ~= nil then
			guiReady[player] = false
			remote:FireClient(player, { Travel = actionName })
		end
	end
	local deadline = os.clock() + Constants.Loading.TeleportGuiAckSeconds
	while os.clock() < deadline do
		local waiting = false
		for _, player in players do
			if player.Parent and guiReady[player] ~= true then
				waiting = true
				break
			end
		end
		if not waiting then
			break
		end
		task.wait(0.05)
	end
end

local function openLobbyOptions(transfer)
	local options = Instance.new("TeleportOptions")
	options:SetTeleportData({
		RaidPartyId = match.PartyId,
		RaidTransferId = transfer.Id,
		RaidMatchId = transfer.MatchId,
		AreaId = match.AreaId,
		Stage = match.Stage,
		RaidSpawnAreaId = match.AreaId,
		ReturnPlaceId = Constants.PlaceId.Lobby,
		GameSessionId = transfer.MatchId,
	})
	return options
end

-- 약속한 로비가 닫혀 있으면 열려 있는 로비로 가고, 그것도 없으면 새 로비 서버를 만듭니다.
local function teleportToLobby(players, transfer, attempts)
	if #players == 0 or transfer.LobbyFallback == "exhausted" then
		return false, nil
	end
	local ok, err = false, nil
	if transfer.LobbyFallback == nil then
		local reserved = transferOptions(transfer)
		if reserved == nil then
			return false, nil
		end
		ok, err = Teleport.teleportAsync(transfer.PlaceId, players, reserved, attempts)
		if ok or not SessionRules.destinationMissing(nil, err) then
			return ok, err
		end
		transfer.LobbyFallback = "public"
		warn(`[RaidContinuation] 돌아갈 로비 서버가 없어 다른 로비로 보냅니다: {err}`)
	end
	if transfer.LobbyFallback == "public" then
		ok, err = Teleport.teleportAsync(Constants.PlaceId.Lobby, players, openLobbyOptions(transfer), 1)
		if ok or not SessionRules.destinationMissing(nil, err) then
			return ok, err
		end
		transfer.LobbyFallback = "exhausted"
		warn(`[RaidContinuation] 열려 있는 로비가 없어 새 로비 서버를 만듭니다: {err}`)
		local created = openLobbyOptions(transfer)
		created.ReservedServerId = HttpService:GenerateGUID(false)
		return Teleport.teleportAsync(Constants.PlaceId.Lobby, players, created, 1)
	end
	return false, err
end

-- 동의한 멤버를 한 번의 TeleportAsync 로 같은 예약 로비에 보냅니다.
-- 멤버마다 동시에 호출하면 텔레포트가 거절되고 '이동에 실패했습니다' 가 납니다.
local function sendTogether(players, transfer)
	local targets = {}
	for _, player in players do
		if player.Parent and now() < transfer.Deadline then
			local record = markMoving(player, transfer)
			if not record.Running and record.Attempts < SessionRules.MaxTravelAttempts then
				record.Running = true
				record.Pending = true
				record.Attempts += 1
				table.insert(targets, player)
			end
		end
	end
	if #targets == 0 then
		return
	end
	task.spawn(function()
		Settlement.awaitPending(15)
		local saving = #targets
		local saved: { [Player]: boolean } = {}
		for _, player in targets do
			task.spawn(function()
				if player.Parent then
					saved[player] = PlayerData.saveNowAwaitStatus(player, 20) == "Saved"
				end
				saving -= 1
			end)
		end
		local saveDeadline = os.clock() + 22
		while saving > 0 and os.clock() < saveDeadline do
			task.wait(0.1)
		end
		local present = {}
		local blocked = saving > 0
		for _, player in targets do
			if player.Parent and now() < transfer.Deadline then
				if saved[player] == true then
					table.insert(present, player)
				else
					blocked = true
				end
			end
		end
		-- 한 명이라도 저장이 확정되지 않으면 아무도 보내지 않습니다.
		if blocked then
			for _, player in targets do
				local record = moving[player]
				finishMoving(player, record)
				if player.Parent and record then
					remote:FireClient(player, { Error = "데이터 저장이 확인되지 않아 이동을 보류했습니다. 다시 연결합니다." })
					queueTransfer(player, record)
				end
			end
			return
		end
		local ok, err = false, nil
		if #present > 0 then
			waitForTeleportGuis(present, transfer.Action)
			local stillReady = {}
			for _, player in present do
				if player.Parent and now() < transfer.Deadline and PlayerData.saveNowAwaitStatus(player, 0) == "Saved" then
					table.insert(stillReady, player)
				end
			end
			if #stillReady ~= #present then
				for _, player in targets do
					local record = moving[player]
					finishMoving(player, record)
					if player.Parent and record then
						remote:FireClient(player, { Error = "데이터 저장이 확인되지 않아 이동을 보류했습니다. 다시 연결합니다." })
						queueTransfer(player, record)
					end
				end
				return
			end
			ok, err = teleportToLobby(stillReady, transfer, 3)
			present = stillReady
		end
		for _, player in targets do
			finishMoving(player, moving[player])
		end
		if ok then
			return
		end
		warn(`[RaidContinuation] 로비 동시 이동 실패: {err}`)
		for _, player in present do
			if player.Parent then
				waitForTeleportGuis({ player }, transfer.Action)
			end
			local alone = player.Parent and teleportToLobby({ player }, transfer, 1)
			local record = moving[player]
			if not alone and record then
				remote:FireClient(player, { Error = "이동에 실패했습니다. 같은 목적지로 다시 연결합니다." })
				queueTransfer(player, record)
			end
		end
	end)
end

send = function(player, transfer)
	if not player.Parent or now() >= transfer.Deadline then return end
	local record = markMoving(player, transfer)
	if record.Running or record.Pending or record.Attempts >= SessionRules.MaxTravelAttempts then return end
	record.Running = true
	record.Pending = true
	record.Attempts += 1
	task.spawn(function()
		local options = transferOptions(transfer)
		if options == nil then
			finishMoving(player, record)
			return
		end
	-- 정산 뒤에 저장을 확인합니다. 미확정이면 로비로도 바로 보내지 않습니다.
	Settlement.awaitPending(15)
	local saveStatus = PlayerData.saveNowAwaitStatus(player, 20)
	if transfer.Action == "Retry" and snapshot ~= nil and retryBlocked(snapshot) then
		finishMoving(player, record)
		mutate(function(party)
			if party.Phase ~= "Moving" or not party.Transfer or party.Transfer.Id ~= transfer.Id then return false end
			party.Phase = "Result"
			party.Transfer = nil
			return true
		end)
		remote:FireClient(player, { Error = "지금은 다음 전투를 시작할 수 없습니다." })
		return
	end
	local ok = false
	local travelReady = player.Parent and now() < transfer.Deadline and saveStatus == "Saved"
	-- 시도 한도까지 저장이 안 되면 로비에 남지 않도록 그때만 퇴장 저장에 맡기고 보냅니다.
	if not travelReady and transfer.Action == "Lobby" and record.Attempts >= SessionRules.MaxTravelAttempts
		and player.Parent and now() < transfer.Deadline then
		warn(`[RaidContinuation] {player.Name} 저장이 확인되지 않았지만 로비 복귀 한도를 넘겨 이동을 진행합니다.`)
		travelReady = true
	end
	if travelReady then
			waitForTeleportGuis({ player }, transfer.Action)
			if transfer.Action == "Lobby" then
				ok = teleportToLobby({ player }, transfer, 1)
			else
				ok = Teleport.teleportAsync(transfer.PlaceId, { player }, options, 1)
			end
		end
		finishMoving(player, record)
		if not ok and moving[player] == record then
			remote:FireClient(player, { Error = "이동에 실패했습니다. 같은 목적지로 다시 연결합니다." })
			queueTransfer(player, record)
		end
	end)
end

local function finalize()
	if busy or not snapshot or snapshot.Phase ~= "Voting" then return end
	local accepted = Flow.finish(snapshot, now())
	if accepted == nil then return end
	busy = true
	local voteId = snapshot.Vote.Id
	local action = snapshot.Vote.Action
	local timedOut = {}
	local claimed = mutate(function(party)
		timedOut = {}
		if not party.Vote or party.Vote.Id ~= voteId then return false end
		local yes, no = Flow.finish(party, now())
		if not yes then return false end
		for _, id in no do Flow.remove(party, id, now()); table.insert(timedOut, id) end
		party.Phase = "Preparing"
		return true
	end)
	if not claimed then busy = false; return end
	local preparedParty = snapshot
	if action == "Retry" and preparedParty ~= nil and retryBlocked(preparedParty) then
		mutate(function(party)
			if party.Phase ~= "Preparing" then return false end
			party.Phase = "Result"
			party.Vote = nil
			return true
		end)
		for _, player in Players:GetPlayers() do
			remote:FireClient(player, { Error = "지금은 다음 전투를 시작할 수 없습니다." })
		end
		busy = false
		return
	end
	for _, id in timedOut do
		Store.releaseMember(id, match.PartyId)
		local player = Players:GetPlayerByUserId(id)
		if player then task.spawn(personalLobby, player) end
	end
	-- Finish/remove happens under the same party version before any destination is committed.
	local placeId = if action == "Retry" then Constants.PlaceId.Game else Constants.PlaceId.Lobby
	local serverOk, serverId = pcall(function()
		return HttpService:GenerateGUID(false)
	end)
	if not serverOk or typeof(serverId) ~= "string" or serverId == "" then
		mutate(function(party)
			if party.Phase ~= "Preparing" then return false end
			party.Phase = "Result"; party.Vote = nil; return true
		end)
		for _, player in Players:GetPlayers() do remote:FireClient(player, { Error = "목적지 준비에 실패했습니다. 다시 선택해 주세요." }) end
		busy = false
		return
	end
	local transfer = { Id = HttpService:GenerateGUID(false), Action = action, PlaceId = placeId,
		ReservedServerId = serverId, PrivateServerId = serverId, Deadline = now() + Flow.TransferSeconds,
		MatchId = if action == "Retry" then HttpService:GenerateGUID(false) else match.MatchId }
	local roster = {}
	for _, member in preparedParty.Members do
		if preparedParty.Vote.Answers[tostring(member.UserId)] == "Yes" then
			table.insert(roster, { UserId = member.UserId, Name = member.DisplayName, Slot = #roster + 1 })
		end
	end
	local storedMatch = true
	if action == "Retry" then
		local allowed = {}
		for _, entry in roster do
			table.insert(allowed, entry.UserId)
		end
		storedMatch = Store.setMatch({ MatchId = transfer.MatchId, PartyId = match.PartyId, AreaId = match.AreaId,
			Stage = match.Stage, Roster = roster, ReservedServerId = serverId, PrivateServerId = serverId,
			PlaceId = placeId, Kind = "Raid", AllowedUserIds = allowed, ArrivedUserIds = {},
			State = "Departing", CreatedAt = now(), ArrivalDeadline = now() + SessionRules.ArrivalWindowSeconds,
			ExpiresAt = now() + SessionRules.SessionTtlSeconds, AttemptKey = transfer.MatchId })
			and Store.setServerMatch(serverId, transfer.MatchId)
	end
	if not storedMatch then
		mutate(function(party)
			if party.Phase ~= "Preparing" then return false end
			party.Phase = "Result"; party.Vote = nil; return true
		end)
		for _, player in Players:GetPlayers() do remote:FireClient(player, { Error = "목적지 준비에 실패했습니다. 다시 선택해 주세요." }) end
		busy = false
		return
	end
	local rejected = {}
	local committed = mutate(function(party)
		rejected = {}
		if party.Phase ~= "Preparing" or not party.Vote or party.Vote.Id ~= voteId then return false end
		local answers = party.Vote.Answers
		-- Preparing 인 채로 멤버를 빼면 목적지 준비가 취소됩니다. 이동 확정 뒤에 비동의만 제외합니다.
		party.Phase = "Moving"
		for _, member in table.clone(party.Members) do
			if answers[tostring(member.UserId)] ~= "Yes" then
				table.insert(rejected, member.UserId); Flow.remove(party, member.UserId, now())
			end
		end
		party.Vote = nil; party.Transfer = transfer
		party.MatchId = transfer.MatchId; party.Roster = roster; party.DepartedAt = now()
		return true
	end)
	if committed then
		for _, id in rejected do
			Store.releaseMember(id, match.PartyId)
			local player = Players:GetPlayerByUserId(id)
			if player then task.spawn(personalLobby, player) end
		end
		local travellers = {}
		for _, entry in roster do
			local player = Players:GetPlayerByUserId(entry.UserId)
			if player then
				table.insert(travellers, player)
			end
		end
		if action == "Lobby" then
			sendTogether(travellers, transfer)
		else
			for _, player in travellers do
				send(player, transfer)
			end
		end
	end
	busy = false
end

local startFailed = false
local abortTransfer = nil
local abortNotified = false
local lobbyReturnStarted = false

local function presentMembers()
	local list = {}
	local party = snapshot
	if party == nil then
		return list
	end
	for _, member in party.Members do
		local player = Players:GetPlayerByUserId(member.UserId)
		if player ~= nil and player.Parent ~= nil then
			table.insert(list, player)
		end
	end
	return list
end

local function makeLobbyTransfer()
	local serverId = HttpService:GenerateGUID(false)
	return {
		Id = HttpService:GenerateGUID(false),
		Action = "Lobby",
		PlaceId = Constants.PlaceId.Lobby,
		ReservedServerId = serverId,
		PrivateServerId = serverId,
		Deadline = now() + Flow.TransferSeconds,
		MatchId = match.MatchId,
	}
end

local function commitLobbyTransfer(transfer): boolean
	local committed = mutate(function(party)
		if party.MatchId ~= match.MatchId or party.State ~= "Departed" then
			return false
		end
		if party.Phase == "Moving" or party.Phase == "Preparing" or party.Phase == "Voting" then
			return false
		end
		party.Phase = "Moving"
		party.Transfer = transfer
		party.Vote = nil
		return true
	end)
	return committed == true
end

function Service.joinAbortedReturn(player)
	if not startFailed or abortTransfer == nil or player.Parent == nil or now() >= abortTransfer.Deadline then
		return false
	end
	send(player, abortTransfer)
	return true
end

function Service.abortUnstarted(reason: string): boolean
	if MatchService.isStarted ~= nil and MatchService.isStarted() then
		return false
	end
	if startFailed then
		return true
	end
	local claimed = false
	local ok = Store.updateMatch(match.MatchId, function(old)
		claimed = false
		if typeof(old) ~= "table" then
			return nil
		end
		if old.State == "Active" or old.StartedAt ~= nil then
			return nil
		end
		if old.State == "Ended" then
			claimed = old.StartedAt == nil
			return nil
		end
		old.State = "Ended"
		old.Result = reason
		old.EndedAt = now()
		claimed = true
		return old
	end)
	if not ok or not claimed or (MatchService.isStarted ~= nil and MatchService.isStarted()) then
		return false
	end
	startFailed = true
	abortTransfer = makeLobbyTransfer()
	if MatchService.setStartFailureHandler ~= nil then
		MatchService.setStartFailureHandler(function(player)
			return Service.joinAbortedReturn(player)
		end)
	end
	local committed = commitLobbyTransfer(abortTransfer)
	if MatchService.markEnded ~= nil then
		MatchService.markEnded(reason)
	end
	if committed then
		sendTogether(presentMembers(), abortTransfer)
		if not abortNotified and remote ~= nil then
			abortNotified = true
			for _, player in Players:GetPlayers() do
				remote:FireClient(player, { Error = "서버 업데이트로 전투를 시작하지 못했습니다. 파티와 함께 로비로 돌아갑니다." })
			end
		end
	end
	return true
end

function Service.returnTogetherToLobby(): boolean
	if startFailed or lobbyReturnStarted then
		return true
	end
	if MatchService.isEnded == nil or not MatchService.isEnded() then
		return false
	end
	if snapshot ~= nil and (snapshot.Phase == "Moving" or snapshot.Phase == "Preparing" or snapshot.Phase == "Voting") then
		return false
	end
	local transfer = makeLobbyTransfer()
	if not commitLobbyTransfer(transfer) then
		return false
	end
	lobbyReturnStarted = true
	sendTogether(presentMembers(), transfer)
	return true
end

function Service.init(resolvedMatch)
	if started then return end
	started = true; match = resolvedMatch
	remote = Instance.new("RemoteEvent"); remote.Name = "RaidContinuation"; remote.Parent = ReplicatedStorage
	Lobby.setPartyExitHandler(function(player)
		if gate:check(player, "Leave") then
			leave(player)
		else
			task.spawn(personalLobby, player)
		end
	end)
	mutate(function(party)
		party.Phase = "InRaid"; party.Vote = nil
		for _, member in party.Members do
			member.SeenAt = now(); member.Connected = Players:GetPlayerByUserId(member.UserId) ~= nil
			member.DisconnectedAt = if member.Connected then 0 else now()
		end
		return true
	end)
	remote.OnServerEvent:Connect(function(player, action, payload)
		if not gate:check(player, action) then return end
		if action == "TeleportGuiReady" then
			guiReady[player] = true
			return
		end
		if action == "GetState" then publish(snapshot); return end
		if action == "Leave" then
			if not leave(player) then remote:FireClient(player, { Error = "파티 상태를 변경하지 못했습니다. 잠시 후 다시 눌러 주세요." }) end
			return
		end
		if not MatchService.isEnded() or moving[player] then return end
		if action == "Retry" or action == "Lobby" then
			local id = HttpService:GenerateGUID(false)
			mutate(function(party) return Flow.begin(party, player.UserId, action, id, now()) end)
		elseif action == "Answer" and typeof(payload) == "table" and typeof(payload.Id) == "string"
			and typeof(payload.Accept) == "boolean" then
			local ok = mutate(function(party)
				if not Flow.answer(party, player.UserId, payload.Id, payload.Accept, now()) then return false end
				if not payload.Accept then Flow.remove(party, player.UserId, now()) end
				return true
			end)
			if ok and not payload.Accept then
				Store.releaseMember(player.UserId, match.PartyId); task.spawn(personalLobby, player)
			end
		end
		finalize()
	end)
	Players.PlayerAdded:Connect(function(player)
		if now() >= match.CreatedAt + Flow.TransferSeconds then return end
		disconnected[player.UserId] = nil
		mutate(function(party)
			local member = Rules.findMember(party, player.UserId)
			if not member then return false end
			Rules.markConnected(party, player.UserId, now()); return true
		end)
	end)
	Players.PlayerRemoving:Connect(function(player)
		gate:forget(player)
		if moving[player] then moving[player] = nil; return end
		disconnected[player.UserId] = now()
		mutate(function(party)
			local member = Rules.findMember(party, player.UserId)
			if not member then return false end
			member.Connected = false; member.DisconnectedAt = now()
			if party.LeaderUserId == player.UserId then
				Rules.delegate(party)
				if party.Phase == "Voting" or party.Phase == "Preparing" then party.Phase = "Result"; party.Vote = nil end
			end
			return true
		end)
	end)
	TeleportService.TeleportInitFailed:Connect(function(player, _, _, _, options)
		local record = moving[player]
		local data = if options then options:GetTeleportData() else nil
		if record and typeof(data) == "table" and data.RaidTransferId == record.Transfer.Id then
			queueTransfer(player, record)
		end
	end)
	task.spawn(function()
		while true do
			task.wait(1)
			if snapshot and snapshot.Phase == "InRaid" and MatchService.isEnded() then nextPoll = 0 end
			if now() >= nextPoll then
				nextPoll = now() + 8
				local removed = {}
				mutate(function(party)
					removed = {}
					if party.Phase == "Moving" or party.Phase == "Preparing" then return false end
					if MatchService.isEnded() and party.Phase == "InRaid" then
						party.Phase = "Result"; party.LastActivityAt = now()
					end
					for _, member in table.clone(party.Members) do
						if Players:GetPlayerByUserId(member.UserId) then member.SeenAt = now()
						elseif now() - (disconnected[member.UserId] or member.DisconnectedAt or member.SeenAt) >= Flow.TransferSeconds then
							Flow.remove(party, member.UserId, now()); table.insert(removed, member.UserId)
						end
					end
					return true
				end)
				for _, id in removed do Store.releaseMember(id, match.PartyId); disconnected[id] = nil end
			end
			local updateOk, updateService = pcall(function()
				return require(script.Parent.ServerUpdateService)
			end)
			if updateOk and updateService.wantsRestartLobby ~= nil and updateService.wantsRestartLobby() then
				Service.returnTogetherToLobby()
			end
			finalize()
			for player, record in moving do
				if now() >= record.Transfer.Deadline then
					moving[player] = nil
					-- Conditional removal: a destination may already have advanced the party.
					local ok, party = Store.getParty(match.PartyId)
					if ok and party then
						local _, updated = Store.updateParty(match.PartyId, Rules.storageTtl(party, now()), function(current)
							if not current or not current.Transfer or current.Transfer.Id ~= record.Transfer.Id then return nil end
							if Flow.remove(current, player.UserId, now()) then Rules.touch(current, now()); return current end
							return nil
						end)
						if updated then publish(updated) end
					end
					Store.releaseMember(player.UserId, match.PartyId)
					player:SetAttribute("RaidPartyActive", false)
					task.spawn(personalLobby, player)
				end
			end
		end
	end)
	game:BindToClose(function()
		-- Normal transfers changed MatchId/Phase already; only abandon this server's own battle.
		local ok, party = Store.getParty(match.PartyId)
		if ok and party then
			local closedIds = {}
			local saved = Store.updateParty(match.PartyId, Rules.Config.ClosedKeepSeconds, function(current)
				closedIds = {}
				if not current or current.MatchId ~= match.MatchId or current.Phase == "Moving"
					or current.State == "Waiting" or current.State == "Closed" then return nil end
				for _, member in table.clone(current.Members) do
					table.insert(closedIds, member.UserId); Flow.remove(current, member.UserId, now())
				end
				Rules.touch(current, now()); return current
			end)
			if saved then for _, id in closedIds do Store.releaseMember(id, match.PartyId) end end
		end
		Store.updateMatch(match.MatchId, function(old)
			if not old or old.OwnerJobId ~= game.JobId then return nil end
			old.State = "Ended"; old.EndedAt = now(); return old
		end)
	end)
end

return Service
