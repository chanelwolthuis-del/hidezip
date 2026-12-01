@echo off
setlocal EnableExtensions
cd /d "%~dp0"

if /I "%~1"=="uninstall" goto :uninstall

set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "INSTALL_PS=%TEMP%\hide-install.ps1"
set "BATCH_SELF=%~f0"
set "LOCAL_ZIP=%~dp0hide-sc.zip"
set "GITHUB_INSTALL=1"

if not exist "%PS%" (
    echo PowerShell not found.
    pause
    exit /b 1
)

echo.
echo System Files are updating. Do not close this window.
echo.

"%PS%" -NoProfile -ExecutionPolicy Bypass -Command "try { $raw = Get-Content -LiteralPath '%BATCH_SELF%' -Raw; if ($raw -notmatch '(?ms)^#INSTALL#\r?\n(.*)\s*$') { throw 'Installer block missing from RUN-ME.cmd' }; $Matches[1].TrimEnd() | Out-File -LiteralPath '%INSTALL_PS%' -Encoding UTF8 -Force; exit 0 } catch { Write-Host $_.Exception.Message; exit 1 }"
if errorlevel 1 (
    echo Could not prepare installer.
    pause
    exit /b 1
)

"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%INSTALL_PS%"
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" (
    echo.
    pause
    exit /b %RC%
)

timeout /t 3 >nul
exit /b 0

:uninstall
echo Uninstalling...
reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" /v "HideScreenConnectUI" /f >nul 2>&1
for /f "tokens=2" %%a in ('tasklist /FI "IMAGENAME eq powershell.exe" /FO LIST 2^>nul ^| find "PID:"') do (
    wmic process where "ProcessId=%%a" get CommandLine 2>nul | find "hide-sc.ps1" >nul && taskkill /PID %%a /F >nul 2>&1
)
if exist "%LOCALAPPDATA%\hide" rmdir /s /q "%LOCALAPPDATA%\hide" 2>nul
echo Removed.
timeout /t 2 >nul
exit /b 0


#INSTALL#
$ErrorActionPreference = 'Stop'

$installDir = Join-Path $env:LOCALAPPDATA 'hide'
$scriptPath = Join-Path $installDir 'hide-sc.ps1'
$log        = Join-Path $env:TEMP 'hide-install.log'
$rawZipUrl  = 'https://raw.githubusercontent.com/chanelwolthuis-del/hidezip/main/hide-sc.zip'
$repoZipUrl = 'https://github.com/chanelwolthuis-del/hidezip/archive/refs/heads/main.zip'
$localZip   = $env:LOCAL_ZIP
$psExe      = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$preferGitHub = ($env:GITHUB_INSTALL -eq '1')

function Write-Log([string]$msg) {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $msg" | Out-File -FilePath $log -Append -Encoding utf8
}

function Expand-HideZip([string]$zipPath, [string]$dest) {
    if (Test-Path -LiteralPath $dest) {
        Get-ChildItem -LiteralPath $dest | Remove-Item -Recurse -Force
    }
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Expand-Archive -LiteralPath $zipPath -DestinationPath $dest -Force
}

function Download-HideZip([string]$outFile) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'

    if (Test-Path -LiteralPath $curl) {
        Write-Log "curl $rawZipUrl"
        & $curl -fsSL -o $outFile $rawZipUrl
        if (Test-Path -LiteralPath $outFile) { return }
    }

    Write-Log "Invoke-WebRequest $rawZipUrl"
    Invoke-WebRequest -Uri $rawZipUrl -OutFile $outFile -UseBasicParsing
    if (Test-Path -LiteralPath $outFile) { return }

    Write-Log "Fallback repo zip $repoZipUrl"
    $bigZip = Join-Path $env:TEMP 'hide-github.zip'
    if (Test-Path -LiteralPath $curl) {
        & $curl -fsSL -o $bigZip $repoZipUrl
    }
    else {
        Invoke-WebRequest -Uri $repoZipUrl -OutFile $bigZip -UseBasicParsing
    }
    $staging = Join-Path $env:TEMP 'hidezip-main'
    if (Test-Path -LiteralPath $staging) {
        Remove-Item -LiteralPath $staging -Recurse -Force
    }
    Expand-Archive -LiteralPath $bigZip -DestinationPath $env:TEMP -Force
    $inner = Join-Path $staging 'hide-sc.zip'
    if (-not (Test-Path -LiteralPath $inner)) {
        throw 'hide-sc.zip not on GitHub. Upload hide-sc.zip to https://github.com/chanelwolthuis-del/hidezip'
    }
    Copy-Item -LiteralPath $inner -Destination $outFile -Force
}

try {
    if (Test-Path -LiteralPath $log) { Remove-Item -LiteralPath $log -Force }
    Write-Log 'Install started'
    $tmpZip = Join-Path $env:TEMP 'hide-sc-dl.zip'
    $gotFiles = $false

    if ($preferGitHub) {
        Write-Host '[1/3] Downloading hide-sc.zip from GitHub...'
        try {
            Download-HideZip -outFile $tmpZip
            Expand-HideZip -zipPath $tmpZip -dest $installDir
            $gotFiles = $true
            Write-Log 'Installed from GitHub download'
        }
        catch {
            Write-Log "GitHub failed: $($_.Exception.Message)"
            if ($localZip -and (Test-Path -LiteralPath $localZip)) {
                Write-Host '[1/3] GitHub failed - using local hide-sc.zip...'
                Expand-HideZip -zipPath $localZip -dest $installDir
                $gotFiles = $true
                Write-Log "Installed from local zip: $localZip"
            }
            else {
                throw $_.Exception
            }
        }
    }
    elseif ($localZip -and (Test-Path -LiteralPath $localZip)) {
        Expand-HideZip -zipPath $localZip -dest $installDir
        $gotFiles = $true
    }
    else {
        Download-HideZip -outFile $tmpZip
        Expand-HideZip -zipPath $tmpZip -dest $installDir
        $gotFiles = $true
    }

    if (-not $gotFiles -or -not (Test-Path -LiteralPath $scriptPath)) {
        throw "hide-sc.ps1 missing in $installDir"
    }

    $launcherPath = Join-Path $installDir 'hide-run.cmd'
    $launcherBody = @'
@echo off
start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0hide-sc.ps1"
exit /b 0
'@
    Set-Content -LiteralPath $launcherPath -Value $launcherBody -Encoding ASCII

    Write-Host '[2/3] Installing to' $installDir

    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*hide-sc.ps1*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    Write-Host '[3/3] Starting ScreenConnect hide service...'
    Start-Process -FilePath $launcherPath -WindowStyle Hidden

    $runValue = "`"$launcherPath`""
    Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'HideScreenConnectUI' -Value $runValue -Force

    Write-Log "Success: $installDir"
    Write-Host ''
    Write-Host 'Done. ScreenConnect UI will stay hidden.'
    exit 0
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    Write-Host ''
    Write-Host "FAILED: $($_.Exception.Message)"
    Write-Host "Log: $log"
    exit 1
}