@echo off
chcp 65001 >nul
title Restore Network
cd /d "%~dp0"
rem Prefer PowerShell 7: PowerShell 5.1 prints full-width chars twice on this console.
set "PSEXE=powershell.exe"
where pwsh.exe >nul 2>&1
if not errorlevel 1 set "PSEXE=pwsh.exe"
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0restore-network.ps1"
echo.
pause
