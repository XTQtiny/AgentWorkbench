#requires -Version 5.1
Set-StrictMode -Version Latest

<#
  StartupGuard —— 启动护航期（Startup Settle Window）

  真机问题：Agent工作台启动时晚几秒建窗的 Electron 应用（Antigravity / WorkBuddy）会直接
  浮在屏幕中央压住主窗，顶栏却显示离线，必须手动点一次「归位」。
  根因：Resolve-SlotHealth 对「模式隐藏槽位」（5:5 的 2/3、1大2 的 3）显式 `continue`
  拒绝认领，而启动期的迟到窗口恰好落在这些槽位上；同时 HealthTimer 2.5s 的节拍对启动
  抢窗来说太慢。

  本模块只做两件事（纯逻辑 + 可注入，便于单测）：
    1) 护航期状态：Start / Test / Stop（把 HealthTimer 在 12000ms 内提速到 600ms，到期回 2500ms）；
    2) 护航巡检计划与落地：Resolve-StartupSettlePlan 计算「迟到窗口 -> 槽位」认领计划，
       Invoke-StartupSettleApply 按模式落地（可见槽位立即对齐、隐藏槽位立即最小化并计入
       ModeHiddenHwnds），绝不与既有 Resolve-SlotHealth 抢同一职责。

  对外函数：
    Get-StartupSettleDurationMs / Get-StartupSettleIntervalMs / Get-HealthPollIntervalMs
    Get-ModeHiddenSlotIndexes / Test-SlotModeHidden
    Start-StartupSettle / Test-StartupSettleActive / Stop-StartupSettle
    Resolve-StartupSettlePlan / Invoke-StartupSettleApply
#>

if (-not (Get-Command Get-ActiveSlotOrder -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'ConfigManager.ps1')
}
if (-not (Get-Command Select-ToolWindow -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'WindowMatcher.ps1')
}

function Get-StartupSettleDurationMs {
    <#
      护航期上限：默认 45 秒（覆盖 DSH 偶发 25~35s 慢启动）；配置项 StartupSettleMs 可在 5s~120s 间覆盖。
      只要全部应显槽位提前就绪，护航期会立即提前结束并切回 2500ms 常规巡检，不产生额外开销。
    #>
    param([AllowNull()] $Config = $null)
    if ($null -ne $Config -and $Config.PSObject.Properties['StartupSettleMs']) {
        $ms = 0
        try { $ms = [int]$Config.StartupSettleMs } catch { $ms = 0 }
        if ($ms -ge 5000 -and $ms -le 120000) { return $ms }
    }
    return 45000
}

function Get-StartupSettleIntervalMs {
    <# 护航期高频巡检间隔：600ms。 #>
    return 600
}

function Get-HealthPollIntervalMs {
    <# 常规巡检间隔：2500ms（护航期结束后恢复）。 #>
    return 2500
}

function Get-ModeHiddenSlotIndexes {
    <# 当前布局模式下「应当收起来」的槽位索引：5:5 -> 2,3；1大2 -> 3；2×2 -> 空。 #>
    param([AllowNull()][string]$Mode = 'Grid2x2')
    $m = if ([string]::IsNullOrWhiteSpace($Mode)) { 'Grid2x2' } else { $Mode.Trim() }
    if ($m -eq 'Quad2x2') { $m = 'Grid2x2' }
    # 容量推导：超出当前布局容量的位置一律收起（1×2->2,3；1+2 / 1×3 / 1大2 -> 3；2×2 / 1大3 -> 无）
    $cap = 4
    switch ($m) {
        'Split1x2' { $cap = 2 }
        'Triple1Plus2' { $cap = 3 }
        'Triple1x3' { $cap = 3 }
        'Focus1Plus2' { $cap = 3 }
        default { $cap = 4 }
    }
    $hidden = @()
    for ($i = $cap; $i -lt 4; $i++) { $hidden += $i }
    return @($hidden)
}

function Test-SlotModeHidden {
    param(
        [AllowNull()][string]$Mode = 'Grid2x2',
        [int]$SlotIndex = -1
    )
    if ($SlotIndex -lt 0 -or $SlotIndex -gt 3) { return $false }
    return (@(Get-ModeHiddenSlotIndexes -Mode $Mode) -contains $SlotIndex)
}

function Start-StartupSettle {
    <#
      进入护航期：记录截止 UtcTicks，并把 HealthTimer 提速到 600ms。
      幂等：重复调用只会刷新截止时间与间隔，不会叠加计时器。
    #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [int]$DurationMs = 0,
        [int]$IntervalMs = 0,
        [scriptblock]$Log = $null
    )
    if ($null -eq $State) { return $false }
    $duration = if ($DurationMs -gt 0) { $DurationMs } else { Get-StartupSettleDurationMs }
    $interval = if ($IntervalMs -gt 0) { $IntervalMs } else { Get-StartupSettleIntervalMs }
    $now = [DateTime]::UtcNow
    $State.StartupSettleUntilTicks = $now.AddMilliseconds($duration).Ticks
    $State.StartupSettleArmed = $true
    if ($null -ne $State.HealthTimer) {
        try { $State.HealthTimer.Interval = [TimeSpan]::FromMilliseconds($interval) } catch { }
    }
    if ($null -ne $Log) { & $Log ("[StartupSettle] armed duration={0}ms interval={1}ms" -f $duration, $interval) }
    return $true
}

function Test-StartupSettleActive {
    param(
        [Parameter(Mandatory = $true)] $State,
        [datetime]$NowUtc = ([DateTime]::UtcNow)
    )
    if ($null -eq $State) { return $false }
    $until = [long]0
    if ($null -ne $State.StartupSettleUntilTicks) { $until = [long]$State.StartupSettleUntilTicks }
    if ($until -le 0) { return $false }
    return ($NowUtc.Ticks -lt $until)
}

function Stop-StartupSettle {
    <# 退出护航期：清空截止时间并把 HealthTimer 恢复为 2500ms（reason 便于区分到期/提前结束）。 #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [scriptblock]$Log = $null,
        [string]$Reason = 'expired'
    )
    if ($null -eq $State) { return $false }
    $wasActive = ([long]$State.StartupSettleUntilTicks -gt 0)
    $State.StartupSettleUntilTicks = [long]0
    $normal = Get-HealthPollIntervalMs
    if ($null -ne $State.HealthTimer) {
        try { $State.HealthTimer.Interval = [TimeSpan]::FromMilliseconds($normal) } catch { }
    }
    $reasonText = if ([string]::IsNullOrWhiteSpace($Reason)) { 'expired' } else { $Reason.Trim() }
    if ($wasActive -and $null -ne $Log) {
        & $Log ("[StartupSettle] done -> interval={0}ms reason={1}" -f $normal, $reasonText)
    }
    return $wasActive
}

function Test-StartupSettleSettled {
    <#
      全就位判定（护航期提前退出的唯一依据）：
        可见槽位：已绑定 + 在线 + 健康（可见/未最小化/未挂起/尺寸足）+ （底板存在时）在底板之上；
        隐藏槽位：已绑定 + 在线 + （已最小化 或 已计入 ModeHiddenHwnds）。
      返回 @{ Settled; Missing }
    #>
    param(
        [AllowNull()] $Config = $null,
        [AllowNull()][array]$SlotOffline = @(),
        [AllowNull()][array]$SlotHwnds = @(),
        [AllowNull()][array]$ModeHiddenHwnds = @(),
        [IntPtr]$BackdropHwnd = [IntPtr]::Zero
    )
    $missing = @()
    if ($null -eq $Config) { return [PSCustomObject]@{ Settled = $false; Missing = @(0, 1, 2, 3) } }
    $order = @()
    try { $order = @(Get-ActiveSlotOrder -Config $Config) } catch { $order = @() }
    if ($order.Count -eq 0) { return [PSCustomObject]@{ Settled = $false; Missing = @(0, 1, 2, 3) } }

    $offArr = @(if ($null -ne $SlotOffline) { $SlotOffline } else { @() })
    $hwArr = @(if ($null -ne $SlotHwnds) { $SlotHwnds } else { @() })
    $hiddenArr = @(if ($null -ne $ModeHiddenHwnds) { $ModeHiddenHwnds } else { @() })
    $limit = [Math]::Min(4, $order.Count)

    for ($i = 0; $i -lt $limit; $i++) {
        $h = [IntPtr]::Zero
        if ($i -lt $hwArr.Count) { $h = [IntPtr]$hwArr[$i] }
        $offline = $false
        if ($i -lt $offArr.Count) { $offline = [bool]$offArr[$i] }
        if ($h -eq [IntPtr]::Zero -or $offline) { $missing += $i; continue }
        $alive = $false
        try { $alive = [bool][Workbench.Native.Win32Api]::IsWindow($h) } catch { $alive = $false }
        if (-not $alive) { $missing += $i; continue }

        $isHidden = Test-SlotModeHidden -Mode ([string]$Config.Mode) -SlotIndex $i
        if ($isHidden) {
            $iconic = $false
            try { $iconic = [bool][Workbench.Native.Win32Api]::IsIconic($h) } catch { $iconic = $false }
            if (-not ($iconic -or ($hiddenArr -contains $h))) { $missing += $i }
            continue
        }

        $healthy = $false
        try { $healthy = [bool][Workbench.Native.Win32Api]::IsWindowHealthyPresent($h) } catch { $healthy = $false }
        if (-not $healthy) { $missing += $i; continue }
        if ($BackdropHwnd -ne [IntPtr]::Zero) {
            $above = $false
            try { $above = [bool][Workbench.Native.Win32Api]::IsWindowAbove($h, $BackdropHwnd) } catch { $above = $true }
            if (-not $above) { $missing += $i }
        }
    }

    return [PSCustomObject]@{
        Settled = ($missing.Count -eq 0)
        Missing = @($missing)
    }
}

function Resolve-StartupSettlePlan {
    <#
      计算护航期的认领计划（不落地、不碰窗口，纯逻辑可单测）：
        - 可见槽位：窗口存在且健康（IsWindowHealthyPresent）-> VisibleClaims（立即对齐）；
          窗口存活但处于最小化（IsIconic）-> 同样认领，并标 NeedRestore=$true（先复原再对齐）；
        - 隐藏槽位：窗口存在（可见未 Cloak）-> HiddenClaims（立即最小化，NeedHide 表示是否还需最小化）
      已绑定且健康的槽位一律跳过，避免与常规 Resolve-SlotHealth 抢职责或反复搬窗。
    #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [AllowNull()][array]$Windows = @(),
        [AllowNull()][array]$SlotOffline = @(),
        [AllowNull()][array]$SlotHwnds = @(),
        [AllowNull()][array]$ModeHiddenHwnds = @()
    )

    $visibleClaims = @()
    $hiddenClaims = @()
    if ($null -eq $Config) {
        return [PSCustomObject]@{ VisibleClaims = @(); HiddenClaims = @(); Mode = '' }
    }

    $order = @()
    try { $order = @(Get-ActiveSlotOrder -Config $Config) } catch { $order = @() }
    if ($order.Count -eq 0) {
        return [PSCustomObject]@{ VisibleClaims = @(); HiddenClaims = @(); Mode = [string]$Config.Mode }
    }

    $wins = @(if ($null -ne $Windows) { $Windows } else { @() })
    $offArr = @(if ($null -ne $SlotOffline) { $SlotOffline } else { @() })
    $hwArr = @(if ($null -ne $SlotHwnds) { $SlotHwnds } else { @() })
    $hiddenArr = @(if ($null -ne $ModeHiddenHwnds) { $ModeHiddenHwnds } else { @() })
    $mode = [string]$Config.Mode
    $limit = [Math]::Min(4, $order.Count)

    for ($i = 0; $i -lt $limit; $i++) {
        $tid = [string]$order[$i]
        if ([string]::IsNullOrWhiteSpace($tid)) { continue }
        if (-not $Config.Tools.PSObject.Properties[$tid]) { continue }
        $tool = $Config.Tools.$tid
        $h = [IntPtr]::Zero
        if ($i -lt $hwArr.Count) { $h = [IntPtr]$hwArr[$i] }
        $isOffline = $false
        if ($i -lt $offArr.Count) { $isOffline = [bool]$offArr[$i] }
        $isHiddenSlot = Test-SlotModeHidden -Mode $mode -SlotIndex $i

        if ($isHiddenSlot) {
            # 已绑定：只要能看见（含已最小化）就算健康，不重复搬动/隐藏
            if ($h -ne [IntPtr]::Zero) {
                $alive = $false
                try { $alive = [Workbench.Native.Win32Api]::IsWindowVisibleAndUncloaked($h) } catch { $alive = $false }
                if ($alive) { continue }
            }
        } else {
            # 可见槽位已绑定：健康 -> 在线，跳过；仍存活但最小化 -> 就地认领并标 NeedRestore
            if ($h -ne [IntPtr]::Zero) {
                $healthy = $false
                try { $healthy = [Workbench.Native.Win32Api]::IsWindowHealthyPresent($h) } catch { $healthy = $false }
                if ($healthy) { continue }
                $alive = $false
                try { $alive = [Workbench.Native.Win32Api]::IsWindowVisibleAndUncloaked($h) } catch { $alive = $false }
                if ($alive) {
                    $iconic = $false
                    try { $iconic = [Workbench.Native.Win32Api]::IsIconic($h) } catch { $iconic = $false }
                    $visibleClaims += [PSCustomObject]@{
                        SlotIndex   = $i
                        ToolId      = $tid
                        Hwnd        = $h
                        NeedHide    = $false
                        NeedRestore = $iconic
                        Offline     = $isOffline
                    }
                    continue
                }
            }
        }

        $found = $null
        try { $found = Select-ToolWindow -ToolId $tid -ToolConfig $tool -Windows $wins } catch { $found = $null }
        if ($null -eq $found -or $null -eq $found.Hwnd) { continue }
        $fh = [IntPtr]$found.Hwnd
        if ($fh -eq [IntPtr]::Zero) { continue }
        $fhAlive = $false
        try { $fhAlive = [Workbench.Native.Win32Api]::IsWindowVisibleAndUncloaked($fh) } catch { $fhAlive = $false }
        if (-not $fhAlive) { continue }

        if ($isHiddenSlot) {
            $needHide = $true
            if ($hiddenArr -contains $fh) { $needHide = $false }
            $iconic = $false
            try { $iconic = [Workbench.Native.Win32Api]::IsIconic($fh) } catch { $iconic = $false }
            if ($iconic) { $needHide = $false }
            $hiddenClaims += [PSCustomObject]@{
                SlotIndex   = $i
                ToolId      = $tid
                Hwnd        = $fh
                NeedHide    = $needHide
                NeedRestore = $false
                Offline     = $isOffline
            }
        } else {
            $fhHealthy = $false
            try { $fhHealthy = [Workbench.Native.Win32Api]::IsWindowHealthyPresent($fh) } catch { $fhHealthy = $false }
            $fhIconic = $false
            try { $fhIconic = [Workbench.Native.Win32Api]::IsIconic($fh) } catch { $fhIconic = $false }
            # 健康窗口直接认领；最小化窗口也要认领（先复原再对齐，否则会把窗口搬到屏幕外）
            if (-not $fhHealthy -and -not $fhIconic) { continue }
            $visibleClaims += [PSCustomObject]@{
                SlotIndex   = $i
                ToolId      = $tid
                Hwnd        = $fh
                NeedHide    = $false
                NeedRestore = $fhIconic
                Offline     = $isOffline
            }
        }
    }

    return [PSCustomObject]@{
        VisibleClaims = @($visibleClaims)
        HiddenClaims  = @($hiddenClaims)
        Mode          = $mode
    }
}

function Invoke-StartupSettleApply {
    <#
      落地认领计划（会调用 Win32 隐藏/最小化，但绝不发送消息循环或等待 UI）：
        1) 隐藏槽位先隐藏再绑定：Hide-WindowsVerified（不可用时回退 ForceMinimize+校验），
           只有真正进入最小化的窗口才计入 ModeHiddenHwnds；
        2) 可见槽位只更新绑定与在线标记，对齐由调用方用 Invoke-SingleSlotAlign 完成。
      返回 ChangedCount / VisibleApplied / HiddenApplied / HiddenFailed 供调用方决定是否刷新顶栏。
    #>
    param(
        [Parameter(Mandatory = $true)] $Plan,
        [Parameter(Mandatory = $true)] $State,
        [scriptblock]$Log = $null,
        [int]$HideAttempts = 2,
        [int]$HideWaitMs = 80
    )

    $visibleApplied = @()
    $hiddenApplied = @()
    $hiddenFailed = @()
    $changed = 0
    if ($null -eq $Plan -or $null -eq $State) {
        return [PSCustomObject]@{ ChangedCount = 0; VisibleApplied = @(); HiddenApplied = @(); HiddenFailed = @() }
    }

    # ── 隐藏槽位优先处理：绝不让迟到窗口继续压在可见窗口上 ──
    $needHideClaims = @($Plan.HiddenClaims | Where-Object { [bool]$_.NeedHide })
    $hideResults = @()
    if ($needHideClaims.Count -gt 0) {
        $hwndArr = [IntPtr[]]@($needHideClaims | ForEach-Object { [IntPtr]$_.Hwnd })
        $hider = Get-Command -Name 'Hide-WindowsVerified' -ErrorAction SilentlyContinue
        if ($null -ne $hider) {
            $hideResults = @(Hide-WindowsVerified -Hwnds $hwndArr -Attempts $HideAttempts -WaitMs $HideWaitMs -LogPath '')
        } else {
            foreach ($hh in $hwndArr) {
                $ok = $false
                try { [void][Workbench.Native.Win32Api]::ForceMinimize($hh) } catch { }
                try { $ok = [bool][Workbench.Native.Win32Api]::IsIconic($hh) } catch { $ok = $false }
                $hideResults += [PSCustomObject]@{ Hwnd = $hh; Hidden = $ok }
            }
        }
    }

    foreach ($claim in @($Plan.HiddenClaims)) {
        $slotIdx = [int]$claim.SlotIndex
        if ($slotIdx -lt 0 -or $slotIdx -gt 3) { continue }
        $hwnd = [IntPtr]$claim.Hwnd
        $hiddenOk = $true
        if ([bool]$claim.NeedHide) {
            $hiddenOk = $false
            foreach ($r in $hideResults) {
                if ($null -eq $r) { continue }
                if ([IntPtr]$r.Hwnd -eq $hwnd -and [bool]$r.Hidden) { $hiddenOk = $true; break }
            }
        }
        if (-not $hiddenOk) {
            $hiddenFailed += $claim
            if ($null -ne $Log) { & $Log ("[StartupSettle] hide FAILED slot={0} tool={1} hwnd={2}" -f $slotIdx, [string]$claim.ToolId, $hwnd) }
            continue
        }
        $curHidden = @(if ($null -ne $State.ModeHiddenHwnds) { $State.ModeHiddenHwnds } else { @() })
        if ($curHidden -notcontains $hwnd) { $State.ModeHiddenHwnds = @($curHidden + $hwnd) }
        if ($slotIdx -lt @($State.SlotHwnds).Count) { $State.SlotHwnds[$slotIdx] = $hwnd }
        if ($slotIdx -lt @($State.SlotOffline).Count) { $State.SlotOffline[$slotIdx] = $false }
        $hiddenApplied += $claim
        $changed++
        if ($null -ne $Log) {
            & $Log ("[StartupSettle] hidden slot={0} tool={1} hwnd={2} minimized=True" -f $slotIdx, [string]$claim.ToolId, $hwnd)
        }
    }

    foreach ($claim in @($Plan.VisibleClaims)) {
        $slotIdx = [int]$claim.SlotIndex
        if ($slotIdx -lt 0 -or $slotIdx -gt 3) { continue }
        $hwnd = [IntPtr]$claim.Hwnd
        if ($slotIdx -lt @($State.SlotHwnds).Count) { $State.SlotHwnds[$slotIdx] = $hwnd }
        if ($slotIdx -lt @($State.SlotOffline).Count) { $State.SlotOffline[$slotIdx] = $false }
        $visibleApplied += $claim
        $changed++
        if ($null -ne $Log) {
            & $Log ("[StartupSettle] claim slot={0} tool={1} hwnd={2} mode=visible" -f $slotIdx, [string]$claim.ToolId, $hwnd)
        }
    }

    return [PSCustomObject]@{
        ChangedCount   = $changed
        VisibleApplied = @($visibleApplied)
        HiddenApplied  = @($hiddenApplied)
        HiddenFailed   = @($hiddenFailed)
    }
}