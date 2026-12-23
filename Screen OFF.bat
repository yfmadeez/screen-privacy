@echo off
rem Screen OFF: darkens the monitor (and puts it in standby if Standby=1).
cd /d "%~dp0"
call load-config.bat
rem Dark mode is already on (pressed twice, or a crash): whatever the monitor shows now is not
rem the normal picture, so don't save it. Just darken again and keep the last good levels.
if exist dark.flag goto darken
ControlMyMonitor.exe /GetValue "%Monitor%" 10
set B=%errorlevel%
ControlMyMonitor.exe /GetValue "%Monitor%" 12
set C=%errorlevel%
call :save brightness %B% %DarkBrightness% %LowBrightness%
call :save contrast %C% %DarkContrast% %LowContrast%
:darken
rem Mark dark mode on before darkening, so a crash halfway can't lead to saving dark levels.
rem (A new token also stops any older watcher.)
>dark.flag echo %random%%random%
ControlMyMonitor.exe /SetValue "%Monitor%" 10 %DarkBrightness%
ControlMyMonitor.exe /SetValue "%Monitor%" 12 %DarkContrast%
if "%Standby%"=="1" ControlMyMonitor.exe /SetValue "%Monitor%" D6 %StandbyValue%
if "%KeepDark%"=="1" wscript.exe "%~dp0run-hidden.vbs" "keep-dark.bat"
exit /b

:save
rem %1 = name, %2 = level now, %3 = dark level, %4 = unusually low below this
if %2 LEQ %3 exit /b
set OLD=0
if exist saved_%1.txt set /p OLD=<saved_%1.txt
set /a OLD=OLD+0 2>nul
if %2 GEQ %4 goto write
if %OLD% LSS %4 goto write
>>level-log.txt echo %date% %time% - %1 was %2, unusually low: kept the last good value (%OLD%)
exit /b
:write
>saved_%1.txt echo %2
exit /b
