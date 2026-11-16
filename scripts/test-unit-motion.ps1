param([Parameter(Mandatory = $true)][string]$Luau)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path $PSScriptRoot -Parent
$chunks = [Collections.Generic.List[string]]::new()
$chunks.Add([IO.File]::ReadAllText((Join-Path $repoRoot 'scripts/tests/unit-motion-mock.luau')))
$modules = [ordered]@{
    Constants = 'src/ReplicatedStorage/Shared/IngameConstants.luau'
    Codec = 'src/ReplicatedStorage/Shared/Util/UnitMotionCodec.luau'
    MotionBuffer = 'src/ReplicatedStorage/Shared/Util/UnitMotionBuffer.luau'
    MovementProgress = 'src/ReplicatedStorage/Shared/Util/MovementProgress.luau'
    Enums = 'src/ReplicatedStorage/Shared/Enums.luau'
    CollisionRules = 'src/ReplicatedStorage/Shared/Util/CollisionRules.luau'
    BossRules = 'src/ReplicatedStorage/Shared/Util/BossRules.luau'
    Movement = 'src/ServerScriptService/Services/MovementService.luau'
    Service = 'src/ServerScriptService/Services/UnitMotionService.luau'
    RaidSpawnFacing = 'src/ReplicatedStorage/Shared/Util/RaidSpawnFacing.luau'
    Controller = 'src/ReplicatedStorage/Controllers/UnitMotionController.luau'
    ProjectileRemote = 'src/ReplicatedStorage/Shared/Util/ProjectileRemote.luau'
}
foreach ($entry in $modules.GetEnumerator()) {
    if ($entry.Key -eq 'Movement') {
        $chunks.Add('modules.UnitMotionCodec = Codec; modules.UnitMotionBuffer = MotionBuffer; modules.IngameConstants = Constants; modules.Enums = Enums; modules.MapLayoutUtil = {}; modules.CollisionRules = CollisionRules; modules.BossRules = BossRules')
    }
    $source = [IO.File]::ReadAllText((Join-Path $repoRoot $entry.Value))
    $chunks.Add("local $($entry.Key) = (function()`n$source`nend)()")
    if ($entry.Key -eq 'Constants') {
        $chunks.Add('modules.IngameConstants = Constants')
    }
    if ($entry.Key -eq 'RaidSpawnFacing') {
        $chunks.Add('modules.RaidSpawnFacing = RaidSpawnFacing')
    }
}
$chunks.Add([IO.File]::ReadAllText((Join-Path $repoRoot 'scripts/tests/unit-motion-test.luau')))
$runnerPath = Join-Path ([IO.Path]::GetTempPath()) ('unit-motion-' + [Guid]::NewGuid().ToString('N') + '.luau')
try {
    [IO.File]::WriteAllText($runnerPath, ($chunks -join "`n"), [Text.UTF8Encoding]::new($false))
    & $Luau $runnerPath
    if ($LASTEXITCODE -ne 0) { throw "Luau checks failed ($LASTEXITCODE)" }
} finally {
    Remove-Item -LiteralPath $runnerPath -Force
}
