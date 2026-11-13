-- Mock Roblox transport/storage and exercise the real service, not a duplicate implementation.
if warn == nil then
	function warn() end
end
local clock = 1000
local tasks = {}
local callbacks = {}
local teleports = {}
local lobbyExits = {}
local storage = {}
local holders = {}
local members = {}
local finished = false
local combatStarted = false
local guid = 0
local reservationHook = nil
local function copy(value)
	if type(value) ~= "table" then return value end
	local result = {}; for key, entry in value do result[key] = copy(entry) end; return result
end
local function event()
	local handlers = {}
	return { Connect = function(_, fn) table.insert(handlers, fn) end,
		Fire = function(_, ...) for _, fn in handlers do fn(...) end end }
end
local task = {}
local function resume(thread, ...)
	local ok, delay = coroutine.resume(thread, ...)
	assert(ok, delay)
	if coroutine.status(thread) ~= "dead" then table.insert(tasks, {At = clock + (delay or 0), Thread = thread}) end
end
function task.spawn(fn, ...) resume(coroutine.create(fn), ...) end
function task.wait(seconds) return coroutine.yield(seconds or 0.03) end
function task.delay(seconds, fn) table.insert(tasks, {At = clock + seconds, Thread = coroutine.create(fn)}) end
local function advance(seconds)
	local target = clock + seconds
	while true do
		local chosen, earliest = nil, math.huge
		for i, job in tasks do if job.At < earliest then chosen = i; earliest = job.At end end
		if not chosen or earliest > target then break end
		clock = earliest
		local job = table.remove(tasks, chosen); resume(job.Thread)
	end
	clock = target
end
local playerService = {PlayerAdded = event(), PlayerRemoving = event()}
function playerService:GetPlayers() local list = {}; for _, player in members do table.insert(list, player) end; return list end
function playerService:GetPlayerByUserId(id) return members[id] end
local function player(id)
	local attributes = {}
	return { UserId = id, Parent = true, Name = tostring(id),
		SetAttribute = function(_, key, value) attributes[key] = value end,
		GetAttribute = function(_, key) return attributes[key] end }
end
local transport = {TeleportInitFailed = event()}
function transport:ReserveServer(place)
	if reservationHook then local hook = reservationHook; reservationHook = nil; hook() end
	guid += 1; return "code" .. guid, "server" .. guid
end
local replicated = {WaitForChild = function() return {} end}
local services = {Players = playerService, ReplicatedStorage = replicated, TeleportService = transport,
	HttpService = {GenerateGUID = function()
		if reservationHook then local hook = reservationHook; reservationHook = nil; hook() end
		guid += 1; return "guid" .. guid
	end}}
local game = { JobId = "job", GetService = function(_, key) return services[key] end,
	BindToClose = function(_, fn) table.insert(callbacks, fn) end }
local Instance = {}
local remote
function Instance.new(kind)
	if kind == "RemoteEvent" then
		remote = {OnServerEvent = event(), FireClient = function() end}; return remote
	end
	local data
	return {SetTeleportData = function(_, value) data = value end, GetTeleportData = function() return data end}
end
local mock = {}
mock.Constants = { PlaceId = { Game = 2, Lobby = 1 }, Loading = { TeleportGuiAckSeconds = 0 } }
mock.TimeUtil = {getCurrentUnixTime = function() return clock end}
mock.RaidPartyStore = {
	getParty = function() return true, copy(storage.Party) end,
	updateParty = function(_, _, fn)
		local value = fn(copy(storage.Party))
		if value then storage.Party = copy(value) end
		return true, value
	end,
	releaseMember = function(id, partyId) if holders[id] == partyId then holders[id] = nil end end,
	indexRemove = function() end, retainParty = function() end,
	setMatch = function(value) storage[value.MatchId] = copy(value); return true end,
	setServerMatch = function() return true end,
	updateMatch = function(id, fn)
		local nextValue = fn(copy(storage[id]))
		if nextValue ~= nil then storage[id] = nextValue end
		return true
	end,
}
mock.RaidMatchService = {
	isEnded = function() return finished end,
	isStarted = function() return combatStarted end,
	markEnded = function(result)
		finished = true
		if storage.M ~= nil then
			storage.M.State = "Ended"
			storage.M.Result = result
		end
	end,
	setStartFailureHandler = function(fn) mock.FailureHandler = fn end,
}
mock.ServerUpdateService = { wantsRestartLobby = function() return false end }
mock.PlayerDataService = {
	saveNowAwait = function() return true end,
	saveNowAwaitStatus = function()
		if mock.PlayerDataService.saveNowAwait() == false then
			return "Pending"
		end
		return "Saved"
	end,
}
mock.RaidSettlementService = {awaitPending = function() return true end}
mock.PlaceTeleportUtil = {teleportAsync = function(place, players, options)
	table.insert(teleports, {Place = place, Players = players, Options = options}); return true
end}
mock.LobbyTeleportService = {setPartyExitHandler = function(fn) mock.Exit = fn end,
	returnToLobby = function(user) table.insert(lobbyExits, user.UserId); return true end}
mock.OperationConfigService = {
	awaitSettled = function() end,
	combatBlockForUserIds = function() return nil end,
}
local checkCount = 0
local function check(value, message) assert(value, message); checkCount += 1 end
local function reset(count)
	clock = 1000; tasks = {}; callbacks = {}; teleports = {}; lobbyExits = {}; holders = {}; members = {}
	finished = false; combatStarted = false; reservationHook = nil
	mock.FailureHandler = nil
	mock.OperationConfigService.combatBlockForUserIds = function() return nil end
	mock.PlayerDataService.saveNowAwait = function() return true end
	mock.PlayerDataService.saveNowAwaitStatus = function()
		if mock.PlayerDataService.saveNowAwait() == false then
			return "Pending"
		end
		return "Saved"
	end
	mock.PlaceTeleportUtil.teleportAsync = function(place, players, options)
		table.insert(teleports, {Place = place, Players = players, Options = options}); return true
	end
	mock.RaidSettlementService.awaitPending = function() return true end
	playerService.PlayerAdded = event(); playerService.PlayerRemoving = event(); transport.TeleportInitFailed = event()
	local p = RaidPartyRules.newParty("P", {UserId=1, Name="one", DisplayName="one", TowerTier=10, DeckReady=true}, 10001, 1, "Public", clock)
	for id = 1, count do
		members[id] = player(id); holders[id] = "P"
		if id > 1 then RaidPartyRules.addMember(p, {UserId=id, Name=tostring(id), DisplayName=tostring(id), TowerTier=10, DeckReady=true}, 1, clock) end
	end
	p.State = "Departed"; p.MatchId = "M"; p.Phase = "Travel"
	storage = {Party = p, M = {MatchId="M", OwnerJobId="job", State="Active"}}
	return {MatchId="M", PartyId="P", AreaId=10001, Stage=1, CreatedAt=clock}
end
local function request(user, action, payload) task.spawn(function() remote.OnServerEvent:Fire(user, action, payload) end) end
