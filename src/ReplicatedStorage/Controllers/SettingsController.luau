--!strict
--[[
	SettingsController (Client)
	역할: 옵션의 클라이언트 창구. 서버 확정값과 아직 확정되지 않은 입력을 합쳐
	      효과음·체력 숫자·이펙트에 전달하고, 변경된 키만 서버에 보냅니다.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local SettingsRules = require(Shared:WaitForChild("SettingsRules"))
local SettingsSync = require(Shared:WaitForChild("SettingsSync"))
local PlayerDataController = require(script.Parent:WaitForChild("PlayerDataController"))

export type SettingsData = PlayerDataSchema.SettingsData

type EffectiveListener = (SettingsData) -> ()
type StatusListener = (SettingsSync.Status) -> ()

local REMOTE_FOLDER_NAME = "SettingsRemotes"
local UPDATE_REMOTE_NAME = "UpdateSettings"
local ACK_REMOTE_NAME = "SettingsAck"

local SettingsController = {}

local state = SettingsSync.create(PlayerDataSchema.defaultSettings())
local initialized = false
local modalOpen = false
local updateRemote: RemoteEvent? = nil
local connections: { RBXScriptConnection } = {}
local timer: thread? = nil
local playerDataDisconnect: (() -> ())? = nil
local effectiveListeners: { EffectiveListener } = {}
local statusListeners: { StatusListener } = {}
local lastEffective = SettingsRules.copySettings(state.confirmed)
local lastStatus: SettingsSync.Status = "loading"

local pump: () -> ()
local schedule: (number?) -> ()

local function sameSettings(left: SettingsData, right: SettingsData): boolean
	return left.BGMVolume == right.BGMVolume
		and left.SFXVolume == right.SFXVolume
		and left.ShowDamageText == right.ShowDamageText
		and left.ShowHealthNumbers == right.ShowHealthNumbers
		and left.ReducedVFX == right.ReducedVFX
end

local function notify()
	local effective = SettingsSync.effective(state)
	local status = SettingsSync.status(state)
	local effectiveChanged = not sameSettings(effective, lastEffective)
	local statusChanged = status ~= lastStatus
	lastEffective = SettingsRules.copySettings(effective)
	lastStatus = status
	if effectiveChanged then
		local snapshot = SettingsRules.copySettings(effective)
		for _, listener in table.clone(effectiveListeners) do
			task.spawn(listener, snapshot)
		end
	end
	if statusChanged then
		for _, listener in table.clone(statusListeners) do
			task.spawn(listener, status)
		end
	end
end

local function transmit(request: SettingsSync.SendRequest)
	local remote = updateRemote
	if remote == nil then
		return
	end
	remote:FireServer(request.requestId, request.patch)
end

schedule = function(wakeAt: number?)
	if timer ~= nil then
		task.cancel(timer)
		timer = nil
	end
	if wakeAt == nil then
		return
	end
	timer = task.delay(math.max(0, wakeAt - os.clock()), function()
		timer = nil
		pump()
	end)
end

local function deliver(request: SettingsSync.SendRequest?)
	if request ~= nil then
		transmit(request)
	end
	schedule(SettingsSync.nextWake(state))
	notify()
end

pump = function()
	deliver(SettingsSync.tick(state, os.clock()))
end

function SettingsController.getEffective(): SettingsData
	return SettingsSync.effective(state)
end

function SettingsController.getStatus(): SettingsSync.Status
	return SettingsSync.status(state)
end

function SettingsController.isLoaded(): boolean
	return SettingsSync.isLoaded(state)
end

local modalListeners: { () -> () } = {}

function SettingsController.isModalOpen(): boolean
	return modalOpen
end

function SettingsController.setModalOpen(isOpen: boolean)
	if modalOpen == isOpen then
		return
	end
	modalOpen = isOpen
	for _, listener in table.clone(modalListeners) do
		listener()
	end
end

function SettingsController.onModalChanged(listener: () -> ()): () -> ()
	table.insert(modalListeners, listener)
	return function()
		local index = table.find(modalListeners, listener)
		if index ~= nil then
			table.remove(modalListeners, index)
		end
	end
end

function SettingsController.onEffectiveChanged(listener: EffectiveListener): () -> ()
	table.insert(effectiveListeners, listener)
	task.spawn(listener, SettingsController.getEffective())
	return function()
		local index = table.find(effectiveListeners, listener)
		if index ~= nil then
			table.remove(effectiveListeners, index)
		end
	end
end

function SettingsController.onStatusChanged(listener: StatusListener): () -> ()
	table.insert(statusListeners, listener)
	task.spawn(listener, SettingsController.getStatus())
	return function()
		local index = table.find(statusListeners, listener)
		if index ~= nil then
			table.remove(statusListeners, index)
		end
	end
end

function SettingsController.previewVolume(key: string, volume: number)
	if SettingsSync.preview(state, key, volume) then
		notify()
	end
end

function SettingsController.commitVolumes()
	deliver(SettingsSync.flush(state, os.clock()))
end

function SettingsController.setVolume(key: string, volume: number, immediate: boolean?)
	if SettingsSync.edit(state, key, volume, os.clock(), immediate == true) then
		pump()
	end
end

function SettingsController.setBoolean(key: string, value: boolean)
	if SettingsSync.edit(state, key, value, os.clock(), false) then
		pump()
	end
end

function SettingsController.restoreDefaults()
	if SettingsSync.restoreDefaults(state, os.clock()) then
		pump()
	end
end

function SettingsController.retry()
	deliver(SettingsSync.retry(state, os.clock()))
end

function SettingsController.flushForTeleport(): boolean
	if not SettingsSync.isLoaded(state) then
		return not SettingsSync.hasUnacked(state)
	end

	deliver(SettingsSync.flush(state, os.clock()))
	local deadline = os.clock() + 20
	while SettingsSync.hasUnacked(state) do
		if SettingsSync.status(state) == "failed" or os.clock() >= deadline then
			return false
		end
		task.wait(0.05)
	end
	return SettingsSync.status(state) ~= "failed"
end

function SettingsController.destroy()
	if not initialized then
		return
	end
	initialized = false
	SettingsController.setModalOpen(false)
	if timer ~= nil then
		task.cancel(timer)
		timer = nil
	end
	if playerDataDisconnect ~= nil then
		playerDataDisconnect()
		playerDataDisconnect = nil
	end
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
	updateRemote = nil
	state = SettingsSync.create(PlayerDataSchema.defaultSettings())
	lastEffective = SettingsRules.copySettings(state.confirmed)
	lastStatus = "loading"
end

function SettingsController.init()
	if initialized then
		return
	end
	initialized = true

	playerDataDisconnect = PlayerDataController.onChanged(function(data)
		SettingsSync.onSync(state, data.Settings, PlayerDataController.getSyncRevision())
		notify()
	end)

	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 30)
		if not initialized or folder == nil then
			return
		end
		local update = folder:WaitForChild(UPDATE_REMOTE_NAME, 30)
		local ack = folder:WaitForChild(ACK_REMOTE_NAME, 30)
		if not initialized or update == nil or not update:IsA("RemoteEvent") or ack == nil or not ack:IsA("RemoteEvent") then
			warn("[SettingsController] SettingsRemotes 를 찾지 못했습니다.")
			return
		end
		updateRemote = update
		table.insert(connections, ack.OnClientEvent:Connect(function(payload: any)
			SettingsSync.onAck(state, payload, os.clock())
			pump()
		end))
		pump()
	end)
end

return SettingsController
