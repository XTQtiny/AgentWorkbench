#requires -Version 5.1
Set-StrictMode -Version Latest

function Get-DefaultConfigPath {
    $here = Split-Path -Parent $PSScriptRoot
    return Join-Path $here 'config.json'
}

function Resolve-AppDisplayName {
    <#
      外部展示名：空字符串/纯空格一律回落为默认「Agent工作台」。
    #>
    param([AllowNull()][string]$Value = '')
    if ([string]::IsNullOrWhiteSpace($Value)) { return 'Agent工作台' }
    return $Value.Trim()
}

function Get-WorkbenchDisplayName {
    param([AllowNull()]$Config = $null)
    $v = ''
    if ($null -ne $Config -and $Config.PSObject.Properties['AppDisplayName']) { $v = [string]$Config.AppDisplayName }
    return (Resolve-AppDisplayName -Value $v)
}

function ConvertTo-StrictBool {
    <#
      严格布尔解析：JSON 里被写成字符串的 "false"/"0"/"off"/"no" 必须解析成 $false。
      PowerShell 的 [bool]"false" 是 $true —— 直接用会把用户关掉的开关又打开。
    #>
    param([AllowNull()] $Value = $null, [bool]$Default = $false)
    if ($null -eq $Value) { return $Default }
    if ($Value -is [bool]) { return $Value }
    if ($Value -is [int] -or $Value -is [long] -or $Value -is [double]) { return ([double]$Value -ne 0) }
    $s = ([string]$Value).Trim()
    if ([string]::IsNullOrWhiteSpace($s)) { return $Default }
    switch -Regex ($s) {
        '^(?i)(true|1|yes|on|enabled)$' { return $true }
        '^(?i)(false|0|no|off|disabled)$' { return $false }
    }
    return $Default
}
function Resolve-ToolLaunchMode {
    <# 工具启动方式归一化：仅支持 Native（默认）与 ExternalLauncher，其余一律回落 Native。 #>
    param([AllowNull()][string]$Value = '')
    if ([string]::IsNullOrWhiteSpace($Value)) { return 'Native' }
    switch ($Value.Trim().ToLowerInvariant()) {
        'externallauncher' { return 'ExternalLauncher' }
        'external'         { return 'ExternalLauncher' }
        'codexplusplus'    { return 'ExternalLauncher' }
        'codex++'          { return 'ExternalLauncher' }
        'native'           { return 'Native' }
        default            { return 'Native' }
    }
}

function Resolve-ExpandedEnvPath {
    <# 展开路径中的环境变量（如 %LOCALAPPDATA% / %USERPROFILE%），原配置文本保持不改写。 #>
    param([AllowNull()][string]$Path = '')
    $raw = ([string]$Path).Trim()
    if ([string]::IsNullOrWhiteSpace($raw)) { return '' }
    try { return ([System.Environment]::ExpandEnvironmentVariables($raw)).Trim() } catch { return $raw }
}

function Test-ToolUsesExternalLauncher {
    <# 槽位是否启用「外部启动器」模式（桌面槽位且 LaunchMode=ExternalLauncher）。 #>
    param([AllowNull()] $Tool = $null)
    if ($null -eq $Tool) { return $false }
    if ($Tool.PSObject.Properties['AppType'] -and [string]$Tool.AppType -eq 'WebApp') { return $false }
    if (-not $Tool.PSObject.Properties['LaunchMode']) { return $false }
    return ((Resolve-ToolLaunchMode -Value ([string]$Tool.LaunchMode)) -eq 'ExternalLauncher')
}

function Get-ToolTargetProcessName {
    <# 解析目标窗口进程名：优先 TargetProcessName，留空回落 ProcessName（绝不回落启动器进程名）。 #>
    param([AllowNull()] $Tool = $null)
    if ($null -eq $Tool) { return '' }
    if ($Tool.PSObject.Properties['TargetProcessName']) {
        $tp = ([string]$Tool.TargetProcessName).Trim()
        if (-not [string]::IsNullOrWhiteSpace($tp)) {
            if ($tp.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $tp = $tp.Substring(0, $tp.Length - 4) }
            return $tp
        }
    }
    if ($Tool.PSObject.Properties['ProcessName']) {
        $pn = ([string]$Tool.ProcessName).Trim()
        if ($pn.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $pn = $pn.Substring(0, $pn.Length - 4) }
        return $pn
    }
    return ''
}

function Get-ToolLauncherProcessName {
    <# 从 LauncherPath 推导外部启动器进程名（如 codex-plus-plus），用于运行态探测与目标窗排除。 #>
    param([AllowNull()] $Tool = $null)
    if ($null -eq $Tool -or -not $Tool.PSObject.Properties['LauncherPath']) { return '' }
    $expanded = Resolve-ExpandedEnvPath -Path ([string]$Tool.LauncherPath)
    if ([string]::IsNullOrWhiteSpace($expanded)) { return '' }
    try { return ([System.IO.Path]::GetFileNameWithoutExtension($expanded)).Trim() } catch { return '' }
}

function Get-DefaultEdgeExePath {
    <# 动态探测本机 Edge：Program Files (x86) -> Program Files -> 标准回落路径（绝不写死某一台机器的布局）。 #>
    $rel = 'Microsoft\Edge\Application\msedge.exe'
    $candidates = @()
    foreach ($base in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$base)) { $candidates += (Join-Path ([string]$base) $rel) }
    }
    foreach ($c in @($candidates)) { if (Test-Path -LiteralPath $c) { return $c } }
    if (@($candidates).Count -gt 0) { return [string]$candidates[0] }
    return 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
}
function New-DefaultWorkbenchConfig {
    $localAppData = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($localAppData)) {
        $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
    }

    return [PSCustomObject]@{
        AppDisplayName     = 'Agent工作台'
        Mode               = 'Grid2x2'
        EnabledLayouts     = @('Split1x2', 'Triple1Plus2', 'Triple1x3', 'Grid2x2')
        PrimaryRatio       = 0.58
        GridSplitX         = 0.50
        GridSplitY         = 0.50
        Hotkey             = 'Ctrl+Alt+Space'
        AltTabToggleHotkey = 'Alt+Oem3'
        ZoomHotkey         = 'Alt+Q'
        SlotHotkeys        = @('Alt+1', 'Alt+2', 'Alt+3', 'Alt+4')
        LinkGroupEnabled   = $true
        SingleAltTabMode   = $true
        AutoLaunchOnStart  = $false
        ThemeName          = 'DeepCharcoal'
        WindowCornerMode   = 'Round'
        DragLockPolicy     = 'Focus1Plus2Only'
        ActiveBorderGlow   = $true
        IpPrivacyMode      = 'Masked'
        TopBarDeclutter    = $true
        CloseAction        = 'ExitAndRestore'
        ExitCloseApps      = $false
        EnableNativeDllCache = $true
        AutoAlignOnWake    = $true
        EnableLogRotation  = $true
        LogMaxSizeMB       = 2
    # 启动护航期上限：45s 覆盖 DSH 偶发 25~35s 慢启动；全槽位就绪会提前结束，不额外耗时。
    StartupSettleMs    = 45000
        EnableTaskWatcher  = $true
        TaskNotifyBadge    = $true
        TaskNotifySound    = $false
        TaskNotifyToast    = $false
        TaskNotifyWebhook  = $false
        TaskNotifyWebhookIncludePreview = $false
        WebhookProvider    = 'WeCom'
        WebhookUrl         = ''
        TaskNotifyFocusPolicy = 'SmartAfk'
        TaskBusyMinSeconds = 15
        TaskIdleConfirmSeconds = 4
        GeminiIsolatedProfile = $true
        EnableSlotPasteHotkeys = $true
        SlotPasteHotkeys   = @('Alt+Shift+1', 'Alt+Shift+2', 'Alt+Shift+3', 'Alt+Shift+4')
        # 后台黑框自动隐藏：标题命中且是控制台窗口 -> SW_HIDE（只隐藏，绝不结束进程）
        AutoHideNoiseWindowTitles = @('dsh-market-index')
        TopBarHeightDip    = 26
        PaneGapPx          = 8
        StagePaddingPx     = 6
        BackdropEnabled    = $true
        BackdropColor      = '#0D1017'
        ProxyGate          = [PSCustomObject]@{
            ScriptPath = Join-Path $localAppData 'ProxyGate\ProxyGate.ps1'
            ProxyPort  = 7890
            AllowTun   = $false
            App        = 'antigravity'
        }
        Layouts      = [PSCustomObject]@{
            Grid2x2     = @('antigravity', 'gemini', 'dsh', 'workbuddy')
            Focus1Plus2 = @('antigravity', 'gemini', 'dsh', 'workbuddy')
            Split1x2    = @('antigravity', 'gemini', 'dsh', 'workbuddy')
            Triple1Plus2 = @('antigravity', 'gemini', 'dsh', 'workbuddy')
            Triple1x3    = @('antigravity', 'gemini', 'dsh', 'workbuddy')
        }
        Tools        = [PSCustomObject]@{
            antigravity = [PSCustomObject]@{
                Id           = 'antigravity'
                Enabled                 = $true
                DisplayName  = 'Antigravity'
                AccentColor  = '#3B82F6'
                ProcessName  = 'Antigravity'
                ExePath      = Join-Path $localAppData 'Programs\antigravity\Antigravity.exe'
                WorkingDirectory = (Join-Path $localAppData 'Programs\antigravity')
                LaunchViaShortcut       = $false
                Arguments               = '--force-device-scale-factor=1.25'
                UseProxyGate            = $false
                AllowGhostProcessCleanup = $false
                AppType                 = 'Desktop'
                IsolatedProfileDir                 = ''
                Url                 = ''
                WindowClass                 = ''
                TitleKeywords                 = ''
                CloseOnExit             = $true
                WatchTasks             = $true
                LaunchMode              = 'Native'
                LauncherPath            = ''
                LauncherArguments       = ''
                TargetProcessName       = ''
                LauncherTimeoutMs       = 45000
                RequireEnhancedMode     = $false
            }
            gemini      = [PSCustomObject]@{
                Id                      = 'gemini'
                Enabled                 = $true
                DisplayName             = 'Gemini 网页版'
                AccentColor             = '#8B5CF6'
                ProcessName             = 'msedge'
                ExePath                 = (Get-DefaultEdgeExePath)
                WorkingDirectory        = ''
                LaunchViaShortcut       = $false
                Arguments               = '--app=https://gemini.google.com'
                UseProxyGate            = $false
                AllowGhostProcessCleanup = $false
                AppType                 = 'WebApp'
                Url                     = 'https://gemini.google.com'
                IsolatedProfileDir      = (Join-Path $localAppData 'WorkbenchData\edge-gemini-profile')
                WindowClass             = ''
                TitleKeywords           = ''
                CloseOnExit             = $true
                WatchTasks             = $false
                LaunchMode              = 'Native'
                LauncherPath            = ''
                LauncherArguments       = ''
                TargetProcessName       = ''
                LauncherTimeoutMs       = 45000
                RequireEnhancedMode     = $false
            }
            dsh         = [PSCustomObject]@{
                Id                      = 'dsh'
                Enabled                 = $true
                DisplayName             = 'DSH'
                AccentColor             = '#06B6D4'
                ProcessName             = 'DeepSeek Harness'
                ExePath                 = (Join-Path $localAppData 'Programs\DeepSeek Harness\DeepSeek Harness.exe')
                WorkingDirectory        = (Join-Path $localAppData 'Programs\DeepSeek Harness')
                LaunchViaShortcut       = $false
                Arguments               = '--force-device-scale-factor=1.0'
                UseProxyGate            = $false
                AllowGhostProcessCleanup = $true
                AppType                 = 'Desktop'
                IsolatedProfileDir                 = ''
                Url                 = ''
                WindowClass                 = ''
                TitleKeywords                 = ''
                CloseOnExit             = $true
                WatchTasks             = $true
                LaunchMode              = 'Native'
                LauncherPath            = ''
                LauncherArguments       = ''
                TargetProcessName       = ''
                LauncherTimeoutMs       = 45000
                RequireEnhancedMode     = $false
            }
            workbuddy   = [PSCustomObject]@{
                Id                      = 'workbuddy'
                Enabled                 = $true
                DisplayName             = 'WorkBuddy'
                AccentColor             = '#10B981'
                ProcessName             = 'WorkBuddy'
                ExePath                 = (Join-Path $localAppData 'Programs\WorkBuddy\WorkBuddy.exe')
                WorkingDirectory        = (Join-Path $localAppData 'Programs\WorkBuddy')
                LaunchViaShortcut       = $true
                Arguments               = '--force-device-scale-factor=1.0'
                UseProxyGate            = $false
                AllowGhostProcessCleanup = $true
                AppType                 = 'Desktop'
                IsolatedProfileDir                 = ''
                Url                 = ''
                WindowClass                 = ''
                TitleKeywords                 = ''
                CloseOnExit             = $true
                WatchTasks             = $true
                LaunchMode              = 'Native'
                LauncherPath            = ''
                LauncherArguments       = ''
                TargetProcessName       = ''
                LauncherTimeoutMs       = 45000
                RequireEnhancedMode     = $false
            }
        }
    }
}

function Clamp-RatioRange {
    param([double]$Value, [double]$Min, [double]$Max, [double]$Fallback)
    if ([double]::IsNaN($Value) -or [double]::IsInfinity($Value)) { return $Fallback }
    if ($Value -lt $Min) { return $Min }
    if ($Value -gt $Max) { return $Max }
    return [Math]::Round($Value, 2)
}

function Clamp-PrimaryRatio {
    param([double]$Ratio)
    return Clamp-RatioRange -Value $Ratio -Min 0.50 -Max 0.65 -Fallback 0.58
}

function Resolve-TaskNotifyFocusPolicy {
    <# 前台防打扰策略归一化：SmartAfk（默认）/ Always / MuteFocused，其余一律回落 SmartAfk。 #>
    param([AllowNull()][string]$Value = '')
    if ([string]::IsNullOrWhiteSpace($Value)) { return 'SmartAfk' }
    switch ($Value.Trim().ToLowerInvariant()) {
        'smartafk'     { return 'SmartAfk' }
        'smart'        { return 'SmartAfk' }
        'afk'          { return 'SmartAfk' }
        'always'       { return 'Always' }
        'mutefocused'  { return 'MuteFocused' }
        'mute'         { return 'MuteFocused' }
        default        { return 'SmartAfk' }
    }
}

function Clamp-IntRange {
    <# 整数夹紧：越界夹到边界，非数值回落默认值。 #>
    param([double]$Value, [int]$Min, [int]$Max, [int]$Fallback)
    if ([double]::IsNaN($Value) -or [double]::IsInfinity($Value)) { return $Fallback }
    if ($Value -lt $Min) { return $Min }
    if ($Value -gt $Max) { return $Max }
    return [int][Math]::Round($Value)
}

function Resolve-WebhookProvider {
    <# 推送协议归一化：仅接受 WeCom / ServerChan / PushPlus / CustomJson，未知一律回落 WeCom。 #>
    param([AllowNull()][string]$Value = '')
    if ([string]::IsNullOrWhiteSpace($Value)) { return 'WeCom' }
    switch ($Value.Trim().ToLowerInvariant()) {
        'wecom'      { return 'WeCom' }
        'wechat'     { return 'WeCom' }
        'serverchan' { return 'ServerChan' }
        'server'     { return 'ServerChan' }
        'sct'        { return 'ServerChan' }
        'pushplus'   { return 'PushPlus' }
        'customjson' { return 'CustomJson' }
        'custom'     { return 'CustomJson' }
        default      { return 'WeCom' }
    }
}

function Get-ConfigToolIds {
    <# 返回配置中全部槽位 ToolId：先按内置 4 槽默认顺序，再保留配置中新增的自定义槽位（如 chatgpt）。 #>
    param([AllowNull()] $Config = $null)
    $builtin = @('antigravity', 'gemini', 'dsh', 'workbuddy')
    if ($null -eq $Config -or -not $Config.PSObject.Properties['Tools'] -or $null -eq $Config.Tools) {
        return @($builtin)
    }
    $out = @()
    foreach ($b in $builtin) {
        if ($Config.Tools.PSObject.Properties[$b] -and $null -ne $Config.Tools.$b) { $out += $b }
    }
    foreach ($prop in $Config.Tools.PSObject.Properties) {
        $k = ([string]$prop.Name).Trim()
        if ([string]::IsNullOrWhiteSpace($k)) { continue }
        if ($null -eq $prop.Value) { continue }
        if ($out -notcontains $k) { $out += $k }
    }
    if ($out.Count -eq 0) { return @($builtin) }
    return @($out)
}

function Normalize-SlotArray {
    param(
        $Candidate,
        [string[]]$Fallback,
        [AllowNull()][string[]]$ValidIds = $null
    )
    $validIds = if ($null -ne $ValidIds -and @($ValidIds).Count -gt 0) { @($ValidIds) } else { @('antigravity', 'gemini', 'dsh', 'workbuddy') }
    $fb = @()
    foreach ($f in @($Fallback)) {
        $fs = ([string]$f).Trim()
        if (-not [string]::IsNullOrWhiteSpace($fs) -and ($validIds -contains $fs) -and ($fb -notcontains $fs)) { $fb += $fs }
    }
    foreach ($vid in $validIds) { if ($fb -notcontains $vid) { $fb += $vid } }
    if ($null -eq $Candidate) { return @($fb) }
    $rawArr = @($Candidate | ForEach-Object { ([string]$_).Trim() })
    if ($rawArr.Count -eq 0) { return @($fb) }
    $seen = @()
    foreach ($item in $rawArr) {
        if ([string]::IsNullOrWhiteSpace($item)) { return @($fb) }
        if ($validIds -notcontains $item) { return @($fb) }
        if ($seen -contains $item) { return @($fb) }
        $seen += $item
    }
    if ($seen.Count -eq $validIds.Count) { return @($seen) }
    $builtin = @('antigravity', 'gemini', 'dsh', 'workbuddy')
    $allBuiltinPresent = $true
    foreach ($b in $builtin) {
        if (($validIds -contains $b) -and ($seen -notcontains $b)) { $allBuiltinPresent = $false; break }
    }
    if ($allBuiltinPresent -and $validIds.Count -gt $builtin.Count) {
        $upgraded = @($seen)
        foreach ($vid in $validIds) { if ($upgraded -notcontains $vid) { $upgraded += $vid } }
        return @($upgraded)
    }
    return @($fb)
}

function Merge-WorkbenchConfig {
    param($Raw)
    $def = New-DefaultWorkbenchConfig
    if ($null -eq $Raw) { return $def }

    # 发现配置中新增的自定义槽位（如第 5 槽 chatgpt）：在不破坏默认 4 槽的前提下动态扩展工具表、布局与热键默认值
    $builtinToolIds = @('antigravity', 'gemini', 'dsh', 'workbuddy')
    $extraToolIds = @()
    if ($Raw.PSObject.Properties['Tools'] -and $null -ne $Raw.Tools) {
        foreach ($prop in $Raw.Tools.PSObject.Properties) {
            $ek = ([string]$prop.Name).Trim()
            if ([string]::IsNullOrWhiteSpace($ek)) { continue }
            if ($builtinToolIds -contains $ek) { continue }
            if ($ek -notmatch '^[A-Za-z0-9_-]{1,32}$') { continue }
            if ($null -eq $prop.Value) { continue }
            $extraToolIds += $ek
            $def.Tools | Add-Member -NotePropertyName $ek -NotePropertyValue ([PSCustomObject]@{
                Id                       = $ek
                Enabled                  = $true
                AccentColor              = '#10A37F'
                UseProxyGate             = $false
                DisplayName              = $ek
                AppType                  = 'Desktop'
                ExePath                  = ''
                WorkingDirectory         = ''
                Arguments                = ''
                Url                      = ''
                ProcessName              = ''
                WindowClass              = ''
                TitleKeywords            = ''
                CloseOnExit              = $true
                LaunchViaShortcut        = $false
                AllowGhostProcessCleanup = $false
                IsolatedProfileDir       = ''
                WatchTasks               = $true
                LaunchMode               = 'Native'
                LauncherPath             = ''
                LauncherArguments        = ''
                TargetProcessName        = ''
                LauncherTimeoutMs        = 45000
                RequireEnhancedMode      = $false
            }) -Force
        }
    }
    $allToolIds = @($builtinToolIds + $extraToolIds)
    $slotCount = $allToolIds.Count
    if ($slotCount -gt 4) {
        for ($sk = 4; $sk -lt $slotCount; $sk++) {
            $def.SlotHotkeys = @($def.SlotHotkeys) + ("Alt+$($sk + 1)")
            $def.SlotPasteHotkeys = @($def.SlotPasteHotkeys) + ("Alt+Shift+$($sk + 1)")
        }
        foreach ($lName in @('Grid2x2', 'Focus1Plus2', 'Split1x2', 'Triple1Plus2', 'Triple1x3')) {
            $def.Layouts.$lName = @(@($def.Layouts.$lName) + $extraToolIds)
        }
    }

    if ($Raw.PSObject.Properties['AppDisplayName']) {
        $def.AppDisplayName = Resolve-AppDisplayName -Value ([string]$Raw.AppDisplayName)
    }
    if ($Raw.PSObject.Properties['Mode']) {
        # 规范名归一化后逐项比对：Triple1Plus2 / Triple1x3 必须能落盘，
        # 否则「点顶栏布局按钮切到 1+2」会被这里静默回退成 Grid2x2（表现为点不动）。
        $rawMode = [string]$Raw.Mode
        $canonMode = ''
        switch -Regex ($rawMode) {
            '^(?i)quad2x2$' { $canonMode = 'Grid2x2' }
            '^(?i)grid2x2$' { $canonMode = 'Grid2x2' }
            '^(?i)focus1plus2$' { $canonMode = 'Focus1Plus2' }
            '^(?i)focus1plus3$' { $canonMode = 'Focus1Plus2' }
            '^(?i)split1x2$' { $canonMode = 'Split1x2' }
            '^(?i)triple1plus2$' { $canonMode = 'Triple1Plus2' }
            '^(?i)triple1x3$' { $canonMode = 'Triple1x3' }
        }
        if (-not [string]::IsNullOrWhiteSpace($canonMode)) { $def.Mode = $canonMode }
    }
    if ($Raw.PSObject.Properties['PrimaryRatio']) {
        try {
            $def.PrimaryRatio = Clamp-PrimaryRatio -Ratio ([double]$Raw.PrimaryRatio)
        } catch { }
    }
    if ($Raw.PSObject.Properties['GridSplitX']) {
        try { $def.GridSplitX = Clamp-RatioRange -Value ([double]$Raw.GridSplitX) -Min 0.35 -Max 0.65 -Fallback 0.50 } catch { }
    }
    if ($Raw.PSObject.Properties['GridSplitY']) {
        try { $def.GridSplitY = Clamp-RatioRange -Value ([double]$Raw.GridSplitY) -Min 0.35 -Max 0.65 -Fallback 0.50 } catch { }
    }
    if ($Raw.PSObject.Properties['Hotkey'] -and -not [string]::IsNullOrWhiteSpace([string]$Raw.Hotkey)) {
        $def.Hotkey = [string]$Raw.Hotkey
    }
    if ($Raw.PSObject.Properties['AltTabToggleHotkey'] -and -not [string]::IsNullOrWhiteSpace([string]$Raw.AltTabToggleHotkey)) {
        $def.AltTabToggleHotkey = [string]$Raw.AltTabToggleHotkey
    }
    if ($Raw.PSObject.Properties['ZoomHotkey'] -and -not [string]::IsNullOrWhiteSpace([string]$Raw.ZoomHotkey)) {
        $def.ZoomHotkey = [string]$Raw.ZoomHotkey
    }
    if ($Raw.PSObject.Properties['SlotHotkeys'] -and $null -ne $Raw.SlotHotkeys) {
        $candKeys = @($Raw.SlotHotkeys | ForEach-Object { [string]$_ })
        if ($candKeys.Count -eq $slotCount -or ($slotCount -gt 4 -and $candKeys.Count -eq 4)) {
            $kLim = [Math]::Min($candKeys.Count, $slotCount)
            for ($k = 0; $k -lt $kLim; $k++) {
                if (-not [string]::IsNullOrWhiteSpace($candKeys[$k])) {
                    $def.SlotHotkeys[$k] = $candKeys[$k].Trim()
                }
            }
        }
    }
    if ($Raw.PSObject.Properties['LinkGroupEnabled']) {
        $def.LinkGroupEnabled = [bool]$Raw.LinkGroupEnabled
    } elseif ($Raw.PSObject.Properties['LockLayout']) {
        $def.LinkGroupEnabled = [bool]$Raw.LockLayout
    }
    if ($Raw.PSObject.Properties['SingleAltTabMode']) {
        $def.SingleAltTabMode = [bool]$Raw.SingleAltTabMode
    }
    if ($Raw.PSObject.Properties['AutoLaunchOnStart']) {
        $def.AutoLaunchOnStart = [bool]$Raw.AutoLaunchOnStart
    }
    if ($Raw.PSObject.Properties['ThemeName'] -and -not [string]::IsNullOrWhiteSpace([string]$Raw.ThemeName)) {
        $def.ThemeName = ([string]$Raw.ThemeName).Trim()
    }
    if ($Raw.PSObject.Properties['WindowCornerMode']) {
        $cm = [string]$Raw.WindowCornerMode
        if ($cm -in @('Round', 'RoundSmall', 'DoNotRound')) { $def.WindowCornerMode = $cm }
    }
    if ($Raw.PSObject.Properties['DragLockPolicy']) {
        $dp = [string]$Raw.DragLockPolicy
        if ($dp -in @('Focus1Plus2Only', 'LockAll', 'FreeAll')) { $def.DragLockPolicy = $dp }
    }
    if ($Raw.PSObject.Properties['ActiveBorderGlow']) {
        $def.ActiveBorderGlow = [bool]$Raw.ActiveBorderGlow
    }
    if ($Raw.PSObject.Properties['IpPrivacyMode']) {
        $ipm = [string]$Raw.IpPrivacyMode
        if ($ipm -in @('Full', 'Masked', 'DotOnly', 'Hidden')) { $def.IpPrivacyMode = $ipm }
    }
    if ($Raw.PSObject.Properties['TopBarDeclutter']) {
        $def.TopBarDeclutter = [bool]$Raw.TopBarDeclutter
    }
    if ($Raw.PSObject.Properties['CloseAction']) {
        $ca = [string]$Raw.CloseAction
        if ($ca -in @('ExitAndRestore', 'HideToTray')) { $def.CloseAction = $ca }
    }
    if ($Raw.PSObject.Properties['ExitCloseApps']) {
        $def.ExitCloseApps = [bool]$Raw.ExitCloseApps
    }
    if ($Raw.PSObject.Properties['EnableNativeDllCache']) {
        $def.EnableNativeDllCache = [bool]$Raw.EnableNativeDllCache
    }
    if ($Raw.PSObject.Properties['AutoAlignOnWake']) {
        $def.AutoAlignOnWake = [bool]$Raw.AutoAlignOnWake
    }
    if ($Raw.PSObject.Properties['GeminiIsolatedProfile']) {
        $def.GeminiIsolatedProfile = [bool]$Raw.GeminiIsolatedProfile
    }
    if ($Raw.PSObject.Properties['EnableSlotPasteHotkeys']) {
        $def.EnableSlotPasteHotkeys = [bool]$Raw.EnableSlotPasteHotkeys
    }
    if ($Raw.PSObject.Properties['SlotPasteHotkeys'] -and $null -ne $Raw.SlotPasteHotkeys) {
        # 支持「置空即关闭单个槽位」：空串代表该槽位不注册粘贴热键
        $candPaste = @($Raw.SlotPasteHotkeys | ForEach-Object { [string]$_ })
        if ($candPaste.Count -eq $slotCount -or ($slotCount -gt 4 -and $candPaste.Count -eq 4)) {
            $pLim = [Math]::Min($candPaste.Count, $slotCount)
            for ($k = 0; $k -lt $pLim; $k++) {
                $def.SlotPasteHotkeys[$k] = $candPaste[$k].Trim()
            }
        }
    }
    if ($Raw.PSObject.Properties['AutoHideNoiseWindowTitles'] -and $null -ne $Raw.AutoHideNoiseWindowTitles) {
        # 旧配置缺该字段时保留默认 dsh-market-index；显式给空数组 = 关闭该功能
        $noise = @()
        foreach ($nt in @($Raw.AutoHideNoiseWindowTitles)) {
            $ntText = ([string]$nt).Trim()
            if (-not [string]::IsNullOrWhiteSpace($ntText) -and $noise -notcontains $ntText) { $noise += $ntText }
            if ($noise.Count -ge 10) { break }
        }
        $def.AutoHideNoiseWindowTitles = @($noise)
    }
    if ($Raw.PSObject.Properties['EnableLogRotation']) {
        $def.EnableLogRotation = [bool]$Raw.EnableLogRotation
    }
    if ($Raw.PSObject.Properties['StartupSettleMs']) {
        try {
            $ss = [int]$Raw.StartupSettleMs
            if ($ss -ge 5000 -and $ss -le 120000) { $def.StartupSettleMs = $ss }
        } catch { }
    }
    if ($Raw.PSObject.Properties['LogMaxSizeMB']) {
        try {
            $lm = [int]$Raw.LogMaxSizeMB
            if ($lm -ge 1 -and $lm -le 20) { $def.LogMaxSizeMB = $lm }
        } catch { }
    }
    if ($Raw.PSObject.Properties['TopBarHeightDip']) {
        try {
            $bh = [int]$Raw.TopBarHeightDip
            if ($bh -ge 22 -and $bh -le 64) { $def.TopBarHeightDip = $bh }
        } catch { }
    }
    if ($Raw.PSObject.Properties['BackdropEnabled']) {
        $def.BackdropEnabled = [bool]$Raw.BackdropEnabled
    }
    if ($Raw.PSObject.Properties['PaneGapPx']) {
        try {
            $pg = [int]$Raw.PaneGapPx
            if ($pg -ge 0 -and $pg -le 48) { $def.PaneGapPx = $pg }
        } catch { }
    }
    if ($Raw.PSObject.Properties['StagePaddingPx']) {
        try {
            $sp = [int]$Raw.StagePaddingPx
            if ($sp -ge 0 -and $sp -le 48) { $def.StagePaddingPx = $sp }
        } catch { }
    }
    if ($Raw.PSObject.Properties['BackdropColor']) {
        $bc = [string]$Raw.BackdropColor
        if ($bc -match '^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$') {
            $def.BackdropColor = $bc
        }
    }

    if ($Raw.PSObject.Properties['EnableTaskWatcher']) {
        $def.EnableTaskWatcher = [bool]$Raw.EnableTaskWatcher
    }
    if ($Raw.PSObject.Properties['TaskNotifyBadge']) {
        $def.TaskNotifyBadge = [bool]$Raw.TaskNotifyBadge
    }
    if ($Raw.PSObject.Properties['TaskNotifySound']) {
        $def.TaskNotifySound = [bool]$Raw.TaskNotifySound
    }
    if ($Raw.PSObject.Properties['TaskNotifyToast']) {
        $def.TaskNotifyToast = [bool]$Raw.TaskNotifyToast
    }
    if ($Raw.PSObject.Properties['TaskNotifyWebhook']) {
        $def.TaskNotifyWebhook = [bool]$Raw.TaskNotifyWebhook
    }
    if ($Raw.PSObject.Properties['TaskNotifyWebhookIncludePreview']) {
        $def.TaskNotifyWebhookIncludePreview = [bool]$Raw.TaskNotifyWebhookIncludePreview
    }
    if ($Raw.PSObject.Properties['WebhookProvider']) {
        $def.WebhookProvider = Resolve-WebhookProvider -Value ([string]$Raw.WebhookProvider)
    }
    if ($Raw.PSObject.Properties['WebhookUrl'] -and $null -ne $Raw.WebhookUrl) {
        $def.WebhookUrl = ([string]$Raw.WebhookUrl).Trim()
    }
    if ($Raw.PSObject.Properties['TaskNotifyFocusPolicy']) {
        $def.TaskNotifyFocusPolicy = Resolve-TaskNotifyFocusPolicy -Value ([string]$Raw.TaskNotifyFocusPolicy)
    }
    if ($Raw.PSObject.Properties['TaskBusyMinSeconds']) {
        try { $def.TaskBusyMinSeconds = Clamp-IntRange -Value ([double]$Raw.TaskBusyMinSeconds) -Min 2 -Max 60 -Fallback 15 } catch { }
    }
    if ($Raw.PSObject.Properties['TaskIdleConfirmSeconds']) {
        try { $def.TaskIdleConfirmSeconds = Clamp-IntRange -Value ([double]$Raw.TaskIdleConfirmSeconds) -Min 2 -Max 30 -Fallback 4 } catch { }
    }

    if ($Raw.PSObject.Properties['ProxyGate'] -and $null -ne $Raw.ProxyGate) {
        foreach ($prop in @('ScriptPath', 'App')) {
            if ($Raw.ProxyGate.PSObject.Properties[$prop] -and -not [string]::IsNullOrWhiteSpace([string]$Raw.ProxyGate.$prop)) {
                $def.ProxyGate.$prop = [string]$Raw.ProxyGate.$prop
            }
        }
        if ($Raw.ProxyGate.PSObject.Properties['ProxyPort']) {
            try {
                $port = [int]$Raw.ProxyGate.ProxyPort
                if ($port -ge 1 -and $port -le 65535) { $def.ProxyGate.ProxyPort = $port }
            } catch { }
        }
        if ($Raw.ProxyGate.PSObject.Properties['AllowTun']) {
            $def.ProxyGate.AllowTun = [bool]$Raw.ProxyGate.AllowTun
        }
    }

    if ($Raw.PSObject.Properties['Layouts'] -and $null -ne $Raw.Layouts) {
        if ($Raw.Layouts.PSObject.Properties['Grid2x2']) {
            $def.Layouts.Grid2x2 = Normalize-SlotArray -Candidate $Raw.Layouts.Grid2x2 -Fallback $def.Layouts.Grid2x2 -ValidIds $allToolIds
        }
        if ($Raw.Layouts.PSObject.Properties['Focus1Plus2']) {
            $def.Layouts.Focus1Plus2 = Normalize-SlotArray -Candidate $Raw.Layouts.Focus1Plus2 -Fallback $def.Layouts.Focus1Plus2 -ValidIds $allToolIds
        } elseif ($Raw.Layouts.PSObject.Properties['Focus1Plus3']) {
            $def.Layouts.Focus1Plus2 = Normalize-SlotArray -Candidate $Raw.Layouts.Focus1Plus3 -Fallback $def.Layouts.Focus1Plus2 -ValidIds $allToolIds
        }
        if ($Raw.Layouts.PSObject.Properties['Split1x2']) {
            $def.Layouts.Split1x2 = Normalize-SlotArray -Candidate $Raw.Layouts.Split1x2 -Fallback $def.Layouts.Split1x2 -ValidIds $allToolIds
        }
        # 三格布局同样要保真合并，否则用户在 Triple 布局下的换位结果会被默认顺序覆盖
        if ($Raw.Layouts.PSObject.Properties['Triple1Plus2']) {
            $def.Layouts.Triple1Plus2 = Normalize-SlotArray -Candidate $Raw.Layouts.Triple1Plus2 -Fallback $def.Layouts.Triple1Plus2 -ValidIds $allToolIds
        }
        if ($Raw.Layouts.PSObject.Properties['Triple1x3']) {
            $def.Layouts.Triple1x3 = Normalize-SlotArray -Candidate $Raw.Layouts.Triple1x3 -Fallback $def.Layouts.Triple1x3 -ValidIds $allToolIds
        }
    }

    if ($Raw.PSObject.Properties['Tools'] -and $null -ne $Raw.Tools) {
        foreach ($toolId in $allToolIds) {
            if ($Raw.Tools.PSObject.Properties[$toolId] -and $null -ne $Raw.Tools.$toolId) {
                $srcTool = $Raw.Tools.$toolId
                $dstTool = $def.Tools.$toolId
                foreach ($field in @('DisplayName', 'AccentColor', 'ProcessName', 'ExePath', 'Arguments', 'WorkingDirectory')) {
                    if ($srcTool.PSObject.Properties[$field] -and $null -ne $srcTool.$field) {
                        $srcText = [string]$srcTool.$field
                        # DisplayName 是唯一不允许被空串抹掉的字段：空值保留默认名
                        if ($field -eq 'DisplayName' -and [string]::IsNullOrWhiteSpace($srcText)) { continue }
                        $dstTool.$field = $srcText
                    }
                }
                if ($srcTool.PSObject.Properties['AllowGhostProcessCleanup']) {
                    $dstTool.AllowGhostProcessCleanup = ConvertTo-StrictBool -Value $srcTool.AllowGhostProcessCleanup -Default $dstTool.AllowGhostProcessCleanup
                }
                if ($srcTool.PSObject.Properties['LaunchViaShortcut']) {
                    $dstTool.LaunchViaShortcut = ConvertTo-StrictBool -Value $srcTool.LaunchViaShortcut -Default $dstTool.LaunchViaShortcut
                }
                # UseProxyGate：槽位级代理启动开关必须读回并保留（否则关不掉 ProxyGate 强制路径）
                if ($srcTool.PSObject.Properties['UseProxyGate']) {
                    $dstTool | Add-Member -NotePropertyName UseProxyGate -NotePropertyValue (ConvertTo-StrictBool -Value $srcTool.UseProxyGate -Default $false) -Force
                }
            }
        }
    }

    # 复制运行时开关：EnabledLayouts 白名单 + 每槽 Enabled（Merge 不推导 Mode，避免影响其它保存）
    try {
        if ($Raw.PSObject.Properties['EnabledLayouts']) {
            $list2 = @()
            foreach ($x in @($Raw.EnabledLayouts)) {
                $v = ([string]$x).Trim()
                if ([string]::IsNullOrWhiteSpace($v)) { continue }
                if ($v -eq 'Quad2x2') { $v = 'Grid2x2' }
                if ($v -in @('Split1x2', 'Triple1Plus2', 'Triple1x3', 'Grid2x2') -and -not ($list2 -contains $v)) { $list2 += $v }
            }
            if ($list2.Count -gt 0) { $def.EnabledLayouts = @($list2) }
        }
        if ($null -ne $Raw.Tools -and $Raw.PSObject.Properties['Tools']) {
            foreach ($tid in $allToolIds) {
                if (-not $def.Tools.PSObject.Properties[$tid]) { continue }
                if (-not $Raw.Tools.PSObject.Properties[$tid]) { continue }
                $rt = $Raw.Tools.$tid
                if ($null -ne $rt -and $rt.PSObject.Properties['Enabled']) { $def.Tools.$tid.Enabled = [bool]$rt.Enabled }
                if ($null -eq $rt) { continue }
                # 槽位字段原子保真复制（不在 Merge 内推导 Mode、不碰无关字段）
                # 可主动清空的字符串字段：允许显式写回空串（用户清空 ExePath/Arguments 等必须生效）
                $clearableFields = @('ExePath', 'WorkingDirectory', 'Arguments', 'Url', 'ProcessName', 'WindowClass', 'TitleKeywords', 'IsolatedProfileDir', 'LauncherPath', 'LauncherArguments', 'TargetProcessName')
                foreach ($fld in @('DisplayName', 'AppType', 'ExePath', 'WorkingDirectory', 'Arguments', 'Url', 'ProcessName', 'WindowClass', 'TitleKeywords', 'CloseOnExit', 'LaunchViaShortcut', 'AllowGhostProcessCleanup', 'IsolatedProfileDir', 'WatchTasks', 'LaunchMode', 'LauncherPath', 'LauncherArguments', 'TargetProcessName', 'LauncherTimeoutMs', 'RequireEnhancedMode')) {
                    if (-not $rt.PSObject.Properties[$fld]) { continue }
                    $vv = $rt.$fld
                    if ($null -eq $vv) { continue }
                    if ($fld -eq 'WatchTasks' -or $fld -eq 'CloseOnExit' -or $fld -eq 'LaunchViaShortcut' -or $fld -eq 'AllowGhostProcessCleanup' -or $fld -eq 'RequireEnhancedMode') {
                        # 布尔字段一律严格解析：JSON 里写成字符串 "false" 时绝不能被 [bool] 变成 $true
                        $curBool = $false
                        if ($def.Tools.$tid.PSObject.Properties[$fld]) { $curBool = [bool]$def.Tools.$tid.$fld }
                        $def.Tools.$tid | Add-Member -NotePropertyName $fld -NotePropertyValue (ConvertTo-StrictBool -Value $vv -Default $curBool) -Force
                        continue
                    }
                    if ($fld -eq 'LaunchMode') {
                        $def.Tools.$tid | Add-Member -NotePropertyName LaunchMode -NotePropertyValue (Resolve-ToolLaunchMode -Value ([string]$vv)) -Force
                        continue
                    }
                    if ($fld -eq 'LauncherTimeoutMs') {
                        $tmo = 45000
                        try { $tmo = Clamp-IntRange -Value ([double]$vv) -Min 5000 -Max 180000 -Fallback 45000 } catch { $tmo = 45000 }
                        $def.Tools.$tid | Add-Member -NotePropertyName LauncherTimeoutMs -NotePropertyValue $tmo -Force
                        continue
                    }
                    if ($vv -is [string]) {
                        $sTxt = [string]$vv
                        if ([string]::IsNullOrWhiteSpace($sTxt)) {
                            # DisplayName 保留非空兜底；其它可清空字段允许写空串
                            if ($fld -eq 'DisplayName') { continue }
                            if (-not ($clearableFields -contains $fld)) { continue }
                        } elseif ($fld -eq 'IsolatedProfileDir' -and [string]::IsNullOrWhiteSpace($sTxt)) { continue }
                    }
                    # 属性不存在时用 Add-Member -Force，避免 PropertyNotFoundException 中断后续槽位合并
                    $def.Tools.$tid | Add-Member -NotePropertyName $fld -NotePropertyValue $vv -Force
                }
            }
        }
    } catch { }
    # AppType / 隔离目录兜底：旧配置缺 AppType 时推断；新 WebApp 自动分配专属目录（gemini 红线：沿用 edge-gemini-profile）
    try {
        $localAppData2 = [Environment]::GetFolderPath('LocalApplicationData')
        foreach ($tid in $allToolIds) {
            if (-not $def.Tools.PSObject.Properties[$tid]) { continue }
            $tool = $def.Tools.$tid
            if (-not $tool.PSObject.Properties['AppType'] -or [string]::IsNullOrWhiteSpace([string]$tool.AppType)) {
                $tool | Add-Member -NotePropertyName AppType -NotePropertyValue $(if ($tid -eq 'gemini') { 'WebApp' } else { 'Desktop' }) -Force
            }
            # WatchTasks 旧配置兼容：原始配置没写该字段时，按槽位类型回落
            #（Desktop -> true 保持既有提醒行为；WebApp -> false 默认不监控，消除网页 AI 误报）
            $rawHasWatch = $false
            if ($null -ne $Raw -and $Raw.PSObject.Properties['Tools'] -and $Raw.Tools.PSObject.Properties[$tid] -and $null -ne $Raw.Tools.$tid) {
                $rawHasWatch = ($null -ne $Raw.Tools.$tid.PSObject.Properties['WatchTasks'])
            }
            if (-not $rawHasWatch) {
                $tool | Add-Member -NotePropertyName WatchTasks -NotePropertyValue ([string]$tool.AppType -ne 'WebApp') -Force
            }
            if ([string]$tool.AppType -eq 'WebApp') {
                $needDir = $true
                # 原始配置显式写了该字段（哪怕写成 ''）就尊重用户意图，不再回填默认目录
                $rawIsoSet = $false
                if ($null -ne $Raw -and $null -ne $Raw.Tools -and $Raw.Tools.PSObject.Properties[$tid]) {
                    $rawIsoSet = ($null -ne $Raw.Tools.$tid.PSObject.Properties['IsolatedProfileDir'])
                }
                if ($rawIsoSet) { $needDir = $false }
                elseif ($tool.PSObject.Properties['IsolatedProfileDir'] -and -not [string]::IsNullOrWhiteSpace([string]$tool.IsolatedProfileDir)) { $needDir = $false }
                if ($needDir) {
                    $dirName = if ($tid -eq 'gemini') { 'edge-gemini-profile' } else { 'edge-slot-' + $tid + '-profile' }
                    $tool | Add-Member -NotePropertyName IsolatedProfileDir -NotePropertyValue (Join-Path $localAppData2 ('WorkbenchData\' + $dirName)) -Force
                }
            }
        }
    } catch { }
    return $def
}

function Read-WorkbenchConfig {
    param([string]$Path = (Get-DefaultConfigPath))
    if (-not (Test-Path -LiteralPath $Path)) {
        return New-DefaultWorkbenchConfig
    }
    try {
        $text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($text)) {
            return New-DefaultWorkbenchConfig
        }
        $parsed = $text | ConvertFrom-Json
        $merged = Merge-WorkbenchConfig -Raw $parsed
        try { $merged = Apply-WorkbenchSlotFlags -Config $merged -Raw $parsed } catch { }
        return $merged
    } catch {
        return New-DefaultWorkbenchConfig
    }
}

function Save-WorkbenchConfig {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [string]$Path = (Get-DefaultConfigPath)
    )
    $dir = Split-Path -Parent $Path
    if (-not [string]::IsNullOrWhiteSpace($dir) -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $normalized = Merge-WorkbenchConfig -Raw $Config

    $json = $normalized | ConvertTo-Json -Depth 6
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $json, $utf8NoBom)
    return $normalized
}

function Apply-WorkbenchSlotFlags {
    <# 把原始文件里的 EnabledLayouts / Tools.<id>.Enabled 落到已合并的配置上（读取路径专用，幂等）。 #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [AllowNull()] $Raw = $null
    )
    if ($null -eq $Config) { return $Config }
    try {
        $allIdsFlag = @(Get-ConfigToolIds -Config $Config)
        if ($null -ne $Raw -and $Raw.PSObject.Properties['Tools']) {
            foreach ($tid in $allIdsFlag) {
                if (-not $Config.Tools.PSObject.Properties[$tid]) { continue }
                if (-not $Raw.Tools.PSObject.Properties[$tid]) { continue }
                $rawTool = $Raw.Tools.$tid
                if ($null -ne $rawTool -and $rawTool.PSObject.Properties['Enabled']) {
                    $Config.Tools.$tid.Enabled = [bool]$rawTool.Enabled
                }
            }
        }
        # 至少保留 1 个启用槽位：全关时全部回落为启用
        $any = $false
        foreach ($tid in $allIdsFlag) {
            if ($Config.Tools.PSObject.Properties[$tid] -and [bool]$Config.Tools.$tid.Enabled) { $any = $true; break }
        }
        if (-not $any) {
            foreach ($tid in $allIdsFlag) {
                if ($Config.Tools.PSObject.Properties[$tid]) { $Config.Tools.$tid.Enabled = $true }
            }
        }
        $policy = Resolve-WorkbenchLayoutPolicy -Config $Config
        $Config.EnabledLayouts = @($policy.EnabledLayouts)
        $Config.Mode = [string]$policy.Mode
    } catch { }
    return $Config
}

function Get-WorkbenchModeCapacity {
    <# 布局容量：1×2=2，1+2=3，1×3=3，1大2=3，2×2/1大3=4。 #>
    param([AllowNull()][string]$Mode = 'Grid2x2')
    $m = if ([string]::IsNullOrWhiteSpace($Mode)) { 'Grid2x2' } else { $Mode.Trim() }
    if ($m -eq 'Quad2x2') { $m = 'Grid2x2' }
    switch ($m) {
        'Split1x2' { return 2 }
        'Triple1Plus2' { return 3 }
        'Triple1x3' { return 3 }
        'Focus1Plus2' { return 3 }
        default { return 4 }
    }
}

function Resolve-WorkbenchLayoutPolicy {
    <# 白名单校验（纯函数）：去重/丢非法/全空回落默认；Mode 不在白名单且非 Focus 时按启用槽位数选布局。 #>
    param([AllowNull()] $Config = $null)
    $defaults = @('Split1x2', 'Triple1Plus2', 'Triple1x3', 'Grid2x2')
    $list = @()
    $rawList = @(if ($null -ne $Config -and $Config.PSObject.Properties['EnabledLayouts']) { @($Config.EnabledLayouts) } else { @() })
    foreach ($item in $rawList) {
        $raw = ([string]$item).Trim()
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        $canon = ''
        switch -Regex ($raw) {
            '^(?i)quad2x2$' { $canon = 'Grid2x2' }
            '^(?i)grid2x2$' { $canon = 'Grid2x2' }
            '^(?i)split1x2$' { $canon = 'Split1x2' }
            '^(?i)triple1plus2$' { $canon = 'Triple1Plus2' }
            '^(?i)triple1x3$' { $canon = 'Triple1x3' }
        }
        if (-not [string]::IsNullOrWhiteSpace($canon) -and -not ($list -contains $canon)) { $list += $canon }
    }
    if ($list.Count -eq 0) { $list = @($defaults) }
    $mode = if ($null -ne $Config -and $Config.PSObject.Properties['Mode']) { [string]$Config.Mode } else { 'Grid2x2' }
    if ([string]::IsNullOrWhiteSpace($mode)) { $mode = 'Grid2x2' }
    if ($mode -eq 'Quad2x2') { $mode = 'Grid2x2' }
    $advanced = @('Focus1Plus2', 'Focus1Plus3')
    if (-not ($list -contains $mode) -and -not ($advanced -contains $mode)) {
        $enabled = 0
        foreach ($tid in @(Get-ConfigToolIds -Config $Config)) {
            if ($null -ne $Config -and $Config.PSObject.Properties['Tools'] -and $Config.Tools.PSObject.Properties[$tid]) {
                $tool = $Config.Tools.$tid
                $on = if ($tool.PSObject.Properties['Enabled']) { [bool]$tool.Enabled } else { $true }
                if ($on) { $enabled++ }
            }
        }
        $pick = $null
        foreach ($m in $list) { if ((Get-WorkbenchModeCapacity -Mode $m) -eq $enabled) { $pick = $m; break } }
        if ($null -eq $pick) { $pick = [string]$list[0] }
        $mode = $pick
    }
    return [PSCustomObject]@{ EnabledLayouts = @($list); Mode = $mode }
}

function Get-ActiveSlotOrder {
    param([Parameter(Mandatory = $true)] $Config)
    $mode = [string]$Config.Mode
    if ($mode -eq 'Quad2x2') { $mode = 'Grid2x2' }
    if ($mode -eq 'Focus1Plus2' -or $mode -eq 'Focus1Plus3') {
        if ($Config.Layouts.PSObject.Properties['Focus1Plus2']) { $layout = @($Config.Layouts.Focus1Plus2) } else { $layout = @($Config.Layouts.Focus1Plus3) }
    } elseif ($mode -eq 'Split1x2') {
        $layout = @($Config.Layouts.Split1x2)
    } elseif ($mode -eq 'Triple1Plus2') {
        $layout = if ($Config.Layouts.PSObject.Properties['Triple1Plus2']) { @($Config.Layouts.Triple1Plus2) } else { @($Config.Layouts.Grid2x2) }
    } elseif ($mode -eq 'Triple1x3') {
        $layout = if ($Config.Layouts.PSObject.Properties['Triple1x3']) { @($Config.Layouts.Triple1x3) } else { @($Config.Layouts.Grid2x2) }
    } else {
        $layout = @($Config.Layouts.Grid2x2)
    }
    $out = @()
    foreach ($tid in $layout) {
        $tk = [string]$tid
        if ([string]::IsNullOrWhiteSpace($tk)) { continue }
        if ($Config.Tools.PSObject.Properties[$tk]) {
            $tool = $Config.Tools.$tk
            if ($tool.PSObject.Properties['Enabled'] -and -not [bool]$tool.Enabled) { continue }
        }
        $out += $tk
    }
    return @($out)
}

function Swap-WorkbenchSlots {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)] [int]$IndexA,
        [Parameter(Mandatory = $true)] [int]$IndexB
    )
    $clone = Merge-WorkbenchConfig -Raw $Config
    $allIdsSwap = @(Get-ConfigToolIds -Config $clone)
    $maxIdx = [Math]::Max(3, $allIdsSwap.Count - 1)
    if ($IndexA -lt 0 -or $IndexA -gt $maxIdx -or $IndexB -lt 0 -or $IndexB -gt $maxIdx) {
        throw "Slot index out of range [0..$maxIdx]: ($IndexA, $IndexB)"
    }
    $active = @(Get-ActiveSlotOrder -Config $clone)
    if ($IndexA -ge $active.Count -or $IndexB -ge $active.Count) {
        throw "Slot index out of range for active order [0..$($active.Count - 1)]: ($IndexA, $IndexB)"
    }
    $idA = [string]$active[$IndexA]
    $idB = [string]$active[$IndexB]

    # 目标布局属性按规范名选择：Triple1Plus2 / Triple1x3 不再被错写进 Grid2x2
    # 内联规范名（不再调用 LayoutEngine.Get-LayoutModeCanonical：避免 ConfigManager 反向依赖 UI 层）
    $rawModeProp = ([string]$clone.Mode).Trim()
    $modeProp = 'Grid2x2'
    switch -Regex ($rawModeProp) {
        '^(?i)split1x2$' { $modeProp = 'Split1x2' }
        '^(?i)triple1plus2$' { $modeProp = 'Triple1Plus2' }
        '^(?i)triple1x3$' { $modeProp = 'Triple1x3' }
        '^(?i)focus1plus2$' { $modeProp = 'Focus1Plus2' }
        '^(?i)focus1plus3$' { $modeProp = 'Focus1Plus2' }
        default { $modeProp = 'Grid2x2' }
    }
    # 在「完整 N 元素」布局数组里按 id 定位再交换：
    # 这样停用槽位不会被丢掉（Get-ActiveSlotOrder 会过滤停用槽位，长度可能不足 N）
    $full = @($clone.Layouts.$modeProp)
    if ($full.Count -lt $allIdsSwap.Count) {
        $fallback = @($clone.Layouts.Grid2x2)
        $full = @(Normalize-SlotArray -Candidate $full -Fallback $fallback -ValidIds $allIdsSwap)
    }
    $fullIds = @([string[]]@($full | ForEach-Object { [string]$_ }))
    $posA = [array]::IndexOf($fullIds, $idA)
    $posB = [array]::IndexOf($fullIds, $idB)
    if ($posA -ge 0 -and $posB -ge 0 -and $posA -ne $posB) {
        $tmp = $full[$posA]
        $full[$posA] = $full[$posB]
        $full[$posB] = $tmp
    }
    $clone.Layouts | Add-Member -NotePropertyName $modeProp -NotePropertyValue @($full) -Force
    return $clone
}

function Promote-SlotToPrimary {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)] [int]$SlotIndex
    )
    $maxIdxP = [Math]::Max(3, @(Get-ConfigToolIds -Config $Config).Count - 1)
    if ($SlotIndex -lt 0 -or $SlotIndex -gt $maxIdxP) {
        throw "Slot index out of range [0..$maxIdxP]: $SlotIndex"
    }
    if ($SlotIndex -eq 0) {
        return Merge-WorkbenchConfig -Raw $Config
    }
    return Swap-WorkbenchSlots -Config $Config -IndexA 0 -IndexB $SlotIndex
}

function Format-IpPrivacyText {
    <#
      顶栏代理 IP 隐私格式化（四档）：
        Full    -> 完整 IP
        Masked  -> 保留前两段，其余打码（203.0.*.*）
        DotOnly -> 仅绿点 ●
        Hidden  -> 空字符串（完全隐藏）
    #>
    param(
        [AllowNull()][AllowEmptyString()][string]$Ip,
        [string]$Mode = 'Masked'
    )
    $text = ''
    if (-not [string]::IsNullOrWhiteSpace($Ip)) { $text = $Ip.Trim() }
    $modeName = if ([string]::IsNullOrWhiteSpace($Mode)) { 'Masked' } else { $Mode.Trim() }

    switch ($modeName) {
        'Full' { return $text }
        'DotOnly' { return '●' }
        'Hidden' { return '' }
        'Masked' {
            if ([string]::IsNullOrWhiteSpace($text)) { return '' }
            $parts = @($text -split '\.')
            if ($parts.Count -eq 4) {
                return ('{0}.{1}.*.*' -f $parts[0], $parts[1])
            }
            if ($text.Length -le 4) { return ('*' * $text.Length) }
            return ($text.Substring(0, 4) + '***')
        }
        default {
            if ([string]::IsNullOrWhiteSpace($text)) { return '' }
            $parts = @($text -split '\.')
            if ($parts.Count -eq 4) { return ('{0}.{1}.*.*' -f $parts[0], $parts[1]) }
            return $text
        }
    }
}

function Resolve-WorkbenchCornerPreferenceValue {
    # Win11 DWMWA_WINDOW_CORNER_PREFERENCE: 0=Default 1=DoNotRound 2=Round 3=RoundSmall
    param([string]$CornerMode = 'Round')
    switch ($CornerMode) {
        'Round' { return 2 }
        'RoundSmall' { return 3 }
        'DoNotRound' { return 1 }
        default { return 2 }
    }
}

function Resolve-DragLockState {
    <#
      拖动策略 -> 锁定状态：
        Focus1Plus2Only : 仅 1大2 允许拖拽换位（其余模式强制吸附回弹）
        LockAll         : 全部模式禁止拖动
        FreeAll         : 任意模式均可拖拽换位
      SizeLocked 恒为 true（缩放会破坏零重叠布局，始终保持锁定）。
    #>
    param(
        [string]$Mode = 'Grid2x2',
        [int]$ZoomedSlot = -1,
        [string]$DragLockPolicy = 'Focus1Plus2Only'
    )
    $policy = if ([string]::IsNullOrWhiteSpace($DragLockPolicy)) { 'Focus1Plus2Only' } else { $DragLockPolicy.Trim() }
    $isZoomed = ($ZoomedSlot -ge 0)
    $moveLocked = $true
    $allowsSwap = $false

    switch ($policy) {
        'LockAll' {
            $moveLocked = $true
            $allowsSwap = $false
        }
        'FreeAll' {
            $moveLocked = $isZoomed
            $allowsSwap = (-not $isZoomed)
        }
        default {
            $policy = 'Focus1Plus2Only'
            if ($Mode -eq 'Focus1Plus2' -and -not $isZoomed) {
                $moveLocked = $false
                $allowsSwap = $true
            } else {
                $moveLocked = $true
                $allowsSwap = $false
            }
        }
    }

    return [PSCustomObject]@{
        Policy     = $policy
        Mode       = $Mode
        ZoomedSlot = $ZoomedSlot
        MoveLocked = $moveLocked
        SizeLocked = $true
        AllowsSwap = $allowsSwap
    }
}

function Reset-WorkbenchPreferenceDefaults {
    <#
      「恢复默认」只重置外观/行为偏好，保留布局模式、槽位顺序、工具路径、快捷键与代理配置。
    #>
    param([Parameter(Mandatory = $true)] $Config)
    $def = New-DefaultWorkbenchConfig
    $clone = Merge-WorkbenchConfig -Raw $Config
    foreach ($f in @('ThemeName', 'WindowCornerMode', 'DragLockPolicy', 'ActiveBorderGlow', 'IpPrivacyMode', 'TopBarDeclutter', 'CloseAction', 'ExitCloseApps',
                     'PaneGapPx', 'StagePaddingPx', 'PrimaryRatio', 'LinkGroupEnabled', 'SingleAltTabMode', 'AutoLaunchOnStart',
                     'BackdropEnabled', 'BackdropColor', 'TopBarHeightDip')) {
        if ($def.PSObject.Properties[$f] -and $clone.PSObject.Properties[$f]) {
            $clone.$f = $def.$f
        }
    }
    return Merge-WorkbenchConfig -Raw $clone
}
