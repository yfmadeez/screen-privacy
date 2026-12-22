@echo off
rem Screen OFF: darkens the monitor (and puts it in standby if Standby=1).
cd /d "%~dp0"
call load-config.bat
rem Remember current brightness and contrast (only if not already dark)
ControlMyMonitor.exe /GetValue "%Monitor%" 10
set B=%errorlevel%
ControlMyMonitor.exe /GetValue "%Monitor%" 12
set C=%errorlevel%
if %B% GTR %DarkBrightness% (echo %B%> saved_brightness.txt)
if %C% GTR %DarkContrast% (echo %C%> saved_contrast.txt)
ControlMyMonitor.exe /SetValue "%Monitor%" 10 %DarkBrightness%
ControlMyMonitor.exe /SetValue "%Monitor%" 12 %DarkContrast%
if "%Standby%"=="1" ControlMyMonitor.exe /SetValue "%Monitor%" D6 %StandbyValue%
rem Mark dark mode on (a new token stops any older watcher) and start the watcher
echo %random%%random%> dark.flag
if "%KeepDark%"=="1" wscript.exe "%~dp0run-hidden.vbs" "keep-dark.bat"
if not "%BlockInput%"=="1" exit /b
echo 1> block.flag
wscript.exe "%~dp0run-hidden.vbs" "block-input.bat"
