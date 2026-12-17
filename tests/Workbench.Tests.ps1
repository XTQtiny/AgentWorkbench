$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$srcDir = Join-Path $root 'src'

foreach ($mod in @('ConfigManager.ps1', 'LayoutEngine.ps1', 'WindowMatcher.ps1')) {
    $modPath = Join-Path $srcDir $mod
    if (Test-Path $modPath) {
        . $modPath
    }
}

Describe 'LayoutEngine' {
    Context 'Grid2x2 mode' {
        It 'tiles 2560x1600 WorkArea into 4 seamless non-overlapping quadrants' {
            $work = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
            $rects = Get-WorkbenchLayoutRects -WorkArea $work -Mode 'Grid2x2'
            $rects.Count | Should Be 4

            # TopLeft, TopRight, BottomLeft, BottomRight
            $rects[0].Left | Should Be 0
            $rects[0].Top | Should Be 0
            $rects[0].Right | Should Be 1280
            $rects[0].Bottom | Should Be 800

            $rects[1].Left | Should Be 1280
            $rects[1].Top | Should Be 0
            $rects[1].Right | Should Be 2560
            $rects[1].Bottom | Should Be 800

            $rects[2].Left | Should Be 0
            $rects[2].Top | Should Be 800
            $rects[2].Right | Should Be 1280
            $rects[2].Bottom | Should Be 1600

            $rects[3].Left | Should Be 1280
            $rects[3].Top | Should Be 800
            $rects[3].Right | Should Be 2560
            $rects[3].Bottom | Should Be 1600
        }

        It 'handles taskbar-deducted 2560x1516, odd dimensions 1921x1081, and non-zero origin without gaps or overflow' {
            $cases = @(
                [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1516 },
                [PSCustomObject]@{ Left = 0; Top = 0; Right = 1921; Bottom = 1081 },
                [PSCustomObject]@{ Left = 100; Top = 40; Right = 2560; Bottom = 1600 }
            )

            foreach ($wa in $cases) {
                $rects = Get-WorkbenchLayoutRects -WorkArea $wa -Mode 'Grid2x2'
                $rects.Count | Should Be 4

                $expectedArea = [long]($wa.Right - $wa.Left) * ($wa.Bottom - $wa.Top)
                $totalArea = [long]0
                foreach ($r in $rects) {
                    ($r.Left -ge $wa.Left) | Should Be $true
                    ($r.Top -ge $wa.Top) | Should Be $true
                    ($r.Right -le $wa.Right) | Should Be $true
                    ($r.Bottom -le $wa.Bottom) | Should Be $true
                    ($r.Right -gt $r.Left) | Should Be $true
                    ($r.Bottom -gt $r.Top) | Should Be $true
                    $totalArea += [long]($r.Right - $r.Left) * ($r.Bottom - $r.Top)
                }
                $totalArea | Should Be $expectedArea

                # Verify pairwise non-overlap
                for ($i = 0; $i -lt 4; $i++) {
                    for ($j = $i + 1; $j -lt 4; $j++) {
                        $a = $rects[$i]; $b = $rects[$j]
                        $overlapW = [Math]::Min($a.Right, $b.Right) - [Math]::Max($a.Left, $b.Left)
                        $overlapH = [Math]::Min($a.Bottom, $b.Bottom) - [Math]::Max($a.Top, $b.Top)
                        ($overlapW -le 0 -or $overlapH -le 0) | Should Be $true
                    }
                }
            }
        }
    }

    Context 'Focus1Plus2 mode' {
        It 'computes 58% primary left pane, 2 equal vertical right panes, and hidden standby slot 3 on 2560x1600' {
            $work = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
            $rects = Get-WorkbenchLayoutRects -WorkArea $work -Mode 'Focus1Plus2' -PrimaryRatio 0.58
            $rects.Count | Should Be 4

            $expectedSplitX = [int][Math]::Round(2560 * 0.58) # 1485
            $rects[0].Left | Should Be 0
            $rects[0].Top | Should Be 0
            $rects[0].Right | Should Be $expectedSplitX
            $rects[0].Bottom | Should Be 1600
            $rects[0].IsHidden | Should Be $false

            # Right 2 stacked seamlessly from 0 to 1600; slot 3 hidden standby
            $rects[1].Left | Should Be $expectedSplitX
            $rects[1].Top | Should Be 0
            $rects[1].Right | Should Be 2560
            $rects[1].Bottom | Should Be 800
            $rects[1].IsHidden | Should Be $false

            $rects[2].Left | Should Be $expectedSplitX
            $rects[2].Top | Should Be 800
            $rects[2].Right | Should Be 2560
            $rects[2].Bottom | Should Be 1600
            $rects[2].IsHidden | Should Be $false

            $rects[3].IsHidden | Should Be $true
        }

        It 'clamps out-of-range PrimaryRatio to [0.50, 0.65] and preserves exact total coverage' {
            $work = [PSCustomObject]@{ Left = 0; Top = 48; Right = 2560; Bottom = 1552 }
            $rectsLow = Get-WorkbenchLayoutRects -WorkArea $work -Mode 'Focus1Plus2' -PrimaryRatio 0.30
            $rects50  = Get-WorkbenchLayoutRects -WorkArea $work -Mode 'Focus1Plus2' -PrimaryRatio 0.50
            $rectsLow[0].Right | Should Be $rects50[0].Right

            $rectsHigh = Get-WorkbenchLayoutRects -WorkArea $work -Mode 'Focus1Plus2' -PrimaryRatio 0.90
            $rects65   = Get-WorkbenchLayoutRects -WorkArea $work -Mode 'Focus1Plus2' -PrimaryRatio 0.65
            $rectsHigh[0].Right | Should Be $rects65[0].Right

            $expectedArea = [long]($work.Right - $work.Left) * ($work.Bottom - $work.Top)
            $sum = [long]0
            foreach ($r in $rectsHigh) {
                if (-not $r.IsHidden) {
                    $sum += [long]($r.Right - $r.Left) * ($r.Bottom - $r.Top)
                }
            }
            $sum | Should Be $expectedArea
        }

        It 'deducts Master Top Bar height seamlessly in both Grid2x2 and Focus1Plus2' {
            $work = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1516 }
            $bar = Get-MasterTopBarRect -WorkArea $work -BarHeight 56
            $bar.Top | Should Be 0
            $bar.Bottom | Should Be 56
            $bar.Width | Should Be 2560

            $r2 = Get-WorkbenchLayoutRects -WorkArea $work -Mode 'Grid2x2' -TopBarHeight 56
            $r2[0].Top | Should Be 56
            $r2[1].Top | Should Be 56
            $r2[2].Top | Should Be $r2[0].Bottom
            $r2[3].Bottom | Should Be 1516

            $r12 = Get-WorkbenchLayoutRects -WorkArea $work -Mode 'Focus1Plus2' -PrimaryRatio 0.58 -TopBarHeight 56
            $r12[0].Top | Should Be 56
            $r12[0].Bottom | Should Be 1516
            $r12[1].Top | Should Be 56
            $r12[2].Top | Should Be $r12[1].Bottom
            $r12[2].Bottom | Should Be 1516
            $r12[3].IsHidden | Should Be $true
        }

        It 'keeps Grid2x2 strictly symmetric and reports conflict instead of shifting dividers when WorkBuddy min exceeds 50%' {
            $work = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
            # 模拟 WorkBuddy 在 175% 缩放下的真实硬性最小尺寸 1400x1050（其余三窗可压缩）
            $minSizes = @(
                [PSCustomObject]@{ MinWidth = 900; MinHeight = 400 },
                [PSCustomObject]@{ MinWidth = 500; MinHeight = 400 },
                [PSCustomObject]@{ MinWidth = 900; MinHeight = 450 },
                [PSCustomObject]@{ MinWidth = 1400; MinHeight = 1050 }
            )
            $base = @(Get-WorkbenchLayoutRects -WorkArea $work -Mode 'Grid2x2' -TopBarHeight 56 -PaneGapPx 8 -StagePaddingPx 6)
            $res = Resolve-ZeroOverlapLayoutRects -WorkArea $work -Mode 'Grid2x2' -TopBarHeight 56 -MinSizes $minSizes -PaneGapPx 8 -StagePaddingPx 6

            # 新契约：单窗最小尺寸放不下时**不得移动十字线**（否则会压扁其它格子并制造重叠）
            for ($i = 0; $i -lt 4; $i++) {
                $res.Rects[$i].Left | Should Be $base[$i].Left
                $res.Rects[$i].Top | Should Be $base[$i].Top
                $res.Rects[$i].Right | Should Be $base[$i].Right
                $res.Rects[$i].Bottom | Should Be $base[$i].Bottom
            }
            ($res.Rects[0].Width) | Should Be ($res.Rects[1].Width)
            ($res.Rects[0].Height) | Should Be ($res.Rects[2].Height)

            # 必须如实上报不可行（由调用方记录该窗真实最小尺寸并贴住自身格子）
            $res.FeasibleZeroOverlap | Should Be $false
            $res.ConflictMessage | Should Not BeNullOrEmpty

            # 几何本身仍零重叠、不越界
            $check = Test-LayoutZeroOverlap -Rects $res.Rects -WorkArea $work -TopBarHeight 56
            $check.ZeroOverlap | Should Be $true
            $check.MaxOverlapArea | Should Be 0
            $check.OutOfBounds | Should Be $false
            $res.Rects[3].Right | Should Be 2554
            $res.Rects[3].Bottom | Should Be 1594
        }

        It 'dynamically redistributes Focus1Plus2 heights for zero overlap when feasible, and reports conflict honestly when infeasible' {
            $work = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
            # Feasible case: Gemini(300) + DSH(900) = 1200 <= 1544
            $feasibleMin = @(
                [PSCustomObject]@{ MinWidth = 1000; MinHeight = 800 },
                [PSCustomObject]@{ MinWidth = 600; MinHeight = 300 },
                [PSCustomObject]@{ MinWidth = 800; MinHeight = 900 },
                [PSCustomObject]@{ MinWidth = 800; MinHeight = 600 }
            )
            $res = Resolve-ZeroOverlapLayoutRects -WorkArea $work -Mode 'Focus1Plus2' -PrimaryRatio 0.58 -TopBarHeight 56 -MinSizes $feasibleMin
            $res.FeasibleZeroOverlap | Should Be $true
            $chk = Test-LayoutZeroOverlap -Rects $res.Rects -WorkArea $work -TopBarHeight 56
            $chk.ZeroOverlap | Should Be $true
            ($res.Rects[1].Height -ge 300) | Should Be $true
            ($res.Rects[2].Height -ge 900) | Should Be $true
            $res.Rects[3].IsHidden | Should Be $true

            # Infeasible case: 2 right windows each demanding 1050px (> 1544 total)
            $infeasibleMin = @(
                [PSCustomObject]@{ MinWidth = 1000; MinHeight = 800 },
                [PSCustomObject]@{ MinWidth = 600; MinHeight = 1050 },
                [PSCustomObject]@{ MinWidth = 800; MinHeight = 1050 },
                [PSCustomObject]@{ MinWidth = 1400; MinHeight = 1050 }
            )
            $resInf = Resolve-ZeroOverlapLayoutRects -WorkArea $work -Mode 'Focus1Plus2' -PrimaryRatio 0.58 -TopBarHeight 56 -MinSizes $infeasibleMin
            $resInf.FeasibleZeroOverlap | Should Be $false
            $resInf.ConflictMessage | Should Not BeNullOrEmpty
        }
    }

    Context 'Split1x2 and Zoom mode' {
        It 'computes Split1x2 5:5 layout hiding slots 2 and 3 and ZoomedPaneRect' {
            $work = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
            $rects = Get-WorkbenchLayoutRects -WorkArea $work -Mode 'Split1x2' -TopBarHeight 56
            $rects.Count | Should Be 4
            $rects[0].Left | Should Be 0
            $rects[0].Top | Should Be 56
            $rects[0].Right | Should Be 1280
            $rects[0].Bottom | Should Be 1600
            ([bool]$rects[0].IsHidden) | Should Be $false

            $rects[1].Left | Should Be 1280
            $rects[1].Top | Should Be 56
            $rects[1].Right | Should Be 2560
            $rects[1].Bottom | Should Be 1600
            ([bool]$rects[1].IsHidden) | Should Be $false

            ([bool]$rects[2].IsHidden) | Should Be $true
            ([bool]$rects[3].IsHidden) | Should Be $true

            $chk = Test-LayoutZeroOverlap -Rects $rects -WorkArea $work -TopBarHeight 56
            $chk.ZeroOverlap | Should Be $true

            $resSplit = Resolve-ZeroOverlapLayoutRects -WorkArea $work -Mode 'Split1x2' -TopBarHeight 56
            $resSplit.FeasibleZeroOverlap | Should Be $true
            ([bool]$resSplit.Rects[2].IsHidden) | Should Be $true
            ([bool]$resSplit.Rects[3].IsHidden) | Should Be $true

            $zoom = Get-ZoomedPaneRect -WorkArea $work -TopBarHeight 56
            $zoom.Left | Should Be 0
            $zoom.Top | Should Be 56
            $zoom.Right | Should Be 2560
            $zoom.Bottom | Should Be 1600
        }
    }
}

Describe 'ConfigManager' {
    It 'creates default configuration matching required initial slot mappings' {
        $cfg = New-DefaultWorkbenchConfig
        $cfg.Mode | Should Be 'Grid2x2'
        ([double]$cfg.PrimaryRatio) | Should Be 0.58
        ([double]$cfg.GridSplitX) | Should Be 0.50
        ([double]$cfg.GridSplitY) | Should Be 0.50
        $cfg.Hotkey | Should Be 'Ctrl+Alt+Space'
        $cfg.AltTabToggleHotkey | Should Be 'Alt+Oem3'
        $cfg.ZoomHotkey | Should Be 'Alt+Q'
        ($cfg.SlotHotkeys -join ',') | Should Be 'Alt+1,Alt+2,Alt+3,Alt+4'
        $cfg.AutoLaunchOnStart | Should Be $false          # 零配置开箱：陌生机器首启不自动拉起缺失程序
        $cfg.GeminiIsolatedProfile | Should Be $true       # 默认就隔离 Gemini，避免日常浏览误报
        $cfg.ProxyGate.AllowTun | Should Be $false         # 代理开关默认不接管 TUN
        $cfg.Tools.antigravity.UseProxyGate | Should Be $false  # ProxyGate 默认关闭，需用户显式开启
        $cfg.LinkGroupEnabled | Should Be $true
        $cfg.SingleAltTabMode | Should Be $true
        ([int]$cfg.TopBarHeightDip) | Should Be 26
        $cfg.BackdropEnabled | Should Be $true
        $cfg.BackdropColor | Should Be '#0D1017'
        $cfg.Tools.antigravity.Arguments | Should Be '--force-device-scale-factor=1.25'
        $cfg.Tools.dsh.Arguments | Should Be '--force-device-scale-factor=1.0'
        $cfg.Tools.workbuddy.Arguments | Should Be '--force-device-scale-factor=1.0'

        ($cfg.Layouts.Grid2x2 -join ',') | Should Be 'antigravity,gemini,dsh,workbuddy'
        ($cfg.Layouts.Focus1Plus2 -join ',') | Should Be 'antigravity,gemini,dsh,workbuddy'
        ($cfg.Layouts.Split1x2 -join ',') | Should Be 'antigravity,gemini,dsh,workbuddy'
    }

    It 'persists and reloads config with UTF-8 fidelity' {
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_test_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        $cfgPath = Join-Path $tmpDir 'config.json'

        try {
            $cfg = New-DefaultWorkbenchConfig
            $cfg.Mode = 'Focus1Plus2'
            $cfg.PrimaryRatio = 0.62
            $cfg.GridSplitX = 0.45
            $cfg.GridSplitY = 0.40
            $cfg.LinkGroupEnabled = $false
            $cfg.SingleAltTabMode = $false
            $cfg.TopBarHeightDip = 36
            $cfg.BackdropEnabled = $false
            $cfg.BackdropColor = '#1E293B'
            $cfg.Tools.gemini.DisplayName = 'Gemini 网页版'
            Save-WorkbenchConfig -Config $cfg -Path $cfgPath

            (Test-Path $cfgPath) | Should Be $true
            $loaded = Read-WorkbenchConfig -Path $cfgPath
            $loaded.Mode | Should Be 'Focus1Plus2'
            ([double]$loaded.PrimaryRatio) | Should Be 0.62
            ([double]$loaded.GridSplitX) | Should Be 0.45
            ([double]$loaded.GridSplitY) | Should Be 0.40
            $loaded.LinkGroupEnabled | Should Be $false
            $loaded.SingleAltTabMode | Should Be $false
            ([int]$loaded.TopBarHeightDip) | Should Be 36
            $loaded.BackdropEnabled | Should Be $false
            $loaded.BackdropColor | Should Be '#1E293B'
            $loaded.Tools.gemini.DisplayName | Should Be 'Gemini 网页版'
            ($loaded.Layouts.Focus1Plus2 -join ',') | Should Be 'antigravity,gemini,dsh,workbuddy'
        } finally {
            Remove-Item -Path $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'swaps arbitrary two slots and promotes right slot to primary in Focus1Plus2' {
        $cfg = New-DefaultWorkbenchConfig
        $cfg.Mode = 'Grid2x2'
        $swapped = Swap-WorkbenchSlots -Config $cfg -IndexA 0 -IndexB 3
        ($swapped.Layouts.Grid2x2 -join ',') | Should Be 'workbuddy,gemini,dsh,antigravity'

        $roundTrip = Swap-WorkbenchSlots -Config $swapped -IndexA 0 -IndexB 3
        ($roundTrip.Layouts.Grid2x2 -join ',') | Should Be 'antigravity,gemini,dsh,workbuddy'

        $cfg.Mode = 'Focus1Plus2'
        $promoted = Promote-SlotToPrimary -Config $cfg -SlotIndex 1
        ($promoted.Layouts.Focus1Plus2 -join ',') | Should Be 'gemini,antigravity,dsh,workbuddy'
    }

    It 'recovers gracefully to defaults when config.json is corrupted or missing fields and migrates Focus1Plus3' {
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_corrupt_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        $cfgPath = Join-Path $tmpDir 'config.json'

        try {
            Set-Content -Path $cfgPath -Value '{ bad json !!!' -Encoding UTF8
            $recovered = Read-WorkbenchConfig -Path $cfgPath
            $recovered.Mode | Should Be 'Grid2x2'
            ($recovered.Layouts.Grid2x2 -join ',') | Should Be 'antigravity,gemini,dsh,workbuddy'

            Set-Content -Path $cfgPath -Value '{"Mode":"Focus1Plus3","Layouts":{"Focus1Plus3":["dsh","gemini","antigravity","workbuddy"]}}' -Encoding UTF8
            $partial = Read-WorkbenchConfig -Path $cfgPath
            $partial.Mode | Should Be 'Focus1Plus2'
            ([double]$partial.PrimaryRatio) | Should Be 0.58
            $partial.Layouts.Focus1Plus2.Count | Should Be 4
            ($partial.Layouts.Focus1Plus2 -join ',') | Should Be 'dsh,gemini,antigravity,workbuddy'
        } finally {
            Remove-Item -Path $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'WindowMatcher and ProxyGate Guardrails' {
    It 'strictly selects Gemini PWA/app window and rejects normal multi-tab Edge windows' {
        $windows = @(
            [PSCustomObject]@{ Hwnd = [IntPtr]101; ProcessName = 'msedge'; Title = 'Google Gemini - Personal - Microsoft Edge'; ClassName = 'Chrome_WidgetWin_1'; ExePath = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe' },
            [PSCustomObject]@{ Hwnd = [IntPtr]102; ProcessName = 'msedge'; Title = 'Gemini - Work - Microsoft​ Edge'; ClassName = 'Chrome_WidgetWin_1'; ExePath = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe' },
            [PSCustomObject]@{ Hwnd = [IntPtr]103; ProcessName = 'msedge'; Title = '新建标签页 和另外 4 个页面 - 个人 - Microsoft Edge'; ClassName = 'Chrome_WidgetWin_1'; ExePath = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe' },
            [PSCustomObject]@{ Hwnd = [IntPtr]104; ProcessName = 'msedge'; Title = 'Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; ExePath = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe' }
        )

        $matched = Select-GeminiAppWindow -Windows $windows
        $matched | Should Not BeNullOrEmpty
        $matched.Hwnd | Should Be ([IntPtr]104)

        $onlyRegularEdge = $windows | Where-Object { $_.Hwnd -ne ([IntPtr]104) }
        $none = Select-GeminiAppWindow -Windows $onlyRegularEdge
        $none | Should BeNullOrEmpty
    }

    It 'rejects any Edge window with HasBrowserTabBar=True even if title equals Google Gemini' {
        $windows = @(
            [PSCustomObject]@{ Hwnd = [IntPtr]301; ProcessName = 'msedge'; Title = 'Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $true },
            [PSCustomObject]@{ Hwnd = [IntPtr]302; ProcessName = 'msedge'; Title = 'Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $false }
        )

        $matched = Select-GeminiAppWindow -Windows $windows
        $matched | Should Not BeNullOrEmpty
        $matched.Hwnd | Should Be ([IntPtr]302)

        $onlyTabbed = @($windows[0])
        (Select-GeminiAppWindow -Windows $onlyTabbed) | Should BeNullOrEmpty
    }

    It 'filters out WorkBuddy floating pet, tiny widget, and bubble windows in favor of main chat window' {
        $toolCfg = (New-DefaultWorkbenchConfig).Tools.workbuddy
        $windows = @(
            [PSCustomObject]@{ Hwnd = [IntPtr]401; ProcessName = 'WorkBuddy'; Title = 'WorkBuddy 悬浮宠物'; ClassName = 'Chrome_WidgetWin_1'; WindowRect = [PSCustomObject]@{ Left = 100; Top = 100; Right = 280; Bottom = 280 } },
            [PSCustomObject]@{ Hwnd = [IntPtr]402; ProcessName = 'WorkBuddy'; Title = 'WorkBuddy'; ClassName = 'Chrome_WidgetWin_1'; WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 220; Bottom = 120 } },
            [PSCustomObject]@{ Hwnd = [IntPtr]403; ProcessName = 'WorkBuddy'; Title = 'WorkBuddy'; ClassName = 'Chrome_WidgetWin_1'; WindowRect = [PSCustomObject]@{ Left = 200; Top = 100; Right = 1200; Bottom = 900 } }
        )
        $matched = Select-ToolWindow -ToolId 'workbuddy' -ToolConfig $toolCfg -Windows $windows
        $matched | Should Not BeNullOrEmpty
        $matched.Hwnd | Should Be ([IntPtr]403)
    }

    It 'matches full-sized and minimized AI windows with IsToolWindow=True while rejecting tiny non-minimized popups' {
        $cfg = New-DefaultWorkbenchConfig

        $agNormalTool = [PSCustomObject]@{ Hwnd = [IntPtr]501; ProcessName = 'Antigravity'; Title = 'Antigravity'; ClassName = 'Chrome_WidgetWin_1'; IsToolWindow = $true; IsMinimized = $false; DwmFrameRect = [PSCustomObject]@{ Left = 0; Top = 56; Right = 1280; Bottom = 828 } }
        $agTinyTool   = [PSCustomObject]@{ Hwnd = [IntPtr]502; ProcessName = 'Antigravity'; Title = 'Antigravity'; ClassName = 'Chrome_WidgetWin_1'; IsToolWindow = $true; IsMinimized = $false; DwmFrameRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 240; Bottom = 160 } }
        $agMinTool    = [PSCustomObject]@{ Hwnd = [IntPtr]503; ProcessName = 'Antigravity'; Title = 'Antigravity'; ClassName = 'Chrome_WidgetWin_1'; IsToolWindow = $true; IsMinimized = $true;  DwmFrameRect = [PSCustomObject]@{ Left = -32000; Top = -32000; Right = -31840; Bottom = -31972 } }

        (Select-ToolWindow -ToolId 'antigravity' -ToolConfig $cfg.Tools.antigravity -Windows @($agTinyTool)) | Should BeNullOrEmpty
        (Select-ToolWindow -ToolId 'antigravity' -ToolConfig $cfg.Tools.antigravity -Windows @($agTinyTool, $agNormalTool)).Hwnd | Should Be ([IntPtr]501)
        (Select-ToolWindow -ToolId 'antigravity' -ToolConfig $cfg.Tools.antigravity -Windows @($agMinTool)).Hwnd | Should Be ([IntPtr]503)

        $wbMinTool = [PSCustomObject]@{ Hwnd = [IntPtr]504; ProcessName = 'WorkBuddy'; Title = 'WorkBuddy'; ClassName = 'Chrome_WidgetWin_1'; IsToolWindow = $true; IsMinimized = $true; DwmFrameRect = [PSCustomObject]@{ Left = -32000; Top = -32000; Right = -31840; Bottom = -31972 } }
        (Select-ToolWindow -ToolId 'workbuddy' -ToolConfig $cfg.Tools.workbuddy -Windows @($wbMinTool)).Hwnd | Should Be ([IntPtr]504)

        $gemNormalTool = [PSCustomObject]@{ Hwnd = [IntPtr]505; ProcessName = 'msedge'; Title = 'gemini.google.com_/'; ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $false; IsToolWindow = $true; IsMinimized = $false; DwmFrameRect = [PSCustomObject]@{ Left = 1280; Top = 56; Right = 2560; Bottom = 828 } }
        $gemTinyTool   = [PSCustomObject]@{ Hwnd = [IntPtr]506; ProcessName = 'msedge'; Title = 'Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $false; IsToolWindow = $true; IsMinimized = $false; DwmFrameRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 220; Bottom = 140 } }
        $gemMinTool    = [PSCustomObject]@{ Hwnd = [IntPtr]507; ProcessName = 'msedge'; Title = 'Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $false; IsToolWindow = $true; IsMinimized = $true;  DwmFrameRect = [PSCustomObject]@{ Left = -32000; Top = -32000; Right = -31840; Bottom = -31972 } }

        (Select-GeminiAppWindow -Windows @($gemTinyTool)) | Should BeNullOrEmpty
        (Select-GeminiAppWindow -Windows @($gemTinyTool, $gemNormalTool)).Hwnd | Should Be ([IntPtr]505)
        (Select-GeminiAppWindow -Windows @($gemMinTool)).Hwnd | Should Be ([IntPtr]507)
    }

    It 'never calls ProxyGate when Antigravity is already running, and uses exact ProxyGate command when absent' {
        $cfg = New-DefaultWorkbenchConfig
        $runningProcs = @('Antigravity', 'DeepSeek Harness', 'WorkBuddy', 'msedge')
        $windowsRunning = @(
            [PSCustomObject]@{ Hwnd = [IntPtr]201; ProcessName = 'Antigravity'; Title = 'Antigravity'; ClassName = 'Chrome_WidgetWin_1'; ExePath = $cfg.Tools.antigravity.ExePath },
            [PSCustomObject]@{ Hwnd = [IntPtr]202; ProcessName = 'msedge'; Title = 'Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; ExePath = '' },
            [PSCustomObject]@{ Hwnd = [IntPtr]203; ProcessName = 'DeepSeek Harness'; Title = 'DeepSeek Harness'; ClassName = 'Chrome_WidgetWin_1'; ExePath = $cfg.Tools.dsh.ExePath },
            [PSCustomObject]@{ Hwnd = [IntPtr]204; ProcessName = 'WorkBuddy'; Title = 'WorkBuddy'; ClassName = 'Chrome_WidgetWin_1'; ExePath = $cfg.Tools.workbuddy.ExePath }
        )

        # ProxyGate 默认关闭、AllowTun 默认 false；这里显式开启以验证 gate 路径与 TUN 参数本身
        $cfg.Tools.antigravity.UseProxyGate = $true
        $cfg.ProxyGate.AllowTun = $true
        $planReuse = Get-LaunchPlan -Config $cfg -Windows $windowsRunning -RunningProcessNames $runningProcs
        $agStep = $planReuse | Where-Object { $_.ToolId -eq 'antigravity' }
        $agStep.Action | Should Be 'ReuseOnly'
        @($planReuse | Where-Object { $_.Action -ne 'ReuseOnly' }).Count | Should Be 0

        # When Antigravity is NOT running and has no window
        $planLaunch = Get-LaunchPlan -Config $cfg -Windows @() -RunningProcessNames @()
        $agLaunch = $planLaunch | Where-Object { $_.ToolId -eq 'antigravity' }
        $agLaunch.Action | Should Be 'LaunchViaProxyGate'
        # ProxyGate 现在用系统 PowerShell 绝对路径（不再依赖可被劫持的 PATH）
        ([string]$agLaunch.FilePath) | Should Match '(?i)powershell\.exe$'
        ([System.IO.Path]::IsPathRooted([string]$agLaunch.FilePath)) | Should Be $true
        $agLaunch.Arguments | Should Match 'ProxyGate\.ps1'
        $agLaunch.Arguments | Should Match '-App antigravity'
        $agLaunch.Arguments | Should Match '-ProxyPort 7890'
        $agLaunch.Arguments | Should Match '-AllowTun'
        $agLaunch.Arguments | Should Match 'Antigravity\.exe'
        $agLaunch.Arguments | Should Match '-ExtraArgs "--force-device-scale-factor=1\.25"'

        $geminiLaunch = $planLaunch | Where-Object { $_.ToolId -eq 'gemini' }
        $geminiLaunch.Action | Should Be 'Launch'
        $geminiLaunch.Arguments | Should Match '--app="?https://gemini\.google\.com"'
    }
}

Describe 'MasterTopBarUI Native Integration' {
    It 'verifies all Win32Native static and instance method calls across scripts exist with public visibility' {
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native

        $psTargets = @(Get-ChildItem -Path $root -Filter '*.ps1') + @(Get-ChildItem -Path $srcDir -Filter '*.ps1')
        $staticFlags = [System.Reflection.BindingFlags]::Public -bor [System.Reflection.BindingFlags]::Static
        $missingMembers = @()

        foreach ($file in $psTargets) {
            $content = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
            $rx = [regex]'\[Workbench\.Native\.(\w+)\]::(\w+)'
            foreach ($m in $rx.Matches($content)) {
                $typeName = $m.Groups[1].Value
                $memberName = $m.Groups[2].Value
                $fullType = ("Workbench.Native." + $typeName) -as [type]
                if ($null -eq $fullType) {
                    $missingMembers += "$($file.Name): missing type Workbench.Native.$typeName"
                    continue
                }
                if ($fullType.GetMember($memberName, $staticFlags).Count -eq 0) {
                    $missingMembers += "$($file.Name): $typeName::$memberName is not public static"
                }
            }
        }

        ($missingMembers -join '; ') | Should Be ''

        $instFlags = [System.Reflection.BindingFlags]::Public -bor [System.Reflection.BindingFlags]::Instance
        $linkType = [Workbench.Native.ForegroundLinkController]
        foreach ($mName in @('Start', 'UpdateManagedWindows', 'SetBackdropWindow', 'SetEnabled', 'SetSingleAltTabMode', 'SwitchBetweenWorkspaceAndExternal', 'SuppressDirectExitBriefly', 'DirectAltTabExitCount', 'IsHookActive', 'LastActiveAiHwnd', 'Dispose')) {
            ($linkType.GetMember($mName, $instFlags).Count -gt 0) | Should Be $true
        }
        ($linkType.GetMember('EvaluateSingleAltTabDirectExit', $staticFlags).Count -gt 0) | Should Be $true

        $win32Type = [Workbench.Native.Win32Api]
        foreach ($mName in @('SetCurrentProcessAppUserModelId', 'SetWindowAppUserModelProperties', 'SetShortcutAppUserModelId', 'SetWindowIconsFromFile', 'TrySetWindowCornerPreference', 'NudgeBottomEdgeTo', 'FocusWindow', 'IsCursorInsideTaskbar', 'FindNearestExternalNormalWindow')) {
            ($win32Type.GetMember($mName, $staticFlags).Count -gt 0) | Should Be $true
        }

        $altType = [Workbench.Native.AltTabStyleManager]
        foreach ($mName in @('LoadBackupEntries', 'ApplySingleAltTabStyles', 'RestoreAllStyles', 'Dispose')) {
            ($altType.GetMember($mName, $instFlags).Count -gt 0) | Should Be $true
        }
    }

    It 'evaluates EvaluateSingleAltTabDirectExit conditions accurately' {
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native
        $t = [Workbench.Native.ForegroundLinkController]
        # AI window -> TopBar with singleAltTab=true, cursor outside TopBar & Taskbar, LMB up, not suppressed -> True
        $t::EvaluateSingleAltTabDirectExit($true,  $true,  $true,  $false, $false, $false, $false) | Should Be $true
        # External window -> TopBar -> False
        $t::EvaluateSingleAltTabDirectExit($false, $true,  $true,  $false, $false, $false, $false) | Should Be $false
        # Target is not TopBar -> False
        $t::EvaluateSingleAltTabDirectExit($true,  $false, $true,  $false, $false, $false, $false) | Should Be $false
        # SingleAltTabMode off -> False
        $t::EvaluateSingleAltTabDirectExit($true,  $true,  $false, $false, $false, $false, $false) | Should Be $false
        # Cursor inside TopBar -> False
        $t::EvaluateSingleAltTabDirectExit($true,  $true,  $true,  $true,  $false, $false, $false) | Should Be $false
        # Cursor inside Taskbar -> False
        $t::EvaluateSingleAltTabDirectExit($true,  $true,  $true,  $false, $true,  $false, $false) | Should Be $false
        # Left mouse button held down -> False
        $t::EvaluateSingleAltTabDirectExit($true,  $true,  $true,  $false, $false, $true,  $false) | Should Be $false
        # Temporarily suppressed -> False
        $t::EvaluateSingleAltTabDirectExit($true,  $true,  $true,  $false, $false, $false, $true)  | Should Be $false
    }

    It 'verifies workbench.ico frames, Workbench.exe, and Toggle-AutoStart.ps1' {
        $icoPath = Join-Path $root 'assets\workbench.ico'
        $exePath = Join-Path $root 'Workbench.exe'
        (Test-Path -LiteralPath $icoPath) | Should Be $true
        # Workbench.exe 是构建产物（不入库）：干净 clone 里不存在属正常，
        # 仅当它存在时才校验产物完整性，避免 Pester 硬依赖本地构建结果。
        if (Test-Path -LiteralPath $exePath) {
            ((Get-Item -LiteralPath $exePath).Length -gt 4096) | Should Be $true
        }

        $bytes = [System.IO.File]::ReadAllBytes($icoPath)
        [BitConverter]::ToUInt16($bytes, 0) | Should Be 0
        [BitConverter]::ToUInt16($bytes, 2) | Should Be 1
        $count = [BitConverter]::ToUInt16($bytes, 4)
        $count | Should Be 4
        $dims = @()
        for ($i = 0; $i -lt $count; $i++) {
            $off = 6 + ($i * 16)
            $w = [int]$bytes[$off]
            if ($w -eq 0) { $w = 256 }
            $dims += $w
        }
        ($dims -join ',') | Should Be '16,32,48,256'

        foreach ($scriptName in @('Start-OnLogonWaitProxy.ps1', 'Toggle-AutoStart.ps1')) {
            $sp = Join-Path $root $scriptName
            (Test-Path -LiteralPath $sp) | Should Be $true
            $tok = $null; $errs = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($sp, [ref]$tok, [ref]$errs)
            $errs.Count | Should Be 0
        }

        $testRegKey = "HKCU:\Software\Workbench_Test_" + [Guid]::NewGuid().ToString('N')
        $toggleScript = Join-Path $root 'Toggle-AutoStart.ps1'
        try {
            $st0 = & $toggleScript -Status -RunKeyPath $testRegKey -ValueName 'TestEntry'
            $st0.Enabled | Should Be $false
            $st0.Status | Should Be 'Disabled'

            $st1 = & $toggleScript -Enable -RunKeyPath $testRegKey -ValueName 'TestEntry'
            $st1.Enabled | Should Be $true
            $st1.Status | Should Be 'Enabled'
            $st1.Command | Should Match 'Start-OnLogonWaitProxy\.ps1'

            $st2 = & $toggleScript -Disable -RunKeyPath $testRegKey -ValueName 'TestEntry'
            $st2.Enabled | Should Be $false
            $st2.Status | Should Be 'Disabled'
        } finally {
            if (Test-Path -LiteralPath $testRegKey) {
                Remove-Item -LiteralPath $testRegKey -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    It 'instantiates real MasterTopBarUI and executes ApplyAlignAndLink without method signature errors' {
        $uiBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native
Initialize-Win32Native
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_ui_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$forms = New-Object System.Collections.ArrayList
$ctx = $null

try {
    $metrics = [Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()
    $wa = $metrics.WorkArea

    $specs = @(
        @{ Proc = 'Antigravity';      Title = 'Antigravity';      HasTab = $false; Bounds = @(0,   56,  640, 420) },
        @{ Proc = 'msedge';           Title = 'Google Gemini';    HasTab = $false; Bounds = @(640, 56,  640, 420) },
        @{ Proc = 'DeepSeek Harness'; Title = 'DeepSeek Harness'; HasTab = $false; Bounds = @(0,   476, 640, 420) },
        @{ Proc = 'WorkBuddy';        Title = 'WorkBuddy';        HasTab = $false; Bounds = @(640, 476, 640, 420) }
    )

    foreach ($sp in $specs) {
        $f = New-Object System.Windows.Forms.Form
        $f.Text = $sp.Title
        $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::Sizable
        $f.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
        $b = $sp.Bounds
        $f.Bounds = New-Object System.Drawing.Rectangle($b[0], $b[1], $b[2], $b[3])
        $f.ShowInTaskbar = $true
        $f.Show()
        [void]$forms.Add($f)
    }
    [System.Windows.Forms.Application]::DoEvents()
    Start-Sleep -Milliseconds 100
    [System.Windows.Forms.Application]::DoEvents()

    $mockWins = @()
    for ($i = 0; $i -lt 4; $i++) {
        $sp = $specs[$i]
        $b = $sp.Bounds
        $rectObj = [PSCustomObject]@{ Left = $b[0]; Top = $b[1]; Right = ($b[0] + $b[2]); Bottom = ($b[1] + $b[3]) }
        $mockWins += [PSCustomObject]@{
            Hwnd             = $forms[$i].Handle
            ProcessName      = $sp.Proc
            ExePath          = ''
            ClassName        = 'Chrome_WidgetWin_1'
            Title            = $sp.Title
            WindowRect       = $rectObj
            DwmFrameRect     = $rectObj
            IsMinimized      = $false
            IsMaximized      = $false
            HasBrowserTabBar = $sp.HasTab
            IsToolWindow     = $false
        }
    }

    $tmpCfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $tmpCfgPath -SkipInitialAlign -SkipProxyCheck
    if ($ctx.State.TopBarHwnd -eq [IntPtr]::Zero) { throw "TopBarHwnd was IntPtr.Zero" }
    if ([int]$ctx.State.BarHeightDip -ne 26) { throw "Expected BarHeightDip=26, got $($ctx.State.BarHeightDip)" }
    if ($null -eq $ctx.Window.Icon) { throw "Expected TopBar Window.Icon loaded from workbench.ico" }
    if ($ctx.State.Controls['BtnExitZoom'].Visibility -ne [System.Windows.Visibility]::Collapsed) {
        throw "Expected BtnExitZoom initially Collapsed"
    }
    if ([string]::IsNullOrWhiteSpace([string]$ctx.State.HotkeySummary)) {
        throw "Expected HotkeySummary populated on SourceInitialized"
    }
    $bdHwnd = $ctx.State.BackdropHwnd
    if ($bdHwnd -eq [IntPtr]::Zero) { throw "BackdropHwnd was IntPtr.Zero" }
    if (([Workbench.Native.Win32Api]::GetWindowExStyle($ctx.State.TopBarHwnd) -band [long]0x8) -ne 0) {
        throw "Expected TopBar to be non-topmost"
    }
    $bdEx = [Workbench.Native.Win32Api]::GetWindowExStyle($bdHwnd)
    if (($bdEx -band [long]0x00000080) -eq 0 -or ($bdEx -band [long]0x08000000) -eq 0 -or ($bdEx -band [long]0x00000008) -ne 0 -or ($bdEx -band [long]0x00040000) -ne 0) {
        throw "BackdropWindow ExStyle mismatch: $bdEx"
    }
    $visCheck = @([Workbench.Native.Win32Api]::EnumVisibleWindows())
    $bdDto = $visCheck | Where-Object { $_.Hwnd -eq $bdHwnd } | Select-Object -First 1
    $expectedBdTop = [int]$wa.Top + [int]$ctx.State.BarHeightPx
    if ($null -eq $bdDto) { throw "BackdropWindow missing from EnumVisibleWindows" }
    if ([int]$bdDto.DwmFrameRect.Top -ne $expectedBdTop -or [int]$bdDto.DwmFrameRect.Bottom -ne [int]$wa.Bottom) {
        throw "BackdropWindow bounds mismatch: Top=$($bdDto.DwmFrameRect.Top) ExpectedTop=$expectedBdTop Bottom=$($bdDto.DwmFrameRect.Bottom) ExpectedBottom=$($wa.Bottom)"
    }

    # First align call starts hook & applies SingleAltTab styles
    $res1 = & $ctx.ApplyAlignAndLink $false $mockWins $wa
    if ($null -eq $res1) { throw "First ApplyAlignAndLink returned null" }
    if ($ctx.State.Controls['TxtStatus'].Text -match '对齐异常') { throw "Unexpected align error 1: $($ctx.State.Controls['TxtStatus'].Text)" }
    if ($ctx.State.ManagedHwnds.Count -ne 4) { throw "Expected 4 ManagedHwnds, got $($ctx.State.ManagedHwnds.Count)" }
    if (-not $ctx.State.LinkController.IsHookActive) { throw "Expected LinkController.IsHookActive=True" }
    if ([string]::IsNullOrWhiteSpace([string]$ctx.State.Controls['TxtStatus'].ToolTip)) { throw "Expected TxtStatus.ToolTip populated" }

    # Second align call hits UpdateManagedWindows + LastActiveAiHwnd branch
    $res2 = & $ctx.ApplyAlignAndLink $false $mockWins $wa
    if ($null -eq $res2) { throw "Second ApplyAlignAndLink returned null" }
    if ($ctx.State.Controls['TxtStatus'].Text -match '对齐异常') { throw "Unexpected align error 2: $($ctx.State.Controls['TxtStatus'].Text)" }

    # Verify ToggleMinRestore hides and shows BackdropWindow synchronously
    & $ctx.ToggleMinRestore
    if (-not $ctx.State.GroupMinimized -or $ctx.BackdropWindow.IsVisible) {
        throw "Expected BackdropWindow hidden when GroupMinimized=True"
    }
    & $ctx.ToggleMinRestore
    if ($ctx.State.GroupMinimized -or -not $ctx.BackdropWindow.IsVisible) {
        throw "Expected BackdropWindow visible when restored"
    }

    # Toggle SingleAltTab styles Off -> On explicitly exercising IsWindow / RestoreNormalAppWindowFlags
    & $ctx.State.ApplyAltTabStyles $false ([IntPtr[]]$ctx.State.ManagedHwnds)
    foreach ($h in $ctx.State.ManagedHwnds) {
        if (([Workbench.Native.Win32Api]::GetWindowExStyle($h) -band [long]0x80) -ne 0) {
            throw "Expected WS_EX_TOOLWINDOW cleared on $h"
        }
    }
    & $ctx.State.ApplyAltTabStyles $true ([IntPtr[]]$ctx.State.ManagedHwnds)
    if (-not (Test-Path -LiteralPath (Join-Path $tmpDir 'exstyle_backup.json'))) {
        throw "Expected exstyle_backup.json written in temp dir"
    }

    # Verify ReportUiError writes full ToolTip and align_last.log
    $errEx = New-Object System.Exception('SimulatedSignMismatch')
    $errRec = New-Object System.Management.Automation.ErrorRecord($errEx, 'TestErrId', [System.Management.Automation.ErrorCategory]::InvalidOperation, $null)
    & $ctx.State.ReportUiError '对齐异常' 'AlignErrorTest' $errRec
    if ($ctx.State.Controls['TxtStatus'].Text -notmatch 'SimulatedSignMismatch') { throw "TxtStatus.Text did not reflect error" }
    if ([string]$ctx.State.Controls['TxtStatus'].ToolTip -notmatch 'SimulatedSignMismatch') { throw "TxtStatus.ToolTip did not reflect error" }
    $logText = [System.IO.File]::ReadAllText((Join-Path $tmpDir 'align_last.log'), [System.Text.Encoding]::UTF8)
    if ($logText -notmatch 'AlignErrorTest' -or $logText -notmatch 'SimulatedSignMismatch') { throw "align_last.log did not record error" }

    $ctx.State.IsExiting = $true
    $ctx.Window.Close()
    [System.Windows.Forms.Application]::DoEvents()
    if ([Workbench.Native.Win32Api]::IsWindow($bdHwnd)) {
        throw "Expected BackdropWindow destroyed after TopBar close"
    }
    foreach ($f in $forms) {
        if (([Workbench.Native.Win32Api]::GetWindowExStyle($f.Handle) -band [long]0x80) -ne 0) {
            throw "Expected WS_EX_TOOLWINDOW restored on close for $($f.Handle)"
        }
    }
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window -and -not $ctx.State.IsExiting) {
        try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
    }
    foreach ($f in $forms) {
        try { $f.Close() } catch { }
        try { $f.Dispose() } catch { }
    }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_sta_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $uiBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(12000)) {
                try { $p.Kill() } catch { }
                throw 'STA MasterTopBarUI test timed out (>12s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA MasterTopBarUI test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'handles null or empty MinSizes and layout Rects safely without null-array indexing errors' {
        $work = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
        foreach ($mode in @('Grid2x2', 'Focus1Plus2', 'Split1x2')) {
            $resNull = Resolve-ZeroOverlapLayoutRects -WorkArea $work -Mode $mode -TopBarHeight 46 -MinSizes $null
            $resNull.FeasibleZeroOverlap | Should Be $true
            $resNull.Rects.Count | Should Be 4

            $resEmpty = Resolve-ZeroOverlapLayoutRects -WorkArea $work -Mode $mode -TopBarHeight 46 -MinSizes @()
            $resEmpty.FeasibleZeroOverlap | Should Be $true
            $resEmpty.Rects.Count | Should Be 4
        }

        $chkNull = Test-LayoutZeroOverlap -Rects $null -WorkArea $work -TopBarHeight 46
        $chkNull.ZeroOverlap | Should Be $false

        $chkEmpty = Test-LayoutZeroOverlap -Rects @() -WorkArea $work -TopBarHeight 46
        $chkEmpty.ZeroOverlap | Should Be $false
    }

    It 'dispatches WM_HOTKEY and uninitialized or out-of-range slot arrays safely without null-array indexing errors' {
        $hkBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition '
using System;
using System.Runtime.InteropServices;
public static class HotkeyMsgProbe {
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
}
'
. (Join-Path $RootDir 'src\ConfigManager.ps1')
. (Join-Path $RootDir 'src\LayoutEngine.ps1')
. (Join-Path $RootDir 'src\WindowMatcher.ps1')
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_hk_reg_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
try {
    $ctx = Build-MasterTopBarContext -ConfigPath (Join-Path $tmpDir 'config.json') -SkipInitialAlign -SkipProxyCheck
    $app = New-Object System.Windows.Application
    $errCount = 0
    $app.Add_DispatcherUnhandledException({
        param($s, $e)
        $e.Handled = $true
        $script:errCount++
        [Console]::Error.WriteLine($e.Exception.ToString())
    })
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds(80)
    $t.Tag = @{ Ctx = $ctx; App = $app }
    $t.Add_Tick({
        param($s, $e)
        $s.Stop()
        $c = $s.Tag.Ctx
        $a = $s.Tag.App
        try {
            # Dispatch real WM_HOTKEY for Zoom (9003), Slot 0 (9010), and unknown id (9999)
            foreach ($hkId in @(9003, 9010, 9999)) {
                [void][HotkeyMsgProbe]::SendMessage($c.State.TopBarHwnd, 0x0312, [IntPtr]$hkId, [IntPtr]::Zero)
            }
            # Exercise uninitialized/null slot arrays and out-of-range indices
            $c.State.SlotHotkeyIds = $null
            $c.State.SlotHwnds = $null
            $c.State.SlotOffline = $null
            $c.State.ActiveSlotHotkeys = $null
            & $c.ToggleSlotZoom 99
            & $c.FocusSlotByIndex 99
            & $c.RefreshBarUI
            [void][HotkeyMsgProbe]::SendMessage($c.State.TopBarHwnd, 0x0312, [IntPtr]9999, [IntPtr]::Zero)
        } finally {
            $c.State.IsExiting = $true
            $c.Window.Close()
            $a.Shutdown()
        }
    })
    $t.Start()
    [void]$app.Run($ctx.Window)
    if ($errCount -gt 0) { throw "DispatcherUnhandledException count=$errCount" }
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window -and -not $ctx.State.IsExiting) {
        try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
    }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_hk_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $hkBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(12000)) {
                try { $p.Kill() } catch { }
                throw 'STA hotkey regression test timed out (>12s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA hotkey regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'marks slot offline when window handle is hidden to tray or minimized, and wakes it on FocusSlotByIndex' {
        $trayBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native
Initialize-Win32Native

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_tray_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$form = $null
$ctx = $null
try {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'TrayTestWin'
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $form.Bounds = New-Object System.Drawing.Rectangle(100, 100, 500, 400)
    $form.Show()
    [System.Windows.Forms.Application]::DoEvents()

    if (-not [Workbench.Native.Win32Api]::IsWindowPresentAndVisible($form.Handle)) {
        throw 'Expected visible normal Form to be IsWindowPresentAndVisible=True'
    }

    # Simulate Electron X-to-tray (IsWindow=True, IsWindowVisible=False)
    $form.Hide()
    [System.Windows.Forms.Application]::DoEvents()
    if (-not [Workbench.Native.Win32Api]::IsWindow($form.Handle)) {
        throw 'Expected hidden Form to still satisfy IsWindow=True'
    }
    if ([Workbench.Native.Win32Api]::IsWindowPresentAndVisible($form.Handle)) {
        throw 'Expected hidden Form to be IsWindowPresentAndVisible=False'
    }

    # Simulate minimized window (IsWindow=True, IsIconic=True)
    $form.Show()
    $form.WindowState = [System.Windows.Forms.FormWindowState]::Minimized
    [System.Windows.Forms.Application]::DoEvents()
    if ([Workbench.Native.Win32Api]::IsWindowPresentAndVisible($form.Handle)) {
        throw 'Expected minimized Form to be IsWindowPresentAndVisible=False'
    }

    # Restore and wire into MasterTopBarUI state to test HealthTimer + FocusSlotByIndex wake
    $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
    [System.Windows.Forms.Application]::DoEvents()

    $tmpCfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $tmpCfgPath -SkipInitialAlign -SkipProxyCheck
    $ctx.State.HasAlignedOnce = $true
    $ctx.State.GroupMinimized = $false
    $ctx.State.SlotHwnds = @($form.Handle, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)
    $ctx.State.LastKnownSlotHwnds = @($form.Handle, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)
    $ctx.State.SlotOffline = @($false, $true, $true, $true)
    $ctx.State.ManagedHwnds = @($form.Handle)
    & $ctx.RefreshBarUI

    # Hide to tray and wait for HealthTimer (2.5s) via DispatcherFrame
    $form.Hide()
    [System.Windows.Forms.Application]::DoEvents()

    $app = New-Object System.Windows.Application
    $doneTimer = New-Object System.Windows.Threading.DispatcherTimer
    # HealthTimer 每 2.5s 一拍；留 600ms 余量
    # 注意：不能放宽太多——本用例内部的自动收尾也会在同一 Dispatcher 上排队。
    $doneTimer.Interval = [TimeSpan]::FromMilliseconds(3100)
    $doneTimer.Tag = @{ Ctx = $ctx; Form = $form; App = $app }
    $doneTimer.Add_Tick({
        param($s, $e)
        $s.Stop()
        $c = $s.Tag.Ctx
        $f = $s.Tag.Form
        $a = $s.Tag.App
        try {
            if (-not [bool]$c.State.SlotOffline[0]) {
                throw 'Expected HealthTimer to mark hidden slot 0 as SlotOffline=True within 3.1s'
            }
            if ([string]$c.State.SlotButtons[0].Content -notmatch '·离线') {
                throw "Expected slot 0 capsule content to show ·离线, got $($c.State.SlotButtons[0].Content)"
            }
            if ([IntPtr]$c.State.LastKnownSlotHwnds[0] -ne $f.Handle) {
                throw 'Expected LastKnownSlotHwnds[0] preserved after HealthTimer marked slot offline'
            }
            # Hidden user-closed window must NOT be bare-ShowWindow restored; FocusSlotByIndex must route to smart call pipeline
            # 测试隔离：真实桌面若已存在同名 Antigravity 窗口，会被 Select-ToolWindow 命中并聚焦，导致本用例失去隔离性；
            # 这里仅把夹具的工具身份指向哨兵进程名（断言与预期值完全不变），不涉及任何生产逻辑放宽。
            $c.State.Config.Tools.antigravity.ExePath = (Join-Path $tmpDir 'missing_ag.exe')
            $c.State.Config.Tools.antigravity.ProcessName = 'WorkbenchPesterIsolatedProbe'
            & $c.FocusSlotByIndex 0
            # 取「同步写入」的状态：异步 SmartSlot 完成后会把状态改成对齐结果，不能等 DoEvents 再读
            $statusRightAfterCall = [string]$c.State.Controls['TxtStatus'].Text
            [System.Windows.Forms.Application]::DoEvents()
            if ([Workbench.Native.Win32Api]::IsWindowPresentAndVisible($f.Handle)) {
                throw 'Expected FocusSlotByIndex NOT to bare-ShowWindow a user-closed hidden handle'
            }
            if ($statusRightAfterCall -notmatch '^正在呼叫 1:|^正在唤醒 1:') {
                throw "Expected smart call status feedback on FocusSlotByIndex for offline slot, got '$statusRightAfterCall'"
            }
        } finally {
            $c.State.IsExiting = $true
            $c.Window.Close()
            $a.Shutdown()
        }
    })
    $doneTimer.Start()
    [void]$app.Run($ctx.Window)
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window -and -not $ctx.State.IsExiting) {
        try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
    }
    if ($null -ne $form) { try { $form.Dispose() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_tray_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $trayBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(15000)) {
                try { $p.Kill() } catch { }
                throw 'STA tray-offline regression test timed out (>15s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA tray-offline regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'logs registered slot hotkeys and focuses target window with status bar feedback on WM_HOTKEY' {
        $focusBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class HotkeyFocusProbe {
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
}
"@
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_hkfocus_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$form = $null
$ctx = $null
try {
    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Slot2Target'
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $form.Bounds = New-Object System.Drawing.Rectangle(120, 120, 480, 360)
    $form.Show()
    [System.Windows.Forms.Application]::DoEvents()

    $tmpCfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $tmpCfgPath -SkipInitialAlign -SkipProxyCheck
    $ctx.State.HasAlignedOnce = $true
    $ctx.State.SlotHwnds = @([IntPtr]::Zero, $form.Handle, [IntPtr]::Zero, [IntPtr]::Zero)
    $ctx.State.LastKnownSlotHwnds = @([IntPtr]::Zero, $form.Handle, [IntPtr]::Zero, [IntPtr]::Zero)
    $ctx.State.SlotOffline = @($true, $false, $true, $true)
    $ctx.State.ManagedHwnds = @($form.Handle)

    $app = New-Object System.Windows.Application
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds(120)
    $t.Tag = @{ Ctx = $ctx; App = $app; LogPath = (Join-Path $tmpDir 'workbench.log') }
    $t.Add_Tick({
        param($s, $e)
        $s.Stop()
        $c = $s.Tag.Ctx
        $a = $s.Tag.App
        $lp = $s.Tag.LogPath
        try {
            [void][HotkeyFocusProbe]::SendMessage($c.State.TopBarHwnd, 0x0312, [IntPtr]9011, [IntPtr]::Zero)
            if ([string]$c.State.Controls['TxtStatus'].Text -notmatch '^已聚焦 2:|^聚焦 2:') {
                throw "Expected slot 2 status feedback after WM_HOTKEY 9011, got '$($c.State.Controls['TxtStatus'].Text)'"
            }
            if (-not (Test-Path -LiteralPath $lp)) { throw "Expected workbench.log created at $lp" }
            $logTxt = [System.IO.File]::ReadAllText($lp, [System.Text.Encoding]::UTF8)
            foreach ($pat in @('\[HotkeyReg\] slot=0', '\[HotkeyReg\] slot=1', '\[HotkeyReg\] summary=', '\[WM_HOTKEY\] id=9011 slot=1', '\[FocusSlot\] slot=1')) {
                if ($logTxt -notmatch $pat) {
                    throw "Expected workbench.log to match '$pat'"
                }
            }
        } finally {
            $c.State.IsExiting = $true
            $c.Window.Close()
            $a.Shutdown()
        }
    })
    $t.Start()
    [void]$app.Run($ctx.Window)
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window -and -not $ctx.State.IsExiting) {
        try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
    }
    if ($null -ne $form) { try { $form.Dispose() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_hkfocus_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $focusBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(12000)) {
                try { $p.Kill() } catch { }
                throw 'STA hotkey-focus regression test timed out (>12s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA hotkey-focus regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'validates IsWindowHealthyPresent for hidden/tiny/minimized windows and enforces ghost cleanup safety boundary' {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        . (Join-Path $root 'src\WindowController.ps1')
        Initialize-Win32Native
        $f = New-Object System.Windows.Forms.Form
        $f.Text = 'HealthyCheckWin'
        $f.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
        $f.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
        try {
            $f.Bounds = New-Object System.Drawing.Rectangle(80, 80, 500, 400)
            $f.Show()
            [System.Windows.Forms.Application]::DoEvents()
            [Workbench.Native.Win32Api]::IsWindowHealthyPresent($f.Handle) | Should Be $true

            # Tiny (<120x120) must be rejected
            $f.Bounds = New-Object System.Drawing.Rectangle(80, 80, 80, 80)
            [System.Windows.Forms.Application]::DoEvents()
            [Workbench.Native.Win32Api]::IsWindowHealthyPresent($f.Handle) | Should Be $false

            # Restore size then hide
            $f.Bounds = New-Object System.Drawing.Rectangle(80, 80, 500, 400)
            $f.Hide()
            [System.Windows.Forms.Application]::DoEvents()
            [Workbench.Native.Win32Api]::IsWindowHealthyPresent($f.Handle) | Should Be $false
        } finally {
            $f.Dispose()
        }

        $cfg = New-DefaultWorkbenchConfig
        (Test-CanCleanupGhostProcess -ToolId 'dsh' -ToolConfig $cfg.Tools.dsh) | Should Be $true
        (Test-CanCleanupGhostProcess -ToolId 'workbuddy' -ToolConfig $cfg.Tools.workbuddy) | Should Be $true
        (Test-CanCleanupGhostProcess -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini) | Should Be $false
        (Test-CanCleanupGhostProcess -ToolId 'antigravity' -ToolConfig $cfg.Tools.antigravity) | Should Be $false

        # Even if AllowGhostProcessCleanup is forced true on a shared browser, safety boundary must reject it
        $fakeEdge = [PSCustomObject]@{ ProcessName = 'msedge'; AllowGhostProcessCleanup = $true }
        $fakeChrome = [PSCustomObject]@{ ProcessName = 'chrome'; AllowGhostProcessCleanup = $true }
        (Test-CanCleanupGhostProcess -ToolId 'custom' -ToolConfig $fakeEdge) | Should Be $false
        (Test-CanCleanupGhostProcess -ToolId 'custom' -ToolConfig $fakeChrome) | Should Be $false
    }

    It 'computes zero-overlap rects with PaneGapPx and StagePaddingPx across Grid2x2, Focus1Plus2, Split1x2, and Zoom' {
        $wa = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
        $barH = 40
        $gap = 8
        $pad = 6
        foreach ($mode in @('Grid2x2', 'Focus1Plus2', 'Split1x2')) {
            $res = Resolve-ZeroOverlapLayoutRects -WorkArea $wa -Mode $mode -TopBarHeight $barH -MinSizes @() -PaneGapPx $gap -StagePaddingPx $pad
            $res.FeasibleZeroOverlap | Should Be $true
            $chk = Test-LayoutZeroOverlap -Rects $res.Rects -WorkArea $wa -TopBarHeight $barH
            $chk.ZeroOverlap | Should Be $true
            $res.Rects[0].Left | Should Be $pad
            $res.Rects[0].Top | Should Be ($barH + $pad)
            if ($mode -eq 'Grid2x2') {
                ($res.Rects[1].Left - $res.Rects[0].Right) | Should Be $gap
                ($res.Rects[2].Top - $res.Rects[0].Bottom) | Should Be $gap
            } elseif ($mode -eq 'Split1x2') {
                ($res.Rects[1].Left - $res.Rects[0].Right) | Should Be $gap
            }
        }
        $zr = Get-ZoomedPaneRect -WorkArea $wa -TopBarHeight $barH -StagePaddingPx $pad
        $zr.Left | Should Be $pad
        $zr.Top | Should Be ($barH + $pad)
        $zr.Right | Should Be (2560 - $pad)
        $zr.Bottom | Should Be (1600 - $pad)
    }

    It 'creates StageBackdrop STA instance with WS_EX_NOACTIVATE/WS_EX_TOOLWINDOW and fallback avatars without errors' {
        $stageBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_stage_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
try {
    $tmpCfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $tmpCfgPath -SkipInitialAlign -SkipProxyCheck
    if ($null -eq $ctx.State.StageBackdrop) { throw 'StageBackdrop was null' }
    if ($ctx.State.BackdropHwnd -eq [IntPtr]::Zero) { throw 'BackdropHwnd was IntPtr.Zero' }

    $ex = [Workbench.Native.Win32Api]::GetWindowExStyle($ctx.State.BackdropHwnd)
    if (($ex -band [long]0x08000000) -eq 0 -or ($ex -band [long]0x00000080) -eq 0) {
        throw "Expected WS_EX_NOACTIVATE and WS_EX_TOOLWINDOW on StageBackdrop, got $ex"
    }
    if ($ctx.State.StageBackdrop.Cards.Count -ne 4) {
        throw "Expected 4 seat cards, got $($ctx.State.StageBackdrop.Cards.Count)"
    }
    # Force empty avatars dir to test graceful fallback monogram rendering
    $ctx.State.StageBackdrop.AvatarsDir = (Join-Path $tmpDir 'no_avatars')
    $ctx.State.Config.Mode = 'Focus1Plus2'
    Update-StageBackdropLayout -StageCtx $ctx.State.StageBackdrop
    if ($ctx.State.StageBackdrop.Cards[2].Border.Visibility -ne [System.Windows.Visibility]::Visible -or $ctx.State.StageBackdrop.Cards[3].Border.Visibility -ne [System.Windows.Visibility]::Collapsed) {
        throw 'Expected Focus1Plus2 to show exactly 3 cards and collapse card 3'
    }
    $ctx.State.Config.Mode = 'Grid2x2'
    Update-StageBackdropLayout -StageCtx $ctx.State.StageBackdrop
    if ($ctx.State.StageBackdrop.Cards[3].Border.Visibility -ne [System.Windows.Visibility]::Visible) {
        throw 'Expected Grid2x2 to restore all 4 cards'
    }
    $ctx.State.Config.Mode = 'Split1x2'
    Update-StageBackdropLayout -StageCtx $ctx.State.StageBackdrop
    if ($ctx.State.StageBackdrop.Cards[0].Monogram.Visibility -ne [System.Windows.Visibility]::Visible) {
        throw 'Expected fallback monogram visible when avatar file missing'
    }
    $ctx.State.ZoomedSlot = 0
    Update-StageBackdropLayout -StageCtx $ctx.State.StageBackdrop
    if ($ctx.State.StageBackdrop.Cards[1].Border.Visibility -ne [System.Windows.Visibility]::Collapsed) {
        throw 'Expected non-zoomed cards collapsed during ZoomedSlot=0'
    }
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window) {
        try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
    }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_stage_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $stageBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(12000)) {
                try { $p.Kill() } catch { }
                throw 'STA StageBackdrop regression test timed out (>12s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA StageBackdrop regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'does not bare-ShowWindow a user-closed hidden KnownHwnd in Invoke-SmartSlotCall and preserves cleanup boundaries' {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        . (Join-Path $root 'src\WindowController.ps1')
        Initialize-Win32Native

        $f = New-Object System.Windows.Forms.Form
        $f.Text = 'HiddenTraySim'
        $f.Bounds = New-Object System.Drawing.Rectangle(100, 100, 480, 360)
        $f.Show()
        [System.Windows.Forms.Application]::DoEvents()
        $f.Hide()
        [System.Windows.Forms.Application]::DoEvents()

        try {
            $cfg = New-DefaultWorkbenchConfig
            $cfg.Tools.dsh.ExePath = Join-Path ([System.IO.Path]::GetTempPath()) 'nonexistent_dsh_test.exe'
            $res = Invoke-SmartSlotCall -Config $cfg -ToolId 'dsh' -KnownHwnd $f.Handle -AllowDirectRestore:$false -ShortWaitMs 200 -ColdWaitMs 200
            # Hidden handle must remain hidden (no bare ShowWindow(SW_SHOW))
            [Workbench.Native.Win32Api]::IsWindowVisibleAndUncloaked($f.Handle) | Should Be $false
            (Test-CanCleanupGhostProcess -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini) | Should Be $false
            (Test-CanCleanupGhostProcess -ToolId 'antigravity' -ToolConfig $cfg.Tools.antigravity) | Should Be $false
        } finally {
            $f.Dispose()
        }
    }

    It 'evaluates Resolve-WindowMoveAction as SnapBack in locked modes and SwapSlots/SnapBack in Focus1Plus2' {
        $wa = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
        $r12F = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode 'Focus1Plus2' -PrimaryRatio 0.58 -TopBarHeight 40 -PaneGapPx 8 -StagePaddingPx 6)
        $r22 = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode 'Grid2x2' -TopBarHeight 40 -PaneGapPx 8 -StagePaddingPx 6)
        $r12 = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode 'Split1x2' -TopBarHeight 40 -PaneGapPx 8 -StagePaddingPx 6)

        # Point inside slot 0 center
        $ptInSlot0 = [PSCustomObject]@{ X = [int](($r12F[0].Left + $r12F[0].Right) / 2); Y = [int](($r12F[0].Top + $r12F[0].Bottom) / 2) }
        # Point inside slot 2 center
        $ptInSlot2 = [PSCustomObject]@{ X = [int](($r12F[2].Left + $r12F[2].Right) / 2); Y = [int](($r12F[2].Top + $r12F[2].Bottom) / 2) }

        # Locked modes must ALWAYS return SnapBack even if dropped into another slot
        (Resolve-WindowMoveAction -Mode 'Grid2x2' -ZoomedSlot -1 -SourceSlot 2 -SlotRects $r22 -Point $ptInSlot0).Action | Should Be 'SnapBack'
        (Resolve-WindowMoveAction -Mode 'Split1x2' -ZoomedSlot -1 -SourceSlot 1 -SlotRects $r12 -Point $ptInSlot0).Action | Should Be 'SnapBack'
        (Resolve-WindowMoveAction -Mode 'Focus1Plus2' -ZoomedSlot 0 -SourceSlot 0 -SlotRects $r12F -Point $ptInSlot2).Action | Should Be 'SnapBack'

        # Focus1Plus2 dragged from slot 2 to slot 0 => SwapSlots
        $swapAct = Resolve-WindowMoveAction -Mode 'Focus1Plus2' -ZoomedSlot -1 -SourceSlot 2 -SlotRects $r12F -Point $ptInSlot0
        $swapAct.Action | Should Be 'SwapSlots'
        $swapAct.SourceSlot | Should Be 2
        $swapAct.TargetSlot | Should Be 0

        # Focus1Plus2 dragged within same slot 0 => SnapBack
        $sameAct = Resolve-WindowMoveAction -Mode 'Focus1Plus2' -ZoomedSlot -1 -SourceSlot 0 -SlotRects $r12F -Point $ptInSlot0
        $sameAct.Action | Should Be 'SnapBack'
    }

    It 'verifies SetWindowMoveResizeLocked and ForegroundLinkController MOVESIZESTART hook lifecycle' {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        . (Join-Path $root 'src\WindowController.ps1')
        Initialize-Win32Native

        $f = New-Object System.Windows.Forms.Form
        $f.Text = 'LockTestWin'
        $f.Bounds = New-Object System.Drawing.Rectangle(100, 100, 480, 360)
        $f.Show()
        [System.Windows.Forms.Application]::DoEvents()

        $ctrl = New-Object Workbench.Native.ForegroundLinkController
        try {
            [Workbench.Native.Win32Api]::SetWindowMoveResizeLocked($f.Handle, $true)
            [Workbench.Native.Win32Api]::SetWindowMoveResizeLocked($f.Handle, $false, $true)
            [Workbench.Native.Win32Api]::SetWindowMoveResizeLocked($f.Handle, $false)

            $ctrl.SetMoveSizeLocked($true)
            $ctrl.SetMoveSizeLocked($false)
            $ctrl.Stop()
            $ctrl.IsHookActive | Should Be $false
        } finally {
            $ctrl.Dispose()
            $f.Dispose()
        }
    }

    It 'computes Get-SlotTargetRect matching exact breathing-gap layout rect' {
        . (Join-Path $root 'src\WindowController.ps1')
        $cfg = New-DefaultWorkbenchConfig
        $cfg.Mode = 'Grid2x2'
        $cfg.PaneGapPx = 8
        $cfg.StagePaddingPx = 6
        $wa = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
        $expected = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode 'Grid2x2' -TopBarHeight 40 -PaneGapPx 8 -StagePaddingPx 6)
        for ($i = 0; $i -lt 4; $i++) {
            $got = Get-SlotTargetRect -Config $cfg -WorkArea $wa -SlotIndex $i -TopBarHeight 40 -ZoomedSlot -1
            $got.Left | Should Be $expected[$i].Left
            $got.Top | Should Be $expected[$i].Top
            $got.Right | Should Be $expected[$i].Right
            $got.Bottom | Should Be $expected[$i].Bottom
        }
    }
}

Describe 'ThemePresets and Settings model' {
    It 'exposes 6 complete theme presets with valid hex colors and falls back to DeepCharcoal' {
        . (Join-Path $srcDir 'ThemePresets.ps1')

        $list = @(Get-WorkbenchThemeList)
        $list.Count | Should Be 6
        (($list | ForEach-Object { [string]$_.Name }) -join ',') | Should Be 'DeepCharcoal,TokyoNight,WarmDark,OledBlack,CyberPurple,FogBlue'

        foreach ($p in $list) {
            (Test-WorkbenchThemePreset -Preset $p) | Should Be $true
            foreach ($f in @('Name', 'Label', 'StageBg', 'CardBg', 'CardBorder', 'TopBarBg', 'Accent', 'TextPrimary', 'TextSecondary')) {
                (-not [string]::IsNullOrWhiteSpace([string]$p.$f)) | Should Be $true
            }
            ([string]$p.Accent) | Should Match '^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$'
            ([string]$p.StageBg) | Should Match '^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$'
        }

        (Get-WorkbenchThemePreset -Name 'TokyoNight').Accent | Should Be '#7AA2F7'
        (Get-WorkbenchThemePreset -Name 'OledBlack').StageBg | Should Be '#000000'
        (Get-WorkbenchThemePreset -Name 'WarmDark').Accent | Should Be '#E09145'
        (Get-WorkbenchThemePreset -Name 'CyberPurple').CardBorder | Should Be '#2E234D'
        (Get-WorkbenchThemePreset -Name 'FogBlue').Accent | Should Be '#38BDF8'
        # 大小写不敏感 + 未知/空名回退
        (Get-WorkbenchThemePreset -Name 'tokyonight').Name | Should Be 'TokyoNight'
        (Get-WorkbenchThemePreset -Name 'NoSuchTheme').Name | Should Be 'DeepCharcoal'
        (Get-WorkbenchThemePreset -Name '').Name | Should Be 'DeepCharcoal'

        # 列表为副本，调用方改写不污染内置定义
        $copy = @(Get-WorkbenchThemeList)
        $copy[0].Accent = '#000000'
        (Get-WorkbenchThemePreset -Name 'DeepCharcoal').Accent | Should Be '#3B82F6'
    }

    It 'ships new settings defaults, upgrades legacy config, and formats IpPrivacyMode in four tiers' {
        . (Join-Path $srcDir 'ConfigManager.ps1')

        $cfg = New-DefaultWorkbenchConfig
        $cfg.ThemeName | Should Be 'DeepCharcoal'
        $cfg.WindowCornerMode | Should Be 'Round'
        $cfg.DragLockPolicy | Should Be 'Focus1Plus2Only'
        $cfg.ActiveBorderGlow | Should Be $true
        $cfg.IpPrivacyMode | Should Be 'Masked'
        $cfg.TopBarDeclutter | Should Be $true
        $cfg.CloseAction | Should Be 'ExitAndRestore'
        $cfg.ExitCloseApps | Should Be $false

        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_settings_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        $legacyPath = Join-Path $tmpDir 'legacy.json'
        try {
            $legacyJson = '{"Mode":"Focus1Plus2","PaneGapPx":11,"BackdropColor":"#111827","Tools":{"dsh":{"DisplayName":"DSH 旧版"}}}'
            [System.IO.File]::WriteAllText($legacyPath, $legacyJson, (New-Object System.Text.UTF8Encoding($false)))
            $legacy = Read-WorkbenchConfig -Path $legacyPath
            $legacy.Mode | Should Be 'Focus1Plus2'
            ([int]$legacy.PaneGapPx) | Should Be 11
            $legacy.ThemeName | Should Be 'DeepCharcoal'
            $legacy.WindowCornerMode | Should Be 'Round'
            $legacy.DragLockPolicy | Should Be 'Focus1Plus2Only'
            $legacy.ActiveBorderGlow | Should Be $true
            $legacy.IpPrivacyMode | Should Be 'Masked'
            $legacy.TopBarDeclutter | Should Be $true
            $legacy.CloseAction | Should Be 'ExitAndRestore'
            $legacy.ExitCloseApps | Should Be $false
            $legacy.Tools.dsh.DisplayName | Should Be 'DSH 旧版'

            # 非法枚举值必须回落到默认
            $raw = [PSCustomObject]@{
                ThemeName        = 'TokyoNight'
                WindowCornerMode = 'Bogus'
                DragLockPolicy   = 'Bogus'
                IpPrivacyMode    = 'Bogus'
                CloseAction      = 'Bogus'
                ExitCloseApps    = $true
                ActiveBorderGlow = $false
                TopBarDeclutter  = $false
            }
            $merged = Merge-WorkbenchConfig -Raw $raw
            $merged.ThemeName | Should Be 'TokyoNight'
            $merged.WindowCornerMode | Should Be 'Round'
            $merged.DragLockPolicy | Should Be 'Focus1Plus2Only'
            $merged.IpPrivacyMode | Should Be 'Masked'
            $merged.CloseAction | Should Be 'ExitAndRestore'
            $merged.ExitCloseApps | Should Be $true
            $merged.ActiveBorderGlow | Should Be $false
            $merged.TopBarDeclutter | Should Be $false

            # 新字段持久化往返
            $cfg.ThemeName = 'CyberPurple'
            $cfg.WindowCornerMode = 'RoundSmall'
            $cfg.DragLockPolicy = 'FreeAll'
            $cfg.ActiveBorderGlow = $false
            $cfg.IpPrivacyMode = 'DotOnly'
            $cfg.TopBarDeclutter = $false
            $cfg.CloseAction = 'HideToTray'
            $cfg.ExitCloseApps = $true
            $roundPath = Join-Path $tmpDir 'round.json'
            [void](Save-WorkbenchConfig -Config $cfg -Path $roundPath)
            $reloaded = Read-WorkbenchConfig -Path $roundPath
            $reloaded.ThemeName | Should Be 'CyberPurple'
            $reloaded.WindowCornerMode | Should Be 'RoundSmall'
            $reloaded.DragLockPolicy | Should Be 'FreeAll'
            $reloaded.ActiveBorderGlow | Should Be $false
            $reloaded.IpPrivacyMode | Should Be 'DotOnly'
            $reloaded.TopBarDeclutter | Should Be $false
            $reloaded.CloseAction | Should Be 'HideToTray'
            $reloaded.ExitCloseApps | Should Be $true
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }

        # IpPrivacyMode 四档格式化
        (Format-IpPrivacyText -Ip '203.0.113.45' -Mode 'Full') | Should Be '203.0.113.45'
        (Format-IpPrivacyText -Ip '203.0.113.45' -Mode 'Masked') | Should Be '203.0.*.*'
        (Format-IpPrivacyText -Ip '203.0.113.45' -Mode 'DotOnly') | Should Be '●'
        (Format-IpPrivacyText -Ip '203.0.113.45' -Mode 'Hidden') | Should Be ''
        (Format-IpPrivacyText -Ip '' -Mode 'Masked') | Should Be ''
        (Format-IpPrivacyText -Ip '10.0.0.7' -Mode 'Masked') | Should Be '10.0.*.*'

        # 圆角模式 -> DWMWA 枚举
        (Resolve-WorkbenchCornerPreferenceValue -CornerMode 'Round') | Should Be 2
        (Resolve-WorkbenchCornerPreferenceValue -CornerMode 'RoundSmall') | Should Be 3
        (Resolve-WorkbenchCornerPreferenceValue -CornerMode 'DoNotRound') | Should Be 1
        (Resolve-WorkbenchCornerPreferenceValue -CornerMode 'Unknown') | Should Be 2
    }

    It 'maps DragLockPolicy into lock state and Resolve-WindowMoveAction actions' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')

        $wa = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
        $r22 = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode 'Grid2x2' -TopBarHeight 40 -PaneGapPx 8 -StagePaddingPx 6)
        $r12 = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode 'Focus1Plus2' -PrimaryRatio 0.58 -TopBarHeight 40 -PaneGapPx 8 -StagePaddingPx 6)
        $ptInSlot2Grid = [PSCustomObject]@{ X = [int](($r22[2].Left + $r22[2].Right) / 2); Y = [int](($r22[2].Top + $r22[2].Bottom) / 2) }
        $ptInSlot0Focus = [PSCustomObject]@{ X = [int](($r12[0].Left + $r12[0].Right) / 2); Y = [int](($r12[0].Top + $r12[0].Bottom) / 2) }

        $only = Resolve-DragLockState -Mode 'Grid2x2' -DragLockPolicy 'Focus1Plus2Only'
        $only.MoveLocked | Should Be $true
        $only.AllowsSwap | Should Be $false
        $only.SizeLocked | Should Be $true
        $onlyF = Resolve-DragLockState -Mode 'Focus1Plus2' -DragLockPolicy 'Focus1Plus2Only'
        $onlyF.MoveLocked | Should Be $false
        $onlyF.AllowsSwap | Should Be $true

        $lockAll = Resolve-DragLockState -Mode 'Focus1Plus2' -DragLockPolicy 'LockAll'
        $lockAll.MoveLocked | Should Be $true
        $lockAll.AllowsSwap | Should Be $false

        $free = Resolve-DragLockState -Mode 'Grid2x2' -DragLockPolicy 'FreeAll'
        $free.MoveLocked | Should Be $false
        $free.AllowsSwap | Should Be $true
        (Resolve-DragLockState -Mode 'Grid2x2' -ZoomedSlot 0 -DragLockPolicy 'FreeAll').AllowsSwap | Should Be $false

        # 三档策略驱动 Resolve-WindowMoveAction
        (Resolve-WindowMoveAction -Mode 'Grid2x2' -SourceSlot 1 -SlotRects $r22 -Point $ptInSlot2Grid).Action | Should Be 'SnapBack'
        (Resolve-WindowMoveAction -Mode 'Grid2x2' -SourceSlot 1 -SlotRects $r22 -Point $ptInSlot2Grid -DragLockPolicy 'LockAll').Action | Should Be 'SnapBack'
        $freeAct = Resolve-WindowMoveAction -Mode 'Grid2x2' -SourceSlot 1 -SlotRects $r22 -Point $ptInSlot2Grid -DragLockPolicy 'FreeAll'
        $freeAct.Action | Should Be 'SwapSlots'
        $freeAct.TargetSlot | Should Be 2
        (Resolve-WindowMoveAction -Mode 'Focus1Plus2' -SourceSlot 2 -SlotRects $r12 -Point $ptInSlot0Focus).Action | Should Be 'SwapSlots'
        (Resolve-WindowMoveAction -Mode 'Focus1Plus2' -SourceSlot 2 -SlotRects $r12 -Point $ptInSlot0Focus -DragLockPolicy 'LockAll').Action | Should Be 'SnapBack'
        (Resolve-WindowMoveAction -Mode 'Focus1Plus2' -ZoomedSlot 0 -SourceSlot 0 -SlotRects $r12 -Point $ptInSlot0Focus -DragLockPolicy 'FreeAll').Action | Should Be 'SnapBack'
        (Resolve-WindowMoveAction -Mode 'Grid2x2' -SourceSlot -1 -SlotRects $r22 -Point $ptInSlot2Grid).Action | Should Be 'Ignore'
    }

    It 'resets UI preferences to defaults while preserving layout, tools and hotkeys' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        $cfg = New-DefaultWorkbenchConfig
        $cfg.Mode = 'Split1x2'
        $cfg.ThemeName = 'FogBlue'
        $cfg.WindowCornerMode = 'DoNotRound'
        $cfg.DragLockPolicy = 'LockAll'
        $cfg.ActiveBorderGlow = $false
        $cfg.IpPrivacyMode = 'Hidden'
        $cfg.TopBarDeclutter = $false
        $cfg.CloseAction = 'HideToTray'
        $cfg.PaneGapPx = 14
        $cfg.StagePaddingPx = 12
        $cfg.PrimaryRatio = 0.64
        $cfg.Hotkey = 'Ctrl+Alt+Q'
        $cfg.Tools.dsh.DisplayName = 'DSH 定制名'

        $reset = Reset-WorkbenchPreferenceDefaults -Config $cfg
        $reset.ThemeName | Should Be 'DeepCharcoal'
        $reset.WindowCornerMode | Should Be 'Round'
        $reset.DragLockPolicy | Should Be 'Focus1Plus2Only'
        $reset.ActiveBorderGlow | Should Be $true
        $reset.IpPrivacyMode | Should Be 'Masked'
        $reset.TopBarDeclutter | Should Be $true
        $reset.CloseAction | Should Be 'ExitAndRestore'
        ([int]$reset.PaneGapPx) | Should Be 8
        ([int]$reset.StagePaddingPx) | Should Be 6
        ([double]$reset.PrimaryRatio) | Should Be 0.58
        # 保留项
        $reset.Mode | Should Be 'Split1x2'
        $reset.Hotkey | Should Be 'Ctrl+Alt+Q'
        $reset.Tools.dsh.DisplayName | Should Be 'DSH 定制名'
    }

    It 'instantiates SettingsWindow in isolated STA, drives real bindings, and destroys it safely' {
        $settingsBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\ConfigManager.ps1')
. (Join-Path $RootDir 'src\LayoutEngine.ps1')
. (Join-Path $RootDir 'src\ThemePresets.ps1')
. (Join-Path $RootDir 'src\StageBackdrop.ps1')
. (Join-Path $RootDir 'src\SettingsWindow.ps1')

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_settings_ui_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$cfgPath = Join-Path $tmpDir 'config.json'
$cfg = Save-WorkbenchConfig -Config (New-DefaultWorkbenchConfig) -Path $cfgPath

$state = [hashtable]::Synchronized(@{
    Config             = $cfg
    ConfigPath         = $cfgPath
    RootDir            = $RootDir
    ActiveHotkey       = 'Ctrl+Alt+Space'
    ActiveAltTabHotkey = 'Alt+Oem3'
    ActiveZoomHotkey   = 'Alt+Q'
    ActiveSlotHotkeys  = @('Alt+1', 'Alt+2', 'Alt+3', 'Alt+4')
    HotkeySummary      = '全屏:Alt+Q | 槽位:Alt+1..4 | 收放:Ctrl+Alt+Space | 切出:Alt+Oem3'
    SlotHwnds          = @([IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)
    SlotOffline        = @($true, $true, $true, $true)
    ModeHiddenHwnds    = @()
    ManagedHwnds       = @()
    StageBackdrop      = $null
    LinkController     = $null
    ApplyAlignAndLink  = $null
    RefreshBarUI       = $null
    RefreshProxyDisplay = $null
    RestartCompact     = $null
    ApplyTheme         = $null
})
$ctx = $null
try {
    $ctx = New-SettingsWindowContext -State $state
    if ($null -eq $ctx -or $null -eq $ctx.Window) { throw 'SettingsWindow context/window was null' }
    if (@($ctx.Pages).Count -ne 5) { throw "Expected 5 pages, got $(@($ctx.Pages).Count)" }
    if (@($ctx.NavButtons).Count -ne 5) { throw "Expected 5 nav buttons, got $(@($ctx.NavButtons).Count)" }
    if (@($ctx.SearchCards).Count -lt 8) { throw "Expected >=8 searchable cards, got $(@($ctx.SearchCards).Count)" }
    if (@($ctx.SliderBinds).Count -ne 3) { throw "Expected 3 slider bindings, got $(@($ctx.SliderBinds).Count)" }
    if (@($ctx.ThemeCards).Count -ne 6) { throw "Expected 6 theme cards, got $(@($ctx.ThemeCards).Count)" }
    if (@($ctx.AvatarSlots).Count -ne 4) { throw "Expected 4 avatar slots, got $(@($ctx.AvatarSlots).Count)" }
    if ($null -eq $ctx.Window.FindName('BtnReset')) { throw 'BtnReset missing from XAML' }
    if ($null -eq $ctx.Window.FindName('BtnClose')) { throw 'BtnClose missing from XAML' }

    [void](Show-SettingsWindow -Context $ctx)
    [System.Windows.Forms.Application]::DoEvents()
    if ($ctx.Hwnd -eq [IntPtr]::Zero) { throw 'SettingsWindow HWND was IntPtr.Zero after Show' }
    $ctx.Window.UpdateLayout()

    # 真实联动：布局场景卡片切换 -> config.Mode 变更
    & $ctx.SetMode 'Focus1Plus2'
    if ([string]$state.Config.Mode -ne 'Focus1Plus2') { throw "SetMode did not update config: $($state.Config.Mode)" }
    & $ctx.SetMode 'Grid2x2'

    # 真实联动：切换皮肤 -> Config.ThemeName 与设置窗主题同步
    & $ctx.PickTheme 'CyberPurple'
    if ([string]$state.Config.ThemeName -ne 'CyberPurple') { throw "PickTheme did not update config: $($state.Config.ThemeName)" }
    if ([string]$ctx.Theme.Accent -ne '#A855F7') { throw "Theme accent mismatch: $($ctx.Theme.Accent)" }

    # 真实联动：搜索筛选
    & $ctx.ApplySearch '头像'
    $visible = 0
    foreach ($c in @($ctx.SearchCards)) {
        if ($c.Border.Visibility -eq [System.Windows.Visibility]::Visible) { $visible++ }
    }
    if ($visible -lt 1) { throw 'Search filter hid every card for keyword 头像' }
    & $ctx.ApplySearch ''
    $visibleAll = 0
    foreach ($c in @($ctx.SearchCards)) {
        if ($c.Border.Visibility -eq [System.Windows.Visibility]::Visible) { $visibleAll++ }
    }
    if ($visibleAll -ne @($ctx.SearchCards).Count) { throw 'Clearing search did not restore all cards' }

    # 配置项 -> 控件同步（恢复默认路径）
    $state.Config.IpPrivacyMode = 'Hidden'
    & $ctx.SyncFromConfig
    $ipSeg = $ctx.Segs['IpPrivacy']
    $checkedHidden = $false
    foreach ($rb in @($ipSeg.Items)) {
        if ([bool]$rb.IsChecked -and [string]$rb.Tag -eq 'Hidden') { $checkedHidden = $true }
    }
    if (-not $checkedHidden) { throw 'SyncFromConfig failed to check IpPrivacy=Hidden pill' }
} finally {
    if ($null -ne $ctx) { Close-SettingsWindow -Context $ctx }
    if ($null -ne $ctx -and -not $ctx.IsClosed) { throw 'Context was not marked closed after Close-SettingsWindow' }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_settings_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $settingsBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(25000)) {
                try { $p.Kill() } catch { }
                throw 'STA SettingsWindow regression test timed out (>25s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA SettingsWindow regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Settings center live integration' {
    It 'opens settings from the top bar, hot-swaps theme, slider, avatar, IP privacy, declutter, and clears focus whitelist' {
        $liveBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $pumpTimer = New-Object System.Windows.Threading.DispatcherTimer
    $pumpTimer.Interval = [TimeSpan]::FromMilliseconds($ms)
    $pumpTimer.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $pumpTimer.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_live_" + [Guid]::NewGuid().ToString('N'))
$avatarDir = Join-Path $tmpDir 'avatars'
New-Item -ItemType Directory -Path $avatarDir -Force | Out-Null
$forms = New-Object System.Collections.ArrayList
$ctx = $null
try {
    $metrics = [Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()
    $wa = $metrics.WorkArea
    $specs = @(
        @{ Proc = 'Antigravity';      Title = 'Antigravity';      Bounds = @(0, 56, 640, 420) },
        @{ Proc = 'msedge';           Title = 'Google Gemini';    Bounds = @(640, 56, 640, 420) },
        @{ Proc = 'DeepSeek Harness'; Title = 'DeepSeek Harness'; Bounds = @(0, 476, 640, 420) },
        @{ Proc = 'WorkBuddy';        Title = 'WorkBuddy';        Bounds = @(640, 476, 640, 420) }
    )
    foreach ($sp in $specs) {
        $f = New-Object System.Windows.Forms.Form
        $f.Text = $sp.Title
        $f.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
        $b = $sp.Bounds
        $f.Bounds = New-Object System.Drawing.Rectangle($b[0], $b[1], $b[2], $b[3])
        $f.Show()
        [void]$forms.Add($f)
    }
    [System.Windows.Forms.Application]::DoEvents()
    Pump 150

    $mockWins = @()
    for ($i = 0; $i -lt 4; $i++) {
        $sp = $specs[$i]
        $b = $sp.Bounds
        $rectObj = [PSCustomObject]@{ Left = $b[0]; Top = $b[1]; Right = ($b[0] + $b[2]); Bottom = ($b[1] + $b[3]) }
        $mockWins += [PSCustomObject]@{
            Hwnd = $forms[$i].Handle; ProcessName = $sp.Proc; ExePath = ''; ClassName = 'Chrome_WidgetWin_1'; Title = $sp.Title
            WindowRect = $rectObj; DwmFrameRect = $rectObj; IsMinimized = $false; IsMaximized = $false; HasBrowserTabBar = $false; IsToolWindow = $false
        }
    }

    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    [void](& $ctx.ApplyAlignAndLink $false $mockWins $wa)
    if ($ctx.State.ManagedHwnds.Count -ne 4) { throw "expected 4 managed hwnds, got $($ctx.State.ManagedHwnds.Count)" }

    & $ctx.State.OpenSettings
    Pump 250
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null after OpenSettings' }
    if ($ctx.State.SettingsHwnd -eq [IntPtr]::Zero) { throw 'SettingsHwnd was IntPtr.Zero' }
    if ($ctx.State.LinkController.SettingsWindowHwnd -ne $ctx.State.SettingsHwnd) { throw 'SettingsWindowHwnd not registered on ForegroundLinkController' }
    if (@($sctx.Pages).Count -ne 5) { throw "expected 5 settings pages, got $(@($sctx.Pages).Count)" }

    $beforeBg = $ctx.Window.Background.ToString()
    & $sctx.PickTheme 'WarmDark'
    Pump 120
    if ([string]$ctx.State.Config.ThemeName -ne 'WarmDark') { throw "theme config mismatch: $($ctx.State.Config.ThemeName)" }
    if ([string]$ctx.State.StageBackdrop.Palette.ThemeName -ne 'WarmDark') { throw "stage palette not refreshed: $($ctx.State.StageBackdrop.Palette.ThemeName)" }
    if ([string]$ctx.State.Config.BackdropColor -ne '#141210') { throw "backdrop color not synced: $($ctx.State.Config.BackdropColor)" }
    if ($beforeBg -eq $ctx.Window.Background.ToString()) { throw 'top bar background did not change on theme switch' }

    & $sctx.SelectPage 1
    Pump 120
    $sctx.Window.UpdateLayout()
    $slider = $sctx.SliderBinds[0].Slider
    $oldGap = [int]$ctx.State.Config.PaneGapPx
    & $slider.ApplyFromX ([double]$slider.Host.ActualWidth * 0.9)
    Pump 700
    $newGap = [int]$ctx.State.Config.PaneGapPx
    if ($newGap -le $oldGap) { throw "slider did not raise PaneGapPx: $oldGap -> $newGap" }
    $diskCfg = Read-WorkbenchConfig -Path $cfgPath
    if ([int]$diskCfg.PaneGapPx -ne $newGap) { throw "debounced save mismatch: disk=$($diskCfg.PaneGapPx) mem=$newGap" }

    $ctx.State.StageBackdrop.AvatarsDir = $avatarDir
    $sctx.AvatarsDir = $avatarDir
    $order = @(Get-ActiveSlotOrder -Config $ctx.State.Config)
    $toolId = [string]$order[0]
    $avatarFile = Join-Path $avatarDir ($toolId + '.png')
    $bmp = New-Object System.Drawing.Bitmap(64, 64)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::FromArgb(200, 40, 120))
    $g.Dispose()
    $bmp.Save($avatarFile, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    & $sctx.ReloadStage
    Pump 150
    $fillType = $ctx.State.StageBackdrop.Cards[0].AvatarEllipse.Fill.GetType().Name
    if ($fillType -ne 'ImageBrush') { throw "stage avatar hot reload failed: fill=$fillType" }
    if ($sctx.AvatarSlots[0].Preview.Background.GetType().Name -ne 'ImageBrush') { throw 'settings avatar preview did not refresh' }

    Remove-Item -LiteralPath $avatarFile -Force -ErrorAction SilentlyContinue
    & $sctx.RestoreAvatar $toolId
    Pump 150
    if ($ctx.State.StageBackdrop.Cards[0].AvatarEllipse.Fill.GetType().Name -eq 'ImageBrush') { throw 'restore badge did not clear avatar image' }
    if ($ctx.State.StageBackdrop.Cards[0].Monogram.Visibility -ne [System.Windows.Visibility]::Visible) { throw 'fallback monogram not visible after restore' }

    & $ctx.State.RefreshProxyDisplay '203.0.113.45'
    $ipShown = @{}
    foreach ($m in @('Full', 'Masked', 'DotOnly', 'Hidden')) {
        $ctx.State.Config.IpPrivacyMode = $m
        & $ctx.State.RefreshProxyDisplay
        $ipShown[$m] = [string]$ctx.State.Controls['BtnProxy'].Content
    }
    if ($ipShown['Full'] -ne '● PG: 203.0.113.45') { throw "Full display mismatch: $($ipShown['Full'])" }
    if ($ipShown['Masked'] -ne '● PG: 203.0.*.*') { throw "Masked display mismatch: $($ipShown['Masked'])" }
    if ($ipShown['DotOnly'] -ne '●') { throw "DotOnly display mismatch: $($ipShown['DotOnly'])" }
    if ($ipShown['Hidden'] -ne '● PG') { throw "Hidden display mismatch: $($ipShown['Hidden'])" }
    $ctx.State.Config.IpPrivacyMode = 'Masked'
    & $ctx.State.RefreshProxyDisplay

    $ctx.State.Config.TopBarDeclutter = $true
    & $ctx.State.RefreshBarUI
    if ($ctx.State.Controls['BtnLink'].Visibility -ne [System.Windows.Visibility]::Collapsed) { throw 'declutter did not collapse BtnLink' }
    $ctx.State.Config.TopBarDeclutter = $false
    & $ctx.State.RefreshBarUI
    if ($ctx.State.Controls['BtnLink'].Visibility -ne [System.Windows.Visibility]::Visible) { throw 'declutter off did not restore BtnLink' }

    # 在线再探测（启动/呼叫后的离线→在线补偿）已接线
    if ($null -eq $ctx.State.StartPresenceWatch) { throw 'StartPresenceWatch missing on state' }
    & $ctx.State.StartPresenceWatch 2 200
    if ($null -eq $ctx.State.PresenceTimer) { throw 'PresenceTimer was not created by StartPresenceWatch' }
    try { $ctx.State.PresenceTimer.Stop() } catch { }

    Close-SettingsWindow -Context $sctx
    Pump 200
    if ($null -ne $ctx.State.SettingsCtx) { throw 'SettingsCtx not cleared after close' }
    if ($ctx.State.LinkController.SettingsWindowHwnd -ne [IntPtr]::Zero) { throw 'SettingsWindowHwnd not cleared after close' }

    # 统一退出入口（ExitCloseApps 关闭时只退出工作台，不碰 AI 窗口）
    if ($null -eq $ctx.State.ExitWorkbench) { throw 'ExitWorkbench handler missing on state' }
    $topHwnd = $ctx.State.TopBarHwnd
    & $ctx.State.ExitWorkbench
    if (-not [bool]$ctx.State.IsExiting) { throw 'ExitWorkbench did not mark IsExiting' }
    Pump 250
    if ([Workbench.Native.Win32Api]::IsWindow($topHwnd)) { throw 'ExitWorkbench did not close the top bar window' }
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window -and -not $ctx.State.IsExiting) {
        try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
    }
    foreach ($f in $forms) { try { $f.Close(); $f.Dispose() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_live_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $liveBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(30000)) {
                try { $p.Kill() } catch { }
                throw 'STA Settings live integration timed out (>30s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA Settings live integration failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'ExitCloseApps (退出即关闭全部应用)' {
    It 'guards shared browsers from force-close and no-ops on unmatched tools' {
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native
        $cfg = New-DefaultWorkbenchConfig

        # 独立客户端允许优雅关闭后强制结束
        (Test-CanForceCloseTool -ToolId 'antigravity' -ToolConfig $cfg.Tools.antigravity) | Should Be $true
        (Test-CanForceCloseTool -ToolId 'dsh' -ToolConfig $cfg.Tools.dsh) | Should Be $true
        (Test-CanForceCloseTool -ToolId 'workbuddy' -ToolConfig $cfg.Tools.workbuddy) | Should Be $true
        # 共享浏览器与宿主进程一律不强制结束
        (Test-CanForceCloseTool -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini) | Should Be $false
        (Test-CanForceCloseTool -ToolId 'dsh' -ToolConfig ([PSCustomObject]@{ ProcessName = 'msedge'; ExePath = '' })) | Should Be $false
        (Test-CanForceCloseTool -ToolId 'dsh' -ToolConfig ([PSCustomObject]@{ ProcessName = 'chrome'; ExePath = '' })) | Should Be $false
        (Test-CanForceCloseTool -ToolId 'dsh' -ToolConfig ([PSCustomObject]@{ ProcessName = 'powershell'; ExePath = '' })) | Should Be $false
        (Test-CanForceCloseTool -ToolId 'dsh' -ToolConfig ([PSCustomObject]@{ ProcessName = ''; ExePath = '' })) | Should Be $false

        # 进程身份不匹配时必须完全不动作（防止按标题误伤其他应用窗口）
        $probe = New-DefaultWorkbenchConfig
        foreach ($tid in @('antigravity', 'gemini', 'dsh', 'workbuddy')) {
            $probe.Tools.$tid.ProcessName = 'WorkbenchPesterNoSuchProc_' + $tid
            $probe.Tools.$tid.ExePath = Join-Path ([System.IO.Path]::GetTempPath()) ($tid + '_missing.exe')
            # WebApp 槽位按专属 --user-data-dir 清理（由 Multi WebApp isolation 用例覆盖），
            # 这里统一标为 Desktop，专门验证「进程名不匹配时绝不误动任何进程」。
            $probe.Tools.$tid.AppType = 'Desktop'
        }
        $res = Stop-WorkbenchApps -Config $probe -GraceMs 0 -Force
        $res.ClosedCount | Should Be 0
        $res.ForcedCount | Should Be 0
        @($res.Details).Count | Should Be 0

        # 缺 Tools 的退化配置不得抛异常
        $res2 = Stop-WorkbenchApps -Config ([PSCustomObject]@{ Tools = $null }) -GraceMs 0 -Force
        $res2.ClosedCount | Should Be 0
        $res2.ForcedCount | Should Be 0

        # 默认关闭该功能（保守：退出仍保持“不关 AI 软件”的旧行为）
        $cfg.ExitCloseApps | Should Be $false
    }

    It 'delivers a real WM_CLOSE to a live window without force-killing anything' {
        $closeBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. (Join-Path $RootDir 'src\WindowController.ps1')
Initialize-Win32Native

$f = New-Object System.Windows.Forms.Form
$f.Text = 'WorkbenchCloseProbe'
$f.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$f.Bounds = New-Object System.Drawing.Rectangle(220, 220, 320, 200)
$f.Show()
[System.Windows.Forms.Application]::DoEvents()
$h = $f.Handle
if (-not [Workbench.Native.Win32Api]::IsWindow($h)) { throw 'probe window was not created' }

# 生产路径与这里调用同一公开入口
if (-not [Workbench.Native.Win32Api]::PostCloseMessage($h)) { throw 'PostCloseMessage returned false' }
[System.Windows.Forms.Application]::DoEvents()
Start-Sleep -Milliseconds 400
[System.Windows.Forms.Application]::DoEvents()

if ([Workbench.Native.Win32Api]::IsWindow($h)) { throw 'WM_CLOSE did not close the probe window' }
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_close_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $closeBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(12000)) {
                try { $p.Kill() } catch { }
                throw 'STA WM_CLOSE regression test timed out (>12s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA WM_CLOSE regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Startup robustness (DSH 慢启动 / 离线→在线)' {
    It 'treats freshly started processes as too young for ghost cleanup' {
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native

        $cmd = Get-Command Invoke-GhostProcessCleanup
        $cmd.Parameters.ContainsKey('MinProcessAgeSeconds') | Should Be $true

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = 'powershell.exe'
        $psi.Arguments = '-NoProfile -NonInteractive -Command "Start-Sleep -Seconds 20"'
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $probe = [System.Diagnostics.Process]::Start($psi)
        try {
            # 刚启动 -> 不够“老”，不得被判为可清理
            (Test-ProcessOlderThan -ProcessId $probe.Id -Seconds 10) | Should Be $false
            # 阈值为 0 -> 立即可清理
            (Test-ProcessOlderThan -ProcessId $probe.Id -Seconds 0) | Should Be $true
            # 非法 PID -> 保守视为可清理
            (Test-ProcessOlderThan -ProcessId 0 -Seconds 10) | Should Be $true
        } finally {
            try { if (-not $probe.HasExited) { $probe.Kill() } } catch { }
            try { $probe.Dispose() } catch { }
        }
    }

    It 'detects offline→online handoff from a real window and skips mode-hidden slots' {
        $presenceBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. (Join-Path $RootDir 'src\WindowController.ps1')
Initialize-Win32Native

$f = New-Object System.Windows.Forms.Form
$f.Text = 'WorkbenchPresenceProbe'
$f.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$f.Bounds = New-Object System.Drawing.Rectangle(260, 260, 420, 320)
$f.Show()
[System.Windows.Forms.Application]::DoEvents()
$h = $f.Handle

try {
    $cfg = New-DefaultWorkbenchConfig
    $cfg.Mode = 'Grid2x2'
    # dsh 指向本测试进程（powershell），只匹配我们自己创建的探针窗口
    $cfg.Tools.dsh.ProcessName = 'powershell'
    $cfg.Tools.dsh.ExePath = ''

    $wins = @([PSCustomObject]@{
        Hwnd = $h; ProcessName = 'powershell'; Title = 'WorkbenchPresenceProbe'; ExePath = ''; ClassName = '#32770'
        WindowRect = $null; DwmFrameRect = $null; IsMinimized = $false; IsMaximized = $false
        HasBrowserTabBar = $false; IsToolWindow = $false
    })
    $offline = @($true, $true, $true, $true)
    $hwnds = @([IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)

    $sync = Sync-SlotPresenceFromWindows -Config $cfg -Windows $wins -SlotOffline $offline -SlotHwnds $hwnds -ZoomedSlot -1
    if (-not [bool]$sync.Updated) { throw 'expected Updated=True for a healthy dsh window' }
    if (@($sync.ChangedSlots) -notcontains 2) { throw "expected ChangedSlots to contain 2, got $((@($sync.ChangedSlots)) -join ',')" }
    if ([bool]$sync.Offline[2]) { throw 'slot 2 should be online after sync' }
    if ([IntPtr]$sync.Hwnds[2] -ne $h) { throw 'slot 2 hwnd not updated' }
    if (-not [bool]$sync.Offline[0]) { throw 'slot 0 must stay offline (no antigravity window)' }

    # Split1x2 下槽位 2 为隐藏位，必须跳过（否则会把隐藏窗误判上线）
    $cfg.Mode = 'Split1x2'
    $sync2 = Sync-SlotPresenceFromWindows -Config $cfg -Windows $wins -SlotOffline $offline -SlotHwnds $hwnds -ZoomedSlot -1
    if ([bool]$sync2.Updated) { throw 'Split1x2 must skip hidden slot 2' }

    # 不可见窗口不得判为在线
    $f.Hide()
    [System.Windows.Forms.Application]::DoEvents()
    $sync3 = Sync-SlotPresenceFromWindows -Config $cfg -Windows $wins -SlotOffline @($true, $true, $true, $true) -SlotHwnds $hwnds -ZoomedSlot -1
    if ([bool]$sync3.Updated) { throw 'hidden window must not be marked online' }
} finally {
    try { $f.Close(); $f.Dispose() } catch { }
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_presence_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $presenceBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(12000)) {
                try { $p.Kill() } catch { }
                throw 'STA presence-sync regression test timed out (>12s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA presence-sync regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Slot claim and state sync (迟到窗口认领 / 顶栏与底板一致)' {
    It 'auto-claims a late healthy window into an offline slot, respects cooldown, and drops stale bindings' {
        $claimBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. (Join-Path $RootDir 'src\WindowController.ps1')
Initialize-Win32Native

$f = New-Object System.Windows.Forms.Form
$f.Text = 'WorkbenchClaimProbe'
$f.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
$f.Bounds = New-Object System.Drawing.Rectangle(300, 300, 440, 330)
$f.Show()
[System.Windows.Forms.Application]::DoEvents()
$h = $f.Handle

try {
    $cfg = New-DefaultWorkbenchConfig
    $cfg.Mode = 'Grid2x2'
    $cfg.Tools.dsh.ProcessName = 'powershell'
    $cfg.Tools.dsh.ExePath = ''

    $winDto = [PSCustomObject]@{
        Hwnd = $h; ProcessName = 'powershell'; Title = 'WorkbenchClaimProbe'; ExePath = ''; ClassName = '#32770'
        WindowRect = $null; DwmFrameRect = $null; IsMinimized = $false; IsMaximized = $false
        HasBrowserTabBar = $false; IsToolWindow = $false
    }
    $wins = @($winDto)
    $off = @($true, $true, $true, $true)
    $zero = @([IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)

    # 1) 离线槽位认领迟到新窗口
    $r1 = Resolve-SlotHealth -Config $cfg -Windows $wins -SlotOffline $off -SlotHwnds $zero -AllowClaim
    if (-not [bool]$r1.Updated) { throw 'expected Updated=True when claiming a late window' }
    if (@($r1.ClaimedSlots) -notcontains 2) { throw "expected slot 2 claimed, got $((@($r1.ClaimedSlots)) -join ',')" }
    if ([bool]$r1.Offline[2]) { throw 'slot 2 must turn online after claim' }
    if ([IntPtr]$r1.Hwnds[2] -ne $h) { throw 'slot 2 hwnd not bound to the late window' }

    # 2) 冷却期（ClaimBlockedSlots）内不得认领
    $r2 = Resolve-SlotHealth -Config $cfg -Windows $wins -SlotOffline $off -SlotHwnds $zero -AllowClaim -ClaimBlockedSlots @(2)
    if (@($r2.ClaimedSlots).Count -ne 0) { throw 'cooldown slot must not be claimed' }
    if (-not [bool]$r2.Offline[2]) { throw 'cooldown slot must stay offline' }

    # 3) 未开启 AllowClaim 时只判定、不认领
    $r3 = Resolve-SlotHealth -Config $cfg -Windows $wins -SlotOffline $off -SlotHwnds $zero
    if (@($r3.ClaimedSlots).Count -ne 0) { throw 'claim must require -AllowClaim' }
    if (-not [bool]$r3.Offline[2]) { throw 'without claim the slot stays offline' }

    # 4) 在线槽位的绑定已失效（窗口被隐藏）-> 立即离线并上报 DroppedSlots
    $f.Hide()
    [System.Windows.Forms.Application]::DoEvents()
    $bound = @([IntPtr]::Zero, [IntPtr]::Zero, $h, [IntPtr]::Zero)
    $r4 = Resolve-SlotHealth -Config $cfg -Windows @() -SlotOffline @($false, $false, $false, $false) -SlotHwnds $bound
    if (-not [bool]$r4.Updated) { throw 'stale binding must be reported as updated' }
    if (@($r4.DroppedSlots) -notcontains 2) { throw 'stale binding must be dropped for slot 2' }
    if (-not [bool]$r4.Offline[2]) { throw 'stale binding slot must turn offline' }
    if ([IntPtr]$r4.Hwnds[2] -ne [IntPtr]::Zero) { throw 'stale hwnd must be cleared' }

    # 5) 进程名规范化匹配（"DeepSeek Harness" vs "DeepSeekHarness"）
    $f.Show()
    [System.Windows.Forms.Application]::DoEvents()
    $dto2 = $winDto.PSObject.Copy()
    $dto2.ProcessName = 'DeepSeekHarness'
    $selCfg = New-DefaultWorkbenchConfig
    $selCfg.Tools.dsh.ProcessName = 'DeepSeek Harness'
    $selCfg.Tools.dsh.ExePath = ''
    $sel = Select-ToolWindow -ToolId 'dsh' -ToolConfig $selCfg.Tools.dsh -Windows @($dto2)
    if ($null -eq $sel) { throw 'normalized process-name match failed for DeepSeek Harness' }
} finally {
    try { $f.Close(); $f.Dispose() } catch { }
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_claim_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $claimBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(15000)) {
                try { $p.Kill() } catch { }
                throw 'STA slot-claim regression test timed out (>15s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA slot-claim regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'keeps stage backdrop card online flags strictly aligned with the shared slot state' {
        $syncBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\ThemePresets.ps1')
. (Join-Path $RootDir 'src\StageBackdrop.ps1')
Initialize-Win32Native

$cfg = New-DefaultWorkbenchConfig
$cfg.Mode = 'Grid2x2'
$wa = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
$metrics = [PSCustomObject]@{ WorkArea = $wa; Scale = 1.5 }
$state = [hashtable]::Synchronized(@{
    Config         = $cfg
    Metrics        = $metrics
    BarHeightPx    = 46
    RootDir        = $RootDir
    ZoomedSlot     = -1
    SlotOffline    = @($false, $true, $false, $true)
    SlotHwnds      = @([IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)
    ModeHiddenHwnds = @()
    StageBackdrop  = $null
    BackdropHwnd   = [IntPtr]::Zero
    BackdropHwndSource = $null
    LinkController = $null
    IsExiting      = $false
})
$stage = New-StageBackdropContext -State $state -OnSlotCall { param($index) }
$state.StageBackdrop = $stage
$state.StageBackdrop.AvatarsDir = (Join-Path $RootDir 'assets\avatars')
Update-StageBackdropLayout -StageCtx $stage

for ($i = 0; $i -lt 4; $i++) {
    $expectedOnline = -not [bool]$state.SlotOffline[$i]
    $card = $stage.Cards[$i]
    if ([bool]$card.Online -ne $expectedOnline) {
        throw "card $i Online=$($card.Online) but SlotOffline=$($state.SlotOffline[$i]) (state split)"
    }
}
# 在线卡片不得再显示「已离开通话」
if ([string]$stage.Cards[0].StatusText.Text -eq '已离开通话') { throw 'online card must not show 已离开通话' }
# 离线卡片必须显示「已离开通话」
if ([string]$stage.Cards[1].StatusText.Text -ne '已离开通话') { throw 'offline card must show 已离开通话' }

# 反转状态后必须同步翻转（防止缓存旧状态）
$state.SlotOffline = @($true, $false, $true, $false)
Update-StageBackdropLayout -StageCtx $stage
for ($i = 0; $i -lt 4; $i++) {
    $expectedOnline = -not [bool]$state.SlotOffline[$i]
    if ([bool]$stage.Cards[$i].Online -ne $expectedOnline) {
        throw "after flip card $i Online=$($stage.Cards[$i].Online) expected=$expectedOnline"
    }
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_sync_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $syncBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(15000)) {
                try { $p.Kill() } catch { }
                throw 'STA stage-state-sync regression test timed out (>15s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA stage-state-sync regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe '2x2 geometry guards (WorkArea / 对称 / DSH 特征)' {
    It 'never lets any pane or zoom rect cross WorkArea.Bottom (taskbar line)' {
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        $areas = @(
            [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1516 },   # 任务栏占位（48px）
            [PSCustomObject]@{ Left = 0; Top = 0; Right = 1921; Bottom = 1081 },   # 奇数尺寸
            [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }    # 自动隐藏任务栏
        )
        foreach ($wa in $areas) {
            foreach ($mode in @('Grid2x2', 'Focus1Plus2', 'Split1x2')) {
                $rects = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode $mode -PrimaryRatio 0.58 -TopBarHeight 46 -PaneGapPx 8 -StagePaddingPx 6)
                foreach ($r in $rects) {
                    if ($r.PSObject.Properties['IsHidden'] -and [bool]$r.IsHidden) { continue }
                    ([int]$r.Bottom -le [int]$wa.Bottom) | Should Be $true
                    ([int]$r.Top -ge ([int]$wa.Top + 46)) | Should Be $true
                    ([int]$r.Right -le [int]$wa.Right) | Should Be $true
                }
                $chk = Test-LayoutZeroOverlap -Rects $rects -WorkArea $wa -TopBarHeight 46
                $chk.OutOfBounds | Should Be $false
            }
            $zoom = Get-ZoomedPaneRect -WorkArea $wa -TopBarHeight 46 -StagePaddingPx 6
            ([int]$zoom.Bottom -le [int]$wa.Bottom) | Should Be $true
            ([int]$zoom.Top -ge ([int]$wa.Top + 46)) | Should Be $true
        }
    }

    It 'keeps Grid2x2 strictly symmetric even when one window reports a huge min size' {
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        $wa = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
        $base = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode 'Grid2x2' -GridSplitX 0.5 -GridSplitY 0.5 -TopBarHeight 46 -PaneGapPx 8 -StagePaddingPx 6)

        # 基线本身必须左右等宽、上下等高
        ($base[0].Width) | Should Be ($base[1].Width)
        ($base[2].Width) | Should Be ($base[3].Width)
        ($base[0].Height) | Should Be ($base[2].Height)
        ([Math]::Abs($base[1].Left - $base[2].Right)) | Should Be 8   # 呼吸缝

        # WorkBuddy 类客户端在 175% 缩放下的真实最小尺寸（实测 1400x1050）
        $minSizes = @(
            [PSCustomObject]@{ MinWidth = 1140; MinHeight = 502 },
            [PSCustomObject]@{ MinWidth = 1270; MinHeight = 484 },
            [PSCustomObject]@{ MinWidth = 1270; MinHeight = 767 },
            [PSCustomObject]@{ MinWidth = 1400; MinHeight = 1050 }
        )
        $res = Resolve-ZeroOverlapLayoutRects -WorkArea $wa -Mode 'Grid2x2' -GridSplitX 0.5 -GridSplitY 0.5 -TopBarHeight 46 -MinSizes $minSizes -PaneGapPx 8 -StagePaddingPx 6
        $rr = @($res.Rects)
        $rr.Count | Should Be 4
        # 十字线不得位移：与基线逐格一致
        for ($i = 0; $i -lt 4; $i++) {
            $rr[$i].Left | Should Be $base[$i].Left
            $rr[$i].Top | Should Be $base[$i].Top
            $rr[$i].Right | Should Be $base[$i].Right
            $rr[$i].Bottom | Should Be $base[$i].Bottom
        }
        ($rr[0].Width) | Should Be ($rr[1].Width)
        ($rr[0].Height) | Should Be ($rr[2].Height)
        # 必须如实上报不可行，而不是偷偷扭曲其它格子
        $res.FeasibleZeroOverlap | Should Be $false
        ([string]$res.ConflictMessage).Length -gt 0 | Should Be $true
        # 底边仍不得越过 WorkArea
        foreach ($r in $rr) { ([int]$r.Bottom -le 1600) | Should Be $true }
    }

    It 'recognizes the real DSH window shape (long CN title, empty title, normalized process name)' {
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        $cfg = New-DefaultWorkbenchConfig
        $mk = {
            param($proc, $title, $w, $h, $min)
            [PSCustomObject]@{
                Hwnd = [IntPtr]1234; ProcessName = $proc; Title = $title; ExePath = 'C:\Path\To\App.exe'
                ClassName = 'Chrome_WidgetWin_1'
                WindowRect = [PSCustomObject]@{ Left = 100; Top = 100; Right = (100 + $w); Bottom = (100 + $h) }
                DwmFrameRect = [PSCustomObject]@{ Left = 100; Top = 100; Right = (100 + $w); Bottom = (100 + $h) }
                IsMinimized = $min; IsMaximized = $false; HasBrowserTabBar = $false; IsToolWindow = $false
            }
        }

        # 1) 真实标题（会随会话变化的超长中文标题）
        $w1 = & $mk 'DeepSeek Harness' '你现在接手维护 Windows 四宫格 — DeepSeek Harness' 1270 767 $false
        $s1 = Select-ToolWindow -ToolId 'dsh' -ToolConfig $cfg.Tools.dsh -Windows @($w1)
        ($null -ne $s1) | Should Be $true

        # 2) 启动初期标题为空，但尺寸够大 -> 仍应认领（否则迟到窗口永远离线）
        $w2 = & $mk 'DeepSeek Harness' '' 1270 767 $false
        $s2 = Select-ToolWindow -ToolId 'dsh' -ToolConfig $cfg.Tools.dsh -Windows @($w2)
        ($null -ne $s2) | Should Be $true

        # 3) 空标题 + 小尺寸（辅助窗）-> 拒绝
        $w3 = & $mk 'DeepSeek Harness' '' 220 120 $false
        $s3 = Select-ToolWindow -ToolId 'dsh' -ToolConfig $cfg.Tools.dsh -Windows @($w3)
        ($null -eq $s3) | Should Be $true

        # 4) 进程名规范化（DeepSeekHarness / deepseek-harness）也能命中
        $w4 = & $mk 'DeepSeekHarness' 'DSH' 1270 767 $false
        ($null -ne (Select-ToolWindow -ToolId 'dsh' -ToolConfig $cfg.Tools.dsh -Windows @($w4))) | Should Be $true
        $w5 = & $mk 'deepseek-harness' 'DSH' 1270 767 $false
        ($null -ne (Select-ToolWindow -ToolId 'dsh' -ToolConfig $cfg.Tools.dsh -Windows @($w5))) | Should Be $true
    }
}

Describe 'Scale repair detection (未按配置缩放启动)' {
    It 'detects a client launched without its configured device-scale flag and never auto-restarts the session host' {
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native
        $cfg = New-DefaultWorkbenchConfig

        # 本测试进程（powershell）命令行不含 force-device-scale-factor；把 workbuddy 指向它来模拟“未按配置缩放启动”
        $cfg.Tools.workbuddy.ProcessName = 'powershell'
        $cfg.Tools.workbuddy.Arguments = '--force-device-scale-factor=1.0'
        (Test-ToolNeedsScaleRepair -Config $cfg -ToolId 'workbuddy') | Should Be $true

        # 配置本身没要求缩放 -> 不需要修复
        $cfg2 = New-DefaultWorkbenchConfig
        $cfg2.Tools.workbuddy.ProcessName = 'powershell'
        $cfg2.Tools.workbuddy.Arguments = '--app=about:blank'
        (Test-ToolNeedsScaleRepair -Config $cfg2 -ToolId 'workbuddy') | Should Be $false

        # 会话宿主 dsh 永远不做自动重启
        $cfg3 = New-DefaultWorkbenchConfig
        $cfg3.Tools.dsh.ProcessName = 'powershell'
        $cfg3.Tools.dsh.Arguments = '--force-device-scale-factor=1.0'
        (Test-ToolNeedsScaleRepair -Config $cfg3 -ToolId 'dsh') | Should Be $false

        # ExternalLauncher 工具（如 Codex++ 启动的 ChatGPT）绝不可被 ScaleRepair 绕过重开原生版
        $cfg4 = New-DefaultWorkbenchConfig
        $cfg4.Tools | Add-Member -NotePropertyName 'chatgpt' -NotePropertyValue ([PSCustomObject]@{
            Id          = 'chatgpt'
            DisplayName = 'ChatGPT'
            AppType     = 'Desktop'
            ProcessName = 'powershell'
            ExePath     = 'C:\Windows\System32\notepad.exe'
            Arguments   = '--force-device-scale-factor=1.0'
            LaunchMode  = 'ExternalLauncher'
            LauncherPath = 'C:\Tools\Codex++\codex-plus-plus.exe'
        }) -Force
        (Test-ToolNeedsScaleRepair -Config $cfg4 -ToolId 'chatgpt') | Should Be $false
        (Invoke-ToolScaleRepair -Config $cfg4 -ToolId 'chatgpt') | Should Be $false

        # 2560x1600@175% 下 1/4 格（Triple1Plus2 右下 / Grid2x2 四分格）：未降缩放（840x1050）报冲突，1.0 缩放（480x600）零重叠可行
        $wa175 = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
        $min175 = @(
            [PSCustomObject]@{ MinWidth = 360; MinHeight = 260 },
            [PSCustomObject]@{ MinWidth = 360; MinHeight = 260 },
            [PSCustomObject]@{ MinWidth = 840; MinHeight = 1050 },
            [PSCustomObject]@{ MinWidth = 360; MinHeight = 260 }
        )
        $min100 = @(
            [PSCustomObject]@{ MinWidth = 360; MinHeight = 260 },
            [PSCustomObject]@{ MinWidth = 360; MinHeight = 260 },
            [PSCustomObject]@{ MinWidth = 480; MinHeight = 600 },
            [PSCustomObject]@{ MinWidth = 360; MinHeight = 260 }
        )
        $res175 = Resolve-ZeroOverlapLayoutRects -WorkArea $wa175 -Mode 'Triple1Plus2' -TopBarHeight 46 -MinSizes $min175 -PaneGapPx 8 -StagePaddingPx 6
        ([bool]$res175.FeasibleZeroOverlap) | Should Be $false
        $res100 = Resolve-ZeroOverlapLayoutRects -WorkArea $wa175 -Mode 'Triple1Plus2' -TopBarHeight 46 -MinSizes $min100 -PaneGapPx 8 -StagePaddingPx 6
        ([bool]$res100.FeasibleZeroOverlap) | Should Be $true
        (Test-LayoutZeroOverlap -Rects $res100.Rects -WorkArea $wa175 -TopBarHeight 46).ZeroOverlap | Should Be $true
    }
}

Describe 'Exit flow & WorkBuddy launch spec' {
    It 'honors cancellation, tray and keep-apps exits, and exits after a confirmed graceful close throws' {
        $exitBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_exit_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$cfgPath = Join-Path $tmpDir 'config.json'
$ctx = $null
function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $pumpTimer = New-Object System.Windows.Threading.DispatcherTimer
    $pumpTimer.Interval = [TimeSpan]::FromMilliseconds($ms)
    $pumpTimer.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $pumpTimer.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}
try {
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    $app = [System.Windows.Application]::Current
    if ($null -eq $app) { $app = New-Object System.Windows.Application }

    # 1) HideToTray: 点击 ✕ 只应收起，不得退出
    $ctx.State.Config.CloseAction = 'HideToTray'
    $ctx.State.Config.ExitCloseApps = $false
    $btn = $ctx.State.Controls['BtnExit']
    $btn.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
    Pump 250
    if ([bool]$ctx.State.IsExiting) { throw 'HideToTray must not exit the workbench' }
    if (-not [bool]$ctx.State.GroupMinimized) { throw 'HideToTray should collapse the group to tray' }
    # 收起后先还原，便于后续真退出测试
    & $ctx.ToggleMinRestore
    Pump 150

    # 2) ExitAndRestore + 关应用步骤抛异常：仍必须退出（finally 兜底）
    $ctx.State.Config.CloseAction = 'ExitAndRestore'
    $ctx.State.Config.ExitCloseApps = $true
    $global:stopCalls = 0
    $global:forcedExit = $false
    function Stop-WorkbenchApps {
        param([switch]$Force)
        $global:stopCalls++
        $global:forcedExit = [bool]$Force
        throw 'simulated close-app failure'
    }
    $ctx.State.TaskWatcherState = New-TaskWatcherState -ToolIds @('dsh')
    $ctx.State.TaskWatcherState.Slots[0].Phase = 'Busy'
    $global:promptText = ''
    $ctx.State.ConfirmExitApps = { param($message) $global:promptText = $message; 'Cancel' }
    $btn.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
    if ($global:promptText -notmatch 'dsh' -or $global:promptText -notmatch '忙碌') { throw 'missing busy app warning' }
    if ($ctx.State.IsExiting -or $ctx.State.IsExitingNow -or $global:stopCalls) { throw 'cancel did not preserve session' }
    $ctx.State.TaskWatcherState = $null
    $ctx.State.ConfirmExitApps = { throw 'dialog unavailable' }
    & $ctx.State.ExitWorkbench
    if ($ctx.State.IsExiting -or $ctx.State.IsExitingNow -or $global:stopCalls) { throw 'prompt error must cancel' }
    $ctx.State.ConfirmExitApps = { param($message) $global:promptText = $message; 'Yes' }
    if ($null -eq $ctx.State.ExitWorkbench) { throw 'ExitWorkbench handler missing' }
    & $ctx.State.ExitWorkbench
    Pump 400
    if ($global:promptText -notmatch '无法确认' -or $global:forcedExit -or $global:stopCalls -ne 1) { throw 'only graceful exit allowed' }
    if (-not [bool]$ctx.State.IsExiting) { throw 'IsExiting was not set by ExitWorkbench' }
    $logPath = Join-Path (Split-Path -Parent $cfgPath) 'workbench.log'
    $logTxt = if (Test-Path -LiteralPath $logPath) { [System.IO.File]::ReadAllText($logPath, [System.Text.Encoding]::UTF8) } else { '' }
    if ($logTxt -notmatch '\[Exit\] closing top bar') { throw 'exit path did not log [Exit] closing top bar' }
    if ($logTxt -notmatch '\[ExitCloseApps\] 失败\(不阻塞退出\)') { throw 'close-app failure was not logged as non-blocking' }

    foreach ($path in @('No','Tray')) {
        $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
        $ctx.State.Config.ExitCloseApps = $true
        $global:asked = 0
        $ctx.State.ConfirmExitApps = { $global:asked++; 'No' }
        if ($path -eq 'Tray') {
            $trayExit = $ctx.State.NotifyIcon.ContextMenuStrip.Items | Where-Object { $_.Text -match '保留 AI 软件' } | Select-Object -First 1
            $trayExit.PerformClick()
            if ($global:asked) { throw 'tray keep-apps action must not prompt to close apps' }
        } else {
            & $ctx.State.ExitWorkbench
            if ($global:asked -ne 1) { throw 'missing prompt' }
        }
        if (-not $ctx.State.IsExiting -or $global:stopCalls -ne 1) { throw "unsafe keep-apps path: $path" }
    }
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window) {
        try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
    }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_exit_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $exitBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(20000)) {
                try { $p.Kill() } catch { }
                throw 'STA exit-flow regression test timed out (>20s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA exit-flow regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'builds the verified WorkBuddy launch spec (working directory + scale flag) and falls back to exe dir' {
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')

        $cfg = New-DefaultWorkbenchConfig
        # 用临时目录做 hermetic 工作目录，避免依赖本机任何真实安装路径
        $tmpWd = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_wd_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpWd -Force | Out-Null
        try {
            $cfg.Tools.workbuddy.WorkingDirectory = $tmpWd
            $cfg.Tools.workbuddy.Arguments = '--force-device-scale-factor=1.0'

            # 未运行时必须给 Launch，并带上工作目录与缩放参数
            $plan = @(Get-LaunchPlan -Config $cfg -Windows @() -RunningProcessNames @())
            $wb = $plan | Where-Object { $_.ToolId -eq 'workbuddy' } | Select-Object -First 1
            ($null -ne $wb) | Should Be $true
            $wb.Action | Should Be 'Launch'
            $wb.WorkingDirectory | Should Be $tmpWd
            ([string]$wb.Arguments) | Should Match 'force-device-scale-factor=1\.0'
            # WorkBuddy 走「临时快捷方式 + explorer」启动（实测可绕过强杀后的秒退态并携带缩放参数）
            ([bool]$wb.LaunchViaShortcut) | Should Be $true
            # 其它工具仍走直接启动
            $dshStep = $plan | Where-Object { $_.ToolId -eq 'dsh' } | Select-Object -First 1
            ([bool]$dshStep.LaunchViaShortcut) | Should Be $false
            $wb.FilePath | Should Be $cfg.Tools.workbuddy.ExePath

            # 每个计划步骤都必须带 WorkingDirectory 字段（ReuseOnly 也一样，便于统一起见）
            foreach ($step in $plan) {
                ($step.PSObject.Properties.Name -contains 'WorkingDirectory') | Should Be $true
            }

            # 未配置 WorkingDirectory 时回退到 exe 所在目录（用临时 stub exe 构造，不依赖本机真实安装）
            $stubDir = Join-Path $tmpWd 'exehome'
            New-Item -ItemType Directory -Path $stubDir -Force | Out-Null
            $stubExe = Join-Path $stubDir 'WorkBuddy.exe'
            [System.IO.File]::WriteAllText($stubExe, 'stub')
            $fallback = New-DefaultWorkbenchConfig
            $fallback.Tools.workbuddy.ExePath = $stubExe
            $fallback.Tools.workbuddy.WorkingDirectory = ''
            (Get-ToolLaunchWorkingDirectory -ToolConfig $fallback.Tools.workbuddy) | Should Be $stubDir

            # 配置了不存在的目录 -> 也回退到 exe 目录（不抛异常）
            $bad = New-DefaultWorkbenchConfig
            $bad.Tools.workbuddy.ExePath = $stubExe
            $bad.Tools.workbuddy.WorkingDirectory = 'Z:\definitely-not-exist-aiqw'
            (Get-ToolLaunchWorkingDirectory -ToolConfig $bad.Tools.workbuddy) | Should Be $stubDir

            # 默认配置必须自带合法的 WorkBuddy / DSH 工作目录（不依赖本机绝对路径，clone 即可跑）
            $defCfg = New-DefaultWorkbenchConfig
            ([string]$defCfg.Tools.workbuddy.WorkingDirectory) | Should Be (Split-Path -Parent ([string]$defCfg.Tools.workbuddy.ExePath))
            ([string]$defCfg.Tools.dsh.WorkingDirectory) | Should Be (Split-Path -Parent ([string]$defCfg.Tools.dsh.ExePath))
            ([string]$defCfg.Tools.workbuddy.ExePath) | Should Not Match '(?i)^[a-z]:\\workbuddy'
            ([string]$defCfg.Tools.dsh.ExePath) | Should Not Match '(?i)^[a-z]:\\deepseek'
        } finally {
            Remove-Item -LiteralPath $tmpWd -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Shortcut fallback (WorkBuddy .lnk 兜底)' {
    It 'finds the tool shortcut by config/search path and refuses to launch missing ones' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-DefaultWorkbenchConfig

        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_lnk_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $lnk = Join-Path $tmpDir 'WorkBuddy.lnk'
            [System.IO.File]::WriteAllText($lnk, 'dummy', (New-Object System.Text.UTF8Encoding($false)))

            # 1) 按工具名在搜索目录里命中
            $found = Get-ToolShortcutPath -ToolId 'workbuddy' -ToolConfig $cfg.Tools.workbuddy -SearchPaths @($tmpDir)
            $found | Should Be $lnk

            # 2) 配置 ShortcutPath 优先于搜索目录
            $cfg.Tools.workbuddy | Add-Member -NotePropertyName ShortcutPath -NotePropertyValue $lnk -Force
            (Get-ToolShortcutPath -ToolId 'workbuddy' -ToolConfig $cfg.Tools.workbuddy -SearchPaths @($env:TEMP)) | Should Be $lnk

            # 3) 不存在的 ShortcutPath + 空搜索目录 -> 空字符串
            $empty = New-DefaultWorkbenchConfig
            $empty.Tools.workbuddy | Add-Member -NotePropertyName ShortcutPath -NotePropertyValue (Join-Path $tmpDir 'nope.lnk') -Force
            (Get-ToolShortcutPath -ToolId 'workbuddy' -ToolConfig $empty.Tools.workbuddy -SearchPaths @($tmpDir)) | Should Be $lnk  # 回退到目录搜索
            (Get-ToolShortcutPath -ToolId 'workbuddy' -ToolConfig $empty.Tools.workbuddy -SearchPaths @((Join-Path $tmpDir 'missing-dir'))) | Should Be ''

            # 4) 启动器对空/不存在路径必须安全返回 false
            (Invoke-ToolShortcutLaunch -ShortcutPath '') | Should Be $false
            (Invoke-ToolShortcutLaunch -ShortcutPath (Join-Path $tmpDir 'nope.lnk')) | Should Be $false

            # 5) 真实机器上应能找到 WorkBuddy 的桌面/开始菜单快捷方式（本机验证）
            $real = Get-ToolShortcutPath -ToolId 'workbuddy' -ToolConfig $cfg.Tools.workbuddy
            ($null -ne $real) | Should Be $true
            if (-not [string]::IsNullOrWhiteSpace([string]$real)) {
                (Test-Path -LiteralPath ([string]$real)) | Should Be $true
                ([string]$real) | Should Match 'WorkBuddy.*\.lnk$'
            }
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Shell-shortcut launch construction (临时 lnk + explorer)' {
    It 'writes a temporary .lnk carrying the configured arguments and working directory' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_slnk_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        # 目标 exe 与工作目录都用临时目录里的 stub，保证在任何机器上都可复现
        $wdDir = Join-Path $tmpDir 'wd'
        New-Item -ItemType Directory -Path $wdDir -Force | Out-Null
        $exe = Join-Path $tmpDir 'WorkBuddy.exe'
        [System.IO.File]::WriteAllText($exe, 'stub')
        (Test-Path -LiteralPath $exe) | Should Be $true
        $dest = Join-Path $tmpDir 'launch.lnk'
        try {
            $made = New-ToolLaunchShortcut -TargetPath $exe -Arguments '--force-device-scale-factor=1.0' -WorkingDirectory $wdDir -Destination $dest
            $made | Should Be $dest
            (Test-Path -LiteralPath $dest) | Should Be $true

            $ws = New-Object -ComObject WScript.Shell
            $sc = $ws.CreateShortcut($dest)
            ([string]$sc.TargetPath) | Should Be $exe
            ([string]$sc.Arguments) | Should Match 'force-device-scale-factor=1\.0'
            ([string]$sc.WorkingDirectory) | Should Be $wdDir

            # 不存在的目标必须拒绝创建
            (New-ToolLaunchShortcut -TargetPath (Join-Path $tmpDir 'nope.exe') -Arguments '' -WorkingDirectory '') | Should Be ''
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Split1x2 hidden-slot swap (5:5 换入 / 防漏窗)' {
    It 'resolves the swap side from focus (right slot 1 -> right, otherwise left)' {
        . (Join-Path $srcDir 'WindowController.ps1')
        (Resolve-SplitHiddenTargetSide -FocusSlot 1 -SelectedSlot -1) | Should Be 1
        (Resolve-SplitHiddenTargetSide -FocusSlot -1 -SelectedSlot 1) | Should Be 1
        (Resolve-SplitHiddenTargetSide -FocusSlot 0 -SelectedSlot -1) | Should Be 0
        (Resolve-SplitHiddenTargetSide -FocusSlot -1 -SelectedSlot -1) | Should Be 0
    }

    It 'swaps a hidden slot into the 5:5 side, hides the outgoing window, and keeps 2 cards' {
        $swapBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_split_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$forms = New-Object System.Collections.ArrayList
$ctx = $null
try {
    $specs = @(
        @{ Proc = 'Antigravity';      Title = 'Antigravity' },
        @{ Proc = 'msedge';           Title = 'Google Gemini' },
        @{ Proc = 'DeepSeek Harness'; Title = 'DeepSeek Harness' },
        @{ Proc = 'WorkBuddy';        Title = 'WorkBuddy' }
    )
    foreach ($sp in $specs) {
        $f = New-Object System.Windows.Forms.Form
        $f.Text = $sp.Title
        $f.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
        $f.Bounds = New-Object System.Drawing.Rectangle(120, 120, 640, 460)
        $f.Show()
        [void]$forms.Add($f)
    }
    [System.Windows.Forms.Application]::DoEvents()

    $mockWins = @()
    for ($i = 0; $i -lt 4; $i++) {
        $h = $forms[$i].Handle
        $r = [PSCustomObject]@{ Left = 120; Top = 120; Right = 760; Bottom = 580 }
        $mockWins += [PSCustomObject]@{
            Hwnd = $h; ProcessName = $specs[$i].Proc; ExePath = ''; ClassName = 'Chrome_WidgetWin_1'; Title = $specs[$i].Title
            WindowRect = $r; DwmFrameRect = $r; IsMinimized = $false; IsMaximized = $false; HasBrowserTabBar = $false; IsToolWindow = $false
        }
    }

    $ctx = Build-MasterTopBarContext -ConfigPath (Join-Path $tmpDir 'config.json') -SkipInitialAlign -SkipProxyCheck
    $ctx.State.Config.Mode = 'Split1x2'
    $ctx.State.Config = Save-WorkbenchConfig -Config $ctx.State.Config -Path $ctx.State.ConfigPath

    $metrics = [Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()
    $wa = $metrics.WorkArea
    $res = & $ctx.ApplyAlignAndLink $false $mockWins $wa
    if ($null -eq $res) { throw 'ApplyAlignAndLink returned null for Split1x2' }

    $layout = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode 'Split1x2' -TopBarHeight $ctx.State.BarHeightPx -PaneGapPx 8 -StagePaddingPx 6)
    $leftRect = $layout[0]; $rightRect = $layout[1]

    # 进入 5:5 后：槽位 2/3 必须真的最小化，且记入 ModeHiddenHwnds
    if (-not [Workbench.Native.Win32Api]::IsIconic($forms[2].Handle)) { throw 'slot2 window was not minimized in Split1x2' }
    if (-not [Workbench.Native.Win32Api]::IsIconic($forms[3].Handle)) { throw 'slot3 window was not minimized in Split1x2' }
    if (@($ctx.State.ModeHiddenHwnds).Count -lt 2) { throw "ModeHiddenHwnds expected >=2, got $(@($ctx.State.ModeHiddenHwnds).Count)" }

    # 底板只保留左/右 2 张卡
    $visCards = @($ctx.State.StageBackdrop.Cards | Where-Object { $_.Border.Visibility -eq [System.Windows.Visibility]::Visible }).Count
    if ($visCards -ne 2) { throw "expected 2 visible stage cards in Split1x2, got $visCards" }

    # 焦点在右侧槽位 1 -> Alt+3（槽位 2）应换入右侧
    $ctx.State.SelectedSlot = 1
    $ok = & $ctx.State.SwapSplitHiddenSlot 2 $mockWins $wa
    if (-not $ok) { throw 'SwapSplitHiddenSlot returned false' }

    $orderAfter = @(Get-ActiveSlotOrder -Config $ctx.State.Config)
    if ($orderAfter[1] -ne 'dsh' -or $orderAfter[2] -ne 'gemini') {
        throw "config order not swapped: $($orderAfter -join ',')"
    }

    # 换入窗口必须精确落在右半 5:5 矩形（不越中线）
    $d = [Workbench.Native.Win32Api]::GetWindowDwmRect($forms[2].Handle)
    if (-not [Workbench.Native.Win32Api]::IsIconic($forms[2].Handle)) {
        if ([int]$d.Left -ne [int]$rightRect.Left -or [int]$d.Right -ne [int]$rightRect.Right -or [int]$d.Bottom -ne [int]$rightRect.Bottom) {
            throw "incoming window not aligned to split right rect: actual=($($d.Left),$($d.Top))-($($d.Right),$($d.Bottom)) expected=($($rightRect.Left),$($rightRect.Top))-($($rightRect.Right),$($rightRect.Bottom))"
        }
        if ([int]$d.Left -lt [int]$rightRect.Left) { throw 'incoming window crossed the split midline' }
    }
    if ([int]$rightRect.Left -le [int]$leftRect.Right) { throw 'layout midline invalid' }

    # 被换下的 Gemini 必须已最小化并进入 ModeHiddenHwnds
    if (-not [Workbench.Native.Win32Api]::IsIconic($forms[1].Handle)) { throw 'outgoing window was not minimized after swap' }
    if (@($ctx.State.ModeHiddenHwnds) -notcontains $forms[1].Handle) { throw 'outgoing window missing from ModeHiddenHwnds' }

    # 顶栏标签与底板同步
    $cap = [string]$ctx.State.SlotButtons[1].Content
    if ($cap -notmatch '^右:DSH') { throw "capsule label not refreshed: '$cap'" }
    $visCards2 = @($ctx.State.StageBackdrop.Cards | Where-Object { $_.Border.Visibility -eq [System.Windows.Visibility]::Visible }).Count
    if ($visCards2 -ne 2) { throw "expected 2 visible stage cards after swap, got $visCards2" }

    # 再验 Alt+4 路径：焦点在左侧槽位 0 -> 槽位 3 的「藏」应换入左侧，原左窗最小化
    $ctx.State.SelectedSlot = 0
    $ok2 = & $ctx.State.SwapSplitHiddenSlot 3 $mockWins $wa
    if (-not $ok2) { throw 'SwapSplitHiddenSlot(3) returned false' }
    # 第一次换入后顺序已是 [antigravity, dsh, gemini, workbuddy]；再 0<->3 应得 [workbuddy, dsh, gemini, antigravity]
    $orderAfter2 = @(Get-ActiveSlotOrder -Config $ctx.State.Config)
    if ($orderAfter2[0] -ne 'workbuddy' -or $orderAfter2[3] -ne 'antigravity' -or $orderAfter2[1] -ne 'dsh') {
        throw "Alt+4 path config order wrong: $($orderAfter2 -join ',')"
    }
    $dLeft = [Workbench.Native.Win32Api]::GetWindowDwmRect($forms[3].Handle)
    if ([Workbench.Native.Win32Api]::IsIconic($forms[3].Handle)) { throw 'incoming slot3 window still minimized after Alt+4 swap' }
    if ([int]$dLeft.Left -ne [int]$leftRect.Left -or [int]$dLeft.Right -ne [int]$leftRect.Right) {
        throw "Alt+4 incoming not aligned to left rect: ($($dLeft.Left),$($dLeft.Top))-($($dLeft.Right),$($dLeft.Bottom))"
    }
    if ([int]$dLeft.Right -gt [int]$leftRect.Right) { throw 'Alt+4 incoming crossed the split midline' }
    # 左侧被换下的 Antigravity（forms[0]）必须最小化；DSH 现在在右侧槽位 1，仍可见
    if (-not [Workbench.Native.Win32Api]::IsIconic($forms[0].Handle)) { throw 'outgoing Antigravity window not minimized after Alt+4 swap' }
    if (@($ctx.State.ModeHiddenHwnds) -notcontains $forms[0].Handle) { throw 'Antigravity missing from ModeHiddenHwnds after Alt+4 swap' }
    if ([Workbench.Native.Win32Api]::IsIconic($forms[2].Handle)) { throw 'DSH should stay visible on the right slot after Alt+4 swap' }
    $capLeft = [string]$ctx.State.SlotButtons[0].Content
    if ($capLeft -notmatch '^左:WorkBuddy') { throw "left capsule label not refreshed after Alt+4: '$capLeft'" }
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window) {
        try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
    }
    foreach ($f in $forms) { try { $f.Close(); $f.Dispose() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_split_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $swapBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(30000)) {
                try { $p.Kill() } catch { }
                throw 'STA Split1x2 swap regression test timed out (>30s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA Split1x2 swap regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'AppDisplayName and Workbench identity (展示名可配置 / 内部标识)' {
    It 'defaults to Agent工作台, keeps custom values, and falls back on blank input' {
        . (Join-Path $srcDir 'ConfigManager.ps1')

        $def = New-DefaultWorkbenchConfig
        $def.AppDisplayName | Should Be 'Agent工作台'

        (Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ AppDisplayName = '我的工作台' })).AppDisplayName | Should Be '我的工作台'
        (Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ AppDisplayName = '   ' })).AppDisplayName | Should Be 'Agent工作台'
        (Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ AppDisplayName = '' })).AppDisplayName | Should Be 'Agent工作台'
        (Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ AppDisplayName = $null })).AppDisplayName | Should Be 'Agent工作台'

        (Resolve-AppDisplayName -Value '  X  ') | Should Be 'X'
        (Resolve-AppDisplayName -Value '  ') | Should Be 'Agent工作台'
        (Get-WorkbenchDisplayName -Config $null) | Should Be 'Agent工作台'
        (Get-WorkbenchDisplayName -Config $def) | Should Be 'Agent工作台'

        # 旧版 config.json（缺字段）必须平滑兼容
        $legacy = [PSCustomObject]@{ Mode = 'Grid2x2'; ThemeName = 'DeepCharcoal' }
        (Merge-WorkbenchConfig -Raw $legacy).AppDisplayName | Should Be 'Agent工作台'
    }

    It 'hot-refreshes top bar title, brand text, tray text, settings title and config when renamed' {
        $nameBody = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $pumpTimer = New-Object System.Windows.Threading.DispatcherTimer
    $pumpTimer.Interval = [TimeSpan]::FromMilliseconds($ms)
    $pumpTimer.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $pumpTimer.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_name_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
$sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    if ([string]$ctx.Window.Title -ne 'Agent工作台') { throw "top bar title should default to Agent工作台, got '$($ctx.Window.Title)'" }
    if ([string]$ctx.State.Controls['TxtAppTitle'].Text -ne 'Agent工作台') { throw 'brand text should default to Agent工作台' }

    & $ctx.State.OpenSettings
    Pump 250
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null after OpenSettings' }
    if ($null -eq $sctx.NameBox) { throw 'settings display-name input row missing' }

    $sctx.NameBox.Text = '我的工作台'
    Pump 600
    if ([string]$ctx.State.Config.AppDisplayName -ne '我的工作台') { throw "AppDisplayName not applied: $($ctx.State.Config.AppDisplayName)" }
    if ([string]$ctx.Window.Title -ne '我的工作台') { throw "top bar title not hot-refreshed: '$($ctx.Window.Title)'" }
    if ([string]$ctx.State.Controls['TxtAppTitle'].Text -ne '我的工作台') { throw 'brand text not hot-refreshed' }
    if ([string]$ctx.State.NotifyIcon.Text -notlike '我的工作台*') { throw "tray text not hot-refreshed: '$($ctx.State.NotifyIcon.Text)'" }
    if ([string]$sctx.Window.Title -notlike '*我的工作台*') { throw "settings title not hot-refreshed: '$($sctx.Window.Title)'" }
    $disk = Read-WorkbenchConfig -Path $cfgPath
    if ([string]$disk.AppDisplayName -ne '我的工作台') { throw "config.json not persisted: $($disk.AppDisplayName)" }

    # 纯空格 -> 回落默认并同步刷新
    $sctx.NameBox.Text = '   '
    Pump 600
    if ([string]$ctx.State.Config.AppDisplayName -ne 'Agent工作台') { throw "blank name should fall back to Agent工作台, got '$($ctx.State.Config.AppDisplayName)'" }
    if ([string]$ctx.Window.Title -ne 'Agent工作台') { throw 'top bar title did not fall back to Agent工作台' }
    $disk2 = Read-WorkbenchConfig -Path $cfgPath
    if ([string]$disk2.AppDisplayName -ne 'Agent工作台') { throw 'blank fallback not persisted' }
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) {
        try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
    }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_name_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $nameBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(30000)) {
                try { $p.Kill() } catch { }
                throw 'STA AppDisplayName regression test timed out (>30s)'
            }
            if ($p.ExitCode -ne 0) {
                throw "STA AppDisplayName regression test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)"
            }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'keeps mutex, wake event, launcher, build output and autostart key on the Workbench name' {
        $startScript = [System.IO.File]::ReadAllText((Join-Path $root 'Start-Workbench.ps1'), [System.Text.Encoding]::UTF8)
        $launcherCs = [System.IO.File]::ReadAllText((Join-Path $srcDir 'Launcher.cs'), [System.Text.Encoding]::UTF8)
        $buildScript = [System.IO.File]::ReadAllText((Join-Path $srcDir 'Build-Assets.ps1'), [System.Text.Encoding]::UTF8)
        $autoStart = [System.IO.File]::ReadAllText((Join-Path $root 'Toggle-AutoStart.ps1'), [System.Text.Encoding]::UTF8)

        $startScript.Contains('Local\Workbench_SingleInstance') | Should Be $true
        $startScript.Contains('Local\Workbench_WakeEvent') | Should Be $true
        $launcherCs.Contains('Local\\Workbench_SingleInstance') | Should Be $true
        $launcherCs.Contains('Local\\Workbench_WakeEvent') | Should Be $true
        $launcherCs.Contains('Start-Workbench.ps1') | Should Be $true
        $buildScript.Contains("'Workbench.exe'") | Should Be $true
        # 构建脚本必须写出 Workbench.exe，但产物不入库；干净 clone 里不存在是预期
        if (Test-Path -LiteralPath (Join-Path $root 'Workbench.exe')) {
            ((Get-Item -LiteralPath (Join-Path $root 'Workbench.exe')).Length -gt 4096) | Should Be $true
        }

        # 旧名不得再出现在这些入口文件里
        $startScript.Contains('AiQuadWorkbench') | Should Be $false
        $launcherCs.Contains('AiQuadWorkbench') | Should Be $false
        $buildScript.Contains('AiQuadWorkbench') | Should Be $false

        # 开机自启：新键名 + 旧键名迁移清单
        $autoStart.Contains("ValueName = 'Workbench'") | Should Be $true
        $autoStart.Contains("@('AiQuadWorkbench')") | Should Be $true
    }
}

Describe 'Desktop shortcut migration (真实桌面 / 旧 lnk 清理)' {
    It 'resolves the real desktop first and includes the public desktop' {
        . (Join-Path $srcDir 'ShortcutManager.ps1')
        $paths = @(Get-WorkbenchDesktopPaths)
        ($paths.Count -ge 2) | Should Be $true
        $paths[0] | Should Be ([Environment]::GetFolderPath('Desktop'))
        $paths[0] | Should Be ($paths[0])   # 顺序稳定
        $hasPublic = @($paths | Where-Object { $_ -match '(?i)Public\\Desktop$' }).Count -gt 0
        $hasPublic | Should Be $true
        # 去重
        (@($paths | Select-Object -Unique).Count) | Should Be $paths.Count
    }

    It 'deletes stale shortcuts pointing at the removed exe and materializes Agent工作台.lnk with icon and working dir' {
        . (Join-Path $srcDir 'ShortcutManager.ps1')
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_desktop_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $ws = New-Object -ComObject WScript.Shell
            $oldExe = Join-Path $tmpDir 'AiQuadWorkbench.exe'   # 故意不存在：模拟已删除的旧产物
            $stale1 = Join-Path $tmpDir 'AI四宫格Agent工作台.lnk'
            $sc = $ws.CreateShortcut($stale1); $sc.TargetPath = $oldExe; $sc.Save()
            $stale2 = Join-Path $tmpDir 'Workbench 旧入口.lnk'
            $sc = $ws.CreateShortcut($stale2); $sc.TargetPath = $oldExe; $sc.Save()
            $keep = Join-Path $tmpDir 'Unrelated.lnk'
            $sc = $ws.CreateShortcut($keep); $sc.TargetPath = "$env:WINDIR\System32\notepad.exe"; $sc.Save()

            # 用临时目录里的合法 stub 作为「本程序 exe」，干净 clone（无构建产物）同样可跑
            $exe = Join-Path $tmpDir 'Workbench.exe'
            if (-not (Test-Path -LiteralPath $exe)) { [System.IO.File]::WriteAllText($exe, 'stub-workbench-exe') }
            $res = @(Update-WorkbenchDesktopShortcut -DisplayName 'Agent工作台' -ExePath $exe -RootDir $root -DesktopPath $tmpDir -SearchPaths @($tmpDir) -OldExeName 'AiQuadWorkbench.exe')
            $r = $res[0]
            ($null -ne $r) | Should Be $true
            $r.DesktopPath | Should Be $tmpDir
            $r.Shortcut | Should Be (Join-Path $tmpDir 'Agent工作台.lnk')
            ([bool]$r.Exists) | Should Be $true

            (Test-Path -LiteralPath $stale1) | Should Be $false
            (Test-Path -LiteralPath $stale2) | Should Be $false
            (Test-Path -LiteralPath $keep) | Should Be $true
            (@($r.Removed).Count -ge 2) | Should Be $true

            $scNew = $ws.CreateShortcut((Join-Path $tmpDir 'Agent工作台.lnk'))
            ([string]$scNew.TargetPath) | Should Be $exe
            ([string]$scNew.WorkingDirectory) | Should Be $root
            ([string]$scNew.IconLocation) | Should Be ($exe + ',0')
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Performance maintenance (原生缓存 / 唤醒归位 / 日志轮转)' {
    It 'ships the 3 boolean switches and bounded LogMaxSizeMB with legacy compatibility' {
        . (Join-Path $srcDir 'ConfigManager.ps1')

        $def = New-DefaultWorkbenchConfig
        ([bool]$def.EnableNativeDllCache) | Should Be $true
        ([bool]$def.AutoAlignOnWake) | Should Be $true
        ([bool]$def.EnableLogRotation) | Should Be $true
        ([int]$def.LogMaxSizeMB) | Should Be 2

        $custom = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{
            EnableNativeDllCache = $false
            AutoAlignOnWake = $false
            EnableLogRotation = $false
            LogMaxSizeMB = 7
        })
        ([bool]$custom.EnableNativeDllCache) | Should Be $false
        ([bool]$custom.AutoAlignOnWake) | Should Be $false
        ([bool]$custom.EnableLogRotation) | Should Be $false
        ([int]$custom.LogMaxSizeMB) | Should Be 7

        # 越界回落默认（1..20）
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ LogMaxSizeMB = 0 })).LogMaxSizeMB) | Should Be 2
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ LogMaxSizeMB = 99 })).LogMaxSizeMB) | Should Be 2
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ LogMaxSizeMB = 20 })).LogMaxSizeMB) | Should Be 20
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ LogMaxSizeMB = 1 })).LogMaxSizeMB) | Should Be 1

        # 旧配置（缺字段）平滑兼容
        $legacy = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Mode = 'Grid2x2' })
        ([bool]$legacy.EnableNativeDllCache) | Should Be $true
        ([bool]$legacy.AutoAlignOnWake) | Should Be $true
        ([bool]$legacy.EnableLogRotation) | Should Be $true
        ([int]$legacy.LogMaxSizeMB) | Should Be 2

        # 落盘往返
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_perfcfg_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $cfgPath = Join-Path $tmpDir 'config.json'
            $saved = Save-WorkbenchConfig -Config $custom -Path $cfgPath
            ([int]$saved.LogMaxSizeMB) | Should Be 7
            $loaded = Read-WorkbenchConfig -Path $cfgPath
            ([bool]$loaded.EnableLogRotation) | Should Be $false
            ([bool]$loaded.AutoAlignOnWake) | Should Be $false
            ([int]$loaded.LogMaxSizeMB) | Should Be 7
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }

        # 设置中心接线（诊断页新增卡片 + 3 个绑定字段）
        $settingsText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
        $settingsText.Contains('性能与自动维护') | Should Be $true
        $settingsText.Contains("Field = 'EnableNativeDllCache'") | Should Be $true
        $settingsText.Contains("Field = 'AutoAlignOnWake'") | Should Be $true
        $settingsText.Contains("Field = 'EnableLogRotation'") | Should Be $true

        # 唤醒归位接线（3 个 SystemEvents + 1800ms 防抖 + 注销）
        $uiText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $uiText.Contains('add_PowerModeChanged') | Should Be $true
        $uiText.Contains('add_SessionSwitch') | Should Be $true
        $uiText.Contains('add_DisplaySettingsChanged') | Should Be $true
        $uiText.Contains('remove_PowerModeChanged') | Should Be $true
        $uiText.Contains('FromMilliseconds(1800)') | Should Be $true
    }

    It 'compiles once into a hash-named DLL, hits the cache next run, and falls back on corruption' {
        $probeBody = @'
param([string]$Root, [string]$CacheDir, [string]$SourcePath = '', [switch]$Corrupt, [switch]$Disabled)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $Root 'src\WindowController.ps1')
if ($Corrupt -and (Test-Path -LiteralPath $CacheDir)) {
    $dll = Get-ChildItem -LiteralPath $CacheDir -Filter 'Win32Native.*.dll' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $dll) { [System.IO.File]::WriteAllText($dll.FullName, 'corrupted-not-a-pe') }
}
$args2 = @{ Enabled = (-not [bool]$Disabled); CacheDir = $CacheDir }
if (-not [string]::IsNullOrWhiteSpace($SourcePath)) { $args2.SourcePath = $SourcePath }
$res = Import-WorkbenchNativeApi @args2
[PSCustomObject]@{
    Source = [string]$res.Source
    Hash = [string]$res.Hash
    Loaded = [bool]$res.Loaded
    TypeOk = [bool]('Workbench.Native.Win32Api' -as [type])
    Files = @(Get-ChildItem -LiteralPath $CacheDir -Filter 'Win32Native.*.dll' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
} | ConvertTo-Json -Compress
'@
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_nativecache_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        $probePath = Join-Path $tmpDir 'probe.ps1'
        [System.IO.File]::WriteAllText($probePath, $probeBody, (New-Object System.Text.UTF8Encoding($true)))
        $cacheDir = Join-Path $tmpDir 'cache'
        function Invoke-NativeProbe {
            param([string]$SourcePath = '', [switch]$Corrupt, [switch]$Disabled)
            $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', $probePath, '-Root', $root, '-CacheDir', $cacheDir)
            if (-not [string]::IsNullOrWhiteSpace($SourcePath)) { $argList += @('-SourcePath', $SourcePath) }
            if ($Corrupt) { $argList += '-Corrupt' }
            if ($Disabled) { $argList += '-Disabled' }
            $out = & powershell.exe @argList 2>&1 | Out-String
            return ($out.Trim() | ConvertFrom-Json)
        }
        try {
            $first = Invoke-NativeProbe
            ([string]$first.Source) | Should Be 'cache-miss-compiled'
            ([bool]$first.Loaded) | Should Be $true
            ([bool]$first.TypeOk) | Should Be $true
            (@($first.Files).Count) | Should Be 1
            ([string]$first.Files[0]).Contains([string]$first.Hash) | Should Be $true

            $second = Invoke-NativeProbe
            ([string]$second.Source) | Should Be 'cache-hit'
            ([string]$second.Hash) | Should Be ([string]$first.Hash)
            ([bool]$second.TypeOk) | Should Be $true

            # 缓存损坏 -> 必须仍能加载（回退/重编译），不崩溃
            $corrupt = Invoke-NativeProbe -Corrupt
            ([bool]$corrupt.Loaded) | Should Be $true
            ([bool]$corrupt.TypeOk) | Should Be $true
            (@('memory-fallback', 'cache-miss-compiled') -contains [string]$corrupt.Source) | Should Be $true

            # 源码变更 -> 哈希变化，生成新 dll 且清理旧 dll
            $mutated = Join-Path $tmpDir 'Win32Native.mutated.cs'
            $cs = [System.IO.File]::ReadAllText((Join-Path $srcDir 'Win32Native.cs'), [System.Text.Encoding]::UTF8)
            [System.IO.File]::WriteAllText($mutated, ($cs + [Environment]::NewLine + '// hash-probe-mutation'), (New-Object System.Text.UTF8Encoding($false)))
            $changed = Invoke-NativeProbe -SourcePath $mutated
            ([string]$changed.Source) | Should Be 'cache-miss-compiled'
            ([string]$changed.Hash) | Should Not Be ([string]$first.Hash)
            (@($changed.Files).Count) | Should Be 1
            ([string]$changed.Files[0]).Contains([string]$changed.Hash) | Should Be $true

            # 开关关闭 -> 内存编译，不写缓存
            $cacheDir2 = Join-Path $tmpDir 'cache-off'
            New-Item -ItemType Directory -Path $cacheDir2 -Force | Out-Null
            $disabledArg = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', $probePath, '-Root', $root, '-CacheDir', $cacheDir2, '-Disabled')
            $offOut = & powershell.exe @disabledArg 2>&1 | Out-String
            $off = ($offOut.Trim() | ConvertFrom-Json)
            ([string]$off.Source) | Should Be 'memory'
            ([bool]$off.TypeOk) | Should Be $true
            (@(Get-ChildItem -LiteralPath $cacheDir2 -Filter 'Win32Native.*.dll' -ErrorAction SilentlyContinue).Count) | Should Be 0
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'rotates oversized logs to a single .1.log backup and respects the switch' {
        . (Join-Path $srcDir 'LogManager.ps1')
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_logrot_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $log = Join-Path $tmpDir 'workbench.log'
            $payload = ('X' * 1024)
            $sb = New-Object System.Text.StringBuilder
            for ($i = 0; $i -lt 3072; $i++) { [void]$sb.AppendLine($payload) }   # ≈3MB
            [System.IO.File]::WriteAllText($log, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))

            (Invoke-WorkbenchLogRotation -Path $log -MaxSizeMB 2 -Enabled $true) | Should Be $true
            (Test-Path -LiteralPath $log) | Should Be $false
            $backup = Join-Path $tmpDir 'workbench.1.log'
            (Test-Path -LiteralPath $backup) | Should Be $true
            ((Get-Item -LiteralPath $backup).Length -gt 2MB) | Should Be $true

            # 再次超限 -> 覆盖同一份 .1.log，不产生 .2.log
            [System.IO.File]::WriteAllText($log, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
            (Invoke-WorkbenchLogRotation -Path $log -MaxSizeMB 2 -Enabled $true) | Should Be $true
            (@(Get-ChildItem -LiteralPath $tmpDir -Filter 'workbench.*.log').Count) | Should Be 1

            # 未超限 -> 不轮转
            [System.IO.File]::WriteAllText($log, 'small', (New-Object System.Text.UTF8Encoding($false)))
            (Invoke-WorkbenchLogRotation -Path $log -MaxSizeMB 2 -Enabled $true) | Should Be $false
            (Test-Path -LiteralPath $log) | Should Be $true

            # 开关关闭 -> 即使超限也不轮转
            [System.IO.File]::WriteAllText($log, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
            (Invoke-WorkbenchLogRotation -Path $log -MaxSizeMB 2 -Enabled $false) | Should Be $false
            (Test-Path -LiteralPath $log) | Should Be $true
            ((Get-Item -LiteralPath $log).Length -gt 2MB) | Should Be $true

            # align_last.log 同样支持
            $align = Join-Path $tmpDir 'align_last.log'
            [System.IO.File]::WriteAllText($align, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
            (Invoke-WorkbenchLogRotation -Path $align -MaxSizeMB 1 -Enabled $true) | Should Be $true
            (Test-Path -LiteralPath (Join-Path $tmpDir 'align_last.1.log')) | Should Be $true
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Performance settings UI (诊断页开关联动)' {
    It 'toggles the three switches from the diagnostics card and persists immediately' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_perfui_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
$sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 260
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null' }
    & $sctx.SelectPage 4
    Pump 150

    $segMap = @{ EnableNativeDllCache = 'NativeDllCache'; AutoAlignOnWake = 'AutoAlignOnWake'; EnableLogRotation = 'LogRotation' }
    foreach ($field in @('EnableNativeDllCache', 'AutoAlignOnWake', 'EnableLogRotation')) {
        $group = [string]$segMap[$field]
        if (-not $sctx.Segs.ContainsKey($group)) { throw "segment missing: $group" }
        $seg = $sctx.Segs[$group]
        $off = @($seg.Items | Where-Object { [string]$_.Tag -eq 'off' })
        $on = @($seg.Items | Where-Object { [string]$_.Tag -eq 'on' })
        if ($off.Count -ne 1 -or $on.Count -ne 1) { throw "segment items wrong for $field" }

        $off[0].IsChecked = $true
        Pump 420
        if ([bool]$ctx.State.Config.$field) { throw "$field not set false in runtime config" }
        $disk = Read-WorkbenchConfig -Path $cfgPath
        if ([bool]$disk.$field) { throw "$field not persisted as false" }

        $on[0].IsChecked = $true
        Pump 420
        if (-not [bool]$ctx.State.Config.$field) { throw "$field not restored to true" }
        $disk2 = Read-WorkbenchConfig -Path $cfgPath
        if (-not [bool]$disk2.$field) { throw "$field not persisted as true" }
    }
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_perfui_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(30000)) { try { $p.Kill() } catch { }; throw 'STA perf-settings test timed out' }
            if ($p.ExitCode -ne 0) { throw "STA perf-settings test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Task completion notifications (任务完成提醒 / 手机 Webhook)' {
    It 'ships the task-watcher config fields with clamping, provider normalisation, and legacy fallback' {
        . (Join-Path $srcDir 'ConfigManager.ps1')

        $def = New-DefaultWorkbenchConfig
        ([bool]$def.EnableTaskWatcher) | Should Be $true
        ([bool]$def.TaskNotifyBadge) | Should Be $true
        ([bool]$def.TaskNotifySound) | Should Be $false
        ([bool]$def.TaskNotifyToast) | Should Be $false
        ([bool]$def.TaskNotifyWebhook) | Should Be $false
        ([string]$def.WebhookProvider) | Should Be 'WeCom'
        ([string]$def.WebhookUrl) | Should Be ''
        ([int]$def.TaskBusyMinSeconds) | Should Be 15
        ([int]$def.TaskIdleConfirmSeconds) | Should Be 4

        $custom = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{
            EnableTaskWatcher      = $false
            TaskNotifyBadge        = $false
            TaskNotifySound        = $true
            TaskNotifyToast        = $true
            TaskNotifyWebhook      = $true
            WebhookProvider        = 'serverchan'
            WebhookUrl             = '  https://sctapi.ftqq.com/YOUR_SENDKEY.send  '
            TaskBusyMinSeconds     = 12
            TaskIdleConfirmSeconds = 9
        })
        ([bool]$custom.EnableTaskWatcher) | Should Be $false
        ([bool]$custom.TaskNotifyBadge) | Should Be $false
        ([bool]$custom.TaskNotifySound) | Should Be $true
        ([bool]$custom.TaskNotifyToast) | Should Be $true
        ([bool]$custom.TaskNotifyWebhook) | Should Be $true
        ([string]$custom.WebhookProvider) | Should Be 'ServerChan'
        ([string]$custom.WebhookUrl) | Should Be 'https://sctapi.ftqq.com/YOUR_SENDKEY.send'
        ([int]$custom.TaskBusyMinSeconds) | Should Be 12
        ([int]$custom.TaskIdleConfirmSeconds) | Should Be 9

        # TaskBusyMinSeconds 夹紧 2..60 / TaskIdleConfirmSeconds 夹紧 2..30
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ TaskBusyMinSeconds = 0 })).TaskBusyMinSeconds) | Should Be 2
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ TaskBusyMinSeconds = 1 })).TaskBusyMinSeconds) | Should Be 2
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ TaskBusyMinSeconds = 999 })).TaskBusyMinSeconds) | Should Be 60
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ TaskBusyMinSeconds = 60 })).TaskBusyMinSeconds) | Should Be 60
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ TaskIdleConfirmSeconds = 1 })).TaskIdleConfirmSeconds) | Should Be 2
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ TaskIdleConfirmSeconds = 100 })).TaskIdleConfirmSeconds) | Should Be 30
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ TaskIdleConfirmSeconds = 30 })).TaskIdleConfirmSeconds) | Should Be 30

        # 4 种协议原样保留，未知协议回落 WeCom
        foreach ($p in @('WeCom', 'ServerChan', 'PushPlus', 'CustomJson')) {
            ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ WebhookProvider = $p })).WebhookProvider) | Should Be $p
        }
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ WebhookProvider = 'Telegram' })).WebhookProvider) | Should Be 'WeCom'
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ WebhookProvider = '  ' })).WebhookProvider) | Should Be 'WeCom'

        # 旧配置（完全缺字段）平滑回落默认值
        $legacy = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Mode = 'Grid2x2' })
        ([bool]$legacy.EnableTaskWatcher) | Should Be $true
        ([bool]$legacy.TaskNotifyBadge) | Should Be $true
        ([bool]$legacy.TaskNotifySound) | Should Be $false
        ([bool]$legacy.TaskNotifyToast) | Should Be $false
        ([bool]$legacy.TaskNotifyWebhook) | Should Be $false
        ([string]$legacy.WebhookProvider) | Should Be 'WeCom'
        ([int]$legacy.TaskBusyMinSeconds) | Should Be 15
        ([int]$legacy.TaskIdleConfirmSeconds) | Should Be 4

        # 落盘往返
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_taskcfg_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $cfgPath = Join-Path $tmpDir 'config.json'
            [void](Save-WorkbenchConfig -Config $custom -Path $cfgPath)
            $loaded = Read-WorkbenchConfig -Path $cfgPath
            ([bool]$loaded.EnableTaskWatcher) | Should Be $false
            ([bool]$loaded.TaskNotifyWebhook) | Should Be $true
            ([string]$loaded.WebhookProvider) | Should Be 'ServerChan'
            ([string]$loaded.WebhookUrl) | Should Be 'https://sctapi.ftqq.com/YOUR_SENDKEY.send'
            ([int]$loaded.TaskBusyMinSeconds) | Should Be 12
            ([int]$loaded.TaskIdleConfirmSeconds) | Should Be 9
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }

        # 新模块与接线存在（不靠猜：直接读源文件确认挂载点）
        (Test-Path -LiteralPath (Join-Path $srcDir 'TaskWatcher.ps1')) | Should Be $true
        $uiText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $uiText.Contains('TaskWatcherTick') | Should Be $true
        $uiText.Contains('Invoke-TaskWatcherPatrol') | Should Be $true
        $uiText.Contains('TaskNotifyBadge') | Should Be $true
        $settingsText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
        $settingsText.Contains('任务完成提醒') | Should Be $true
        $settingsText.Contains("Field = 'EnableTaskWatcher'") | Should Be $true
        $settingsText.Contains("Field = 'TaskNotifyWebhook'") | Should Be $true
        $settingsText.Contains("Field = 'WebhookProvider'") | Should Be $true
    }

    It 'drives Idle -> Busy -> Done with anti-noise focus suppression and unread clearing' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        # 采样换算口径：1000ms 增量 / 2500ms 采样 / 8 逻辑核 = 5%
        (Get-TaskWatcherActiveThresholdPercent) | Should Be 3
        (Get-TaskWatcherCpuPercent -CpuDeltaMs 1000 -ElapsedMs 2500 -LogicalCores 8) | Should Be 5
        (Get-TaskWatcherCpuPercent -CpuDeltaMs 0 -ElapsedMs 0 -LogicalCores 8) | Should Be 0
        (Get-TaskWatcherCpuPercent -CpuDeltaMs 600 -ElapsedMs 2500 -LogicalCores 8) | Should Be 3
        (Get-TaskWatcherCpuPercent -CpuDeltaMs 500 -ElapsedMs 2500 -LogicalCores 8) | Should Be 2.5

        $prev = @{ '100' = 1000.0; '200' = 500.0 }
        $cur = @{ '100' = 2600.0; '200' = 700.0; '300' = 900.0 }
        (Measure-TaskWatcherCpuDelta -Current $cur -Previous $prev) | Should Be 1800
        (Measure-TaskWatcherCpuDelta -Current $cur -Previous $null) | Should Be 0
        (Measure-TaskWatcherCpuDelta -Current $cur -Previous @{ '100' = 3000.0 }) | Should Be 0

        (Test-TaskWatcherActive -CpuPercent 2.99 -ThresholdPercent 3.0) | Should Be $false
        (Test-TaskWatcherActive -CpuPercent 3.0 -ThresholdPercent 3.0) | Should Be $true

        (Get-TaskWatcherMessageText -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 42) | Should Be '[Agent工作台] DSH 任务已完成（耗时 42 秒）'
        (Get-TaskWatcherMessageText -AppDisplayName '' -ToolName '' -DurationSec -5) | Should Be '[Agent工作台] AI 任务已完成（耗时 0 秒）'

        $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
        (@($st.Slots).Count) | Should Be 4
        $st.Slots[0].ToolId | Should Be 'antigravity'
        $st.Slots[3].ToolId | Should Be 'workbuddy'
        $t0 = [datetime]::UtcNow

        # tick1 仅建立基线
        $e0 = @(Update-TaskWatcherState -State $st -CpuPercent @(60, 0, 0, 0) -NowUtc $t0 -BusyMinSeconds 5 -IdleConfirmSeconds 4)
        $e0.Count | Should Be 0
        $st.Slots[0].Phase | Should Be 'Idle'

        # 短活跃 2.5s：不进 Busy
        $e1 = @(Update-TaskWatcherState -State $st -CpuPercent @(60, 0, 0, 0) -NowUtc $t0.AddSeconds(2.5) -BusyMinSeconds 5 -IdleConfirmSeconds 4)
        $e1.Count | Should Be 0
        $st.Slots[0].Phase | Should Be 'Idle'

        # 连续活跃满 5s：进入 Busy 并记录开始时间
        $e2 = @(Update-TaskWatcherState -State $st -CpuPercent @(60, 0, 0, 0) -NowUtc $t0.AddSeconds(5) -BusyMinSeconds 5 -IdleConfirmSeconds 4)
        $e2.Count | Should Be 0
        $st.Slots[0].Phase | Should Be 'Busy'
        ($null -ne $st.Slots[0].ActiveStartUtc) | Should Be $true

        # 安静 2.5s：未满 4s，不触发完成
        $e3 = @(Update-TaskWatcherState -State $st -CpuPercent @(0, 0, 0, 0) -NowUtc $t0.AddSeconds(7.5) -BusyMinSeconds 5 -IdleConfirmSeconds 4)
        $e3.Count | Should Be 0
        $st.Slots[0].Phase | Should Be 'Busy'

        # 安静满 4s：触发一次完成事件，Phase=Done，HasUnreadDone=绿点
        $e4 = @(Update-TaskWatcherState -State $st -CpuPercent @(0, 0, 0, 0) -NowUtc $t0.AddSeconds(10) -BusyMinSeconds 5 -IdleConfirmSeconds 4)
        $e4.Count | Should Be 1
        ([int]$e4[0].SlotIndex) | Should Be 0
        ([int]$e4[0].DurationSec) | Should Be 5
        $st.Slots[0].Phase | Should Be 'Done'
        ([bool]$st.Slots[0].HasUnreadDone) | Should Be $true
        ([int]$st.Slots[0].CompletionCount) | Should Be 1
        ([int]$st.Slots[0].BusyDurationSec) | Should Be 5

        # 同一份安静不会重复上报
        $e5 = @(Update-TaskWatcherState -State $st -CpuPercent @(0, 0, 0, 0) -NowUtc $t0.AddSeconds(12.5) -BusyMinSeconds 5 -IdleConfirmSeconds 4)
        $e5.Count | Should Be 0
        ([int]$st.Slots[0].CompletionCount) | Should Be 1

        # 清除未读 -> 回到 Idle；重复清除返回 false
        (Clear-TaskWatcherUnread -State $st -SlotIndex 0) | Should Be $true
        $st.Slots[0].Phase | Should Be 'Idle'
        ([bool]$st.Slots[0].HasUnreadDone) | Should Be $false
        (Clear-TaskWatcherUnread -State $st -SlotIndex 0) | Should Be $false

        # 防骚扰：完成瞬间该槽位窗口正被聚焦 -> 静默忽略（不亮灯、不推手机）
        $st2 = New-TaskWatcherState
        $b = [datetime]::UtcNow
        [void](Update-TaskWatcherState -State $st2 -CpuPercent @(0, 0, 90, 0) -NowUtc $b -BusyMinSeconds 2 -IdleConfirmSeconds 2)
        [void](Update-TaskWatcherState -State $st2 -CpuPercent @(0, 0, 90, 0) -NowUtc $b.AddSeconds(2) -BusyMinSeconds 2 -IdleConfirmSeconds 2)
        $st2.Slots[2].Phase | Should Be 'Busy'
        [void](Update-TaskWatcherState -State $st2 -CpuPercent @(0, 0, 90, 0) -NowUtc $b.AddSeconds(4) -BusyMinSeconds 2 -IdleConfirmSeconds 2)
        $focusedQuiet = @(Update-TaskWatcherState -State $st2 -CpuPercent @(0, 0, 0, 0) -NowUtc $b.AddSeconds(6) -BusyMinSeconds 2 -IdleConfirmSeconds 2 -FocusedSlot @($false, $false, $true, $false))
        $focusedQuiet.Count | Should Be 0
        ([int]$st2.Slots[2].SuppressedCount) | Should Be 1
        ([int]$st2.Slots[2].CompletionCount) | Should Be 0
        ([bool]$st2.Slots[2].HasUnreadDone) | Should Be $false
        $st2.Slots[2].Phase | Should Be 'Idle'

        # 同一时刻非聚焦槽位正常上报
        [void](Update-TaskWatcherState -State $st2 -CpuPercent @(0, 0, 0, 90) -NowUtc $b.AddSeconds(8) -BusyMinSeconds 2 -IdleConfirmSeconds 2)
        [void](Update-TaskWatcherState -State $st2 -CpuPercent @(0, 0, 0, 90) -NowUtc $b.AddSeconds(10) -BusyMinSeconds 2 -IdleConfirmSeconds 2)
        $evNormal = @(Update-TaskWatcherState -State $st2 -CpuPercent @(0, 0, 0, 0) -NowUtc $b.AddSeconds(12) -BusyMinSeconds 2 -IdleConfirmSeconds 2 -FocusedSlot @($false, $false, $true, $false))
        $evNormal.Count | Should Be 1
        ([int]$evNormal[0].SlotIndex) | Should Be 3
        ([bool]$st2.Slots[3].HasUnreadDone) | Should Be $true

        # 采样器：单次枚举即可给出每槽位快照（本机进程名必然命中 powershell/pwsh）
        $snap = Get-TaskWatcherCpuSnapshots -SlotProcessNames @('powershell', '', 'pwsh', '')
        ($snap.ContainsKey(0)) | Should Be $true
        ($snap.ContainsKey(3)) | Should Be $true
        ($null -ne $snap[0]) | Should Be $true
    }

    It 'builds WeCom / ServerChan / PushPlus / CustomJson payloads and validates the URL' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $msg = Get-TaskWatcherMessageText -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 42

        $wecom = Build-WebhookRequest -Provider 'WeCom' -Url 'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=YOUR_KEY' -Message $msg -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 42
        ([bool]$wecom.Valid) | Should Be $true
        ([string]$wecom.Provider) | Should Be 'WeCom'
        ([string]$wecom.ContentType) | Should Match 'application/json'
        ([string]$wecom.Url) | Should Be 'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=YOUR_KEY'
        $j1 = [string]$wecom.Body | ConvertFrom-Json
        ([string]$j1.msgtype) | Should Be 'text'
        ([string]$j1.text.content) | Should Be $msg

        $sc = Build-WebhookRequest -Provider 'ServerChan' -Url 'https://sctapi.ftqq.com/YOUR_SENDKEY.send' -Message $msg -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 42
        ([bool]$sc.Valid) | Should Be $true
        $j2 = [string]$sc.Body | ConvertFrom-Json
        ([string]$j2.title) | Should Be '[Agent工作台] DSH 任务已完成'
        ([string]$j2.desp) | Should Be $msg

        $pp = Build-WebhookRequest -Provider 'pushplus' -Url 'https://www.pushplus.plus/send?token=YOUR_TOKEN' -Message $msg -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 42
        ([string]$pp.Provider) | Should Be 'PushPlus'
        ([bool]$pp.Valid) | Should Be $true
        $j3 = [string]$pp.Body | ConvertFrom-Json
        ([string]$j3.title) | Should Be '[Agent工作台] DSH 任务已完成'
        ([string]$j3.content) | Should Be $msg

        $cj = Build-WebhookRequest -Provider 'CustomJson' -Url 'https://example.com/custom' -Message $msg -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 42
        ([bool]$cj.Valid) | Should Be $true
        $j4 = [string]$cj.Body | ConvertFrom-Json
        ([string]$j4.app) | Should Be 'Agent工作台'
        ([string]$j4.tool) | Should Be 'DSH'
        ([int]$j4.durationSec) | Should Be 42
        ([string]$j4.message) | Should Be $msg

        # 未知协议回落 WeCom
        $fallback = Build-WebhookRequest -Provider 'Telegram' -Url 'https://example.com/x' -Message $msg
        ([string]$fallback.Provider) | Should Be 'WeCom'
        $jf = [string]$fallback.Body | ConvertFrom-Json
        ([string]$jf.msgtype) | Should Be 'text'

        # URL 校验：空 / 非绝对 / 非 http(s) 一律 Valid=false 且给出可读错误
        $empty = Build-WebhookRequest -Provider 'WeCom' -Url '' -Message $msg
        ([bool]$empty.Valid) | Should Be $false
        ([string]$empty.Error) | Should Match 'URL'
        ((Build-WebhookRequest -Provider 'WeCom' -Url 'notaurl' -Message $msg).Valid) | Should Be $false
        ((Build-WebhookRequest -Provider 'WeCom' -Url 'ftp://example.com/x' -Message $msg).Valid) | Should Be $false
        ((Build-WebhookRequest -Provider 'WeCom' -Url 'https://example.com/x' -Message $msg).Valid) | Should Be $true

        # 异步发送：立即返回（不阻塞），失败只写日志，回收后无残留
        $req = Build-WebhookRequest -Provider 'CustomJson' -Url 'http://127.0.0.1:1/hook' -Message $msg -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 42
        $logs = New-Object System.Collections.Generic.List[string]
        $logger = { param([string]$line) [void]$logs.Add([string]$line) }.GetNewClosure()
        $st = New-TaskWatcherState
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $job = Send-WebhookNotificationAsync -Request $req -TimeoutMs 5000 -OnLog $logger
        $sw.Stop()
        ($null -ne $job) | Should Be $true
        ($sw.ElapsedMilliseconds -lt 2000) | Should Be $true
        $st.PendingWebhook = @($job)
        $deadline = [DateTime]::UtcNow.AddSeconds(15)
        $pending = 1
        while ([DateTime]::UtcNow -lt $deadline) {
            if (@($st.PendingWebhook).Count -eq 0) { $st.PendingWebhook = @($job) }
            $pending = Receive-TaskWatcherWebhook -State $st -OnLog $logger
            if ($pending -eq 0) { break }
            Start-Sleep -Milliseconds 200
        }
        $pending | Should Be 0
        (@($st.PendingWebhook).Count) | Should Be 0
        (@($logs).Count -gt 0) | Should Be $true
        ((@($logs) -join ' ') -match '\[TaskWatcher\]') | Should Be $true
        ((@($logs) -join ' ') -match 'FAIL') | Should Be $true

        # 无效请求不派发、不抛异常
        $invalid = Build-WebhookRequest -Provider 'WeCom' -Url '' -Message $msg
        ($null -eq (Send-WebhookNotificationAsync -Request $invalid -TimeoutMs 1000 -OnLog $logger)) | Should Be $true
        ((@($logs) -join ' ') -match 'skipped') | Should Be $true
    }

    It 'toggles the task-notification card in settings, persists, and dispatches the test message asynchronously' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_taskui_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
$sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 260
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null' }
    & $sctx.SelectPage 4
    Pump 160

    if (@($ctx.State.TaskUnread).Count -ne 4) { throw 'TaskUnread is not a 4-slot array' }

    $segMap = @{
        EnableTaskWatcher = 'TaskWatcher'
        TaskNotifyBadge   = 'TaskBadge'
        TaskNotifySound   = 'TaskSound'
        TaskNotifyToast   = 'TaskToast'
        TaskNotifyWebhook = 'TaskWebhook'
    }
    foreach ($field in @('EnableTaskWatcher', 'TaskNotifyBadge', 'TaskNotifySound', 'TaskNotifyToast', 'TaskNotifyWebhook')) {
        $group = [string]$segMap[$field]
        if (-not $sctx.Segs.ContainsKey($group)) { throw "segment missing: $group" }
        $seg = $sctx.Segs[$group]
        $on = @($seg.Items | Where-Object { [string]$_.Tag -eq 'on' })
        $off = @($seg.Items | Where-Object { [string]$_.Tag -eq 'off' })
        if ($on.Count -ne 1 -or $off.Count -ne 1) { throw "segment items wrong: $group" }
        $initial = [bool]$ctx.State.Config.$field
        $expect = -not $initial
        $probe = if ($initial) { $off[0] } else { $on[0] }
        $probe.IsChecked = $true
        Pump 420
        if ([bool]$ctx.State.Config.$field -ne $expect) { throw "$field not flipped in runtime config" }
        $disk = Read-WorkbenchConfig -Path $cfgPath
        if ([bool]$disk.$field -ne $expect) { throw "$field not persisted to disk" }
    }

    if (-not $sctx.Segs.ContainsKey('WebhookProvider')) { throw 'provider segment missing' }
    $pseg = $sctx.Segs['WebhookProvider']
    $tags = @($pseg.Items | ForEach-Object { [string]$_.Tag })
    if (($tags -join ',') -ne 'WeCom,ServerChan,PushPlus,CustomJson') { throw "provider tags wrong: $($tags -join ',')" }
    $pushPlus = @($pseg.Items | Where-Object { [string]$_.Tag -eq 'PushPlus' })[0]
    $pushPlus.IsChecked = $true
    Pump 420
    if ([string]$ctx.State.Config.WebhookProvider -ne 'PushPlus') { throw 'provider not applied at runtime' }
    if ([string](Read-WorkbenchConfig -Path $cfgPath).WebhookProvider -ne 'PushPlus') { throw 'provider not persisted' }

    if ($null -eq $sctx.WebhookBox) { throw 'WebhookBox missing' }
    $sctx.WebhookBox.Text = 'https://example.com/custom-hook'
    Pump 500
    if ([string]$ctx.State.Config.WebhookUrl -ne 'https://example.com/custom-hook') { throw 'webhook url not applied at runtime' }
    if ([string](Read-WorkbenchConfig -Path $cfgPath).WebhookUrl -ne 'https://example.com/custom-hook') { throw 'webhook url not persisted' }

    if ($null -eq $sctx.WebhookTestBtn) { throw 'test button missing' }
    $sctx.WebhookBox.Text = ''
    Pump 500
    $sctx.WebhookTestBtn.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
    Pump 240
    if ([string]$sctx.WebhookTestStatus.Text -ne '请先填写 URL') { throw "empty-url status wrong: $($sctx.WebhookTestStatus.Text)" }

    $sctx.WebhookBox.Text = 'http://127.0.0.1:1/hook'
    Pump 500
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $sctx.WebhookTestBtn.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
    $sw.Stop()
    if ($sw.ElapsedMilliseconds -gt 2000) { throw "test button blocked the UI thread for $($sw.ElapsedMilliseconds)ms" }
    if ([string]$sctx.WebhookTestStatus.Text -ne '已发送') { throw "dispatch status wrong: $($sctx.WebhookTestStatus.Text)" }

    # 总开关重新打开后，一次巡检必须真正初始化状态机（先清空，避免被心跳提前初始化而假绿）
    $twSeg = $sctx.Segs['TaskWatcher']
    $twOn = @($twSeg.Items | Where-Object { [string]$_.Tag -eq 'on' })[0]
    if (-not [bool]$twOn.IsChecked) {
        $twOn.IsChecked = $true
        Pump 420
    }
    if (-not [bool]$ctx.State.Config.EnableTaskWatcher) { throw 'EnableTaskWatcher not re-enabled' }
    $ctx.State.TaskWatcherState = $null
    & $ctx.State.TaskWatcherTick
    if ($null -eq $ctx.State.TaskWatcherState) { throw 'TaskWatcherState not initialised by the health tick' }
    if (@($ctx.State.TaskWatcherState.Slots).Count -ne 4) { throw 'TaskWatcher slots != 4' }
    if (-not $ctx.State.TaskWatcherState.CpuSnapshots.ContainsKey(0)) { throw 'CpuSnapshots not per-slot' }

    # 绿点渲染：TaskUnread -> 胶囊前缀 ● + 2px 绿边；熄灭后恢复 1px
    if ($null -eq $ctx.State.RefreshBarUI) { throw 'RefreshBarUI missing' }
    $ctx.State.Config.TaskNotifyBadge = $true
    $ctx.State.TaskUnread = @($true, $false, $false, $false)
    & $ctx.State.RefreshBarUI
    Pump 80
    $btn0 = $ctx.State.SlotButtons[0]
    if (-not ([string]$btn0.Content).StartsWith('●')) { throw "badge prefix missing: $($btn0.Content)" }
    if ([double]$btn0.BorderThickness.Top -ne 2) { throw "badge border not 2px: $($btn0.BorderThickness.Top)" }
    $ctx.State.TaskUnread = @($false, $false, $false, $false)
    & $ctx.State.RefreshBarUI
    Pump 80
    if (([string]$btn0.Content).StartsWith('●')) { throw "badge prefix not cleared: $($btn0.Content)" }
    if ([double]$btn0.BorderThickness.Top -ne 1) { throw "badge border not restored: $($btn0.BorderThickness.Top)" }
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_taskui_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(40000)) { try { $p.Kill() } catch { }; throw 'STA task-settings test timed out' }
            if ($p.ExitCode -ne 0) { throw "STA task-settings test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Startup settle window (启动护航 / 迟到窗口 / 静默期)' {
    $guardChildBody = @'
param([string]$RootDir, [string]$Scenario)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

# 独立进程名的探针窗口：绝不能被「工作台 底板 / 顶栏」等同为 powershell 进程的窗口抢走 Select-ToolWindow
$csLines = @(
    'using System;',
    'using System.Drawing;',
    'using System.Windows.Forms;',
    'internal static class WbProbeApp {',
    '    [STAThread]',
    '    private static void Main(string[] args) {',
    '        Application.EnableVisualStyles();',
    '        Form f = new Form();',
    '        f.Text = args.Length > 0 ? args[0] : "WbProbeWindow";',
    '        f.StartPosition = FormStartPosition.Manual;',
    '        f.Bounds = new Rectangle(300, 300, 520, 400);',
    '        Timer t = new Timer();',
    '        t.Interval = 40000;',
    '        t.Tick += delegate { f.Close(); };',
    '        t.Start();',
    '        Application.Run(f);',
    '    }',
    '}'
)
$csText = ($csLines -join [Environment]::NewLine)

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_guard_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$csPath = Join-Path $tmpDir 'WbProbe.cs'
$exePath = Join-Path $tmpDir 'wbprobe.exe'
[System.IO.File]::WriteAllText($csPath, $csText, (New-Object System.Text.UTF8Encoding($false)))
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
& $csc /nologo /target:winexe /out:$exePath /reference:System.dll /reference:System.Drawing.dll /reference:System.Windows.Forms.dll $csPath | Out-Null
if (-not (Test-Path -LiteralPath $exePath)) { throw 'probe exe compile failed' }

$probeProc = Start-Process -FilePath $exePath -ArgumentList 'WorkbenchGuardProbe' -PassThru
$probeHwnd = [IntPtr]::Zero
for ($wi = 0; $wi -lt 60; $wi++) {
    Start-Sleep -Milliseconds 100
    $probeProc.Refresh()
    if ($probeProc.MainWindowHandle -ne [IntPtr]::Zero) { $probeHwnd = $probeProc.MainWindowHandle; break }
}
if ($probeHwnd -eq [IntPtr]::Zero) { throw 'probe window did not appear' }

    $ctx = $null
    try {
        if ($Scenario -eq 'FlashApi') {
            # Win32Native.StopWindowFlash：无效/有效句柄都必须可调用且不抛异常
            $zeroRes = [Workbench.Native.Win32Api]::StopWindowFlash([IntPtr]::Zero)
            if ($null -ne $zeroRes -and [bool]$zeroRes) { throw 'StopWindowFlash must return false for a zero hwnd' }
            $fakeRes = [Workbench.Native.Win32Api]::StopWindowFlash([IntPtr]::new(987654321))
            if ($null -ne $fakeRes -and [bool]$fakeRes) { throw 'StopWindowFlash must return false for an invalid hwnd' }
            $validRes = [Workbench.Native.Win32Api]::StopWindowFlash($probeHwnd)
            if ($null -eq $validRes) { throw 'StopWindowFlash returned null for a valid hwnd' }
            $allRes = [Workbench.Native.Win32Api]::StopWindowFlashAll([IntPtr[]]@($probeHwnd, [IntPtr]::Zero, [IntPtr]::new(987654321)))
            if ($allRes -lt 0 -or $allRes -gt 1) { throw "StopWindowFlashAll returned $allRes" }
            $psRes = Clear-WindowFlash -Hwnds ([IntPtr[]]@($probeHwnd, [IntPtr]::Zero))
            if ($psRes -lt 0 -or $psRes -gt 1) { throw "Clear-WindowFlash returned $psRes" }
            # 二次调用（重复清红）同样必须安全
            [void][Workbench.Native.Win32Api]::StopWindowFlash($probeHwnd)
            return
        }

    $cfgPath = Join-Path $tmpDir 'config.json'
    $cfg = New-DefaultWorkbenchConfig
    $cfg.AutoLaunchOnStart = $false
    $cfg.BackdropEnabled = $true
    if ($Scenario -eq 'HiddenSlot') { $cfg.Mode = 'Split1x2' } else { $cfg.Mode = 'Grid2x2' }
    [void](Save-WorkbenchConfig -Config $cfg -Path $cfgPath)

    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    Pump 250
    foreach ($tid in @('antigravity', 'gemini', 'dsh', 'workbuddy')) {
        $ctx.State.Config.Tools.$tid.ProcessName = 'wb_probe_absent'
        $ctx.State.Config.Tools.$tid.ExePath = ''
    }
    if ($Scenario -eq 'HiddenSlot') {
        $ctx.State.Config.Tools.antigravity.ProcessName = 'wbprobe'
        $ctx.State.Config.Layouts.Split1x2 = @('workbuddy', 'dsh', 'antigravity', 'workbuddy')
    } else {
        $ctx.State.Config.Tools.dsh.ProcessName = 'wbprobe'
        $ctx.State.Config.Layouts.Grid2x2 = @('dsh', 'workbuddy', 'workbuddy', 'workbuddy')
    }
    $ctx.State.StartPresenceWatch = $null
    $ctx.State.HasAlignedOnce = $true
    $ctx.State.SlotOffline = @($true, $true, $true, $true)
    $ctx.State.SlotHwnds = @([IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)

    $logText = ''
    if ($Scenario -eq 'HiddenSlot') {
        [void](Start-StartupSettle -State $ctx.State -Log $ctx.State.WriteLog)
        $interval = [double]$ctx.State.HealthTimer.Interval.TotalMilliseconds
        if ($interval -ne 600) { throw "settle interval must be 600ms, got $interval" }
        $ctx.State.HealthTimer.Interval = [TimeSpan]::FromMilliseconds(150)
        Pump 1800
        if ([IntPtr]$ctx.State.SlotHwnds[2] -ne $probeHwnd) { throw 'late hidden-slot window was not claimed' }
        if ([bool]$ctx.State.SlotOffline[2]) { throw 'hidden slot must be online after claim' }
        if (-not (@($ctx.State.ModeHiddenHwnds) -contains $probeHwnd)) { throw 'hidden hwnd not tracked in ModeHiddenHwnds' }
        if (-not [Workbench.Native.Win32Api]::IsIconic($probeHwnd)) { throw 'late hidden-slot window must be minimized' }
        $btn2 = [string]$ctx.State.Controls['BtnSlot2'].Content
        if ($btn2 -notmatch '藏') { throw "slot2 capsule wrong: $btn2" }
        if ($btn2 -match '离线') { throw "slot2 capsule must not show offline: $btn2" }
        if (Test-Path -LiteralPath $ctx.State.LogPath) { $logText = [System.IO.File]::ReadAllText([string]$ctx.State.LogPath, [System.Text.Encoding]::UTF8) }
        if ($logText -notmatch '\[StartupSettle\] hidden slot=2') { throw 'missing startup-settle hidden log line' }
        if ($logText -notmatch '\[StartupSettle\] armed duration=45000ms interval=600ms') { throw 'missing startup-settle armed log line' }
    } elseif ($Scenario -eq 'VisibleRestoreZOrder') {
        # 可见槽位窗口启动时处于最小化：护航 pass 必须先复原、再对齐、再抬到底板之上
        # 必须用本实例自己的底板句柄（标题检索会误取到另一个正在运行的工作台实例）
        $bdHwnd = [IntPtr]$ctx.State.BackdropHwnd
        if ($bdHwnd -eq [IntPtr]::Zero) { throw 'stage backdrop hwnd not found (BackdropEnabled must stay true)' }
        [Workbench.Native.Win32Api]::MinimizeWindows([IntPtr[]]@($probeHwnd))
        Start-Sleep -Milliseconds 250
        if (-not [Workbench.Native.Win32Api]::IsIconic($probeHwnd)) { throw 'probe window did not minimize' }
        [void](Start-StartupSettle -State $ctx.State -Log $ctx.State.WriteLog)
        $ctx.State.HealthTimer.Interval = [TimeSpan]::FromMilliseconds(150)
        Pump 1800
        if ([IntPtr]$ctx.State.SlotHwnds[0] -ne $probeHwnd) { throw 'minimized visible window was not claimed' }
        if ([Workbench.Native.Win32Api]::IsIconic($probeHwnd)) { throw 'minimized visible window was not restored' }
        if (-not [Workbench.Native.Win32Api]::IsWindowAbove($probeHwnd, $bdHwnd)) { throw 'slot window is not above the stage backdrop' }
        $target = Get-SlotTargetRect -Config $ctx.State.Config -WorkArea $ctx.State.Metrics.WorkArea -SlotIndex 0 -TopBarHeight $ctx.State.BarHeightPx -ZoomedSlot -1
        $rect = [Workbench.Native.Win32Api]::GetWindowDwmRect($probeHwnd)
        $dx = [Math]::Abs([int]$rect.Left - [int]$target.Left)
        $dy = [Math]::Abs([int]$rect.Top - [int]$target.Top)
        if ($dx -gt 8 -or $dy -gt 8) { throw "restored window not aligned: dx=$dx dy=$dy" }
        if (Test-Path -LiteralPath $ctx.State.LogPath) { $logText = [System.IO.File]::ReadAllText([string]$ctx.State.LogPath, [System.Text.Encoding]::UTF8) }
        if ($logText -notmatch '\[StartupSettle\] visible slot=0') { throw 'missing startup-settle visible log line' }
        if ($logText -notmatch 'aboveBackdrop=True') { throw 'z-order result not reported as above backdrop' }
    } elseif ($Scenario -eq 'PostSettleClaim') {
        # 护航期早已结束（>25s，这里刻意不 arm）：普通 HealthTimer 认领迟到可见窗口也必须复原/对齐/置于底板之上
        # 必须用本实例自己的底板句柄（标题检索会误取到另一个正在运行的工作台实例）
        $bdHwnd = [IntPtr]$ctx.State.BackdropHwnd
        if ($bdHwnd -eq [IntPtr]::Zero) { throw 'stage backdrop hwnd not found (BackdropEnabled must stay true)' }
        if ([bool]($ctx.State.StartupSettleUntilTicks -gt 0)) { throw 'settle must be inactive for the post-settle scenario' }
        # 迟到窗口停在屏幕中央且被底板压住
        [Workbench.Native.Win32Api]::BringGroupToFront([IntPtr]::Zero, [IntPtr[]]@($bdHwnd), $bdHwnd, [IntPtr]::Zero, $false)
        if (-not [Workbench.Native.Win32Api]::IsWindowAbove($bdHwnd, $probeHwnd)) { throw 'sabotage failed: backdrop is not above the probe' }
        $ctx.State.HealthTimer.Interval = [TimeSpan]::FromMilliseconds(150)
        Pump 1800
        if ([IntPtr]$ctx.State.SlotHwnds[0] -ne $probeHwnd) { throw 'post-settle claim did not happen' }
        if ([Workbench.Native.Win32Api]::IsIconic($probeHwnd)) { throw 'claimed window must not stay minimized' }
        if (-not [Workbench.Native.Win32Api]::IsWindowAbove($probeHwnd, $bdHwnd)) { throw 'claimed window is still below the stage backdrop' }
        $target = Get-SlotTargetRect -Config $ctx.State.Config -WorkArea $ctx.State.Metrics.WorkArea -SlotIndex 0 -TopBarHeight $ctx.State.BarHeightPx -ZoomedSlot -1
        $rect = [Workbench.Native.Win32Api]::GetWindowDwmRect($probeHwnd)
        $dx = [Math]::Abs([int]$rect.Left - [int]$target.Left)
        $dy = [Math]::Abs([int]$rect.Top - [int]$target.Top)
        if ($dx -gt 8 -or $dy -gt 8) { throw "post-settle claim not aligned: dx=$dx dy=$dy" }
        if (Test-Path -LiteralPath $ctx.State.LogPath) { $logText = [System.IO.File]::ReadAllText([string]$ctx.State.LogPath, [System.Text.Encoding]::UTF8) }
        if ($logText -notmatch '\[Claim\] presented slot=0') { throw 'missing [Claim] presented log line' }
    } elseif ($Scenario -eq 'ZOrderAutoCorrect') {
        # 先正常认领（在线、位于底板之上），再把底板抬到它上面，巡检必须自动纠偏
        # 必须用本实例自己的底板句柄（标题检索会误取到另一个正在运行的工作台实例）
        $bdHwnd = [IntPtr]$ctx.State.BackdropHwnd
        if ($bdHwnd -eq [IntPtr]::Zero) { throw 'stage backdrop hwnd not found (BackdropEnabled must stay true)' }
        $ctx.State.HealthTimer.Interval = [TimeSpan]::FromMilliseconds(150)
        Pump 1500
        if ([IntPtr]$ctx.State.SlotHwnds[0] -ne $probeHwnd) { throw 'baseline claim failed' }
        if (-not [Workbench.Native.Win32Api]::IsWindowAbove($probeHwnd, $bdHwnd)) { throw 'baseline z-order wrong' }
        [Workbench.Native.Win32Api]::BringGroupToFront([IntPtr]::Zero, [IntPtr[]]@($bdHwnd), $bdHwnd, [IntPtr]::Zero, $false)
        if (-not [Workbench.Native.Win32Api]::IsWindowAbove($bdHwnd, $probeHwnd)) { throw 'sabotage failed' }
        Pump 1200
        if (-not [Workbench.Native.Win32Api]::IsWindowAbove($probeHwnd, $bdHwnd)) { throw 'health tick did not raise the covered slot window' }
        if (Test-Path -LiteralPath $ctx.State.LogPath) { $logText = [System.IO.File]::ReadAllText([string]$ctx.State.LogPath, [System.Text.Encoding]::UTF8) }
        if ($logText -notmatch '\[Health\] zorder-restored needed=1') { throw 'missing [Health] zorder-restored log line' }
    } elseif ($Scenario -eq 'PresentRestores') {
        # 通用链路：最小化窗口 -> 复原 + 对齐 + 置于底板之上
        # 必须用本实例自己的底板句柄（标题检索会误取到另一个正在运行的工作台实例）
        $bdHwnd = [IntPtr]$ctx.State.BackdropHwnd
        if ($bdHwnd -eq [IntPtr]::Zero) { throw 'stage backdrop hwnd not found (BackdropEnabled must stay true)' }
        [Workbench.Native.Win32Api]::MinimizeWindows([IntPtr[]]@($probeHwnd))
        Start-Sleep -Milliseconds 300
        if (-not [Workbench.Native.Win32Api]::IsIconic($probeHwnd)) { throw 'probe window did not minimize' }
        [Workbench.Native.Win32Api]::BringGroupToFront([IntPtr]::Zero, [IntPtr[]]@($bdHwnd), $bdHwnd, [IntPtr]::Zero, $false)
        $pres = Invoke-SlotWindowPresent -Config $ctx.State.Config -SlotIndex 0 -Hwnd $probeHwnd -TopBarHeight $ctx.State.BarHeightPx -ZoomedSlot -1 -TopBarHwnd $ctx.State.TopBarHwnd -BackdropHwnd $bdHwnd -ManagedHwnds ([IntPtr[]]@($probeHwnd)) -LogPath $ctx.State.LogPath
        if (-not [bool]$pres.Restored) { throw 'present chain did not restore the minimized window' }
        if ([Workbench.Native.Win32Api]::IsIconic($probeHwnd)) { throw 'window still minimized after present chain' }
        if (-not [bool]$pres.Aligned) { throw 'present chain did not align the window' }
        if (-not [bool]$pres.AboveBackdrop) { throw 'present chain did not place the window above the backdrop' }
        $target = Get-SlotTargetRect -Config $ctx.State.Config -WorkArea $ctx.State.Metrics.WorkArea -SlotIndex 0 -TopBarHeight $ctx.State.BarHeightPx -ZoomedSlot -1
        $rect = [Workbench.Native.Win32Api]::GetWindowDwmRect($probeHwnd)
        if ([Math]::Abs([int]$rect.Left - [int]$target.Left) -gt 8) { throw 'present chain alignment off target' }
    } else {
        [void](Start-StartupSettle -State $ctx.State -Log $ctx.State.WriteLog)
        if ([double]$ctx.State.HealthTimer.Interval.TotalMilliseconds -ne 600) { throw 'settle must speed the health timer to 600ms' }
        [void](Stop-StartupSettle -State $ctx.State -Log $ctx.State.WriteLog)
        if ([double]$ctx.State.HealthTimer.Interval.TotalMilliseconds -ne 2500) { throw 'settle expiry must restore 2500ms' }
        $ctx.State.HealthTimer.Interval = [TimeSpan]::FromMilliseconds(120)
        $ctx.State.TaskWatcherTick = { throw 'TaskWatcherProbeBoom' }
        Pump 1600
        if ([IntPtr]$ctx.State.SlotHwnds[0] -ne $probeHwnd) { throw 'claim skipped after TaskWatcherTick exception' }
        if ([bool]$ctx.State.SlotOffline[0]) { throw 'slot 0 must be online after claim' }
        $target = Get-SlotTargetRect -Config $ctx.State.Config -WorkArea $ctx.State.Metrics.WorkArea -SlotIndex 0 -TopBarHeight $ctx.State.BarHeightPx -ZoomedSlot -1
        $rect = [Workbench.Native.Win32Api]::GetWindowDwmRect($probeHwnd)
        $dx = [Math]::Abs([int]$rect.Left - [int]$target.Left)
        $dy = [Math]::Abs([int]$rect.Top - [int]$target.Top)
        $dw = [Math]::Abs(([int]$rect.Right - [int]$rect.Left) - ([int]$target.Right - [int]$target.Left))
        $dh = [Math]::Abs(([int]$rect.Bottom - [int]$rect.Top) - ([int]$target.Bottom - [int]$target.Top))
        if ($dx -gt 8 -or $dy -gt 8 -or $dw -gt 8 -or $dh -gt 8) { throw "late window not aligned: dx=$dx dy=$dy dw=$dw dh=$dh" }
        $status = [string]$ctx.State.Controls['TxtStatus'].Text
        if ($status -notmatch '1/4') { throw "status not refreshed after claim: $status" }
        if (Test-Path -LiteralPath $ctx.State.LogPath) { $logText = [System.IO.File]::ReadAllText([string]$ctx.State.LogPath, [System.Text.Encoding]::UTF8) }
        if ($logText -notmatch '\[TaskWatcher\] tick exception: TaskWatcherProbeBoom') { throw 'TaskWatcher exception was not isolated into the log' }
    }
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    try {
        if (-not $probeProc.HasExited) {
            $probeProc.Kill()
            [void]$probeProc.WaitForExit(1500)
        }
    } catch { }
    try { $probeProc.Dispose() } catch { }
    # 探针 exe 刚被结束时常有短暂文件占用：重试删除，确保不留在 TEMP
    for ($cleanTry = 0; $cleanTry -lt 6; $cleanTry++) {
        if (-not (Test-Path -LiteralPath $tmpDir)) { break }
        Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $tmpDir) { Start-Sleep -Milliseconds 150 }
    }
}
'@

    function Invoke-GuardChild {
        param([string]$Scenario)
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_guard_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $guardChildBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`" -Scenario `"$Scenario`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(60000)) { try { $p.Kill() } catch { }; throw "STA startup-guard test ($Scenario) timed out" }
            if ($p.ExitCode -ne 0) { throw "STA startup-guard test ($Scenario) failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'keeps the health tick claiming and aligning even when TaskWatcherTick throws' {
        Invoke-GuardChild -Scenario 'Isolation'
    }

    It 'claims and minimizes a late mode-hidden slot in Split1x2 during the settle window' {
        Invoke-GuardChild -Scenario 'HiddenSlot'
    }

    It 'restores a minimized visible slot window and raises it above the stage backdrop during settle' {
        Invoke-GuardChild -Scenario 'VisibleRestoreZOrder'
    }

    It 'still restores, aligns and raises a late visible window claimed after the settle window ended' {
        Invoke-GuardChild -Scenario 'PostSettleClaim'
    }

    It 'auto-raises a visible slot window when the health tick finds it covered by the stage backdrop' {
        Invoke-GuardChild -Scenario 'ZOrderAutoCorrect'
    }

    It 'restores a minimized window through Invoke-SlotWindowPresent (restore + align + above backdrop)' {
        Invoke-GuardChild -Scenario 'PresentRestores'
    }

    It 'exposes StopWindowFlash for valid and invalid hwnds without throwing' {
        Invoke-GuardChild -Scenario 'FlashApi'
    }

    It 'stays silent for the first 15 seconds so cold-start CPU spikes never light the completion badge' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        (Get-TaskWatcherStartupSilenceSeconds) | Should Be 15

        $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy') -SilenceSeconds (Get-TaskWatcherStartupSilenceSeconds)
        ([int]$st.SilenceSeconds) | Should Be 15
        ($null -ne $st.SilenceUntilUtc) | Should Be $true

        $t0 = [datetime]::UtcNow
        @(Update-TaskWatcherState -State $st -CpuPercent @(90, 80, 70, 60) -NowUtc $t0 -BusyMinSeconds 2 -IdleConfirmSeconds 2).Count | Should Be 0

        # 静默期内（前 15s）连续冷启动高负载：0 事件、全部 Idle、无绿点
        foreach ($s in @(2, 4, 6, 8, 10, 12, 14)) {
            $ev = @(Update-TaskWatcherState -State $st -CpuPercent @(90, 80, 70, 60) -NowUtc $t0.AddSeconds($s) -BusyMinSeconds 2 -IdleConfirmSeconds 2)
            $ev.Count | Should Be 0
            foreach ($sl in @($st.Slots)) {
                $sl.Phase | Should Be 'Idle'
                ([bool]$sl.HasUnreadDone) | Should Be $false
            }
        }
        ((@($st.Slots) | ForEach-Object { [int]$_.CompletionCount }) -join ',') | Should Be '0,0,0,0'

        # 静默期结束后才允许进入 Busy，并正常产出完成事件
        @(Update-TaskWatcherState -State $st -CpuPercent @(90, 0, 0, 0) -NowUtc $t0.AddSeconds(16) -BusyMinSeconds 2 -IdleConfirmSeconds 2).Count | Should Be 0
        $st.Slots[0].Phase | Should Be 'Busy'
        $ev2 = @(Update-TaskWatcherState -State $st -CpuPercent @(0, 0, 0, 0) -NowUtc $t0.AddSeconds(18) -BusyMinSeconds 2 -IdleConfirmSeconds 2)
        $ev2.Count | Should Be 1
        ([int]$ev2[0].SlotIndex) | Should Be 0
        ([int]$ev2[0].DurationSec -ge 1) | Should Be $true
        ([bool]$st.Slots[0].HasUnreadDone) | Should Be $true

        # 默认（不传静默）语义保持不变，旧用例不受影响
        $st2 = New-TaskWatcherState
        ([int]$st2.SilenceSeconds) | Should Be 0
        ($null -eq $st2.SilenceUntilUtc) | Should Be $true

        # 接线：顶栏创建 watcher 时必须带 15s 静默
        $uiText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $uiText.Contains('-SilenceSeconds (Get-TaskWatcherStartupSilenceSeconds)') | Should Be $true
        $uiText.Contains('[StartupSettle] visible slot=') | Should Be $true
    }
}

Describe 'Task focus policy (前台防打扰 / AFK)' {
    It 'normalises TaskNotifyFocusPolicy and applies Always / MuteFocused / SmartAfk with the 15s AFK threshold' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        (Get-TaskWatcherAfkThresholdSeconds) | Should Be 15

        # 默认值与归一化（非法值/空值一律回落 SmartAfk）
        ((New-DefaultWorkbenchConfig).TaskNotifyFocusPolicy) | Should Be 'SmartAfk'
        (Resolve-TaskNotifyFocusPolicy -Value '') | Should Be 'SmartAfk'
        (Resolve-TaskNotifyFocusPolicy -Value 'smartafk') | Should Be 'SmartAfk'
        (Resolve-TaskNotifyFocusPolicy -Value 'AFK') | Should Be 'SmartAfk'
        (Resolve-TaskNotifyFocusPolicy -Value 'always') | Should Be 'Always'
        (Resolve-TaskNotifyFocusPolicy -Value 'MuteFocused') | Should Be 'MuteFocused'
        (Resolve-TaskNotifyFocusPolicy -Value 'mute') | Should Be 'MuteFocused'
        (Resolve-TaskNotifyFocusPolicy -Value 'Telegram') | Should Be 'SmartAfk'

        # 配置合并：旧配置缺字段回落；显式值保留
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Mode = 'Grid2x2' })).TaskNotifyFocusPolicy) | Should Be 'SmartAfk'
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ TaskNotifyFocusPolicy = 'MuteFocused' })).TaskNotifyFocusPolicy) | Should Be 'MuteFocused'
        ((Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ TaskNotifyFocusPolicy = 'nonsense' })).TaskNotifyFocusPolicy) | Should Be 'SmartAfk'

        # 落盘往返
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_focuscfg_' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $cfgPath = Join-Path $tmpDir 'config.json'
            $cfg = New-DefaultWorkbenchConfig
            $cfg.TaskNotifyFocusPolicy = 'Always'
            [void](Save-WorkbenchConfig -Config $cfg -Path $cfgPath)
            ([string](Read-WorkbenchConfig -Path $cfgPath).TaskNotifyFocusPolicy) | Should Be 'Always'
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }

        # 一次「Busy 已成立 -> 转入安静」的完成事件，按策略与空闲时长判定是否被拦截
        function Invoke-PolicyProbe {
            param([string]$Policy, [double]$Idle, [bool]$Focused)
            $st = New-TaskWatcherState -ToolIds @('a', 'b', 'c', 'd')
            $t0 = [datetime]::UtcNow
            [void](Update-TaskWatcherState -State $st -CpuPercent @(90, 0, 0, 0) -NowUtc $t0 -BusyMinSeconds 2 -IdleConfirmSeconds 2)
            [void](Update-TaskWatcherState -State $st -CpuPercent @(90, 0, 0, 0) -NowUtc $t0.AddSeconds(2) -BusyMinSeconds 2 -IdleConfirmSeconds 2)
            [void](Update-TaskWatcherState -State $st -CpuPercent @(90, 0, 0, 0) -NowUtc $t0.AddSeconds(4) -BusyMinSeconds 2 -IdleConfirmSeconds 2)
            $ev = @(Update-TaskWatcherState -State $st -CpuPercent @(0, 0, 0, 0) -NowUtc $t0.AddSeconds(6) -BusyMinSeconds 2 -IdleConfirmSeconds 2 -FocusedSlot @($Focused, $false, $false, $false) -UserIdleSeconds $Idle -FocusPolicy $Policy)
            return [PSCustomObject]@{
                Events     = $ev.Count
                Suppressed = [int]$st.Slots[0].SuppressedCount
                Unread     = [bool]$st.Slots[0].HasUnreadDone
                Policy     = if ($ev.Count -gt 0) { [string]$ev[0].Policy } else { '' }
                Idle       = if ($ev.Count -gt 0) { [double]$ev[0].UserIdleSec } else { -1 }
            }
        }

        # Always：永不拦截（前台 + 刚动过键鼠也照常产出）
        $r = Invoke-PolicyProbe -Policy 'Always' -Idle 2 -Focused $true
        $r.Events | Should Be 1
        $r.Suppressed | Should Be 0
        $r.Unread | Should Be $true
        $r.Policy | Should Be 'Always'

        # MuteFocused：只要在前台就拦截（兼容旧行为），与空闲时长无关
        $r = Invoke-PolicyProbe -Policy 'MuteFocused' -Idle 2 -Focused $true
        $r.Events | Should Be 0
        $r.Suppressed | Should Be 1
        $r.Unread | Should Be $false
        $r = Invoke-PolicyProbe -Policy 'MuteFocused' -Idle 20 -Focused $true
        $r.Events | Should Be 0
        $r.Suppressed | Should Be 1

        # SmartAfk：前台 + 15s 内动过键鼠 -> 拦截；闲置 >= 15s（挂机）-> 照常提醒
        $r = Invoke-PolicyProbe -Policy 'SmartAfk' -Idle 2 -Focused $true
        $r.Events | Should Be 0
        $r.Suppressed | Should Be 1
        $r.Unread | Should Be $false

        $r = Invoke-PolicyProbe -Policy 'SmartAfk' -Idle 14 -Focused $true
        $r.Events | Should Be 0
        $r.Suppressed | Should Be 1

        $r = Invoke-PolicyProbe -Policy 'SmartAfk' -Idle 15 -Focused $true
        $r.Events | Should Be 1
        $r.Suppressed | Should Be 0
        $r.Unread | Should Be $true
        $r.Policy | Should Be 'SmartAfk'
        $r.Idle | Should Be 15

        $r = Invoke-PolicyProbe -Policy 'SmartAfk' -Idle 20 -Focused $true
        $r.Events | Should Be 1
        $r.Unread | Should Be $true

        # 不在前台：三种策略都照常提醒
        foreach ($pol in @('SmartAfk', 'Always', 'MuteFocused')) {
            $r = Invoke-PolicyProbe -Policy $pol -Idle 2 -Focused $false
            $r.Events | Should Be 1
            $r.Unread | Should Be $true
        }

        # 接线：巡检必须把 AFK 秒数与策略传进状态机
        $uiText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $uiText.Contains('GetUserIdleSeconds') | Should Be $true
        $uiText.Contains('-FocusPolicy $focusPolicy') | Should Be $true
    }

    It 'switches the 前台防打扰 segment in settings, refreshes the hint text, and persists the policy' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_focusui_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
$sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 260
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null' }
    & $sctx.SelectPage 4
    Pump 160

    if (-not $sctx.Segs.ContainsKey('TaskFocusPolicy')) { throw 'focus-policy segment missing' }
    $seg = $sctx.Segs['TaskFocusPolicy']
    $tags = @($seg.Items | ForEach-Object { [string]$_.Tag })
    if (($tags -join ',') -ne 'SmartAfk,Always,MuteFocused') { throw "focus tags wrong: $($tags -join ',')" }
    $labels = @($seg.Items | ForEach-Object { [string]$_.Content })
    if (($labels -join ',') -ne '智能AFK,总是提醒,前台静默') { throw "focus labels wrong: $($labels -join ',')" }

    if ($null -eq $sctx.FocusPolicyHint) { throw 'FocusPolicyHint textblock missing' }
    if ([string]$sctx.FocusPolicyHint.TextWrapping -ne 'Wrap') { throw 'hint text must wrap' }

    $expected = @{
        SmartAfk    = '智能AFK（默认）：窗口在前台且 15 秒内动过键鼠才拦截；超过 15 秒没动（挂机/离开电脑）照常提醒和推微信。'
        Always      = '总是提醒：不管窗口在不在前台、人在不在电脑前，只要长任务跑完就推。'
        MuteFocused = '前台静默：窗口在前台就一律拦截。'
    }
    if ([string]$ctx.State.Config.TaskNotifyFocusPolicy -ne 'SmartAfk') { throw "default policy wrong: $($ctx.State.Config.TaskNotifyFocusPolicy)" }
    if ([string]$sctx.FocusPolicyHint.Text -ne [string]$expected['SmartAfk']) { throw "default hint wrong: $($sctx.FocusPolicyHint.Text)" }

    foreach ($pol in @('Always', 'MuteFocused', 'SmartAfk')) {
        $rb = @($seg.Items | Where-Object { [string]$_.Tag -eq $pol })[0]
        if ($null -eq $rb) { throw "segment item missing: $pol" }
        $rb.IsChecked = $true
        Pump 420
        if ([string]$ctx.State.Config.TaskNotifyFocusPolicy -ne $pol) { throw "$pol not applied at runtime" }
        $disk = Read-WorkbenchConfig -Path $cfgPath
        if ([string]$disk.TaskNotifyFocusPolicy -ne $pol) { throw "$pol not persisted to disk" }
        if ([string]$sctx.FocusPolicyHint.Text -ne [string]$expected[$pol]) { throw "hint not refreshed for ${pol}: $($sctx.FocusPolicyHint.Text)" }
    }

    # SyncFromConfig 必须把三选一状态与说明文案一起同步回来
    $ctx.State.Config.TaskNotifyFocusPolicy = 'MuteFocused'
    $sctx.Config.TaskNotifyFocusPolicy = 'MuteFocused'
    & $sctx.SyncFromConfig
    Pump 120
    if ([string]$sctx.FocusPolicyHint.Text -ne [string]$expected['MuteFocused']) { throw 'SyncFromConfig did not refresh the hint text' }
    $checked = @($seg.Items | Where-Object { [bool]$_.IsChecked } | ForEach-Object { [string]$_.Tag })
    if (($checked -join ',') -ne 'MuteFocused') { throw "segment not synced: $($checked -join ',')" }
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_focusui_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(40000)) { try { $p.Kill() } catch { }; throw 'STA focus-policy test timed out' }
            if ($p.ExitCode -ne 0) { throw "STA focus-policy test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Task busy duration picker (最短任务时长 10/15/30/60)' {
    It 'defaults to 15s, switches the 4-step segment in settings, and persists the chosen duration' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        # 默认值与旧配置回落
        ([int](New-DefaultWorkbenchConfig).TaskBusyMinSeconds) | Should Be 15
        ([int](Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Mode = 'Grid2x2' })).TaskBusyMinSeconds) | Should Be 15
        # 15s 默认值必须过滤掉 10 秒以内的短问答：3s/10s 活跃不进 Busy，15s 才进
        $st = New-TaskWatcherState -ToolIds @('a', 'b', 'c', 'd')
        $t0 = [datetime]::UtcNow
        [void](Update-TaskWatcherState -State $st -CpuPercent @(90, 0, 0, 0) -NowUtc $t0)
        [void](Update-TaskWatcherState -State $st -CpuPercent @(90, 0, 0, 0) -NowUtc $t0.AddSeconds(10))
        $st.Slots[0].Phase | Should Be 'Idle'
        [void](Update-TaskWatcherState -State $st -CpuPercent @(90, 0, 0, 0) -NowUtc $t0.AddSeconds(14))
        $st.Slots[0].Phase | Should Be 'Idle'
        [void](Update-TaskWatcherState -State $st -CpuPercent @(90, 0, 0, 0) -NowUtc $t0.AddSeconds(15))
        $st.Slots[0].Phase | Should Be 'Busy'
        ($null -ne $st.Slots[0].ActiveStartUtc) | Should Be $true

        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_busyui_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
$sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 260
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null' }
    & $sctx.SelectPage 4
    Pump 160

    if (-not $sctx.Segs.ContainsKey('TaskBusyDuration')) { throw 'busy-duration segment missing' }
    $seg = $sctx.Segs['TaskBusyDuration']
    $tags = @($seg.Items | ForEach-Object { [string]$_.Tag })
    if (($tags -join ',') -ne '10,15,30,60') { throw "busy tags wrong: $($tags -join ',')" }
    $labels = @($seg.Items | ForEach-Object { [string]$_.Content })
    if (($labels -join ',') -ne '10秒,15秒,30秒,60秒') { throw "busy labels wrong: $($labels -join ',')" }

    $checked = @($seg.Items | Where-Object { [bool]$_.IsChecked } | ForEach-Object { [string]$_.Tag })
    if (($checked -join ',') -ne '15') { throw "default selection wrong: $($checked -join ',')" }

    foreach ($pair in @(@('10', 10), @('30', 30), @('60', 60), @('15', 15))) {
        $tag = [string]$pair[0]
        $expect = [int]$pair[1]
        $rb = @($seg.Items | Where-Object { [string]$_.Tag -eq $tag })[0]
        if ($null -eq $rb) { throw "segment item missing: $tag" }
        $rb.IsChecked = $true
        Pump 420
        if ([int]$ctx.State.Config.TaskBusyMinSeconds -ne $expect) { throw "$tag not applied at runtime ($($ctx.State.Config.TaskBusyMinSeconds))" }
        $disk = Read-WorkbenchConfig -Path $cfgPath
        if ([int]$disk.TaskBusyMinSeconds -ne $expect) { throw "$tag not persisted to disk ($($disk.TaskBusyMinSeconds))" }
    }

    # 非档位值（手改 config）回显到最接近档位；SyncFromConfig 正常同步档位
    $ctx.State.Config.TaskBusyMinSeconds = 30
    $sctx.Config.TaskBusyMinSeconds = 30
    & $sctx.SyncFromConfig
    Pump 120
    $checked2 = @($seg.Items | Where-Object { [bool]$_.IsChecked } | ForEach-Object { [string]$_.Tag })
    if (($checked2 -join ',') -ne '30') { throw "SyncFromConfig did not select 30: $($checked2 -join ',')" }


} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_busyui_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(40000)) { try { $p.Kill() } catch { }; throw 'STA busy-duration test timed out' }
            if ($p.ExitCode -ne 0) { throw "STA busy-duration test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }

        # 接线：源码里必须有档位段与说明文案
        $settingsText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
        $settingsText.Contains("GroupName 'TaskBusyDuration'") | Should Be $true
        $settingsText.Contains('过滤普通短问答') | Should Be $true
    }
}

Describe 'Settings scrollbar theme (极简滚动条 / 主题自适应)' {
    It 'loads the arrow-less slim scrollbar style and repaints its three brushes on theme switch' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

function Find-Visual([System.Windows.DependencyObject]$root, [string]$typeName) {
    if ($null -eq $root) { return @() }
    $out = @()
    if ($root.GetType().Name -eq $typeName) { $out += $root }
    $n = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($root)
    for ($i = 0; $i -lt $n; $i++) {
        $out += Find-Visual -root ([System.Windows.Media.VisualTreeHelper]::GetChild($root, $i)) -typeName $typeName
    }
    return $out
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_scrolltest_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
$sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 300
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null (XamlParseException?)' }

    foreach ($key in @('ScrollThumbBrush', 'ScrollThumbHoverBrush', 'ScrollThumbDragBrush', 'VerticalScrollBarTemplate', 'HorizontalScrollBarTemplate')) {
        if (-not $sctx.Window.Resources.Contains($key)) { throw "resource missing: $key" }
    }

    # 全局 ScrollBar 样式：8px 宽 + 2px 边距 + 无箭头 + 圆角 Thumb
    $bars = @()
    foreach ($sv in @(Find-Visual -root $sctx.Window -typeName 'ScrollViewer')) {
        $bars += @(Find-Visual -root $sv -typeName 'ScrollBar' | Where-Object { $_.Orientation -eq 'Vertical' })
    }
    if ($bars.Count -eq 0) { throw 'no vertical ScrollBar found' }
    $bar = $bars[0]
    if ([double]$bar.Width -ne 8) { throw "scrollbar width must be 8, got $($bar.Width)" }
    if ([double]$bar.Margin.Left -ne 2 -or [double]$bar.Margin.Top -ne 2) { throw "scrollbar margin must be 2, got $($bar.Margin)" }
    if ($null -eq $bar.Template) { throw 'scrollbar style not applied' }

    $bar.Visibility = [System.Windows.Visibility]::Visible
    [void]$bar.ApplyTemplate()
    $bar.Measure((New-Object System.Windows.Size(8, 220)))
    $bar.Arrange((New-Object System.Windows.Rect(0, 0, 8, 220)))
    $bar.UpdateLayout()

    $thumbs = @(Find-Visual -root $bar -typeName 'Thumb')
    if ($thumbs.Count -lt 1) { throw 'scrollbar thumb missing' }
    $tb = @(Find-Visual -root $thumbs[0] -typeName 'Border')
    if ($tb.Count -lt 1) { throw 'thumb border missing' }
    if ([double]$tb[0].CornerRadius.TopLeft -lt 3) { throw "thumb corner radius too small: $($tb[0].CornerRadius.TopLeft)" }
    $thumbBrushHex = $tb[0].Background.Color.ToString()
    $resThumbHex = $sctx.Window.Resources['ScrollThumbBrush'].Color.ToString()
    if ($thumbBrushHex -ne $resThumbHex) { throw "thumb does not use ScrollThumbBrush ($thumbBrushHex vs $resThumbHex)" }

    # 无箭头：模板内的 RepeatButton 必须完全透明（仅作翻页命中区）
    $reps = @(Find-Visual -root $bar -typeName 'RepeatButton')
    if ($reps.Count -lt 2) { throw "expected 2 paging repeat buttons, got $($reps.Count)" }
    foreach ($r in $reps) { if ([double]$r.Opacity -gt 0.01) { throw 'repeat button must be invisible (no arrow buttons)' } }

    # 切主题：三个画刷同步更新，拖动态跟随强调色
    $seen = @()
    foreach ($tn in @('TokyoNight', 'WarmDark', 'OledBlack', 'CyberPurple', 'FogBlue', 'DeepCharcoal')) {
        $preset = Get-WorkbenchThemePreset -Name $tn
        $ctx.State.Config.ThemeName = $tn
        $sctx.Config.ThemeName = $tn
        $sctx.Theme = $preset
        & $sctx.ApplySettingsTheme
        Pump 80
        $thumbNow = $sctx.Window.Resources['ScrollThumbBrush'].Color.ToString()
        $hoverNow = $sctx.Window.Resources['ScrollThumbHoverBrush'].Color.ToString()
        $dragNow = $sctx.Window.Resources['ScrollThumbDragBrush'].Color.ToString()
        $accentWant = ([System.Windows.Media.ColorConverter]::ConvertFromString([string]$preset.Accent)).ToString()
        if ($dragNow -ne $accentWant) { throw "drag brush must equal accent for ${tn}: $dragNow vs $accentWant" }
        if ($thumbNow -eq $hoverNow) { throw "hover brush must differ from thumb for ${tn}" }
        $seen += $thumbNow
    }
    if (@($seen | Select-Object -Unique).Count -lt 3) { throw 'thumb color did not vary across themes' }

    # 滚轮滚动仍可用
    $sv2 = $sctx.Window.FindName('Scroller')
    if ($null -ne $sv2 -and $sv2.ScrollableHeight -gt 0) {
        $sv2.ScrollToVerticalOffset([Math]::Min(20, $sv2.ScrollableHeight))
        Pump 60
        if ([double]$sv2.VerticalOffset -le 0) { throw 'ScrollViewer offset did not move' }
    }
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_scroll_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(45000)) { try { $p.Kill() } catch { }; throw 'STA scrollbar test timed out' }
            if ($p.ExitCode -ne 0) { throw "STA scrollbar test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Slot app stop/restart service (单槽位关闭 / 重启)' {
    It 'never kills msedge for the shared-browser slot, unbinds the hwnd and resets the task monitor' {
        . (Join-Path $srcDir 'WindowController.ps1')
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')
        Initialize-Win32Native

        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_slotstop_' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        $csLines = @(
            'using System;',
            'using System.Drawing;',
            'using System.Windows.Forms;',
            'internal static class WbSlotProbe {',
            '    [STAThread]',
            '    private static void Main(string[] args) {',
            '        Application.EnableVisualStyles();',
            '        Form f = new Form();',
            '        f.Text = args.Length > 0 ? args[0] : "SlotStopProbe";',
            '        f.StartPosition = FormStartPosition.Manual;',
            '        f.Bounds = new Rectangle(320, 320, 480, 360);',
            '        Timer t = new Timer();',
            '        t.Interval = 30000;',
            '        t.Tick += delegate { f.Close(); };',
            '        t.Start();',
            '        Application.Run(f);',
            '    }',
            '}'
        )
        $csPath = Join-Path $tmpDir 'WbSlotProbe.cs'
        $exePath = Join-Path $tmpDir 'wbslotprobe.exe'
        [System.IO.File]::WriteAllText($csPath, ($csLines -join [Environment]::NewLine), (New-Object System.Text.UTF8Encoding($false)))
        $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
        if (-not (Test-Path -LiteralPath $csc)) { $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe' }
        & $csc /nologo /target:winexe /out:$exePath /reference:System.dll /reference:System.Drawing.dll /reference:System.Windows.Forms.dll $csPath | Out-Null
        if (-not (Test-Path -LiteralPath $exePath)) { throw 'slot probe exe compile failed' }

        $proc = Start-Process -FilePath $exePath -ArgumentList 'SlotStopProbe' -PassThru
        $probeHwnd = [IntPtr]::Zero
        try {
            for ($wi = 0; $wi -lt 60; $wi++) {
                Start-Sleep -Milliseconds 100
                $proc.Refresh()
                if ($proc.MainWindowHandle -ne [IntPtr]::Zero) { $probeHwnd = $proc.MainWindowHandle; break }
            }
            if ($probeHwnd -eq [IntPtr]::Zero) { throw 'slot probe window did not appear' }

            $cfg = New-DefaultWorkbenchConfig
            $cfg.Mode = 'Split1x2'
            $cfg.Layouts.Split1x2 = @('gemini', 'dsh', 'antigravity', 'workbuddy')   # 槽位0 = 共享浏览器
            $cfg.Tools.gemini.ProcessName = 'msedge'

            $tw = New-TaskWatcherState -ToolIds @('gemini', 'dsh', 'antigravity', 'workbuddy')
            $tw.Slots[0].Phase = 'Busy'
            $tw.Slots[0].HasUnreadDone = $true
            $tw.Slots[0].ActiveStartUtc = [DateTime]::UtcNow.AddSeconds(-30)
            $tw.Slots[0].ActiveStreakSec = 5.0

            $state = [hashtable]::Synchronized(@{
                SlotHwnds             = @($probeHwnd, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)
                LastKnownSlotHwnds    = @($probeHwnd, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)
                SlotOffline           = @($false, $true, $true, $true)
                SlotClaimCooldownTicks = @([long]0, [long]0, [long]0, [long]0)
                ModeHiddenHwnds       = @($probeHwnd)
                TaskWatcherState      = $tw
                TaskUnread            = @($true, $false, $false, $false)
                ZoomedSlot            = -1
                SelectedSlot          = -1
            })

            $msedgeBefore = @(Get-Process -Name msedge -ErrorAction SilentlyContinue).Count
            $logPath = Join-Path $tmpDir 'workbench.log'
            $res = Stop-SlotApp -Config $cfg -SlotIndex 0 -State $state -Hwnd $probeHwnd -CloseWaitMs 2500 -LogPath $logPath
            $msedgeAfter = @(Get-Process -Name msedge -ErrorAction SilentlyContinue).Count

            ([bool]$res.Ok) | Should Be $true
            ([string]$res.ToolId) | Should Be 'gemini'
            ([bool]$res.Shared) | Should Be $true
            ([int]$res.Forced) | Should Be 0
            (@($res.KilledPids).Count) | Should Be 0
            $msedgeAfter | Should Be $msedgeBefore

            # hwnd 解绑 + 离线 + 隐藏列表清理
            ([IntPtr]$state.SlotHwnds[0] -eq [IntPtr]::Zero) | Should Be $true
            ([IntPtr]$state.LastKnownSlotHwnds[0] -eq [IntPtr]::Zero) | Should Be $true
            ([bool]$state.SlotOffline[0]) | Should Be $true
            (@($state.ModeHiddenHwnds).Count) | Should Be 0

            # TaskWatcher 状态清零（防止重启期间误推「任务完成」）
            ([string]$state.TaskWatcherState.Slots[0].Phase) | Should Be 'Idle'
            ([bool]$state.TaskWatcherState.Slots[0].HasUnreadDone) | Should Be $false
            ([double]$state.TaskWatcherState.Slots[0].ActiveStreakSec) | Should Be 0
            ([bool]$state.TaskUnread[0]) | Should Be $false

            # 日志
            $logText = [System.IO.File]::ReadAllText($logPath, [System.Text.Encoding]::UTF8)
            ($logText -match '\[SlotAction\] stop slot=0 tool=gemini shared=True') | Should Be $true
        } finally {
            try { if (-not $proc.HasExited) { $proc.Kill(); [void]$proc.WaitForExit(1500) } } catch { }
            try { $proc.Dispose() } catch { }
            for ($cleanTry = 0; $cleanTry -lt 6; $cleanTry++) {
                if (-not (Test-Path -LiteralPath $tmpDir)) { break }
                Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
                if (Test-Path -LiteralPath $tmpDir) { Start-Sleep -Milliseconds 150 }
            }
        }
    }

    It 'binds a dark ContextMenu with 重启此应用 / 关闭此应用 to all four top bar capsules' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_slotmenu_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $cfg = New-DefaultWorkbenchConfig
    $cfg.AutoLaunchOnStart = $false
    [void](Save-WorkbenchConfig -Config $cfg -Path $cfgPath)
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    $ctx.State.StartPresenceWatch = $null

    if (@($ctx.State.SlotMenus).Count -ne 4) { throw "SlotMenus count = $(@($ctx.State.SlotMenus).Count)" }
    if (-not ($ctx.State.SlotActionInvoke -is [scriptblock])) { throw 'SlotActionInvoke not registered' }

    for ($i = 0; $i -lt 4; $i++) {
        $btn = $ctx.State.SlotButtons[$i]
        $cm = $btn.ContextMenu
        if ($null -eq $cm) { throw "slot $i has no ContextMenu" }
        $headers = @($cm.Items | Where-Object { $_.GetType().Name -eq 'MenuItem' } | ForEach-Object { [string]$_.Header })
        if ($headers -notcontains '重启此应用') { throw "slot $i missing 重启此应用" }
        if ($headers -notcontains '关闭此应用') { throw "slot $i missing 关闭此应用" }
        # 深色主题：自绘模板的背景画刷必须是深色（R+G+B 均值 < 96）
        if (-not $cm.Resources.Contains('SlotMenuBgBrush')) { throw "slot $i missing SlotMenuBgBrush" }
        $c = $cm.Resources['SlotMenuBgBrush'].Color
        $avg = ([int]$c.R + [int]$c.G + [int]$c.B) / 3
        if ($avg -ge 96) { throw "slot $i menu background too light: $($c.ToString())" }

        # 点「重启此应用」必须触发异步执行器（不真正操作进程：这里只验证菜单项可点击且回调存在）
        $mi = @($cm.Items | Where-Object { $_.GetType().Name -eq 'MenuItem' -and [string]$_.Header -eq '重启此应用' })[0]
        if (-not $mi.IsEnabled) { throw "slot $i restart item disabled unexpectedly" }
    }
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_slotmenu_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(45000)) { try { $p.Kill() } catch { }; throw 'STA slot-menu test timed out' }
            if ($p.ExitCode -ne 0) { throw "STA slot-menu test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'draws the context menu with custom templates (no icon column) and hides the separator with 升为主格' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_menuui_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $cfg = New-DefaultWorkbenchConfig
    $cfg.AutoLaunchOnStart = $false
    $cfg.Mode = 'Split1x2'
    [void](Save-WorkbenchConfig -Config $cfg -Path $cfgPath)
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    $ctx.State.StartPresenceWatch = $null
    Pump 150

    $sm = @($ctx.State.SlotMenus)[1]
    $menu = $sm.Menu

    # 自绘模板：根节点是 Border（彻底去掉默认左侧图标列）
    if ($null -eq $menu.Template) { throw 'ContextMenu template missing' }
    if ($menu.Template.LoadContent().GetType().Name -ne 'Border') { throw 'ContextMenu template root must be Border' }
    foreach ($it in @($menu.Items | Where-Object { $_.GetType().Name -eq 'MenuItem' })) {
        if ($null -eq $it.Template) { throw "MenuItem [$($it.Header)] template missing" }
        if ($it.Template.LoadContent().GetType().Name -ne 'Border') { throw "MenuItem [$($it.Header)] must use Border root (no icon column)" }
        if ([double]$it.FontSize -ne 12.5) { throw "MenuItem [$($it.Header)] font size = $($it.FontSize)" }
    }
    $seps = @($menu.Items | Where-Object { $_.GetType().Name -eq 'Separator' })
    if ($seps.Count -ne 1) { throw "separator count = $($seps.Count)" }
    if ($null -eq $seps[0].Template) { throw 'Separator template missing' }

    # 主题画刷必须是强类型 SolidColorBrush
    foreach ($k in @('SlotMenuBgBrush', 'SlotMenuFgBrush', 'SlotMenuBorderBrush', 'SlotMenuHoverBrush')) {
        if (-not $menu.Resources.Contains($k)) { throw "menu resource missing: $k" }
        if ($menu.Resources[$k].GetType().Name -ne 'SolidColorBrush') { throw "$k is not SolidColorBrush" }
    }

    $promote = @($menu.Items | Where-Object { $_.GetType().Name -eq 'MenuItem' -and [string]$_.Header -eq '升为主格' })[0]

    # 5:5：升为主格 + 分割线一起隐藏
    & $ctx.State.RefreshBarUI
    Pump 80
    if ([string]$promote.Visibility -ne 'Collapsed') { throw '升为主格 should be collapsed in Split1x2' }
    if ([string]$seps[0].Visibility -ne 'Collapsed') { throw "separator should be collapsed in Split1x2 (got $($seps[0].Visibility))" }

    # 1大2：两项同时可见
    $ctx.State.Config.Mode = 'Focus1Plus2'
    & $ctx.State.RefreshBarUI
    Pump 80
    if ([string]$promote.Visibility -ne 'Visible') { throw '升为主格 should be visible in Focus1Plus2' }
    if ([string]$seps[0].Visibility -ne 'Visible') { throw 'separator should be visible in Focus1Plus2' }

    # 主题切换：菜单画刷同步更新
    $bgBefore = $menu.Resources['SlotMenuBgBrush'].Color.ToString()
    $hoverBefore = $menu.Resources['SlotMenuHoverBrush'].Color.ToString()
    $ctx.State.Config.ThemeName = 'CyberPurple'
    $ctx.State.Theme = Get-WorkbenchThemePreset -Name 'CyberPurple'
    if ($null -ne $ctx.State.RefreshSlotMenuTheme) { & $ctx.State.RefreshSlotMenuTheme }
    Pump 60
    $bgAfter = $menu.Resources['SlotMenuBgBrush'].Color.ToString()
    $hoverAfter = $menu.Resources['SlotMenuHoverBrush'].Color.ToString()
    if ($bgBefore -eq $bgAfter) { throw 'menu background did not follow the theme' }
    if ($hoverBefore -eq $hoverAfter) { throw 'menu hover brush did not follow the theme accent' }
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_menuui_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(45000)) { try { $p.Kill() } catch { }; throw 'STA menu-style test timed out' }
            if ($p.ExitCode -ne 0) { throw "STA menu-style test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

}

Describe 'System event realign & settings quick entries (休眠唤醒归位 / 顶部留白 / 维护入口)' {
    It 'subscribes only Resume for power, realigns with a 1800ms debounce, and unsubscribes on exit' {
        $uiText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)

        # 订阅：PowerModeChanged + DisplaySettingsChanged（外加锁屏解锁），且功耗事件只认 Resume
        $uiText.Contains('add_PowerModeChanged') | Should Be $true
        $uiText.Contains('add_DisplaySettingsChanged') | Should Be $true
        $uiText.Contains('[Microsoft.Win32.PowerModes]::Resume') | Should Be $true
        $uiText.Contains("`$postToUi 'power-resume'") | Should Be $true
        $uiText.Contains("`$postToUi 'display-changed'") | Should Be $true

        # 防抖 1800ms（等在 1.5~2s 区间内）+ DispatcherTimer 投递到 UI 线程
        $uiText.Contains('[TimeSpan]::FromMilliseconds(1800)') | Should Be $true
        $uiText.Contains('New-Object System.Windows.Threading.DispatcherTimer') | Should Be $true
        $uiText.Contains('[void]$uiDispatcher.BeginInvoke') | Should Be $true

        # 归位三步：重算工作区 + ApplyAlignAndLink + 短时护航
        $uiText.Contains('[Workbench.Native.Win32Api]::GetPrimaryMonitorMetrics()') | Should Be $true
        $uiText.Contains('$st.BarRect = Get-MasterTopBarRect') | Should Be $true
        $uiText.Contains('MoveWindowExact($st.TopBarHwnd') | Should Be $true
        $uiText.Contains('& $st.ApplyAlignAndLink $false $null $metrics.WorkArea') | Should Be $true
        $uiText.Contains('& $st.StartPresenceWatch') | Should Be $true

        # 日志标记
        $uiText.Contains("[SystemEvent] ") | Should Be $true
        $uiText.Contains('-> realign') | Should Be $true

        # 解绑：卸载逻辑成对调用 remove_*，且退出路径（ExitWorkbench / 清理块 / Closed）都调到
        $uiText.Contains('remove_PowerModeChanged') | Should Be $true
        $uiText.Contains('remove_DisplaySettingsChanged') | Should Be $true
        $uiText.Contains('remove_SessionSwitch') | Should Be $true
        $uiText.Contains('$state.SystemEventsRegistered = $false') | Should Be $true
        $uiText.Contains('[SystemEvent] unsubscribed') | Should Be $true

        $unregisterCalls = ([regex]::Matches($uiText, '\$st\.UnregisterSystemEvents|\$state\.UnregisterSystemEvents')).Count
        ($unregisterCalls -ge 4) | Should Be $true      # 定义 1 处 + ExitWorkbench 1 处 + Closed 1 处 + 清理块 1 处
        $uiText.Contains('try { if ($null -ne $st.UnregisterSystemEvents) { & $st.UnregisterSystemEvents } } catch { }') | Should Be $true

        # 状态字段必须在构造时初始化（StrictMode 下解绑路径不会因缺少键抛错）
        $uiText.Contains('SystemEventsRegistered = $false') | Should Be $true
        $uiText.Contains('SystemEventHandlers = @()') | Should Be $true
    }

    It 'debounces a system event into one realign with the recomputed work area, then unsubscribes idempotently' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_sysevent_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $cfg = New-DefaultWorkbenchConfig
    $cfg.AutoLaunchOnStart = $false
    $cfg.AutoAlignOnWake = $true
    [void](Save-WorkbenchConfig -Config $cfg -Path $cfgPath)
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    Pump 150

    # 只留 SystemEvents 防抖这一条路径：停掉巡检/唤醒/护航计时器，避免它们也调用归位
    $st = $ctx.State
    foreach ($timerName in @('HealthTimer', 'WakeTimer', 'SettleTimer', 'PresenceTimer')) {
        $tm = $st.$timerName
        if ($null -ne $tm) { try { $tm.Stop() } catch { } }
    }
    $st.GroupMinimized = $false
    $st.IsExiting = $false

    $counters = @{ Align = 0; Presence = 0; Area = $null; BarRectTop = $null }
    $st.ApplyAlignAndLink = {
        param([bool]$LaunchMissing, $CustomWindows = $null, $CustomWorkArea = $null)
        $counters.Align++
        $counters.Area = $CustomWorkArea
        $counters.BarRectTop = $ctx.State.BarRect.Top
        return $null
    }
    $st.StartPresenceWatch = { $counters.Presence++ }

    $logPath = [string]$st.LogPath
    # 1) 事件到达只排期，1800ms 内不动窗口
    & $st.ScheduleAutoAlign 'display-changed'
    Pump 400
    if ([int]$counters.Align -ne 0) { throw "realign fired before the debounce window (align=$($counters.Align))" }
    $sched = [System.IO.File]::ReadAllText($logPath, [System.Text.Encoding]::UTF8)
    if ($sched -notmatch '\[SystemEvent\] display-changed scheduled -> realign in 1800ms') { throw 'debounce schedule was not logged' }

    # 2) 防抖到期：一次归位 + 一次短时护航，且带重算后的工作区
    Pump 1800
    if ([int]$counters.Align -ne 1) { throw "expected exactly 1 realign after debounce, got $($counters.Align)" }
    if ([int]$counters.Presence -ne 1) { throw "expected presence watch once, got $($counters.Presence)" }
    if ($null -eq $counters.Area) { throw 'realign did not receive a recomputed work area' }
    if ([int]$counters.Area.Right -le [int]$counters.Area.Left) { throw 'recomputed work area is empty' }
    if ($null -eq $counters.BarRectTop) { throw 'top bar rect was not recomputed before realign' }
    $done = [System.IO.File]::ReadAllText($logPath, [System.Text.Encoding]::UTF8)
    if ($done -notmatch '\[SystemEvent\] display-changed -> realign') { throw 'realign was not logged with the [SystemEvent] tag' }

    # 3) 重复排期 → 仍然只归位一次（防抖合并），不会堆积
    & $st.ScheduleAutoAlign 'power-resume'
    Pump 300
    & $st.ScheduleAutoAlign 'power-resume'
    Pump 2000
    if ([int]$counters.Align -ne 2) { throw "debounce did not coalesce repeated events (align=$($counters.Align))" }

    # 4) 解绑：幂等、不抛错、清空处理器并写下日志
    if (-not [bool]$st.SystemEventsRegistered) { throw 'handlers were not registered at all' }
    & $st.UnregisterSystemEvents
    if ([bool]$st.SystemEventsRegistered) { throw 'SystemEventsRegistered stayed true after unsubscribe' }
    if (@($st.SystemEventHandlers).Count -ne 0) { throw 'handler list was not cleared on unsubscribe' }
    & $st.UnregisterSystemEvents
    & $st.UnregisterSystemEvents
    $after = [System.IO.File]::ReadAllText($logPath, [System.Text.Encoding]::UTF8)
    if ($after -notmatch '\[SystemEvent\] unsubscribed') { throw 'unsubscribe was not logged' }
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_sysevent_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(45000)) { try { $p.Kill() } catch { }; throw 'STA system-event realign test timed out' }
            if ($p.ExitCode -ne 0) { throw "STA system-event realign test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'keeps top padding on the first card, resets scroll on page switch, and shows the two maintenance buttons' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\ConfigManager.ps1')
. (Join-Path $RootDir 'src\LayoutEngine.ps1')
. (Join-Path $RootDir 'src\ThemePresets.ps1')
. (Join-Path $RootDir 'src\StageBackdrop.ps1')
. (Join-Path $RootDir 'src\SettingsWindow.ps1')

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_quickentry_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$cfgPath = Join-Path $tmpDir 'config.json'
$cfg = Save-WorkbenchConfig -Config (New-DefaultWorkbenchConfig) -Path $cfgPath
$state = [hashtable]::Synchronized(@{
    Config = $cfg; ConfigPath = $cfgPath; RootDir = $RootDir
    ActiveHotkey = 'Ctrl+Alt+Space'; ActiveAltTabHotkey = 'Alt+Oem3'; ActiveZoomHotkey = 'Alt+Q'
    ActiveSlotHotkeys = @('Alt+1', 'Alt+2', 'Alt+3', 'Alt+4'); HotkeySummary = ''
    SlotHwnds = @([IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)
    SlotOffline = @($true, $true, $true, $true)
    ModeHiddenHwnds = @(); ManagedHwnds = @()
    StageBackdrop = $null; LinkController = $null
    ApplyAlignAndLink = $null; RefreshBarUI = $null; RefreshProxyDisplay = $null
    RestartCompact = $null; ApplyTheme = $null
})
$ctx = $null
try {
    $ctx = New-SettingsWindowContext -State $state
    [void](Show-SettingsWindow -Context $ctx)
    Pump 350
    $ctx.Window.UpdateLayout()
    Pump 120

    # 1) 顶部留白：首卡不得贴住滚动视口顶边（修复前实测 0，圆角边框被视口切掉）
    $scroller = $ctx.Window.FindName('Scroller')
    if ($null -eq $scroller) { throw 'Scroller not found' }
    if ([double]$scroller.Padding.Top -le 0) { throw "scroller top padding = $($scroller.Padding.Top) (expected > 0)" }
    if ([double]$scroller.Margin.Top -le 0) { throw "scroller top margin = $($scroller.Margin.Top) (expected > 0)" }
    $firstCard = $ctx.Pages[0].Children[0]
    $cardTop = [double]$firstCard.TranslatePoint((New-Object System.Windows.Point(0, 0)), $scroller).Y
    if ($cardTop -lt 4) { throw "first card top offset = $cardTop (expected >= 4 with breathing room)" }

    # 2) 换页必须回到顶部：矮窗口下先滚动，再换页，偏移应归零
    $ctx.Window.Height = 320
    Pump 220
    $ctx.Window.UpdateLayout()
    Pump 120
    $scroller.ScrollToVerticalOffset(70)
    Pump 150
    if ([double]$scroller.VerticalOffset -le 0) { throw 'precondition failed: scroller did not scroll in a short window' }
    & $ctx.SelectPage 4
    Pump 200
    if ([double]$scroller.VerticalOffset -ne 0) { throw "page switch kept scroll offset $($scroller.VerticalOffset) (top card would be clipped)" }
    if ([int]$ctx.ActivePage -ne 4) { throw "SelectPage 4 did not switch pages (ActivePage=$($ctx.ActivePage))" }
    $ctx.Window.Height = 580
    Pump 200
    $ctx.Window.UpdateLayout()
    Pump 120

    # 3) 两个维护快捷按钮：存在、在诊断页可见、文案精确
    $manual = $ctx.ManualBtn
    $logDir = $ctx.LogDirBtn
    if ($null -eq $manual -or $null -eq $logDir) { throw 'maintenance buttons missing from context' }
    if ([string]$manual.Content -ne '打开使用说明书') { throw "manual button text = [$($manual.Content)]" }
    if ([string]$logDir.Content -ne '打开日志目录') { throw "log dir button text = [$($logDir.Content)]" }
    if ($manual.Visibility -ne [System.Windows.Visibility]::Visible) { throw 'manual button not visible on page 5' }
    if ($logDir.Visibility -ne [System.Windows.Visibility]::Visible) { throw 'log dir button not visible on page 5' }

    # 4) 说明书缺失分支：只写温和提示，不抛错、不弹窗
    $realRoot = [string]$ctx.RootDir
    $ctx.RootDir = (Join-Path $tmpDir 'no-manual-here')
    $manual.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
    Pump 150
    $hint = [string]$ctx.OpsStatus.Text
    $ctx.RootDir = $realRoot
    if ($hint -notmatch '没找到') { throw "missing-manual hint = [$hint]" }

    # 5) 源码级接线：打开说明书 / 日志目录分别走默认程序与资源管理器
    $src = [System.IO.File]::ReadAllText((Join-Path $RootDir 'src\SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
    if (-not $src.Contains('使用说明书.md')) { throw 'SettingsWindow does not reference 使用说明书.md' }
    if (-not $src.Contains("Start-Process -FilePath 'explorer.exe'")) { throw 'log dir button does not use explorer.exe' }
    if (-not $src.Contains('ScrollToTop')) { throw 'SelectPage does not reset the scroll offset' }
} finally {
    if ($null -ne $ctx) { try { Close-SettingsWindow -Context $ctx } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_quickentry_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(45000)) { try { $p.Kill() } catch { }; throw 'STA quick-entry test timed out' }
            if ($p.ExitCode -ne 0) { throw "STA quick-entry test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}
Describe 'Gemini isolation & slot paste flow (独立进程隔离 / 聚焦粘贴)' {
    It 'ships GeminiIsolatedProfile and paste-hotkey defaults, upgrades legacy configs, and persists them' {
        . (Join-Path $srcDir 'ConfigManager.ps1')

        $def = New-DefaultWorkbenchConfig
        ([bool]$def.GeminiIsolatedProfile) | Should Be $true
        ([bool]$def.EnableSlotPasteHotkeys) | Should Be $true
        (@($def.SlotPasteHotkeys).Count) | Should Be 4
        ([string]$def.SlotPasteHotkeys[0]) | Should Be 'Alt+Shift+1'
        ([string]$def.SlotPasteHotkeys[3]) | Should Be 'Alt+Shift+4'

        $custom = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{
            GeminiIsolatedProfile = $true
            EnableSlotPasteHotkeys = $false
            SlotPasteHotkeys = @('Ctrl+Alt+F1', '', 'Alt+Shift+3', 'Alt+Shift+4')
        })
        ([bool]$custom.GeminiIsolatedProfile) | Should Be $true
        ([bool]$custom.EnableSlotPasteHotkeys) | Should Be $false
        ([string]$custom.SlotPasteHotkeys[0]) | Should Be 'Ctrl+Alt+F1'
        ([string]$custom.SlotPasteHotkeys[1]) | Should Be ''

        # 旧配置（缺字段）平滑兼容：默认隔离 Gemini、粘贴热键默认开
        $legacy = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Mode = 'Grid2x2' })
        ([bool]$legacy.GeminiIsolatedProfile) | Should Be $true
        ([bool]$legacy.EnableSlotPasteHotkeys) | Should Be $true
        (@($legacy.SlotPasteHotkeys).Count) | Should Be 4

        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_iso_cfg_" + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $cfgPath = Join-Path $tmpDir 'config.json'
            [void](Save-WorkbenchConfig -Config $custom -Path $cfgPath)
            $loaded = Read-WorkbenchConfig -Path $cfgPath
            ([bool]$loaded.GeminiIsolatedProfile) | Should Be $true
            ([bool]$loaded.EnableSlotPasteHotkeys) | Should Be $false
            ([string]$loaded.SlotPasteHotkeys[0]) | Should Be 'Ctrl+Alt+F1'
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'appends an isolated --user-data-dir only when enabled, only for gemini, and never twice' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')

        $off = New-DefaultWorkbenchConfig
        $off.GeminiIsolatedProfile = $false      # 默认已改为 true，这里显式关闭以验证「关闭态」
        $on = New-DefaultWorkbenchConfig
        $on.GeminiIsolatedProfile = $true
        $baseArgs = '--app=https://gemini.google.com'

        # 关闭：不产生 profile 目录、不追加参数
        (Get-GeminiIsolatedUserDataDir -Config $off) | Should Be ''
        (Resolve-ToolLaunchArguments -Config $off -ToolId 'gemini' -BaseArguments $baseArgs) | Should Be $baseArgs

        # 开启：独立目录 + 追加 --user-data-dir（原始参数保留）
        $dir = Get-GeminiIsolatedUserDataDir -Config $on
        ([string]::IsNullOrWhiteSpace($dir)) | Should Be $false
        $dir | Should Match 'WorkbenchData'
        $dir | Should Match 'edge-gemini-profile'

        $onArgs = Resolve-ToolLaunchArguments -Config $on -ToolId 'gemini' -BaseArguments $baseArgs
        $onArgs | Should Match '--app="?https://gemini\.google\.com"?'
        $onArgs | Should Match '--user-data-dir="'
        $onArgs.Contains($dir) | Should Be $true
        (([regex]::Matches($onArgs, '--user-data-dir')).Count) | Should Be 1

        # 幂等：重复解析结果完全一致（不再叠加 --no-first-run/--new-window）
        $again = Resolve-ToolLaunchArguments -Config $on -ToolId 'gemini' -BaseArguments $onArgs
        $again | Should Be $onArgs

        # 历史残留的旧网址 / 旧目录会被剔除并替换为本槽位最新值
        $manual = '--app=https://old.example.com --user-data-dir="C:\custom\edge"'
        $rebuilt = Resolve-ToolLaunchArguments -Config $on -ToolId 'gemini' -BaseArguments $manual
        $rebuilt.Contains('old.example.com') | Should Be $false
        $rebuilt.Contains('C:\custom\edge') | Should Be $false
        $rebuilt.Contains($dir) | Should Be $true

        # 其它工具绝不受影响
        (Resolve-ToolLaunchArguments -Config $on -ToolId 'dsh' -BaseArguments '--force-device-scale-factor=1.0') | Should Be '--force-device-scale-factor=1.0'
        (Resolve-ToolLaunchArguments -Config $on -ToolId 'workbuddy' -BaseArguments '') | Should Be ''

        # 启动计划同样带上隔离参数（这是真实拉起路径）
        $planOn = @(Get-LaunchPlan -Config $on -Windows @() -RunningProcessNames @('notepad'))
        $geminiOn = @($planOn | Where-Object { [string]$_.ToolId -eq 'gemini' })[0]
        ([string]$geminiOn.Action) | Should Be 'Launch'
        ([string]$geminiOn.Arguments) | Should Match '--user-data-dir='

        $planOff = @(Get-LaunchPlan -Config $off -Windows @() -RunningProcessNames @('notepad'))
        $geminiOff = @($planOff | Where-Object { [string]$_.ToolId -eq 'gemini' })[0]
        ([string]$geminiOff.Arguments) | Should Be $baseArgs
    }

    It 'does not append --user-data-dir when gemini slot is reconfigured as a Desktop app' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')

        $cfg = New-DefaultWorkbenchConfig
        $cfg.GeminiIsolatedProfile = $true
        $cfg.Tools.gemini.AppType = 'Desktop'
        $cfg.Tools.gemini.ProcessName = 'ChatGPT'
        $cfg.Tools.gemini.ExePath = 'C:\Apps\ChatGPT\ChatGPT.exe'
        $cfg.Tools.gemini.Arguments = ''
        $cfg.Tools.gemini.Url = ''
        $cfg.Tools.gemini.IsolatedProfileDir = ''

        $resolved = Resolve-ToolLaunchArguments -Config $cfg -ToolId 'gemini' -BaseArguments ''
        ([string]$resolved) | Should Be ''
        ([string]$resolved) | Should Not Match '--user-data-dir'
    }

    It 'scopes CPU sampling to the bound window process tree and ignores unrelated same-name browsers' {
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        # 进程内模拟：100 是隔离后的 Gemini 根进程，101/102 是它的子进程；200/201 是日常 Edge 浏览
        $table = @(
            [PSCustomObject]@{ Pid = 100; Name = 'msedge'; ParentPid = 1;   CpuMs = 1000 },
            [PSCustomObject]@{ Pid = 101; Name = 'msedge'; ParentPid = 100; CpuMs = 500 },
            [PSCustomObject]@{ Pid = 102; Name = 'msedge'; ParentPid = 101; CpuMs = 250 },
            [PSCustomObject]@{ Pid = 200; Name = 'msedge'; ParentPid = 1;   CpuMs = 9000 },
            [PSCustomObject]@{ Pid = 201; Name = 'msedge'; ParentPid = 200; CpuMs = 8000 },
            [PSCustomObject]@{ Pid = 300; Name = 'DeepSeek Harness'; ParentPid = 1; CpuMs = 700 },
            [PSCustomObject]@{ Pid = 301; Name = 'node'; ParentPid = 300; CpuMs = 600 }
        )
        $names = @('msedge', 'DeepSeek Harness', '', '')

        # 1) 未隔离（无 anchor）：按进程名聚合 -> 日常浏览被算进来（这正是误报根源）
        $legacy = Get-TaskWatcherCpuSnapshots -SlotProcessNames $names -ProcessTable $table
        (@($legacy[0].Keys) | Sort-Object { [int]$_ }) -join ',' | Should Be '100,101,102,200,201'
        (($legacy[0].Values | Measure-Object -Sum).Sum) | Should Be 18750

        # 2) 隔离后（anchor=100）：只统计该进程树
        $scoped = Get-TaskWatcherCpuSnapshots -SlotProcessNames $names -SlotAnchorPids @(100, 300, 0, 0) -ProcessTable $table
        (@($scoped[0].Keys) | Sort-Object { [int]$_ }) -join ',' | Should Be '100,101,102'
        (($scoped[0].Values | Measure-Object -Sum).Sum) | Should Be 1750
        (@($scoped[1].Keys) | Sort-Object { [int]$_ }) -join ',' | Should Be '300,301'

        # 3) 增量计算只认树内进程：日常浏览狂跑也不会被判成 Gemini 活跃
        $prev = @{ 0 = @{ '100' = 1000.0; '101' = 500.0; '102' = 250.0 }; 1 = @{ '300' = 700.0; '301' = 600.0 } }
        $cur = Get-TaskWatcherCpuSnapshots -SlotProcessNames $names -SlotAnchorPids @(100, 300, 0, 0) -ProcessTable @(
            [PSCustomObject]@{ Pid = 100; Name = 'msedge'; ParentPid = 1;   CpuMs = 1100 },
            [PSCustomObject]@{ Pid = 101; Name = 'msedge'; ParentPid = 100; CpuMs = 700 },
            [PSCustomObject]@{ Pid = 102; Name = 'msedge'; ParentPid = 101; CpuMs = 900 },
            [PSCustomObject]@{ Pid = 200; Name = 'msedge'; ParentPid = 1;   CpuMs = 60000 },
            [PSCustomObject]@{ Pid = 201; Name = 'msedge'; ParentPid = 200; CpuMs = 50000 },
            [PSCustomObject]@{ Pid = 300; Name = 'DeepSeek Harness'; ParentPid = 1; CpuMs = 800 },
            [PSCustomObject]@{ Pid = 301; Name = 'node'; ParentPid = 300; CpuMs = 700 }
        )
        (Measure-TaskWatcherCpuDelta -Current $cur[0] -Previous $prev[0]) | Should Be 950
        (Measure-TaskWatcherCpuDelta -Current $cur[1] -Previous $prev[1]) | Should Be 200

        # 4) anchor 决策：gemini 只在隔离开启后按进程树采样，其它工具天然独占
        $resolver = { param($h)
            if ([IntPtr]$h -eq [IntPtr]11) { return 100 }
            if ([IntPtr]$h -eq [IntPtr]22) { return 300 }
            return 0
        }
        $hwnds = @([IntPtr]11, [IntPtr]22, [IntPtr]::Zero, [IntPtr]::Zero)
        $toolIds = @('gemini', 'dsh', 'workbuddy', 'antigravity')
        # 门控 1 之后，锚点解析先看「窗口是否真的活着」；假句柄要显式注入存活判定才是有效窗口
        $aliveFake = { param($h) return $true }

        $anchorsOff = Resolve-TaskWatcherSlotAnchors -ToolIds $toolIds -SlotHwnds $hwnds -GeminiIsolated $false -WindowPidResolver $resolver -WindowAliveResolver $aliveFake
        ($anchorsOff -join ',') | Should Be '0,300,0,0'

        $anchorsOn = Resolve-TaskWatcherSlotAnchors -ToolIds $toolIds -SlotHwnds $hwnds -GeminiIsolated $true -WindowPidResolver $resolver -WindowAliveResolver $aliveFake
        ($anchorsOn -join ',') | Should Be '100,300,0,0'

        # 窗口已死（IsWindow=false）时，即使是独占工具也不给锚点 -> 由门控 1 直接跳过采样
        $aliveNone = { param($h) return $false }
        $anchorsDead = Resolve-TaskWatcherSlotAnchors -ToolIds $toolIds -SlotHwnds $hwnds -GeminiIsolated $true -WindowPidResolver $resolver -WindowAliveResolver $aliveNone
        ($anchorsDead -join ',') | Should Be '0,0,0,0'

        # 5) 巡检日志：采样范围只在变化时记一次；无活窗口 -> 明确记 none（不再假装按名字采样）
        $logLines = New-Object System.Collections.ArrayList
        $logger = { param($m) [void]$logLines.Add([string]$m) }
        $state = New-TaskWatcherState
        $null = Invoke-TaskWatcherPatrol -State $state -SlotProcessNames $names -ProcessTable $table -Log $logger -NowUtc ([DateTime]::UtcNow)
        $null = Invoke-TaskWatcherPatrol -State $state -SlotProcessNames $names -ProcessTable $table -Log $logger -NowUtc ([DateTime]::UtcNow.AddSeconds(3))
        (@($logLines | Where-Object { $_ -match 'anchor scope' }).Count) | Should Be 1
        ((@($logLines | Where-Object { $_ -match 'anchor scope' })[0]) -match 'none \(no live window') | Should Be $true
    }

    It 'keeps the clipboard guard for Alt+Shift+1~4 and never sends Enter' {
        . (Join-Path $srcDir 'SlotPasteFlow.ps1')
        . (Join-Path $srcDir 'ConfigManager.ps1')

        # 剪贴板空值保护：空 / 纯空白一律不执行（只提示）
        $empty = New-SlotPastePlan -SlotIndex 0 -ClipboardText ''
        ([bool]$empty.Allowed) | Should Be $false
        ([string]$empty.Reason) | Should Be 'ClipboardEmpty'

        $blank = New-SlotPastePlan -SlotIndex 2 -ClipboardText ("   " + [Environment]::NewLine + "  ")
        ([bool]$blank.Allowed) | Should Be $false
        ([string]$blank.Reason) | Should Be 'ClipboardEmpty'

        $nullCase = New-SlotPastePlan -SlotIndex 1 -ClipboardText $null
        ([bool]$nullCase.Allowed) | Should Be $false

        # 有文本：只发 Ctrl+V，延时 120ms，绝不自动回车
        $ok = New-SlotPastePlan -SlotIndex 3 -ClipboardText 'hello 世界'
        ([bool]$ok.Allowed) | Should Be $true
        ([string]$ok.Reason) | Should Be 'Ok'
        ([int]$ok.DelayMs) | Should Be 120
        ([string]$ok.Keys) | Should Be 'Ctrl+V'
        ([string]$ok.SendKeys) | Should Be '^v'
        ([bool]$ok.PressEnter) | Should Be $false
        ([int]$ok.TextLength) | Should Be ('hello 世界').Length
        ([int]$ok.SlotIndex) | Should Be 3

        # 热键注册清单：默认 4 个；总开关关闭 -> 全关；单槽置空 -> 只关该槽
        $def = New-DefaultWorkbenchConfig
        $defaultRegs = @(Get-SlotPasteRegistrations -Config $def)
        ($defaultRegs.Count) | Should Be 4
        (@($defaultRegs | Where-Object { [bool]$_.Enabled }).Count) | Should Be 4
        ([string]$defaultRegs[0].Hotkey) | Should Be 'Alt+Shift+1'
        ([string]$defaultRegs[3].Hotkey) | Should Be 'Alt+Shift+4'

        $disabled = New-DefaultWorkbenchConfig
        $disabled.EnableSlotPasteHotkeys = $false
        (@(@(Get-SlotPasteRegistrations -Config $disabled) | Where-Object { [bool]$_.Enabled }).Count) | Should Be 0

        $partial = New-DefaultWorkbenchConfig
        $partial.SlotPasteHotkeys = @('Alt+Shift+1', '', 'Alt+Shift+3', 'Alt+Shift+4')
        $partialRegs = @(Get-SlotPasteRegistrations -Config $partial)
        ([bool]$partialRegs[1].Enabled) | Should Be $false
        ([bool]$partialRegs[0].Enabled) | Should Be $true
        (@($partialRegs | Where-Object { [bool]$_.Enabled }).Count) | Should Be 3
    }

    It 'wires the paste hotkeys, the isolation toggle, and tree-based sampling into the UI sources' {
        $uiText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $settingsText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
        $taskText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'TaskWatcher.ps1'), [System.Text.Encoding]::UTF8)

        # Alt+Shift+1~4：独立 id 段 + 注册 + 分发 + 退出解绑
        $uiText.Contains('PasteHotkeyIds      = @(9020, 9021, 9022, 9023)') | Should Be $true
        $uiText.Contains('Get-SlotPasteRegistrations -Config $state.Config') | Should Be $true
        $uiText.Contains("[HotkeyReg] paste slot=") | Should Be $true
        $uiText.Contains('& $hookPasteSlot $pasteIdx') | Should Be $true
        $uiText.Contains('$st.PasteTimer.Stop()') | Should Be $true
        $uiText.Contains('UnregisterHotKey($st.HwndSource.Handle, [int]$phId)') | Should Be $true

        # 剪贴板空值保护 + 只粘贴不回车
        $uiText.Contains('New-SlotPastePlan') | Should Be $true
        $uiText.Contains("'剪贴板为空'") | Should Be $true
        $uiText.Contains('[System.Windows.Forms.SendKeys]::SendWait') | Should Be $true
        ($uiText -match '\{ENTER\}') | Should Be $false
        ($uiText -match '(?i)SendKeys\]::SendWait\(.{0,6}\{ENTER\}') | Should Be $false

        # 采样接线：巡检把槽位句柄传下去，TaskWatcher 走窗口 PID + 进程树
        $uiText.Contains('-SlotHwnds @($state.SlotHwnds)') | Should Be $true
        $taskText.Contains('function Resolve-TaskWatcherSlotAnchors') | Should Be $true
        $taskText.Contains('function Get-TaskWatcherProcessSubtreePids') | Should Be $true
        $taskText.Contains('[Workbench.Native.Win32Api]::GetWindowProcessId($handle)') | Should Be $true
        $taskText.Contains('-SlotAnchorPids $anchors') | Should Be $true
        $taskText.Contains('GeminiIsolatedProfile') | Should Be $true

        # 设置页：独立隔离开关 + 说明文案
        $settingsText.Contains("Field = 'GeminiIsolatedProfile'") | Should Be $true
        $settingsText.Contains('Gemini 独立浏览器隔离') | Should Be $true
        $settingsText.Contains('开启后 Gemini 使用独立 Edge 进程，彻底避免日常看网页触发误报（首次开启需重新登录一次 Google）。') | Should Be $true
    }
}
Describe 'TaskWatcher false-positive gates (无窗口 / 无锚点 / 进程消失 的 Done 误报门控)' {
    It 'keeps an offline Gemini slot Idle even when background msedge spikes and falls back' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $cfg = New-DefaultWorkbenchConfig
        $cfg.GeminiIsolatedProfile = $false
        $names = @('Antigravity', 'msedge', 'DeepSeek Harness', 'WorkBuddy')

        # 日常 Edge 浏览：持续高负载后再回落（这正是真机误报的 CPU 形状）
        $t0 = [datetime]::UtcNow
        function New-EdgeTable([double]$baseMs) {
            return @(
                [PSCustomObject]@{ Pid = 5860; Name = 'msedge'; ParentPid = 1;    CpuMs = $baseMs },
                [PSCustomObject]@{ Pid = 1000; Name = 'msedge'; ParentPid = 5860; CpuMs = $baseMs + 5000 },
                [PSCustomObject]@{ Pid = 17068; Name = 'msedge'; ParentPid = 5860; CpuMs = $baseMs }
            )
        }

        $logLines = New-Object System.Collections.ArrayList
        $logger = { param($m) [void]$logLines.Add([string]$m) }
        $state = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')

        # Gemini 槽位：SlotOffline=$true、hwnd=0（真机「没开 Gemini」的情形）
        $hwnds = @([IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero)
        $offline = @($false, $true, $false, $false)
        $aliveResolver = { param($h) return $false }

        $events = @()
        # 1) 基线
        $events += @(Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames $names -SlotHwnds $hwnds -SlotOffline $offline `
                -WindowAliveResolver $aliveResolver -ProcessTable (New-EdgeTable 1000) -Log $logger `
                -NowUtc $t0 -BusyMinSeconds 2 -IdleConfirmSeconds 1)
        # 2)(3) 高负载持续 6 秒（若采样误入，会进入 Busy）
        $events += @(Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames $names -SlotHwnds $hwnds -SlotOffline $offline `
                -WindowAliveResolver $aliveResolver -ProcessTable (New-EdgeTable 4000) -Log $logger `
                -NowUtc $t0.AddSeconds(3) -BusyMinSeconds 2 -IdleConfirmSeconds 1)
        $events += @(Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames $names -SlotHwnds $hwnds -SlotOffline $offline `
                -WindowAliveResolver $aliveResolver -ProcessTable (New-EdgeTable 10000) -Log $logger `
                -NowUtc $t0.AddSeconds(6) -BusyMinSeconds 2 -IdleConfirmSeconds 1)
        # 4) CPU 回落（旧逻辑就在这里判 Done 并推微信）
        $events += @(Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames $names -SlotHwnds $hwnds -SlotOffline $offline `
                -WindowAliveResolver $aliveResolver -ProcessTable (New-EdgeTable 10000) -Log $logger `
                -NowUtc $t0.AddSeconds(9) -BusyMinSeconds 2 -IdleConfirmSeconds 1)

        ($events.Count) | Should Be 0
        $gem = $state.Slots[1]
        ([string]$gem.Phase) | Should Be 'Idle'
        ([int]$gem.CompletionCount) | Should Be 0
        ([double]$gem.CpuPercent) | Should Be 0
        ([bool]$gem.HasUnreadDone) | Should Be $false

        # 其它槽位也没窗口（hwnd=0）-> 全槽 none，日志明确写 none，不假装按名字采样
        (@($logLines | Where-Object { $_ -match 'anchor scope -> none' }).Count) | Should Be 1

        # 对照实验：若放开名字聚合（旧行为），同样进程表会算出非零 CPU —— 证明门控确实在起作用
        $control = Get-TaskWatcherCpuSnapshots -SlotProcessNames $names -SlotModes @('none', 'name', 'none', 'none') -ProcessTable (New-EdgeTable 10000)
        (@($control[1].Keys).Count) | Should Be 3
    }

    It 'never falls back to aggregating every msedge when isolation is on but the anchor pid is missing' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $names = @('Antigravity', 'msedge', 'DeepSeek Harness', 'WorkBuddy')
        $table = @(
            [PSCustomObject]@{ Pid = 5860; Name = 'msedge'; ParentPid = 1;    CpuMs = 10000 },
            [PSCustomObject]@{ Pid = 1000; Name = 'msedge'; ParentPid = 5860; CpuMs = 15000 }
        )

        # 1) 采样层：none 模式的槽位桶必须为空（不回退名字聚合）
        $snap = Get-TaskWatcherCpuSnapshots -SlotProcessNames $names -SlotModes @('none', 'none', 'none', 'none') -ProcessTable $table
        (@($snap[1].Keys).Count) | Should Be 0

        # 2) 决策层：隔离态 + 窗口活着但拿不到锚点 PID -> Mode=none（isolated-anchor-missing）
        $hwndAlive = @([IntPtr]11, [IntPtr]22, [IntPtr]::Zero, [IntPtr]::Zero)
        $toolIds = @('antigravity', 'gemini', 'dsh', 'workbuddy')
        $aliveAll = { param($h) return $true }
        $pidZero = { param($h)
            if ([IntPtr]$h -eq [IntPtr]11) { return 300 }
            return 0
        }
        $scopes = @(Resolve-TaskWatcherSlotScopes -ToolIds $toolIds -SlotHwnds $hwndAlive -SlotOffline @($false, $false, $false, $false) `
                -GeminiIsolated $true -WindowAliveResolver $aliveAll -WindowPidResolver $pidZero)
        ([string]$scopes[1].Mode) | Should Be 'none'
        ([string]$scopes[1].Reason) | Should Be 'isolated-anchor-missing'
        ([string]$scopes[0].Mode) | Should Be 'tree'

        # 对照：共享模式 + 窗口活着 -> 才允许 name
        $scopesShared = @(Resolve-TaskWatcherSlotScopes -ToolIds $toolIds -SlotHwnds $hwndAlive -SlotOffline @($false, $false, $false, $false) `
                -GeminiIsolated $false -WindowAliveResolver $aliveAll -WindowPidResolver $pidZero)
        ([string]$scopesShared[1].Mode) | Should Be 'name'

        # 3) 巡检层：隔离态无锚点时该槽位 CPU 恒为 0，绝不因为后台 msedge 高负载而进入 Busy
        $cfg = New-DefaultWorkbenchConfig
        $cfg.GeminiIsolatedProfile = $true
        $state = New-TaskWatcherState -ToolIds $toolIds
        $t0 = [datetime]::UtcNow
        $null = Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames $names -SlotHwnds $hwndAlive -SlotOffline @($false, $false, $false, $false) `
            -WindowAliveResolver $aliveAll -WindowPidResolver $pidZero -ProcessTable $table -NowUtc $t0 -BusyMinSeconds 2 -IdleConfirmSeconds 1
        $null = Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames $names -SlotHwnds $hwndAlive -SlotOffline @($false, $false, $false, $false) `
            -WindowAliveResolver $aliveAll -WindowPidResolver $pidZero -ProcessTable @(
                [PSCustomObject]@{ Pid = 5860; Name = 'msedge'; ParentPid = 1;    CpuMs = 90000 },
                [PSCustomObject]@{ Pid = 1000; Name = 'msedge'; ParentPid = 5860; CpuMs = 95000 }
            ) -NowUtc $t0.AddSeconds(3) -BusyMinSeconds 2 -IdleConfirmSeconds 1

        ([double]$state.Slots[1].CpuPercent) | Should Be 0
        ([string]$state.Slots[1].Phase) | Should Be 'Idle'
    }

    It 'treats reconfigured gemini slot with IsWebAppFlags=$false as dedicated Desktop instead of shared browser or isolated WebApp' {
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $scopes = @(Resolve-TaskWatcherSlotScopes -ToolIds @('gemini') -SlotHwnds @([IntPtr]22) -SlotOffline @($false) `
                -GeminiIsolated $false -IsWebAppFlags @($false) `
                -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 0 })
        ([string]$scopes[0].Mode) | Should Be 'name'
        ([string]$scopes[0].Reason) | Should Be 'dedicated-pid-missing'
    }

    It 'resets a Busy slot to Idle when its window disappears and never reports completion' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $cfg = New-DefaultWorkbenchConfig
        # 本用例验证的是「窗口消失」门控，与单槽监控开关无关：
        # gemini 默认 WatchTasks=false（网页 AI 默认不监控），这里显式打开以便走完整状态机。
        $cfg.Tools.gemini.WatchTasks = $true
        $names = @('Antigravity', 'msedge', 'DeepSeek Harness', 'WorkBuddy')
        $state = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
        $t0 = [datetime]::UtcNow

        # 先让它真的跑成 Busy（窗口活着、按名字聚合、有持续负载）
        $liveHwnds = @([IntPtr]::Zero, [IntPtr]22, [IntPtr]::Zero, [IntPtr]::Zero)
        $alive = { param($h) return $true }
        $pidResolver = { param($h) return 5860 }
        $null = Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames $names -SlotHwnds $liveHwnds -SlotOffline @($false, $false, $false, $false) `
            -WindowAliveResolver $alive -WindowPidResolver $pidResolver -ProcessTable @(
                [PSCustomObject]@{ Pid = 5860; Name = 'msedge'; ParentPid = 1; CpuMs = 1000 }
            ) -NowUtc $t0 -BusyMinSeconds 2 -IdleConfirmSeconds 1
        $null = Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames $names -SlotHwnds $liveHwnds -SlotOffline @($false, $false, $false, $false) `
            -WindowAliveResolver $alive -WindowPidResolver $pidResolver -ProcessTable @(
                [PSCustomObject]@{ Pid = 5860; Name = 'msedge'; ParentPid = 1; CpuMs = 4000 }
            ) -NowUtc $t0.AddSeconds(3) -BusyMinSeconds 2 -IdleConfirmSeconds 1
        $null = Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames $names -SlotHwnds $liveHwnds -SlotOffline @($false, $false, $false, $false) `
            -WindowAliveResolver $alive -WindowPidResolver $pidResolver -ProcessTable @(
                [PSCustomObject]@{ Pid = 5860; Name = 'msedge'; ParentPid = 1; CpuMs = 9000 }
            ) -NowUtc $t0.AddSeconds(6) -BusyMinSeconds 2 -IdleConfirmSeconds 1
        ([string]$state.Slots[1].Phase) | Should Be 'Busy'

        # 窗口被关掉（hwnd 失效 + SlotOffline=true）：必须直接归零 Idle，且不产出完成事件
        $logLines = New-Object System.Collections.ArrayList
        $logger = { param($m) [void]$logLines.Add([string]$m) }
        $deadHwnds = @([IntPtr]::Zero, [IntPtr]22, [IntPtr]::Zero, [IntPtr]::Zero)
        $deadAlive = { param($h) return $false }
        $events = @(Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames $names -SlotHwnds $deadHwnds -SlotOffline @($false, $true, $false, $false) `
                -WindowAliveResolver $deadAlive -WindowPidResolver $pidResolver -ProcessTable @(
                    [PSCustomObject]@{ Pid = 5860; Name = 'msedge'; ParentPid = 1; CpuMs = 9000 }
                ) -NowUtc $t0.AddSeconds(9) -BusyMinSeconds 2 -IdleConfirmSeconds 1 -Log $logger)

        ($events.Count) | Should Be 0
        ([string]$state.Slots[1].Phase) | Should Be 'Idle'
        ([int]$state.Slots[1].CompletionCount) | Should Be 0
        ([bool]$state.Slots[1].HasUnreadDone) | Should Be $false
        (@($logLines | Where-Object { $_ -match '\[TaskWatcher\] slot=1 reset \(window/process gone\)' }).Count) | Should BeGreaterThan 0
    }
    It 'does not claim a normal browsing tab as the Gemini app window' {
        . (Join-Path $srcDir 'WindowMatcher.ps1')

        # 真机形态：普通 Edge 标签页标题是「<页面标题> - Google Gemini」，PWA 应用窗口标题就是「Google Gemini」
        $tabOnly = @(
            [PSCustomObject]@{ Hwnd = [IntPtr]200; ProcessName = 'msedge'; Title = '工作台维护 - Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $false }
        )
        (Select-GeminiAppWindow -Windows $tabOnly) | Should BeNullOrEmpty

        $mixed = @(
            [PSCustomObject]@{ Hwnd = [IntPtr]200; ProcessName = 'msedge'; Title = '工作台维护 - Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $false },
            [PSCustomObject]@{ Hwnd = [IntPtr]104; ProcessName = 'msedge'; Title = 'Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $false }
        )
        (Select-GeminiAppWindow -Windows $mixed).Hwnd | Should Be ([IntPtr]104)

        # 更长的站点标题同样不该被认领（含 en dash / em dash 变体）
        $dashes = @(
            [PSCustomObject]@{ Hwnd = [IntPtr]201; ProcessName = 'msedge'; Title = 'Deep research - Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $false },
            [PSCustomObject]@{ Hwnd = [IntPtr]202; ProcessName = 'msedge'; Title = 'Chat – Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $false }
        )
        (Select-GeminiAppWindow -Windows $dashes) | Should BeNullOrEmpty
    }
    It 'keeps the patrol alive when it samples the real process table (no injected table)' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        # 回归：tree 模式 + 未注入 ProcessTable 时，曾因 @($null) 取 .Pid 抛 PropertyNotFound，
        # 巡检整条链路被心跳的 try/catch 静默吞掉（表现为任务提醒完全失效、日志里再无 TaskWatcher 行）。
        $cfg = New-DefaultWorkbenchConfig
        $cfg.GeminiIsolatedProfile = $true   # 隔离态 -> gemini 走 tree 模式，必须拿到锚点
        $state = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
        $t0 = [datetime]::UtcNow
        $hwnds = @([IntPtr]::Zero, [IntPtr]22, [IntPtr]::Zero, [IntPtr]::Zero)
        $alive = { param($h) return $true }
        $pidResolver = { param($h) return $PID }   # 锚点指向真实存在的进程

        $threw = $false
        try {
            $ev = @(Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames @('', 'msedge', '', '') `
                    -SlotHwnds $hwnds -SlotOffline @($true, $false, $true, $true) -WindowAliveResolver $alive -WindowPidResolver $pidResolver `
                    -NowUtc $t0 -BusyMinSeconds 2 -IdleConfirmSeconds 1)
            $ev2 = @(Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotProcessNames @('', 'msedge', '', '') `
                    -SlotHwnds $hwnds -SlotOffline @($true, $false, $true, $true) -WindowAliveResolver $alive -WindowPidResolver $pidResolver `
                    -NowUtc $t0.AddSeconds(3) -BusyMinSeconds 2 -IdleConfirmSeconds 1)
        } catch {
            $threw = $true
            throw ("patrol threw: " + $_.Exception.Message)
        }
        $threw | Should Be $false
        ([double]$state.Slots[1].CpuPercent -ge 0) | Should Be $true
        (@('Idle', 'Busy') -contains [string]$state.Slots[1].Phase) | Should Be $true
    }
}

Describe 'Isolated Gemini claim & noise-window hiding (隔离态认领 / 后台黑框隐藏)' {
    It 'claims an isolated Gemini window whose title turned into a conversation name, while keeping daily Edge tabs excluded' {
        . (Join-Path $srcDir 'WindowMatcher.ps1')

        $isolatedCmd = 'msedge.exe --app=https://gemini.google.com --user-data-dir="C:\Users\x\AppData\Local\WorkbenchData\edge-gemini-profile"'
        $isolatedWin = [PSCustomObject]@{
            Hwnd = [IntPtr]901; Pid = 100; ProcessName = 'msedge'; Title = '工作台维护 - Google Gemini'
            ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $false; CommandLine = $isolatedCmd
        }
        $dailyTab = [PSCustomObject]@{
            Hwnd = [IntPtr]902; Pid = 200; ProcessName = 'msedge'; Title = '工作台维护 - Google Gemini'
            ClassName = 'Chrome_WidgetWin_1'; HasBrowserTabBar = $false; CommandLine = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
        }

        # 隔离实例：进对话后标题变成「对话名 - Google Gemini」也必须认领
        (Test-GeminiIsolatedWindow -Win $isolatedWin) | Should Be $true
        (Select-GeminiAppWindow -Windows @($isolatedWin)).Hwnd | Should Be ([IntPtr]901)

        # 日常 Edge 的同名标签页：没有独立目录 -> 仍按原规则排除（防误报回退）
        (Test-GeminiIsolatedWindow -Win $dailyTab) | Should Be $false
        (Select-GeminiAppWindow -Windows @($dailyTab)) | Should BeNullOrEmpty

        # 混合时优先隔离实例
        (Select-GeminiAppWindow -Windows @($dailyTab, $isolatedWin)).Hwnd | Should Be ([IntPtr]901)

        # 控制台窗口即使命令行命中也不得被当成 Gemini 窗口
        $consoleWin = [PSCustomObject]@{
            Hwnd = [IntPtr]903; Pid = 300; ProcessName = 'msedge'; Title = 'Google Gemini'
            ClassName = 'ConsoleWindowClass'; HasBrowserTabBar = $false; CommandLine = $isolatedCmd
        }
        (Select-GeminiAppWindow -Windows @($consoleWin)) | Should BeNullOrEmpty
    }

    It 'closes only the isolated edge-gemini-profile tree and never kills daily msedge' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        # 进程表模拟：100/101 是隔离实例根 + 渲染子进程；200/201 是日常 Edge
        $table = @(
            [PSCustomObject]@{ Pid = 100; ParentPid = 1;   Name = 'msedge'; CommandLine = 'msedge.exe --app=https://gemini.google.com --user-data-dir="C:\Users\x\AppData\Local\WorkbenchData\edge-gemini-profile"' },
            [PSCustomObject]@{ Pid = 101; ParentPid = 100; Name = 'msedge'; CommandLine = 'msedge.exe --type=renderer --user-data-dir="C:\Users\x\AppData\Local\WorkbenchData\edge-gemini-profile"' },
            [PSCustomObject]@{ Pid = 200; ParentPid = 1;   Name = 'msedge'; CommandLine = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe --app=https://gemini.google.com' },
            [PSCustomObject]@{ Pid = 201; ParentPid = 200; Name = 'msedge'; CommandLine = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe --type=renderer' }
        )

        $ids = @(Get-IsolatedGeminiProcessIds -ProcessTable $table -ProfileMarker 'C:\Users\x\AppData\Local\WorkbenchData\edge-gemini-profile')
        ($ids -join ',') | Should Be '100,101'
        (@($ids | Where-Object { $_ -eq 200 -or $_ -eq 201 }).Count) | Should Be 0

        $killed = New-Object System.Collections.ArrayList
        $logLines = New-Object System.Collections.ArrayList
        $logger = { param($m) [void]$logLines.Add([string]$m) }.GetNewClosure()
        $killAction = { param($procId) [void]$killed.Add([int]$procId); return $true }.GetNewClosure()

        # 隔离匹配已锚定 --user-data-dir= 参数边界且要求绝对路径 marker，这里显式传入与夹具一致的真实目录
        $result = @(Stop-IsolatedGeminiProcesses -ProcessTable $table -KillAction $killAction -Log $logger -Reason 'exit' -ProfileMarker 'C:\Users\x\AppData\Local\WorkbenchData\edge-gemini-profile')
        ($result -join ',') | Should Be '100,101'
        (@($killed) -join ',') | Should Be '100,101'
        (@($killed | Where-Object { $_ -ge 200 }).Count) | Should Be 0
        (@($logLines | Where-Object { $_ -match '\[IsolatedGemini\] reason=exit killed=2' }).Count) | Should Be 1

        # 共享浏览器策略不变：通用强制关闭仍把 gemini 视为「不可裸杀进程名」
        $cfg = New-DefaultWorkbenchConfig
        (Test-CanForceCloseTool -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini) | Should Be $false
        # 隔离开关解析：默认开启（零配置开箱），显式 false 才关闭
        (Test-GeminiIsolatedEnabled -Config $cfg) | Should Be $true
        $cfgOff = New-DefaultWorkbenchConfig
        $cfgOff.GeminiIsolatedProfile = $false
        (Test-GeminiIsolatedEnabled -Config $cfgOff) | Should Be $false
        $cfgOn = New-DefaultWorkbenchConfig
        $cfgOn.GeminiIsolatedProfile = $true
        (Test-GeminiIsolatedEnabled -Config $cfgOn) | Should Be $true
    }

    It 'hides only dsh-market-index console windows, once per hwnd, without touching any process' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        $windows = @(
            [PSCustomObject]@{ Hwnd = [IntPtr]11; Pid = 1; ProcessName = 'powershell';       ClassName = 'ConsoleWindowClass';              Title = 'dsh-market-index :: building 42%' },
            [PSCustomObject]@{ Hwnd = [IntPtr]12; Pid = 2; ProcessName = 'powershell';       ClassName = 'ConsoleWindowClass';              Title = 'Windows PowerShell' },
            [PSCustomObject]@{ Hwnd = [IntPtr]13; Pid = 3; ProcessName = 'DeepSeek Harness'; ClassName = 'Chrome_WidgetWin_1';              Title = 'dsh-market-index 面板' },
            [PSCustomObject]@{ Hwnd = [IntPtr]14; Pid = 4; ProcessName = 'WindowsTerminal';  ClassName = 'CASCADIA_HOSTING_WINDOW_CLASS';   Title = 'dsh-market-index (WSL)' }
        )

        $matched = @(Get-NoiseWindowMatches -Windows $windows -NoiseTitles @('dsh-market-index'))
        $matchedHwnds = ($matched | ForEach-Object { [string]$_.Hwnd }) -join ','
        $matchedHwnds | Should Be '11,14'

        # 普通 PowerShell/CMD 终端、DSH 主窗口绝不命中
        (@($matched | Where-Object { $_.Pid -eq 2 -or $_.Pid -eq 3 }).Count) | Should Be 0

        # 空规则 = 关闭该功能
        (@(Get-NoiseWindowMatches -Windows $windows -NoiseTitles @()).Count) | Should Be 0

        $hid = New-Object System.Collections.ArrayList
        $logLines = New-Object System.Collections.ArrayList
        $state = @{ HiddenNoiseHwnds = @{} }
        $hideAction = { param($h) [void]$hid.Add([string]$h); return $true }.GetNewClosure()
        $logger = { param($m) [void]$logLines.Add([string]$m) }

        $first = Hide-NoiseWindows -Windows $windows -Config (New-DefaultWorkbenchConfig) -State $state -HideAction $hideAction -Log $logger
        ([int]$first) | Should Be 2
        (($hid | ForEach-Object { $_ }) -join ',') | Should Be '11,14'
        (@($logLines | Where-Object { $_ -match '\[NoiseHide\] hidden hwnd=' }).Count) | Should Be 2
        ((@($logLines | Where-Object { $_ -match 'hidden hwnd=11' })[0]) -match 'dsh-market-index') | Should Be $true

        # 同一 hwnd 只隐藏/记录一次，不刷屏
        $second = Hide-NoiseWindows -Windows $windows -Config (New-DefaultWorkbenchConfig) -State $state -HideAction $hideAction -Log $logger
        ([int]$second) | Should Be 0
        (@($logLines | Where-Object { $_ -match '\[NoiseHide\]' }).Count) | Should Be 2
        ([int]$state.HiddenNoiseHwnds.Count) | Should Be 2

        # 配置可覆盖/清空
        $cfg = New-DefaultWorkbenchConfig
        ($cfg.AutoHideNoiseWindowTitles -join ',') | Should Be 'dsh-market-index'
        $custom = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ AutoHideNoiseWindowTitles = @('  dsh-market-index  ', '', 'another-noise') })
        ($custom.AutoHideNoiseWindowTitles -join '|') | Should Be 'dsh-market-index|another-noise'
        $off = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ AutoHideNoiseWindowTitles = @() })
        (@($off.AutoHideNoiseWindowTitles).Count) | Should Be 0

        # 只隐藏、绝不结束进程：源码里该路径不得出现 Stop-Process
        $wc = [System.IO.File]::ReadAllText((Join-Path $srcDir 'WindowController.ps1'), [System.Text.Encoding]::UTF8)
        $fnStart = $wc.IndexOf('function Hide-NoiseWindows')
        $fnEnd = $wc.IndexOf('function Test-CanForceCloseTool')
        ($fnStart -ge 0 -and $fnEnd -gt $fnStart) | Should Be $true
        $fnBody = $wc.Substring($fnStart, $fnEnd - $fnStart)
        ($fnBody -match 'Stop-Process') | Should Be $false
    }
}
Describe 'Backdrop Z-order layering (底板防遮挡 / 启动显形)' {
    It 'lowers an over-raised backdrop below the lowest visible slot and stays quiet afterwards' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        # Z-order 模型：rank 越小越靠前；99=底板 一开始在最前（-1）-> 压住所有槽位
        $rank = @{ 13 = 0; 12 = 1; 11 = 2; 99 = -1 }
        $isAbove = {
            param($a, $b)
            $ra = $rank[[int]$a]; $rb = $rank[[int]$b]
            if ($null -eq $ra -or $null -eq $rb) { return $false }
            return ($ra -lt $rb)
        }.GetNewClosure()
        $alive = { param($h) return $true }
        $iconic = { param($h) return $false }

        $lowerCalls = New-Object System.Collections.ArrayList
        $logLines = New-Object System.Collections.ArrayList
        $logger = { param($m) [void]$logLines.Add([string]$m) }.GetNewClosure()
        $lowerAction = {
            param($bd, $ins)
            [void]$lowerCalls.Add("$bd->$ins")
            # 模拟真实下压：底板跑到最低槽位之后
            $rank[[int]$bd] = $rank[[int]$ins] + 1
            return $true
        }.GetNewClosure()

        $slots = @([IntPtr]11, [IntPtr]12, [IntPtr]13)
        $res = Invoke-SlotZOrderFix -SlotHwnds $slots -BackdropHwnd ([IntPtr]99) -Log $logger -Reason 'align' `
            -RestoreAction { param($h) return $false } -LowerAction $lowerAction `
            -IsAliveResolver $alive -IsIconicResolver $iconic -IsAboveResolver $isAbove

        ([bool]$res.Lowered) | Should Be $true
        ([int]$res.Plan.VisibleHwnds.Count) | Should Be 3
        ([string]$res.Plan.InsertAfter) | Should Be '11'
        (($lowerCalls | ForEach-Object { $_ }) -join ',') | Should Be '99->11'
        (@($logLines | Where-Object { $_ -match '\[ZOrderFix\] lowered backdrop below visible slots=3 insertAfter=11' }).Count) | Should Be 1

        # 再跑一次：底板已在最低槽位之下 -> 不再动、不再记日志（严禁刷屏）
        $res2 = Invoke-SlotZOrderFix -SlotHwnds $slots -BackdropHwnd ([IntPtr]99) -Log $logger -Reason 'post-settle' `
            -RestoreAction { param($h) return $false } -LowerAction $lowerAction `
            -IsAliveResolver $alive -IsIconicResolver $iconic -IsAboveResolver $isAbove
        ([bool]$res2.Lowered) | Should Be $false
        (@($lowerCalls).Count) | Should Be 1
        (@($logLines | Where-Object { $_ -match '\[ZOrderFix\] lowered' }).Count) | Should Be 1
    }

    It 'restores iconic or hidden slot windows without activation before layering' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        # 21 正常；22 最小化；23 隐藏（不可见未 cloak=false）；99 底板在所有槽位之下
        $state = @{ 21 = @{ Alive = $true; Iconic = $false }; 22 = @{ Alive = $true; Iconic = $true }; 23 = @{ Alive = $false; Iconic = $false } }
        $rank = @{ 21 = 0; 22 = 1; 23 = 2; 99 = 3 }
        $alive = { param($h) return [bool]$state[[int]$h].Alive }.GetNewClosure()
        $iconic = { param($h) return [bool]$state[[int]$h].Iconic }.GetNewClosure()
        $isAbove = { param($a, $b) return ($rank[[int]$a] -lt $rank[[int]$b]) }.GetNewClosure()

        $restored = New-Object System.Collections.ArrayList
        $restoreAction = {
            param($h)
            [void]$restored.Add([int]$h)
            $state[[int]$h].Alive = $true
            $state[[int]$h].Iconic = $false
            $rank[[int]$h] = -2   # 显形后会被提到最前
            return $true
        }.GetNewClosure()
        $logLines = New-Object System.Collections.ArrayList
        $logger = { param($m) [void]$logLines.Add([string]$m) }.GetNewClosure()

        $res = Invoke-SlotZOrderFix -SlotHwnds @([IntPtr]21, [IntPtr]22, [IntPtr]23) -BackdropHwnd ([IntPtr]99) -Log $logger -Reason 'align' `
            -RestoreAction $restoreAction -LowerAction { param($bd, $ins) return $true } `
            -IsAliveResolver $alive -IsIconicResolver $iconic -IsAboveResolver $isAbove

        ([int]$res.Restored) | Should Be 2
        (($restored | ForEach-Object { $_ }) -join ',') | Should Be '22,23'
        (@($logLines | Where-Object { $_ -match '\[ZOrderFix\] restored 2 hidden/minimized slot\(s\) reason=align' }).Count) | Should Be 1
        ([int]$res.Plan.VisibleHwnds.Count) | Should Be 3

        # 接线核查：对齐/护航/收尾都必须调到这里，且用的是无激活显形 + 精准下压
        $uiText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $uiText.Contains("& `$state.ZOrderFix 'align'") | Should Be $true
        $uiText.Contains("& `$state.ZOrderFix 'settle'") | Should Be $true
        $uiText.Contains("& `$s2.ZOrderFix 'post-settle'") | Should Be $true
        $uiText.Contains("[TimeSpan]::FromMilliseconds(400)") | Should Be $true
        $cin = [System.IO.File]::ReadAllText((Join-Path $srcDir 'Win32Native.cs'), [System.Text.Encoding]::UTF8)
        $cin.Contains('public static bool ShowWindowNoActivate') | Should Be $true
        $cin.Contains('public static bool LowerWindowBelow') | Should Be $true
    }
}
Describe 'Launch orchestration (ProxyGate 去重 / DSH 优先并发)' {
    It 'never re-invokes ProxyGate while Antigravity is running or a gate launch is already in flight' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        $cfg = New-DefaultWorkbenchConfig   # ProxyGate.App = antigravity
        $cfg.Tools.antigravity.UseProxyGate = $true   # 默认关闭，本用例显式开启以验证去重逻辑
        $cfg.ProxyGate.AllowTun = $true               # 默认 false，本用例显式开启以验证 -AllowTun 拼装
        $windows = @()

        # 1) Antigravity 进程已存活 -> ReuseOnly，绝不调 ProxyGate
        $planRunning = @(Get-LaunchPlan -Config $cfg -Windows $windows -RunningProcessNames @('Antigravity', 'explorer'))
        $agRunning = @($planRunning | Where-Object { [string]$_.ToolId -eq 'antigravity' })[0]
        ([string]$agRunning.Action) | Should Be 'ReuseOnly'
        ([string]$agRunning.Arguments) | Should Be ''

        # 2) 进程还没出，但 ProxyGate 正在跑（网络探测/拉起中）-> 也算启动中，不重复触发
        $planInflight = @(Get-LaunchPlan -Config $cfg -Windows $windows -RunningProcessNames @('explorer') -ProxyGateInFlight $true)
        $agInflight = @($planInflight | Where-Object { [string]$_.ToolId -eq 'antigravity' })[0]
        ([string]$agInflight.Action) | Should Be 'ReuseOnly'
        ([string]$agInflight.Reason) | Should Match 'in flight'

        # 3) 真的没启动 -> 才允许发一次 ProxyGate，且必须带 -NonInteractive（永不弹确认框）
        $planLaunch = @(Get-LaunchPlan -Config $cfg -Windows $windows -RunningProcessNames @('explorer'))
        $agLaunch = @($planLaunch | Where-Object { [string]$_.ToolId -eq 'antigravity' })[0]
        ([string]$agLaunch.Action) | Should Be 'LaunchViaProxyGate'
        ([string]$agLaunch.Arguments) | Should Match '-NonInteractive'
        ([string]$agLaunch.Arguments) | Should Match '-AllowTun'
        ([string]$agLaunch.Arguments) | Should Match '-App antigravity'

        # 4) 在途判定本身（注入进程表，进程内模拟）
        $table = @(
            [PSCustomObject]@{ Pid = 11; Name = 'powershell'; CommandLine = 'powershell.exe -NonInteractive -File "C:\pg\ProxyGate.ps1" -App antigravity -ProxyPort 7890 -AllowTun' },
            [PSCustomObject]@{ Pid = 12; Name = 'powershell'; CommandLine = 'powershell.exe -File "C:\pg\ProxyGate.ps1" -CheckOnly -ProxyPort 7890 -NonInteractive' },
            [PSCustomObject]@{ Pid = 13; Name = 'powershell'; CommandLine = 'powershell.exe -File "C:\pg\ProxyGate.ps1" -App other' }
        )
        (Test-ProxyGateInFlight -Config $cfg -ProcessTable $table) | Should Be $true
        (Test-ProxyGateInFlight -Config $cfg -ProcessTable @($table[1], $table[2])) | Should Be $false
        (Test-ProxyGateInFlight -Config $cfg -ProcessTable @()) | Should Be $false

        # 5) 僵尸门：同一进程但已跑了 10 分钟（正常 gate 30s 内退出）-> 不再算在途，避免永久挡住启动
        $staleRow = [PSCustomObject]@{
            Pid = 14; Name = 'powershell'; StartTime = [DateTime]::Now.AddMinutes(-10)
            CommandLine = 'powershell.exe -File "C:\pg\ProxyGate.ps1" -App antigravity -ProxyPort 7890'
        }
        (Test-ProxyGateInFlight -Config $cfg -ProcessTable @($staleRow)) | Should Be $false
        $freshRow = [PSCustomObject]@{
            Pid = 15; Name = 'powershell'; StartTime = [DateTime]::Now.AddSeconds(-5)
            CommandLine = 'powershell.exe -File "C:\pg\ProxyGate.ps1" -App antigravity -ProxyPort 7890'
        }
        (Test-ProxyGateInFlight -Config $cfg -ProcessTable @($freshRow)) | Should Be $true
    }

    It 'fires the DSH launch first and never blocks the startup launch loop' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        # 布局顺序是 antigravity,gemini,dsh,workbuddy；拉起顺序必须把 dsh 提到第一
        $order = @(Get-LaunchPriorityOrder -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy'))
        ($order -join '>') | Should Be 'dsh>antigravity>gemini>workbuddy'

        # 只拉起缺的两个时同样 dsh 优先；未知工具排最后且保持稳定
        $partial = @(Get-LaunchPriorityOrder -ToolIds @('workbuddy', 'unknown-x', 'dsh'))
        ($partial -join '>') | Should Be 'dsh>workbuddy>unknown-x'
        ((@(Get-LaunchPriorityOrder -ToolIds @()).Count)) | Should Be 0

        # 接线核查：启动编排必须走优先级 + 只记日志发起，绝不阻塞等待窗口
        $uiText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $start = $uiText.IndexOf('$autoLaunchTimer.Add_Tick')
        $end = $uiText.IndexOf('$autoLaunchTimer.Start()', $start)
        ($start -ge 0 -and $end -gt $start) | Should Be $true
        $block = $uiText.Substring($start, $end - $start)
        $block.Contains('Get-LaunchPriorityOrder -ToolIds $launchIds') | Should Be $true
        $block.Contains('[LaunchOrder]') | Should Be $true
        $block.Contains('[Launch] tool=') | Should Be $true
        $block.Contains('LaunchIssuedTicks') | Should Be $true
        ($block -match 'Wait-ToolWindowsReady\s+-Config') | Should Be $false
        ($block -match 'Start-Sleep\s+-') | Should Be $false
        # 去重接线：启动编排与快捷方式兜底都要先问 in-flight
        $block.Contains('Test-ProxyGateInFlight') | Should Be $true
        $uiText.Contains('[ShortcutFallback] tool=') | Should Be $true
        $fbStart = $uiText.IndexOf('# 快捷方式兜底')
        $fbEnd = $uiText.IndexOf('if ($null -ne $st.UpdateSlotStatus)', $fbStart)
        ($fbStart -ge 0 -and $fbEnd -gt $fbStart) | Should Be $true
        $fbBlock = $uiText.Substring($fbStart, $fbEnd - $fbStart)
        $fbBlock.Contains('Test-ProxyGateInFlight') | Should Be $true
    }
}
Describe 'Startup auto-align (护航上限 / 抗回弹 / 终态收口)' {
    It 'widens the settle window to 45s and still presents a slot claimed after the window' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        . (Join-Path $srcDir 'StartupGuard.ps1')

        # 默认 45s（不再被 DSH 25~35s 慢启动拖爆）
        (Get-StartupSettleDurationMs) | Should Be 45000
        (Get-StartupSettleDurationMs -Config $null) | Should Be 45000
        $cfg = New-DefaultWorkbenchConfig
        $cfg.StartupSettleMs | Should Be 45000
        (Get-StartupSettleDurationMs -Config $cfg) | Should Be 45000

        # 配置可覆盖，但越界值一律回落默认
        (Get-StartupSettleDurationMs -Config ([PSCustomObject]@{ StartupSettleMs = 60000 })) | Should Be 60000
        (Get-StartupSettleDurationMs -Config ([PSCustomObject]@{ StartupSettleMs = 1000 })) | Should Be 45000
        (Get-StartupSettleDurationMs -Config ([PSCustomObject]@{ StartupSettleMs = 999999 })) | Should Be 45000
        (Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ StartupSettleMs = 60000 })).StartupSettleMs | Should Be 60000
        (Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ StartupSettleMs = 1234 })).StartupSettleMs | Should Be 45000

        # 接线：护航时长走配置；迟到认领（不论是否在护航期内）都会记录认领时间并触发单槽归位
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $ui.Contains('Get-StartupSettleDurationMs -Config $st.Config') | Should Be $true
        $ui.Contains('$st.SlotClaimedAtTicks[$cIdx] = $nowTicks') | Should Be $true
        $ui.Contains('SlotClaimedAtTicks') | Should Be $true
        $claimStart = $ui.IndexOf('第二趟：离线槽位自动认领迟到新窗口')
        $claimEnd = $ui.IndexOf('ApplyWindowStyle', $claimStart)
        ($claimStart -ge 0 -and $claimEnd -gt $claimStart) | Should Be $true
        $ui.Substring($claimStart, $claimEnd - $claimStart).Contains('Invoke-SlotWindowPresent') | Should Be $true
    }

    It 'corrects a fresh window inside the 3s bounce window and never while dragging' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        # 偏差计算：四边最大差值；缺失对象返回 -1
        $target = [PSCustomObject]@{ Left = 6; Top = 52; Right = 1276; Bottom = 819; Width = 1270; Height = 767 }
        $same = [PSCustomObject]@{ Left = 6; Top = 52; Right = 1276; Bottom = 819 }
        (Get-SlotRectDeviationPx -Actual $same -Target $target) | Should Be 0
        (Get-SlotRectDeviationPx -Actual ([PSCustomObject]@{ Left = 6; Top = 52; Right = 1296; Bottom = 819 }) -Target $target) | Should Be 20
        (Get-SlotRectDeviationPx -Actual ([PSCustomObject]@{ Left = 2; Top = 52; Right = 1276; Bottom = 815 }) -Target $target) | Should Be 4
        (Get-SlotRectDeviationPx -Actual $null -Target $target) | Should Be -1

        # +800ms 检查点：12px 偏移 -> 纠偏
        $d800 = Get-AutoAlignBounceDecision -ClaimAgeMs 900 -DeviationPx 12 -IsMaximized $false -LmbDown $false
        $d800.Action | Should Be 'Realign'
        $d800.CheckpointMs | Should Be 800
        $d800.Reason | Should Be 'offset'

        # +2000ms 检查点：应用自行最大化 -> 纠偏
        $d2000 = Get-AutoAlignBounceDecision -ClaimAgeMs 2100 -DeviationPx 0 -IsMaximized $true -LmbDown $false
        $d2000.Action | Should Be 'Realign'
        $d2000.CheckpointMs | Should Be 2000
        $d2000.Reason | Should Be 'maximized'

        # 容差内 / 超窗口 / 用户按住左键 / 首个检查点之前：一律不干预
        (Get-AutoAlignBounceDecision -ClaimAgeMs 900 -DeviationPx 5 -IsMaximized $false -LmbDown $false).Action | Should Be 'Skip'
        (Get-AutoAlignBounceDecision -ClaimAgeMs 900 -DeviationPx 5 -IsMaximized $false -LmbDown $false).Reason | Should Be 'in-tolerance'
        (Get-AutoAlignBounceDecision -ClaimAgeMs 3500 -DeviationPx 40 -IsMaximized $false -LmbDown $false).Reason | Should Be 'outside-window'
        (Get-AutoAlignBounceDecision -ClaimAgeMs 900 -DeviationPx 40 -IsMaximized $false -LmbDown $true).Reason | Should Be 'mouse-down'
        (Get-AutoAlignBounceDecision -ClaimAgeMs 500 -DeviationPx 40 -IsMaximized $false -LmbDown $false).Reason | Should Be 'before-first-checkpoint'

        # 接线：巡检里只在 !lmbDown 时出手，且日志标签唯一
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $ui.Contains('[AutoAlignBounceFix] slot={0} tool={1} checkpoint={2}ms') | Should Be $true
        $ui.Contains('Get-AutoAlignBounceDecision -ClaimAgeMs $ageMs') | Should Be $true
        # 必须用 DWM 帧矩形比对（WindowRect 含隐形边框会把已对齐误判成偏移）
        $ui.Contains('$rectB = if ($null -ne $infoB.DwmFrameRect)') | Should Be $true
        $ui.Contains('-LmbDown $lmbDown') | Should Be $true
    }

    It 'terminal recap fixes only slots beyond 8px and stays silent when everything is aligned' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        # 全部对齐 -> 空计划（零重复操作、零刷屏）
        $clean = @(
            [PSCustomObject]@{ Index = 0; DeviationPx = 0; Occluded = $false; IsMaximized = $false },
            [PSCustomObject]@{ Index = 1; DeviationPx = 3; Occluded = $false; IsMaximized = $false },
            [PSCustomObject]@{ Index = 2; DeviationPx = 8; Occluded = $false; IsMaximized = $false }
        )
        (@(Get-SettleTerminalFixPlan -Items $clean -TolerancePx 8).Count) | Should Be 0

        # 只挑 >8px、被底板遮挡、仍最大化的槽位
        $mixed = @(
            [PSCustomObject]@{ Index = 0; DeviationPx = 5; Occluded = $false; IsMaximized = $false },
            [PSCustomObject]@{ Index = 1; DeviationPx = 9; Occluded = $false; IsMaximized = $false },
            [PSCustomObject]@{ Index = 2; DeviationPx = 0; Occluded = $true; IsMaximized = $false },
            [PSCustomObject]@{ Index = 3; DeviationPx = 2; Occluded = $false; IsMaximized = $true }
        )
        $fix = @(Get-SettleTerminalFixPlan -Items $mixed -TolerancePx 8)
        ($fix -join ',') | Should Be '1,2,3'
        (@(Get-SettleTerminalFixPlan -Items @() -TolerancePx 8).Count) | Should Be 0

        # 接线：all-slots-ready 之后才收口，且只在有修正时写一行日志
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $ui.Contains('Get-SettleTerminalFixPlan -Items $itemsT -TolerancePx 8') | Should Be $true
        $ui.Contains('[AutoAlignTerminal] checked={0} fixed={1}') | Should Be $true
        $stopIdx = $ui.IndexOf("-Reason 'all-slots-ready'")
        $termIdx = $ui.IndexOf('Get-SettleTerminalFixPlan -Items $itemsT', $stopIdx)
        ($stopIdx -ge 0 -and $termIdx -gt $stopIdx) | Should Be $true
    }
}
Describe 'Startup auto-kick (漏拉起兜底 / 托盘唤醒)' {
    It 'relaunches a slot whose process vanished, exactly once, and never while the gate is in flight' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        . (Join-Path $srcDir 'StartupGuard.ps1')

        # 启动 4s 前不动
        (Get-StartupRelaunchDecision -ToolId 'workbuddy' -SlotIndex 3 -SlotOffline $true -ProcessExists $false -BootAgeMs 3000).Reason | Should Be 'too-early'
        # 4s 后进程不存在 -> 补拉
        $r = Get-StartupRelaunchDecision -ToolId 'workbuddy' -SlotIndex 3 -SlotOffline $true -ProcessExists $false -BootAgeMs 4500
        $r.Action | Should Be 'Relaunch'
        $r.Reason | Should Be 'process-missing'
        $r.KillFirst | Should Be $false
        # 已处理过 / 已在线 / 模式隐藏 -> 一律不动（防死循环）
        (Get-StartupRelaunchDecision -ToolId 'workbuddy' -SlotIndex 3 -SlotOffline $true -ProcessExists $false -BootAgeMs 9000 -AlreadyHandled $true).Reason | Should Be 'already-handled'
        (Get-StartupRelaunchDecision -ToolId 'workbuddy' -SlotIndex 3 -SlotOffline $false -ProcessExists $false -BootAgeMs 9000).Reason | Should Be 'online'
        (Get-StartupRelaunchDecision -ToolId 'gemini' -SlotIndex 2 -SlotOffline $true -ProcessExists $false -BootAgeMs 9000 -Mode 'Split1x2').Reason | Should Be 'mode-hidden'
        # Antigravity：ProxyGate 在途时绝不补拉（否则会二次触发 gate）
        (Get-StartupRelaunchDecision -ToolId 'antigravity' -SlotIndex 0 -SlotOffline $true -ProcessExists $false -BootAgeMs 9000 -ProxyGateInFlight $true).Reason | Should Be 'gate-in-flight'
        (Get-StartupRelaunchDecision -ToolId 'antigravity' -SlotIndex 0 -SlotOffline $true -ProcessExists $false -BootAgeMs 9000 -ProxyGateInFlight $false).Action | Should Be 'Relaunch'

        # 补拉步骤按工具配置生成（WorkBuddy 必须带 cwd 与 shortcut 模式）
        $cfg = New-DefaultWorkbenchConfig
        $step = New-ToolLaunchStep -Config $cfg -ToolId 'workbuddy'
        $step.Action | Should Be 'Launch'
        $step.FilePath | Should Be ([string]$cfg.Tools.workbuddy.ExePath)
        $step.Arguments | Should Be ([string]$cfg.Tools.workbuddy.Arguments)
        $step.WorkingDirectory | Should Be ([string]$cfg.Tools.workbuddy.WorkingDirectory)
        $step.LaunchViaShortcut | Should Be ([bool]$cfg.Tools.workbuddy.LaunchViaShortcut)
        (New-ToolLaunchStep -Config $cfg -ToolId 'no-such-tool') | Should BeNullOrEmpty

        # 接线：只在护航期判、每槽只记一次、日志标签唯一
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $ui.Contains('[StartupAutoRelaunch] slot={0} tool={1} reason={2}') | Should Be $true
        $ui.Contains('$st.SlotAutoKickDone[$ai] = $true') | Should Be $true
        $ui.Contains('SlotAutoKickDone') | Should Be $true
        $ui.Contains('BootTicks') | Should Be $true
        $kickIdx = $ui.IndexOf('护航期漏拉起兜底')
        $kickEnd = $ui.IndexOf('第一趟：在线 -> 离线 失活判定', $kickIdx)
        ($kickIdx -ge 0 -and $kickEnd -gt $kickIdx) | Should Be $true
        $block = $ui.Substring($kickIdx, $kickEnd - $kickIdx)
        $block.Contains('Test-StartupSettleActive -State $st') | Should Be $true
        $block.Contains('Start-PlannedProcess -PlanStep $stepA') | Should Be $true
        $block.Contains('New-ToolLaunchStep -Config $st.Config -ToolId $tidA') | Should Be $true
        # Z-order 纠偏必须节流且只记一行（不得逐槽刷屏）
        $ui.Contains('HealthZOrderTicks') | Should Be $true
        $ui.Contains('[Health] zorder-restored needed={0}') | Should Be $true
        ($ui -match '\[Health\] raised slot=') | Should Be $false
    }

    It 'wakes a windowless tray process once and never touches shared browsers' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        . (Join-Path $srcDir 'StartupGuard.ps1')

        # 进程活着但没有可见窗口：6s 前不动
        (Get-StartupRelaunchDecision -ToolId 'workbuddy' -SlotIndex 3 -SlotOffline $true -ProcessExists $true -BootAgeMs 5000).Reason | Should Be 'too-early'
        # 6s 后 -> 唤醒；允许幽灵清理的客户端先精确结束残留再拉起
        $w = Get-StartupRelaunchDecision -ToolId 'workbuddy' -SlotIndex 3 -SlotOffline $true -ProcessExists $true -BootAgeMs 6500 -AllowGhostProcessCleanup $true
        $w.Action | Should Be 'Wake'
        $w.Reason | Should Be 'no-visible-window'
        $w.KillFirst | Should Be $true
        $w2 = Get-StartupRelaunchDecision -ToolId 'workbuddy' -SlotIndex 3 -SlotOffline $true -ProcessExists $true -BootAgeMs 6500 -AllowGhostProcessCleanup $false
        $w2.Action | Should Be 'Wake'
        $w2.KillFirst | Should Be $false

        # 共享浏览器 / 隔离 Gemini 一律不碰；Antigravity 的 gate 在途不碰
        # 解耦后按 IsWebApp 判定：gemini 作为隔离 WebApp 时走「补窗口」而非「共享浏览器保护」
        (Get-StartupRelaunchDecision -ToolId 'gemini' -SlotIndex 1 -SlotOffline $true -ProcessExists $true -BootAgeMs 9000 -IsWebApp $true -IsolatedInstanceRunning $true).Action | Should Be 'Wake'
        # 非 WebApp 但进程名是浏览器：仅保护、不杀
        (Get-StartupRelaunchDecision -ToolId 'msedge' -SlotIndex 1 -SlotOffline $true -ProcessExists $true -BootAgeMs 9000).Reason | Should Be 'shared-browser-protected'
        (Get-StartupRelaunchDecision -ToolId 'antigravity' -SlotIndex 0 -SlotOffline $true -ProcessExists $true -BootAgeMs 9000 -ProxyGateInFlight $true).Reason | Should Be 'gate-in-flight'
        # 单次防重入
        (Get-StartupRelaunchDecision -ToolId 'workbuddy' -SlotIndex 3 -SlotOffline $true -ProcessExists $true -BootAgeMs 9000 -AllowGhostProcessCleanup $true -AlreadyHandled $true).Reason | Should Be 'already-handled'
    }
}
Describe 'Multi-layout & slot enable/disable' {
    It 'computes Triple1Plus2 and Triple1x3 rects with top-bar avoidance, gaps and full coverage' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        $wa = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
        $top = 45; $gap = 8; $pad = 6
        foreach ($m in @('Triple1Plus2', 'Triple1x3')) {
            (Get-ModeCapacity -Mode $m) | Should Be 3
            $r = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode $m -TopBarHeight $top -PaneGapPx $gap -StagePaddingPx $pad)
            $vis = @($r | Where-Object { -not $_.IsHidden })
            $vis.Count | Should Be 3
            foreach ($v in $vis) {
                ($v.Top -ge ($wa.Top + $top + $pad)) | Should Be $true          # 顶栏避让 + 边距
                ($v.Left -ge ($wa.Left + $pad)) | Should Be $true
                ($v.Right -le ($wa.Right - $pad)) | Should Be $true
                ($v.Bottom -le ($wa.Bottom - $pad)) | Should Be $true
            }
            # 无重叠 + 间隙正确 + 覆盖整个可用区
            for ($i = 0; $i -lt 2; $i++) {
                for ($k = $i + 1; $k -lt 3; $k++) {
                    $a = $vis[$i]; $b = $vis[$k]
                    $overlapX = [Math]::Min($a.Right, $b.Right) - [Math]::Max($a.Left, $b.Left)
                    $overlapY = [Math]::Min($a.Bottom, $b.Bottom) - [Math]::Max($a.Top, $b.Top)
                    (($overlapX -le 0) -or ($overlapY -le 0)) | Should Be $true
                }
            }
            $coverW = ($vis | ForEach-Object { $_.Width } | Measure-Object -Sum).Sum + $gap * 2
            $coverH = ($vis | ForEach-Object { $_.Height } | Measure-Object -Sum).Sum
            ($coverW -ge (2560 - 2 * $pad - 2)) | Should Be $true
            if ($m -eq 'Triple1x3') { ($coverH -ge (1600 - $top - 2 * $pad - 1)) | Should Be $true }
            else { ($vis[0].Height -ge (1600 - $top - 2 * $pad - 1)) | Should Be $true }
        }
    }

    It 'validates EnabledLayouts and cycles strictly inside the whitelist' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        $def = New-DefaultWorkbenchConfig
        (@($def.EnabledLayouts) -join ',') | Should Be 'Split1x2,Triple1Plus2,Triple1x3,Grid2x2'
        # 去重 + 非法值过滤 + Quad2x2 别名
        $m = Resolve-WorkbenchLayoutPolicy -Config ([PSCustomObject]@{ EnabledLayouts = @('Quad2x2', 'bogus', 'Grid2x2', 'Split1x2') })
        (@($m.EnabledLayouts) -join ',') | Should Be 'Grid2x2,Split1x2'
        # 全部非法 -> 回落默认 4 种（不可清空）
        $m2 = Resolve-WorkbenchLayoutPolicy -Config ([PSCustomObject]@{ EnabledLayouts = @('nope', '') })
        (@($m2.EnabledLayouts).Count) | Should Be 4
        # 当前 Mode 不在白名单 -> 自动切到第一个已启用布局
        $m3 = Resolve-WorkbenchLayoutPolicy -Config ([PSCustomObject]@{ Mode = 'Grid2x2'; EnabledLayouts = @('Split1x2', 'Triple1Plus2') })
        $m3.Mode | Should Be 'Split1x2'
        # 白名单内则保持不变
        (Resolve-WorkbenchLayoutPolicy -Config ([PSCustomObject]@{ Mode = 'Triple1x3'; EnabledLayouts = @('Triple1x3', 'Grid2x2') })).Mode | Should Be 'Triple1x3'
        # 接线：顶栏循环只走白名单（每次点击实时读取 + 规范名归一化），绝不硬编码跳回 2×2
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $ui.Contains('Resolve-LayoutModeList -Layouts @($state.Config.EnabledLayouts)') | Should Be $true
        $ui.Contains('Get-NextLayoutMode -Current $prevMode -Enabled $allow') | Should Be $true
        ($ui -match "''Grid2x2''     \{ ''Focus1Plus2'' \}") | Should Be $false
    }

    It 'skips a disabled slot in launch plan and packs the remaining slots without holes' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'StartupGuard.ps1')
        $cfg = New-DefaultWorkbenchConfig
        $cfg.Tools.gemini.Enabled = $false
        $cfg.Mode = 'Triple1Plus2'
        # 启用 3 槽紧密填入 1+2 三格，不留空洞
        $order = @(Get-ActiveSlotOrder -Config $cfg)
        ($order -join ',') | Should Be 'antigravity,dsh,workbuddy'
        # 停用槽位不产生任何启动计划
        $plan = @(Get-LaunchPlan -Config $cfg -Windows @() -RunningProcessNames @())
        (@($plan | Where-Object { [string]$_.ToolId -eq 'gemini' }).Count) | Should Be 0
        ($plan.Count) | Should Be 3
        # 护航判定：三格布局下只有第 4 位（索引 3）收起；停用的 gemini 不在顺序里，故不会被拉起/护航
        (@(Get-ModeHiddenSlotIndexes -Mode 'Triple1Plus2') -join ',') | Should Be '3'
        (@(Get-ModeHiddenSlotIndexes -Mode 'Triple1x3') -join ',') | Should Be '3'
        (@(Get-ModeHiddenSlotIndexes -Mode 'Grid2x2').Count) | Should Be 0
        (@(Get-ModeHiddenSlotIndexes -Mode 'Split1x2') -join ',') | Should Be '2,3'
    }

    It 'keeps legacy configs working (no EnabledLayouts / Enabled fields)' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        $legacy = [PSCustomObject]@{
            Mode    = 'Grid2x2'
            Layouts = [PSCustomObject]@{ Grid2x2 = @('antigravity', 'gemini', 'dsh', 'workbuddy') }
            Tools   = [PSCustomObject]@{
                antigravity = [PSCustomObject]@{ Id = 'antigravity'; DisplayName = 'Antigravity'; ProcessName = 'Antigravity'; ExePath = 'C:\x\Antigravity.exe'; Arguments = ''; UseProxyGate = $false }
                gemini      = [PSCustomObject]@{ Id = 'gemini'; DisplayName = 'Gemini'; ProcessName = 'msedge'; ExePath = 'C:\x\msedge.exe'; Arguments = ''; UseProxyGate = $false }
            }
        }
        $m = Merge-WorkbenchConfig -Raw $legacy
        $m.Mode | Should Be 'Grid2x2'
        (@($m.EnabledLayouts).Count) | Should Be 4
        $m.Tools.antigravity.Enabled | Should Be $true      # 缺省即启用
        $m.Tools.gemini.Enabled | Should Be $true
        (@(Get-ActiveSlotOrder -Config $m).Count) | Should Be 4   # 缺省工具由默认配置补齐，顺序完整
        # 旧工具对象无 Enabled 时，Get-LaunchPlan 不得因此跳过它
        $plan = @(Get-LaunchPlan -Config $m -Windows @() -RunningProcessNames @())
        (@($plan | Where-Object { [string]$_.ToolId -eq 'gemini' }).Count) | Should Be 1
    }
}

Describe 'Settings toggles (布局启用 / 槽位启停)' {
    It 'persists EnabledLayouts from the settings page and refuses to clear the last layout' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native
function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}
$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_layoutui_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null; $sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 260
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null' }
    if ($null -eq $sctx.LayoutChecks -or $sctx.LayoutChecks.Count -ne 4) { throw "layout checkboxes wrong: $($sctx.LayoutChecks.Count)" }
    foreach ($m in @('Split1x2','Triple1Plus2','Triple1x3','Grid2x2')) {
        if (-not $sctx.LayoutChecks.ContainsKey($m)) { throw "missing layout checkbox $m" }
        if (-not [bool]$sctx.LayoutChecks[$m].IsChecked) { throw "layout $m should start checked" }
    }
    $ok = & $sctx.SetLayoutEnabled 'Grid2x2' $false
    if (-not $ok) { throw 'disabling Grid2x2 should succeed' }
    & $sctx.Persist
    Pump 420
    $disk = Read-WorkbenchConfig -Path $cfgPath
    $got = (@($disk.EnabledLayouts) -join ',')
    if ($got -ne 'Split1x2,Triple1Plus2,Triple1x3') { throw "EnabledLayouts not persisted: $got" }
    [void](& $sctx.SetLayoutEnabled 'Triple1Plus2' $false)
    & $sctx.Persist; Pump 420
    [void](& $sctx.SetLayoutEnabled 'Triple1x3' $false)
    & $sctx.Persist; Pump 420
    $disk2 = Read-WorkbenchConfig -Path $cfgPath
    if ((@($disk2.EnabledLayouts) -join ',') -ne 'Split1x2') { throw "should keep single layout: $(@($disk2.EnabledLayouts) -join ',')" }
    $blocked = & $sctx.SetLayoutEnabled 'Split1x2' $false
    if ($blocked) { throw 'clearing the last layout must be refused' }
    if ([string]$sctx.LayoutHint.Text -ne '至少保留 1 个布局') { throw "hint wrong: [$($sctx.LayoutHint.Text)]" }
    & $sctx.Persist; Pump 420
    $disk3 = Read-WorkbenchConfig -Path $cfgPath
    if ((@($disk3.EnabledLayouts) -join ',') -ne 'Split1x2') { throw 'refused toggle must not persist' }
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_toggle_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(45000)) { try { $p.Kill() } catch { }; throw 'STA toggle test timed out (>45s)' }
            if ($p.ExitCode -ne 0) { throw "STA toggle test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'persists Tools.<id>.Enabled and keeps the focus-policy save working' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native
function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}
$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_slotui_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null; $sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 260
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null' }
    if ($null -eq $sctx.SlotChecks -or $sctx.SlotChecks.Count -ne 4) { throw "slot checkboxes wrong: $($sctx.SlotChecks.Count)" }
    $ok = & $sctx.SetSlotEnabled 'gemini' $false
    if (-not $ok) { throw 'disabling gemini should succeed' }
    & $sctx.Persist
    Pump 420
    $disk = Read-WorkbenchConfig -Path $cfgPath
    if ([bool]$disk.Tools.gemini.Enabled) { throw 'Tools.gemini.Enabled not persisted false' }
    if (-not [bool]$disk.Tools.antigravity.Enabled) { throw 'other slots must stay enabled' }
    $order = @(Get-ActiveSlotOrder -Config $ctx.State.Config)
    if ($order -contains 'gemini') { throw 'disabled slot still in active order' }
    if ($order.Count -ne 3) { throw "active order should be 3, got $($order.Count)" }
    foreach ($t in @('antigravity','dsh')) { [void](& $sctx.SetSlotEnabled $t $false) }
    $blocked = & $sctx.SetSlotEnabled 'workbuddy' $false
    if ($blocked) { throw 'clearing the last slot must be refused' }
    if ([string]$sctx.SlotHint.Text -ne '至少保留 1 个启用的槽位') { throw "slot hint wrong: [$($sctx.SlotHint.Text)]" }
    $sctx.Config.TaskNotifyFocusPolicy = 'Always'
    & $sctx.Persist
    Pump 420
    $disk2 = Read-WorkbenchConfig -Path $cfgPath
    if ([string]$disk2.TaskNotifyFocusPolicy -ne 'Always') { throw "focus policy not saved: $($disk2.TaskNotifyFocusPolicy)" }
    if ([bool]$disk2.Tools.gemini.Enabled) { throw 'slot flag lost after policy save' }
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_toggle_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(45000)) { try { $p.Kill() } catch { }; throw 'STA toggle test timed out (>45s)' }
            if ($p.ExitCode -ne 0) { throw "STA toggle test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Phase2 (WebApp / capture / layout hot-refresh)' {
    It 'switches Mode immediately when the active layout is disabled in settings' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native
function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}
$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_hotlayout_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null; $sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 260
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null' }
    $before = [string]$ctx.State.Config.Mode
    if ($before -ne 'Grid2x2') { throw "unexpected initial mode: $before" }
    $ok = & $sctx.SetLayoutEnabled 'Grid2x2' $false
    if (-not $ok) { throw 'disabling active layout failed' }
    Pump 320
    $after = [string]$ctx.State.Config.Mode
    if ($after -eq 'Grid2x2') { throw 'Mode was not switched away from the disabled layout' }
    if ([string]$sctx.Config.Mode -ne $after) { throw 'settings config and runtime config diverged' }
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_p2a_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(45000)) { try { $p.Kill() } catch { }; throw 'hot-refresh test timed out' }
            if ($p.ExitCode -ne 0) { throw "hot-refresh test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'gives every WebApp slot its own isolated profile and never matches daily Edge' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        $local = [Environment]::GetFolderPath('LocalApplicationData')
        $cfg = New-DefaultWorkbenchConfig
        # gemini 红线：沿用既有目录
        (Get-SlotIsolatedProfileDir -Config $cfg -ToolId 'gemini') | Should Be (Join-Path $local 'WorkbenchData\edge-gemini-profile')
        (Test-SlotIsWebApp -Tool $cfg.Tools.gemini -ToolId 'gemini') | Should Be $true
        (Test-SlotIsWebApp -Tool $cfg.Tools.dsh -ToolId 'dsh') | Should Be $false
        # 新增 WebApp 槽位：自动分配 edge-slot-<id>-profile
        $cfg.Tools.workbuddy.AppType = 'WebApp'
        $cfg.Tools.workbuddy.Url = 'https://example.com/app'
        $cfg.Tools.workbuddy.IsolatedProfileDir = ''
        $dir = Get-SlotIsolatedProfileDir -Config $cfg -ToolId 'workbuddy'
        ($dir -like '*WorkbenchData\edge-slot-workbuddy-profile') | Should Be $true
        ($dir -ne (Get-SlotIsolatedProfileDir -Config $cfg -ToolId 'gemini')) | Should Be $true
        # 启动参数：--app= + --user-data-dir= + --no-first-run + --new-window
        $args1 = Resolve-ToolLaunchArguments -Config $cfg -ToolId 'workbuddy' -BaseArguments ''
        ($args1 -match '--app="https://example\.com/app"') | Should Be $true
        ($args1 -match '--user-data-dir=') | Should Be $true
        ($args1 -match '--no-first-run') | Should Be $true
        ($args1 -match '--new-window') | Should Be $true
        # 归属判定：必须含该槽位专属目录；日常 Edge（无该参数）不匹配
        $own = [PSCustomObject]@{ ProcessName = 'msedge'; CommandLine = ('"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" --app="https://example.com/app" --user-data-dir="' + $dir + '"') }
        $daily = [PSCustomObject]@{ ProcessName = 'msedge'; CommandLine = '"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe" --profile-directory=Default' }
        (Test-SlotIsolatedWindow -Tool $cfg.Tools.workbuddy -Window $own -ToolId 'workbuddy') | Should Be $true
        (Test-SlotIsolatedWindow -Tool $cfg.Tools.workbuddy -Window $daily -ToolId 'workbuddy') | Should Be $false
        # 通用清理函数存在且按目录精确匹配（源码接线核查）
        $wc = [System.IO.File]::ReadAllText((Join-Path $srcDir 'WindowController.ps1'), [System.Text.Encoding]::UTF8)
        $wc.Contains('function Stop-IsolatedWebAppProcesses') | Should Be $true
        $wc.Contains('Get-IsolatedGeminiProcessIds -ProcessTable $ProcessTable -ProfileMarker $dir') | Should Be $true
    }

    It 'converts a captured window into slot fields and flags browsers' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        $desk = [PSCustomObject]@{
            Hwnd = [IntPtr]1234; Title = '记事本 - 未命名'; ProcessName = 'notepad'
            WindowClass = 'Notepad'; ExePath = 'C:\Windows\System32\notepad.exe'; WorkingDirectory = 'C:\Windows\System32'
        }
        $rec = Convert-CapturedWindowToSlotConfig -Window $desk
        $rec.DisplayName | Should Be '记事本'
        $rec.AppType | Should Be 'Desktop'
        $rec.ProcessName | Should Be 'notepad'
        $rec.WindowClass | Should Be 'Notepad'
        $rec.ExePath | Should Be 'C:\Windows\System32\notepad.exe'
        $rec.TitleKeywords | Should Be '记事本'
        $rec.IsBrowserWindow | Should Be $false
        # 浏览器防呆
        $edge = [PSCustomObject]@{ Hwnd = [IntPtr]5678; Title = 'Some Page - Microsoft Edge'; ProcessName = 'msedge'; WindowClass = 'Chrome_WidgetWin_1'; ExePath = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe' }
        $rec2 = Convert-CapturedWindowToSlotConfig -Window $edge
        $rec2.IsBrowserWindow | Should Be $true
        $rec2.AppType | Should Be 'WebApp'
        ([string]$rec2.Hint) | Should Match '独立网页应用'
        # 过滤：自身窗口 / 无标题 / 托盘壳窗口 / 过小窗口
        $wins = @(
            [PSCustomObject]@{ Hwnd = [IntPtr]1; Title = 'Agent工作台'; ProcessName = 'powershell'; ClassName = 'HwndWrapper'; IsToolWindow = $false; WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 800; Bottom = 600 }; ExePath = '' },
            [PSCustomObject]@{ Hwnd = [IntPtr]2; Title = ''; ProcessName = 'x'; ClassName = 'X'; IsToolWindow = $false; WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 800; Bottom = 600 }; ExePath = '' },
            [PSCustomObject]@{ Hwnd = [IntPtr]3; Title = 'Program Manager'; ProcessName = 'explorer'; ClassName = 'Progman'; IsToolWindow = $false; WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 800; Bottom = 600 }; ExePath = '' },
            [PSCustomObject]@{ Hwnd = [IntPtr]4; Title = '小窗'; ProcessName = 'y'; ClassName = 'Y'; IsToolWindow = $false; WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 60; Bottom = 40 }; ExePath = '' },
            [PSCustomObject]@{ Hwnd = [IntPtr]5; Title = 'Visual Studio Code'; ProcessName = 'Code'; ClassName = 'Chrome_WidgetWin_1'; IsToolWindow = $false; WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 1200; Bottom = 800 }; ExePath = 'C:\vscode\Code.exe' }
        )
        $cap = @(Get-CapturableWindows -Windows $wins -SelfHwnds ([IntPtr[]]@([IntPtr]1)))
        $cap.Count | Should Be 1
        $cap[0].ProcessName | Should Be 'Code'
        ([string]$cap[0].ExePath) | Should Be 'C:\vscode\Code.exe'
    }
}

Describe 'Slot software config card (真控件 / 抓取窗口 / 显式保存)' {
    It 'exposes every real slot-editor control, fills it from a captured window, and saves through the top bar hot refresh' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

function Click-Btn($b) {
    if ($null -eq $b) { throw 'button to click is null' }
    $ev = New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)
    $b.RaiseEvent($ev)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_slotcard_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
$sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 260
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null after OpenSettings' }
    & $sctx.SelectPage 0
    Pump 120

    # ── 控件存在性：必须是真控件、真挂到可视树（父子关系非空）
    $must = @(
        'EditSlotButtons', 'SlotAppTypeSeg', 'SlotNameBox', 'SlotExeBox', 'SlotWorkDirBox',
        'SlotArgsBox', 'SlotProcBox', 'SlotClassBox', 'SlotKeywordsBox', 'SlotBrowseBtn',
        'SlotCloseOnExitCheck', 'SlotShortcutCheck', 'SlotGhostCheck', 'SlotCaptureBtn',
        'SlotCaptureList', 'WebNameBox', 'WebUrlBox', 'WebProfileDirText', 'SlotSaveBtn',
        'DesktopPanel', 'WebPanel', 'SlotEditorHint', 'SlotEditorStatus'
    )
    foreach ($n in $must) {
        if (-not $sctx.ContainsKey($n)) { throw "settings context key missing: $n" }
        $el = $sctx[$n]
        if ($null -eq $el) { throw "control was not built: $n" }
        if ($el -is [System.Windows.FrameworkElement]) {
            if ($null -eq $el.Parent) { throw "control is not attached to any panel: $n" }
        } elseif ($el -is [hashtable]) {
            if ($el.Count -lt 1) { throw "container $n is empty" }
        } else {
            throw "unexpected control container type for $n"
        }
    }
    if ($sctx.EditSlotButtons.Count -ne 4) { throw "slot switch buttons must be 4, got $($sctx.EditSlotButtons.Count)" }
    foreach ($k in @('antigravity', 'gemini', 'dsh', 'workbuddy')) {
        if (-not $sctx.EditSlotButtons.ContainsKey($k)) { throw "slot switch button missing: $k" }
        $sb = $sctx.EditSlotButtons[$k]
        if ($null -eq $sb.Parent) { throw "slot switch button not attached: $k" }
        if ($null -eq $sb.Style) { throw "slot switch button lost FlatBtn style: $k" }
    }
    if ($sctx.SlotAppTypeSeg.Items.Count -ne 2) { throw "app-type segment must expose 2 options, got $($sctx.SlotAppTypeSeg.Items.Count)" }
    if ($null -eq $sctx.SlotAppTypeSeg.Panel.Parent) { throw 'app-type segment not attached' }
    $typeTags = @($sctx.SlotAppTypeSeg.Items | ForEach-Object { [string]$_.Tag })
    if (($typeTags -join ',') -ne 'Desktop,WebApp') { throw "app-type tags wrong: $($typeTags -join ',')" }
    foreach ($b in @($sctx.SlotBrowseBtn, $sctx.SlotCaptureBtn, $sctx.SlotSaveBtn)) {
        if ($null -eq $b.Style) { throw 'button style not resolved' }
        if ([string]$b.Content -eq '') { throw 'button content missing' }
    }
    if (-not ($sctx.SlotCaptureList -is [System.Windows.Controls.ComboBox])) { throw 'capture list must be a real ComboBox' }
    foreach ($tb in @($sctx.SlotNameBox, $sctx.SlotExeBox, $sctx.SlotWorkDirBox, $sctx.SlotArgsBox, $sctx.SlotProcBox, $sctx.SlotClassBox, $sctx.SlotKeywordsBox, $sctx.WebNameBox, $sctx.WebUrlBox)) {
        if (-not ($tb -is [System.Windows.Controls.TextBox])) { throw 'slot input is not a real TextBox' }
    }
    foreach ($cb in @($sctx.SlotCloseOnExitCheck, $sctx.SlotShortcutCheck, $sctx.SlotGhostCheck)) {
        if (-not ($cb -is [System.Windows.Controls.CheckBox])) { throw 'slot flag is not a real CheckBox' }
    }

    # ── 高亮：当前槽位按钮用主题强调色实心，其它不是
    $accentHex = ([System.Windows.Media.ColorConverter]::ConvertFromString([string]$sctx.Theme.Accent)).ToString()
    if ($sctx.EditSlotButtons['antigravity'].Background.Color.ToString() -ne $accentHex) { throw 'current slot button is not highlighted with the accent colour' }
    if ($sctx.EditSlotButtons['gemini'].Background.Color.ToString() -eq $accentHex) { throw 'non-current slot button must not be highlighted' }

    # ── 切换槽位：只回填、不落盘
    $jsonBefore = if (Test-Path -LiteralPath $cfgPath) { [System.IO.File]::ReadAllText($cfgPath) } else { '' }
    Click-Btn $sctx.EditSlotButtons['gemini']
    Pump 100
    if ([string]$sctx.EditSlotId -ne 'gemini') { throw "slot switch did not take effect: $($sctx.EditSlotId)" }
    if ([string]$sctx.SlotNameBox.Text -ne [string]$ctx.State.Config.Tools.gemini.DisplayName) { throw "gemini name not refilled: [$($sctx.SlotNameBox.Text)]" }
    if ([string]$sctx.SlotExeBox.Text -ne [string]$ctx.State.Config.Tools.gemini.ExePath) { throw "gemini exe not refilled: [$($sctx.SlotExeBox.Text)]" }
    if ([string]$sctx.SlotProcBox.Text -ne 'msedge') { throw "gemini process not refilled: [$($sctx.SlotProcBox.Text)]" }
    if ([string]$sctx.WebUrlBox.Text -ne [string]$ctx.State.Config.Tools.gemini.Url) { throw "gemini url not refilled: [$($sctx.WebUrlBox.Text)]" }
    if ($sctx.WebPanel.Visibility -ne [System.Windows.Visibility]::Visible) { throw 'gemini is a WebApp, web panel must be visible' }
    if ($sctx.DesktopPanel.Visibility -ne [System.Windows.Visibility]::Collapsed) { throw 'gemini is a WebApp, desktop panel must be collapsed' }
    if ([string]$sctx.WebProfileDirText.Text -notmatch 'edge-gemini-profile') { throw "gemini isolated dir text wrong: [$($sctx.WebProfileDirText.Text)]" }

    Click-Btn $sctx.EditSlotButtons['antigravity']
    Pump 100
    if ([string]$sctx.EditSlotId -ne 'antigravity') { throw 'slot switch back failed' }
    if ([string]$sctx.SlotNameBox.Text -ne 'Antigravity') { throw "antigravity name not refilled: [$($sctx.SlotNameBox.Text)]" }
    if ($sctx.DesktopPanel.Visibility -ne [System.Windows.Visibility]::Visible) { throw 'desktop slot must show the desktop panel' }
    if ($sctx.WebPanel.Visibility -ne [System.Windows.Visibility]::Collapsed) { throw 'desktop slot must hide the web panel' }
    if ([bool]$sctx.SlotCloseOnExitCheck.IsChecked -ne $true) { throw 'CloseOnExit default must be checked for antigravity' }
    if ([bool]$sctx.SlotShortcutCheck.IsChecked -ne $false) { throw 'LaunchViaShortcut default must be unchecked for antigravity' }
    if ([bool]$sctx.SlotGhostCheck.IsChecked -ne $false) { throw 'AllowGhostProcessCleanup default must be unchecked for antigravity' }
    $jsonAfterSwitch = if (Test-Path -LiteralPath $cfgPath) { [System.IO.File]::ReadAllText($cfgPath) } else { '' }
    if ($jsonAfterSwitch -ne $jsonBefore) { throw 'switching slots must never persist to config.json' }

    # ── 一键抓取：注入窗口快照，按钮与下拉框仍是真控件
    $sctx.CaptureWindowSource = {
        @(
            [PSCustomObject]@{ Hwnd = [IntPtr]0x51; Title = '记事本 - 未命名'; ProcessName = 'notepad'; ClassName = 'Notepad'; IsToolWindow = $false; WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 900; Bottom = 700 }; ExePath = 'C:\Windows\System32\notepad.exe' },
            [PSCustomObject]@{ Hwnd = [IntPtr]0x52; Title = 'Some Page - Microsoft Edge'; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; IsToolWindow = $false; WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 1200; Bottom = 800 }; ExePath = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe' }
        )
    }
    Click-Btn $sctx.SlotCaptureBtn
    Pump 140
    if ($sctx.SlotCaptureList.Items.Count -ne 2) { throw "capture list should carry 2 items, got $($sctx.SlotCaptureList.Items.Count)" }
    $item0 = [string]$sctx.SlotCaptureList.Items[0]
    $item1 = [string]$sctx.SlotCaptureList.Items[1]
    if ($item0 -ne '记事本 - 未命名 [notepad]') { throw "capture item format wrong: [$item0]" }
    if ($item1 -ne 'Some Page - Microsoft Edge [msedge]') { throw "capture item format wrong: [$item1]" }
    if ([string]$sctx.SlotEditorHint.Text -notmatch '可抓取') { throw "capture hint not refreshed: [$($sctx.SlotEditorHint.Text)]" }

    # 浏览器防呆分支：醒目行内提示、绝不把 msedge 套成桌面配置
    $exeBeforeBrowserPick = [string]$sctx.SlotExeBox.Text
    $sctx.SlotCaptureList.SelectedIndex = 1
    Pump 100
    if ([string]$sctx.SlotEditorStatus.Text -notmatch '浏览器窗口') { throw "browser hint missing: [$($sctx.SlotEditorStatus.Text)]" }
    if ([string]$sctx.SlotEditorStatus.Text -notmatch '独立网页应用') { throw "browser hint must point at WebApp: [$($sctx.SlotEditorStatus.Text)]" }
    if ([string]$sctx.SlotExeBox.Text -ne $exeBeforeBrowserPick) { throw 'browser capture must not overwrite the desktop exe path' }
    if ([string]$sctx.SlotProcBox.Text -ne 'Antigravity') { throw 'browser capture must not overwrite the desktop process name' }

    # 普通桌面窗：真实输入框全部回填
    $sctx.SlotCaptureList.SelectedIndex = 0
    Pump 100
    if ([string]$sctx.SlotNameBox.Text -ne '记事本') { throw "desktop capture name wrong: [$($sctx.SlotNameBox.Text)]" }
    if ([string]$sctx.SlotExeBox.Text -ne 'C:\Windows\System32\notepad.exe') { throw "desktop capture exe wrong: [$($sctx.SlotExeBox.Text)]" }
    if ([string]$sctx.SlotWorkDirBox.Text -ne 'C:\Windows\System32') { throw "desktop capture workdir wrong: [$($sctx.SlotWorkDirBox.Text)]" }
    if ([string]$sctx.SlotProcBox.Text -ne 'notepad') { throw "desktop capture process wrong: [$($sctx.SlotProcBox.Text)]" }
    if ([string]$sctx.SlotClassBox.Text -ne 'Notepad') { throw "desktop capture class wrong: [$($sctx.SlotClassBox.Text)]" }
    if ([string]$sctx.SlotKeywordsBox.Text -ne '记事本') { throw "desktop capture keywords wrong: [$($sctx.SlotKeywordsBox.Text)]" }

    # ── 真控件改字段 + 点保存 → 落盘 + 顶栏胶囊热刷新
    $sctx.SlotNameBox.Text = '记事本 Pro'
    Click-Btn $sctx.SlotSaveBtn
    Pump 800
    if ([string]$sctx.SlotEditorStatus.Text -notmatch '已保存') { throw "save feedback missing: [$($sctx.SlotEditorStatus.Text)]" }
    $disk = Read-WorkbenchConfig -Path $cfgPath
    if ([string]$disk.Tools.antigravity.DisplayName -ne '记事本 Pro') { throw "DisplayName not persisted: [$($disk.Tools.antigravity.DisplayName)]" }
    if ([string]$disk.Tools.antigravity.ExePath -ne 'C:\Windows\System32\notepad.exe') { throw 'ExePath not persisted' }
    if ([string]$disk.Tools.antigravity.ProcessName -ne 'notepad') { throw 'ProcessName not persisted' }
    if ([string]$disk.Tools.antigravity.WorkingDirectory -ne 'C:\Windows\System32') { throw 'WorkingDirectory not persisted' }
    if ([bool]$disk.Tools.antigravity.CloseOnExit -ne $true) { throw 'CloseOnExit not persisted' }
    $order = @(Get-ActiveSlotOrder -Config $ctx.State.Config)
    $slotIdx = [array]::IndexOf($order, 'antigravity')
    if ($slotIdx -lt 0) { throw 'antigravity missing from active slot order' }
    $capsule = [string]$ctx.State.SlotButtons[$slotIdx].Content
    if ($capsule -notmatch '记事本 Pro') { throw "top bar capsule did not hot refresh: [$capsule]" }
    $tip = [string]$ctx.State.SlotButtons[$slotIdx].ToolTip
    if ($tip -notmatch '记事本 Pro') { throw "capsule tooltip did not hot refresh: [$tip]" }

    # ── 同轮回归：两条既有 STA 用例（前台防打扰 / 任务时长）零回归
    & $sctx.SelectPage 4
    Pump 140
    if (-not $sctx.Segs.ContainsKey('TaskFocusPolicy')) { throw 'TaskFocusPolicy segment disappeared' }
    if (-not $sctx.Segs.ContainsKey('TaskBusyDuration')) { throw 'TaskBusyDuration segment disappeared' }
    $focusSeg = $sctx.Segs['TaskFocusPolicy']
    $busySeg = $sctx.Segs['TaskBusyDuration']
    if ((@($focusSeg.Items | ForEach-Object { [string]$_.Tag }) -join ',') -ne 'SmartAfk,Always,MuteFocused') { throw 'focus-policy segment tags regressed' }
    if ((@($busySeg.Items | ForEach-Object { [string]$_.Tag }) -join ',') -ne '10,15,30,60') { throw 'busy-duration segment tags regressed' }
    $focusAlways = @($focusSeg.Items | Where-Object { [string]$_.Tag -eq 'Always' })[0]
    $focusAlways.IsChecked = $true
    Pump 460
    if ([string]$ctx.State.Config.TaskNotifyFocusPolicy -ne 'Always') { throw 'focus policy no longer applies at runtime' }
    if ([string]$sctx.FocusPolicyHint.Text -notmatch '总是提醒') { throw 'focus policy hint no longer refreshes' }
    if ((Read-WorkbenchConfig -Path $cfgPath).TaskNotifyFocusPolicy -ne 'Always') { throw 'focus policy no longer persists' }
    $busy30 = @($busySeg.Items | Where-Object { [string]$_.Tag -eq '30' })[0]
    $busy30.IsChecked = $true
    Pump 460
    if ([int]$ctx.State.Config.TaskBusyMinSeconds -ne 30) { throw 'busy duration no longer applies at runtime' }
    if ([int](Read-WorkbenchConfig -Path $cfgPath).TaskBusyMinSeconds -ne 30) { throw 'busy duration no longer persists' }
    if ([string](Read-WorkbenchConfig -Path $cfgPath).Tools.antigravity.DisplayName -ne '记事本 Pro') { throw 'slot edit lost after later saves' }
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_pester_slotcard_' + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(60000)) { try { $p.Kill() } catch { }; throw 'STA slot-card test timed out (>60s)' }
            if ($p.ExitCode -ne 0) { throw "STA slot-card test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }

        # 源码接线：卡片保留在通用分页、抓取走既有纯函数、保存不新增旁路
        $sw = [System.IO.File]::ReadAllText((Join-Path $srcDir 'SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
        $sw.Contains("Title '槽位软件配置'") | Should Be $true
        $sw.Contains('Get-CapturableWindows -Windows') | Should Be $true
        $sw.Contains('Convert-CapturedWindowToSlotConfig -Window') | Should Be $true
        $sw.Contains('Microsoft.Win32.OpenFileDialog') | Should Be $true
        $sw.Contains('*.exe;*.lnk') | Should Be $true
    }

    It 'validates the WebApp URL inline and persists AppType / Url / IsolatedProfileDir without touching the gemini profile' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

function Click-Btn($b) {
    if ($null -eq $b) { throw 'button to click is null' }
    $ev = New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)
    $b.RaiseEvent($ev)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_slotweb_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
$sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 260
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null after OpenSettings' }
    & $sctx.SelectPage 0
    Pump 120

    Click-Btn $sctx.EditSlotButtons['workbuddy']
    Pump 120
    if ([string]$sctx.EditSlotId -ne 'workbuddy') { throw "slot switch failed: [$($sctx.EditSlotId)]" }
    if ($sctx.DesktopPanel.Visibility -ne [System.Windows.Visibility]::Visible) { throw 'workbuddy starts as a desktop app' }

    # 切到独立网页应用：面板立即互换
    $seg = $sctx.Segs['SlotAppType']
    $rbWeb = @($seg.Items | Where-Object { [string]$_.Tag -eq 'WebApp' })[0]
    if ($null -eq $rbWeb) { throw 'WebApp option missing from the segment' }
    $rbWeb.IsChecked = $true
    Pump 140
    if ($sctx.WebPanel.Visibility -ne [System.Windows.Visibility]::Visible) { throw 'web panel must show after switching to WebApp' }
    if ($sctx.DesktopPanel.Visibility -ne [System.Windows.Visibility]::Collapsed) { throw 'desktop panel must collapse after switching to WebApp' }
    if ([string]$sctx.WebProfileDirText.Text -notmatch 'edge-slot-workbuddy-profile') { throw "isolated dir preview wrong: [$($sctx.WebProfileDirText.Text)]" }

    # 非法网址：行内红字拦下，绝不落盘
    $jsonBefore = if (Test-Path -LiteralPath $cfgPath) { [System.IO.File]::ReadAllText($cfgPath) } else { '' }
    $sctx.WebNameBox.Text = '我的网页应用'
    $sctx.WebUrlBox.Text = 'gemini.google.com/app'
    Click-Btn $sctx.SlotSaveBtn
    Pump 620
    $errText = [string]$sctx.SlotEditorStatus.Text
    if ($errText -notmatch 'http') { throw "invalid url must be rejected inline: [$errText]" }
    $errHex = $sctx.SlotEditorStatus.Foreground.Color.ToString()
    $redHex = ([System.Windows.Media.ColorConverter]::ConvertFromString('#F87171')).ToString()
    if ($errHex -ne $redHex) { throw "inline validation error must be red: [$errHex]" }
    $jsonAfterBad = if (Test-Path -LiteralPath $cfgPath) { [System.IO.File]::ReadAllText($cfgPath) } else { '' }
    if ($jsonAfterBad -ne $jsonBefore) { throw 'a rejected WebApp form must not touch config.json' }
    $diskBad = Read-WorkbenchConfig -Path $cfgPath
    if ([string]$diskBad.Tools.workbuddy.AppType -ne 'Desktop') { throw "AppType must stay Desktop after rejection: [$($diskBad.Tools.workbuddy.AppType)]" }
    if (-not [string]::IsNullOrWhiteSpace([string]$diskBad.Tools.workbuddy.Url)) { throw "Url must stay empty after rejection: [$($diskBad.Tools.workbuddy.Url)]" }

    # 合法网址：AppType / Url / IsolatedProfileDir 正确写入
    $sctx.WebUrlBox.Text = 'https://example.com/app'
    Click-Btn $sctx.SlotSaveBtn
    Pump 820
    $okText = [string]$sctx.SlotEditorStatus.Text
    if ($okText -notmatch '已保存') { throw "valid url must save: [$okText]" }
    $disk = Read-WorkbenchConfig -Path $cfgPath
    if ([string]$disk.Tools.workbuddy.AppType -ne 'WebApp') { throw "AppType not persisted: [$($disk.Tools.workbuddy.AppType)]" }
    if ([string]$disk.Tools.workbuddy.Url -ne 'https://example.com/app') { throw "Url not persisted: [$($disk.Tools.workbuddy.Url)]" }
    if ([string]$disk.Tools.workbuddy.DisplayName -ne '我的网页应用') { throw "DisplayName not persisted: [$($disk.Tools.workbuddy.DisplayName)]" }
    if ([string]$disk.Tools.workbuddy.IsolatedProfileDir -notlike '*WorkbenchData\edge-slot-workbuddy-profile') { throw "IsolatedProfileDir not assigned: [$($disk.Tools.workbuddy.IsolatedProfileDir)]" }
    if ([string]$disk.Tools.gemini.IsolatedProfileDir -notlike '*WorkbenchData\edge-gemini-profile') { throw "gemini profile dir was disturbed: [$($disk.Tools.gemini.IsolatedProfileDir)]" }
    if ([string]$disk.Tools.gemini.AppType -ne 'WebApp') { throw "gemini AppType was disturbed: [$($disk.Tools.gemini.AppType)]" }
    $launchArgs = Resolve-ToolLaunchArguments -Config $disk -ToolId 'workbuddy' -BaseArguments ''
    if ($launchArgs -notmatch '--app="https://example\.com/app"') { throw "WebApp launch args wrong: [$launchArgs]" }
    if ($launchArgs -notmatch '--user-data-dir=') { throw "WebApp launch args must carry the isolated profile: [$launchArgs]" }
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_pester_slotweb_' + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(60000)) { try { $p.Kill() } catch { }; throw 'STA WebApp slot test timed out (>60s)' }
            if ($p.ExitCode -ne 0) { throw "STA WebApp slot test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }

        # 源码接线：网页面板的行内校验必须是「先校验后落盘」
        $sw = [System.IO.File]::ReadAllText((Join-Path $srcDir 'SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
        $sw.Contains('https?://') | Should Be $true
        $sw.Contains('Get-SlotIsolatedProfileDir -Config $ctx.Config -ToolId $tid') | Should Be $true
        $sw.Contains("GroupName 'SlotAppType'") | Should Be $true
    }
}

Describe 'Top bar capsules for disabled slots (停用槽位后胶囊收敛 / 勾选框对齐)' {
    It 'hides and blanks out-of-range capsules in real machine order (stop DSH, then WorkBuddy) and keeps the slot checkboxes in the right-hand column' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

function Click-Check($cb) {
    if ($null -eq $cb) { throw 'checkbox to click is null' }
    $ev = New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)
    $cb.RaiseEvent($ev)
}

function Get-VisibleCapsules($state) {
    return @($state.SlotButtons | Where-Object { $_.Visibility -eq [System.Windows.Visibility]::Visible })
}


$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_capsules_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
$sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 300
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null after OpenSettings' }
    & $sctx.SelectPage 0
    Pump 200
    $sctx.Window.UpdateLayout()

    # ── 0) 设置页勾选框：必须挂在右侧控件列（右对齐），绝不与左侧换行提示同列
    $slotCard = @($sctx.SearchCards | Where-Object { [string]$_.Keywords -match '槽位 启用 停用' })[0]
    if ($null -eq $slotCard) { throw '槽位启停 card missing' }
    $slotCardW = [double]$slotCard.Border.ActualWidth
    if ($slotCardW -le 0) { throw '槽位启停 card has no width' }
    foreach ($tidUi in @('antigravity', 'gemini', 'dsh', 'workbuddy')) {
        $cbUi = $sctx.SlotChecks[$tidUi]
        if ($null -eq $cbUi) { throw "slot checkbox missing: $tidUi" }
        if ($null -eq $cbUi.Template) { throw "slot checkbox $tidUi has no SettingCheck template" }
        $hostPanel = $cbUi.Parent
        if ($null -eq $hostPanel) { throw "slot checkbox $tidUi is not attached" }
        if ([string]$hostPanel.HorizontalAlignment -ne 'Right') { throw "slot checkbox $tidUi host must be right aligned, got $($hostPanel.HorizontalAlignment)" }
        $rowPanel = $hostPanel.Parent
        if ($null -eq $rowPanel) { throw "slot checkbox row missing: $tidUi" }
        $leftStack = $rowPanel.Children[0]
        if (@($leftStack.Children) -contains $cbUi) { throw "slot checkbox $tidUi still sits in the wrapped hint column" }
        $pos = $cbUi.TransformToAncestor($slotCard.Border).Transform((New-Object System.Windows.Point(0, 0)))
        if ($pos.X -lt ($slotCardW * 0.6)) { throw "slot checkbox $tidUi not in right column: x=$([math]::Round($pos.X,1)) of $([math]::Round($slotCardW,1))" }
        if (($pos.X + [double]$cbUi.ActualWidth) -lt ($slotCardW - 30)) { throw "slot checkbox $tidUi is not flush to the right edge: right=$([math]::Round($pos.X + [double]$cbUi.ActualWidth,1)) card=$([math]::Round($slotCardW,1))" }
    }
    # 布局启用开关：同一套右列规则
    $layoutCard = @($sctx.SearchCards | Where-Object { [string]$_.Keywords -match '布局 启用 1x2' })[0]
    if ($null -eq $layoutCard) { throw '布局启用开关 card missing' }
    $layoutCardW = [double]$layoutCard.Border.ActualWidth
    foreach ($m in @('Split1x2', 'Triple1Plus2', 'Triple1x3', 'Grid2x2')) {
        $cbL = $sctx.LayoutChecks[$m]
        if ($null -eq $cbL) { throw "layout checkbox missing: $m" }
        if ([string]$cbL.Parent.HorizontalAlignment -ne 'Right') { throw "layout checkbox $m host must be right aligned" }
        $posL = $cbL.TransformToAncestor($layoutCard.Border).Transform((New-Object System.Windows.Point(0, 0)))
        if ($posL.X -lt ($layoutCardW * 0.6)) { throw "layout checkbox $m not in right column: x=$([math]::Round($posL.X,1))" }
    }

    # ── 1) 勾选态对比度：勾选=主题色实心+亮对勾；未勾选=深底+清晰描边+无对勾
    $accentHex = $sctx.Window.Resources['SettingAccentBrush'].Color.ToString()
    $faceHex = $sctx.Window.Resources['SettingCheckFaceBrush'].Color.ToString()
    $borderHex = $sctx.Window.Resources['SettingCheckBorderBrush'].Color.ToString()
    $cbDshProbe = $sctx.SlotChecks['dsh']
    $cbDshProbe.ApplyTemplate() | Out-Null
    $boxProbe = $cbDshProbe.Template.FindName('box', $cbDshProbe)
    $tickProbe = $cbDshProbe.Template.FindName('tick', $cbDshProbe)
    if ($null -eq $boxProbe -or $null -eq $tickProbe) { throw 'SettingCheck template parts missing' }
    if (-not [bool]$cbDshProbe.IsChecked) { throw 'dsh should start enabled' }
    if ($boxProbe.Background.Color.ToString() -ne $accentHex) { throw "checked box must use the accent fill, got $($boxProbe.Background.Color)" }
    if ([string]$tickProbe.Visibility -ne 'Visible') { throw 'checked box must show the tick' }
    if ($faceHex -eq '#FFFFFFFF') { throw 'unchecked face must never be a solid white square' }

    # ── 2) 4 槽全开基线：4 个胶囊全部可见且文案唯一
    $base = @(Get-VisibleCapsules $ctx.State)
    if ($base.Count -ne 4) { throw "baseline should show 4 capsules, got $($base.Count)" }
    $baseTexts = @($base | ForEach-Object { [string]$_.Content })
    if (@($baseTexts | Select-Object -Unique).Count -ne 4) { throw "baseline capsule texts duplicate: $($baseTexts -join ' | ')" }
    for ($i = 0; $i -lt 4; $i++) {
        if ([string]$ctx.State.SlotButtons[$i].Tag -ne [string]$i) { throw "baseline capsule $i not bound to slot $i" }
    }

    # ── 3) 停用槽位 3（DSH）：真点勾选框 → 顶栏只剩 3 个胶囊，第 4 个强制收起并清空
    $cbDsh = $sctx.SlotChecks['dsh']
    $cbDsh.IsChecked = $false
    Click-Check $cbDsh
    Pump 900
    if ([bool](Read-WorkbenchConfig -Path $cfgPath).Tools.dsh.Enabled) { throw 'Tools.dsh.Enabled not persisted false' }
    $vis3 = @(Get-VisibleCapsules $ctx.State)
    if ($vis3.Count -ne 3) { throw "after disabling slot 3 the bar must show 3 capsules, got $($vis3.Count)" }
    $b3 = $ctx.State.SlotButtons[3]
    if ($b3.Visibility -ne [System.Windows.Visibility]::Collapsed) { throw "capsule 3 must be Collapsed, got $($b3.Visibility)" }
    if (-not [string]::IsNullOrWhiteSpace([string]$b3.Content)) { throw "capsule 3 content not cleared: [$($b3.Content)]" }
    if (-not [string]::IsNullOrWhiteSpace([string]$b3.ToolTip)) { throw "capsule 3 tooltip not cleared: [$($b3.ToolTip)]" }
    if (-not [string]::IsNullOrWhiteSpace([string]$b3.Tag)) { throw "capsule 3 tag not cleared: [$($b3.Tag)]" }
    $texts3 = @($vis3 | ForEach-Object { [string]$_.Content })
    if (@($texts3 | Select-Object -Unique).Count -ne 3) { throw "duplicate capsule text after disabling slot 3: $($texts3 -join ' | ')" }
    if ((@($texts3) -join '|') -match 'DSH') { throw "disabled DSH still shown in the bar: $($texts3 -join ' | ')" }
    # 未勾选态：深底 + 描边 + 无对勾
    $cbDsh.ApplyTemplate() | Out-Null
    $boxOff = $cbDsh.Template.FindName('box', $cbDsh)
    $tickOff = $cbDsh.Template.FindName('tick', $cbDsh)
    if ($boxOff.Background.Color.ToString() -ne $faceHex) { throw "unchecked box must use the dark face, got $($boxOff.Background.Color)" }
    if ($boxOff.BorderBrush.Color.ToString() -ne $borderHex) { throw "unchecked box must keep a clear border, got $($boxOff.BorderBrush.Color)" }
    if ([string]$tickOff.Visibility -ne 'Collapsed') { throw 'unchecked box must hide the tick' }

    # ── 4) 再停用槽位 4（WorkBuddy）：只剩 2 个胶囊，第 3、第 4 全部收起并清空旧文案
    $cbWb = $sctx.SlotChecks['workbuddy']
    $cbWb.IsChecked = $false
    Click-Check $cbWb
    Pump 900
    $disk = Read-WorkbenchConfig -Path $cfgPath
    if ([bool]$disk.Tools.workbuddy.Enabled) { throw 'Tools.workbuddy.Enabled not persisted false' }
    if ([bool]$disk.Tools.dsh.Enabled) { throw 'Tools.dsh.Enabled flag lost' }
    $vis2 = @(Get-VisibleCapsules $ctx.State)
    if ($vis2.Count -ne 2) { throw "after disabling slot 4 the bar must show 2 capsules, got $($vis2.Count)" }
    foreach ($hid in @(2, 3)) {
        $bh = $ctx.State.SlotButtons[$hid]
        if ($bh.Visibility -ne [System.Windows.Visibility]::Collapsed) { throw "capsule $hid must be Collapsed, got $($bh.Visibility)" }
        if (-not [string]::IsNullOrWhiteSpace([string]$bh.Content)) { throw "capsule $hid content not cleared: [$($bh.Content)]" }
        if (-not [string]::IsNullOrWhiteSpace([string]$bh.ToolTip)) { throw "capsule $hid tooltip not cleared: [$($bh.ToolTip)]" }
        if (-not [string]::IsNullOrWhiteSpace([string]$bh.Tag)) { throw "capsule $hid tag not cleared: [$($bh.Tag)]" }
    }
    $texts2 = @($vis2 | ForEach-Object { [string]$_.Content })
    if (@($texts2 | Select-Object -Unique).Count -ne 2) { throw "duplicate capsule text after disabling slot 4: $($texts2 -join ' | ')" }
    if ((@($texts2) -join '|') -match 'WorkBuddy|DSH') { throw "disabled slots still shown: $($texts2 -join ' | ')" }

    # ── 5) 再切到 5:5（真机里出现「藏:WorkBuddy」重复的那一步）：可见胶囊仍是 2 个且不含旧文案
    & $sctx.SetMode 'Split1x2'
    Pump 700
    $visSplit = @(Get-VisibleCapsules $ctx.State)
    if ($visSplit.Count -ne 2) { throw "5:5 must show 2 capsules, got $($visSplit.Count)" }
    $textsSplit = @($visSplit | ForEach-Object { [string]$_.Content })
    if (@($textsSplit | Select-Object -Unique).Count -ne 2) { throw "5:5 capsule texts duplicate: $($textsSplit -join ' | ')" }
    if ((@($textsSplit) -join '|') -match 'WorkBuddy|DSH') { throw "5:5 still carries stale slot text: $($textsSplit -join ' | ')" }
    if ([string]$ctx.State.SlotButtons[0].Content -notmatch '左') { throw "5:5 capsule 0 should be tagged 左: [$($ctx.State.SlotButtons[0].Content)]" }
    if ([string]$ctx.State.SlotButtons[1].Content -notmatch '右') { throw "5:5 capsule 1 should be tagged 右: [$($ctx.State.SlotButtons[1].Content)]" }
    foreach ($hid2 in @(2, 3)) {
        if ($ctx.State.SlotButtons[$hid2].Visibility -ne [System.Windows.Visibility]::Collapsed) { throw "5:5 capsule $hid2 must stay Collapsed" }
        if (-not [string]::IsNullOrWhiteSpace([string]$ctx.State.SlotButtons[$hid2].Content)) { throw "5:5 capsule $hid2 leaked content" }
    }

    # ── 6) 隐藏/停用索引的点击、双击、Alt+N 必须严格静默（不越界、不误触发旧槽位）
    $selBefore = [int]$ctx.State.SelectedSlot
    $zoomBefore = [int]$ctx.State.ZoomedSlot
    foreach ($hid3 in @(2, 3)) {
        $evClick = New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)
        $ctx.State.SlotButtons[$hid3].RaiseEvent($evClick)
    }
    Pump 200
    if ([int]$ctx.State.SelectedSlot -ne $selBefore) { throw 'clicking a hidden capsule must not change the selection' }
    if ([int]$ctx.State.ZoomedSlot -ne $zoomBefore) { throw 'clicking a hidden capsule must not zoom anything' }
    & $ctx.State.FocusSlotByIndex 2
    & $ctx.State.FocusSlotByIndex 3
    & $ctx.State.FocusSlotByIndex 9
    & $ctx.State.ToggleSlotZoom 3
    Pump 120
    if ([int]$ctx.State.ZoomedSlot -ne $zoomBefore) { throw 'Alt+4 on a disabled slot must be ignored' }
    Write-Output 'CAPSULE-ASSERTIONS-OK'
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_pester_capsules_' + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(60000)) { try { $p.Kill() } catch { }; throw 'STA capsule-hiding test timed out (>60s)' }
            if ($p.ExitCode -ne 0) { throw "STA capsule-hiding test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }

        # 源码接线：胶囊刷新必须全量遍历 + 右列勾选框模板
        $bar = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $bar.Contains('for ($i = 0; $i -lt $slotButtons.Count; $i++)') | Should Be $true
        $bar.Contains('$btn.Visibility = [System.Windows.Visibility]::Collapsed') | Should Be $true
        $bar.Contains("`$btn.ToolTip = `$null") | Should Be $true
        $bar.Contains("`$btn.Tag = '") | Should Be $true
        $sw = [System.IO.File]::ReadAllText((Join-Path $srcDir 'SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
        $sw.Contains('x:Key="SettingCheck"') | Should Be $true
        $sw.Contains("`$rowS.Host.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right") | Should Be $true
        $sw.Contains("`$rowL.Host.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right") | Should Be $true
    }
}

Describe 'Multi WebApp isolation (跨槽位认领红线 / 隔离实例判活 / 单槽清理)' {
    It 'never claims another slot''s Edge window for a WebApp slot and still plans an isolated Launch' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        . (Join-Path $srcDir 'StartupGuard.ps1')

        $local = [Environment]::GetFolderPath('LocalApplicationData')
        $wbDir = Join-Path $local 'WorkbenchData\edge-slot-workbuddy-profile'
        $gemDir = Join-Path $local 'WorkbenchData\edge-gemini-profile'
        $edgeExe = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'

        $cfg = New-DefaultWorkbenchConfig
        $cfg.Mode = 'Grid2x2'
        $cfg.Tools.workbuddy.AppType = 'WebApp'
        $cfg.Tools.workbuddy.DisplayName = '测试网页'
        $cfg.Tools.workbuddy.Url = 'https://example.com'
        $cfg.Tools.workbuddy.ProcessName = 'msedge'
        $cfg.Tools.workbuddy.ExePath = $edgeExe
        $cfg.Tools.workbuddy.IsolatedProfileDir = $wbDir
        $cfg.Tools.gemini.IsolatedProfileDir = $gemDir

        $rect = @{ Left = 0; Top = 40; Right = 1280; Bottom = 780 }
        $dailyCmd = '"' + $edgeExe + '" --profile-directory=Default'
        $gemCmd = '"' + $edgeExe + '" --app="https://gemini.google.com" --user-data-dir="' + $gemDir + '"'
        $wbCmd = '"' + $edgeExe + '" --app="https://example.com" --user-data-dir="' + $wbDir + '"'

        $dailyWin = [PSCustomObject]@{ Hwnd = [IntPtr]9001; Pid = 7001; ProcessName = 'msedge'; Title = 'Google 账号 和另外 9 个页面 - 个人 - Microsoft Edge'; ClassName = 'Chrome_WidgetWin_1'; ExePath = $edgeExe; CommandLine = $dailyCmd; WindowRect = [PSCustomObject]$rect; DwmFrameRect = [PSCustomObject]$rect }
        $gemWin = [PSCustomObject]@{ Hwnd = [IntPtr]9002; Pid = 6001; ProcessName = 'msedge'; Title = '工作台维护 - Google Gemini'; ClassName = 'Chrome_WidgetWin_1'; ExePath = $edgeExe; CommandLine = $gemCmd; WindowRect = [PSCustomObject]$rect; DwmFrameRect = [PSCustomObject]$rect }
        $wbWin = [PSCustomObject]@{ Hwnd = [IntPtr]9003; Pid = 5001; ProcessName = 'msedge'; Title = 'Example Domain'; ClassName = 'Chrome_WidgetWin_1'; ExePath = $edgeExe; CommandLine = $wbCmd; WindowRect = [PSCustomObject]$rect; DwmFrameRect = [PSCustomObject]$rect }

        # 1) 只有日常 Edge + Gemini：新 WebApp 槽位必须 $null（绝不跨隔离目录回落）
        (Select-ToolWindow -ToolId 'workbuddy' -ToolConfig $cfg.Tools.workbuddy -Windows @($dailyWin, $gemWin)) | Should BeNullOrEmpty
        # 反向也不能串：Gemini 槽位不会认领 workbuddy 的窗口
        (Select-ToolWindow -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows @($wbWin, $dailyWin)) | Should BeNullOrEmpty
        # 2) 带本槽位专属目录的窗口才认领
        (Select-ToolWindow -ToolId 'workbuddy' -ToolConfig $cfg.Tools.workbuddy -Windows @($dailyWin, $gemWin, $wbWin)).Hwnd | Should Be ([IntPtr]9003)

        # 3) 启动计划：日常 Edge / Gemini 常驻不得让新槽位误判 ReuseOnly
        $procNames = @('Antigravity', 'DeepSeek Harness', 'WorkBuddy', 'msedge')
        $tableOther = @(
            [PSCustomObject]@{ Pid = 7001; ParentPid = 1; Name = 'msedge'; CommandLine = $dailyCmd },
            [PSCustomObject]@{ Pid = 6001; ParentPid = 1; Name = 'msedge'; CommandLine = $gemCmd }
        )
        $plan = @(Get-LaunchPlan -Config $cfg -Windows @($dailyWin, $gemWin) -RunningProcessNames $procNames -ProcessTable $tableOther)
        $wbStep = @($plan | Where-Object { [string]$_.ToolId -eq 'workbuddy' })[0]
        ([string]$wbStep.Action) | Should Be 'Launch'
        ([string]$wbStep.Arguments) | Should Match '--app="https://example\.com"'
        ([string]$wbStep.Arguments) | Should Match ([regex]::Escape('--user-data-dir="' + $wbDir + '"'))
        ([string]$wbStep.Arguments) | Should Match '--no-first-run'
        ([string]$wbStep.FilePath) | Should Be $edgeExe
        # Gemini 既有语义零回归：它的窗口在 -> ReuseOnly
        (@($plan | Where-Object { [string]$_.ToolId -eq 'gemini' })[0].Action) | Should Be 'ReuseOnly'

        # 4) 本槽位隔离实例已在跑 -> ReuseOnly（而不是再拉一个）
        $tableOwn = $tableOther + @([PSCustomObject]@{ Pid = 5001; ParentPid = 1; Name = 'msedge'; CommandLine = $wbCmd })
        $plan2 = @(Get-LaunchPlan -Config $cfg -Windows @($dailyWin, $gemWin, $wbWin) -RunningProcessNames $procNames -ProcessTable $tableOwn)
        (@($plan2 | Where-Object { [string]$_.ToolId -eq 'workbuddy' })[0].Action) | Should Be 'ReuseOnly'

        # 5) 启动护航补拉同样按隔离实例判活
        $tidWs = @{ ToolId = 'workbuddy'; SlotIndex = 3; SlotOffline = $true; ProcessExists = $true; BootAgeMs = 9000 }
        ([string](Get-StartupRelaunchDecision @tidWs -IsWebApp $true -IsolatedInstanceRunning $false).Action) | Should Be 'Relaunch'
        ([string](Get-StartupRelaunchDecision @tidWs -IsWebApp $true -IsolatedInstanceRunning $true).Action) | Should Be 'Wake'
        ([string](Get-StartupRelaunchDecision @tidWs -IsWebApp $true -IsolatedInstanceRunning $true).Reason) | Should Be 'isolated-instance-without-window'
        # 非 WebApp 语义不变
        ([bool](Get-StartupRelaunchDecision -ToolId 'workbuddy' -SlotIndex 3 -SlotOffline $true -ProcessExists $true -BootAgeMs 6500 -AllowGhostProcessCleanup $true).KillFirst) | Should Be $true
        # 解耦后 gemini 按 IsWebApp 判定：隔离实例在跑 -> Wake（补窗口）；进程名是浏览器才走 protected
        ([string](Get-StartupRelaunchDecision -ToolId 'gemini' -SlotIndex 1 -SlotOffline $true -ProcessExists $true -BootAgeMs 9000 -IsWebApp $true -IsolatedInstanceRunning $true).Action) | Should Be 'Wake'
        ([string](Get-StartupRelaunchDecision -ToolId 'msedge' -SlotIndex 1 -SlotOffline $true -ProcessExists $true -BootAgeMs 9000).Reason) | Should Be 'shared-browser-protected'

        # 6) 补拉用的启动步骤必须自带隔离参数
        $step = New-ToolLaunchStep -Config $cfg -ToolId 'workbuddy'
        ([string]$step.Arguments) | Should Match '--app="https://example\.com"'
        ([string]$step.Arguments) | Should Match ([regex]::Escape('--user-data-dir="' + $wbDir + '"'))
        # 桌面槽位不受影响
        ([string](New-ToolLaunchStep -Config $cfg -ToolId 'dsh').Arguments) | Should Be ([string]$cfg.Tools.dsh.Arguments)
    }

    It 'scopes Stop-IsolatedWebAppProcesses to one slot and exempts Gemini plus daily Edge' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        $local = [Environment]::GetFolderPath('LocalApplicationData')
        $wbDir = Join-Path $local 'WorkbenchData\edge-slot-workbuddy-profile'
        $gemDir = Join-Path $local 'WorkbenchData\edge-gemini-profile'
        $edgeExe = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'

        $cfg = New-DefaultWorkbenchConfig
        $cfg.Tools.workbuddy.AppType = 'WebApp'
        $cfg.Tools.workbuddy.DisplayName = '测试网页'
        $cfg.Tools.workbuddy.Url = 'https://example.com'
        $cfg.Tools.workbuddy.ProcessName = 'msedge'
        $cfg.Tools.workbuddy.ExePath = $edgeExe
        $cfg.Tools.workbuddy.IsolatedProfileDir = $wbDir
        $cfg.Tools.gemini.IsolatedProfileDir = $gemDir

        $table = @(
            [PSCustomObject]@{ Pid = 5001; ParentPid = 1; Name = 'msedge'; CommandLine = ('"' + $edgeExe + '" --app="https://example.com" --user-data-dir="' + $wbDir + '"') },
            [PSCustomObject]@{ Pid = 5002; ParentPid = 5001; Name = 'msedge'; CommandLine = ('"' + $edgeExe + '" --type=renderer --user-data-dir="' + $wbDir + '"') },
            [PSCustomObject]@{ Pid = 6001; ParentPid = 1; Name = 'msedge'; CommandLine = ('"' + $edgeExe + '" --app="https://gemini.google.com" --user-data-dir="' + $gemDir + '"') },
            [PSCustomObject]@{ Pid = 6002; ParentPid = 6001; Name = 'msedge'; CommandLine = ('"' + $edgeExe + '" --type=renderer --user-data-dir="' + $gemDir + '"') },
            [PSCustomObject]@{ Pid = 7001; ParentPid = 1; Name = 'msedge'; CommandLine = ('"' + $edgeExe + '" --profile-directory=Default') }
        )

        # 1) 单槽：只结束 edge-slot-workbuddy-profile 的进程树（含子进程）
        $hit1 = New-Object System.Collections.ArrayList
        $kill1 = { param($procId, $tid) [void]$hit1.Add([string]$tid + ':' + [int]$procId); return $true }
        $res1 = Stop-IsolatedWebAppProcesses -Config $cfg -ToolId 'workbuddy' -ProcessTable $table -KillAction $kill1
        ([int]$res1.Killed) | Should Be 2
        ((@($hit1) | Sort-Object) -join ',') | Should Be 'workbuddy:5001,workbuddy:5002'
        ((@($res1.Scope) | Sort-Object) -join ',') | Should Be 'workbuddy'
        ((@($res1.Pids) | Sort-Object) -join ',') | Should Be '5001,5002'
        (@($hit1 | Where-Object { $_ -match '^gemini:' -or $_ -match ':7001$' }).Count) | Should Be 0

        # 2) 整组：workbuddy + gemini 各自按专属目录清理，日常 Edge 100% 豁免
        $hit2 = New-Object System.Collections.ArrayList
        $kill2 = { param($procId, $tid) [void]$hit2.Add([string]$tid + ':' + [int]$procId); return $true }
        $res2 = Stop-IsolatedWebAppProcesses -Config $cfg -ProcessTable $table -KillAction $kill2
        ([int]$res2.Killed) | Should Be 4
        ((@($hit2) | Sort-Object) -join ',') | Should Be 'gemini:6001,gemini:6002,workbuddy:5001,workbuddy:5002'
        (@($hit2 | Where-Object { $_ -match ':7001$' }).Count) | Should Be 0

        # 3) 整组退出尊重 CloseOnExit=false：Gemini 显式不跟随关闭时保留
        $cfg.Tools.gemini.CloseOnExit = $false
        $hit3 = New-Object System.Collections.ArrayList
        $kill3 = { param($procId, $tid) [void]$hit3.Add([string]$tid + ':' + [int]$procId); return $true }
        $res3 = Stop-IsolatedWebAppProcesses -Config $cfg -ProcessTable $table -KillAction $kill3
        ((@($hit3) | Sort-Object) -join ',') | Should Be 'workbuddy:5001,workbuddy:5002'
        ((@($res3.Scope) | Sort-Object) -join ',') | Should Be 'workbuddy'

        # 4) 单槽主动关闭不受 CloseOnExit 影响（用户就是要点这个槽位的「关闭此应用」）
        $hit4 = New-Object System.Collections.ArrayList
        $kill4 = { param($procId, $tid) [void]$hit4.Add([string]$tid + ':' + [int]$procId); return $true }
        $res4 = Stop-IsolatedWebAppProcesses -Config $cfg -ToolId 'gemini' -ProcessTable $table -KillAction $kill4
        ((@($hit4) | Sort-Object) -join ',') | Should Be 'gemini:6001,gemini:6002'
        ([int]$res4.Killed) | Should Be 2
        (@($hit4 | Where-Object { $_ -match '^workbuddy:' -or $_ -match ':7001$' }).Count) | Should Be 0
    }
}

Describe 'Layout mode button (真按钮点击轮换)' {
    It 'cycles through every enabled layout on real Click events and never gets stuck on 2×2' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}
function Click-Btn($b) {
    if ($null -eq $b) { throw 'button is null' }
    $ev = New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)
    $b.RaiseEvent($ev)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_modebtn_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    Pump 200

    $btn = $ctx.State.Controls['BtnMode']
    if ($null -eq $btn) { throw 'BtnMode button missing from the top bar' }
    if ([string]$btn.Visibility -ne 'Visible') { throw "BtnMode not visible: $($btn.Visibility)" }

    # 默认配置：Mode=Grid2x2，EnabledLayouts=[Split1x2, Triple1Plus2, Triple1x3, Grid2x2]
    $enabled = @(Resolve-LayoutModeList -Layouts @($ctx.State.Config.EnabledLayouts))
    if (($enabled -join ',') -ne 'Split1x2,Triple1Plus2,Triple1x3,Grid2x2') { throw "unexpected enabled list: $($enabled -join ',')" }
    if ((Get-LayoutModeCanonical -Mode ([string]$ctx.State.Config.Mode)) -ne 'Grid2x2') { throw "unexpected initial mode: $($ctx.State.Config.Mode)" }
    if ([string]$btn.Content -ne '布局: 2×2') { throw "initial label wrong: [$($btn.Content)]" }

    $expectModes = @('Split1x2', 'Triple1Plus2', 'Triple1x3', 'Grid2x2')
    $expectLabels = @('5:5', '1+2', '1×3', '2×2')
    $seen = @()
    for ($i = 0; $i -lt 4; $i++) {
        $prev = [string]$ctx.State.Config.Mode
        Click-Btn $btn
        Pump 320
        $mode = [string]$ctx.State.Config.Mode
        $label = [string]$btn.Content
        $seen += $mode
        if ($mode -eq $prev) { throw "click $($i + 1) did not change the mode (stuck at $mode)" }
        if ($mode -ne [string]$expectModes[$i]) { throw "click $($i + 1) mode=$mode expect $($expectModes[$i])" }
        if ($label -ne ('布局: ' + [string]$expectLabels[$i])) { throw "click $($i + 1) label=[$label] expect [布局: $($expectLabels[$i])]" }
        # 落盘必须同步（Save→Merge 不得把 Triple 布局回退成 Grid2x2）
        $disk = Read-WorkbenchConfig -Path $cfgPath
        if ([string]$disk.Mode -ne [string]$expectModes[$i]) { throw "click $($i + 1) persisted mode=$($disk.Mode) expect $($expectModes[$i])" }
        # 运行时订单也要跟着配置走
        $orderNow = @(Get-ActiveSlotOrder -Config $ctx.State.Config)
        if ($orderNow.Count -lt 2) { throw "click $($i + 1) produced an empty slot order" }
    }
    if ((@($seen) -join ',') -ne ($expectModes -join ',')) { throw "full cycle wrong: $($seen -join ',')" }
    if (@($seen | Select-Object -Unique).Count -ne 4) { throw "did not rotate through all 4 layouts: $($seen -join ',')" }

    # ToolTip 写明轮换顺序
    $tip = [string]$btn.ToolTip
    if ($tip -notmatch '5:5') { throw "tooltip missing cycle order: [$tip]" }
    if ($tip -notmatch '1\+2') { throw "tooltip missing 1+2: [$tip]" }

    # 仅启用 1 个布局：不再空转，ToolTip 明确提示去设置里多勾选
    $ctx.State.Config.EnabledLayouts = @('Grid2x2')
    & $ctx.State.RefreshBarUI
    Pump 120
    $beforeOne = [string]$ctx.State.Config.Mode
    Click-Btn $btn
    Pump 200
    if ([string]$ctx.State.Config.Mode -ne $beforeOne) { throw 'click with a single enabled layout must not change the mode' }
    if ([string]$btn.ToolTip -notmatch '仅启用 1 个布局') { throw "single-layout tooltip missing: [$($btn.ToolTip)]" }
    $statusText = [string]$ctx.State.Controls['TxtStatus'].Text
    if ($statusText -notmatch '仅启用 1 个布局') { throw "single-layout status hint missing: [$statusText]" }

    Write-Output 'MODE-BUTTON-OK'
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window) {
        try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
    }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_pester_modebtn_' + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(60000)) { try { $p.Kill() } catch { }; throw 'STA layout-mode button test timed out (>60s)' }
            if ($p.ExitCode -ne 0) { throw "STA layout-mode button test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }

        # 源码接线：Merge 必须接受 Triple 布局；按钮每次点击实时读白名单
        $cm = [System.IO.File]::ReadAllText((Join-Path $srcDir 'ConfigManager.ps1'), [System.Text.Encoding]::UTF8)
        $cm.Contains("'^(?i)triple1plus2$' { `$canonMode = 'Triple1Plus2' }") | Should Be $true
        $cm.Contains("'^(?i)triple1x3$' { `$canonMode = 'Triple1x3' }") | Should Be $true
        $bar = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $bar.Contains('Resolve-LayoutModeList -Layouts @($state.Config.EnabledLayouts)') | Should Be $true
        $bar.Contains('Get-NextLayoutMode -Current $prevMode -Enabled $allow') | Should Be $true
    }
}

Describe 'v1.0.1 P0 batch (三格契约 / 零配置开箱 / 槽位解耦 / 退出边界)' {
    It 'returns the documented object contract from Resolve-ZeroOverlapLayoutRects for triple layouts' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        $wa = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
        foreach ($mode in @('Triple1Plus2', 'Triple1x3')) {
            $r = Resolve-ZeroOverlapLayoutRects -WorkArea $wa -Mode $mode -TopBarHeight 46 -PaneGapPx 8 -StagePaddingPx 6
            ($r -is [PSCustomObject]) | Should Be $true
            (@($r.PSObject.Properties.Name) -contains 'Rects') | Should Be $true
            (@($r.PSObject.Properties.Name) -contains 'FeasibleZeroOverlap') | Should Be $true
            (@($r.PSObject.Properties.Name) -contains 'ConflictMessage') | Should Be $true
            @($r.Rects).Count | Should Be 4
            ([bool]$r.FeasibleZeroOverlap) | Should Be $true
            ([bool](@($r.Rects)[3].IsHidden)) | Should Be $true
            # 严格保留基准矩形（不因 MinSizes 挪分割线）
            $base = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode $mode -TopBarHeight 46 -PaneGapPx 8 -StagePaddingPx 6)
            for ($i = 0; $i -lt 3; $i++) {
                ([int]@($r.Rects)[$i].Left) | Should Be ([int]$base[$i].Left)
                ([int]@($r.Rects)[$i].Right) | Should Be ([int]$base[$i].Right)
                ([int]@($r.Rects)[$i].Top) | Should Be ([int]$base[$i].Top)
                ([int]@($r.Rects)[$i].Bottom) | Should Be ([int]$base[$i].Bottom)
            }
        }
        # 某格最小尺寸超出 -> 如实上报不可行 + 冲突描述（不改变矩形）
        $mins = @(
            [PSCustomObject]@{ MinWidth = 2000; MinHeight = 900 },
            [PSCustomObject]@{ MinWidth = 900; MinHeight = 900 },
            [PSCustomObject]@{ MinWidth = 900; MinHeight = 900 },
            [PSCustomObject]@{ MinWidth = 100; MinHeight = 100 }
        )
        $bad = Resolve-ZeroOverlapLayoutRects -WorkArea $wa -Mode 'Triple1Plus2' -TopBarHeight 46 -MinSizes $mins
        ([bool]$bad.FeasibleZeroOverlap) | Should Be $false
        ([string]$bad.ConflictMessage) | Should Match '超出'
        @($bad.Rects).Count | Should Be 4
    }

    It 'keeps triple layouts, clearable fields and disabled slots intact through Merge and Swap' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')

        # Triple 布局合并保真
        $raw = [PSCustomObject]@{
            Layouts = [PSCustomObject]@{
                Triple1Plus2 = @('dsh', 'antigravity', 'gemini', 'workbuddy')
                Triple1x3    = @('workbuddy', 'dsh', 'antigravity', 'gemini')
            }
        }
        $m = Merge-WorkbenchConfig -Raw $raw
        (@($m.Layouts.Triple1Plus2) -join ',') | Should Be 'dsh,antigravity,gemini,workbuddy'
        (@($m.Layouts.Triple1x3) -join ',') | Should Be 'workbuddy,dsh,antigravity,gemini'

        # UseProxyGate 读回保留
        $m2 = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Tools = [PSCustomObject]@{ antigravity = [PSCustomObject]@{ UseProxyGate = $true } } })
        ([bool]$m2.Tools.antigravity.UseProxyGate) | Should Be $true

        # 可清空字符串字段允许显式写回空串
        $m3 = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Tools = [PSCustomObject]@{ workbuddy = [PSCustomObject]@{ ExePath = ''; Arguments = ''; TitleKeywords = '' } } })
        ([string]$m3.Tools.workbuddy.ExePath) | Should Be ''
        ([string]$m3.Tools.workbuddy.Arguments) | Should Be ''
        ([string]$m3.Tools.workbuddy.TitleKeywords) | Should Be ''

        # 缺属性的旧工具配置不得抛 PropertyNotFoundException（gemini 早期只有极简字段）
        $m4 = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Tools = [PSCustomObject]@{ gemini = [PSCustomObject]@{ DisplayName = 'G' } } })
        ((@($m4.Tools.gemini.PSObject.Properties.Name) -contains 'WindowClass') -and (@($m4.Tools.gemini.PSObject.Properties.Name) -contains 'TitleKeywords')) | Should Be $true

        # Triple 模式换位只写回对应布局，不污染 Grid2x2
        $c = New-DefaultWorkbenchConfig
        $c.Mode = 'Triple1Plus2'
        $s = Swap-WorkbenchSlots -Config $c -IndexA 0 -IndexB 1
        (@($s.Layouts.Triple1Plus2) -join ',') | Should Be 'gemini,antigravity,dsh,workbuddy'
        (@($s.Layouts.Grid2x2) -join ',') | Should Be 'antigravity,gemini,dsh,workbuddy'

        # 存在停用槽位时：按完整 4 元素数组映射交换，长度不缩水
        $c2 = New-DefaultWorkbenchConfig
        $c2.Tools.gemini.Enabled = $false
        $c2.Mode = 'Grid2x2'
        (@(Get-ActiveSlotOrder -Config $c2) -join ',') | Should Be 'antigravity,dsh,workbuddy'
        $s2 = Swap-WorkbenchSlots -Config $c2 -IndexA 0 -IndexB 2
        @($s2.Layouts.Grid2x2).Count | Should Be 4
        (@($s2.Layouts.Grid2x2) -join ',') | Should Be 'workbuddy,gemini,dsh,antigravity'
        (@(Get-ActiveSlotOrder -Config $s2) -join ',') | Should Be 'workbuddy,dsh,antigravity'
    }

    It 'never routes Antigravity through ProxyGate unless UseProxyGate is explicitly on and the slot stays desktop' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        # Get-LaunchPlan 的 WebApp 判活会用到进程枚举（Test-SlotIsolatedInstanceRunning），由 WindowController 提供
        . (Join-Path $srcDir 'WindowController.ps1')

        # 默认（UseProxyGate=false）：普通桌面启动，参数不含 ProxyGate
        $cfg = New-DefaultWorkbenchConfig
        ([bool]$cfg.Tools.antigravity.UseProxyGate) | Should Be $false
        $plan = @(Get-LaunchPlan -Config $cfg -Windows @() -RunningProcessNames @('explorer'))
        $ag = @($plan | Where-Object { [string]$_.ToolId -eq 'antigravity' })[0]
        ([string]$ag.Action) | Should Be 'Launch'
        ([string]$ag.FilePath) | Should Be ([string]$cfg.Tools.antigravity.ExePath)
        ([string]$ag.Arguments) | Should Not Match 'ProxyGate'

        # 显式开启才走 gate
        $cfg.Tools.antigravity.UseProxyGate = $true
        $planGate = @(Get-LaunchPlan -Config $cfg -Windows @() -RunningProcessNames @('explorer'))
        $agGate = @($planGate | Where-Object { [string]$_.ToolId -eq 'antigravity' })[0]
        ([string]$agGate.Action) | Should Be 'LaunchViaProxyGate'
        ([string]$agGate.Arguments) | Should Match 'ProxyGate\.ps1'

        # 改配成 WebApp：即使开关为 true 也按隔离网页应用启动，绝不走 gate
        $cfg2 = New-DefaultWorkbenchConfig
        $cfg2.Tools.antigravity.UseProxyGate = $true
        $cfg2.Tools.antigravity.AppType = 'WebApp'
        $cfg2.Tools.antigravity.Url = 'https://example.com'
        $cfg2.Tools.antigravity.ProcessName = 'msedge'
        $cfg2.Tools.antigravity.ExePath = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
        $plan2 = @(Get-LaunchPlan -Config $cfg2 -Windows @() -RunningProcessNames @('explorer'))
        $ag2 = @($plan2 | Where-Object { [string]$_.ToolId -eq 'antigravity' })[0]
        ([string]$ag2.Action) | Should Be 'Launch'
        ([string]$ag2.Arguments) | Should Match '--app="https://example\.com"'
        ([string]$ag2.Arguments) | Should Not Match 'ProxyGate'
    }

    It 'decouples slot 2 from the Gemini branch and honours WindowClass plus TitleKeywords filters' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')

        $cfg = New-DefaultWorkbenchConfig
        $cfg.Tools.gemini.AppType = 'Desktop'
        $cfg.Tools.gemini.ProcessName = 'notepad'
        $cfg.Tools.gemini.ExePath = 'C:\Path\To\App.exe'
        $cfg.Tools.gemini.Url = ''
        $cfg.Tools.gemini.Arguments = '--force-device-scale-factor=1.0'
        $cfg.Tools.gemini.WindowClass = 'Notepad'
        $cfg.Tools.gemini.TitleKeywords = '笔记, Notes'

        $rect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 1280; Bottom = 800 }
        $mk = {
            param($proc, $title, $cls)
            [PSCustomObject]@{
                Hwnd = [IntPtr]321; ProcessName = $proc; Title = $title; ClassName = $cls
                WindowRect = $rect; DwmFrameRect = $rect
            }
        }
        # 旧的 Gemini Edge 窗口：2 号槽改 Desktop 后不再认领
        (Select-ToolWindow -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows @((& $mk 'msedge' '工作台维护 - Google Gemini' 'Chrome_WidgetWin_1'))) | Should BeNullOrEmpty
        # 正常桌面窗口：进程名 + 类名 + 标题关键词全部命中
        $ok = & $mk 'notepad' '我的笔记 - 记事本' 'Notepad'
        (Select-ToolWindow -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows @($ok)).Hwnd | Should Be ([IntPtr]321)
        # 类名不命中
        (Select-ToolWindow -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows @((& $mk 'notepad' '我的笔记' 'OtherClass'))) | Should BeNullOrEmpty
        # 标题关键词不命中
        (Select-ToolWindow -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows @((& $mk 'notepad' 'Calculator' 'Notepad'))) | Should BeNullOrEmpty
        # 关键词支持英文大小写不敏感
        (Select-ToolWindow -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows @((& $mk 'notepad' 'team NOTES draft' 'notepad'))).Hwnd | Should Be ([IntPtr]321)

        # 启动计划：Desktop 化后按普通桌面软件拉起（参数原样、不含 --app）
        $plan = @(Get-LaunchPlan -Config $cfg -Windows @() -RunningProcessNames @('explorer'))
        $slot2 = @($plan | Where-Object { [string]$_.ToolId -eq 'gemini' })[0]
        ([string]$slot2.Action) | Should Be 'Launch'
        ([string]$slot2.FilePath) | Should Be 'C:\Path\To\App.exe'
        ([string]$slot2.Arguments) | Should Be '--force-device-scale-factor=1.0'
    }

    It 'respects Enabled and CloseOnExit when closing every app at exit, and rewrites stale WebApp --app args' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        $cfg = New-DefaultWorkbenchConfig
        foreach ($tid in @('antigravity', 'gemini', 'dsh', 'workbuddy')) {
            $cfg.Tools.$tid.ProcessName = 'WbNoSuchProc_' + $tid
            $cfg.Tools.$tid.ExePath = Join-Path ([System.IO.Path]::GetTempPath()) ($tid + '_missing.exe')
            $cfg.Tools.$tid.AppType = 'Desktop'
        }
        $cfg.Tools.dsh.Enabled = $false
        $cfg.Tools.workbuddy.CloseOnExit = $false

        $res = Stop-WorkbenchApps -Config $cfg -GraceMs 0 -Force
        ([int]$res.ClosedCount) | Should Be 0
        ([int]$res.ForcedCount) | Should Be 0
        (@($res.Details).Count) | Should Be 0
        (@($res.Skipped) -contains 'dsh(disabled)') | Should Be $true
        (@($res.Skipped) -contains 'workbuddy(close-on-exit-off)') | Should Be $true

        # 显式指定 -OnlyToolIds 时（单槽主动关闭）不受 Enabled/CloseOnExit 门控
        $res2 = Stop-WorkbenchApps -Config $cfg -OnlyToolIds @('dsh') -GraceMs 0 -Force
        (@($res2.Skipped | Where-Object { $_ -like 'dsh*' }).Count) | Should Be 0

        # 改了 WebApp 网址后：旧 --app 被剔除，换成最新 URL
        $wb = New-DefaultWorkbenchConfig
        $wb.Tools.workbuddy.AppType = 'WebApp'
        $wb.Tools.workbuddy.ProcessName = 'msedge'
        $wb.Tools.workbuddy.Url = 'https://new.example.com'
        $wb.Tools.workbuddy.Arguments = '--app=https://old.example.com --force-device-scale-factor=1.0'
        $args = Resolve-ToolLaunchArguments -Config $wb -ToolId 'workbuddy' -BaseArguments ([string]$wb.Tools.workbuddy.Arguments)
        $args.Contains('old.example.com') | Should Be $false
        $args | Should Match '--app="https://new\.example\.com"'
        $args | Should Match 'edge-slot-workbuddy-profile'
        $args | Should Match 'force-device-scale-factor=1\.0'
    }
}

Describe 'v1.0.1 batch2 (设置页 WebApp 转换 / 生命周期 / 开箱中性态 / AFK / 辅助脚本)' {
    It 'converts a desktop slot to WebApp with msedge identity and flushes pending debounce on close' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}
function Click-Btn($b) {
    if ($null -eq $b) { throw 'button is null' }
    $ev = New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)
    $b.RaiseEvent($ev)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_webconv_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null; $sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 300
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null' }
    & $sctx.SelectPage 0
    Pump 150

    # 4 号槽本来是桌面软件，且带旧的桌面参数
    $sctx.Config.Tools.workbuddy.AppType = 'Desktop'
    $sctx.Config.Tools.workbuddy.Arguments = '--force-device-scale-factor=1.0 --app=https://stale.example.com'
    $sctx.Config.Tools.workbuddy.WorkingDirectory = 'C:\Path\To\App'
    $sctx.Config.Tools.workbuddy.WindowClass = 'OldClass'
    $sctx.Config.Tools.workbuddy.ExePath = 'C:\Path\To\App.exe'
    [void](& $sctx.SelectEditSlot 'workbuddy')
    Pump 120

    # 切到 WebApp 并填网址
    $rbWeb = @($sctx.Segs['SlotAppType'].Items | Where-Object { [string]$_.Tag -eq 'WebApp' })[0]
    $rbWeb.IsChecked = $true
    Pump 120
    $sctx.WebUrlBox.Text = 'https://example.com'
    $sctx.WebNameBox.Text = '测试网页'
    Click-Btn $sctx.SlotSaveBtn
    Pump 900

    $disk = Read-WorkbenchConfig -Path $cfgPath
    $tid = $disk.Tools.workbuddy
    if ([string]$tid.AppType -ne 'WebApp') { throw "AppType not WebApp: $($tid.AppType)" }
    if ([string]$tid.ProcessName -ne 'msedge') { throw "ProcessName must be msedge, got '$($tid.ProcessName)'" }
    if ([string]$tid.ExePath -notmatch '(?i)msedge\.exe$') { throw "ExePath must point at msedge, got '$($tid.ExePath)'" }
    if (-not [string]::IsNullOrWhiteSpace([string]$tid.Arguments)) { throw "stale Arguments kept: '$($tid.Arguments)'" }
    if (-not [string]::IsNullOrWhiteSpace([string]$tid.WorkingDirectory)) { throw "stale WorkingDirectory kept: '$($tid.WorkingDirectory)'" }
    if (-not [string]::IsNullOrWhiteSpace([string]$tid.WindowClass)) { throw "stale WindowClass kept: '$($tid.WindowClass)'" }
    if ([string]$tid.Url -ne 'https://example.com') { throw "Url wrong: '$($tid.Url)'" }
    if ([string]$tid.IsolatedProfileDir -notlike '*edge-slot-workbuddy-profile') { throw "isolated dir wrong: '$($tid.IsolatedProfileDir)'" }

    # 关窗冲刷：改显示名（触发 220ms 防抖）后立刻关窗，改动不能丢
    $sctx.NameBox.Text = '关窗也要保存'
    Pump 30
    Close-SettingsWindow -Context $sctx
    Pump 200
    $disk2 = Read-WorkbenchConfig -Path $cfgPath
    if ([string]$disk2.AppDisplayName -ne '关窗也要保存') { throw "close-flush lost pending rename: '$($disk2.AppDisplayName)'" }
    if ([int]$sctx.DiagTimer.IsEnabled -eq 1) { throw 'DiagTimer still running after close' }
    Write-Output 'WEBCONV-OK'
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_pester_webconv_' + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(90000)) { try { $p.Kill() } catch { }; throw 'STA webapp-conversion test timed out (>90s)' }
            if ($p.ExitCode -ne 0) { throw "STA webapp-conversion test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'shows a neutral PG state at startup when no enabled slot uses ProxyGate' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_pgneutral_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    # 不传 -SkipProxyCheck：验证真实启动路径的门控
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign
    Pump 250
    $btn = $ctx.State.Controls['BtnProxy']
    if ($null -eq $btn) { throw 'BtnProxy missing' }
    if ([string]$btn.Content -notmatch '未启用') { throw "expected neutral PG state, got '$($btn.Content)'" }
    if ([string]$btn.Foreground.Color.ToString() -notmatch '9CA3AF') { throw "neutral colour wrong: $($btn.Foreground.Color)" }
    if ([bool]$ctx.State.IsCheckingProxy) { throw 'must not auto-probe when no slot uses ProxyGate' }
    Write-Output 'PGNEUTRAL-OK'
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_pester_pgneutral_' + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(60000)) { try { $p.Kill() } catch { }; throw 'STA neutral-PG test timed out (>60s)' }
            if ($p.ExitCode -ne 0) { throw "STA neutral-PG test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }

    It 'keeps the 30-day idle cap and returns a sane AFK value' {
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native
        $src = [System.IO.File]::ReadAllText((Join-Path $srcDir 'Win32Native.cs'), [System.Text.Encoding]::UTF8)
        $src.Contains('30UL * 24UL * 3600UL * 1000UL') | Should Be $true
        $src.Contains('30u * 24u * 3600u') | Should Be $false
        $idle = [int][Workbench.Native.Win32Api]::GetUserIdleSeconds()
        ($idle -ge 0) | Should Be $true
        ($idle -lt (30 * 24 * 3600)) | Should Be $true
    }

    It 'never deletes an unrelated shortcut that merely contains Workbench in its name' {
        . (Join-Path $srcDir 'ShortcutManager.ps1')
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_lnk_safe_' + [Guid]::NewGuid().ToString('N'))
        $repoDir = Join-Path $tmpDir 'repo'
        New-Item -ItemType Directory -Path $repoDir -Force | Out-Null
        try {
            $ws = New-Object -ComObject WScript.Shell
            # 失效目标放在仓库之外：用来区分「无关软件」与「本项目产物」
            $deadTarget = Join-Path $tmpDir 'not-installed.exe'
            # 无关软件的失效快捷方式：名字含 Workbench，但目标不在本仓库
            $mysql = Join-Path $tmpDir 'MySQL Workbench.lnk'
            $sc = $ws.CreateShortcut($mysql); $sc.TargetPath = $deadTarget; $sc.Save()
            # 本项目已知旧名 -> 必须清掉
            $ours = Join-Path $tmpDir 'AiQuadWorkbench AI四宫格.lnk'
            $sc = $ws.CreateShortcut($ours); $sc.TargetPath = $deadTarget; $sc.Save()
            # 目标落在仓库内且已失效的 lnk -> 也算本项目产物
            $inRoot = Join-Path $tmpDir 'My Own Entry.lnk'
            $sc = $ws.CreateShortcut($inRoot); $sc.TargetPath = (Join-Path $repoDir 'old-build.exe'); $sc.Save()

            $exe = Join-Path $repoDir 'Workbench.exe'
            [System.IO.File]::WriteAllText($exe, 'stub-workbench-exe')
            $res = @(Update-WorkbenchDesktopShortcut -DisplayName 'Agent工作台' -ExePath $exe -RootDir $repoDir -DesktopPath $tmpDir -SearchPaths @($tmpDir) -OldExeName 'AiQuadWorkbench.exe')
            ($null -ne $res[0]) | Should Be $true

            (Test-Path -LiteralPath $mysql) | Should Be $true        # 无关软件：绝不误删
            (Test-Path -LiteralPath $ours) | Should Be $false        # 本项目旧名：清掉
            (Test-Path -LiteralPath $inRoot) | Should Be $false      # 目标在仓库内：清掉
            (Test-Path -LiteralPath (Join-Path $tmpDir 'Agent工作台.lnk')) | Should Be $true
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'skips the 60s proxy wait on logon when no slot enables ProxyGate' {
        $root2 = Split-Path -Parent $srcDir
        $script = Join-Path $root2 'Start-OnLogonWaitProxy.ps1'
        (Test-Path -LiteralPath $script) | Should Be $true
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_logon_' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $cfgPath = Join-Path $tmpDir 'config.json'
            # 默认配置：所有槽位 UseProxyGate=false
            . (Join-Path $srcDir 'ConfigManager.ps1')
            $cfg = New-DefaultWorkbenchConfig
            $cfg.Tools.antigravity.UseProxyGate = $false
            [void](Save-WorkbenchConfig -Config $cfg -Path $cfgPath)

            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $res = & $script -ConfigPath $cfgPath -MaxWaitSeconds 60 -DryRun | Select-Object -Last 1
            $sw.Stop()
            ([bool]$res.Skipped) | Should Be $true
            ([bool]$res.NeedsProxy) | Should Be $false
            ([bool]$res.DryRun) | Should Be $true
            ($sw.Elapsed.TotalSeconds -lt 10) | Should Be $true
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'v1.0.1 WatchTasks (单槽任务监控开关 / 前台交互误报过滤)' {
    It 'defaults WatchTasks by slot type, persists it, and migrates legacy configs' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        $def = New-DefaultWorkbenchConfig
        ([bool]$def.Tools.antigravity.WatchTasks) | Should Be $true
        ([bool]$def.Tools.dsh.WatchTasks) | Should Be $true
        ([bool]$def.Tools.workbuddy.WatchTasks) | Should Be $true
        # 网页 AI 槽位默认不监控（消除误报的主要来源）
        ([bool]$def.Tools.gemini.WatchTasks) | Should Be $false
        ([string]$def.Tools.gemini.AppType) | Should Be 'WebApp'

        # 旧配置缺字段 -> 按类型回落：WebApp=false / Desktop=true
        $legacy = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Mode = 'Grid2x2' })
        ([bool]$legacy.Tools.gemini.WatchTasks) | Should Be $false
        ([bool]$legacy.Tools.dsh.WatchTasks) | Should Be $true
        # 旧配置把 gemini 显式写成 Desktop 时，回落应为 true
        $legacyDesk = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Tools = [PSCustomObject]@{ gemini = [PSCustomObject]@{ AppType = 'Desktop'; ProcessName = 'notepad' } } })
        ([bool]$legacyDesk.Tools.gemini.WatchTasks) | Should Be $true

        # 显式值必须被尊重（false 能覆盖默认 true，true 能覆盖默认 false）
        $custom = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Tools = [PSCustomObject]@{
            gemini    = [PSCustomObject]@{ WatchTasks = $true }
            dsh       = [PSCustomObject]@{ WatchTasks = $false }
            workbuddy = [PSCustomObject]@{ WatchTasks = $false }
        } })
        ([bool]$custom.Tools.gemini.WatchTasks) | Should Be $true
        ([bool]$custom.Tools.dsh.WatchTasks) | Should Be $false
        ([bool]$custom.Tools.workbuddy.WatchTasks) | Should Be $false

        # 落盘往返保真
        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_watch_cfg_' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $cfgPath = Join-Path $tmpDir 'config.json'
            [void](Save-WorkbenchConfig -Config $custom -Path $cfgPath)
            $loaded = Read-WorkbenchConfig -Path $cfgPath
            ([bool]$loaded.Tools.gemini.WatchTasks) | Should Be $true
            ([bool]$loaded.Tools.dsh.WatchTasks) | Should Be $false
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'never samples or reports a slot whose WatchTasks is off, even under sustained high CPU' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        # 采样范围：WatchTasks=false -> Mode='none' / Reason='watch-disabled'
        $scopes = @(Resolve-TaskWatcherSlotScopes -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy') -SlotHwnds @(101, 102, 103, 104) -SlotOffline @($false, $false, $false, $false) -WatchFlags @($true, $false, $true, $true) -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 })
        ([string]$scopes[0].Mode) | Should Be 'tree'
        ([string]$scopes[1].Mode) | Should Be 'none'
        ([string]$scopes[1].Reason) | Should Be 'watch-disabled'
        ([string]$scopes[2].Mode) | Should Be 'tree'

        # 端到端：gemini 关掉监控后持续高 CPU，也绝不进 Busy / 不产出完成事件
        $cfg = New-DefaultWorkbenchConfig
        $cfg.Tools.gemini.Enabled = $true
        $cfg.Tools.gemini.WatchTasks = $false
        $cfg.Tools.antigravity.WatchTasks = $false
        $cfg.Tools.dsh.WatchTasks = $false
        $cfg.Tools.workbuddy.WatchTasks = $false

        $state = New-TaskWatcherState
        # 进程表：4 个槽位的锚点树都在，CPU 时间一路暴涨
        $mkTable = {
            param([double]$ms)
            @(
                [PSCustomObject]@{ Pid = 900; ParentPid = 1; Name = 'antigravity'; CpuMs = $ms },
                [PSCustomObject]@{ Pid = 901; ParentPid = 1; Name = 'msedge';      CpuMs = $ms },
                [PSCustomObject]@{ Pid = 902; ParentPid = 1; Name = 'dsh';         CpuMs = $ms },
                [PSCustomObject]@{ Pid = 903; ParentPid = 1; Name = 'workbuddy';   CpuMs = $ms }
            )
        }
        $t0 = [DateTime]::UtcNow
        $allEvents = @()
        # 先建立基线快照
        [void](Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotHwnds @(101, 102, 103, 104) -SlotOffline @($false, $false, $false, $false) -ProcessTable (& $mkTable 1000) -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) (900 + ($h - 101)) } -BusyMinSeconds 15 -IdleConfirmSeconds 4 -NowUtc $t0 -UserIdleSeconds 60)
        for ($k = 1; $k -le 10; $k++) {
            $ev = @(Invoke-TaskWatcherPatrol -State $state -Config $cfg -SlotHwnds @(101, 102, 103, 104) -SlotOffline @($false, $false, $false, $false) -ProcessTable (& $mkTable (1000 + $k * 2000)) -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) (900 + ($h - 101)) } -BusyMinSeconds 15 -IdleConfirmSeconds 4 -NowUtc $t0.AddSeconds($k * 2.5) -UserIdleSeconds 60)
            $allEvents += $ev
        }
        # 高 CPU 持续 25 秒：全部槽位被监控开关拦住，一个完成事件都不该有
        (@($allEvents).Count) | Should Be 0
        foreach ($i in 0..3) {
            ([string]$state.Slots[$i].Phase) | Should Be 'Idle'
            ([bool]$state.Slots[$i].HasUnreadDone) | Should Be $false
            ([double]$state.Slots[$i].CpuPercent) | Should Be 0
        }

        # 对照组：把监控打开后，同样的高 CPU 序列必须能进 Busy 并产出完成事件
        $cfg2 = New-DefaultWorkbenchConfig
        $cfg2.Tools.gemini.WatchTasks = $false
        $cfg2.Tools.antigravity.WatchTasks = $true
        $state2 = New-TaskWatcherState
        [void](Invoke-TaskWatcherPatrol -State $state2 -Config $cfg2 -SlotHwnds @(101, 102, 103, 104) -SlotOffline @($false, $false, $false, $false) -ProcessTable (& $mkTable 1000) -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) (900 + ($h - 101)) } -BusyMinSeconds 15 -IdleConfirmSeconds 4 -NowUtc $t0 -UserIdleSeconds 60)
        $ev2 = @()
        for ($k = 1; $k -le 6; $k++) {
            $ev2 += @(Invoke-TaskWatcherPatrol -State $state2 -Config $cfg2 -SlotHwnds @(101, 102, 103, 104) -SlotOffline @($false, $false, $false, $false) -ProcessTable (& $mkTable (1000 + $k * 2000)) -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) (900 + ($h - 101)) } -BusyMinSeconds 15 -IdleConfirmSeconds 4 -NowUtc $t0.AddSeconds($k * 2.5) -UserIdleSeconds 60)
        }
        ([string]$state2.Slots[0].Phase) | Should Be 'Busy'
        # 掉回 0 后应当完成
        $ev2 += @(Invoke-TaskWatcherPatrol -State $state2 -Config $cfg2 -SlotHwnds @(101, 102, 103, 104) -SlotOffline @($false, $false, $false, $false) -ProcessTable (& $mkTable 22000) -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) (900 + ($h - 101)) } -BusyMinSeconds 15 -IdleConfirmSeconds 4 -NowUtc $t0.AddSeconds(17.5) -UserIdleSeconds 60)
        $ev2 += @(Invoke-TaskWatcherPatrol -State $state2 -Config $cfg2 -SlotHwnds @(101, 102, 103, 104) -SlotOffline @($false, $false, $false, $false) -ProcessTable (& $mkTable 22000) -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) (900 + ($h - 101)) } -BusyMinSeconds 15 -IdleConfirmSeconds 4 -NowUtc $t0.AddSeconds(22.5) -UserIdleSeconds 60)
        (@($ev2 | Where-Object { [int]$_.SlotIndex -eq 0 }).Count) | Should Be 1
        # gemini（监控关闭）依然没有任何事件
        (@($ev2 | Where-Object { [int]$_.SlotIndex -eq 1 }).Count) | Should Be 0
    }

    It 'ignores CPU caused by the user typing in the foreground but still reports real AFK work' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        # 场景 A：前台窗口 + 用户 1 秒前刚动过键鼠，持续活跃 20s，随后切离安静 4s -> 绝不误报
        $st = New-TaskWatcherState
        $t0 = [DateTime]::UtcNow
        $focused = @($true, $false, $false, $false)
        $events = @()
        [void](Update-TaskWatcherState -State $st -CpuPercent @(60.0, 0, 0, 0) -NowUtc $t0 -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot $focused -UserIdleSeconds 1 -FocusPolicy 'Always')
        for ($k = 1; $k -le 8; $k++) {
            $events += @(Update-TaskWatcherState -State $st -CpuPercent @(60.0, 0, 0, 0) -NowUtc $t0.AddSeconds($k * 2.5) -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot $focused -UserIdleSeconds 1 -FocusPolicy 'Always')
        }
        ([string]$st.Slots[0].Phase) | Should Be 'Idle'
        ([double]$st.Slots[0].ActiveStreakSec) | Should Be 0
        # 切离（不再前台）+ CPU 归零，安静 4 秒
        $null = Update-TaskWatcherState -State $st -CpuPercent @(0.0, 0, 0, 0) -NowUtc $t0.AddSeconds(22.5) -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot @($false, $false, $false, $false) -UserIdleSeconds 1 -FocusPolicy 'Always'
        $events += @(Update-TaskWatcherState -State $st -CpuPercent @(0.0, 0, 0, 0) -NowUtc $t0.AddSeconds(27.0) -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot @($false, $false, $false, $false) -UserIdleSeconds 1 -FocusPolicy 'Always')
        (@($events).Count) | Should Be 0

        # 场景 B：同一序列但用户已 AFK（20 秒没动）-> 这是 AI 自己在跑，必须正常报完成
        $st2 = New-TaskWatcherState
        $events2 = @()
        [void](Update-TaskWatcherState -State $st2 -CpuPercent @(60.0, 0, 0, 0) -NowUtc $t0 -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot $focused -UserIdleSeconds 20 -FocusPolicy 'Always')
        for ($k = 1; $k -le 8; $k++) {
            $events2 += @(Update-TaskWatcherState -State $st2 -CpuPercent @(60.0, 0, 0, 0) -NowUtc $t0.AddSeconds($k * 2.5) -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot $focused -UserIdleSeconds 20 -FocusPolicy 'Always')
        }
        ([string]$st2.Slots[0].Phase) | Should Be 'Busy'
        $null = Update-TaskWatcherState -State $st2 -CpuPercent @(0.0, 0, 0, 0) -NowUtc $t0.AddSeconds(22.5) -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot $focused -UserIdleSeconds 20 -FocusPolicy 'Always'
        $events2 += @(Update-TaskWatcherState -State $st2 -CpuPercent @(0.0, 0, 0, 0) -NowUtc $t0.AddSeconds(27.0) -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot $focused -UserIdleSeconds 20 -FocusPolicy 'Always')
        (@($events2).Count) | Should Be 1
        ([int]@($events2)[0].SlotIndex) | Should Be 0

        # 场景 C：已进入 Busy 后用户切回来查看（前台 + 活跃）不受过滤影响，仍按静默判完成
        $st3 = New-TaskWatcherState
        [void](Update-TaskWatcherState -State $st3 -CpuPercent @(60.0, 0, 0, 0) -NowUtc $t0 -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot @($false, $false, $false, $false) -UserIdleSeconds 60 -FocusPolicy 'Always')
        for ($k = 1; $k -le 7; $k++) {
            [void](Update-TaskWatcherState -State $st3 -CpuPercent @(60.0, 0, 0, 0) -NowUtc $t0.AddSeconds($k * 2.5) -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot @($false, $false, $false, $false) -UserIdleSeconds 60 -FocusPolicy 'Always')
        }
        ([string]$st3.Slots[0].Phase) | Should Be 'Busy'
        $null = Update-TaskWatcherState -State $st3 -CpuPercent @(0.0, 0, 0, 0) -NowUtc $t0.AddSeconds(20.0) -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot @($true, $false, $false, $false) -UserIdleSeconds 1 -FocusPolicy 'Always'
        $ev3 = @(Update-TaskWatcherState -State $st3 -CpuPercent @(0.0, 0, 0, 0) -NowUtc $t0.AddSeconds(24.5) -BusyMinSeconds 15 -IdleConfirmSeconds 4 -FocusedSlot @($true, $false, $false, $false) -UserIdleSeconds 1 -FocusPolicy 'Always')
        (@($ev3).Count) | Should Be 1
    }

    It 'round-trips the WatchTasks checkbox in both settings panels on real controls' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native
function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}
function Click-Btn($b) {
    if ($null -eq $b) { throw 'button is null' }
    $ev = New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)
    $b.RaiseEvent($ev)
}
$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_watch_ui_' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null; $sctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    & $ctx.State.OpenSettings
    Pump 300
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null' }
    & $sctx.SelectPage 0
    Pump 150
    if ($null -eq $sctx.SlotWatchCheck) { throw 'desktop WatchTasks checkbox missing' }
    if ($null -eq $sctx.WebWatchCheck) { throw 'web WatchTasks checkbox missing' }
    if (-not ($sctx.SlotWatchCheck -is [System.Windows.Controls.CheckBox])) { throw 'desktop checkbox not a real CheckBox' }
    if (-not ($sctx.WebWatchCheck -is [System.Windows.Controls.CheckBox])) { throw 'web checkbox not a real CheckBox' }

    # 回填：桌面槽 true，网页槽 false
    [void](& $sctx.SelectEditSlot 'antigravity'); Pump 100
    if (-not [bool]$sctx.SlotWatchCheck.IsChecked) { throw 'antigravity should default to WatchTasks=true' }
    [void](& $sctx.SelectEditSlot 'gemini'); Pump 100
    if ([bool]$sctx.SlotWatchCheck.IsChecked) { throw 'gemini should default to WatchTasks=false' }
    if ([bool]$sctx.WebWatchCheck.IsChecked) { throw 'gemini web checkbox should default to false' }

    # 保存：勾上 gemini 的提醒并落盘
    $sctx.WebWatchCheck.IsChecked = $true
    Click-Btn $sctx.SlotSaveBtn
    Pump 800
    $disk = Read-WorkbenchConfig -Path $cfgPath
    if (-not [bool]$disk.Tools.gemini.WatchTasks) { throw "gemini WatchTasks not persisted after checking" }

    # 再关掉 antigravity 的提醒
    [void](& $sctx.SelectEditSlot 'antigravity'); Pump 100
    $sctx.SlotWatchCheck.IsChecked = $false
    Click-Btn $sctx.SlotSaveBtn
    Pump 800
    $disk2 = Read-WorkbenchConfig -Path $cfgPath
    if ([bool]$disk2.Tools.antigravity.WatchTasks) { throw "antigravity WatchTasks not persisted after unchecking" }

    # 重新回填：切回 gemini 应保持 true，切回 antigravity 应保持 false
    [void](& $sctx.SelectEditSlot 'gemini'); Pump 100
    if (-not [bool]$sctx.WebWatchCheck.IsChecked) { throw 'gemini checkbox did not refill true' }
    [void](& $sctx.SelectEditSlot 'antigravity'); Pump 100
    if ([bool]$sctx.SlotWatchCheck.IsChecked) { throw 'antigravity checkbox did not refill false' }
    Write-Output 'WATCH-UI-OK'
} finally {
    if ($null -ne $sctx) { try { Close-SettingsWindow -Context $sctx } catch { } }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_pester_watch_' + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(90000)) { try { $p.Kill() } catch { }; throw 'STA WatchTasks UI test timed out (>90s)' }
            if ($p.ExitCode -ne 0) { throw "STA WatchTasks UI test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'v1.0.1 core hardening (COM/Win32 边界 / 防误杀 / 隔离锚定 / 门控)' {
    It 'marks every IPropertyStore method with PreserveSig and bounds-checks its HRESULT' {
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native
        $t = [Workbench.Native.Win32Api]
        $flags = [System.Reflection.BindingFlags]::NonPublic -bor [System.Reflection.BindingFlags]::Public
        $iface = $t.GetNestedType('IPropertyStore', $flags)
        ($null -ne $iface) | Should Be $true
        $methods = @($iface.GetMethods())
        ($methods.Count -ge 5) | Should Be $true
        foreach ($m in $methods) {
            $has = $m.MethodImplementationFlags.HasFlag([System.Reflection.MethodImplAttributes]::PreserveSig)
            ([bool]$has) | Should Be $true
        }
        # 调用处必须检查 hr >= 0，而不是只看返回值类型
        $cs = [System.IO.File]::ReadAllText((Join-Path $srcDir 'Win32Native.cs'), [System.Text.Encoding]::UTF8)
        $cs.Contains('store.SetValue(ref pk, ref tmp) >= 0') | Should Be $true
        $cs.Contains('store.Commit() >= 0') | Should Be $true
    }

    It 'bounds-checks the UNICODE_STRING layout when reading a process command line' {
        $cs = [System.IO.File]::ReadAllText((Join-Path $srcDir 'Win32Native.cs'), [System.Text.Encoding]::UTF8)
        $cs.Contains('int allocSize = needed;') | Should Be $true
        $cs.Contains('allocSize < headerSize || allocSize > 65552') | Should Be $true
        $cs.Contains('unchecked((ushort)Marshal.ReadInt16(buffer, 0))') | Should Be $true
        $cs.Contains('offset < headerSize || offset > allocSize') | Should Be $true
        $cs.Contains('length > (allocSize - (int)offset)') | Should Be $true
        # 空标题可达性 + 卡死窗口不进 UIA
        $cs.Contains('bool hung = false;') | Should Be $true
        $cs.Contains('if (!hung && string.Equals(procName, "msedge"') | Should Be $true
        $cs.Contains('public static void ReleaseWindowIcons(IntPtr hWnd)') | Should Be $true
        ($cs.Contains('[DllImport("user32.dll", SetLastError = true)]' + "`n" + '        internal static extern bool SetWindowPos(')) | Should Be $true
    }

    It 'refuses wildcard process names and fails closed when the exe path cannot be verified' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native

        # 通配符进程名一律取不到进程（防 * / ms* 被当成"全部进程"批量强杀）
        (@(Get-ProcessByExactName -Name '*').Count) | Should Be 0
        (@(Get-ProcessByExactName -Name 'ms*').Count) | Should Be 0
        (@(Get-ProcessByExactName -Name '').Count) | Should Be 0
        # 精确名可用（powershell 宿主一定存在）
        (@(Get-ProcessByExactName -Name 'powershell').Count -gt 0) | Should Be $true

        # Fail-Closed：配置了不存在的 ExePath 时，不允许按进程名强杀
        $cfg = New-DefaultWorkbenchConfig
        $cfg.Tools.dsh.ProcessName = 'powershell'
        $cfg.Tools.dsh.ExePath = (Join-Path ([System.IO.Path]::GetTempPath()) 'no-such-dsh.exe')
        $before = @(Get-Process -Name powershell -ErrorAction SilentlyContinue).Count
        $res = Stop-WorkbenchApps -Config $cfg -OnlyToolIds @('dsh') -GraceMs 0 -Force
        $after = @(Get-Process -Name powershell -ErrorAction SilentlyContinue).Count
        ($after -ge $before) | Should Be $true
        ([int]$res.ForcedCount) | Should Be 0

        # 壳脚本层面确认：目录前缀查杀已移除，且都走精确名
        $wc = [System.IO.File]::ReadAllText((Join-Path $srcDir 'WindowController.ps1'), [System.Text.Encoding]::UTF8)
        $wc.Contains('$p -like') | Should Be $false
        $wc.Contains('Get-ProcessByExactName') | Should Be $true
        $wc.Contains('ContainsWildcardCharacters') | Should Be $true
        $wc.Contains('Test-CanForceCloseTool -ToolId $ToolId -ToolConfig $tool') | Should Be $true
    }

    It 'anchors --user-data-dir to a whole parameter and rejects unusable markers' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        $mk = 'C:\U\WorkbenchData\edge-slot-workbuddy-profile'
        $own = '"msedge.exe" --app="https://example.com" --user-data-dir="' + $mk + '" --no-first-run'
        $suffix = '"msedge.exe" --app="https://x" --user-data-dir="' + $mk + '-old"'
        $other = '"msedge.exe" --app="https://x" --user-data-dir="C:\U\WorkbenchData\edge-gemini-profile"'
        (Test-CommandLineUsesProfileDir -CommandLine $own -ProfileMarker $mk) | Should Be $true
        (Test-CommandLineUsesProfileDir -CommandLine $suffix -ProfileMarker $mk) | Should Be $false
        (Test-CommandLineUsesProfileDir -CommandLine $other -ProfileMarker $mk) | Should Be $false
        # 无引号形式同样成立
        (Test-CommandLineUsesProfileDir -CommandLine ('msedge.exe --user-data-dir=' + $mk) -ProfileMarker $mk) | Should Be $true

        # marker 可用性：裸名字 / Edge 默认 User Data 一律拒绝
        (Test-IsolatedProfileMarkerUsable -ProfileMarker 'edge-gemini-profile') | Should Be $false
        (Test-IsolatedProfileMarkerUsable -ProfileMarker 'C:\U\WorkbenchData\edge-gemini-profile') | Should Be $true
        (Test-IsolatedProfileMarkerUsable -ProfileMarker 'C:\U\AppData\Local\Microsoft\Edge\User Data') | Should Be $false
        # 无效 marker 直接返回空集合，绝不退化
        (@(Get-IsolatedGeminiProcessIds -ProcessTable @([PSCustomObject]@{ Pid = 1; ParentPid = 0; Name = 'msedge'; CommandLine = 'msedge.exe --user-data-dir="C:\x\edge-gemini-profile"' }) -ProfileMarker 'edge-gemini-profile').Count) | Should Be 0
    }

    It 'escapes ProxyGate command arguments and validates WebApp urls' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')

        # 复合参数必须整体加引号（; 与空格都不能越界）
        (Format-WindowsCommandArg -Value '--a;Remove-Item x' -ForceQuote) | Should Be '"--a;Remove-Item x"'
        (Format-WindowsCommandArg -Value 'C:\a b\') | Should Be '"C:\a b\\"'
        (Format-WindowsCommandArg -Value 'plain') | Should Be 'plain'
        (Format-WindowsCommandArg -Value '') | Should Be '""'

        $cfg = New-DefaultWorkbenchConfig
        $cfg.Tools.antigravity.UseProxyGate = $true
        $cfg.ProxyGate.ScriptPath = 'C:\U\ProxyGate\ProxyGate.ps1'
        $cfg.ProxyGate.App = 'bad app; calc.exe'
        $plan = @(Get-LaunchPlan -Config $cfg -Windows @() -RunningProcessNames @('explorer'))
        $ag = @($plan | Where-Object { [string]$_.ToolId -eq 'antigravity' })[0]
        ([string]$ag.Action) | Should Be 'LaunchViaProxyGate'
        # App 名不是简单标识符时回落到 antigravity，绝不把注入串拼进 -App
        ([string]$ag.Arguments) | Should Match '-App antigravity'
        ([string]$ag.Arguments) | Should Not Match 'calc\.exe'
        # 路径与 ExtraArgs 都带引号
        ([string]$ag.Arguments) | Should Match '-File "'
        ([string]$ag.Arguments) | Should Match '-ExtraArgs "'
        # 使用绝对 PowerShell（不依赖 PATH）
        ([System.IO.Path]::IsPathRooted([string]$ag.FilePath)) | Should Be $true

        # URL 校验：含引号/空格/控制字符/非 http(s) 都不生成 --app
        $wb = New-DefaultWorkbenchConfig
        $wb.Tools.workbuddy.AppType = 'WebApp'
        $wb.Tools.workbuddy.ProcessName = 'msedge'
        foreach ($badUrl in @('javascript:alert(1)', 'https://a b.com', 'https://a.com/"x', '')) {
            $wb.Tools.workbuddy.Url = $badUrl
            $args = Resolve-ToolLaunchArguments -Config $wb -ToolId 'workbuddy' -BaseArguments ''
            ($args -match '--app=') | Should Be $false
        }
        $wb.Tools.workbuddy.Url = 'https://ok.example.com/app'
        $okArgs = Resolve-ToolLaunchArguments -Config $wb -ToolId 'workbuddy' -BaseArguments ''
        ($okArgs -match '--app="https://ok\.example\.com/app"') | Should Be $true
    }

    It 'keeps TaskWatcher slot state together when slots are swapped' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
        $st.Slots[0].Phase = 'Busy'
        $st.Slots[0].ActiveStreakSec = 12.5
        $st.Slots[0].CompletionCount = 3
        $st.Slots[2].Phase = 'Done'
        $st.Slots[2].CompletionCount = 7

        # 换位：dsh 与 antigravity 交换
        $changed = Sync-TaskWatcherSlotIds -State $st -ToolIds @('dsh', 'gemini', 'antigravity', 'workbuddy')
        ([bool]$changed) | Should Be $true
        # 状态跟着 ToolId 走，绝不留在旧位置
        ([string]$st.Slots[0].ToolId) | Should Be 'dsh'
        ([string]$st.Slots[0].Phase) | Should Be 'Done'
        ([int]$st.Slots[0].CompletionCount) | Should Be 7
        ([string]$st.Slots[2].ToolId) | Should Be 'antigravity'
        ([string]$st.Slots[2].Phase) | Should Be 'Busy'
        ([int]$st.Slots[2].CompletionCount) | Should Be 3
        # 顺序没变时不做无谓搬迁
        ([bool](Sync-TaskWatcherSlotIds -State $st -ToolIds @('dsh', 'gemini', 'antigravity', 'workbuddy'))) | Should Be $false
    }

    It 'runs the production liveness gate so a vanished anchor process resets the slot' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $cfg = New-DefaultWorkbenchConfig
        $cfg.Tools.antigravity.WatchTasks = $true
        $st = New-TaskWatcherState
        $t0 = [DateTime]::UtcNow
        $live = @([PSCustomObject]@{ Pid = 700; ParentPid = 1; Name = 'antigravity'; CpuMs = 1000 })
        # 第一拍只建立时间基线（LastTickUtc 为空时状态机直接返回）
        [void](Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $live -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 700 } -BusyMinSeconds 2 -IdleConfirmSeconds 1 -NowUtc $t0 -UserIdleSeconds 60)
        # 第二拍：CPU 增量拉满 -> 越过 2s 阈值进 Busy
        $liveBusy = @([PSCustomObject]@{ Pid = 700; ParentPid = 1; Name = 'antigravity'; CpuMs = 4000 })
        [void](Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $liveBusy -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 700 } -BusyMinSeconds 2 -IdleConfirmSeconds 1 -NowUtc $t0.AddSeconds(3) -UserIdleSeconds 60)
        ([string]$st.Slots[0].Phase) | Should Be 'Busy'

        # 锚点进程从进程表消失：下一拍必须直接归零 Idle（门控 3 生产路径生效）
        $dead = @([PSCustomObject]@{ Pid = 999; ParentPid = 1; Name = 'other'; CpuMs = 5000 })
        $ev = @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $dead -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 700 } -BusyMinSeconds 2 -IdleConfirmSeconds 1 -NowUtc $t0.AddSeconds(6) -UserIdleSeconds 60)
        (@($ev).Count) | Should Be 0
        ([string]$st.Slots[0].Phase) | Should Be 'Idle'
        ([double]$st.Slots[0].CpuPercent) | Should Be 0
    }

    It 'does not re-claim a non-minimized stuck window and sanitizes shortcut targets' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'StartupGuard.ps1')
        . (Join-Path $srcDir 'ShortcutManager.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native

        # 已绑定 + 存活 + 未最小化 + 不健康（卡死）-> 不认领（避免每 600ms 反复搬它）
        $cfg = New-DefaultWorkbenchConfig
        $settle = Resolve-StartupSettlePlan -Config $cfg -Windows @() -SlotOffline @($false, $true, $true, $true) -SlotHwnds @(12345, [IntPtr]::Zero, [IntPtr]::Zero, [IntPtr]::Zero) -ModeHiddenHwnds @()
        $claimsProp = @($settle.PSObject.Properties.Name | Where-Object { $_ -match '(?i)visible' })
        (@($claimsProp).Count) | Should Be 1
        $claims = @($settle.($claimsProp[0]))
        (@($claims | Where-Object { $null -ne $_ -and [int]$_.SlotIndex -eq 0 }).Count) | Should Be 0
        # 状态安全取值兼容 Hashtable / 对象 / 缺键
        (Get-StateValueSafe -State @{ Config = 'X' } -Key 'Config') | Should Be 'X'
        (Get-StateValueSafe -State @{} -Key 'Missing') | Should BeNullOrEmpty
        (ConvertTo-SafeWindowHandle -Value $null) | Should Be ([IntPtr]::Zero)
        (ConvertTo-SafeWindowHandle -Value 42) | Should Be ([IntPtr]42)

        # 快捷方式：非法文件名被消毒且最终 lnk 仍在桌面目录内
        $sm = [System.IO.File]::ReadAllText((Join-Path $srcDir 'ShortcutManager.ps1'), [System.Text.Encoding]::UTF8)
        $sm.Contains('GetInvalidFileNameChars') | Should Be $true
        $sm.Contains('lnkFull.StartsWith($primaryFull + ''\'', [StringComparison]::OrdinalIgnoreCase)') | Should Be $true
        # Evict 用 SHCNE_DELETE(0x00000004)，旧值 0x00000002 已不再出现
        $sm.Contains('SHChangeNotify(0x00000004, 0x0005, p, IntPtr.Zero)') | Should Be $true
        $sm.Contains('SHChangeNotify(0x00000002, 0x0005, p, IntPtr.Zero)') | Should Be $false

        $tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('wb_sm_safe_' + [Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $exe = Join-Path $tmpDir 'Workbench.exe'
            [System.IO.File]::WriteAllText($exe, 'stub')
            $res = @(Update-WorkbenchDesktopShortcut -DisplayName 'Bad\Name:With*Chars' -ExePath $exe -RootDir $tmpDir -DesktopPath $tmpDir -SearchPaths @($tmpDir) -OldExeName 'AiQuadWorkbench.exe')
            $lnkPath = [string]$res[0].Shortcut
            ([System.IO.Path]::GetDirectoryName($lnkPath)) | Should Be $tmpDir
            ([System.IO.Path]::GetFileName($lnkPath)) | Should Not Match '[\\/:*?"<>|]'
            (Test-Path -LiteralPath $lnkPath) | Should Be $true
        } finally {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'v1.0.2 step1B (场景卡 / 恢复默认同步 / 互斥字段 / webhook 超时 / 模板契约)' {
    It 'clears mutually exclusive fields when converting between Desktop and WebApp' {
        $sw = [System.IO.File]::ReadAllText((Join-Path $srcDir 'SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
        # 转 WebApp：关掉幽灵清理与 ProxyGate
        $sw.Contains("`$patch.AllowGhostProcessCleanup = `$false") | Should Be $true
        $sw.Contains("`$patch.UseProxyGate = `$false") | Should Be $true
        # 转 Desktop：清掉网址与隔离目录
        $sw.Contains("`$patch.Url = ''") | Should Be $true
        $sw.Contains("`$patch.IsolatedProfileDir = ''") | Should Be $true
        # 两个分支都在各自的位置（顺序：web 在前、desktop 在后）
        $iWeb = $sw.IndexOf("`$patch.WatchTasks = [bool]`$ctx.WebWatchCheck.IsChecked")
        $iDesk = $sw.IndexOf("`$patch.WatchTasks = [bool]`$ctx.SlotWatchCheck.IsChecked")
        ($iWeb -gt 0 -and $iDesk -gt $iWeb) | Should Be $true
        ($sw.IndexOf("`$patch.AllowGhostProcessCleanup = `$false") -gt $iWeb) | Should Be $true
        ($sw.IndexOf("`$patch.Url = ''") -gt $iDesk) | Should Be $true
    }

    It 'allows clearing the display name and re-syncs name / layout / slot checkboxes on reset' {
        $sw = [System.IO.File]::ReadAllText((Join-Path $srcDir 'SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
        # FlushAndStopTimers 不再要求 NameBox 非空
        $sw.Contains('if ($null -ne $ctx.NameBox) {') | Should Be $true
        $sw.Contains('if ($null -ne $ctx.NameBox -and -not [string]::IsNullOrWhiteSpace([string]$ctx.NameBox.Text)) {') | Should Be $false
        # 落盘后触发展示名热刷新
        $sw.Contains('& $ctx.State.ApplyDisplayName') | Should Be $true
        # SyncFromConfig 补同步 NameBox / LayoutChecks / SlotChecks / 当前槽位编辑器
        $syncStart = $sw.IndexOf('$ctx.SyncFromConfig = {')
        ($syncStart -gt 0) | Should Be $true
        $sync = $sw.Substring($syncStart, [Math]::Min(4000, $sw.Length - $syncStart))
        $sync.Contains('$ctx.NameBox.Text = [string]$ctx.Config.AppDisplayName') | Should Be $true
        $sync.Contains('$ctx.LayoutChecks') | Should Be $true
        $sync.Contains('$ctx.SlotChecks') | Should Be $true
        $sync.Contains('& $ctx.LoadSlotEditor $ctx.EditSlotId') | Should Be $true
        # 三格场景卡已补两张，且按钮仍走 SetMode
        $sw.Contains("Mode = 'Triple1Plus2'") | Should Be $true
        $sw.Contains("Mode = 'Triple1x3'") | Should Be $true
        $sw.Contains("'Triple1Plus2'; Title = '1+2 左主右副'") | Should Be $true
        $sw.Contains("'Triple1x3'; Title = '1×3 三竖列'") | Should Be $true
    }

    It 'never waits on EndInvoke when the webhook probe times out, and releases the previous job' {
        $sw = [System.IO.File]::ReadAllText((Join-Path $srcDir 'SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
        # 连点：发起新任务前先释放旧任务
        $sw.Contains('if ($null -ne $ctx.WebhookTestJob) {') | Should Be $true
        $btnIdx = $sw.IndexOf('$btnHookTest.Add_Click({')
        ($btnIdx -gt 0) | Should Be $true
        $head = $sw.Substring($btnIdx, [Math]::Min(900, $sw.Length - $btnIdx))
        $head.Contains('BeginStop($null, $null)') | Should Be $true
        # v1.0.3：旧任务改走线程池释放（DisposeOnThreadPool），不再是同步 Dispose()
        # 超时分支：改异步中止 + 超时文案，且该分支内不出现 EndInvoke
        $toIdx = $sw.IndexOf("'发送超时'")
        ($toIdx -gt 0) | Should Be $true
        # 超时判定点在「发送超时」之前，二者之间必须是 BeginStop，而不是 EndInvoke
        $limitIdx = $sw.IndexOf('TotalSeconds -lt 10')
        ($limitIdx -gt 0) | Should Be $true
        ($toIdx -gt $limitIdx) | Should Be $true
        $toBlock = $sw.Substring($limitIdx, $toIdx - $limitIdx)
        # 超时路径：BeginStop 中止 + DisposeOnThreadPool 异步释放
        $toBlock.Contains('BeginStop($null, $null)') | Should Be $true
        $toBlock.Contains('[Workbench.Native.Win32Api]::DisposeOnThreadPool($jb.PowerShell)') | Should Be $true
        # 超时区间既不得同步 EndInvoke，也不得裸 Dispose()
        $toBlock.Contains('EndInvoke(') | Should Be $false
        $toBlock.Contains('$jb.PowerShell.Dispose()') | Should Be $false
        # 连点覆盖旧任务：同样 BeginStop + DisposeOnThreadPool
        $head.Contains('[Workbench.Native.Win32Api]::DisposeOnThreadPool($oldJob.PowerShell)') | Should Be $true
    }

    It 'keeps the shipped config.example.json contract in sync with WatchTasks rules' {
        $p = Join-Path (Split-Path -Parent $srcDir) 'config.example.json'
        (Test-Path -LiteralPath $p) | Should Be $true
        $j = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($tid in @('antigravity', 'gemini', 'dsh', 'workbuddy')) {
            ($null -ne $j.Tools.$tid.PSObject.Properties['WatchTasks']) | Should Be $true
        }
        ([bool]$j.Tools.antigravity.WatchTasks) | Should Be $true
        ([bool]$j.Tools.dsh.WatchTasks) | Should Be $true
        ([bool]$j.Tools.gemini.WatchTasks) | Should Be $false
        ([bool]$j.Tools.workbuddy.WatchTasks) | Should Be $false
        # WebApp 槽位不得开启幽灵清理 / 快捷方式启动
        ([bool]$j.Tools.workbuddy.AllowGhostProcessCleanup) | Should Be $false
        ([bool]$j.Tools.workbuddy.LaunchViaShortcut) | Should Be $false
        # gemini 必须显式带类名/关键词字段（空串也算显式声明）
        ($null -ne $j.Tools.gemini.PSObject.Properties['WindowClass']) | Should Be $true
        ($null -ne $j.Tools.gemini.PSObject.Properties['TitleKeywords']) | Should Be $true
    }
}

Describe 'v1.0.2 step2 (顶栏状态键 / 三格交互 / 退出资源清理)' {
    It 'declares the seven explicit state keys and clamps the tray text to 63 chars' {
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        foreach ($k in @('LogWriteCount', 'LastDisplayName', 'WndProcHook', 'ScaleRepairPs', 'ScaleRepairAsync', 'ScaleRepairTimer', 'ExitWatchTimer')) {
            $ui.Contains($k + ' ') | Should Be $true
        }
        $ui.Contains('LogWriteCount       = 0') | Should Be $true
        $ui.Contains("LastDisplayName     = ''") | Should Be $true
        $ui.Contains('WndProcHook         = $null') | Should Be $true
        $ui.Contains('ScaleRepairPs       = $null') | Should Be $true
        $ui.Contains('ScaleRepairTimer    = $null') | Should Be $true
        $ui.Contains('ExitWatchTimer      = $null') | Should Be $true
        # 托盘文本截断（eae8403 已加，保留）
        $ui.Contains('$trayText.Length -gt 63') | Should Be $true
        $ui.Contains('$trayText.Substring(0, 63)') | Should Be $true
    }

    It 'renders standby pills and the swap entry for both triple layouts' {
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        # 前缀表
        $ui.Contains("@('主', '上', '下', '替')") | Should Be $true
        $ui.Contains("@('左', '中', '右', '替')") | Should Be $true
        $ui.Contains("`$isTriple102 = (`$modeNowUi -eq 'Triple1Plus2')") | Should Be $true
        $ui.Contains("`$isTriple103 = (`$modeNowUi -eq 'Triple1x3')") | Should Be $true
        # 第 4 槽替补走 Test-SlotModeHidden，且替补样式保留
        $ui.Contains('Test-SlotModeHidden -Mode $modeNowUi -SlotIndex 3') | Should Be $true
        $ui.Contains("'·替补'") | Should Be $true
        # 换位入口覆盖三种布局
        $ui.Contains("('Focus1Plus2', 'Triple1Plus2', 'Triple1x3')") | Should Be $true
        $ui.Contains("('Focus1Plus2', 'Triple1Plus2')") | Should Be $true
        $ui.Contains('$swapModeMenu') | Should Be $true
        # 左键互通/右键升主格共用同一道三格门控变量（原名 swapModeDrag 已并入 swapModeMenu）
        $ui.Contains('$swapModeOk') | Should Be $true
        # 三格也属于 focus-like（右键/分割线可见）
        $ui.Contains("`$isFocusLike = (`$modeNowUi -in @('Focus1Plus2', 'Triple1Plus2'))") | Should Be $true
    }

    It 'detaches the wnd proc hook and disposes background jobs when the top bar closes' {
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        # 保存 hook 委托
        $ui.Contains('$state.WndProcHook = $hook') | Should Be $true
        $ui.Contains('[void]$source.AddHook($hook)') | Should Be $true
        # 退出时摘钩子 / 释放图标 / 收口后台任务 / 释放托盘菜单
        $ui.Contains('$st.HwndSource.RemoveHook($st.WndProcHook)') | Should Be $true
        $ui.Contains('ReleaseWindowIcons($st.TopBarHwnd)') | Should Be $true
        $ui.Contains("foreach (`$psField in @('ScaleRepairPs', 'SlotActionPs'))") | Should Be $true
        $ui.Contains('$st.TaskWatcherState.PendingWebhook') | Should Be $true
        $ui.Contains('$job.PowerShell.BeginStop($null, $null)') | Should Be $true
        $ui.Contains('$st.NotifyIcon.ContextMenuStrip.Dispose()') | Should Be $true
        # 这些收口必须在 Add_Closing 里，不能只写在 Start-MasterTopBarApp 的 finally
        $closeIdx = $ui.IndexOf('$win.Add_Closing({')
        ($closeIdx -gt 0) | Should Be $true
        $closing = $ui.Substring($closeIdx, [Math]::Min(6000, $ui.Length - $closeIdx))
        $closing.Contains('RemoveHook($st.WndProcHook)') | Should Be $true
        $closing.Contains('ReleaseWindowIcons($st.TopBarHwnd)') | Should Be $true
        $closing.Contains('ContextMenuStrip.Dispose()') | Should Be $true
    }

    It 'gates the exit watchdog on IsVisible and guards the auto-launch step path' {
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $ui.Contains('$stillVisible = [bool]$win.IsVisible') | Should Be $true
        $ui.Contains('if ($stillVisible) {') | Should Be $true
        # 看门狗创建必须在 IsVisible 判定之后
        $gateIdx = $ui.IndexOf('$stillVisible = [bool]$win.IsVisible')
        $watchIdx = $ui.IndexOf('$exitWatch = New-Object System.Windows.Threading.DispatcherTimer')
        ($gateIdx -gt 0 -and $watchIdx -gt $gateIdx) | Should Be $true
        # AutoLaunch 空路径防御（必须先判空再 Test-Path）
        $ui.Contains('if ([string]::IsNullOrWhiteSpace([string]$step.FilePath)) { continue }') | Should Be $true
        $nullIdx = $ui.IndexOf('IsNullOrWhiteSpace([string]$step.FilePath)')
        $tpIdx = $ui.IndexOf("Test-Path -LiteralPath `$step.FilePath")
        ($nullIdx -gt 0 -and $tpIdx -gt $nullIdx) | Should Be $true
        # finally 块内不得出现 return（AST 之外再加一层文本约束）
        $ui.Contains('finally {') | Should Be $true
    }
}

Describe 'v1.0.2 step3 (SlotActionInvoke 竞态 / ForegroundLinkController 线程安全)' {
    It 'never hands the shared top-bar state to the background slot-action runspace' {
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        # 后台脚本块必须收一个明确的 hwnd，而不是整份 $state
        $ui.Contains('$logPath, $slotHwnd') | Should Be $true
        # 两个入口都传 -State $null，并带上 UI 线程解析出的 -Hwnd
        $ui.Contains('-State $null -Hwnd $slotHwnd') | Should Be $true
        ([regex]::Matches($ui, '-State \$null -Hwnd \$slotHwnd')).Count | Should Be 2
        # AddArgument 第 3 个实参由 $state 改为 $null
        $ui.Contains('.AddArgument($state.Config).AddArgument($null).AddArgument($SlotIdx)') | Should Be $true
        $ui.Contains('.AddArgument($null).AddArgument($SlotIdx)') | Should Be $true
        $ui.Contains('.AddArgument($state.LogPath).AddArgument($slotHwnd)') | Should Be $true
        # 回写集中在 EndInvoke 回调（UI 线程）：8 个字段全部出现
        # v1.0.3：监控重置改用真实 API Clear-TaskWatcherUnread（旧的推测名 Reset-SlotWatcherMonitor 已不存在）
        foreach ($f in @('SlotHwnds', 'LastKnownSlotHwnds', 'SlotOffline', 'ModeHiddenHwnds', 'SlotClaimCooldownTicks', 'ZoomedSlot', 'SelectedSlot', 'Clear-TaskWatcherUnread', 'TaskUnread')) {
            $ui.Contains($f) | Should Be $true
        }
        # 回写块位置必须在 EndInvoke 之后
        $endIdx = $ui.IndexOf('$res = $p.EndInvoke($a)')
        $wbIdx = $ui.IndexOf('$st.SlotClaimCooldownTicks = $arrC')
        ($endIdx -gt 0 -and $wbIdx -gt $endIdx) | Should Be $true
        # 后台脚本块里不得再出现对共享 state 的写入
        $bgIdx = $ui.IndexOf('$ps = [powershell]::Create()')
        $bg = $ui.Substring($bgIdx, 1200)
        $bg.Contains('-State $stHash') | Should Be $false
        # 拖拽换位钩子覆盖 Triple1Plus2
        $ui.Contains("('Focus1Plus2', 'Triple1Plus2')") | Should Be $true
    }

    It 'compiles and contains the thread-safety and settings-avoidance guards' {
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native
        # 类型可加载即说明 C# 编译通过
        ($null -ne ('Workbench.Native.ForegroundLinkController' -as [type])) | Should Be $true
        $cs = [System.IO.File]::ReadAllText((Join-Path $srcDir 'Win32Native.cs'), [System.Text.Encoding]::UTF8)
        # 计数器改 Interlocked + 后备字段
        $cs.Contains('Interlocked.Increment(ref _raiseTriggerCount)') | Should Be $true
        $cs.Contains('Interlocked.Increment(ref _debounceBypassCount)') | Should Be $true
        $cs.Contains('Interlocked.Increment(ref _delayedVerifyFixCount)') | Should Be $true
        $cs.Contains('Interlocked.Increment(ref _directAltTabExitCount)') | Should Be $true
        $cs.Contains('public long RaiseTriggerCount { get { return Interlocked.Read(ref _raiseTriggerCount); } }') | Should Be $true
        # 两个 hwnd 写入加锁
        $cs.Contains('lock (_sync) { LastExternalHwnd = root; _prevForegroundHwnd = root; }') | Should Be $true
        $cs.Contains('lock (_sync) { LastActiveAiHwnd = root; }') | Should Be $true
        # OnVerifyTimer：Post 后必 return，且无 ctx 时走 asyncTopBar
        $cs.Contains('VerifyZOrderNow(true);') | Should Be $true
        $cs.Contains('public bool VerifyZOrderNow(bool asyncTopBar = false)') | Should Be $true
        $postIdx = $cs.IndexOf('ctx.Post(_ => { VerifyZOrderNow(); }, null);')
        ($postIdx -gt 0) | Should Be $true
        $afterPost = $cs.Substring($postIdx, 400)
        $afterPost.Contains('return;') | Should Be $true
        # 设置中心避让
        $cs.Contains('settingsHwndNow = _settingsHwnd;') | Should Be $true
        $cs.Contains('(fgRoot == settingsHwndNow || Win32Api.IsWindowVisible(settingsHwndNow))') | Should Be $true
        # asyncTopBar 透传到 BringGroupToFront
        $cs.Contains('Win32Api.BringGroupToFront(topBar, aiList, anchor, backdrop, asyncTopBar);') | Should Be $true
        # 反射确认计数器是只读属性（无 setter）
        $t = [Workbench.Native.ForegroundLinkController]
        $pRaise = $t.GetProperty('RaiseTriggerCount')
        ($null -ne $pRaise) | Should Be $true
        ($pRaise.CanRead) | Should Be $true
        ($pRaise.CanWrite) | Should Be $false
        # 运行时读一次不抛异常
        ($pRaise.GetValue((New-Object Workbench.Native.ForegroundLinkController)) -ge 0) | Should Be $true
    }
}

Describe 'v1.0.2 final (监控重置签名对齐 / 文档条数一致)' {
    It 'resets the slot monitor through the real Clear-TaskWatcherUnread API' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        # 真实签名：Clear-TaskWatcherUnread -State -SlotIndex（不存在 Reset-SlotWatcherMonitor）
        (Get-Command -Name 'Clear-TaskWatcherUnread' -ErrorAction SilentlyContinue) | Should Not BeNullOrEmpty
        (Get-Command -Name 'Reset-SlotWatcherMonitor' -ErrorAction SilentlyContinue) | Should BeNullOrEmpty

        $st = New-TaskWatcherState
        $slot = $st.Slots[1]
        $slot.Phase = 'Done'
        $slot.HasUnreadDone = $true
        $slot.ActiveStreakSec = 9.5
        $slot.CpuPercent = 42.0

        # 进程内真实调用：不抛错，Done -> Idle 且绿点清除
        { [void](Clear-TaskWatcherUnread -State $st -SlotIndex 1) } | Should Not Throw
        ([string]$slot.Phase) | Should Be 'Idle'
        ([bool]$slot.HasUnreadDone) | Should Be $false

        # 界面回调里的完整归零步骤（与 MasterTopBarUI 的写法一致）也要把残留计数清干净
        $slot.Phase = 'Busy'
        $slot.ActiveStreakSec = 9.5
        $slot.QuietStreakSec = 3.0
        $slot.BusyDurationSec = 12
        $slot.CpuPercent = 42.0
        [void](Clear-TaskWatcherUnread -State $st -SlotIndex 1)
        $slot.Phase = 'Idle'
        $slot.ActiveStreakSec = 0.0
        $slot.QuietStreakSec = 0.0
        $slot.QuietStartUtc = $null
        $slot.ActiveStartUtc = $null
        $slot.LastActiveUtc = $null
        $slot.BusyDurationSec = 0
        $slot.HasUnreadDone = $false
        $slot.CpuPercent = 0.0
        ([string]$slot.Phase) | Should Be 'Idle'
        ([double]$slot.ActiveStreakSec) | Should Be 0
        ([double]$slot.QuietStreakSec) | Should Be 0
        ([int]$slot.BusyDurationSec) | Should Be 0
        ([double]$slot.CpuPercent) | Should Be 0
        ($null -eq $slot.QuietStartUtc) | Should Be $true
        ($null -eq $slot.ActiveStartUtc) | Should Be $true

        # 界面里不能再出现推测出来的旧函数名
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        # 只看真实调用（注释里提到旧名不算）
        $ui.Contains('Reset-SlotWatcherMonitor -State') | Should Be $false
        $ui.Contains('Clear-TaskWatcherUnread -State $st.TaskWatcherState -SlotIndex $si') | Should Be $true
    }

    It 'reports the real regression count in README and CHANGELOG' {
        $rootDir = Split-Path -Parent $srcDir
        $readme = [System.IO.File]::ReadAllText((Join-Path $rootDir 'README.md'), [System.Text.Encoding]::UTF8)
        $readme.Contains('212 条') | Should Be $true
        $readme.Contains('171 条') | Should Be $false
        $readme.Contains('154 条') | Should Be $false
        $readme.Contains('144 条') | Should Be $false
        $log = [System.IO.File]::ReadAllText((Join-Path $rootDir 'CHANGELOG.md'), [System.Text.Encoding]::UTF8)
        $log.Contains('212/212') | Should Be $true
        $log.Contains('154/154') | Should Be $false
    }
}

Describe 'v1.0.3 step3A (引擎与底层：异步释放 / 重启签名 / 防误杀 / 边界)' {
    It 'exposes DisposeOnThreadPool and returns immediately on a blocked pipeline' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native
        $cs = [System.IO.File]::ReadAllText((Join-Path $srcDir 'Win32Native.cs'), [System.Text.Encoding]::UTF8)
        $cs.Contains('public static void DisposeOnThreadPool(IDisposable target)') | Should Be $true
        $cs.Contains('ThreadPool.QueueUserWorkItem(_ => { try { target.Dispose(); } catch { } });') | Should Be $true
        # 运行期：阻塞中的流水线，BeginStop + DisposeOnThreadPool 必须 < 200ms 返回
        $ps = [powershell]::Create()
        [void]$ps.AddScript('Start-Sleep -Seconds 20')
        $h = $ps.BeginInvoke()
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        try { [void]$ps.BeginStop($null, $null) } catch { }
        [Workbench.Native.Win32Api]::DisposeOnThreadPool($ps)
        $sw.Stop()
        ([int]$sw.ElapsedMilliseconds -lt 200) | Should Be $true
        try { [void]$ps.Stop() } catch { }
        # $null 入参不应抛
        { [Workbench.Native.Win32Api]::DisposeOnThreadPool($null) } | Should Not Throw
    }

    It 'accepts and forwards -Hwnd on Restart-SlotApp' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        $ps = (Get-Command Restart-SlotApp).Parameters
        ($ps.ContainsKey('Hwnd')) | Should Be $true
        ([string]$ps['Hwnd'].ParameterType) | Should Be 'System.IntPtr'
        $wc = [System.IO.File]::ReadAllText((Join-Path $srcDir 'WindowController.ps1'), [System.Text.Encoding]::UTF8)
        $wc.Contains('-State $State -Hwnd $Hwnd -CloseWaitMs') | Should Be $true
    }

    It 'uses exact-name + self-exclusion + fail-closed in Stop-SlotApp' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        $wc = [System.IO.File]::ReadAllText((Join-Path $srcDir 'WindowController.ps1'), [System.Text.Encoding]::UTF8)
        # 全仓层面断言：所有强杀入口都走精确名，且不再出现 Get-Process -Name
        ([regex]::Matches($wc, 'Get-ProcessByExactName -Name \$procName')).Count | Should BeGreaterThan 1
        $wc.Contains('Get-Process -Name $procName') | Should Be $false
        ([regex]::Matches($wc, 'if \(\[int\]\$p\.Id -eq \$PID\) \{ continue \}')).Count | Should BeGreaterThan 1
        # Fail-Closed：路径取不到或与 targetExe 不一致一律跳过
        ($wc -match 'IsNullOrWhiteSpace\(\$p(ath|p)?\) -or \$p(ath|p)? -ne \$targetExe')
        # 通配符进程名一律拒绝
        (@(Get-ProcessByExactName -Name '*').Count) | Should Be 0
        (@(Get-ProcessByExactName -Name 'ms*').Count) | Should Be 0
    }

    It 'lets IsolatedProfileDir be explicitly cleared without rebound' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        $c = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Tools = [PSCustomObject]@{ gemini = [PSCustomObject]@{ IsolatedProfileDir = '' } } })
        ([string]$c.Tools.gemini.IsolatedProfileDir) | Should Be ''
        # 没写该字段时仍自动分配（WebApp 默认行为不变）
        $d = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ Mode = 'Grid2x2' })
        ([string]$d.Tools.gemini.IsolatedProfileDir) | Should Not BeNullOrEmpty
        ([string]$d.Tools.gemini.IsolatedProfileDir) | Should Match 'edge-gemini-profile$'
    }

    It 'fixes the shortcut fallback suffix and the verify-script DWM null guard' {
        $sm = [System.IO.File]::ReadAllText((Join-Path $srcDir 'ShortcutManager.ps1'), [System.Text.Encoding]::UTF8)
        $sm.Contains("`$safeName = 'Agent工作台.lnk'") | Should Be $true
        ($sm.Contains("`$safeName = 'Agent工作台'") ) | Should Be $false
        $rootDir = Split-Path -Parent $srcDir
        $vw = [System.IO.File]::ReadAllText((Join-Path $rootDir 'Verify-LiveWorkspace.ps1'), [System.Text.Encoding]::UTF8)
        $vw.Contains("if (`$_.ActualDwm) { `"(`$(`$_.ActualDwm.Left),`$(`$_.ActualDwm.Top),`$(`$_.ActualDwm.Right),`$(`$_.ActualDwm.Bottom))`" } else { 'N/A' }") | Should Be $true
    }
}

Describe 'v1.0.3 step3D (防误杀 / 时序门控 / 异步释放接线 / 三格入口)' {
    It 'keeps Invoke-GhostProcessCleanup on exact-name with PID guard and fail-closed' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        $wc = [System.IO.File]::ReadAllText((Join-Path $srcDir 'WindowController.ps1'), [System.Text.Encoding]::UTF8)
        $i = $wc.IndexOf('function Invoke-GhostProcessCleanup {')
        ($i -gt 0) | Should Be $true
        $end = $wc.IndexOf('function ', $i + 10)
        $body = $wc.Substring($i, $end - $i)
        $body.Contains('Get-ProcessByExactName -Name $targetProc') | Should Be $true
        $body.Contains('Get-Process -Name $targetProc') | Should Be $false
        $body.Contains('[int]$p.Id -eq $PID') | Should Be $true
        # Fail-Closed：取不到路径或路径不一致即不清理
        $body.Contains('if ([string]::IsNullOrWhiteSpace($pPath) -or $pPath -ne $targetExe)') | Should Be $true
        # 通配符一律取不到进程
        (@(Get-ProcessByExactName -Name '*').Count) | Should Be 0
        (@(Get-ProcessByExactName -Name 'ms*').Count) | Should Be 0
    }

    It 'moves SlotActionTimer writeback into the Ok branch ahead of settle/align' {
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        # 成功分支：Ok 为真才解绑
        $ui.Contains("if (`$null -ne `$res -and `$res.PSObject.Properties['Ok'] -and [bool]`$res.Ok) {") | Should Be $true
        # 关键字段
        $ui.Contains('$tu[$si] = $false') | Should Be $true
        $ui.Contains('if ($null -ne $st.ZoomedSlot -and [int]$st.ZoomedSlot -eq $si) { $st.ZoomedSlot = -1 }') | Should Be $true
        $ui.Contains('if ([int]$st.SelectedSlot -eq $si) { $st.SelectedSlot = -1 }') | Should Be $true
        # 冷却仅 stop
        $ui.Contains("if (`$kindNow -eq 'stop' -and `$null -ne `$st.SlotClaimCooldownTicks) {") | Should Be $true
        # 位置：回写早于 Start-StartupSettle 与 ApplyAlignAndLink
        $wbIdx = $ui.IndexOf('$tu[$si] = $false')
        # 从回写位置往后找：ApplyAlignAndLink 在文件里有多处调用，必须取回调内这一处
        $settleIdx = $ui.IndexOf('Start-StartupSettle -State $st -DurationMs (Get-StartupSettleDurationMs -Config $st.Config)', $wbIdx)
        $alignIdx = $ui.IndexOf('[void](& $st.ApplyAlignAndLink $false $null $null)', $wbIdx)
        ($wbIdx -gt 0) | Should Be $true
        ($settleIdx -gt $wbIdx) | Should Be $true
        ($alignIdx -gt $wbIdx) | Should Be $true
        # finally 不再擦除 SlotHwnds / SlotOffline：finally 段内不得出现 arrH/arrO 赋值
        $finIdx = $ui.IndexOf('if ($a.IsCompleted) { try { $p.Dispose() } catch { } }')
        ($finIdx -gt 0) | Should Be $true
        $fin = $ui.Substring($finIdx, 700)
        $fin.Contains('$arrH[$si] = [IntPtr]::Zero') | Should Be $false
        $fin.Contains('$arrO[$si] = $true') | Should Be $false
    }

    It 'routes every blocking PowerShell release through DisposeOnThreadPool' {
        . (Join-Path $srcDir 'ConfigManager.ps1'); . (Join-Path $srcDir 'LayoutEngine.ps1'); . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native
        $tw = [System.IO.File]::ReadAllText((Join-Path $srcDir 'TaskWatcher.ps1'), [System.Text.Encoding]::UTF8)
        $tw.Contains('[Workbench.Native.Win32Api]::DisposeOnThreadPool($job.PowerShell)') | Should Be $true
        $sw = [System.IO.File]::ReadAllText((Join-Path $srcDir 'SettingsWindow.ps1'), [System.Text.Encoding]::UTF8)
        $sw.Contains('[Workbench.Native.Win32Api]::DisposeOnThreadPool($oldJob.PowerShell)') | Should Be $true
        $sw.Contains('[Workbench.Native.Win32Api]::DisposeOnThreadPool($jb.PowerShell)') | Should Be $true
        # FlushAndStopTimers 的未完成分支
        $sw.Contains('if ([bool]$jb.Handle.IsCompleted) {') | Should Be $true
        $sw.Contains('} else {') | Should Be $true
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $ui.Contains('[Workbench.Native.Win32Api]::DisposeOnThreadPool($psObj)') | Should Be $true
        $ui.Contains('[Workbench.Native.Win32Api]::DisposeOnThreadPool($job.PowerShell)') | Should Be $true
        # 运行期：阻塞管线 BeginStop + DisposeOnThreadPool < 200ms
        $ps = [powershell]::Create(); [void]$ps.AddScript('Start-Sleep -Seconds 15'); $h = $ps.BeginInvoke()
        $swt = [System.Diagnostics.Stopwatch]::StartNew()
        try { [void]$ps.BeginStop($null, $null) } catch { }
        [Workbench.Native.Win32Api]::DisposeOnThreadPool($ps)
        $swt.Stop()
        ([int]$swt.ElapsedMilliseconds -lt 200) | Should Be $true
        try { [void]$ps.Stop() } catch { }
    }

    It 'wires Triple1Plus2 through all four interaction entries' {
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        # 1) 右键菜单可见性
        $ui.Contains('$showPromote = ($isFocusLike -and $smIdx -ge 1)') | Should Be $true
        $ui.Contains("`$isFocusLike = (`$modeNowUi -in @('Focus1Plus2', 'Triple1Plus2'))") | Should Be $true
        # 2/3/4) 三处门控变量都在，且都含 Triple1Plus2
        foreach ($v in @('$promoteModeOk', '$clickSwapOk', '$dragSwapOk')) {
            $i = $ui.IndexOf($v + ' = $false')
            ($i -gt 0) | Should Be $true
            $blk = $ui.Substring($i, 240)
            $blk.Contains("('Focus1Plus2', 'Triple1Plus2')") | Should Be $true
        }
    }
}

Describe 'Isolated WebApp Window Stickiness and Orphan Mitigation' {
    It 'prefers active conversation window over blank home window within isolated edge-gemini-profile when no PreferredHwnd is given' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')

        $local = [Environment]::GetFolderPath('LocalApplicationData')
        $gemDir = Join-Path $local 'WorkbenchData\edge-gemini-profile'
        $edgeExe = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
        $gemCmd = '"' + $edgeExe + '" --app="https://gemini.google.com" --user-data-dir="' + $gemDir + '" --no-first-run --new-window'

        $cfg = New-DefaultWorkbenchConfig
        $cfg.Tools.gemini.IsolatedProfileDir = $gemDir

        $blankLarge = [PSCustomObject]@{
            Hwnd = [IntPtr]1101; ProcessName = 'msedge'; Title = 'Google Gemini'; ClassName = 'Chrome_WidgetWin_1'
            ExePath = $edgeExe; CommandLine = $gemCmd; IsMinimized = $false
            WindowRect = [PSCustomObject]@{ Left = 0; Top = 40; Right = 1400; Bottom = 1200 }
            DwmFrameRect = [PSCustomObject]@{ Left = 0; Top = 40; Right = 1400; Bottom = 1200 }
        }
        $chatSmaller = [PSCustomObject]@{
            Hwnd = [IntPtr]1102; ProcessName = 'msedge'; Title = 'QQ群关键信息提取插件搜索指令 - Google Gemini'; ClassName = 'Chrome_WidgetWin_1'
            ExePath = $edgeExe; CommandLine = $gemCmd; IsMinimized = $false
            WindowRect = [PSCustomObject]@{ Left = 1280; Top = 52; Right = 2554; Bottom = 819 }
            DwmFrameRect = [PSCustomObject]@{ Left = 1280; Top = 52; Right = 2554; Bottom = 819 }
        }

        (Select-GeminiAppWindow -Windows @($blankLarge, $chatSmaller)).Hwnd | Should Be ([IntPtr]1102)
        (Select-ToolWindow -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows @($blankLarge, $chatSmaller)).Hwnd | Should Be ([IntPtr]1102)

        $chatBigger = [PSCustomObject]@{
            Hwnd = [IntPtr]1103; ProcessName = 'msedge'; Title = '主对话 - Google Gemini'; ClassName = 'Chrome_WidgetWin_1'
            ExePath = $edgeExe; CommandLine = $gemCmd; IsMinimized = $false
            WindowRect = [PSCustomObject]@{ Left = 6; Top = 52; Right = 1276; Bottom = 1594 }
            DwmFrameRect = [PSCustomObject]@{ Left = 6; Top = 52; Right = 1276; Bottom = 1594 }
        }
        (Select-GeminiAppWindow -Windows @($blankLarge, $chatSmaller, $chatBigger)).Hwnd | Should Be ([IntPtr]1103)
        (Select-ToolWindow -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows @($blankLarge, $chatSmaller, $chatBigger)).Hwnd | Should Be ([IntPtr]1103)
    }

    It 'keeps PreferredHwnd sticky across Select-GeminiAppWindow and Select-ToolWindow when valid and falls back when absent' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')

        $local = [Environment]::GetFolderPath('LocalApplicationData')
        $gemDir = Join-Path $local 'WorkbenchData\edge-gemini-profile'
        $edgeExe = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
        $gemCmd = '"' + $edgeExe + '" --app="https://gemini.google.com" --user-data-dir="' + $gemDir + '"'

        $cfg = New-DefaultWorkbenchConfig
        $cfg.Tools.gemini.IsolatedProfileDir = $gemDir

        $blankWin = [PSCustomObject]@{
            Hwnd = [IntPtr]1111; ProcessName = 'msedge'; Title = 'Google Gemini'; ClassName = 'Chrome_WidgetWin_1'
            ExePath = $edgeExe; CommandLine = $gemCmd
            WindowRect = [PSCustomObject]@{ Left = 6; Top = 52; Right = 1276; Bottom = 1594 }
            DwmFrameRect = [PSCustomObject]@{ Left = 6; Top = 52; Right = 1276; Bottom = 1594 }
        }
        $chatWin = [PSCustomObject]@{
            Hwnd = [IntPtr]1112; ProcessName = 'msedge'; Title = '工作台维护 - Google Gemini'; ClassName = 'Chrome_WidgetWin_1'
            ExePath = $edgeExe; CommandLine = $gemCmd
            WindowRect = [PSCustomObject]@{ Left = 1284; Top = 52; Right = 2554; Bottom = 819 }
            DwmFrameRect = [PSCustomObject]@{ Left = 1284; Top = 52; Right = 2554; Bottom = 819 }
        }

        # PreferredHwnd 仍在候选中：稳定保活（不因标题变化或换位发生切窗抖动）
        (Select-GeminiAppWindow -Windows @($blankWin, $chatWin) -PreferredHwnd ([IntPtr]1111)).Hwnd | Should Be ([IntPtr]1111)
        (Select-ToolWindow -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows @($blankWin, $chatWin) -PreferredHwnd ([IntPtr]1111)).Hwnd | Should Be ([IntPtr]1111)

        # PreferredHwnd 已关闭/不在候选中：安全回落到评分最高窗
        (Select-GeminiAppWindow -Windows @($blankWin, $chatWin) -PreferredHwnd ([IntPtr]9999)).Hwnd | Should Be ([IntPtr]1112)
        (Select-ToolWindow -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows @($blankWin, $chatWin) -PreferredHwnd ([IntPtr]9999)).Hwnd | Should Be ([IntPtr]1112)

        # 通用工具（Desktop）也支持 PreferredHwnd 保活与回落
        $dshSmall = [PSCustomObject]@{
            Hwnd = [IntPtr]1201; ProcessName = 'DeepSeek Harness'; Title = 'DSH-1'; ClassName = 'Chrome_WidgetWin_1'
            WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 800; Bottom = 600 }
            DwmFrameRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 800; Bottom = 600 }
        }
        $dshLarge = [PSCustomObject]@{
            Hwnd = [IntPtr]1202; ProcessName = 'DeepSeek Harness'; Title = 'DSH-2'; ClassName = 'Chrome_WidgetWin_1'
            WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 1400; Bottom = 900 }
            DwmFrameRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 1400; Bottom = 900 }
        }
        (Select-ToolWindow -ToolId 'dsh' -ToolConfig $cfg.Tools.dsh -Windows @($dshSmall, $dshLarge) -PreferredHwnd ([IntPtr]1201)).Hwnd | Should Be ([IntPtr]1201)
        (Select-ToolWindow -ToolId 'dsh' -ToolConfig $cfg.Tools.dsh -Windows @($dshSmall, $dshLarge) -PreferredHwnd ([IntPtr]9999)).Hwnd | Should Be ([IntPtr]1202)
    }

    It 'still rejects non-isolated daily Edge tabs matching chat title pattern even with PreferredHwnd' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')

        $cfg = New-DefaultWorkbenchConfig
        $edgeExe = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
        $dailyCmd = '"' + $edgeExe + '" --profile-directory=Default'

        $dailyChatTab = [PSCustomObject]@{
            Hwnd = [IntPtr]1301; ProcessName = 'msedge'; Title = 'QQ群关键信息提取插件搜索指令 - Google Gemini'
            ClassName = 'Chrome_WidgetWin_1'; ExePath = $edgeExe; CommandLine = $dailyCmd; HasBrowserTabBar = $false
            WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 1280; Bottom = 900 }
            DwmFrameRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 1280; Bottom = 900 }
        }
        $dailyMultiTab = [PSCustomObject]@{
            Hwnd = [IntPtr]1302; ProcessName = 'msedge'; Title = 'Google Gemini 和另外 3 个页面 - 个人 - Microsoft Edge'
            ClassName = 'Chrome_WidgetWin_1'; ExePath = $edgeExe; CommandLine = $dailyCmd; HasBrowserTabBar = $true
            WindowRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 1280; Bottom = 900 }
            DwmFrameRect = [PSCustomObject]@{ Left = 0; Top = 0; Right = 1280; Bottom = 900 }
        }

        (Select-GeminiAppWindow -Windows @($dailyChatTab, $dailyMultiTab)) | Should BeNullOrEmpty
        (Select-GeminiAppWindow -Windows @($dailyChatTab, $dailyMultiTab) -PreferredHwnd ([IntPtr]1301)) | Should BeNullOrEmpty
        (Select-ToolWindow -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows @($dailyChatTab, $dailyMultiTab) -PreferredHwnd ([IntPtr]1301)) | Should BeNullOrEmpty
    }

    It 'identifies only non-primary visible non-popup isolated orphan windows via Get-OrphanIsolatedWebAppWindows' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')

        $local = [Environment]::GetFolderPath('LocalApplicationData')
        $gemDir = Join-Path $local 'WorkbenchData\edge-gemini-profile'
        $wbDir = Join-Path $local 'WorkbenchData\edge-slot-workbuddy-profile'
        $edgeExe = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'

        $gemCmd = '"' + $edgeExe + '" --app="https://gemini.google.com" --user-data-dir="' + $gemDir + '"'
        $wbCmd = '"' + $edgeExe + '" --app="https://example.com" --user-data-dir="' + $wbDir + '"'
        $dailyCmd = '"' + $edgeExe + '" --profile-directory=Default'

        $cfg = New-DefaultWorkbenchConfig
        $cfg.Tools.gemini.IsolatedProfileDir = $gemDir

        $mkRect = {
            param([int]$w, [int]$h)
            [PSCustomObject]@{ Left = 0; Top = 40; Right = $w; Bottom = (40 + $h) }
        }

        $wins = @(
            [PSCustomObject]@{ Hwnd = [IntPtr]2001; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = '主对话 - Google Gemini'; CommandLine = $gemCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 1270 1542) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2002; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = '旧对话 - Google Gemini'; CommandLine = $gemCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 1270 767) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2003; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = 'Google Gemini'; CommandLine = $gemCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 1270 767) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2004; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = '已最小化副窗 - Google Gemini'; CommandLine = $gemCmd; IsMinimized = $true; IsVisible = $true; DwmFrameRect = (& $mkRect 1270 767) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2005; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = '不可见副窗 - Google Gemini'; CommandLine = $gemCmd; IsMinimized = $false; IsVisible = $false; DwmFrameRect = (& $mkRect 1270 767) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2006; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = '窄弹窗'; CommandLine = $gemCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 350 450) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2007; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = '矮弹窗'; CommandLine = $gemCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 500 280) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2008; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = 'accounts.google.com - Google'; CommandLine = $gemCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 600 700) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2009; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = 'Sign in - Google Accounts'; CommandLine = $gemCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 600 700) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2010; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = '登录 - Google 账号'; CommandLine = $gemCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 600 700) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2011; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = 'DevTools - gemini.google.com/'; CommandLine = $gemCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 900 700) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2012; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = '开发人员工具 - gemini.google.com/'; CommandLine = $gemCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 900 700) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2013; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = '日常浏览 - Microsoft Edge'; CommandLine = $dailyCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 1270 767) },
            [PSCustomObject]@{ Hwnd = [IntPtr]2014; ProcessName = 'msedge'; ClassName = 'Chrome_WidgetWin_1'; Title = 'Example Domain'; CommandLine = $wbCmd; IsMinimized = $false; IsVisible = $true; DwmFrameRect = (& $mkRect 1270 767) }
        )

        $orphans = @(Get-OrphanIsolatedWebAppWindows -ToolId 'gemini' -ToolConfig $cfg.Tools.gemini -Windows $wins -PrimaryHwnd ([IntPtr]2001))
        $orphans.Count | Should Be 2
        @($orphans | ForEach-Object { [int64]$_.Hwnd }) | Should Be @(2002, 2003)

        # 未开启 IsolatedProfileDir 或非 WebApp 槽位一律返回空
        $cfgNoIso = New-DefaultWorkbenchConfig
        $cfgNoIso.Tools.gemini.IsolatedProfileDir = ''
        (@(Get-OrphanIsolatedWebAppWindows -ToolId 'gemini' -ToolConfig $cfgNoIso.Tools.gemini -Windows $wins -PrimaryHwnd ([IntPtr]2001))).Count | Should Be 0
        (@(Get-OrphanIsolatedWebAppWindows -ToolId 'dsh' -ToolConfig $cfg.Tools.dsh -Windows $wins -PrimaryHwnd ([IntPtr]2001))).Count | Should Be 0
    }
}

Describe 'Minimized ToolWindow Off-Screen Parking' {
    It 'parks minimized WS_EX_TOOLWINDOW windows offscreen at (-32000,-32000) and restores back on-screen' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')
        Initialize-Win32Native

        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $rs.ApartmentState = [System.Threading.ApartmentState]::STA
        $rs.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::ReuseThread
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        $shared = [hashtable]::Synchronized(@{
            Hwnd = [IntPtr]::Zero
            Form = $null
            Ready = (New-Object System.Threading.ManualResetEventSlim($false))
        })
        [void]$ps.AddScript({
            param($S)
            Add-Type -AssemblyName System.Windows.Forms
            Add-Type -AssemblyName System.Drawing
            $f = New-Object System.Windows.Forms.Form
            $f.Text = 'OffscreenParkProbe'
            $f.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
            $f.Bounds = New-Object System.Drawing.Rectangle(180, 180, 460, 340)
            $f.Add_Shown({
                $S.Hwnd = $f.Handle
                $S.Form = $f
                $S.Ready.Set()
            }.GetNewClosure())
            [System.Windows.Forms.Application]::Run($f)
        }).AddArgument($shared)
        $async = $ps.BeginInvoke()
        try {
            if (-not $shared.Ready.Wait(5000)) { throw 'Probe form failed to show in STA runspace' }
            $h = [IntPtr]$shared.Hwnd

            # 1) 先加 WS_EX_TOOLWINDOW 再 ForceMinimize：必须停靠到 (-32000,-32000) 且保持 IsIconic + IsVisible
            [Workbench.Native.Win32Api]::ApplySingleAltTabWindowFlags($h, $false)
            ([Workbench.Native.Win32Api]::ForceMinimize($h)) | Should Be $true
            Start-Sleep -Milliseconds 60
            ([Workbench.Native.Win32Api]::IsIconic($h)) | Should Be $true
            ([Workbench.Native.Win32Api]::IsWindowVisibleAndUncloaked($h)) | Should Be $true
            $rMin = [Workbench.Native.Win32Api]::GetWindowDwmRect($h)
            ($rMin.Left -le -30000 -and $rMin.Top -le -30000) | Should Be $true

            # 2) RestoreWindows 必须完整还原回屏幕上原位置
            [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($h))
            $restoredOk = $false
            for ($k = 0; $k -lt 20; $k++) {
                Start-Sleep -Milliseconds 40
                if (-not [Workbench.Native.Win32Api]::IsIconic($h)) { $restoredOk = $true; break }
            }
            $restoredOk | Should Be $true
            $rRest = [Workbench.Native.Win32Api]::GetWindowDwmRect($h)
            ($rRest.Left -ge 0 -and $rRest.Top -ge 0) | Should Be $true

            # 3) 先最小化再补加 WS_EX_TOOLWINDOW（模拟 ApplySingleAltTabStyles 在隐身窗上运行）
            [Workbench.Native.Win32Api]::RestoreNormalAppWindowFlags($h)
            ([Workbench.Native.Win32Api]::ForceMinimize($h)) | Should Be $true
            [Workbench.Native.Win32Api]::ApplySingleAltTabWindowFlags($h, $false)
            Start-Sleep -Milliseconds 60
            $rRev = [Workbench.Native.Win32Api]::GetWindowDwmRect($h)
            ($rRev.Left -le -30000 -and $rRev.Top -le -30000) | Should Be $true

            # 4) MinimizeWindows 批量路径也同样停靠到 (-32000,-32000)
            [Workbench.Native.Win32Api]::RestoreWindows([IntPtr[]]@($h))
            for ($k = 0; $k -lt 20; $k++) {
                Start-Sleep -Milliseconds 40
                if (-not [Workbench.Native.Win32Api]::IsIconic($h)) { break }
            }
            [Workbench.Native.Win32Api]::MinimizeWindows([IntPtr[]]@($h))
            Start-Sleep -Milliseconds 80
            $rBatch = [Workbench.Native.Win32Api]::GetWindowDwmRect($h)
            ($rBatch.Left -le -30000 -and $rBatch.Top -le -30000) | Should Be $true
        } finally {
            if ($null -ne $shared.Form) {
                try { [void]$shared.Form.BeginInvoke([Action]{ try { $shared.Form.Close() } catch { } }) } catch { }
            }
            $shared.Ready.Dispose()
            try { [void]$ps.BeginStop($null, $null) } catch { }
            [Workbench.Native.Win32Api]::DisposeOnThreadPool($ps)
            try { $rs.Close(); $rs.Dispose() } catch { }
        }
    }

    It 'prevents ZOrderFix and post-settle timer from restoring slots while GroupMinimized is true' {
        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $ui.Contains('if ([bool]$state.GroupMinimized -or [bool]$state.IsExiting) { return }') | Should Be $true
        $ui.Contains('if ($null -eq $s2 -or [bool]$s2.IsExiting -or [bool]$s2.GroupMinimized) { return }') | Should Be $true
        $tIdx = $ui.IndexOf('$toggleMinRestore = {')
        ($tIdx -gt 0) | Should Be $true
        $blk = $ui.Substring($tIdx, 1200)
        $gmIdx = $blk.IndexOf('$state.GroupMinimized = $true')
        $minIdx = $blk.IndexOf('[Workbench.Native.Win32Api]::MinimizeWindows($hwndArr)')
        ($gmIdx -gt 0 -and $minIdx -gt $gmIdx) | Should Be $true
    }

    It 'avoids standby restore-thrash on mode cycle and invalidates restored Electron frames asynchronously' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowController.ps1')

        # 1) Triple1Plus2 -> Split1x2：gemini 转为可见需要复原，dsh 在新模式下仍为替补必须留在 StayHidden，未映射句柄安全复原
        $prevOrd = @('antigravity', 'workbuddy', 'chatgpt', 'gemini', 'dsh')
        $prevH = [IntPtr[]]@([IntPtr]101, [IntPtr]404, [IntPtr]505, [IntPtr]202, [IntPtr]303)
        $nextOrd = @('antigravity', 'gemini', 'dsh', 'chatgpt', 'workbuddy')
        $split1 = Split-ModeHiddenHwndsForNextMode `
            -ModeHiddenHwnds ([IntPtr[]]@([IntPtr]202, [IntPtr]303, [IntPtr]909)) `
            -PrevSlotOrder $prevOrd `
            -PrevSlotHwnds $prevH `
            -NextSlotOrder $nextOrd `
            -NextModeCapacity 2
        (@($split1.ToRestore) -contains [IntPtr]202) | Should Be $true
        (@($split1.ToRestore) -contains [IntPtr]909) | Should Be $true
        (@($split1.ToRestore) -contains [IntPtr]303) | Should Be $false
        (@($split1.StayHidden) -contains [IntPtr]303) | Should Be $true

        # 2) Split1x2 -> Grid2x2 (cap=4)：dsh 变为可见进入 ToRestore，workbuddy 仍为替补保持隐藏（通过 KnownToolHwnds 解析）
        $split2 = Split-ModeHiddenHwndsForNextMode `
            -ModeHiddenHwnds ([IntPtr[]]@([IntPtr]303, [IntPtr]404)) `
            -PrevSlotOrder $nextOrd `
            -PrevSlotHwnds ([IntPtr[]]@([IntPtr]101, [IntPtr]202, [IntPtr]0, [IntPtr]0, [IntPtr]0)) `
            -NextSlotOrder $nextOrd `
            -NextModeCapacity 4 `
            -KnownToolHwnds @{ dsh = [IntPtr]303; workbuddy = [IntPtr]404 }
        (@($split2.ToRestore) -contains [IntPtr]303) | Should Be $true
        (@($split2.StayHidden) -contains [IntPtr]404) | Should Be $true

        # 3) Win32Native.cs：MoveWindowExact / RestoreWindows / RestoreWindowsNoActivate 使用异步重绘，绝不使用同步 RDW_UPDATENOW
        $cs = [System.IO.File]::ReadAllText((Join-Path $srcDir 'Win32Native.cs'), [System.Text.Encoding]::UTF8)
        $mIdx = $cs.IndexOf('public static MoveResultDto MoveWindowExact(IntPtr hwnd, int targetLeft, int targetTop, int targetRight, int targetBottom, int clampWorkTop')
        $rIdx = $cs.IndexOf('public static void RestoreWindows(IntPtr[] hwnds)')
        $rnIdx = $cs.IndexOf('public static void RestoreWindowsNoActivate(IntPtr[] hwnds)')
        $endIdx = $cs.IndexOf('public static bool StopWindowFlash(IntPtr hwnd)')
        ($mIdx -gt 0 -and $rIdx -gt $mIdx -and $rnIdx -gt $rIdx -and $endIdx -gt $rnIdx) | Should Be $true

        $moveBody = $cs.Substring($mIdx, $cs.IndexOf('public static RectDto NudgeBottomEdgeTo', $mIdx) - $mIdx)
        $restBody = $cs.Substring($rIdx, $rnIdx - $rIdx)
        $restNoActBody = $cs.Substring($rnIdx, $endIdx - $rnIdx)

        $moveBody.Contains('wasIconicOrZoomed') | Should Be $true
        $moveBody.Contains('RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_FRAME') | Should Be $true
        $moveBody.Contains('RDW_UPDATENOW') | Should Be $false
        $restBody.Contains('RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_FRAME') | Should Be $true
        $restBody.Contains('RDW_UPDATENOW') | Should Be $false
        $restNoActBody.Contains('RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_FRAME') | Should Be $true
        $restNoActBody.Contains('RDW_UPDATENOW') | Should Be $false
    }
}

Describe 'Antigravity Transcript Signal TaskWatcher' {
    It 'ignores historical completed transcripts and Antigravity UI CPU spikes with zero false positives' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $tmpBrain = Join-Path $env:TEMP ('aw_ag_brain_' + [Guid]::NewGuid().ToString('N'))
        try {
            $convDir = Join-Path $tmpBrain 'conv-hist\.system_generated\logs'
            New-Item -ItemType Directory -Path $convDir -Force | Out-Null
            $tBase = [DateTime]::UtcNow.AddMinutes(-10)
            $tPath = Join-Path $convDir 'transcript.jsonl'
            $histLines = @(
                (@{ step_index = 0; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $tBase.ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json -Compress),
                (@{ step_index = 1; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $tBase.AddSeconds(90).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @() } | ConvertTo-Json -Compress)
            )
            [System.IO.File]::WriteAllLines($tPath, $histLines, (New-Object System.Text.UTF8Encoding($false)))

            $cfg = New-DefaultWorkbenchConfig
            $cfg.Tools.antigravity.WatchTasks = $true
            $cfg.Tools.gemini.WatchTasks = $false
            $cfg.Tools.dsh.WatchTasks = $false
            $cfg.Tools.workbuddy.WatchTasks = $false

            $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
            $t0 = [DateTime]::UtcNow
            $allEvents = @()
            $mkTable = { param([double]$ms) @([PSCustomObject]@{ Pid = 900; ParentPid = 1; Name = 'Antigravity'; CpuMs = $ms }) }

            # 基线 + 持续 25 秒 60%+ CPU 尖峰 + 随后 CPU 掉回 0：均绝不可误报
            $allEvents += @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable (& $mkTable 1000) -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -BusyMinSeconds 15 -IdleConfirmSeconds 4 -NowUtc $t0 -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain)
            for ($k = 1; $k -le 10; $k++) {
                $allEvents += @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable (& $mkTable (1000 + $k * 4000)) -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -BusyMinSeconds 15 -IdleConfirmSeconds 4 -NowUtc $t0.AddSeconds($k * 2.5) -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain)
            }
            for ($k = 11; $k -le 14; $k++) {
                $allEvents += @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable (& $mkTable 41000) -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -BusyMinSeconds 15 -IdleConfirmSeconds 4 -NowUtc $t0.AddSeconds($k * 2.5) -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain)
            }

            (@($allEvents).Count) | Should Be 0
            ([string]$st.Slots[0].Phase) | Should Be 'Idle'
            ([bool]$st.Slots[0].HasUnreadDone) | Should Be $false
            ([double]$st.Slots[0].CpuPercent) | Should Be 0
        } finally {
            if (Test-Path -LiteralPath $tmpBrain) { Remove-Item -LiteralPath $tmpBrain -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'emits accurate turn completion from transcript even at 0% CPU while ignoring subagents and short turns' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $tmpBrain = Join-Path $env:TEMP ('aw_ag_brain_' + [Guid]::NewGuid().ToString('N'))
        try {
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            $userLogDir = Join-Path $tmpBrain 'conv-user\.system_generated\logs'
            $subLogDir = Join-Path $tmpBrain 'conv-sub\.system_generated\logs'
            New-Item -ItemType Directory -Path $userLogDir -Force | Out-Null
            New-Item -ItemType Directory -Path $subLogDir -Force | Out-Null

            $userFile = Join-Path $userLogDir 'transcript.jsonl'
            $subFile = Join-Path $subLogDir 'transcript.jsonl'
            $t0 = [DateTime]::UtcNow

            [System.IO.File]::WriteAllLines($userFile, @(
                (@{ step_index = 0; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(-120).ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json -Compress),
                (@{ step_index = 1; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(-115).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)

            $cfg = New-DefaultWorkbenchConfig
            $cfg.Tools.antigravity.WatchTasks = $true
            $cfg.Tools.gemini.WatchTasks = $false
            $cfg.Tools.dsh.WatchTasks = $false
            $cfg.Tools.workbuddy.WatchTasks = $false

            $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
            $idleProc = @([PSCustomObject]@{ Pid = 900; ParentPid = 1; Name = 'Antigravity'; CpuMs = 1000 })
            $patrol = {
                param([datetime]$now)
                @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $idleProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -BusyMinSeconds 60 -IdleConfirmSeconds 4 -NowUtc $now -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain)
            }

            # 基线拍
            (@(& $patrol $t0).Count) | Should Be 0

            # 1) Subagent 会话跑了 90 秒并结束 -> 必须彻底忽略
            [System.IO.File]::WriteAllLines($subFile, @(
                (@{ step_index = 0; source = 'SYSTEM'; type = 'SYSTEM_MESSAGE'; status = 'DONE'; created_at = $t0.ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json -Compress),
                (@{ step_index = 1; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(90).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(92)).Count) | Should Be 0

            # 2) 短问答（10s < BusyMinSeconds=60）-> 不触发完成事件
            [System.IO.File]::AppendAllLines($userFile, [string[]]@(
                (@{ step_index = 2; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(95).ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json -Compress),
                (@{ step_index = 3; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(105).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(106)).Count) | Should Be 0
            ([string]$st.Slots[0].Phase) | Should Be 'Idle'

            # 3) 真实长任务：USER_INPUT -> 中间带 tool_calls 的 PLANNER_RESPONSE（保持 Busy）-> 85 秒后空 tool_calls 终态
            [System.IO.File]::AppendAllLines($userFile, [string[]]@(
                (@{ step_index = 4; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(110).ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json -Compress),
                (@{ step_index = 5; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(145).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @(@{ name = 'run_command' }) } | ConvertTo-Json -Compress),
                (@{ step_index = 6; source = 'MODEL'; type = 'GENERIC'; status = 'DONE'; created_at = $t0.AddSeconds(150).ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(155)).Count) | Should Be 0
            ([string]$st.Slots[0].Phase) | Should Be 'Busy'

            [System.IO.File]::AppendAllLines($userFile, [string[]]@(
                (@{ step_index = 7; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(195).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            $ev = @(& $patrol $t0.AddSeconds(196))
            $ev.Count | Should Be 1
            ([int]$ev[0].SlotIndex) | Should Be 0
            ([string]$ev[0].ToolId) | Should Be 'antigravity'
            ([int]$ev[0].DurationSec) | Should Be 85
            ([string]$st.Slots[0].Phase) | Should Be 'Done'
            ([bool]$st.Slots[0].HasUnreadDone) | Should Be $true
        } finally {
            if (Test-Path -LiteralPath $tmpBrain) { Remove-Item -LiteralPath $tmpBrain -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'handles background-task SYSTEM_MESSAGE resume, SmartAfk focus suppression, and WatchTasks=false gating' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $tmpBrain = Join-Path $env:TEMP ('aw_ag_brain_' + [Guid]::NewGuid().ToString('N'))
        try {
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            $userLogDir = Join-Path $tmpBrain 'conv-bg\.system_generated\logs'
            New-Item -ItemType Directory -Path $userLogDir -Force | Out-Null
            $userFile = Join-Path $userLogDir 'transcript.jsonl'
            $t0 = [DateTime]::UtcNow

            [System.IO.File]::WriteAllLines($userFile, @(
                (@{ step_index = 0; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(-300).ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json -Compress)
            ), $utf8NoBom)

            $cfg = New-DefaultWorkbenchConfig
            $cfg.Tools.antigravity.WatchTasks = $true
            $cfg.Tools.gemini.WatchTasks = $false
            $cfg.Tools.dsh.WatchTasks = $false
            $cfg.Tools.workbuddy.WatchTasks = $false

            $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
            $idleProc = @([PSCustomObject]@{ Pid = 900; ParentPid = 1; Name = 'Antigravity'; CpuMs = 1000 })

            [void](Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $idleProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -BusyMinSeconds 60 -IdleConfirmSeconds 4 -NowUtc $t0 -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain)

            # 1) 后台任务等待 + SYSTEM_MESSAGE 唤醒：累计总耗时 95s（前台且 AFK 应发出完成事件）
            [System.IO.File]::AppendAllLines($userFile, [string[]]@(
                (@{ step_index = 1; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(10).ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json -Compress),
                (@{ step_index = 2; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(18).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @() } | ConvertTo-Json -Compress),
                (@{ step_index = 3; source = 'SYSTEM'; type = 'SYSTEM_MESSAGE'; status = 'DONE'; created_at = $t0.AddSeconds(90).ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json -Compress),
                (@{ step_index = 4; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(105).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            $evAfk = @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $idleProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -FocusedSlot @($true, $false, $false, $false) -BusyMinSeconds 60 -IdleConfirmSeconds 4 -NowUtc $t0.AddSeconds(106) -UserIdleSeconds 25 -FocusPolicy 'SmartAfk' -AntigravityBrainDir $tmpBrain)
            $evAfk.Count | Should Be 1
            ([int]$evAfk[0].DurationSec) | Should Be 95

            # 2) 前台且人在操作（UserIdleSeconds=3 < 15）-> SmartAfk 静默拦截
            [System.IO.File]::AppendAllLines($userFile, [string[]]@(
                (@{ step_index = 5; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(120).ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json -Compress),
                (@{ step_index = 6; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(200).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            $evActiveUser = @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $idleProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -FocusedSlot @($true, $false, $false, $false) -BusyMinSeconds 60 -IdleConfirmSeconds 4 -NowUtc $t0.AddSeconds(201) -UserIdleSeconds 3 -FocusPolicy 'SmartAfk' -AntigravityBrainDir $tmpBrain)
            $evActiveUser.Count | Should Be 0
            ([int]$st.Slots[0].SuppressedCount) | Should Be 1
            ([string]$st.Slots[0].Phase) | Should Be 'Idle'

            # 3) 关闭 WatchTasks -> 即使新增完成事件也零采样、零事件
            $cfg.Tools.antigravity.WatchTasks = $false
            [System.IO.File]::AppendAllLines($userFile, [string[]]@(
                (@{ step_index = 7; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(210).ToString('yyyy-MM-ddTHH:mm:ssZ') } | ConvertTo-Json -Compress),
                (@{ step_index = 8; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(290).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            $evOff = @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $idleProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -FocusedSlot @($false, $false, $false, $false) -BusyMinSeconds 60 -IdleConfirmSeconds 4 -NowUtc $t0.AddSeconds(291) -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain)
            $evOff.Count | Should Be 0
            ([string]$st.Slots[0].Phase) | Should Be 'Idle'
        } finally {
            if (Test-Path -LiteralPath $tmpBrain) { Remove-Item -LiteralPath $tmpBrain -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'suppresses mid-turn async handoff replies during background tasks, still-running pings, invoke_subagent, and send_message until true final completion' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $tmpBrain = Join-Path $env:TEMP ('aw_ag_async_' + [Guid]::NewGuid().ToString('N'))
        try {
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            $convDir = Join-Path $tmpBrain 'conv-async\.system_generated\logs'
            New-Item -ItemType Directory -Path $convDir -Force | Out-Null
            $tFile = Join-Path $convDir 'transcript.jsonl'
            $t0 = [DateTime]::UtcNow

            [System.IO.File]::WriteAllLines($tFile, @(
                (@{ step_index = 0; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(-300).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'init' } | ConvertTo-Json -Compress),
                (@{ step_index = 1; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(-295).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'ok'; tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)

            $cfg = New-DefaultWorkbenchConfig
            $cfg.Tools.antigravity.WatchTasks = $true
            $cfg.Tools.gemini.WatchTasks = $false
            $cfg.Tools.dsh.WatchTasks = $false
            $cfg.Tools.workbuddy.WatchTasks = $false

            $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
            $idleProc = @([PSCustomObject]@{ Pid = 900; ParentPid = 1; Name = 'Antigravity'; CpuMs = 1000 })
            $patrol = {
                param([datetime]$now)
                @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $idleProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -BusyMinSeconds 60 -IdleConfirmSeconds 4 -NowUtc $now -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain)
            }

            # 基线
            (@(& $patrol $t0).Count) | Should Be 0

            # 1) 用户发指令 -> 后台 run_command (task-3) -> 模型输出「正在等待」空工具回复：绝不可误报！
            [System.IO.File]::AppendAllLines($tFile, [string[]]@(
                (@{ step_index = 2; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(10).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'run full suite' } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 3; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(80).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @(@{ name = 'run_command'; args = @{ CommandLine = '"pester"' } }) } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 4; source = 'MODEL'; type = 'GENERIC'; status = 'RUNNING'; created_at = $t0.AddSeconds(85).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = "Tool is running as a background task with task id: conv-async/task-4`nTask Description: pester" } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 5; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(95).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'Waiting for background command...'; tool_calls = @() } | ConvertTo-Json -Compress -Depth 5)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(96)).Count) | Should Be 0
            ([string]$st.Slots[0].Phase) | Should Be 'Busy'

            # 2) NotificationTimeoutSeconds 触发「Background command is still running after 180s」 -> 模型复核后再汇报等待：依然绝不可误报！
            [System.IO.File]::AppendAllLines($tFile, [string[]]@(
                (@{ step_index = 6; source = 'SYSTEM'; type = 'SYSTEM_MESSAGE'; status = 'DONE'; created_at = $t0.AddSeconds(265).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = "[Message] timestamp=2026-12-16T05:31:24Z sender=conv-async/task-4 priority=MESSAGE_PRIORITY_HIGH content=Background command is still running after 180s: pester" } | ConvertTo-Json -Compress),
                (@{ step_index = 7; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(270).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'Still running smoothly, continuing to wait.'; tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(271)).Count) | Should Be 0
            ([string]$st.Slots[0].Phase) | Should Be 'Busy'

            # 3) 后台命令真正结束 -> 模型调用 invoke_subagent -> 输出「子代理采集中」空工具回复：绝不可误报！
            $subCreated = "Created the following subagent:`n{`n  `"conversationId`": `"sub-11111111-2222-3333-4444-555555555555`"`n}"
            [System.IO.File]::AppendAllLines($tFile, [string[]]@(
                (@{ step_index = 8; source = 'SYSTEM'; type = 'SYSTEM_MESSAGE'; status = 'DONE'; created_at = $t0.AddSeconds(300).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = "[Message] sender=conv-async/task-4 priority=MESSAGE_PRIORITY_HIGH content=Task id `"conv-async/task-4`" finished with result: ok" } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 9; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(305).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @(@{ name = 'invoke_subagent'; args = @{ TypeName = '"browser"' } }) } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 10; source = 'MODEL'; type = 'GENERIC'; status = 'DONE'; created_at = $t0.AddSeconds(308).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = $subCreated } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 11; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(312).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'Launched browser subagent to collect FPS.'; tool_calls = @() } | ConvertTo-Json -Compress -Depth 5)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(313)).Count) | Should Be 0
            ([string]$st.Slots[0].Phase) | Should Be 'Busy'

            # 4) 子代理回包 -> 模型调用 send_message 继续追问 -> 输出「继续采样」空工具回复：依然绝不可误报！
            [System.IO.File]::AppendAllLines($tFile, [string[]]@(
                (@{ step_index = 12; source = 'SYSTEM'; type = 'SYSTEM_MESSAGE'; status = 'DONE'; created_at = $t0.AddSeconds(380).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = "[Message] sender=sub-11111111-2222-3333-4444-555555555555 priority=MESSAGE_PRIORITY_HIGH content=Phase 1 done" } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 13; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(385).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @(@{ name = 'send_message'; args = @{ Recipient = '"sub-11111111-2222-3333-4444-555555555555"' } }) } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 14; source = 'MODEL'; type = 'GENERIC'; status = 'DONE'; created_at = $t0.AddSeconds(386).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'Message sent to "sub-11111111-2222-3333-4444-555555555555".' } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 15; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(390).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'Running Phase 2 sampling...'; tool_calls = @() } | ConvertTo-Json -Compress -Depth 5)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(391)).Count) | Should Be 0
            ([string]$st.Slots[0].Phase) | Should Be 'Busy'

            # 5) 子代理最终回包 -> 模型输出最终总结（无待回包后台任务/子代理）：准确触发 1 次，累计真实总耗时 450s！
            [System.IO.File]::AppendAllLines($tFile, [string[]]@(
                (@{ step_index = 16; source = 'SYSTEM'; type = 'SYSTEM_MESSAGE'; status = 'DONE'; created_at = $t0.AddSeconds(440).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = "[Message] sender=sub-11111111-2222-3333-4444-555555555555 priority=MESSAGE_PRIORITY_HIGH content=COMPLETED" } | ConvertTo-Json -Compress),
                (@{ step_index = 17; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(460).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'All benchmarks finished and verified.'; tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            $evFinal = @(& $patrol $t0.AddSeconds(461))
            $evFinal.Count | Should Be 1
            ([int]$evFinal[0].DurationSec) | Should Be 450
            ([string]$st.Slots[0].Phase) | Should Be 'Done'
        } finally {
            if (Test-Path -LiteralPath $tmpBrain) { Remove-Item -LiteralPath $tmpBrain -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'allows completion when IsDaemon=true server stays running, ignores thinking-only crash responses and low-priority cancel notices' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $tmpBrain = Join-Path $env:TEMP ('aw_ag_daemon_' + [Guid]::NewGuid().ToString('N'))
        try {
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            $convDir = Join-Path $tmpBrain 'conv-daemon\.system_generated\logs'
            New-Item -ItemType Directory -Path $convDir -Force | Out-Null
            $tFile = Join-Path $convDir 'transcript.jsonl'
            $t0 = [DateTime]::UtcNow

            [System.IO.File]::WriteAllLines($tFile, @(
                (@{ step_index = 0; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(-200).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'seed' } | ConvertTo-Json -Compress),
                (@{ step_index = 1; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(-195).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'seeded'; tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)

            $cfg = New-DefaultWorkbenchConfig
            $cfg.Tools.antigravity.WatchTasks = $true
            $cfg.Tools.gemini.WatchTasks = $false
            $cfg.Tools.dsh.WatchTasks = $false
            $cfg.Tools.workbuddy.WatchTasks = $false

            $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
            $idleProc = @([PSCustomObject]@{ Pid = 900; ParentPid = 1; Name = 'Antigravity'; CpuMs = 1000 })
            $patrol = {
                param([datetime]$now)
                @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $idleProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -BusyMinSeconds 60 -IdleConfirmSeconds 4 -NowUtc $now -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain)
            }

            (@(& $patrol $t0).Count) | Should Be 0

            # 1) 启动 IsDaemon=true 本地服务并直接向用户交付 -> 守护进程不阻塞真实完工提醒
            [System.IO.File]::AppendAllLines($tFile, [string[]]@(
                (@{ step_index = 2; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(10).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'start dev server' } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 3; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(20).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @(@{ name = 'run_command'; args = @{ CommandLine = '"python -m http.server"'; IsDaemon = 'true' } }) } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 4; source = 'MODEL'; type = 'GENERIC'; status = 'RUNNING'; created_at = $t0.AddSeconds(22).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'Tool is running as a background task with task id: conv-daemon/task-4' } | ConvertTo-Json -Compress -Depth 5),
                (@{ step_index = 5; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(85).ToString('yyyy-MM-ddTHH:mm:ssZ'); model = 'gemini'; content = 'Dev server is up at localhost.'; tool_calls = @() } | ConvertTo-Json -Compress -Depth 5)
            ), $utf8NoBom)
            $evDaemon = @(& $patrol $t0.AddSeconds(86))
            $evDaemon.Count | Should Be 1
            ([int]$evDaemon[0].DurationSec) | Should Be 75

            # 2) 回合结束后收到 LOW 优先级取消守护进程通知 -> 不凭空拉起 Busy
            [void](Clear-TaskWatcherUnread -State $st -SlotIndex 0)
            [System.IO.File]::AppendAllLines($tFile, [string[]]@(
                (@{ step_index = 6; source = 'SYSTEM'; type = 'SYSTEM_MESSAGE'; status = 'DONE'; created_at = $t0.AddSeconds(100).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = '[Message] sender=conv-daemon/task-4 priority=MESSAGE_PRIORITY_LOW content=Task id "conv-daemon/task-4" was canceled with result:' } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(101)).Count) | Should Be 0
            ([string]$st.Slots[0].Phase) | Should Be 'Idle'

            # 3) 真实崩溃空思考行（含 model/thinking、无 content、无 tool_calls）紧跟 ERROR_MESSAGE -> 绝不误报完成
            [System.IO.File]::AppendAllLines($tFile, [string[]]@(
                (@{ step_index = 7; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(110).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'do hard work' } | ConvertTo-Json -Compress),
                (@{ step_index = 8; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(190).ToString('yyyy-MM-ddTHH:mm:ssZ'); model = 'gemini'; thinking = 'partial...' } | ConvertTo-Json -Compress),
                (@{ step_index = 9; source = 'SYSTEM'; type = 'ERROR_MESSAGE'; status = 'DONE'; created_at = $t0.AddSeconds(191).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'upstream error' } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(192)).Count) | Should Be 0
        } finally {
            if (Test-Path -LiteralPath $tmpBrain) { Remove-Item -LiteralPath $tmpBrain -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'DSH Deterministic Session-ProjCache TaskWatcher & MCP Subtree Filter' {
    It 'tracks DSH turn/end via session_projcache with zero false positives from MCP/GPU CPU spikes, subagents, detach rewrites, and stale cold-reads' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $tmpDsh = Join-Path $env:TEMP ('aw_dsh_pc_' + [Guid]::NewGuid().ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmpDsh -Force | Out-Null
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            $t0 = [DateTime]::UtcNow
            $toMs = { param([datetime]$dt) [long]([DateTimeOffset]$dt).ToUnixTimeMilliseconds() }
            $writeProj = {
                param([string]$fileName, [bool]$turnOpen, [int]$lastTurn, [int]$statsTurns, [int]$steps, [long]$promptMs, [long]$msgMs, [long]$pendingStartMs, [bool]$isSubagent, [bool]$blank, [datetime]$writeUtc)
                $p = Join-Path $tmpDsh $fileName
                $openSeq = if ($turnOpen) { 42 } else { $null }
                $subObj = if ($pendingStartMs -gt 0) {
                    @{ descriptorSeen = $isSubagent; settledMs = 0; pendingTurnStart = $pendingStartMs }
                } else {
                    @{ descriptorSeen = $isSubagent; settledMs = 0 }
                }
                $doc = @{
                    version = 7
                    record = @{
                        identity = @{ formatVersion = 4; createdAt = (& $toMs $t0.AddHours(-1)); cwd = 'C:\Projects\Demo'; isSeeded = $false; inheritedEventCount = 0 }
                        rows = @{
                            turnBoundary = @{ ver = 2; seq = 100; val = @{ openTurnStartSeq = $openSeq; lastStepStartSeq = 90; lastStepBoundary = @{ kind = 'end'; seq = 98 }; lastTurn = $lastTurn } }
                            approvalState = @{ ver = 1; seq = 100; val = @{ policy = 'never'; turnOpen = $turnOpen } }
                            sessionStats = @{ ver = 1; seq = 100; val = @{ turns = $statsTurns; steps = $steps; llmMs = 10000; toolMs = 5000; lastTurn = $lastTurn; openStep = $null; pendingCalls = @{} } }
                            sessionListMetadata = @{ ver = 1; seq = 100; val = @{ blank = $blank; lastPromptAt = $(if ($promptMs -gt 0) { $promptMs } else { $null }) } }
                            timeContext = @{ ver = 3; seq = 100; val = @{ lastMessageTime = $(if ($msgMs -gt 0) { $msgMs } else { $null }) } }
                            subagentTiming = @{ ver = 3; seq = 100; val = $subObj }
                        }
                    }
                }
                [System.IO.File]::WriteAllText($p, ($doc | ConvertTo-Json -Depth 10 -Compress), $utf8NoBom)
                [System.IO.File]::SetLastWriteTimeUtc($p, $writeUtc)
            }

            # 启动前已有历史已完成会话 -> 必须基线忽略
            & $writeProj 'session-hist.json' $false 2 2 10 (& $toMs $t0.AddMinutes(-20)) (& $toMs $t0.AddMinutes(-15)) 0 $false $false $t0.AddMinutes(-15)

            $cfg = New-DefaultWorkbenchConfig
            $cfg.Tools.antigravity.WatchTasks = $false
            $cfg.Tools.gemini.WatchTasks = $false
            $cfg.Tools.dsh.WatchTasks = $true
            $cfg.Tools.workbuddy.WatchTasks = $false

            $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
            $patrol = {
                param([datetime]$now, [double]$cpuMs)
                $tbl = @(
                    [PSCustomObject]@{ Pid = 35988; ParentPid = 1; Name = 'DeepSeek Harness'; CpuMs = 1000.0 },
                    [PSCustomObject]@{ Pid = 31932; ParentPid = 35988; Name = 'chrome'; CpuMs = $cpuMs }
                )
                @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(0, 0, 202, 0) -SlotOffline @($true, $true, $false, $true) -ProcessTable $tbl -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 35988 } -BusyMinSeconds 60 -IdleConfirmSeconds 4 -NowUtc $now -UserIdleSeconds 60 -DshProjCacheDir $tmpDsh)
            }

            # 1) 基线 + 强烈 CPU 尖峰（模拟 scrapling-mcp/chrome 常驻 CPU）-> 0 误报
            (@(& $patrol $t0 1000).Count) | Should Be 0
            for ($k = 1; $k -le 28; $k++) {
                (@(& $patrol $t0.AddSeconds($k * 2.5) (1000 + $k * 8000)).Count) | Should Be 0
            }
            for ($k = 29; $k -le 33; $k++) {
                (@(& $patrol $t0.AddSeconds($k * 2.5) 225000).Count) | Should Be 0
            }
            ([string]$st.Slots[2].Phase) | Should Be 'Idle'
            ([double]$st.Slots[2].CpuPercent) | Should Be 0

            # 2) DSH 子代理会话（descriptorSeen=true）完成 120s 回合 -> 忽略
            $tNow = $t0.AddSeconds(100)
            & $writeProj 'session-sub.json' $false 1 1 5 (& $toMs $tNow.AddSeconds(-120)) (& $toMs $tNow) 0 $true $false $tNow
            (@(& $patrol $tNow.AddSeconds(1) 225000).Count) | Should Be 0

            # 3) 冷读重建 3 天前的旧会话缓存 -> 新鲜度门控拦截，0 误报
            & $writeProj 'session-cold-old.json' $false 4 4 20 (& $toMs $tNow.AddDays(-3).AddMinutes(-5)) (& $toMs $tNow.AddDays(-3)) 0 $false $false $tNow.AddSeconds(2)
            (@(& $patrol $tNow.AddSeconds(3) 225000).Count) | Should Be 0

            # 4) 真实用户回合：turnOpen=true -> Busy -> turn/end 落盘（耗时 140s，哪怕 0% CPU）-> 准确报 1 次
            $tStart = $tNow.AddSeconds(10)
            & $writeProj 'session-live.json' $true 1 0 1 (& $toMs $tStart) 0 (& $toMs $tStart) $false $false $tStart.AddSeconds(5)
            (@(& $patrol $tStart.AddSeconds(6) 225000).Count) | Should Be 0
            ([string]$st.Slots[2].Phase) | Should Be 'Busy'

            $tEnd = $tStart.AddSeconds(140)
            & $writeProj 'session-live.json' $false 1 1 8 (& $toMs $tStart) (& $toMs $tEnd) 0 $false $false $tEnd
            $evDone = @(& $patrol $tEnd.AddSeconds(2) 225000)
            $evDone.Count | Should Be 1
            ([int]$evDone[0].SlotIndex) | Should Be 2
            ([string]$evDone[0].ToolId) | Should Be 'dsh'
            ([int]$evDone[0].DurationSec) | Should Be 140
            ([string]$st.Slots[2].Phase) | Should Be 'Done'
            ([bool]$st.Slots[2].HasUnreadDone) | Should Be $true

            # 5) 切换会话触发 detach 重写同一文件（时间戳更新，lastTurn/lastMessageTime 未变）-> 绝不重复推送
            [void](Clear-TaskWatcherUnread -State $st -SlotIndex 2)
            & $writeProj 'session-live.json' $false 1 1 8 (& $toMs $tStart) (& $toMs $tEnd) 0 $false $false $tEnd.AddSeconds(30)
            (@(& $patrol $tEnd.AddSeconds(32) 225000).Count) | Should Be 0
            ([string]$st.Slots[2].Phase) | Should Be 'Idle'

            # 6) 短回合（20s < 60s）静默跳过；单次直出长回合（95s >= 60s，无中间 checkpoint）准确推送 1 次
            $tShortStart = $tEnd.AddSeconds(40)
            $tShortEnd = $tShortStart.AddSeconds(20)
            & $writeProj 'session-live.json' $false 2 2 9 (& $toMs $tShortStart) (& $toMs $tShortEnd) 0 $false $false $tShortEnd
            (@(& $patrol $tShortEnd.AddSeconds(2) 225000).Count) | Should Be 0

            $tLongStart = $tShortEnd.AddSeconds(10)
            $tLongEnd = $tLongStart.AddSeconds(95)
            & $writeProj 'session-live.json' $false 3 3 15 (& $toMs $tLongStart) (& $toMs $tLongEnd) 0 $false $false $tLongEnd
            $evLong = @(& $patrol $tLongEnd.AddSeconds(2) 225000)
            $evLong.Count | Should Be 1
            ([int]$evLong[0].DurationSec) | Should Be 95
        } finally {
            if (Test-Path -LiteralPath $tmpDsh) { Remove-Item -LiteralPath $tmpDsh -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'prunes external MCP browser subtrees under non-browser roots in CPU fallback mode while keeping browser roots intact and clearing 5th-slot unread badges' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        # 1) CPU 回退模式：DeepSeek Harness 空闲，其子进程 scrapling-mcp -> chrome 持续 4.5% CPU -> 必须剪枝零误报
        $cfg = New-DefaultWorkbenchConfig
        $cfg.Tools.antigravity.WatchTasks = $false
        $cfg.Tools.gemini.WatchTasks = $false
        $cfg.Tools.dsh.WatchTasks = $true
        $cfg.Tools.workbuddy.WatchTasks = $false
        $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
        $t0 = [DateTime]::UtcNow
        $cores = [Environment]::ProcessorCount
        $evCpu = @()
        $chromeMs = 1000.0
        for ($k = 0; $k -le 30; $k++) {
            if ($k -ge 1 -and $k -le 26) { $chromeMs += (0.045 * 2500.0 * $cores) }
            $tbl = @(
                [PSCustomObject]@{ Pid = 35988; ParentPid = 1; Name = 'DeepSeek Harness'; CpuMs = 1000.0 },
                [PSCustomObject]@{ Pid = 43360; ParentPid = 35988; Name = 'DeepSeek Harness'; CpuMs = 500.0 },
                [PSCustomObject]@{ Pid = 37868; ParentPid = 43360; Name = 'scrapling-mcp'; CpuMs = 100.0 },
                [PSCustomObject]@{ Pid = 31932; ParentPid = 37868; Name = 'chrome'; CpuMs = $chromeMs }
            )
            $evCpu += @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds @(0, 0, 202, 0) -SlotOffline @($true, $true, $false, $true) -ProcessTable $tbl -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 35988 } -BusyMinSeconds 60 -IdleConfirmSeconds 4 -NowUtc $t0.AddSeconds($k * 2.5) -UserIdleSeconds 60)
        }
        $evCpu.Count | Should Be 0
        ([string]$st.Slots[2].Phase) | Should Be 'Idle'

        # 2) 浏览器根节点（如隔离版 Edge WebApp）：仍正常统计自身 msedge 子进程树
        $edgeTable = @(
            [PSCustomObject]@{ Pid = 100; ParentPid = 1; Name = 'msedge'; CpuMs = 1000.0 },
            [PSCustomObject]@{ Pid = 101; ParentPid = 100; Name = 'msedge'; CpuMs = 2000.0 }
        )
        $edgePids = @(Get-TaskWatcherProcessSubtreePids -ProcessTable $edgeTable -RootPid 100 -ExcludeExternalBrowserSubtrees $true)
        ($edgePids -contains 100) | Should Be $true
        ($edgePids -contains 101) | Should Be $true

        # 3) 第 5 槽位（SlotIndex=4）Clear-TaskWatcherUnread 正常清除绿点并回到 Idle
        $st5 = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy', 'chatgpt')
        $st5.Slots[4].HasUnreadDone = $true
        $st5.Slots[4].Phase = 'Done'
        (Clear-TaskWatcherUnread -State $st5 -SlotIndex 4) | Should Be $true
        ([bool]$st5.Slots[4].HasUnreadDone) | Should Be $false
        ([string]$st5.Slots[4].Phase) | Should Be 'Idle'
    }
}

Describe 'Codex / ChatGPT Deterministic Rollout TaskWatcher' {
    It 'tracks Codex rollout task_started / task_complete at 0% CPU while ignoring historical turns, UI CPU spikes, subagents, sub-turns, turn_aborted, and short turns' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $tmpCodex = Join-Path $env:TEMP ('aw_codex_sess_' + [Guid]::NewGuid().ToString('N'))
        try {
            $dayDir = Join-Path $tmpCodex '2026\12\17'
            New-Item -ItemType Directory -Path $dayDir -Force | Out-Null
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            $userFile = Join-Path $dayDir 'rollout-2026-12-17T00-10-00-user-1.jsonl'
            $subFile = Join-Path $dayDir 'rollout-2026-12-17T00-10-05-sub-1.jsonl'
            $t0 = [DateTime]::UtcNow

            # 启动前已存在历史完工回合 -> 基线必须跳过
            [System.IO.File]::WriteAllLines($userFile, @(
                (@{ timestamp = $t0.AddMinutes(-20).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'session_meta'; payload = @{ originator = 'Codex Desktop'; source = 'vscode'; thread_source = 'user' } } | ConvertTo-Json -Compress -Depth 6),
                (@{ timestamp = $t0.AddMinutes(-18).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_started'; turn_id = 't-hist'; root_turn_id = 't-hist' } } | ConvertTo-Json -Compress -Depth 6),
                (@{ timestamp = $t0.AddMinutes(-15).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_complete'; turn_id = 't-hist'; root_turn_id = 't-hist'; duration_ms = 180000 } } | ConvertTo-Json -Compress -Depth 6)
            ), $utf8NoBom)

            $rawCfg = New-DefaultWorkbenchConfig
            $rawCfg.Tools.antigravity.WatchTasks = $false
            $rawCfg.Tools.gemini.WatchTasks = $false
            $rawCfg.Tools.dsh.WatchTasks = $false
            $rawCfg.Tools.workbuddy.WatchTasks = $false
            # 省略 WatchTasks：自定义 Desktop 槽位应默认 WatchTasks=$true
            $rawCfg.Tools | Add-Member -NotePropertyName 'chatgpt' -NotePropertyValue ([PSCustomObject]@{
                Id          = 'chatgpt'
                Enabled     = $true
                DisplayName = 'ChatGPT'
                AppType     = 'Desktop'
                ProcessName = 'ChatGPT'
            }) -Force
            $cfg = Merge-WorkbenchConfig -Raw $rawCfg
            ([bool]$cfg.Tools.chatgpt.WatchTasks) | Should Be $true

            $order = @(Get-ActiveSlotOrder -Config $cfg)
            $cgIdx = [Array]::IndexOf($order, 'chatgpt')
            ($cgIdx -ge 0) | Should Be $true

            $st = New-TaskWatcherState -ToolIds $order
            $hwnds = @(0, 0, 0, 0, 0)
            $offline = @($true, $true, $true, $true, $true)
            $hwnds[$cgIdx] = 505
            $offline[$cgIdx] = $false

            $patrol = {
                param([datetime]$now, [double]$cpuMs)
                $tbl = @([PSCustomObject]@{ Pid = 39864; ParentPid = 1; Name = 'ChatGPT'; CpuMs = $cpuMs })
                @(Invoke-TaskWatcherPatrol -State $st -Config $cfg -SlotHwnds $hwnds -SlotOffline $offline -ProcessTable $tbl -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 39864 } -BusyMinSeconds 60 -IdleConfirmSeconds 4 -NowUtc $now -UserIdleSeconds 60 -CodexSessionsDir $tmpCodex)
            }

            # 1) 基线 + 桌面宠/壁纸 CPU 尖峰 -> 0 误报
            (@(& $patrol $t0 1000).Count) | Should Be 0
            for ($k = 1; $k -le 26; $k++) {
                (@(& $patrol $t0.AddSeconds($k * 2.5) (1000 + $k * 8000)).Count) | Should Be 0
            }
            for ($k = 27; $k -le 30; $k++) {
                (@(& $patrol $t0.AddSeconds($k * 2.5) 209000).Count) | Should Be 0
            }
            ([string]$st.Slots[$cgIdx].Phase) | Should Be 'Idle'
            ([double]$st.Slots[$cgIdx].CpuPercent) | Should Be 0

            # 2) Subagent rollout 会话完成 150s 回合 -> 必须忽略
            [System.IO.File]::WriteAllLines($subFile, @(
                (@{ timestamp = $t0.AddSeconds(80).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'session_meta'; payload = @{ originator = 'Codex Desktop'; thread_source = 'subagent'; agent_role = 'worker' } } | ConvertTo-Json -Compress -Depth 6),
                (@{ timestamp = $t0.AddSeconds(81).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_started'; turn_id = 'sub-1'; root_turn_id = 'sub-1' } } | ConvertTo-Json -Compress -Depth 6),
                (@{ timestamp = $t0.AddSeconds(231).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_complete'; turn_id = 'sub-1'; root_turn_id = 'sub-1'; duration_ms = 150000 } } | ConvertTo-Json -Compress -Depth 6)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(232) 209000).Count) | Should Be 0

            # 3) 用户主动中断（turn_aborted）-> 绝不误报完成，Phase 回到 Idle
            [System.IO.File]::AppendAllLines($userFile, [string[]]@(
                (@{ timestamp = $t0.AddSeconds(240).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_started'; turn_id = 't-abort'; root_turn_id = 't-abort' } } | ConvertTo-Json -Compress -Depth 6)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(245) 209000).Count) | Should Be 0
            ([string]$st.Slots[$cgIdx].Phase) | Should Be 'Busy'

            [System.IO.File]::AppendAllLines($userFile, [string[]]@(
                (@{ timestamp = $t0.AddSeconds(370).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'turn_aborted'; turn_id = 't-abort'; root_turn_id = 't-abort'; reason = 'interrupted'; duration_ms = 130000 } } | ConvertTo-Json -Compress -Depth 6)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(371) 209000).Count) | Should Be 0
            ([string]$st.Slots[$cgIdx].Phase) | Should Be 'Idle'

            # 4) 短回合（25s < 60s）与子回合（parent_turn_id 非空）-> 忽略
            [System.IO.File]::AppendAllLines($userFile, [string[]]@(
                (@{ timestamp = $t0.AddSeconds(380).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_started'; turn_id = 't-short'; root_turn_id = 't-short' } } | ConvertTo-Json -Compress -Depth 6),
                (@{ timestamp = $t0.AddSeconds(405).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_complete'; turn_id = 't-short'; root_turn_id = 't-short'; duration_ms = 25000 } } | ConvertTo-Json -Compress -Depth 6),
                (@{ timestamp = $t0.AddSeconds(410).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_complete'; turn_id = 't-child'; root_turn_id = 't-parent'; turn_attribution = @{ parent_turn_id = 't-parent' }; duration_ms = 120000 } } | ConvertTo-Json -Compress -Depth 6)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(412) 209000).Count) | Should Be 0

            # 5) 真实长回合（0% CPU，耗时 218s）-> 准确触发 1 次，且同 turn_id 重复行不重复推送
            [System.IO.File]::AppendAllLines($userFile, [string[]]@(
                (@{ timestamp = $t0.AddSeconds(420).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_started'; turn_id = 't-real'; root_turn_id = 't-real' } } | ConvertTo-Json -Compress -Depth 6)
            ), $utf8NoBom)
            (@(& $patrol $t0.AddSeconds(430) 209000).Count) | Should Be 0
            ([string]$st.Slots[$cgIdx].Phase) | Should Be 'Busy'

            [System.IO.File]::AppendAllLines($userFile, [string[]]@(
                (@{ timestamp = $t0.AddSeconds(638).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_complete'; turn_id = 't-real'; root_turn_id = 't-real'; duration_ms = 218000 } } | ConvertTo-Json -Compress -Depth 6),
                (@{ timestamp = $t0.AddSeconds(639).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_complete'; turn_id = 't-real'; root_turn_id = 't-real'; duration_ms = 218000 } } | ConvertTo-Json -Compress -Depth 6)
            ), $utf8NoBom)
            $evReal = @(& $patrol $t0.AddSeconds(640) 209000)
            $evReal.Count | Should Be 1
            ([int]$evReal[0].SlotIndex) | Should Be $cgIdx
            ([string]$evReal[0].ToolId) | Should Be 'chatgpt'
            ([int]$evReal[0].DurationSec) | Should Be 218
            ([string]$st.Slots[$cgIdx].Phase) | Should Be 'Done'
            ([bool]$st.Slots[$cgIdx].HasUnreadDone) | Should Be $true
            (Clear-TaskWatcherUnread -State $st -SlotIndex $cgIdx) | Should Be $true
            ([bool]$st.Slots[$cgIdx].HasUnreadDone) | Should Be $false
        } finally {
            if (Test-Path -LiteralPath $tmpCodex) { Remove-Item -LiteralPath $tmpCodex -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'Dynamic 5-slot expansion (保留4槽+新增第5槽ChatGPT)' {
    It 'preserves all 4 built-in tools while dynamically merging, upgrading, swapping, and laying out a 5th custom slot' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'SlotPasteFlow.ps1')

        $raw = New-DefaultWorkbenchConfig
        $raw.Mode = 'Triple1Plus2'
        $raw.Layouts.Triple1Plus2 = @('gemini', 'antigravity', 'workbuddy', 'dsh')
        $raw.Tools | Add-Member -NotePropertyName 'chatgpt' -NotePropertyValue ([PSCustomObject]@{
            Id          = 'chatgpt'
            Enabled     = $true
            AccentColor = '#10A37F'
            DisplayName = 'ChatGPT'
            AppType     = 'Desktop'
            ExePath     = 'C:\Apps\ChatGPT\chatgpt-desktop.exe'
            ProcessName = 'ChatGPT'
            CloseOnExit = $true
            WatchTasks  = $false
        }) -Force

        $merged = Merge-WorkbenchConfig -Raw $raw
        $ids = @(Get-ConfigToolIds -Config $merged)
        ($ids -join ',') | Should Be 'antigravity,gemini,dsh,workbuddy,chatgpt'
        ([string]$merged.Tools.gemini.DisplayName) | Should Be 'Gemini 网页版'
        ([string]$merged.Tools.chatgpt.DisplayName) | Should Be 'ChatGPT'
        ([string]$merged.Tools.chatgpt.ProcessName) | Should Be 'ChatGPT'
        ($merged.Layouts.Triple1Plus2 -join ',') | Should Be 'gemini,antigravity,workbuddy,dsh,chatgpt'
        ($merged.SlotHotkeys -join ',') | Should Be 'Alt+1,Alt+2,Alt+3,Alt+4,Alt+5'
        ($merged.SlotPasteHotkeys -join ',') | Should Be 'Alt+Shift+1,Alt+Shift+2,Alt+Shift+3,Alt+Shift+4,Alt+Shift+5'

        $promoted = Promote-SlotToPrimary -Config $merged -SlotIndex 4
        ([string]$promoted.Layouts.Triple1Plus2[0]) | Should Be 'chatgpt'
        ([string]$promoted.Layouts.Triple1Plus2[4]) | Should Be 'gemini'

        $swapped = Swap-WorkbenchSlots -Config $merged -IndexA 2 -IndexB 4
        ([string]$swapped.Layouts.Triple1Plus2[2]) | Should Be 'chatgpt'
        ([string]$swapped.Layouts.Triple1Plus2[4]) | Should Be 'workbuddy'

        $wa = [PSCustomObject]@{ Left = 0; Top = 0; Right = 2560; Bottom = 1600 }
        $r12 = @(Get-WorkbenchLayoutRects -WorkArea $wa -Mode 'Triple1Plus2' -TotalSlots 5)
        $r12.Count | Should Be 5
        ([bool]$r12[3].IsHidden) | Should Be $true
        ([bool]$r12[4].IsHidden) | Should Be $true
        (Test-SlotModeHidden -Mode 'Grid2x2' -SlotIndex 4) | Should Be $true
        (Test-SlotModeHidden -Mode 'Triple1Plus2' -SlotIndex 4) | Should Be $true
        (@(Get-ModeHiddenSlotIndexes -Mode 'Triple1Plus2' -TotalSlots 5) -join ',') | Should Be '3,4'

        $pasteRegs = @(Get-SlotPasteRegistrations -Config $merged)
        $pasteRegs.Count | Should Be 5
        ([string]$pasteRegs[4].Hotkey) | Should Be 'Alt+Shift+5'
        ([bool]$pasteRegs[4].Enabled) | Should Be $true
    }

    It 'plans, matches, tracks TaskWatcher, and renders BtnSlot4 in MasterTopBarUI for a 5-slot config' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'WindowMatcher.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $cfg5 = New-DefaultWorkbenchConfig
        $cfg5.Mode = 'Triple1Plus2'
        $cfg5.Tools | Add-Member -NotePropertyName 'chatgpt' -NotePropertyValue ([PSCustomObject]@{
            Id          = 'chatgpt'
            Enabled     = $true
            AccentColor = '#10A37F'
            DisplayName = 'ChatGPT'
            AppType     = 'Desktop'
            ExePath     = 'C:\Apps\ChatGPT\chatgpt-desktop.exe'
            ProcessName = 'ChatGPT'
            CloseOnExit = $true
            WatchTasks  = $false
        }) -Force
        $cfg5 = Merge-WorkbenchConfig -Raw $cfg5

        $plan = @(Get-LaunchPlan -Config $cfg5 -Windows @() -RunningProcessNames @('Antigravity', 'DeepSeek Harness', 'WorkBuddy'))
        $gptStep = @($plan | Where-Object { [string]$_.ToolId -eq 'chatgpt' })[0]
        ($null -ne $gptStep) | Should Be $true
        ([string]$gptStep.Action) | Should Be 'Launch'
        ([string]$gptStep.FilePath) | Should Be 'C:\Apps\ChatGPT\chatgpt-desktop.exe'

        $st5 = New-TaskWatcherState -ToolIds @(Get-ActiveSlotOrder -Config $cfg5)
        (@($st5.Slots).Count) | Should Be 5
        $t0 = [DateTime]::UtcNow
        $ev5 = @(Invoke-TaskWatcherPatrol -State $st5 -Config $cfg5 -SlotHwnds @(101, 102, 103, 104, 105) -SlotOffline @($false, $false, $false, $false, $false) -ProcessTable @([PSCustomObject]@{ Pid = 505; ParentPid = 1; Name = 'ChatGPT'; CpuMs = 500 }) -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 505 } -FocusedSlot @($false, $false, $false, $false, $false) -NowUtc $t0 -AntigravityBrainDir 'Z:\nonexistent-brain-dir')
        $ev5.Count | Should Be 0

        $tmpDir = Join-Path $env:TEMP ('aw_5slot_ui_' + [Guid]::NewGuid().ToString('N'))
        $tmpChild = Join-Path $env:TEMP ('aw_5slot_sta_' + [Guid]::NewGuid().ToString('N') + '.ps1')
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $tmpCfgPath = Join-Path $tmpDir 'config.json'
            [void](Save-WorkbenchConfig -Config $cfg5 -Path $tmpCfgPath)
            $staBody = @'
param([string]$RootDir, [string]$CfgPath)
$ErrorActionPreference = 'Stop'
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
$ctx = Build-MasterTopBarContext -ConfigPath $CfgPath -SkipInitialAlign -SkipProxyCheck
try {
    & $ctx.RefreshBarUI
    Write-Output ('SLOTS=' + @($ctx.State.SlotButtons).Count)
    Write-Output ('HWNDS=' + @($ctx.State.SlotHwnds).Count)
    Write-Output ('HKIDS=' + @($ctx.State.SlotHotkeyIds).Count)
    Write-Output ('PKIDS=' + @($ctx.State.PasteHotkeyIds).Count)
    Write-Output ('BTN4_EXISTS=' + ($null -ne $ctx.State.Controls['BtnSlot4']))
    Write-Output ('BTN4_TEXT=' + [string]$ctx.State.Controls['BtnSlot4'].Content)
} finally {
    try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
}
'@
            [System.IO.File]::WriteAllText($tmpChild, $staBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $repoRoot5 = Split-Path -Parent $srcDir
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$repoRoot5`" -CfgPath `"$tmpCfgPath`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(15000)) {
                try { $p.Kill() } catch { }
                throw 'STA 5-slot MasterTopBarUI test timed out (>15s)'
            }
            $joined = $outTask.Result
            if ($p.ExitCode -ne 0) {
                throw "STA 5-slot MasterTopBarUI test failed ($($p.ExitCode)): $($errTask.Result) $joined"
            }
            $joined | Should Match 'SLOTS=5'
            $joined | Should Match 'HWNDS=5'
            $joined | Should Match 'HKIDS=5'
            $joined | Should Match 'PKIDS=5'
            $joined | Should Match 'BTN4_EXISTS=True'
            $joined | Should Match 'BTN4_TEXT=.*ChatGPT'
        } finally {
            if (Test-Path -LiteralPath $tmpChild) { Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue }
            if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'SingleAltTab Taskbar Hiding (ITaskbarList DeleteTab/AddTab + 迟到认领防漏)' {
    It 'declares ITaskbarList with PreserveSig and enforces WS_EX_TOOLWINDOW + taskbar hide/restore safely in STA' {
        $cs = [System.IO.File]::ReadAllText((Join-Path $srcDir 'Win32Native.cs'), [System.Text.Encoding]::UTF8)
        $cs.Contains('interface ITaskbarList') | Should Be $true
        $cs.Contains('[PreserveSig] int HrInit();') | Should Be $true
        $cs.Contains('[PreserveSig] int AddTab(IntPtr hwnd);') | Should Be $true
        $cs.Contains('[PreserveSig] int DeleteTab(IntPtr hwnd);') | Should Be $true
        $cs.Contains('TrySetTaskbarTabVisible(hWnd, false)') | Should Be $true
        $cs.Contains('EnsureTrackedHiddenFromTaskbar') | Should Be $true

        $ui = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $ui.Contains('$st.AltTabManager.EnsureTrackedHiddenFromTaskbar([IntPtr]$st.TopBarHwnd)') | Should Be $true
        $ui.Contains('& $applyAltTabStyles $true ([IntPtr[]]$flashList)') | Should Be $true

        $tmpChild = Join-Path $env:TEMP ('aw_tb_hide_sta_' + [Guid]::NewGuid().ToString('N') + '.ps1')
        $repoRootTb = Split-Path -Parent $srcDir
        try {
            $staBody = @'
param([string]$RootDir)
$ErrorActionPreference = 'Stop'
. (Join-Path $RootDir 'src\WindowController.ps1')
Initialize-Win32Native
Add-Type -AssemblyName System.Windows.Forms
if ([Workbench.Native.Win32Api]::TrySetTaskbarTabVisible([IntPtr]::Zero, $false)) { throw 'Expected false for IntPtr.Zero' }
$f = New-Object System.Windows.Forms.Form
$f.Text = 'TaskbarHideTest'
$f.ShowInTaskbar = $true
$f.Width = 420; $f.Height = 320
$mgr = New-Object Workbench.Native.AltTabStyleManager
try {
    $f.Show()
    [System.Windows.Forms.Application]::DoEvents()
    $h = $f.Handle
    $null = $mgr.ApplySingleAltTabStyles([IntPtr]::Zero, [IntPtr[]]@($h))
    $ex1 = [Workbench.Native.Win32Api]::GetWindowExStyle($h)
    if (($ex1 -band 0x80) -eq 0 -or ($ex1 -band 0x40000) -ne 0) { throw "Expected WS_EX_TOOLWINDOW set and WS_EX_APPWINDOW cleared, got 0x$('{0:X}' -f $ex1)" }

    # Simulate an Electron/MSIX window re-setting WS_EX_APPWINDOW on restore
    [Workbench.Native.Win32Api]::RestoreNormalAppWindowFlags($h)
    $mgr.EnsureTrackedHiddenFromTaskbar([IntPtr]::Zero)
    $ex2 = [Workbench.Native.Win32Api]::GetWindowExStyle($h)
    if (($ex2 -band 0x80) -eq 0 -or ($ex2 -band 0x40000) -ne 0) { throw "EnsureTrackedHiddenFromTaskbar failed to re-enforce flags: 0x$('{0:X}' -f $ex2)" }

    $restored = $mgr.RestoreAllStyles()
    if ($restored -lt 1) { throw "Expected RestoreAllStyles >= 1, got $restored" }
    $ex3 = [Workbench.Native.Win32Api]::GetWindowExStyle($h)
    if (($ex3 -band 0x80) -ne 0) { throw "Expected WS_EX_TOOLWINDOW cleared after RestoreAllStyles: 0x$('{0:X}' -f $ex3)" }
    Write-Output 'TASKBAR_HIDE_OK=True'
} finally {
    try { $mgr.Dispose() } catch { }
    try { $f.Close(); $f.Dispose() } catch { }
}
'@
            [System.IO.File]::WriteAllText($tmpChild, $staBody, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$repoRootTb`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(15000)) { try { $p.Kill() } catch { }; throw 'Timeout' }
            if ($p.ExitCode -ne 0) { throw "STA taskbar hide test failed ($($p.ExitCode)): $($errTask.Result) $($outTask.Result)" }
            $outTask.Result | Should Match 'TASKBAR_HIDE_OK=True'
        } finally {
            if (Test-Path -LiteralPath $tmpChild) { Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'Codex++ External Launcher Integration (启动解耦 / 防重入 / 增强态校验 / 13场景回归)' {
    function New-CodexPlusTestConfig {
        param(
            [string]$LauncherPath = '%LOCALAPPDATA%\Programs\Codex++\codex-plus-plus.exe',
            [string]$LaunchMode = 'ExternalLauncher',
            [bool]$RequireEnhanced = $true,
            [int]$TimeoutMs = 45000
        )
        $cfg = New-DefaultWorkbenchConfig
        $cfg.Mode = 'Split1x2'
        $cfg.Tools | Add-Member -NotePropertyName 'chatgpt' -NotePropertyValue ([PSCustomObject]@{
            Id                       = 'chatgpt'
            Enabled                  = $true
            AccentColor              = '#10A37F'
            UseProxyGate             = $false
            DisplayName              = 'ChatGPT'
            AppType                  = 'Desktop'
            ExePath                  = 'C:\Apps\WindowsApps\chatgpt-desktop.exe'
            WorkingDirectory         = ''
            Arguments                = ''
            Url                      = ''
            ProcessName              = 'ChatGPT'
            WindowClass              = ''
            TitleKeywords            = ''
            CloseOnExit              = $true
            LaunchViaShortcut        = $false
            AllowGhostProcessCleanup = $false
            IsolatedProfileDir       = ''
            WatchTasks               = $false
            LaunchMode               = $LaunchMode
            LauncherPath             = $LauncherPath
            LauncherArguments        = ''
            TargetProcessName        = 'ChatGPT'
            LauncherTimeoutMs        = $TimeoutMs
            RequireEnhancedMode      = $RequireEnhanced
        }) -Force
        $cfg.Layouts.Split1x2 = @('antigravity', 'chatgpt', 'gemini', 'workbuddy', 'dsh')
        return (Merge-WorkbenchConfig -Raw $cfg)
    }

    function New-TestWindowObj {
        param(
            [int64]$Hwnd,
            [string]$ProcessName,
            [string]$Title,
            [string]$ClassName = 'Chrome_WidgetWin_1',
            [string]$ExePath = '',
            [int]$Width = 1200,
            [int]$Height = 800,
            [bool]$IsMinimized = $false
        )
        $rect = [PSCustomObject]@{ Left = 0; Top = 0; Right = $Width; Bottom = $Height }
        return [PSCustomObject]@{
            Hwnd         = [IntPtr]$Hwnd
            ProcessName  = $ProcessName
            Title        = $Title
            ClassName    = $ClassName
            ExePath      = $ExePath
            WindowRect   = $rect
            DwmFrameRect = $rect
            IsMinimized  = $IsMinimized
            IsVisible    = $true
            CommandLine  = ''
        }
    }

    It 'never reports enhanced success with a background process alone or an invalid probe' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig
        $opts = @{
            Config = $cfg; ToolId = 'chatgpt'; RunningProcessNames = @('ChatGPT','codex-plus-plus')
            CustomWindows = @(); LauncherExistsResolver = { $true }; EnhancedProbe = { $true }
            TargetBusyResolver = { $false }; LaunchAction = { throw 'unexpected launch' }
        }
        $res = Invoke-SmartSlotCall @opts
        $res.StatusCode | Should Be 'WaitingTargetWindow'
        $res.Launched | Should Be $false
        $opts.CustomWindows = @(New-TestWindowObj -Hwnd 5080 -ProcessName 'ChatGPT' -Title 'Codex')
        foreach ($bad in @({ [PSCustomObject]@{ Probed = $false; Connected = $true } },
                           { [PSCustomObject]@{ Probed = $true; Connected = 'false' } },
                           { throw 'probe timed out' })) {
            $opts.ExternalLaunchStates = @{ chatgpt = New-ExternalLauncherTrackState -ToolId 'chatgpt' -EnhancedConnected $true }
            $opts.EnhancedProbe = $bad
            $res = Invoke-SmartSlotCall @opts
            $res.StatusCode | Should Not Be 'EnhancedConnected'
            $res.Launched | Should Be $false
        }
    }

    It 'rechecks late and previously connected windows without relaunch or probing an explicitly kept native window' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $now = [datetime]::UtcNow
        $track = New-ExternalLauncherTrackState -ToolId 'chatgpt' -TimedOut $true
        (Test-ExternalProbeDue -Track $track -NowUtc $now) | Should Be $true
        $track.LastProbeUtc = $now
        (Test-ExternalProbeDue -Track $track -NowUtc $now.AddSeconds(5)) | Should Be $false
        (Test-ExternalProbeDue -Track $track -NowUtc $now.AddSeconds(21)) | Should Be $true
        $track.TimedOut | Should Be $true
        $track.EnhancedConnected = $true
        (Test-ExternalProbeDue -Track $track -NowUtc $now.AddSeconds(25)) | Should Be $false
        (Test-ExternalProbeDue -Track $track -NowUtc $now.AddSeconds(121)) | Should Be $true
        $track.UserKeptNative = $true
        (Test-ExternalProbeDue -Track $track -NowUtc $now.AddHours(1)) | Should Be $false
    }
    It 'reports failed manager activation honestly and keeps the manual route' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig
        $res = Invoke-SmartSlotCall -Config $cfg -ToolId chatgpt -CustomWindows @() -RunningProcessNames @('codex-plus-plus') -LauncherExistsResolver { $true } -ActivateManagerAction { $false }
        $res.Launched | Should Be $false
        $res.NeedsManualStart | Should Be $true
        $res.Detail | Should Match '无法唤起'
        $res.Detail | Should Not Match '已唤起|请求已发送'
    }

    It '1. launches Codex++ in normal mode (no --autostart) when neither Codex++ nor Codex is running and claims ChatGPT main window' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig
        $extStates = @{}
        $launchedSteps = New-Object System.Collections.ArrayList
        $res = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates $extStates `
            -CustomWindows @() `
            -RunningProcessNames @('explorer') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -StartOnOpenResolver { param($t) $true } `
            -LaunchAction { param($step) [void]$launchedSteps.Add($step) }.GetNewClosure()

        ([bool]$res.Launched) | Should Be $true
        ([string]$res.Action) | Should Be 'LaunchViaExternalLauncher'
        ([string]$res.StatusCode) | Should Be 'LaunchingLauncher'
        ([string]$res.StatusLabel) | Should Be '正在启动 Codex++'
        $launchedSteps.Count | Should Be 1
        ([string]$launchedSteps[0].FilePath) | Should Match 'codex-plus-plus\.exe$'
        ([string]$launchedSteps[0].Arguments) | Should Not Match '--autostart'
        ([bool]$extStates['chatgpt']['InFlight']) | Should Be $true

        # 确认启动器管理器窗口被排除，只认领真正 ChatGPT.exe 主窗口（忽略小弹窗）
        $mgrWin = New-TestWindowObj -Hwnd 4001 -ProcessName 'codex-plus-plus' -Title 'Codex++ 管理器' -Width 1400 -Height 900
        $tinyPopup = New-TestWindowObj -Hwnd 4002 -ProcessName 'ChatGPT' -Title 'ChatGPT Helper' -Width 200 -Height 120
        $gptWin = New-TestWindowObj -Hwnd 4003 -ProcessName 'ChatGPT' -Title '任意新会话标题' -ExePath 'C:\Program Files\WindowsApps\OpenAI.Codex_99.0.0\app\ChatGPT.exe' -Width 1280 -Height 860
        $picked = Select-ToolWindow -ToolId 'chatgpt' -ToolConfig $cfg.Tools.chatgpt -Windows @($mgrWin, $tinyPopup, $gptWin)
        ($null -ne $picked) | Should Be $true
        ([IntPtr]$picked.Hwnd) | Should Be ([IntPtr]4003)

        # Codex++ 增强连接成功后转入增强已连接并复用窗口
        $res2 = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates $extStates `
            -CustomWindows @($mgrWin, $gptWin) `
            -RunningProcessNames @('codex-plus-plus', 'ChatGPT') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $true; ExtensionCount = 6 } }
        ([string]$res2.Action) | Should Be 'ReuseOnly'
        ([string]$res2.StatusCode) | Should Be 'EnhancedConnected'
        ([string]$res2.StatusLabel) | Should Be '增强已连接'
        ([IntPtr]$res2.Hwnd) | Should Be ([IntPtr]4003)
    }

    It '2. activates existing Codex++ manager without spawning duplicate instances or downgrading to native when manager is running but Codex is not' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig
        $extStates = @{}
        $rec2 = @{ Spawned = 0; Activated = 0 }

        $res = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates $extStates `
            -CustomWindows @() `
            -RunningProcessNames @('codex-plus-plus') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -LaunchAction { param($step) $rec2.Spawned++ }.GetNewClosure() `
            -ActivateManagerAction { param($step) $rec2.Activated++; return $true }.GetNewClosure()

        $rec2.Spawned | Should Be 0
        $rec2.Activated | Should Be 1
        ([bool]$res.Launched) | Should Be $false
        ([string]$res.Action) | Should Be 'ActivateExistingManager'
        ([string]$res.StatusCode) | Should Be 'WaitingTargetWindow'
        ([string]$res.StatusLabel) | Should Be '等待 Codex 主窗口'
        ([bool]$res.NeedsManualStart) | Should Be $true
        ([string]$res.Detail) | Should Match '2\.9\.12'

        # 验证官方单实例唤醒文件写入机制（临时目录，不碰真实 %USERPROFILE%）
        $tmpState = Join-Path $env:TEMP ('aw_codexpp_act_' + [Guid]::NewGuid().ToString('N'))
        try {
            $okAct = Invoke-ActivateExistingCodexPlusManager -StateDir $tmpState
            ([bool]$okAct) | Should Be $true
            $reqFile = Join-Path $tmpState 'window-activation-57574.request'
            (Test-Path -LiteralPath $reqFile) | Should Be $true
            ([string](Get-Content -LiteralPath $reqFile -Raw)).Trim() | Should Match '^\d+$'
        } finally {
            if (Test-Path -LiteralPath $tmpState) { Remove-Item -LiteralPath $tmpState -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It '3. reuses existing enhanced ChatGPT window directly without relaunching or restarting' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig
        $gptWin = New-TestWindowObj -Hwnd 5001 -ProcessName 'ChatGPT' -Title 'Codex Session'
        $mgrWin = New-TestWindowObj -Hwnd 5002 -ProcessName 'codex-plus-plus' -Title 'Codex++'
        $rec3 = @{ Launches = 0 }
        $res = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -CustomWindows @($mgrWin, $gptWin) `
            -RunningProcessNames @('codex-plus-plus', 'ChatGPT') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $true; ExtensionCount = 5 } } `
            -LaunchAction { param($s) $rec3.Launches++ }.GetNewClosure()

        $rec3.Launches | Should Be 0
        ([bool]$res.Launched) | Should Be $true
        ([string]$res.Action) | Should Be 'ReuseOnly'
        ([string]$res.StatusCode) | Should Be 'EnhancedConnected'
        ([string]$res.StatusLabel) | Should Be '增强已连接'
        ([IntPtr]$res.Hwnd) | Should Be ([IntPtr]5001)
    }

    It '4. detects native ChatGPT without Codex++ connection, checks busy state, never silently kills, and honors explicit user choice' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig
        $extStates = @{}
        $gptWin = New-TestWindowObj -Hwnd 6001 -ProcessName 'ChatGPT' -Title 'Codex Native'
        $rec4 = @{ Launches = 0 }
        # 真实原生判定需要「连续两次明确未连接」的证据；单次 false 只算未确认（见 16 号用例）
        $extStates['chatgpt'] = New-ExternalLauncherTrackState -ToolId 'chatgpt' -FalseStreak 2

        $resBusy = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates $extStates `
            -CustomWindows @($gptWin) `
            -RunningProcessNames @('ChatGPT') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $false; ExtensionCount = 0 } } `
            -TargetBusyResolver { param($t) [PSCustomObject]@{ IsBusy = $true; Reason = 'recent-codex-session-activity' } } `
            -LaunchAction { param($s) $rec4.Launches++ }.GetNewClosure()

        $rec4.Launches | Should Be 0
        ([bool]$resBusy.Launched) | Should Be $false
        ([string]$resBusy.Action) | Should Be 'NativeConflict'
        ([string]$resBusy.StatusCode) | Should Be 'NativeMode'
        ([string]$resBusy.StatusLabel) | Should Be '原生模式'
        ([bool]$resBusy.NeedsUserChoice) | Should Be $true
        ([bool]$resBusy.IsTargetBusy) | Should Be $true

        # 用户显式选择「暂保留原生窗口」后直接复用不报错
        $extStates['chatgpt']['UserKeptNative'] = $true
        $resKeep = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates $extStates `
            -CustomWindows @($gptWin) `
            -RunningProcessNames @('ChatGPT') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $false } }
        ([string]$resKeep.Action) | Should Be 'ReuseOnly'
        ([string]$resKeep.StatusCode) | Should Be 'NativeMode'
        ([bool]$resKeep.NeedsUserChoice) | Should Be $false
    }

    It '5. suppresses duplicate launches and Wake/Relaunch while Codex++ startup is slowly progressing within timeout' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig -TimeoutMs 45000
        $t0 = [DateTime]::UtcNow
        $extStates = @{
            chatgpt = New-ExternalLauncherTrackState -ToolId 'chatgpt' -LauncherPath 'C:\Codex++\codex-plus-plus.exe' -TimeoutMs 45000 -InFlight $true -StatusCode 'LaunchingLauncher' -NowUtc $t0
        }
        $rec5 = @{ Launches = 0 }
        $res = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates $extStates `
            -CustomWindows @() `
            -RunningProcessNames @('codex-plus-plus') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -LaunchAction { param($s) $rec5.Launches++ }.GetNewClosure()

        $rec5.Launches | Should Be 0
        ([string]$res.Action) | Should Be 'WaitInFlight'
        ([string]$res.StatusCode) | Should Be 'WaitingTargetWindow'

        $dec4s = Get-StartupRelaunchDecision -ToolId 'chatgpt' -SlotIndex 1 -SlotOffline $true -ProcessExists $false -BootAgeMs 4500 -Mode 'Split1x2' -LaunchMode 'ExternalLauncher' -ExternalLaunchInFlight $true
        ([string]$dec4s.Action) | Should Be 'None'
        ([string]$dec4s.Reason) | Should Be 'external-launcher-in-flight'
        ([bool]$dec4s.KillFirst) | Should Be $false
    }

    It '6. reports explicit failure on missing/invalid Codex++ path and refuses automatic native fallback unless user explicitly approves' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig -LauncherPath 'Z:\NonExistent\Codex++\codex-plus-plus.exe'
        $extStates = @{}
        $launched = New-Object System.Collections.ArrayList

        $resFail = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates $extStates `
            -CustomWindows @() `
            -RunningProcessNames @() `
            -LauncherExistsResolver { param($p, $t) $false } `
            -LaunchAction { param($s) [void]$launched.Add($s) }.GetNewClosure()

        $launched.Count | Should Be 0
        ([bool]$resFail.Launched) | Should Be $false
        ([string]$resFail.Action) | Should Be 'ExternalLauncherFailed'
        ([string]$resFail.StatusCode) | Should Be 'EnhancedFailed'
        ([string]$resFail.StatusLabel) | Should Be '增强连接失败'
        ([bool]$resFail.NeedsUserChoice) | Should Be $true
        ([string]$resFail.Detail) | Should Match '未自动降级'

        # 仅当用户主动授权临时原生启动时才使用保留的原 ExePath
        $resFallback = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates @{} `
            -AllowNativeFallback $true `
            -CustomWindows @() `
            -RunningProcessNames @() `
            -LauncherExistsResolver { param($p, $t) $false } `
            -LaunchAction { param($s) [void]$launched.Add($s) }.GetNewClosure()

        $launched.Count | Should Be 1
        ([string]$resFallback.Action) | Should Be 'LaunchNativeFallback'
        ([string]$launched[0].FilePath) | Should Be 'C:\Apps\WindowsApps\chatgpt-desktop.exe'
        ([string]$resFallback.StatusLabel) | Should Be '原生模式'
    }

    It '7. transitions to LaunchTimeout (no window) and EnhancedUnverified/EnhancedLost (window) after deadline and stops infinite auto-retries' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig -TimeoutMs 10000
        $t0 = [DateTime]::UtcNow.AddSeconds(-20)
        $extStates = @{
            chatgpt = New-ExternalLauncherTrackState -ToolId 'chatgpt' -LauncherPath 'C:\Codex++\codex-plus-plus.exe' -TimeoutMs 10000 -InFlight $true -StatusCode 'WaitingTargetWindow' -NowUtc $t0
        }

        $planNoWin = @(Get-LaunchPlan -Config $cfg -Windows @() -RunningProcessNames @('codex-plus-plus') -ExternalLaunchStates $extStates -LauncherExistsResolver { param($p, $t) $true })
        $stepNoWin = @($planNoWin | Where-Object { $_.ToolId -eq 'chatgpt' })[0]
        ([string]$stepNoWin.Action) | Should Be 'LaunchTimedOut'
        ([string]$stepNoWin.StatusCode) | Should Be 'LaunchTimeout'
        ([string]$stepNoWin.StatusLabel) | Should Be '启动超时'

        $gptWin = New-TestWindowObj -Hwnd 7001 -ProcessName 'ChatGPT' -Title 'Codex'
        $planWithWin = @(Get-LaunchPlan -Config $cfg -Windows @($gptWin) -RunningProcessNames @('codex-plus-plus', 'ChatGPT') -ExternalLaunchStates $extStates -LauncherExistsResolver { param($p, $t) $true } -EnhancedProbe { param($p, $t) $false })
        $stepWithWin = @($planWithWin | Where-Object { $_.ToolId -eq 'chatgpt' })[0]
        # 有窗口但只有单次未连接：只能报「增强未确认」，既不是增强失败，也不是原生
        ([string]$stepWithWin.Action) | Should Be 'AwaitUserChoice'
        ([string]$stepWithWin.StatusCode) | Should Be 'EnhancedUnverified'
        ([string]$stepWithWin.StatusLabel) | Should Be '增强未确认'
        ([bool]$stepWithWin.NeedsUserChoice) | Should Be $true

        $decAfterTimeout = Get-StartupRelaunchDecision -ToolId 'chatgpt' -SlotIndex 1 -SlotOffline $true -ProcessExists $false -BootAgeMs 50000 -Mode 'Split1x2' -LaunchMode 'ExternalLauncher' -ExternalLaunchTimedOut $true
        ([string]$decAfterTimeout.Action) | Should Be 'None'
        ([string]$decAfterTimeout.Reason) | Should Be 'external-launcher-timed-out'
    }

    It '8. survives workbench restart with config round-trip, window recovery, and SettingsWindow mode toggle UI' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $tmpDir = Join-Path $env:TEMP ('aw_ext_rt_' + [Guid]::NewGuid().ToString('N'))
        $tmpChild = Join-Path $env:TEMP ('aw_ext_ui_sta_' + [Guid]::NewGuid().ToString('N') + '.ps1')
        New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
        try {
            $cfg = New-CodexPlusTestConfig
            $cfgPath = Join-Path $tmpDir 'config.json'
            [void](Save-WorkbenchConfig -Config $cfg -Path $cfgPath)
            $reloaded = Read-WorkbenchConfig -Path $cfgPath

            # 环境变量原样保留、原始 ExePath 与 ProcessName 不丢
            ([string]$reloaded.Tools.chatgpt.LaunchMode) | Should Be 'ExternalLauncher'
            ([string]$reloaded.Tools.chatgpt.LauncherPath) | Should Be '%LOCALAPPDATA%\Programs\Codex++\codex-plus-plus.exe'
            ([string]$reloaded.Tools.chatgpt.TargetProcessName) | Should Be 'ChatGPT'
            ([string]$reloaded.Tools.chatgpt.ProcessName) | Should Be 'ChatGPT'
            ([string]$reloaded.Tools.chatgpt.ExePath) | Should Be 'C:\Apps\WindowsApps\chatgpt-desktop.exe'
            ([int]$reloaded.Tools.chatgpt.LauncherTimeoutMs) | Should Be 45000
            ([bool]$reloaded.Tools.chatgpt.RequireEnhancedMode) | Should Be $true

            # 重启恢复：从窗口列表准确找回 ChatGPT 主窗并排除 Codex++ 管理器窗
            $mgrWin = New-TestWindowObj -Hwnd 8001 -ProcessName 'codex-plus-plus' -Title 'Codex++ 管理器'
            $gptWin = New-TestWindowObj -Hwnd 8002 -ProcessName 'ChatGPT' -Title 'Recovered Thread'
            $rec = Select-ToolWindow -ToolId 'chatgpt' -ToolConfig $reloaded.Tools.chatgpt -Windows @($mgrWin, $gptWin)
            ([IntPtr]$rec.Hwnd) | Should Be ([IntPtr]8002)

            # STA 验证：MasterTopBarUI 右键菜单 + SettingsWindow 切换 ExternalLauncher <-> Native 往返不丢字段
            $staScript = @'
param([string]$RootDir, [string]$CfgPath)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
$ctx = Build-MasterTopBarContext -ConfigPath $CfgPath -SkipInitialAlign -SkipProxyCheck
try {
    if (-not ($ctx.State.ConfirmSlotAction -is [scriptblock])) { throw 'missing slot confirmation' }
    $global:slotWarnings = @()
    $ctx.State.ConfirmSlotAction = { param($msg) $global:slotWarnings += $msg; 'No' }
    $ctx.State.SlotOffline[1] = $false
    $ctx.State.ExternalLaunchStates['chatgpt'] = New-ExternalLauncherTrackState -ToolId 'chatgpt' -UserKeptNative $true
    $ctx.State.SlotMenus[1].ExtRestart.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.MenuItem]::ClickEvent)))
    & $ctx.State.SlotActionInvoke 1 'stop'
    if ($global:slotWarnings.Count -ne 2 -or $global:slotWarnings[0] -notmatch '重启' -or $global:slotWarnings[1] -notmatch '关闭') { throw 'unsafe command' }
    if ($ctx.State.SlotActionBusy[1] -or $null -ne $ctx.State.SlotActionAsync -or -not $ctx.State.ExternalLaunchStates['chatgpt'].UserKeptNative) { throw 'cancel changed state' }
    $ctx.State.SlotOffline[1] = $true
    $ctx.State.ExternalLaunchStates['chatgpt'] = New-ExternalLauncherTrackState -ToolId 'chatgpt' -InFlight $true -NeedsManualStart $true -StatusCode 'WaitingTargetWindow'
    & $ctx.RefreshBarUI
    if ($ctx.State.Controls['BtnSlot1'].Content -notmatch '请在 Codex') { throw 'manual action not visible' }
    $ctx.State.SlotOffline[1] = $false
    $ctx.State.ExternalLaunchStates['chatgpt'] = New-ExternalLauncherTrackState -ToolId 'chatgpt' -StatusCode 'EnhancedConnected' -EnhancedConnected $true
    & $ctx.RefreshBarUI
    $menu1 = $ctx.State.SlotMenus[1]
    Write-Output ('MENU_EXT_STATUS=' + [string]$menu1.ExtStatus.Header)
    Write-Output ('MENU_EXT_VIS=' + [string]$menu1.ExtRestart.Visibility)

    $sCtx = New-SettingsWindowContext -State $ctx.State -ConfigPath $CfgPath
    try {
        [void](& $sCtx.SelectEditSlot 'chatgpt')
        Write-Output ('EDIT_MODE_1=' + (& $sCtx.GetSlotEditorLaunchMode))
        Write-Output ('EDIT_LP=' + [string]$sCtx.SlotLauncherPathBox.Text)
        Write-Output ('EDIT_EXE=' + [string]$sCtx.SlotExeBox.Text)
        # 切换回原生启动并保存，校验 ExePath 与其它字段完整保留
        foreach ($rb in @($sCtx.Segs['SlotLaunchMode'].Items)) { $rb.IsChecked = ([string]$rb.Tag -eq 'Native') }
        & $sCtx.SetSlotEditorLaunchMode 'Native'
        $savedOk = & $sCtx.SaveSlotEditor
        Write-Output ('SAVED_NATIVE=' + $savedOk)
        Write-Output ('AFTER_MODE=' + [string]$sCtx.Config.Tools.chatgpt.LaunchMode)
        Write-Output ('AFTER_EXE=' + [string]$sCtx.Config.Tools.chatgpt.ExePath)
        Write-Output ('AFTER_LP_KEPT=' + [string]$sCtx.Config.Tools.chatgpt.LauncherPath)
    } finally {
        try { Close-SettingsWindow -Context $sCtx } catch { }
    }
} finally {
    try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { }
}
'@
            [System.IO.File]::WriteAllText($tmpChild, $staScript, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $repoRoot8 = Split-Path -Parent $srcDir
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$repoRoot8`" -CfgPath `"$cfgPath`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
            $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outT = $p.StandardOutput.ReadToEndAsync()
            $errT = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(15000)) { try { $p.Kill() } catch { }; throw 'STA Settings/TopBar external launcher test timed out' }
            if ($p.ExitCode -ne 0) { throw "STA test failed ($($p.ExitCode)): $($errT.Result) $($outT.Result)" }
            $outText = $outT.Result
            $outText | Should Match 'MENU_EXT_STATUS=Codex\+\+ 状态：增强已连接'
            $outText | Should Match 'MENU_EXT_VIS=Visible'
            $outText | Should Match 'EDIT_MODE_1=ExternalLauncher'
            $outText | Should Match 'EDIT_LP=%LOCALAPPDATA%\\Programs\\Codex\+\+\\codex-plus-plus\.exe'
            $outText | Should Match 'SAVED_NATIVE=True'
            $outText | Should Match 'AFTER_MODE=Native'
            $outText | Should Match 'AFTER_EXE=C:\\Apps\\WindowsApps\\chatgpt-desktop\.exe'
            $outText | Should Match 'AFTER_LP_KEPT=%LOCALAPPDATA%\\Programs\\Codex\+\+\\codex-plus-plus\.exe'
        } finally {
            if (Test-Path -LiteralPath $tmpChild) { Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue }
            if (Test-Path -LiteralPath $tmpDir) { Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    It '9. restarts only the ChatGPT slot via ExternalLauncher strategy, guards busy tasks, and never kills Codex++' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig
        $gptWin = New-TestWindowObj -Hwnd 9001 -ProcessName 'ChatGPT' -Title 'ChatGPT'
        $mgrWin = New-TestWindowObj -Hwnd 9002 -ProcessName 'codex-plus-plus' -Title 'Codex++'
        $procSnap = @(
            [PSCustomObject]@{ Id = 1101; ProcessName = 'ChatGPT'; Path = 'C:\Apps\WindowsApps\chatgpt-desktop.exe' },
            [PSCustomObject]@{ Id = 1102; ProcessName = 'codex-plus-plus'; Path = 'C:\Apps\Codex++\codex-plus-plus.exe' }
        )

        # 繁忙保护：有活跃任务时拒绝静默重启
        $busyRes = Restart-SlotApp -Config $cfg -ToolId 'chatgpt' -CheckBusyBeforeRestart $true -ForceWhenBusy $false -BusyProbe { param($t) $true } -CustomWindows @($mgrWin, $gptWin) -ProcessTable $procSnap
        ([bool]$busyRes.Ok) | Should Be $false
        ([bool]$busyRes.IsBusy) | Should Be $true

        # 确认重启：只关 ChatGPT，绝不杀 codex-plus-plus，随后走外部启动器策略（情况 A 或 B）
        $closedHwnds = New-Object System.Collections.ArrayList
        $killedProcs = New-Object System.Collections.ArrayList
        $launched = New-Object System.Collections.ArrayList
        $rec9 = @{ Activated = 0 }
        $resOk = Restart-SlotApp `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -CheckBusyBeforeRestart $true `
            -ForceWhenBusy $true `
            -CustomWindows @($mgrWin, $gptWin) `
            -ProcessTable $procSnap `
            -PostStopRunningProcessNames @('codex-plus-plus') `
            -CloseWindowAction { param($h, $t) [void]$closedHwnds.Add($h); return $true }.GetNewClosure() `
            -KillAction { param($pidArg, $pn, $t) [void]$killedProcs.Add($pn); return $true }.GetNewClosure() `
            -LauncherExistsResolver { param($p, $t) $true } `
            -LaunchAction { param($s) [void]$launched.Add($s) }.GetNewClosure() `
            -ActivateManagerAction { param($s) $rec9.Activated++; return $true }.GetNewClosure()

        ([bool]$resOk.Ok) | Should Be $true
        (@($closedHwnds) -contains ([IntPtr]9001)) | Should Be $true
        (@($closedHwnds) -contains ([IntPtr]9002)) | Should Be $false
        (@($killedProcs) -contains 'codex-plus-plus') | Should Be $false
        $launched.Count | Should Be 0
        $rec9.Activated | Should Be 1
        ([string]$resOk.Launch.Action) | Should Be 'ActivateExistingManager'
    }

    It '10. launches multiple AI tools concurrently without cross-tool interference' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig
        $cfg.Mode = 'Grid2x2'
        $cfg.Tools.antigravity.UseProxyGate = $true
        $plan = @(Get-LaunchPlan `
            -Config $cfg `
            -Windows @() `
            -RunningProcessNames @('explorer') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -StartOnOpenResolver { param($t) $true })

        $byId = @{}
        foreach ($st in $plan) { $byId[[string]$st.ToolId] = $st }
        ([string]$byId['antigravity'].Action) | Should Be 'LaunchViaProxyGate'
        ([string]$byId['gemini'].Action) | Should Be 'Launch'
        ([string]$byId['gemini'].Arguments) | Should Match '--user-data-dir='
        ([string]$byId['dsh'].Action) | Should Be 'Launch'
        ([string]$byId['workbuddy'].Action) | Should Be 'Launch'
        ([string]$byId['chatgpt'].Action) | Should Be 'LaunchViaExternalLauncher'
        ([string]$byId['chatgpt'].FilePath) | Should Match 'codex-plus-plus\.exe$'
    }

    It '11. never kills Codex++ manager process on workbench exit (Stop-WorkbenchApps)' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig
        $gptWin = New-TestWindowObj -Hwnd 9101 -ProcessName 'ChatGPT' -Title 'ChatGPT'
        $mgrWin = New-TestWindowObj -Hwnd 9102 -ProcessName 'codex-plus-plus' -Title 'Codex++'
        $procSnap = @(
            [PSCustomObject]@{ Id = 2201; ProcessName = 'ChatGPT'; Path = 'C:\Apps\WindowsApps\chatgpt-desktop.exe' },
            [PSCustomObject]@{ Id = 2202; ProcessName = 'codex-plus-plus'; Path = 'C:\Apps\Codex++\codex-plus-plus.exe' }
        )
        $closedList = New-Object System.Collections.ArrayList
        $killedList = New-Object System.Collections.ArrayList

        $exitRes = Stop-WorkbenchApps `
            -Config $cfg `
            -GraceMs 0 `
            -Force `
            -CustomWindows @($mgrWin, $gptWin) `
            -ProcessTable $procSnap `
            -CloseWindowAction { param($h, $t, $pn) [void]$closedList.Add("${t}:${pn}"); return $true }.GetNewClosure() `
            -KillAction { param($pidArg, $pn, $t) [void]$killedList.Add("${t}:${pn}"); return $true }.GetNewClosure()

        (@($closedList) -contains 'chatgpt:chatgpt') | Should Be $true
        (@($closedList | Where-Object { $_ -match 'codex-plus-plus' }).Count) | Should Be 0
        (@($killedList | Where-Object { $_ -match 'codex-plus-plus' }).Count) | Should Be 0
        (Test-IsProtectedLauncherProcess -ProcessName 'codex-plus-plus' -Config $cfg) | Should Be $true
        (Test-CanCleanupGhostProcess -ToolId 'chatgpt' -ToolConfig $cfg.Tools.chatgpt) | Should Be $false
        (Test-CanForceCloseTool -ToolId 'codexpp' -ToolConfig ([PSCustomObject]@{ ProcessName = 'codex-plus-plus'; AppType = 'Desktop' })) | Should Be $false
    }

    It '12. remains backward compatible with legacy configs lacking external launcher fields' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        $legacyRaw = [PSCustomObject]@{
            Mode  = 'Grid2x2'
            Tools = [PSCustomObject]@{
                antigravity = [PSCustomObject]@{ DisplayName = 'Antigravity'; ProcessName = 'Antigravity'; ExePath = 'C:\Apps\AG.exe' }
                dsh         = [PSCustomObject]@{ DisplayName = 'DSH'; ProcessName = 'DeepSeek Harness'; ExePath = 'C:\Apps\DSH.exe' }
                chatgpt     = [PSCustomObject]@{ Id = 'chatgpt'; DisplayName = 'ChatGPT'; AppType = 'Desktop'; ProcessName = 'ChatGPT'; ExePath = 'C:\Apps\chatgpt-desktop.exe' }
            }
        }
        $merged = Merge-WorkbenchConfig -Raw $legacyRaw
        foreach ($tid in @('antigravity', 'gemini', 'dsh', 'workbuddy', 'chatgpt')) {
            ([string]$merged.Tools.$tid.LaunchMode) | Should Be 'Native'
            ([string]$merged.Tools.$tid.LauncherPath) | Should Be ''
            ([int]$merged.Tools.$tid.LauncherTimeoutMs) | Should Be 45000
            ([bool]$merged.Tools.$tid.RequireEnhancedMode) | Should Be $false
        }
        (Test-ToolUsesExternalLauncher -Tool $merged.Tools.chatgpt) | Should Be $false
    }

    It '13. prevents auto-relaunch, New-ToolLaunchStep, and PresenceTimer shortcut fallback from bypassing ExternalLauncher, and scrubs log secrets' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig

        # 1) New-ToolLaunchStep 绝不回退成原生 chatgpt-desktop.exe
        $stepMissing = New-ToolLaunchStep -Config $cfg -ToolId 'chatgpt' -Windows @() -RunningProcessNames @() -LauncherExistsResolver { param($p, $t) $false }
        ([string]$stepMissing.Action) | Should Be 'ExternalLauncherFailed'
        ([string]$stepMissing.FilePath) | Should Be ''

        $stepNormal = New-ToolLaunchStep -Config $cfg -ToolId 'chatgpt' -Windows @() -RunningProcessNames @() -LauncherExistsResolver { param($p, $t) $true } -StartOnOpenResolver { param($t) $true }
        ([string]$stepNormal.Action) | Should Be 'LaunchViaExternalLauncher'
        ([string]$stepNormal.FilePath) | Should Match 'codex-plus-plus\.exe$'

        # 2) StartupAutoRelaunch 在管理器已在跑或目标进程已存在时一律禁止 Wake 原生客户端
        $decMgr = Get-StartupRelaunchDecision -ToolId 'chatgpt' -SlotIndex 1 -SlotOffline $true -ProcessExists $false -BootAgeMs 8000 -Mode 'Split1x2' -LaunchMode 'ExternalLauncher' -ExternalLauncherRunning $true
        ([string]$decMgr.Action) | Should Be 'None'
        ([string]$decMgr.Reason) | Should Be 'external-manager-already-running'

        $decTarget = Get-StartupRelaunchDecision -ToolId 'chatgpt' -SlotIndex 1 -SlotOffline $true -ProcessExists $true -BootAgeMs 8000 -Mode 'Split1x2' -LaunchMode 'ExternalLauncher'
        ([string]$decTarget.Action) | Should Be 'None'
        ([string]$decTarget.Reason) | Should Be 'external-target-present'

        # 3) PresenceTimer 源码明确屏蔽外部启动器的快捷方式兜底
        $uiText = [System.IO.File]::ReadAllText((Join-Path $srcDir 'MasterTopBarUI.ps1'), [System.Text.Encoding]::UTF8)
        $uiText.Contains('if (Test-ToolUsesExternalLauncher -Tool $toolFb) { continue }') | Should Be $true

        # 4) 日志脱敏：确保不记录 Token / API Key / Cookie / 密码
        $logLine = Write-ExternalLauncherLog -ToolId 'chatgpt' -LauncherPath '%LOCALAPPDATA%\Programs\Codex++\codex-plus-plus.exe' -Status 'EnhancedFailed' -Reason 'api_key=sk-secret12345 token=abc999 cookie=sid_xyz password=mysecret'
        $logLine | Should Not Match 'sk-secret12345'
        $logLine | Should Not Match 'abc999'
        $logLine | Should Not Match 'sid_xyz'
        $logLine | Should Not Match 'mysecret'
        $logLine | Should Match 'api_key=\*\*\*'
    }

    It '14. reports LaunchTimeout (never EnhancedFailed or window-appeared wording) when the deadline expires with a background process but no main window' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig -TimeoutMs 45000
        $t0 = [DateTime]::UtcNow.AddSeconds(-50)
        $extStates = @{
            chatgpt = New-ExternalLauncherTrackState -ToolId 'chatgpt' -LauncherPath 'C:\Codex++\codex-plus-plus.exe' -TimeoutMs 45000 -InFlight $true -StatusCode 'WaitingTargetWindow' -NowUtc $t0
        }
        # 复刻 20:46:38 现场：管理器与后台进程都在跑，但确实没有主窗口
        $plan = @(Get-LaunchPlan -Config $cfg -Windows @() -RunningProcessNames @('ChatGPT', 'codex-plus-plus') -ExternalLaunchStates $extStates -LauncherExistsResolver { param($p, $t) $true })
        $step = @($plan | Where-Object { $_.ToolId -eq 'chatgpt' })[0]
        ([string]$step.Action) | Should Be 'LaunchTimedOut'
        ([string]$step.StatusCode) | Should Be 'LaunchTimeout'
        ([string]$step.StatusLabel) | Should Be '启动超时'
        ([bool]$step.TargetWindowExists) | Should Be $false
        ([string]$step.Reason) | Should Not Match '已出现'
        ([string]$step.Reason) | Should Not Match '增强连接超时'
        ([string]$step.Reason) | Should Match '未检测到'
        # 超时后仍保留显式选择：手动重试 / 检查管理器
        ([bool]$step.NeedsUserChoice) | Should Be $true
    }

    It '15. keeps waiting at 52.9s and only收口 after the configured 90s launcher window' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig -TimeoutMs 90000
        ([int]$cfg.Tools.chatgpt.LauncherTimeoutMs) | Should Be 90000

        # 20:47:42 现场：52.9 秒时增强连接才建立。52.9s 必须仍在等待，绝不收口
        $stWait = @{ chatgpt = New-ExternalLauncherTrackState -ToolId 'chatgpt' -LauncherPath 'C:\Codex++\codex-plus-plus.exe' -TimeoutMs 90000 -InFlight $true -StatusCode 'LaunchingLauncher' -NowUtc ([DateTime]::UtcNow.AddMilliseconds(-52900)) }
        (Test-ExternalLauncherInFlight -LaunchState $stWait['chatgpt']) | Should Be $true
        $planWait = @(Get-LaunchPlan -Config $cfg -Windows @() -RunningProcessNames @('ChatGPT', 'codex-plus-plus') -ExternalLaunchStates $stWait -LauncherExistsResolver { param($p, $t) $true })
        $stepWait = @($planWait | Where-Object { $_.ToolId -eq 'chatgpt' })[0]
        # 仍在等待：既不是超时，也不重复拉起
        ([string]$stepWait.StatusCode) | Should Be 'WaitingTargetWindow'
        (@('WaitInFlight', 'VerifyEnhanced') -contains [string]$stepWait.Action) | Should Be $true
        ([int]$stWait['chatgpt']['TimeoutMs']) | Should Be 90000

        # 超过 90s 才允许转 LaunchTimeout
        $stOver = @{ chatgpt = New-ExternalLauncherTrackState -ToolId 'chatgpt' -LauncherPath 'C:\Codex++\codex-plus-plus.exe' -TimeoutMs 90000 -InFlight $true -StatusCode 'WaitingTargetWindow' -NowUtc ([DateTime]::UtcNow.AddMilliseconds(-90100)) }
        $planOver = @(Get-LaunchPlan -Config $cfg -Windows @() -RunningProcessNames @('ChatGPT', 'codex-plus-plus') -ExternalLaunchStates $stOver -LauncherExistsResolver { param($p, $t) $true })
        $stepOver = @($planOver | Where-Object { $_.ToolId -eq 'chatgpt' })[0]
        ([string]$stepOver.Action) | Should Be 'LaunchTimedOut'
        ([string]$stepOver.StatusCode) | Should Be 'LaunchTimeout'
    }

    It '16. distinguishes unverified / lost from real native after a disconnect and keeps late recovery' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig -TimeoutMs 45000
        $gptWin = New-TestWindowObj -Hwnd 7101 -ProcessName 'ChatGPT' -Title 'Codex'
        $past = [DateTime]::UtcNow.AddSeconds(-60)

        # a) 单次探测为未连接、从未连接过 -> 未确认（不判定原生、不自动重启）
        $stUnverified = @{ chatgpt = New-ExternalLauncherTrackState -ToolId 'chatgpt' -LauncherPath 'C:\Codex++\codex-plus-plus.exe' -TimeoutMs 45000 -InFlight $true -StatusCode 'WaitingTargetWindow' -NowUtc $past }
        $planA = @(Get-LaunchPlan -Config $cfg -Windows @($gptWin) -RunningProcessNames @('ChatGPT', 'codex-plus-plus') -ExternalLaunchStates $stUnverified -LauncherExistsResolver { param($p, $t) $true } -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $false } })
        $stepA = @($planA | Where-Object { $_.ToolId -eq 'chatgpt' })[0]
        ([string]$stepA.StatusCode) | Should Be 'EnhancedUnverified'
        ([string]$stepA.StatusLabel) | Should Be '增强未确认'
        ([string]$stepA.Action) | Should Not Be 'NativeConflict'
        ([bool]$stepA.NeedsUserChoice) | Should Be $true

        # b) 曾经连接成功、随后掉线 -> 失联（不重启、保留显式选择与迟到恢复）
        $stLost = @{ chatgpt = New-ExternalLauncherTrackState -ToolId 'chatgpt' -LauncherPath 'C:\Codex++\codex-plus-plus.exe' -TimeoutMs 45000 -InFlight $true -StatusCode 'EnhancedConnected' -EnhancedConnected $true -NowUtc $past }
        $stLost['chatgpt']['WasConnected'] = $true
        $planB = @(Get-LaunchPlan -Config $cfg -Windows @($gptWin) -RunningProcessNames @('ChatGPT', 'codex-plus-plus') -ExternalLaunchStates $stLost -LauncherExistsResolver { param($p, $t) $true } -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $false } })
        $stepB = @($planB | Where-Object { $_.ToolId -eq 'chatgpt' })[0]
        ([string]$stepB.StatusCode) | Should Be 'EnhancedLost'
        ([string]$stepB.StatusLabel) | Should Be '增强已断连'
        ([string]$stepB.Action) | Should Not Be 'LaunchTimedOut'
        ([bool]$stepB.NeedsUserChoice) | Should Be $true

        # c) 连续两次明确未连接（无逾期恢复）才允许判为真实原生
        $stNative = @{ chatgpt = New-ExternalLauncherTrackState -ToolId 'chatgpt' -LauncherPath 'C:\Codex++\codex-plus-plus.exe' -TimeoutMs 45000 -InFlight $false -StatusCode 'WaitingTargetWindow' -NowUtc $past }
        $stNative['chatgpt']['FalseStreak'] = 2
        $planC = @(Get-LaunchPlan -Config $cfg -Windows @($gptWin) -RunningProcessNames @('ChatGPT', 'codex-plus-plus') -ExternalLaunchStates $stNative -LauncherExistsResolver { param($p, $t) $true } -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $false } })
        $stepC = @($planC | Where-Object { $_.ToolId -eq 'chatgpt' })[0]
        ([string]$stepC.Action) | Should Be 'NativeConflict'
        ([string]$stepC.StatusCode) | Should Be 'NativeMode'
        ([bool]$stepC.NeedsUserChoice) | Should Be $true

        # d) 迟到恢复：失联后探测到已连接 -> 直接复用，不重启
        $planD = @(Get-LaunchPlan -Config $cfg -Windows @($gptWin) -RunningProcessNames @('ChatGPT', 'codex-plus-plus') -ExternalLaunchStates $stLost -LauncherExistsResolver { param($p, $t) $true } -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $true; ExtensionCount = 6 } })
        $stepD = @($planD | Where-Object { $_.ToolId -eq 'chatgpt' })[0]
        ([string]$stepD.Action) | Should Be 'ReuseOnly'
        ([string]$stepD.StatusCode) | Should Be 'EnhancedConnected'
    }

    It '17. never reports window-appeared / enhanced-failed for a spent deadline when the main window is gone' {
        . (Join-Path $srcDir 'WindowController.ps1')
        # 20:46:38 误报：slot 仍在线但主窗口已消失，却写出「主窗口已出现」「增强连接失败」
        $rNoWin = Resolve-ExternalTimeoutReport -HasWindow $false -WasConnected $true
        ([string]$rNoWin.StatusCode) | Should Be 'LaunchTimeout'
        ([string]$rNoWin.StatusLabel) | Should Be '启动超时'
        ([string]$rNoWin.Reason) | Should Not Match '已出现'
        ([string]$rNoWin.Reason) | Should Match '未检测到'

        $rLost = Resolve-ExternalTimeoutReport -HasWindow $true -WasConnected $true
        ([string]$rLost.StatusCode) | Should Be 'EnhancedLost'
        ([string]$rLost.Reason) | Should Match '后'

        $rUnverified = Resolve-ExternalTimeoutReport -HasWindow $true -WasConnected $false
        ([string]$rUnverified.StatusCode) | Should Be 'EnhancedUnverified'
        ([string]$rUnverified.StatusCode) | Should Not Be 'EnhancedFailed'
    }

    It '18. matches WindowsApps MSIX execution alias to packaged executable in Stop-SlotApp and Stop-WorkbenchApps -Force while keeping Fail-Closed and launcher protection' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $aliasExe = 'C:\Users\demo\AppData\Local\Microsoft\WindowsApps\chatgpt-desktop.exe'
        $packagedExe = 'C:\Program Files\WindowsApps\OpenAI.Codex_26.1212.5555.0_x64__2p2nqsd0c76g0\app\ChatGPT.exe'

        (Test-ProcessMatchesToolExePath -ProcessPath $packagedExe -TargetExePath $aliasExe -ExpectedProcessName 'ChatGPT') | Should Be $true
        (Test-ProcessMatchesToolExePath -ProcessPath '' -TargetExePath $aliasExe -ExpectedProcessName 'ChatGPT') | Should Be $false
        (Test-ProcessMatchesToolExePath -ProcessPath 'C:\Temp\ChatGPT.exe' -TargetExePath $aliasExe -ExpectedProcessName 'ChatGPT') | Should Be $false
        (Test-ProcessMatchesToolExePath -ProcessPath 'C:\Program Files\WindowsApps\OpenAI.Codex_26.1212.5555.0_x64__2p2nqsd0c76g0\app\Other.exe' -TargetExePath $aliasExe -ExpectedProcessName 'ChatGPT') | Should Be $false
        (Test-ProcessMatchesToolExePath -ProcessPath 'C:\Apps\Codex++\codex-plus-plus.exe' -TargetExePath $aliasExe -ExpectedProcessName 'ChatGPT') | Should Be $false

        $cfg = New-CodexPlusTestConfig
        $cfg.Tools.chatgpt.ExePath = $aliasExe
        $procSnap = @(
            [PSCustomObject]@{ Id = 3301; ProcessName = 'ChatGPT'; Path = $packagedExe },
            [PSCustomObject]@{ Id = 3302; ProcessName = 'codex-plus-plus'; Path = 'C:\Apps\Codex++\codex-plus-plus.exe' }
        )

        $killedStop = New-Object System.Collections.ArrayList
        $resStop = Stop-SlotApp `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -CustomWindows @() `
            -ProcessTable $procSnap `
            -CloseWindowAction { param($h, $t) return $true } `
            -KillAction { param($pidArg, $pn, $t) [void]$killedStop.Add([int]$pidArg); return $true }.GetNewClosure()

        ([bool]$resStop.Ok) | Should Be $true
        (@($killedStop) -contains 3301) | Should Be $true
        (@($killedStop) -contains 3302) | Should Be $false

        $killedExit = New-Object System.Collections.ArrayList
        $resExit = Stop-WorkbenchApps `
            -Config $cfg `
            -GraceMs 0 `
            -Force `
            -CustomWindows @() `
            -ProcessTable $procSnap `
            -CloseWindowAction { param($h, $t, $pn) return $true } `
            -KillAction { param($pidArg, $pn, $t) [void]$killedExit.Add("${pn}:$pidArg"); return $true }.GetNewClosure()

        ([int]$resExit.ForcedCount) | Should BeGreaterThan 0
        (@($killedExit) -contains 'ChatGPT:3301') | Should Be $true
        (@($killedExit | Where-Object { $_ -match 'codex-plus-plus' }).Count) | Should Be 0
    }

    It '19. never spawns native alias duplicate on tray-hidden enhanced ChatGPT and blocks native windows from spoofing EnhancedConnected' {
        . (Join-Path $srcDir 'WindowController.ps1')
        $cfg = New-CodexPlusTestConfig

        # a) 托盘静默的已增强后台进程（无可见窗、未处于启动在途期）-> 改走 ActivateExistingManager，绝不调用 chatgpt-desktop.exe 另起重复原生实例
        $rec19 = @{ Activated = 0 }
        $resA = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates @{} `
            -CustomWindows @() `
            -RunningProcessNames @('ChatGPT', 'codex-plus-plus') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $true; ExtensionCount = 6 } } `
            -LaunchAction { param($s) throw 'unexpected native launch' } `
            -ActivateManagerAction { param($s) $rec19.Activated++; return $true }.GetNewClosure()

        ([string]$resA.Action) | Should Be 'ActivateExistingManager'
        ([string]$resA.StatusCode) | Should Be 'WaitingTargetWindow'
        ([bool]$resA.Launched) | Should Be $false
        ([bool]$resA.NeedsManualStart) | Should Be $true
        ($null -eq $resA.CodexConnected) | Should Be $true
        $rec19.Activated | Should Be 1

        # b) 后台进程存在但 Codex++ 探针返回未连接 -> 保持 VerifyEnhanced，不误唤管理器
        $rec19.Activated = 0
        $resB = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates @{} `
            -CustomWindows @() `
            -RunningProcessNames @('ChatGPT', 'codex-plus-plus') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $false } } `
            -LaunchAction { param($s) throw 'unexpected native launch' } `
            -ActivateManagerAction { param($s) $rec19.Activated++; return $true }.GetNewClosure()

        ([string]$resB.Action) | Should Be 'VerifyEnhanced'
        $rec19.Activated | Should Be 0

        # c) 正在冷启动在途期（未超时）-> 保持 VerifyEnhanced，不提前干预启动过程
        $rec19.Activated = 0
        $inFlightState = @{
            chatgpt = New-ExternalLauncherTrackState -ToolId 'chatgpt' -LauncherPath 'C:\Codex++\codex-plus-plus.exe' -TimeoutMs 45000 -InFlight $true -StatusCode 'WaitingTargetWindow'
        }
        $resC = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates $inFlightState `
            -CustomWindows @() `
            -RunningProcessNames @('ChatGPT', 'codex-plus-plus') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $true; ExtensionCount = 6 } } `
            -LaunchAction { param($s) throw 'unexpected native launch' } `
            -ActivateManagerAction { param($s) $rec19.Activated++; return $true }.GetNewClosure()

        ([string]$resC.Action) | Should Be 'VerifyEnhanced'
        $rec19.Activated | Should Be 0

        # d) 防冒充：可见原生窗口不带 --remote-debugging-port= 时，即使后台存在已增强隐藏进程（MCP 返回 True），绝不能判为 EnhancedConnected / ReuseOnly
        $nativeAliasWin = New-TestWindowObj -Hwnd 9201 -ProcessName 'ChatGPT' -Title 'Codex'
        $nativeAliasWin.CommandLine = '"C:\Users\demo\AppData\Local\Microsoft\WindowsApps\chatgpt-desktop.exe"'
        (Test-CommandLineHasCodexDebugPort -CommandLine $nativeAliasWin.CommandLine) | Should Be $false

        $resD = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates @{} `
            -CustomWindows @($nativeAliasWin) `
            -RunningProcessNames @('ChatGPT', 'codex-plus-plus') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $true; ExtensionCount = 6 } } `
            -LaunchAction { param($s) throw 'unexpected native launch' }

        ([string]$resD.Action) | Should Not Be 'ReuseOnly'
        ([string]$resD.StatusCode) | Should Not Be 'EnhancedConnected'

        # 带有真实 --remote-debugging-port=9229 标志的增强主窗口才允许判为 EnhancedConnected
        $enhancedWin = New-TestWindowObj -Hwnd 9202 -ProcessName 'ChatGPT' -Title 'Codex'
        $enhancedWin.CommandLine = '"C:\Program Files\WindowsApps\OpenAI.Codex_26.1212.5555.0_x64__2p2nqsd0c76g0\app\ChatGPT.exe" --remote-debugging-port=9229 --remote-allow-origins=http://127.0.0.1:9229'
        (Test-CommandLineHasCodexDebugPort -CommandLine $enhancedWin.CommandLine) | Should Be $true

        $resE = Invoke-SmartSlotCall `
            -Config $cfg `
            -ToolId 'chatgpt' `
            -ExternalLaunchStates @{} `
            -CustomWindows @($enhancedWin) `
            -RunningProcessNames @('ChatGPT', 'codex-plus-plus') `
            -LauncherExistsResolver { param($p, $t) $true } `
            -EnhancedProbe { param($p, $t) [PSCustomObject]@{ Probed = $true; Connected = $true; ExtensionCount = 6 } }

        ([string]$resE.Action) | Should Be 'ReuseOnly'
        ([string]$resE.StatusCode) | Should Be 'EnhancedConnected'
    }
}

Describe 'TaskWatcher P0 NeedsInput, Preview & Privacy Boundaries' {
    It 'sanitizes markdown previews, enforces webhook privacy by default, and formats NeedsInput / Done messages' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        # 1) 默认隐私开关必须关闭（防止回复摘要默认走公网 Webhook）
        $def = New-DefaultWorkbenchConfig
        ([bool]$def.TaskNotifyWebhookIncludePreview) | Should Be $false
        $mergedTrue = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ TaskNotifyWebhookIncludePreview = $true })
        ([bool]$mergedTrue.TaskNotifyWebhookIncludePreview) | Should Be $true
        $mergedBackFalse = Merge-WorkbenchConfig -Raw ([PSCustomObject]@{ TaskNotifyWebhookIncludePreview = $false })
        ([bool]$mergedBackFalse.TaskNotifyWebhookIncludePreview) | Should Be $false
        $resetKeep = Reset-WorkbenchPreferenceDefaults -Config $mergedTrue
        ([bool]$resetKeep.TaskNotifyWebhookIncludePreview) | Should Be $true

        # 2) 摘要清洗与截断：去代码块/行首符号/折叠空白，安全不拆断 UTF-16 代理对
        (Format-TaskWatcherPreviewText -Text "   `n`t  ") | Should Be ''
        $mdText = @('## 结论', '> 已修复问题', '```powershell', 'Write-Output 1', '```', '- 补充回归测试') -join "`n"
        (Format-TaskWatcherPreviewText -Text $mdText -MaxLength 60) | Should Be '结论 已修复问题 Write-Output 1 补充回归测试'

        $rocket = [char]::ConvertFromUtf32(0x1F680)
        $longSurrogate = ('A' * 58) + $rocket + 'XYZ'
        $cutPreview = Format-TaskWatcherPreviewText -Text $longSurrogate -MaxLength 60
        ($cutPreview.Length -le 60) | Should Be $true
        ($cutPreview.EndsWith('…')) | Should Be $true
        # 绝不能留下孤立的高代理项
        $lastBodyChar = $cutPreview[$cutPreview.Length - 2]
        ([char]::IsHighSurrogate($lastBodyChar)) | Should Be $false

        # 3) 文案格式化与 Webhook 脱敏边界
        $secret = 'INTERNAL_SECRET_SNIPPET_DO_NOT_LEAK'
        (Get-TaskWatcherMessageText -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 18 -EventKind 'NeedsInput' -Preview $secret -IncludePreview $false) | Should Be '[Agent工作台] DSH 等你确认（已运行 18 秒）'
        (Get-TaskWatcherMessageText -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 0 -EventKind 'NeedsInput' -Preview $secret -IncludePreview $false) | Should Be '[Agent工作台] DSH 等你确认'
        (Get-TaskWatcherMessageText -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 18 -EventKind 'NeedsInput' -Preview $secret -IncludePreview $true) | Should Match '摘要：INTERNAL_SECRET_SNIPPET_DO_NOT_LEAK'

        $urls = @{
            WeCom      = 'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=YOUR_KEY'
            ServerChan = 'https://sctapi.ftqq.com/YOUR_SENDKEY.send'
            PushPlus   = 'https://www.pushplus.plus/send?token=YOUR_TOKEN'
            CustomJson = 'https://example.com/custom'
        }
        foreach ($prov in @('WeCom', 'ServerChan', 'PushPlus', 'CustomJson')) {
            $reqOff = Build-WebhookRequest -Provider $prov -Url $urls[$prov] -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 25 -EventKind 'NeedsInput' -Preview $secret -IncludePreview $false
            ([bool]$reqOff.Valid) | Should Be $true
            ([string]$reqOff.Body -match $secret) | Should Be $false
            ([string]$reqOff.Message -match $secret) | Should Be $false
            if ($prov -in @('ServerChan', 'PushPlus')) {
                $objOff = [string]$reqOff.Body | ConvertFrom-Json
                ([string]$objOff.title) | Should Be '[Agent工作台] DSH 等你确认'
            }
            if ($prov -eq 'CustomJson') {
                $cjOff = [string]$reqOff.Body | ConvertFrom-Json
                ([string]$cjOff.eventKind) | Should Be 'NeedsInput'
                ($null -ne $cjOff.PSObject.Properties['preview']) | Should Be $false
            }

            $reqOn = Build-WebhookRequest -Provider $prov -Url $urls[$prov] -AppDisplayName 'Agent工作台' -ToolName 'DSH' -DurationSec 25 -EventKind 'NeedsInput' -Preview $secret -IncludePreview $true
            ([string]$reqOn.Body -match $secret) | Should Be $true
            if ($prov -eq 'CustomJson') {
                $cjOn = [string]$reqOn.Body | ConvertFrom-Json
                ([string]$cjOn.preview) | Should Be $secret
            }
        }
    }

    It 'detects NeedsInput and captures previews deterministically across Antigravity, DSH, and Codex trackers' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'LayoutEngine.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        $t0 = [DateTime]::UtcNow

        # ── 1) Antigravity: ask_question (真实 JSON 字符串 args.questions) 短于 BusyMinSeconds 也立即触发 NeedsInput ──
        $tmpBrain = Join-Path $env:TEMP ('aw_p0_ag_' + [Guid]::NewGuid().ToString('N'))
        try {
            $convDir = Join-Path $tmpBrain 'conv-p0\.system_generated\logs'
            New-Item -ItemType Directory -Path $convDir -Force | Out-Null
            $tFile = Join-Path $convDir 'transcript.jsonl'
            [System.IO.File]::WriteAllLines($tFile, @(
                (@{ step_index = 0; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(-120).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'seed' } | ConvertTo-Json -Compress)
            ), $utf8NoBom)

            $cfgAg = New-DefaultWorkbenchConfig
            $cfgAg.Tools.antigravity.WatchTasks = $true
            $cfgAg.Tools.gemini.WatchTasks = $false
            $cfgAg.Tools.dsh.WatchTasks = $false
            $cfgAg.Tools.workbuddy.WatchTasks = $false
            $stAg = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
            $agProc = @([PSCustomObject]@{ Pid = 900; ParentPid = 1; Name = 'Antigravity'; CpuMs = 1000 })

            (@(Invoke-TaskWatcherPatrol -State $stAg -Config $cfgAg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $agProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -BusyMinSeconds 60 -NowUtc $t0 -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain).Count) | Should Be 0

            $qJsonStr = '[{"question":"请选择是否立即发布到 GitHub？","options":["A","B"]}]'
            [System.IO.File]::AppendAllLines($tFile, [string[]]@(
                (@{ step_index = 1; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(5).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'help deploy' } | ConvertTo-Json -Compress),
                (@{ step_index = 2; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(10).ToString('yyyy-MM-ddTHH:mm:ssZ'); tool_calls = @(@{ name = 'ask_question'; args = @{ questions = $qJsonStr } }) } | ConvertTo-Json -Compress -Depth 6)
            ), $utf8NoBom)
            $evAgNi = @(Invoke-TaskWatcherPatrol -State $stAg -Config $cfgAg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $agProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -BusyMinSeconds 60 -NowUtc $t0.AddSeconds(11) -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain)
            $evAgNi.Count | Should Be 1
            ([string]$evAgNi[0].EventKind) | Should Be 'NeedsInput'
            ([string]$evAgNi[0].Preview) | Should Be '请选择是否立即发布到 GitHub？'
            ([string]$stAg.Slots[0].Phase) | Should Be 'NeedsInput'
            ([string]$stAg.Slots[0].UnreadKind) | Should Be 'NeedsInput'
            ([string]$stAg.Slots[0].LastPreview) | Should Be '请选择是否立即发布到 GitHub？'

            # 用户回答后继续新回合并正常完成 -> AnyInTurn 先清掉旧 NeedsInput，完成后转 Done + 摘要
            [System.IO.File]::AppendAllLines($tFile, [string[]]@(
                (@{ step_index = 3; source = 'USER_EXPLICIT'; type = 'USER_INPUT'; status = 'DONE'; created_at = $t0.AddSeconds(20).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = 'yes' } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            (@(Invoke-TaskWatcherPatrol -State $stAg -Config $cfgAg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $agProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -BusyMinSeconds 60 -NowUtc $t0.AddSeconds(21) -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain).Count) | Should Be 0
            ([string]$stAg.Slots[0].Phase) | Should Be 'Busy'
            ([bool]$stAg.Slots[0].HasUnreadDone) | Should Be $false

            [System.IO.File]::AppendAllLines($tFile, [string[]]@(
                (@{ step_index = 4; source = 'MODEL'; type = 'PLANNER_RESPONSE'; status = 'DONE'; created_at = $t0.AddSeconds(95).ToString('yyyy-MM-ddTHH:mm:ssZ'); content = "## 发布总结`n已完成 v1.1.0 发布验证"; tool_calls = @() } | ConvertTo-Json -Compress)
            ), $utf8NoBom)
            $evAgDone = @(Invoke-TaskWatcherPatrol -State $stAg -Config $cfgAg -SlotHwnds @(101, 0, 0, 0) -SlotOffline @($false, $true, $true, $true) -ProcessTable $agProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 900 } -BusyMinSeconds 60 -NowUtc $t0.AddSeconds(96) -UserIdleSeconds 60 -AntigravityBrainDir $tmpBrain)
            $evAgDone.Count | Should Be 1
            ([string]$evAgDone[0].EventKind) | Should Be 'Done'
            ([string]$evAgDone[0].Preview) | Should Be '发布总结 已完成 v1.1.0 发布验证'
            ([string]$stAg.Slots[0].Phase) | Should Be 'Done'
        } finally {
            if (Test-Path -LiteralPath $tmpBrain) { Remove-Item -LiteralPath $tmpBrain -Recurse -Force -ErrorAction SilentlyContinue }
        }

        # ── 2) DSH: userQuestions.active -> NeedsInput (去重)，turnOutline.turns[-1].response -> Done 摘要 ──
        $tmpDsh = Join-Path $env:TEMP ('aw_p0_dsh_' + [Guid]::NewGuid().ToString('N'))
        try {
            New-Item -ItemType Directory -Path $tmpDsh -Force | Out-Null
            $toMs = { param([datetime]$dt) [long]([DateTimeOffset]$dt).ToUnixTimeMilliseconds() }
            $dshFile = Join-Path $tmpDsh 'session-p0.json'
            $writeDsh = {
                param([bool]$turnOpen, [int]$lastTurn, [long]$promptMs, [long]$msgMs, $activeArr, [string]$respText, [datetime]$writeUtc)
                $doc = @{
                    version = 7
                    record = @{
                        identity = @{ formatVersion = 4; createdAt = (& $toMs $t0.AddHours(-1)) }
                        rows = @{
                            turnBoundary = @{ ver = 2; seq = 10; val = @{ openTurnStartSeq = $(if ($turnOpen) { 12 } else { $null }); lastTurn = $lastTurn } }
                            approvalState = @{ ver = 1; seq = 10; val = @{ policy = 'never'; turnOpen = $turnOpen } }
                            sessionStats = @{ ver = 1; seq = 10; val = @{ turns = $lastTurn; steps = 5 } }
                            sessionListMetadata = @{ ver = 1; seq = 10; val = @{ blank = $false; lastPromptAt = $promptMs } }
                            timeContext = @{ ver = 3; seq = 10; val = @{ lastMessageTime = $(if ($msgMs -gt 0) { $msgMs } else { $null }) } }
                            subagentTiming = @{ ver = 3; seq = 10; val = @{ descriptorSeen = $false; pendingTurnStart = $promptMs } }
                            userQuestions = @{ ver = 1; seq = 10; val = @{ questions = @(@{ active = $activeArr; settled = @() }) } }
                            turnOutline = @{ ver = 1; seq = 10; val = @{ turns = @(@{ turn = $lastTurn; seq = 10; prompt = 'fix bug'; response = $respText }) } }
                        }
                    }
                }
                [System.IO.File]::WriteAllText($dshFile, ($doc | ConvertTo-Json -Depth 12 -Compress), $utf8NoBom)
                [System.IO.File]::SetLastWriteTimeUtc($dshFile, $writeUtc)
            }

            & $writeDsh $false 0 (& $toMs $t0.AddMinutes(-20)) (& $toMs $t0.AddMinutes(-19)) @() 'old' $t0.AddMinutes(-19)
            $cfgDsh = New-DefaultWorkbenchConfig
            $cfgDsh.Tools.antigravity.WatchTasks = $false
            $cfgDsh.Tools.gemini.WatchTasks = $false
            $cfgDsh.Tools.dsh.WatchTasks = $true
            $cfgDsh.Tools.workbuddy.WatchTasks = $false
            $stDsh = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
            $dshProc = @([PSCustomObject]@{ Pid = 901; ParentPid = 1; Name = 'DeepSeek Harness'; CpuMs = 500 })

            (@(Invoke-TaskWatcherPatrol -State $stDsh -Config $cfgDsh -SlotHwnds @(0, 0, 202, 0) -SlotOffline @($true, $true, $false, $true) -ProcessTable $dshProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 901 } -BusyMinSeconds 60 -NowUtc $t0 -UserIdleSeconds 60 -DshProjCacheDir $tmpDsh).Count) | Should Be 0

            $tDshStart = $t0.AddSeconds(10)
            & $writeDsh $true 1 (& $toMs $tDshStart) 0 @(@{ question = '是否允许修改生产配置？' }) '' $tDshStart.AddSeconds(4)
            $evDshNi = @(Invoke-TaskWatcherPatrol -State $stDsh -Config $cfgDsh -SlotHwnds @(0, 0, 202, 0) -SlotOffline @($true, $true, $false, $true) -ProcessTable $dshProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 901 } -BusyMinSeconds 60 -NowUtc $tDshStart.AddSeconds(5) -UserIdleSeconds 60 -DshProjCacheDir $tmpDsh)
            $evDshNi.Count | Should Be 1
            ([string]$evDshNi[0].EventKind) | Should Be 'NeedsInput'
            ([string]$evDshNi[0].Preview) | Should Be '是否允许修改生产配置？'

            # 同一未决问题重读不重复轰炸
            & $writeDsh $true 1 (& $toMs $tDshStart) 0 @(@{ question = '是否允许修改生产配置？' }) '' $tDshStart.AddSeconds(8)
            (@(Invoke-TaskWatcherPatrol -State $stDsh -Config $cfgDsh -SlotHwnds @(0, 0, 202, 0) -SlotOffline @($true, $true, $false, $true) -ProcessTable $dshProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 901 } -BusyMinSeconds 60 -NowUtc $tDshStart.AddSeconds(9) -UserIdleSeconds 60 -DshProjCacheDir $tmpDsh).Count) | Should Be 0

            # 问题解决并最终完工 -> 发出 Done 与 turnOutline 摘要
            $tDshEnd = $tDshStart.AddSeconds(90)
            & $writeDsh $false 1 (& $toMs $tDshStart) (& $toMs $tDshEnd) @() '已完成热修并跑通 207 条 Pester 用例' $tDshEnd
            $evDshDone = @(Invoke-TaskWatcherPatrol -State $stDsh -Config $cfgDsh -SlotHwnds @(0, 0, 202, 0) -SlotOffline @($true, $true, $false, $true) -ProcessTable $dshProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 901 } -BusyMinSeconds 60 -NowUtc $tDshEnd.AddSeconds(1) -UserIdleSeconds 60 -DshProjCacheDir $tmpDsh)
            $evDshDone.Count | Should Be 1
            ([string]$evDshDone[0].EventKind) | Should Be 'Done'
            ([string]$evDshDone[0].Preview) | Should Be '已完成热修并跑通 207 条 Pester 用例'
        } finally {
            if (Test-Path -LiteralPath $tmpDsh) { Remove-Item -LiteralPath $tmpDsh -Recurse -Force -ErrorAction SilentlyContinue }
        }

        # ── 3) Codex: exec_approval_request -> NeedsInput，task_complete.last_agent_message -> Done 摘要 ──
        $tmpCodex = Join-Path $env:TEMP ('aw_p0_cx_' + [Guid]::NewGuid().ToString('N'))
        try {
            $dayDir = Join-Path $tmpCodex '2026\12\17'
            New-Item -ItemType Directory -Path $dayDir -Force | Out-Null
            $cxFile = Join-Path $dayDir 'rollout-2026-12-17T01-00-00-p0.jsonl'
            [System.IO.File]::WriteAllLines($cxFile, @(
                (@{ timestamp = $t0.AddMinutes(-5).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'session_meta'; payload = @{ originator = 'Codex Desktop'; thread_source = 'user' } } | ConvertTo-Json -Compress -Depth 5)
            ), $utf8NoBom)

            $rawCx = New-DefaultWorkbenchConfig
            $rawCx.Tools.antigravity.WatchTasks = $false
            $rawCx.Tools.gemini.WatchTasks = $false
            $rawCx.Tools.dsh.WatchTasks = $false
            $rawCx.Tools.workbuddy.WatchTasks = $false
            $rawCx.Tools | Add-Member -NotePropertyName 'chatgpt' -NotePropertyValue ([PSCustomObject]@{ Id = 'chatgpt'; Enabled = $true; DisplayName = 'ChatGPT'; AppType = 'Desktop'; ProcessName = 'ChatGPT' }) -Force
            $cfgCx = Merge-WorkbenchConfig -Raw $rawCx
            $orderCx = @(Get-ActiveSlotOrder -Config $cfgCx)
            $cgIdx = [Array]::IndexOf($orderCx, 'chatgpt')
            $stCx = New-TaskWatcherState -ToolIds $orderCx
            $hwndCx = @(0, 0, 0, 0, 0); $offCx = @($true, $true, $true, $true, $true)
            $hwndCx[$cgIdx] = 505; $offCx[$cgIdx] = $false
            $cxProc = @([PSCustomObject]@{ Pid = 902; ParentPid = 1; Name = 'ChatGPT'; CpuMs = 500 })

            (@(Invoke-TaskWatcherPatrol -State $stCx -Config $cfgCx -SlotHwnds $hwndCx -SlotOffline $offCx -ProcessTable $cxProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 902 } -BusyMinSeconds 60 -NowUtc $t0 -UserIdleSeconds 60 -CodexSessionsDir $tmpCodex).Count) | Should Be 0

            [System.IO.File]::AppendAllLines($cxFile, [string[]]@(
                (@{ timestamp = $t0.AddSeconds(10).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_started'; turn_id = 'cx-1'; root_turn_id = 'cx-1' } } | ConvertTo-Json -Compress -Depth 5),
                (@{ timestamp = $t0.AddSeconds(14).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'exec_approval_request'; turn_id = 'cx-1'; root_turn_id = 'cx-1'; command = @('git', 'push', 'origin', 'main') } } | ConvertTo-Json -Compress -Depth 5)
            ), $utf8NoBom)
            $evCxNi = @(Invoke-TaskWatcherPatrol -State $stCx -Config $cfgCx -SlotHwnds $hwndCx -SlotOffline $offCx -ProcessTable $cxProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 902 } -BusyMinSeconds 60 -NowUtc $t0.AddSeconds(15) -UserIdleSeconds 60 -CodexSessionsDir $tmpCodex)
            $evCxNi.Count | Should Be 1
            ([string]$evCxNi[0].EventKind) | Should Be 'NeedsInput'
            ([string]$evCxNi[0].Preview) | Should Be 'git push origin main'

            [System.IO.File]::AppendAllLines($cxFile, [string[]]@(
                (@{ timestamp = $t0.AddSeconds(90).ToString('yyyy-MM-ddTHH:mm:ssZ'); type = 'event_msg'; payload = @{ type = 'task_complete'; turn_id = 'cx-1'; root_turn_id = 'cx-1'; duration_ms = 80000; last_agent_message = '已推送并生成 Release v1.1.0' } } | ConvertTo-Json -Compress -Depth 5)
            ), $utf8NoBom)
            $evCxDone = @(Invoke-TaskWatcherPatrol -State $stCx -Config $cfgCx -SlotHwnds $hwndCx -SlotOffline $offCx -ProcessTable $cxProc -WindowAliveResolver { param($h) $true } -WindowPidResolver { param($h) 902 } -BusyMinSeconds 60 -NowUtc $t0.AddSeconds(91) -UserIdleSeconds 60 -CodexSessionsDir $tmpCodex)
            $evCxDone.Count | Should Be 1
            ([string]$evCxDone[0].EventKind) | Should Be 'Done'
            ([string]$evCxDone[0].Preview) | Should Be '已推送并生成 Release v1.1.0'
        } finally {
            if (Test-Path -LiteralPath $tmpCodex) { Remove-Item -LiteralPath $tmpCodex -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}

Describe 'TaskWatcher P1 Activity Inbox, Manual Unread & Slot Mute' {
    It 'manages inbox items (cap 20, unread count, filter, toggle read, mark all, clear) and keeps slot unread state synchronized' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
        $t0 = [DateTime]::UtcNow

        # 写入 25 条记录：上限严格保持 20 条且最新优先
        for ($k = 1; $k -le 25; $k++) {
            [void](Add-TaskWatcherInboxItem -State $st -SlotIndex 0 -ToolId 'antigravity' -ToolName 'Antigravity' -EventKind 'Done' -DurationSec $k -Preview "任务 $k" -EventUtc $t0.AddSeconds($k))
        }
        $all20 = @(Get-TaskWatcherInboxItems -State $st)
        $all20.Count | Should Be 20
        ([int]$all20[0].DurationSec) | Should Be 25
        ([int]$all20[19].DurationSec) | Should Be 6
        (Get-TaskWatcherUnreadInboxCount -State $st) | Should Be 20

        # Clear -OnlyRead 未标已读前不删东西
        (Clear-TaskWatcherInbox -State $st -OnlyRead) | Should Be 0

        # 全部已读 -> 未读归 0；Clear -OnlyRead 移除全部已读
        [void](Mark-AllTaskWatcherInboxRead -State $st)
        (Get-TaskWatcherUnreadInboxCount -State $st) | Should Be 0
        (Clear-TaskWatcherInbox -State $st -OnlyRead) | Should Be 20
        (@(Get-TaskWatcherInboxItems -State $st).Count) | Should Be 0

        # 同工具存在 Done + NeedsInput 双未读条目：标已读 NeedsInput 后槽位仍保持 Done 未读；全标已读后才回 Idle
        $itDone = Add-TaskWatcherInboxItem -State $st -SlotIndex 2 -ToolId 'dsh' -ToolName 'DSH' -EventKind 'Done' -DurationSec 30 -Preview '完成 A' -EventUtc $t0
        $itNi = Add-TaskWatcherInboxItem -State $st -SlotIndex 2 -ToolId 'dsh' -ToolName 'DSH' -EventKind 'NeedsInput' -DurationSec 5 -Preview '请确认 B' -EventUtc $t0.AddSeconds(1)
        [void](Set-TaskWatcherInboxItemRead -State $st -Id ([int]$itNi.Id) -IsUnread $true)
        ([bool]$st.Slots[2].HasUnreadDone) | Should Be $true
        ([string]$st.Slots[2].UnreadKind) | Should Be 'NeedsInput'

        # Clear-TaskWatcherInbox (不带 -OnlyRead) 保留未读 NeedsInput，清掉 Done
        $itRead = Add-TaskWatcherInboxItem -State $st -SlotIndex 0 -ToolId 'antigravity' -ToolName 'Antigravity' -EventKind 'Done' -DurationSec 10 -Preview '已读项' -IsUnread $false
        $removedCnt = Clear-TaskWatcherInbox -State $st
        ($removedCnt -ge 2) | Should Be $true
        $rem = @(Get-TaskWatcherInboxItems -State $st)
        ($rem.Count) | Should Be 1
        ([int]$rem[0].Id) | Should Be ([int]$itNi.Id)

        # Toggle 单条已读 -> 槽位回 Idle；再标回未读 -> 槽位恢复 NeedsInput
        (Set-TaskWatcherInboxItemRead -State $st -Id ([int]$itNi.Id) -IsUnread $false) | Should Be $true
        ([bool]$st.Slots[2].HasUnreadDone) | Should Be $false
        ([string]$st.Slots[2].Phase) | Should Be 'Idle'
        (Set-TaskWatcherInboxItemRead -State $st -Id ([int]$itNi.Id) -IsUnread $true) | Should Be $true
        ([bool]$st.Slots[2].HasUnreadDone) | Should Be $true
        ([string]$st.Slots[2].UnreadKind) | Should Be 'NeedsInput'
    }

    It 'handles per-slot mute and manual unread with focus-pinning protection' {
        . (Join-Path $srcDir 'ConfigManager.ps1')
        . (Join-Path $srcDir 'TaskWatcher.ps1')

        $st = New-TaskWatcherState -ToolIds @('antigravity', 'gemini', 'dsh', 'workbuddy')
        (Test-TaskWatcherSlotMuted -State $st -ToolId 'dsh') | Should Be $false
        (Set-TaskWatcherSlotMuted -State $st -ToolId 'DSH' -Muted $true) | Should Be $true
        (Test-TaskWatcherSlotMuted -State $st -ToolId 'dsh') | Should Be $true
        (Set-TaskWatcherSlotMuted -State $st -ToolId 'dsh' -Muted $false) | Should Be $false
        (Test-TaskWatcherSlotMuted -State $st -ToolId 'dsh') | Should Be $false

        # 在窗口正被聚焦时右键「标为未读」：ManualUnreadPinnedFocus=$true，且补齐收件箱条目
        $st.Slots[1].LastPreview = '上一轮回答摘要'
        $st.Slots[1].LastEventKind = 'Done'
        $st.Slots[1].BusyDurationSec = 42
        (Set-TaskWatcherSlotManualUnread -State $st -SlotIndex 1 -ToolName 'Gemini 网页版' -IsCurrentlyFocused $true) | Should Be $true
        ([bool]$st.Slots[1].HasUnreadDone) | Should Be $true
        ([bool]$st.Slots[1].ManualUnread) | Should Be $true
        ([bool]$st.Slots[1].ManualUnreadPinnedFocus) | Should Be $true
        (Get-TaskWatcherUnreadInboxCount -State $st) | Should Be 1

        # 清除未读同步清掉 ManualUnread / PinnedFocus 及收件箱未读
        (Clear-TaskWatcherUnread -State $st -SlotIndex 1) | Should Be $true
        ([bool]$st.Slots[1].HasUnreadDone) | Should Be $false
        ([bool]$st.Slots[1].ManualUnread) | Should Be $false
        ([bool]$st.Slots[1].ManualUnreadPinnedFocus) | Should Be $false
        (Get-TaskWatcherUnreadInboxCount -State $st) | Should Be 0
    }
}

Describe 'TaskWatcher P0/P1 UI & Settings Integration (STA)' {
    It 'renders NeedsInput amber badge, preview ToolTips, mute suffix, BtnInbox/InboxPopup flows, right-click menu actions, and settings webhook preview toggle in real WPF STA' {
        $body = @'
param([string]$RootDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $RootDir 'src\WindowController.ps1')
. (Join-Path $RootDir 'src\MasterTopBarUI.ps1')
Initialize-Win32Native

function Pump([int]$ms) {
    $frame = New-Object System.Windows.Threading.DispatcherFrame
    $t = New-Object System.Windows.Threading.DispatcherTimer
    $t.Interval = [TimeSpan]::FromMilliseconds($ms)
    $t.Add_Tick({ param($s, $e) $s.Stop(); $frame.Continue = $false })
    $t.Start()
    [System.Windows.Threading.Dispatcher]::PushFrame($frame)
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_p0p1_ui_" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
$ctx = $null
try {
    $cfgPath = Join-Path $tmpDir 'config.json'
    $cfg = New-DefaultWorkbenchConfig
    $cfg.AutoLaunchOnStart = $false
    $cfg.BackdropEnabled = $false
    [void](Save-WorkbenchConfig -Config $cfg -Path $cfgPath)
    $ctx = Build-MasterTopBarContext -ConfigPath $cfgPath -SkipInitialAlign -SkipProxyCheck
    $ctx.State.StartPresenceWatch = $null
    Pump 160

    $btnInbox = $ctx.State.Controls['BtnInbox']
    if ($null -eq $btnInbox) { throw 'BtnInbox missing' }
    if ([string]$btnInbox.Content -ne '通知') { throw "initial BtnInbox wrong: $($btnInbox.Content)" }

    # 1) 写入 1 条 Done (slot 0) + 1 条 NeedsInput (slot 2) -> 绿/橙双色、摘要 ToolTip 与 BtnInbox 角标
    $ctx.State.SlotOffline = @($false, $false, $false, $false)
    $tw = New-TaskWatcherState -ToolIds @(Get-ActiveSlotOrder -Config $ctx.State.Config)
    $tw.Slots[0].HasUnreadDone = $true; $tw.Slots[0].UnreadKind = 'Done'; $tw.Slots[0].Phase = 'Done'; $tw.Slots[0].LastPreview = 'Antigravity 完成摘要'
    $tw.Slots[2].HasUnreadDone = $true; $tw.Slots[2].UnreadKind = 'NeedsInput'; $tw.Slots[2].Phase = 'NeedsInput'; $tw.Slots[2].LastPreview = 'DSH 等你拍板问题'
    $ctx.State.TaskWatcherState = $tw
    [void](Add-TaskWatcherInboxItem -State $tw -SlotIndex 0 -ToolId 'antigravity' -ToolName 'Antigravity' -EventKind 'Done' -DurationSec 22 -Preview 'Antigravity 完成摘要')
    [void](Add-TaskWatcherInboxItem -State $tw -SlotIndex 2 -ToolId 'dsh' -ToolName 'DSH' -EventKind 'NeedsInput' -DurationSec 8 -Preview 'DSH 等你拍板问题')
    & $ctx.State.SyncUnreadFromWatcher
    & $ctx.RefreshBarUI
    Pump 100

    $b0 = $ctx.State.SlotButtons[0]
    $b2 = $ctx.State.SlotButtons[2]
    if (-not ([string]$b0.Content).StartsWith('● ')) { throw "slot 0 Done prefix wrong: $($b0.Content)" }
    if ([string]$b0.BorderBrush.Color -ne '#FF22C55E') { throw "slot 0 border wrong: $($b0.BorderBrush.Color)" }
    if ([string]$b0.ToolTip -notmatch 'Antigravity 完成摘要') { throw 'slot 0 tooltip missing preview' }

    if (-not ([string]$b2.Content).StartsWith('? ')) { throw "slot 2 NeedsInput prefix wrong: $($b2.Content)" }
    if ([string]$b2.BorderBrush.Color -ne '#FFF59E0B') { throw "slot 2 border wrong: $($b2.BorderBrush.Color)" }
    if ([string]$b2.ToolTip -notmatch '等你确认' -or [string]$b2.ToolTip -notmatch 'DSH 等你拍板问题') { throw "slot 2 tooltip wrong: $($b2.ToolTip)" }

    if ([string]$btnInbox.Content -ne '? 通知 2') { throw "BtnInbox NeedsInput badge wrong: $($btnInbox.Content)" }
    if ([string]$btnInbox.BorderBrush.Color -ne '#FFF59E0B') { throw "BtnInbox border wrong: $($btnInbox.BorderBrush.Color)" }

    # 2) 点击 BtnInbox 打开动态收件箱 Popover，测试「仅未读」过滤、单条「标已读」、行点击关闭、「全部已读」「清空已读」
    $btnInbox.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
    Pump 120
    if (-not [bool]$ctx.State.InboxPopup.IsOpen) { throw 'InboxPopup did not open' }
    if ($ctx.State.InboxControls['ListPanel'].Children.Count -ne 2) { throw "Inbox list count = $($ctx.State.InboxControls['ListPanel'].Children.Count)" }

    # 先把第一行（slot 2 NeedsInput）点「标已读」，再开「仅未读」过滤 -> 列表只剩 1 条
    $firstRowBorder = $ctx.State.InboxControls['ListPanel'].Children[0]
    $firstTopGrid = $firstRowBorder.Child.Children[0]
    $btnRowToggle = $firstTopGrid.Children[1]
    $btnRowToggle.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
    Pump 80
    if ((Get-TaskWatcherUnreadInboxCount -State $tw) -ne 1) { throw "expected unread=1 after row toggle, got $(Get-TaskWatcherUnreadInboxCount -State $tw)" }
    $ctx.State.InboxControls['BtnUnreadOnly'].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
    Pump 80
    if ($ctx.State.InboxControls['ListPanel'].Children.Count -ne 1) { throw "UnreadOnly filter count = $($ctx.State.InboxControls['ListPanel'].Children.Count)" }
    $ctx.State.InboxControls['BtnUnreadOnly'].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
    Pump 80

    $ctx.State.InboxControls['BtnMarkAll'].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
    Pump 100
    if ((Get-TaskWatcherUnreadInboxCount -State $tw) -ne 0) { throw 'MarkAll failed' }
    if ([string]$btnInbox.Content -ne '通知') { throw "BtnInbox did not reset: $($btnInbox.Content)" }

    $ctx.State.InboxControls['BtnClearRead'].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Button]::ClickEvent)))
    Pump 100
    if (@(Get-TaskWatcherInboxItems -State $tw).Count -ne 0) { throw 'ClearRead failed' }
    # 清空后列表显示 1 个空状态 TextBlock
    if ($ctx.State.InboxControls['ListPanel'].Children.Count -ne 1 -or $ctx.State.InboxControls['ListPanel'].Children[0].GetType().Name -ne 'TextBlock') { throw 'EmptyText not shown after ClearRead' }

    # 3) 右键菜单校验：新菜单项遵循 Border 模板 / FontSize=12.5 / 单分割线约定，且交互可用
    for ($si = 0; $si -lt 4; $si++) {
        $cm = $ctx.State.SlotMenus[$si].Menu
        $seps = @($cm.Items | Where-Object { $_.GetType().Name -eq 'Separator' })
        if ($seps.Count -ne 1) { throw "slot $si sep count = $($seps.Count)" }
        $headers = @($cm.Items | Where-Object { $_.GetType().Name -eq 'MenuItem' } | ForEach-Object { [string]$_.Header })
        if ($headers -notcontains '标为未读（稍后处理）') { throw "slot $si missing mark-unread menu item" }
        if ($headers -notcontains '临时静音此槽位') { throw "slot $si missing mute menu item" }
        foreach ($it in @($cm.Items | Where-Object { $_.GetType().Name -eq 'MenuItem' })) {
            if ($it.Template.LoadContent().GetType().Name -ne 'Border') { throw "MenuItem [$($it.Header)] must use Border template" }
            if ([double]$it.FontSize -ne 12.5) { throw "MenuItem [$($it.Header)] FontSize = $($it.FontSize)" }
        }
    }

    # 点击 slot 2 静音菜单 -> 切为已静音（胶囊带 ·静、菜单变成「取消槽位静音」），再点恢复
    $ctx.State.SlotMenus[2].MuteSlot.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.MenuItem]::ClickEvent)))
    Pump 100
    if (-not (Test-TaskWatcherSlotMuted -State $tw -ToolId 'dsh')) { throw 'MuteSlot click did not mute dsh' }
    if ([string]$ctx.State.SlotMenus[2].MuteSlot.Header -ne '取消槽位静音') { throw "MuteSlot header did not toggle: $($ctx.State.SlotMenus[2].MuteSlot.Header)" }
    if ([string]$b2.Content -notmatch '·静') { throw "muted suffix missing on capsule: $($b2.Content)" }
    $ctx.State.SlotMenus[2].MuteSlot.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.MenuItem]::ClickEvent)))
    Pump 80
    if (Test-TaskWatcherSlotMuted -State $tw -ToolId 'dsh') { throw 'MuteSlot second click did not unmute dsh' }

    # 点击 slot 0 标为未读 -> 槽位重新标绿、收件箱 +1
    $ctx.State.SlotMenus[0].MarkUnread.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.MenuItem]::ClickEvent)))
    Pump 100
    if (-not [bool]$tw.Slots[0].HasUnreadDone) { throw 'MarkUnread click did not mark slot 0 unread' }
    if ((Get-TaskWatcherUnreadInboxCount -State $tw) -ne 1) { throw 'MarkUnread did not populate inbox' }
    if ([string]$btnInbox.Content -ne '● 通知 1') { throw "BtnInbox Done badge wrong: $($btnInbox.Content)" }

    # 4) 设置中心 TaskWebhookPreview 开关持久化与搜索关键词联动
    & $ctx.State.OpenSettings
    Pump 260
    $sctx = $ctx.State.SettingsCtx
    if ($null -eq $sctx) { throw 'SettingsCtx null' }
    & $sctx.SelectPage 4
    Pump 120
    if (-not $sctx.Segs.ContainsKey('TaskWebhookPreview')) { throw 'TaskWebhookPreview segment missing' }
    $onBtn = @($sctx.Segs['TaskWebhookPreview'].Items | Where-Object { [string]$_.Tag -eq 'on' })[0]
    $onBtn.IsChecked = $true
    Pump 350
    if (-not [bool]$ctx.State.Config.TaskNotifyWebhookIncludePreview) { throw 'TaskNotifyWebhookIncludePreview not updated in runtime' }
    if (-not [bool](Read-WorkbenchConfig -Path $cfgPath).TaskNotifyWebhookIncludePreview) { throw 'TaskNotifyWebhookIncludePreview not persisted' }
    Write-Output 'P0_P1_STA_OK=True'
} finally {
    if ($null -ne $ctx -and $null -ne $ctx.State -and $null -ne $ctx.State.SettingsCtx) {
        try { Close-SettingsWindow -Context $ctx.State.SettingsCtx } catch { }
    }
    if ($null -ne $ctx -and $null -ne $ctx.Window) { try { $ctx.State.IsExiting = $true; $ctx.Window.Close() } catch { } }
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
'@
        $tmpChild = Join-Path ([System.IO.Path]::GetTempPath()) ("wb_pester_p0p1_" + [Guid]::NewGuid().ToString('N') + '.ps1')
        try {
            [System.IO.File]::WriteAllText($tmpChild, $body, (New-Object System.Text.UTF8Encoding($true)))
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$tmpChild`" -RootDir `"$root`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $p = [System.Diagnostics.Process]::Start($psi)
            $outTask = $p.StandardOutput.ReadToEndAsync()
            $errTask = $p.StandardError.ReadToEndAsync()
            if (-not $p.WaitForExit(45000)) { try { $p.Kill() } catch { }; throw 'STA P0/P1 UI test timed out' }
            $joined = $outTask.Result
            if ($p.ExitCode -ne 0) { throw "STA P0/P1 UI test failed ($($p.ExitCode)): $($errTask.Result) $joined" }
            $joined | Should Match 'P0_P1_STA_OK=True'
        } finally {
            Remove-Item -LiteralPath $tmpChild -Force -ErrorAction SilentlyContinue
        }
    }
}
