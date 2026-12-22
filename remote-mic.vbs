' Starts Remote Mic with no visible console: wscript remote-mic.vbs [-Hidden]
Set fso = CreateObject("Scripting.FileSystemObject")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
args = ""
For Each a In WScript.Arguments
  args = args & " " & a
Next
CreateObject("WScript.Shell").Run "powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File """ & dir & "\remote-mic.ps1""" & args, 0, False
