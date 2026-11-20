--!nonstrict
-- 한 Game 서버가 한 경기를 맡습니다. 파티·경기·이동 요청은 분리하고, MemoryStore 의 조건부 갱신만 상태를 바꿉니다.
-- 로비 복귀는 원래 공개 서버로 돌아가지 않습니다. 공개 매칭은 같은 서버를 보장하지 않으므로
-- 동의 멤버가 모일 예약 로비를 이동마다 하나 만들고 ReservedServerId 로 다시 사용합니다.
-- TeleportAsync 가 성공하거나 출발 서버에서 나가도 도착으로 치지 않습니다. 도착 서버가 요청과 자격을 확인합니다.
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
local handoff = {}
local inflight = {}
local personalIntent = {}
local personalStarted = {}
local departDuringCall = {}
local disconnected = {}
local nextPoll = 0
local gate = Gate.new({ Actions = {
	GetState = 0.5, Leave = 0.5, Retry = 0.5, Lobby = 0.5, Answer = 0.3, RetryTravel = 0.4, TeleportGuiReady = 0,
}, Capacity = 12, RefillPerSecond = 3, MaxActionLength = 24, Clock = os.clock })
local guiReady = {}
local flight = { ActiveToken = 0, Running = false, Queued = false, Failed = false, TeleportAttempts = 0, SaveWaits = 0, TransferId = "" }
local waitForTeleportGuis
local function now() return TimeUtil.getCurrentUnixTime() end

local function privateServerId()
	local value = game.PrivateServerId
	return if typeof(value) == "string" then value else ""
end

local function retryBlocked(party)
	local ids = {}
	for _, member in party.Members do
		table.insert(ids, member.UserId)
	end
	OperationConfig.awaitSettled()
	return OperationConfig.combatBlockForUserIds(ids, match.AreaId, match.Stage) ~= nil
end

-- 리더만 찬성하고 나머지 전원이 거절하면 혼자 재도전하지 않습니다.
local function everyoneElseRejected(party)
	local vote = party.Vote
	if vote == nil or vote.Action ~= "Retry" or typeof(vote.Answers) ~= "table" then return false end
	local others = 0
	for key, answer in vote.Answers do
		if tonumber(key) ~= party.LeaderUserId then
			others += 1
			if answer ~= "No" then return false end
		end
	end
	return others > 0
end

local function contains(party, userId)
	return party and party.State ~= "Closed" and Rules.findMember(party, userId) ~= nil
end

local function publish(party)
	snapshot = party
	if remote == nil then return end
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

local function tell(player, payload)
	if remote ~= nil and player ~= nil and player.Parent ~= nil then
		remote:FireClient(player, payload)
	end
end

local function userIdList(players)
	local ids = {}
	for _, player in players do
		table.insert(ids, player.UserId)
	end
	return ids
end

local function logMove(transfer, phase, userIds, resultName, message, destinationChanged)
	if typeof(transfer) ~= "table" then return end
	local arrived = 0
	if typeof(transfer.Members) == "table" then
		for _, state in transfer.Members do
			if state == "Arrived" then arrived += 1 end
		end
	end
	warn(string.format(
		"[RaidContinuation] transfer=%s source=%s next=%s party=%s users=%s from=%s to=%s kind=%s phase=%s attempt=%s saveWaits=%s result=%s error=%s destinationChanged=%s arrived=%s",
		tostring(transfer.Id), tostring(transfer.SourceMatchId), tostring(transfer.NextMatchId), tostring(match.PartyId),
		table.concat(userIds, ","), tostring(game.PlaceId), tostring(transfer.PlaceId), tostring(transfer.Kind),
		phase, tostring(flight.TeleportAttempts), tostring(flight.SaveWaits), resultName or "", message or "",
		tostring(destinationChanged), tostring(arrived)))
end

local function mutate(fn)
	local readOk, before = Store.getParty(match.PartyId)
	if not readOk then return false end
	if not before then publish(nil); return false end
	if before.State == "Closed" then publish(before); return false end
	if not Flow.allowsSourceWrite(before, match.MatchId, game.JobId) then publish(before); return false end
	local accepted = false
	local removed = {}
	local ok, stored = Store.updateParty(match.PartyId, Rules.storageTtl(before, now()), function(party)
		accepted = false
		removed = {}
		if not Flow.allowsSourceWrite(party, match.MatchId, game.JobId) then return nil end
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
			if stored.CloseReason == "MaxAgeExpired" then
				for _, player in Players:GetPlayers() do
					tell(player, { Error = "파티 유지 시간이 끝나 파티가 해산되었습니다.", Ended = true,
						AllowLeave = MatchService.isEnded() == true })
				end
			end
		end
		publish(stored)
	end
	return ok and accepted
end

local function currentTransfer()
	local party = snapshot
	if party and typeof(party.Transfer) == "table" and party.Transfer.Status == "Open" then
		return party.Transfer
	end
	return nil
end

local function bindFlight(transfer)
	if flight.TransferId ~= transfer.Id then
		flight = { ActiveToken = 0, Running = false, Queued = false, Failed = false,
			TeleportAttempts = 0, SaveWaits = 0, TransferId = transfer.Id }
	end
end

local detached = setmetatable({}, { __mode = "k" })

local function beginPersonal(player)
	if player == nil or personalStarted[player] or inflight[player] ~= nil then return end
	personalStarted[player] = true
	personalIntent[player] = nil
	task.spawn(function()
		if player.Parent then
			waitForTeleportGuis({ player }, "Lobby")
			if player.Parent and inflight[player] == nil then
				local ok, err = Lobby.returnToLobby(player)
				if ok ~= true and player.Parent ~= nil then
					local message = if typeof(err) == "string" and err ~= "" then err else "로비로 이동하지 못했습니다."
					if Lobby.notifyReturnFailure ~= nil then
						Lobby.notifyReturnFailure(player, message)
					end
					tell(player, { Error = message, AllowLeave = true })
				end
			end
		end
		personalStarted[player] = nil
	end)
end

local function leave(player, skipTeleport: boolean?)
	-- A previous server may have closed/expired the party. Personal exit must still work.
	-- Only a successful authoritative read can establish that membership is gone.
	if not detached[player] then
		local readOk, party = Store.getParty(match.PartyId)
		if not readOk then return false end
		if party == nil or party.State == "Closed" or Rules.findMember(party, player.UserId) == nil then
			Store.releaseMember(player.UserId, match.PartyId)
			detached[player] = true
			moving[player] = nil
		end
	end
	-- A failed personal teleport can be retried after membership was already removed.
	if detached[player] then
		if inflight[player] ~= nil then
			personalIntent[player] = true
		elseif skipTeleport ~= true then
			beginPersonal(player)
		end
		return true
	end
	local transfer = currentTransfer()
	local state = if transfer then Flow.memberState(transfer, player.UserId) else nil
	if transfer and state ~= nil and state ~= "Left" and state ~= "Arrived" then
		local removed = mutate(function(party)
			if not party.Transfer or party.Transfer.Id ~= transfer.Id or party.Transfer.Status ~= "Open" then return false end
			Flow.markLeft(party.Transfer, player.UserId)
			local did = Flow.remove(party, player.UserId, now())
			Flow.completeIfSettled(party)
			return did
		end)
		if not removed then return false end
		Store.releaseMember(player.UserId, match.PartyId)
		detached[player] = true
		moving[player] = nil
		if inflight[player] ~= nil then
			personalIntent[player] = true
		elseif skipTeleport ~= true then
			beginPersonal(player)
		end
		return true
	end
	local removed = mutate(function(party) return Flow.remove(party, player.UserId, now()) end)
	if not removed then return false end
	Store.releaseMember(player.UserId, match.PartyId)
	detached[player] = true
	moving[player] = nil
	if inflight[player] ~= nil then
		personalIntent[player] = true
	elseif skipTeleport ~= true then
		beginPersonal(player)
	end
	return true
end

local function noteDisconnect(player)
	disconnected[player.UserId] = now()
	mutate(function(party)
		local member = Rules.findMember(party, player.UserId)
		if not member then return false end
		member.Connected = false
		member.DisconnectedAt = now()
		if party.LeaderUserId == player.UserId then
			Rules.delegate(party)
			if party.Phase == "Voting" or party.Phase == "Preparing" then party.Phase = "Result"; party.Vote = nil end
		end
		return true
	end)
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
			if player.Parent and guiReady[player] ~= true then waiting = true; break end
		end
		if not waiting then break end
		task.wait(0.05)
	end
end

local function partyLobbyPlaceId(): number
	-- Never resurrect an obsolete lobby address carried by a previous match.
	return Constants.PlaceId.Lobby
end

local function transferOptions(transfer, token)
	local options = Instance.new("TeleportOptions")
	-- 공개 로비로 돌릴 때는 예약 서버를 지정하지 않습니다. 빈 값과 함께 두면 이동이 거절됩니다.
	if transfer.PublicLobby ~= true and typeof(transfer.ReservedServerId) == "string" and transfer.ReservedServerId ~= "" then
		options.ReservedServerId = transfer.ReservedServerId
	end
	options:SetTeleportData({
		RaidPartyId = match.PartyId,
		RaidTransferId = transfer.Id,
		RaidTransferVersion = transfer.Version,
		RaidFlightToken = token,
		RaidMatchId = transfer.NextMatchId,
		AreaId = match.AreaId,
		Stage = match.Stage,
		RaidSpawnAreaId = match.AreaId,
		ReturnPlaceId = Constants.PlaceId.Lobby,
		GameSessionId = transfer.NextMatchId,
	})
	return options
end

local function eligiblePlayers(transfer)
	local list = {}
	if typeof(transfer) ~= "table" or typeof(transfer.Members) ~= "table" then return list end
	for key, state in transfer.Members do
		if state ~= "Arrived" and state ~= "Left" and state ~= "Requested" then
			local userId = tonumber(key)
			local player = if userId ~= nil then Players:GetPlayerByUserId(userId) else nil
			if player ~= nil and player.Parent ~= nil and personalStarted[player] ~= true and handoff[player] == nil
				and personalIntent[player] ~= true then
				table.insert(list, player)
			end
		end
	end
	return list
end

local function explain(kind, outcome)
	if outcome == "Strand" or outcome == "InFlight" then
		return "LD-TELEPORT|일부 이동은 이미 진행되었습니다. 도착한 멤버와 다른 서버로 나누지 않습니다. 나가기를 누르면 개인 로비로 돌아갑니다.", true
	end
	if kind == "Save" then
		return "LD-SAVE|데이터 저장이 확인되지 않아 이동을 멈췄습니다. 결과 화면에서 다시 선택해 주세요.", false
	end
	if kind == "Unauthorized" then
		return "LD-TELEPORT|이동 권한이 없어 이 요청을 종료했습니다. 결과 화면에서 다시 선택해 주세요.", false
	end
	if kind == "Full" then
		return "LD-TELEPORT|목적지가 가득 찼습니다. 이미 도착한 멤버가 있으면 나머지만 다른 로비로 보내지 않습니다.", true
	end
	if kind == "DestinationGone" then
		return "LD-TELEPORT|목적지 서버를 사용할 수 없습니다. 결과 화면에서 다시 선택해 주세요.", false
	end
	if kind == "Expired" then
		return "LD-TELEPORT|이동 시간이 끝났습니다. 결과 화면에서 다시 선택해 주세요.", false
	end
	return "LD-TELEPORT|이동에 실패했습니다. 결과 화면에서 다시 선택해 주세요.", false
end

local function tellTransfer(payload, userIds)
	local wanted = nil
	if userIds ~= nil then
		wanted = {}
		for _, userId in userIds do wanted[userId] = true end
	end
	for _, player in Players:GetPlayers() do
		if wanted == nil or wanted[player.UserId] == true then tell(player, payload) end
	end
end

local finishFlight
local scheduleFlight
local sendTogether

finishFlight = function(kind, userIds)
	flight.ActiveToken += 1
	flight.Queued = false
	flight.Running = false
	flight.Failed = false
	local outcome = "None"
	local transfer = snapshot and snapshot.Transfer
	mutate(function(party)
		outcome = Flow.finishOpenTransfer(party, now(), if kind == "Full" or kind == "DestinationGone" then "Blocked" else "Expired")
		return outcome ~= "None"
	end)
	for player in table.clone(moving) do moving[player] = nil end
	local message, allowLeave = explain(kind, outcome)
	local ended = outcome == "Revert"
	tellTransfer({ Error = message, AllowLeave = allowLeave, Ended = ended }, userIds)
	if typeof(transfer) == "table" then
		logMove(transfer, "Stop", userIds or {}, kind, message, false)
	end
end

local function floodDelay()
	if Teleport.getFloodDelaySeconds ~= nil then return Teleport.getFloodDelaySeconds() end
	return 15
end

local function applyFailure(transfer, kind, resultName, message, players)
	local ids = userIdList(players)
	logMove(transfer, "Fail", ids, resultName, message, false)
	for _, player in players do
		if personalIntent[player] and player.Parent ~= nil then beginPersonal(player) end
	end
	local action = Flow.failureAction(transfer, kind, flight.TeleportAttempts, SessionRules.MaxTravelAttempts, now())
	if action == "Replace" then
		local newId = HttpService:GenerateGUID(false)
		local replaced = false
		mutate(function(party)
			replaced = false
			if not party.Transfer or party.Transfer.Id ~= transfer.Id then return false end
			replaced = Flow.replaceDestination(party.Transfer, newId)
			return replaced
		end)
		local updated = currentTransfer()
		if replaced and updated ~= nil then
			logMove(updated, "ReplaceDestination", ids, resultName, message, true)
			scheduleFlight(1, flight.ActiveToken)
			return
		end
		action = "Stop"
	end
	-- 예약한 로비가 두 번 없으면 결과 화면으로 되돌리지 않습니다. 같은 로비로 한 번에 보냅니다.
	if action == "Stop" and kind == "DestinationGone" and transfer.Action == "Lobby"
		and not Flow.anyArrived(transfer) and transfer.PublicLobby ~= true then
		local switched = false
		mutate(function(party)
			switched = false
			if not party.Transfer or party.Transfer.Id ~= transfer.Id or party.Transfer.Status ~= "Open" then return false end
			if party.Transfer.PublicLobby == true or Flow.anyArrived(party.Transfer) then return false end
			party.Transfer.PublicLobby = true
			party.Transfer.Version += 1
			if typeof(party.Transfer.Members) == "table" then
				for key, state in party.Transfer.Members do
					if state ~= "Arrived" and state ~= "Left" then
						party.Transfer.Members[key] = "Failed"
					end
				end
			end
			switched = true
			return true
		end)
		if switched then
			for _, player in Players:GetPlayers() do
				handoff[player] = nil
				moving[player] = nil
			end
		end
		local updated = currentTransfer()
		if switched and updated ~= nil then
			logMove(updated, "PublicLobby", ids, resultName, message, true)
			scheduleFlight(1, flight.ActiveToken)
			return
		end
	end
	if action == "Retry" then
		local delay = if kind == "Busy" and resultName == "Flooded" then floodDelay() elseif kind == "Busy" then 3 else 1
		scheduleFlight(delay, flight.ActiveToken)
		return
	end
	finishFlight(kind, ids)
end

scheduleFlight = function(delay, token)
	if flight.ActiveToken ~= token or flight.Queued or flight.Running then return end
	flight.Queued = true
	task.delay(delay, function()
		if flight.ActiveToken ~= token then flight.Queued = false; return end
		flight.Queued = false
		sendTogether(nil)
	end)
end

sendTogether = function(onlyPlayers)
	local transfer = currentTransfer()
	if transfer == nil then return end
	bindFlight(transfer)
	if flight.Running or flight.Queued then return end
	flight.ActiveToken += 1
	local token = flight.ActiveToken
	flight.Running = true
	flight.Failed = false
	task.spawn(function()
		local function alive()
			return flight.ActiveToken == token
		end
		local function targetsOf()
			local latest = currentTransfer()
			if latest == nil then return nil, {} end
			local pool = if onlyPlayers ~= nil then onlyPlayers else eligiblePlayers(latest)
			local targets = {}
			for _, player in pool do
				local state = Flow.memberState(latest, player.UserId)
				if player.Parent ~= nil and state ~= nil and state ~= "Left" and state ~= "Arrived" and state ~= "Requested"
					and personalStarted[player] ~= true and personalIntent[player] ~= true and handoff[player] == nil then
					table.insert(targets, player)
				end
			end
			return latest, targets
		end
		Settlement.awaitPending(15)
		if not alive() then flight.Running = false; return end
		local latest = currentTransfer()
		if latest ~= nil and latest.Action == "Retry" and snapshot ~= nil and retryBlocked(snapshot) then
			flight.Running = false
			if not Flow.anyArrived(latest) then
				mutate(function(party)
					if not party.Transfer or party.Transfer.Id ~= latest.Id or party.Transfer.Status ~= "Open" then return false end
					if Flow.anyArrived(party.Transfer) then return false end
					party.Phase = "Result"
					party.Transfer = nil
					return true
				end)
			end
			tellTransfer({ Error = "지금은 다음 전투를 시작할 수 없습니다.", Ended = true }, nil)
			return
		end
		-- 제한 시간 0은 저장을 시작하지 않고 바로 Pending/Failed 를 돌려줍니다.
		-- 패배 직후처럼 보상이 없어 저장이 안 돌고 있으면, 그 확인만 반복하다 이동이 시작되지 않습니다.
		local function savesConfirmed(players)
			local pending = 0
			local saved = {}
			for _, player in players do
				if player.Parent ~= nil then
					pending += 1
					task.spawn(function()
						local ok, status = pcall(function()
							return PlayerData.saveNowAwaitStatus(player, 20)
						end)
						saved[player] = ok and status == "Saved"
						pending -= 1
					end)
				end
			end
			while pending > 0 and alive() do
				task.wait(0.1)
			end
			if not alive() then return false end
			for _, player in players do
				if player.Parent ~= nil and saved[player] ~= true then return false end
			end
			return true
		end
		local function nobodySent(transfer)
			if Flow.anyArrived(transfer) or typeof(transfer.Members) ~= "table" then return false end
			for _, state in transfer.Members do
				if state == "Requested" then return false end
			end
			return true
		end
		-- 저장 대기는 이동 제한 시간과 따로 둡니다. 저장이 길어져 그 시각이 지나도,
		-- 확인된 뒤에는 텔레포트를 취소하지 않습니다. 취소하면 동의 직후 로비 이동이 사라집니다.
		local _, waiting = targetsOf()
		local ready = false
		local saveRounds = 0
		while alive() and latest ~= nil and saveRounds < 4 do
			latest, waiting = targetsOf()
			if latest == nil or #waiting == 0 then break end
			if savesConfirmed(waiting) then ready = true; break end
			saveRounds += 1
			flight.SaveWaits += 1
			task.wait(1)
		end
		if not alive() then flight.Running = false; return end
		latest, waiting = targetsOf()
		if not ready or latest == nil or #waiting == 0 then
			flight.Running = false
			if latest ~= nil and nobodySent(latest) then
				logMove(latest, "Save", userIdList(waiting), "LD-SAVE", "save not confirmed", false)
				finishFlight("Save", userIdList(waiting))
			end
			return
		end
		mutate(function(party)
			if not party.Transfer or party.Transfer.Id ~= latest.Id or party.Transfer.Status ~= "Open" then return false end
			party.Transfer.Deadline = math.max(party.Transfer.Deadline, now() + Flow.TransferSeconds)
			return true
		end)
		if not alive() then flight.Running = false; return end
		latest, waiting = targetsOf()
		if latest == nil or #waiting == 0 then flight.Running = false; return end
		if latest.PublicLobby ~= true and (typeof(latest.ReservedServerId) ~= "string" or latest.ReservedServerId == "") then
			flight.Running = false
			finishFlight("DestinationGone", userIdList(waiting))
			return
		end
		if flight.TeleportAttempts == 0 then
			waitForTeleportGuis(waiting, latest.Action)
		end
		if not alive() then flight.Running = false; return end
		latest, waiting = targetsOf()
		if latest == nil or #waiting == 0 then flight.Running = false; return end
		flight.TeleportAttempts += 1
		local ids = userIdList(waiting)
		mutate(function(party)
			if not party.Transfer or party.Transfer.Id ~= latest.Id or party.Transfer.Status ~= "Open" then return false end
			return Flow.markRequested(party.Transfer, ids)
		end)
		latest = currentTransfer() or latest
		for _, player in waiting do
			moving[player] = latest.Id
			inflight[player] = token
		end
		local options = transferOptions(latest, token)
		logMove(latest, "Teleport", ids, nil, nil, false)
		-- 저장돼 있던 PlaceId 나 TeleportData 는 목적지로 쓰지 않습니다.
		local destination = if latest.Action == "Retry" then Constants.PlaceId.Game else Constants.PlaceId.Lobby
		if typeof(destination) ~= "number" or destination <= 0 then
			for _, player in waiting do
				if inflight[player] == token then
					inflight[player] = nil
				end
			end
			flight.Running = false
			finishFlight("DestinationGone", userIdList(waiting))
			return
		end
		local ok, err = Teleport.teleportAsync(destination, waiting, options, 1)
		for _, player in waiting do
			if inflight[player] == token then inflight[player] = nil end
		end
		local failedDuring = flight.Failed
		local failResult = flight.FailResult
		local failMessage = flight.FailMessage
		flight.Failed = false
		flight.Running = false
		if not alive() then return end
		local departed = {}
		for _, player in waiting do
			if departDuringCall[player.UserId] then
				departDuringCall[player.UserId] = nil
				departed[player] = true
			end
		end
		if ok and not failedDuring then
			for _, player in waiting do
				if personalIntent[player] ~= true then
					handoff[player] = { TransferId = latest.Id, Token = token }
				end
			end
			for _, player in waiting do
				if personalIntent[player] == true then personalIntent[player] = nil end
			end
			return
		end
		for _, player in waiting do
			handoff[player] = nil
			if departed[player] then noteDisconnect(player)
			elseif personalIntent[player] and player.Parent ~= nil then beginPersonal(player) end
		end
		mutate(function(party)
			if not party.Transfer or party.Transfer.Id ~= latest.Id or party.Transfer.Status ~= "Open" then return false end
			return Flow.markFailed(party.Transfer, ids)
		end)
		latest = currentTransfer() or latest
		local message = if typeof(failMessage) == "string" and failMessage ~= "" then failMessage elseif typeof(err) == "string" then err else ""
		local resultName = failResult
		local kind = SessionRules.classifyTeleport(resultName, message)
		applyFailure(latest, kind, resultName, message, waiting)
	end)
end

local function readTeleportData(options)
	if options == nil then return nil end
	local readOk, value = pcall(function() return options:GetTeleportData() end)
	if readOk and typeof(value) == "table" then return value end
	return nil
end

local function onTeleportFailed(player, result, errorMessage, _placeId, options)
	local data = readTeleportData(options)
	local transfer = currentTransfer()
	if transfer == nil or typeof(data) ~= "table" or data.RaidTransferId ~= transfer.Id then return end
	if typeof(data.RaidTransferVersion) == "number" and data.RaidTransferVersion ~= transfer.Version then return end
	if typeof(data.RaidFlightToken) == "number" and data.RaidFlightToken ~= flight.ActiveToken then return end
	local resultName = if typeof(result) == "EnumItem" then result.Name elseif typeof(result) == "string" then result else nil
	local message = if typeof(errorMessage) == "string" then errorMessage else ""
	handoff[player] = nil
	moving[player] = nil
	if flight.Running or flight.Queued then
		flight.Failed = true
		flight.FailResult = resultName
		flight.FailMessage = message
		return
	end
	mutate(function(party)
		if not party.Transfer or party.Transfer.Id ~= transfer.Id or party.Transfer.Status ~= "Open" then return false end
		return Flow.markFailed(party.Transfer, { player.UserId })
	end)
	transfer = currentTransfer() or transfer
	applyFailure(transfer, SessionRules.classifyTeleport(resultName, message), resultName, message, { player })
end

local function finalize()
	if busy or not snapshot or snapshot.Phase ~= "Voting" then return end
	local acceptedPreview = Flow.finish(snapshot, now())
	if acceptedPreview == nil then return end
	busy = true
	local voteId = snapshot.Vote.Id
	local action = snapshot.Vote.Action
	if action == "Retry" and everyoneElseRejected(snapshot) then
		local leaderId = snapshot.LeaderUserId
		local closed = mutate(function(party)
			if party.Phase ~= "Voting" or not party.Vote or party.Vote.Id ~= voteId then return false end
			if not everyoneElseRejected(party) then return false end
			return Flow.remove(party, party.LeaderUserId, now())
		end)
		busy = false
		if closed then
			Store.releaseMember(leaderId, match.PartyId)
			local leader = Players:GetPlayerByUserId(leaderId)
			if leader ~= nil then task.spawn(beginPersonal, leader) end
		end
		return
	end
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
	if action == "Retry" and snapshot ~= nil and retryBlocked(snapshot) then
		mutate(function(party)
			if party.Phase ~= "Preparing" then return false end
			party.Phase = "Result"; party.Vote = nil; return true
		end)
		for _, player in Players:GetPlayers() do tell(player, { Error = "지금은 다음 전투를 시작할 수 없습니다." }) end
		busy = false
		return
	end
	for _, id in timedOut do
		Store.releaseMember(id, match.PartyId)
		local player = Players:GetPlayerByUserId(id)
		if player then task.spawn(beginPersonal, player) end
	end
	-- 식별자는 확정 전에 한 번만 만듭니다. 멤버가 바뀌면 아래 조건부 갱신이 거절합니다.
	local transferId = HttpService:GenerateGUID(false)
	local serverId = HttpService:GenerateGUID(false)
	local nextMatchId = if action == "Retry" then HttpService:GenerateGUID(false) else match.MatchId
	local placeId = if action == "Retry" then Constants.PlaceId.Game else partyLobbyPlaceId()
	if typeof(serverId) ~= "string" or serverId == "" or typeof(transferId) ~= "string" or transferId == "" then
		mutate(function(party)
			if party.Phase ~= "Preparing" then return false end
			party.Phase = "Result"; party.Vote = nil; return true
		end)
		for _, player in Players:GetPlayers() do tell(player, { Error = "목적지 준비에 실패했습니다. 다시 선택해 주세요." }) end
		busy = false
		return
	end
	local committed = mutate(function(party)
		if party.Phase ~= "Preparing" or not party.Vote or party.Vote.Id ~= voteId then return false end
		local answers = party.Vote.Answers
		for _, member in table.clone(party.Members) do
			if answers[tostring(member.UserId)] ~= "Yes" then Flow.remove(party, member.UserId, now()) end
		end
		local accepted = {}
		local roster = {}
		for _, member in party.Members do
			table.insert(accepted, member.UserId)
			table.insert(roster, { UserId = member.UserId, Name = member.DisplayName, Slot = #roster + 1 })
		end
		if #accepted == 0 then return false end
		party.Phase = "Moving"
		party.Vote = nil
		party.Transfer = Flow.openTransfer({
			Id = transferId, Action = action, SourceMatchId = match.MatchId, NextMatchId = nextMatchId,
			PlaceId = placeId, ReservedServerId = serverId, Deadline = now() + Flow.TransferSeconds, StartedAt = now(),
			UserIds = accepted, SourceJobId = game.JobId,
			Kind = if action == "Retry" then "ReservedRaid" else "ReservedLobby", Roster = roster,
		})
		return true
	end)
	if not committed or snapshot == nil or snapshot.Transfer == nil then busy = false; return end
	local transfer = snapshot.Transfer
	if action == "Retry" then
		local allowed = {}
		for _, entry in transfer.Roster do table.insert(allowed, entry.UserId) end
		local storedMatch = Store.setMatch({
			MatchId = transfer.NextMatchId, PartyId = match.PartyId, AreaId = match.AreaId, Stage = match.Stage,
			Roster = transfer.Roster, ReservedServerId = transfer.ReservedServerId, PrivateServerId = transfer.PrivateServerId,
			PlaceId = placeId, Kind = "Raid", AllowedUserIds = allowed, ArrivedUserIds = {}, State = "Departing",
			CreatedAt = now(), ArrivalDeadline = now() + SessionRules.ArrivalWindowSeconds,
			ExpiresAt = now() + SessionRules.SessionTtlSeconds, AttemptKey = transfer.NextMatchId,
		}) and Store.setServerMatch(transfer.ReservedServerId, transfer.NextMatchId)
		if not storedMatch then
			mutate(function(party)
				if not party.Transfer or party.Transfer.Id ~= transfer.Id or Flow.anyArrived(party.Transfer) then return false end
				party.Phase = "Result"; party.Transfer = nil; return true
			end)
			for _, player in Players:GetPlayers() do tell(player, { Error = "목적지 준비에 실패했습니다. 다시 선택해 주세요.", Ended = true }) end
			busy = false
			return
		end
	end
	logMove(transfer, "Commit", {}, nil, nil, false)
	sendTogether(nil)
	busy = false
end

local startFailed = false
local abortNotified = false
local lobbyReturnStarted = false

local function presentUserIds()
	local ids = {}
	local party = snapshot
	if party == nil then return ids end
	for _, member in party.Members do
		local player = Players:GetPlayerByUserId(member.UserId)
		if player ~= nil and player.Parent ~= nil then table.insert(ids, member.UserId) end
	end
	return ids
end

local function commitPreparedLobby(userIds)
	local transferId = HttpService:GenerateGUID(false)
	local serverId = HttpService:GenerateGUID(false)
	if typeof(serverId) ~= "string" or serverId == "" then return false end
	return mutate(function(party)
		if party.MatchId ~= match.MatchId or party.State ~= "Departed" then return false end
		if party.Phase == "Moving" or party.Phase == "Preparing" or party.Phase == "Voting" then return false end
		if party.Transfer ~= nil and party.Transfer.Status == "Open" then return false end
		party.Phase = "Moving"
		party.Vote = nil
		party.Transfer = Flow.openTransfer({
			Id = transferId, Action = "Lobby", SourceMatchId = match.MatchId, NextMatchId = match.MatchId,
			PlaceId = partyLobbyPlaceId(), ReservedServerId = serverId, Deadline = now() + Flow.TransferSeconds,
			StartedAt = now(), UserIds = userIds, SourceJobId = game.JobId, Kind = "ReservedLobby", Roster = party.Roster,
		})
		return true
	end)
end

function Service.joinAbortedReturn(player)
	local transfer = currentTransfer()
	if not startFailed or transfer == nil or transfer.Action ~= "Lobby" or player.Parent == nil or now() >= transfer.Deadline then
		return false
	end
	local state = Flow.memberState(transfer, player.UserId)
	if state == "Left" or state == "Arrived" then return false end
	if state == nil then
		local included = mutate(function(party)
			if not party.Transfer or party.Transfer.Id ~= transfer.Id or party.Transfer.Status ~= "Open" then return false end
			if Rules.findMember(party, player.UserId) == nil then return false end
			return Flow.include(party.Transfer, player.UserId)
		end)
		if not included and Flow.memberState(currentTransfer() or transfer, player.UserId) == nil then return false end
	end
	sendTogether({ player })
	return true
end

function Service.abortUnstarted(reason: string): boolean
	if MatchService.isStarted ~= nil and MatchService.isStarted() then return false end
	if startFailed then return true end
	local claimed = false
	local ok = Store.updateMatch(match.MatchId, function(old)
		claimed = false
		if typeof(old) ~= "table" then return nil end
		if old.State == "Active" or old.StartedAt ~= nil then return nil end
		if old.State == "Ended" then claimed = old.StartedAt == nil; return nil end
		old.State = "Ended"; old.Result = reason; old.EndedAt = now(); claimed = true; return old
	end)
	if not ok or not claimed or (MatchService.isStarted ~= nil and MatchService.isStarted()) then return false end
	startFailed = true
	if MatchService.setStartFailureHandler ~= nil then
		MatchService.setStartFailureHandler(function(joining)
			return Service.joinAbortedReturn(joining)
		end)
	end
	local committed = commitPreparedLobby(presentUserIds())
	if MatchService.markEnded ~= nil then MatchService.markEnded(reason) end
	if committed then
		sendTogether(nil)
		if not abortNotified and remote ~= nil then
			abortNotified = true
			for _, player in Players:GetPlayers() do
				tell(player, { Error = "서버 업데이트로 전투를 시작하지 못했습니다. 파티와 함께 로비로 돌아갑니다." })
			end
		end
	end
	return true
end

function Service.returnTogetherToLobby(): boolean
	if startFailed or lobbyReturnStarted then return true end
	if MatchService.isEnded == nil or not MatchService.isEnded() then return false end
	if snapshot ~= nil and (snapshot.Phase == "Moving" or snapshot.Phase == "Preparing" or snapshot.Phase == "Voting") then
		return false
	end
	if not commitPreparedLobby(presentUserIds()) then return false end
	lobbyReturnStarted = true
	sendTogether(nil)
	return true
end

function Service.confirmArrival(player): boolean
	local transferId = nil
	local joinOk, joinData = pcall(function() return player:GetJoinData() end)
	if joinOk and typeof(joinData) == "table" and typeof(joinData.TeleportData) == "table" then
		transferId = joinData.TeleportData.RaidTransferId
	end
	if typeof(transferId) ~= "string" or transferId == "" then return true end
	local decision = "Skip"
	local readOk, before = Store.getParty(match.PartyId)
	if not readOk or typeof(before) ~= "table" then
		warn(`[RaidContinuation] transfer={transferId} party={match.PartyId} user={player.UserId} phase=Arrival result=Store`)
		return false
	end
	local _, stored = Store.updateParty(match.PartyId, Rules.storageTtl(before, now()), function(party)
		decision = "Skip"
		if typeof(party) ~= "table" then return nil end
		local expired, _ids = Rules.expireIfDue(party, now())
		if expired then decision = "Reject"; Rules.touch(party, now()); return party end
		decision = Flow.noteArrival(party, player.UserId, privateServerId(), transferId, now(), match.MatchId)
		if decision == "Arrived" then
			if party.Transfer ~= nil and party.Transfer.Action == "Retry" and party.Phase ~= "Result" then
				party.Phase = "InRaid"
			end
			Rules.touch(party, now())
			return party
		end
		return nil
	end)
	if stored then publish(stored) end
	local recorded = snapshot and snapshot.Transfer
	if decision == "Reject" then
		logMove(if typeof(recorded) == "table" then recorded else { Id = transferId, SourceMatchId = match.MatchId,
			NextMatchId = "", PlaceId = game.PlaceId, Kind = "ReservedRaid", Members = {} },
			"ArrivalRejected", { player.UserId }, "Reject", nil, false)
		return false
	end
	if decision == "Arrived" or decision == "Same" then
		if decision == "Arrived" then
			Store.updateMatch(match.MatchId, function(old)
				if typeof(old) ~= "table" then return nil end
				return SessionRules.noteArrival(old, player.UserId)
			end)
			logMove(snapshot and snapshot.Transfer or recorded, "Arrival", { player.UserId }, "Ok", nil, false)
		end
		moving[player] = nil
		handoff[player] = nil
		return true
	end
	return false
end

function Service.init(resolvedMatch)
	if started then return end
	started = true
	match = resolvedMatch
	remote = Instance.new("RemoteEvent"); remote.Name = "RaidContinuation"; remote.Parent = ReplicatedStorage
	if MatchService.setArrivalGuard ~= nil then
		MatchService.setArrivalGuard(function(player) return Service.confirmArrival(player) end)
	end
	Lobby.setPartyExitHandler(function(player)
		-- 결과창의 나가기는 여기서 파티만 정리합니다. 로비 텔레포트와 실패 안내는 LobbyTeleportService 가 합니다.
		if not gate:check(player, "Leave") then
			tell(player, { Error = "요청을 처리하지 못했습니다. 잠시 후 다시 눌러 주세요." })
			return "busy"
		end
		if not leave(player, true) then
			tell(player, { Error = "파티 상태를 변경하지 못했습니다. 잠시 후 다시 눌러 주세요." })
			return "busy"
		end
		if inflight[player] ~= nil or personalIntent[player] == true then
			return "busy"
		end
		return "go"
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
		if not gate:check(player, action) then
			if action == "Retry" or action == "Lobby" or action == "RetryTravel" or action == "Leave" or action == "Answer" then
				tell(player, { Error = "요청을 처리하지 못했습니다. 잠시 후 다시 눌러 주세요." })
			end
			return
		end
		if action == "TeleportGuiReady" then guiReady[player] = true; return end
		if action == "GetState" then publish(snapshot); return end
		if action == "Leave" then
			if not leave(player) then tell(player, { Error = "파티 상태를 변경하지 못했습니다. 잠시 후 다시 눌러 주세요." }) end
			return
		end
		if action == "RetryTravel" then
			if detached[player] then
				beginPersonal(player)
				return
			end
			local transfer = currentTransfer()
			if transfer == nil or now() >= transfer.Deadline then
				tell(player, { Error = "이동이 종료되었습니다. 결과 화면에서 다시 선택해 주세요.", Ended = true })
				return
			end
			local state = Flow.memberState(transfer, player.UserId)
			if state == nil or state == "Left" or state == "Arrived" then
				tell(player, { Error = if state == "Arrived" then "이미 도착이 확인되어 다시 보내지 않습니다." else "이 이동을 다시 시도할 수 없습니다.",
					Ended = state == "Arrived" })
				return
			end
			if flight.Running or flight.Queued then tell(player, { Status = "Retrying" }); return end
			if #eligiblePlayers(transfer) == 0 then
				tell(player, { Error = "다시 보낼 파티원이 이 서버에 없습니다.", AllowLeave = Flow.anyArrived(transfer) })
				return
			end
			sendTogether(nil)
			tell(player, { Travel = transfer.Action })
			return
		end
		if not MatchService.isEnded() then return end
		local openTransfer = currentTransfer()
		if action == "Retry" or action == "Lobby" then
			if openTransfer ~= nil then
				if flight.Running or flight.Queued then tell(player, { Status = "Retrying" })
				elseif player.UserId ~= snapshot.LeaderUserId then tell(player, { Error = "파티장만 재도전과 로비 이동을 선택할 수 있습니다." })
				elseif openTransfer.Action == action then sendTogether(nil); tell(player, { Status = "Retrying" })
				else tell(player, { Error = "진행 중인 이동이 끝난 뒤에 다시 선택할 수 있습니다." }) end
				return
			end
			if snapshot == nil or snapshot.LeaderUserId ~= player.UserId then
				tell(player, { Error = "파티장만 재도전과 로비 이동을 선택할 수 있습니다." })
				return
			end
			local id = HttpService:GenerateGUID(false)
			local began = mutate(function(party) return Flow.begin(party, player.UserId, action, id, now()) end)
			if not began then tell(player, { Error = "지금은 그 이동을 시작할 수 없습니다." }) end
		elseif action == "Answer" and typeof(payload) == "table" and typeof(payload.Id) == "string" and typeof(payload.Accept) == "boolean" then
			local answered = mutate(function(party)
				if not Flow.answer(party, player.UserId, payload.Id, payload.Accept, now()) then return false end
				if not payload.Accept then Flow.remove(party, player.UserId, now()) end
				return true
			end)
			if answered and not payload.Accept then
				Store.releaseMember(player.UserId, match.PartyId)
				task.spawn(beginPersonal, player)
			elseif not answered then
				tell(player, { Error = "응답을 반영하지 못했습니다. 잠시 후 다시 눌러 주세요." })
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
		guiReady[player] = nil
		if handoff[player] ~= nil then
			moving[player] = nil
			inflight[player] = nil
			handoff[player] = nil
			return
		end
		if inflight[player] ~= nil then
			departDuringCall[player.UserId] = true
			return
		end
		moving[player] = nil
		personalIntent[player] = nil
		noteDisconnect(player)
	end)
	TeleportService.TeleportInitFailed:Connect(onTeleportFailed)
	task.spawn(function()
		while true do
			task.wait(1)
			if snapshot and snapshot.Phase == "InRaid" and MatchService.isEnded() then nextPoll = 0 end
			if now() >= nextPoll then
				nextPoll = now() + 8
				local removed = {}
				local closedForExpiry = false
				mutate(function(party)
					removed = {}
					local transfer = party.Transfer
					local sourceOwnsOpenRetry = typeof(transfer) == "table" and transfer.Status == "Open"
						and transfer.SourceMatchId == match.MatchId and transfer.NextMatchId ~= match.MatchId
					if MatchService.isEnded() and party.Phase == "InRaid" and not sourceOwnsOpenRetry then
						party.Phase = "Result"
						party.LastActivityAt = now()
					end
					for _, member in table.clone(party.Members) do
						local player = Players:GetPlayerByUserId(member.UserId)
						local memberState = if typeof(transfer) == "table" then Flow.memberState(transfer, member.UserId) else nil
						local inFlight = memberState == "Requested" or memberState == "Arrived"
						if player then member.SeenAt = now()
						elseif not inFlight and now() - (disconnected[member.UserId] or member.DisconnectedAt or member.SeenAt) >= Flow.TransferSeconds then
							Flow.remove(party, member.UserId, now())
							if typeof(party.Transfer) == "table" then Flow.markLeft(party.Transfer, member.UserId) end
							table.insert(removed, member.UserId)
						end
					end
					closedForExpiry = party.State == "Closed" and party.CloseReason == "MaxAgeExpired"
					return true
				end)
				for _, id in removed do Store.releaseMember(id, match.PartyId); disconnected[id] = nil end
				if closedForExpiry and MatchService.isEnded() then
					for _, player in Players:GetPlayers() do
						if inflight[player] == nil then beginPersonal(player) end
					end
				end
			end
			local updateOk, updateService = pcall(function() return require(script.Parent.ServerUpdateService) end)
			if updateOk and updateService.wantsRestartLobby ~= nil and updateService.wantsRestartLobby() then
				Service.returnTogetherToLobby()
			end
			finalize()
			local transfer = currentTransfer()
			if transfer ~= nil and now() >= transfer.Deadline and not flight.Running then
				local outcome = "None"
				mutate(function(party)
					outcome = Flow.expireTransfer(party, now())
					return outcome ~= "None"
				end)
				flight.ActiveToken += 1
				flight.Queued = false
				for player in table.clone(moving) do moving[player] = nil end
				if outcome == "Revert" then
					tellTransfer({ Error = "이동 시간이 끝났습니다. 결과 화면에서 다시 선택해 주세요.", Ended = true }, nil)
				elseif outcome == "Strand" or outcome == "InFlight" then
					tellTransfer({ Error = "이동 시간이 끝났습니다. 이미 진행된 이동은 유지됩니다. 나가기로 개인 로비에 갈 수 있습니다.",
						AllowLeave = true }, nil)
				end
			end
		end
	end)
	game:BindToClose(function()
		local ok, party = Store.getParty(match.PartyId)
		if ok and party then
			local closedIds = {}
			local saved = Store.updateParty(match.PartyId, Rules.Config.ClosedKeepSeconds, function(current)
				closedIds = {}
				if not current or current.MatchId ~= match.MatchId or current.Phase == "Moving"
					or current.State == "Waiting" or current.State == "Closed" then return nil end
					-- The first arrival changes Phase to InRaid before all arrivals advance MatchId.
					-- Shutting down the empty source server must not dissolve that destination's party.
					local transfer = current.Transfer
					if typeof(transfer) == "table" and transfer.Action == "Retry"
						and transfer.SourceMatchId == match.MatchId and transfer.NextMatchId ~= match.MatchId
						and transfer.Status ~= "Cancelled" then return nil end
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
