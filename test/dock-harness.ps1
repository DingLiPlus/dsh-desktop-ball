# Small PowerShell bridge so Node tests can exercise src/dock.ps1 directly.
param(
    [Parameter(Mandatory = $true)][string]$Mode,
    [Parameter(Mandatory = $true)][string]$Data
)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSCommandPath) '..\src\dock.ps1')
$parsed = $Data | ConvertFrom-Json
function Invoke-DockOp($op) {
    $work = $op.work
    switch ([string]$op.mode) {
        'normalize' { return @{ side = (Normalize-DockSide ([string]$op.side)) } }
        'threshold' { return @{ value = (Get-DockThreshold ([double]$op.size) ([bool]$op.sticky)) } }
        'panelleft' {
            $margin = if ($null -ne $op.margin) { [double]$op.margin } else { 8.0 }
            return @{ value = (Get-PanelLeftForWork -LeftEdge ([double]$op.leftEdge) -RightEdge ([double]$op.rightEdge) -CenterX ([double]$op.centerX) -CardWidth ([double]$op.cardWidth) -Gap ([double]$op.gap) -WorkLeft ([double]$op.workLeft) -WorkRight ([double]$op.workRight) -Margin $margin) }
        }
        'hit' {
            return (Get-DockHit ([double]$op.centerX) ([double]$op.centerY) ([double]$op.size) $work ([double]$op.threshold))
        }
        'position' {
            return (Get-DockedWindowPosition -CenterX ([double]$op.centerX) -CenterY ([double]$op.centerY) -Size ([double]$op.size) -WindowSize ([double]$op.windowSize) -Work $work -Side ([string]$op.side) -Gap ([double]$op.gap))
        }
        'badge' {
            $inflate = if ($null -ne $op.inflate) { [double]$op.inflate } else { 4.0 }
            return @{ hit = [bool](Test-DockBadgeHit -CursorX ([double]$op.x) -CursorY ([double]$op.y) -Badge $op.bounds -Inflate $inflate) }
        }
        'railside' { return @{ side = (Select-DockRailSide $op.hit) } }
        default { throw "Unknown mode: $($op.mode)" }
    }
}
if ($Mode -eq 'batch') {
    $results = New-Object System.Collections.ArrayList
    foreach ($op in @($parsed)) { [void]$results.Add((Invoke-DockOp $op)) }
    ConvertTo-Json -InputObject @($results) -Depth 6 -Compress
} else {
    $parsed | Add-Member -NotePropertyName mode -NotePropertyValue $Mode -Force
    $one = Invoke-DockOp $parsed
    ConvertTo-Json -InputObject $one -Depth 6 -Compress
}
