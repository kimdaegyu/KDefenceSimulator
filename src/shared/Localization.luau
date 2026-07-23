--!strict
--[[
	Localization
	역할: Roblox LocalizationService + LocalizationTable 키를 통해
	      플레이어 언어에 맞는 문자열을 조회하는 공유 유틸리티.

	사용 예:
	  local text = Localization.getText(LocalizationKeys.Tower.Basic.Name, player)
	  local text = Localization.getTextAsync(LocalizationKeys.UI.HUD.Gold) -- 클라이언트
]]

local LocalizationService = game:GetService("LocalizationService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Localization = {}

local IS_SERVER = RunService:IsServer()
local translatorCache: { [Player]: Translator } = {}

local function resolvePlayer(player: Player?): Player?
	if player then
		return player
	end

	if not IS_SERVER then
		return Players.LocalPlayer
	end

	return nil
end

local function fetchTranslator(player: Player): Translator?
	local cached = translatorCache[player]
	if cached then
		return cached
	end

	local ok, translator = pcall(function()
		return LocalizationService:GetTranslatorForPlayerAsync(player)
	end)

	if not ok or translator == nil then
		warn(`[Localization] Failed to get translator for {player.Name}: {translator}`)
		return nil
	end

	translatorCache[player] = translator
	return translator
end

function Localization.preloadAsync(player: Player?): ()
	local targetPlayer = resolvePlayer(player)
	if targetPlayer == nil then
		return
	end

	fetchTranslator(targetPlayer)
end

function Localization.clearCache(player: Player?)
	if player then
		translatorCache[player] = nil
		return
	end

	table.clear(translatorCache)
end

function Localization.getTextAsync(key: string, player: Player?): string
	local targetPlayer = resolvePlayer(player)

	if targetPlayer then
		local translator = fetchTranslator(targetPlayer)
		if translator then
			local ok, text = pcall(function()
				return translator:FormatByKey(key)
			end)

			if ok and text ~= nil and text ~= "" then
				return text
			end
		end
	end

	if IS_SERVER then
		local ok, text = pcall(function()
			local translator = LocalizationService:GetTranslatorForLocaleAsync("en-us")
			return translator:FormatByKey(key)
		end)

		if ok and text ~= nil and text ~= "" then
			return text
		end
	end

	warn(`[Localization] Missing translation for key: {key}`)
	return key
end

function Localization.getText(key: string, player: Player?): string
	local targetPlayer = resolvePlayer(player)

	if targetPlayer and translatorCache[targetPlayer] then
		local translator = translatorCache[targetPlayer]
		local ok, text = pcall(function()
			return translator:FormatByKey(key)
		end)

		if ok and text ~= nil and text ~= "" then
			return text
		end
	end

	return key
end

if not IS_SERVER then
	Players.PlayerRemoving:Connect(function(player: Player)
		translatorCache[player] = nil
	end)
end

return Localization
