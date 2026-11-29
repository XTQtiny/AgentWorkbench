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

$pgReady = $false
$lastResult = $null
$deadline = (Get-Date).AddSeconds([Math]::Max(0, $MaxWaitSeconds))
$sleepMs = [Math]::Max(200, $PollIntervalSeconds * 1000)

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

$pgExit = if ($null -ne $lastResult) { [string]$lastResult.ExitIp } else { '' }
try {
    $line = "$(Get-Date -Format 'o') [Start-OnLogonWaitProxy] ProxyReady=$pgReady ExitIp=$pgExit MaxWait=${MaxWaitSeconds}s"
    Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
} catch { }

$launchTarget = if (Test-Path -LiteralPath $exePath) { $exePath } else { $psEntry }
if (-not $DryRun) {
    if (Test-Path -LiteralPath $exePath) {
        Start-Process -FilePath $exePath -WorkingDirectory $PSScriptRoot | Out-Null
    } else {
        Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', $psEntry) -WorkingDirectory $PSScriptRoot -WindowStyle Hidden | Out-Null
    }
}

[PSCustomObject]@{
    ProxyReady   = $pgReady
    ExitIp       = $pgExit
    LaunchTarget = $launchTarget
    DryRun       = [bool]$DryRun
}
