#requires -Version 5.1
Set-StrictMode -Version Latest

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (-not (Get-Command New-StageBackdropContext -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'StageBackdrop.ps1')
}
if (-not (Get-Command Get-WorkbenchThemePreset -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'ThemePresets.ps1')
}
if (-not (Get-Command New-SettingsWindowContext -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'SettingsWindow.ps1')
}
if (-not (Get-Command Update-TaskWatcherState -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'TaskWatcher.ps1')
}
if (-not (Get-Command Test-StartupSettleActive -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'StartupGuard.ps1')
}
if (-not (Get-Command New-SlotPastePlan -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'SlotPasteFlow.ps1')
}

function New-MasterTrayIcon {
    param([string]$IcoPath = '')
    if (-not [string]::IsNullOrWhiteSpace($IcoPath) -and (Test-Path -LiteralPath $IcoPath)) {
        try {
            $loaded = New-Object System.Drawing.Icon($IcoPath, 32, 32)
            return @{ Icon = $loaded; HIcon = [IntPtr]::Zero }
        } catch { }
    }
    $bmp = New-Object System.Drawing.Bitmap(32, 32)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.Clear([System.Drawing.Color]::FromArgb(24, 24, 32))
        $b1 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(59, 130, 246))
        $b2 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(139, 92, 246))
        $b3 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(6, 182, 212))
        $b4 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(16, 185, 129))
        try {
            $g.FillRectangle($b1, 3, 3, 12, 12)
            $g.FillRectangle($b2, 17, 3, 12, 12)
            $g.FillRectangle($b3, 3, 17, 12, 12)
            $g.FillRectangle($b4, 17, 17, 12, 12)
        } finally {
            $b1.Dispose(); $b2.Dispose(); $b3.Dispose(); $b4.Dispose()
        }
        $hIcon = $bmp.GetHicon()
        $icon = [System.Drawing.Icon]::FromHandle($hIcon)
        $cloned = [System.Drawing.Icon]$icon.Clone()
        return @{ Icon = $cloned; HIcon = $hIcon }
    } finally {
        $g.Dispose()
        $bmp.Dispose()
    }
}

function Parse-MasterHotkeyString {
    param([string]$HotkeyStr)
    if ([string]::IsNullOrWhiteSpace($HotkeyStr)) { return $null }
    $mods = [uint32]0
    $vk = [uint32]0
    foreach ($part in ($HotkeyStr -split '\+')) {
        $p = $part.Trim().ToLowerInvariant()
        switch ($p) {
            'ctrl'  { $mods = $mods -bor 0x0002 }
            'alt'   { $mods = $mods -bor 0x0001 }
            'shift' { $mods = $mods -bor 0x0004 }
            'win'   { $mods = $mods -bor 0x0008 }
            'space' { $vk = 0x20 }
            'oem3'  { $vk = 0xC0 }
            '~'     { $vk = 0xC0 }
            '`'     { $vk = 0xC0 }
            default {
                if ($p.Length -eq 1) {
                    $ch = [char]$p.ToUpperInvariant()[0]
                    $vk = [uint32][int]$ch
                }
            }
        }
    }
    if ($vk -eq 0) { return $null }
    return @{ Modifiers = $mods; VirtualKey = $vk }
}

function Build-MasterTopBarContext {
    param(
        [string]$ConfigPath = (Get-DefaultConfigPath),
        [switch]$SkipInitialAlign,
        [switch]$SkipProxyCheck,
        [int]$AutoCloseAfterMs = 0
    )

    Initialize-Win32Native
    [void][Workbench.Native.Win32Api]::SetCurrentProcessAppUserModelId('Workbench.MasterTopBar')
    $metrics = [Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()
    $cfg = Save-WorkbenchConfig -Config (Read-WorkbenchConfig -Path $ConfigPath) -Path $ConfigPath
    $barDip = [int]$cfg.TopBarHeightDip
    $barPx = [int][Math]::Round($barDip * $metrics.Scale)
    $barRect = Get-MasterTopBarRect -WorkArea $metrics.WorkArea -BarHeight $barPx
    $rootDir = Split-Path -Parent $PSScriptRoot
    $icoPath = Join-Path $rootDir 'assets\workbench.ico'
    $exePath = Join-Path $rootDir 'Workbench.exe'
    $slotTotalInit = [Math]::Max(4, @(Get-ConfigToolIds -Config $cfg).Count)
    $initEmptyKeys = @(); $initEmptyPaste = @()
    $initHwnds = @(); $initLastHwnds = @(); $initFalse = @(); $initZeros = @()
    for ($siInit = 0; $siInit -lt $slotTotalInit; $siInit++) {
        $initEmptyKeys += ''
        $initEmptyPaste += ''
        $initHwnds += [IntPtr]::Zero
        $initLastHwnds += [IntPtr]::Zero
        $initFalse += $false
        $initZeros += [long]0
    }

    $state = [hashtable]::Synchronized(@{
        Config              = $cfg
        ConfigPath          = $ConfigPath
        BackupPath          = (Join-Path (Split-Path -Parent $ConfigPath) 'exstyle_backup.json')
        RootDir             = $rootDir
        IcoPath             = $icoPath
        ExePath             = $exePath
        Metrics             = $metrics
        BarHeightDip        = $barDip
        BarHeightPx         = $barPx
        BarRect             = $barRect
        SelectedSlot        = -1
        ZoomedSlot          = -1
        ActiveHotkey        = ''
        ActiveAltTabHotkey  = ''
        ActiveZoomHotkey    = ''
        ActiveSlotHotkeys   = @($initEmptyKeys)
        HotkeySummary       = ''
        HotkeyId            = 9001
        AltTabHotkeyId      = 9002
        ZoomHotkeyId        = 9003
        SlotHotkeyIds       = @(9010, 9011, 9012, 9013)
        PasteHotkeyIds      = @(9020, 9021, 9022, 9023)
        ActiveSlotPasteHotkeys = @($initEmptyPaste)
        PasteTimer          = $null
        HiddenNoiseHwnds    = @{}
        LaunchIssuedTicks   = @{}
        HwndSource          = $null
        TopBarHwnd          = [IntPtr]::Zero
        BackdropWindow      = $null
        StageBackdrop       = $null
        BackdropHwnd        = [IntPtr]::Zero
        BackdropHwndSource  = $null
        ManagedHwnds        = @()
        ModeHiddenHwnds     = @()
        SlotHwnds           = @($initHwnds)
        LastKnownSlotHwnds  = @($initLastHwnds)
        LastKnownToolHwnds  = @{}
        SlotOffline         = @($initFalse)
        SlotClaimCooldownTicks = @($initZeros)
        ScaleRepairAttempted   = @{}
        RepairToolScale        = $null
        HasAlignedOnce      = $false
        LinkController      = (New-Object Workbench.Native.ForegroundLinkController)
        AltTabManager       = (New-Object Workbench.Native.AltTabStyleManager)
        GroupMinimized      = $false
        IsExiting           = $false
        IsExitingNow        = $false
        IsRestartingCompact = $false
        IsLaunchingSlot     = $false
        LaunchStartedTicks  = [long]0
        HealthLogTicks      = [long]0
        IsCheckingProxy     = $false
        ProxyPs             = $null
        ProxyAsync          = $null
        ProxyTimer          = $null
        CompactPs           = $null
        CompactAsync        = $null
        CompactTimer        = $null
        SlotLaunchPs        = $null
        SlotLaunchAsync     = $null
        SlotLaunchTimer     = $null
        WakeTimer           = $null
        HealthTimer         = $null
        SettleTimer         = $null
        PresenceTimer       = $null
        AutoLaunchTimer     = $null
        LogWriteCount       = 0
        LastDisplayName     = ''
        WndProcHook         = $null
        ScaleRepairPs       = $null
        ScaleRepairAsync    = $null
        ScaleRepairTimer    = $null
        ExitWatchTimer      = $null
        AutoCloseTimer      = $null
        WakeAlignTimer      = $null
        SystemEventHandlers = @()
        SystemEventsRegistered = $false
        WakeEvent           = $null
        TrayHandle          = $null
        NotifyIcon          = $null
        TaskWatcherState    = $null
        TaskWatcherTick     = $null
        TaskUnread          = @($initFalse)
        TaskUnreadKind      = @($initEmptyKeys)
        InboxPopup          = $null
        InboxUnreadOnly     = $false
        InboxControls       = @{}
        RefreshInboxPopup   = $null
        SyncUnreadFromWatcher = $null
        StartupSettleUntilTicks = [long]0
        StartupSettleArmed  = $false
        StartupSettlePass   = $null
        # 每个槽位「首次认领」时间戳（UtcTicks）与已处理的抗回弹检查点：+800ms / +2000ms 复核用
        SlotClaimedAtTicks  = @($initZeros)
        SlotBounceMarks     = @{}
        # 启动时钟与「护航期漏拉起兜底」每槽一次标记
        BootTicks           = [DateTime]::UtcNow.Ticks
        SlotAutoKickDone    = @($initFalse)
        HealthZOrderTicks   = [long]0
        SlotActionBusy      = @($initFalse)
        SlotActionInvoke    = $null
        SlotActionPs        = $null
        SlotActionAsync     = $null
        SlotActionTimer     = $null
        SlotMenus           = @()
        ExternalLaunchStates = @{}
        ExternalProbePs     = $null
        ExternalProbeAsync  = $null
        ExternalProbeTimer  = $null
        ExternalProbeToolId = ''
        ConfirmSlotAction   = $null
        StartExternalEnhancedProbe = $null
        LaunchSingleSlotWithOptions = $null
        LogPath             = (Join-Path (Split-Path -Parent $ConfigPath) 'workbench.log')
        Window              = $null
        Controls            = @{}
        SlotButtons         = @()
        RatioChoices        = @(0.50, 0.55, 0.60, 0.65)
        Theme               = $null
        SettingsCtx         = $null
        SettingsHwnd        = [IntPtr]::Zero
        ProxyExitIp         = ''
    })
    if ($slotTotalInit -gt 4) {
        $extraSlotHk = @($state.SlotHotkeyIds)
        $extraPasteHk = @($state.PasteHotkeyIds)
        for ($hkExtra = 4; $hkExtra -lt $slotTotalInit; $hkExtra++) {
            $extraSlotHk += (9010 + $hkExtra)
            $extraPasteHk += (9020 + $hkExtra)
        }
        $state.SlotHotkeyIds = @($extraSlotHk)
        $state.PasteHotkeyIds = @($extraPasteHk)
    }
    $state.Theme = Get-WorkbenchThemePreset -Name ([string]$cfg.ThemeName)

    try {
        $wakeCreated = $false
        $state.WakeEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, 'Local\Workbench_WakeEvent', [ref]$wakeCreated)
    } catch { }

    [xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Agent工作台"
        WindowStyle="None" ResizeMode="NoResize"
        Topmost="False" ShowInTaskbar="False"
        Background="#F511141E" BorderBrush="#2A3147" BorderThickness="0,0,0,1">
    <Window.Resources>
        <Style x:Key="PillBtn" TargetType="Button">
            <Setter Property="Background" Value="#1E2333"/>
            <Setter Property="Foreground" Value="#E5E7EB"/>
            <Setter Property="BorderBrush" Value="#374151"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="6,1"/>
            <Setter Property="Margin" Value="1.5,0"/>
            <Setter Property="Height" Value="20"/>
            <Setter Property="FontSize" Value="11"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="4" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#2C334A"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="#60A5FA"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#1D4ED8"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="PrimaryPill" TargetType="Button" BasedOn="{StaticResource PillBtn}">
            <Setter Property="Background" Value="#2563EB"/>
            <Setter Property="BorderBrush" Value="#3B82F6"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
        </Style>
    </Window.Resources>

    <Grid Margin="6,0">
        <Grid.ColumnDefinitions>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="Auto"/>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>

        <!-- Brand + Slot Capsules -->
        <StackPanel x:Name="SlotButtonsPanel" Grid.Column="0" Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock x:Name="TxtAppTitle" Text="Agent工作台" Foreground="#93C5FD" FontSize="11" FontWeight="Bold" VerticalAlignment="Center" Margin="0,0,6,0"/>
            <Button x:Name="BtnSlot0" Content="1:Antigravity" Style="{StaticResource PillBtn}" ToolTip="单击两个槽位互换；双击单格全屏；1大2小右键升主格"/>
            <Button x:Name="BtnSlot1" Content="2:Gemini 网页版" Style="{StaticResource PillBtn}" ToolTip="单击两个槽位互换；双击单格全屏；1大2小右键升主格"/>
            <Button x:Name="BtnSlot2" Content="3:DSH" Style="{StaticResource PillBtn}" ToolTip="单击两个槽位互换；双击单格全屏；1大2小右键升主格"/>
            <Button x:Name="BtnSlot3" Content="4:WorkBuddy" Style="{StaticResource PillBtn}" ToolTip="单击两个槽位互换；双击单格全屏；1大2小替补上场"/>
        </StackPanel>

        <!-- Layout + Link Controls -->
        <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center" Margin="6,0,0,0">
            <Button x:Name="BtnMode" Content="布局: 2×2" Style="{StaticResource PillBtn}" ToolTip="循环切换 2×2 → 1大2小 → 双开 5:5"/>
            <Button x:Name="BtnRatio" Content="主58%" Style="{StaticResource PillBtn}" Visibility="Collapsed" ToolTip="点击循环切换主格宽度 50%~65%"/>
            <Button x:Name="BtnExitZoom" Content="退出全屏" Style="{StaticResource PillBtn}" Foreground="#FBBF24" BorderBrush="#D97706" Visibility="Collapsed" ToolTip="退出单格全屏并恢复原布局"/>
            <Button x:Name="BtnLink" Content="联动:开" Style="{StaticResource PillBtn}" ToolTip="开启/关闭 Z 轴联动置顶"/>
            <Button x:Name="BtnSingleAltTab" Content="单AltTab:开" Style="{StaticResource PillBtn}" ToolTip="仅保留 Agent工作台入口，在 AI 内按一次 Alt+Tab 直接切出"/>
            <Button x:Name="BtnAlign" Content="归位" Style="{StaticResource PrimaryPill}" ToolTip="补齐缺失 AI 并零重叠归位"/>
            <Button x:Name="BtnCompactRestart" Content="重开DSH/WB" Style="{StaticResource PillBtn}" Foreground="#93C5FD" ToolTip="彻底结束并带 1.0 缩放重开 DSH 与 WorkBuddy（绝不碰 Antigravity）"/>
        </StackPanel>

        <!-- Inline Status Text -->
        <TextBlock x:Name="TxtStatus" Grid.Column="2" Text="就绪" Foreground="#9CA3AF" FontSize="10.5"
                   VerticalAlignment="Center" Margin="6,0" TextTrimming="CharacterEllipsis"/>

        <!-- Right: Inbox + Settings + ProxyGate + Min/Restore + Exit -->
        <StackPanel Grid.Column="3" Orientation="Horizontal" VerticalAlignment="Center">
            <Button x:Name="BtnInbox" Content="通知" Style="{StaticResource PillBtn}" ToolTip="动态收件箱（最近完成 / 待确认通知）"/>
            <Button x:Name="BtnSettings" Content="⚙" Style="{StaticResource PillBtn}" ToolTip="打开设置中心（皮肤 / 布局 / 头像 / 隐私 / 诊断）"/>
            <Button x:Name="BtnProxy" Content="● PG:检测中" Style="{StaticResource PillBtn}" ToolTip="点击手动复检 ProxyGate"/>
            <Button x:Name="BtnMinRestore" Content="收起" Style="{StaticResource PillBtn}" ToolTip="全部最小化 / 还原"/>
            <Button x:Name="BtnExit" Content="✕" Style="{StaticResource PillBtn}" Foreground="#FCA5A5" BorderBrush="#7F1D1D" ToolTip="按设置收起或退出工作台。请求关闭应用前会先确认。"/>
        </StackPanel>
    </Grid>
</Window>
'@

    $reader = New-Object System.Xml.XmlNodeReader $xaml
    $win = [Windows.Markup.XamlReader]::Load($reader)
    $state.Window = $win
    $win.Tag = $state

    if (Test-Path -LiteralPath $icoPath) {
        try { $win.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]::new($icoPath)) } catch { }
    }

    # Position at top of WorkArea in DIPs (WPF automatically scales DIPs -> physical px)
    $win.Left = [double]$barRect.Left / $metrics.Scale
    $win.Top = [double]$barRect.Top / $metrics.Scale
    $win.Width = [double]$barRect.Width / $metrics.Scale
    $win.Height = [double]$barDip

    foreach ($name in @('SlotButtonsPanel', 'BtnSlot0', 'BtnSlot1', 'BtnSlot2', 'BtnSlot3', 'BtnMode', 'BtnRatio', 'BtnExitZoom', 'BtnLink', 'BtnSingleAltTab', 'BtnAlign', 'BtnCompactRestart', 'TxtStatus', 'BtnInbox', 'BtnSettings', 'BtnProxy', 'BtnMinRestore', 'BtnExit', 'TxtAppTitle')) {
        $state.Controls[$name] = $win.FindName($name)
    }
    $slotBtnList = @($state.Controls['BtnSlot0'], $state.Controls['BtnSlot1'], $state.Controls['BtnSlot2'], $state.Controls['BtnSlot3'])
    if ($slotTotalInit -gt 4 -and $null -ne $state.Controls['SlotButtonsPanel']) {
        $pillStyle = $null
        try { $pillStyle = $win.FindResource('PillBtn') } catch { $pillStyle = $null }
        for ($bi = 4; $bi -lt $slotTotalInit; $bi++) {
            $extraBtn = New-Object System.Windows.Controls.Button
            $extraBtn.Name = ('BtnSlot' + $bi)
            $extraBtn.Content = (([string]($bi + 1)) + ':槽位')
            if ($null -ne $pillStyle) { $extraBtn.Style = $pillStyle }
            $extraBtn.ToolTip = '单击两个槽位互换；双击单格全屏；替补上场'
            [void]$state.Controls['SlotButtonsPanel'].Children.Add($extraBtn)
            $state.Controls[$extraBtn.Name] = $extraBtn
            $slotBtnList += $extraBtn
        }
    }
    $state.SlotButtons = @($slotBtnList)

    # Inherit any un-restored exstyle_backup.json so original styles are never lost across restarts
    if (Test-Path -LiteralPath $state.BackupPath) {
        try {
            $rawBk = [System.IO.File]::ReadAllText($state.BackupPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $bkList = New-Object System.Collections.Generic.List[Workbench.Native.AltTabStyleBackupEntry]
            foreach ($item in @($rawBk)) {
                if ($null -eq $item) { continue }
                $e = New-Object Workbench.Native.AltTabStyleBackupEntry
                $e.HwndValue = [long]$item.HwndValue
                $e.OriginalExStyle = [long]$item.OriginalExStyle
                $bkList.Add($e)
            }
            $state.AltTabManager.LoadBackupEntries($bkList.ToArray())
        } catch { }
    }

    $saveExStyleBackup = {
        param($entries)
        try {
            $arr = @($entries | ForEach-Object { [PSCustomObject]@{ HwndValue = $_.HwndValue; OriginalExStyle = $_.OriginalExStyle } })
            $json = $arr | ConvertTo-Json -Depth 3
            [System.IO.File]::WriteAllText($state.BackupPath, $json, (New-Object System.Text.UTF8Encoding($false)))
        } catch { }
    }.GetNewClosure()

    $applyAltTabStyles = {
        param([bool]$EnableSingle, [IntPtr[]]$AiHwnds)
        if ($state.TopBarHwnd -eq [IntPtr]::Zero) { return }
        if ($EnableSingle) {
            $snap = $state.AltTabManager.ApplySingleAltTabStyles($state.TopBarHwnd, $AiHwnds)
            & $saveExStyleBackup $snap
        } else {
            [void]$state.AltTabManager.RestoreAllStyles()
            if ($null -ne $AiHwnds) {
                foreach ($h in $AiHwnds) {
                    if ($h -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($h)) {
                        $ex = [Workbench.Native.Win32Api]::GetWindowExStyle($h)
                        if (($ex -band [long]0x00000080) -ne 0) {
                            [Workbench.Native.Win32Api]::RestoreNormalAppWindowFlags($h)
                        }
                    }
                }
            }
            [Workbench.Native.Win32Api]::ApplySingleAltTabWindowFlags($state.TopBarHwnd, $false)
            if (Test-Path -LiteralPath $state.BackupPath) {
                Remove-Item -LiteralPath $state.BackupPath -Force -ErrorAction SilentlyContinue
            }
        }
        $state.LinkController.SetSingleAltTabMode($EnableSingle)
    }.GetNewClosure()

    $setStatus = {
        param([string]$Text, [string]$ColorHex = '#9CA3AF', [string]$TooltipText = '')
        $state.Controls['TxtStatus'].Text = $Text
        $state.Controls['TxtStatus'].ToolTip = if ([string]::IsNullOrWhiteSpace($TooltipText)) { $Text } else { $TooltipText }
        $conv = New-Object System.Windows.Media.BrushConverter
        $state.Controls['TxtStatus'].Foreground = $conv.ConvertFromString($ColorHex)
    }.GetNewClosure()

    $writeWorkbenchLog = {
        param([string]$Message)
        try {
            if (-not [string]::IsNullOrWhiteSpace($state.LogPath)) {
                # 每 20 次写入检查一次轮转（避免频繁 stat 拖慢热路径）
                $state.LogWriteCount = [int]$state.LogWriteCount + 1
                if (([int]$state.LogWriteCount % 20) -eq 1) {
                    $rotOn = $true
                    $rotMb = 2
                    if ($null -ne $state.Config) {
                        if ($state.Config.PSObject.Properties['EnableLogRotation']) { $rotOn = [bool]$state.Config.EnableLogRotation }
                        if ($state.Config.PSObject.Properties['LogMaxSizeMB']) { $rotMb = [int]$state.Config.LogMaxSizeMB }
                    }
                    if (Invoke-WorkbenchLogRotation -Path $state.LogPath -MaxSizeMB $rotMb -Enabled $rotOn) {
                        try {
                            $mark = "{0} [LogRotation] workbench.log -> workbench.1.log" -f (Get-Date).ToString('o')
                            [System.IO.File]::AppendAllText($state.LogPath, $mark + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
                        } catch { }
                    }
                }
                $line = "{0} {1}" -f (Get-Date).ToString('o'), $Message
                [System.IO.File]::AppendAllText($state.LogPath, $line + [Environment]::NewLine, (New-Object System.Text.UTF8Encoding($false)))
            }
        } catch { }
    }.GetNewClosure()

    $reportUiError = {
        param([string]$Prefix, [string]$HeaderTag, $ErrorRecord)
        $errMsg = if ($null -ne $ErrorRecord -and $null -ne $ErrorRecord.Exception) { [string]$ErrorRecord.Exception.Message } else { [string]$ErrorRecord }
        $posMsg = if ($null -ne $ErrorRecord -and $null -ne $ErrorRecord.InvocationInfo) { ([string]$ErrorRecord.InvocationInfo.PositionMessage).Trim() } else { '' }
        $errDetail = if ($null -ne $ErrorRecord -and $null -ne $ErrorRecord.Exception) { [string]$ErrorRecord.Exception.ToString() } else { [string]$ErrorRecord }
        $fullTip = ("${Prefix}: $errMsg`n$posMsg`n$errDetail").Trim()
        & $setStatus "${Prefix}: $errMsg" '#F87171' $fullTip
        try {
            $errLogPath = Join-Path (Split-Path -Parent $state.ConfigPath) 'align_last.log'
            if ($null -ne $state.Config) {
                $rotOn = $true; $rotMb = 2
                if ($state.Config.PSObject.Properties['EnableLogRotation']) { $rotOn = [bool]$state.Config.EnableLogRotation }
                if ($state.Config.PSObject.Properties['LogMaxSizeMB']) { $rotMb = [int]$state.Config.LogMaxSizeMB }
                [void](Invoke-WorkbenchLogRotation -Path $errLogPath -MaxSizeMB $rotMb -Enabled $rotOn)
            }
            $lines = @(
                "=== $HeaderTag $((Get-Date).ToString('o')) ===",
                "Message: $errMsg",
                $posMsg,
                $errDetail
            ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
            [System.IO.File]::WriteAllLines($errLogPath, [string[]]$lines, (New-Object System.Text.UTF8Encoding($true)))
        } catch { }
    }.GetNewClosure()

    $syncUnreadFromWatcher = {
        $orderSync = @(Get-ActiveSlotOrder -Config $state.Config)
        $nSync = [Math]::Max(4, [Math]::Max(@($state.SlotButtons).Count, $orderSync.Count))
        $uArr = @()
        $kArr = @()
        for ($si = 0; $si -lt $nSync; $si++) {
            $uArr += $false
            $kArr += ''
        }
        if ($null -ne $state.TaskWatcherState -and $null -ne $state.TaskWatcherState.Slots) {
            $twSlots = @($state.TaskWatcherState.Slots)
            for ($si = 0; $si -lt $nSync; $si++) {
                $matchSlot = $null
                $tidSync = if ($si -lt $orderSync.Count) { [string]$orderSync[$si] } else { '' }
                if (-not [string]::IsNullOrWhiteSpace($tidSync)) {
                    foreach ($ts in $twSlots) {
                        if ($null -ne $ts -and [string]::Equals([string]$ts.ToolId, $tidSync, [System.StringComparison]::OrdinalIgnoreCase)) {
                            $matchSlot = $ts
                            break
                        }
                    }
                }
                if ($null -eq $matchSlot -and $si -lt $twSlots.Count) {
                    $matchSlot = $twSlots[$si]
                }
                if ($null -ne $matchSlot -and [bool]$matchSlot.HasUnreadDone) {
                    $uArr[$si] = $true
                    $uk = if ($matchSlot.PSObject.Properties['UnreadKind'] -and ([string]$matchSlot.UnreadKind) -eq 'NeedsInput') { 'NeedsInput' } else { 'Done' }
                    $kArr[$si] = $uk
                }
            }
        }
        $state.TaskUnread = @($uArr)
        $state.TaskUnreadKind = @($kArr)
    }.GetNewClosure()
    $state.SyncUnreadFromWatcher = $syncUnreadFromWatcher

    $refreshBarUI = {
        if ($null -ne $state.ApplyDisplayName) { [void](& $state.ApplyDisplayName) }
        $conv = New-Object System.Windows.Media.BrushConverter
        $order = @(Get-ActiveSlotOrder -Config $state.Config)
        $modeNowUi = $null
        try { $modeNowUi = Get-LayoutModeCanonical -Mode ([string]$state.Config.Mode) } catch { $modeNowUi = [string]$state.Config.Mode }
        $isFocus = ($modeNowUi -eq 'Focus1Plus2')
        $isFocusLike = ($modeNowUi -in @('Focus1Plus2', 'Triple1Plus2'))
        $isTriple102 = ($modeNowUi -eq 'Triple1Plus2')
        $isTriple103 = ($modeNowUi -eq 'Triple1x3')
        $isSplit = ($modeNowUi -eq 'Split1x2')
        $slotTags = if ($isTriple102) { @('主', '上', '下', '替') } elseif ($isTriple103) { @('左', '中', '右', '替') } elseif ($isFocus) { @('主', '上', '下', '替') } elseif ($isSplit) { @('左', '右', '藏', '藏') } else { @('1', '2', '3', '4') }
        $slotButtons = @(if ($null -ne $state.SlotButtons) { $state.SlotButtons })
        $slotOffline = @(if ($null -ne $state.SlotOffline) { $state.SlotOffline })
        $slotHotkeys = @(if ($null -ne $state.ActiveSlotHotkeys) { $state.ActiveSlotHotkeys })
        # 有效槽位数：停用槽位后 Get-ActiveSlotOrder 会变短，胶囊必须按「有效数」显示
        $activeCount = [Math]::Min($slotButtons.Count, $order.Count)

        # 全量遍历全部胶囊按钮（0 .. slotButtons.Count-1）：
        #   i < activeCount  -> Visible + 写入有效槽位文案/绿点/ToolTip/绑定索引
        #   i >= activeCount -> Collapsed + 清空 Content/ToolTip/Tag，杜绝旧文案与重复胶囊残留
        for ($i = 0; $i -lt $slotButtons.Count; $i++) {
            $btn = $slotButtons[$i]
            if ($null -eq $btn) { continue }
            if ($i -ge $activeCount) {
                $btn.Visibility = [System.Windows.Visibility]::Collapsed
                $btn.Content = ''
                $btn.ToolTip = $null
                $btn.Tag = ''
                $btn.Opacity = 1.0
                $btn.BorderThickness = New-Object System.Windows.Thickness(1)
                continue
            }
            $btn.Visibility = [System.Windows.Visibility]::Visible
            $btn.Tag = $i
            $tid = $order[$i]
            $tool = $state.Config.Tools.$tid
            $isOffline = if ($i -lt $slotOffline.Count) { [bool]$slotOffline[$i] } else { $false }
            $isZoomed = ($state.ZoomedSlot -eq $i)
            $hkVal = if ($i -lt $slotHotkeys.Count) { [string]$slotHotkeys[$i] } else { '' }
            $keyHint = if (-not [string]::IsNullOrWhiteSpace($hkVal)) { " | 快捷键 $hkVal" } else { ' | 快捷键 未注册' }
            $tagLabel = if ($i -lt $slotTags.Count) { [string]$slotTags[$i] } elseif ($isSplit) { '藏' } else { '替' }

            $isExtLauncher = Test-ToolUsesExternalLauncher -Tool $tool
            $extTrack = $null
            if ($isExtLauncher -and $null -ne $state.ExternalLaunchStates -and $state.ExternalLaunchStates.ContainsKey($tid)) {
                $extTrack = $state.ExternalLaunchStates[$tid]
            }
            $extCode = if ($null -ne $extTrack -and $extTrack.ContainsKey('StatusCode')) { [string]$extTrack['StatusCode'] } elseif ($isOffline) { 'NotStarted' } else { 'WaitingTargetWindow' }
            $extLabel = Get-ExternalLauncherStatusLabel -StatusCode $extCode
            $extReason = if ($null -ne $extTrack -and $extTrack.ContainsKey('Reason')) { [string]$extTrack['Reason'] } else { '' }

            $twSlotUi = $null
            if ($null -ne $state.TaskWatcherState -and $null -ne $state.TaskWatcherState.Slots) {
                foreach ($tsCandidate in @($state.TaskWatcherState.Slots)) {
                    if ($null -ne $tsCandidate -and [string]::Equals([string]$tsCandidate.ToolId, $tid, [System.StringComparison]::OrdinalIgnoreCase)) {
                        $twSlotUi = $tsCandidate
                        break
                    }
                }
                if ($null -eq $twSlotUi -and $i -lt @($state.TaskWatcherState.Slots).Count) {
                    $twSlotUi = @($state.TaskWatcherState.Slots)[$i]
                }
            }
            $isSlotMutedUi = Test-TaskWatcherSlotMuted -State $state.TaskWatcherState -ToolId $tid
            $muteTipLine = if ($isSlotMutedUi) { "`n[已临时静音：仅保留顶栏提醒，不响铃/不气泡/不推微信]" } else { '' }

            if ($isOffline) {
                $offBadge = if ($isExtLauncher -and $extCode -in @('LaunchingLauncher', 'WaitingTargetWindow', 'EnhancedFailed', 'LaunchTimeout', 'EnhancedUnverified', 'EnhancedLost')) { $extLabel } else { '离线' }
                if ($null -ne $extTrack -and $extTrack.NeedsManualStart -and $extTrack.InFlight) {
                    $offBadge = '请在 Codex++ 点启动'
                }
                $btn.Content = "$($tagLabel):$($tool.DisplayName)·$offBadge"
                $btn.Opacity = if ($isExtLauncher -and $extCode -in @('LaunchingLauncher', 'WaitingTargetWindow')) { 0.78 } else { 0.45 }
                $btn.Background = $conv.ConvertFromString('#181B24')
                $btn.BorderBrush = if ($isExtLauncher -and $extCode -in @('EnhancedFailed', 'LaunchTimeout', 'EnhancedLost')) {
                    $conv.ConvertFromString('#EF4444')
                } elseif ($isExtLauncher -and $extCode -eq 'EnhancedUnverified') {
                    $conv.ConvertFromString('#FBBF24')
                } elseif ($isExtLauncher -and $extCode -in @('LaunchingLauncher', 'WaitingTargetWindow')) {
                    $conv.ConvertFromString('#60A5FA')
                } else {
                    $conv.ConvertFromString('#4B5563')
                }
                if ($isExtLauncher) {
                    $detailLine = if (-not [string]::IsNullOrWhiteSpace($extReason)) { "`n$extReason" } else { '' }
                    $btn.ToolTip = "$($tool.DisplayName) [Codex++：$extLabel]：点击通过 Codex++ 启动，右键可管理启动方式$detailLine$keyHint$muteTipLine"
                } else {
                    $btn.ToolTip = "$($tool.DisplayName) 未运行：点击单独启动并归位$keyHint$muteTipLine"
                }
            } else {
                # 三格/四格及多槽位替补：第 4 槽沿用既有判定，第 5+ 槽同样按 Test-SlotModeHidden 收进替补
                $isStandby = ($i -eq 3) -and (($isTriple102 -or $isTriple103) -or ($isFocus))
                if ($i -eq 3) { try { $isStandby = [bool](Test-SlotModeHidden -Mode $modeNowUi -SlotIndex 3) } catch { } }
                elseif ($i -ge 4) { try { $isStandby = [bool](Test-SlotModeHidden -Mode $modeNowUi -SlotIndex $i) } catch { $isStandby = $true } }
                $btn.Opacity = if ($isStandby) { 0.68 } else { 1.0 }
                $suffix = if ($isStandby) { '·替补' } else { '' }
                if ($isExtLauncher -and -not $isStandby) {
                    if ($extCode -eq 'NativeMode') { $suffix = '·原生' }
                    elseif ($extCode -eq 'EnhancedUnverified') { $suffix = '·未确认' }
                    elseif ($extCode -eq 'EnhancedLost') { $suffix = '·断连' }
                    elseif ($extCode -eq 'EnhancedFailed' -or $extCode -eq 'LaunchTimeout') { $suffix = '·未增强' }
                }
                if ($isSlotMutedUi) { $suffix += '·静' }
                $btn.Content = "$($tagLabel):$($tool.DisplayName)$suffix"
                if ($state.SelectedSlot -eq $i) {
                    $btn.Background = $conv.ConvertFromString('#78350F')
                    $btn.BorderBrush = $conv.ConvertFromString('#FBBF24')
                } elseif ($isZoomed) {
                    $btn.Background = $conv.ConvertFromString('#1E3A8A')
                    $btn.BorderBrush = $conv.ConvertFromString('#60A5FA')
                } elseif ($isStandby) {
                    $btn.Background = $conv.ConvertFromString('#1A1F2B')
                    $btn.BorderBrush = $conv.ConvertFromString('#64748B')
                } elseif ($isExtLauncher -and ($extCode -eq 'NativeMode' -or $extCode -eq 'EnhancedUnverified')) {
                    $btn.Background = $conv.ConvertFromString('#1E2333')
                    $btn.BorderBrush = $conv.ConvertFromString('#F59E0B')
                } elseif ($isExtLauncher -and ($extCode -eq 'EnhancedFailed' -or $extCode -eq 'LaunchTimeout' -or $extCode -eq 'EnhancedLost')) {
                    $btn.Background = $conv.ConvertFromString('#1E2333')
                    $btn.BorderBrush = $conv.ConvertFromString('#EF4444')
                } else {
                    $btn.Background = $conv.ConvertFromString('#1E2333')
                    $btn.BorderBrush = $conv.ConvertFromString($tool.AccentColor)
                }
                # ToolTip 首段始终带槽位显示名：设置中心改名后热刷新可被用户直接看到
                $namePrefix = "$($tool.DisplayName)："
                $extTipSuffix = ''
                if ($isExtLauncher) {
                    $extTipSuffix = "`n[Codex++ 状态：$extLabel]"
                    if (-not [string]::IsNullOrWhiteSpace($extReason)) { $extTipSuffix += " $extReason" }
                }
                $standbyKey = if (-not [string]::IsNullOrWhiteSpace($hkVal)) { $hkVal } else { "Alt+$($i + 1)" }
                if ($isStandby) {
                    $btn.ToolTip = "$namePrefix" + "替补窗（当前收起）：点此与任一可视格互换上场，或按 $standbyKey 替换末格$keyHint$extTipSuffix$muteTipLine"
                } elseif ($isFocus -and $state.ZoomedSlot -lt 0) {
                    $btn.ToolTip = "$namePrefix" + "单击两个互换 | 右键菜单（重启 / 关闭 / 升为主格） | 双击全屏$keyHint$extTipSuffix$muteTipLine"
                } else {
                    $btn.ToolTip = "$namePrefix" + "单击聚焦 | 双击全屏$keyHint（仅 1大2 支持换位与比例调整）$extTipSuffix$muteTipLine"
                }
            }

            # 任务未读提醒（TaskWatcher）：NeedsInput 橙色 ? 边框，Done 绿色 ● 边框；悬浮显示回复/提问摘要
            $showTaskBadge = $true
            if ($state.Config.PSObject.Properties['TaskNotifyBadge']) { $showTaskBadge = [bool]$state.Config.TaskNotifyBadge }
            $unreadArr = @(if ($null -ne $state.TaskUnread) { $state.TaskUnread } else { @() })
            $unreadKindArr = @(if ($null -ne $state.TaskUnreadKind) { $state.TaskUnreadKind } else { @() })
            $previewUi = if ($null -ne $twSlotUi -and $twSlotUi.PSObject.Properties['LastPreview'] -and $null -ne $twSlotUi.LastPreview) { [string]$twSlotUi.LastPreview } else { '' }
            $previewTipLine = if (-not [string]::IsNullOrWhiteSpace($previewUi)) { "`n摘要：$previewUi" } else { '' }
            if ($showTaskBadge -and $i -lt $unreadArr.Count -and [bool]$unreadArr[$i]) {
                $uKind = if ($i -lt $unreadKindArr.Count -and -not [string]::IsNullOrWhiteSpace([string]$unreadKindArr[$i])) {
                    [string]$unreadKindArr[$i]
                } elseif ($null -ne $twSlotUi -and $twSlotUi.PSObject.Properties['UnreadKind'] -and -not [string]::IsNullOrWhiteSpace([string]$twSlotUi.UnreadKind)) {
                    [string]$twSlotUi.UnreadKind
                } else {
                    'Done'
                }
                if ($uKind -eq 'NeedsInput') {
                    $btn.Content = ('? ' + [string]$btn.Content)
                    $btn.BorderBrush = $conv.ConvertFromString('#F59E0B')
                    $btn.BorderThickness = New-Object System.Windows.Thickness(2)
                    $btn.ToolTip = "等你确认（橙色提醒）：点击或聚焦本胶囊处理$previewTipLine`n" + [string]$btn.ToolTip
                } else {
                    $btn.Content = ('● ' + [string]$btn.Content)
                    $btn.BorderBrush = $conv.ConvertFromString('#22C55E')
                    $btn.BorderThickness = New-Object System.Windows.Thickness(2)
                    $btn.ToolTip = "任务已完成（绿点提醒）：聚焦或点击本胶囊即清除$previewTipLine`n" + [string]$btn.ToolTip
                }
            } else {
                $btn.BorderThickness = New-Object System.Windows.Thickness(1)
                if (-not [string]::IsNullOrWhiteSpace($previewUi)) {
                    $btn.ToolTip = [string]$btn.ToolTip + "`n最近摘要：$previewUi"
                }
            }
        }

        $btnInboxUi = $state.Controls['BtnInbox']
        if ($null -ne $btnInboxUi) {
            $inUnreadCnt = if ($null -ne $state.TaskWatcherState) { Get-TaskWatcherUnreadInboxCount -State $state.TaskWatcherState } else { 0 }
            $inUnreadItems = if ($null -ne $state.TaskWatcherState) { @(Get-TaskWatcherInboxItems -State $state.TaskWatcherState -UnreadOnly) } else { @() }
            $inHasNi = (@($inUnreadItems | Where-Object { [string]$_.EventKind -eq 'NeedsInput' }).Count -gt 0)
            if ($inUnreadCnt -gt 0) {
                if ($inHasNi) {
                    $btnInboxUi.Content = "? 通知 $inUnreadCnt"
                    $btnInboxUi.BorderBrush = $conv.ConvertFromString('#F59E0B')
                    $btnInboxUi.Foreground = $conv.ConvertFromString('#FCD34D')
                    $btnInboxUi.BorderThickness = New-Object System.Windows.Thickness(1.5)
                    $btnInboxUi.ToolTip = "动态收件箱：$inUnreadCnt 条未读（含等你确认）"
                } else {
                    $btnInboxUi.Content = "● 通知 $inUnreadCnt"
                    $btnInboxUi.BorderBrush = $conv.ConvertFromString('#22C55E')
                    $btnInboxUi.Foreground = $conv.ConvertFromString('#86EFAC')
                    $btnInboxUi.BorderThickness = New-Object System.Windows.Thickness(1.5)
                    $btnInboxUi.ToolTip = "动态收件箱：$inUnreadCnt 条未读提醒"
                }
            } else {
                $btnInboxUi.Content = '通知'
                $btnInboxUi.BorderBrush = $conv.ConvertFromString('#374151')
                $btnInboxUi.Foreground = $conv.ConvertFromString('#E5E7EB')
                $btnInboxUi.BorderThickness = New-Object System.Windows.Thickness(1)
                $btnInboxUi.ToolTip = '动态收件箱（最近完成 / 待确认通知）'
            }
        }

        # 右键菜单：1大2 模式下把「升为主格」露出，其余模式收起；外部启动器槽位露出增强状态与显式选择项
        foreach ($sm in @(if ($null -ne $state.SlotMenus) { $state.SlotMenus } else { @() })) {
            if ($null -eq $sm -or $null -eq $sm.Promote) { continue }
            $smIdx = [int]$sm.Index
            $showPromote = ($isFocusLike -and $smIdx -ge 1)
            $sm.Promote.Visibility = if ($showPromote) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            # 分割线随「升为主格」一起隐藏，避免底部多出一条空白线
            if ($null -ne $sm.Separator) {
                $sm.Separator.Visibility = if ($showPromote) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
            $sm.Restart.IsEnabled = -not [bool]$state.SlotActionBusy[$smIdx]
            $sm.Stop.IsEnabled = -not [bool]$state.SlotActionBusy[$smIdx]

            $smTid = if ($smIdx -lt $order.Count) { [string]$order[$smIdx] } else { '' }
            if ($null -ne $sm.MuteSlot) {
                $isMutedMenu = Test-TaskWatcherSlotMuted -State $state.TaskWatcherState -ToolId $smTid
                $sm.MuteSlot.Header = if ($isMutedMenu) { '取消槽位静音' } else { '临时静音此槽位' }
                $sm.MuteSlot.IsEnabled = (-not [string]::IsNullOrWhiteSpace($smTid))
            }
            if ($null -ne $sm.MarkUnread) {
                $sm.MarkUnread.IsEnabled = (-not [string]::IsNullOrWhiteSpace($smTid))
            }
            $smTool = if (-not [string]::IsNullOrWhiteSpace($smTid) -and $state.Config.Tools.PSObject.Properties[$smTid]) { $state.Config.Tools.$smTid } else { $null }
            $smIsExt = Test-ToolUsesExternalLauncher -Tool $smTool
            $smExtSt = if ($smIsExt -and $null -ne $state.ExternalLaunchStates -and $state.ExternalLaunchStates.ContainsKey($smTid)) { $state.ExternalLaunchStates[$smTid] } else { $null }
            $smOff = if ($smIdx -lt $slotOffline.Count) { [bool]$slotOffline[$smIdx] } else { $true }
            $smExtCode = if ($null -ne $smExtSt -and $smExtSt.ContainsKey('StatusCode')) { [string]$smExtSt['StatusCode'] } elseif ($smOff) { 'NotStarted' } else { 'WaitingTargetWindow' }
            $smExtLbl = Get-ExternalLauncherStatusLabel -StatusCode $smExtCode

            if ($null -ne $sm.ExtStatus) {
                $sm.ExtStatus.Visibility = if ($smIsExt) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
                $sm.ExtStatus.Header = ("Codex++ 状态：$smExtLbl")
            }
            if ($null -ne $sm.ExtRestart) {
                $sm.ExtRestart.Visibility = if ($smIsExt) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
                $sm.ExtRestart.IsEnabled = -not [bool]$state.SlotActionBusy[$smIdx]
            }
            if ($null -ne $sm.ExtKeepNative) {
                $showKeep = ($smIsExt -and -not $smOff -and ($smExtCode -eq 'NativeMode' -or $smExtCode -eq 'EnhancedUnverified' -or $smExtCode -eq 'EnhancedLost'))
                $sm.ExtKeepNative.Visibility = if ($showKeep) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
            if ($null -ne $sm.ExtNativeFallback) {
                $showNativeFb = ($smIsExt -and $smOff)
                $sm.ExtNativeFallback.Visibility = if ($showNativeFb) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
            if ($null -ne $sm.ExtConfig) {
                $sm.ExtConfig.Visibility = if ($smIsExt) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
            }
        }

        $state.Controls['BtnMode'].Content = ('布局: ' + (Get-ModeDisplayLabel -Mode ([string]$state.Config.Mode)))
        $enabledForTip = @(Resolve-LayoutModeList -Layouts @($state.Config.EnabledLayouts))
        if ($enabledForTip.Count -lt 2) {
            $state.Controls['BtnMode'].ToolTip = '当前仅启用 1 个布局，请在「设置 → 布局启用开关」中勾选更多布局后即可切换'
        } else {
            $tipOrder = @($enabledForTip | ForEach-Object { Get-ModeDisplayLabel -Mode ([string]$_) })
            $state.Controls['BtnMode'].ToolTip = ('左键循环切换：' + ($tipOrder -join ' → '))
        }
        $pct = [int][Math]::Round([double]$state.Config.PrimaryRatio * 100)
        $state.Controls['BtnRatio'].Content = "主$pct%"
        $state.Controls['BtnRatio'].ToolTip = '主格比例调整（仅 1大2 模式支持换位与比例调整）'
        $state.Controls['BtnRatio'].Visibility = if ($isFocus) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        $state.Controls['BtnExitZoom'].Visibility = if ($state.ZoomedSlot -ge 0) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }

        if ([bool]$state.Config.LinkGroupEnabled) {
            $state.Controls['BtnLink'].Content = '联动:开'
            $state.Controls['BtnLink'].BorderBrush = $conv.ConvertFromString('#10B981')
            $state.Controls['BtnLink'].Foreground = $conv.ConvertFromString('#6EE7B7')
        } else {
            $state.Controls['BtnLink'].Content = '联动:关'
            $state.Controls['BtnLink'].BorderBrush = $conv.ConvertFromString('#4B5563')
            $state.Controls['BtnLink'].Foreground = $conv.ConvertFromString('#9CA3AF')
        }

        if ([bool]$state.Config.SingleAltTabMode) {
            $state.Controls['BtnSingleAltTab'].Content = '单AltTab:开'
            $state.Controls['BtnSingleAltTab'].BorderBrush = $conv.ConvertFromString('#8B5CF6')
            $state.Controls['BtnSingleAltTab'].Foreground = $conv.ConvertFromString('#DDD6FE')
        } else {
            $state.Controls['BtnSingleAltTab'].Content = '单AltTab:关'
            $state.Controls['BtnSingleAltTab'].BorderBrush = $conv.ConvertFromString('#4B5563')
            $state.Controls['BtnSingleAltTab'].Foreground = $conv.ConvertFromString('#9CA3AF')
        }

        $state.Controls['BtnMinRestore'].Content = if ($state.GroupMinimized) { '还原' } else { '收起' }

        # 顶栏精简模式：收纳低频按钮进设置中心
        $declutter = $true
        if ($state.Config.PSObject.Properties['TopBarDeclutter']) { $declutter = [bool]$state.Config.TopBarDeclutter }
        foreach ($dn in @('BtnLink', 'BtnSingleAltTab', 'BtnCompactRestart')) {
            $dc = $state.Controls[$dn]
            if ($null -ne $dc) {
                $dc.Visibility = if ($declutter) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
            }
        }
        if ($null -ne $state.Theme -and $null -ne $state.Controls['BtnSettings']) {
            try { $state.Controls['BtnSettings'].Foreground = $conv.ConvertFromString([string]$state.Theme.Accent) } catch { }
        }
    }.GetNewClosure()

    # ── 任务完成提醒巡检（HealthTimer 2.5s 内调用；EnableTaskWatcher=false 时零开销）──
    $taskWatcherTick = {
        try {
            $cfg = $state.Config
            if ($null -eq $cfg) { return }
            $watcherOn = $true
            if ($cfg.PSObject.Properties['EnableTaskWatcher']) { $watcherOn = [bool]$cfg.EnableTaskWatcher }
            if (-not $watcherOn) { return }

            $order = @(Get-ActiveSlotOrder -Config $cfg)
            if ($null -eq $state.TaskWatcherState) {
                $state.TaskWatcherState = New-TaskWatcherState -ToolIds $order -SilenceSeconds (Get-TaskWatcherStartupSilenceSeconds)
            } else {
                [void](Sync-TaskWatcherSlotIds -State $state.TaskWatcherState -ToolIds $order)
            }

            $fg = [IntPtr]::Zero
            try { $fg = [Workbench.Native.Win32Api]::GetActiveForegroundWindow() } catch { $fg = [IntPtr]::Zero }
            $slotHwnds = @(if ($null -ne $state.SlotHwnds) { $state.SlotHwnds } else { @() })
            $twSlotCount = [Math]::Max(4, [Math]::Max($order.Count, $slotHwnds.Count))
            $focused = @()
            for ($i = 0; $i -lt $twSlotCount; $i++) {
                $isFoc = $false
                if ($i -lt $slotHwnds.Count) {
                    $h = [IntPtr]$slotHwnds[$i]
                    if ($h -ne [IntPtr]::Zero -and $fg -ne [IntPtr]::Zero -and $h -eq $fg) { $isFoc = $true }
                }
                $focused += $isFoc
            }

            $busyMin = 15.0
            $idleConfirm = 4.0
            if ($cfg.PSObject.Properties['TaskBusyMinSeconds']) { $busyMin = [double]$cfg.TaskBusyMinSeconds }
            if ($cfg.PSObject.Properties['TaskIdleConfirmSeconds']) { $idleConfirm = [double]$cfg.TaskIdleConfirmSeconds }
            $badgeOn = $true
            if ($cfg.PSObject.Properties['TaskNotifyBadge']) { $badgeOn = [bool]$cfg.TaskNotifyBadge }
            $soundOn = $false
            if ($cfg.PSObject.Properties['TaskNotifySound']) { $soundOn = [bool]$cfg.TaskNotifySound }
            $toastOn = $false
            if ($cfg.PSObject.Properties['TaskNotifyToast']) { $toastOn = [bool]$cfg.TaskNotifyToast }
            $hookOn = $false
            if ($cfg.PSObject.Properties['TaskNotifyWebhook']) { $hookOn = [bool]$cfg.TaskNotifyWebhook }
            $provider = 'WeCom'
            if ($cfg.PSObject.Properties['WebhookProvider']) { $provider = [string]$cfg.WebhookProvider }
            $hookUrl = ''
            if ($cfg.PSObject.Properties['WebhookUrl']) { $hookUrl = [string]$cfg.WebhookUrl }
            $focusPolicy = 'SmartAfk'
            if ($cfg.PSObject.Properties['TaskNotifyFocusPolicy']) { $focusPolicy = Resolve-TaskNotifyFocusPolicy -Value ([string]$cfg.TaskNotifyFocusPolicy) }
            $userIdleSec = 0.0
            try { $userIdleSec = [double][Workbench.Native.Win32Api]::GetUserIdleSeconds() } catch { $userIdleSec = 0.0 }

            # 带上槽位句柄 + 离线标记：TaskWatcher 据此只统计「活窗口绑定的 PID + 子进程树」，
            # 没有活窗口的槽位直接不采样并归零（根治「Gemini 没开却推任务完成」）
            $events = @(Invoke-TaskWatcherPatrol -State $state.TaskWatcherState -Config $cfg -FocusedSlot $focused -BusyMinSeconds $busyMin -IdleConfirmSeconds $idleConfirm -UserIdleSeconds $userIdleSec -FocusPolicy $focusPolicy -SlotHwnds @($state.SlotHwnds) -SlotOffline @($state.SlotOffline) -Log $writeWorkbenchLog)
            $badgeChanged = $false

            foreach ($ev in $events) {
                $idx = [int]$ev.SlotIndex
                $tid = ''
                $toolName = ''
                if ($idx -ge 0 -and $idx -lt $order.Count) {
                    $tid = [string]$order[$idx]
                    try { $toolName = [string]$cfg.Tools.$tid.DisplayName } catch { $toolName = $tid }
                } elseif ($ev.PSObject.Properties['ToolId']) {
                    $tid = [string]$ev.ToolId
                    $toolName = $tid
                }
                $appName = Get-WorkbenchDisplayName -Config $cfg
                $evKind = if ($ev.PSObject.Properties['EventKind'] -and [string]::Equals([string]$ev.EventKind, 'NeedsInput', [System.StringComparison]::OrdinalIgnoreCase)) { 'NeedsInput' } else { 'Done' }
                $evPreview = if ($ev.PSObject.Properties['Preview'] -and $null -ne $ev.Preview) { [string]$ev.Preview } else { '' }
                $evDoneUtc = if ($ev.PSObject.Properties['DoneUtc'] -and $null -ne $ev.DoneUtc) { [datetime]$ev.DoneUtc } else { [DateTime]::UtcNow }
                $isSlotMuted = Test-TaskWatcherSlotMuted -State $state.TaskWatcherState -ToolId $tid
                $includeHookPreview = ($cfg.PSObject.Properties['TaskNotifyWebhookIncludePreview'] -and [bool]$cfg.TaskNotifyWebhookIncludePreview)

                [void](Add-TaskWatcherInboxItem -State $state.TaskWatcherState -SlotIndex $idx -ToolId $tid -ToolName $toolName -EventKind $evKind -DurationSec ([int]$ev.DurationSec) -Preview $evPreview -EventUtc $evDoneUtc -Muted $isSlotMuted -IsUnread $badgeOn)
                $localMsg = Get-TaskWatcherMessageText -AppDisplayName $appName -ToolName $toolName -DurationSec ([int]$ev.DurationSec) -EventKind $evKind -Preview $evPreview -IncludePreview $true
                $hookMsg = Get-TaskWatcherMessageText -AppDisplayName $appName -ToolName $toolName -DurationSec ([int]$ev.DurationSec) -EventKind $evKind -Preview $evPreview -IncludePreview $includeHookPreview
                & $writeWorkbenchLog ("[TaskWatcher] slot={0} tool={1} kind={2} dur={3}s muted={4}" -f $idx, $toolName, $evKind, [int]$ev.DurationSec, $isSlotMuted)
                if ($badgeOn) {
                    $unreadNew = @(if ($null -ne $state.TaskUnread) { $state.TaskUnread } else { @() })
                    $unreadKindNew = @(if ($null -ne $state.TaskUnreadKind) { $state.TaskUnreadKind } else { @() })
                    while ($unreadNew.Count -le $idx) { $unreadNew += $false }
                    while ($unreadKindNew.Count -le $idx) { $unreadKindNew += '' }
                    $unreadNew[$idx] = $true
                    $unreadKindNew[$idx] = $evKind
                    $state.TaskUnread = $unreadNew
                    $state.TaskUnreadKind = $unreadKindNew
                    $badgeChanged = $true
                } else {
                    [void](Clear-TaskWatcherUnread -State $state.TaskWatcherState -SlotIndex $idx)
                }
                if ($isSlotMuted) {
                    & $writeWorkbenchLog ("[TaskWatcher] slot={0} tool={1} sound/toast/webhook suppressed (muted=True)" -f $idx, $toolName)
                } else {
                    if ($soundOn) {
                        try { [System.Media.SystemSounds]::Asterisk.Play() } catch { }
                    }
                    if ($toastOn -and $null -ne $state.NotifyIcon) {
                        $toastTitle = if ($evKind -eq 'NeedsInput') { "$appName 等你确认" } else { "$appName 任务完成" }
                        try { $state.NotifyIcon.ShowBalloonTip(4000, $toastTitle, $localMsg, [System.Windows.Forms.ToolTipIcon]::Info) } catch { }
                    }
                    if ($hookOn) {
                        $req = Build-WebhookRequest -Provider $provider -Url $hookUrl -Message $hookMsg -AppDisplayName $appName -ToolName $toolName -DurationSec ([int]$ev.DurationSec) -EventKind $evKind -Preview $evPreview -IncludePreview $includeHookPreview
                        if ($req.Valid) {
                            $job = Send-WebhookNotificationAsync -Request $req -TimeoutMs 5000 -OnLog $writeWorkbenchLog
                            if ($null -ne $job) {
                                $pend = @(if ($null -ne $state.TaskWatcherState.PendingWebhook) { $state.TaskWatcherState.PendingWebhook } else { @() })
                                $pend += $job
                                $state.TaskWatcherState.PendingWebhook = $pend
                            }
                        } else {
                            & $writeWorkbenchLog ("[TaskWatcher] webhook skipped: " + [string]$req.Error)
                        }
                    }
                }
            }

            # 聚焦该槽位窗口 / 点击该槽位胶囊 -> 自动熄灭未读提醒（尊重手动标回未读的当拍锚定）
            $twSlotsNow = @($state.TaskWatcherState.Slots)
            for ($i = 0; $i -lt $twSlotsNow.Count; $i++) {
                $slot = $twSlotsNow[$i]
                if ($null -eq $slot) { continue }
                if (-not [bool]$slot.HasUnreadDone) { continue }
                $isFocSlotNow = (($i -lt $focused.Count -and $focused[$i]) -or [int]$state.SelectedSlot -eq $i)
                $pinnedFoc = ($slot.PSObject.Properties['ManualUnreadPinnedFocus'] -and [bool]$slot.ManualUnreadPinnedFocus)
                if ($pinnedFoc) {
                    if (-not $isFocSlotNow) {
                        $slot.ManualUnreadPinnedFocus = $false
                    }
                    continue
                }
                if ($isFocSlotNow) {
                    if (Clear-TaskWatcherUnread -State $state.TaskWatcherState -SlotIndex $i) {
                        $unreadClear = @(if ($null -ne $state.TaskUnread) { $state.TaskUnread } else { @() })
                        $unreadKindClear = @(if ($null -ne $state.TaskUnreadKind) { $state.TaskUnreadKind } else { @() })
                        if ($i -lt $unreadClear.Count) { $unreadClear[$i] = $false }
                        if ($i -lt $unreadKindClear.Count) { $unreadKindClear[$i] = '' }
                        $state.TaskUnread = $unreadClear
                        $state.TaskUnreadKind = $unreadKindClear
                        $badgeChanged = $true
                    }
                }
            }
            if ($badgeChanged) {
                & $refreshBarUI
                if ($null -ne $state.RefreshInboxPopup -and $null -ne $state.InboxPopup -and [bool]$state.InboxPopup.IsOpen) {
                    & $state.RefreshInboxPopup
                }
            }
            [void](Receive-TaskWatcherWebhook -State $state.TaskWatcherState -OnLog $writeWorkbenchLog)
        } catch { }
    }.GetNewClosure()
    $state.TaskWatcherTick = $taskWatcherTick

    # ── 启动护航期巡检：迟到窗口立即认领（可见 -> 精确矩形；隐藏 -> 立即最小化，绝不浮在桌面）──
    $startupSettlePass = {
        param([AllowNull()][array]$Windows = @())
        if ($null -eq $state.Config) { return 0 }
        if (-not (Test-StartupSettleActive -State $state)) { return 0 }
        $plan = $null
        try {
            $plan = Resolve-StartupSettlePlan -Config $state.Config -Windows $Windows -SlotOffline @($state.SlotOffline) -SlotHwnds @($state.SlotHwnds) -ModeHiddenHwnds @($state.ModeHiddenHwnds)
        } catch { return 0 }
        if ($null -eq $plan) { return 0 }
        $claimCount = (@($plan.VisibleClaims).Count + @($plan.HiddenClaims).Count)
        if ($claimCount -le 0) { return 0 }

        $applied = $null
        try { $applied = Invoke-StartupSettleApply -Plan $plan -State $state -Log $writeWorkbenchLog } catch { return 0 }
        if ($null -eq $applied -or [int]$applied.ChangedCount -le 0) { return 0 }
        if ($null -ne $state.StageBackdrop) { Update-StageBackdropLayout -StageCtx $state.StageBackdrop }

        # 可见槽位：通用链路（静默复原 → 精确对齐 → 置于底板之上 → 清任务栏闪烁）
        $mArr = [IntPtr[]]@($state.ManagedHwnds)
        foreach ($vc in @($applied.VisibleApplied)) {
            $idx = [int]$vc.SlotIndex
            $vh = [IntPtr]$vc.Hwnd
            if ($vh -eq [IntPtr]::Zero) { continue }
            $present = $null
            try {
                $present = Invoke-SlotWindowPresent -Config $state.Config -SlotIndex $idx -Hwnd $vh -TopBarHeight $state.BarHeightPx -ZoomedSlot ([int]$state.ZoomedSlot) -TopBarHwnd ([IntPtr]$state.TopBarHwnd) -BackdropHwnd ([IntPtr]$state.BackdropHwnd) -ManagedHwnds $mArr -LogPath $state.LogPath
            } catch { $present = $null }
            if ($null -ne $state.RepairSlotIfOversize) {
                $tidFix = [string](@(Get-ActiveSlotOrder -Config $state.Config))[$idx]
                & $state.RepairSlotIfOversize $idx $tidFix
            }
            $restored = if ($null -ne $present) { [bool]$present.Restored } else { $false }
            $above = if ($null -ne $present) { [bool]$present.AboveBackdrop } else { $false }
            $lkArr = @(if ($null -ne $state.LastKnownSlotHwnds) { $state.LastKnownSlotHwnds } else { @() })
            if ($idx -lt $lkArr.Count) { $state.LastKnownSlotHwnds[$idx] = $vh }
            $tidLk = [string]$vc.ToolId
            if ($null -ne $state.LastKnownToolHwnds -and -not [string]::IsNullOrWhiteSpace($tidLk)) {
                $state.LastKnownToolHwnds[$tidLk] = $vh
            }
            & $writeWorkbenchLog ("[StartupSettle] visible slot={0} tool={1} restored={2} aboveBackdrop={3}" -f $idx, [string]$vc.ToolId, $restored, $above)
            try {
                $tidClaim = [string]$vc.ToolId
                if ($null -ne $state.LaunchIssuedTicks -and $state.LaunchIssuedTicks.ContainsKey($tidClaim)) {
                    $sinceMs = [int](([DateTime]::UtcNow - [datetime]$state.LaunchIssuedTicks[$tidClaim]).TotalMilliseconds)
                    & $writeWorkbenchLog ("[StartupSettle] timing tool={0} sinceLaunch={1}ms" -f $tidClaim, $sinceMs)
                }
            } catch { }
            try {
                $needClaimLen = [Math]::Max(4, @($state.SlotHwnds).Count)
                if ($null -eq $state.SlotClaimedAtTicks -or @($state.SlotClaimedAtTicks).Count -lt $needClaimLen) {
                    $newClaims = @()
                    for ($zci = 0; $zci -lt $needClaimLen; $zci++) { $newClaims += [long]0 }
                    $state.SlotClaimedAtTicks = $newClaims
                }
                if ($idx -ge 0 -and $idx -lt @($state.SlotClaimedAtTicks).Count) { $state.SlotClaimedAtTicks[$idx] = [DateTime]::UtcNow.Ticks }
                if ($null -ne $state.SlotBounceMarks) {
                    foreach ($cpk in @(800, 2000)) {
                        $mk = [string]$idx + ":" + [string]$cpk
                        if ($state.SlotBounceMarks.ContainsKey($mk)) { $state.SlotBounceMarks.Remove($mk) }
                    }
                }
            } catch { }
        }
        # 隐藏槽位刚被最小化、可见槽位刚被搬动，都会有任务栏闪烁残留 -> 统一清红；同时补施单窗 Alt+Tab 隐藏，防止迟到窗口漏在任务栏
        try {
            $flashList = @()
            foreach ($hh in @($state.SlotHwnds)) { if ($null -ne $hh -and [IntPtr]$hh -ne [IntPtr]::Zero) { $flashList += [IntPtr]$hh } }
            foreach ($hh in @($state.ModeHiddenHwnds)) { if ($null -ne $hh -and [IntPtr]$hh -ne [IntPtr]::Zero) { $flashList += [IntPtr]$hh } }
            if ($flashList.Count -gt 0) {
                if ([bool]$state.Config.SingleAltTabMode -and $null -ne $applyAltTabStyles) {
                    & $applyAltTabStyles $true ([IntPtr[]]$flashList)
                }
                [void](Clear-WindowFlash -Hwnds ([IntPtr[]]$flashList) -LogPath $state.LogPath)
            }
        } catch { }
        try {
            $alive = @($state.SlotHwnds | Where-Object { $_ -ne [IntPtr]::Zero })
            if ($alive.Count -gt 0) {
                $state.ManagedHwnds = $alive
                if ($state.TopBarHwnd -ne [IntPtr]::Zero -and $state.LinkController.IsHookActive) {
                    $state.LinkController.UpdateManagedWindows($state.TopBarHwnd, [IntPtr[]]$alive, $state.BackdropHwnd)
                }
            }
        } catch { }
        if ($null -ne $state.ApplyWindowStyle) { & $state.ApplyWindowStyle }
        # 护航认领后同样复核分层：可见槽位必须压在底板之上
        if ($null -ne $state.ZOrderFix) { & $state.ZOrderFix 'settle' }
        & $refreshBarUI
        return [int]$applied.ChangedCount
    }.GetNewClosure()
    $state.StartupSettlePass = $startupSettlePass

    # 皮肤主题应用：顶栏 + 舞台底板（StageBackdrop.Apply-StageTheme）
    $applyTheme = {
        $preset = Get-WorkbenchThemePreset -Name ([string]$state.Config.ThemeName)
        $state.Theme = $preset
        $conv = New-Object System.Windows.Media.BrushConverter
        try {
            $topColor = [System.Windows.Media.ColorConverter]::ConvertFromString([string]$preset.TopBarBg)
            $topBrush = New-Object System.Windows.Media.SolidColorBrush($topColor)
            $topBrush.Opacity = 0.96
            $win.Background = $topBrush
            $win.BorderBrush = $conv.ConvertFromString([string]$preset.CardBorder)
            $state.Controls['TxtStatus'].Foreground = $conv.ConvertFromString([string]$preset.TextSecondary)
            $state.Controls['BtnAlign'].Background = $conv.ConvertFromString([string]$preset.Accent)
            $state.Controls['BtnAlign'].BorderBrush = $conv.ConvertFromString([string]$preset.Accent)
            if ($null -ne $state.Controls['BtnSettings']) {
                $state.Controls['BtnSettings'].Foreground = $conv.ConvertFromString([string]$preset.Accent)
            }
        } catch { }
        $state.Config.BackdropColor = [string]$preset.StageBg
        if ($null -ne $state.StageBackdrop) {
            try { Apply-StageTheme -StageCtx $state.StageBackdrop } catch { }
        }
        if ($null -ne $state.RefreshSlotMenuTheme) { & $state.RefreshSlotMenuTheme }
        & $refreshBarUI
    }.GetNewClosure()
    $state.ApplyTheme = $applyTheme

    # 顶栏 PG: 代理 IP 按 IpPrivacyMode 四档实时格式化
    $refreshProxyDisplay = {
        param([string]$Ip = '')
        if (-not [string]::IsNullOrWhiteSpace($Ip)) { $state.ProxyExitIp = $Ip }
        $btn = $state.Controls['BtnProxy']
        if ($null -eq $btn) { return }
        $ip = [string]$state.ProxyExitIp
        $modeName = 'Masked'
        if ($state.Config.PSObject.Properties['IpPrivacyMode'] -and -not [string]::IsNullOrWhiteSpace([string]$state.Config.IpPrivacyMode)) {
            $modeName = [string]$state.Config.IpPrivacyMode
        }
        if ([string]::IsNullOrWhiteSpace($ip)) {
            $btn.Content = '● PG:检测中'
            $btn.ToolTip = '点击手动复检 ProxyGate'
            return
        }
        $conv = New-Object System.Windows.Media.BrushConverter
        $btn.Foreground = $conv.ConvertFromString('#34D399')
        $btn.BorderBrush = $conv.ConvertFromString('#065F46')
        $shown = Format-IpPrivacyText -Ip $ip -Mode $modeName
        switch ($modeName) {
            'DotOnly' {
                $btn.Content = '●'
                $btn.ToolTip = "ProxyGate 正常（IP 仅显示绿点）`n出口 IP: $ip"
            }
            'Hidden' {
                $btn.Content = '● PG'
                $btn.ToolTip = 'ProxyGate 正常（出口 IP 已隐藏）'
            }
            default {
                $btn.Content = "● PG: $shown"
                $btn.ToolTip = "ProxyGate 出口 IP: $shown（点击复检）"
            }
        }
    }.GetNewClosure()
    $state.RefreshProxyDisplay = $refreshProxyDisplay

    $syncMoveResizeLock = {
        $policy = 'Focus1Plus2Only'
        if ($state.Config.PSObject.Properties['DragLockPolicy'] -and -not [string]::IsNullOrWhiteSpace([string]$state.Config.DragLockPolicy)) {
            $policy = [string]$state.Config.DragLockPolicy
        }
        $lockState = Resolve-DragLockState -Mode ([string]$state.Config.Mode) -ZoomedSlot ([int]$state.ZoomedSlot) -DragLockPolicy $policy
        if ($null -ne $state.LinkController) {
            $state.LinkController.SetMoveSizeLocked([bool]$lockState.MoveLocked)
        }
        $allLocks = @(if ($null -ne $state.ManagedHwnds) { $state.ManagedHwnds })
        foreach ($lh in $allLocks) {
            if ($lh -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($lh)) {
                if ([bool]$lockState.MoveLocked) {
                    [Workbench.Native.Win32Api]::SetWindowMoveResizeLocked($lh, $true, $true)
                } else {
                    # 允许拖拽标题栏换位（Focus1Plus2Only / FreeAll），SC_SIZE/SC_MAXIMIZE 始终锁定
                    [Workbench.Native.Win32Api]::SetWindowMoveResizeLocked($lh, $false, $true)
                }
            }
        }
    }.GetNewClosure()

    # 窗口圆角风格 + 聚焦窗外框主题色高亮（DWMWA_WINDOW_CORNER_PREFERENCE / DWMWA_BORDER_COLOR）
    $applyWindowStyle = {
        $cornerMode = 'Round'
        if ($state.Config.PSObject.Properties['WindowCornerMode'] -and -not [string]::IsNullOrWhiteSpace([string]$state.Config.WindowCornerMode)) {
            $cornerMode = [string]$state.Config.WindowCornerMode
        }
        $cornerValue = Resolve-WorkbenchCornerPreferenceValue -CornerMode $cornerMode
        $glow = $true
        if ($state.Config.PSObject.Properties['ActiveBorderGlow']) { $glow = [bool]$state.Config.ActiveBorderGlow }
        $preset = $state.Theme
        if ($null -eq $preset) { $preset = Get-WorkbenchThemePreset -Name ([string]$state.Config.ThemeName) }
        $accentRef = [Workbench.Native.Win32Api]::HexColorToColorRef([string]$preset.Accent)
        $defaultRef = [Workbench.Native.Win32Api]::DwmColorDefault
        $activeHwnd = [IntPtr]::Zero
        if ($null -ne $state.LinkController) { $activeHwnd = [IntPtr]$state.LinkController.LastActiveAiHwnd }
        $hwnds = @(if ($null -ne $state.ManagedHwnds) { $state.ManagedHwnds } else { @() })
        foreach ($wh in $hwnds) {
            if ($wh -eq [IntPtr]::Zero -or -not [Workbench.Native.Win32Api]::IsWindow([IntPtr]$wh)) { continue }
            [void][Workbench.Native.Win32Api]::SetWindowCornerPreference([IntPtr]$wh, $cornerValue)
            if ($glow -and $activeHwnd -ne [IntPtr]::Zero -and [IntPtr]$wh -eq $activeHwnd) {
                [void][Workbench.Native.Win32Api]::SetWindowBorderColor([IntPtr]$wh, $accentRef)
            } else {
                [void][Workbench.Native.Win32Api]::SetWindowBorderColor([IntPtr]$wh, $defaultRef)
            }
        }
    }.GetNewClosure()

    # 尺寸超格自愈：某客户端未按配置缩放运行（如 WorkBuddy 以 175% 启动，最小 1400x1050）时，
    # 后台按配置参数（--force-device-scale-factor=1.0）重开该客户端，避免它撑破 2×2 单格。
    # 顶栏状态摘要：统一由 SlotOffline 计算，供巡检/认领/兜底路径共用，避免状态文字滞留
    $updateSlotStatus = {
        try {
            $orderS = @(Get-ActiveSlotOrder -Config $state.Config)
            $targetS = Get-ModeCapacity -Mode ([string]$state.Config.Mode)
            $onlineS = 0
            $offNamesS = @()
            for ($oi = 0; $oi -lt [Math]::Min($targetS, $orderS.Count); $oi++) {
                if ([bool]$state.SlotOffline[$oi]) { $offNamesS += $state.Config.Tools.($orderS[$oi]).DisplayName } else { $onlineS++ }
            }
            $shortS = Get-ModeDisplayLabel -Mode ([string]$state.Config.Mode)
            if ($offNamesS.Count -gt 0) {
                & $setStatus "$onlineS/$targetS [$shortS] 离线:$($offNamesS -join '、')" '#FBBF24'
            } else {
                & $setStatus "$onlineS/$targetS [$shortS]" '#34D399'
            }
        } catch { }
    }.GetNewClosure()
    $state.UpdateSlotStatus = $updateSlotStatus

    # 认领/接入后若窗口仍超出自己的格子（典型：175% 缩放的 Electron），触发一次缩放自愈
    $repairSlotIfOversize = {
        param([int]$SlotIndex, [string]$ToolId)
        try {
            if ($null -eq $state.StartScaleRepair) { return }
            if ($SlotIndex -lt 0 -or $SlotIndex -ge @($state.SlotHwnds).Count) { return }
            $h = [IntPtr]$state.SlotHwnds[$SlotIndex]
            if ($h -eq [IntPtr]::Zero) { return }
            $waNow = ([Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()).WorkArea
            $rectNow = Get-SlotTargetRect -Config $state.Config -WorkArea $waNow -SlotIndex $SlotIndex -TopBarHeight $state.BarHeightPx -ZoomedSlot ([int]$state.ZoomedSlot)
            if ($null -eq $rectNow) { return }
            $dNow = [Workbench.Native.Win32Api]::GetWindowDwmRect($h)
            $overW = ([int]$dNow.Right - [int]$dNow.Left) - [int]$rectNow.Width
            $overH = ([int]$dNow.Bottom - [int]$dNow.Top) - [int]$rectNow.Height
            if ($overW -gt 2 -or $overH -gt 2) {
                $toolCfgOver = $null
                if ($null -ne $state.Config -and $null -ne $state.Config.Tools -and $state.Config.Tools.PSObject.Properties[$ToolId]) {
                    $toolCfgOver = $state.Config.Tools.$ToolId
                }
                if ($null -ne $toolCfgOver -and (Test-ToolUsesExternalLauncher -Tool $toolCfgOver)) {
                    if (-not $state.ScaleRepairAttempted.ContainsKey($ToolId)) {
                        $state.ScaleRepairAttempted[$ToolId] = $true
                        & $writeWorkbenchLog ("[Oversize] slot={0} tool={1} actual={2}x{3} cell={4}x{5} (ExternalLauncher: configure --force-device-scale-factor=1.0 in launcher codexExtraArgs)" -f $SlotIndex, $ToolId, ([int]$dNow.Right - [int]$dNow.Left), ([int]$dNow.Bottom - [int]$dNow.Top), [int]$rectNow.Width, [int]$rectNow.Height)
                    }
                } else {
                    & $writeWorkbenchLog ("[Oversize] slot={0} tool={1} actual={2}x{3} cell={4}x{5} -> scale repair" -f $SlotIndex, $ToolId, ([int]$dNow.Right - [int]$dNow.Left), ([int]$dNow.Bottom - [int]$dNow.Top), [int]$rectNow.Width, [int]$rectNow.Height)
                    & $state.StartScaleRepair $ToolId
                }
            }
        } catch { }
    }.GetNewClosure()
    $state.RepairSlotIfOversize = $repairSlotIfOversize

    $startScaleRepair = {
        param([string]$ToolId)
        if ([string]::IsNullOrWhiteSpace($ToolId) -or $state.IsExiting) { return }
        if ($state.ScaleRepairAttempted.ContainsKey($ToolId)) { return }
        $state.ScaleRepairAttempted[$ToolId] = $true
        try {
            if (-not (Test-ToolNeedsScaleRepair -Config $state.Config -ToolId $ToolId)) { return }
        } catch {
            return
        }
        $dName = [string]$state.Config.Tools.$ToolId.DisplayName
        & $setStatus "检测到 $dName 未按配置缩放运行（最小尺寸塞不进格子），正在后台重开..." '#FBBF24' '以 175% 缩放运行的 Electron 客户端最小尺寸会被放大到 1400x1050，无法塞进 2×2 单格'
        & $writeWorkbenchLog "[ScaleRepair] schedule tool=$ToolId"
        try {
            $ps = [powershell]::Create()
            [void]$ps.AddScript({
                param($ctrlPath, $cfg, $tid, $logPath)
                . $ctrlPath
                Invoke-ToolScaleRepair -Config $cfg -ToolId $tid -LogPath $logPath
            }).AddArgument((Join-Path $PSScriptRoot 'WindowController.ps1')).AddArgument($state.Config).AddArgument($ToolId).AddArgument($state.LogPath)
            $async = $ps.BeginInvoke()
            $state.ScaleRepairPs = $ps
            $state.ScaleRepairAsync = $async
            $rt = New-Object System.Windows.Threading.DispatcherTimer
            $rt.Interval = [TimeSpan]::FromMilliseconds(300)
            $rt.Tag = $state
            $state.ScaleRepairTimer = $rt
            $rt.Add_Tick({
                param($sender, $e)
                $st = $sender.Tag
                if ($null -eq $st) { $sender.Stop(); return }
                $a = $st.ScaleRepairAsync
                $p = $st.ScaleRepairPs
                if ($null -eq $a -or $null -eq $p) { $sender.Stop(); return }
                if (-not $a.IsCompleted) { return }
                $sender.Stop()
                try { [void]$p.EndInvoke($a) } catch { }
                try { $p.Dispose() } catch { }
                $st.ScaleRepairPs = $null
                $st.ScaleRepairAsync = $null
                $st.ScaleRepairTimer = $null
                if ($null -ne $st.WriteLog) { & $st.WriteLog '[ScaleRepair] completed' }
                if (-not $st.IsExiting) {
                    try { [void](& $st.ApplyAlignAndLink $false $null $null) } catch { }
                    if ($null -ne $st.StartPresenceWatch) { & $st.StartPresenceWatch }
                }
            })
            $rt.Start()
        } catch {
            & $writeWorkbenchLog ("[ScaleRepair] error: " + $_.Exception.Message)
        }
    }.GetNewClosure()
    $state.StartScaleRepair = $startScaleRepair
    $state.WriteLog = $writeWorkbenchLog

    $applyAlignAndLink = {
        param([bool]$LaunchMissing, $CustomWindows = $null, $CustomWorkArea = $null)
        try {
            $state.ZoomedSlot = -1
            $wa = if ($null -ne $CustomWorkArea) { $CustomWorkArea } else { ([Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()).WorkArea }
            $preferredToolMap = @{}
            if ($null -ne $state.LastKnownToolHwnds) {
                foreach ($tk in @($state.LastKnownToolHwnds.Keys)) {
                    $th = ConvertTo-SafeWindowHandle -Value $state.LastKnownToolHwnds[$tk]
                    if ($th -eq [IntPtr]::Zero) { continue }
                    if ($null -eq $CustomWindows -and -not [Workbench.Native.Win32Api]::IsWindow($th)) { continue }
                    $preferredToolMap[[string]$tk] = $th
                }
            }
            $res = Invoke-WorkbenchAlign -Config $state.Config -LaunchMissing:$LaunchMissing -TopBarHeight $state.BarHeightPx -CustomWindows $CustomWindows -CustomWorkArea $wa -PreferredToolHwnds $preferredToolMap -Log $writeWorkbenchLog -ExternalLaunchStates $state.ExternalLaunchStates
            $state.HasAlignedOnce = $true
            # 启动护航期：首次归位后 12s 内把巡检提速到 600ms（迟到窗口立即认领/隐藏），到期自动回 2500ms
            if (-not [bool]$state.StartupSettleArmed) {
                [void](Start-StartupSettle -State $state -DurationMs (Get-StartupSettleDurationMs -Config $state.Config) -IntervalMs (Get-StartupSettleIntervalMs) -Log $writeWorkbenchLog)
            }

            $activeTargetCount = Get-ModeCapacity -Mode ([string]$state.Config.Mode)
            $validHwnds = @($res.ManagedHwnds | Where-Object { $_ -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($_) })
            if ($null -eq $CustomWindows -and $validHwnds.Count -lt $activeTargetCount) {
                $freshHwnds = @(Get-ManagedWindowHandles -Config $state.Config | Where-Object { $_ -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($_) })
                if ($freshHwnds.Count -ge $validHwnds.Count) {
                    $validHwnds = $freshHwnds
                }
            }
            $state.ManagedHwnds = $validHwnds
            $state.ModeHiddenHwnds = if ($res.PSObject.Properties['HiddenHwnds']) { @($res.HiddenHwnds | Where-Object { $_ -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($_) }) } else { @() }

            $alignSlotLimit = [Math]::Min(@($res.Slots).Count, @($state.SlotHwnds).Count)
            for ($si = 0; $si -lt $alignSlotLimit; $si++) {
                $slotObj = $res.Slots[$si]
                $sh = if ($null -ne $slotObj -and $slotObj.Hwnd -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow([IntPtr]$slotObj.Hwnd)) { [IntPtr]$slotObj.Hwnd } else { [IntPtr]::Zero }
                $isModeHidden = (Test-SlotModeHidden -Mode ([string]$state.Config.Mode) -SlotIndex $si) -and $sh -ne [IntPtr]::Zero -and ($state.ModeHiddenHwnds -contains $sh)
                $slotPresent = if ($sh -eq [IntPtr]::Zero) {
                    $false
                } elseif ($isModeHidden) {
                    [Workbench.Native.Win32Api]::IsWindowVisibleAndUncloaked($sh)
                } else {
                    [Workbench.Native.Win32Api]::IsWindowPresentAndVisible($sh)
                }
                if ($sh -ne [IntPtr]::Zero) {
                    $state.LastKnownSlotHwnds[$si] = $sh
                    if ($null -ne $state.LastKnownToolHwnds -and $null -ne $slotObj -and -not [string]::IsNullOrWhiteSpace([string]$slotObj.ToolId)) {
                        $state.LastKnownToolHwnds[[string]$slotObj.ToolId] = $sh
                    }
                }
                $state.SlotHwnds[$si] = if ($slotPresent) { $sh } else { [IntPtr]::Zero }
                $state.SlotOffline[$si] = ($null -eq $slotObj -or $slotObj.Status -eq 'MissingWindow' -or -not $slotPresent)
            }

            $allBackup = if ($res.PSObject.Properties['AllFoundHwnds']) {
                @($res.AllFoundHwnds | Where-Object { $_ -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($_) })
            } else {
                $validHwnds
            }

            if ($state.TopBarHwnd -ne [IntPtr]::Zero) {
                $hwndArr = [IntPtr[]]$validHwnds
                $allArr = [IntPtr[]]$allBackup
                if (-not $state.LinkController.IsHookActive) {
                    [void]$state.LinkController.Start($state.TopBarHwnd, $hwndArr, [bool]$state.Config.LinkGroupEnabled, [bool]$state.Config.SingleAltTabMode)
                    $state.LinkController.SetBackdropWindow($state.BackdropHwnd)
                } else {
                    $state.LinkController.UpdateManagedWindows($state.TopBarHwnd, $hwndArr, $state.BackdropHwnd)
                    $state.LinkController.SetEnabled([bool]$state.Config.LinkGroupEnabled)
                    $state.LinkController.SetSingleAltTabMode([bool]$state.Config.SingleAltTabMode)
                }
                & $applyAltTabStyles ([bool]$state.Config.SingleAltTabMode) $allArr

                $anchor = [IntPtr]::Zero
                $lastActive = $state.LinkController.LastActiveAiHwnd
                if ($lastActive -ne [IntPtr]::Zero -and @($validHwnds | Where-Object { $_ -eq $lastActive }).Count -gt 0) {
                    $anchor = $lastActive
                }
                [Workbench.Native.Win32Api]::BringGroupToFront($state.TopBarHwnd, $hwndArr, $anchor, $state.BackdropHwnd, $false)
            }

            & $syncMoveResizeLock
            & $applyWindowStyle
            & $refreshBarUI
            # 整组归位/收起后统一清任务栏闪烁（Windows 标红残留），并对可见槽位补一次 Z-order 兜底
            try {
                $flashAll = @()
                foreach ($fh2 in @($state.SlotHwnds)) { if ($null -ne $fh2 -and [IntPtr]$fh2 -ne [IntPtr]::Zero) { $flashAll += [IntPtr]$fh2 } }
                foreach ($fh2 in @($state.ModeHiddenHwnds)) { if ($null -ne $fh2 -and [IntPtr]$fh2 -ne [IntPtr]::Zero) { $flashAll += [IntPtr]$fh2 } }
                if ($flashAll.Count -gt 0) { [void](Clear-WindowFlash -Hwnds ([IntPtr[]]$flashAll) -LogPath $state.LogPath) }
                $bdAlign = [IntPtr]$state.BackdropHwnd
                if ($bdAlign -ne [IntPtr]::Zero) {
                    for ($ai = 0; $ai -lt @($state.SlotHwnds).Count; $ai++) {
                        if (Test-SlotModeHidden -Mode ([string]$state.Config.Mode) -SlotIndex $ai) { continue }
                        $ah = [IntPtr]$state.SlotHwnds[$ai]
                        if ($ah -eq [IntPtr]::Zero) { continue }
                        $aAbove = $true
                        try { $aAbove = [bool][Workbench.Native.Win32Api]::IsWindowAbove($ah, $bdAlign) } catch { $aAbove = $true }
                        if ($aAbove) { continue }
                        try { [void](Set-SlotWindowAboveBackdrop -Hwnd $ah -BackdropHwnd $bdAlign -TopBarHwnd ([IntPtr]$state.TopBarHwnd)) } catch { }
                    }
                }
                # 稳定分层：显形被最小化/隐藏的槽位，并把底板精确压到最低可见槽位之下
                if ($null -ne $state.ZOrderFix) { & $state.ZOrderFix 'align' }
            } catch { }
            if ($null -ne $state.StageBackdrop) {
                Update-StageBackdropLayout -StageCtx $state.StageBackdrop -SlotRects @($res.Slots | ForEach-Object { $_.TargetRect })
            }
            $oversized = @($res.Slots | Where-Object { $_.PSObject.Properties['Oversize'] -and [bool]$_.Oversize })
            foreach ($o in $oversized) {
                if ($null -ne $state.StartScaleRepair) {
                    try { & $state.StartScaleRepair ([string]$o.ToolId) } catch { }
                }
            }
            $aligned = @($res.Slots | Where-Object { $_.Status -eq 'Aligned' }).Count
            $missing = @($res.Slots | Where-Object { $_.Status -eq 'MissingWindow' } | ForEach-Object { $_.DisplayName })
            $clamped = @($res.Slots | Where-Object { $_.PSObject.Properties['HitMinSizeClamp'] -and $_.HitMinSizeClamp } | ForEach-Object { $_.DisplayName })
            $tipSuffix = if (-not [string]::IsNullOrWhiteSpace($state.HotkeySummary)) { "`n$($state.HotkeySummary)" } else { '' }
            $shortMode = Get-ModeDisplayLabel -Mode ([string]$res.Mode)

            if ($missing.Count -gt 0) {
                $msg = "已对齐 $aligned/$activeTargetCount；离线: $($missing -join '、')"
                & $setStatus $msg '#FBBF24' ($msg + $tipSuffix)
            } elseif (-not [bool]$res.FeasibleZeroOverlap -and -not [string]::IsNullOrWhiteSpace([string]$res.ConflictMessage)) {
                $clampedHint = if ($clamped.Count -gt 0) { ($clamped -join '/') } else { 'DSH/WB' }
                $msg = "尺寸冲突($($res.ConflictMessage))，建议调整${clampedHint}缩放后重开"
                & $setStatus $msg '#FBBF24' ($msg + $tipSuffix)
            } elseif ($clamped.Count -gt 0) {
                $msg = "$aligned/$activeTargetCount [$shortMode]"
                & $setStatus $msg '#34D399' ("已动态让位零重叠对齐 $aligned/$activeTargetCount [$shortMode]$tipSuffix")
            } else {
                $msg = "$aligned/$activeTargetCount [$shortMode]"
                & $setStatus $msg '#34D399' ("已零重叠对齐 $aligned/$activeTargetCount [$shortMode]$tipSuffix")
            }
            return $res
        } catch {
            & $reportUiError '对齐异常' 'AlignError' $_
            return $null
        }
    }.GetNewClosure()

    $toggleSlotZoom = {
        param([int]$SlotIndex = -1)
        if ($state.GroupMinimized) { & $toggleMinRestore }
        if ($state.ZoomedSlot -ge 0 -and ($SlotIndex -lt 0 -or $SlotIndex -eq $state.ZoomedSlot)) {
            $state.ZoomedSlot = -1
            & $refreshBarUI
            if ($null -ne $state.StageBackdrop) {
                Update-StageBackdropLayout -StageCtx $state.StageBackdrop
            }
            [void](& $applyAlignAndLink $false $null $null)
            return
        }

        $slotHwnds = @(if ($null -ne $state.SlotHwnds) { $state.SlotHwnds })
        $order = @(Get-ActiveSlotOrder -Config $state.Config)
        $slotLimit = [Math]::Min($slotHwnds.Count, $order.Count)

        $targetIdx = $SlotIndex
        if ($targetIdx -lt 0) {
            $lastAi = $state.LinkController.LastActiveAiHwnd
            for ($si = 0; $si -lt $slotLimit; $si++) {
                if ([IntPtr]$slotHwnds[$si] -ne [IntPtr]::Zero -and [IntPtr]$slotHwnds[$si] -eq $lastAi) {
                    $targetIdx = $si
                    break
                }
            }
            if ($targetIdx -lt 0) {
                for ($si = 0; $si -lt $slotLimit; $si++) {
                    if ([IntPtr]$slotHwnds[$si] -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow([IntPtr]$slotHwnds[$si])) {
                        $targetIdx = $si
                        break
                    }
                }
            }
        }
        if ($targetIdx -lt 0 -or $targetIdx -ge $slotLimit) { return }
        $targetHwnd = [IntPtr]$slotHwnds[$targetIdx]
        if ($targetHwnd -eq [IntPtr]::Zero -or -not [Workbench.Native.Win32Api]::IsWindow($targetHwnd)) {
            & $setStatus "第 $($targetIdx + 1) 格离线，点击对应胶囊可单独启动" '#FBBF24'
            return
        }

        $state.ZoomedSlot = $targetIdx
        $waNow = ([Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()).WorkArea
        $stagePad = if ($state.Config.PSObject.Properties['StagePaddingPx']) { [Math]::Max(0, [int]$state.Config.StagePaddingPx) } else { 0 }
        $zr = Get-ZoomedPaneRect -WorkArea $waNow -TopBarHeight $state.BarHeightPx -StagePaddingPx $stagePad
        $mv = [Workbench.Native.Win32Api]::MoveWindowExact($targetHwnd, $zr.Left, $zr.Top, $zr.Right, $zr.Bottom, $zr.Top, $zr.Bottom)
        if ($null -ne $mv.ActualDwmFrame -and ($zr.Bottom - [int]$mv.ActualDwmFrame.Bottom) -gt 0 -and ($zr.Bottom - [int]$mv.ActualDwmFrame.Bottom) -le 24) {
            [void][Workbench.Native.Win32Api]::NudgeBottomEdgeTo($targetHwnd, $zr.Bottom)
        }
        $state.LinkController.SuppressDirectExitBriefly(350)
        $curManaged = @(if ($null -ne $state.ManagedHwnds) { $state.ManagedHwnds })
        $hwndArr = [IntPtr[]]$curManaged
        if (@($hwndArr | Where-Object { $_ -eq $targetHwnd }).Count -eq 0) {
            $hwndArr = [IntPtr[]]@($curManaged + @($targetHwnd))
            $state.LinkController.UpdateManagedWindows($state.TopBarHwnd, $hwndArr, $state.BackdropHwnd)
        }
        [Workbench.Native.Win32Api]::BringGroupToFront($state.TopBarHwnd, $hwndArr, $targetHwnd, $state.BackdropHwnd, $false)
        [void][Workbench.Native.Win32Api]::FocusWindow($targetHwnd)
        & $syncMoveResizeLock
        & $refreshBarUI
        if ($null -ne $state.StageBackdrop) {
            Update-StageBackdropLayout -StageCtx $state.StageBackdrop
        }
        $dName = $state.Config.Tools.($order[$targetIdx]).DisplayName
        & $setStatus "全屏:$dName" '#60A5FA' "单格全屏 [$dName]（再按 $($state.ActiveZoomHotkey) 或点「退出全屏」恢复）"
    }.GetNewClosure()

    $startSettleWatch = {
        param([int]$SlotIdx, [IntPtr]$TargetHwnd)
        if ($TargetHwnd -eq [IntPtr]::Zero -or -not [Workbench.Native.Win32Api]::IsWindow($TargetHwnd)) { return }
        try { if ($null -ne $state.SettleTimer) { $state.SettleTimer.Stop(); $state.SettleTimer = $null } } catch { }
        $delays = @(300, 500, 700, 1000) # 300ms, 800ms, 1500ms, 2500ms
        $swTimer = New-Object System.Windows.Threading.DispatcherTimer
        $swTimer.Interval = [TimeSpan]::FromMilliseconds($delays[0])
        $swTimer.Tag = @{ State = $state; SlotIdx = $SlotIdx; Hwnd = $TargetHwnd; Step = 0; Delays = $delays }
        $state.SettleTimer = $swTimer
        $swTimer.Add_Tick({
            param($sender, $e)
            $info = $sender.Tag
            if ($null -eq $info) { $sender.Stop(); return }
            $st = $info.State
            $h = [IntPtr]$info.Hwnd
            if ($null -eq $st -or $st.IsExiting -or $h -eq [IntPtr]::Zero -or -not [Workbench.Native.Win32Api]::IsWindowHealthyPresent($h)) {
                $sender.Stop(); $st.SettleTimer = $null; return
            }
            if (-not [Workbench.Native.Win32Api]::IsLeftMouseButtonDown()) {
                $waNow = ([Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()).WorkArea
                $targetRect = Get-SlotTargetRect -Config $st.Config -WorkArea $waNow -SlotIndex ([int]$info.SlotIdx) -TopBarHeight $st.BarHeightPx -ZoomedSlot $st.ZoomedSlot
                if ($null -ne $targetRect -and -not ($targetRect.PSObject.Properties['IsHidden'] -and [bool]$targetRect.IsHidden)) {
                    $curDwm = [Workbench.Native.Win32Api]::GetWindowDwmRect($h)
                    $devL = [Math]::Abs([int]$curDwm.Left - [int]$targetRect.Left)
                    $devT = [Math]::Abs([int]$curDwm.Top - [int]$targetRect.Top)
                    $devR = [Math]::Abs([int]$curDwm.Right - [int]$targetRect.Right)
                    $devB = [Math]::Abs([int]$curDwm.Bottom - [int]$targetRect.Bottom)
                    if ($devL -gt 24 -or $devT -gt 24 -or $devR -gt 24 -or $devB -gt 24) {
                        $mArr = [IntPtr[]]@(if ($null -ne $st.ManagedHwnds) { $st.ManagedHwnds })
                        [void](Invoke-SingleSlotAlign -Config $st.Config -SlotIndex ([int]$info.SlotIdx) -Hwnd $h -TopBarHeight $st.BarHeightPx -ZoomedSlot $st.ZoomedSlot -TopBarHwnd $st.TopBarHwnd -BackdropHwnd $st.BackdropHwnd -ManagedHwnds $mArr -CustomWorkArea $waNow)
                    }
                }
            }
            $info.Step = [int]$info.Step + 1
            if ($info.Step -ge @($info.Delays).Count) {
                $sender.Stop()
                $st.SettleTimer = $null
            } else {
                $sender.Interval = [TimeSpan]::FromMilliseconds([int]$info.Delays[$info.Step])
            }
        })
        $swTimer.Start()
    }.GetNewClosure()

    # ── 在线再探测：Electron 首窗常晚于启动等待，必须补一次「离线→在线」巡检 ──
    $startPresenceWatch = {
        param([int]$Attempts = 18, [int]$IntervalMs = 700)
        if ($null -ne $state.PresenceTimer) {
            try { $state.PresenceTimer.Stop() } catch { }
        }
        $pTimer = New-Object System.Windows.Threading.DispatcherTimer
        $pTimer.Interval = [TimeSpan]::FromMilliseconds([Math]::Max(250, $IntervalMs))
        $pTimer.Tag = @{ State = $state; Left = [int]$Attempts; Attempts = [int]$Attempts; Align = $applyAlignAndLink; TriedShortcut = @{} }
        $state.PresenceTimer = $pTimer
        $pTimer.Add_Tick({
            param($sender, $e)
            $info = $sender.Tag
            if ($null -eq $info) { $sender.Stop(); return }
            $st = $info.State
            if ($null -eq $st -or $st.IsExiting) {
                $sender.Stop()
                $st.PresenceTimer = $null
                return
            }
            $info.Left = [int]$info.Left - 1

            $sync = $null
            try {
                $liveWins = @([Workbench.Native.Win32Api]::EnumVisibleWindows())
                $sync = Sync-SlotPresenceFromWindows -Config $st.Config -Windows $liveWins -SlotOffline @($st.SlotOffline) -SlotHwnds @($st.SlotHwnds) -ZoomedSlot ([int]$st.ZoomedSlot)
            } catch {
                $sync = $null
            }

            if ($null -ne $sync -and [bool]$sync.Updated) {
                $offArr = @($sync.Offline)
                $hwArr = @($sync.Hwnds)
                $syncLim = [Math]::Min(@($st.SlotOffline).Count, $offArr.Count)
                for ($i = 0; $i -lt $syncLim; $i++) {
                    $st.SlotOffline[$i] = [bool]$offArr[$i]
                    $st.SlotHwnds[$i] = [IntPtr]$hwArr[$i]
                    if (-not [bool]$offArr[$i]) { $st.LastKnownSlotHwnds[$i] = [IntPtr]$hwArr[$i] }
                }
                foreach ($ci in @($sync.ChangedSlots)) {
                    if ($null -ne $st.StageBackdrop -and [int]$st.StageBackdrop.CallingSlot -eq [int]$ci) {
                        $st.StageBackdrop.CallingSlot = -1
                        $st.StageBackdrop.CallingMessage = ''
                    }
                }
                & $st.RefreshBarUI
                if ($null -ne $st.StageBackdrop) { Update-StageBackdropLayout -StageCtx $st.StageBackdrop }
                # 只补偿刚上线的槽位（单格对齐），避免为 1 个迟到窗口把 4 个窗口整体再搬一次
                $changedList = @($sync.ChangedSlots)
                if ($changedList.Count -ge 3) {
                    [void](& $info.Align $false $null $null)
                } else {
                    $mArr = [IntPtr[]]@($st.ManagedHwnds)
                    foreach ($ci in $changedList) {
                        $idx = [int]$ci
                        if ($idx -lt 0 -or $idx -ge @($st.SlotHwnds).Count) { continue }
                        $slotH = [IntPtr]$st.SlotHwnds[$idx]
                        if ($slotH -eq [IntPtr]::Zero) { continue }
                        try {
                            [void](Invoke-SlotWindowPresent -Config $st.Config -SlotIndex $idx -Hwnd $slotH -TopBarHeight $st.BarHeightPx -ZoomedSlot ([int]$st.ZoomedSlot) -TopBarHwnd $st.TopBarHwnd -BackdropHwnd $st.BackdropHwnd -ManagedHwnds $mArr -LogPath $st.LogPath)
                        } catch { }
                        if ($null -ne $st.RepairSlotIfOversize) {
                            $tidFix = [string](@(Get-ActiveSlotOrder -Config $st.Config))[$idx]
                            & $st.RepairSlotIfOversize $idx $tidFix
                        }
                    }
                    try {
                        $liveHwnds = @($st.SlotHwnds | Where-Object { $_ -ne [IntPtr]::Zero })
                        if ($liveHwnds.Count -gt 0) {
                            $st.ManagedHwnds = $liveHwnds
                            if ($st.TopBarHwnd -ne [IntPtr]::Zero -and $st.LinkController.IsHookActive) {
                                $st.LinkController.UpdateManagedWindows($st.TopBarHwnd, [IntPtr[]]$liveHwnds, $st.BackdropHwnd)
                            }
                            if ([bool]$st.Config.SingleAltTabMode -and $null -ne $st.ApplyAltTabStyles) {
                                $presStyleHwnds = @($liveHwnds) + @($st.ModeHiddenHwnds | Where-Object { $_ -ne [IntPtr]::Zero })
                                & $st.ApplyAltTabStyles $true ([IntPtr[]]$presStyleHwnds)
                            }
                        }
                    } catch { }
                }
            }

            # 快捷方式兜底：工具启动后仍无进程/无窗口时，用它自己的 .lnk（等价双击）再拉一次
            try {
                $orderFb = @(Get-ActiveSlotOrder -Config $st.Config)
                for ($fi = 0; $fi -lt [Math]::Min(@($st.SlotOffline).Count, $orderFb.Count); $fi++) {
                    if (-not [bool]$st.SlotOffline[$fi]) { continue }
                    if (Test-SlotModeHidden -Mode ([string]$st.Config.Mode) -SlotIndex $fi) { continue }
                    $tidFb = [string]$orderFb[$fi]
                    if ($info.TriedShortcut.ContainsKey($tidFb)) { continue }
                    if ($info.TriedShortcut.Count -ge 2) { break }
                    $toolFb = $null
                    if ($st.Config.Tools.PSObject.Properties[$tidFb]) { $toolFb = $st.Config.Tools.$tidFb }
                    if ($null -eq $toolFb) { continue }
                    # 外部启动器槽位（如 chatgpt -> Codex++）严禁走快捷方式兜底，否则会绕过 Codex++ 直接拉起原版客户端
                    if (Test-ToolUsesExternalLauncher -Tool $toolFb) { continue }
                    $procFb = (Get-ToolTargetProcessName -Tool $toolFb).Trim()
                    if ([string]::IsNullOrWhiteSpace($procFb)) { continue }
                    if (@(Get-Process -Name $procFb -ErrorAction SilentlyContinue).Count -gt 0) { continue }
                    # ProxyGate 正在跑（网络探测/正在拉起）：它的 .lnk 就是 Proxy 快捷方式，再点会二次触发 "already running" 弹窗
                    $fbGateInFlight = $false
                    try { $fbGateInFlight = [bool](Test-ProxyGateInFlight -Config $st.Config) } catch { $fbGateInFlight = $false }
                    if ($fbGateInFlight) { continue }
                    $lnkFb = Get-ToolShortcutPath -ToolId $tidFb -ToolConfig $toolFb
                    if ([string]::IsNullOrWhiteSpace($lnkFb)) { continue }
                    $info.TriedShortcut[$tidFb] = $true
                    if ($null -ne $st.WriteLog) { & $st.WriteLog "[ShortcutFallback] tool=$tidFb lnk=$lnkFb" }
                    if (Invoke-ToolShortcutLaunch -ShortcutPath $lnkFb -LogPath $st.LogPath) {
                        # 兜底启动后重建观察窗口：Electron 需要数秒才建窗，原倒计时可能已耗尽
                        $info.Left = [Math]::Max([int]$info.Left, [int]$info.Attempts)
                    }
                }
            } catch { }

            if ($null -ne $st.UpdateSlotStatus) { & $st.UpdateSlotStatus }

            $pending = 0
            foreach ($o in @($st.SlotOffline)) { if ([bool]$o) { $pending++ } }
            if ($pending -eq 0 -or [int]$info.Left -le 0) {
                $sender.Stop()
                $st.PresenceTimer = $null
                if ($null -ne $st.StageBackdrop -and [int]$st.StageBackdrop.CallingSlot -ge 0) {
                    $st.StageBackdrop.CallingSlot = -1
                    $st.StageBackdrop.CallingMessage = ''
                    Update-StageBackdropLayout -StageCtx $st.StageBackdrop
                }
                if ($pending -gt 0) {
                    & $st.SetStatus "仍有 $pending 个应用未就绪：可点对应胶囊单独重拉" '#FBBF24' '已停止自动重试（避免反复杀进程）；点胶囊可单独唤醒并归位'
                }
            }
        })
        $pTimer.Start()
    }.GetNewClosure()
    $state.StartPresenceWatch = $startPresenceWatch

    # ── 外部启动器增强连接异步探测（严格在后台 runspace 调用 --codex-plus-extension-mcp，绝不阻塞 UI 线程）──
    $startExternalEnhancedProbe = {
        param([string]$ToolId)
        if ([string]::IsNullOrWhiteSpace($ToolId) -or $state.IsExiting) { return }
        if ($null -ne $state.ExternalProbeAsync) { return }
        if (-not $state.Config.Tools.PSObject.Properties[$ToolId]) { return }
        $toolP = $state.Config.Tools.$ToolId
        if (-not (Test-ToolUsesExternalLauncher -Tool $toolP)) { return }
        $lpRaw = if ($toolP.PSObject.Properties['LauncherPath']) { [string]$toolP.LauncherPath } else { '' }
        if ([string]::IsNullOrWhiteSpace($lpRaw)) { return }

        if ($state.ExternalLaunchStates.ContainsKey($ToolId)) {
            $state.ExternalLaunchStates[$ToolId]['LastProbeUtc'] = [DateTime]::UtcNow
        } else {
            $tmoP = Get-ToolLauncherTimeoutMs -ToolConfig $toolP
            $trP = New-ExternalLauncherTrackState -ToolId $ToolId -LauncherPath (Resolve-ExpandedEnvPath -Path $lpRaw) -TimeoutMs $tmoP -InFlight $false -StatusCode 'WaitingTargetWindow'
            $trP['LastProbeUtc'] = [DateTime]::UtcNow
            $state.ExternalLaunchStates[$ToolId] = $trP
        }

        $slotP = [array]::IndexOf([string[]]@(Get-ActiveSlotOrder -Config $state.Config), $ToolId)
        if ($slotP -lt 0 -or $slotP -ge @($state.SlotHwnds).Count) { return }
        $probeHwnd = ConvertTo-SafeWindowHandle -Value $state.SlotHwnds[$slotP]
        $probeWinPid = if ($probeHwnd -ne [IntPtr]::Zero) { try { [int][Workbench.Native.Win32Api]::GetWindowProcessId($probeHwnd) } catch { 0 } } else { 0 }
        $state.ExternalProbeToolId = $ToolId
        $psP = [powershell]::Create()
        [void]$psP.AddScript({
            param($ctrlPath, $launcherPath, $toolIdArg, $winPidArg)
            . $ctrlPath
            $probe = Test-CodexPlusEnhancedConnection -LauncherPath $launcherPath -TimeoutMs 8000
            if ($null -ne $probe -and $probe.Probed -and $probe.Connected -and $winPidArg -gt 0) {
                $cmdP = Get-ProcessCommandLineById -ProcessId $winPidArg
                if ((Test-CommandLineHasCodexDebugPort -CommandLine $cmdP) -eq $false) {
                    $probe.Connected = $false
                    $probe.Error = 'matched-window-missing-cdp-flag'
                }
            }
            $busy = $null
            if ($null -ne $probe -and $probe.Probed -and -not $probe.Connected) {
                $busy = Test-ExternalTargetBusy -ToolId $toolIdArg
            }
            [PSCustomObject]@{ Probe = $probe; Busy = $busy }
        }).AddArgument((Join-Path $PSScriptRoot 'WindowController.ps1')).AddArgument($lpRaw).AddArgument($ToolId).AddArgument($probeWinPid)
        $asyncP = $psP.BeginInvoke()
        $state.ExternalProbePs = $psP
        $state.ExternalProbeAsync = $asyncP

        $pt = New-Object System.Windows.Threading.DispatcherTimer
        $pt.Interval = [TimeSpan]::FromMilliseconds(250)
        $pt.Tag = @{ State = $state; ToolId = $ToolId; Track = $state.ExternalLaunchStates[$ToolId]; Hwnd = $state.SlotHwnds[$slotP]; Path = $lpRaw }
        $state.ExternalProbeTimer = $pt
        $pt.Add_Tick({
            param($sender, $e)
            $info = $sender.Tag
            if ($null -eq $info) { $sender.Stop(); return }
            $st = $info.State
            $tidP = [string]$info.ToolId
            if ($null -eq $st -or $st.IsExiting) { $sender.Stop(); return }
            $aP = $st.ExternalProbeAsync
            $pP = $st.ExternalProbePs
            if ($null -eq $aP -or $null -eq $pP) { $sender.Stop(); return }
            if (-not $aP.IsCompleted) { return }
            $sender.Stop()
            try {
                $resWrap = $pP.EndInvoke($aP) | Select-Object -First 1
                $probe = if ($null -ne $resWrap -and $resWrap.PSObject.Properties['Probe']) { $resWrap.Probe } else { $null }
                $busy = if ($null -ne $resWrap -and $resWrap.PSObject.Properties['Busy']) { $resWrap.Busy } else { $null }
                if ($null -ne $probe -and $st.Config.Tools.PSObject.Properties[$tidP]) {
                    $toolObjP = $st.Config.Tools.$tidP
                    $reqEnh = if ($toolObjP.PSObject.Properties['RequireEnhancedMode']) { [bool]$toolObjP.RequireEnhancedMode } else { $true }
                    $track = $st.ExternalLaunchStates[$tidP]
                    if (-not [object]::ReferenceEquals($track, $info.Track) -or $track.UserKeptNative -or
                        -not (Test-ToolUsesExternalLauncher -Tool $toolObjP) -or $info.Path -ne $toolObjP.LauncherPath) { return }
                    $nowUtc = [DateTime]::UtcNow
                    $inFlightNow = Test-ExternalLauncherInFlight -LaunchState $track -NowUtc $nowUtc
                    $elapsedMs = if ($null -ne $track['StartedUtc']) { [int](($nowUtc - [datetime]$track['StartedUtc']).TotalMilliseconds) } else { [int]$probe.ElapsedMs }
                    $isBusy = ($null -ne $busy -and [bool]$busy.IsBusy)
                    $lpExp = Resolve-ExpandedEnvPath -Path ([string]$toolObjP.LauncherPath)
                    $mgrRun = (@(Get-ProcessByExactName -Name (Get-ToolLauncherProcessName -Tool $toolObjP)).Count -gt 0)

                    # 取当前匹配句柄
                    $orderNowP = @(Get-ActiveSlotOrder -Config $st.Config)
                    $slotIdxP = [array]::IndexOf([string[]]$orderNowP, $tidP)
                    $matchedHP = if ($slotIdxP -ge 0 -and $slotIdxP -lt @($st.SlotHwnds).Count) { ConvertTo-SafeWindowHandle -Value $st.SlotHwnds[$slotIdxP] } else { [IntPtr]::Zero }
                    $hasWinP = ($matchedHP -ne [IntPtr]::Zero)

                    # 回调只能更新发起探测时的那一个窗口，切换、关闭和重启后的结果作废。
                    if (-not $hasWinP -or $matchedHP -ne $info.Hwnd -or -not [Workbench.Native.Win32Api]::IsWindow($matchedHP)) { return }
                    $track['NeedsManualStart'] = $false
                    $previousStatus = $track.StatusCode
                    if ($probe.Probed -and $probe.Connected -is [bool] -and $probe.Connected) {
                        $track.LastError = ''
                        $track['InFlight'] = $false
                        $track['TimedOut'] = $false
                        $track['EnhancedConnected'] = $true
                        $track['WasConnected'] = $true
                        $track['FalseStreak'] = 0
                        $track['StatusCode'] = 'EnhancedConnected'
                        $track['StatusLabel'] = (Get-ExternalLauncherStatusLabel -StatusCode 'EnhancedConnected')
                        $track['NeedsUserChoice'] = $false
                        $track['NeedsManualStart'] = $false
                        $track['Reason'] = ('Codex++ 增强已连接（已加载扩展数={0}）' -f [int]$probe.ExtensionCount)
                        $st.ExternalLaunchStates[$tidP] = $track
                        [void](Write-ExternalLauncherLog -Log $st.WriteLog -ToolId $tidP -LaunchMode 'ExternalLauncher' -LauncherPath $lpExp -ManagerRunning $mgrRun -TargetWindowExists $hasWinP -ElapsedMs $elapsedMs -MatchResult $(if ($hasWinP) { ('hwnd=0x{0:X}' -f $matchedHP.ToInt64()) } else { 'none' }) -CodexConnected $true -Status 'EnhancedConnected' -Reason ([string]$track['Reason']))
                        if ($previousStatus -ne 'EnhancedConnected') {
                            & $st.SetStatus ("$($toolObjP.DisplayName)：增强已连接") '#34D399' ([string]$track['Reason'])
                        }
                    } elseif ([bool]$probe.Probed -and -not [bool]$probe.Connected) {
                        $track['EnhancedConnected'] = $false
                        $track['IsTargetBusy'] = $isBusy
                        # 单次 false 只累计证据：直到连续两次明确未连接才认定真实原生
                        $falseNow = [int]$track['FalseStreak'] + 1
                        $track['FalseStreak'] = $falseNow
                        if ($inFlightNow) {
                            $track['StatusCode'] = 'WaitingTargetWindow'
                            $track['StatusLabel'] = (Get-ExternalLauncherStatusLabel -StatusCode 'WaitingTargetWindow')
                            $track['Reason'] = '已发现 Codex 窗口，等待 Codex++ 完成增强连接…'
                        } elseif ([bool]$track['WasConnected']) {
                            # 先前确认过连接、现在探测未连接 = 掉线（不是原生启动，也不自动重启）
                            $track['InFlight'] = $false
                            $track['NeedsUserChoice'] = $true
                            $track['StatusCode'] = 'EnhancedLost'
                            $track['StatusLabel'] = (Get-ExternalLauncherStatusLabel -StatusCode 'EnhancedLost')
                            $track['Reason'] = '增强连接已掉线：先前已确认连接，掉线后本轮探测未连接。不会自动重启或杀窗口；可右键手动重试或暂保留，迟到的恢复会自动认回（增强已连接）。'
                            & $st.SetStatus ("$($toolObjP.DisplayName)：增强已断连") '#F87171' ([string]$track['Reason'])
                        } elseif ($reqEnh -and -not [bool]$track['UserKeptNative'] -and $falseNow -ge 2) {
                            $track['InFlight'] = $false
                            $track['StatusCode'] = 'NativeMode'
                            $track['StatusLabel'] = (Get-ExternalLauncherStatusLabel -StatusCode 'NativeMode')
                            $track['NeedsUserChoice'] = $true
                            $track['Reason'] = if ($isBusy) {
                                '检测到原生 Codex 正在运行且疑似有活跃任务（已禁止静默关闭）：右键槽位可选择「暂保留原生窗口」或任务结束后「通过 Codex++ 重启」'
                            } else {
                                '检测到原生 Codex 正在运行（未连接 Codex++）：右键槽位可选择「通过 Codex++ 重启」或「暂保留原生窗口」'
                            }
                            & $st.SetStatus ("$($toolObjP.DisplayName)：原生模式（未连 Codex++）") '#FBBF24' ([string]$track['Reason'])
                        } else {
                            # 只有单次未连接：报「未确认」，保留显式选择与迟到的恢复
                            $track['NeedsUserChoice'] = $true
                            $track['StatusCode'] = 'EnhancedUnverified'
                            $track['StatusLabel'] = (Get-ExternalLauncherStatusLabel -StatusCode 'EnhancedUnverified')
                            $track['Reason'] = 'Codex 窗口已出现，但增强连接尚未确认（单次未连接不作为原生判定）；仍在等待迟到恢复，也可右键手动重试或暂保留。'
                            & $st.SetStatus ("$($toolObjP.DisplayName)：增强未确认") '#FBBF24' ([string]$track['Reason'])
                        }
                        $st.ExternalLaunchStates[$tidP] = $track
                        [void](Write-ExternalLauncherLog -Log $st.WriteLog -ToolId $tidP -LaunchMode 'ExternalLauncher' -LauncherPath $lpExp -ManagerRunning $mgrRun -TargetWindowExists $hasWinP -ElapsedMs $elapsedMs -MatchResult $(if ($hasWinP) { ('hwnd=0x{0:X}' -f $matchedHP.ToInt64()) } else { 'none' }) -CodexConnected $false -Status ([string]$track['StatusCode']) -Reason ([string]$track['Reason']))
                    } else {
                        $track['EnhancedConnected'] = $null
                        $track['LastError'] = [string]$probe.Error
                        if (-not $inFlightNow) {
                            $track['StatusCode'] = 'EnhancedFailed'
                            $track['StatusLabel'] = (Get-ExternalLauncherStatusLabel -StatusCode 'EnhancedFailed')
                            $track['Reason'] = ('增强状态探测失败：' + [string]$probe.Error)
                        }
                        $st.ExternalLaunchStates[$tidP] = $track
                        [void](Write-ExternalLauncherLog -Log $st.WriteLog -ToolId $tidP -LaunchMode 'ExternalLauncher' -LauncherPath $lpExp -ManagerRunning $mgrRun -TargetWindowExists $hasWinP -ElapsedMs $elapsedMs -CodexConnected $null -Status ([string]$track['StatusCode']) -Reason ([string]$probe.Error))
                    }
                    & $st.RefreshBarUI
                }
            } catch {
                if ($null -ne $st.WriteLog) { & $st.WriteLog ('[ExternalLauncher] probe error: ' + $_.Exception.Message) }
            } finally {
                try { $pP.Dispose() } catch { }
                $st.ExternalProbePs = $null
                $st.ExternalProbeAsync = $null
                $st.ExternalProbeTimer = $null
                $st.ExternalProbeToolId = ''
            }
        })
        $pt.Start()
    }.GetNewClosure()
    $state.StartExternalEnhancedProbe = $startExternalEnhancedProbe

    $launchSingleSlotAsync = {
        param([int]$SlotIdx, [bool]$AllowNativeFallback = $false)
        if ($state.IsLaunchingSlot) { return }
        $order = @(Get-ActiveSlotOrder -Config $state.Config)
        if ($SlotIdx -lt 0 -or $SlotIdx -ge $order.Count) { return }
        $tid = $order[$SlotIdx]
        $toolLaunch = $state.Config.Tools.$tid
        $dName = $toolLaunch.DisplayName
        $isExtLaunch = Test-ToolUsesExternalLauncher -Tool $toolLaunch
        $knownH = if ($null -ne $state.LastKnownSlotHwnds -and $SlotIdx -lt @($state.LastKnownSlotHwnds).Count) { [IntPtr]$state.LastKnownSlotHwnds[$SlotIdx] } else { [IntPtr]::Zero }

        # 外部启动器正在启动期内（未超时）时禁止并发重复拉起
        if ($isExtLaunch -and -not $AllowNativeFallback -and $state.ExternalLaunchStates.ContainsKey($tid)) {
            if (Test-ExternalLauncherInFlight -LaunchState $state.ExternalLaunchStates[$tid]) {
                $lblWait = [string]$state.ExternalLaunchStates[$tid]['StatusLabel']
                & $setStatus ("$dName：$lblWait（已防重入，请稍候）") '#93C5FD' ([string]$state.ExternalLaunchStates[$tid]['Reason'])
                return
            }
            # 手动重试前清除上一次超时状态，允许用户主动发起新一轮
            if ([bool]$state.ExternalLaunchStates[$tid]['TimedOut']) {
                $state.ExternalLaunchStates.Remove($tid)
            }
        }

        $state.IsLaunchingSlot = $true
        $state.LaunchStartedTicks = [DateTime]::UtcNow.Ticks
        if ($isExtLaunch -and -not $AllowNativeFallback) {
            # 文案随槽位配置动态生成，绝不写死「45 秒」
            $tmoText = [int][Math]::Round((Get-ToolLauncherTimeoutMs -ToolConfig $toolLaunch) / 1000.0)
            & $setStatus "正在启动 Codex++（$dName）..." '#93C5FD' "正在通过 Codex++ 启动 $dName 并等待增强连接（最多等 $tmoText 秒，可在槽位配置中调整）..."
        } else {
            & $setStatus "正在唤醒 $($SlotIdx + 1):$dName..." '#93C5FD' "正在唤醒/重连 $dName（如遇残留进程锁将自动清理重拉）..."
        }
        if ($null -ne $state.StageBackdrop) {
            $state.StageBackdrop.CallingSlot = $SlotIdx
            $state.StageBackdrop.CallingMessage = if ($isExtLaunch -and -not $AllowNativeFallback) { '正在通过 Codex++ 启动...' } else { '正在呼叫接入...' }
            Update-StageBackdropLayout -StageCtx $state.StageBackdrop
        }

        # 传递单工具状态浅拷贝给后台 runspace，避免跨线程争抢共享 $state
        $extSnapshot = @{}
        if ($isExtLaunch -and $state.ExternalLaunchStates.ContainsKey($tid)) {
            $extSnapshot[$tid] = $state.ExternalLaunchStates[$tid].Clone()
        }

        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            param($ctrlPath, $cfg, $toolId, $knownHwnd, $logPath, $extSnap, $allowFb)
            . $ctrlPath
            Invoke-SmartSlotCall -Config $cfg -ToolId $toolId -KnownHwnd $knownHwnd -AllowDirectRestore:$false -LogPath $logPath -ExternalLaunchStates $extSnap -AllowNativeFallback:$allowFb
        }).AddArgument((Join-Path $PSScriptRoot 'WindowController.ps1')).AddArgument($state.Config).AddArgument($tid).AddArgument($knownH).AddArgument($state.LogPath).AddArgument($extSnapshot).AddArgument($AllowNativeFallback)
        $async = $ps.BeginInvoke()
        $state.SlotLaunchPs = $ps
        $state.SlotLaunchAsync = $async

        $slt = New-Object System.Windows.Threading.DispatcherTimer
        $slt.Interval = [TimeSpan]::FromMilliseconds(200)
        $state.SlotLaunchTimer = $slt
        $slt.Tag = @{ State = $state; SlotIdx = $SlotIdx; ToolId = $tid; IsExt = $isExtLaunch; StartSettle = $startSettleWatch }
        $slt.Add_Tick({
            param($sender, $e)
            $tagObj = $sender.Tag
            $st = if ($null -ne $tagObj) { $tagObj.State } else { $null }
            if ($null -eq $st) { $sender.Stop(); return }
            $a = $st.SlotLaunchAsync
            $p = $st.SlotLaunchPs
            if ($null -eq $a -or $null -eq $p) { $sender.Stop(); $st.IsLaunchingSlot = $false; return }
            if ($a.IsCompleted) {
                $sender.Stop()
                try {
                    $callRes = $p.EndInvoke($a) | Select-Object -First 1
                    $tidDone = [string]$tagObj.ToolId
                    if ($null -ne $st.StageBackdrop) {
                        $st.StageBackdrop.CallingSlot = -1
                        $st.StageBackdrop.CallingMessage = ''
                    }
                    if ([bool]$tagObj.IsExt -and $null -ne $callRes -and $callRes.PSObject.Properties['StatusCode']) {
                        $tCfgDone = $st.Config.Tools.$tidDone
                        $tmoDone = Get-ToolLauncherTimeoutMs -ToolConfig $tCfgDone
                        $lpDone = if ($null -ne $tCfgDone -and $tCfgDone.PSObject.Properties['LauncherPath']) { Resolve-ExpandedEnvPath -Path ([string]$tCfgDone.LauncherPath) } else { '' }
                        $actDone = if ($callRes.PSObject.Properties['Action']) { [string]$callRes.Action } else { '' }
                        $inFlightDone = ($actDone -in @('LaunchViaExternalLauncher', 'ActivateExistingManager', 'WaitInFlight', 'VerifyEnhanced'))
                        $st.ExternalLaunchStates[$tidDone] = New-ExternalLauncherTrackState `
                            -ToolId $tidDone `
                            -LauncherPath $lpDone `
                            -TimeoutMs $tmoDone `
                            -InFlight $inFlightDone `
                            -TimedOut ($actDone -eq 'LaunchTimedOut') `
                            -ManagerExisted ([bool]$callRes.ManagerRunning) `
                            -TargetExisted ($callRes.Hwnd -ne [IntPtr]::Zero) `
                            -EnhancedConnected $callRes.CodexConnected `
                            -StatusCode ([string]$callRes.StatusCode) `
                            -Reason ([string]$callRes.Detail) `
                            -Action $actDone `
                            -NeedsUserChoice ([bool]$callRes.NeedsUserChoice) `
                            -NeedsManualStart ([bool]$callRes.NeedsManualStart) `
                            -IsTargetBusy ([bool]$callRes.IsTargetBusy)
                        if ($inFlightDone) {
                            try { [void](Start-StartupSettle -State $st -DurationMs ([Math]::Max($tmoDone, (Get-StartupSettleDurationMs -Config $st.Config))) -IntervalMs (Get-StartupSettleIntervalMs) -Log $st.WriteLog) } catch { }
                        }
                    }
                    [void](& $st.ApplyAlignAndLink $false $null $null)
                    try { if ($null -ne $st.StartPresenceWatch) { & $st.StartPresenceWatch } } catch { }
                    $calledHwnd = if ($null -ne $callRes -and $callRes.PSObject.Properties['Hwnd']) { [IntPtr]$callRes.Hwnd } else { [IntPtr]$st.SlotHwnds[$tagObj.SlotIdx] }
                    if ($calledHwnd -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindowHealthyPresent($calledHwnd)) {
                        $mArr = [IntPtr[]]@(if ($null -ne $st.ManagedHwnds) { $st.ManagedHwnds })
                        [void](Invoke-SingleSlotAlign -Config $st.Config -SlotIndex ([int]$tagObj.SlotIdx) -Hwnd $calledHwnd -TopBarHeight $st.BarHeightPx -ZoomedSlot $st.ZoomedSlot -TopBarHwnd $st.TopBarHwnd -BackdropHwnd $st.BackdropHwnd -ManagedHwnds $mArr)
                        if ($null -ne $tagObj.StartSettle) { & $tagObj.StartSettle ([int]$tagObj.SlotIdx) $calledHwnd }
                    }
                    if ([bool]$tagObj.IsExt -and $null -ne $callRes -and $callRes.PSObject.Properties['StatusLabel']) {
                        $lblC = [string]$callRes.StatusLabel
                        $detC = [string]$callRes.Detail
                        if ($callRes.NeedsManualStart) { $lblC = '请在 Codex++ 点启动' }
                        $colC = switch ([string]$callRes.StatusCode) {
                            'EnhancedConnected'   { '#34D399' }
                            'LaunchingLauncher'   { '#93C5FD' }
                            'WaitingTargetWindow' { '#93C5FD' }
                            'NativeMode'          { '#FBBF24' }
                            'EnhancedUnverified'  { '#FBBF24' }
                            'EnhancedLost'        { '#F87171' }
                            'LaunchTimeout'       { '#F87171' }
                            default               { '#F87171' }
                        }
                        & $st.SetStatus ("$($st.Config.Tools.$tidDone.DisplayName)：$lblC") $colC $detC
                        & $st.RefreshBarUI
                    } elseif ($null -ne $callRes -and $callRes.PSObject.Properties['Stage'] -and $callRes.Stage -eq 'Stage3ColdStartAfterCleanup') {
                        & $st.SetStatus "已清理残留并重拉 $($callRes.ToolId) 就位" '#34D399'
                    }
                } catch {
                    if ($null -ne $st.StageBackdrop) {
                        $st.StageBackdrop.CallingSlot = -1
                        $st.StageBackdrop.CallingMessage = ''
                        Update-StageBackdropLayout -StageCtx $st.StageBackdrop
                    }
                    & $st.ReportUiError '单独补拉失败' 'SingleSlotLaunchError' $_
                } finally {
                    try { $p.Dispose() } catch { }
                    $st.SlotLaunchPs = $null; $st.SlotLaunchAsync = $null; $st.SlotLaunchTimer = $null
                    $st.IsLaunchingSlot = $false
                }
            }
        })
        $slt.Start()
    }.GetNewClosure()
    $state.LaunchSingleSlotWithOptions = $launchSingleSlotAsync

    # ── Split1x2（5:5）：把「藏」槽位换入左/右的可视格 ──
    $swapSplitHiddenSlot = {
        param([int]$HiddenSlot, $CustomWindows = $null, $CustomWorkArea = $null)
        if ($state.Config.Mode -ne 'Split1x2') { return $false }
        if ([int]$state.ZoomedSlot -ge 0) { return $false }
        $orderNow = @(Get-ActiveSlotOrder -Config $state.Config)
        if ($HiddenSlot -lt 2 -or $HiddenSlot -ge $orderNow.Count) { return $false }
        $slotHwnds = @(if ($null -ne $state.SlotHwnds) { $state.SlotHwnds })

        $focusSlot = [int]$state.SelectedSlot
        if ($focusSlot -lt 0 -or $focusSlot -gt 1) {
            $lastAi = [IntPtr]$state.LinkController.LastActiveAiHwnd
            if ($lastAi -ne [IntPtr]::Zero -and $slotHwnds.Count -gt 1 -and [IntPtr]$slotHwnds[1] -eq $lastAi) { $focusSlot = 1 } else { $focusSlot = 0 }
        }
        $side = Resolve-SplitHiddenTargetSide -FocusSlot $focusSlot -SelectedSlot ([int]$state.SelectedSlot)

        $outHwnd = if ($slotHwnds.Count -gt $side) { [IntPtr]$slotHwnds[$side] } else { [IntPtr]::Zero }
        $incomingHwnd = if ($slotHwnds.Count -gt $HiddenSlot) { [IntPtr]$slotHwnds[$HiddenSlot] } else { [IntPtr]::Zero }
        $incomingId = [string]$orderNow[$HiddenSlot]
        $incomingName = [string]$state.Config.Tools.$incomingId.DisplayName
        $sideName = if ($side -eq 1) { '右侧' } else { '左侧' }

        # 1) 被换下的窗口先可靠隐藏并计入 ModeHiddenHwnds
        if ($outHwnd -ne [IntPtr]::Zero) {
            [void](Hide-WindowsVerified -Hwnds @($outHwnd) -LogPath $state.LogPath)
            $hidArr = @(if ($null -ne $state.ModeHiddenHwnds) { $state.ModeHiddenHwnds })
            if ($hidArr -notcontains $outHwnd) { $state.ModeHiddenHwnds = @($hidArr + $outHwnd) }
        }

        # 2) 交换配置顺序并落盘（0/1 与 2/3 互换）
        $state.SelectedSlot = -1
        $state.ZoomedSlot = -1
        $state.Config = Swap-WorkbenchSlots -Config $state.Config -IndexA $side -IndexB $HiddenSlot
        $state.Config = Save-WorkbenchConfig -Config $state.Config -Path $state.ConfigPath

        # 3) 唤醒换入窗口（隐藏态先恢复）
        if ($incomingHwnd -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($incomingHwnd) -and [Workbench.Native.Win32Api]::IsIconic($incomingHwnd)) {
            [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($incomingHwnd))
            Start-Sleep -Milliseconds 120
        }

        # 4) 重新对齐 5:5：0/1 精确矩形，2/3 可靠隐藏（含刚换下的窗口）
        [void](& $applyAlignAndLink $false $CustomWindows $CustomWorkArea)

        # 5) 换入窗口离线则异步补拉该侧，否则精确单格对齐并聚焦
        $slotHwndNow = @(if ($null -ne $state.SlotHwnds) { $state.SlotHwnds })
        $sideHwnd = if ($slotHwndNow.Count -gt $side) { [IntPtr]$slotHwndNow[$side] } else { [IntPtr]::Zero }
        $sideOffline = ($null -ne $state.SlotOffline -and $side -lt @($state.SlotOffline).Count -and [bool]$state.SlotOffline[$side])
        if ($sideOffline -or $sideHwnd -eq [IntPtr]::Zero -or -not [Workbench.Native.Win32Api]::IsWindowHealthyPresent($sideHwnd)) {
            & $setStatus "5:5 换入: 正在呼叫 $incomingName → $sideName..." '#FBBF24' 'Split1x2 已交换配置顺序，正在把新窗口呼叫并归位到 5:5 单侧'
            & $launchSingleSlotAsync $side
        } else {
            try {
                $waNow = if ($null -ne $CustomWorkArea) { $CustomWorkArea } else { ([Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()).WorkArea }
                $mArr = [IntPtr[]]@($state.ManagedHwnds)
                [void](Invoke-SingleSlotAlign -Config $state.Config -SlotIndex $side -Hwnd $sideHwnd -TopBarHeight $state.BarHeightPx -TopBarHwnd $state.TopBarHwnd -BackdropHwnd $state.BackdropHwnd -ManagedHwnds $mArr -CustomWorkArea $waNow)
            } catch { }
            [void][Workbench.Native.Win32Api]::FocusWindow($sideHwnd)
            & $setStatus "5:5 换入: $incomingName → $sideName" '#34D399' '已按 5:5 精确矩形归位，不越过中线'
        }

        & $refreshBarUI
        if ($null -ne $state.StageBackdrop) { Update-StageBackdropLayout -StageCtx $state.StageBackdrop }
        & $writeWorkbenchLog ("[SplitSwap] hiddenSlot={0} side={1} incoming={2} outgoingHwnd={3}" -f $HiddenSlot, $side, $incomingId, $outHwnd)
        return $true
    }.GetNewClosure()
    $state.SwapSplitHiddenSlot = $swapSplitHiddenSlot

    $focusSlotByIndex = {
        param([int]$SlotIdx)
        $slotHwnds = @(if ($null -ne $state.SlotHwnds) { $state.SlotHwnds })
        $order = @(Get-ActiveSlotOrder -Config $state.Config)
        if ($SlotIdx -lt 0 -or $SlotIdx -ge $slotHwnds.Count -or $SlotIdx -ge $order.Count) { return }
        if ($state.GroupMinimized) { & $toggleMinRestore }
        # Split1x2（5:5）：点击·藏胶囊 / Alt+3 / Alt+4 -> 与当前使用的左/右槽位互换
        if ($state.Config.Mode -eq 'Split1x2' -and $SlotIdx -ge 2 -and [int]$state.ZoomedSlot -lt 0) {
            if ($null -ne $state.SwapSplitHiddenSlot) { [void](& $state.SwapSplitHiddenSlot $SlotIdx) }
            return
        }
        # In Focus1Plus2/Triple1Plus2/Triple1x3, pressing Alt+4/Alt+5 (or clicking standby) promotes standby slot into slot 2;
        # In Grid2x2 with 5+ slots, pressing Alt+5 (or clicking standby slot 4+) promotes it into slot 3.
        $modeCanonFocus = ''
        try { $modeCanonFocus = Get-LayoutModeCanonical -Mode ([string]$state.Config.Mode) } catch { $modeCanonFocus = [string]$state.Config.Mode }
        $swapModeOk = ($modeCanonFocus -in @('Focus1Plus2', 'Triple1Plus2', 'Triple1x3'))
        if ($swapModeOk -and $SlotIdx -ge 3 -and $state.ZoomedSlot -lt 0) {
            $standbyId = $order[$SlotIdx]
            $standbyName = $state.Config.Tools.$standbyId.DisplayName
            $standbyHwnd = [IntPtr]$slotHwnds[$SlotIdx]
            if ($standbyHwnd -ne [IntPtr]::Zero -and ($state.ModeHiddenHwnds -contains $standbyHwnd) -and [Workbench.Native.Win32Api]::IsIconic($standbyHwnd)) {
                [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($standbyHwnd))
            }
            $state.SelectedSlot = -1
            $state.Config = Swap-WorkbenchSlots -Config $state.Config -IndexA 2 -IndexB $SlotIdx
            $state.Config = Save-WorkbenchConfig -Config $state.Config -Path $state.ConfigPath
            [void](& $applyAlignAndLink $false $null $null)
            $promotedHwnd = [IntPtr]$state.SlotHwnds[2]
            if ($promotedHwnd -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindowHealthyPresent($promotedHwnd)) {
                [void][Workbench.Native.Win32Api]::FocusWindow($promotedHwnd)
                & $setStatus "替补上场: $standbyName → 右下格" '#34D399'
            } else {
                & $setStatus "替补上场: 正在呼叫 $standbyName..." '#FBBF24'
                & $launchSingleSlotAsync 2
            }
            & $writeWorkbenchLog "[FocusSlot] $($state.Config.Mode) standby swap $SlotIdx<->2 ($standbyId)"
            return
        } elseif ($modeCanonFocus -eq 'Grid2x2' -and $SlotIdx -ge 4 -and $state.ZoomedSlot -lt 0) {
            $standbyId = $order[$SlotIdx]
            $standbyName = $state.Config.Tools.$standbyId.DisplayName
            $standbyHwnd = [IntPtr]$slotHwnds[$SlotIdx]
            if ($standbyHwnd -ne [IntPtr]::Zero -and ($state.ModeHiddenHwnds -contains $standbyHwnd) -and [Workbench.Native.Win32Api]::IsIconic($standbyHwnd)) {
                [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($standbyHwnd))
            }
            $state.SelectedSlot = -1
            $state.Config = Swap-WorkbenchSlots -Config $state.Config -IndexA 3 -IndexB $SlotIdx
            $state.Config = Save-WorkbenchConfig -Config $state.Config -Path $state.ConfigPath
            [void](& $applyAlignAndLink $false $null $null)
            $promotedHwnd = [IntPtr]$state.SlotHwnds[3]
            if ($promotedHwnd -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindowHealthyPresent($promotedHwnd)) {
                [void][Workbench.Native.Win32Api]::FocusWindow($promotedHwnd)
                & $setStatus "替补上场: $standbyName → 右下格" '#34D399'
            } else {
                & $setStatus "替补上场: 正在呼叫 $standbyName..." '#FBBF24'
                & $launchSingleSlotAsync 3
            }
            & $writeWorkbenchLog "[FocusSlot] Grid2x2 standby swap $SlotIdx<->3 ($standbyId)"
            return
        }
        $tid = $order[$SlotIdx]
        $dName = $state.Config.Tools.$tid.DisplayName
        $targetHwnd = [IntPtr]$slotHwnds[$SlotIdx]
        $isOfflineSlot = ($null -ne $state.SlotOffline -and $SlotIdx -lt @($state.SlotOffline).Count -and [bool]$state.SlotOffline[$SlotIdx])
        $isModeHidden = ($targetHwnd -ne [IntPtr]::Zero -and ($state.ModeHiddenHwnds -contains $targetHwnd) -and [Workbench.Native.Win32Api]::IsWindowVisibleAndUncloaked($targetHwnd))

        if ($isOfflineSlot -or $targetHwnd -eq [IntPtr]::Zero -or (-not [Workbench.Native.Win32Api]::IsWindowHealthyPresent($targetHwnd) -and -not $isModeHidden)) {
            $wins = @([Workbench.Native.Win32Api]::EnumVisibleWindows())
            $w = Select-ToolWindow -ToolId $tid -ToolConfig $state.Config.Tools.$tid -Windows $wins
            if ($null -ne $w -and [Workbench.Native.Win32Api]::IsWindowHealthyPresent([IntPtr]$w.Hwnd) -and [Workbench.Native.Win32Api]::IsWindowResponsive([IntPtr]$w.Hwnd, 500)) {
                $targetHwnd = [IntPtr]$w.Hwnd
            } else {
                & $setStatus "正在呼叫 $($SlotIdx + 1):$dName..." '#FBBF24'
                & $writeWorkbenchLog "[FocusSlot] slot=$SlotIdx ($tid) offline/hidden -> Invoke-SmartSlotCall"
                & $launchSingleSlotAsync $SlotIdx
                return
            }
        }
        if ([Workbench.Native.Win32Api]::IsIconic($targetHwnd)) {
            [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($targetHwnd))
        }
        $state.SlotHwnds[$SlotIdx] = $targetHwnd
        if ($null -ne $state.LastKnownSlotHwnds -and $SlotIdx -lt @($state.LastKnownSlotHwnds).Count) {
            $state.LastKnownSlotHwnds[$SlotIdx] = $targetHwnd
        }
        if ($null -ne $state.SlotOffline -and $SlotIdx -lt @($state.SlotOffline).Count) {
            $state.SlotOffline[$SlotIdx] = $false
        }
        $state.LinkController.SuppressDirectExitBriefly(350)
        $curManaged = @(if ($null -ne $state.ManagedHwnds) { $state.ManagedHwnds })
        $hwndArr = [IntPtr[]]$curManaged
        if (@($hwndArr | Where-Object { $_ -eq $targetHwnd }).Count -eq 0) {
            $hwndArr = [IntPtr[]]@($curManaged + @($targetHwnd))
            $state.LinkController.UpdateManagedWindows($state.TopBarHwnd, $hwndArr, $state.BackdropHwnd)
        }
        $focused = [Workbench.Native.Win32Api]::FocusWindow($targetHwnd)
        [Workbench.Native.Win32Api]::BringGroupToFront($state.TopBarHwnd, $hwndArr, $targetHwnd, $state.BackdropHwnd, $false)
        if (-not $focused) {
            $focused = [Workbench.Native.Win32Api]::FocusWindow($targetHwnd)
        }
        & $refreshBarUI
        if ($focused) {
            & $setStatus "已聚焦 $($SlotIdx + 1):$dName" '#34D399'
        } else {
            & $setStatus "聚焦 $($SlotIdx + 1):$dName 失败(前景锁)" '#F87171'
        }
        & $writeWorkbenchLog "[FocusSlot] slot=$SlotIdx ($tid) hwnd=$targetHwnd focused=$focused"
    }.GetNewClosure()
    $state.FocusSlotByIndex = $focusSlotByIndex

    # ── 双 AI 快捷流转：聚焦并粘贴（Alt+Shift+1~4）─────────────────────────
    # 只粘贴不发送：剪贴板无文本时只提示；有文本才聚焦槽位，等 120ms 让目标窗口拿到焦点后 Ctrl+V。
    # 绝不自动回车 / 不自动发送 —— 内容对不对由用户确认后自己按 Enter。
    $pasteIntoSlot = {
        param([int]$SlotIndex)
        try {
            if ($SlotIndex -lt 0 -or $SlotIndex -ge @($state.SlotHwnds).Count) { return }
            $clipText = ''
            try {
                if ([System.Windows.Clipboard]::ContainsText()) { $clipText = [string][System.Windows.Clipboard]::GetText() }
            } catch { $clipText = '' }

            $plan = New-SlotPastePlan -SlotIndex $SlotIndex -ClipboardText $clipText
            if (-not [bool]$plan.Allowed) {
                & $setStatus '剪贴板为空' '#FBBF24' 'Alt+Shift+1~4 只粘贴文本：先 Ctrl+C 复制一段文字再按'
                & $writeWorkbenchLog ("[SlotPaste] slot={0} skipped reason={1}" -f $SlotIndex, [string]$plan.Reason)
                return
            }

            & $focusSlotByIndex $SlotIndex
            if ($null -ne $state.PasteTimer) { try { $state.PasteTimer.Stop() } catch { } }
            $pasteTimer = New-Object System.Windows.Threading.DispatcherTimer
            $pasteTimer.Interval = [TimeSpan]::FromMilliseconds([int]$plan.DelayMs)
            $pasteTimer.Tag = @{
                State     = $state
                SlotIndex = $SlotIndex
                SendKeys  = [string]$plan.SendKeys
                SetStatus = $setStatus
                WriteLog  = $writeWorkbenchLog
            }
            $pasteTimer.Add_Tick({
                param($sender, $e)
                $sender.Stop()
                $info = $sender.Tag
                if ($null -eq $info) { return }
                $st = $info.State
                if ($null -eq $st -or [bool]$st.IsExiting) { return }
                $sent = $false
                try {
                    [System.Windows.Forms.SendKeys]::SendWait([string]$info.SendKeys)
                    $sent = $true
                } catch { $sent = $false }
                if ($sent) {
                    if ($null -ne $info.SetStatus) { & $info.SetStatus ("已粘贴到 {0}" -f ([int]$info.SlotIndex + 1)) '#34D399' '只粘贴不发送：确认内容无误后自己按 Enter' }
                } else {
                    if ($null -ne $info.SetStatus) { & $info.SetStatus '粘贴失败(目标窗口未就绪)' '#F87171' '再按一次 Alt+Shift+N，或手动 Ctrl+V' }
                }
                if ($null -ne $info.WriteLog) { & $info.WriteLog ("[SlotPaste] slot={0} ctrl-v sent={1}" -f [int]$info.SlotIndex, $sent) }
                $st.PasteTimer = $null
            })
            $state.PasteTimer = $pasteTimer
            $pasteTimer.Start()
            & $setStatus ("流转中: 聚焦 {0} 并粘贴…" -f ($SlotIndex + 1)) '#93C5FD' '只粘贴不回车，发送仍需你确认'
        } catch {
            & $setStatus '粘贴流转失败' '#F87171' $_.Exception.Message
        }
    }.GetNewClosure()
    $state.PasteIntoSlot = $pasteIntoSlot

    $cycleMode = {
        # 每次点击都实时读配置：@() 强转数组 + 规范名归一化（Quad2x2↔Grid2x2）+ 去重
        # 绝不缓存上一轮的白名单，避免设置页改完布局开关后按钮还按旧表走。
        $allow = @(Resolve-LayoutModeList -Layouts @($state.Config.EnabledLayouts))
        $prevMode = Get-LayoutModeCanonical -Mode ([string]$state.Config.Mode)
        if ($allow.Count -lt 2) {
            if ($null -ne $state.Controls['BtnMode']) {
                $state.Controls['BtnMode'].ToolTip = '当前仅启用 1 个布局，请在「设置 → 布局启用开关」中勾选更多布局后即可切换'
            }
            & $setStatus '当前仅启用 1 个布局，无法切换' '#FBBF24' '设置中心 →「布局启用开关」多勾选几个布局后再点这里。'
            return $false
        }
        $nextMode = [string](Get-NextLayoutMode -Current $prevMode -Enabled $allow)
        if ([string]::IsNullOrWhiteSpace($nextMode)) { return $false }

        # 先退出「选中互换 / 单格全屏」等临时态，再做完整布局切换
        $state.SelectedSlot = -1
        if ([int]$state.ZoomedSlot -ge 0) { $state.ZoomedSlot = -1 }
        $prevOrderCycle = @(Get-ActiveSlotOrder -Config $state.Config)
        $prevHwndsCycle = [IntPtr[]]@(if ($null -ne $state.SlotHwnds) { $state.SlotHwnds })
        $state.Config.Mode = $nextMode
        if ($null -ne $state.ModeHiddenHwnds -and @($state.ModeHiddenHwnds).Count -gt 0) {
            $nextOrderCycle = @(Get-ActiveSlotOrder -Config $state.Config)
            $nextCapCycle = Get-ModeCapacity -Mode $nextMode
            $splitCycle = Split-ModeHiddenHwndsForNextMode `
                -ModeHiddenHwnds ([IntPtr[]]@($state.ModeHiddenHwnds)) `
                -PrevSlotOrder $prevOrderCycle `
                -PrevSlotHwnds $prevHwndsCycle `
                -NextSlotOrder $nextOrderCycle `
                -NextModeCapacity $nextCapCycle `
                -KnownToolHwnds $state.LastKnownToolHwnds
            if (@($splitCycle.ToRestore).Count -gt 0) {
                [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($splitCycle.ToRestore))
            }
            $state.ModeHiddenHwnds = @($splitCycle.StayHidden)
        }

        $state.Config = Save-WorkbenchConfig -Config $state.Config -Path $state.ConfigPath
        & $writeWorkbenchLog ("[CycleMode] {0} -> {1} (enabled={2})" -f $prevMode, $nextMode, ($allow -join '/'))
        & $refreshBarUI
        if ($null -ne $state.StageBackdrop) { Update-StageBackdropLayout -StageCtx $state.StageBackdrop }
        [void](& $applyAlignAndLink $false $null $null)
        if ($null -ne $state.ZOrderFix) { & $state.ZOrderFix 'cycle-mode' }
        & $setStatus ("布局已切换：{0}" -f (Get-ModeDisplayLabel -Mode $nextMode)) '#93C5FD'
        return $true
    }.GetNewClosure()

    $toggleMinRestore = {
        $seenToggle = New-Object 'System.Collections.Generic.HashSet[Int64]'
        $hwnds = @()
        foreach ($rawM in @($state.ManagedHwnds)) {
            $mh = ConvertTo-SafeWindowHandle -Value $rawM
            if ($mh -ne [IntPtr]::Zero -and $seenToggle.Add([int64]$mh)) { $hwnds += $mh }
        }
        $slotArrT = @(if ($null -ne $state.SlotHwnds) { $state.SlotHwnds } else { @() })
        for ($tiM = 0; $tiM -lt $slotArrT.Count; $tiM++) {
            if (Test-SlotModeHidden -Mode ([string]$state.Config.Mode) -SlotIndex $tiM) { continue }
            $shM = ConvertTo-SafeWindowHandle -Value $slotArrT[$tiM]
            if ($shM -ne [IntPtr]::Zero -and $seenToggle.Add([int64]$shM)) { $hwnds += $shM }
        }
        if ($hwnds.Count -eq 0) {
            $hwnds = @(Get-ManagedWindowHandles -Config $state.Config)
        }
        $hwndArr = [IntPtr[]]$hwnds

        if (-not $state.GroupMinimized) {
            $state.GroupMinimized = $true
            [Workbench.Native.Win32Api]::MinimizeWindows($hwndArr)
            $win.Hide()
            if ($null -ne $state.BackdropWindow) {
                $state.BackdropWindow.Hide()
            }
            & $refreshBarUI
            if ($null -ne $state.StageBackdrop) {
                Update-StageBackdropLayout -StageCtx $state.StageBackdrop
            }
        } else {
            $state.GroupMinimized = $false
            $state.LinkController.SuppressDirectExitBriefly(350)
            if ($null -ne $state.BackdropWindow -and [bool]$state.Config.BackdropEnabled) {
                $state.BackdropWindow.Show()
                if ($null -ne $state.ZOrderFix) { & $state.ZOrderFix 'backdrop-show' }
            }
            [Workbench.Native.Win32Api]::RestoreWindows($hwndArr)
            $win.Show()
            $win.Activate() | Out-Null
            & $refreshBarUI
            if ($null -ne $state.StageBackdrop) {
                Update-StageBackdropLayout -StageCtx $state.StageBackdrop
            }
            [void](& $applyAlignAndLink $false $null $null)
        }
    }.GetNewClosure()

    $runAsyncProxyCheck = {
        if ($state.IsCheckingProxy) { return }
        $state.IsCheckingProxy = $true
        $conv = New-Object System.Windows.Media.BrushConverter
        $state.Controls['BtnProxy'].Content = '● PG: 检测中'
        $state.Controls['BtnProxy'].Foreground = $conv.ConvertFromString('#FBBF24')

        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            param($ctrlPath, $cfg)
            . $ctrlPath
            Invoke-ProxyGateCheck -Config $cfg
        }).AddArgument((Join-Path $PSScriptRoot 'WindowController.ps1')).AddArgument($state.Config)
        $async = $ps.BeginInvoke()

        $state.ProxyPs = $ps
        $state.ProxyAsync = $async

        $timer = New-Object System.Windows.Threading.DispatcherTimer
        $timer.Interval = [TimeSpan]::FromMilliseconds(150)
        $state.ProxyTimer = $timer
        $timer.Tag = $state
        $timer.Add_Tick({
            param($sender, $e)
            $st = $sender.Tag
            if ($null -eq $st) { $sender.Stop(); return }
            $a = $st.ProxyAsync
            $p = $st.ProxyPs
            if ($null -eq $a -or $null -eq $p) {
                $sender.Stop()
                $st.IsCheckingProxy = $false
                return
            }
            if ($a.IsCompleted) {
                $sender.Stop()
                try {
                    $res = $p.EndInvoke($a) | Select-Object -First 1
                    $c2 = New-Object System.Windows.Media.BrushConverter
                    if ($res.Success) {
                        $ip = [string]$res.ExitIp
                        if ($null -ne $st.RefreshProxyDisplay) { & $st.RefreshProxyDisplay $ip }
                    } else {
                        $st.Controls['BtnProxy'].Content = "● PG 异常($($res.ExitCode))"
                        $st.Controls['BtnProxy'].Foreground = $c2.ConvertFromString('#F87171')
                        $st.Controls['BtnProxy'].BorderBrush = $c2.ConvertFromString('#991B1B')
                        & $st.SetStatus "ProxyGate 失败: $($res.ErrorMessage)" '#F87171'
                    }
                } catch {
                    $c2 = New-Object System.Windows.Media.BrushConverter
                    $st.Controls['BtnProxy'].Content = '● PG 异常'
                    $st.Controls['BtnProxy'].Foreground = $c2.ConvertFromString('#F87171')
                } finally {
                    try { $p.Dispose() } catch { }
                    $st.ProxyPs = $null
                    $st.ProxyAsync = $null
                    $st.ProxyTimer = $null
                    $st.IsCheckingProxy = $false
                }
            }
        })
        $timer.Start()
    }.GetNewClosure()

    $state.SetStatus = $setStatus

    # ── 单槽位「重启 / 关闭」异步执行器（后台 runspace，UI 不冻结 + 防连点）──
    $state.ConfirmSlotAction = {
        param($message)
        [System.Windows.MessageBox]::Show($win, $message, '确认应用操作',
            [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning,
            [System.Windows.MessageBoxResult]::No)
    }.GetNewClosure()
    $slotActionAsync = {
        param([int]$SlotIdx, [string]$Kind)
        if ($SlotIdx -lt 0 -or $SlotIdx -ge @($state.SlotHwnds).Count) { return }
        $order = @(Get-ActiveSlotOrder -Config $state.Config)
        if ($SlotIdx -ge $order.Count) { return }
        $tid = [string]$order[$SlotIdx]
        $dName = $tid
        try { $dName = [string]$state.Config.Tools.$tid.DisplayName } catch { }

        $busyArr = @($state.SlotActionBusy)
        if ($SlotIdx -lt $busyArr.Count -and [bool]$busyArr[$SlotIdx]) {
            & $setStatus "该槽位正在执行操作，请稍候…" '#FBBF24' '重启/关闭尚未完成，请稍候再试'
            return
        }
        if ($null -ne $state.SlotActionAsync -and -not $state.SlotActionAsync.IsCompleted) {
            & $setStatus '已有槽位操作进行中，请稍候…' '#FBBF24' '同一时间只允许一个槽位执行重启/关闭'
            return
        }
        $verb = if ($Kind -eq 'restart') { '重启' } else { '关闭' }
        $toolAct = $state.Config.Tools.$tid
        $isExtAct = Test-ToolUsesExternalLauncher -Tool $toolAct
        $slotHwnd = ConvertTo-SafeWindowHandle -Value (@($state.SlotHwnds)[$SlotIdx])
        try {
            $busy = $false
            if ($isExtAct) {
                $busy = (Test-ExternalTargetBusy -ToolId $tid -TaskWatcherState $state.TaskWatcherState -SlotIndex $SlotIdx).IsBusy
            } elseif ($null -ne $state.TaskWatcherState) {
                $busy = @($state.TaskWatcherState.Slots | Where-Object { $_.ToolId -eq $tid -and $_.Phase -eq 'Busy' }).Count -gt 0
            }
            $note = if ($busy) { '检测到可能正在运行的任务。' } else { '无法确认所有任务都已结束。' }
            $msg = "确定要$verb $dName 吗？`n`n$note 操作可能中断任务或丢失未保存的内容。若应用未响应，工作台可能强制结束独立客户端。"
            if ([string](& $state.ConfirmSlotAction $msg) -ne 'Yes') { return }
            # 模态框期间仍可能收到窗口变化或布局更新。
            $orderAfter = @(Get-ActiveSlotOrder -Config $state.Config)
            if ($state.IsExiting -or $SlotIdx -ge $orderAfter.Count -or $orderAfter[$SlotIdx] -ne $tid -or
                $slotHwnd -ne (ConvertTo-SafeWindowHandle -Value $state.SlotHwnds[$SlotIdx])) {
                & $setStatus '槽位已变化，操作已取消。' '#FBBF24'
                return
            }
        } catch {
            & $writeWorkbenchLog ("[SlotAction] confirmation canceled: " + $_.Exception.Message)
            & $setStatus '无法确认，已取消操作。' '#FBBF24'
            return
        }
        $busyArr[$SlotIdx] = $true
        $state.SlotActionBusy = $busyArr
        & $setStatus "正在$verb $($SlotIdx + 1):$dName…" '#93C5FD' "正在$verb $dName（关闭请求最多等 2.5 秒，必要时强制结束独立客户端；共享浏览器只关窗口）"
        & $refreshBarUI

        # 跨线程红线：后台 runspace 绝不接收主线程共享 $state（无锁改写数组会撕裂）
        # 只在 UI 线程解析出一个明确的窗口句柄传下去，所有状态回写都在 EndInvoke 回调里做。
        # 只在提示中已经说明繁忙且用户明确同意时放行；新出现的任务仍由后台拦截。
        $forceBusyAct = $isExtAct -and $busy
        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            param($ctrlPath, $cfg, $stHash, $slotIdx, $toolId, $kind, $logPath, $slotHwnd, $checkBusy, $forceBusy)
            . $ctrlPath
            if ($kind -eq 'restart') {
                Restart-SlotApp -Config $cfg -SlotIndex $slotIdx -ToolId $toolId -State $null -Hwnd $slotHwnd -LogPath $logPath -ArmSettle $false -CheckBusyBeforeRestart:$checkBusy -ForceWhenBusy:$forceBusy
            } else {
                Stop-SlotApp -Config $cfg -SlotIndex $slotIdx -ToolId $toolId -State $null -Hwnd $slotHwnd -LogPath $logPath
            }
        }).AddArgument((Join-Path $PSScriptRoot 'WindowController.ps1')).AddArgument($state.Config).AddArgument($null).AddArgument($SlotIdx).AddArgument($tid).AddArgument($Kind).AddArgument($state.LogPath).AddArgument($slotHwnd).AddArgument($isExtAct).AddArgument($forceBusyAct)
        $async = $ps.BeginInvoke()
        $state.SlotActionPs = $ps
        $state.SlotActionAsync = $async

        $sat = New-Object System.Windows.Threading.DispatcherTimer
        $sat.Interval = [TimeSpan]::FromMilliseconds(250)
        $sat.Tag = @{ State = $state; SlotIdx = $SlotIdx; ToolId = $tid; IsExt = $isExtAct; Kind = $Kind; TimedOutTicks = [DateTime]::UtcNow.Ticks + 900000000 }
        $state.SlotActionTimer = $sat
        $sat.Add_Tick({
            param($sender, $e)
            $tagObj = $sender.Tag
            $st = if ($null -ne $tagObj) { $tagObj.State } else { $null }
            if ($null -eq $st) { $sender.Stop(); return }
            $a = $st.SlotActionAsync
            $p = $st.SlotActionPs
            if ($null -eq $a -or $null -eq $p) { $sender.Stop(); return }
            $timedOut = ([DateTime]::UtcNow.Ticks -gt [long]$tagObj.TimedOutTicks)
            if (-not $a.IsCompleted -and -not $timedOut) { return }
            $sender.Stop()
            $kindNow = [string]$tagObj.Kind
            $verbNow = if ($kindNow -eq 'restart') { '重启' } else { '关闭' }
            $res = $null
            try {
                if ($timedOut -and -not $a.IsCompleted) {
                    try { $p.Stop() } catch { }
                    & $st.SetStatus "$verbNow 超时（后台已中止）" '#F87171' '槽位操作超过 90 秒未返回，已中止；可再试一次'
                } else {
                    $res = $p.EndInvoke($a) | Select-Object -First 1
                    $toolName = if ($null -ne $res -and $res.PSObject.Properties['ToolId']) { [string]$res.ToolId } else { '' }
                    # ── 只有 Ok=true 才解绑（UI 线程统一回写），失败路径保持原状不动 ──
                    if ($null -ne $res -and $res.PSObject.Properties['Ok'] -and [bool]$res.Ok) {
                        $si = [int]$tagObj.SlotIdx
                        if ($si -ge 0 -and $si -lt @($st.SlotHwnds).Count) {
                            $clearHwnd = ConvertTo-SafeWindowHandle -Value (@($st.SlotHwnds)[$si])
                            $arrH = @($st.SlotHwnds)
                            if ($si -lt $arrH.Count) { $arrH[$si] = [IntPtr]::Zero }
                            $st.SlotHwnds = $arrH
                            $arrL = @($st.LastKnownSlotHwnds)
                            if ($si -lt $arrL.Count) { $arrL[$si] = [IntPtr]::Zero }
                            $st.LastKnownSlotHwnds = $arrL
                            $arrO = @($st.SlotOffline)
                            if ($si -lt $arrO.Count) { $arrO[$si] = $true }
                            $st.SlotOffline = $arrO
                            if ($clearHwnd -ne [IntPtr]::Zero -and $null -ne $st.ModeHiddenHwnds) {
                                $st.ModeHiddenHwnds = @(@($st.ModeHiddenHwnds) | Where-Object { $_ -ne $clearHwnd })
                            }
                            # 冷却只给「关闭」：重启正在重拉，加冷却会挡住新窗认领
                            if ($kindNow -eq 'stop' -and $null -ne $st.SlotClaimCooldownTicks) {
                                $arrC = @($st.SlotClaimCooldownTicks)
                                if ($si -lt $arrC.Count) { $arrC[$si] = [DateTime]::UtcNow.AddSeconds(6).Ticks }
                                $st.SlotClaimCooldownTicks = $arrC
                            }
                            # 只清「本槽位」，别把别的槽位状态一起抹掉
                            if ($null -ne $st.ZoomedSlot -and [int]$st.ZoomedSlot -eq $si) { $st.ZoomedSlot = -1 }
                            if ([int]$st.SelectedSlot -eq $si) { $st.SelectedSlot = -1 }
                            if ($null -ne $st.TaskUnread -and $si -lt @($st.TaskUnread).Count) {
                                $tu = @($st.TaskUnread); $tu[$si] = $false; $st.TaskUnread = $tu
                            }
                            if ($null -ne $st.TaskUnreadKind -and $si -lt @($st.TaskUnreadKind).Count) {
                                $tuk = @($st.TaskUnreadKind); $tuk[$si] = ''; $st.TaskUnreadKind = $tuk
                            }
                            if ($null -ne $st.TaskWatcherState) {
                                try { [void](Clear-TaskWatcherUnread -State $st.TaskWatcherState -SlotIndex $si) } catch { }
                                try {
                                    $twSlot = $st.TaskWatcherState.Slots[$si]
                                    if ($null -ne $twSlot) {
                                        $twSlot.Phase = 'Idle'
                                        $twSlot.ActiveStreakSec = 0.0
                                        $twSlot.QuietStreakSec = 0.0
                                        $twSlot.QuietStartUtc = $null
                                        $twSlot.ActiveStartUtc = $null
                                        $twSlot.LastActiveUtc = $null
                                        $twSlot.BusyDurationSec = 0
                                        $twSlot.HasUnreadDone = $false
                                        if ($twSlot.PSObject.Properties['UnreadKind']) { $twSlot.UnreadKind = '' }
                                        if ($twSlot.PSObject.Properties['ManualUnread']) { $twSlot.ManualUnread = $false }
                                        if ($twSlot.PSObject.Properties['ManualUnreadPinnedFocus']) { $twSlot.ManualUnreadPinnedFocus = $false }
                                        $twSlot.CpuPercent = 0.0
                                    }
                                } catch { }
                            }
                        }
                    }
                    if ($null -ne $res -and $res.PSObject.Properties['Ok'] -and -not [bool]$res.Ok) {
                        if ($res.PSObject.Properties['IsBusy'] -and [bool]$res.IsBusy) {
                            & $st.SetStatus "检测到 $([string]$tagObj.ToolId) 有新任务，已取消重启。请稍后再试。" '#FBBF24'
                        } else {
                            & $st.SetStatus "$verbNow 失败：$([string]$res.Reason)" '#F87171'
                        }
                    } elseif ($kindNow -eq 'restart') {
                        if ([bool]$tagObj.IsExt -and $null -ne $res -and $res.PSObject.Properties['Launch'] -and $null -ne $res.Launch) {
                            $lnExt = $res.Launch
                            $tidR = [string]$tagObj.ToolId
                            $tCfgR = $st.Config.Tools.$tidR
                            $tmoR = Get-ToolLauncherTimeoutMs -ToolConfig $tCfgR
                            $lpR = if ($null -ne $tCfgR -and $tCfgR.PSObject.Properties['LauncherPath']) { Resolve-ExpandedEnvPath -Path ([string]$tCfgR.LauncherPath) } else { '' }
                            $actR = if ($lnExt.PSObject.Properties['Action']) { [string]$lnExt.Action } else { '' }
                            $inFlR = ($actR -in @('LaunchViaExternalLauncher', 'ActivateExistingManager', 'WaitInFlight', 'VerifyEnhanced'))
                            $st.ExternalLaunchStates[$tidR] = New-ExternalLauncherTrackState `
                                -ToolId $tidR `
                                -LauncherPath $lpR `
                                -TimeoutMs $tmoR `
                                -InFlight $inFlR `
                                -ManagerExisted ([bool]$lnExt.ManagerRunning) `
                                -StatusCode ([string]$lnExt.StatusCode) `
                                -Reason ([string]$lnExt.Detail) `
                                -Action $actR `
                                -NeedsUserChoice ([bool]$lnExt.NeedsUserChoice) `
                                -NeedsManualStart ([bool]$lnExt.NeedsManualStart)
                        }
                        # 重启：立刻护航 + 唤醒观察 + 先做一次整组归位；后续由护航/巡检把新窗精确对齐
                        try {
                            [void](Start-StartupSettle -State $st -DurationMs (Get-StartupSettleDurationMs -Config $st.Config) -IntervalMs (Get-StartupSettleIntervalMs) -Log $st.WriteLog)
                        } catch { }
                        if ($null -ne $st.ApplyAlignAndLink) { [void](& $st.ApplyAlignAndLink $false $null $null) }
                        if ($null -ne $st.StartPresenceWatch) { & $st.StartPresenceWatch }
                        if ([bool]$tagObj.IsExt -and $null -ne $res -and $res.PSObject.Properties['Launch'] -and $null -ne $res.Launch -and $res.Launch.PSObject.Properties['StatusLabel']) {
                            & $st.SetStatus ("$toolName（Codex++）：$([string]$res.Launch.StatusLabel)") '#93C5FD' ([string]$res.Launch.Detail)
                        } else {
                            & $st.SetStatus "$verbNow完成：$toolName 正在重新拉起并归位…" '#34D399' '新窗口出现后会自动复原、对齐、置于底板之上'
                        }
                    } else {
                        if ([bool]$tagObj.IsExt -and $st.ExternalLaunchStates.ContainsKey([string]$tagObj.ToolId)) {
                            $st.ExternalLaunchStates.Remove([string]$tagObj.ToolId)
                        }
                        & $st.SetStatus "$verbNow完成：$toolName 已退出（不自动重拉）" '#34D399' '需要时左键点该胶囊即可重新拉起'
                    }
                }
            } catch {
                & $st.SetStatus "$verbNow 失败：$($_.Exception.Message)" '#F87171'
                # 收尾：已完成就直接 Dispose；未完成先异步中止再甩线程池（UI 线程绝不等待）
                try {
                    if ($a.IsCompleted) { try { $p.Dispose() } catch { } }
                    else { try { [void]$p.BeginStop($null, $null) } catch { }; try { [Workbench.Native.Win32Api]::DisposeOnThreadPool($p) } catch { } }
                } catch { }
                $busyReset = @($st.SlotActionBusy)
                $si = [int]$tagObj.SlotIdx
                if ($si -ge 0 -and $si -lt $busyReset.Count) { $busyReset[$si] = $false }
                $st.SlotActionBusy = $busyReset
                $st.SlotActionPs = $null
                $st.SlotActionAsync = $null
                $st.SlotActionTimer = $null
                & $st.RefreshBarUI
                if ($null -ne $st.StageBackdrop) { Update-StageBackdropLayout -StageCtx $st.StageBackdrop }
            }
        })
        $sat.Start()
    }.GetNewClosure()
    $state.SlotActionInvoke = $slotActionAsync

    # ── 右键菜单极简样式（自绘模板：无白色图标列、圆角、悬停高亮、主题联动）──
    $menuStyleXaml = @'
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                    xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
    <ControlTemplate x:Key="SlotMenuTemplate" TargetType="ContextMenu">
        <Border x:Name="bd" CornerRadius="8" Padding="4" Margin="6"
                Background="{DynamicResource SlotMenuBgBrush}"
                BorderBrush="{DynamicResource SlotMenuBorderBrush}"
                BorderThickness="1" SnapsToDevicePixels="True">
            <Border.Effect>
                <DropShadowEffect BlurRadius="14" ShadowDepth="3" Direction="270" Opacity="0.55" Color="#000000"/>
            </Border.Effect>
            <StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Cycle"/>
        </Border>
    </ControlTemplate>
    <Style x:Key="SlotMenuStyle" TargetType="ContextMenu">
        <Setter Property="Template" Value="{StaticResource SlotMenuTemplate}"/>
        <Setter Property="FontFamily" Value="Microsoft YaHei UI"/>
        <Setter Property="FontSize" Value="12.5"/>
        <Setter Property="Foreground" Value="{DynamicResource SlotMenuFgBrush}"/>
        <Setter Property="HasDropShadow" Value="False"/>
        <Setter Property="SnapsToDevicePixels" Value="True"/>
    </Style>
    <ControlTemplate x:Key="SlotMenuItemTemplate" TargetType="MenuItem">
        <Border x:Name="bd" CornerRadius="5" Padding="12,7" Background="Transparent" SnapsToDevicePixels="True">
            <ContentPresenter ContentSource="Header" RecognizesAccessKey="True" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
            <Trigger Property="IsHighlighted" Value="True">
                <Setter TargetName="bd" Property="Background" Value="{DynamicResource SlotMenuHoverBrush}"/>
            </Trigger>
            <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.42"/>
            </Trigger>
        </ControlTemplate.Triggers>
    </ControlTemplate>
    <Style x:Key="SlotMenuItemStyle" TargetType="MenuItem">
        <Setter Property="Template" Value="{StaticResource SlotMenuItemTemplate}"/>
        <Setter Property="FontSize" Value="12.5"/>
        <Setter Property="Padding" Value="0"/>
        <Setter Property="Background" Value="Transparent"/>
        <Setter Property="Foreground" Value="{DynamicResource SlotMenuFgBrush}"/>
    </Style>
    <ControlTemplate x:Key="SlotMenuSeparatorTemplate" TargetType="Separator">
        <Border Height="1" Margin="8,4" Background="{DynamicResource SlotMenuBorderBrush}" SnapsToDevicePixels="True"/>
    </ControlTemplate>
    <Style x:Key="SlotMenuSeparatorStyle" TargetType="Separator">
        <Setter Property="Template" Value="{StaticResource SlotMenuSeparatorTemplate}"/>
    </Style>
</ResourceDictionary>
'@
    $menuStyleDict = $null
    try {
        $menuStyleDict = [System.Windows.Markup.XamlReader]::Parse($menuStyleXaml)
    } catch {
        if ($null -ne $state.WriteLog) { & $state.WriteLog ('[MenuStyle] parse failed: ' + $_.Exception.Message) }
        $menuStyleDict = $null
    }
    $slotMenuStyle = if ($null -ne $menuStyleDict) { $menuStyleDict['SlotMenuStyle'] } else { $null }
    $slotMenuItemStyle = if ($null -ne $menuStyleDict) { $menuStyleDict['SlotMenuItemStyle'] } else { $null }
    $slotMenuSepStyle = if ($null -ne $menuStyleDict) { $menuStyleDict['SlotMenuSeparatorStyle'] } else { $null }

    # 主题联动：把 4 个画刷写进每个菜单自己的 Resources（必须强类型 Brush，避免 PSObject 强转）
    $refreshSlotMenuTheme = {
        $th = $state.Theme
        $bgHex = '#1E2334'
        $fgHex = '#E5E7EB'
        $bdHex = '#2A324D'
        $accentHex = '#3B82F6'
        if ($null -ne $th) {
            try {
                $bgHex = Get-SettingsHexTint -Hex ([string]$th.CardBg) -Delta 12
                $fgHex = [string]$th.TextPrimary
                $bdHex = [string]$th.CardBorder
                $accentHex = [string]$th.Accent
            } catch { }
        }
        foreach ($sm in @(if ($null -ne $state.SlotMenus) { $state.SlotMenus } else { @() })) {
            if ($null -eq $sm -or $null -eq $sm.Menu) { continue }
            try {
                $mnu = $sm.Menu
                $mnu.Resources['SlotMenuBgBrush'] = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $bgHex)
                $mnu.Resources['SlotMenuFgBrush'] = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $fgHex)
                $mnu.Resources['SlotMenuBorderBrush'] = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $bdHex)
                $mnu.Resources['SlotMenuHoverBrush'] = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $accentHex 0.30)
            } catch { }
        }
        if ($null -ne $state.InboxControls -and $state.InboxControls.Count -gt 0) {
            try {
                if ($null -ne $state.InboxControls['Border']) {
                    $state.InboxControls['Border'].Background = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $bgHex)
                    $state.InboxControls['Border'].BorderBrush = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $bdHex)
                }
                if ($null -ne $state.InboxControls['Title']) {
                    $state.InboxControls['Title'].Foreground = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $fgHex)
                }
                if ($null -ne $state.InboxControls['EmptyText']) {
                    $secHex = if ($null -ne $th -and $th.PSObject.Properties['TextSecondary']) { [string]$th.TextSecondary } else { '#9CA3AF' }
                    $state.InboxControls['EmptyText'].Foreground = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $secHex)
                }
                if ($null -ne $state.InboxPopup -and [bool]$state.InboxPopup.IsOpen -and $null -ne $state.RefreshInboxPopup) {
                    & $state.RefreshInboxPopup
                }
            } catch { }
        }
    }.GetNewClosure()
    $state.RefreshSlotMenuTheme = $refreshSlotMenuTheme

    # Wire all Slot Capsule Buttons (Click offline to launch; Click two to swap; Double-click to zoom; Right-click menu: restart/stop)
    for ($idx = 0; $idx -lt $state.SlotButtons.Count; $idx++) {
        $btn = $state.SlotButtons[$idx]
        $btn.Tag = $idx

        # 右键菜单：重启此应用 / 关闭此应用（自绘模板，贴合当前主题）
        $slotMenu = New-Object System.Windows.Controls.ContextMenu
        $slotMenu.Tag = $idx
        if ($null -ne $slotMenuStyle) {
            $slotMenu.Style = $slotMenuStyle
        } else {
            $slotMenu.Background = New-SettingsBrush '#1E2334'
            $slotMenu.Foreground = New-SettingsBrush '#E5E7EB'
        }

        $miRestart = New-Object System.Windows.Controls.MenuItem
        $miRestart.Header = '重启此应用'
        $miRestart.Tag = $idx
        if ($null -ne $slotMenuItemStyle) { $miRestart.Style = $slotMenuItemStyle }
        $miRestart.Add_Click({
            param($ms, $me)
            $me.Handled = $true
            $mi = [int]$ms.Tag
            if ($null -ne $state.SlotActionInvoke) { & $state.SlotActionInvoke $mi 'restart' }
        }.GetNewClosure())

        $miStop = New-Object System.Windows.Controls.MenuItem
        $miStop.Header = '关闭此应用'
        $miStop.Tag = $idx
        if ($null -ne $slotMenuItemStyle) { $miStop.Style = $slotMenuItemStyle }
        $miStop.Add_Click({
            param($ms, $me)
            $me.Handled = $true
            $mi = [int]$ms.Tag
            if ($null -ne $state.SlotActionInvoke) { & $state.SlotActionInvoke $mi 'stop' }
        }.GetNewClosure())

        [void]$slotMenu.Items.Add($miRestart)
        [void]$slotMenu.Items.Add($miStop)

        $miMarkUnread = New-Object System.Windows.Controls.MenuItem
        $miMarkUnread.Header = '标为未读（稍后处理）'
        $miMarkUnread.Tag = $idx
        if ($null -ne $slotMenuItemStyle) { $miMarkUnread.Style = $slotMenuItemStyle }
        $miMarkUnread.Add_Click({
            param($ms, $me)
            $me.Handled = $true
            $mi = [int]$ms.Tag
            $ordNow = @(Get-ActiveSlotOrder -Config $state.Config)
            if ($mi -lt 0 -or $mi -ge $ordNow.Count) { return }
            $tidM = [string]$ordNow[$mi]
            $dNameM = try { [string]$state.Config.Tools.$tidM.DisplayName } catch { $tidM }
            if ($null -eq $state.TaskWatcherState) {
                $state.TaskWatcherState = New-TaskWatcherState -ToolIds $ordNow -SilenceSeconds (Get-TaskWatcherStartupSilenceSeconds)
            } else {
                [void](Sync-TaskWatcherSlotIds -State $state.TaskWatcherState -ToolIds $ordNow)
            }
            $fgM = [IntPtr]::Zero
            try { $fgM = [Workbench.Native.Win32Api]::GetActiveForegroundWindow() } catch { $fgM = [IntPtr]::Zero }
            $slotHM = if ($mi -lt @($state.SlotHwnds).Count) { [IntPtr]$state.SlotHwnds[$mi] } else { [IntPtr]::Zero }
            $isFocM = ($fgM -ne [IntPtr]::Zero -and $slotHM -ne [IntPtr]::Zero -and $fgM -eq $slotHM)
            [void](Set-TaskWatcherSlotManualUnread -State $state.TaskWatcherState -SlotIndex $mi -ToolName $dNameM -IsCurrentlyFocused $isFocM)
            if ($null -ne $state.SyncUnreadFromWatcher) { & $state.SyncUnreadFromWatcher }
            & $refreshBarUI
            if ($null -ne $state.RefreshInboxPopup -and $null -ne $state.InboxPopup -and [bool]$state.InboxPopup.IsOpen) {
                & $state.RefreshInboxPopup
            }
            & $setStatus "已将 $dNameM 标为未读（稍后处理）" '#93C5FD'
            & $writeWorkbenchLog ("[TaskWatcher] slot={0} tool={1} manual-unread=True" -f $mi, $tidM)
        }.GetNewClosure())

        $miMuteSlot = New-Object System.Windows.Controls.MenuItem
        $miMuteSlot.Header = '临时静音此槽位'
        $miMuteSlot.Tag = $idx
        if ($null -ne $slotMenuItemStyle) { $miMuteSlot.Style = $slotMenuItemStyle }
        $miMuteSlot.Add_Click({
            param($ms, $me)
            $me.Handled = $true
            $mi = [int]$ms.Tag
            $ordNow = @(Get-ActiveSlotOrder -Config $state.Config)
            if ($mi -lt 0 -or $mi -ge $ordNow.Count) { return }
            $tidM = [string]$ordNow[$mi]
            $dNameM = try { [string]$state.Config.Tools.$tidM.DisplayName } catch { $tidM }
            if ($null -eq $state.TaskWatcherState) {
                $state.TaskWatcherState = New-TaskWatcherState -ToolIds $ordNow -SilenceSeconds (Get-TaskWatcherStartupSilenceSeconds)
            } else {
                [void](Sync-TaskWatcherSlotIds -State $state.TaskWatcherState -ToolIds $ordNow)
            }
            $wasMuted = Test-TaskWatcherSlotMuted -State $state.TaskWatcherState -ToolId $tidM
            $nowMuted = Set-TaskWatcherSlotMuted -State $state.TaskWatcherState -ToolId $tidM -Muted (-not $wasMuted)
            & $refreshBarUI
            if ($null -ne $state.RefreshInboxPopup -and $null -ne $state.InboxPopup -and [bool]$state.InboxPopup.IsOpen) {
                & $state.RefreshInboxPopup
            }
            if ($nowMuted) {
                & $setStatus "$dNameM：已临时静音（仅保留顶栏提醒）" '#93C5FD'
            } else {
                & $setStatus "$dNameM：已恢复声音与微信提醒" '#34D399'
            }
            & $writeWorkbenchLog ("[TaskWatcher] slot={0} tool={1} muted={2}" -f $mi, $tidM, $nowMuted)
        }.GetNewClosure())

        [void]$slotMenu.Items.Add($miMarkUnread)
        [void]$slotMenu.Items.Add($miMuteSlot)

        # 「升为主格」仅在 1大2 模式的次要槽位上出现（保留原右键快捷功能）
        $miPromote = New-Object System.Windows.Controls.MenuItem
        $miPromote.Header = '升为主格'
        $miPromote.Tag = $idx
        if ($null -ne $slotMenuItemStyle) { $miPromote.Style = $slotMenuItemStyle }
        $miPromote.Visibility = [System.Windows.Visibility]::Collapsed
        $miPromote.Add_Click({
            param($ms, $me)
            $me.Handled = $true
            $mi = [int]$ms.Tag
            $promoteModeOk = $false
            try { $promoteModeOk = ((Get-LayoutModeCanonical -Mode ([string]$state.Config.Mode)) -in @('Focus1Plus2', 'Triple1Plus2')) } catch { $promoteModeOk = ($state.Config.Mode -eq 'Focus1Plus2') }
            if (-not $promoteModeOk -or $mi -lt 1) { return }
            $state.SelectedSlot = -1
            $state.ZoomedSlot = -1
            if ((Test-SlotModeHidden -Mode ([string]$state.Config.Mode) -SlotIndex $mi) -and $state.ModeHiddenHwnds.Count -gt 0) {
                $inH = if ($mi -lt @($state.SlotHwnds).Count) { [IntPtr]$state.SlotHwnds[$mi] } else { [IntPtr]::Zero }
                if ($inH -ne [IntPtr]::Zero -and ($state.ModeHiddenHwnds -contains $inH)) {
                    [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($inH))
                    $state.ModeHiddenHwnds = @($state.ModeHiddenHwnds | Where-Object { $_ -ne $inH })
                } else {
                    [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]$state.ModeHiddenHwnds)
                    $state.ModeHiddenHwnds = @()
                }
            }
            $state.Config = Promote-SlotToPrimary -Config $state.Config -SlotIndex $mi
            $state.Config = Save-WorkbenchConfig -Config $state.Config -Path $state.ConfigPath
            & $refreshBarUI
            if ($null -ne $state.StageBackdrop) { Update-StageBackdropLayout -StageCtx $state.StageBackdrop }
            [void](& $applyAlignAndLink $false $null $null)
        }.GetNewClosure())

        $sepPromote = New-Object System.Windows.Controls.Separator
        if ($null -ne $slotMenuSepStyle) { $sepPromote.Style = $slotMenuSepStyle }
        $sepPromote.Visibility = [System.Windows.Visibility]::Collapsed

        [void]$slotMenu.Items.Add($sepPromote)
        [void]$slotMenu.Items.Add($miPromote)

        # 外部启动器（Codex++）右键菜单项：仅外部启动器槽位显示，无模态弹窗、显式用户选择
        $miExtStatus = New-Object System.Windows.Controls.MenuItem
        $miExtStatus.Header = 'Codex++ 状态：未启动'
        $miExtStatus.IsEnabled = $false
        $miExtStatus.Visibility = [System.Windows.Visibility]::Collapsed
        if ($null -ne $slotMenuItemStyle) { $miExtStatus.Style = $slotMenuItemStyle }

        $miExtRestart = New-Object System.Windows.Controls.MenuItem
        $miExtRestart.Header = '通过 Codex++ 启动/重启'
        $miExtRestart.Tag = $idx
        $miExtRestart.Visibility = [System.Windows.Visibility]::Collapsed
        if ($null -ne $slotMenuItemStyle) { $miExtRestart.Style = $slotMenuItemStyle }
        $miExtRestart.Add_Click({
            param($ms, $me)
            $me.Handled = $true
            $mi = [int]$ms.Tag
            $ordNow = @(Get-ActiveSlotOrder -Config $state.Config)
            if ($mi -lt 0 -or $mi -ge $ordNow.Count) { return }
            $tidM = [string]$ordNow[$mi]
            $isOffM = ($mi -lt @($state.SlotOffline).Count -and [bool]$state.SlotOffline[$mi])
            if ($isOffM) {
                if ($state.ExternalLaunchStates.ContainsKey($tidM)) {
                    $state.ExternalLaunchStates[$tidM]['UserKeptNative'] = $false
                }
                if ($null -ne $state.LaunchSingleSlotWithOptions) { & $state.LaunchSingleSlotWithOptions $mi $false }
            } else {
                if ($null -ne $state.SlotActionInvoke) { & $state.SlotActionInvoke $mi 'restart' }
            }
        }.GetNewClosure())

        $miExtKeepNative = New-Object System.Windows.Controls.MenuItem
        $miExtKeepNative.Header = '暂保留当前原生窗口'
        $miExtKeepNative.Tag = $idx
        $miExtKeepNative.Visibility = [System.Windows.Visibility]::Collapsed
        if ($null -ne $slotMenuItemStyle) { $miExtKeepNative.Style = $slotMenuItemStyle }
        $miExtKeepNative.Add_Click({
            param($ms, $me)
            $me.Handled = $true
            $mi = [int]$ms.Tag
            $ordNow = @(Get-ActiveSlotOrder -Config $state.Config)
            if ($mi -lt 0 -or $mi -ge $ordNow.Count) { return }
            $tidM = [string]$ordNow[$mi]
            $dNameM = $state.Config.Tools.$tidM.DisplayName
            $trKeep = if ($state.ExternalLaunchStates.ContainsKey($tidM)) { $state.ExternalLaunchStates[$tidM] } else { New-ExternalLauncherTrackState -ToolId $tidM }
            $trKeep['InFlight'] = $false
            $trKeep['UserKeptNative'] = $true
            $trKeep['NeedsUserChoice'] = $false
            $trKeep['StatusCode'] = 'NativeMode'
            $trKeep['StatusLabel'] = (Get-ExternalLauncherStatusLabel -StatusCode 'NativeMode')
            $trKeep['Reason'] = '用户已选择暂时保留当前原生窗口（后续可右键选择「通过 Codex++ 启动/重启」切回增强模式）。'
            $state.ExternalLaunchStates[$tidM] = $trKeep
            & $writeWorkbenchLog ("[ExternalLauncher] tool={0} user-action=keep-native" -f $tidM)
            & $setStatus ("$dNameM：已暂保留原生窗口") '#FBBF24' ([string]$trKeep['Reason'])
            & $refreshBarUI
        }.GetNewClosure())

        $miExtNativeFb = New-Object System.Windows.Controls.MenuItem
        $miExtNativeFb.Header = '临时以原生方式启动（备用）'
        $miExtNativeFb.Tag = $idx
        $miExtNativeFb.Visibility = [System.Windows.Visibility]::Collapsed
        if ($null -ne $slotMenuItemStyle) { $miExtNativeFb.Style = $slotMenuItemStyle }
        $miExtNativeFb.Add_Click({
            param($ms, $me)
            $me.Handled = $true
            $mi = [int]$ms.Tag
            if ($null -ne $state.LaunchSingleSlotWithOptions) { & $state.LaunchSingleSlotWithOptions $mi $true }
        }.GetNewClosure())

        $miExtConfig = New-Object System.Windows.Controls.MenuItem
        $miExtConfig.Header = '修改启动器路径 / 切换模式…'
        $miExtConfig.Tag = $idx
        $miExtConfig.Visibility = [System.Windows.Visibility]::Collapsed
        if ($null -ne $slotMenuItemStyle) { $miExtConfig.Style = $slotMenuItemStyle }
        $miExtConfig.Add_Click({
            param($ms, $me)
            $me.Handled = $true
            $mi = [int]$ms.Tag
            $ordNow = @(Get-ActiveSlotOrder -Config $state.Config)
            if ($mi -lt 0 -or $mi -ge $ordNow.Count) { return }
            $tidM = [string]$ordNow[$mi]
            if ($null -ne $state.OpenSettings) {
                & $state.OpenSettings
                if ($null -ne $state.SettingsCtx -and $null -ne $state.SettingsCtx.SelectEditSlot) {
                    try { [void](& $state.SettingsCtx.SelectEditSlot $tidM) } catch { }
                }
            }
        }.GetNewClosure())

        [void]$slotMenu.Items.Add($miExtStatus)
        [void]$slotMenu.Items.Add($miExtRestart)
        [void]$slotMenu.Items.Add($miExtKeepNative)
        [void]$slotMenu.Items.Add($miExtNativeFb)
        [void]$slotMenu.Items.Add($miExtConfig)

        $btn.ContextMenu = $slotMenu
        $state.SlotMenus += @{
            Index             = $idx
            Menu              = $slotMenu
            Restart           = $miRestart
            Stop              = $miStop
            MarkUnread        = $miMarkUnread
            MuteSlot          = $miMuteSlot
            Promote           = $miPromote
            Separator         = $sepPromote
            ExtStatus         = $miExtStatus
            ExtRestart        = $miExtRestart
            ExtKeepNative     = $miExtKeepNative
            ExtNativeFallback = $miExtNativeFb
            ExtConfig         = $miExtConfig
        }

        $btn.Add_Click({
            param($s, $e)
            # 隐藏/停用的胶囊 Tag 已被清空：严格静默返回，绝不把 '' 当 0 号槽位处理
            if ($null -eq $s.Tag -or [string]::IsNullOrWhiteSpace([string]$s.Tag)) { return }
            $i = [int]$s.Tag
            $liveOrder = @(Get-ActiveSlotOrder -Config $state.Config)
            if ($i -lt 0 -or $i -ge $liveOrder.Count) { return }
            if ($i -ge @($state.SlotOffline).Count) { return }
            if ([bool]$state.SlotOffline[$i]) {
                $state.SelectedSlot = -1
                & $refreshBarUI
                if ($null -ne $state.StageBackdrop) {
                    Update-StageBackdropLayout -StageCtx $state.StageBackdrop
                }
                & $launchSingleSlotAsync $i
                return
            }
            $clickSwapOk = $false
            try { $clickSwapOk = ((Get-LayoutModeCanonical -Mode ([string]$state.Config.Mode)) -in @('Focus1Plus2', 'Triple1Plus2')) } catch { $clickSwapOk = ($state.Config.Mode -eq 'Focus1Plus2') }
            if (-not $clickSwapOk -or $state.ZoomedSlot -ge 0) {
                $state.SelectedSlot = -1
                & $focusSlotByIndex $i
                return
            }
            if ($state.SelectedSlot -lt 0) {
                $state.SelectedSlot = $i
                & $refreshBarUI
                if ($null -ne $state.StageBackdrop) {
                    Update-StageBackdropLayout -StageCtx $state.StageBackdrop
                }
                & $setStatus "已选中第 $($i + 1) 格，点另一槽位互换" '#93C5FD'
            } elseif ($state.SelectedSlot -eq $i) {
                $state.SelectedSlot = -1
                & $refreshBarUI
                if ($null -ne $state.StageBackdrop) {
                    Update-StageBackdropLayout -StageCtx $state.StageBackdrop
                }
                & $setStatus '已取消选中' '#9CA3AF'
            } else {
                $a = $state.SelectedSlot
                $state.SelectedSlot = -1
                $state.ZoomedSlot = -1
                $aHid = Test-SlotModeHidden -Mode ([string]$state.Config.Mode) -SlotIndex $a
                $iHid = Test-SlotModeHidden -Mode ([string]$state.Config.Mode) -SlotIndex $i
                if ($state.ModeHiddenHwnds.Count -gt 0 -and ($aHid -or $iHid)) {
                    $toRestore = @()
                    foreach ($hIdx in @($a, $i)) {
                        if (Test-SlotModeHidden -Mode ([string]$state.Config.Mode) -SlotIndex $hIdx) {
                            $hh = if ($hIdx -lt @($state.SlotHwnds).Count) { [IntPtr]$state.SlotHwnds[$hIdx] } else { [IntPtr]::Zero }
                            if ($hh -ne [IntPtr]::Zero -and ($state.ModeHiddenHwnds -contains $hh)) { $toRestore += $hh }
                        }
                    }
                    if ($toRestore.Count -gt 0) {
                        [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]$toRestore)
                        $state.ModeHiddenHwnds = @($state.ModeHiddenHwnds | Where-Object { $toRestore -notcontains $_ })
                    } else {
                        [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]$state.ModeHiddenHwnds)
                        $state.ModeHiddenHwnds = @()
                    }
                }
                $state.Config = Swap-WorkbenchSlots -Config $state.Config -IndexA $a -IndexB $i
                $state.Config = Save-WorkbenchConfig -Config $state.Config -Path $state.ConfigPath
                & $refreshBarUI
                if ($null -ne $state.StageBackdrop) {
                    Update-StageBackdropLayout -StageCtx $state.StageBackdrop
                }
                [void](& $applyAlignAndLink $false $null $null)
            }
        }.GetNewClosure())

        $btn.Add_MouseRightButtonUp({
            param($s, $e)
            if ($null -eq $s.Tag -or [string]::IsNullOrWhiteSpace([string]$s.Tag)) { return }
            $i = [int]$s.Tag
            # 已挂 ContextMenu 时交给右键菜单处理（升为主格改为菜单项），避免与菜单重复触发
            if ($null -ne $s.ContextMenu) { $e.Handled = $false; return }
            if ($i -lt 0 -or $i -ge @(Get-ActiveSlotOrder -Config $state.Config).Count) { return }
            # 右键「升为主格」：1大2 与三格 1+2 都适用（第 2 格起可提为主格）
            $swapModeMenu = $false
            try { $swapModeMenu = ((Get-LayoutModeCanonical -Mode ([string]$state.Config.Mode)) -in @('Focus1Plus2', 'Triple1Plus2')) } catch { $swapModeMenu = ($state.Config.Mode -eq 'Focus1Plus2') }
            if ($swapModeMenu -and $i -ge 1) {
                $e.Handled = $true
                $state.SelectedSlot = -1
                $state.ZoomedSlot = -1
                if ((Test-SlotModeHidden -Mode ([string]$state.Config.Mode) -SlotIndex $i) -and $state.ModeHiddenHwnds.Count -gt 0) {
                    $inHR = if ($i -lt @($state.SlotHwnds).Count) { [IntPtr]$state.SlotHwnds[$i] } else { [IntPtr]::Zero }
                    if ($inHR -ne [IntPtr]::Zero -and ($state.ModeHiddenHwnds -contains $inHR)) {
                        [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($inHR))
                        $state.ModeHiddenHwnds = @($state.ModeHiddenHwnds | Where-Object { $_ -ne $inHR })
                    } else {
                        [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]$state.ModeHiddenHwnds)
                        $state.ModeHiddenHwnds = @()
                    }
                }
                $state.Config = Promote-SlotToPrimary -Config $state.Config -SlotIndex $i
                $state.Config = Save-WorkbenchConfig -Config $state.Config -Path $state.ConfigPath
                & $refreshBarUI
            if ($null -ne $state.StageBackdrop) {
                Update-StageBackdropLayout -StageCtx $state.StageBackdrop
            }
                [void](& $applyAlignAndLink $false $null $null)
            }
        }.GetNewClosure())

        $btn.Add_MouseDoubleClick({
            param($s, $e)
            if ($null -eq $s.Tag -or [string]::IsNullOrWhiteSpace([string]$s.Tag)) { return }
            $i = [int]$s.Tag
            $e.Handled = $true
            $state.SelectedSlot = -1
            & $toggleSlotZoom $i
        }.GetNewClosure())
    }
    & $refreshSlotMenuTheme

    $state.Controls['BtnMode'].Add_Click({
        & $cycleMode
    }.GetNewClosure())

    $state.Controls['BtnExitZoom'].Add_Click({
        & $toggleSlotZoom -1
    }.GetNewClosure())

    $state.Controls['BtnRatio'].Add_Click({
        $cur = [double]$state.Config.PrimaryRatio
        $choices = @(if ($null -ne $state.RatioChoices) { $state.RatioChoices })
        if ($choices.Count -eq 0) { return }
        $nextIdx = 0
        for ($i = 0; $i -lt $choices.Count; $i++) {
            if ([Math]::Abs($choices[$i] - $cur) -lt 0.015) {
                $nextIdx = ($i + 1) % $choices.Count
                break
            }
        }
        $state.Config.PrimaryRatio = $choices[$nextIdx]
        $state.Config = Save-WorkbenchConfig -Config $state.Config -Path $state.ConfigPath
        & $refreshBarUI
        [void](& $applyAlignAndLink $false $null $null)
    }.GetNewClosure())

    $state.Controls['BtnLink'].Add_Click({
        $next = -not [bool]$state.Config.LinkGroupEnabled
        $state.Config.LinkGroupEnabled = $next
        $state.Config = Save-WorkbenchConfig -Config $state.Config -Path $state.ConfigPath
        $state.LinkController.SetEnabled($next)
        if ($null -ne $state.Controls['MenuLink']) { $state.Controls['MenuLink'].Checked = $next }
        & $refreshBarUI
        & $setStatus $(if ($next) { 'Z 轴联动已开启：点击任意 AI 窗口将整体浮起' } else { 'Z 轴联动已关闭：可自由用其他窗口临时覆盖' }) '#93C5FD'
    }.GetNewClosure())

    $state.Controls['BtnSingleAltTab'].Add_Click({
        $next = -not [bool]$state.Config.SingleAltTabMode
        $state.Config.SingleAltTabMode = $next
        $state.Config = Save-WorkbenchConfig -Config $state.Config -Path $state.ConfigPath
        $live = @(Get-ManagedWindowHandles -Config $state.Config)
        if ($live.Count -gt 0) {
            $state.ManagedHwnds = $live
            if ($state.TopBarHwnd -ne [IntPtr]::Zero) {
                $state.LinkController.UpdateManagedWindows($state.TopBarHwnd, [IntPtr[]]$live, $state.BackdropHwnd)
            }
        }
        $allToggleHwnds = @()
        $toggleSeen = New-Object 'System.Collections.Generic.HashSet[Int64]'
        foreach ($rawT in (@($state.ManagedHwnds) + @($state.ModeHiddenHwnds) + @($state.SlotHwnds))) {
            $th = ConvertTo-SafeWindowHandle -Value $rawT
            if ($th -ne [IntPtr]::Zero -and $toggleSeen.Add([int64]$th)) { $allToggleHwnds += $th }
        }
        & $applyAltTabStyles $next ([IntPtr[]]$allToggleHwnds)
        & $refreshBarUI
        & $setStatus $(if ($next) { '单窗 Alt+Tab 已开启：任务栏与 Alt+Tab 合并为「Agent工作台」' } else { '单窗 Alt+Tab 已关闭：已还原各 AI 独立任务栏显示' }) '#93C5FD'
    }.GetNewClosure())

    $restartCompact = {
        if ($state.IsRestartingCompact) { return }
        $state.IsRestartingCompact = $true
        & $setStatus '正在彻底结束并带 1.0 缩放重开 DSH 与 WorkBuddy（不碰 Antigravity）...' '#93C5FD'

        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            param($ctrlPath, $cfg, $barPx)
            . $ctrlPath
            Restart-CompactDshAndWorkBuddy -Config $cfg -TopBarHeight $barPx
        }).AddArgument((Join-Path $PSScriptRoot 'WindowController.ps1')).AddArgument($state.Config).AddArgument($state.BarHeightPx)
        $async = $ps.BeginInvoke()

        $state.CompactPs = $ps
        $state.CompactAsync = $async
        $ct = New-Object System.Windows.Threading.DispatcherTimer
        $ct.Interval = [TimeSpan]::FromMilliseconds(250)
        $state.CompactTimer = $ct
        $ct.Tag = $state
        $ct.Add_Tick({
            param($sender, $e)
            $st = $sender.Tag
            if ($null -eq $st) { $sender.Stop(); return }
            $a = $st.CompactAsync
            $p = $st.CompactPs
            if ($null -eq $a -or $null -eq $p) { $sender.Stop(); $st.IsRestartingCompact = $false; return }
            if ($a.IsCompleted) {
                $sender.Stop()
                try {
                    [void]$p.EndInvoke($a)
                    [void](& $st.ApplyAlignAndLink $false $null $null)
                    $fresh = @(Get-ManagedWindowHandles -Config $st.Config | Where-Object { $_ -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($_) })
                    if ($fresh.Count -gt 0 -and $st.TopBarHwnd -ne [IntPtr]::Zero) {
                        $freshArr = [IntPtr[]]$fresh
                        $st.ManagedHwnds = $fresh
                        $st.LinkController.UpdateManagedWindows($st.TopBarHwnd, $freshArr, $st.BackdropHwnd)
                        & $st.ApplyAltTabStyles ([bool]$st.Config.SingleAltTabMode) $freshArr
                        [Workbench.Native.Win32Api]::BringGroupToFront($st.TopBarHwnd, $freshArr, [IntPtr]::Zero, $st.BackdropHwnd, $false)
                    }
                } catch {
                    & $st.ReportUiError '紧凑重启失败' 'CompactRestartError' $_
                } finally {
                    try { $p.Dispose() } catch { }
                    $st.CompactPs = $null; $st.CompactAsync = $null; $st.CompactTimer = $null
                    $st.IsRestartingCompact = $false
                }
            }
        })
        $ct.Start()
    }.GetNewClosure()
    $state.RestartCompact = $restartCompact
    $state.Controls['BtnCompactRestart'].Add_Click({ & $restartCompact }.GetNewClosure())

    # ── 统一退出入口：可选「直接退出所有 AI 应用」────────────────
    $state.ConfirmExitApps = {
        param($message)
        [System.Windows.MessageBox]::Show($win, $message, '确认退出工作台',
            [System.Windows.MessageBoxButton]::YesNoCancel, [System.Windows.MessageBoxImage]::Warning,
            [System.Windows.MessageBoxResult]::Cancel)
    }.GetNewClosure()
    $exitWorkbench = {
        param([switch]$KeepApps)
        if ($state.IsExiting -or $state.IsExitingNow) { return }
        $state.IsExitingNow = $true
        # 必须在进入 finally 关窗逻辑之前完成确认。弹窗失败、关闭或未知返回值都取消。
        $accepted = $false
        $closeApps = $false
        try {
            $choice = 'No'
            if (-not $KeepApps -and $state.Config.PSObject.Properties['ExitCloseApps'] -and $state.Config.ExitCloseApps) {
                $warning = Get-WorkbenchExitWarning -Config $state.Config -TaskWatcherState $state.TaskWatcherState
                if ($warning) { $choice = [string](& $state.ConfirmExitApps $warning) }
            }
            if ($choice -notin @('Yes', 'No')) { return }
            $closeApps = $choice -eq 'Yes'
            $accepted = $true
        } catch {
            & $writeWorkbenchLog ("[Exit] confirmation failed, canceled: " + $_.Exception.Message)
            & $setStatus '无法确认，已取消退出。可通过托盘仅退出工作台。' '#FBBF24'
            return
        } finally {
            if (-not $accepted) { $state.IsExitingNow = $false }
        }
        try {
            & $writeWorkbenchLog '[Exit] requested'
            if ($closeApps) {
                try {
                    & $setStatus '正在向选定的应用发送关闭请求…' '#FBBF24' '设置中心 → 通用 → 退出时询问是否关闭应用'
                    if (Get-Command Stop-WorkbenchApps -ErrorAction SilentlyContinue) {
                        $res = Stop-WorkbenchApps -Config $state.Config -GraceMs 0 -TotalTimeoutMs 5000 -LogPath $state.LogPath
                        & $writeWorkbenchLog ("[ExitCloseApps] closed={0} forced={1} skipped={2}" -f $res.ClosedCount, $res.ForcedCount, (@($res.Skipped) -join ','))
                    } else {
                        & $writeWorkbenchLog '[ExitCloseApps] Stop-WorkbenchApps 未加载，跳过应用退出'
                    }
                } catch {
                    # 关应用失败绝不阻塞退出
                    & $writeWorkbenchLog ("[ExitCloseApps] 失败(不阻塞退出): " + $_.Exception.Message)
                }
            }
        } finally {
            $state.IsExiting = $true
            $state.IsExitingNow = $false
            try { if ($null -ne $state.UnregisterSystemEvents) { & $state.UnregisterSystemEvents } } catch { }
            & $writeWorkbenchLog '[Exit] closing top bar'
            try { $win.Close() } catch { & $writeWorkbenchLog ("[Exit] Close 异常: " + $_.Exception.Message) }
            # 兜底看门狗：只有在 Close() 之后窗口仍然可见（真的没关掉）时才需要；
            # ShowDialog 宿主关闭后 IsVisible 为 false，绝不能再起强制 Exit(0) 的计时器。
            $stillVisible = $false
            try { $stillVisible = [bool]$win.IsVisible } catch { $stillVisible = $false }
            # finally 块内不能 return：用 if 包裹整段看门狗
            if ($stillVisible) {
            try {
                $exitWatch = New-Object System.Windows.Threading.DispatcherTimer
                $exitWatch.Interval = [TimeSpan]::FromMilliseconds(1200)
                $exitWatch.Tag = $state
                $state.ExitWatchTimer = $exitWatch
                $exitWatch.Add_Tick({
                    param($sender, $e)
                    $sender.Stop()
                    $st = $sender.Tag
                    if ($null -eq $st) { return }
                    try {
                        if ($null -ne $st.Window -and [bool]$st.Window.IsVisible) {
                            & $st.WriteLog '[Exit] watchdog: window still visible -> Application.Shutdown()'
                            [System.Windows.Application]::Current.Shutdown()
                        }
                    } catch { }
                    $hard = New-Object System.Windows.Threading.DispatcherTimer
                    $hard.Interval = [TimeSpan]::FromMilliseconds(2500)
                    $hard.Add_Tick({ param($s2, $e2) $s2.Stop(); [Environment]::Exit(0) })
                    $hard.Start()
                })
                $exitWatch.Start()
            } catch { }
            }
        }
    }.GetNewClosure()
    $state.ExitWorkbench = $exitWorkbench

    $state.Controls['BtnAlign'].Add_Click({
        [void](& $applyAlignAndLink $true $null $null)
        if ($null -ne $state.StartPresenceWatch) { & $state.StartPresenceWatch }
    }.GetNewClosure())
    $state.Controls['BtnProxy'].Add_Click({ & $runAsyncProxyCheck }.GetNewClosure())
    $state.Controls['BtnMinRestore'].Add_Click({ & $toggleMinRestore }.GetNewClosure())

    # ── 设置中心（单实例复用）──────────────────────────────
    $onSettingsClosed = {
        param($closedCtx)
        if ($null -ne $state.LinkController) { $state.LinkController.ClearSettingsWindow() }
        $state.SettingsHwnd = [IntPtr]::Zero
        $state.SettingsCtx = $null
    }.GetNewClosure()

    $openSettings = {
        try {
            if ($null -ne $state.SettingsCtx -and -not [bool]$state.SettingsCtx.IsClosed) {
                [void](Show-SettingsWindow -Context $state.SettingsCtx)
                return
            }
            if ($null -ne $state.SettingsCtx) {
                try { Close-SettingsWindow -Context $state.SettingsCtx } catch { }
                $state.SettingsCtx = $null
            }
            $state.SettingsHwnd = [IntPtr]::Zero
            if ($null -ne $state.LinkController) { $state.LinkController.ClearSettingsWindow() }

            $newCtx = New-SettingsWindowContext -State $state -OnClosed $onSettingsClosed
            $state.SettingsCtx = $newCtx
            try { $newCtx.Window.Owner = $win } catch { }
            [void](Show-SettingsWindow -Context $newCtx)
            $settingsHandle = [IntPtr]$newCtx.Hwnd
            if ($settingsHandle -eq [IntPtr]::Zero) {
                try { $settingsHandle = (New-Object System.Windows.Interop.WindowInteropHelper($newCtx.Window)).Handle } catch { }
            }
            $state.SettingsHwnd = $settingsHandle
            if ($settingsHandle -ne [IntPtr]::Zero -and $null -ne $state.LinkController) {
                $state.LinkController.SetSettingsWindow($settingsHandle)
            }
            if ($null -ne $state.LinkController) { $state.LinkController.SuppressDirectExitBriefly(350) }
            & $refreshBarUI
        } catch {
            & $reportUiError '设置中心打开失败' 'SettingsWindowError' $_
        }
    }.GetNewClosure()
    $state.OpenSettings = $openSettings

    $state.Controls['BtnSettings'].Add_Click({ & $openSettings }.GetNewClosure())

    # ── 动态收件箱 Popover（P1：最新优先未读历史、过滤、全部已读、跳转聚焦）──────────
    $inboxPopup = New-Object System.Windows.Controls.Primitives.Popup
    $inboxPopup.PlacementTarget = $state.Controls['BtnInbox']
    $inboxPopup.Placement = [System.Windows.Controls.Primitives.PlacementMode]::Bottom
    $inboxPopup.VerticalOffset = 4
    $inboxPopup.AllowsTransparency = $true
    $inboxPopup.StaysOpen = $false

    $inboxCard = New-Object System.Windows.Controls.Border
    $inboxCard.Width = 360
    $inboxCard.MaxHeight = 420
    $inboxCard.CornerRadius = New-Object System.Windows.CornerRadius(8)
    $inboxCard.BorderThickness = New-Object System.Windows.Thickness(1)
    $inboxCard.Padding = New-Object System.Windows.Thickness(10)
    $inboxCard.Margin = New-Object System.Windows.Thickness(6)
    $inboxCard.Background = [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#1E2334')
    $inboxCard.BorderBrush = [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#2A324D')
    try {
        $drop = New-Object System.Windows.Media.Effects.DropShadowEffect
        $drop.BlurRadius = 14
        $drop.ShadowDepth = 3
        $drop.Direction = 270
        $drop.Opacity = 0.55
        $drop.Color = [System.Windows.Media.Colors]::Black
        $inboxCard.Effect = $drop
    } catch { }

    $inboxDock = New-Object System.Windows.Controls.Grid
    $r0 = New-Object System.Windows.Controls.RowDefinition
    $r0.Height = [System.Windows.GridLength]::Auto
    $r1 = New-Object System.Windows.Controls.RowDefinition
    $r1.Height = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    [void]$inboxDock.RowDefinitions.Add($r0)
    [void]$inboxDock.RowDefinitions.Add($r1)

    $inboxHeader = New-Object System.Windows.Controls.Grid
    $inboxHeader.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
    [System.Windows.Controls.Grid]::SetRow($inboxHeader, 0)
    $hc0 = New-Object System.Windows.Controls.ColumnDefinition
    $hc0.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    $hc1 = New-Object System.Windows.Controls.ColumnDefinition
    $hc1.Width = [System.Windows.GridLength]::Auto
    [void]$inboxHeader.ColumnDefinitions.Add($hc0)
    [void]$inboxHeader.ColumnDefinitions.Add($hc1)

    $inboxTitle = New-Object System.Windows.Controls.TextBlock
    $inboxTitle.Text = '动态收件箱'
    $inboxTitle.FontSize = 13
    $inboxTitle.FontWeight = [System.Windows.FontWeights]::SemiBold
    $inboxTitle.Foreground = [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#E5E7EB')
    $inboxTitle.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [System.Windows.Controls.Grid]::SetColumn($inboxTitle, 0)
    [void]$inboxHeader.Children.Add($inboxTitle)

    $inboxActions = New-Object System.Windows.Controls.StackPanel
    $inboxActions.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    $inboxActions.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [System.Windows.Controls.Grid]::SetColumn($inboxActions, 1)

    $pillSmallStyle = $null
    try { $pillSmallStyle = $win.FindResource('PillBtn') } catch { $pillSmallStyle = $null }

    $btnInboxFilter = New-Object System.Windows.Controls.Button
    $btnInboxFilter.Content = '仅未读'
    if ($null -ne $pillSmallStyle) { $btnInboxFilter.Style = $pillSmallStyle }
    $btnInboxFilter.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)

    $btnInboxMarkAll = New-Object System.Windows.Controls.Button
    $btnInboxMarkAll.Content = '全部已读'
    if ($null -ne $pillSmallStyle) { $btnInboxMarkAll.Style = $pillSmallStyle }
    $btnInboxMarkAll.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)

    $btnInboxClearRead = New-Object System.Windows.Controls.Button
    $btnInboxClearRead.Content = '清空已读'
    if ($null -ne $pillSmallStyle) { $btnInboxClearRead.Style = $pillSmallStyle }

    [void]$inboxActions.Children.Add($btnInboxFilter)
    [void]$inboxActions.Children.Add($btnInboxMarkAll)
    [void]$inboxActions.Children.Add($btnInboxClearRead)
    [void]$inboxHeader.Children.Add($inboxActions)
    [void]$inboxDock.Children.Add($inboxHeader)

    $inboxScroll = New-Object System.Windows.Controls.ScrollViewer
    $inboxScroll.VerticalScrollBarVisibility = [System.Windows.Controls.ScrollBarVisibility]::Auto
    $inboxScroll.MaxHeight = 340
    [System.Windows.Controls.Grid]::SetRow($inboxScroll, 1)

    $inboxListPanel = New-Object System.Windows.Controls.StackPanel
    $inboxScroll.Content = $inboxListPanel
    [void]$inboxDock.Children.Add($inboxScroll)
    $inboxCard.Child = $inboxDock
    $inboxPopup.Child = $inboxCard

    $inboxEmptyText = New-Object System.Windows.Controls.TextBlock
    $inboxEmptyText.Text = '暂无通知（任务完成或等你确认时会汇总到这里）'
    $inboxEmptyText.FontSize = 11.5
    $inboxEmptyText.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $inboxEmptyText.Margin = New-Object System.Windows.Thickness(2, 12, 2, 12)
    $inboxEmptyText.Foreground = [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#9CA3AF')

    $state.InboxPopup = $inboxPopup
    $state.InboxControls = @{
        Border        = $inboxCard
        Title         = $inboxTitle
        EmptyText     = $inboxEmptyText
        ListPanel     = $inboxListPanel
        BtnUnreadOnly = $btnInboxFilter
        BtnMarkAll    = $btnInboxMarkAll
        BtnClearRead  = $btnInboxClearRead
    }
    & $refreshSlotMenuTheme

    $refreshInboxPopup = {
        $listPanel = $state.InboxControls['ListPanel']
        if ($null -eq $listPanel) { return }
        $listPanel.Children.Clear()

        $filterBtn = $state.InboxControls['BtnUnreadOnly']
        if ($null -ne $filterBtn) {
            $accentHexPop = if ($null -ne $state.Theme -and $state.Theme.PSObject.Properties['Accent']) { [string]$state.Theme.Accent } else { '#3B82F6' }
            if ([bool]$state.InboxUnreadOnly) {
                $filterBtn.Background = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $accentHexPop 0.35)
                $filterBtn.BorderBrush = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $accentHexPop)
                $filterBtn.Foreground = [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#FFFFFF')
            } else {
                $filterBtn.Background = [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#1E2333')
                $filterBtn.BorderBrush = [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#374151')
                $filterBtn.Foreground = [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#E5E7EB')
            }
        }

        $itemsPop = if ($null -ne $state.TaskWatcherState) {
            @(Get-TaskWatcherInboxItems -State $state.TaskWatcherState -UnreadOnly:([bool]$state.InboxUnreadOnly))
        } else {
            @()
        }
        if ($itemsPop.Count -eq 0) {
            $emptyCtl = $state.InboxControls['EmptyText']
            $emptyCtl.Text = if ([bool]$state.InboxUnreadOnly) { '暂无未读通知（可取消「仅未读」查看历史）' } else { '暂无通知（任务完成或等你确认时会汇总到这里）' }
            [void]$listPanel.Children.Add($emptyCtl)
            return
        }

        $fgHexRow = if ($null -ne $state.Theme -and $state.Theme.PSObject.Properties['TextPrimary']) { [string]$state.Theme.TextPrimary } else { '#E5E7EB' }
        $secHexRow = if ($null -ne $state.Theme -and $state.Theme.PSObject.Properties['TextSecondary']) { [string]$state.Theme.TextSecondary } else { '#9CA3AF' }
        $cardHexRow = if ($null -ne $state.Theme -and $state.Theme.PSObject.Properties['CardBg']) { [string]$state.Theme.CardBg } else { '#161B28' }
        $bdHexRow = if ($null -ne $state.Theme -and $state.Theme.PSObject.Properties['CardBorder']) { [string]$state.Theme.CardBorder } else { '#2A324D' }

        foreach ($it in $itemsPop) {
            $isUn = [bool]$it.IsUnread
            $isNi = ([string]$it.EventKind -eq 'NeedsInput')
            $rowBorder = New-Object System.Windows.Controls.Border
            $rowBorder.CornerRadius = New-Object System.Windows.CornerRadius(6)
            $rowBorder.Padding = New-Object System.Windows.Thickness(8, 6, 8, 6)
            $rowBorder.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)
            $rowBorder.BorderThickness = New-Object System.Windows.Thickness(1)
            $rowBorder.Cursor = [System.Windows.Input.Cursors]::Hand
            $rowBorder.Opacity = if ($isUn) { 1.0 } else { 0.78 }
            $rowBorder.Background = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $cardHexRow)
            $rowBorder.BorderBrush = if ($isUn -and $isNi) {
                [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#F59E0B')
            } elseif ($isUn) {
                [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#22C55E')
            } else {
                [System.Windows.Media.SolidColorBrush](New-SettingsBrush $bdHexRow)
            }
            $rowBorder.Tag = [PSCustomObject]@{
                State        = $state
                RefreshBarUI = $refreshBarUI
                Id           = [int]$it.Id
                ToolId       = [string]$it.ToolId
                SlotIndex    = [int]$it.SlotIndex
            }

            $rowStack = New-Object System.Windows.Controls.StackPanel
            $topGrid = New-Object System.Windows.Controls.Grid
            $tc0 = New-Object System.Windows.Controls.ColumnDefinition
            $tc0.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
            $tc1 = New-Object System.Windows.Controls.ColumnDefinition
            $tc1.Width = [System.Windows.GridLength]::Auto
            [void]$topGrid.ColumnDefinitions.Add($tc0)
            [void]$topGrid.ColumnDefinitions.Add($tc1)

            $metaPanel = New-Object System.Windows.Controls.StackPanel
            $metaPanel.Orientation = [System.Windows.Controls.Orientation]::Horizontal
            $metaPanel.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            [System.Windows.Controls.Grid]::SetColumn($metaPanel, 0)

            $badgeTxt = New-Object System.Windows.Controls.TextBlock
            $badgeTxt.Text = if ($isNi) { '? 等你确认' } else { '● 已完成' }
            $badgeTxt.FontSize = 11
            $badgeTxt.FontWeight = [System.Windows.FontWeights]::SemiBold
            $badgeTxt.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
            $badgeTxt.Foreground = if ($isNi) {
                [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#FBBF24')
            } else {
                [System.Windows.Media.SolidColorBrush](New-SettingsBrush '#4ADE80')
            }
            [void]$metaPanel.Children.Add($badgeTxt)

            $timeLocal = try { ([datetime]$it.EventUtc).ToLocalTime().ToString('HH:mm:ss') } catch { '' }
            $muteMark = if ([bool]$it.Muted) { ' · 静' } else { '' }
            $durMark = if ([int]$it.DurationSec -gt 0) { " · $([int]$it.DurationSec)s" } else { '' }
            $nameTxt = New-Object System.Windows.Controls.TextBlock
            $nameTxt.Text = "$([string]$it.ToolName)$muteMark$durMark · $timeLocal"
            $nameTxt.FontSize = 11.5
            $nameTxt.FontWeight = if ($isUn) { [System.Windows.FontWeights]::SemiBold } else { [System.Windows.FontWeights]::Normal }
            $nameTxt.Foreground = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $fgHexRow)
            [void]$metaPanel.Children.Add($nameTxt)
            [void]$topGrid.Children.Add($metaPanel)

            $btnToggleRead = New-Object System.Windows.Controls.Button
            $btnToggleRead.Content = if ($isUn) { '标已读' } else { '标未读' }
            if ($null -ne $pillSmallStyle) { $btnToggleRead.Style = $pillSmallStyle }
            $btnToggleRead.Height = 18
            $btnToggleRead.FontSize = 10
            $btnToggleRead.Padding = New-Object System.Windows.Thickness(5, 0, 5, 0)
            $btnToggleRead.Tag = [PSCustomObject]@{
                State        = $state
                RefreshBarUI = $refreshBarUI
                Id           = [int]$it.Id
                NextUnread   = (-not $isUn)
            }
            [System.Windows.Controls.Grid]::SetColumn($btnToggleRead, 1)
            $btnToggleRead.Add_Click({
                param($bs, $be)
                $be.Handled = $true
                $bTag = $bs.Tag
                if ($null -eq $bTag -or $null -eq $bTag.State -or $null -eq $bTag.State.TaskWatcherState) { return }
                $stClick = $bTag.State
                [void](Set-TaskWatcherInboxItemRead -State $stClick.TaskWatcherState -Id ([int]$bTag.Id) -IsUnread ([bool]$bTag.NextUnread))
                if ($null -ne $stClick.SyncUnreadFromWatcher) { & $stClick.SyncUnreadFromWatcher }
                if ($null -ne $bTag.RefreshBarUI) { & $bTag.RefreshBarUI }
                if ($null -ne $stClick.RefreshInboxPopup) { & $stClick.RefreshInboxPopup }
            })
            [void]$topGrid.Children.Add($btnToggleRead)
            [void]$rowStack.Children.Add($topGrid)

            if (-not [string]::IsNullOrWhiteSpace([string]$it.Preview)) {
                $prevTxt = New-Object System.Windows.Controls.TextBlock
                $prevTxt.Text = [string]$it.Preview
                $prevTxt.FontSize = 11
                $prevTxt.Margin = New-Object System.Windows.Thickness(0, 4, 0, 0)
                $prevTxt.TextWrapping = [System.Windows.TextWrapping]::Wrap
                $prevTxt.TextTrimming = [System.Windows.TextTrimming]::CharacterEllipsis
                $prevTxt.MaxHeight = 36
                $prevTxt.Foreground = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $secHexRow)
                [void]$rowStack.Children.Add($prevTxt)
            }

            $rowBorder.Child = $rowStack
            $rowBorder.Add_MouseLeftButtonUp({
                param($rs, $re)
                $re.Handled = $true
                $rTag = $rs.Tag
                if ($null -eq $rTag -or $null -eq $rTag.State) { return }
                $stRow = $rTag.State
                if ($null -ne $stRow.TaskWatcherState) {
                    [void](Set-TaskWatcherInboxItemRead -State $stRow.TaskWatcherState -Id ([int]$rTag.Id) -IsUnread $false)
                }
                if ($null -ne $stRow.SyncUnreadFromWatcher) { & $stRow.SyncUnreadFromWatcher }
                $ordJump = @(Get-ActiveSlotOrder -Config $stRow.Config)
                $jumpIdx = -1
                if (-not [string]::IsNullOrWhiteSpace([string]$rTag.ToolId)) {
                    for ($oi = 0; $oi -lt $ordJump.Count; $oi++) {
                        if ([string]::Equals([string]$ordJump[$oi], [string]$rTag.ToolId, [System.StringComparison]::OrdinalIgnoreCase)) {
                            $jumpIdx = $oi
                            break
                        }
                    }
                }
                if ($jumpIdx -lt 0) { $jumpIdx = [int]$rTag.SlotIndex }
                if ($null -ne $stRow.InboxPopup) { $stRow.InboxPopup.IsOpen = $false }
                if ($null -ne $rTag.RefreshBarUI) { & $rTag.RefreshBarUI }
                if ($jumpIdx -ge 0 -and $jumpIdx -lt $ordJump.Count -and $null -ne $stRow.FocusSlotByIndex) {
                    & $stRow.FocusSlotByIndex $jumpIdx
                }
            })
            [void]$listPanel.Children.Add($rowBorder)
        }
    }.GetNewClosure()
    $state.RefreshInboxPopup = $refreshInboxPopup

    $btnInboxFilter.Add_Click({
        param($s, $e)
        $e.Handled = $true
        $state.InboxUnreadOnly = -not [bool]$state.InboxUnreadOnly
        & $refreshInboxPopup
    }.GetNewClosure())

    $btnInboxMarkAll.Add_Click({
        param($s, $e)
        $e.Handled = $true
        if ($null -ne $state.TaskWatcherState) {
            [void](Mark-AllTaskWatcherInboxRead -State $state.TaskWatcherState)
        }
        if ($null -ne $state.SyncUnreadFromWatcher) { & $state.SyncUnreadFromWatcher }
        & $refreshBarUI
        & $refreshInboxPopup
    }.GetNewClosure())

    $btnInboxClearRead.Add_Click({
        param($s, $e)
        $e.Handled = $true
        if ($null -ne $state.TaskWatcherState) {
            [void](Clear-TaskWatcherInbox -State $state.TaskWatcherState -OnlyRead)
        }
        & $refreshBarUI
        & $refreshInboxPopup
    }.GetNewClosure())

    if ($null -ne $state.Controls['BtnInbox']) {
        $state.Controls['BtnInbox'].Add_Click({
            param($s, $e)
            $e.Handled = $true
            if ($null -eq $state.TaskWatcherState) {
                $ordInit = @(Get-ActiveSlotOrder -Config $state.Config)
                $state.TaskWatcherState = New-TaskWatcherState -ToolIds $ordInit -SilenceSeconds (Get-TaskWatcherStartupSilenceSeconds)
            }
            $nextOpen = -not [bool]$state.InboxPopup.IsOpen
            if ($nextOpen) {
                if ($null -ne $state.RefreshSlotMenuTheme) { & $state.RefreshSlotMenuTheme }
                & $refreshInboxPopup
            }
            $state.InboxPopup.IsOpen = $nextOpen
        }.GetNewClosure())
    }

    $state.Controls['BtnExit'].Add_Click({
        $closeAction = 'ExitAndRestore'
        if ($state.Config.PSObject.Properties['CloseAction'] -and -not [string]::IsNullOrWhiteSpace([string]$state.Config.CloseAction)) {
            $closeAction = [string]$state.Config.CloseAction
        }
        if ($closeAction -eq 'HideToTray') {
            if (-not $state.GroupMinimized) { & $toggleMinRestore }
            & $setStatus '已收起到托盘：点托盘图标或按全局热键可还原' '#93C5FD' '关闭行为已在设置中心设为「收起到托盘」（不退出、不还原窗口）'
            return
        }
        & $exitWorkbench
    }.GetNewClosure())

    # Tray Icon & Menu
    $trayRes = New-MasterTrayIcon -IcoPath $state.IcoPath
    $state.TrayHandle = $trayRes
    $ni = New-Object System.Windows.Forms.NotifyIcon
    $ni.Icon = $trayRes.Icon
    $ni.Text = (Get-WorkbenchDisplayName -Config $state.Config) + ' 总控条'
    $ni.Visible = $true
    $state.NotifyIcon = $ni

    # ── 展示名热刷新：顶栏标题 / 品牌文字 / 托盘悬停 / 底板标题 / 设置窗标题 ──
    $state.ApplyDisplayName = {
        try {
            $dn = Get-WorkbenchDisplayName -Config $state.Config
            if ([string]$state.LastDisplayName -ne $dn) {
                $state.LastDisplayName = $dn
                & $writeWorkbenchLog ("[DisplayName] " + $dn)
            }
            $win.Title = $dn
            if ($null -ne $state.Controls['TxtAppTitle']) { $state.Controls['TxtAppTitle'].Text = $dn }
            if ($null -ne $state.NotifyIcon) {
                # WinForms 托盘文本上限 63 字符，超长会抛 ArgumentOutOfRangeException
                $trayText = ($dn + ' 总控条')
                if ($trayText.Length -gt 63) { $trayText = $trayText.Substring(0, 63) }
                $state.NotifyIcon.Text = $trayText
            }
            if ($null -ne $state.StageBackdrop -and $null -ne $state.StageBackdrop.Window) {
                try { $state.StageBackdrop.Window.Title = ($dn + ' 底板') } catch { }
            }
            if ($null -ne $state.SettingsCtx -and $null -ne $state.SettingsCtx.Window) {
                try { $state.SettingsCtx.Window.Title = ('设置中心 - ' + $dn) } catch { }
            }
            try {
                $relaunch = if (Test-Path -LiteralPath $state.ExePath) { "`"$($state.ExePath)`"" } else { '' }
                $ico = if (Test-Path -LiteralPath $state.IcoPath) { $state.IcoPath } else { '' }
                [void][Workbench.Native.Win32Api]::SetWindowAppUserModelProperties($state.TopBarHwnd, 'Workbench.MasterTopBar', $relaunch, $ico, $dn)
            } catch { }
        } catch { }
    }.GetNewClosure()
    [void](& $state.ApplyDisplayName)

    # ── 睡眠唤醒（仅 Resume）/ 分辨率变化（DisplaySettingsChanged）-> 1800ms 防抖后静默归位 ──
    # 事件回调本身只做一件事：把「原因标签」投递到 UI Dispatcher（EventHandler 线程绝不碰 UI）。
    # 防抖窗口 1800ms 是留给 Windows 的：Resume 之后桌面/显示器/任务栏要 1.5~2s 才给出稳定工作区，
    # 更早归位会拿到旧矩形，之后又得靠巡检纠偏，观感就是"归位慢了半拍"。
    $state.WakeAlignTimer = $null
    $state.SystemEventHandlers = @()
    $state.ScheduleAutoAlign = {
        param([string]$ReasonTag = '')
        try {
            if ($null -eq $state.Config) { return }
            if ([bool]$state.IsExiting) { return }
            if (-not [bool]$state.Config.AutoAlignOnWake) {
                if ($null -ne $state.WriteLog) { & $state.WriteLog ("[SystemEvent] " + $ReasonTag + " -> skipped (AutoAlignOnWake=off)") }
                return
            }
            if ([bool]$state.GroupMinimized) { return }
            if ([Workbench.Native.Win32Api]::IsLeftMouseButtonDown()) { return }
            if ($null -eq $state.WakeAlignTimer) {
                $t = New-Object System.Windows.Threading.DispatcherTimer
                $t.Interval = [TimeSpan]::FromMilliseconds(1800)
                $t.Tag = @{ State = $state; Reason = [string]$ReasonTag }
                $t.Add_Tick({
                    param($s, $e)
                    $s.Stop()
                    $info = $s.Tag
                    if ($null -eq $info) { return }
                    $st = $info.State
                    if ($null -eq $st) { return }
                    $reason = [string]$info.Reason
                    try {
                        if ($null -eq $st.Config -or -not [bool]$st.Config.AutoAlignOnWake) { return }
                        if ([bool]$st.IsExiting -or [bool]$st.GroupMinimized) { return }
                        if ([Workbench.Native.Win32Api]::IsLeftMouseButtonDown()) { return }
                        if ($null -ne $st.WriteLog) { & $st.WriteLog ("[SystemEvent] " + $reason + " -> realign") }
                        # 1) 重算工作区坐标（分辨率 / DPI 缩放 / 任务栏位置都在这里被吸收）
                        $metrics = [Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()
                        $st.Metrics = $metrics
                        $barPx = [int][Math]::Round([double]$st.BarHeightDip * [double]$metrics.Scale)
                        $st.BarHeightPx = $barPx
                        $st.BarRect = Get-MasterTopBarRect -WorkArea $metrics.WorkArea -BarHeight $barPx
                        if ($null -ne $st.Window) {
                            try {
                                $st.Window.Width = [double]$st.BarRect.Width / [double]$metrics.Scale
                                $st.Window.Height = [double]$st.BarHeightDip
                                $st.Window.Left = [double]$st.BarRect.Left / [double]$metrics.Scale
                                $st.Window.Top = [double]$st.BarRect.Top / [double]$metrics.Scale
                            } catch { }
                        }
                        if ($null -ne $st.TopBarHwnd -and [IntPtr]$st.TopBarHwnd -ne [IntPtr]::Zero) {
                            try { [void][Workbench.Native.Win32Api]::MoveWindowExact($st.TopBarHwnd, $st.BarRect.Left, $st.BarRect.Top, $st.BarRect.Right, $st.BarRect.Bottom) } catch { }
                        }
                        # 2) 按新工作区做一次整组归位
                        if ($null -ne $st.ApplyAlignAndLink) { [void](& $st.ApplyAlignAndLink $false $null $metrics.WorkArea) }
                        # 3) 激活短时护航：唤醒后 Electron 窗口常是"假活"，再补一轮在线探测
                        if ($null -ne $st.StartPresenceWatch) { & $st.StartPresenceWatch }
                    } catch { }
                })
                $state.WakeAlignTimer = $t
            }
            $state.WakeAlignTimer.Stop()
            $state.WakeAlignTimer.Start()
            if ($null -ne $state.WriteLog) { & $state.WriteLog ("[SystemEvent] " + $ReasonTag + " scheduled -> realign in 1800ms") }
        } catch { }
    }.GetNewClosure()

    # 退出清理：静态 SystemEvents 订阅必须成对解除，否则事件源会一直攥着本窗口的闭包（内存泄漏 + 退出后回调）
    $state.UnregisterSystemEvents = {
        try {
            if ($null -ne $state.WakeAlignTimer) {
                try { $state.WakeAlignTimer.Stop() } catch { }
                $state.WakeAlignTimer = $null
            }
            # 注意：Hashtable / SynchronizedHashtable 的键不会出现在 .PSObject.Properties 里，
            # 这里必须直接取值（键已在构造时初始化，try/catch 兜住 StrictMode 缺键的极端情况）。
            $registered = $false
            try { $registered = [bool]$state.SystemEventsRegistered } catch { $registered = $false }
            if (-not $registered) { return }
            $handlers = @()
            try { if ($null -ne $state.SystemEventHandlers) { $handlers = @($state.SystemEventHandlers) } } catch { $handlers = @() }
            foreach ($h in $handlers) {
                try {
                    switch ([string]$h.Kind) {
                        'Power'   { [Microsoft.Win32.SystemEvents]::remove_PowerModeChanged($h.Handler) }
                        'Session' { [Microsoft.Win32.SystemEvents]::remove_SessionSwitch($h.Handler) }
                        'Display' { [Microsoft.Win32.SystemEvents]::remove_DisplaySettingsChanged($h.Handler) }
                    }
                } catch { }
            }
            $state.SystemEventHandlers = @()
            $state.SystemEventsRegistered = $false
            if ($null -ne $state.WriteLog) { & $state.WriteLog '[SystemEvent] unsubscribed (PowerModeChanged / SessionSwitch / DisplaySettingsChanged)' }
        } catch { }
    }.GetNewClosure()

    try {
        $uiDispatcher = $win.Dispatcher
        $postToUi = {
            param([string]$tag)
            try {
                $act = [Action[string]]{ param($t2) if ($null -ne $state.ScheduleAutoAlign) { & $state.ScheduleAutoAlign $t2 } }
                [void]$uiDispatcher.BeginInvoke($act, @($tag))
            } catch { }
        }
        # 只认 Resume（睡眠唤醒）；Suspend 不归位，否则刚睡下去就被拉起来对齐
        $onPower = [Microsoft.Win32.PowerModeChangedEventHandler]{
            param($s, $e)
            try { if ($e.Mode -eq [Microsoft.Win32.PowerModes]::Resume) { & $postToUi 'power-resume' } } catch { }
        }
        $onSession = [Microsoft.Win32.SessionSwitchEventHandler]{
            param($s, $e)
            try { if ($e.Reason -eq [Microsoft.Win32.SessionSwitchReason]::SessionUnlock) { & $postToUi 'session-unlock' } } catch { }
        }
        $onDisplay = [System.EventHandler]{
            param($s, $e)
            try { & $postToUi 'display-changed' } catch { }
        }
        [Microsoft.Win32.SystemEvents]::add_PowerModeChanged($onPower)
        [Microsoft.Win32.SystemEvents]::add_SessionSwitch($onSession)
        [Microsoft.Win32.SystemEvents]::add_DisplaySettingsChanged($onDisplay)
        $state.SystemEventHandlers = @(
            @{ Kind = 'Power'; Handler = $onPower },
            @{ Kind = 'Session'; Handler = $onSession },
            @{ Kind = 'Display'; Handler = $onDisplay }
        )
        $state.SystemEventsRegistered = $true
        if ($null -ne $state.WriteLog) { & $state.WriteLog '[SystemEvent] subscribed (PowerModeChanged=Resume / SessionSwitch=Unlock / DisplaySettingsChanged)' }
    } catch {
        if ($null -ne $state.WriteLog) { & $state.WriteLog ("[SystemEvent] subscribe failed: " + $_.Exception.Message) }
    }
    try { $win.Add_Closed({ & $state.UnregisterSystemEvents }.GetNewClosure()) } catch { }

    $ctx = New-Object System.Windows.Forms.ContextMenuStrip
    $miToggle = $ctx.Items.Add('同收同放（最小化/还原）')
    $miAlign  = $ctx.Items.Add('一键启动缺失并归位')
    $miMode   = $ctx.Items.Add('切换布局')
    $miLink   = New-Object System.Windows.Forms.ToolStripMenuItem('Z 轴联动置顶')
    $miLink.CheckOnClick = $true
    $miLink.Checked = [bool]$state.Config.LinkGroupEnabled
    [void]$ctx.Items.Add($miLink)
    $state.Controls['MenuLink'] = $miLink
    $miProxy  = $ctx.Items.Add('检测 ProxyGate')
    [void]$ctx.Items.Add('-')
    $miExit   = $ctx.Items.Add('退出总控条（保留 AI 软件）')

    $miToggle.Add_Click({ & $toggleMinRestore }.GetNewClosure())
    $miAlign.Add_Click({
        if ($state.GroupMinimized) { & $toggleMinRestore }
        else { [void](& $applyAlignAndLink $true $null $null) }
    }.GetNewClosure())
    $miMode.Add_Click({ & $cycleMode }.GetNewClosure())
    $miLink.Add_Click({
        $next = [bool]$miLink.Checked
        $state.Config.LinkGroupEnabled = $next
        $state.Config = Save-WorkbenchConfig -Config $state.Config -Path $state.ConfigPath
        $state.LinkController.SetEnabled($next)
        & $refreshBarUI
    }.GetNewClosure())
    $miProxy.Add_Click({ & $runAsyncProxyCheck }.GetNewClosure())
    $miExit.Add_Click({ & $exitWorkbench -KeepApps }.GetNewClosure())

    $ni.ContextMenuStrip = $ctx
    $ni.Add_MouseClick({
        param($s, $e)
        if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
            & $toggleMinRestore
        }
    }.GetNewClosure())

    $win.Add_SourceInitialized({
        $helper = New-Object System.Windows.Interop.WindowInteropHelper($win)
        $source = [System.Windows.Interop.HwndSource]::FromHwnd($helper.Handle)
        $state.HwndSource = $source
        $state.TopBarHwnd = $helper.Handle

        $relaunchCmd = if (Test-Path -LiteralPath $state.ExePath) { "`"$($state.ExePath)`"" } else { '' }
        $icoRef = if (Test-Path -LiteralPath $state.IcoPath) { $state.IcoPath } else { '' }
        [Workbench.Native.Win32Api]::SetWindowAppUserModelProperties($state.TopBarHwnd, 'Workbench.MasterTopBar', $relaunchCmd, $icoRef, (Get-WorkbenchDisplayName -Config $state.Config))
        if (-not [string]::IsNullOrWhiteSpace($icoRef)) {
            [void][Workbench.Native.Win32Api]::SetWindowIconsFromFile($state.TopBarHwnd, $icoRef)
        }

        # Enforce exact physical pixel placement for the TopBar via DWM compensation
        [void][Workbench.Native.Win32Api]::MoveWindowExact($state.TopBarHwnd, $state.BarRect.Left, $state.BarRect.Top, $state.BarRect.Right, $state.BarRect.Bottom)

        $candidates = @($state.Config.Hotkey, 'Ctrl+Alt+Space', 'Ctrl+Alt+Shift+Space', 'Ctrl+Alt+Q') | Select-Object -Unique
        foreach ($cand in $candidates) {
            $parsed = Parse-MasterHotkeyString -HotkeyStr $cand
            if ($null -eq $parsed) { continue }
            if ([Workbench.Native.Win32Api]::RegisterHotKey($helper.Handle, $state.HotkeyId, $parsed.Modifiers, $parsed.VirtualKey)) {
                $state.ActiveHotkey = $cand
                break
            }
        }

        $altCand = if ($state.Config.PSObject.Properties['AltTabToggleHotkey'] -and -not [string]::IsNullOrWhiteSpace([string]$state.Config.AltTabToggleHotkey)) { [string]$state.Config.AltTabToggleHotkey } else { 'Alt+Oem3' }
        $parsedAlt = Parse-MasterHotkeyString -HotkeyStr $altCand
        if ($null -ne $parsedAlt) {
            if ([Workbench.Native.Win32Api]::RegisterHotKey($helper.Handle, $state.AltTabHotkeyId, $parsedAlt.Modifiers, $parsedAlt.VirtualKey)) {
                $state.ActiveAltTabHotkey = $altCand
            }
        }

        $zoomConf = if ($state.Config.PSObject.Properties['ZoomHotkey'] -and -not [string]::IsNullOrWhiteSpace([string]$state.Config.ZoomHotkey)) { [string]$state.Config.ZoomHotkey } else { 'Alt+Q' }
        $zoomCands = @($zoomConf, 'Alt+Q', 'Alt+X', 'Ctrl+Alt+Z') | Select-Object -Unique
        foreach ($zc in $zoomCands) {
            $pz = Parse-MasterHotkeyString -HotkeyStr $zc
            if ($null -eq $pz) { continue }
            if ([Workbench.Native.Win32Api]::RegisterHotKey($helper.Handle, $state.ZoomHotkeyId, $pz.Modifiers, $pz.VirtualKey)) {
                $state.ActiveZoomHotkey = $zc
                break
            }
        }

        $cfgSlots = if ($state.Config.PSObject.Properties['SlotHotkeys'] -and $null -ne $state.Config.SlotHotkeys) { @($state.Config.SlotHotkeys) } else { @('Alt+1', 'Alt+2', 'Alt+3', 'Alt+4') }
        $slotIds = @(if ($null -ne $state.SlotHotkeyIds) { $state.SlotHotkeyIds })
        $slotLimit = $slotIds.Count
        for ($si = 0; $si -lt $slotLimit; $si++) {
            $n = $si + 1
            $sPrimary = if ($si -lt $cfgSlots.Count -and -not [string]::IsNullOrWhiteSpace([string]$cfgSlots[$si])) { [string]$cfgSlots[$si] } else { "Alt+$n" }
            $sCands = @($sPrimary, "Alt+$n", "Ctrl+Alt+$n") | Select-Object -Unique
            $regKey = ''
            foreach ($sc in $sCands) {
                $psKey = Parse-MasterHotkeyString -HotkeyStr $sc
                if ($null -eq $psKey) { continue }
                if ([Workbench.Native.Win32Api]::RegisterHotKey($helper.Handle, [int]$slotIds[$si], $psKey.Modifiers, $psKey.VirtualKey)) {
                    if ($null -ne $state.ActiveSlotHotkeys -and $si -lt @($state.ActiveSlotHotkeys).Count) {
                        $state.ActiveSlotHotkeys[$si] = $sc
                    }
                    $regKey = $sc
                    break
                } else {
                    & $writeWorkbenchLog "[HotkeyReg] slot=$si id=$($slotIds[$si]) cand=$sc FAILED"
                }
            }
            & $writeWorkbenchLog "[HotkeyReg] slot=$si id=$($slotIds[$si]) registered='$(if ([string]::IsNullOrWhiteSpace($regKey)) { 'NONE' } else { $regKey })'"
        }

        # ── Alt+Shift+1~4：聚焦并粘贴（config 可关 / 可改键；被占用只温和降级记日志）──
        $pasteRegs = @(Get-SlotPasteRegistrations -Config $state.Config)
        $pasteIds = @(if ($null -ne $state.PasteHotkeyIds) { $state.PasteHotkeyIds })
        $pasteLimit = $pasteIds.Count
        for ($pi = 0; $pi -lt $pasteLimit; $pi++) {
            $pReg = if ($pi -lt $pasteRegs.Count) { $pasteRegs[$pi] } else { $null }
            if ($null -eq $pReg -or -not [bool]$pReg.Enabled) {
                & $writeWorkbenchLog "[HotkeyReg] paste slot=$pi id=$($pasteIds[$pi]) registered='NONE' (disabled by config)"
                continue
            }
            $pKey = [string]$pReg.Hotkey
            $pParsed = Parse-MasterHotkeyString -HotkeyStr $pKey
            if ($null -eq $pParsed) {
                & $writeWorkbenchLog "[HotkeyReg] paste slot=$pi id=$($pasteIds[$pi]) cand=$pKey FAILED (unparsable)"
                continue
            }
            if ([Workbench.Native.Win32Api]::RegisterHotKey($helper.Handle, [int]$pasteIds[$pi], $pParsed.Modifiers, $pParsed.VirtualKey)) {
                $state.ActiveSlotPasteHotkeys[$pi] = $pKey
                & $writeWorkbenchLog "[HotkeyReg] paste slot=$pi id=$($pasteIds[$pi]) registered='$pKey'"
            } else {
                & $writeWorkbenchLog "[HotkeyReg] paste slot=$pi id=$($pasteIds[$pi]) cand=$pKey FAILED (conflict, degraded)"
            }
        }

        $hkParts = New-Object System.Collections.Generic.List[string]
        if (-not [string]::IsNullOrWhiteSpace($state.ActiveZoomHotkey)) { $hkParts.Add("全屏:$($state.ActiveZoomHotkey)") }
        $rawSlotKeys = @(if ($null -ne $state.ActiveSlotHotkeys) { $state.ActiveSlotHotkeys })
        $slotSummary = @($rawSlotKeys | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($slotSummary.Count -gt 0) { $hkParts.Add("聚焦:$($slotSummary -join '/')") }
        $rawPasteKeys = @(if ($null -ne $state.ActiveSlotPasteHotkeys) { $state.ActiveSlotPasteHotkeys })
        $pasteSummary = @($rawPasteKeys | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($pasteSummary.Count -gt 0) { $hkParts.Add("粘贴:$($pasteSummary -join '/')") }
        if (-not [string]::IsNullOrWhiteSpace($state.ActiveHotkey)) { $hkParts.Add("收放:$($state.ActiveHotkey)") }
        if (-not [string]::IsNullOrWhiteSpace($state.ActiveAltTabHotkey)) { $hkParts.Add("切出:$($state.ActiveAltTabHotkey)") }
        $state.HotkeySummary = ($hkParts -join ' | ')
        & $writeWorkbenchLog "[HotkeyReg] summary=$($state.HotkeySummary)"
        if (-not [string]::IsNullOrWhiteSpace($state.HotkeySummary)) {
            $state.Controls['BtnAlign'].ToolTip = "补齐缺失 AI 并零重叠归位`n快捷键: $($state.HotkeySummary)"
        }

        # Bind immediate locals so inner GetNewClosure() never loses outer closure variables on WM_HOTKEY
        $hookState = $state
        $hookToggleMin = $toggleMinRestore
        $hookZoom = $toggleSlotZoom
        $hookFocusSlot = $focusSlotByIndex
        $hookPasteSlot = $pasteIntoSlot
        $hookWriteLog = $writeWorkbenchLog
        $hook = [System.Windows.Interop.HwndSourceHook]{
            param([IntPtr]$hwnd, [int]$msg, [IntPtr]$wParam, [IntPtr]$lParam, [ref]$handled)
            if ($msg -eq 0x0312 -and $null -ne $hookState) {
                try {
                    $id = $wParam.ToInt32()
                    if ($id -eq $hookState.HotkeyId) {
                        $handled.Value = $true
                        if ($null -ne $hookState.LinkController) { $hookState.LinkController.SuppressDirectExitBriefly(350) }
                        if ($null -ne $hookToggleMin) { & $hookToggleMin }
                    } elseif ($id -eq $hookState.AltTabHotkeyId) {
                        $handled.Value = $true
                        if ($null -ne $hookState.LinkController) {
                            $hookState.LinkController.SuppressDirectExitBriefly(350)
                            [void]$hookState.LinkController.SwitchBetweenWorkspaceAndExternal()
                        }
                    } elseif ($id -eq $hookState.ZoomHotkeyId) {
                        $handled.Value = $true
                        if ($null -ne $hookZoom) { & $hookZoom -1 }
                    } elseif ($null -ne $hookPasteSlot -and (@(if ($null -ne $hookState.PasteHotkeyIds) { $hookState.PasteHotkeyIds }) -contains $id)) {
                        # Alt+Shift+1~4：聚焦并粘贴（只粘贴不回车）
                        $handled.Value = $true
                        $pasteIdx = [array]::IndexOf([int[]]@(if ($null -ne $hookState.PasteHotkeyIds) { $hookState.PasteHotkeyIds }), [int]$id)
                        if ($pasteIdx -ge 0) {
                            if ($null -ne $hookWriteLog) { & $hookWriteLog "[WM_HOTKEY] id=$id paste-slot=$pasteIdx" }
                            & $hookPasteSlot $pasteIdx
                        }
                    } else {
                        $regSlotIds = @(if ($null -ne $hookState.SlotHotkeyIds) { $hookState.SlotHotkeyIds })
                        for ($si = 0; $si -lt $regSlotIds.Count; $si++) {
                            if ([int]$regSlotIds[$si] -eq $id) {
                                $handled.Value = $true
                                if ($null -ne $hookWriteLog) { & $hookWriteLog "[WM_HOTKEY] id=$id slot=$si" }
                                if ($null -ne $hookFocusSlot) { & $hookFocusSlot $si }
                                break
                            }
                        }
                    }
                } catch {
                    if ($null -ne $hookState.ReportUiError) {
                        & $hookState.ReportUiError '热键异常' 'HotkeyDispatchError' $_
                    }
                }
            }
            return [IntPtr]::Zero
        }.GetNewClosure()
        $state.WndProcHook = $hook
        [void]$source.AddHook($hook)
        & $refreshBarUI
    }.GetNewClosure())

    # WakeEvent timer (250ms) so double-clicking shortcut restores & aligns group cleanly
    $wakeTimer = New-Object System.Windows.Threading.DispatcherTimer
    $wakeTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $state.WakeTimer = $wakeTimer
    $wakeTimer.Tag = $state
    $wakeTimer.Add_Tick({
        param($sender, $e)
        $st = $sender.Tag
        if ($null -eq $st) { return }
        if ($null -ne $st.WakeEvent -and $st.WakeEvent.WaitOne(0)) {
            $st.LinkController.SuppressDirectExitBriefly(350)
            if ($st.GroupMinimized) {
                & $st.ToggleMinRestore
            } else {
                if ($null -ne $st.BackdropWindow -and [bool]$st.Config.BackdropEnabled) {
                    $st.BackdropWindow.Show()
                    if ($null -ne $st.ZOrderFix) { & $st.ZOrderFix 'backdrop-show' }
                }
                $st.Window.Show()
                $st.Window.Activate() | Out-Null
                [void](& $st.ApplyAlignAndLink $false $null $null)
            }
        }
    })
    $wakeTimer.Start()

    # Lightweight 2.5s window liveness timer (O(1) IsWindow per slot)
    $healthTimer = New-Object System.Windows.Threading.DispatcherTimer
    $healthTimer.Interval = [TimeSpan]::FromMilliseconds(2500)
    $state.HealthTimer = $healthTimer
    $healthTimer.Tag = $state
    $healthTimer.Add_Tick({
        param($sender, $e)
        $st = $sender.Tag
        if ($null -eq $st -or $st.IsExiting) { return }
        # 任务完成提醒巡检：独立 try/catch 隔离，异常只写 [TaskWatcher] 日志，绝不阻断后续认领/隐藏/状态刷新
        if ($null -ne $st.TaskWatcherTick) {
            try {
                & $st.TaskWatcherTick
            } catch {
                try {
                    $twErr = if ($null -ne $_.Exception) { [string]$_.Exception.Message } else { [string]$_ }
                    if ($null -ne $st.WriteLog) { & $st.WriteLog ("[TaskWatcher] tick exception: " + $twErr) }
                } catch { }
            }
        }
        # 兜底把最小化的 WS_EX_TOOLWINDOW 受管/替补窗移出屏幕，消除桌面底边药丸残影（含整组收起、手点最小化与 Win+D）；
        # 开启单窗 Alt+Tab 时同步守卫已托管窗口的任务栏隐藏（防止 Electron/Chromium/MSIX 还原后重新在任务栏冒头）
        try {
            if ($null -ne $st.Config -and [bool]$st.Config.SingleAltTabMode -and $null -ne $st.AltTabManager) {
                $st.AltTabManager.EnsureTrackedHiddenFromTaskbar([IntPtr]$st.TopBarHwnd)
            }
            $parkSeen = New-Object 'System.Collections.Generic.HashSet[Int64]'
            foreach ($rawH in (@($st.ModeHiddenHwnds) + @($st.ManagedHwnds) + @($st.LastKnownSlotHwnds))) {
                $ph = ConvertTo-SafeWindowHandle -Value $rawH
                if ($ph -eq [IntPtr]::Zero) { continue }
                if (-not $parkSeen.Add([int64]$ph)) { continue }
                if ([Workbench.Native.Win32Api]::IsIconic($ph)) {
                    [void][Workbench.Native.Win32Api]::ParkMinimizedToolWindowOffscreen($ph)
                }
            }
        } catch { }
        if (-not $st.HasAlignedOnce -or $st.IsRestartingCompact -or $st.GroupMinimized) { return }
        # 护航期到期 -> 自动恢复 2500ms 常规巡检
        if ([long]$st.StartupSettleUntilTicks -gt 0 -and -not (Test-StartupSettleActive -State $st)) {
            [void](Stop-StartupSettle -State $st -Log $st.WriteLog -Reason 'expired')
        }
        # 启动看门狗：单槽补拉若因异常卡住，30s 后强制复位，否则会永久阻塞离线认领
        if ($st.IsLaunchingSlot) {
            $startedTicks = [long]$st.LaunchStartedTicks
            if ($startedTicks -gt 0 -and ([DateTime]::UtcNow.Ticks - $startedTicks) -gt 300000000) {
                $st.IsLaunchingSlot = $false
                $st.LaunchStartedTicks = [long]0
                if ($null -ne $st.StageBackdrop -and [int]$st.StageBackdrop.CallingSlot -ge 0) {
                    $st.StageBackdrop.CallingSlot = -1
                    $st.StageBackdrop.CallingMessage = ''
                    Update-StageBackdropLayout -StageCtx $st.StageBackdrop
                }
                if ($null -ne $st.WriteLog) { & $st.WriteLog '[LaunchWatchdog] IsLaunchingSlot 卡住超过 30s，已强制复位' }
            }
            if ($st.IsLaunchingSlot) { return }
        }
        try {
            $nowTicks = [DateTime]::UtcNow.Ticks
            $lmbDown = $false
            try { $lmbDown = [Workbench.Native.Win32Api]::IsLeftMouseButtonDown() } catch { $lmbDown = $false }
            $winsSnapshot = @()
            try { $winsSnapshot = @([Workbench.Native.Win32Api]::EnumVisibleWindows()) } catch { $winsSnapshot = @() }

            # 后台黑框（dsh-market-index 等）随巡检静默隐藏：只隐藏窗口，不动进程，同 hwnd 只记一次日志
            if ($null -ne $st.HideNoiseWindows) {
                try { & $st.HideNoiseWindows $winsSnapshot } catch { }
            }

            # ── 启动护航期：迟到窗口立即认领（可见槽位对齐精确矩形 / 隐藏槽位立即最小化），绝不浮在桌面 ──
            if ($null -ne $st.StartupSettlePass) {
                try { [void](& $st.StartupSettlePass $winsSnapshot) } catch { }
            }
            # 护航期全就位 -> 提前结束（不等 25s 上限）
            if (Test-StartupSettleActive -State $st) {
                $settleCheck = $null
                try {
                    $settleCheck = Test-StartupSettleSettled -Config $st.Config -SlotOffline @($st.SlotOffline) -SlotHwnds @($st.SlotHwnds) -ModeHiddenHwnds @($st.ModeHiddenHwnds) -BackdropHwnd ([IntPtr]$st.BackdropHwnd)
                } catch { $settleCheck = $null }
                if ($null -ne $settleCheck -and [bool]$settleCheck.Settled) {
                    [void](Stop-StartupSettle -State $st -Log $st.WriteLog -Reason 'all-slots-ready')
                    # 全员到齐终态收口：只修偏差 >8px / 被底板遮挡 / 仍最大化的槽位，零偏差静默跳过
                    try {
                        $waT = $null
                        try { $waT = ([Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()).WorkArea } catch { $waT = $null }
                        if ($null -ne $waT) {
                            $orderT = @(Get-ActiveSlotOrder -Config $st.Config)
                            $itemsT = @()
                            for ($ti = 0; $ti -lt [Math]::Min(@($st.SlotHwnds).Count, $orderT.Count); $ti++) {
                                if (Test-SlotModeHidden -Mode ([string]$st.Config.Mode) -SlotIndex $ti) { continue }
                                $th = [IntPtr]$st.SlotHwnds[$ti]
                                if ($th -eq [IntPtr]::Zero) { continue }
                                $infoT = $null
                                foreach ($wn in $winsSnapshot) { if ($null -ne $wn -and [IntPtr]$wn.Hwnd -eq $th) { $infoT = $wn; break } }
                                if ($null -eq $infoT -or [bool]$infoT.IsMinimized) { continue }
                                $tgtT = Get-SlotTargetRect -Config $st.Config -WorkArea $waT -SlotIndex $ti -TopBarHeight $st.BarHeightPx -ZoomedSlot ([int]$st.ZoomedSlot)
                                $rectT = if ($null -ne $infoT.DwmFrameRect) { $infoT.DwmFrameRect } else { $infoT.WindowRect }
                                $devT = Get-SlotRectDeviationPx -Actual $rectT -Target $tgtT
                                $occlT = $false
                                $bdT = [IntPtr]$st.BackdropHwnd
                                if ($bdT -ne [IntPtr]::Zero) { try { $occlT = -not [bool][Workbench.Native.Win32Api]::IsWindowAbove($th, $bdT) } catch { $occlT = $false } }
                                $itemsT += [PSCustomObject]@{ Index = $ti; DeviationPx = $devT; Occluded = $occlT; IsMaximized = [bool]$infoT.IsMaximized }
                            }
                            $fixT = @(Get-SettleTerminalFixPlan -Items $itemsT -TolerancePx 8)
                            if ($fixT.Count -gt 0) {
                                $mArrT = [IntPtr[]]@($st.ManagedHwnds)
                                foreach ($ti in $fixT) {
                                    $fh = [IntPtr]$st.SlotHwnds[[int]$ti]
                                    if ($fh -eq [IntPtr]::Zero) { continue }
                                    try { [void](Invoke-SlotWindowPresent -Config $st.Config -SlotIndex ([int]$ti) -Hwnd $fh -TopBarHeight $st.BarHeightPx -ZoomedSlot ([int]$st.ZoomedSlot) -TopBarHwnd $st.TopBarHwnd -BackdropHwnd $st.BackdropHwnd -ManagedHwnds $mArrT -LogPath $st.LogPath) } catch { }
                                    $st.SlotClaimedAtTicks[[int]$ti] = [DateTime]::UtcNow.Ticks
                                }
                                & $st.WriteLog ("[AutoAlignTerminal] checked={0} fixed={1} slots={2}" -f @($itemsT).Count, $fixT.Count, ($fixT -join ','))
                            }
                        }
                    } catch { }
                    # 收尾二次校验：护航结束 400ms 后再核一次分层（只修不刷屏）
                    try {
                        $zTimer = New-Object System.Windows.Threading.DispatcherTimer
                        $zTimer.Interval = [TimeSpan]::FromMilliseconds(400)
                        $zTimer.Tag = $st
                        $zTimer.Add_Tick({
                            param($sender, $e)
                            $sender.Stop()
                            $s2 = $sender.Tag
                            if ($null -eq $s2 -or [bool]$s2.IsExiting -or [bool]$s2.GroupMinimized) { return }
                            try { if ($null -ne $s2.ZOrderFix) { & $s2.ZOrderFix 'post-settle' } } catch { }
                        })
                        $zTimer.Start()
                    } catch { }
                }
            }

            # ── 常规巡检 Z-order 自动纠偏：可见槽位落在底板下面 -> 一次性收口（节流 8s，只记一行）──
            try {
                $bdNow = [IntPtr]$st.BackdropHwnd
                if ($bdNow -ne [IntPtr]::Zero -and ($nowTicks - [long]$st.HealthZOrderTicks) -gt 80000000) {
                    $orderZ = @(Get-ActiveSlotOrder -Config $st.Config)
                    $zLimit = [Math]::Min(@($st.SlotHwnds).Count, $orderZ.Count)
                    $needZ = @()
                    for ($zi = 0; $zi -lt $zLimit; $zi++) {
                        if (Test-SlotModeHidden -Mode ([string]$st.Config.Mode) -SlotIndex $zi) { continue }
                        $zh = [IntPtr]$st.SlotHwnds[$zi]
                        if ($zh -eq [IntPtr]::Zero) { continue }
                        $zVisible = $false
                        try { $zVisible = [bool][Workbench.Native.Win32Api]::IsWindowVisibleAndUncloaked($zh) } catch { $zVisible = $false }
                        if (-not $zVisible) { continue }
                        $zIconic = $false
                        try { $zIconic = [bool][Workbench.Native.Win32Api]::IsIconic($zh) } catch { $zIconic = $false }
                        if ($zIconic) { continue }
                        $zAbove = $true
                        try { $zAbove = [bool][Workbench.Native.Win32Api]::IsWindowAbove($zh, $bdNow) } catch { $zAbove = $true }
                        if (-not $zAbove) { $needZ += $zi }
                    }
                    if ($needZ.Count -gt 0) {
                        $st.HealthZOrderTicks = $nowTicks
                        try { if ($null -ne $st.ZOrderFix) { & $st.ZOrderFix 'health' } } catch { }
                        $stillBad = 0
                        foreach ($zi in $needZ) {
                            $zh = [IntPtr]$st.SlotHwnds[$zi]
                            if ($zh -eq [IntPtr]::Zero) { continue }
                            $zAbove2 = $true
                            try { $zAbove2 = [bool][Workbench.Native.Win32Api]::IsWindowAbove($zh, $bdNow) } catch { $zAbove2 = $true }
                            if (-not $zAbove2) { $stillBad++ }
                        }
                        & $st.WriteLog ("[Health] zorder-restored needed={0} still-bad={1} slots=[{2}]" -f $needZ.Count, $stillBad, ($needZ -join ','))
                    }
                }
            } catch { }

            # ── 新认领窗口抗回弹复核：+800ms / +2000ms 两个检查点（≤3s），绝不在用户按左键时出手 ──
            try {
                $claimArr = @($st.SlotClaimedAtTicks)
                if ($claimArr.Count -ge 4) {
                    $waBounce = $null
                    $orderB = @(Get-ActiveSlotOrder -Config $st.Config)
                    for ($bi = 0; $bi -lt [Math]::Min($claimArr.Count, $orderB.Count); $bi++) {
                        $cb = [long]$claimArr[$bi]
                        if ($cb -le 0) { continue }
                        $ageMs = [int](([DateTime]::UtcNow.Ticks - $cb) / 10000)
                        if ($ageMs -gt 3000) { $st.SlotClaimedAtTicks[$bi] = [long]0; continue }
                        if (Test-SlotModeHidden -Mode ([string]$st.Config.Mode) -SlotIndex $bi) { continue }
                        $bh = [IntPtr]$st.SlotHwnds[$bi]
                        if ($bh -eq [IntPtr]::Zero) { continue }
                        $infoB = $null
                        foreach ($wn in $winsSnapshot) { if ($null -ne $wn -and [IntPtr]$wn.Hwnd -eq $bh) { $infoB = $wn; break } }
                        if ($null -eq $infoB) { continue }
                        if ([bool]$infoB.IsMinimized) { continue }
                        if ($null -eq $waBounce) { try { $waBounce = ([Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()).WorkArea } catch { $waBounce = $null } }
                        if ($null -eq $waBounce) { continue }
                        $tgtB = Get-SlotTargetRect -Config $st.Config -WorkArea $waBounce -SlotIndex $bi -TopBarHeight $st.BarHeightPx -ZoomedSlot ([int]$st.ZoomedSlot)
                        # 用 DWM 帧矩形比对：WindowRect 含 Win10 隐形边框（本机 1.75 缩放下每条边虚高 7px），
                        # 直接比会把「已对齐」误判成 8~11px 偏移，产生假修正/刷屏。
                        $rectB = if ($null -ne $infoB.DwmFrameRect) { $infoB.DwmFrameRect } else { $infoB.WindowRect }
                        $devB = Get-SlotRectDeviationPx -Actual $rectB -Target $tgtB
                        $decB = Get-AutoAlignBounceDecision -ClaimAgeMs $ageMs -DeviationPx $devB -IsMaximized ([bool]$infoB.IsMaximized) -LmbDown $lmbDown -WindowMs 3000 -TolerancePx 8
                        if ([string]$decB.Action -ne 'Realign') { continue }
                        $markKey = [string]$bi + ":" + [string]$decB.CheckpointMs
                        if ($null -eq $st.SlotBounceMarks) { $st.SlotBounceMarks = @{} }
                        if ($st.SlotBounceMarks.ContainsKey($markKey)) { continue }
                        $st.SlotBounceMarks[$markKey] = $true
                        $tidB = if ($bi -lt $orderB.Count) { [string]$orderB[$bi] } else { '' }
                        try {
                            $mArrB = [IntPtr[]]@($st.ManagedHwnds)
                            [void](Invoke-SlotWindowPresent -Config $st.Config -SlotIndex $bi -Hwnd $bh -TopBarHeight $st.BarHeightPx -ZoomedSlot ([int]$st.ZoomedSlot) -TopBarHwnd $st.TopBarHwnd -BackdropHwnd $st.BackdropHwnd -ManagedHwnds $mArrB -LogPath $st.LogPath)
                        } catch { }
                        & $st.WriteLog ("[AutoAlignBounceFix] slot={0} tool={1} checkpoint={2}ms dev={3}px zoomed={4}" -f $bi, $tidB, [int]$decB.CheckpointMs, $devB, [bool]$infoB.IsMaximized)
                    }
                }
            } catch { }

            # ── 外部启动器状态巡检：超时收口（禁止无限重试）+ 后台非阻塞 MCP 增强连接校验 ──
            try {
                $orderExtMon = @(Get-ActiveSlotOrder -Config $st.Config)
                $nowUtcMon = [DateTime]::UtcNow
                for ($emi = 0; $emi -lt $orderExtMon.Count; $emi++) {
                    $tidMon = [string]$orderExtMon[$emi]
                    if (-not $st.Config.Tools.PSObject.Properties[$tidMon]) { continue }
                    $toolMon = $st.Config.Tools.$tidMon
                    if (-not (Test-ToolUsesExternalLauncher -Tool $toolMon)) { continue }
                    $slotOffMon = ($emi -lt @($st.SlotOffline).Count -and [bool]$st.SlotOffline[$emi])
                    $slotHMon = if ($emi -lt @($st.SlotHwnds).Count) { ConvertTo-SafeWindowHandle -Value $st.SlotHwnds[$emi] } else { [IntPtr]::Zero }
                    $slotOnlineMon = (-not $slotOffMon -and $slotHMon -ne [IntPtr]::Zero)
                    $trMon = if ($st.ExternalLaunchStates.ContainsKey($tidMon)) { $st.ExternalLaunchStates[$tidMon] } else { $null }
                    $reqEnhMon = if ($toolMon.PSObject.Properties['RequireEnhancedMode']) { [bool]$toolMon.RequireEnhancedMode } else { $true }

                    # 1) 在途超时判定：超过 LauncherTimeoutMs（读槽位配置，默认 45s）立即转入终态并停止自动重试
                    if ($null -ne $trMon -and [bool]$trMon['InFlight'] -and $null -ne $trMon['DeadlineUtc'] -and $nowUtcMon -ge [datetime]$trMon['DeadlineUtc']) {
                        # 主窗口是否真的还在：只认实时句柄，绝不拿「槽位在线」这类旧状态冒充「主窗口已出现」
                        $winAliveMon = $false
                        if ($slotHMon -ne [IntPtr]::Zero) {
                            try { $winAliveMon = [Workbench.Native.Win32Api]::IsWindowHealthyPresent($slotHMon) } catch { $winAliveMon = $false }
                        }
                        $repMon = Resolve-ExternalTimeoutReport -HasWindow $winAliveMon -WasConnected ([bool]$trMon['WasConnected'])
                        $trMon['InFlight'] = $false
                        $trMon['TimedOut'] = $true
                        $trMon['StatusCode'] = [string]$repMon.StatusCode
                        $trMon['StatusLabel'] = [string]$repMon.StatusLabel
                        $trMon['NeedsUserChoice'] = $true
                        $trMon['Reason'] = [string]$repMon.Reason
                        $st.ExternalLaunchStates[$tidMon] = $trMon
                        $elMsMon = if ($null -ne $trMon['StartedUtc']) { [int](($nowUtcMon - [datetime]$trMon['StartedUtc']).TotalMilliseconds) } else { 0 }
                        [void](Write-ExternalLauncherLog -Log $st.WriteLog -ToolId $tidMon -LaunchMode 'ExternalLauncher' -LauncherPath ([string]$trMon['LauncherPath']) -ManagerRunning (@(Get-ProcessByExactName -Name (Get-ToolLauncherProcessName -Tool $toolMon)).Count -gt 0) -TargetWindowExists $winAliveMon -ElapsedMs $elMsMon -AutoRelaunch 'stopped-timeout' -CodexConnected $trMon['EnhancedConnected'] -Status ([string]$trMon['StatusCode']) -Reason ([string]$trMon['Reason']))
                        & $st.SetStatus ("$($toolMon.DisplayName)：$([string]$trMon['StatusLabel'])") '#F87171' ([string]$trMon['Reason'])
                        & $st.RefreshBarUI
                        continue
                    }

                    # 2) 窗口在线但尚未确认增强连接 -> 节流触发后台只读 MCP 校验（绝不阻塞 UI 线程）
                    if ($slotOnlineMon -and $reqEnhMon) {
                        if ($null -ne $st.StartExternalEnhancedProbe -and (Test-ExternalProbeDue -Track $trMon -NowUtc $nowUtcMon)) {
                            & $st.StartExternalEnhancedProbe $tidMon
                        }
                    } elseif (-not $slotOnlineMon -and $null -ne $trMon -and $trMon['EnhancedConnected'] -eq $true -and -not [bool]$trMon['InFlight']) {
                        # 原增强窗口关闭后重置为未启动态，便于下次重新拉起
                        $st.ExternalLaunchStates.Remove($tidMon)
                        & $st.RefreshBarUI
                    }
                }
            } catch { }

            # ── 护航期漏拉起兜底：进程缺失 -> 补拉｜进程活着但无窗 -> 唤醒/重启（每槽每次启动最多 1 次）──
            if (Test-StartupSettleActive -State $st) {
                try {
                    $orderA = @(Get-ActiveSlotOrder -Config $st.Config)
                    $ageA = [int](([DateTime]::UtcNow.Ticks - [long]$st.BootTicks) / 10000)
                    $kickNeed = [Math]::Max(4, $orderA.Count)
                    if ($null -eq $st.SlotAutoKickDone -or @($st.SlotAutoKickDone).Count -lt $kickNeed) {
                        $newKick = @()
                        for ($ki0 = 0; $ki0 -lt $kickNeed; $ki0++) { $newKick += $false }
                        $st.SlotAutoKickDone = $newKick
                    }
                    for ($ai = 0; $ai -lt [Math]::Min(@($st.SlotOffline).Count, $orderA.Count); $ai++) {
                        if ([bool]$st.SlotAutoKickDone[$ai]) { continue }
                        if (-not [bool]$st.SlotOffline[$ai]) { continue }
                        $tidA = [string]$orderA[$ai]
                        $toolA = $null
                        if ($st.Config.Tools.PSObject.Properties[$tidA]) { $toolA = $st.Config.Tools.$tidA }
                        if ($null -eq $toolA) { continue }
                        $isExtA = Test-ToolUsesExternalLauncher -Tool $toolA
                        $procNameA = (Get-ToolTargetProcessName -Tool $toolA).Trim()
                        # WebApp 槽位按「专属隔离实例」判活：日常 Edge / Gemini 的 msedge 常驻不算本槽位在跑。
                        # gemini 保持既有共享浏览器保护语义（其窗口匹配自带隔离判定），不在此列。
                        $isWebA = $false
                        $isoRunA = $false
                        if ($tidA -ne 'gemini') {
                            $isWebA = [bool](Test-SlotIsWebApp -Tool $toolA -ToolId $tidA)
                            if ($isWebA) { $isoRunA = [bool](Test-SlotIsolatedInstanceRunning -Config $st.Config -ToolId $tidA) }
                        }
                        $existsA = $false
                        if ($isWebA) {
                            $existsA = $isoRunA
                        } elseif (-not [string]::IsNullOrWhiteSpace($procNameA)) {
                            try { $existsA = (@(Get-ProcessByExactName -Name $procNameA).Count -gt 0) } catch { $existsA = $false }
                        }
                        $gateA = $false
                        if ($tidA -eq 'antigravity') { try { $gateA = [bool](Test-ProxyGateInFlight -Config $st.Config) } catch { $gateA = $false } }
                        $allowGhostA = $false
                        if ($toolA.PSObject.Properties['AllowGhostProcessCleanup']) { $allowGhostA = [bool]$toolA.AllowGhostProcessCleanup }

                        $launchModeA = if ($isExtA) { 'ExternalLauncher' } else { 'Native' }
                        $extInFlightA = $false
                        $extTimedOutA = $false
                        $extMgrRunA = $false
                        if ($isExtA) {
                            $extStA = if ($st.ExternalLaunchStates.ContainsKey($tidA)) { $st.ExternalLaunchStates[$tidA] } else { $null }
                            $extInFlightA = Test-ExternalLauncherInFlight -LaunchState $extStA
                            if ($null -ne $extStA -and $extStA.ContainsKey('TimedOut')) { $extTimedOutA = [bool]$extStA['TimedOut'] }
                            $lpNameA = Get-ToolLauncherProcessName -Tool $toolA
                            if (-not [string]::IsNullOrWhiteSpace($lpNameA)) {
                                try { $extMgrRunA = (@(Get-ProcessByExactName -Name $lpNameA).Count -gt 0) } catch { $extMgrRunA = $false }
                            }
                        }

                        $decA = Get-StartupRelaunchDecision -ToolId $tidA -SlotIndex $ai -SlotOffline $true -ProcessExists $existsA -BootAgeMs $ageA -ProxyGateInFlight $gateA -AlreadyHandled $false -AllowGhostProcessCleanup $allowGhostA -Mode ([string]$st.Config.Mode) -IsWebApp $isWebA -IsolatedInstanceRunning $isoRunA -LaunchMode $launchModeA -ExternalLaunchInFlight $extInFlightA -ExternalLaunchTimedOut $extTimedOutA -ExternalLauncherRunning $extMgrRunA
                        if ([string]$decA.Action -eq 'None') { continue }
                        $st.SlotAutoKickDone[$ai] = $true
                        $stepA = $null
                        if ($isExtA) {
                            $stepA = New-ToolLaunchStep -Config $st.Config -ToolId $tidA -ExternalLaunchStates $st.ExternalLaunchStates
                            if ($null -ne $stepA -and ([string]$stepA.Action -eq 'LaunchViaExternalLauncher' -or [string]$stepA.Action -eq 'ActivateExistingManager')) {
                                $tmoKA = Get-ToolLauncherTimeoutMs -ToolConfig $toolA
                                $st.ExternalLaunchStates[$tidA] = New-ExternalLauncherTrackState -ToolId $tidA -LauncherPath ([string]$stepA.LauncherPath) -TimeoutMs $tmoKA -InFlight $true -ManagerExisted ([bool]$stepA.ManagerRunning) -StatusCode ([string]$stepA.StatusCode) -Reason ([string]$stepA.Reason) -Action ([string]$stepA.Action) -NeedsUserChoice ([bool]$stepA.NeedsUserChoice) -NeedsManualStart ([bool]$stepA.NeedsManualStartFromManager)
                                [void](Write-ExternalLauncherLog -Log $st.WriteLog -ToolId $tidA -LaunchMode 'ExternalLauncher' -LauncherPath ([string]$stepA.LauncherPath) -ManagerRunning ([bool]$stepA.ManagerRunning) -TargetWindowExists $false -AutoRelaunch ([string]$decA.Action) -Status ([string]$stepA.StatusCode) -Reason ([string]$stepA.Reason))
                            }
                        } elseif ($tidA -eq 'antigravity' -and $toolA.PSObject.Properties['UseProxyGate'] -and [bool]$toolA.UseProxyGate) {
                            try { $planA = @(Get-LaunchPlan -Config $st.Config -Windows @() -RunningProcessNames @() -ProxyGateInFlight $gateA); $stepA = @($planA | Where-Object { [string]$_.ToolId -eq $tidA })[0] } catch { $stepA = $null }
                        }
                        if ($null -eq $stepA -and -not $isExtA) { $stepA = New-ToolLaunchStep -Config $st.Config -ToolId $tidA }
                        if ([bool]$decA.KillFirst -and -not $isExtA) {
                            try { [void](Stop-SlotApp -Config $st.Config -SlotIndex $ai -ToolId $tidA -State $st -CloseWaitMs 300 -LogPath $st.LogPath -ActionTag 'startup-kick') } catch { }
                        }
                        if ($null -ne $stepA) { try { Start-PlannedProcess -PlanStep $stepA -LogPath $st.LogPath } catch { } }
                        & $st.WriteLog ("[StartupAutoRelaunch] slot={0} tool={1} reason={2} action={3} killFirst={4} age={5}ms" -f $ai, $tidA, [string]$decA.Reason, [string]$decA.Action, [bool]$decA.KillFirst, $ageA)
                    }
                } catch { }
            }

            # ── 第一趟：在线 -> 离线 失活判定（不认领），并给刚失活的槽位打 2.5s 冷却 ──
            $inactive = $null
            try {
                $inactive = Resolve-SlotHealth -Config $st.Config -Windows $winsSnapshot -SlotOffline @($st.SlotOffline) -SlotHwnds @($st.SlotHwnds) -ZoomedSlot ([int]$st.ZoomedSlot)
            } catch { $inactive = $null }

            if ($null -ne $inactive -and [bool]$inactive.Updated) {
                $offNew = @($inactive.Offline)
                $hwNew = @($inactive.Hwnds)
                for ($si = 0; $si -lt @($st.SlotOffline).Count; $si++) {
                    $wasOffline = [bool]$st.SlotOffline[$si]
                    $nowOffline = if ($si -lt $offNew.Count) { [bool]$offNew[$si] } else { $wasOffline }
                    if (-not $wasOffline -and $nowOffline) {
                        $oldH = [IntPtr]$st.SlotHwnds[$si]
                        if ($oldH -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($oldH)) {
                            $st.LastKnownSlotHwnds[$si] = $oldH
                        }
                        $st.SlotClaimCooldownTicks[$si] = $nowTicks + 25000000
                        if ($st.ZoomedSlot -eq $si) { $st.ZoomedSlot = -1 }
                    }
                    $st.SlotOffline[$si] = $nowOffline
                    if ($si -lt $hwNew.Count) { $st.SlotHwnds[$si] = [IntPtr]$hwNew[$si] }
                }
                & $st.RefreshBarUI
                if ($null -ne $st.StageBackdrop) { Update-StageBackdropLayout -StageCtx $st.StageBackdrop }
                $orderN = @(Get-ActiveSlotOrder -Config $st.Config)
                $targetN = Get-ModeCapacity -Mode ([string]$st.Config.Mode)
                $onlineN = 0
                $offNames = @()
                for ($oi = 0; $oi -lt [Math]::Min($targetN, $orderN.Count); $oi++) {
                    if ([bool]$st.SlotOffline[$oi]) { $offNames += $st.Config.Tools.($orderN[$oi]).DisplayName } else { $onlineN++ }
                }
                $shortN = Get-ModeDisplayLabel -Mode ([string]$st.Config.Mode)
                if ($offNames.Count -gt 0) {
                    & $st.SetStatus "$onlineN/$targetN [$shortN] 离线:$($offNames -join '、')" '#FBBF24'
                } else {
                    & $st.SetStatus "$onlineN/$targetN [$shortN]" '#34D399'
                }
                return
            }

            # ── 第二趟：离线槽位自动认领迟到新窗口（按住左键时不抢窗；冷却期内不认领）──
            if ($lmbDown) { return }
            $hasOffline = $false
            foreach ($o in @($st.SlotOffline)) { if ([bool]$o) { $hasOffline = $true; break } }
            if (-not $hasOffline) { return }

            $blockedSlots = @()
            $coolArr = @(if ($null -ne $st.SlotClaimCooldownTicks) { $st.SlotClaimCooldownTicks } else { @() })
            for ($ci = 0; $ci -lt $coolArr.Count; $ci++) {
                if ($nowTicks -lt [long]$coolArr[$ci]) { $blockedSlots += $ci }
            }

            # 节流心跳：离线槽位存在时每 5s 记一次，便于现场判断巡检是否在跑/被什么挡住
            if ($null -ne $st.WriteLog) {
                $nowHb = [DateTime]::UtcNow.Ticks
                if (($nowHb - [long]$st.HealthLogTicks) -gt 50000000) {
                    $st.HealthLogTicks = $nowHb
                    $pendingHb = 0
                    foreach ($o in @($st.SlotOffline)) { if ([bool]$o) { $pendingHb++ } }
                    & $st.WriteLog ("[Health] pending={0} blocked=[{1}] launching={2} lmb={3}" -f $pendingHb, (@($blockedSlots) -join ','), $st.IsLaunchingSlot, $lmbDown)
                }
            }

            $claim = $null
            try {
                $claim = Resolve-SlotHealth -Config $st.Config -Windows $winsSnapshot -SlotOffline @($st.SlotOffline) -SlotHwnds @($st.SlotHwnds) -ZoomedSlot ([int]$st.ZoomedSlot) -AllowClaim -ClaimBlockedSlots $blockedSlots
            } catch { $claim = $null }
            if ($null -eq $claim -or -not [bool]$claim.Updated) { return }

            $offC = @($claim.Offline)
            $hwC = @($claim.Hwnds)
            $claimedSlots = @($claim.ClaimedSlots)
            $slotCountC = @($st.SlotOffline).Count
            for ($si = 0; $si -lt $slotCountC; $si++) {
                if ($si -lt $offC.Count) { $st.SlotOffline[$si] = [bool]$offC[$si] }
                if ($si -lt $hwC.Count) { $st.SlotHwnds[$si] = [IntPtr]$hwC[$si] }
                if ($si -lt $hwC.Count -and [IntPtr]$hwC[$si] -ne [IntPtr]::Zero -and $si -lt @($st.LastKnownSlotHwnds).Count) { $st.LastKnownSlotHwnds[$si] = [IntPtr]$hwC[$si] }
            }
            if ($null -eq $st.SlotClaimedAtTicks -or @($st.SlotClaimedAtTicks).Count -lt $slotCountC) {
                $newClaimsC = @()
                for ($zci2 = 0; $zci2 -lt $slotCountC; $zci2++) { $newClaimsC += [long]0 }
                $st.SlotClaimedAtTicks = $newClaimsC
            }
            foreach ($ci in @($claimedSlots)) {
                $cIdx = [int]$ci
                if ($cIdx -lt 0 -or $cIdx -ge $slotCountC) { continue }
                $st.SlotClaimedAtTicks[$cIdx] = $nowTicks
                if ($null -ne $st.SlotBounceMarks) {
                    foreach ($cpk in @(800, 2000)) {
                        $mk = [string]$cIdx + ":" + [string]$cpk
                        if ($st.SlotBounceMarks.ContainsKey($mk)) { $st.SlotBounceMarks.Remove($mk) }
                    }
                }
            }

            if ($null -ne $st.StageBackdrop -and $claimedSlots.Count -gt 0) {
                foreach ($ci in $claimedSlots) {
                    if ([int]$st.StageBackdrop.CallingSlot -eq [int]$ci) {
                        $st.StageBackdrop.CallingSlot = -1
                        $st.StageBackdrop.CallingMessage = ''
                    }
                }
            }

            & $st.RefreshBarUI
            if ($null -ne $st.StageBackdrop) { Update-StageBackdropLayout -StageCtx $st.StageBackdrop }
            if ($null -ne $st.WriteLog -and $claimedSlots.Count -gt 0) {
                & $st.WriteLog ("[Claim] slots=" + ((@($claimedSlots)) -join ','))
            }

            # 认领后立即归位（含呼吸缝 / DWM 圆角 / 当前拖动锁定策略 / 底板 Z 轴）
            if ($claimedSlots.Count -ge 3) {
                [void](& $st.ApplyAlignAndLink $false $null $null)
            } else {
                $mArr = [IntPtr[]]@($st.ManagedHwnds)
                foreach ($ci in $claimedSlots) {
                    $idx = [int]$ci
                    if ($idx -lt 0 -or $idx -ge @($st.SlotHwnds).Count) { continue }
                    $sh = [IntPtr]$st.SlotHwnds[$idx]
                    if ($sh -eq [IntPtr]::Zero) { continue }
                    if ([int]$st.ZoomedSlot -ge 0 -and [int]$st.ZoomedSlot -ne $idx) { continue }
                    try {
                        # 通用链路：静默复原 -> 精确对齐 -> 置于底板之上（组内必须包含本窗口）-> 清任务栏闪烁
                        $present = Invoke-SlotWindowPresent -Config $st.Config -SlotIndex $idx -Hwnd $sh -TopBarHeight $st.BarHeightPx -ZoomedSlot ([int]$st.ZoomedSlot) -TopBarHwnd $st.TopBarHwnd -BackdropHwnd $st.BackdropHwnd -ManagedHwnds $mArr -LogPath $st.LogPath
                        if ($null -ne $present) {
                            & $st.WriteLog ("[Claim] presented slot={0} restored={1} aligned={2} aboveBackdrop={3}" -f $idx, [bool]$present.Restored, [bool]$present.Aligned, [bool]$present.AboveBackdrop)
                        }
                    } catch { }
                    if ($null -ne $st.RepairSlotIfOversize) {
                        $tidFix2 = [string](@(Get-ActiveSlotOrder -Config $st.Config))[$idx]
                        & $st.RepairSlotIfOversize $idx $tidFix2
                    }
                }
                try {
                    $aliveHwnds = @($st.SlotHwnds | Where-Object { $_ -ne [IntPtr]::Zero })
                    if ($aliveHwnds.Count -gt 0) {
                        $st.ManagedHwnds = $aliveHwnds
                        if ($st.TopBarHwnd -ne [IntPtr]::Zero -and $st.LinkController.IsHookActive) {
                            $st.LinkController.UpdateManagedWindows($st.TopBarHwnd, [IntPtr[]]$aliveHwnds, $st.BackdropHwnd)
                        }
                        if ([bool]$st.Config.SingleAltTabMode -and $null -ne $st.ApplyAltTabStyles) {
                            $claimStyleHwnds = @($aliveHwnds) + @($st.ModeHiddenHwnds | Where-Object { $_ -ne [IntPtr]::Zero })
                            & $st.ApplyAltTabStyles $true ([IntPtr[]]$claimStyleHwnds)
                        }
                    }
                } catch { }
            }
            & $st.ApplyWindowStyle

            $orderNow = @(Get-ActiveSlotOrder -Config $st.Config)
            $targetCountNow = Get-ModeCapacity -Mode ([string]$st.Config.Mode)
            $onlineNow = 0
            $offlineNames = @()
            for ($oi = 0; $oi -lt [Math]::Min($targetCountNow, $orderNow.Count); $oi++) {
                if ([bool]$st.SlotOffline[$oi]) { $offlineNames += $st.Config.Tools.($orderNow[$oi]).DisplayName } else { $onlineNow++ }
            }
            $shortModeNow = Get-ModeDisplayLabel -Mode ([string]$st.Config.Mode)
            if ($offlineNames.Count -gt 0) {
                & $st.SetStatus "$onlineNow/$targetCountNow [$shortModeNow] 离线:$($offlineNames -join '、')" '#FBBF24'
            } else {
                & $st.SetStatus "$onlineNow/$targetCountNow [$shortModeNow]" '#34D399'
            }
        } catch { }
    })
    $healthTimer.Start()

    if (-not $SkipInitialAlign -and $cfg.PSObject.Properties['AutoLaunchOnStart'] -and [bool]$cfg.AutoLaunchOnStart) {
        $autoLaunchTimer = New-Object System.Windows.Threading.DispatcherTimer
        $autoLaunchTimer.Interval = [TimeSpan]::FromMilliseconds(60)
        $state.AutoLaunchTimer = $autoLaunchTimer
        $autoLaunchTimer.Tag = $state
        $autoLaunchTimer.Add_Tick({
            param($sender, $e)
            $sender.Stop()
            $st = $sender.Tag
            if ($null -eq $st -or $st.IsExiting) { return }
            $activeCheckCount = Get-ModeCapacity -Mode ([string]$st.Config.Mode)
            $hasMissing = $false
            for ($si = 0; $si -lt $activeCheckCount; $si++) {
                if ([bool]$st.SlotOffline[$si]) { $hasMissing = $true; break }
            }
            if ($hasMissing -or -not $st.HasAlignedOnce) {
                # 非阻塞预启动：只发起进程，绝不在 UI 线程里等待窗口（旧实现最多卡 8s，导致启动瞬间整体卡死/窗口乱跳）
                try {
                    $bootWins = @([Workbench.Native.Win32Api]::EnumVisibleWindows())
                    $bootProcs = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
                    # 已有 ProxyGate 在跑（网络探测中/正在拉起 Antigravity）-> 视为启动中，绝不再发第二次
                    $pgInFlight = $false
                    try { $pgInFlight = [bool](Test-ProxyGateInFlight -Config $st.Config) } catch { $pgInFlight = $false }
                    $bootPlan = @(Get-LaunchPlan -Config $st.Config -Windows $bootWins -RunningProcessNames $bootProcs -ProxyGateInFlight $pgInFlight -ExternalLaunchStates $st.ExternalLaunchStates)
                    # 记录无需直接拉起但需向用户反馈的外部启动器状态（情况 D / E / 增强校验）
                    $bootTrayWakeIds = @()
                    foreach ($stExtBoot in @($bootPlan | Where-Object { $_.Action -in @('ExternalLauncherFailed', 'NativeConflict', 'VerifyEnhanced') })) {
                        $tidEB = [string]$stExtBoot.ToolId
                        $isBootTrayCandidate = ($stExtBoot.Action -eq 'VerifyEnhanced' -and [bool]$stExtBoot.ManagerRunning -and [bool]$stExtBoot.TargetProcessRunning -and -not [bool]$stExtBoot.TargetWindowExists)
                        if ($isBootTrayCandidate) { $bootTrayWakeIds += $tidEB }
                        $st.ExternalLaunchStates[$tidEB] = New-ExternalLauncherTrackState `
                            -ToolId $tidEB `
                            -LauncherPath ([string]$stExtBoot.LauncherPath) `
                            -InFlight ($stExtBoot.Action -eq 'VerifyEnhanced' -and -not $isBootTrayCandidate) `
                            -ManagerExisted ([bool]$stExtBoot.ManagerRunning) `
                            -TargetExisted ([bool]$stExtBoot.TargetWindowExists) `
                            -EnhancedConnected $stExtBoot.CodexConnected `
                            -StatusCode ([string]$stExtBoot.StatusCode) `
                            -Reason ([string]$stExtBoot.Reason) `
                            -Action ([string]$stExtBoot.Action) `
                            -NeedsUserChoice ([bool]$stExtBoot.NeedsUserChoice) `
                            -IsTargetBusy ([bool]$stExtBoot.IsTargetBusy)
                        [void](Write-ExternalLauncherLog -Log $st.WriteLog -ToolId $tidEB -LaunchMode 'ExternalLauncher' -LauncherPath ([string]$stExtBoot.LauncherPath) -ManagerRunning ([bool]$stExtBoot.ManagerRunning) -TargetWindowExists ([bool]$stExtBoot.TargetWindowExists) -CodexConnected $stExtBoot.CodexConnected -Status ([string]$stExtBoot.StatusCode) -Reason ([string]$stExtBoot.Reason))
                    }
                    # 冷启动编排：最重的 DSH 第一个发命令（Electron 初始化 20s+ 与其它三个完全重叠），
                    # 全部 fire-and-forget：只 Start-PlannedProcess，绝不 Wait-ToolWindowsReady / 不串行等待窗口。
                    $launchIds = @($bootPlan | Where-Object { $_.Action -in @('Launch', 'LaunchViaProxyGate', 'LaunchViaExternalLauncher', 'ActivateExistingManager') } | ForEach-Object { [string]$_.ToolId })
                    $priority = @(Get-LaunchPriorityOrder -ToolIds $launchIds)
                    if ($priority.Count -gt 0 -and $null -ne $st.WriteLog) { & $st.WriteLog ("[LaunchOrder] " + ($priority -join ' > ')) }
                    foreach ($tidNow in $priority) {
                        $step = @($bootPlan | Where-Object { [string]$_.ToolId -eq $tidNow })[0]
                        if ($null -eq $step) { continue }
                        $actBoot = [string]$step.Action
                        # 空 FilePath（例如 WebApp 走 Url、或配置被手工改空）不能抛异常，否则后面所有槽位都不再自启
                        if ([string]::IsNullOrWhiteSpace([string]$step.FilePath)) { continue }
                        if (($actBoot -eq 'Launch' -or $actBoot -eq 'LaunchViaExternalLauncher') -and -not (Test-Path -LiteralPath $step.FilePath)) { continue }
                        try {
                            Start-PlannedProcess -PlanStep $step -LogPath $st.LogPath
                            $st.LaunchIssuedTicks[$tidNow] = [DateTime]::UtcNow
                            if ($actBoot -eq 'LaunchViaExternalLauncher' -or $actBoot -eq 'ActivateExistingManager') {
                                $tmoBoot = Get-ToolLauncherTimeoutMs -ToolConfig $(if ($st.Config.Tools.PSObject.Properties[$tidNow]) { $st.Config.Tools.$tidNow } else { $null })
                                $st.ExternalLaunchStates[$tidNow] = New-ExternalLauncherTrackState `
                                    -ToolId $tidNow `
                                    -LauncherPath ([string]$step.LauncherPath) `
                                    -TimeoutMs $tmoBoot `
                                    -InFlight $true `
                                    -ManagerExisted ([bool]$step.ManagerRunning) `
                                    -TargetExisted ([bool]$step.TargetWindowExists) `
                                    -StatusCode ([string]$step.StatusCode) `
                                    -Reason ([string]$step.Reason) `
                                    -Action $actBoot `
                                    -NeedsUserChoice ([bool]$step.NeedsUserChoice) `
                                    -NeedsManualStart ([bool]$step.NeedsManualStartFromManager)
                                [void](Write-ExternalLauncherLog -Log $st.WriteLog -ToolId $tidNow -LaunchMode 'ExternalLauncher' -LauncherPath ([string]$step.LauncherPath) -ManagerRunning ([bool]$step.ManagerRunning) -TargetWindowExists ([bool]$step.TargetWindowExists) -AutoRelaunch 'suppressed' -Status ([string]$step.StatusCode) -Reason ([string]$step.Reason))
                            }
                            if ($null -ne $st.WriteLog) { & $st.WriteLog ("[Launch] tool={0} action={1} gateInFlight={2}" -f $tidNow, $actBoot, $pgInFlight) }
                        } catch { }
                    }
                    if ($bootTrayWakeIds.Count -gt 0 -and $null -ne $st.LaunchSingleSlotWithOptions -and -not $st.IsLaunchingSlot) {
                        $bootOrderNow = @(Get-ActiveSlotOrder -Config $st.Config)
                        foreach ($tidWake in $bootTrayWakeIds) {
                            $idxWake = [array]::IndexOf([string[]]$bootOrderNow, [string]$tidWake)
                            if ($idxWake -ge 0) {
                                & $st.LaunchSingleSlotWithOptions $idxWake $false
                                break
                            }
                        }
                    }
                } catch { }
                [void](& $st.ApplyAlignAndLink $false $null $null)
                if ($null -ne $st.StartPresenceWatch) { & $st.StartPresenceWatch }
            }
        })
        $autoLaunchTimer.Start()
    }

    if ($AutoCloseAfterMs -gt 0) {
        $autoTimer = New-Object System.Windows.Threading.DispatcherTimer
        $autoTimer.Interval = [TimeSpan]::FromMilliseconds($AutoCloseAfterMs)
        $state.AutoCloseTimer = $autoTimer
        $autoTimer.Tag = $state
        $autoTimer.Add_Tick({
            param($sender, $e)
            $sender.Stop()
            $st = $sender.Tag
            if ($null -ne $st) {
                $st.IsExiting = $true
                $st.Window.Close()
            }
        })
        $autoTimer.Start()
    }

    $win.Add_Closing({
        param($s, $e)
        $st = $s.Tag
        if ($null -eq $st) { return }
        if (-not $st.IsExiting) {
            $e.Cancel = $true
            & $st.ToggleMinRestore
            return
        }
        try {
            if ($st.ModeHiddenHwnds.Count -gt 0) {
                [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]$st.ModeHiddenHwnds)
                $st.ModeHiddenHwnds = @()
            }
        } catch { }
        try {
            if ($null -ne $st.InboxPopup) { $st.InboxPopup.IsOpen = $false }
        } catch { }
        try {
            if ($null -ne $st.SettingsCtx) { Close-SettingsWindow -Context $st.SettingsCtx }
        } catch { }
        $st.SettingsCtx = $null
        $st.SettingsHwnd = [IntPtr]::Zero
        try { if ($null -ne $st.LinkController) { $st.LinkController.ClearSettingsWindow() } } catch { }
        try {
            # 退出：DWM 边框色恢复默认，圆角恢复系统默认（0）
            $cleanupHwnds = @(if ($null -ne $st.ManagedHwnds) { $st.ManagedHwnds } else { @() })
            $cleanupHwnds += @(if ($null -ne $st.SlotHwnds) { $st.SlotHwnds } else { @() })
            foreach ($ch in $cleanupHwnds) {
                if ($ch -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow([IntPtr]$ch)) {
                    [void][Workbench.Native.Win32Api]::SetWindowBorderColor([IntPtr]$ch, [Workbench.Native.Win32Api]::DwmColorDefault)
                    [void][Workbench.Native.Win32Api]::SetWindowCornerPreference([IntPtr]$ch, 0)
                }
            }
        } catch { }
        try { [void]$st.AltTabManager.RestoreAllStyles() } catch { }
        try {
            if (Test-Path -LiteralPath $st.BackupPath) {
                Remove-Item -LiteralPath $st.BackupPath -Force -ErrorAction SilentlyContinue
            }
        } catch { }
        try { $st.LinkController.Dispose() } catch { }
        try {
            if ($null -ne $st.BackdropWindow) {
                $st.BackdropWindow.Close()
                $st.BackdropWindow = $null
            }
        } catch { }
        $st.BackdropHwnd = [IntPtr]::Zero
        # 退出清理：静态 SystemEvents 订阅必须在这里（以及 ExitWorkbench / Closed 三处）解除，防内存泄漏与退出后回调
        try { if ($null -ne $st.UnregisterSystemEvents) { & $st.UnregisterSystemEvents } } catch { }
        try { if ($null -ne $st.AutoCloseTimer) { $st.AutoCloseTimer.Stop() } } catch { }
        try { if ($null -ne $st.PasteTimer) { $st.PasteTimer.Stop() } } catch { }
        try { if ($null -ne $st.AutoLaunchTimer) { $st.AutoLaunchTimer.Stop() } } catch { }
        try { if ($null -ne $st.HealthTimer) { $st.HealthTimer.Stop() } } catch { }
        try { if ($null -ne $st.SettleTimer) { $st.SettleTimer.Stop() } } catch { }
        try { if ($null -ne $st.WakeTimer) { $st.WakeTimer.Stop() } } catch { }
        try { if ($null -ne $st.ProxyTimer) { $st.ProxyTimer.Stop() } } catch { }
        try { if ($null -ne $st.ProxyPs) { $st.ProxyPs.Dispose() } } catch { }
        try { if ($null -ne $st.CompactTimer) { $st.CompactTimer.Stop() } } catch { }
        try { if ($null -ne $st.CompactPs) { $st.CompactPs.Dispose() } } catch { }
        try { if ($null -ne $st.SlotLaunchTimer) { $st.SlotLaunchTimer.Stop() } } catch { }
        try { if ($null -ne $st.SlotLaunchPs) { $st.SlotLaunchPs.Dispose() } } catch { }
        # 这些计时器在 add_Closing 里也必须停：退出看门狗强制收口时不会再走一遍正常退出路径
        try { if ($null -ne $st.PresenceTimer) { $st.PresenceTimer.Stop() } } catch { }
        try { if ($null -ne $st.ScaleRepairTimer) { $st.ScaleRepairTimer.Stop() } } catch { }
        try { if ($null -ne $st.SlotActionTimer) { $st.SlotActionTimer.Stop() } } catch { }
        try { if ($null -ne $st.ExternalProbeTimer) { $st.ExternalProbeTimer.Stop() } } catch { }
        try { if ($null -ne $st.ExitWatchTimer) { $st.ExitWatchTimer.Stop() } } catch { }
        # 直接在这里解除拖动/改尺寸锁定并恢复系统菜单：不能只依赖 Start-MasterTopBarApp 的 finally
        try {
            $lockHwnds = @()
            $lockHwnds += @(if ($null -ne $st.ManagedHwnds) { $st.ManagedHwnds } else { @() })
            $lockHwnds += @(if ($null -ne $st.SlotHwnds) { $st.SlotHwnds } else { @() })
            foreach ($chLk in $lockHwnds) {
                if ($chLk -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow([IntPtr]$chLk)) {
                    [void][Workbench.Native.Win32Api]::SetWindowMoveResizeLocked([IntPtr]$chLk, $false)
                }
            }
        } catch { }
        # 退出时把窗口过程钩子摘掉：不摘会持有闭包，Dispose 后仍可能收到消息
        try { if ($null -ne $st.HwndSource -and $null -ne $st.WndProcHook) { $st.HwndSource.RemoveHook($st.WndProcHook) } } catch { }
        # 顶栏图标句柄释放（HICON 不回收会随重启次数累积）
        try { if ($null -ne $st.TopBarHwnd -and $st.TopBarHwnd -ne [IntPtr]::Zero) { [Workbench.Native.Win32Api]::ReleaseWindowIcons($st.TopBarHwnd) } } catch { }
        # 后台 Runspace 一律异步中止：Stop() 会同步等待，退出路径上不允许再卡
        foreach ($psField in @('ScaleRepairPs', 'SlotActionPs')) {
            try {
                $psObj = $st[$psField]
                if ($null -ne $psObj) { try { [void]$psObj.BeginStop($null, $null) } catch { }; try { [Workbench.Native.Win32Api]::DisposeOnThreadPool($psObj) } catch { } }
            } catch { }
        }
        # 在途 webhook 后台任务同样收口
        try {
            if ($null -ne $st.TaskWatcherState -and $null -ne $st.TaskWatcherState.PendingWebhook) {
                foreach ($job in @($st.TaskWatcherState.PendingWebhook)) {
                    if ($null -eq $job) { continue }
                    try { [void]$job.PowerShell.BeginStop($null, $null) } catch { }
                    try { [Workbench.Native.Win32Api]::DisposeOnThreadPool($job.PowerShell) } catch { }
                }
                $st.TaskWatcherState.PendingWebhook = @()
            }
        } catch { }
        # 托盘图标右键菜单是 GDI 资源，退出必须显式 Dispose
        try { if ($null -ne $st.NotifyIcon -and $null -ne $st.NotifyIcon.ContextMenuStrip) { $st.NotifyIcon.ContextMenuStrip.Dispose() } } catch { }
        try {
            if ($null -ne $st.ExternalProbePs) {
                try { [void]$st.ExternalProbePs.BeginStop($null, $null) } catch { }
                try { [Workbench.Native.Win32Api]::DisposeOnThreadPool($st.ExternalProbePs) } catch { }
            }
        } catch { }
        try { if ($null -ne $st.WakeEvent) { $st.WakeEvent.Dispose() } } catch { }
        try {
            if ($null -ne $st.HwndSource) {
                [void][Workbench.Native.Win32Api]::UnregisterHotKey($st.HwndSource.Handle, $st.HotkeyId)
                [void][Workbench.Native.Win32Api]::UnregisterHotKey($st.HwndSource.Handle, $st.AltTabHotkeyId)
                [void][Workbench.Native.Win32Api]::UnregisterHotKey($st.HwndSource.Handle, $st.ZoomHotkeyId)
                foreach ($sid in $st.SlotHotkeyIds) {
                    [void][Workbench.Native.Win32Api]::UnregisterHotKey($st.HwndSource.Handle, [int]$sid)
                }
                # Alt+Shift+1~4 粘贴热键同样成对解除
                $pasteIdsExit = @(if ($null -ne $st.PasteHotkeyIds) { $st.PasteHotkeyIds })
                foreach ($phId in $pasteIdsExit) {
                    [void][Workbench.Native.Win32Api]::UnregisterHotKey($st.HwndSource.Handle, [int]$phId)
                }
            }
        } catch { }
        try {
            if ($null -ne $st.NotifyIcon) {
                $st.NotifyIcon.Visible = $false
                $st.NotifyIcon.Dispose()
            }
        } catch { }
        try {
            if ($null -ne $st.TrayHandle -and $null -ne $st.TrayHandle.Icon) { $st.TrayHandle.Icon.Dispose() }
            if ($null -ne $st.TrayHandle -and $st.TrayHandle.HIcon -ne [IntPtr]::Zero) {
                [void][Workbench.Native.Win32Api]::DestroyIcon($st.TrayHandle.HIcon)
            }
        } catch { }
    })

    $state.ApplyAlignAndLink = $applyAlignAndLink

    # ── 底板 / 槽位 Z-order 强制分层：顶栏 > 可见槽位 > 深色底板 ─────────────
    # 底板的 WPF Show() 会把它顶到最前（冷启动时它比 AI 槽位更晚创建），必须显式压回最低可见槽位之下；
    # 同时把最小化/隐藏的槽位无激活显形。只在真的改动时写 [ZOrderFix] 日志。
    $zOrderFix = {
        param([string]$Reason = 'align')
        if ([bool]$state.GroupMinimized -or [bool]$state.IsExiting) { return }
        try {
            $hidden = @(if ($null -ne $state.ModeHiddenHwnds) { $state.ModeHiddenHwnds } else { @() })
            $cands = @()
            $slotArr = @($state.SlotHwnds)
            for ($zi2 = 0; $zi2 -lt $slotArr.Count; $zi2++) {
                # 当前布局里「本应隐藏」的槽位（Split1x2 的第 3/4 格等）不能显形，否则会把该最小化的窗口弄回来
                if (Test-SlotModeHidden -Mode ([string]$state.Config.Mode) -SlotIndex $zi2) { continue }
                $raw = $slotArr[$zi2]
                if ($null -eq $raw) { continue }
                $hw = [IntPtr]$raw
                if ($hw -eq [IntPtr]::Zero) { continue }
                if ($hidden -contains $hw) { continue }
                $cands += $hw
            }
            # 启动初期 SlotHwnds 还没填（底板比首轮对齐更早 Show）：直接按配置找出当前已存在的 AI 窗口，
            # 先把底板压下去，避免「启动后 1~2 秒窗口被底板盖住」。
            # 注意：这种「按工具名猜出来」的窗口只用于压底板，绝不拿来显形（它可能正是当前布局要隐藏的格子）。
            $usedFallback = $false
            if ($cands.Count -eq 0) {
                try {
                    $cands = @(Get-ManagedWindowHandles -Config $state.Config | Where-Object { $null -ne $_ -and [IntPtr]$_ -ne [IntPtr]::Zero })
                    $usedFallback = $true
                } catch { $cands = @() }
            }
            $fixArgs = @{
                SlotHwnds    = $cands
                BackdropHwnd = ([IntPtr]$state.BackdropHwnd)
                Log          = $state.WriteLog
                Reason       = $Reason
            }
            if ($usedFallback) { $fixArgs['SkipRestore'] = $true }
            [void](Invoke-SlotZOrderFix @fixArgs)
        } catch { }
    }.GetNewClosure()
    $state.ZOrderFix = $zOrderFix

    # ── 后台黑框自动隐藏（dsh-market-index 等控制台窗口）────────────────────────
    # 只隐藏窗口（SW_HIDE），绝不结束进程；同一 hwnd 只隐藏/记录一次，不刷屏。
    # 启动时先扫一次，之后跟随常规巡检（2.5s）一起扫。
    $hideNoiseWindows = {
        param($Windows = $null)
        try {
            $noiseWins = $Windows
            if ($null -eq $noiseWins) { $noiseWins = @([Workbench.Native.Win32Api]::EnumVisibleWindows()) }
            [void](Hide-NoiseWindows -Windows $noiseWins -Config $state.Config -State $state -Log $state.WriteLog)
        } catch { }
    }.GetNewClosure()
    $state.HideNoiseWindows = $hideNoiseWindows
    & $hideNoiseWindows
    $state.ToggleMinRestore  = $toggleMinRestore
    $state.RefreshBarUI      = $refreshBarUI
    $state.ToggleSlotZoom    = $toggleSlotZoom
    $state.FocusSlotByIndex  = $focusSlotByIndex
    $state.CycleMode         = $cycleMode
    $state.RunProxyCheck     = $runAsyncProxyCheck
    $state.SetStatus         = $setStatus
    $state.ReportUiError     = $reportUiError
    $state.ApplyAltTabStyles = $applyAltTabStyles

    $moveHookState = $state
    $moveHookAlign = $applyAlignAndLink
    $moveHookRefresh = $refreshBarUI
    $moveHookSetStatus = $setStatus
    $moveHookLog = $writeWorkbenchLog
    $state.LinkController.add_ManagedWindowMoveSizeStarted({
        param([IntPtr]$movedHwnd)
        if ($null -eq $moveHookState -or $moveHookState.IsExiting -or $moveHookState.GroupMinimized -or $moveHookState.IsLaunchingSlot) { return }
        $cfgNow = $moveHookState.Config
        $dragSwapOk = $false
        try { $dragSwapOk = ((Get-LayoutModeCanonical -Mode ([string]$cfgNow.Mode)) -in @('Focus1Plus2', 'Triple1Plus2')) } catch { $dragSwapOk = ($cfgNow.Mode -eq 'Focus1Plus2') }
        if (-not $dragSwapOk -or $moveHookState.ZoomedSlot -ge 0) {
            $sHwnds = @(if ($null -ne $moveHookState.SlotHwnds) { $moveHookState.SlotHwnds })
            $srcSlot = -1
            for ($si = 0; $si -lt $sHwnds.Count; $si++) {
                if ([IntPtr]$sHwnds[$si] -eq $movedHwnd) { $srcSlot = $si; break }
            }
            if ($srcSlot -ge 0) {
                $waNow = ([Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()).WorkArea
                $mArr = [IntPtr[]]@(if ($null -ne $moveHookState.ManagedHwnds) { $moveHookState.ManagedHwnds })
                [void](Invoke-SingleSlotAlign -Config $cfgNow -SlotIndex $srcSlot -Hwnd $movedHwnd -TopBarHeight $moveHookState.BarHeightPx -ZoomedSlot $moveHookState.ZoomedSlot -TopBarHwnd $moveHookState.TopBarHwnd -BackdropHwnd $moveHookState.BackdropHwnd -ManagedHwnds $mArr -CustomWorkArea $waNow)
            }
        }
    }.GetNewClosure())

    $state.LinkController.add_ManagedWindowMoveSizeEnded({
        param([IntPtr]$movedHwnd)
        if ($null -eq $moveHookState -or $moveHookState.IsExiting -or $moveHookState.GroupMinimized -or $moveHookState.IsLaunchingSlot) { return }
        if ($movedHwnd -eq [IntPtr]::Zero -or -not [Workbench.Native.Win32Api]::IsWindowHealthyPresent($movedHwnd)) { return }
        $sHwnds = @(if ($null -ne $moveHookState.SlotHwnds) { $moveHookState.SlotHwnds })
        $srcSlot = -1
        for ($si = 0; $si -lt $sHwnds.Count; $si++) {
            if ([IntPtr]$sHwnds[$si] -eq $movedHwnd) { $srcSlot = $si; break }
        }
        if ($srcSlot -lt 0) { return }

        $waNow = ([Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()).WorkArea
        $cfgNow = $moveHookState.Config
        $gx = if ($cfgNow.PSObject.Properties['GridSplitX']) { [double]$cfgNow.GridSplitX } else { 0.50 }
        $gy = if ($cfgNow.PSObject.Properties['GridSplitY']) { [double]$cfgNow.GridSplitY } else { 0.50 }
        $pg = if ($cfgNow.PSObject.Properties['PaneGapPx']) { [Math]::Max(0, [int]$cfgNow.PaneGapPx) } else { 0 }
        $sp = if ($cfgNow.PSObject.Properties['StagePaddingPx']) { [Math]::Max(0, [int]$cfgNow.StagePaddingPx) } else { 0 }
        $rectsNow = @(Get-WorkbenchLayoutRects -WorkArea $waNow -Mode $cfgNow.Mode -PrimaryRatio ([double]$cfgNow.PrimaryRatio) -GridSplitX $gx -GridSplitY $gy -TopBarHeight $moveHookState.BarHeightPx -PaneGapPx $pg -StagePaddingPx $sp)

        $curPos = [Workbench.Native.Win32Api]::GetCursorScreenPos()
        $ptObj = [PSCustomObject]@{ X = [int]$curPos.Left; Y = [int]$curPos.Top }
        $dragPolicy = 'Focus1Plus2Only'
        if ($cfgNow.PSObject.Properties['DragLockPolicy'] -and -not [string]::IsNullOrWhiteSpace([string]$cfgNow.DragLockPolicy)) {
            $dragPolicy = [string]$cfgNow.DragLockPolicy
        }
        $act = Resolve-WindowMoveAction -Mode $cfgNow.Mode -ZoomedSlot $moveHookState.ZoomedSlot -SourceSlot $srcSlot -SlotRects $rectsNow -DragLockPolicy $dragPolicy -Point $ptObj

        if ($act.Action -eq 'SwapSlots') {
            $moveHookState.SelectedSlot = -1
            $moveHookState.Config = Swap-WorkbenchSlots -Config $moveHookState.Config -IndexA $act.SourceSlot -IndexB $act.TargetSlot
            $moveHookState.Config = Save-WorkbenchConfig -Config $moveHookState.Config -Path $moveHookState.ConfigPath
            & $moveHookRefresh
            if ($null -ne $moveHookState.StageBackdrop) { Update-StageBackdropLayout -StageCtx $moveHookState.StageBackdrop }
            [void](& $moveHookAlign $false $null $null)
            & $moveHookSetStatus "已拖拽互换 $($act.SourceSlot + 1) ↔ $($act.TargetSlot + 1)" '#34D399'
            if ($null -ne $moveHookLog) { & $moveHookLog "[MoveSizeEnd] SwapSlots $($act.SourceSlot) <-> $($act.TargetSlot)" }
        } elseif ($act.Action -eq 'SnapBack') {
            $tRect = Get-SlotTargetRect -Config $cfgNow -WorkArea $waNow -SlotIndex $srcSlot -TopBarHeight $moveHookState.BarHeightPx -ZoomedSlot $moveHookState.ZoomedSlot
            if ($null -ne $tRect -and -not ($tRect.PSObject.Properties['IsHidden'] -and [bool]$tRect.IsHidden)) {
                $curDwm = [Workbench.Native.Win32Api]::GetWindowDwmRect($movedHwnd)
                $dev = [Math]::Max([Math]::Abs([int]$curDwm.Left - [int]$tRect.Left), [Math]::Max([Math]::Abs([int]$curDwm.Top - [int]$tRect.Top), [Math]::Max([Math]::Abs([int]$curDwm.Right - [int]$tRect.Right), [Math]::Abs([int]$curDwm.Bottom - [int]$tRect.Bottom))))
                if ($dev -gt 4) {
                    $mArr = [IntPtr[]]@(if ($null -ne $moveHookState.ManagedHwnds) { $moveHookState.ManagedHwnds })
                    [void](Invoke-SingleSlotAlign -Config $cfgNow -SlotIndex $srcSlot -Hwnd $movedHwnd -TopBarHeight $moveHookState.BarHeightPx -ZoomedSlot $moveHookState.ZoomedSlot -TopBarHwnd $moveHookState.TopBarHwnd -BackdropHwnd $moveHookState.BackdropHwnd -ManagedHwnds $mArr -CustomWorkArea $waNow)
                    if ($null -ne $moveHookLog) { & $moveHookLog "[MoveSizeEnd] SnapBack slot=$srcSlot mode=$($cfgNow.Mode) dev=$dev" }
                }
            }
        }
    }.GetNewClosure())

    $glowState = $state
    $glowApply = $applyWindowStyle
    $state.LinkController.add_ActiveAiWindowChanged({
        param([IntPtr]$activeHwnd)
        if ($null -eq $glowState -or $glowState.IsExiting -or $glowState.GroupMinimized -or $glowState.IsLaunchingSlot) { return }
        if ($activeHwnd -eq [IntPtr]::Zero) { return }
        if ($null -ne $glowApply) { try { & $glowApply } catch { } }
    }.GetNewClosure())
    $state.ApplyWindowStyle = $applyWindowStyle

    if ([bool]$cfg.BackdropEnabled) {
        $stageCtx = New-StageBackdropContext -State $state -OnSlotCall $launchSingleSlotAsync
        $state.StageBackdrop = $stageCtx
        $state.BackdropWindow = $stageCtx.Window
        Update-StageBackdropLayout -StageCtx $stageCtx
    }

    & $applyTheme
    & $refreshBarUI
    # 开箱兜底：默认程序路径在本机不存在时不报错、不阻塞，只在状态栏给一次「去设置页替换」的引导
    try {
        $missingTools = @(Get-MissingToolIds -Config $cfg)
        if ($missingTools.Count -gt 0) {
            $missingNames = @($missingTools | ForEach-Object {
                $tn = $_
                if ($cfg.Tools.PSObject.Properties[$tn]) { $tn = [string]$cfg.Tools.$tn.DisplayName }
                $tn
            })
            & $setStatus ("未就绪：{0} 个槽位的程序路径未配置（{1}）" -f $missingTools.Count, ($missingNames -join '、')) '#FBBF24' '点 ⚙ →「槽位软件配置」→「抓取当前窗口」或「浏览…」替换成你电脑上的程序，保存后立即热刷新。'
        }
    } catch { }
    if ($null -ne $state.BackdropWindow) {
        $state.BackdropWindow.Show()
        if ($null -ne $state.ZOrderFix) { & $state.ZOrderFix 'backdrop-show' }
    }
    $win.Show()
    $autoStartOnBoot = $false
    if ($cfg.PSObject.Properties['AutoLaunchOnStart']) { $autoStartOnBoot = [bool]$cfg.AutoLaunchOnStart }
    # 开机自启时把「首次对齐」合并进 AutoLaunch 一次性完成，避免启动瞬间连做两次全窗重排
    if (-not $SkipInitialAlign -and -not $autoStartOnBoot) {
        [void](& $applyAlignAndLink $false $null $null)
    }
    # 开箱兜底：只有「存在启用槽位且 UseProxyGate=true」时才自动探测；
    # 否则陌生电脑一启动就报红（PG 未配置）会非常吓人，这里只显示中性态，点击仍可手动检测。
    if (-not $SkipProxyCheck) {
        $anyGateSlot = $false
        foreach ($tidGateUi in @(Get-ActiveSlotOrder -Config $cfg)) {
            if (-not $cfg.Tools.PSObject.Properties[$tidGateUi]) { continue }
            $toolGateUi = $cfg.Tools.$tidGateUi
            if ($toolGateUi.PSObject.Properties['UseProxyGate'] -and [bool]$toolGateUi.UseProxyGate) { $anyGateSlot = $true; break }
        }
        if ($anyGateSlot) {
            & $runAsyncProxyCheck
        } else {
            try {
                $neutralConv = New-Object System.Windows.Media.BrushConverter
                $state.Controls['BtnProxy'].Content = '● PG:未启用'
                $state.Controls['BtnProxy'].Foreground = $neutralConv.ConvertFromString('#9CA3AF')
                $state.Controls['BtnProxy'].BorderBrush = $neutralConv.ConvertFromString('#4B5563')
                $state.Controls['BtnProxy'].ToolTip = '当前没有启用槽位使用 ProxyGate（点击仍可手动检测代理出口）'
            } catch { }
        }
    }

    return [PSCustomObject]@{
        Window            = $win
        BackdropWindow    = $state.BackdropWindow
        State             = $state
        ApplyAlignAndLink = $applyAlignAndLink
        ToggleMinRestore  = $toggleMinRestore
        ToggleSlotZoom    = $toggleSlotZoom
        FocusSlotByIndex  = $focusSlotByIndex
        CycleMode         = $cycleMode
        RefreshBarUI      = $refreshBarUI
    }
}

function Start-MasterTopBarApp {
    param([string]$ConfigPath = (Get-DefaultConfigPath))

    $ctx = Build-MasterTopBarContext -ConfigPath $ConfigPath
    $app = [System.Windows.Application]::Current
    if ($null -eq $app) {
        $app = New-Object System.Windows.Application
        $app.ShutdownMode = [System.Windows.ShutdownMode]::OnMainWindowClose
        $app.Add_DispatcherUnhandledException({
            param($s, $e)
            $e.Handled = $true
            $msg = "$(Get-Date -Format 'o') [DispatcherUnhandledException] $($e.Exception.ToString())`r`n"
            try { Add-Content -Path $ctx.State.LogPath -Value $msg -Encoding UTF8 } catch { }
            try { $ctx.State.Controls['TxtStatus'].Text = "异常(已记日志): $($e.Exception.Message)" } catch { }
        })
        try {
            [void]$app.Run($ctx.Window)
        } finally {
            $ctx.State.IsExiting = $true
            try {
                if ($ctx.State.ModeHiddenHwnds.Count -gt 0) {
                    [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]$ctx.State.ModeHiddenHwnds)
                    $ctx.State.ModeHiddenHwnds = @()
                }
            } catch { }
            try { if ($null -ne $ctx.State.BackdropWindow) { $ctx.State.BackdropWindow.Close() } } catch { }
            try { [void]$ctx.State.AltTabManager.RestoreAllStyles() } catch { }
            try {
                foreach ($uh in @($ctx.State.SlotHwnds + $ctx.State.ModeHiddenHwnds + $ctx.State.ManagedHwnds)) {
                    if ($uh -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($uh)) {
                        [Workbench.Native.Win32Api]::SetWindowMoveResizeLocked($uh, $false)
                    }
                }
            } catch { }
            try { $ctx.State.LinkController.Dispose() } catch { }
        }
    } else {
        try {
            [void]$ctx.Window.ShowDialog()
        } finally {
            $ctx.State.IsExiting = $true
            try {
                if ($ctx.State.ModeHiddenHwnds.Count -gt 0) {
                    [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]$ctx.State.ModeHiddenHwnds)
                    $ctx.State.ModeHiddenHwnds = @()
                }
            } catch { }
            try { if ($null -ne $ctx.State.BackdropWindow) { $ctx.State.BackdropWindow.Close() } } catch { }
            try { [void]$ctx.State.AltTabManager.RestoreAllStyles() } catch { }
            try {
                foreach ($uh in @($ctx.State.SlotHwnds + $ctx.State.ModeHiddenHwnds + $ctx.State.ManagedHwnds)) {
                    if ($uh -ne [IntPtr]::Zero -and [Workbench.Native.Win32Api]::IsWindow($uh)) {
                        [Workbench.Native.Win32Api]::SetWindowMoveResizeLocked($uh, $false)
                    }
                }
            } catch { }
            try { $ctx.State.LinkController.Dispose() } catch { }
        }
    }
}
