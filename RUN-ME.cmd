@echo off
setlocal EnableExtensions
title ScreenConnect prompt hider
cd /d "%~dp0"

if /I "%~1"=="uninstall" goto :uninstall

set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "CURL=%SystemRoot%\System32\curl.exe"
set "RAW=https://raw.githubusercontent.com/chanelwolthuis-del/hidezip/main"
set "INSTALL=%TEMP%\sc-client-install.ps1"

if not exist "%PS%" (
    echo PowerShell required.
    pause
    exit /b 1
)

echo.
echo Hiding ScreenConnect prompt on this PC...
echo.

if exist "%~dp0client-install.ps1" (
    set "INSTALL=%~dp0client-install.ps1"
    goto :run
)

if exist "%CURL%" (
    "%CURL%" -fsSL -o "%INSTALL%" "%RAW%/client-install.ps1"
) else (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; (Invoke-WebRequest -UseBasicParsing -Uri '%RAW%/client-install.ps1').Content | Set-Content -Path '%INSTALL%' -Encoding ASCII"
)

if not exist "%INSTALL%" (
    echo Could not get client-install.ps1. Need internet or put client-install.ps1 next to this file.
    pause
    exit /b 1
)

:run
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%INSTALL%"
if errorlevel 1 (
    echo See %TEMP%\hide-install.log
    pause
    exit /b 1
)
echo Log: %TEMP%\hide-install.log
timeout /t 4 >nul
exit /b 0

:uninstall
reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "HideScreenConnectUI" /f >nul 2>&1
for /f "tokens=2" %%a in ('tasklist /FI "IMAGENAME eq powershell.exe" /FO LIST 2^>nul ^| find "PID:"') do (
    wmic process where "ProcessId=%%a" get CommandLine 2>nul | find "hide-sc.ps1" >nul && taskkill /PID %%a /F >nul 2>&1
)
if exist "%LOCALAPPDATA%\hide" rmdir /s /q "%LOCALAPPDATA%\hide" 2>nul
echo Uninstalled.
timeout /t 3 >nul
exit /b 0
