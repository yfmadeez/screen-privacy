<#
  Screen Privacy - blocks the keyboard and mouse at this PC while you control it remotely.
  Remote-desktop apps send your input through Windows' SendInput, which Windows marks as
  "injected". Input from the real keyboard and mouse has no such mark, so only that is dropped.

  Runs while block.flag exists. Ways it ends or lets go, so nobody gets locked out:
  - It only starts blocking after it has seen remote input. If a remote app's input can't be
    recognised, nothing is ever blocked.
  - No remote input for BlockInputTimeout minutes: stops blocking until remote input comes back.
  - The "screen on" hotkey, pressed on the real keyboard.
  - Locking the PC or switching user. Ctrl+Alt+Del always works; no program can block it.
  - If this script stops or crashes, Windows removes the block with it.

  -Test        only check that it can start here
  -TestMarker  for the automated tests: treat injected input carrying this number as real input
#>
param([switch]$Test, [long]$TestMarker = 0)
$ErrorActionPreference = 'Stop'
$dir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$flag = "$dir\block.flag"

trap {
    try { Set-Content -Path "$dir\block-error.log" -Value $_.Exception.Message } catch { }
    exit 1
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -ReferencedAssemblies System, System.Windows.Forms -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;
namespace ScreenPrivacy {
    public static class InputBlocker {
        delegate IntPtr HookProc(int code, IntPtr msg, IntPtr data);
        [DllImport("user32.dll", SetLastError = true)] static extern IntPtr SetWindowsHookEx(int id, HookProc proc, IntPtr module, uint thread);
        [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr hook);
        [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr hook, int code, IntPtr msg, IntPtr data);
        [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandle(string name);

        // Read by the script
        public static volatile bool Blocking;      // real input is being dropped right now
        public static volatile bool Ended;         // finished for good: nothing is dropped any more
        public static volatile bool HotkeyUsed;    // ...because of the "screen on" hotkey
        public static volatile string Error;

        // Set before Start
        public static int ReleaseMods, ReleaseKey;  // 1 = Alt, 2 = Ctrl, 4 = Shift, 8 = Win
        public static int TimeoutMs;                // 0 = never
        public static long TestMarker;

        static readonly HookProc keyboardProc = OnKeyboard, mouseProc = OnMouse;   // keep alive for Windows
        static IntPtr keyboardHook, mouseHook;
        static readonly bool[] held = new bool[256];     // real keys held down
        static readonly bool[] passed = new bool[256];   // pressed before blocking: let the release through
        static readonly bool[] dropped = new bool[256];  // press was dropped: drop the release too
        static int lastRemote;

        // The hooks need a thread that always answers quickly; Windows drops hooks that don't.
        public static void Start() {
            for (int vk = 1; vk < 256; vk++) passed[vk] = GetAsyncKeyState(vk) < 0;
            Thread t = new Thread(Run);
            t.IsBackground = true;
            t.SetApartmentState(ApartmentState.STA);
            t.Start();
        }

        static void Run() {
            try {
                Hook();
                SystemEvents.SessionSwitch += delegate(object s, SessionSwitchEventArgs e) {
                    if (e.Reason != SessionSwitchReason.SessionUnlock) End();
                };
                System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
                timer.Interval = 1000;
                int ticks = 0;
                timer.Tick += delegate {
                    if (Blocking && TimeoutMs > 0 && unchecked(Environment.TickCount - lastRemote) > TimeoutMs) Blocking = false;
                    // Windows can remove a hook without telling us, so put them back regularly
                    if (++ticks % 10 == 0) try { Hook(); } catch (Exception ex) { Error = ex.Message; End(); }
                };
                timer.Start();
                Application.Run();
            } catch (Exception ex) { Error = ex.Message; End(); }
        }

        static void Hook() {
            IntPtr module = GetModuleHandle(null), oldKeyboard = keyboardHook, oldMouse = mouseHook;
            IntPtr k = SetWindowsHookEx(13, keyboardProc, module, 0);
            if (k == IntPtr.Zero) throw new Win32Exception();
            keyboardHook = k;
            if (oldKeyboard != IntPtr.Zero) UnhookWindowsHookEx(oldKeyboard);
            IntPtr m = SetWindowsHookEx(14, mouseProc, module, 0);
            if (m == IntPtr.Zero) throw new Win32Exception();
            mouseHook = m;
            if (oldMouse != IntPtr.Zero) UnhookWindowsHookEx(oldMouse);
        }

        public static void End() { Ended = true; Blocking = false; }

        static bool IsRemote(bool injected, long extra) {
            return injected && (TestMarker == 0 || extra != TestMarker);
        }

        static void SawRemote() {
            lastRemote = Environment.TickCount;
            if (!Ended) Blocking = true;
        }

        static IntPtr OnKeyboard(int code, IntPtr msg, IntPtr data) {
            if (code >= 0 && !Ended) {
                // KBDLLHOOKSTRUCT: vkCode, scanCode, flags, time, dwExtraInfo
                int vk = Marshal.ReadInt32(data, 0) & 0xFF, flags = Marshal.ReadInt32(data, 8);
                if (IsRemote((flags & 0x10) != 0, Marshal.ReadIntPtr(data, 16).ToInt64())) SawRemote();
                else if (Drop(vk, (flags & 0x80) == 0)) return (IntPtr)1;
            }
            return CallNextHookEx(IntPtr.Zero, code, msg, data);
        }

        static IntPtr OnMouse(int code, IntPtr msg, IntPtr data) {
            if (code >= 0 && !Ended) {
                // MSLLHOOKSTRUCT: x, y, mouseData, flags, time, dwExtraInfo
                if (IsRemote((Marshal.ReadInt32(data, 12) & 1) != 0, Marshal.ReadIntPtr(data, IntPtr.Size == 8 ? 24 : 20).ToInt64())) SawRemote();
                else {
                    bool drop;
                    switch (msg.ToInt32()) {
                        case 0x201: drop = Drop(1, true);  break;   // left
                        case 0x202: drop = Drop(1, false); break;
                        case 0x204: drop = Drop(2, true);  break;   // right
                        case 0x205: drop = Drop(2, false); break;
                        case 0x207: drop = Drop(4, true);  break;   // middle
                        case 0x208: drop = Drop(4, false); break;
                        case 0x20B: drop = Drop(SideButton(data), true);  break;
                        case 0x20C: drop = Drop(SideButton(data), false); break;
                        default:    drop = Blocking; break;         // moves and wheels
                    }
                    if (drop) return (IntPtr)1;
                }
            }
            return CallNextHookEx(IntPtr.Zero, code, msg, data);
        }
        static int SideButton(IntPtr data) { return (Marshal.ReadInt32(data, 8) >> 16) == 1 ? 5 : 6; }

        // One press or release on the real keyboard or mouse: true = drop it
        static bool Drop(int vk, bool down) {
            held[vk] = down;
            if (!down) {
                bool drop = dropped[vk];
                dropped[vk] = passed[vk] = false;
                return drop;
            }
            if (!Blocking) { passed[vk] = true; dropped[vk] = false; return false; }
            if (ReleaseKey != 0 && vk == ReleaseKey && ModsHeld()) { HotkeyUsed = true; End(); return true; }
            if (!passed[vk]) dropped[vk] = true;
            return true;
        }

        // Extra modifiers don't matter, so a release that was missed can't make the hotkey fail
        static bool ModsHeld() {
            return ((ReleaseMods & 1) == 0 || held[0xA4] || held[0xA5])
                && ((ReleaseMods & 2) == 0 || held[0xA2] || held[0xA3])
                && ((ReleaseMods & 4) == 0 || held[0xA0] || held[0xA1])
                && ((ReleaseMods & 8) == 0 || held[0x5B] || held[0x5C]);
        }
    }
}
'@
if ($Test) { exit 0 }

# One copy only. A copy that is just finishing gets a moment to do so.
$mutex = New-Object System.Threading.Mutex($false, 'Local\ScreenPrivacyBlockInput')
try { $mine = $mutex.WaitOne(2000) } catch [System.Threading.AbandonedMutexException] { $mine = $true }
if (-not $mine -or -not (Test-Path $flag)) { exit 0 }
Remove-Item "$dir\block-error.log" -ErrorAction SilentlyContinue

# In a Windows Remote Desktop session the real keyboard isn't connected to this session at all
if ([System.Windows.Forms.SystemInformation]::TerminalServerSession) { Remove-Item $flag -Force; exit 0 }

# ---------- settings ----------
$cfg = @{}
if (Test-Path "$dir\config.ini") {
    Get-Content "$dir\config.ini" | Where-Object { $_ -match '^\s*[^;#\s][^=]*=' } | ForEach-Object {
        $k, $v = $_ -split '=', 2; $cfg[$k.Trim()] = $v.Trim()
    }
}
$minutes = 0.0
if (-not [double]::TryParse($cfg['BlockInputTimeout'], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$minutes)) { $minutes = 10 }
$onKey = if ($cfg['HotkeyOn']) { $cfg['HotkeyOn'] } else { 'Ctrl+Alt+O' }
$mods = 0; $vk = 0
foreach ($part in ($onKey -split '\+')) {
    $p = $part.Trim()
    if     ($p -match '^(ctrl|control)$') { $mods = $mods -bor 2 }
    elseif ($p -match '^alt$')            { $mods = $mods -bor 1 }
    elseif ($p -match '^shift$')          { $mods = $mods -bor 4 }
    elseif ($p -match '^win$')            { $mods = $mods -bor 8 }
    elseif ($p -match '^f([1-9]|1[0-9]|2[0-4])$') { $vk = 0x6F + [int]$Matches[1] }
    elseif ($p -match '^[a-z0-9]$')       { $vk = [int][char]$p.ToUpper() }
}

# ---------- run ----------
$b = [ScreenPrivacy.InputBlocker]
$b::ReleaseMods = $mods; $b::ReleaseKey = $vk
$b::TimeoutMs = [int]([Math]::Max(0.0, [Math]::Min($minutes, 1440.0)) * 60000)
$b::TestMarker = $TestMarker
$b::Start()

# While input is blocked, a named event exists that the badge looks for. Windows removes it
# if this script dies, so the badge can't claim a block that is gone.
$signal = $null
while (-not $b::Ended -and (Test-Path $flag)) {
    if ($b::Blocking -and -not $signal) {
        $signal = New-Object System.Threading.EventWaitHandle($false, 'ManualReset', 'Local\ScreenPrivacyInputBlocked')
    } elseif (-not $b::Blocking -and $signal) { $signal.Dispose(); $signal = $null }
    Start-Sleep -Milliseconds 200
}
$b::End()
if ($signal) { $signal.Dispose() }
if ($b::Error) { throw $b::Error }
Remove-Item $flag -Force -ErrorAction SilentlyContinue
if ($b::HotkeyUsed) { Start-Process wscript.exe -ArgumentList "`"$dir\run-hidden.vbs`" `"Screen ON.bat`"" -WindowStyle Hidden }
$mutex.ReleaseMutex()
exit 0
