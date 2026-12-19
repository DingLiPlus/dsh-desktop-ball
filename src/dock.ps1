# Edge-docking geometry for the desktop ball (ASCII only, pure functions).
# Coordinates are DIPs relative to the virtual desktop. A side name is the
# canonical combination of at most one x side (left/right) and one y side
# (top/bottom), joined with '+' in that order (for example "right+bottom").

function Normalize-DockSide([string]$Side) {
    if ([string]::IsNullOrWhiteSpace($Side)) { return '' }
    $parts = @($Side.Trim().ToLowerInvariant() -split '\+' | Where-Object { $_ -ne '' })
    if ($parts.Count -eq 0 -or $parts.Count -gt 2) { return '' }
    $xs = @($parts | Where-Object { $_ -eq 'left' -or $_ -eq 'right' })
    $ys = @($parts | Where-Object { $_ -eq 'top' -or $_ -eq 'bottom' })
    $allowed = $xs.Count + $ys.Count
    if ($xs.Count -gt 1 -or $ys.Count -gt 1 -or $allowed -ne $parts.Count) { return '' }
    return (@($xs) + @($ys)) -join '+'
}

function Get-DockThreshold([double]$Size, [bool]$Sticky) {
    $enter = [Math]::Max(44.0, $Size * 0.95)
    if ($Sticky) { return $enter + 18.0 }
    return $enter
}

function Get-PanelLeftForWork {
    # Choose the side of the free ball that opens the card inside the ball's
    # own monitor, flipping sides when the preferred one would cross the edge.
    param(
        [double]$LeftEdge, [double]$RightEdge, [double]$CenterX, [double]$CardWidth,
        [double]$Gap, [double]$WorkLeft, [double]$WorkRight, [double]$Margin = 8.0
    )
    $minX = $WorkLeft + $Margin
    $maxX = $WorkRight - $CardWidth - $Margin
    if ($maxX -lt $minX) { $maxX = $minX }
    $rightLeft = $RightEdge + $Gap
    $leftLeft = $LeftEdge - $Gap - $CardWidth
    $fitsRight = ($rightLeft -ge $minX -and $rightLeft -le $maxX)
    $fitsLeft = ($leftLeft -ge $minX -and $leftLeft -le $maxX)
    $preferRight = $CenterX -lt (($WorkLeft + $WorkRight) / 2.0)
    if ($preferRight) {
        if ($fitsRight) { $cardLeft = $rightLeft }
        elseif ($fitsLeft) { $cardLeft = $leftLeft }
        else { $cardLeft = $rightLeft }
    } else {
        if ($fitsLeft) { $cardLeft = $leftLeft }
        elseif ($fitsRight) { $cardLeft = $rightLeft }
        else { $cardLeft = $leftLeft }
    }
    if ($cardLeft -lt $minX) { $cardLeft = $minX } elseif ($cardLeft -gt $maxX) { $cardLeft = $maxX }
    return $cardLeft
}

function Get-DockHit([double]$CenterX, [double]$CenterY, [double]$Size, $Work, [double]$Threshold) {
    $radius = $Size / 2.0
    $leftGap = ($CenterX - $radius) - [double]$Work.left
    $rightGap = [double]$Work.right - ($CenterX + $radius)
    $topGap = ($CenterY - $radius) - [double]$Work.top
    $bottomGap = [double]$Work.bottom - ($CenterY + $radius)

    $xSide = ''
    if ($leftGap -le $Threshold -or $rightGap -le $Threshold) {
        if ($leftGap -le $rightGap) {
            if ($leftGap -le $Threshold) { $xSide = 'left' }
        } else {
            if ($rightGap -le $Threshold) { $xSide = 'right' }
        }
    }
    $ySide = ''
    if ($topGap -le $Threshold -or $bottomGap -le $Threshold) {
        if ($topGap -le $bottomGap) {
            if ($topGap -le $Threshold) { $ySide = 'top' }
        } else {
            if ($bottomGap -le $Threshold) { $ySide = 'bottom' }
        }
    }
    $side = (@($xSide, $ySide) | Where-Object { $_ -ne '' }) -join '+'
    return [pscustomobject]@{
        side = $side; xSide = $xSide; ySide = $ySide
        leftGap = $leftGap; rightGap = $rightGap; topGap = $topGap; bottomGap = $bottomGap
    }
}

function Get-DockedWindowPosition {
    param(
        [double]$CenterX, [double]$CenterY, [double]$Size, [double]$WindowSize,
        $Work, [string]$Side, [double]$Gap = 4.0
    )
    $normalized = Normalize-DockSide $Side
    if ($normalized -eq '') { return $null }
    $parts = @($normalized -split '\+')
    $radius = $Size / 2.0
    $minX = [double]$Work.left + $Gap + $radius
    $maxX = [double]$Work.right - $Gap - $radius
    $minY = [double]$Work.top + $Gap + $radius
    $maxY = [double]$Work.bottom - $Gap - $radius
    if ($maxX -lt $minX) { $minX = ($Work.left + $Work.right) / 2.0; $maxX = $minX }
    if ($maxY -lt $minY) { $minY = ($Work.top + $Work.bottom) / 2.0; $maxY = $minY }
    $cx = $CenterX
    $cy = $CenterY
    if ([double]::IsNaN($cx) -or [double]::IsInfinity($cx)) { $cx = ($minX + $maxX) / 2.0 }
    if ([double]::IsNaN($cy) -or [double]::IsInfinity($cy)) { $cy = ($minY + $maxY) / 2.0 }
    if ($cx -lt $minX) { $cx = $minX } elseif ($cx -gt $maxX) { $cx = $maxX }
    if ($cy -lt $minY) { $cy = $minY } elseif ($cy -gt $maxY) { $cy = $maxY }
    if ($parts -contains 'left') { $cx = $minX }
    elseif ($parts -contains 'right') { $cx = $maxX }
    if ($parts -contains 'top') { $cy = $minY }
    elseif ($parts -contains 'bottom') { $cy = $maxY }
    return [pscustomobject]@{
        x = $cx - $WindowSize / 2.0
        y = $cy - $WindowSize / 2.0
        centerX = $cx
        centerY = $cy
        side = $normalized
    }
}

# The notification badge is a separate click-through window. Its generous
# invisible hover margin lets the pointer rest on the small circle before the
# notification panel unfolds. Coordinates are global WPF DIP.
function Test-DockBadgeHit {
    param(
        [double]$CursorX,
        [double]$CursorY,
        $Badge,
        [double]$Inflate = 4.0
    )
    if ($null -eq $Badge) { return $false }
    if ($Inflate -lt 0.0) { $Inflate = 0.0 }
    $l = ([double]$Badge.left) - $Inflate
    $t = ([double]$Badge.top) - $Inflate
    $r = ([double]$Badge.left) + ([double]$Badge.width) + $Inflate
    $b = ([double]$Badge.top) + ([double]$Badge.height) + $Inflate
    return (($CursorX -ge $l) -and ($CursorX -le $r) -and ($CursorY -ge $t) -and ($CursorY -le $b))
}

# Pick the single edge that will carry the folded glass rail. Left and right
# always participate; the top edge joins them. The bottom edge stays a free
# magnetic target for the round ball only. At a corner the nearer edge wins.
function Select-DockRailSide {
    param($Hit)
    if ($null -eq $Hit) { return '' }
    $xSide = [string]$Hit.xSide
    if ($xSide -ne 'left' -and $xSide -ne 'right') { $xSide = '' }
    $top = ([string]$Hit.ySide -eq 'top')
    if (-not $top) { return $xSide }
    if ($xSide -eq '') { return 'top' }
    $xGap = if ($xSide -eq 'left') { [double]$Hit.leftGap } else { [double]$Hit.rightGap }
    if ([double]$Hit.topGap -le $xGap) { return 'top' }
    return $xSide
}
