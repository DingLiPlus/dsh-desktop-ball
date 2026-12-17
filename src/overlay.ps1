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
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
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
        if ((Test-Number $j.x) -and (Test-Number $j.y)) { $script:saved = @{ x = [double]$j.x; y = [double]$j.y } }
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
$script:reminderEnabled = $true
$script:notifyWaiting = $true
$script:notifyError = $true
$script:notifyCompleted = $true
$script:reminderDuration = 10
$script:dshPid = 0
$script:pad = 12
$script:margin = 16
$script:gap = 10
$script:panelPad = 24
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
$script:lastActivityText = ''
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
      <GradientStop Color="#E6EBFCFF" Offset="0"/><GradientStop Color="#CC9FE8FF" Offset="0.06"/><GradientStop Color="#B34BB0FF" Offset="0.14"/><GradientStop Color="#C02476F2" Offset="0.24"/><GradientStop Color="#D9144CB4" Offset="0.34"/><GradientStop Color="#E60C3080" Offset="0.46"/><GradientStop Color="#EB0A255F" Offset="0.62"/><GradientStop Color="#D9071B45" Offset="0.80"/><GradientStop Color="#9905122C" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushIdle" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#E6ECF5FD" Offset="0"/><GradientStop Color="#CCBED2E8" Offset="0.07"/><GradientStop Color="#B385A0C4" Offset="0.18"/><GradientStop Color="#C2546F98" Offset="0.30"/><GradientStop Color="#D936517A" Offset="0.42"/><GradientStop Color="#E6263D5C" Offset="0.56"/><GradientStop Color="#D91A2D46" Offset="0.75"/><GradientStop Color="#99101E33" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushError" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#E6FFF0EB" Offset="0"/><GradientStop Color="#CCFFD3CB" Offset="0.06"/><GradientStop Color="#B3FF9E9A" Offset="0.15"/><GradientStop Color="#C0F75B65" Offset="0.26"/><GradientStop Color="#D0CA2F3D" Offset="0.38"/><GradientStop Color="#E6941A2B" Offset="0.50"/><GradientStop Color="#EB6E1320" Offset="0.66"/><GradientStop Color="#D9410A14" Offset="0.85"/><GradientStop Color="#9926050C" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushActiveSolid" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#FFEBFCFF" Offset="0"/><GradientStop Color="#FF9FE8FF" Offset="0.06"/><GradientStop Color="#FF4BB0FF" Offset="0.14"/><GradientStop Color="#FF2476F2" Offset="0.24"/><GradientStop Color="#FF144CB4" Offset="0.34"/><GradientStop Color="#FF0C3080" Offset="0.46"/><GradientStop Color="#FF0A255F" Offset="0.62"/><GradientStop Color="#FF071B45" Offset="0.80"/><GradientStop Color="#FF05122C" Offset="1"/>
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
  </Window.Resources>
  <Canvas x:Name="Root" Background="{x:Null}">
    <Grid x:Name="BallHost" Background="{x:Null}">
      <Grid.RenderTransform><TransformGroup><ScaleTransform x:Name="HoverScale"/><ScaleTransform x:Name="BreathScale"/><TranslateTransform x:Name="Shake"/></TransformGroup></Grid.RenderTransform>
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
          <Ellipse Canvas.Left="27" Canvas.Top="66" Width="46" Height="20" Opacity="0.55">
            <Ellipse.Fill><RadialGradientBrush><GradientStop Color="#99E6F4FF" Offset="0"/><GradientStop Color="#00E6F4FF" Offset="1"/></RadialGradientBrush></Ellipse.Fill>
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
      <Path x:Name="Logo" HorizontalAlignment="Center" VerticalAlignment="Center" Stretch="Uniform" IsHitTestVisible="False">
        <Path.Fill><LinearGradientBrush StartPoint="0.12,0.05" EndPoint="0.88,0.95"><GradientStop Color="#F2FAFF" Offset="0"/><GradientStop Color="#C6E2FF" Offset="0.42"/><GradientStop Color="#9CCBFF" Offset="1"/></LinearGradientBrush></Path.Fill>
        <Path.Effect><DropShadowEffect Color="#03102E" BlurRadius="5" ShadowDepth="1.2" Opacity="0.55"/></Path.Effect>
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
            <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <Border x:Name="HeaderDot" Width="8" Height="8" CornerRadius="4" VerticalAlignment="Top" Margin="0,6,0,0"/>
            <StackPanel Grid.Column="1" Margin="9,0,0,0">
              <TextBlock x:Name="HeaderTitle" FontSize="15" FontWeight="SemiBold" FontFamily="Microsoft YaHei UI, Segoe UI" TextTrimming="CharacterEllipsis"/>
              <TextBlock x:Name="ActivityText" Margin="0,2,0,0" FontSize="11.5" FontFamily="Microsoft YaHei UI, Segoe UI" TextTrimming="CharacterEllipsis"/>
            </StackPanel>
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
$script:window = $window
$script:root = $window.FindName('Root')
$script:ballHost = $window.FindName('BallHost')
$script:glassVisual = $window.FindName('GlassVisual')
$script:ball = $window.FindName('Ball')
$script:ring = $window.FindName('Ring')
$script:glass = $window.FindName('GlassLayer')
$script:rim = $window.FindName('Rim')
$script:logo = $window.FindName('Logo')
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
$script:shake = $window.FindName('Shake')
$script:ringRotate = $window.FindName('RingRotate')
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

function Get-ClampedPosition([double]$x, [double]$y) {
    $vs = Get-VirtualScreen
    $maxX = $vs.left + $vs.width - $script:W
    $maxY = $vs.top + $vs.height - $script:W
    if ((Test-Number $x) -and (Test-Number $y) -and $x -ge $vs.left -and $x -le $maxX -and $y -ge $vs.top -and $y -le $maxY) {
        return @{ x = $x; y = $y }
    }
    return (Get-DefaultPosition)
}

function Save-Position {
    try {
        $payload = [ordered]@{ x = [Math]::Round($script:baseLeft, 1); y = [Math]::Round($script:baseTop, 1); size = $script:size }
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
    $vs = Get-VirtualScreen
    $cardW = [double]$script:panelWidth
    $cardH = [double]$script:panelCardHeight
    $pad = [double]$script:panelPad
    $ballCenterX = $script:baseLeft + $script:margin + $script:ballHostSize / 2.0
    $ballCenterY = $script:baseTop + $script:margin + $script:ballHostSize / 2.0
    $placeRight = $ballCenterX -lt ($vs.left + $vs.width / 2.0)
    if ($placeRight) { $cardLeft = $script:baseLeft + $script:margin + $script:ballHostSize + $script:gap }
    else { $cardLeft = $script:baseLeft + $script:margin - $script:gap - $cardW }
    $cardTop = $ballCenterY - $cardH / 2.0
    $minX = $vs.left + 8.0
    $maxX = $vs.left + $vs.width - $cardW - 8.0
    if ($maxX -lt $minX) { $maxX = $minX }
    if ($cardLeft -lt $minX) { $cardLeft = $minX } elseif ($cardLeft -gt $maxX) { $cardLeft = $maxX }
    $minY = $vs.top + 8.0
    $maxY = $vs.top + $vs.height - $cardH - 8.0
    if ($maxY -lt $minY) { $maxY = $minY }
    if ($cardTop -lt $minY) { $cardTop = $minY } elseif ($cardTop -gt $maxY) { $cardTop = $maxY }
    return @{ left = $cardLeft - $pad; top = $cardTop - $pad }
}

function Set-PanelPlacement {
    $p = Get-PanelPlacement
    $script:panelWindow.Left = [double]$p.left
    $script:panelWindow.Top = [double]$p.top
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
        $centerX = [double]$placement.left + $script:panelPad + $script:panelWidth / 2.0
        $centerY = [double]$placement.top + $script:panelPad + $script:panelCardHeight / 2.0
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
    if ($null -ne $script:pendingConfig.reminderEnabled) { $script:reminderEnabled = [bool]$script:pendingConfig.reminderEnabled }
    if ($null -ne $script:pendingConfig.notifyWaiting) { $script:notifyWaiting = [bool]$script:pendingConfig.notifyWaiting }
    if ($null -ne $script:pendingConfig.notifyError) { $script:notifyError = [bool]$script:pendingConfig.notifyError }
    if ($null -ne $script:pendingConfig.notifyCompleted) { $script:notifyCompleted = [bool]$script:pendingConfig.notifyCompleted }
    if (Test-Number $script:pendingConfig.reminderDuration) {
        $dur = [int]$script:pendingConfig.reminderDuration
        if (@(0, 5, 10, 20, 30) -contains $dur) { $script:reminderDuration = $dur }
    }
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
    $badgeH = [Math]::Round($sz * 0.36)
    if ($badgeH -lt 18) { $badgeH = 18.0 }
    if ($badgeH -gt 30) { $badgeH = 30.0 }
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
    Update-CountBadge

    if (-not $script:hasShown) {
        if ($null -ne $script:saved) {
            $p = Get-ClampedPosition $script:saved.x $script:saved.y
            $script:baseLeft = $p.x
            $script:baseTop = $p.y
        } else {
            $d = Get-DefaultPosition
            $script:baseLeft = $d.x
            $script:baseTop = $d.y
        }
    } else {
        $p = Get-ClampedPosition $script:baseLeft $script:baseTop
        $script:baseLeft = $p.x
        $script:baseTop = $p.y
    }
    Set-CompactWindow
    Update-PanelAppearance
    if ($script:panelOpen) {
        if ($script:panelCard.Height -ne $script:panelCardHeight) { Update-PanelContent -Force }
        [void](Set-PanelPlacement)
    }
}

$script:pendingConfig = [pscustomobject]@{ size = 50; opacity = 0.6; showCount = $true; showBubble = $true; reminderEnabled = $true; notifyWaiting = $true; notifyError = $true; notifyCompleted = $true; reminderDuration = 10; dshPid = 0 }

# ---------------------------------------------------------------- tones and animations
$script:tones = @{
    idle = @{ ball = 'BallBrushIdle'; ring = '#7E96B8'; ringOpacity = 0.50; dash = $null; rotate = 0; breathFrom = 1.0; breathTo = 1.028; breathSec = 3.2; shadow = '#6C8DC2'; shadowOpacity = 0.40; title = '#5B6B85'; dot = '#8FA3BF'; hover = 1.05; shake = $false }
    thinking = @{ ball = 'BallBrushActive'; ring = '#5AB7FF'; ringOpacity = 0.92; dash = @(2.2, 1.6); rotate = 3.2; breathFrom = 1.0; breathTo = 1.035; breathSec = 1.8; shadow = '#3AA8FF'; shadowOpacity = 0.62; title = '#1E63C7'; dot = '#2F8BF0'; hover = 1.06; shake = $false }
    tool = @{ ball = 'BallBrushActive'; ring = '#5CE1E6'; ringOpacity = 1.0; dash = @(3.0, 1.2); rotate = 0.85; breathFrom = 1.0; breathTo = 1.04; breathSec = 0.9; shadow = '#2FD4DE'; shadowOpacity = 0.70; title = '#0B7285'; dot = '#19BFCB'; hover = 1.06; shake = $false }
    subagent = @{ ball = 'BallBrushActive'; ring = '#9BB8FF'; ringOpacity = 0.95; dash = @(1.6, 1.2); rotate = 1.55; breathFrom = 1.0; breathTo = 1.03; breathSec = 1.5; shadow = '#6F8FFF'; shadowOpacity = 0.66; title = '#3B5BDB'; dot = '#6F8FFF'; hover = 1.06; shake = $false }
    waiting = @{ ball = 'BallBrushActive'; ring = '#FFB020'; ringOpacity = 1.0; dash = $null; rotate = 0; breathFrom = 1.0; breathTo = 1.075; breathSec = 0.6; shadow = '#FFB020'; shadowOpacity = 0.78; title = '#B26A00'; dot = '#FFB020'; hover = 1.07; shake = $false }
    error = @{ ball = 'BallBrushError'; ring = '#FF9A9A'; ringOpacity = 0.95; dash = @(1.2, 1.0); rotate = 0; breathFrom = 1.0; breathTo = 1.02; breathSec = 2.6; shadow = '#FF5A5F'; shadowOpacity = 0.75; title = '#C92A2F'; dot = '#E5484D'; hover = 1.06; shake = $true }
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

function Update-CountBadge {
    if ($null -eq $script:countBadge -or $null -eq $script:countText) { return }
    $text = [string]$script:badgeText
    if (-not $script:showCount -or [string]::IsNullOrEmpty($text)) {
        $script:countBadge.Visibility = [System.Windows.Visibility]::Collapsed
        $script:lastBadgeShown = $null
        return
    }
    $changed = ($null -ne $script:lastBadgeShown) -and ($script:lastBadgeShown -ne $text)
    $script:lastBadgeShown = $text
    if ($script:countText.Text -ne $text) { $script:countText.Text = $text }
    if ($script:countBadge.Visibility -ne [System.Windows.Visibility]::Visible) {
        $script:countBadge.Visibility = [System.Windows.Visibility]::Visible
    }
    if ($changed) { Start-BadgePop }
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
    Update-PanelAppearance
}

function Set-Hover([double]$to) {
    $dur = [TimeSpan]::FromMilliseconds(120)
    foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
        $a = [System.Windows.Media.Animation.DoubleAnimation]::new($to, $dur)
        $script:hoverScale.BeginAnimation($prop, $a)
    }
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
    if ($text -eq $script:lastActivityText) { return }
    $script:lastActivityText = $text
    if ($script:panelOpen) { $script:activityText.Text = $text }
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
        if ($script:autoRemainingMs -ge 0.0) {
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

function Show-Panel([string]$mode) {
    if ($script:sessionLocked -or $null -eq $script:snapshot) { return }
    if ($mode -eq 'preview' -and -not $script:showBubble) { return }
    if ($mode -eq 'auto' -and (-not $script:reminderEnabled -or $script:notificationsPaused)) { return }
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
        if ($script:reminderDuration -gt 0) { $script:autoRemainingMs = [double]$script:reminderDuration * 1000.0 } else { $script:autoRemainingMs = -1.0 }
        $script:autoLastTick = [DateTime]::UtcNow
        $script:panelInteractiveAt = [DateTime]::UtcNow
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
        try {
            $script:panelWindow.Activate()
        } catch { Write-Log 'panel activate failed' }
        Write-Log "panel mode $old -> pinned"
    } elseif ($mode -eq 'auto') {
        if ($script:reminderDuration -gt 0) { $script:autoRemainingMs = [double]$script:reminderDuration * 1000.0 } else { $script:autoRemainingMs = -1.0 }
        $script:autoLastTick = [DateTime]::UtcNow
        $script:panelInteractiveAt = [DateTime]::UtcNow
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
    $script:pinnedFromMode = ''
    $script:pinnedAutoRemainingMs = -1.0
    $script:clearingNotifications = $false
    $script:footerError = ''
    $script:renderedRowsKey = ''
    $script:previewLeaveSince = [DateTime]::MinValue
    try { $script:panelWindow.Hide() } catch { }
    try { $script:panelWindow.IsHitTestVisible = $true } catch { }
    Update-HotState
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
        if ($script:hwnd -ne [IntPtr]::Zero) {
            $over = [DshBallNative]::CursorInWindow($script:hwnd)
            if ($over -ne $script:pointerOnBall) {
                $script:pointerOnBall = $over
                if (-not $over -and $null -ne $script:previewTimer) { $script:previewTimer.Stop() }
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
                if ($script:dshPid -gt 0 -and [DshBallNative]::IsForegroundProcess([uint32]$script:dshPid)) {
                    Write-Log 'auto panel hidden: DSH foreground'
                    Hide-Panel
                    return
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
            try { $script:window.Hide() } catch { }
            Write-Log 'session locked: overlay hidden and reminders suppressed'
        } else {
            $script:firstSnapshot = $true
            try { $script:window.Show() } catch { Write-Log 'window show after unlock failed' }
            Update-HotState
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
function Handle-Line([string]$line) {
    if ([string]::IsNullOrWhiteSpace($line)) { return }
    try { $msg = $line | ConvertFrom-Json } catch { Write-Log "bad json line: $($_.Exception.Message)"; return }
    if ($null -eq $msg -or $null -eq $msg.type) { return }
    switch ([string]$msg.type) {
        'config' {
            $script:pendingConfig = $msg
            Apply-Config
            Write-Log "config size=$script:size opacity=$script:opacityValue showCount=$script:showCount showBubble=$script:showBubble reminderEnabled=$script:reminderEnabled types=$script:notifyWaiting/$script:notifyError/$script:notifyCompleted duration=$script:reminderDuration dshPidKnown=$($script:dshPid -gt 0)"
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
            $currentKeys = Get-CurrentReminderKeys $rows
            $newKeys = 0
            foreach ($k in $currentKeys.Keys) {
                if (-not $script:seenReminders.ContainsKey($k)) { $newKeys++ }
            }
            $baseline = $script:firstSnapshot
            $script:seenReminders = $currentKeys
            $script:firstSnapshot = $false
            if ($script:panelOpen) {
                $sig = Get-RowsSignature $rows
                if ($sig -ne $oldSig) { Update-PanelContent } else { Update-PanelHeader }
            }
            if (-not $baseline -and $newKeys -gt 0) {
                $fg = $script:dshPid -gt 0 -and [DshBallNative]::IsForegroundProcess([uint32]$script:dshPid)
                if ($script:reminderEnabled -and -not $script:notificationsPaused -and -not $script:sessionLocked -and -not $fg -and -not $script:panelOpen) {
                    Show-Panel 'auto'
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

$script:hitBall.Add_MouseEnter({
    try {
        $script:pointerOnBall = $true
        Update-HotState
        Write-Log 'hover enter'
        if ($script:showBubble -and (-not $script:panelOpen)) {
            if ($null -ne $script:previewTimer) { $script:previewTimer.Stop(); $script:previewTimer.Start() }
        }
    } catch { Write-Log "mouse enter failed" }
})
$script:hitBall.Add_MouseLeave({
    try {
        $script:pointerOnBall = $false
        if ($null -ne $script:previewTimer) { $script:previewTimer.Stop() }
        if ($script:panelOpen -and $script:panelMode -eq 'preview') { $script:previewLeaveSince = [DateTime]::UtcNow }
        Update-HotState
        Write-Log 'hover leave'
    } catch { Write-Log "mouse leave failed" }
})
$script:hitBall.Add_MouseLeftButtonDown({
    try {
        if ($script:previewTimer -is [System.Windows.Threading.DispatcherTimer]) { $script:previewTimer.Stop() }
        $script:pressActive = $true
        $script:didDrag = $false
        $script:pressX = [DshBallNative]::CursorX()
        $script:pressY = [DshBallNative]::CursorY()
    } catch { Write-Log 'press tracking failed' }
})
$script:hitBall.Add_MouseMove({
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
            if ($script:panelOpen) { Hide-Panel }
            try {
                $script:window.DragMove()
                $p = Get-ClampedPosition $script:window.Left $script:window.Top
                $script:baseLeft = $p.x
                $script:baseTop = $p.y
                Set-CompactWindow
                Save-Position
                $script:pointerOnBall = [DshBallNative]::CursorInWindow($script:hwnd)
                Update-HotState
                Write-Log 'drag completed'
            } catch { Write-Log 'drag move unavailable' }
            $script:pressActive = $false
            $script:didDrag = $false
        }
    } catch { Write-Log 'drag handler failed' }
})
$script:hitBall.Add_MouseLeftButtonUp({
    try {
        if (-not $script:pressActive) { return }
        $script:pressActive = $false
        if ($script:didDrag) { $script:didDrag = $false; return }
        Invoke-BallClick
    } catch { Write-Log 'mouse up failed' }
})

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
            if ($script:pointerOnBall -and -not $script:panelOpen) { Show-Panel 'preview' }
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
