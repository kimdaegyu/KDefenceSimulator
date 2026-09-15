# ItemDataSheet.Id 순서대로 64x64 아이콘(2px 패딩)을
# 1024x1024 아틀라스(16x16 = 256 슬롯)에 패킹합니다.
# 소스: assets/item-icons/source/{Id}.png
# 결과: assets/item-icons/atlas/ItemIconAtlas_{N}.png

$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing

$cellSize = 64
$padding = 2
$grid = 16
$atlasSize = 1024
$slotsPerAtlas = $grid * $grid
$contentSize = $cellSize - $padding * 2

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$sheetPath = Join-Path $repoRoot "src\ReplicatedStorage\Shared\Table\ItemDataSheet.txt"
$sourceDir = Join-Path $repoRoot "assets\item-icons\source"
$atlasDir = Join-Path $repoRoot "assets\item-icons\atlas"

function Get-ItemIds {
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

if (-not (Test-Path $sheetPath)) {
	throw "ItemDataSheet.txt not found: $sheetPath (run scripts/sync-data.ps1 first)"
}

New-Item -ItemType Directory -Force -Path $sourceDir | Out-Null
New-Item -ItemType Directory -Force -Path $atlasDir | Out-Null

$ids = @(Get-ItemIds -Path $sheetPath)
if ($ids.Count -eq 0) {
	throw "No ItemDataSheet Ids found."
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
	$itemId = $ids[$index]
	$atlasIndex = [int]([Math]::Floor($index / $slotsPerAtlas)) + 1
	$localSlot = $index % $slotsPerAtlas
	$col = $localSlot % $grid
	$row = [int]([Math]::Floor($localSlot / $grid))
	$x = ($col * $cellSize) + $padding
	$y = ($row * $cellSize) + $padding

	$sourcePath = Join-Path $sourceDir "$itemId.png"
	if (-not (Test-Path $sourcePath)) {
		$missing.Add($itemId)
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

	Write-Host ("Packed Id {0} -> atlas {1} cell ({2},{3}) px ({4},{5})" -f $itemId, $atlasIndex, $col, $row, $x, $y)
}

for ($atlasIndex = 1; $atlasIndex -le $atlasCount; $atlasIndex++) {
	$graphics[$atlasIndex].Dispose()
	$outPath = Join-Path $atlasDir ("ItemIconAtlas_{0}.png" -f $atlasIndex)
	$atlases[$atlasIndex].Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
	$atlases[$atlasIndex].Dispose()
	Write-Host "Wrote $outPath"
}

if ($missing.Count -gt 0) {
	Write-Warning ("Missing source icons: {0}" -f ($missing -join ", "))
	exit 1
}
