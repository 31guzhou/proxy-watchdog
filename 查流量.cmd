@echo off
chcp 65001 >nul
title Check Traffic
cd /d "%~dp0"
rem Prefer PowerShell 7: PowerShell 5.1 prints full-width chars twice on this console.
set "PSEXE=powershell.exe"
where pwsh.exe >nul 2>&1
if not errorlevel 1 set "PSEXE=pwsh.exe"
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0traffic.ps1" %*
set "RC=%ERRORLEVEL%"
echo.
if /i "%~1"=="-NoPause" goto :done
pause
:done
exit /b %RC%
