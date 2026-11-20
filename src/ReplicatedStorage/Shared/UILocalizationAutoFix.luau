--!strict
--[[
	UILocalizationAutoFix
	역할: 진단 결과를 SAFE, REVIEW, MANUAL 로 나누고 SAFE 만 소스 수정 후보로 남깁니다.
	      PlayerGui 속성을 실행 중에 고치지 않습니다. 검증 전 성공으로 기록하지 않습니다.
]]

local TowerTierLabelLayout = require(script.Parent:WaitForChild("TowerTierLabelLayout"))

local UILocalizationAutoFix = {}

UILocalizationAutoFix.MaxAttempts = 2

export type Finding = {
	Id: string,
	Severity: string,
	Type: string,
	Path: string?,
	Key: string?,
	Text: string?,
	Place: string?,
	Locale: string?,
}

export type Fix = {
	Id: string,
	FindingId: string,
	Safety: string,
	Status: string,
	Action: string,
	File: string,
	Reason: string,
	Place: string,
	Locale: string,
	Path: string,
	Key: string,
	Attempts: number,
}

local TOWER_FILE = "src/ReplicatedStorage/Controllers/MainDeckUIController.luau"
local LAYOUT_TYPES = {
	TEXT_OVERFLOW = true,
	TEXT_CLIPPED = true,
	UI_OVERLAP = true,
	POTENTIAL_OVERLAP = true,
	OFFSCREEN = true,
	SAFE_AREA = true,
	TEXT_TOO_SMALL = true,
	LAYOUT_RISK = true,
}

local function textWidth(text: string): number
	local width = 0
	for _, code in utf8.codes(text) do
		local em = 0.55
		if code == 32 then
			em = 0.33
		elseif code > 127 then
			em = 1
		end
		width += em * TowerTierLabelLayout.TextSize
	end
	return width
end

local function isTowerTier(finding: Finding): boolean
	if finding.Key == "UI.HUD.TowerTier" then
		return true
	end
	local path = finding.Path or ""
	return string.find(path, "ExpGaugeContainer.LevelLabel", 1, true) ~= nil
		or string.find(path, "ExpGaugeContainer.TierBadge", 1, true) ~= nil
end

local function blankFix(finding: Finding, safety: string, status: string, action: string, file: string, reason: string): Fix
	return {
		Id = "FIX-" .. finding.Id,
		FindingId = finding.Id,
		Safety = safety,
		Status = status,
		Action = action,
		File = file,
		Reason = reason,
		Place = finding.Place or "",
		Locale = finding.Locale or "",
		Path = finding.Path or "",
		Key = finding.Key or "",
		Attempts = 0,
	}
end

function UILocalizationAutoFix.classify(finding: Finding): Fix
	local kind = finding.Type
	if kind == "NOT_TESTED" then
		return blankFix(finding, "MANUAL", "SKIPPED", "Leave untested screens unopened.", "", "An unopened screen is not a source edit.")
	end
	if LAYOUT_TYPES[kind] ~= true then
		return blankFix(
			finding,
			"MANUAL",
			"SKIPPED",
			"Do not change translation text.",
			"src/localization/KDefenceSimulator.csv",
			"Copy, placeholders, and encoding stay a manual localization edit."
		)
	end
	if kind == "OFFSCREEN" or kind == "SAFE_AREA" then
		return blankFix(finding, "REVIEW", "REVIEW_REQUIRED", "Review anchors and safe-area insets without moving the PC layout.", "", "A full reposition can disturb the existing PC layout.")
	end
	if kind == "TEXT_TOO_SMALL" then
		return blankFix(finding, "REVIEW", "REVIEW_REQUIRED", "Make room for the current font instead of shrinking it.", "", "Font shrinking is not an automatic fix.")
	end
	if kind == "POTENTIAL_OVERLAP" or kind == "LAYOUT_RISK" then
		return blankFix(finding, "REVIEW", "REVIEW_REQUIRED", "Review the spacing. Do not add a UIListLayout automatically.", "", "The overlap is not clear enough to edit the source.")
	end
	if isTowerTier(finding) then
		local panel = TowerTierLabelLayout.defaultPanelWidth()
		local caption = textWidth(finding.Text or "")
		if TowerTierLabelLayout.fitsText(caption, panel) then
			return blankFix(
				finding,
				"SAFE",
				"PENDING_VALIDATION",
				"Keep the tier number in a fixed badge and let the caption use the free width beside the exp gauge.",
				TOWER_FILE,
				"The caption fits without reducing the font or the exp gauge minimum. Re-audit before calling this fixed."
			)
		end
		return blankFix(
			finding,
			"REVIEW",
			"REVIEW_REQUIRED",
			"The caption still exceeds the free width beside the fixed badge and the exp gauge.",
			TOWER_FILE,
			"Using the remaining width is not enough, so this is not applied automatically."
		)
	end
	local key = finding.Key or ""
	if string.match(key, "^Area%.") ~= nil then
		return blankFix(finding, "REVIEW", "REVIEW_REQUIRED", "Confirm a runtime clip before editing stage-name layout.", "", "Stage names already shrink to fit. A static length difference is not edited automatically.")
	end
	if finding.Path == nil or finding.Path == "" then
		return blankFix(finding, "MANUAL", "SKIPPED", "Skip this finding.", "", "The GUI path does not map to a source file.")
	end
	return blankFix(finding, "MANUAL", "SKIPPED", "Skip this finding.", "", "This GUI path has no safe source mapping.")
end

function UILocalizationAutoFix.plan(findings: { Finding }): { Fix }
	local fixes: { Fix } = {}
	local seen: { [string]: boolean } = {}
	for _, finding in findings do
		if finding.Severity == "INFO" or finding.Severity == "NOT_TESTED" and finding.Type ~= "NOT_TESTED" then
			continue
		end
		if seen[finding.Id] then
			continue
		end
		seen[finding.Id] = true
		if finding.Severity == "ERROR" or finding.Severity == "WARNING" or finding.Type == "NOT_TESTED" then
			table.insert(fixes, UILocalizationAutoFix.classify(finding))
		end
	end
	return fixes
end

function UILocalizationAutoFix.safeFixes(fixes: { Fix }): { Fix }
	local safe: { Fix } = {}
	for _, fix in fixes do
		if fix.Safety == "SAFE" then
			table.insert(safe, fix)
		end
	end
	return safe
end

function UILocalizationAutoFix.commit(originalSource: string, editedSource: string, verified: boolean): (string, string)
	if verified then
		return editedSource, "FIXED_VERIFIED"
	end
	return originalSource, "FAILED_ROLLED_BACK"
end

export type Validation = {
	Visual: boolean?,
	Languages: boolean?,
	Resolutions: boolean?,
	Gameplay: boolean?,
	TextSizeBefore: number?,
	TextSizeAfter: number?,
}

export type PropertyRecord = {
	Path: string,
	Property: string,
	Value: string,
}

export type PropertyChange = {
	Path: string,
	Property: string,
	Before: string,
	After: string,
}

function UILocalizationAutoFix.compare(before: { PropertyRecord }, after: { PropertyRecord }): { PropertyChange }
	local previous: { [string]: string } = {}
	for _, record in before do
		previous[record.Path .. "\0" .. record.Property] = record.Value
	end
	local changes: { PropertyChange } = {}
	local seen: { [string]: boolean } = {}
	for _, record in after do
		local id = record.Path .. "\0" .. record.Property
		seen[id] = true
		local old = previous[id]
		if old ~= record.Value then
			table.insert(changes, {
				Path = record.Path,
				Property = record.Property,
				Before = if old ~= nil then old else "",
				After = record.Value,
			})
		end
	end
	for _, record in before do
		local id = record.Path .. "\0" .. record.Property
		if seen[id] ~= true then
			table.insert(changes, {
				Path = record.Path,
				Property = record.Property,
				Before = record.Value,
				After = "",
			})
		end
	end
	return changes
end

function UILocalizationAutoFix.evaluate(before: { Finding }, after: { Finding }?, applied: { Fix }, attempt: number, validation: Validation?): string
	if after == nil then
		return "PENDING_VALIDATION"
	end
	if attempt > UILocalizationAutoFix.MaxAttempts then
		return "FAILED_ROLLED_BACK"
	end
	local beforeErrors: { [string]: boolean } = {}
	local afterErrors: { [string]: boolean } = {}
	for _, finding in before do
		if finding.Severity == "ERROR" then
			beforeErrors[finding.Id] = true
		end
	end
	for _, finding in after do
		if finding.Severity == "ERROR" then
			afterErrors[finding.Id] = true
		end
	end
	for _, fix in applied do
		if afterErrors[fix.FindingId] then
			return "FAILED_ROLLED_BACK"
		end
	end
	for id in afterErrors do
		if beforeErrors[id] ~= true then
			return "FAILED_ROLLED_BACK"
		end
	end
	if validation == nil or validation.Visual ~= true or validation.Languages ~= true or validation.Resolutions ~= true or validation.Gameplay ~= true then
		return "PENDING_VALIDATION"
	end
	if validation.TextSizeBefore ~= nil and validation.TextSizeAfter ~= nil then
		if validation.TextSizeAfter + 2 < validation.TextSizeBefore or validation.TextSizeAfter < 12 then
			return "FAILED_ROLLED_BACK"
		end
	end
	return "FIXED_VERIFIED"
end

local function jsonString(text: string): string
	local escaped = string.gsub(text, "\\", "\\\\")
	escaped = string.gsub(escaped, "\"", "\\\"")
	escaped = string.gsub(escaped, "\n", "\\n")
	return "\"" .. escaped .. "\""
end

function UILocalizationAutoFix.format(fixes: { Fix }): string
	local lines = { "UI Localization Auto Fix", "SAFE edits are source changes. REVIEW and MANUAL are not applied." }
	local counts = { SAFE = 0, REVIEW = 0, MANUAL = 0 }
	for _, fix in fixes do
		counts[fix.Safety] = (counts[fix.Safety] or 0) + 1
		table.insert(lines, "")
		table.insert(lines, `Safety: {fix.Safety}`)
		table.insert(lines, `Status: {fix.Status}`)
		table.insert(lines, `File: {fix.File}`)
		table.insert(lines, `Path: {fix.Path}`)
		table.insert(lines, `Key: {fix.Key}`)
		table.insert(lines, `Action: {fix.Action}`)
		table.insert(lines, `Reason: {fix.Reason}`)
	end
	table.insert(lines, "")
	table.insert(lines, `SAFE {counts.SAFE or 0}, REVIEW {counts.REVIEW or 0}, MANUAL {counts.MANUAL or 0}`)
	return table.concat(lines, "\n")
end

function UILocalizationAutoFix.formatJson(fixes: { Fix }): string
	local items: { string } = {}
	for _, fix in fixes do
		table.insert(items, "{" .. table.concat({
			"\"id\":" .. jsonString(fix.Id),
			"\"findingId\":" .. jsonString(fix.FindingId),
			"\"safety\":" .. jsonString(fix.Safety),
			"\"status\":" .. jsonString(fix.Status),
			"\"action\":" .. jsonString(fix.Action),
			"\"file\":" .. jsonString(fix.File),
			"\"reason\":" .. jsonString(fix.Reason),
			"\"path\":" .. jsonString(fix.Path),
			"\"key\":" .. jsonString(fix.Key),
			"\"attempts\":" .. tostring(fix.Attempts),
		}, ",") .. "}")
	end
	return "{\"fixes\":[" .. table.concat(items, ",") .. "]}"
end

return UILocalizationAutoFix
