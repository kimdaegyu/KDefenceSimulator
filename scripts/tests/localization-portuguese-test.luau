-- Supplied by test-localization.ps1 from the actual upload CSV.
for _, server in { false, true } do
	isServer = server
	activeTable = makeTable(nil, portugueseEntries)
	local module = loadLocalization()
	local player = { LocaleId = "pt-br", Name = "BrazilTester" }
	players.LocalPlayer = player
	cloudCalls = 0
	failCloud = true
	for _, locale in { "pt-br", "PT_BR", "pt", "pt-pt" } do
		player.LocaleId = locale
		for _, entry in portugueseEntries do
			local args = {}
			local expected = string.gsub(entry.Values.pt, "{([^{}]+)}", function(name)
				args[name] = "7"
				return "7"
			end)
			assert(module.getText(entry.Key, player, args) == expected, entry.Key .. " sync / " .. locale)
			assert(module.getTextAsync(entry.Key, player, args) == expected, entry.Key .. " async / " .. locale)
			if not server then
				assert(module.getText(entry.Key, nil, args) == expected, entry.Key .. " LocalPlayer")
			end
		end
	end
	assert(cloudCalls == 0, "Portuguese CSV lookups must not call cloud translation")
	player.LocaleId = "pt-br"
	assert(module.getText("UI.Options.Title", player) == "Configurações", "Portuguese accents")
	assert(module.getText("UI.Pass.Title", player) == "Your Pass", "Pass brand")
	-- Exact locale values must still override the shared pt fallback if added later.
	activeTable = makeTable(nil, {
		{ Key = "Regional.Text", Source = "Source", Values = { pt = "Português", ["pt-br"] = "Brasil" } },
	})
	assert(module.getText("Regional.Text", player) == "Brasil", "Exact pt-br override")
	player.LocaleId = "pt-pt"
	assert(module.getText("Regional.Text", player) == "Português", "Shared pt fallback")
	failCloud = false
end
print(`PASS: all {#portugueseEntries} real Portuguese entries; 4 locale forms; sync/async; client/server; offline; placeholders; exact-locale priority`)
