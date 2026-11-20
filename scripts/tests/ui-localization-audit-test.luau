local failures = 0
local passed = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
		return
	end
	failures += 1
	print("FAIL " .. message)
end

local Audit = UILocalizationAudit

local function context(locale: string?, resolution: string?, viewport: { X: number, Y: number, W: number, H: number }?): any
	return {
		Place = "Lobby",
		Locale = locale or "pt-BR",
		Resolution = resolution or "1920x1080",
		Scenario = "hud",
		Viewport = viewport or { X = 0, Y = 0, W = 1920, H = 1080 },
	}
end

local function ofType(report, kind: string, severity: string?)
	local list = {}
	for _, finding in report.Findings do
		if finding.Type == kind and (severity == nil or finding.Severity == severity) then
			table.insert(list, finding)
		end
	end
	return list
end

check(Audit.layoutBudgets()[1].Width == 107, "legacy tower tier width stays recorded at 107 px")
check(Audit.layoutBudgets()[1].Height == 26, "tower tier design height stays 26 px")
check(Audit.displayLocale("pt-br") == "pt-BR", "portuguese player locale displays as pt-BR")
check(Audit.displayLocale("pt") == "pt-BR", "portuguese column displays as pt-BR")
check(Audit.languageCode("en-us") == "en", "english locales share the source column")

local languages = Audit.languagesOf({
	{ Key = "UI.Sample", Source = "Hello", Values = { ko = "안녕", fr = "Bonjour" } },
})
local joined = table.concat(languages, ",")
check(string.find(joined, "fr", 1, true) ~= nil, "a new language column is included without a code change")
check(string.find(joined, "en", 1, true) ~= nil, "english stays in the language list")

local tierKey = "UI.HUD.TowerTier"
local entries = {
	{
		Key = tierKey,
		Source = "Tower Tier",
		Values = {
			ko = "타워 티어",
			pt = "Categoria da torre",
			es = "Categoría de torre",
		},
	},
	{
		Key = "Area.Area3.Name",
		Source = "Citadel of Apathy",
		Values = { pt = "Cidadela da Apatia", ko = "무관심의 성채" },
	},
	{ Key = "UI.Gold", Source = "Gold", Values = { ko = "Gold", es = "Gold", pt = "Gold" } },
	{
		Key = "UI.Sentence",
		Source = "This is a long English sentence",
		Values = { ko = "This is a long English sentence", pt = "Esta frase foi traduzida" },
	},
	{ Key = "UI.Tier", Source = "Tier {tier}", Values = { pt = "Categoria", ko = "티어 {tier}" } },
	{ Key = "UI.Blank", Source = "Ready", Values = { pt = "   ", ko = "준비" } },
	{ Key = "UI.Blank", Source = "Ready", Values = { pt = "Pronto", ko = "준비" } },
}

local stringReport = Audit.scan({
	Context = context("pt-BR", "csv"),
	Entries = entries,
	IncludeLayout = false,
	Stats = { TranslationCount = 21 },
})

local towerLayoutError = false
for _, finding in stringReport.Findings do
	if finding.Key == tierKey and (finding.Type == "TEXT_OVERFLOW" or finding.Type == "UI_OVERLAP") and finding.Severity == "ERROR" then
		towerLayoutError = true
	end
end
check(not towerLayoutError, "split caption and badge fit the portuguese tower tier")

local englishTierError = false
for _, finding in stringReport.Findings do
	if finding.Key == tierKey and finding.Locale == "en-us" and finding.Severity == "ERROR" then
		englishTierError = true
	end
end
check(not englishTierError, "english tower tier copy is not a confirmed overflow error")

local stageLayoutError = false
for _, finding in stringReport.Findings do
	if finding.Key == "Area.Area3.Name" and (finding.Type == "TEXT_OVERFLOW" or finding.Type == "UI_OVERLAP") then
		stageLayoutError = true
	end
end
check(not stageLayoutError, "stage names are not given a false fixed-width collision")

local goldError = false
local suspect = false
for _, finding in stringReport.Findings do
	if finding.Key == "UI.Gold" and finding.Severity == "ERROR" then
		goldError = true
	end
	if finding.Key == "UI.Sentence" and finding.Locale == "ko-kr" and finding.Type == "UNTRANSLATED_SUSPECT" and finding.Severity == "INFO" then
		suspect = true
	end
end
check(not goldError, "a proper noun that matches the source is not an error")
check(suspect, "a long unchanged sentence is only info")
check(#ofType(stringReport, "PLACEHOLDER_MISMATCH", "ERROR") >= 1, "missing placeholders are errors")
check(#ofType(stringReport, "EMPTY_TRANSLATION", "ERROR") >= 1, "blank translations are errors")
check(#ofType(stringReport, "DUPLICATE_KEY", "ERROR") == 1, "duplicate keys are reported once")

local function label(path: string, name: string, text: string, x: number, y: number, w: number, h: number, boundsX: number, fits: boolean): any
	return {
		Path = path,
		Name = name,
		ClassName = "TextLabel",
		ParentPath = "PlayerGui.MainDeckScreenGui.MainDeckUI.ExpGaugeContainer",
		Text = text,
		Visible = true,
		AbsolutePosition = { X = x, Y = y },
		AbsoluteSize = { X = w, Y = h },
		TextBounds = { X = boundsX, Y = 20 },
		TextFits = fits,
		TextWrapped = false,
		TextScaled = false,
		TextTruncate = "None",
		TextSize = 20,
		TextXAlignment = "Center",
		TextYAlignment = "Center",
		AutomaticSize = "None",
		ClipsDescendants = false,
		SizeScaleX = 0,
		SizeOffsetX = w,
		UiScale = 1,
	}
end

local runtime = Audit.scan({
	Context = context("pt-BR", "1920x1080"),
	Nodes = {
		label("PlayerGui.MainDeckScreenGui.MainDeckUI.ExpGaugeContainer.LevelLabel", "LevelLabel", "Categoria da torre 10", 88, 800, 107, 26, 190, false),
		label("PlayerGui.MainDeckScreenGui.MainDeckUI.ExpGaugeContainer.ExpLabel", "ExpLabel", "0 / 1", 203, 800, 120, 22, 48, true),
	},
	IncludeStrings = false,
	Stats = { GuiCount = 2, TextCount = 2 },
})
local runtimeOverlap = ofType(runtime, "UI_OVERLAP", "ERROR")
local runtimeOverflow = ofType(runtime, "TEXT_OVERFLOW", "ERROR")
check(#runtimeOverflow == 1, "runtime text that does not fit is an overflow error")
check(#runtimeOverlap == 1, "runtime tower tier text overlaps the number badge")
check(runtimeOverlap[1].Path == "PlayerGui.MainDeckScreenGui.MainDeckUI.ExpGaugeContainer.LevelLabel", "runtime overlap points at the tier label")
check(runtime.Summary.ErrorCount >= 2, "runtime summary counts the tower tier errors")

local clean = Audit.scan({
	Context = context("en-us", "1920x1080"),
	Nodes = {
		{
			Path = "PlayerGui.Main.Panel",
			Name = "Panel",
			ClassName = "Frame",
			Role = "background",
			Text = "",
			Visible = true,
			AbsolutePosition = { X = 0, Y = 0 },
			AbsoluteSize = { X = 400, Y = 200 },
			BackgroundTransparency = 0,
		},
		label("PlayerGui.Main.Panel.Title", "Title", "Play", 20, 20, 120, 32, 48, true),
		{
			Path = "PlayerGui.Main.Panel.Title.Glow",
			Name = "Glow",
			ClassName = "ImageLabel",
			ParentPath = "PlayerGui.Main.Panel.Title",
			Role = "decor",
			Text = "",
			Visible = true,
			AbsolutePosition = { X = 20, Y = 20 },
			AbsoluteSize = { X = 120, Y = 32 },
		},
		{
			Path = "PlayerGui.Main.PlayButton",
			Name = "PlayButton",
			ClassName = "TextButton",
			Text = "Play",
			Visible = true,
			AbsolutePosition = { X = 20, Y = 80 },
			AbsoluteSize = { X = 120, Y = 36 },
			TextBounds = { X = 40, Y = 18 },
			TextFits = true,
			TextWrapped = false,
			TextScaled = false,
			TextSize = 18,
			TextXAlignment = "Center",
			TextYAlignment = "Center",
			AutomaticSize = "None",
		},
		{
			Path = "PlayerGui.Main.PlayButton.Caption",
			Name = "Caption",
			ClassName = "TextLabel",
			ParentPath = "PlayerGui.Main.PlayButton",
			Text = "Play",
			Visible = true,
			AbsolutePosition = { X = 20, Y = 80 },
			AbsoluteSize = { X = 120, Y = 36 },
			TextBounds = { X = 40, Y = 18 },
			TextFits = true,
			TextWrapped = false,
			TextScaled = false,
			TextSize = 18,
			TextXAlignment = "Center",
			TextYAlignment = "Center",
			AutomaticSize = "None",
		},
	},
	IncludeStrings = false,
})
check(clean.Summary.ErrorCount == 0 and clean.Summary.WarningCount == 0, "fitted text, a background, a child label, and decor do not raise findings")

local stageClipped = Audit.scan({
	Context = context("pt-BR", "390x844", { X = 0, Y = 0, W = 390, H = 844 }),
	Nodes = {
		{
			Path = "PlayerGui.AreaEntryGui.StageList.Name",
			Name = "Name",
			ClassName = "TextLabel",
			Text = "Cidadela da Apatia",
			Key = "Area.Area3.Name",
			Visible = true,
			AbsolutePosition = { X = 40, Y = 200 },
			AbsoluteSize = { X = 90, Y = 22 },
			TextBounds = { X = 180, Y = 18 },
			TextFits = false,
			TextWrapped = false,
			TextScaled = false,
			TextTruncate = "AtEnd",
			TextSize = 18,
			TextXAlignment = "Left",
			TextYAlignment = "Center",
			AutomaticSize = "None",
			ClipsDescendants = true,
			UiScale = 1,
		},
	},
	IncludeStrings = false,
})
check(#ofType(stageClipped, "TEXT_CLIPPED", "ERROR") == 1, "a clipped stage name is an error")

local stageFit = Audit.scan({
	Context = context("pt-BR", "390x844", { X = 0, Y = 0, W = 390, H = 844 }),
	Nodes = {
		{
			Path = "PlayerGui.AreaEntryGui.StageList.Name",
			Name = "Name",
			ClassName = "TextLabel",
			Text = "Cidadela da Apatia",
			Visible = true,
			AbsolutePosition = { X = 40, Y = 200 },
			AbsoluteSize = { X = 180, Y = 22 },
			TextBounds = { X = 160, Y = 16 },
			TextFits = true,
			TextWrapped = false,
			TextScaled = true,
			TextSize = 18,
			TextXAlignment = "Left",
			TextYAlignment = "Center",
			AutomaticSize = "None",
			UiScale = 1,
		},
	},
	IncludeStrings = false,
})
check(stageFit.Summary.ErrorCount == 0 and stageFit.Summary.WarningCount == 0, "a stage name that fits at a readable size is clean")

local tiny = Audit.scan({
	Context = context("en-us"),
	Nodes = {
		{
			Path = "PlayerGui.Main.Tiny",
			Name = "Tiny",
			ClassName = "TextLabel",
			Text = "Settings",
			Visible = true,
			AbsolutePosition = { X = 10, Y = 10 },
			AbsoluteSize = { X = 80, Y = 20 },
			TextBounds = { X = 70, Y = 8 },
			TextFits = true,
			TextWrapped = false,
			TextScaled = true,
			TextSize = 20,
			TextXAlignment = "Left",
			TextYAlignment = "Center",
			AutomaticSize = "None",
			UiScale = 1,
		},
	},
	IncludeStrings = false,
})
check(#ofType(tiny, "TEXT_TOO_SMALL", "WARNING") == 1, "text scaled below 12 px is a warning")

local offscreen = Audit.scan({
	Context = context("en-us", "1920x1080"),
	Nodes = {
		{
			Path = "PlayerGui.Main.Away",
			Name = "Away",
			ClassName = "TextButton",
			Text = "Next",
			Visible = true,
			AbsolutePosition = { X = -80, Y = 40 },
			AbsoluteSize = { X = 30, Y = 30 },
			TextBounds = { X = 24, Y = 16 },
			TextFits = true,
			TextSize = 14,
			TextXAlignment = "Center",
			TextYAlignment = "Center",
			AutomaticSize = "None",
			UiScale = 1,
		},
	},
	IncludeStrings = false,
})
check(#ofType(offscreen, "OFFSCREEN", "ERROR") == 1, "a control outside the viewport is an error")

local safe = Audit.scan({
	Context = {
		Place = "Lobby",
		Locale = "pt-BR",
		Resolution = "390x844",
		Scenario = "hud",
		Viewport = { X = 0, Y = 0, W = 390, H = 844 },
		SafeInset = { Top = 47, Bottom = 34, Left = 0, Right = 0 },
	},
	Nodes = {
		label("PlayerGui.Main.BottomBadge", "BottomBadge", "OK", 20, 820, 80, 24, 24, true),
	},
	IncludeStrings = false,
})
check(#ofType(safe, "SAFE_AREA", "WARNING") == 1, "mobile safe area intrusion is a warning")

local maybe = Audit.scan({
	Context = context("en-us"),
	Nodes = {
		{
			Path = "PlayerGui.Main.IconA",
			Name = "IconA",
			ClassName = "ImageLabel",
			Role = "icon",
			Text = "",
			Visible = true,
			AbsolutePosition = { X = 0, Y = 0 },
			AbsoluteSize = { X = 100, Y = 20 },
		},
		{
			Path = "PlayerGui.Main.IconB",
			Name = "IconB",
			ClassName = "ImageLabel",
			Role = "icon",
			Text = "",
			Visible = true,
			AbsolutePosition = { X = 88, Y = 0 },
			AbsoluteSize = { X = 100, Y = 20 },
		},
	},
	IncludeStrings = false,
})
check(#ofType(maybe, "POTENTIAL_OVERLAP", "WARNING") == 1, "a small icon overlap stays a warning")
check(maybe.Summary.ErrorCount == 0, "a small icon overlap is not an error")

local overlapNodes = {
	label("PlayerGui.MainDeckScreenGui.MainDeckUI.ExpGaugeContainer.LevelLabel", "LevelLabel", "Categoria da torre 10", 88, 800, 107, 26, 190, false),
	label("PlayerGui.MainDeckScreenGui.MainDeckUI.ExpGaugeContainer.ExpLabel", "ExpLabel", "0 / 1", 203, 800, 120, 22, 48, true),
}
local overlapFindings = Audit.layoutFindings(overlapNodes, context("pt-BR"))
local duplicatedFindings = {}
for _, finding in overlapFindings do
	table.insert(duplicatedFindings, finding)
	table.insert(duplicatedFindings, finding)
end
local duplicated = Audit.report(duplicatedFindings, { GuiCount = 2, TextCount = 2 }, context("pt-BR"))
check(#ofType(duplicated, "UI_OVERLAP", "ERROR") == 1, "the same overlap is reported once")

local fixed = Audit.scan({
	Context = context("pt-BR"),
	Nodes = {
		label("PlayerGui.MainDeckScreenGui.MainDeckUI.ExpGaugeContainer.LevelLabel", "LevelLabel", "Categoria da torre 10", 88, 800, 280, 26, 190, true),
	},
	IncludeStrings = false,
})
local comparison = Audit.compare(runtime, fixed)
check(#comparison.Resolved >= 1, "a later scan can show the previous issue as resolved")

local formatted = Audit.format(runtime)
local json = Audit.formatJson(runtime)
check(string.find(formatted, "├── Summary", 1, true) ~= nil, "text report has a summary")
check(string.find(formatted, "├── Errors", 1, true) ~= nil, "text report has errors")
check(string.find(formatted, "├── Warnings", 1, true) ~= nil, "text report has warnings")
check(string.find(formatted, "├── Untested", 1, true) ~= nil, "text report has untested")
check(string.find(formatted, "└── Recommendations", 1, true) ~= nil, "text report has recommendations")
check(string.find(formatted, "Categoria da torre 10", 1, true) ~= nil, "text report includes the overflowing words")
check(string.find(json, "\"type\":\"UI_OVERLAP\"", 1, true) ~= nil, "json report includes the overlap")
check(string.find(runtimeOverlap[1].Id, "ULA-", 1, true) == 1, "findings have a stable id prefix")

local parsed = Audit.entriesFromCsv("Key,Source,Context,Example,ko,pt\nUI.One,Hello,,,안녕,Olá\n")
check(#parsed == 1 and parsed[1].Values.pt == "Olá", "csv rows become audit entries")
check(#Audit.languagesOf(parsed) >= 3, "csv header languages are discovered")

local lobbyScenarios = Audit.scenarios("Lobby")
local gameScenarios = Audit.scenarios("Game")
local friendUntested = false
for _, scenario in lobbyScenarios do
	if scenario.Id == "friends" and scenario.Opener == nil then
		friendUntested = true
	end
end
check(friendUntested, "friend invite stays untested until someone opens it")
check(#lobbyScenarios >= 8 and #gameScenarios >= 4, "lobby and game each have a scenario list")
check(#Audit.resolutions() == 5, "the five device sizes are registered")

local untested = Audit.scan({
	Context = context("pt-BR"),
	Nodes = {},
	Untested = { { Name = "Friend invite", Reason = "Needs another player.", Path = "friends" } },
	IncludeLayout = false,
	IncludeStrings = false,
})
check(untested.Summary.UntestedCount == 1, "an unopened screen is not counted as a pass")
check(untested.Summary.ErrorCount == 0, "not tested is separate from errors")

local worldCaption = label("Workspace.Sign.Title", "Title", "O primeiro passo", 0, 0, 80, 40, 70, true)
worldCaption.Host = "BillboardGui"
local worldName = label("Workspace.Sign.Name", "Name", "Player", 0, 20, 80, 20, 40, true)
worldName.Host = "BillboardGui"
local worldReport = Audit.scan({
	Context = context("pt-BR", "1920x1080"),
	Nodes = { worldCaption, worldName },
	IncludeStrings = false,
})
check(#ofType(worldReport, "UI_OVERLAP", "ERROR") == 0, "billboard text is not a screen overlap")

local iconPath = "PlayerGui.Main.Icon"
local digitPath = "PlayerGui.Main.Digit"
Audit.allowOverlap(iconPath, digitPath)
local icon = label(iconPath, "Icon", "A", 10, 10, 40, 40, 20, true)
local digit = label(digitPath, "Digit", "3", 16, 16, 20, 20, 12, true)
local allowed = Audit.scan({
	Context = context("en-us", "1920x1080"),
	Nodes = { icon, digit },
	IncludeStrings = false,
})
check(#ofType(allowed, "UI_OVERLAP", "ERROR") == 0, "a registered overlap is not an error")

print(`ui localization audit: {passed} passed, {failures} failed`)
if failures > 0 then
	error("ui localization audit test failed")
end
