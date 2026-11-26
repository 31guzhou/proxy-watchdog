@echo off
chcp 65001 >nul
title Proxy Watchdog
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0watchdog.ps1"
echo.
echo Watchdog exited. All child processes stopped.
pause
