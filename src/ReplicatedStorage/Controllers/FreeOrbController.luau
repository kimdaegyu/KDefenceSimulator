--!strict
--[[
	FreeOrbController (Client)
	역할: 무료 구슬을 받을 수 있는 시점에 서버로 정산 요청을 보냅니다.
	      Lobby Place 와 Game Place 모두에서 동작합니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")

local Orb = require(Shared:WaitForChild("Orb"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))

local REMOTE_FOLDER_NAME = "FreeOrbRemotes"
local REQUEST_REMOTE_NAME = "RequestClaimFreeOrb"
local RETRY_AFTER_EMPTY_CLAIM_SECONDS = 1

local FreeOrbController = {}

local isInitialized = false
local requestRemote: RemoteEvent? = nil
local scheduleThread: thread? = nil
local generation = 0

local function cancelSchedule()
	generation += 1
	if scheduleThread ~= nil then
		pcall(task.cancel, scheduleThread)
		scheduleThread = nil
	end
end

local function requestClaim()
	local remote = requestRemote
	if remote == nil then
		return
	end

	remote:FireServer()
end

local function scheduleNextClaim()
	cancelSchedule()
	local token = generation
	local data = PlayerDataController.get()
	local waitSeconds = Orb.getSecondsUntilNextClaim(data)
	if waitSeconds == nil then
		return
	end

	local delaySeconds = if waitSeconds <= 0 then 0 else waitSeconds
	scheduleThread = task.delay(delaySeconds, function()
		if token ~= generation then
			return
		end

		scheduleThread = nil
		requestClaim()

		scheduleThread = task.delay(RETRY_AFTER_EMPTY_CLAIM_SECONDS, function()
			if token ~= generation then
				return
			end
			scheduleThread = nil
			scheduleNextClaim()
		end)
	end)
end

function FreeOrbController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	task.spawn(function()
		local remotesFolder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 30)
		if remotesFolder == nil then
			warn(`[FreeOrbController] {REMOTE_FOLDER_NAME} 을 찾지 못했습니다.`)
			return
		end

		local remote = remotesFolder:WaitForChild(REQUEST_REMOTE_NAME, 30)
		if remote == nil or not remote:IsA("RemoteEvent") then
			warn(`[FreeOrbController] {REQUEST_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
			return
		end

		requestRemote = remote
		scheduleNextClaim()
	end)

	PlayerDataController.onChanged(function()
		scheduleNextClaim()
	end)
end

return FreeOrbController
