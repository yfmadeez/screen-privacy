@echo off
rem Keeps the monitor dark while dark mode is on. Started by apply-state.bat, stopped by Screen ON.
cd /d "%~dp0"
call "%~dp0load-config.bat"
set CMM="%~dp0ControlMyMonitor.exe"
if not exist dark.flag exit /b
rem Only one watcher at a time: the newest one signs watcher.id, and any other sees that and stops
rem (Creating a folder can only succeed once per name, so two that start together can't share an ID)
set TRY=0
:claim
set /a TRY+=1
set T=%random%-%random%
md "%TEMP%\keepdark-%T%" 2>nul
if errorlevel 1 if %TRY% LSS 50 goto claim
>watcher.id echo %T%
set CLAIM=%TEMP%\keepdark-%T%
set LASTC=
:loop
ping -n %KeepDarkPing% 127.0.0.1 >nul
if defined CLAIM rd "%CLAIM%" 2>nul
set CLAIM=
if not exist dark.flag exit /b
set N=
set /p N=<watcher.id
if not "%N%"=="%T%" exit /b
rem An on / off request is being carried out right now: leave the monitor to it
if exist "%~dp0apply.lock" goto loop
set P=1
if "%Standby%"=="1" (
  %CMM% /GetValue "%Monitor%" D6
  call set P=%%errorlevel%%
)
%CMM% /GetValue "%Monitor%" 10
set B=%errorlevel%
%CMM% /GetValue "%Monitor%" 12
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
%CMM% /SetValue "%Monitor%" 12 %DarkContrast%
goto loop
:redark
if "%WakeLog%"=="1" echo %date% %time% - monitor was turned on, re-darkened>> wake-log.txt
if "%WakeAlert%"=="1" start "" wscript.exe "%~dp0notify.vbs"
if not exist dark.flag exit /b
if exist "%~dp0apply.lock" goto loop
set SETS=/SetValue "%Monitor%" 10 %DarkBrightness% /SetValue "%Monitor%" 12 %DarkContrast%
if "%Standby%"=="1" set SETS=%SETS% /SetValue "%Monitor%" D6 %StandbyValue%
%CMM% %SETS%
goto loop
