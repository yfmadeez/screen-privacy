<#
  Screen Privacy - installer. Run via install.bat (double-click). Safe to run again any time.
  Options:  -Yes            no questions: keep hotkeys, install AutoHotkey if Hotkeys=autohotkey
            -SkipAutoHotkey never install AutoHotkey (falls back to the built-in mode)
#>
param([switch]$Yes, [switch]$SkipAutoHotkey)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$dir     = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfgPath = Join-Path $dir 'config.ini'
$user    = "$env:USERDOMAIN\$env:USERNAME"

function Read-Config {
    $c = @{}
    Get-Content $cfgPath | Where-Object { $_ -match '^\s*[^;#\s][^=]*=' } | ForEach-Object {
        $k, $v = $_ -split '=', 2; $c[$k.Trim()] = $v.Trim()
    }
    return $c
}
function Get-Cfg($name, $default) { if ($cfg.ContainsKey($name) -and $cfg[$name] -ne '') { $cfg[$name] } else { $default } }
function Set-Cfg($name, $value) {
    $text = Get-Content $cfgPath -Raw
    $text = [regex]::Replace($text, "(?m)^$name=[^\r\n]*", "$name=$value")
    Set-Content -Path $cfgPath -Value $text -NoNewline
}
function Step($msg) { Write-Host ''; Write-Host "== $msg" -ForegroundColor Cyan }

$cfg = Read-Config

# ---------------------------------------------------------------------------
Step 'ControlMyMonitor (NirSoft, freeware)'
$cmm = Join-Path $dir 'ControlMyMonitor.exe'
if (Test-Path $cmm) {
    Write-Host 'Already here.'
} else {
    Write-Host 'Downloading from https://www.nirsoft.net/utils/control_my_monitor.html ...'
    $zip = Join-Path $env:TEMP 'controlmymonitor.zip'
    Invoke-WebRequest 'https://www.nirsoft.net/utils/controlmymonitor.zip' -OutFile $zip -UseBasicParsing
    Expand-Archive $zip -DestinationPath $dir -Force
    Remove-Item $zip -Force
    Write-Host 'Done.'
}
Unblock-File $cmm -ErrorAction SilentlyContinue

# Quick check that the monitor answers DDC/CI
$monitor = Get-Cfg 'Monitor' 'Primary'
$p = Start-Process $cmm -ArgumentList '/GetValue', "`"$monitor`"", '10' -Wait -PassThru -WindowStyle Hidden
if ($p.ExitCode -le 0) {
    Write-Host "Warning: the monitor did not report its brightness. It may not support DDC/CI," -ForegroundColor Yellow
    Write-Host "or DDC/CI is turned off in the monitor's own menu. Turn it on there and try again." -ForegroundColor Yellow
} else {
    Write-Host "Monitor answers DDC/CI (current brightness: $($p.ExitCode))."
}

# ---------------------------------------------------------------------------
Step 'Hotkeys'
function Find-AutoHotkey {
    $dirs = @()
    foreach ($key in 'HKCU:\SOFTWARE\AutoHotkey', 'HKLM:\SOFTWARE\AutoHotkey', 'HKLM:\SOFTWARE\WOW6432Node\AutoHotkey') {
        $d = (Get-ItemProperty $key -ErrorAction SilentlyContinue).InstallDir
        if ($d) { $dirs += $d }
    }
    $dirs += "$env:ProgramFiles\AutoHotkey", "$env:LOCALAPPDATA\Programs\AutoHotkey"
    foreach ($d in $dirs) {
        foreach ($exe in 'v2\AutoHotkey64.exe', 'v2\AutoHotkey32.exe', 'v2\AutoHotkey.exe') {
            $f = Join-Path $d $exe
            if (Test-Path $f) { return $f }
        }
    }
    return $null
}

function Test-Builtin {
    # Checks that the built-in companion can start here (some locked-down PCs restrict PowerShell)
    try {
        $p = Start-Process powershell.exe -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$dir\companion.ps1`"", '-Test' -Wait -PassThru -WindowStyle Hidden
        return $p.ExitCode -eq 0
    } catch { return $false }
}

$mode = (Get-Cfg 'Hotkeys' 'builtin').ToLower()
$ahkExe = $null
if ($mode -eq 'autohotkey') {
    $ahkExe = Find-AutoHotkey
    if (-not $ahkExe -and -not $SkipAutoHotkey) {
        Write-Host 'Hotkeys=autohotkey, but AutoHotkey v2 is not installed.'
        Write-Host ''
        Write-Host '>>> QUESTION: Download and install AutoHotkey v2 from autohotkey.com now? Type Y or N, then Enter.' -ForegroundColor Yellow
        Write-Host '    (N is fine: the built-in mode has the same features and needs nothing extra.)'
        $answer = if ($Yes) { 'y' } else { Read-Host '[Y/N]' }
        if ($answer -match '^[Yy]') {
            try {
                $setup = Join-Path $env:TEMP 'ahk-v2-setup.exe'
                Invoke-WebRequest 'https://www.autohotkey.com/download/ahk-v2.exe' -OutFile $setup -UseBasicParsing
                Write-Host 'Starting the AutoHotkey installer - follow its steps, then come back here.'
                Start-Process $setup -Wait
                Remove-Item $setup -Force -ErrorAction SilentlyContinue
            } catch {
                Write-Host "Could not download or install AutoHotkey: $($_.Exception.Message)" -ForegroundColor Yellow
            }
            $ahkExe = Find-AutoHotkey
        }
    }
    if (-not $ahkExe) {
        Write-Host 'Using the built-in mode instead (Hotkeys=builtin saved to config.ini).' -ForegroundColor Yellow
        Set-Cfg 'Hotkeys' 'builtin'
        $mode = 'builtin'
    }
}
if ($mode -eq 'builtin') {
    if (Test-Builtin) {
        Write-Host 'Built-in mode: instant hotkeys, tray icon and "SCREEN DARK" badge - nothing extra to install.'
    } else {
        Write-Host 'The built-in mode cannot run on this PC (PowerShell is restricted here).' -ForegroundColor Yellow
        Write-Host 'Using Windows hotkeys instead (Hotkeys=windows saved to config.ini): no badge or tray icon.' -ForegroundColor Yellow
        Set-Cfg 'Hotkeys' 'windows'
        $mode = 'windows'
    }
}

# Let the user pick their own key combinations (so they aren't the published defaults)
function Test-Hotkey($k) { return $k -match '^(?i)((Ctrl|Alt|Shift|Win)\+){1,3}([A-Z0-9]|F([1-9]|1[0-9]|2[0-4]))$' -and $k -match '(?i)\b(Ctrl|Alt|Win)\b' }
function Ask-Hotkey($label, $name, $default) {
    $current = Get-Cfg $name $default
    if ($Yes) { return $current }
    while ($true) {
        $k = Read-Host "  $label hotkey (Enter = keep $current)"
        if ($k -eq '') { return $current }
        $k = ($k -replace '\s', '')
        if (Test-Hotkey $k) { return $k }
        Write-Host '  Use a format like Ctrl+Alt+K or Ctrl+Shift+F9 (needs Ctrl, Alt or Win).' -ForegroundColor Yellow
    }
}
if ($mode -ne 'none') {
    Write-Host ''
    Write-Host '>>> QUESTION: Pick your own key combinations (or press Enter to keep the defaults).' -ForegroundColor Yellow
    Write-Host 'The defaults are public (they are in the README),'
    Write-Host 'so choosing your own keeps anyone else from knowing how to turn your screen back on.'
    while ($true) {
        $darkKey = Ask-Hotkey 'Go dark' 'HotkeyDark' 'Ctrl+Alt+F'
        $onKey   = Ask-Hotkey 'Screen on' 'HotkeyOn' 'Ctrl+Alt+O'
        if ($darkKey -ne $onKey) { break }
        Write-Host '  The two hotkeys must be different.' -ForegroundColor Yellow
    }
    Set-Cfg 'HotkeyDark' $darkKey
    Set-Cfg 'HotkeyOn' $onKey
    $cfg = Read-Config
}

$desk    = [Environment]::GetFolderPath('Desktop')
$startup = [Environment]::GetFolderPath('Startup')
$ahkLnk  = Join-Path $startup 'Screen privacy hotkeys.lnk'
$ws      = New-Object -ComObject WScript.Shell

function To-WinHotkey($s) {
    if ($s -match '(?i)\bwin\b') { Write-Host "Note: '$s' uses Win, which Windows shortcut hotkeys can't do - skipped." -ForegroundColor Yellow; return '' }
    return $s.ToUpper().Replace(' ', '')
}
$hkDark = ''; $hkOn = ''
if ($mode -eq 'windows') {
    $hkDark = To-WinHotkey (Get-Cfg 'HotkeyDark' 'Ctrl+Alt+F')
    $hkOn   = To-WinHotkey (Get-Cfg 'HotkeyOn'   'Ctrl+Alt+O')
}
# $alt: use the second copy of wscript.exe that 64-bit Windows has. The taskbar treats two
# shortcuts to the same program as one button, so "Screen On" needs a different program
# than "Go Dark" for both to be pinned side by side.
function New-Shortcut($path, $bat, $hotkey, $icon, [switch]$alt) {
    $s = $ws.CreateShortcut($path)
    $s.TargetPath = "$env:WINDIR\System32\wscript.exe"
    if ($alt -and (Test-Path "$env:WINDIR\SysWOW64\wscript.exe")) { $s.TargetPath = "$env:WINDIR\SysWOW64\wscript.exe" }
    $s.Arguments = "`"$dir\run-hidden.vbs`" `"$bat`""
    $s.WorkingDirectory = $dir
    $s.Hotkey = $hotkey
    $s.WindowStyle = 7
    if ($icon) { $s.IconLocation = $icon }
    $s.Save()
}
# Our own icons (drawn by make-icons.ps1); a stock Windows icon if they are missing
$iconDark = "$env:WINDIR\System32\imageres.dll,96"; $iconOn = ''
if (Test-Path "$dir\icons\dark.ico") { $iconDark = "$dir\icons\dark.ico,0" }
if (Test-Path "$dir\icons\on.ico")   { $iconOn   = "$dir\icons\on.ico,0" }
New-Shortcut (Join-Path $desk 'Screen OFF.lnk') 'Screen OFF.bat' $hkDark $iconDark
New-Shortcut (Join-Path $desk 'Screen ON.lnk')  'Screen ON.bat'  $hkOn   $iconOn
New-Shortcut (Join-Path $dir  'Go Dark.lnk')    'Screen OFF.bat' ''      $iconDark
New-Shortcut (Join-Path $dir  'Screen On.lnk')  'Screen ON.bat'  ''      $iconOn -alt

# Stop any running hotkeys.ahk / companion before (re)starting or removing them
Get-CimInstance Win32_Process | Where-Object {
    ($_.Name -like 'AutoHotkey*' -and $_.CommandLine -like '*hotkeys.ahk*') -or
    ($_.Name -like 'powershell*' -and $_.CommandLine -like '*companion.ps1*' -and $_.ProcessId -ne $PID)
} | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }

$compLnk = Join-Path $startup 'Screen privacy companion.lnk'
if ($mode -ne 'autohotkey' -and (Test-Path $ahkLnk))  { Remove-Item $ahkLnk -Force }
if ($mode -ne 'builtin'    -and (Test-Path $compLnk)) { Remove-Item $compLnk -Force }

$darkKey = Get-Cfg 'HotkeyDark' 'Ctrl+Alt+F'; $onKey = Get-Cfg 'HotkeyOn' 'Ctrl+Alt+O'
switch ($mode) {
    'builtin' {
        $s = $ws.CreateShortcut($compLnk)
        $s.TargetPath = "$env:WINDIR\System32\wscript.exe"; $s.Arguments = "`"$dir\companion.vbs`""; $s.WorkingDirectory = $dir; $s.Save()
        Start-Process wscript.exe -ArgumentList "`"$dir\companion.vbs`""
        Write-Host "Hotkeys: $darkKey = dark, $onKey = on. Tray icon: green dot = on, red = dark. Starts automatically at sign-in."
    }
    'autohotkey' {
        $s = $ws.CreateShortcut($ahkLnk)
        $s.TargetPath = $ahkExe; $s.Arguments = "`"$dir\hotkeys.ahk`""; $s.WorkingDirectory = $dir; $s.Save()
        Start-Process $ahkExe -ArgumentList "`"$dir\hotkeys.ahk`"" -WorkingDirectory $dir
        Write-Host "AutoHotkey hotkeys: $darkKey = dark, $onKey = on (start automatically at sign-in)."
    }
    'windows' { Write-Host "Windows hotkeys: $hkDark = dark, $hkOn = on." }
    default   { Write-Host 'No hotkeys (Hotkeys=none). Use the desktop shortcuts.' }
}

# ---------------------------------------------------------------------------
Step 'Automatic restore'
$taskName = 'Screen Privacy - restore'
$triggers = @()
$cls = Get-CimClass -Namespace ROOT\Microsoft\Windows\TaskScheduler -ClassName MSFT_TaskSessionStateChangeTrigger
foreach ($t in @(@('RestoreOnLock', 7), @('RestoreOnUnlock', 8))) {
    if ((Get-Cfg $t[0] '1') -eq '1') {
        $tr = New-CimInstance -CimClass $cls -ClientOnly
        $tr.StateChange = $t[1]; $tr.UserId = $user; $tr.Enabled = $true
        $triggers += $tr
    }
}
if ((Get-Cfg 'RestoreOnSignIn' '1') -eq '1') { $triggers += New-ScheduledTaskTrigger -AtLogOn -User $user }

Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
if ($triggers.Count -gt 0) {
    $action    = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$dir\run-hidden.vbs`" `"Screen ON.bat`"" -WorkingDirectory $dir
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 2)
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive
    Register-ScheduledTask -TaskName $taskName -Trigger $triggers -Action $action -Settings $settings -Principal $principal | Out-Null
    $when = @()
    if ((Get-Cfg 'RestoreOnLock' '1') -eq '1')   { $when += 'lock' }
    if ((Get-Cfg 'RestoreOnUnlock' '1') -eq '1') { $when += 'unlock' }
    if ((Get-Cfg 'RestoreOnSignIn' '1') -eq '1') { $when += 'sign-in' }
    Write-Host "Screen turns back on automatically at: $($when -join ', ')."
} else {
    Write-Host 'Automatic restore is off (all Restore* settings are 0).'
}

# ---------------------------------------------------------------------------
Step 'Commands for PowerShell and Command Prompt'
# Puts the "bin" folder (screen-on.cmd, screen-off.cmd) on your own PATH, so the two commands
# work from any PowerShell or Command Prompt window. Only this user's PATH is changed.
try {
    $bin = Join-Path $dir 'bin'
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    $raw = [string]$key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
    $parts = @($raw -split ';' | Where-Object { $_ -and $_.TrimEnd('\') -ne $bin })
    $key.SetValue('Path', (($parts + $bin) -join ';'), 'ExpandString')
    $key.Close()
    # Removing a variable that doesn't exist changes nothing, but makes Windows tell running
    # programs that the environment changed, so new windows see the new PATH.
    [Environment]::SetEnvironmentVariable('ScreenPrivacyRefresh', $null, 'User')
    Write-Host 'Open a NEW PowerShell window, then type:  screen-off  (go dark)   screen-on  (screen back on)'
} catch {
    Write-Host "Could not add the commands to your PATH: $($_.Exception.Message)" -ForegroundColor Yellow
    Write-Host "You can still run them with their full path: `"$dir\bin\screen-on.cmd`""
}

# ---------------------------------------------------------------------------
Step 'Start menu and taskbar'
try {
    $startMenu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Screen Privacy'
    New-Item -ItemType Directory -Path $startMenu -Force | Out-Null
    New-Shortcut (Join-Path $startMenu 'Go Dark.lnk')   'Screen OFF.bat' '' $iconDark
    New-Shortcut (Join-Path $startMenu 'Screen ON.lnk') 'Screen ON.bat'  '' $iconOn
    Write-Host 'Added "Go Dark" and "Screen ON" to the Start menu (type "Go Dark" in Start).'
} catch {
    Write-Host "Could not add Start menu shortcuts: $($_.Exception.Message)" -ForegroundColor Yellow
}
Write-Host ''
Write-Host 'Windows does not let installers pin to the taskbar, but it takes one click.'
Write-Host '>>> QUESTION: Open the folder so you can pin "Go Dark" and "Screen On" to the taskbar? Type Y or N, then Enter.' -ForegroundColor Yellow
$pin = if ($Yes) { 'n' } else { Read-Host '[Y/N]' }
if ($pin -match '^[Yy]') {
    Start-Process explorer.exe -ArgumentList "/select,`"$dir\Go Dark.lnk`""
    Write-Host 'Right-click "Go Dark" > Pin to taskbar (on Windows 11 it may be under "Show more options").'
    Write-Host 'Then do the same with "Screen On", right next to it in that folder.'
}

Step 'Done'
Write-Host 'Desktop shortcuts: "Screen OFF" and "Screen ON". Start menu: "Go Dark", "Screen ON".'
Write-Host 'PowerShell / Command Prompt (new window): screen-off and screen-on.'
