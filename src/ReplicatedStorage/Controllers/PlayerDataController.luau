--!strict
--[[
	PlayerDataController (Client)
	역할: 서버가 밀어주는 PlayerData 사본을 들고 있다가 UI 에 전달합니다.

	여기 담긴 값은 화면 표시용 사본일 뿐입니다. 실제 데이터는 서버에만 있으므로
	클라이언트에서 고쳐도 서버에는 반영되지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

export type PlayerData = PlayerDataSchema.PlayerData

type Listener = (PlayerData) -> ()

local REMOTE_FOLDER_NAME = "PlayerDataRemotes"
local SYNC_REMOTE_NAME = "PlayerDataSync"
local FETCH_REMOTE_NAME = "FetchPlayerData"

local PlayerDataController = {}

local currentData: PlayerData? = nil
local listeners: { Listener } = {}
local isInitialized = false
local syncRevision = 0
local fetchRemote: RemoteFunction? = nil

local function notifyListeners(data: PlayerData)
	for _, listener in table.clone(listeners) do
		task.spawn(listener, data)
	end
end

local function applyData(data: PlayerData)
	currentData = data
	notifyListeners(data)
end

function PlayerDataController.get(): PlayerData?
	return currentData
end

function PlayerDataController.getSyncRevision(): number
	return syncRevision
end

--[[
	데이터가 도착할 때까지 기다립니다. 시간 안에 오지 않으면 nil 을 돌려줍니다.
]]
function PlayerDataController.waitFor(timeoutSeconds: number?): PlayerData?
	local timeout = timeoutSeconds or Constants.PlayerData.LoadTimeoutSeconds
	local deadline = os.clock() + timeout

	while currentData == nil do
		if os.clock() >= deadline then
			return nil
		end

		task.wait()
	end

	return currentData
end

function PlayerDataController.refetch(): PlayerData?
	local remote = fetchRemote
	if remote == nil then
		return currentData
	end
	local ok, fetched = pcall(function()
		return remote:InvokeServer()
	end)
	if ok and currentData == nil and typeof(fetched) == "table" then
		applyData(fetched)
	end
	return currentData
end

--[[
	데이터가 갱신될 때마다 호출될 콜백을 등록하고, 해제 함수를 돌려줍니다.
	등록 시점에 이미 데이터가 있으면 콜백을 즉시 한 번 호출합니다.
]]
function PlayerDataController.onChanged(listener: Listener): () -> ()
	table.insert(listeners, listener)

	local data = currentData
	if data ~= nil then
		task.spawn(listener, data)
	end

	return function()
		local index = table.find(listeners, listener)
		if index ~= nil then
			table.remove(listeners, index)
		end
	end
end

function PlayerDataController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	local remotesFolder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 30)
	if remotesFolder == nil then
		warn(`[PlayerDataController] {REMOTE_FOLDER_NAME} 을 찾지 못했습니다.`)
		return
	end

	local syncRemote = remotesFolder:WaitForChild(SYNC_REMOTE_NAME, 30)
	if syncRemote == nil or not syncRemote:IsA("RemoteEvent") then
		warn(`[PlayerDataController] {SYNC_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
		return
	end

	syncRemote.OnClientEvent:Connect(function(data: PlayerData, revision: any)
		if typeof(revision) == "number" and revision == revision and revision < syncRevision then
			return
		end
		if typeof(revision) == "number" and revision == revision then
			syncRevision = revision
		end
		applyData(data)
	end)

	-- 서버가 첫 동기화를 보낸 뒤에 이 컨트롤러가 붙었을 수 있으므로 한 번 당겨옵니다.
	task.spawn(function()
		local remote = remotesFolder:WaitForChild(FETCH_REMOTE_NAME, 30)
		if remote == nil or not remote:IsA("RemoteFunction") then
			return
		end
		fetchRemote = remote

		local fetched = fetchRemote:InvokeServer()
		if currentData == nil and typeof(fetched) == "table" then
			applyData(fetched)
		end
	end)
end

return PlayerDataController
