# ScreenConnect UI hider — processes stay in Task Manager; windows/prompt hidden
$ErrorActionPreference = 'SilentlyContinue'

$log = Join-Path $env:TEMP 'sc_hide_run.log'

$mutex = New-Object System.Threading.Mutex($false, 'Local\ScHidePowerShell')
if (-not $mutex.WaitOne(0, $false)) { exit 0 }

# Your client install (from Program Files x86):
# C:\Program Files (x86)\ScreenConnect Client (5fa1765867989ef5)
$ScInstallId = '5fa1765867989ef5'
$ScProcessNames = @(
    'ScreenConnect.ClientService',
    'ScreenConnect.WindowsBackstageShell',
    'ScreenConnect.WindowsClient',
    'ScreenConnect.WindowsFileManager'
)

function Write-ScLog([string]$msg) {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $msg" | Out-File -FilePath $log -Append -Encoding ascii
}

function Get-ScreenConnectInstallDirs {
    $dirs = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $roots = @(
        ${env:ProgramFiles(x86)},
        $env:ProgramFiles,
        $env:LOCALAPPDATA
    )
    foreach ($root in $roots) {
        if ([string]::IsNullOrWhiteSpace($root)) { continue }
        $parent = Join-Path $root ''
        Get-ChildItem -Path $parent -Directory -Filter 'ScreenConnect Client (*)' -ErrorAction SilentlyContinue |
            ForEach-Object { [void]$dirs.Add($_.FullName) }
    }
    $known = Join-Path ${env:ProgramFiles(x86)} "ScreenConnect Client ($ScInstallId)"
    if (Test-Path -Path $known) { [void]$dirs.Add($known) }
    foreach ($dir in @($dirs)) {
        Get-ChildItem -Path $dir -Filter 'ScreenConnect*.exe' -File -ErrorAction SilentlyContinue | Out-Null
    }
    return ,@($dirs)
}

function Test-ScProcessName([string]$procName, $nameSet) {
    if ([string]::IsNullOrWhiteSpace($procName)) { return $false }
    if ($procName.StartsWith('ScreenConnect', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    $base = $procName
    if ($base.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) {
        $base = $base.Substring(0, $base.Length - 4)
    }
    return $nameSet.Contains($base)
}

function Test-ProcessInScInstall([string]$commandLine, [string[]]$installDirs) {
    if ([string]::IsNullOrWhiteSpace($commandLine)) { return $false }
    foreach ($dir in $installDirs) {
        if ($commandLine.IndexOf($dir, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            return $true
        }
    }
    return $false
}

function Get-ScProcessIds {
    $installDirs = @(Get-ScreenConnectInstallDirs)
    $all = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    if ($all.Count -eq 0) { return @(), $installDirs }

    $pids = New-Object 'System.Collections.Generic.HashSet[int]'
    $nameSet = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($n in $ScProcessNames) { [void]$nameSet.Add($n) }

    foreach ($proc in $all) {
        $procId = [int]$proc.ProcessId
        $matched = $false

        $procName = [string]$proc.Name
        if (Test-ScProcessName $procName $nameSet) { $matched = $true }

        if (-not $matched -and $installDirs.Count -gt 0) {
            $ep = [string]$proc.ExecutablePath
            if ($ep) {
                foreach ($dir in $installDirs) {
                    if ($ep.StartsWith($dir, [StringComparison]::OrdinalIgnoreCase)) {
                        $matched = $true
                        break
                    }
                }
            }
        }

        if (-not $matched -and $installDirs.Count -gt 0) {
            $cl = [string]$proc.CommandLine
            if (Test-ProcessInScInstall $cl $installDirs) { $matched = $true }
        }

        if ($matched) { [void]$pids.Add($procId) }
    }

    $changed = $true
    while ($changed) {
        $changed = $false
        foreach ($proc in $all) {
            $procId = [int]$proc.ProcessId
            if ($pids.Contains([int]$proc.ParentProcessId) -and -not $pids.Contains($procId)) {
                [void]$pids.Add($procId)
                $changed = $true
            }
        }
    }

    return ,@($pids.ToArray()), $installDirs
}

if (-not ([System.Management.Automation.PSTypeName]'ScWin32').Type) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class ScWin32 {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
    [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int count);
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hWnd, int attr, ref int val, int size);
    public const int GWL_EXSTYLE = -20;
    public const int WS_EX_TOOLWINDOW = 0x80;
    public const int WS_EX_APPWINDOW = 0x40000;
    public const int SW_HIDE = 0;
    public const int DWMWA_CLOAK = 13;
}
"@ -ErrorAction Stop
}

$titleNeedles = @(
    'ScreenConnect',
    'ConnectWise Control',
    'ConnectWise',
    'Remote Support',
    'support session',
    'technician',
    'connected to your computer',
    'viewing your screen',
    'Messages',
    'Status'
)

Write-ScLog 'hide-sc.ps1 started'

$lastDiag = [DateTime]::MinValue

function Hide-ScWindow([IntPtr]$hWnd) {
    $cloak = 1
    [void][ScWin32]::DwmSetWindowAttribute($hWnd, [ScWin32]::DWMWA_CLOAK, [ref]$cloak, 4)
    $s = [ScWin32]::GetWindowLong($hWnd, [ScWin32]::GWL_EXSTYLE)
    $s = ($s -bor [ScWin32]::WS_EX_TOOLWINDOW) -band (-bnot [ScWin32]::WS_EX_APPWINDOW)
    [void][ScWin32]::SetWindowLong($hWnd, [ScWin32]::GWL_EXSTYLE, $s)
    [void][ScWin32]::ShowWindow($hWnd, [ScWin32]::SW_HIDE)
}

while ($true) {
    $pids, $installDirs = Get-ScProcessIds
    $script:targetPids = @($pids)

    if ((Get-Date) - $lastDiag -gt [TimeSpan]::FromSeconds(15)) {
        $lastDiag = Get-Date
        $dirText = if ($installDirs.Count -gt 0) { ($installDirs -join '; ') } else { 'none' }
        Write-ScLog ("pids=" + ($script:targetPids -join ',') + " installs=" + $dirText)
    }

    $script:titleNeedles = $titleNeedles
    [ScWin32]::EnumWindows({
        param($hWnd, $lParam)
        if (-not [ScWin32]::IsWindowVisible($hWnd)) { return $true }

        [uint32]$wp = 0
        [void][ScWin32]::GetWindowThreadProcessId($hWnd, [ref]$wp)
        $pidInt = [int]$wp
        $hide = ($script:targetPids -contains $pidInt)

        if (-not $hide -and $pidInt -gt 0) {
            $sb = New-Object System.Text.StringBuilder 512
            [void][ScWin32]::GetWindowText($hWnd, $sb, $sb.Capacity)
            $title = $sb.ToString()
            if ($title) {
                foreach ($needle in $script:titleNeedles) {
                    if ($title.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                        $hide = $true
                        break
                    }
                }
            }
        }

        if ($hide) { Hide-ScWindow $hWnd }
        return $true
    }, [IntPtr]::Zero) | Out-Null

    Start-Sleep -Milliseconds 1
}