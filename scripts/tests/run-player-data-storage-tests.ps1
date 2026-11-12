param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false
$chunks = New-Object System.Collections.Generic.List[string]
foreach ($relative in @(
	"src/ReplicatedStorage/Shared/PlayerDataStorageCodec.luau",
	"src/ServerScriptService/Services/PlayerDataBackup.luau"
)) {
	$source = [System.IO.File]::ReadAllText((Join-Path $root $relative))
	$source = [regex]::Replace($source, "return\s+\w+\s*\z", "")
	$chunks.Add($source)
}
$chunks.Add([System.IO.File]::ReadAllText((Join-Path $root "scripts/tests/player-data-storage-codec-test.luau")))
$runner = Join-Path $env:TEMP "player-data-storage-codec-runner.luau"
[System.IO.File]::WriteAllText($runner, ($chunks -join "`n"), $utf8)
& $Luau $runner
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$gateSource = [System.IO.File]::ReadAllText((Join-Path $root "src/ServerScriptService/Services/PlayerDataSaveGate.luau"))
$gateSource = [regex]::Replace($gateSource, "return\s+\w+\s*\z", "")
$gateTest = [System.IO.File]::ReadAllText((Join-Path $root "scripts/tests/player-data-save-gate-test.luau"))
$gateRunner = Join-Path $env:TEMP "player-data-save-gate-runner.luau"
[System.IO.File]::WriteAllText($gateRunner, ($gateSource + "`n" + $gateTest), $utf8)
& $Luau $gateRunner
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$raceTest = [System.IO.File]::ReadAllText((Join-Path $root "scripts/tests/player-data-save-race-test.luau"))
$raceRunner = Join-Path $env:TEMP "player-data-save-race-runner.luau"
[System.IO.File]::WriteAllText($raceRunner, $raceTest, $utf8)
& $Luau $raceRunner
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
