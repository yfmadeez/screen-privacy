@echo off
rem Keeps the monitor dark while dark mode is on. Started by Screen OFF, stopped by Screen ON.
cd /d "%~dp0"
call load-config.bat
if not exist dark.flag exit /b
set /p T=<dark.flag
set LASTC=
:loop
ping -n %KeepDarkPing% 127.0.0.1 >nul
if not exist dark.flag exit /b
set N=
set /p N=<dark.flag
if not "%N%"=="%T%" exit /b
set P=1
if "%Standby%"=="1" (
  ControlMyMonitor.exe /GetValue "%Monitor%" D6
  call set P=%%errorlevel%%
)
ControlMyMonitor.exe /GetValue "%Monitor%" 10
set B=%errorlevel%
ControlMyMonitor.exe /GetValue "%Monitor%" 12
set C=%errorlevel%
if not exist dark.flag exit /b
if "%Standby%"=="1" if "%P%"=="1" goto redark
if %B% GTR %DarkBrightness% goto redark
rem Only the contrast was changed: quietly set it back (once per change, because some monitors
rem don't allow changing it)
if %C% LEQ %DarkContrast% (
  set LASTC=
  goto loop
)
if "%C%"=="%LASTC%" goto loop
set LASTC=%C%
ControlMyMonitor.exe /SetValue "%Monitor%" 12 %DarkContrast%
goto loop
:redark
if "%WakeLog%"=="1" echo %date% %time% - monitor was turned on, re-darkened>> wake-log.txt
if "%WakeAlert%"=="1" start "" wscript.exe "%~dp0notify.vbs"
ControlMyMonitor.exe /SetValue "%Monitor%" 10 %DarkBrightness%
ControlMyMonitor.exe /SetValue "%Monitor%" 12 %DarkContrast%
if "%Standby%"=="1" ControlMyMonitor.exe /SetValue "%Monitor%" D6 %StandbyValue%
goto loop
