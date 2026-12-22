<# Screen Privacy - uninstaller. Run via uninstall.bat. Leaves this folder in place. #>
$ErrorActionPreference = 'Continue'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (Test-Path (Join-Path $dir 'ControlMyMonitor.exe')) {
    Write-Host 'Turning the screen back on...'
    Start-Process cmd.exe -ArgumentList '/c', "`"$dir\Screen ON.bat`"" -WindowStyle Hidden -Wait
}
Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*keep-dark.bat*' -or ($_.Name -like 'AutoHotkey*' -and $_.CommandLine -like '*hotkeys.ahk*') -or ($_.Name -like 'powershell*' -and $_.CommandLine -like '*companion.ps1*' -and $_.ProcessId -ne $PID) -or ($_.Name -eq 'powershell.exe' -and $_.CommandLine -like '*\remote-mic.ps1*') } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
Unregister-ScheduledTask -TaskName 'Screen Privacy - restore' -Confirm:$false -ErrorAction SilentlyContinue
$desk = [Environment]::GetFolderPath('Desktop'); $startup = [Environment]::GetFolderPath('Startup')
foreach ($f in (Join-Path $desk 'Screen OFF.lnk'), (Join-Path $desk 'Screen ON.lnk'), (Join-Path $startup 'Screen privacy hotkeys.lnk'), (Join-Path $startup 'Screen privacy companion.lnk'), (Join-Path $startup 'Screen privacy remote mic.lnk'), (Join-Path $dir 'Go Dark.lnk'), (Join-Path $dir 'dark.flag')) {
    if (Test-Path $f) { Remove-Item $f -Force }
}
$sm = Join-Path ([Environment]::GetFolderPath('Programs')) 'Screen Privacy'
if (Test-Path $sm) { Remove-Item $sm -Recurse -Force }
$micData = Join-Path $env:LOCALAPPDATA 'ScreenPrivacy'
if (Test-Path $micData) {
    Start-Sleep -Seconds 2   # the remote mic window needs a moment to let go of its files
    Remove-Item $micData -Recurse -Force
}
Write-Host 'Removed: scheduled task, desktop and Start menu shortcuts, hotkeys. Unpin "Go Dark" from the taskbar yourself if you pinned it.'
Write-Host 'If you installed VB-CABLE for the remote mic, remove it under Settings > Apps, or by running its setup again.'
Write-Host 'You can now delete this folder.'
