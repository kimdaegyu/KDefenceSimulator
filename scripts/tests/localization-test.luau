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
