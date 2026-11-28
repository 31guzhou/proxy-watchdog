@echo off
chcp 65001 >nul
title Check Traffic
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0traffic.ps1" %*
set "RC=%ERRORLEVEL%"
echo.
if /i "%~1"=="-NoPause" goto :done
pause
:done
exit /b %RC%
