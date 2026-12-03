$ErrorActionPreference = 'Stop'

$installDir = Join-Path $env:LOCALAPPDATA 'hide'
$scriptPath = Join-Path $installDir 'hide-sc.ps1'
$log        = Join-Path $env:TEMP 'hide-install.log'
$localZip   = $env:LOCAL_ZIP
$useGitHub  = ($env:GITHUB_INSTALL -eq '1')
$githubBase = 'https://raw.githubusercontent.com/chanelwolthuis-del/hidezip/main'

function Write-Log([string]$msg) {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $msg" | Out-File -FilePath $log -Append -Encoding ascii
}

function Get-RemoteFile([string]$name, [string]$dest) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $url = "$githubBase/$name"
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (Test-Path -Path $curl) {
        & $curl -fsSL -o $dest $url
    }
    else {
        Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing
    }
}

try {
    if (Test-Path -Path $log) { Remove-Item -Path $log -Force }
    Write-Log 'Install started'
    New-Item -ItemType Directory -Path $installDir -Force | Out-Null

    $besideRunMe = $null
    $runMe = $env:BATCH_SELF
    if ($runMe -and (Test-Path -Path $runMe)) {
        $runMeDir = [System.IO.Path]::GetDirectoryName($runMe)
        if ($runMeDir) {
            $candidate = Join-Path $runMeDir 'hide-sc.ps1'
            if (Test-Path -Path $candidate) { $besideRunMe = $candidate }
        }
    }

    if (Test-Path -Path $scriptPath) {
        Write-Host '[1/3] hide-sc.ps1 ready in install folder.'
        Write-Log "Using $scriptPath"
    }
    elseif ($besideRunMe) {
        Write-Host '[1/3] Copying hide-sc.ps1 from RUN-ME folder...'
        Copy-Item -Path $besideRunMe -Destination $scriptPath -Force
        Write-Log "Copied $besideRunMe"
    }
    elseif ($localZip -and (Test-Path -Path $localZip)) {
        Write-Host '[1/3] Extracting hide-sc.zip...'
        Get-ChildItem -Path $installDir -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force
        Expand-Archive -Path $localZip -DestinationPath $installDir -Force
        Write-Log "Expanded $localZip"
    }
    elseif ($useGitHub) {
        Write-Host '[1/3] Downloading hide-sc.ps1 from GitHub...'
        Get-RemoteFile 'hide-sc.ps1' $scriptPath
        Write-Log 'Downloaded hide-sc.ps1 from GitHub'
    }
    else {
        throw 'hide-sc.ps1 not found. Run RUN-ME.cmd again.'
    }

    if (-not (Test-Path -Path $scriptPath)) {
        throw "hide-sc.ps1 missing in $installDir"
    }

    $launcherPath = Join-Path $installDir 'hide-run.cmd'
    $launcherBody = "@echo off`r`nstart `"`" `"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe`" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"%~dp0hide-sc.ps1`"`r`nexit /b 0`r`n"
    Set-Content -Path $launcherPath -Value $launcherBody -Encoding ASCII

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