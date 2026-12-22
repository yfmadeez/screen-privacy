' Starts the built-in companion (companion.ps1) with no visible window.
' If it can't run on this PC (for example PowerShell got blocked), switches to Windows
' hotkeys on the desktop shortcuts so the hotkeys keep working, and says so once.
Option Explicit
Dim fso, sh, dir, wmi, running, i, cfg, f, line, p, darkKey, onKey, desk, s, msg, logf, detail
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)

On Error Resume Next
sh.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & dir & "\companion.ps1""", 0, False
On Error GoTo 0

' Give it a few seconds, then check it is still running
WScript.Sleep 8000
running = False
On Error Resume Next
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
For Each p In wmi.ExecQuery("SELECT * FROM Win32_Process WHERE CommandLine LIKE '%companion.ps1%'")
    running = True
Next
On Error GoTo 0
If running Then WScript.Quit 0

' ---- fallback: put the hotkeys on the desktop shortcuts ----
Set cfg = CreateObject("Scripting.Dictionary")
cfg.CompareMode = 1
If fso.FileExists(dir & "\config.ini") Then
    Set f = fso.OpenTextFile(dir & "\config.ini", 1)
    Do Until f.AtEndOfStream
        line = Trim(f.ReadLine)
        If line <> "" And Left(line, 1) <> ";" Then
            i = InStr(line, "=")
            If i > 1 Then cfg(Trim(Left(line, i - 1))) = Trim(Mid(line, i + 1))
        End If
    Loop
    f.Close
End If
darkKey = "Ctrl+Alt+F": If cfg.Exists("HotkeyDark") Then darkKey = cfg("HotkeyDark")
onKey = "Ctrl+Alt+O": If cfg.Exists("HotkeyOn") Then onKey = cfg("HotkeyOn")
If InStr(1, darkKey, "Win", 1) > 0 Then darkKey = ""
If InStr(1, onKey, "Win", 1) > 0 Then onKey = ""

desk = sh.SpecialFolders("Desktop")
On Error Resume Next
If fso.FileExists(desk & "\Screen OFF.lnk") Then
    Set s = sh.CreateShortcut(desk & "\Screen OFF.lnk")
    s.Hotkey = UCase(darkKey)
    s.Save
End If
If fso.FileExists(desk & "\Screen ON.lnk") Then
    Set s = sh.CreateShortcut(desk & "\Screen ON.lnk")
    s.Hotkey = UCase(onKey)
    s.Save
End If
On Error GoTo 0

detail = ""
logf = dir & "\companion-error.log"
If fso.FileExists(logf) Then
    Set f = fso.OpenTextFile(logf, 1)
    If Not f.AtEndOfStream Then detail = vbCrLf & vbCrLf & "Reason: " & f.ReadLine
    f.Close
End If
msg = "The built-in mode (badge and tray icon) could not start on this PC, so Windows hotkeys are used instead:" & vbCrLf & _
      darkKey & " = dark, " & onKey & " = on." & vbCrLf & vbCrLf & _
      "Everything else works as usual. Windows hotkeys can take a second or two to react." & detail
sh.Popup msg, 30, "Screen Privacy", 48
