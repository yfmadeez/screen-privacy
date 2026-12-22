# Tests input blocking on a real Windows desktop. Input sent with $Marker plays the part of the
# real keyboard and mouse; input without it plays the remote-desktop app.
$ErrorActionPreference = 'Stop'
$dir = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$Marker = 21328
$shots = if ($env:SHOTS) { $env:SHOTS } else { $env:TEMP }
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class T {
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, int dx, int dy, uint data, UIntPtr extra);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
    public static void Key(int vk, bool down, uint extra) { keybd_event((byte)vk, 0, down ? 0u : 2u, (UIntPtr)extra); }
    public static void Move(int dx, int dy, uint extra) { mouse_event(1, dx, dy, 0, (UIntPtr)extra); }
    public static bool IsDown(int vk) { return GetAsyncKeyState(vk) < 0; }
}
'@
$script:failed = 0
function Check($what, $ok) { if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what"; $script:failed++ } }
function Wait-For($what, [scriptblock]$cond, $seconds = 20) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) { if (& $cond) { Check $what $true; return }; Start-Sleep -Milliseconds 100 }
    Check $what $false
}
function Blocked { $e = $null; $f = [Threading.EventWaitHandle]::TryOpenExisting('Local\ScreenPrivacyInputBlocked', [ref]$e); if ($e) { $e.Dispose() }; $f }
function KeyGoesThrough($extra) {      # F13: nothing reacts to it
    [T]::Key(0x7C, $true, $extra); Start-Sleep -Milliseconds 150; $r = [T]::IsDown(0x7C)
    [T]::Key(0x7C, $false, $extra); Start-Sleep -Milliseconds 150; $r
}
function MouseGoesThrough($extra) {
    $a = [Windows.Forms.Cursor]::Position; [T]::Move(40, 40, $extra); Start-Sleep -Milliseconds 150
    $b = [Windows.Forms.Cursor]::Position; [T]::Move(-40, -40, $extra); Start-Sleep -Milliseconds 150
    $a -ne $b
}
function Start-Blocker {
    Set-Content "$dir\block.flag" '1'
    $p = Start-Process powershell.exe -PassThru -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$dir\block-input.ps1`" -TestMarker $Marker"
    $null = $p.Handle
    Start-Sleep 5
    $p
}
function Shot($name) {
    $r = [Windows.Forms.Screen]::PrimaryScreen.Bounds; $bmp = New-Object Drawing.Bitmap $r.Width, $r.Height
    $g = [Drawing.Graphics]::FromImage($bmp); $g.CopyFromScreen(0, 0, 0, 0, $bmp.Size); $bmp.Save("$shots\$name.png"); $g.Dispose()
}
function Set-Setting($name, $value) { (Get-Content "$dir\config.ini") -replace "^$name=.*", "$name=$value" | Set-Content "$dir\config.ini" }

# A stand-in for ControlMyMonitor.exe that remembers values, so no monitor is needed
if (-not (Test-Path "$dir\ControlMyMonitor.exe")) {
    Add-Type -OutputType ConsoleApplication -OutputAssembly "$dir\ControlMyMonitor.exe" -TypeDefinition @'
using System.IO;
public static class P { public static int Main(string[] a) {
    string f = Path.Combine(Path.GetTempPath(), "fake-monitor-" + a[2]);
    if (a[0] == "/SetValue") { File.WriteAllText(f, a[3]); return 0; }
    return File.Exists(f) ? int.Parse(File.ReadAllText(f)) : (a[2] == "D6" ? 1 : 60);
} }
'@
}
$F13 = 0x7C; $F14 = 0x7D
Set-Setting 'BlockInputTimeout' '0.1'      # 6 seconds

Write-Host '--- blocking'
$p = Start-Blocker
Check 'the blocker is running' (-not $p.HasExited)
Check 'before any remote input: not blocked' (-not (Blocked))
Check 'before any remote input: real keyboard works' (KeyGoesThrough $Marker)
Check 'before any remote input: real mouse works' (MouseGoesThrough $Marker)
[T]::Key($F14, $true, $Marker); Start-Sleep -Milliseconds 100
Check 'remote key goes through' (KeyGoesThrough 0)
Wait-For 'remote input starts the blocking' { Blocked } 3
[T]::Key($F14, $true, $Marker); [T]::Key($F14, $false, $Marker); Start-Sleep -Milliseconds 150
Check 'a key held from before is not left stuck' (-not [T]::IsDown($F14))
Check 'real keyboard is blocked' (-not (KeyGoesThrough $Marker))
Check 'real mouse is blocked' (-not (MouseGoesThrough $Marker))
Check 'remote mouse still works' (MouseGoesThrough 0)
Check 'remote keyboard still works' (KeyGoesThrough 0)

Write-Host '--- remote input stops'
Wait-For 'blocking stops by itself' { -not (Blocked) } 12
Check 'real keyboard works again' (KeyGoesThrough $Marker)
Check 'the blocker keeps waiting' (-not $p.HasExited)
$null = KeyGoesThrough 0
Wait-For 'blocking resumes with remote input' { Blocked } 3
Check 'real keyboard is blocked again' (-not (KeyGoesThrough $Marker))

Write-Host '--- crash'
Stop-Process -Id $p.Id -Force; Start-Sleep 1
Check 'after a crash the real keyboard works' (KeyGoesThrough $Marker)
Check 'after a crash the real mouse works' (MouseGoesThrough $Marker)
Check 'after a crash nothing claims to be blocking' (-not (Blocked))

Write-Host '--- hotkey on the real keyboard'
Set-Setting 'BlockInputTimeout' '10'
$p = Start-Blocker
$null = KeyGoesThrough 0
Wait-For 'blocked' { Blocked } 3
foreach ($k in 0xA2, 0xA4, 0x4F) { [T]::Key($k, $true, $Marker) }
foreach ($k in 0x4F, 0xA4, 0xA2) { [T]::Key($k, $false, $Marker) }
Wait-For 'the screen-on hotkey ends it' { $p.HasExited } 5
Check 'it ended cleanly' ($p.ExitCode -eq 0)
Check 'real keyboard works' (KeyGoesThrough $Marker)
Check 'the request is gone' (-not (Test-Path "$dir\block.flag"))
Start-Sleep 3

Write-Host '--- everything together: tray app, Screen OFF, Screen ON'
Set-Setting 'BlockInput' '1'
Start-Process wscript.exe "`"$dir\companion.vbs`""; Start-Sleep 10
Check 'no tray app error' (-not (Test-Path "$dir\companion-error.log"))
foreach ($k in 0xA2, 0xA4, 0x46) { [T]::Key($k, $true, 0) }      # remote Ctrl+Alt+F
foreach ($k in 0x46, 0xA4, 0xA2) { [T]::Key($k, $false, 0) }
Wait-For 'one hotkey goes dark' { Test-Path "$dir\dark.flag" } 10
Wait-For 'and asks for blocking' { Test-Path "$dir\block.flag" } 10
Wait-For 'and blocks' { $null = MouseGoesThrough 0; Blocked } 15
Start-Sleep 7; Shot 'badge-blocked'
foreach ($k in 0xA2, 0xA4, 0x4F) { [T]::Key($k, $true, 0) }      # remote Ctrl+Alt+O
foreach ($k in 0x4F, 0xA4, 0xA2) { [T]::Key($k, $false, 0) }
Wait-For 'the other hotkey unblocks' { -not (Blocked) } 10
Wait-For 'and turns the screen on' { -not (Test-Path "$dir\dark.flag") } 10

Write-Host "$script:failed failed"
if ($script:failed) { Get-ChildItem "$dir\*-error.log" | Get-Content; exit 1 }
