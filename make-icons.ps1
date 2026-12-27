<#
  Screen Privacy - draws the shortcut icons (icons\dark.ico and icons\on.ico).
  Only needed if you want to change how they look: edit, then run
      powershell -ExecutionPolicy Bypass -File make-icons.ps1
  and run install.bat again.
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$out = Join-Path $dir 'icons'
New-Item -ItemType Directory -Path $out -Force | Out-Null

function New-RoundRect([single]$x, [single]$y, [single]$w, [single]$h, [single]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = 2 * $r
    $p.AddArc($x, $y, $d, $d, 180, 90)
    $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}
function Get-Rgb($hex) { return [System.Drawing.ColorTranslator]::FromHtml($hex) }

# Draws one size. Everything is laid out on a 256 grid and scaled down.
function New-IconBitmap([int]$size, [bool]$dark) {
    $bmp = New-Object System.Drawing.Bitmap $size, $size, ([System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.ScaleTransform($size / 256, $size / 256)

    # rounded tile
    $tile = New-RoundRect 8 8 240 240 54
    $tileRect = New-Object System.Drawing.RectangleF 8, 8, 240, 240
    if ($dark) { $c1 = Get-Rgb '#3B2A6B'; $c2 = Get-Rgb '#14122B' } else { $c1 = Get-Rgb '#FFC53D'; $c2 = Get-Rgb '#FF8A1F' }
    $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush $tileRect, $c1, $c2, 60
    $g.FillPath($brush, $tile)

    # monitor: frame, screen, stand
    $frameColor = if ($dark) { Get-Rgb '#E6E3F5' } else { Get-Rgb '#FFFFFF' }
    $frame = New-Object System.Drawing.SolidBrush $frameColor
    $g.FillPath($frame, (New-RoundRect 44 58 168 116 16))
    $g.FillRectangle($frame, 116, 172, 24, 22)
    $g.FillPath($frame, (New-RoundRect 84 190 88 16 8))
    $screenColor = if ($dark) { Get-Rgb '#0B0A17' } else { Get-Rgb '#3DA9F5' }
    $g.FillPath((New-Object System.Drawing.SolidBrush $screenColor), (New-RoundRect 56 70 144 92 8))

    if ($dark) {
        # crescent moon on the black screen
        $moon = New-Object System.Drawing.Drawing2D.GraphicsPath
        $moon.AddEllipse(98, 86, 60, 60)
        $cut = New-Object System.Drawing.Drawing2D.GraphicsPath
        $cut.AddEllipse(120, 78, 54, 54)
        $region = New-Object System.Drawing.Region $moon
        $region.Exclude($cut)
        $g.FillRegion((New-Object System.Drawing.SolidBrush (Get-Rgb '#FFD76A')), $region)
    } else {
        # sun on the lit screen
        $sun = New-Object System.Drawing.SolidBrush (Get-Rgb '#FFF3B0')
        $g.FillEllipse($sun, 110, 98, 36, 36)
        $pen = New-Object System.Drawing.Pen (Get-Rgb '#FFF3B0'), 7
        $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
        for ($i = 0; $i -lt 8; $i++) {
            $a = $i * [Math]::PI / 4
            $g.DrawLine($pen, [single](128 + 27 * [Math]::Cos($a)), [single](116 + 27 * [Math]::Sin($a)),
                              [single](128 + 37 * [Math]::Cos($a)), [single](116 + 37 * [Math]::Sin($a)))
        }
    }
    $g.Dispose()
    return $bmp
}

# Writes a multi-size .ico (PNG images inside, which Windows Vista and later read)
function Save-Icon([string]$path, [bool]$dark) {
    $sizes = 256, 64, 48, 32, 24, 16
    $images = @()
    foreach ($s in $sizes) {
        $bmp = New-IconBitmap $s $dark
        $ms = New-Object System.IO.MemoryStream
        $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
        $images += , $ms.ToArray()
        $bmp.Dispose(); $ms.Dispose()
    }
    $fs = [System.IO.File]::Create($path)
    $w = New-Object System.IO.BinaryWriter $fs
    $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$sizes.Count)
    $offset = 6 + 16 * $sizes.Count
    for ($i = 0; $i -lt $sizes.Count; $i++) {
        $s = $sizes[$i]
        $w.Write([byte]($s % 256)); $w.Write([byte]($s % 256))      # 256 is written as 0
        $w.Write([byte]0); $w.Write([byte]0)
        $w.Write([uint16]1); $w.Write([uint16]32)
        $w.Write([uint32]$images[$i].Length); $w.Write([uint32]$offset)
        $offset += $images[$i].Length
    }
    foreach ($img in $images) { $w.Write($img) }
    $w.Close(); $fs.Close()
}

Save-Icon (Join-Path $out 'dark.ico') $true
Save-Icon (Join-Path $out 'on.ico') $false
# previews, to look at the result


Write-Host "Icons written to $out"
