#requires -Version 5.1
param(
    [switch]$Enable,
    [switch]$Disable,
    [switch]$Status,
    [string]$RunKeyPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
    [string]$ValueName = 'Workbench',
    [string[]]$LegacyValueNames = @('AiQuadWorkbench')
)

Set-StrictMode -Version Latest

if ($Enable -and $Disable) {
    throw 'Cannot specify both -Enable and -Disable.'
}

$waitScript = Join-Path $PSScriptRoot 'Start-OnLogonWaitProxy.ps1'
$cmdLine = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$waitScript`""

# 旧键名迁移：仅当旧值存在时删除，避免开机指向已不存在的路径
$migratedFrom = @()
if (Test-Path -LiteralPath $RunKeyPath) {
    foreach ($legacy in @($LegacyValueNames)) {
        if ([string]::IsNullOrWhiteSpace($legacy) -or $legacy -eq $ValueName) { continue }
        $legacyProp = Get-ItemProperty -Path $RunKeyPath -Name $legacy -ErrorAction SilentlyContinue
        if ($null -ne $legacyProp -and $null -ne $legacyProp.PSObject.Properties[$legacy]) {
            Remove-ItemProperty -Path $RunKeyPath -Name $legacy -Force -ErrorAction SilentlyContinue
            $migratedFrom += $legacy
        }
    }
}

if ($Enable) {
    if (-not (Test-Path -LiteralPath $RunKeyPath)) {
        New-Item -Path $RunKeyPath -Force | Out-Null
    }
    Set-ItemProperty -Path $RunKeyPath -Name $ValueName -Value $cmdLine
} elseif ($Disable) {
    if (Test-Path -LiteralPath $RunKeyPath) {
        $existing = Get-ItemProperty -Path $RunKeyPath -Name $ValueName -ErrorAction SilentlyContinue
        if ($null -ne $existing) {
            Remove-ItemProperty -Path $RunKeyPath -Name $ValueName -Force
        }
    }
}

$currentVal = ''
$isEnabled = $false
if (Test-Path -LiteralPath $RunKeyPath) {
    $prop = Get-ItemProperty -Path $RunKeyPath -Name $ValueName -ErrorAction SilentlyContinue
    if ($null -ne $prop -and $prop.PSObject.Properties[$ValueName]) {
        $currentVal = [string]$prop.$ValueName
        $isEnabled = -not [string]::IsNullOrWhiteSpace($currentVal)
    }
}

[PSCustomObject]@{
    Enabled         = $isEnabled
    Status          = $(if ($isEnabled) { 'Enabled' } else { 'Disabled' })
    ValueName       = $ValueName
    RunKeyPath      = $RunKeyPath
    Command         = $currentVal
    LegacyValueNames = @($LegacyValueNames)
    MigratedFrom    = @($migratedFrom)
}
