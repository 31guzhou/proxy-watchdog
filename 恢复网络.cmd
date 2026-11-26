@echo off
chcp 65001 >nul
title Restore Network
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0restore-network.ps1"
echo.
pause
