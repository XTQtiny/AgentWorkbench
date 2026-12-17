#requires -Version 5.1
# SettingsWindow.ps1 — 仿 Antigravity 风格的「⚙ 设置中心」
# 独立文件，禁止把该窗口 XAML 并入 MasterTopBarUI.ps1。
# 纯 WPF 代码构建内容区（避免超长 XAML 的解析风险），外壳 XAML 保持极简。
Set-StrictMode -Version Latest

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

if (-not (Get-Command Get-WorkbenchThemePreset -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'ThemePresets.ps1')
}
if (-not (Get-Command Read-WorkbenchConfig -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'ConfigManager.ps1')
}
if (-not (Get-Command Get-ActiveSlotOrder -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'LayoutEngine.ps1')
}
if (-not (Get-Command Resolve-StageAvatarPath -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'StageBackdrop.ps1')
}
if (-not (Get-Command Build-WebhookRequest -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'TaskWatcher.ps1')
}
if (-not (Get-Command Get-CapturableWindows -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot 'WindowMatcher.ps1')
}

# ───────────────────────── 基础工具 ─────────────────────────

function New-SettingsBrush {
    param([string]$Hex = '#3B82F6', [double]$Opacity = 1.0)
    try {
        $c = [System.Windows.Media.ColorConverter]::ConvertFromString($Hex)
        $b = New-Object System.Windows.Media.SolidColorBrush($c)
        if ($Opacity -lt 1.0) { $b.Opacity = $Opacity }
        if ($b.CanFreeze) { $b.Freeze() }
        return $b
    } catch {
        return [System.Windows.Media.Brushes]::Gray
    }
}

function Get-SettingsHexTint {
    param([string]$Hex = '#161B26', [int]$Delta = 0)
    $r = 22; $g = 27; $b = 38
    try {
        $c = [System.Windows.Media.ColorConverter]::ConvertFromString($Hex)
        $r = [int]$c.R; $g = [int]$c.G; $b = [int]$c.B
    } catch { }
    $r = [Math]::Min(255, [Math]::Max(0, $r + $Delta))
    $g = [Math]::Min(255, [Math]::Max(0, $g + $Delta))
    $b = [Math]::Min(255, [Math]::Max(0, $b + $Delta))
    return ('#{0:X2}{1:X2}{2:X2}' -f $r, $g, $b)
}

function New-SettingsText {
    param(
        [string]$Text = '',
        [double]$Size = 11.5,
        [string]$Color = '#9CA3AF',
        [string]$Weight = 'Normal',
        [string]$Role = ''
    )
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $Text
    $tb.FontSize = $Size
    $tb.Foreground = New-SettingsBrush $Color
    $tb.TextWrapping = [System.Windows.TextWrapping]::Wrap
    if ($Weight -eq 'SemiBold') { $tb.FontWeight = [System.Windows.FontWeights]::SemiBold }
    elseif ($Weight -eq 'Bold') { $tb.FontWeight = [System.Windows.FontWeights]::Bold }
    if (-not [string]::IsNullOrWhiteSpace($Role)) { $tb.Tag = $Role }
    return $tb
}

# ───────────────────────── 控件工厂 ─────────────────────────

function New-SettingsSeg {
    param(
        [Parameter(Mandatory = $true)] $Ctx,
        [Parameter(Mandatory = $true)] $Parent,
        [Parameter(Mandatory = $true)] [string]$GroupName,
        [Parameter(Mandatory = $true)] [string[]]$Labels,
        [Parameter(Mandatory = $true)] [string[]]$Values,
        [string]$Current = '',
        [scriptblock]$OnChanged = $null
    )

    $panel = New-Object System.Windows.Controls.StackPanel
    $panel.Orientation = [System.Windows.Controls.Orientation]::Horizontal

    $seg = @{
        GroupName = $GroupName
        Panel     = $panel
        Items     = @()
    }
    $Ctx.Segs[$GroupName] = $seg

    $segCtx = $Ctx
    $segGroup = $GroupName
    $segOn = $OnChanged

    for ($i = 0; $i -lt $Values.Count; $i++) {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $Ctx.Window.FindResource('SegPill')
        $rb.Content = [string]$Labels[$i]
        $rb.GroupName = $GroupName
        $rb.Tag = [string]$Values[$i]
        if ([string]$Values[$i] -eq $Current) { $rb.IsChecked = $true }

        $handler = {
            param($s, $e)
            $val = [string]$s.Tag
            & $segCtx.RefreshSegState $segGroup
            if ($segCtx.Suppress) { return }
            if ($null -ne $segOn) { & $segOn $val }
        }.GetNewClosure()
        $rb.Add_Checked($handler)

        [void]$panel.Children.Add($rb)
        $seg.Items += $rb
    }

    [void]$Parent.Children.Add($panel)
    & $Ctx.RefreshSegState $GroupName
    return $seg
}

function New-SettingsSlider {
    param(
        [Parameter(Mandatory = $true)] $Ctx,
        [Parameter(Mandatory = $true)] $Parent,
        [string]$Label = '',
        [double]$Min = 0,
        [double]$Max = 20,
        [double]$Value = 8,
        [string]$Suffix = '',
        [scriptblock]$OnLive = $null
    )

    $row = New-Object System.Windows.Controls.DockPanel
    $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 9)
    $row.LastChildFill = $true

    $lbl = New-SettingsText -Text $Label -Size 11.5 -Color $Ctx.Theme.TextPrimary -Role 'TextPrimary'
    $lbl.Width = 168
    $lbl.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [System.Windows.Controls.DockPanel]::SetDock($lbl, [System.Windows.Controls.Dock]::Left)

    $valText = New-SettingsText -Text '' -Size 11.5 -Color $Ctx.Theme.Accent -Weight 'SemiBold' -Role 'AccentText'
    $valText.Width = 54
    $valText.TextAlignment = [System.Windows.TextAlignment]::Right
    $valText.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [System.Windows.Controls.DockPanel]::SetDock($valText, [System.Windows.Controls.Dock]::Right)

    $hostGrid = New-Object System.Windows.Controls.Grid
    $hostGrid.Height = 22
    $hostGrid.Background = [System.Windows.Media.Brushes]::Transparent
    $hostGrid.Margin = New-Object System.Windows.Thickness(6, 0, 10, 0)
    $hostGrid.Cursor = [System.Windows.Input.Cursors]::Hand

    $track = New-Object System.Windows.Controls.Border
    $track.Height = 4
    $track.CornerRadius = New-Object System.Windows.CornerRadius(2)
    $track.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $track.Background = New-SettingsBrush (Get-SettingsHexTint -Hex $Ctx.Theme.CardBorder -Delta 8)
    $track.Tag = 'SliderTrack'

    $fill = New-Object System.Windows.Controls.Border
    $fill.Height = 4
    $fill.CornerRadius = New-Object System.Windows.CornerRadius(2)
    $fill.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $fill.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left
    $fill.Background = New-SettingsBrush $Ctx.Theme.Accent
    $fill.Tag = 'SliderFill'

    $thumb = New-Object System.Windows.Controls.Border
    $thumb.Width = 13
    $thumb.Height = 13
    $thumb.CornerRadius = New-Object System.Windows.CornerRadius(6.5)
    $thumb.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Left
    $thumb.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $thumb.Background = New-SettingsBrush $Ctx.Theme.Accent
    $thumb.BorderThickness = New-Object System.Windows.Thickness(2)
    $thumb.BorderBrush = New-SettingsBrush (Get-SettingsHexTint -Hex $Ctx.Theme.CardBg -Delta 30)
    $thumb.Tag = 'SliderThumb'

    [void]$hostGrid.Children.Add($track)
    [void]$hostGrid.Children.Add($fill)
    [void]$hostGrid.Children.Add($thumb)

    [void]$row.Children.Add($lbl)
    [void]$row.Children.Add($valText)
    [void]$row.Children.Add($hostGrid)
    [void]$Parent.Children.Add($row)

    $slState = @{
        Min       = [double]$Min
        Max       = [double]$Max
        Value     = [double]$Value
        Suffix    = [string]$Suffix
        Host      = $hostGrid
        Fill      = $fill
        Thumb     = $thumb
        Track     = $track
        ValueText = $valText
        Ctx       = $Ctx
        OnLive    = $OnLive
        Dragging  = $false
    }

    $slState.Render = {
        $me = $slState
        $thumbW = [double]$me.Thumb.Width
        $usable = [Math]::Max(1.0, ([double]$me.Host.ActualWidth - $thumbW))
        $span = [Math]::Max(0.0001, ($me.Max - $me.Min))
        $ratio = ($me.Value - $me.Min) / $span
        if ($ratio -lt 0) { $ratio = 0 }
        if ($ratio -gt 1) { $ratio = 1 }
        $me.Thumb.Margin = New-Object System.Windows.Thickness(($ratio * $usable), 0, 0, 0)
        $me.Fill.Width = [Math]::Max(2.0, ($ratio * $usable) + ($thumbW / 2.0))
        $shown = [Math]::Round($me.Value, 0)
        $me.ValueText.Text = ('{0}{1}' -f $shown, $me.Suffix)
    }.GetNewClosure()

    $slState.Set = {
        param([double]$v)
        $me = $slState
        if ($v -lt $me.Min) { $v = $me.Min }
        if ($v -gt $me.Max) { $v = $me.Max }
        $me.Value = $v
        & $me.Render
    }.GetNewClosure()

    $slState.ApplyFromX = {
        param([double]$x)
        $me = $slState
        $thumbW = [double]$me.Thumb.Width
        $usable = [double]$me.Host.ActualWidth - $thumbW
        # 控件尚未布局（例如所在分页被折叠）时不响应拖动，避免误写 0
        if ($usable -lt 8) { return }
        $ratio = ($x - ($thumbW / 2.0)) / $usable
        if ($ratio -lt 0) { $ratio = 0 }
        if ($ratio -gt 1) { $ratio = 1 }
        $v = $me.Min + ($me.Max - $me.Min) * $ratio
        $v = [Math]::Round($v, 0)
        if ($v -ne $me.Value) {
            $me.Value = $v
            & $me.Render
            if ($null -ne $me.OnLive) { & $me.OnLive $v }
        }
    }.GetNewClosure()

    $downHandler = {
        param($s, $e)
        $e.Handled = $true
        $slState.Dragging = $true
        [void]$s.CaptureMouse()
        & $slState.ApplyFromX ($e.GetPosition($slState.Host).X)
    }.GetNewClosure()

    $moveHandler = {
        param($s, $e)
        if (-not $slState.Dragging) { return }
        & $slState.ApplyFromX ($e.GetPosition($slState.Host).X)
    }.GetNewClosure()

    $upHandler = {
        param($s, $e)
        $slState.Dragging = $false
        try { [void]$s.ReleaseMouseCapture() } catch { }
    }.GetNewClosure()

    $sizeHandler = { & $slState.Render }.GetNewClosure()

    $hostGrid.Add_MouseLeftButtonDown($downHandler)
    $hostGrid.Add_MouseMove($moveHandler)
    $hostGrid.Add_MouseLeftButtonUp($upHandler)
    $hostGrid.Add_SizeChanged($sizeHandler)

    & $slState.Render
    return $slState
}

function New-SettingsCard {
    param(
        [Parameter(Mandatory = $true)] $Ctx,
        [Parameter(Mandatory = $true)] $Parent,
        [string]$Title = '',
        [string]$Keywords = ''
    )
    $border = New-Object System.Windows.Controls.Border
    $border.CornerRadius = New-Object System.Windows.CornerRadius(10)
    $border.BorderThickness = New-Object System.Windows.Thickness(1)
    $border.Padding = New-Object System.Windows.Thickness(14, 12, 14, 12)
    $border.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10)
    $border.Background = New-SettingsBrush $Ctx.Theme.CardBg
    $border.BorderBrush = New-SettingsBrush $Ctx.Theme.CardBorder
    $border.Tag = 'Card'

    $body = New-Object System.Windows.Controls.StackPanel
    if (-not [string]::IsNullOrWhiteSpace($Title)) {
        $head = New-SettingsText -Text $Title -Size 12.5 -Color $Ctx.Theme.TextPrimary -Weight 'SemiBold' -Role 'TextPrimary'
        $head.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10)
        [void]$body.Children.Add($head)
    }
    $border.Child = $body
    [void]$Parent.Children.Add($border)
    $Ctx.Skin += @{ Role = 'Card'; El = $border }

    $entry = @{
        Border   = $border
        Body     = $body
        Keywords = (($Title + ' ' + $Keywords).Trim())
    }
    $Ctx.SearchCards += $entry
    return $entry
}

function New-SettingsRow {
    param(
        [Parameter(Mandatory = $true)] $Ctx,
        [Parameter(Mandatory = $true)] $Card,
        [string]$Label = '',
        [string]$Hint = ''
    )
    $row = New-Object System.Windows.Controls.DockPanel
    $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 9)
    $row.LastChildFill = $true

    $leftStack = New-Object System.Windows.Controls.StackPanel
    $leftStack.Width = 176
    $leftStack.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $lbl = New-SettingsText -Text $Label -Size 11.5 -Color $Ctx.Theme.TextPrimary -Role 'TextPrimary'
    [void]$leftStack.Children.Add($lbl)
    if (-not [string]::IsNullOrWhiteSpace($Hint)) {
        $hintTb = New-SettingsText -Text $Hint -Size 10 -Color $Ctx.Theme.TextSecondary -Role 'TextSecondary'
        $hintTb.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
        [void]$leftStack.Children.Add($hintTb)
    }
    [System.Windows.Controls.DockPanel]::SetDock($leftStack, [System.Windows.Controls.Dock]::Left)
    [void]$row.Children.Add($leftStack)

    $controlHost = New-Object System.Windows.Controls.StackPanel
    $controlHost.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    $controlHost.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [void]$row.Children.Add($controlHost)

    [void]$Card.Body.Children.Add($row)
    return @{ Row = $row; Host = $controlHost; Left = $leftStack }
}

function New-SettingsButton {
    param(
        [Parameter(Mandatory = $true)] $Ctx,
        [string]$Text = '',
        [string]$StyleKey = 'FlatBtn',
        [double]$Width = 0,
        [string]$Role = 'Btn'
    )
    $btn = New-Object System.Windows.Controls.Button
    $btn.Content = $Text
    $btn.Style = $Ctx.Window.FindResource($StyleKey)
    if ($Width -gt 0) { $btn.Width = $Width }
    $btn.Tag = $Role
    return $btn
}

# 槽位编辑器专用工厂：行布局/输入框/勾选（与既有工厂同风格，允许挂到卡片内子面板上动态显隐）
function New-SettingsFormRow {
    param(
        [Parameter(Mandatory = $true)] $Ctx,
        [Parameter(Mandatory = $true)] $Parent,
        [string]$Label = '',
        [string]$Hint = '',
        [double]$LabelWidth = 150
    )
    $row = New-Object System.Windows.Controls.DockPanel
    $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 7)
    $row.LastChildFill = $true

    $leftStack = New-Object System.Windows.Controls.StackPanel
    $leftStack.Width = $LabelWidth
    $leftStack.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $lbl = New-SettingsText -Text $Label -Size 11 -Color $Ctx.Theme.TextPrimary -Role 'TextPrimary'
    [void]$leftStack.Children.Add($lbl)
    if (-not [string]::IsNullOrWhiteSpace($Hint)) {
        $hintTb = New-SettingsText -Text $Hint -Size 9.5 -Color $Ctx.Theme.TextSecondary -Role 'TextSecondary'
        $hintTb.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
        [void]$leftStack.Children.Add($hintTb)
    }
    [System.Windows.Controls.DockPanel]::SetDock($leftStack, [System.Windows.Controls.Dock]::Left)
    [void]$row.Children.Add($leftStack)

    $hostPanel = New-Object System.Windows.Controls.StackPanel
    $hostPanel.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    $hostPanel.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [void]$row.Children.Add($hostPanel)

    [void]$Parent.Children.Add($row)
    return @{ Row = $row; Host = $hostPanel; Left = $leftStack }
}

function New-SettingsInputBox {
    param(
        [Parameter(Mandatory = $true)] $Ctx,
        [string]$Text = '',
        [double]$Width = 250,
        [string]$Tag = ''
    )
    $tb = New-Object System.Windows.Controls.TextBox
    $tb.Text = $Text
    $tb.Width = $Width
    $tb.Height = 25
    $tb.Padding = New-Object System.Windows.Thickness(7, 3, 7, 3)
    $tb.FontSize = 11
    $tb.VerticalContentAlignment = [System.Windows.VerticalAlignment]::Center
    $tb.Background = New-SettingsBrush (Get-SettingsHexTint -Hex $Ctx.Theme.CardBg -Delta -10)
    $tb.Foreground = New-SettingsBrush $Ctx.Theme.TextPrimary
    $tb.BorderBrush = New-SettingsBrush $Ctx.Theme.CardBorder
    $tb.CaretBrush = New-SettingsBrush $Ctx.Theme.Accent
    if (-not [string]::IsNullOrWhiteSpace($Tag)) { $tb.Tag = $Tag }
    return $tb
}

function New-SettingsCheck {
    param(
        [Parameter(Mandatory = $true)] $Ctx,
        [string]$Text = '',
        [string]$Tag = '',
        [bool]$Checked = $false
    )
    $cb = New-Object System.Windows.Controls.CheckBox
    # 统一走设置页勾选框样式：深底描边=未勾选，主题色+亮对勾=勾选
    $cb.Style = $Ctx.Window.FindResource('SettingCheck')
    $cb.Content = $Text
    $cb.FontSize = 11
    $cb.Foreground = New-SettingsBrush $Ctx.Theme.TextPrimary
    $cb.Margin = New-Object System.Windows.Thickness(0, 0, 14, 0)
    $cb.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $cb.IsChecked = $Checked
    if (-not [string]::IsNullOrWhiteSpace($Tag)) { $cb.Tag = $Tag }
    return $cb
}

# 槽位字段安全读取：gemini 默认配置缺 WindowClass/TitleKeywords，StrictMode 下必须走属性探测
function Get-SlotFieldText {
    param([AllowNull()] $Tool = $null, [string]$Name = '')
    if ($null -eq $Tool) { return '' }
    if ([string]::IsNullOrWhiteSpace($Name)) { return '' }
    if (-not $Tool.PSObject.Properties[$Name]) { return '' }
    $v = $Tool.$Name
    if ($null -eq $v) { return '' }
    return ([string]$v)
}

function Get-SlotFieldBool {
    param([AllowNull()] $Tool = $null, [string]$Name = '', [bool]$Default = $false)
    if ($null -eq $Tool) { return $Default }
    if ([string]::IsNullOrWhiteSpace($Name)) { return $Default }
    if (-not $Tool.PSObject.Properties[$Name]) { return $Default }
    return [bool]$Tool.$Name
}

# ───────────────────────── 设置中心主构建 ─────────────────────────

function New-SettingsWindowContext {
    param(
        [Parameter(Mandatory = $true)] $State,
        [string]$ConfigPath = '',
        [scriptblock]$OnClosed = $null,
        [switch]$NoPersist
    )

    $cfg = $State.Config
    $theme = Get-WorkbenchThemePreset -Name ([string]$cfg.ThemeName)
    $resolvedConfigPath = if (-not [string]::IsNullOrWhiteSpace($ConfigPath)) { $ConfigPath } elseif ($null -ne $State -and -not [string]::IsNullOrWhiteSpace([string]$State.ConfigPath)) { [string]$State.ConfigPath } else { Get-DefaultConfigPath }

    $xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="设置中心" Width="820" Height="580"
        WindowStyle="None" ResizeMode="NoResize" AllowsTransparency="True"
        Background="Transparent" ShowInTaskbar="False"
        WindowStartupLocation="CenterScreen" FontFamily="Microsoft YaHei UI"
        TextOptions.TextFormattingMode="Display" UseLayoutRounding="True">
    <Window.Resources>
        <Style x:Key="SegPill" TargetType="RadioButton">
            <Setter Property="Foreground" Value="#9CA3AF"/>
            <Setter Property="Background" Value="#1B2130"/>
            <Setter Property="BorderBrush" Value="#2A324D"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="11,3,11,3"/>
            <Setter Property="Margin" Value="0,0,6,0"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RadioButton">
                        <Border x:Name="bd" CornerRadius="9" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.4"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="SceneCard" TargetType="Button">
            <Setter Property="Height" Value="76"/>
            <Setter Property="Margin" Value="0,0,8,0"/>
            <Setter Property="Background" Value="#1A2030"/>
            <Setter Property="BorderBrush" Value="#2A324D"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" CornerRadius="10" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
                                Padding="12,10">
                            <ContentPresenter HorizontalAlignment="Stretch" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#212A3E"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <!-- 设置页勾选框：未勾选 = 深底 + 清晰描边（不再是易误判的实心浅色方块）；勾选 = 主题色实心 + 亮色对勾 -->
        <SolidColorBrush x:Key="SettingAccentBrush" Color="#3B82F6"/>
        <SolidColorBrush x:Key="SettingCheckBorderBrush" Color="#64748B"/>
        <SolidColorBrush x:Key="SettingCheckFaceBrush" Color="#141926"/>
        <Style x:Key="SettingCheck" TargetType="CheckBox">
            <Setter Property="Foreground" Value="#D1D5DB"/>
            <Setter Property="FontSize" Value="11"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <StackPanel Orientation="Horizontal" Background="Transparent">
                            <Border x:Name="box" Width="14" Height="14" CornerRadius="3"
                                    Background="{DynamicResource SettingCheckFaceBrush}"
                                    BorderBrush="{DynamicResource SettingCheckBorderBrush}"
                                    BorderThickness="1.2" VerticalAlignment="Center">
                                <TextBlock x:Name="tick" Text="✓" FontSize="10.5" FontWeight="Bold"
                                           Foreground="#FFFFFF" HorizontalAlignment="Center"
                                           VerticalAlignment="Center" Margin="0,-1,0,0"
                                           Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter Margin="6,0,0,0" VerticalAlignment="Center" RecognizesAccessKey="True"/>
                        </StackPanel>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="box" Property="Background" Value="{DynamicResource SettingAccentBrush}"/>
                                <Setter TargetName="box" Property="BorderBrush" Value="{DynamicResource SettingAccentBrush}"/>
                                <Setter TargetName="tick" Property="Visibility" Value="Visible"/>
                            </Trigger>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="box" Property="BorderBrush" Value="{DynamicResource SettingAccentBrush}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter Property="Opacity" Value="0.45"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="FlatBtn" TargetType="Button">
            <Setter Property="Background" Value="#1E2333"/>
            <Setter Property="Foreground" Value="#E5E7EB"/>
            <Setter Property="BorderBrush" Value="#2A324D"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="11,4,11,4"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="Margin" Value="0,0,6,0"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" CornerRadius="7" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#2A3348"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#1D4ED8"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="GhostBtn" TargetType="Button" BasedOn="{StaticResource FlatBtn}">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#9CA3AF"/>
        </Style>
        <Style x:Key="CircleBtn" TargetType="Button">
            <Setter Property="Width" Value="26"/>
            <Setter Property="Height" Value="26"/>
            <Setter Property="Foreground" Value="#FCA5A5"/>
            <Setter Property="Background" Value="#1E2333"/>
            <Setter Property="BorderBrush" Value="#7F1D1D"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" CornerRadius="13" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#7F1D1D"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="NavBtn" TargetType="Button">
            <Setter Property="Height" Value="34"/>
            <Setter Property="Margin" Value="0,2,0,2"/>
            <Setter Property="Foreground" Value="#9CA3AF"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="HorizontalContentAlignment" Value="Left"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" CornerRadius="8" Background="{TemplateBinding Background}" Padding="10,0">
                            <ContentPresenter VerticalAlignment="Center" HorizontalAlignment="Left"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#1E2637"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- 极简滚动条：无箭头、透明轨道、细圆角胶囊滑块，配色随主题动态更新 -->
        <SolidColorBrush x:Key="ScrollThumbBrush" Color="#3A4358"/>
        <SolidColorBrush x:Key="ScrollThumbHoverBrush" Color="#4E5A78"/>
        <SolidColorBrush x:Key="ScrollThumbDragBrush" Color="#3B82F6"/>

        <ControlTemplate x:Key="VerticalScrollBarTemplate" TargetType="ScrollBar">
            <Grid Background="Transparent">
                <Track x:Name="PART_Track" IsDirectionReversed="True">
                    <Track.DecreaseRepeatButton>
                        <RepeatButton Command="ScrollBar.PageUpCommand" Opacity="0" Focusable="False" IsTabStop="False"/>
                    </Track.DecreaseRepeatButton>
                    <Track.Thumb>
                        <Thumb x:Name="PART_Thumb" MinHeight="18">
                            <Thumb.Template>
                                <ControlTemplate TargetType="Thumb">
                                    <Border x:Name="thumbBd" CornerRadius="4" Margin="1,0,1,0"
                                            Background="{DynamicResource ScrollThumbBrush}"/>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsMouseOver" Value="True">
                                            <Setter TargetName="thumbBd" Property="Background" Value="{DynamicResource ScrollThumbHoverBrush}"/>
                                        </Trigger>
                                        <Trigger Property="IsDragging" Value="True">
                                            <Setter TargetName="thumbBd" Property="Background" Value="{DynamicResource ScrollThumbDragBrush}"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Thumb.Template>
                        </Thumb>
                    </Track.Thumb>
                    <Track.IncreaseRepeatButton>
                        <RepeatButton Command="ScrollBar.PageDownCommand" Opacity="0" Focusable="False" IsTabStop="False"/>
                    </Track.IncreaseRepeatButton>
                </Track>
            </Grid>
        </ControlTemplate>

        <ControlTemplate x:Key="HorizontalScrollBarTemplate" TargetType="ScrollBar">
            <Grid Background="Transparent">
                <Track x:Name="PART_Track">
                    <Track.DecreaseRepeatButton>
                        <RepeatButton Command="ScrollBar.PageLeftCommand" Opacity="0" Focusable="False" IsTabStop="False"/>
                    </Track.DecreaseRepeatButton>
                    <Track.Thumb>
                        <Thumb x:Name="PART_Thumb" MinWidth="18">
                            <Thumb.Template>
                                <ControlTemplate TargetType="Thumb">
                                    <Border x:Name="thumbBd" CornerRadius="4" Margin="0,1,0,1"
                                            Background="{DynamicResource ScrollThumbBrush}"/>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsMouseOver" Value="True">
                                            <Setter TargetName="thumbBd" Property="Background" Value="{DynamicResource ScrollThumbHoverBrush}"/>
                                        </Trigger>
                                        <Trigger Property="IsDragging" Value="True">
                                            <Setter TargetName="thumbBd" Property="Background" Value="{DynamicResource ScrollThumbDragBrush}"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Thumb.Template>
                        </Thumb>
                    </Track.Thumb>
                    <Track.IncreaseRepeatButton>
                        <RepeatButton Command="ScrollBar.PageRightCommand" Opacity="0" Focusable="False" IsTabStop="False"/>
                    </Track.IncreaseRepeatButton>
                </Track>
            </Grid>
        </ControlTemplate>

        <Style TargetType="ScrollBar">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Width" Value="8"/>
            <Setter Property="MinWidth" Value="8"/>
            <Setter Property="Margin" Value="2"/>
            <Setter Property="Template" Value="{StaticResource VerticalScrollBarTemplate}"/>
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Horizontal">
                    <Setter Property="Width" Value="Auto"/>
                    <Setter Property="MinWidth" Value="0"/>
                    <Setter Property="Height" Value="8"/>
                    <Setter Property="MinHeight" Value="8"/>
                    <Setter Property="Template" Value="{StaticResource HorizontalScrollBarTemplate}"/>
                </Trigger>
            </Style.Triggers>
        </Style>
    </Window.Resources>

    <Border x:Name="Shell" Background="#12161F" BorderBrush="#2A3147" BorderThickness="1" CornerRadius="14">
        <Border.Effect>
            <DropShadowEffect BlurRadius="26" ShadowDepth="0" Opacity="0.55" Color="#000000"/>
        </Border.Effect>
        <Grid>
            <Grid.RowDefinitions>
                <RowDefinition Height="46"/>
                <RowDefinition Height="*"/>
            </Grid.RowDefinitions>

            <Grid x:Name="TitleBar" Grid.Row="0" Background="Transparent">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="16,0,0,0">
                    <TextBlock x:Name="TxtGlyph" Text="&#9881;" FontSize="15" Foreground="#60A5FA" VerticalAlignment="Center"/>
                    <TextBlock x:Name="TxtTitle" Text="设置中心" FontSize="13.5" FontWeight="SemiBold" Foreground="#E5E7EB" Margin="7,0,0,0" VerticalAlignment="Center"/>
                    <TextBlock x:Name="TxtSub" Text="Antigravity Style" FontSize="10.5" Foreground="#6B7280" Margin="9,0,0,0" VerticalAlignment="Center"/>
                </StackPanel>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0">
                    <Button x:Name="BtnReset" Content="恢复默认" Style="{StaticResource FlatBtn}" Height="25" Margin="0,0,8,0"/>
                    <Button x:Name="BtnClose" Content="&#10005;" Style="{StaticResource CircleBtn}"/>
                </StackPanel>
            </Grid>

            <Grid Grid.Row="1">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="185"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>

                <Border x:Name="NavPanel" Grid.Column="0" Background="#141924" CornerRadius="0,0,0,14">
                    <StackPanel Margin="12,10,12,10">
                        <Border x:Name="SearchShell" Background="#1B2130" BorderBrush="#2A324D" BorderThickness="1" CornerRadius="8" Padding="8,4">
                            <Grid>
                                <TextBlock x:Name="TxtSearchHint" Text="搜索设置…" Foreground="#6B7280" FontSize="11.5" IsHitTestVisible="False" VerticalAlignment="Center"/>
                                <TextBox x:Name="TxtSearch" Background="Transparent" BorderThickness="0" Foreground="#E5E7EB"
                                         FontSize="11.5" CaretBrush="#60A5FA"/>
                            </Grid>
                        </Border>
                        <StackPanel x:Name="NavList" Margin="0,10,0,0"/>
                        <TextBlock x:Name="TxtNavHint" Text="" FontSize="10" Foreground="#6B7280" TextWrapping="Wrap" Margin="2,14,2,0"/>
                    </StackPanel>
                </Border>

                <Grid Grid.Column="1">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>
                    <TextBlock x:Name="TxtPageTitle" Grid.Row="0" Text="通用" FontSize="14.5" FontWeight="SemiBold"
                               Foreground="#F3F4F6" Margin="18,14,18,8"/>
                    <ScrollViewer x:Name="Scroller" Grid.Row="1" VerticalScrollBarVisibility="Auto" Padding="0,2,6,0" Margin="18,6,12,12">
                        <StackPanel x:Name="PageHost" Margin="0,4,0,0">
                            <StackPanel x:Name="PageGeneral"/>
                            <StackPanel x:Name="PageLayout" Visibility="Collapsed"/>
                            <StackPanel x:Name="PageAppearance" Visibility="Collapsed"/>
                            <StackPanel x:Name="PageHotkeys" Visibility="Collapsed"/>
                            <StackPanel x:Name="PageDiagnostics" Visibility="Collapsed"/>
                        </StackPanel>
                    </ScrollViewer>
                </Grid>
            </Grid>
        </Grid>
    </Border>
</Window>
'@

    $reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
    $win = [Windows.Markup.XamlReader]::Load($reader)
    try { $win.Title = ('设置中心 - ' + (Get-WorkbenchDisplayName -Config $cfg)) } catch { }

    $ctx = @{
        Window       = $win
        State        = $State
        Config       = $cfg
        ConfigPath   = $resolvedConfigPath
        RootDir      = [string]$State.RootDir
        Theme        = $theme
        Pages        = @()
        NavButtons   = @()
        NavKeys      = @('通用', '布局与窗口', '外观与舞台', '快捷键与隐私', '诊断与维护')
        ActivePage   = 0
        Skin         = @()
        SearchCards  = @()
        Segs         = @{}
        SegBinders   = @()
        SliderBinds  = @()
        ThemeCards   = @()
        AvatarSlots  = @()
        Sliders      = @()
        Suppress     = $false
        IsClosed     = $false
        Hwnd         = [IntPtr]::Zero
        SaveTimer    = $null
        LiveTimer    = $null
        DiagTimer    = $null
        NoPersist    = [bool]$NoPersist
        OnClosed     = $OnClosed
        SearchText   = ''
        AutoStartTxt = $null
        WebhookBox   = $null
        HookUrlTimer = $null
        WebhookTestTimer = $null
        WebhookTestJob = $null
        WebhookTestStatus = $null
        FocusPolicyHint  = $null
        RefreshFocusPolicyHint = $null
        ApplyScrollBarTheme = $null
        ScrollThumbHex = ''
        ScrollThumbHoverHex = ''
        ScrollThumbDragHex = ''
        AvatarsDir   = (Join-Path ([string]$State.RootDir) 'assets\avatars')
        Diag         = @{}
        EditSlotId           = ''
        SlotToolIds          = @()
        EditSlotButtons      = @{}
        SlotAppTypeSeg       = $null
        SlotEditorHint       = $null
        SlotEditorStatus     = $null
        DesktopPanel         = $null
        WebPanel             = $null
        SlotLaunchModeSeg    = $null
        ExternalLauncherPanel = $null
        SlotLauncherPathBox  = $null
        SlotLauncherBrowseBtn = $null
        SlotLauncherArgsBox  = $null
        SlotTargetProcBox    = $null
        SlotLauncherTimeoutBox = $null
        SlotRequireEnhancedCheck = $null
        SlotRestoreNativeBtn = $null
        SlotValidateLauncherBtn = $null
        SlotLauncherHint     = $null
        GetSlotEditorLaunchMode = $null
        SetSlotEditorLaunchMode = $null
        SlotNameBox          = $null
        SlotExeBox           = $null
        SlotWorkDirBox       = $null
        SlotArgsBox          = $null
        SlotProcBox          = $null
        SlotClassBox         = $null
        SlotKeywordsBox      = $null
        SlotBrowseBtn        = $null
        SlotCloseOnExitCheck = $null
        SlotShortcutCheck    = $null
        SlotGhostCheck       = $null
        SlotWatchCheck       = $null
        WebWatchCheck        = $null
        SlotCaptureBtn       = $null
        SlotCaptureList      = $null
        CaptureItems         = @()
        CaptureWindowSource  = $null
        WebNameBox           = $null
        WebUrlBox            = $null
        WebProfileDirText    = $null
        SlotSaveBtn          = $null
        LoadSlotEditor       = $null
        SelectEditSlot       = $null
        SaveSlotEditor       = $null
        ApplySlotPatch       = $null
        GetSlotEditorAppType = $null
        SetSlotEditorAppType = $null
        RefreshSlotEditorButtons = $null
        RefreshSlotProfileDirText = $null
        RefreshCaptureList   = $null
    }

    $ctx.Pages = @(
        $win.FindName('PageGeneral'),
        $win.FindName('PageLayout'),
        $win.FindName('PageAppearance'),
        $win.FindName('PageHotkeys'),
        $win.FindName('PageDiagnostics')
    )
    $ctx.Shell = $win.FindName('Shell')
    $ctx.Scroller = $win.FindName('Scroller')
    $ctx.NavPanel = $win.FindName('NavPanel')
    $ctx.TitleBar = $win.FindName('TitleBar')
    $ctx.SearchShell = $win.FindName('SearchShell')
    $ctx.SearchBox = $win.FindName('TxtSearch')
    $ctx.SearchHint = $win.FindName('TxtSearchHint')
    $ctx.PageTitleText = $win.FindName('TxtPageTitle')
    $ctx.NavList = $win.FindName('NavList')
    $ctx.TxtNavHint = $win.FindName('TxtNavHint')
    $ctx.PageTitleGlyph = $win.FindName('TxtGlyph')
    $ctx.TitleText = $win.FindName('TxtTitle')
    $ctx.SubTitleText = $win.FindName('TxtSub')

    $ctx.Skin += @{ Role = 'ShellBg'; El = $ctx.Shell }
    $ctx.Skin += @{ Role = 'PanelBg'; El = $ctx.NavPanel }
    $ctx.Skin += @{ Role = 'PanelBg'; El = $ctx.SearchShell }

    # ── 防抖持久化 + 即时生效 ─────────────────────────────
    $ctx.Persist = {
        if ($ctx.NoPersist) { return }
        if ($null -ne $ctx.SaveTimer) { $ctx.SaveTimer.Stop() }
        if ($null -eq $ctx.SaveTimer) {
            $saveTimer = New-Object System.Windows.Threading.DispatcherTimer
            $saveTimer.Interval = [TimeSpan]::FromMilliseconds(220)
            $saveTimer.Tag = $ctx
            $saveTimer.Add_Tick({
                param($s, $e)
                $s.Stop()
                $c = $s.Tag
                if ($null -eq $c) { return }
                try {
                    $saved = Save-WorkbenchConfig -Config $c.Config -Path $c.ConfigPath
                    $c.Config = $saved
                    if ($null -ne $c.State) { $c.State.Config = $saved }
                } catch { }
            })
            $ctx.SaveTimer = $saveTimer
        }
        $ctx.SaveTimer.Start()
    }.GetNewClosure()

    $ctx.ApplyAll = {
        try {
            if ($null -ne $ctx.State) {
                $ctx.State.Config = $ctx.Config
                if ($null -ne $ctx.State.ApplyAlignAndLink) { [void](& $ctx.State.ApplyAlignAndLink $false $null $null) }
                elseif ($null -ne $ctx.State.RefreshBarUI) { & $ctx.State.RefreshBarUI }
            }
        } catch { }
    }.GetNewClosure()

    $ctx.RequestApply = {
        if ($null -ne $ctx.LiveTimer) { $ctx.LiveTimer.Stop() }
        if ($null -eq $ctx.LiveTimer) {
            $liveTimer = New-Object System.Windows.Threading.DispatcherTimer
            $liveTimer.Interval = [TimeSpan]::FromMilliseconds(140)
            $liveTimer.Tag = $ctx
            $liveTimer.Add_Tick({
                param($s, $e)
                $s.Stop()
                $c = $s.Tag
                if ($null -eq $c) { return }
                & $c.ApplyAll
            })
            $ctx.LiveTimer = $liveTimer
        }
        $ctx.LiveTimer.Start()
    }.GetNewClosure()

    # ── 关窗收口：先把还在跑的防抖写入同步刷盘，再停掉全部计时器 ──────
    # 关窗时用户最后 220ms 内的输入（显示名 / Webhook URL / 其它防抖字段）不能丢。
    $ctx.FlushAndStopTimers = {
        $pending = $false
        foreach ($tm in @($ctx.SaveTimer, $ctx.NameTimer, $ctx.HookUrlTimer)) {
            if ($null -ne $tm -and [bool]$tm.IsEnabled) { $pending = $true }
        }
        if ($pending) {
            $prevSuppress = [bool]$ctx.Suppress
            $ctx.Suppress = $true
            try {
                # 允许清空：空名会由 Resolve-AppDisplayName 回落成默认名（用户可借清空恢复默认）
                if ($null -ne $ctx.NameBox) {
                    $ctx.Config.AppDisplayName = Resolve-AppDisplayName -Value ([string]$ctx.NameBox.Text)
                }
                if ($null -ne $ctx.WebhookBox) {
                    $ctx.Config.WebhookUrl = ([string]$ctx.WebhookBox.Text).Trim()
                }
                if (-not [bool]$ctx.NoPersist) {
                    $saved = Save-WorkbenchConfig -Config $ctx.Config -Path $ctx.ConfigPath
                    $ctx.Config = $saved
                    if ($null -ne $ctx.State) { $ctx.State.Config = $saved }
                    if ($null -ne $ctx.State -and $null -ne $ctx.State.ApplyDisplayName) { try { & $ctx.State.ApplyDisplayName } catch { } }
                }
            } catch { } finally {
                $ctx.Suppress = $prevSuppress
            }
        }
        foreach ($name in @('SaveTimer', 'NameTimer', 'HookUrlTimer', 'WebhookTestTimer', 'LiveTimer', 'DiagTimer')) {
            $tm = $ctx[$name]
            if ($null -ne $tm) { try { $tm.Stop() } catch { } }
        }
        # 残留的异步 webhook 测试任务安全收尾，避免关窗后后台线程悬空
        if ($null -ne $ctx.WebhookTestJob) {
            try {
                $jb = $ctx.WebhookTestJob
                # 已完成：拿回结果后同步释放；未完成：先异步中止再甩线程池，关窗路径绝不等待
                if ([bool]$jb.Handle.IsCompleted) {
                    try { [void]$jb.PowerShell.EndInvoke($jb.Handle) } catch { }
                    try { $jb.PowerShell.Dispose() } catch { }
                } else {
                    try { [void]$jb.PowerShell.BeginStop($null, $null) } catch { }
                    try { [Workbench.Native.Win32Api]::DisposeOnThreadPool($jb.PowerShell) } catch { }
                }
            } catch { }
            $ctx.WebhookTestJob = $null
        }
        return $pending
    }.GetNewClosure()
    # ── 分段控件配色刷新 ─────────────────────────────────
    $ctx.RefreshSegState = {
        param([string]$GroupName)
        if (-not $ctx.Segs.ContainsKey($GroupName)) { return }
        $seg = $ctx.Segs[$GroupName]
        $idleBg = New-SettingsBrush (Get-SettingsHexTint -Hex $ctx.Theme.CardBg -Delta 6)
        foreach ($rb in @($seg.Items)) {
            if ([bool]$rb.IsChecked) {
                $rb.Background = New-SettingsBrush $ctx.Theme.Accent
                $rb.BorderBrush = New-SettingsBrush $ctx.Theme.Accent
                $rb.Foreground = New-SettingsBrush '#FFFFFF'
                $rb.FontWeight = [System.Windows.FontWeights]::SemiBold
            } else {
                $rb.Background = $idleBg
                $rb.BorderBrush = New-SettingsBrush $ctx.Theme.CardBorder
                $rb.Foreground = New-SettingsBrush $ctx.Theme.TextSecondary
                $rb.FontWeight = [System.Windows.FontWeights]::Normal
            }
        }
    }.GetNewClosure()

    $ctx.RefreshAllSegs = {
        foreach ($k in @($ctx.Segs.Keys)) { & $ctx.RefreshSegState $k }
    }.GetNewClosure()

    # ── 极简滚动条配色（随主题动态更新 3 个画刷资源）───────
    $ctx.ApplyScrollBarTheme = {
        try {
            $th = if ($null -ne $ctx.Theme) { $ctx.Theme } else { Get-WorkbenchThemePreset -Name 'DeepCharcoal' }
            $cardHex = [string]$th.CardBg
            $borderHex = [string]$th.CardBorder
            $accentHex = [string]$th.Accent

            # 按卡片底色亮度判断深色/浅色主题：深色提亮灰蓝，浅色压暗成柔和浅灰
            $lum = 0.15
            try {
                $c = [System.Windows.Media.ColorConverter]::ConvertFromString($cardHex)
                $lum = ((0.299 * [double]$c.R) + (0.587 * [double]$c.G) + (0.114 * [double]$c.B)) / 255.0
            } catch { $lum = 0.15 }
            $isLight = ($lum -gt 0.55)
            $thumbDelta = if ($isLight) { -34 } else { 26 }
            $hoverDelta = if ($isLight) { -52 } else { 46 }

            $thumbHex = Get-SettingsHexTint -Hex $borderHex -Delta $thumbDelta
            $hoverHex = Get-SettingsHexTint -Hex $borderHex -Delta $hoverDelta

            if ($null -ne $ctx.Window) {
                # 必须解包成真实 Brush 再塞进资源字典，否则 PSObject 包装会让 DynamicResource 转换失败
                $thumbBrush = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $thumbHex)
                $hoverBrush = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $hoverHex)
                $dragBrush = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $accentHex)
                $ctx.Window.Resources['ScrollThumbBrush'] = $thumbBrush
                $ctx.Window.Resources['ScrollThumbHoverBrush'] = $hoverBrush
                $ctx.Window.Resources['ScrollThumbDragBrush'] = $dragBrush

                # 勾选框三色：未勾选=贴近卡片底的深面 + 明显描边，勾选=主题色实心 + 亮对勾
                $checkFaceHex = Get-SettingsHexTint -Hex $cardHex -Delta $(if ($isLight) { -18 } else { -7 })
                $checkBorderHex = Get-SettingsHexTint -Hex $borderHex -Delta $(if ($isLight) { -46 } else { 52 })
                $ctx.Window.Resources['SettingCheckFaceBrush'] = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $checkFaceHex)
                $ctx.Window.Resources['SettingCheckBorderBrush'] = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $checkBorderHex)
                $ctx.Window.Resources['SettingAccentBrush'] = [System.Windows.Media.SolidColorBrush](New-SettingsBrush $accentHex)
            }
            $ctx.ScrollThumbHex = $thumbHex
            $ctx.ScrollThumbHoverHex = $hoverHex
            $ctx.ScrollThumbDragHex = $accentHex
        } catch { }
    }.GetNewClosure()

    # ── 主题应用（设置窗自身 + 顶栏 + 舞台）───────────────
    $ctx.ApplySettingsTheme = {
        $th = $ctx.Theme
        $ctx.Shell.Background = New-SettingsBrush $th.CardBg
        $ctx.Shell.BorderBrush = New-SettingsBrush $th.CardBorder
        $ctx.NavPanel.Background = New-SettingsBrush (Get-SettingsHexTint -Hex $th.CardBg -Delta -4)
        $ctx.SearchShell.Background = New-SettingsBrush (Get-SettingsHexTint -Hex $th.CardBg -Delta 8)
        $ctx.SearchShell.BorderBrush = New-SettingsBrush $th.CardBorder
        $ctx.SearchBox.Foreground = New-SettingsBrush $th.TextPrimary
        $ctx.TitleText.Foreground = New-SettingsBrush $th.TextPrimary
        $ctx.PageTitleText.Foreground = New-SettingsBrush $th.TextPrimary
        $ctx.PageTitleGlyph.Foreground = New-SettingsBrush $th.Accent
        & $ctx.ApplyScrollBarTheme

        foreach ($s in @($ctx.Skin)) {
            $el = $s.El
            switch ($s.Role) {
                'Card' {
                    $el.Background = New-SettingsBrush $th.CardBg
                    $el.BorderBrush = New-SettingsBrush $th.CardBorder
                }
                'TextPrimary' { $el.Foreground = New-SettingsBrush $th.TextPrimary }
                'TextSecondary' { $el.Foreground = New-SettingsBrush $th.TextSecondary }
                'AccentText' { $el.Foreground = New-SettingsBrush $th.Accent }
            }
        }

        for ($i = 0; $i -lt @($ctx.NavButtons).Count; $i++) {
            $nb = $ctx.NavButtons[$i]
            if ($i -eq $ctx.ActivePage) {
                $nb.Background = New-SettingsBrush $th.Accent 0.18
                $nb.Foreground = New-SettingsBrush $th.TextPrimary
                $nb.FontWeight = [System.Windows.FontWeights]::SemiBold
            } else {
                $nb.Background = [System.Windows.Media.Brushes]::Transparent
                $nb.Foreground = New-SettingsBrush $th.TextSecondary
                $nb.FontWeight = [System.Windows.FontWeights]::Normal
            }
        }

        foreach ($sl in @($ctx.Sliders)) {
            $sl.Fill.Background = New-SettingsBrush $th.Accent
            $sl.Thumb.Background = New-SettingsBrush $th.Accent
            $sl.Thumb.BorderBrush = New-SettingsBrush (Get-SettingsHexTint -Hex $th.CardBg -Delta 30)
            $sl.Track.Background = New-SettingsBrush (Get-SettingsHexTint -Hex $th.CardBorder -Delta 8)
            $sl.ValueText.Foreground = New-SettingsBrush $th.Accent
        }

        & $ctx.RefreshAllSegs
        & $ctx.RefreshThemeCards
        & $ctx.RefreshSceneCards
        & $ctx.RefreshAvatarSlots
    }.GetNewClosure()

    $ctx.PushThemeToWorkbench = {
        if ($null -eq $ctx.State) { return }
        try {
            if ($null -ne $ctx.State.ApplyTheme) { & $ctx.State.ApplyTheme }
        } catch { }
    }.GetNewClosure()

    # ── 分页 ─────────────────────────────────────────────
    $ctx.SelectPage = {
        param([int]$Index)
        if ($Index -lt 0 -or $Index -ge @($ctx.Pages).Count) { return }
        $ctx.ActivePage = $Index
        for ($i = 0; $i -lt @($ctx.Pages).Count; $i++) {
            $ctx.Pages[$i].Visibility = if ($i -eq $Index) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
        $ctx.PageTitleText.Text = [string]$ctx.NavKeys[$Index]
        $th = $ctx.Theme
        for ($i = 0; $i -lt @($ctx.NavButtons).Count; $i++) {
            $nb = $ctx.NavButtons[$i]
            if ($i -eq $Index) {
                $nb.Background = New-SettingsBrush $th.Accent 0.18
                $nb.Foreground = New-SettingsBrush $th.TextPrimary
                $nb.FontWeight = [System.Windows.FontWeights]::SemiBold
            } else {
                $nb.Background = [System.Windows.Media.Brushes]::Transparent
                $nb.Foreground = New-SettingsBrush $th.TextSecondary
                $nb.FontWeight = [System.Windows.FontWeights]::Normal
            }
        }
        $ctx.SearchBox.Focus() | Out-Null
        # 换页必须回到顶部：否则沿用上一页的滚动偏移，首张卡片会被视口顶边切掉圆角（顶部裁边）
        try { if ($null -ne $ctx.Scroller) { $ctx.Scroller.ScrollToTop() } } catch { }
    }.GetNewClosure()

    # ── 搜索过滤 / 高亮 ──────────────────────────────────
    $ctx.ApplySearch = {
        param([string]$Query)
        $q = [string]$Query
        $ctx.SearchText = $q
        $ctx.SearchHint.Visibility = if ([string]::IsNullOrWhiteSpace($q)) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        $cards = @($ctx.SearchCards)
        if ([string]::IsNullOrWhiteSpace($q)) {
            foreach ($c in $cards) {
                $c.Border.Visibility = [System.Windows.Visibility]::Visible
                $c.Border.BorderBrush = New-SettingsBrush $ctx.Theme.CardBorder
            }
            $ctx.TxtNavHint.Text = ''
            return
        }
        $firstHitPage = -1
        $hits = 0
        foreach ($c in $cards) {
            $hit = $false
            if (-not [string]::IsNullOrWhiteSpace([string]$c.Keywords) -and [string]$c.Keywords -match [regex]::Escape($q)) { $hit = $true }
            if ($hit) {
                $hits++
                $c.Border.Visibility = [System.Windows.Visibility]::Visible
                $c.Border.BorderBrush = New-SettingsBrush $ctx.Theme.Accent
                if ($firstHitPage -lt 0) { $firstHitPage = [int]$c.Page }
            } else {
                $c.Border.Visibility = [System.Windows.Visibility]::Collapsed
            }
        }
        if ($firstHitPage -ge 0) { & $ctx.SelectPage $firstHitPage }
        $ctx.TxtNavHint.Text = if ($hits -gt 0) { "匹配 $hits 项设置" } else { '未找到匹配项' }
        $ctx.PageTitleText.Text = if ($hits -gt 0) { "搜索：$q" } else { '未找到匹配项' }
    }.GetNewClosure()

    $ctx.ApplySearchHandler = {
        param($s, $e)
        & $ctx.ApplySearch ([string]$s.Text)
    }.GetNewClosure()

    # ── 布局场景卡片 ─────────────────────────────────────
    $ctx.RefreshSceneCards = {
        if ($null -eq $ctx.State) { return }
        $th = $ctx.Theme
        foreach ($sc in @($ctx.SceneCards)) {
            if ([string]$sc.Mode -eq [string]$ctx.Config.Mode) {
                $sc.Btn.BorderBrush = New-SettingsBrush $th.Accent
                $sc.Btn.BorderThickness = New-Object System.Windows.Thickness(1.6)
                $sc.Btn.Background = New-SettingsBrush $th.Accent 0.16
            } else {
                $sc.Btn.BorderBrush = New-SettingsBrush $th.CardBorder
                $sc.Btn.BorderThickness = New-Object System.Windows.Thickness(1)
                $sc.Btn.Background = New-SettingsBrush (Get-SettingsHexTint -Hex $th.CardBg -Delta 6)
            }
        }
    }.GetNewClosure()

    $ctx.SetMode = {
        param([string]$Mode)
        if ([string]::IsNullOrWhiteSpace($Mode)) { return }
        # 统一规范名后白名单校验：三格布局（1+2 / 1×3）同样可从设置页切换
        $canonMode = Get-LayoutModeCanonical -Mode $Mode
        if ($canonMode -notin @('Grid2x2', 'Focus1Plus2', 'Split1x2', 'Triple1Plus2', 'Triple1x3')) { return }
        $Mode = $canonMode
        if ($null -ne $ctx.State -and $null -ne $ctx.State.ModeHiddenHwnds -and @($ctx.State.ModeHiddenHwnds).Count -gt 0) {
            try { [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($ctx.State.ModeHiddenHwnds)); $ctx.State.ModeHiddenHwnds = @() } catch { }
        }
        $ctx.Config.Mode = $Mode
        if ($null -ne $ctx.State) { $ctx.State.Config = $ctx.Config }
        & $ctx.Persist
        & $ctx.RefreshSceneCards
        & $ctx.ApplyAll
    }.GetNewClosure()

    # ── 主题卡片 ─────────────────────────────────────────
    $ctx.RefreshThemeCards = {
        $th = $ctx.Theme
        foreach ($tc in @($ctx.ThemeCards)) {
            if ([string]$tc.Name -eq [string]$ctx.Config.ThemeName) {
                $tc.Border.BorderBrush = New-SettingsBrush $th.Accent
                $tc.Border.BorderThickness = New-Object System.Windows.Thickness(1.6)
                $tc.Border.Background = New-SettingsBrush $th.Accent 0.14
            } else {
                $tc.Border.BorderBrush = New-SettingsBrush $th.CardBorder
                $tc.Border.BorderThickness = New-Object System.Windows.Thickness(1)
                $tc.Border.Background = New-SettingsBrush (Get-SettingsHexTint -Hex $th.CardBg -Delta 4)
            }
        }
    }.GetNewClosure()

    $ctx.PickTheme = {
        param([string]$Name)
        $preset = Get-WorkbenchThemePreset -Name $Name
        $ctx.Theme = $preset
        $ctx.Config.ThemeName = [string]$preset.Name
        $ctx.Config.BackdropColor = [string]$preset.StageBg
        if ($null -ne $ctx.State) { $ctx.State.Config = $ctx.Config }
        & $ctx.Persist
        & $ctx.ApplySettingsTheme
        & $ctx.PushThemeToWorkbench
    }.GetNewClosure()

    # ── 头像槽位 ─────────────────────────────────────────
    $ctx.RefreshAvatarSlots = {
        if ($null -eq $ctx.State) { return }
        $order = @(Get-ActiveSlotOrder -Config $ctx.Config)
        for ($i = 0; $i -lt @($ctx.AvatarSlots).Count; $i++) {
            $slot = $ctx.AvatarSlots[$i]
            $tid = if ($i -lt $order.Count) { [string]$order[$i] } else { '' }
            $slot.ToolId = $tid
            $tool = $null
            if (-not [string]::IsNullOrWhiteSpace($tid) -and $ctx.Config.Tools.PSObject.Properties[$tid]) { $tool = $ctx.Config.Tools.$tid }
            $dName = if ($null -ne $tool) { [string]$tool.DisplayName } else { $tid }
            $accent = if ($null -ne $tool -and -not [string]::IsNullOrWhiteSpace([string]$tool.AccentColor)) { [string]$tool.AccentColor } else { '#3B82F6' }
            $slot.NameText.Text = ('{0}. {1}' -f ($i + 1), $dName)
            $slot.NameText.Foreground = New-SettingsBrush $ctx.Theme.TextPrimary

            $imgPath = ''
            if (-not [string]::IsNullOrWhiteSpace($tid)) {
                $imgPath = Resolve-StageAvatarPath -AvatarsDir $ctx.AvatarsDir -ToolId $tid -SlotIndex $i
            }
            $imgBrush = $null
            if (-not [string]::IsNullOrWhiteSpace($imgPath)) { $imgBrush = Load-StageAvatarImageBrush -ImagePath $imgPath }
            if ($null -ne $imgBrush) {
                $slot.Preview.Background = $imgBrush
                $slot.Monogram.Visibility = [System.Windows.Visibility]::Collapsed
                $slot.HintText.Text = [System.IO.Path]::GetFileName($imgPath)
            } else {
                $slot.Preview.Background = New-StageFallbackAvatarBrush -AccentColor $accent
                $mono = if (-not [string]::IsNullOrWhiteSpace($dName)) { $dName.Substring(0, 1).ToUpperInvariant() } else { '?' }
                $slot.Monogram.Text = $mono
                $slot.Monogram.Visibility = [System.Windows.Visibility]::Visible
                $slot.HintText.Text = '默认徽章'
            }
            $slot.HintText.Foreground = New-SettingsBrush $ctx.Theme.TextSecondary
            $slot.ChangeBtn.Tag = $tid
            $slot.ResetBtn.Tag = $tid
        }
    }.GetNewClosure()

    $ctx.ReloadStage = {
        if ($null -ne $ctx.State -and $null -ne $ctx.State.StageBackdrop) {
            try { Reload-StageAvatars -StageCtx $ctx.State.StageBackdrop } catch { }
        }
        & $ctx.RefreshAvatarSlots
    }.GetNewClosure()

    $ctx.ChangeAvatar = {
        param([string]$ToolId)
        if ([string]::IsNullOrWhiteSpace($ToolId)) { return }
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = '选择头像图片'
        $dlg.Filter = '图片文件 (*.png;*.jpg;*.jpeg)|*.png;*.jpg;*.jpeg'
        $dlg.CheckFileExists = $true
        $ok = $dlg.ShowDialog($ctx.Window)
        if (-not $ok) { return }
        try {
            if (-not (Test-Path -LiteralPath $ctx.AvatarsDir)) { New-Item -ItemType Directory -Path $ctx.AvatarsDir -Force | Out-Null }
            $ext = [System.IO.Path]::GetExtension($dlg.FileName).ToLowerInvariant()
            if ($ext -notin @('.png', '.jpg', '.jpeg')) { $ext = '.png' }
            foreach ($e2 in @('.png', '.jpg', '.jpeg', '.webp')) {
                $stale = Join-Path $ctx.AvatarsDir ($ToolId + $e2)
                if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force -ErrorAction SilentlyContinue }
            }
            $dest = Join-Path $ctx.AvatarsDir ($ToolId + $ext)
            $bytes = [System.IO.File]::ReadAllBytes($dlg.FileName)
            [System.IO.File]::WriteAllBytes($dest, $bytes)
            & $ctx.ReloadStage
        } catch {
            try { $ctx.Window.Title = '设置中心（头像更换失败）' } catch { }
        }
    }.GetNewClosure()

    $ctx.RestoreAvatar = {
        param([string]$ToolId)
        if ([string]::IsNullOrWhiteSpace($ToolId)) { return }
        foreach ($e2 in @('.png', '.jpg', '.jpeg', '.webp')) {
            $stale = Join-Path $ctx.AvatarsDir ($ToolId + $e2)
            if (Test-Path -LiteralPath $stale) { Remove-Item -LiteralPath $stale -Force -ErrorAction SilentlyContinue }
        }
        & $ctx.ReloadStage
    }.GetNewClosure()

    # ═════════════════ 页面 1：通用 ═════════════════
    $p0 = $ctx.Pages[0]
    $cardName = New-SettingsCard -Ctx $ctx -Parent $p0 -Title '名称与标识' -Keywords '名称 显示名 标题 AppDisplayName Agent工作台 工作台'
    $cardName.Page = 0
    $rowName = New-SettingsRow -Ctx $ctx -Card $cardName -Label 'Agent工作台显示名称' -Hint '显示在顶栏、设置窗口标题与托盘悬停'
    $nameBox = New-Object System.Windows.Controls.TextBox
    $nameBox.Text = (Get-WorkbenchDisplayName -Config $ctx.Config)
    $nameBox.Width = 200
    $nameBox.Height = 26
    $nameBox.Padding = New-Object System.Windows.Thickness(7, 3, 7, 3)
    $nameBox.FontSize = 11.5
    $nameBox.VerticalContentAlignment = [System.Windows.VerticalAlignment]::Center
    $nameBox.Background = New-SettingsBrush '#131722'
    $nameBox.Foreground = New-SettingsBrush '#E5E7EB'
    $nameBox.BorderBrush = New-SettingsBrush '#374151'
    $nameBox.CaretBrush = New-SettingsBrush '#93C5FD'
    $nameBox.Tag = 'AppDisplayNameInput'
    [void]$rowName.Host.Children.Add($nameBox)
    $ctx.NameBox = $nameBox
    $ctx.NameTimer = $null
    $nameBox.Add_TextChanged({
        param($s, $e)
        if ([bool]$ctx.Suppress) { return }
        if ($null -eq $ctx.NameTimer) {
            $tName = New-Object System.Windows.Threading.DispatcherTimer
            $tName.Interval = [TimeSpan]::FromMilliseconds(220)
            $tName.Tag = $ctx
            $tName.Add_Tick({
                param($ts, $te)
                $ts.Stop()
                $c = $ts.Tag
                if ($null -eq $c -or $null -eq $c.NameBox) { return }
                $resolved = Resolve-AppDisplayName -Value ([string]$c.NameBox.Text)
                $c.Config.AppDisplayName = $resolved
                if ($null -ne $c.State -and $null -ne $c.State.Config) { $c.State.Config.AppDisplayName = $resolved }
                & $c.Persist
                if ($null -ne $c.State -and $null -ne $c.State.ApplyDisplayName) {
                    & $c.State.ApplyDisplayName
                    try { $c.Window.Title = ('设置中心 - ' + $resolved) } catch { }
                }
            }.GetNewClosure())
            $ctx.NameTimer = $tName
        }
        $ctx.NameTimer.Stop()
        $ctx.NameTimer.Start()
    }.GetNewClosure())

    $cardScene = New-SettingsCard -Ctx $ctx -Parent $p0 -Title '布局场景' -Keywords '布局 场景 四宫格 1大2 双开 三格 模式 Grid2x2 Focus1Plus2 Split1x2 Triple1Plus2 Triple1x3'
    $cardScene.Page = 0
    $sceneGrid = New-Object System.Windows.Controls.Primitives.UniformGrid
    $sceneGrid.Columns = 3
    $sceneGrid.Margin = New-Object System.Windows.Thickness(0, 0, -8, 0)
    [void]$cardScene.Body.Children.Add($sceneGrid)

    $ctx.SceneCards = @()
    $scenes = @(
        @{ Mode = 'Grid2x2'; Title = '2×2 四宫格'; Sub = '四等分平铺，全窗同时在线' },
        @{ Mode = 'Focus1Plus2'; Title = '1大2 专注'; Sub = '左主格 + 右侧上下两格' },
        @{ Mode = 'Split1x2'; Title = '5:5 双开'; Sub = '左右各半，其余自动收起' },
        @{ Mode = 'Triple1Plus2'; Title = '1+2 左主右副'; Sub = '左主格 + 右侧上下两格' },
        @{ Mode = 'Triple1x3'; Title = '1×3 三竖列'; Sub = '三列等宽并排，第 4 格收起' }
    )
    foreach ($sc in $scenes) {
        $btn = New-Object System.Windows.Controls.Button
        $btn.Style = $ctx.Window.FindResource('SceneCard')
        $btn.Tag = [string]$sc.Mode
        $stack = New-Object System.Windows.Controls.StackPanel
        $t1 = New-SettingsText -Text ([string]$sc.Title) -Size 12 -Color $ctx.Theme.TextPrimary -Weight 'SemiBold' -Role 'TextPrimary'
        $t2 = New-SettingsText -Text ([string]$sc.Sub) -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
        $t2.Margin = New-Object System.Windows.Thickness(0, 4, 0, 0)
        [void]$stack.Children.Add($t1)
        [void]$stack.Children.Add($t2)
        $btn.Content = $stack
        $btn.Add_Click({
            param($s, $e)
            & $ctx.SetMode ([string]$s.Tag)
        }.GetNewClosure())
        [void]$sceneGrid.Children.Add($btn)
        $ctx.SceneCards += @{ Mode = [string]$sc.Mode; Btn = $btn }
    }

    # ── 槽位软件配置编辑器（替换软件 / 独立网页应用 / 一键抓取窗口）──
    # 全部控件真实挂到卡片 Body 上；切换槽位/切换类型/窗口加载期间只回填表单，绝不触发 Persist。
    $ctx.EditSlotId = 'antigravity'
    $ctx.SlotToolIds = @(Get-ConfigToolIds -Config $ctx.Config)

    # 全部槽位按钮的高亮 + 文案（当前编辑对象用强调色实心高亮）
    $ctx.RefreshSlotEditorButtons = {
        $ids = @(Get-ConfigToolIds -Config $ctx.Config)
        for ($i = 0; $i -lt $ids.Count; $i++) {
            $tid = [string]$ids[$i]
            if (-not $ctx.EditSlotButtons.ContainsKey($tid)) { continue }
            $btn = $ctx.EditSlotButtons[$tid]
            $shown = $tid
            if ($ctx.Config.Tools.PSObject.Properties[$tid]) {
                $shown = Get-SlotFieldText -Tool $ctx.Config.Tools.$tid -Name 'DisplayName'
                if ([string]::IsNullOrWhiteSpace($shown)) { $shown = $tid }
            }
            $btn.Content = ('{0}·{1}' -f ($i + 1), $shown)
            if ([string]$tid -eq [string]$ctx.EditSlotId) {
                $btn.Background = New-SettingsBrush $ctx.Theme.Accent
                $btn.BorderBrush = New-SettingsBrush $ctx.Theme.Accent
                $btn.Foreground = New-SettingsBrush '#FFFFFF'
                $btn.FontWeight = [System.Windows.FontWeights]::SemiBold
            } else {
                $btn.Background = New-SettingsBrush '#1E2333'
                $btn.BorderBrush = New-SettingsBrush '#2A324D'
                $btn.Foreground = New-SettingsBrush '#E5E7EB'
                $btn.FontWeight = [System.Windows.FontWeights]::Normal
            }
        }
    }.GetNewClosure()

    # 只读展示该槽位将使用的隔离浏览器目录（gemini 红线：永远是 edge-gemini-profile）
    $ctx.RefreshSlotProfileDirText = {
        if ($null -eq $ctx.WebProfileDirText) { return }
        $tid = [string]$ctx.EditSlotId
        if ([string]::IsNullOrWhiteSpace($tid)) { $tid = 'antigravity' }
        $dir = Get-SlotIsolatedProfileDir -Config $ctx.Config -ToolId $tid
        $tail = if ($tid -eq 'gemini') { '（Gemini 专属目录，保留登录态，不会被其它槽位抢占）' } else { '（该槽位独占的 Edge 数据目录，不影响日常浏览器）' }
        $ctx.WebProfileDirText.Text = ('隔离目录：{0}{1}' -f $dir, $tail)
    }.GetNewClosure()

    # 面板显隐（纯 UI，不落盘、不改 config）
    $ctx.SetSlotEditorAppType = {
        param([string]$AppType)
        $isWeb = ([string]$AppType -eq 'WebApp')
        if ($null -ne $ctx.DesktopPanel) {
            $ctx.DesktopPanel.Visibility = if ($isWeb) { [System.Windows.Visibility]::Collapsed } else { [System.Windows.Visibility]::Visible }
        }
        if ($null -ne $ctx.WebPanel) {
            $ctx.WebPanel.Visibility = if ($isWeb) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
        if ($isWeb -and $null -ne $ctx.WebNameBox -and $null -ne $ctx.SlotNameBox) {
            if ([string]::IsNullOrWhiteSpace([string]$ctx.WebNameBox.Text)) { $ctx.WebNameBox.Text = [string]$ctx.SlotNameBox.Text }
        }
        if (-not $isWeb -and $null -ne $ctx.WebNameBox -and $null -ne $ctx.SlotNameBox) {
            if ([string]::IsNullOrWhiteSpace([string]$ctx.SlotNameBox.Text)) { $ctx.SlotNameBox.Text = [string]$ctx.WebNameBox.Text }
        }
        & $ctx.RefreshSlotProfileDirText
    }.GetNewClosure()

    # 以真实 RadioButton 的勾选态为准，避免影子变量与 UI 脱节
    $ctx.GetSlotEditorAppType = {
        if (-not $ctx.Segs.ContainsKey('SlotAppType')) { return 'Desktop' }
        foreach ($rb in @($ctx.Segs['SlotAppType'].Items)) {
            if ([bool]$rb.IsChecked) { return [string]$rb.Tag }
        }
        return 'Desktop'
    }.GetNewClosure()

    $ctx.GetSlotEditorLaunchMode = {
        if (-not $ctx.Segs.ContainsKey('SlotLaunchMode')) { return 'Native' }
        foreach ($rb in @($ctx.Segs['SlotLaunchMode'].Items)) {
            if ([bool]$rb.IsChecked) { return (Resolve-ToolLaunchMode -Value ([string]$rb.Tag)) }
        }
        return 'Native'
    }.GetNewClosure()

    $ctx.SetSlotEditorLaunchMode = {
        param([string]$LaunchMode)
        $isExt = ((Resolve-ToolLaunchMode -Value $LaunchMode) -eq 'ExternalLauncher')
        if ($null -ne $ctx.ExternalLauncherPanel) {
            $ctx.ExternalLauncherPanel.Visibility = if ($isExt) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
        if ($isExt -and $null -ne $ctx.SlotLauncherPathBox -and [string]::IsNullOrWhiteSpace([string]$ctx.SlotLauncherPathBox.Text)) {
            $ctx.SlotLauncherPathBox.Text = '%LOCALAPPDATA%\Programs\Codex++\codex-plus-plus.exe'
        }
        if ($isExt -and $null -ne $ctx.SlotTargetProcBox -and [string]::IsNullOrWhiteSpace([string]$ctx.SlotTargetProcBox.Text) -and $null -ne $ctx.SlotProcBox) {
            $ctx.SlotTargetProcBox.Text = ([string]$ctx.SlotProcBox.Text).Trim()
        }
    }.GetNewClosure()

    # 回填：把槽位真实配置灌进真实控件（不写盘）
    $ctx.LoadSlotEditor = {
        param([string]$ToolId = '')
        $tid = [string]$ToolId
        if ([string]::IsNullOrWhiteSpace($tid)) { $tid = [string]$ctx.EditSlotId }
        if ([string]::IsNullOrWhiteSpace($tid)) { return $false }
        if (-not $ctx.Config.Tools.PSObject.Properties[$tid]) { return $false }
        $tool = $ctx.Config.Tools.$tid
        $ctx.EditSlotId = $tid
        $prevSuppress = [bool]$ctx.Suppress
        $ctx.Suppress = $true
        try {
            $disp = Get-SlotFieldText -Tool $tool -Name 'DisplayName'
            $appType = Get-SlotFieldText -Tool $tool -Name 'AppType'
            if ([string]::IsNullOrWhiteSpace($appType)) { $appType = if ($tid -eq 'gemini') { 'WebApp' } else { 'Desktop' } }
            $launchMode = Resolve-ToolLaunchMode -Value (Get-SlotFieldText -Tool $tool -Name 'LaunchMode')
            $launcherTimeout = 45000
            if ($tool.PSObject.Properties['LauncherTimeoutMs']) {
                try { $launcherTimeout = Clamp-IntRange -Value ([double]$tool.LauncherTimeoutMs) -Min 5000 -Max 180000 -Fallback 45000 } catch { $launcherTimeout = 45000 }
            }

            $ctx.SlotNameBox.Text = $disp
            $ctx.SlotExeBox.Text = Get-SlotFieldText -Tool $tool -Name 'ExePath'
            $ctx.SlotWorkDirBox.Text = Get-SlotFieldText -Tool $tool -Name 'WorkingDirectory'
            $ctx.SlotArgsBox.Text = Get-SlotFieldText -Tool $tool -Name 'Arguments'
            $ctx.SlotProcBox.Text = Get-SlotFieldText -Tool $tool -Name 'ProcessName'
            $ctx.SlotClassBox.Text = Get-SlotFieldText -Tool $tool -Name 'WindowClass'
            $ctx.SlotKeywordsBox.Text = Get-SlotFieldText -Tool $tool -Name 'TitleKeywords'
            $ctx.SlotCloseOnExitCheck.IsChecked = Get-SlotFieldBool -Tool $tool -Name 'CloseOnExit' -Default $true
            $ctx.SlotShortcutCheck.IsChecked = Get-SlotFieldBool -Tool $tool -Name 'LaunchViaShortcut' -Default $false
            $ctx.SlotGhostCheck.IsChecked = Get-SlotFieldBool -Tool $tool -Name 'AllowGhostProcessCleanup' -Default $false
            # WatchTasks 旧配置缺字段时按类型回落：Desktop=true / WebApp=false
            $watchDefault = ([string]$appType -ne 'WebApp')
            $watchOn = Get-SlotFieldBool -Tool $tool -Name 'WatchTasks' -Default $watchDefault
            $ctx.SlotWatchCheck.IsChecked = $watchOn
            $ctx.WebWatchCheck.IsChecked = $watchOn

            if ($null -ne $ctx.SlotLauncherPathBox) { $ctx.SlotLauncherPathBox.Text = Get-SlotFieldText -Tool $tool -Name 'LauncherPath' }
            if ($null -ne $ctx.SlotLauncherArgsBox) { $ctx.SlotLauncherArgsBox.Text = Get-SlotFieldText -Tool $tool -Name 'LauncherArguments' }
            if ($null -ne $ctx.SlotTargetProcBox) {
                $tpVal = Get-SlotFieldText -Tool $tool -Name 'TargetProcessName'
                $ctx.SlotTargetProcBox.Text = $tpVal
            }
            if ($null -ne $ctx.SlotLauncherTimeoutBox) { $ctx.SlotLauncherTimeoutBox.Text = [string]$launcherTimeout }
            if ($null -ne $ctx.SlotRequireEnhancedCheck) {
                $ctx.SlotRequireEnhancedCheck.IsChecked = Get-SlotFieldBool -Tool $tool -Name 'RequireEnhancedMode' -Default $false
            }
            if ($null -ne $ctx.SlotLauncherHint) {
                $ctx.SlotLauncherHint.Text = '支持环境变量（如 %LOCALAPPDATA%\Programs\Codex++\codex-plus-plus.exe），保留原始 ExePath 随时可切回原生启动。'
                $ctx.SlotLauncherHint.Foreground = New-SettingsBrush $ctx.Theme.TextSecondary
            }

            $ctx.WebNameBox.Text = $disp
            $ctx.WebUrlBox.Text = Get-SlotFieldText -Tool $tool -Name 'Url'

            if ($ctx.Segs.ContainsKey('SlotAppType')) {
                foreach ($rb in @($ctx.Segs['SlotAppType'].Items)) {
                    $rb.IsChecked = ([string]$rb.Tag -eq [string]$appType)
                }
                & $ctx.RefreshSegState 'SlotAppType'
            }
            if ($ctx.Segs.ContainsKey('SlotLaunchMode')) {
                foreach ($rb in @($ctx.Segs['SlotLaunchMode'].Items)) {
                    $rb.IsChecked = ([string]$rb.Tag -eq [string]$launchMode)
                }
                & $ctx.RefreshSegState 'SlotLaunchMode'
            }
            & $ctx.SetSlotEditorAppType $appType
            & $ctx.SetSlotEditorLaunchMode $launchMode
            $ctx.SlotCaptureList.SelectedIndex = -1
            & $ctx.RefreshSlotEditorButtons
            $typeLabel = if ([string]$appType -eq 'WebApp') { '独立网页应用' } elseif ($launchMode -eq 'ExternalLauncher') { '桌面软件 · 外部启动器' } else { '桌面软件 · 原生启动' }
            $ctx.SlotEditorStatus.Text = ('正在编辑 {0}：{1}（{2}）—— 未改动前不会写盘' -f $tid, $disp, $typeLabel)
            $ctx.SlotEditorStatus.Foreground = New-SettingsBrush $ctx.Theme.TextSecondary
        } finally {
            $ctx.Suppress = $prevSuppress
        }
        return $true
    }.GetNewClosure()

    $ctx.SelectEditSlot = {
        param([string]$ToolId)
        if ([string]::IsNullOrWhiteSpace($ToolId)) { return $false }
        if (-not $ctx.Config.Tools.PSObject.Properties[$ToolId]) { return $false }
        $ctx.EditSlotId = [string]$ToolId
        return (& $ctx.LoadSlotEditor $ToolId)
    }.GetNewClosure()

    # 落盘唯一入口：先同步内存配置，再走既有 Persist→Save→Merge 链路，最后 RequestApply 热刷新顶栏
    $ctx.ApplySlotPatch = {
        param([hashtable]$Patch)
        $tid = [string]$ctx.EditSlotId
        if ([string]::IsNullOrWhiteSpace($tid)) { return $false }
        if ($null -eq $Patch) { return $false }
        if (-not $ctx.Config.Tools.PSObject.Properties[$tid]) { return $false }
        $tool = $ctx.Config.Tools.$tid
        foreach ($k in @($Patch.Keys)) {
            $val = $Patch[$k]
            if ($tool.PSObject.Properties[$k]) { $tool.$k = $val }
            else { $tool | Add-Member -NotePropertyName $k -NotePropertyValue $val -Force }
            if ($null -ne $ctx.State -and $null -ne $ctx.State.Config -and $ctx.State.Config.Tools.PSObject.Properties[$tid]) {
                $stTool = $ctx.State.Config.Tools.$tid
                if ($stTool.PSObject.Properties[$k]) { $stTool.$k = $val }
                else { $stTool | Add-Member -NotePropertyName $k -NotePropertyValue $val -Force }
            }
        }
        & $ctx.Persist
        & $ctx.RequestApply
        return $true
    }.GetNewClosure()

    # 显式保存：从真实控件读取 → 校验 → 落盘 → 行内「已保存」
    $ctx.SaveSlotEditor = {
        $tid = [string]$ctx.EditSlotId
        if ([string]::IsNullOrWhiteSpace($tid) -or -not $ctx.Config.Tools.PSObject.Properties[$tid]) {
            $ctx.SlotEditorStatus.Text = '没有可保存的槽位'
            $ctx.SlotEditorStatus.Foreground = New-SettingsBrush '#F87171'
            return $false
        }
        $appType = & $ctx.GetSlotEditorAppType
        $isWeb = ([string]$appType -eq 'WebApp')

        $nameText = ''
        if ($isWeb) { $nameText = ([string]$ctx.WebNameBox.Text).Trim() } else { $nameText = ([string]$ctx.SlotNameBox.Text).Trim() }
        if ([string]::IsNullOrWhiteSpace($nameText)) {
            $ctx.SlotEditorStatus.Text = '显示名称不能为空，未保存'
            $ctx.SlotEditorStatus.Foreground = New-SettingsBrush '#F87171'
            return $false
        }

        $patch = @{ DisplayName = $nameText; AppType = [string]$appType }
        if ($isWeb) {
            $url = ([string]$ctx.WebUrlBox.Text).Trim()
            if ([string]::IsNullOrWhiteSpace($url) -or $url -notmatch '^(?i)https?://') {
                $ctx.SlotEditorStatus.Text = '网址必须以 http:// 或 https:// 开头，未保存'
                $ctx.SlotEditorStatus.Foreground = New-SettingsBrush '#F87171'
                return $false
            }
            $patch.Url = $url
            # 从「桌面软件」转成 WebApp 时，必须把浏览器身份与隔离参数补齐，
            # 否则上一次的 exe / --force-device-scale-factor / 旧 --app= 会继续干扰启动。
            $patch.ProcessName = 'msedge'
            $patch.ExePath = Resolve-EdgeExecutablePath -Fallback ([string]$ctx.Config.Tools.$tid.ExePath)
            $patch.Arguments = ''
            $patch.WorkingDirectory = ''
            $patch.WindowClass = ''
            $patch.TitleKeywords = ''
            $existingDir = Get-SlotFieldText -Tool $ctx.Config.Tools.$tid -Name 'IsolatedProfileDir'
            if ([string]::IsNullOrWhiteSpace($existingDir)) {
                $patch.IsolatedProfileDir = Get-SlotIsolatedProfileDir -Config $ctx.Config -ToolId $tid
            }
            $patch.LaunchViaShortcut = $false
            $patch.WatchTasks = [bool]$ctx.WebWatchCheck.IsChecked
            # 互斥字段：网页槽位不可能需要幽灵清理、ProxyGate 或外部启动器
            $patch.AllowGhostProcessCleanup = $false
            $patch.UseProxyGate = $false
            $patch.LaunchMode = 'Native'
            $patch.RequireEnhancedMode = $false
        } else {
            $launchMode = & $ctx.GetSlotEditorLaunchMode
            $lpText = if ($null -ne $ctx.SlotLauncherPathBox) { ([string]$ctx.SlotLauncherPathBox.Text).Trim() } else { '' }
            $laText = if ($null -ne $ctx.SlotLauncherArgsBox) { ([string]$ctx.SlotLauncherArgsBox.Text).Trim() } else { '' }
            $tpText = if ($null -ne $ctx.SlotTargetProcBox) { ([string]$ctx.SlotTargetProcBox.Text).Trim() } else { '' }
            $tmoVal = 45000
            if ($null -ne $ctx.SlotLauncherTimeoutBox -and -not [string]::IsNullOrWhiteSpace([string]$ctx.SlotLauncherTimeoutBox.Text)) {
                $parsedTmo = 0
                if ([int]::TryParse(([string]$ctx.SlotLauncherTimeoutBox.Text).Trim(), [ref]$parsedTmo)) {
                    $tmoVal = Clamp-IntRange -Value $parsedTmo -Min 5000 -Max 180000 -Fallback 45000
                } else {
                    $ctx.SlotEditorStatus.Text = '等待超时必须是整数毫秒（5000~180000），未保存'
                    $ctx.SlotEditorStatus.Foreground = New-SettingsBrush '#F87171'
                    return $false
                }
            }
            if ($launchMode -eq 'ExternalLauncher' -and [string]::IsNullOrWhiteSpace($lpText)) {
                $ctx.SlotEditorStatus.Text = '外部启动器模式下启动器路径不能为空，未保存'
                $ctx.SlotEditorStatus.Foreground = New-SettingsBrush '#F87171'
                return $false
            }
            $patch.ExePath = ([string]$ctx.SlotExeBox.Text).Trim()
            $patch.WorkingDirectory = ([string]$ctx.SlotWorkDirBox.Text).Trim()
            $patch.Arguments = ([string]$ctx.SlotArgsBox.Text).Trim()
            $patch.ProcessName = ([string]$ctx.SlotProcBox.Text).Trim()
            $patch.WindowClass = ([string]$ctx.SlotClassBox.Text).Trim()
            $patch.TitleKeywords = ([string]$ctx.SlotKeywordsBox.Text).Trim()
            $patch.CloseOnExit = [bool]$ctx.SlotCloseOnExitCheck.IsChecked
            $patch.LaunchViaShortcut = [bool]$ctx.SlotShortcutCheck.IsChecked
            $patch.AllowGhostProcessCleanup = [bool]$ctx.SlotGhostCheck.IsChecked
            $patch.WatchTasks = [bool]$ctx.SlotWatchCheck.IsChecked
            $patch.LaunchMode = $launchMode
            $patch.LauncherPath = $lpText
            $patch.LauncherArguments = $laText
            $patch.TargetProcessName = $tpText
            $patch.LauncherTimeoutMs = $tmoVal
            $patch.RequireEnhancedMode = if ($null -ne $ctx.SlotRequireEnhancedCheck) { [bool]$ctx.SlotRequireEnhancedCheck.IsChecked } else { $false }
            # 互斥字段：桌面槽位不继承旧的网址 / 隔离目录
            $patch.Url = ''
            $patch.IsolatedProfileDir = ''
        }

        $ok = & $ctx.ApplySlotPatch $patch
        if ($ok) {
            $ctx.SlotEditorStatus.Text = ('已保存 {0}：{1}（顶栏已热刷新；正在运行的旧软件不会被强杀）' -f $tid, $nameText)
            $ctx.SlotEditorStatus.Foreground = New-SettingsBrush '#34D399'
            & $ctx.RefreshSlotEditorButtons
            & $ctx.RefreshSlotProfileDirText
        } else {
            $ctx.SlotEditorStatus.Text = '保存失败：无法写入当前槽位'
            $ctx.SlotEditorStatus.Foreground = New-SettingsBrush '#F87171'
        }
        return $ok
    }.GetNewClosure()

    # 抓取当前窗口：枚举 → 刷新非模态下拉框（标题 [进程名]），选中后回填真实输入框
    $ctx.RefreshCaptureList = {
        if ($null -eq $ctx.SlotCaptureList) { return 0 }
        $enumFailed = $false
        $windows = @()
        $src = $ctx.CaptureWindowSource
        if ($null -ne $src) {
            $windows = @(& $src)
        } else {
            try {
                $windows = @([Workbench.Native.Win32Api]::EnumVisibleWindows())
            } catch {
                $windows = @()
                $enumFailed = $true
            }
        }
        $selfHwnds = @()
        $selfHwnd0 = $null; $selfHwnd1 = $null
        if ($null -ne $ctx.State) { $selfHwnd0 = $ctx.State.TopBarHwnd; $selfHwnd1 = $ctx.State.BackdropHwnd }
        foreach ($h in @($selfHwnd0, $selfHwnd1, $ctx.Hwnd)) {
            if ($null -ne $h -and [IntPtr]$h -ne [IntPtr]::Zero) { $selfHwnds += [IntPtr]$h }
        }
        $list = @(Get-CapturableWindows -Windows $windows -SelfHwnds ([IntPtr[]]$selfHwnds))
        $prevSuppress = [bool]$ctx.Suppress
        $ctx.Suppress = $true
        try {
            $ctx.SlotCaptureList.Items.Clear()
            $ctx.CaptureItems = @()
            foreach ($w in $list) {
                [void]$ctx.SlotCaptureList.Items.Add(('{0} [{1}]' -f [string]$w.Title, [string]$w.ProcessName))
                $ctx.CaptureItems += $w
            }
            $ctx.SlotCaptureList.SelectedIndex = -1
        } finally {
            $ctx.Suppress = $prevSuppress
        }
        $count = @($ctx.CaptureItems).Count
        if ($enumFailed) {
            $ctx.SlotEditorHint.Text = '系统窗口枚举不可用：无法抓取窗口，请手填程序路径'
        } elseif ($count -gt 0) {
            $ctx.SlotEditorHint.Text = ('已发现 {0} 个可抓取窗口：在下拉框里选一项即回填上方输入框' -f $count)
        } else {
            $ctx.SlotEditorHint.Text = '没发现可抓取的窗口：请先把目标软件窗口打开再抓取'
        }
        return $count
    }.GetNewClosure()

    $cardSlotEdit = New-SettingsCard -Ctx $ctx -Parent $p0 -Title '槽位软件配置' -Keywords '软件 替换 应用 网页 网址 抓取 窗口 路径 Exe lnk WebApp 槽位 类型 桌面 浏览 进程 窗口类名 标题关键词 工作目录 启动参数 退出跟随 快捷方式 幽灵 残留 隔离目录 启动方式 外部启动器 Codex++ LaunchMode LauncherPath 增强模式'
    $cardSlotEdit.Page = 0

    $ctx.SlotEditorHint = New-SettingsText -Text '选槽位 → 改表单 → 点「应用」；切换只回填不落盘，保存后顶栏立即热刷新。' -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $ctx.SlotEditorHint.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
    $ctx.SlotEditorHint.TextWrapping = [System.Windows.TextWrapping]::Wrap
    [void]$cardSlotEdit.Body.Children.Add($ctx.SlotEditorHint)

    $ctx.SlotEditorStatus = New-SettingsText -Text '' -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $ctx.SlotEditorStatus.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
    $ctx.SlotEditorStatus.TextWrapping = [System.Windows.TextWrapping]::Wrap
    [void]$cardSlotEdit.Body.Children.Add($ctx.SlotEditorStatus)

    # ① 全部槽位切换按钮（高亮 = 当前编辑对象；5+ 槽自动换行不裁切）
    $rowSlotSel = New-SettingsFormRow -Ctx $ctx -Parent $cardSlotEdit.Body -Label '编辑槽位' -Hint '高亮即当前编辑对象'
    $slotSelPanel = New-Object System.Windows.Controls.WrapPanel
    $ctx.EditSlotButtons = @{}
    $editIds = @(Get-ConfigToolIds -Config $ctx.Config)
    for ($ei = 0; $ei -lt $editIds.Count; $ei++) {
        $tidE = [string]$editIds[$ei]
        $btnE = New-SettingsButton -Ctx $ctx -Text ([string]($ei + 1)) -StyleKey 'FlatBtn' -Role ('SlotEdit_' + $tidE)
        $btnE.Tag = $tidE
        $btnE.Margin = New-Object System.Windows.Thickness(0, 0, 6, 4)
        $btnE.Add_Click({
            param($s, $e)
            [void](& $ctx.SelectEditSlot ([string]$s.Tag))
        }.GetNewClosure())
        [void]$slotSelPanel.Children.Add($btnE)
        $ctx.EditSlotButtons[$tidE] = $btnE
    }
    [void]$rowSlotSel.Host.Children.Add($slotSelPanel)

    # ② 应用类型切换（立即切换面板显隐）
    $rowSlotType = New-SettingsFormRow -Ctx $ctx -Parent $cardSlotEdit.Body -Label '应用类型' -Hint '独立网页应用用专属目录拉起 Edge'
    $ctx.SlotAppTypeSeg = New-SettingsSeg -Ctx $ctx -Parent $rowSlotType.Host -GroupName 'SlotAppType' -Labels @('桌面软件', '独立网页应用') -Values @('Desktop', 'WebApp') -Current 'Desktop' -OnChanged {
        param([string]$v)
        & $ctx.SetSlotEditorAppType $v
        if (-not [bool]$ctx.Suppress) {
            $ctx.SlotEditorStatus.Text = '已切换面板：改完表单点「应用此槽位修改」才会写盘'
            $ctx.SlotEditorStatus.Foreground = New-SettingsBrush $ctx.Theme.TextSecondary
        }
    }.GetNewClosure()

    # ③ 桌面软件面板
    $ctx.DesktopPanel = New-Object System.Windows.Controls.StackPanel
    [void]$cardSlotEdit.Body.Children.Add($ctx.DesktopPanel)

    $rowSlotName = New-SettingsFormRow -Ctx $ctx -Parent $ctx.DesktopPanel -Label '显示名称' -Hint '顶栏胶囊显示名'
    $ctx.SlotNameBox = New-SettingsInputBox -Ctx $ctx -Width 240 -Tag 'SlotDisplayNameInput'
    [void]$rowSlotName.Host.Children.Add($ctx.SlotNameBox)

    $rowSlotExe = New-SettingsFormRow -Ctx $ctx -Parent $ctx.DesktopPanel -Label '程序路径' -Hint '.exe / .lnk'
    $ctx.SlotExeBox = New-SettingsInputBox -Ctx $ctx -Width 210 -Tag 'SlotExePathInput'
    [void]$rowSlotExe.Host.Children.Add($ctx.SlotExeBox)
    $ctx.SlotBrowseBtn = New-SettingsButton -Ctx $ctx -Text '浏览…' -StyleKey 'FlatBtn' -Width 62 -Role 'SlotBrowseBtn'
    $ctx.SlotBrowseBtn.Margin = New-Object System.Windows.Thickness(6, 0, 0, 0)
    $ctx.SlotBrowseBtn.ToolTip = '选择要接入槽位的 .exe 或 .lnk'
    $ctx.SlotBrowseBtn.Add_Click({
        param($s, $e)
        if ($null -eq $ctx.SlotExeBox) { return }
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = '选择要接入槽位的程序'
        $dlg.Filter = '程序与快捷方式 (*.exe;*.lnk)|*.exe;*.lnk|可执行文件 (*.exe)|*.exe|快捷方式 (*.lnk)|*.lnk|所有文件 (*.*)|*.*'
        $dlg.CheckFileExists = $false
        $dlg.Multiselect = $false
        $curExe = ([string]$ctx.SlotExeBox.Text).Trim()
        if (-not [string]::IsNullOrWhiteSpace($curExe)) {
            $curDir = ''
            try { $curDir = [System.IO.Path]::GetDirectoryName($curExe) } catch { $curDir = '' }
            if (-not [string]::IsNullOrWhiteSpace($curDir) -and (Test-Path -LiteralPath $curDir)) { $dlg.InitialDirectory = $curDir }
        }
        $picked = $dlg.ShowDialog($ctx.Window)
        if ($picked -ne $true) { return }
        $path = [string]$dlg.FileName
        if ([string]::IsNullOrWhiteSpace($path)) { return }
        $ctx.SlotExeBox.Text = $path
        $pickedDir = ''
        try { $pickedDir = [System.IO.Path]::GetDirectoryName($path) } catch { $pickedDir = '' }
        if ([string]::IsNullOrWhiteSpace(([string]$ctx.SlotWorkDirBox.Text).Trim()) -and -not [string]::IsNullOrWhiteSpace($pickedDir)) {
            $ctx.SlotWorkDirBox.Text = $pickedDir
        }
        if ([System.IO.Path]::GetExtension($path).ToLowerInvariant() -eq '.exe') {
            $pickedProc = ''
            try { $pickedProc = [System.IO.Path]::GetFileNameWithoutExtension($path) } catch { $pickedProc = '' }
            if ([string]::IsNullOrWhiteSpace(([string]$ctx.SlotProcBox.Text).Trim()) -and -not [string]::IsNullOrWhiteSpace($pickedProc)) {
                $ctx.SlotProcBox.Text = $pickedProc
            }
        }
        $ctx.SlotEditorStatus.Text = ('已选程序：{0}（点「应用此槽位修改」保存）' -f $path)
        $ctx.SlotEditorStatus.Foreground = New-SettingsBrush $ctx.Theme.TextSecondary
    }.GetNewClosure())
    [void]$rowSlotExe.Host.Children.Add($ctx.SlotBrowseBtn)

    $rowSlotWork = New-SettingsFormRow -Ctx $ctx -Parent $ctx.DesktopPanel -Label '工作目录' -Hint '空=程序所在目录'
    $ctx.SlotWorkDirBox = New-SettingsInputBox -Ctx $ctx -Width 278 -Tag 'SlotWorkingDirInput'
    [void]$rowSlotWork.Host.Children.Add($ctx.SlotWorkDirBox)

    $rowSlotArgs = New-SettingsFormRow -Ctx $ctx -Parent $ctx.DesktopPanel -Label '启动参数' -Hint '原样传给程序'
    $ctx.SlotArgsBox = New-SettingsInputBox -Ctx $ctx -Width 278 -Tag 'SlotArgumentsInput'
    [void]$rowSlotArgs.Host.Children.Add($ctx.SlotArgsBox)

    $rowSlotProc = New-SettingsFormRow -Ctx $ctx -Parent $ctx.DesktopPanel -Label '进程名' -Hint '任务管理器里的名字'
    $ctx.SlotProcBox = New-SettingsInputBox -Ctx $ctx -Width 240 -Tag 'SlotProcessNameInput'
    [void]$rowSlotProc.Host.Children.Add($ctx.SlotProcBox)

    $rowSlotClass = New-SettingsFormRow -Ctx $ctx -Parent $ctx.DesktopPanel -Label '窗口类名' -Hint '可留空'
    $ctx.SlotClassBox = New-SettingsInputBox -Ctx $ctx -Width 240 -Tag 'SlotWindowClassInput'
    [void]$rowSlotClass.Host.Children.Add($ctx.SlotClassBox)

    $rowSlotKeyword = New-SettingsFormRow -Ctx $ctx -Parent $ctx.DesktopPanel -Label '标题关键词' -Hint '可留空'
    $ctx.SlotKeywordsBox = New-SettingsInputBox -Ctx $ctx -Width 240 -Tag 'SlotTitleKeywordsInput'
    [void]$rowSlotKeyword.Host.Children.Add($ctx.SlotKeywordsBox)

    $rowSlotFlags = New-SettingsFormRow -Ctx $ctx -Parent $ctx.DesktopPanel -Label '行为开关' -Hint '勾选=启用'
    $ctx.SlotCloseOnExitCheck = New-SettingsCheck -Ctx $ctx -Text '退出跟随关闭' -Tag 'SlotCloseOnExit' -Checked $true
    $ctx.SlotShortcutCheck = New-SettingsCheck -Ctx $ctx -Text '快捷方式启动' -Tag 'SlotLaunchViaShortcut' -Checked $false
    $ctx.SlotGhostCheck = New-SettingsCheck -Ctx $ctx -Text '清理无窗残留' -Tag 'SlotGhostCleanup' -Checked $false
    $ctx.SlotWatchCheck = New-SettingsCheck -Ctx $ctx -Text '任务完成提醒' -Tag 'SlotWatchTasks' -Checked $true
    $ctx.SlotWatchCheck.ToolTip = '关闭后本槽位不采样、不亮绿点、不推送（适合长时间挂着的网页/聊天窗）'
    foreach ($slotCb in @($ctx.SlotCloseOnExitCheck, $ctx.SlotShortcutCheck, $ctx.SlotGhostCheck, $ctx.SlotWatchCheck)) { [void]$rowSlotFlags.Host.Children.Add($slotCb) }

    # ③-B 启动方式（原生启动 vs 外部启动器如 Codex++）：保留原始 ExePath，随时可切换恢复
    $rowLaunchMode = New-SettingsFormRow -Ctx $ctx -Parent $ctx.DesktopPanel -Label '启动方式' -Hint 'Codex++ 走外部启动器'
    $ctx.SlotLaunchModeSeg = New-SettingsSeg -Ctx $ctx -Parent $rowLaunchMode.Host -GroupName 'SlotLaunchMode' -Labels @('原生启动', '外部启动器 (Codex++)') -Values @('Native', 'ExternalLauncher') -Current 'Native' -OnChanged {
        param([string]$v)
        & $ctx.SetSlotEditorLaunchMode $v
        if (-not [bool]$ctx.Suppress) {
            $ctx.SlotEditorStatus.Text = if ($v -eq 'ExternalLauncher') { '已切换为外部启动器模式：请确认启动器路径后点「应用」保存' } else { '已切换为原生启动模式：原 ExePath 已保留，点「应用」保存生效' }
            $ctx.SlotEditorStatus.Foreground = New-SettingsBrush $ctx.Theme.TextSecondary
        }
    }.GetNewClosure()

    $extBorder = New-Object System.Windows.Controls.Border
    $extBorder.BorderBrush = New-SettingsBrush $ctx.Theme.CardBorder
    $extBorder.BorderThickness = New-Object System.Windows.Thickness(2, 0, 0, 0)
    $extBorder.Padding = New-Object System.Windows.Thickness(10, 4, 0, 2)
    $extBorder.Margin = New-Object System.Windows.Thickness(0, 2, 0, 6)
    $extInner = New-Object System.Windows.Controls.StackPanel
    $extBorder.Child = $extInner
    $extBorder.Visibility = [System.Windows.Visibility]::Collapsed
    $ctx.ExternalLauncherPanel = $extBorder
    [void]$ctx.DesktopPanel.Children.Add($extBorder)

    $rowLp = New-SettingsFormRow -Ctx $ctx -Parent $extInner -Label '启动器路径' -Hint '支持 %LOCALAPPDATA%' -LabelWidth 138
    $ctx.SlotLauncherPathBox = New-SettingsInputBox -Ctx $ctx -Width 210 -Tag 'SlotLauncherPathInput'
    [void]$rowLp.Host.Children.Add($ctx.SlotLauncherPathBox)
    $ctx.SlotLauncherBrowseBtn = New-SettingsButton -Ctx $ctx -Text '浏览…' -StyleKey 'FlatBtn' -Width 62 -Role 'SlotLauncherBrowseBtn'
    $ctx.SlotLauncherBrowseBtn.Margin = New-Object System.Windows.Thickness(6, 0, 0, 0)
    $ctx.SlotLauncherBrowseBtn.ToolTip = '选择外部启动器（如 codex-plus-plus.exe）'
    $ctx.SlotLauncherBrowseBtn.Add_Click({
        param($s, $e)
        if ($null -eq $ctx.SlotLauncherPathBox) { return }
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = '选择外部启动器程序（如 codex-plus-plus.exe）'
        $dlg.Filter = '可执行文件 (*.exe)|*.exe|所有文件 (*.*)|*.*'
        $dlg.CheckFileExists = $true
        $dlg.Multiselect = $false
        $curLp = Resolve-ExpandedEnvPath -Path ([string]$ctx.SlotLauncherPathBox.Text)
        if (-not [string]::IsNullOrWhiteSpace($curLp)) {
            $curDir = ''
            try { $curDir = [System.IO.Path]::GetDirectoryName($curLp) } catch { $curDir = '' }
            if (-not [string]::IsNullOrWhiteSpace($curDir) -and (Test-Path -LiteralPath $curDir)) { $dlg.InitialDirectory = $curDir }
        }
        if ($dlg.ShowDialog($ctx.Window) -ne $true) { return }
        $pickedPath = [string]$dlg.FileName
        if ([string]::IsNullOrWhiteSpace($pickedPath)) { return }
        $localBase = [Environment]::GetFolderPath('LocalApplicationData')
        if (-not [string]::IsNullOrWhiteSpace($localBase) -and $pickedPath.StartsWith($localBase + '\', [StringComparison]::OrdinalIgnoreCase)) {
            $pickedPath = '%LOCALAPPDATA%' + $pickedPath.Substring($localBase.Length)
        }
        $ctx.SlotLauncherPathBox.Text = $pickedPath
        $ctx.SlotEditorStatus.Text = ('已选启动器：{0}（点「应用」保存）' -f $pickedPath)
        $ctx.SlotEditorStatus.Foreground = New-SettingsBrush $ctx.Theme.TextSecondary
    }.GetNewClosure())
    [void]$rowLp.Host.Children.Add($ctx.SlotLauncherBrowseBtn)

    $rowLa = New-SettingsFormRow -Ctx $ctx -Parent $extInner -Label '启动器参数' -Hint '正常模式留空，勿加 --autostart' -LabelWidth 138
    $ctx.SlotLauncherArgsBox = New-SettingsInputBox -Ctx $ctx -Width 278 -Tag 'SlotLauncherArgsInput'
    [void]$rowLa.Host.Children.Add($ctx.SlotLauncherArgsBox)

    $rowTp = New-SettingsFormRow -Ctx $ctx -Parent $extInner -Label '目标进程名' -Hint '空=沿用进程名（如 ChatGPT）' -LabelWidth 138
    $ctx.SlotTargetProcBox = New-SettingsInputBox -Ctx $ctx -Width 160 -Tag 'SlotTargetProcessInput'
    [void]$rowTp.Host.Children.Add($ctx.SlotTargetProcBox)
    $tmoLbl = New-SettingsText -Text '超时(ms)' -Size 10.5 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $tmoLbl.Margin = New-Object System.Windows.Thickness(10, 0, 5, 0)
    $tmoLbl.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [void]$rowTp.Host.Children.Add($tmoLbl)
    $ctx.SlotLauncherTimeoutBox = New-SettingsInputBox -Ctx $ctx -Text '45000' -Width 64 -Tag 'SlotLauncherTimeoutInput'
    [void]$rowTp.Host.Children.Add($ctx.SlotLauncherTimeoutBox)

    $rowEnh = New-SettingsFormRow -Ctx $ctx -Parent $extInner -Label '增强与恢复' -Hint '不会自动降级原生' -LabelWidth 138
    $ctx.SlotRequireEnhancedCheck = New-SettingsCheck -Ctx $ctx -Text '要求增强模式已连接' -Tag 'SlotRequireEnhanced' -Checked $true
    [void]$rowEnh.Host.Children.Add($ctx.SlotRequireEnhancedCheck)
    $ctx.SlotValidateLauncherBtn = New-SettingsButton -Ctx $ctx -Text '检测路径' -StyleKey 'FlatBtn' -Width 68 -Role 'SlotValidateLauncherBtn'
    $ctx.SlotValidateLauncherBtn.Add_Click({
        param($s, $e)
        $rawLp = if ($null -ne $ctx.SlotLauncherPathBox) { ([string]$ctx.SlotLauncherPathBox.Text).Trim() } else { '' }
        $expLp = Resolve-ExpandedEnvPath -Path $rawLp
        $exists = (-not [string]::IsNullOrWhiteSpace($expLp) -and (Test-Path -LiteralPath $expLp))
        $hasFlag = Test-CodexPlusStartOnOpenEnabled
        if ($exists) {
            $flagNote = if ($hasFlag) { '；已检测到 watcher.start-codex-on-open' } else { '；未检测到 watcher.start-codex-on-open（打开管理器后需手动点启动）' }
            $ctx.SlotLauncherHint.Text = ('启动器路径有效：{0}{1}' -f $expLp, $flagNote)
            $ctx.SlotLauncherHint.Foreground = New-SettingsBrush '#34D399'
        } else {
            $ctx.SlotLauncherHint.Text = ('启动器路径不存在：{0}（请点「浏览…」重新选择或恢复原生启动）' -f $expLp)
            $ctx.SlotLauncherHint.Foreground = New-SettingsBrush '#F87171'
        }
    }.GetNewClosure())
    [void]$rowEnh.Host.Children.Add($ctx.SlotValidateLauncherBtn)
    $ctx.SlotRestoreNativeBtn = New-SettingsButton -Ctx $ctx -Text '恢复原生' -StyleKey 'GhostBtn' -Width 68 -Role 'SlotRestoreNativeBtn'
    $ctx.SlotRestoreNativeBtn.ToolTip = '将当前槽位切回原生启动模式（保留原 ExePath；点「应用」保存）'
    $ctx.SlotRestoreNativeBtn.Add_Click({
        param($s, $e)
        if ($ctx.Segs.ContainsKey('SlotLaunchMode')) {
            foreach ($rb in @($ctx.Segs['SlotLaunchMode'].Items)) {
                $rb.IsChecked = ([string]$rb.Tag -eq 'Native')
            }
            & $ctx.RefreshSegState 'SlotLaunchMode'
        }
        & $ctx.SetSlotEditorLaunchMode 'Native'
        $ctx.SlotEditorStatus.Text = '已切换回原生启动模式（原 ExePath 未改动；点「应用」保存生效）'
        $ctx.SlotEditorStatus.Foreground = New-SettingsBrush '#34D399'
    }.GetNewClosure())
    [void]$rowEnh.Host.Children.Add($ctx.SlotRestoreNativeBtn)

    $ctx.SlotLauncherHint = New-SettingsText -Text '支持环境变量（如 %LOCALAPPDATA%\Programs\Codex++\codex-plus-plus.exe），保留原始 ExePath 随时可切回原生启动。' -Size 9.5 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $ctx.SlotLauncherHint.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
    [void]$extInner.Children.Add($ctx.SlotLauncherHint)

    # ④ 一键抓取当前窗口（非模态下拉框，选中即回填真实输入框）
    $rowSlotCapture = New-SettingsFormRow -Ctx $ctx -Parent $ctx.DesktopPanel -Label '抓取当前窗口' -Hint '选中即回填'
    $ctx.SlotCaptureBtn = New-SettingsButton -Ctx $ctx -Text '抓取当前窗口' -StyleKey 'FlatBtn' -Width 96 -Role 'SlotCaptureBtn'
    $ctx.SlotCaptureBtn.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
    $ctx.SlotCaptureBtn.ToolTip = '枚举当前可见窗口并刷新下方下拉框'
    $ctx.SlotCaptureBtn.Add_Click({
        param($s, $e)
        [void](& $ctx.RefreshCaptureList)
    }.GetNewClosure())
    [void]$rowSlotCapture.Host.Children.Add($ctx.SlotCaptureBtn)

    $ctx.SlotCaptureList = New-Object System.Windows.Controls.ComboBox
    $ctx.SlotCaptureList.Width = 200
    $ctx.SlotCaptureList.Height = 25
    $ctx.SlotCaptureList.FontSize = 10.5
    $ctx.SlotCaptureList.VerticalContentAlignment = [System.Windows.VerticalAlignment]::Center
    $ctx.SlotCaptureList.Background = New-SettingsBrush (Get-SettingsHexTint -Hex $ctx.Theme.CardBg -Delta -10)
    $ctx.SlotCaptureList.Foreground = New-SettingsBrush $ctx.Theme.TextPrimary
    $ctx.SlotCaptureList.BorderBrush = New-SettingsBrush $ctx.Theme.CardBorder
    $ctx.SlotCaptureList.Tag = 'SlotCaptureList'
    $ctx.SlotCaptureList.ToolTip = '点「抓取当前窗口」后在此选择目标窗口'
    $ctx.SlotCaptureList.Add_SelectionChanged({
        param($s, $e)
        if ([bool]$ctx.Suppress) { return }
        $idx = [int]$s.SelectedIndex
        if ($idx -lt 0) { return }
        $items = @($ctx.CaptureItems)
        if ($idx -ge $items.Count) { return }
        $rec = Convert-CapturedWindowToSlotConfig -Window $items[$idx]
        if ($null -eq $rec) { return }
        $ctx.SlotNameBox.Text = [string]$rec.DisplayName
        $ctx.SlotKeywordsBox.Text = [string]$rec.TitleKeywords
        if ([bool]$rec.IsBrowserWindow) {
            # 防呆：浏览器窗口不套成桌面配置，只提示改选独立网页应用并填网址
            if ([string]::IsNullOrWhiteSpace([string]$ctx.WebNameBox.Text)) { $ctx.WebNameBox.Text = [string]$rec.DisplayName }
            $ctx.SlotEditorStatus.Text = '检测到浏览器窗口，建议改选独立网页应用并填写网址'
            $ctx.SlotEditorStatus.Foreground = New-SettingsBrush '#FBBF24'
            return
        }
        $ctx.SlotExeBox.Text = [string]$rec.ExePath
        $ctx.SlotWorkDirBox.Text = [string]$rec.WorkingDirectory
        $ctx.SlotProcBox.Text = [string]$rec.ProcessName
        $ctx.SlotClassBox.Text = [string]$rec.WindowClass
        $ctx.SlotEditorStatus.Text = ('已回填：{0}（点「应用此槽位修改」保存）' -f [string]$rec.DisplayName)
        $ctx.SlotEditorStatus.Foreground = New-SettingsBrush $ctx.Theme.TextSecondary
    }.GetNewClosure())
    [void]$rowSlotCapture.Host.Children.Add($ctx.SlotCaptureList)

    # ⑤ 独立网页应用面板
    $ctx.WebPanel = New-Object System.Windows.Controls.StackPanel
    $ctx.WebPanel.Visibility = [System.Windows.Visibility]::Collapsed
    [void]$cardSlotEdit.Body.Children.Add($ctx.WebPanel)

    $rowWebName = New-SettingsFormRow -Ctx $ctx -Parent $ctx.WebPanel -Label '显示名称' -Hint '顶栏胶囊显示名'
    $ctx.WebNameBox = New-SettingsInputBox -Ctx $ctx -Width 240 -Tag 'SlotWebNameInput'
    [void]$rowWebName.Host.Children.Add($ctx.WebNameBox)

    $rowWebUrl = New-SettingsFormRow -Ctx $ctx -Parent $ctx.WebPanel -Label '网页地址' -Hint '必须 http(s):// 开头'
    $ctx.WebUrlBox = New-SettingsInputBox -Ctx $ctx -Width 278 -Tag 'SlotWebUrlInput'
    [void]$rowWebUrl.Host.Children.Add($ctx.WebUrlBox)

    $rowWebWatch = New-SettingsFormRow -Ctx $ctx -Parent $ctx.WebPanel -Label '任务完成提醒' -Hint '默认关闭，避免网页 AI 误报'
    $ctx.WebWatchCheck = New-SettingsCheck -Ctx $ctx -Text '启用任务完成提醒' -Tag 'SlotWebWatchTasks' -Checked $false
    $ctx.WebWatchCheck.ToolTip = '网页 AI 的 CPU 常常来自你自己在页面里的操作；默认不监控，需要提醒时再勾上'
    [void]$rowWebWatch.Host.Children.Add($ctx.WebWatchCheck)

    $rowWebDir = New-SettingsFormRow -Ctx $ctx -Parent $ctx.WebPanel -Label '隔离目录' -Hint '只读展示'
    $ctx.WebProfileDirText = New-SettingsText -Text '隔离目录：读取中…' -Size 9.5 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $ctx.WebProfileDirText.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $ctx.WebProfileDirText.MaxWidth = 300
    $ctx.WebProfileDirText.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [void]$rowWebDir.Host.Children.Add($ctx.WebProfileDirText)

    # ⑥ 显式保存（唯一落盘入口）
    $rowSlotSave = New-SettingsFormRow -Ctx $ctx -Parent $cardSlotEdit.Body -Label '应用此槽位修改' -Hint '写 config.json + 顶栏热刷新'
    $ctx.SlotSaveBtn = New-SettingsButton -Ctx $ctx -Text '应用' -StyleKey 'FlatBtn' -Width 76 -Role 'SlotSaveBtn'
    $ctx.SlotSaveBtn.ToolTip = '把当前表单写入 config.json，并热刷新顶栏胶囊（不强杀旧进程）'
    $ctx.SlotSaveBtn.Add_Click({
        param($s, $e)
        [void](& $ctx.SaveSlotEditor)
    }.GetNewClosure())
    [void]$rowSlotSave.Host.Children.Add($ctx.SlotSaveBtn)

    # 首装配：回填 antigravity（只读配置，不写盘）
    [void](& $ctx.LoadSlotEditor)

    # ── 布局/槽位开关逻辑（脚本块，便于 STA 用例直接调用；无模态弹窗）──
    $ctx.SetLayoutEnabled = {
        param([string]$Mode, [bool]$On)
        $cur = @($ctx.Config.EnabledLayouts)
        $next = @()
        foreach ($x in $cur) { if (-not [string]::IsNullOrWhiteSpace([string]$x)) { $next += [string]$x } }
        if ($On) { if (-not ($next -contains $Mode)) { $next += $Mode } }
        else { $next = @($next | Where-Object { [string]$_ -ne $Mode }) }
        if ($next.Count -eq 0) {
            if ($null -ne $ctx.LayoutHint) { $ctx.LayoutHint.Text = '至少保留 1 个布局' }
            return $false
        }
        if ($null -ne $ctx.LayoutHint) { $ctx.LayoutHint.Text = '' }
        $ctx.Config.EnabledLayouts = @($next)
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.EnabledLayouts = @($next) }
        # 尾项：关掉当前正在用的布局 -> 立即切到首个匹配启用槽位数的已启用布局（不等重启）
        try {
            $policy = Resolve-WorkbenchLayoutPolicy -Config $ctx.Config
            if ([string]$policy.Mode -ne [string]$ctx.Config.Mode) {
                $ctx.Config.Mode = [string]$policy.Mode
                if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.Mode = [string]$policy.Mode }
            }
        } catch { }
        return $true
    }.GetNewClosure()

    $ctx.SetSlotEnabled = {
        param([string]$ToolId, [bool]$On)
        if (-not $ctx.Config.Tools.PSObject.Properties[$ToolId]) { return $false }
        $count = 0
        foreach ($k in @(Get-ConfigToolIds -Config $ctx.Config)) {
            if (-not $ctx.Config.Tools.PSObject.Properties[$k]) { continue }
            $tk = $ctx.Config.Tools.$k
            $val = if ($k -eq $ToolId) { $On } elseif ($tk.PSObject.Properties['Enabled']) { [bool]$tk.Enabled } else { $true }
            if ($val) { $count++ }
        }
        if ($count -eq 0) {
            if ($null -ne $ctx.SlotHint) { $ctx.SlotHint.Text = '至少保留 1 个启用的槽位' }
            return $false
        }
        if ($null -ne $ctx.SlotHint) { $ctx.SlotHint.Text = '' }
        $tool = $ctx.Config.Tools.$ToolId
        if (-not $tool.PSObject.Properties['Enabled']) { $tool | Add-Member -NotePropertyName Enabled -NotePropertyValue $true -Force }
        $tool.Enabled = $On
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config -and $ctx.State.Config.Tools.PSObject.Properties[$ToolId]) {
            $stTool = $ctx.State.Config.Tools.$ToolId
            if (-not $stTool.PSObject.Properties['Enabled']) { $stTool | Add-Member -NotePropertyName Enabled -NotePropertyValue $true -Force }
            $stTool.Enabled = $On
        }
        return $true
    }.GetNewClosure()

    # ── 布局启用开关（EnabledLayouts）：行内提示，无模态弹窗；点击才触发保存 ──
    $cardLayouts = New-SettingsCard -Ctx $ctx -Parent $p0 -Title '布局启用开关' -Keywords '布局 启用 1x2 1+2 1x3 2x2 四宫格 双格 三竖列 EnabledLayouts'
    $cardLayouts.Page = 0
    $ctx.LayoutHint = New-SettingsText -Text '' -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $ctx.LayoutHint.Margin = New-Object System.Windows.Thickness(0, 2, 0, 6)
    [void]$cardLayouts.Body.Children.Add($ctx.LayoutHint)
    $layoutDefs = @(
        @{ Mode = 'Split1x2';     Label = '1×2 双格（左右均分，2 个）' },
        @{ Mode = 'Triple1Plus2'; Label = '1+2 左主右副（3 个）' },
        @{ Mode = 'Triple1x3';    Label = '1×3 三竖列（3 个）' },
        @{ Mode = 'Grid2x2';      Label = '2×2 四宫格（4 个）' }
    )
    $ctx.LayoutChecks = @{}
    foreach ($ld in $layoutDefs) {
        $rowL = New-SettingsRow -Ctx $ctx -Card $cardLayouts -Label ([string]$ld.Label) -Hint '取消勾选即从顶栏布局切换与右键菜单中跳过'
        # 勾选框统一进右侧控件列并右对齐：绝不和左侧换行提示文字挤在同一列
        $rowL.Host.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
        $cbL = New-Object System.Windows.Controls.CheckBox
        $cbL.Style = $ctx.Window.FindResource('SettingCheck')
        $cbL.Content = '启用'
        $cbL.Tag = [string]$ld.Mode
        $cbL.ToolTip = '取消勾选后，顶栏布局切换与右键菜单都会跳过该布局（至少保留 1 个布局）'
        $cbL.IsChecked = [bool](@($ctx.Config.EnabledLayouts) -contains [string]$ld.Mode)
        $cbL.Add_Click({
            param($s, $e)
            try {
                $ok = & $ctx.SetLayoutEnabled ([string]$s.Tag) ([bool]$s.IsChecked)
                if (-not $ok) { $s.IsChecked = $true; return }
                & $ctx.Persist
                & $ctx.RequestApply
            } catch { }
        }.GetNewClosure())
        [void]$rowL.Host.Children.Add($cbL)
        $ctx.LayoutChecks[[string]$ld.Mode] = $cbL
    }

    # ── 槽位启停（Tools.<id>.Enabled）：停用即不拉起/不护航/不监控，胶囊隐藏 ──
    $cardSlots = New-SettingsCard -Ctx $ctx -Parent $p0 -Title '槽位启停' -Keywords '槽位 启用 停用 Enabled 1 2 3 4'
    $cardSlots.Page = 0
    $ctx.SlotHint = New-SettingsText -Text '' -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $ctx.SlotHint.Margin = New-Object System.Windows.Thickness(0, 2, 0, 6)
    [void]$cardSlots.Body.Children.Add($ctx.SlotHint)
    $ctx.SlotChecks = @{}
    $slotIdsUi = @(Get-ConfigToolIds -Config $ctx.Config)
    for ($ui2 = 0; $ui2 -lt $slotIdsUi.Count; $ui2++) {
        $tidUi = [string]$slotIdsUi[$ui2]
        if (-not $ctx.Config.Tools.PSObject.Properties[$tidUi]) { continue }
        $toolUi = $ctx.Config.Tools.$tidUi
        $rowS = New-SettingsRow -Ctx $ctx -Card $cardSlots -Label ('槽位 {0}：{1}' -f ($ui2 + 1), [string]$toolUi.DisplayName) -Hint '停用后不拉起、不护航、不监控'
        # 勾选框统一进右侧控件列并右对齐：不与左侧换行提示挤成一列
        $rowS.Host.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
        $cbS = New-Object System.Windows.Controls.CheckBox
        $cbS.Style = $ctx.Window.FindResource('SettingCheck')
        $cbS.Content = '启用'
        $cbS.Tag = $tidUi
        $cbS.ToolTip = '停用后不拉起、不护航、不监控，顶栏隐藏该胶囊；退出时保留其进程（至少保留 1 个启用槽位）'
        $onUi = $true
        if ($toolUi.PSObject.Properties['Enabled']) { $onUi = [bool]$toolUi.Enabled }
        $cbS.IsChecked = $onUi
        $cbS.Add_Click({
            param($s, $e)
            try {
                $ok = & $ctx.SetSlotEnabled ([string]$s.Tag) ([bool]$s.IsChecked)
                if (-not $ok) { $s.IsChecked = $true; return }
                & $ctx.Persist
                & $ctx.RequestApply
            } catch { }
        }.GetNewClosure())
        [void]$rowS.Host.Children.Add($cbS)
        $ctx.SlotChecks[[string]$tidUi] = $cbS
    }

    $cardBoot = New-SettingsCard -Ctx $ctx -Parent $p0 -Title '启动与关闭行为' -Keywords '启动 自动补拉 AI 开机 自启 代理 顶栏 关闭 托盘 退出 结束 全部应用 ExitCloseApps'
    $cardBoot.Page = 0

    $rowAuto = New-SettingsRow -Ctx $ctx -Card $cardBoot -Label '启动自动补拉缺失 AI' -Hint '启动时补齐当前模式缺失的窗口'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowAuto.Host -GroupName 'AutoLaunch' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ([bool]$ctx.Config.AutoLaunchOnStart) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $ctx.Config.AutoLaunchOnStart = ($v -eq 'on')
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'AutoLaunchOnStart'; Seg = 'AutoLaunch'; MapOn = 'on'; MapOff = 'off' }

    $rowAutoStart = New-SettingsRow -Ctx $ctx -Card $cardBoot -Label '开机等待代理自启' -Hint '写 HKCU\...\Run，登录后等待 ProxyGate'
    $ctx.AutoStartTxt = New-SettingsText -Text '读取中…' -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $ctx.AutoStartTxt.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $ctx.AutoStartTxt.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
    $toggleScriptPath = Join-Path $ctx.RootDir 'Toggle-AutoStart.ps1'

    $readAutoStart = {
        $res = $null
        try { $res = & $toggleScriptPath -Status | Select-Object -Last 1 } catch { $res = $null }
        $enabled = ($null -ne $res -and $res.PSObject.Properties['Enabled'] -and [bool]$res.Enabled)
        if ($null -ne $ctx.AutoStartTxt) {
            $ctx.AutoStartTxt.Text = if ($enabled) { '已开启（登录后自动等待代理）' } else { '已关闭' }
        }
    }.GetNewClosure()

    $segAutoStart = New-SettingsSeg -Ctx $ctx -Parent $rowAutoStart.Host -GroupName 'AutoStart' -Labels @('开启', '关闭') -Values @('on', 'off') -Current 'off' -OnChanged {
        param([string]$v)
        try {
            if ($v -eq 'on') { & $toggleScriptPath -Enable | Out-Null } else { & $toggleScriptPath -Disable | Out-Null }
        } catch { }
        & $readAutoStart
    }.GetNewClosure()
    [void]$rowAutoStart.Host.Children.Insert(0, $ctx.AutoStartTxt)

    $rowClose = New-SettingsRow -Ctx $ctx -Card $cardBoot -Label '点顶栏 ✕ 的行为' -Hint '退出并解锁还原 / 仅收起到托盘'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowClose.Host -GroupName 'CloseAction' -Labels @('退出并还原', '收起到托盘') -Values @('ExitAndRestore', 'HideToTray') -Current ([string]$ctx.Config.CloseAction) -OnChanged {
        param([string]$v)
        $ctx.Config.CloseAction = $v
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'CloseAction'; Seg = 'CloseAction'; MapOn = $null; MapOff = $null }

    $rowExitApps = New-SettingsRow -Ctx $ctx -Card $cardBoot -Label '退出时询问是否关闭应用' -Hint '默认取消。确认后仅请求关闭跟随退出的应用，不强制结束进程'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowExitApps.Host -GroupName 'ExitCloseApps' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ($ctx.Config.PSObject.Properties['ExitCloseApps'] -and [bool]$ctx.Config.ExitCloseApps) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $ctx.Config.ExitCloseApps = ($v -eq 'on')
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'ExitCloseApps'; Seg = 'ExitCloseApps'; MapOn = 'on'; MapOff = 'off' }

    # ═════════════════ 页面 2：布局与窗口 ═════════════════
    $p1 = $ctx.Pages[1]
    $cardDrag = New-SettingsCard -Ctx $ctx -Parent $p1 -Title '窗口拖动策略' -Keywords '拖动 锁定 换位 拖拽 DragLockPolicy 自由'
    $cardDrag.Page = 1
    $rowDrag = New-SettingsRow -Ctx $ctx -Card $cardDrag -Label '允许拖动换位范围' -Hint '锁定模式下拖偏自动吸附回原格'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowDrag.Host -GroupName 'DragPolicy' -Labels @('仅 1大2 换位', '全部锁定', '自由拖动') -Values @('Focus1Plus2Only', 'LockAll', 'FreeAll') -Current ([string]$ctx.Config.DragLockPolicy) -OnChanged {
        param([string]$v)
        $ctx.Config.DragLockPolicy = $v
        & $ctx.Persist
        & $ctx.ApplyAll
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'DragLockPolicy'; Seg = 'DragPolicy'; MapOn = $null; MapOff = $null }

    $cardCorner = New-SettingsCard -Ctx $ctx -Parent $p1 -Title '窗口圆角风格' -Keywords '圆角 直角 Win11 DWM WindowCornerMode'
    $cardCorner.Page = 1
    $rowCorner = New-SettingsRow -Ctx $ctx -Card $cardCorner -Label 'AI 窗口圆角' -Hint 'Win11 DWMWA_WINDOW_CORNER_PREFERENCE'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowCorner.Host -GroupName 'CornerMode' -Labels @('大圆角', '小圆角', '直角') -Values @('Round', 'RoundSmall', 'DoNotRound') -Current ([string]$ctx.Config.WindowCornerMode) -OnChanged {
        param([string]$v)
        $ctx.Config.WindowCornerMode = $v
        & $ctx.Persist
        & $ctx.ApplyAll
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'WindowCornerMode'; Seg = 'CornerMode'; MapOn = $null; MapOff = $null }

    $cardBehave = New-SettingsCard -Ctx $ctx -Parent $p1 -Title '窗口联动行为' -Keywords '联动 置顶 AltTab 切出 任务栏 LinkGroupEnabled SingleAltTabMode'
    $cardBehave.Page = 1
    $rowLink = New-SettingsRow -Ctx $ctx -Card $cardBehave -Label '窗口联动（Z 轴置顶）' -Hint '点击任一 AI 窗整体抬升'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowLink.Host -GroupName 'LinkGroup' -Labels @('开', '关') -Values @('on', 'off') -Current $(if ([bool]$ctx.Config.LinkGroupEnabled) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.LinkGroupEnabled = $on
        & $ctx.Persist
        try { if ($null -ne $ctx.State.LinkController) { $ctx.State.LinkController.SetEnabled($on) } } catch { }
        try { if ($null -ne $ctx.State.RefreshBarUI) { & $ctx.State.RefreshBarUI } } catch { }
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'LinkGroupEnabled'; Seg = 'LinkGroup'; MapOn = 'on'; MapOff = 'off' }

    $rowSingle = New-SettingsRow -Ctx $ctx -Card $cardBehave -Label 'AI 窗内单按 Alt+Tab 切出' -Hint '聚合任务栏为单一 Agent工作台 入口'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowSingle.Host -GroupName 'SingleAltTab' -Labels @('开', '关') -Values @('on', 'off') -Current $(if ([bool]$ctx.Config.SingleAltTabMode) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.SingleAltTabMode = $on
        & $ctx.Persist
        try {
            $live = @(Get-ManagedWindowHandles -Config $ctx.Config)
            if ($null -ne $ctx.State) {
                $ctx.State.ManagedHwnds = $live
                if (-not [string]::IsNullOrWhiteSpace([string]$ctx.State.TopBarHwnd) -and $ctx.State.TopBarHwnd -ne [IntPtr]::Zero) {
                    $ctx.State.LinkController.UpdateManagedWindows($ctx.State.TopBarHwnd, [IntPtr[]]$live, $ctx.State.BackdropHwnd)
                }
                if ($null -ne $ctx.State.ApplyAltTabStyles) { & $ctx.State.ApplyAltTabStyles $on ([IntPtr[]]$live) }
            }
            if ($null -ne $ctx.State.RefreshBarUI) { & $ctx.State.RefreshBarUI }
        } catch { }
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'SingleAltTabMode'; Seg = 'SingleAltTab'; MapOn = 'on'; MapOff = 'off' }

    $cardMetrics = New-SettingsCard -Ctx $ctx -Parent $p1 -Title '尺寸微调（拖动即时重排）' -Keywords '呼吸缝 PaneGap 舞台边距 StagePadding 主格 比例 PrimaryRatio 像素'
    $cardMetrics.Page = 1
    $sliderGap = New-SettingsSlider -Ctx $ctx -Parent $cardMetrics.Body -Label '窗口呼吸缝' -Min 0 -Max 20 -Value ([double]$ctx.Config.PaneGapPx) -Suffix 'px' -OnLive {
        param([double]$v)
        $ctx.Config.PaneGapPx = [int]$v
        & $ctx.Persist
        & $ctx.RequestApply
    }.GetNewClosure()
    $ctx.SliderBinds += @{ Field = 'PaneGapPx'; Slider = $sliderGap; Scale = 1 }
    $ctx.Sliders += $sliderGap

    $sliderPad = New-SettingsSlider -Ctx $ctx -Parent $cardMetrics.Body -Label '舞台外边距' -Min 0 -Max 20 -Value ([double]$ctx.Config.StagePaddingPx) -Suffix 'px' -OnLive {
        param([double]$v)
        $ctx.Config.StagePaddingPx = [int]$v
        & $ctx.Persist
        & $ctx.RequestApply
    }.GetNewClosure()
    $ctx.SliderBinds += @{ Field = 'StagePaddingPx'; Slider = $sliderPad; Scale = 1 }
    $ctx.Sliders += $sliderPad

    $sliderRatio = New-SettingsSlider -Ctx $ctx -Parent $cardMetrics.Body -Label '1大2 主窗宽占比' -Min 50 -Max 70 -Value ([double]$ctx.Config.PrimaryRatio * 100) -Suffix '%' -OnLive {
        param([double]$v)
        $ctx.Config.PrimaryRatio = [math]::Round($v / 100.0, 2)
        & $ctx.Persist
        & $ctx.RequestApply
    }.GetNewClosure()
    $ctx.SliderBinds += @{ Field = 'PrimaryRatio'; Slider = $sliderRatio; Scale = 100 }
    $ctx.Sliders += $sliderRatio

    # ═════════════════ 页面 3：外观与舞台 ═════════════════
    $p2 = $ctx.Pages[2]
    $cardTheme = New-SettingsCard -Ctx $ctx -Parent $p2 -Title '皮肤主题' -Keywords '皮肤 主题 配色 ThemeName 深空 午夜 暖炭 OLED 赛博 雾蓝 色板'
    $cardTheme.Page = 2
    $themeGrid = New-Object System.Windows.Controls.Primitives.UniformGrid
    $themeGrid.Columns = 3
    $themeGrid.Margin = New-Object System.Windows.Thickness(0, 0, -8, -8)
    [void]$cardTheme.Body.Children.Add($themeGrid)

    $ctx.ThemeCards = @()
    foreach ($preset in @(Get-WorkbenchThemeList)) {
        $tb = New-Object System.Windows.Controls.Border
        $tb.CornerRadius = New-Object System.Windows.CornerRadius(9)
        $tb.BorderThickness = New-Object System.Windows.Thickness(1)
        $tb.Padding = New-Object System.Windows.Thickness(9, 8, 9, 8)
        $tb.Margin = New-Object System.Windows.Thickness(0, 0, 8, 8)
        $tb.Cursor = [System.Windows.Input.Cursors]::Hand
        $tb.Tag = [string]$preset.Name

        $stack = New-Object System.Windows.Controls.StackPanel
        $dots = New-Object System.Windows.Controls.StackPanel
        $dots.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $dots.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)
        foreach ($hex in @($preset.StageBg, $preset.CardBg, $preset.CardBorder, $preset.Accent)) {
            $dot = New-Object System.Windows.Shapes.Ellipse
            $dot.Width = 11
            $dot.Height = 11
            $dot.Margin = New-Object System.Windows.Thickness(0, 0, 4, 0)
            $dot.Fill = New-SettingsBrush ([string]$hex)
            $dot.Stroke = New-SettingsBrush '#000000' 0.35
            $dot.StrokeThickness = 1
            [void]$dots.Children.Add($dot)
        }
        $nameTb = New-SettingsText -Text ([string]$preset.Label) -Size 11 -Color $ctx.Theme.TextPrimary -Weight 'SemiBold' -Role 'TextPrimary'
        $rawTb = New-SettingsText -Text ([string]$preset.Name) -Size 9.5 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
        $rawTb.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
        [void]$stack.Children.Add($dots)
        [void]$stack.Children.Add($nameTb)
        [void]$stack.Children.Add($rawTb)
        $tb.Child = $stack

        $tb.Add_MouseLeftButtonUp({
            param($s, $e)
            & $ctx.PickTheme ([string]$s.Tag)
        }.GetNewClosure())

        [void]$themeGrid.Children.Add($tb)
        $ctx.ThemeCards += @{ Name = [string]$preset.Name; Border = $tb }
    }

    $cardVisual = New-SettingsCard -Ctx $ctx -Parent $p2 -Title '视觉开关' -Keywords '外框 高亮 荧光 主题色 精简 顶栏 ActiveBorderGlow TopBarDeclutter'
    $cardVisual.Page = 2
    $rowGlow = New-SettingsRow -Ctx $ctx -Card $cardVisual -Label '聚焦窗外框主题色高亮' -Hint '仅当前聚焦的 AI 窗亮起强调色边框'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowGlow.Host -GroupName 'Glow' -Labels @('开', '关') -Values @('on', 'off') -Current $(if ([bool]$ctx.Config.ActiveBorderGlow) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $ctx.Config.ActiveBorderGlow = ($v -eq 'on')
        & $ctx.Persist
        & $ctx.ApplyAll
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'ActiveBorderGlow'; Seg = 'Glow'; MapOn = 'on'; MapOff = 'off' }

    $rowDeclutter = New-SettingsRow -Ctx $ctx -Card $cardVisual -Label '顶栏精简模式' -Hint '隐藏 联动 / 单AltTab / 重开DSH-WB 按钮'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowDeclutter.Host -GroupName 'Declutter' -Labels @('开', '关') -Values @('on', 'off') -Current $(if ([bool]$ctx.Config.TopBarDeclutter) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $ctx.Config.TopBarDeclutter = ($v -eq 'on')
        & $ctx.Persist
        try { if ($null -ne $ctx.State.RefreshBarUI) { & $ctx.State.RefreshBarUI } } catch { }
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'TopBarDeclutter'; Seg = 'Declutter'; MapOn = 'on'; MapOff = 'off' }

    $cardAvatar = New-SettingsCard -Ctx $ctx -Parent $p2 -Title '舞台头像管理' -Keywords '头像 图片 更换 恢复 徽章 头像目录 avatar 舞台'
    $cardAvatar.Page = 2
    $avatarHeadRow = New-Object System.Windows.Controls.DockPanel
    $avatarHeadRow.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
    $openDirBtn = New-SettingsButton -Ctx $ctx -Text '打开头像目录' -StyleKey 'FlatBtn'
    [System.Windows.Controls.DockPanel]::SetDock($openDirBtn, [System.Windows.Controls.Dock]::Left)
    $dirHint = New-SettingsText -Text 'assets\avatars\' -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $dirHint.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
    $dirHint.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [void]$avatarHeadRow.Children.Add($openDirBtn)
    [void]$avatarHeadRow.Children.Add($dirHint)
    [void]$cardAvatar.Body.Children.Add($avatarHeadRow)

    $openDirBtn.Add_Click({
        param($s, $e)
        try {
            if (-not (Test-Path -LiteralPath $ctx.AvatarsDir)) { New-Item -ItemType Directory -Path $ctx.AvatarsDir -Force | Out-Null }
            Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $ctx.AvatarsDir + '"')
        } catch { }
    }.GetNewClosure())

    $ctx.AvatarSlots = @()
    $avatarSlotCount = @(Get-ConfigToolIds -Config $ctx.Config).Count
    for ($ai = 0; $ai -lt $avatarSlotCount; $ai++) {
        $aRow = New-Object System.Windows.Controls.DockPanel
        $aRow.Margin = New-Object System.Windows.Thickness(0, 0, 0, 8)
        $aRow.LastChildFill = $true

        $previewHost = New-Object System.Windows.Controls.Grid
        $previewHost.Width = 42
        $previewHost.Height = 42
        $previewHost.Margin = New-Object System.Windows.Thickness(0, 0, 10, 0)
        $preview = New-Object System.Windows.Controls.Border
        $preview.Width = 42
        $preview.Height = 42
        $preview.CornerRadius = New-Object System.Windows.CornerRadius(21)
        $preview.BorderThickness = New-Object System.Windows.Thickness(1)
        $preview.BorderBrush = New-SettingsBrush $ctx.Theme.CardBorder
        $preview.Background = New-SettingsBrush (Get-SettingsHexTint -Hex $ctx.Theme.CardBg -Delta 12)
        $mono = New-SettingsText -Text '?' -Size 16 -Color $ctx.Theme.TextPrimary -Weight 'SemiBold' -Role 'TextPrimary'
        $mono.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Center
        $mono.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $mono.IsHitTestVisible = $false
        [void]$previewHost.Children.Add($preview)
        [void]$previewHost.Children.Add($mono)
        [System.Windows.Controls.DockPanel]::SetDock($previewHost, [System.Windows.Controls.Dock]::Left)
        [void]$aRow.Children.Add($previewHost)

        $btnStack = New-Object System.Windows.Controls.StackPanel
        $btnStack.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $btnStack.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [System.Windows.Controls.DockPanel]::SetDock($btnStack, [System.Windows.Controls.Dock]::Right)

        $changeBtn = New-SettingsButton -Ctx $ctx -Text '更换图片' -StyleKey 'FlatBtn'
        $resetBtn = New-SettingsButton -Ctx $ctx -Text '恢复徽章' -StyleKey 'GhostBtn'
        [void]$btnStack.Children.Add($changeBtn)
        [void]$btnStack.Children.Add($resetBtn)
        [void]$aRow.Children.Add($btnStack)

        $textStack = New-Object System.Windows.Controls.StackPanel
        $textStack.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $nameText = New-SettingsText -Text '' -Size 11.5 -Color $ctx.Theme.TextPrimary -Weight 'SemiBold' -Role 'TextPrimary'
        $hintText = New-SettingsText -Text '默认徽章' -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
        $hintText.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
        [void]$textStack.Children.Add($nameText)
        [void]$textStack.Children.Add($hintText)
        [void]$aRow.Children.Add($textStack)

        $changeBtn.Add_Click({
            param($s, $e)
            & $ctx.ChangeAvatar ([string]$s.Tag)
        }.GetNewClosure())
        $resetBtn.Add_Click({
            param($s, $e)
            & $ctx.RestoreAvatar ([string]$s.Tag)
        }.GetNewClosure())

        [void]$cardAvatar.Body.Children.Add($aRow)
        $ctx.AvatarSlots += @{
            Preview  = $preview
            Monogram = $mono
            NameText = $nameText
            HintText = $hintText
            ChangeBtn = $changeBtn
            ResetBtn = $resetBtn
            ToolId   = ''
        }
    }

    # ═════════════════ 页面 4：快捷键与隐私 ═════════════════
    $p3 = $ctx.Pages[3]
    $cardKeys = New-SettingsCard -Ctx $ctx -Parent $p3 -Title '已注册快捷键（只读）' -Keywords '快捷键 热键 Alt+Q Alt+1 冲突 回退 注册 Hotkey'
    $cardKeys.Page = 3

    $hkHead = New-Object System.Windows.Controls.DockPanel
    $hkHead.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)
    foreach ($pair in @(@('功能', 150), @('配置值', 150), @('生效值', 150), @('状态', 120))) {
        $hd = New-SettingsText -Text ([string]$pair[0]) -Size 10 -Color $ctx.Theme.TextSecondary -Weight 'SemiBold' -Role 'TextSecondary'
        $hd.Width = [double]$pair[1]
        [System.Windows.Controls.DockPanel]::SetDock($hd, [System.Windows.Controls.Dock]::Left)
        [void]$hkHead.Children.Add($hd)
    }
    [void]$cardKeys.Body.Children.Add($hkHead)

    $slotKeysConf = @($ctx.Config.SlotHotkeys)
    $slotKeysLive = @($State.ActiveSlotHotkeys)
    $hkRows = @(
        @{ Name = '全局同收同放'; Conf = [string]$ctx.Config.Hotkey; Live = [string]$State.ActiveHotkey },
        @{ Name = '单格全屏切换'; Conf = [string]$ctx.Config.ZoomHotkey; Live = [string]$State.ActiveZoomHotkey },
        @{ Name = 'Agent工作台/外部互切'; Conf = [string]$ctx.Config.AltTabToggleHotkey; Live = [string]$State.ActiveAltTabHotkey }
    )
    $hkSlotCount = [Math]::Max(@(Get-ConfigToolIds -Config $ctx.Config).Count, [Math]::Max($slotKeysConf.Count, $slotKeysLive.Count))
    for ($ki = 0; $ki -lt $hkSlotCount; $ki++) {
        $c = if ($ki -lt $slotKeysConf.Count) { [string]$slotKeysConf[$ki] } else { '' }
        $l = if ($ki -lt $slotKeysLive.Count) { [string]$slotKeysLive[$ki] } else { '' }
        $hkRows += @{ Name = ('槽位 {0} 聚焦' -f ($ki + 1)); Conf = $c; Live = $l }
    }
    foreach ($hr in $hkRows) {
        $rw = New-Object System.Windows.Controls.DockPanel
        $rw.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
        $nTb = New-SettingsText -Text ([string]$hr.Name) -Size 11 -Color $ctx.Theme.TextPrimary -Role 'TextPrimary'
        $nTb.Width = 150
        $cTb = New-SettingsText -Text ([string]$hr.Conf) -Size 11 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
        $cTb.Width = 150
        $lTb = New-SettingsText -Text $(if ([string]::IsNullOrWhiteSpace([string]$hr.Live)) { '未注册' } else { [string]$hr.Live }) -Size 11 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
        $lTb.Width = 150
        $conflict = (-not [string]::IsNullOrWhiteSpace([string]$hr.Conf)) -and (-not [string]::IsNullOrWhiteSpace([string]$hr.Live)) -and ([string]$hr.Conf -ne [string]$hr.Live)
        $sTb = New-SettingsText -Text $(if ($conflict) { '冲突回退' } elseif ([string]::IsNullOrWhiteSpace([string]$hr.Live)) { '未生效' } else { '已生效' }) -Size 11 -Color '#34D399'
        if ($conflict) { $sTb.Foreground = New-SettingsBrush '#FBBF24' }
        $sTb.Width = 120
        foreach ($el in @($nTb, $cTb, $lTb, $sTb)) {
            [System.Windows.Controls.DockPanel]::SetDock($el, [System.Windows.Controls.Dock]::Left)
            [void]$rw.Children.Add($el)
        }
        [void]$cardKeys.Body.Children.Add($rw)
    }
    $hkSummary = New-SettingsText -Text $('当前生效组合：' + [string]$State.HotkeySummary) -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $hkSummary.Margin = New-Object System.Windows.Thickness(0, 8, 0, 0)
    [void]$cardKeys.Body.Children.Add($hkSummary)

    $cardIp = New-SettingsCard -Ctx $ctx -Parent $p3 -Title '顶栏 IP 隐私打码' -Keywords 'IP 隐私 打码 隐藏 绿点 代理 PG IpPrivacyMode'
    $cardIp.Page = 3
    $rowIp = New-SettingsRow -Ctx $ctx -Card $cardIp -Label 'PG 出口 IP 显示' -Hint '立即刷新顶栏右上角 PG: 文本'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowIp.Host -GroupName 'IpPrivacy' -Labels @('完整', '打码', '仅绿点', '隐藏') -Values @('Full', 'Masked', 'DotOnly', 'Hidden') -Current ([string]$ctx.Config.IpPrivacyMode) -OnChanged {
        param([string]$v)
        $ctx.Config.IpPrivacyMode = $v
        & $ctx.Persist
        if ($null -ne $ctx.IpPreview) {
            $ctx.IpPreview.Text = ('示例：' + (Format-IpPrivacyText -Ip '203.0.113.45' -Mode $v))
        }
        try { if ($null -ne $ctx.State.RefreshProxyDisplay) { & $ctx.State.RefreshProxyDisplay } } catch { }
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'IpPrivacyMode'; Seg = 'IpPrivacy'; MapOn = $null; MapOff = $null }

    $ipPreview = New-SettingsText -Text ('示例：' + (Format-IpPrivacyText -Ip '203.0.113.45' -Mode ([string]$ctx.Config.IpPrivacyMode))) -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    [void]$cardIp.Body.Children.Add($ipPreview)

    # ═════════════════ 页面 5：诊断与维护 ═════════════════
    $p4 = $ctx.Pages[4]
    $cardPerf = New-SettingsCard -Ctx $ctx -Parent $p4 -Title '性能与自动维护' -Keywords '性能 原生 编译 缓存 冷启动 唤醒 自动归位 日志 轮转 EnableNativeDllCache AutoAlignOnWake EnableLogRotation LogMaxSizeMB'
    $cardPerf.Page = 4

    $rowNativeCache = New-SettingsRow -Ctx $ctx -Card $cardPerf -Label '原生组件编译缓存' -Hint '缓存 Win32Native 编译结果以加速冷启动（下次启动生效）'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowNativeCache.Host -GroupName 'NativeDllCache' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ($ctx.Config.PSObject.Properties['EnableNativeDllCache'] -and [bool]$ctx.Config.EnableNativeDllCache) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.EnableNativeDllCache = $on
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.EnableNativeDllCache = $on }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'EnableNativeDllCache'; Seg = 'NativeDllCache'; MapOn = 'on'; MapOff = 'off' }

    $rowWakeAlign = New-SettingsRow -Ctx $ctx -Card $cardPerf -Label '唤醒与切屏自动归位' -Hint '锁屏解锁、睡眠唤醒或分辨率变化后自动重新对齐窗口'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowWakeAlign.Host -GroupName 'AutoAlignOnWake' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ($ctx.Config.PSObject.Properties['AutoAlignOnWake'] -and [bool]$ctx.Config.AutoAlignOnWake) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.AutoAlignOnWake = $on
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.AutoAlignOnWake = $on }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'AutoAlignOnWake'; Seg = 'AutoAlignOnWake'; MapOn = 'on'; MapOff = 'off' }

    $rowLogRot = New-SettingsRow -Ctx $ctx -Card $cardPerf -Label '日志自动轮转' -Hint '单日志文件超过 2MB 时自动备份轮转，防止长期运行膨胀'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowLogRot.Host -GroupName 'LogRotation' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ($ctx.Config.PSObject.Properties['EnableLogRotation'] -and [bool]$ctx.Config.EnableLogRotation) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.EnableLogRotation = $on
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.EnableLogRotation = $on }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'EnableLogRotation'; Seg = 'LogRotation'; MapOn = 'on'; MapOff = 'off' }

    # ── 任务完成提醒（AI 任务完成提示 + 手机 Webhook 推送）────────
    $cardTask = New-SettingsCard -Ctx $ctx -Parent $p4 -Title '任务完成提醒' -Keywords '任务 完成 提醒 通知 绿点 提示音 气泡 Webhook 手机 推送 企业微信 Server酱 PushPlus 自定义 摘要 预览 待确认 收件箱 静音 NeedsInput Inbox EnableTaskWatcher TaskNotifyBadge TaskNotifySound TaskNotifyToast TaskNotifyWebhook TaskNotifyWebhookIncludePreview WebhookProvider WebhookUrl TaskBusyMinSeconds TaskIdleConfirmSeconds GeminiIsolatedProfile Gemini 隔离 独立浏览器 user-data-dir 误报'
    $cardTask.Page = 4

    $rowTaskOn = New-SettingsRow -Ctx $ctx -Card $cardTask -Label '任务完成提醒' -Hint '总开关：关闭后不亮灯、不响铃、不推送'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowTaskOn.Host -GroupName 'TaskWatcher' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ($ctx.Config.PSObject.Properties['EnableTaskWatcher'] -and [bool]$ctx.Config.EnableTaskWatcher) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.EnableTaskWatcher = $on
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.EnableTaskWatcher = $on }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'EnableTaskWatcher'; Seg = 'TaskWatcher'; MapOn = 'on'; MapOff = 'off' }

    # Gemini 独立浏览器隔离：让 Gemini 槽位用独立 --user-data-dir，拥有独占进程树
    $rowGeminiIsolated = New-SettingsRow -Ctx $ctx -Card $cardTask -Label 'Gemini 独立浏览器隔离' -Hint 'Gemini 槽位改用独立 Edge 进程，不再和日常浏览共用'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowGeminiIsolated.Host -GroupName 'GeminiIsolated' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ($ctx.Config.PSObject.Properties['GeminiIsolatedProfile'] -and [bool]$ctx.Config.GeminiIsolatedProfile) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.GeminiIsolatedProfile = $on
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.GeminiIsolatedProfile = $on }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'GeminiIsolatedProfile'; Seg = 'GeminiIsolated'; MapOn = 'on'; MapOff = 'off' }

    $geminiHint = New-SettingsText -Text '开启后 Gemini 使用独立 Edge 进程，彻底避免日常看网页触发误报（首次开启需重新登录一次 Google）。' -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $geminiHint.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $geminiHint.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10)
    $geminiHint.Tag = 'TextSecondary'
    [void]$cardTask.Body.Children.Add($geminiHint)

    $rowTaskBadge = New-SettingsRow -Ctx $ctx -Card $cardTask -Label '顶栏绿点指示' -Hint '完成时槽位胶囊亮绿色圆点，聚焦后自动熄灭'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowTaskBadge.Host -GroupName 'TaskBadge' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ($ctx.Config.PSObject.Properties['TaskNotifyBadge'] -and [bool]$ctx.Config.TaskNotifyBadge) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.TaskNotifyBadge = $on
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.TaskNotifyBadge = $on }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'TaskNotifyBadge'; Seg = 'TaskBadge'; MapOn = 'on'; MapOff = 'off' }

    $rowTaskSound = New-SettingsRow -Ctx $ctx -Card $cardTask -Label '轻提示音' -Hint '完成时播放系统 Asterisk 轻提示音'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowTaskSound.Host -GroupName 'TaskSound' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ($ctx.Config.PSObject.Properties['TaskNotifySound'] -and [bool]$ctx.Config.TaskNotifySound) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.TaskNotifySound = $on
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.TaskNotifySound = $on }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'TaskNotifySound'; Seg = 'TaskSound'; MapOn = 'on'; MapOff = 'off' }

    $rowTaskToast = New-SettingsRow -Ctx $ctx -Card $cardTask -Label '系统气泡通知' -Hint '通过托盘图标弹 Windows 气泡提示'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowTaskToast.Host -GroupName 'TaskToast' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ($ctx.Config.PSObject.Properties['TaskNotifyToast'] -and [bool]$ctx.Config.TaskNotifyToast) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.TaskNotifyToast = $on
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.TaskNotifyToast = $on }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'TaskNotifyToast'; Seg = 'TaskToast'; MapOn = 'on'; MapOff = 'off' }

    $rowTaskHook = New-SettingsRow -Ctx $ctx -Card $cardTask -Label '手机 Webhook 推送' -Hint '完成时后台异步推送到手机（5s 超时，失败只记日志）'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowTaskHook.Host -GroupName 'TaskWebhook' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ($ctx.Config.PSObject.Properties['TaskNotifyWebhook'] -and [bool]$ctx.Config.TaskNotifyWebhook) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.TaskNotifyWebhook = $on
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.TaskNotifyWebhook = $on }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'TaskNotifyWebhook'; Seg = 'TaskWebhook'; MapOn = 'on'; MapOff = 'off' }

    $rowHookPreview = New-SettingsRow -Ctx $ctx -Card $cardTask -Label 'Webhook 附带回复摘要' -Hint '默认关闭以防敏感内容走公网；本机顶栏与收件箱始终显示摘要'
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowHookPreview.Host -GroupName 'TaskWebhookPreview' -Labels @('开启', '关闭') -Values @('on', 'off') -Current $(if ($ctx.Config.PSObject.Properties['TaskNotifyWebhookIncludePreview'] -and [bool]$ctx.Config.TaskNotifyWebhookIncludePreview) { 'on' } else { 'off' }) -OnChanged {
        param([string]$v)
        $on = ($v -eq 'on')
        $ctx.Config.TaskNotifyWebhookIncludePreview = $on
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.TaskNotifyWebhookIncludePreview = $on }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'TaskNotifyWebhookIncludePreview'; Seg = 'TaskWebhookPreview'; MapOn = 'on'; MapOff = 'off' }

    # 前台防打扰策略（三选一 + 实时说明）
    $rowTaskFocus = New-SettingsRow -Ctx $ctx -Card $cardTask -Label '前台防打扰' -Hint '窗口在前台时是否还提醒（挂机 AFK 自动放行）'
    $currentFocusPolicy = 'SmartAfk'
    if ($ctx.Config.PSObject.Properties['TaskNotifyFocusPolicy']) { $currentFocusPolicy = Resolve-TaskNotifyFocusPolicy -Value ([string]$ctx.Config.TaskNotifyFocusPolicy) }
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowTaskFocus.Host -GroupName 'TaskFocusPolicy' -Labels @('智能AFK', '总是提醒', '前台静默') -Values @('SmartAfk', 'Always', 'MuteFocused') -Current $currentFocusPolicy -OnChanged {
        param([string]$v)
        $pol = Resolve-TaskNotifyFocusPolicy -Value $v
        $ctx.Config.TaskNotifyFocusPolicy = $pol
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.TaskNotifyFocusPolicy = $pol }
        & $ctx.Persist
        & $ctx.RefreshFocusPolicyHint
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'TaskNotifyFocusPolicy'; Seg = 'TaskFocusPolicy'; MapOn = $null; MapOff = $null }

    $focusHint = New-SettingsText -Text '' -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $focusHint.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $focusHint.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10)
    $focusHint.Tag = 'TextSecondary'
    [void]$cardTask.Body.Children.Add($focusHint)
    $ctx.FocusPolicyHint = $focusHint
    $ctx.RefreshFocusPolicyHint = {
        if ($null -eq $ctx.FocusPolicyHint) { return }
        $pol = 'SmartAfk'
        if ($null -ne $ctx.Config -and $ctx.Config.PSObject.Properties['TaskNotifyFocusPolicy']) {
            $pol = Resolve-TaskNotifyFocusPolicy -Value ([string]$ctx.Config.TaskNotifyFocusPolicy)
        }
        $hintText = switch ($pol) {
            'Always' { '总是提醒：不管窗口在不在前台、人在不在电脑前，只要长任务跑完就推。' }
            'MuteFocused' { '前台静默：窗口在前台就一律拦截。' }
            default { '智能AFK（默认）：窗口在前台且 15 秒内动过键鼠才拦截；超过 15 秒没动（挂机/离开电脑）照常提醒和推微信。' }
        }
        $ctx.FocusPolicyHint.Text = [string]$hintText
    }.GetNewClosure()
    & $ctx.RefreshFocusPolicyHint

    # 最短任务时长（过滤短问答）
    $rowTaskBusy = New-SettingsRow -Ctx $ctx -Card $cardTask -Label '最短任务时长' -Hint '忙碌至少超过该时长才算一次长任务'
    $currentBusyMin = 15
    if ($ctx.Config.PSObject.Properties['TaskBusyMinSeconds']) { $currentBusyMin = [int]$ctx.Config.TaskBusyMinSeconds }
    if (@(10, 15, 30, 60) -notcontains $currentBusyMin) {
        # 兼容手改过的非档位值：就近归到最接近的档位用于回显，配置本身不动
        $nearest = 15
        $bestDiff = [int]::MaxValue
        foreach ($opt in @(10, 15, 30, 60)) {
            $diff = [Math]::Abs($currentBusyMin - $opt)
            if ($diff -lt $bestDiff) { $bestDiff = $diff; $nearest = $opt }
        }
        $currentBusyMin = $nearest
    }
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowTaskBusy.Host -GroupName 'TaskBusyDuration' -Labels @('10秒', '15秒', '30秒', '60秒') -Values @('10', '15', '30', '60') -Current ([string]$currentBusyMin) -OnChanged {
        param([string]$v)
        $sec = 15
        try { $sec = [int]$v } catch { $sec = 15 }
        if ($sec -lt 2) { $sec = 2 }
        if ($sec -gt 60) { $sec = 60 }
        $ctx.Config.TaskBusyMinSeconds = $sec
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.TaskBusyMinSeconds = $sec }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'TaskBusyMinSeconds'; Seg = 'TaskBusyDuration'; MapOn = $null; MapOff = $null }

    $busyHint = New-SettingsText -Text '仅当 AI 持续忙碌超过该时长后安静下来，才会触发提醒与微信推送，过滤普通短问答。' -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $busyHint.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $busyHint.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10)
    $busyHint.Tag = 'TextSecondary'
    [void]$cardTask.Body.Children.Add($busyHint)

    $rowHookProto = New-SettingsRow -Ctx $ctx -Card $cardTask -Label '推送协议' -Hint '企业微信机器人 / Server酱 / PushPlus / 自定义 JSON'
    $currentProvider = 'WeCom'
    if ($ctx.Config.PSObject.Properties['WebhookProvider']) { $currentProvider = (Resolve-WebhookProvider -Value ([string]$ctx.Config.WebhookProvider)) }
    [void](New-SettingsSeg -Ctx $ctx -Parent $rowHookProto.Host -GroupName 'WebhookProvider' -Labels @('企业微信', 'Server酱', 'PushPlus', '自定义') -Values @('WeCom', 'ServerChan', 'PushPlus', 'CustomJson') -Current $currentProvider -OnChanged {
        param([string]$v)
        $prov = Resolve-WebhookProvider -Value $v
        $ctx.Config.WebhookProvider = $prov
        if ($null -ne $ctx.State -and $null -ne $ctx.State.Config) { $ctx.State.Config.WebhookProvider = $prov }
        & $ctx.Persist
    }.GetNewClosure())
    $ctx.SegBinders += @{ Field = 'WebhookProvider'; Seg = 'WebhookProvider'; MapOn = $null; MapOff = $null }

    $rowHookUrl = New-SettingsRow -Ctx $ctx -Card $cardTask -Label 'Webhook URL' -Hint '含 Key/Token 的推送地址（防抖 220ms 落盘）'
    $hookBox = New-Object System.Windows.Controls.TextBox
    $hookBox.Text = [string]$ctx.Config.WebhookUrl
    $hookBox.Width = 300
    $hookBox.Height = 26
    $hookBox.Padding = New-Object System.Windows.Thickness(7, 3, 7, 3)
    $hookBox.FontSize = 11
    $hookBox.VerticalContentAlignment = [System.Windows.VerticalAlignment]::Center
    $hookBox.Background = New-SettingsBrush '#131722'
    $hookBox.Foreground = New-SettingsBrush '#E5E7EB'
    $hookBox.BorderBrush = New-SettingsBrush '#374151'
    $hookBox.CaretBrush = New-SettingsBrush '#93C5FD'
    $hookBox.Tag = 'WebhookUrlInput'
    [void]$rowHookUrl.Host.Children.Add($hookBox)
    $ctx.WebhookBox = $hookBox
    $hookBox.Add_TextChanged({
        param($s, $e)
        if ([bool]$ctx.Suppress) { return }
        if ($null -eq $ctx.HookUrlTimer) {
            $tUrl = New-Object System.Windows.Threading.DispatcherTimer
            $tUrl.Interval = [TimeSpan]::FromMilliseconds(220)
            $tUrl.Tag = $ctx
            $tUrl.Add_Tick({
                param($ts, $te)
                $ts.Stop()
                $c = $ts.Tag
                if ($null -eq $c -or $null -eq $c.WebhookBox) { return }
                $val = ([string]$c.WebhookBox.Text).Trim()
                $c.Config.WebhookUrl = $val
                if ($null -ne $c.State -and $null -ne $c.State.Config) { $c.State.Config.WebhookUrl = $val }
                & $c.Persist
            }.GetNewClosure())
            $ctx.HookUrlTimer = $tUrl
        }
        $ctx.HookUrlTimer.Stop()
        $ctx.HookUrlTimer.Start()
    }.GetNewClosure())

    $rowHookTest = New-SettingsRow -Ctx $ctx -Card $cardTask -Label '发送测试消息' -Hint '后台异步发送，绝不阻塞设置窗口'
    $btnHookTest = New-SettingsButton -Ctx $ctx -Text '发送测试消息' -StyleKey 'FlatBtn'
    [void]$rowHookTest.Host.Children.Add($btnHookTest)
    $ctx.WebhookTestBtn = $btnHookTest
    $hookStatus = New-SettingsText -Text '' -Size 10.5 -Color '#9CA3AF' -Role 'TextSecondary'
    $hookStatus.Margin = New-Object System.Windows.Thickness(8, 0, 0, 0)
    $hookStatus.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [void]$rowHookTest.Host.Children.Add($hookStatus)
    $ctx.WebhookTestStatus = $hookStatus
    $btnHookTest.Add_Click({
        param($s, $e)
        # 防连点泄漏：旧任务没结束就再点一次，先异步中止并回收，绝不并存两个后台实例
        if ($null -ne $ctx.WebhookTestJob) {
            try { $oldJob = $ctx.WebhookTestJob; $ctx.WebhookTestJob = $null; [void]$oldJob.PowerShell.BeginStop($null, $null); [Workbench.Native.Win32Api]::DisposeOnThreadPool($oldJob.PowerShell) } catch { }
        }
        try {
            $appName = Get-WorkbenchDisplayName -Config $ctx.Config
            $prov = 'WeCom'
            if ($ctx.Config.PSObject.Properties['WebhookProvider']) { $prov = (Resolve-WebhookProvider -Value ([string]$ctx.Config.WebhookProvider)) }
            $testMsg = ('[{0}] 测试消息：任务完成提醒已接通' -f $appName)
            $req = Build-WebhookRequest -Provider $prov -Url ([string]$ctx.WebhookBox.Text) -Message $testMsg -AppDisplayName $appName -ToolName '测试' -DurationSec 0
            if (-not $req.Valid) {
                $ctx.WebhookTestStatus.Text = '请先填写 URL'
                $ctx.WebhookTestStatus.Foreground = New-SettingsBrush '#FBBF24'
                return
            }
            $job = Send-WebhookNotificationAsync -Request $req -TimeoutMs 5000
            if ($null -eq $job) {
                $ctx.WebhookTestStatus.Text = '发送失败'
                $ctx.WebhookTestStatus.Foreground = New-SettingsBrush '#F87171'
                return
            }
            $ctx.WebhookTestStatus.Text = '已发送'
            $ctx.WebhookTestStatus.Foreground = New-SettingsBrush '#34D399'
            $ctx.WebhookTestStatus.ToolTip = ''
            if ($null -eq $ctx.WebhookTestTimer) {
                $tTest = New-Object System.Windows.Threading.DispatcherTimer
                $tTest.Interval = [TimeSpan]::FromMilliseconds(400)
                $tTest.Tag = $ctx
                $tTest.Add_Tick({
                    param($ts, $te)
                    $c = $ts.Tag
                    if ($null -eq $c) { $ts.Stop(); return }
                    $jb = $c.WebhookTestJob
                    if ($null -eq $jb) { $ts.Stop(); return }
                    $done = $false
                    try { $done = [bool]$jb.Handle.IsCompleted } catch { $done = $true }
                    if (-not $done) {
                        if (([DateTime]::UtcNow - [datetime]$jb.StartedUtc).TotalSeconds -lt 10) { return }
                        # 超过 10s 仍未完成：EndInvoke 会同步等待流水线，直接把 UI 线程卡死。
                        # 改为异步中止 + 释放，并把状态标成超时。
                        $ts.Stop()
                        try { [void]$jb.PowerShell.BeginStop($null, $null) } catch { }
                        try { [Workbench.Native.Win32Api]::DisposeOnThreadPool($jb.PowerShell) } catch { }
                        $c.WebhookTestJob = $null
                        if ($null -ne $c.WebhookTestStatus) {
                            $c.WebhookTestStatus.Text = '发送超时'
                            $c.WebhookTestStatus.Foreground = New-SettingsBrush '#F87171'
                        }
                        return
                    }
                    $ts.Stop()
                    $resultText = ''
                    try {
                        $out = @($jb.PowerShell.EndInvoke($jb.Handle))
                        $resultText = (@($out | ForEach-Object { [string]$_ }) -join ' ').Trim()
                    } catch { $resultText = 'FAIL ' + $_.Exception.Message }
                    try { $jb.PowerShell.Dispose() } catch { }
                    $c.WebhookTestJob = $null
                    if ($resultText.StartsWith('OK')) {
                        $c.WebhookTestStatus.Text = '已发送'
                        $c.WebhookTestStatus.Foreground = New-SettingsBrush '#34D399'
                    } else {
                        $c.WebhookTestStatus.Text = '发送失败'
                        $c.WebhookTestStatus.Foreground = New-SettingsBrush '#F87171'
                        $c.WebhookTestStatus.ToolTip = $resultText
                    }
                }.GetNewClosure())
                $ctx.WebhookTestTimer = $tTest
            }
            $ctx.WebhookTestJob = $job
            $ctx.WebhookTestTimer.Stop()
            $ctx.WebhookTestTimer.Start()
        } catch { }
    }.GetNewClosure())

    $cardDiag = New-SettingsCard -Ctx $ctx -Parent $p4 -Title '实时状态' -Keywords '诊断 状态 PID 模式 槽位 在线 离线 HWND 窗口'
    $cardDiag.Page = 4
    $ctx.Diag.PidText = New-SettingsText -Text 'Agent工作台 PID：读取中…' -Size 11 -Color $ctx.Theme.TextPrimary -Role 'TextPrimary'
    $ctx.Diag.PidText.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
    [void]$cardDiag.Body.Children.Add($ctx.Diag.PidText)
    $ctx.Diag.ModeText = New-SettingsText -Text '当前模式：读取中…' -Size 11 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $ctx.Diag.ModeText.Margin = New-Object System.Windows.Thickness(0, 0, 0, 10)
    [void]$cardDiag.Body.Children.Add($ctx.Diag.ModeText)

    $ctx.Diag.Rows = @()
    $diagSlotCount = @(Get-ConfigToolIds -Config $ctx.Config).Count
    for ($di = 0; $di -lt $diagSlotCount; $di++) {
        $dRow = New-Object System.Windows.Controls.DockPanel
        $dRow.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
        $dName = New-SettingsText -Text ('槽位 {0}' -f ($di + 1)) -Size 11 -Color $ctx.Theme.TextPrimary -Role 'TextPrimary'
        $dName.Width = 150
        $dState = New-SettingsText -Text '—' -Size 11 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
        $dState.Width = 110
        $dHwnd = New-SettingsText -Text '—' -Size 10.5 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
        foreach ($el in @($dName, $dState, $dHwnd)) {
            [System.Windows.Controls.DockPanel]::SetDock($el, [System.Windows.Controls.Dock]::Left)
            [void]$dRow.Children.Add($el)
        }
        [void]$cardDiag.Body.Children.Add($dRow)
        $ctx.Diag.Rows += @{ Name = $dName; State = $dState; Hwnd = $dHwnd }
    }

    $cardOps = New-SettingsCard -Ctx $ctx -Parent $p4 -Title '快捷操作' -Keywords '诊断与维护 重开 DSH WorkBuddy 日志 日志目录 workbench.log 配置 还原 紧急 维护 使用说明书 使用手册 文档 帮助 explorer 资源管理器'
    $cardOps.Page = 4
    $opsPanel = New-Object System.Windows.Controls.WrapPanel
    [void]$cardOps.Body.Children.Add($opsPanel)

    $btnRestart = New-SettingsButton -Ctx $ctx -Text '重开 DSH/WB' -StyleKey 'FlatBtn'
    $btnRestart.Margin = New-Object System.Windows.Thickness(0, 0, 8, 8)
    $btnLog = New-SettingsButton -Ctx $ctx -Text '打开 workbench.log' -StyleKey 'FlatBtn'
    $btnLog.Margin = New-Object System.Windows.Thickness(0, 0, 8, 8)
    $btnCfg = New-SettingsButton -Ctx $ctx -Text '打开 config.json' -StyleKey 'FlatBtn'
    $btnCfg.Margin = New-Object System.Windows.Thickness(0, 0, 8, 8)
    $btnRestore = New-SettingsButton -Ctx $ctx -Text '一键紧急还原全部窗口' -StyleKey 'FlatBtn'
    $btnRestore.Margin = New-Object System.Windows.Thickness(0, 0, 8, 8)
    # 两个维护快捷入口：说明书（默认程序打开）/ 日志目录（资源管理器打开）
    $btnManual = New-SettingsButton -Ctx $ctx -Text '打开使用说明书' -StyleKey 'FlatBtn' -Role 'BtnManual'
    $btnManual.Margin = New-Object System.Windows.Thickness(0, 0, 8, 8)
    $btnLogDir = New-SettingsButton -Ctx $ctx -Text '打开日志目录' -StyleKey 'FlatBtn' -Role 'BtnLogDir'
    $btnLogDir.Margin = New-Object System.Windows.Thickness(0, 0, 8, 8)
    foreach ($b in @($btnRestart, $btnLog, $btnCfg, $btnRestore, $btnManual, $btnLogDir)) { [void]$opsPanel.Children.Add($b) }

    # 快捷操作反馈行：文件缺失时给温和提示，不弹错误框
    $opsStatus = New-SettingsText -Text '' -Size 10 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
    $opsStatus.Margin = New-Object System.Windows.Thickness(0, 0, 0, 2)
    $opsStatus.TextWrapping = [System.Windows.TextWrapping]::Wrap
    $opsStatus.Tag = 'TextSecondary'
    [void]$cardOps.Body.Children.Add($opsStatus)
    $ctx.OpsStatus = $opsStatus
    $ctx.ManualBtn = $btnManual
    $ctx.LogDirBtn = $btnLogDir

    $btnRestart.Add_Click({
        param($s, $e)
        try {
            if ($null -ne $ctx.State.RestartCompact) { & $ctx.State.RestartCompact }
        } catch { }
    }.GetNewClosure())

    $btnLog.Add_Click({
        param($s, $e)
        try {
            $lp = Join-Path $ctx.RootDir 'workbench.log'
            if (-not (Test-Path -LiteralPath $lp)) { [System.IO.File]::WriteAllText($lp, '', (New-Object System.Text.UTF8Encoding($false))) }
            Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $lp + '"')
        } catch { }
    }.GetNewClosure())

    $btnCfg.Add_Click({
        param($s, $e)
        try {
            if (-not (Test-Path -LiteralPath $ctx.ConfigPath)) { Save-WorkbenchConfig -Config $ctx.Config -Path $ctx.ConfigPath | Out-Null }
            Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $ctx.ConfigPath + '"')
        } catch { }
    }.GetNewClosure())

    $btnRestore.Add_Click({
        param($s, $e)
        try {
            $restoreScript = Join-Path $ctx.RootDir 'Restore-AiWindows.ps1'
            if (Test-Path -LiteralPath $restoreScript) {
                Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $restoreScript + '"'))
            }
        } catch { }
    }.GetNewClosure())

    # 打开使用说明书.md（默认关联程序；缺 .md 关联时回退记事本；文件缺失只温和提示）
    $btnManual.Add_Click({
        param($s, $e)
        try {
            $manualPath = Join-Path ([string]$ctx.RootDir) '使用说明书.md'
            if (-not (Test-Path -LiteralPath $manualPath)) {
                $ctx.OpsStatus.Text = '没找到项目根目录的 使用说明书.md，可能被移动或改名了。'
                return
            }
            try {
                Start-Process -FilePath $manualPath
                $ctx.OpsStatus.Text = '已用默认程序打开 使用说明书.md'
            } catch {
                Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $manualPath + '"')
                $ctx.OpsStatus.Text = '系统未关联 .md 打开方式，已改用记事本打开。'
            }
        } catch {
            $ctx.OpsStatus.Text = ('打开使用说明书失败：' + $_.Exception.Message)
        }
    }.GetNewClosure())

    # 打开 workbench.log 所在目录（资源管理器；目录缺失时回退项目根目录）
    $btnLogDir.Add_Click({
        param($s, $e)
        try {
            $logFile = Join-Path ([string]$ctx.RootDir) 'workbench.log'
            try {
                if ($null -ne $ctx.State) {
                    # Hashtable / SynchronizedHashtable 的键不在 .PSObject.Properties 里，必须走 ContainsKey
                    $stateLogPath = ''
                    if ($ctx.State -is [hashtable]) {
                        if ($ctx.State.ContainsKey('LogPath')) { $stateLogPath = [string]$ctx.State['LogPath'] }
                    } elseif ($null -ne $ctx.State.PSObject.Properties['LogPath']) {
                        $stateLogPath = [string]$ctx.State.LogPath
                    }
                    if (-not [string]::IsNullOrWhiteSpace($stateLogPath)) { $logFile = $stateLogPath }
                }
            } catch { }
            $logDir = ''
            try { $logDir = Split-Path -Parent $logFile } catch { $logDir = '' }
            if ([string]::IsNullOrWhiteSpace($logDir) -or -not (Test-Path -LiteralPath $logDir)) { $logDir = [string]$ctx.RootDir }
            Start-Process -FilePath 'explorer.exe' -ArgumentList ('"' + $logDir + '"')
            $ctx.OpsStatus.Text = ('已在资源管理器打开日志目录：' + $logDir)
        } catch {
            $ctx.OpsStatus.Text = ('打开日志目录失败：' + $_.Exception.Message)
        }
    }.GetNewClosure())

    # ── 导航按钮 ─────────────────────────────────────────
    $navIcons = @('◈', '▦', '◐', '⌘', '◎')
    for ($ni = 0; $ni -lt 5; $ni++) {
        $nb = New-Object System.Windows.Controls.Button
        $nb.Style = $ctx.Window.FindResource('NavBtn')
        $stack = New-Object System.Windows.Controls.StackPanel
        $stack.Orientation = [System.Windows.Controls.Orientation]::Horizontal
        $ico = New-SettingsText -Text ([string]$navIcons[$ni]) -Size 12 -Color $ctx.Theme.TextSecondary
        $ico.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
        $ico.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $lbl = New-SettingsText -Text ([string]$ctx.NavKeys[$ni]) -Size 12 -Color $ctx.Theme.TextSecondary -Role 'TextSecondary'
        $lbl.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [void]$stack.Children.Add($ico)
        [void]$stack.Children.Add($lbl)
        $nb.Content = $stack
        $nb.Tag = $ni
        $navIndex = $ni
        $nb.Add_Click({
            param($s, $e)
            & $ctx.SelectPage ([int]$s.Tag)
        }.GetNewClosure())
        [void]$ctx.NavList.Children.Add($nb)
        $ctx.NavButtons += $nb
    }
    $ctx.NavHintText = $win.FindName('TxtNavHint')

    # ── 配置 -> 控件 同步（恢复默认 / 外部变更）────────────
    $ctx.SyncFromConfig = {
        $ctx.Suppress = $true
        try {
            foreach ($b in @($ctx.SegBinders)) {
                $field = [string]$b.Field
                $segName = [string]$b.Seg
                if (-not $ctx.Segs.ContainsKey($segName)) { continue }
                $v = $ctx.Config.$field
                $target = ''
                if ([bool]$v -eq $true -and -not [string]::IsNullOrWhiteSpace([string]$b.MapOn)) { $target = [string]$b.MapOn }
                elseif ([bool]$v -eq $false -and -not [string]::IsNullOrWhiteSpace([string]$b.MapOff)) { $target = [string]$b.MapOff }
                else { $target = [string]$v }
                $seg = $ctx.Segs[$segName]
                foreach ($rb in @($seg.Items)) {
                    $rb.IsChecked = ([string]$rb.Tag -eq $target)
                }
                & $ctx.RefreshSegState $segName
            }
            foreach ($b in @($ctx.SliderBinds)) {
                $field = [string]$b.Field
                $scale = [double]$b.Scale
                $val = [double]$ctx.Config.$field * $scale
                & $b.Slider.Set $val
            }
            if ($null -ne $ctx.WebhookBox) { $ctx.WebhookBox.Text = [string]$ctx.Config.WebhookUrl }
            if ($null -ne $ctx.RefreshFocusPolicyHint) { & $ctx.RefreshFocusPolicyHint }
            # 显示名输入框：清空代表「回落默认名」，因此只在有值时回填
            if ($null -ne $ctx.NameBox -and -not [string]::IsNullOrWhiteSpace([string]$ctx.Config.AppDisplayName)) {
                $ctx.NameBox.Text = [string]$ctx.Config.AppDisplayName
            }
            # 布局启用复选框 / 槽位启用复选框：从配置重建，避免「恢复默认」后界面与配置脱节
            if ($null -ne $ctx.LayoutChecks) {
                foreach ($kv in @($ctx.LayoutChecks.GetEnumerator())) {
                    $kMode = [string]$kv.Key
                    $chk = $kv.Value
                    if ($null -eq $chk) { continue }
                    $on = $false
                    if ($null -ne $ctx.Config.EnabledLayouts) { $on = (@($ctx.Config.EnabledLayouts) -contains $kMode) }
                    $chk.IsChecked = $on
                }
            }
            if ($null -ne $ctx.SlotChecks) {
                foreach ($kv in @($ctx.SlotChecks.GetEnumerator())) {
                    $kTid = [string]$kv.Key
                    $chk = $kv.Value
                    if ($null -eq $chk) { continue }
                    $on = $false
                    if ($null -ne $ctx.Config.Tools -and $ctx.Config.Tools.PSObject.Properties[$kTid]) {
                        $on = [bool]$ctx.Config.Tools.$kTid.Enabled
                    }
                    $chk.IsChecked = $on
                }
            }
            # 当前槽位编辑器跟随配置刷新（切到别的槽位再恢复默认也不会显示旧值）
            if ($null -ne $ctx.LoadSlotEditor -and -not [string]::IsNullOrWhiteSpace([string]$ctx.EditSlotId)) {
                [void](& $ctx.LoadSlotEditor $ctx.EditSlotId)
            }
            & $ctx.RefreshSceneCards
            & $ctx.RefreshThemeCards
            & $ctx.RefreshAvatarSlots
        } finally {
            $ctx.Suppress = $false
        }
    }.GetNewClosure()

    # ── 恢复默认 ─────────────────────────────────────────
    $btnReset = $win.FindName('BtnReset')
    $btnReset.Add_Click({
        param($s, $e)
        try {
            $reset = Reset-WorkbenchPreferenceDefaults -Config $ctx.Config
            $ctx.Config = $reset
            if ($null -ne $ctx.State) { $ctx.State.Config = $reset }
            $ctx.Theme = Get-WorkbenchThemePreset -Name ([string]$reset.ThemeName)
            & $ctx.SyncFromConfig
            & $ctx.ApplySettingsTheme
            & $ctx.Persist
            & $ctx.ApplyAll
            & $ctx.PushThemeToWorkbench
        } catch { }
    }.GetNewClosure())

    # ── 关闭 ─────────────────────────────────────────────
    $win.FindName('BtnClose').Add_Click({
        param($s, $e)
        try { $ctx.Window.Close() } catch { }
    }.GetNewClosure())

    $win.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Escape) {
            $e.Handled = $true
            try { $ctx.Window.Close() } catch { }
        }
    }.GetNewClosure())

    $ctx.TitleBar.Add_MouseLeftButtonDown({
        param($s, $e)
        if ($e.ChangedButton -eq [System.Windows.Input.MouseButton]::Left) {
            try { $ctx.Window.DragMove() } catch { }
        }
    }.GetNewClosure())

    $ctx.SearchBox.Add_TextChanged($ctx.ApplySearchHandler)

    # ── 诊断实时刷新 ─────────────────────────────────────
    $ctx.RefreshDiag = {
        if ($null -eq $ctx.State) { return }
        $st = $ctx.State
        $ctx.Diag.PidText.Text = 'Agent工作台脚本 PID：{0}（PowerShell 5.1 宿主进程）' -f $PID
        # 统一复用 Get-ModeDisplayLabel（含三格布局），不再各自硬编码 switch
        $modeName = '布局: ' + (Get-ModeDisplayLabel -Mode ([string]$ctx.Config.Mode))
        $ctx.Diag.ModeText.Text = ('当前模式：{0}　|　联动：{1}　|　单AltTab：{2}' -f $modeName, $(if ([bool]$ctx.Config.LinkGroupEnabled) { '开' } else { '关' }), $(if ([bool]$ctx.Config.SingleAltTabMode) { '开' } else { '关' }))
        $order = @(Get-ActiveSlotOrder -Config $ctx.Config)
        $slotHwnds = @(if ($null -ne $st.SlotHwnds) { $st.SlotHwnds } else { @() })
        $slotOffline = @(if ($null -ne $st.SlotOffline) { $st.SlotOffline } else { @() })
        $hiddenHwnds = @(if ($null -ne $st.ModeHiddenHwnds) { $st.ModeHiddenHwnds } else { @() })
        for ($i = 0; $i -lt @($ctx.Diag.Rows).Count; $i++) {
            $rowRef = $ctx.Diag.Rows[$i]
            if ($i -ge $order.Count) { $rowRef.Name.Text = '—'; $rowRef.State.Text = '—'; $rowRef.Hwnd.Text = '—'; continue }
            $tid = [string]$order[$i]
            $tool = $null
            if ($ctx.Config.Tools.PSObject.Properties[$tid]) { $tool = $ctx.Config.Tools.$tid }
            $dName = if ($null -ne $tool) { [string]$tool.DisplayName } else { $tid }
            $rowRef.Name.Text = ('{0}. {1}' -f ($i + 1), $dName)
            $h = if ($i -lt $slotHwnds.Count) { [IntPtr]$slotHwnds[$i] } else { [IntPtr]::Zero }
            $offline = if ($i -lt $slotOffline.Count) { [bool]$slotOffline[$i] } else { $true }
            # 隐藏位统一走 Test-SlotModeHidden（Triple1Plus2 / Triple1x3 的第 4 槽也算「替补/收起」）
            $isStandby = [bool](Test-SlotModeHidden -Mode ([string]$ctx.Config.Mode) -SlotIndex $i)
            $isHiddenMode = ($h -ne [IntPtr]::Zero) -and ($hiddenHwnds -contains $h)
            if ($offline) {
                $rowRef.State.Text = '● 离线'
                $rowRef.State.Foreground = New-SettingsBrush '#F87171'
            } elseif ($isStandby) {
                $rowRef.State.Text = '◐ 替补'
                $rowRef.State.Foreground = New-SettingsBrush '#FBBF24'
            } elseif ($isHiddenMode) {
                $rowRef.State.Text = '◑ 收起'
                $rowRef.State.Foreground = New-SettingsBrush '#93C5FD'
            } else {
                $rowRef.State.Text = '● 在线'
                $rowRef.State.Foreground = New-SettingsBrush '#34D399'
            }
            $rowRef.Hwnd.Text = if ($h -eq [IntPtr]::Zero) { 'HWND: —' } else { ('HWND: 0x{0:X}' -f $h.ToInt64()) }
        }
    }.GetNewClosure()

    $diagTimer = New-Object System.Windows.Threading.DispatcherTimer
    $diagTimer.Interval = [TimeSpan]::FromMilliseconds(1000)
    $diagTimer.Tag = $ctx
    $diagTimer.Add_Tick({
        param($s, $e)
        $c = $s.Tag
        if ($null -eq $c -or $c.IsClosed) { $s.Stop(); return }
        try { & $c.RefreshDiag } catch { }
    })
    $ctx.DiagTimer = $diagTimer

    # ── 生命周期 ─────────────────────────────────────────
    $win.Add_SourceInitialized({
        try {
            $helper = New-Object System.Windows.Interop.WindowInteropHelper($ctx.Window)
            $ctx.Hwnd = $helper.Handle
        } catch { }
    }.GetNewClosure())

    $win.Add_Closed({
        param($s, $e)
        # 先冲刷待保存的防抖改动，再停全部计时器（顺序不能反，否则最后 220ms 的输入会丢）
        try { [void](& $ctx.FlushAndStopTimers) } catch { }
        $ctx.IsClosed = $true
        try { if ($null -ne $ctx.OnClosed) { & $ctx.OnClosed $ctx } } catch { }
    }.GetNewClosure())

    # ── 首次装配 ─────────────────────────────────────────
    & $ctx.SelectPage 0
    & $ctx.ApplySettingsTheme
    & $ctx.SyncFromConfig
    $ipPreview.Text = ('示例：' + (Format-IpPrivacyText -Ip '203.0.113.45' -Mode ([string]$ctx.Config.IpPrivacyMode)))
    $ipPreview.Tag = 'IpPreview'
    $ctx.IpPreview = $ipPreview
    & $readAutoStart
    try { $segAutoStart.Items[0].IsChecked = $false; $segAutoStart.Items[1].IsChecked = $false } catch { }
    $autoStatus = $null
    try { $autoStatus = & $toggleScriptPath -Status | Select-Object -Last 1 } catch { $autoStatus = $null }
    if ($null -ne $autoStatus -and $autoStatus.PSObject.Properties['Enabled'] -and [bool]$autoStatus.Enabled) {
        $ctx.Suppress = $true
        try { $segAutoStart.Items[0].IsChecked = $true } catch { }
        $ctx.Suppress = $false
        & $ctx.RefreshSegState 'AutoStart'
    } else {
        $ctx.Suppress = $true
        try { $segAutoStart.Items[1].IsChecked = $true } catch { }
        $ctx.Suppress = $false
        & $ctx.RefreshSegState 'AutoStart'
    }
    & $ctx.RefreshDiag
    $diagTimer.Start()

    return $ctx
}

function Show-SettingsWindow {
    param([Parameter(Mandatory = $true)] $Context)
    if ($null -eq $Context -or $null -eq $Context.Window) { return [IntPtr]::Zero }
    if ($Context.IsClosed) { return [IntPtr]::Zero }
    if (-not $Context.Window.IsVisible) { $Context.Window.Show() }
    $Context.Window.Activate() | Out-Null
    try { [void]$Context.Window.Focus() } catch { }
    return [IntPtr]$Context.Hwnd
}

function Close-SettingsWindow {
    param([Parameter(Mandatory = $true)] $Context)
    if ($null -eq $Context) { return }
    # 与 Add_Closed 同一套收口：先同步刷盘待保存改动，再停全部计时器
    try { if ($null -ne $Context.FlushAndStopTimers) { [void](& $Context.FlushAndStopTimers) } } catch { }
    try {
        if ($null -ne $Context.Window) { $Context.Window.Close() }
    } catch { }
    $Context.IsClosed = $true
}
