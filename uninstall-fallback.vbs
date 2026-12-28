' Screen Privacy - basic uninstaller, used automatically by uninstall.bat when PowerShell
' is blocked or the main uninstaller fails. Leaves this folder in place.
Option Explicit
Dim fso, sh, dir, wmi, p, svc, f, desk, startup, progs, oldPath, newPath, part, entry, found
Set fso = CreateObject("Scripting.FileSystemObject")
Set sh = CreateObject("WScript.Shell")
dir = fso.GetParentFolderName(WScript.ScriptFullName)

WScript.Echo "Turning the screen back on..."
sh.Run "cmd /c """ & dir & "\Screen ON.bat""", 0, True

On Error Resume Next
Set wmi = GetObject("winmgmts:\\.\root\cimv2")
For Each p In wmi.ExecQuery("SELECT * FROM Win32_Process WHERE CommandLine LIKE '%keep-dark.bat%' OR CommandLine LIKE '%companion.ps1%' OR CommandLine LIKE '%hotkeys.ahk%'")
    p.Terminate
Next
Set svc = CreateObject("Schedule.Service")
svc.Connect
svc.GetFolder("\").DeleteTask "Screen Privacy - restore", 0
Err.Clear

desk = sh.SpecialFolders("Desktop")
startup = sh.SpecialFolders("Startup")
progs = sh.SpecialFolders("Programs") & "\Screen Privacy"
For Each f In Array(desk & "\Screen OFF.lnk", desk & "\Screen ON.lnk", startup & "\Screen privacy hotkeys.lnk", startup & "\Screen privacy companion.lnk", dir & "\Go Dark.lnk", dir & "\Screen On.lnk", dir & "\dark.flag", dir & "\request.id", dir & "\applied.id", dir & "\applied.state", dir & "\watcher.id", dir & "\apply.lck")
    If fso.FileExists(f) Then fso.DeleteFile f, True
Next
If fso.FolderExists(progs) Then fso.DeleteFolder progs, True

' Take the screen-on / screen-off commands off this user's PATH again. Everything else on it is
' kept as it is, and it is only written if our folder was really there.
Err.Clear
oldPath = sh.RegRead("HKCU\Environment\Path")
If Err.Number = 0 Then
    newPath = ""
    found = False
    For Each part In Split(oldPath, ";")
        entry = part
        If Right(entry, 1) = "\" Then entry = Left(entry, Len(entry) - 1)
        If LCase(entry) = LCase(dir & "\bin") Then
            found = True
        ElseIf part <> "" Then
            If newPath <> "" Then newPath = newPath & ";"
            newPath = newPath & part
        End If
    Next
    If found Then
        sh.RegWrite "HKCU\Environment\Path", newPath, "REG_EXPAND_SZ"
    End If
End If
Err.Clear
On Error GoTo 0

WScript.Echo "Removed: scheduled task, desktop and Start menu shortcuts, hotkeys, screen-on / screen-off commands. Unpin ""Go Dark"" from the taskbar yourself if you pinned it."
WScript.Echo "You can now delete this folder."
