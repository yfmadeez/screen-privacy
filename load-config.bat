@rem Loads config.ini into environment variables, with defaults. Called by the other scripts.
set Monitor=Primary
set Standby=1
set StandbyValue=4
set DarkBrightness=0
set DarkContrast=0
set DefaultBrightness=70
set DefaultContrast=50
set NormalBrightness=
set NormalContrast=
set LowBrightness=10
set LowContrast=30
set WakeAttempts=30
set KeepDark=1
set KeepDarkSeconds=3
set WakeAlert=1
set WakeLog=1
set TimingLog=0
set BlackoutFirst=1
if exist "%~dp0config.ini" for /f "usebackq eol=; tokens=1,* delims==" %%a in ("%~dp0config.ini") do set "%%a=%%b"
set /a KeepDarkPing=KeepDarkSeconds+1
set LOGF=nul
if "%TimingLog%"=="1" set LOGF="%~dp0on-timing.log"
