@echo off
chcp 65001 >nul
title Stop Proxy Watchdog
cd /d "%~dp0"
if not exist "state" mkdir "state"
echo STOP > "state\STOP"
echo Stop signal sent. Waiting for watchdog and cores to exit...
echo.
for /l %%i in (1,1,45) do (
    ping -n 2 127.0.0.1 >nul
    set "STILL="
    tasklist /fi "imagename eq verge-mihomo.exe" 2>nul | find /i "verge-mihomo.exe" >nul && set "STILL=1"
    tasklist /fi "imagename eq core.exe" 2>nul | find /i "core.exe" >nul && set "STILL=1"
    tasklist /fi "imagename eq clash-verge.exe" 2>nul | find /i "clash-verge.exe" >nul && set "STILL=1"
    tasklist /fi "imagename eq com.sakuracat.app.exe" 2>nul | find /i "com.sakuracat.app.exe" >nul && set "STILL=1"
    netstat -ano | findstr /i /c:"127.0.0.1:17890" | findstr /i "LISTENING" >nul && set "STILL=1"
    if not defined STILL goto done
)
echo [WARN] something is still running after 45s. Check Task Manager.
goto end
:done
echo Done. Watchdog, cores and system proxy are all cleaned up.
:end
echo.
powershell -NoProfile -Command "Start-Sleep -Seconds 2" >nul 2>&1
