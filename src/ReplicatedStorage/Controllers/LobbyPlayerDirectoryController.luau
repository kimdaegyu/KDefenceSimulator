--!strict
--[[
	LobbyPlayerDirectoryController (Client, Lobby 전용)
	역할: 서버 공개 스냅샷과 현재 접속자(Players)를 합쳐 정렬된 유저리스트와 선택 상태를 관리합니다.
	      UI 생성·입력은 LobbyPlayerListUIController 가 맡습니다.

	- 스냅샷 이벤트를 먼저 연결한 뒤 초기 스냅샷을 요청합니다.
	  revision 이 현재보다 크지 않은 응답·이벤트는 버려 초기 fetch 가 최신 이벤트를 덮지 않습니다.
	- 초기 요청은 제한된 횟수만 재시도하고, 실패하면 Failed 상태로 두어 수동 retry() 를 기다립니다.
	- 목록·정렬·프로필 값은 모두 같은 revision 스냅샷에서 읽습니다.
	- 선택은 숫자 UserId 로 유지하고, 대상이 목록에서 사라지면 즉시 해제합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local LobbyPlayerDirectory = require(Shared:WaitForChild("LobbyPlayerDirectory"))

export type Entry = LobbyPlayerDirectory.Entry
export type Status = "Loading" | "Ready" | "Failed"

export type View = {
	-- 마지막으로 받아들인 서버 revision. 아직 없으면 0.
	Revision: number,
	Capacity: number,
	Status: Status,
	Entries: { Entry },
	ByUserId: { [number]: Entry },
	SelectedUserId: number?,
}

type Listener = (view: View) -> ()

local REMOTE_WAIT_SECONDS = 30
local FETCH_RETRY_DELAYS = { 1, 2, 4 }

local LobbyPlayerDirectoryController = {}

local isInitialized = false
local snapshotRevision: number? = nil
local snapshotEntries: { Entry } = {}
local capacity = LobbyPlayerDirectory.Capacity
local status: Status = "Loading"
local selectedUserId: number? = nil
local fetching = false
local fetchToken = 0
local listeners: { Listener } = {}
local connections: { RBXScriptConnection } = {}
local fetchRemote: RemoteFunction? = nil

local view: View = {
	Revision = 0,
	Capacity = capacity,
	Status = status,
	Entries = {},
	ByUserId = {},
	SelectedUserId = nil,
}

local function notify()
	for _, listener in table.clone(listeners) do
		task.spawn(listener, view)
	end
end

local function rebuild(leaving: Player?)
	local present: { LobbyPlayerDirectory.Present } = {}
	for _, player in Players:GetPlayers() do
		if player ~= leaving then
			table.insert(present, { UserId = player.UserId, Username = player.Name })
		end
	end

	local entries = LobbyPlayerDirectory.sorted(LobbyPlayerDirectory.reconcile(snapshotEntries, present))
	local byUserId: { [number]: Entry } = {}
	for _, entry in entries do
		byUserId[entry.UserId] = entry
	end
	if selectedUserId ~= nil and byUserId[selectedUserId] == nil then
		selectedUserId = nil
	end

	view = {
		Revision = snapshotRevision or 0,
		Capacity = capacity,
		Status = status,
		Entries = entries,
		ByUserId = byUserId,
		SelectedUserId = selectedUserId,
	}
	notify()
end

local function accept(raw: any): boolean
	local snapshot = LobbyPlayerDirectory.readSnapshot(raw, Constants.Deck.SlotCount)
	if snapshot == nil or not LobbyPlayerDirectory.shouldAccept(snapshotRevision, snapshot.Revision) then
		return false
	end

	snapshotRevision = snapshot.Revision
	snapshotEntries = snapshot.Players
	capacity = snapshot.Capacity
	status = "Ready"
	rebuild()
	return true
end

local function runFetch()
	if fetching then
		return
	end
	fetching = true
	fetchToken += 1
	local token = fetchToken

	task.spawn(function()
		for attempt = 1, #FETCH_RETRY_DELAYS + 1 do
			local remote = fetchRemote
			if remote == nil or token ~= fetchToken or not isInitialized then
				break
			end
			local ok, result = pcall(function()
				return remote:InvokeServer()
			end)
			if token ~= fetchToken or not isInitialized then
				break
			end
			if ok and result ~= nil then
				accept(result)
				break
			end
			if snapshotRevision ~= nil then
				break
			end
			local delay = FETCH_RETRY_DELAYS[attempt]
			if delay == nil then
				break
			end
			task.wait(delay)
		end

		if token == fetchToken then
			fetching = false
			if isInitialized and snapshotRevision == nil then
				status = "Failed"
				rebuild()
			end
		end
	end)
end

function LobbyPlayerDirectoryController.getView(): View
	return view
end

function LobbyPlayerDirectoryController.onChanged(listener: Listener): () -> ()
	table.insert(listeners, listener)
	return function()
		local index = table.find(listeners, listener)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

function LobbyPlayerDirectoryController.select(userId: number)
	if view.ByUserId[userId] == nil or selectedUserId == userId then
		return
	end
	selectedUserId = userId
	rebuild()
end

function LobbyPlayerDirectoryController.clearSelection()
	if selectedUserId == nil then
		return
	end
	selectedUserId = nil
	rebuild()
end

-- Failed 상태에서 사용자가 다시 요청할 때 씁니다. 진행 중인 요청이 있으면 무시합니다.
function LobbyPlayerDirectoryController.retry()
	if not isInitialized or fetching or status ~= "Failed" then
		return
	end
	status = "Loading"
	rebuild()
	runFetch()
end

function LobbyPlayerDirectoryController.destroy()
	if not isInitialized then
		return
	end
	isInitialized = false
	fetchToken += 1
	fetching = false
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
	table.clear(listeners)
	fetchRemote = nil
end

function LobbyPlayerDirectoryController.init()
	if isInitialized then
		return
	end
	isInitialized = true
	snapshotRevision = nil
	snapshotEntries = {}
	status = "Loading"
	selectedUserId = nil

	table.insert(
		connections,
		Players.PlayerAdded:Connect(function()
			rebuild()
		end)
	)
	table.insert(
		connections,
		Players.PlayerRemoving:Connect(function(player)
			rebuild(player)
		end)
	)
	rebuild()

	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild(LobbyPlayerDirectory.RemoteFolderName, REMOTE_WAIT_SECONDS)
		local event = if folder ~= nil then folder:WaitForChild(LobbyPlayerDirectory.SnapshotEventName, REMOTE_WAIT_SECONDS) else nil
		local fetch = if folder ~= nil then folder:WaitForChild(LobbyPlayerDirectory.FetchFunctionName, REMOTE_WAIT_SECONDS) else nil
		if not isInitialized then
			return
		end
		if event == nil or not event:IsA("RemoteEvent") or fetch == nil or not fetch:IsA("RemoteFunction") then
			warn("[LobbyPlayerDirectoryController] 공개 정보 Remote 를 찾지 못했습니다.")
			status = "Failed"
			rebuild()
			return
		end

		table.insert(connections, event.OnClientEvent:Connect(accept))
		fetchRemote = fetch
		runFetch()
	end)
end

return LobbyPlayerDirectoryController
