# unit-portraits/source 를 얼굴 중심으로 잘라
# unit-icons/source/{같은 파일명}.png (256x256) 로 만듭니다.
# 크롭은 원본 한 변 대비 비율(left, top, size)입니다.

$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing

$iconSize = 256

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$sourceDir = Join-Path $repoRoot "assets\unit-portraits\source"
$outDir = Join-Path $repoRoot "assets\unit-icons\source"

# Id -> left, top, size (0~1, 정사각형 원본 기준)
$crops = @{
	1   = @(0.14, 0.06, 0.72)
	2   = @(0.12, 0.04, 0.74)
	101 = @(0.08, 0.00, 0.70)
	102 = @(0.10, 0.02, 0.70)
	103 = @(0.12, 0.00, 0.50)
	104 = @(0.22, 0.00, 0.54)
	105 = @(0.26, 0.14, 0.48)
	106 = @(0.34, 0.04, 0.34)
	107 = @(0.18, 0.00, 0.58)
	108 = @(0.08, 0.02, 0.50)
	109 = @(0.22, 0.00, 0.52)
	110 = @(0.24, 0.00, 0.50)
	# 111~120 은 101~110 과 같은 구도의 재질 변형
	111 = @(0.08, 0.00, 0.70)
	112 = @(0.10, 0.02, 0.70)
	113 = @(0.12, 0.00, 0.50)
	114 = @(0.22, 0.00, 0.54)
	115 = @(0.26, 0.14, 0.48)
	116 = @(0.34, 0.04, 0.34)
	117 = @(0.18, 0.00, 0.58)
	118 = @(0.08, 0.02, 0.50)
	119 = @(0.22, 0.00, 0.52)
	120 = @(0.24, 0.00, 0.50)
	121 = @(0.20, 0.00, 0.52)
	122 = @(0.30, 0.00, 0.40)
	123 = @(0.26, 0.00, 0.46)
	124 = @(0.26, 0.14, 0.46)
	125 = @(0.24, 0.02, 0.48)
	126 = @(0.22, 0.00, 0.54)
	127 = @(0.26, 0.00, 0.48)
	128 = @(0.32, 0.12, 0.32)
	129 = @(0.16, 0.02, 0.62)
	130 = @(0.14, 0.02, 0.64)
	131 = @(0.24, 0.10, 0.50)
	132 = @(0.30, 0.00, 0.44)
	133 = @(0.08, 0.04, 0.48)
	134 = @(0.18, 0.00, 0.62)
	135 = @(0.16, 0.06, 0.60)
	136 = @(0.18, 0.10, 0.60)
	137 = @(0.28, 0.20, 0.36)
	138 = @(0.16, 0.06, 0.64)
	139 = @(0.34, 0.20, 0.32)
	140 = @(0.22, 0.00, 0.56)
}

function Clamp-Crop {
	param(
		[int]$ImageSize,
		[double]$Left,
		[double]$Top,
		[double]$Size
	)

	$crop = [Math]::Max(1, [int][Math]::Round($ImageSize * $Size))
	$x = [int][Math]::Round($ImageSize * $Left)
	$y = [int][Math]::Round($ImageSize * $Top)

	if ($x -lt 0) { $x = 0 }
	if ($y -lt 0) { $y = 0 }
	if ($x + $crop -gt $ImageSize) { $x = $ImageSize - $crop }
	if ($y + $crop -gt $ImageSize) { $y = $ImageSize - $crop }
	if ($x -lt 0) { $x = 0 }
	if ($y -lt 0) { $y = 0 }
	if ($crop -gt $ImageSize) { $crop = $ImageSize }

	return @{ X = $x; Y = $y; Size = $crop }
}

if (-not (Test-Path $sourceDir)) {
	throw "Portrait source not found: $sourceDir"
}

New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$files = Get-ChildItem -Path $sourceDir -Filter "*.png" | Sort-Object Name
if ($files.Count -eq 0) {
	throw "No portrait png files in $sourceDir"
}

foreach ($file in $files) {
	$id = 0
	if (-not [int]::TryParse([System.IO.Path]::GetFileNameWithoutExtension($file.Name), [ref]$id)) {
		Write-Warning "Skip non-numeric portrait: $($file.Name)"
		continue
	}

	if (-not $crops.ContainsKey($id)) {
		throw "No face crop defined for portrait Id $id"
	}

	$spec = $crops[$id]
	$src = New-Object System.Drawing.Bitmap $file.FullName
	try {
		if ($src.Width -ne $src.Height) {
			throw "Portrait $($file.Name) is not square: $($src.Width)x$($src.Height)"
		}

		$rect = Clamp-Crop -ImageSize $src.Width -Left $spec[0] -Top $spec[1] -Size $spec[2]
		$out = New-Object System.Drawing.Bitmap $iconSize, $iconSize, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
		$g = [System.Drawing.Graphics]::FromImage($out)
		try {
			$g.Clear([System.Drawing.Color]::Transparent)
			$g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
			$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
			$g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
			$g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality

			$srcRect = New-Object System.Drawing.Rectangle $rect.X, $rect.Y, $rect.Size, $rect.Size
			$destRect = New-Object System.Drawing.Rectangle 0, 0, $iconSize, $iconSize
			$g.DrawImage($src, $destRect, $srcRect, [System.Drawing.GraphicsUnit]::Pixel)
		}
		finally {
			$g.Dispose()
		}

		$outPath = Join-Path $outDir $file.Name
		$out.Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
		$out.Dispose()
		Write-Host ("Icon {0} crop ({1},{2}) {3}px -> {4}" -f $id, $rect.X, $rect.Y, $rect.Size, $outPath)
	}
	finally {
		$src.Dispose()
	}
}
