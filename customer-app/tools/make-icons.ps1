# Generates the Android launcher icons (res/mipmap-*/ic_launcher.png) from the Smile Food logo.
# Usage:  pwsh -File tools/make-icons.ps1
param(
  [string]$Source = (Join-Path $PSScriptRoot 'icon-source.png'),
  [string]$ResDir = (Join-Path $PSScriptRoot '..\res')
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$src = [System.Drawing.Image]::FromFile((Resolve-Path $Source))
try {
  # The logo is a wide wordmark (1100x293). Crop the chef-hat emblem on the left.
  $cropX = 0; $cropY = 0; $cropW = [int]($src.Width * 0.245); $cropH = [int]($src.Height * 0.825)

  $master = New-Object System.Drawing.Bitmap 512, 512
  $g = [System.Drawing.Graphics]::FromImage($master)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $g.Clear([System.Drawing.Color]::FromArgb(255, 251, 242, 226))   # warm cream

  $targetH = 360
  $targetW = [int]($cropW * $targetH / $cropH)
  $dx = [int]((512 - $targetW) / 2)
  $dy = [int]((512 - $targetH) / 2)
  $destRect = New-Object System.Drawing.Rectangle $dx, $dy, $targetW, $targetH
  $srcRect = New-Object System.Drawing.Rectangle $cropX, $cropY, $cropW, $cropH
  $g.DrawImage($src, $destRect, $srcRect, [System.Drawing.GraphicsUnit]::Pixel)
  $g.Dispose()

  $sizes = @{ 'mdpi' = 48; 'hdpi' = 72; 'xhdpi' = 96; 'xxhdpi' = 144; 'xxxhdpi' = 192 }
  foreach ($k in $sizes.Keys) {
    $dir = Join-Path $ResDir ("mipmap-" + $k)
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $bmp = New-Object System.Drawing.Bitmap $sizes[$k], $sizes[$k]
    $gg = [System.Drawing.Graphics]::FromImage($bmp)
    $gg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $gg.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $gg.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $gg.DrawImage($master, 0, 0, $sizes[$k], $sizes[$k])
    $gg.Dispose()
    $bmp.Save((Join-Path $dir 'ic_launcher.png'), [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
  }
  $master.Save((Join-Path $PSScriptRoot 'icon-512.png'), [System.Drawing.Imaging.ImageFormat]::Png)
  $master.Dispose()
  Write-Output "icons written to $ResDir"
} finally { $src.Dispose() }
