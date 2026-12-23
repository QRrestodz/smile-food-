# Generates the Android launcher icons (res/mipmap-*/ic_launcher.png), the 512px
# store icon and the website favicon / apple-touch-icon from tools/icon-source.png.
# Usage:  pwsh -File tools/make-icons.ps1
param(
  [string]$Source = (Join-Path $PSScriptRoot 'icon-source.png'),
  [string]$ResDir = (Join-Path $PSScriptRoot '..\res'),
  [string]$RootDir = (Join-Path $PSScriptRoot '..\..')
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

function Save-Scaled([System.Drawing.Image]$img, [int]$w, [int]$h, [string]$path) {
  $bmp = New-Object System.Drawing.Bitmap $w, $h
  $gg = [System.Drawing.Graphics]::FromImage($bmp)
  $gg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $gg.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $gg.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $gg.DrawImage($img, 0, 0, $w, $h)
  $gg.Dispose()
  $dir = Split-Path -Parent $path
  if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
  $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
  $bmp.Dispose()
}

$src = [System.Drawing.Image]::FromFile((Resolve-Path $Source))
try {
  $aspect = $src.Width / $src.Height
  $master = New-Object System.Drawing.Bitmap 512, 512
  $g = [System.Drawing.Graphics]::FromImage($master)
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality

  if ($aspect -gt 0.95 -and $aspect -lt 1.05) {
    # Square app icon: use the whole image, full-bleed.
    $srcRect = New-Object System.Drawing.Rectangle 0, 0, $src.Width, $src.Height
    $destRect = New-Object System.Drawing.Rectangle 0, 0, 512, 512
    $g.DrawImage($src, $destRect, $srcRect, [System.Drawing.GraphicsUnit]::Pixel)
  } else {
    # Legacy wide wordmark: crop the chef-hat emblem on the left onto warm cream.
    $g.Clear([System.Drawing.Color]::FromArgb(255, 251, 242, 226))
    $cropX = 0; $cropY = 0; $cropW = [int]($src.Width * 0.245); $cropH = [int]($src.Height * 0.825)
    $targetH = 360
    $targetW = [int]($cropW * $targetH / $cropH)
    $dx = [int]((512 - $targetW) / 2)
    $dy = [int]((512 - $targetH) / 2)
    $destRect = New-Object System.Drawing.Rectangle $dx, $dy, $targetW, $targetH
    $srcRect = New-Object System.Drawing.Rectangle $cropX, $cropY, $cropW, $cropH
    $g.DrawImage($src, $destRect, $srcRect, [System.Drawing.GraphicsUnit]::Pixel)
  }
  $g.Dispose()

  $sizes = @{ 'mdpi' = 48; 'hdpi' = 72; 'xhdpi' = 96; 'xxhdpi' = 144; 'xxxhdpi' = 192 }
  foreach ($k in $sizes.Keys) {
    Save-Scaled $master $sizes[$k] $sizes[$k] (Join-Path $ResDir ("mipmap-" + $k + "\ic_launcher.png"))
  }
  $master.Save((Join-Path $PSScriptRoot 'icon-512.png'), [System.Drawing.Imaging.ImageFormat]::Png)
  $master.Dispose()

  # Website icons (drawn straight from the source for maximum sharpness).
  if ($RootDir) {
    Save-Scaled $src 64 64 (Join-Path $RootDir 'favicon.png')
    Save-Scaled $src 180 180 (Join-Path $RootDir 'apple-touch-icon.png')
  }
  Write-Output "icons written to $ResDir"
} finally { $src.Dispose() }
