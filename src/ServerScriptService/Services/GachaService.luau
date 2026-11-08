--!strict
--[[
	GachaService (Server)
	역할: Lobby 소환 요청을 검증하고 소환권을 소모한 뒤 유닛 또는 조각을 지급합니다.
	      1회 요청은 소환권 1장, 결과는 유닛 1기 또는 조각 1개입니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Gacha = require(Shared:WaitForChild("Gacha"))
local Constants = require(Shared:WaitForChild("Constants"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))
local OperationConfigService = require(Services:WaitForChild("OperationConfigService"))

local REMOTE_FOLDER_NAME = "GachaRemotes"
local REQUEST_REMOTE_NAME = "RequestSummon"
local REQUEST_COOLDOWN_SECONDS = 0.15

local GachaService = {}

local lastRequestAt: { [Player]: number } = {}
local isInitialized = false

local function fail(reason: string): Gacha.GachaResponse
	return {
		Success = false,
		Reason = reason,
		Results = {},
	}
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

local function ensureRequestRemote(): RemoteFunction
	local folder = ensureRemoteFolder()
	local existing = folder:FindFirstChild(REQUEST_REMOTE_NAME)
	if existing ~= nil then
		assert(existing:IsA("RemoteFunction"), `{REQUEST_REMOTE_NAME} must be a RemoteFunction`)
		return existing
	end

	local remote = Instance.new("RemoteFunction")
	remote.Name = REQUEST_REMOTE_NAME
	remote.Parent = folder
	return remote
end

local function parseTicketItemId(value: unknown): number?
	if typeof(value) ~= "number" or value ~= math.floor(value) then
		return nil
	end

	local itemId = math.floor(value)
	if itemId ~= Constants.ItemId.NormalSummonTicket and itemId ~= Constants.ItemId.SpecialSummonTicket then
		return nil
	end

	return itemId
end

local function parseCount(value: unknown): number?
	if typeof(value) ~= "number" or value ~= math.floor(value) then
		return nil
	end

	local count = math.floor(value)
	if count < 1 or count > Gacha.MAX_PULL_COUNT then
		return nil
	end

	return count
end

local function shouldAcceptRequest(player: Player): boolean
	local now = os.clock()
	local previous = lastRequestAt[player]
	if previous ~= nil and now - previous < REQUEST_COOLDOWN_SECONDS then
		return false
	end

	lastRequestAt[player] = now
	return true
end

local function requestSummon(player: Player, itemIdValue: unknown, countValue: unknown): Gacha.GachaResponse
	local itemId = parseTicketItemId(itemIdValue)
	if itemId == nil then
		return fail(Gacha.Reason.InvalidTicket)
	end

	local count = parseCount(countValue)
	if count == nil then
		return fail(Gacha.Reason.InvalidCount)
	end

	if not shouldAcceptRequest(player) then
		return fail(Gacha.Reason.Busy)
	end

	OperationConfigService.awaitSettled()
	local blocked = OperationConfigService.spendBlock(player, "Gacha")
	if blocked ~= nil then
		OperationConfigService.notify(player, blocked)
		return fail(blocked)
	end

	local response: Gacha.GachaResponse? = nil
	local updated = PlayerDataService.update(player, function(draft)
		local again = OperationConfigService.spendBlock(player, "Gacha")
		if again ~= nil then
			response = fail(again)
			return
		end
		response = Gacha.tryPull(draft, itemId, count, nil)
	end)
	if response ~= nil and (response.Reason == "ConfigPending" or response.Reason == "GachaOff" or response.Reason == "Maintenance") then
		OperationConfigService.notify(player, response.Reason)
		return response
	end

	if updated == nil or response == nil then
		return fail(Gacha.Reason.DataNotLoaded)
	end

	return response :: Gacha.GachaResponse
end

function GachaService.init()
	if isInitialized then
		return
	end

	isInitialized = true
	ensureRequestRemote().OnServerInvoke = requestSummon

	Players.PlayerRemoving:Connect(function(player: Player)
		lastRequestAt[player] = nil
	end)
end

return GachaService
