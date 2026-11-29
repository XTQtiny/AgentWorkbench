#requires -Version 5.1
<#
  紧急防丢窗恢复脚本：
  当管理器异常崩溃导致 4 个 AI 窗口残留 WS_EX_TOOLWINDOW（任务栏/Alt+Tab 不可见）时，
  运行本脚本立即恢复全部 4 个 AI 窗口的任务栏与 Alt+Tab 正常显示（绝不关闭任何 AI 进程）。
#>
Set-StrictMode -Version Latest
$root = $PSScriptRoot
. (Join-Path $root 'src\WindowController.ps1')
Initialize-Win32Native

$backupPath = Join-Path $root 'exstyle_backup.json'
$restoredCount = 0

if (Test-Path -LiteralPath $backupPath) {
    try {
        $raw = [System.IO.File]::ReadAllText($backupPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($entry in @($raw)) {
            if ($null -eq $entry) { continue }
            $h = [IntPtr]([long]$entry.HwndValue)
            $orig = [long]$entry.OriginalExStyle
            if ([Workbench.Native.Win32Api]::IsWindow($h)) {
                [Workbench.Native.Win32Api]::SetWindowExStyle($h, $orig)
                [void][Workbench.Native.Win32Api]::TrySetWindowCornerPreference($h, 0)
                [void][Workbench.Native.Win32Api]::SetWindowBorderColor($h, [Workbench.Native.Win32Api]::DwmColorDefault)
                [Workbench.Native.Win32Api]::SetWindowMoveResizeLocked($h, $false)
                $restoredCount++
            }
        }
        Remove-Item -LiteralPath $backupPath -Force -ErrorAction SilentlyContinue
    } catch { }
}

# Fallback scan across all 4 managed AI windows to guarantee WS_EX_APPWINDOW, clear WS_EX_TOOLWINDOW & restore default Win11 corners
$cfg = Read-WorkbenchConfig -Path (Join-Path $root 'config.json')
$wins = @([Workbench.Native.Win32Api]::EnumVisibleWindows())
$allTargetWins = @()
foreach ($tid in @('antigravity', 'gemini', 'dsh', 'workbuddy')) {
    $w = Select-ToolWindow -ToolId $tid -ToolConfig $cfg.Tools.$tid -Windows $wins
    if ($null -ne $w -and $w.Hwnd -ne [IntPtr]::Zero) {
        [Workbench.Native.Win32Api]::RestoreNormalAppWindowFlags([IntPtr]$w.Hwnd)
        [void][Workbench.Native.Win32Api]::TrySetWindowCornerPreference([IntPtr]$w.Hwnd, 0)
        [void][Workbench.Native.Win32Api]::SetWindowBorderColor([IntPtr]$w.Hwnd, [Workbench.Native.Win32Api]::DwmColorDefault)
        [Workbench.Native.Win32Api]::SetWindowMoveResizeLocked([IntPtr]$w.Hwnd, $false)
        $allTargetWins += [IntPtr]$w.Hwnd
        $restoredCount++
    }
}

if ($allTargetWins.Count -gt 0) {
    [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]$allTargetWins)
}

Write-Host "已安全恢复 AI 窗口任务栏、Alt+Tab 显示、圆角与最小化状态（处理窗口引用次数: $restoredCount）。"
