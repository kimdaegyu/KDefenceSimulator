--!strict
--[[
	RewardFlyService (Server, Lobby)
	역할: 로비 연출이 끝난 뒤 대기열에서 해당 지급 건만 지웁니다.
	      클라이언트가 보낸 수량은 쓰지 않고, 서버에 있는 ID 만 제거합니다.
	      대기열을 지우지 못해도 이미 저장된 골드·구슬·패스 XP 는 되돌리지 않습니다.

	연출 완료 시점: 로비에서 아이콘 이동이 끝까지 재생된 뒤에 AckRewardFly 를 받습니다.
	재생 중 접속이 끊기면 확인이 오지 않으므로 대기열이 남고, 다음 로비 입장에서 다시 합산해 재생합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RewardFlyLedger = require(Shared:WaitForChild("RewardFlyLedger"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local REMOTE_FOLDER_NAME = "RewardFlyRemotes"
local ACK_REMOTE_NAME = "AckRewardFly"

local RewardFlyService = {}

local isInitialized = false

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

local function onAck(player: Player, payload: unknown)
	if typeof(payload) ~= "table" then
		return
	end
	local ids: { string } = {}
	for _, value in payload do
		if typeof(value) == "string" and value ~= "" then
			table.insert(ids, value)
		end
	end
	if #ids == 0 then
		return
	end
	local updated = PlayerDataService.update(player, function(data)
		RewardFlyLedger.acknowledge(data, ids)
	end)
	if updated ~= nil then
		task.spawn(PlayerDataService.saveNow, player)
	end
end

function RewardFlyService.init()
	if isInitialized then
		return
	end
	isInitialized = true
	ensureRemote().OnServerEvent:Connect(onAck)
end

return RewardFlyService
