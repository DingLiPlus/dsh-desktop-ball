# Test helper: DPI-aware physical screenshot with optional crop and upscale.
param(
  [string]$Out = 'C:\Users\lenovo\.dsh\desktop-ball\shot.png',
  [int]$X = 0, [int]$Y = 0, [int]$W = 0, [int]$H = 0,
  [double]$Scale = 1.0
)
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class ShotDpi {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern int GetSystemMetrics(int i);
}
"@
[ShotDpi]::SetProcessDPIAware() | Out-Null
if ($W -le 0) { $W = [ShotDpi]::GetSystemMetrics(0) }
if ($H -le 0) { $H = [ShotDpi]::GetSystemMetrics(1) }
Add-Type -AssemblyName System.Drawing
$bmp = New-Object System.Drawing.Bitmap $W, $H
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($X, $Y, 0, 0, [System.Drawing.Size]::new($W, $H))
$g.Dispose()
if ($Scale -ne 1.0) {
  $ow = [int][Math]::Round($W * $Scale)
  $oh = [int][Math]::Round($H * $Scale)
  $scaled = New-Object System.Drawing.Bitmap $ow, $oh
  $g2 = [System.Drawing.Graphics]::FromImage($scaled)
  $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g2.DrawImage($bmp, 0, 0, $ow, $oh)
  $g2.Dispose()
  $bmp.Dispose()
  $bmp = $scaled
}
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
Write-Output $Out
