# Draws the app icons (run once on Windows; the PNGs are committed in static/icons).
Add-Type -AssemblyName System.Drawing
$root = Split-Path $PSScriptRoot -Parent
$dir = Join-Path $root 'static/icons'
New-Item -ItemType Directory -Force $dir | Out-Null

function New-Icon([int]$size, [string]$file) {
    $bmp = New-Object System.Drawing.Bitmap $size, $size
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'
    $g.Clear([System.Drawing.Color]::FromArgb(23, 105, 74))
    $s = $size / 100.0
    # house (kept inside the maskable safe zone)
    $white = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::White)
    $pts = @(
        (New-Object System.Drawing.PointF (50 * $s), (22 * $s)),
        (New-Object System.Drawing.PointF (78 * $s), (46 * $s)),
        (New-Object System.Drawing.PointF (71 * $s), (46 * $s)),
        (New-Object System.Drawing.PointF (71 * $s), (76 * $s)),
        (New-Object System.Drawing.PointF (29 * $s), (76 * $s)),
        (New-Object System.Drawing.PointF (29 * $s), (46 * $s)),
        (New-Object System.Drawing.PointF (22 * $s), (46 * $s))
    )
    $g.FillPolygon($white, [System.Drawing.PointF[]]$pts)
    $font = New-Object System.Drawing.Font 'Segoe UI', ([float](30 * $s)), ([System.Drawing.FontStyle]::Bold), ([System.Drawing.GraphicsUnit]::Pixel)
    $fmt = New-Object System.Drawing.StringFormat
    $fmt.Alignment = 'Center'; $fmt.LineAlignment = 'Center'
    $green = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(23, 105, 74))
    $g.DrawString('$', $font, $green, (New-Object System.Drawing.RectangleF (29 * $s), (44 * $s), (42 * $s), (32 * $s)), $fmt)
    $bmp.Save((Join-Path $dir $file), [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
}
New-Icon 192 'icon-192.png'
New-Icon 512 'icon-512.png'
New-Icon 180 'apple-touch-icon.png'
Write-Host 'Icons written to static/icons'
