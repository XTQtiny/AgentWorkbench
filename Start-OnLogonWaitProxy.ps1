#requires -Version 5.1
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'config.json'),
    [int]$MaxWaitSeconds = 60,
    [int]$PollIntervalSeconds = 3,
    [switch]$DryRun
)

Set-StrictMode -Version Latest

. (Join-Path $PSScriptRoot 'src\ConfigManager.ps1')
. (Join-Path $PSScriptRoot 'src\WindowController.ps1')

$cfg = Read-WorkbenchConfig -Path $ConfigPath
$logPath = Join-Path (Split-Path -Parent $ConfigPath) 'workbench.log'
$exePath = Join-Path $PSScriptRoot 'Workbench.exe'
$psEntry = Join-Path $PSScriptRoot 'Start-Workbench.ps1'

# 开箱兜底：没有任何启用槽位开启 UseProxyGate 时，绝不白等 60 秒代理
$needsProxy = $false
try {
    foreach ($tidGate in @(Get-ActiveSlotOrder -Config $cfg)) {
        if (-not $cfg.Tools.PSObject.Properties[$tidGate]) { continue }
        $toolGate = $cfg.Tools.$tidGate
        if ($toolGate.PSObject.Properties['UseProxyGate'] -and [bool]$toolGate.UseProxyGate) { $needsProxy = $true; break }
    }
} catch { $needsProxy = $false }

$pgReady = $false
$lastResult = $null
$skipped = $false
$deadline = (Get-Date).AddSeconds([Math]::Max(0, $MaxWaitSeconds))
$sleepMs = [Math]::Max(200, $PollIntervalSeconds * 1000)

if (-not $needsProxy) {
    $skipped = $true
} else {
    do {
        try {
            $lastResult = Invoke-ProxyGateCheck -Config $cfg
            if ($null -ne $lastResult -and [bool]$lastResult.Success) {
                $pgReady = $true
                break
            }
        } catch { }
        if ((Get-Date) -ge $deadline) { break }
        [System.Threading.Thread]::Sleep($sleepMs)
    } while ((Get-Date) -lt $deadline)
}

$pgExit = if ($null -ne $lastResult) { [string]$lastResult.ExitIp } else { '' }
try {
    $line = "$(Get-Date -Format 'o') [Start-OnLogonWaitProxy] ProxyReady=$pgReady ExitIp=$pgExit MaxWait=${MaxWaitSeconds}s SkippedNoProxy=$skipped"
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
} catch { }

$launchTarget = if (Test-Path -LiteralPath $exePath) { $exePath } else { $psEntry }
if (-not $DryRun) {
    if (Test-Path -LiteralPath $exePath) {
        Start-Process -FilePath $exePath -WorkingDirectory $PSScriptRoot | Out-Null
    } else {
        # 绝对路径 + 引号包裹：路径含空格也能拉起，且不受 PATH 劫持
        $sysPs = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        if (-not (Test-Path -LiteralPath $sysPs)) { $sysPs = 'powershell.exe' }
        Start-Process -FilePath $sysPs -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', ('"' + $psEntry + '"')) -WorkingDirectory $PSScriptRoot -WindowStyle Hidden | Out-Null
    }
}

[PSCustomObject]@{
    ProxyReady   = $pgReady
    ExitIp       = $pgExit
    LaunchTarget = $launchTarget
    DryRun       = [bool]$DryRun
    Skipped      = [bool]$skipped
    NeedsProxy   = [bool]$needsProxy
}
