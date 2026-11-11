--!strict
--[[
	NotificationService (Server, Lobby)
	역할: 이번 로비 입장에서 자동 표시 대상이었던 공지만, 요청한 플레이어 프로필에 기록합니다.
	      클라이언트는 DataStore 에 쓰지 않고, 다른 유저 Id 는 받지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Services = ServerScriptService:WaitForChild("Services")
local Data = Shared:WaitForChild("Data")

local NotificationData = require(Data:WaitForChild("NotificationData"))
local NotificationRules = require(Shared:WaitForChild("NotificationRules"))
local TowerTierUtil = require(Shared:WaitForChild("Util"):WaitForChild("TowerTierUtil"))
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local REMOTE_FOLDER_NAME = "NotificationRemotes"
local ACK_REMOTE_NAME = "AckNotificationShown"

local NotificationService = {}

local isInitialized = false
local snapshotted: { [Player]: boolean } = {}
local candidates: { [Player]: { [number]: boolean } } = {}
local hits: { [Player]: { number } } = {}

local function ensureRemote(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = REMOTE_FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end

	local existing = folder:FindFirstChild(ACK_REMOTE_NAME)
	if existing ~= nil and existing:IsA("RemoteEvent") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end

	local remote = Instance.new("RemoteEvent")
	remote.Name = ACK_REMOTE_NAME
	remote.Parent = folder
	return remote
end

local function clearPlayer(player: Player)
	snapshotted[player] = nil
	candidates[player] = nil
	hits[player] = nil
end

-- 입장 시점의 후보만 고정합니다. 로비 안에서 티어가 올라도 다시 계산하지 않습니다.
local function ensureCandidates(player: Player): { [number]: boolean }?
	if snapshotted[player] then
		return candidates[player]
	end
	local data = PlayerDataService.get(player)
	if data == nil then
		return nil
	end
	local set = NotificationRules.candidateIdSet(
		NotificationData.getAll(),
		TowerTierUtil.getTowerTier(data),
		data.Account.AutoShownNotificationIds
	)
	candidates[player] = set
	snapshotted[player] = true
	return set
end

local function acknowledge(player: Player, id: unknown)
	local now = os.clock()
	local kept, allowed = NotificationRules.allowRate(
		hits[player] or {},
		now,
		NotificationRules.RATE_LIMIT,
		NotificationRules.RATE_WINDOW_SEC
	)
	hits[player] = kept
	if not allowed then
		warn(`[NotificationService] {player.Name} 공지 표시 확인이 너무 잦아 거절했습니다.`)
		return
	end

	local sessionSet = ensureCandidates(player)
	local data = PlayerDataService.get(player)
	local decision = NotificationRules.evaluateAck(
		id,
		NotificationData.getAll(),
		if data ~= nil then TowerTierUtil.getTowerTier(data) else 0,
		if data ~= nil then data.Account.AutoShownNotificationIds else nil,
		sessionSet,
		sessionSet ~= nil
	)
	if decision.Action == "duplicate" then
		return
	end
	if decision.Action ~= "accept" or typeof(id) ~= "number" then
		warn(`[NotificationService] {player.Name} 공지 표시 확인을 거절했습니다. reason={decision.Reason}`)
		return
	end

	local noticeId = id
	local accepted = false
	local updated = PlayerDataService.update(player, function(draft)
		if draft.Account.AutoShownNotificationIds[tostring(noticeId)] == true then
			return
		end
		draft.Account.AutoShownNotificationIds[tostring(noticeId)] = true
		accepted = true
	end)
	if updated == nil or not accepted then
		return
	end

	local saved = PlayerDataService.saveNow(player)
	if not saved then
		warn(`[NotificationService] {player.Name} 공지 {noticeId} 표시 이력 저장에 실패했습니다. 다음 자동 저장이나 이후 입장에서 다시 시도될 수 있습니다.`)
	end
end

function NotificationService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	PlayerDataService.onLoaded(function(player)
		ensureCandidates(player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		clearPlayer(player)
	end)

	ensureRemote().OnServerEvent:Connect(function(player: Player, id: unknown)
		acknowledge(player, id)
	end)
end

return NotificationService
