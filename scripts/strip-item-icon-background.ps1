# Generated item icons keep a dark navy plate. Flood-fill from the
# corners so only the subject remains on a transparent PNG.

$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing

function Test-IsBackgroundColor {
	param(
		[System.Drawing.Color]$Color,
		[System.Drawing.Color]$Corner
	)

	$dr = [Math]::Abs($Color.R - $Corner.R)
	$dg = [Math]::Abs($Color.G - $Corner.G)
	$db = [Math]::Abs($Color.B - $Corner.B)
	if ([Math]::Max($dr, [Math]::Max($dg, $db)) -le 48) {
		return $true
	}

	# Dark navy / near-black plate leftover
	if ($Color.R -le 55 -and $Color.G -le 60 -and $Color.B -le 95 -and $Color.B -ge $Color.R) {
		return $true
	}

	return $false
}

function Remove-IconBackground {
	param([string]$Path)

	$src = [System.Drawing.Bitmap]::FromFile($Path)
	$bmp = New-Object System.Drawing.Bitmap $src.Width, $src.Height, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
	$g = [System.Drawing.Graphics]::FromImage($bmp)
	$g.DrawImage($src, 0, 0, $src.Width, $src.Height)
	$g.Dispose()
	$src.Dispose()

	$width = $bmp.Width
	$height = $bmp.Height
	$corner = $bmp.GetPixel(2, 2)
	$visited = New-Object "bool[,]" $width, $height
	$queue = New-Object System.Collections.Generic.Queue[object]
	$lastX = $width - 1
	$lastY = $height - 1
	$midX = [int]($width / 2)
	$midY = [int]($height / 2)
	$seeds = @(
		@(0, 0),
		@($lastX, 0),
		@(0, $lastY),
		@($lastX, $lastY),
		@($midX, 0),
		@($midX, $lastY),
		@(0, $midY),
		@($lastX, $midY)
	)

	foreach ($seed in $seeds) {
		$sx = $seed[0]
		$sy = $seed[1]
		if (-not (Test-IsBackgroundColor $bmp.GetPixel($sx, $sy) $corner)) {
			continue
		}
		$queue.Enqueue(@($sx, $sy))
		$visited[$sx, $sy] = $true
	}

	$dirs = @(@(1, 0), @(-1, 0), @(0, 1), @(0, -1))
	while ($queue.Count -gt 0) {
		$pt = $queue.Dequeue()
		$x = $pt[0]
		$y = $pt[1]
		$bmp.SetPixel($x, $y, [System.Drawing.Color]::Transparent)

		foreach ($dir in $dirs) {
			$nx = $x + $dir[0]
			$ny = $y + $dir[1]
			if ($nx -lt 0 -or $ny -lt 0 -or $nx -ge $width -or $ny -ge $height) {
				continue
			}
			if ($visited[$nx, $ny]) {
				continue
			}
			$pixel = $bmp.GetPixel($nx, $ny)
			if ($pixel.A -eq 0) {
				$visited[$nx, $ny] = $true
				continue
			}
			if (-not (Test-IsBackgroundColor $pixel $corner)) {
				continue
			}
			$visited[$nx, $ny] = $true
			$queue.Enqueue(@($nx, $ny))
		}
	}

	$tmp = "$Path.tmp.png"
	$bmp.Save($tmp, [System.Drawing.Imaging.ImageFormat]::Png)
	$bmp.Dispose()
	Move-Item -Force $tmp $Path
}

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$sourceDir = Join-Path $repoRoot "assets\item-icons\source"
Get-ChildItem -Path $sourceDir -Filter "*.png" | ForEach-Object {
	Remove-IconBackground $_.FullName
	Write-Host "Stripped background: $($_.Name)"
}
