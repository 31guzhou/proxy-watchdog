@echo off
chcp 65001 >nul
title Commit and Push (Proxy Watchdog)
setlocal enableextensions
cd /d "%~dp0"

set "WD_URL=http://127.0.0.1:17890"
set "SNAP_SRC=D:\exper\_session_20261127_watchdog"
set "GIT=C:\Program Files\Git\cmd\git.exe"
if not exist "%GIT%" set "GIT=git"

echo ============================================================
echo  Commit and push: %~dp0
echo ============================================================

rem ---- 1) relay check -------------------------------------------------
netstat -ano | findstr /i /c:"127.0.0.1:17890" | findstr /i "LISTENING" >nul
if errorlevel 1 (
    set "PROXY_DOWN=1"
    echo [WARN] Watchdog relay 127.0.0.1:17890 is NOT listening.
    echo        Will try a DIRECT push instead ^(scoped git proxy bypassed^).
) else (
    echo [INFO] Watchdog relay 17890 is up - GitHub traffic uses it automatically.
)

rem ---- 2) sync session docs snapshot ----------------------------------
if exist "%SNAP_SRC%\*.md" (
    if not exist "%~dp0docs\session-20261127-watchdog" mkdir "%~dp0docs\session-20261127-watchdog"
    echo [INFO] syncing session docs snapshot from "%SNAP_SRC%" ...
    copy /y "%SNAP_SRC%\*.md" "%~dp0docs\session-20261127-watchdog\" >nul
)

rem ---- 3) stage -------------------------------------------------------
"%GIT%" add -A
if errorlevel 1 goto fail

"%GIT%" diff --cached --quiet
if not errorlevel 1 (
    echo [INFO] Nothing to commit - working tree is clean.
    goto push
)

rem ---- 4) commit ------------------------------------------------------
set "MSG=%~1"
if "%MSG%"=="" set "MSG=update: %DATE% %TIME%"
rem NOTE: do NOT echo %MSG% here - a ">" inside the message would be parsed as a
rem       redirection and create a junk file. The message is printed by git itself.
echo [INFO] committing ^(message is shown by git below^) ...
"%GIT%" -c i18n.commitEncoding=UTF-8 commit -m "%MSG%"
if errorlevel 1 goto fail

:push
rem ---- 5) push (relay first, direct fallback) -------------------------
echo [INFO] pushing to origin/main ...
if defined PROXY_DOWN goto push_direct
"%GIT%" push
if not errorlevel 1 goto push_ok
echo [WARN] push failed, retrying through the relay explicitly ...
"%GIT%" -c http.proxy=%WD_URL% -c https.proxy=%WD_URL% push
if not errorlevel 1 goto push_ok
echo [WARN] relay retry failed, trying direct ...
"%GIT%" -c "http.https://github.com/.proxy=" -c "http.https://api.github.com/.proxy=" push
if errorlevel 1 goto fail
goto push_ok

:push_direct
echo [INFO] watchdog is down - pushing directly (scoped git proxy bypassed) ...
"%GIT%" -c "http.https://github.com/.proxy=" -c "http.https://api.github.com/.proxy=" push
if not errorlevel 1 goto push_ok
echo [WARN] direct push failed, retrying through the relay ...
"%GIT%" -c http.proxy=%WD_URL% -c https.proxy=%WD_URL% push
if errorlevel 1 goto fail

:push_ok
echo.
echo [OK] pushed.
echo.
"%GIT%" log --oneline -3
echo.
"%GIT%" status -sb
echo.
if "%~2"=="-q" exit /b 0
pause
exit /b 0

:fail
echo.
echo [FAILED] see the messages above.
if "%~2"=="-q" exit /b 1
pause
exit /b 1
