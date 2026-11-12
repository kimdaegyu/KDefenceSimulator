--!strict
--[[
	AdminService (Server, Lobby)
	역할: 운영툴 요청의 권한, 조회, 작업 등록, 테스트 전환, 공식 차단을 한곳에서 받습니다.
	      클라이언트가 보낸 보유량과 운영자 여부는 믿지 않습니다.
]]

local HttpService = game:GetService("HttpService")
local MessagingService = game:GetService("MessagingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local AdminOperationRules = require(Shared:WaitForChild("AdminOperationRules"))
local ReceiptAuditRules = require(Shared:WaitForChild("ReceiptAuditRules"))
local AreaStageStars = require(Shared:WaitForChild("AreaStageStars"))
local Constants = require(Shared:WaitForChild("Constants"))
local ItemData = require(Data:WaitForChild("ItemData"))
local Localization = require(Shared:WaitForChild("Localization"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local UnitData = require(Data:WaitForChild("UnitData"))
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaStageData = require(Data:WaitForChild("AreaStageData"))
local DeckRules = require(Shared:WaitForChild("Util"):WaitForChild("DeckRules"))

local Services = ServerScriptService:WaitForChild("Services")
local AdminBanService = require(Services:WaitForChild("AdminBanService"))
local AdminOperationProcessor = require(Services:WaitForChild("AdminOperationProcessor"))
local AdminOperationStore = require(Services:WaitForChild("AdminOperationStore"))
local AdminTestSessionService = require(Services:WaitForChild("AdminTestSessionService"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local ReceiptAuditService = require(Services:WaitForChild("ReceiptAuditService"))
local RequestGate = require(Services:WaitForChild("RequestGate"))
local ApiUsageMeter = require(Services:WaitForChild("ApiUsageMeter"))

local AdminService = {}

local FIELD_BY_ITEM = {
	[Constants.ItemId.Gold] = "Gold",
	[Constants.ItemId.Ruby] = "Ruby",
	[Constants.ItemId.AuraShard] = "AuraShard",
	[Constants.ItemId.CommonShardTicket] = "CommonShardTicket",
	[Constants.ItemId.RareShardTicket] = "RareShardTicket",
	[Constants.ItemId.EpicShardTicket] = "EpicShardTicket",
	[Constants.ItemId.LegendaryShardTicket] = "LegendaryShardTicket",
	[Constants.ItemId.ChampionShardTicket] = "ChampionShardTicket",
	[Constants.ItemId.Orb] = "Orb",
	[Constants.ItemId.NormalSummonTicket] = "NormalSummonTicket",
	[Constants.ItemId.SpecialSummonTicket] = "SpecialSummonTicket",
}

local catalogs: AdminOperationRules.Catalogs = { Items = {}, Units = {}, Stages = {} }
local requestGate = RequestGate.new({
	Actions = {
		Bootstrap = 0.5,
		Lookup = 0.6,
		Catalog = 0.4,
		History = 0.4,
		Receipts = 0.5,
		Register = 1,
		Cancel = 0.5,
		Test = 2,
		Ban = 2,
		Ack = 0.3,
	},
	Capacity = 8,
	RefillPerSecond = 2,
	MaxActionLength = 16,
	Clock = os.clock,
})
local lookups: { [Player]: { UserId: number, Token: string } } = {}
local names: { [number]: string } = {}
local noticeRemote: RemoteEvent? = nil
local started = false

local function buildCatalogs()
	local items = {}
	for _, itemId in ItemData.getAllItemIds() do
		local field = FIELD_BY_ITEM[itemId]
		local stats = ItemData.getItem(itemId)
		if field ~= nil and stats ~= nil then
			items[itemId] = {
				Id = itemId,
				Name = Localization.getText(stats.NameKey),
				Field = field,
				Min = stats.MinCount,
				Max = stats.MaxCount,
			}
		end
	end
	local units = {}
	for _, unitId in UnitData.getAllUnitIds() do
		local stats = UnitData.getUnit(unitId)
		if stats ~= nil then
			units[unitId] = {
				Id = unitId,
				Name = Localization.getText(stats.NameKey),
				StartLevel = UnitData.getStartLevel(unitId),
				Equippable = DeckRules.isEquippable(unitId),
			}
		end
	end
	local stages = {}
	for _, areaId in AreaData.getAllAreaIds() do
		local area = AreaData.getArea(areaId)
		local areaName = if area ~= nil then Localization.getText(area.NameKey) else ("Area " .. tostring(areaId))
		for _, stage in AreaStageData.getSortedStages(areaId) do
			table.insert(stages, {
				AreaId = areaId,
				AreaName = areaName,
				StageId = stage.StageId,
				MaxStars = AreaStageStars.StarCount,
			})
		end
	end
	catalogs = { Items = items, Units = units, Stages = stages }
	AdminOperationProcessor.setCatalogs(catalogs)
end

local function subjectName(kind: string, subjectId: number): string
	if kind == "Item" and catalogs.Items[subjectId] ~= nil then
		return catalogs.Items[subjectId].Name
	end
	if catalogs.Units[subjectId] ~= nil then
		return catalogs.Units[subjectId].Name
	end
	return "ID " .. tostring(subjectId)
end

local function publicNotices(data: PlayerDataSchema.PlayerData): { any }
	local rows = {}
	for _, notice in data.AdminOps.Notices do
		table.insert(rows, {
			Id = notice.Id,
			Kind = notice.Kind,
			Direction = notice.Direction,
			SubjectId = notice.SubjectId,
			Amount = notice.Amount,
			PublicCode = notice.PublicCode,
			Converted = notice.Converted == true,
			Name = subjectName(notice.Kind, notice.SubjectId),
		})
	end
	return rows
end

local function sendState(player: Player)
	local remote = noticeRemote
	if remote == nil or player.Parent == nil then
		return
	end
	local data = PlayerDataService.get(player)
	local record = AdminTestSessionService.current(player)
	remote:FireClient(player, {
		Notices = if data ~= nil and not PlayerDataService.isTestProfile(player) then publicNotices(data) else {},
		Test = if record ~= nil then { Active = true, SourceUserId = record.SourceUserId, CopiedAt = record.CopiedAt } else nil,
	})
end

local function deny(player: Player, mutating: boolean): string?
	if not OperationConfigService.isAdmin(player) then
		lookups[player] = nil
		return "NotAdmin"
	end
	if mutating and PlayerDataService.isTestProfile(player) then
		return "TestMode"
	end
	return nil
end

local function pageOf(rows: { any }, page: number): ({ any }, number)
	local size = AdminOperationRules.PAGE_SIZE
	local startIndex = math.max(0, (page - 1) * size)
	local slice = {}
	for index = startIndex + 1, math.min(#rows, startIndex + size) do
		table.insert(slice, rows[index])
	end
	return slice, #rows
end

local function catalogRows(kind: string, query: string): { any }
	local needle = string.lower(query)
	local rows = {}
	local function push(id: number, name: string)
		if needle == "" or string.find(string.lower(name), needle, 1, true) ~= nil or string.find(tostring(id), needle, 1, true) ~= nil then
			table.insert(rows, { Id = id, Name = name, Kind = kind })
		end
	end
	if kind == "Item" then
		for _, item in catalogs.Items do
			push(item.Id, item.Name)
		end
	else
		for _, unit in catalogs.Units do
			push(unit.Id, unit.Name)
		end
	end
	table.sort(rows, function(a, b)
		return a.Id < b.Id
	end)
	return rows
end

local function displayName(userId: number): string
	local cached = names[userId]
	if cached ~= nil then
		return cached
	end
	local ok, value = pcall(function()
		return Players:GetNameFromUserIdAsync(userId)
	end)
	if ok and typeof(value) == "string" and value ~= "" then
		names[userId] = value
		return value
	end
	return "확인 불가"
end

local function lookup(player: Player, userId: number): { [string]: any }
	local online = Players:GetPlayerByUserId(userId)
	local data = nil
	local source = "Snapshot"
	local savedAt = nil
	local warning = "다른 서버나 오프라인의 저장본이라 지금 플레이보다 오래됐을 수 있습니다."
	if online ~= nil and PlayerDataService.isLoaded(online) and not PlayerDataService.isTestProfile(online) then
		data = PlayerDataSchema.reconcile(PlayerDataService.get(online))
		source = "Live"
		warning = nil
		savedAt = nil
	else
		local saved, code, whenSaved = AdminTestSessionService.readSaved(userId)
		if saved == nil then
			lookups[player] = nil
			return { Ok = false, Code = code or "NotFound" }
		end
		data = saved
		savedAt = whenSaved
		if online ~= nil and PlayerDataService.isTestProfile(online) then
			warning = "이 유저는 테스트 프로필을 보고 있습니다. 아래는 저장된 본계정입니다."
		end
	end
	local token = HttpService:GenerateGUID(false)
	lookups[player] = { UserId = userId, Token = token }
	local view = AdminOperationRules.inspect(data :: any, catalogs)
	return {
		Ok = true,
		Token = token,
		UserId = userId,
		Name = displayName(userId),
		Online = if online ~= nil then "이 서버 접속 중" else "확인 불가",
		Source = source,
		SavedAt = savedAt,
		SavedAtText = AdminOperationRules.formatKst(savedAt or -1),
		SchemaVersion = data.Version,
		Warning = warning,
		View = view,
		BanState = "확인 불가",
	}
end

local lastWakeAt: { [number]: number } = {}
local wakeFollowUp: { [number]: boolean } = {}
local polling = false
local pollBusy = false
local subscribed = false

local function publishWake(userId: number)
	pcall(function()
		MessagingService:PublishAsync("AdminOpWake", userId)
	end)
end

local function processWake(userId: number)
	lastWakeAt[userId] = os.clock()
	local player = Players:GetPlayerByUserId(userId)
	if player == nil then
		return
	end
	ApiUsageMeter.add("AdminWakeHandled")
	AdminOperationProcessor.process(player)
end

local function handleWake(userId: number)
	ApiUsageMeter.add("AdminWakeReceived")
	local now = os.clock()
	local last = lastWakeAt[userId]
	if last ~= nil and now - last < AdminOperationRules.WAKE_DEBOUNCE_SECONDS then
		ApiUsageMeter.add("AdminWakeDebounced")
		if wakeFollowUp[userId] == true then
			return
		end
		wakeFollowUp[userId] = true
		local waitFor = AdminOperationRules.WAKE_DEBOUNCE_SECONDS - (now - last)
		task.delay(waitFor, function()
			wakeFollowUp[userId] = nil
			processWake(userId)
		end)
		return
	end
	processWake(userId)
end

local function sameLookup(player: Player, userId: number, token: unknown): boolean
	local current = lookups[player]
	return current ~= nil and current.UserId == userId and current.Token == token
end

local function onCommand(player: Player, payload: unknown): { [string]: any }
	if typeof(payload) ~= "table" then
		return { Ok = false, Code = "BadValue" }
	end
	local action = (payload :: any).Action
	if not requestGate:check(player, action) then
		return { Ok = false, Code = "RateLimited" }
	end
	if action == "Bootstrap" then
		local blocked = deny(player, false)
		if blocked ~= nil then
			return { Ok = false, Code = blocked }
		end
		sendState(player)
		return { Ok = true, Admin = true }
	end
	if action == "Ack" then
		local data = PlayerDataService.get(player)
		local noticeId = (payload :: any).Id
		if data == nil or typeof(noticeId) ~= "string" then
			return { Ok = false, Code = "BadValue" }
		end
		local removed = false
		PlayerDataService.update(player, function(draft)
			removed = AdminOperationRules.ackNotice(draft :: any, noticeId)
		end)
		if removed then
			local saved = PlayerDataService.saveNowAwait(player)
			if saved then
				AdminOperationStore.mutate(player.UserId, noticeId, AdminOperationRules.markAck)
			end
			sendState(player)
			return { Ok = saved, Code = if saved then "Ack" else "SaveUnconfirmed" }
		end
		sendState(player)
		return { Ok = false, Code = "BadValue" }
	end
	if action == "Lookup" then
		local userId = AdminOperationRules.parseUserId((payload :: any).UserId)
		if userId == nil then
			lookups[player] = nil
			return { Ok = false, Code = "BadValue" }
		end
		return lookup(player, userId)
	end
	if action == "Catalog" then
		local kind = (payload :: any).Kind
		local query = (payload :: any).Query
		local page = (payload :: any).Page
		if (kind ~= "Item" and kind ~= "Unit" and kind ~= "Fragment") or typeof(query) ~= "string" or #query > 32 or typeof(page) ~= "number" then
			return { Ok = false, Code = "BadValue" }
		end
		local rows, total = pageOf(catalogRows(if kind == "Item" then "Item" else "Unit", query), math.floor(page))
		return { Ok = true, Rows = rows, Total = total }
	end
	if action == "History" then
		local blocked = deny(player, false)
		if blocked ~= nil then
			return { Ok = false, Code = blocked }
		end
		local userId = AdminOperationRules.parseUserId((payload :: any).UserId)
		local page = (payload :: any).Page
		if userId == nil or typeof(page) ~= "number" or page < 1 or page > 20 then
			return { Ok = false, Code = "BadValue" }
		end
		local period = (payload :: any).Period
		local seconds = if period == "1" then 86400 elseif period == "7" then 7 * 86400 elseif period == "30" then 30 * 86400 else nil
		local rows, total = AdminOperationStore.list(userId, seconds, (payload :: any).Kind, (payload :: any).Status, math.floor(page))
		local publicRows = {}
		for _, op in rows do
			table.insert(publicRows, {
				Id = op.Id,
				CreatedAt = op.CreatedAt,
				CreatedAtText = AdminOperationRules.formatKst(op.CreatedAt),
				Kind = op.Kind,
				Direction = op.Direction,
				SubjectId = op.SubjectId,
				Amount = op.Amount,
				Status = op.Status,
				ActorUserId = op.ActorUserId,
				TargetUserId = op.TargetUserId,
				PrivateReason = op.PrivateReason,
				Before = op.Before,
				After = op.After,
				FailureCode = op.FailureCode,
				SavedAtText = AdminOperationRules.formatKst(op.SavedAt or -1),
				NoticeState = op.NoticeState,
				NoticeAck = op.NoticeAck == true,
				Name = subjectName(op.Kind, op.SubjectId),
			})
		end
		return { Ok = true, Rows = publicRows, Retained = total }
	end
	if action == "Register" or action == "Cancel" or action == "Ban" then
		local mode = deny(player, true)
		if mode ~= nil then
			return { Ok = false, Code = mode }
		end
	end
	if action == "Cancel" then
		local id = (payload :: any).Id
		local userId = AdminOperationRules.parseUserId((payload :: any).UserId)
		if typeof(id) ~= "string" or userId == nil then
			return { Ok = false, Code = "BadValue" }
		end
		local op, ok, code = AdminOperationStore.mutate(userId, id, function(current)
			return AdminOperationRules.cancel(current, os.time())
		end)
		if ok then
			publishWake(userId)
		end
		return { Ok = ok, Code = code, Status = if op ~= nil then op.Status else nil }
	end
	if action == "Register" then
		local userId = AdminOperationRules.parseUserId((payload :: any).UserId)
		if userId == nil or not sameLookup(player, userId, (payload :: any).Token) then
			return { Ok = false, Code = "StaleLookup" }
		end
		local input = {
			ActorUserId = player.UserId,
			TargetUserId = userId,
			RequestId = (payload :: any).RequestId,
			Kind = (payload :: any).Kind,
			Direction = (payload :: any).Direction,
			SubjectId = (payload :: any).SubjectId,
			Amount = (payload :: any).Amount,
			PublicCode = (payload :: any).PublicCode,
			PrivateReason = (payload :: any).PrivateReason,
		}
		local op, created, code = AdminOperationStore.begin(input, catalogs)
		if op ~= nil then
			publishWake(userId)
			local target = Players:GetPlayerByUserId(userId)
			if target ~= nil then
				-- 같은 서버로 되돌아오는 Wake 는 이 시각 기준으로 건너뜁니다.
				lastWakeAt[userId] = os.clock()
				AdminOperationProcessor.process(target)
			end
		end
		return { Ok = op ~= nil, Code = code, Created = created, Id = if op ~= nil then op.Id else nil, Status = if op ~= nil then op.Status else nil }
	end
	if action == "Test" then
		local source = (payload :: any).SourceUserId
		local result
		if source == 0 or source == "0" or source == "" then
			result = AdminTestSessionService.stop(player)
		else
			local userId = AdminOperationRules.parseUserId(source)
			if userId == nil then
				return { Ok = false, Code = "BadValue" }
			end
			result = AdminTestSessionService.start(player, userId)
		end
		local historyKind = if result.Code == "Stopped" then "TestEnd" else "TestStart"
		if result.Ok == true then
			local history = AdminOperationStore.begin({
				ActorUserId = player.UserId,
				TargetUserId = player.UserId,
				RequestId = tostring((payload :: any).RequestId or HttpService:GenerateGUID(false)),
				Kind = historyKind,
				Direction = if historyKind == "TestEnd" then "End" else "Start",
				SubjectId = result.SourceUserId or 0,
				Amount = 0,
				PublicCode = "AdminGrant",
				PrivateReason = historyKind,
			}, catalogs)
			if history ~= nil then
				AdminOperationStore.mutate(player.UserId, history.Id, function(current)
					return AdminOperationRules.settle(current, "Complete", os.time(), current.LeaseToken, { NoticeState = "NotApplicable" })
				end)
			end
		end
		sendState(player)
		return result
	end
	if action == "Ban" then
		local userId = AdminOperationRules.parseUserId((payload :: any).UserId)
		if userId == nil or not sameLookup(player, userId, (payload :: any).Token) then
			return { Ok = false, Code = "StaleLookup" }
		end
		local input = {
			ActorUserId = player.UserId,
			TargetUserId = userId,
			RequestId = (payload :: any).RequestId,
			Kind = (payload :: any).Kind,
			Direction = (payload :: any).Kind,
			SubjectId = 0,
			Amount = 0,
			PublicCode = "AdminGrant",
			PrivateReason = (payload :: any).PrivateReason,
			Days = (payload :: any).Days,
			DisplayReason = (payload :: any).DisplayReason,
		}
		local op, created, code = AdminOperationStore.begin(input :: any, catalogs)
		if op == nil then
			return { Ok = false, Code = code }
		end
		if not created then
			return { Ok = true, Code = "Exists", Id = op.Id, Status = op.Status }
		end
		local won = AdminOperationStore.mutate(userId, op.Id, function(current)
			local nextOp, ok = AdminOperationRules.beginApi(current, "api")
			return nextOp, ok, if ok then "Api" else "Busy"
		end)
		if won == nil or won.LeaseToken ~= "api" then
			return { Ok = true, Code = "Exists", Id = op.Id, Status = if won ~= nil then won.Status else op.Status }
		end
		local apiResult = AdminBanService.execute(input, OperationConfigService.adminIds(), op.Id)
		local status = if apiResult.Ok == true then "Complete" elseif apiResult.Uncertain == true then "Uncertain" else "Failed"
		AdminOperationStore.mutate(userId, op.Id, function(current)
			return AdminOperationRules.settle(current, status, os.time(), "api", {
				FailureCode = apiResult.Code,
				NoticeState = "Roblox",
			})
		end)
		return { Ok = apiResult.Ok == true, Code = apiResult.Code, Id = op.Id, Status = status, BanState = "확인 불가" }
	end
	if action == "Receipts" then
		local blocked = deny(player, false)
		if blocked ~= nil then
			return { Ok = false, Code = blocked }
		end
		local requestedUserId = AdminOperationRules.parseUserId((payload :: any).UserId)
		local purchaseText = (payload :: any).PurchaseId
		local now = os.time()
		local period = (payload :: any).Period
		local fromTime = nil
		local toTime = nil
		if period == "7" then
			fromTime = now - 7 * 86400
		elseif period == "30" then
			fromTime = now - 30 * 86400
		elseif typeof(period) == "table" then
			fromTime = if typeof(period.From) == "number" then period.From else nil
			toTime = if typeof(period.To) == "number" then period.To else nil
		end
		local function present(entry: any): { [string]: any }
			local grants = {}
			for _, line in entry.Grants or {} do
				table.insert(grants, {
					Kind = line.Kind,
					DataId = line.DataId,
					EntitlementKey = line.EntitlementKey,
					PassId = line.PassId,
					Name = line.NameSnapshot,
					Amount = line.Amount,
					Before = line.Before,
					After = line.After,
					Conversion = line.Conversion,
				})
			end
			return {
				PurchaseId = entry.PurchaseId,
				UserId = entry.UserId,
				ProductId = entry.ProductId,
				ProductKind = entry.ProductKind,
				ShopId = entry.ShopId,
				PassId = entry.PassId,
				ProductName = entry.ProductNameSnapshot,
				CurrencySpent = entry.CurrencySpent,
				CurrencyType = entry.CurrencyType,
				ProductPurchaseChannel = entry.ProductPurchaseChannel,
				PlaceIdWherePurchased = entry.PlaceIdWherePurchased,
				ProcessingPlaceId = entry.ProcessingPlaceId,
				JobId = entry.JobId,
				FirstReceivedAtText = AdminOperationRules.formatKst(entry.FirstReceivedAt or -1),
				LastReceivedAtText = AdminOperationRules.formatKst(entry.LastReceivedAt or -1),
				SaveConfirmedAtText = AdminOperationRules.formatKst(entry.SaveConfirmedAt or -1),
				RecoveryConfirmedAtText = AdminOperationRules.formatKst(entry.RecoveryConfirmedAt or -1),
				AttemptCount = entry.AttemptCount,
				Grants = grants,
				GrantSummary = ReceiptAuditRules.grantSummary(entry.Grants, entry.Legacy == true),
				SaveState = entry.SaveState,
				SaveMessage = ReceiptAuditRules.saveMessage(entry),
				Evidence = entry.Evidence,
				ProcessingState = entry.ProcessingState,
				LastErrorCode = entry.LastErrorCode,
				AuditSyncState = entry.AuditSyncState,
				SyncMessage = ReceiptAuditRules.syncMessage(entry),
				LastDecisionPrepared = entry.LastDecisionPrepared,
				Legacy = entry.Legacy == true,
			}
		end
		if typeof(purchaseText) == "string" and purchaseText ~= "" then
			local purchaseId = ReceiptAuditRules.validPurchaseId(purchaseText)
			if purchaseId == nil then
				return { Ok = false, Code = "BadValue" }
			end
			local record, loadedOk = ReceiptAuditService.readDetail(purchaseId)
			if not loadedOk then
				return { Ok = false, Code = "Store" }
			end
			local found = ReceiptAuditRules.lookup(record, requestedUserId)
			if found.Found ~= true then
				return { Ok = true, Rows = {}, Empty = true }
			end
			local detail = present(found.Record)
			return { Ok = true, Rows = { detail }, Detail = detail, Mismatch = found.Mismatch == true, Empty = false }
		end
		if requestedUserId == nil then
			return { Ok = false, Code = "BadValue" }
		end
		local index, indexOk = ReceiptAuditService.readIndex(requestedUserId)
		if not indexOk then
			return { Ok = false, Code = "Store" }
		end
		local cursor = (payload :: any).Cursor
		local parsedCursor = nil
		if typeof(cursor) == "table" and typeof(cursor.At) == "number" and typeof(cursor.PurchaseId) == "string" then
			parsedCursor = { At = cursor.At, PurchaseId = cursor.PurchaseId }
		end
		local page, nextCursor = ReceiptAuditRules.query(index, {
			From = fromTime,
			To = toTime,
			SaveState = (payload :: any).SaveState,
		}, parsedCursor, (payload :: any).PageSize)
		local rows = {}
		for _, row in page do
			table.insert(rows, {
				PurchaseId = row.PurchaseId,
				PurchaseIdShort = string.sub(row.PurchaseId, 1, 8),
				FirstReceivedAtText = AdminOperationRules.formatKst(row.FirstReceivedAt or -1),
				ProductId = row.ProductId,
				ProductName = row.ProductNameSnapshot,
				CurrencySpent = row.CurrencySpent,
				GrantSummary = row.GrantSummary,
				SaveState = row.SaveState,
				Legacy = row.Legacy == true,
			})
		end
		return { Ok = true, Rows = rows, NextCursor = nextCursor, Empty = #rows == 0 }
	end
	return { Ok = false, Code = "BadValue" }
end

function AdminService.init()
	if started then
		return
	end
	started = true
	buildCatalogs()
	AdminTestSessionService.init()
	local command, notice = AdminTestSessionService.ensureRemotes()
	noticeRemote = notice
	command.OnServerInvoke = onCommand
	AdminOperationProcessor.onApplied(function(player)
		sendState(player)
	end)
	PlayerDataService.onLoaded(function(player)
		AdminOperationProcessor.process(player)
		local recorded, recordError = pcall(function()
			require(Services:WaitForChild("AnalyticsEventService")).onLobbyReady(player)
		end)
		if not recorded then
			warn(`[Analytics] TotalData 기록을 건너뜁니다: {recordError}`)
		end
		sendState(player)
	end)
	if not subscribed then
		subscribed = true
		pcall(function()
			MessagingService:SubscribeAsync("AdminOpWake", function(message)
				local userId = tonumber(message.Data)
				if userId == nil then
					return
				end
				handleWake(userId)
			end)
		end)
	end
	if not polling then
		polling = true
		task.spawn(function()
			while polling do
				local players = Players:GetPlayers()
				if #players == 0 then
					task.wait(AdminOperationRules.RECONCILE_SECONDS)
					continue
				end
				local slot = AdminOperationRules.RECONCILE_SECONDS / #players
				for _, player in players do
					if not polling then
						return
					end
					if player.Parent ~= nil then
						ApiUsageMeter.add("AdminPoll")
						pollBusy = true
						local processed, processErr = pcall(AdminOperationProcessor.process, player)
						pollBusy = false
						if not processed then
							warn(`[AdminService] 운영 작업 보정 조회 실패: {processErr}`)
						end
					end
					if not polling then
						return
					end
					task.wait(slot)
				end
			end
		end)
		game:BindToClose(function()
			polling = false
			local deadline = os.clock() + 25
			while pollBusy and os.clock() < deadline do
				task.wait()
			end
		end)
	end
	Players.PlayerRemoving:Connect(function(player)
		lookups[player] = nil
		requestGate:forget(player)
		lastWakeAt[player.UserId] = nil
		wakeFollowUp[player.UserId] = nil
	end)
end

return AdminService
