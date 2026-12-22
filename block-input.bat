@echo off
rem Starts block-input.ps1. Run hidden by "Screen OFF.bat" (BlockInput=1) and by the tray menu.
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0block-input.ps1"
rem If it could not run at all, don't leave a request behind
if errorlevel 1 if exist block.flag del /f /q block.flag >nul 2>&1
