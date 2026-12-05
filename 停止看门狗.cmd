@echo off
chcp 65001 >nul
title Stop Proxy Watchdog
cd /d "%~dp0"
echo Stopping proxy watchdog, please wait...
echo.
rem Prefer PowerShell 7: PowerShell 5.1 prints full-width chars twice on this console.
set "PSEXE=powershell.exe"
where pwsh.exe >nul 2>&1
if not errorlevel 1 set "PSEXE=pwsh.exe"
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0stop-watchdog.ps1"
set "RC=%ERRORLEVEL%"
echo.
if "%RC%"=="0" (
    echo Result: CLEAN - watchdog, cores, relays and system proxy are all stopped.
) else (
    echo Result: NOT FULLY CLEAN - see the messages above, or run this again.
)
echo.
pause
exit /b %RC%
