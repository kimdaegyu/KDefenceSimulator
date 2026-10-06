--!strict
--[[
	FreeOrbService (Server)
	역할: 클라이언트가 요청한 시점에 무료 구슬 자연 충전분을 정산합니다.
	      매초 서버 루프를 돌리지 않습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Util = Shared:WaitForChild("Util")
local Constants = require(Shared:WaitForChild("Constants"))
local Orb = require(Shared:WaitForChild("Orb"))
local RewardGrantUtil = require(Util:WaitForChild("RewardGrantUtil"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

local REMOTE_FOLDER_NAME = "FreeOrbRemotes"
local REQUEST_REMOTE_NAME = "RequestClaimFreeOrb"
local REQUEST_COOLDOWN_SECONDS = 0.25

local FreeOrbService = {}

local isInitialized = false
local lastRequestAt: { [Player]: number } = {}

local function ensureRequestRemote(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil then
		folder = Instance.new("Folder")
		folder.Name = REMOTE_FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	assert(folder:IsA("Folder"), `{REMOTE_FOLDER_NAME} must be a Folder`)

	local existing = folder:FindFirstChild(REQUEST_REMOTE_NAME)
	if existing ~= nil then
		assert(existing:IsA("RemoteEvent"), `{REQUEST_REMOTE_NAME} must be a RemoteEvent`)
		return existing
	end

	local remote = Instance.new("RemoteEvent")
	remote.Name = REQUEST_REMOTE_NAME
	remote.Parent = folder
	return remote
end

function FreeOrbService.canEnterStage(player: Player, areaId: number, stage: number): (boolean, string?)
	if PlayerDataService.waitFor(player) == nil then
		return false, "데이터를 불러오지 못했습니다."
	end

	FreeOrbService.claimPending(player)

	local data = PlayerDataService.get(player)
	local reqOrb = Orb.getReqOrb(areaId, stage)
	if not Orb.canAfford(data, reqOrb) then
		return false, `구슬이 부족합니다. (필요 {reqOrb})`
	end

	return true, nil
end

function FreeOrbService.trySpendForStage(player: Player, areaId: number, stage: number): (boolean, string?)
	if PlayerDataService.waitFor(player) == nil then
		return false, "데이터를 불러오지 못했습니다."
	end

	local reqOrb = Orb.getReqOrb(areaId, stage)
	local spent = false
	local updated = PlayerDataService.update(player, function(data)
		spent = RewardGrantUtil.MinusItem(data, Constants.ItemId.Orb, reqOrb)
	end)

	if updated == nil then
		return false, "데이터를 불러오지 못했습니다."
	end

	if not spent then
		return false, `구슬이 부족합니다. (필요 {reqOrb})`
	end

	PlayerDataService.saveNow(player)
	return true, nil
end

function FreeOrbService.claimPending(player: Player): number
	if PlayerDataService.get(player) == nil then
		return 0
	end

	local granted = 0
	local updated = PlayerDataService.update(player, function(draft)
		Orb.reconcileChargeOnLoad(draft)
		granted = Orb.applyPending(draft)
	end)

	if updated == nil then
		return 0
	end

	return granted
end

function FreeOrbService.init()
	if isInitialized then
		return
	end
	isInitialized = true

	local remote = ensureRequestRemote()

	Players.PlayerRemoving:Connect(function(player: Player)
		lastRequestAt[player] = nil
	end)

	remote.OnServerEvent:Connect(function(player: Player)
		local now = os.clock()
		local lastAt = lastRequestAt[player]
		if lastAt ~= nil and now - lastAt < REQUEST_COOLDOWN_SECONDS then
			return
		end
		lastRequestAt[player] = now

		FreeOrbService.claimPending(player)
	end)
end

return FreeOrbService
