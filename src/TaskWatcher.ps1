#requires -Version 5.1
Set-StrictMode -Version Latest

<#
  TaskWatcher —— AI 任务完成提示与手机 Webhook 推送（独立模块，纯逻辑可单测）

  设计要点：
    1) 采样只用 [System.Diagnostics.Process]（严禁 WMI/CIM），单次巡检仅一次进程枚举；
    2) 状态机 Idle / Busy / Done 完全由「采样序列 + 时间戳」驱动，可脱离 UI 单测；
    3) Webhook 4 种协议由纯函数 Build-WebhookRequest 构造（Url / ContentType / Body），
       发送走后台 Runspace（BeginInvoke），5s 超时，失败只写日志，绝不抛到 UI 线程。

  对外函数：
    Get-TaskWatcherActiveThresholdPercent   活跃判定阈值（逻辑核占比 %）
    New-TaskWatcherSlotState                单槽位状态对象
    New-TaskWatcherState                    4 槽位状态容器
    Get-TaskWatcherCpuSnapshots             单次进程枚举 -> 每槽位 pid->CPU 毫秒
    Measure-TaskWatcherCpuDelta             两次采样累计 CPU 毫秒增量
    Get-TaskWatcherCpuPercent               增量 -> 逻辑核占比 %
    Test-TaskWatcherActive                  过阈值即 Active
    Update-TaskWatcherState                 防误报状态机（返回完成事件）
    Clear-TaskWatcherUnread                 清除已完成未读绿点
    Get-TaskWatcherMessageText              统一消息文案
    Build-WebhookRequest                    4 协议请求构造（Url/ContentType/Body/Valid）
    Send-WebhookNotificationAsync           异步 POST（后台 Runspace + 5000ms）
    Receive-TaskWatcherWebhook              回收异步任务并写日志
    Invoke-TaskWatcherPatrol                单次巡检：采样 -> 状态机 -> 完成事件
#>

if (-not (Get-Command Resolve-WebhookProvider -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'ConfigManager.ps1')
}

function Get-TaskWatcherActiveThresholdPercent {
    <# 活跃判定阈值：单次采样间隔内 CPU 累计消耗 >= 3.0% 逻辑核占比视为 Active。 #>
    return 3.0
}

function Get-TaskWatcherStartupSilenceSeconds {
    <# 启动静默期：工作台启动后前 15 秒只采快照，不判定 Busy、不触发任何提醒/绿点/推送。 #>
    return 15
}

function Get-TaskWatcherAfkThresholdSeconds {
    <# AFK 阈值：键鼠空闲超过 15 秒即视为「人不在电脑前」，智能策略下照常提醒。 #>
    return 15
}

function New-TaskWatcherSlotState {
    param([AllowNull()][string]$ToolId = '')
    return [PSCustomObject]@{
        ToolId           = [string]$ToolId
        Phase            = 'Idle'
        ActiveStartUtc   = $null
        LastActiveUtc    = $null
        QuietStartUtc    = $null
        BusyDurationSec  = 0
        HasUnreadDone    = $false
        ActiveStreakSec  = 0.0
        QuietStreakSec   = 0.0
        CpuPercent       = 0.0
        CompletionCount  = 0
        SuppressedCount  = 0
        LastDoneUtc      = $null
    }
}

function New-TaskWatcherState {
    param(
        [AllowNull()][string[]]$ToolIds = @('antigravity', 'gemini', 'dsh', 'workbuddy'),
        [int]$SilenceSeconds = 0
    )
    $ids = @('', '', '', '')
    for ($i = 0; $i -lt 4; $i++) {
        if ($null -ne $ToolIds -and $i -lt $ToolIds.Count) { $ids[$i] = [string]$ToolIds[$i] }
    }
    $slots = @()
    for ($i = 0; $i -lt 4; $i++) { $slots += (New-TaskWatcherSlotState -ToolId $ids[$i]) }
    $silence = 0
    if ($SilenceSeconds -gt 0) { $silence = $SilenceSeconds }
    $silenceUntil = $null
    if ($silence -gt 0) { $silenceUntil = [DateTime]::UtcNow.AddSeconds($silence) }
    return [PSCustomObject]@{
        Slots           = $slots
        ToolIds         = $ids
        LastTickUtc     = $null
        CpuSnapshots    = @{}
        PendingWebhook  = @()
        SilenceSeconds  = $silence
        SilenceUntilUtc = $silenceUntil
        SilenceLogged   = $false
        LastAnchorSignature = ''
        LastInactiveSignature = ''
    }
}

function Sync-TaskWatcherSlotIds {
    <# 布局/槽位顺序变化时，把 ToolIds 同步进槽位对象（不重置运行中的状态机）。 #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [AllowNull()][string[]]$ToolIds = @()
    )
    if ($null -eq $State) { return $false }
    $newIds = @('', '', '', '')
    for ($i = 0; $i -lt 4; $i++) {
        if ($null -ne $ToolIds -and $i -lt $ToolIds.Count) { $newIds[$i] = [string]$ToolIds[$i] }
    }
    $oldIds = @('', '', '', '')
    for ($i = 0; $i -lt 4; $i++) { $oldIds[$i] = [string]$State.Slots[$i].ToolId }
    $changed = $false
    for ($i = 0; $i -lt 4; $i++) { if ($oldIds[$i] -ne $newIds[$i]) { $changed = $true; break } }
    if (-not $changed) { return $false }

    # 换位/切布局：按 ToolId 把「状态对象」搬到新位置，而不是只改标签。
    # 只改标签会让 A 的 Busy 计数落在 B 身上 —— 表现为「点了别的窗口，报的却是它的完成」。
    $byId = @{}
    for ($i = 0; $i -lt 4; $i++) {
        $oid = $oldIds[$i]
        if ([string]::IsNullOrWhiteSpace($oid)) { continue }
        if (-not $byId.ContainsKey($oid)) { $byId[$oid] = $State.Slots[$i] }
    }
    $newSlots = @()
    for ($i = 0; $i -lt 4; $i++) {
        $nid = $newIds[$i]
        if (-not [string]::IsNullOrWhiteSpace($nid) -and $byId.ContainsKey($nid)) {
            $moved = $byId[$nid]
            $moved.ToolId = $nid
            $newSlots += $moved
        } else {
            $newSlots += (New-TaskWatcherSlotState -ToolId $nid)
        }
    }

    # CPU 快照同样按 pid 处理：换了槽位后旧的 pid 快照留在原位会造成首次增量失真，
    # 直接清空（下次巡检重新建立基线，代价只是漏一拍的 CPU 差值）。
    $State.Slots = @($newSlots)
    $State.CpuSnapshots = @{}
    for ($i = 0; $i -lt 4; $i++) { $State.ToolIds[$i] = $newIds[$i] }
    return $true
}

function Get-TaskWatcherProcessTable {
    <#
      单次进程枚举 -> @(@{ Pid; Name; ParentPid; CpuMs })。
      -ProcessTable 用于单测注入（进程内模拟，不碰真实系统）。
      真实枚举时用 Toolhelp 快照补 ParentPid（原生层一次调用，避免逐进程查询）。
    #>
    param([AllowNull()] $ProcessTable = $null)
    if ($null -ne $ProcessTable) { return @($ProcessTable) }

    $parentMap = @{}
    try {
        if ('Workbench.Native.Win32Api' -as [type]) {
            $pairs = [Workbench.Native.Win32Api]::GetProcessParentPairs()
            if ($null -ne $pairs) {
                for ($i = 0; $i + 1 -lt $pairs.Length; $i += 2) {
                    $childId = [int]$pairs[$i]
                    if ($childId -gt 0) { $parentMap[$childId] = [int]$pairs[$i + 1] }
                }
            }
        }
    } catch { $parentMap = @{} }

    $rows = @()
    $procs = @()
    try { $procs = @([System.Diagnostics.Process]::GetProcesses()) } catch { $procs = @() }
    foreach ($p in $procs) {
        if ($null -eq $p) { continue }
        try {
            $name = ''
            try { $name = [string]$p.ProcessName } catch { $name = '' }
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            $cpuMs = -1.0
            try { $cpuMs = [double]$p.TotalProcessorTime.TotalMilliseconds } catch { $cpuMs = -1.0 }
            if ($cpuMs -lt 0) { continue }
            $procId = 0
            try { $procId = [int]$p.Id } catch { $procId = 0 }
            if ($procId -le 0) { continue }
            $parentId = 0
            if ($parentMap.ContainsKey($procId)) { $parentId = [int]$parentMap[$procId] }
            $rows += [PSCustomObject]@{
                Pid       = $procId
                Name      = $name
                ParentPid = $parentId
                CpuMs     = $cpuMs
            }
        } finally {
            try { $p.Dispose() } catch { }
        }
    }
    return $rows
}

function Get-TaskWatcherProcessSubtreePids {
    <# 以 RootPid 为根，按 ParentPid 关系展开整棵子进程树（含根自身）。 #>
    param(
        [AllowNull()] $ProcessTable = $null,
        [int]$RootPid = 0
    )
    if ($RootPid -le 0) { return @() }
    $children = @{}
    foreach ($row in @($ProcessTable)) {
        if ($null -eq $row) { continue }
        $childId = [int]$row.Pid
        $parentId = 0
        try { $parentId = [int]$row.ParentPid } catch { $parentId = 0 }
        if ($childId -le 0 -or $parentId -le 0) { continue }
        if (-not $children.ContainsKey($parentId)) { $children[$parentId] = @() }
        $children[$parentId] = @(@($children[$parentId]) + $childId)
    }
    $seen = New-Object 'System.Collections.Generic.HashSet[int]'
    [void]$seen.Add($RootPid)
    $queue = New-Object System.Collections.Queue
    $queue.Enqueue($RootPid)
    while ($queue.Count -gt 0) {
        $current = [int]$queue.Dequeue()
        if (-not $children.ContainsKey($current)) { continue }
        foreach ($childId in @($children[$current])) {
            if ($seen.Add([int]$childId)) { $queue.Enqueue([int]$childId) }
        }
    }
    return @($seen)
}

function Get-TaskWatcherCpuSnapshots {
    <#
      一次进程枚举，按槽位归集 pid -> 累计 CPU 毫秒。
      -SlotModes（每槽 'tree' / 'name' / 'none'）：
        tree -> 只统计 AnchorPid 及其子进程树；
        name -> 按 ProcessName 聚合（仅共享 Edge 且窗口确实活着时才会走到这里）；
        none -> 完全不采样（槽位离线 / 窗口没了 / 隔离态无锚点），桶保持空，
                **绝不回退成聚合全部同名进程**。
      未传 -SlotModes 时按旧规则推导（anchor>0 -> tree，否则 name），兼容既有调用。
      返回 @{ SlotIndex = @{ '<pid>' = <TotalProcessorTime 毫秒> } }。
    #>
    param(
        [AllowNull()][string[]]$SlotProcessNames = @(),
        [AllowNull()][int[]]$SlotAnchorPids = $null,
        [AllowNull()][string[]]$SlotModes = $null,
        [AllowNull()] $ProcessTable = $null
    )

    $result = @{}
    $slotCount = if ($null -ne $SlotProcessNames) { $SlotProcessNames.Count } else { 0 }
    if ($slotCount -le 0) {
        $result[0] = @{}
        return $result
    }
    for ($i = 0; $i -lt $slotCount; $i++) { $result[$i] = @{} }

    $table = @(Get-TaskWatcherProcessTable -ProcessTable $ProcessTable)
    if ($table.Count -eq 0) { return $result }

    # 0) 解析每个槽位的采样模式（缺省 -> 兼容旧规则）
    $modes = @()
    for ($i = 0; $i -lt $slotCount; $i++) {
        $mode = ''
        if ($null -ne $SlotModes -and $i -lt $SlotModes.Count) { $mode = ([string]$SlotModes[$i]).Trim().ToLowerInvariant() }
        if ([string]::IsNullOrWhiteSpace($mode)) {
            $anchorForMode = 0
            if ($null -ne $SlotAnchorPids -and $i -lt $SlotAnchorPids.Count) { $anchorForMode = [int]$SlotAnchorPids[$i] }
            $mode = if ($anchorForMode -gt 0) { 'tree' } else { 'name' }
        }
        if ($mode -ne 'tree' -and $mode -ne 'name') { $mode = 'none' }
        $modes += $mode
    }

    # 1) tree 模式：只看该进程树（锚点缺失则不采样，不回退）
    $treeScoped = @{}
    for ($i = 0; $i -lt $slotCount; $i++) {
        if ($modes[$i] -ne 'tree') { continue }
        $anchor = 0
        if ($null -ne $SlotAnchorPids -and $i -lt $SlotAnchorPids.Count) { $anchor = [int]$SlotAnchorPids[$i] }
        if ($anchor -le 0) { continue }
        $treeScoped[$i] = $true
        $subtree = @(Get-TaskWatcherProcessSubtreePids -ProcessTable $table -RootPid $anchor)
        if ($subtree.Count -eq 0) { continue }
        $subSet = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($subId in $subtree) { [void]$subSet.Add([string]$subId) }
        foreach ($row in $table) {
            if ($null -eq $row) { continue }
            $rowPid = [string]$row.Pid
            if ($subSet.Contains($rowPid)) { $result[$i][$rowPid] = [double]$row.CpuMs }
        }
    }

    # 2) name 模式槽位：仅共享 Edge 且窗口活着时才按进程名聚合；none 模式一律跳过
    $nameToSlots = @{}
    for ($i = 0; $i -lt $slotCount; $i++) {
        if ($modes[$i] -ne 'name') { continue }
        $raw = [string]$SlotProcessNames[$i]
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        $key = $raw.Trim().ToLowerInvariant()
        if (-not $nameToSlots.ContainsKey($key)) { $nameToSlots[$key] = @() }
        $nameToSlots[$key] = @(@($nameToSlots[$key]) + $i)
    }
    if ($nameToSlots.Count -eq 0) { return $result }

    foreach ($row in $table) {
        if ($null -eq $row) { continue }
        $name = ''
        try { $name = ([string]$row.Name).Trim().ToLowerInvariant() } catch { $name = '' }
        if ([string]::IsNullOrWhiteSpace($name)) { continue }
        if (-not $nameToSlots.ContainsKey($name)) { continue }
        $rowPid = [string]$row.Pid
        foreach ($slotIdx in @($nameToSlots[$name])) {
            $bucket = $result[[int]$slotIdx]
            if ($null -ne $bucket) { $bucket[$rowPid] = [double]$row.CpuMs }
        }
    }
    return $result
}

function Resolve-TaskWatcherSlotScopes {
    <#
      每个槽位的采样范围决策（防误报第一道门）：
        - Mode='none'：槽位离线 / 绑定 hwnd 为 0 / 窗口已不存在 / 隔离态取不到锚点 PID
                       -> 一律不采样，CPU 记 0，并把状态归零为 Idle（绝不产出 Done）。
        - Mode='tree'：独占进程（dsh / workbuddy / antigravity，或开启隔离后的 gemini），
                       只统计窗口绑定 PID + 其子进程树。
        - Mode='name'：共享 Edge（未开隔离的 gemini）且窗口**确实活着**时，才按进程名聚合；
                       窗口不在就落到 none，绝不对后台 msedge 做任何采样。

      两个 resolver 供单测注入（进程内模拟，不碰真实窗口）：
        -WindowAliveResolver  hwnd -> bool
        -WindowPidResolver    hwnd -> int
      -SlotOffline 为 MasterTopBarUI 维护的离线标记，true 时直接视为无活窗口。
    #>
    param(
        [AllowNull()][string[]]$ToolIds = @(),
        [AllowNull()] $SlotHwnds = @(),
        [AllowNull()] $SlotOffline = $null,
        [bool]$GeminiIsolated = $false,
        # 每槽「启用任务完成提醒」开关（Tools.<id>.WatchTasks）；false -> Mode='none' / Reason='watch-disabled'
        [AllowNull()] $WatchFlags = $null,
        # 每槽「是否 WebApp」标记：WebApp 拿不到锚点 PID 时绝不能退化成按进程名聚合（会算到日常浏览器头上）
        [AllowNull()] $IsWebAppFlags = $null,
        [AllowNull()] [scriptblock]$WindowAliveResolver = $null,
        [AllowNull()] [scriptblock]$WindowPidResolver = $null
    )

    $hwnds = @($SlotHwnds)
    # 注意：不能写成 `$x = if (...) { @($y) } else { @() }` —— 空数组经 if 表达式会被拆成 $null，
    # 随后 .Count 在 StrictMode 下直接抛 PropertyNotFound，这里显式赋值。
    $offlineArr = @()
    if ($null -ne $SlotOffline) { $offlineArr = @($SlotOffline) }
    $nativeAvailable = $false
    try { $nativeAvailable = ($null -ne ('Workbench.Native.Win32Api' -as [type])) } catch { $nativeAvailable = $false }
    # 既没有注入校验器、原生层也没加载（纯单测环境）时，退回「句柄非 0 即视为存活」的旧假设
    $canCheckAlive = ($null -ne $WindowAliveResolver) -or $nativeAvailable

    $scopes = @()
    for ($i = 0; $i -lt 4; $i++) {
        $scope = [PSCustomObject]@{
            SlotIndex = $i
            Mode      = 'none'
            AnchorPid = 0
            Reason    = 'no-window'
        }
        $handle = [IntPtr]::Zero
        if ($i -lt $hwnds.Count) {
            $rawHwnd = $hwnds[$i]
            # @($null) 会得到一个「含一个 $null」的数组，强转 [IntPtr] 会抛 PSInvalidCast
            if ($null -ne $rawHwnd) { $handle = [IntPtr]$rawHwnd }
        }
        $offline = $false
        if ($i -lt $offlineArr.Count) { $offline = [bool]$offlineArr[$i] }

        # 门控 0：该槽位没开启「任务完成提醒」-> 完全不采样（不读 CPU、不建快照、绝不产出绿点/推送）
        $watchOff = $false
        if ($null -ne $WatchFlags) {
            $watchArr = @($WatchFlags)
            if ($i -lt $watchArr.Count -and $null -ne $watchArr[$i]) { $watchOff = -not [bool]$watchArr[$i] }
        }
        if ($watchOff) {
            $scope.Mode = 'none'
            $scope.Reason = 'watch-disabled'
            $scopes += $scope
            continue
        }

        $alive = $false
        if ($handle -ne [IntPtr]::Zero) {
            if (-not $canCheckAlive) {
                $alive = $true
            } else {
                try {
                    if ($null -ne $WindowAliveResolver) {
                        $alive = [bool](& $WindowAliveResolver $handle)
                    } else {
                        $alive = [bool][Workbench.Native.Win32Api]::IsWindow($handle)
                    }
                } catch { $alive = $false }
            }
        }

        if ($offline -or -not $alive) {
            $scope.Mode = 'none'
            $scope.Reason = if ($offline) { 'slot-offline' } else { 'window-gone' }
            $scopes += $scope
            continue
        }

        $toolId = if ($null -ne $ToolIds -and $i -lt $ToolIds.Count) { [string]$ToolIds[$i] } else { '' }
        if ([string]::IsNullOrWhiteSpace($toolId)) {
            $scope.Mode = 'none'
            $scope.Reason = 'no-tool'
            $scopes += $scope
            continue
        }

        $resolvedPid = 0
        try {
            if ($null -ne $WindowPidResolver) {
                $resolvedPid = [int](& $WindowPidResolver $handle)
            } elseif ($nativeAvailable) {
                $resolvedPid = [int][Workbench.Native.Win32Api]::GetWindowProcessId($handle)
            }
        } catch { $resolvedPid = 0 }

        $isWebFlag = $false
        if ($null -ne $IsWebAppFlags) {
            $wf = @($IsWebAppFlags)
            if ($i -lt $wf.Count -and $null -ne $wf[$i]) { $isWebFlag = [bool]$wf[$i] }
        }
        # 共享 Edge（未开隔离的 gemini）：窗口活着就按进程名聚合（既有语义，保持不变）
        $sharedBrowser = ($toolId -eq 'gemini' -and -not $GeminiIsolated)
        if ($sharedBrowser) {
            $scope.Mode = 'name'
            $scope.Reason = 'shared-window-alive'
        } elseif ($isWebFlag -or $toolId -eq 'gemini') {
            # 隔离 WebApp：只有拿到锚点 PID 才按进程树采样；拿不到一律 none
            if ($resolvedPid -gt 0) {
                $scope.Mode = 'tree'
                $scope.AnchorPid = $resolvedPid
                $scope.Reason = 'dedicated-tree'
            } else {
                $scope.Mode = 'none'
                $scope.Reason = 'isolated-anchor-missing'
            }
        } elseif ($resolvedPid -gt 0) {
            $scope.Mode = 'tree'
            $scope.AnchorPid = $resolvedPid
            $scope.Reason = 'dedicated-tree'
        } else {
            $scope.Mode = 'name'
            $scope.Reason = 'dedicated-pid-missing'
        }
        $scopes += $scope
    }
    return $scopes
}

function Resolve-TaskWatcherSlotAnchors {
    <#
      兼容层：只返回 4 个锚点 PID（0 表示不走进程树）。
      Mode='tree' 的槽位给出 AnchorPid，其余一律 0；需要完整判定请用 Resolve-TaskWatcherSlotScopes。
    #>
    param(
        [AllowNull()][string[]]$ToolIds = @(),
        [AllowNull()] $SlotHwnds = @(),
        [bool]$GeminiIsolated = $false,
        [AllowNull()] [scriptblock]$WindowPidResolver = $null,
        [AllowNull()] $SlotOffline = $null,
        [AllowNull()] [scriptblock]$WindowAliveResolver = $null
    )
    $scopes = @(Resolve-TaskWatcherSlotScopes -ToolIds $ToolIds -SlotHwnds $SlotHwnds -SlotOffline $SlotOffline -GeminiIsolated $GeminiIsolated -WindowAliveResolver $WindowAliveResolver -WindowPidResolver $WindowPidResolver)
    $anchors = @(0, 0, 0, 0)
    for ($i = 0; $i -lt 4 -and $i -lt $scopes.Count; $i++) {
        if ([string]$scopes[$i].Mode -eq 'tree') { $anchors[$i] = [int]$scopes[$i].AnchorPid }
    }
    return $anchors
}

function Measure-TaskWatcherCpuDelta {
    <# 两次采样同一 pid 的累计 CPU 毫秒增量求和；新出现的进程不追补历史，直接记 0。 #>
    param(
        [AllowNull()] $Current = $null,
        [AllowNull()] $Previous = $null
    )
    if ($null -eq $Current) { return 0.0 }
    $total = 0.0
    foreach ($key in @($Current.Keys)) {
        if ($null -eq $Previous -or -not $Previous.ContainsKey($key)) { continue }
        $delta = [double]$Current[$key] - [double]$Previous[$key]
        if ($delta -gt 0) { $total += $delta }
    }
    return $total
}

function Get-TaskWatcherCpuPercent {
    <# CPU 毫秒增量 -> 逻辑核占比 %（单核满负荷 = 100% / 逻辑核数）。 #>
    param(
        [double]$CpuDeltaMs = 0,
        [double]$ElapsedMs = 0,
        [int]$LogicalCores = 1
    )
    if ($ElapsedMs -le 0) { return 0.0 }
    $cores = $LogicalCores
    if ($cores -lt 1) { $cores = 1 }
    $pct = ($CpuDeltaMs / ($ElapsedMs * $cores)) * 100.0
    if ($pct -lt 0) { return 0.0 }
    return [Math]::Round($pct, 3)
}

function Test-TaskWatcherActive {
    param(
        [double]$CpuPercent = 0,
        [double]$ThresholdPercent = 3.0
    )
    if ([double]::IsNaN($CpuPercent)) { return $false }
    return ($CpuPercent -ge $ThresholdPercent)
}

function Update-TaskWatcherState {
    <#
      防误报状态机：
        Idle --连续 Active >= BusyMinSeconds--> Busy（记录 ActiveStartUtc）
        Busy --连续 Quiet  >= IdleConfirmSeconds--> 完成事件，Phase=Done，HasUnreadDone=$true
        Done --调用方清除未读--> Idle（新任务活跃也会直接进入 Busy 累积）
      防骚扰（前台策略，$FocusPolicy）：
        Always      -> 永不拦截；
        MuteFocused -> 窗口在前台即拦截（旧行为）；
        SmartAfk    -> 仅「前台 且 键鼠空闲 < 15 秒」时拦截；空闲 >= 15 秒（挂机/离开）照常产出事件。
      被拦截时静默丢弃本次事件（不亮灯/不响铃/不推送），只累加 SuppressedCount。
      返回本次巡检产生的完成事件数组。
    #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [AllowNull()][double[]]$CpuPercent = @(0.0, 0.0, 0.0, 0.0),
        # 注意：这里刻意不写 [bool[]] 类型约束——PS 5.1 在省略该参数时会把默认 $null
        # 强转成 [bool[]]，抛 "Cannot convert value \"\" to type System.Boolean"，故用无类型 + 运行时 @() 归一
        [AllowNull()] $SlotInactive = $null,
        [datetime]$NowUtc = ([DateTime]::UtcNow),
        [double]$BusyMinSeconds = 15,
        [double]$IdleConfirmSeconds = 4,
        [AllowNull()][bool[]]$FocusedSlot = @($false, $false, $false, $false),
        [bool]$SuppressWhenFocused = $true,
        [double]$UserIdleSeconds = 0,
        [AllowNull()][string]$FocusPolicy = 'SmartAfk'
    )

    $events = @()
    if ($null -eq $State) { return $events }

    $busyMin = $BusyMinSeconds
    if ($busyMin -lt 0) { $busyMin = 0 }
    $idleConfirm = $IdleConfirmSeconds
    if ($idleConfirm -lt 0) { $idleConfirm = 0 }

    $elapsedSec = 0.0
    if ($null -ne $State.LastTickUtc) {
        $elapsedSec = ($NowUtc - [datetime]$State.LastTickUtc).TotalSeconds
    }
    if ($elapsedSec -lt 0) { $elapsedSec = 0 }
    if ($elapsedSec -gt 30) { $elapsedSec = 30 }
    if ($elapsedSec -le 0) {
        # 首次采样只建立时间基线
        $State.LastTickUtc = $NowUtc
        return $events
    }

    $threshold = Get-TaskWatcherActiveThresholdPercent
    # 前台防打扰策略（归一化：未知值 -> SmartAfk）
    $policy = 'SmartAfk'
    $policyResolver = Get-Command -Name 'Resolve-TaskNotifyFocusPolicy' -ErrorAction SilentlyContinue
    if ($null -ne $policyResolver) {
        $policy = [string](Resolve-TaskNotifyFocusPolicy -Value $FocusPolicy)
    } elseif (-not [string]::IsNullOrWhiteSpace($FocusPolicy)) {
        switch ($FocusPolicy.Trim().ToLowerInvariant()) {
            'always' { $policy = 'Always' }
            'mutefocused' { $policy = 'MuteFocused' }
            default { $policy = 'SmartAfk' }
        }
    }
    $afkThreshold = Get-TaskWatcherAfkThresholdSeconds
    $idleSec = $UserIdleSeconds
    if ([double]::IsNaN($idleSec) -or $idleSec -lt 0) { $idleSec = 0 }
    $afk = ($idleSec -ge $afkThreshold)
    # 启动静默期：冷启动 CPU 飙升不算任务（只更新快照，绝不进入 Busy / 触发完成事件）
    $muted = $false
    $silenceUntil = $null
    if ($null -ne $State.PSObject.Properties['SilenceUntilUtc']) { $silenceUntil = $State.SilenceUntilUtc }
    if ($null -ne $silenceUntil -and $NowUtc -lt [datetime]$silenceUntil) { $muted = $true }

    $slots = @($State.Slots)
    for ($i = 0; $i -lt $slots.Count; $i++) {
        $slot = $slots[$i]
        $pct = 0.0
        if ($null -ne $CpuPercent -and $i -lt $CpuPercent.Count) { $pct = [double]$CpuPercent[$i] }
        $slot.CpuPercent = [Math]::Round($pct, 3)

        # 门控 1/3：槽位没有活窗口（离线 / 窗口关闭 / 锚点进程退出）-> 状态直接归零，
        # 不累积忙碌、不进入 Busy、绝不因为「CPU 掉回 0」产出 Done 事件。
        $isInactive = $false
        if ($null -ne $SlotInactive) {
            $inactiveArr = @($SlotInactive)
            if ($i -lt $inactiveArr.Count) { $isInactive = [bool]$inactiveArr[$i] }
        }
        if ($isInactive) {
            $slot.CpuPercent = 0.0
            $slot.ActiveStreakSec = 0.0
            $slot.QuietStreakSec = 0.0
            $slot.QuietStartUtc = $null
            $slot.ActiveStartUtc = $null
            $slot.LastActiveUtc = $null
            $slot.BusyDurationSec = 0
            $slot.HasUnreadDone = $false
            $slot.Phase = 'Idle'
            continue
        }
        $active = Test-TaskWatcherActive -CpuPercent $pct -ThresholdPercent $threshold
        $focused = ($null -ne $FocusedSlot -and $i -lt $FocusedSlot.Count -and [bool]$FocusedSlot[$i])
        $phase = [string]$slot.Phase

        if ($muted) {
            $slot.ActiveStreakSec = 0.0
            $slot.QuietStreakSec = 0.0
            $slot.QuietStartUtc = $null
            $slot.ActiveStartUtc = $null
            $slot.LastActiveUtc = $null
            if ($phase -eq 'Busy') { $slot.Phase = 'Idle' }
            continue
        }

        if ($active) {
            $slot.QuietStreakSec = 0.0
            $slot.QuietStartUtc = $null
            $slot.LastActiveUtc = $NowUtc
            if ($phase -eq 'Idle' -or $phase -eq 'Done') {
                # 前台交互过滤：这个槽位正在前台、且用户 5 秒内动过键鼠 —— 这份 CPU 是「人在操作」
                # （打字/滚动/贴图），不是 AI 自主跑任务。绝不累加 ActiveStreakSec，否则切窗 4 秒后
                # 就会把「我刚用过的窗口」当成任务完成而误报。
                # 已经进入 Busy 的槽位不受此限制（用户中途切回来查看进度不会被判成空闲）。
                $userInteracting = ($focused -and $idleSec -lt 5)
                if (-not $userInteracting) {
                    $slot.ActiveStreakSec = [double]$slot.ActiveStreakSec + $elapsedSec
                    # Busy 判定也必须在同一分支里：否则「清零后又立刻用旧计数晋级」等于没过滤
                    if ($slot.ActiveStreakSec -ge $busyMin) {
                        $slot.Phase = 'Busy'
                        $slot.ActiveStartUtc = $NowUtc.AddSeconds(-1 * [double]$slot.ActiveStreakSec)
                        $slot.ActiveStreakSec = 0.0
                        $slot.BusyDurationSec = 0
                    }
                } else {
                    $slot.ActiveStreakSec = 0.0
                }
            }
        } else {
            $slot.ActiveStreakSec = 0.0
            if ($phase -eq 'Busy') {
                if ($null -eq $slot.QuietStartUtc) { $slot.QuietStartUtc = $NowUtc }
                $slot.QuietStreakSec = [double]$slot.QuietStreakSec + $elapsedSec
                if ($slot.QuietStreakSec -ge $idleConfirm) {
                    $duration = 1
                    if ($null -ne $slot.ActiveStartUtc -and $null -ne $slot.LastActiveUtc) {
                        $duration = [int][Math]::Round(([datetime]$slot.LastActiveUtc - [datetime]$slot.ActiveStartUtc).TotalSeconds)
                    }
                    if ($duration -lt 1) { $duration = 1 }
                    $slot.BusyDurationSec = $duration
                    $slot.ActiveStartUtc = $null
                    $slot.LastActiveUtc = $null
                    $slot.QuietStartUtc = $null
                    $slot.ActiveStreakSec = 0.0
                    $slot.QuietStreakSec = 0.0
                    $slot.LastDoneUtc = $NowUtc
                    $suppressNow = $false
                    if ($focused) {
                        switch ($policy) {
                            'Always' { $suppressNow = $false }
                            'MuteFocused' { $suppressNow = [bool]$SuppressWhenFocused }
                            default {
                                # SmartAfk：只有「人在电脑前」时才拦截；AFK 状态下照常提醒
                                if ($SuppressWhenFocused -and -not $afk) { $suppressNow = $true }
                            }
                        }
                    }
                    if ($suppressNow) {
                        $slot.SuppressedCount = [int]$slot.SuppressedCount + 1
                        $slot.HasUnreadDone = $false
                        $slot.Phase = 'Idle'
                    } else {
                        $slot.Phase = 'Done'
                        $slot.HasUnreadDone = $true
                        $slot.CompletionCount = [int]$slot.CompletionCount + 1
                        $events += [PSCustomObject]@{
                            SlotIndex     = $i
                            ToolId        = [string]$slot.ToolId
                            DurationSec   = [int]$duration
                            Focused       = [bool]$focused
                            Policy        = [string]$policy
                            UserIdleSec   = [double]$idleSec
                            DoneUtc       = $NowUtc
                        }
                    }
                }
            }
        }
    }

    $State.LastTickUtc = $NowUtc
    return $events
}

function Clear-TaskWatcherUnread {
    <# 焦点切换/点击胶囊后清除该槽位绿点，Phase 由 Done 回到 Idle。 #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [Parameter(Mandatory = $true)][int]$SlotIndex
    )
    if ($SlotIndex -lt 0 -or $SlotIndex -gt 3) { return $false }
    $slot = $State.Slots[$SlotIndex]
    if ($null -eq $slot) { return $false }
    $had = [bool]$slot.HasUnreadDone
    $slot.HasUnreadDone = $false
    if ([string]$slot.Phase -eq 'Done') { $slot.Phase = 'Idle' }
    return $had
}

function Get-TaskWatcherMessageText {
    <# 统一文案：[<AppDisplayName>] <ToolName> 任务已完成（耗时 <N> 秒） #>
    param(
        [AllowNull()][string]$AppDisplayName = 'Agent工作台',
        [AllowNull()][string]$ToolName = '',
        [int]$DurationSec = 0
    )
    $app = if ([string]::IsNullOrWhiteSpace($AppDisplayName)) { 'Agent工作台' } else { $AppDisplayName.Trim() }
    $tool = if ([string]::IsNullOrWhiteSpace($ToolName)) { 'AI' } else { $ToolName.Trim() }
    $sec = $DurationSec
    if ($sec -lt 0) { $sec = 0 }
    return ('[{0}] {1} 任务已完成（耗时 {2} 秒）' -f $app, $tool, $sec)
}

function Test-WebhookUrl {
    param([AllowNull()][string]$Url = '')
    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }
    try {
        $uri = [System.Uri]$Url.Trim()
        if (-not $uri.IsAbsoluteUri) { return $false }
        if ($uri.Scheme -ne 'http' -and $uri.Scheme -ne 'https') { return $false }
        if ([string]::IsNullOrWhiteSpace($uri.Host)) { return $false }
        return $true
    } catch {
        return $false
    }
}

function Build-WebhookRequest {
    <#
      纯函数：按协议构造 POST 请求体（不发送）。
        WeCom      -> {"msgtype":"text","text":{"content":"..."}}
        ServerChan -> {"title":"...","desp":"..."}
        PushPlus   -> {"title":"...","content":"..."}
        CustomJson -> {"app":"...","tool":"...","durationSec":N,"message":"..."}
      返回 Url / ContentType / Body / Provider / Valid / Error（URL 非法时 Valid=$false）。
    #>
    param(
        [AllowNull()][string]$Provider = 'WeCom',
        [AllowNull()][string]$Url = '',
        [AllowNull()][string]$Message = '',
        [AllowNull()][string]$AppDisplayName = 'Agent工作台',
        [AllowNull()][string]$ToolName = '',
        [int]$DurationSec = 0
    )

    $providerName = Resolve-WebhookProvider -Value $Provider
    $target = if ([string]::IsNullOrWhiteSpace($Url)) { '' } else { $Url.Trim() }
    $app = if ([string]::IsNullOrWhiteSpace($AppDisplayName)) { 'Agent工作台' } else { $AppDisplayName.Trim() }
    $tool = if ([string]::IsNullOrWhiteSpace($ToolName)) { 'AI' } else { $ToolName.Trim() }
    $sec = if ($DurationSec -lt 0) { 0 } else { $DurationSec }
    $text = if ([string]::IsNullOrWhiteSpace($Message)) {
        Get-TaskWatcherMessageText -AppDisplayName $app -ToolName $tool -DurationSec $sec
    } else {
        $Message
    }
    $shortTitle = ('[{0}] {1} 任务已完成' -f $app, $tool)

    $body = ''
    switch ($providerName) {
        'ServerChan' {
            $payload = [ordered]@{ title = $shortTitle; desp = $text }
            $body = ($payload | ConvertTo-Json -Compress -Depth 5)
        }
        'PushPlus' {
            $payload = [ordered]@{ title = $shortTitle; content = $text }
            $body = ($payload | ConvertTo-Json -Compress -Depth 5)
        }
        'CustomJson' {
            $payload = [ordered]@{ app = $app; tool = $tool; durationSec = $sec; message = $text }
            $body = ($payload | ConvertTo-Json -Compress -Depth 5)
        }
        default {
            $providerName = 'WeCom'
            $payload = [ordered]@{ msgtype = 'text'; text = [ordered]@{ content = $text } }
            $body = ($payload | ConvertTo-Json -Compress -Depth 5)
        }
    }

    $valid = Test-WebhookUrl -Url $target
    $errorText = ''
    if (-not $valid) { $errorText = '请先填写 URL（需 http/https 绝对地址）' }

    return [PSCustomObject]@{
        Provider    = [string]$providerName
        Url         = $target
        ContentType = 'application/json; charset=utf-8'
        Body        = [string]$body
        Message     = [string]$text
        Valid       = [bool]$valid
        Error       = [string]$errorText
    }
}

function Send-WebhookNotificationAsync {
    <#
      后台 Runspace 发送 POST（BeginInvoke 立即返回，绝不阻塞 UI 线程）。
      超时 5000ms；失败只通过 OnLog 记 [TaskWatcher] 日志。返回待回收的任务句柄对象。
    #>
    param(
        [Parameter(Mandatory = $true)] $Request,
        [int]$TimeoutMs = 5000,
        [scriptblock]$OnLog = $null
    )

    if ($null -eq $Request) { return $null }
    if (-not [bool]$Request.Valid) {
        if ($null -ne $OnLog) { & $OnLog ("[TaskWatcher] webhook skipped: " + [string]$Request.Error) }
        return $null
    }

    $worker = @'
param([string]$Url, [string]$Body, [string]$ContentType, [int]$TimeoutMs)
$ErrorActionPreference = 'Stop'
try {
    # 老 .NET Framework 默认 TLS1.0，企业微信/ServerChan 等已强制 TLS1.2
    try { [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12 } catch { }
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.Method = 'POST'
    $req.ContentType = $ContentType
    $req.Timeout = $TimeoutMs
    $req.ReadWriteTimeout = $TimeoutMs
    $req.UserAgent = 'Workbench-TaskWatcher/1.0'
    $req.KeepAlive = $false
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
    $req.ContentLength = $bytes.Length
    $stream = $req.GetRequestStream()
    try { $stream.Write($bytes, 0, $bytes.Length) } finally { $stream.Dispose() }
    $resp = $req.GetResponse()
    $code = 0
    try { $code = [int]$resp.StatusCode } finally { $resp.Dispose() }
    "OK $code"
} catch {
    "FAIL " + $_.Exception.Message
}
'@

    $ps = $null
    try {
        $ps = [System.Management.Automation.PowerShell]::Create()
        [void]$ps.AddScript($worker)
        [void]$ps.AddParameter('Url', [string]$Request.Url)
        [void]$ps.AddParameter('Body', [string]$Request.Body)
        [void]$ps.AddParameter('ContentType', [string]$Request.ContentType)
        [void]$ps.AddParameter('TimeoutMs', [int]$TimeoutMs)
        $handle = $ps.BeginInvoke()
        return [PSCustomObject]@{
            PowerShell = $ps
            Handle     = $handle
            Provider   = [string]$Request.Provider
            Url        = [string]$Request.Url
            StartedUtc = [DateTime]::UtcNow
        }
    } catch {
        if ($null -ne $OnLog) { & $OnLog ("[TaskWatcher] webhook dispatch failed: " + $_.Exception.Message) }
        if ($null -ne $ps) { try { $ps.Dispose() } catch { } }
        return $null
    }
}

function Receive-TaskWatcherWebhook {
    <# 回收已完成的异步推送（含 15s 硬超时兜底），返回仍在途数量。 #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [scriptblock]$OnLog = $null,
        [int]$HardTimeoutSec = 15
    )
    if ($null -eq $State) { return 0 }
    $pendingIn = @(if ($null -ne $State.PendingWebhook) { $State.PendingWebhook } else { @() })
    if ($pendingIn.Count -eq 0) { return 0 }

    $still = @()
    foreach ($job in $pendingIn) {
        if ($null -eq $job) { continue }
        $done = $false
        try { $done = [bool]$job.Handle.IsCompleted } catch { $done = $true }
        if ($done) {
            $resultText = ''
            try {
                $out = @($job.PowerShell.EndInvoke($job.Handle))
                $resultText = (@($out | ForEach-Object { [string]$_ }) -join ' ').Trim()
            } catch {
                $resultText = 'FAIL ' + $_.Exception.Message
            }
            if ([string]::IsNullOrWhiteSpace($resultText)) { $resultText = 'FAIL empty-response' }
            try { $job.PowerShell.Dispose() } catch { }
            if ($null -ne $OnLog) { & $OnLog ("[TaskWatcher] webhook {0} -> {1}" -f [string]$job.Provider, $resultText) }
        } elseif (([DateTime]::UtcNow - [datetime]$job.StartedUtc).TotalSeconds -gt $HardTimeoutSec) {
            # Stop() 会同步等待流水线结束，卡死的 HTTP 调用会把整条巡检线程拖住；
            # BeginStop 只是投递中止请求，立即返回。
            try { [void]$job.PowerShell.BeginStop($null, $null) } catch { }
            # Dispose 可能同步等待流水线收尾：甩到线程池，绝不拖住巡检线程
            try { [Workbench.Native.Win32Api]::DisposeOnThreadPool($job.PowerShell) } catch { }
            if ($null -ne $OnLog) { & $OnLog ("[TaskWatcher] webhook {0} -> FAIL hard-timeout" -f [string]$job.Provider) }
        } else {
            $still += $job
        }
    }
    $State.PendingWebhook = $still
    return $still.Count
}

function Invoke-TaskWatcherPatrol {
    <#
      单次巡检（2.5s 心跳调用）：
        1) 按当前布局顺序取每个槽位的 ProcessName；
        2) 一次进程枚举拿到 pid -> CPU 毫秒；与上一轮快照求增量 -> 逻辑核占比 %；
        3) 交给 Update-TaskWatcherState 状态机，返回完成事件。
      -SlotProcessNames 可覆盖配置里的进程名（便于单测/自定义）。
    #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [AllowNull()] $Config = $null,
        [AllowNull()][string[]]$SlotProcessNames = $null,
        [AllowNull()] $SlotHwnds = $null,
        [AllowNull()] $SlotOffline = $null,
        [AllowNull()] $ProcessTable = $null,
        [AllowNull()] [scriptblock]$WindowAliveResolver = $null,
        [AllowNull()] [scriptblock]$WindowPidResolver = $null,
        [AllowNull()][bool[]]$FocusedSlot = @($false, $false, $false, $false),
        [double]$BusyMinSeconds = 15,
        [double]$IdleConfirmSeconds = 4,
        [datetime]$NowUtc = ([DateTime]::UtcNow),
        [bool]$SuppressWhenFocused = $true,
        [double]$UserIdleSeconds = 0,
        [AllowNull()][string]$FocusPolicy = 'SmartAfk',
        [scriptblock]$Log = $null
    )

    if ($null -eq $State) { return @() }

    $order = @()
    if ($null -ne $Config) {
        try { $order = @(Get-ActiveSlotOrder -Config $Config) } catch { $order = @() }
        if ($order.Count -gt 0) { [void](Sync-TaskWatcherSlotIds -State $State -ToolIds $order) }
    }

    $names = @('', '', '', '')
    for ($i = 0; $i -lt 4; $i++) {
        if ($null -ne $SlotProcessNames -and $i -lt $SlotProcessNames.Count) {
            $names[$i] = [string]$SlotProcessNames[$i]
            continue
        }
        if ($null -eq $Config -or $i -ge $order.Count) { continue }
        $tid = [string]$order[$i]
        if ([string]::IsNullOrWhiteSpace($tid)) { continue }
        try {
            if ($Config.Tools.PSObject.Properties[$tid]) {
                $pname = [string]$Config.Tools.$tid.ProcessName
                if (-not [string]::IsNullOrWhiteSpace($pname)) { $names[$i] = $pname.Trim() }
            }
        } catch { }
    }

    $elapsedMs = 0.0
    if ($null -ne $State.LastTickUtc) { $elapsedMs = ($NowUtc - [datetime]$State.LastTickUtc).TotalMilliseconds }
    if ($elapsedMs -lt 0) { $elapsedMs = 0.0 }
    if ($elapsedMs -gt 30000) { $elapsedMs = 30000.0 }

    # ── 三道防误报门控 ───────────────────────────────────────────────
    # 门控 1：没有活窗口（离线 / hwnd=0 / IsWindow 为假）-> 该槽位不采样，状态归零 Idle；
    # 门控 2：隔离态拿不到锚点 PID -> 恒为 0，绝不回退成聚合全部 msedge；
    # 门控 3：Busy 期间窗口/进程消失 -> 直接重置 Idle，绝不因 CPU 掉 0 判 Done。
    $geminiIsolated = $false
    if ($null -ne $Config) {
        try {
            if ($Config.PSObject.Properties['GeminiIsolatedProfile']) { $geminiIsolated = [bool]$Config.GeminiIsolatedProfile }
        } catch { $geminiIsolated = $false }
    }
    $toolIdsForScopes = if ($order.Count -gt 0) { @($order) } else { @($State.ToolIds) }
    # 每槽监控开关（缺字段按类型回落：Desktop=true / WebApp=false）
    $watchFlags = @($true, $true, $true, $true)
    if ($null -ne $Config) {
        for ($wi = 0; $wi -lt 4; $wi++) {
            $wid = if ($wi -lt @($toolIdsForScopes).Count) { [string]@($toolIdsForScopes)[$wi] } else { '' }
            if ([string]::IsNullOrWhiteSpace($wid)) { continue }
            if (-not $Config.Tools.PSObject.Properties[$wid]) { continue }
            $wtool = $Config.Tools.$wid
            if ($wtool.PSObject.Properties['WatchTasks']) {
                $watchFlags[$wi] = [bool]$wtool.WatchTasks
            } else {
                $isWebW = $false
                try { $isWebW = [bool](Test-SlotIsWebApp -Tool $wtool -ToolId $wid) } catch { $isWebW = $false }
                $watchFlags[$wi] = -not $isWebW
            }
        }
    }
    # 每槽 WebApp 标记（供 scopes 判定「拿不到锚点就 none」）
    $isWebFlags = @($false, $false, $false, $false)
    if ($null -ne $Config) {
        for ($wi2 = 0; $wi2 -lt 4; $wi2++) {
            $wid2 = if ($wi2 -lt @($toolIdsForScopes).Count) { [string]@($toolIdsForScopes)[$wi2] } else { '' }
            if ([string]::IsNullOrWhiteSpace($wid2)) { continue }
            if (-not $Config.Tools.PSObject.Properties[$wid2]) { continue }
            try { $isWebFlags[$wi2] = [bool](Test-SlotIsWebApp -Tool $Config.Tools.$wid2 -ToolId $wid2) } catch { $isWebFlags[$wi2] = $false }
        }
    }
    $scopes = @(Resolve-TaskWatcherSlotScopes -ToolIds $toolIdsForScopes -SlotHwnds $SlotHwnds -SlotOffline $SlotOffline -GeminiIsolated $geminiIsolated -WatchFlags $watchFlags -IsWebAppFlags $isWebFlags -WindowAliveResolver $WindowAliveResolver -WindowPidResolver $WindowPidResolver)

    # 单次进程枚举：门控 3 与 CPU 快照共用同一份快照（避免 2.5s 心跳里反复枚举）
    $liveTable = @(Get-TaskWatcherProcessTable -ProcessTable $ProcessTable)

    $anchors = @(0, 0, 0, 0)
    $modes = @('none', 'none', 'none', 'none')
    $inactive = @($true, $true, $true, $true)
    $inactiveReasons = @('no-window', 'no-window', 'no-window', 'no-window')
    for ($i = 0; $i -lt 4; $i++) {
        $scope = if ($i -lt $scopes.Count) { $scopes[$i] } else { $null }
        if ($null -eq $scope) { continue }
        $mode = [string]$scope.Mode
        $anchorPid = [int]$scope.AnchorPid
        $reason = [string]$scope.Reason
        if ($mode -eq 'tree') {
            # 门控 3：锚点进程已经退出（窗口句柄可能还没被巡检清掉）
            # 用本轮「一次」枚举出来的进程表判定，注入与真实路径同一套逻辑。
            if (@($liveTable).Count -gt 0) {
                $anchorAlive = (@($liveTable | Where-Object { $null -ne $_ -and [int]$_.Pid -eq $anchorPid }).Count -gt 0)
                if (-not $anchorAlive) {
                    $mode = 'none'
                    $anchorPid = 0
                    $reason = 'process-gone'
                }
            }
        }
        $modes[$i] = $mode
        $anchors[$i] = if ($mode -eq 'tree') { $anchorPid } else { 0 }
        if ($mode -ne 'none') {
            $inactive[$i] = $false
            $inactiveReasons[$i] = ''
        } else {
            $inactive[$i] = $true
            $inactiveReasons[$i] = $reason
        }
    }

    # 状态归零 + 只在「原因变化」时记一次日志，避免 2.5s 刷屏
    if ($null -ne $Log) {
        $inactiveSig = (@(for ($i = 0; $i -lt 4; $i++) { if ($inactive[$i]) { "$i=$($inactiveReasons[$i])" } }) -join ';')
        $prevInactiveSig = ''
        try { if ($State.PSObject.Properties['LastInactiveSignature']) { $prevInactiveSig = [string]$State.LastInactiveSignature } } catch { $prevInactiveSig = '' }
        if ($inactiveSig -ne $prevInactiveSig) {
            try { $State.LastInactiveSignature = $inactiveSig } catch { }
            for ($i = 0; $i -lt 4; $i++) {
                if (-not $inactive[$i]) { continue }
                $slot = $State.Slots[$i]
                $phase = if ($null -ne $slot) { [string]$slot.Phase } else { 'Idle' }
                if ($phase -ne 'Idle' -or [double]$slot.ActiveStreakSec -gt 0 -or $null -ne $slot.QuietStartUtc) {
                    & $Log ("[TaskWatcher] slot={0} reset (window/process gone) reason={1} phase={2}" -f $i, $inactiveReasons[$i], $phase)
                }
            }
        }
    }

    $snapshots = Get-TaskWatcherCpuSnapshots -SlotProcessNames $names -SlotAnchorPids $anchors -SlotModes $modes -ProcessTable $liveTable

    # 采样范围变化时记一次日志（便于确认「Gemini 隔离后只算自己的进程树」真的生效），平时不刷屏
    if ($null -ne $Log) {
        $anchorSig = (@(for ($i = 0; $i -lt 4; $i++) { "$($modes[$i]):$($anchors[$i])" }) -join ',')
        $prevAnchorSig = ''
        try { if ($State.PSObject.Properties['LastAnchorSignature']) { $prevAnchorSig = [string]$State.LastAnchorSignature } } catch { $prevAnchorSig = '' }
        if ($anchorSig -ne $prevAnchorSig) {
            try { $State.LastAnchorSignature = $anchorSig } catch { }
            if ($anchorSig -eq 'none:0,none:0,none:0,none:0') {
                & $Log '[TaskWatcher] anchor scope -> none (no live window; nothing sampled)'
            } else {
                & $Log ("[TaskWatcher] anchor scope -> " + $anchorSig)
            }
        }
    }
    $previous = $State.CpuSnapshots
    $cores = [Environment]::ProcessorCount
    if ($cores -lt 1) { $cores = 1 }

    $percents = @(0.0, 0.0, 0.0, 0.0)
    for ($i = 0; $i -lt 4; $i++) {
        $cur = $null
        if ($snapshots.ContainsKey($i)) { $cur = $snapshots[$i] }
        $old = $null
        if ($null -ne $previous -and $previous.ContainsKey($i)) { $old = $previous[$i] }
        $deltaMs = Measure-TaskWatcherCpuDelta -Current $cur -Previous $old
        $percents[$i] = Get-TaskWatcherCpuPercent -CpuDeltaMs $deltaMs -ElapsedMs $elapsedMs -LogicalCores $cores
    }
    $State.CpuSnapshots = $snapshots

    $events = @(Update-TaskWatcherState -State $State -CpuPercent $percents -SlotInactive $inactive -NowUtc $NowUtc -BusyMinSeconds $BusyMinSeconds -IdleConfirmSeconds $IdleConfirmSeconds -FocusedSlot $FocusedSlot -SuppressWhenFocused $SuppressWhenFocused -UserIdleSeconds $UserIdleSeconds -FocusPolicy $FocusPolicy)

    # 静默期结束只记一次日志（此后才真正开始判定任务）
    if ($null -ne $State.PSObject.Properties['SilenceUntilUtc'] -and $null -ne $State.SilenceUntilUtc -and $NowUtc -ge [datetime]$State.SilenceUntilUtc) {
        $State.SilenceUntilUtc = $null
        if (-not [bool]$State.SilenceLogged) {
            $State.SilenceLogged = $true
            if ($null -ne $Log) { & $Log ("[TaskWatcher] startup silence ended after {0}s" -f [int]$State.SilenceSeconds) }
        }
    }

    return $events
}