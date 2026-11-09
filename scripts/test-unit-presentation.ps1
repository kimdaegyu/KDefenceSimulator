param([Parameter(Mandatory = $true)][string]$Luau)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
function Read-Source([string]$path) { [IO.File]::ReadAllText((Join-Path $root $path)) }
$rules = Read-Source 'src/ReplicatedStorage/Shared/Util/UnitPresentationRules.luau'
$tests = Read-Source 'scripts/tests/unit-presentation-rules-test.luau'
$source = @"
local Rules = (function()
$rules
end)()
$tests
"@
$path = Join-Path ([IO.Path]::GetTempPath()) ('presentation-' + [guid]::NewGuid().ToString('N') + '.luau')
try {
    [IO.File]::WriteAllText($path, $source, [Text.UTF8Encoding]::new($false))
    & $Luau $path
    if ($LASTEXITCODE -ne 0) { throw 'Presentation checks failed' }
} finally { Remove-Item -LiteralPath $path -Force }
