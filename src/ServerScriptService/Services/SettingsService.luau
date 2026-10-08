--!strict
--[[
	SettingsService (Server)
	역할: 옵션 patch 만 검증해 PlayerData.Settings 에 반영합니다.
	      전체 PlayerData 교체는 받지 않고, DataStore 는 기존 자동 저장에 맡깁니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local SettingsRules = require(Shared:WaitForChild("SettingsRules"))
local PlayerDataService = require(script.Parent:WaitForChild("PlayerDataService"))

local REMOTE_FOLDER_NAME = "SettingsRemotes"
local UPDATE_REMOTE_NAME = "UpdateSettings"
local ACK_REMOTE_NAME = "SettingsAck"

local SettingsService = {}

local initialized = false
local updateRemote: RemoteEvent? = nil
local ackRemote: RemoteEvent? = nil
local lastRequestId: { [Player]: number } = {}
local lastAck: { [Player]: { [string]: any } } = {}
local rateTimes: { [Player]: { number } } = {}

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

local function currentSettings(player: Player): PlayerDataSchema.SettingsData
	local data = PlayerDataService.get(player)
	if data == nil then
		return PlayerDataSchema.defaultSettings()
	end
	return SettingsRules.copySettings(data.Settings)
end

local function sendAck(player: Player, payload: { [string]: any })
	local remote = ackRemote
	if remote ~= nil and player.Parent ~= nil then
		remote:FireClient(player, payload)
	end
end

local function reject(player: Player, requestId: any, reason: string)
	sendAck(player, {
		ok = false,
		requestId = requestId,
		reason = reason,
		revision = PlayerDataService.getSettingsRevision(player),
		settings = currentSettings(player),
	})
end

local function applyPatch(player: Player, requestId: number, patch: SettingsRules.SettingsPatch)
	local revision = PlayerDataService.bumpSettingsRevision(player)
	if revision == nil then
		reject(player, requestId, "loading")
		return
	end

	local updated = PlayerDataService.update(player, function(data)
		if patch.BGMVolume ~= nil then
			data.Settings.BGMVolume = patch.BGMVolume
		end
		if patch.SFXVolume ~= nil then
			data.Settings.SFXVolume = patch.SFXVolume
		end
		if patch.ShowDamageText ~= nil then
			data.Settings.ShowDamageText = patch.ShowDamageText
		end
		if patch.ShowHealthNumbers ~= nil then
			data.Settings.ShowHealthNumbers = patch.ShowHealthNumbers
		end
		if patch.ReducedVFX ~= nil then
			data.Settings.ReducedVFX = patch.ReducedVFX
		end
	end)
	if updated == nil then
		reject(player, requestId, "rejected")
		return
	end

	local payload = {
		ok = true,
		requestId = requestId,
		revision = revision,
		settings = SettingsRules.copySettings(updated.Settings),
	}
	lastRequestId[player] = requestId
	lastAck[player] = payload
	sendAck(player, payload)
end

local function onUpdate(player: Player, requestId: any, payload: any)
	local decision = SettingsRules.decideRequest(lastRequestId[player], requestId)
	if decision == "invalid" then
		reject(player, requestId, "rejected")
		return
	end
	if decision == "duplicate" then
		local cached = lastAck[player]
		if cached ~= nil then
			sendAck(player, cached)
		end
		return
	end
	if decision == "stale" then
		reject(player, requestId, "stale")
		return
	end

	local allowed, kept = SettingsRules.allowRequest(rateTimes[player] or {}, os.clock())
	rateTimes[player] = kept
	if not allowed then
		reject(player, requestId, "rate")
		return
	end
	if not PlayerDataService.isLoaded(player) then
		reject(player, requestId, "loading")
		return
	end

	local ok, patch = SettingsRules.validatePatch(payload)
	if not ok or patch == nil then
		reject(player, requestId, "rejected")
		return
	end

	applyPatch(player, requestId :: number, patch)
end

function SettingsService.init()
	if initialized then
		return
	end
	initialized = true

	local folder = ReplicatedStorage:FindFirstChild(REMOTE_FOLDER_NAME)
	if folder == nil or not folder:IsA("Folder") then
		local created = Instance.new("Folder")
		created.Name = REMOTE_FOLDER_NAME
		created.Parent = ReplicatedStorage
		folder = created
	end

	updateRemote = ensureRemote(folder :: Folder, UPDATE_REMOTE_NAME)
	ackRemote = ensureRemote(folder :: Folder, ACK_REMOTE_NAME)

	updateRemote.OnServerEvent:Connect(onUpdate)
	Players.PlayerRemoving:Connect(function(player: Player)
		lastRequestId[player] = nil
		lastAck[player] = nil
		rateTimes[player] = nil
	end)
end

return SettingsService
