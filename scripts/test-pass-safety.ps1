param([Parameter(Mandatory = $true)][string]$Luau)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$source = [IO.File]::ReadAllText((Join-Path $root 'scripts/tests/pass-safety-test.luau'))
foreach ($entry in @(
    @('PASS_DATA', 'src/ReplicatedStorage/Shared/Data/PassData.luau'),
    @('PASS_MAIN', 'src/ReplicatedStorage/Shared/Data/PassMainData.luau'),
    @('PROGRESS', 'src/ReplicatedStorage/Shared/PassProgress.luau'),
    @('SERVICE', 'src/ServerScriptService/Services/PassService.luau')
)) {
    $source = $source.Replace('-- INSERT_' + $entry[0], [IO.File]::ReadAllText((Join-Path $root $entry[1])))
}
$path = Join-Path ([IO.Path]::GetTempPath()) ('pass-safety-' + [guid]::NewGuid().ToString('N') + '.luau')
try {
    [IO.File]::WriteAllText($path, $source, [Text.UTF8Encoding]::new($false))
    & $Luau $path
    if ($LASTEXITCODE -ne 0) { throw 'Pass safety tests failed' }
} finally { Remove-Item -LiteralPath $path -Force }
