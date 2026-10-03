# UnitModelDataSheet.Id 와 unit-icons/source 에만 있는 Id 를 정렬한 순서로
# 64x64 아이콘(2px 패딩)을 1024x1024 아틀라스(16x16 = 256 슬롯)에 패킹합니다.
# ItemIconAtlas 와 동일한 셀 규칙입니다.
# 소스: assets/unit-icons/source/{Id}.png
# 결과: assets/unit-icons/atlas/UnitIconAtlas_{N}.png

$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing

$cellSize = 64
$padding = 2
$grid = 16
$atlasSize = 1024
$slotsPerAtlas = $grid * $grid
$contentSize = $cellSize - $padding * 2

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$sheetPath = Join-Path $repoRoot "src\ReplicatedStorage\Shared\Table\UnitModelDataSheet.txt"
$sourceDir = Join-Path $repoRoot "assets\unit-icons\source"
$atlasDir = Join-Path $repoRoot "assets\unit-icons\atlas"

function Get-UnitModelIds {
	param([string]$Path)

	$ids = New-Object System.Collections.Generic.List[int]
	$lines = Get-Content -Path $Path -Encoding UTF8
	$headerSeen = $false

	foreach ($line in $lines) {
		$trimmed = $line.Trim()
		if ($trimmed -eq "" -or $trimmed.StartsWith("#")) {
			continue
		}

		if (-not $headerSeen) {
			$headerSeen = $true
			continue
		}

		$first = ($trimmed.Split(",")[0]).Trim()
		$id = 0
		if ([int]::TryParse($first, [ref]$id) -and $id -gt 0) {
			$ids.Add($id)
		}
	}

	$sorted = $ids.ToArray()
	[Array]::Sort($sorted)
	return [int[]]$sorted
}

function Get-PackedIds {
	param(
		[string]$SheetPath,
		[string]$IconDir
	)

	$ids = New-Object System.Collections.Generic.HashSet[int]
	foreach ($id in (Get-UnitModelIds -Path $SheetPath)) {
		[void]$ids.Add($id)
	}

	if (Test-Path $IconDir) {
		foreach ($file in (Get-ChildItem -Path $IconDir -Filter "*.png")) {
			$id = 0
			if ([int]::TryParse([System.IO.Path]::GetFileNameWithoutExtension($file.Name), [ref]$id) -and $id -gt 0) {
				[void]$ids.Add($id)
			}
		}
	}

	$sorted = @($ids)
	[Array]::Sort($sorted)
	return [int[]]$sorted
}

if (-not (Test-Path $sheetPath)) {
	throw "UnitModelDataSheet.txt not found: $sheetPath (run scripts/sync-data.ps1 first)"
}

New-Item -ItemType Directory -Force -Path $sourceDir | Out-Null
New-Item -ItemType Directory -Force -Path $atlasDir | Out-Null

$ids = @(Get-PackedIds -SheetPath $sheetPath -IconDir $sourceDir)
if ($ids.Count -eq 0) {
	throw "No UnitModelDataSheet Ids found."
}

$atlasCount = [Math]::Max(1, [Math]::Ceiling($ids.Count / $slotsPerAtlas))
$atlases = @{}
$graphics = @{}

for ($atlasIndex = 1; $atlasIndex -le $atlasCount; $atlasIndex++) {
	$bitmap = New-Object System.Drawing.Bitmap $atlasSize, $atlasSize, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
	$g = [System.Drawing.Graphics]::FromImage($bitmap)
	$g.Clear([System.Drawing.Color]::Transparent)
	$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
	$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
	$g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
	$g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
	$atlases[$atlasIndex] = $bitmap
	$graphics[$atlasIndex] = $g
}

$missing = New-Object System.Collections.Generic.List[int]

for ($index = 0; $index -lt $ids.Count; $index++) {
	$unitId = $ids[$index]
	$atlasIndex = [int]([Math]::Floor($index / $slotsPerAtlas)) + 1
	$localSlot = $index % $slotsPerAtlas
	$col = $localSlot % $grid
	$row = [int]([Math]::Floor($localSlot / $grid))
	$x = ($col * $cellSize) + $padding
	$y = ($row * $cellSize) + $padding

	$sourcePath = Join-Path $sourceDir "$unitId.png"
	if (-not (Test-Path $sourcePath)) {
		$missing.Add($unitId)
		continue
	}

	$src = [System.Drawing.Image]::FromFile($sourcePath)
	try {
		$dest = New-Object System.Drawing.Rectangle $x, $y, $contentSize, $contentSize
		$graphics[$atlasIndex].DrawImage($src, $dest)
	}
	finally {
		$src.Dispose()
	}

	Write-Host ("Packed Id {0} -> atlas {1} cell ({2},{3}) px ({4},{5})" -f $unitId, $atlasIndex, $col, $row, $x, $y)
}

for ($atlasIndex = 1; $atlasIndex -le $atlasCount; $atlasIndex++) {
	$graphics[$atlasIndex].Dispose()
	$outPath = Join-Path $atlasDir ("UnitIconAtlas_{0}.png" -f $atlasIndex)
	$atlases[$atlasIndex].Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
	$atlases[$atlasIndex].Dispose()
	Write-Host "Wrote $outPath"
}

if ($missing.Count -gt 0) {
	Write-Warning ("Missing source icons: {0}" -f ($missing -join ", "))
	exit 1
}
