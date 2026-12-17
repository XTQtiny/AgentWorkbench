#requires -Version 5.1
Set-StrictMode -Version Latest

<#
  聚焦并粘贴（Alt+Shift+1~4）的纯逻辑层：
  只放「可离线判定」的部分——热键注册清单、剪贴板空值保护、粘贴计划。
  真正的剪贴板读取 / 聚焦 / SendKeys 由 MasterTopBarUI 在 UI 线程执行，便于单测进程内模拟。
#>

function Test-SlotPasteHotkeyEnabled {
    <# 总开关：EnableSlotPasteHotkeys（缺省视为开启，兼容旧配置）。 #>
    param([AllowNull()] $Config = $null)
    if ($null -eq $Config) { return $false }
    try {
        if ($Config.PSObject.Properties['EnableSlotPasteHotkeys']) { return [bool]$Config.EnableSlotPasteHotkeys }
    } catch { }
    return $true
}

function Get-ConfigSlotPasteHotkeys {
    <# 读取全部槽位的粘贴热键（默认 4 槽，配置新增槽位时自动按槽位数扩展）：数组长度不足补空串（空串 = 该槽不注册）。 #>
    param([AllowNull()] $Config = $null)
    $slotCount = 4
    if ($null -ne $Config) {
        try {
            if ($Config.PSObject.Properties['Tools'] -and $null -ne $Config.Tools) {
                $tCount = @($Config.Tools.PSObject.Properties | Where-Object { $null -ne $_.Value }).Count
                if ($tCount -gt $slotCount) { $slotCount = $tCount }
            }
            if ($Config.PSObject.Properties['SlotPasteHotkeys'] -and $null -ne $Config.SlotPasteHotkeys) {
                $kCount = @($Config.SlotPasteHotkeys).Count
                if ($kCount -gt $slotCount) { $slotCount = $kCount }
            }
        } catch { }
    }
    $result = @()
    for ($i = 0; $i -lt $slotCount; $i++) { $result += '' }
    if ($null -eq $Config) { return $result }
    $arr = @()
    try {
        if ($Config.PSObject.Properties['SlotPasteHotkeys'] -and $null -ne $Config.SlotPasteHotkeys) {
            $arr = @($Config.SlotPasteHotkeys)
        }
    } catch { $arr = @() }
    for ($i = 0; $i -lt $slotCount; $i++) {
        if ($i -lt $arr.Count) { $result[$i] = ([string]$arr[$i]).Trim() }
    }
    return $result
}

function Get-SlotPasteRegistrations {
    <#
      算出全部槽位该注册哪些粘贴热键：
        - EnableSlotPasteHotkeys=false -> 全部不注册；
        - SlotPasteHotkeys 里某一项置空 -> 仅该槽不注册（可单独关闭）；
        - 缺字段的旧配置 -> 回落到默认 Alt+Shift+1~N。
    #>
    param([AllowNull()] $Config = $null)
    $slotCount = 4
    if ($null -ne $Config) {
        try {
            if ($Config.PSObject.Properties['Tools'] -and $null -ne $Config.Tools) {
                $tCount = @($Config.Tools.PSObject.Properties | Where-Object { $null -ne $_.Value }).Count
                if ($tCount -gt $slotCount) { $slotCount = $tCount }
            }
            if ($Config.PSObject.Properties['SlotPasteHotkeys'] -and $null -ne $Config.SlotPasteHotkeys) {
                $kCount = @($Config.SlotPasteHotkeys).Count
                if ($kCount -gt $slotCount) { $slotCount = $kCount }
            }
        } catch { }
    }
    $defaults = @()
    for ($i = 0; $i -lt $slotCount; $i++) { $defaults += ("Alt+Shift+$($i + 1)") }
    $hasField = $false
    if ($null -ne $Config) {
        try { $hasField = [bool]($Config.PSObject.Properties['SlotPasteHotkeys'] -and $null -ne $Config.SlotPasteHotkeys) } catch { $hasField = $false }
    }
    $configured = if ($hasField) { @(Get-ConfigSlotPasteHotkeys -Config $Config) } else { $defaults }
    $enabled = Test-SlotPasteHotkeyEnabled -Config $Config

    $registrations = @()
    for ($i = 0; $i -lt $slotCount; $i++) {
        $key = if ($i -lt $configured.Count) { ([string]$configured[$i]).Trim() } else { '' }
        $isOn = ($enabled -and -not [string]::IsNullOrWhiteSpace($key))
        $registrations += [PSCustomObject]@{
            SlotIndex = $i
            Enabled   = $isOn
            Hotkey    = $key
        }
    }
    return $registrations
}

function New-SlotPastePlan {
    <#
      聚焦并粘贴的判定结果：
        - 剪贴板必须是「非空文本」，纯空白也算空 -> Allowed=$false, Reason='ClipboardEmpty'；
        - 粘贴只有 Ctrl+V（SendKeys '^v'），PressEnter 恒为 $false —— 严禁自动回车，发不发送由用户自己确认。
    #>
    param(
        [int]$SlotIndex = 0,
        [AllowNull()][string]$ClipboardText = ''
    )
    $text = if ($null -eq $ClipboardText) { '' } else { [string]$ClipboardText }
    $hasText = -not [string]::IsNullOrWhiteSpace($text)
    return [PSCustomObject]@{
        SlotIndex  = $SlotIndex
        Allowed    = $hasText
        Reason     = $(if ($hasText) { 'Ok' } else { 'ClipboardEmpty' })
        Keys       = 'Ctrl+V'
        SendKeys   = '^v'
        DelayMs    = 120
        PressEnter = $false
        TextLength = $text.Length
    }
}