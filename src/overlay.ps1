# DSH desktop status ball + reminder panel (Windows PowerShell 5.1 + WPF).
# ASCII-only on purpose: localized strings live in ui/zh.json (UTF-8).
# Protocol on stdin/stdout: one JSON object per line.
#   stdin  <- config, state (with local-only rows), activation-result, ping
#   stdout -> ready, hidden, duplicate, activate-session
# Session ids and titles exist only in memory and on this private stdio pipe.
param()

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Core
Add-Type -AssemblyName System.Drawing

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class DshBallNative {
    [DllImport("user32.dll", SetLastError = true)] public static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll", SetLastError = true)] public static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SetProcessDPIAware();
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X; public int Y; }
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L; public int T; public int R; public int B; }
    [StructLayout(LayoutKind.Sequential)] public struct MONITORINFO { public uint cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT pt, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Auto)] public static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFO lpmi);
    [DllImport("user32.dll")] public static extern uint GetDpiForSystem();
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);
    public static bool CursorInWindow(IntPtr hWnd) {
        RECT r;
        if (!GetWindowRect(hWnd, out r)) return false;
        POINT p;
        if (!GetCursorPos(out p)) return false;
        return p.X >= r.L && p.X <= r.R && p.Y >= r.T && p.Y <= r.B;
    }
    public static int CursorX() { POINT p; if (!GetCursorPos(out p)) return 0; return p.X; }
    public static int CursorY() { POINT p; if (!GetCursorPos(out p)) return 0; return p.Y; }
    [DllImport("user32.dll")] public static extern uint GetDoubleClickTime();
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int nIndex);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);
    [DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern IntPtr SetFocus(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
    public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr hWnd, uint command);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextLength(IntPtr hWnd);
    [StructLayout(LayoutKind.Sequential)] public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
    [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
    public static uint LastInputTick() {
        LASTINPUTINFO info = new LASTINPUTINFO();
        info.cbSize = (uint)System.Runtime.InteropServices.Marshal.SizeOf(info);
        GetLastInputInfo(ref info);
        return info.dwTime;
    }
    public static IntPtr FindMainWindow(uint pid) {
        if (pid == 0) return IntPtr.Zero;
        IntPtr best = IntPtr.Zero;
        long bestArea = 0;
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            uint wp;
            GetWindowThreadProcessId(h, out wp);
            if (wp != pid) return true;
            if (GetWindow(h, 4) != IntPtr.Zero) return true;
            if (GetWindowTextLength(h) == 0) return true;
            RECT r;
            if (!GetWindowRect(h, out r)) return true;
            long area = (long)(r.R - r.L) * (r.B - r.T);
            if (area > bestArea) { bestArea = area; best = h; }
            return true;
        }, IntPtr.Zero);
        return best;
    }
    public static bool IsForegroundProcess(uint pid) {
        if (pid == 0) return false;
        IntPtr fg = GetForegroundWindow();
        if (fg == IntPtr.Zero) return false;
        uint fp;
        GetWindowThreadProcessId(fg, out fp);
        return fp == pid;
    }
    public static bool ActivateWindow(IntPtr h) {
        if (h == IntPtr.Zero) return false;
        IntPtr fg = GetForegroundWindow();
        // DSH can already be foreground. Calling ShowWindow on the visible,
        // maximized Electron window in that state hides it (it disappears from
        // the desktop like a minimize). Only restore a window that is actually
        // minimized or hidden; an already-foreground window needs no changes.
        if (fg == h && IsWindowVisible(h) && !IsIconic(h)) return true;
        if (IsIconic(h) || !IsWindowVisible(h)) ShowWindow(h, 9);
        uint pid;
        uint targetThread = GetWindowThreadProcessId(h, out pid);
        uint fgThread = fg == IntPtr.Zero ? 0 : GetWindowThreadProcessId(fg, out pid);
        uint current = GetCurrentThreadId();
        bool a1 = targetThread != 0 && AttachThreadInput(current, targetThread, true);
        bool a2 = fgThread != 0 && fgThread != current && AttachThreadInput(current, fgThread, true);
        try {
            BringWindowToTop(h);
            SetForegroundWindow(h);
            SetFocus(h);
        } finally {
            if (a2) AttachThreadInput(current, fgThread, false);
            if (a1) AttachThreadInput(current, targetThread, false);
        }
        return GetForegroundWindow() == h;
    }
    [DllImport("user32.dll", SetLastError = true)] private static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint desiredAccess);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool CloseDesktop(IntPtr desktop);
    public static bool IsWorkstationLocked() {
        IntPtr d = OpenInputDesktop(0, false, 0x0100);
        if (d == IntPtr.Zero) return true;
        CloseDesktop(d);
        return false;
    }
}
"@

try {
    if (-not [DshBallNative]::SetProcessDpiAwarenessContext([IntPtr](-4))) {
        [DshBallNative]::SetProcessDPIAware() | Out-Null
    }
} catch { }

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$AssetDir = Join-Path (Split-Path -Parent $ScriptDir) 'assets'
$StateDir = Join-Path $env:USERPROFILE '.dsh\desktop-ball'
$StateFile = Join-Path $StateDir 'state.json'
$LogFile = Join-Path $StateDir 'overlay.log'
$UiFile = Join-Path $ScriptDir 'ui\zh.json'
. (Join-Path $ScriptDir 'dock.ps1')

if (-not (Test-Path -LiteralPath $StateDir)) {
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
}

function Write-Log([string]$message) {
    try {
        if ((Test-Path -LiteralPath $LogFile) -and ((Get-Item -LiteralPath $LogFile).Length -gt 262144)) {
            Move-Item -LiteralPath $LogFile -Destination ($LogFile + '.old') -Force
        }
        $line = "{0} {1}" -f ([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss.fff')), $message
        [System.IO.File]::AppendAllText($LogFile, $line + "`r`n", [System.Text.Encoding]::UTF8)
    } catch { }
}

function Write-Stdout([string]$line) {
    try {
        [Console]::Out.WriteLine($line)
        [Console]::Out.Flush()
    } catch { }
}

function Read-Ui {
    $raw = [System.IO.File]::ReadAllText($UiFile, [System.Text.Encoding]::UTF8)
    return ($raw | ConvertFrom-Json)
}

function Test-Number($v) {
    if ($null -eq $v) { return $false }
    try {
        $d = [double]$v
        return (-not [double]::IsNaN($d)) -and (-not [double]::IsInfinity($d))
    } catch { return $false }
}

# ---------------------------------------------------------------- single instance
$script:createdNew = $false
$script:mutex = New-Object System.Threading.Mutex($true, 'Local\DshDesktopBallOverlay', [ref]$script:createdNew)
if (-not $script:createdNew) {
    Write-Stdout '{"type":"duplicate"}'
    exit 3
}

try {
    $script:ui = Read-Ui
} catch {
    Write-Log "cannot read ui strings: $($_.Exception.Message)"
    exit 4
}

try {
    $script:saved = $null
    if (Test-Path -LiteralPath $StateFile) {
        $j = [System.IO.File]::ReadAllText($StateFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ((Test-Number $j.x) -and (Test-Number $j.y)) {
            $savedDock = ''
            if ($null -ne $j.dock) { $savedDock = Normalize-DockSide ([string]$j.dock) }
            $savedCollapsed = ($j.collapsed -eq $true)
            $script:saved = @{ x = [double]$j.x; y = [double]$j.y; dock = $savedDock; collapsed = $savedCollapsed }
        }
    }
} catch {
    Write-Log "cannot read state file: $($_.Exception.Message)"
    $script:saved = $null
}

# ---------------------------------------------------------------- state
$script:size = 50
$script:opacityValue = 0.6
$script:showCount = $true
$script:showBubble = $true
$script:edgeSnap = $true
$script:reminderEnabled = $true
$script:suppressCurrentSession = $false
$script:currentSessionId = ''
$script:notifyWaiting = $true
$script:notifyError = $true
$script:notifyCompleted = $true
$script:reminderDuration = 10
$script:dshPid = 0
$script:pad = 12
$script:margin = 16
$script:gap = 10
$script:panelPad = 24
$script:panelRailPad = 10
$script:panelWidth = 352
$script:panelCardHeight = 300
$script:overflowTotal = 0
$script:ballHostSize = 0
$script:badgeText = ''
$script:lastBadgeShown = $null
$script:W = 0
$script:baseLeft = 0.0
$script:baseTop = 0.0
$script:tone = ''
$script:toneCfg = $null
$script:snapshot = $null
$script:currentRows = @()
$script:renderedRowsKey = ''
$script:panelOpen = $false
$script:panelMode = ''
$script:pinnedFromMode = ''
$script:pinnedAutoRemainingMs = -1.0
$script:panelHover = $false
$script:pointerOnBall = $false
$script:ballHover = $false
$script:hasShown = $false
$script:hwnd = [IntPtr]::Zero
$script:panelHwnd = [IntPtr]::Zero
$script:hideTimer = $null
$script:pointerTimer = $null
$script:pollTimer = $null
$script:previewTimer = $null
$script:singleTimer = $null
$script:activationTimer = $null
$script:dockTimer = $null
$script:snapTimer = $null
$script:guideHideTimer = $null
$script:positionLocked = $false
$script:dragging = $false
$script:dockSide = ''
$script:dockPreviewSide = ''
$script:dockGuideShown = $false
$script:snapAnim = $null
$script:barAnim = $null
$script:barTimer = $null
$script:collapsed = $false
$script:barW = 21.0
$script:barH = 70.0
$script:barDockGap = 3.0
$script:barHitHalfW = 30.0
$script:barHorizontal = $false
$script:lastBarBadgeShown = $null
$script:barTone = ''
$script:barWork = $null
$script:labelShown = $false
$script:dockBadgeRect = $null
$script:lastActivityText = ''
$script:rowTimeSlots = [System.Collections.ArrayList]::new()
$script:previewLeaveSince = [DateTime]::MinValue
$script:panelTheme = 'light'
$script:notificationsPaused = $false
$script:sessionLocked = $false
$script:menuOpen = $false
$script:activating = $false
$script:activeRequestId = ''
$script:footerError = ''
$script:seenReminders = @{}
$script:firstSnapshot = $true
$script:autoRemainingMs = -1.0
$script:autoLastTick = [DateTime]::MinValue
$script:panelInteractiveAt = [DateTime]::MinValue
$script:waitForInteraction = $false
$script:autoWaitingForInteraction = $false
$script:interactionBaseline = 0
$script:soundEnabled = $false
$script:soundWaiting = 'soft'
$script:soundError = 'alert'
$script:soundCompleted = 'ding'
$script:soundPlayers = [System.Collections.ArrayList]::new()
$script:clearingNotifications = $false
$script:pressActive = $false
$script:didDrag = $false
$script:pressX = 0
$script:pressY = 0
$script:lastClickTicks = 0L
$script:lastClickX = 0
$script:lastClickY = 0

# ---------------------------------------------------------------- ball XAML
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="DSH Desktop Ball" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ShowActivated="False" ResizeMode="NoResize"
        SizeToContent="Manual" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Resources>
    <RadialGradientBrush x:Key="BallBrushActive" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#C2EBFCFF" Offset="0"/><GradientStop Color="#AC9FE8FF" Offset="0.06"/><GradientStop Color="#9755B6FF" Offset="0.14"/><GradientStop Color="#A22478F2" Offset="0.24"/><GradientStop Color="#B71654BC" Offset="0.34"/><GradientStop Color="#C20F3E92" Offset="0.46"/><GradientStop Color="#C60E3170" Offset="0.62"/><GradientStop Color="#B7092256" Offset="0.80"/><GradientStop Color="#81071A3C" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushIdle" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#C2EDF7FE" Offset="0"/><GradientStop Color="#ACB9D8EE" Offset="0.07"/><GradientStop Color="#977FB2D6" Offset="0.18"/><GradientStop Color="#A24F78AC" Offset="0.30"/><GradientStop Color="#B7315C96" Offset="0.42"/><GradientStop Color="#C222447C" Offset="0.56"/><GradientStop Color="#B7163266" Offset="0.75"/><GradientStop Color="#810E2448" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushError" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#C2FFF1EC" Offset="0"/><GradientStop Color="#ACFFD4CC" Offset="0.06"/><GradientStop Color="#97FF9E9A" Offset="0.15"/><GradientStop Color="#A2F75B65" Offset="0.26"/><GradientStop Color="#B0CA3147" Offset="0.38"/><GradientStop Color="#C2941E33" Offset="0.50"/><GradientStop Color="#C66E1730" Offset="0.66"/><GradientStop Color="#B7410C20" Offset="0.85"/><GradientStop Color="#81260610" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushActiveSolid" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#FFEBFCFF" Offset="0"/><GradientStop Color="#FF9FE8FF" Offset="0.06"/><GradientStop Color="#FF4BB0FF" Offset="0.14"/><GradientStop Color="#FF2476F2" Offset="0.24"/><GradientStop Color="#FF1755C2" Offset="0.34"/><GradientStop Color="#FF103C8E" Offset="0.46"/><GradientStop Color="#FF0D2E66" Offset="0.62"/><GradientStop Color="#FF0A2050" Offset="0.80"/><GradientStop Color="#FF081636" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushIdleSolid" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#FFECF5FD" Offset="0"/><GradientStop Color="#FFBED2E8" Offset="0.07"/><GradientStop Color="#FF85A0C4" Offset="0.18"/><GradientStop Color="#FF546F98" Offset="0.30"/><GradientStop Color="#FF36517A" Offset="0.42"/><GradientStop Color="#FF263D5C" Offset="0.56"/><GradientStop Color="#FF1A2D46" Offset="0.75"/><GradientStop Color="#FF101E33" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushErrorSolid" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#FFFFF0EB" Offset="0"/><GradientStop Color="#FFFFD3CB" Offset="0.06"/><GradientStop Color="#FFFF9E9A" Offset="0.15"/><GradientStop Color="#FFF75B65" Offset="0.26"/><GradientStop Color="#FFCA2F3D" Offset="0.38"/><GradientStop Color="#FF941A2B" Offset="0.50"/><GradientStop Color="#FF6E1320" Offset="0.66"/><GradientStop Color="#FF410A14" Offset="0.85"/><GradientStop Color="#FF26050C" Offset="1"/>
    </RadialGradientBrush>
    <LinearGradientBrush x:Key="RimBrush" StartPoint="0.12,0.08" EndPoint="0.88,0.95">
      <GradientStop Color="#E6FFFFFF" Offset="0"/><GradientStop Color="#33E0F2FF" Offset="0.5"/><GradientStop Color="#00FFFFFF" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushIdle" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#F0E9EEF4" Offset="0"/><GradientStop Color="#E0D6DDE7" Offset="0.11"/><GradientStop Color="#D1BCC5D3" Offset="0.27"/>
      <GradientStop Color="#DB96A1B3" Offset="0.46"/><GradientStop Color="#E879879D" Offset="0.67"/><GradientStop Color="#F2657289" Offset="0.86"/><GradientStop Color="#F258647D" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushIdleSolid" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#FFE9EEF4" Offset="0"/><GradientStop Color="#FFDBE1EA" Offset="0.11"/><GradientStop Color="#FFC3CCD9" Offset="0.27"/>
      <GradientStop Color="#FF9EA9BC" Offset="0.46"/><GradientStop Color="#FF8391A8" Offset="0.67"/><GradientStop Color="#FF6E7C94" Offset="0.86"/><GradientStop Color="#FF61707F" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushThinking" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#F0EBFCFF" Offset="0"/><GradientStop Color="#E69FE8FF" Offset="0.10"/><GradientStop Color="#D94BB0FF" Offset="0.25"/>
      <GradientStop Color="#EB2476F2" Offset="0.45"/><GradientStop Color="#F01A53B4" Offset="0.65"/><GradientStop Color="#F012377F" Offset="0.84"/><GradientStop Color="#F30D2756" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushThinkingSolid" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#FFEDFCFF" Offset="0"/><GradientStop Color="#FFA8ECFF" Offset="0.10"/><GradientStop Color="#FF58B9FF" Offset="0.25"/>
      <GradientStop Color="#FF2479F5" Offset="0.45"/><GradientStop Color="#FF1A56C6" Offset="0.65"/><GradientStop Color="#FF123A85" Offset="0.84"/><GradientStop Color="#FF0C265C" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushTool" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#F0E6FFFC" Offset="0"/><GradientStop Color="#E695FFF2" Offset="0.10"/><GradientStop Color="#D932EFDC" Offset="0.25"/>
      <GradientStop Color="#EB0FC5C6" Offset="0.45"/><GradientStop Color="#F00E8F9B" Offset="0.65"/><GradientStop Color="#F00B6377" Offset="0.84"/><GradientStop Color="#F0084059" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushToolSolid" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#FFE6FFFC" Offset="0"/><GradientStop Color="#FF95FFF2" Offset="0.10"/><GradientStop Color="#FF32EFDC" Offset="0.25"/>
      <GradientStop Color="#FF0FC5C6" Offset="0.45"/><GradientStop Color="#FF0E8F9B" Offset="0.65"/><GradientStop Color="#FF0B6377" Offset="0.84"/><GradientStop Color="#FF084059" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushSubagent" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#F0F6EFFF" Offset="0"/><GradientStop Color="#E6E1D3FF" Offset="0.10"/><GradientStop Color="#D9B28DFF" Offset="0.25"/>
      <GradientStop Color="#EB7F49F8" Offset="0.45"/><GradientStop Color="#F04D28DE" Offset="0.65"/><GradientStop Color="#F02D16B4" Offset="0.84"/><GradientStop Color="#F01F0E96" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushSubagentSolid" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#FFF6EFFF" Offset="0"/><GradientStop Color="#FFE1D3FF" Offset="0.10"/><GradientStop Color="#FFB28DFF" Offset="0.25"/>
      <GradientStop Color="#FF7F49F8" Offset="0.45"/><GradientStop Color="#FF4D28DE" Offset="0.65"/><GradientStop Color="#FF2D16B4" Offset="0.84"/><GradientStop Color="#FF1F0E96" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushWaiting" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#F0FFF8E8" Offset="0"/><GradientStop Color="#E6FFE7B0" Offset="0.10"/><GradientStop Color="#D9FFC352" Offset="0.25"/>
      <GradientStop Color="#EBFF9D1F" Offset="0.45"/><GradientStop Color="#F0EE7E1A" Offset="0.65"/><GradientStop Color="#F0D65E17" Offset="0.84"/><GradientStop Color="#F0A03E14" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushWaitingSolid" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#FFFFF8E8" Offset="0"/><GradientStop Color="#FFFFE7B0" Offset="0.10"/><GradientStop Color="#FFFFC352" Offset="0.25"/>
      <GradientStop Color="#FFFF9D1F" Offset="0.45"/><GradientStop Color="#FFEE7E1A" Offset="0.65"/><GradientStop Color="#FFD65E17" Offset="0.84"/><GradientStop Color="#FFA03E14" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushError" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#F0FFF0EB" Offset="0"/><GradientStop Color="#E6FFD3CB" Offset="0.10"/><GradientStop Color="#D9FFA6A0" Offset="0.25"/>
      <GradientStop Color="#EBF76069" Offset="0.45"/><GradientStop Color="#F0D43C4C" Offset="0.65"/><GradientStop Color="#F0982836" Offset="0.84"/><GradientStop Color="#F0681D2C" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BarBrushErrorSolid" StartPoint="0.12,0" EndPoint="0.88,1">
      <GradientStop Color="#FFFFF0EB" Offset="0"/><GradientStop Color="#FFFFD3CB" Offset="0.10"/><GradientStop Color="#FFFFA6A0" Offset="0.25"/>
      <GradientStop Color="#FFF76069" Offset="0.45"/><GradientStop Color="#FFD43C4C" Offset="0.65"/><GradientStop Color="#FF982836" Offset="0.84"/><GradientStop Color="#FF681D2C" Offset="1"/>
    </LinearGradientBrush>
  </Window.Resources>
  <Canvas x:Name="Root" Background="{x:Null}">
    <Grid x:Name="BallHost" Background="{x:Null}">
      <Grid.RenderTransform><TransformGroup><ScaleTransform x:Name="HoverScale"/><ScaleTransform x:Name="BreathScale"/><ScaleTransform x:Name="DockSquashScale"/><TranslateTransform x:Name="Shake"/></TransformGroup></Grid.RenderTransform>
      <Grid x:Name="GlassVisual">
      <Ellipse x:Name="Ball" HorizontalAlignment="Center" VerticalAlignment="Center" Fill="{StaticResource BallBrushActive}">
        <Ellipse.Effect><DropShadowEffect Color="#3AA8FF" BlurRadius="26" ShadowDepth="0" Opacity="0.6"/></Ellipse.Effect>
      </Ellipse>
      <Ellipse x:Name="Ring" HorizontalAlignment="Center" VerticalAlignment="Center" StrokeThickness="2.4" StrokeDashCap="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round">
        <Ellipse.RenderTransform><RotateTransform x:Name="RingRotate"/></Ellipse.RenderTransform>
      </Ellipse>
      <Viewbox x:Name="GlassLayer" Stretch="Uniform" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False">
        <Canvas Width="100" Height="100">
          <Canvas.Clip><EllipseGeometry Center="50,50" RadiusX="48.5" RadiusY="48.5"/></Canvas.Clip>
          <Ellipse Canvas.Left="0" Canvas.Top="0" Width="100" Height="100">
            <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#00FFFFFF" Offset="0.66"/><GradientStop Color="#1FFFFFFF" Offset="0.86"/><GradientStop Color="#80FFFFFF" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
          </Ellipse>
          <Ellipse Canvas.Left="22" Canvas.Top="62" Width="56" Height="28" Opacity="0.30">
            <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#59001A33" Offset="0"/><GradientStop Color="#00001A33" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
          </Ellipse>
          <Ellipse Canvas.Left="30" Canvas.Top="68" Width="34" Height="14" Opacity="0.50">
            <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#B3FFFFFF" Offset="0"/><GradientStop Color="#00FFFFFF" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
          </Ellipse>
          <Ellipse Canvas.Left="15" Canvas.Top="6" Width="70" Height="36" Opacity="0.85">
            <Ellipse.Fill><LinearGradientBrush StartPoint="0.5,0" EndPoint="0.5,1"><GradientStop Color="#B8FFFFFF" Offset="0"/><GradientStop Color="#3DFFFFFF" Offset="0.55"/><GradientStop Color="#00FFFFFF" Offset="1"/></LinearGradientBrush></Ellipse.Fill>
            <Ellipse.RenderTransform><RotateTransform Angle="-16" CenterX="35" CenterY="18"/></Ellipse.RenderTransform>
          </Ellipse>
          <Ellipse Canvas.Left="27" Canvas.Top="14" Width="17" Height="9" Opacity="0.9">
            <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#F2FFFFFF" Offset="0"/><GradientStop Color="#00FFFFFF" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
            <Ellipse.RenderTransform><RotateTransform Angle="-24" CenterX="8.5" CenterY="4.5"/></Ellipse.RenderTransform>
          </Ellipse>
          <Path Data="M 8,50 A 42,42 0 0 1 47,8" Stroke="#E6EDF8FF" StrokeThickness="2.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
          <Path Data="M 91.5,56 A 42,42 0 0 1 58,90.7" Stroke="#668FD0FF" StrokeThickness="1.3" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
        </Canvas>
      </Viewbox>
      <Ellipse x:Name="Rim" HorizontalAlignment="Center" VerticalAlignment="Center" Stroke="{StaticResource RimBrush}" StrokeThickness="1.2" IsHitTestVisible="False"/>
      <Path x:Name="Logo" HorizontalAlignment="Center" VerticalAlignment="Center" Stretch="Uniform" IsHitTestVisible="False" Opacity="0.85" Stroke="#C8FFFFFF" StrokeThickness="0.8">
        <Path.Fill><LinearGradientBrush StartPoint="0.12,0.05" EndPoint="0.88,0.95"><GradientStop Color="#F2FAFF" Offset="0"/><GradientStop Color="#C6E2FF" Offset="0.42"/><GradientStop Color="#9CCBFF" Offset="1"/></LinearGradientBrush></Path.Fill>
        <Path.Effect><DropShadowEffect Color="#03102E" BlurRadius="4" ShadowDepth="0.6" Opacity="0.28"/></Path.Effect>
        <Path.RenderTransform><TranslateTransform x:Name="LogoBob"/></Path.RenderTransform>
      </Path>
      </Grid>
      <Border x:Name="CountBadge" HorizontalAlignment="Right" VerticalAlignment="Top" Visibility="Collapsed" IsHitTestVisible="False" BorderThickness="1" SnapsToDevicePixels="True" RenderTransformOrigin="0.5,0.5">
        <Border.RenderTransform><ScaleTransform x:Name="BadgePopScale"/></Border.RenderTransform>
        <Border.Background>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#FF173153" Offset="0"/><GradientStop Color="#FF0A1A30" Offset="1"/>
          </LinearGradientBrush>
        </Border.Background>
        <Border.BorderBrush>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#B8FFFFFF" Offset="0"/><GradientStop Color="#42FFFFFF" Offset="0.55"/><GradientStop Color="#22000000" Offset="1"/>
          </LinearGradientBrush>
        </Border.BorderBrush>
        <Border.Effect><DropShadowEffect Color="#020816" BlurRadius="6" ShadowDepth="1.2" Opacity="0.55" Direction="270"/></Border.Effect>
        <TextBlock x:Name="CountText" Text="" FontFamily="Segoe UI, Microsoft YaHei UI" FontWeight="SemiBold" Foreground="#FFFFFFFF" HorizontalAlignment="Center" VerticalAlignment="Center" TextOptions.TextFormattingMode="Display"/>
      </Border>
      <Ellipse x:Name="HitBall" HorizontalAlignment="Center" VerticalAlignment="Center" Fill="Transparent" Cursor="SizeAll"/>
    </Grid>
    <Canvas x:Name="BarHost" Width="8" Height="76" Visibility="Collapsed" Background="Transparent">
      <Canvas.RenderTransform><TransformGroup><ScaleTransform x:Name="BarMorphScale"/><ScaleTransform x:Name="BarHoverScale"/></TransformGroup></Canvas.RenderTransform>
      <Canvas x:Name="BarGlassVisual" Width="8" Height="76" Opacity="0.6">
        <Canvas.RenderTransform><RotateTransform x:Name="BarGlassRotate" Angle="0" CenterX="4" CenterY="38"/></Canvas.RenderTransform>
        <Border x:Name="BarBody" Width="8" Height="76" CornerRadius="4" Background="{StaticResource BarBrushIdle}">
          <Border.Effect><DropShadowEffect x:Name="BarShadow" Color="#6C8DC2" BlurRadius="14" ShadowDepth="0" Opacity="0.5"/></Border.Effect>
        </Border>
        <Canvas x:Name="BarGloss" Width="8" Height="76" ClipToBounds="True">
          <Ellipse x:Name="BarTopGlint" Canvas.Left="1.7" Canvas.Top="1.5" Width="4.6" Height="22">
            <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#CCFFFFFF" Offset="0"/><GradientStop Color="#40FFFFFF" Offset="0.55"/><GradientStop Color="#00FFFFFF" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
            <Ellipse.RenderTransform><RotateTransform Angle="-8" CenterX="2.3" CenterY="11"/></Ellipse.RenderTransform>
          </Ellipse>
          <Border x:Name="BarSideLight" Canvas.Left="1.8" Canvas.Top="10" Width="1.4" Height="35" CornerRadius="0.7" Opacity="0.8">
            <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#00FFFFFF" Offset="0"/><GradientStop Color="#D9FFFFFF" Offset="0.28"/><GradientStop Color="#66FFFFFF" Offset="0.7"/><GradientStop Color="#00FFFFFF" Offset="1"/></LinearGradientBrush></Border.Background>
          </Border>
          <Ellipse x:Name="BarBottomCaustic" Canvas.Left="1.6" Canvas.Top="55" Width="4.8" Height="16.5" Opacity="0.62">
            <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#AAF4FAFF" Offset="0"/><GradientStop Color="#00D8ECFF" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
          </Ellipse>
          <Border x:Name="BarFlow" Canvas.Left="1.7" Canvas.Top="0" Width="4.6" Height="27" CornerRadius="2.3" Opacity="0.0" IsHitTestVisible="False">
            <Border.RenderTransform><TranslateTransform x:Name="BarFlowShift"/></Border.RenderTransform>
          </Border>
        </Canvas>
        <Border x:Name="BarRimOuter" Width="8" Height="76" CornerRadius="4" BorderThickness="1.6" IsHitTestVisible="False">
          <Border.BorderBrush><LinearGradientBrush StartPoint="0.1,0" EndPoint="0.9,1"><GradientStop Color="#4D000000" Offset="0"/><GradientStop Color="#2E000000" Offset="0.5"/><GradientStop Color="#3D000000" Offset="1"/></LinearGradientBrush></Border.BorderBrush>
        </Border>
        <Border x:Name="BarRim" Width="8" Height="76" CornerRadius="4" BorderThickness="0.9" IsHitTestVisible="False">
          <Border.BorderBrush><LinearGradientBrush StartPoint="0.1,0" EndPoint="0.9,1"><GradientStop Color="#F2FFFFFF" Offset="0"/><GradientStop Color="#66E0F4FF" Offset="0.5"/><GradientStop Color="#22FFFFFF" Offset="1"/></LinearGradientBrush></Border.BorderBrush>
        </Border>
      </Canvas>
      <Border x:Name="BarHit" Canvas.Left="-27" Canvas.Top="-8" Width="62" Height="92" Background="Transparent" Cursor="SizeAll"/>
    </Canvas>
  </Canvas>
</Window>
'@

# ---------------------------------------------------------------- dock counter label XAML
# A separate click-through topmost surface carries the transparent side badge.
# A separate window lets the label extend inward beyond the ball's compact
# window bounds on either edge without changing any drag geometry.
$labelXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="DSH Desktop Ball Dock Label" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ShowActivated="False" Focusable="False" IsHitTestVisible="False"
        ResizeMode="NoResize" WindowStartupLocation="Manual" SizeToContent="Manual"
        UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Canvas x:Name="DockLabelCanvas" Background="Transparent" IsHitTestVisible="False">
    <Border x:Name="DockBadgeRing" Width="28" Height="75" Canvas.Left="8" Canvas.Top="8"
            Background="Transparent" BorderThickness="1" IsHitTestVisible="False"
            UseLayoutRounding="True" SnapsToDevicePixels="True">
      <Border.BorderBrush>
        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
          <GradientStop Color="#F2FFFFFF" Offset="0"/>
          <GradientStop Color="#B3FFFFFF" Offset="0.34"/>
          <GradientStop Color="#66DDF4FF" Offset="0.66"/>
          <GradientStop Color="#80FFFFFF" Offset="1"/>
        </LinearGradientBrush>
      </Border.BorderBrush>
      <Border.Effect><DropShadowEffect Color="#06101F" BlurRadius="4" ShadowDepth="0" Opacity="0.75"/></Border.Effect>
    </Border>
    <TextBlock x:Name="DockCountText" Text="" Canvas.Left="16" Canvas.Top="13" IsHitTestVisible="False"
               FontFamily="Microsoft YaHei UI, Segoe UI" FontWeight="SemiBold" FontSize="12.5" TextAlignment="Center"
               LineHeight="16.2" LineStackingStrategy="BlockLineHeight" Foreground="#FFFFFFFF"
               TextOptions.TextFormattingMode="Display" UseLayoutRounding="True">
      <TextBlock.Effect><DropShadowEffect Color="#04101F" BlurRadius="6.5" ShadowDepth="1.5" Opacity="1" Direction="270"/></TextBlock.Effect>
    </TextBlock>
  </Canvas>
</Window>
'@

# ---------------------------------------------------------------- docking guide XAML
# Non-activating, click-through glass feedback shown only while dragging.
# The rail lives on the screen edge; the hint pill floats beside the ball.
$guideXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="DSH Desktop Ball Dock Guide" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ShowActivated="False" Focusable="False" IsHitTestVisible="False"
        ResizeMode="NoResize" WindowStartupLocation="Manual" SizeToContent="Manual"
        UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Resources>
    <LinearGradientBrush x:Key="RailVertical" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#00D8F3FF" Offset="0"/><GradientStop Color="#66A7E8FF" Offset="0.14"/>
      <GradientStop Color="#F2FFFFFF" Offset="0.5"/><GradientStop Color="#66A7E8FF" Offset="0.86"/><GradientStop Color="#00D8F3FF" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="RailHorizontal" StartPoint="0,0" EndPoint="1,0">
      <GradientStop Color="#00D8F3FF" Offset="0"/><GradientStop Color="#66A7E8FF" Offset="0.14"/>
      <GradientStop Color="#F2FFFFFF" Offset="0.5"/><GradientStop Color="#66A7E8FF" Offset="0.86"/><GradientStop Color="#00D8F3FF" Offset="1"/>
    </LinearGradientBrush>
  </Window.Resources>
  <Canvas x:Name="GuideCanvas" Background="Transparent" IsHitTestVisible="False">
    <Canvas x:Name="GuideLayer" Opacity="0" IsHitTestVisible="False">
      <Border x:Name="RailLeft" Width="3" Height="120" CornerRadius="1.5" Background="{StaticResource RailVertical}" Visibility="Collapsed" IsHitTestVisible="False">
        <Border.Effect><DropShadowEffect Color="#67D3FF" BlurRadius="18" ShadowDepth="0" Opacity="0.95"/></Border.Effect>
      </Border>
      <Border x:Name="RailRight" Width="3" Height="120" CornerRadius="1.5" Background="{StaticResource RailVertical}" Visibility="Collapsed" IsHitTestVisible="False">
        <Border.Effect><DropShadowEffect Color="#67D3FF" BlurRadius="18" ShadowDepth="0" Opacity="0.95"/></Border.Effect>
      </Border>
      <Border x:Name="RailTop" Width="120" Height="3" CornerRadius="1.5" Background="{StaticResource RailHorizontal}" Visibility="Collapsed" IsHitTestVisible="False">
        <Border.Effect><DropShadowEffect Color="#67D3FF" BlurRadius="18" ShadowDepth="0" Opacity="0.95"/></Border.Effect>
      </Border>
      <Border x:Name="RailBottom" Width="120" Height="3" CornerRadius="1.5" Background="{StaticResource RailHorizontal}" Visibility="Collapsed" IsHitTestVisible="False">
        <Border.Effect><DropShadowEffect Color="#67D3FF" BlurRadius="18" ShadowDepth="0" Opacity="0.95"/></Border.Effect>
      </Border>
      <Border x:Name="HintPill" Height="36" CornerRadius="18" Padding="13,0,15,0" BorderThickness="1" Visibility="Collapsed" IsHitTestVisible="False">
        <Border.Background>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#F21B375D" Offset="0"/><GradientStop Color="#F00C203D" Offset="1"/>
          </LinearGradientBrush>
        </Border.Background>
        <Border.BorderBrush>
          <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
            <GradientStop Color="#CCFFFFFF" Offset="0"/><GradientStop Color="#4D8FCBFF" Offset="0.55"/><GradientStop Color="#3354A4E8" Offset="1"/>
          </LinearGradientBrush>
        </Border.BorderBrush>
        <Border.Effect><DropShadowEffect Color="#04152F" BlurRadius="18" ShadowDepth="4" Opacity="0.40" Direction="270"/></Border.Effect>
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <Grid Width="16" Height="16" Margin="0,0,8,0" VerticalAlignment="Center">
            <Ellipse Width="16" Height="16">
              <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#99A7EAFF" Offset="0"/><GradientStop Color="#0067D3FF" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
            </Ellipse>
            <Ellipse Width="8" Height="8" HorizontalAlignment="Center" VerticalAlignment="Center">
              <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#FFFFFFFF" Offset="0"/><GradientStop Color="#FFBCEBFF" Offset="0.42"/><GradientStop Color="#FF4FB7FF" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
            </Ellipse>
          </Grid>
          <TextBlock x:Name="HintText" Text="" FontFamily="Microsoft YaHei UI, Segoe UI" FontSize="12.5" FontWeight="SemiBold"
                     Foreground="#FFF7FBFF" VerticalAlignment="Center" TextOptions.TextFormattingMode="Display"/>
        </StackPanel>
      </Border>
    </Canvas>
  </Canvas>
</Window>
'@

# ---------------------------------------------------------------- panel XAML
$panelXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="DSH Desktop Ball Panel" Width="400" Height="320"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ShowActivated="False" ResizeMode="NoResize"
        WindowStartupLocation="Manual" SizeToContent="Manual"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display" Focusable="False">
  <Canvas x:Name="PanelCanvas" Background="Transparent">
    <Border x:Name="PanelCard" Canvas.Left="24" Canvas.Top="24" Width="352" Height="300"
            CornerRadius="28" BorderThickness="1.2" Background="Transparent" SnapsToDevicePixels="True">
      <Border.Effect><DropShadowEffect Color="#03102E" BlurRadius="30" ShadowDepth="5" Opacity="0.30" Direction="270"/></Border.Effect>
      <Grid>
        <Border x:Name="ShellLayer" CornerRadius="28"/>
        <Border x:Name="ReadingLayer" CornerRadius="25.8" Margin="2.2"/>
        <Grid x:Name="PanelContent" Margin="18,15,18,13" Background="Transparent">
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <Grid Grid.Row="0" Background="Transparent">
            <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <Border x:Name="HeaderDot" Width="8" Height="8" CornerRadius="4" VerticalAlignment="Top" Margin="0,6,0,0"/>
            <StackPanel Grid.Column="1" Margin="9,0,0,0">
              <TextBlock x:Name="HeaderTitle" FontSize="15" FontWeight="SemiBold" FontFamily="Microsoft YaHei UI, Segoe UI" TextTrimming="CharacterEllipsis"/>
              <TextBlock x:Name="ActivityText" Margin="0,2,0,0" FontSize="11.5" FontFamily="Microsoft YaHei UI, Segoe UI" TextTrimming="CharacterEllipsis"/>
            </StackPanel>
            <Button x:Name="CloseButton" Grid.Column="3" Width="28" Height="28" Padding="0" Margin="4,-2,0,0" VerticalAlignment="Top" HorizontalAlignment="Right" Cursor="Hand" Focusable="True" BorderThickness="1" FontFamily="Segoe MDL2 Assets" FontSize="12" Content="&#xE711;">
              <Button.Template>
                <ControlTemplate TargetType="Button">
                  <Border x:Name="CloseSurface" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="12" Padding="{TemplateBinding Padding}">
                    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="CloseSurface" Property="Opacity" Value="0.78"/></Trigger>
                    <Trigger Property="IsPressed" Value="True"><Setter TargetName="CloseSurface" Property="Opacity" Value="0.60"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
              </Button.Template>
            </Button>
            <Button x:Name="PinButton" Grid.Column="2" Width="28" Height="28" Padding="0" Margin="8,-2,0,0" VerticalAlignment="Top" HorizontalAlignment="Right" Cursor="Hand" Focusable="True" BorderThickness="1" FontFamily="Segoe MDL2 Assets" FontSize="16" Content="&#xE840;">
              <Button.Template>
                <ControlTemplate TargetType="Button">
                  <Border x:Name="PinSurface" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="12" Padding="{TemplateBinding Padding}">
                    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PinSurface" Property="Opacity" Value="0.78"/></Trigger>
                    <Trigger Property="IsPressed" Value="True"><Setter TargetName="PinSurface" Property="Opacity" Value="0.60"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
              </Button.Template>
            </Button>
          </Grid>
          <Grid Grid.Row="1" Margin="0,9,0,0" Background="Transparent">
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <StackPanel Orientation="Horizontal" VerticalAlignment="Bottom">
              <TextBlock x:Name="RunNumber" FontSize="30" FontWeight="SemiBold" FontFamily="Segoe UI" LineHeight="32" LineStackingStrategy="BlockLineHeight"/>
              <TextBlock x:Name="RunLabel" Margin="7,0,0,4" VerticalAlignment="Bottom" FontSize="12" FontFamily="Microsoft YaHei UI, Segoe UI"/>
            </StackPanel>
            <StackPanel Grid.Column="1" Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Bottom">
              <TextBlock x:Name="ReminderNumber" FontSize="30" FontWeight="SemiBold" FontFamily="Segoe UI" LineHeight="32" LineStackingStrategy="BlockLineHeight"/>
              <TextBlock x:Name="ReminderLabel" Margin="7,0,0,4" VerticalAlignment="Bottom" FontSize="12" FontFamily="Microsoft YaHei UI, Segoe UI"/>
              <Button x:Name="ClearButton" Width="28" Height="28" Padding="0" Margin="6,0,0,1" VerticalAlignment="Bottom" Cursor="Hand" Focusable="True" BorderThickness="1" FontFamily="Segoe MDL2 Assets" FontSize="13" Content="&#xE74D;">
                <Button.Template>
                  <ControlTemplate TargetType="Button">
                    <Border x:Name="ClearSurface" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="11" Padding="{TemplateBinding Padding}">
                      <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ClearSurface" Property="Opacity" Value="0.78"/></Trigger>
                      <Trigger Property="IsPressed" Value="True"><Setter TargetName="ClearSurface" Property="Opacity" Value="0.60"/></Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </Button.Template>
              </Button>
            </StackPanel>
          </Grid>
          <Border x:Name="Divider" Grid.Row="2" Height="1" Margin="0,8,0,0"/>
          <ScrollViewer x:Name="PanelScroll" Grid.Row="3" Margin="0,8,0,0" VerticalScrollBarVisibility="Hidden" HorizontalScrollBarVisibility="Disabled" Focusable="False" PanningMode="VerticalOnly">
            <StackPanel x:Name="PanelItems" Orientation="Vertical"/>
          </ScrollViewer>
          <TextBlock x:Name="PanelFooter" Grid.Row="4" Margin="0,7,0,0" FontSize="11" TextAlignment="Center" TextTrimming="CharacterEllipsis" FontFamily="Microsoft YaHei UI, Segoe UI"/>
        </Grid>
      </Grid>
    </Border>
  </Canvas>
</Window>
'@

try {
    $window = [System.Windows.Markup.XamlReader]::Load([System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml)))
} catch { Write-Log "xaml load failed: $($_.Exception.Message)"; exit 5 }
try {
    $script:panelWindow = [System.Windows.Markup.XamlReader]::Load([System.Xml.XmlReader]::Create([System.IO.StringReader]::new($panelXaml)))
} catch { Write-Log "panel xaml load failed: $($_.Exception.Message)"; exit 6 }
try {
    $script:guideWindow = [System.Windows.Markup.XamlReader]::Load([System.Xml.XmlReader]::Create([System.IO.StringReader]::new($guideXaml)))
} catch { Write-Log "dock guide xaml load failed: $($_.Exception.Message)"; exit 7 }
try {
    $script:labelWindow = [System.Windows.Markup.XamlReader]::Load([System.Xml.XmlReader]::Create([System.IO.StringReader]::new($labelXaml)))
} catch { Write-Log "dock label xaml load failed: $($_.Exception.Message)"; exit 8 }
$script:window = $window
$script:root = $window.FindName('Root')
$script:ballHost = $window.FindName('BallHost')
$script:glassVisual = $window.FindName('GlassVisual')
$script:ball = $window.FindName('Ball')
$script:ring = $window.FindName('Ring')
$script:glass = $window.FindName('GlassLayer')
$script:rim = $window.FindName('Rim')
$script:logo = $window.FindName('Logo')
$script:logoBob = $window.FindName('LogoBob')
$script:countBadge = $window.FindName('CountBadge')
$script:countText = $window.FindName('CountText')
$script:badgeScale = $window.FindName('BadgePopScale')
$script:hitBall = $window.FindName('HitBall')
$script:ballShadow = $script:ball.Effect
try {
$logoFile = Join-Path $AssetDir 'logo.svg'
    $logoText = [System.IO.File]::ReadAllText($logoFile, [System.Text.Encoding]::UTF8)
    $logoMatch = [regex]::Match($logoText, '\sd="([^"]+)"')
    if ($logoMatch.Success) { $script:logo.Data = [System.Windows.Media.Geometry]::Parse('F1 ' + $logoMatch.Groups[1].Value) }
    else { Write-Log 'logo.svg has no path data' }
} catch { Write-Log "logo load failed: $($_.Exception.Message)" }
$script:hoverScale = $window.FindName('HoverScale')
$script:breathScale = $window.FindName('BreathScale')
$script:squashScale = $window.FindName('DockSquashScale')
$script:shake = $window.FindName('Shake')
$script:ringRotate = $window.FindName('RingRotate')
$script:barHost = $window.FindName('BarHost')
$script:barGlassVisual = $window.FindName('BarGlassVisual')
$script:barGlassRotate = $window.FindName('BarGlassRotate')
$script:barBody = $window.FindName('BarBody')
$script:barShadow = $script:barBody.Effect
$script:barGloss = $window.FindName('BarGloss')
$script:barTopGlint = $window.FindName('BarTopGlint')
$script:barSideLight = $window.FindName('BarSideLight')
$script:barBottomCaustic = $window.FindName('BarBottomCaustic')
$script:barFlow = $window.FindName('BarFlow')
$script:barFlowShift = $window.FindName('BarFlowShift')
$script:barRim = $window.FindName('BarRim')
$script:barRimOuter = $window.FindName('BarRimOuter')
$script:barHit = $window.FindName('BarHit')
$script:barCountText = $script:labelWindow.FindName('DockCountText')
$script:labelCanvas = $script:labelWindow.FindName('DockLabelCanvas')
$script:dockBadgeRing = $script:labelWindow.FindName('DockBadgeRing')
$script:barMorphScale = $window.FindName('BarMorphScale')
$script:barHoverScale = $window.FindName('BarHoverScale')
$script:guideCanvas = $script:guideWindow.FindName('GuideCanvas')
$script:guideLayer = $script:guideWindow.FindName('GuideLayer')
$script:railLeft = $script:guideWindow.FindName('RailLeft')
$script:railRight = $script:guideWindow.FindName('RailRight')
$script:railTop = $script:guideWindow.FindName('RailTop')
$script:railBottom = $script:guideWindow.FindName('RailBottom')
$script:hintPill = $script:guideWindow.FindName('HintPill')
$script:hintText = $script:guideWindow.FindName('HintText')
$script:panelCard = $script:panelWindow.FindName('PanelCard')
$script:panelShadow = $script:panelCard.Effect
$script:panelShell = $script:panelWindow.FindName('ShellLayer')
$script:panelReading = $script:panelWindow.FindName('ReadingLayer')
$script:panelContent = $script:panelWindow.FindName('PanelContent')
$script:headerDot = $script:panelWindow.FindName('HeaderDot')
$script:headerTitle = $script:panelWindow.FindName('HeaderTitle')
$script:activityText = $script:panelWindow.FindName('ActivityText')
$script:runNumber = $script:panelWindow.FindName('RunNumber')
$script:runLabel = $script:panelWindow.FindName('RunLabel')
$script:reminderNumber = $script:panelWindow.FindName('ReminderNumber')
$script:reminderLabel = $script:panelWindow.FindName('ReminderLabel')
$script:divider = $script:panelWindow.FindName('Divider')
$script:panelScroll = $script:panelWindow.FindName('PanelScroll')
$script:panelItems = $script:panelWindow.FindName('PanelItems')
$script:panelFooter = $script:panelWindow.FindName('PanelFooter')
$script:closeButton = $script:panelWindow.FindName('CloseButton')
$script:pinButton = $script:panelWindow.FindName('PinButton')
$script:clearButton = $script:panelWindow.FindName('ClearButton')

# ---------------------------------------------------------------- themes
$script:themes = @{
    light = @{
        shell = @('#FFFFFFFF', '#FFEAF4FF', '#FFC6DFF8', '#FFE9F5FF')
        reading = @('#FFF7FBFF', '#FFE7F1FD')
        primary = '#10213B'; secondary = '#334963'; tertiary = '#52657F'
        waiting = '#8A4B00'; completed = '#0F6B4F'; error = '#B42332'
        thinking = '#155FCC'; tool = '#08717C'; subagent = '#3B4FC4'; idle = '#62748D'
        divider = '#283A5E8C'; hover = '#182D6BB0'; rim = '#D9FFFFFF'; footer = '#52657F'; shadow = '#03102E'
        controlBg = '#142D6BB0'; controlFg = '#234469'; pinActiveBg = '#FF155FCC'; pinActiveFg = '#FFFFFFFF'
    }
    dark = @{
        shell = @('#FF6384AD', '#FF33567F', '#FF1A3658', '#FF294B70')
        reading = @('#FF172A43', '#FF0B1627')
        primary = '#F3F7FC'; secondary = '#C9D5E6'; tertiary = '#9DB1CB'
        waiting = '#FFC266'; completed = '#7CE3B0'; error = '#FF9B9B'
        thinking = '#8FC7FF'; tool = '#6FE3E8'; subagent = '#B4C4FF'; idle = '#9DB1CB'
        divider = '#33FFFFFF'; hover = '#26FFFFFF'; rim = '#59FFFFFF'; footer = '#9DB1CB'; shadow = '#000000'
        controlBg = '#1AFFFFFF'; controlFg = '#C9D5E6'; pinActiveBg = '#FF2D7EE6'; pinActiveFg = '#FFFFFFFF'
    }
}

function New-ColorBrush([string]$hex) {
    return [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.ColorConverter]::ConvertFromString($hex))
}

function New-StopsBrush([string[]]$colors) {
    $b = [System.Windows.Media.LinearGradientBrush]::new()
    $b.StartPoint = [System.Windows.Point]::new(0.08, 0.0)
    $b.EndPoint = [System.Windows.Point]::new(0.92, 1.0)
    $n = $colors.Count
    for ($i = 0; $i -lt $n; $i++) {
        $off = if ($n -le 1) { 0.0 } else { [double]$i / [double]($n - 1) }
        $stop = [System.Windows.Media.GradientStop]::new([System.Windows.Media.ColorConverter]::ConvertFromString($colors[$i]), $off)
        [void]$b.GradientStops.Add($stop)
    }
    return $b
}

function Apply-PanelTheme([string]$name) {
    if (-not $script:themes.ContainsKey($name)) { $name = 'light' }
    $script:panelTheme = $name
    $t = $script:themes[$name]
    $script:panelShell.Background = New-StopsBrush ([string[]]$t.shell)
    $script:panelReading.Background = New-StopsBrush ([string[]]$t.reading)
    $script:panelCard.BorderBrush = New-ColorBrush ([string]$t.rim)
    $script:panelShadow.Color = [System.Windows.Media.ColorConverter]::ConvertFromString([string]$t.shadow)
    $script:headerTitle.Foreground = New-ColorBrush ([string]$t.primary)
    $script:activityText.Foreground = New-ColorBrush ([string]$t.secondary)
    $script:runLabel.Foreground = New-ColorBrush ([string]$t.secondary)
    $script:reminderLabel.Foreground = New-ColorBrush ([string]$t.secondary)
    $script:divider.Background = New-ColorBrush ([string]$t.divider)
    $script:panelFooter.Foreground = New-ColorBrush ([string]$t.footer)
    Update-PanelAppearance
}

function Update-PanelAppearance {
    if ($null -eq $script:panelCard) { return }
    $p = [double]$script:opacityValue
    $hot = $script:panelOpen -and $script:ballHover
    # The card is one visual group: its whole surface follows the same opacity
    # as the ball, and both become solid together while hovered or interacting.
    $script:panelShell.Opacity = 1.0
    $script:panelReading.Opacity = 1.0
    if ($hot) {
        $script:panelCard.Opacity = 1.0
        $script:panelShadow.Opacity = 0.36
    } else {
        $script:panelCard.Opacity = $p
        $script:panelShadow.Opacity = 0.30
    }
    Update-DockLabel
}

# ---------------------------------------------------------------- position helpers
function Get-VirtualScreen {
    return @{
        left = [double][System.Windows.SystemParameters]::VirtualScreenLeft
        top = [double][System.Windows.SystemParameters]::VirtualScreenTop
        width = [double][System.Windows.SystemParameters]::VirtualScreenWidth
        height = [double][System.Windows.SystemParameters]::VirtualScreenHeight
    }
}

function Get-DefaultPosition {
    $wa = [System.Windows.SystemParameters]::WorkArea
    $x = $wa.Right - $script:W - 24
    $y = $wa.Bottom - $script:W - 24
    $vs = Get-VirtualScreen
    if ($x -lt $vs.left) { $x = $vs.left }
    if ($y -lt $vs.top) { $y = $vs.top }
    return @{ x = [double]$x; y = [double]$y }
}

function Get-DisplayScale {
    try {
        $dpi = [System.Windows.Media.VisualTreeHelper]::GetDpi($script:window)
        if ($dpi.DpiScaleX -gt 0.1 -and $dpi.DpiScaleY -gt 0.1) {
            return @{ x = [double]$dpi.DpiScaleX; y = [double]$dpi.DpiScaleY }
        }
    } catch { }
    try {
        $sysDpi = [double][DshBallNative]::GetDpiForSystem()
        if ($sysDpi -gt 0) { return @{ x = $sysDpi / 96.0; y = $sysDpi / 96.0 } }
    } catch { }
    return @{ x = 1.0; y = 1.0 }
}

function Get-MonitorWorkArea([double]$x, [double]$y) {
    try {
        # GetMonitorInfo returns physical pixels; WPF Window.Left/Top use DIPs.
        $scale = Get-DisplayScale
        $pt = New-Object DshBallNative+POINT
        $pt.X = [int][Math]::Round($x * [double]$scale.x)
        $pt.Y = [int][Math]::Round($y * [double]$scale.y)
        $mon = [DshBallNative]::MonitorFromPoint($pt, 2)
        if ($mon -ne [IntPtr]::Zero) {
            $mi = New-Object DshBallNative+MONITORINFO
            $mi.cbSize = [uint32][System.Runtime.InteropServices.Marshal]::SizeOf([type][DshBallNative+MONITORINFO])
            if ([DshBallNative]::GetMonitorInfo($mon, [ref]$mi)) {
                return @{
                    left = [double]$mi.rcWork.L / [double]$scale.x
                    top = [double]$mi.rcWork.T / [double]$scale.y
                    right = [double]$mi.rcWork.R / [double]$scale.x
                    bottom = [double]$mi.rcWork.B / [double]$scale.y
                }
            }
        }
    } catch { Write-Log "monitor work area failed: $($_.Exception.Message)" }
    $wa = [System.Windows.SystemParameters]::WorkArea
    return @{ left = [double]$wa.Left; top = [double]$wa.Top; right = [double]$wa.Right; bottom = [double]$wa.Bottom }
}

function Get-ClampedPosition([double]$x, [double]$y) {
    $vs = Get-VirtualScreen
    $maxX = $vs.left + $vs.width - $script:W
    $maxY = $vs.top + $vs.height - $script:W
    if ($maxX -lt $vs.left) { $maxX = $vs.left }
    if ($maxY -lt $vs.top) { $maxY = $vs.top }
    if (-not ((Test-Number $x) -and (Test-Number $y))) { return (Get-DefaultPosition) }
    if ($x -lt $vs.left) { $x = $vs.left } elseif ($x -gt $maxX) { $x = $maxX }
    if ($y -lt $vs.top) { $y = $vs.top } elseif ($y -gt $maxY) { $y = $maxY }
    return @{ x = [double]$x; y = [double]$y }
}

function Update-BarMetrics {
    $sz = [double]$script:size
    # A fine glass filament: only 6 DIP wide at the default 50 DIP diameter.
    # The taller 6 x 76 silhouette reads as a resting edge tab, not a button.
    $bw = [Math]::Max(6.0, [Math]::Round($sz * 0.12, 1))
    $bh = [Math]::Max(64.0, [Math]::Round($sz * 1.52, 1))
    $script:barW = $bw
    $script:barH = $bh
    $radius = $bw / 2.0
    $script:barHost.Width = $bw
    $script:barHost.Height = $bh
    [System.Windows.Controls.Canvas]::SetLeft($script:barHost, ($script:W - $bw) / 2.0)
    [System.Windows.Controls.Canvas]::SetTop($script:barHost, ($script:W - $bh) / 2.0)
    foreach ($scale in @($script:barMorphScale, $script:barHoverScale)) {
        $scale.CenterX = $radius
        $scale.CenterY = $bh / 2.0
    }
    $script:barGlassVisual.Width = $bw
    $script:barGlassVisual.Height = $bh
    $script:barBody.Width = $bw
    $script:barBody.Height = $bh
    $script:barBody.CornerRadius = [System.Windows.CornerRadius]::new($radius)
    $script:barShadow.BlurRadius = [Math]::Max(6.0, $bw * 0.8)
    $script:barGloss.Width = $bw
    $script:barGloss.Height = $bh
    $script:barGloss.Clip = [System.Windows.Media.RectangleGeometry]::new([System.Windows.Rect]::new(0.0, 0.0, $bw, $bh), $radius, $radius)
    $script:barRim.Width = $bw
    $script:barRim.Height = $bh
    $script:barRim.CornerRadius = [System.Windows.CornerRadius]::new($radius)
    $script:barRim.BorderThickness = [System.Windows.Thickness]::new([Math]::Max(0.8, $sz * 0.018))
    # The outer dark hairline sits half a pixel outside the bright rim so the
    # silhouette reads as two strokes over any background.
    $outer = [Math]::Max(1.2, $sz * 0.024)
    $script:barRimOuter.Width = $bw + $outer
    $script:barRimOuter.Height = $bh + $outer
    $script:barRimOuter.CornerRadius = [System.Windows.CornerRadius]::new($radius + $outer / 2.0)
    $script:barRimOuter.BorderThickness = [System.Windows.Thickness]::new($outer * 0.5)
    [System.Windows.Controls.Canvas]::SetLeft($script:barRimOuter, -$outer / 2.0)
    [System.Windows.Controls.Canvas]::SetTop($script:barRimOuter, -$outer / 2.0)
    $glintW = $bw * 0.58
    $glintH = $bh * 0.29
    $script:barTopGlint.Width = $glintW
    $script:barTopGlint.Height = $glintH
    [System.Windows.Controls.Canvas]::SetLeft($script:barTopGlint, ($bw - $glintW) / 2.0)
    [System.Windows.Controls.Canvas]::SetTop($script:barTopGlint, $bh * 0.025)
    $glintRotate = $script:barTopGlint.RenderTransform
    if ($glintRotate -is [System.Windows.Media.RotateTransform]) {
        $glintRotate.CenterX = $glintW / 2.0
        $glintRotate.CenterY = $glintH / 2.0
    }
    $sideW = [Math]::Max(1.0, $bw * 0.17)
    $sideH = $bh * 0.46
    $script:barSideLight.Width = $sideW
    $script:barSideLight.Height = $sideH
    $script:barSideLight.CornerRadius = [System.Windows.CornerRadius]::new($sideW / 2.0)
    [System.Windows.Controls.Canvas]::SetLeft($script:barSideLight, $bw * 0.23)
    [System.Windows.Controls.Canvas]::SetTop($script:barSideLight, $bh * 0.135)
    $causticW = $bw * 0.6
    $causticH = $bh * 0.22
    $script:barBottomCaustic.Width = $causticW
    $script:barBottomCaustic.Height = $causticH
    [System.Windows.Controls.Canvas]::SetLeft($script:barBottomCaustic, ($bw - $causticW) / 2.0)
    [System.Windows.Controls.Canvas]::SetTop($script:barBottomCaustic, $bh * 0.73)
    $flowW = $bw * 0.58
    $flowH = $bh * 0.36
    $script:barFlowWidth = $flowW
    $script:barFlowHeight = $flowH
    $script:barFlow.Width = $flowW
    $script:barFlow.Height = $flowH
    $script:barFlow.CornerRadius = [System.Windows.CornerRadius]::new($flowW / 2.0)
    [System.Windows.Controls.Canvas]::SetLeft($script:barFlow, ($bw - $flowW) / 2.0)
    [System.Windows.Controls.Canvas]::SetTop($script:barFlow, 0.0)
    # Transparent side badge. It is deliberately smaller than the rail tab so
    # it reads as an annotation, not a second control, and scales gently.
    $script:barCountText.FontSize = [Math]::Max(10.5, [Math]::Min(13.5, [Math]::Round($sz * 0.22, 1)))
    $script:barCountText.LineHeight = [Math]::Round([double]$script:barCountText.FontSize * 1.3, 1)
    if ($script:barCountText.Effect -is [System.Windows.Media.Effects.DropShadowEffect]) {
        $shadowScale = [Math]::Max(0.9, [Math]::Min(1.3, $sz / 50.0))
        $script:barCountText.Effect.BlurRadius = 6.5 * $shadowScale
        $script:barCountText.Effect.ShadowDepth = 1.5 * $shadowScale
        $script:barCountText.Effect.Opacity = 1.0
    }
    $script:barHitHalfW = [Math]::Max($bw / 2.0 + 10.0, 18.0)
    Set-BarOrientation $(if ($script:collapsed) { [string]$script:dockSide } else { '' })
    if ($script:tone -ne '') { Apply-BarTone $script:tone }
}

function Set-BarOrientation([string]$Side) {
    # The glass filament is authored vertically. Rotating the visual (not the
    # window or its hit target) makes a top rail horizontal, with its flow and
    # glints following the edge. The hit target is transformed geometrically
    # instead so pointer tracking stays exact on the rotated silhouette.
    $horizontal = ($Side -eq 'top')
    $script:barHorizontal = $horizontal
    $script:barGlassRotate.CenterX = [double]$script:barW / 2.0
    $script:barGlassRotate.CenterY = [double]$script:barH / 2.0
    $script:barGlassRotate.Angle = $(if ($horizontal) { 90.0 } else { 0.0 })
    $halfHit = [double]$script:barHitHalfW
    if ($horizontal) {
        $hitLength = [double]$script:barH + 16.0
        $script:barHit.Width = $hitLength
        $script:barHit.Height = 2.0 * $halfHit
        [System.Windows.Controls.Canvas]::SetLeft($script:barHit, [double]$script:barW / 2.0 - $hitLength / 2.0)
        [System.Windows.Controls.Canvas]::SetTop($script:barHit, [double]$script:barH / 2.0 - $halfHit)
    } else {
        $script:barHit.Width = 2.0 * $halfHit
        $script:barHit.Height = [double]$script:barH + 16.0
        [System.Windows.Controls.Canvas]::SetLeft($script:barHit, [double]$script:barW / 2.0 - $halfHit)
        [System.Windows.Controls.Canvas]::SetTop($script:barHit, -8.0)
    }
}

function Get-BarPlacement([double]$centerX, [double]$centerY, [string]$side, $work) {
    $normalized = Normalize-DockSide $side
    if ($normalized -ne 'left' -and $normalized -ne 'right' -and $normalized -ne 'top') { return $null }
    $gap = [double]$script:barDockGap
    if ($normalized -eq 'top') {
        # A top dock is the horizontal counterpart of the vertical filaments:
        # barW is its thickness and barH its length along the edge.
        $halfThickness = [double]$script:barW / 2.0
        $halfLength = [double]$script:barH / 2.0
        $cy = [double]$work.top + $gap + $halfThickness
        $minX = [double]$work.left + $gap + $halfLength
        $maxX = [double]$work.right - $gap - $halfLength
        if ($maxX -lt $minX) { $minX = ([double]$work.left + [double]$work.right) / 2.0; $maxX = $minX }
        $cx = $centerX
        if ($cx -lt $minX) { $cx = $minX } elseif ($cx -gt $maxX) { $cx = $maxX }
        return @{ x = $cx - $script:W / 2.0; y = $cy - $script:W / 2.0; centerX = $cx; centerY = $cy; side = 'top' }
    }
    $halfW = [double]$script:barW / 2.0
    $halfH = [double]$script:barH / 2.0
    if ($normalized -eq 'left') { $cx = [double]$work.left + $gap + $halfW }
    else { $cx = [double]$work.right - $gap - $halfW }
    $minY = [double]$work.top + $gap + $halfH
    $maxY = [double]$work.bottom - $gap - $halfH
    if ($maxY -lt $minY) { $minY = ([double]$work.top + [double]$work.bottom) / 2.0; $maxY = $minY }
    $cy = $centerY
    if ($cy -lt $minY) { $cy = $minY } elseif ($cy -gt $maxY) { $cy = $maxY }
    return @{ x = $cx - $script:W / 2.0; y = $cy - $script:W / 2.0; centerX = $cx; centerY = $cy; side = $normalized }
}

function Save-Position {
    try {
        $payload = [ordered]@{ x = [Math]::Round($script:baseLeft, 1); y = [Math]::Round($script:baseTop, 1); size = $script:size; dock = [string]$script:dockSide; collapsed = [bool]$script:collapsed }
        $json = ($payload | ConvertTo-Json -Compress)
        [System.IO.File]::WriteAllText($StateFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch { Write-Log "save position failed: $($_.Exception.Message)" }
}

function Set-CompactWindow {
    $script:window.Width = $script:W
    $script:window.Height = $script:W
    $script:window.Left = $script:baseLeft
    $script:window.Top = $script:baseTop
    [System.Windows.Controls.Canvas]::SetLeft($script:ballHost, $script:margin)
    [System.Windows.Controls.Canvas]::SetTop($script:ballHost, $script:margin)
}

function Set-CompactPosition([double]$x, [double]$y) {
    $p = Get-ClampedPosition $x $y
    $script:baseLeft = $p.x
    $script:baseTop = $p.y
    Set-CompactWindow
}

function Get-PanelPlacement {
    $cardW = [double]$script:panelWidth
    $cardH = [double]$script:panelCardHeight
    $pad = [double]$script:panelPad
    $leftPad = $pad
    $rightPad = $pad
    $topPad = $pad
    $bottomPad = $pad
    $ballCenterX = $script:baseLeft + $script:margin + $script:ballHostSize / 2.0
    $ballCenterY = $script:baseTop + $script:margin + $script:ballHostSize / 2.0
    if ($script:collapsed) {
        $work = $script:barWork
        $ballCenterX = $script:baseLeft + $script:W / 2.0
        $ballCenterY = $script:baseTop + $script:W / 2.0
        $placeRight = ($script:dockSide -eq 'left')
        # The visible card sits 16 DIP from the folded rail. Only the
        # transparent shadow shoulder facing the rail is trimmed (24 -> 10
        # DIP), so the window itself stops clear of the rail instead of
        # covering it and stealing pointer input.
        $barGap = 16.0
        $barLeft = $ballCenterX - $script:barW / 2.0
        $barRight = $ballCenterX + $script:barW / 2.0
        if ($script:dockSide -eq 'top') {
            # A horizontal top rail opens its panel downward, centered under
            # the rail and clamped horizontally by the checks below.
            $topPad = [double]$script:panelRailPad
            $cardLeft = $ballCenterX - $cardW / 2.0
            $cardTop = $ballCenterY + $script:barW / 2.0 + $barGap
        } else {
            if ($placeRight) {
                $leftPad = [double]$script:panelRailPad
                $cardLeft = $barRight + $barGap
            } else {
                $rightPad = [double]$script:panelRailPad
                $cardLeft = $barLeft - $barGap - $cardW
            }
        }
    } else {
        $work = Get-MonitorWorkArea $ballCenterX $ballCenterY
        $cardLeft = Get-PanelLeftForWork -LeftEdge ($script:baseLeft + $script:margin) -RightEdge ($script:baseLeft + $script:margin + $script:ballHostSize) -CenterX $ballCenterX -CardWidth $cardW -Gap ([double]$script:gap) -WorkLeft ([double]$work.left) -WorkRight ([double]$work.right)
    }
    if ($null -eq $cardTop) { $cardTop = $ballCenterY - $cardH / 2.0 }
    if ($null -eq $work) { $work = Get-MonitorWorkArea $ballCenterX $ballCenterY }
    $minX = [double]$work.left + 8.0
    $maxX = [double]$work.right - $cardW - 8.0
    if ($maxX -lt $minX) { $maxX = $minX }
    if ($cardLeft -lt $minX) { $cardLeft = $minX } elseif ($cardLeft -gt $maxX) { $cardLeft = $maxX }
    $minY = [double]$work.top + 8.0
    $maxY = [double]$work.bottom - $cardH - 8.0
    if ($maxY -lt $minY) { $maxY = $minY }
    if ($cardTop -lt $minY) { $cardTop = $minY } elseif ($cardTop -gt $maxY) { $cardTop = $maxY }
    return @{ left = $cardLeft - $leftPad; top = $cardTop - $topPad; leftPad = $leftPad; rightPad = $rightPad; topPad = $topPad; bottomPad = $bottomPad }
}

function Set-PanelPlacement {
    $p = Get-PanelPlacement
    $script:panelWindow.Left = [double]$p.left
    $script:panelWindow.Top = [double]$p.top
    $script:panelWindow.Width = [double]$script:panelWidth + [double]$p.leftPad + [double]$p.rightPad
    $script:panelWindow.Height = [double]$script:panelCardHeight + [double]$p.topPad + [double]$p.bottomPad
    [System.Windows.Controls.Canvas]::SetLeft($script:panelCard, [double]$p.leftPad)
    [System.Windows.Controls.Canvas]::SetTop($script:panelCard, [double]$p.topPad)
    return $p
}

function Get-BackdropTheme($placement) {
    try {
        $vs = Get-VirtualScreen
        $physW = [double][DshBallNative]::GetSystemMetrics(78)
        $physH = [double][DshBallNative]::GetSystemMetrics(79)
        if ($physW -le 0 -or $physH -le 0 -or $vs.width -le 0 -or $vs.height -le 0) { return 'light' }
        $sx = $physW / $vs.width
        $sy = $physH / $vs.height
        $centerX = [double]$placement.left + [double]$placement.leftPad + $script:panelWidth / 2.0
        $centerY = [double]$placement.top + [double]$placement.topPad + $script:panelCardHeight / 2.0
        $px = [DshBallNative]::GetSystemMetrics(76) + ($centerX - $vs.left) * $sx
        $py = [DshBallNative]::GetSystemMetrics(77) + ($centerY - $vs.top) * $sy
        $sample = 48
        $left = [int]($px - $sample / 2.0)
        $top = [int]($py - $sample / 2.0)
        if ($left -lt 0) { $left = 0 }
        if ($top -lt 0) { $top = 0 }
        if ($left -gt ([int]$physW - $sample)) { $left = [int]$physW - $sample }
        if ($top -gt ([int]$physH - $sample)) { $top = [int]$physH - $sample }
        $bmp = [System.Drawing.Bitmap]::new($sample, $sample)
        try {
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            try { $g.CopyFromScreen($left, $top, 0, 0, [System.Drawing.Size]::new($sample, $sample)) } finally { $g.Dispose() }
            $sum = 0.0
            $count = 0
            for ($y = 0; $y -lt $sample; $y += 4) {
                for ($x = 0; $x -lt $sample; $x += 4) {
                    $c = $bmp.GetPixel($x, $y)
                    $sum += 0.2126 * $c.R + 0.7152 * $c.G + 0.0722 * $c.B
                    $count++
                }
            }
            $avg = if ($count -gt 0) { $sum / $count } else { 200.0 }
            if ($avg -ge 145.0) { return 'light' }
            return 'dark'
        } finally { $bmp.Dispose() }
    } catch {
        Write-Log 'theme sample fallback to light'
        return 'light'
    }
}

# ---------------------------------------------------------------- layout / config
function Apply-Config {
    $oldW = [double]$script:W
    $oldCenterX = $script:baseLeft + $oldW / 2.0
    $oldCenterY = $script:baseTop + $oldW / 2.0
    $sz = 50.0
    if (Test-Number $script:pendingConfig.size) { $sz = [double]$script:pendingConfig.size }
    if ($sz -lt 48) { $sz = 48 }
    if ($sz -gt 96) { $sz = 96 }
    $script:size = $sz
    $script:ballHostSize = $sz + 2 * $script:pad
    $script:W = $script:ballHostSize + 2 * $script:margin
    if (Test-Number $script:pendingConfig.opacity) {
        $op = [double]$script:pendingConfig.opacity
        if ($op -lt 0.3) { $op = 0.3 }
        if ($op -gt 1) { $op = 1 }
        $script:opacityValue = $op
    }
    if ($null -ne $script:pendingConfig.showCount) { $script:showCount = [bool]$script:pendingConfig.showCount }
    if ($null -ne $script:pendingConfig.showBubble) { $script:showBubble = [bool]$script:pendingConfig.showBubble }
    if ($null -ne $script:pendingConfig.edgeSnap) { $script:edgeSnap = [bool]$script:pendingConfig.edgeSnap }
    if ($null -ne $script:pendingConfig.reminderEnabled) { $script:reminderEnabled = [bool]$script:pendingConfig.reminderEnabled }
    if ($null -ne $script:pendingConfig.suppressCurrentSession) { $script:suppressCurrentSession = [bool]$script:pendingConfig.suppressCurrentSession }
    if ($null -ne $script:pendingConfig.notifyWaiting) { $script:notifyWaiting = [bool]$script:pendingConfig.notifyWaiting }
    if ($null -ne $script:pendingConfig.notifyError) { $script:notifyError = [bool]$script:pendingConfig.notifyError }
    if ($null -ne $script:pendingConfig.notifyCompleted) { $script:notifyCompleted = [bool]$script:pendingConfig.notifyCompleted }
    if (Test-Number $script:pendingConfig.reminderDuration) {
        $dur = [int]$script:pendingConfig.reminderDuration
        if (@(0, 5, 10, 20, 30) -contains $dur) { $script:reminderDuration = $dur }
    }
    if ($null -ne $script:pendingConfig.waitForInteraction) { $script:waitForInteraction = [bool]$script:pendingConfig.waitForInteraction }
    if ($null -ne $script:pendingConfig.soundEnabled) { $script:soundEnabled = [bool]$script:pendingConfig.soundEnabled }
    if ($null -ne $script:pendingConfig.soundWaiting) { $script:soundWaiting = [string]$script:pendingConfig.soundWaiting }
    if ($null -ne $script:pendingConfig.soundError) { $script:soundError = [string]$script:pendingConfig.soundError }
    if ($null -ne $script:pendingConfig.soundCompleted) { $script:soundCompleted = [string]$script:pendingConfig.soundCompleted }
    if (Test-Number $script:pendingConfig.dshPid) {
        $pidValue = [int]$script:pendingConfig.dshPid
        if ($pidValue -gt 0) { $script:dshPid = $pidValue }
    }
    $script:ball.Width = $sz
    $script:ball.Height = $sz
    $script:ballHost.Width = $script:ballHostSize
    $script:ballHost.Height = $script:ballHostSize
    if ($script:ballHover) { $script:glassVisual.Opacity = 1.0 } else { $script:glassVisual.Opacity = $script:opacityValue }
    $ringSize = $sz + 10
    $script:ring.Width = $ringSize
    $script:ring.Height = $ringSize
    $script:ringRotate.CenterX = $ringSize / 2.0
    $script:ringRotate.CenterY = $ringSize / 2.0
    $script:ring.StrokeThickness = [Math]::Max(2.0, $sz * 0.04)
    $script:hitBall.Width = $script:ballHostSize
    $script:hitBall.Height = $script:ballHostSize
    $rimSize = $sz - 1.6
    $script:rim.Width = $rimSize
    $script:rim.Height = $rimSize
    $script:rim.StrokeThickness = [Math]::Max(1.0, $sz * 0.024)
    $script:glass.Width = $sz
    $script:glass.Height = $sz
    $logoSize = $sz * 0.56
    $script:logo.Width = $logoSize
    $script:logo.Height = $logoSize
    $center = $script:ballHostSize / 2.0
    $script:hoverScale.CenterX = $center
    $script:hoverScale.CenterY = $center
    $script:breathScale.CenterX = $center
    $script:breathScale.CenterY = $center
    $script:squashScale.CenterX = $center
    $script:squashScale.CenterY = $center
    $badgeH = [Math]::Round($sz * 0.36)
    if ($badgeH -lt 18) { $badgeH = 18.0 }
    if ($badgeH -gt 30) { $badgeH = 30.0 }
    $script:lastBadgeHeight = $badgeH
    $badgePad = [Math]::Round($badgeH * 0.28)
    $script:countBadge.Height = $badgeH
    $script:countBadge.MinWidth = $badgeH
    $script:countBadge.Padding = [System.Windows.Thickness]::new($badgePad, 0, $badgePad, 0)
    $script:countBadge.CornerRadius = [System.Windows.CornerRadius]::new($badgeH / 2.0)
    $script:countBadge.BorderThickness = [System.Windows.Thickness]::new([Math]::Max(1.0, $badgeH * 0.055))
    $script:countText.FontSize = [Math]::Round($badgeH * 0.61, 1)
    if ($null -ne $script:countBadge.Effect) {
        $script:countBadge.Effect.BlurRadius = $badgeH * 0.34
        $script:countBadge.Effect.ShadowDepth = $badgeH * 0.06
    }
    # Anchor the badge's right edge relative to the 1:30 rim point. Wider
    # values grow left as a pill without moving its top-right anchor.
    $rimOffset = ($sz / 2.0) * 0.70710678
    $anchorX = $center + $rimOffset
    $anchorY = $center - $rimOffset
    $badgeRight = $script:ballHostSize - ($anchorX + $badgeH / 2.0)
    $badgeTop = $anchorY - $badgeH / 2.0
    $script:countBadge.Margin = [System.Windows.Thickness]::new(0, $badgeTop, $badgeRight, 0)
    Update-BarMetrics
    Update-CountBadge

    if (-not $script:positionLocked) {
        $restoredDock = $false
        if ($null -ne $script:saved) {
            if ($script:edgeSnap -and $script:saved.collapsed -and ($script:saved.dock -eq 'left' -or $script:saved.dock -eq 'right' -or $script:saved.dock -eq 'top')) {
                $savedCenterX = $script:saved.x + $script:W / 2.0
                $savedCenterY = $script:saved.y + $script:W / 2.0
                $savedWork = Get-MonitorWorkArea $savedCenterX $savedCenterY
                $savedPos = Get-BarPlacement $savedCenterX $savedCenterY $script:saved.dock $savedWork
                if ($null -ne $savedPos) {
                    $script:baseLeft = [double]$savedPos.x
                    $script:baseTop = [double]$savedPos.y
                    $script:dockSide = [string]$savedPos.side
                    $script:collapsed = $true
                    $script:barWork = $savedWork
                    $restoredDock = $true
                }
            }
            if (-not $restoredDock) {
                $script:collapsed = $false
                $script:dockSide = ''
                $p = Get-ClampedPosition $script:saved.x $script:saved.y
                $script:baseLeft = $p.x
                $script:baseTop = $p.y
            }
        } else {
            $script:collapsed = $false
            $script:dockSide = ''
            $d = Get-DefaultPosition
            $script:baseLeft = $d.x
            $script:baseTop = $d.y
        }
        $script:positionLocked = $true
    } else {
        if ($null -ne $script:snapAnim) { Stop-DockSnap }
        if ($null -ne $script:barAnim) { Stop-BarAnim }
        if ($script:collapsed) {
            if ($script:edgeSnap) {
                $work = Get-MonitorWorkArea $oldCenterX $oldCenterY
                $pos = Get-BarPlacement $oldCenterX $oldCenterY $script:dockSide $work
                if ($null -ne $pos) {
                    $script:dockSide = [string]$pos.side
                    $script:baseLeft = [double]$pos.x
                    $script:baseTop = [double]$pos.y
                    $script:barWork = $work
                }
            } else {
                $script:collapsed = $false
                $script:dockSide = ''
                $p = Get-ClampedPosition ($oldCenterX - $script:W / 2.0) ($oldCenterY - $script:W / 2.0)
                $script:baseLeft = $p.x
                $script:baseTop = $p.y
                if ($script:hasShown) { Save-Position }
            }
        } else {
            $script:dockSide = ''
            $p = Get-ClampedPosition $script:baseLeft $script:baseTop
            $script:baseLeft = $p.x
            $script:baseTop = $p.y
        }
    }
    if ($script:collapsed) {
        Set-BarOrientation ([string]$script:dockSide)
        $script:ballHost.Visibility = [System.Windows.Visibility]::Collapsed
        $script:barHost.Visibility = [System.Windows.Visibility]::Visible
        $script:barMorphScale.ScaleX = 1.0
        $script:barMorphScale.ScaleY = 1.0
    } else {
        Set-BarOrientation ''
        $script:barHost.Visibility = [System.Windows.Visibility]::Collapsed
        $script:ballHost.Visibility = [System.Windows.Visibility]::Visible
        $script:barWork = $null
    }
    Update-DockLabel
    Set-CompactWindow
    if ($script:hasShown) { Save-Position }
    Update-PanelAppearance
    if ($script:panelOpen) {
        if ($script:panelCard.Height -ne $script:panelCardHeight) { Update-PanelContent -Force }
        [void](Set-PanelPlacement)
    }
}

$script:pendingConfig = [pscustomobject]@{ size = 50; opacity = 0.6; showCount = $true; showBubble = $true; edgeSnap = $true; reminderEnabled = $true; suppressCurrentSession = $false; notifyWaiting = $true; notifyError = $true; notifyCompleted = $true; reminderDuration = 10; waitForInteraction = $false; soundEnabled = $false; soundWaiting = 'soft'; soundError = 'alert'; soundCompleted = 'ding'; dshPid = 0 }

# ---------------------------------------------------------------- tones and animations
$script:tones = @{
    idle = @{ ball = 'BallBrushIdle'; ring = '#8CA2C0'; ringOpacity = 0.50; dash = $null; rotate = 0; breathFrom = 1.0; breathTo = 1.028; breathSec = 3.2; shadow = '#A9BDD9'; shadowOpacity = 0.30; title = '#5B6B85'; dot = '#8FA3BF'; hover = 1.05; shake = $false }
    thinking = @{ ball = 'BallBrushActive'; ring = '#5AB7FF'; ringOpacity = 0.92; dash = @(2.2, 1.6); rotate = 3.2; breathFrom = 1.0; breathTo = 1.035; breathSec = 1.8; shadow = '#7FC4FF'; shadowOpacity = 0.40; title = '#1E63C7'; dot = '#2F8BF0'; hover = 1.06; shake = $false }
    tool = @{ ball = 'BallBrushActive'; ring = '#5CE1E6'; ringOpacity = 1.0; dash = @(3.0, 1.2); rotate = 0.85; breathFrom = 1.0; breathTo = 1.04; breathSec = 0.9; shadow = '#8FE8EE'; shadowOpacity = 0.42; title = '#0B7285'; dot = '#19BFCB'; hover = 1.06; shake = $false }
    subagent = @{ ball = 'BallBrushActive'; ring = '#A48BFF'; ringOpacity = 0.95; dash = @(1.6, 1.2); rotate = 1.55; breathFrom = 1.0; breathTo = 1.03; breathSec = 1.5; shadow = '#A5B4FF'; shadowOpacity = 0.40; title = '#3B5BDB'; dot = '#6F8FFF'; hover = 1.06; shake = $false }
    waiting = @{ ball = 'BallBrushActive'; ring = '#FFB020'; ringOpacity = 1.0; dash = $null; rotate = 0; breathFrom = 1.0; breathTo = 1.075; breathSec = 0.6; shadow = '#FFD58A'; shadowOpacity = 0.46; title = '#B26A00'; dot = '#FFB020'; hover = 1.07; shake = $false }
    error = @{ ball = 'BallBrushError'; ring = '#FF9A9A'; ringOpacity = 0.95; dash = @(1.2, 1.0); rotate = 0; breathFrom = 1.0; breathTo = 1.02; breathSec = 2.6; shadow = '#FFA9AC'; shadowOpacity = 0.45; title = '#C92A2F'; dot = '#E5484D'; hover = 1.06; shake = $true }
}
$script:barTones = @{
    idle = @{ flow = '#E8F5FF'; mode = 'breathe'; opacity = 0.0; seconds = 20 }
    thinking = @{ flow = '#D6F1FF'; mode = 'travel'; opacity = 0.94; seconds = 1.45 }
    tool = @{ flow = '#9DFBFF'; mode = 'travel'; opacity = 1.0; seconds = 0.72 }
    subagent = @{ flow = '#CCD6FF'; mode = 'travel'; opacity = 0.94; seconds = 1.08 }
    waiting = @{ flow = '#FFD58A'; mode = 'pulse'; opacity = 0.98; seconds = 0.62 }
    error = @{ flow = '#FFE0DA'; mode = 'flash'; opacity = 0.90; seconds = 0.35 }
}

function Clear-Breath {
    $script:breathScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $null)
    $script:breathScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $null)
}

function Start-Breath([double]$from, [double]$to, [double]$seconds) {
    Clear-Breath
    $dur = [TimeSpan]::FromSeconds($seconds)
    foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
        $a = [System.Windows.Media.Animation.DoubleAnimation]::new($from, $to, $dur)
        $a.AutoReverse = $true
        $a.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        $script:breathScale.BeginAnimation($prop, $a)
    }
}

function Stop-Rotate { $script:ringRotate.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $null) }

function Start-Rotate([double]$seconds) {
    Stop-Rotate
    $a = [System.Windows.Media.Animation.DoubleAnimation]::new(0.0, 360.0, [TimeSpan]::FromSeconds($seconds))
    $a.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    $script:ringRotate.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $a)
}

function Stop-LogoBob {
    if ($null -eq $script:logoBob) { return }
    $script:logoBob.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $null)
    $script:logoBob.Y = 0.0
}

function Start-LogoBob {
    if ($null -eq $script:logoBob) { return }
    # Idle: the etched whale floats +-1.2 dip over 10 s so the resting ball
    # stays alive without any glow.
    $a = [System.Windows.Media.Animation.DoubleAnimation]::new(-1.2, 1.2, [TimeSpan]::FromSeconds(10))
    $a.AutoReverse = $true
    $a.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
    $script:logoBob.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $a)
}

function Stop-Shake {
    $script:shake.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $null)
    $script:shake.X = 0.0
}

function Start-Shake {
    Stop-Shake
    $a = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    $a.Duration = [TimeSpan]::FromSeconds(0.36)
    foreach ($k in @(@(0.0, 0.0), @(0.15, -4.0), @(0.35, 4.0), @(0.55, -2.6), @(0.75, 2.6), @(1.0, 0.0))) {
        $kf = [System.Windows.Media.Animation.LinearDoubleKeyFrame]::new([double]$k[1], [System.Windows.Media.Animation.KeyTime]::FromPercent([double]$k[0]))
        [void]$a.KeyFrames.Add($kf)
    }
    $script:shake.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $a)
}

function Start-BadgePop {
    if ($null -eq $script:badgeScale) { return }
    $dur = [TimeSpan]::FromMilliseconds(150)
    foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
        $a = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
        $a.Duration = $dur
        foreach ($k in @(@(0.0, 1.0), @(0.36, 1.14), @(1.0, 1.0))) {
            $kf = [System.Windows.Media.Animation.EasingDoubleKeyFrame]::new([double]$k[1], [System.Windows.Media.Animation.KeyTime]::FromPercent([double]$k[0]))
            [void]$a.KeyFrames.Add($kf)
        }
        $script:badgeScale.BeginAnimation($prop, $a)
    }
}

function Hide-DockLabel {
    $script:dockBadgeRect = $null
    if (-not $script:labelShown) { return }
    $script:labelShown = $false
    try { $script:labelWindow.Hide() } catch { }
}

function Update-DockLabel {
    try {
        if ($null -eq $script:labelWindow -or $null -eq $script:barCountText) { return }
        if ($script:sessionLocked) { Hide-DockLabel; return }
        $text = [string]$script:badgeText
        # The panel already shows the count while open, so the subtle side
        # text yields to it and returns when the panel closes.
        if ((-not $script:collapsed) -or (-not $script:showCount) -or [string]::IsNullOrEmpty($text) -or $script:panelOpen) {
            Hide-DockLabel
            return
        }
        $format = [string]$script:ui.barCount
        if ([string]::IsNullOrEmpty($format)) { $format = '{0}' }
        $label = $format.Replace('{0}', $text)
        # The badge follows the rail direction. Vertical side rails stack the
        # digits top-to-bottom; the horizontal top rail sets them left-to-right.
        $flat = $label -replace '\s+', ''
        $isTopRail = ($script:dockSide -eq 'top')
        if ($isTopRail) {
            $badgeLabel = $flat
        } else {
            $glyphs = [System.Collections.ArrayList]::new()
            foreach ($ch in $flat.ToCharArray()) { [void]$glyphs.Add([string]$ch) }
            $badgeLabel = [string]::Join("`n", $glyphs.ToArray())
        }
        if ($script:barCountText.Text -ne $badgeLabel) { $script:barCountText.Text = $badgeLabel }
        $script:barCountText.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
        $labelW = [double]$script:barCountText.DesiredSize.Width
        $labelH = [double]$script:barCountText.DesiredSize.Height
        if ($labelW -lt 1.0 -or $labelH -lt 1.0) { Hide-DockLabel; return }
        # A ghost badge floats beside the fine rail toward the desktop
        # interior: transparent interior, a slim luminous rim and a dark
        # shadow under the upright glyphs. The inside stays fully see-through.
        $cx = $script:baseLeft + $script:W / 2.0
        $cy = $script:baseTop + $script:W / 2.0
        $typeScale = [double]$script:barCountText.FontSize / 12.5
        $ringPadX = 6.5 * $typeScale
        $ringPadY = 4.0 * $typeScale
        $badgeW = $labelW + 2.0 * $ringPadX
        $badgeH = $labelH + 2.0 * $ringPadY
        $gap = 7.0
        if ($isTopRail) {
            $badgeLeft = $cx - $badgeW / 2.0
            $badgeTop = $cy + $script:barW / 2.0 + $gap
        } else {
            if ($script:dockSide -eq 'right') { $badgeLeft = $cx - $script:barW / 2.0 - $gap - $badgeW }
            else { $badgeLeft = $cx + $script:barW / 2.0 + $gap }
            $badgeTop = $cy - $badgeH / 2.0
        }
        $work = $script:barWork
        if ($null -eq $work) { $work = Get-MonitorWorkArea $cx $cy }
        $minX = [double]$work.left + 8.0
        $maxX = [double]$work.right - $badgeW - 8.0
        if ($maxX -lt $minX) { $maxX = $minX }
        if ($badgeLeft -lt $minX) { $badgeLeft = $minX } elseif ($badgeLeft -gt $maxX) { $badgeLeft = $maxX }
        $minTop = [double]$work.top + 3.0
        $maxTop = [double]$work.bottom - $badgeH - 3.0
        if ($maxTop -lt $minTop) { $maxTop = $minTop }
        if ($badgeTop -lt $minTop) { $badgeTop = $minTop } elseif ($badgeTop -gt $maxTop) { $badgeTop = $maxTop }
        # The window is slightly larger than the badge so its soft shadow is
        # never clipped by the transparent host bounds.
        $padX = 8.0
        $padY = 8.0
        $script:labelWindow.Left = $badgeLeft - $padX
        $script:labelWindow.Top = $badgeTop - $padY
        $script:labelWindow.Width = $badgeW + 2.0 * $padX
        $script:labelWindow.Height = $badgeH + 2.0 * $padY
        $script:dockBadgeRing.Width = $badgeW
        $script:dockBadgeRing.Height = $badgeH
        $script:dockBadgeRing.CornerRadius = [System.Windows.CornerRadius]::new([double]([Math]::Min($badgeW, $badgeH) / 2.0))
        [System.Windows.Controls.Canvas]::SetLeft($script:dockBadgeRing, $padX)
        [System.Windows.Controls.Canvas]::SetTop($script:dockBadgeRing, $padY)
        [System.Windows.Controls.Canvas]::SetLeft($script:barCountText, $padX + $ringPadX)
        [System.Windows.Controls.Canvas]::SetTop($script:barCountText, $padY + $ringPadY)
        # Echo the current state: rim gradient mixes the tone color and the
        # ring glow follows it, so the badge never reads as a lone white ghost.
        $toneHex = '#8CA2C0'
        if ($null -ne $script:toneCfg -and $script:toneCfg.ContainsKey('ring')) { $toneHex = [string]$script:toneCfg.ring }
        $script:dockBadgeRing.BorderBrush = New-BadgeRingBrush $toneHex
        $script:dockBadgeRing.Background = New-BadgeTintBrush $toneHex
        if ($script:dockBadgeRing.Effect -is [System.Windows.Media.Effects.DropShadowEffect]) {
            $script:dockBadgeRing.Effect.Color = [System.Windows.Media.ColorConverter]::ConvertFromString($toneHex)
            $script:dockBadgeRing.Effect.Opacity = 0.45
            $script:dockBadgeRing.Effect.ShadowDepth = 0.0
        }
        # Remember the visible outline (not the shadow-padded window) in DIP.
        # Pointer polling uses it because the ghost label stays click-through.
        $script:dockBadgeRect = @{
            left = [double]$badgeLeft
            top = [double]$badgeTop
            width = [double]$badgeW
            height = [double]$badgeH
        }
        if (-not $script:labelShown) {
            $script:labelWindow.Show()
            $script:labelShown = $true
            # Keep the interacting glass rail above its passive text label.
            if ($script:hwnd -ne [IntPtr]::Zero) {
                [void][DshBallNative]::SetWindowPos($script:hwnd, [IntPtr](-1), 0, 0, 0, 0, 0x13)
            }
        }
    } catch { Write-Log "dock label failed: $($_.Exception.Message)" }
}

function Update-CountBadge {
    if ($null -eq $script:countBadge -or $null -eq $script:countText) { return }
    $text = [string]$script:badgeText
    if (-not $script:showCount -or [string]::IsNullOrEmpty($text)) {
        $script:countBadge.Visibility = [System.Windows.Visibility]::Collapsed
        $script:lastBadgeShown = $null
        Update-DockLabel
        return
    }
    $changed = ($null -ne $script:lastBadgeShown) -and ($script:lastBadgeShown -ne $text)
    $script:lastBadgeShown = $text
    if ($script:countText.Text -ne $text) { $script:countText.Text = $text }
    if ($script:countBadge.Visibility -ne [System.Windows.Visibility]::Visible) {
        $script:countBadge.Visibility = [System.Windows.Visibility]::Visible
    }
    if ($changed) { Start-BadgePop }
    Update-DockLabel
}

function New-BadgeRingBrush([string]$hex) {
    # The ghost badge rim blends the current state color into its luminous
    # stroke so the badge echoes the rail without becoming a second signal.
    $color = [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
    $bright = [System.Windows.Media.Color]::FromArgb(0xB3, $color.R, $color.G, $color.B)
    $tint = [System.Windows.Media.Color]::FromArgb(0x99, $color.R, $color.G, $color.B)
    $brush = [System.Windows.Media.LinearGradientBrush]::new()
    $brush.StartPoint = [System.Windows.Point]::new(0.0, 0.0)
    $brush.EndPoint = [System.Windows.Point]::new(0.0, 1.0)
    [void]$brush.GradientStops.Add([System.Windows.Media.GradientStop]::new([System.Windows.Media.Color]::FromArgb(0xF2, 255, 255, 255), 0.0))
    [void]$brush.GradientStops.Add([System.Windows.Media.GradientStop]::new($bright, 0.45))
    [void]$brush.GradientStops.Add([System.Windows.Media.GradientStop]::new($tint, 1.0))
    return $brush
}

function New-BadgeTintBrush([string]$hex) {
    # A barely-there state tint at the badge foot supplies the glow behind the
    # digits while the interior stays see-through.
    $color = [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
    $tint = [System.Windows.Media.Color]::FromArgb(0x30, $color.R, $color.G, $color.B)
    $brush = [System.Windows.Media.LinearGradientBrush]::new()
    $brush.StartPoint = [System.Windows.Point]::new(0.0, 0.0)
    $brush.EndPoint = [System.Windows.Point]::new(0.0, 1.0)
    [void]$brush.GradientStops.Add([System.Windows.Media.GradientStop]::new([System.Windows.Media.Color]::FromArgb(0, 255, 255, 255), 0.55))
    [void]$brush.GradientStops.Add([System.Windows.Media.GradientStop]::new($tint, 1.0))
    return $brush
}

function New-BarFlowBrush([string]$hex) {
    $color = [System.Windows.Media.ColorConverter]::ConvertFromString($hex)
    $brush = New-Object System.Windows.Media.RadialGradientBrush
    $brush.Center = [System.Windows.Point]::new(0.5, 0.5)
    $brush.GradientOrigin = [System.Windows.Point]::new(0.42, 0.32)
    $brush.RadiusX = 0.5
    $brush.RadiusY = 0.5
    $stops = @(
        @(0.0, 255, 255, 255),
        @(0.28, 245, [int]$color.R, [int]$color.G, [int]$color.B),
        @(0.66, 170, [int]$color.R, [int]$color.G, [int]$color.B),
        @(1.0, 0, [int]$color.R, [int]$color.G, [int]$color.B)
    )
    foreach ($stop in $stops) {
        $gradientStop = [System.Windows.Media.GradientStop]::new([System.Windows.Media.Color]::FromArgb([byte]$stop[1], [byte]$stop[2], [byte]$stop[3], [byte]$stop[4]), [double]$stop[0])
        $brush.GradientStops.Add($gradientStop)
    }
    return $brush
}

function Update-BarAppearance([bool]$active) {
    if ($null -eq $script:barBody -or $null -eq $script:toneCfg) { return }
    # Unlike the ball (where a ring carries the state), the whole rail is the
    # state indicator. Each tone has its own full-length glass gradient.
    $toneKey = 'Idle'
    switch ($script:tone) {
        'thinking' { $toneKey = 'Thinking' }
        'tool' { $toneKey = 'Tool' }
        'subagent' { $toneKey = 'Subagent' }
        'waiting' { $toneKey = 'Waiting' }
        'error' { $toneKey = 'Error' }
    }
    $barKey = 'BarBrush' + $toneKey
    if ($active) {
        $solid = $script:window.FindResource($barKey + 'Solid')
        if ($null -ne $solid) { $barKey = $barKey + 'Solid' }
    }
    $brush = $script:window.FindResource($barKey)
    if ($null -ne $brush) { $script:barBody.Background = $brush }
    if ($active) { $script:barGlassVisual.Opacity = 1.0 } else { $script:barGlassVisual.Opacity = $script:opacityValue }
    $target = 1.0
    if ($active) { $target = 1.055 }
    $dur = [TimeSpan]::FromMilliseconds(120)
    foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
        $anim = [System.Windows.Media.Animation.DoubleAnimation]::new($target, $dur)
        $script:barHoverScale.BeginAnimation($prop, $anim)
    }
}

function Apply-BarTone([string]$tone) {
    if ($null -eq $script:barBody) { return }
    if (-not $script:tones.ContainsKey($tone)) { $tone = 'idle' }
    $cfg = $script:tones[$tone]
    $barCfg = $script:barTones[$tone]
    if ($null -eq $barCfg) { $barCfg = $script:barTones['idle'] }
    $script:barShadow.Color = [System.Windows.Media.ColorConverter]::ConvertFromString([string]$cfg.shadow)
    $script:barShadow.Opacity = [Math]::Min(1.0, [double]$cfg.shadowOpacity * 0.45)
    $script:barFlow.Background = New-BarFlowBrush ([string]$barCfg.flow)
    $shiftProp = [System.Windows.Media.TranslateTransform]::YProperty
    $opacityProp = [System.Windows.UIElement]::OpacityProperty
    $script:barFlowShift.BeginAnimation($shiftProp, $null)
    $script:barFlow.BeginAnimation($opacityProp, $null)
    $bodyProp = [System.Windows.UIElement]::OpacityProperty
    $script:barBody.BeginAnimation($bodyProp, $null)
    $script:barBody.Opacity = 1.0
    $script:barFlowShift.Y = 0.0
    $script:barFlow.Opacity = 0.0
    $mode = [string]$barCfg.mode
    $seconds = [double]$barCfg.seconds
    if ($mode -eq 'travel' -and $seconds -gt 0.0) {
        # The glass canvas rotates +90 degrees for the top rail, so the flow's
        # canvas-down travel reads right-to-left there; run it backwards to
        # keep the caustic sweeping left-to-right along the horizontal rail.
        $from = -[double]$script:barFlowHeight
        $to = [double]$script:barH
        if ($script:dockSide -eq 'top') { $from = [double]$script:barH; $to = -[double]$script:barFlowHeight }
        $anim = [System.Windows.Media.Animation.DoubleAnimation]::new($from, $to, [TimeSpan]::FromSeconds($seconds))
        $anim.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        $script:barFlowShift.BeginAnimation($shiftProp, $anim)
        $script:barFlow.Opacity = [double]$barCfg.opacity
    } elseif ($mode -eq 'flash' -and $seconds -gt 0.0) {
        # Error: one quick bidirectional blink of the caustic, centered on the rail.
        $script:barFlowShift.Y = [double]$script:barH * 0.42
        $peak = [double]$barCfg.opacity
        $script:barFlow.Opacity = $peak
        $anim = [System.Windows.Media.Animation.DoubleAnimation]::new($peak * 0.15, $peak, [TimeSpan]::FromSeconds($seconds))
        $anim.AutoReverse = $true
        $anim.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        $script:barFlow.BeginAnimation($opacityProp, $anim)
    } elseif ($mode -eq 'breathe' -and $seconds -gt 0.0) {
        # Idle: a very slow +-0.05 luminance breath keeps the rail alive without glow.
        $anim = [System.Windows.Media.Animation.DoubleAnimation]::new(0.90, 1.0, [TimeSpan]::FromSeconds($seconds))
        $anim.AutoReverse = $true
        $anim.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        $script:barBody.BeginAnimation($bodyProp, $anim)
    } elseif ($mode -eq 'pulse' -and $seconds -gt 0.0) {
        $script:barFlowShift.Y = [double]$script:barH * 0.18
        $peak = [double]$barCfg.opacity
        $script:barFlow.Opacity = $peak
        $anim = [System.Windows.Media.Animation.DoubleAnimation]::new($peak * 0.28, $peak, [TimeSpan]::FromSeconds($seconds))
        $anim.AutoReverse = $true
        $anim.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        $script:barFlow.BeginAnimation($opacityProp, $anim)
    }
    Update-BarAppearance ([bool]$script:ballHover)
}

function Set-Tone([string]$tone) {
    if (-not $script:tones.ContainsKey($tone)) { $tone = 'idle' }
    $script:tone = $tone
    $cfg = $script:tones[$tone]
    $script:toneCfg = $cfg
    $brushKey = [string]$cfg.ball
    if ($script:ballHover) {
        $solidBrush = $script:window.FindResource($brushKey + 'Solid')
        if ($null -ne $solidBrush) { $brushKey = $brushKey + 'Solid' }
    }
    $brush = $script:window.FindResource($brushKey)
    if ($null -ne $brush) { $script:ball.Fill = $brush }
    $script:ring.Stroke = New-ColorBrush ([string]$cfg.ring)
    $script:ring.Opacity = [double]$cfg.ringOpacity
    if ($null -eq $cfg.dash) { $script:ring.StrokeDashArray = $null }
    else {
        $d = New-Object System.Windows.Media.DoubleCollection
        foreach ($v in $cfg.dash) { [void]$d.Add([double]$v) }
        $script:ring.StrokeDashArray = $d
    }
    $script:ballShadow.Color = [System.Windows.Media.ColorConverter]::ConvertFromString([string]$cfg.shadow)
    $script:ballShadow.Opacity = [double]$cfg.shadowOpacity
    Stop-Rotate
    if ([double]$cfg.rotate -gt 0) { Start-Rotate ([double]$cfg.rotate) }
    Start-Breath ([double]$cfg.breathFrom) ([double]$cfg.breathTo) ([double]$cfg.breathSec)
    if ($cfg.shake) { Start-Shake } else { Stop-Shake }
    if ($tone -eq 'idle') { Start-LogoBob } else { Stop-LogoBob }
    Apply-BarTone $tone
    Write-Log "tone -> $tone"
}

function Set-BallHover([bool]$active) {
    if ($script:ballHover -eq $active) { Update-PanelAppearance; return }
    $script:ballHover = $active
    if ($active) {
        if ($null -ne $script:toneCfg) {
            $solidBrush = $script:window.FindResource(([string]$script:toneCfg.ball) + 'Solid')
            if ($null -ne $solidBrush) { $script:ball.Fill = $solidBrush }
        }
        $script:glassVisual.Opacity = 1.0
    } else {
        if ($null -ne $script:toneCfg) {
            $frostedBrush = $script:window.FindResource([string]$script:toneCfg.ball)
            if ($null -ne $frostedBrush) { $script:ball.Fill = $frostedBrush }
        }
        $script:glassVisual.Opacity = $script:opacityValue
    }
    Update-BarAppearance $active
    Update-PanelAppearance
}

function Set-Hover([double]$to) {
    $dur = [TimeSpan]::FromMilliseconds(120)
    foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
        $a = [System.Windows.Media.Animation.DoubleAnimation]::new($to, $dur)
        $script:hoverScale.BeginAnimation($prop, $a)
    }
}

# ---------------------------------------------------------------- edge docking
function Get-DockHintText([string]$side) {
    $key = 'dockHintRight'
    switch ($side) {
        'left' { $key = 'dockHintLeft' }
        'right' { $key = 'dockHintRight' }
        'top' { $key = 'dockHintTop' }
        'bottom' { $key = 'dockHintBottom' }
        'left+top' { $key = 'dockHintLeftTop' }
        'right+top' { $key = 'dockHintRightTop' }
        'left+bottom' { $key = 'dockHintLeftBottom' }
        'right+bottom' { $key = 'dockHintRightBottom' }
    }
    $entry = $script:ui.PSObject.Properties[$key]
    if ($null -ne $entry -and $null -ne $entry.Value -and [string]$entry.Value -ne '') { return [string]$entry.Value }
    return 'Release to dock'
}

function Hide-DockGuideVisual {
    if (-not $script:dockGuideShown) { return }
    try {
        $from = [double]$script:guideLayer.Opacity
        $fade = [System.Windows.Media.Animation.DoubleAnimation]::new($from, 0.0, [TimeSpan]::FromMilliseconds(110))
        $script:guideLayer.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade)
        $script:guideHideTimer.Stop()
        $script:guideHideTimer.Start()
    } catch {
        $script:dockGuideShown = $false
        try { $script:guideWindow.Hide() } catch { }
    }
}

function Show-DockGuide($hit, $work, [double]$centerX, [double]$centerY, [bool]$animate) {
    $vs = Get-VirtualScreen
    $script:guideWindow.Left = $vs.left
    $script:guideWindow.Top = $vs.top
    $script:guideWindow.Width = $vs.width
    $script:guideWindow.Height = $vs.height
    $wasShown = $script:dockGuideShown
    if (-not $wasShown) {
        $script:guideWindow.Show()
        $script:dockGuideShown = $true
        # Both windows are topmost; keep the glass ball above the light rail
        # so the beam appears to pass behind the glass instead of across it.
        if ($script:hwnd -ne [IntPtr]::Zero) {
            [void][DshBallNative]::SetWindowPos($script:hwnd, [IntPtr](-1), 0, 0, 0, 0, 0x13)
        }
    }
    $script:guideHideTimer.Stop()
    if ($animate) {
        $script:guideLayer.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
        $script:guideLayer.Opacity = 0.0
        $fade = [System.Windows.Media.Animation.DoubleAnimation]::new(0.0, 1.0, [TimeSpan]::FromMilliseconds(110))
        $script:guideLayer.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade)
    } elseif (-not $wasShown) {
        $script:guideLayer.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $null)
        $script:guideLayer.Opacity = 1.0
    }
    foreach ($rail in @($script:railLeft, $script:railRight, $script:railTop, $script:railBottom)) {
        $rail.Visibility = [System.Windows.Visibility]::Collapsed
    }
    $railW = 3.0
    $railLen = [Math]::Max(104.0, [Math]::Min(176.0, $script:size * 2.45))
    $edgeGap = 3.0
    $axisPad = 14.0
    if ($hit.xSide -eq 'left' -or $hit.xSide -eq 'right') {
        $lo = $work.top + $axisPad + $railLen / 2.0
        $hi = $work.bottom - $axisPad - $railLen / 2.0
        $railCY = $centerY
        if ($hi -lt $lo) { $railCY = ($work.top + $work.bottom) / 2.0 }
        elseif ($railCY -lt $lo) { $railCY = $lo } elseif ($railCY -gt $hi) { $railCY = $hi }
        if ($hit.xSide -eq 'left') {
            $rail = $script:railLeft
            $railX = $work.left + $edgeGap
        } else {
            $rail = $script:railRight
            $railX = $work.right - $edgeGap - $railW
        }
        $rail.Width = $railW
        $rail.Height = $railLen
        [System.Windows.Controls.Canvas]::SetLeft($rail, $railX - $vs.left)
        [System.Windows.Controls.Canvas]::SetTop($rail, $railCY - $railLen / 2.0 - $vs.top)
        $rail.Visibility = [System.Windows.Visibility]::Visible
    }
    if ($hit.ySide -eq 'top' -or $hit.ySide -eq 'bottom') {
        $lo = $work.left + $axisPad + $railLen / 2.0
        $hi = $work.right - $axisPad - $railLen / 2.0
        $railCX = $centerX
        if ($hi -lt $lo) { $railCX = ($work.left + $work.right) / 2.0 }
        elseif ($railCX -lt $lo) { $railCX = $lo } elseif ($railCX -gt $hi) { $railCX = $hi }
        if ($hit.ySide -eq 'top') {
            $rail = $script:railTop
            $railY = $work.top + $edgeGap
        } else {
            $rail = $script:railBottom
            $railY = $work.bottom - $edgeGap - $railW
        }
        $rail.Width = $railLen
        $rail.Height = $railW
        [System.Windows.Controls.Canvas]::SetLeft($rail, $railCX - $railLen / 2.0 - $vs.left)
        [System.Windows.Controls.Canvas]::SetTop($rail, $railY - $vs.top)
        $rail.Visibility = [System.Windows.Visibility]::Visible
    }
    $script:hintText.Text = Get-DockHintText ([string]$hit.side)
    $script:hintPill.Visibility = [System.Windows.Visibility]::Visible
    $script:hintPill.Measure([System.Windows.Size]::new([double]::PositiveInfinity, [double]::PositiveInfinity))
    $pillW = [double]$script:hintPill.DesiredSize.Width
    $pillH = [double]$script:hintPill.DesiredSize.Height
    if ($pillW -lt 1.0) { $pillW = 170.0 }
    if ($pillH -lt 1.0) { $pillH = 36.0 }
    $ballR = $script:size / 2.0
    $pillGap = 15.0
    $px = $centerX - $pillW / 2.0
    $py = $centerY - $pillH / 2.0
    if ($hit.xSide -eq 'right') { $px = $centerX - $ballR - $pillGap - $pillW }
    elseif ($hit.xSide -eq 'left') { $px = $centerX + $ballR + $pillGap }
    elseif ($hit.ySide -eq 'bottom') { $py = $centerY - $ballR - $pillGap - $pillH }
    elseif ($hit.ySide -eq 'top') { $py = $centerY + $ballR + $pillGap }
    $minPX = $work.left + 10.0
    $maxPX = $work.right - $pillW - 10.0
    if ($maxPX -lt $minPX) { $maxPX = $minPX }
    if ($px -lt $minPX) { $px = $minPX } elseif ($px -gt $maxPX) { $px = $maxPX }
    $minPY = $work.top + 10.0
    $maxPY = $work.bottom - $pillH - 10.0
    if ($maxPY -lt $minPY) { $maxPY = $minPY }
    if ($py -lt $minPY) { $py = $minPY } elseif ($py -gt $maxPY) { $py = $maxPY }
    [System.Windows.Controls.Canvas]::SetLeft($script:hintPill, $px - $vs.left)
    [System.Windows.Controls.Canvas]::SetTop($script:hintPill, $py - $vs.top)
}

function Update-DockPreview {
    try {
        if (-not $script:dragging -or -not $script:edgeSnap) {
            if ($script:dockPreviewSide -ne '') {
                $script:dockPreviewSide = ''
                Hide-DockGuideVisual
            }
            return
        }
        $centerX = [double]$script:window.Left + $script:W / 2.0
        $centerY = [double]$script:window.Top + $script:W / 2.0
        $work = Get-MonitorWorkArea $centerX $centerY
        $wasActive = $script:dockPreviewSide -ne ''
        $threshold = Get-DockThreshold $script:size $wasActive
        $hit = Get-DockHit $centerX $centerY $script:size $work $threshold
        # Left, right and top can carry the folded glass rail. The bottom edge
        # remains free. At a corner only the winning edge is previewed.
        $railSide = Select-DockRailSide $hit
        if ($railSide -eq 'top') {
            $hit.xSide = ''
            $hit.ySide = 'top'
            $hit.side = 'top'
        } else {
            $hit.xSide = $railSide
            $hit.ySide = ''
            $hit.side = $railSide
        }
        if ($hit.side -eq '') {
            if ($wasActive) {
                $script:dockPreviewSide = ''
                Hide-DockGuideVisual
                Write-Log 'dock preview cleared'
            }
            return
        }
        $changed = ($hit.side -ne $script:dockPreviewSide)
        $animate = ($script:dockPreviewSide -eq '')
        $script:dockPreviewSide = [string]$hit.side
        Show-DockGuide $hit $work $centerX $centerY $animate
        if ($changed) { Write-Log "dock preview -> $($hit.side)" }
    } catch { Write-Log "dock preview failed: $($_.Exception.Message)" }
}

function Stop-DockSquash {
    if ($null -eq $script:squashScale) { return }
    foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
        $script:squashScale.BeginAnimation($prop, $null)
    }
    $script:squashScale.ScaleX = 1.0
    $script:squashScale.ScaleY = 1.0
}

function Stop-BarAnim {
    param([switch]$Settle)
    if ($null -ne $script:barAnim -and $Settle) {
        $a = $script:barAnim
        $script:baseLeft = [double]$a.toX
        $script:baseTop = [double]$a.toY
        try { $script:window.Left = $script:baseLeft; $script:window.Top = $script:baseTop } catch { }
    }
    if ($null -ne $script:barTimer) { $script:barTimer.Stop() }
    $script:barAnim = $null
}

function Enter-BarMode([string]$side, [bool]$animated) {
    try {
        $normalized = Normalize-DockSide $side
        if ($normalized -ne 'left' -and $normalized -ne 'right' -and $normalized -ne 'top') { return }
        if ($null -ne $script:barAnim) { Stop-BarAnim }
        $script:dockPreviewSide = ''
        $script:dockSide = $normalized
    $script:collapsed = $true
    Set-BarOrientation $normalized
    $script:ballHost.Visibility = [System.Windows.Visibility]::Collapsed
    $script:barHost.Visibility = [System.Windows.Visibility]::Visible
    # Rebuild the tone animation now that the rail orientation is known: the
    # top rail rotates its glass canvas, so travel must run right-to-left in
    # local coordinates to read left-to-right on screen.
    if (-not [string]::IsNullOrEmpty($script:tone)) { Apply-BarTone $script:tone }
    else { Update-BarAppearance ([bool]$script:ballHover) }
        $fromX = [double]$script:baseLeft
        $fromY = [double]$script:baseTop
        $fromCX = $fromX + $script:W / 2.0
        $fromCY = $fromY + $script:W / 2.0
        $work = Get-MonitorWorkArea $fromCX $fromCY
        $pos = Get-BarPlacement $fromCX $fromCY $normalized $work
        if ($null -eq $pos) { return }
        $script:barWork = $work
        # The overlay already animates its glass continuously; keep dock motion
        # consistent across sessions where the Windows animation flag is off.
        $canAnimate = $animated
        $ease = [System.Windows.Media.Animation.CubicEase]::new()
        $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut
        foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
            $script:barMorphScale.BeginAnimation($prop, $null)
        }
        if ($canAnimate) {
            $morphDur = [TimeSpan]::FromMilliseconds(230)
            $sx = [System.Windows.Media.Animation.DoubleAnimation]::new(1.82, 1.0, $morphDur)
            $sy = [System.Windows.Media.Animation.DoubleAnimation]::new(0.72, 1.0, $morphDur)
            $sx.EasingFunction = $ease
            $sy.EasingFunction = $ease
            $script:barMorphScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $sx)
            $script:barMorphScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $sy)
            $dx = [double]$pos.x - $fromX
            $dy = [double]$pos.y - $fromY
            $dist = [Math]::Sqrt($dx * $dx + $dy * $dy)
            $duration = [Math]::Min(260.0, [Math]::Max(160.0, 130.0 + $dist * 1.4))
            $script:barAnim = @{ fromX = $fromX; fromY = $fromY; toX = [double]$pos.x; toY = [double]$pos.y; duration = $duration; started = [DateTime]::UtcNow; side = $normalized }
            $script:barTimer.Start()
            Write-Log "bar forming side=$normalized duration=$([Math]::Round($duration,0))ms"
    } else {
        $script:barMorphScale.ScaleX = 1.0
        $script:barMorphScale.ScaleY = 1.0
        $script:baseLeft = [double]$pos.x
        $script:baseTop = [double]$pos.y
        Set-CompactWindow
        Save-Position
        Write-Log "bar resting side=$normalized x=$([Math]::Round($script:baseLeft,1)) y=$([Math]::Round($script:baseTop,1))"
    }
        Update-DockLabel
        if ($script:panelOpen) { [void](Set-PanelPlacement) }
    } catch { Write-Log "enter bar failed: $($_.Exception.Message)" }
}

function Step-BarAnim {
    try {
        if ($null -eq $script:barAnim) { return }
        $a = $script:barAnim
        $elapsed = ([DateTime]::UtcNow - $a.started).TotalMilliseconds
        $t = $elapsed / [double]$a.duration
        if ($t -ge 1.0) {
            $script:baseLeft = [double]$a.toX
            $script:baseTop = [double]$a.toY
            Set-CompactWindow
            Update-DockLabel
            if ($null -ne $script:barTimer) { $script:barTimer.Stop() }
            $script:barAnim = $null
            Save-Position
            Write-Log "bar resting side=$($a.side) x=$([Math]::Round($script:baseLeft,1)) y=$([Math]::Round($script:baseTop,1))"
            return
        }
        if ($t -lt 0.0) { $t = 0.0 }
        $remaining = 1.0 - $t
        $progress = 1.0 - $remaining * $remaining * $remaining
        $script:baseLeft = [double]$a.fromX + ([double]$a.toX - [double]$a.fromX) * $progress
        $script:baseTop = [double]$a.fromY + ([double]$a.toY - [double]$a.fromY) * $progress
        $script:window.Left = $script:baseLeft
        $script:window.Top = $script:baseTop
    } catch {
        Write-Log "bar animation failed: $($_.Exception.Message)"
        Stop-BarAnim
    }
}

function Exit-BarMode {
    param([switch]$PreservePosition)
    Stop-BarAnim -Settle
    foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
        $script:barMorphScale.BeginAnimation($prop, $null)
    }
    $script:barMorphScale.ScaleX = 1.0
    $script:barMorphScale.ScaleY = 1.0
    $wasCollapsed = [bool]$script:collapsed
    $script:collapsed = $false
    $script:dockSide = ''
    Set-BarOrientation ''
    if (-not [string]::IsNullOrEmpty($script:tone)) { Apply-BarTone $script:tone }
    Update-DockLabel
    $script:barHost.Visibility = [System.Windows.Visibility]::Collapsed
    $script:ballHost.Visibility = [System.Windows.Visibility]::Visible
    if (-not $PreservePosition) {
        $p = Get-ClampedPosition $script:baseLeft $script:baseTop
        $script:baseLeft = $p.x
        $script:baseTop = $p.y
    }
    if ($null -ne $script:toneCfg) {
        $brushKey = [string]$script:toneCfg.ball
        if ($script:ballHover) {
            $solid = $script:window.FindResource($brushKey + 'Solid')
            if ($null -ne $solid) { $brushKey = $brushKey + 'Solid' }
            $script:glassVisual.Opacity = 1.0
        } else { $script:glassVisual.Opacity = $script:opacityValue }
        $brush = $script:window.FindResource($brushKey)
        if ($null -ne $brush) { $script:ball.Fill = $brush }
    }
    Set-CompactWindow
    if ($script:panelOpen) { [void](Set-PanelPlacement) }
    if ($wasCollapsed) { Write-Log 'bar expanded to ball' }
}

function Test-CursorOnOverlay {
    if ($script:hwnd -eq [IntPtr]::Zero) { return $false }
    if (-not $script:collapsed) { return [DshBallNative]::CursorInWindow($script:hwnd) }
    try {
        $scale = Get-DisplayScale
        $cx = [double][DshBallNative]::CursorX() / [double]$scale.x
        $cy = [double][DshBallNative]::CursorY() / [double]$scale.y
        $centerX = $script:baseLeft + $script:W / 2.0
        $centerY = $script:baseTop + $script:W / 2.0
        if ($script:barHorizontal) {
            $overBar = ([Math]::Abs($cx - $centerX) -le ($script:barH / 2.0 + 8.0)) -and ([Math]::Abs($cy - $centerY) -le $script:barHitHalfW)
        } else {
            $overBar = ([Math]::Abs($cx - $centerX) -le $script:barHitHalfW) -and ([Math]::Abs($cy - $centerY) -le ($script:barH / 2.0 + 8.0))
        }
        if ($overBar) { return $true }
        if ($script:labelShown -and (Test-DockBadgeHit -CursorX $cx -CursorY $cy -Badge $script:dockBadgeRect -Inflate 4.0)) { return $true }
        return $false
    } catch { return $false }
}

function Stop-DockSnap {
    param([switch]$Settle)
    if ($null -ne $script:snapAnim -and $Settle) {
        $a = $script:snapAnim
        $script:baseLeft = [double]$a.toX
        $script:baseTop = [double]$a.toY
        if ($null -ne $script:snapTimer) { $script:snapTimer.Stop() }
        $script:snapAnim = $null
        try { $script:window.Left = $script:baseLeft; $script:window.Top = $script:baseTop } catch { }
        Enter-BarMode ([string]$a.side) $false
        return
    }
    if ($null -ne $script:snapTimer) { $script:snapTimer.Stop() }
    $script:snapAnim = $null
}

function Step-DockSnap {
    try {
        if ($null -eq $script:snapAnim) { return }
        $a = $script:snapAnim
        $elapsed = ([DateTime]::UtcNow - $a.started).TotalMilliseconds
        $t = $elapsed / [double]$a.duration
        if ($t -ge 1.0) {
            $script:baseLeft = [double]$a.toX
            $script:baseTop = [double]$a.toY
            Set-CompactWindow
            if ($null -ne $script:snapTimer) { $script:snapTimer.Stop() }
            $script:snapAnim = $null
            Write-Log "dock reached side=$($a.side), folding"
            Enter-BarMode ([string]$a.side) $true
            return
        }
        if ($t -lt 0.0) { $t = 0.0 }
        $remaining = 1.0 - $t
        $progress = 1.0 - $remaining * $remaining * $remaining
        $script:baseLeft = [double]$a.fromX + ([double]$a.toX - [double]$a.fromX) * $progress
        $script:baseTop = [double]$a.fromY + ([double]$a.toY - [double]$a.fromY) * $progress
        $script:window.Left = $script:baseLeft
        $script:window.Top = $script:baseTop
    } catch {
        Write-Log "dock animation failed: $($_.Exception.Message)"
        Stop-DockSnap
    }
}

function Start-DockSnap([double]$toX, [double]$toY, [string]$side) {
    Stop-DockSnap
    $fromX = [double]$script:window.Left
    $fromY = [double]$script:window.Top
    $script:dockSide = Normalize-DockSide $side
    $dx = $toX - $fromX
    $dy = $toY - $fromY
    $distance = [Math]::Sqrt($dx * $dx + $dy * $dy)
    $animate = $distance -ge 0.5
    if (-not $animate) {
        Enter-BarMode $script:dockSide $false
        return
    }
    $duration = [Math]::Min(320.0, [Math]::Max(200.0, 165.0 + $distance * 0.8))
    $script:snapAnim = @{ fromX = $fromX; fromY = $fromY; toX = $toX; toY = $toY; duration = $duration; started = [DateTime]::UtcNow; side = $script:dockSide }
    $script:snapTimer.Start()
    Write-Log "dock settling side=$script:dockSide duration=$([Math]::Round($duration,0))ms"
}

# ---------------------------------------------------------------- panel content
function Get-RelativeTime($epochMs) {
    if (-not (Test-Number $epochMs)) { return [string]$script:ui.justNow }
    $nowMs = [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
    $delta = [Math]::Max(0.0, [double]$nowMs - [double]$epochMs)
    $sec = [int][Math]::Floor($delta / 1000.0)
    if ($sec -lt 5) { return [string]$script:ui.justNow }
    if ($sec -lt 60) { return [string]($script:ui.secondsAgo -f $sec) }
    if ($sec -lt 3600) { return [string]($script:ui.minutesAgo -f [int][Math]::Floor($sec / 60.0)) }
    if ($sec -lt 86400) { return [string]($script:ui.hoursAgo -f [int][Math]::Floor($sec / 3600.0)) }
    return [string]($script:ui.daysAgo -f [int][Math]::Floor($sec / 86400.0))
}

function Get-ActivityText {
    $latestAt = $null
    $latestLabel = ''
    foreach ($r in @($script:currentRows)) {
        if ($null -eq $r -or -not (Test-Number $r.at)) { continue }
        $at = [double]$r.at
        if ($null -eq $latestAt -or $at -gt $latestAt) {
            $latestAt = $at
            $latestLabel = [string]$r.label
        }
    }
    if ($null -eq $latestAt) { return [string]$script:ui.noActivity }
    $rel = Get-RelativeTime $latestAt
    if ([string]::IsNullOrEmpty($latestLabel)) { return $rel }
    return [string]($script:ui.activityFormat -f $latestLabel, $rel)
}

function Update-PanelActivity {
    $text = Get-ActivityText
    if ($text -ne $script:lastActivityText) {
        $script:lastActivityText = $text
        if ($script:panelOpen) { $script:activityText.Text = $text }
    }
    Update-PanelRowTimes
}

function Update-PanelRowTimes {
    if (-not $script:panelOpen) { return }
    foreach ($slot in @($script:rowTimeSlots)) {
        try {
            $text = Get-RelativeTime $slot.at
            if ($slot.block.Text -ne $text) { $slot.block.Text = $text }
        } catch { }
    }
}

function Get-RowsSignature($rows) {
    $sb = New-Object System.Text.StringBuilder
    foreach ($r in @($rows)) {
        if ($null -eq $r) { continue }
        [void]$sb.Append([string]$r.id).Append('|').Append([string]$r.title).Append('|').Append([string]$r.tone).Append('|').Append([string]$r.label).Append('|').Append([string]$r.reminder).Append('|').Append([string]$r.waitKind)
        if ($null -ne $r.reminder) { [void]$sb.Append('|').Append([string]$r.at) }
        [void]$sb.Append("`n")
    }
    return $sb.ToString()
}

function Test-AutoPaused {
    return [bool]($script:ballHover -or $script:panelHover -or $script:menuOpen -or $script:activating -or ($script:panelMode -eq 'auto' -and $script:panelWindow.IsKeyboardFocusWithin))
}

function Update-PanelFooter {
    $t = $script:themes[$script:panelTheme]
    $text = ''
    $color = [string]$t.footer
    if ($script:activating) {
        $text = [string]$script:ui.footerActivating
    } elseif (-not [string]::IsNullOrEmpty($script:footerError)) {
        $text = [string]$script:footerError
        $color = [string]$t.error
    } elseif ($script:panelMode -eq 'preview') {
        if ($script:overflowTotal -gt 0) { $text = [string]($script:ui.footerMorePreview -f $script:overflowTotal) } else { $text = [string]$script:ui.footerPreview }
    } elseif ($script:panelMode -eq 'auto') {
        if ($script:autoWaitingForInteraction) {
            $text = [string]$script:ui.footerWaitInteraction
        } elseif ($script:autoRemainingMs -ge 0.0) {
            $seconds = [int][Math]::Max(0.0, [Math]::Ceiling($script:autoRemainingMs / 1000.0))
            if (Test-AutoPaused) { $text = [string]($script:ui.footerAutoPaused -f $seconds) }
            else { $text = [string]($script:ui.footerCountdown -f $seconds) }
        } else {
            $text = [string]$script:ui.footerAutoNever
        }
    } else {
        if ($script:overflowTotal -gt 0) { $text = [string]($script:ui.footerMorePinned -f $script:overflowTotal) } else { $text = [string]$script:ui.footerPinned }
    }
    if ($script:panelFooter.Text -ne $text) {
        $script:panelFooter.Text = $text
    }
    $script:panelFooter.Foreground = New-ColorBrush $color
}

function Update-PanelHeader {
    $t = $script:themes[$script:panelTheme]
    $rows = @($script:currentRows)
    $waitCount = 0; $errorCount = 0; $completedCount = 0
    foreach ($r in $rows) {
        if ($null -eq $r -or $null -eq $r.reminder) { continue }
        if ($r.reminder -eq 'waiting') { $waitCount++ }
        elseif ($r.reminder -eq 'error') { $errorCount++ }
        elseif ($r.reminder -eq 'completed') { $completedCount++ }
    }
    $runCount = 0; $remCount = 0
    if ($null -ne $script:snapshot) {
        if (Test-Number $script:snapshot.runningCount) { $runCount = [int]$script:snapshot.runningCount }
        if (Test-Number $script:snapshot.reminderCount) { $remCount = [int]$script:snapshot.reminderCount }
    }
    if ($remCount -eq 0) { $remCount = $waitCount + $errorCount + $completedCount }

    $title = [string]$script:ui.headerIdle
    $accentKey = 'idle'
    if ($waitCount -gt 0) { $title = [string]$script:ui.headerWaiting; $accentKey = 'waiting' }
    elseif ($errorCount -gt 0) { $title = [string]$script:ui.headerError; $accentKey = 'error' }
    elseif ($runCount -gt 0) {
        $title = [string]$script:ui.headerRunning
        $accentKey = 'thinking'
        foreach ($r in $rows) {
            if ($null -ne $r -and $r.isRunning -eq $true -and $t.ContainsKey([string]$r.tone)) { $accentKey = [string]$r.tone; break }
        }
    } elseif ($completedCount -gt 0) { $title = [string]$script:ui.headerCompleted; $accentKey = 'completed' }

    $accent = New-ColorBrush ([string]$t[$accentKey])
    $script:headerTitle.Text = $title
    $script:headerTitle.Foreground = New-ColorBrush ([string]$t.primary)
    $script:headerDot.Background = $accent
    $script:divider.Background = New-ColorBrush ([string]$t.divider)
    $script:activityText.Text = Get-ActivityText
    $script:activityText.Foreground = New-ColorBrush ([string]$t.secondary)
    $script:runNumber.Text = [string]$runCount
    $script:reminderNumber.Text = [string]$remCount
    if ($runCount -gt 0) { $script:runNumber.Foreground = New-ColorBrush ([string]$t.thinking) } else { $script:runNumber.Foreground = New-ColorBrush ([string]$t.tertiary) }
    if ($remCount -gt 0) { $script:reminderNumber.Foreground = New-ColorBrush ([string]$t.waiting) } else { $script:reminderNumber.Foreground = New-ColorBrush ([string]$t.tertiary) }
    $script:runLabel.Text = [string]$script:ui.runLabel
    $script:reminderLabel.Text = [string]$script:ui.reminderLabel
    $script:runLabel.Foreground = New-ColorBrush ([string]$t.secondary)
    $script:reminderLabel.Foreground = New-ColorBrush ([string]$t.secondary)
    $pinned = ($script:panelMode -eq 'pinned')
    if ($pinned) {
        $script:pinButton.Content = [string][char]0xE840
        $script:pinButton.ToolTip = [string]$script:ui.pinTipUnpin
        [System.Windows.Automation.AutomationProperties]::SetName($script:pinButton, [string]$script:ui.pinNameUnpin)
        $script:pinButton.Background = New-ColorBrush ([string]$t.pinActiveBg)
        $script:pinButton.BorderBrush = New-ColorBrush ([string]$t.pinActiveBg)
        $script:pinButton.Foreground = New-ColorBrush ([string]$t.pinActiveFg)
    } else {
        $script:pinButton.Content = [string][char]0xE840
        $script:pinButton.ToolTip = [string]$script:ui.pinTipPin
        [System.Windows.Automation.AutomationProperties]::SetName($script:pinButton, [string]$script:ui.pinNamePin)
        $script:pinButton.Background = New-ColorBrush ([string]$t.controlBg)
        $script:pinButton.BorderBrush = New-ColorBrush ([string]$t.divider)
    $script:pinButton.Foreground = New-ColorBrush ([string]$t.controlFg)
    }
    $script:closeButton.ToolTip = [string]$script:ui.closeTip
    [System.Windows.Automation.AutomationProperties]::SetName($script:closeButton, [string]$script:ui.closeName)
    $script:closeButton.Background = New-ColorBrush ([string]$t.controlBg)
    $script:closeButton.BorderBrush = New-ColorBrush ([string]$t.divider)
    $script:closeButton.Foreground = New-ColorBrush ([string]$t.controlFg)
    $script:clearButton.Content = [string][char]0xE74D
    $script:clearButton.ToolTip = [string]$script:ui.clearAllTip
    [System.Windows.Automation.AutomationProperties]::SetName($script:clearButton, [string]$script:ui.clearName)
    $script:clearButton.Background = New-ColorBrush ([string]$t.controlBg)
    $script:clearButton.BorderBrush = New-ColorBrush ([string]$t.divider)
    $script:clearButton.Foreground = New-ColorBrush ([string]$t.controlFg)
    if ($remCount -gt 0) { $script:clearButton.Visibility = [System.Windows.Visibility]::Visible }
    else { $script:clearButton.Visibility = [System.Windows.Visibility]::Collapsed }
    Update-PanelFooter
}

function New-RowControl($row) {
    $t = $script:themes[$script:panelTheme]
    $toneKey = [string]$row.tone
    $accentHex = [string]$t[$toneKey]
    if ([string]::IsNullOrEmpty($accentHex)) { $accentHex = [string]$t.secondary }
    $accent = New-ColorBrush $accentHex
    $primary = New-ColorBrush ([string]$t.primary)
    $tertiary = New-ColorBrush ([string]$t.tertiary)
    $font = [System.Windows.Media.FontFamily]::new('Microsoft YaHei UI, Segoe UI')

    $border = [System.Windows.Controls.Border]::new()
    $border.Height = 44
    $border.Margin = [System.Windows.Thickness]::new(0, 1, 0, 1)
    $border.CornerRadius = [System.Windows.CornerRadius]::new(13)
    $border.Background = [System.Windows.Media.Brushes]::Transparent
    $border.BorderBrush = [System.Windows.Media.Brushes]::Transparent
    $border.BorderThickness = [System.Windows.Thickness]::new(2)
    $border.Padding = [System.Windows.Thickness]::new(9, 0, 7, 0)
    $border.Focusable = $true
    $border.Tag = $row

    $grid = [System.Windows.Controls.Grid]::new()
    $c0 = [System.Windows.Controls.ColumnDefinition]::new(); $c0.Width = [System.Windows.GridLength]::Auto
    $c1 = [System.Windows.Controls.ColumnDefinition]::new(); $c1.Width = [System.Windows.GridLength]::new(1, [System.Windows.GridUnitType]::Star)
    $c2 = [System.Windows.Controls.ColumnDefinition]::new(); $c2.Width = [System.Windows.GridLength]::Auto
    $c3 = [System.Windows.Controls.ColumnDefinition]::new(); $c3.Width = [System.Windows.GridLength]::Auto
    [void]$grid.ColumnDefinitions.Add($c0); [void]$grid.ColumnDefinitions.Add($c1); [void]$grid.ColumnDefinitions.Add($c2); [void]$grid.ColumnDefinitions.Add($c3)

    $beadHost = [System.Windows.Controls.Grid]::new()
    $beadHost.Width = 14; $beadHost.Height = 14
    $beadHost.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $halo = [System.Windows.Shapes.Ellipse]::new(); $halo.Width = 13; $halo.Height = 13; $halo.Fill = $accent; $halo.Opacity = 0.22
    $dot = [System.Windows.Shapes.Ellipse]::new(); $dot.Width = 7; $dot.Height = 7; $dot.Fill = $accent
    [void]$beadHost.Children.Add($halo); [void]$beadHost.Children.Add($dot)
    [System.Windows.Controls.Grid]::SetColumn($beadHost, 0)
    [void]$grid.Children.Add($beadHost)

    $title = [System.Windows.Controls.TextBlock]::new()
    $title.FontFamily = $font; $title.FontSize = 13; $title.FontWeight = [System.Windows.FontWeights]::Medium
    $title.Foreground = $primary; $title.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
    $title.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $title.Margin = [System.Windows.Thickness]::new(10, 0, 0, 0)
    $displayTitle = [string]$row.title
    if ([string]::IsNullOrWhiteSpace($displayTitle)) { $displayTitle = [string]$script:ui.untitled }
    $title.Text = $displayTitle
    [System.Windows.Controls.Grid]::SetColumn($title, 1)
    [void]$grid.Children.Add($title)

    $meta = [System.Windows.Controls.StackPanel]::new()
    $meta.Orientation = [System.Windows.Controls.Orientation]::Vertical
    $meta.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $meta.Margin = [System.Windows.Thickness]::new(8, 0, 0, 0)
    $status = [System.Windows.Controls.TextBlock]::new()
    $status.FontFamily = $font; $status.FontSize = 11; $status.FontWeight = [System.Windows.FontWeights]::SemiBold
    $status.Foreground = $accent; $status.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
    $status.Text = [string]$row.label
    $time = [System.Windows.Controls.TextBlock]::new()
    $time.FontFamily = $font; $time.FontSize = 10.5; $time.Foreground = $tertiary
    $time.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
    $time.Margin = [System.Windows.Thickness]::new(0, 1, 0, 0)
    $time.Text = Get-RelativeTime $row.at
    [void]$script:rowTimeSlots.Add(@{ block = $time; at = $row.at })
    [void]$meta.Children.Add($status); [void]$meta.Children.Add($time)
    [System.Windows.Controls.Grid]::SetColumn($meta, 2)
    [void]$grid.Children.Add($meta)

    $arrow = [System.Windows.Controls.TextBlock]::new()
    $arrow.Text = [string][char]0x203A
    $arrow.FontFamily = [System.Windows.Media.FontFamily]::new('Segoe UI')
    $arrow.FontSize = 16; $arrow.Foreground = $tertiary
    $arrow.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $arrow.Margin = [System.Windows.Thickness]::new(6, 0, 0, 0)
    [System.Windows.Controls.Grid]::SetColumn($arrow, 3)
    [void]$grid.Children.Add($arrow)
    $border.Child = $grid

    $border.Add_MouseEnter({
        param($s, $e)
        try {
            $th = $script:themes[$script:panelTheme]
            $s.Background = New-ColorBrush ([string]$th.hover)
        } catch { }
    })
    $border.Add_MouseLeave({
        param($s, $e)
        try { if (-not $s.IsKeyboardFocused) { $s.Background = [System.Windows.Media.Brushes]::Transparent } } catch { }
    })
    $border.Add_GotKeyboardFocus({
        param($s, $e)
        try {
            $th = $script:themes[$script:panelTheme]
            if ($null -ne $s.Tag -and $null -ne $s.Tag.tone -and $th.ContainsKey([string]$s.Tag.tone)) { $s.BorderBrush = New-ColorBrush ([string]$th[[string]$s.Tag.tone]) }
        } catch { }
    })
    $border.Add_LostKeyboardFocus({
        param($s, $e)
        try { $s.BorderBrush = [System.Windows.Media.Brushes]::Transparent; $s.Background = [System.Windows.Media.Brushes]::Transparent } catch { }
    })
    $border.Add_MouseLeftButtonUp({
        param($s, $e)
        try { Invoke-RowActivation $s.Tag; $e.Handled = $true } catch { Write-Log 'row click failed' }
    })
    $border.Add_KeyDown({
        param($s, $e)
        try {
            if ($e.Key -eq [System.Windows.Input.Key]::Enter -or $e.Key -eq [System.Windows.Input.Key]::Space) {
                Invoke-RowActivation $s.Tag
                $e.Handled = $true
            }
        } catch { }
    })
    return $border
}

function Update-PanelContent([switch]$Force) {
    if ($null -eq $script:snapshot) { return }
    $rows = @()
    if ($null -ne $script:snapshot.rows) { $rows = @($script:snapshot.rows | Where-Object { $null -ne $_ }) }
    $script:currentRows = $rows
    $sig = Get-RowsSignature $rows
    if (-not $Force -and $script:panelOpen -and $sig -eq $script:renderedRowsKey) {
        Update-PanelHeader
        return
    }
    $oldOffset = 0.0
    if ($script:panelOpen) { $oldOffset = $script:panelScroll.VerticalOffset }
    $script:renderedRowsKey = $sig
    $script:panelItems.Children.Clear()
    $script:rowTimeSlots.Clear()
    $t = $script:themes[$script:panelTheme]
    $script:overflowTotal = 0
    if ($rows.Count -eq 0) {
        $empty = [System.Windows.Controls.TextBlock]::new()
        $empty.Text = [string]$script:ui.emptyList
        $empty.FontSize = 12
        $empty.Foreground = New-ColorBrush ([string]$t.tertiary)
        $empty.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $empty.TextAlignment = [System.Windows.TextAlignment]::Center
        $empty.Margin = [System.Windows.Thickness]::new(8, 16, 8, 16)
        $empty.FontFamily = [System.Windows.Media.FontFamily]::new('Microsoft YaHei UI, Segoe UI')
        [void]$script:panelItems.Children.Add($empty)
        $listHeight = 54.0
    } else {
        foreach ($r in $rows) { [void]$script:panelItems.Children.Add((New-RowControl $r)) }
        $maxRows = 6
        $visible = [Math]::Min($rows.Count, $maxRows)
        if ($rows.Count -gt $maxRows) { $script:overflowTotal = $rows.Count - $maxRows }
        $listHeight = [double]($visible * 46)
    }
    $script:panelScroll.Height = $listHeight
    $script:panelCardHeight = 150.0 + $listHeight
    $script:panelCard.Height = $script:panelCardHeight
    $script:panelWindow.Height = $script:panelCardHeight + 2.0 * $script:panelPad
    Update-PanelHeader
    if ($script:panelOpen) {
        [void](Set-PanelPlacement)
        if ($oldOffset -gt 0.0) {
            $script:panelWindow.UpdateLayout()
            $maxOffset = [Math]::Max(0.0, $script:panelScroll.ScrollableHeight)
            $script:panelScroll.ScrollToVerticalOffset([Math]::Min($oldOffset, $maxOffset))
        }
    }
}

# ---------------------------------------------------------------- panel window lifecycle
function Apply-PanelExStyle {
    if ($script:panelHwnd -eq [IntPtr]::Zero) { return }
    try {
        $ex = [int][DshBallNative]::GetWindowLong($script:panelHwnd, -20)
        $ex = $ex -bor 0x80
        $ex = $ex -band (-bnot 0x08000000)
        $ex = $ex -band (-bnot 0x20)
        # Every panel mode accepts clicks. Preview and auto stay no-activate
        # until the user explicitly pins the panel; they are never click-through.
        if ($script:panelMode -eq 'preview' -or $script:panelMode -eq 'auto') { $ex = $ex -bor 0x08000000 }
        [void][DshBallNative]::SetWindowLong($script:panelHwnd, -20, $ex)
        $script:panelWindow.IsHitTestVisible = $true
    } catch { Write-Log 'panel exstyle update failed' }
}

function Start-AutoCountdown([bool]$force) {
    if ([double]$script:reminderDuration -le 0) {
        $script:autoRemainingMs = -1.0
        $script:autoWaitingForInteraction = $false
    } elseif ($script:waitForInteraction -and -not $force) {
        $script:autoRemainingMs = -1.0
        $script:autoWaitingForInteraction = $true
        $script:interactionBaseline = [DshBallNative]::LastInputTick()
    } else {
        $script:autoRemainingMs = [double]$script:reminderDuration * 1000.0
        $script:autoWaitingForInteraction = $false
    }
    $script:autoLastTick = [DateTime]::UtcNow
    $script:panelInteractiveAt = [DateTime]::UtcNow
}

function Show-Panel([string]$mode) {
    if ($script:sessionLocked -or $null -eq $script:snapshot) { return }
    if ($mode -eq 'preview' -and -not $script:showBubble) { return }
    if ($mode -eq 'auto' -and (-not $script:reminderEnabled -or $script:notificationsPaused)) { return }
    # Never let a hover delay or an arriving reminder unfold a panel beneath
    # the pointer while the user is holding or dragging the ball / rail.
    if (($mode -eq 'preview' -or $mode -eq 'auto') -and ($script:dragging -or $script:pressActive)) { return }
    if ($script:panelOpen) { Set-PanelMode $mode; return }
    $script:panelMode = $mode
    $script:pinnedFromMode = ''
    $script:pinnedAutoRemainingMs = -1.0
    $script:clearingNotifications = $false
    $script:footerError = ''
    $script:renderedRowsKey = ''
    Update-PanelContent -Force
    $placement = Get-PanelPlacement
    $picked = Get-BackdropTheme $placement
    if ($picked -ne $script:panelTheme) {
        Apply-PanelTheme $picked
        Update-PanelContent -Force
    }
    [void](Set-PanelPlacement)
    $script:panelOpen = $true
    Update-DockLabel
    $script:panelHover = $false
    $script:previewLeaveSince = [DateTime]::MinValue
    try {
        $script:panelWindow.ShowActivated = ($mode -eq 'pinned')
        $script:panelWindow.Show()
    } catch { Write-Log "panel show failed: $($_.Exception.Message)"; $script:panelOpen = $false; $script:panelMode = ''; return }
    Apply-PanelExStyle
    if ($mode -eq 'pinned') {
        try { [void]$script:panelWindow.Activate() } catch { }
    }
    if ($mode -eq 'auto') {
        Start-AutoCountdown -force:$false
        Update-PanelFooter
    }
    Update-PanelAppearance
    Write-Log "panel shown mode=$mode theme=$script:panelTheme rows=$($script:currentRows.Count)"
}

function Set-PanelMode([string]$mode) {
    if (-not $script:panelOpen) { Show-Panel $mode; return }
    if ($mode -eq $script:panelMode) { return }
    if ($mode -eq 'preview') { return }
    if ($mode -eq 'auto' -and ($script:panelMode -eq 'pinned' -or $script:panelMode -eq 'preview')) { return }
    $old = $script:panelMode
    if ($mode -eq 'pinned') {
        if ($old -eq 'auto') {
            $script:pinnedFromMode = 'auto'
            $script:pinnedAutoRemainingMs = $script:autoRemainingMs
        } elseif ($old -eq 'preview') {
            $script:pinnedFromMode = 'preview'
            $script:pinnedAutoRemainingMs = -1.0
        }
    }
    $script:panelMode = $mode
    $script:footerError = ''
    Update-PanelContent -Force
    Apply-PanelExStyle
    if ($mode -eq 'pinned') {
        $script:autoRemainingMs = -1.0
        $script:autoWaitingForInteraction = $false
        try {
            $script:panelWindow.Activate()
        } catch { Write-Log 'panel activate failed' }
        Write-Log "panel mode $old -> pinned"
    } elseif ($mode -eq 'auto') {
        Start-AutoCountdown -force:$false
        Write-Log "panel mode $old -> auto"
    }
    Update-PanelAppearance
    Update-PanelFooter
}

function Hide-Panel {
    if (-not $script:panelOpen) { return }
    $old = $script:panelMode
    $script:panelOpen = $false
    $script:panelMode = ''
    $script:panelHover = $false
    $script:autoRemainingMs = -1.0
    $script:autoWaitingForInteraction = $false
    $script:pinnedFromMode = ''
    $script:pinnedAutoRemainingMs = -1.0
    $script:clearingNotifications = $false
    $script:footerError = ''
    $script:renderedRowsKey = ''
    $script:previewLeaveSince = [DateTime]::MinValue
    try { $script:panelWindow.Hide() } catch { }
    try { $script:panelWindow.IsHitTestVisible = $true } catch { }
    Update-HotState
    Update-DockLabel
    Write-Log "panel hidden from=$old"
}

function Get-ReminderKey($row) {
    if ($null -eq $row -or $null -eq $row.reminder) { return '' }
    return ([string]$row.id) + '|' + ([string]$row.reminder) + '|' + ([string]$row.at)
}

function Get-CurrentReminderKeys($rows) {
    $keys = @{}
    foreach ($r in @($rows)) {
        $k = Get-ReminderKey $r
        if (-not [string]::IsNullOrEmpty($k)) { $keys[$k] = $true }
    }
    return $keys
}

function Invoke-NotifySound([string]$type) {
    if (-not $script:soundEnabled) { return }
    $choice = switch ($type) {
        'waiting' { $script:soundWaiting }
        'error' { $script:soundError }
        'completed' { $script:soundCompleted }
        default { 'none' }
    }
    if ([string]::IsNullOrEmpty($choice) -or $choice -eq 'none') { return }
    $file = Join-Path $AssetDir ('sounds\' + [string]$choice + '.wav')
    if (-not (Test-Path -LiteralPath $file)) { Write-Log "sound file missing: $choice"; return }
    try {
        $player = New-Object System.Media.SoundPlayer($file)
        [void]$script:soundPlayers.Add($player)
        $player.Play()
        Write-Log "notify sound $type=$choice"
    } catch { Write-Log "sound play failed: $($_.Exception.Message)" }
}

function Update-HotState {
    if ($script:panelOpen) {
        try { $script:panelHover = ([DshBallNative]::CursorInWindow($script:panelHwnd) -and -not $script:sessionLocked) } catch { $script:panelHover = $false }
    } else { $script:panelHover = $false }
    $want = $script:pointerOnBall -or $script:panelHover -or $script:menuOpen
    if ($want -ne $script:ballHover) {
        Set-BallHover $want
        if ($null -ne $script:toneCfg) {
            if ($want) { Set-Hover ([double]$script:toneCfg.hover) } else { Set-Hover 1.0 }
        }
    }
}

function Update-PointerAndTimers {
    try {
        if ($script:sessionLocked) { return }
        $now = [DateTime]::UtcNow
        # A synthetic / interrupted press may never deliver MouseLeftButtonUp
        # to the overlay. Reconcile with the real button state so a stale
        # press can never keep blocking hover previews after a drag.
        if ($script:pressActive -and (-not $script:dragging) -and ([System.Windows.Input.Mouse]::LeftButton -ne [System.Windows.Input.MouseButtonState]::Pressed)) {
            $script:pressActive = $false
            $script:didDrag = $false
        }
        if ($script:hwnd -ne [IntPtr]::Zero) {
            $over = Test-CursorOnOverlay
            if ($over -ne $script:pointerOnBall) {
                $script:pointerOnBall = $over
                if ($null -ne $script:previewTimer) {
                    if (-not $over) { $script:previewTimer.Stop() }
                    elseif ($script:showBubble -and (-not $script:panelOpen) -and (-not $script:dragging) -and (-not $script:pressActive)) { $script:previewTimer.Stop(); $script:previewTimer.Start() }
                }
            }
        }
        Update-HotState
        if ($script:panelOpen) {
            if ($script:panelMode -eq 'preview') {
                if (-not $script:pointerOnBall -and -not $script:panelHover -and -not $script:menuOpen) {
                    if ($script:previewLeaveSince -eq [DateTime]::MinValue) { $script:previewLeaveSince = $now }
                    elseif (($now - $script:previewLeaveSince).TotalMilliseconds -ge 200.0) { Hide-Panel; return }
                } else { $script:previewLeaveSince = [DateTime]::MinValue }
            }
            if ($script:panelOpen -and $script:panelMode -eq 'auto') {
                if ($script:autoWaitingForInteraction) {
                    if ([DshBallNative]::LastInputTick() -ne $script:interactionBaseline) {
                        $script:autoWaitingForInteraction = $false
                        $script:autoRemainingMs = [double]$script:reminderDuration * 1000.0
                        $script:autoLastTick = $now
                        $script:panelInteractiveAt = $now
                        Write-Log 'interaction detected, auto countdown started'
                    }
                }
                if ($script:autoRemainingMs -ge 0.0) {
                    $paused = Test-AutoPaused
                    if ($paused -or $script:autoLastTick -eq [DateTime]::MinValue) { $script:autoLastTick = $now }
                    else {
                        $dt = ($now - $script:autoLastTick).TotalMilliseconds
                        $script:autoLastTick = $now
                        if ($dt -gt 0.0 -and $dt -lt 1000.0) { $script:autoRemainingMs -= $dt }
                        if ($script:autoRemainingMs -le 0.0) {
                            Write-Log 'auto panel timed out'
                            Hide-Panel
                            return
                        }
                    }
                }
                if ($script:panelOpen -and $script:panelMode -eq 'auto') { Update-PanelFooter }
            }
            Update-PanelActivity
        }
    } catch { Write-Log 'pointer timer failed' }
}

function Update-LockState {
    try {
        $locked = $false
        try { $locked = [DshBallNative]::IsWorkstationLocked() } catch { $locked = $false }
        if ($locked -eq $script:sessionLocked) { return }
        $script:sessionLocked = $locked
        if ($locked) {
            $script:previewTimer.Stop(); $script:singleTimer.Stop()
            Hide-Panel
            Hide-DockLabel
            try {
                $script:guideHideTimer.Stop()
                $script:guideWindow.Hide()
                $script:dockGuideShown = $false
            } catch { }
            try { $script:window.Hide() } catch { }
            Write-Log 'session locked: overlay hidden and reminders suppressed'
        } else {
            $script:firstSnapshot = $true
            try { $script:window.Show() } catch { Write-Log 'window show after unlock failed' }
            Update-HotState
            Update-DockLabel
            Write-Log 'session unlocked: overlay restored without replay'
        }
    } catch { Write-Log 'lock poll failed' }
}

# ---------------------------------------------------------------- native window actions
function Bring-DshForeground {
    try {
        if ($script:dshPid -le 0) { Write-Log 'bring dsh skipped: pid unavailable'; return $false }
        $h = [DshBallNative]::FindMainWindow([uint32]$script:dshPid)
        if ($h -eq [IntPtr]::Zero) { Write-Log 'bring dsh failed: main window not found'; return $false }
        $ok = [DshBallNative]::ActivateWindow($h)
        Write-Log "bring dsh foreground result=$ok"
        return $ok
    } catch { Write-Log 'bring dsh failed'; return $false }
}

function Fail-Activation {
    $script:activating = $false
    $script:activeRequestId = ''
    if ($null -ne $script:activationTimer) { $script:activationTimer.Stop() }
    $script:footerError = [string]$script:ui.openFailed
    if ($script:panelOpen) { Update-PanelFooter }
    Write-Log 'activation failed; panel kept for retry'
}

function Invoke-RowActivation($row) {
    if ($null -eq $row -or $script:activating -or $script:sessionLocked) { return }
    if ($script:panelMode -eq 'auto') {
        $age = ([DateTime]::UtcNow - $script:panelInteractiveAt).TotalMilliseconds
        if ($age -lt 500.0) { Write-Log 'row click ignored during popup guard'; return }
    }
    $id = [string]$row.id
    if ([string]::IsNullOrEmpty($id)) { return }
    $requestId = [guid]::NewGuid().ToString('N')
    $script:activating = $true
    $script:activeRequestId = $requestId
    $script:footerError = ''
    Update-PanelFooter
    $payload = [ordered]@{ type = 'activate-session'; requestId = $requestId; id = $id }
    Write-Stdout ($payload | ConvertTo-Json -Compress)
    if ($null -ne $script:activationTimer) { $script:activationTimer.Stop(); $script:activationTimer.Start() }
    Write-Log 'activation requested'
}

function Handle-ActivationResult($msg) {
    $requestId = [string]$msg.requestId
    if ($script:activeRequestId -eq '' -or $requestId -ne $script:activeRequestId) { return }
    if ($null -ne $script:activationTimer) { $script:activationTimer.Stop() }
    if ($msg.ok -eq $true) {
        $script:activating = $false
        $script:activeRequestId = ''
        $script:lastClickTicks = 0L
        Hide-Panel
        [void](Bring-DshForeground)
        Write-Log 'activation succeeded; panel collapsed and DSH brought forward'
    } else {
        Fail-Activation
    }
}

function Invoke-PanelClose {
    if (-not $script:panelOpen) { return }
    $mode = $script:panelMode
    Write-Log "manual close from mode=$mode"
    Hide-Panel
}

function Invoke-PinToggle {
    if (-not $script:panelOpen -or $script:sessionLocked) { return }
    if ($script:panelMode -ne 'pinned') {
        Write-Log 'pin control: pin panel'
        Set-PanelMode 'pinned'
        return
    }
    # Unpinning never destroys the panel: return it to the transient source it
    # came from (an auto notification resumes its remaining countdown, a hover
    # preview once again hides after the pointer leaves).
    $target = [string]$script:pinnedFromMode
    if ($target -ne 'auto' -and $target -ne 'preview') { $target = 'preview' }
    $restore = [double]$script:pinnedAutoRemainingMs
    $script:panelMode = $target
    $script:pinnedFromMode = ''
    $script:pinnedAutoRemainingMs = -1.0
    $script:footerError = ''
    if ($target -eq 'auto') {
        $script:autoRemainingMs = $restore
        $script:autoLastTick = [DateTime]::UtcNow
        $script:panelInteractiveAt = [DateTime]::MinValue
        $script:previewLeaveSince = [DateTime]::MinValue
    } else {
        $script:autoRemainingMs = -1.0
        $script:autoLastTick = [DateTime]::MinValue
        $script:previewLeaveSince = [DateTime]::UtcNow
    }
    Update-PanelContent -Force
    Apply-PanelExStyle
    if ($target -eq 'auto') {
        try { [System.Windows.Input.Keyboard]::ClearFocus() } catch { }
    }
    Update-PanelAppearance
    Update-PanelFooter
    Write-Log "pin control: unpin panel -> $target"
}

function Invoke-ClearNotifications {
    if (-not $script:panelOpen -or $script:sessionLocked -or $script:activating -or $script:clearingNotifications) { return }
    $hasReminder = $false
    foreach ($r in @($script:currentRows)) {
        if ($null -ne $r -and $null -ne $r.reminder) { $hasReminder = $true; break }
    }
    if (-not $hasReminder) { return }
    $script:clearingNotifications = $true
    $script:footerError = ''
    try {
        Write-Stdout '{"type":"clear-notifications"}'
        Write-Log 'clear notifications requested'
    } catch {
        $script:clearingNotifications = $false
        Write-Log 'clear notifications failed'
    }
}

function Invoke-SingleClick {
    $script:lastClickTicks = 0L
    if ($script:sessionLocked) { return }
    if ($script:panelOpen) {
        if ($script:panelMode -eq 'pinned') { Write-Log 'single click: collapse pinned panel'; Hide-Panel }
        else { Write-Log 'single click: pin panel'; Set-PanelMode 'pinned' }
    } else {
        Write-Log 'single click: open pinned panel'
        Show-Panel 'pinned'
    }
}

function Invoke-BallClick {
    try {
        $now = [DateTime]::UtcNow.Ticks
        $cx = [DshBallNative]::CursorX()
        $cy = [DshBallNative]::CursorY()
        $doubleMs = [double][DshBallNative]::GetDoubleClickTime()
        if ($doubleMs -lt 200.0) { $doubleMs = 500.0 }
        $elapsedMs = if ($script:lastClickTicks -gt 0L) { [double]($now - $script:lastClickTicks) / 10000.0 } else { 99999.0 }
        $isDouble = ($script:lastClickTicks -gt 0L) -and ($elapsedMs -le $doubleMs) -and ([Math]::Abs($cx - $script:lastClickX) -le 10) -and ([Math]::Abs($cy - $script:lastClickY) -le 10)
        if ($isDouble) {
            $script:lastClickTicks = 0L
            $script:singleTimer.Stop()
            Write-Log 'double click: collapse overlay and bring DSH forward'
            Hide-Panel
            [void](Bring-DshForeground)
            return
        }
        $script:lastClickTicks = $now
        $script:lastClickX = $cx
        $script:lastClickY = $cy
        $script:singleTimer.Interval = [TimeSpan]::FromMilliseconds($doubleMs)
        $script:singleTimer.Stop()
        $script:singleTimer.Start()
        Write-Log 'single click pending double-click window'
    } catch { Write-Log 'ball click failed' }
}

function Reset-Position {
    Stop-DockSnap
    Stop-BarAnim
    Stop-DockSquash
    $script:dockPreviewSide = ''
    Hide-DockGuideVisual
    if ($script:collapsed) { Exit-BarMode }
    $script:dockSide = ''
    $d = Get-DefaultPosition
    Set-CompactPosition $d.x $d.y
    Save-Position
    if ($script:panelOpen) { [void](Set-PanelPlacement) }
}

function Hide-ForSession {
    try {
        Hide-Panel
        Write-Stdout '{"type":"hidden"}'
    } catch { }
    try { $script:panelWindow.Close() } catch { }
    $script:window.Close()
}

# ---------------------------------------------------------------- protocol
function Test-SuppressCurrentReminder($row) {
    if (-not $script:suppressCurrentSession) { return $false }
    if ([string]::IsNullOrEmpty($script:currentSessionId)) { return $false }
    if ($null -eq $row) { return $false }
    if ([string]$row.id -ne $script:currentSessionId) { return $false }
    if ($script:dshPid -le 0) { return $false }
    try { return [DshBallNative]::IsForegroundProcess([uint32]$script:dshPid) } catch { return $false }
}

function Handle-Line([string]$line) {
    if ([string]::IsNullOrWhiteSpace($line)) { return }
    try { $msg = $line | ConvertFrom-Json } catch { Write-Log "bad json line: $($_.Exception.Message)"; return }
    if ($null -eq $msg -or $null -eq $msg.type) { return }
    switch ([string]$msg.type) {
        'config' {
            $script:pendingConfig = $msg
            Apply-Config
            Write-Log "config size=$script:size opacity=$script:opacityValue showCount=$script:showCount showBubble=$script:showBubble edgeSnap=$script:edgeSnap reminderEnabled=$script:reminderEnabled suppressCurrentSession=$script:suppressCurrentSession types=$script:notifyWaiting/$script:notifyError/$script:notifyCompleted duration=$script:reminderDuration dshPidKnown=$($script:dshPid -gt 0)"
        }
        'presence' {
            if ($null -ne $msg.sessionId -and [string]$msg.sessionId -ne '') { $script:currentSessionId = [string]$msg.sessionId }
            else { $script:currentSessionId = '' }
            $known = -not [string]::IsNullOrEmpty($script:currentSessionId)
            Write-Log "presence currentSessionKnown=$known"
        }
        'state' {
            $script:clearingNotifications = $false
            $oldSig = $script:renderedRowsKey
            $script:snapshot = $msg
            if ($null -ne $msg.badgeText) {
                $script:badgeText = [string]$msg.badgeText
            } else {
                $noticeCount = 0
                if (Test-Number $msg.reminderCount) { $noticeCount = [Math]::Max(0, [int]$msg.reminderCount) }
                if ($noticeCount -le 0) { $script:badgeText = '' }
                elseif ($noticeCount -gt 99) { $script:badgeText = '99+' }
                else { $script:badgeText = [string]$noticeCount }
            }
            Update-CountBadge
            $tone = 'idle'
            if ($null -ne $msg.tone) { $tone = [string]$msg.tone } elseif ($null -ne $msg.state) { $tone = [string]$msg.state }
            if ($tone -ne $script:tone) { Set-Tone $tone }
            $rows = @()
            if ($null -ne $msg.rows) { $rows = @($msg.rows | Where-Object { $null -ne $_ }) }
            $script:currentRows = $rows
            $prevSeen = $script:seenReminders
            $currentKeys = Get-CurrentReminderKeys $rows
            $newKeys = 0
            $newReminderTypes = @{}
            $suppressedSessions = @{}
            $baseline = $script:firstSnapshot
            foreach ($r in @($rows)) {
                if ($null -eq $r -or $null -eq $r.reminder) { continue }
                $rk = Get-ReminderKey $r
                if ([string]::IsNullOrEmpty($rk)) { continue }
                if ($prevSeen.ContainsKey($rk)) { continue }
                if (-not $baseline -and (Test-SuppressCurrentReminder $r)) {
                    $sid = [string]$r.id
                    if (-not [string]::IsNullOrEmpty($sid)) { $suppressedSessions[$sid] = $true }
                    continue
                }
                $newKeys++
                $ty = [string]$r.reminder
                if ($ty -eq 'waiting' -or $ty -eq 'error' -or $ty -eq 'completed') { $newReminderTypes[$ty] = $true }
            }
            $script:seenReminders = $currentKeys
            $script:firstSnapshot = $false
            foreach ($sid in $suppressedSessions.Keys) {
                try {
                    Write-Stdout (@{ type = 'suppress-reminder'; sessionId = [string]$sid } | ConvertTo-Json -Compress)
                } catch { Write-Log 'suppress reminder request failed' }
            }
            if (-not $baseline -and $script:soundEnabled -and -not $script:notificationsPaused -and -not $script:sessionLocked) {
                foreach ($ty in @('waiting', 'error', 'completed')) {
                    if ($newReminderTypes.ContainsKey($ty)) { Invoke-NotifySound $ty }
                }
            }
            if ($script:panelOpen) {
                $sig = Get-RowsSignature $rows
                if ($sig -ne $oldSig) { Update-PanelContent } else { Update-PanelHeader }
            }
            # Every fresh reminder (waiting, error, completed) opens the panel
            # regardless of whether DSH is foreground: the auto panel never
            # activates, so it cannot steal focus or interrupt typing.
if (-not $baseline -and $newKeys -gt 0) {
if ($script:reminderEnabled -and -not $script:notificationsPaused -and -not $script:sessionLocked) {
if (-not $script:panelOpen) {
Show-Panel 'auto'
} elseif ($script:panelMode -eq 'auto') {
if ($script:autoWaitingForInteraction) {
Update-PanelFooter
Write-Log 'auto panel waiting for interaction (new reminder)'
} else {
$ms = if ([double]$script:reminderDuration -gt 0) { [double]$script:reminderDuration * 1000.0 } else { -1.0 }
$script:autoRemainingMs = $ms
$script:autoLastTick = [DateTime]::UtcNow
$script:panelInteractiveAt = [DateTime]::UtcNow
Update-PanelFooter
Write-Log 'auto panel countdown refreshed for new reminder'
}
} elseif ($script:panelMode -eq 'pinned' -and $script:pinnedFromMode -eq 'auto') {
$script:pinnedAutoRemainingMs = if ([double]$script:reminderDuration -gt 0) { [double]$script:reminderDuration * 1000.0 } else { -1.0 }
Write-Log 'pinned auto countdown refreshed for new reminder'
}
}
}
        }
        'activation-result' { Handle-ActivationResult $msg }
        'ping' { Write-Stdout '{"type":"pong"}' }
        default { Write-Log "unknown message type: $($msg.type)" }
    }
}

function Poll-Stdin {
    try {
        if ($null -ne $script:pendingRead) {
            if ($script:pendingRead.IsCompleted) {
                $line = $null
                try { $line = $script:pendingRead.GetAwaiter().GetResult() } catch { $line = $null }
                if ($null -eq $line) {
                    Write-Log 'stdin closed, exiting'
                    $script:window.Close()
                    return
                }
                Handle-Line $line
                $script:pendingRead = $script:reader.ReadLineAsync()
            }
        }
        Update-PanelActivity
    } catch { Write-Log "poll error: $($_.Exception.Message) at $($_.ScriptStackTrace)" }
}

# ---------------------------------------------------------------- interaction wiring
$script:closeButton.Add_Click({
    try { Invoke-PanelClose } catch { Write-Log "close click failed: $($_.Exception.Message)" }
})
$script:pinButton.Add_Click({
    try { Invoke-PinToggle } catch { Write-Log "pin click failed: $($_.Exception.Message)" }
})
$script:clearButton.Add_Click({
    try { Invoke-ClearNotifications } catch { Write-Log "clear click failed: $($_.Exception.Message)" }
})

$menu = New-Object System.Windows.Controls.ContextMenu
$itemPause = New-Object System.Windows.Controls.MenuItem
$itemPause.Header = [string]$script:ui.menuPause
$itemPause.Add_Click({
    try {
        $script:notificationsPaused = -not $script:notificationsPaused
        if ($script:notificationsPaused) {
            if ($script:panelOpen -and $script:panelMode -eq 'auto') { Hide-Panel }
            Write-Log 'reminders paused'
        } else { Write-Log 'reminders resumed' }
        Update-MenuState
    } catch { Write-Log "pause menu: $($_.Exception.Message)" }
})
$itemReset = New-Object System.Windows.Controls.MenuItem
$itemReset.Header = [string]$script:ui.menuReset
$itemReset.Add_Click({ try { Reset-Position } catch { Write-Log "reset menu: $($_.Exception.Message)" } })
$itemHide = New-Object System.Windows.Controls.MenuItem
$itemHide.Header = [string]$script:ui.menuHide
$itemHide.Add_Click({ try { Hide-ForSession } catch { Write-Log "hide menu: $($_.Exception.Message)" } })
[void]$menu.Items.Add($itemPause)
[void]$menu.Items.Add($itemReset)
[void]$menu.Items.Add($itemHide)
$script:hitBall.ContextMenu = $menu
$script:barHit.ContextMenu = $menu

function Update-MenuState {
    if ($script:notificationsPaused) { $itemPause.Header = [string]$script:ui.menuResume } else { $itemPause.Header = [string]$script:ui.menuPause }
}
$menu.Add_Opened({
    $script:menuOpen = $true
    Update-MenuState
    Update-HotState
})
$menu.Add_Closed({
    $script:menuOpen = $false
    Update-HotState
})

foreach ($dragSurface in @($script:hitBall, $script:barHit)) {
$dragSurface.Add_MouseEnter({
    try {
        $script:pointerOnBall = $true
        Update-HotState
        Write-Log 'hover enter'
        if ($script:showBubble -and (-not $script:panelOpen) -and (-not $script:dragging) -and (-not $script:pressActive)) {
            if ($null -ne $script:previewTimer) { $script:previewTimer.Stop(); $script:previewTimer.Start() }
        }
    } catch { Write-Log "mouse enter failed" }
})
$dragSurface.Add_MouseLeave({
    try {
        $script:pointerOnBall = $false
        if ($null -ne $script:previewTimer) { $script:previewTimer.Stop() }
        if ($script:panelOpen -and $script:panelMode -eq 'preview') { $script:previewLeaveSince = [DateTime]::UtcNow }
        Update-HotState
        Write-Log 'hover leave'
    } catch { Write-Log "mouse leave failed" }
})
$dragSurface.Add_MouseLeftButtonDown({
    try {
        if ($script:previewTimer -is [System.Windows.Threading.DispatcherTimer]) { $script:previewTimer.Stop() }
        if ($null -ne $script:snapAnim) { Stop-DockSnap -Settle }
        Stop-DockSquash
        $script:pressActive = $true
        $script:didDrag = $false
        $script:pressX = [DshBallNative]::CursorX()
        $script:pressY = [DshBallNative]::CursorY()
    } catch { Write-Log 'press tracking failed' }
})
$dragSurface.Add_MouseMove({
    param($s, $e)
    try {
        if (-not $script:pressActive -or $script:didDrag) { return }
        if ($e.LeftButton -ne [System.Windows.Input.MouseButtonState]::Pressed) { return }
        $cx = [DshBallNative]::CursorX()
        $cy = [DshBallNative]::CursorY()
        $dx = [Math]::Abs($cx - $script:pressX)
        $dy = [Math]::Abs($cy - $script:pressY)
        if ($dx -gt 6 -or $dy -gt 6) {
            $script:didDrag = $true
            $script:lastClickTicks = 0L
            if ($null -ne $script:singleTimer) { $script:singleTimer.Stop() }
            # Mark the drag first so pointer polling, MouseEnter and delayed
            # preview timers cannot reopen the panel while it is being moved.
            $script:dragging = $true
            if ($script:panelOpen) { Hide-Panel }
            if ($script:collapsed) { Exit-BarMode -PreservePosition }
            try {
                $script:window.DragMove()
                $script:dragging = $false
                $rawX = [double]$script:window.Left
                $rawY = [double]$script:window.Top
                $script:baseLeft = $rawX
                $script:baseTop = $rawY
                $centerX = $rawX + $script:W / 2.0
                $centerY = $rawY + $script:W / 2.0
                $work = Get-MonitorWorkArea $centerX $centerY
                $sticky = $script:dockPreviewSide -ne ''
                $threshold = Get-DockThreshold $script:size $sticky
                $hit = Get-DockHit $centerX $centerY $script:size $work $threshold
                $side = Select-DockRailSide $hit
                $script:dockPreviewSide = ''
                Hide-DockGuideVisual
                if ($script:edgeSnap -and $side -ne '') {
                    $pos = Get-DockedWindowPosition -CenterX $centerX -CenterY $centerY -Size $script:size -WindowSize $script:W -Work $work -Side $side -Gap 4.0
                    if ($null -ne $pos) {
                        Write-Log "drag released near $side x=$([Math]::Round($centerX,1)) y=$([Math]::Round($centerY,1))"
                        Start-DockSnap ([double]$pos.x) ([double]$pos.y) $side
                    }
                } else {
                    Stop-DockSnap
                    $script:dockSide = ''
                    $p = Get-ClampedPosition $rawX $rawY
                    $script:baseLeft = $p.x
                    $script:baseTop = $p.y
                    Set-CompactWindow
                    Save-Position
                    Write-Log "drag completed x=$([Math]::Round($script:baseLeft,1)) y=$([Math]::Round($script:baseTop,1)) dock=none"
                }
                $script:pointerOnBall = Test-CursorOnOverlay
                Update-HotState
            } catch {
                $script:dragging = $false
                if ($script:dockPreviewSide -ne '') { $script:dockPreviewSide = ''; Hide-DockGuideVisual }
                Write-Log "drag move unavailable: $($_.Exception.Message)"
            }
            $script:pressActive = $false
            $script:didDrag = $false
        }
    } catch { Write-Log 'drag handler failed' }
})
$dragSurface.Add_MouseLeftButtonUp({
    try {
        if (-not $script:pressActive) { return }
        $script:pressActive = $false
        if ($script:didDrag) { $script:didDrag = $false; return }
        Invoke-BallClick
    } catch { Write-Log 'mouse up failed' }
})
}

$script:window.Add_SourceInitialized({
    try {
        $helper = New-Object System.Windows.Interop.WindowInteropHelper -ArgumentList $script:window
        $hwnd = $helper.Handle
        $script:hwnd = $hwnd
        $ex = [DshBallNative]::GetWindowLong($hwnd, -20)
        $ex = $ex -bor 0x80 -bor 0x08000000
        [void][DshBallNative]::SetWindowLong($hwnd, -20, $ex)
    } catch { Write-Log "source initialized: $($_.Exception.Message)" }
})
$script:panelWindow.Add_SourceInitialized({
    try {
        $helper = New-Object System.Windows.Interop.WindowInteropHelper -ArgumentList $script:panelWindow
        $script:panelHwnd = $helper.Handle
        [void][DshBallNative]::SetWindowLong($script:panelHwnd, -20, (0x80 -bor 0x08000000))
        Write-Log 'panel source initialized'
    } catch { Write-Log 'panel source initialized failed' }
})
$script:guideWindow.Add_SourceInitialized({
    try {
        $helper = New-Object System.Windows.Interop.WindowInteropHelper -ArgumentList $script:guideWindow
        $gh = $helper.Handle
        $ex = [DshBallNative]::GetWindowLong($gh, -20)
        $ex = $ex -bor 0x80 -bor 0x08000000 -bor 0x20
        [void][DshBallNative]::SetWindowLong($gh, -20, $ex)
        Write-Log 'dock guide source initialized'
    } catch { Write-Log 'dock guide source initialized failed' }
})
$script:labelWindow.Add_SourceInitialized({
    try {
        $helper = New-Object System.Windows.Interop.WindowInteropHelper -ArgumentList $script:labelWindow
        $lh = $helper.Handle
        $ex = [DshBallNative]::GetWindowLong($lh, -20)
        $ex = $ex -bor 0x80 -bor 0x08000000 -bor 0x20
        [void][DshBallNative]::SetWindowLong($lh, -20, $ex)
        Write-Log 'dock label source initialized'
    } catch { Write-Log 'dock label source initialized failed' }
})
$script:panelWindow.Add_KeyDown({
    param($s, $e)
    try {
        if ($e.Key -eq [System.Windows.Input.Key]::Escape) {
            Hide-Panel
            $e.Handled = $true
        }
    } catch { }
})

$script:window.Add_Loaded({
    try {
        $script:hasShown = $true
        $script:previewTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:previewTimer.Interval = [TimeSpan]::FromMilliseconds(250)
        $script:previewTimer.Add_Tick({
            $script:previewTimer.Stop()
            if ($script:pointerOnBall -and -not $script:panelOpen -and -not $script:dragging -and -not $script:pressActive) { Show-Panel 'preview' }
        })
        $script:singleTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:singleTimer.Interval = [TimeSpan]::FromMilliseconds(500)
        $script:singleTimer.Add_Tick({
            $script:singleTimer.Stop()
            try { Invoke-SingleClick } catch { Write-Log 'single click timer failed' }
        })
        $script:activationTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:activationTimer.Interval = [TimeSpan]::FromMilliseconds(3800)
        $script:activationTimer.Add_Tick({
            $script:activationTimer.Stop()
            if ($script:activating) { Fail-Activation }
        })
        $script:guideHideTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:guideHideTimer.Interval = [TimeSpan]::FromMilliseconds(130)
        $script:guideHideTimer.Add_Tick({
            $script:guideHideTimer.Stop()
            if ($script:dockPreviewSide -eq '' -and $script:dockGuideShown) {
                $script:dockGuideShown = $false
                try { $script:guideWindow.Hide() } catch { }
            }
        })
        $script:snapTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:snapTimer.Interval = [TimeSpan]::FromMilliseconds(16)
        $script:snapTimer.Add_Tick({ Step-DockSnap })
        $script:barTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:barTimer.Interval = [TimeSpan]::FromMilliseconds(16)
        $script:barTimer.Add_Tick({ Step-BarAnim })
        $script:dockTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:dockTimer.Interval = [TimeSpan]::FromMilliseconds(16)
        $script:dockTimer.Add_Tick({
            if ($script:dragging) { Update-DockPreview }
            elseif ($script:dockPreviewSide -ne '') {
                $script:dockPreviewSide = ''
                Hide-DockGuideVisual
            }
        })
        $script:dockTimer.Start()
        $script:pointerTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:pointerTimer.Interval = [TimeSpan]::FromMilliseconds(90)
        $script:pointerTimer.Add_Tick({
            try { Update-PointerAndTimers; Update-LockState } catch { Write-Log 'pointer timer failed' }
        })
        $script:pointerTimer.Start()
        $script:pollTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:pollTimer.Interval = [TimeSpan]::FromMilliseconds(40)
        $script:pollTimer.Add_Tick({ Poll-Stdin })
        $script:pollTimer.Start()
        try {
            $reader = New-Object System.IO.StreamReader([Console]::OpenStandardInput(), [System.Text.Encoding]::UTF8, $false)
            $script:reader = $reader
            $script:pendingRead = $reader.ReadLineAsync()
        } catch { Write-Log "stdin open failed: $($_.Exception.Message)" }
        Write-Stdout '{"type":"ready"}'
        Write-Log 'overlay ready'
    } catch { Write-Log "loaded: $($_.Exception.Message)" }
})

$script:panelWindow.Add_Closed({
    try { $script:panelOpen = $false; $script:panelMode = '' } catch { }
})
$script:window.Add_Closed({
    try {
        if ($null -ne $script:pollTimer) { $script:pollTimer.Stop() }
        if ($null -ne $script:pointerTimer) { $script:pointerTimer.Stop() }
        if ($null -ne $script:previewTimer) { $script:previewTimer.Stop() }
        if ($null -ne $script:singleTimer) { $script:singleTimer.Stop() }
        if ($null -ne $script:activationTimer) { $script:activationTimer.Stop() }
        if ($null -ne $script:snapTimer) { $script:snapTimer.Stop() }
        if ($null -ne $script:barTimer) { $script:barTimer.Stop() }
        if ($null -ne $script:dockTimer) { $script:dockTimer.Stop() }
        if ($null -ne $script:guideHideTimer) { $script:guideHideTimer.Stop() }
        $script:labelShown = $false
        try { $script:labelWindow.Close() } catch { }
        try { $script:guideWindow.Close() } catch { }
        try { $script:panelWindow.Close() } catch { }
        Write-Log 'overlay closed'
    } catch { }
    try { [System.Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown() } catch { }
})

# ---------------------------------------------------------------- start
try {
    Apply-Config
    Apply-PanelTheme 'light'
    Set-Tone 'idle'
    $app = New-Object System.Windows.Application
    $app.ShutdownMode = [System.Windows.ShutdownMode]::OnMainWindowClose
    $app.MainWindow = $script:window
    $app.Run($script:window) | Out-Null
} catch {
    Write-Log "fatal: $($_.Exception.Message)"
    exit 1
} finally {
    try { if ($null -ne $script:mutex) { $script:mutex.ReleaseMutex() } } catch { }
    try { if ($null -ne $script:mutex) { $script:mutex.Dispose() } } catch { }
}
exit 0
