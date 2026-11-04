param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false
$suites = @(
	@{ Module = "src/ReplicatedStorage/Shared/RaidPartyRules.luau"; Test = "scripts/tests/raid-party-rules-test.luau" },
	@{ Module = "src/ReplicatedStorage/Shared/RaidSettlementRules.luau"; Test = "scripts/tests/raid-settlement-rules-test.luau" }
)
$failed = 0
foreach ($suite in $suites) {
	$source = [System.IO.File]::ReadAllText((Join-Path $root $suite.Module))
	$source = [regex]::Replace($source, "return\s+\w+\s*\z", "")
	$test = [System.IO.File]::ReadAllText((Join-Path $root $suite.Test))
	$runner = Join-Path $env:TEMP ([System.IO.Path]::GetFileNameWithoutExtension($suite.Test) + "-runner.luau")
	[System.IO.File]::WriteAllText($runner, $source + "`n" + $test, $utf8)
	& $Luau $runner
	if ($LASTEXITCODE -ne 0) { $failed += 1 }
}
if ($failed -gt 0) { exit 1 }
