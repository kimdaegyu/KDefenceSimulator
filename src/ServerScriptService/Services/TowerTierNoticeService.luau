--!strict
--[[
	TowerTierNoticeService (Server, Lobby)
	역할: 로비 알림이 뜨는 순간 클라이언트가 확인한 목표 티어를 기록합니다.
	      요청은 이미 확인한 티어보다 높고, 지금 티어를 넘지 않을 때만 받습니다.
	      이 기록으로 재화·유닛·티어는 바꾸지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local TowerTierUtil = require(Shared:WaitForChild("Util"):WaitForChild("TowerTierUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local REMOTE_FOLDER_NAME = "TowerTierNoticeRemotes"
local ACK_REMOTE_NAME = "AckTowerTierNotice"

local TowerTierNoticeService = {}

local isInitialized = false

local function ensureRemote(): RemoteFunction
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = REMOTE_FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end

	local existing = folder:FindFirstChild(ACK_REMOTE_NAME)
	if existing ~= nil and existing:IsA("RemoteFunction") then
		return existing
	end
	if existing ~= nil then
		existing:Destroy()
	end

	local remote = Instance.new("RemoteFunction")
	remote.Name = ACK_REMOTE_NAME
	remote.Parent = folder
	return remote
end

local function acknowledge(player: Player, requested: number): boolean
	local accepted = false
	local updated = PlayerDataService.update(player, function(data)
		local current = TowerTierUtil.getTowerTier(data)
		local acked = data.Account.AcknowledgedTowerTier
		if requested > acked and requested <= current then
			data.Account.AcknowledgedTowerTier = requested
			accepted = true
		end
	end)
	if updated ~= nil and accepted then
		task.spawn(PlayerDataService.saveNow, player)
	end
	return accepted
end

function TowerTierNoticeService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	ensureRemote().OnServerInvoke = function(player: Player, payload: unknown): boolean
		if typeof(payload) ~= "number" or payload ~= math.floor(payload) or payload < 1 then
			return false
		end
		return acknowledge(player, payload)
	end
end

return TowerTierNoticeService
