param([Parameter(Mandatory = $true)][string]$Luau)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$mock = [IO.File]::ReadAllText((Join-Path $root 'scripts/tests/unit-motion-mock.luau'))
$facing = [IO.File]::ReadAllText((Join-Path $root 'src/ReplicatedStorage/Shared/Util/RaidSpawnFacing.luau'))
$tests = [IO.File]::ReadAllText((Join-Path $root 'scripts/tests/raid-spawn-facing-test.luau'))
$source = @"
$mock
local RaidSpawnFacing = (function()
$facing
end)()
$tests
"@
$path = Join-Path ([IO.Path]::GetTempPath()) ('raid-facing-' + [guid]::NewGuid().ToString('N') + '.luau')
try {
    [IO.File]::WriteAllText($path, $source, [Text.UTF8Encoding]::new($false))
    & $Luau $path
    if ($LASTEXITCODE -ne 0) { throw 'Raid spawn facing checks failed' }
} finally { Remove-Item -LiteralPath $path -Force }
