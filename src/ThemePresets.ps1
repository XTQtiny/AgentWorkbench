#requires -Version 5.1
# ThemePresets.ps1 — 6 套内置皮肤主题（纯数据，无副作用）
# 本文件不读取磁盘、不修改全局状态，可被测试在任意 STA/MTA 下安全加载。
Set-StrictMode -Version Latest

function Get-WorkbenchThemeSource {
    return @(
        [PSCustomObject]@{
            Name          = 'DeepCharcoal'
            Label         = '深空炭黑'
            StageBg       = '#0D1017'
            CardBg        = '#161B26'
            CardBorder    = '#262E40'
            TopBarBg      = '#0F131C'
            Accent        = '#3B82F6'
            TextPrimary   = '#E5E7EB'
            TextSecondary = '#9CA3AF'
        },
        [PSCustomObject]@{
            Name          = 'TokyoNight'
            Label         = '午夜蓝灰'
            StageBg       = '#131624'
            CardBg        = '#1A1F33'
            CardBorder    = '#2A324D'
            TopBarBg      = '#161A2B'
            Accent        = '#7AA2F7'
            TextPrimary   = '#A9B1D6'
            TextSecondary = '#7F89B0'
        },
        [PSCustomObject]@{
            Name          = 'WarmDark'
            Label         = '暖炭护眼'
            StageBg       = '#141210'
            CardBg        = '#1E1B18'
            CardBorder    = '#332D28'
            TopBarBg       = '#181512'
            Accent        = '#E09145'
            TextPrimary   = '#E8E1D9'
            TextSecondary = '#A89C90'
        },
        [PSCustomObject]@{
            Name          = 'OledBlack'
            Label         = 'OLED 纯黑'
            StageBg       = '#000000'
            CardBg        = '#0C0C0E'
            CardBorder    = '#1F1F24'
            TopBarBg      = '#08080A'
            Accent        = '#60A5FA'
            TextPrimary   = '#F3F4F6'
            TextSecondary = '#9CA3AF'
        },
        [PSCustomObject]@{
            Name          = 'CyberPurple'
            Label         = '赛博暗紫'
            StageBg       = '#0F0B1A'
            CardBg        = '#19132B'
            CardBorder    = '#2E234D'
            TopBarBg      = '#130E22'
            Accent        = '#A855F7'
            TextPrimary   = '#EDE9FE'
            TextSecondary = '#A78BFA'
        },
        [PSCustomObject]@{
            Name          = 'FogBlue'
            Label         = '莫兰迪雾蓝'
            StageBg       = '#11181F'
            CardBg        = '#18222C'
            CardBorder    = '#283747'
            TopBarBg      = '#131B24'
            Accent        = '#38BDF8'
            TextPrimary   = '#E2E8F0'
            TextSecondary = '#94A3B8'
        }
    )
}

function Get-WorkbenchThemeList {
    # 每次返回全新副本，调用方修改不会污染内置定义
    $out = @()
    foreach ($t in @(Get-WorkbenchThemeSource)) {
        $out += [PSCustomObject]@{
            Name          = [string]$t.Name
            Label         = [string]$t.Label
            StageBg       = [string]$t.StageBg
            CardBg        = [string]$t.CardBg
            CardBorder    = [string]$t.CardBorder
            TopBarBg      = [string]$t.TopBarBg
            Accent        = [string]$t.Accent
            TextPrimary   = [string]$t.TextPrimary
            TextSecondary = [string]$t.TextSecondary
        }
    }
    return $out
}

function Get-WorkbenchThemePreset {
    param([string]$Name = 'DeepCharcoal')

    $list = @(Get-WorkbenchThemeList)
    $wanted = ''
    if (-not [string]::IsNullOrWhiteSpace($Name)) { $wanted = $Name.Trim() }

    if (-not [string]::IsNullOrWhiteSpace($wanted)) {
        foreach ($t in $list) {
            if ([string]::Equals([string]$t.Name, $wanted, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $t
            }
        }
    }
    # 默认回退：DeepCharcoal（首项）
    return $list[0]
}

function Test-WorkbenchThemePreset {
    param($Preset)
    if ($null -eq $Preset) { return $false }
    foreach ($f in @('Name', 'Label', 'StageBg', 'CardBg', 'CardBorder', 'TopBarBg', 'Accent', 'TextPrimary', 'TextSecondary')) {
        if (-not $Preset.PSObject.Properties[$f]) { return $false }
        if ([string]::IsNullOrWhiteSpace([string]$Preset.$f)) { return $false }
    }
    foreach ($c in @('StageBg', 'CardBg', 'CardBorder', 'TopBarBg', 'Accent', 'TextPrimary', 'TextSecondary')) {
        if ([string]$Preset.$c -notmatch '^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$') { return $false }
    }
    return $true
}