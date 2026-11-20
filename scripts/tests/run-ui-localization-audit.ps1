param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false

function Read-Module([string]$relative) {
	$source = [System.IO.File]::ReadAllText((Join-Path $root $relative))
	$source = [regex]::Replace($source, "return\s+\w+\s*\z", "")
	$source = [regex]::Replace($source, "(?m)^local\s+\w+\s*=\s*require\(.*\)\s*$", "")
	return $source
}

$controller = [System.IO.File]::ReadAllText((Join-Path $root "src\ReplicatedStorage\Controllers\UILocalizationAuditController.luau"))
if ($controller -notmatch "RunService:IsStudio\(\)") { throw "Audit controller must stay Studio-only." }
if ($controller -match 'GetService\("DataStoreService"\)|GetService\("MarketplaceService"\)|:PromptPurchase\(') { throw "Audit controller must not touch saved data or purchases." }
if ($controller -notmatch "Generate fix plan") { throw "Studio panel must be able to print a fix plan." }
$deck = [System.IO.File]::ReadAllText((Join-Path $root "src\ReplicatedStorage\Controllers\MainDeckUIController.luau"))
if ($deck -match "TierBadge|TierCaption|TowerTierLabelLayout") { throw "Live deck UI must keep the original tower tier control." }
if ($deck -notmatch 'prefix\} \{towerTier\}') { throw "Tower tier text must stay on the original label." }
if ($deck -match "UILocalizationAudit") { throw "Live deck UI must not load the audit." }
$lobby = [System.IO.File]::ReadAllText((Join-Path $root "places\Lobby\src\client\LobbyInit.client.luau"))
$game = [System.IO.File]::ReadAllText((Join-Path $root "src\StarterPlayer\StarterPlayerScripts\Client\ClientBootstrap.client.luau"))
if ($lobby -notmatch "IsStudio\(\)") { throw "Lobby must load the audit only in Studio." }
if ($game -notmatch "IsStudio\(\)") { throw "Game must load the audit only in Studio." }

$runner = Join-Path $env:TEMP "ui-localization-audit-runner.luau"
$chunks = @(
	(Read-Module "src\ReplicatedStorage\Shared\CsvParser.luau"),
	(Read-Module "src\ReplicatedStorage\Shared\TowerTierLabelLayout.luau"),
	(Read-Module "src\ReplicatedStorage\Shared\UILocalizationAudit.luau"),
	[System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "ui-localization-audit-test.luau"))
)
[System.IO.File]::WriteAllText($runner, ($chunks -join "`n"), $utf8)
& $Luau $runner
if ($LASTEXITCODE -ne 0) { throw "UI localization audit unit checks failed." }

$fixRunner = Join-Path $env:TEMP "ui-localization-autofix-runner.luau"
$fixChunks = @(
	(Read-Module "src\ReplicatedStorage\Shared\CsvParser.luau"),
	(Read-Module "src\ReplicatedStorage\Shared\TowerTierLabelLayout.luau"),
	(Read-Module "src\ReplicatedStorage\Shared\UILocalizationAudit.luau"),
	(Read-Module "src\ReplicatedStorage\Shared\UILocalizationAutoFix.luau"),
	[System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "ui-localization-autofix-test.luau"))
)
[System.IO.File]::WriteAllText($fixRunner, ($fixChunks -join "`n"), $utf8)
& $Luau $fixRunner
if ($LASTEXITCODE -ne 0) { throw "UI localization auto fix checks failed." }

function Convert-LuauString([string]$value) {
	$equals = "="
	while ($value.Contains("]$equals]")) { $equals += "=" }
	return "[$equals[$value]$equals]"
}

$csv = [System.IO.File]::ReadAllText((Join-Path $root "src\localization\KDefenceSimulator.csv"))
$csvLiteral = Convert-LuauString $csv
$static = @"
local entries = UILocalizationAudit.entriesFromCsv($csvLiteral)
local report = UILocalizationAudit.scan({
	Context = { Place = "Lobby", Locale = "pt-BR", Resolution = "csv", Scenario = "translations" },
	Entries = entries,
	IncludeLayout = false,
	Stats = { TranslationCount = #entries * #UILocalizationAudit.languagesOf(entries) },
})
local towerErrors = 0
local stageError = false
for _, finding in report.Findings do
	if finding.Key == "UI.HUD.TowerTier" and finding.Severity == "ERROR" then
		towerErrors += 1
	end
	if finding.Key == "Area.Area3.Name" and finding.Severity == "ERROR" and (finding.Type == "TEXT_OVERFLOW" or finding.Type == "UI_OVERLAP" or finding.Type == "TEXT_CLIPPED") then
		stageError = true
	end
end
if towerErrors > 0 then
	error("UI.HUD.TowerTier still has a layout error after the caption and badge split")
end
if stageError then
	error("Real CSV flagged Cidadela da Apatia as a fixed-layout collision")
end
local summary = report.Summary
print(string.format(
	"csv audit: gui %d, translations %d, errors %d, warnings %d, info %d, untested %d",
	summary.GuiCount,
	summary.TranslationCount,
	summary.ErrorCount,
	summary.WarningCount,
	summary.InfoCount,
	summary.UntestedCount
))
print("csv problems by locale: " .. UILocalizationAudit.format(report):match("Problems by locale: [^\n]+"))
"@

$staticRunner = Join-Path $env:TEMP "ui-localization-audit-csv.luau"
[System.IO.File]::WriteAllText($staticRunner, ((Read-Module "src\ReplicatedStorage\Shared\CsvParser.luau") + "`n" + (Read-Module "src\ReplicatedStorage\Shared\TowerTierLabelLayout.luau") + "`n" + (Read-Module "src\ReplicatedStorage\Shared\UILocalizationAudit.luau") + "`n" + $static), $utf8)
& $Luau $staticRunner
if ($LASTEXITCODE -ne 0) { throw "UI localization CSV audit failed." }
