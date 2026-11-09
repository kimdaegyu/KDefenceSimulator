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
local translatorLocales: { [Player]: string } = {}
local englishTranslator: Translator? = nil
local localTable: LocalizationTable? = nil
local localEntries: { [string]: any } = {}
local localTranslators: { [string]: Translator } = {}

local function playerLocale(player: Player?): string
	return if player then string.lower((string.gsub(player.LocaleId, "_", "-"))) else "en-us"
end

local function cachedPlayerTranslator(player: Player): Translator?
	if translatorLocales[player] ~= playerLocale(player) then
		translatorCache[player] = nil
		translatorLocales[player] = nil
	end
	return translatorCache[player]
end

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
	local cached = cachedPlayerTranslator(player)
	if cached then
		return cached
	end

	local locale = playerLocale(player)
	local ok, translator = pcall(function()
		return LocalizationService:GetTranslatorForPlayerAsync(player)
	end)

	if not ok or translator == nil then
		warn(`[Localization] Failed to get translator for {player.Name}: {translator}`)
		return nil
	end

	if playerLocale(player) ~= locale then
		return nil
	end
	translatorCache[player] = translator
	translatorLocales[player] = locale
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

-- The Rojo CSV is the authoritative manual translation table. Only fall back
-- to Roblox's cloud translator when this key has no local value for the locale.
local function readLocal(key: string, locale: string, args: { [string]: string }?): string?
	local candidate = LocalizationService:FindFirstChild("KDefenceSimulator")
	if candidate == nil or not candidate:IsA("LocalizationTable") then
		return nil
	end
	if localTable ~= candidate then
		local ok, entries = pcall(function()
			return candidate:GetEntries()
		end)
		if not ok then
			return nil
		end
		localTable = candidate
		localEntries = {}
		localTranslators = {}
		for _, entry in entries do
			if typeof(entry.Key) == "string" then
				localEntries[entry.Key] = entry
			end
		end
	end
	local entry = localEntries[key]
	if entry == nil then
		return nil
	end
	local language = string.match(locale, "^[^-]+") or locale
	local values = entry.Values or {}
	local targetLocale: string
	if typeof(values[locale]) == "string" and values[locale] ~= "" then
		targetLocale = locale
	elseif typeof(values[language]) == "string" and values[language] ~= "" then
		-- ja-jp -> ja, id-id -> id, vi-vn -> vi, th-th -> th,
		-- hi-in -> hi, es-es/es-mx -> es, ko-kr -> ko.
		targetLocale = language
	elseif language == "en" and typeof(entry.Source) == "string" and entry.Source ~= "" then
		targetLocale = candidate.SourceLocaleId
	else
		return nil
	end
	local translator = localTranslators[targetLocale]
	if translator == nil then
		local ok, result = pcall(function()
			return candidate:GetTranslator(targetLocale)
		end)
		if not ok then
			return nil
		end
		translator = result :: Translator
		localTranslators[targetLocale] = translator
	end
	return formatByTranslator(translator, key, args)
end

local function readCached(key: string, player: Player?, args: { [string]: string }?): string?
	local manualText = readLocal(key, playerLocale(player), args)
	if manualText ~= nil then
		return manualText
	end
	if player ~= nil then
		local translator = cachedPlayerTranslator(player)
		if translator ~= nil then
			local text = formatByTranslator(translator, key, args)
			if text ~= nil then
				return text
			end
		end
	end

	local sourceText = readLocal(key, "en-us", args)
	if sourceText ~= nil then
		return sourceText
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
		translatorLocales[targetPlayer] = nil
	end
end

function Localization.getTextAsync(key: string, player: Player?, args: TextArgs?): string
	local normalized = normalizeArgs(args)
	local targetPlayer = resolvePlayer(player)
	local manualText = readLocal(key, playerLocale(targetPlayer), normalized)
	if manualText ~= nil then
		return manualText
	end

	if targetPlayer ~= nil then
		local translator = fetchTranslator(targetPlayer)
		if translator ~= nil then
			local text = formatByTranslator(translator, key, normalized)
			if text ~= nil then
				return text
			end
		end
	end

	local sourceText = readLocal(key, "en-us", normalized)
	if sourceText ~= nil then
		return sourceText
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

Players.PlayerRemoving:Connect(function(player: Player)
	translatorCache[player] = nil
	translatorLocales[player] = nil
end)

return Localization
