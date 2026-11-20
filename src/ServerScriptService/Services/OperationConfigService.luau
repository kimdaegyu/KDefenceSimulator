--!strict
--[[
	OperationConfigService (Server)
	역할: 경험의 ConfigService 스냅샷 하나를 읽고, 검증된 운영 상태만 적용합니다.
	      플레이어별 타기팅과 GetConfigForPlayerAsync 는 쓰지 않습니다.
	      서버 사이 전파는 Roblox 설정 갱신에 맡기며, 동시에 막힌다고 보장하지 않습니다.
	      MessagingService 나 DataStore 를 설정의 두 번째 원본으로 만들지 않습니다.
	      SetTestingValue / ClearTestingValue 는 Studio 세션에서만 호출할 수 있고, 시작 시 자동 호출하지 않습니다.
]]

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local OperationConfigRules = require(Shared:WaitForChild("OperationConfigRules"))
local EnvironmentConfig = require(Shared:WaitForChild("EnvironmentConfig"))
local LoadingPolicy = require(Shared:WaitForChild("LoadingPolicy"))
local ShopData = require(Data:WaitForChild("ShopData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local PassMainData = require(Data:WaitForChild("PassMainData"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local RequestGate = require(Services:WaitForChild("RequestGate"))

type State = OperationConfigRules.State
type PublicView = OperationConfigRules.PublicView

local REMOTE_FOLDER_NAME = "OperationRemotes"
local FIRST_WAIT_SECONDS = 8
local LOG_INTERVAL_SECONDS = 15

local MESSAGES: { [string]: string } = {
	ConfigPending = "운영 설정을 확인하는 중이라 잠시 후 다시 시도해 주세요.",
	ShopClosed = "지금은 구매할 수 없는 상품입니다.",
	StageClosed = "지금은 입장할 수 없는 스테이지입니다.",
	Maintenance = "점검 중에는 시작할 수 없습니다.",
	GachaOff = "지금은 소환할 수 없습니다.",
	LevelUpOff = "지금은 유닛을 레벨업할 수 없습니다.",
	AuraOff = "지금은 오오라를 강화할 수 없습니다.",
	SweepOff = "점검 중에는 소탕할 수 없습니다.",
	ServerUpdate = "서버를 최신 버전으로 옮기는 중이라 지금은 시작할 수 없습니다.",
}

local OperationConfigService = {}

local initialized = false
local placeName = "Unknown"
local firstDone = false
local awaiters: { { Thread: thread, Done: boolean } } = {}
local lastLogAt: { [string]: number } = {}
local retryToken = 0
local stateRemote: RemoteEvent? = nil
local noticeRemote: RemoteEvent? = nil
local runtime: OperationConfigRules.Runtime? = nil
local appliedListeners: { (OperationConfigRules.State) -> () } = {}
local activityBlock: ((Player) -> boolean)? = nil

local requestGate = RequestGate.new({
	Actions = {
		Leave = 1,
		Purchase = 0.4,
		GetState = 0.5,
		Admin = 0.5,
	},
	Capacity = 8,
	RefillPerSecond = 2,
	MaxActionLength = 16,
	Clock = os.clock,
})

local catalogs: OperationConfigRules.Catalogs = {
	shopExists = function(id: number): boolean
		return ShopData.getById(id) ~= nil
	end,
	stageExists = function(id: number): boolean
		return AreaStageData.getById(id) ~= nil
	end,
}

local function logEvent(actorUserId: number, action: string, target: string, result: string)
	local key = `{actorUserId}:{action}:{result}`
	local now = os.clock()
	local previous = lastLogAt[key]
	if previous ~= nil and now - previous < LOG_INTERVAL_SECONDS then
		return
	end
	lastLogAt[key] = now
	warn(`[OperationConfig] place={placeName} t={os.time()} actor={actorUserId} action={action} target={target} result={result}`)
end

local function markFirst()
	if firstDone then
		return
	end
	firstDone = true
	local pending = awaiters
	awaiters = {}
	for _, waiter in pending do
		if not waiter.Done then
			waiter.Done = true
			task.spawn(waiter.Thread)
		end
	end
end

function OperationConfigService.awaitSettled(timeoutSeconds: number?)
	if firstDone then
		return
	end
	local waiter = { Thread = coroutine.running(), Done = false }
	table.insert(awaiters, waiter)
	task.delay(timeoutSeconds or FIRST_WAIT_SECONDS, function()
		if waiter.Done then
			return
		end
		waiter.Done = true
		task.spawn(waiter.Thread)
	end)
	coroutine.yield()
end

local function currentState(): State
	local active = runtime
	if active == nil then
		return OperationConfigRules.initialState()
	end
	return active:getState()
end

local function viewFor(player: Player): PublicView
	return OperationConfigRules.publicView(currentState(), player.UserId)
end

local function sendState(player: Player)
	local remote = stateRemote
	if remote == nil or player.Parent == nil then
		return
	end
	remote:FireClient(player, viewFor(player))
end

local function broadcast()
	local snapshot = OperationConfigRules.cloneState(currentState())
	local remote = stateRemote
	if remote == nil then
		return
	end
	task.defer(function()
		for _, player in Players:GetPlayers() do
			if player.Parent ~= nil then
				remote:FireClient(player, OperationConfigRules.publicView(snapshot, player.UserId))
			end
		end
	end)
end

function OperationConfigService.notify(player: Player, reason: string)
	logEvent(player.UserId, "Reject", reason, reason)
	local remote = noticeRemote
	if remote ~= nil and player.Parent ~= nil then
		remote:FireClient(player, reason)
	end
end

function OperationConfigService.travelMessage(reason: string): string
	return LoadingPolicy.formatError("LD-OPERATION", MESSAGES[reason] or MESSAGES.ConfigPending)
end

local function stageSheetId(areaId: number, stage: number): number?
	local entry = AreaStageData.getStage(areaId, stage)
	if entry == nil then
		return nil
	end
	return entry.Id
end

function OperationConfigService.getState(): State
	return currentState()
end

function OperationConfigService.bindApplied(listener: (State) -> ())
	table.insert(appliedListeners, listener)
end

-- Lobby 가 Draining 일 때만 새 소비를 막습니다. 영수증 지급 경로는 이 함수를 타지 않습니다.
function OperationConfigService.setActivityBlock(block: ((Player) -> boolean)?)
	activityBlock = block
end

function OperationConfigService.spendBlock(player: Player, kind: string): string?
	local reason = OperationConfigRules.spendBlock(currentState(), player.UserId, kind)
	if reason ~= nil then
		return reason
	end
	local block = activityBlock
	if block ~= nil and block(player) then
		return "ServerUpdate"
	end
	return nil
end

function OperationConfigService.combatBlockReason(player: Player, areaId: number, stage: number): string?
	local reason = OperationConfigRules.combatBlock(currentState(), player.UserId, stageSheetId(areaId, stage))
	if reason ~= nil then
		logEvent(player.UserId, "Combat", `{areaId}:{stage}`, reason)
	end
	return reason
end

function OperationConfigService.combatBlockForUserIds(userIds: { number }, areaId: number, stage: number): string?
	local reason = OperationConfigRules.combatBlockForUserIds(currentState(), userIds, stageSheetId(areaId, stage))
	if reason ~= nil then
		logEvent(0, "CombatRoster", `{areaId}:{stage}`, reason)
	end
	return reason
end

local function configService(): any
	local ok, service = pcall(function()
		return game:GetService("ConfigService")
	end)
	if not ok then
		return nil
	end
	return service
end

local function errorNameOf(snapshot: any): string
	local ok, err = pcall(function()
		return snapshot.Error
	end)
	if not ok then
		return "CallFailed"
	end
	if err == nil then
		return "None"
	end
	if typeof(err) == "EnumItem" then
		return err.Name
	end
	return tostring(err)
end

local function ensureFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = REMOTE_FOLDER_NAME
	folder.Parent = ReplicatedStorage
	return folder
end

local function ensureRemote(folder: Folder, name: string, className: "RemoteEvent" | "RemoteFunction"): Instance
	local existing = folder:FindFirstChild(name)
	if existing ~= nil then
		assert(existing.ClassName == className, `{name} must be a {className}`)
		return existing
	end
	local created = Instance.new(className)
	created.Name = name
	created.Parent = folder
	return created
end

local function positiveId(value: unknown): number?
	if typeof(value) ~= "number" or value % 1 ~= 0 or value < 1 or value > OperationConfigRules.SAFE_INT_MAX then
		return nil
	end
	return value
end

local function scheduleRetry()
	local active = runtime
	if active == nil then
		return
	end
	local delaySeconds = active:retryDelay()
	if delaySeconds == nil then
		return
	end
	retryToken += 1
	local token = retryToken
	task.delay(delaySeconds, function()
		if token ~= retryToken or runtime == nil then
			return
		end
		runtime:step(os.clock())
	end)
end

local function onLeave(player: Player)
	if not requestGate:check(player, "Leave") then
		logEvent(player.UserId, "Leave", "self", "RateLimited")
		return
	end
	if placeName ~= "Lobby" then
		logEvent(player.UserId, "Leave", "self", "WrongPlace")
		return
	end
	if not OperationConfigRules.shouldKick(currentState(), player.UserId) then
		logEvent(player.UserId, "Leave", "self", "Ignored")
		return
	end
	if PlayerDataService.get(player) ~= nil then
		PlayerDataService.saveNowAwait(player)
	end
	if player.Parent == nil or not OperationConfigRules.shouldKick(currentState(), player.UserId) then
		logEvent(player.UserId, "Leave", "self", "IgnoredAfterSave")
		return
	end
	logEvent(player.UserId, "Leave", "self", "Kick")
	player:Kick("점검으로 현재 경험 접속을 종료합니다.")
end

local function onPurchase(player: Player, payload: unknown): { [string]: any }
	if not requestGate:check(player, "Purchase") then
		logEvent(player.UserId, "Purchase", "?", "RateLimited")
		return { Ok = false, Reason = "RateLimited" }
	end
	if typeof(payload) ~= "table" then
		logEvent(player.UserId, "Purchase", "?", "BadValue")
		return { Ok = false, Reason = "BadValue" }
	end
	local kind = OperationConfigRules.purchaseKind((payload :: any).Kind)
	local id = positiveId((payload :: any).Id)
	if kind == nil or id == nil then
		logEvent(player.UserId, "Purchase", "?", "BadValue")
		return { Ok = false, Reason = "BadValue" }
	end
	OperationConfigService.awaitSettled()
	local block = activityBlock
	if block ~= nil and block(player) then
		logEvent(player.UserId, "Purchase", `{kind}:{id}`, "ServerUpdate")
		return { Ok = false, Reason = "ServerUpdate" }
	end
	if PlayerDataService.isTestProfile(player) then
		logEvent(player.UserId, "Purchase", `{kind}:{id}`, "TestMode")
		return { Ok = false, Reason = "TestMode" }
	end
	if not EnvironmentConfig.AllowsOperations() then
		logEvent(player.UserId, "Purchase", `{kind}:{id}`, "Environment")
		return { Ok = false, Reason = "Environment" }
	end
	if PlayerDataService.get(player) == nil then
		logEvent(player.UserId, "Purchase", `{kind}:{id}`, "DataNotLoaded")
		return { Ok = false, Reason = "DataNotLoaded" }
	end

	local productId: number? = nil
	local shopId: number? = nil
	if kind == "Shop" then
		local product = ShopData.getById(id)
		if product == nil or not ShopData.isPurchasable(product) then
			logEvent(player.UserId, "Purchase", `Shop:{id}`, "BadValue")
			return { Ok = false, Reason = "BadValue" }
		end
		shopId = product.Id
		productId = product.DeveloperProductId
	else
		local schedule = PassMainData.getSchedule(id)
		if schedule == nil or schedule.PremiumProductId <= 0 then
			logEvent(player.UserId, "Purchase", `Pass:{id}`, "BadValue")
			return { Ok = false, Reason = "BadValue" }
		end
		productId = schedule.PremiumProductId
	end

	local reason = OperationConfigRules.robuxBlock(currentState(), shopId)
	if reason ~= nil then
		logEvent(player.UserId, "Purchase", `{kind}:{id}`, reason)
		return { Ok = false, Reason = reason }
	end
	local prompted, promptErr = pcall(function()
		MarketplaceService:PromptProductPurchase(player, productId :: number)
	end)
	if not prompted then
		logEvent(player.UserId, "Purchase", `{kind}:{id}`, "PromptFailed")
		warn(`[OperationConfig] 구매창을 열지 못했습니다: {promptErr}`)
		return { Ok = false, Reason = "PromptFailed" }
	end
	logEvent(player.UserId, "Purchase", `{kind}:{id}`, "Prompted")
	return { Ok = true, ProductId = productId }
end

local function onAdmin(player: Player, action: unknown): { [string]: any }
	if not requestGate:check(player, "Admin") then
		return { Ok = false, Reason = "RateLimited" }
	end
	if not OperationConfigRules.isAllowedAdminAction(action) then
		logEvent(player.UserId, "Admin", tostring(action), "BadValue")
		return { Ok = false, Reason = "BadValue" }
	end
	local state = currentState()
	if not OperationConfigRules.isAdmin(state, player.UserId) then
		logEvent(player.UserId, "Admin", "GetState", "NotAdmin")
		return { Ok = false, Reason = "NotAdmin" }
	end
	logEvent(player.UserId, "Admin", "GetState", "Ok")
	local view = OperationConfigRules.publicView(state, player.UserId)
	return {
		Ok = true,
		AdminValid = state.AdminValid,
		Ready = view.Ready,
		MaintenanceApplies = view.MaintenanceApplies,
		RobuxShopCloseAll = view.RobuxShopCloseAll,
		StageCloseAll = view.StageCloseAll,
		GachaOff = view.GachaOff,
		UnitLevelUpOff = view.UnitLevelUpOff,
		AuraPowerUpOff = view.AuraPowerUpOff,
		NoticeCount = #view.Notices,
	}
end

local function onGetState(player: Player): PublicView?
	if not requestGate:check(player, "GetState") then
		return nil
	end
	return viewFor(player)
end

function OperationConfigService.isAdmin(player: Player): boolean
	return OperationConfigRules.isAdmin(currentState(), player.UserId)
end

function OperationConfigService.adminIds(): { [number]: boolean }
	local state = currentState()
	local copy: { [number]: boolean } = {}
	if state.AdminValid then
		for userId in state.AdminUserIds do
			copy[userId] = true
		end
	end
	return copy
end

function OperationConfigService.setStudioTestingValue(key: string, value: any)
	if not OperationConfigRules.allowStudioTesting(RunService:IsStudio()) then
		warn("[OperationConfig] SetTestingValue 는 Studio 세션 밖에서 무시합니다. 라이브 기본값으로 남지 않습니다.")
		return
	end
	local service = configService()
	if service == nil then
		return
	end
	pcall(function()
		service:SetTestingValue(key, value)
	end)
end

function OperationConfigService.clearStudioTestingValue(key: string)
	if not OperationConfigRules.allowStudioTesting(RunService:IsStudio()) then
		warn("[OperationConfig] ClearTestingValue 는 Studio 세션 밖에서 무시합니다.")
		return
	end
	local service = configService()
	if service == nil then
		return
	end
	pcall(function()
		service:ClearTestingValue(key)
	end)
end

function OperationConfigService.init(place: string)
	if initialized then
		return
	end
	initialized = true
	placeName = place

	local folder = ensureFolder()
	stateRemote = ensureRemote(folder, "State", "RemoteEvent") :: RemoteEvent
	noticeRemote = ensureRemote(folder, "Notice", "RemoteEvent") :: RemoteEvent
	local leaveRemote = ensureRemote(folder, "Leave", "RemoteEvent") :: RemoteEvent
	local purchaseRemote = ensureRemote(folder, "Purchase", "RemoteFunction") :: RemoteFunction
	local getStateRemote = ensureRemote(folder, "GetState", "RemoteFunction") :: RemoteFunction
	local adminRemote = ensureRemote(folder, "Admin", "RemoteFunction") :: RemoteFunction

	leaveRemote.OnServerEvent:Connect(onLeave)
	purchaseRemote.OnServerInvoke = onPurchase
	getStateRemote.OnServerInvoke = onGetState
	adminRemote.OnServerInvoke = onAdmin

	local connected = false
	local provider = {
		fetch = function(_self: any): (boolean, any)
			local service = configService()
			if service == nil then
				return false, nil
			end
			local ok, snapshot = pcall(function()
				return service:GetConfigAsync()
			end)
			if not ok or snapshot == nil then
				logEvent(0, "Config", "fetch", "CallFailed")
				return false, nil
			end
			if not connected then
				connected = true
				snapshot.UpdateAvailable:Connect(function()
					local active = runtime
					if active ~= nil then
						active:signalUpdate()
					end
				end)
			end
			return true, snapshot
		end,
		refresh = function(_self: any, snapshot: any): (boolean, string?)
			local ok, err = pcall(function()
				snapshot:Refresh()
			end)
			if not ok then
				logEvent(0, "Config", "refresh", "RefreshFailed")
				return false, tostring(err)
			end
			return true, nil
		end,
		read = function(_self: any, snapshot: any): OperationConfigRules.RawRead
			local name = errorNameOf(snapshot)
			if name ~= "None" then
				return { Ok = false, Error = name, Outdated = false, Values = {} }
			end
			local values: { [string]: { Present: boolean, Value: any } } = {}
			for _, key in OperationConfigRules.keyOrder() do
				local ok, value = pcall(function()
					return snapshot:GetValue(key)
				end)
				if not ok then
					return { Ok = false, Error = "CallFailed", Outdated = false, Values = {} }
				end
				values[key] = { Present = value ~= nil, Value = value }
			end
			local outdated = false
			pcall(function()
				outdated = snapshot.Outdated == true
			end)
			return { Ok = true, Error = "None", Outdated = outdated, Values = values }
		end,
	}

	runtime = OperationConfigRules.createRuntime(provider, catalogs, math.random, function(_state: State, errors: { string })
		for _, message in errors do
			logEvent(0, "Config", "apply", message)
		end
		markFirst()
		broadcast()
		scheduleRetry()
		local snapshot = OperationConfigRules.cloneState(_state)
		for _, listener in appliedListeners do
			task.defer(listener, snapshot)
		end
	end, os.clock)

	Players.PlayerAdded:Connect(function(player: Player)
		sendState(player)
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		requestGate:forget(player)
	end)
	for _, player in Players:GetPlayers() do
		sendState(player)
	end

	task.spawn(function()
		local active = runtime
		if active ~= nil then
			active:start(os.clock())
		end
	end)
end

return OperationConfigService
