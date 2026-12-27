@echo off
rem Makes the monitor match what was asked for last: dark if dark.flag exists, on if it doesn't.
rem Called by Screen OFF.bat and Screen ON.bat after they record the request.
rem Only one copy works at a time, and it keeps going until the monitor matches the newest
rem request, so clicking on / off quickly (or twice) can never leave the monitor half-way.
cd /d "%~dp0"
call "%~dp0load-config.bat"
set CMM="%~dp0ControlMyMonitor.exe"
set LOCK=%~dp0apply.lock
echo.>> %LOGF%
echo %date% %time% START>> %LOGF%

rem ---------- wait for our turn (creating a folder can only succeed for one at a time) ----------
set W=0
:lock
md "%LOCK%" 2>nul
if not errorlevel 1 goto locked
set /a W+=1
if %W% GEQ 150 goto steal
%CMM% /Wait 200
goto lock
:steal
rem Nobody keeps a turn this long (about 40 s): it was left behind by a crash. Take it.
rd "%LOCK%" 2>nul
set W=0
goto lock

:locked
rem Whoever had the turn before us may already have done the newest request
set REQ=
if exist request.id set /p REQ=<request.id
set DONE=
if exist applied.id set /p DONE=<applied.id
if defined REQ if "%REQ%"=="%DONE%" goto release

:again
set REQ=
if exist request.id set /p REQ=<request.id
if exist dark.flag goto dark
goto on

rem ====================== go dark ======================
:dark
echo %time% going dark>> %LOGF%
rem applied.state says what the monitor's levels are right now. If they are already the dark
rem ones (asked twice, or a crash), they are not the normal picture, so don't save them.
set HAVE=
if exist applied.state set /p HAVE=<applied.state
>applied.state echo dark
rem Black out first: one command, so the screen is dark in a fraction of a second. The levels
rem are read and lowered afterwards, while the panel is already off.
if "%Standby%"=="1" if "%BlackoutFirst%"=="1" %CMM% /SetValue "%Monitor%" D6 %StandbyValue%
if "%HAVE%"=="dark" goto darken
%CMM% /GetValue "%Monitor%" 10
set B=%errorlevel%
%CMM% /GetValue "%Monitor%" 12
set C=%errorlevel%
call :save brightness %B% %DarkBrightness% %LowBrightness%
call :save contrast %C% %DarkContrast% %LowContrast%
:darken
rem One call for everything that is left (each separate call costs time)
set SETS=/SetValue "%Monitor%" 10 %DarkBrightness% /SetValue "%Monitor%" 12 %DarkContrast%
if "%Standby%"=="1" set SETS=%SETS% /SetValue "%Monitor%" D6 %StandbyValue%
%CMM% %SETS%
if not "%Standby%"=="1" goto check
rem Make sure the panel really went off (a monitor that is busy waking up can miss the command)
set N=0
:darkcheck
set /a N+=1
%CMM% /GetValue "%Monitor%" D6
set R=%errorlevel%
echo %time% power check %N%: reads %R%>> %LOGF%
if not "%R%"=="1" goto check
if not exist dark.flag goto check
if %N% GEQ 5 goto check
%CMM% /SetValue "%Monitor%" D6 %StandbyValue%
goto darkcheck

rem ====================== screen on ======================
:on
echo %time% turning on>> %LOGF%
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
if "%Standby%"=="1" %CMM% /SetValue "%Monitor%" D6 1
echo %time% sent wake command>> %LOGF%
rem The monitor ignores brightness while it is still waking, so keep trying until it sticks.
rem (If dark was asked for meanwhile, stop and do that instead.)
set N=0
:try
set /a N+=1
if exist dark.flag goto again
%CMM% /SetValue "%Monitor%" 10 %B%
%CMM% /GetValue "%Monitor%" 10
set R=%errorlevel%
echo %time% attempt %N%: brightness reads %R% (want %B%)>> %LOGF%
if "%R%"=="%B%" goto tryc0
if %N% GEQ %WakeAttempts% goto tryc0
goto try
:tryc0
rem Same for contrast: keep setting it until the monitor accepts it
set N=0
:tryc
set /a N+=1
if exist dark.flag goto again
%CMM% /SetValue "%Monitor%" 12 %C%
%CMM% /GetValue "%Monitor%" 12
set R=%errorlevel%
echo %time% contrast attempt %N%: reads %R% (want %C%)>> %LOGF%
if "%R%"=="%C%" goto power0
if %N% GEQ 10 goto power0
goto tryc
:power0
if not "%Standby%"=="1" goto ondone
rem Make sure the panel really came on (a monitor that is busy going to sleep can miss the command)
set N=0
:power
set /a N+=1
if exist dark.flag goto again
%CMM% /GetValue "%Monitor%" D6
set R=%errorlevel%
echo %time% power check %N%: reads %R%>> %LOGF%
if "%R%"=="1" goto ondone
if %N% GEQ 8 goto ondone
%CMM% /SetValue "%Monitor%" D6 1
%CMM% /Wait 400
goto power
:ondone
>applied.state echo normal

rem ====================== finished? ======================
:check
rem Something else was asked for while we were busy: do that too
set NOW=
if exist request.id set /p NOW=<request.id
if not "%NOW%"=="%REQ%" goto again
if defined REQ >applied.id echo %REQ%
echo %time% DONE>> %LOGF%
if exist dark.flag if "%KeepDark%"=="1" wscript.exe "%~dp0run-hidden.vbs" "keep-dark.bat"
:release
rd "%LOCK%" 2>nul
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
