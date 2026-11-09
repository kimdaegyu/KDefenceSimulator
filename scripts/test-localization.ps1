param([Parameter(Mandatory = $true)][string]$Luau)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
function Read-Source([string]$path) { [IO.File]::ReadAllText((Join-Path $root $path)) }
$csv = Read-Source 'src/localization/KDefenceSimulator.csv'
$rojo = Read-Source 'src/localization/KDefenceSimulator.rojo.csv'
if ($csv -cne $rojo) { throw 'Upload and Rojo CSV content differ.' }
$rows = @(ConvertFrom-Csv $csv)
$languages = @('ja','id','vi','th','hi','es')
$keys = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($row in $rows) {
    if (-not $keys.Add($row.Key)) { throw "Duplicate key: $($row.Key)" }
    $sourceParameters = (([regex]::Matches($row.Source, '\{[^{}]+\}') | ForEach-Object Value | Sort-Object) -join '|')
    foreach ($language in $languages) {
        $value = $row.$language
        if ([string]::IsNullOrWhiteSpace($value)) { throw "Empty translation: $($row.Key) / $language" }
        $parameters = (([regex]::Matches($value, '\{[^{}]+\}') | ForEach-Object Value | Sort-Object) -join '|')
        if ($sourceParameters -cne $parameters) { throw "Parameter mismatch: $($row.Key) / $language" }
        if ($value.Contains([char]0xFFFD)) { throw "Broken encoding: $($row.Key) / $language" }
    }
}
Write-Output "PASS: $($rows.Count) unique keys; 6 languages complete; parameters and UTF-8 intact; Rojo matches upload."
$mock = Read-Source 'scripts/tests/localization-mock.luau'
$module = Read-Source 'src/ReplicatedStorage/Shared/Localization.luau'
$tests = Read-Source 'scripts/tests/localization-test.luau'
$runner = "$mock`nlocal function loadLocalization()`n$module`nend`n$tests"
$path = Join-Path ([IO.Path]::GetTempPath()) ('localization-' + [guid]::NewGuid().ToString('N') + '.luau')
try {
    [IO.File]::WriteAllText($path, $runner, [Text.UTF8Encoding]::new($false))
    & $Luau $path
    if ($LASTEXITCODE -ne 0) { throw 'Localization runtime checks failed.' }
} finally { Remove-Item -LiteralPath $path -Force }
