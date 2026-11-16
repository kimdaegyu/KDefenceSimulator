--!strict
--[[
	LobbyPlayerDirectoryService (Server, Lobby 전용)
	역할: 같은 Lobby 서버 접속자의 공개 정보(사용자명·TowerTier·AuraPower·레이드 덱 8슬롯)를
	      PlayerDataService 세션 캐시에서 만들어 revision 스냅샷으로 모든 클라이언트에 보냅니다.

	- 별도 DataStore·저장 스키마를 쓰지 않습니다. 세션 캐시만 읽고 쓰지 않습니다.
	- 본인 전용 PlayerData 동기화는 그대로 두고, 공개 DTO 만 방송합니다.
	- 1초마다 캐시를 읽어 이전 스냅샷과 다를 때만 revision 을 올려 보냅니다.
	  입장·퇴장·데이터 로드 완료는 즉시 반영합니다. 스냅샷 구성 중에는 yield 하지 않습니다.
	- 초기 조회(FetchSnapshot)는 호출자별 FetchCooldownSeconds 간격으로 제한합니다.
	  클라이언트 인자는 받지 않으며 다른 서버·오프라인 UserId 조회 경로가 없습니다.
]]

local Workspace = game:GetService("Workspace")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared:WaitForChild("Constants"))
local LobbyPlayerDirectory = require(Shared:WaitForChild("LobbyPlayerDirectory"))
local LobbyLoadTestRules = require(Shared:WaitForChild("LobbyLoadTestRules"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local DeckScreenState = require(Shared:WaitForChild("Util"):WaitForChild("DeckScreenState"))
local TowerTierUtil = require(Shared:WaitForChild("Util"):WaitForChild("TowerTierUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

type Entry = LobbyPlayerDirectory.Entry
type Snapshot = LobbyPlayerDirectory.Snapshot

local BUILD_OPTIONS: LobbyPlayerDirectory.BuildOptions = {
	SlotCount = Constants.Deck.SlotCount,
	UnitKey = PlayerDataSchema.unitKey,
	MaxLevel = DeckScreenState.getMaxLevel,
}

local LobbyPlayerDirectoryService = {}

local isInitialized = false
local revision = 0
local current: { Entry } = {}
local snapshotEvent: RemoteEvent? = nil
local lastFetchAt: { [Player]: number } = {}
local departing: { [Player]: boolean } = {}

local function ensureChild(parent: Instance, className: string, name: string): Instance
	local existing = parent:FindFirstChild(name)
	if existing ~= nil and existing.ClassName == className then
		return existing
	end
	local created = Instance.new(className)
	created.Name = name
	created.Parent = parent
	return created
end

local function ensureRemotes(): (RemoteEvent, RemoteFunction)
	local folder = ensureChild(ReplicatedStorage, "Folder", LobbyPlayerDirectory.RemoteFolderName)
	local event = ensureChild(folder, "RemoteEvent", LobbyPlayerDirectory.SnapshotEventName)
	local fetch = ensureChild(folder, "RemoteFunction", LobbyPlayerDirectory.FetchFunctionName)
	return event :: RemoteEvent, fetch :: RemoteFunction
end

local function buildEntry(player: Player): Entry
	local data = PlayerDataService.get(player)
	if data ~= nil then
		local towerTier = TowerTierUtil.getTowerTier(data)
		return LobbyPlayerDirectory.buildEntry(player.UserId, player.Name, "Loaded", data :: any, towerTier, BUILD_OPTIONS)
	end

	local state: LobbyPlayerDirectory.LoadState = if PlayerDataService.getOpenStatus(player) == "Failed"
		then "Failed"
		else "Loading"
	return LobbyPlayerDirectory.buildEntry(player.UserId, player.Name, state, nil, nil, BUILD_OPTIONS)
end

local function loadTestEntries(): { Entry }
	local folder = Workspace:FindFirstChild(LobbyLoadTestRules.FolderName)
	if folder == nil then
		return {}
	end
	local list: { Entry } = {}
	for _, child in folder:GetChildren() do
		if child:IsA("Model") and child:GetAttribute(LobbyLoadTestRules.AttributeBot) == true then
			local index = child:GetAttribute(LobbyLoadTestRules.AttributeIndex)
			local tier = child:GetAttribute(LobbyLoadTestRules.AttributeTowerTier)
			local power = child:GetAttribute(LobbyLoadTestRules.AttributeAuraPower)
			if typeof(index) == "number" and typeof(tier) == "number" and typeof(power) == "number" then
				table.insert(
					list,
					LobbyPlayerDirectory.loadTestEntry(
						index,
						LobbyLoadTestRules.formatName(math.floor(index)),
						tier,
						power,
						BUILD_OPTIONS.SlotCount
					)
				)
			end
		end
	end
	return list
end

local function collect(): { Entry }
	for player in departing do
		if player.Parent ~= Players then
			departing[player] = nil
		end
	end

	local entries: { Entry } = {}
	for _, player in Players:GetPlayers() do
		if not departing[player] then
			table.insert(entries, buildEntry(player))
		end
	end
	for _, entry in loadTestEntries() do
		table.insert(entries, entry)
	end
	return entries
end

local function snapshot(): Snapshot
	return {
		Revision = revision,
		Capacity = LobbyPlayerDirectory.Capacity,
		Players = current,
	}
end

local function refresh()
	local entries = collect()
	if LobbyPlayerDirectory.listsEqual(entries, current) then
		return
	end

	revision += 1
	current = entries
	local event = snapshotEvent
	if event ~= nil then
		event:FireAllClients(snapshot())
	end
end

local function onFetch(player: Player): Snapshot?
	local now = os.clock()
	local last = lastFetchAt[player]
	if last ~= nil and now - last < LobbyPlayerDirectory.FetchCooldownSeconds then
		return nil
	end
	lastFetchAt[player] = now
	return snapshot()
end

local function warnCapacity()
	if RunService:IsStudio() then
		return
	end
	if Players.MaxPlayers ~= LobbyPlayerDirectory.Capacity then
		warn(
			`[LobbyPlayerDirectoryService] 서버 최대 인원 {Players.MaxPlayers} 이 로비 정원 {LobbyPlayerDirectory.Capacity} 과 다릅니다. Lobby Place 의 Server Size 설정을 확인하세요.`
		)
	end
end

function LobbyPlayerDirectoryService.refresh()
	if not isInitialized then
		return
	end
	refresh()
end

function LobbyPlayerDirectoryService.getSnapshot(): Snapshot
	return snapshot()
end

function LobbyPlayerDirectoryService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	local event, fetch = ensureRemotes()
	snapshotEvent = event
	fetch.OnServerInvoke = onFetch

	Players.PlayerAdded:Connect(refresh)
	Players.PlayerRemoving:Connect(function(player)
		departing[player] = true
		lastFetchAt[player] = nil
		refresh()
	end)
	PlayerDataService.onLoaded(function()
		refresh()
	end)

	current = collect()
	revision = 1
	warnCapacity()

	task.spawn(function()
		while isInitialized do
			task.wait(LobbyPlayerDirectory.SyncIntervalSeconds)
			refresh()
		end
	end)
end

return LobbyPlayerDirectoryService
