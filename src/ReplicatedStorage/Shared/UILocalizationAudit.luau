--!strict
--[[
	UILocalizationAudit
	역할: 번역 문자열과 GUI 배치를 진단합니다. 화면을 고치거나 저장 데이터에 쓰지 않습니다.
	      글자 폭은 정적 검사용 근사치입니다. 화면에서 확정된 충돌은 Studio 런타임 측정만 오류로 단정합니다.
	      언어 열과 화면 크기는 데이터로 늘릴 수 있습니다.
]]

local CsvParser = require(script.Parent:WaitForChild("CsvParser"))
local TowerTierLabelLayout = require(script.Parent:WaitForChild("TowerTierLabelLayout"))

local UILocalizationAudit = {}

export type Rect = { X: number, Y: number, W: number, H: number }
export type Vec = { X: number, Y: number }

export type Node = {
	Path: string,
	Name: string?,
	ClassName: string?,
	ParentPath: string?,
	Role: string?,
	Text: string?,
	Key: string?,
	Visible: boolean?,
	AbsolutePosition: Vec?,
	AbsoluteSize: Vec?,
	TextBounds: Vec?,
	TextFits: boolean?,
	TextWrapped: boolean?,
	TextScaled: boolean?,
	TextTruncate: string?,
	TextSize: number?,
	TextXAlignment: string?,
	TextYAlignment: string?,
	AutomaticSize: string?,
	ClipsDescendants: boolean?,
	Active: boolean?,
	ZIndex: number?,
	BackgroundTransparency: number?,
	ImageTransparency: number?,
	UiScale: number?,
	MinTextSize: number?,
	MaxTextSize: number?,
	PaddingLeft: number?,
	PaddingRight: number?,
	PaddingTop: number?,
	PaddingBottom: number?,
	ParentLayout: string?,
	SizeScaleX: number?,
	SizeOffsetX: number?,
	Host: string?,
}

export type Context = {
	Place: string,
	Locale: string,
	Resolution: string,
	Scenario: string,
	Viewport: Rect?,
	SafeInset: { Top: number, Bottom: number, Left: number, Right: number }?,
}

export type Entry = {
	Key: string,
	Source: string,
	Values: { [string]: string },
}

export type UntestedItem = {
	Path: string?,
	Name: string,
	Reason: string,
	Place: string?,
	Scenario: string?,
}

export type Stats = {
	GuiCount: number?,
	TextCount: number?,
	TranslationCount: number?,
}

export type Finding = {
	Id: string,
	Severity: string,
	Type: string,
	Place: string,
	Locale: string,
	Resolution: string,
	Scenario: string,
	Path: string,
	ClassName: string,
	Text: string,
	Key: string,
	Problem: string,
	Suggestion: string,
	OtherPath: string,
}

export type Summary = {
	GuiCount: number,
	TextCount: number,
	TranslationCount: number,
	ErrorCount: number,
	WarningCount: number,
	InfoCount: number,
	UntestedCount: number,
	ByLocale: { [string]: number },
	ByResolution: { [string]: number },
}

export type Report = {
	Place: string,
	Locale: string,
	Resolution: string,
	Findings: { Finding },
	Summary: Summary,
	Recommendations: { string },
}

export type Comparison = {
	New: { string },
	Resolved: { string },
	Unchanged: { string },
}

export type Scenario = {
	Id: string,
	Name: string,
	Place: string,
	Opener: string?,
	Reason: string?,
}

export type ResolutionProfile = {
	Id: string,
	Name: string,
	Width: number,
	Height: number,
	SafeInset: { Top: number, Bottom: number, Left: number, Right: number }?,
}

export type LayoutBudget = {
	Id: string,
	Place: string,
	Path: string,
	Key: string,
	Width: number,
	Height: number,
	TextSize: number,
	Suffix: string?,
	Gap: number?,
	Alignment: string?,
	Neighbor: string?,
	OverlapProblem: string?,
}

local META_COLUMNS = {
	Key = true,
	Source = true,
	Context = true,
	Example = true,
}

local LANGUAGE_ORDER = {
	en = 1,
	ko = 2,
	ja = 3,
	id = 4,
	vi = 5,
	th = 6,
	hi = 7,
	es = 8,
	pt = 9,
}

local DISPLAY_LOCALE = {
	en = "en-us",
	ko = "ko-kr",
	ja = "ja-jp",
	id = "id-id",
	vi = "vi-vn",
	th = "th-th",
	hi = "hi-in",
	es = "es-es",
	pt = "pt-BR",
}

-- 분리 전 고정 폭입니다. 현재 배치는 TowerTierLabelLayout 이 문구 칸과 숫자 배지를 나눠 계산합니다.
local TOWER_TIER_WIDTH = TowerTierLabelLayout.LegacyWidth
local TOWER_TIER_HEIGHT = TowerTierLabelLayout.Height

local LAYOUT_BUDGETS: { LayoutBudget } = {
	{
		Id = "Lobby.MainDeck.TowerTierLabel",
		Place = "Lobby",
		Path = "PlayerGui.MainDeckScreenGui.MainDeckUI.ExpGaugeContainer.LevelLabel",
		Key = "UI.HUD.TowerTier",
		Width = TOWER_TIER_WIDTH,
		Height = TOWER_TIER_HEIGHT,
		TextSize = 20,
		Suffix = " 10",
		Gap = 8,
		Alignment = "Center",
		Neighbor = "ExpLabel",
		OverlapProblem = "Text area overlaps adjacent tier number badge.",
	},
}

local RESOLUTIONS: { ResolutionProfile } = {
	{ Id = "pc", Name = "PC", Width = 1920, Height = 1080 },
	{ Id = "laptop", Name = "Laptop", Width = 1366, Height = 768 },
	{ Id = "tablet", Name = "Tablet", Width = 1024, Height = 768 },
	{
		Id = "mobile",
		Name = "Mobile",
		Width = 390,
		Height = 844,
		SafeInset = { Top = 47, Bottom = 34, Left = 0, Right = 0 },
	},
	{
		Id = "small-mobile",
		Name = "Small Mobile",
		Width = 360,
		Height = 640,
		SafeInset = { Top = 20, Bottom = 0, Left = 0, Right = 0 },
	},
}

local SCENARIOS: { Scenario } = {
	{ Id = "hud", Name = "Default HUD", Place = "Lobby", Opener = "showMainDeck" },
	{ Id = "unit-deck", Name = "Unit and deck", Place = "Lobby", Opener = "showUnitDeck" },
	{ Id = "gacha", Name = "Unit summon", Place = "Lobby", Opener = "showGacha" },
	{ Id = "season-pass", Name = "Your Pass", Place = "Lobby", Opener = "showSeasonPass" },
	{ Id = "party", Name = "Party", Place = "Lobby", Opener = "showRaidParty" },
	{
		Id = "friends",
		Name = "Friend invite",
		Place = "Lobby",
		Reason = "Friend invite needs another player. Open that popup, then run Scan visible.",
	},
	{ Id = "profile", Name = "Profile", Place = "Lobby", Opener = "openProfile" },
	{ Id = "settings", Name = "Settings", Place = "Lobby", Opener = "openSettings" },
	{ Id = "notice", Name = "Notice", Place = "Lobby", Opener = "openNotice" },
	{ Id = "stage", Name = "Stage select", Place = "Lobby", Opener = "showAreaEntry" },
	{ Id = "element", Name = "Element dungeon", Place = "Lobby", Opener = "showElementDungeon" },
	{ Id = "shop", Name = "Shop", Place = "Lobby", Opener = "showShop" },
	{ Id = "achievement", Name = "Achievement", Place = "Lobby", Opener = "showAchievement" },
	{ Id = "aura", Name = "Aura", Place = "Lobby", Opener = "showAura" },
	{ Id = "title", Name = "Titles", Place = "Lobby", Opener = "openTitle" },
	{ Id = "hud", Name = "Default HUD", Place = "Game", Opener = "scanVisible" },
	{ Id = "settings", Name = "Pause and settings", Place = "Game", Opener = "openSettings" },
	{ Id = "victory", Name = "Victory result", Place = "Game", Opener = "showVictory" },
	{ Id = "defeat", Name = "Defeat result", Place = "Game", Opener = "showDefeat" },
	{
		Id = "continuation",
		Name = "Raid continuation",
		Place = "Game",
		Reason = "Open the continuation vote, then run Scan visible. Retry and next stage are scanned with the result screens.",
	},
}

local OVERFLOW_ERROR_RATIO = 1.5
local OVERFLOW_WARNING_RATIO = 1.2
local LONG_GRAPHEMES = 28
local LONG_RATIO = 1.8
local MIN_READABLE_PX = 12
local OVERLAP_ERROR_RATIO = 0.18
local OVERLAP_WARNING_RATIO = 0.08
local BUTTON_ERROR_RATIO = 0.45
local BUTTON_WARNING_RATIO = 0.18
local MIN_OVERLAP_PX = 4

local SUGGEST_OVERLAP = "Review horizontal layout, available width, UIPadding, and label sizing."
local SUGGEST_OVERFLOW = "Give the label more width, or use AutomaticSize, TextWrapped, UIPadding, and a UITextSizeConstraint whose minimum stays readable."
local SUGGEST_SMALL = "Do not rely on TextScaled alone. Widen the label or keep the rendered size at least 12 px."
local SUGGEST_OFFSCREEN = "Keep the control inside the viewport. Check anchors, scale, and SafeHudPlacement."
local SUGGEST_SAFE = "Move the control out of the top bar and the device safe-area inset."
local SUGGEST_RISK = "Fixed-width text does not grow with a translation. Prefer AutomaticSize.X, UIListLayout, or TextWrapped."

function UILocalizationAudit.layoutBudgets(): { LayoutBudget }
	return LAYOUT_BUDGETS
end

function UILocalizationAudit.resolutions(): { ResolutionProfile }
	return RESOLUTIONS
end

function UILocalizationAudit.scenarios(place: string): { Scenario }
	local list: { Scenario } = {}
	for _, scenario in SCENARIOS do
		if scenario.Place == place then
			table.insert(list, scenario)
		end
	end
	return list
end

function UILocalizationAudit.languageCode(locale: string): string
	local normalized = string.lower((string.gsub(locale, "_", "-")))
	if normalized == "source" or normalized == "en" or string.sub(normalized, 1, 3) == "en-" then
		return "en"
	end
	return string.match(normalized, "^[^-]+") or normalized
end

function UILocalizationAudit.displayLocale(locale: string): string
	local code = UILocalizationAudit.languageCode(locale)
	return DISPLAY_LOCALE[code] or code
end

function UILocalizationAudit.matchResolution(width: number, height: number): ResolutionProfile?
	for _, profile in RESOLUTIONS do
		if math.abs(profile.Width - width) <= 8 and math.abs(profile.Height - height) <= 8 then
			return profile
		end
	end
	return nil
end

function UILocalizationAudit.resolutionLabel(width: number, height: number): string
	return string.format("%dx%d", math.floor(width + 0.5), math.floor(height + 0.5))
end

local function fnv1a(text: string): number
	local hash = 2166136261
	for index = 1, #text do
		hash = bit32.bxor(hash, string.byte(text, index))
		hash = bit32.band(hash * 16777619, 0xFFFFFFFF)
	end
	return hash
end

local function issueId(parts: { string }): string
	return string.format("ULA-%08x", fnv1a(table.concat(parts, "|")))
end

local function isCombining(code: number): boolean
	if code >= 0x0300 and code <= 0x036F then
		return true
	end
	if code == 0x0E31 or (code >= 0x0E34 and code <= 0x0E3A) or (code >= 0x0E47 and code <= 0x0E4E) then
		return true
	end
	if code >= 0x0900 and code <= 0x0903 then
		return true
	end
	if (code >= 0x093A and code <= 0x094F) or (code >= 0x0951 and code <= 0x0957) then
		return true
	end
	return false
end

local function graphemeCount(text: string): number
	local count = 0
	for _, code in utf8.codes(text) do
		if not isCombining(code) then
			count += 1
		end
	end
	return count
end

local function emWidth(code: number): number
	if isCombining(code) then
		return 0
	end
	if code == 32 or code == 160 then
		return 0.33
	end
	if code >= 48 and code <= 57 then
		return 0.55
	end
	if (code >= 65 and code <= 90) or (code >= 97 and code <= 122) then
		return 0.5
	end
	if code < 128 then
		return 0.32
	end
	if code >= 0xAC00 and code <= 0xD7AF then
		return 1
	end
	if code >= 0x1100 and code <= 0x11FF then
		return 1
	end
	if code >= 0x3040 and code <= 0x30FF then
		return 1
	end
	if code >= 0x4E00 and code <= 0x9FFF then
		return 1
	end
	if code >= 0x0E00 and code <= 0x0E7F then
		return 0.62
	end
	if code >= 0x0900 and code <= 0x097F then
		return 0.62
	end
	if code >= 0x00C0 and code <= 0x024F then
		return 0.54
	end
	return 0.6
end

function UILocalizationAudit.estimateTextWidth(text: string, textSize: number): number
	local width = 0
	for _, code in utf8.codes(text) do
		width += emWidth(code) * textSize
	end
	return width
end

local function hasScript(text: string, language: string): boolean
	for _, code in utf8.codes(text) do
		if language == "ko" and code >= 0xAC00 and code <= 0xD7AF then
			return true
		end
		if language == "ja" and ((code >= 0x3040 and code <= 0x30FF) or (code >= 0x4E00 and code <= 0x9FFF)) then
			return true
		end
		if language == "th" and code >= 0x0E00 and code <= 0x0E7F then
			return true
		end
		if language == "hi" and code >= 0x0900 and code <= 0x097F then
			return true
		end
	end
	return false
end

local function placeholders(text: string): { [string]: boolean }
	local found: { [string]: boolean } = {}
	for name in string.gmatch(text, "{([^{}]+)}") do
		found[name] = true
	end
	return found
end

local function samePlaceholders(source: string, value: string): boolean
	local left = placeholders(source)
	local right = placeholders(value)
	for name in left do
		if right[name] ~= true then
			return false
		end
	end
	for name in right do
		if left[name] ~= true then
			return false
		end
	end
	if string.find(value, "{", 1, true) ~= nil and string.find(value, "}", 1, true) == nil then
		return false
	end
	return true
end

local function newlineCount(text: string): number
	local real = 0
	for _ in string.gmatch(text, "\n") do
		real += 1
	end
	local escaped = 0
	local index = 1
	while index <= #text do
		local found = string.find(text, "\\n", index, true)
		if found == nil then
			break
		end
		escaped += 1
		index = found + 2
	end
	return real + escaped
end

local function makeFinding(
	context: Context,
	severity: string,
	kind: string,
	path: string,
	className: string,
	text: string,
	key: string,
	problem: string,
	suggestion: string,
	otherPath: string,
	scenario: string?
): Finding
	local place = context.Place
	local locale = UILocalizationAudit.displayLocale(context.Locale)
	local resolution = context.Resolution
	local scene = scenario or context.Scenario
	return {
		Id = issueId({ place, locale, resolution, scene, kind, path, otherPath, key }),
		Severity = severity,
		Type = kind,
		Place = place,
		Locale = locale,
		Resolution = resolution,
		Scenario = scene,
		Path = path,
		ClassName = className,
		Text = text,
		Key = key,
		Problem = problem,
		Suggestion = suggestion,
		OtherPath = otherPath,
	}
end

function UILocalizationAudit.languagesOf(entries: { Entry }): { string }
	local seen: { [string]: boolean } = { en = true }
	for _, entry in entries do
		for column in entry.Values do
			if META_COLUMNS[column] ~= true and column ~= "" then
				seen[column] = true
			end
		end
	end
	local list: { string } = {}
	for code in seen do
		table.insert(list, code)
	end
	table.sort(list, function(a: string, b: string): boolean
		local orderA = LANGUAGE_ORDER[a] or 100
		local orderB = LANGUAGE_ORDER[b] or 100
		if orderA ~= orderB then
			return orderA < orderB
		end
		return a < b
	end)
	return list
end

function UILocalizationAudit.entriesFromRows(rows: { { [string]: string } }): { Entry }
	local entries: { Entry } = {}
	for _, row in rows do
		local key = row.Key or ""
		if key ~= "" then
			local values: { [string]: string } = {}
			for column, value in row do
				if META_COLUMNS[column] ~= true then
					values[column] = value or ""
				end
			end
			table.insert(entries, {
				Key = key,
				Source = row.Source or "",
				Values = values,
			})
		end
	end
	return entries
end

function UILocalizationAudit.entriesFromCsv(csvText: string): { Entry }
	return UILocalizationAudit.entriesFromRows(CsvParser.parse(csvText))
end

local function valueFor(entry: Entry, language: string): string?
	if language == "en" then
		return entry.Source
	end
	return entry.Values[language]
end

local function sampleText(text: string, suffix: string?): string
	local sampled = string.gsub(text, "{[^{}]+}", "10")
	if suffix ~= nil then
		sampled ..= suffix
	end
	return sampled
end

local function neighborPath(path: string, neighbor: string?): string
	if neighbor == nil or neighbor == "" then
		return ""
	end
	local parent = string.match(path, "^(.*)%.[^%.]+$")
	if parent == nil then
		return neighbor
	end
	return parent .. "." .. neighbor
end

local function auditTowerTier(budget: LayoutBudget, entry: Entry, entries: { Entry }, context: Context, findings: { Finding }, covered: { [string]: boolean })
	local panel = TowerTierLabelLayout.defaultPanelWidth()
	local maxCaption = TowerTierLabelLayout.maxCaption(panel)
	for _, language in UILocalizationAudit.languagesOf(entries) do
		local raw = valueFor(entry, language)
		if raw ~= nil and raw ~= "" then
			local text = sampleText(raw, nil)
			local estimated = UILocalizationAudit.estimateTextWidth(text, budget.TextSize)
			if not TowerTierLabelLayout.fitsText(estimated, panel) then
				local locale = UILocalizationAudit.displayLocale(language)
				local budgetContext: Context = {
					Place = budget.Place,
					Locale = locale,
					Resolution = "estimated",
					Scenario = "hud",
					Viewport = context.Viewport,
					SafeInset = context.SafeInset,
				}
				table.insert(findings, makeFinding(
					budgetContext,
					"ERROR",
					"TEXT_OVERFLOW",
					budget.Path,
					"TextLabel",
					text,
					budget.Key,
					string.format(
						"Estimated caption width %.0f px exceeds the %d px kept for the caption beside the fixed tier badge.",
						estimated,
						maxCaption
					),
					SUGGEST_OVERFLOW,
					"",
					"hud"
				))
				table.insert(findings, makeFinding(
					budgetContext,
					"ERROR",
					"UI_OVERLAP",
					budget.Path,
					"TextLabel",
					text,
					budget.Key,
					budget.OverlapProblem or "Text area overlaps adjacent tier number badge.",
					SUGGEST_OVERLAP,
					neighborPath(budget.Path, "TierBadge"),
					"hud"
				))
				covered[budget.Key .. "|" .. language] = true
			end
		end
	end
end

local function auditBudgets(entries: { Entry }, context: Context, covered: { [string]: boolean }): { Finding }
	local findings: { Finding } = {}
	local byKey: { [string]: Entry } = {}
	for _, entry in entries do
		if byKey[entry.Key] == nil then
			byKey[entry.Key] = entry
		end
	end
	for _, budget in LAYOUT_BUDGETS do
		local entry = byKey[budget.Key]
		if budget.Id == "Lobby.MainDeck.TowerTierLabel" and entry ~= nil then
			auditTowerTier(budget, entry, entries, context, findings, covered)
			continue
		end
		if entry ~= nil then
			for _, language in UILocalizationAudit.languagesOf(entries) do
				local raw = valueFor(entry, language)
				if raw ~= nil and raw ~= "" then
					local text = sampleText(raw, budget.Suffix)
					local estimated = UILocalizationAudit.estimateTextWidth(text, budget.TextSize)
					local ratio = estimated / math.max(budget.Width, 1)
					local severity: string? = nil
					if ratio >= OVERFLOW_ERROR_RATIO then
						severity = "ERROR"
					elseif ratio >= OVERFLOW_WARNING_RATIO then
						severity = "WARNING"
					end
					if severity ~= nil then
						local locale = UILocalizationAudit.displayLocale(language)
						local budgetContext: Context = {
							Place = budget.Place,
							Locale = locale,
							Resolution = "estimated",
							Scenario = "hud",
							Viewport = context.Viewport,
							SafeInset = context.SafeInset,
						}
						table.insert(findings, makeFinding(
							budgetContext,
							severity,
							"TEXT_OVERFLOW",
							budget.Path,
							"TextLabel",
							text,
							budget.Key,
							string.format(
								"Estimated text width %.0f px exceeds the fixed %d px label. Confirm with a Studio scan before treating this as an on-screen collision.",
								estimated,
								budget.Width
							),
							SUGGEST_OVERFLOW,
							"",
							"hud"
						))
						covered[budget.Key .. "|" .. language] = true
						local gap = budget.Gap or 0
						local spill = estimated - budget.Width
						if budget.Alignment == "Center" then
							spill /= 2
						end
						if severity == "ERROR" and budget.Neighbor ~= nil and spill > gap then
							table.insert(findings, makeFinding(
								budgetContext,
								"ERROR",
								"UI_OVERLAP",
								budget.Path,
								"TextLabel",
								text,
								budget.Key,
								budget.OverlapProblem or `Estimated text overlaps adjacent {budget.Neighbor}.`,
								SUGGEST_OVERLAP,
								neighborPath(budget.Path, budget.Neighbor),
								"hud"
							))
						end
					end
				end
			end
		end
	end
	return findings
end

function UILocalizationAudit.stringFindings(entries: { Entry }, context: Context): { Finding }
	local findings: { Finding } = {}
	local seen: { [string]: boolean } = {}
	local languages = UILocalizationAudit.languagesOf(entries)
	local covered: { [string]: boolean } = {}
	local csvContext: Context = {
		Place = context.Place,
		Locale = context.Locale,
		Resolution = "csv",
		Scenario = "translations",
		Viewport = context.Viewport,
		SafeInset = context.SafeInset,
	}
	for _, finding in auditBudgets(entries, context, covered) do
		table.insert(findings, finding)
	end

	for _, entry in entries do
		if seen[entry.Key] then
			table.insert(findings, makeFinding(
				csvContext,
				"ERROR",
				"DUPLICATE_KEY",
				entry.Key,
				"LocalizationTable",
				entry.Source,
				entry.Key,
				"The translation key is duplicated.",
				"Keep one row for this key.",
				"",
				"translations"
			))
		end
		seen[entry.Key] = true
		if string.find(entry.Source, "\239\191\189", 1, true) ~= nil then
			table.insert(findings, makeFinding(
				csvContext,
				"ERROR",
				"BROKEN_ENCODING",
				entry.Key,
				"LocalizationTable",
				entry.Source,
				entry.Key,
				"The source text contains a replacement character.",
				"Re-save the CSV as UTF-8.",
				"",
				"translations"
			))
		end

		for _, language in languages do
			local raw = valueFor(entry, language)
			local localeContext: Context = {
				Place = context.Place,
				Locale = language,
				Resolution = "csv",
				Scenario = "translations",
				Viewport = context.Viewport,
				SafeInset = context.SafeInset,
			}
			if raw == nil or string.match(raw, "^%s*$") ~= nil then
				table.insert(findings, makeFinding(
					localeContext,
					"ERROR",
					if raw == nil then "MISSING_TRANSLATION" else "EMPTY_TRANSLATION",
					entry.Key,
					"LocalizationTable",
					raw or "",
					entry.Key,
					"The translation is missing or empty.",
					"Add the translation for this language. An empty cell is not a passing localization.",
					"",
					"translations"
				))
			else
				if string.find(raw, "\239\191\189", 1, true) ~= nil then
					table.insert(findings, makeFinding(
						localeContext,
						"ERROR",
						"BROKEN_ENCODING",
						entry.Key,
						"LocalizationTable",
						raw,
						entry.Key,
						"The translation contains a replacement character.",
						"Re-save the CSV as UTF-8.",
						"",
						"translations"
					))
				end
				if not samePlaceholders(entry.Source, raw) then
					table.insert(findings, makeFinding(
						localeContext,
						"ERROR",
						"PLACEHOLDER_MISMATCH",
						entry.Key,
						"LocalizationTable",
						raw,
						entry.Key,
						"Format placeholders do not match the source text.",
						"Use the same {name} placeholders as the source.",
						"",
						"translations"
					))
				elseif newlineCount(entry.Source) ~= newlineCount(raw) then
					table.insert(findings, makeFinding(
						localeContext,
						"WARNING",
						"FORMAT_MISMATCH",
						entry.Key,
						"LocalizationTable",
						raw,
						entry.Key,
						"The translation does not have the same number of line breaks as the source.",
						"Match the source line breaks.",
						"",
						"translations"
					))
				end
				local sourceCount = graphemeCount(entry.Source)
				local valueCount = graphemeCount(raw)
				if covered[entry.Key .. "|" .. language] ~= true and sourceCount > 0 and valueCount >= LONG_GRAPHEMES and valueCount >= sourceCount * LONG_RATIO then
					table.insert(findings, makeFinding(
						localeContext,
						"WARNING",
						"LONG_TRANSLATION",
						entry.Key,
						"LocalizationTable",
						raw,
						entry.Key,
						"The translation is much longer than the source. This is a layout risk, not a confirmed collision.",
						SUGGEST_RISK,
						"",
						"translations"
					))
				end
				local suspectScript = language == "ko" or language == "ja" or language == "th" or language == "hi"
				if suspectScript and raw == entry.Source and valueCount >= 12 and string.find(raw, " ", 1, true) ~= nil and not hasScript(raw, language) then
					table.insert(findings, makeFinding(
						localeContext,
						"INFO",
						"UNTRANSLATED_SUSPECT",
						entry.Key,
						"LocalizationTable",
						raw,
						entry.Key,
						"The translation matches the source and contains none of the target script. Proper nouns can match the source, so this is not an error.",
						"Confirm whether this string should stay in the source language.",
						"",
						"translations"
					))
				end
			end
		end
	end
	return findings
end

local function uiScale(node: Node): number
	local scale = node.UiScale
	if scale == nil or scale <= 0 then
		return 1
	end
	return scale
end

local function rectOf(node: Node): Rect?
	local position = node.AbsolutePosition
	local size = node.AbsoluteSize
	if position == nil or size == nil then
		return nil
	end
	if size.X < 1 or size.Y < 1 then
		return nil
	end
	return { X = position.X, Y = position.Y, W = size.X, H = size.Y }
end

local function area(rect: Rect): number
	return math.max(rect.W, 0) * math.max(rect.H, 0)
end

local function intersection(a: Rect, b: Rect): Rect?
	local x1 = math.max(a.X, b.X)
	local y1 = math.max(a.Y, b.Y)
	local x2 = math.min(a.X + a.W, b.X + b.W)
	local y2 = math.min(a.Y + a.H, b.Y + b.H)
	if x2 - x1 < 0.5 or y2 - y1 < 0.5 then
		return nil
	end
	return { X = x1, Y = y1, W = x2 - x1, H = y2 - y1 }
end

local function isAncestor(ancestor: string, child: string): boolean
	return child ~= ancestor and string.sub(child, 1, #ancestor + 1) == ancestor .. "."
end

local overlapAllows: { { string } } = {}

function UILocalizationAudit.allowOverlap(path: string, otherPath: string)
	table.insert(overlapAllows, { path, otherPath })
end

local function overlapAllowed(path: string, otherPath: string): boolean
	for _, pair in overlapAllows do
		if (pair[1] == path and pair[2] == otherPath) or (pair[1] == otherPath and pair[2] == path) then
			return true
		end
	end
	return false
end

local function isWorldGui(node: Node): boolean
	return node.Host == "BillboardGui" or node.Host == "SurfaceGui"
end

function UILocalizationAudit.classifyNode(node: Node): string
	if node.Role ~= nil and node.Role ~= "" and node.Role ~= "auto" then
		return node.Role
	end
	local name = string.lower(node.Name or "")
	local className = node.ClassName or ""
	local text = node.Text or ""
	if string.find(name, "shadow", 1, true) or string.find(name, "glow", 1, true) or string.find(name, "decor", 1, true) or string.find(name, "ornament", 1, true) or string.find(name, "ghost", 1, true) or string.find(name, "sparkle", 1, true) or string.find(name, "vignette", 1, true) then
		return "decor"
	end
	if className == "TextLabel" or className == "TextButton" or className == "TextBox" then
		if text ~= "" then
			if string.find(name, "badge", 1, true) or string.find(name, "hotkey", 1, true) or string.find(name, "cost", 1, true) then
				return "badge"
			end
			if className == "TextButton" then
				return "button"
			end
			return "text"
		end
		if className == "TextButton" then
			return "button"
		end
	end
	if className == "ImageButton" then
		return "button"
	end
	if className == "ImageLabel" then
		if (node.ImageTransparency or 0) >= 0.85 then
			return "decor"
		end
		return "icon"
	end
	if string.find(name, "badge", 1, true) then
		return "badge"
	end
	if (node.BackgroundTransparency or 1) >= 0.95 then
		return "container"
	end
	return "background"
end

local function isContent(role: string): boolean
	return role == "text" or role == "badge" or role == "icon" or role == "button"
end

local function isNumberBadge(node: Node): boolean
	local role = UILocalizationAudit.classifyNode(node)
	if role == "badge" then
		return true
	end
	local text = node.Text or ""
	if text == "" then
		return false
	end
	return string.match(text, "^[%d%s/%.%+%-:]+$") ~= nil
end

local function textFits(node: Node, box: Rect): boolean?
	if node.TextFits ~= nil then
		return node.TextFits
	end
	if node.TextBounds == nil then
		return nil
	end
	local scale = uiScale(node)
	local padX = (node.PaddingLeft or 0) + (node.PaddingRight or 0)
	local padY = (node.PaddingTop or 0) + (node.PaddingBottom or 0)
	return node.TextBounds.X * scale <= box.W - padX + 1 and node.TextBounds.Y * scale <= box.H - padY + 1
end

local function inkRect(node: Node, box: Rect): Rect
	local scale = uiScale(node)
	local bounds = node.TextBounds
	local textW = if bounds ~= nil then bounds.X * scale else box.W
	local textH = if bounds ~= nil then bounds.Y * scale else box.H
	local fits = textFits(node, box)
	local wrapped = node.TextWrapped == true
	local scaled = node.TextScaled == true
	local width = textW
	local height = textH
	if fits == true or wrapped or scaled then
		width = math.min(textW, box.W)
		height = math.min(textH, math.max(box.H, textH))
		if wrapped or scaled or fits == true then
			height = math.min(textH, box.H)
		end
	end
	local x = box.X
	local alignX = node.TextXAlignment or "Center"
	if alignX == "Center" then
		x = box.X + (box.W - width) / 2
	elseif alignX == "Right" then
		x = box.X + box.W - width
	end
	local y = box.Y
	local alignY = node.TextYAlignment or "Center"
	if alignY == "Center" then
		y = box.Y + (box.H - height) / 2
	elseif alignY == "Bottom" then
		y = box.Y + box.H - height
	end
	return { X = x, Y = y, W = math.max(width, 0), H = math.max(height, 0) }
end

local function contentRect(node: Node, box: Rect): Rect
	-- 숫자 배지는 글자 잉크보다 배지 칸 자체가 겹침 대상입니다.
	if isNumberBadge(node) then
		return box
	end
	local role = UILocalizationAudit.classifyNode(node)
	if (role == "text" or role == "badge" or role == "button") and (node.Text or "") ~= "" then
		return inkRect(node, box)
	end
	return box
end

function UILocalizationAudit.layoutFindings(nodes: { Node }, context: Context): { Finding }
	local findings: { Finding } = {}
	local byPath: { [string]: Node } = {}
	for _, node in nodes do
		byPath[node.Path] = node
	end

	local function add(node: Node, severity: string, kind: string, problem: string, suggestion: string, otherPath: string)
		table.insert(findings, makeFinding(
			context,
			severity,
			kind,
			node.Path,
			node.ClassName or "",
			node.Text or "",
			node.Key or "",
			problem,
			suggestion,
			otherPath,
			context.Scenario
		))
	end

	for _, node in nodes do
		if node.Visible == false then
			continue
		end
		local box = rectOf(node)
		if box == nil then
			continue
		end
		local role = UILocalizationAudit.classifyNode(node)
		local text = node.Text or ""
		if isContent(role) and text ~= "" then
			local fits = textFits(node, box)
			local ink = inkRect(node, box)
			if fits == false then
				local clipped = node.ClipsDescendants == true or node.TextTruncate == "AtEnd" or node.TextTruncate == "SplitWord"
				local parent = if node.ParentPath ~= nil then byPath[node.ParentPath] else nil
				local parentNote = ""
				if parent ~= nil and parent.ClipsDescendants ~= true then
					local parentBox = rectOf(parent)
					if parentBox ~= nil and intersection(ink, parentBox) ~= nil then
						local outside = ink.X < parentBox.X - 1 or ink.Y < parentBox.Y - 1 or ink.X + ink.W > parentBox.X + parentBox.W + 1 or ink.Y + ink.H > parentBox.Y + parentBox.H + 1
						if outside then
							parentNote = ` It also draws outside {parent.Name or parent.Path}.`
						end
					end
				end
				add(
					node,
					"ERROR",
					if clipped then "TEXT_CLIPPED" else "TEXT_OVERFLOW",
					if clipped then "Text is clipped inside its frame." .. parentNote else "Text draws outside its frame." .. parentNote,
					SUGGEST_OVERFLOW,
					""
				)
			end
			if node.TextScaled == true and node.TextBounds ~= nil then
				local rendered = math.min(node.TextBounds.Y, box.H) * uiScale(node)
				if rendered > 0 and rendered < MIN_READABLE_PX then
					add(node, "WARNING", "TEXT_TOO_SMALL", string.format("TextScaled shrank the text to about %.0f px.", rendered), SUGGEST_SMALL, "")
				end
			end
			local graphemes = graphemeCount(text)
			if fits == true and node.TextWrapped ~= true and node.TextScaled ~= true and (node.AutomaticSize or "None") == "None" and (node.SizeScaleX or 0) == 0 and (node.SizeOffsetX or box.W) > 0 and node.TextBounds ~= nil and graphemes >= 24 then
				local used = node.TextBounds.X * uiScale(node)
				if used > box.W * 0.97 then
					add(node, "INFO", "LAYOUT_RISK", "The fixed-width label is nearly full. A longer translation can overflow it.", SUGGEST_RISK, "")
				end
			end
		end

		if isContent(role) and context.Viewport ~= nil then
			local view = context.Viewport
			local visibleRect = contentRect(node, box)
			local visible = intersection(visibleRect, view)
			local visibleRatio = if visible ~= nil then area(visible) / math.max(area(visibleRect), 1) else 0
			local outside = 0
			outside = math.max(outside, view.X - visibleRect.X)
			outside = math.max(outside, view.Y - visibleRect.Y)
			outside = math.max(outside, (visibleRect.X + visibleRect.W) - (view.X + view.W))
			outside = math.max(outside, (visibleRect.Y + visibleRect.H) - (view.Y + view.H))
			if outside > 8 and visibleRatio <= 0.5 then
				add(node, "ERROR", "OFFSCREEN", "The control sits mostly outside the viewport.", SUGGEST_OFFSCREEN, "")
			elseif outside > 8 then
				add(node, "WARNING", "OFFSCREEN", "Part of the control leaves the viewport.", SUGGEST_OFFSCREEN, "")
			end
			local inset = context.SafeInset
			if inset ~= nil then
				local bands = {
					{ X = view.X, Y = view.Y, W = view.W, H = inset.Top },
					{ X = view.X, Y = view.Y + view.H - inset.Bottom, W = view.W, H = inset.Bottom },
					{ X = view.X, Y = view.Y, W = inset.Left, H = view.H },
					{ X = view.X + view.W - inset.Right, Y = view.Y, W = inset.Right, H = view.H },
				}
				for _, band in bands do
					if band.W > 1 and band.H > 1 then
						local hit = intersection(box, band)
						if hit ~= nil and hit.W >= MIN_OVERLAP_PX and hit.H >= MIN_OVERLAP_PX and area(hit) > 8 then
							add(node, "WARNING", "SAFE_AREA", "The control enters the device safe area or the top bar inset.", SUGGEST_SAFE, "")
							break
						end
					end
				end
			end
		end
	end

	for leftIndex, left in nodes do
		if left.Visible == false then
			continue
		end
		local leftBox = rectOf(left)
		local leftRole = UILocalizationAudit.classifyNode(left)
		if leftBox == nil or not isContent(leftRole) then
			continue
		end
		for rightIndex = leftIndex + 1, #nodes do
			local right = nodes[rightIndex]
			if right.Visible == false then
				continue
			end
			local rightBox = rectOf(right)
			local rightRole = UILocalizationAudit.classifyNode(right)
			if rightBox == nil or not isContent(rightRole) then
				continue
			end
			if isAncestor(left.Path, right.Path) or isAncestor(right.Path, left.Path) then
				continue
			end
			if leftRole == "exception" or rightRole == "exception" then
				continue
			end
			if isWorldGui(left) or isWorldGui(right) then
				continue
			end
			if overlapAllowed(left.Path, right.Path) then
				continue
			end
			local hit = intersection(contentRect(left, leftBox), contentRect(right, rightBox))
			if hit == nil or hit.W < MIN_OVERLAP_PX or hit.H < MIN_OVERLAP_PX then
				continue
			end
			local ratio = area(hit) / math.max(math.min(area(contentRect(left, leftBox)), area(contentRect(right, rightBox))), 1)
			local bothButtons = leftRole == "button" and rightRole == "button"
			local severity: string? = nil
			if bothButtons then
				if ratio >= BUTTON_ERROR_RATIO then
					severity = "ERROR"
				elseif ratio >= BUTTON_WARNING_RATIO then
					severity = "WARNING"
				end
			elseif ratio >= OVERLAP_ERROR_RATIO then
				severity = "ERROR"
			elseif ratio >= OVERLAP_WARNING_RATIO then
				severity = "WARNING"
			end
			if severity == nil then
				continue
			end
			local primary = left
			local other = right
			local leftPhrase = (left.Text or "") ~= "" and not isNumberBadge(left)
			local rightPhrase = (right.Text or "") ~= "" and not isNumberBadge(right)
			if rightPhrase and not leftPhrase then
				primary = right
				other = left
			elseif leftPhrase == rightPhrase and #(right.Text or "") > #(left.Text or "") then
				primary = right
				other = left
			end
			local kind = if severity == "ERROR" then "UI_OVERLAP" else "POTENTIAL_OVERLAP"
			local problem = `Text area overlaps adjacent {other.Name or other.Path}.`
			if isNumberBadge(other) or isNumberBadge(primary) then
				problem = "Text area overlaps adjacent tier number badge."
			elseif bothButtons then
				problem = "A button overlaps another button."
			elseif severity == "WARNING" then
				problem = `Possible overlap with {other.Name or other.Path}. The overlap is small or not clearly a text collision.`
			end
			add(primary, severity, kind, problem, SUGGEST_OVERLAP, other.Path)
		end
	end

	return findings
end

function UILocalizationAudit.untestedFinding(item: UntestedItem, context: Context): Finding
	local place = item.Place or context.Place
	local scene = item.Scenario or item.Name
	local untestedContext: Context = {
		Place = place,
		Locale = context.Locale,
		Resolution = context.Resolution,
		Scenario = scene,
		Viewport = context.Viewport,
		SafeInset = context.SafeInset,
	}
	return makeFinding(
		untestedContext,
		"NOT_TESTED",
		"NOT_TESTED",
		item.Path or item.Name,
		"",
		"",
		"",
		item.Reason,
		"Open this screen in Studio and run Scan visible. An unopened screen is not a pass.",
		"",
		scene
	)
end

local function sortedKeys(map: { [string]: number }): { string }
	local keys: { string } = {}
	for key in map do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

function UILocalizationAudit.report(findings: { Finding }, stats: Stats?, context: Context): Report
	local unique: { Finding } = {}
	local seen: { [string]: boolean } = {}
	for _, finding in findings do
		if seen[finding.Id] ~= true then
			seen[finding.Id] = true
			table.insert(unique, finding)
		end
	end
	local summary: Summary = {
		GuiCount = if stats ~= nil and stats.GuiCount ~= nil then stats.GuiCount else 0,
		TextCount = if stats ~= nil and stats.TextCount ~= nil then stats.TextCount else 0,
		TranslationCount = if stats ~= nil and stats.TranslationCount ~= nil then stats.TranslationCount else 0,
		ErrorCount = 0,
		WarningCount = 0,
		InfoCount = 0,
		UntestedCount = 0,
		ByLocale = {},
		ByResolution = {},
	}
	local suggestions: { [string]: boolean } = {}
	local recommendationList: { string } = {}
	for _, finding in unique do
		if finding.Severity == "ERROR" then
			summary.ErrorCount += 1
		elseif finding.Severity == "WARNING" then
			summary.WarningCount += 1
		elseif finding.Severity == "INFO" then
			summary.InfoCount += 1
		elseif finding.Severity == "NOT_TESTED" then
			summary.UntestedCount += 1
		end
		if finding.Severity == "ERROR" or finding.Severity == "WARNING" then
			summary.ByLocale[finding.Locale] = (summary.ByLocale[finding.Locale] or 0) + 1
			summary.ByResolution[finding.Resolution] = (summary.ByResolution[finding.Resolution] or 0) + 1
			if finding.Suggestion ~= "" and suggestions[finding.Suggestion] ~= true then
				suggestions[finding.Suggestion] = true
				table.insert(recommendationList, finding.Suggestion)
			end
		end
	end
	return {
		Place = context.Place,
		Locale = UILocalizationAudit.displayLocale(context.Locale),
		Resolution = context.Resolution,
		Findings = unique,
		Summary = summary,
		Recommendations = recommendationList,
	}
end

function UILocalizationAudit.compare(previous: Report, current: Report): Comparison
	local oldIds: { [string]: boolean } = {}
	local newIds: { [string]: boolean } = {}
	for _, finding in previous.Findings do
		if finding.Severity == "ERROR" or finding.Severity == "WARNING" then
			oldIds[finding.Id] = true
		end
	end
	for _, finding in current.Findings do
		if finding.Severity == "ERROR" or finding.Severity == "WARNING" then
			newIds[finding.Id] = true
		end
	end
	local comparison: Comparison = { New = {}, Resolved = {}, Unchanged = {} }
	for id in newIds do
		if oldIds[id] then
			table.insert(comparison.Unchanged, id)
		else
			table.insert(comparison.New, id)
		end
	end
	for id in oldIds do
		if newIds[id] ~= true then
			table.insert(comparison.Resolved, id)
		end
	end
	table.sort(comparison.New)
	table.sort(comparison.Resolved)
	table.sort(comparison.Unchanged)
	return comparison
end

local function formatFinding(finding: Finding): string
	local keyLine = if finding.Key ~= "" then `\nKey:\n{finding.Key}\n` else "\n"
	local otherLine = if finding.OtherPath ~= "" then `\nOther GUI:\n{finding.OtherPath}\n` else ""
	return table.concat({
		"[UI Localization Audit]",
		"",
		`Place: {finding.Place}`,
		`Locale: {finding.Locale}`,
		`Resolution: {finding.Resolution}`,
		`Scenario: {finding.Scenario}`,
		"",
		`Severity: {finding.Severity}`,
		`Type: {finding.Type}`,
		`Id: {finding.Id}`,
		"",
		"GUI:",
		finding.Path,
		otherLine,
		`Class: {finding.ClassName}`,
		keyLine,
		"Text:",
		finding.Text,
		"",
		"Problem:",
		finding.Problem,
		"",
		"Suggested Fix:",
		finding.Suggestion,
	}, "\n")
end

local function countLine(map: { [string]: number }): string
	local parts: { string } = {}
	for _, key in sortedKeys(map) do
		table.insert(parts, `{key} {map[key]}`)
	end
	if #parts == 0 then
		return "none"
	end
	return table.concat(parts, ", ")
end

function UILocalizationAudit.format(report: Report, comparison: Comparison?): string
	local blocks: { string } = {}
	local function section(title: string, severity: string)
		table.insert(blocks, title)
		local count = 0
		for _, finding in report.Findings do
			if finding.Severity == severity then
				count += 1
				table.insert(blocks, formatFinding(finding))
				table.insert(blocks, "")
			end
		end
		if count == 0 then
			table.insert(blocks, "(none)")
			table.insert(blocks, "")
		end
	end
	local summary = report.Summary
	local compareText = ""
	if comparison ~= nil then
		compareText = `\nNew: {#comparison.New}\nStill present: {#comparison.Unchanged}\nResolved: {#comparison.Resolved}`
	end
	table.insert(blocks, table.concat({
		"UI Localization Audit",
		"├── Summary",
		`│   Place: {report.Place}`,
		`│   Locale: {report.Locale}`,
		`│   Resolution: {report.Resolution}`,
		`│   GUI scanned: {summary.GuiCount}`,
		`│   Text scanned: {summary.TextCount}`,
		`│   Translations scanned: {summary.TranslationCount}`,
		`│   Errors: {summary.ErrorCount}`,
		`│   Warnings: {summary.WarningCount}`,
		`│   Info: {summary.InfoCount}`,
		`│   Untested: {summary.UntestedCount}`,
		`│   Problems by locale: {countLine(summary.ByLocale)}`,
		`│   Problems by resolution: {countLine(summary.ByResolution)}`,
		compareText,
		"├── Errors",
	}, "\n"))
	section("", "ERROR")
	table.insert(blocks, "├── Warnings")
	section("", "WARNING")
	table.insert(blocks, "├── Info")
	section("", "INFO")
	table.insert(blocks, "├── Untested")
	section("", "NOT_TESTED")
	table.insert(blocks, "└── Recommendations")
	if #report.Recommendations == 0 then
		table.insert(blocks, "(none)")
	else
		for _, suggestion in report.Recommendations do
			table.insert(blocks, `- {suggestion}`)
		end
	end
	return table.concat(blocks, "\n")
end

local function jsonEscape(text: string): string
	local escaped = string.gsub(text, "\\", "\\\\")
	escaped = string.gsub(escaped, "\"", "\\\"")
	escaped = string.gsub(escaped, "\n", "\\n")
	escaped = string.gsub(escaped, "\r", "\\r")
	escaped = string.gsub(escaped, "\t", "\\t")
	return escaped
end

local function jsonString(text: string): string
	return "\"" .. jsonEscape(text) .. "\""
end

local function jsonField(name: string, value: string): string
	return "\"" .. name .. "\":" .. value
end

local function findingJson(finding: Finding): string
	return "{" .. table.concat({
		jsonField("id", jsonString(finding.Id)),
		jsonField("severity", jsonString(finding.Severity)),
		jsonField("type", jsonString(finding.Type)),
		jsonField("place", jsonString(finding.Place)),
		jsonField("locale", jsonString(finding.Locale)),
		jsonField("resolution", jsonString(finding.Resolution)),
		jsonField("scenario", jsonString(finding.Scenario)),
		jsonField("path", jsonString(finding.Path)),
		jsonField("className", jsonString(finding.ClassName)),
		jsonField("text", jsonString(finding.Text)),
		jsonField("key", jsonString(finding.Key)),
		jsonField("problem", jsonString(finding.Problem)),
		jsonField("suggestion", jsonString(finding.Suggestion)),
		jsonField("otherPath", jsonString(finding.OtherPath)),
	}, ",") .. "}"
end

local function findingsJson(findings: { Finding }, severity: string): string
	local parts: { string } = {}
	for _, finding in findings do
		if finding.Severity == severity then
			table.insert(parts, findingJson(finding))
		end
	end
	return "[" .. table.concat(parts, ",") .. "]"
end

local function mapJson(map: { [string]: number }): string
	local parts: { string } = {}
	for _, key in sortedKeys(map) do
		table.insert(parts, jsonString(key) .. ":" .. tostring(map[key]))
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

function UILocalizationAudit.formatJson(report: Report): string
	local summary = report.Summary
	local recommendations: { string } = {}
	for _, suggestion in report.Recommendations do
		table.insert(recommendations, jsonString(suggestion))
	end
	return "{" .. table.concat({
		jsonField("place", jsonString(report.Place)),
		jsonField("locale", jsonString(report.Locale)),
		jsonField("resolution", jsonString(report.Resolution)),
		jsonField("summary", "{" .. table.concat({
			jsonField("guiCount", tostring(summary.GuiCount)),
			jsonField("textCount", tostring(summary.TextCount)),
			jsonField("translationCount", tostring(summary.TranslationCount)),
			jsonField("errorCount", tostring(summary.ErrorCount)),
			jsonField("warningCount", tostring(summary.WarningCount)),
			jsonField("infoCount", tostring(summary.InfoCount)),
			jsonField("untestedCount", tostring(summary.UntestedCount)),
			jsonField("byLocale", mapJson(summary.ByLocale)),
			jsonField("byResolution", mapJson(summary.ByResolution)),
		}, ",") .. "}"),
		jsonField("errors", findingsJson(report.Findings, "ERROR")),
		jsonField("warnings", findingsJson(report.Findings, "WARNING")),
		jsonField("info", findingsJson(report.Findings, "INFO")),
		jsonField("untested", findingsJson(report.Findings, "NOT_TESTED")),
		jsonField("recommendations", "[" .. table.concat(recommendations, ",") .. "]"),
	}, ",") .. "}"
end

export type ScanRequest = {
	Context: Context,
	Nodes: { Node }?,
	Entries: { Entry }?,
	Untested: { UntestedItem }?,
	Stats: Stats?,
	IncludeLayout: boolean?,
	IncludeStrings: boolean?,
}

function UILocalizationAudit.scan(request: ScanRequest): Report
	local findings: { Finding } = {}
	if request.IncludeStrings ~= false and request.Entries ~= nil then
		for _, finding in UILocalizationAudit.stringFindings(request.Entries, request.Context) do
			table.insert(findings, finding)
		end
	end
	if request.IncludeLayout ~= false and request.Nodes ~= nil then
		for _, finding in UILocalizationAudit.layoutFindings(request.Nodes, request.Context) do
			table.insert(findings, finding)
		end
	end
	for _, item in request.Untested or {} do
		table.insert(findings, UILocalizationAudit.untestedFinding(item, request.Context))
	end
	local stats = request.Stats or {}
	if request.Entries ~= nil and stats.TranslationCount == nil then
		stats.TranslationCount = #request.Entries * #UILocalizationAudit.languagesOf(request.Entries)
	end
	return UILocalizationAudit.report(findings, stats, request.Context)
end

return UILocalizationAudit
