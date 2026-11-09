param([Parameter(Mandatory = $true)][string]$Luau)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
function Read-Source([string]$path) { [IO.File]::ReadAllText((Join-Path $root $path)) }
$mock = Read-Source 'scripts/tests/unit-motion-mock.luau'
$constants = Read-Source 'src/ReplicatedStorage/Shared/IngameConstants.luau'
$stats = Read-Source 'src/ReplicatedStorage/Shared/Util/CombatDiagnosticStats.luau'
$diagnostics = Read-Source 'src/ReplicatedStorage/Shared/Util/CombatDiagnostics.luau'
$tests = Read-Source 'scripts/tests/combat-diagnostics-test.luau'
$source = @"
$mock
local constants = (function()
$constants
end)()
modules.IngameConstants = constants
local stats = (function()
$stats
end)()
modules.CombatDiagnosticStats = stats
child(util,'CombatDiagnosticStats','ModuleScript')
local script = {Parent=util}
local function loadDiagnostics()
$diagnostics
end
$tests
"@
$path = Join-Path ([IO.Path]::GetTempPath()) ('diagnostics-' + [guid]::NewGuid().ToString('N') + '.luau')
try {
    [IO.File]::WriteAllText($path, $source, [Text.UTF8Encoding]::new($false))
    & $Luau $path
    if ($LASTEXITCODE -ne 0) { throw 'Diagnostics checks failed' }
} finally { Remove-Item -LiteralPath $path -Force }
