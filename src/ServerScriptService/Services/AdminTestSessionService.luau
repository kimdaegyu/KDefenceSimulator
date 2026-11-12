--!strict
--[[
	AdminTestSessionService (Server)
	역할: 운영자 본계정을 유지한 채 다른 DataStore 의 테스트 프로필로 전환합니다.
	      본계정 키에 복제 데이터를 쓰지 않고, 끝날 때 백업으로 되돌리지도 않습니다.
	      텔레포트 토큰은 한 번만 쓰며, 토큰 없는 재접속은 본계정으로 돌아갑니다.
]]

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AdminOperationRules = require(Shared:WaitForChild("AdminOperationRules"))
local Constants = require(Shared:WaitForChild("Constants"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PlayerDataStorageCodec = require(Shared:WaitForChild("PlayerDataStorageCodec"))

local Services = script.Parent
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local PlayerDataStoreProxy = require(Services:WaitForChild("PlayerDataStoreProxy"))

local Packages = ServerStorage:FindFirstChild("Packages")
local DocumentService = require((Packages :: Instance):WaitForChild("DocumentService"))

local AdminTestSessionService = {}

local sessionStore = nil
local testDocuments = nil
local started = false

local function sessions()
	if sessionStore == nil then
		sessionStore = DataStoreService:GetDataStore(Constants.AdminData.TestSessionStoreName)
	end
	return sessionStore
end

local function documents()
	if testDocuments == nil then
		PlayerDataStorageCodec.setWriteCompressed(Constants.PlayerData.WriteCompressed)
		testDocuments = DocumentService.DocumentStore.new({
			dataStore = PlayerDataStoreProxy.wrap(
				DataStoreService:GetDataStore(Constants.AdminData.TestProfileStoreName),
				"AdminTestProfiles"
			),
			check = PlayerDataSchema.check,
			default = PlayerDataSchema.createDefault(),
			migrations = {},
			lockSessions = true,
			bindToClose = false,
		})
	end
	return testDocuments
end

local function readRecord(userId: number): AdminOperationRules.TestRecord?
	local ok, value = pcall(function()
		return sessions():GetAsync(tostring(userId))
	end)
	if not ok or typeof(value) ~= "table" or value.Active ~= true then
		return nil
	end
	return {
		Active = true,
		SourceUserId = value.SourceUserId,
		AdminUserId = value.AdminUserId,
		CopiedAt = value.CopiedAt,
		ExpiresAt = value.ExpiresAt,
		PendingNonce = if typeof(value.PendingNonce) == "string" then value.PendingNonce else nil,
	}
end

local function writeRecord(userId: number, record: AdminOperationRules.TestRecord?): boolean
	local ok = pcall(function()
		sessions():SetAsync(tostring(userId), record)
	end)
	return ok
end

local function readSavedProfile(userId: number): (PlayerDataSchema.PlayerData?, string?, number?)
	local store = DataStoreService:GetDataStore(Constants.PlayerData.DataStoreName)
	local ok, value, info = pcall(function()
		return store:GetAsync(AdminOperationRules.realProfileKey(userId))
	end)
	if not ok then
		return nil, "LoadFailed", nil
	end
	if typeof(value) ~= "table" then
		return nil, "NotFound", nil
	end
	local payload = if typeof((value :: any).data) == "table" then (value :: any).data else value
	local decoded, decodeErr = PlayerDataStorageCodec.decode(payload)
	if decodeErr ~= nil then
		warn(`[AdminTestSession] UserId {userId} 저장 포맷을 읽지 못했습니다. 원본은 유지합니다. {decodeErr}`)
		return nil, "DecodeFailed", nil
	end
	if typeof(decoded) ~= "table" or typeof((decoded :: any).Items) ~= "table" then
		return nil, "NotFound", nil
	end
	payload = decoded
	local savedAt = nil
	if info ~= nil then
		pcall(function()
			local updated = (info :: any).UpdatedTime
			if typeof(updated) == "number" then
				savedAt = math.floor(updated / 1000)
			end
		end)
	end
	return PlayerDataSchema.reconcile(payload), nil, savedAt
end

function AdminTestSessionService.readSaved(userId: number)
	return readSavedProfile(userId)
end

local function openTestDocument(userId: number)
	local document = documents():GetDocument(AdminOperationRules.testProfileKey(userId))
	local result = document:OpenAndUpdate(PlayerDataSchema.reconcile)
	if not result.success and result.reason == "SessionLockedError" then
		document:Steal()
		result = document:OpenAndUpdate(PlayerDataSchema.reconcile)
	end
	if not result.success then
		return nil, result.reason
	end
	return document, nil
end

local function nonceFrom(player: Player): string?
	local joinData = player:GetJoinData()
	local teleportData = joinData.TeleportData
	if typeof(teleportData) ~= "table" then
		return nil
	end
	local nonce = (teleportData :: any).AdminTestNonce
	if typeof(nonce) ~= "string" or nonce == "" then
		return nil
	end
	return nonce
end

function AdminTestSessionService.bindOpener()
	PlayerDataService.setTestDocumentOpener(function(player)
		local record = readRecord(player.UserId)
		local mode, nextRecord = AdminOperationRules.freshJoinDecision(record, nonceFrom(player), os.time())
		if mode ~= "Test" or nextRecord == nil then
			if record ~= nil then
				writeRecord(player.UserId, nil)
			end
			return { Handled = false, TestProfile = false }
		end
		writeRecord(player.UserId, nextRecord)
		local document, reason = openTestDocument(player.UserId)
		if document == nil then
			writeRecord(player.UserId, nil)
			return { Handled = true, Document = nil, Reason = reason, TestProfile = true }
		end
		return { Handled = true, Document = document, TestProfile = true }
	end)
end

function AdminTestSessionService.start(player: Player, sourceUserId: number): { [string]: any }
	if sourceUserId == 0 then
		return AdminTestSessionService.stop(player)
	end
	if PlayerDataService.isTestProfile(player) then
		return { Ok = false, Code = "Already" }
	end
	if AdminOperationRules.parseUserId(sourceUserId) == nil then
		return { Ok = false, Code = "BadValue" }
	end
	local source, readCode, savedAt = readSavedProfile(sourceUserId)
	if source == nil then
		return { Ok = false, Code = readCode or "NotFound" }
	end
	PlayerDataService.setFrozen(player, true)
	if not PlayerDataService.saveNowAwait(player) then
		PlayerDataService.setFrozen(player, false)
		return { Ok = false, Code = "SaveFailed" }
	end
	local clone = PlayerDataSchema.reconcile(AdminOperationRules.copyGameplay(source :: any))
	local document, reason = openTestDocument(player.UserId)
	if document == nil then
		PlayerDataService.setFrozen(player, false)
		return { Ok = false, Code = reason or "OpenFailed" }
	end
	document:SetCache(clone)
	local saved = document:Save()
	if not saved.success then
		document:Close()
		PlayerDataService.setFrozen(player, false)
		return { Ok = false, Code = "SaveFailed" }
	end
	local real = PlayerDataService.currentDocument(player)
	if real ~= nil and real:IsOpen() and not real:IsClosing() then
		local closed = real:Close()
		if not closed.success then
			document:Close()
			PlayerDataService.setFrozen(player, false)
			return { Ok = false, Code = "SaveFailed" }
		end
	end
	local now = os.time()
	local record: AdminOperationRules.TestRecord = {
		Active = true,
		SourceUserId = sourceUserId,
		AdminUserId = player.UserId,
		CopiedAt = now,
		ExpiresAt = now + 2 * 60 * 60,
		PendingNonce = nil,
	}
	if not writeRecord(player.UserId, record) then
		PlayerDataService.reopenRealProfile(player)
		document:Close()
		return { Ok = false, Code = "Store" }
	end
	PlayerDataService.adoptDocument(player, document, true)
	return { Ok = true, Code = "Started", SourceUserId = sourceUserId, CopiedAt = now, SavedAt = savedAt }
end

function AdminTestSessionService.stop(player: Player): { [string]: any }
	writeRecord(player.UserId, nil)
	if not PlayerDataService.isTestProfile(player) then
		return { Ok = true, Code = "Stopped" }
	end
	local opened, reason = PlayerDataService.reopenRealProfile(player)
	if not opened then
		return { Ok = false, Code = reason }
	end
	local recorded, recordError = pcall(function()
		require(script.Parent:WaitForChild("AnalyticsEventService")).onLobbyReady(player)
	end)
	if not recorded then
		warn(`[Analytics] TotalData 기록을 건너뜁니다: {recordError}`)
	end
	return { Ok = true, Code = "Stopped" }
end

function AdminTestSessionService.prepareTeleport(player: Player): string?
	if not PlayerDataService.isTestProfile(player) then
		return nil
	end
	local record = readRecord(player.UserId)
	if record == nil then
		return nil
	end
	local nonce = HttpService:GenerateGUID(false)
	local nextRecord = AdminOperationRules.issueNonce(record, nonce, os.time())
	if nextRecord == nil or not writeRecord(player.UserId, nextRecord) then
		return nil
	end
	if not PlayerDataService.saveNowAwait(player) then
		return nil
	end
	local document = PlayerDataService.currentDocument(player)
	if document ~= nil and document:IsOpen() and not document:IsClosing() then
		local closed = document:Close()
		if not closed.success then
			return nil
		end
	end
	PlayerDataService.setFrozen(player, true)
	return nonce
end

function AdminTestSessionService.restoreTeleport(player: Player): boolean
	if not PlayerDataService.isTestProfile(player) then
		return false
	end
	local document = PlayerDataService.currentDocument(player)
	if document ~= nil and document:IsOpen() then
		PlayerDataService.setFrozen(player, false)
		return true
	end
	local reopened, reason = openTestDocument(player.UserId)
	if reopened == nil then
		warn(`[AdminTest] 테스트 프로필을 다시 열지 못했습니다: {reason}`)
		return false
	end
	return PlayerDataService.adoptDocument(player, reopened, true)
end

function AdminTestSessionService.current(player: Player): AdminOperationRules.TestRecord?
	if not PlayerDataService.isTestProfile(player) then
		return nil
	end
	return readRecord(player.UserId)
end

function AdminTestSessionService.ensureRemotes(): (RemoteFunction, RemoteEvent)
	local folder = ReplicatedStorage:FindFirstChild("AdminRemotes")
	if folder == nil or not folder:IsA("Folder") then
		folder = Instance.new("Folder")
		folder.Name = "AdminRemotes"
		folder.Parent = ReplicatedStorage
	end
	local command = folder:FindFirstChild("Command")
	if command == nil or not command:IsA("RemoteFunction") then
		command = Instance.new("RemoteFunction")
		command.Name = "Command"
		command.Parent = folder
	end
	local notice = folder:FindFirstChild("Notice")
	if notice == nil or not notice:IsA("RemoteEvent") then
		notice = Instance.new("RemoteEvent")
		notice.Name = "Notice"
		notice.Parent = folder
	end
	return command :: RemoteFunction, notice :: RemoteEvent
end

function AdminTestSessionService.init()
	if started then
		return
	end
	started = true
	AdminTestSessionService.bindOpener()
	local _, notice = AdminTestSessionService.ensureRemotes()
	PlayerDataService.onLoaded(function(player)
		local record = AdminTestSessionService.current(player)
		notice:FireClient(player, {
			Test = if record ~= nil then { Active = true, SourceUserId = record.SourceUserId, CopiedAt = record.CopiedAt } else nil,
		})
	end)
end

return AdminTestSessionService
