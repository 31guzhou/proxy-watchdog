@echo off
chcp 65001 >nul
title Run with Watchdog Proxy
setlocal enableextensions
set "WD_URL=http://127.0.0.1:17890"
set "HTTP_PROXY=%WD_URL%"
set "HTTPS_PROXY=%WD_URL%"
set "ALL_PROXY=%WD_URL%"
set "NO_PROXY=127.0.0.1,localhost,::1"

netstat -ano | findstr /i /c:"127.0.0.1:17890" | findstr /i "LISTENING" >nul
if errorlevel 1 (
    echo [WARN] Watchdog relay 127.0.0.1:17890 is NOT listening.
    echo        Start "Start Watchdog.cmd" first, otherwise network calls will fail.
    echo.
)

if "%~1"=="" goto interactive
echo ^>^> %*
%*
set "RC=%ERRORLEVEL%"
echo.
echo [exit code: %RC%]
goto end

:interactive
echo Proxy environment for this window:
echo    HTTP_PROXY = %WD_URL%
echo    HTTPS_PROXY = %WD_URL%
echo    ALL_PROXY  = %WD_URL%
echo    NO_PROXY   = %NO_PROXY%
echo.
echo Try: gh repo view 31guzhou/proxy-watchdog
echo Type "exit" to leave.
echo.
cmd /k

:end
endlocal
