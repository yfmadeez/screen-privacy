@echo off
rem Screen ON: wakes the monitor and restores brightness/contrast as soon as it accepts them.
rem This only records the request; apply-state.bat does the work, one request at a time.
rem setlocal: don't change the folder or variables of a Command Prompt this is typed in
setlocal
cd /d "%~dp0"
rem End dark mode first so the watcher stops (retry in case it is reading the file)
for /l %%i in (1,1,5) do if exist dark.flag del /f /q dark.flag >nul 2>&1
>request.id echo on %date% %time% %random%
call "%~dp0apply-state.bat"
