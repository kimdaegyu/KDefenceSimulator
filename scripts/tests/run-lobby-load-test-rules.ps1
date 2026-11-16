param(
	[string]$Luau = (Join-Path $env:TEMP "luau-cli\luau.exe")
)
$ErrorActionPreference = "Stop"
$root = Resolve-Path (Join-Path $PSScriptRoot "..\..")
$utf8 = New-Object System.Text.UTF8Encoding $false

$constants = [System.IO.File]::ReadAllText((Join-Path $root "src\ReplicatedStorage\Shared\IngameConstants.luau"))
$blockStart = $constants.IndexOf("IngameConstants.LobbyLoadTest = {")
if ($blockStart -lt 0) { throw "LobbyLoadTest settings were not added to IngameConstants" }
$blockEnd = $constants.IndexOf("} :: LobbyLoadTestConstants", $blockStart)
if ($blockEnd -lt 0) { throw "LobbyLoadTest settings block is incomplete" }
$block = $constants.Substring($blockStart, $blockEnd - $blockStart)
$required = @(
	"Enabled = false",
	"Count = 45",
	"TowerTierMin = 1",
	"TowerTierMax = 10",
	"AuraPowerMin = 1",
	"AuraPowerMax = 20",
	'AuraType = "Random"',
	"Seed = 20261116",
	'PlacementMode = "Dispersed"',
	"MovementEnabled = false",
	"MoveRadius = 12",
	"SpawnInterval = 0.05"
)
foreach ($line in $required) {
	if ($block.IndexOf($line) -lt 0) { throw "LobbyLoadTest settings missing: $line" }
}

$source = [System.IO.File]::ReadAllText((Join-Path $root "src\ReplicatedStorage\Shared\LobbyLoadTestRules.luau"))
$source = [regex]::Replace($source, "return\s+\w+\s*\z", "")
$test = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot "lobby-load-test-rules-test.luau"))
$runner = Join-Path $env:TEMP "lobby-load-test-rules-runner.luau"
[System.IO.File]::WriteAllText($runner, ($source + "`n" + $test), $utf8)
& $Luau $runner
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
exit 0
