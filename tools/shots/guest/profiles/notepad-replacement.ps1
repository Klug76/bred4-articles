# Article profile: notepad-replacement. ASCII only.
$script:ExpectedScreen = @{ Width = 1024; Height = 768; Dpi = 96 }
$script:ExpectedJQuerySha256 = '86346F3E414B3B52466453171ABCDDA46E9396C1C3CA3A783D07AA2D645C3339'
$script:ExpectedBred3Sha256 = '1490411BAAD04F6A0BA5E2AF63A224A01DDE6740D853CB21C494034353EF2C21'

$script:ExpectedShots = [ordered]@{
    'fig-02-bred3-utf8-030' = @{ Width = 1024; Height = 720 }
    'fig-02-bred4-utf8-030' = @{ Width = 1024; Height = 720 }
    'fig-04-minified-wrap-030' = @{ Width = 746; Height = 553 }
    'fig-05-open-dialog-030' = @{ Width = 819; Height = 456 }
    'fig-06-bred4-main-030' = @{ Width = 1024; Height = 720 }
}

$script:FinalPlan = [ordered]@{
    'fig-06-bred4-main.png' = @{
        Source = 'fig-06-bred4-main-030.png'
        Mode = 'crop'; X = 0; Y = 0; Width = 760; Height = 720
    }
    'fig-04-minified-wrap.png' = @{
        Source = 'fig-04-minified-wrap-030.png'
        Mode = 'scale'; Width = 760
    }
    'fig-05-open-dialog.png' = @{
        Source = 'fig-05-open-dialog-030.png'
        Mode = 'scale'; Width = 760
    }
}

$script:CompositePlan = @{
    Out = 'fig-02-bred3-vs-bred4.png'
    Bred3 = 'fig-02-bred3-utf8-030.png'
    Bred4 = 'fig-02-bred4-utf8-030.png'
    CropY = 88; CropH = 190; Header = 28; Gap = 8; Width = 760
    Bred3Label = 'Bred3 3.0.3U - UTF-8 selected manually'
    Bred4Label = 'Bred4 0.3.0 - UTF-8 auto-detected'
}

$script:HtmlPlan = @(
    @{ Html = 'images/src/fig-03-architecture.html'
       Out = 'fig-03-architecture.png'; Width = 760; Height = 560 },
    @{ Html = 'images/src/cover-2015-2026.html'
       Out = 'cover.png'; Width = 1600; Height = 900 }
)

function Test-SelectionShot([string]$path) {
    $bmp = [System.Drawing.Bitmap]::FromFile($path)
    $count = 0
    try {
        for ($y = 40; $y -lt 500; $y += 2) {
            for ($x = 40; $x -lt 740; $x += 2) {
                $c = $bmp.GetPixel($x, $y)
                if ($c.R -eq 115 -and $c.G -eq 76 -and $c.B -eq 158) {
                    $count++
                }
            }
        }
    } finally {
        $bmp.Dispose()
    }
    return $count -ge 1000
}

function Invoke-ArticleShots($ctx) {
    $apps = @()
    try {
        Kill-ByName 'bred4'
        Kill-ByName 'bred3_2k'
        Remove-Item (Join-Path $env:LOCALAPPDATA 'Bred4') -Recurse -Force `
            -ErrorAction SilentlyContinue
        Set-Look 'dark'

        $sample = Join-Path $ctx.FixturesDir 'sample.c'
        $foo = Join-Path $ctx.FixturesDir 'foo4.txt'
        $mini = $ctx.JQuery

        # fig-06: C highlighting with a multi-line selection.
        $p = Start-App $ctx.Bred4Exe $sample
        $apps += $p
        $h = Wait-Window $p.Id 'Bred4MainWnd' 30
        if ($h -eq [IntPtr]::Zero) { throw 'bred4 main window not found' }
        [void][ShotWin]::ShowWindow($h, 3)
        [void][ShotWin]::MoveWindow($h, 0, 0, 1024, 720, $true)
        Start-Sleep -Milliseconds 900
        $edit = Get-EditWindow $h
        if ($edit -eq [IntPtr]::Zero) { throw 'bred4 edit control not found' }
        Select-Range $h $edit 12
        Save-Shot 'fig-06-bred4-main-030' $h
        if (-not (Test-SelectionShot (Join-Path $ctx.OutDir `
                'fig-06-bred4-main-030.png'))) {
            Add-ShotError 'fig-06 selection highlight not found'
        }
        Stop-App $p $h

        # fig-04: minified jQuery, wrap on, vertical scroll in the middle.
        $p = Start-App $ctx.Bred4Exe $mini
        $apps += $p
        $h = Wait-Window $p.Id 'Bred4MainWnd' 30
        if ($h -eq [IntPtr]::Zero) { throw 'bred4 minified window not found' }
        [void][ShotWin]::MoveWindow($h, 0, 0, 760, 560, $true)
        Start-Sleep -Milliseconds 900
        [void](Post-Cmd $h 500)
        Start-Sleep -Milliseconds 1500
        $edit = Get-EditWindow $h
        if ($edit -eq [IntPtr]::Zero) { throw 'bred4 minified edit not found' }
        $before = Get-ScrollPos $edit
        Scroll-Middle $edit
        $after = Get-ScrollPos $edit
        if ($before -ge 0 -and $after -le $before) {
            Add-ShotError 'fig-04 scroll position did not change'
        }
        Save-Shot 'fig-04-minified-wrap-030' $h
        Stop-App $p $h

        # fig-02: Bred4 side, dark.
        Set-Look 'dark'
        $p = Start-App $ctx.Bred4Exe $foo
        $apps += $p
        $h = Wait-Window $p.Id 'Bred4MainWnd' 30
        if ($h -eq [IntPtr]::Zero) { throw 'bred4 emoji window not found' }
        [void][ShotWin]::ShowWindow($h, 3)
        [void][ShotWin]::MoveWindow($h, 0, 0, 1024, 720, $true)
        Start-Sleep -Milliseconds 900
        Save-Shot 'fig-02-bred4-utf8-030' $h
        Stop-App $p $h

        # fig-02: Bred3 side, UTF-8 selected manually.
        if ($ctx.Bred3Exe -eq '') {
            Add-ShotError 'Bred3 exe is missing'
        } else {
            $p = Start-AppArgs $ctx.Bred3Exe @('/UTF-8', $foo)
            $apps += $p
            $deadline = (Get-Date).AddSeconds(20)
            $h = [IntPtr]::Zero
            while ((Get-Date) -lt $deadline) {
                $h = Get-LargestWindow $p.Id
                if ($h -ne [IntPtr]::Zero) { break }
                Start-Sleep -Milliseconds 500
            }
            if ($h -eq [IntPtr]::Zero) {
                Add-ShotError 'Bred3 window not found'
            } else {
                [void][ShotWin]::ShowWindow($h, 3)
                [void][ShotWin]::MoveWindow($h, 0, 0, 1024, 720, $true)
                Start-Sleep -Seconds 1
                Save-Shot 'fig-02-bred3-utf8-030' $h
                Stop-App $p $h
            }
        }

        # fig-05: built-in Open dialog with preview.
        Set-Look 'dark'
        Get-OpenDialogShot $sample 'fig-05-open-dialog-030'
    } catch {
        Add-ShotError $_.Exception.Message
    } finally {
        foreach ($p in $apps) {
            if ($p -and -not $p.HasExited) {
                Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
            }
        }
    }
}
