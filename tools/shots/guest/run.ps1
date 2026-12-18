# Guest entry point for article screenshots. ASCII only.
param(
    [Parameter(Mandatory = $true)][string]$Root,
    [Parameter(Mandatory = $true)][string]$OutDir,
    [Parameter(Mandatory = $true)][string]$Profile,
    [Parameter(Mandatory = $true)][string]$Bred4Exe,
    [string]$Bred3Exe = '',
    [Parameter(Mandatory = $true)][string]$JQuery,
    [Parameter(Mandatory = $true)][string]$FixturesDir
)
$ErrorActionPreference = 'Stop'
$script:OutDir = $OutDir
$script:Bred4Exe = $Bred4Exe
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

foreach ($p in @($Root, $Profile, $Bred4Exe, $JQuery, $FixturesDir)) {
    if (-not (Test-Path $p)) { throw "missing input: $p" }
}
foreach ($n in @('sample.c', 'foo4.txt')) {
    $p = Join-Path $FixturesDir $n
    if (-not (Test-Path $p)) { throw "missing fixture: $p" }
}
if ($Bred3Exe -ne '' -and -not (Test-Path $Bred3Exe)) {
    throw "missing Bred3: $Bred3Exe"
}

. (Join-Path $PSScriptRoot 'lib.ps1')
. $Profile

$context = [pscustomobject]@{
    Root = $Root
    OutDir = $OutDir
    Bred4Exe = $Bred4Exe
    Bred3Exe = $Bred3Exe
    JQuery = $JQuery
    FixturesDir = $FixturesDir
}

try {
    Assert-Screen $script:ExpectedScreen
    if (-not (Get-Command Invoke-ArticleShots -ErrorAction SilentlyContinue)) {
        throw 'profile does not define Invoke-ArticleShots'
    }
    Invoke-ArticleShots $context
} catch {
    Add-ShotError $_.Exception.Message
} finally {
    Write-ShotsResult $OutDir
    $log = Join-Path (Split-Path $Bred4Exe -Parent) 'bred4_dbg.log'
    if (Test-Path $log) {
        Copy-Item $log (Join-Path $OutDir 'bred4_dbg.log') -Force
    }
}
