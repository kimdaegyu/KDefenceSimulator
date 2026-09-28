Add-Type -AssemblyName System.Drawing
$entries = Get-Content -Raw "$PSScriptRoot/generated-manifest.json" | ConvertFrom-Json
foreach ($entry in $entries) {
    $img = [System.Drawing.Image]::FromFile($entry.path)
    $bitmap = [System.Drawing.Bitmap]::new(1024,1024,[System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $graphics.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
    $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $graphics.DrawImage($img,0,0,1024,1024)
    $bitmap.Save("$PSScriptRoot/source/$($entry.id).png",[System.Drawing.Imaging.ImageFormat]::Png)
    $graphics.Dispose(); $bitmap.Dispose(); $img.Dispose()
}
