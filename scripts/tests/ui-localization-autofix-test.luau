--!strict

local Audit = UILocalizationAudit

local passed = 0
local failures = 0

local function check(condition: boolean, message: string)
	if condition then
		passed += 1
	else
		failures += 1
		print("FAIL " .. message)
	end
end

local panel = TowerTierLabelLayout.defaultPanelWidth()
check(panel == 676, "eight deck slots make a 676 px panel")
check(TowerTierLabelLayout.TextSize == 20, "tower tier font size stays 20")
check(TowerTierLabelLayout.BadgeWidth == 40, "tier number badge stays 40 px")
check(Audit.estimateTextWidth("10", 20) <= TowerTierLabelLayout.BadgeWidth, "two digits fit in the fixed badge")

local legacy = Audit.estimateTextWidth("Categoria da torre 10", 20)
check(legacy > TowerTierLabelLayout.LegacyWidth * 1.5, "the old 107 px label still overflows the combined portuguese line")

local captions = {
	"Tower Tier",
	"타워 티어",
	"タワーティア",
	"Tier Menara",
	"Bậc Tháp",
	"ขั้นหอคอย",
	"टावर टियर",
	"Categoría de torre",
	"Categoria da torre",
}
for _, caption in captions do
	local width = Audit.estimateTextWidth(caption, TowerTierLabelLayout.TextSize)
	check(TowerTierLabelLayout.fitsText(width, panel), "caption fits beside the badge: " .. caption)
end

local portuguese = Audit.estimateTextWidth("Categoria da torre", 20)
local desired = math.max(TowerTierLabelLayout.MinCaption, math.ceil(portuguese + TowerTierLabelLayout.HorizontalPadding))
local placed = TowerTierLabelLayout.place(desired, panel)
check(placed.Fits, "portuguese caption placement keeps the exp gauge")
check(placed.TextSize == 20, "placement does not change the font size")
check(placed.GaugeX + TowerTierLabelLayout.MinGauge <= panel + 0.5, "exp gauge keeps its minimum width")
check(placed.BadgeX >= TowerTierLabelLayout.Left + placed.CaptionWidth, "badge starts after the caption")

local huge = string.rep("W", 80)
local towerFinding = {
	Id = "ULA-TIER",
	Severity = "ERROR",
	Type = "TEXT_OVERFLOW",
	Key = "UI.HUD.TowerTier",
	Path = "PlayerGui.MainDeckScreenGui.MainDeckUI.ExpGaugeContainer.LevelLabel",
	Text = "Categoria da torre",
	Place = "Lobby",
	Locale = "pt-BR",
}
local hugeFinding = {
	Id = "ULA-HUGE",
	Severity = "ERROR",
	Type = "TEXT_OVERFLOW",
	Key = "UI.HUD.TowerTier",
	Path = towerFinding.Path,
	Text = huge,
}
local stageFinding = {
	Id = "ULA-STAGE",
	Severity = "WARNING",
	Type = "TEXT_CLIPPED",
	Key = "Area.Area3.Name",
	Path = "PlayerGui.AreaNameSign",
	Text = "Cidadela da Apatia",
}
local mobileFinding = {
	Id = "ULA-MOBILE",
	Severity = "ERROR",
	Type = "OFFSCREEN",
	Path = "PlayerGui.MainDeckScreenGui.SomeButton",
	Text = "",
}
local copyFinding = {
	Id = "ULA-COPY",
	Severity = "WARNING",
	Type = "LONG_TRANSLATION",
	Key = "UI.RewardFly.TestBanner",
	Path = "",
	Text = "A very long translated sentence",
}
local unknownFinding = {
	Id = "ULA-UNKNOWN",
	Severity = "ERROR",
	Type = "UI_OVERLAP",
	Path = "PlayerGui.Somewhere.Label",
	Text = "Other",
}

local safe = UILocalizationAutoFix.classify(towerFinding)
check(safe.Safety == "SAFE", "portuguese tower tier is a safe source fix")
check(safe.Status == "PENDING_VALIDATION", "a safe plan is not a success before re-audit")
check(safe.File == "src/ReplicatedStorage/Controllers/MainDeckUIController.luau", "safe fix names the deck controller")
check(string.find(safe.Action, "UIListLayout", 1, true) == nil, "safe fix does not insert a list layout")

check(UILocalizationAutoFix.classify(hugeFinding).Safety == "REVIEW", "a caption with no free width is not applied")
check(UILocalizationAutoFix.classify(stageFinding).Safety == "REVIEW", "stage names are review unless a measured fix exists")
check(UILocalizationAutoFix.classify(stageFinding).Status == "REVIEW_REQUIRED", "stage names are not applied")
check(UILocalizationAutoFix.classify(mobileFinding).Safety == "REVIEW", "offscreen layout is not auto applied")
check(UILocalizationAutoFix.classify(copyFinding).Safety == "MANUAL", "translation length is not an automatic copy edit")
check(UILocalizationAutoFix.classify(copyFinding).Status == "SKIPPED", "translation findings are skipped")
check(UILocalizationAutoFix.classify(unknownFinding).Safety == "MANUAL", "an unmapped GUI path is not safe")

local fixes = UILocalizationAutoFix.plan({ towerFinding, towerFinding, stageFinding, copyFinding, unknownFinding })
check(#fixes == 4, "duplicate findings make one fix")
check(#UILocalizationAutoFix.safeFixes(fixes) == 1, "only the safe fix is eligible to apply")

local original = "caption-and-number"
local edited = "caption-plus-badge"
local fullCheck = {
	Visual = true,
	Languages = true,
	Resolutions = true,
	Gameplay = true,
	TextSizeBefore = 20,
	TextSizeAfter = 20,
}
local cleared = UILocalizationAutoFix.evaluate({ towerFinding }, {}, UILocalizationAutoFix.safeFixes(fixes), 1, fullCheck)
check(cleared == "FIXED_VERIFIED", "re-audit with the error gone is verified")
local kept, keptStatus = UILocalizationAutoFix.commit(original, edited, cleared == "FIXED_VERIFIED")
check(kept == edited and keptStatus == "FIXED_VERIFIED", "a verified edit is kept")

local stillThere = UILocalizationAutoFix.evaluate({ towerFinding }, { towerFinding }, UILocalizationAutoFix.safeFixes(fixes), 1)
check(stillThere == "FAILED_ROLLED_BACK", "an error that remains rolls back")
local restored, restoredStatus = UILocalizationAutoFix.commit(original, edited, false)
check(restored == original and restoredStatus == "FAILED_ROLLED_BACK", "rollback restores the previous source")

local newError = {
	Id = "ULA-NEW",
	Severity = "ERROR",
	Type = "UI_OVERLAP",
	Path = "PlayerGui.MainDeckScreenGui.MainDeckUI.ExpGaugeContainer.ExpLabel",
	Text = "0 / 1",
}
check(
	UILocalizationAutoFix.evaluate({ towerFinding }, { newError }, UILocalizationAutoFix.safeFixes(fixes), 1) == "FAILED_ROLLED_BACK",
	"a new error rolls the fix back"
)
check(UILocalizationAutoFix.evaluate({ towerFinding }, nil, UILocalizationAutoFix.safeFixes(fixes), 1) == "PENDING_VALIDATION", "missing re-audit is not success")
check(UILocalizationAutoFix.evaluate({ towerFinding }, {}, UILocalizationAutoFix.safeFixes(fixes), 1) == "PENDING_VALIDATION", "unchecked visual and device conditions stay pending")
check(UILocalizationAutoFix.evaluate({ towerFinding }, {}, UILocalizationAutoFix.safeFixes(fixes), 2, fullCheck) == "FIXED_VERIFIED", "the second attempt can still verify")
check(UILocalizationAutoFix.evaluate({ towerFinding }, {}, UILocalizationAutoFix.safeFixes(fixes), 3, fullCheck) == "FAILED_ROLLED_BACK", "a third attempt stops")
local shrunk = {
	Visual = true,
	Languages = true,
	Resolutions = true,
	Gameplay = true,
	TextSizeBefore = 20,
	TextSizeAfter = 11,
}
check(UILocalizationAutoFix.evaluate({ towerFinding }, {}, UILocalizationAutoFix.safeFixes(fixes), 1, shrunk) == "FAILED_ROLLED_BACK", "a large text shrink is not a success")
local portugueseBox = math.ceil(TowerTierLabelLayout.estimateWidth("Categoria da torre", 20) + TowerTierLabelLayout.HorizontalPadding)
check(portugueseBox > TowerTierLabelLayout.LegacyWidth, "portuguese caption box is wider than the old 107 px label")
local compared = UILocalizationAutoFix.compare({
	{ Path = towerFinding.Path, Property = "Size.X", Value = "107" },
	{ Path = towerFinding.Path, Property = "TextSize", Value = "20" },
}, {
	{ Path = towerFinding.Path, Property = "Size.X", Value = tostring(portugueseBox) },
	{ Path = towerFinding.Path, Property = "TextSize", Value = "20" },
})
check(#compared == 1 and compared[1].Property == "Size.X", "compare reports only the property that changed")
check(compared[1].Before == "107" and compared[1].After == tostring(portugueseBox), "compare keeps the old and new caption width")

local encoded = UILocalizationAutoFix.formatJson(fixes)
check(string.find(encoded, "MainDeckUIController", 1, true) ~= nil, "fix plan json names the source file")
check(string.find(UILocalizationAutoFix.format(fixes), "SAFE", 1, true) ~= nil, "fix plan text marks the safe item")

print(`ui localization auto fix: {passed} passed, {failures} failed`)
if failures > 0 then
	error("ui localization auto fix test failed")
end
