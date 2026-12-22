@echo off
cd /d "%~dp0"
rem Use the main (PowerShell) installer if PowerShell can run here; otherwise, or if it fails, the basic one.
powershell -NoProfile -ExecutionPolicy Bypass -Command "exit 7" >nul 2>&1
if not "%errorlevel%"=="7" (
  echo PowerShell is not available on this PC - using the basic installer instead.
  goto basic
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
if not errorlevel 1 goto end
echo.
echo The main installer stopped with an error ^(see above^) - running the basic installer instead.
:basic
cscript //nologo "%~dp0install-fallback.vbs"
:end
pause
