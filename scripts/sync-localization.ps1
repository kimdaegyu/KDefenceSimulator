# NameKey / Localization CSV 키를 동기화합니다.
# - Table 데이터시트의 NameKey를 수집
# - KDefenceSimulator.csv에 없는 키는 Source, ko-kr = Key 로 추가 (기존 번역은 유지)
# - LocalizationKeys.luau 를 CSV 키 기준으로 재생성

$ErrorActionPreference = "Stop"

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$tableDir = Join-Path $repoRoot "src\ReplicatedStorage\Shared\Table"
$localizationCsvPath = Join-Path $repoRoot "src\localization\KDefenceSimulator.csv"
$localizationKeysPath = Join-Path $repoRoot "src\ReplicatedStorage\Shared\LocalizationKeys.luau"

$nameKeySheetFiles = @(
	"UnitDataSheet.csv",
	"GradeDataSheet.csv",
	"StageDataSheet.csv"
)

function Get-CsvRows($path) {
	$lines = Get-Content -Path $path -Encoding UTF8 | Where-Object {
		$_ -and ($_ -notmatch '^\s*#')
	}

	if ($lines.Count -lt 2) {
		return @()
	}

	$header = ($lines[0] -split ',') | ForEach-Object { $_.Trim() }
	$rows = @()

	for ($i = 1; $i -lt $lines.Count; $i++) {
		$values = $lines[$i] -split ',', -1
		$row = [ordered]@{}
		for ($c = 0; $c -lt $header.Count; $c++) {
			$value = if ($c -lt $values.Count) { $values[$c].Trim() } else { "" }
			$row[$header[$c]] = $value
		}
		$rows += [pscustomobject]$row
	}

	return $rows
}

function Get-NameKeysFromSheets {
	$keys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)

	foreach ($fileName in $nameKeySheetFiles) {
		$path = Join-Path $tableDir $fileName
		if (-not (Test-Path $path)) {
			Write-Warning "Missing sheet: $path"
			continue
		}

		foreach ($row in Get-CsvRows $path) {
			if ($row.PSObject.Properties.Name -contains "NameKey") {
				$nameKey = [string]$row.NameKey
				if (-not [string]::IsNullOrWhiteSpace($nameKey)) {
					[void]$keys.Add($nameKey.Trim())
				}
			}
		}
	}

	return $keys
}

function Get-ExistingLocalizationRows {
	if (-not (Test-Path $localizationCsvPath)) {
		throw "Localization CSV not found: $localizationCsvPath"
	}

	$lines = Get-Content -Path $localizationCsvPath -Encoding UTF8
	$headerLine = $null
	$dataLines = @()

	foreach ($line in $lines) {
		if ([string]::IsNullOrWhiteSpace($line)) {
			continue
		}
		if ($line -match '^\s*#') {
			continue
		}
		if ($null -eq $headerLine) {
			$headerLine = $line
			continue
		}
		$dataLines += $line
	}

	if ($null -eq $headerLine) {
		throw "Localization CSV header is missing."
	}

	$header = ($headerLine -split ',') | ForEach-Object { $_.Trim() }
	$keyIndex = [array]::IndexOf($header, "Key")
	if ($keyIndex -lt 0) {
		throw "Localization CSV must have a Key column."
	}

	$rowsByKey = [ordered]@{}
	foreach ($line in $dataLines) {
		$values = $line -split ',', -1
		while ($values.Count -lt $header.Count) {
			$values += ""
		}

		$key = $values[$keyIndex].Trim()
		if ([string]::IsNullOrWhiteSpace($key)) {
			continue
		}

		$row = [ordered]@{}
		for ($c = 0; $c -lt $header.Count; $c++) {
			$row[$header[$c]] = $values[$c]
		}
		$rowsByKey[$key] = $row
	}

	return @{
		Header = $header
		RowsByKey = $rowsByKey
	}
}

function New-PlaceholderRow($header, $key) {
	$row = [ordered]@{}
	foreach ($column in $header) {
		switch ($column) {
			"Key" { $row[$column] = $key }
			"Source" { $row[$column] = $key }
			"ko-kr" { $row[$column] = $key }
			default { $row[$column] = "" }
		}
	}
	return $row
}

function Write-TextFileWithRetry($path, $content) {
	$utf8NoBom = New-Object System.Text.UTF8Encoding $false
	$bytes = $utf8NoBom.GetBytes($content)
	$lastError = $null

	for ($attempt = 1; $attempt -le 8; $attempt++) {
		try {
			$stream = [System.IO.File]::Open(
				$path,
				[System.IO.FileMode]::Create,
				[System.IO.FileAccess]::Write,
				[System.IO.FileShare]::Read
			)
			try {
				$stream.Write($bytes, 0, $bytes.Length)
			}
			finally {
				$stream.Dispose()
			}
			return
		}
		catch {
			$lastError = $_
			Start-Sleep -Milliseconds (250 * $attempt)
		}
	}

	throw "Failed to write '$path': $lastError"
}

function Write-LocalizationCsv($header, $rowsByKey) {
	$sortedKeys = @($rowsByKey.Keys | Sort-Object)
	$lines = New-Object System.Collections.Generic.List[string]
	$lines.Add(($header -join ","))

	foreach ($key in $sortedKeys) {
		$row = $rowsByKey[$key]
		$values = foreach ($column in $header) {
			if ($row.Contains($column)) { $row[$column] } else { "" }
		}
		$lines.Add(($values -join ","))
	}

	Write-TextFileWithRetry $localizationCsvPath (($lines -join "`r`n") + "`r`n")
}

function ConvertTo-LuauNestedTable($keys) {
	# key path -> leaf string value
	$root = @{}

	foreach ($key in ($keys | Sort-Object)) {
		$parts = $key -split '\.'
		if ($parts.Count -lt 2) {
			Write-Warning "Skip invalid localization key (need at least 2 segments): $key"
			continue
		}

		$node = $root
		for ($i = 0; $i -lt $parts.Count - 1; $i++) {
			$part = $parts[$i]
			if (-not $node.ContainsKey($part)) {
				$node[$part] = @{}
			}
			$node = $node[$part]
		}

		$leaf = $parts[$parts.Count - 1]
		$node[$leaf] = $key
	}

	return $root
}

function Format-LuauTable($node, $indentLevel) {
	$indent = "`t" * $indentLevel
	$childIndent = "`t" * ($indentLevel + 1)
	$lines = New-Object System.Collections.Generic.List[string]

	foreach ($name in ($node.Keys | Sort-Object)) {
		$value = $node[$name]
		if ($value -is [hashtable]) {
			$lines.Add("$childIndent$name = {")
			foreach ($inner in (Format-LuauTable $value ($indentLevel + 1))) {
				$lines.Add($inner)
			}
			$lines.Add("$childIndent},")
		}
		else {
			$lines.Add("$childIndent$name = `"$value`",")
		}
	}

	return $lines
}

function Write-LocalizationKeys($keys) {
	$tree = ConvertTo-LuauNestedTable $keys
	$bodyLines = Format-LuauTable $tree 1

	$content = @"
--!strict
--[[
	LocalizationKeys
	역할: LocalizationTable Key 상수 모음.
	주의: scripts/sync-localization.ps1 이 자동 생성합니다. 수동 편집하지 마세요.
]]

local LocalizationKeys = {
$($bodyLines -join "`r`n")
}

return LocalizationKeys
"@

	Write-TextFileWithRetry $localizationKeysPath ($content.TrimEnd() + "`r`n")
}

$nameKeys = Get-NameKeysFromSheets
$existing = Get-ExistingLocalizationRows
$header = $existing.Header
$rowsByKey = $existing.RowsByKey

# Ensure required columns exist
foreach ($required in @("Key", "Source", "ko-kr")) {
	if ($header -notcontains $required) {
		throw "Localization CSV missing required column: $required"
	}
}

$addedKeys = @()
foreach ($key in ($nameKeys | Sort-Object)) {
	if (-not $rowsByKey.Contains($key)) {
		$rowsByKey[$key] = New-PlaceholderRow $header $key
		$addedKeys += $key
	}
}

$csvWriteError = $null
try {
	Write-LocalizationCsv $header $rowsByKey
}
catch {
	$csvWriteError = $_
	$fallbackCsvPath = Join-Path $repoRoot "src\localization\KDefenceSimulator.generated.csv"
	Write-Warning "Could not write '$localizationCsvPath' (file may be locked). Writing fallback: $fallbackCsvPath"
	$sortedKeys = @($rowsByKey.Keys | Sort-Object)
	$lines = New-Object System.Collections.Generic.List[string]
	$lines.Add(($header -join ","))
	foreach ($key in $sortedKeys) {
		$row = $rowsByKey[$key]
		$values = foreach ($column in $header) {
			if ($row.Contains($column)) { $row[$column] } else { "" }
		}
		$lines.Add(($values -join ","))
	}
	Write-TextFileWithRetry $fallbackCsvPath (($lines -join "`r`n") + "`r`n")
}

Write-LocalizationKeys @($rowsByKey.Keys)

Write-Host "Localization sync complete."
Write-Host "  CSV: $localizationCsvPath"
Write-Host "  Keys module: $localizationKeysPath"
Write-Host "  Total keys: $($rowsByKey.Count)"
if ($addedKeys.Count -gt 0) {
	Write-Host "  Added placeholders (Source/ko-kr = Key):"
	foreach ($key in $addedKeys) {
		Write-Host "    + $key"
	}
}
else {
	Write-Host "  No new NameKey placeholders needed."
}

if ($null -ne $csvWriteError) {
	Write-Warning "Original CSV write failed: $csvWriteError"
	Write-Warning "Close Studio/editors locking the file, then re-run or copy KDefenceSimulator.generated.csv over KDefenceSimulator.csv."
}
