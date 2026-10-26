--!strict
--[[
	RewardRevealService (Server, Lobby)
	역할: 로비에서 표시한 유닛 보상 연출만 대기열에서 지웁니다.
	      유닛과 조각은 Game Place 지급 때 이미 반영되어 있어 여기서 다시 지급하지 않습니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local RewardRevealLedger = require(Shared:WaitForChild("RewardRevealLedger"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local REMOTE_FOLDER_NAME = "RewardRevealRemotes"
local ACK_REMOTE_NAME = "AckRewardReveal"

local RewardRevealService = {}
local isInitialized = false

local function ensureFolder(): Folder
	local existing = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if existing ~= nil and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = REMOTE_FOLDER_NAME
	folder.Parent = ReplicatedStorage
	return folder
end

local function readIds(payload: unknown): { string }
	local source = payload
	if typeof(payload) == "table" and typeof((payload :: any).Ids) == "table" then
		source = (payload :: any).Ids
	end
	local ids: { string } = {}
	if typeof(source) ~= "table" then
		return ids
	end
	local seen: { [string]: boolean } = {}
	for _, id in ipairs(source :: { any }) do
		if typeof(id) == "string" and id ~= "" and seen[id] ~= true then
			seen[id] = true
			table.insert(ids, id)
			if #ids >= PlayerDataSchema.MAX_REWARD_REVEAL then
				break
			end
		end
	end
	return ids
end

local function onAck(player: Player, payload: unknown)
	local ids = readIds(payload)
	if #ids == 0 then
		return
	end
	local data = PlayerDataService.get(player)
	if data == nil or data.RewardReveal == nil then
		return
	end
	local pending: { [string]: boolean } = {}
	for _, entry in data.RewardReveal.Pending do
		pending[entry.Id] = true
	end
	local matched: { string } = {}
	for _, id in ids do
		if pending[id] == true then
			table.insert(matched, id)
		end
	end
	if #matched == 0 then
		return
	end
	local updated = PlayerDataService.update(player, function(draft)
		RewardRevealLedger.ack(draft, matched)
	end)
	if updated ~= nil then
		task.spawn(PlayerDataService.saveNow, player)
	end
end

function RewardRevealService.init()
	if isInitialized then
		return
	end
	isInitialized = true
	local folder = ensureFolder()
	local existing = folder:FindFirstChild(ACK_REMOTE_NAME)
	local remote = if existing ~= nil and existing:IsA("RemoteEvent") then existing else Instance.new("RemoteEvent")
	remote.Name = ACK_REMOTE_NAME
	remote.Parent = folder
	remote.OnServerEvent:Connect(onAck)
end

return RewardRevealService
