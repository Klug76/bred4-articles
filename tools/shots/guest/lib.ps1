# Shared in-guest helpers for article screenshots. ASCII only.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

if (-not ('ShotWin' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public struct ShotRect { public int Left, Top, Right, Bottom; }
[StructLayout(LayoutKind.Sequential)]
public struct SCROLLINFO {
    public uint cbSize, fMask;
    public int nMin, nMax;
    public uint nPage;
    public int nPos, nTrackPos;
}
public static class ShotWin {
    public delegate bool EnumWindowsProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lp);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr p, EnumWindowsProc cb, IntPtr lp);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassNameW(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextW(IntPtr h, StringBuilder sb, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out ShotRect r);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int hgt, bool repaint);
    [DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint msg, IntPtr wp, IntPtr lp);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int attr, out ShotRect r, int size);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowExW(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern IntPtr SendMessageW(IntPtr h, uint msg, IntPtr wp, IntPtr lp);
    [DllImport("user32.dll")] public static extern bool GetScrollInfo(IntPtr h, int bar, ref SCROLLINFO si);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern uint GetDpiForSystem();
}
'@
}
[void][ShotWin]::SetProcessDPIAware()

$script:shots = @()
$script:errors = @()

function Add-ShotError([string]$message) {
    $script:errors += $message
}

function Get-VisibleRect([IntPtr]$hwnd) {
    $r = New-Object ShotRect
    $hr = [ShotWin]::DwmGetWindowAttribute($hwnd, 9, [ref]$r, 16)
    if ($hr -ne 0) { [void][ShotWin]::GetWindowRect($hwnd, [ref]$r) }
    return $r
}

function Get-ProcessWindows([int]$procId) {
    $script:windows = @()
    $cb = [ShotWin+EnumWindowsProc]{
        param($h, $l)
        $wpid = [uint32]0
        [void][ShotWin]::GetWindowThreadProcessId($h, [ref]$wpid)
        if ($wpid -eq $procId -and [ShotWin]::IsWindowVisible($h)) {
            $c = New-Object System.Text.StringBuilder 128
            [void][ShotWin]::GetClassNameW($h, $c, 128)
            $t = New-Object System.Text.StringBuilder 256
            [void][ShotWin]::GetWindowTextW($h, $t, 256)
            $r = New-Object ShotRect
            [void][ShotWin]::GetWindowRect($h, [ref]$r)
            $script:windows += [pscustomobject]@{
                hwnd = $h; cls = $c.ToString(); title = $t.ToString(); rect = $r
            }
        }
        return $true
    }
    [void][ShotWin]::EnumWindows($cb, [IntPtr]::Zero)
    return $script:windows
}

function Wait-Window([int]$procId, [string]$cls, [int]$timeoutSec) {
    $deadline = (Get-Date).AddSeconds($timeoutSec)
    while ((Get-Date) -lt $deadline) {
        foreach ($w in @(Get-ProcessWindows $procId)) {
            if ($cls -ne '' -and $w.cls -ne $cls) { continue }
            if ($cls -eq '' -and $w.title -eq '') { continue }
            return $w.hwnd
        }
        Start-Sleep -Milliseconds 400
    }
    return [IntPtr]::Zero
}

function Get-LargestWindow([int]$procId) {
    $best = [IntPtr]::Zero
    $area = -1
    foreach ($w in @(Get-ProcessWindows $procId)) {
        $a = ($w.rect.Right - $w.rect.Left) * ($w.rect.Bottom - $w.rect.Top)
        if ($a -gt $area) { $area = $a; $best = $w.hwnd }
    }
    return $best
}

function Save-Shot([string]$name, [IntPtr]$hwnd) {
    [void][ShotWin]::SetForegroundWindow($hwnd)
    Start-Sleep -Milliseconds 900
    $r = Get-VisibleRect $hwnd
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $l = [Math]::Max(0, [int]$r.Left)
    $t = [Math]::Max(0, [int]$r.Top)
    $rr = [Math]::Min([int]$b.Width, [int]$r.Right)
    $bb = [Math]::Min([int]$b.Height, [int]$r.Bottom)
    $w = $rr - $l
    $h = $bb - $t
    if ($w -lt 16 -or $h -lt 16) { throw "bad window rect for $name" }
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.CopyFromScreen($l, $t, 0, 0, (New-Object System.Drawing.Size $w, $h))
        $bmp.Save((Join-Path $script:OutDir ($name + '.png')),
                  [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $g.Dispose()
        $bmp.Dispose()
    }
    $script:shots += [pscustomobject]@{
        name = $name; left = $l; top = $t; width = $w; height = $h
    }
}

function Start-App([string]$exe, [string]$arg) {
    $wd = Split-Path $exe -Parent
    if ($arg -ne '') {
        return Start-Process -FilePath $exe -ArgumentList ('"' + $arg + '"') `
            -WorkingDirectory $wd -PassThru
    }
    return Start-Process -FilePath $exe -WorkingDirectory $wd -PassThru
}

function Start-AppArgs([string]$exe, [string[]]$arguments) {
    $wd = Split-Path $exe -Parent
    return Start-Process -FilePath $exe -ArgumentList $arguments `
        -WorkingDirectory $wd -PassThru
}

function Stop-App($p, [IntPtr]$hwnd) {
    if ($hwnd -ne [IntPtr]::Zero) {
        [void][ShotWin]::PostMessageW($hwnd, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
        Start-Sleep -Milliseconds 800
    }
    if ($p -and -not $p.HasExited) {
        if (-not $p.WaitForExit(4000)) {
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }
}

function Kill-ByName([string]$name) {
    foreach ($p in @(Get-Process $name -ErrorAction SilentlyContinue)) {
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    }
}

function Post-Cmd([IntPtr]$hwnd, [int]$id) {
    return [ShotWin]::PostMessageW($hwnd, 0x0111, [IntPtr]$id, [IntPtr]::Zero)
}

function Get-EditWindow([IntPtr]$main) {
    return [ShotWin]::FindWindowExW($main, [IntPtr]::Zero,
        'Bred4EditCtrl', [NullString]::Value)
}

function Get-Selection([IntPtr]$edit) {
    $ret = [ShotWin]::SendMessageW($edit, 0x00B0,
        [IntPtr]::Zero, [IntPtr]::Zero).ToInt64()
    return [pscustomobject]@{
        start = ($ret -band 0xFFFF)
        end = (($ret -shr 16) -band 0xFFFF)
    }
}

function Select-Range([IntPtr]$main, [IntPtr]$edit, [int]$lines = 12) {
    [void][ShotWin]::SetForegroundWindow($main)
    $r = New-Object ShotRect
    [void][ShotWin]::GetWindowRect($edit, [ref]$r)
    [void][ShotWin]::SetCursorPos(($r.Left + 60), ($r.Top + 8))
    [ShotWin]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
    [ShotWin]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 300
    [ShotWin]::keybd_event(0x11, 0, 0, [UIntPtr]::Zero)
    [ShotWin]::keybd_event(0x24, 0, 0, [UIntPtr]::Zero)
    [ShotWin]::keybd_event(0x24, 0, 2, [UIntPtr]::Zero)
    [ShotWin]::keybd_event(0x11, 0, 2, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 200
    [ShotWin]::keybd_event(0x10, 0, 0, [UIntPtr]::Zero)
    for ($i = 0; $i -lt $lines; $i++) {
        [ShotWin]::keybd_event(0x28, 0, 0, [UIntPtr]::Zero)
        [ShotWin]::keybd_event(0x28, 0, 2, [UIntPtr]::Zero)
        Start-Sleep -Milliseconds 60
    }
    [ShotWin]::keybd_event(0x10, 0, 2, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 500
}

function Set-Theme([string]$theme) {
    $dir = Join-Path $env:LOCALAPPDATA 'Bred4'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    [IO.File]::WriteAllLines((Join-Path $dir 'settings.ini'),
        @('[settings]', ('theme=' + $theme), 'font_pt=12',
          'show_line_numbers=1'),
        (New-Object System.Text.UTF8Encoding($false)))
}

function Set-SystemTheme([int]$light) {
    $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
    New-Item -Path $p -Force | Out-Null
    Set-ItemProperty -Path $p -Name AppsUseLightTheme -Value $light -Type DWord
    Set-ItemProperty -Path $p -Name SystemUsesLightTheme -Value $light -Type DWord
}

function Set-Look([string]$theme) {
    Set-Theme $theme
    if ($theme -eq 'dark') { Set-SystemTheme 0 } else { Set-SystemTheme 1 }
}

function Get-ScrollPos([IntPtr]$edit) {
    $si = New-Object SCROLLINFO
    $si.cbSize = [uint32][Runtime.InteropServices.Marshal]::SizeOf(
        [type][SCROLLINFO])
    $si.fMask = 0x17
    if ([ShotWin]::GetScrollInfo($edit, 1, [ref]$si)) { return $si.nPos }
    return -1
}

function Scroll-Middle([IntPtr]$edit) {
    $si = New-Object SCROLLINFO
    $si.cbSize = [uint32][Runtime.InteropServices.Marshal]::SizeOf(
        [type][SCROLLINFO])
    $si.fMask = 0x17
    $pages = 20
    if ([ShotWin]::GetScrollInfo($edit, 1, [ref]$si)) {
        $page = [int]$si.nPage
        if ($page -lt 1) { $page = 1 }
        $pages = [int](($si.nMax - $si.nMin) / (2 * $page))
        if ($pages -lt 1) { $pages = 1 }
        if ($pages -gt 200) { $pages = 200 }
    }
    for ($i = 0; $i -lt $pages; $i++) {
        [void][ShotWin]::SendMessageW($edit, 0x0115, [IntPtr]3, [IntPtr]::Zero)
    }
    Start-Sleep -Milliseconds 800
}

function Get-Children([IntPtr]$dialog) {
    $script:desc = @()
    $cb = [ShotWin+EnumWindowsProc]{
        param($h, $l)
        $c = New-Object System.Text.StringBuilder 128
        [void][ShotWin]::GetClassNameW($h, $c, 128)
        $t = New-Object System.Text.StringBuilder 256
        [void][ShotWin]::GetWindowTextW($h, $t, 256)
        $r = New-Object ShotRect
        [void][ShotWin]::GetWindowRect($h, [ref]$r)
        $script:desc += [pscustomobject]@{
            cls = $c.ToString(); title = $t.ToString()
            left = $r.Left; top = $r.Top; right = $r.Right; bottom = $r.Bottom
            visible = [ShotWin]::IsWindowVisible($h)
        }
        return $true
    }
    [void][ShotWin]::EnumChildWindows($dialog, $cb, [IntPtr]::Zero)
    return $script:desc
}

function Get-OpenDialogShot([string]$fixture, [string]$prefix) {
    $p = $null
    $main = [IntPtr]::Zero
    try {
        $p = Start-App $script:Bred4Exe $fixture
        $main = Wait-Window $p.Id 'Bred4MainWnd' 30
        if ($main -eq [IntPtr]::Zero) { throw 'Bred4 main window not found' }
        [void][ShotWin]::SetForegroundWindow($main)
        Start-Sleep -Milliseconds 500
        [void][ShotWin]::PostMessageW($main, 0x0111, [IntPtr]201, [IntPtr]::Zero)
        $dialog = Wait-Window $p.Id '#32770' 20
        if ($dialog -eq [IntPtr]::Zero) { throw 'open dialog not found' }
        Start-Sleep -Seconds 2
        Save-Shot ($prefix + '-initial') $dialog
        $children = Get-Children $dialog
        $list = @($children | Where-Object { $_.cls -eq 'SysListView32' }) |
            Select-Object -First 1
        if (-not $list) {
            Add-ShotError 'open dialog list not found'
        } else {
            [void][ShotWin]::SetForegroundWindow($dialog)
            [void][ShotWin]::SetCursorPos($list.left + 30, $list.top + 40)
            Start-Sleep -Milliseconds 200
            [ShotWin]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 60
            [ShotWin]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 60
            [void][ShotWin]::SetCursorPos(900, 700)
            Start-Sleep -Milliseconds 1800
            Save-Shot $prefix $dialog
        }
        [void][ShotWin]::PostMessageW($dialog, 0x0111, [IntPtr]2, [IntPtr]::Zero)
        Start-Sleep -Milliseconds 500
    } finally {
        if ($p) { Stop-App $p $main }
    }
}

function Assert-Screen($expected) {
    if (-not $expected) { return }
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    if ($b.Width -ne $expected.Width -or $b.Height -ne $expected.Height) {
        throw ("screen is {0}x{1}, expected {2}x{3}" -f
            $b.Width, $b.Height, $expected.Width, $expected.Height)
    }
    $dpi = [int][ShotWin]::GetDpiForSystem()
    if ($expected.Dpi -and $dpi -ne $expected.Dpi) {
        throw ("DPI is {0}, expected {1}" -f $dpi, $expected.Dpi)
    }
}

function Write-ShotsResult([string]$outDir) {
    $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $res = [ordered]@{
        status = $(if ($script:errors.Count -eq 0) { 'PASS' } else { 'FAIL' })
        shots = $script:shots
        errors = $script:errors
        screen = ('{0}x{1}' -f $b.Width, $b.Height)
        dpi = [int][ShotWin]::GetDpiForSystem()
        time = (Get-Date).ToString('o')
    }
    [IO.File]::WriteAllText((Join-Path $outDir 'shots.json'),
        ($res | ConvertTo-Json -Depth 6),
        (New-Object System.Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText((Join-Path $outDir 'done.txt'), 'done')
}
