--!strict
--[[
	RewardFlyController (Client, Lobby)
	역할: 로비 HUD 가 준비된 뒤, 서버가 남겨 둔 미표시 보상을 한 번 재생합니다.
	      재생이 끝나면 지급 건 ID 만 서버에 알립니다. 수량은 보내지 않습니다.
	      Studio 의 F6 는 같은 연출만 재생하고, 대기열과 재화는 건드리지 않습니다.

	연출 기록 확정: 아이콘이 목적지에 도착한 정상 종료 뒤에 AckRewardFly 를 보냅니다.
	재생 중 화면 크기가 바뀌거나 목적지가 사라져 중단되면 확인을 보내지 않아, 다음 준비 시점에 다시 재생합니다.
	접속이 끊겨 확인이 없으면 저장된 보상은 그대로 두고 대기열만 다음 로비 입장에 남습니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = script.Parent

local Orb = require(Shared:WaitForChild("Orb"))
local RewardFlyLedger = require(Shared:WaitForChild("RewardFlyLedger"))
local LeftMenuUIController = require(Controllers:WaitForChild("LeftMenuUIController"))
local LobbyHudController = require(Controllers:WaitForChild("LobbyHudController"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local RewardFlyPresenter = require(Controllers:WaitForChild("RewardFlyPresenter"))

local ACK_FOLDER = "RewardFlyRemotes"
local ACK_REMOTE = "AckRewardFly"
local TEST_GOLD = 500
local TEST_ORB = 30
local TEST_PASS_XP = 15

local RewardFlyController = {}

local isInitialized = false
local playing = false
local playingReal = false
local hudReady = false
local retryToken = 0
local locallyAcked: { [string]: boolean } = {}

local function readyTarget(gui: GuiObject?): boolean
	return gui ~= nil and gui.Parent ~= nil and gui.AbsoluteSize.X >= 1 and gui.AbsoluteSize.Y >= 1
end

local function targetsReady(gold: number, orb: number, passXp: number): boolean
	if gold > 0 and not readyTarget(LeftMenuUIController.getGoldIcon()) then
		return false
	end
	if orb > 0 and not readyTarget(LobbyHudController.getOrbIcon()) then
		return false
	end
	if passXp > 0 and not readyTarget(LeftMenuUIController.getPassIcon()) then
		return false
	end
	return true
end

local function displayedOrb(data: PlayerDataController.PlayerData): number
	local pending = Orb.getPendingAmount(data, Orb.getNowUnix())
	return Orb.getFree(data) + pending + Orb.getPaid(data)
end

local function ack(ids: { string }): boolean
	local folder = ReplicatedStorage:FindFirstChild(ACK_FOLDER)
	local remote = if folder ~= nil then folder:FindFirstChild(ACK_REMOTE) else nil
	if remote == nil or not remote:IsA("RemoteEvent") then
		warn("[RewardFlyController] 연출 완료를 서버에 알리지 못했습니다. 다음 로비 입장에서 다시 재생합니다.")
		return false
	end
	remote:FireServer(ids)
	return true
end

local function waitingForAck(ids: { string }): boolean
	for _, id in ids do
		if locallyAcked[id] == true then
			return true
		end
	end
	return false
end

local function forgetAcked(ids: { string })
	local live: { [string]: boolean } = {}
	for _, id in ids do
		live[id] = true
	end
	for id in locallyAcked do
		if live[id] ~= true then
			locallyAcked[id] = nil
		end
	end
end

local function playReal()
	if playing or not hudReady then
		return
	end
	local data = PlayerDataController.get()
	if data == nil then
		return
	end
	local sum = RewardFlyLedger.sum(data)
	forgetAcked(sum.Ids)
	if waitingForAck(sum.Ids) then
		return
	end
	if sum.Gold <= 0 and sum.Orb <= 0 and sum.PassXp <= 0 then
		return
	end
	if not targetsReady(sum.Gold, sum.Orb, sum.PassXp) then
		return
	end

	local liveGold = data.Items.Gold
	local storedOrb = Orb.getStoredTotal(data)
	local liveOrb = displayedOrb(data)
	local goldStart: number? = nil
	local goldEnd: number? = nil
	if sum.GoldFrom ~= nil and sum.GoldTo ~= nil and sum.GoldTo == sum.GoldFrom + sum.Gold and liveGold == sum.GoldTo then
		goldStart = sum.GoldFrom
		goldEnd = sum.GoldTo
	end
	local orbStart: number? = nil
	local orbEnd: number? = nil
	if sum.OrbFrom ~= nil
		and sum.OrbTo ~= nil
		and sum.OrbTo == sum.OrbFrom + sum.Orb
		and storedOrb == sum.OrbTo
		and liveOrb == storedOrb
	then
		orbStart = sum.OrbFrom
		orbEnd = sum.OrbTo
	end

	local ids = table.clone(sum.Ids)
	playing = true
	playingReal = true
	RewardFlyPresenter.play({
		Gold = sum.Gold,
		Orb = sum.Orb,
		PassXp = sum.PassXp,
		GoldStart = goldStart,
		GoldEnd = goldEnd,
		OrbStart = orbStart,
		OrbEnd = orbEnd,
		GoldBaseline = liveGold,
		OrbBaseline = liveOrb,
		Test = false,
		StillGold = function()
			local latest = PlayerDataController.get()
			return latest ~= nil and latest.Items.Gold == liveGold
		end,
		StillOrb = function()
			local latest = PlayerDataController.get()
			return latest ~= nil and displayedOrb(latest) == liveOrb
		end,
		OnDone = function(completed: boolean)
			playing = false
			playingReal = false
			local function retryLater()
				retryToken += 1
				local token = retryToken
				task.delay(0.6, function()
					if token == retryToken then
						playReal()
					end
				end)
			end
			if completed then
				for _, id in ids do
					locallyAcked[id] = true
				end
				task.spawn(function()
					for _ = 1, 5 do
						if ack(ids) then
							return
						end
						task.wait(1)
					end
				end)
			else
				retryLater()
			end
		end,
	})
end

local function playTest()
	if playing or playingReal or not hudReady then
		return
	end
	local data = PlayerDataController.get()
	if data == nil then
		return
	end
	local pending = RewardFlyLedger.sum(data)
	if pending.Gold > 0 or pending.Orb > 0 or pending.PassXp > 0 then
		return
	end
	if not targetsReady(TEST_GOLD, TEST_ORB, TEST_PASS_XP) then
		return
	end

	local liveGold = data.Items.Gold
	local liveOrb = displayedOrb(data)
	playing = true
	RewardFlyPresenter.play({
		Gold = TEST_GOLD,
		Orb = TEST_ORB,
		PassXp = TEST_PASS_XP,
		GoldStart = liveGold,
		GoldEnd = liveGold + TEST_GOLD,
		OrbStart = liveOrb,
		OrbEnd = liveOrb + TEST_ORB,
		GoldBaseline = liveGold,
		OrbBaseline = liveOrb,
		Test = true,
		StillGold = function()
			local latest = PlayerDataController.get()
			return latest ~= nil and latest.Items.Gold == liveGold
		end,
		StillOrb = function()
			local latest = PlayerDataController.get()
			return latest ~= nil and displayedOrb(latest) == liveOrb
		end,
		OnDone = function(_completed: boolean)
			playing = false
		end,
	})
end

function RewardFlyController.isBusy(): boolean
	return playing or not hudReady
end

function RewardFlyController.init()
	if isInitialized then
		return
	end
	isInitialized = true

	task.spawn(function()
		if not game:IsLoaded() then
			game.Loaded:Wait()
		end
		local player = Players.LocalPlayer
		if player == nil then
			return
		end
		player:WaitForChild("PlayerGui")
		while PlayerDataController.get() == nil do
			task.wait(0.1)
		end
		while not targetsReady(1, 1, 1) do
			task.wait(0.1)
		end
		RunService.Heartbeat:Wait()
		RunService.Heartbeat:Wait()
		task.wait(0.35)
		hudReady = true
		playReal()
	end)

	PlayerDataController.onChanged(function()
		if hudReady and not playing then
			playReal()
		end
	end)

	if not RunService:IsStudio() then
		return
	end

	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if input.KeyCode ~= Enum.KeyCode.F6 then
			return
		end
		if gameProcessed or UserInputService:GetFocusedTextBox() ~= nil then
			return
		end
		if playing or playingReal then
			return
		end
		playTest()
	end)
end

return RewardFlyController
