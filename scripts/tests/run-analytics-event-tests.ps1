param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false
$chunks = New-Object System.Collections.Generic.List[string]
foreach ($relative in @(
	"src/ReplicatedStorage/Shared/AnalyticsEventConfig.luau",
	"src/ReplicatedStorage/Shared/AnalyticsEventRules.luau"
)) {
	$source = [System.IO.File]::ReadAllText((Join-Path $root $relative))
	$source = [regex]::Replace($source, "return\s+\w+\s*\z", "")
	$source = [regex]::Replace($source, "(?m)^local\s+\w+\s*=\s*require\(.*\)\s*$", "")
	$chunks.Add($source)
}
$chunks.Add([System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "analytics-event-rules-test.luau")))
$runner = Join-Path $env:TEMP "analytics-event-rules-runner.luau"
[System.IO.File]::WriteAllText($runner, ($chunks -join "`n"), $utf8)
& $Luau $runner
exit $LASTEXITCODE
