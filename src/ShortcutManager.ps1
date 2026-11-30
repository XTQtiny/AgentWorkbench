#requires -Version 5.1
Set-StrictMode -Version Latest

function Get-WorkbenchDesktopPaths {
    <#
      返回「真实桌面」及其它可能承载快捷方式的桌面目录（去重、保持顺序）：
        1) [Environment]::GetFolderPath('Desktop')  ← 兼容 OneDrive/组策略重定向
        2) %USERPROFILE%\Desktop（旧式本地桌面）
        3) OneDrive 桌面（英文/中文目录名）
        4) C:\Users\Public\Desktop（公共桌面）
    #>
    param([AllowNull()][string[]]$Extra = @())
    $list = New-Object System.Collections.ArrayList
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $add = {
        param([string]$p)
        if ([string]::IsNullOrWhiteSpace($p)) { return }
        try { $p = [System.Environment]::ExpandEnvironmentVariables($p) } catch { }
        if ([string]::IsNullOrWhiteSpace($p)) { return }
        if ($seen.Add($p)) { [void]$list.Add($p) }
    }
    try { & $add ([Environment]::GetFolderPath('Desktop')) } catch { }
    try { & $add (Join-Path $env:USERPROFILE 'Desktop') } catch { }
    if (-not [string]::IsNullOrWhiteSpace($env:OneDrive)) {
        try { & $add (Join-Path $env:OneDrive 'Desktop') } catch { }
        try { & $add (Join-Path $env:OneDrive '桌面') } catch { }
    }
    try {
        $pub = [Environment]::GetFolderPath('CommonDesktopDirectory')
        if ([string]::IsNullOrWhiteSpace($pub)) { $pub = (Join-Path $env:PUBLIC 'Desktop') }
        & $add $pub
    } catch { }
    foreach ($e in @($Extra)) { & $add $e }
    return @($list)
}

function Invoke-ShellNotify {
    <#
      通知资源管理器刷新图标/名称缓存，避免重命名后桌面仍显示旧快捷方式。
    #>
    param(
        [AllowNull()][string[]]$Paths = @(),
        [AllowNull()][string[]]$EvictPaths = @()
    )
    try {
        if (-not ('WorkbenchShellNotify' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class WorkbenchShellNotify
{
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern void SHChangeNotify(int eventId, uint flags, IntPtr item1, IntPtr item2);

    public static void UpdateItem(string path)
    {
        if (string.IsNullOrEmpty(path)) return;
        IntPtr p = Marshal.StringToHGlobalUni(path);
        try { SHChangeNotify(0x2000, 0x0005, p, IntPtr.Zero); }
        finally { Marshal.FreeHGlobal(p); }
    }

    public static void Evict(string path)
    {
        if (string.IsNullOrEmpty(path)) return;
        IntPtr p = Marshal.StringToHGlobalUni(path);
        try { SHChangeNotify(0x00000004, 0x0005, p, IntPtr.Zero); }
        finally { Marshal.FreeHGlobal(p); }
    }

    public static void AssocChanged()
    {
        SHChangeNotify(0x08000000, 0x0000, IntPtr.Zero, IntPtr.Zero);
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindow(string cls, string win);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindowEx(IntPtr parent, IntPtr child, string cls, string win);
    [DllImport("user32.dll")]
    private static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam, uint flags, uint timeout, out IntPtr result);

    // 让桌面立即重新枚举图标（等价 F5），用于清掉重命名后的幽灵图标
    public static void RefreshDesktop()
    {
        IntPtr result;
        IntPtr progman = FindWindow("Progman", null);
        if (progman != IntPtr.Zero)
        {
            IntPtr defView = FindWindowEx(progman, IntPtr.Zero, "SHELLDLL_DefView", null);
            if (defView != IntPtr.Zero)
            {
                SendMessageTimeout(defView, 0x0111, (IntPtr)0x7103, IntPtr.Zero, 0x0002, 800, out result);
                return;
            }
        }
        IntPtr worker = IntPtr.Zero;
        while (true)
        {
            worker = FindWindowEx(IntPtr.Zero, worker, "WorkerW", null);
            if (worker == IntPtr.Zero) break;
            IntPtr dv = FindWindowEx(worker, IntPtr.Zero, "SHELLDLL_DefView", null);
            if (dv != IntPtr.Zero)
            {
                SendMessageTimeout(dv, 0x0111, (IntPtr)0x7103, IntPtr.Zero, 0x0002, 800, out result);
                return;
            }
        }
    }
}
'@ -ErrorAction Stop | Out-Null
        }
        foreach ($p in @($Paths)) {
            if ([string]::IsNullOrWhiteSpace($p)) { continue }
            try { [WorkbenchShellNotify]::UpdateItem($p) } catch { }
        }
        # 让资源管理器丢弃「已不存在」的旧条目（清理残留图标/名称缓存）
        foreach ($p in @($EvictPaths)) {
            if ([string]::IsNullOrWhiteSpace($p)) { continue }
            try { [WorkbenchShellNotify]::Evict($p) } catch { }
        }
        try { [WorkbenchShellNotify]::AssocChanged() } catch { }
        try {
            $init = Join-Path $env:WINDIR 'System32\ie4uinit.exe'
            if (Test-Path -LiteralPath $init) { Start-Process -FilePath $init -ArgumentList '-show' -WindowStyle Hidden -ErrorAction SilentlyContinue | Out-Null }
        } catch { }
        try { [WorkbenchShellNotify]::RefreshDesktop() } catch { }
    } catch { }
}

function Update-WorkbenchDesktopShortcut {
    <#
      1) 清理指向旧 AiQuadWorkbench.exe（或已失效）的快捷方式：用户真实桌面 + 公共桌面 + OneDrive 桌面
      2) 在真实桌面确保存在 <AppDisplayName>.lnk，指向 Workbench.exe，工作目录=项目根，图标=Workbench.exe
      3) 通知资源管理器刷新，避免旧图标残留
      返回每个动作的真实结果，便于日志与测试断言。
    #>
    param(
        [string]$DisplayName = 'Agent工作台',
        [string]$ExePath = '',
        [string]$RootDir = '',
        [string]$DesktopPath = '',
        [AllowNull()][string[]]$SearchPaths = @(),
        [string]$OldExeName = 'AiQuadWorkbench.exe',
        [string]$LogPath = ''
    )
    $display = if ([string]::IsNullOrWhiteSpace($DisplayName)) { 'Agent工作台' } else { $DisplayName.Trim() }
    $primary = $DesktopPath
    if ([string]::IsNullOrWhiteSpace($primary)) { $primary = [Environment]::GetFolderPath('Desktop') }
    if ([string]::IsNullOrWhiteSpace($primary)) { $primary = Join-Path $env:USERPROFILE 'Desktop' }
    $search = @(if (@($SearchPaths).Count -gt 0) { $SearchPaths } else { Get-WorkbenchDesktopPaths })

    $results = @()
    $removed = @()
    $wantName = $display + '.lnk'
    # 文件名消毒：AppDisplayName 由用户自由填写，含 \ / : * ? " < > | 时 Join-Path 可能跑出桌面目录
    $safeName = [string]$wantName
    foreach ($badCh in [System.IO.Path]::GetInvalidFileNameChars()) { $safeName = $safeName.Replace([string]$badCh, '_') }
    $safeName = ($safeName -replace '[\x00-\x1F]', '').Trim().TrimEnd('.')
    if ([string]::IsNullOrWhiteSpace($safeName)) { $safeName = 'Agent工作台.lnk' }
    $primaryLnk = Join-Path $primary $safeName
    # 路径穿越防线：最终 lnk 必须严格位于 primary 目录内
    try {
        $primaryFull = [System.IO.Path]::GetFullPath($primary).TrimEnd('\')
        $lnkFull = [System.IO.Path]::GetFullPath($primaryLnk)
        if (-not $lnkFull.StartsWith($primaryFull + '\', [StringComparison]::OrdinalIgnoreCase)) {
            $safeName = 'Agent工作台.lnk'
            $primaryLnk = Join-Path $primary $safeName
        }
    } catch { }

    $ws = $null
    try { $ws = New-Object -ComObject WScript.Shell } catch { return @() }

    # ── 1) 清理旧/失效快捷方式 ────────────────────────────
    # 收窄到「本项目已知旧名」，绝不用泛化的 Workbench 误删无关软件
    # （例如 MySQL Workbench / Amazon WorkBench 的失效快捷方式必须保留）。
    # 额外允许：目标路径落在本仓库目录内（$RootDir）的失效 .lnk —— 那一定是本项目的产物。
    $stalePattern = '(?i)(四宫格|AiQuad|Agent工作台)'
    $rootDirNorm = if ([string]::IsNullOrWhiteSpace($RootDir)) { '' } else { $RootDir.TrimEnd('\') }
    foreach ($dir in $search) {
        if ([string]::IsNullOrWhiteSpace($dir) -or -not (Test-Path -LiteralPath $dir)) { continue }
        foreach ($lnk in @(Get-ChildItem -LiteralPath $dir -Filter '*.lnk' -ErrorAction SilentlyContinue)) {
            try {
                $sc = $ws.CreateShortcut($lnk.FullName)
                $target = [string]$sc.TargetPath
                $base = if ([string]::IsNullOrWhiteSpace($target)) { '' } else { [System.IO.Path]::GetFileName($target) }
                $isOld = (-not [string]::IsNullOrWhiteSpace($OldExeName)) -and ($base -eq $OldExeName)
                # 预筛：只有「名字像本项目」或「目标落在仓库目录内」才去做 Test-Path。
                # 离线 UNC / 已拔盘的目标路径上 Test-Path 会卡住十几秒，足以拖死启动。
                $nameSuspect = ($lnk.BaseName -match $stalePattern)
                $targetInRoot = $false
                if (-not [string]::IsNullOrWhiteSpace($rootDirNorm) -and -not [string]::IsNullOrWhiteSpace($target)) {
                    $targetInRoot = $target.StartsWith($rootDirNorm + '\', [StringComparison]::OrdinalIgnoreCase)
                }
                $deadTarget = $false
                if ($nameSuspect -or $targetInRoot) {
                    if (-not [string]::IsNullOrWhiteSpace($target)) {
                        $deadTarget = -not (Test-Path -LiteralPath $target)
                    }
                }
                $isDeadOurLnk = $deadTarget -and ($nameSuspect -or $targetInRoot)
                $isSameTarget = ([string]$lnk.FullName -eq [string]$primaryLnk)
                if (($isOld -or $isDeadOurLnk) -and -not $isSameTarget) {
                    Remove-Item -LiteralPath $lnk.FullName -Force -ErrorAction Stop
                    $removed += $lnk.FullName
                    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
                        $msg = "{0} [ShortcutCleanup] removed={1} target={2}" -f (Get-Date).ToString('o'), $lnk.FullName, $target
                        try { [System.IO.File]::AppendAllText($LogPath, $msg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false))) } catch { }
                    }
                }
            } catch { }
        }
    }

    # ── 2) 在真实桌面确保新快捷方式 ───────────────────────
    $created = $false
    $retargeted = $false
    if (-not [string]::IsNullOrWhiteSpace($ExePath) -and (Test-Path -LiteralPath $ExePath)) {
        if (-not (Test-Path -LiteralPath $primary)) {
            try { New-Item -ItemType Directory -Path $primary -Force | Out-Null } catch { }
        }
        try {
            $exists = Test-Path -LiteralPath $primaryLnk
            $sc = $ws.CreateShortcut($primaryLnk)
            $changed = $false
            if ([string]$sc.TargetPath -ne $ExePath) { $sc.TargetPath = $ExePath; $changed = $true }
            if (-not [string]::IsNullOrWhiteSpace($RootDir) -and (Test-Path -LiteralPath $RootDir) -and [string]$sc.WorkingDirectory -ne $RootDir) {
                $sc.WorkingDirectory = $RootDir; $changed = $true
            }
            $iconWant = $ExePath + ',0'
            if ([string]$sc.IconLocation -ne $iconWant) { $sc.IconLocation = $iconWant; $changed = $true }
            $sc.Description = ''
            if ($changed -or -not $exists) { $sc.Save() }
            $created = (-not $exists) -and (Test-Path -LiteralPath $primaryLnk)
            $retargeted = $exists -and $changed
        } catch { }
    }

    # ── 3) 结果 + 资源管理器刷新 ──────────────────────────
    $final = $null
    if (Test-Path -LiteralPath $primaryLnk) {
        try {
            $scFinal = $ws.CreateShortcut($primaryLnk)
            $final = [PSCustomObject]@{
                Path             = $primaryLnk
                TargetPath       = [string]$scFinal.TargetPath
                WorkingDirectory = [string]$scFinal.WorkingDirectory
                IconLocation     = [string]$scFinal.IconLocation
            }
        } catch { }
    }
    $results += [PSCustomObject]@{
        DesktopPath = $primary
        Shortcut    = $primaryLnk
        Exists      = (Test-Path -LiteralPath $primaryLnk)
        Created     = $created
        Retargeted  = $retargeted
        Removed     = @($removed)
        Final       = $final
        SearchPaths = @($search)
    }
    $legacyNames = @('AI四宫格工作台.lnk', 'AiQuadWorkbench.lnk', 'AI工作台.lnk', '工作台.lnk')
    $evict = @()
    foreach ($ln in $legacyNames) {
        $cand = Join-Path $primary $ln
        if ($cand -ne $primaryLnk) { $evict += $cand }
    }
    Invoke-ShellNotify -Paths (@($removed) + @($primaryLnk)) -EvictPaths $evict
    if (-not [string]::IsNullOrWhiteSpace($LogPath)) {
        $msg = "{0} [ShortcutEnsure] desktop={1} lnk={2} exists={3} created={4} retargeted={5} removed={6}" -f (Get-Date).ToString('o'), $primary, $primaryLnk, (Test-Path -LiteralPath $primaryLnk), $created, $retargeted, (@($removed).Count)
        try { [System.IO.File]::AppendAllText($LogPath, $msg + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false))) } catch { }
    }
    return @($results)
}