#requires -Version 5.1
Set-StrictMode -Version Latest

function Get-WindowArea {
    param($Win)
    if ($null -eq $Win) { return 0 }
    $r = $null
    if ($Win.PSObject.Properties['DwmFrameRect'] -and $null -ne $Win.DwmFrameRect) {
        $r = $Win.DwmFrameRect
    } elseif ($Win.PSObject.Properties['WindowRect'] -and $null -ne $Win.WindowRect) {
        $r = $Win.WindowRect
    }
    if ($null -eq $r) { return 1 }
    $w = [Math]::Max(0, [int]$r.Right - [int]$r.Left)
    $h = [Math]::Max(0, [int]$r.Bottom - [int]$r.Top)
    return ($w * $h)
}

function Test-IsTinyNonMinimizedPopup {
    param($Win)
    if ($null -eq $Win) { return $false }
    $r = if ($Win.PSObject.Properties['DwmFrameRect'] -and $null -ne $Win.DwmFrameRect) {
        $Win.DwmFrameRect
    } elseif ($Win.PSObject.Properties['WindowRect'] -and $null -ne $Win.WindowRect) {
        $Win.WindowRect
    } else {
        $null
    }
    if ($null -eq $r) { return $false }
    $ww = [int]$r.Right - [int]$r.Left
    $wh = [int]$r.Bottom - [int]$r.Top
    $isMin = ($Win.PSObject.Properties['IsMinimized'] -and [bool]$Win.IsMinimized)
    return (-not $isMin -and ($ww -lt 360 -or $wh -lt 260))
}

function Test-IsConsoleClassWindow {
    <# 控制台类窗口（含后台黑框 dsh-market-index）：任何槽位都不得认领，也不得被还原。 #>
    param([AllowNull()] $Win = $null)
    if ($null -eq $Win) { return $false }
    $cls = ''
    if ($Win.PSObject.Properties['ClassName']) { $cls = [string]$Win.ClassName }
    if ([string]::IsNullOrWhiteSpace($cls)) { return $false }
    return ($cls -in @('ConsoleWindowClass', 'CASCADIA_HOSTING_WINDOW_CLASS', 'PseudoConsoleWindow'))
}

function Test-CommandLineUsesProfileDir {
    <#
      命令行是否用「本槽位专属隔离目录」启动（段落感知，不做裸子串匹配）：
        提取所有 --user-data-dir= 的值（带引号/不带引号均可），去尾随反斜杠后
        与 marker 做「完全相等」或「以 \marker 结尾」比较 —— 这样
        edge-slot-workbuddy-profile 与 edge-gemini-profile 永远不会互相命中。
    #>
    param(
        [AllowNull()][string]$CommandLine = '',
        [AllowNull()][string]$ProfileMarker = ''
    )
    $cmd = [string]$CommandLine
    $mk = ([string]$ProfileMarker).Trim().TrimEnd('\')
    if ([string]::IsNullOrWhiteSpace($cmd) -or [string]::IsNullOrWhiteSpace($mk)) { return $false }
    $suffix = '\' + $mk
    foreach ($m in [regex]::Matches($cmd, '(?i)--user-data-dir=(?:"([^"]*)"|(\S+))')) {
        $val = if ($m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Groups[2].Value }
        if ([string]::IsNullOrWhiteSpace($val)) { continue }
        $val = $val.TrimEnd('\')
        if ([string]::Equals($val, $mk, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        if ($val.EndsWith($suffix, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Format-WindowsCommandArg {
    <#
      按 CommandLineToArgvW 反解析规则给单个参数加引号（与 Launcher.cs 的 QuoteArg 同一套规则）：
      反斜杠只在「后跟引号」或「参数末尾」时加倍，避免 C:\a\ 把闭合引号转义掉导致参数串联。
    #>
    param([AllowNull()][string]$Value = '', [switch]$ForceQuote)
    $v = [string]$Value
    if ([string]::IsNullOrEmpty($v)) { return '""' }
    # 复合参数（如 -ExtraArgs 的值）与路径必须无条件加引号：
    # 否则 `;`、`&`、空格都会让 PowerShell 把一段参数拆成多条命令。
    if (-not $ForceQuote -and $v -notmatch '[\s";&|<>^]') { return $v }
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    $bs = 0
    foreach ($ch in $v.ToCharArray()) {
        if ($ch -eq '\') { $bs++; continue }
        if ($ch -eq '"') {
            [void]$sb.Append('\', ($bs * 2) + 1)
            [void]$sb.Append('"')
            $bs = 0
            continue
        }
        if ($bs -gt 0) { [void]$sb.Append('\', $bs); $bs = 0 }
        [void]$sb.Append($ch)
    }
    if ($bs -gt 0) { [void]$sb.Append('\', $bs * 2) }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Get-SystemPowerShellPath {
    <# 系统 PowerShell 绝对路径：绝不再依赖 PATH（PATH 可被用户/恶意程序劫持）。 #>
    $candidates = @()
    if (-not [string]::IsNullOrWhiteSpace($env:SystemRoot)) {
        $candidates += (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')
    }
    $candidates += (Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe')
    foreach ($c in $candidates) {
        if (-not [string]::IsNullOrWhiteSpace($c) -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return 'powershell.exe'
}
function Test-GeminiIsolatedWindow {
    <#
      该窗口是否属于「独立隔离 profile」的 Edge 实例（命令行含 edge-gemini-profile）。
      隔离实例是工作台用 --user-data-dir 拉起的专属浏览器，进对话后标题会变成
      「对话名 - Google Gemini」，因此不能再按普通标签页的标题形状排除它。
    #>
    param(
        [AllowNull()] $Win = $null,
        [string]$ProfileMarker = 'edge-gemini-profile'
    )
    if ($null -eq $Win) { return $false }
    if (-not $Win.PSObject.Properties['CommandLine']) { return $false }
    $cmd = [string]$Win.CommandLine
    if ([string]::IsNullOrWhiteSpace($cmd)) { return $false }
    # 段落锚定：只认 --user-data-dir= 的完整值，绝不做裸子串匹配
    return (Test-CommandLineUsesProfileDir -CommandLine $cmd -ProfileMarker $ProfileMarker)
}

function Select-GeminiAppWindow {
    param(
        [AllowEmptyCollection()]
        [array]$Windows = @(),
        [IntPtr]$PreferredHwnd = [IntPtr]::Zero
    )

    $candidates = @()
    foreach ($w in $Windows) {
        if ($null -eq $w) { continue }
        $proc = ([string]$w.ProcessName).ToLowerInvariant()
        if ($proc -ne 'msedge') { continue }
        # 控制台窗口（后台黑框）不归任何槽位
        if (Test-IsConsoleClassWindow -Win $w) { continue }

        # 隔离实例优先：自己的 --user-data-dir 就是身份证明，
        # 先于 HasBrowserTabBar 判断 —— 网页里出现 role="tab"（如 Gemini 的模型切换）不该把自家窗口否掉。
        $isIsolated = Test-GeminiIsolatedWindow -Win $w

        # 非隔离窗口才用「有浏览器标签栏」这条硬门（UIAutomation TabItem）
        if (-not $isIsolated -and $w.PSObject.Properties['HasBrowserTabBar'] -and [bool]$w.HasBrowserTabBar) {
            continue
        }

        if (Test-IsTinyNonMinimizedPopup -Win $w) {
            continue
        }

        $title = [string]$w.Title
        if ([string]::IsNullOrWhiteSpace($title)) { continue }

        # Strip invisible directional / zero-width chars Edge sometimes inserts before "Microsoft Edge"
        $normalizedTitle = ($title -replace '[\u200B-\u200F\uFEFF]', '').Trim()

        # 隔离 profile 的专属实例：标题里带对话名（「工作台维护 - Google Gemini」）也必须认领，
        # 否则一进对话就被判离线（解绑 / 退出也关不掉）。判据是进程命令行里的独立目录，标题只要求含 gemini。
        if ($isIsolated) {
            if ($normalizedTitle -match '(?i)gemini') { $candidates += $w }
            continue
        }

        # Reject standard multi-tab Edge browser windows strictly
        if ($normalizedTitle -match 'Microsoft\s*Edge$') { continue }
        if ($normalizedTitle -match 'Microsoft\s*Edge') { continue }
        if ($normalizedTitle -match '和另外\s*\d+\s*个页面') { continue }
        if ($normalizedTitle -match '\band\s+\d+\s+more\s+pages?\b') { continue }

        # 浏览标签页的标题形如「<页面标题> - Google Gemini」；PWA 应用窗口标题就是站点名本身（Google Gemini）。
        # 真机实证：普通标签页「工作台维护 - Google Gemini」被误认成 Gemini 应用窗口后，
        # TaskWatcher 会把整个共享 Edge 的 CPU 算进 Gemini 槽位 —— 人根本没用 Gemini 也会推「任务完成」。
        if ($normalizedTitle -match '(?i)^(.+?)\s*[-\u2013\u2014]\s*google\s*gemini\s*$') { continue }

        if ($normalizedTitle -match '(?i)gemini') {
            $candidates += $w
        }
    }

    if ($candidates.Count -eq 0) { return $null }
    if ($PreferredHwnd -ne [IntPtr]::Zero) {
        foreach ($c in $candidates) {
            if ($null -ne $c -and $c.PSObject.Properties['Hwnd'] -and $null -ne $c.Hwnd) {
                try {
                    if ([IntPtr]$c.Hwnd -eq $PreferredHwnd) { return $c }
                } catch { }
            }
        }
    }
    return ($candidates | Sort-Object {
        $score = 0
        $isIso = Test-GeminiIsolatedWindow -Win $_
        $t = ([string]$_.Title -replace '[\u200B-\u200F\uFEFF]', '').Trim()
        if ($isIso) {
            if ($t -ne 'Google Gemini' -and $t -ne 'Gemini') { $score += 10000000 }
        } else {
            if ($t -eq 'Google Gemini' -or $t -eq 'Gemini') { $score += 10000000 }
        }
        $score += [Math]::Min(5000000, (Get-WindowArea -Win $_))
        $score
    } -Descending | Select-Object -First 1)
}

function Select-ToolWindow {
    param(
        [Parameter(Mandatory = $true)] [string]$ToolId,
        [Parameter(Mandatory = $true)] $ToolConfig,
        [AllowEmptyCollection()]
        [array]$Windows = @(),
        [IntPtr]$PreferredHwnd = [IntPtr]::Zero
    )

    # WebApp 槽位（独立隔离 Edge）：候选窗口的命令行必须包含该槽位专属 --user-data-dir，
    # 绝不跨隔离目录认领其它 WebApp 槽位（如 edge-gemini-profile），也绝不回落日常 Edge 窗口。
    $isWebSlot = Test-SlotIsWebApp -Tool $ToolConfig -ToolId $ToolId

    # 2 号槽只有在「仍是 WebApp + 网址指向 Gemini + 未自定义类名/关键词」时才走 Gemini 专属匹配；
    # 其余情况（改配桌面软件、改成别的网页应用）一律走通用匹配，不再有产品硬编码。
    $toolUrl = ''
    if ($ToolConfig.PSObject.Properties['Url']) { $toolUrl = ([string]$ToolConfig.Url).Trim() }
    $hasClassCfg = ($ToolConfig.PSObject.Properties['WindowClass'] -and -not [string]::IsNullOrWhiteSpace([string]$ToolConfig.WindowClass))
    $hasKwCfg = ($ToolConfig.PSObject.Properties['TitleKeywords'] -and -not [string]::IsNullOrWhiteSpace([string]$ToolConfig.TitleKeywords))
    if ($ToolId -eq 'gemini' -and $isWebSlot -and -not $hasClassCfg -and -not $hasKwCfg -and $toolUrl -match '(?i)gemini\.google\.com') {
        return Select-GeminiAppWindow -Windows $Windows -PreferredHwnd $PreferredHwnd
    }

    # 用户显式配置的窗口类名 / 标题关键词（非空时生效）
    $wantClass = ''
    if ($ToolConfig.PSObject.Properties['WindowClass']) { $wantClass = ([string]$ToolConfig.WindowClass).Trim() }
    $wantKeywords = @()
    if ($ToolConfig.PSObject.Properties['TitleKeywords']) {
        $rawKw = [string]$ToolConfig.TitleKeywords
        if (-not [string]::IsNullOrWhiteSpace($rawKw)) {
            $wantKeywords = @($rawKw -split '[,，;；]' | ForEach-Object { $_.Trim() } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }
    }

    $targetProc = ([string]$ToolConfig.ProcessName).ToLowerInvariant()
    $targetExe = ([string]$ToolConfig.ExePath).ToLowerInvariant()
    # 规范化进程名（去掉空格/连字符/下划线/点）：兼容 "DeepSeek Harness" / "DeepSeekHarness" / "deepseek-harness"
    $targetProcKey = ''
    if (-not [string]::IsNullOrWhiteSpace($targetProc)) { $targetProcKey = ($targetProc -replace '[\s\-_\.]', '') }

    $matchedList = New-Object System.Collections.ArrayList
    foreach ($w in $Windows) {
        if ($null -eq $w) { continue }
        # 控制台窗口（后台黑框 dsh-market-index 等）默认不归任何槽位；
        # 但用户显式要接管终端（WindowsTerminal / wt / cmd / powershell / pwsh 或显式类名）时必须放行。
        $terminalProcNames = @('windowsterminal', 'wt', 'cmd', 'powershell', 'pwsh', 'conhost', 'openconsole')
        $wantsConsole = $false
        if ($hasClassCfg -and ([string]$ToolConfig.WindowClass) -match '(?i)console|terminal|cascadia') { $wantsConsole = $true }
        if (-not [string]::IsNullOrWhiteSpace($targetProc) -and ($terminalProcNames -contains $targetProc)) { $wantsConsole = $true }
        if (-not $wantsConsole -and (Test-IsConsoleClassWindow -Win $w)) { continue }
        # 隔离红线：WebApp 槽位只认带本槽位专属 --user-data-dir 的窗口，无命中则整体返回 $null
        $isolatedHit = $false
        if ($isWebSlot) {
            $isolatedHit = Test-SlotIsolatedWindow -Tool $ToolConfig -Window $w -ToolId $ToolId
            if (-not $isolatedHit) { continue }
        }
        $p = ([string]$w.ProcessName).ToLowerInvariant()
        $e = if ($w.PSObject.Properties['ExePath']) { ([string]$w.ExePath).ToLowerInvariant() } else { '' }
        $t = [string]$w.Title
        $procKey = ''
        if (-not [string]::IsNullOrWhiteSpace($p)) { $procKey = ($p -replace '[\s\-_\.]', '') }

        $procHit = $false
        if (-not [string]::IsNullOrWhiteSpace($targetProc)) {
            $procHit = ($p -eq $targetProc) -or (-not [string]::IsNullOrWhiteSpace($targetProcKey) -and $procKey -eq $targetProcKey)
        }
        # 隔离身份本身就足够：改了 ProcessName/ExePath 也不会因此丢窗
        if ($isWebSlot -and $isolatedHit) { $procHit = $true }
        $titleOk = -not [string]::IsNullOrWhiteSpace($t)
        if (-not $titleOk) {
            # Electron 主窗口在启动/恢复初期可能暂无标题：进程名精确命中 + 尺寸够大 + 未最小化时仍认领，
            # 否则「DSH 明明开着却一直离线」会复现。
            $rr = $w.WindowRect
            if ($null -ne $rr) {
                $ww = [int]$rr.Right - [int]$rr.Left
                $hh = [int]$rr.Bottom - [int]$rr.Top
                $titleOk = ($procHit -and $ww -ge 400 -and $hh -ge 300 -and -not [bool]$w.IsMinimized)
            }
        }
        if (-not $titleOk) { continue }
        if ($procHit -or (-not [string]::IsNullOrWhiteSpace($targetExe) -and $e -eq $targetExe) -or ($isWebSlot -and $isolatedHit)) {
            if ($ToolId -eq 'antigravity' -and $t -match 'ProxyGate') { continue }
            if (Test-IsTinyNonMinimizedPopup -Win $w) { continue }
            # WindowClass：配置后要求窗口类名命中（忽略大小写，精确或包含）
            if (-not [string]::IsNullOrWhiteSpace($wantClass)) {
                $wCls = ''
                if ($w.PSObject.Properties['ClassName']) { $wCls = ([string]$w.ClassName).Trim() }
                $classOk = (-not [string]::IsNullOrWhiteSpace($wCls)) -and ($wCls.IndexOf($wantClass, [StringComparison]::OrdinalIgnoreCase) -ge 0)
                if (-not $classOk) { continue }
            }
            # TitleKeywords：配置后要求标题至少命中一个关键词（忽略大小写，逗号/分号分隔）
            if (@($wantKeywords).Count -gt 0) {
                $titleHit = $false
                foreach ($kw in $wantKeywords) {
                    if ($t.IndexOf([string]$kw, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $titleHit = $true; break }
                }
                if (-not $titleHit) { continue }
            }

            # Filter out WorkBuddy / DSH floating pets, mini widgets, notification bubbles, or tiny tray helper windows
            if ($ToolId -in @('workbuddy', 'dsh')) {
                if ($t -match '(?i)(悬浮|宠物|气泡|挂件|提醒|Overlay|Pet|Widget|Tray|Splash|Popup)') { continue }
            }
            [void]$matchedList.Add($w)
        }
    }

    if ($matchedList.Count -eq 0) { return $null }
    if ($PreferredHwnd -ne [IntPtr]::Zero) {
        foreach ($m in $matchedList) {
            if ($null -ne $m -and $m.PSObject.Properties['Hwnd'] -and $null -ne $m.Hwnd) {
                try {
                    if ([IntPtr]$m.Hwnd -eq $PreferredHwnd) { return $m }
                } catch { }
            }
        }
    }
    return ($matchedList | Sort-Object {
        $score = [Math]::Min(5000000, (Get-WindowArea -Win $_))
        if ([string]$_.ClassName -like 'Chrome_WidgetWin*') { $score += 2000000 }
        $score
    } -Descending | Select-Object -First 1)
}

function Get-ToolLaunchWorkingDirectory {
    <#
      工具启动工作目录：优先用配置里的 WorkingDirectory；缺省回退到 exe 所在目录。
      实测依据：WorkBuddy 必须以「安装目录」作为 cwd 启动才能建窗（桌面/开始菜单快捷方式里的 WorkingDirectory 即该值）。
    #>
    param([Parameter(Mandatory = $true)] $ToolConfig)
    if ($null -eq $ToolConfig) { return '' }
    $wd = ''
    if ($ToolConfig.PSObject.Properties['WorkingDirectory']) { $wd = [string]$ToolConfig.WorkingDirectory }
    if (-not [string]::IsNullOrWhiteSpace($wd)) {
        try { $wd = [System.Environment]::ExpandEnvironmentVariables($wd) } catch { }
        if (Test-Path -LiteralPath $wd) { return $wd }
    }
    $exe = ''
    if ($ToolConfig.PSObject.Properties['ExePath']) { $exe = [string]$ToolConfig.ExePath }
    if (-not [string]::IsNullOrWhiteSpace($exe)) {
        try {
            $dir = Split-Path -Parent $exe
            if (-not [string]::IsNullOrWhiteSpace($dir) -and (Test-Path -LiteralPath $dir)) { return $dir }
        } catch { }
    }
    return ''
}

function Get-GeminiIsolatedUserDataDir {
    <#
      Gemini 独立浏览器隔离：返回独立 Edge user-data-dir（未开启隔离时返回 ''）。
      放在 %LOCALAPPDATA%\WorkbenchData\edge-gemini-profile，与日常浏览的默认 profile 完全分家，
      这样 Gemini 槽位的 Edge 进程树才真正独占（TaskWatcher 也才能按进程树精准采样）。
    #>
    param([AllowNull()] $Config = $null)
    if ($null -eq $Config) { return '' }
    $enabled = $false
    try {
        if ($Config.PSObject.Properties['GeminiIsolatedProfile']) { $enabled = [bool]$Config.GeminiIsolatedProfile }
    } catch { $enabled = $false }
    if (-not $enabled) { return '' }

    $base = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($base)) {
        try { $base = [Environment]::GetFolderPath('LocalApplicationData') } catch { $base = '' }
    }
    if ([string]::IsNullOrWhiteSpace($base)) {
        try { $base = [System.IO.Path]::GetTempPath() } catch { $base = '' }
    }
    if ([string]::IsNullOrWhiteSpace($base)) { return '' }
    return (Join-Path $base 'WorkbenchData\edge-gemini-profile')
}

function Resolve-EdgeExecutablePath {
    <#
      探测本机 Edge 可执行文件：优先 Program Files (x86)，其次 Program Files；
      都不存在时回落标准 Edge 路径（不返回空串，避免 WebApp 槽位的 ExePath 被清空）。
      -Fallback 仅在它本身就是 msedge.exe 路径时才被采用。
    #>
    param([AllowNull()][string]$Fallback = '')
    $rel = 'Microsoft\Edge\Application\msedge.exe'
    $candidates = @()
    foreach ($baseDir in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$baseDir)) { $candidates += (Join-Path ([string]$baseDir) $rel) }
    }
    foreach ($c in @($candidates)) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    if (-not [string]::IsNullOrWhiteSpace($Fallback) -and $Fallback -match '(?i)msedge\.exe$') { return $Fallback }
    if (@($candidates).Count -gt 0) { return [string]$candidates[0] }
    return 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
}
function Test-SlotIsWebApp {
    <# 槽位是否为「独立网页应用」：AppType='WebApp'；旧配置缺字段时 gemini 视作 WebApp。 #>
    param([AllowNull()] $Tool = $null, [AllowNull()][string]$ToolId = '')
    if ($null -eq $Tool) { return ($ToolId -eq 'gemini') }
    if ($Tool.PSObject.Properties['AppType'] -and -not [string]::IsNullOrWhiteSpace([string]$Tool.AppType)) {
        return ([string]$Tool.AppType -eq 'WebApp')
    }
    return ([string]$ToolId -eq 'gemini')
}

function Get-SlotIsolatedProfileDir {
    <#
      取槽位专属浏览器数据目录：
        - gemini 红线：始终沿用 %LOCALAPPDATA%\WorkbenchData\edge-gemini-profile（保住登录态）；
        - 其它 WebApp：%LOCALAPPDATA%\WorkbenchData\edge-slot-<id>-profile（可用 IsolatedProfileDir 覆盖）。
    #>
    param([AllowNull()] $Config = $null, [AllowNull()][string]$ToolId = '')
    $localAppData = [Environment]::GetFolderPath('LocalApplicationData')
    $tool = $null
    if ($null -ne $Config -and $Config.PSObject.Properties['Tools'] -and $Config.Tools.PSObject.Properties[$ToolId]) { $tool = $Config.Tools.$ToolId }
    if ($null -ne $tool -and $tool.PSObject.Properties['IsolatedProfileDir'] -and -not [string]::IsNullOrWhiteSpace([string]$tool.IsolatedProfileDir)) {
        return [string]$tool.IsolatedProfileDir
    }
    $dirName = if ($ToolId -eq 'gemini') { 'edge-gemini-profile' } else { 'edge-slot-' + $ToolId + '-profile' }
    return (Join-Path $localAppData ('WorkbenchData\' + $dirName))
}

function Test-SlotIsolatedWindow {
    <# 窗口是否属于该 WebApp 槽位：命令行必须含该槽位专属 --user-data-dir（日常 Edge 永不匹配）。 #>
    param(
        [AllowNull()] $Tool = $null,
        [AllowNull()] $Window = $null,
        [AllowNull()][string]$ToolId = ''
    )
    if ($null -eq $Window) { return $false }
    $cmd = ''
    if ($Window.PSObject.Properties['CommandLine']) { $cmd = [string]$Window.CommandLine }
    if ([string]::IsNullOrWhiteSpace($cmd)) { return $false }
    $dir = ''
    if ($null -ne $Tool -and $Tool.PSObject.Properties['IsolatedProfileDir']) { $dir = [string]$Tool.IsolatedProfileDir }
    if ([string]::IsNullOrWhiteSpace($dir)) { $dir = Get-SlotIsolatedProfileDir -Config $null -ToolId $(if ($ToolId) { $ToolId } else { 'gemini' }) }
    if ([string]::IsNullOrWhiteSpace($dir)) { return $false }
    return (Test-CommandLineUsesProfileDir -CommandLine $cmd -ProfileMarker $dir)
}

function Get-OrphanIsolatedWebAppWindows {
    <#
      筛选开启专属 IsolatedProfileDir 的 WebApp 槽位在同一隔离目录下遗留的冗余可见副窗，
      跳过主选窗、已最小化/不可见窗口、小尺寸弹窗以及认证/DevTools 辅助窗口。
    #>
    param(
        [Parameter(Mandatory = $true)] [string]$ToolId,
        [Parameter(Mandatory = $true)] $ToolConfig,
        [AllowEmptyCollection()]
        [array]$Windows = @(),
        [IntPtr]$PrimaryHwnd = [IntPtr]::Zero
    )
    if ($null -eq $ToolConfig -or $PrimaryHwnd -eq [IntPtr]::Zero) { return @() }
    if (-not (Test-SlotIsWebApp -Tool $ToolConfig -ToolId $ToolId)) { return @() }
    $isoDir = ''
    if ($ToolConfig.PSObject.Properties['IsolatedProfileDir']) { $isoDir = ([string]$ToolConfig.IsolatedProfileDir).Trim() }
    if ([string]::IsNullOrWhiteSpace($isoDir)) { return @() }

    $orphans = @()
    foreach ($w in @($Windows)) {
        if ($null -eq $w) { continue }
        $h = [IntPtr]::Zero
        if ($w.PSObject.Properties['Hwnd'] -and $null -ne $w.Hwnd) {
            try { $h = [IntPtr]$w.Hwnd } catch { $h = [IntPtr]::Zero }
        }
        if ($h -eq [IntPtr]::Zero -or $h -eq $PrimaryHwnd) { continue }
        if (Test-IsConsoleClassWindow -Win $w) { continue }
        if (-not (Test-SlotIsolatedWindow -Tool $ToolConfig -Window $w -ToolId $ToolId)) { continue }
        if ($w.PSObject.Properties['IsMinimized'] -and [bool]$w.IsMinimized) { continue }
        if ($w.PSObject.Properties['IsVisible'] -and -not [bool]$w.IsVisible) { continue }

        $r = if ($w.PSObject.Properties['DwmFrameRect'] -and $null -ne $w.DwmFrameRect) {
            $w.DwmFrameRect
        } elseif ($w.PSObject.Properties['WindowRect'] -and $null -ne $w.WindowRect) {
            $w.WindowRect
        } else {
            $null
        }
        if ($null -ne $r) {
            $ww = [int]$r.Right - [int]$r.Left
            $wh = [int]$r.Bottom - [int]$r.Top
            if ($ww -lt 400 -or $wh -lt 300) { continue }
        }

        $rawTitle = if ($w.PSObject.Properties['Title']) { [string]$w.Title } else { '' }
        $title = ($rawTitle -replace '[\u200B-\u200F\uFEFF]', '').Trim()
        if ($title -match '(?i)(accounts\.google|Sign in|登录|DevTools|开发人员工具)') { continue }

        $orphans += $w
    }
    return @($orphans)
}

function Get-CapturableWindows {
    <#
      枚举「可抓取」的当前可见顶层应用窗口（纯函数，输入来自 EnumVisibleWindows 快照）：
        过滤：工作台自身窗口（顶栏/底板/设置中心，由 SelfHwnds 传入）／空标题／零尺寸／系统壳窗口。
      返回 Hwnd/Title/ProcessName/WindowClass/ExePath/WorkingDirectory。
    #>
    param(
        [AllowNull()][array]$Windows = @(),
        [AllowNull()][IntPtr[]]$SelfHwnds = @(),
        [AllowNull()][string[]]$ExcludeClasses = @()
    )
    $shellClasses = @('Progman', 'WorkerW', 'Shell_TrayWnd', 'Shell_SecondaryTrayWnd', 'NotifyIconOverflowWindow', 'Windows.UI.Core.CoreWindow')
    if ($null -ne $ExcludeClasses) { foreach ($c in $ExcludeClasses) { if (-not [string]::IsNullOrWhiteSpace([string]$c)) { $shellClasses += [string]$c } } }
    $selfSet = New-Object 'System.Collections.Generic.HashSet[Int64]'
    foreach ($h in @($SelfHwnds)) { if ($null -ne $h) { [void]$selfSet.Add([int64]$h) } }
    $out = @()
    foreach ($w in @($Windows)) {
        if ($null -eq $w) { continue }
        if ($selfSet.Contains([int64]$w.Hwnd)) { continue }
        $title = [string]$w.Title
        if ([string]::IsNullOrWhiteSpace($title)) { continue }
        $cls = [string]$w.ClassName
        if ($shellClasses -contains $cls) { continue }
        if ([bool]$w.IsToolWindow) { continue }
        $r = $w.WindowRect
        if ($null -eq $r) { continue }
        $wd = [int]$r.Right - [int]$r.Left
        $ht = [int]$r.Bottom - [int]$r.Top
        if ($wd -lt 120 -or $ht -lt 120) { continue }
        $exe = ''
        if ($w.PSObject.Properties['ExePath']) { $exe = [string]$w.ExePath }
        $workDir = ''
        if (-not [string]::IsNullOrWhiteSpace($exe)) { try { $workDir = [System.IO.Path]::GetDirectoryName($exe) } catch { $workDir = '' } }
        $out += [PSCustomObject]@{
            Hwnd             = [IntPtr]$w.Hwnd
            Title            = $title
            ProcessName      = [string]$w.ProcessName
            WindowClass      = $cls
            ExePath          = $exe
            WorkingDirectory = $workDir
        }
    }
    return @($out)
}

function Convert-CapturedWindowToSlotConfig {
    <#
      把抓取到的窗口元数据转成推荐槽位字段；浏览器窗口不按普通 exe 绑定，返回防呆标记与提示。
    #>
    param([AllowNull()] $Window = $null)
    $browsers = @('msedge', 'chrome', 'firefox', 'brave', 'opera', 'vivaldi', '360se', '360chrome', 'qqbrowser')
    if ($null -eq $Window) { return $null }
    $proc = ([string]$Window.ProcessName).Trim()
    $isBrowser = ($browsers -contains $proc.ToLowerInvariant())
    $title = [string]$Window.Title
    $keywords = ''
    if (-not [string]::IsNullOrWhiteSpace($title)) {
        $cut = $title.Trim()
        foreach ($sep in @(' - ', ' — ', ' | ', ' – ')) {
            $idx = $cut.IndexOf($sep)
            if ($idx -gt 0) { $cut = $cut.Substring(0, $idx); break }
        }
        if ($cut.Length -gt 24) { $cut = $cut.Substring(0, 24) }
        $keywords = $cut
    }
    $display = if ([string]::IsNullOrWhiteSpace($keywords)) { $proc } else { $keywords }
    return [PSCustomObject]@{
        DisplayName      = $display
        AppType          = $(if ($isBrowser) { 'WebApp' } else { 'Desktop' })
        ExePath          = $(if ($Window.PSObject.Properties['ExePath']) { [string]$Window.ExePath } else { '' })
        WorkingDirectory = $(if ($Window.PSObject.Properties['WorkingDirectory']) { [string]$Window.WorkingDirectory } else { '' })
        ProcessName      = $proc
        WindowClass      = $(if ($Window.PSObject.Properties['WindowClass']) { [string]$Window.WindowClass } else { '' })
        TitleKeywords    = $keywords
        IsBrowserWindow  = $isBrowser
        Hint             = $(if ($isBrowser) { '检测到浏览器窗口，建议改选「独立网页应用」并填写网址，以免与日常浏览器冲突' } else { '' })
    }
}

function Resolve-ToolLaunchArguments {
    <#
      统一拼装工具启动参数：开启 Gemini 独立隔离时，为 gemini 追加 --user-data-dir。
      幂等：已有 --user-data-dir 就不再重复追加（用户手改 Arguments 也不会被覆盖）。
    #>
    param(
        [AllowNull()] $Config = $null,
        [AllowNull()][string]$ToolId = '',
        [AllowNull()][AllowEmptyString()][string]$BaseArguments = ''
    )
    $resolved = if ($null -eq $BaseArguments) { '' } else { [string]$BaseArguments }
    $toolObj = $null
    if ($null -ne $Config -and $Config.PSObject.Properties['Tools'] -and $Config.Tools.PSObject.Properties[$ToolId]) { $toolObj = $Config.Tools.$ToolId }
    # gemini 显式关闭独立隔离时保持「共享 Edge」旧语义：原样返回参数，不强行塞 --user-data-dir
    #（此处直接读配置字段，避免 WindowMatcher 反向依赖 WindowController）
    $geminiIsoOn = $false
    if ($null -ne $Config -and $Config.PSObject.Properties['GeminiIsolatedProfile']) { $geminiIsoOn = [bool]$Config.GeminiIsolatedProfile }
    $geminiSharedMode = ($ToolId -eq 'gemini') -and -not $geminiIsoOn
    if ((Test-SlotIsWebApp -Tool $toolObj -ToolId $ToolId) -and $null -ne $toolObj -and -not $geminiSharedMode) {
        $url = if ($toolObj.PSObject.Properties['Url']) { [string]$toolObj.Url } else { '' }
        $url = ([string]$url).Trim()
        # 严格校验：必须是绝对 http/https，且不含引号 / 空白 / 控制字符（防命令行注入）
        $urlOk = $false
        if (-not [string]::IsNullOrWhiteSpace($url) -and $url -notmatch '["\s\x00-\x1F]') {
            $uri = $null
            try { $urlOk = [System.Uri]::TryCreate($url, [System.UriKind]::Absolute, [ref]$uri) } catch { $urlOk = $false }
            if ($urlOk) { $urlOk = ($uri.Scheme -eq 'http' -or $uri.Scheme -eq 'https') }
        }
        if ($urlOk) {
            $dir = Get-SlotIsolatedProfileDir -Config $Config -ToolId $ToolId
            # 目录本身也要消毒：去掉引号/控制字符，交给引号包裹时不会被提前闭合
            if (-not [string]::IsNullOrWhiteSpace($dir)) {
                $dir = ([string]$dir).Trim().TrimEnd('\')
                if ($dir -match '["\x00-\x1F]') { $dir = '' }
            }
            # 先剔除 BaseArguments 里残留的旧 --app= / --user-data-dir=（用户改了网址后必须立即生效，
            # 不能被历史参数里的旧 --app 顶掉；本函数保持幂等：重复调用结果一致）
            $extra = [string]$resolved
            $extra = [regex]::Replace($extra, '(?i)--app=(?:"[^"]*"|\S*)', '')
            $extra = [regex]::Replace($extra, '(?i)--user-data-dir=(?:"[^"]*"|\S*)', '')
            # 这两个开关也由本函数统一补齐，重复调用不得叠加
            $extra = [regex]::Replace($extra, '(?i)(^|\s)--no-first-run(?=\s|$)', ' ')
            $extra = [regex]::Replace($extra, '(?i)(^|\s)--new-window(?=\s|$)', ' ')
            $extra = ($extra -replace '\s+', ' ').Trim()
            $parts = @('--app="' + $url + '"')
            if (-not [string]::IsNullOrWhiteSpace($dir)) { $parts += ('--user-data-dir="' + $dir + '"') }
            $parts += '--no-first-run'
            $parts += '--new-window'
            $tail = if ([string]::IsNullOrWhiteSpace($extra)) { '' } else { ' ' + $extra }
            return (($parts -join ' ') + $tail).Trim()
        }
    }
    if ([string]$ToolId -eq 'gemini') {
        $profileDir = Get-GeminiIsolatedUserDataDir -Config $Config
        if (-not [string]::IsNullOrWhiteSpace($profileDir)) {
            $hasUserDataDir = $false
            try { $hasUserDataDir = ($resolved -match '(?i)--user-data-dir') } catch { $hasUserDataDir = $false }
            if (-not $hasUserDataDir) {
                $resolved = (([string]$resolved).Trim() + ' --user-data-dir="' + $profileDir + '"').Trim()
            }
        }
    }
    return $resolved
}

function Get-LaunchPlan {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [AllowEmptyCollection()]
        [array]$Windows = @(),
        [AllowEmptyCollection()]
        [string[]]$RunningProcessNames = @(),
        # 已有 ProxyGate 正在跑（它在做网络探测 / 已经拉起 Antigravity 但窗口还没出）：
        # 视为「Antigravity 启动中」，绝不再发第二次 ProxyGate（否则第二次会弹 "already running" 确认框）。
        [bool]$ProxyGateInFlight = $false,
        # 进程表快照（@{Pid;ParentPid;Name;CommandLine}）；供进程内单测注入，真实路径传 $null 走实时枚举
        [AllowNull()] $ProcessTable = $null
    )

    $procSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($pn in $RunningProcessNames) {
        if (-not [string]::IsNullOrWhiteSpace($pn)) {
            [void]$procSet.Add($pn)
        }
    }

    # 只对「已启用 + 当前布局」的槽位生成计划：停用槽位不拉起、不报缺失
    $order = @(Get-ActiveSlotOrder -Config $Config)

    $plan = @()

    foreach ($toolId in $order) {
        $tool = $Config.Tools.$toolId
        $matchedWindow = Select-ToolWindow -ToolId $toolId -ToolConfig $tool -Windows $Windows
        $hasWindow = ($null -ne $matchedWindow)
        $isWebSlot = Test-SlotIsWebApp -Tool $tool -ToolId $toolId
        $useGate = $false
        if ($tool.PSObject.Properties['UseProxyGate']) { $useGate = [bool]$tool.UseProxyGate }

        # 1 号槽只有在「显式 UseProxyGate=true 且仍是桌面软件」时才走 ProxyGate 专属路径；
        # 关掉代理开关或改配成独立网页应用后，按普通桌面 / 隔离网页应用生成计划。
        if ($toolId -eq 'antigravity' -and $useGate -and -not $isWebSlot) {
            # Red line: NEVER call ProxyGate if Antigravity process or window already exists
            $agProcessRunning = $procSet.Contains($tool.ProcessName) -or $hasWindow -or $ProxyGateInFlight
            if ($agProcessRunning) {
                $reason = if ($ProxyGateInFlight -and -not ($procSet.Contains($tool.ProcessName) -or $hasWindow)) {
                    'ProxyGate launch already in flight (network probe / window pending); duplicate gate strictly forbidden.'
                } else {
                    'Antigravity process or window already exists; ProxyGate invocation strictly forbidden.'
                }
                $plan += [PSCustomObject]@{
                    ToolId       = $toolId
                    Action       = 'ReuseOnly'
                    FilePath     = ''
                    Arguments    = ''
                    Reason       = $reason
                    MatchedWindow = $matchedWindow
                }
            } else {
                $pgScript = [string]$Config.ProxyGate.ScriptPath
                $pgApp = [string]$Config.ProxyGate.App
                $pgPort = [int]$Config.ProxyGate.ProxyPort
                $tunFlag = if ($Config.ProxyGate.AllowTun) { ' -AllowTun' } else { '' }
                $exePath = [string]$tool.ExePath
                # -ExtraArgs 是「一个整体参数」：按 CommandLineToArgvW 规则转义后放进引号
                $extraFlag = if (-not [string]::IsNullOrWhiteSpace([string]$tool.Arguments)) { ' -ExtraArgs ' + (Format-WindowsCommandArg -Value ([string]$tool.Arguments) -ForceQuote) } else { '' }
                # App 名只允许简单标识符，杜绝把任意命令拼进 -App
                if ($pgApp -notmatch '^[A-Za-z0-9._-]+$') { $pgApp = 'antigravity' }
                $args = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -NonInteractive -File ' + (Format-WindowsCommandArg -Value $pgScript -ForceQuote) + ' -App ' + $pgApp + ' -ProxyPort ' + $pgPort + $tunFlag + ' -ExePath ' + (Format-WindowsCommandArg -Value $exePath -ForceQuote) + $extraFlag
                $plan += [PSCustomObject]@{
                    ToolId        = $toolId
                    Action        = 'LaunchViaProxyGate'
                    FilePath      = (Get-SystemPowerShellPath)
                    Arguments     = $args
                    Reason        = 'Antigravity not running; launching through ProxyGate.'
                    MatchedWindow = $null
                }
            }
            continue
        }

        # 2 号槽仅当仍是 WebApp 时保留 Gemini 专属分支；改配为桌面软件后走下面的通用逻辑
        if ($toolId -eq 'gemini' -and $isWebSlot) {
            if ($hasWindow) {
                $plan += [PSCustomObject]@{
                    ToolId        = $toolId
                    Action        = 'ReuseOnly'
                    FilePath      = ''
                    Arguments     = ''
                    Reason        = 'Gemini independent app window already exists.'
                    MatchedWindow = $matchedWindow
                }
            } else {
                # Gemini 独立隔离：参数里追加 --user-data-dir，拥有独立进程树（TaskWatcher 才能精准采样）
                $geminiArgs = Resolve-ToolLaunchArguments -Config $Config -ToolId $toolId -BaseArguments ([string]$tool.Arguments)
                $plan += [PSCustomObject]@{
                    ToolId        = $toolId
                    Action        = 'Launch'
                    FilePath      = [string]$tool.ExePath
                    Arguments     = $geminiArgs
                    Reason        = 'Gemini independent app window not found; launching Edge app mode.'
                    MatchedWindow = $null
                }
            }
            continue
        }

        # 通用分支（DSH / WorkBuddy / 用户新增的 WebApp / 改配为 Desktop 的其它槽位）
        # WebApp 槽位判活只看「本槽位专属隔离实例」：日常 Edge / Gemini 常驻的 msedge 绝不能算它在运行，
        # 否则新网页槽位会被误判 ReuseOnly，永远拉不起来。
        $isoRunning = $false
        if ($isWebSlot -and $toolId -ne 'gemini') {
            $isoRunning = [bool](Test-SlotIsolatedInstanceRunning -Config $Config -ToolId $toolId -ProcessTable $ProcessTable)
        }
        # WebApp 一律以「有没有自己的窗口」为准：Edge 后台常驻进程不能代表窗口存在，
        # 否则驻留进程会让计划永远停在 ReuseOnly、新窗口再也拉不起来。
        $isRunning = if ($isWebSlot) { $hasWindow } else { $hasWindow -or $procSet.Contains($tool.ProcessName) }
        if ($isRunning) {
            $plan += [PSCustomObject]@{
                ToolId        = $toolId
                Action        = 'ReuseOnly'
                FilePath      = ''
                Arguments     = ''
                Reason        = "$($tool.DisplayName) already running."
                MatchedWindow = $matchedWindow
            }
        } else {
            # WebApp：主路径就必须带上完整的 --app="<Url>" --user-data-dir="…"（不依赖 SmartSlotCall 的兜底分支）
            $launchArgs = if ($isWebSlot) {
                Resolve-ToolLaunchArguments -Config $Config -ToolId $toolId -BaseArguments ([string]$tool.Arguments)
            } else {
                [string]$tool.Arguments
            }
            $launchReason = if ($isWebSlot) { "$($tool.DisplayName) 隔离实例未运行；按专属 --user-data-dir 拉起。" } else { "$($tool.DisplayName) not running; launching executable." }
            $plan += [PSCustomObject]@{
                ToolId        = $toolId
                Action        = 'Launch'
                FilePath      = [string]$tool.ExePath
                Arguments     = $launchArgs
                Reason        = $launchReason
                MatchedWindow = $null
            }
        }
    }

    # 为每个计划步骤补上工作目录（WorkBuddy 等 Electron 客户端缺 cwd 会直接退出不建窗）
    foreach ($step in $plan) {
        $wd = ''
        $tid = [string]$step.ToolId
        if (-not [string]::IsNullOrWhiteSpace($tid) -and $Config.Tools.PSObject.Properties[$tid]) {
            $wd = Get-ToolLaunchWorkingDirectory -ToolConfig $Config.Tools.$tid
        }
        [void]($step | Add-Member -NotePropertyName WorkingDirectory -NotePropertyValue $wd -Force -PassThru)
        $viaSc = $false
        if (-not [string]::IsNullOrWhiteSpace($tid) -and $Config.Tools.PSObject.Properties[$tid]) {
            $toolSc = $Config.Tools.$tid
            if ($toolSc.PSObject.Properties['LaunchViaShortcut']) { $viaSc = [bool]$toolSc.LaunchViaShortcut }
        }
        [void]($step | Add-Member -NotePropertyName LaunchViaShortcut -NotePropertyValue $viaSc -Force -PassThru)
    }

    return $plan
}
