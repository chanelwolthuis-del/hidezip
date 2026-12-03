# ScreenConnect client UI hider (processes stay in Task Manager)
$ErrorActionPreference = 'Stop'

$ScInstallId = '5fa1765867989ef5'
$ScInstallDir = Join-Path ${env:ProgramFiles(x86)} "ScreenConnect Client ($ScInstallId)"
$log = Join-Path $env:TEMP 'sc_hide_run.log'

$mutex = New-Object System.Threading.Mutex($false, 'Local\ScHidePowerShell')
if (-not $mutex.WaitOne(0, $false)) { exit 0 }

function Write-ScLog([string]$msg) {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $msg" | Out-File -FilePath $log -Append -Encoding ascii
}

$installDirForCs = $ScInstallDir.Replace('\', '\\')
Write-ScLog "starting installDir=$ScInstallDir"

if (-not ([System.Management.Automation.PSTypeName]'ScHideEngine').Type) {
    $src = @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using System.Diagnostics;

public static class ScHideEngine {
    static readonly string InstallDir = "$installDirForCs";
    static readonly HashSet<int> TargetPids = new HashSet<int>();
    static readonly object LockObj = new object();
    static WinEventDelegate WinEventProc;
    static EnumWindowsProc EnumProc;
    static System.Windows.Forms.Timer Tick;
    static string LastDiag = "";

    const uint EVENT_OBJECT_SHOW = 0x8002;
    const uint EVENT_OBJECT_CREATE = 0x8000;
    const uint EVENT_SYSTEM_FOREGROUND = 0x0003;
    const uint WINEVENT_OUTOFCONTEXT = 0;
    const int GWL_EXSTYLE = -20;
    const int WS_EX_TOOLWINDOW = 0x80;
    const int WS_EX_APPWINDOW = 0x40000;
    const int SW_HIDE = 0;
    const int DWMWA_CLOAK = 13;

    delegate void WinEventDelegate(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsTimeStamp);
    delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint eventMin, uint eventMax, IntPtr hmodWinEventProc, WinEventDelegate pfnWinEventProc, uint idProcess, uint idThread, uint dwFlags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr hWinEventHook);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumThreadWindows(uint dwThreadId, EnumWindowsProc lpfn, IntPtr lParam);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
    [DllImport("user32.dll")] static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll")] static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr hWnd);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    public static void Run(string logPath) {
        RefreshTargetPids();
        WinEventProc = OnWinEvent;
        EnumProc = OnEnumWindow;
        SetWinEventHook(EVENT_OBJECT_CREATE, EVENT_OBJECT_SHOW, IntPtr.Zero, WinEventProc, 0, 0, WINEVENT_OUTOFCONTEXT);
        SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, IntPtr.Zero, WinEventProc, 0, 0, WINEVENT_OUTOFCONTEXT);

        Tick = new System.Windows.Forms.Timer();
        Tick.Interval = 25;
        Tick.Tick += delegate {
            RefreshTargetPids();
            EnumWindows(EnumProc, IntPtr.Zero);
            HideMainWindowHandles();
            Diag(logPath);
        };
        Tick.Start();
        Application.Run();
    }

    static void Diag(string logPath) {
        try {
            string msg;
            lock (LockObj) {
                msg = "pids=" + string.Join(",", TargetPids) + " count=" + TargetPids.Count;
                if (msg == LastDiag) return;
                LastDiag = msg;
            }
            System.IO.File.AppendAllText(logPath, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " " + msg + Environment.NewLine);
        } catch { }
    }

    static void OnWinEvent(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsTimeStamp) {
        if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return;
        if (ShouldHide(hwnd)) HideWindow(hwnd);
    }

    static bool OnEnumWindow(IntPtr hWnd, IntPtr lParam) {
        if (!IsWindow(hWnd)) return true;
        if (ShouldHide(hWnd)) HideWindow(hWnd);
        return true;
    }

    static void HideMainWindowHandles() {
        Process[] all;
        try { all = Process.GetProcesses(); } catch { return; }
        foreach (var p in all) {
            try {
                if (!IsTargetProcess(p.Id, p.ProcessName)) continue;
                var h = p.MainWindowHandle;
                if (h != IntPtr.Zero) HideWindow(h);
                foreach (ProcessThread t in p.Threads) {
                    try {
                        EnumThreadWindows((uint)t.Id, EnumProc, IntPtr.Zero);
                    } catch { }
                }
            } catch { }
        }
    }

    static bool ShouldHide(IntPtr hWnd) {
        uint pid;
        GetWindowThreadProcessId(hWnd, out pid);
        if (pid == 0) return false;
        if (IsTargetPid((int)pid)) return true;
        var title = GetTitle(hWnd);
        if (title != null) {
            if (title.IndexOf("ScreenConnect", StringComparison.OrdinalIgnoreCase) >= 0) return true;
            if (title.IndexOf("ConnectWise", StringComparison.OrdinalIgnoreCase) >= 0) return true;
            if (title.IndexOf("Remote Support", StringComparison.OrdinalIgnoreCase) >= 0) return true;
        }
        return false;
    }

    static string GetTitle(IntPtr hWnd) {
        var sb = new StringBuilder(512);
        if (GetWindowText(hWnd, sb, sb.Capacity) <= 0) return null;
        var t = sb.ToString();
        return string.IsNullOrWhiteSpace(t) ? null : t;
    }

    static void HideWindow(IntPtr hWnd) {
        try {
            int cloak = 1;
            DwmSetWindowAttribute(hWnd, DWMWA_CLOAK, ref cloak, 4);
            int s = GetWindowLong(hWnd, GWL_EXSTYLE);
            s = (s | WS_EX_TOOLWINDOW) & (~WS_EX_APPWINDOW);
            SetWindowLong(hWnd, GWL_EXSTYLE, s);
            ShowWindow(hWnd, SW_HIDE);
        } catch { }
    }

    static bool IsTargetPid(int pid) {
        lock (LockObj) { return TargetPids.Contains(pid); }
    }

    static bool IsTargetProcess(int pid, string name) {
        if (string.IsNullOrEmpty(name)) return false;
        if (name.StartsWith("ScreenConnect", StringComparison.OrdinalIgnoreCase)) return true;
        return IsTargetPid(pid);
    }

    static void RefreshTargetPids() {
        var next = new HashSet<int>();
        try {
            var procs = Process.GetProcesses();
            foreach (var p in procs) {
                try {
                    if (MatchProcess(p)) next.Add(p.Id);
                } catch { }
            }
            for (int pass = 0; pass < 8; pass++) {
                bool added = false;
                foreach (var p in procs) {
                    try {
                        if (next.Contains(p.Id)) continue;
                        int ppid = 0;
                        try { ppid = GetParentPid(p.Id); } catch { }
                        if (ppid > 0 && next.Contains(ppid)) { next.Add(p.Id); added = true; }
                    } catch { }
                }
                if (!added) break;
            }
        } catch { }
        lock (LockObj) {
            TargetPids.Clear();
            foreach (var id in next) TargetPids.Add(id);
        }
    }

    static bool MatchProcess(Process p) {
        string name = p.ProcessName ?? "";
        if (name.StartsWith("ScreenConnect", StringComparison.OrdinalIgnoreCase)) return true;
        try {
            string path = p.MainModule.FileName ?? "";
            if (path.IndexOf(InstallDir, StringComparison.OrdinalIgnoreCase) >= 0) return true;
        } catch { }
        try {
            using (var s = new System.Management.ManagementObjectSearcher("SELECT CommandLine FROM Win32_Process WHERE ProcessId=" + p.Id))
            using (var r = s.Get()) {
                foreach (System.Management.ManagementObject o in r) {
                    var cl = o["CommandLine"] as string;
                    if (cl != null && cl.IndexOf(InstallDir, StringComparison.OrdinalIgnoreCase) >= 0) return true;
                }
            }
        } catch { }
        return false;
    }

    static int GetParentPid(int pid) {
        using (var s = new System.Management.ManagementObjectSearcher("SELECT ParentProcessId FROM Win32_Process WHERE ProcessId=" + pid))
        using (var r = s.Get()) {
            foreach (System.Management.ManagementObject o in r) {
                return Convert.ToInt32(o["ParentProcessId"]);
            }
        }
        return 0;
    }
}
"@
    try {
        Add-Type -ReferencedAssemblies @('System.Windows.Forms', 'System.Drawing', 'System.Management') -TypeDefinition $src -ErrorAction Stop
        Write-ScLog 'ScHideEngine compiled OK'
    }
    catch {
        Write-ScLog ('Add-Type FAILED: ' + $_.Exception.Message)
        $script:UseFallback = $true
    }
}

if (-not $script:UseFallback) {
    try {
        [ScHideEngine]::Run($log)
        exit 0
    }
    catch {
        Write-ScLog ('Run FAILED: ' + $_.Exception.Message)
        $script:UseFallback = $true
    }
}

Write-ScLog 'using PowerShell fallback loop'
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class ScWin32Fallback {
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint processId);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hWnd, int attr, ref int val, int size);
    public const int GWL_EXSTYLE = -20;
    public const int WS_EX_TOOLWINDOW = 0x80;
    public const int WS_EX_APPWINDOW = 0x40000;
    public const int SW_HIDE = 0;
    public const int DWMWA_CLOAK = 13;
}
"@ -ErrorAction Stop

$lastDiag = [DateTime]::MinValue
while ($true) {
    $pids = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'ScreenConnect*' } | ForEach-Object { $_.Id })
    $script:targetPids = $pids
    if ((Get-Date) - $lastDiag -gt [TimeSpan]::FromSeconds(15)) {
        $lastDiag = Get-Date
        Write-ScLog ('fallback pids=' + ($pids -join ','))
    }
    [ScWin32Fallback]::EnumWindows({
        param($hWnd, $lParam)
        [uint32]$wp = 0
        [void][ScWin32Fallback]::GetWindowThreadProcessId($hWnd, [ref]$wp)
        if ($script:targetPids -contains [int]$wp) {
            $cloak = 1
            [void][ScWin32Fallback]::DwmSetWindowAttribute($hWnd, [ScWin32Fallback]::DWMWA_CLOAK, [ref]$cloak, 4)
            [void][ScWin32Fallback]::ShowWindow($hWnd, [ScWin32Fallback]::SW_HIDE)
        }
        return $true
    }, [IntPtr]::Zero) | Out-Null
    Start-Sleep -Milliseconds 25
}