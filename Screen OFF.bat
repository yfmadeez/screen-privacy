@echo off
rem Screen OFF: darkens the monitor (and puts it in standby if Standby=1).
rem This only records the request; apply-state.bat does the work, one request at a time.
rem setlocal: don't change the folder or variables of a Command Prompt this is typed in
setlocal
cd /d "%~dp0"
rem Dark mode was switched on by an older version of these scripts: its levels are the dark ones
if exist dark.flag if not exist applied.state >applied.state echo dark
>dark.flag echo %random%%random%
>request.id echo off %date% %time% %random%
call "%~dp0apply-state.bat"
