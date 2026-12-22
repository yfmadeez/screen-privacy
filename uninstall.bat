@echo off
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "exit 7" >nul 2>&1
if not "%errorlevel%"=="7" goto basic
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
if not errorlevel 1 goto end
:basic
cscript //nologo "%~dp0uninstall-fallback.vbs"
:end
pause
