@echo off
setlocal
title WinUltix Regression Tests

set "PS51=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "TARGET=%~dp0Invoke-WinUltixTests.ps1"

if not exist "%TARGET%" (
    echo [ERROR] Invoke-WinUltixTests.ps1 not found near "%~dp0".
    pause
    exit /b 1
)

if "%~1"=="" (
    start "WinUltix Test Launcher" /min "%PS51%" -NoProfile -ExecutionPolicy Bypass -STA -File "%TARGET%" -Gui
    exit /b 0
)

"%PS51%" -NoProfile -ExecutionPolicy Bypass -STA -File "%TARGET%" %*
set "EC=%ERRORLEVEL%"

echo.
echo [RUNNER EXIT CODE: %EC%]

echo %cmdcmdline% | find /i "/c" >nul
if not errorlevel 1 pause

exit /b %EC%
