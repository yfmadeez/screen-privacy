@echo off
rem Screen ON: wakes the monitor and restores brightness/contrast as soon as it accepts them.
setlocal enabledelayedexpansion
cd /d "%~dp0"
call load-config.bat
echo.>> %LOGF%
echo !date! !time! START - Screen ON was triggered>> %LOGF%
rem End dark mode first so the watcher stops (retry in case it is reading the file)
for /l %%i in (1,1,5) do if exist dark.flag del /f /q dark.flag >nul 2>&1
set B=%DefaultBrightness%
set C=%DefaultContrast%
if exist saved_brightness.txt set /p B=<saved_brightness.txt
if exist saved_contrast.txt set /p C=<saved_contrast.txt
rem Fixed normal levels from config.ini, if set, win over the saved ones
set NB=0
set NC=0
set /a NB=NormalBrightness+0 2>nul
set /a NC=NormalContrast+0 2>nul
if %NB% GTR 0 set B=%NB%
if %NC% GTR 0 set C=%NC%
if "%Standby%"=="1" ControlMyMonitor.exe /SetValue "%Monitor%" D6 1
echo !time! sent wake command>> %LOGF%
rem The monitor ignores brightness while it is still waking, so keep trying until it sticks
set N=0
:try
set /a N+=1
ControlMyMonitor.exe /SetValue "%Monitor%" 10 %B%
ControlMyMonitor.exe /GetValue "%Monitor%" 10
set R=!errorlevel!
echo !time! attempt !N!: brightness reads !R! ^(want %B%^)>> %LOGF%
if "!R!"=="%B%" goto done
if !N! GEQ %WakeAttempts% goto done
goto try
:done
rem Same for contrast: keep setting it until the monitor accepts it
set N=0
:tryc
set /a N+=1
ControlMyMonitor.exe /SetValue "%Monitor%" 12 %C%
ControlMyMonitor.exe /GetValue "%Monitor%" 12
set R=!errorlevel!
echo !time! contrast attempt !N!: reads !R! ^(want %C%^)>> %LOGF%
if "!R!"=="%C%" goto donec
if !N! GEQ 10 goto donec
goto tryc
:donec
echo !time! DONE>> %LOGF%
