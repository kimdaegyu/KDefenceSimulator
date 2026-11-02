# UnitModelDataSheet.Id 를 오름차순으로 정렬해 1024x1024 초상화 아틀라스에 패킹합니다.
# 셀은 256x256, 배치는 4x4(16 슬롯)입니다.
# 포트레이트는 252x252 로 그리고, 사방 2px 는 그림 가장자리 픽셀을 복제해 채웁니다.
# 슬롯 순서는 UnitPortraitUtil / UnitModelData.getAllModelIds() 와 같습니다.
# 소스: assets/unit-portraits/source/{Id}.png (읽기 전용)
# 결과: assets/unit-portraits/atlas/UnitPortraitAtlas_{N}.png

$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing

$cellSize = 256
$padding = 2
$grid = 4
$atlasSize = 1024
$contentSize = $cellSize - ($padding * 2)
$slotsPerAtlas = $grid * $grid
$pixelFormat = [System.Drawing.Imaging.PixelFormat]::Format32bppArgb

if ($contentSize -ne 252 -or $slotsPerAtlas -ne 16 -or ($grid * $cellSize) -ne $atlasSize) {
	throw "Portrait atlas layout constants are inconsistent."
}

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$sheetPath = Join-Path $repoRoot "src\ReplicatedStorage\Shared\Table\UnitModelDataSheet.txt"
$sourceDir = Join-Path $repoRoot "assets\unit-portraits\source"
$atlasDir = Join-Path $repoRoot "assets\unit-portraits\atlas"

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

	return [int[]]$ids.ToArray()
}

function Get-SourceHashes {
	param([string]$Dir, [int[]]$Ids)

	$map = @{}
	foreach ($id in $Ids) {
		$path = Join-Path $Dir "$id.png"
		$map[$id] = (Get-FileHash -Algorithm SHA256 -Path $path).Hash
	}
	return $map
}

function Copy-BitmapInto {
	param(
		[System.Drawing.Bitmap]$Source,
		[System.Drawing.Bitmap]$Destination,
		[int]$DestX,
		[int]$DestY
	)

	$width = $Source.Width
	$height = $Source.Height
	$srcRect = New-Object System.Drawing.Rectangle 0, 0, $width, $height
	$dstRect = New-Object System.Drawing.Rectangle $DestX, $DestY, $width, $height
	$srcData = $Source.LockBits($srcRect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, $pixelFormat)
	$dstData = $Destination.LockBits($dstRect, [System.Drawing.Imaging.ImageLockMode]::ReadWrite, $pixelFormat)
	try {
		if ($srcData.Stride -le 0 -or $dstData.Stride -le 0) {
			throw "Unexpected negative bitmap stride."
		}

		$rowBytes = $width * 4
		$srcBytes = New-Object byte[] ($srcData.Stride * $height)
		$dstBytes = New-Object byte[] ($dstData.Stride * $height)
		[System.Runtime.InteropServices.Marshal]::Copy($srcData.Scan0, $srcBytes, 0, $srcBytes.Length)
		[System.Runtime.InteropServices.Marshal]::Copy($dstData.Scan0, $dstBytes, 0, $dstBytes.Length)
		for ($y = 0; $y -lt $height; $y++) {
			[System.Buffer]::BlockCopy($srcBytes, ($y * $srcData.Stride), $dstBytes, ($y * $dstData.Stride), $rowBytes)
		}
		[System.Runtime.InteropServices.Marshal]::Copy($dstBytes, 0, $dstData.Scan0, $dstBytes.Length)
	}
	finally {
		$Source.UnlockBits($srcData)
		$Destination.UnlockBits($dstData)
	}
}

function Expand-EdgePadding {
	param(
		[System.Drawing.Bitmap]$Bitmap,
		[int]$CellX,
		[int]$CellY
	)

	$rect = New-Object System.Drawing.Rectangle $CellX, $CellY, $cellSize, $cellSize
	$data = $Bitmap.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadWrite, $pixelFormat)
	try {
		if ($data.Stride -le 0) {
			throw "Unexpected negative bitmap stride."
		}

		$stride = $data.Stride
		$rowBytes = $cellSize * 4
		$bytes = New-Object byte[] ($rowBytes * $cellSize)
		for ($y = 0; $y -lt $cellSize; $y++) {
			$srcPtr = [IntPtr]::Add($data.Scan0, $y * $stride)
			[System.Runtime.InteropServices.Marshal]::Copy($srcPtr, $bytes, ($y * $rowBytes), $rowBytes)
		}
		$stride = $rowBytes

		$contentEnd = $padding + $contentSize - 1
		for ($y = 0; $y -lt $cellSize; $y++) {
			$sy = $y
			if ($sy -lt $padding) { $sy = $padding }
			elseif ($sy -gt $contentEnd) { $sy = $contentEnd }

			for ($x = 0; $x -lt $cellSize; $x++) {
				$sx = $x
				if ($sx -lt $padding) { $sx = $padding }
				elseif ($sx -gt $contentEnd) { $sx = $contentEnd }
				if ($sx -eq $x -and $sy -eq $y) { continue }

				$dst = ($y * $stride) + ($x * 4)
				$src = ($sy * $stride) + ($sx * 4)
				$bytes[$dst] = $bytes[$src]
				$bytes[$dst + 1] = $bytes[$src + 1]
				$bytes[$dst + 2] = $bytes[$src + 2]
				$bytes[$dst + 3] = $bytes[$src + 3]
			}
		}

		for ($y = 0; $y -lt $cellSize; $y++) {
			$dstPtr = [IntPtr]::Add($data.Scan0, $y * $data.Stride)
			[System.Runtime.InteropServices.Marshal]::Copy($bytes, ($y * $rowBytes), $dstPtr, $rowBytes)
		}
	}
	finally {
		$Bitmap.UnlockBits($data)
	}
}

function Get-SlotPlacement {
	param([int]$SlotIndex)

	$atlasIndex = [int]([Math]::Floor($SlotIndex / $slotsPerAtlas)) + 1
	$localSlot = $SlotIndex % $slotsPerAtlas
	$col = $localSlot % $grid
	$row = [int]([Math]::Floor($localSlot / $grid))
	return @{
		AtlasIndex = $atlasIndex
		LocalSlot  = $localSlot
		Column     = $col
		Row        = $row
		X          = ($col * $cellSize) + $padding
		Y          = ($row * $cellSize) + $padding
	}
}

function Assert-SameColor {
	param(
		[System.Drawing.Bitmap]$Bitmap,
		[int]$X1,
		[int]$Y1,
		[int]$X2,
		[int]$Y2,
		[string]$Label
	)

	$a = $Bitmap.GetPixel($X1, $Y1)
	$b = $Bitmap.GetPixel($X2, $Y2)
	if ($a.ToArgb() -ne $b.ToArgb()) {
		throw "$Label pixel ($X1,$Y1) ARGB $($a.ToArgb()) != ($X2,$Y2) ARGB $($b.ToArgb())"
	}
}

function Assert-EdgePadding {
	param(
		[System.Drawing.Bitmap]$Bitmap,
		[int]$CellX,
		[int]$CellY,
		[string]$Label
	)

	$contentRight = $CellX + $padding + $contentSize - 1
	$contentBottom = $CellY + $padding + $contentSize - 1
	$padRight = $CellX + $cellSize - 1
	$padBottom = $CellY + $cellSize - 1

	$corner = $Bitmap.GetPixel($CellX + $padding, $CellY + $padding)
	if ($corner.A -eq 0) {
		throw "$Label content corner is transparent."
	}

	foreach ($ox in 0, 1) {
		foreach ($oy in 0, 1) {
			Assert-SameColor $Bitmap ($CellX + $ox) ($CellY + $oy) ($CellX + $padding) ($CellY + $padding) "$Label top-left corner"
			Assert-SameColor $Bitmap ($padRight - $ox) ($CellY + $oy) $contentRight ($CellY + $padding) "$Label top-right corner"
			Assert-SameColor $Bitmap ($CellX + $ox) ($padBottom - $oy) ($CellX + $padding) $contentBottom "$Label bottom-left corner"
			Assert-SameColor $Bitmap ($padRight - $ox) ($padBottom - $oy) $contentRight $contentBottom "$Label bottom-right corner"
		}
	}

	$mid = $CellX + $padding + [int]($contentSize / 2)
	$midY = $CellY + $padding + [int]($contentSize / 2)
	Assert-SameColor $Bitmap $mid ($CellY + 0) $mid ($CellY + $padding) "$Label top edge"
	Assert-SameColor $Bitmap $mid ($CellY + 1) $mid ($CellY + $padding) "$Label top edge inner"
	Assert-SameColor $Bitmap ($CellX + 0) $midY ($CellX + $padding) $midY "$Label left edge"
	Assert-SameColor $Bitmap ($padRight) $midY $contentRight $midY "$Label right edge"
	Assert-SameColor $Bitmap $mid $padBottom $mid $contentBottom "$Label bottom edge"
}

function Assert-CellTransparent {
	param(
		[System.Drawing.Bitmap]$Bitmap,
		[int]$CellX,
		[int]$CellY,
		[string]$Label
	)

	$rect = New-Object System.Drawing.Rectangle $CellX, $CellY, $cellSize, $cellSize
	$data = $Bitmap.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, $pixelFormat)
	try {
		$stride = $data.Stride
		$rowBytes = $cellSize * 4
		$bytes = New-Object byte[] ($rowBytes * $cellSize)
		for ($y = 0; $y -lt $cellSize; $y++) {
			$srcPtr = [IntPtr]::Add($data.Scan0, $y * $stride)
			[System.Runtime.InteropServices.Marshal]::Copy($srcPtr, $bytes, ($y * $rowBytes), $rowBytes)
		}
		for ($y = 0; $y -lt $cellSize; $y++) {
			for ($x = 0; $x -lt $cellSize; $x++) {
				$alpha = $bytes[($y * $rowBytes) + ($x * 4) + 3]
				if ($alpha -ne 0) {
					throw "$Label cell ($CellX,$CellY) is not transparent at ($x,$y)."
				}
			}
		}
	}
	finally {
		$Bitmap.UnlockBits($data)
	}
}

if (-not (Test-Path $sheetPath)) {
	throw "UnitModelDataSheet.txt not found: $sheetPath (run scripts/sync-data.ps1 first)"
}
if (-not (Test-Path $sourceDir)) {
	throw "Portrait source directory not found: $sourceDir"
}

$rawIds = [int[]]@(Get-UnitModelIds -Path $sheetPath)
if ($rawIds.Count -eq 0) {
	throw "No UnitModelDataSheet Ids found."
}

$seen = @{}
$duplicateIds = New-Object System.Collections.Generic.List[int]
foreach ($id in $rawIds) {
	if ($seen.ContainsKey($id)) {
		if (-not $duplicateIds.Contains($id)) {
			$duplicateIds.Add($id)
		}
	}
	else {
		$seen[$id] = $true
	}
}

$missingIds = New-Object System.Collections.Generic.List[int]
foreach ($id in $seen.Keys) {
	$sourcePath = Join-Path $sourceDir "$id.png"
	if (-not (Test-Path -LiteralPath $sourcePath)) {
		$missingIds.Add($id)
	}
}

if ($duplicateIds.Count -gt 0 -or $missingIds.Count -gt 0) {
	$messages = @()
	if ($duplicateIds.Count -gt 0) {
		$dupSorted = $duplicateIds.ToArray()
		[Array]::Sort($dupSorted)
		$messages += ("Duplicate unit Ids: {0}" -f ($dupSorted -join ", "))
	}
	if ($missingIds.Count -gt 0) {
		$missingSorted = $missingIds.ToArray()
		[Array]::Sort($missingSorted)
		$messages += ("Missing source portraits: {0}" -f ($missingSorted -join ", "))
	}
	throw ($messages -join [Environment]::NewLine)
}

$ids = [int[]]$rawIds.Clone()
[Array]::Sort($ids)
$orderCheck = [int[]]$ids.Clone()
[Array]::Sort($orderCheck)
for ($i = 0; $i -lt $ids.Count; $i++) {
	if ($ids[$i] -ne $orderCheck[$i]) {
		throw "Sorted unit Id order is unstable at index $i."
	}
	if ($i -gt 0 -and $ids[$i] -le $ids[$i - 1]) {
		throw "Unit Id order is not strictly ascending at index $i ($($ids[$i]))."
	}
}

$sourceHashes = Get-SourceHashes -Dir $sourceDir -Ids $ids
$atlasCount = [int][Math]::Ceiling($ids.Count / $slotsPerAtlas)
$atlases = @{}
$placements = @()

try {
	for ($atlasIndex = 1; $atlasIndex -le $atlasCount; $atlasIndex++) {
		$bitmap = New-Object System.Drawing.Bitmap $atlasSize, $atlasSize, $pixelFormat
		$g = [System.Drawing.Graphics]::FromImage($bitmap)
		$g.Clear([System.Drawing.Color]::Transparent)
		$g.Dispose()
		$atlases[$atlasIndex] = $bitmap
	}

	for ($index = 0; $index -lt $ids.Count; $index++) {
		$unitId = $ids[$index]
		$place = Get-SlotPlacement -SlotIndex $index
		$sourcePath = Join-Path $sourceDir "$unitId.png"
		$src = New-Object System.Drawing.Bitmap $sourcePath
		$scaled = New-Object System.Drawing.Bitmap $contentSize, $contentSize, $pixelFormat
		try {
			$g = [System.Drawing.Graphics]::FromImage($scaled)
			try {
				$g.Clear([System.Drawing.Color]::Transparent)
				$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
				$g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::Half
				$g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
				$dest = New-Object System.Drawing.Rectangle 0, 0, $contentSize, $contentSize
				$g.DrawImage($src, $dest)
			}
			finally {
				$g.Dispose()
			}

			Copy-BitmapInto -Source $scaled -Destination $atlases[$place.AtlasIndex] -DestX $place.X -DestY $place.Y
		}
		finally {
			$scaled.Dispose()
			$src.Dispose()
		}

		Expand-EdgePadding -Bitmap $atlases[$place.AtlasIndex] -CellX ($place.Column * $cellSize) -CellY ($place.Row * $cellSize)
		$placements += [pscustomobject]@{
			Index      = $index
			Id         = $unitId
			AtlasIndex = $place.AtlasIndex
			Column     = $place.Column
			Row        = $place.Row
			X          = $place.X
			Y          = $place.Y
		}
		Write-Host ("Packed Id {0} -> atlas {1} cell ({2},{3}) content ({4},{5}) 252x252" -f $unitId, $place.AtlasIndex, $place.Column, $place.Row, $place.X, $place.Y)
	}

	$knownSlots = @{
		0  = @{ Atlas = 1; Col = 0; Row = 0; X = 2; Y = 2; Rect = "2,2 252x252" }
		3  = @{ Atlas = 1; Col = 3; Row = 0; X = 770; Y = 2; Rect = "770,2 252x252" }
		4  = @{ Atlas = 1; Col = 0; Row = 1; X = 2; Y = 258; Rect = "2,258 252x252" }
		15 = @{ Atlas = 1; Col = 3; Row = 3; X = 770; Y = 770; Rect = "770,770 252x252" }
		16 = @{ Atlas = 2; Col = 0; Row = 0; X = 2; Y = 2; Rect = "2,2 252x252" }
	}
	$lastIndex = $ids.Count - 1
	$lastLocal = $lastIndex % $slotsPerAtlas
	$knownSlots[$lastIndex] = @{
		Atlas = ([int]([Math]::Floor($lastIndex / $slotsPerAtlas)) + 1)
		Col   = ($lastLocal % $grid)
		Row   = ([int]([Math]::Floor($lastLocal / $grid)))
		X     = (($lastLocal % $grid) * $cellSize + $padding)
		Y     = (([int]([Math]::Floor($lastLocal / $grid))) * $cellSize + $padding)
		Rect  = "last"
	}

	$checkIndexes = @(0, ($grid - 1), $grid, ($slotsPerAtlas - 1), $slotsPerAtlas, $lastIndex)
	$seenChecks = @{}
	foreach ($checkIndex in $checkIndexes) {
		if ($checkIndex -lt 0 -or $checkIndex -ge $ids.Count) {
			throw "Cannot verify slot index $checkIndex. Packed count is $($ids.Count)."
		}
		if ($seenChecks.ContainsKey($checkIndex)) { continue }
		$seenChecks[$checkIndex] = $true

		$actual = $placements[$checkIndex]
		$expected = $knownSlots[$checkIndex]
		if ($null -eq $expected) {
			throw "No expected coordinate for slot $checkIndex."
		}
		if ($actual.Id -ne $ids[$checkIndex] -or
			$actual.AtlasIndex -ne $expected.Atlas -or
			$actual.Column -ne $expected.Col -or
			$actual.Row -ne $expected.Row -or
			$actual.X -ne $expected.X -or
			$actual.Y -ne $expected.Y) {
			throw ("Slot {0} Id {1} got atlas {2} cell ({3},{4}) px ({5},{6}); expected atlas {7} cell ({8},{9}) px ({10},{11})." -f $checkIndex, $actual.Id, $actual.AtlasIndex, $actual.Column, $actual.Row, $actual.X, $actual.Y, $expected.Atlas, $expected.Col, $expected.Row, $expected.X, $expected.Y)
		}

		$bitmap = $atlases[$actual.AtlasIndex]
		if ($bitmap.Width -ne $atlasSize -or $bitmap.Height -ne $atlasSize) {
			throw "Atlas $($actual.AtlasIndex) is not ${atlasSize}x${atlasSize}."
		}
		Assert-EdgePadding -Bitmap $bitmap -CellX ($actual.Column * $cellSize) -CellY ($actual.Row * $cellSize) -Label "Id $($actual.Id)"
		Write-Host ("Verified slot {0} Id {1} atlas {2} cell ({3},{4}) offset ({5},{6}) size 252" -f $actual.Index, $actual.Id, $actual.AtlasIndex, $actual.Column, $actual.Row, $actual.X, $actual.Y)
	}

	$lastAtlas = $atlases[$atlasCount]
	$usedOnLast = $ids.Count % $slotsPerAtlas
	if ($usedOnLast -ne 0) {
		for ($local = $usedOnLast; $local -lt $slotsPerAtlas; $local++) {
			$col = $local % $grid
			$row = [int]([Math]::Floor($local / $grid))
			Assert-CellTransparent -Bitmap $lastAtlas -CellX ($col * $cellSize) -CellY ($row * $cellSize) -Label "empty atlas $atlasCount slot $local"
		}
		Write-Host ("Verified atlas {0} empty slots {1}-{2} are transparent." -f $atlasCount, $usedOnLast, ($slotsPerAtlas - 1))
	}

	foreach ($id in $ids) {
		$after = (Get-FileHash -Algorithm SHA256 -Path (Join-Path $sourceDir "$id.png")).Hash
		if ($after -ne $sourceHashes[$id]) {
			throw "Source portrait $id.png changed while packing."
		}
	}

	New-Item -ItemType Directory -Force -Path $atlasDir | Out-Null
	$existing = @(Get-ChildItem -Path $atlasDir -Filter "UnitPortraitAtlas_*.png" -File)
	if ($existing.Count -gt 0) {
		$backupDir = Join-Path $atlasDir ("backup-before-4x4-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
		New-Item -ItemType Directory -Force -Path $backupDir | Out-Null
		foreach ($file in $existing) {
			Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $backupDir $file.Name)
		}
		Write-Host "Backed up $($existing.Count) atlas file(s) to $backupDir"
	}

	for ($atlasIndex = 1; $atlasIndex -le $atlasCount; $atlasIndex++) {
		$outPath = Join-Path $atlasDir ("UnitPortraitAtlas_{0}.png" -f $atlasIndex)
		$atlases[$atlasIndex].Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
		Write-Host "Wrote $outPath"
	}

	foreach ($file in @(Get-ChildItem -Path $atlasDir -Filter "UnitPortraitAtlas_*.png" -File)) {
		$match = [regex]::Match($file.Name, "^UnitPortraitAtlas_(\d+)\.png$")
		if ($match.Success -and [int]$match.Groups[1].Value -gt $atlasCount) {
			Remove-Item -LiteralPath $file.FullName
			Write-Host "Removed stale $($file.Name)"
		}
	}
}
finally {
	foreach ($bitmap in $atlases.Values) {
		$bitmap.Dispose()
	}
}

foreach ($id in $ids) {
	$after = (Get-FileHash -Algorithm SHA256 -Path (Join-Path $sourceDir "$id.png")).Hash
	if ($after -ne $sourceHashes[$id]) {
		throw "Source portrait $id.png changed after packing."
	}
}

Write-Host ("Portrait atlas pages: {0}. Slots used: {1}. Slots per page: {2}." -f $atlasCount, $ids.Count, $slotsPerAtlas)
