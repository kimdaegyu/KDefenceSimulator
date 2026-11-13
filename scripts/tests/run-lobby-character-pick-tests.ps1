param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false

$source = [System.IO.File]::ReadAllText((Join-Path $root "src\ReplicatedStorage\Shared\LobbyCharacterPick.luau"))
$source = [regex]::Replace($source, "return\s+\w+\s*\z", "")
$test = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "lobby-character-pick-test.luau"))
$runner = Join-Path $env:TEMP "lobby-character-pick-runner.luau"
[System.IO.File]::WriteAllText($runner, ($source + "`n" + $test), $utf8)
& $Luau $runner
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
exit 0
