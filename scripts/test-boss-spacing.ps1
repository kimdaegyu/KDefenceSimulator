param([Parameter(Mandatory = $true)][string]$Luau)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
function Read-Source([string]$path) { [IO.File]::ReadAllText((Join-Path $root $path)) }
$chunks = [Collections.Generic.List[string]]::new()
$chunks.Add((Read-Source 'scripts/tests/unit-motion-mock.luau'))
foreach ($entry in ([ordered]@{
    IngameConstants = 'src/ReplicatedStorage/Shared/IngameConstants.luau'
    Enums = 'src/ReplicatedStorage/Shared/Enums.luau'
    CollisionRules = 'src/ReplicatedStorage/Shared/Util/CollisionRules.luau'
    BossRules = 'src/ReplicatedStorage/Shared/Util/BossRules.luau'
}).GetEnumerator()) {
    $chunks.Add("modules.$($entry.Key) = (function()`n$(Read-Source $entry.Value)`nend)()")
}
$chunks.Add('modules.MapLayoutUtil = {}; local BossRules = modules.BossRules')
$chunks.Add("local Movement = (function()`n$(Read-Source 'src/ServerScriptService/Services/MovementService.luau')`nend)()")
$chunks.Add((Read-Source 'scripts/tests/boss-rules-test.luau'))
$chunks.Add((Read-Source 'scripts/tests/boss-spacing-test.luau'))
$path = Join-Path ([IO.Path]::GetTempPath()) ('boss-spacing-' + [guid]::NewGuid().ToString('N') + '.luau')
try {
    [IO.File]::WriteAllText($path, ($chunks -join "`n"), [Text.UTF8Encoding]::new($false))
    & $Luau $path
    if ($LASTEXITCODE -ne 0) { throw 'Boss spacing checks failed' }
} finally { Remove-Item -LiteralPath $path -Force }
