param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false
$source = [regex]::Replace(
	[System.IO.File]::ReadAllText((Join-Path $root "src/ReplicatedStorage/Shared/GamePlaceSessionRules.luau")),
	"return\s+\w+\s*\z",
	""
)
$test = [System.IO.File]::ReadAllText((Join-Path $root "scripts/tests/game-place-session-rules-test.luau"))
$runner = Join-Path $env:TEMP "game-place-session-rules-runner.luau"
[System.IO.File]::WriteAllText($runner, ($source + "`n" + $test), $utf8)
& $Luau $runner
exit $LASTEXITCODE
