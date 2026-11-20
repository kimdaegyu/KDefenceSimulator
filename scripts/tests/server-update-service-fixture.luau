local clock = 0
local queue = {}
local modules = {}
local calls = {}
local messages = {}
local objects = {}
local player
local config
local listener
local saveStatus = "Saved"
local activeCombat = false
local syncFailure = false
local guid = 0
local realTypeof = typeof
local function typeof(value)
	return if type(value) == "table" and value.MockType then value.MockType else realTypeof(value)
end
local function signal()
	local handlers = {}
	return { MockType = "RBXScriptSignal", Connect = function(_, fn) table.insert(handlers, fn) end,
		Fire = function(_, ...) for _, fn in handlers do fn(...) end end }
end
local task = {}
function task.delay(seconds, fn, ...)
	table.insert(queue, { At = clock + seconds, Fn = fn, Args = table.pack(...) })
end
function task.spawn(fn, ...) task.delay(0, fn, ...) end
function task.wait(seconds) return coroutine.yield(seconds or 0) end
local function advance(seconds)
	local target = clock + seconds
	local steps = 0
	while true do
		table.sort(queue, function(a,b) return a.At < b.At end)
		local nextTask = queue[1]
		if not nextTask or nextTask.At > target then break end
		table.remove(queue,1); clock = nextTask.At; steps += 1
		assert(steps < 1000, "scheduler loop")
		local thread = if type(nextTask.Fn) == "thread" then nextTask.Fn else coroutine.create(nextTask.Fn)
		local ok, waitTime = coroutine.resume(thread, table.unpack(nextTask.Args))
		assert(ok, tostring(waitTime))
		if coroutine.status(thread) ~= "dead" then task.delay(waitTime, thread) end
	end
	clock = target
end
local Instance = {}
function Instance.new(class)
	local object = { MockType = "Instance", ClassName = class, OnServerEvent = signal() }
	function object:IsA(name) return name == self.ClassName end
	function object:FindFirstChild(name) return objects[name] end
	function object:SetTeleportData(data) self.Data = table.clone(data) end
	function object:GetTeleportData() return if self.Data then table.clone(self.Data) else nil end
	function object:FireClient(_, payload) table.insert(messages, if payload then payload.Phase else "Clear") end
	setmetatable(object, { __newindex = function(t,k,v) rawset(t,k,v); if k == "Name" then objects[v] = t end end })
	return object
end
local node = {}
function node:WaitForChild(name) return if name == "Shared" or name == "Services" then node else name end
function node:FindFirstChild(name) return objects[name] end
local script = { Parent = node }
local services = {}
local game = { PlaceVersion = 10, PlaceId = 2 }
function game:GetService(name) return services[name] end
local function require(name) return assert(modules[name], name) end
local function warn(...) end
local DateTime = { now = function() return { UnixTimestamp = 1000 + clock } end }
local function reset(mode)
	clock = 0; queue = {}; calls = {}; messages = {}; objects = {}; saveStatus = "Saved"; activeCombat = false; syncFailure = false
	player = { Parent = true, UserId = 123, GetJoinData = function() return { TeleportData = {} } end }
	config = { Ready = true, LobbyUpdate = { Valid = true, Mode = mode or "Drain", MinPlaceVersion = 11 }, GameUpdate = { Valid = true, Mode = mode or "Drain", MinPlaceVersion = 11 } }
	services.Players = { PlayerAdded = signal(), PlayerRemoving = signal(), GetPlayers = function() return { player } end }
	services.ReplicatedStorage = node
	services.RunService = { IsStudio = function() return false end }
	services.TeleportService = { TeleportInitFailed = signal() }
	services.HttpService = { GenerateGUID = function() guid += 1; return tostring(guid) end }
	game.ServerRestartScheduled = signal()
	modules = {
		Constants = { PlaceId = { Lobby = 1, Game = 2 } }, ServerUpdateRules = ServerUpdateRules,
		OperationConfigService = { getState = function() return config end, bindApplied = function(fn) listener = fn end, setActivityBlock = function() end },
		PlayerDataService = { isLoaded = function() return true end, saveNowAwaitStatus = function() return saveStatus end },
		PlaceTeleportUtil = { teleportAsync = function(place, _, options)
			table.insert(calls, { Place = place, Options = options, Data = options:GetTeleportData() })
			return not syncFailure, "Failure"
		end },
		AreaTeleportService = { reservePersonalMove = function(_,_,_,extra)
			local options = Instance.new("TeleportOptions"); options.ReservedServerId = "personal"; options:SetTeleportData(extra)
			return true, nil, { Options = options, SessionId = "session" }
		end, retireUnusedSession = function() end },
		RaidPartyService = { isRaidDeparting = function() return false end },
		RaidSettlementService = { isClaimInProgress = function() return false end },
		InGameService = { IsMatchActive = false },
		RaidMatchService = { isPartyMatch = function() return false end },
	}
end
local function failCall(call, id)
	local copy = Instance.new("TeleportOptions")
	copy.ReservedServerId = call.Options.ReservedServerId
	local data = table.clone(call.Data)
	if id then data.UpdateAttemptId = id end
	copy:SetTeleportData(data)
	services.TeleportService.TeleportInitFailed:Fire(player, { Name = "Failure" }, "failure", call.Place, copy)
end
