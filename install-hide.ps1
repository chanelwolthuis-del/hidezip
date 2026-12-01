$ErrorActionPreference = 'Stop'

$installDir = Join-Path $env:LOCALAPPDATA 'hide'
$scriptPath = Join-Path $installDir 'hide-sc.ps1'
$log        = Join-Path $env:TEMP 'hide-install.log'
$localZip   = $env:LOCAL_ZIP
$batchSelf  = $env:BATCH_SELF
$useGitHub  = ($env:GITHUB_INSTALL -eq '1')
$githubBase = 'https://raw.githubusercontent.com/chanelwolthuis-del/hidezip/main'

$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { $installDir }
if ($batchSelf -and (Test-Path -Path $batchSelf)) {
    $runMeDir = [System.IO.Path]::GetDirectoryName($batchSelf)
    $besideRunMe = Join-Path $runMeDir 'hide-sc.ps1'
    if ($runMeDir -and (Test-Path -Path $besideRunMe)) {
        $scriptDir = $runMeDir
    }
}
$localPs1 = Join-Path $scriptDir 'hide-sc.ps1'

function Write-Log([string]$msg) {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $msg" | Out-File -FilePath $log -Append -Encoding ascii
}

function Get-RemoteFile([string]$name, [string]$dest) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $url = "$githubBase/$name"
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path -LiteralPath $curl) {
        & $curl -fsSL -o $dest $url
    }
    else {
        Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing
    }
}

try {
    if (Test-Path -LiteralPath $log) { Remove-Item -LiteralPath $log -Force }
    Write-Log 'Install started'
    New-Item -ItemType Directory -Path $installDir -Force | Out-Null

    $haveScript = Test-Path -LiteralPath $scriptPath

    if ($haveScript) {
        Write-Host '[1/3] hide-sc.ps1 already in install folder.'
        Write-Log "Using $scriptPath"
    }
    elseif ((Test-Path -LiteralPath $localPs1) -and -not $useGitHub) {
        Write-Host '[1/3] Copying hide-sc.ps1...'
        Copy-Item -LiteralPath $localPs1 -Destination $scriptPath -Force
        Write-Log "Copied $localPs1"
    }
    elseif ($localZip -and (Test-Path -LiteralPath $localZip)) {
        Write-Host '[1/3] Extracting hide-sc.zip...'
        Get-ChildItem -LiteralPath $installDir -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force
        Expand-Archive -LiteralPath $localZip -DestinationPath $installDir -Force
        Write-Log "Expanded $localZip"
    }
    elseif ($useGitHub) {
        Write-Host '[1/3] Downloading hide-sc.ps1 from GitHub...'
        Get-RemoteFile 'hide-sc.ps1' $scriptPath
        Write-Log 'Downloaded hide-sc.ps1 from GitHub'
    }
    else {
        throw 'hide-sc.ps1 not found. Run RUN-ME.cmd again or check GitHub.'
    }

    if (-not (Test-Path -LiteralPath $scriptPath)) {
        throw "hide-sc.ps1 missing in $installDir"
    }

    $launcherPath = Join-Path $installDir 'hide-run.cmd'
    $launcherBody = "@echo off`r`nstart `"`" `"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"%~dp0hide-sc.ps1`"`r`nexit /b 0`r`n"
    Set-Content -LiteralPath $launcherPath -Value $launcherBody -Encoding ASCII

    Write-Host '[2/3] Installing to' $installDir

    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*hide-sc.ps1*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    Write-Host '[3/3] Starting hide (ScreenConnect windows)...'
    Start-Process -FilePath $launcherPath -WindowStyle Hidden

    $runValue = "`"$launcherPath`""
    Set-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'HideScreenConnectUI' -Value $runValue -Force

    Write-Log "Success: $installDir"
    exit 0
}
catch {
    Write-Log "ERROR: $($_.Exception.Message)"
    Write-Host "FAILED: $($_.Exception.Message)"
    exit 1
}