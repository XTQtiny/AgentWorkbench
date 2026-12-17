#requires -Version 5.1
Set-StrictMode -Version Latest

$script:SrcDir = $PSScriptRoot
. (Join-Path $script:SrcDir 'ConfigManager.ps1')
. (Join-Path $script:SrcDir 'LayoutEngine.ps1')
. (Join-Path $script:SrcDir 'WindowMatcher.ps1')
. (Join-Path $script:SrcDir 'ShortcutManager.ps1')
. (Join-Path $script:SrcDir 'LogManager.ps1')

function Get-ProcessByExactName {
    <#
      按「进程名精确比对」取进程，彻底堵死 Get-Process -Name 的通配符语义。
      -Name "*" 或 "ms*" 这类输入在旧实现里会被当成通配符，可能一次拿到一堆进程并被强杀。
      含通配符的进程名一律返回空数组（Fail-Closed）。
    #>
    param([AllowNull()][string]$Name = '')
    $proc = ([string]$Name).Trim()
    if ([string]::IsNullOrWhiteSpace($proc)) { return @() }
    $hasWildcard = $false
    try { $hasWildcard = [System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($proc) } catch { $hasWildcard = $false }
    if ($hasWildcard) { return @() }
    $probe = $proc
    if ($probe.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $probe = $probe.Substring(0, $probe.Length - 4) }
    $out = @()
    foreach ($p in @(Get-Process -ErrorAction SilentlyContinue)) {
        if ($null -eq $p) { continue }
        if ([string]$p.ProcessName -ieq $probe) { $out += $p }
    }
    return $out
}
function Get-StateValueSafe {
    <# 兼容 Hashtable 与 PSCustomObject 的安全取值（StrictMode 下缺键不能直接 .Xxx）。 #>
    param([AllowNull()] $State = $null, [string]$Key = '')
    if ($null -eq $State -or [string]::IsNullOrWhiteSpace($Key)) { return $null }
    if ($State -is [System.Collections.IDictionary]) {
        if ($State.Contains($Key)) { return $State[$Key] }
        return $null
    }
    if ($null -ne $State.PSObject.Properties[$Key]) { return $State.$Key }
    return $null
}

function ConvertTo-SafeWindowHandle {
    <# [IntPtr] 强转前必须判空：@($null) 或 "" 直接强转会抛 PSInvalidCast。 #>
    param([AllowNull()] $Value = $null)
    if ($null -eq $Value) { return [IntPtr]::Zero }
    try { return [IntPtr]$Value } catch { return [IntPtr]::Zero }
}

function Import-WorkbenchNativeApi {
    <#
      以「源码 SHA-256 前 12 位」作为版本指纹缓存编译产物：
        - 命中 cache/Win32Native.<hash>.dll  -> 直接加载，跳过现场编译（冷启动提速）
        - 未命中/源码变更                    -> 编译到新 dll，并清理旧哈希 dll
        - 缓存损坏/被占用                    -> 自动回退内存编译，绝不导致启动崩溃
    #>
    param(
        [string]$SourcePath = (Join-Path $script:SrcDir 'Win32Native.cs'),
        [string]$CacheDir = '',
        [bool]$Enabled = $true,
        [string]$LogPath = ''
    )
    $typeName = 'Workbench.Native.Win32Api'
    $result = [PSCustomObject]@{ Loaded = $false; Source = 'none'; Hash = ''; ElapsedMs = 0; CachePath = '' }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    if ($typeName -as [type]) {
        $result.Loaded = $true; $result.Source = 'already-loaded'
        return $result
    }
    if ([string]::IsNullOrWhiteSpace($CacheDir)) {
        $CacheDir = Join-Path (Split-Path -Parent $script:SrcDir) 'cache'
    }
    if (-not (Test-Path -LiteralPath $SourcePath)) { throw "Win32Native.cs not found: $SourcePath" }
    $code = [System.IO.File]::ReadAllText($SourcePath, [System.Text.Encoding]::UTF8)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hash = ''
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($code)
        $hash = ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').Substring(0, 12).ToLowerInvariant()
    } finally { $sha.Dispose() }
    $result.Hash = $hash
    $refs = @('System.Drawing', 'UIAutomationClient', 'UIAutomationTypes')
    $log = {
        param([string]$msg)
        if ([string]::IsNullOrWhiteSpace($LogPath)) { return }
        try {
            $line = "{0} {1}" -f (Get-Date).ToString('o'), $msg
            [System.IO.File]::AppendAllText($LogPath, $line + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
        } catch { }
    }

    if ($Enabled) {
        try {
            if (-not (Test-Path -LiteralPath $CacheDir)) { New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null }
            $dll = Join-Path $CacheDir ("Win32Native.$hash.dll")
            $result.CachePath = $dll
            if (Test-Path -LiteralPath $dll) {
                try {
                    Add-Type -Path $dll -ErrorAction Stop
                    if ($typeName -as [type]) {
                        $sw.Stop()
                        $result.Loaded = $true; $result.Source = 'cache-hit'; $result.ElapsedMs = [int]$sw.ElapsedMilliseconds
                        & $log ("[NativeCache] HIT hash={0} ms={1}" -f $hash, $result.ElapsedMs)
                        return $result
                    }
                } catch {
                    try { Remove-Item -LiteralPath $dll -Force -ErrorAction SilentlyContinue } catch { }
                }
            }
            # 未命中：编译到缓存 dll（旧哈希 dll 一并清理）
            Add-Type -TypeDefinition $code -ReferencedAssemblies $refs -OutputAssembly $dll -ErrorAction Stop
            if (-not ($typeName -as [type])) { Add-Type -Path $dll -ErrorAction Stop }
            try {
                Get-ChildItem -LiteralPath $CacheDir -Filter 'Win32Native.*.dll' -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -ne ("Win32Native.$hash.dll") } |
                    ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
            } catch { }
            $sw.Stop()
            $result.Loaded = $true; $result.Source = 'cache-miss-compiled'; $result.ElapsedMs = [int]$sw.ElapsedMilliseconds
            & $log ("[NativeCache] MISS (compiled) hash={0} ms={1}" -f $hash, $result.ElapsedMs)
            return $result
        } catch {
            & $log ("[NativeCache] cache failed -> memory fallback: " + $_.Exception.Message)
        }
    }

    # 兜底：传统内存编译（缓存关闭 / 缓存损坏 / 缓存目录不可写）
    Add-Type -TypeDefinition $code -ReferencedAssemblies $refs -ErrorAction Stop
    $sw.Stop()
    $result.Loaded = $true
    $result.Source = if ($Enabled) { 'memory-fallback' } else { 'memory' }
    $result.ElapsedMs = [int]$sw.ElapsedMilliseconds
    & $log ("[NativeCache] {0} hash={1} ms={2}" -f $result.Source, $hash, $result.ElapsedMs)
    return $result
}

function Initialize-Win32Native {
    param([AllowNull()]$Config = $null)
    $enabled = $true
    $logPath = ''
    if ($null -ne $Config) {
        if ($Config.PSObject.Properties['EnableNativeDllCache']) { $enabled = [bool]$Config.EnableNativeDllCache }
        try { $logPath = Join-Path (Split-Path -Parent $script:SrcDir) 'workbench.log' } catch { $logPath = '' }
    }
    [void](Import-WorkbenchNativeApi -Enabled $enabled -LogPath $logPath)
    [void][Workbench.Native.Win32Api]::EnableDpiAwareness()
}

function Invoke-ProxyGateCheck {
    param(
        [Parameter(Mandatory = $true)] $Config
    )
    $pgScript = [string]$Config.ProxyGate.ScriptPath
    if (-not (Test-Path -LiteralPath $pgScript)) {
        return [PSCustomObject]@{
            Success      = $false
            ExitCode     = -1
            ExitIp       = ''
            DirectIp     = ''
            Mode         = ''
            RawOutput    = ''
            ErrorMessage = "ProxyGate.ps1 not found: $pgScript"
        }
    }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    # 绝对路径：绝不依赖 PATH（PATH 可被用户目录里的假 powershell.exe 劫持）
    $sysPs = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psi.FileName = if (Test-Path -LiteralPath $sysPs) { $sysPs } else { 'powershell.exe' }
    $tunArg = if ($Config.ProxyGate.AllowTun) { ' -AllowTun' } else { '' }
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File ' + (Format-WindowsCommandArg -Value $pgScript -ForceQuote) + ' -CheckOnly -ProxyPort ' + ([int]$Config.ProxyGate.ProxyPort) + $tunArg + ' -NonInteractive'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true

    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(15000)) {
            try { $proc.Kill() } catch { }
            return [PSCustomObject]@{
                Success      = $false
                ExitCode     = -2
                ExitIp       = ''
                DirectIp     = ''
                Mode         = ''
                RawOutput    = ''
                ErrorMessage = 'ProxyGate check timed out (>15s)'
            }
        }
        $stdout = $stdoutTask.Result
        $stderr = $stderrTask.Result
        $raw = ($stdout + "`n" + $stderr).Trim()
        $exitCode = $proc.ExitCode

        $exitIp = ''
        $directIp = ''
        $mode = ''
        if ($raw -match 'exit=([^\s]+)') { $exitIp = $matches[1] }
        if ($raw -match 'direct=([^\s]+)') { $directIp = $matches[1] }
        if ($raw -match 'mode=([^\s]+)') { $mode = $matches[1] }

        return [PSCustomObject]@{
            Success      = ($exitCode -eq 0)
            ExitCode     = $exitCode
            ExitIp       = $exitIp
            DirectIp     = $directIp
            Mode         = $mode
            RawOutput    = $raw
            ErrorMessage = if ($exitCode -eq 0) { '' } else { if ([string]::IsNullOrWhiteSpace($raw)) { "ProxyGate exited with code $exitCode" } else { $raw } }
        }
    } catch {
        return [PSCustomObject]@{
            Success      = $false
            ExitCode     = -3
            ExitIp       = ''
            DirectIp     = ''
            Mode         = ''
            RawOutput    = ''
            ErrorMessage = $_.Exception.Message
        }
    } finally {
        if ($null -ne $proc) { $proc.Dispose() }
    }
}

function New-ToolLaunchShortcut {
    <#
      生成一个「带配置参数 + 工作目录」的临时 .lnk。
      explorer.exe 打开该 .lnk 等价于双击：既能绕过某些 Electron 客户端被强杀后的秒退状态，
      又能把 --force-device-scale-factor 之类的启动参数带给它。
    #>
    param(
        [Parameter(Mandatory = $true)] [string]$TargetPath,
        [AllowEmptyString()][string]$Arguments = '',
        [AllowEmptyString()][string]$WorkingDirectory = '',
        [string]$Destination = ''
    )
    if ([string]::IsNullOrWhiteSpace($TargetPath) -or -not (Test-Path -LiteralPath $TargetPath)) { return '' }
    if ([string]::IsNullOrWhiteSpace($Destination)) {
        $Destination = Join-Path $env:TEMP ('wb_launch_' + [Guid]::NewGuid().ToString('N') + '.lnk')
    }
    try {
        $ws = New-Object -ComObject WScript.Shell
        $sc = $ws.CreateShortcut($Destination)
        $sc.TargetPath = $TargetPath
        $sc.Arguments = $Arguments
        if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory) -and (Test-Path -LiteralPath $WorkingDirectory)) {
            $sc.WorkingDirectory = $WorkingDirectory
        }
        $sc.IconLocation = ($TargetPath + ',0')
        $sc.Save()
        return $Destination
    } catch {
        return ''
    }
}

function Invoke-ToolShellLaunch {
    <#
      通过临时 .lnk + explorer.exe 启动工具（等价双击快捷方式）。
      返回是否成功发起了启动（不保证窗口已建出，窗口由 presence watch / HealthTimer 认领）。
    #>
    param(
        [string]$ToolId = '',
        [Parameter(Mandatory = $true)] [string]$TargetPath,
        [AllowEmptyString()][string]$Arguments = '',
        [AllowEmptyString()][string]$WorkingDirectory = '',
        [string]$LogPath = ''
    )
    if ([string]::IsNullOrWhiteSpace($TargetPath) -or -not (Test-Path -LiteralPath $TargetPath)) { return $false }
    # 清理历史临时快捷方式，避免 TEMP 堆积
    try {
        Get-ChildItem $env:TEMP -Filter 'wb_launch_*.lnk' -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt (Get-Date).AddMinutes(-10) } |
            Remove-Item -Force -ErrorAction SilentlyContinue
    } catch { }
    $lnk = New-ToolLaunchShortcut -TargetPath $TargetPath -Arguments $Arguments -WorkingDirectory $WorkingDirectory
    if ([string]::IsNullOrWhiteSpace($lnk)) { return $false }
    try {
        $p = Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $lnk + '"') -PassThru
        if ($null -ne $p) { try { $p.Dispose() } catch { } }
        if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
            $msg = "{0} [ShellLaunch] tool={1} lnk={2} args='{3}'" -f (Get-Date).ToString('o'), $ToolId, $lnk, $Arguments
            try { [System.IO.File]::AppendAllText($LogPath, $msg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false))) } catch { }
        }
        return $true
    } catch {
        return $false
    }
}

function Remove-SensitiveLogText {
    <# 日志脱敏：确保外部启动器日志绝不泄露 Token / API Key / Cookie / 密码。 #>
    param([AllowNull()][string]$Text = '')
    $s = [string]$Text
    if ([string]::IsNullOrWhiteSpace($s)) { return '' }
    $s = [regex]::Replace($s, '(?i)(token|api[_-]?key|password|passwd|secret|cookie|authorization|bearer)\s*([:=])\s*([^\s;,&"'']+)', '$1$2***')
    return $s
}

function Write-ExternalLauncherLog {
    <# 写入结构化外部启动器日志（不含敏感凭据）。 #>
    param(
        [string]$LogPath = '',
        [AllowNull()][scriptblock]$Log = $null,
        [string]$ToolId = '',
        [string]$LaunchMode = 'ExternalLauncher',
        [string]$LauncherPath = '',
        [bool]$ManagerRunning = $false,
        [bool]$TargetWindowExists = $false,
        [int]$ElapsedMs = 0,
        [string]$MatchResult = 'none',
        [string]$AutoRelaunch = 'none',
        [AllowNull()] $CodexConnected = $null,
        [string]$Status = '',
        [string]$Reason = ''
    )
    $connText = if ($null -eq $CodexConnected) { 'unknown' } elseif ([bool]$CodexConnected) { 'true' } else { 'false' }
    $safePath = Remove-SensitiveLogText -Text $LauncherPath
    $safeReason = Remove-SensitiveLogText -Text $Reason
    $lineBody = ("[ExternalLauncher] tool={0} mode={1} launcher=`"{2}`" managerRunning={3} targetWindow={4} elapsedMs={5} match={6} autoRelaunch={7} codexConnected={8} status={9} reason=`"{10}`"" -f `
        $ToolId, $LaunchMode, $safePath, $ManagerRunning, $TargetWindowExists, $ElapsedMs, $MatchResult, $AutoRelaunch, $connText, $Status, $safeReason)
    if ($null -ne $Log) {
        try { & $Log $lineBody } catch { }
    }
    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
        try {
            $entry = "{0} {1}" -f (Get-Date).ToString('o'), $lineBody
            [System.IO.File]::AppendAllText($LogPath, $entry + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
        } catch { }
    }
    return $lineBody
}

function New-ExternalLauncherTrackState {
    <# 创建单工具外部启动器追踪状态（非阻塞异步等待与超时控制）。 #>
    param(
        [string]$ToolId = '',
        [string]$LauncherPath = '',
        [int]$TimeoutMs = 45000,
        [bool]$InFlight = $false,
        [bool]$ManagerExisted = $false,
        [bool]$TargetExisted = $false,
        [AllowNull()] $EnhancedConnected = $null,
        [string]$StatusCode = 'NotStarted',
        [string]$Reason = '',
        [string]$Action = '',
        [bool]$TimedOut = $false,
        [bool]$UserKeptNative = $false,
        [bool]$NeedsUserChoice = $false,
        [bool]$NeedsManualStart = $false,
        [bool]$IsTargetBusy = $false,
        # 是否曾经确认过增强连接（掉线 vs 从未确认 的判定依据，永不被单次 false 覆盖）
        [bool]$WasConnected = $false,
        # 连续明确「未连接」次数（单次 false 不作原生判定）
        [int]$FalseStreak = 0,
        [datetime]$NowUtc = ([DateTime]::UtcNow)
    )
    $clampedTimeout = Clamp-IntRange -Value $TimeoutMs -Min 5000 -Max 180000 -Fallback 45000
    $deadline = if ($InFlight) { $NowUtc.AddMilliseconds($clampedTimeout) } else { $null }
    return @{
        ToolId              = $ToolId
        LauncherPath        = $LauncherPath
        TimeoutMs           = $clampedTimeout
        InFlight            = $InFlight
        StartedUtc          = $NowUtc
        DeadlineUtc         = $deadline
        TimedOut            = $TimedOut
        ManagerExisted      = $ManagerExisted
        TargetExisted       = $TargetExisted
        EnhancedConnected   = $EnhancedConnected
        WasConnected        = $WasConnected
        FalseStreak         = $FalseStreak
        StatusCode          = $StatusCode
        StatusLabel         = (Get-ExternalLauncherStatusLabel -StatusCode $StatusCode)
        Reason              = $Reason
        Action              = $Action
        UserKeptNative      = $UserKeptNative
        NeedsUserChoice     = $NeedsUserChoice
        NeedsManualStart    = $NeedsManualStart
        IsTargetBusy        = $IsTargetBusy
        LastProbeUtc        = $null
        LastError           = ''
    }
}

function Resolve-ExternalTimeoutReport {
    <#
      截止时间用尽后的唯一收口口径（状态码+文案），供巡检/决策共用：
        - 没有主窗口（哪怕后台进程还在）      -> LaunchTimeout「启动超时」，绝不说窗口已出现、绝不说增强失败
        - 有主窗口且此前确认过连接            -> EnhancedLost「增强已断连」，不自动重启
        - 有主窗口但从未确认过连接            -> EnhancedUnverified「增强未确认」，单次 false 不作原生判定
    #>
    param(
        [bool]$HasWindow = $false,
        [bool]$WasConnected = $false
    )
    if (-not $HasWindow) {
        return [PSCustomObject]@{
            StatusCode  = 'LaunchTimeout'
            StatusLabel = (Get-ExternalLauncherStatusLabel -StatusCode 'LaunchTimeout')
            Reason      = '等待 Codex++ 拉起 Codex 主窗口已超时（未检测到 Codex 主窗口，仅有后台进程），已停止自动重试；请检查 Codex++ 管理器或右键手动重试/切换原生备用启动。'
        }
    }
    if ($WasConnected) {
        return [PSCustomObject]@{
            StatusCode  = 'EnhancedLost'
            StatusLabel = (Get-ExternalLauncherStatusLabel -StatusCode 'EnhancedLost')
            Reason      = '增强连接已掉线：先前已确认连接，掉线后本轮探测未连接。不会自动重启或杀窗口；可右键手动重试或暂保留，迟到的恢复会自动认回（增强已连接）。'
        }
    }
    return [PSCustomObject]@{
        StatusCode  = 'EnhancedUnverified'
        StatusLabel = (Get-ExternalLauncherStatusLabel -StatusCode 'EnhancedUnverified')
        Reason      = 'Codex 主窗口已出现但增强连接未确认（单次未连接不作为原生判定），已停止自动重试；不会自动重启，可右键手动重试或暂保留原生窗口。'
    }
}

function Test-ExternalProbeDue {
    # 只决定是否读取状态。超时后允许发现迟到的连接，绝不重发启动请求。
    param([AllowNull()][hashtable]$Track, [datetime]$NowUtc = [datetime]::UtcNow)
    if ($null -eq $Track) { return $true }
    if ($Track.UserKeptNative) { return $false }
    if ($null -eq $Track.LastProbeUtc) { return $true }
    $interval = if ($Track.EnhancedConnected -eq $true) { 120 } elseif ($Track.InFlight) { 4.5 } else { 20 }
    return (($NowUtc - [datetime]$Track.LastProbeUtc).TotalSeconds -ge $interval)
}

function Test-CodexPlusEnhancedConnection {
    <#
      调用 Codex++ 官方只读 MCP 入口（codex-plus-plus.exe --codex-plus-extension-mcp），
      执行 codexpp_extension_list 并解析 codexConnected 字段，验证当前 Codex 是否处于增强连接态。
      绝不修改客户端文件、绝不读取账号凭据、绝不在 UI 线程同步调用。
    #>
    param(
        [AllowNull()][string]$LauncherPath = '',
        [int]$TimeoutMs = 8000,
        [AllowNull()][scriptblock]$ProbeOverride = $null
    )
    $expanded = Resolve-ExpandedEnvPath -Path $LauncherPath
    if ($null -ne $ProbeOverride) {
        $swO = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            $ov = & $ProbeOverride $expanded
            $swO.Stop()
            if ($ov -is [bool]) {
                return [PSCustomObject]@{ Probed = $true; Connected = $ov; ExtensionCount = 0; ElapsedMs = [int]$swO.ElapsedMilliseconds; Error = '' }
            }
            if ($null -ne $ov) {
                $pOk = if ($ov.PSObject.Properties['Probed']) { [bool]$ov.Probed } else { $true }
                $pConn = if ($ov.PSObject.Properties['Connected']) { [bool]$ov.Connected } elseif ($ov.PSObject.Properties['CodexConnected']) { [bool]$ov.CodexConnected } else { $false }
                $pCnt = if ($ov.PSObject.Properties['ExtensionCount']) { [int]$ov.ExtensionCount } else { 0 }
                $pErr = if ($ov.PSObject.Properties['Error']) { [string]$ov.Error } else { '' }
                return [PSCustomObject]@{ Probed = $pOk; Connected = $pConn; ExtensionCount = $pCnt; ElapsedMs = [int]$swO.ElapsedMilliseconds; Error = $pErr }
            }
        } catch {
            $swO.Stop()
            return [PSCustomObject]@{ Probed = $false; Connected = $false; ExtensionCount = 0; ElapsedMs = [int]$swO.ElapsedMilliseconds; Error = $_.Exception.Message }
        }
    }

    if ([string]::IsNullOrWhiteSpace($expanded) -or -not (Test-Path -LiteralPath $expanded)) {
        return [PSCustomObject]@{
            Probed         = $false
            Connected      = $false
            ExtensionCount = 0
            ElapsedMs      = 0
            Error          = ("Launcher not found: {0}" -f $expanded)
        }
    }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $expanded
    $psi.Arguments = '--codex-plus-extension-mcp'
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8

    $proc = $null
    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        $writer = New-Object System.IO.StreamWriter($proc.StandardInput.BaseStream, $utf8NoBom)
        $writer.NewLine = "`n"
        $writer.WriteLine('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"AgentWorkbench","version":"1.0"}}}')
        $writer.WriteLine('{"jsonrpc":"2.0","method":"notifications/initialized","params":{}}')
        $writer.WriteLine('{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"codexpp_extension_list","arguments":{}}}')
        $writer.Flush()
        $writer.Close()

        $waitLimit = Clamp-IntRange -Value $TimeoutMs -Min 1500 -Max 20000 -Fallback 8000
        if (-not $proc.WaitForExit($waitLimit)) {
            try { $proc.Kill() } catch { }
            $sw.Stop()
            return [PSCustomObject]@{
                Probed         = $false
                Connected      = $false
                ExtensionCount = 0
                ElapsedMs      = [int]$sw.ElapsedMilliseconds
                Error          = ("Codex++ MCP probe timed out (>{0}ms)" -f $waitLimit)
            }
        }
        $stdout = $outTask.Result
        $stderr = $errTask.Result
        $sw.Stop()

        $foundResp = $false
        $connected = $false
        $extCount = 0
        foreach ($rawLine in ($stdout -split "`r?`n")) {
            $ln = ([string]$rawLine).Trim()
            if ([string]::IsNullOrWhiteSpace($ln) -or -not $ln.StartsWith('{')) { continue }
            $obj = $null
            try { $obj = $ln | ConvertFrom-Json } catch { $obj = $null }
            if ($null -eq $obj) { continue }
            if (-not $obj.PSObject.Properties['id'] -or [int]$obj.id -ne 2) { continue }
            if ($obj.PSObject.Properties['result'] -and $null -ne $obj.result) {
                $resObj = $obj.result
                if ($resObj.PSObject.Properties['isError'] -and $resObj.isError) { continue }
                if ($resObj.PSObject.Properties['structuredContent'] -and $null -ne $resObj.structuredContent) {
                    $sc = $resObj.structuredContent
                    if ($sc.PSObject.Properties['codexConnected'] -and $sc.codexConnected -is [bool]) {
                        $connected = [bool]$sc.codexConnected
                        $foundResp = $true
                    }
                    if ($sc.PSObject.Properties['items'] -and $null -ne $sc.items) {
                        $extCount = @($sc.items).Count
                    }
                }
                if (-not $foundResp -and $resObj.PSObject.Properties['content'] -and $null -ne $resObj.content) {
                    foreach ($cItem in @($resObj.content)) {
                        if ($null -ne $cItem -and $cItem.PSObject.Properties['text']) {
                            $inner = $null
                            try { $inner = ([string]$cItem.text) | ConvertFrom-Json } catch { $inner = $null }
                            if ($null -ne $inner -and $inner.PSObject.Properties['codexConnected'] -and $inner.codexConnected -is [bool]) {
                                $connected = [bool]$inner.codexConnected
                                $foundResp = $true
                                if ($inner.PSObject.Properties['items'] -and $null -ne $inner.items) { $extCount = @($inner.items).Count }
                                break
                            }
                        }
                    }
                }
            }
        }
        if (-not $foundResp) {
            $errMsg = if (-not [string]::IsNullOrWhiteSpace($stderr)) { ($stderr -split "`r?`n")[0] } else { "MCP response missing codexConnected (exit=$($proc.ExitCode))" }
            return [PSCustomObject]@{
                Probed         = $false
                Connected      = $false
                ExtensionCount = 0
                ElapsedMs      = [int]$sw.ElapsedMilliseconds
                Error          = (Remove-SensitiveLogText -Text $errMsg)
            }
        }
        return [PSCustomObject]@{
            Probed         = $true
            Connected      = $connected
            ExtensionCount = $extCount
            ElapsedMs      = [int]$sw.ElapsedMilliseconds
            Error          = ''
        }
    } catch {
        $sw.Stop()
        return [PSCustomObject]@{
            Probed         = $false
            Connected      = $false
            ExtensionCount = 0
            ElapsedMs      = [int]$sw.ElapsedMilliseconds
            Error          = (Remove-SensitiveLogText -Text $_.Exception.Message)
        }
    } finally {
        if ($null -ne $proc) { try { $proc.Dispose() } catch { } }
    }
}

function Invoke-ActivateExistingCodexPlusManager {
    <#
      情况 B：Codex++ 管理器已在运行时，使用 Codex++ 2.9.12 官方单实例唤醒通道
      （%USERPROFILE%\.codex-session-delete\window-activation-57574.request）唤起现有管理器窗口，
      绝不重复创建新的管理器实例。
    #>
    param(
        [string]$StateDir = '',
        [string]$LogPath = '',
        [AllowNull()][scriptblock]$ActivateAction = $null
    )
    if ($null -ne $ActivateAction) {
        try { return [bool](& $ActivateAction) } catch { return $false }
    }
    $dir = $StateDir
    if ([string]::IsNullOrWhiteSpace($dir)) {
        $homeDir = $env:USERPROFILE
        if ([string]::IsNullOrWhiteSpace($homeDir)) {
            try { $homeDir = [Environment]::GetFolderPath('UserProfile') } catch { $homeDir = '' }
        }
        if (-not [string]::IsNullOrWhiteSpace($homeDir)) {
            $dir = Join-Path $homeDir '.codex-session-delete'
        }
    }
    $signaled = $false
    if (-not [string]::IsNullOrWhiteSpace($dir)) {
        try {
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            $reqFile = Join-Path $dir 'window-activation-57574.request'
            $epochNs = [string]([int64](([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()) * 1000000))
            [System.IO.File]::WriteAllText($reqFile, $epochNs, (New-Object System.Text.UTF8Encoding($false)))
            $signaled = $true
        } catch { $signaled = $false }
    }
    # 若管理器已有可见顶层窗口，顺手前台聚焦（绝不强制显示隐藏托盘面板，隐藏态交由上面官方请求文件由主进程 show_main_window 处理）
    try {
        if (-not $StateDir -and ('Workbench.Native.Win32Api' -as [type])) {
            $visWins = @([Workbench.Native.Win32Api]::EnumVisibleWindows())
            $mgrWin = $visWins | Where-Object {
                $null -ne $_ -and ([string]$_.ProcessName -ieq 'codex-plus-plus' -or [string]$_.ProcessName -ieq 'codex-plus-plus-manager') -and -not [bool]$_.IsMinimized
            } | Select-Object -First 1
            if ($null -ne $mgrWin -and [IntPtr]$mgrWin.Hwnd -ne [IntPtr]::Zero) {
                [void][Workbench.Native.Win32Api]::FocusWindow([IntPtr]$mgrWin.Hwnd)
                $signaled = $true
            }
        }
    } catch { }
    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
        try {
            $line = "{0} [ExternalLauncher] activate-existing-manager signaled={1}" -f (Get-Date).ToString('o'), $signaled
            [System.IO.File]::AppendAllText($LogPath, $line + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
        } catch { }
    }
    return $signaled
}

function Test-ExternalTargetBusy {
    <#
      情况 D 重启前繁忙检测（只读，绝不读取凭据）：
        1) 优先查 TaskWatcherState 中对应槽位是否处于 Busy；
        2) 检查 %USERPROFILE%\.codex\sessions 下近期是否有活跃写入（15 秒内）；
        3) 支持注入 -BusyProbe 便于回归测试。
    #>
    param(
        [string]$ToolId = 'chatgpt',
        [AllowNull()] $TaskWatcherState = $null,
        [int]$SlotIndex = -1,
        [int]$RecentSessionSeconds = 15,
        [string]$CodexSessionsDir = '',
        [AllowNull()][scriptblock]$BusyProbe = $null
    )
    if ($null -ne $BusyProbe) {
        try {
            $r = & $BusyProbe $ToolId
            if ($r -is [bool]) { return [PSCustomObject]@{ IsBusy = $r; Reason = $(if ($r) { 'busy-probe' } else { '' }) } }
            if ($null -ne $r -and $r.PSObject.Properties['IsBusy']) {
                return [PSCustomObject]@{ IsBusy = [bool]$r.IsBusy; Reason = $(if ($r.PSObject.Properties['Reason']) { [string]$r.Reason } else { '' }) }
            }
        } catch { }
    }
    if ($null -ne $TaskWatcherState -and $TaskWatcherState.PSObject.Properties['Slots']) {
        $slots = @($TaskWatcherState.Slots)
        for ($i = 0; $i -lt $slots.Count; $i++) {
            $sl = $slots[$i]
            if ($null -eq $sl) { continue }
            $matchSlot = ($SlotIndex -ge 0 -and $i -eq $SlotIndex) -or ($sl.PSObject.Properties['ToolId'] -and [string]$sl.ToolId -ieq $ToolId)
            if ($matchSlot -and $sl.PSObject.Properties['Phase'] -and [string]$sl.Phase -eq 'Busy') {
                return [PSCustomObject]@{ IsBusy = $true; Reason = 'task-watcher-busy' }
            }
        }
    }
    $sessDir = $CodexSessionsDir
    if ([string]::IsNullOrWhiteSpace($sessDir)) {
        $homeDir = $env:USERPROFILE
        if ([string]::IsNullOrWhiteSpace($homeDir)) {
            try { $homeDir = [Environment]::GetFolderPath('UserProfile') } catch { $homeDir = '' }
        }
        if (-not [string]::IsNullOrWhiteSpace($homeDir)) {
            $sessDir = Join-Path $homeDir '.codex\sessions'
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($sessDir) -and (Test-Path -LiteralPath $sessDir)) {
        try {
            $cutoff = (Get-Date).AddSeconds(-[Math]::Max(5, $RecentSessionSeconds))
            $recent = Get-ChildItem -LiteralPath $sessDir -Recurse -File -ErrorAction SilentlyContinue |
                Where-Object { $_.LastWriteTime -ge $cutoff } | Select-Object -First 1
            if ($null -ne $recent) {
                return [PSCustomObject]@{ IsBusy = $true; Reason = 'recent-codex-session-activity' }
            }
        } catch { }
    }
    return [PSCustomObject]@{ IsBusy = $false; Reason = '' }
}

function Test-IsProtectedLauncherProcess {
    <# 退出/关闭/幽灵清理红线：绝不误杀 Codex++ 等外部启动器进程。 #>
    param(
        [AllowNull()][string]$ProcessName = '',
        [AllowNull()] $Config = $null
    )
    $pn = ([string]$ProcessName).Trim()
    if ([string]::IsNullOrWhiteSpace($pn)) { return $false }
    if ($pn.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $pn = $pn.Substring(0, $pn.Length - 4) }
    $low = $pn.ToLowerInvariant()
    if ($low -in @('codex-plus-plus', 'codex-plus-plus-manager')) { return $true }
    if ($null -ne $Config -and $Config.PSObject.Properties['Tools'] -and $null -ne $Config.Tools) {
        foreach ($prop in $Config.Tools.PSObject.Properties) {
            $t = $prop.Value
            if ($null -eq $t -or -not (Test-ToolUsesExternalLauncher -Tool $t)) { continue }
            $lp = (Get-ToolLauncherProcessName -Tool $t).ToLowerInvariant()
            if (-not [string]::IsNullOrWhiteSpace($lp) -and $low -eq $lp) { return $true }
        }
    }
    return $false
}

function Get-StartupRelaunchDecision {
    <#
      启动护航期「漏拉起」兜底判定（纯函数）：
        - 只看当前布局应显示的槽位；离线且未处理过才考虑；
        - 外部启动器槽位（LaunchMode=ExternalLauncher）：启动在途 / 超时 / 管理器已在跑 / 目标进程已存在时一律禁止 Wake 或原生补拉；
        - 目标进程不存在：启动满 RelaunchAfterMs（默认 4s）后补拉一次（Antigravity 还需 !ProxyGateInFlight）；
        - 进程存在但无可见窗口（托盘/僵尸）：启动满 WakeAfterMs（默认 6s）后唤醒一次；
          允许幽灵清理的独立客户端（AllowGhostProcessCleanup）先按 ExePath 精确结束残留再拉起；
          隔离 Gemini 与共享浏览器一律不碰。
      每个槽位每次启动最多执行 1 次：由调用方用 AlreadyHandled 记录，防死循环。
    #>
    param(
        [Parameter(Mandatory = $true)][string]$ToolId,
        [int]$SlotIndex = 0,
        [bool]$SlotOffline = $true,
        [bool]$ProcessExists = $false,
        [int]$BootAgeMs = 0,
        [bool]$ProxyGateInFlight = $false,
        [bool]$AlreadyHandled = $false,
        [bool]$AllowGhostProcessCleanup = $false,
        [string]$Mode = 'Grid2x2',
        # WebApp 槽位：按专属隔离实例判活（IsolatedInstanceRunning），不看 msedge 进程名
        [bool]$IsWebApp = $false,
        [bool]$IsolatedInstanceRunning = $false,
        [int]$RelaunchAfterMs = 4000,
        [int]$WakeAfterMs = 6000,
        [string]$LaunchMode = 'Native',
        [bool]$ExternalLaunchInFlight = $false,
        [bool]$ExternalLaunchTimedOut = $false,
        [bool]$ExternalLauncherRunning = $false
    )
    $tid = if ([string]::IsNullOrWhiteSpace($ToolId)) { '' } else { $ToolId.Trim().ToLowerInvariant() }
    if ($tid -eq '') { return ([PSCustomObject]@{ Action = 'None'; Reason = 'unknown-tool'; KillFirst = $false }) }
    if (Test-SlotModeHidden -Mode $Mode -SlotIndex $SlotIndex) { return ([PSCustomObject]@{ Action = 'None'; Reason = 'mode-hidden'; KillFirst = $false }) }
    if (-not $SlotOffline) { return ([PSCustomObject]@{ Action = 'None'; Reason = 'online'; KillFirst = $false }) }
    if ($AlreadyHandled) { return ([PSCustomObject]@{ Action = 'None'; Reason = 'already-handled'; KillFirst = $false }) }

    # 外部启动器防绕过护栏：启动未结束前严禁重复触发 Wake / Relaunch，也绝不绕过 Codex++ 拉起原生客户端
    if ((Resolve-ToolLaunchMode -Value $LaunchMode) -eq 'ExternalLauncher') {
        if ($ExternalLaunchInFlight) {
            return ([PSCustomObject]@{ Action = 'None'; Reason = 'external-launcher-in-flight'; KillFirst = $false })
        }
        if ($ExternalLaunchTimedOut) {
            return ([PSCustomObject]@{ Action = 'None'; Reason = 'external-launcher-timed-out'; KillFirst = $false })
        }
        if ($ExternalLauncherRunning) {
            return ([PSCustomObject]@{ Action = 'None'; Reason = 'external-manager-already-running'; KillFirst = $false })
        }
        if ($ProcessExists) {
            return ([PSCustomObject]@{ Action = 'None'; Reason = 'external-target-present'; KillFirst = $false })
        }
        if ($BootAgeMs -lt $RelaunchAfterMs) {
            return ([PSCustomObject]@{ Action = 'None'; Reason = 'too-early'; KillFirst = $false })
        }
        return ([PSCustomObject]@{ Action = 'Relaunch'; Reason = 'external-launcher-missing'; KillFirst = $false })
    }

    $effectiveExists = $ProcessExists
    if ($IsWebApp) { $effectiveExists = $IsolatedInstanceRunning }
    if (-not $effectiveExists) {
        if ($BootAgeMs -lt $RelaunchAfterMs) { return ([PSCustomObject]@{ Action = 'None'; Reason = 'too-early'; KillFirst = $false }) }
        if ($tid -eq 'antigravity' -and $ProxyGateInFlight) { return ([PSCustomObject]@{ Action = 'None'; Reason = 'gate-in-flight'; KillFirst = $false }) }
        return ([PSCustomObject]@{ Action = 'Relaunch'; Reason = 'process-missing'; KillFirst = $false })
    }
    # 进程活着但没有可见主窗口：托盘/隐藏/窗口已关但守护子进程还活着
    # WebApp 槽位（含隔离 Gemini）：实例在跑但窗口不在 -> 补一个 app 窗口，绝不按进程名结束浏览器
    if ($IsWebApp) {
        if ($BootAgeMs -lt $WakeAfterMs) { return ([PSCustomObject]@{ Action = 'None'; Reason = 'too-early'; KillFirst = $false }) }
        return ([PSCustomObject]@{ Action = 'Wake'; Reason = 'isolated-instance-without-window'; KillFirst = $false })
    }
    # 非 WebApp 但进程名本身就是浏览器（用户把槽位直接指到 msedge.exe 之类）：只保护不杀
    if ($tid -eq 'msedge' -or $tid -eq 'chrome' -or $tid -eq 'firefox' -or $tid -eq 'brave') {
        return ([PSCustomObject]@{ Action = 'None'; Reason = 'shared-browser-protected'; KillFirst = $false })
    }
    if ($tid -eq 'antigravity' -and $ProxyGateInFlight) { return ([PSCustomObject]@{ Action = 'None'; Reason = 'gate-in-flight'; KillFirst = $false }) }
    if ($BootAgeMs -lt $WakeAfterMs) { return ([PSCustomObject]@{ Action = 'None'; Reason = 'too-early'; KillFirst = $false }) }
    if ($AllowGhostProcessCleanup) { return ([PSCustomObject]@{ Action = 'Wake'; Reason = 'no-visible-window'; KillFirst = $true }) }
    return ([PSCustomObject]@{ Action = 'Wake'; Reason = 'no-visible-window'; KillFirst = $false })
}

function New-ToolLaunchStep {
    <# 按工具配置构造一条可交给 Start-PlannedProcess 的启动步骤（用于护航期补拉/唤醒；外部启动器槽位绝不绕回原生 ExePath）。 #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)][string]$ToolId,
        [AllowNull()][array]$Windows = @(),
        [AllowNull()][string[]]$RunningProcessNames = $null,
        [AllowNull()][hashtable]$ExternalLaunchStates = $null,
        [AllowNull()][scriptblock]$LauncherExistsResolver = $null,
        [AllowNull()][scriptblock]$StartOnOpenResolver = $null
    )
    if ($null -eq $Config -or -not $Config.Tools.PSObject.Properties[$ToolId]) { return $null }
    $tool = $Config.Tools.$ToolId
    if (Test-ToolUsesExternalLauncher -Tool $tool) {
        $procsUse = @(if ($null -ne $RunningProcessNames) { $RunningProcessNames } else { @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique) })
        $extPlan = @(Get-LaunchPlan -Config $Config -Windows $Windows -RunningProcessNames $procsUse -ExternalLaunchStates $ExternalLaunchStates -LauncherExistsResolver $LauncherExistsResolver -StartOnOpenResolver $StartOnOpenResolver)
        $extStep = @($extPlan | Where-Object { [string]$_.ToolId -eq $ToolId }) | Select-Object -First 1
        return $extStep
    }
    $exe = if ($tool.PSObject.Properties['ExePath']) { [string]$tool.ExePath } else { '' }
    if ([string]::IsNullOrWhiteSpace($exe)) { return $null }
    $arguments = if ($tool.PSObject.Properties['Arguments']) { [string]$tool.Arguments } else { '' }
    # WebApp 槽位必须带专属 --app/--user-data-dir：补拉/唤醒与计划启动保持同一套参数解析
    if (Test-SlotIsWebApp -Tool $tool -ToolId $ToolId) {
        $arguments = Resolve-ToolLaunchArguments -Config $Config -ToolId $ToolId -BaseArguments $arguments
    }
    $workDir = if ($tool.PSObject.Properties['WorkingDirectory']) { [string]$tool.WorkingDirectory } else { '' }
    $viaShortcut = if ($tool.PSObject.Properties['LaunchViaShortcut']) { [bool]$tool.LaunchViaShortcut } else { $false }
    return [PSCustomObject]@{
        ToolId           = $ToolId
        Action           = 'Launch'
        FilePath         = $exe
        Arguments        = $arguments
        WorkingDirectory = $workDir
        LaunchViaShortcut = $viaShortcut
        Reason           = 'startup-auto-kick'
        MatchedWindow    = $null
    }
}

function Start-PlannedProcess {
    param(
        [Parameter(Mandatory = $true)] $PlanStep,
        [string]$LogPath = '',
        [AllowNull()][scriptblock]$ActivateManagerAction = $null
    )
    $actName = if ($PlanStep.PSObject.Properties['Action']) { [string]$PlanStep.Action } else { 'Launch' }
    if ($actName -in @('ReuseOnly', 'WaitInFlight', 'VerifyEnhanced', 'NativeConflict', 'ExternalLauncherFailed', 'LaunchTimedOut', 'AwaitUserChoice')) {
        return
    }
    if ($actName -eq 'ActivateExistingManager') {
        if (-not (Invoke-ActivateExistingCodexPlusManager -LogPath $LogPath -ActivateAction $ActivateManagerAction)) {
            $PlanStep.Reason = '无法唤起 Codex++。请从系统托盘打开管理器并点击启动 Codex。'
        }
        return
    }
    # 开箱兜底：配置的绝对路径在本机不存在时静默跳过（不弹框、不抛异常），
    # 由顶栏状态栏引导用户去「⚙ → 槽位软件配置」替换成自己电脑上的程序。
    $targetPath = Resolve-ExpandedEnvPath -Path ([string]$PlanStep.FilePath)
    if ([string]::IsNullOrWhiteSpace($targetPath)) { return }
    if ([System.IO.Path]::IsPathRooted($targetPath) -and -not (Test-Path -LiteralPath $targetPath)) {
        if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
            try { [System.IO.File]::AppendAllText($LogPath, ((Get-Date).ToString('o') + " [Launch] skip missing path: " + $targetPath + [Environment]::NewLine), (New-Object System.Text.UTF8Encoding($false))) } catch { }
        }
        return
    }
    # 快捷方式启动模式：等价双击，能绕过秒退状态并携带配置参数（外部启动器绝不走临时 .lnk）
    $viaShortcut = $false
    if ($actName -ne 'LaunchViaExternalLauncher' -and $PlanStep.PSObject.Properties['LaunchViaShortcut']) { $viaShortcut = [bool]$PlanStep.LaunchViaShortcut }
    if ($viaShortcut -and -not [string]::IsNullOrWhiteSpace($targetPath)) {
        $wdS = ''
        if ($PlanStep.PSObject.Properties['WorkingDirectory']) { $wdS = Resolve-ExpandedEnvPath -Path ([string]$PlanStep.WorkingDirectory) }
        $okLaunch = Invoke-ToolShellLaunch -ToolId ([string]$PlanStep.ToolId) -TargetPath $targetPath -Arguments ([string]$PlanStep.Arguments) -WorkingDirectory $wdS -LogPath $LogPath
        if ($okLaunch) { return }
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $targetPath
    $psi.Arguments = if ($PlanStep.PSObject.Properties['Arguments']) { [string]$PlanStep.Arguments } else { '' }
    # 工作目录：优先取计划步骤里的 WorkingDirectory；缺省回退 exe 所在目录。
    # 实测：WorkBuddy 缺少正确的工作目录（cwd）会直接退出、不建窗。
    $workDir = ''
    if ($PlanStep.PSObject.Properties['WorkingDirectory']) { $workDir = Resolve-ExpandedEnvPath -Path ([string]$PlanStep.WorkingDirectory) }
    if ([string]::IsNullOrWhiteSpace($workDir) -and -not [string]::IsNullOrWhiteSpace($targetPath)) {
        try {
            if ([System.IO.Path]::IsPathRooted($targetPath)) {
                $workDir = [System.IO.Path]::GetDirectoryName($targetPath)
            }
        } catch { $workDir = '' }
    }
    if (-not [string]::IsNullOrWhiteSpace($workDir) -and (Test-Path -LiteralPath $workDir)) {
        $psi.WorkingDirectory = $workDir
    }
    $psi.UseShellExecute = $true
    if ($actName -eq 'LaunchViaProxyGate') {
        $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
    } else {
        $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Normal
    }
    $p = [System.Diagnostics.Process]::Start($psi)
    if ($null -ne $p) { $p.Dispose() }
}

function Wait-ToolWindowsReady {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)] [string[]]$TargetToolIds,
        [int]$TimeoutMs = 8000
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $prevSig = @{}
    $stableTicks = 0
    $windows = @([Workbench.Native.Win32Api]::EnumVisibleWindows())

    while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
        Start-Sleep -Milliseconds 350
        $windows = @([Workbench.Native.Win32Api]::EnumVisibleWindows())
        $allReady = $true
        $curSig = @{}

        foreach ($tid in $TargetToolIds) {
            $matched = Select-ToolWindow -ToolId $tid -ToolConfig $Config.Tools.$tid -Windows $windows
            if ($null -eq $matched) {
                $allReady = $false
                break
            }
            $r = $matched.DwmFrameRect
            $w = [int]$r.Right - [int]$r.Left
            $h = [int]$r.Bottom - [int]$r.Top
            if ($w -lt 400 -or $h -lt 300) {
                $allReady = $false
                break
            }
            $curSig[$tid] = "$($matched.Hwnd):${w}x${h}"
        }

        if ($allReady) {
            $sameAsPrev = ($prevSig.Count -eq $TargetToolIds.Count)
            if ($sameAsPrev) {
                foreach ($tid in $TargetToolIds) {
                    if ($prevSig[$tid] -ne $curSig[$tid]) { $sameAsPrev = $false; break }
                }
            }
            if ($sameAsPrev) {
                $stableTicks++
                if ($stableTicks -ge 1) { break }
            } else {
                $stableTicks = 0
            }
            $prevSig = $curSig
        } else {
            $stableTicks = 0
            $prevSig = @{}
        }
    }
    return $windows
}

function Test-ProcessOlderThan {
    <#
      进程是否已运行至少 N 秒（用于避免把「刚启动、窗口还没建出来」的 Electron 客户端误判为幽灵进程杀掉）
      无法读取启动时间时返回 $false（保守：不清理）。
    #>
    param(
        [int]$ProcessId = 0,
        [int]$Seconds = 20
    )
    if ($ProcessId -le 0) { return $true }
    try {
        $proc = Get-Process -Id $ProcessId -ErrorAction Stop
        $start = $proc.StartTime
        $age = ((Get-Date) - $start).TotalSeconds
        return ($age -ge [Math]::Max(0, $Seconds))
    } catch {
        return $false
    }
}

function Resolve-SlotHealth {
    <#
      槽位健康度的唯一真相源（顶栏胶囊与舞台底板都必须只读它的结果）：
        1) 已绑定 hwnd 但不健康（隐藏/最小化/Cloaked/无响应/尺寸过小/误绑后台辅助窗）→ 立即判离线并清空绑定
        2) 离线槽位 + -AllowClaim → 用 Select-ToolWindow 扫描当前窗口快照，认领新出现的真实健康主窗口
        3) 当前布局模式下应隐藏的槽位（Split1x2 的 2/3、Focus1Plus2 的 3）只校验、不认领
      返回 Updated / Offline / Hwnds / ChangedSlots / ClaimedSlots / DroppedSlots
    #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [AllowNull()][array]$Windows = @(),
        [AllowNull()][array]$SlotOffline = @(),
        [AllowNull()][array]$SlotHwnds = @(),
        [int]$ZoomedSlot = -1,
        [switch]$AllowClaim,
        [AllowNull()][int[]]$ClaimBlockedSlots = @()
    )

    $order = @(Get-ActiveSlotOrder -Config $Config)
    $wins = @(if ($null -ne $Windows) { $Windows } else { @() })
    $slotTotal = [Math]::Max(4, $order.Count)
    $off = @()
    $hw = @()
    for ($si0 = 0; $si0 -lt $slotTotal; $si0++) {
        $off += $false
        $hw += [IntPtr]::Zero
    }
    $offlineArr = @(if ($null -ne $SlotOffline) { $SlotOffline } else { @() })
    $hwndsArr = @(if ($null -ne $SlotHwnds) { $SlotHwnds } else { @() })
    for ($i = 0; $i -lt $slotTotal; $i++) {
        if ($i -lt $offlineArr.Count) { $off[$i] = [bool]$offlineArr[$i] }
        if ($i -lt $hwndsArr.Count) { $hw[$i] = [IntPtr]$hwndsArr[$i] }
    }

    $blockedArr = @(if ($null -ne $ClaimBlockedSlots) { $ClaimBlockedSlots } else { @() })
    $changed = @()
    $claimed = @()
    $dropped = @()
    $limit = $order.Count

    for ($i = 0; $i -lt $limit; $i++) {
        $tid = [string]$order[$i]
        if (-not $Config.Tools.PSObject.Properties[$tid]) { continue }
        $tool = $Config.Tools.$tid
        # 隐藏位统一走 Test-SlotModeHidden（补齐 Triple1Plus2 / Triple1x3 的第 4 槽隐藏语义）
        $isModeHiddenSlot = [bool](Test-SlotModeHidden -Mode ([string]$Config.Mode) -SlotIndex $i)
        $isBlocked = ($blockedArr -contains $i)
        $h = ConvertTo-SafeWindowHandle -Value $hw[$i]

        if ($h -ne [IntPtr]::Zero) {
            $healthy = $false
            try {
                if ($isModeHiddenSlot) {
                    $healthy = [Workbench.Native.Win32Api]::IsWindowVisibleAndUncloaked($h)
                } else {
                    $healthy = [Workbench.Native.Win32Api]::IsWindowHealthyPresent($h)
                }
            } catch {
                $healthy = $false
            }
            if ($healthy) {
                if ([bool]$off[$i]) {
                    $off[$i] = $false
                    $changed += $i
                }
                continue
            }
            # 绑定已失效：立即离线（顶栏与底板同步），随后尝试重新认领真正的可见主窗口
            $hw[$i] = [IntPtr]::Zero
            if (-not [bool]$off[$i]) {
                $off[$i] = $true
                $dropped += $i
            }
            if ($changed -notcontains $i) { $changed += $i }
        }

        if (-not $AllowClaim) { continue }
        if ($isBlocked) { continue }
        if ($isModeHiddenSlot) { continue }

        $found = $null
        try { $found = Select-ToolWindow -ToolId $tid -ToolConfig $tool -Windows $wins } catch { $found = $null }
        if ($null -eq $found -or $null -eq $found.Hwnd) { continue }
        $fh = [IntPtr]$found.Hwnd
        if ($fh -eq [IntPtr]::Zero) { continue }
        $fhHealthy = $false
        try { $fhHealthy = [Workbench.Native.Win32Api]::IsWindowHealthyPresent($fh) } catch { $fhHealthy = $false }
        if (-not $fhHealthy) { continue }

        $hw[$i] = $fh
        $off[$i] = $false
        if ($changed -notcontains $i) { $changed += $i }
        $claimed += $i
    }

    return [PSCustomObject]@{
        Updated      = ($changed.Count -gt 0)
        Offline      = @($off)
        Hwnds        = @($hw)
        ChangedSlots = @($changed)
        ClaimedSlots = @($claimed)
        DroppedSlots = @($dropped)
    }
}

function Sync-SlotPresenceFromWindows {
    <#
      兼容包装：presence watch 只关心「离线→在线」的增量，真相源统一由 Resolve-SlotHealth 计算。
    #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [AllowNull()][array]$Windows = @(),
        [AllowNull()][array]$SlotOffline = @(),
        [AllowNull()][array]$SlotHwnds = @(),
        [int]$ZoomedSlot = -1
    )

    $snap = Resolve-SlotHealth -Config $Config -Windows $Windows -SlotOffline $SlotOffline -SlotHwnds $SlotHwnds -ZoomedSlot $ZoomedSlot -AllowClaim
    return [PSCustomObject]@{
        Updated      = [bool]$snap.Updated
        Offline      = @($snap.Offline)
        Hwnds        = @($snap.Hwnds)
        ChangedSlots = @($snap.ChangedSlots)
    }
}

function Resolve-SplitHiddenTargetSide {
    <#
      5:5 模式下把「藏」槽位换入哪一侧：
        - 当前焦点/选中在右侧槽位 1 -> 换入右侧(1)
        - 否则默认换入左侧槽位 0
    #>
    param(
        [int]$FocusSlot = -1,
        [int]$SelectedSlot = -1
    )
    if ($FocusSlot -eq 1 -or $SelectedSlot -eq 1) { return 1 }
    return 0
}

function Hide-WindowsVerified {
    <#
      可靠隐藏：ShowWindowAsync 可能被应用忽略，这里做「同步最小化 + 校验 + 重试 + 补发」，
      并返回每个句柄是否真的进入最小化，供调用方只把成功隐藏的窗口记入 ModeHiddenHwnds。
    #>
    param(
        [AllowNull()][IntPtr[]]$Hwnds = @(),
        [int]$Attempts = 3,
        [int]$WaitMs = 150,
        [string]$LogPath = ''
    )
    $results = @()
    $maxAttempts = [Math]::Max(1, $Attempts)
    foreach ($h in @($Hwnds)) {
        if ($null -eq $h -or $h -eq [IntPtr]::Zero) { continue }
        if (-not [Workbench.Native.Win32Api]::IsWindow($h)) { continue }
        $hidden = $false
        for ($i = 0; $i -lt $maxAttempts; $i++) {
            try { if ([Workbench.Native.Win32Api]::IsIconic($h)) { $hidden = $true; break } } catch { }
            try { [void][Workbench.Native.Win32Api]::ForceMinimize($h) } catch { }
            Start-Sleep -Milliseconds $WaitMs
            try { if ([Workbench.Native.Win32Api]::IsIconic($h)) { $hidden = $true; break } } catch { }
        }
        if (-not $hidden) {
            try {
                [Workbench.Native.Win32Api]::MinimizeWindows([IntPtr[]]@($h))
                Start-Sleep -Milliseconds ($WaitMs * 2)
                if ([Workbench.Native.Win32Api]::IsIconic($h)) { $hidden = $true }
            } catch { }
        }
        if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
            $msg = "{0} [Hide] hwnd={1} hidden={2}" -f (Get-Date).ToString('o'), $h, $hidden
            try { [System.IO.File]::AppendAllText($LogPath, $msg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false))) } catch { }
        }
        $results += [PSCustomObject]@{ Hwnd = $h; Hidden = $hidden }
    }
    return @($results)
}

function Restore-SlotWindowForAlign {
    <#
      护航期可见槽位落地前置：窗口若处于最小化，先 ShowWindow(SW_RESTORE) 复原并轮询确认。
      最小化窗口的 GetWindowRect 是 -32000 之类的假坐标，直接对齐会把窗口搬到屏幕外，
      因此必须先复原再算矩形。返回是否已处于「非最小化」状态。
    #>
    param(
        [Parameter(Mandatory = $true)][IntPtr]$Hwnd,
        [int]$Attempts = 6,
        [int]$WaitMs = 30
    )
    if ($Hwnd -eq [IntPtr]::Zero) { return $false }
    try { if (-not [Workbench.Native.Win32Api]::IsWindow($Hwnd)) { return $false } } catch { return $false }
    $iconic = $false
    try { $iconic = [Workbench.Native.Win32Api]::IsIconic($Hwnd) } catch { $iconic = $false }
    if (-not $iconic) { return $true }
    # 静默复原：SW_SHOWNOACTIVATE，不抢前台焦点（避免触发任务栏闪烁/标红）
    try { [Workbench.Native.Win32Api]::RestoreWindowsNoActivate([IntPtr[]]@($Hwnd)) } catch { }
    $maxAttempts = [Math]::Max(1, $Attempts)
    for ($i = 0; $i -lt $maxAttempts; $i++) {
        try { if (-not [Workbench.Native.Win32Api]::IsIconic($Hwnd)) { return $true } } catch { }
        Start-Sleep -Milliseconds ([Math]::Max(10, $WaitMs))
    }
    if ([Workbench.Native.Win32Api]::IsIconic($Hwnd)) {
        # 兜底：静默复原仍失败时才用普通 SW_RESTORE
        try { [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($Hwnd)) } catch { }
    }
    try { return (-not [Workbench.Native.Win32Api]::IsIconic($Hwnd)) } catch { return $false }
}

function Set-SlotWindowAboveBackdrop {
    <#
      对齐完成后显式摆正 Z-order：该窗口必须在 StageBackdrop 之上、顶栏之下。
      BringGroupToFront 内部会把底板精确插到「最下方 AI 窗」下面；这里再用 IsWindowAbove 复核，
      未达标则重试一次。返回 @{ Raised; AboveBackdrop } 便于调用方记日志/断言。
    #>
    param(
        [Parameter(Mandatory = $true)][IntPtr]$Hwnd,
        [IntPtr]$BackdropHwnd = [IntPtr]::Zero,
        [IntPtr]$TopBarHwnd = [IntPtr]::Zero,
        [int]$Attempts = 2
    )
    $result = [PSCustomObject]@{ Hwnd = $Hwnd; Raised = $false; AboveBackdrop = $false }
    if ($Hwnd -eq [IntPtr]::Zero) { return $result }
    try { if (-not [Workbench.Native.Win32Api]::IsWindow($Hwnd)) { return $result } } catch { return $result }

    $maxAttempts = [Math]::Max(1, $Attempts)
    for ($i = 0; $i -lt $maxAttempts; $i++) {
        try {
            [Workbench.Native.Win32Api]::BringGroupToFront($TopBarHwnd, [IntPtr[]]@($Hwnd), $Hwnd, $BackdropHwnd, $false)
        } catch { }
        $result.Raised = $true
        if ($BackdropHwnd -eq [IntPtr]::Zero) { $result.AboveBackdrop = $true; break }
        try {
            if ([Workbench.Native.Win32Api]::IsWindowAbove($Hwnd, $BackdropHwnd)) { $result.AboveBackdrop = $true; break }
        } catch { }
    }
    return $result
}

function Clear-WindowFlash {
    <#
      清除任务栏闪烁残留（Windows 会把需要用户注意的窗口标红/闪烁）：
      对每个句柄走 FlashWindowEx(FLASHW_STOP)，无效句柄静默跳过，绝不抛异常。
    #>
    param(
        [AllowNull()][IntPtr[]]$Hwnds = @(),
        [string]$LogPath = ''
    )
    $cleared = 0
    foreach ($h in @($Hwnds)) {
        if ($null -eq $h -or $h -eq [IntPtr]::Zero) { continue }
        $ok = $false
        try { $ok = [bool][Workbench.Native.Win32Api]::StopWindowFlash([IntPtr]$h) } catch { $ok = $false }
        if ($ok) { $cleared++ }
    }
    if ($cleared -gt 0 -and -not [string]::IsNullOrWhiteSpace($LogPath)) {
        try {
            $msg = "{0} [Flash] cleared={1}" -f (Get-Date).ToString('o'), $cleared
            [System.IO.File]::AppendAllText($LogPath, $msg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
        } catch { }
    }
    return $cleared
}

function Invoke-SlotWindowPresent {
    <#
      通用「让窗口真正露出来」链路（护航期与普通巡检共用，绝不抢前台焦点）：
        1) 最小化 -> 静默复原（SW_SHOWNOACTIVATE，失败才回退 SW_RESTORE）；
        2) 精确对齐到当前模式的槽位矩形；
        3) 强制置于 StageBackdrop 之上、顶栏之下；
        4) 清掉任务栏闪烁残留（StopWindowFlash）。
      返回 @{ Hwnd; SlotIndex; Restored; Aligned; AboveBackdrop }
    #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)][int]$SlotIndex,
        [Parameter(Mandatory = $true)][IntPtr]$Hwnd,
        [int]$TopBarHeight = 0,
        [int]$ZoomedSlot = -1,
        [IntPtr]$TopBarHwnd = [IntPtr]::Zero,
        [IntPtr]$BackdropHwnd = [IntPtr]::Zero,
        [IntPtr[]]$ManagedHwnds = @(),
        $CustomWorkArea = $null,
        [string]$LogPath = ''
    )
    $result = [PSCustomObject]@{ Hwnd = $Hwnd; SlotIndex = $SlotIndex; Restored = $true; Aligned = $false; AboveBackdrop = $false }
    if ($Hwnd -eq [IntPtr]::Zero) { return $result }
    try { if (-not [Workbench.Native.Win32Api]::IsWindow($Hwnd)) { return $result } } catch { return $result }

    $restored = $false
    try { $restored = [bool](Restore-SlotWindowForAlign -Hwnd $Hwnd) } catch { $restored = $false }
    $result.Restored = $restored

    try {
        $align = Invoke-SingleSlotAlign -Config $Config -SlotIndex $SlotIndex -Hwnd $Hwnd -TopBarHeight $TopBarHeight -ZoomedSlot $ZoomedSlot -TopBarHwnd $TopBarHwnd -BackdropHwnd $BackdropHwnd -ManagedHwnds $ManagedHwnds -CustomWorkArea $CustomWorkArea
        $result.Aligned = ($null -ne $align)
    } catch { $result.Aligned = $false }

    $zres = $null
    try { $zres = Set-SlotWindowAboveBackdrop -Hwnd $Hwnd -BackdropHwnd $BackdropHwnd -TopBarHwnd $TopBarHwnd } catch { $zres = $null }
    if ($null -ne $zres) { $result.AboveBackdrop = [bool]$zres.AboveBackdrop }

    try { [void](Clear-WindowFlash -Hwnds @($Hwnd) -LogPath $LogPath) } catch { }
    return $result
}

function Get-ToolShortcutPath {
    <#
      查找工具的 .lnk 快捷方式：配置 ShortcutPath 优先，其次桌面/公共桌面/开始菜单。
      实测：WorkBuddy 在「进程被强杀后」会短暂进入秒退状态，直接跑 exe 不建窗；
      用 explorer.exe 打开它自己的 .lnk（等价双击）可稳定把窗口拉起来。
    #>
    param(
        [string]$ToolId = '',
        [AllowNull()]$ToolConfig = $null,
        [AllowNull()][string[]]$SearchPaths = @()
    )
    if ($null -ne $ToolConfig -and $ToolConfig.PSObject.Properties['ShortcutPath']) {
        $p = [string]$ToolConfig.ShortcutPath
        if (-not [string]::IsNullOrWhiteSpace($p) -and (Test-Path -LiteralPath $p)) { return $p }
    }
    $paths = @(if (@($SearchPaths).Count -gt 0) { $SearchPaths } else {
        @(
            (Join-Path $env:USERPROFILE 'Desktop'),
            (Join-Path $env:PUBLIC 'Desktop'),
            (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
            (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs')
        )
    })
    $nameKeys = @()
    if (-not [string]::IsNullOrWhiteSpace($ToolId)) { $nameKeys += $ToolId }
    if ($null -ne $ToolConfig -and $ToolConfig.PSObject.Properties['DisplayName']) {
        $dn = [string]$ToolConfig.DisplayName
        if (-not [string]::IsNullOrWhiteSpace($dn)) { $nameKeys += ($dn -replace '\s+', '') }
    }
    if ($nameKeys.Count -eq 0) { return '' }

    foreach ($dir in $paths) {
        if ([string]::IsNullOrWhiteSpace($dir) -or -not (Test-Path -LiteralPath $dir)) { continue }
        try {
            foreach ($lnk in @(Get-ChildItem -LiteralPath $dir -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue)) {
                $base = [System.IO.Path]::GetFileNameWithoutExtension($lnk.Name)
                foreach ($k in $nameKeys) {
                    if ($base -like ('*' + $k + '*')) { return $lnk.FullName }
                }
            }
        } catch { }
    }
    return ''
}

function Invoke-ToolShortcutLaunch {
    param(
        [AllowEmptyString()][string]$ShortcutPath = '',
        [string]$LogPath = ''
    )
    if ([string]::IsNullOrWhiteSpace($ShortcutPath) -or -not (Test-Path -LiteralPath $ShortcutPath)) { return $false }
    try {
        $p = Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $ShortcutPath + '"') -PassThru
        if ($null -ne $p) { try { $p.Dispose() } catch { } }
        if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
            $msg = "{0} [ShortcutFallback] explorer.exe `"{1}`"" -f (Get-Date).ToString('o'), $ShortcutPath
            try { [System.IO.File]::AppendAllText($LogPath, $msg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false))) } catch { }
        }
        return $true
    } catch {
        return $false
    }
}

function Test-ToolNeedsScaleRepair {
    <#
      判断某工具「配置里要求了 force-device-scale-factor，但当前主进程没带该参数」。
      这类实例会按系统缩放（本机 175%）渲染，最小尺寸被放大到 1400x1050，塞不进 2×2 单格（1270x767）。
      只做判定，不改任何进程。
    #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)] [string]$ToolId
    )
    if ($null -eq $Config -or $null -eq $Config.Tools -or -not $Config.Tools.PSObject.Properties[$ToolId]) { return $false }
    if ($ToolId -eq 'dsh') { return $false }   # 会话宿主，绝不做自动重启
    $tool = $Config.Tools.$ToolId
    if (Test-ToolUsesExternalLauncher -Tool $tool) { return $false }   # 外部启动器（如 Codex++）由启动器自身透传缩放参数，绝不绕过重开原生版
    if (-not $tool.PSObject.Properties['Arguments']) { return $false }
    $wantArgs = [string]$tool.Arguments
    if ($wantArgs -notmatch 'force-device-scale-factor') { return $false }
    $procName = ''
    if ($tool.PSObject.Properties['ProcessName']) { $procName = ([string]$tool.ProcessName).Trim() }
    if ([string]::IsNullOrWhiteSpace($procName)) { return $false }
    $rows = @(Get-CimInstance Win32_Process -Filter ("Name='" + $procName + ".exe'") -ErrorAction SilentlyContinue)
    $main = $rows | Where-Object { $null -ne $_ -and -not [string]::IsNullOrWhiteSpace([string]$_.CommandLine) -and ([string]$_.CommandLine -notmatch '--type=') } | Select-Object -First 1
    if ($null -eq $main) { return $false }
    return ([string]$main.CommandLine -notmatch 'force-device-scale-factor')
}

function Invoke-ToolScaleRepair {
    <#
      按配置 Arguments（含 --force-device-scale-factor）重开单个独立客户端，让其最小尺寸回到可塞进格子的范围。
      仅用于独立客户端（dsh 被 Test-ToolNeedsScaleRepair 排除；共享浏览器不会被本函数调用）。
    #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)] [string]$ToolId,
        [int]$WaitMs = 9000,
        [string]$LogPath = ''
    )
    if ($null -eq $Config -or $null -eq $Config.Tools -or -not $Config.Tools.PSObject.Properties[$ToolId]) { return $false }
    $tool = $Config.Tools.$ToolId
    if (Test-ToolUsesExternalLauncher -Tool $tool) { return $false }
    $exe = [string]$tool.ExePath
    $procName = [string]$tool.ProcessName
    if ([string]::IsNullOrWhiteSpace($exe) -or [string]::IsNullOrWhiteSpace($procName)) { return $false }
    if (-not (Test-Path -LiteralPath $exe)) { return $false }
    # 检测阶段同样只处理「允许强杀」的独立客户端，WebApp / 共享浏览器一律跳过
    if (-not (Test-CanForceCloseTool -ToolId $ToolId -ToolConfig $tool)) { return $false }
    $hasWildcard = $false
    try { $hasWildcard = [System.Management.Automation.WildcardPattern]::ContainsWildcardCharacters($procName) } catch { $hasWildcard = $false }
    if ($hasWildcard) { return $false }

    # 与退出/关闭路径同一道防线：WebApp 与共享浏览器绝不允许按进程名强杀
    if (-not (Test-CanForceCloseTool -ToolId $ToolId -ToolConfig $tool)) { return $false }

    $targetExe = $exe.ToLowerInvariant()
    foreach ($p in @(Get-ProcessByExactName -Name $procName)) {
        try {
            if ([int]$p.Id -eq $PID) { continue }
            $pp = ''
            try { $pp = ([string]$p.Path).Trim().ToLowerInvariant() } catch { }
            # Fail-Closed：拿不到真实路径就不动这个进程
            if ([string]::IsNullOrWhiteSpace($pp) -or $pp -ne $targetExe) { continue }
            if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
                $msg = "{0} [ScaleRepair] kill tool={1} pid={2}" -f (Get-Date).ToString('o'), $ToolId, $p.Id
                try { [System.IO.File]::AppendAllText($LogPath, $msg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false))) } catch { }
            }
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        } catch { }
    }
    Start-Sleep -Milliseconds 450

    # 走统一参数拼装：Gemini 隔离开启时这里也会带上 --user-data-dir
    $repairArgs = Resolve-ToolLaunchArguments -Config $Config -ToolId $ToolId -BaseArguments ([string]$tool.Arguments)
    $step = [PSCustomObject]@{ ToolId = $ToolId; Action = 'Launch'; FilePath = $exe; Arguments = $repairArgs }
    try { Start-PlannedProcess -PlanStep $step } catch { return $false }

    $wins = Wait-ToolWindowsReady -Config $Config -TargetToolIds @($ToolId) -TimeoutMs $WaitMs
    $found = Select-ToolWindow -ToolId $ToolId -ToolConfig $tool -Windows $wins
    if ($null -eq $found) { return $false }
    return [Workbench.Native.Win32Api]::IsWindowHealthyPresent([IntPtr]$found.Hwnd)
}

function Invoke-WorkbenchAlign {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [switch]$LaunchMissing,
        [int]$WaitWindowTimeoutMs = 8000,
        [int]$TopBarHeight = 0,
        $CustomWindows = $null,
        $CustomWorkArea = $null,
        [AllowNull()][hashtable]$PreferredToolHwnds = $null,
        [AllowNull()][scriptblock]$Log = $null,
        [AllowNull()][hashtable]$ExternalLaunchStates = $null
    )

    Initialize-Win32Native
    $metrics = [Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()
    $workArea = if ($null -ne $CustomWorkArea) { $CustomWorkArea } else { $metrics.WorkArea }

    $windows = if ($null -ne $CustomWindows) {
        @($CustomWindows)
    } else {
        @([Workbench.Native.Win32Api]::EnumVisibleWindows())
    }
    $runningProcs = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)

    $launchEvents = @()
    if ($LaunchMissing -and $null -eq $CustomWindows) {
        # 已有 ProxyGate 在跑（网络探测/正在拉起）时绝不再发第二次，避免 "already running" 弹窗
        $pgInFlight = $false
        try { $pgInFlight = [bool](Test-ProxyGateInFlight -Config $Config) } catch { $pgInFlight = $false }
        $plan = Get-LaunchPlan -Config $Config -Windows $windows -RunningProcessNames $runningProcs -ProxyGateInFlight $pgInFlight -ExternalLaunchStates $ExternalLaunchStates
        $launchedIds = @()
        foreach ($step in $plan) {
            $stepAct = [string]$step.Action
            if ($stepAct -eq 'Launch' -or $stepAct -eq 'LaunchViaProxyGate' -or $stepAct -eq 'LaunchViaExternalLauncher' -or $stepAct -eq 'ActivateExistingManager' -or $stepAct -eq 'LaunchNativeFallback') {
                if (($stepAct -eq 'Launch' -or $stepAct -eq 'LaunchViaExternalLauncher' -or $stepAct -eq 'LaunchNativeFallback') -and -not (Test-Path -LiteralPath (Resolve-ExpandedEnvPath -Path ([string]$step.FilePath)))) {
                    $launchEvents += [PSCustomObject]@{ ToolId = $step.ToolId; Action = 'LaunchFailed'; Detail = "Executable not found: $($step.FilePath)" }
                    continue
                }
                try {
                    Start-PlannedProcess -PlanStep $step
                    if ($stepAct -eq 'LaunchViaExternalLauncher' -or $stepAct -eq 'ActivateExistingManager') {
                        if ($null -ne $ExternalLaunchStates) {
                            $tmoExt = Get-ToolLauncherTimeoutMs -ToolConfig $Config.Tools.($step.ToolId)
                            $ExternalLaunchStates[[string]$step.ToolId] = New-ExternalLauncherTrackState `
                                -ToolId ([string]$step.ToolId) `
                                -LauncherPath ([string]$step.LauncherPath) `
                                -TimeoutMs $tmoExt `
                                -InFlight $true `
                                -ManagerExisted ([bool]$step.ManagerRunning) `
                                -TargetExisted ([bool]$step.TargetWindowExists) `
                                -StatusCode ([string]$step.StatusCode) `
                                -Reason ([string]$step.Reason) `
                                -Action $stepAct `
                                -NeedsUserChoice ([bool]$step.NeedsUserChoice) `
                                -NeedsManualStart ([bool]$step.NeedsManualStartFromManager)
                        }
                        [void](Write-ExternalLauncherLog -Log $Log -ToolId ([string]$step.ToolId) -LaunchMode 'ExternalLauncher' -LauncherPath ([string]$step.LauncherPath) -ManagerRunning ([bool]$step.ManagerRunning) -TargetWindowExists ([bool]$step.TargetWindowExists) -Status ([string]$step.StatusCode) -Reason ([string]$step.Reason))
                    } else {
                        $launchedIds += $step.ToolId
                    }
                    $launchEvents += [PSCustomObject]@{ ToolId = $step.ToolId; Action = $stepAct; Detail = $step.Reason }
                } catch {
                    $launchEvents += [PSCustomObject]@{ ToolId = $step.ToolId; Action = 'LaunchFailed'; Detail = $_.Exception.Message }
                }
            } elseif ($stepAct -in @('ExternalLauncherFailed', 'NativeConflict', 'LaunchTimedOut', 'WaitInFlight', 'VerifyEnhanced')) {
                if ($null -ne $ExternalLaunchStates -and $stepAct -in @('ExternalLauncherFailed', 'NativeConflict', 'LaunchTimedOut')) {
                    $ExternalLaunchStates[[string]$step.ToolId] = New-ExternalLauncherTrackState `
                        -ToolId ([string]$step.ToolId) `
                        -LauncherPath ([string]$step.LauncherPath) `
                        -InFlight $false `
                        -TimedOut ($stepAct -eq 'LaunchTimedOut') `
                        -ManagerExisted ([bool]$step.ManagerRunning) `
                        -TargetExisted ([bool]$step.TargetWindowExists) `
                        -EnhancedConnected $step.CodexConnected `
                        -StatusCode ([string]$step.StatusCode) `
                        -Reason ([string]$step.Reason) `
                        -Action $stepAct `
                        -NeedsUserChoice ([bool]$step.NeedsUserChoice) `
                        -IsTargetBusy ([bool]$step.IsTargetBusy)
                }
                [void](Write-ExternalLauncherLog -Log $Log -ToolId ([string]$step.ToolId) -LaunchMode 'ExternalLauncher' -LauncherPath ([string]$step.LauncherPath) -ManagerRunning ([bool]$step.ManagerRunning) -TargetWindowExists ([bool]$step.TargetWindowExists) -CodexConnected $step.CodexConnected -Status ([string]$step.StatusCode) -Reason ([string]$step.Reason))
                $launchEvents += [PSCustomObject]@{ ToolId = $step.ToolId; Action = $stepAct; Detail = $step.Reason }
            } else {
                $launchEvents += [PSCustomObject]@{ ToolId = $step.ToolId; Action = 'ReuseOnly'; Detail = $step.Reason }
            }
        }

        if ($launchedIds.Count -gt 0) {
            $windows = Wait-ToolWindowsReady -Config $Config -TargetToolIds $launchedIds -TimeoutMs $WaitWindowTimeoutMs
        }
    }

    $topBarRect = if ($TopBarHeight -gt 0) { Get-MasterTopBarRect -WorkArea $workArea -BarHeight $TopBarHeight } else { $null }
    $paneTopBound = [int]$workArea.Top + [Math]::Max(0, $TopBarHeight)
    $paneBottomBound = [int]$workArea.Bottom

    $gridSplitX = if ($Config.PSObject.Properties['GridSplitX']) { [double]$Config.GridSplitX } else { 0.50 }
    $gridSplitY = if ($Config.PSObject.Properties['GridSplitY']) { [double]$Config.GridSplitY } else { 0.50 }
    $paneGapPx = if ($Config.PSObject.Properties['PaneGapPx']) { [Math]::Max(0, [int]$Config.PaneGapPx) } else { 0 }
    $stagePaddingPx = if ($Config.PSObject.Properties['StagePaddingPx']) { [Math]::Max(0, [int]$Config.StagePaddingPx) } else { 0 }

    $slotOrder = @(Get-ActiveSlotOrder -Config $Config)
    $layoutRects = @(Get-WorkbenchLayoutRects -WorkArea $workArea -Mode $Config.Mode -PrimaryRatio ([double]$Config.PrimaryRatio) -GridSplitX $gridSplitX -GridSplitY $gridSplitY -TopBarHeight $TopBarHeight -PaneGapPx $paneGapPx -StagePaddingPx $stagePaddingPx -TotalSlots ([Math]::Max(4, $slotOrder.Count)))
    $results = @()
    $managedHwnds = @()
    $hiddenHwnds = @()
    $minSizes = @()
    $anyClamped = $false
    $slotCount = [Math]::Min($layoutRects.Count, $slotOrder.Count)

    for ($i = 0; $i -lt $slotCount; $i++) {
        $toolId = $slotOrder[$i]
        $toolCfg = $Config.Tools.$toolId
        $rect = $layoutRects[$i]
        $prefHwnd = [IntPtr]::Zero
        if ($null -ne $PreferredToolHwnds -and $PreferredToolHwnds.ContainsKey($toolId)) {
            $prefHwnd = ConvertTo-SafeWindowHandle -Value $PreferredToolHwnds[$toolId]
        }
        $win = Select-ToolWindow -ToolId $toolId -ToolConfig $toolCfg -Windows $windows -PreferredHwnd $prefHwnd

        if ($rect.PSObject.Properties['IsHidden'] -and [bool]$rect.IsHidden) {
            $minSizes += [PSCustomObject]@{ MinWidth = 0; MinHeight = 0 }
            $hidHwnd = if ($null -ne $win) { [IntPtr]$win.Hwnd } else { [IntPtr]::Zero }
            $hiddenOk = $false
            if ($hidHwnd -ne [IntPtr]::Zero) {
                # 可靠隐藏：首次最小化后仍可见则重试补发，绝不留下「标着 ·藏 却浮在桌面」的窗口
                $hideRes = @(Hide-WindowsVerified -Hwnds @($hidHwnd))
                $hiddenOk = (@($hideRes | Where-Object { $_.Hidden }).Count -gt 0)
                if ($hiddenOk) {
                    $hiddenHwnds += $hidHwnd
                }
            }
            $results += [PSCustomObject]@{
                SlotIndex       = $i
                SlotLabel       = $rect.SlotLabel
                ToolId          = $toolId
                DisplayName     = $toolCfg.DisplayName
                Status          = if ($hidHwnd -eq [IntPtr]::Zero) { 'HiddenInMode' } elseif ($hiddenOk) { 'HiddenInMode' } else { 'HideFailed' }
                Hwnd            = $hidHwnd
                Title           = if ($null -ne $win) { $win.Title } else { '' }
                TargetRect      = $rect
                ActualDwm       = $null
                HitMinSizeClamp = $false
                MinSize         = '0x0'
                Oversize        = $false
                Message         = if ($hidHwnd -eq [IntPtr]::Zero) { '当前布局模式自动收起' } elseif ($hiddenOk) { '当前布局模式自动收起（已最小化）' } else { '最小化失败：窗口仍可见（请点归位重试）' }
            }
            continue
        }

        if ($null -eq $win) {
            $minSizes += [PSCustomObject]@{ MinWidth = 0; MinHeight = 0 }
            $results += [PSCustomObject]@{
                SlotIndex       = $i
                SlotLabel       = $rect.SlotLabel
                ToolId          = $toolId
                DisplayName     = $toolCfg.DisplayName
                Status          = 'MissingWindow'
                Hwnd            = [IntPtr]::Zero
                Title           = ''
                TargetRect      = $rect
                ActualDwm       = $null
                HitMinSizeClamp = $false
                MinSize         = '0x0'
                Oversize        = $false
                Message         = '未找到可见主窗口（可能未启动或位于其他桌面/最小化至托盘）'
            }
            continue
        }

        $managedHwnds += [IntPtr]$win.Hwnd
        $move = [Workbench.Native.Win32Api]::MoveWindowExact($win.Hwnd, $rect.Left, $rect.Top, $rect.Right, $rect.Bottom, $paneTopBound, $paneBottomBound)
        $actW = [int]($move.ActualDwmFrame.Right - $move.ActualDwmFrame.Left)
        $actH = [int]($move.ActualDwmFrame.Bottom - $move.ActualDwmFrame.Top)
        $overW = $actW - [int]$rect.Width
        $overH = $actH - [int]$rect.Height
        $isOversize = ($overW -gt 2 -or $overH -gt 2)
        $minW = if ($actW -gt ($rect.Width + 4)) { $actW } else { [Math]::Min($actW, 360) }
        $minH = if ($actH -gt ($rect.Height + 4)) { $actH } else { [Math]::Min($actH, 260) }
        $minSizes += [PSCustomObject]@{ MinWidth = $minW; MinHeight = $minH }
        if ($move.HitMinSizeClamp) { $anyClamped = $true }

        $results += [PSCustomObject]@{
            SlotIndex       = $i
            SlotLabel       = $rect.SlotLabel
            ToolId          = $toolId
            DisplayName     = $toolCfg.DisplayName
            Status          = if ($move.Success) { 'Aligned' } else { 'MoveFailed' }
            Hwnd            = $win.Hwnd
            Title           = $win.Title
            TargetRect      = $rect
            ActualDwm       = $move.ActualDwmFrame
            HitMinSizeClamp = [bool]$move.HitMinSizeClamp
            MinSize         = ('{0}x{1}' -f $actW, $actH)
            Oversize        = $isOversize
            Message         = $move.Message
        }
    }

    $feasibleZeroOverlap = $true
    $conflictMessage = ''
    if ($anyClamped) {
        $resolved = Resolve-ZeroOverlapLayoutRects -WorkArea $workArea -Mode $Config.Mode -PrimaryRatio ([double]$Config.PrimaryRatio) -GridSplitX $gridSplitX -GridSplitY $gridSplitY -TopBarHeight $TopBarHeight -MinSizes $minSizes -PaneGapPx $paneGapPx -StagePaddingPx $stagePaddingPx
        $feasibleZeroOverlap = [bool]$resolved.FeasibleZeroOverlap
        $conflictMessage = [string]$resolved.ConflictMessage
        $resolvedRects = @(if ($null -ne $resolved -and $null -ne $resolved.Rects) { $resolved.Rects })
        $recheckLimit = [Math]::Min($results.Count, $resolvedRects.Count)

        # 这三种布局由 Resolve-ZeroOverlapLayoutRects 一次到位（含 Grid2x2 严格对称、
        # Triple1Plus2/Triple1x3 三格分区），二次搬窗只会带来抖动与闪烁。
        $alignModeNorm = $null
        try { $alignModeNorm = Get-LayoutModeCanonical -Mode ([string]$Config.Mode) } catch { $alignModeNorm = [string]$Config.Mode }
        if ($alignModeNorm -notin @('Grid2x2', 'Triple1Plus2', 'Triple1x3')) {
            for ($i = 0; $i -lt $recheckLimit; $i++) {
                $slotRes = $results[$i]
                if ($slotRes.Status -ne 'Aligned') { continue }
                $newRect = $resolvedRects[$i]
                $move2 = [Workbench.Native.Win32Api]::MoveWindowExact($slotRes.Hwnd, $newRect.Left, $newRect.Top, $newRect.Right, $newRect.Bottom, $paneTopBound, $paneBottomBound)
                $slotRes.TargetRect = $newRect
                $slotRes.ActualDwm = $move2.ActualDwmFrame
                $slotRes.HitMinSizeClamp = [bool]$move2.HitMinSizeClamp
                $slotRes.Message = $move2.Message
            }
        }
    }

    # Flush bottom-edge gap compensation against bottom stage boundary (eliminate visible bottom bar gap)
    $bottomEdgeTarget = $paneBottomBound - $stagePaddingPx
    foreach ($slotRes in $results) {
        if ($slotRes.Status -ne 'Aligned' -or $null -eq $slotRes.ActualDwm) { continue }
        if ([int]$slotRes.TargetRect.Bottom -eq $bottomEdgeTarget) {
            $gapBottom = $bottomEdgeTarget - [int]$slotRes.ActualDwm.Bottom
            if ($gapBottom -gt 0 -and $gapBottom -le 24) {
                $slotRes.ActualDwm = [Workbench.Native.Win32Api]::NudgeBottomEdgeTo([IntPtr]$slotRes.Hwnd, $bottomEdgeTarget)
            }
        }
    }

    $orphanEvents = @()
    foreach ($slotRes in $results) {
        if ($slotRes.Status -ne 'Aligned') { continue }
        $primaryHwnd = ConvertTo-SafeWindowHandle -Value $slotRes.Hwnd
        if ($primaryHwnd -eq [IntPtr]::Zero) { continue }
        $tidOrphan = [string]$slotRes.ToolId
        if ([string]::IsNullOrWhiteSpace($tidOrphan) -or -not $Config.Tools.PSObject.Properties[$tidOrphan]) { continue }
        $orphans = @(Get-OrphanIsolatedWebAppWindows -ToolId $tidOrphan -ToolConfig $Config.Tools.$tidOrphan -Windows $windows -PrimaryHwnd $primaryHwnd)
        if ($orphans.Count -eq 0) { continue }
        $orphanHwnds = [IntPtr[]]@($orphans | ForEach-Object { [IntPtr]$_.Hwnd })
        $hideOrphans = @(Hide-WindowsVerified -Hwnds $orphanHwnds)
        $minHwnds = @($hideOrphans | Where-Object { $_.Hidden } | ForEach-Object { [string]$_.Hwnd })
        $orphanEvents += [PSCustomObject]@{
            ToolId    = $tidOrphan
            Minimized = $minHwnds.Count
            Hwnds     = @($minHwnds)
        }
        if ($null -ne $Log) {
            try { & $Log ("[OrphanWebApp] tool={0} minimized={1} hwnds={2}" -f $tidOrphan, $minHwnds.Count, ($minHwnds -join ',')) } catch { }
        }
    }

    $alignedRects = @()
    foreach ($s in $results) {
        if ($s.Status -eq 'Aligned' -and $null -ne $s.ActualDwm) {
            $alignedRects += [PSCustomObject]@{
                Left   = [int]$s.ActualDwm.Left
                Top    = [int]$s.ActualDwm.Top
                Right  = [int]$s.ActualDwm.Right
                Bottom = [int]$s.ActualDwm.Bottom
            }
        }
    }
    $overlapCheck = if ($alignedRects.Count -gt 0) {
        Test-LayoutZeroOverlap -Rects $alignedRects -WorkArea $workArea -TopBarHeight $TopBarHeight
    } else {
        [PSCustomObject]@{ ZeroOverlap = $true; MaxOverlapArea = 0; OutOfBounds = $false; Violations = @() }
    }

    $allFoundSet = New-Object 'System.Collections.Generic.HashSet[Int64]'
    $allFoundList = @()
    foreach ($fhRaw in (@($managedHwnds) + @($hiddenHwnds) + @($results | ForEach-Object { if ($null -ne $_ -and $_.PSObject.Properties['Hwnd']) { $_.Hwnd } }))) {
        $fhVal = ConvertTo-SafeWindowHandle -Value $fhRaw
        if ($fhVal -ne [IntPtr]::Zero -and $allFoundSet.Add([int64]$fhVal)) { $allFoundList += $fhVal }
    }

    $report = [PSCustomObject]@{
        Timestamp           = (Get-Date).ToString('o')
        Mode                = $Config.Mode
        PrimaryRatio        = [double]$Config.PrimaryRatio
        WorkArea            = $workArea
        TopBarRect          = $topBarRect
        DpiScale            = $metrics.Scale
        LaunchEvents        = $launchEvents
        ManagedHwnds        = $managedHwnds
        HiddenHwnds         = $hiddenHwnds
        AllFoundHwnds       = @($allFoundList)
        OrphanEvents        = $orphanEvents
        FeasibleZeroOverlap = $feasibleZeroOverlap
        ConflictMessage     = $conflictMessage
        OverlapCheck        = $overlapCheck
        Slots               = $results
    }

    if ($null -eq $CustomWindows) {
        try {
            $rootDir = Split-Path -Parent $script:SrcDir
            $logFile = Join-Path $rootDir 'align_last.log'
            $rotOn = $true; $rotMb = 2
            if ($null -ne $Config) {
                if ($Config.PSObject.Properties['EnableLogRotation']) { $rotOn = [bool]$Config.EnableLogRotation }
                if ($Config.PSObject.Properties['LogMaxSizeMB']) { $rotMb = [int]$Config.LogMaxSizeMB }
            }
            [void](Invoke-WorkbenchLogRotation -Path $logFile -MaxSizeMB $rotMb -Enabled $rotOn)
            $lines = @("=== Align $($report.Timestamp) Mode=$($report.Mode) WorkArea=($($workArea.Left),$($workArea.Top),$($workArea.Right),$($workArea.Bottom)) Scale=$($metrics.Scale) ZeroOverlap=$($overlapCheck.ZeroOverlap) MaxOverlap=$($overlapCheck.MaxOverlapArea) ===")
            if (-not [string]::IsNullOrWhiteSpace($conflictMessage)) {
                $lines += "Conflict: $conflictMessage"
            }
            foreach ($s in $results) {
                $dStr = if ($null -ne $s.ActualDwm) { "($($s.ActualDwm.Left),$($s.ActualDwm.Top),$($s.ActualDwm.Right),$($s.ActualDwm.Bottom)) [$($s.ActualDwm.Right - $s.ActualDwm.Left)x$($s.ActualDwm.Bottom - $s.ActualDwm.Top)]" } else { 'N/A' }
                $lines += "[$($s.SlotLabel)] $($s.DisplayName) | Status=$($s.Status) | Clamp=$($s.HitMinSizeClamp) | Min=$($s.MinSize) | Oversize=$($s.Oversize) | Target=($($s.TargetRect.Left),$($s.TargetRect.Top),$($s.TargetRect.Right),$($s.TargetRect.Bottom)) | Actual=$dStr | Title=$($s.Title)"
            }
            [System.IO.File]::WriteAllLines($logFile, $lines, (New-Object System.Text.UTF8Encoding($true)))
        } catch { }
    }

    return $report
}

function Restart-CompactDshAndWorkBuddy {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [int]$TopBarHeight = 0,
        [int]$WaitWindowTimeoutMs = 8000
    )

    Initialize-Win32Native

    # Strict whitelist: ONLY terminate DSH & WorkBuddy process trees. NEVER touch Antigravity or msedge!
    # 白名单只按「配置里该工具的工作目录 / 程序目录」判定，绝不硬编码本机盘符路径
    # 只按「通过 Test-CanForceCloseTool 的精确 ExePath」查杀：绝不再用整目录前缀匹配
    # （旧实现的 $allowedDirs 前缀会把同目录下的其它程序一起带走）。
    $killList = @()
    foreach ($tidW in @('dsh', 'workbuddy')) {
        if (-not $Config.Tools.PSObject.Properties[$tidW]) { continue }
        $toolW = $Config.Tools.$tidW
        if (-not (Test-CanForceCloseTool -ToolId $tidW -ToolConfig $toolW)) { continue }
        $exeW = ''
        if ($toolW.PSObject.Properties['ExePath']) { $exeW = ([string]$toolW.ExePath).Trim() }
        if ([string]::IsNullOrWhiteSpace($exeW)) { continue }
        $exeNorm = $exeW.ToLowerInvariant()
        foreach ($pW in @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)) {
            if ($null -eq $pW) { continue }
            if ([int]$pW.ProcessId -eq $PID) { continue }
            $pPath = [string]$pW.ExecutablePath
            if ([string]::IsNullOrWhiteSpace($pPath)) { continue }
            if ($pPath.Trim().ToLowerInvariant() -ne $exeNorm) { continue }
            $killList += $pW
        }
    }
    foreach ($kp in $killList) {
        if ($null -eq $kp) { continue }
        if ([int]$kp.ProcessId -eq $PID) { continue }
        $kn = [string]$kp.Name
        # 精确名比对（不用 -match 通配）：只跳过明确属于宿主/浏览器的进程
        if ($kn -ieq 'Antigravity.exe' -or $kn -ieq 'msedge.exe' -or $kn -ieq 'powershell.exe' -or $kn -ieq 'pwsh.exe') { continue }
        try { Stop-Process -Id ([int]$kp.ProcessId) -Force -ErrorAction SilentlyContinue } catch { }
    }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt 3000) {
        $rem = @(Get-ProcessByExactName -Name 'DeepSeek Harness') + @(Get-ProcessByExactName -Name 'WorkBuddy')
        if (@($rem | Where-Object { $null -ne $_ }).Count -eq 0) { break }
        Start-Sleep -Milliseconds 150
    }

    # Relaunch DSH & WorkBuddy directly via their real executables with configured scale factor (e.g. --force-device-scale-factor=1.0)
    foreach ($tid in @('dsh', 'workbuddy')) {
        $tool = $Config.Tools.$tid
        if (-not (Test-Path -LiteralPath $tool.ExePath)) { continue }
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = [string]$tool.ExePath
        $psi.Arguments = [string]$tool.Arguments
        $psi.WorkingDirectory = Split-Path -Parent ([string]$tool.ExePath)
        $psi.UseShellExecute = $true
        $proc = [System.Diagnostics.Process]::Start($psi)
        if ($null -ne $proc) { $proc.Dispose() }
    }

    [void](Wait-ToolWindowsReady -Config $Config -TargetToolIds @('dsh', 'workbuddy') -TimeoutMs $WaitWindowTimeoutMs)
    return Invoke-WorkbenchAlign -Config $Config -LaunchMissing:$false -TopBarHeight $TopBarHeight
}

function Test-CanCleanupGhostProcess {
    param(
        [Parameter(Mandatory = $true)] [string]$ToolId,
        [Parameter(Mandatory = $true)] $ToolConfig
    )
    if ($null -eq $ToolConfig) { return $false }
    # WebApp 槽位、外部启动器槽位（如 Codex++ 管理的 ChatGPT）与共享浏览器一律不做「按进程名清理幽灵」
    if (Test-SlotIsWebApp -Tool $ToolConfig -ToolId $ToolId) { return $false }
    if (Test-ToolUsesExternalLauncher -Tool $ToolConfig) { return $false }
    $procName = (Get-ToolTargetProcessName -Tool $ToolConfig).Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($procName)) { return $false }
    $blockedBrowsers = @('msedge', 'chrome', 'firefox', 'brave', 'opera', 'iexplore', 'arc', 'vivaldi', 'browser', 'antigravity', 'codex-plus-plus', 'codex-plus-plus-manager')
    if ($procName -in $blockedBrowsers) { return $false }
    if ($ToolConfig.PSObject.Properties['AllowGhostProcessCleanup']) {
        return [bool]$ToolConfig.AllowGhostProcessCleanup
    }
    return ($ToolId -in @('dsh', 'workbuddy'))
}

function Invoke-GhostProcessCleanup {
    param(
        [Parameter(Mandatory = $true)] [string]$ToolId,
        [Parameter(Mandatory = $true)] $ToolConfig,
        [string]$LogPath = '',
        [int]$MinProcessAgeSeconds = 20
    )
    if (-not (Test-CanCleanupGhostProcess -ToolId $ToolId -ToolConfig $ToolConfig)) {
        return @()
    }
    $targetProc = [string]$ToolConfig.ProcessName
    $targetExe = if ($ToolConfig.PSObject.Properties['ExePath']) { ([string]$ToolConfig.ExePath).Trim().ToLowerInvariant() } else { '' }
    # 精确名：含通配符的进程名一律取不到（否则 'ms*' 会一次逮住一堆进程）
    $procs = @(Get-ProcessByExactName -Name $targetProc)
    $cleaned = @()
    foreach ($p in $procs) {
        try {
            if ([int]$p.Id -eq $PID) { continue }
            # 刚启动（默认 20s 内）的实例窗口可能还没建出来，绝不当幽灵进程清理
            if (-not (Test-ProcessOlderThan -ProcessId ([int]$p.Id) -Seconds $MinProcessAgeSeconds)) {
                if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
                    $skipMsg = "{0} [GhostCleanupSkip] tool={1} pid={2} reason=tooYoung" -f (Get-Date).ToString('o'), $ToolId, $p.Id
                    try { [System.IO.File]::AppendAllText($LogPath, $skipMsg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false))) } catch { }
                }
                continue
            }
            $exeMatch = $true
            if (-not [string]::IsNullOrWhiteSpace($targetExe)) {
                $pPath = ''
                try { $pPath = ([string]$p.Path).Trim().ToLowerInvariant() } catch { }
                # Fail-Closed：拿不到真实路径或路径不一致，一律不当幽灵清理
                if ([string]::IsNullOrWhiteSpace($pPath) -or $pPath -ne $targetExe) {
                    $exeMatch = $false
                }
            }
            if (-not $exeMatch) { continue }
            $cleaned += [PSCustomObject]@{ ProcessName = $p.ProcessName; Id = $p.Id }
            if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
                $msg = "{0} [GhostCleanup] tool={1} proc={2} pid={3}" -f (Get-Date).ToString('o'), $ToolId, $p.ProcessName, $p.Id
                try { [System.IO.File]::AppendAllText($LogPath, $msg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false))) } catch { }
            }
            try { [void]$p.CloseMainWindow() } catch { }
        } catch { }
    }
    if ($cleaned.Count -gt 0) {
        Start-Sleep -Milliseconds 300
        foreach ($item in $cleaned) {
            try {
                $still = Get-Process -Id $item.Id -ErrorAction SilentlyContinue
                if ($null -ne $still) {
                    Stop-Process -Id $item.Id -Force -ErrorAction SilentlyContinue
                }
            } catch { }
        }
        Start-Sleep -Milliseconds 500
    }
    return $cleaned
}

function Test-GeminiIsolatedEnabled {
    <# 是否开启 Gemini 独立浏览器隔离（config.GeminiIsolatedProfile）。 #>
    param([AllowNull()] $Config = $null)
    if ($null -eq $Config) { return $false }
    try {
        if ($Config.PSObject.Properties['GeminiIsolatedProfile']) { return [bool]$Config.GeminiIsolatedProfile }
    } catch { }
    return $false
}

function Test-IsolatedProfileMarkerUsable {
    <#
      隔离目录 marker 是否可用于匹配：
        - 必须是绝对路径（否则 "edge-gemini-profile" 这类裸名字会匹配到任意命令行子串）；
        - 不能是 Edge 的默认共享目录（...\User Data 或 ...\User Data\Default），否则等于把日常浏览器一起圈进来。
    #>
    param([AllowNull()][string]$ProfileMarker = '')
    $m = ([string]$ProfileMarker).Trim()
    if ([string]::IsNullOrWhiteSpace($m)) { return $false }
    if ($m.IndexOf('"') -ge 0) { return $false }
    if ($m -match '[\x00-\x1F]') { return $false }
    $rooted = $false
    try { $rooted = [System.IO.Path]::IsPathRooted($m) } catch { $rooted = $false }
    if (-not $rooted) { return $false }
    $norm = $m.TrimEnd('\')
    if ($norm -match '(?i)\\User Data$') { return $false }
    if ($norm -match '(?i)\\User Data\\Default$') { return $false }
    return $true
}

function Get-IsolatedProfileMarkerPattern {
    <#
      生成锚定到 `--user-data-dir=` 参数边界的正则：
        必须紧跟 `--user-data-dir=`（前面是行首或空白），值可以是带引号或不带引号，
        允许一个尾随反斜杠，且后面必须是空白或行尾 —— 这样
        `...\edge-slot-workbuddy-profile` 与 `...\edge-gemini-profile` 绝不会互相命中。
    #>
    param([AllowNull()][string]$ProfileMarker = '')
    $norm = ([string]$ProfileMarker).Trim().TrimEnd('\')
    $esc = [regex]::Escape($norm)
    return ('(?i)(?:^|\s)--user-data-dir=(?:"' + $esc + '\\?"|' + $esc + '\\?)(?=\s|$)')
}
function Get-IsolatedGeminiProcessIds {
    <#
      返回「独立隔离 Gemini」的 msedge 进程 PID：
        判据 = 该进程命令行含独立目录标记（默认 edge-gemini-profile），再补上它们的子进程。
      硬红线：不含该标记的日常 msedge 永远不会出现在结果里。
      -ProcessTable 供单测注入（@(@{Pid;ParentPid;Name;CommandLine})），不碰真实进程。
    #>
    param(
        [AllowNull()] $ProcessTable = $null,
        # 默认值必须是绝对路径：隔离匹配已锚定 --user-data-dir= 参数边界并拒绝裸名字
        [string]$ProfileMarker = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'WorkbenchData\edge-gemini-profile')
    )
    # 只接受「绝对路径」且不是 Edge 默认共享目录的 marker：否则会匹配到整个浏览器
    if (-not (Test-IsolatedProfileMarkerUsable -ProfileMarker $ProfileMarker)) { return @() }
    $markerRx = [regex](Get-IsolatedProfileMarkerPattern -ProfileMarker $ProfileMarker)

    $rows = @()
    if ($null -ne $ProcessTable) {
        $rows = @($ProcessTable | Where-Object { $null -ne $_ })
    } else {
        # 真实枚举：只查 msedge 的命令行（复用 Win32Native，不引入新的内联 P/Invoke）
        $parentMap = @{}
        try {
            if ('Workbench.Native.Win32Api' -as [type]) {
                $pairs = [Workbench.Native.Win32Api]::GetProcessParentPairs()
                if ($null -ne $pairs) {
                    for ($i = 0; $i + 1 -lt $pairs.Length; $i += 2) { $parentMap[[int]$pairs[$i]] = [int]$pairs[$i + 1] }
                }
            }
        } catch { $parentMap = @{} }
        foreach ($p in @(Get-Process -Name 'msedge' -ErrorAction SilentlyContinue)) {
            if ($null -eq $p) { continue }
            $procId = 0
            try { $procId = [int]$p.Id } catch { $procId = 0 }
            if ($procId -le 0) { continue }
            $cmd = ''
            try { if ('Workbench.Native.Win32Api' -as [type]) { $cmd = [string][Workbench.Native.Win32Api]::GetProcessCommandLine($procId) } } catch { $cmd = '' }
            $ppid = 0
            if ($parentMap.ContainsKey($procId)) { $ppid = [int]$parentMap[$procId] }
            $rows += [PSCustomObject]@{ Pid = $procId; ParentPid = $ppid; Name = 'msedge'; CommandLine = $cmd }
        }
    }
    if ($rows.Count -eq 0) { return @() }

    $matched = New-Object 'System.Collections.Generic.HashSet[int]'
    foreach ($row in $rows) {
        $cmd = ''
        try { $cmd = [string]$row.CommandLine } catch { $cmd = '' }
        if ([string]::IsNullOrWhiteSpace($cmd)) { continue }
        if ($cmd -match $markerRx) {
            $rowPid = 0
            try { $rowPid = [int]$row.Pid } catch { $rowPid = 0 }
            if ($rowPid -gt 0) { [void]$matched.Add($rowPid) }
        }
    }
    if ($matched.Count -eq 0) { return @() }

    # 补子进程树：只从已命中的隔离根向下展开，日常 msedge 不可能被带进来
    $children = @{}
    foreach ($row in $rows) {
        $childPid = 0
        $parentPid = 0
        try { $childPid = [int]$row.Pid } catch { $childPid = 0 }
        try { $parentPid = [int]$row.ParentPid } catch { $parentPid = 0 }
        if ($childPid -le 0 -or $parentPid -le 0) { continue }
        if (-not $children.ContainsKey($parentPid)) { $children[$parentPid] = @() }
        $children[$parentPid] = @(@($children[$parentPid]) + $childPid)
    }
    $queue = New-Object System.Collections.Queue
    foreach ($rootPid in @($matched)) { $queue.Enqueue([int]$rootPid) }
    while ($queue.Count -gt 0) {
        $current = [int]$queue.Dequeue()
        if (-not $children.ContainsKey($current)) { continue }
        foreach ($childPid in @($children[$current])) {
            if ($matched.Add([int]$childPid)) { $queue.Enqueue([int]$childPid) }
        }
    }
    return @($matched | Sort-Object)
}

function Test-SlotIsolatedInstanceRunning {
    <#
      WebApp 槽位是否已有「专属隔离实例」在运行：
        判据 = 存在命令行包含该槽位 IsolatedProfileDir（如 edge-slot-workbuddy-profile）的 msedge 进程。
      红线：日常 Edge 与其它 WebApp 槽位（edge-gemini-profile）永远不会命中。
      -ProcessTable 供进程内单测注入，真实路径传 $null 走实时枚举。
    #>
    param(
        [AllowNull()] $Config = $null,
        [AllowNull()][string]$ToolId = '',
        [AllowNull()] $ProcessTable = $null
    )
    if ($null -eq $Config -or [string]::IsNullOrWhiteSpace($ToolId)) { return $false }
    if (-not $Config.PSObject.Properties['Tools']) { return $false }
    if (-not $Config.Tools.PSObject.Properties[$ToolId]) { return $false }
    $tool = $Config.Tools.$ToolId
    if (-not (Test-SlotIsWebApp -Tool $tool -ToolId $ToolId)) { return $false }
    $dir = Get-SlotIsolatedProfileDir -Config $Config -ToolId $ToolId
    if ([string]::IsNullOrWhiteSpace($dir)) { return $false }
    $ids = @(Get-IsolatedGeminiProcessIds -ProcessTable $ProcessTable -ProfileMarker $dir)
    return (@($ids | Where-Object { $_ -gt 0 }).Count -gt 0)
}

function Get-MissingToolIds {
    <#
      开箱兜底：返回「当前布局里已启用、但 ExePath（外部启动器槽位看 LauncherPath）为空或在本机不存在」的槽位 id。
      仅用于顶栏提示（不弹框、不中断启动）。
    #>
    param([AllowNull()] $Config = $null)
    $out = @()
    if ($null -eq $Config -or -not $Config.PSObject.Properties['Tools']) { return @() }
    try { $order = @(Get-ActiveSlotOrder -Config $Config) } catch { return @() }
    foreach ($tid in $order) {
        if (-not $Config.Tools.PSObject.Properties[$tid]) { continue }
        $tool = $Config.Tools.$tid
        if (Test-ToolUsesExternalLauncher -Tool $tool) {
            $lpRaw = if ($tool.PSObject.Properties['LauncherPath']) { [string]$tool.LauncherPath } else { '' }
            $lp = Resolve-ExpandedEnvPath -Path $lpRaw
            if ([string]::IsNullOrWhiteSpace($lp)) { $out += $tid; continue }
            if ([System.IO.Path]::IsPathRooted($lp) -and -not (Test-Path -LiteralPath $lp)) { $out += $tid }
            continue
        }
        $exe = ''
        if ($tool.PSObject.Properties['ExePath']) { $exe = Resolve-ExpandedEnvPath -Path ([string]$tool.ExePath) }
        if ([string]::IsNullOrWhiteSpace($exe)) { $out += $tid; continue }
        if (-not [System.IO.Path]::IsPathRooted($exe)) { continue }
        if (-not (Test-Path -LiteralPath $exe)) { $out += $tid }
    }
    return @($out)
}
function Get-SlotProcessRunning {
    <#
      槽位「进程存活」判定（供启动护航补拉使用）：
        - WebApp 槽位：按专属隔离实例判活，绝不因为日常 Edge / Gemini 的 msedge 常驻而误判在运行；
        - 其它槽位：按目标进程名（TargetProcessName 优先，回落 ProcessName）判活。
      -ProcessTable 供进程内单测注入。
    #>
    param(
        [AllowNull()] $Config = $null,
        [AllowNull()][string]$ToolId = '',
        [AllowNull()] $ProcessTable = $null
    )
    if ($null -eq $Config -or [string]::IsNullOrWhiteSpace($ToolId)) { return $false }
    if (-not $Config.PSObject.Properties['Tools']) { return $false }
    if (-not $Config.Tools.PSObject.Properties[$ToolId]) { return $false }
    $tool = $Config.Tools.$ToolId
    if (Test-SlotIsWebApp -Tool $tool -ToolId $ToolId) {
        return [bool](Test-SlotIsolatedInstanceRunning -Config $Config -ToolId $ToolId -ProcessTable $ProcessTable)
    }
    $procName = (Get-ToolTargetProcessName -Tool $tool).Trim()
    if ([string]::IsNullOrWhiteSpace($procName)) { return $false }
    if ($null -ne $ProcessTable) {
        foreach ($r in @($ProcessTable)) {
            if ($null -eq $r) { continue }
            $rn = if ($r.PSObject.Properties['Name']) { [string]$r.Name } elseif ($r.PSObject.Properties['ProcessName']) { [string]$r.ProcessName } else { '' }
            $rn = $rn.Trim()
            if ($rn.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $rn = $rn.Substring(0, $rn.Length - 4) }
            if ($rn -ieq $procName) { return $true }
        }
        return $false
    }
    try { return (@(Get-ProcessByExactName -Name $procName).Count -gt 0) } catch { return $false }
}

function Stop-IsolatedWebAppProcesses {
    <#
      通用 WebApp 槽位退出清理：逐个 WebApp 槽位按其专属 --user-data-dir 精确结束进程树。
      红线：只按命令行含该槽位目录匹配，永不按进程名查杀、永不碰日常 Edge。
        - 指定 -ToolId：只处理该单个槽位（单槽主动关闭），其它 WebApp 槽位与日常 Edge 100% 豁免；
        - 未指定：整组退出，遍历所有「启用 + CloseOnExit -ne $false」的 WebApp 槽位逐一清理。
    #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [string]$ToolId = '',
        [string]$LogPath = '',
        # 进程表 / 结束动作注入（仅供进程内单测；真实路径传 $null 走实时枚举 + Stop-Process）
        [AllowNull()] $ProcessTable = $null,
        [AllowNull()] [scriptblock]$KillAction = $null
    )
    $killed = 0
    $pids = @()
    $matchedPids = @()
    $singleScope = -not [string]::IsNullOrWhiteSpace($ToolId)
    if ($null -eq $Config -or -not $Config.PSObject.Properties['Tools']) {
        return [PSCustomObject]@{ Killed = 0; Pids = @(); Matched = @(); Scope = @() }
    }
    $scope = if ($singleScope) { @($ToolId.Trim()) } else { @(Get-ConfigToolIds -Config $Config) }
    $handled = @()
    foreach ($tid in $scope) {
        if (-not $Config.Tools.PSObject.Properties[$tid]) { continue }
        $tool = $Config.Tools.$tid
        if (-not (Test-SlotIsWebApp -Tool $tool -ToolId $tid)) { continue }
        if (-not $singleScope) {
            # 整组退出：停用槽位不处理；用户显式关掉「退出跟随关闭」的槽位也保留
            if ($tool.PSObject.Properties['Enabled'] -and -not [bool]$tool.Enabled) { continue }
            if ($tool.PSObject.Properties['CloseOnExit'] -and -not [bool]$tool.CloseOnExit) { continue }
        }
        $dir = Get-SlotIsolatedProfileDir -Config $Config -ToolId $tid
        if ([string]::IsNullOrWhiteSpace($dir)) { continue }
        $handled += $tid
        try {
            $res = Get-IsolatedGeminiProcessIds -ProcessTable $ProcessTable -ProfileMarker $dir
            $ids = @($res | Where-Object { $_ -gt 0 })
            if ($ids.Count -gt 0) {
                $matchedPids += $ids
                foreach ($procId in $ids) {
                    if ([int]$procId -eq $PID) { continue }
                    $ok = $false
                    if ($null -ne $KillAction) {
                        try { $ok = [bool](& $KillAction ([int]$procId) ([string]$tid)) } catch { $ok = $false }
                    } else {
                        try { Stop-Process -Id ([int]$procId) -Force -ErrorAction Stop; $ok = $true } catch { $ok = $false }
                    }
                    if ($ok) { $killed++; $pids += [int]$procId }
                }
            }
        } catch { }
    }
    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
        try { [System.IO.File]::AppendAllText($LogPath, ((Get-Date).ToString('o') + " [IsolatedWebApp] scope=$(if ($singleScope) { $ToolId.Trim() } else { 'all' }) tools=$(@($handled) -join ',') killed=$killed pids=$(@($pids) -join ',')" + [Environment]::NewLine), (New-Object System.Text.UTF8Encoding($false))) } catch { }
    }
    return [PSCustomObject]@{ Killed = $killed; Pids = @($pids); Matched = @($matchedPids); Scope = @($handled) }
}

function Stop-IsolatedGeminiProcesses {
    <#
      只结束「独立隔离 Gemini」的进程树（命令行含 edge-gemini-profile）。
      -KillAction 供单测注入，避免真的杀进程；真实路径走 Stop-Process。
    #>
    param(
        [scriptblock]$Log = $null,
        [string]$Reason = 'exit',
        [AllowNull()] $ProcessTable = $null,
        [AllowNull()] [scriptblock]$KillAction = $null,
        # 默认值必须是绝对路径：隔离匹配已锚定 --user-data-dir= 参数边界并拒绝裸名字
        [string]$ProfileMarker = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'WorkbenchData\edge-gemini-profile')
    )
    $ids = @(Get-IsolatedGeminiProcessIds -ProcessTable $ProcessTable -ProfileMarker $ProfileMarker)
    $killed = @()
    foreach ($procId in $ids) {
        if ([int]$procId -eq $PID) { continue }
        $ok = $false
        if ($null -ne $KillAction) {
            $ok = [bool](& $KillAction ([int]$procId))
        } else {
            try { Stop-Process -Id ([int]$procId) -Force -ErrorAction Stop; $ok = $true } catch { $ok = $false }
        }
        if ($ok) { $killed += [int]$procId }
    }
    if ($null -ne $Log) {
        & $Log ("[IsolatedGemini] reason={0} killed={1} pids={2}" -f $Reason, $killed.Count, (($killed -join ',')))
    }
    return @($killed)
}

function Get-NoiseWindowMatches {
    <#
      匹配「后台黑框」窗口（默认标题含 dsh-market-index 的控制台窗口）：
        - 标题包含任一噪声关键字；
        - 窗口类必须是控制台类（ConsoleWindowClass / CASCADIA_HOSTING_WINDOW_CLASS …），
          这样普通 AI 窗口即使标题撞词也不会被误隐藏。
      纯函数，便于进程内单测。
    #>
    param(
        [AllowNull()] $Windows = @(),
        [AllowNull()][string[]]$NoiseTitles = @('dsh-market-index'),
        [AllowNull()][string[]]$ConsoleClasses = @('ConsoleWindowClass', 'CASCADIA_HOSTING_WINDOW_CLASS', 'PseudoConsoleWindow')
    )
    $titles = @()
    foreach ($t in @($NoiseTitles)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$t)) { $titles += ([string]$t).Trim() }
    }
    if ($titles.Count -eq 0) { return @() }
    $classes = @()
    foreach ($c in @($ConsoleClasses)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$c)) { $classes += ([string]$c).Trim() }
    }

    $matches = @()
    foreach ($w in @($Windows)) {
        if ($null -eq $w) { continue }
        $title = [string]$w.Title
        if ([string]::IsNullOrWhiteSpace($title)) { continue }
        $cls = ''
        if ($w.PSObject.Properties['ClassName']) { $cls = [string]$w.ClassName }
        if ($classes.Count -gt 0) {
            $classOk = $false
            foreach ($c in $classes) { if ($cls -eq $c) { $classOk = $true; break } }
            if (-not $classOk) { continue }
        }
        $hitTitle = $false
        foreach ($t in $titles) {
            if ($title.IndexOf($t, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $hitTitle = $true; break }
        }
        if (-not $hitTitle) { continue }
        $matches += [PSCustomObject]@{
            Hwnd        = [IntPtr]$w.Hwnd
            Title       = $title
            Pid         = [int]$w.Pid
            ClassName   = $cls
            ProcessName = if ($w.PSObject.Properties['ProcessName']) { [string]$w.ProcessName } else { '' }
        }
    }
    return @($matches)
}

function Hide-NoiseWindows {
    <#
      隐藏命中的噪声窗口（SW_HIDE），同一 hwnd 只隐藏/记录一次（状态里记 HiddenNoiseHwnds）。
      只隐藏窗口、绝不结束进程；-HideAction 供单测注入。
    #>
    param(
        [AllowNull()] $Windows = $null,
        [AllowNull()] $Config = $null,
        [AllowNull()] $State = $null,
        [AllowNull()] [scriptblock]$HideAction = $null,
        [scriptblock]$Log = $null
    )
    $titles = @('dsh-market-index')
    if ($null -ne $Config) {
        try {
            if ($Config.PSObject.Properties['AutoHideNoiseWindowTitles'] -and $null -ne $Config.AutoHideNoiseWindowTitles) {
                $titles = @($Config.AutoHideNoiseWindowTitles)
            }
        } catch { $titles = @('dsh-market-index') }
    }

    $wins = $null
    if ($null -ne $Windows) {
        $wins = @($Windows)
    } else {
        try { $wins = @([Workbench.Native.Win32Api]::EnumVisibleWindows()) } catch { $wins = @() }
    }
    $found = @(Get-NoiseWindowMatches -Windows $wins -NoiseTitles $titles)
    if ($found.Count -eq 0) { return 0 }

    # 状态为空时用一次性本地容器，保证函数本身可用（单测/脚本直调）
    $hiddenMap = $null
    $localMap = @{}
    if ($null -ne $State -and $State -is [hashtable] -and $State.ContainsKey('HiddenNoiseHwnds')) {
        $hiddenMap = $State['HiddenNoiseHwnds']
    } elseif ($null -ne $State -and $null -ne $State.PSObject.Properties['HiddenNoiseHwnds']) {
        $hiddenMap = $State.HiddenNoiseHwnds
    }
    if ($null -eq $hiddenMap) { $hiddenMap = $localMap }

    $hidden = 0
    foreach ($m in $found) {
        $key = [string]$m.Hwnd
        if ($hiddenMap.ContainsKey($key)) { continue }
        $ok = $false
        if ($null -ne $HideAction) {
            $ok = [bool](& $HideAction $m.Hwnd)
        } else {
            try { if ('Workbench.Native.Win32Api' -as [type]) { $ok = [bool][Workbench.Native.Win32Api]::HideWindow([IntPtr]$m.Hwnd) } } catch { $ok = $false }
        }
        if (-not $ok) { continue }
        $hiddenMap[$key] = $true
        $hidden++
        if ($null -ne $Log) { & $Log ("[NoiseHide] hidden hwnd={0} title={1}" -f $m.Hwnd, $m.Title) }
    }
    if ($null -ne $State) {
        try { $State['HiddenNoiseHwnds'] = $hiddenMap } catch { }
    }
    return $hidden
}

function Get-SlotZOrderFixPlan {
    <#
      计算「底板 vs 可见槽位」的 Z-order 修正计划（纯函数，可注入三个判定器）：
        RestoreHwnds : 应该显示却处于最小化 / 不可见状态的槽位 -> 需要无激活显形
        VisibleHwnds : 当前真正可见且未最小化的槽位
        CoveredHwnds : 被底板压住的槽位（IsWindowAbove(slot, backdrop) 为假）
        NeedsLower   : 是否要把底板压到最低可见槽位之下
        InsertAfter  : 最低的那个可见槽位（底板要插到它下面）
      只读判定，不做任何写操作。
    #>
    param(
        [AllowNull()] $SlotHwnds = @(),
        [IntPtr]$BackdropHwnd = [IntPtr]::Zero,
        [AllowNull()][scriptblock]$IsAliveResolver = $null,
        [AllowNull()][scriptblock]$IsIconicResolver = $null,
        [AllowNull()][scriptblock]$IsAboveResolver = $null
    )
    $aliveFn = if ($null -ne $IsAliveResolver) { $IsAliveResolver } else { { param($h) return [bool][Workbench.Native.Win32Api]::IsWindowVisibleAndUncloaked([IntPtr]$h) } }
    $iconicFn = if ($null -ne $IsIconicResolver) { $IsIconicResolver } else { { param($h) return [bool][Workbench.Native.Win32Api]::IsIconic([IntPtr]$h) } }
    $aboveFn = if ($null -ne $IsAboveResolver) { $IsAboveResolver } else { { param($a, $b) return [bool][Workbench.Native.Win32Api]::IsWindowAbove([IntPtr]$a, [IntPtr]$b) } }

    $restoreHwnds = @()
    $visibleHwnds = @()
    foreach ($raw in @($SlotHwnds)) {
        if ($null -eq $raw) { continue }
        $hw = [IntPtr]$raw
        if ($hw -eq [IntPtr]::Zero) { continue }
        $isIconic = $false
        try { $isIconic = [bool](& $iconicFn $hw) } catch { $isIconic = $false }
        $isAlive = $false
        try { $isAlive = [bool](& $aliveFn $hw) } catch { $isAlive = $false }
        if ($isIconic -or -not $isAlive) {
            $restoreHwnds += $hw
            continue
        }
        $visibleHwnds += $hw
    }

    # 最低可见槽位：其它每个可见槽位都在它上面
    $lowest = [IntPtr]::Zero
    foreach ($cand in $visibleHwnds) {
        $isLowest = $true
        foreach ($other in $visibleHwnds) {
            if ($other -eq $cand) { continue }
            $otherAbove = $false
            try { $otherAbove = [bool](& $aboveFn $other $cand) } catch { $otherAbove = $false }
            if (-not $otherAbove) { $isLowest = $false; break }
        }
        if ($isLowest) { $lowest = $cand; break }
    }
    if ($lowest -eq [IntPtr]::Zero -and $visibleHwnds.Count -gt 0) { $lowest = [IntPtr]$visibleHwnds[0] }

    $covered = @()
    if ($BackdropHwnd -ne [IntPtr]::Zero) {
        foreach ($vh in $visibleHwnds) {
            $slotAbove = $true
            try { $slotAbove = [bool](& $aboveFn $vh $BackdropHwnd) } catch { $slotAbove = $true }
            if (-not $slotAbove) { $covered += $vh }
        }
    }

    return [PSCustomObject]@{
        RestoreHwnds = @($restoreHwnds)
        VisibleHwnds = @($visibleHwnds)
        CoveredHwnds = @($covered)
        NeedsLower   = ($covered.Count -gt 0 -and $lowest -ne [IntPtr]::Zero)
        InsertAfter  = $lowest
    }
}

function Invoke-SlotZOrderFix {
    <#
      落实「顶栏 > 可见槽位 > 深色底板」的绝对分层：
        1) 对最小化/隐藏的槽位做无激活显形（ShowWindowNoActivate，不抢前台）；
        2) 若底板压住了任何可见槽位 -> 把底板精确压到最低可见槽位之下
           SetWindowPos(backdrop, lowestSlot, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE)。
      只在真的改动时写日志（[ZOrderFix] …），绝不刷屏。
      三个 resolver + 两个 action 均可注入，便于进程内单测。
    #>
    param(
        [AllowNull()] $SlotHwnds = @(),
        [IntPtr]$BackdropHwnd = [IntPtr]::Zero,
        [scriptblock]$Log = $null,
        [string]$Reason = 'align',
        [AllowNull()][scriptblock]$RestoreAction = $null,
        [AllowNull()][scriptblock]$LowerAction = $null,
        [AllowNull()][scriptblock]$IsAliveResolver = $null,
        [AllowNull()][scriptblock]$IsIconicResolver = $null,
        [AllowNull()][scriptblock]$IsAboveResolver = $null,
        [bool]$EnsureBackdropFlags = $true,
        [switch]$SkipRestore
    )
    $restoreFn = if ($null -ne $RestoreAction) { $RestoreAction } else { { param($h) return [bool][Workbench.Native.Win32Api]::ShowWindowNoActivate([IntPtr]$h) } }
    $lowerFn = if ($null -ne $LowerAction) { $LowerAction } else { { param($bd, $ins) return [bool][Workbench.Native.Win32Api]::LowerWindowBelow([IntPtr]$bd, [IntPtr]$ins) } }

    $planArgs = @{
        SlotHwnds        = $SlotHwnds
        BackdropHwnd     = $BackdropHwnd
        IsAliveResolver  = $IsAliveResolver
        IsIconicResolver = $IsIconicResolver
        IsAboveResolver  = $IsAboveResolver
    }
    $plan = Get-SlotZOrderFixPlan @planArgs

    $restored = 0
    if (-not $SkipRestore) {
        foreach ($hw in @($plan.RestoreHwnds)) {
            $ok = $false
            try { $ok = [bool](& $restoreFn $hw) } catch { $ok = $false }
            if ($ok) { $restored++ }
        }
        if ($restored -gt 0) {
            # 显形后 Z-order 会变（新显示的窗口会被提到最前），重新算一次再决定压底板
            $plan = Get-SlotZOrderFixPlan @planArgs
        }
    }

    if ($EnsureBackdropFlags -and $BackdropHwnd -ne [IntPtr]::Zero -and $null -eq $LowerAction) {
        try { [Workbench.Native.Win32Api]::ApplyBackdropWindowFlags($BackdropHwnd) } catch { }
    }

    $lowered = $false
    if ([bool]$plan.NeedsLower -and $plan.InsertAfter -ne [IntPtr]::Zero) {
        try { $lowered = [bool](& $lowerFn $BackdropHwnd $plan.InsertAfter) } catch { $lowered = $false }
    }

    if ($null -ne $Log) {
        if ($restored -gt 0) {
            & $Log ("[ZOrderFix] restored {0} hidden/minimized slot(s) reason={1}" -f $restored, $Reason)
        }
        if ($lowered) {
            & $Log ("[ZOrderFix] lowered backdrop below visible slots={0} insertAfter={1} reason={2}" -f @($plan.VisibleHwnds).Count, [string]$plan.InsertAfter, $Reason)
        }
    }

    return [PSCustomObject]@{
        Restored = $restored
        Lowered  = $lowered
        Plan     = $plan
    }
}

function Test-CanForceCloseTool {
    <#
      退出 Agent工作台 时是否允许「强制结束」该工具的进程：
        - 共享浏览器（msedge / chrome / firefox …）、系统外壳与宿主进程一律不强制结束
        - Gemini 走共享 Edge 进程，只发 WM_CLOSE 关窗口，绝不杀浏览器
        - antigravity / dsh / workbuddy 等独立客户端允许在优雅关闭超时后强制结束
    #>
    param(
        [Parameter(Mandatory = $true)] [string]$ToolId,
        [Parameter(Mandatory = $true)] $ToolConfig
    )
    if ($null -eq $ToolConfig) { return $false }
    # WebApp（独立隔离浏览器）槽位：一律不按进程名强杀，退出走 Stop-IsolatedWebAppProcesses
    if (Test-SlotIsWebApp -Tool $ToolConfig -ToolId $ToolId) { return $false }
    $procName = (Get-ToolTargetProcessName -Tool $ToolConfig).Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($procName)) { return $false }
    $blocked = @('msedge', 'chrome', 'firefox', 'brave', 'opera', 'iexplore', 'arc', 'vivaldi',
        'explorer', 'applicationframehost', 'powershell', 'pwsh', 'cmd', 'windowsterminal',
        'codex-plus-plus', 'codex-plus-plus-manager')
    if ($procName -in $blocked) { return $false }
    if (Test-IsProtectedLauncherProcess -ProcessName $procName) { return $false }
    return $true
}

function Test-ProxyGateInFlight {
    <#
      是否已有 ProxyGate 正在为 Antigravity 跑（网络探测中/已发起 Antigravity 但窗口还没出）。
      判据：存在 powershell/pwsh 进程，命令行同时含 ProxyGate.ps1 与 -App <app>。
      命中即代表「启动中」，调用方必须跳过再次拉起，否则第二次会弹 "already running" 确认框。
      -ProcessTable 供进程内单测注入 @(@{Pid;Name;CommandLine})。
    #>
    param(
        [AllowNull()] $Config = $null,
        [AllowNull()] $ProcessTable = $null,
        # 超过这个年龄的 gate 视为"卡死的僵尸"，不再算在途（否则一次挂死会永久挡住 Antigravity 拉起）
        [int]$MaxAgeSeconds = 120
    )
    $appName = 'antigravity'
    if ($null -ne $Config -and $Config.PSObject.Properties['ProxyGate'] -and $Config.ProxyGate.PSObject.Properties['App']) {
        $cand = ([string]$Config.ProxyGate.App).Trim()
        if (-not [string]::IsNullOrWhiteSpace($cand)) { $appName = $cand }
    }

    $rows = @()
    if ($null -ne $ProcessTable) {
        $rows = @($ProcessTable | Where-Object { $null -ne $_ })
    } else {
        foreach ($p in @(Get-Process -Name 'powershell', 'pwsh' -ErrorAction SilentlyContinue)) {
            if ($null -eq $p) { continue }
            $procId = 0
            try { $procId = [int]$p.Id } catch { $procId = 0 }
            if ($procId -le 0) { continue }
            $cmd = ''
            try { if ('Workbench.Native.Win32Api' -as [type]) { $cmd = [string][Workbench.Native.Win32Api]::GetProcessCommandLine($procId) } } catch { $cmd = '' }
            $started = $null
            try { $started = $p.StartTime } catch { $started = $null }
            $rows += [PSCustomObject]@{ Pid = $procId; Name = [string]$p.ProcessName; CommandLine = $cmd; StartTime = $started }
        }
    }

    foreach ($row in $rows) {
        if ([int]$row.Pid -eq $PID) { continue }   # 自己的巡检进程不算
        $cmd = ''
        try { $cmd = [string]$row.CommandLine } catch { $cmd = '' }
        if ([string]::IsNullOrWhiteSpace($cmd)) { continue }
        if ($cmd -notmatch '(?i)ProxyGate\.ps1') { continue }
        # 只读体检（Invoke-ProxyGateCheck 的 -CheckOnly）不算"启动中"
        if ($cmd -match '(?i)-CheckOnly') { continue }
        if ($cmd -notmatch ('(?i)-App\s+"?' + [regex]::Escape($appName))) { continue }
        # 僵尸门：跑了超过 MaxAgeSeconds 还没退（正常 gate 30s 内结束），忽略它，避免永久挡住启动
        if ($MaxAgeSeconds -gt 0) {
            $startedAt = $null
            try { if ($row.PSObject.Properties['StartTime']) { $startedAt = $row.StartTime } } catch { $startedAt = $null }
            if ($null -ne $startedAt) {
                try {
                    if (([DateTime]::Now - [datetime]$startedAt).TotalSeconds -gt $MaxAgeSeconds) { continue }
                } catch { }
            }
        }
        return $true
    }
    return $false
}

function Get-LaunchPriorityOrder {
    <#
      冷启动并发拉起顺序：最重的 DSH（Electron 冷启动 20s+）必须第一个发命令，
      让它的初始化与其余三个应用完全重叠；其余按 反重力 > Gemini > WorkBuddy。
      纯函数，顺序稳定（同权重保持输入顺序）。
    #>
    param([AllowNull()][string[]]$ToolIds = @())
    $weight = @{ 'dsh' = 0; 'antigravity' = 1; 'gemini' = 2; 'workbuddy' = 3 }
    $items = @()
    $idx = 0
    foreach ($raw in @($ToolIds)) {
        $tid = ([string]$raw).Trim()
        if ([string]::IsNullOrWhiteSpace($tid)) { continue }
        $w = 9
        $key = $tid.ToLowerInvariant()
        if ($weight.ContainsKey($key)) { $w = [int]$weight[$key] }
        $items += [PSCustomObject]@{ ToolId = $tid; Weight = $w; Index = $idx }
        $idx++
    }
    return @($items | Sort-Object Weight, Index | ForEach-Object { $_.ToolId })
}

function Test-ToolClosesOnExit {
    param($Tool)
    return ($null -ne $Tool -and
        (-not $Tool.PSObject.Properties['Enabled'] -or [bool]$Tool.Enabled) -and
        (-not $Tool.PSObject.Properties['CloseOnExit'] -or [bool]$Tool.CloseOnExit))
}

function Get-WorkbenchExitWarning {
    param($Config, $TaskWatcherState)
    $labels = foreach ($id in @(Get-ConfigToolIds -Config $Config)) {
        if (-not $Config.Tools.PSObject.Properties[$id]) { continue }
        $tool = $Config.Tools.$id
        if (-not (Test-ToolClosesOnExit $tool)) { continue }
        $name = if ($tool.PSObject.Properties['DisplayName']) { "$($tool.DisplayName) ($id)" } else { $id }
        $busy = $false
        if ($null -ne $TaskWatcherState -and $TaskWatcherState.PSObject.Properties['Slots']) {
            foreach ($slot in $TaskWatcherState.Slots) {
                if ($null -ne $slot -and $slot.ToolId -eq $id -and $slot.Phase -eq 'Busy') { $busy = $true }
            }
        }
        if (-not $busy -and (Get-ToolTargetProcessName -Tool $tool) -eq 'ChatGPT') {
            $busy = (Test-ExternalTargetBusy -ToolId $id).IsBusy
        }
        if ($busy) { "⚠ 可能忙碌：$name" } else { "• $name" }
    }
    if (-not $labels) { return '' }
    return "退出时同时请求关闭以下应用的匹配窗口吗？`n`n$($labels -join "`n")`n`n无法确认所有任务都已结束。关闭可能中断任务，请先保存。'是' 只发送关闭请求，不强制结束进程。`n`n是：请求关闭并退出　 否：只退出工作台　 取消：继续使用"
}

function Test-ProcessMatchesToolExePath {
    <#
      校验真实进程路径是否匹配工具配置 ExePath（严格 Fail-Closed，同时兼容 WindowsApps 执行别名到真实打包 exe 的映射）。
    #>
    param(
        [string]$ProcessPath = '',
        [string]$TargetExePath = '',
        [string]$ExpectedProcessName = ''
    )
    $t = ([string]$TargetExePath).Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($t)) { return $true }
    $p = ([string]$ProcessPath).Trim().ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($p)) { return $false }
    if ($p -eq $t) { return $true }
    # Store 应用（如 chatgpt-desktop.exe）配置路径位于 \AppData\Local\Microsoft\WindowsApps\，
    # 实际拉起后主进程可执行文件位于 \Program Files\WindowsApps\<Package>\... \<ProcessName>.exe。
    if ($t -match '\\appdata\\local\\microsoft\\windowsapps\\[^\\]+\.exe$' -and
        $p -match '\\program files\\windowsapps\\[^\\]+\\' -and
        -not [string]::IsNullOrWhiteSpace($ExpectedProcessName)) {
        $wantLeaf = $ExpectedProcessName.Trim().ToLowerInvariant()
        if (-not $wantLeaf.EndsWith('.exe', [StringComparison]::Ordinal)) { $wantLeaf += '.exe' }
        $gotLeaf = ''
        try { $gotLeaf = [System.IO.Path]::GetFileName($p).ToLowerInvariant() } catch { $gotLeaf = '' }
        if (-not [string]::IsNullOrWhiteSpace($gotLeaf) -and $gotLeaf -eq $wantLeaf) { return $true }
    }
    return $false
}

function Get-ProcessCommandLineById {
    <# 只读查询指定 PID 的命令行，用于核验匹配到的 ChatGPT 主窗口自身是否带有 Codex++ 的 --remote-debugging-port 参数。 #>
    param([int]$ProcessId = 0)
    if ($ProcessId -le 0) { return '' }
    try {
        $row = Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId = {0}" -f $ProcessId) -ErrorAction Stop
        if ($null -ne $row -and $row.PSObject.Properties['CommandLine']) {
            return [string]$row.CommandLine
        }
    } catch { }
    return ''
}

function Stop-WorkbenchApps {
    <#
      退出 Agent工作台 时可选的「直接退出所有 AI 应用」：
        1) 对每个工具的匹配窗口投递 WM_CLOSE（走应用自身正常退出流程，释放单实例锁）
        2) 等待 GraceMs 让应用自行收尾
        3) -Force 时，仅对允许强制的独立客户端按进程名 + ExePath 精确强制结束
      红线：绝不误杀外部启动器进程（如 codex-plus-plus）。
      返回值：ClosedCount / ForcedCount / Skipped / Details
    #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [int]$GraceMs = 700,
        [switch]$Force,
        [string[]]$OnlyToolIds = @(),
        [string]$LogPath = '',
        [int]$TotalTimeoutMs = 6000,
        [AllowNull()][array]$CustomWindows = $null,
        [AllowNull()][array]$ProcessTable = $null,
        [AllowNull()][scriptblock]$CloseWindowAction = $null,
        [AllowNull()][scriptblock]$KillAction = $null
    )

    if ($null -eq $CustomWindows -or $null -eq $CloseWindowAction) {
        Initialize-Win32Native
    }
    $swTotal = [System.Diagnostics.Stopwatch]::StartNew()
    $closed = 0
    $forced = 0
    $skipped = @()
    $details = @()

    if ($null -eq $Config -or $null -eq $Config.Tools) {
        return [PSCustomObject]@{ ClosedCount = 0; ForcedCount = 0; Skipped = @(); Details = @() }
    }

    $explicitScope = (@($OnlyToolIds).Count -gt 0)
    $toolIds = @(if ($explicitScope) { $OnlyToolIds } else { @(Get-ConfigToolIds -Config $Config) })
    # 整组退出：停用槽位 / 显式关闭「退出跟随关闭」的槽位必须完全跳过
    #（WM_CLOSE、独立进程强杀、隔离 WebApp 清理三者都不做），并把原因记进 Skipped。
    $exitScope = @()
    foreach ($tidScope in $toolIds) {
        if (-not $Config.Tools.PSObject.Properties[$tidScope]) { continue }
        $toolScope = $Config.Tools.$tidScope
        if (-not $explicitScope -and -not (Test-ToolClosesOnExit $toolScope)) {
            $reason = if ($toolScope.PSObject.Properties['Enabled'] -and -not [bool]$toolScope.Enabled) { 'disabled' } else { 'close-on-exit-off' }
            $skipped += ($tidScope + '(' + $reason + ')')
            continue
        }
        $exitScope += $tidScope
    }
    $toolIds = @($exitScope)
    # 统一日志出口：隔离 Gemini 的清理过程也要留痕（[IsolatedGemini] …）
    $logFn = $null
    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
        $logFn = {
            param($m)
            try { [System.IO.File]::AppendAllText($LogPath, ((Get-Date).ToString('o') + ' ' + [string]$m + [Environment]::NewLine), (New-Object System.Text.UTF8Encoding($false))) } catch { }
        }.GetNewClosure()
    }
    # 单次枚举窗口快照：避免逐工具重复 UIA 探测拖住退出
    $winSnapshot = @()
    if ($null -ne $CustomWindows) {
        $winSnapshot = @($CustomWindows)
    } else {
        try { $winSnapshot = @([Workbench.Native.Win32Api]::EnumVisibleWindows()) } catch { $winSnapshot = @() }
    }

    foreach ($tid in $toolIds) {
        if (-not $Config.Tools.PSObject.Properties[$tid]) { continue }
        $tool = $Config.Tools.$tid
        $target = $null
        try {
            $target = Select-ToolWindow -ToolId $tid -ToolConfig $tool -Windows $winSnapshot
        } catch {
            $target = $null
        }
        if ($null -eq $target -or $null -eq $target.Hwnd -or [IntPtr]$target.Hwnd -eq [IntPtr]::Zero) { continue }
        # 身份校验：只关闭「进程名与目标进程一致」且非外部启动器的窗口，避免按标题启发式误伤 Codex++ 或其他应用
        $wantProc = (Get-ToolTargetProcessName -Tool $tool).Trim().ToLowerInvariant()
        $gotProc = ''
        if ($target.PSObject.Properties['ProcessName']) { $gotProc = ([string]$target.ProcessName).Trim().ToLowerInvariant() }
        if (Test-IsProtectedLauncherProcess -ProcessName $gotProc -Config $Config) { continue }
        if (-not [string]::IsNullOrWhiteSpace($wantProc) -and $gotProc -ne $wantProc) { continue }
        $h = [IntPtr]$target.Hwnd
        $closeOk = $false
        if ($null -ne $CloseWindowAction) {
            try { $closeOk = [bool](& $CloseWindowAction $h $tid $gotProc) } catch { $closeOk = $false }
        } else {
            $closeOk = [Workbench.Native.Win32Api]::PostCloseMessage($h)
        }
        if ($closeOk) {
            $closed++
            $details += [PSCustomObject]@{ ToolId = $tid; Action = 'WM_CLOSE'; Hwnd = $h; Pid = 0 }
        }
    }

    if ($closed -gt 0 -and $GraceMs -gt 0) {
        Start-Sleep -Milliseconds $GraceMs
    }

    if ($Force) {
        foreach ($tid in $toolIds) {
            if ($swTotal.ElapsedMilliseconds -ge $TotalTimeoutMs) {
                $skipped += ($tid + '(timeout)')
                continue
            }
            if (-not $Config.Tools.PSObject.Properties[$tid]) { continue }
            $tool = $Config.Tools.$tid
            # WebApp（独立隔离）槽位：WM_CLOSE 关不掉就跑（Edge 常留后台进程），此时只精准结束
            # 命令行含「本槽位专属目录」的独立进程树；其它 WebApp 槽位与日常 msedge 一个都不碰。
            if (Test-SlotIsWebApp -Tool $tool -ToolId $tid) {
                $isoRes = Stop-IsolatedWebAppProcesses -Config $Config -ToolId $tid -LogPath '' -ProcessTable $ProcessTable -KillAction $KillAction
                if ([int]$isoRes.Killed -gt 0) {
                    $forced += [int]$isoRes.Killed
                    foreach ($isoPid in @($isoRes.Pids | Where-Object { $_ -gt 0 })) {
                        $details += [PSCustomObject]@{ ToolId = $tid; Action = 'StopIsolatedTree'; Hwnd = [IntPtr]::Zero; Pid = [int]$isoPid }
                    }
                } else {
                    $skipped += $tid
                }
                continue
            }
            if (-not (Test-CanForceCloseTool -ToolId $tid -ToolConfig $tool)) {
                $skipped += $tid
                continue
            }
            $procName = (Get-ToolTargetProcessName -Tool $tool).Trim()
            if ([string]::IsNullOrWhiteSpace($procName)) { continue }
            if (Test-IsProtectedLauncherProcess -ProcessName $procName -Config $Config) {
                $skipped += ($tid + '(protected-launcher)')
                continue
            }
            $targetExe = ''
            if ($tool.PSObject.Properties['ExePath']) { $targetExe = (Resolve-ExpandedEnvPath -Path ([string]$tool.ExePath)).Trim().ToLowerInvariant() }
            $candProcs = @()
            if ($null -ne $ProcessTable) {
                foreach ($rowP in @($ProcessTable)) {
                    if ($null -eq $rowP) { continue }
                    $rn = if ($rowP.PSObject.Properties['ProcessName']) { [string]$rowP.ProcessName } elseif ($rowP.PSObject.Properties['Name']) { [string]$rowP.Name } else { '' }
                    $rn = $rn.Trim()
                    if ($rn.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $rn = $rn.Substring(0, $rn.Length - 4) }
                    if ($rn -ieq $procName) {
                        $rid = if ($rowP.PSObject.Properties['Id']) { [int]$rowP.Id } elseif ($rowP.PSObject.Properties['Pid']) { [int]$rowP.Pid } else { 0 }
                        $rpath = if ($rowP.PSObject.Properties['Path']) { [string]$rowP.Path } elseif ($rowP.PSObject.Properties['ExePath']) { [string]$rowP.ExePath } else { '' }
                        $candProcs += [PSCustomObject]@{ Id = $rid; ProcessName = $rn; Path = $rpath }
                    }
                }
            } else {
                $candProcs = @(Get-ProcessByExactName -Name $procName)
            }
            foreach ($p in $candProcs) {
                if ($null -eq $p) { continue }
                if ([int]$p.Id -le 0 -or [int]$p.Id -eq $PID) { continue }
                if (Test-IsProtectedLauncherProcess -ProcessName ([string]$p.ProcessName) -Config $Config) { continue }
                $pPath = ''
                try { $pPath = ([string]$p.Path).Trim().ToLowerInvariant() } catch { }
                # Fail-Closed：配置了 ExePath 时，取不到路径或路径不匹配都不动（兼容 WindowsApps 执行别名与实际打包 exe）
                if (-not [string]::IsNullOrWhiteSpace($targetExe)) {
                    if (-not (Test-ProcessMatchesToolExePath -ProcessPath $pPath -TargetExePath $targetExe -ExpectedProcessName $procName)) { continue }
                }
                try {
                    if ($null -ne $KillAction) {
                        $kOk = [bool](& $KillAction ([int]$p.Id) ([string]$p.ProcessName) ([string]$tid))
                        if ($kOk) {
                            $forced++
                            $details += [PSCustomObject]@{ ToolId = $tid; Action = 'StopProcess'; Hwnd = [IntPtr]::Zero; Pid = [int]$p.Id }
                        }
                    } else {
                        Stop-Process -Id $p.Id -Force -ErrorAction Stop
                        $forced++
                        $details += [PSCustomObject]@{ ToolId = $tid; Action = 'StopProcess'; Hwnd = [IntPtr]::Zero; Pid = $p.Id }
                    }
                } catch { }
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
        $msg = "{0} [ExitCloseApps] closed={1} forced={2} skipped={3}" -f (Get-Date).ToString('o'), $closed, $forced, (($skipped -join ','))
        try { [System.IO.File]::AppendAllText($LogPath, $msg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false))) } catch { }
    }

    return [PSCustomObject]@{
        ClosedCount = $closed
        ForcedCount = $forced
        Skipped     = @($skipped)
        Details     = @($details)
    }
}

function Resolve-SlotToolContext {
    <# 按槽位索引或 ToolId 解析出「槽位号 + 工具配置」，未知则返回 $null。 #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [int]$SlotIndex = -1,
        [string]$ToolId = ''
    )
    if ($null -eq $Config -or $null -eq $Config.Tools) { return $null }
    $order = @()
    try { $order = @(Get-ActiveSlotOrder -Config $Config) } catch { $order = @() }
    if ($order.Count -eq 0) { return $null }
    $tid = $ToolId
    $idx = $SlotIndex
    if ([string]::IsNullOrWhiteSpace($tid)) {
        if ($idx -lt 0 -or $idx -ge $order.Count) { return $null }
        $tid = [string]$order[$idx]
    } elseif ($idx -lt 0) {
        for ($i = 0; $i -lt $order.Count; $i++) {
            if ([string]$order[$i] -eq $tid) { $idx = $i; break }
        }
    }
    if (-not $Config.Tools.PSObject.Properties[$tid]) { return $null }
    return [PSCustomObject]@{ SlotIndex = $idx; ToolId = $tid; Tool = $Config.Tools.$tid }
}

function Reset-SlotWatcherMonitor {
    <# 把指定槽位的任务监控状态清零（重启/关闭期间绝不触发「任务完成」提醒）。 #>
    param(
        [AllowNull()] $State = $null,
        [int]$SlotIndex = -1
    )
    if ($null -eq $State) { return $false }
    if ($SlotIndex -lt 0) { return $false }
    $tw = $null
    if ($State.ContainsKey('TaskWatcherState')) { $tw = $State['TaskWatcherState'] }
    if ($null -ne $tw) {
        $slots = @($tw.Slots)
        if ($SlotIndex -lt $slots.Count) {
            $slot = $slots[$SlotIndex]
            if ($null -ne $slot) {
                $slot.Phase = 'Idle'
                $slot.ActiveStartUtc = $null
                $slot.LastActiveUtc = $null
                $slot.QuietStartUtc = $null
                $slot.BusyDurationSec = 0
                $slot.HasUnreadDone = $false
                if ($slot.PSObject.Properties['UnreadKind']) { $slot.UnreadKind = '' }
                if ($slot.PSObject.Properties['ManualUnread']) { $slot.ManualUnread = $false }
                if ($slot.PSObject.Properties['ManualUnreadPinnedFocus']) { $slot.ManualUnreadPinnedFocus = $false }
                $slot.ActiveStreakSec = 0.0
                $slot.QuietStreakSec = 0.0
                $slot.CpuPercent = 0.0
            }
        }
        if ($null -ne $tw.PSObject.Properties['LastTickUtc']) { $tw.LastTickUtc = [DateTime]::UtcNow }
    }
    if ($State.ContainsKey('TaskUnread')) {
        $unread = @($State['TaskUnread'])
        if ($SlotIndex -lt $unread.Count) {
            $unread[$SlotIndex] = $false
            $State['TaskUnread'] = $unread
        }
    }
    return $true
}

function Stop-SlotApp {
    <#
      单槽位关闭：
        - 独立客户端（dsh / antigravity / workbuddy / chatgpt…）：先 WM_CLOSE，等 CloseWaitMs，仍存活则按目标进程名 + ExePath 精确强制结束；
        - 外部启动器保护：绝不关闭或结束 codex-plus-plus 等外部启动器进程；
        - 共享浏览器（gemini / msedge…）：只对该槽位绑定的 hwnd 发 WM_CLOSE，绝不结束任何 msedge 进程；
        - 传 -State 时同步解绑 hwnd、置离线、清理 ModeHiddenHwnds，并把该槽位的 TaskWatcher 状态清零。
      返回 ToolId / SlotIndex / Shared / Closed / Forced / KilledPids / Ok。
    #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [int]$SlotIndex = -1,
        [string]$ToolId = '',
        [AllowNull()] $State = $null,
        [IntPtr]$Hwnd = [IntPtr]::Zero,
        [int]$CloseWaitMs = 2500,
        [string]$LogPath = '',
        [string]$ActionTag = 'stop',
        [AllowNull()][array]$CustomWindows = $null,
        [AllowNull()][array]$ProcessTable = $null,
        [AllowNull()][scriptblock]$CloseWindowAction = $null,
        [AllowNull()][scriptblock]$KillAction = $null
    )

    if ($null -eq $CustomWindows -or $null -eq $CloseWindowAction) {
        Initialize-Win32Native
    }
    $ctxInfo = Resolve-SlotToolContext -Config $Config -SlotIndex $SlotIndex -ToolId $ToolId
    if ($null -eq $ctxInfo) {
        return [PSCustomObject]@{ Ok = $false; Reason = 'unknown-tool'; ToolId = $ToolId; SlotIndex = $SlotIndex; Shared = $false; Closed = $false; Forced = 0; KilledPids = @(); Hwnd = [IntPtr]::Zero }
    }
    $idx = [int]$ctxInfo.SlotIndex
    $tid = [string]$ctxInfo.ToolId
    $tool = $ctxInfo.Tool
    $isShared = -not (Test-CanForceCloseTool -ToolId $tid -ToolConfig $tool)

    # 目标窗口：显式传入 > State 绑定 > 实时查找
    $targetHwnd = $Hwnd
    if ($targetHwnd -eq [IntPtr]::Zero -and $null -ne $State -and $State.ContainsKey('SlotHwnds')) {
        $arr = @($State['SlotHwnds'])
        if ($idx -ge 0 -and $idx -lt $arr.Count) { $targetHwnd = ConvertTo-SafeWindowHandle -Value $arr[$idx] }
    }
    if ($targetHwnd -eq [IntPtr]::Zero) {
        try {
            $snapStop = if ($null -ne $CustomWindows) { @($CustomWindows) } else { @([Workbench.Native.Win32Api]::EnumVisibleWindows()) }
            $found = Select-ToolWindow -ToolId $tid -ToolConfig $tool -Windows $snapStop
            if ($null -ne $found -and $null -ne $found.Hwnd) { $targetHwnd = [IntPtr]$found.Hwnd }
        } catch { }
    }

    $waited = 0
    $closed = $false
    if ($null -ne $CloseWindowAction) {
        if ($targetHwnd -ne [IntPtr]::Zero) {
            try { $closed = [bool](& $CloseWindowAction $targetHwnd $tid) } catch { $closed = $false }
        } else {
            $closed = $true
        }
    } elseif ($targetHwnd -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($targetHwnd)) {
        try { [void][Workbench.Native.Win32Api]::PostCloseMessage($targetHwnd) } catch { }
        $deadline = [Math]::Max(200, $CloseWaitMs)
        while ($waited -lt $deadline) {
            Start-Sleep -Milliseconds 50
            $waited += 50
            try { if (-not [Workbench.Native.Win32Api]::IsWindow($targetHwnd)) { $closed = $true; break } } catch { $closed = $true; break }
        }
    } else {
        $closed = $true   # 已无窗口，视为关闭完成
    }

    $forced = 0
    $killedPids = @()

    # WebApp（独立隔离）槽位：WM_CLOSE 之后窗口/进程还在时，只按「本槽位专属目录」精确收口，
    # 其它 WebApp 槽位（如 edge-gemini-profile）与日常 msedge 绝不触碰。
    # 注意：这是作用域化的 Stop-IsolatedWebAppProcesses -ToolId，等价于原 Gemini 专属清理，但可复用到任意网页槽位。
    $webSlotStop = Test-SlotIsWebApp -Tool $tool -ToolId $tid
    if ($isShared -and $webSlotStop) {
        $stillAlive = $false
        if ($null -eq $CloseWindowAction) {
            try { $stillAlive = ($targetHwnd -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($targetHwnd)) } catch { $stillAlive = $false }
        }
        if ($stillAlive -or -not $closed) {
            $isoRes = Stop-IsolatedWebAppProcesses -Config $Config -ToolId $tid -LogPath $LogPath -ProcessTable $ProcessTable -KillAction $KillAction
            if ([int]$isoRes.Killed -gt 0) {
                $forced += [int]$isoRes.Killed
                $killedPids += @($isoRes.Pids | Where-Object { $_ -gt 0 })
                $closed = $true
            }
        }
    }

    if (-not $isShared) {
        $procName = (Get-ToolTargetProcessName -Tool $tool).Trim()
        $targetExe = ''
        if ($tool.PSObject.Properties['ExePath']) { $targetExe = (Resolve-ExpandedEnvPath -Path ([string]$tool.ExePath)).Trim().ToLowerInvariant() }
        if (-not [string]::IsNullOrWhiteSpace($procName) -and -not (Test-IsProtectedLauncherProcess -ProcessName $procName -Config $Config)) {
            $alive = @()
            $candList = @()
            if ($null -ne $ProcessTable) {
                foreach ($rowP in @($ProcessTable)) {
                    if ($null -eq $rowP) { continue }
                    $rn = if ($rowP.PSObject.Properties['ProcessName']) { [string]$rowP.ProcessName } elseif ($rowP.PSObject.Properties['Name']) { [string]$rowP.Name } else { '' }
                    $rn = $rn.Trim()
                    if ($rn.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) { $rn = $rn.Substring(0, $rn.Length - 4) }
                    if ($rn -ieq $procName) {
                        $rid = if ($rowP.PSObject.Properties['Id']) { [int]$rowP.Id } elseif ($rowP.PSObject.Properties['Pid']) { [int]$rowP.Pid } else { 0 }
                        $rpath = if ($rowP.PSObject.Properties['Path']) { [string]$rowP.Path } elseif ($rowP.PSObject.Properties['ExePath']) { [string]$rowP.ExePath } else { '' }
                        $candList += [PSCustomObject]@{ Id = $rid; ProcessName = $rn; Path = $rpath }
                    }
                }
            } else {
                $candList = @(Get-ProcessByExactName -Name $procName)
            }
            # 精确名 + 自身排除 + 启动器保护 + Fail-Closed：通配符一律取不到进程；配了 ExePath 就必须路径匹配
            foreach ($p in $candList) {
                if ($null -eq $p) { continue }
                if ([int]$p.Id -le 0 -or [int]$p.Id -eq $PID) { continue }
                if (Test-IsProtectedLauncherProcess -ProcessName ([string]$p.ProcessName) -Config $Config) { continue }
                $pPath = ''
                try { $pPath = ([string]$p.Path).Trim().ToLowerInvariant() } catch { }
                if (-not [string]::IsNullOrWhiteSpace($targetExe)) {
                    if (-not (Test-ProcessMatchesToolExePath -ProcessPath $pPath -TargetExePath $targetExe -ExpectedProcessName $procName)) { continue }
                }
                $alive += $p
            }
            if ($alive.Count -gt 0) {
                if ($null -eq $KillAction) {
                    foreach ($p in $alive) { try { [void]$p.CloseMainWindow() } catch { } }
                    $extraWait = [Math]::Max(200, $CloseWaitMs - $waited)
                    $slept = 0
                    while ($slept -lt $extraWait) {
                        Start-Sleep -Milliseconds 100
                        $slept += 100
                        $left = 0
                        foreach ($p in $alive) { if ($null -ne (Get-Process -Id $p.Id -ErrorAction SilentlyContinue)) { $left++ } }
                        if ($left -eq 0) { break }
                    }
                }
                foreach ($p in $alive) {
                    if ($null -ne $KillAction) {
                        try {
                            if ([bool](& $KillAction ([int]$p.Id) ([string]$p.ProcessName) ([string]$tid))) {
                                $forced++
                                $killedPids += [int]$p.Id
                            }
                        } catch { }
                    } else {
                        $still = Get-Process -Id $p.Id -ErrorAction SilentlyContinue
                        if ($null -eq $still) { continue }
                        try {
                            Stop-Process -Id $p.Id -Force -ErrorAction Stop
                            $forced++
                            $killedPids += [int]$p.Id
                        } catch { }
                    }
                }
                if ($forced -gt 0) { $closed = $true }
            }
        }
    }

    # 状态清理：解绑旧 hwnd + 离线 + 从隐藏列表移除 + 清任务监控
    if ($null -ne $State) {
        try {
            if ($State.ContainsKey('SlotHwnds')) {
                $hw = @($State['SlotHwnds'])
                if ($idx -ge 0 -and $idx -lt $hw.Count) { $hw[$idx] = [IntPtr]::Zero; $State['SlotHwnds'] = $hw }
            }
            if ($State.ContainsKey('LastKnownSlotHwnds')) {
                $lk = @($State['LastKnownSlotHwnds'])
                if ($idx -ge 0 -and $idx -lt $lk.Count) { $lk[$idx] = [IntPtr]::Zero; $State['LastKnownSlotHwnds'] = $lk }
            }
            if ($State.ContainsKey('SlotOffline')) {
                $off = @($State['SlotOffline'])
                if ($idx -ge 0 -and $idx -lt $off.Count) { $off[$idx] = $true; $State['SlotOffline'] = $off }
            }
            if ($State.ContainsKey('SlotClaimCooldownTicks')) {
                $cd = @($State['SlotClaimCooldownTicks'])
                if ($idx -ge 0 -and $idx -lt $cd.Count) { $cd[$idx] = [DateTime]::UtcNow.Ticks + 25000000; $State['SlotClaimCooldownTicks'] = $cd }
            }
            if ($State.ContainsKey('ModeHiddenHwnds') -and $targetHwnd -ne [IntPtr]::Zero) {
                $hid = @($State['ModeHiddenHwnds'] | Where-Object { $null -ne $_ -and [IntPtr]$_ -ne [IntPtr]$targetHwnd })
                $State['ModeHiddenHwnds'] = @($hid)
            }
            [void](Reset-SlotWatcherMonitor -State $State -SlotIndex $idx)
            if ($State.ContainsKey('ZoomedSlot') -and [int]$State['ZoomedSlot'] -eq $idx) { $State['ZoomedSlot'] = -1 }
            if ($State.ContainsKey('SelectedSlot') -and [int]$State['SelectedSlot'] -eq $idx) { $State['SelectedSlot'] = -1 }
        } catch { }
    }

    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
        $tagText = if ([string]::IsNullOrWhiteSpace($ActionTag)) { 'stop' } else { $ActionTag.Trim() }
        $msg = "{0} [SlotAction] {1} slot={2} tool={3} shared={4} closed={5} forced={6} hwnd={7}" -f (Get-Date).ToString('o'), $tagText, $idx, $tid, $isShared, $closed, $forced, $(if ($targetHwnd -eq [IntPtr]::Zero) { 0 } else { $targetHwnd.ToInt64() })
        try { [System.IO.File]::AppendAllText($LogPath, $msg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false))) } catch { }
    }

    return [PSCustomObject]@{
        Ok        = $true
        Reason    = ''
        ToolId    = $tid
        SlotIndex = $idx
        Shared    = [bool]$isShared
        Closed    = [bool]$closed
        Forced    = [int]$forced
        KilledPids = @($killedPids)
        Hwnd      = $targetHwnd
    }
}

function Invoke-ExternalLauncherSlotCall {
    <#
      外部启动器槽位（如 chatgpt -> Codex++）唯一统一启动入口：
        - 严格通过 Resolve-ExternalLauncherDecision / Get-LaunchPlan 判定情况 A/B/C/D/E；
        - 绝不自动降级到原生 ExePath（除非 -AllowNativeFallback 显式授权）；
        - 绝不创建重复 Codex++ 管理器实例、绝不静默杀运行中的原生 Codex、绝不做幽灵进程清理；
        - 记录结构化 [ExternalLauncher] 日志（脱敏，零凭据）。
    #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)][string]$ToolId,
        [AllowNull()][hashtable]$ExternalLaunchStates = $null,
        [bool]$AllowNativeFallback = $false,
        [AllowNull()][array]$CustomWindows = $null,
        [AllowNull()][string[]]$RunningProcessNames = $null,
        [AllowNull()][scriptblock]$EnhancedProbe = $null,
        [AllowNull()][scriptblock]$LauncherExistsResolver = $null,
        [AllowNull()][scriptblock]$StartOnOpenResolver = $null,
        [AllowNull()][scriptblock]$TargetBusyResolver = $null,
        [AllowNull()][scriptblock]$LaunchAction = $null,
        [AllowNull()][scriptblock]$ActivateManagerAction = $null,
        [string]$LogPath = '',
        [AllowNull()][scriptblock]$Log = $null,
        [datetime]$NowUtc = ([DateTime]::UtcNow)
    )

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $toolCfg = $null
    if ($null -ne $Config -and $null -ne $Config.Tools -and $Config.Tools.PSObject.Properties[$ToolId]) {
        $toolCfg = $Config.Tools.$ToolId
    }
    if ($null -eq $toolCfg) {
        return [PSCustomObject]@{
            ToolId = $ToolId; Launched = $false; Stage = 'Unknown'; Action = 'Unknown'
            StatusCode = 'NotStarted'; StatusLabel = '未启动'; Detail = 'Unknown tool id'
            Hwnd = [IntPtr]::Zero; CleanedPids = @(); CodexConnected = $null
            ManagerRunning = $false; NeedsUserChoice = $false; NeedsManualStart = $false
            IsTargetBusy = $false; ElapsedMs = 0
        }
    }

    $wins = if ($null -ne $CustomWindows) { @($CustomWindows) } else { @([Workbench.Native.Win32Api]::EnumVisibleWindows()) }
    if ($null -eq $CustomWindows -and $wins.Count -gt 0) {
        $wantProcCmd = (Get-ToolTargetProcessName -Tool $toolCfg).Trim()
        if (-not [string]::IsNullOrWhiteSpace($wantProcCmd)) {
            $cmdPidCache = @{}
            foreach ($wCmd in $wins) {
                if ($null -eq $wCmd) { continue }
                $wpName = if ($wCmd.PSObject.Properties['ProcessName']) { ([string]$wCmd.ProcessName).Trim() } else { '' }
                if ($wpName -notmatch ('^' + [regex]::Escape($wantProcCmd) + '$')) { continue }
                $hasExistingCmd = ($wCmd.PSObject.Properties['CommandLine'] -and -not [string]::IsNullOrWhiteSpace([string]$wCmd.CommandLine))
                if ($hasExistingCmd) { continue }
                $wPidVal = 0
                if ($wCmd.PSObject.Properties['Pid']) { try { $wPidVal = [int]$wCmd.Pid } catch { $wPidVal = 0 } }
                if ($wPidVal -le 0 -and $wCmd.PSObject.Properties['Hwnd'] -and $null -ne $wCmd.Hwnd) {
                    try { $wPidVal = [int][Workbench.Native.Win32Api]::GetWindowProcessId([IntPtr]$wCmd.Hwnd) } catch { $wPidVal = 0 }
                }
                if ($wPidVal -le 0) { continue }
                if (-not $cmdPidCache.ContainsKey($wPidVal)) {
                    $cmdPidCache[$wPidVal] = Get-ProcessCommandLineById -ProcessId $wPidVal
                }
                $filledCmd = [string]$cmdPidCache[$wPidVal]
                if (-not [string]::IsNullOrWhiteSpace($filledCmd)) {
                    try { $wCmd.CommandLine = $filledCmd } catch { }
                }
            }
        }
    }
    $procs = if ($null -ne $RunningProcessNames) { @($RunningProcessNames) } else { @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique) }

    # 若已有目标窗口或目标进程且未注入探针，调用官方只读 MCP 接口核验 codexConnected
    $effectiveProbe = $EnhancedProbe
    if ($null -eq $effectiveProbe) {
        $effectiveProbe = {
            param($expPath, $tidProbe)
            Test-CodexPlusEnhancedConnection -LauncherPath $expPath -TimeoutMs 8000
        }
    }
    $effectiveBusy = $TargetBusyResolver
    if ($null -eq $effectiveBusy) {
        $effectiveBusy = {
            param($tidBusy)
            Test-ExternalTargetBusy -ToolId $tidBusy
        }
    }

    $fallbackList = if ($AllowNativeFallback) { @($ToolId) } else { @() }
    $plan = @(Get-LaunchPlan `
        -Config $Config `
        -Windows $wins `
        -RunningProcessNames $procs `
        -ExternalLaunchStates $ExternalLaunchStates `
        -EnhancedProbe $effectiveProbe `
        -LauncherExistsResolver $LauncherExistsResolver `
        -StartOnOpenResolver $StartOnOpenResolver `
        -TargetBusyResolver $effectiveBusy `
        -AllowNativeFallbackTools $fallbackList `
        -NowUtc $NowUtc)
    $step = @($plan | Where-Object { [string]$_.ToolId -eq $ToolId }) | Select-Object -First 1
    if ($null -eq $step) {
        $sw.Stop()
        return [PSCustomObject]@{
            ToolId = $ToolId; Launched = $false; Stage = 'SlotNotActive'; Action = 'None'
            StatusCode = 'NotStarted'; StatusLabel = '未启动'; Detail = 'Tool slot is disabled or not in active order'
            Hwnd = [IntPtr]::Zero; CleanedPids = @(); CodexConnected = $null
            ManagerRunning = $false; NeedsUserChoice = $false; NeedsManualStart = $false
            IsTargetBusy = $false; ElapsedMs = [int]$sw.ElapsedMilliseconds
        }
    }

    $act = [string]$step.Action
    $matchedH = [IntPtr]::Zero
    if ($null -ne $step.MatchedWindow -and $step.MatchedWindow.PSObject.Properties['Hwnd'] -and $null -ne $step.MatchedWindow.Hwnd) {
        $matchedH = ConvertTo-SafeWindowHandle -Value $step.MatchedWindow.Hwnd
    }
    $timeoutMs = Get-ToolLauncherTimeoutMs -ToolConfig $toolCfg

    $launched = $false
    $stage = $act
    $detail = [string]$step.Reason
    $statusCode = [string]$step.StatusCode
    $inFlightAfter = $false

    switch ($act) {
        'ReuseOnly' {
            $launched = $true
            $stage = 'ReuseEnhancedWindow'
            if ($matchedH -ne [IntPtr]::Zero -and $null -eq $CustomWindows) {
                try {
                    if ([Workbench.Native.Win32Api]::IsWindowHealthyPresent($matchedH) -and [Workbench.Native.Win32Api]::IsWindowResponsive($matchedH, 500)) {
                        [void][Workbench.Native.Win32Api]::ForceRepaintAndActivate($matchedH)
                    }
                } catch { }
            }
        }
        'LaunchViaExternalLauncher' {
            try {
                if ($null -ne $LaunchAction) {
                    & $LaunchAction $step
                } else {
                    Start-PlannedProcess -PlanStep $step -LogPath $LogPath
                }
                $launched = $true
                $inFlightAfter = $true
                $stage = 'ExternalLauncherStarted'
            } catch {
                $launched = $false
                $stage = 'ExternalLauncherError'
                $statusCode = 'EnhancedFailed'
                $detail = ('启动 Codex++ 失败：' + $_.Exception.Message)
            }
        }
        'ActivateExistingManager' {
            # 情况 B：绝不报告“Codex 已启动成功”，只唤起已有管理器并进入等待提示态
            $activated = $false
            try {
                if ($null -ne $ActivateManagerAction) {
                    $activated = [bool](& $ActivateManagerAction $step)
                } elseif ($null -eq $CustomWindows) {
                    $activated = [bool](Invoke-ActivateExistingCodexPlusManager -LogPath $LogPath)
                } else {
                    $activated = $true
                }
            } catch { $activated = $false }
            $launched = $false
            $inFlightAfter = $true
            $stage = 'ActivateExistingManager'
            if (-not $activated) {
                $detail = '无法唤起 Codex++。请从系统托盘打开管理器并点击启动 Codex。'
            }
        }
        'LaunchNativeFallback' {
            try {
                if ($null -ne $LaunchAction) {
                    & $LaunchAction $step
                } else {
                    Start-PlannedProcess -PlanStep $step -LogPath $LogPath
                }
                $launched = $true
                $stage = 'ExplicitNativeFallback'
            } catch {
                $launched = $false
                $stage = 'NativeFallbackFailed'
                $statusCode = 'EnhancedFailed'
                $detail = ('原生备用启动失败：' + $_.Exception.Message)
            }
        }
        'WaitInFlight' {
            $launched = $false
            $inFlightAfter = $true
            $stage = 'WaitInFlight'
        }
        'VerifyEnhanced' {
            $launched = $false
            $inFlightAfter = $true
            $stage = 'VerifyEnhanced'
        }
        'NativeConflict' {
            $launched = $false
            $stage = 'NativeConflict'
        }
        'ExternalLauncherFailed' {
            $launched = $false
            $stage = 'ExternalLauncherFailed'
        }
        'LaunchTimedOut' {
            $launched = $false
            $stage = 'LaunchTimedOut'
        }
        'AwaitUserChoice' {
            # 掉线/未确认：既不重复拉起、也不自动重启，等用户显式选择（迟到恢复仍会被巡检认回）
            $launched = $false
            $inFlightAfter = $false
            $stage = 'AwaitUserChoice'
        }
    }

    if ($null -ne $ExternalLaunchStates) {
        if ($act -eq 'WaitInFlight' -and $ExternalLaunchStates.ContainsKey($ToolId)) {
            $ExternalLaunchStates[$ToolId]['StatusCode'] = $statusCode
            $ExternalLaunchStates[$ToolId]['StatusLabel'] = (Get-ExternalLauncherStatusLabel -StatusCode $statusCode)
            $ExternalLaunchStates[$ToolId]['Reason'] = $detail
        } else {
            # 重建追踪态时必须继承「是否曾连接过」「连续未连接次数」，否则掉线证据每次调用都会被抹掉
            $prevTrack = if ($ExternalLaunchStates.ContainsKey($ToolId)) { $ExternalLaunchStates[$ToolId] } else { $null }
            $prevWasConnected = $false
            $prevFalseStreak = 0
            if ($null -ne $prevTrack) {
                if ($prevTrack.Contains('WasConnected')) { $prevWasConnected = [bool]$prevTrack['WasConnected'] }
                if ($prevTrack.Contains('FalseStreak')) { $prevFalseStreak = [int]$prevTrack['FalseStreak'] }
            }
            if ($statusCode -eq 'EnhancedConnected') { $prevWasConnected = $true; $prevFalseStreak = 0 }
            $ExternalLaunchStates[$ToolId] = New-ExternalLauncherTrackState `
                -ToolId $ToolId `
                -LauncherPath ([string]$step.LauncherPath) `
                -TimeoutMs $timeoutMs `
                -InFlight $inFlightAfter `
                -TimedOut ($act -eq 'LaunchTimedOut') `
                -ManagerExisted ([bool]$step.ManagerRunning) `
                -TargetExisted ([bool]$step.TargetWindowExists) `
                -EnhancedConnected $step.CodexConnected `
                -WasConnected $prevWasConnected `
                -FalseStreak $prevFalseStreak `
                -StatusCode $statusCode `
                -Reason $detail `
                -Action $act `
                -UserKeptNative ($act -eq 'ReuseOnly' -and $statusCode -eq 'NativeMode' -and [bool]$step.RequireEnhancedMode) `
                -NeedsUserChoice ([bool]$step.NeedsUserChoice) `
                -NeedsManualStart ([bool]$step.NeedsManualStartFromManager) `
                -IsTargetBusy ([bool]$step.IsTargetBusy) `
                -NowUtc $NowUtc
        }
    }

    $sw.Stop()
    $matchStr = if ($matchedH -ne [IntPtr]::Zero) { ('hwnd=0x{0:X}' -f $matchedH.ToInt64()) } else { 'none' }
    [void](Write-ExternalLauncherLog `
        -LogPath $LogPath `
        -Log $Log `
        -ToolId $ToolId `
        -LaunchMode $(if ($act -eq 'LaunchNativeFallback') { 'NativeFallback' } else { 'ExternalLauncher' }) `
        -LauncherPath ([string]$step.LauncherPath) `
        -ManagerRunning ([bool]$step.ManagerRunning) `
        -TargetWindowExists ([bool]$step.TargetWindowExists) `
        -ElapsedMs ([int]$sw.ElapsedMilliseconds) `
        -MatchResult $matchStr `
        -AutoRelaunch $(if ($inFlightAfter) { 'suppressed' } else { 'none' }) `
        -CodexConnected $step.CodexConnected `
        -Status $statusCode `
        -Reason $detail)

    return [PSCustomObject]@{
        ToolId           = $ToolId
        Launched         = $launched
        Stage            = $stage
        Action           = $act
        StatusCode       = $statusCode
        StatusLabel      = (Get-ExternalLauncherStatusLabel -StatusCode $statusCode)
        Detail           = $detail
        Hwnd             = $matchedH
        CleanedPids      = @()
        CodexConnected   = $step.CodexConnected
        ManagerRunning   = [bool]$step.ManagerRunning
        NeedsUserChoice  = [bool]$step.NeedsUserChoice
        NeedsManualStart = [bool]$step.NeedsManualStartFromManager
        IsTargetBusy     = [bool]$step.IsTargetBusy
        ElapsedMs        = [int]$sw.ElapsedMilliseconds
    }
}

function Restart-SlotApp {
    <#
      单槽位重启：Stop-SlotApp（含状态清理）-> 重新拉起 -> 可选临时激活启动护航。
      外部启动器槽位（如 chatgpt -> Codex++）：
        - 绝不误杀 codex-plus-plus 管理器；
        - 可在关闭前检测是否繁忙（CheckBusyBeforeRestart），繁忙且未强制确认时拒绝静默杀进程；
        - 重启后严格走外部启动器策略，绝不绕回原生客户端。
      新窗口出现后的「复原 + 精确对齐 + 置于底板之上 + 清红」由护航/巡检链路完成。
    #>
    param(
        [Parameter(Mandatory = $true)] $Config,
        [int]$SlotIndex = -1,
        [string]$ToolId = '',
        [AllowNull()] $State = $null,
        # UI 线程解析好的目标句柄：后台只带这一个明确值，不接触共享状态
        [IntPtr]$Hwnd = [IntPtr]::Zero,
        [int]$CloseWaitMs = 2500,
        [int]$WaitWindowTimeoutMs = 12000,
        [string]$LogPath = '',
        [bool]$ArmSettle = $true,
        [AllowNull()][hashtable]$ExternalLaunchStates = $null,
        [bool]$CheckBusyBeforeRestart = $false,
        [bool]$ForceWhenBusy = $false,
        [AllowNull()][scriptblock]$BusyProbe = $null,
        [AllowNull()][scriptblock]$EnhancedProbe = $null,
        [AllowNull()][scriptblock]$LauncherExistsResolver = $null,
        [AllowNull()][scriptblock]$StartOnOpenResolver = $null,
        [AllowNull()][scriptblock]$LaunchAction = $null,
        [AllowNull()][scriptblock]$ActivateManagerAction = $null,
        [AllowNull()][array]$CustomWindows = $null,
        [AllowNull()][array]$ProcessTable = $null,
        [AllowNull()][string[]]$PostStopRunningProcessNames = $null,
        [AllowNull()][scriptblock]$CloseWindowAction = $null,
        [AllowNull()][scriptblock]$KillAction = $null
    )

    $ctxInfo = Resolve-SlotToolContext -Config $Config -SlotIndex $SlotIndex -ToolId $ToolId
    if ($null -eq $ctxInfo) {
        return [PSCustomObject]@{ Ok = $false; Reason = 'unknown-tool'; ToolId = $ToolId; SlotIndex = $SlotIndex; Stopped = $null; Launch = $null }
    }
    $idx = [int]$ctxInfo.SlotIndex
    $tid = [string]$ctxInfo.ToolId
    $usesExt = Test-ToolUsesExternalLauncher -Tool $ctxInfo.Tool

    if ($usesExt -and $CheckBusyBeforeRestart -and -not $ForceWhenBusy) {
        $twState = $null
        if ($null -ne $State -and $State.ContainsKey('TaskWatcherState')) { $twState = $State['TaskWatcherState'] }
        $busyRes = Test-ExternalTargetBusy -ToolId $tid -TaskWatcherState $twState -SlotIndex $idx -BusyProbe $BusyProbe
        if ($null -ne $busyRes -and [bool]$busyRes.IsBusy) {
            return [PSCustomObject]@{
                Ok        = $false
                Reason    = ('target-busy:' + [string]$busyRes.Reason)
                IsBusy    = $true
                ToolId    = $tid
                SlotIndex = $idx
                Stopped   = $null
                Launch    = $null
            }
        }
    }

    $stopped = Stop-SlotApp -Config $Config -SlotIndex $idx -ToolId $tid -State $State -Hwnd $Hwnd -CloseWaitMs $CloseWaitMs -LogPath $LogPath -ActionTag 'restart' -CustomWindows $CustomWindows -ProcessTable $ProcessTable -CloseWindowAction $CloseWindowAction -KillAction $KillAction
    if ($null -eq $stopped -or -not [bool]$stopped.Ok) {
        return [PSCustomObject]@{ Ok = $false; Reason = 'stop-failed'; ToolId = $tid; SlotIndex = $idx; Stopped = $stopped; Launch = $null }
    }

    if ($usesExt -and $null -ne $ExternalLaunchStates -and $ExternalLaunchStates.ContainsKey($tid)) {
        $ExternalLaunchStates.Remove($tid)
    }

    $launch = $null
    try {
        $postWins = $null
        # if 管道会把空数组展开为 null，导致模拟重启误枚举真实桌面。
        if ($null -ne $CustomWindows) { $postWins = @() }
        $launch = Invoke-SingleToolLaunch `
            -Config $Config `
            -ToolId $tid `
            -WaitWindowTimeoutMs $WaitWindowTimeoutMs `
            -LogPath $LogPath `
            -ExternalLaunchStates $ExternalLaunchStates `
            -EnhancedProbe $EnhancedProbe `
            -LauncherExistsResolver $LauncherExistsResolver `
            -StartOnOpenResolver $StartOnOpenResolver `
            -LaunchAction $LaunchAction `
            -ActivateManagerAction $ActivateManagerAction `
            -CustomWindows $postWins `
            -RunningProcessNames $PostStopRunningProcessNames
    } catch {
        $launch = [PSCustomObject]@{ ToolId = $tid; Launched = $false; Stage = 'LaunchError'; Detail = [string]$_.Exception.Message; Hwnd = [IntPtr]::Zero }
    }

    # 临时护航：让新窗口出现后被自动复原/对齐/置顶/清红（UI 线程外调用时 Start-StartupSettle 不存在，跳过）
    if ($ArmSettle -and $null -ne $State) {
        $settleCmd = Get-Command -Name 'Start-StartupSettle' -ErrorAction SilentlyContinue
        if ($null -ne $settleCmd) {
            try { [void](Start-StartupSettle -State $State) } catch { }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
        $stg = if ($null -ne $launch -and $launch.PSObject.Properties['Stage']) { [string]$launch.Stage } else { '' }
        $okLaunch = if ($null -ne $launch -and $launch.PSObject.Properties['Launched']) { [bool]$launch.Launched } else { $false }
        $msg = "{0} [SlotAction] relaunch slot={1} tool={2} launched={3} stage={4}" -f (Get-Date).ToString('o'), $idx, $tid, $okLaunch, $stg
        try { [System.IO.File]::AppendAllText($LogPath, $msg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false))) } catch { }
    }

    return [PSCustomObject]@{
        Ok        = $true
        Reason    = ''
        ToolId    = $tid
        SlotIndex = $idx
        Stopped   = $stopped
        Launch    = $launch
    }
}

function Invoke-SmartSlotCall {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)] [string]$ToolId,
        [IntPtr]$KnownHwnd = [IntPtr]::Zero,
        [bool]$AllowDirectRestore = $false,
        [int]$ShortWaitMs = 2800,
        [int]$ColdWaitMs = 8000,
        [string]$LogPath = '',
        [AllowNull()][hashtable]$ExternalLaunchStates = $null,
        [bool]$AllowNativeFallback = $false,
        [AllowNull()][scriptblock]$EnhancedProbe = $null,
        [AllowNull()][scriptblock]$LauncherExistsResolver = $null,
        [AllowNull()][scriptblock]$StartOnOpenResolver = $null,
        [AllowNull()][scriptblock]$TargetBusyResolver = $null,
        [AllowNull()][scriptblock]$LaunchAction = $null,
        [AllowNull()][scriptblock]$ActivateManagerAction = $null,
        [AllowNull()][array]$CustomWindows = $null,
        [AllowNull()][string[]]$RunningProcessNames = $null
    )

    if ($null -eq $CustomWindows) {
        Initialize-Win32Native
    }
    # StrictMode：属性不存在时 $Config.Tools.$ToolId 会抛 PropertyNotFound
    $toolCfg = $null
    if ($null -ne $Config -and $null -ne $Config.Tools -and $Config.Tools.PSObject.Properties[$ToolId]) { $toolCfg = $Config.Tools.$ToolId }
    if ($null -eq $toolCfg) {
        return [PSCustomObject]@{ ToolId = $ToolId; Launched = $false; Stage = 'Unknown'; Detail = 'Unknown tool id'; Hwnd = [IntPtr]::Zero; CleanedPids = @() }
    }

    # Only allow direct SW_RESTORE when explicitly authorized for a workbench-minimized/mode-hidden iconic window
    if ($null -eq $CustomWindows -and $AllowDirectRestore -and $KnownHwnd -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindowVisibleAndUncloaked($KnownHwnd) -and [Workbench.Native.Win32Api]::IsIconic($KnownHwnd)) {
        [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($KnownHwnd))
        Start-Sleep -Milliseconds 150
        if ([Workbench.Native.Win32Api]::IsWindowHealthyPresent($KnownHwnd) -and [Workbench.Native.Win32Api]::IsWindowResponsive($KnownHwnd, 500)) {
            [void][Workbench.Native.Win32Api]::ForceRepaintAndActivate($KnownHwnd)
            return [PSCustomObject]@{ ToolId = $ToolId; Launched = $true; Stage = 'RestoreWorkbenchMinimized'; Detail = 'Restored workbench-minimized window'; Hwnd = $KnownHwnd; CleanedPids = @() }
        }
    }

    # 外部启动器槽位（如 chatgpt -> Codex++）：统一走外部启动器策略，绝不进入原生直启或幽灵强杀兜底
    if (Test-ToolUsesExternalLauncher -Tool $toolCfg) {
        return (Invoke-ExternalLauncherSlotCall `
            -Config $Config `
            -ToolId $ToolId `
            -ExternalLaunchStates $ExternalLaunchStates `
            -AllowNativeFallback $AllowNativeFallback `
            -CustomWindows $CustomWindows `
            -RunningProcessNames $RunningProcessNames `
            -EnhancedProbe $EnhancedProbe `
            -LauncherExistsResolver $LauncherExistsResolver `
            -StartOnOpenResolver $StartOnOpenResolver `
            -TargetBusyResolver $TargetBusyResolver `
            -LaunchAction $LaunchAction `
            -ActivateManagerAction $ActivateManagerAction `
            -LogPath $LogPath)
    }

    $windows = @([Workbench.Native.Win32Api]::EnumVisibleWindows())
    $existingWin = Select-ToolWindow -ToolId $ToolId -ToolConfig $toolCfg -Windows $windows
    if ($null -ne $existingWin) {
        $eh = [IntPtr]$existingWin.Hwnd
        if ([Workbench.Native.Win32Api]::IsWindowHealthyPresent($eh) -and [Workbench.Native.Win32Api]::IsWindowResponsive($eh, 500)) {
            [void][Workbench.Native.Win32Api]::ForceRepaintAndActivate($eh)
            return [PSCustomObject]@{ ToolId = $ToolId; Launched = $true; Stage = 'ReuseHealthyWindow'; Detail = 'Focused existing healthy responsive window'; Hwnd = $eh; CleanedPids = @() }
        }
    }

    # Step A: Native single-instance IPC / protocol launch (NEVER bare ShowWindow on user-closed hidden HWND)
    $runningProcs = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
    $pgInFlightCall = $false
    try { $pgInFlightCall = [bool](Test-ProxyGateInFlight -Config $Config) } catch { $pgInFlightCall = $false }
    $plan = Get-LaunchPlan -Config $Config -Windows $windows -RunningProcessNames $runningProcs -ProxyGateInFlight $pgInFlightCall
    $step = $plan | Where-Object { $_.ToolId -eq $ToolId } | Select-Object -First 1

    $didStage1Launch = $false
    if ($null -ne $step -and $step.Action -eq 'LaunchViaProxyGate') {
        # 脚本不存在就别启动 powershell 再空等 8 秒：直接判 LaunchFailed
        $pgCheckPath = [string]$Config.ProxyGate.ScriptPath
        if ([string]::IsNullOrWhiteSpace($pgCheckPath) -or -not (Test-Path -LiteralPath $pgCheckPath)) {
            if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
                try { [System.IO.File]::AppendAllText($LogPath, ((Get-Date).ToString('o') + " [Launch] LaunchFailed ProxyGate.ps1 missing: " + $pgCheckPath + [Environment]::NewLine), (New-Object System.Text.UTF8Encoding($false))) } catch { }
            }
            return [PSCustomObject]@{ ToolId = $ToolId; Launched = $false; Stage = 'LaunchFailed'; Detail = "ProxyGate.ps1 not found: $pgCheckPath"; Hwnd = [IntPtr]::Zero; CleanedPids = @() }
        }
    }
    if ($null -ne $step -and ($step.Action -eq 'Launch' -or $step.Action -eq 'LaunchViaProxyGate')) {
        if ($step.Action -eq 'Launch' -and -not (Test-Path -LiteralPath $step.FilePath)) {
            return [PSCustomObject]@{ ToolId = $ToolId; Launched = $false; Stage = 'MissingExe'; Detail = "Executable not found: $($step.FilePath)"; Hwnd = [IntPtr]::Zero; CleanedPids = @() }
        }
        # WebApp 槽位：主路径就统一走 Resolve-ToolLaunchArguments（--app + 专属 --user-data-dir），
        # 不再依赖下面 elseif 兜底分支「碰巧」带上隔离参数。
        if ($step.Action -eq 'Launch' -and (Test-SlotIsWebApp -Tool $toolCfg -ToolId $ToolId)) {
            $resolvedArgs = Resolve-ToolLaunchArguments -Config $Config -ToolId $ToolId -BaseArguments ([string]$step.Arguments)
            $step | Add-Member -NotePropertyName Arguments -NotePropertyValue $resolvedArgs -Force
        }
        Start-PlannedProcess -PlanStep $step
        $didStage1Launch = $true
    } elseif ($ToolId -ne 'antigravity' -and -not [string]::IsNullOrWhiteSpace([string]$toolCfg.ExePath) -and (Test-Path -LiteralPath ([string]$toolCfg.ExePath))) {
        $wakeStep = [PSCustomObject]@{ ToolId = $ToolId; Action = 'Launch'; FilePath = [string]$toolCfg.ExePath; Arguments = (Resolve-ToolLaunchArguments -Config $Config -ToolId $ToolId -BaseArguments ([string]$toolCfg.Arguments)) }
        Start-PlannedProcess -PlanStep $wakeStep
        $didStage1Launch = $true
    }

    # Step B: True responsiveness probe + repaint/activate
    if ($didStage1Launch) {
        $w1 = Wait-ToolWindowsReady -Config $Config -TargetToolIds @($ToolId) -TimeoutMs $ShortWaitMs
        $found1 = Select-ToolWindow -ToolId $ToolId -ToolConfig $toolCfg -Windows $w1
        if ($null -ne $found1) {
            $fh1 = [IntPtr]$found1.Hwnd
            if ([Workbench.Native.Win32Api]::IsWindowHealthyPresent($fh1) -and [Workbench.Native.Win32Api]::IsWindowResponsive($fh1, 500)) {
                [void][Workbench.Native.Win32Api]::ForceRepaintAndActivate($fh1)
                return [PSCustomObject]@{ ToolId = $ToolId; Launched = $true; Stage = 'Stage1NativeWake'; Detail = 'Native wake verified healthy and responsive'; Hwnd = $fh1; CleanedPids = @() }
            }
        }
    }

    # Step C: Safe ghost process lock cleanup (standalone desktop clients only, never shared browsers or Antigravity)
    $cleaned = @(Invoke-GhostProcessCleanup -ToolId $ToolId -ToolConfig $toolCfg -LogPath $LogPath)
    if ($cleaned.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace([string]$toolCfg.ExePath) -and (Test-Path -LiteralPath ([string]$toolCfg.ExePath))) {
        $coldStep = [PSCustomObject]@{ ToolId = $ToolId; Action = 'Launch'; FilePath = [string]$toolCfg.ExePath; Arguments = (Resolve-ToolLaunchArguments -Config $Config -ToolId $ToolId -BaseArguments ([string]$toolCfg.Arguments)) }
        Start-PlannedProcess -PlanStep $coldStep
        $w2 = Wait-ToolWindowsReady -Config $Config -TargetToolIds @($ToolId) -TimeoutMs $ColdWaitMs
        $found2 = Select-ToolWindow -ToolId $ToolId -ToolConfig $toolCfg -Windows $w2
        $pids = @($cleaned | ForEach-Object { $_.Id })
        if ($null -ne $found2) {
            $fh2 = [IntPtr]$found2.Hwnd
            if ([Workbench.Native.Win32Api]::IsWindowHealthyPresent($fh2) -and [Workbench.Native.Win32Api]::IsWindowResponsive($fh2, 500)) {
                [void][Workbench.Native.Win32Api]::ForceRepaintAndActivate($fh2)
                return [PSCustomObject]@{ ToolId = $ToolId; Launched = $true; Stage = 'Stage3ColdStartAfterCleanup'; Detail = "Cleaned ghost PIDs ($($pids -join ',')) and cold-started"; Hwnd = $fh2; CleanedPids = $pids }
            }
        }
        return [PSCustomObject]@{ ToolId = $ToolId; Launched = $false; Stage = 'Stage3Timeout'; Detail = "Cleaned ghost PIDs ($($pids -join ',')) but window not responsive within ${ColdWaitMs}ms"; Hwnd = [IntPtr]::Zero; CleanedPids = $pids }
    }

    return [PSCustomObject]@{ ToolId = $ToolId; Launched = $didStage1Launch; Stage = 'FallbackDone'; Detail = 'Launch attempted'; Hwnd = [IntPtr]::Zero; CleanedPids = @() }
}

function Get-SlotTargetRect {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)] $WorkArea,
        [int]$SlotIndex,
        [int]$TopBarHeight = 0,
        [int]$ZoomedSlot = -1
    )
    $paneGapPx = if ($Config.PSObject.Properties['PaneGapPx']) { [Math]::Max(0, [int]$Config.PaneGapPx) } else { 0 }
    $stagePaddingPx = if ($Config.PSObject.Properties['StagePaddingPx']) { [Math]::Max(0, [int]$Config.StagePaddingPx) } else { 0 }
    if ($ZoomedSlot -ge 0 -and $ZoomedSlot -eq $SlotIndex) {
        return (Get-ZoomedPaneRect -WorkArea $WorkArea -TopBarHeight $TopBarHeight -StagePaddingPx $stagePaddingPx)
    }
    $gridSplitX = if ($Config.PSObject.Properties['GridSplitX']) { [double]$Config.GridSplitX } else { 0.50 }
    $gridSplitY = if ($Config.PSObject.Properties['GridSplitY']) { [double]$Config.GridSplitY } else { 0.50 }
    $totalSlotsForRect = 4
    try { $totalSlotsForRect = [Math]::Max(4, @(Get-ActiveSlotOrder -Config $Config).Count) } catch { $totalSlotsForRect = 4 }
    $rects = @(Get-WorkbenchLayoutRects -WorkArea $WorkArea -Mode $Config.Mode -PrimaryRatio ([double]$Config.PrimaryRatio) -GridSplitX $gridSplitX -GridSplitY $gridSplitY -TopBarHeight $TopBarHeight -PaneGapPx $paneGapPx -StagePaddingPx $stagePaddingPx -TotalSlots $totalSlotsForRect)
    if ($SlotIndex -ge 0 -and $SlotIndex -lt $rects.Count) {
        return $rects[$SlotIndex]
    }
    return $null
}

function Get-SlotRectDeviationPx {
    <#
      实际矩形与目标矩形四条边的最大偏差（像素）。任一参数缺失返回 -1（表示无法测量）。
      参数接受带 Left/Top/Right/Bottom 的对象（WindowInfoDto.WindowRect、布局矩形均可）。
    #>
    param(
        [AllowNull()] $Actual = $null,
        [AllowNull()] $Target = $null
    )
    if ($null -eq $Actual -or $null -eq $Target) { return -1 }
    $max = 0
    foreach ($k in @('Left', 'Top', 'Right', 'Bottom')) {
        if (-not $Actual.PSObject.Properties[$k] -or -not $Target.PSObject.Properties[$k]) { return -1 }
        $delta = [Math]::Abs([int]$Actual.$k - [int]$Target.$k)
        if ($delta -gt $max) { $max = $delta }
    }
    return $max
}

function Get-AutoAlignBounceDecision {
    <#
      新认领窗口「抗回弹」判定（纯函数，便于进程内测试）：
        - 鼠标左键按下（用户正在拖拽/调整）-> 永不干预；
        - 超出复核窗口（默认 3s）-> 永不干预；
        - 偏差未超容差且未最大化 -> 不动（零刷屏）；
        - 否则在 +800ms / +2000ms 两个检查点上出手，CheckpointMs 表明触发点。
      调用方需自行记录每个 (slot, checkpoint) 是否已处理，保证同一检查点只修一次。
    #>
    param(
        [int]$ClaimAgeMs = 0,
        [int]$DeviationPx = -1,
        [bool]$IsMaximized = $false,
        [bool]$LmbDown = $false,
        [int]$WindowMs = 3000,
        [int]$TolerancePx = 8,
        [int[]]$CheckpointsMs = @(800, 2000)
    )
    if ($LmbDown) { return [PSCustomObject]@{ Action = 'Skip'; Reason = 'mouse-down'; CheckpointMs = 0 } }
    if ($WindowMs -le 0) { $WindowMs = 3000 }
    if ($ClaimAgeMs -le 0 -or $ClaimAgeMs -gt $WindowMs) { return [PSCustomObject]@{ Action = 'Skip'; Reason = 'outside-window'; CheckpointMs = 0 } }
    $needsFix = $IsMaximized -or ($DeviationPx -ge 0 -and $DeviationPx -gt $TolerancePx)
    if (-not $needsFix) { return [PSCustomObject]@{ Action = 'Skip'; Reason = 'in-tolerance'; CheckpointMs = 0 } }
    $checkpoint = 0
    foreach ($cp in @($CheckpointsMs)) {
        $v = [int]$cp
        if ($v -gt 0 -and $ClaimAgeMs -ge $v -and $v -gt $checkpoint) { $checkpoint = $v }
    }
    if ($checkpoint -le 0) { return [PSCustomObject]@{ Action = 'Skip'; Reason = 'before-first-checkpoint'; CheckpointMs = 0 } }
    $reason = if ($IsMaximized) { 'maximized' } else { 'offset' }
    return [PSCustomObject]@{ Action = 'Realign'; Reason = $reason; CheckpointMs = $checkpoint }
}

function Get-SettleTerminalFixPlan {
    <#
      护航期 all-slots-ready 终态收口：只挑真正需要修的槽位（偏差 > 容差 / 被底板遮挡 / 仍最大化）。
      零偏差时返回空数组 -> 调用方静默跳过，不刷屏。
      Items 元素约定：@{ Index; DeviationPx; Occluded; IsMaximized }
    #>
    param(
        [AllowNull()][array]$Items = @(),
        [int]$TolerancePx = 8
    )
    $fix = @()
    foreach ($it in @($Items)) {
        if ($null -eq $it) { continue }
        $idx = -1
        try { $idx = [int]$it.Index } catch { $idx = -1 }
        if ($idx -lt 0) { continue }
        $dev = -1
        try { $dev = [int]$it.DeviationPx } catch { $dev = -1 }
        $occluded = $false
        try { if ($null -ne $it.Occluded) { $occluded = [bool]$it.Occluded } } catch { $occluded = $false }
        $zoomed = $false
        try { if ($null -ne $it.IsMaximized) { $zoomed = [bool]$it.IsMaximized } } catch { $zoomed = $false }
        if ($zoomed -or $occluded -or ($dev -gt $TolerancePx)) { $fix += $idx }
    }
    return @($fix)
}

function Invoke-SingleSlotAlign {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)] [int]$SlotIndex,
        [Parameter(Mandatory = $true)] [IntPtr]$Hwnd,
        [int]$TopBarHeight = 0,
        [int]$ZoomedSlot = -1,
        [IntPtr]$TopBarHwnd = [IntPtr]::Zero,
        [IntPtr]$BackdropHwnd = [IntPtr]::Zero,
        [IntPtr[]]$ManagedHwnds = @(),
        $CustomWorkArea = $null
    )
    Initialize-Win32Native
    if ($Hwnd -eq [IntPtr]::Zero -or -not [Workbench.Native.Win32Api]::IsWindow($Hwnd)) {
        return $null
    }
    $wa = if ($null -ne $CustomWorkArea) { $CustomWorkArea } else { ([Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()).WorkArea }
    $rect = Get-SlotTargetRect -Config $Config -WorkArea $wa -SlotIndex $SlotIndex -TopBarHeight $TopBarHeight -ZoomedSlot $ZoomedSlot
    if ($null -eq $rect -or ($rect.PSObject.Properties['IsHidden'] -and [bool]$rect.IsHidden)) {
        return $null
    }

    $paneTopBound = [int]$wa.Top + [Math]::Max(0, $TopBarHeight)
    $paneBottomBound = [int]$wa.Bottom
    $stagePaddingPx = if ($Config.PSObject.Properties['StagePaddingPx']) { [Math]::Max(0, [int]$Config.StagePaddingPx) } else { 0 }
    $bottomEdgeTarget = $paneBottomBound - $stagePaddingPx

    $move = [Workbench.Native.Win32Api]::MoveWindowExact($Hwnd, $rect.Left, $rect.Top, $rect.Right, $rect.Bottom, $paneTopBound, $paneBottomBound)
    $actualDwm = $move.ActualDwmFrame
    if ($null -ne $actualDwm -and [int]$rect.Bottom -eq $bottomEdgeTarget) {
        $gapBottom = $bottomEdgeTarget - [int]$actualDwm.Bottom
        if ($gapBottom -gt 0 -and $gapBottom -le 24) {
            $actualDwm = [Workbench.Native.Win32Api]::NudgeBottomEdgeTo($Hwnd, $bottomEdgeTarget)
        }
    }
    if ($TopBarHwnd -ne [IntPtr]::Zero) {
        # 关键：组里必须包含刚认领的窗口，否则 BringGroupToFront 会把它当"非组成员"跳过，
        # 底板反而被插到它上面 -> 顶栏显示在线、屏幕上却只看到底板。
        $arr = @(if ($null -ne $ManagedHwnds) { $ManagedHwnds } else { @() })
        $arr = @($arr | Where-Object { $null -ne $_ -and [IntPtr]$_ -ne [IntPtr]::Zero })
        if ($arr -notcontains $Hwnd) { $arr = @($arr) + $Hwnd }
        [Workbench.Native.Win32Api]::BringGroupToFront($TopBarHwnd, [IntPtr[]]$arr, $Hwnd, $BackdropHwnd, $false)
    }
    return [PSCustomObject]@{
        Hwnd       = $Hwnd
        TargetRect = $rect
        ActualDwm  = $actualDwm
    }
}

function Invoke-SingleToolLaunch {
    param(
        [Parameter(Mandatory = $true)] $Config,
        [Parameter(Mandatory = $true)] [string]$ToolId,
        [int]$WaitWindowTimeoutMs = 8000,
        [string]$LogPath = '',
        [AllowNull()][hashtable]$ExternalLaunchStates = $null,
        [bool]$AllowNativeFallback = $false,
        [AllowNull()][scriptblock]$EnhancedProbe = $null,
        [AllowNull()][scriptblock]$LauncherExistsResolver = $null,
        [AllowNull()][scriptblock]$StartOnOpenResolver = $null,
        [AllowNull()][scriptblock]$TargetBusyResolver = $null,
        [AllowNull()][scriptblock]$LaunchAction = $null,
        [AllowNull()][scriptblock]$ActivateManagerAction = $null,
        [AllowNull()][array]$CustomWindows = $null,
        [AllowNull()][string[]]$RunningProcessNames = $null
    )

    return Invoke-SmartSlotCall `
        -Config $Config `
        -ToolId $ToolId `
        -ShortWaitMs ([Math]::Min(2800, $WaitWindowTimeoutMs)) `
        -ColdWaitMs $WaitWindowTimeoutMs `
        -LogPath $LogPath `
        -ExternalLaunchStates $ExternalLaunchStates `
        -AllowNativeFallback $AllowNativeFallback `
        -EnhancedProbe $EnhancedProbe `
        -LauncherExistsResolver $LauncherExistsResolver `
        -StartOnOpenResolver $StartOnOpenResolver `
        -TargetBusyResolver $TargetBusyResolver `
        -LaunchAction $LaunchAction `
        -ActivateManagerAction $ActivateManagerAction `
        -CustomWindows $CustomWindows `
        -RunningProcessNames $RunningProcessNames
}

function Get-ManagedWindowHandles {
    param(
        [Parameter(Mandatory = $true)] $Config,
        $CustomWindows = $null
    )
    Initialize-Win32Native
    $windows = if ($null -ne $CustomWindows) { @($CustomWindows) } else { @([Workbench.Native.Win32Api]::EnumVisibleWindows()) }
    $slotOrder = Get-ActiveSlotOrder -Config $Config
    $hwnds = @()
    foreach ($tid in $slotOrder) {
        $win = Select-ToolWindow -ToolId $tid -ToolConfig $Config.Tools.$tid -Windows $windows
        if ($null -ne $win -and $win.Hwnd -ne [IntPtr]::Zero) {
            $hwnds += [IntPtr]$win.Hwnd
        }
    }
    return $hwnds
}

function Split-ModeHiddenHwndsForNextMode {
    <#
      切换布局模式前，把 ModeHiddenHwnds 拆分为 ToRestore（新布局变为可见，需要复原）与 StayHidden（新布局仍为替补隐藏，保持最小化避免 SW_RESTORE+SW_MINIMIZE 抖动白屏）。
    #>
    param(
        [AllowEmptyCollection()][AllowNull()][IntPtr[]]$ModeHiddenHwnds = @(),
        [AllowEmptyCollection()][AllowNull()][string[]]$PrevSlotOrder = @(),
        [AllowEmptyCollection()][AllowNull()][IntPtr[]]$PrevSlotHwnds = @(),
        [AllowEmptyCollection()][AllowNull()][string[]]$NextSlotOrder = @(),
        [int]$NextModeCapacity = 4,
        [AllowNull()][hashtable]$KnownToolHwnds = $null
    )

    $nextHiddenTools = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    if ($null -ne $NextSlotOrder) {
        $cap = [Math]::Max(0, $NextModeCapacity)
        for ($ni = $cap; $ni -lt @($NextSlotOrder).Count; $ni++) {
            $nt = [string]$NextSlotOrder[$ni]
            if (-not [string]::IsNullOrWhiteSpace($nt)) { [void]$nextHiddenTools.Add($nt) }
        }
    }

    $hwndToToolId = @{}
    if ($null -ne $PrevSlotOrder -and $null -ne $PrevSlotHwnds) {
        $pairCount = [Math]::Min(@($PrevSlotOrder).Count, @($PrevSlotHwnds).Count)
        for ($pi = 0; $pi -lt $pairCount; $pi++) {
            $ph = ConvertTo-SafeWindowHandle -Value $PrevSlotHwnds[$pi]
            $ptid = [string]$PrevSlotOrder[$pi]
            if ($ph -ne [IntPtr]::Zero -and -not [string]::IsNullOrWhiteSpace($ptid)) {
                $hwndToToolId[[int64]$ph] = $ptid
            }
        }
    }
    if ($null -ne $KnownToolHwnds) {
        foreach ($kt in @($KnownToolHwnds.Keys)) {
            $kh = ConvertTo-SafeWindowHandle -Value $KnownToolHwnds[$kt]
            if ($kh -ne [IntPtr]::Zero -and -not [string]::IsNullOrWhiteSpace([string]$kt)) {
                $k64 = [int64]$kh
                if (-not $hwndToToolId.ContainsKey($k64)) { $hwndToToolId[$k64] = [string]$kt }
            }
        }
    }

    $toRestore = @()
    $stayHidden = @()
    $seen = New-Object 'System.Collections.Generic.HashSet[Int64]'
    if ($null -ne $ModeHiddenHwnds) {
        foreach ($rawH in @($ModeHiddenHwnds)) {
            $mh = ConvertTo-SafeWindowHandle -Value $rawH
            if ($mh -eq [IntPtr]::Zero) { continue }
            $k64 = [int64]$mh
            if (-not $seen.Add($k64)) { continue }
            if ($hwndToToolId.ContainsKey($k64) -and $nextHiddenTools.Contains([string]$hwndToToolId[$k64])) {
                $stayHidden += $mh
            } else {
                $toRestore += $mh
            }
        }
    }

    return [PSCustomObject]@{
        ToRestore  = [IntPtr[]]@($toRestore)
        StayHidden = [IntPtr[]]@($stayHidden)
    }
}
