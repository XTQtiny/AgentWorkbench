#requires -Version 5.1
Set-StrictMode -Version Latest

if ([System.Threading.Thread]::CurrentThread.ApartmentState -ne [System.Threading.ApartmentState]::STA) {
    $argsList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argsList -WindowStyle Hidden
    exit 0
}

$mutexName = 'Local\Workbench_SingleInstance'
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, $mutexName, [ref]$createdNew)

if (-not $createdNew) {
    try { $mutex.Dispose() } catch { }
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting('Local\Workbench_WakeEvent')
        [void]$ev.Set()
        $ev.Dispose()
    } catch { }
    exit 0
}

try {
    $srcDir = Join-Path $PSScriptRoot 'src'
    . (Join-Path $srcDir 'WindowController.ps1')
    . (Join-Path $srcDir 'MasterTopBarUI.ps1')
    $bootCfg = Read-WorkbenchConfig -Path (Join-Path $PSScriptRoot 'config.json')
    Initialize-Win32Native -Config $bootCfg
    [void][Workbench.Native.Win32Api]::SetCurrentProcessAppUserModelId('Workbench.MasterTopBar')
    try {
        [void](Update-WorkbenchDesktopShortcut -DisplayName (Get-WorkbenchDisplayName -Config $bootCfg) -ExePath (Join-Path $PSScriptRoot 'Workbench.exe') -RootDir $PSScriptRoot -LogPath (Join-Path $PSScriptRoot 'workbench.log'))
    } catch { }
    Start-MasterTopBarApp -ConfigPath (Join-Path $PSScriptRoot 'config.json')
} finally {
    try { $mutex.ReleaseMutex() } catch { }
    $mutex.Dispose()
}
