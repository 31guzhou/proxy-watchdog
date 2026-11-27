@echo off
chcp 65001 >nul
title Stop Proxy Watchdog
cd /d "%~dp0"
echo Stopping proxy watchdog, please wait...
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0stop-watchdog.ps1"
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
