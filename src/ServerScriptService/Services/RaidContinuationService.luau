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
local gate = Gate.new({ Actions = { GetState = 0.5, Leave = 0.5, Retry = 0.5, Lobby = 0.5, Answer = 0.3 },
	Capacity = 12, RefillPerSecond = 3, MaxActionLength = 24, Clock = os.clock })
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
		Lobby.returnToLobby(player)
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
		for _, player in targets do
			task.spawn(function()
				if player.Parent then
					PlayerData.saveNowAwait(player, 15)
				end
				saving -= 1
			end)
		end
		local saveDeadline = os.clock() + 16
		while saving > 0 and os.clock() < saveDeadline do
			task.wait(0.1)
		end
		local present = {}
		for _, player in targets do
			if player.Parent and now() < transfer.Deadline then
				table.insert(present, player)
			end
		end
		local options = transferOptions(transfer)
		local ok, err = false, nil
		if options ~= nil and #present > 0 then
			ok, err = Teleport.teleportAsync(transfer.PlaceId, present, options, 3)
		end
		for _, player in targets do
			finishMoving(player, moving[player])
		end
		if ok then
			return
		end
		warn(`[RaidContinuation] 로비 동시 이동 실패: {err}`)
		for _, player in present do
			local one = transferOptions(transfer)
			local alone = one ~= nil and player.Parent and Teleport.teleportAsync(transfer.PlaceId, { player }, one, 1)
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
	-- 정산을 잠시 기다린 뒤 저장합니다. 로비 복귀는 저장이 늦어도 확정된 같은 예약 서버로 보냅니다.
	Settlement.awaitPending(15)
	local saved = PlayerData.saveNowAwait(player, 15)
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
	local travelReady = player.Parent and now() < transfer.Deadline and (saved or transfer.Action == "Lobby")
	if travelReady then
			ok = Teleport.teleportAsync(transfer.PlaceId, { player }, options, 1)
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
