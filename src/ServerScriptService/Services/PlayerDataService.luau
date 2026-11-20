--!strict
--[[
	PlayerDataService (Server)
	역할: 유저 PlayerData 의 로드, 인메모리 갱신, DataStore 저장을 담당합니다.
	      DocumentService(ServerStorage.Packages) 의 세션 잠금 문서를 감쌉니다.

	저장 정책:
	  1. 인메모리 즉시 갱신 - update() 는 서버 메모리 캐시만 고치고 클라이언트에 동기화합니다.
	     DataStore 접근이 없으므로 보상 지급 같은 빈번한 갱신에 그대로 써도 됩니다.
	  2. 주기적 자동 저장 - DocumentService 가 열린 문서를 150초마다 백그라운드에서 씁니다.
	     문서를 열 때 자동으로 시작되므로 이 모듈에서 따로 주기를 돌리지 않습니다.
	     이 주기는 세션 잠금 갱신과 연결되어 있으므로 여기서 바꾸지 않습니다.
	  3. 확정 저장 - PlayerRemoving 과 BindToClose 에서 최종 데이터를 쓰고 세션 잠금을 풉니다.
	  4. 저장이 겹치면 진행 중 저장이 끝난 뒤 최신 캐시를 한 번 더 씁니다.
	     saveNow() 가 false 를 돌려주면 그 호출이 디스크 완료를 확인하지 못한 것입니다.

	주기를 기다릴 수 없는 갱신(예: Robux 결제 처리 직후)은 saveNowAwait() 로 완료를 기다리세요.
]]

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local EnvironmentConfig = require(Shared:WaitForChild("EnvironmentConfig"))
local DailyReward = require(Shared:WaitForChild("DailyReward"))
local ElementDungeonProgress = require(Shared:WaitForChild("ElementDungeonProgress"))
local Orb = require(Shared:WaitForChild("Orb"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PlayerDataStorageCodec = require(Shared:WaitForChild("PlayerDataStorageCodec"))
local ReceiptLedger = require(Shared:WaitForChild("ReceiptLedger"))
local TowerTierUtil = require(Shared:WaitForChild("Util"):WaitForChild("TowerTierUtil"))
local TimeUtil = require(Shared:WaitForChild("Util"):WaitForChild("TimeUtil"))

-- ServerStorage 내용은 서버가 뜨는 시점에 이미 존재합니다. 여기서 못 찾는다면 Rojo 가
-- ServerStorage.Packages 매핑을 아직 반영하지 않은 것이므로, 무한 대기로 서버를 멈춰
-- 세우는 대신 원인을 바로 알리고 중단합니다.
local Packages = ServerStorage:FindFirstChild("Packages")
assert(
	Packages,
	"[PlayerDataService] ServerStorage.Packages 를 찾을 수 없습니다. "
		.. "default.project.json 의 ServerStorage.Packages 매핑이 반영되도록 rojo serve 를 재시작한 뒤 Studio 플러그인을 다시 연결하세요."
)

local DocumentServiceModule = Packages:FindFirstChild("DocumentService")
assert(DocumentServiceModule, "[PlayerDataService] ServerStorage.Packages.DocumentService 를 찾을 수 없습니다.")

local DocumentService = require(DocumentServiceModule)
local OpenRecordTracker = require(script.Parent:WaitForChild("OpenRecordTracker"))
local PlayerDataStoreProxy = require(script.Parent:WaitForChild("PlayerDataStoreProxy"))
local PlayerDataSaveGate = require(script.Parent:WaitForChild("PlayerDataSaveGate"))
local ApiUsageMeter = require(script.Parent:WaitForChild("ApiUsageMeter"))

export type PlayerData = PlayerDataSchema.PlayerData

export type DataOpenStatus = "Opened" | "Failed" | "Timeout" | "Left"

export type DataOpenResult = {
	Status: DataOpenStatus,
	Data: PlayerData?,
	Reason: string,
	Elapsed: number,
}

export type OpenRecordStatus = OpenRecordTracker.Status

type Document = DocumentService.Document<PlayerData>

type Session = {
	Player: Player,
	Document: Document,
	Gate: PlayerDataSaveGate.Gate,
	-- 메모리 캐시 세대. 저장 형식에는 넣지 않습니다.
	Revision: number,
	-- 성공한 Save 가 포함했다고 확인한 마지막 세대. 콜백 실행만으로는 올리지 않습니다.
	CommittedRevision: number,
	-- 문서를 바꾸면 이전 저장 결과를 새 문서의 성공으로 세지 않습니다.
	DocumentGeneration: number,
	-- 퇴장 저장을 시작한 세션은 다시 닫지 않습니다.
	CloseStarted: boolean,
	-- 옵션 갱신마다 증가합니다. 골드 갱신만으로는 올리지 않습니다.
	SettingsRevision: number,
	-- 운영 테스트 프로필을 보고 있을 때만 true 입니다. 본계정 키와는 다른 문서입니다.
	TestProfile: boolean,
	-- 본계정과 테스트 문서를 바꾸는 동안 다른 갱신을 막습니다.
	Frozen: boolean,
}

export type TestOpenChoice = {
	Handled: boolean,
	Document: Document?,
	Reason: string?,
	TestProfile: boolean,
}

local loadedCallbacks: { (Player) -> () } = {}
local updatedCallbacks: { (Player) -> () } = {}

local REMOTE_FOLDER_NAME = "PlayerDataRemotes"
local SYNC_REMOTE_NAME = "PlayerDataSync"
local FETCH_REMOTE_NAME = "FetchPlayerData"
local ACK_KEYBOARD_GUIDE_REMOTE_NAME = "AckKeyboardGuide"

local PlayerDataService = {}

local documentStore: DocumentService.DocumentStore<PlayerData>? = nil
local sessions: { [Player]: Session } = {}
-- 접속 중인 유저의 문서 열기 결과만 보관합니다. 퇴장하면 바로 지우고, 늦게 끝난 열기는 세대 토큰으로 무시합니다.
local openRecords: OpenRecordTracker.OpenRecordTracker<Player> = OpenRecordTracker.new(os.clock)
-- 문서를 여는 동안에는 sessions 에 아직 들어가지 않으므로, 같은 유저를 두 번 여는 것을
-- 막기 위해 별도로 표시해 둡니다. Document:Open 은 이미 열린 문서에 대해 에러를 냅니다.
local openingPlayers: { [Player]: boolean } = {}
local syncRemote: RemoteEvent? = nil
local isRunning = false
local applyDefaultAuraOnLoad = false
local testOpener: ((Player) -> TestOpenChoice)? = nil

local function getDocumentStore(): DocumentService.DocumentStore<PlayerData>
	local existing = documentStore
	if existing ~= nil then
		return existing
	end

	PlayerDataStorageCodec.setWriteCompressed(Constants.PlayerData.WriteCompressed)
	local created = DocumentService.DocumentStore.new({
		dataStore = PlayerDataStoreProxy.wrap(DataStoreService:GetDataStore(Constants.PlayerData.DataStoreName), "PlayerData") :: any,
		check = PlayerDataSchema.check,
		default = PlayerDataSchema.createDefault(),
		-- 필드 추가는 PlayerDataSchema.reconcile 이 흡수합니다. 기존 필드의 의미를
		-- 바꾸는 변경이 생기면 여기에 변환 함수를 추가하세요.
		migrations = {},
		lockSessions = true,
		-- 서버 종료 저장은 이 모듈의 BindToClose 에서 직접 처리합니다.
		bindToClose = false,
	})

	documentStore = created
	print(
		`[PlayerDataStorage] PlayerData 저장 포맷 {PlayerDataStorageCodec.getStorageFormatVersion()} writeCompressed={tostring(PlayerDataStorageCodec.isWriteCompressed())}`
	)

	return created
end

local function ensureRemoteFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end

	local folder = Instance.new("Folder")
	folder.Name = REMOTE_FOLDER_NAME
	folder.Parent = ReplicatedStorage

	return folder
end

local function ensureSyncRemote(): RemoteEvent
	local cached = syncRemote
	if cached ~= nil then
		return cached
	end

	local folder = ensureRemoteFolder()

	local existing = folder:FindFirstChild(SYNC_REMOTE_NAME)
	local remote: RemoteEvent
	if existing ~= nil and existing:IsA("RemoteEvent") then
		remote = existing
	else
		remote = Instance.new("RemoteEvent")
		remote.Name = SYNC_REMOTE_NAME
		remote.Parent = folder
	end

	syncRemote = remote

	return remote
end

local function ensureFetchRemote(): RemoteFunction
	local folder = ensureRemoteFolder()

	local existing = folder:FindFirstChild(FETCH_REMOTE_NAME)
	if existing ~= nil and existing:IsA("RemoteFunction") then
		return existing
	end

	local remote = Instance.new("RemoteFunction")
	remote.Name = FETCH_REMOTE_NAME
	remote.Parent = folder

	return remote
end

local function pushToClient(player: Player, data: PlayerData)
	if player.Parent == nil then
		return
	end

	local revision = 0
	local session = sessions[player]
	if session ~= nil then
		revision = session.SettingsRevision
	end
	ensureSyncRemote():FireClient(player, data, revision)
end

--[[
	로드가 끝난 유저의 현재 데이터를 돌려줍니다.

	반환되는 테이블은 깊게 얼려져 있어 직접 수정할 수 없습니다.
	값을 바꾸려면 update() 를 사용하세요.
]]
function PlayerDataService.get(player: Player): PlayerData?
	local session = sessions[player]
	if session == nil then
		return nil
	end

	return session.Document:GetCache()
end

function PlayerDataService.isLoaded(player: Player): boolean
	return sessions[player] ~= nil
end

function PlayerDataService.isTestProfile(player: Player): boolean
	local session = sessions[player]
	return session ~= nil and session.TestProfile == true
end

function PlayerDataService.setTestDocumentOpener(opener: (Player) -> TestOpenChoice)
	testOpener = opener
end

function PlayerDataService.setFrozen(player: Player, frozen: boolean)
	local session = sessions[player]
	if session ~= nil then
		session.Frozen = frozen
	end
end

function PlayerDataService.adoptDocument(player: Player, document: Document, isTest: boolean): boolean
	local session = sessions[player]
	if session == nil then
		return false
	end
	session.Document = document
	session.TestProfile = isTest
	session.Frozen = false
	local cache = document:GetCache()
	if cache ~= nil then
		pushToClient(player, cache)
	end
	return true
end

function PlayerDataService.currentDocument(player: Player): Document?
	local session = sessions[player]
	if session == nil then
		return nil
	end
	return session.Document
end

-- 문서 열기 결과만 조회합니다. 아직 열기를 시작하지 않았으면 nil 입니다.
function PlayerDataService.getOpenStatus(player: Player): OpenRecordStatus?
	local record = openRecords:get(player)
	return if record ~= nil then record.Status else nil
end

-- 명시적 진단 호출용입니다. 주기적으로 기록하지 않습니다.
function PlayerDataService.getDiagnostics(): { [string]: number }
	local sessionCount = 0
	for _ in sessions do
		sessionCount += 1
	end
	return {
		OpenRecords = openRecords:count(),
		LateOpenResultsIgnored = openRecords:ignored(),
		Sessions = sessionCount,
	}
end

-- 한 유저의 영수증 장부 항목 수와 프로필 직렬화 크기(바이트)입니다. 명시적으로 부를 때만 계산하며
-- PurchaseId 는 기록하지 않습니다. 장기 보관 방식은 docs/GhostRush-ReceiptLedger-Retention-Proposal.ko.md 참고.
function PlayerDataService.getProfileDiagnostics(player: Player): { ProcessedReceipts: number, ProfileBytes: number }?
	local data = PlayerDataService.get(player)
	if data == nil then
		return nil
	end
	local ok, encoded = pcall(function()
		return HttpService:JSONEncode(data)
	end)
	return {
		ProcessedReceipts = ReceiptLedger.count(data),
		ProfileBytes = if ok and typeof(encoded) == "string" then #encoded else -1,
	}
end

--[[
	Lobby·Game Place 에서 PlayerDataService.init() 호출 전에 true 로 설정합니다.
	Studio 미발행 Place 는 game.PlaceId 가 Constants.PlaceId.Lobby 와 달라질 수 있어
	PlaceId 대신 각 Place Init/GameManager 에서 명시적으로 켭니다.
]]
function PlayerDataService.setApplyDefaultAuraOnLoad(enabled: boolean)
	applyDefaultAuraOnLoad = enabled
end

--[[
	데이터 로드가 끝날 때까지 기다립니다. 시간 안에 로드되지 않으면 nil 을 돌려줍니다.
]]
function PlayerDataService.waitFor(player: Player, timeoutSeconds: number?): PlayerData?
	local timeout = timeoutSeconds or Constants.PlayerData.LoadTimeoutSeconds
	local deadline = os.clock() + timeout

	while sessions[player] == nil do
		if player.Parent == nil or os.clock() >= deadline then
			return nil
		end

		task.wait()
	end

	return PlayerDataService.get(player)
end

local function openResult(
	status: DataOpenStatus,
	data: PlayerData?,
	reason: string,
	startedAt: number
): DataOpenResult
	return {
		Status = status,
		Data = data,
		Reason = reason,
		Elapsed = math.max(0, os.clock() - startedAt),
	}
end

--[[
	문서 열기가 끝나거나 제한 시간에 닿을 때까지 기다립니다.
	Opened 는 세션에 올라간 데이터입니다. 기본 데이터 테이블도 Opened 입니다.
	Failed, Timeout, Left 는 데이터가 없는 상태이며 신규 계정이 아닙니다.
	이 함수는 문서를 열거나 세션 잠금을 회수하지 않습니다.
]]
function PlayerDataService.waitForOpen(player: Player, timeoutSeconds: number): DataOpenResult
	local startedAt = os.clock()
	local deadline = startedAt + timeoutSeconds

	while true do
		local record = openRecords:get(player)
		if record ~= nil and record.Status == "Failed" then
			return openResult("Failed", nil, record.Reason, startedAt)
		end
		if record ~= nil and record.Status == "Left" then
			return openResult("Left", nil, "Left", startedAt)
		end
		if record ~= nil and record.Status == "Opened" and record.FinishedAt ~= nil and record.FinishedAt <= deadline then
			local data = PlayerDataService.get(player)
			if data ~= nil then
				return openResult("Opened", data, "", startedAt)
			end
		end
		if player.Parent == nil then
			return openResult("Left", nil, "Left", startedAt)
		end
		if os.clock() >= deadline then
			return openResult("Timeout", nil, "Timeout", startedAt)
		end
		task.wait()
	end
end

--[[
	인메모리 데이터를 즉시 갱신하고 클라이언트에 동기화합니다. DataStore 쓰기는
	일어나지 않고, 다음 자동 저장이나 퇴장 시 저장에 함께 반영됩니다.

	mutate 는 수정 가능한 사본을 받아 그 자리에서 고치면 됩니다.
	DocumentService 캐시는 얼려져 있어 사본 없이는 고칠 수 없기 때문입니다.

		PlayerDataService.update(player, function(data)
			data.Items.Gold += 100
		end)

	mutate 안에서는 절대 yield 하지 마세요. 중간에 다른 갱신이 끼어들면
	그 갱신이 덮어써져 사라집니다.
]]
function PlayerDataService.update(player: Player, mutate: (PlayerData) -> ()): PlayerData?
	local session = sessions[player]
	if session == nil or session.Frozen then
		warn(`[PlayerDataService] {player.Name} 의 데이터가 로드되지 않아 갱신을 건너뜁니다.`)
		return nil
	end

	-- reconcile 은 깊은 사본을 새로 만들어 돌려주므로 얼려진 캐시를 푸는 역할도 겸합니다.
	local draft = PlayerDataSchema.reconcile(session.Document:GetCache())
	mutate(draft)

	-- 캐시는 항상 check 를 통과하고 DataStore 에 저장 가능한 형태여야 합니다.
	-- 그렇지 않으면 자동 저장이 조용히 실패합니다.
	local updated = PlayerDataSchema.reconcile(draft)

	session.Document:SetCache(updated)
	session.Revision += 1
	PlayerDataSaveGate.note(session.Gate)

	pushToClient(player, updated)

	for _, callback in updatedCallbacks do
		task.spawn(callback, player)
	end

	return session.Document:GetCache()
end

function PlayerDataService.findPlayerByUserId(userId: string): Player?
	for _, player in Players:GetPlayers() do
		if tostring(player.UserId) == userId then
			return player
		end
	end

	return nil
end

-- Studio 치트에서 지정한 UserId 의 저장 데이터를 고칩니다.
-- UserId 는 21억을 넘을 수 있어 숫자로 바꾸지 않고 문자열 키로 다룹니다.
-- 이 서버의 실제 세션이면 메모리와 클라이언트를 바로 갱신하고,
-- 아니면 문서를 열어 저장한 뒤 잠금을 풉니다.
function PlayerDataService.updateByUserId(userId: string, mutate: (PlayerData) -> ()): (PlayerData?, string)
	local player = PlayerDataService.findPlayerByUserId(userId)
	if player ~= nil then
		if openingPlayers[player] then
			return nil, "Opening"
		end
		local session = sessions[player]
		if session ~= nil and session.TestProfile ~= true and not session.Frozen then
			local updated = PlayerDataService.update(player, mutate)
			if updated == nil then
				return nil, "UpdateFailed"
			end
			return updated, "Session"
		end
	end

	local document = getDocumentStore():GetDocument(userId)
	if document:IsOpen() then
		return nil, "AlreadyOpen"
	end

	local opened = document:OpenAndUpdate(PlayerDataSchema.reconcile)
	if not opened.success and opened.reason == "SessionLockedError" then
		document:Steal()
		opened = document:OpenAndUpdate(PlayerDataSchema.reconcile)
	end
	if not opened.success then
		return nil, opened.reason
	end

	local draft = PlayerDataSchema.reconcile(document:GetCache())
	mutate(draft)
	local updated = PlayerDataSchema.reconcile(draft)
	document:SetCache(updated)

	local closed = document:Close()
	if not closed.success then
		return nil, closed.reason
	end

	return updated, "Stored"
end

-- 인메모리 갱신과 클라이언트 동기화 직후에 호출됩니다. 콜백 안에서 yield 해도 update 는 기다리지 않습니다.
function PlayerDataService.onUpdated(callback: (Player) -> ())
	table.insert(updatedCallbacks, callback)
end

local function saveSession(session: Session): boolean
	local document = session.Document
	local gate = session.Gate
	local decision = PlayerDataSaveGate.begin(gate)
	if decision == "merge" then
		ApiUsageMeter.add("SaveCoalesced")
		return false
	end
	if decision == "closed" then
		return false
	end
	if not document:IsOpen() or document:IsClosing() then
		gate.Saving = false
		return false
	end

	local success = false
	local generation = session.DocumentGeneration
	while true do
		local revisionAtStart = session.Revision
		local result = document:Save()
		if session.DocumentGeneration == generation then
			session.CommittedRevision = PlayerDataSaveGate.committedFloor(
				session.CommittedRevision,
				revisionAtStart,
				result.success
			)
		end
		local step = PlayerDataSaveGate.afterWrite(gate, result.success)
		if step == "fail" then
			warn(`[PlayerDataService] {session.Player.Name} 저장 실패: {result.reason}`)
			break
		end
		if step == "again" then
			ApiUsageMeter.add("SaveFollowUp")
			if not document:IsOpen() or document:IsClosing() then
				gate.Saving = false
				break
			end
			continue
		end
		if step == "defer" then
			-- 지금까지의 쓰기는 성공했지만 최신 변경은 아직 디스크에 없습니다.
			ApiUsageMeter.add("SaveFollowUp")
			break
		end
		success = true
		break
	end

	if PlayerDataSaveGate.armDeferred(gate) then
		task.defer(function()
			PlayerDataSaveGate.clearDeferred(gate)
			if gate.Blocked or not document:IsOpen() or document:IsClosing() then
				return
			end
			saveSession(session)
		end)
	end

	return success
end

--[[
	DocumentService 의 자동 저장 주기(150초)를 기다리지 않고 지금 바로 DataStore 에 씁니다.
	true 는 이 호출이 디스크 쓰기를 마쳤다는 뜻입니다.
	이미 저장 중이면 false 를 돌려주고, 그 저장이 끝난 뒤 최신 캐시를 한 번 더 씁니다.
	false 를 저장 완료로 처리하지 마세요. 완료가 필요하면 saveNowAwait 를 쓰세요.
]]
function PlayerDataService.saveNow(player: Player): boolean
	local session = sessions[player]
	if session == nil then
		return false
	end

	return saveSession(session)
end

--[[
	저장이 이미 진행 중이면 그 저장과 후속 저장이 끝날 때까지 기다린 뒤,
	아직 디스크에 반영되지 않은 변경이 있으면 한 번 더 씁니다.
	false 는 성공이 아닙니다. 시간 초과로 아직 저장 중인 상태와 실제 쓰기 실패가
	모두 false 이며, 이동 코드는 이 값을 무시하고 진행하면 안 됩니다.
]]
export type SaveAwaitStatus = "Saved" | "Failed" | "Pending"

-- Saved 만 요청 시점의 캐시가 디스크에 반영된 상태입니다.
-- Failed 는 저장이 끝났고 그 개정은 커밋되지 않은 상태입니다.
-- Pending 은 제한 시간 안이나 퇴장 중에 결과를 확정하지 못한 상태이며, 저장이 계속될 수 있습니다.
function PlayerDataService.saveNowAwaitStatus(player: Player, timeoutSeconds: number?): SaveAwaitStatus
	local session = sessions[player]
	if session == nil then
		return "Failed"
	end

	local timeout = if timeoutSeconds ~= nil then timeoutSeconds else 8
	local deadline = os.clock() + timeout
	local target = session.Revision
	while true do
		local gate = session.Gate
		local timedOut = os.clock() >= deadline
		local left = player.Parent == nil or sessions[player] ~= session
		local status = PlayerDataSaveGate.waitStatus(
			session.CommittedRevision,
			target,
			session.Revision,
			gate.Saving,
			gate.Deferred,
			gate.Pending,
			timedOut,
			left
		)
		if status == "Saved" then
			return "Saved"
		end
		if left then
			return "Pending"
		end
		if timedOut then
			return status
		end
		if status == "Failed" then
			local saved = saveSession(session)
			local after = PlayerDataSaveGate.waitStatus(
				session.CommittedRevision,
				target,
				session.Revision,
				gate.Saving,
				gate.Deferred,
				gate.Pending,
				false,
				player.Parent == nil or sessions[player] ~= session
			)
			if after == "Saved" then
				return "Saved"
			end
			if player.Parent == nil or sessions[player] ~= session then
				return "Pending"
			end
			if not gate.Saving and not gate.Deferred and session.CommittedRevision < target then
				return "Failed"
			end
		end
		task.wait()
	end
end

-- true 는 Saved 뿐입니다. 실패와 미확정은 모두 false 이며, if saved then 이 미확정을 성공으로 보지 않습니다.
function PlayerDataService.saveNowAwait(player: Player, timeoutSeconds: number?): boolean
	return PlayerDataService.saveNowAwaitStatus(player, timeoutSeconds) == "Saved"
end

function PlayerDataService.getSettingsRevision(player: Player): number
	local session = sessions[player]
	return if session ~= nil then session.SettingsRevision else 0
end

function PlayerDataService.bumpSettingsRevision(player: Player): number?
	local session = sessions[player]
	if session == nil then
		return nil
	end

	session.SettingsRevision += 1
	return session.SettingsRevision
end

local function closeSession(session: Session)
	if session.CloseStarted then
		return
	end
	session.CloseStarted = true
	PlayerDataSaveGate.block(session.Gate)

	local deadline = os.clock() + 20
	while (session.Gate.Saving or session.Gate.Deferred) and os.clock() < deadline do
		task.wait()
	end

	local document = session.Document
	if not document:IsOpen() or document:IsClosing() then
		return
	end

	local result = document:Close()

	if not result.success then
		-- Close 가 실패하면 문서는 열린 채로 남습니다. 서버 종료 시
		-- CloseAllDocuments 가 다시 저장을 시도합니다.
		warn(`[PlayerDataService] {session.Player.Name} 퇴장 저장 실패: {result.reason}`)
	end
end

--[[
	접속 시각을 기록하고, 날짜가 바뀌었으면 일일 수령 기록을 초기화합니다.
]]
local function applyStarterContent(player: Player)
	local data = PlayerDataService.get(player)
	if data == nil or PlayerDataSchema.hasAnyUnits(data) then
		return
	end

	PlayerDataService.update(player, function(draft)
		PlayerDataSchema.grantStarterContent(draft)
		Orb.grantDefaultFreeOrb(draft)
	end)
end

local function applyLoginStamp(player: Player)
	local now = math.floor(TimeUtil.getCurrentUnixTime())

	PlayerDataService.update(player, function(data)
		if data.Account.FirstJoinDate == 0 then
			data.Account.FirstJoinDate = now
		end

		data.Account.LastLoginDate = now

		DailyReward.resetIfNeeded(data)
		ElementDungeonProgress.roll(data, now)
		Orb.reconcileChargeOnLoad(data, now)
	end)
end

local function shouldApplyDefaultAura(): boolean
	return applyDefaultAuraOnLoad
end

--[[
	알림 기록이 없는 저장은 지금 티어를 기준으로 잡습니다.
	스타터 유닛을 넣은 뒤에 잡아서, 첫 지급을 상승으로 알리지 않습니다.
	세션을 열기 전에 반영하므로 Game 의 경기 보상보다 먼저입니다.
]]
local function applyTowerTierNoticeBaseline(document: Document)
	local draft = PlayerDataSchema.reconcile(document:GetCache())
	local changed = false
	if not PlayerDataSchema.hasAnyUnits(draft) then
		PlayerDataSchema.grantStarterContent(draft)
		Orb.grantDefaultFreeOrb(draft)
		changed = true
	end
	if draft.Account.AcknowledgedTowerTier <= 0 then
		draft.Account.AcknowledgedTowerTier = math.max(TowerTierUtil.getTowerTier(draft), 1)
		changed = true
	end
	if changed then
		document:SetCache(PlayerDataSchema.reconcile(draft))
	end
end

--[[
	Lobby 진입 후 데이터 로드가 끝났을 때, 오오라가 한 번도 설정되지 않은 유저에게
	기본 Power / Type 을 문서 캐시에 반영합니다. 세션 등록 전에 호출해
	FetchPlayerData 가 보정 전 값을 돌려주지 않도록 합니다.
]]
local function applyDefaultAuraToDocument(document: Document)
	if not shouldApplyDefaultAura() then
		return
	end

	local draft = PlayerDataSchema.reconcile(document:GetCache())
	if not PlayerDataSchema.applyDefaultAuraIfUnset(draft) then
		return
	end

	document:SetCache(PlayerDataSchema.reconcile(draft))
end

local function applyDefaultAura(player: Player)
	if not shouldApplyDefaultAura() then
		return
	end

	PlayerDataService.update(player, function(draft)
		PlayerDataSchema.applyDefaultAuraIfUnset(draft)
	end)
end

local function openDocument(player: Player): (Document?, string?, boolean)
	if testOpener ~= nil then
		local choice = testOpener(player)
		if choice.Handled then
			return choice.Document, choice.Reason, choice.TestProfile == true
		end
	end

	local document = getDocumentStore():GetDocument(tostring(player.UserId))

	-- OpenAndUpdate 로 여는 이유는 저장된 데이터를 현재 스키마에 맞춰 보정하기 위해서입니다.
	-- 새로 추가한 필드가 기본값으로 채워진 뒤 첫 저장에 함께 기록됩니다.
	local result = document:OpenAndUpdate(PlayerDataSchema.reconcile)

	-- 세션 잠금은 10분이면 만료됩니다. OpenAndUpdate 의 재시도(약 15초 + 요청 시간)까지
	-- 실패하면 Steal 후 한 번만 다시 엽니다. 입장 준비는 이 결과를 기다릴 뿐, Steal 을
	-- 더 일찍 또는 더 여러 번 호출하지 않습니다.
	-- 이 재시도가 끝난 SessionLockedError 는 이전 서버가 아직 저장 중인지, 비정상 종료됐는지
	-- 구분하지 못합니다. 그 구분은 데이터 미준비 판정과 별개로 둡니다.
	if not result.success and result.reason == "SessionLockedError" then
		document:Steal()
		result = document:OpenAndUpdate(PlayerDataSchema.reconcile)
	end

	if not result.success then
		return nil, result.reason, false
	end

	return document, nil, false
end

function PlayerDataService.reopenRealProfile(player: Player): (boolean, string)
	local session = sessions[player]
	if session == nil then
		return false, "NoSession"
	end
	local previous = session.Document
	session.Frozen = true
	local real = getDocumentStore():GetDocument(tostring(player.UserId))
	if not real:IsOpen() then
		local result = real:OpenAndUpdate(PlayerDataSchema.reconcile)
		if not result.success and result.reason == "SessionLockedError" then
			real:Steal()
			result = real:OpenAndUpdate(PlayerDataSchema.reconcile)
		end
		if not result.success then
			session.Frozen = false
			return false, result.reason
		end
	end
	if previous ~= real and previous:IsOpen() and not previous:IsClosing() then
		local closed = previous:Close()
		if not closed.success then
			if real:IsOpen() and not real:IsClosing() then
				real:Close()
			end
			session.Frozen = false
			return false, closed.reason
		end
	end
	session.Document = real
	session.DocumentGeneration += 1
	session.CommittedRevision = -1
	session.Revision += 1
	session.TestProfile = false
	session.Frozen = false
	local cache = real:GetCache()
	if cache ~= nil then
		pushToClient(player, cache)
	end
	return true, "Ok"
end

local function onPlayerAdded(player: Player)
	if sessions[player] ~= nil or openingPlayers[player] or player.Parent == nil then
		return
	end

	openingPlayers[player] = true
	local token = openRecords:begin(player)
	local document, reason, isTest = openDocument(player)
	openingPlayers[player] = nil

	if document == nil then
		openRecords:finish(player, token, "Failed", reason or "")
		warn(`[PlayerDataService] {player.Name} 데이터 로드 실패: {reason}`)
		player:Kick("데이터를 불러오지 못했습니다. 잠시 후 다시 접속해 주세요.")
		return
	end

	if player.Parent == nil then
		-- 로드 도중 나간 경우입니다. 잠금을 그대로 두면 다음 접속이 막히므로 바로 닫습니다.
		-- 퇴장 처리에서 기록을 이미 지웠으므로 여기서는 다시 만들지 않습니다.
		openRecords:finish(player, token, "Left", "Left")
		document:Close()
		return
	end

	applyDefaultAuraToDocument(document)
	applyTowerTierNoticeBaseline(document)

	sessions[player] = {
		Player = player,
		Document = document,
		Gate = PlayerDataSaveGate.new(),
		Revision = 0,
		CommittedRevision = -1,
		DocumentGeneration = 1,
		CloseStarted = false,
		SettingsRevision = 0,
		TestProfile = isTest == true,
		Frozen = false,
	}
	openRecords:finish(player, token, "Opened", "")

	applyDefaultAura(player)

	-- update() 가 클라이언트 동기화까지 처리하므로 별도 초기 전송은 필요 없습니다.
	applyStarterContent(player)
	applyLoginStamp(player)

	for _, callback in loadedCallbacks do
		task.spawn(callback, player)
	end
end

-- 데이터 로드와 접속 기본 처리가 끝난 직후 호출됩니다. 이미 로드된 유저에게는 호출되지 않습니다.
function PlayerDataService.onLoaded(callback: (Player) -> ())
	table.insert(loadedCallbacks, callback)
end

local function onPlayerRemoving(player: Player)
	-- 기다리던 waitForOpen 은 기록이 없고 유저가 나간 것을 보고 Left 로 끝납니다.
	openRecords:leave(player)

	local session = sessions[player]
	if session == nil then
		return
	end

	sessions[player] = nil

	closeSession(session)
end

local function onGameClose()
	isRunning = false

	local pending: { Session } = {}
	for _, session in sessions do
		table.insert(pending, session)
	end
	table.clear(sessions)

	-- 진행 중 저장이 끝나면 세션마다 한 번만 닫습니다. Close 가 최신 캐시를 쓰고 잠금을 풉니다.
	for _, session in pending do
		closeSession(session)
	end
	-- 열리다 만 문서처럼 세션에 없던 것도 잠금을 풉니다. 이미 닫힌 문서는 다시 쓰지 않습니다.
	getDocumentStore():CloseAllDocuments()
end

function PlayerDataService.init()
	if isRunning then
		return
	end

	isRunning = true
	if not EnvironmentConfig.AllowsPersistentWrites() then
		warn(string.format(
			"[PlayerData] environment=%s universe=%s store=%s. This is not LIVE or DEV. Saves stay in this universe and are not copied elsewhere.",
			EnvironmentConfig.GetEnvironment(),
			tostring(EnvironmentConfig.GetUniverseId()),
			Constants.PlayerData.DataStoreName
		))
	end

	ensureSyncRemote()

	local ackFolder = ensureRemoteFolder()
	local ackExisting = ackFolder:FindFirstChild(ACK_KEYBOARD_GUIDE_REMOTE_NAME)
	local ackRemote: RemoteEvent
	if ackExisting ~= nil and ackExisting:IsA("RemoteEvent") then
		ackRemote = ackExisting
	else
		ackRemote = Instance.new("RemoteEvent")
		ackRemote.Name = ACK_KEYBOARD_GUIDE_REMOTE_NAME
		ackRemote.Parent = ackFolder
	end
	ackRemote.OnServerEvent:Connect(function(player: Player)
		PlayerDataService.update(player, function(draft)
			if draft.Account.SeenKeyboardGuide == true then
				return
			end
			draft.Account.SeenKeyboardGuide = true
		end)
	end)

	ensureFetchRemote().OnServerInvoke = function(player: Player): PlayerData?
		return PlayerDataService.get(player)
	end

	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)

	-- init 이 PlayerAdded 보다 늦게 실행됐을 수 있으므로 이미 들어온 유저를 처리합니다.
	for _, player in Players:GetPlayers() do
		task.spawn(onPlayerAdded, player)
	end

	game:BindToClose(onGameClose)
end

return PlayerDataService
