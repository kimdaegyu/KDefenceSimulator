--!strict
--[[
	AuraAttributeService (Server)
	역할: PlayerData.Account 의 오오라 설정을 Player Attribute 로 복제합니다.

	Lobby·Game 양쪽 Place 에서 동일하게 초기화되므로, 클라이언트는 Place 구분 없이
	Attribute 만 읽어 오오라를 표시할 수 있습니다.

	보상 지급·치트·파워업 등 어떤 경로로 데이터가 바뀌어도 반영되도록 주기적으로
	다시 맞춥니다. 값이 달라졌을 때만 Attribute 를 써서 불필요한 복제를 피합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))

local Services = ServerScriptService:WaitForChild("Services")
local PlayerDataService = require(Services:WaitForChild("PlayerDataService"))

export type PlayerData = PlayerDataSchema.PlayerData

local AURA_TYPE_ATTRIBUTE = "AuraType"
local AURA_POWER_ATTRIBUTE = "AuraPower"
local SYNC_INTERVAL_SECONDS = 1

local AuraAttributeService = {}

local isInitialized = false

function AuraAttributeService.sync(player: Player, data: PlayerData)
	local auraType = data.Account.AuraType
	local auraPower = data.Account.AuraPower

	if player:GetAttribute(AURA_TYPE_ATTRIBUTE) ~= auraType then
		player:SetAttribute(AURA_TYPE_ATTRIBUTE, auraType)
	end

	if player:GetAttribute(AURA_POWER_ATTRIBUTE) ~= auraPower then
		player:SetAttribute(AURA_POWER_ATTRIBUTE, auraPower)
	end
end

function AuraAttributeService.syncFromCache(player: Player)
	local data = PlayerDataService.get(player)
	if data == nil then
		return
	end

	AuraAttributeService.sync(player, data)
end

local function bindPlayer(player: Player)
	task.spawn(function()
		local data = PlayerDataService.waitFor(player)
		if data ~= nil then
			AuraAttributeService.sync(player, data)
		end
	end)
end

local function runSyncLoop()
	while isInitialized do
		for _, player in Players:GetPlayers() do
			AuraAttributeService.syncFromCache(player)
		end

		task.wait(SYNC_INTERVAL_SECONDS)
	end
end

function AuraAttributeService.init()
	if isInitialized then
		return
	end

	isInitialized = true

	Players.PlayerAdded:Connect(bindPlayer)

	for _, player in Players:GetPlayers() do
		bindPlayer(player)
	end

	task.spawn(runSyncLoop)
end

return AuraAttributeService
