--!strict
--[[
	Localization
	역할: LocalizationTable 키를 통해 플레이어 언어에 맞는 문자열을 조회합니다.
]]

local LocalizationService = game:GetService("LocalizationService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Localization = {}

export type TextArgs = { [string]: string | number }

local IS_SERVER = RunService:IsServer()
local translatorCache: { [Player]: Translator } = {}
local englishTranslator: Translator? = nil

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

local function fetchEnglishTranslator(): Translator?
	if englishTranslator ~= nil then
		return englishTranslator
	end

	local ok, translator = pcall(function()
		return LocalizationService:GetTranslatorForLocaleAsync("en-us")
	end)
	if not ok or translator == nil then
		return nil
	end

	englishTranslator = translator
	return translator
end

local function normalizeArgs(args: TextArgs?): { [string]: string }?
	if args == nil then
		return nil
	end

	local normalized: { [string]: string } = {}
	for name, value in args do
		normalized[name] = tostring(value)
	end
	return normalized
end

local function formatByTranslator(translator: Translator, key: string, args: { [string]: string }?): string?
	local ok, text = pcall(function()
		if args ~= nil then
			return translator:FormatByKey(key, args)
		end
		return translator:FormatByKey(key)
	end)
	if not ok or typeof(text) ~= "string" or text == "" then
		return nil
	end
	if args ~= nil and string.find(text, "{", 1, true) ~= nil then
		return nil
	end
	return text
end

local function readCached(key: string, player: Player?, args: { [string]: string }?): string?
	if player ~= nil then
		local translator = translatorCache[player]
		if translator ~= nil then
			local text = formatByTranslator(translator, key, args)
			if text ~= nil then
				return text
			end
		end
	end

	if englishTranslator ~= nil then
		return formatByTranslator(englishTranslator, key, args)
	end

	return nil
end

function Localization.preloadAsync(player: Player?): ()
	local targetPlayer = resolvePlayer(player)
	if targetPlayer ~= nil then
		fetchTranslator(targetPlayer)
	end
	fetchEnglishTranslator()
end

-- 언어가 바뀌면 다음 조회가 새 Translator 를 받게 합니다.
function Localization.invalidate(player: Player?)
	local targetPlayer = resolvePlayer(player)
	if targetPlayer ~= nil then
		translatorCache[targetPlayer] = nil
	end
end

function Localization.getTextAsync(key: string, player: Player?, args: TextArgs?): string
	local normalized = normalizeArgs(args)
	local targetPlayer = resolvePlayer(player)

	if targetPlayer ~= nil then
		local translator = fetchTranslator(targetPlayer)
		if translator ~= nil then
			local text = formatByTranslator(translator, key, normalized)
			if text ~= nil then
				return text
			end
		end
	end

	local english = fetchEnglishTranslator()
	if english ~= nil then
		local text = formatByTranslator(english, key, normalized)
		if text ~= nil then
			return text
		end
	end

	warn(`[Localization] Missing translation for key: {key}`)
	return key
end

function Localization.getText(key: string, player: Player?, args: TextArgs?): string
	local text = readCached(key, resolvePlayer(player), normalizeArgs(args))
	if text ~= nil then
		return text
	end

	return key
end

if not IS_SERVER then
	Players.PlayerRemoving:Connect(function(player: Player)
		translatorCache[player] = nil
	end)
end

return Localization
