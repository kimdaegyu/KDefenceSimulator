--!strict
--[[
	AuraUIController (Client)
	역할: Aura Frame UI 를 PlayerData 와 동기화합니다.
	      MainDeckScreenGui.Aura (Lobby), HudGui.Right.Aura (Game) 등 동일 구조 UI 를 공통 처리합니다.
	      로비 하단 오오라 버튼 우상단 배지는 공용 파워업이 가능할 때만 1 을 보여 줍니다.
]]

local Players = game:GetService("Players")

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Controllers = ReplicatedStorage:WaitForChild("Controllers")
local Util = Shared:WaitForChild("Util")

local PlayerDataSchema = require(Shared:WaitForChild("PlayerDataSchema"))
local PlayerDataController = require(Controllers:WaitForChild("PlayerDataController"))
local GuiController = require(Controllers:WaitForChild("GuiController"))
local AuraPowerUtil = require(Util:WaitForChild("AuraPowerUtil"))
local AuraUIUtil = require(Util:WaitForChild("AuraUIUtil"))
local NoticeBadgeUtil = require(Util:WaitForChild("NoticeBadgeUtil"))

export type PlayerData = PlayerDataSchema.PlayerData

type AuraBinding = {
	screenGuiName: string,
	contextName: string,
	markMainDeckReady: boolean,
	ancestorNames: { string }?,
}

type BoundAuraUI = {
	ContextName: string,
	ScreenName: string,
	Refs: AuraUIUtil.AuraUIRefs,
	Badge: NoticeBadgeUtil.BadgeRefs?,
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

local LOBBY_AURA_SCREEN = "MainDeckScreenGui"

local AuraUIController = {}

local boundUIs: { BoundAuraUI } = {}
local isInitialized = false
local isPlayerDataBound = false
local lobbyBindStarted = false
local disconnectChanged: (() -> ())? = nil

-- 오오라 파워는 종류와 상관없이 Account.AuraPower 하나입니다.
-- 팝업에서 미리 고른 종류는 보지 않고, 서버가 확정한 파워·조각·골드만 봅니다.
local function auraNoticeCount(data: PlayerData): number
	if AuraPowerUtil.canPowerUp(data.Account.AuraPower, data.Items.AuraShard, data.Items.Gold) then
		return 1
	end
	return 0
end

local function applyPlayerData(data: PlayerData)
	for _, bound in boundUIs do
		if bound.Refs.Frame.Parent == nil then
			continue
		end
		local account = data.Account
		AuraUIUtil.apply(bound.Refs, account.AuraType, account.AuraPower, bound.ContextName)
		local badge = bound.Badge
		if badge ~= nil and badge.Frame.Parent ~= nil then
			NoticeBadgeUtil.apply(badge, auraNoticeCount(data))
		end
	end
end

local function disconnectPlayerData()
	if disconnectChanged ~= nil then
		disconnectChanged()
		disconnectChanged = nil
	end
	isPlayerDataBound = false
end

local function removeBound(bound: BoundAuraUI)
	local index = table.find(boundUIs, bound)
	if index ~= nil then
		table.remove(boundUIs, index)
	end
	if bound.ScreenName == LOBBY_AURA_SCREEN then
		lobbyBindStarted = false
	end
	if #boundUIs == 0 then
		disconnectPlayerData()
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

	local badge: NoticeBadgeUtil.BadgeRefs? = nil
	if binding.screenGuiName == LOBBY_AURA_SCREEN then
		badge = NoticeBadgeUtil.create(refs.Button)
	end

	local bound: BoundAuraUI = {
		ContextName = binding.contextName,
		ScreenName = binding.screenGuiName,
		Refs = refs,
		Badge = badge,
	}
	table.insert(boundUIs, bound)

	local screen = refs.Button:FindFirstAncestorOfClass("ScreenGui")
	if screen ~= nil then
		screen.Destroying:Connect(function()
			removeBound(bound)
		end)
	end

	if binding.markMainDeckReady then
		GuiController.markMainDeckSectionReady("AuraUI")
		refs.Button.Activated:Connect(function()
			GuiController.showAura()
		end)
	end

	local loaded = PlayerDataController.get()
	if loaded ~= nil then
		applyPlayerData(loaded)
	end

	return true
end

local function ensurePlayerDataBinding()
	if isPlayerDataBound or #boundUIs == 0 then
		return
	end

	isPlayerDataBound = true
	disconnectChanged = PlayerDataController.onChanged(function(data)
		applyPlayerData(data)
	end)

	if PlayerDataController.get() == nil then
		task.spawn(function()
			local data = PlayerDataController.waitFor()
			if data == nil then
				warn("[AuraUIController] PlayerData 로드를 기다리지 못했습니다.")
			end
		end)
	end
end

function AuraUIController.init()
	if isInitialized then
		return
	end

	isInitialized = true

	task.spawn(function()
		local player = Players.LocalPlayer
		if player == nil then
			return
		end

		local playerGui = player:WaitForChild("PlayerGui")
		if not playerGui:IsA("PlayerGui") then
			return
		end

		local function bindListed(binding: AuraBinding)
			if binding.screenGuiName == LOBBY_AURA_SCREEN then
				if lobbyBindStarted then
					return
				end
				for _, bound in boundUIs do
					if bound.ScreenName == LOBBY_AURA_SCREEN and bound.Refs.Frame.Parent ~= nil then
						return
					end
				end
				lobbyBindStarted = true
			end

			local boundOk = bindAuraUI(playerGui, binding)
			if binding.screenGuiName == LOBBY_AURA_SCREEN and not boundOk then
				lobbyBindStarted = false
			end
			if boundOk then
				ensurePlayerDataBinding()
			end
		end

		for _, binding in BINDINGS do
			task.spawn(function()
				bindListed(binding)
			end)
		end

		playerGui.ChildAdded:Connect(function(child)
			if child.Name ~= LOBBY_AURA_SCREEN then
				return
			end
			for _, binding in BINDINGS do
				if binding.screenGuiName == LOBBY_AURA_SCREEN then
					bindListed(binding)
					return
				end
			end
		end)
	end)
end

return AuraUIController
