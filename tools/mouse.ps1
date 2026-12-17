# Test helper: physical-pixel pointer actions (hover / click / drag).
param(
  [Parameter(Mandatory = $true)][string]$Action,
  [int]$X = 0, [int]$Y = 0,
  [int]$X2 = 0, [int]$Y2 = 0,
  [int]$HoldMs = 0
)
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class TestMouse {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint flags, uint dx, uint dy, uint data, UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
    public struct POINT { public int X; public int Y; }
}
"@
[TestMouse]::SetProcessDPIAware() | Out-Null
switch ($Action) {
  'move' {
    [TestMouse]::SetCursorPos($X, $Y) | Out-Null
  }
  'click' {
    [TestMouse]::SetCursorPos($X, $Y) | Out-Null
    Start-Sleep -Milliseconds 120
    [TestMouse]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 60
    [TestMouse]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
  }
  'doubleclick' {
    [TestMouse]::SetCursorPos($X, $Y) | Out-Null
    Start-Sleep -Milliseconds 120
    [TestMouse]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 45
    [TestMouse]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 90
    [TestMouse]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 45
    [TestMouse]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
  }
  'rightclick' {
    [TestMouse]::SetCursorPos($X, $Y) | Out-Null
    Start-Sleep -Milliseconds 150
    [TestMouse]::mouse_event(0x0008, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 60
    [TestMouse]::mouse_event(0x0010, 0, 0, 0, [UIntPtr]::Zero)
  }
  'drag' {
    [TestMouse]::SetCursorPos($X, $Y) | Out-Null
    Start-Sleep -Milliseconds 200
    [TestMouse]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 120
    $steps = 14
    for ($i = 1; $i -le $steps; $i++) {
      $nx = [int]($X + ($X2 - $X) * $i / $steps)
      $ny = [int]($Y + ($Y2 - $Y) * $i / $steps)
      [TestMouse]::SetCursorPos($nx, $ny) | Out-Null
      Start-Sleep -Milliseconds 35
    }
    Start-Sleep -Milliseconds 150
    [TestMouse]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
  }
  'dragstart' {
    # Leaves the primary button held after moving to X2,Y2 so another step can
    # capture the live drag preview. Always finish with -Action mouseup.
    [TestMouse]::SetCursorPos($X, $Y) | Out-Null
    Start-Sleep -Milliseconds 200
    [TestMouse]::mouse_event(0x0002, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 120
    # Cross the drag threshold in a tiny first step, as a real pointer would,
    # so WPF DragMove keeps the grab offset from the ball centre.
    $dx = $X2 - $X
    $dy = $Y2 - $Y
    if ([Math]::Abs($dx) -ge [Math]::Abs($dy)) { $sx = [Math]::Sign($dx) * 8; $sy = 0 } else { $sx = 0; $sy = [Math]::Sign($dy) * 8 }
    [TestMouse]::SetCursorPos(($X + $sx), ($Y + $sy)) | Out-Null
    Start-Sleep -Milliseconds 60
    $steps = 22
    for ($i = 1; $i -le $steps; $i++) {
      $nx = [int]($X + $sx + ($X2 - $X - $sx) * $i / $steps)
      $ny = [int]($Y + $sy + ($Y2 - $Y - $sy) * $i / $steps)
      [TestMouse]::SetCursorPos($nx, $ny) | Out-Null
      Start-Sleep -Milliseconds 32
    }
    if ($HoldMs -gt 0) { Start-Sleep -Milliseconds $HoldMs }
  }
  'mouseup' {
    [TestMouse]::mouse_event(0x0004, 0, 0, 0, [UIntPtr]::Zero)
  }
  'wheel' {
    [TestMouse]::SetCursorPos($X, $Y) | Out-Null
    [TestMouse]::mouse_event(0x0800, 0, 0, [uint32]$HoldMs, [UIntPtr]::Zero)
  }
}
$p = New-Object TestMouse+POINT
[TestMouse]::GetCursorPos([ref]$p) | Out-Null
"cursor=$($p.X),$($p.Y)"
