param([Parameter(Mandatory = $true)][string]$Luau)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
function Read-Source([string]$path) { [IO.File]::ReadAllText((Join-Path $root $path)) }
$csv = Read-Source 'src/localization/KDefenceSimulator.csv'
$rojo = Read-Source 'src/localization/KDefenceSimulator.rojo.csv'
if ($csv -cne $rojo) { throw 'Upload and Rojo CSV content differ.' }
$rows = @(ConvertFrom-Csv $csv)
$languages = @('ja','id','vi','th','hi','es','pt')
if ($rows[0].PSObject.Properties.Name -notcontains 'pt') { throw 'Missing Portuguese column: pt' }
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
        if ($language -eq 'pt') {
            if (([regex]::Matches($value, '\\n')).Count -ne ([regex]::Matches($row.Source, '\\n')).Count) {
                throw "Portuguese line break mismatch: $($row.Key)"
            }
            if ($value -match '[\p{IsHangulSyllables}\p{IsCJKUnifiedIdeographs}]') { throw "Untranslated Portuguese: $($row.Key)" }
        }
    }
}
Write-Output "PASS: $($rows.Count) unique keys; $($languages.Count) languages complete; parameters and UTF-8 intact; Rojo matches upload."
$mock = Read-Source 'scripts/tests/localization-mock.luau'
$module = Read-Source 'src/ReplicatedStorage/Shared/Localization.luau'
$tests = Read-Source 'scripts/tests/localization-test.luau'
# Exercise every real Portuguese CSV value through the runtime module as well as
# the synthetic locale/fallback cases. Long strings preserve UTF-8 and literal \n.
function Luau-String([string]$value) {
    $equals = '='
    while ($value.Contains("]$equals]")) { $equals += '=' }
    return "[$equals[$value]$equals]"
}
$fixtures = foreach ($row in $rows) {
    '{ Key = ' + (Luau-String $row.Key) + ', Source = ' + (Luau-String $row.Source) + ', Values = { pt = ' + (Luau-String $row.pt) + ' } },'
}
$portugueseTests = Read-Source 'scripts/tests/localization-portuguese-test.luau'
$runner = "$mock`nlocal function loadLocalization()`n$module`nend`n$tests`nlocal portugueseEntries = {`n$($fixtures -join "`n")`n}`n$portugueseTests"
$path = Join-Path ([IO.Path]::GetTempPath()) ('localization-' + [guid]::NewGuid().ToString('N') + '.luau')
try {
    [IO.File]::WriteAllText($path, $runner, [Text.UTF8Encoding]::new($false))
    & $Luau $path
    if ($LASTEXITCODE -ne 0) { throw 'Localization runtime checks failed.' }
} finally { Remove-Item -LiteralPath $path -Force }
