# NameKey / DescKey / TitleKey / Localization CSV 키를 동기화합니다.
# - Table 데이터시트(생성된 *Sheet.txt)의 *Key 컬럼을 수집
# - KDefenceSimulator.csv에 없는 키는 Source, ko-kr = Key 로 추가 (기존 번역은 유지)
# - LocalizationKeys.luau 를 CSV 키 기준으로 재생성
# - KDefenceSimulator.csv 는 UTF-8 BOM (Excel 한글 호환)
# - KDefenceSimulator.rojo.csv 는 UTF-8 no BOM (Rojo LocalizationTable — BOM 이 Key 헤더를 깨뜨림)
# - 한글이 깨진 CP949(ANSI) 파일은 읽을 때 UTF-8 로 변환합니다.

$ErrorActionPreference = "Stop"

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$tableDir = Join-Path $repoRoot "src\ReplicatedStorage\Shared\Table"
$localizationCsvPath = Join-Path $repoRoot "src\localization\KDefenceSimulator.csv"
$localizationRojoCsvPath = Join-Path $repoRoot "src\localization\KDefenceSimulator.rojo.csv"
$localizationKeysPath = Join-Path $repoRoot "src\ReplicatedStorage\Shared\LocalizationKeys.luau"

function Read-Utf8TextFile {
	param([string]$Path)

	$bytes = [System.IO.File]::ReadAllBytes($Path)
	if ($bytes.Length -eq 0) {
		return ""
	}

	$offset = 0
	if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
		$offset = 3
	}

	$utf8Strict = New-Object System.Text.UTF8Encoding $false, $true
	try {
		return $utf8Strict.GetString($bytes, $offset, $bytes.Length - $offset)
	}
	catch {
		$cp949 = [System.Text.Encoding]::GetEncoding(949)
		return $cp949.GetString($bytes)
	}
}

function Get-TextLines($text) {
	$normalized = $text -replace "`r`n", "`n" -replace "`r", "`n"
	return @($normalized -split "`n")
}

function Get-CsvRows($path) {
	$lines = @(Get-TextLines (Read-Utf8TextFile $path) | Where-Object {
		$_ -and ($_ -notmatch '^\s*#')
	})

	if ($lines.Count -lt 2) {
		return @()
	}

	$header = @(($lines[0] -split ',') | ForEach-Object { $_.Trim().TrimStart([char]0xFEFF) })
	$rows = @()

	for ($i = 1; $i -lt $lines.Count; $i++) {
		$values = @($lines[$i] -split ',', 0)
		$props = [ordered]@{}
		for ($c = 0; $c -lt $header.Count; $c++) {
			$name = [string]$header[$c]
			if ([string]::IsNullOrWhiteSpace($name)) {
				continue
			}
			$value = if ($c -lt $values.Count) { $values[$c].Trim() } else { "" }
			$props[$name] = $value
		}

		if ($props.Count -eq 0) {
			continue
		}

		$rows += [pscustomobject]$props
	}

	return $rows
}

function Get-LocalizationKeysFromSheets {
	$keys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
	$sheetFiles = @(Get-ChildItem -Path $tableDir -Filter "*Sheet.txt")
	$localizationColumns = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
	foreach ($columnName in @("NameKey", "DescKey", "TitleKey", "SpeakerNameKey", "TextKey", "KeyboardHintKey")) {
		[void]$localizationColumns.Add($columnName)
	}

	foreach ($sheetFile in $sheetFiles) {
		foreach ($row in Get-CsvRows $sheetFile.FullName) {
			foreach ($property in $row.PSObject.Properties) {
				# ProjectileDataSheet.Key 같은 식별자 컬럼은 번역 키가 아닙니다.
				if (-not $localizationColumns.Contains([string]$property.Name)) {
					continue
				}

				$key = [string]$property.Value
				if (-not [string]::IsNullOrWhiteSpace($key)) {
					[void]$keys.Add($key.Trim())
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

	$lines = Get-TextLines (Read-Utf8TextFile $localizationCsvPath)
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
			$headerLine = $line.TrimStart([char]0xFEFF)
			continue
		}
		$dataLines += $line
	}

	if ($null -eq $headerLine) {
		throw "Localization CSV header is missing."
	}

	$header = ($headerLine -split ',') | ForEach-Object { $_.Trim().TrimStart([char]0xFEFF) }
	$keyIndex = [array]::IndexOf($header, "Key")
	if ($keyIndex -lt 0) {
		throw "Localization CSV must have a Key column."
	}

	$rowsByKey = [ordered]@{}
	# CSV 대사에는 쉼표와 따옴표가 포함될 수 있으므로 단순 split을 사용하지 않습니다.
	$records = @(ConvertFrom-Csv -InputObject (($dataLines -join "`r`n")) -Header $header)
	foreach ($record in $records) {
		$key = ([string]$record.Key).Trim()
		if ([string]::IsNullOrWhiteSpace($key)) {
			continue
		}

		$row = [ordered]@{}
		for ($c = 0; $c -lt $header.Count; $c++) {
			$row[$header[$c]] = [string]$record.($header[$c])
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

function Write-TextFileWithRetry {
	param(
		[string]$Path,
		[string]$Content,
		[switch]$WriteBom
	)

	$utf8NoBom = New-Object System.Text.UTF8Encoding $false
	$contentBytes = $utf8NoBom.GetBytes($Content)
	if ($WriteBom) {
		$bom = [byte[]](0xEF, 0xBB, 0xBF)
		$bytes = New-Object byte[] ($bom.Length + $contentBytes.Length)
		[Array]::Copy($bom, 0, $bytes, 0, $bom.Length)
		[Array]::Copy($contentBytes, 0, $bytes, $bom.Length, $contentBytes.Length)
	}
	else {
		$bytes = $contentBytes
	}
	$lastError = $null

	for ($attempt = 1; $attempt -le 8; $attempt++) {
		try {
			$stream = [System.IO.File]::Open(
				$Path,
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

	throw "Failed to write '$Path': $lastError"
}

function Get-LocalizationCsvText($header, $rowsByKey) {
	$sortedKeys = @($rowsByKey.Keys | Sort-Object)
	$lines = New-Object System.Collections.Generic.List[string]
	$lines.Add(($header -join ","))

	foreach ($key in $sortedKeys) {
		$row = $rowsByKey[$key]
		$values = foreach ($column in $header) {
			$value = if ($row.Contains($column)) { [string]$row[$column] } else { "" }
			if ($value -match '[,"\r\n]') {
				'"' + $value.Replace('"', '""') + '"'
			}
			else { $value }
		}
		$lines.Add(($values -join ","))
	}

	return (($lines -join "`r`n") + "`r`n")
}

function Write-LocalizationCsv($header, $rowsByKey) {
	$csvText = Get-LocalizationCsvText $header $rowsByKey
	Write-TextFileWithRetry -Path $localizationCsvPath -Content $csvText -WriteBom
	Write-TextFileWithRetry -Path $localizationRojoCsvPath -Content $csvText
}

function Test-IsValidLuauKeySegment {
	param([string]$Segment)

	return $Segment -match '^[A-Za-z_][A-Za-z0-9_]*$'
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

		$invalidSegment = @($parts | Where-Object { -not (Test-IsValidLuauKeySegment $_) })
		if ($invalidSegment.Count -gt 0) {
			Write-Warning "Skip invalid localization key (segment must be a valid Luau identifier, e.g. no spaces/symbols): $key"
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

$nameKeys = Get-LocalizationKeysFromSheets
$existing = Get-ExistingLocalizationRows
$header = $existing.Header
$rowsByKey = $existing.RowsByKey

# Ensure required columns exist
foreach ($required in @("Key", "Source", "ko-kr")) {
	if ($header -notcontains $required) {
		throw "Localization CSV missing required column: $required"
	}
}

function Test-IsValidLocalizationKey {
	param([string]$Key)

	$parts = @($Key -split '\.')
	if ($parts.Count -lt 2) {
		return $false
	}
	foreach ($part in $parts) {
		if (-not (Test-IsValidLuauKeySegment $part)) {
			return $false
		}
	}
	return $true
}

$addedKeys = @()
$skippedKeys = @()
foreach ($key in ($nameKeys | Sort-Object)) {
	if (-not (Test-IsValidLocalizationKey $key)) {
		$skippedKeys += $key
		continue
	}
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
	Write-Warning "Could not write localization CSV (file may be locked). Writing fallback: $fallbackCsvPath"
	Write-TextFileWithRetry -Path $fallbackCsvPath -Content (Get-LocalizationCsvText $header $rowsByKey) -WriteBom
}

Write-LocalizationKeys @($rowsByKey.Keys)

Write-Host "Localization sync complete."
Write-Host "  CSV (Excel UTF-8 BOM): $localizationCsvPath"
Write-Host "  CSV (Rojo UTF-8): $localizationRojoCsvPath"
Write-Host "  Keys module: $localizationKeysPath"
Write-Host "  Total keys: $($rowsByKey.Count)"
if ($addedKeys.Count -gt 0) {
	Write-Host "  Added placeholders (Source/ko-kr = Key):"
	foreach ($key in $addedKeys) {
		Write-Host "    + $key"
	}
}
if ($skippedKeys.Count -gt 0) {
	Write-Warning "Skipped invalid *Key column values (not a dotted identifier, check the sheet for a mis-split row):"
	foreach ($key in $skippedKeys) {
		Write-Warning "    - $key"
	}
}
else {
	Write-Host "  No new NameKey placeholders needed."
}

if ($null -ne $csvWriteError) {
	Write-Warning "Original CSV write failed: $csvWriteError"
	Write-Warning "Close Studio/editors locking the file, then re-run or copy KDefenceSimulator.generated.csv over KDefenceSimulator.csv."
}
