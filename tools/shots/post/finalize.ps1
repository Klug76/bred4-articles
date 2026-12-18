# Host post-processing for article screenshots. ASCII only.
# Reads raw shots from tools/shots/out and writes final images to
# tools/shots/final. It never overwrites articles/<slug>/images.
#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$RawDir = '',
    [string]$OutDir = '',
    [string]$Profile = 'notepad-replacement'
)
$ErrorActionPreference = 'Stop'
if ($RawDir -eq '') { $RawDir = Join-Path $PSScriptRoot '..\out' }
if ($OutDir -eq '') { $OutDir = Join-Path $PSScriptRoot '..\final' }
$profilePath = Join-Path $PSScriptRoot "..\guest\profiles\$Profile.ps1"
if (-not (Test-Path $profilePath)) { throw "missing profile: $profilePath" }
. $profilePath
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
Add-Type -AssemblyName System.Drawing

function Get-ImageSize([string]$path) {
    $img = [System.Drawing.Image]::FromFile($path)
    try { return @{ Width = $img.Width; Height = $img.Height } }
    finally { $img.Dispose() }
}

function Assert-Size([string]$path, [int]$width, [int]$height) {
    $size = Get-ImageSize $path
    if ($size.Width -ne $width -or $size.Height -ne $height) {
        throw ("{0} is {1}x{2}, expected {3}x{4}" -f
            (Split-Path $path -Leaf), $size.Width, $size.Height,
            $width, $height)
    }
}

function Save-Scaled([string]$inPath, [string]$outPath, [int]$width) {
    $img = [System.Drawing.Image]::FromFile($inPath)
    try {
        $height = [int][Math]::Round($img.Height * $width / $img.Width)
        $bmp = New-Object System.Drawing.Bitmap $width, $height
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $g.DrawImage($img, 0, 0, $width, $height)
            $bmp.Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
        } finally {
            $g.Dispose(); $bmp.Dispose()
        }
        Write-Host ("[scale] {0} -> {1}x{2}" -f
            (Split-Path $inPath -Leaf), $width, $height)
    } finally { $img.Dispose() }
}

function Save-Crop([string]$inPath, [string]$outPath,
                   [int]$x, [int]$y, [int]$width, [int]$height) {
    $img = [System.Drawing.Image]::FromFile($inPath)
    try {
        if ($x + $width -gt $img.Width -or $y + $height -gt $img.Height) {
            throw ("crop {0} outside {1}" -f
                (Split-Path $inPath -Leaf), (Split-Path $outPath -Leaf))
        }
        $bmp = New-Object System.Drawing.Bitmap $width, $height
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.DrawImage($img,
                (New-Object System.Drawing.Rectangle 0, 0, $width, $height),
                (New-Object System.Drawing.Rectangle $x, $y, $width, $height),
                [System.Drawing.GraphicsUnit]::Pixel)
            $bmp.Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
        } finally {
            $g.Dispose(); $bmp.Dispose()
        }
        Write-Host ("[crop] {0} -> {1}x{2}" -f
            (Split-Path $inPath -Leaf), $width, $height)
    } finally { $img.Dispose() }
}

function Save-Composite([string]$outPath, $plan) {
    $b3 = [System.Drawing.Image]::FromFile(
        (Join-Path $RawDir $plan.Bred3))
    $b4 = [System.Drawing.Image]::FromFile(
        (Join-Path $RawDir $plan.Bred4))
    try {
        $width = [int]$plan.Width
        $header = [int]$plan.Header
        $cropH = [int]$plan.CropH
        $gap = [int]$plan.Gap
        $height = $header * 2 + $cropH * 2 + $gap
        $comp = New-Object System.Drawing.Bitmap $width, $height
        $g = [System.Drawing.Graphics]::FromImage($comp)
        try {
            $g.Clear([System.Drawing.Color]::White)
            $font = New-Object System.Drawing.Font(
                'Segoe UI', 11, [System.Drawing.FontStyle]::Bold)
            $light = New-Object System.Drawing.SolidBrush(
                [System.Drawing.Color]::FromArgb(243, 244, 246))
            $dark = New-Object System.Drawing.SolidBrush(
                [System.Drawing.Color]::FromArgb(31, 41, 55))
            try {
                $g.FillRectangle($light, 0, 0, $width, $header)
                $g.DrawString($plan.Bred3Label, $font,
                    [System.Drawing.Brushes]::Black, 8, 4)
                $g.DrawImage($b3,
                    (New-Object System.Drawing.Rectangle 0, $header, $width, $cropH),
                    (New-Object System.Drawing.Rectangle 0, $plan.CropY, $width, $cropH),
                    [System.Drawing.GraphicsUnit]::Pixel)
                $y2 = $header + $cropH + $gap
                $g.FillRectangle($dark, 0, $y2, $width, $header)
                $g.DrawString($plan.Bred4Label, $font,
                    [System.Drawing.Brushes]::White, 8, ($y2 + 4))
                $g.DrawImage($b4,
                    (New-Object System.Drawing.Rectangle 0, ($y2 + $header), $width, $cropH),
                    (New-Object System.Drawing.Rectangle 0, $plan.CropY, $width, $cropH),
                    [System.Drawing.GraphicsUnit]::Pixel)
                $comp.Save($outPath, [System.Drawing.Imaging.ImageFormat]::Png)
            } finally {
                $font.Dispose(); $light.Dispose(); $dark.Dispose()
            }
        } finally {
            $g.Dispose(); $comp.Dispose()
        }
        Write-Host ("[composite] {0} -> {1}x{2}" -f
            (Split-Path $outPath -Leaf), $width, $height)
    } finally {
        $b3.Dispose(); $b4.Dispose()
    }
}

foreach ($name in $FinalPlan.Keys) {
    $plan = $FinalPlan[$name]
    $src = Join-Path $RawDir $plan.Source
    if (-not (Test-Path $src)) { throw "missing raw shot: $src" }
    if ($ExpectedShots.Contains($plan.Source)) {
        $expected = $ExpectedShots[$plan.Source]
        Assert-Size $src $expected.Width $expected.Height
    }
    $dst = Join-Path $OutDir $name
    if ($plan.Mode -eq 'crop') {
        Save-Crop $src $dst $plan.X $plan.Y $plan.Width $plan.Height
        Assert-Size $dst $plan.Width $plan.Height
    } elseif ($plan.Mode -eq 'scale') {
        Save-Scaled $src $dst $plan.Width
    } else {
        throw "unknown mode: $($plan.Mode)"
    }
}

if ($CompositePlan) {
    $b3 = Join-Path $RawDir $CompositePlan.Bred3
    $b4 = Join-Path $RawDir $CompositePlan.Bred4
    foreach ($src in @($b3, $b4)) {
        if (-not (Test-Path $src)) { throw "missing raw shot: $src" }
        if ($ExpectedShots.Contains((Split-Path $src -Leaf))) {
            $expected = $ExpectedShots[(Split-Path $src -Leaf)]
            Assert-Size $src $expected.Width $expected.Height
        }
    }
    Save-Composite (Join-Path $OutDir $CompositePlan.Out) $CompositePlan
    Assert-Size (Join-Path $OutDir $CompositePlan.Out) `
        ([int]$CompositePlan.Width) `
        ([int]$CompositePlan.Header * 2 + [int]$CompositePlan.CropH * 2 +
         [int]$CompositePlan.Gap)
}

Write-Host "[done] final images in $OutDir"
