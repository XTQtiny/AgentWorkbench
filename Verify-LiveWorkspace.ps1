#requires -Version 5.1
<#
  真机一键验收脚本（请在您的真实交互桌面 PowerShell 中运行）：
  1. 检查 ProxyGate 闸门健康度
  2. 验证 Antigravity 已运行时不会误调 ProxyGate
  3. 扣除顶部 32px DIP 总控条高度后，实机应用 2x2 与 1大3小 排版并输出 DWMWA_EXTENDED_FRAME_BOUNDS
  4. 执行一次“Gemini 网页版与主格互换”，验证坐标变化
#>
param(
    [switch]$LaunchMissing,
    [switch]$CaptureScreenshots
)

Set-StrictMode -Version Latest
$root = $PSScriptRoot
. (Join-Path $root 'src\WindowController.ps1')
Initialize-Win32Native

$cfgPath = Join-Path $root 'config.json'
$cfg = Read-WorkbenchConfig -Path $cfgPath
$metrics = [Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()
$barPx = [int][Math]::Round([int]$cfg.TopBarHeightDip * $metrics.Scale)

Write-Host "=== 1. ProxyGate 健康自检 ==="
$pg = Invoke-ProxyGateCheck -Config $cfg
Write-Host ("Success={0} ExitCode={1} ExitIP={2} Mode={3} Raw={4}" -f $pg.Success, $pg.ExitCode, $pg.ExitIp, $pg.Mode, $pg.RawOutput)

Write-Host "`n=== 2. 启动计划与 ProxyGate 防误触检查 ==="
$wins = @([Workbench.Native.Win32Api]::EnumVisibleWindows())
$procs = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
$plan = Get-LaunchPlan -Config $cfg -Windows $wins -RunningProcessNames $procs
$plan | Select-Object ToolId, Action, Reason | Format-Table -AutoSize

Write-Host "`n=== 3. 应用 2x2 均分四宫格（已扣除顶部总控条 ${barPx}px）==="
$cfg.Mode = 'Grid2x2'
$res2x2 = Invoke-WorkbenchAlign -Config $cfg -LaunchMissing:$LaunchMissing -TopBarHeight $barPx
$res2x2.Slots | ForEach-Object {
    $d = $_.ActualDwm
    $dwmStr = if ($d) { "($($d.Left),$($d.Top),$($d.Right),$($d.Bottom))" } else { 'N/A' }
    [PSCustomObject]@{ Slot = $_.SlotLabel; Tool = $_.DisplayName; Status = $_.Status; Target = "($($_.TargetRect.Left),$($_.TargetRect.Top),$($_.TargetRect.Right),$($_.TargetRect.Bottom))"; DWM = $dwmStr }
} | Format-Table -AutoSize

if ($CaptureScreenshots) {
    $wa = $res2x2.WorkArea
    $shot1 = Join-Path $root 'live_2x2.png'
    [Workbench.Native.Win32Api]::CaptureRegion($wa.Left, $wa.Top, ($wa.Right - $wa.Left), ($wa.Bottom - $wa.Top), $shot1)
    Write-Host "Saved screenshot: $shot1"
}

Start-Sleep -Milliseconds 500
Write-Host "`n=== 4. 应用 1大3小主力模式 ==="
$cfg.Mode = 'Focus1Plus2'
$res1p3 = Invoke-WorkbenchAlign -Config $cfg -LaunchMissing:$false -TopBarHeight $barPx
$res1p3.Slots | ForEach-Object {
    $d = $_.ActualDwm
    $dwmStr = if ($d) { "($($d.Left),$($d.Top),$($d.Right),$($d.Bottom))" } else { 'N/A' }
    [PSCustomObject]@{ Slot = $_.SlotLabel; Tool = $_.DisplayName; Status = $_.Status; Target = "($($_.TargetRect.Left),$($_.TargetRect.Top),$($_.TargetRect.Right),$($_.TargetRect.Bottom))"; DWM = $dwmStr }
} | Format-Table -AutoSize

if ($CaptureScreenshots) {
    $wa = $res1p3.WorkArea
    $shot2 = Join-Path $root 'live_1plus3.png'
    [Workbench.Native.Win32Api]::CaptureRegion($wa.Left, $wa.Top, ($wa.Right - $wa.Left), ($wa.Bottom - $wa.Top), $shot2)
    Write-Host "Saved screenshot: $shot2"
}

Write-Host "`n=== 5. 动态换位（Gemini 网页版 <-> 主格） ==="
$swappedCfg = Promote-SlotToPrimary -Config $cfg -SlotIndex 1
$resSwap = Invoke-WorkbenchAlign -Config $swappedCfg -LaunchMissing:$false -TopBarHeight $barPx
$resSwap.Slots | Select-Object SlotLabel, DisplayName, Status, @{N='DWM';E={ "($($(if ($_.ActualDwm) { $_.ActualDwm.Left } else { 'N/A' })),$($_.ActualDwm.Top),$($(if ($_.ActualDwm) { $_.ActualDwm.Right } else { 'N/A' })),$($_.ActualDwm.Bottom))" }} | Format-Table -AutoSize
