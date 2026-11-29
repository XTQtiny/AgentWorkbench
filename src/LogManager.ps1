#requires -Version 5.1
Set-StrictMode -Version Latest

function Invoke-WorkbenchLogRotation {
    <#
      单文件日志轮转：超过 MaxSizeMB 时把 <name>.log 轮转为 <name>.1.log（仅保留 1 份备份）。
      全程 try/catch：文件被短暂占用时直接跳过，绝不阻塞主界面。
      返回是否发生了轮转。
    #>
    param(
        [Parameter(Mandatory = $true)] [string]$Path,
        [int]$MaxSizeMB = 2,
        [bool]$Enabled = $true
    )
    if (-not $Enabled) { return $false }
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $false }
        $info = Get-Item -LiteralPath $Path -ErrorAction Stop
        if ($null -eq $info) { return $false }
        $mb = [Math]::Max(1, [Math]::Min(20, $MaxSizeMB))
        $limit = [long]$mb * 1MB
        if ([long]$info.Length -le $limit) { return $false }
        $backup = [System.IO.Path]::ChangeExtension($Path, '.1.log')
        if (Test-Path -LiteralPath $backup) {
            try { Remove-Item -LiteralPath $backup -Force -ErrorAction Stop } catch { return $false }
        }
        Move-Item -LiteralPath $Path -Destination $backup -Force -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}