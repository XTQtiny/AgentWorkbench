#requires -Version 5.1
Set-StrictMode -Version Latest

function New-LayoutRect {
    param(
        [int]$SlotIndex,
        [string]$SlotLabel,
        [int]$Left,
        [int]$Top,
        [int]$Right,
        [int]$Bottom,
        [bool]$IsHidden = $false
    )
    return [PSCustomObject]@{
        SlotIndex = $SlotIndex
        SlotLabel = $SlotLabel
        Left      = $Left
        Top       = $Top
        Right     = $Right
        Bottom    = $Bottom
        Width     = ($Right - $Left)
        Height    = ($Bottom - $Top)
        IsHidden  = $IsHidden
    }
}

function Get-ZoomedPaneRect {
    param(
        [Parameter(Mandatory = $true)] $WorkArea,
        [int]$TopBarHeight = 0,
        [int]$StagePaddingPx = 0
    )
    $pad = [Math]::Max(0, $StagePaddingPx)
    $left = [int]$WorkArea.Left + $pad
    $top = [int]$WorkArea.Top + [Math]::Max(0, $TopBarHeight) + $pad
    $right = [int]$WorkArea.Right - $pad
    $bottom = [int]$WorkArea.Bottom - $pad
    if ($right -le $left) { $left = [int]$WorkArea.Left; $right = [int]$WorkArea.Right }
    if ($bottom -le $top) { $top = [int]$WorkArea.Top + [Math]::Max(0, $TopBarHeight); $bottom = [int]$WorkArea.Bottom }
    return (New-LayoutRect -SlotIndex 0 -SlotLabel '全屏' -Left $left -Top $top -Right $right -Bottom $bottom -IsHidden $false)
}

function Get-MasterTopBarRect {
    param(
        [Parameter(Mandatory = $true)] $WorkArea,
        [int]$BarHeight = 32
    )
    $left = [int]$WorkArea.Left
    $top = [int]$WorkArea.Top
    $right = [int]$WorkArea.Right
    $bottom = [int]$WorkArea.Bottom
    $h = [Math]::Max(1, [Math]::Min($BarHeight, ($bottom - $top) - 100))
    return [PSCustomObject]@{
        Left   = $left
        Top    = $top
        Right  = $right
        Bottom = ($top + $h)
        Width  = ($right - $left)
        Height = $h
    }
}

function Get-LayoutModeCanonical {
    <# 布局模式规范名：Quad2x2 是 Grid2x2 的对外别名；未知值回落 Grid2x2。 #>
    param([AllowNull()][string]$Mode = 'Grid2x2')
    $m = if ([string]::IsNullOrWhiteSpace($Mode)) { 'Grid2x2' } else { $Mode.Trim() }
    switch -Regex ($m) {
        '^(?i)quad2x2$' { return 'Grid2x2' }
        '^(?i)grid2x2$' { return 'Grid2x2' }
        '^(?i)split1x2$' { return 'Split1x2' }
        '^(?i)triple1plus2$' { return 'Triple1Plus2' }
        '^(?i)triple1x3$' { return 'Triple1x3' }
        '^(?i)focus1plus2$' { return 'Focus1Plus2' }
        '^(?i)focus1plus3$' { return 'Focus1Plus2' }
    }
    return 'Grid2x2'
}

function Resolve-LayoutModeList {
    <#
      把配置里的 EnabledLayouts 归一化成「规范名 + 去重 + 只保留已知布局」的有序白名单。
        - Quad2x2 / quad2x2 等别名统一成 Grid2x2，避免与 Mode 比较时失配导致原地踏步；
        - 未知值直接丢弃（不会回落成 Grid2x2，避免把垃圾配置当合法布局）；
        - 结果为空且指定 -FallbackToDefaults 时，回落为全部 4 种布局。
    #>
    param(
        [AllowNull()] $Layouts = @(),
        [switch]$FallbackToDefaults
    )
    $known = @('Split1x2', 'Triple1Plus2', 'Triple1x3', 'Grid2x2')
    $out = @()
    foreach ($x in @($Layouts)) {
        $raw = ([string]$x).Trim()
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        $canon = ''
        switch -Regex ($raw) {
            '^(?i)quad2x2$' { $canon = 'Grid2x2' }
            '^(?i)grid2x2$' { $canon = 'Grid2x2' }
            '^(?i)split1x2$' { $canon = 'Split1x2' }
            '^(?i)triple1plus2$' { $canon = 'Triple1Plus2' }
            '^(?i)triple1x3$' { $canon = 'Triple1x3' }
        }
        if (-not [string]::IsNullOrWhiteSpace($canon) -and -not ($out -contains $canon)) { $out += $canon }
    }
    if ($out.Count -eq 0 -and $FallbackToDefaults) { $out = @($known) }
    return @($out)
}

function Get-NextLayoutMode {
    <#
      在启用白名单里取「下一个」布局（纯函数）：
      当前值先做规范名归一化；不在白名单里（如 Focus 模式 / 历史脏值）就从第一个开始；
      白名单只有 1 个则原样返回该值（调用方据此判定「无法切换」）。
    #>
    param(
        [AllowNull()][string]$Current = 'Grid2x2',
        [AllowNull()] $Enabled = @()
    )
    $list = @(Resolve-LayoutModeList -Layouts $Enabled)
    if ($list.Count -eq 0) { return (Get-LayoutModeCanonical -Mode $Current) }
    if ($list.Count -eq 1) { return [string]$list[0] }
    $cur = Get-LayoutModeCanonical -Mode $Current
    $idx = -1
    for ($i = 0; $i -lt $list.Count; $i++) {
        if ([string]$list[$i] -eq $cur) { $idx = $i; break }
    }
    if ($idx -lt 0) { return [string]$list[0] }
    return [string]$list[($idx + 1) % $list.Count]
}
function Get-ModeDisplayLabel {
    <# 顶栏「布局:」按钮的短标签（纯函数）：各布局给互不相同的短名，Triple 不再被显示成 2×2。 #>
    param([AllowNull()][string]$Mode = 'Grid2x2')
    switch (Get-LayoutModeCanonical -Mode $Mode) {
        'Split1x2' { return '5:5' }
        'Triple1Plus2' { return '1+2' }
        'Triple1x3' { return '1×3' }
        'Focus1Plus2' { return '1大2' }
        default { return '2×2' }
    }
}
function Get-ModeHiddenSlotIndexes {
    <# 当前布局模式下「应当收起来」的槽位索引（容量推导）：1×2 -> 2..N-1；1+2 / 1×3 / 1大2 -> 3..N-1；2×2 -> 4..N-1。 #>
    param(
        [AllowNull()][string]$Mode = 'Grid2x2',
        [int]$TotalSlots = 4
    )
    $cap = Get-ModeCapacity -Mode $Mode
    $limit = [Math]::Max(4, $TotalSlots)
    $hidden = @()
    for ($i = $cap; $i -lt $limit; $i++) { $hidden += $i }
    return @($hidden)
}

function Test-SlotModeHidden {
    <# 该槽位在当前布局下是否属于「收起/隐藏」位（含 Triple1Plus2 / Triple1x3 的第 4 槽及任意第 5+ 替补槽）。 #>
    param(
        [AllowNull()][string]$Mode = 'Grid2x2',
        [int]$SlotIndex = -1,
        [int]$TotalSlots = 0
    )
    if ($SlotIndex -lt 0) { return $false }
    if ($TotalSlots -gt 0 -and $SlotIndex -ge $TotalSlots) { return $false }
    $cap = Get-ModeCapacity -Mode $Mode
    return ($SlotIndex -ge $cap)
}
function Get-ModeCapacity {
    <# 当前布局能显示几个槽位：1×2=2，1+2=3，1×3=3，2×2=4；Focus1Plus2=3，Focus1Plus3=4。 #>
    param([AllowNull()][string]$Mode = 'Grid2x2')
    switch (Get-LayoutModeCanonical -Mode $Mode) {
        'Split1x2' { return 2 }
        'Triple1Plus2' { return 3 }
        'Triple1x3' { return 3 }
        'Focus1Plus2' { return 3 }
        default { return 4 }
    }
}

function Get-WorkbenchLayoutRects {
    param(
        [Parameter(Mandatory = $true)] $WorkArea,
        [ValidateSet('Grid2x2', 'Quad2x2', 'Focus1Plus2', 'Split1x2', 'Triple1Plus2', 'Triple1x3')]
        [string]$Mode = 'Grid2x2',
        [double]$PrimaryRatio = 0.58,
        [double]$GridSplitX = 0.50,
        [double]$GridSplitY = 0.50,
        [int]$TopBarHeight = 0,
        [int]$PaneGapPx = 0,
        [int]$StagePaddingPx = 0,
        [int]$TotalSlots = 4
    )

    $pad = [Math]::Max(0, $StagePaddingPx)
    $gap = [Math]::Max(0, $PaneGapPx)
    $left = [int]$WorkArea.Left + $pad
    $top = [int]$WorkArea.Top + [Math]::Max(0, $TopBarHeight) + $pad
    $right = [int]$WorkArea.Right - $pad
    $bottom = [int]$WorkArea.Bottom - $pad

    $totalW = $right - $left
    $totalH = $bottom - $top
    if ($totalW -le 0 -or $totalH -le 0) {
        throw "Invalid WorkArea dimensions after TopBarHeight=$($TopBarHeight): $($totalW)x$($totalH)"
    }

    $rects = $null
    if ($Mode -eq 'Split1x2') {
        $availW = [Math]::Max(2, $totalW - $gap)
        $leftW = [int][Math]::Floor($availW / 2.0)
        $splitL = $left + $leftW
        $splitR = $splitL + $gap
        $rects = @(
            (New-LayoutRect -SlotIndex 0 -SlotLabel '左窗'  -Left $left   -Top $top -Right $splitL -Bottom $bottom -IsHidden $false),
            (New-LayoutRect -SlotIndex 1 -SlotLabel '右窗'  -Left $splitR -Top $top -Right $right  -Bottom $bottom -IsHidden $false),
            (New-LayoutRect -SlotIndex 2 -SlotLabel '隐藏1' -Left $left   -Top $top -Right $left   -Bottom $top    -IsHidden $true),
            (New-LayoutRect -SlotIndex 3 -SlotLabel '隐藏2' -Left $left   -Top $top -Right $left   -Bottom $top    -IsHidden $true)
        )
    } elseif ($Mode -eq 'Triple1Plus2') {
        # 1+2 三格：左半屏全高主窗 + 右半屏上下两个副窗（沿用同一套边距/间隙/顶栏避让）
        $availW = [Math]::Max(2, $totalW - $gap)
        $availH = [Math]::Max(2, $totalH - $gap)
        $leftW = [int][Math]::Floor($availW / 2.0)
        $topH = [int][Math]::Floor($availH / 2.0)
        $xL = $left + $leftW
        $xR = $xL + $gap
        $yT = $top + $topH
        $yB = $yT + $gap
        $rects = @(
            (New-LayoutRect -SlotIndex 0 -SlotLabel '主窗'   -Left $left -Top $top -Right $xL     -Bottom $bottom),
            (New-LayoutRect -SlotIndex 1 -SlotLabel '右上'   -Left $xR   -Top $top -Right $right  -Bottom $yT),
            (New-LayoutRect -SlotIndex 2 -SlotLabel '右下'   -Left $xR   -Top $yB  -Right $right  -Bottom $bottom),
            (New-LayoutRect -SlotIndex 3 -SlotLabel '隐藏'   -Left $left -Top $top -Right $left   -Bottom $top -IsHidden $true)
        )
    } elseif ($Mode -eq 'Triple1x3') {
        # 1×3 三竖列：横向三等分，两处间隙（偶数像素余数并入末列，保证右边界贴齐工作区）
        $availW = [Math]::Max(3, $totalW - 2 * $gap)
        $colW = [int][Math]::Floor($availW / 3.0)
        $x1 = $left + $colW
        $x2 = $x1 + $gap
        $x3 = $x2 + $colW
        $x4 = $x3 + $gap
        $rects = @(
            (New-LayoutRect -SlotIndex 0 -SlotLabel '左列' -Left $left -Top $top -Right $x1 -Bottom $bottom),
            (New-LayoutRect -SlotIndex 1 -SlotLabel '中列' -Left $x2   -Top $top -Right $x3 -Bottom $bottom),
            (New-LayoutRect -SlotIndex 2 -SlotLabel '右列' -Left $x4   -Top $top -Right $right -Bottom $bottom),
            (New-LayoutRect -SlotIndex 3 -SlotLabel '隐藏' -Left $left -Top $top -Right $left -Bottom $top -IsHidden $true)
        )
    } elseif ($Mode -eq 'Grid2x2' -or $Mode -eq 'Quad2x2') {
        $sx = if ([double]::IsNaN($GridSplitX) -or [double]::IsInfinity($GridSplitX)) { 0.50 } else { [Math]::Max(0.30, [Math]::Min(0.70, $GridSplitX)) }
        $sy = if ([double]::IsNaN($GridSplitY) -or [double]::IsInfinity($GridSplitY)) { 0.50 } else { [Math]::Max(0.30, [Math]::Min(0.70, $GridSplitY)) }
        $availW = [Math]::Max(2, $totalW - $gap)
        $availH = [Math]::Max(2, $totalH - $gap)
        $leftW = if ([Math]::Abs($sx - 0.50) -lt 0.001) { [int][Math]::Floor($availW / 2.0) } else { [int][Math]::Round($availW * $sx) }
        $topH = if ([Math]::Abs($sy - 0.50) -lt 0.001) { [int][Math]::Floor($availH / 2.0) } else { [int][Math]::Round($availH * $sy) }
        $xL = $left + $leftW
        $xR = $xL + $gap
        $yT = $top + $topH
        $yB = $yT + $gap
        $rects = @(
            (New-LayoutRect -SlotIndex 0 -SlotLabel '左上' -Left $left -Top $top -Right $xL    -Bottom $yT),
            (New-LayoutRect -SlotIndex 1 -SlotLabel '右上' -Left $xR   -Top $top -Right $right -Bottom $yT),
            (New-LayoutRect -SlotIndex 2 -SlotLabel '左下' -Left $left -Top $yB  -Right $xL    -Bottom $bottom),
            (New-LayoutRect -SlotIndex 3 -SlotLabel '右下' -Left $xR   -Top $yB  -Right $right -Bottom $bottom)
        )
    } else {
        $clamped = $PrimaryRatio
        if ([double]::IsNaN($clamped) -or [double]::IsInfinity($clamped)) { $clamped = 0.58 }
        if ($clamped -lt 0.50) { $clamped = 0.50 }
        if ($clamped -gt 0.65) { $clamped = 0.65 }

        $availW12 = [Math]::Max(2, $totalW - $gap)
        $availRightH = [Math]::Max(2, $totalH - $gap)
        $leftW12 = [int][Math]::Round($availW12 * $clamped)
        $x1L = $left + $leftW12
        $x1R = $x1L + $gap
        $h0 = [int][Math]::Floor($availRightH / 2.0)
        $y1T = $top + $h0
        $y1B = $y1T + $gap

        $rects = @(
            (New-LayoutRect -SlotIndex 0 -SlotLabel '主格' -Left $left -Top $top  -Right $x1L   -Bottom $bottom -IsHidden $false),
            (New-LayoutRect -SlotIndex 1 -SlotLabel '右上' -Left $x1R  -Top $top  -Right $right -Bottom $y1T    -IsHidden $false),
            (New-LayoutRect -SlotIndex 2 -SlotLabel '右下' -Left $x1R  -Top $y1B  -Right $right -Bottom $bottom -IsHidden $false),
            (New-LayoutRect -SlotIndex 3 -SlotLabel '替补' -Left $left -Top $top  -Right $left  -Bottom $top    -IsHidden $true)
        )
    }

    $targetTotal = [Math]::Max(4, $TotalSlots)
    if ($targetTotal -gt $rects.Count) {
        $capExtra = Get-ModeCapacity -Mode $Mode
        for ($ei = $rects.Count; $ei -lt $targetTotal; $ei++) {
            $rects += (New-LayoutRect -SlotIndex $ei -SlotLabel ('替补' + ($ei - $capExtra + 1)) -Left $left -Top $top -Right $left -Bottom $top -IsHidden $true)
        }
    }
    return $rects
}

function Resolve-ZeroOverlapLayoutRects {
    param(
        [Parameter(Mandatory = $true)] $WorkArea,
        [ValidateSet('Grid2x2', 'Quad2x2', 'Focus1Plus2', 'Split1x2', 'Triple1Plus2', 'Triple1x3')]
        [string]$Mode = 'Grid2x2',
        [double]$PrimaryRatio = 0.58,
        [double]$GridSplitX = 0.50,
        [double]$GridSplitY = 0.50,
        [int]$TopBarHeight = 0,
        [AllowNull()][array]$MinSizes = @(),
        [int]$PaneGapPx = 0,
        [int]$StagePaddingPx = 0
    )

    $baseRects = @(Get-WorkbenchLayoutRects -WorkArea $WorkArea -Mode $Mode -PrimaryRatio $PrimaryRatio -GridSplitX $GridSplitX -GridSplitY $GridSplitY -TopBarHeight $TopBarHeight -PaneGapPx $PaneGapPx -StagePaddingPx $StagePaddingPx)
    if ($baseRects.Count -lt 4) {
        return [PSCustomObject]@{
            Rects               = @()
            FeasibleZeroOverlap = $false
            ConflictMessage     = 'Invalid base layout rects'
        }
    }
    $pad = [Math]::Max(0, $StagePaddingPx)
    $gap = [Math]::Max(0, $PaneGapPx)
    $left = [int]$WorkArea.Left + $pad
    $top = [int]$WorkArea.Top + [Math]::Max(0, $TopBarHeight) + $pad
    $right = [int]$WorkArea.Right - $pad
    $bottom = [int]$WorkArea.Bottom - $pad
    $totalW = $right - $left
    $totalH = $bottom - $top

    $minArr = @(if ($null -ne $MinSizes) { $MinSizes })
    $mw = @(0, 0, 0, 0)
    $mh = @(0, 0, 0, 0)
    for ($i = 0; $i -lt [Math]::Min(4, $minArr.Count); $i++) {
        if ($null -ne $minArr[$i]) {
            $mw[$i] = [Math]::Max(0, [int]$minArr[$i].MinWidth)
            $mh[$i] = [Math]::Max(0, [int]$minArr[$i].MinHeight)
        }
    }

    if ($Mode -eq 'Split1x2') {
        $reqL = $mw[0]
        $reqR = $mw[1]
        $availW12 = [Math]::Max(2, $totalW - $gap)
        $midX = $baseRects[0].Right
        $wFeasible = ($reqL + $reqR) -le $availW12
        $hFeasible = ([Math]::Max($mh[0], $mh[1]) -le $totalH)
        if ($wFeasible) {
            if (($midX - $left) -lt $reqL) { $midX = $left + $reqL }
            if (($right - ($midX + $gap)) -lt $reqR) { $midX = $right - $gap - $reqR }
        } else {
            $midX = [Math]::Max(($left + 200), [Math]::Min(($right - $gap - 200), $midX))
        }
        $resolved12 = @(
            (New-LayoutRect -SlotIndex 0 -SlotLabel '左窗'  -Left $left          -Top $top -Right $midX  -Bottom $bottom -IsHidden $false),
            (New-LayoutRect -SlotIndex 1 -SlotLabel '右窗'  -Left ($midX + $gap) -Top $top -Right $right -Bottom $bottom -IsHidden $false),
            (New-LayoutRect -SlotIndex 2 -SlotLabel '隐藏1' -Left $left          -Top $top -Right $left  -Bottom $top    -IsHidden $true),
            (New-LayoutRect -SlotIndex 3 -SlotLabel '隐藏2' -Left $left          -Top $top -Right $left  -Bottom $top    -IsHidden $true)
        )
        $reason12 = @()
        if (-not $wFeasible) { $reason12 += "左右最小宽和($($reqL + $reqR)px) > 可用宽(${availW12}px)" }
        if (-not $hFeasible) { $reason12 += "双开最小高($([Math]::Max($mh[0], $mh[1]))px) > 可用高(${totalH}px)" }
        return [PSCustomObject]@{
            Rects               = $resolved12
            FeasibleZeroOverlap = ($wFeasible -and $hFeasible)
            ConflictMessage     = ($reason12 -join '；')
        }
    }

    if ($Mode -eq 'Triple1Plus2') {
        # 1+2 三格：左半屏全高主窗 + 右半屏上下两个副窗（沿用同一套边距/间隙/顶栏避让）
        # 契约：与其它布局一致返回 @{ Rects; FeasibleZeroOverlap; ConflictMessage }，绝不返回裸数组。
        $availW = [Math]::Max(2, $totalW - $gap)
        $availH = [Math]::Max(2, $totalH - $gap)
        $leftW = [int][Math]::Floor($availW / 2.0)
        $topH = [int][Math]::Floor($availH / 2.0)
        $xL = $left + $leftW
        $xR = $xL + $gap
        $yT = $top + $topH
        $yB = $yT + $gap
        $resolved13 = @(
            (New-LayoutRect -SlotIndex 0 -SlotLabel '主窗'   -Left $left -Top $top -Right $xL     -Bottom $bottom),
            (New-LayoutRect -SlotIndex 1 -SlotLabel '右上'   -Left $xR   -Top $top -Right $right  -Bottom $yT),
            (New-LayoutRect -SlotIndex 2 -SlotLabel '右下'   -Left $xR   -Top $yB  -Right $right  -Bottom $bottom),
            (New-LayoutRect -SlotIndex 3 -SlotLabel '隐藏'   -Left $left -Top $top -Right $left   -Bottom $top -IsHidden $true)
        )
        # 严格保留对称基准矩形，只做「逐格是否放得下」的如实上报（不挪分割线、不压扁其它格）
        $reason13 = @()
        $cellsFeasible13 = $true
        for ($ci = 0; $ci -lt 3; $ci++) {
            $cw = [int]$resolved13[$ci].Width
            $ch = [int]$resolved13[$ci].Height
            if ($mw[$ci] -gt $cw -or $mh[$ci] -gt $ch) {
                $cellsFeasible13 = $false
                $reason13 += ("槽位{0} 最小尺寸 {1}x{2} 超出该格 {3}x{4}" -f $ci, $mw[$ci], $mh[$ci], $cw, $ch)
            }
        }
        return [PSCustomObject]@{
            Rects               = $resolved13
            FeasibleZeroOverlap = $cellsFeasible13
            ConflictMessage     = ($reason13 -join '；')
        }
    }

    if ($Mode -eq 'Triple1x3') {
        # 1×3 三竖列：横向三等分，两处间隙（偶数像素余数并入末列，保证右边界贴齐工作区）
        # 契约同上：返回对象而不是裸数组。
        $availW = [Math]::Max(3, $totalW - 2 * $gap)
        $colW = [int][Math]::Floor($availW / 3.0)
        $x1 = $left + $colW
        $x2 = $x1 + $gap
        $x3 = $x2 + $colW
        $x4 = $x3 + $gap
        $resolvedCols = @(
            (New-LayoutRect -SlotIndex 0 -SlotLabel '左列' -Left $left -Top $top -Right $x1 -Bottom $bottom),
            (New-LayoutRect -SlotIndex 1 -SlotLabel '中列' -Left $x2   -Top $top -Right $x3 -Bottom $bottom),
            (New-LayoutRect -SlotIndex 2 -SlotLabel '右列' -Left $x4   -Top $top -Right $right -Bottom $bottom),
            (New-LayoutRect -SlotIndex 3 -SlotLabel '隐藏' -Left $left -Top $top -Right $left -Bottom $top -IsHidden $true)
        )
        $reasonCols = @()
        $cellsFeasibleCols = $true
        for ($ci = 0; $ci -lt 3; $ci++) {
            $cw = [int]$resolvedCols[$ci].Width
            $ch = [int]$resolvedCols[$ci].Height
            if ($mw[$ci] -gt $cw -or $mh[$ci] -gt $ch) {
                $cellsFeasibleCols = $false
                $reasonCols += ("槽位{0} 最小尺寸 {1}x{2} 超出该列 {3}x{4}" -f $ci, $mw[$ci], $mh[$ci], $cw, $ch)
            }
        }
        return [PSCustomObject]@{
            Rects               = $resolvedCols
            FeasibleZeroOverlap = $cellsFeasibleCols
            ConflictMessage     = ($reasonCols -join '；')
        }
    }

    if ($Mode -eq 'Grid2x2' -or $Mode -eq 'Quad2x2') {
        $reqLeftW  = [Math]::Max($mw[0], $mw[2])
        $reqRightW = [Math]::Max($mw[1], $mw[3])
        $reqTopH   = [Math]::Max($mh[0], $mh[1])
        $reqBotH   = [Math]::Max($mh[2], $mh[3])

        $availW22 = [Math]::Max(2, $totalW - $gap)
        $availH22 = [Math]::Max(2, $totalH - $gap)

        $wFeasible = ($reqLeftW + $reqRightW) -le $availW22
        $hFeasible = ($reqTopH + $reqBotH) -le $availH22

        # 严格对称：2×2 的十字分割线绝不为单个窗口的 MinSize 移动。
        # 单窗放不下时只上报冲突，由调用方把该窗「贴住自己的格子」并记录真实最小尺寸，
        # 绝不反向压扁其它格子、也绝不越过中线。
        $resolved = @(
            (New-LayoutRect -SlotIndex 0 -SlotLabel '左上' -Left $left -Top $top -Right $baseRects[0].Right -Bottom $baseRects[0].Bottom),
            (New-LayoutRect -SlotIndex 1 -SlotLabel '右上' -Left $baseRects[1].Left -Top $top -Right $right -Bottom $baseRects[1].Bottom),
            (New-LayoutRect -SlotIndex 2 -SlotLabel '左下' -Left $left -Top $baseRects[2].Top -Right $baseRects[2].Right -Bottom $bottom),
            (New-LayoutRect -SlotIndex 3 -SlotLabel '右下' -Left $baseRects[3].Left -Top $baseRects[3].Top -Right $right -Bottom $bottom)
        )

        # 逐格可行性：总尺寸够 ≠ 每格够。某窗最小尺寸超出自己那一格就如实上报不可行。
        $reason = @()
        $cellsFeasible = $true
        for ($ci = 0; $ci -lt 4; $ci++) {
            $cw = [int]$resolved[$ci].Width
            $ch = [int]$resolved[$ci].Height
            if ($mw[$ci] -gt $cw -or $mh[$ci] -gt $ch) {
                $cellsFeasible = $false
                $reason += ("槽位{0} 最小尺寸 {1}x{2} 超出该格 {3}x{4}" -f $ci, $mw[$ci], $mh[$ci], $cw, $ch)
            }
        }
        if (-not $wFeasible) {
            $reason += ("左右列需求宽({0}px+{1}px) > 可用宽({2}px)" -f $reqLeftW, $reqRightW, $availW22)
        }
        if (-not $hFeasible) {
            $reason += ("上下行需求高({0}px+{1}px) > 可用高({2}px)" -f $reqTopH, $reqBotH, $availH22)
        }
        return [PSCustomObject]@{
            Rects               = $resolved
            FeasibleZeroOverlap = $cellsFeasible
            ConflictMessage     = ($reason -join '；')
        }
    }

    # Focus1Plus2: left primary [0], right column stacked [1, 2], slot [3] hidden standby
    $reqLeftW = $mw[0]
    $reqRightW = [Math]::Max($mw[1], $mw[2])
    $availW12F = [Math]::Max(2, $totalW - $gap)
    $availRightH12 = [Math]::Max(2, $totalH - $gap)
    $splitX = $baseRects[0].Right
    $wFeasible = ($reqLeftW + $reqRightW) -le $availW12F
    if ($wFeasible) {
        if (($splitX - $left) -lt $reqLeftW)  { $splitX = $left + $reqLeftW }
        if (($right - ($splitX + $gap)) -lt $reqRightW) { $splitX = $right - $gap - $reqRightW }
    }

    $minRightH = @(
        [Math]::Max(160, $mh[1]),
        [Math]::Max(160, $mh[2])
    )
    $sumRightMinH = $minRightH[0] + $minRightH[1]
    $hFeasible = ($mh[0] -le $totalH) -and ($sumRightMinH -le $availRightH12)

    if ($hFeasible) {
        $heights = @($baseRects[1].Height, $baseRects[2].Height)
        $surplus = $availRightH12 - $sumRightMinH
        $eachExtra = [int][Math]::Floor($surplus / 2.0)
        $rem = $surplus - ($eachExtra * 2)
        $heights[0] = $minRightH[0] + $eachExtra
        $heights[1] = $minRightH[1] + $eachExtra + $rem
    } else {
        $heights = @($baseRects[1].Height, $baseRects[2].Height)
    }

    $y1 = $top + $heights[0]
    $resolved12F = @(
        (New-LayoutRect -SlotIndex 0 -SlotLabel '主格' -Left $left            -Top $top         -Right $splitX -Bottom $bottom -IsHidden $false),
        (New-LayoutRect -SlotIndex 1 -SlotLabel '右上' -Left ($splitX + $gap) -Top $top         -Right $right  -Bottom $y1     -IsHidden $false),
        (New-LayoutRect -SlotIndex 2 -SlotLabel '右下' -Left ($splitX + $gap) -Top ($y1 + $gap) -Right $right  -Bottom $bottom -IsHidden $false),
        (New-LayoutRect -SlotIndex 3 -SlotLabel '替补' -Left $left            -Top $top         -Right $left   -Bottom $top    -IsHidden $true)
    )
    $reason12F = @()
    if (-not $wFeasible) { $reason12F += "主副最小宽和($($reqLeftW + $reqRightW)px) > 可用宽(${availW12F}px)" }
    if (-not $hFeasible) { $reason12F += "右侧2窗最小高之和($($mh[1]+$mh[2])px) > 可用高(${availRightH12}px)" }
    return [PSCustomObject]@{
        Rects               = $resolved12F
        FeasibleZeroOverlap = ($wFeasible -and $hFeasible)
        ConflictMessage     = ($reason12F -join '；')
    }
}

function Test-LayoutZeroOverlap {
    param(
        [AllowNull()][array]$Rects,
        [Parameter(Mandatory = $true)] $WorkArea,
        [int]$TopBarHeight = 0
    )
    if ($null -eq $Rects -or @($Rects).Count -eq 0) {
        return [PSCustomObject]@{
            ZeroOverlap    = $false
            MaxOverlapArea = [long]0
            OutOfBounds    = $false
            Violations     = @('EmptyRects')
        }
    }
    $minTop = [int]$WorkArea.Top + [Math]::Max(0, $TopBarHeight)
    $maxOverlap = [long]0
    $outOfBounds = $false
    $violations = @()

    $visible = @($Rects | Where-Object { -not ($_.PSObject.Properties['IsHidden'] -and [bool]$_.IsHidden) })
    foreach ($r in $visible) {
        if ($r.Left -lt $WorkArea.Left -or $r.Top -lt $minTop -or $r.Right -gt $WorkArea.Right -or $r.Bottom -gt $WorkArea.Bottom) {
            $outOfBounds = $true
            $violations += "OutOfBounds: ($($r.Left),$($r.Top),$($r.Right),$($r.Bottom))"
        }
    }
    for ($i = 0; $i -lt $visible.Count; $i++) {
        for ($j = $i + 1; $j -lt $visible.Count; $j++) {
            $a = $visible[$i]; $b = $visible[$j]
            $ow = [Math]::Max(0, [Math]::Min($a.Right, $b.Right) - [Math]::Max($a.Left, $b.Left))
            $oh = [Math]::Max(0, [Math]::Min($a.Bottom, $b.Bottom) - [Math]::Max($a.Top, $b.Top))
            $area = [long]$ow * $oh
            if ($area -gt $maxOverlap) { $maxOverlap = $area }
            if ($area -gt 0) { $violations += "Overlap($i,$j)=$area" }
        }
    }
    return [PSCustomObject]@{
        ZeroOverlap    = ($maxOverlap -eq 0 -and -not $outOfBounds)
        MaxOverlapArea = $maxOverlap
        OutOfBounds    = $outOfBounds
        Violations     = $violations
    }
}

function Resolve-WindowMoveAction {
    param(
        [Parameter(Mandatory = $true)] [string]$Mode,
        [int]$ZoomedSlot = -1,
        [int]$SourceSlot = -1,
        [AllowNull()][array]$SlotRects = @(),
        [string]$DragLockPolicy = 'Focus1Plus2Only',
        [Parameter(Mandatory = $true)] $Point
    )

    if ($SourceSlot -lt 0) {
        return [PSCustomObject]@{ Action = 'Ignore'; SourceSlot = $SourceSlot; TargetSlot = -1 }
    }

    # 拖动策略：Focus1Plus2Only / LockAll / FreeAll（与 ConfigManager.Resolve-DragLockState 保持一致）
    $policy = if ([string]::IsNullOrWhiteSpace($DragLockPolicy)) { 'Focus1Plus2Only' } else { $DragLockPolicy.Trim() }
    $swapAllowed = $false
    if ($ZoomedSlot -lt 0) {
        switch ($policy) {
            'LockAll' { $swapAllowed = $false }
            'FreeAll' { $swapAllowed = $true }
            default { $swapAllowed = ($Mode -eq 'Focus1Plus2') }
        }
    }
    if (-not $swapAllowed) {
        return [PSCustomObject]@{ Action = 'SnapBack'; SourceSlot = $SourceSlot; TargetSlot = $SourceSlot }
    }

    $px = [int]$Point.X
    $py = [int]$Point.Y
    $rects = @(if ($null -ne $SlotRects) { $SlotRects })
    for ($i = 0; $i -lt $rects.Count; $i++) {
        $r = $rects[$i]
        if ($null -eq $r) { continue }
        if ($r.PSObject.Properties['IsHidden'] -and [bool]$r.IsHidden) { continue }
        if ($px -ge [int]$r.Left -and $px -le [int]$r.Right -and $py -ge [int]$r.Top -and $py -le [int]$r.Bottom) {
            if ($i -ne $SourceSlot) {
                return [PSCustomObject]@{ Action = 'SwapSlots'; SourceSlot = $SourceSlot; TargetSlot = $i }
            }
            return [PSCustomObject]@{ Action = 'SnapBack'; SourceSlot = $SourceSlot; TargetSlot = $SourceSlot }
        }
    }

    return [PSCustomObject]@{ Action = 'SnapBack'; SourceSlot = $SourceSlot; TargetSlot = $SourceSlot }
}
