--!strict
--[[
	AuraSwitchUIController (Client)
	역할: HudGui.Right.Aura 버튼으로 AuraList 를 열고, 오오라 타입을 교체합니다.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Util = Shared:WaitForChild("Util")

local Enums = require(Shared:WaitForChild("Enums"))
local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local AuraUIUtil = require(Util:WaitForChild("AuraUIUtil"))
local AuraPowerUtil = require(Util:WaitForChild("AuraPowerUtil"))

export type PlayerData = PlayerDataSchema.PlayerData
export type AuraType = Enums.AuraType

type AuraOptionRefs = {
	Button: ImageButton,
	AuraType: AuraType,
}

local CONTEXT_NAME = "AuraSwitchUIController/HudGui"
local SCREEN_GUI_NAME = "HudGui"
local RIGHT_FRAME_NAME = "Right"
local AURA_FRAME_NAME = "Aura"
local AURA_LIST_FRAME_NAME = "AuraList"
local AURAS_CONTAINER_NAME = "Auras"

local REMOTE_FOLDER_NAME = "AuraRemotes"
local SET_AURA_TYPE_REMOTE_NAME = "SetAuraType"

local AURA_OPTION_TYPES: { AuraType } = {
	Enums.AuraType.HealthRegen,
	Enums.AuraType.DamageReduction,
	Enums.AuraType.AttackBonus,
	Enums.AuraType.AttackSpeedBonus,
}

local AuraSwitchUIController = {}

local auraOpenButton: ImageButton? = nil
local auraListFrame: Frame? = nil
local auraOptions: { AuraOptionRefs } = {}
local setAuraTypeRemote: RemoteEvent? = nil
local dismissConnection: RBXScriptConnection? = nil
local isListOpen = false
local isInitialized = false
local isPlayerDataBound = false
local currentAuraPower = 0

local function getInputPosition(input: InputObject): Vector2
	if input.UserInputType == Enum.UserInputType.Touch then
		return Vector2.new(input.Position.X, input.Position.Y)
	end

	return UserInputService:GetMouseLocation()
end

local function isPointerInput(input: InputObject): boolean
	return input.UserInputType == Enum.UserInputType.MouseButton1
		or input.UserInputType == Enum.UserInputType.Touch
end

local function isPointerOverProtectedArea(position: Vector2): boolean
	local player = Players.LocalPlayer
	if player == nil then
		return false
	end

	local playerGui = player:FindFirstChild("PlayerGui")
	if playerGui == nil then
		return false
	end

	local openButton = auraOpenButton
	for _, guiObject in playerGui:GetGuiObjectsAtPosition(position.X, position.Y) do
		if openButton ~= nil and (guiObject == openButton or guiObject:IsDescendantOf(openButton)) then
			return true
		end

		for _, option in auraOptions do
			if guiObject == option.Button or guiObject:IsDescendantOf(option.Button) then
				return true
			end
		end
	end

	return false
end

local function disconnectDismissListener()
	if dismissConnection ~= nil then
		dismissConnection:Disconnect()
		dismissConnection = nil
	end
end

local function setAuraListVisible(visible: boolean)
	local listFrame = auraListFrame
	if listFrame == nil then
		return
	end

	isListOpen = visible
	listFrame.Visible = visible

	if visible then
		disconnectDismissListener()
		dismissConnection = UserInputService.InputBegan:Connect(function(input: InputObject, _gameProcessed: boolean)
			if not isListOpen or not isPointerInput(input) then
				return
			end

			local position = getInputPosition(input)
			if isPointerOverProtectedArea(position) then
				return
			end

			setAuraListVisible(false)
		end)
	else
		disconnectDismissListener()
	end
end

local function refreshAuraOptions()
	for _, option in auraOptions do
		local available = AuraPowerUtil.isAuraTypeAvailable(currentAuraPower, option.AuraType)
		AuraUIUtil.applyListOption(option.Button, option.AuraType, available, CONTEXT_NAME)
	end
end

local function applyPlayerData(data: PlayerData)
	currentAuraPower = data.Account.AuraPower
	refreshAuraOptions()
end

local function requestAuraType(auraType: AuraType)
	local remote = setAuraTypeRemote
	if remote == nil then
		warn(`[{CONTEXT_NAME}] {SET_AURA_TYPE_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
		return
	end

	remote:FireServer(auraType)
end

local function onAuraOptionActivated(option: AuraOptionRefs)
	setAuraListVisible(false)

	if not AuraPowerUtil.isAuraTypeAvailable(currentAuraPower, option.AuraType) then
		return
	end

	requestAuraType(option.AuraType)
end

local function onAuraOpenActivated()
	if isListOpen then
		return
	end
	local settingsModule = Controllers:FindFirstChild("SettingsController")
	if settingsModule ~= nil and settingsModule:IsA("ModuleScript") and require(settingsModule).isModalOpen() then
		return
	end

	setAuraListVisible(true)
	refreshAuraOptions()
end

local function resolveAuraOptions(aurasContainer: Instance): { AuraOptionRefs }
	local resolved: { AuraOptionRefs } = {}

	for _, auraType in AURA_OPTION_TYPES do
		local button = aurasContainer:FindFirstChild(auraType)
		if button == nil or not button:IsA("ImageButton") then
			warn(`[{CONTEXT_NAME}] Auras.{auraType}(ImageButton) 을 찾지 못했습니다.`)
			return {}
		end

		table.insert(resolved, {
			Button = button,
			AuraType = auraType :: AuraType,
		})
	end

	return resolved
end

local function bindHudAuraSwitch(playerGui: PlayerGui): boolean
	local screenGui = playerGui:FindFirstChild(SCREEN_GUI_NAME)
	if screenGui == nil then
		screenGui = playerGui:WaitForChild(SCREEN_GUI_NAME, 30)
	end
	if screenGui == nil then
		return false
	end

	local rightFrame = screenGui:FindFirstChild(RIGHT_FRAME_NAME)
	if rightFrame == nil then
		warn(`[{CONTEXT_NAME}] {SCREEN_GUI_NAME}.{RIGHT_FRAME_NAME} Frame 을 찾지 못했습니다.`)
		return false
	end

	local auraFrame = rightFrame:FindFirstChild(AURA_FRAME_NAME)
	if auraFrame == nil or not auraFrame:IsA("Frame") then
		warn(`[{CONTEXT_NAME}] {RIGHT_FRAME_NAME}.{AURA_FRAME_NAME} Frame 을 찾지 못했습니다.`)
		return false
	end

	local openButton = auraFrame:FindFirstChildOfClass("ImageButton")
	if openButton == nil then
		warn(`[{CONTEXT_NAME}] {AURA_FRAME_NAME} ImageButton 을 찾지 못했습니다.`)
		return false
	end

	local listFrame = rightFrame:FindFirstChild(AURA_LIST_FRAME_NAME)
	if listFrame == nil or not listFrame:IsA("Frame") then
		warn(`[{CONTEXT_NAME}] {RIGHT_FRAME_NAME}.{AURA_LIST_FRAME_NAME} Frame 을 찾지 못했습니다.`)
		return false
	end

	local aurasContainer = listFrame:FindFirstChild(AURAS_CONTAINER_NAME)
	if aurasContainer == nil then
		warn(`[{CONTEXT_NAME}] {AURA_LIST_FRAME_NAME}.{AURAS_CONTAINER_NAME} Frame 을 찾지 못했습니다.`)
		return false
	end

	local resolvedOptions = resolveAuraOptions(aurasContainer)
	if #resolvedOptions == 0 then
		return false
	end

	auraOpenButton = openButton
	auraListFrame = listFrame
	auraOptions = resolvedOptions

	listFrame.Visible = false

	openButton.Activated:Connect(onAuraOpenActivated)
	for _, option in auraOptions do
		option.Button.Activated:Connect(function()
			onAuraOptionActivated(option)
		end)
	end

	return true
end

local function ensureRemote()
	if setAuraTypeRemote ~= nil then
		return
	end

	local remotesFolder = ReplicatedStorage:WaitForChild(REMOTE_FOLDER_NAME, 30)
	if remotesFolder == nil then
		warn(`[{CONTEXT_NAME}] {REMOTE_FOLDER_NAME} Folder 를 찾지 못했습니다.`)
		return
	end

	local remote = remotesFolder:WaitForChild(SET_AURA_TYPE_REMOTE_NAME, 30)
	if remote == nil or not remote:IsA("RemoteEvent") then
		warn(`[{CONTEXT_NAME}] {SET_AURA_TYPE_REMOTE_NAME} RemoteEvent 를 찾지 못했습니다.`)
		return
	end

	setAuraTypeRemote = remote
end

local function ensurePlayerDataBinding()
	if isPlayerDataBound then
		return
	end

	isPlayerDataBound = true

	local data = PlayerDataController.waitFor()
	if data == nil then
		warn(`[{CONTEXT_NAME}] PlayerData 로드를 기다리지 못했습니다.`)
		return
	end

	applyPlayerData(data)
	PlayerDataController.onChanged(applyPlayerData)
end

function AuraSwitchUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end

		ensureRemote()

		local playerGui = player:WaitForChild("PlayerGui")
		if not bindHudAuraSwitch(playerGui) then
			return
		end

		ensurePlayerDataBinding()
	end)
end

return AuraSwitchUIController
