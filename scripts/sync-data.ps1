# Table/*.csv 변경 후 Rojo StringValue(.txt) 동기화용 파일을 갱신합니다.
# CSV 는 UTF-8 BOM, TXT 는 UTF-8(no BOM) 로 저장합니다.
# Excel 등에서 CP949(ANSI)로 저장하면 한글이 깨질 수 있습니다.

$ErrorActionPreference = "Stop"

$tableDir = Join-Path $PSScriptRoot "..\src\ReplicatedStorage\Shared\Table"

function Test-ContainsHangul {
	param([string]$Text)

	return $Text -match '[\uAC00-\uD7A3]'
}

function Test-LooksLikeBrokenKoreanText {
	param([string]$Text)

	if ([string]::IsNullOrEmpty($Text)) {
		return $false
	}

	if ($Text.Contains([char]0xFFFD)) {
		return $true
	}

	# CP949/ANSI 깨짐 흔적: 물음표 연속
	if ($Text -match '\?{3,}') {
		return $true
	}

	return $false
}

function Read-TableTextFile {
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

function Get-SheetContent {
	param(
		[string]$CsvPath,
		[string]$TxtPath
	)

	$csvContent = Read-TableTextFile $CsvPath
	if (-not (Test-Path $TxtPath)) {
		return $csvContent
	}

	$txtContent = Read-TableTextFile $TxtPath
	$csvBroken = Test-LooksLikeBrokenKoreanText $csvContent
	$txtBroken = Test-LooksLikeBrokenKoreanText $txtContent
	$csvHasHangul = Test-ContainsHangul $csvContent
	$txtHasHangul = Test-ContainsHangul $txtContent

	if (($csvBroken -and -not $txtBroken) -or ((-not $csvHasHangul) -and $txtHasHangul -and ($csvContent -ne $txtContent))) {
		Write-Warning "Using $(Split-Path $TxtPath -Leaf) to repair corrupted CSV encoding for $(Split-Path $CsvPath -Leaf)"
		return $txtContent
	}

	return $csvContent
}

function Write-TextFileBytes {
	param(
		[string]$Path,
		[byte[]]$Bytes
	)

	$stream = [System.IO.File]::Open(
		$Path,
		[System.IO.FileMode]::Create,
		[System.IO.FileAccess]::Write,
		[System.IO.FileShare]::Read
	)
	try {
		$stream.Write($Bytes, 0, $Bytes.Length)
	}
	finally {
		$stream.Dispose()
	}
}

function Write-CsvTableFile {
	param(
		[string]$Path,
		[string]$Content
	)

	$utf8NoBom = New-Object System.Text.UTF8Encoding $false
	$bytes = $utf8NoBom.GetBytes($Content)
	$bom = [byte[]](0xEF, 0xBB, 0xBF)
	$allBytes = New-Object byte[] ($bom.Length + $bytes.Length)
	[Array]::Copy($bom, 0, $allBytes, 0, $bom.Length)
	[Array]::Copy($bytes, 0, $allBytes, $bom.Length, $bytes.Length)
	Write-TextFileBytes $Path $allBytes
}

function Write-TxtTableFile {
	param(
		[string]$Path,
		[string]$Content
	)

	$utf8NoBom = New-Object System.Text.UTF8Encoding $false
	Write-TextFileBytes $Path ($utf8NoBom.GetBytes($Content))
}

Get-ChildItem -Path $tableDir -Filter "*Sheet.csv" | ForEach-Object {
	$txtPath = Join-Path $tableDir ($_.BaseName + ".txt")
	$content = Get-SheetContent $_.FullName $txtPath
	Write-CsvTableFile $_.FullName $content
	Write-TxtTableFile $txtPath $content
	Write-Host "Synced $($_.Name) -> $($_.BaseName).txt (CSV: UTF-8 BOM, TXT: UTF-8)"
}

Write-Host "Synced Table/*.csv -> Table/*.txt"

# NameKey / DescKey / TitleKey -> LocalizationTable / LocalizationKeys 동기화
& (Join-Path $PSScriptRoot "sync-localization.ps1")
