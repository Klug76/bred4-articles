# Render HTML image sources to PNG with headless Chrome. ASCII only.
# Writes to tools/shots/final, never to articles/<slug>/images.
#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Chrome,
    [Parameter(Mandatory = $true)][string]$ArticleDir,
    [string]$OutDir = '',
    [string]$Profile = 'notepad-replacement'
)
$ErrorActionPreference = 'Stop'
if ($OutDir -eq '') { $OutDir = Join-Path $PSScriptRoot '..\final' }
$profilePath = Join-Path $PSScriptRoot "..\guest\profiles\$Profile.ps1"
if (-not (Test-Path $profilePath)) { throw "missing profile: $profilePath" }
if (-not (Test-Path $Chrome)) { throw "missing Chrome: $Chrome" }
. $profilePath
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
Add-Type -AssemblyName System.Drawing

function Assert-Size([string]$path, [int]$width, [int]$height) {
    $img = [System.Drawing.Image]::FromFile($path)
    try {
        if ($img.Width -ne $width -or $img.Height -ne $height) {
            throw ("{0} is {1}x{2}, expected {3}x{4}" -f
                (Split-Path $path -Leaf), $img.Width, $img.Height,
                $width, $height)
        }
    } finally { $img.Dispose() }
}

$chromeProfile = Join-Path $OutDir 'chrome-profile'
New-Item -ItemType Directory -Path $chromeProfile -Force | Out-Null

foreach ($job in $HtmlPlan) {
    $html = Join-Path $ArticleDir $job.Html
    if (-not (Test-Path $html)) { throw "missing HTML: $html" }
    $out = Join-Path $OutDir $job.Out
    if (Test-Path $out) { Remove-Item $out -Force }
    $uri = (New-Object System.Uri -ArgumentList $html).AbsoluteUri
    $chromeArgs = @(
        '--headless=new',
        '--disable-gpu',
        '--hide-scrollbars',
        '--no-first-run',
        '--force-device-scale-factor=1',
        ('--user-data-dir={0}' -f $chromeProfile),
        ('--window-size={0},{1}' -f $job.Width, $job.Height),
        ('--screenshot={0}' -f $out),
        $uri
    )
    $proc = Start-Process -FilePath $Chrome -ArgumentList $chromeArgs `
        -Wait -PassThru -NoNewWindow
    if ($proc.ExitCode -ne 0) {
        throw "Chrome exited $($proc.ExitCode) for $($job.Html)"
    }
    if (-not (Test-Path $out)) {
        throw "Chrome did not write $out"
    }
    Assert-Size $out $job.Width $job.Height
    Write-Host ("[html] {0} -> {1}x{2}" -f
        $job.Out, $job.Width, $job.Height)
}

Write-Host "[done] HTML images in $OutDir"
