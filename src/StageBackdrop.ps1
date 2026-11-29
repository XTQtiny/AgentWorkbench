#requires -Version 5.1
Set-StrictMode -Version Latest

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

function Resolve-StageAvatarPath {
    param(
        [string]$AvatarsDir,
        [string]$ToolId,
        [int]$SlotIndex
    )
    if ([string]::IsNullOrWhiteSpace($AvatarsDir) -or -not (Test-Path -LiteralPath $AvatarsDir)) {
        return ''
    }
    $exts = @('.png', '.jpg', '.jpeg', '.webp')
    $names = @()
    if (-not [string]::IsNullOrWhiteSpace($ToolId)) { $names += $ToolId.Trim().ToLowerInvariant() }
    $names += ("slot{0}" -f ($SlotIndex + 1))

    foreach ($n in $names) {
        foreach ($ext in $exts) {
            $cand = Join-Path $AvatarsDir ($n + $ext)
            if (Test-Path -LiteralPath $cand) {
                return $cand
            }
        }
    }
    return ''
}

function Load-StageAvatarImageBrush {
    param([string]$ImagePath)
    if ([string]::IsNullOrWhiteSpace($ImagePath) -or -not (Test-Path -LiteralPath $ImagePath)) {
        return $null
    }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($ImagePath)
        if ($null -eq $bytes -or $bytes.Length -eq 0) { return $null }
        $ms = New-Object System.IO.MemoryStream(, $bytes)
        try {
            $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
            $bmp.BeginInit()
            $bmp.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
            $bmp.StreamSource = $ms
            $bmp.EndInit()
            if ($bmp.CanFreeze) { $bmp.Freeze() }
            $brush = New-Object System.Windows.Media.ImageBrush($bmp)
            $brush.Stretch = [System.Windows.Media.Stretch]::UniformToFill
            if ($brush.CanFreeze) { $brush.Freeze() }
            return $brush
        } finally {
            $ms.Dispose()
        }
    } catch {
        return $null
    }
}

function New-StageFallbackAvatarBrush {
    param([string]$AccentColor = '#3B82F6')
    $conv = New-Object System.Windows.Media.BrushConverter
    $cAccent = [System.Windows.Media.Color]::FromRgb(59, 130, 246)
    try { $cAccent = [System.Windows.Media.ColorConverter]::ConvertFromString($AccentColor) } catch { }
    $cTop = [System.Windows.Media.Color]::FromArgb(72, $cAccent.R, $cAccent.G, $cAccent.B)
    $cBot = [System.Windows.Media.Color]::FromArgb(255, 24, 30, 44)
    $grad = New-Object System.Windows.Media.LinearGradientBrush($cTop, $cBot, 45.0)
    if ($grad.CanFreeze) { $grad.Freeze() }
    return $grad
}

function Convert-StageColorBrush {
    param(
        [string]$Hex = '#161B26',
        [int]$Delta = 0,
        [int]$Alpha = 255
    )
    $r = 22; $g = 27; $b = 38
    try {
        $c = [System.Windows.Media.ColorConverter]::ConvertFromString($Hex)
        $r = [int]$c.R; $g = [int]$c.G; $b = [int]$c.B
    } catch { }
    $r = [Math]::Min(255, [Math]::Max(0, $r + $Delta))
    $g = [Math]::Min(255, [Math]::Max(0, $g + $Delta))
    $b = [Math]::Min(255, [Math]::Max(0, $b + $Delta))
    $col = [System.Windows.Media.Color]::FromArgb($Alpha, $r, $g, $b)
    $brush = New-Object System.Windows.Media.SolidColorBrush($col)
    if ($brush.CanFreeze) { $brush.Freeze() }
    return $brush
}

function New-StageThemePalette {
    param([Parameter(Mandatory = $true)] $State)
    if (-not (Get-Command Get-WorkbenchThemePreset -ErrorAction SilentlyContinue)) {
        . (Join-Path $PSScriptRoot 'ThemePresets.ps1')
    }
    $cfg = $State.Config
    $themeName = 'DeepCharcoal'
    if ($null -ne $cfg -and $cfg.PSObject.Properties['ThemeName'] -and -not [string]::IsNullOrWhiteSpace([string]$cfg.ThemeName)) {
        $themeName = [string]$cfg.ThemeName
    }
    $preset = Get-WorkbenchThemePreset -Name $themeName

    return @{
        ThemeName   = [string]$preset.Name
        Accent      = [string]$preset.Accent
        StageBg     = Convert-StageColorBrush -Hex ([string]$preset.StageBg)
        IdleBg      = Convert-StageColorBrush -Hex ([string]$preset.CardBg)
        HoverBg     = Convert-StageColorBrush -Hex ([string]$preset.CardBg) -Delta 9
        IdleBorder  = Convert-StageColorBrush -Hex ([string]$preset.CardBorder)
        HoverBorder = Convert-StageColorBrush -Hex ([string]$preset.Accent)
        RingIdle    = Convert-StageColorBrush -Hex ([string]$preset.CardBorder) -Delta 14
        TitleText   = Convert-StageColorBrush -Hex ([string]$preset.TextPrimary)
        StatusIdle  = Convert-StageColorBrush -Hex ([string]$preset.TextSecondary)
        StatusCall  = Convert-StageColorBrush -Hex ([string]$preset.Accent)
        PillBg      = Convert-StageColorBrush -Hex ([string]$preset.CardBg) -Delta 12
        PillBorder  = Convert-StageColorBrush -Hex ([string]$preset.CardBorder) -Delta 12
        PillFg      = Convert-StageColorBrush -Hex ([string]$preset.Accent)
    }
}

function Apply-StageTheme {
    param([Parameter(Mandatory = $true)] $StageCtx)
    $st = $StageCtx.OwnerState
    if ($null -eq $st) { return }

    $pal = New-StageThemePalette -State $st
    $StageCtx.Palette = $pal

    $bdWin = $StageCtx.Window
    if ($null -ne $bdWin) {
        try { $bdWin.Background = $pal.StageBg } catch { }
    }

    foreach ($cardObj in @($StageCtx.Cards)) {
        if ($null -eq $cardObj) { continue }
        try {
            $cardObj.Border.Background = $pal.IdleBg
            $cardObj.Border.BorderBrush = $pal.IdleBorder
            $cardObj.AvatarEllipse.Stroke = $pal.RingIdle
            $cardObj.NameText.Foreground = $pal.TitleText
            $cardObj.StatusText.Foreground = $pal.StatusIdle
            $cardObj.PillText.Foreground = $pal.PillFg
            if ($null -ne $cardObj.Pill) {
                $cardObj.Pill.Background = $pal.PillBg
                $cardObj.Pill.BorderBrush = $pal.PillBorder
            }
        } catch { }
    }

    Update-StageBackdropLayout -StageCtx $StageCtx
}

function Reload-StageAvatars {
    param([Parameter(Mandatory = $true)] $StageCtx)
    if ($null -eq $StageCtx) { return }
    try { $StageCtx.AvatarCache = @{} } catch { }
    Update-StageBackdropLayout -StageCtx $StageCtx
}

function New-StageBackdropContext {
    param(
        [Parameter(Mandatory = $true)] $State,
        [Parameter(Mandatory = $true)] [scriptblock]$OnSlotCall
    )

    $cfg = $State.Config
    $metrics = $State.Metrics
    $waBd = $metrics.WorkArea
    $bdTopPx = [int]$waBd.Top + [int]$State.BarHeightPx
    $bdHeightPx = [Math]::Max(1, ([int]$waBd.Bottom - $bdTopPx))

    $bdWin = New-Object System.Windows.Window
    $bdWin.Title = ((Get-WorkbenchDisplayName -Config $cfg) + ' 底板')
    $bdWin.WindowStyle = [System.Windows.WindowStyle]::None
    $bdWin.ResizeMode = [System.Windows.ResizeMode]::NoResize
    $bdWin.Topmost = $false
    $bdWin.ShowInTaskbar = $false
    $bdWin.ShowActivated = $false
    $bdWin.AllowsTransparency = $false

    $bgColor = if ($cfg.PSObject.Properties['BackdropColor'] -and -not [string]::IsNullOrWhiteSpace([string]$cfg.BackdropColor)) { [string]$cfg.BackdropColor } else { '#0D1017' }
    $bgConv = New-Object System.Windows.Media.BrushConverter
    try { $bdWin.Background = $bgConv.ConvertFromString($bgColor) } catch { $bdWin.Background = $bgConv.ConvertFromString('#0D1017') }

    $bdWin.Left = [double]$waBd.Left / $metrics.Scale
    $bdWin.Top = [double]$bdTopPx / $metrics.Scale
    $bdWin.Width = [double]($waBd.Right - $waBd.Left) / $metrics.Scale
    $bdWin.Height = [double]$bdHeightPx / $metrics.Scale
    $bdWin.Tag = $State

    $canvas = New-Object System.Windows.Controls.Canvas
    $canvas.ClipToBounds = $true
    $bdWin.Content = $canvas

    $cards = @()
    $palette = New-StageThemePalette -State $State
    $idleBg = $palette.IdleBg
    $hoverBg = $palette.HoverBg
    $idleBorder = $palette.IdleBorder
    $hoverBorder = $palette.HoverBorder
    $ringIdleBrush = $palette.RingIdle
    $titleBrush = $palette.TitleText
    $statusIdleBrush = $palette.StatusIdle
    $pillBg = $palette.PillBg
    $pillBorder = $palette.PillBorder
    $pillFg = $palette.PillFg

    $stageState = [hashtable]::Synchronized(@{
        Window         = $bdWin
        Canvas         = $canvas
        Cards          = @()
        CallingSlot    = -1
        CallingMessage = ''
        LastClickTicks = @([long]0, [long]0, [long]0, [long]0)
        AvatarsDir     = (Join-Path $State.RootDir 'assets\avatars')
        AvatarCache    = @{}
        OnSlotCall     = $OnSlotCall
        OwnerState     = $State
        Palette        = $palette
    })

    for ($i = 0; $i -lt 4; $i++) {
        $card = New-Object System.Windows.Controls.Border
        $card.CornerRadius = New-Object System.Windows.CornerRadius(12)
        $card.Background = $idleBg
        $card.BorderBrush = $idleBorder
        $card.BorderThickness = New-Object System.Windows.Thickness(1)
        $card.Cursor = [System.Windows.Input.Cursors]::Hand
        $card.Tag = $i
        $card.Visibility = [System.Windows.Visibility]::Collapsed

        $stack = New-Object System.Windows.Controls.StackPanel
        $stack.Orientation = [System.Windows.Controls.Orientation]::Vertical
        $stack.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $stack.VerticalAlignment = [System.Windows.VerticalAlignment]::Center

        $avatarHost = New-Object System.Windows.Controls.Grid
        $avatarHost.Width = 92
        $avatarHost.Height = 92
        $avatarHost.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $avatarHost.Margin = New-Object System.Windows.Thickness(0, 0, 0, 14)

        $avatarEllipse = New-Object System.Windows.Shapes.Ellipse
        $avatarEllipse.Width = 92
        $avatarEllipse.Height = 92
        $avatarEllipse.Stroke = $ringIdleBrush
        $avatarEllipse.StrokeThickness = 2

        $monogram = New-Object System.Windows.Controls.TextBlock
        $monogram.FontSize = 30
        $monogram.FontWeight = [System.Windows.FontWeights]::SemiBold
        $monogram.Foreground = $titleBrush
        $monogram.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $monogram.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $monogram.IsHitTestVisible = $false

        [void]$avatarHost.Children.Add($avatarEllipse)
        [void]$avatarHost.Children.Add($monogram)

        $txtName = New-Object System.Windows.Controls.TextBlock
        $txtName.FontSize = 15
        $txtName.FontWeight = [System.Windows.FontWeights]::SemiBold
        $txtName.Foreground = $titleBrush
        $txtName.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $txtName.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)

        $txtSub = New-Object System.Windows.Controls.TextBlock
        $txtSub.Text = '已离开通话'
        $txtSub.FontSize = 12
        $txtSub.Foreground = $statusIdleBrush
        $txtSub.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $txtSub.Margin = New-Object System.Windows.Thickness(0, 0, 0, 14)

        $pill = New-Object System.Windows.Controls.Border
        $pill.CornerRadius = New-Object System.Windows.CornerRadius(14)
        $pill.Background = $pillBg
        $pill.BorderBrush = $pillBorder
        $pill.BorderThickness = New-Object System.Windows.Thickness(1)
        $pill.Padding = New-Object System.Windows.Thickness(14, 5, 14, 5)
        $pill.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center

        $txtPill = New-Object System.Windows.Controls.TextBlock
        $txtPill.Text = '点击呼叫接入'
        $txtPill.FontSize = 11.5
        $txtPill.Foreground = $pillFg
        $pill.Child = $txtPill

        [void]$stack.Children.Add($avatarHost)
        [void]$stack.Children.Add($txtName)
        [void]$stack.Children.Add($txtSub)
        [void]$stack.Children.Add($pill)
        $card.Child = $stack

        $card.Add_MouseEnter({
            param($s, $e)
            $s.Background = $stageState.Palette.HoverBg
            $s.BorderBrush = $stageState.Palette.HoverBorder
        }.GetNewClosure())

        $card.Add_MouseLeave({
            param($s, $e)
            $s.Background = $stageState.Palette.IdleBg
            $s.BorderBrush = $stageState.Palette.IdleBorder
        }.GetNewClosure())

        $card.Add_MouseLeftButtonUp({
            param($s, $e)
            $idx = [int]$s.Tag
            $nowTicks = [DateTime]::UtcNow.Ticks
            $prevTicks = [long]$stageState.LastClickTicks[$idx]
            if (($nowTicks - $prevTicks) -lt [TimeSpan]::FromMilliseconds(1200).Ticks) {
                $e.Handled = $true
                return
            }
            $stageState.LastClickTicks[$idx] = $nowTicks
            $e.Handled = $true
            if ($null -ne $stageState.OnSlotCall) {
                & $stageState.OnSlotCall $idx
            }
        }.GetNewClosure())

        [void]$canvas.Children.Add($card)
        $cards += [PSCustomObject]@{
            SlotIndex     = $i
            Border        = $card
            AvatarEllipse = $avatarEllipse
            Monogram      = $monogram
            NameText      = $txtName
            StatusText    = $txtSub
            PillText      = $txtPill
            Pill          = $pill
            Online        = $false
        }
    }
    $stageState.Cards = $cards

    $bdWin.Add_SourceInitialized({
        $bdHelper = New-Object System.Windows.Interop.WindowInteropHelper($bdWin)
        $bdSource = [System.Windows.Interop.HwndSource]::FromHwnd($bdHelper.Handle)
        $State.BackdropHwndSource = $bdSource
        $State.BackdropHwnd = $bdHelper.Handle
        [Workbench.Native.Win32Api]::ApplyBackdropWindowFlags($State.BackdropHwnd)

        $bdHook = [System.Windows.Interop.HwndSourceHook]{
            param([IntPtr]$hwnd, [int]$msg, [IntPtr]$wParam, [IntPtr]$lParam, [ref]$handled)
            if ($msg -eq [Workbench.Native.Win32Api]::WM_MOUSEACTIVATE) {
                $handled.Value = $true
                return [IntPtr][Workbench.Native.Win32Api]::MA_NOACTIVATE
            }
            return [IntPtr]::Zero
        }.GetNewClosure()
        $bdSource.AddHook($bdHook)

        $waNow = $State.Metrics.WorkArea
        $bdTopNow = [int]$waNow.Top + [int]$State.BarHeightPx
        [void][Workbench.Native.Win32Api]::MoveWindowExact($State.BackdropHwnd, $waNow.Left, $bdTopNow, $waNow.Right, $waNow.Bottom)
        $State.LinkController.SetBackdropWindow($State.BackdropHwnd)
    }.GetNewClosure())

    $bdWin.Add_Closing({
        param($s, $e)
        $st = $s.Tag
        if ($null -ne $st -and -not $st.IsExiting) {
            $e.Cancel = $true
        }
    })

    return $stageState
}

function Update-StageBackdropLayout {
    param(
        [Parameter(Mandatory = $true)] $StageCtx,
        [AllowNull()][array]$SlotRects = $null
    )
    if ($null -eq $StageCtx) { return }
    $st = $StageCtx.OwnerState
    if ($null -eq $st) { return }

    $cfg = $st.Config
    $wa = $st.Metrics.WorkArea
    $scale = [Math]::Max(0.5, [double]$st.Metrics.Scale)
    $bdTopPx = [int]$wa.Top + [int]$st.BarHeightPx
    $paneGap = if ($cfg.PSObject.Properties['PaneGapPx']) { [Math]::Max(0, [int]$cfg.PaneGapPx) } else { 0 }
    $stagePad = if ($cfg.PSObject.Properties['StagePaddingPx']) { [Math]::Max(0, [int]$cfg.StagePaddingPx) } else { 0 }

    $rects = if ($null -ne $SlotRects -and $SlotRects.Count -ge 4) {
        $SlotRects
    } else {
        $gx = if ($cfg.PSObject.Properties['GridSplitX']) { [double]$cfg.GridSplitX } else { 0.50 }
        $gy = if ($cfg.PSObject.Properties['GridSplitY']) { [double]$cfg.GridSplitY } else { 0.50 }
        @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode $cfg.Mode -PrimaryRatio ([double]$cfg.PrimaryRatio) -GridSplitX $gx -GridSplitY $gy -TopBarHeight $st.BarHeightPx -PaneGapPx $paneGap -StagePaddingPx $stagePad)
    }

    $order = @(Get-ActiveSlotOrder -Config $cfg)
    $slotOfflineFlags = @(if ($null -ne $st.SlotOffline) { $st.SlotOffline } else { @() })
    $conv = New-Object System.Windows.Media.BrushConverter
    $pal = $null
    try { $pal = $StageCtx.Palette } catch { }
    if ($null -eq $pal) { $pal = New-StageThemePalette -State $st }
    $ringIdleBrush = $pal.RingIdle
    $statusIdleBrush = $pal.StatusIdle
    $statusCallBrush = $pal.StatusCall
    $idleBgBrush = $pal.IdleBg
    $idleBorderBrush = $pal.IdleBorder

    $zoomed = [int]$st.ZoomedSlot
    for ($i = 0; $i -lt [Math]::Min(4, $StageCtx.Cards.Count); $i++) {
        $cardObj = $StageCtx.Cards[$i]
        $card = $cardObj.Border
        if ($i -ge $order.Count -or $i -ge $rects.Count) {
            $card.Visibility = [System.Windows.Visibility]::Collapsed
            continue
        }

        $r = $rects[$i]
        if ($zoomed -ge 0) {
            if ($i -ne $zoomed) {
                $card.Visibility = [System.Windows.Visibility]::Collapsed
                continue
            }
            $r = Get-ZoomedPaneRect -WorkArea $wa -TopBarHeight $st.BarHeightPx -StagePaddingPx $stagePad
        } elseif ($r.PSObject.Properties['IsHidden'] -and [bool]$r.IsHidden) {
            $card.Visibility = [System.Windows.Visibility]::Collapsed
            continue
        }

        $wPx = [Math]::Max(80, ([int]$r.Right - [int]$r.Left))
        $hPx = [Math]::Max(80, ([int]$r.Bottom - [int]$r.Top))
        [System.Windows.Controls.Canvas]::SetLeft($card, ([double]([int]$r.Left - [int]$wa.Left) / $scale))
        [System.Windows.Controls.Canvas]::SetTop($card, ([double]([int]$r.Top - $bdTopPx) / $scale))
        $card.Width = [double]$wPx / $scale
        $card.Height = [double]$hPx / $scale
        $card.Visibility = [System.Windows.Visibility]::Visible
        $card.Background = $idleBgBrush
        $card.BorderBrush = $idleBorderBrush

        $tid = $order[$i]
        $tool = $cfg.Tools.$tid
        $dName = if ($null -ne $tool) { [string]$tool.DisplayName } else { $tid }
        $accent = if ($null -ne $tool -and -not [string]::IsNullOrWhiteSpace([string]$tool.AccentColor)) { [string]$tool.AccentColor } else { '#3B82F6' }

        $cardObj.NameText.Text = $dName

        $imgPath = Resolve-StageAvatarPath -AvatarsDir $StageCtx.AvatarsDir -ToolId $tid -SlotIndex $i
        $imgBrush = if (-not [string]::IsNullOrWhiteSpace($imgPath)) { Load-StageAvatarImageBrush -ImagePath $imgPath } else { $null }
        if ($null -ne $imgBrush) {
            $cardObj.AvatarEllipse.Fill = $imgBrush
            $cardObj.Monogram.Visibility = [System.Windows.Visibility]::Collapsed
        } else {
            $cardObj.AvatarEllipse.Fill = New-StageFallbackAvatarBrush -AccentColor $accent
            $mono = if (-not [string]::IsNullOrWhiteSpace($dName)) { $dName.Substring(0, 1).ToUpperInvariant() } else { '?' }
            $cardObj.Monogram.Text = $mono
            $cardObj.Monogram.Visibility = [System.Windows.Visibility]::Visible
        }

        $isCalling = ([int]$StageCtx.CallingSlot -eq $i)
        # 单一真相源：底板卡片在线态与顶栏胶囊共用 $st.SlotOffline，杜绝「顶栏在线 / 底板离线」分裂
        $isOnlineSlot = ($i -lt $slotOfflineFlags.Count) -and (-not [bool]$slotOfflineFlags[$i])
        $cardObj.Online = $isOnlineSlot
        if ($isCalling) {
            try { $cardObj.AvatarEllipse.Stroke = $conv.ConvertFromString($accent) } catch { $cardObj.AvatarEllipse.Stroke = $ringIdleBrush }
            $cardObj.AvatarEllipse.StrokeThickness = 3
            $cardObj.StatusText.Text = if ([string]::IsNullOrWhiteSpace([string]$StageCtx.CallingMessage)) { '正在呼叫接入...' } else { [string]$StageCtx.CallingMessage }
            $cardObj.StatusText.Foreground = $statusCallBrush
            $cardObj.PillText.Text = '呼叫中...'
        } elseif ($isOnlineSlot) {
            $cardObj.AvatarEllipse.Stroke = $ringIdleBrush
            $cardObj.AvatarEllipse.StrokeThickness = 2
            $cardObj.StatusText.Text = '窗口已归位'
            $cardObj.StatusText.Foreground = $statusIdleBrush
            $cardObj.PillText.Text = ''
        } else {
            $cardObj.AvatarEllipse.Stroke = $ringIdleBrush
            $cardObj.AvatarEllipse.StrokeThickness = 2
            $cardObj.StatusText.Text = '已离开通话'
            $cardObj.StatusText.Foreground = $statusIdleBrush
            $cardObj.PillText.Text = '点击呼叫接入'
        }
    }
}
