local function equal(actual, expected, label)
	assert(actual == expected, `{label}: expected {tostring(expected)}, got {tostring(actual)}`)
end

for _, server in { false, true } do
	isServer = server
	local module = loadLocalization()
	local player = { LocaleId = "ja-jp", Name = "Tester" }
	players.LocalPlayer = player
	local cases = {
		["ko-kr"] = "ko", ["ja-jp"] = "ja", ["id-id"] = "id",
		["vi-vn"] = "vi", ["th-th"] = "th", ["hi-in"] = "hi",
		["es-es"] = "es", ["es-mx"] = "es", ["es-ar"] = "es",
		["JA_JP"] = "ja", ["ja"] = "ja",
		["pt-br"] = "pt", ["PT_BR"] = "pt", ["pt"] = "pt", ["pt-pt"] = "pt",
	}
	for locale, language in cases do
		player.LocaleId = locale
		equal(module.getText("Sample.Text", player, { count = 7 }), language .. " 7", locale)
		equal(module.getTextAsync("Sample.Text", player, { count = 9 }), language .. " 9", locale .. " async")
	end
	equal(cloudCalls, 0, "manual values must not require cloud")
	player.LocaleId = "en-gb"
	equal(module.getText("Sample.Text", player, { count = 3 }), "Source 3", "English source")
	player.LocaleId = "ja-jp"
	equal(module.getTextAsync("Sample.Partial", player), "manual-ja", "partial manual")
	player.LocaleId = "vi-vn"
	equal(module.getTextAsync("Sample.Partial", player), "cloud-vi-vn", "empty manual uses cloud")
	player.LocaleId = "fr-fr"
	equal(module.getTextAsync("Sample.Text", player, { count = 1 }), "cloud-fr-fr", "unsupported language uses cloud")
	equal(module.getText("Sample.Text", player), "cloud-fr-fr", "cached cloud")
	player.LocaleId = "de-de"
	equal(module.getText("Sample.Text", player, { count = 2 }), "Source 2", "old language cache rejected")
	equal(module.getTextAsync("Sample.Text", player), "cloud-de-de", "new language fetched")
	module.invalidate(player)
	equal(module.getText("Sample.Text", player, { count = 4 }), "Source 4", "invalidate clears cloud")
	failCloud = true
	player.LocaleId = "ja-jp"
	equal(module.getTextAsync("Sample.Text", player, { count = 8 }), "ja 8", "manual works offline")
	player.LocaleId = "pt-br"
	equal(module.getTextAsync("Sample.Text", player, { count = 8 }), "pt 8", "Brazilian Portuguese works offline")
	player.LocaleId = "fr-fr"
	equal(module.getTextAsync("Sample.Text", player, { count = 5 }), "Source 5", "cloud error falls back to source")
	failCloud = false
	equal(module.getTextAsync("Unknown.Key", player), "Unknown.Key", "unknown key fallback")
	player.LocaleId = "ja-jp"
	if not server then
		equal(module.getText("Sample.Text", nil, { count = 6 }), "ja 6", "client resolves LocalPlayer")
	else
		equal(module.getText("Sample.Text", nil, { count = 6 }), "Source 6", "server without player uses source")
	end
	-- Replacing a table must also invalidate its translators and entry index.
	local replacement = makeTable("updated")
	activeTable = replacement
	equal(module.getText("Sample.Text", player, { count = 1 }), "updated-ja 1", "table replacement")
	activeTable = nil
	module.invalidate(player)
	equal(module.getText("Sample.Text", player), "Sample.Text", "absent table does not crash")
	activeTable = makeTable(nil)
	equal(module.getText("Sample.Text", player, { count = 2 }), "ja 2", "late table becomes available")
	player.LocaleId = "fr-fr"
	module.getTextAsync("Sample.Text", player)
	for _, callback in removingCallbacks do callback(player) end
	equal(module.getText("Sample.Text", player, { count = 3 }), "Source 3", "player cache cleaned up")
	cloudCalls = 0
end
print("PASS: local languages, locale variants, parameters, cloud fallback, language changes, offline fallback, table lifecycle, client/server cleanup")

do
	local previousTranslator = service.GetTranslatorForPlayerAsync
	isServer = false
	local module = loadLocalization()
	local localeHandlers = {}
	local translator = {
		LocaleId = "ja-jp",
		FormatByKey = function()
			return "cloud"
		end,
		GetPropertyChangedSignal = function(_, name)
			assert(name == "LocaleId")
			return {
				Connect = function(_, fn)
					table.insert(localeHandlers, fn)
					return {
						Disconnect = function()
							local index = table.find(localeHandlers, fn)
							if index ~= nil then
								table.remove(localeHandlers, index)
							end
						end,
					}
				end,
			}
		end,
	}
	service.GetTranslatorForPlayerAsync = function(_, player)
		cloudCalls += 1
		return translator
	end
	local player = { LocaleId = "es-es", Name = "ExperienceLanguage" }
	players.LocalPlayer = player
	module.preloadAsync(player)
	assert(module.currentLocale(player) == "ja-jp", "experience language overrides the account locale")
	assert(module.getText("Sample.Text", player, { count = 2 }) == "ja 2", "visible text follows the translator")
	local changes = 0
	local disconnect = module.onChanged(function()
		changes += 1
	end)
	local label = {
		Text = "",
		AutoLocalize = true,
		Parent = {},
		Destroying = { Connect = function() return { Disconnect = function() end } end },
	}
	module.bind(label, "Sample.Text", { count = 4 })
	assert(label.Text == "ja 4", "bound text uses the current experience language")
	assert(label.AutoLocalize == false, "bound text is not translated twice")
	translator.LocaleId = "pt-br"
	localeHandlers[1]()
	assert(module.getText("Sample.Text", player, { count = 1 }) == "pt 1", "portuguese experience language")
	assert(label.Text == "pt 4", "bound text updates when the translator locale changes")
	translator.LocaleId = "en-us"
	localeHandlers[1]()
	assert(module.getText("Sample.Text", player, { count = 3 }) == "Source 3", "english experience language")
	translator.LocaleId = "ko-kr"
	localeHandlers[1]()
	assert(module.getText("Sample.Text", nil, { count = 5 }) == "ko 5", "korean experience language")
	local seen = changes
	translator.LocaleId = "ko-kr"
	localeHandlers[1]()
	assert(changes == seen, "the same locale does not refresh again")
	disconnect()
	translator.LocaleId = "ja-jp"
	localeHandlers[1]()
	assert(changes == seen, "a disconnected refresh is not called")
	assert(#localeHandlers == 1, "replacing the translator does not stack locale connections")
	service.GetTranslatorForPlayerAsync = previousTranslator
end
print("PASS: experience language overrides account locale and refreshes bound text once")
