--!strict
--[[
	AuraUIController (Client)
	역할: Aura Frame UI 를 PlayerData 와 동기화합니다.
	      MainDeckScreenGui.Aura (Lobby), HudGui.Right.Aura (Game) 등 동일 구조 UI 를 공통 처리합니다.
]]

local Players = game:GetService("Players")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Util = Shared:WaitForChild("Util")

local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local AuraUIUtil = require(Util:WaitForChild("AuraUIUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

type AuraBinding = {
	screenGuiName: string,
	contextName: string,
	markMainDeckReady: boolean,
	ancestorNames: { string }?,
}

type BoundAuraUI = {
	ContextName: string,
	Refs: AuraUIUtil.AuraUIRefs,
}

local BINDINGS: { AuraBinding } = {
	{
		screenGuiName = "MainDeckScreenGui",
		contextName = "AuraUIController/MainDeckScreenGui",
		markMainDeckReady = true,
	},
	{
		screenGuiName = "HudGui",
		contextName = "AuraUIController/HudGui",
		markMainDeckReady = false,
		ancestorNames = { "Right" },
	},
}

local AuraUIController = {}

local boundUIs: { BoundAuraUI } = {}
local isInitialized = false
local isPlayerDataBound = false

local function applyPlayerData(data: PlayerData)
	for _, bound in boundUIs do
		local account = data.Account
		AuraUIUtil.apply(bound.Refs, account.AuraType, account.AuraPower, bound.ContextName)
	end
end

local function bindAuraUI(playerGui: PlayerGui, binding: AuraBinding): boolean
	local screenGui = playerGui:FindFirstChild(binding.screenGuiName)
	if screenGui == nil then
		screenGui = playerGui:WaitForChild(binding.screenGuiName, 30)
	end
	if screenGui == nil then
		return false
	end

	local refs = AuraUIUtil.resolve(screenGui, binding.contextName, binding.ancestorNames)
	if refs == nil then
		return false
	end

	table.insert(boundUIs, {
		ContextName = binding.contextName,
		Refs = refs,
	})

	if binding.markMainDeckReady then
		GuiController.markMainDeckSectionReady("AuraUI")
		refs.Button.Activated:Connect(function()
			GuiController.showAura()
		end)
	end

	return true
end

local function ensurePlayerDataBinding()
	if isPlayerDataBound or #boundUIs == 0 then
		return
	end

	isPlayerDataBound = true

	local data = PlayerDataController.waitFor()
	if data == nil then
		warn("[AuraUIController] PlayerData 로드를 기다리지 못했습니다.")
		return
	end

	applyPlayerData(data)
	PlayerDataController.onChanged(applyPlayerData)
end

function AuraUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	for _, binding in BINDINGS do
		task.spawn(function()
			local player = Players.LocalPlayer
			if player == nil then
				return
			end

			local playerGui = player:WaitForChild("PlayerGui")
			bindAuraUI(playerGui, binding)
			ensurePlayerDataBinding()
		end)
	end
end

return AuraUIController
