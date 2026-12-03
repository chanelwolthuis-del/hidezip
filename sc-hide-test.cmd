@echo off
REM Quick check on client: install hider + show last log lines (30 sec test)
set "HIDEDIR=%LOCALAPPDATA%\hide"
if not exist "%HIDEDIR%\hide-run.cmd" (
    echo Run RUN-ME.cmd or client-install first.
    pause
    exit /b 1
)
echo Starting hider for 30 seconds - leave ScreenConnect prompt visible...
start "" /B "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%HIDEDIR%\hide-sc.ps1"
timeout /t 30 >nul
echo.
echo === sc_hide_run.log ===
type "%TEMP%\sc_hide_run.log" 2>nul
echo.
echo If pids=0 while ScreenConnect is open, send this log to support.
pause
