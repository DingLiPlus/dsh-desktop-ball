# DSH desktop status ball overlay (Windows PowerShell 5.1 + WPF).
# ASCII-only on purpose: localized strings live in locale/ui.zh.json (UTF-8).
# Protocol on stdin/stdout: one JSON object per line.
#   stdin  <- {"type":"config","size":64,"opacity":1,"showBubble":true}
#             {"type":"state","state":"waiting","tone":"waiting","detail":"...","running":2,
#              "waiting":1,"error":0,"idle":1,"total":4,"activity":{"kind":"tool","label":"...","at":1765...}}
#   stdout -> {"type":"ready"} after the window is shown
#             {"type":"hidden"} when the user picked "hide for this session"
param()

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Core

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
}
"@

try {
    if (-not [DshBallNative]::SetProcessDpiAwarenessContext([IntPtr](-4))) {
        [DshBallNative]::SetProcessDPIAware() | Out-Null
    }
} catch { }

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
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

# ---------------------------------------------------------------- UI strings and state
try {
    $script:ui = Read-Ui
} catch {
    Write-Log "cannot read ui strings: $($_.Exception.Message)"
    exit 4
}
if ($null -eq $script:ui.activityFormat) { $script:ui | Add-Member -NotePropertyName activityFormat -NotePropertyValue '{0} / {1}' }
if ($null -eq $script:ui.countSeparator) { $script:ui | Add-Member -NotePropertyName countSeparator -NotePropertyValue ' / ' }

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

$script:size = 50
$script:opacityValue = 0.6
$script:showBubble = $true
$script:pad = 12
$script:margin = 16
$script:gap = 6
$script:bubbleWidth = 236
$script:bubbleHeight = 110
$script:ballHostSize = 0
$script:W = 0
$script:baseLeft = 0.0
$script:baseTop = 0.0
$script:tone = ''
$script:toneCfg = $null
$script:snapshot = $null
$script:bubbleOpen = $false
$script:pendingRead = $null
$script:pollTimer = $null
$script:hideTimer = $null
$script:lastActivityText = ''
$script:hasShown = $false
$script:ballHover = $false
$script:pointerOnBall = $false
$script:hwnd = [IntPtr]::Zero
$script:bubbleHwnd = [IntPtr]::Zero

# ---------------------------------------------------------------- XAML
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="DSH Desktop Ball" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ShowActivated="False" ResizeMode="NoResize"
        SizeToContent="Manual" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Resources>
    <RadialGradientBrush x:Key="BallBrushActive" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#E6EBFCFF" Offset="0"/>
      <GradientStop Color="#CC9FE8FF" Offset="0.06"/>
      <GradientStop Color="#B34BB0FF" Offset="0.14"/>
      <GradientStop Color="#C02476F2" Offset="0.24"/>
      <GradientStop Color="#D9144CB4" Offset="0.34"/>
      <GradientStop Color="#E60C3080" Offset="0.46"/>
      <GradientStop Color="#EB0A255F" Offset="0.62"/>
      <GradientStop Color="#D9071B45" Offset="0.80"/>
      <GradientStop Color="#9905122C" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushIdle" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#E6ECF5FD" Offset="0"/>
      <GradientStop Color="#CCBED2E8" Offset="0.07"/>
      <GradientStop Color="#B385A0C4" Offset="0.18"/>
      <GradientStop Color="#C2546F98" Offset="0.30"/>
      <GradientStop Color="#D936517A" Offset="0.42"/>
      <GradientStop Color="#E6263D5C" Offset="0.56"/>
      <GradientStop Color="#D91A2D46" Offset="0.75"/>
      <GradientStop Color="#99101E33" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushError" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#E6FFF0EB" Offset="0"/>
      <GradientStop Color="#CCFFD3CB" Offset="0.06"/>
      <GradientStop Color="#B3FF9E9A" Offset="0.15"/>
      <GradientStop Color="#C0F75B65" Offset="0.26"/>
      <GradientStop Color="#D0CA2F3D" Offset="0.38"/>
      <GradientStop Color="#E6941A2B" Offset="0.50"/>
      <GradientStop Color="#EB6E1320" Offset="0.66"/>
      <GradientStop Color="#D9410A14" Offset="0.85"/>
      <GradientStop Color="#9926050C" Offset="1"/>
    </RadialGradientBrush>
    <!-- Opaque variants: used while the pointer rests on the ball, so the
         widget turns solid without changing the frosted resting appearance. -->
    <RadialGradientBrush x:Key="BallBrushActiveSolid" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#FFEBFCFF" Offset="0"/>
      <GradientStop Color="#FF9FE8FF" Offset="0.06"/>
      <GradientStop Color="#FF4BB0FF" Offset="0.14"/>
      <GradientStop Color="#FF2476F2" Offset="0.24"/>
      <GradientStop Color="#FF144CB4" Offset="0.34"/>
      <GradientStop Color="#FF0C3080" Offset="0.46"/>
      <GradientStop Color="#FF0A255F" Offset="0.62"/>
      <GradientStop Color="#FF071B45" Offset="0.80"/>
      <GradientStop Color="#FF05122C" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushIdleSolid" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#FFECF5FD" Offset="0"/>
      <GradientStop Color="#FFBED2E8" Offset="0.07"/>
      <GradientStop Color="#FF85A0C4" Offset="0.18"/>
      <GradientStop Color="#FF546F98" Offset="0.30"/>
      <GradientStop Color="#FF36517A" Offset="0.42"/>
      <GradientStop Color="#FF263D5C" Offset="0.56"/>
      <GradientStop Color="#FF1A2D46" Offset="0.75"/>
      <GradientStop Color="#FF101E33" Offset="1"/>
    </RadialGradientBrush>
    <RadialGradientBrush x:Key="BallBrushErrorSolid" GradientOrigin="0.24,0.18" Center="0.50,0.50" RadiusX="0.78" RadiusY="0.78">
      <GradientStop Color="#FFFFF0EB" Offset="0"/>
      <GradientStop Color="#FFFFD3CB" Offset="0.06"/>
      <GradientStop Color="#FFFF9E9A" Offset="0.15"/>
      <GradientStop Color="#FFF75B65" Offset="0.26"/>
      <GradientStop Color="#FFCA2F3D" Offset="0.38"/>
      <GradientStop Color="#FF941A2B" Offset="0.50"/>
      <GradientStop Color="#FF6E1320" Offset="0.66"/>
      <GradientStop Color="#FF410A14" Offset="0.85"/>
      <GradientStop Color="#FF26050C" Offset="1"/>
    </RadialGradientBrush>
    <LinearGradientBrush x:Key="RimBrush" StartPoint="0.12,0.08" EndPoint="0.88,0.95">
      <GradientStop Color="#E6FFFFFF" Offset="0"/>
      <GradientStop Color="#33E0F2FF" Offset="0.5"/>
      <GradientStop Color="#00FFFFFF" Offset="1"/>
    </LinearGradientBrush>
  </Window.Resources>
  <Canvas x:Name="Root" Background="{x:Null}">
    <Grid x:Name="BallHost" Background="{x:Null}">
      <Grid.RenderTransform>
        <TransformGroup>
          <ScaleTransform x:Name="HoverScale"/>
          <ScaleTransform x:Name="BreathScale"/>
          <TranslateTransform x:Name="Shake"/>
        </TransformGroup>
      </Grid.RenderTransform>
      <Ellipse x:Name="Ball" HorizontalAlignment="Center" VerticalAlignment="Center" Fill="{StaticResource BallBrushActive}">
        <Ellipse.Effect>
          <DropShadowEffect Color="#3AA8FF" BlurRadius="26" ShadowDepth="0" Opacity="0.6"/>
        </Ellipse.Effect>
      </Ellipse>
      <Ellipse x:Name="Ring" HorizontalAlignment="Center" VerticalAlignment="Center" StrokeThickness="2.4"
               StrokeDashCap="Round" StrokeStartLineCap="Round" StrokeEndLineCap="Round">
        <Ellipse.RenderTransform>
          <RotateTransform x:Name="RingRotate"/>
        </Ellipse.RenderTransform>
      </Ellipse>
      <Viewbox x:Name="GlassLayer" Stretch="Uniform" HorizontalAlignment="Center" VerticalAlignment="Center" IsHitTestVisible="False">
        <Canvas Width="100" Height="100">
          <Canvas.Clip>
            <EllipseGeometry Center="50,50" RadiusX="48.5" RadiusY="48.5"/>
          </Canvas.Clip>
          <Ellipse Canvas.Left="0" Canvas.Top="0" Width="100" Height="100">
            <Ellipse.Fill>
              <RadialGradientBrush>
                <GradientStop Color="#00FFFFFF" Offset="0.66"/>
                <GradientStop Color="#1FFFFFFF" Offset="0.86"/>
                <GradientStop Color="#80FFFFFF" Offset="1"/>
              </RadialGradientBrush>
            </Ellipse.Fill>
          </Ellipse>
          <Ellipse Canvas.Left="27" Canvas.Top="66" Width="46" Height="20" Opacity="0.55">
            <Ellipse.Fill>
              <RadialGradientBrush>
                <GradientStop Color="#99E6F4FF" Offset="0"/>
                <GradientStop Color="#00E6F4FF" Offset="1"/>
              </RadialGradientBrush>
            </Ellipse.Fill>
          </Ellipse>
          <Ellipse Canvas.Left="15" Canvas.Top="6" Width="70" Height="36" Opacity="0.85">
            <Ellipse.Fill>
              <LinearGradientBrush StartPoint="0.5,0" EndPoint="0.5,1">
                <GradientStop Color="#B8FFFFFF" Offset="0"/>
                <GradientStop Color="#3DFFFFFF" Offset="0.55"/>
                <GradientStop Color="#00FFFFFF" Offset="1"/>
              </LinearGradientBrush>
            </Ellipse.Fill>
            <Ellipse.RenderTransform>
              <RotateTransform Angle="-16" CenterX="35" CenterY="18"/>
            </Ellipse.RenderTransform>
          </Ellipse>
          <Ellipse Canvas.Left="27" Canvas.Top="14" Width="17" Height="9" Opacity="0.9">
            <Ellipse.Fill>
              <RadialGradientBrush>
                <GradientStop Color="#F2FFFFFF" Offset="0"/>
                <GradientStop Color="#00FFFFFF" Offset="1"/>
              </RadialGradientBrush>
            </Ellipse.Fill>
            <Ellipse.RenderTransform>
              <RotateTransform Angle="-24" CenterX="8.5" CenterY="4.5"/>
            </Ellipse.RenderTransform>
          </Ellipse>
          <Path Data="M 8,50 A 42,42 0 0 1 47,8" Stroke="#E6EDF8FF" StrokeThickness="2.2" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
          <Path Data="M 91.5,56 A 42,42 0 0 1 58,90.7" Stroke="#668FD0FF" StrokeThickness="1.3" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
        </Canvas>
      </Viewbox>
      <Ellipse x:Name="Rim" HorizontalAlignment="Center" VerticalAlignment="Center" Stroke="{StaticResource RimBrush}" StrokeThickness="1.2" IsHitTestVisible="False"/>
      <Path x:Name="Logo" HorizontalAlignment="Center" VerticalAlignment="Center" Stretch="Uniform" IsHitTestVisible="False">
        <Path.Fill>
          <LinearGradientBrush StartPoint="0.12,0.05" EndPoint="0.88,0.95">
            <GradientStop Color="#F2FAFF" Offset="0"/>
            <GradientStop Color="#C6E2FF" Offset="0.42"/>
            <GradientStop Color="#9CCBFF" Offset="1"/>
          </LinearGradientBrush>
        </Path.Fill>
        <Path.Effect>
          <DropShadowEffect Color="#03102E" BlurRadius="5" ShadowDepth="1.2" Opacity="0.55"/>
        </Path.Effect>
      </Path>
      <Ellipse x:Name="HitBall" HorizontalAlignment="Center" VerticalAlignment="Center" Fill="Transparent" Cursor="SizeAll"/>
    </Grid>
  </Canvas>
</Window>
'@

# The bubble lives in its own click-through, no-activate window. The ball
# window therefore never moves or resizes when hover starts/ends, and bubble
# updates cannot feed back into the ball's hit testing.
$bubbleXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="DSH Desktop Ball Bubble" Width="268" Height="142"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ShowActivated="False" ResizeMode="NoResize"
        WindowStartupLocation="Manual" SizeToContent="Manual"
        UseLayoutRounding="True" SnapsToDevicePixels="True" Focusable="False" IsHitTestVisible="False">
  <Canvas x:Name="BubbleRoot" Background="{x:Null}" IsHitTestVisible="False">
    <!-- Fixed card size with vertically centered content: snapshots that add a
         wrapped line cannot resize or reposition the bubble while it is shown. -->
    <Border x:Name="Bubble" Width="236" Height="110" Canvas.Left="16" Canvas.Top="16"
            Background="#FFFFFFFF" BorderBrush="#2414233F" BorderThickness="1" CornerRadius="12"
            Padding="13,10,13,11" SnapsToDevicePixels="True" IsHitTestVisible="False">
      <Border.Effect>
        <DropShadowEffect Color="#000000" BlurRadius="18" ShadowDepth="2" Opacity="0.28"/>
      </Border.Effect>
      <StackPanel VerticalAlignment="Center" IsHitTestVisible="False">
        <StackPanel Orientation="Horizontal">
          <Ellipse x:Name="BubbleDot" Width="8" Height="8" Margin="0,0,6,0" VerticalAlignment="Center"/>
          <TextBlock x:Name="BubbleTitle" FontSize="14" FontWeight="SemiBold" Foreground="#16233B"
                     FontFamily="Microsoft YaHei UI, Segoe UI"/>
        </StackPanel>
        <TextBlock x:Name="BubbleCounts" Margin="0,5,0,0" FontSize="11.5" Foreground="#586A85"
                   TextWrapping="Wrap" FontFamily="Microsoft YaHei UI, Segoe UI" LineHeight="17"/>
        <TextBlock x:Name="BubbleActivity" Margin="0,4,0,0" FontSize="11" Foreground="#7F8FA6"
                   TextWrapping="Wrap" FontFamily="Microsoft YaHei UI, Segoe UI"/>
      </StackPanel>
    </Border>
  </Canvas>
</Window>
'@

try {
    $window = [System.Windows.Markup.XamlReader]::Load([System.Xml.XmlReader]::Create([System.IO.StringReader]::new($xaml)))
} catch {
    Write-Log "xaml load failed: $($_.Exception.Message)"
    exit 5
}
try {
    $script:bubbleWindow = [System.Windows.Markup.XamlReader]::Load([System.Xml.XmlReader]::Create([System.IO.StringReader]::new($bubbleXaml)))
} catch {
    Write-Log "bubble xaml load failed: $($_.Exception.Message)"
    exit 6
}
$script:window = $window
$script:root = $window.FindName('Root')
$script:ballHost = $window.FindName('BallHost')
$script:ball = $window.FindName('Ball')
$script:ring = $window.FindName('Ring')
$script:glass = $window.FindName('GlassLayer')
$script:rim = $window.FindName('Rim')
$script:logo = $window.FindName('Logo')
$script:hitBall = $window.FindName('HitBall')
$script:ballShadow = $script:ball.Effect
try {
    $logoFile = Join-Path $ScriptDir 'logo.svg'
    $logoText = [System.IO.File]::ReadAllText($logoFile, [System.Text.Encoding]::UTF8)
    $logoMatch = [regex]::Match($logoText, '\sd="([^"]+)"')
    if ($logoMatch.Success) {
        $script:logo.Data = [System.Windows.Media.Geometry]::Parse('F1 ' + $logoMatch.Groups[1].Value)
    } else {
        Write-Log 'logo.svg has no path data'
    }
} catch {
    Write-Log "logo load failed: $($_.Exception.Message)"
}
$script:hoverScale = $window.FindName('HoverScale')
$script:breathScale = $window.FindName('BreathScale')
$script:shake = $window.FindName('Shake')
$script:ringRotate = $window.FindName('RingRotate')
$script:bubble = $script:bubbleWindow.FindName('Bubble')
$script:bubbleDot = $script:bubbleWindow.FindName('BubbleDot')
$script:bubbleTitle = $script:bubbleWindow.FindName('BubbleTitle')
$script:bubbleCounts = $script:bubbleWindow.FindName('BubbleCounts')
$script:bubbleActivity = $script:bubbleWindow.FindName('BubbleActivity')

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
    if ($script:bubbleOpen) { Hide-Bubble }
    Set-CompactWindow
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
    if ($null -ne $script:pendingConfig.showBubble) { $script:showBubble = [bool]$script:pendingConfig.showBubble }

    $script:ball.Width = $sz
    $script:ball.Height = $sz
    $script:ballHost.Width = $script:ballHostSize
    $script:ballHost.Height = $script:ballHostSize
    if ($script:ballHover) { $script:ballHost.Opacity = 1.0 } else { $script:ballHost.Opacity = $script:opacityValue }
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
    if ($script:bubbleOpen) {
        if (-not $script:showBubble) { Hide-Bubble } else { Update-BubbleContent; Reposition-Bubble }
    }
}

$script:pendingConfig = [pscustomobject]@{ size = 50; opacity = 0.6; showBubble = $true }

# ---------------------------------------------------------------- tones and animations
$script:tones = @{
    idle = @{
        ball = 'BallBrushIdle'; ring = '#7E96B8'; ringOpacity = 0.50; dash = $null; rotate = 0;
        breathFrom = 1.0; breathTo = 1.028; breathSec = 3.2; shadow = '#6C8DC2'; shadowOpacity = 0.40;
        title = '#5B6B85'; dot = '#8FA3BF'; hover = 1.05; shake = $false
    }
    thinking = @{
        ball = 'BallBrushActive'; ring = '#5AB7FF'; ringOpacity = 0.92; dash = @(2.2, 1.6); rotate = 3.2;
        breathFrom = 1.0; breathTo = 1.035; breathSec = 1.8; shadow = '#3AA8FF'; shadowOpacity = 0.62;
        title = '#1E63C7'; dot = '#2F8BF0'; hover = 1.06; shake = $false
    }
    tool = @{
        ball = 'BallBrushActive'; ring = '#5CE1E6'; ringOpacity = 1.0; dash = @(3.0, 1.2); rotate = 0.85;
        breathFrom = 1.0; breathTo = 1.04; breathSec = 0.9; shadow = '#2FD4DE'; shadowOpacity = 0.70;
        title = '#0B7285'; dot = '#19BFCB'; hover = 1.06; shake = $false
    }
    subagent = @{
        ball = 'BallBrushActive'; ring = '#9BB8FF'; ringOpacity = 0.95; dash = @(1.6, 1.2); rotate = 1.55;
        breathFrom = 1.0; breathTo = 1.03; breathSec = 1.5; shadow = '#6F8FFF'; shadowOpacity = 0.66;
        title = '#3B5BDB'; dot = '#6F8FFF'; hover = 1.06; shake = $false
    }
    waiting = @{
        ball = 'BallBrushActive'; ring = '#FFB020'; ringOpacity = 1.0; dash = $null; rotate = 0;
        breathFrom = 1.0; breathTo = 1.075; breathSec = 0.6; shadow = '#FFB020'; shadowOpacity = 0.78;
        title = '#B26A00'; dot = '#FFB020'; hover = 1.07; shake = $false
    }
    error = @{
        ball = 'BallBrushError'; ring = '#FF9A9A'; ringOpacity = 0.95; dash = @(1.2, 1.0); rotate = 0;
        breathFrom = 1.0; breathTo = 1.02; breathSec = 2.6; shadow = '#FF5A5F'; shadowOpacity = 0.75;
        title = '#C92A2F'; dot = '#E5484D'; hover = 1.06; shake = $true
    }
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

function Stop-Rotate {
    $script:ringRotate.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $null)
}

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
    $keys = @(
        @(0.0, 0.0), @(0.15, -4.0), @(0.35, 4.0), @(0.55, -2.6), @(0.75, 2.6), @(1.0, 0.0)
    )
    foreach ($k in $keys) {
        $kf = [System.Windows.Media.Animation.LinearDoubleKeyFrame]::new([double]$k[1], [System.Windows.Media.Animation.KeyTime]::FromPercent([double]$k[0]))
        $a.KeyFrames.Add($kf)
    }
    $script:shake.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $a)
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
    $script:ring.Stroke = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.ColorConverter]::ConvertFromString($cfg.ring))
    $script:ring.Opacity = [double]$cfg.ringOpacity

    if ($null -eq $cfg.dash) {
        $script:ring.StrokeDashArray = $null
    } else {
        $d = New-Object System.Windows.Media.DoubleCollection
        foreach ($v in $cfg.dash) { $d.Add([double]$v) }
        $script:ring.StrokeDashArray = $d
    }

    $script:ballShadow.Color = [System.Windows.Media.ColorConverter]::ConvertFromString($cfg.shadow)
    $script:ballShadow.Opacity = [double]$cfg.shadowOpacity

    Stop-Rotate
    if ([double]$cfg.rotate -gt 0) { Start-Rotate ([double]$cfg.rotate) }
    Start-Breath ([double]$cfg.breathFrom) ([double]$cfg.breathTo) ([double]$cfg.breathSec)
    if ($cfg.shake) { Start-Shake } else { Stop-Shake }
    Write-Log "tone -> $tone"
}

function Set-BallHover([bool]$active) {
    if ($script:ballHover -eq $active) { return }
    $script:ballHover = $active
    if ($active) {
        if ($null -ne $script:toneCfg) {
            $solidBrush = $script:window.FindResource(([string]$script:toneCfg.ball) + 'Solid')
            if ($null -ne $solidBrush) { $script:ball.Fill = $solidBrush }
        }
        $script:ballHost.Opacity = 1.0
    } else {
        if ($null -ne $script:toneCfg) {
            $frostedBrush = $script:window.FindResource([string]$script:toneCfg.ball)
            if ($null -ne $frostedBrush) { $script:ball.Fill = $frostedBrush }
        }
        $script:ballHost.Opacity = $script:opacityValue
    }
}

# ---------------------------------------------------------------- bubble
function Get-ActivityText {
    if ($null -eq $script:snapshot) { return $script:ui.noActivity }
    $act = $script:snapshot.activity
    if ($null -eq $act -or -not (Test-Number $act.at)) { return $script:ui.noActivity }
    $nowMs = [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
    $delta = [Math]::Max(0.0, [double]$nowMs - [double]$act.at)
    $sec = [int][Math]::Floor($delta / 1000.0)
    if ($sec -lt 3) { $rel = [string]$script:ui.justNow }
    elseif ($sec -lt 60) { $rel = [string]($script:ui.secondsAgo -f $sec) }
    elseif ($sec -lt 3600) { $rel = [string]($script:ui.minutesAgo -f [int][Math]::Floor($sec / 60.0)) }
    else { $rel = [string]($script:ui.hoursAgo -f [int][Math]::Floor($sec / 3600.0)) }
    $label = [string]$act.label
    if ([string]::IsNullOrEmpty($label)) { return $rel }
    return [string]($script:ui.activityFormat -f $label, $rel)
}

function Get-CountsText {
    $s = $script:snapshot
    $parts = New-Object System.Collections.Generic.List[string]
    if ($null -ne $s) {
        if ([int]$s.waiting -gt 0) { $parts.Add([string]($script:ui.countWaiting -f [int]$s.waiting)) }
        if ([int]$s.error -gt 0) { $parts.Add([string]($script:ui.countError -f [int]$s.error)) }
        if ([int]$s.running -gt 0) { $parts.Add([string]($script:ui.countRunning -f [int]$s.running)) }
        if ([int]$s.idle -gt 0) { $parts.Add([string]($script:ui.countIdle -f [int]$s.idle)) }
    }
    if ($parts.Count -eq 0) { return [string]$script:ui.noSessions }
    return ($parts -join [string]$script:ui.countSeparator)
}

function Update-BubbleContent {
    $s = $script:snapshot
    $cfg = $script:toneCfg
    if ($null -eq $cfg) { return }
    $titleText = ''
    if ($null -ne $s -and $null -ne $s.detail) { $titleText = [string]$s.detail }
    if ([string]::IsNullOrEmpty($titleText)) { $titleText = $script:tone }
    $script:bubbleTitle.Text = $titleText
    $script:bubbleTitle.Foreground = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.ColorConverter]::ConvertFromString($cfg.title))
    $script:bubbleDot.Fill = [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.ColorConverter]::ConvertFromString($cfg.dot))
    $script:bubbleCounts.Text = Get-CountsText
    $text = Get-ActivityText
    $script:lastActivityText = $text
    $script:bubbleActivity.Text = $text
}

function Update-ActivityText {
    if (-not $script:bubbleOpen) { return }
    $text = Get-ActivityText
    if ($text -ne $script:lastActivityText) {
        $script:lastActivityText = $text
        $script:bubbleActivity.Text = $text
    }
}

function Get-BubblePlacement {
    $vs = Get-VirtualScreen
    $ballLeft = $script:baseLeft + $script:margin
    $ballTop = $script:baseTop + $script:margin
    $ballCenterX = $ballLeft + $script:ballHostSize / 2.0
    $ballCenterY = $ballTop + $script:ballHostSize / 2.0
    $bw = $script:bubbleWidth
    $bh = $script:bubbleHeight

    $placeRight = $ballCenterX -lt ($vs.left + $vs.width / 2.0)
    if ($placeRight) { $cardLeft = $ballLeft + $script:ballHostSize + $script:gap }
    else { $cardLeft = $ballLeft - $script:gap - $bw }
    $cardTop = $ballCenterY - $bh / 2.0

    # Keep the visible card on the virtual desktop; the shadow margin may hang
    # past the edge, just as it did when the card shared the ball window.
    $minX = $vs.left + 4.0
    $maxX = $vs.left + $vs.width - $bw - 4.0
    if ($maxX -lt $minX) { $maxX = $minX }
    if ($cardLeft -lt $minX) { $cardLeft = $minX } elseif ($cardLeft -gt $maxX) { $cardLeft = $maxX }
    $minY = $vs.top + 4.0
    $maxY = $vs.top + $vs.height - $bh - 4.0
    if ($maxY -lt $minY) { $maxY = $minY }
    if ($cardTop -lt $minY) { $cardTop = $minY } elseif ($cardTop -gt $maxY) { $cardTop = $maxY }

    return @{ left = $cardLeft - $script:margin; top = $cardTop - $script:margin }
}

function Reposition-Bubble {
    $p = Get-BubblePlacement
    $script:bubbleWindow.Left = [double]$p.left
    $script:bubbleWindow.Top = [double]$p.top
}

function Show-Bubble {
    if (-not $script:showBubble) { return }
    if ($null -eq $script:snapshot) { return }
    if ($null -eq $script:toneCfg) { return }
    Update-BubbleContent
    if ($script:bubbleOpen) { return }

    # Place the hidden window before its first Show, so the bubble appears once
    # at its final position without any intermediate size or position frames.
    Reposition-Bubble
    $script:bubbleOpen = $true
    $script:bubbleWindow.Show()
    Write-Log ("bubble shown at {0},{1}" -f $script:bubbleWindow.Left, $script:bubbleWindow.Top)
}

function Hide-Bubble {
    if (-not $script:bubbleOpen) { return }
    if ($null -ne $script:hideTimer) { $script:hideTimer.Stop() }
    $script:bubbleOpen = $false
    $script:bubbleWindow.Hide()
    if (-not $script:pointerOnBall) { Set-BallHover $false }
    Write-Log 'bubble hidden'
}

function Test-CursorOverBall {
    if ($script:hwnd -eq [IntPtr]::Zero) { return $false }
    return [DshBallNative]::CursorInWindow($script:hwnd)
}

function Reset-Position {
    $d = Get-DefaultPosition
    Set-CompactPosition $d.x $d.y
    Save-Position
}

function Hide-ForSession {
    try {
        Write-Stdout '{"type":"hidden"}'
    } catch { }
    $script:window.Close()
}

# ---------------------------------------------------------------- protocol
function Handle-Line([string]$line) {
    if ([string]::IsNullOrWhiteSpace($line)) { return }
    try {
        $msg = $line | ConvertFrom-Json
    } catch {
        Write-Log "bad json line: $($_.Exception.Message)"
        return
    }
    if ($null -eq $msg -or $null -eq $msg.type) { return }
    switch ([string]$msg.type) {
        'config' {
            $script:pendingConfig = $msg
            Apply-Config
        }
        'state' {
            $script:snapshot = $msg
            $tone = 'idle'
            if ($null -ne $msg.tone) { $tone = [string]$msg.tone } elseif ($null -ne $msg.state) { $tone = [string]$msg.state }
            if ($tone -ne $script:tone) { Set-Tone $tone }
            if ($script:bubbleOpen) { Update-BubbleContent }
        }
        'ping' {
            Write-Stdout '{"type":"pong"}'
        }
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
        Update-ActivityText
    } catch {
        Write-Log "poll error: $($_.Exception.Message)"
    }
}

# ---------------------------------------------------------------- interaction wiring
$menu = New-Object System.Windows.Controls.ContextMenu
$itemReset = New-Object System.Windows.Controls.MenuItem
$itemReset.Header = [string]$script:ui.menuReset
$itemReset.Add_Click({
    try { Reset-Position } catch { Write-Log "reset menu: $($_.Exception.Message)" }
})
$itemHide = New-Object System.Windows.Controls.MenuItem
$itemHide.Header = [string]$script:ui.menuHide
$itemHide.Add_Click({
    try { Hide-ForSession } catch { Write-Log "hide menu: $($_.Exception.Message)" }
})
[void]$menu.Items.Add($itemReset)
[void]$menu.Items.Add($itemHide)
$script:hitBall.ContextMenu = $menu

function Set-Hover([double]$to) {
    $dur = [TimeSpan]::FromMilliseconds(120)
    foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
        $a = [System.Windows.Media.Animation.DoubleAnimation]::new($to, $dur)
        $script:hoverScale.BeginAnimation($prop, $a)
    }
}

$script:hitBall.Add_MouseEnter({
    try {
        if ($null -ne $script:hideTimer) { $script:hideTimer.Stop() }
        $script:pointerOnBall = $true
        Set-Hover ([double]$script:toneCfg.hover)
        Set-BallHover $true
        Write-Log 'hover enter'
        Show-Bubble
    } catch { Write-Log "mouse enter: $($_.Exception.Message)" }
})

$script:hitBall.Add_MouseLeave({
    try {
        if ($null -ne $script:toneCfg) { Set-Hover 1.0 }
        $script:pointerOnBall = $false
        if (-not $script:bubbleOpen) { Set-BallHover $false }
        Write-Log 'hover leave'
        if ($null -ne $script:hideTimer) { $script:hideTimer.Start() }
    } catch { Write-Log "mouse leave: $($_.Exception.Message)" }
})

$script:hitBall.Add_MouseLeftButtonDown({
    try {
        if ($script:bubbleOpen) { Hide-Bubble }
        if ($null -ne $script:hideTimer) { $script:hideTimer.Stop() }
        $script:window.DragMove()
        $p = Get-ClampedPosition $script:window.Left $script:window.Top
        $script:baseLeft = $p.x
        $script:baseTop = $p.y
        Set-CompactWindow
        Save-Position
        $over = Test-CursorOverBall
        $script:pointerOnBall = $over
        Set-BallHover $over
        if ($script:showBubble -and $over) { Show-Bubble }
    } catch { Write-Log "drag: $($_.Exception.Message)" }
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

$script:bubbleWindow.Add_SourceInitialized({
    try {
        $helper = New-Object System.Windows.Interop.WindowInteropHelper -ArgumentList $script:bubbleWindow
        $bhwnd = $helper.Handle
        $script:bubbleHwnd = $bhwnd
        Write-Log 'bubble source initialized'
        $ex = [DshBallNative]::GetWindowLong($bhwnd, -20)
        # Tool window + never activate + fully click-through: the card is
        # informative only and must not swallow desktop clicks.
        $ex = $ex -bor 0x80 -bor 0x08000000 -bor 0x20
        [void][DshBallNative]::SetWindowLong($bhwnd, -20, $ex)
    } catch { Write-Log "bubble source initialized: $($_.Exception.Message)" }
})

$script:window.Add_Loaded({
    try {
        $script:hasShown = $true
        $script:hideTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:hideTimer.Interval = [TimeSpan]::FromMilliseconds(180)
        $script:hideTimer.Add_Tick({
            try {
                if (-not $script:bubbleOpen) { $script:hideTimer.Stop(); return }
                $overWindow = $false
                if ($script:hwnd -ne [IntPtr]::Zero) { $overWindow = [DshBallNative]::CursorInWindow($script:hwnd) }
                if (-not $overWindow -and $script:bubbleOpen -and $script:bubbleHwnd -ne [IntPtr]::Zero) {
                    $overWindow = [DshBallNative]::CursorInWindow($script:bubbleHwnd)
                }
                # Keep polling while the pointer rests on the bubble: that
                # window is click-through, so it sends no mouse-leave event.
                if (-not $overWindow) { Hide-Bubble }
            } catch { Write-Log "hide timer: $($_.Exception.Message)" }
        })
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

$script:window.Add_Closed({
    try {
        if ($null -ne $script:pollTimer) { $script:pollTimer.Stop() }
        if ($null -ne $script:hideTimer) { $script:hideTimer.Stop() }
        if ($script:bubbleOpen) { $script:bubbleWindow.Hide() }
        Write-Log 'overlay closed'
    } catch { }
    try { [System.Windows.Threading.Dispatcher]::CurrentDispatcher.InvokeShutdown() } catch { }
})

# ---------------------------------------------------------------- start
try {
    Apply-Config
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
