--!strict
--[[
	DialogueCueService (Server)
	역할: 대화 재생을 서버가 고르고, 시작한 그룹만 저장합니다.
	      지역 완료 신호는 이번 플레이의 텔레포트 데이터로만 넘어가며
	      재접속 때 과거 대사를 다시 틀지 않습니다.
	      AreaClearPresentationFinished 와 선택지 키는 사용하지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Data = Shared:WaitForChild("Data")
local AreaData = require(Data:WaitForChild("AreaData"))
local AreaLiberation = require(Shared:WaitForChild("AreaLiberation"))
local DialogueData = require(Shared:WaitForChild("DialogueData"))
local DialogueRules = require(Shared:WaitForChild("DialogueRules"))
local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

local ServerScriptService = game:GetService("ServerScriptService")
local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local REMOTE_FOLDER_NAME = "DialogueRemotes"
local REQUEST_REMOTE_NAME = "RequestDialogue"
local PLAY_REMOTE_NAME = "PlayDialogue"
local CONFIRM_REMOTE_NAME = "ConfirmDialogue"
local PENDING_FIELD = "PendingDialogueAreaId"
local MATCH_STATE_NAME = "MatchState"

export type PlaceName = DialogueRules.PlaceName

type GateName = DialogueRules.GateName

type Session = {
	pendingAreaId: number?,
	incomingResolved: boolean,
	firstClear: { AreaId: number, Stage: number }?,
	offered: { [number]: boolean },
	confirmed: { [number]: boolean },
}

local DialogueCueService = {}

local placeName: PlaceName? = nil
local isInitialized = false
local sessions: { [Player]: Session } = {}
local requestRemote: RemoteEvent? = nil
local playRemote: RemoteEvent? = nil
local confirmRemote: RemoteEvent? = nil

local function ensureSession(player: Player): Session
	local existing = sessions[player]
	if existing ~= nil then
		return existing
	end
	local created: Session = {
		pendingAreaId = nil,
		incomingResolved = false,
		firstClear = nil,
		offered = {},
		confirmed = {},
	}
	sessions[player] = created
	return created
end

local function ensureRemote(folder: Folder, name: string): RemoteEvent
	local existing = folder:FindFirstChild(name)
	if existing ~= nil and existing:IsA("RemoteEvent") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end
	local remote = Instance.new("RemoteEvent")
	remote.Name = name
	remote.Parent = folder
	return remote
end

local function ensureFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = REMOTE_FOLDER_NAME
	folder.Parent = ReplicatedStorage
	return folder
end

local function readTeleportPending(player: Player): number?
	local joinData = player:GetJoinData()
	local teleportData = joinData.TeleportData
	if typeof(teleportData) ~= "table" then
		return nil
	end
	local value = (teleportData :: { [string]: unknown })[PENDING_FIELD]
	if typeof(value) ~= "number" or value ~= math.floor(value) or value <= 0 then
		return nil
	end
	if not AreaLiberation.isLobbySignArea(value) then
		return nil
	end
	return value
end

local function resolveIncoming(player: Player)
	local session = ensureSession(player)
	local data = PlayerDataService.waitFor(player, 30)
	if player.Parent == nil then
		session.incomingResolved = true
		return
	end
	if session.pendingAreaId == nil then
		local areaId = readTeleportPending(player)
		if areaId ~= nil and data ~= nil and AreaLiberation.isSignCleared(data, areaId) then
			session.pendingAreaId = areaId
		end
	end
	session.incomingResolved = true
end

local function waitForIncoming(player: Player)
	local session = ensureSession(player)
	local deadline = os.clock() + 20
	while not session.incomingResolved and player.Parent ~= nil and os.clock() < deadline do
		task.wait(0.05)
	end
end

local function seenSet(data: PlayerDataSchema.PlayerData): { [number]: boolean }
	local seen: { [number]: boolean } = {}
	for _, id in data.Dialogue.SeenGroupIds do
		local groupId = tonumber(id)
		if groupId ~= nil then
			seen[groupId] = true
		end
	end
	return seen
end

local function readMatch(): (number?, number?)
	local state = ReplicatedStorage:FindFirstChild(MATCH_STATE_NAME)
	if state == nil then
		return nil, nil
	end
	local areaId = state:GetAttribute("AreaId")
	local stage = state:GetAttribute("Stage")
	if typeof(areaId) ~= "number" or typeof(stage) ~= "number" then
		return nil, nil
	end
	if areaId <= 0 or stage <= 0 or areaId ~= math.floor(areaId) or stage ~= math.floor(stage) then
		return nil, nil
	end
	return areaId, stage
end

local function isNormalArea(areaId: number): boolean
	local area = AreaData.getArea(areaId)
	return area ~= nil and area.AreaType == Enums.AreaType.Normal
end

local function firePlay(player: Player, group: DialogueData.Group)
	local remote = playRemote
	if remote == nil or player.Parent == nil then
		return
	end
	remote:FireClient(player, {
		GroupId = group.Id,
		AllowSkip = group.AllowSkip,
		StartDelaySec = group.StartDelaySec,
		DisplayMode = group.DisplayMode,
	})
end

local function fireNone(player: Player)
	local remote = playRemote
	if remote == nil or player.Parent == nil then
		return
	end
	remote:FireClient(player, {
		GroupId = 0,
	})
end

local function offer(player: Player, gate: GateName): boolean
	if placeName == nil or player.Parent == nil then
		return false
	end
	waitForIncoming(player)
	if player.Parent == nil then
		return false
	end

	local data = PlayerDataService.get(player)
	if data == nil then
		return false
	end

	local checkpointArea, checkpointStage = DialogueRules.getCheckpoint(data)
	local session = ensureSession(player)
	local triggerArea = 0
	local triggerStage = 0
	local timing: DialogueRules.TimingName = "PlaceEntered"
	local areaHasAnyClear = false
	local isFirstClear = false
	local normal = true

	if placeName == "Lobby" then
		if gate ~= "LobbyReady" then
			return false
		end
		triggerArea = session.pendingAreaId or 0
		triggerStage = 0
	else
		if gate == "LobbyReady" then
			return false
		end
		local areaId, stage = readMatch()
		if areaId == nil or stage == nil then
			return false
		end
		triggerArea = areaId
		triggerStage = stage
		normal = isNormalArea(areaId)
		if gate == "StageReady" then
			timing = "PlaceEntered"
			areaHasAnyClear = DialogueRules.areaHasClear(data, areaId)
		else
			timing = "StageCleared"
			local first = session.firstClear
			isFirstClear = first ~= nil and first.AreaId == areaId and first.Stage == stage
		end
	end

	local group = DialogueRules.select(DialogueData.getGroups(), {
		Place = placeName,
		Timing = timing,
		Gate = gate,
		TriggerAreaId = triggerArea,
		TriggerStageId = triggerStage,
		CheckpointAreaId = checkpointArea,
		CheckpointStageId = checkpointStage,
		Seen = seenSet(data),
		PendingLobbyAreaId = session.pendingAreaId,
		AreaHasAnyClear = areaHasAnyClear,
		IsFirstClear = isFirstClear,
		IsNormalArea = normal,
	})
	if group == nil or session.confirmed[group.Id] == true then
		return false
	end
	session.offered[group.Id] = true
	print(`[DialogueCueService] {player.Name} dialogue group {group.Id}`)
	firePlay(player, group)
	return player.Parent ~= nil
end

local function confirm(player: Player, groupId: number)
	local session = sessions[player]
	if session == nil or session.offered[groupId] ~= true or session.confirmed[groupId] == true then
		return
	end
	local group = DialogueData.getGroup(groupId)
	if group == nil then
		return
	end

	session.confirmed[groupId] = true
	local updated = PlayerDataService.update(player, function(data)
		PlayerDataSchema.markDialogueGroupSeen(data, groupId)
	end)
	if updated == nil then
		session.confirmed[groupId] = nil
		return
	end
	if group.Place == "Lobby" and group.TriggerAreaId > 0 and session.pendingAreaId == group.TriggerAreaId then
		session.pendingAreaId = nil
	end
end

function DialogueCueService.noteStageClear(player: Player, areaId: number, stage: number)
	local session = ensureSession(player)
	local data = PlayerDataService.get(player)
	local already = data ~= nil
		and PlayerDataSchema.IsStageCleared(data, PlayerDataSchema.areaKey(areaId), stage)
	if already or not isNormalArea(areaId) then
		session.firstClear = nil
		return
	end

	session.firstClear = {
		AreaId = areaId,
		Stage = stage,
	}
	if AreaLiberation.isFinalStage(areaId, stage) then
		session.pendingAreaId = areaId
	end
end

function DialogueCueService.getPendingAreaId(player: Player): number?
	local session = sessions[player]
	if session == nil or session.pendingAreaId == nil then
		return nil
	end
	local data = PlayerDataService.get(player)
	if data == nil or not AreaLiberation.isSignCleared(data, session.pendingAreaId) then
		return nil
	end
	return session.pendingAreaId
end

function DialogueCueService.init(place: PlaceName)
	if isInitialized then
		return
	end
	isInitialized = true
	placeName = place

	local folder = ensureFolder()
	requestRemote = ensureRemote(folder, REQUEST_REMOTE_NAME)
	playRemote = ensureRemote(folder, PLAY_REMOTE_NAME)
	confirmRemote = ensureRemote(folder, CONFIRM_REMOTE_NAME)

	local function watch(player: Player)
		task.spawn(resolveIncoming, player)
	end

	Players.PlayerAdded:Connect(watch)
	Players.PlayerRemoving:Connect(function(player: Player)
		sessions[player] = nil
	end)
	for _, player in Players:GetPlayers() do
		watch(player)
	end

	local request = requestRemote
	local confirmEvent = confirmRemote
	assert(request ~= nil and confirmEvent ~= nil)

	request.OnServerEvent:Connect(function(player: Player, gate: unknown)
		local played = false
		if gate == "LobbyReady" or gate == "StageReady" or gate == "RewardPresented" then
			played = offer(player, gate)
		end
		if not played then
			fireNone(player)
		end
	end)

	confirmEvent.OnServerEvent:Connect(function(player: Player, groupId: unknown)
		if typeof(groupId) ~= "number" or groupId ~= math.floor(groupId) or groupId <= 0 then
			return
		end
		confirm(player, groupId)
	end)
end

return DialogueCueService
