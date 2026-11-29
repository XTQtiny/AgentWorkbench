#requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Drawing

function New-RoundedRectPath {
    param([float]$X, [float]$Y, [float]$W, [float]$H, [float]$R)
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = [Math]::Max(1.0, $R * 2.0)
    $d = [Math]::Min($d, [Math]::Min($W, $H))
    $path.AddArc($X, $Y, $d, $d, 180, 90)
    $path.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $path.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90)
    $path.AddArc($X, $Y + $H - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    return $path
}

function Render-WorkbenchBitmap {
    param([int]$Size)
    $bmp = New-Object System.Drawing.Bitmap($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $g.Clear([System.Drawing.Color]::Transparent)

        $pad = [float]([Math]::Max(1.0, $Size * 0.04))
        $outerW = [float]$Size - 2.0 * $pad
        $outerR = [float]([Math]::Max(2.5, $Size * 0.20))

        $bgPath = New-RoundedRectPath -X $pad -Y $pad -W $outerW -H $outerW -R $outerR
        $bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 20, 24, 36))
        $bdPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(255, 58, 70, 102), [float]([Math]::Max(1.0, $Size * 0.045)))
        try {
            $g.FillPath($bgBrush, $bgPath)
            $g.DrawPath($bdPen, $bgPath)
        } finally {
            $bgBrush.Dispose(); $bdPen.Dispose(); $bgPath.Dispose()
        }

        $inset = [float]([Math]::Max(3.0, $Size * 0.17))
        $gap = [float]([Math]::Max(1.5, $Size * 0.09))
        $cell = ([float]$Size - 2.0 * $inset - $gap) / 2.0
        $cellR = [float]([Math]::Max(1.5, $cell * 0.26))

        $quads = @(
            @{ X = $inset;              Y = $inset;              C = [System.Drawing.Color]::FromArgb(255, 59, 130, 246) }, # Antigravity Blue
            @{ X = $inset + $cell + $gap; Y = $inset;            C = [System.Drawing.Color]::FromArgb(255, 139, 92, 246) }, # Gemini Purple
            @{ X = $inset;              Y = $inset + $cell + $gap; C = [System.Drawing.Color]::FromArgb(255, 6, 182, 212) },  # DSH Cyan
            @{ X = $inset + $cell + $gap; Y = $inset + $cell + $gap; C = [System.Drawing.Color]::FromArgb(255, 16, 185, 129) } # WorkBuddy Green
        )

        foreach ($q in $quads) {
            $qp = New-RoundedRectPath -X $q.X -Y $q.Y -W $cell -H $cell -R $cellR
            $qb = New-Object System.Drawing.SolidBrush($q.C)
            try {
                $g.FillPath($qb, $qp)
            } finally {
                $qb.Dispose(); $qp.Dispose()
            }
        }
        return $bmp
    } finally {
        $g.Dispose()
    }
}

function Write-MultiSizeIco {
    param(
        [Parameter(Mandatory = $true)] [string]$OutputPath,
        [int[]]$Sizes = @(16, 32, 48, 256)
    )
    $dir = Split-Path -Parent $OutputPath
    if (-not [string]::IsNullOrWhiteSpace($dir) -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    $pngFrames = New-Object System.Collections.ArrayList
    foreach ($sz in $Sizes) {
        $bmp = Render-WorkbenchBitmap -Size $sz
        $ms = New-Object System.IO.MemoryStream
        try {
            $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
            [void]$pngFrames.Add([PSCustomObject]@{ Size = $sz; Bytes = $ms.ToArray() })
        } finally {
            $ms.Dispose()
            $bmp.Dispose()
        }
    }

    $fs = New-Object System.IO.FileStream($OutputPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write)
    $bw = New-Object System.IO.BinaryWriter($fs)
    try {
        # ICONDIR header (6 bytes)
        $bw.Write([uint16]0)
        $bw.Write([uint16]1) # Type 1 = ICO
        $bw.Write([uint16]$pngFrames.Count)

        $offset = 6 + (16 * $pngFrames.Count)
        foreach ($fr in $pngFrames) {
            $dimByte = if ($fr.Size -ge 256) { [byte]0 } else { [byte]$fr.Size }
            $bw.Write($dimByte)            # bWidth
            $bw.Write($dimByte)            # bHeight
            $bw.Write([byte]0)             # bColorCount
            $bw.Write([byte]0)             # bReserved
            $bw.Write([uint16]1)           # wPlanes
            $bw.Write([uint16]32)          # wBitCount
            $bw.Write([uint32]$fr.Bytes.Length)
            $bw.Write([uint32]$offset)
            $offset += $fr.Bytes.Length
        }
        foreach ($fr in $pngFrames) {
            $bw.Write($fr.Bytes)
        }
    } finally {
        $bw.Dispose()
        $fs.Dispose()
    }
}

$rootDir = Split-Path -Parent $PSScriptRoot
$icoPath = Join-Path $rootDir 'assets\workbench.ico'
$launcherCs = Join-Path $PSScriptRoot 'Launcher.cs'
$exePath = Join-Path $rootDir 'Workbench.exe'

Write-MultiSizeIco -OutputPath $icoPath -Sizes @(16, 32, 48, 256)
Write-Host "Generated ICO: $icoPath"

$csc = Get-ChildItem -Path "$env:WINDIR\Microsoft.NET\Framework64" -Filter 'csc.exe' -Recurse -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | Select-Object -First 1
if ($null -eq $csc) {
    $csc = Get-ChildItem -Path "$env:WINDIR\Microsoft.NET\Framework" -Filter 'csc.exe' -Recurse -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1
}
if ($null -eq $csc) { throw 'csc.exe not found in .NET Framework folder!' }

$compileOut = & $csc.FullName /nologo /target:winexe /optimize+ "/win32icon:$icoPath" "/out:$exePath" $launcherCs 2>&1
if ($LASTEXITCODE -ne 0) {
    throw "csc.exe failed ($LASTEXITCODE): $($compileOut | Out-String)"
}
Write-Host "Compiled WinExe: $exePath"

# 构建完成后确保「真实桌面」上的快捷方式存在且指向新产物（兼容 OneDrive/重定向桌面）
try {
    . (Join-Path $PSScriptRoot 'ConfigManager.ps1')
    . (Join-Path $PSScriptRoot 'ShortcutManager.ps1')
    $builtCfg = Read-WorkbenchConfig -Path (Join-Path $rootDir 'config.json')
    $display = Get-WorkbenchDisplayName -Config $builtCfg
    $res = @(Update-WorkbenchDesktopShortcut -DisplayName $display -ExePath $exePath -RootDir $rootDir -LogPath (Join-Path $rootDir 'workbench.log'))
    $first = if ($res.Count -gt 0) { $res[0] } else { $null }
    if ($null -ne $first) {
        Write-Host ("Desktop shortcut: {0} (exists={1} created={2} retargeted={3} removed={4})" -f $first.Shortcut, $first.Exists, $first.Created, $first.Retargeted, (@($first.Removed).Count))
    }
} catch {
    Write-Host ("Desktop shortcut refresh skipped: " + $_.Exception.Message)
}
