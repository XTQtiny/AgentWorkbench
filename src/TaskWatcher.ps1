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
    Format-TaskWatcherPreviewText           清洗并截断摘要预览
    Build-WebhookRequest                    4 协议请求构造（Url/ContentType/Body/Valid）
    Send-WebhookNotificationAsync           异步 POST（后台 Runspace + 5000ms）
    Receive-TaskWatcherWebhook              回收异步任务并写日志
    Invoke-TaskWatcherPatrol                单次巡检：采样 -> 状态机 -> 完成事件
    Test-TaskWatcherSlotMuted               查询槽位是否临时静音
    Set-TaskWatcherSlotMuted                切换/设置槽位临时静音
    Add-TaskWatcherInboxItem                写入动态收件箱条目（最新优先，上限 20）
    Get-TaskWatcherInboxItems               读取动态收件箱条目
    Get-TaskWatcherUnreadInboxCount         统计未读收件箱条目数
    Set-TaskWatcherInboxItemRead            标记单条收件箱已读/未读并同步槽位徽标
    Mark-AllTaskWatcherInboxRead            全部标为已读
    Clear-TaskWatcherInbox                  清空已读（或可清理）收件箱条目
    Set-TaskWatcherSlotManualUnread         手动将槽位标回未读（稍后处理）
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

function Format-TaskWatcherPreviewText {
    <#
      清洗并截断回复/提问摘要：去除 Markdown 代码围栏与行首前缀，折叠多行空白，
      安全截断到 MaxLength 字符（不拆断 UTF-16 代理对）。
    #>
    param(
        [AllowNull()][string]$Text = '',
        [int]$MaxLength = 60
    )
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $maxLen = if ($MaxLength -lt 8) { 8 } else { $MaxLength }
    $s = $Text -replace "`r`n?", "`n"
    $s = [regex]::Replace($s, '(?m)^\s*```[^\n]*\s*$', ' ')
    $s = $s -replace '```', ' '
    $s = $s -replace '`([^`]*)`', '$1'
    $s = [regex]::Replace($s, '(?m)^\s*(?:#{1,6}\s+|>\s+|[-*+]\s+)', '')
    $s = [regex]::Replace($s, '\s+', ' ').Trim()
    if ([string]::IsNullOrWhiteSpace($s)) { return '' }
    if ($s.Length -le $maxLen) { return $s }
    $cut = $maxLen - 1
    if ($cut -lt 1) { $cut = 1 }
    if ($cut -lt $s.Length -and [char]::IsLowSurrogate($s[$cut])) {
        $cut--
    }
    if ($cut -gt 0 -and [char]::IsHighSurrogate($s[$cut - 1])) {
        $cut--
    }
    if ($cut -lt 1) { $cut = 1 }
    return ($s.Substring(0, $cut).TrimEnd() + '…')
}

function Initialize-TaskWatcherSlotExtendedFields {
    <# 幂等补齐槽位状态新增字段，兼容旧测试夹具或手动构造的状态对象。 #>
    param([AllowNull()] $Slot)
    if ($null -eq $Slot) { return }
    if (-not $Slot.PSObject.Properties['UnreadKind']) {
        $Slot | Add-Member -NotePropertyName 'UnreadKind' -NotePropertyValue '' -Force
    }
    if (-not $Slot.PSObject.Properties['LastPreview']) {
        $Slot | Add-Member -NotePropertyName 'LastPreview' -NotePropertyValue '' -Force
    }
    if (-not $Slot.PSObject.Properties['LastEventKind']) {
        $Slot | Add-Member -NotePropertyName 'LastEventKind' -NotePropertyValue '' -Force
    }
    if (-not $Slot.PSObject.Properties['LastEventUtc']) {
        $Slot | Add-Member -NotePropertyName 'LastEventUtc' -NotePropertyValue $null -Force
    }
    if (-not $Slot.PSObject.Properties['ManualUnread']) {
        $Slot | Add-Member -NotePropertyName 'ManualUnread' -NotePropertyValue $false -Force
    }
    if (-not $Slot.PSObject.Properties['ManualUnreadPinnedFocus']) {
        $Slot | Add-Member -NotePropertyName 'ManualUnreadPinnedFocus' -NotePropertyValue $false -Force
    }
}

function Initialize-TaskWatcherExtendedState {
    <# 幂等补齐 TaskWatcher 顶层容器新增字段（收件箱与单槽静音表）。 #>
    param([AllowNull()] $State)
    if ($null -eq $State) { return }
    if (-not $State.PSObject.Properties['InboxItems'] -or $null -eq $State.InboxItems) {
        $State | Add-Member -NotePropertyName 'InboxItems' -NotePropertyValue @() -Force
    }
    if (-not $State.PSObject.Properties['MutedToolIds'] -or $null -eq $State.MutedToolIds -or -not ($State.MutedToolIds -is [System.Collections.IDictionary])) {
        $State | Add-Member -NotePropertyName 'MutedToolIds' -NotePropertyValue @{} -Force
    }
    if (-not $State.PSObject.Properties['NextInboxId']) {
        $State | Add-Member -NotePropertyName 'NextInboxId' -NotePropertyValue 1 -Force
    }
}

function New-TaskWatcherSlotState {
    param([AllowNull()][string]$ToolId = '')
    return [PSCustomObject]@{
        ToolId                  = [string]$ToolId
        Phase                   = 'Idle'
        ActiveStartUtc          = $null
        LastActiveUtc           = $null
        QuietStartUtc           = $null
        BusyDurationSec         = 0
        HasUnreadDone           = $false
        UnreadKind              = ''
        LastPreview             = ''
        LastEventKind           = ''
        LastEventUtc            = $null
        ManualUnread            = $false
        ManualUnreadPinnedFocus = $false
        ActiveStreakSec         = 0.0
        QuietStreakSec          = 0.0
        CpuPercent              = 0.0
        CompletionCount         = 0
        SuppressedCount         = 0
        LastDoneUtc             = $null
    }
}

function New-TaskWatcherState {
    param(
        [AllowNull()][string[]]$ToolIds = @('antigravity', 'gemini', 'dsh', 'workbuddy'),
        [int]$SilenceSeconds = 0
    )
    $inIds = @(if ($null -ne $ToolIds) { $ToolIds })
    $slotCount = [Math]::Max(4, $inIds.Count)
    $ids = @()
    $slots = @()
    for ($i = 0; $i -lt $slotCount; $i++) {
        $tid = if ($i -lt $inIds.Count) { [string]$inIds[$i] } else { '' }
        $ids += $tid
        $slots += (New-TaskWatcherSlotState -ToolId $tid)
    }
    $silence = 0
    if ($SilenceSeconds -gt 0) { $silence = $SilenceSeconds }
    $silenceUntil = $null
    if ($silence -gt 0) { $silenceUntil = [DateTime]::UtcNow.AddSeconds($silence) }
    return [PSCustomObject]@{
        Slots                        = $slots
        ToolIds                      = $ids
        LastTickUtc                  = $null
        CpuSnapshots                 = @{}
        PendingWebhook               = @()
        InboxItems                   = @()
        MutedToolIds                 = @{}
        NextInboxId                  = 1
        SilenceSeconds               = $silence
        SilenceUntilUtc              = $silenceUntil
        SilenceLogged                = $false
        LastAnchorSignature          = ''
        LastInactiveSignature        = ''
        AntigravityTranscriptTracker = $null
        DshSessionTracker            = $null
        CodexRolloutTracker          = $null
    }
}

function Sync-TaskWatcherSlotIds {
    <# 布局/槽位顺序变化时，把 ToolIds 同步进槽位对象（不重置运行中的状态机）。 #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [AllowNull()][string[]]$ToolIds = @()
    )
    if ($null -eq $State) { return $false }
    $inIds = @(if ($null -ne $ToolIds) { $ToolIds })
    $oldSlots = @($State.Slots)
    $slotCount = [Math]::Max(4, $inIds.Count)
    $newIds = @()
    for ($i = 0; $i -lt $slotCount; $i++) {
        $newIds += if ($i -lt $inIds.Count) { [string]$inIds[$i] } else { '' }
    }
    $oldIds = @()
    for ($i = 0; $i -lt $oldSlots.Count; $i++) { $oldIds += [string]$oldSlots[$i].ToolId }
    $changed = ($oldIds.Count -ne $newIds.Count)
    if (-not $changed) {
        for ($i = 0; $i -lt $newIds.Count; $i++) { if ($oldIds[$i] -ne $newIds[$i]) { $changed = $true; break } }
    }
    if (-not $changed) { return $false }

    # 换位/切布局：按 ToolId 把「状态对象」搬到新位置，而不是只改标签。
    # 只改标签会让 A 的 Busy 计数落在 B 身上 —— 表现为「点了别的窗口，报的却是它的完成」。
    $byId = @{}
    for ($i = 0; $i -lt $oldSlots.Count; $i++) {
        $oid = $oldIds[$i]
        if ([string]::IsNullOrWhiteSpace($oid)) { continue }
        if (-not $byId.ContainsKey($oid)) { $byId[$oid] = $oldSlots[$i] }
    }
    $newSlots = @()
    for ($i = 0; $i -lt $slotCount; $i++) {
        $nid = $newIds[$i]
        if (-not [string]::IsNullOrWhiteSpace($nid) -and $byId.ContainsKey($nid)) {
            $moved = $byId[$nid]
            $moved.ToolId = $nid
            Initialize-TaskWatcherSlotExtendedFields -Slot $moved
            $newSlots += $moved
        } else {
            $newSlots += (New-TaskWatcherSlotState -ToolId $nid)
        }
    }

    # CPU 快照同样按 pid 处理：换了槽位后旧的 pid 快照留在原位会造成首次增量失真，
    # 直接清空（下次巡检重新建立基线，代价只是漏一拍的 CPU 差值）。
    $State.Slots = @($newSlots)
    $State.CpuSnapshots = @{}
    $State.ToolIds = @($newIds)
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

function Test-TaskWatcherBrowserProcessName {
    <# 判定进程名是否属于浏览器/独立爬虫浏览器宿主。 #>
    param([AllowNull()][string]$Name = '')
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    $norm = $Name.Trim().ToLowerInvariant()
    if ($norm.EndsWith('.exe')) { $norm = $norm.Substring(0, $norm.Length - 4) }
    return ($norm -in @('msedge', 'chrome', 'chromium', 'firefox', 'brave', 'opera', 'vivaldi', 'arc', 'iexplore', 'msedgewebview2'))
}

function Test-TaskWatcherExcludedExternalSubtreeName {
    <#
      非浏览器桌面应用（如 DSH / WorkBuddy）在 tree 模式下，排除由外部 MCP 工具派生的常驻浏览器/爬虫守护子树
      （例如 scrapling-mcp -> patchright -> chrome GPU 进程常驻 4%+ CPU 造成空闲误报）。
    #>
    param([AllowNull()][string]$Name = '')
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    $norm = $Name.Trim().ToLowerInvariant()
    if ($norm.EndsWith('.exe')) { $norm = $norm.Substring(0, $norm.Length - 4) }
    if ($norm -in @('chrome', 'msedge', 'chromium', 'firefox', 'brave', 'opera', 'vivaldi', 'arc', 'scrapling-mcp', 'playwright')) {
        return $true
    }
    return $false
}

function Get-TaskWatcherProcessSubtreePids {
    <#
      以 RootPid 为根，按 ParentPid 关系展开整棵子进程树（含根自身）。
      当 ExcludeExternalBrowserSubtrees=$true 且根进程本身不是浏览器时，
      剪枝跳过外部浏览器/MCP 爬虫守护子进程及其整个后代子树。
    #>
    param(
        [AllowNull()] $ProcessTable = $null,
        [int]$RootPid = 0,
        [bool]$ExcludeExternalBrowserSubtrees = $false
    )
    if ($RootPid -le 0) { return @() }
    $children = @{}
    $nameByPid = @{}
    foreach ($row in @($ProcessTable)) {
        if ($null -eq $row) { continue }
        $childId = [int]$row.Pid
        if ($childId -le 0) { continue }
        if ($row.PSObject.Properties['Name'] -and $null -ne $row.Name) {
            $nameByPid[$childId] = [string]$row.Name
        }
        $parentId = 0
        try { $parentId = [int]$row.ParentPid } catch { $parentId = 0 }
        if ($parentId -le 0) { continue }
        if (-not $children.ContainsKey($parentId)) { $children[$parentId] = @() }
        $children[$parentId] = @(@($children[$parentId]) + $childId)
    }
    $pruneExternal = $false
    if ($ExcludeExternalBrowserSubtrees) {
        $rootName = if ($nameByPid.ContainsKey($RootPid)) { [string]$nameByPid[$RootPid] } else { '' }
        if (-not (Test-TaskWatcherBrowserProcessName -Name $rootName)) {
            $pruneExternal = $true
        }
    }
    $seen = New-Object 'System.Collections.Generic.HashSet[int]'
    [void]$seen.Add($RootPid)
    $queue = New-Object System.Collections.Queue
    $queue.Enqueue($RootPid)
    while ($queue.Count -gt 0) {
        $current = [int]$queue.Dequeue()
        if (-not $children.ContainsKey($current)) { continue }
        foreach ($childId in @($children[$current])) {
            $cid = [int]$childId
            if ($pruneExternal -and $nameByPid.ContainsKey($cid)) {
                if (Test-TaskWatcherExcludedExternalSubtreeName -Name ([string]$nameByPid[$cid])) {
                    continue
                }
            }
            if ($seen.Add($cid)) { $queue.Enqueue($cid) }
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
        $subtree = @(Get-TaskWatcherProcessSubtreePids -ProcessTable $table -RootPid $anchor -ExcludeExternalBrowserSubtrees $true)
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

    $slotCount = [Math]::Max(4, [Math]::Max(@(if ($null -ne $ToolIds) { $ToolIds }).Count, $hwnds.Count))
    $scopes = @()
    for ($i = 0; $i -lt $slotCount; $i++) {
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

        $hasWebFlag = $false
        $isWebFlag = $false
        if ($null -ne $IsWebAppFlags) {
            $wf = @($IsWebAppFlags)
            if ($i -lt $wf.Count -and $null -ne $wf[$i]) {
                $hasWebFlag = $true
                $isWebFlag = [bool]$wf[$i]
            }
        }
        $effectiveIsWeb = if ($hasWebFlag) { $isWebFlag } else { ($toolId -eq 'gemini') }
        # 共享 Edge（未开隔离的 gemini WebApp）：窗口活着就按进程名聚合（既有语义，保持不变）
        $sharedBrowser = ($toolId -eq 'gemini' -and $effectiveIsWeb -and -not $GeminiIsolated)
        if ($sharedBrowser) {
            $scope.Mode = 'name'
            $scope.Reason = 'shared-window-alive'
        } elseif ($effectiveIsWeb) {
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
    $anchorCount = [Math]::Max(4, $scopes.Count)
    $anchors = @()
    for ($i = 0; $i -lt $anchorCount; $i++) {
        $aVal = 0
        if ($i -lt $scopes.Count -and [string]$scopes[$i].Mode -eq 'tree') { $aVal = [int]$scopes[$i].AnchorPid }
        $anchors += $aVal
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

function Get-AntigravityBrainDirectory {
    <# 返回 Antigravity 会话日志根目录（%USERPROFILE%\.gemini\antigravity\brain）。 #>
    $userHome = $env:USERPROFILE
    if ([string]::IsNullOrWhiteSpace($userHome)) {
        try { $userHome = [Environment]::GetFolderPath('UserProfile') } catch { $userHome = '' }
    }
    if ([string]::IsNullOrWhiteSpace($userHome)) { return '' }
    return [System.IO.Path]::Combine($userHome, '.gemini', 'antigravity', 'brain')
}

function Test-AntigravityTranscriptIsUserConversation {
    <# 首行 source=USER_EXPLICIT 才视为主对话；subagent（SYSTEM_MESSAGE）直接忽略。文件尚空返回 $null 以便下拍重试。 #>
    param([Parameter(Mandatory = $true)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not [System.IO.File]::Exists($Path)) { return $null }
    $fs = $null
    $sr = $null
    try {
        $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
        if ($fs.Length -le 0) { return $null }
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
        $firstLine = $sr.ReadLine()
        if ([string]::IsNullOrWhiteSpace($firstLine)) { return $null }
        return ($firstLine -match '"source"\s*:\s*"USER_EXPLICIT"')
    } catch {
        return $null
    } finally {
        if ($null -ne $sr) { try { $sr.Dispose() } catch { } }
        elseif ($null -ne $fs) { try { $fs.Dispose() } catch { } }
    }
}

function Read-AntigravityTranscriptAppendedLines {
    <#
      只读共享模式（ReadWrite | Delete）增量读取 transcript.jsonl，绝不锁住 Antigravity 写入。
      只解码到最后一个 0x0A（\n）字节，避免 EOF 半行撕裂；文件被截断时自动重置到偏移 0。
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [long]$StartOffset = 0,
        [int]$MaxTailBytes = 0
    )
    $empty = [PSCustomObject]@{ Lines = @(); NextOffset = [long]$StartOffset }
    if ([string]::IsNullOrWhiteSpace($Path) -or -not [System.IO.File]::Exists($Path)) { return $empty }
    $fs = $null
    try {
        $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
        $len = [long]$fs.Length
        $offset = $StartOffset
        if ($offset -lt 0 -or $len -lt $offset) { $offset = 0L }
        if ($MaxTailBytes -gt 0 -and ($len - $offset) -gt [long]$MaxTailBytes) {
            $offset = $len - [long]$MaxTailBytes
        }
        if ($len -le $offset) {
            return [PSCustomObject]@{ Lines = @(); NextOffset = $len }
        }
        $toRead = [int]([Math]::Min([long]4194304, $len - $offset))
        $buf = New-Object byte[] $toRead
        [void]$fs.Seek($offset, [System.IO.SeekOrigin]::Begin)
        $readTotal = 0
        while ($readTotal -lt $toRead) {
            $n = $fs.Read($buf, $readTotal, $toRead - $readTotal)
            if ($n -le 0) { break }
            $readTotal += $n
        }
        if ($readTotal -le 0) {
            return [PSCustomObject]@{ Lines = @(); NextOffset = $offset }
        }
        $lastNl = -1
        for ($idx = $readTotal - 1; $idx -ge 0; $idx--) {
            if ($buf[$idx] -eq 0x0A) { $lastNl = $idx; break }
        }
        if ($lastNl -lt 0) {
            if ($MaxTailBytes -gt 0 -and $readTotal -eq $toRead) {
                return [PSCustomObject]@{ Lines = @(); NextOffset = ($offset + [long]$readTotal) }
            }
            return [PSCustomObject]@{ Lines = @(); NextOffset = $offset }
        }
        $decodeLen = $lastNl + 1
        $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $decodeLen)
        if ($MaxTailBytes -gt 0 -and $offset -gt 0) {
            $firstNl = $text.IndexOf("`n")
            if ($firstNl -ge 0) {
                $text = $text.Substring($firstNl + 1)
            } else {
                $text = ''
            }
        }
        $lines = @()
        foreach ($rawLine in ($text -split "`r?`n")) {
            if (-not [string]::IsNullOrWhiteSpace($rawLine)) { $lines += $rawLine }
        }
        return [PSCustomObject]@{
            Lines      = @($lines)
            NextOffset = ($offset + [long]$decodeLen)
        }
    } catch {
        return $empty
    } finally {
        if ($null -ne $fs) { try { $fs.Dispose() } catch { } }
    }
}

function Get-AntigravityAskQuestionPreview {
    <# 从 ask_question tool_calls 提取首个问题文本，兼容数组对象与 JSON 字符串两种序列化形态。 #>
    param(
        [AllowNull()][array]$ToolCalls = @(),
        [AllowNull()][string]$FallbackContent = ''
    )
    $rawText = ''
    foreach ($tc in @($ToolCalls)) {
        if ($null -eq $tc) { continue }
        $tName = if ($tc.PSObject.Properties['name'] -and $null -ne $tc.name) { [string]$tc.name } else { '' }
        if ($tName -ne 'ask_question') { continue }
        $tcArgs = $null
        if ($tc.PSObject.Properties['args'] -and $null -ne $tc.args) { $tcArgs = $tc.args }
        elseif ($tc.PSObject.Properties['arguments'] -and $null -ne $tc.arguments) { $tcArgs = $tc.arguments }
        if ($null -eq $tcArgs) { continue }
        if ($tcArgs -is [string]) {
            try { $tcArgs = ([string]$tcArgs) | ConvertFrom-Json } catch { }
        }
        if ($null -ne $tcArgs -and $tcArgs.PSObject.Properties['questions'] -and $null -ne $tcArgs.questions) {
            $qVal = $tcArgs.questions
            if ($qVal -is [string]) {
                $trimmedQ = $qVal.Trim()
                if ($trimmedQ.StartsWith('[') -or $trimmedQ.StartsWith('{')) {
                    try { $qVal = $trimmedQ | ConvertFrom-Json } catch { }
                }
            }
            if ($qVal -is [string]) {
                if (-not [string]::IsNullOrWhiteSpace($qVal)) { $rawText = $qVal; break }
            } else {
                foreach ($qItem in @($qVal)) {
                    if ($null -eq $qItem) { continue }
                    if ($qItem -is [string]) {
                        if (-not [string]::IsNullOrWhiteSpace($qItem)) { $rawText = $qItem; break }
                    } else {
                        foreach ($k in @('question', 'prompt', 'title', 'text')) {
                            if ($qItem.PSObject.Properties[$k] -and -not [string]::IsNullOrWhiteSpace([string]$qItem.$k)) {
                                $rawText = [string]$qItem.$k
                                break
                            }
                        }
                        if (-not [string]::IsNullOrWhiteSpace($rawText)) { break }
                    }
                }
            }
        }
        if ([string]::IsNullOrWhiteSpace($rawText) -and $null -ne $tcArgs -and $tcArgs.PSObject.Properties['question'] -and -not [string]::IsNullOrWhiteSpace([string]$tcArgs.question)) {
            $rawText = [string]$tcArgs.question
        }
        if (-not [string]::IsNullOrWhiteSpace($rawText)) { break }
    }
    if ([string]::IsNullOrWhiteSpace($rawText)) { $rawText = $FallbackContent }
    return (Format-TaskWatcherPreviewText -Text $rawText -MaxLength 60)
}

function ConvertFrom-AntigravityTranscriptLine {
    <#
      轻量解析 Antigravity transcript.jsonl 单行：
        - 常规解析 USER_INPUT / PLANNER_RESPONSE / SYSTEM_MESSAGE / ERROR_MESSAGE；
        - 仅对携带后台任务/子代理生命周期标记的 GENERIC 行反序列化，跳过 99% 大体积工具输出；
        - 识别 IsDaemon=true 守护命令、后台任务启停、invoke_subagent / send_message 子代理等待与空思考崩溃态。
    #>
    param([AllowNull()][string]$Line = '')
    if ([string]::IsNullOrWhiteSpace($Line)) { return $null }
    $isCoreType = ($Line -match '"type"\s*:\s*"(USER_INPUT|PLANNER_RESPONSE|SYSTEM_MESSAGE|ERROR_MESSAGE)"')
    $isAsyncGeneric = $false
    if (-not $isCoreType) {
        if ($Line -match '"type"\s*:\s*"GENERIC"' -and (
                $Line -match 'Tool is running as a background task with task id:' -or
                $Line -match 'Created the following subagent:' -or
                $Line -match 'Message sent to \\"' -or
                $Line -match 'Status:\\s*(DONE|FAILED|CANCELED|CANCELLED|ERROR|STOPPED)' -or
                $Line -match '(was |has been )?(killed|canceled|cancelled|stopped)'
            )) {
            $isAsyncGeneric = $true
        } else {
            return $null
        }
    }
    try {
        $obj = $Line | ConvertFrom-Json
        if ($null -eq $obj) { return $null }
        $src = if ($obj.PSObject.Properties['source'] -and $null -ne $obj.source) { [string]$obj.source } else { '' }
        $typ = if ($obj.PSObject.Properties['type'] -and $null -ne $obj.type) { [string]$obj.type } else { '' }
        $st = if ($obj.PSObject.Properties['status'] -and $null -ne $obj.status) { [string]$obj.status } else { '' }
        if ($typ -notin @('USER_INPUT', 'PLANNER_RESPONSE', 'SYSTEM_MESSAGE', 'ERROR_MESSAGE', 'GENERIC')) { return $null }

        $stepIdx = -1
        if ($obj.PSObject.Properties['step_index'] -and $null -ne $obj.step_index) {
            try { $stepIdx = [int]$obj.step_index } catch { $stepIdx = -1 }
        }

        $createdUtc = $null
        if ($obj.PSObject.Properties['created_at'] -and -not [string]::IsNullOrWhiteSpace([string]$obj.created_at)) {
            $dtoOut = [DateTimeOffset]::MinValue
            $styles = [System.Globalization.DateTimeStyles]([System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal)
            if ([DateTimeOffset]::TryParse([string]$obj.created_at, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$dtoOut)) {
                $createdUtc = $dtoOut.UtcDateTime
            }
        }

        $contentStr = ''
        $hasContentProp = $false
        if ($obj.PSObject.Properties['content']) {
            $hasContentProp = $true
            if ($null -ne $obj.content) { $contentStr = [string]$obj.content }
        }

        $rawTcCount = 0
        $toolNames = @()
        $daemonCallStepIndices = @()
        $killedTaskIds = @()
        $killedSubagentIds = @()
        $killAllSubagents = $false
        if ($typ -eq 'PLANNER_RESPONSE' -and $obj.PSObject.Properties['tool_calls'] -and $null -ne $obj.tool_calls) {
            $tcArr = @($obj.tool_calls)
            $rawTcCount = $tcArr.Count
            for ($tci = 0; $tci -lt $tcArr.Count; $tci++) {
                $tc = $tcArr[$tci]
                if ($null -eq $tc) { continue }
                $tName = ''
                if ($tc.PSObject.Properties['name'] -and -not [string]::IsNullOrWhiteSpace([string]$tc.name)) {
                    $tName = [string]$tc.name
                    $toolNames += $tName
                }
                $tcArgs = $null
                if ($tc.PSObject.Properties['args'] -and $null -ne $tc.args) { $tcArgs = $tc.args }
                elseif ($tc.PSObject.Properties['arguments'] -and $null -ne $tc.arguments) { $tcArgs = $tc.arguments }
                if ($null -ne $tcArgs) {
                    if ($tcArgs.PSObject.Properties['IsDaemon'] -and $null -ne $tcArgs.IsDaemon) {
                        $daemonVal = ([string]$tcArgs.IsDaemon).Trim().Trim('"').ToLowerInvariant()
                        if ($daemonVal -eq 'true' -and $stepIdx -ge 0) {
                            $daemonCallStepIndices += ($stepIdx + 1 + $tci)
                        }
                    }
                    if ($tName -eq 'manage_task' -and $tcArgs.PSObject.Properties['Action'] -and $tcArgs.PSObject.Properties['TaskId']) {
                        $act = ([string]$tcArgs.Action).Trim().Trim('"').ToLowerInvariant()
                        $tidArg = ([string]$tcArgs.TaskId).Trim().Trim('"')
                        if ($act -eq 'kill' -and -not [string]::IsNullOrWhiteSpace($tidArg)) {
                            $killedTaskIds += $tidArg
                        }
                    }
                    if ($tName -eq 'manage_subagents' -and $tcArgs.PSObject.Properties['Action']) {
                        $sAct = ([string]$tcArgs.Action).Trim().Trim('"').ToLowerInvariant()
                        if ($sAct -eq 'kill_all') {
                            $killAllSubagents = $true
                        } elseif ($sAct -eq 'kill' -and $tcArgs.PSObject.Properties['ConversationIds'] -and $null -ne $tcArgs.ConversationIds) {
                            $rawCids = if ($tcArgs.ConversationIds -is [System.Array]) { ($tcArgs.ConversationIds -join ' ') } else { [string]$tcArgs.ConversationIds }
                            foreach ($cm in [regex]::Matches($rawCids, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')) {
                                $killedSubagentIds += $cm.Value
                            }
                        }
                    }
                }
            }
        }

        $onlyAskQuestion = ($rawTcCount -gt 0 -and $toolNames.Count -eq $rawTcCount)
        if ($onlyAskQuestion) {
            foreach ($tn in $toolNames) {
                if ($tn -ne 'ask_question') { $onlyAskQuestion = $false; break }
            }
        }

        # 真实 Antigravity 思考崩溃/中途异常行（有 model/thinking 字段但完全无文本输出且无 tool_calls）绝非正常完工答复
        $hasModelMeta = ($obj.PSObject.Properties['model'] -or $obj.PSObject.Properties['thinking'])
        $emptyThinkingOnly = ($typ -eq 'PLANNER_RESPONSE' -and $rawTcCount -eq 0 -and $hasModelMeta -and [string]::IsNullOrWhiteSpace($contentStr))
        $isComplete = ($typ -eq 'PLANNER_RESPONSE' -and $st -eq 'DONE' -and -not $emptyThinkingOnly -and ($rawTcCount -eq 0 -or $onlyAskQuestion))
        $previewStr = ''
        if ($isComplete) {
            if ($onlyAskQuestion) {
                $tcForPreview = if ($obj.PSObject.Properties['tool_calls'] -and $null -ne $obj.tool_calls) { @($obj.tool_calls) } else { @() }
                $previewStr = Get-AntigravityAskQuestionPreview -ToolCalls $tcForPreview -FallbackContent $contentStr
            } else {
                $previewStr = Format-TaskWatcherPreviewText -Text $contentStr -MaxLength 60
            }
        }

        $asyncKind = ''
        $asyncId = ''
        $resolvedTaskIds = @()
        $resolvedSubagentIds = @()
        $isCancelOnlyNotice = $false

        if ($typ -eq 'GENERIC') {
            if ($st -eq 'RUNNING' -and $contentStr -match 'Tool is running as a background task with task id:\s*([^\s"''<>]+)') {
                $asyncKind = 'TaskStarted'
                $asyncId = [string]$Matches[1]
            } elseif ($st -eq 'DONE' -and $contentStr -match 'Created the following subagent:[\s\S]*?"conversationId"\s*:\s*"([^"]+)"') {
                $asyncKind = 'SubagentPending'
                $asyncId = [string]$Matches[1]
            } elseif ($st -eq 'DONE' -and $contentStr -match 'Message sent to "([^"]+)"') {
                $asyncKind = 'SubagentPending'
                $asyncId = [string]$Matches[1]
            } elseif ($contentStr -match 'Task:\s*([^\r\n]+?)[\r\n]+Status:\s*(DONE|FAILED|CANCELED|CANCELLED|ERROR|STOPPED)') {
                $asyncKind = 'TaskResolved'
                $asyncId = ([string]$Matches[1]).Trim()
            } elseif ($contentStr -match 'Task "([^"]+)"\s+(?:was |has been )?(?:killed|canceled|cancelled|stopped)') {
                $asyncKind = 'TaskResolved'
                $asyncId = ([string]$Matches[1]).Trim()
            } else {
                return $null
            }
        } elseif ($typ -eq 'SYSTEM_MESSAGE' -and -not [string]::IsNullOrWhiteSpace($contentStr)) {
            $stillRunningSet = @{}
            foreach ($rm in [regex]::Matches($contentStr, 'Task id "([^"]+)"\s+is still running')) {
                $stillRunningSet[$rm.Groups[1].Value] = $true
            }
            foreach ($bm in [regex]::Matches($contentStr, 'sender=([^\s\]]+)[^\r\n]*?content=([^\r\n]+)')) {
                $bSnd = $bm.Groups[1].Value
                $bCnt = $bm.Groups[2].Value
                if ($bCnt -match 'is still running') {
                    $stillRunningSet[$bSnd] = $true
                }
            }
            foreach ($tm in [regex]::Matches($contentStr, 'Task id "([^"]+)"\s+(?:finished|was canceled|was cancelled|failed|exited|completed|timed out)')) {
                $tidDone = $tm.Groups[1].Value
                if (-not $stillRunningSet.ContainsKey($tidDone)) { $resolvedTaskIds += $tidDone }
            }
            foreach ($sm in [regex]::Matches($contentStr, 'sender=([^\s\]]+)')) {
                $snd = $sm.Groups[1].Value
                if ([string]::IsNullOrWhiteSpace($snd) -or $snd -eq 'system') { continue }
                if ($snd -like '*/task-*') {
                    if (-not $stillRunningSet.ContainsKey($snd) -and ($resolvedTaskIds -notcontains $snd)) {
                        $resolvedTaskIds += $snd
                    }
                } else {
                    if ($resolvedSubagentIds -notcontains $snd) { $resolvedSubagentIds += $snd }
                }
            }
            $hasLowCancel = ($contentStr -match 'priority=MESSAGE_PRIORITY_LOW' -and $contentStr -match 'was cancel(?:ed|led)')
            $hasHighMsg = ($contentStr -match 'priority=MESSAGE_PRIORITY_HIGH')
            if ($hasLowCancel -and -not $hasHighMsg) { $isCancelOnlyNotice = $true }
        }

        return [PSCustomObject]@{
            StepIndex             = $stepIdx
            Source                = $src
            Type                  = $typ
            Status                = $st
            ToolCallCount         = $rawTcCount
            ToolNames             = @($toolNames)
            OnlyAskQuestion       = [bool]$onlyAskQuestion
            CreatedUtc            = $createdUtc
            IsTurnComplete        = [bool]$isComplete
            HasContentProp        = [bool]$hasContentProp
            Preview               = [string]$previewStr
            DaemonCallStepIndices = @($daemonCallStepIndices)
            KilledTaskIds         = @($killedTaskIds)
            KilledSubagentIds     = @($killedSubagentIds)
            KillAllSubagents      = [bool]$killAllSubagents
            AsyncKind             = $asyncKind
            AsyncId               = $asyncId
            ResolvedTaskIds       = @($resolvedTaskIds)
            ResolvedSubagentIds   = @($resolvedSubagentIds)
            IsCancelOnlyNotice    = [bool]$isCancelOnlyNotice
        }
    } catch {
        return $null
    }
}

function Initialize-AntigravityEntryAsyncFields {
    <# 确保对话跟踪条目包含异步后台任务/子代理跟踪字段（兼容旧调用方构造的对象）。 #>
    param([Parameter(Mandatory = $true)] $Entry)
    if (-not $Entry.PSObject.Properties['AwaitingAsync']) {
        $Entry | Add-Member -NotePropertyName 'AwaitingAsync' -NotePropertyValue $false -Force
    }
    if (-not $Entry.PSObject.Properties['PendingAsyncTasks'] -or $null -eq $Entry.PendingAsyncTasks) {
        $Entry | Add-Member -NotePropertyName 'PendingAsyncTasks' -NotePropertyValue @{} -Force
    }
    if (-not $Entry.PSObject.Properties['PendingSubagents'] -or $null -eq $Entry.PendingSubagents) {
        $Entry | Add-Member -NotePropertyName 'PendingSubagents' -NotePropertyValue @{} -Force
    }
    if (-not $Entry.PSObject.Properties['DaemonStepIndices'] -or $null -eq $Entry.DaemonStepIndices) {
        $Entry | Add-Member -NotePropertyName 'DaemonStepIndices' -NotePropertyValue @{} -Force
    }
}

function Update-AntigravityConversationEntryFromLines {
    param(
        [Parameter(Mandatory = $true)] $Entry,
        [AllowEmptyCollection()][array]$Lines = @(),
        [datetime]$NowUtc = ([DateTime]::UtcNow),
        [double]$BusyMinSeconds = 15,
        [bool]$Muted = $false,
        [bool]$EmitCompletions = $true
    )
    Initialize-AntigravityEntryAsyncFields -Entry $Entry
    $emitted = @()
    foreach ($ln in @($Lines)) {
        $ev = ConvertFrom-AntigravityTranscriptLine -Line ([string]$ln)
        if ($null -eq $ev) { continue }
        $stepTime = if ($null -ne $ev.CreatedUtc) { [datetime]$ev.CreatedUtc } else { $NowUtc }
        $Entry.LastActivityUtc = $stepTime

        if ($ev.Type -eq 'USER_INPUT' -and $ev.Source -eq 'USER_EXPLICIT') {
            $Entry.InTurn = $true
            $Entry.AwaitingAsync = $false
            $Entry.TurnStartUtc = $stepTime
            $Entry.LastUserTurnStartUtc = $stepTime
            $Entry.EmittedForCurrentUserTurn = $false
            $Entry.PendingAsyncTasks = @{}
            $Entry.PendingSubagents = @{}
            $Entry.DaemonStepIndices = @{}
        } elseif ($ev.Type -eq 'GENERIC') {
            if ($ev.AsyncKind -eq 'TaskStarted' -and -not [string]::IsNullOrWhiteSpace([string]$ev.AsyncId)) {
                $isDaemonStep = ($ev.StepIndex -ge 0 -and $Entry.DaemonStepIndices.ContainsKey([int]$ev.StepIndex))
                if (-not $isDaemonStep) {
                    $Entry.PendingAsyncTasks[[string]$ev.AsyncId] = $stepTime
                }
            } elseif ($ev.AsyncKind -eq 'SubagentPending' -and -not [string]::IsNullOrWhiteSpace([string]$ev.AsyncId)) {
                $Entry.PendingSubagents[[string]$ev.AsyncId] = $stepTime
            } elseif ($ev.AsyncKind -eq 'TaskResolved' -and -not [string]::IsNullOrWhiteSpace([string]$ev.AsyncId)) {
                if ($Entry.PendingAsyncTasks.ContainsKey([string]$ev.AsyncId)) {
                    [void]$Entry.PendingAsyncTasks.Remove([string]$ev.AsyncId)
                }
            }
        } elseif ($ev.Type -eq 'SYSTEM_MESSAGE') {
            $resolvedTracked = $false
            foreach ($rt in @($ev.ResolvedTaskIds)) {
                if (-not [string]::IsNullOrWhiteSpace([string]$rt) -and $Entry.PendingAsyncTasks.ContainsKey([string]$rt)) {
                    [void]$Entry.PendingAsyncTasks.Remove([string]$rt)
                    $resolvedTracked = $true
                }
            }
            foreach ($rs in @($ev.ResolvedSubagentIds)) {
                if (-not [string]::IsNullOrWhiteSpace([string]$rs) -and $Entry.PendingSubagents.ContainsKey([string]$rs)) {
                    [void]$Entry.PendingSubagents.Remove([string]$rs)
                    $resolvedTracked = $true
                }
            }
            if ([bool]$Entry.AwaitingAsync) {
                $Entry.AwaitingAsync = $false
                $Entry.InTurn = $true
            } elseif (-not [bool]$Entry.InTurn) {
                # 守护进程已取消的 LOW 噪音且不属于等待中的任务：绝不凭空开启新回合
                if ([bool]$ev.IsCancelOnlyNotice -and -not $resolvedTracked) {
                    continue
                }
                $resumeFromUser = ($null -ne $Entry.LastUserTurnStartUtc -and -not [bool]$Entry.EmittedForCurrentUserTurn -and ($stepTime - [datetime]$Entry.LastUserTurnStartUtc).TotalMinutes -le 30.0)
                $Entry.TurnStartUtc = if ($resumeFromUser) { [datetime]$Entry.LastUserTurnStartUtc } else { $stepTime }
                $Entry.InTurn = $true
            }
        } elseif ($ev.Type -eq 'ERROR_MESSAGE') {
            # 异常提示本身绝不视作任务完成；保留当前状态以便自动重试衔接
            continue
        } elseif ($ev.Type -eq 'PLANNER_RESPONSE') {
            foreach ($dIdx in @($ev.DaemonCallStepIndices)) {
                $Entry.DaemonStepIndices[[int]$dIdx] = $true
            }
            foreach ($kt in @($ev.KilledTaskIds)) {
                if ($Entry.PendingAsyncTasks.ContainsKey([string]$kt)) { [void]$Entry.PendingAsyncTasks.Remove([string]$kt) }
            }
            if ([bool]$ev.KillAllSubagents) {
                $Entry.PendingSubagents = @{}
            } else {
                foreach ($ks in @($ev.KilledSubagentIds)) {
                    if ($Entry.PendingSubagents.ContainsKey([string]$ks)) { [void]$Entry.PendingSubagents.Remove([string]$ks) }
                }
            }

            if ([bool]$ev.IsTurnComplete) {
                # 清理超过 2 小时的孤儿异步任务记录（防永不回包的漏网任务永久静音）
                foreach ($pk in @($Entry.PendingAsyncTasks.Keys)) {
                    try {
                        if (($stepTime - [datetime]$Entry.PendingAsyncTasks[$pk]).TotalHours -gt 2.0) {
                            [void]$Entry.PendingAsyncTasks.Remove($pk)
                        }
                    } catch { [void]$Entry.PendingAsyncTasks.Remove($pk) }
                }
                foreach ($sk in @($Entry.PendingSubagents.Keys)) {
                    try {
                        if (($stepTime - [datetime]$Entry.PendingSubagents[$sk]).TotalHours -gt 2.0) {
                            [void]$Entry.PendingSubagents.Remove($sk)
                        }
                    } catch { [void]$Entry.PendingSubagents.Remove($sk) }
                }

                $hasPendingAsync = ($Entry.PendingAsyncTasks.Count -gt 0 -or $Entry.PendingSubagents.Count -gt 0)
                if ($hasPendingAsync -and -not [bool]$ev.OnlyAskQuestion) {
                    # 后台命令/子代理仍在运行：该空工具回复仅为「等待中」阶段汇报，保持 Busy 且保留原始 TurnStartUtc，绝不误报完成！
                    $Entry.AwaitingAsync = $true
                    if (-not [bool]$Entry.InTurn) {
                        $Entry.InTurn = $true
                        if ($null -eq $Entry.TurnStartUtc -and $null -ne $Entry.LastUserTurnStartUtc) {
                            $Entry.TurnStartUtc = [datetime]$Entry.LastUserTurnStartUtc
                        }
                    }
                    continue
                }

                if ([bool]$Entry.InTurn -and $null -ne $Entry.TurnStartUtc) {
                    $durSec = [int][Math]::Round(($stepTime - [datetime]$Entry.TurnStartUtc).TotalSeconds)
                    if ($durSec -lt 1) { $durSec = 1 }
                    $Entry.InTurn = $false
                    $Entry.AwaitingAsync = $false
                    $evKind = if ([bool]$ev.OnlyAskQuestion) { 'NeedsInput' } else { 'Done' }
                    $durPassed = ($evKind -eq 'NeedsInput') -or ($durSec -ge $BusyMinSeconds)
                    if ($EmitCompletions -and -not $Muted -and $durPassed) {
                        $Entry.EmittedForCurrentUserTurn = $true
                        $emitted += [PSCustomObject]@{
                            ConversationId = [string]$Entry.ConversationId
                            DurationSec    = [int]$durSec
                            DoneUtc        = $stepTime
                            EventKind      = $evKind
                            Preview        = [string]$ev.Preview
                        }
                    }
                } else {
                    $Entry.InTurn = $false
                    $Entry.AwaitingAsync = $false
                }
            }
        }
    }
    return @($emitted)
}

function Invoke-AntigravityTranscriptPoll {
    <#
      增量轮询 Antigravity 本地 transcript.jsonl，基于确定性结构化回合事件产出完成通知：
        - 首次启动基线化当前文件偏移，绝不回放历史完成事件；
        - 自动识别并永久跳过 subagent 会话（首行非 USER_EXPLICIT）；
        - 后台任务等待/唤醒（SYSTEM_MESSAGE）与用户回合累计耗时衔接；
        - 对未产生新完成事件的纯界面/渲染 CPU 波动保持绝对零误报。
    #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [AllowNull()][string]$BrainDir = '',
        [datetime]$NowUtc = ([DateTime]::UtcNow),
        [double]$BusyMinSeconds = 15,
        [bool]$Muted = $false
    )
    $empty = [PSCustomObject]@{ AnyInTurn = $false; Completions = @() }
    if ($null -eq $State -or [string]::IsNullOrWhiteSpace($BrainDir) -or -not [System.IO.Directory]::Exists($BrainDir)) {
        return $empty
    }

    $tracker = $null
    if ($State.PSObject.Properties['AntigravityTranscriptTracker']) { $tracker = $State.AntigravityTranscriptTracker }
    if ($null -eq $tracker -or -not ($tracker -is [System.Collections.IDictionary]) -or [string]$tracker['BrainDir'] -ne $BrainDir) {
        $tracker = @{
            Initialized = $false
            BrainDir    = $BrainDir
            Files       = @{}
        }
        $State.AntigravityTranscriptTracker = $tracker
    }

    $filesMap = $tracker['Files']
    $isInit = [bool]$tracker['Initialized']
    $completions = @()

    $convDirs = @()
    try { $convDirs = @([System.IO.Directory]::EnumerateDirectories($BrainDir)) } catch { $convDirs = @() }

    foreach ($dir in $convDirs) {
        $tPath = [System.IO.Path]::Combine($dir, '.system_generated', 'logs', 'transcript.jsonl')
        if (-not [System.IO.File]::Exists($tPath)) { continue }
        $fi = $null
        try { $fi = New-Object System.IO.FileInfo($tPath) } catch { continue }
        $curLen = [long]$fi.Length
        $convId = [System.IO.Path]::GetFileName($dir)

        if (-not $filesMap.ContainsKey($tPath)) {
            $entry = [PSCustomObject]@{
                ConversationId            = $convId
                Path                      = $tPath
                Offset                    = if (-not $isInit) { $curLen } else { 0L }
                IsSubagent                = $null
                InTurn                    = $false
                AwaitingAsync             = $false
                TurnStartUtc              = $null
                LastUserTurnStartUtc      = $null
                EmittedForCurrentUserTurn = $false
                PendingAsyncTasks         = @{}
                PendingSubagents          = @{}
                DaemonStepIndices         = @{}
                LastActivityUtc           = [datetime]$fi.LastWriteTimeUtc
            }
            $filesMap[$tPath] = $entry

            if (-not $isInit) {
                # 启动基线：15 分钟内活跃的用户对话尝试从末尾 64KB 恢复进行中的回合状态（不补发历史完成）
                if (($NowUtc - [datetime]$fi.LastWriteTimeUtc).TotalMinutes -le 15.0 -and $curLen -gt 0) {
                    $isUser = Test-AntigravityTranscriptIsUserConversation -Path $tPath
                    if ($null -ne $isUser) {
                        $entry.IsSubagent = (-not [bool]$isUser)
                        if (-not [bool]$entry.IsSubagent) {
                            $tail = Read-AntigravityTranscriptAppendedLines -Path $tPath -StartOffset 0L -MaxTailBytes 524288
                            [void](Update-AntigravityConversationEntryFromLines -Entry $entry -Lines $tail.Lines -NowUtc $NowUtc -BusyMinSeconds $BusyMinSeconds -Muted $Muted -EmitCompletions $false)
                            $entry.Offset = [long]$tail.NextOffset
                        }
                    }
                }
                continue
            }
        }

        $entry = $filesMap[$tPath]
        if ([bool]$entry.IsSubagent -eq $true) {
            $entry.Offset = $curLen
            continue
        }
        if ($curLen -eq [long]$entry.Offset) { continue }

        if ($null -eq $entry.IsSubagent) {
            $isUser = Test-AntigravityTranscriptIsUserConversation -Path $tPath
            if ($null -eq $isUser) { continue }
            $entry.IsSubagent = (-not [bool]$isUser)
            if ([bool]$entry.IsSubagent) {
                $entry.Offset = $curLen
                continue
            }
        }

        $entry.LastActivityUtc = $NowUtc
        # 增量读取新写入的完整 JSONL 行（单次超过 4MB 时分片追平）
        $guard = 0
        while ($guard -lt 8) {
            $guard++
            $chunk = Read-AntigravityTranscriptAppendedLines -Path $tPath -StartOffset ([long]$entry.Offset)
            if ([long]$chunk.NextOffset -eq [long]$entry.Offset) { break }
            $entry.Offset = [long]$chunk.NextOffset
            if (@($chunk.Lines).Count -gt 0) {
                $doneNow = @(Update-AntigravityConversationEntryFromLines -Entry $entry -Lines $chunk.Lines -NowUtc $NowUtc -BusyMinSeconds $BusyMinSeconds -Muted $Muted -EmitCompletions $true)
                if ($doneNow.Count -gt 0) { $completions += $doneNow }
            }
            if ([long]$entry.Offset -ge $curLen) { break }
        }
    }

    $tracker['Initialized'] = $true

    $anyInTurn = $false
    foreach ($entry in $filesMap.Values) {
        if ($null -eq $entry -or [bool]$entry.IsSubagent -eq $true) { continue }
        if ([bool]$entry.InTurn) {
            if (($NowUtc - [datetime]$entry.LastActivityUtc).TotalHours -le 4.0) {
                $anyInTurn = $true
                break
            } else {
                $entry.InTurn = $false
            }
        }
    }

    return [PSCustomObject]@{
        AnyInTurn   = [bool]$anyInTurn
        Completions = @($completions)
    }
}

function Get-DshProjCacheDirectory {
    <# 返回 DeepSeek Harness 会话投影缓存目录（%USERPROFILE%\.dsh\storages\session_projcache\sessions）。 #>
    $userHome = $env:USERPROFILE
    if ([string]::IsNullOrWhiteSpace($userHome)) {
        try { $userHome = [Environment]::GetFolderPath('UserProfile') } catch { $userHome = '' }
    }
    if ([string]::IsNullOrWhiteSpace($userHome)) { return '' }
    return [System.IO.Path]::Combine($userHome, '.dsh', 'storages', 'session_projcache', 'sessions')
}

function Read-SharedTextFileUtf8 {
    <# 以 ReadWrite | Delete 共享只读方式读取文本文件，绝不阻塞宿主进程写入或替换。 #>
    param([Parameter(Mandatory = $true)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not [System.IO.File]::Exists($Path)) { return $null }
    $fs = $null
    $sr = $null
    try {
        $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
        if ($fs.Length -le 0) { return '' }
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
        return $sr.ReadToEnd()
    } catch {
        return $null
    } finally {
        if ($null -ne $sr) { try { $sr.Dispose() } catch { } }
        elseif ($null -ne $fs) { try { $fs.Dispose() } catch { } }
    }
}

function ConvertFrom-DshSessionProjCacheJson {
    <#
      解析 DSH session_projcache 单会话 JSON（record.rows）：
        - turnBoundary.val.openTurnStartSeq / approvalState.val.turnOpen -> 当前回合是否进行中；
        - turnBoundary.val.lastTurn / sessionStats.val.turns -> 已进入/完成回合序号；
        - subagentTiming.val.descriptorSeen -> 标记是否为 DSH 子代理会话（直接忽略）；
        - subagentTiming.val.pendingTurnStart / sessionListMetadata.val.lastPromptAt -> 回合起止时间；
        - timeContext.val.lastMessageTime -> 最近一条消息时间戳（结合新鲜度拦截冷读旧缓存）。
    #>
    param([AllowNull()][string]$JsonText = '')
    if ([string]::IsNullOrWhiteSpace($JsonText)) { return $null }
    try {
        $obj = $JsonText | ConvertFrom-Json
        if ($null -eq $obj -or -not $obj.PSObject.Properties['record'] -or $null -eq $obj.record) { return $null }
        if (-not $obj.record.PSObject.Properties['rows'] -or $null -eq $obj.record.rows) { return $null }
        $rows = $obj.record.rows

        $isSubagent = $false
        $pendingTurnStartMs = 0L
        if ($rows.PSObject.Properties['subagentTiming'] -and $null -ne $rows.subagentTiming -and $rows.subagentTiming.PSObject.Properties['val'] -and $null -ne $rows.subagentTiming.val) {
            $stVal = $rows.subagentTiming.val
            if ($stVal.PSObject.Properties['descriptorSeen'] -and [bool]$stVal.descriptorSeen) { $isSubagent = $true }
            if ($stVal.PSObject.Properties['pendingTurnStart'] -and $null -ne $stVal.pendingTurnStart) {
                try { $pendingTurnStartMs = [long]$stVal.pendingTurnStart } catch { $pendingTurnStartMs = 0L }
            }
        }

        $openSeq = $null
        $lastTurn = 0
        if ($rows.PSObject.Properties['turnBoundary'] -and $null -ne $rows.turnBoundary -and $rows.turnBoundary.PSObject.Properties['val'] -and $null -ne $rows.turnBoundary.val) {
            $tbVal = $rows.turnBoundary.val
            if ($tbVal.PSObject.Properties['openTurnStartSeq']) { $openSeq = $tbVal.openTurnStartSeq }
            if ($tbVal.PSObject.Properties['lastTurn'] -and $null -ne $tbVal.lastTurn) {
                try { $lastTurn = [int]$tbVal.lastTurn } catch { $lastTurn = 0 }
            }
        }

        $approvalTurnOpen = $false
        if ($rows.PSObject.Properties['approvalState'] -and $null -ne $rows.approvalState -and $rows.approvalState.PSObject.Properties['val'] -and $null -ne $rows.approvalState.val) {
            $apVal = $rows.approvalState.val
            if ($apVal.PSObject.Properties['turnOpen'] -and $null -ne $apVal.turnOpen) {
                $approvalTurnOpen = [bool]$apVal.turnOpen
            }
        }
        $turnOpen = (($null -ne $openSeq) -or $approvalTurnOpen)

        $statsTurns = 0
        $statsSteps = 0
        if ($rows.PSObject.Properties['sessionStats'] -and $null -ne $rows.sessionStats -and $rows.sessionStats.PSObject.Properties['val'] -and $null -ne $rows.sessionStats.val) {
            $ssVal = $rows.sessionStats.val
            if ($ssVal.PSObject.Properties['turns'] -and $null -ne $ssVal.turns) {
                try { $statsTurns = [int]$ssVal.turns } catch { $statsTurns = 0 }
            }
            if ($ssVal.PSObject.Properties['steps'] -and $null -ne $ssVal.steps) {
                try { $statsSteps = [int]$ssVal.steps } catch { $statsSteps = 0 }
            }
        }

        $blank = $false
        $lastPromptAtMs = 0L
        if ($rows.PSObject.Properties['sessionListMetadata'] -and $null -ne $rows.sessionListMetadata -and $rows.sessionListMetadata.PSObject.Properties['val'] -and $null -ne $rows.sessionListMetadata.val) {
            $lmVal = $rows.sessionListMetadata.val
            if ($lmVal.PSObject.Properties['blank'] -and $null -ne $lmVal.blank) { $blank = [bool]$lmVal.blank }
            if ($lmVal.PSObject.Properties['lastPromptAt'] -and $null -ne $lmVal.lastPromptAt) {
                try { $lastPromptAtMs = [long]$lmVal.lastPromptAt } catch { $lastPromptAtMs = 0L }
            }
        }

        $lastMessageTimeMs = 0L
        if ($rows.PSObject.Properties['timeContext'] -and $null -ne $rows.timeContext -and $rows.timeContext.PSObject.Properties['val'] -and $null -ne $rows.timeContext.val) {
            $tcVal = $rows.timeContext.val
            if ($tcVal.PSObject.Properties['lastMessageTime'] -and $null -ne $tcVal.lastMessageTime) {
                try { $lastMessageTimeMs = [long]$tcVal.lastMessageTime } catch { $lastMessageTimeMs = 0L }
            }
        }

        $hasActiveQuestion = $false
        $activeQuestionPreview = ''
        if ($rows.PSObject.Properties['userQuestions'] -and $null -ne $rows.userQuestions -and $rows.userQuestions.PSObject.Properties['val'] -and $null -ne $rows.userQuestions.val) {
            $uqVal = $rows.userQuestions.val
            if ($uqVal.PSObject.Properties['questions'] -and $null -ne $uqVal.questions) {
                foreach ($uqItem in @($uqVal.questions)) {
                    if ($null -eq $uqItem -or -not $uqItem.PSObject.Properties['active'] -or $null -eq $uqItem.active) { continue }
                    $actList = @($uqItem.active | Where-Object { $null -ne $_ })
                    if ($actList.Count -gt 0) {
                        $hasActiveQuestion = $true
                        if ([string]::IsNullOrWhiteSpace($activeQuestionPreview)) {
                            $a0 = $actList[0]
                            $rawQ = ''
                            if ($a0 -is [string]) {
                                $rawQ = $a0
                            } else {
                                foreach ($qk in @('question', 'prompt', 'title', 'text', 'message', 'header')) {
                                    if ($a0.PSObject.Properties[$qk] -and -not [string]::IsNullOrWhiteSpace([string]$a0.$qk)) {
                                        $rawQ = [string]$a0.$qk
                                        break
                                    }
                                }
                            }
                            $activeQuestionPreview = Format-TaskWatcherPreviewText -Text $rawQ -MaxLength 60
                        }
                    }
                }
            }
        }

        $lastResponsePreview = ''
        if ($rows.PSObject.Properties['turnOutline'] -and $null -ne $rows.turnOutline -and $rows.turnOutline.PSObject.Properties['val'] -and $null -ne $rows.turnOutline.val) {
            $toVal = $rows.turnOutline.val
            if ($toVal.PSObject.Properties['turns'] -and $null -ne $toVal.turns) {
                $tArr = @($toVal.turns | Where-Object { $null -ne $_ })
                if ($tArr.Count -gt 0) {
                    $lastT = $tArr[$tArr.Count - 1]
                    if ($lastT.PSObject.Properties['response'] -and -not [string]::IsNullOrWhiteSpace([string]$lastT.response)) {
                        $lastResponsePreview = Format-TaskWatcherPreviewText -Text ([string]$lastT.response) -MaxLength 60
                    }
                }
            }
        }

        return [PSCustomObject]@{
            IsSubagent            = [bool]$isSubagent
            TurnOpen              = [bool]$turnOpen
            LastTurn              = [int]$lastTurn
            StatsTurns            = [int]$statsTurns
            StatsSteps            = [int]$statsSteps
            Blank                 = [bool]$blank
            LastPromptAtMs        = [long]$lastPromptAtMs
            PendingTurnStartMs    = [long]$pendingTurnStartMs
            LastMessageTimeMs     = [long]$lastMessageTimeMs
            HasActiveQuestion     = [bool]$hasActiveQuestion
            ActiveQuestionPreview = [string]$activeQuestionPreview
            LastResponsePreview   = [string]$lastResponsePreview
        }
    } catch {
        return $null
    }
}

function Invoke-DshSessionPoll {
    <#
      确定性轮询 DSH session_projcache（%USERPROFILE%\.dsh\storages\session_projcache\sessions\session-*.json）：
        - DSH 在每次 turn/end 必然立即落盘 checkpoint，并将 openTurnStartSeq 置 null、turnOpen 置 false；
        - 彻底摆脱 Electron + 外部 MCP（如 scrapling-mcp -> chrome GPU 进程常驻 CPU）导致的全部 CPU 误报；
        - 首次启动只建基线，绝不补报历史会话；
        - 过滤子代理会话（descriptorSeen=true）、空白会话、detach/切模型重写、以及超过 120s 的冷读旧会话重建。
    #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [AllowNull()][string]$ProjCacheDir = '',
        [datetime]$NowUtc = ([DateTime]::UtcNow),
        [double]$BusyMinSeconds = 15,
        [bool]$Muted = $false
    )
    $empty = [PSCustomObject]@{ AnyInTurn = $false; Completions = @() }
    if ($null -eq $State -or [string]::IsNullOrWhiteSpace($ProjCacheDir) -or -not [System.IO.Directory]::Exists($ProjCacheDir)) {
        return $empty
    }

    $tracker = $null
    if ($State.PSObject.Properties['DshSessionTracker']) { $tracker = $State.DshSessionTracker }
    if ($null -eq $tracker -or -not ($tracker -is [System.Collections.IDictionary]) -or [string]$tracker['ProjCacheDir'] -ne $ProjCacheDir) {
        $tracker = @{
            Initialized  = $false
            ProjCacheDir = $ProjCacheDir
            Files        = @{}
        }
        $State.DshSessionTracker = $tracker
    }

    $filesMap = $tracker['Files']
    $isInit = [bool]$tracker['Initialized']
    $completions = @()

    $sessionFiles = @()
    try { $sessionFiles = @([System.IO.Directory]::EnumerateFiles($ProjCacheDir, 'session-*.json')) } catch { $sessionFiles = @() }

    foreach ($sPath in $sessionFiles) {
        $fi = $null
        try { $fi = New-Object System.IO.FileInfo($sPath) } catch { continue }
        $writeTicks = [long]$fi.LastWriteTimeUtc.Ticks
        $curLen = [long]$fi.Length
        $sessionId = [System.IO.Path]::GetFileNameWithoutExtension($sPath)

        $entry = $null
        $isNewFile = (-not $filesMap.ContainsKey($sPath))
        if ($isNewFile) {
            $entry = [PSCustomObject]@{
                SessionId              = $sessionId
                Path                   = $sPath
                LastWriteTicks         = 0L
                LastLength             = -1L
                IsSubagent             = $false
                InTurn                 = $false
                ActiveTurnNumber       = 0
                TurnStartUtc           = $null
                LastCompletedTurn      = 0
                LastCompletedMessageMs = 0L
                HadActiveQuestion      = $false
                LastActivityUtc        = [datetime]$fi.LastWriteTimeUtc
            }
            $filesMap[$sPath] = $entry
        } else {
            $entry = $filesMap[$sPath]
            if ([bool]$entry.IsSubagent) {
                $entry.LastWriteTicks = $writeTicks
                $entry.LastLength = $curLen
                continue
            }
            if ($writeTicks -eq [long]$entry.LastWriteTicks -and $curLen -eq [long]$entry.LastLength) {
                continue
            }
        }

        $jsonText = Read-SharedTextFileUtf8 -Path $sPath
        if ($null -eq $jsonText) { continue }
        $parsed = ConvertFrom-DshSessionProjCacheJson -JsonText $jsonText
        if ($null -eq $parsed) { continue }

        # 只有 JSON 成功解析后才推进文件签名；半写瞬间解析失败会在下拍自动重读
        $entry.LastWriteTicks = $writeTicks
        $entry.LastLength = $curLen

        if ([bool]$parsed.IsSubagent) {
            $entry.IsSubagent = $true
            $entry.InTurn = $false
            continue
        }

        $turnKey = [Math]::Max([int]$parsed.LastTurn, [int]$parsed.StatsTurns)

        if (-not $isInit) {
            # 启动基线：记录当前状态，绝不回放历史完成事件
            if (-not $entry.PSObject.Properties['HadActiveQuestion']) {
                $entry | Add-Member -NotePropertyName 'HadActiveQuestion' -NotePropertyValue $false -Force
            }
            $entry.HadActiveQuestion = [bool]$parsed.HasActiveQuestion
            if ([bool]$parsed.TurnOpen -and ($NowUtc - [datetime]$fi.LastWriteTimeUtc).TotalMinutes -le 15.0) {
                $entry.InTurn = $true
                $entry.ActiveTurnNumber = $turnKey
                $startMs = if ($parsed.PendingTurnStartMs -gt 0) { $parsed.PendingTurnStartMs } elseif ($parsed.LastPromptAtMs -gt 0) { $parsed.LastPromptAtMs } else { 0L }
                $entry.TurnStartUtc = if ($startMs -gt 0) { [DateTimeOffset]::FromUnixTimeMilliseconds($startMs).UtcDateTime } else { [datetime]$fi.LastWriteTimeUtc }
                $entry.LastCompletedTurn = [Math]::Max(0, $turnKey - 1)
                $entry.LastCompletedMessageMs = $parsed.LastMessageTimeMs
            } else {
                $entry.InTurn = $false
                $entry.TurnStartUtc = $null
                $entry.LastCompletedTurn = $turnKey
                $entry.LastCompletedMessageMs = $parsed.LastMessageTimeMs
            }
            $entry.LastActivityUtc = [datetime]$fi.LastWriteTimeUtc
            continue
        }

        if (-not $entry.PSObject.Properties['HadActiveQuestion']) {
            $entry | Add-Member -NotePropertyName 'HadActiveQuestion' -NotePropertyValue $false -Force
        }

        if ([bool]$parsed.TurnOpen) {
            $entry.LastActivityUtc = $NowUtc
            $needStart = (-not [bool]$entry.InTurn) -or ($null -eq $entry.TurnStartUtc) -or ($turnKey -gt [int]$entry.ActiveTurnNumber)
            if ($needStart) {
                $startMs = 0L
                if ($parsed.PendingTurnStartMs -gt 0) {
                    $startMs = $parsed.PendingTurnStartMs
                } elseif ($parsed.LastPromptAtMs -gt 0 -and $parsed.LastPromptAtMs -ge $entry.LastCompletedMessageMs) {
                    $startMs = $parsed.LastPromptAtMs
                }
                $entry.TurnStartUtc = if ($startMs -gt 0) { [DateTimeOffset]::FromUnixTimeMilliseconds($startMs).UtcDateTime } else { $NowUtc }
                $entry.ActiveTurnNumber = $turnKey
            }
            $entry.InTurn = $true
            if ([bool]$parsed.HasActiveQuestion) {
                if (-not [bool]$entry.HadActiveQuestion) {
                    $entry.HadActiveQuestion = $true
                    if (-not $Muted) {
                        $qDur = 1
                        if ($null -ne $entry.TurnStartUtc) {
                            $qDur = [int][Math]::Round(($NowUtc - [datetime]$entry.TurnStartUtc).TotalSeconds)
                            if ($qDur -lt 1) { $qDur = 1 }
                        }
                        $completions += [PSCustomObject]@{
                            SessionId   = [string]$entry.SessionId
                            DurationSec = [int]$qDur
                            DoneUtc     = $NowUtc
                            EventKind   = 'NeedsInput'
                            Preview     = [string]$parsed.ActiveQuestionPreview
                        }
                    }
                }
            } else {
                $entry.HadActiveQuestion = $false
            }
            continue
        }

        if ([bool]$parsed.HasActiveQuestion) {
            if (-not [bool]$entry.HadActiveQuestion) {
                $entry.HadActiveQuestion = $true
                if (-not $Muted -and ($NowUtc - [datetime]$fi.LastWriteTimeUtc).TotalSeconds -le 120.0) {
                    $qDur2 = 1
                    if ($null -ne $entry.TurnStartUtc) {
                        $qDur2 = [int][Math]::Round(($NowUtc - [datetime]$entry.TurnStartUtc).TotalSeconds)
                        if ($qDur2 -lt 1) { $qDur2 = 1 }
                    }
                    $completions += [PSCustomObject]@{
                        SessionId   = [string]$entry.SessionId
                        DurationSec = [int]$qDur2
                        DoneUtc     = $NowUtc
                        EventKind   = 'NeedsInput'
                        Preview     = [string]$parsed.ActiveQuestionPreview
                    }
                }
            }
            continue
        }
        $entry.HadActiveQuestion = $false

        # TurnOpen = $false：判断是真实新完成的 turn/end，还是 detach/切模型/空白会话/冷读旧缓存
        $wasInTurn = [bool]$entry.InTurn
        $prevTurn = [int]$entry.LastCompletedTurn
        $prevMsgMs = [long]$entry.LastCompletedMessageMs
        $turnAdvanced = ($turnKey -gt $prevTurn -and $turnKey -gt 0)
        $msgAdvanced = ($parsed.LastMessageTimeMs -gt 0 -and $parsed.LastMessageTimeMs -gt $prevMsgMs)

        $doneUtc = if ($parsed.LastMessageTimeMs -gt 0) {
            [DateTimeOffset]::FromUnixTimeMilliseconds($parsed.LastMessageTimeMs).UtcDateTime
        } else {
            [datetime]$fi.LastWriteTimeUtc
        }
        # 新鲜度门控：冷读历史会话重建 projcache（lastMessageTime 距今超过 120s）绝不误报
        $isFresh = (($NowUtc - $doneUtc).TotalSeconds -le 120.0 -and ($doneUtc - $NowUtc).TotalSeconds -le 60.0)
        $hasValidResponse = (-not [bool]$parsed.Blank) -and ($parsed.StatsSteps -gt 0 -or $parsed.LastMessageTimeMs -gt 0)
        $promptOrderOk = ($parsed.LastPromptAtMs -le 0 -or $parsed.LastMessageTimeMs -le 0 -or $parsed.LastMessageTimeMs -ge $parsed.LastPromptAtMs)

        $shouldEmit = $false
        $durSec = 0
        if ($isFresh -and $hasValidResponse -and $promptOrderOk -and ($turnAdvanced -or ($wasInTurn -and $msgAdvanced))) {
            if ($parsed.LastPromptAtMs -gt 0 -and $parsed.LastMessageTimeMs -ge $parsed.LastPromptAtMs) {
                $durSec = [int][Math]::Round(($parsed.LastMessageTimeMs - $parsed.LastPromptAtMs) / 1000.0)
            } elseif ($wasInTurn -and $null -ne $entry.TurnStartUtc) {
                $durSec = [int][Math]::Round(($doneUtc - [datetime]$entry.TurnStartUtc).TotalSeconds)
            }
            if ($durSec -lt 1 -and ($turnAdvanced -or $wasInTurn)) { $durSec = 1 }
            if (-not $Muted -and $durSec -ge $BusyMinSeconds) {
                $shouldEmit = $true
            }
        }

        $entry.InTurn = $false
        $entry.TurnStartUtc = $null
        if ($turnKey -gt $entry.LastCompletedTurn) { $entry.LastCompletedTurn = $turnKey }
        if ($parsed.LastMessageTimeMs -gt $entry.LastCompletedMessageMs) { $entry.LastCompletedMessageMs = $parsed.LastMessageTimeMs }
        $entry.LastActivityUtc = $doneUtc

        if ($shouldEmit) {
            $completions += [PSCustomObject]@{
                SessionId   = [string]$entry.SessionId
                DurationSec = [int]$durSec
                DoneUtc     = $doneUtc
                EventKind   = 'Done'
                Preview     = [string]$parsed.LastResponsePreview
            }
        }
    }

    $tracker['Initialized'] = $true

    $anyInTurn = $false
    foreach ($entry in $filesMap.Values) {
        if ($null -eq $entry -or [bool]$entry.IsSubagent) { continue }
        if ([bool]$entry.InTurn) {
            if (($NowUtc - [datetime]$entry.LastActivityUtc).TotalHours -le 4.0) {
                $anyInTurn = $true
                break
            } else {
                $entry.InTurn = $false
                $entry.TurnStartUtc = $null
            }
        }
    }

    return [PSCustomObject]@{
        AnyInTurn   = [bool]$anyInTurn
        Completions = @($completions)
    }
}

function Get-CodexSessionsDirectory {
    <# 返回 Codex / ChatGPT 桌面客户端本地会话目录（%USERPROFILE%\.codex\sessions）。 #>
    $userHome = $env:USERPROFILE
    if ([string]::IsNullOrWhiteSpace($userHome)) {
        try { $userHome = [Environment]::GetFolderPath('UserProfile') } catch { $userHome = '' }
    }
    if ([string]::IsNullOrWhiteSpace($userHome)) { return '' }
    return [System.IO.Path]::Combine($userHome, '.codex', 'sessions')
}

function Test-CodexRolloutIsUserSession {
    <#
      首行 session_meta 校验：仅追踪用户主对话（thread_source=user 且非 subagent/agent_role）。
      文件尚空返回 $null 以便下拍重试。
    #>
    param([Parameter(Mandatory = $true)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not [System.IO.File]::Exists($Path)) { return $null }
    $fs = $null
    $sr = $null
    try {
        $share = [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete
        $fs = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, $share)
        if ($fs.Length -le 0) { return $null }
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
        $firstLine = $sr.ReadLine()
        if ([string]::IsNullOrWhiteSpace($firstLine)) { return $null }
        $obj = $firstLine | ConvertFrom-Json
        if ($null -eq $obj -or -not $obj.PSObject.Properties['payload'] -or $null -eq $obj.payload) { return $true }
        $p = $obj.payload
        if ($p.PSObject.Properties['agent_role'] -and -not [string]::IsNullOrWhiteSpace([string]$p.agent_role)) {
            return $false
        }
        if ($p.PSObject.Properties['thread_source'] -and -not [string]::IsNullOrWhiteSpace([string]$p.thread_source)) {
            if (([string]$p.thread_source).Trim().ToLowerInvariant() -ne 'user') { return $false }
        }
        if ($p.PSObject.Properties['source'] -and $null -ne $p.source) {
            if ($p.source -is [string]) {
                if (([string]$p.source) -match 'subagent') { return $false }
            } elseif ($p.source.PSObject.Properties['subagent']) {
                return $false
            }
        }
        return $true
    } catch {
        return $null
    } finally {
        if ($null -ne $sr) { try { $sr.Dispose() } catch { } }
        elseif ($null -ne $fs) { try { $fs.Dispose() } catch { } }
    }
}

function ConvertFrom-CodexRolloutLine {
    <#
      轻量解析 Codex rollout-*.jsonl 单行：
        - 正则预筛命中 task_started / task_complete / turn_aborted 及审批/追问事件；
        - 区分根用户回合与子回合（parent_turn_id / root_turn_id）；
        - 提取 task_complete.last_agent_message 与审批/提问摘要；
        - 优先读取 payload.duration_ms（毫秒级精准耗时），兼容 started_at/completed_at 或时间戳差值。
    #>
    param([AllowNull()][string]$Line = '')
    if ([string]::IsNullOrWhiteSpace($Line)) { return $null }
    if ($Line -notmatch '"type"\s*:\s*"(task_started|task_complete|turn_aborted|request_user_input|exec_approval_request|apply_patch_approval_request|elicitation_request)"') { return $null }
    try {
        $obj = $Line | ConvertFrom-Json
        if ($null -eq $obj) { return $null }
        $topType = if ($obj.PSObject.Properties['type'] -and $null -ne $obj.type) { [string]$obj.type } else { '' }
        if ($topType -ne 'event_msg') { return $null }
        if (-not $obj.PSObject.Properties['payload'] -or $null -eq $obj.payload) { return $null }
        $p = $obj.payload
        $subType = if ($p.PSObject.Properties['type'] -and $null -ne $p.type) { [string]$p.type } else { '' }
        $needsInputTypes = @('request_user_input', 'exec_approval_request', 'apply_patch_approval_request', 'elicitation_request')
        if ($subType -notin (@('task_started', 'task_complete', 'turn_aborted') + $needsInputTypes)) { return $null }

        $turnId = if ($p.PSObject.Properties['turn_id'] -and $null -ne $p.turn_id) { [string]$p.turn_id } else { '' }
        $rootTurnId = if ($p.PSObject.Properties['root_turn_id'] -and $null -ne $p.root_turn_id) { [string]$p.root_turn_id } else { '' }
        $parentTurnId = ''
        if ($p.PSObject.Properties['turn_attribution'] -and $null -ne $p.turn_attribution) {
            $ta = $p.turn_attribution
            if ($ta.PSObject.Properties['parent_turn_id'] -and $null -ne $ta.parent_turn_id) {
                $parentTurnId = [string]$ta.parent_turn_id
            }
            if ([string]::IsNullOrWhiteSpace($turnId) -and $ta.PSObject.Properties['turn_id'] -and $null -ne $ta.turn_id) {
                $turnId = [string]$ta.turn_id
            }
            if ([string]::IsNullOrWhiteSpace($rootTurnId) -and $ta.PSObject.Properties['root_turn_id'] -and $null -ne $ta.root_turn_id) {
                $rootTurnId = [string]$ta.root_turn_id
            }
        }
        $isRootTurn = [string]::IsNullOrWhiteSpace($parentTurnId) -and ([string]::IsNullOrWhiteSpace($rootTurnId) -or [string]::IsNullOrWhiteSpace($turnId) -or $rootTurnId -eq $turnId)

        $tsUtc = $null
        if ($obj.PSObject.Properties['timestamp'] -and -not [string]::IsNullOrWhiteSpace([string]$obj.timestamp)) {
            $dtoOut = [DateTimeOffset]::MinValue
            $styles = [System.Globalization.DateTimeStyles]([System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal)
            if ([DateTimeOffset]::TryParse([string]$obj.timestamp, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$dtoOut)) {
                $tsUtc = $dtoOut.UtcDateTime
            }
        }

        $durSec = $null
        if ($p.PSObject.Properties['duration_ms'] -and $null -ne $p.duration_ms) {
            try {
                $dms = [double]$p.duration_ms
                if ($dms -gt 0) { $durSec = [int][Math]::Round($dms / 1000.0) }
            } catch { $durSec = $null }
        } elseif ($p.PSObject.Properties['started_at'] -and $p.PSObject.Properties['completed_at'] -and $null -ne $p.started_at -and $null -ne $p.completed_at) {
            try {
                $diffS = [long]$p.completed_at - [long]$p.started_at
                if ($diffS -gt 0) { $durSec = [int]$diffS }
            } catch { $durSec = $null }
        }

        $previewStr = ''
        $normType = $subType
        if ($subType -eq 'task_complete') {
            if ($p.PSObject.Properties['last_agent_message'] -and -not [string]::IsNullOrWhiteSpace([string]$p.last_agent_message)) {
                $previewStr = Format-TaskWatcherPreviewText -Text ([string]$p.last_agent_message) -MaxLength 60
            }
        } elseif ($subType -in $needsInputTypes) {
            $normType = 'needs_input'
            $rawNi = ''
            foreach ($nk in @('question', 'message', 'reason', 'prompt', 'title')) {
                if ($p.PSObject.Properties[$nk] -and -not [string]::IsNullOrWhiteSpace([string]$p.$nk)) {
                    $rawNi = [string]$p.$nk
                    break
                }
            }
            if ([string]::IsNullOrWhiteSpace($rawNi) -and $p.PSObject.Properties['questions'] -and $null -ne $p.questions) {
                foreach ($qq in @($p.questions)) {
                    if ($null -eq $qq) { continue }
                    if ($qq -is [string] -and -not [string]::IsNullOrWhiteSpace($qq)) { $rawNi = $qq; break }
                    foreach ($qk in @('question', 'prompt', 'header', 'title')) {
                        if ($qq.PSObject.Properties[$qk] -and -not [string]::IsNullOrWhiteSpace([string]$qq.$qk)) {
                            $rawNi = [string]$qq.$qk; break
                        }
                    }
                    if (-not [string]::IsNullOrWhiteSpace($rawNi)) { break }
                }
            }
            if ([string]::IsNullOrWhiteSpace($rawNi) -and $p.PSObject.Properties['command'] -and $null -ne $p.command) {
                $cmdVal = if ($p.command -is [System.Array]) { ($p.command -join ' ') } else { [string]$p.command }
                if (-not [string]::IsNullOrWhiteSpace($cmdVal)) { $rawNi = $cmdVal }
            }
            if ([string]::IsNullOrWhiteSpace($rawNi)) { $rawNi = '请求你的确认或审批' }
            $previewStr = Format-TaskWatcherPreviewText -Text $rawNi -MaxLength 60
        }

        return [PSCustomObject]@{
            EventType    = $normType
            RawSubType   = $subType
            TurnId       = $turnId
            RootTurnId   = $rootTurnId
            IsRootTurn   = [bool]$isRootTurn
            TimestampUtc = $tsUtc
            DurationSec  = $durSec
            Preview      = [string]$previewStr
        }
    } catch {
        return $null
    }
}

function Update-CodexRolloutEntryFromLines {
    param(
        [Parameter(Mandatory = $true)] $Entry,
        [AllowEmptyCollection()][array]$Lines = @(),
        [datetime]$NowUtc = ([DateTime]::UtcNow),
        [double]$BusyMinSeconds = 15,
        [bool]$Muted = $false,
        [bool]$EmitCompletions = $true
    )
    if (-not $Entry.PSObject.Properties['CompletedTurnIds'] -or $null -eq $Entry.CompletedTurnIds) {
        $Entry | Add-Member -NotePropertyName 'CompletedTurnIds' -NotePropertyValue @{} -Force
    }
    if (-not $Entry.PSObject.Properties['EmittedNeedsInputKeys'] -or $null -eq $Entry.EmittedNeedsInputKeys) {
        $Entry | Add-Member -NotePropertyName 'EmittedNeedsInputKeys' -NotePropertyValue @{} -Force
    }
    $emitted = @()
    foreach ($ln in @($Lines)) {
        $ev = ConvertFrom-CodexRolloutLine -Line ([string]$ln)
        if ($null -eq $ev) { continue }
        if (-not [bool]$ev.IsRootTurn) { continue }
        $stepTime = if ($null -ne $ev.TimestampUtc) { [datetime]$ev.TimestampUtc } else { $NowUtc }
        $Entry.LastActivityUtc = $stepTime
        $tid = [string]$ev.TurnId

        if ($ev.EventType -eq 'task_started') {
            $Entry.InTurn = $true
            $Entry.ActiveTurnId = $tid
            $Entry.TurnStartUtc = $stepTime
        } elseif ($ev.EventType -eq 'turn_aborted') {
            if ([string]::IsNullOrWhiteSpace($tid) -or [string]::IsNullOrWhiteSpace([string]$Entry.ActiveTurnId) -or $tid -eq [string]$Entry.ActiveTurnId) {
                $Entry.InTurn = $false
                $Entry.ActiveTurnId = ''
                $Entry.TurnStartUtc = $null
            }
        } elseif ($ev.EventType -eq 'needs_input') {
            $niKey = ('{0}|{1}|{2}' -f $tid, [string]$ev.RawSubType, $stepTime.Ticks)
            $alreadyNi = $Entry.EmittedNeedsInputKeys.ContainsKey($niKey)
            $Entry.EmittedNeedsInputKeys[$niKey] = $true
            $niDur = 1
            if ($null -ne $Entry.TurnStartUtc) {
                $niDur = [int][Math]::Round(($stepTime - [datetime]$Entry.TurnStartUtc).TotalSeconds)
                if ($niDur -lt 1) { $niDur = 1 }
            }
            if ($EmitCompletions -and -not $Muted -and -not $alreadyNi) {
                $emitted += [PSCustomObject]@{
                    SessionId   = [string]$Entry.SessionId
                    TurnId      = $tid
                    DurationSec = [int]$niDur
                    DoneUtc     = $stepTime
                    EventKind   = 'NeedsInput'
                    Preview     = [string]$ev.Preview
                }
            }
        } elseif ($ev.EventType -eq 'task_complete') {
            $alreadySeen = (-not [string]::IsNullOrWhiteSpace($tid) -and $Entry.CompletedTurnIds.ContainsKey($tid))
            if (-not [string]::IsNullOrWhiteSpace($tid)) { $Entry.CompletedTurnIds[$tid] = $true }
            $durSec = 0
            if ($null -ne $ev.DurationSec -and [int]$ev.DurationSec -gt 0) {
                $durSec = [int]$ev.DurationSec
            } elseif ($null -ne $Entry.TurnStartUtc) {
                $durSec = [int][Math]::Round(($stepTime - [datetime]$Entry.TurnStartUtc).TotalSeconds)
            }
            if ($durSec -lt 1 -and ($null -ne $Entry.TurnStartUtc -or $null -ne $ev.DurationSec)) { $durSec = 1 }
            $Entry.InTurn = $false
            $Entry.ActiveTurnId = ''
            $Entry.TurnStartUtc = $null
            if ($EmitCompletions -and -not $Muted -and -not $alreadySeen -and $durSec -ge $BusyMinSeconds) {
                $emitted += [PSCustomObject]@{
                    SessionId   = [string]$Entry.SessionId
                    TurnId      = $tid
                    DurationSec = [int]$durSec
                    DoneUtc     = $stepTime
                    EventKind   = 'Done'
                    Preview     = [string]$ev.Preview
                }
            }
        }
    }
    return @($emitted)
}

function Invoke-CodexRolloutPoll {
    <#
      确定性增量轮询 Codex / ChatGPT 桌面端本地 rollout-*.jsonl（%USERPROFILE%\.codex\sessions）：
        - 共享读模式（ReadWrite | Delete），绝不锁住 Codex 写入；
        - 按字节偏移量跟踪增量（规避 NTFS 对打开写句柄文件延迟更新 LastWriteTime 的问题）；
        - 首次启动仅建基线（并对最近活跃文件尾扫 256KB 恢复在途 task_started），绝不补发历史完工；
        - 自动忽略 subagent 会话、turn_aborted 中断回合、短回合与桌面宠/壁纸/MCP 渲染 CPU 波动。
    #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [AllowNull()][string]$SessionsDir = '',
        [datetime]$NowUtc = ([DateTime]::UtcNow),
        [double]$BusyMinSeconds = 15,
        [bool]$Muted = $false
    )
    $empty = [PSCustomObject]@{ AnyInTurn = $false; Completions = @() }
    if ($null -eq $State -or [string]::IsNullOrWhiteSpace($SessionsDir) -or -not [System.IO.Directory]::Exists($SessionsDir)) {
        return $empty
    }

    $tracker = $null
    if ($State.PSObject.Properties['CodexRolloutTracker']) { $tracker = $State.CodexRolloutTracker }
    if ($null -eq $tracker -or -not ($tracker -is [System.Collections.IDictionary]) -or [string]$tracker['SessionsDir'] -ne $SessionsDir) {
        $tracker = @{
            Initialized = $false
            SessionsDir = $SessionsDir
            Files       = @{}
        }
        $State.CodexRolloutTracker = $tracker
    }

    $filesMap = $tracker['Files']
    $isInit = [bool]$tracker['Initialized']
    $completions = @()

    $rolloutPaths = @()
    try {
        $rolloutPaths = @([System.IO.Directory]::EnumerateFiles($SessionsDir, 'rollout-*.jsonl', [System.IO.SearchOption]::AllDirectories))
    } catch { $rolloutPaths = @() }

    $initCandidates = @()
    if (-not $isInit) {
        $infos = @()
        foreach ($rp in $rolloutPaths) {
            try { $infos += (New-Object System.IO.FileInfo($rp)) } catch { }
        }
        $recentTop = @($infos | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 15)
        $topSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($ri in $recentTop) { [void]$topSet.Add($ri.FullName) }
        $initCandidates = $topSet
    }

    foreach ($rPath in $rolloutPaths) {
        $fi = $null
        try { $fi = New-Object System.IO.FileInfo($rPath) } catch { continue }
        $curLen = [long]$fi.Length
        $sessId = [System.IO.Path]::GetFileNameWithoutExtension($rPath)

        if (-not $filesMap.ContainsKey($rPath)) {
            $entry = [PSCustomObject]@{
                SessionId        = $sessId
                Path             = $rPath
                Offset           = if (-not $isInit) { $curLen } else { 0L }
                IsSubagent       = $null
                InTurn           = $false
                ActiveTurnId     = ''
                TurnStartUtc     = $null
                CompletedTurnIds = @{}
                LastActivityUtc  = [datetime]$fi.LastWriteTimeUtc
            }
            $filesMap[$rPath] = $entry

            if (-not $isInit) {
                $shouldTail = ($curLen -gt 0 -and ($null -ne $initCandidates -and $initCandidates.Contains($rPath)))
                if ($shouldTail) {
                    $isUser = Test-CodexRolloutIsUserSession -Path $rPath
                    if ($null -ne $isUser) {
                        $entry.IsSubagent = (-not [bool]$isUser)
                        if (-not [bool]$entry.IsSubagent) {
                            $tail = Read-AntigravityTranscriptAppendedLines -Path $rPath -StartOffset 0L -MaxTailBytes 262144
                            [void](Update-CodexRolloutEntryFromLines -Entry $entry -Lines $tail.Lines -NowUtc $NowUtc -BusyMinSeconds $BusyMinSeconds -Muted $Muted -EmitCompletions $false)
                            $entry.Offset = [long]$tail.NextOffset
                        }
                    }
                }
                continue
            }
        }

        $entry = $filesMap[$rPath]
        if ([bool]$entry.IsSubagent -eq $true) {
            $entry.Offset = $curLen
            continue
        }

        # 对 InTurn 中的文件即使 NTFS 缓存的 FileInfo.Length 未刷新也主动读一次流尾，防止漏掉刚落盘的 task_complete
        if ($curLen -eq [long]$entry.Offset -and -not [bool]$entry.InTurn) { continue }

        if ($null -eq $entry.IsSubagent) {
            $isUser = Test-CodexRolloutIsUserSession -Path $rPath
            if ($null -eq $isUser) { continue }
            $entry.IsSubagent = (-not [bool]$isUser)
            if ([bool]$entry.IsSubagent) {
                $entry.Offset = $curLen
                continue
            }
        }

        $guard = 0
        while ($guard -lt 8) {
            $guard++
            $chunk = Read-AntigravityTranscriptAppendedLines -Path $rPath -StartOffset ([long]$entry.Offset)
            if ([long]$chunk.NextOffset -eq [long]$entry.Offset) { break }
            $entry.Offset = [long]$chunk.NextOffset
            $entry.LastActivityUtc = $NowUtc
            if (@($chunk.Lines).Count -gt 0) {
                $doneNow = @(Update-CodexRolloutEntryFromLines -Entry $entry -Lines $chunk.Lines -NowUtc $NowUtc -BusyMinSeconds $BusyMinSeconds -Muted $Muted -EmitCompletions $true)
                if ($doneNow.Count -gt 0) { $completions += $doneNow }
            }
            if ([long]$entry.Offset -ge $curLen) { break }
        }
    }

    $tracker['Initialized'] = $true

    $anyInTurn = $false
    foreach ($entry in $filesMap.Values) {
        if ($null -eq $entry -or [bool]$entry.IsSubagent -eq $true) { continue }
        if ([bool]$entry.InTurn) {
            if (($NowUtc - [datetime]$entry.LastActivityUtc).TotalHours -le 4.0) {
                $anyInTurn = $true
                break
            } else {
                $entry.InTurn = $false
                $entry.ActiveTurnId = ''
                $entry.TurnStartUtc = $null
            }
        }
    }

    return [PSCustomObject]@{
        AnyInTurn   = [bool]$anyInTurn
        Completions = @($completions)
    }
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
        [AllowNull()][string]$FocusPolicy = 'SmartAfk',
        [AllowNull()] $SkipSlots = $null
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

    Initialize-TaskWatcherExtendedState -State $State
    $slots = @($State.Slots)
    $skipArr = @()
    if ($null -ne $SkipSlots) { $skipArr = @($SkipSlots) }
    for ($i = 0; $i -lt $slots.Count; $i++) {
        if ($i -lt $skipArr.Count -and [bool]$skipArr[$i]) { continue }
        $slot = $slots[$i]
        Initialize-TaskWatcherSlotExtendedFields -Slot $slot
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
            $slot.UnreadKind = ''
            $slot.ManualUnread = $false
            $slot.ManualUnreadPinnedFocus = $false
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
                        $slot.UnreadKind = ''
                        $slot.ManualUnread = $false
                        $slot.ManualUnreadPinnedFocus = $false
                        $slot.LastEventKind = 'Done'
                        $slot.LastEventUtc = $NowUtc
                        $slot.Phase = 'Idle'
                    } else {
                        $slot.Phase = 'Done'
                        $slot.HasUnreadDone = $true
                        $slot.UnreadKind = 'Done'
                        $slot.LastEventKind = 'Done'
                        $slot.LastEventUtc = $NowUtc
                        $slot.ManualUnread = $false
                        $slot.ManualUnreadPinnedFocus = $false
                        $slot.CompletionCount = [int]$slot.CompletionCount + 1
                        $events += [PSCustomObject]@{
                            SlotIndex     = $i
                            ToolId        = [string]$slot.ToolId
                            DurationSec   = [int]$duration
                            Focused       = [bool]$focused
                            Policy        = [string]$policy
                            UserIdleSec   = [double]$idleSec
                            DoneUtc       = $NowUtc
                            EventKind     = 'Done'
                            Preview       = ''
                            Muted         = (Test-TaskWatcherSlotMuted -State $State -ToolId ([string]$slot.ToolId))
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
    <# 焦点切换/点击胶囊后清除该槽位未读提醒，Phase 由 Done/NeedsInput 回到 Idle，并同步标记收件箱对应条目已读。 #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [Parameter(Mandatory = $true)][int]$SlotIndex
    )
    if ($null -eq $State -or $null -eq $State.Slots) { return $false }
    Initialize-TaskWatcherExtendedState -State $State
    $slotsArr = @($State.Slots)
    if ($SlotIndex -lt 0 -or $SlotIndex -ge $slotsArr.Count) { return $false }
    $slot = $slotsArr[$SlotIndex]
    if ($null -eq $slot) { return $false }
    Initialize-TaskWatcherSlotExtendedFields -Slot $slot
    $had = [bool]$slot.HasUnreadDone
    $slot.HasUnreadDone = $false
    $slot.UnreadKind = ''
    $slot.ManualUnread = $false
    $slot.ManualUnreadPinnedFocus = $false
    if ([string]$slot.Phase -in @('Done', 'NeedsInput')) { $slot.Phase = 'Idle' }

    $tid = [string]$slot.ToolId
    foreach ($it in @($State.InboxItems)) {
        if ($null -eq $it -or -not [bool]$it.IsUnread) { continue }
        $matchByTid = (-not [string]::IsNullOrWhiteSpace($tid) -and [string]::Equals([string]$it.ToolId, $tid, [System.StringComparison]::OrdinalIgnoreCase))
        $matchByIdx = ([string]::IsNullOrWhiteSpace($tid) -and [int]$it.SlotIndex -eq $SlotIndex)
        if ($matchByTid -or $matchByIdx) {
            $it.IsUnread = $false
        }
    }
    return $had
}

function Get-TaskWatcherMessageText {
    <# 统一文案：支持 Done / NeedsInput 三态与可选摘要预览（默认不拼预览，确保隐私开关可控）。 #>
    param(
        [AllowNull()][string]$AppDisplayName = 'Agent工作台',
        [AllowNull()][string]$ToolName = '',
        [int]$DurationSec = 0,
        [AllowNull()][string]$EventKind = 'Done',
        [AllowNull()][string]$Preview = '',
        [bool]$IncludePreview = $false
    )
    $app = if ([string]::IsNullOrWhiteSpace($AppDisplayName)) { 'Agent工作台' } else { $AppDisplayName.Trim() }
    $tool = if ([string]::IsNullOrWhiteSpace($ToolName)) { 'AI' } else { $ToolName.Trim() }
    $sec = $DurationSec
    if ($sec -lt 0) { $sec = 0 }
    $kind = if ([string]::Equals([string]$EventKind, 'NeedsInput', [System.StringComparison]::OrdinalIgnoreCase)) { 'NeedsInput' } else { 'Done' }
    $baseMsg = if ($kind -eq 'NeedsInput') {
        if ($sec -gt 0) {
            ('[{0}] {1} 等你确认（已运行 {2} 秒）' -f $app, $tool, $sec)
        } else {
            ('[{0}] {1} 等你确认' -f $app, $tool)
        }
    } else {
        ('[{0}] {1} 任务已完成（耗时 {2} 秒）' -f $app, $tool, $sec)
    }
    if ($IncludePreview) {
        $cleanPreview = Format-TaskWatcherPreviewText -Text $Preview -MaxLength 60
        if (-not [string]::IsNullOrWhiteSpace($cleanPreview)) {
            return ($baseMsg + "`n摘要：" + $cleanPreview)
        }
    }
    return $baseMsg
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
        CustomJson -> {"app":"...","tool":"...","durationSec":N,"message":"...","eventKind":"..."}（仅 IncludePreview=true 时附带 preview）
      返回 Url / ContentType / Body / Provider / Valid / Error（URL 非法时 Valid=$false）。
    #>
    param(
        [AllowNull()][string]$Provider = 'WeCom',
        [AllowNull()][string]$Url = '',
        [AllowNull()][string]$Message = '',
        [AllowNull()][string]$AppDisplayName = 'Agent工作台',
        [AllowNull()][string]$ToolName = '',
        [int]$DurationSec = 0,
        [AllowNull()][string]$EventKind = 'Done',
        [AllowNull()][string]$Preview = '',
        [bool]$IncludePreview = $false
    )

    $providerName = Resolve-WebhookProvider -Value $Provider
    $target = if ([string]::IsNullOrWhiteSpace($Url)) { '' } else { $Url.Trim() }
    $app = if ([string]::IsNullOrWhiteSpace($AppDisplayName)) { 'Agent工作台' } else { $AppDisplayName.Trim() }
    $tool = if ([string]::IsNullOrWhiteSpace($ToolName)) { 'AI' } else { $ToolName.Trim() }
    $sec = if ($DurationSec -lt 0) { 0 } else { $DurationSec }
    $kind = if ([string]::Equals([string]$EventKind, 'NeedsInput', [System.StringComparison]::OrdinalIgnoreCase)) { 'NeedsInput' } else { 'Done' }
    $cleanPreview = if ($IncludePreview) { Format-TaskWatcherPreviewText -Text $Preview -MaxLength 60 } else { '' }
    $text = if ([string]::IsNullOrWhiteSpace($Message)) {
        Get-TaskWatcherMessageText -AppDisplayName $app -ToolName $tool -DurationSec $sec -EventKind $kind -Preview $cleanPreview -IncludePreview $IncludePreview
    } else {
        $Message
    }
    $shortTitle = if ($kind -eq 'NeedsInput') {
        ('[{0}] {1} 等你确认' -f $app, $tool)
    } else {
        ('[{0}] {1} 任务已完成' -f $app, $tool)
    }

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
            $payload = [ordered]@{ app = $app; tool = $tool; durationSec = $sec; message = $text; eventKind = $kind }
            if ($IncludePreview -and -not [string]::IsNullOrWhiteSpace($cleanPreview)) {
                $payload['preview'] = $cleanPreview
            }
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
        [scriptblock]$Log = $null,
        [AllowNull()][string]$AntigravityBrainDir = $null,
        [AllowNull()][string]$DshProjCacheDir = $null,
        [AllowNull()][string]$CodexSessionsDir = $null
    )

    if ($null -eq $State) { return @() }

    $order = @()
    if ($null -ne $Config) {
        try { $order = @(Get-ActiveSlotOrder -Config $Config) } catch { $order = @() }
        if ($order.Count -gt 0) { [void](Sync-TaskWatcherSlotIds -State $State -ToolIds $order) }
    }

    $slotCount = [Math]::Max(4, [Math]::Max(@($State.Slots).Count, [Math]::Max($order.Count, @(if ($null -ne $SlotProcessNames) { $SlotProcessNames }).Count)))
    $names = @()
    for ($i = 0; $i -lt $slotCount; $i++) {
        $nm = ''
        if ($null -ne $SlotProcessNames -and $i -lt $SlotProcessNames.Count) {
            $nm = [string]$SlotProcessNames[$i]
        } elseif ($null -ne $Config -and $i -lt $order.Count) {
            $tid = [string]$order[$i]
            if (-not [string]::IsNullOrWhiteSpace($tid)) {
                try {
                    if ($Config.Tools.PSObject.Properties[$tid]) {
                        $pname = [string]$Config.Tools.$tid.ProcessName
                        if (-not [string]::IsNullOrWhiteSpace($pname)) { $nm = $pname.Trim() }
                    }
                } catch { }
            }
        }
        $names += $nm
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
    $watchFlags = @()
    for ($wi0 = 0; $wi0 -lt $slotCount; $wi0++) { $watchFlags += $true }
    if ($null -ne $Config) {
        for ($wi = 0; $wi -lt $slotCount; $wi++) {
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
    $isWebFlags = @()
    for ($wi0 = 0; $wi0 -lt $slotCount; $wi0++) { $isWebFlags += $false }
    if ($null -ne $Config) {
        for ($wi2 = 0; $wi2 -lt $slotCount; $wi2++) {
            $wid2 = if ($wi2 -lt @($toolIdsForScopes).Count) { [string]@($toolIdsForScopes)[$wi2] } else { '' }
            if ([string]::IsNullOrWhiteSpace($wid2)) { continue }
            if (-not $Config.Tools.PSObject.Properties[$wid2]) { continue }
            try { $isWebFlags[$wi2] = [bool](Test-SlotIsWebApp -Tool $Config.Tools.$wid2 -ToolId $wid2) } catch { $isWebFlags[$wi2] = $false }
        }
    }
    $scopes = @(Resolve-TaskWatcherSlotScopes -ToolIds $toolIdsForScopes -SlotHwnds $SlotHwnds -SlotOffline $SlotOffline -GeminiIsolated $geminiIsolated -WatchFlags $watchFlags -IsWebAppFlags $isWebFlags -WindowAliveResolver $WindowAliveResolver -WindowPidResolver $WindowPidResolver)

    # 单次进程枚举：门控 3 与 CPU 快照共用同一份快照（避免 2.5s 心跳里反复枚举）
    $liveTable = @(Get-TaskWatcherProcessTable -ProcessTable $ProcessTable)

    $effectiveBrainDir = ''
    if (-not [string]::IsNullOrWhiteSpace($AntigravityBrainDir)) {
        if (Test-Path -LiteralPath $AntigravityBrainDir) { $effectiveBrainDir = $AntigravityBrainDir }
    } elseif ($null -eq $ProcessTable) {
        $candBrain = Get-AntigravityBrainDirectory
        if (-not [string]::IsNullOrWhiteSpace($candBrain) -and (Test-Path -LiteralPath $candBrain)) {
            $effectiveBrainDir = $candBrain
        }
    }

    $effectiveDshDir = ''
    if (-not [string]::IsNullOrWhiteSpace($DshProjCacheDir)) {
        if (Test-Path -LiteralPath $DshProjCacheDir) { $effectiveDshDir = $DshProjCacheDir }
    } elseif ($null -eq $ProcessTable) {
        $candDsh = Get-DshProjCacheDirectory
        if (-not [string]::IsNullOrWhiteSpace($candDsh) -and (Test-Path -LiteralPath $candDsh)) {
            $effectiveDshDir = $candDsh
        }
    }

    $effectiveCodexDir = ''
    if (-not [string]::IsNullOrWhiteSpace($CodexSessionsDir)) {
        if (Test-Path -LiteralPath $CodexSessionsDir) { $effectiveCodexDir = $CodexSessionsDir }
    } elseif ($null -eq $ProcessTable) {
        $candCodex = Get-CodexSessionsDirectory
        if (-not [string]::IsNullOrWhiteSpace($candCodex) -and (Test-Path -LiteralPath $candCodex)) {
            $effectiveCodexDir = $candCodex
        }
    }

    $anchors = @()
    $modes = @()
    $cpuModes = @()
    $transcriptSlots = @()
    $dshSessionSlots = @()
    $codexRolloutSlots = @()
    $skipCpuSlots = @()
    $inactive = @()
    $inactiveReasons = @()
    for ($si0 = 0; $si0 -lt $slotCount; $si0++) {
        $anchors += 0
        $modes += 'none'
        $cpuModes += 'none'
        $transcriptSlots += $false
        $dshSessionSlots += $false
        $codexRolloutSlots += $false
        $skipCpuSlots += $false
        $inactive += $true
        $inactiveReasons += 'no-window'
    }
    for ($i = 0; $i -lt $slotCount; $i++) {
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
        $slotToolId = if ($i -lt @($toolIdsForScopes).Count) { ([string]@($toolIdsForScopes)[$i]).Trim().ToLowerInvariant() } else { '' }
        if ($mode -ne 'none' -and $slotToolId -eq 'antigravity' -and -not [string]::IsNullOrWhiteSpace($effectiveBrainDir)) {
            $transcriptSlots[$i] = $true
            $skipCpuSlots[$i] = $true
            $modes[$i] = 'transcript'
            $cpuModes[$i] = 'none'
        } elseif ($mode -ne 'none' -and $slotToolId -eq 'dsh' -and -not [string]::IsNullOrWhiteSpace($effectiveDshDir)) {
            $dshSessionSlots[$i] = $true
            $skipCpuSlots[$i] = $true
            $modes[$i] = 'dsh-session'
            $cpuModes[$i] = 'none'
        } elseif ($mode -ne 'none' -and ($slotToolId -eq 'chatgpt' -or $slotToolId -eq 'codex') -and -not [string]::IsNullOrWhiteSpace($effectiveCodexDir)) {
            $codexRolloutSlots[$i] = $true
            $skipCpuSlots[$i] = $true
            $modes[$i] = 'codex-rollout'
            $cpuModes[$i] = 'none'
        } else {
            $modes[$i] = $mode
            $cpuModes[$i] = $mode
        }
        $anchors[$i] = if ($mode -eq 'tree') { $anchorPid } else { 0 }
        if ($mode -ne 'none') {
            $inactive[$i] = $false
            $inactiveReasons[$i] = ''
        } else {
            $inactive[$i] = $true
            $inactiveReasons[$i] = $reason
            if ($reason -in @('watch-disabled', 'process-gone')) {
                if ($slotToolId -eq 'antigravity') {
                    try { $State.AntigravityTranscriptTracker = $null } catch { }
                } elseif ($slotToolId -eq 'dsh') {
                    try { $State.DshSessionTracker = $null } catch { }
                } elseif ($slotToolId -eq 'chatgpt' -or $slotToolId -eq 'codex') {
                    try { $State.CodexRolloutTracker = $null } catch { }
                }
            }
        }
    }

    # 状态归零 + 只在「原因变化」时记一次日志，避免 2.5s 刷屏
    if ($null -ne $Log) {
        $inactiveSig = (@(for ($i = 0; $i -lt $slotCount; $i++) { if ($inactive[$i]) { "$i=$($inactiveReasons[$i])" } }) -join ';')
        $prevInactiveSig = ''
        try { if ($State.PSObject.Properties['LastInactiveSignature']) { $prevInactiveSig = [string]$State.LastInactiveSignature } } catch { $prevInactiveSig = '' }
        if ($inactiveSig -ne $prevInactiveSig) {
            try { $State.LastInactiveSignature = $inactiveSig } catch { }
            for ($i = 0; $i -lt $slotCount; $i++) {
                if (-not $inactive[$i]) { continue }
                $slot = if ($i -lt @($State.Slots).Count) { $State.Slots[$i] } else { $null }
                $phase = if ($null -ne $slot) { [string]$slot.Phase } else { 'Idle' }
                if ($phase -ne 'Idle' -or ($null -ne $slot -and ([double]$slot.ActiveStreakSec -gt 0 -or $null -ne $slot.QuietStartUtc))) {
                    & $Log ("[TaskWatcher] slot={0} reset (window/process gone) reason={1} phase={2}" -f $i, $inactiveReasons[$i], $phase)
                }
            }
        }
    }

    $snapshots = Get-TaskWatcherCpuSnapshots -SlotProcessNames $names -SlotAnchorPids $anchors -SlotModes $cpuModes -ProcessTable $liveTable

    # 采样范围变化时记一次日志（便于确认「Gemini 隔离后只算自己的进程树」真的生效），平时不刷屏
    if ($null -ne $Log) {
        $anchorSig = (@(for ($i = 0; $i -lt $slotCount; $i++) { "$($modes[$i]):$($anchors[$i])" }) -join ',')
        $prevAnchorSig = ''
        try { if ($State.PSObject.Properties['LastAnchorSignature']) { $prevAnchorSig = [string]$State.LastAnchorSignature } } catch { $prevAnchorSig = '' }
        if ($anchorSig -ne $prevAnchorSig) {
            try { $State.LastAnchorSignature = $anchorSig } catch { }
            if (@($modes | Where-Object { $_ -ne 'none' }).Count -eq 0) {
                & $Log '[TaskWatcher] anchor scope -> none (no live window; nothing sampled)'
            } else {
                & $Log ("[TaskWatcher] anchor scope -> " + $anchorSig)
            }
        }
    }
    $previous = $State.CpuSnapshots
    $cores = [Environment]::ProcessorCount
    if ($cores -lt 1) { $cores = 1 }

    $percents = @()
    for ($i = 0; $i -lt $slotCount; $i++) {
        $cur = $null
        if ($snapshots.ContainsKey($i)) { $cur = $snapshots[$i] }
        $old = $null
        if ($null -ne $previous -and $previous.ContainsKey($i)) { $old = $previous[$i] }
        $deltaMs = Measure-TaskWatcherCpuDelta -Current $cur -Previous $old
        $percents += (Get-TaskWatcherCpuPercent -CpuDeltaMs $deltaMs -ElapsedMs $elapsedMs -LogicalCores $cores)
    }
    $State.CpuSnapshots = $snapshots

    $events = @(Update-TaskWatcherState -State $State -CpuPercent $percents -SlotInactive $inactive -NowUtc $NowUtc -BusyMinSeconds $BusyMinSeconds -IdleConfirmSeconds $IdleConfirmSeconds -FocusedSlot $FocusedSlot -SuppressWhenFocused $SuppressWhenFocused -UserIdleSeconds $UserIdleSeconds -FocusPolicy $FocusPolicy -SkipSlots $skipCpuSlots)

    $hasTranscriptSlot = ($transcriptSlots -contains $true)
    $hasDshSessionSlot = ($dshSessionSlots -contains $true)
    $hasCodexRolloutSlot = ($codexRolloutSlots -contains $true)
    if ($hasTranscriptSlot -or $hasDshSessionSlot -or $hasCodexRolloutSlot) {
        $tMuted = $false
        $tSilenceUntil = $null
        if ($null -ne $State.PSObject.Properties['SilenceUntilUtc']) { $tSilenceUntil = $State.SilenceUntilUtc }
        if ($null -ne $tSilenceUntil -and $NowUtc -lt [datetime]$tSilenceUntil) { $tMuted = $true }

        $tPolicy = 'SmartAfk'
        $tPolicyResolver = Get-Command -Name 'Resolve-TaskNotifyFocusPolicy' -ErrorAction SilentlyContinue
        if ($null -ne $tPolicyResolver) {
            $tPolicy = [string](Resolve-TaskNotifyFocusPolicy -Value $FocusPolicy)
        } elseif (-not [string]::IsNullOrWhiteSpace($FocusPolicy)) {
            switch ($FocusPolicy.Trim().ToLowerInvariant()) {
                'always' { $tPolicy = 'Always' }
                'mutefocused' { $tPolicy = 'MuteFocused' }
                default { $tPolicy = 'SmartAfk' }
            }
        }
        $tAfkThreshold = Get-TaskWatcherAfkThresholdSeconds
        $tIdleSec = $UserIdleSeconds
        if ([double]::IsNaN($tIdleSec) -or $tIdleSec -lt 0) { $tIdleSec = 0 }
        $tAfk = ($tIdleSec -ge $tAfkThreshold)

        $applySignalPoll = {
            param($SignalFlags, $PollResult)
            $emittedOut = @()
            for ($si = 0; $si -lt $slotCount; $si++) {
                if (-not $SignalFlags[$si]) { continue }
                $slot = $State.Slots[$si]
                if ($null -eq $slot) { continue }
                Initialize-TaskWatcherSlotExtendedFields -Slot $slot
                $slot.CpuPercent = 0.0
                $focusedNow = ($null -ne $FocusedSlot -and $si -lt $FocusedSlot.Count -and [bool]$FocusedSlot[$si])
                $compList = @($PollResult.Completions)
                if ($compList.Count -gt 0) {
                    foreach ($comp in $compList) {
                        $evKind = if ($comp.PSObject.Properties['EventKind'] -and [string]::Equals([string]$comp.EventKind, 'NeedsInput', [System.StringComparison]::OrdinalIgnoreCase)) { 'NeedsInput' } else { 'Done' }
                        $evPreview = if ($comp.PSObject.Properties['Preview'] -and $null -ne $comp.Preview) { [string]$comp.Preview } else { '' }
                        $suppressNow = $false
                        if ($focusedNow) {
                            switch ($tPolicy) {
                                'Always' { $suppressNow = $false }
                                'MuteFocused' { $suppressNow = [bool]$SuppressWhenFocused }
                                default { if ($SuppressWhenFocused -and -not $tAfk) { $suppressNow = $true } }
                            }
                        }
                        $slot.BusyDurationSec = [int]$comp.DurationSec
                        $slot.ActiveStartUtc = $null
                        $slot.LastActiveUtc = $null
                        $slot.QuietStartUtc = $null
                        $slot.ActiveStreakSec = 0.0
                        $slot.QuietStreakSec = 0.0
                        $slot.LastDoneUtc = [datetime]$comp.DoneUtc
                        $slot.LastEventKind = $evKind
                        $slot.LastEventUtc = [datetime]$comp.DoneUtc
                        $slot.LastPreview = $evPreview
                        if ($suppressNow) {
                            $slot.SuppressedCount = [int]$slot.SuppressedCount + 1
                            $slot.HasUnreadDone = $false
                            $slot.UnreadKind = ''
                            $slot.ManualUnread = $false
                            $slot.ManualUnreadPinnedFocus = $false
                            $slot.Phase = 'Idle'
                        } else {
                            $slot.Phase = $evKind
                            $slot.HasUnreadDone = $true
                            $slot.UnreadKind = $evKind
                            $slot.ManualUnread = $false
                            $slot.ManualUnreadPinnedFocus = $false
                            $slot.CompletionCount = [int]$slot.CompletionCount + 1
                            $emittedOut += [PSCustomObject]@{
                                SlotIndex   = $si
                                ToolId      = [string]$slot.ToolId
                                DurationSec = [int]$comp.DurationSec
                                Focused     = [bool]$focusedNow
                                Policy      = [string]$tPolicy
                                UserIdleSec = [double]$tIdleSec
                                DoneUtc     = [datetime]$comp.DoneUtc
                                EventKind   = $evKind
                                Preview     = $evPreview
                                Muted       = (Test-TaskWatcherSlotMuted -State $State -ToolId ([string]$slot.ToolId))
                            }
                        }
                    }
                } elseif ($tMuted) {
                    if ([string]$slot.Phase -eq 'Busy') { $slot.Phase = 'Idle' }
                } elseif ([bool]$PollResult.AnyInTurn) {
                    if ([string]$slot.Phase -eq 'NeedsInput' -and -not [bool]$slot.ManualUnread) {
                        $slot.HasUnreadDone = $false
                        $slot.UnreadKind = ''
                    }
                    $slot.Phase = 'Busy'
                } elseif ([string]$slot.Phase -eq 'Busy') {
                    $slot.Phase = 'Idle'
                }
            }
            return @($emittedOut)
        }

        if ($hasTranscriptSlot) {
            $agPoll = Invoke-AntigravityTranscriptPoll -State $State -BrainDir $effectiveBrainDir -NowUtc $NowUtc -BusyMinSeconds $BusyMinSeconds -Muted $tMuted
            $agEvs = @(& $applySignalPoll $transcriptSlots $agPoll)
            if ($agEvs.Count -gt 0) { $events += $agEvs }
        }
        if ($hasDshSessionSlot) {
            $dshPoll = Invoke-DshSessionPoll -State $State -ProjCacheDir $effectiveDshDir -NowUtc $NowUtc -BusyMinSeconds $BusyMinSeconds -Muted $tMuted
            $dshEvs = @(& $applySignalPoll $dshSessionSlots $dshPoll)
            if ($dshEvs.Count -gt 0) { $events += $dshEvs }
        }
        if ($hasCodexRolloutSlot) {
            $codexPoll = Invoke-CodexRolloutPoll -State $State -SessionsDir $effectiveCodexDir -NowUtc $NowUtc -BusyMinSeconds $BusyMinSeconds -Muted $tMuted
            $codexEvs = @(& $applySignalPoll $codexRolloutSlots $codexPoll)
            if ($codexEvs.Count -gt 0) { $events += $codexEvs }
        }
    }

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

function Test-TaskWatcherSlotMuted {
    <# 查询指定 ToolId 是否处于临时静音状态（静音仅关闭响铃/气泡/Webhook，保留顶栏提醒与收件箱）。 #>
    param(
        [AllowNull()] $State = $null,
        [AllowNull()][string]$ToolId = ''
    )
    if ($null -eq $State -or [string]::IsNullOrWhiteSpace($ToolId)) { return $false }
    Initialize-TaskWatcherExtendedState -State $State
    $key = $ToolId.Trim().ToLowerInvariant()
    return ($State.MutedToolIds.ContainsKey($key) -and [bool]$State.MutedToolIds[$key])
}

function Set-TaskWatcherSlotMuted {
    <# 设置/取消指定 ToolId 的临时静音状态。 #>
    param(
        [AllowNull()] $State = $null,
        [AllowNull()][string]$ToolId = '',
        [bool]$Muted = $true
    )
    if ($null -eq $State -or [string]::IsNullOrWhiteSpace($ToolId)) { return $false }
    Initialize-TaskWatcherExtendedState -State $State
    $key = $ToolId.Trim().ToLowerInvariant()
    if ($Muted) {
        $State.MutedToolIds[$key] = $true
        return $true
    }
    if ($State.MutedToolIds.ContainsKey($key)) {
        [void]$State.MutedToolIds.Remove($key)
    }
    return $false
}

function Add-TaskWatcherInboxItem {
    <# 向动态收件箱顶部插入一条新通知（最新优先，上限 20 条）。 #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [int]$SlotIndex = -1,
        [AllowNull()][string]$ToolId = '',
        [AllowNull()][string]$ToolName = '',
        [AllowNull()][string]$EventKind = 'Done',
        [int]$DurationSec = 0,
        [AllowNull()][string]$Preview = '',
        [datetime]$EventUtc = ([DateTime]::UtcNow),
        [bool]$Muted = $false,
        [bool]$IsUnread = $true
    )
    if ($null -eq $State) { return $null }
    Initialize-TaskWatcherExtendedState -State $State
    $id = [int]$State.NextInboxId
    if ($id -lt 1) { $id = 1 }
    $State.NextInboxId = $id + 1

    $kind = if ([string]::Equals([string]$EventKind, 'NeedsInput', [System.StringComparison]::OrdinalIgnoreCase)) { 'NeedsInput' } else { 'Done' }
    $tidStr = if ([string]::IsNullOrWhiteSpace($ToolId)) { '' } else { $ToolId.Trim() }
    $nameStr = if ([string]::IsNullOrWhiteSpace($ToolName)) { if ([string]::IsNullOrWhiteSpace($tidStr)) { 'AI' } else { $tidStr } } else { $ToolName.Trim() }
    $sec = if ($DurationSec -lt 0) { 0 } else { $DurationSec }
    $cleanPrev = Format-TaskWatcherPreviewText -Text $Preview -MaxLength 60

    $item = [PSCustomObject]@{
        Id          = [int]$id
        SlotIndex   = [int]$SlotIndex
        ToolId      = $tidStr
        ToolName    = $nameStr
        EventKind   = $kind
        DurationSec = [int]$sec
        Preview     = $cleanPrev
        EventUtc    = $EventUtc
        IsUnread    = [bool]$IsUnread
        Muted       = [bool]$Muted
    }
    $newList = @($item) + @($State.InboxItems)
    if ($newList.Count -gt 20) {
        $newList = @($newList[0..19])
    }
    $State.InboxItems = @($newList)
    return $item
}

function Get-TaskWatcherInboxItems {
    <# 读取动态收件箱条目（支持仅未读过滤）。 #>
    param(
        [AllowNull()] $State = $null,
        [switch]$UnreadOnly
    )
    if ($null -eq $State) { return @() }
    Initialize-TaskWatcherExtendedState -State $State
    $items = @($State.InboxItems | Where-Object { $null -ne $_ })
    if ($UnreadOnly) {
        return @($items | Where-Object { [bool]$_.IsUnread })
    }
    return @($items)
}

function Get-TaskWatcherUnreadInboxCount {
    <# 统计动态收件箱当前未读条数。 #>
    param([AllowNull()] $State = $null)
    if ($null -eq $State) { return 0 }
    Initialize-TaskWatcherExtendedState -State $State
    return @($State.InboxItems | Where-Object { $null -ne $_ -and [bool]$_.IsUnread }).Count
}

function Sync-TaskWatcherSlotUnreadFromInbox {
    <# 根据收件箱剩余未读条目回推对应槽位的徽标状态，保持胶囊与收件箱一致。 #>
    param(
        [Parameter(Mandatory = $true)] $State,
        [AllowNull()][string]$ToolId = '',
        [int]$SlotIndex = -1,
        [bool]$MarkManual = $false
    )
    if ($null -eq $State -or $null -eq $State.Slots) { return }
    Initialize-TaskWatcherExtendedState -State $State
    $slotsArr = @($State.Slots)
    $tidNorm = if ([string]::IsNullOrWhiteSpace($ToolId)) { '' } else { $ToolId.Trim() }

    $targetIdxList = @()
    if (-not [string]::IsNullOrWhiteSpace($tidNorm)) {
        for ($i = 0; $i -lt $slotsArr.Count; $i++) {
            $sl = $slotsArr[$i]
            if ($null -ne $sl -and [string]::Equals([string]$sl.ToolId, $tidNorm, [System.StringComparison]::OrdinalIgnoreCase)) {
                $targetIdxList += $i
            }
        }
    }
    if ($targetIdxList.Count -eq 0 -and $SlotIndex -ge 0 -and $SlotIndex -lt $slotsArr.Count) {
        $targetIdxList += $SlotIndex
    }

    foreach ($tIdx in $targetIdxList) {
        $sl = $slotsArr[$tIdx]
        if ($null -eq $sl) { continue }
        Initialize-TaskWatcherSlotExtendedFields -Slot $sl
        $unreadMatches = @($State.InboxItems | Where-Object {
            if ($null -eq $_ -or -not [bool]$_.IsUnread) { return $false }
            if (-not [string]::IsNullOrWhiteSpace($tidNorm)) {
                return [string]::Equals([string]$_.ToolId, $tidNorm, [System.StringComparison]::OrdinalIgnoreCase)
            }
            return ([int]$_.SlotIndex -eq $tIdx)
        })
        if ($unreadMatches.Count -gt 0) {
            $hasNi = (@($unreadMatches | Where-Object { [string]$_.EventKind -eq 'NeedsInput' }).Count -gt 0)
            $bestKind = if ($hasNi) { 'NeedsInput' } else { 'Done' }
            $sl.HasUnreadDone = $true
            $sl.UnreadKind = $bestKind
            if ([string]$sl.Phase -ne 'Busy') { $sl.Phase = $bestKind }
            if ($MarkManual) {
                $sl.ManualUnread = $true
                $sl.ManualUnreadPinnedFocus = $false
            }
        } else {
            $sl.HasUnreadDone = $false
            $sl.UnreadKind = ''
            $sl.ManualUnread = $false
            $sl.ManualUnreadPinnedFocus = $false
            if ([string]$sl.Phase -in @('Done', 'NeedsInput')) { $sl.Phase = 'Idle' }
        }
    }
}

function Set-TaskWatcherInboxItemRead {
    <# 切换单条收件箱条目的已读/未读状态，并同步对应槽位徽标。 #>
    param(
        [AllowNull()] $State = $null,
        [int]$Id = 0,
        [bool]$IsUnread = $false
    )
    if ($null -eq $State -or $Id -le 0) { return $false }
    Initialize-TaskWatcherExtendedState -State $State
    $found = $null
    foreach ($it in @($State.InboxItems)) {
        if ($null -ne $it -and [int]$it.Id -eq $Id) {
            $found = $it
            break
        }
    }
    if ($null -eq $found) { return $false }
    $found.IsUnread = [bool]$IsUnread
    Sync-TaskWatcherSlotUnreadFromInbox -State $State -ToolId ([string]$found.ToolId) -SlotIndex ([int]$found.SlotIndex) -MarkManual ([bool]$IsUnread)
    return $true
}

function Mark-AllTaskWatcherInboxRead {
    <# 全部标为已读并熄灭所有槽位的未读提醒。 #>
    param([AllowNull()] $State = $null)
    if ($null -eq $State) { return 0 }
    Initialize-TaskWatcherExtendedState -State $State
    $changed = 0
    foreach ($it in @($State.InboxItems)) {
        if ($null -ne $it -and [bool]$it.IsUnread) {
            $it.IsUnread = $false
            $changed++
        }
    }
    foreach ($sl in @($State.Slots)) {
        if ($null -eq $sl) { continue }
        Initialize-TaskWatcherSlotExtendedFields -Slot $sl
        if ([bool]$sl.HasUnreadDone) { $changed++ }
        $sl.HasUnreadDone = $false
        $sl.UnreadKind = ''
        $sl.ManualUnread = $false
        $sl.ManualUnreadPinnedFocus = $false
        if ([string]$sl.Phase -in @('Done', 'NeedsInput')) { $sl.Phase = 'Idle' }
    }
    return $changed
}

function Clear-TaskWatcherInbox {
    <# 清空收件箱条目：-OnlyRead 仅移除已读；否则保留未读的 NeedsInput（等你确认项不可直接清掉）。 #>
    param(
        [AllowNull()] $State = $null,
        [switch]$OnlyRead
    )
    if ($null -eq $State) { return 0 }
    Initialize-TaskWatcherExtendedState -State $State
    $before = @($State.InboxItems).Count
    $kept = @()
    $removed = @()
    foreach ($it in @($State.InboxItems)) {
        if ($null -eq $it) { continue }
        $keep = if ($OnlyRead) {
            [bool]$it.IsUnread
        } else {
            ([bool]$it.IsUnread -and [string]$it.EventKind -eq 'NeedsInput')
        }
        if ($keep) {
            $kept += $it
        } else {
            $removed += $it
        }
    }
    $State.InboxItems = @($kept)
    if (-not $OnlyRead) {
        foreach ($rm in $removed) {
            if ([bool]$rm.IsUnread) {
                Sync-TaskWatcherSlotUnreadFromInbox -State $State -ToolId ([string]$rm.ToolId) -SlotIndex ([int]$rm.SlotIndex)
            }
        }
    }
    return ($before - $kept.Count)
}

function Set-TaskWatcherSlotManualUnread {
    <# 右键将某槽位手动标回未读（稍后处理），必要时补写收件箱条目并置 PinnedFocus 防当拍自清。 #>
    param(
        [AllowNull()] $State = $null,
        [int]$SlotIndex = -1,
        [AllowNull()][string]$ToolName = '',
        [AllowNull()][string]$EventKind = '',
        [bool]$IsCurrentlyFocused = $false
    )
    if ($null -eq $State -or $null -eq $State.Slots) { return $false }
    Initialize-TaskWatcherExtendedState -State $State
    $slotsArr = @($State.Slots)
    if ($SlotIndex -lt 0 -or $SlotIndex -ge $slotsArr.Count) { return $false }
    $slot = $slotsArr[$SlotIndex]
    if ($null -eq $slot) { return $false }
    Initialize-TaskWatcherSlotExtendedFields -Slot $slot

    $kind = ''
    if ([string]::Equals([string]$EventKind, 'NeedsInput', [System.StringComparison]::OrdinalIgnoreCase)) {
        $kind = 'NeedsInput'
    } elseif ([string]::Equals([string]$EventKind, 'Done', [System.StringComparison]::OrdinalIgnoreCase)) {
        $kind = 'Done'
    } elseif ([string]$slot.LastEventKind -in @('NeedsInput', 'Done')) {
        $kind = [string]$slot.LastEventKind
    } else {
        $kind = 'Done'
    }

    $slot.HasUnreadDone = $true
    $slot.UnreadKind = $kind
    $slot.LastEventKind = $kind
    if ([string]$slot.Phase -ne 'Busy') { $slot.Phase = $kind }
    $slot.ManualUnread = $true
    $slot.ManualUnreadPinnedFocus = [bool]$IsCurrentlyFocused

    $tid = [string]$slot.ToolId
    $matchedItem = $null
    foreach ($it in @($State.InboxItems)) {
        if ($null -eq $it) { continue }
        $matchByTid = (-not [string]::IsNullOrWhiteSpace($tid) -and [string]::Equals([string]$it.ToolId, $tid, [System.StringComparison]::OrdinalIgnoreCase))
        $matchByIdx = ([string]::IsNullOrWhiteSpace($tid) -and [int]$it.SlotIndex -eq $SlotIndex)
        if ($matchByTid -or $matchByIdx) {
            $matchedItem = $it
            break
        }
    }
    if ($null -ne $matchedItem) {
        $matchedItem.IsUnread = $true
    } else {
        $evtUtc = if ($null -ne $slot.LastEventUtc) { [datetime]$slot.LastEventUtc } elseif ($null -ne $slot.LastDoneUtc) { [datetime]$slot.LastDoneUtc } else { [DateTime]::UtcNow }
        $isMutedNow = Test-TaskWatcherSlotMuted -State $State -ToolId $tid
        [void](Add-TaskWatcherInboxItem -State $State -SlotIndex $SlotIndex -ToolId $tid -ToolName $ToolName -EventKind $kind -DurationSec ([int]$slot.BusyDurationSec) -Preview ([string]$slot.LastPreview) -EventUtc $evtUtc -Muted $isMutedNow -IsUnread $true)
    }
    return $true
}