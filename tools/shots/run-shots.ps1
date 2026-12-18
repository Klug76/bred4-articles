# Host orchestrator for article screenshots. ASCII only.
# It does not create or delete the VM: pass a disposable clone created by the
# local vm-ui-test lab. The clone must be separate from bred4 project clones.
#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$VmName,
    [Parameter(Mandatory = $true)][string]$GuestUser,
    [SecureString]$GuestPassword,
    [Parameter(Mandatory = $true)][string]$GuestRoot,
    [Parameter(Mandatory = $true)][string]$Bred4Exe,
    [string]$Bred3Exe = '',
    [string]$AssetsZip = '',
    [Parameter(Mandatory = $true)][string]$FixturesDir,
    [Parameter(Mandatory = $true)][string]$JQuery,
    [string]$Profile = 'notepad-replacement',
    [string]$OutDir = '',
    [string]$TaskName = 'Bred4ArticleShots',
    [int]$TimeoutMin = 10
)
$ErrorActionPreference = 'Stop'
if ($OutDir -eq '') { $OutDir = Join-Path $PSScriptRoot 'out' }

if ($VmName -notmatch '^articles-') {
    throw "Use a separate article clone named articles-*: $VmName"
}
foreach ($p in @($Bred4Exe, $JQuery, $FixturesDir)) {
    if (-not (Test-Path $p)) { throw "missing input: $p" }
}
foreach ($n in @('sample.c', 'foo4.txt')) {
    if (-not (Test-Path (Join-Path $FixturesDir $n))) {
        throw "missing fixture: $n"
    }
}
if ($Bred3Exe -ne '' -and -not (Test-Path $Bred3Exe)) {
    throw "missing Bred3: $Bred3Exe"
}
if ($AssetsZip -ne '' -and -not (Test-Path $AssetsZip)) {
    throw "missing assets: $AssetsZip"
}
$profilePath = Join-Path $PSScriptRoot "guest/profiles/$Profile.ps1"
$libPath = Join-Path $PSScriptRoot 'guest/lib.ps1'
$runPath = Join-Path $PSScriptRoot 'guest/run.ps1'
foreach ($p in @($profilePath, $libPath, $runPath)) {
    if (-not (Test-Path $p)) { throw "missing harness file: $p" }
}
if ($GuestRoot -match "'") { throw "GuestRoot must not contain a single quote" }

if (-not $GuestPassword) {
    if ($env:BRED4_SHOTS_GUEST_PASSWORD) {
        $GuestPassword = ConvertTo-SecureString `
            $env:BRED4_SHOTS_GUEST_PASSWORD -AsPlainText -Force
    } else {
        $GuestPassword = Read-Host -AsSecureString ("Password for {0}" -f $GuestUser)
    }
}
$cred = New-Object System.Management.Automation.PSCredential(
    $GuestUser, $GuestPassword)

$guestGuest = Join-Path $GuestRoot 'guest'
$guestApps = Join-Path $GuestRoot 'apps'
$guestOut = Join-Path $GuestRoot 'out'
$guestFixtures = Join-Path $GuestRoot 'fixtures'
$guestProfile = Join-Path $GuestRoot 'profile'
$hostOut = $OutDir
New-Item -ItemType Directory -Path $hostOut -Force | Out-Null

function Push-File([string]$local, [string]$remote) {
    $bytes = [IO.File]::ReadAllBytes($local)
    $chunk = 262144
    for ($off = 0; $off -lt $bytes.Length; $off += $chunk) {
        $len = [Math]::Min($chunk, $bytes.Length - $off)
        $b64 = [Convert]::ToBase64String($bytes, $off, $len)
        $first = ($off -eq 0)
        $null = Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
            param($b, $p, $f)
            $raw = [Convert]::FromBase64String($b)
            if ($f) {
                [IO.File]::WriteAllBytes($p, $raw)
            } else {
                $fs = [IO.File]::Open($p, [IO.FileMode]::Append)
                try { $fs.Write($raw, 0, $raw.Length) } finally { $fs.Close() }
            }
        } -ArgumentList $b64, $remote, $first
    }
    $remoteLen = Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
        param($p) (Get-Item $p).Length
    } -ArgumentList $remote
    if ($remoteLen -ne $bytes.Length) {
        throw "transfer $remote`: $remoteLen != $($bytes.Length) bytes"
    }
    Write-Host ("[push] {0} -> {1} ({2} bytes)" -f
        (Split-Path $local -Leaf), $remote, $bytes.Length)
}

function Push-Text([string]$text, [string]$remote) {
    $null = Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
        param($p, $t)
        New-Item -ItemType Directory -Path (Split-Path $p -Parent) -Force |
            Out-Null
        [IO.File]::WriteAllText($p, $t,
            (New-Object System.Text.UTF8Encoding($false)))
    } -ArgumentList $remote, $text
}

function Wait-PsDirect([int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $null = Invoke-Command -VMName $VmName -Credential $cred `
                -ScriptBlock { $true } -ErrorAction Stop
            return
        } catch { Start-Sleep -Seconds 2 }
    }
    throw "PowerShell Direct to $VmName not ready in $seconds s"
}

function Stop-GuestTask {
    $null = Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
        param($name)
        Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    } -ArgumentList $TaskName
}

function Remove-GuestTask {
    $null = Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
        param($name)
        Unregister-ScheduledTask -TaskName $name -Confirm:$false `
            -ErrorAction SilentlyContinue
    } -ArgumentList $TaskName
}

function Pull-Output {
    $files = @(Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
        param($d)
        if (Test-Path $d) {
            Get-ChildItem -Path $d -File | Select-Object -ExpandProperty Name
        }
    } -ArgumentList $guestOut)
    foreach ($name in $files) {
        $bytes = Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
            param($p)
            if (Test-Path $p) { [IO.File]::ReadAllBytes($p) }
        } -ArgumentList (Join-Path $guestOut $name)
        if ($null -ne $bytes) {
            [IO.File]::WriteAllBytes((Join-Path $hostOut $name), $bytes)
            Write-Host ("[pull] {0} ({1} bytes)" -f $name, $bytes.Length)
        }
    }
}

function Write-Inputs {
    $inputs = [ordered]@{}
    foreach ($item in @(
        @{ Name = 'bred4'; Path = $Bred4Exe },
        @{ Name = 'bred3'; Path = $Bred3Exe },
        @{ Name = 'jquery'; Path = $JQuery },
        @{ Name = 'assets'; Path = $AssetsZip }
    )) {
        if ($item.Path -eq '' -or -not (Test-Path $item.Path)) { continue }
        $file = Get-Item $item.Path
        $inputs[$item.Name] = [ordered]@{
            path = $file.FullName
            bytes = $file.Length
            sha256 = (Get-FileHash -Algorithm SHA256 $item.Path).Hash
        }
    }
    [IO.File]::WriteAllText((Join-Path $hostOut 'inputs.json'),
        ($inputs | ConvertTo-Json -Depth 4),
        (New-Object System.Text.UTF8Encoding($false)))
}

Wait-PsDirect 120
$null = Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
    param($a, $b, $c, $d, $e)
    New-Item -ItemType Directory -Path $a, $b, $c, $d, $e -Force |
        Out-Null
} -ArgumentList $guestGuest, $guestApps, $guestOut, $guestFixtures, $guestProfile

Push-File $Bred4Exe (Join-Path $guestApps 'bred4.exe')
if ($Bred3Exe -ne '') {
    Push-File $Bred3Exe (Join-Path $guestApps 'bred3_2k.exe')
}
if ($AssetsZip -ne '') {
    Push-File $AssetsZip (Join-Path $guestApps 'assets.zip')
    $null = Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
        param($a)
        $dst = Join-Path $a 'assets'
        if (Test-Path $dst) { Remove-Item $dst -Recurse -Force }
        Expand-Archive -Path (Join-Path $a 'assets.zip') `
            -DestinationPath $dst -Force
    } -ArgumentList $guestApps
}
Push-File $JQuery (Join-Path $guestFixtures 'jquery.min.js')
Push-File (Join-Path $FixturesDir 'sample.c') `
    (Join-Path $guestFixtures 'sample.c')
Push-File (Join-Path $FixturesDir 'foo4.txt') `
    (Join-Path $guestFixtures 'foo4.txt')
Push-File $libPath (Join-Path $guestGuest 'lib.ps1')
Push-File $runPath (Join-Path $guestGuest 'run.ps1')
Push-File $profilePath (Join-Path $guestProfile (Split-Path $profilePath -Leaf))

$bred3Guest = if ($Bred3Exe -ne '') {
    Join-Path $guestApps 'bred3_2k.exe'
} else { '' }
$taskText = @"
& '$guestGuest\run.ps1' -Root '$GuestRoot' -OutDir '$guestOut' -Profile '$guestProfile\$(Split-Path $profilePath -Leaf)' -Bred4Exe '$guestApps\bred4.exe' -Bred3Exe '$bred3Guest' -JQuery '$guestFixtures\jquery.min.js' -FixturesDir '$guestFixtures' *> '$guestOut\guest.log'
"@
Push-Text $taskText (Join-Path $guestGuest 'task.ps1')

$null = Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
    param($name, $scriptPath, $out)
    Stop-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $name -Confirm:$false `
        -ErrorAction SilentlyContinue
    Get-ChildItem -Path $out -File -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
        -Argument ('-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass ' +
                  ('-File "{0}"' -f $scriptPath))
    $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME `
        -LogonType Interactive -RunLevel Highest
    Register-ScheduledTask -TaskName $name -Action $action `
        -Principal $principal -Force | Out-Null
    Start-ScheduledTask -TaskName $name
} -ArgumentList $TaskName, (Join-Path $guestGuest 'task.ps1'), $guestOut

$done = $false
$pulled = $false
try {
    $deadline = (Get-Date).AddMinutes($TimeoutMin)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 3
        $done = Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
            param($p) Test-Path $p
        } -ArgumentList (Join-Path $guestOut 'done.txt')
        if ($done) { break }
    }
    if (-not $done) { throw "guest did not finish in $TimeoutMin min" }
    Pull-Output
    $pulled = $true
    Write-Inputs

    $shotsPath = Join-Path $hostOut 'shots.json'
    if (-not (Test-Path $shotsPath)) { throw "missing $shotsPath" }
    $data = Get-Content $shotsPath -Raw | ConvertFrom-Json
    if ($data.status -ne 'PASS') {
        throw ("guest status is {0}: {1}" -f $data.status,
               ($data.errors -join '; '))
    }
    if ($data.errors -and @($data.errors).Count -gt 0) {
        throw ("guest errors: {0}" -f ($data.errors -join '; '))
    }

    . $profilePath
    if ($ExpectedScreen) {
        $screen = Invoke-Command -VMName $VmName -Credential $cred -ScriptBlock {
            Add-Type -AssemblyName System.Windows.Forms
            $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
            '{0}x{1}' -f $b.Width, $b.Height
        }
        $expectedScreenText = '{0}x{1}' -f $ExpectedScreen.Width, $ExpectedScreen.Height
        if ($screen -ne $expectedScreenText) {
            throw "screen is $screen, expected $expectedScreenText"
        }
        if ($data.dpi -ne $ExpectedScreen.Dpi) {
            throw "DPI is $($data.dpi), expected $($ExpectedScreen.Dpi)"
        }
    }
    if ($ExpectedJQuerySha256) {
        $hash = (Get-FileHash -Algorithm SHA256 $JQuery).Hash
        if ($hash -ne $ExpectedJQuerySha256) {
            throw "jQuery hash $hash, expected $ExpectedJQuerySha256"
        }
    }
    if ($ExpectedBred3Sha256 -and $Bred3Exe -ne '') {
        $hash = (Get-FileHash -Algorithm SHA256 $Bred3Exe).Hash
        if ($hash -ne $ExpectedBred3Sha256) {
            throw "Bred3 hash $hash, expected $ExpectedBred3Sha256"
        }
    }
    foreach ($name in $ExpectedShots.Keys) {
        $shot = @($data.shots | Where-Object { $_.name -eq $name }) |
            Select-Object -First 1
        if (-not $shot) { throw "missing shot: $name" }
        $expected = $ExpectedShots[$name]
        if ($shot.width -ne $expected.Width -or
                $shot.height -ne $expected.Height) {
            throw ("shot {0} is {1}x{2}, expected {3}x{4}" -f
                   $name, $shot.width, $shot.height,
                   $expected.Width, $expected.Height)
        }
    }
    Write-Host ("[done] {0} shots, status PASS" -f @($data.shots).Count)
} finally {
    try { Stop-GuestTask } catch { }
    try { Remove-GuestTask } catch { }
    if (-not $pulled) {
        try { Pull-Output } catch { }
        try { Write-Inputs } catch { }
    }
}
