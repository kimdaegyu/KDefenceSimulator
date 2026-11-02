param([Parameter(Mandatory = $true)][string]$Luau)
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path $PSScriptRoot -Parent
$manager = [IO.File]::ReadAllText((Join-Path $repoRoot 'src/ReplicatedStorage/Controllers/SoundManager.luau'))
$budget = [IO.File]::ReadAllText((Join-Path $repoRoot 'src/ReplicatedStorage/Shared/Util/SoundVoiceBudget.luau'))
$mock = [IO.File]::ReadAllText((Join-Path $repoRoot 'scripts/tests/melee-sound-test.luau'))
function Read-Section([string]$Start, [string]$End) {
    $a = $manager.IndexOf($Start)
    $b = $manager.IndexOf($End, $a + $Start.Length)
    if ($a -lt 0 -or $b -le $a) { throw 'SoundManager test extraction anchors changed' }
    return $manager.Substring($a, $b - $a)
}
$playSfx = Read-Section 'function SoundManager.playSfx(' 'function SoundManager.playSoundRow('
$playAttack = Read-Section 'local function playAttack(' 'local function unbindModel('
$scriptText = "local SoundVoiceBudget = (function()`n$budget`nend)()`n" + $mock.Replace('-- INSERT PRODUCTION FUNCTIONS', "$playSfx`n$playAttack")
$runner = Join-Path ([IO.Path]::GetTempPath()) ('melee-sound-' + [Guid]::NewGuid().ToString('N') + '.luau')
try {
    [IO.File]::WriteAllText($runner, $scriptText, [Text.UTF8Encoding]::new($false))
    & $Luau $runner
    if ($LASTEXITCODE -ne 0) { throw 'Melee sound regression checks failed' }
} finally { Remove-Item -LiteralPath $runner -Force }
