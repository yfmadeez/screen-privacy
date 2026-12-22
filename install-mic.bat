@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install-mic.ps1" %*
pause
