# Table/*.xlsx (Excel 편집) -> Table/*.txt (Rojo StringValue) 동기화
#
# 워크플로:
#   1) src/ReplicatedStorage/Shared/Table/*.xlsx 를 Excel 에서 직접 열어 편집합니다.
#      (최초 실행 시 기존 *Sheet.csv 를 자동으로 *Sheet.xlsx 로 변환하고, csv는 삭제합니다.)
#   2) 저장(Ctrl+S) 후 이 스크립트를 실행합니다:
#        powershell -ExecutionPolicy Bypass -File .\scripts\sync-data.ps1
#   3) Id/…ID/…IDs/Anim_* 계열 열은 텍스트 서식(@)으로 고정되어 있어서
#      101786875203453 같은 큰 숫자를 입력해도 지수표기로 깨지지 않고
#      Table/*.txt 에 원본 그대로 기록됩니다.
#
# 주의:
#   - xlsx 파일은 반드시 "저장"한 뒤에 이 스크립트를 실행하세요(닫지 않아도 됩니다).
#   - 새 ID 계열 컬럼을 추가한 경우, 값을 입력하기 전에 해당 열 서식을 "텍스트"로 지정하세요.
#     (그렇지 않으면 Excel이 큰 숫자를 지수표기로 저장해 원래 자릿수를 복구할 수 없습니다.)

$ErrorActionPreference = "Stop"

$tableDir = Join-Path $PSScriptRoot "..\src\ReplicatedStorage\Shared\Table"

# ------------------------------------------------------------------------------
# 공통 유틸
# ------------------------------------------------------------------------------

function Test-IsTextIdHeader {
	param([string]$Header)

	if ($Header -match '^(?i:Id)$') {
		return $false
	}
	if ($Header -match '^(?i:ProjectileIDs?)$') {
		return $false
	}
	return $Header -match '(?i:IDs?$)' -or $Header -match '(?i:^Anim_)'
}

function Split-CsvLine {
	param([string]$Line)

	$list = New-Object System.Collections.Generic.List[string]
	$sb = New-Object System.Text.StringBuilder
	$inQuotes = $false

	for ($index = 0; $index -lt $Line.Length; $index++) {
		$char = $Line[$index]
		if ($char -eq [char]'"') {
			if ($inQuotes -and ($index + 1) -lt $Line.Length -and $Line[$index + 1] -eq [char]'"') {
				[void]$sb.Append('"')
				$index++
				continue
			}
			$inQuotes = -not $inQuotes
			continue
		}
		if (($char -eq [char]',') -and -not $inQuotes) {
			$list.Add($sb.ToString().Trim())
			[void]$sb.Clear()
			continue
		}
		[void]$sb.Append($char)
	}
	$list.Add($sb.ToString().Trim())

	return $list.ToArray()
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
		return [System.Text.Encoding]::GetEncoding(949).GetString($bytes)
	}
}

function Write-TextFileBytes {
	param([string]$Path, [byte[]]$Bytes)

	# FileMode.Create 는 기존 파일을 비운다. Cursor 의
	# `rojo sourcemap --include-non-scripts --watch` 가 Table/*.txt 를
	# 메모리에 올려 둔 순간이면 Windows 1224
	# (user-mapped section open) 로 거절된다. 매핑은 잠깐이므로 재시도한다.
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
				$stream.Write($Bytes, 0, $Bytes.Length)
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

function Write-TxtTableFile {
	param([string]$Path, [string]$Content)

	$utf8NoBom = New-Object System.Text.UTF8Encoding $false
	Write-TextFileBytes $Path ($utf8NoBom.GetBytes($Content))
}

function Join-TxtField {
	param(
		[AllowEmptyString()][string]$Field,
		[switch]$ForceQuote
	)

	if ($null -eq $Field) {
		$Field = ""
	}
	if ($ForceQuote -or ($Field -match '[",\r\n]') -or ($Field -match '^\d{10,}$')) {
		return '"' + ($Field -replace '"', '""') + '"'
	}
	return $Field
}

# ------------------------------------------------------------------------------
# Excel COM
# ------------------------------------------------------------------------------

try {
	Add-Type -Namespace KDS -Name NativeMethods -MemberDefinition @"
[DllImport("user32.dll", SetLastError=true)]
public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
"@ -ErrorAction Stop
}
catch {
	# 이미 로드되어 있으면 무시합니다.
}

function New-ExcelApp {
	$excel = New-Object -ComObject Excel.Application
	$excel.Visible = $false
	$excel.DisplayAlerts = $false

	$excelProcessId = [uint32]0
	try {
		[void][KDS.NativeMethods]::GetWindowThreadProcessId([IntPtr]$excel.Hwnd, [ref]$excelProcessId)
	}
	catch {
		$excelProcessId = 0
	}

	return [pscustomobject]@{ App = $excel; ProcessId = [int]$excelProcessId }
}

function Close-ExcelApp {
	param($ExcelHandle)

	if ($null -eq $ExcelHandle) {
		return
	}

	try {
		$ExcelHandle.App.Quit()
	}
	catch {
		# 이미 손상된 상태일 수 있으므로 무시하고 프로세스 강제 종료로 정리합니다.
	}
	Release-ComObjectSafe $ExcelHandle.App
	[System.GC]::Collect()
	[System.GC]::WaitForPendingFinalizers()

	# COM 참조 해제가 실패해도 좀비 EXCEL.EXE 가 남지 않도록 PID 로 강제 종료합니다.
	if ($ExcelHandle.ProcessId -gt 0) {
		$proc = Get-Process -Id $ExcelHandle.ProcessId -ErrorAction SilentlyContinue
		if ($null -ne $proc -and -not $proc.HasExited) {
			Stop-Process -Id $ExcelHandle.ProcessId -Force -ErrorAction SilentlyContinue
		}
	}
}

function Release-ComObjectSafe {
	param($ComObject)

	if ($null -ne $ComObject) {
		[void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($ComObject)
	}
}

function Invoke-WithComRetry {
	param([scriptblock]$Action, [int]$MaxAttempts = 5)

	$lastError = $null
	for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
		try {
			& $Action
			return
		}
		catch {
			$lastError = $_
			Start-Sleep -Milliseconds (150 * $attempt)
		}
	}
	throw $lastError
}

function Get-CsvHeaderAndRows {
	param([string]$Path)

	$content = Read-TableTextFile $Path
	$headers = $null
	$rows = New-Object System.Collections.Generic.List[object]

	foreach ($line in ($content -split "`r?`n")) {
		$trimmed = $line.Trim()
		if ($trimmed -eq "" -or $trimmed.StartsWith("#")) {
			continue
		}
		$columns = @(Split-CsvLine $line)
		if ($null -eq $headers) {
			$headers = $columns
			continue
		}
		$rows.Add($columns)
	}

	if ($null -eq $headers) {
		throw "No header row found in $Path"
	}

	return @{ Headers = @($headers); Rows = @($rows.ToArray()) }
}

function Convert-CsvToXlsx {
	param([string]$CsvPath, [string]$XlsxPath, $Excel)

	$sheetData = Get-CsvHeaderAndRows $CsvPath
	$headers = @($sheetData.Headers)
	$rows = @($sheetData.Rows)
	$colCount = [Math]::Max($headers.Count, 1)
	$rowCount = $rows.Count

	$workbook = $Excel.Workbooks.Add()
	$sheet = $workbook.Worksheets.Item(1)
	$columns = $sheet.Columns

	# 새로 추가된 시트의 열은 기본이 이미 "General" 이므로 건드리지 않습니다.
	# (로캘에 따라 "General" 이라는 영어 단어를 NumberFormat 에 직접 대입하면 실패합니다.
	#  예: 한국어 Excel 은 "G/표준" 을 요구합니다. "@" 텍스트 서식은 로캘 독립적이라 안전합니다.)
	for ($c = 0; $c -lt $colCount; $c++) {
		if (-not (Test-IsTextIdHeader $headers[$c])) {
			continue
		}
		$col = $columns.Item($c + 1)
		Invoke-WithComRetry { $col.NumberFormat = "@" }
		Release-ComObjectSafe $col
	}
	Release-ComObjectSafe $columns

	# 주의: PowerShell 의 `$data[$r,$c] = value` 브래킷 대입은 진짜 2차원 배열에서
	# 인덱스를 배열로 잘못 해석해 실패할 수 있습니다(.NET SetValue 를 명시적으로 사용).
	$data = New-Object 'object[,]' ($rowCount + 1), $colCount
	for ($c = 0; $c -lt $colCount; $c++) {
		$data.SetValue([string]$headers[$c], 0, $c)
	}
	for ($r = 0; $r -lt $rowCount; $r++) {
		$rowValues = @($rows[$r])
		for ($c = 0; $c -lt $colCount; $c++) {
			$cellValue = if ($c -lt $rowValues.Count) { [string]$rowValues[$c] } else { "" }
			$data.SetValue($cellValue, ($r + 1), $c)
		}
	}

	$targetRange = $sheet.Range($sheet.Cells.Item(1, 1), $sheet.Cells.Item($rowCount + 1, $colCount))
	Invoke-WithComRetry { $targetRange.Value2 = $data }
	Invoke-WithComRetry { $sheet.Rows.Item(1).Font.Bold = $true }

	if (Test-Path $XlsxPath) {
		Remove-Item -Force $XlsxPath
	}
	Invoke-WithComRetry { $workbook.SaveAs($XlsxPath, 51) } # xlOpenXMLWorkbook (.xlsx)
	$workbook.Close($false)

	Release-ComObjectSafe $targetRange
	Release-ComObjectSafe $sheet
	Release-ComObjectSafe $workbook
	[System.GC]::Collect()
	[System.GC]::WaitForPendingFinalizers()
}

function ConvertTo-CellText {
	param($Raw)

	if ($null -eq $Raw) {
		return ""
	}
	if ($Raw -is [string]) {
		return $Raw.Trim()
	}
	if (($Raw -is [double]) -or ($Raw -is [single]) -or ($Raw -is [decimal])) {
		$asDecimal = [decimal]$Raw
		return $asDecimal.ToString("0.###############", [System.Globalization.CultureInfo]::InvariantCulture)
	}
	return ([string]$Raw).Trim()
}

function Convert-XlsxToTxtContent {
	param([string]$XlsxPath, [string]$SheetLabel, $Excel)

	$workbook = $Excel.Workbooks.Open($XlsxPath, 0, $true) # UpdateLinks=0, ReadOnly=$true
	try {
		$sheet = $workbook.Worksheets.Item(1)
		$used = $sheet.UsedRange
		$rowCount = [int]$used.Rows.Count
		$colCount = [int]$used.Columns.Count
		if ($rowCount -lt 1 -or $colCount -lt 1) {
			throw "$SheetLabel is empty."
		}

		$values = $used.Value2
		$isSingleCell = ($rowCount -eq 1 -and $colCount -eq 1)

		function Get-CellValue([int]$r, [int]$c) {
			if ($isSingleCell) { return $values }
			return $values.GetValue($r, $c)
		}

		$headers = New-Object string[] $colCount
		for ($c = 1; $c -le $colCount; $c++) {
			$headers[$c - 1] = ConvertTo-CellText (Get-CellValue 1 $c)
		}
		if ($headers[0] -ne "Id" -and $headers[0] -ne "Level") {
			Write-Warning "$SheetLabel`: first column header is '$($headers[0])'. Expected 'Id' (or 'Level'). Check the sheet layout."
		}

		$lines = New-Object System.Collections.Generic.List[string]
		$headerFields = @(for ($c = 0; $c -lt $colCount; $c++) { Join-TxtField $headers[$c] })
		$lines.Add(($headerFields -join ','))

		for ($r = 2; $r -le $rowCount; $r++) {
			$rowIsEmpty = $true
			$fields = New-Object string[] $colCount
			for ($c = 1; $c -le $colCount; $c++) {
				$header = $headers[$c - 1]
				$raw = Get-CellValue $r $c
				$text = ConvertTo-CellText $raw
				if ($text -ne "") {
					$rowIsEmpty = $false
				}

				$isTextId = Test-IsTextIdHeader $header
				# Excel 숫자는 2^53-1(15자리대)까지 정수 정확. 16자리 이상은 텍스트로 넣지 않으면 깨집니다.
				if ($isTextId -and ($raw -isnot [string]) -and ($text -match '^\d{16,}$')) {
					Write-Warning "$SheetLabel row $r column '$header': value '$text' has 16+ digits stored as a number. Format the column as Text in Excel and retype it or the ID may be rounded."
				}

				$fields[$c - 1] = Join-TxtField $text -ForceQuote:$isTextId
			}
			if ($rowIsEmpty) {
				continue
			}
			$lines.Add(($fields -join ','))
		}

		return ($lines -join "`n")
	}
	finally {
		$workbook.Close($false)
		Release-ComObjectSafe $workbook
	}
}

# ------------------------------------------------------------------------------
# 메인
# ------------------------------------------------------------------------------

$excel = $null
try {
	# 1) 기존 *Sheet.csv 최초 1회 자동 마이그레이션 -> *Sheet.xlsx (ID 계열 열은 텍스트 서식)
	$legacyCsvFiles = @(Get-ChildItem -Path $tableDir -Filter "*Sheet.csv" -ErrorAction SilentlyContinue)
	if ($legacyCsvFiles.Count -gt 0) {
		$excel = New-ExcelApp
		foreach ($csvFile in $legacyCsvFiles) {
			$xlsxPath = Join-Path $tableDir ($csvFile.BaseName + ".xlsx")
			if (-not (Test-Path $xlsxPath)) {
				Write-Host "Migrating $($csvFile.Name) -> $($csvFile.BaseName).xlsx"
				Convert-CsvToXlsx -CsvPath $csvFile.FullName -XlsxPath $xlsxPath -Excel $excel.App
			}
			Remove-Item -Force $csvFile.FullName
		}
	}

	# 2) *.xlsx -> *.txt (Rojo StringValue). Const.xlsx 포함.
	$xlsxFiles = @(
		Get-ChildItem -Path $tableDir -Filter "*.xlsx" -ErrorAction SilentlyContinue |
		Where-Object { -not $_.Name.StartsWith('~$') }
	)

	if ($xlsxFiles.Count -eq 0) {
		Write-Warning "No *.xlsx files found in $tableDir"
	}
	else {
		if ($null -eq $excel) {
			$excel = New-ExcelApp
		}
		foreach ($xlsxFile in $xlsxFiles) {
			$txtPath = Join-Path $tableDir ($xlsxFile.BaseName + ".txt")
			$content = Convert-XlsxToTxtContent -XlsxPath $xlsxFile.FullName -SheetLabel $xlsxFile.Name -Excel $excel.App
			Write-TxtTableFile $txtPath $content
			Write-Host "Synced $($xlsxFile.Name) -> $($xlsxFile.BaseName).txt"
		}
	}
}
finally {
	Close-ExcelApp $excel
}

Write-Host "Synced Table/*.xlsx -> Table/*.txt"

# NameKey / DescKey / TitleKey -> LocalizationTable / LocalizationKeys 동기화
& (Join-Path $PSScriptRoot "sync-localization.ps1")
