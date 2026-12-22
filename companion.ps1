<#
  Screen Privacy - built-in companion. No AutoHotkey needed: uses only what comes with Windows.
  - instant global hotkeys (HotkeyDark / HotkeyOn from config.ini)
  - the "SCREEN DARK" badge: drag to move (remembered), x to hide, stays above the taskbar
  - a tray icon (green = screen on, red = dark) with a menu
  Started hidden at sign-in by install.ps1 (via companion.vbs). Run with -Test to only check that it can start.
#>
param([switch]$Test)
$ErrorActionPreference = 'Stop'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path

# If anything fails, write the reason to companion-error.log and stop; companion.vbs then
# switches to Windows hotkeys and tells the user.
trap {
    try { Set-Content -Path "$dir\companion-error.log" -Value $_.Exception.Message } catch { }
    exit 1
}


Add-Type -AssemblyName System.Windows.Forms, System.Drawing
if (-not ('ScreenPrivacy.Native' -as [type])) {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;
namespace ScreenPrivacy {
    public static class Native {
        [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint mods, uint vk);
        [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr hWnd, int id);
        [DllImport("user32.dll")] public static extern bool ReleaseCapture();
        [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    }
    // Invisible window that receives WM_HOTKEY
    public class HotkeyWindow : NativeWindow {
        public Action<int> Pressed;
        public HotkeyWindow() { CreateHandle(new CreateParams()); }
        protected override void WndProc(ref Message m) {
            if (m.Msg == 0x0312 && Pressed != null) Pressed(m.WParam.ToInt32());
            base.WndProc(ref m);
        }
    }
    // Badge window: never takes focus, no taskbar button, not in Alt+Tab, always on top
    public class BadgeForm : Form {
        protected override bool ShowWithoutActivation { get { return true; } }
        protected override CreateParams CreateParams {
            get {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= 0x80 | 0x8 | 0x08000000;   // TOOLWINDOW | TOPMOST | NOACTIVATE
                return cp;
            }
        }
    }
}
'@
}
if ($Test) { exit 0 }

# ---------- one copy only ----------
$created = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\ScreenPrivacyCompanion', [ref]$created)
if (-not $created) { exit 0 }

[System.Windows.Forms.Application]::EnableVisualStyles()

if (-not (Test-Path "$dir\ControlMyMonitor.exe")) {
    throw "ControlMyMonitor.exe was not found in $dir. Run install.bat in this folder first."
}
Remove-Item "$dir\companion-error.log" -ErrorAction SilentlyContinue

# If an earlier fallback put Windows hotkeys on the desktop shortcuts, take them off again
# so they don't clash with ours.
try {
    $ws = New-Object -ComObject WScript.Shell
    foreach ($n in 'Screen OFF.lnk', 'Screen ON.lnk') {
        $path = Join-Path ([Environment]::GetFolderPath('Desktop')) $n
        if (Test-Path $path) {
            $lnk = $ws.CreateShortcut($path)
            if ($lnk.Hotkey -and $lnk.Hotkey -ne '') { $lnk.Hotkey = ''; $lnk.Save(); Start-Sleep -Seconds 1 }
        }
    }
} catch { }

# ---------- settings ----------
$cfg = @{}
if (Test-Path "$dir\config.ini") {
    Get-Content "$dir\config.ini" | Where-Object { $_ -match '^\s*[^;#\s][^=]*=' } | ForEach-Object {
        $k, $v = $_ -split '=', 2; $cfg[$k.Trim()] = $v.Trim()
    }
}
function Get-Cfg($name, $default) { if ($cfg.ContainsKey($name) -and $cfg[$name] -ne '') { $cfg[$name] } else { $default } }

$monitor    = Get-Cfg 'Monitor' 'Primary'
$standby    = (Get-Cfg 'Standby' '1') -eq '1'
$darkBright = [int](Get-Cfg 'DarkBrightness' '0')
$showBadge  = (Get-Cfg 'Indicator' '1') -eq '1'
$checkMs    = 1000 * [int](Get-Cfg 'CheckSeconds' '5')
$position   = (Get-Cfg 'IndicatorPosition' 'bottom-left').ToLower()
$stateFile  = "$dir\badge-position.ini"
$script:IsDark = $false
$script:Dismissed = $false

# ---------- actions ----------
function Start-Bat($name) {
    Start-Process wscript.exe -ArgumentList "`"$dir\run-hidden.vbs`" `"$name`"" -WindowStyle Hidden
}
function Invoke-GoDark { Start-Bat 'Screen OFF.bat'; Set-State $true;  $recheck.Stop(); $recheck.Start() }
function Invoke-GoOn   { Start-Bat 'Screen ON.bat';  Set-State $false; $recheck.Stop(); $recheck.Start() }

function Test-Blocked {
    # block-input.ps1 keeps this event alive only while it is really blocking
    $e = $null
    $found = [System.Threading.EventWaitHandle]::TryOpenExisting('Local\ScreenPrivacyInputBlocked', [ref]$e)
    if ($e) { $e.Dispose() }
    return $found
}
function Set-Block($on) {
    if ($on) { Set-Content -Path "$dir\block.flag" -Value '1'; Start-Bat 'block-input.bat' }
    else     { Remove-Item "$dir\block.flag" -Force -ErrorAction SilentlyContinue }
    $recheck.Stop(); $recheck.Start()
}
function Set-Cfg($name, $value) {
    $text = Get-Content "$dir\config.ini" -Raw
    if ($text -match "(?m)^$name=") { $text = [regex]::Replace($text, "(?m)^$name=[^\r\n]*", "$name=$value") }
    else { $text = $text.TrimEnd() + "`r`n$name=$value`r`n" }
    Set-Content -Path "$dir\config.ini" -Value $text -NoNewline
    $cfg[$name] = $value
}

function Test-Dark {
    # Only our own dark mode counts (dark.flag); Windows' normal display sleep doesn't.
    if (-not (Test-Path "$dir\dark.flag")) { return $false }
    $value = if ($standby) { 'D6' } else { '10' }
    $p = Start-Process "$dir\ControlMyMonitor.exe" -ArgumentList '/GetValue', "`"$monitor`"", $value -Wait -PassThru -WindowStyle Hidden
    if ($standby) { return $p.ExitCode -ne 1 }      # D6: 1 = on, anything else = off / no answer
    return $p.ExitCode -le $darkBright
}

# ---------- tray icon ----------
function New-DotIcon($color) {
    $bmp = New-Object System.Drawing.Bitmap 16, 16
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.FillEllipse((New-Object System.Drawing.SolidBrush $color), 2, 2, 12, 12)
    $g.Dispose()
    return [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
$iconOn   = New-DotIcon ([System.Drawing.Color]::FromArgb(40, 167, 69))
$iconDark = New-DotIcon ([System.Drawing.Color]::FromArgb(176, 0, 32))

$tray = New-Object System.Windows.Forms.NotifyIcon
$tray.Icon = $iconOn
$tray.Text = 'Screen privacy: monitor is ON'
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$menu.Items.Add('Go dark').Add_Click({ Invoke-GoDark }) | Out-Null
$menu.Items.Add('Screen on').Add_Click({ Invoke-GoOn }) | Out-Null
$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null
$blockNow = $menu.Items.Add('Block keyboard and mouse here')
$blockNow.Add_Click({ Set-Block (-not $blockNow.Checked) })
$also = $menu.Items.Add('Going dark also')
$alsoBlock = $also.DropDownItems.Add('Blocks the keyboard and mouse here')
$alsoBlock.Add_Click({ try { Set-Cfg 'BlockInput' $(if ($alsoBlock.Checked) { '0' } else { '1' }) } catch { } })
$menu.Add_Opening({
    $blockNow.Checked  = Test-Path "$dir\block.flag"
    $alsoBlock.Checked = (Get-Cfg 'BlockInput' '0') -eq '1'
})
$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null
$menu.Items.Add('Show badge').Add_Click({ $script:Dismissed = $false; Set-State $script:IsDark }) | Out-Null
$menu.Items.Add('Reset badge position').Add_Click({
    if (Test-Path $stateFile) { Remove-Item $stateFile -Force }
    $badge.Hide(); Set-State $script:IsDark }) | Out-Null
$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator)) | Out-Null
$menu.Items.Add('Exit').Add_Click({ Stop-Companion }) | Out-Null
$tray.ContextMenuStrip = $menu
$tray.Visible = $true

# ---------- badge ----------
$badge = New-Object ScreenPrivacy.BadgeForm
$badge.FormBorderStyle = 'None'
$badge.ShowInTaskbar = $false
$badge.TopMost = $true
$badge.StartPosition = 'Manual'
$badge.BackColor = [System.Drawing.Color]::FromArgb(176, 0, 32)

$label = New-Object System.Windows.Forms.Label
$badgeText = [string][char]0x25CF + ' ' + (Get-Cfg 'IndicatorText' 'SCREEN DARK')
$label.ForeColor = [System.Drawing.Color]::White
$label.Font = New-Object System.Drawing.Font('Segoe UI', 10, [System.Drawing.FontStyle]::Bold)
$label.AutoSize = $true
$label.Location = New-Object System.Drawing.Point(10, 6)

$close = New-Object System.Windows.Forms.Label
$close.Text = [string][char]0x2715
$close.ForeColor = [System.Drawing.Color]::White
$close.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$close.AutoSize = $true
$close.Cursor = [System.Windows.Forms.Cursors]::Hand

$badge.Controls.AddRange(@($label, $close))
function Set-BadgeText($text) {
    if ($label.Text -eq $text -and $close.Left -gt 0) { return }
    $label.Text = $text
    $lp = $label.PreferredSize; $cp = $close.PreferredSize
    $close.Location = New-Object System.Drawing.Point((10 + $lp.Width + 12), 6)
    $badge.ClientSize = New-Object System.Drawing.Size((10 + $lp.Width + 12 + $cp.Width + 10), ([Math]::Max($lp.Height, $cp.Height) + 12))
    if ($badge.Visible) { $badge.Location = Get-BadgeLocation }     # the size changed, so keep it on screen
}

$drag = {
    param($s, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        [ScreenPrivacy.Native]::ReleaseCapture() | Out-Null
        [ScreenPrivacy.Native]::SendMessage($badge.Handle, 0xA1, [IntPtr]2, [IntPtr]::Zero) | Out-Null   # drag by "title bar"
    }
}
$label.Add_MouseDown($drag)
$badge.Add_MouseDown($drag)
$close.Add_Click({ $script:Dismissed = $true; $badge.Hide() })
$badge.Add_ResizeEnd({      # fires when a drag ends
    $p = Get-Clamped $badge.Left $badge.Top
    $badge.Location = $p
    Set-Content -Path $stateFile -Encoding Unicode -Value "[Badge]`r`nX=$($p.X)`r`nY=$($p.Y)"
})

# Keep the badge fully inside the usable area of its screen (never on the taskbar)
function Get-Clamped($x, $y) {
    $w = $badge.Width; $h = $badge.Height
    $wa = [System.Windows.Forms.Screen]::FromPoint((New-Object System.Drawing.Point(([int]$x + [int]($w / 2)), ([int]$y + [int]($h / 2))))).WorkingArea
    $x = [Math]::Max($wa.Left, [Math]::Min([int]$x, $wa.Right - $w))
    $y = [Math]::Max($wa.Top,  [Math]::Min([int]$y, $wa.Bottom - $h))
    return New-Object System.Drawing.Point($x, $y)
}
function Get-BadgeLocation {
    if (Test-Path $stateFile) {
        $t = Get-Content $stateFile -Raw
        if ($t -match 'X=\s*(-?\d+)' ) { $sx = [int]$Matches[1] }
        if ($t -match 'Y=\s*(-?\d+)' ) { $sy = [int]$Matches[1] }
        if ($null -ne $sx -and $null -ne $sy) { return Get-Clamped $sx $sy }
    }
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $w = $badge.Width; $h = $badge.Height
    $x = if ($position -like '*left*') { $wa.Left + 12 } elseif ($position -like '*right*') { $wa.Right - $w - 12 } else { $wa.Left + [int](($wa.Width - $w) / 2) }
    $y = if ($position -like 'top*') { $wa.Top + 12 } else { $wa.Bottom - $h - 12 }
    return New-Object System.Drawing.Point($x, $y)
}

function Set-State($dark) {
    if ($dark -and -not $script:IsDark) { $script:Dismissed = $false }   # a new dark period shows it again
    $script:IsDark = $dark
    $tray.Icon = if ($dark) { $iconDark } else { $iconOn }
    $blocked = Test-Blocked
    $tray.Text = $(if ($dark) { 'Screen privacy: monitor is DARK' } else { 'Screen privacy: monitor is ON' }) + $(if ($blocked) { ', input blocked' })
    Set-BadgeText ($badgeText + $(if ($blocked) { ' + INPUT BLOCKED' }))
    if ($showBadge -and $dark -and -not $script:Dismissed) {
        if (-not $badge.Visible) { $badge.Location = Get-BadgeLocation; $badge.Show() }
        # the taskbar and other topmost windows can cover it, so bring it back on top
        [ScreenPrivacy.Native]::SetWindowPos($badge.Handle, [IntPtr](-1), 0, 0, 0, 0, 0x13) | Out-Null
    } else {
        $badge.Hide()
    }
}

# ---------- hotkeys ----------
function ConvertTo-Hotkey($s) {
    $mods = 0x4000; $vk = 0                      # 0x4000 = no auto-repeat
    foreach ($part in ($s -split '\+')) {
        $p = $part.Trim()
        if     ($p -match '^(?i)(ctrl|control)$') { $mods = $mods -bor 2 }
        elseif ($p -match '^(?i)alt$')            { $mods = $mods -bor 1 }
        elseif ($p -match '^(?i)shift$')          { $mods = $mods -bor 4 }
        elseif ($p -match '^(?i)win$')            { $mods = $mods -bor 8 }
        elseif ($p -match '^(?i)f([1-9]|1[0-9]|2[0-4])$') { $vk = 0x6F + [int]$Matches[1] }
        elseif ($p -match '^[A-Za-z0-9]$')        { $vk = [int][char]$p.ToUpper() }
    }
    return @($mods, $vk)
}
$hotkeys = New-Object ScreenPrivacy.HotkeyWindow
$hotkeys.Pressed = [Action[int]]{ param($id) try { if ($id -eq 1) { Invoke-GoDark } elseif ($id -eq 2) { Invoke-GoOn } } catch { } }
$problems = @()
$keys = @{ 1 = (Get-Cfg 'HotkeyDark' 'Ctrl+Alt+F'); 2 = (Get-Cfg 'HotkeyOn' 'Ctrl+Alt+O') }
foreach ($id in 1, 2) {
    $m, $vk = ConvertTo-Hotkey $keys[$id]
    $ok = $false
    if ($vk -ne 0) {
        for ($try = 0; $try -lt 5 -and -not $ok; $try++) {
            $ok = [ScreenPrivacy.Native]::RegisterHotKey($hotkeys.Handle, $id, [uint32]$m, [uint32]$vk)
            if (-not $ok) { Start-Sleep -Milliseconds 1000 }
        }
    }
    if (-not $ok) { $problems += $keys[$id] }
}
if ($problems.Count -gt 0) {
    $tray.ShowBalloonTip(8000, 'Screen Privacy', "Hotkey $($problems -join ' and ') could not be set (invalid, or used by another program). Pick another in config.ini, then run install.bat.", 'Warning')
}

function Stop-Companion {
    [ScreenPrivacy.Native]::UnregisterHotKey($hotkeys.Handle, 1) | Out-Null
    [ScreenPrivacy.Native]::UnregisterHotKey($hotkeys.Handle, 2) | Out-Null
    $tray.Visible = $false
    [System.Windows.Forms.Application]::Exit()
}

# ---------- timers ----------
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = [Math]::Max(1000, $checkMs)
$timer.Add_Tick({ try { Set-State (Test-Dark) } catch { } })
$recheck = New-Object System.Windows.Forms.Timer      # one quick confirmation after a hotkey
$recheck.Interval = 4000
$recheck.Add_Tick({ $recheck.Stop(); try { Set-State (Test-Dark) } catch { } })

Set-State (Test-Dark)
$timer.Start()
[System.Windows.Forms.Application]::Run()
$mutex.ReleaseMutex()
