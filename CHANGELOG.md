# Changelog

All notable changes to **AgentWorkbench** are documented in this file following the [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) format.

## [Unreleased]

## [v1.1.0] — 2026-12-17 三态任务提醒、摘要预览、动态收件箱与三大原生会话追踪

### Added — P0 三态任务语义与脱敏摘要预览
- **三态状态流转与原生摘要提取**（[TaskWatcher.ps1](src/TaskWatcher.ps1)）：在进程树采样基础上引入 `Busy` / `NeedsInput`（等你确认）/ `Done`（已完成）三态，并在输出前对摘要做 40~60 字清洗（去除 Markdown 标题/引用、代码块、链接语法与多余空白）：
  - **Antigravity**：识别 `ask_question` 工具调用（兼容对象数组与 JSON 字符串序列化）输出 `NeedsInput` 及提问摘要；正常 `PLANNER_RESPONSE` 输出 `Done` 及回复摘要；
  - **DSH**：识别 `userQuestions.val.questions[].active` 活跃提问输出 `NeedsInput` 摘要（按活跃态去重）；`turnOutline.val.turns[-1].response` 提供 `Done` 摘要；
  - **Codex**：识别 `request_user_input` / `exec_approval_request` / `apply_patch_approval_request` / `elicitation_request` 输出 `NeedsInput` 摘要（按 key 去重）；`task_complete.last_agent_message` 提供 `Done` 摘要。
- **顶栏三态徽标与本地预览**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：槽位胶囊区分 `? ` + 2px 琥珀橙边框（`#F59E0B`，等你确认）与 `● ` + 2px 绿色边框（`#22C55E`，已完成）；胶囊 ToolTip 与 Windows 本地气泡通知默认展示事件类型与脱敏后摘要预览。
- **Webhook 默认脱敏开关**（[ConfigManager.ps1](src/ConfigManager.ps1)、[SettingsWindow.ps1](src/SettingsWindow.ps1)、[config.example.json](config.example.json)、[TaskWatcher.ps1](src/TaskWatcher.ps1)）：新增 `TaskNotifyWebhookIncludePreview`（默认 `$false`）及设置页「Webhook 附带回复摘要」开关；公网 Webhook 默认只发送应用名、状态（如 `等你确认` / `任务已完成`）与耗时，不外发回复正文或提问内容。

### Added — P1 顶栏动态收件箱、标回未读与单槽临时静音
- **顶栏「通知」胶囊与动态收件箱**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)、[TaskWatcher.ps1](src/TaskWatcher.ps1)）：顶栏右侧新增 `BtnInbox` 按钮（实时显示未读计数及 `?` / `●` 状态）及深色主题同步的 `InboxPopup` 悬浮抽屉，按时间倒序保留最近 20 条动态，支持「仅未读」过滤、单条「标已读/标未读」、「全部已读」、「清空已读」与点击条目定位聚焦对应槽位。
- **稍后处理与单槽临时静音**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)、[TaskWatcher.ps1](src/TaskWatcher.ps1)、[WindowController.ps1](src/WindowController.ps1)）：槽位右键菜单新增「标为未读（稍后处理）」（含当前已聚焦槽位保护 `ManualUnreadPinnedFocus`，切走后再回到该槽位才自动清未读）与「临时静音此槽位 / 取消槽位静音」（静音期间胶囊显示 `·静`，抑制声音/气泡/Webhook，仍保留顶栏未读徽标与收件箱记录）。

### Added — 原生会话追踪器与 Codex++ 外部启动器
- **三大原生追踪器与 5 槽位扩展**：内置 Antigravity / DSH / Codex 原生会话追踪器、Codex++ 外部启动器（`ExternalLauncher`）与只读增强连接检查、退出关闭确认保护及独立 `Tests/Smoke-ExternalLauncher.ps1` 冒烟测试（见提交 `a27b12a`）。

### Tests
- 新增 P0 三态语义/摘要清洗/Webhook 脱敏、P1 动态收件箱/标回未读/单槽静音，以及真实 WPF STA 顶栏与设置中心集成回归测试，全量 **212/212** 通过。

## [v1.0.5] — 2026-12-11 最小化 ToolWindow 离屏停靠与收起防误拉回

### Fixed
- **最小化 `WS_EX_TOOLWINDOW` 离屏停靠**（[Win32Native.cs](src/Win32Native.cs)）：新增幂等辅助 `Win32Api.ParkMinimizedToolWindowOffscreen(IntPtr)`，将已最小化且带 `WS_EX_TOOLWINDOW` 标志的窗口停靠至屏幕外 `(-32000, -32000)`，彻底消除开启「单一 Alt+Tab 模式」后替补槽位或整组收起时桌面底边残留的黑/白标题栏药丸，同时保持 `IsIconic`、`IsWindowVisible` 与正常还原位置不变；在 `ApplySingleAltTabWindowFlags`、`ForceMinimize` 及 `MinimizeWindows`（新增 8×25ms 短轮询与 100ms `SC_MINIMIZE` 补发兜底，适配慢响应 Electron 窗口）全路径自动触发。
- **收起状态防误拉回与巡检兜底**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：在 `$zOrderFix` 与启动护航结束后的 `post-settle` 延迟定时器中增加 `GroupMinimized` 守卫，彻底避免点击「收起」后被延迟校验把已最小化槽位拉回屏幕；`$toggleMinRestore` 改为合并去重 `ManagedHwnds` 与非隐藏 `SlotHwnds` 并在最小化前先置位 `GroupMinimized`；`$healthTimer` 在 `GroupMinimized` 早退前增加 2.5s 兜底巡检，覆盖手动点最小化与 `Win+D`。

### Tests
- 新增 `Minimized ToolWindow Off-Screen Parking` 2 条回归用例（真 WinForms STA 离屏停靠/还原验证 + `GroupMinimized` 防误拉回守卫），全量 **171/171** 通过。

## [v1.0.4] — 2026-12-05 隔离 WebApp 句柄黏性与孤儿副窗治理

### Fixed
- **隔离 WebApp 句柄黏性与评分修正**（[WindowMatcher.ps1](src/WindowMatcher.ps1)、[WindowController.ps1](src/WindowController.ps1)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：为 `Select-ToolWindow` / `Select-GeminiAppWindow` 增加 `PreferredHwnd` 句柄黏性保活，并通过 `LastKnownToolHwnds` 按 `ToolId -> Hwnd` 透传给 `Invoke-WorkbenchAlign`；取消隔离模式（如 `edge-gemini-profile`）下空白主页标题 `Google Gemini` 的压倒加分，无保活句柄时优先选择具体对话标题且面积更大的有效窗口，修复换位/升主格时抢选空白窗问题。
- **孤儿副窗最小化治理**（[WindowMatcher.ps1](src/WindowMatcher.ps1)、[WindowController.ps1](src/WindowController.ps1)）：新增纯函数 `Get-OrphanIsolatedWebAppWindows`，在主选窗口归位后自动调用 `Hide-WindowsVerified` 最小化同隔离 profile 下的冗余可见副窗并输出 `[OrphanWebApp]` 日志；内置小尺寸弹窗保护（`Width < 400` 或 `Height < 300`）与登录/DevTools 标题过滤，杜绝副窗残留遮挡其他槽位且绝不误伤日常浏览器或其他槽位。

### Tests
- 新增 4 条隔离 WebApp 句柄黏性与孤儿副窗治理纯函数单测，全量 **169/169** 通过。

## [v1.0.3] — 2026-11-30 异步释放与单槽时序热修

### Fixed
- **异步释放（P1-1）**（[Win32Native.cs](src/Win32Native.cs)）：新增 `Win32Api.DisposeOnThreadPool(IDisposable)`，把 `Dispose` 甩到线程池；`TaskWatcher` 的 webhook 硬超时、`SettingsWindow` 的 Webhook 测试（覆盖旧任务 + 10s 超时 + 关窗冲刷的未完成分支）、`MasterTopBarUI` 的 `Add_Closing`（`ScaleRepairPs`/`SlotActionPs`/`PendingWebhook`）全部改为「`BeginStop($null,$null)` + `DisposeOnThreadPool`」，不再在 UI/巡检线程同步等待。
- **单槽重启签名（P0-1）**（[WindowController.ps1](src/WindowController.ps1)）：`Restart-SlotApp` 新增 `[IntPtr]$Hwnd` 并透传给 `Stop-SlotApp`。
- **防误杀补齐（P1-2）**（[WindowController.ps1](src/WindowController.ps1)）：`Stop-SlotApp` 与 `Invoke-GhostProcessCleanup` 统一改用 `Get-ProcessByExactName`（拒绝通配符），补 `[int]$p.Id -eq $PID` 守卫，并在配置 `ExePath` 时改为 Fail-Closed（取不到路径或路径不一致一律跳过）。
- **配置边界（P1-4）**（[ConfigManager.ps1](src/ConfigManager.ps1)）：`IsolatedProfileDir` 加入 `$clearableFields`，且 WebApp 兜底只在「原始配置未写该字段」时分配默认目录，显式写 `''` 不再回弹。
- **三格交互（P1-3）**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：`$showPromote` 改用 `$isFocusLike`；右键升主格、左键单击互换、标题栏拖拽换位统一经 `Get-LayoutModeCanonical -in @('Focus1Plus2','Triple1Plus2')`。
- **快捷方式与巡检（P1-5）**（[ShortcutManager.ps1](src/ShortcutManager.ps1)、[Verify-LiveWorkspace.ps1](Verify-LiveWorkspace.ps1)）：回退默认名补 `.lnk` 后缀；DWM 列改完整判空输出 `N/A`。

### Tests
- 本批新增 5 条回归（`v1.0.3 step3A`）+ 4 条回归（`v1.0.3 step3D`，覆盖防误杀、时序门控、异步释放接线与三格入口），全量 **165/165** 通过。
## [v1.0.2] — 2026-11-30 安全边界与 UI 收口

### Fixed — 底层（Part 1 剩余）
- `Merge-WorkbenchConfig`：`$Raw.Tools` 补 `$null` 防御；空 `DisplayName` 不再覆盖默认名（空串保留默认，只有非空才生效）。
- `ForegroundLinkController`（[Win32Native.cs](src/Win32Native.cs)）：`OnVerifyTimer` 在 `Post` 失败时直接放弃这一拍（不再回退后台同步 `SetWindowPos`），无同步上下文时改走 `VerifyZOrderNow(asyncTopBar: true)` 并把 `asyncTopBar` 透传给 `BringGroupToFront`；`LastActiveAiHwnd`/`LastExternalHwnd` 写入加 `lock (_sync)`；四个计数器改为后备字段 + `Interlocked.Increment`；`VerifyZOrderNow` 锁内快照 `_settingsHwnd`，设置中心可见或占住前台时直接返回，避免 80ms 延迟校验把设置窗压到 AI 窗底层。`n- `SlotActionInvoke`（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：后台 runspace 不再接收主线程共享 `$state`（改传 `-State $null` + UI 线程解析好的 `-Hwnd`），`SlotHwnds`/`LastKnownSlotHwnds`/`SlotOffline`/`ModeHiddenHwnds`/`SlotClaimCooldownTicks`/`ZoomedSlot`/`SelectedSlot`/`Reset-SlotWatcherMonitor` 全部在 `EndInvoke` 回调内于 UI 线程统一回写。`n- 顶栏：`$state` 显式初始化 `LogWriteCount`/`LastDisplayName`/`WndProcHook`/`ScaleRepairPs`/`ScaleRepairAsync`/`ScaleRepairTimer`/`ExitWatchTimer`；`Triple1Plus2`(`主/上/下/替`) 与 `Triple1x3`(`左/中/右/替`) 补齐替补样式、`·替补` 标记、右键升主格与第 4 槽替补上场；`Add_Closing` 补齐 `RemoveHook`/`ReleaseWindowIcons`/后台 PowerShell `BeginStop+Dispose`/`ContextMenuStrip.Dispose`；`ExitWorkbench` 看门狗改为 `IsVisible` 门控；`AutoLaunchTimer` 对空 `FilePath` 判空。`n- 设置中心：Webhook 测试连点前释放旧任务、超时改 `BeginStop` 不再 `EndInvoke` 卡 UI；桌面⇄WebApp 互转清空互斥字段；补齐 `Triple1Plus2`/`Triple1x3` 场景卡；`FlushAndStopTimers` 允许清空名称回落默认并触发 `ApplyDisplayName`；`SyncFromConfig` 补同步名称/布局/槽位复选框与当前槽位编辑器。

### Fixed — 顶栏与脚本
- 托盘文本写入前截断至 63 字符（WinForms 上限，超长会抛 `ArgumentOutOfRangeException` 导致改名后顶栏整体异常）。
- `Start-OnLogonWaitProxy`：改用 `%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe` 绝对路径，`-File` 参数加引号并补 `-STA`，兼容含空格路径与 PATH 劫持。
- `Verify-LiveWorkspace`：`ActualDwm` 为空的槽位输出 `N/A`，不再因缺属性中断巡检报告。

### Changed — 模板一致性
- `config.example.json`：4 个槽位补齐 `WatchTasks`（Desktop `true` / WebApp `false`）；WebApp 示例槽位 `LaunchViaShortcut` 与 `AllowGhostProcessCleanup` 置 `false`；`gemini` 补齐 `WindowClass` / `TitleKeywords`。

### Tests
- 本批新增/同步后全量 Pester **156/156** 通过（含设置中心、顶栏三格、SlotAction 竞态与 ForegroundLinkController 线程安全用例）。
## [v1.0.1] — 2026-11-30 首个开源版缺陷修复批次

### Fixed — 布局契约 / 槽位解耦 / 退出边界（第一批）
- **三格布局返回值契约**（[LayoutEngine.ps1](src/LayoutEngine.ps1)）：`Resolve-ZeroOverlapLayoutRects` 的 `Triple1Plus2` / `Triple1x3` 不再返回裸数组，统一为 `@{ Rects; FeasibleZeroOverlap; ConflictMessage }`，按格如实上报最小尺寸冲突；`Get-ModeHiddenSlotIndexes` / `Test-SlotModeHidden` 上移到此成为唯一真相源。
- **零配置开箱默认**（[ConfigManager.ps1](src/ConfigManager.ps1)）：`AutoLaunchOnStart=$false`、`GeminiIsolatedProfile=$true`、`ProxyGate.AllowTun=$false`、`Tools.antigravity.UseProxyGate=$false`；`Tools.gemini` 补齐 `WindowClass`/`TitleKeywords`。`Merge` 补齐 `Triple1Plus2`/`Triple1x3`、`UseProxyGate`，字段复制改 `Add-Member -Force` 并允许显式清空字符串字段。`Swap-WorkbenchSlots` 按规范名写回对应布局，停用槽位不再丢位。
- **槽位解耦**（[WindowMatcher.ps1](src/WindowMatcher.ps1)）：`Select-ToolWindow` 仅在 gemini 仍是 WebApp 时走专属匹配，正式接通 `WindowClass` / `TitleKeywords`；`Get-LaunchPlan` 的 ProxyGate 分支以 `UseProxyGate` 为条件；`Resolve-ToolLaunchArguments` 会剔除历史 `--app=` / `--user-data-dir=` 并幂等重建。
- **退出边界**（[WindowController.ps1](src/WindowController.ps1)）：`Stop-WorkbenchApps` 整组退出尊重 `Enabled` / `CloseOnExit` 并记录跳过原因；`Test-CanForceCloseTool` / `Test-CanCleanupGhostProcess` 改为「WebApp + 浏览器名单」判定；`Resolve-SlotHealth` 隐藏位复用 `Test-SlotModeHidden`。
- **顶栏布局按钮点不动**：根因是 `Merge` 丢弃 Triple 布局导致切换被回退；现按规范名白名单落盘，`$cycleMode` 每次实时读 `EnabledLayouts`。

### Fixed — 设置中心 / 顶栏 / 原生层 / 辅助脚本（第二批）
- **设置页桌面转 WebApp**（[SettingsWindow.ps1](src/SettingsWindow.ps1)）：保存为 WebApp 时自动写入 `ProcessName='msedge'`、探测本机 Edge 路径、清空残留桌面 `Arguments`/`WorkingDirectory`/`WindowClass`/`TitleKeywords`（避免旧 `--app=` 或缩放参数干扰）；关窗先同步冲刷待保存的防抖改动再停全部计时器，并安全 `Dispose` 残留 webhook 测试任务；`SetMode` 支持 `Triple1Plus2`/`Triple1x3`，诊断页统一复用 `Get-ModeDisplayLabel` 与 `Test-SlotModeHidden`。
- **顶栏开箱不报红**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：没有任何启用槽位开启 `UseProxyGate` 时不再自动探测，显示中性 `● PG:未启用`（点击仍可手动检测）；容量/隐藏位/简称全部改走 `Get-ModeCapacity` / `Test-SlotModeHidden` / `Get-ModeDisplayLabel`；托盘菜单简化为「切换布局」；`Add_Closing` 补停 `PresenceTimer`/`ScaleRepairTimer`/`SlotActionTimer`/`ExitWatchTimer` 并就地解除拖动锁定、恢复系统菜单。
- **AFK 计时与空标题**（[Win32Native.cs](src/Win32Native.cs)）：`GetUserIdleSeconds` 的防回绕上限从「2,592,000 毫秒（实为 43.2 分钟）」修正为 30 天毫秒（`ulong` 比较），挂机不再被误判成刚有输入；`EnumVisibleWindows` 允许「正常大窗 + 非工具窗 + 无 owner + 未最小化」的空标题窗口进入列表，让 `WindowMatcher` 的空标题认领逻辑真正可达（抓窗下拉仍过滤空标题）。
- **辅助脚本与文档**：`ShortcutManager` 的失效快捷方式清理收窄到本项目已知旧名或目标落在仓库内，不再误删 `MySQL Workbench.lnk` 之类无关快捷方式；`Verify-LiveWorkspace` 的 `Focus1Plus3` 更新为 `Focus1Plus2`；`Start-OnLogonWaitProxy` 在没有任何槽位开启 `UseProxyGate` 时跳过代理等待直接启动。

### Tests
- 全量 Pester **132/132**；新增覆盖三格契约、`Merge`/`Swap` 保真、ProxyGate 门控、槽位解耦与类名/关键词过滤、退出门控、设置页 WebApp 转换、AFK 常量边界、快捷方式不误删、开机脚本不白等。
- 测试不再依赖未入库的 `Workbench.exe`：干净 `git archive` 导出的仓库可直接 `Invoke-Pester` 全绿。

## [v1.0.0] — 2026-11-29 首个开源版本

### Added — 开源发布门面
- **`LICENSE`**：标准 MIT（2026, XTQtiny）。
- **`README.md` 重写**：多布局 / 槽位启停 / 任意桌面软件与多槽独立隔离 Edge WebApp / 一键抓窗 / 快捷键 / 45s 护航 + 3s 抗回弹 + 6s 残留自愈；快速开始、已知边界（Win11 商店版单进程多标签建议 `CloseOnExit=false`、打包 exe 杀软校验）、故障排查表、`docs/screenshots/` 截图占位。
- **`config.example.json` 脱敏模板**：ProxyGate 默认关闭（`UseProxyGate=false`、`AllowTun=false`、`ProxyPort=7890`）、推送 Token 留空、槽位改为 `C:\Path\To\...` 通用占位 + 1 个零门槛 WebApp 示例（`https://example.com`）。

### Changed — 脱敏与开箱适配
- 源码/文档/测试夹具去除本机信息：原先硬编码的两个本机安装盘符路径、含用户名的绝对路径、真实公网 IP 与 webhook 密钥，全部改为通用占位符（`C:\Path\To\App.exe`、`203.0.113.45`、`YOUR_TOKEN / YOUR_SENDKEY / YOUR_KEY`）；默认槽位路径改为 `%LOCALAPPDATA%\Programs\...`。
- 默认代理端口 `7897 → 7890`（本机已有配置不受影响）。
- `WORKLOG.md` 与 `Workbench.exe` 移出跟踪（`git rm --cached`，本地文件保留），`.gitignore` 补齐 `Workbench.exe`、`*.bak*`、`*.orig`。
- **零配置开箱兜底**：`Start-PlannedProcess` 对不存在的绝对路径静默跳过（不弹框、不抛异常）；新增 `Get-MissingToolIds`，首次启动在顶栏状态栏提示「未就绪：N 个槽位的程序路径未配置」并引导去设置页替换。

### Fixed — 发布前修复
- 多 WebApp 隔离红线：`Select-ToolWindow` 不再跨隔离目录认领（无本槽位 `--user-data-dir` 直接返回 `$null`）；`Get-LaunchPlan` 按隔离实例判活并在主路径带上 `--app/--user-data-dir`；`Stop-IsolatedWebAppProcesses` 新增 `-ToolId` 单槽作用域。
- 停用槽位后顶栏胶囊全量收敛（越界项 `Collapsed` 并清空文案/ToolTip/Tag），设置页勾选框改右列对齐 + 暗色高对比模板。
- 顶栏布局按钮「点不动」：根因是 `Merge-WorkbenchConfig` 丢弃 `Triple1Plus2/Triple1x3` 导致切换被回退；现按规范名白名单落盘，`$cycleMode` 每次实时读 `EnabledLayouts`、归一别名（`Quad2x2→Grid2x2`）并只轮转启用项。

### Tests
- 全量 Pester **122/122** 通过；新增覆盖：多 WebApp 认领/计划/单槽清理、真按钮布局轮换（四态一圈 + 落盘断言）、顶栏胶囊收敛、设置页真控件（STA）等。

### Fixed — 顶栏胶囊右键菜单改用自绘模板（去掉白色图标列 / 圆角 / 悬停反馈 / 主题联动）
- **自绘模板**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：用 `XamlReader` 一次性解析出 `ContextMenu` / `MenuItem` / `Separator` 三套 `ControlTemplate`——
  - `ContextMenu`：`Border`（`CornerRadius=8`、`Padding=4`、1px 主题描边）+ `StackPanel IsItemsHost` + `DropShadowEffect`，**彻底摆脱默认模板左侧的纯白图标条**；
  - `MenuItem`：根节点直接是 `Border`（`CornerRadius=5`、`Padding=12,7`、`FontSize=12.5`），不再保留图标占位列；`IsHighlighted` 时背景变主题强调色的 30% 半透明，`IsEnabled=False` 时整体透明度降到 `0.42`；
  - `Separator`：`Border Height=1 Margin=8,4`，颜色取主题描边色（不再是默认白线）。
- **主题联动**：`$state.RefreshSlotMenuTheme` 把 4 个强类型 `SolidColorBrush`（`SlotMenuBgBrush` / `SlotMenuFgBrush` / `SlotMenuBorderBrush` / `SlotMenuHoverBrush`）写进每个菜单的 `Resources`，`DynamicResource` 即时生效；`ApplyTheme` 里调用它，切主题菜单同步变色。
- **修复底部空分割线**：`SlotMenus` 记录 `Separator`，`refreshBarUI` 在切换「升为主格」可见性时同步切换分割线（5:5 / 2×2 下两者一起 `Collapsed`）。
- **测试**：新增 1 条（模板根节点必须是 `Border`（无图标列）、字号 12.5、`Separator` 模板存在、4 个画刷为 `SolidColorBrush`、5:5 下 promote 与分隔线同时收起 / 1大2 下同时可见、切主题背景与悬停色都变化）；原「菜单底色为深色」断言改读模板画刷，全量 `82/82`。

### Added — 单槽位应用重启 / 关闭服务（顶栏胶囊右键菜单）
- **服务层**（[WindowController.ps1](src/WindowController.ps1)）：新增 `Resolve-SlotToolContext`（按槽位索引或 ToolId 解析）、`Reset-SlotWatcherMonitor`（清零该槽位任务监控）、`Stop-SlotApp` 与 `Restart-SlotApp`。
  - 独立客户端（DSH / Antigravity / WorkBuddy）：先 `WM_CLOSE`，最多等 `CloseWaitMs`(默认 2500ms)，仍存活则按「进程名 + ExePath」精确 `Stop-Process -Force`，并始终跳过 `$PID`（工作台自身）。
  - 共享浏览器（Gemini / msedge）：**只对该槽位绑定的 hwnd 发 `WM_CLOSE`**，`Test-CanForceCloseTool` 判定为不可强制 → 结束后一个 `msedge` 进程都不会动。
  - 状态清理：解绑 `SlotHwnds` / `LastKnownSlotHwnds`、置 `SlotOffline=$true`、清理 `ModeHiddenHwnds`、加 2.5s 认领冷却、清 `TaskUnread`，并把 `TaskWatcher` 该槽位 Phase/streak/未读全部归零（防止重启被误判成「任务完成」而错发推送）。
  - 日志 `[SlotAction] stop|restart slot=… tool=… shared=… closed=… forced=…` 与 `[SlotAction] relaunch slot=… launched=…`。
  - `Restart-SlotApp` = 停止 + `Invoke-SingleToolLaunch` 重拉 + 可选 `Start-StartupSettle`（护航让新窗自动复原/对齐/置顶/清红）。
- **顶栏**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：4 个槽位胶囊绑定深色 `ContextMenu`，含 `重启此应用` / `关闭此应用`（1大2 模式次要槽位额外露出 `升为主格`，原有右键升主格功能移入菜单）。执行器 `$state.SlotActionInvoke` 在后台 Runspace 运行（UI 不冻结）、250ms `DispatcherTimer` 回收、单槽位 `SlotActionBusy` 防连点并联动菜单项置灰，完成后自动 `Start-StartupSettle` + 整组归位 + 唤醒观察窗。
- **文档**（[使用说明书.md](使用说明书.md)）：新增 2.1.1「右键胶囊：单独重启 / 关闭某个 AI」（含共享 Edge 安全边界、防连点、日志与状态反馈），常见问题补一条。
- **测试**：新增 2 条（共享浏览器槽位调 `Stop-SlotApp` 前后 `msedge` 进程数不变且 `Forced=0`、hwnd 解绑/离线/隐藏列表清空、`TaskWatcher` 状态归零、日志含 `[SlotAction] stop slot=0 tool=gemini shared=True`；4 个胶囊均挂载含两项中文菜单的深色 `ContextMenu`），全量 `81/81`。

### Changed — 设置中心滚动条改为极简样式（无箭头 / 细圆角 / 主题自适应）
- **样式资源**（[SettingsWindow.ps1](src/SettingsWindow.ps1)）：`Window.Resources` 新增 3 个画刷 `ScrollThumbBrush` / `ScrollThumbHoverBrush` / `ScrollThumbDragBrush`，以及 `VerticalScrollBarTemplate` / `HorizontalScrollBarTemplate` 与全局 `TargetType="ScrollBar"` 样式——去掉上下/左右箭头按钮（翻页区改为 `Opacity=0` 的透明命中区），轨道 `Transparent`，滑块 `CornerRadius=4` 的圆角胶囊；垂直宽 `8px`、水平高 `8px`、外留 `2px` 边距；`Orientation=Horizontal` 由触发器切到水平模板。
- **主题自适应**（`$ctx.ApplyScrollBarTheme`，被 `ApplySettingsTheme` 调用）：按卡片底色亮度判定深/浅色主题——深色主题提亮低对比灰蓝（`CardBorder +26`），浅色主题压暗为柔和浅灰（`CardBorder -34`），悬停再提亮/压暗一档（`+46` / `-52`），拖动态直接跟随当前主题强调色；6 套内置主题实测逐套刷新。画刷必须先转成真实 `SolidColorBrush` 再写入资源字典，否则 `DynamicResource` 会因 PSObject 包装抛类型转换异常。
- **测试**：新增 1 条（资源键存在、ScrollBar 宽/边距/模板生效、Thumb 圆角与画刷绑定、翻页按钮全透明、6 套主题下拖动态等于强调色且滑块颜色互不相同、滚动偏移仍可改变），全量 `79/79`。

### Changed — 最短任务时长默认 5s → 15s（过滤短问答）+ 设置页档位开关
- **默认值**（[ConfigManager.ps1](src/ConfigManager.ps1)、[TaskWatcher.ps1](src/TaskWatcher.ps1)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)、`config.json`、`config.example.json`）：`TaskBusyMinSeconds` 默认与回落值 `5 → 15`。真机反馈「给 DSH 发一句『你好』约 4 秒 + 渲染余波刚好越过 5 秒门槛」导致短问答误触发推送；15 秒门槛可过滤 10 秒以内的普通短问答。夹紧范围仍为 `2..60`，旧配置缺字段同样回落 `15`。
- **设置中心**（[SettingsWindow.ps1](src/SettingsWindow.ps1)）：「任务完成提醒」卡片新增「最短任务时长」四选一（`10秒` / `15秒` / `30秒` / `60秒`），切换立即落盘并在 `SyncFromConfig` 中同步；正下方新增浅灰说明「仅当 AI 持续忙碌超过该时长后安静下来，才会触发提醒与微信推送，过滤普通短问答」。手改 `config.json` 成非档位值时，回显就近归档位（配置本身不改）。
- **文档**（[使用说明书.md](使用说明书.md)）：忙碌门槛由 `5 秒` 更新为 `15 秒`，新增「最短任务时长」档位表与「你好 4 秒不触发 / 40 秒任务正常提醒」示例，配置附录同步。
- **测试**：默认值与旧配置回落断言更新为 `15`；新增 1 条（15s 门槛语义：10s/14s 不进 Busy、15s 进 Busy；设置页四档切换 runtime + 磁盘双向断言；`SyncFromConfig` 回写选中档位；说明文案存在），全量 `78/78`。

### Added — 前台防打扰策略（AFK）/ 中文使用说明书
- **键鼠空闲检测**（[Win32Native.cs](src/Win32Native.cs)）：新增 `LASTINPUTINFO` + `GetLastInputInfo` P/Invoke 与 `GetUserIdleSeconds()`（返回距上次键鼠输入的秒数，`TickCount` 回绕/异常一律安全返回 `0`）。
- **配置**（[ConfigManager.ps1](src/ConfigManager.ps1)）：新增 `TaskNotifyFocusPolicy`（默认 `SmartAfk`，可选 `Always` / `MuteFocused`）；新增 `Resolve-TaskNotifyFocusPolicy` 归一化，非法值或旧配置缺失一律回落 `SmartAfk`；`config.json` / `config.example.json` 同步新增字段。
- **状态机**（[TaskWatcher.ps1](src/TaskWatcher.ps1)）：`Update-TaskWatcherState` 新增 `-UserIdleSeconds`（默认 0）与 `-FocusPolicy`（默认 `SmartAfk`）与常量 `Get-TaskWatcherAfkThresholdSeconds()`=15；`Always` 永不拦截，`MuteFocused` 前台即拦截（旧行为），`SmartAfk` 仅当「前台 且 空闲 < 15 秒」才拦截，挂机（≥15 秒无操作）照常产出事件并触发绿点/提示音/气泡/Webhook；完成事件新增 `Policy` / `UserIdleSec` 字段。`Invoke-TaskWatcherPatrol` 同步透传两个参数。
- **顶栏**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：巡检每 tick 读一次 `GetUserIdleSeconds()` 与配置里的策略并传入状态机。
- **设置中心**（[SettingsWindow.ps1](src/SettingsWindow.ps1)）：「任务完成提醒」卡片新增「前台防打扰」三选一（智能AFK / 总是提醒 / 前台静默）与正下方浅灰说明文字，随选项实时切换并在 `SyncFromConfig` 中同步；切换即落盘。
- **文档**：新增 [使用说明书.md](使用说明书.md)——快速启动与退出、布局模式与 25 秒护航、真实快捷键表、任务提醒与微信推送配置步骤、日志/排查/Git 回滚/自检命令。
- **测试**：新增 2 条（策略矩阵：`Always` 放行、`MuteFocused` 恒拦截、`SmartAfk` 在 2/14s 拦截而 15/20s 放行、非前台一律放行 + 配置归一化与落盘；设置页三选一切换 + 说明文案联动 + 持久化 + `SyncFromConfig` 同步），全量 `77/77`。

### Fixed — 慢启动窗口被底板压住（下沉到通用认领链路）/ 任务栏图标标红
- **通用「露出」链路**（[WindowController.ps1](src/WindowController.ps1)）：新增 `Invoke-SlotWindowPresent`（静默复原 `Restore-SlotWindowForAlign` → `Invoke-SingleSlotAlign` 精确矩形 → `Set-SlotWindowAboveBackdrop` → `Clear-WindowFlash`）与 `Clear-WindowFlash`。`HealthTimer` 认领、presence watch、护航 pass 全部改走这条链路，日志为 `[Claim] presented slot=… restored=… aligned=… aboveBackdrop=…`。
- **根治「绑定在线但只露底板」**（[WindowController.ps1](src/WindowController.ps1#L1444)）：`Invoke-SingleSlotAlign` 传给 `BringGroupToFront` 的组里**必须包含刚认领的窗口**——原先用 `$ManagedHwnds`（上一次整组归位的旧列表），新窗口不在 `validAi` 里，`anchorInValid=false` 导致它从不被抬升，底板反而被插到它上面压住它。
- **护航期 12s → 25s + 全就位提前退出**（[StartupGuard.ps1](src/StartupGuard.ps1)）：`Get-StartupSettleDurationMs`=25000；新增 `Test-StartupSettleSettled`（可见槽位：绑定+在线+健康+在底板之上；隐藏槽位：已最小化或已计入 `ModeHiddenHwnds`），全就位立即 `Stop-StartupSettle -Reason 'all-slots-ready'` 降回 2500ms，日志带 reason。
- **常规巡检 Z-order 自动纠偏**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1#L2327)）：每个 `HealthTimer` tick 检查可见槽位是否落在底板下面，是则 `Set-SlotWindowAboveBackdrop` 提回并写 `[Health] raised slot=… above backdrop=True`。
- **消除任务栏标红**（[Win32Native.cs](src/Win32Native.cs#L1154)）：新增 `FLASHWINFO` + `FlashWindowEx` P/Invoke、`StopWindowFlash(hwnd)`（`FLASHW_STOP`，`uCount=0`，无效句柄返回 false 不抛异常）、`StopWindowFlashAll(hwnds)` 与 `RestoreWindowsNoActivate`（`SW_SHOWNOACTIVATE`，后台复原不抢焦点）；归位/复原/隐藏/Z-order 调整后统一清红。`Win32Native.cs` 改动触发哈希缓存重编译（新 hash `86b05fb1482d`，实测 `cache-miss-compiled` → 生成新 DLL → 再次 `cache-hit`）。
- **测试**：新增 4 条（护航期结束后普通巡检仍复原+对齐+置于底板之上；被底板压住时巡检自动提回；`Invoke-SlotWindowPresent` 对最小化窗口复原+对齐+抬升；`StopWindowFlash` 有效/无效句柄均不抛异常），并把护航时长断言更新为 25000ms，全量 `75/75`。

### Fixed — 护航期可见窗口不再被底板压住 / 冷启动 CPU 不再误亮完成绿点
- **可见槽位复原 + Z-order 摆正**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)、[WindowController.ps1](src/WindowController.ps1)、[StartupGuard.ps1](src/StartupGuard.ps1)）：护航 pass 对可见槽位改为「先 `Restore-SlotWindowForAlign`（`IsIconic` → `ShowWindow(SW_RESTORE)` 并轮询确认）→ `Invoke-SingleSlotAlign` 精确矩形 → `Set-SlotWindowAboveBackdrop`（`BringGroupToFront` 把底板精确插到最下方 AI 窗之下，`IsWindowAbove` 复核，未达标重试一次）」。根因是最小化窗口的 `GetWindowRect` 是 -32000 假坐标（直接对齐会把窗口搬到屏幕外），且 `BringGroupToFront` 会过滤 `IsIconic` 窗口导致底板反压在上面；`Resolve-StartupSettlePlan` 现在也把「存活但最小化」的可见窗口纳入认领（`NeedRestore=$true`），日志新增 `[StartupSettle] visible slot=… restored=… aboveBackdrop=…`。
- **启动静默期 15s**（[TaskWatcher.ps1](src/TaskWatcher.ps1)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：新增 `Get-TaskWatcherStartupSilenceSeconds`=15 与 `New-TaskWatcherState -SilenceSeconds`，静默期内只更新 CPU 快照、强制留在 `Idle`，绝不进入 `Busy`、不产生完成事件 / 绿点 / 声音 / 气泡 / Webhook；到期由 `Invoke-TaskWatcherPatrol` 记一次 `[TaskWatcher] startup silence ended after 15s` 后正常监控。默认 `SilenceSeconds=0`，既有行为与用例语义不变。
- **测试**：新增 2 条（最小化可见槽位护航期被复原 + 抬到底板之上 + ≤8px 归位；静默期前 15s 零误报、15s 后正常判定），全量 `71/71`。

### Fixed — 启动乱象：迟到 Electron 窗口浮在桌面中央 / 顶栏显示离线（新增启动护航期）
- **隔离任务提醒巡检**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：`HealthTimer` 首行的 `TaskWatcherTick` 现在包在独立 `try/catch` 里，异常只写 `[TaskWatcher] tick exception: …` 到 `workbench.log`，绝不阻断后续的窗口认领、隐藏与状态刷新（实测：注入必抛的 `TaskWatcherTick` 后，迟到窗口仍在 1px 内归位）。
- **启动护航期（Startup Settle Window，新模块 [StartupGuard.ps1](src/StartupGuard.ps1)）**：首次归位后 12 秒内把 `HealthTimer` 由 `2500ms` 提速到 `600ms`（`Start-StartupSettle` / `Test-StartupSettleActive` / `Stop-StartupSettle`），到期自动恢复 2500ms 并写 `[StartupSettle] done`。
- **迟到窗口立即落地**（`Resolve-StartupSettlePlan` + `Invoke-StartupSettleApply`）：护航期内任一枚举到的新窗口——可见槽位立即 `Invoke-SingleSlotAlign` 归位并刷新顶栏；**模式隐藏槽位**（`5:5` 的 2/3、`1大2` 的 3）立即 `Hide-WindowsVerified` 最小化并计入 `ModeHiddenHwnds`，绝不允许浮在桌面遮挡可见窗口。根因是 `Resolve-SlotHealth` 对模式隐藏槽位显式 `continue` 拒绝认领，启动期迟到窗口恰好落在这些槽位。
- **测试**：新增 2 条（`TaskWatcherTick` 抛异常时仍认领并归位、`Split1x2` 隐藏槽位迟到建窗被认领+最小化+顶栏转在线隐藏），独立进程名探针 exe 规避「底板/顶栏同进程名」抢窗，全量 `69/69`。

### Added — AI 任务完成提示 + 手机 Webhook 推送（新独立模块 `TaskWatcher.ps1`）
- **独立模块**（[TaskWatcher.ps1](src/TaskWatcher.ps1)，新增）：进程活跃采样只走 `[System.Diagnostics.Process]`（单次枚举、按槽位 `ProcessName` 分组、`TotalProcessorTime` 毫秒增量 → 逻辑核占比 %，阈值 `3.0%`，全程无 WMI/CIM）；防误报状态机 `Update-TaskWatcherState` 维护 `Idle → Busy → Done`（连续活跃满 `TaskBusyMinSeconds` 才进 Busy，连续安静满 `TaskIdleConfirmSeconds` 才判完成，完成瞬间该槽位窗口在前台则静默忽略且不亮灯）；`Build-WebhookRequest` 纯函数构造 4 协议请求体（WeCom / ServerChan / PushPlus / CustomJson）；`Send-WebhookNotificationAsync` 用后台 Runspace `BeginInvoke` 发送，超时 `5000ms`，失败只写 `[TaskWatcher]` 日志，绝不阻塞 UI 线程。
- **顶栏挂载**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：既有 2.5s `HealthTimer` 首行调用巡检（`EnableTaskWatcher=false` 立即返回）；完成时按配置亮绿点（胶囊前缀 `●` + 2px `#22C55E` 绿边）/ `SystemSounds.Asterisk` 轻提示音 / 托盘 `ShowBalloonTip` 气泡 / 异步 Webhook 推送；聚焦该槽位窗口或点击该胶囊自动熄灭绿点。
- **设置中心**（[SettingsWindow.ps1](src/SettingsWindow.ps1)）：诊断与维护页新增「任务完成提醒」卡片——总开关 + 4 个提醒方式开关 + 协议四选一（企业微信/Server酱/PushPlus/自定义）+ URL 输入（220ms 防抖落盘）+「发送测试消息」按钮（`已发送` / `请先填写 URL` / `发送失败`）。
- **配置**（[ConfigManager.ps1](src/ConfigManager.ps1)）：新增 `EnableTaskWatcher`、`TaskNotifyBadge`（默认 `true`）、`TaskNotifySound`、`TaskNotifyToast`、`TaskNotifyWebhook`（默认 `false`）、`WebhookProvider`（默认 `WeCom`，未知值回落）、`WebhookUrl`、`TaskBusyMinSeconds`（夹紧 `2..60`）、`TaskIdleConfirmSeconds`（夹紧 `2..30`）；旧配置缺字段平滑回落默认值。
- **测试**：新增 4 条（配置默认值/夹紧/协议归一/旧配置兼容与落盘往返 + 接线断言、状态机 `Idle→短活跃不触发→Busy→Done` 与聚焦防骚扰/未读清除、4 协议 JSON 结构与 URL 校验及异步不阻塞、设置中心开关/URL/测试按钮 STA 实测 + 绿点渲染），全量 `67/67`。

### Changed — 内部标识统一 `Workbench` + 外部展示名可配置（`AppDisplayName`）
- **内部标识统一为纯英文 `Workbench`**：单实例互斥锁 `Local\Workbench_SingleInstance`、唤醒事件 `Local\Workbench_WakeEvent`、C# 命名空间 `Workbench.Native` / `Workbench.Launcher`、`AppUserModelID = Workbench.MasterTopBar`、入口脚本 `Start-Workbench.ps1`、测试文件 `tests/Workbench.Tests.ps1`、构建产物 `Workbench.exe`、临时快捷方式前缀 `wb_launch_*.lnk`（清理逻辑同步）。**外层仓库目录 `AiQuadWorkbench` 未改名**，所有脚本继续基于 `$PSScriptRoot` 相对定位。
- **外部展示名可配置**（[ConfigManager.ps1](src/ConfigManager.ps1)、[SettingsWindow.ps1](src/SettingsWindow.ps1)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)、[StageBackdrop.ps1](src/StageBackdrop.ps1)）：新增 `AppDisplayName`（默认 `工作台`；空字符串/纯空格自动回落）。设置中心「通用 → 名称与标识」新增输入框，220ms 防抖写入 `config.json`，并即时热刷新顶栏左上角标题、设置窗口标题、托盘悬停 `Text`、底板标题与 AUMID 展示名。旧版 `config.json` 缺字段平滑加载。
- **开机自启平滑迁移**（[Toggle-AutoStart.ps1](Toggle-AutoStart.ps1)）：注册表值名改为 `Workbench`；`-Enable`/`-Disable`/`-Status` 均会检测并删除旧的 `AiQuadWorkbench` 值（仅在存在时删除），返回值新增 `LegacyValueNames` / `MigratedFrom`。
- **桌面/开始菜单快捷方式自动迁移**（[WindowController.ps1](src/WindowController.ps1)）：新增 `Update-WorkbenchDesktopShortcut`，把指向旧 `AiQuadWorkbench.exe` 的 `.lnk` 重定向到 `Workbench.exe` 并按当前 `AppDisplayName` 重命名（实测：`AI四宫格工作台.lnk → 工作台.lnk`）。
- **构建与产物流转**：`src/Build-Assets.ps1` 输出 `Workbench.exe`；先构建新产物并通过静态/单测/独立启动冒烟（持有新互斥锁、日志无异常）后，**最后一步**才删除旧 `AiQuadWorkbench.exe`。

### Added — `Split1x2`（5:5）「藏」槽位换入 + 防漏窗
- **5:5 换入逻辑**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：点击 `藏:` 胶囊或按 `Alt+3` / `Alt+4` 时，把该隐藏槽位（2/3）与**当前使用的左/右槽位**互换——`SelectedSlot`/最后活跃窗口在右侧槽位 1 就换入右侧，否则默认左侧槽位 0（`Resolve-SplitHiddenTargetSide`，纯函数）。被换下的窗口先可靠最小化并计入 `ModeHiddenHwnds`；换入窗口恢复/呼叫后按当前 `Split1x2` 的 5:5 矩形（含呼吸缝与 DWM 补偿）精确单格对齐并聚焦，配置顺序与 `config.json` 同步落盘，顶栏 `左:/右:/藏:` 与舞台底板 2 张卡同步刷新；离线时走三段式呼叫后归位。
- **`·藏` 窗口不再漏出**（[WindowController.ps1](src/WindowController.ps1)、[Win32Native.cs](src/Win32Native.cs)）：新增 `Hide-WindowsVerified` + `Win32Api.ForceMinimize`（`ShowWindowAsync` + 校验 + 重试 + 补发 `WM_SYSCOMMAND/SC_MINIMIZE`），只有**真正进入最小化**的窗口才记为隐藏；隐藏失败如实标记 `HideFailed` 并提示，绝不出现「顶栏标 ·藏 却浮在桌面」。所有 `ShowWindow` 同步调用改为 `ShowWindowAsync`，修复了同步 `ShowWindow` 在繁忙 Electron 窗口上**阻塞数分钟**的问题（实测同一换入操作由 226s 降到 735ms）。
- **顶栏标签清理**：`Split1x2` 下不再输出 `藏:DSH·藏` 这类重复后缀。

### Fixed — `✕` 无法退出 / WorkBuddy 不随工作台启动
- **`✕` 退出无条件可达**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：`ExitWorkbench` 改为 `try/finally` 结构——关应用/关设置窗/清理任何一步抛异常都必定执行 `IsExiting=true` + `Window.Close()`；新增**退出看门狗**（1.2s 后若窗口仍可见则 `Application.Shutdown()`，再 2.5s 强制 `Environment.Exit(0)`）；`IsExitingNow` 在 `finally` 复位，失败可重试；`[Exit]` / `[ExitCloseApps]` 全程写 `workbench.log`。
- **关应用阶段有界化**（[WindowController.ps1](src/WindowController.ps1)）：`Stop-WorkbenchApps` 改为**单次窗口快照**（原先每个工具各 `EnumVisibleWindows` 一次，UIA 探测叠加会拖住退出），新增 `-TotalTimeoutMs`（默认 6000）总超时保护。
- **WorkBuddy 无法自动建窗（根因 + 定案配方）**（[WindowController.ps1](src/WindowController.ps1)、[WindowMatcher.ps1](src/WindowMatcher.ps1)、[ConfigManager.ps1](src/ConfigManager.ps1)）：
  - 实测其桌面/开始菜单快捷方式为 `Target=<安装目录>\WorkBuddy.exe`、**Arguments 为空**、**WorkingDirectory=<安装目录>**；缺 `WorkingDirectory` 时直接跑 exe 会秒退不建窗；而带 `--force-device-scale-factor=1.0` 以 ShellExecute 启动才能既建窗又可塞进单格（801×601 → 进格 1270×767）。
  - 新增 `WorkingDirectory` 与 `LaunchViaShortcut` 两个配置字段；`Start-PlannedProcess` 支持工作目录，并新增 `New-ToolLaunchShortcut` / `Invoke-ToolShellLaunch`：**生成带参数与工作目录的临时 .lnk，用 `explorer.exe` 启动**（等价双击，可绕过客户端被强杀后的秒退态，同时携带缩放参数）。WorkBuddy 走该路径，2 秒内建窗。
  - 保留 `.lnk` 兜底（`Get-ToolShortcutPath` + `Invoke-ToolShortcutLaunch`）与认领后的 `[Oversize]` 缩放自愈；`[Claim]` / `[ShortcutFallback]` / `[ShellLaunch]` / `[Oversize]` 全部落日志。

### Fixed — 2×2 被单窗最小尺寸扭曲 / 底边贴到任务栏 / DSH 不认领
- **Grid2x2 严格对称，禁止按 MinSize 移动十字线**（[LayoutEngine.ps1](src/LayoutEngine.ps1)、[WindowController.ps1](src/WindowController.ps1)）：`Resolve-ZeroOverlapLayoutRects` 改为**逐格可行性**判定（某窗最小尺寸超出自己那一格即 `FeasibleZeroOverlap=False` 并写明「槽位N 最小尺寸 XxY 超出该格 AxB」），可用矩形一律返回标准对称几何；`WindowController` 在 Grid2x2 下不再二次搬窗，`align_last.log` 新增 `Min=` / `Oversize=` 字段记录真实最小尺寸。
- **未按配置缩放运行的客户端自动自愈**（[WindowController.ps1](src/WindowController.ps1)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：新增 `Test-ToolNeedsScaleRepair`（配置要求 `--force-device-scale-factor` 但主进程未带该参数）与 `Invoke-ToolScaleRepair`（后台按配置参数重开，**dsh 会话宿主永不自动重启**），检测到 `Oversize` 时一次性修复并自动重对齐。本轮实测 WorkBuddy 以 175% 启动导致最小尺寸 1400x1050 > 1270x767。
- **单槽补拉卡住导致巡检失效**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：新增启动看门狗，`IsLaunchingSlot` 卡住超过 30s 强制复位并清理舞台「呼叫中」，认领成功写 `[Claim]` 日志。
- **Electron 无标题主窗口漏认领**（[WindowMatcher.ps1](src/WindowMatcher.ps1)）：标题为空但进程名命中且尺寸 ≥400x300、未最小化时仍认领，覆盖启动/恢复初期尚无标题的 DSH 主窗口。

### Fixed — 迟到窗口不被认领 + 顶栏与底板状态分裂
- **离线槽位 2.5s 自动认领迟到窗口**（[WindowController.ps1](src/WindowController.ps1)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：新增 `Resolve-SlotHealth`（唯一健康真相源：失效绑定立即离线 + `Select-ToolWindow` 认领真实健康主窗口 + 跳过当前模式隐藏位）与 `HealthTimer` 两趟巡检（先失活判定、再认领）。认领后立即 `Invoke-SingleSlotAlign` 归位（呼吸缝 / 圆角 / 拖动锁定策略 / 底板 Z 轴），并同步顶栏胶囊、舞台底板与 `ManagedHwnds`/Alt-Tab 集合；**按住左键不抢窗**，槽位失活后 **2.5s 冷却**内不误认领残留窗。
- **顶栏在线 / 底板离线状态分裂**（[StageBackdrop.ps1](src/StageBackdrop.ps1)）：舞台座位卡新增 `Online` 标记，与顶栏共用 `SlotOffline`；在线显示「窗口已归位」、离线显示「已离开通话 / 点击呼叫接入」，彻底消除「顶栏亮在线、格子露出已离开通话卡片」的分裂态。
- **进程名规范化匹配**（[WindowMatcher.ps1](src/WindowMatcher.ps1)）：`Select-ToolWindow` 除精确比较外，再按去掉空格/连字符/下划线/点的规范名匹配（`DeepSeek Harness` ↔ `DeepSeekHarness` ↔ `deepseek-harness`），避免因可执行体命名差异漏认主窗口。

### Fixed — DSH 长时间「接入中」与启动瞬间窗口乱跳
- **迟到窗口永不归位（核心）**（[WindowController.ps1](src/WindowController.ps1)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：Electron 客户端（DSH 冷启动约 8s+）常晚于 `Wait-ToolWindowsReady(8s)` 才建窗，旧逻辑只在启动那一刻对齐一次，之后**没有「离线→在线」再探测**，于是窗口停在屏幕中间、舞台卡一直「正在呼叫接入…」。新增 `Sync-SlotPresenceFromWindows`（纯逻辑，跳过当前模式隐藏槽位、只认真实健康窗口）与 `StartPresenceWatch`（`18 × 700ms`），迟到窗口上线后自动落格、清 `CallingSlot`、状态条转在线；单槽上线只做**单格补偿**，不整体重排。
- **启动瞬间 UI 冻结与窗口乱飞**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：`AutoLaunchOnStart` 原先在 UI 线程同步调用 `Invoke-WorkbenchAlign -LaunchMissing`（内部 `Wait-ToolWindowsReady` 最多阻塞 8s），期间顶栏无响应、窗口反复被摆位。改为**非阻塞预启动**（`Get-LaunchPlan` + `Start-PlannedProcess`，只发起不等待）→ **单次**全窗对齐 → 交棒 presence watch；开机自启时把「首次对齐」合并进这一趟，避免启动瞬间连做两次全窗重排；`SettleWatch` 补偿容差由 `4px` 放宽到 `24px`，消除微抖式反复移动。
- **刚启动的客户端被误当幽灵进程杀掉**（[WindowController.ps1](src/WindowController.ps1)）：新增 `Test-ProcessOlderThan` 与 `Invoke-GhostProcessCleanup -MinProcessAgeSeconds 20`（默认值），运行不足 20s 的实例一律跳过（含 `[GhostCleanupSkip] reason=tooYoung` 日志），杜绝「DSH 还在启动 → 被判幽灵 → 被杀 → 再冷启动」的循环。

### Added — 「退出即关闭全部应用」开关
- **`ExitCloseApps` 配置项（默认 `false`）**（[ConfigManager.ps1](src/ConfigManager.ps1)、[config.json](config.json)）：开启后退出工作台会同时结束 4 个 AI 应用；默认保持旧行为（退出绝不关闭 AI 软件）。
- **`Stop-WorkbenchApps` 退出流程**（[WindowController.ps1](src/WindowController.ps1)）：先对匹配窗口投递 `WM_CLOSE` 走应用自身退出（保存会话、释放单实例锁），等待 `800ms` 后仅对独立客户端（`Antigravity` / `DeepSeek Harness` / `WorkBuddy`）按进程名 + `ExePath` 兜底强制结束；共享浏览器（`msedge`/`chrome`/…）、`explorer` 与 `powershell` 永不强制结束。窗口关闭前新增**进程身份校验**，避免按标题启发式误伤其他应用窗口。
- **统一退出入口**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：顶栏 `✕`（`ExitAndRestore`）与托盘「退出总控条」共用 `ExitWorkbench`，带重入保护与 `workbench.log` 记录。
- **设置中心开关**（[SettingsWindow.ps1](src/SettingsWindow.ps1)）：`通用 → 启动与关闭行为 → 退出时同时关闭 4 个 AI`，即时防抖落盘并参与「恢复默认」。
- **`Win32Api.PostCloseMessage`**（[Win32Native.cs](src/Win32Native.cs)）：公开的 `WM_CLOSE` 投递入口，便于 PowerShell 侧安全触发目标应用退出。

### Added — 「⚙ 设置中心」（仿 Antigravity 风格）
- **全新独立设置中心窗口**（[SettingsWindow.ps1](src/SettingsWindow.ps1)）：无边框深色圆角 WPF 窗口（`820×580` DIP，居中弹出、可拖动标题栏、`Esc` 关闭、单实例复用不重复弹窗），左栏 `185px` 深色导航（含实时搜索框，即时筛选并高亮右侧设置项），右栏为分组圆角卡片 + 分段胶囊 + 蓝色滑块 + 右上角 `恢复默认`；所有改动所见即所得热生效并防抖（220ms）写入 `config.json`。
- **左侧 5 个真实联动分页**：`通用`（3 张布局场景大卡片即时切布局 / 启动自动补拉 / 开机等待代理自启真实读写 `Toggle-AutoStart.ps1` / 顶栏 `✕` 行为）、`布局与窗口`（拖动策略、圆角风格、联动开关、AI 窗单按 `Alt+Tab`、呼吸缝 `0~20px`、舞台边距 `0~20px`、主窗占比 `50%~70%` 三组实时滑块）、`外观与舞台`（6 套皮肤色板 + 聚焦外框高亮 / 顶栏精简开关 + 4 槽位头像可视化更换/恢复/打开目录）、`快捷键与隐私`（只读热键看板含冲突回退标记 + IP 打码四档）、`诊断与维护`（PID/模式/4 槽位在线状态与 HWND 实时表 + 重开 DSH/WB、打开日志、打开配置、一键紧急还原）。
- **6 套内置皮肤主题**（[ThemePresets.ps1](src/ThemePresets.ps1)）：`DeepCharcoal`、`TokyoNight`、`WarmDark`、`OledBlack`、`CyberPurple`、`FogBlue`，切换时同步刷新顶栏背景/强调色、设置窗自身配色与 `StageBackdrop` 舞台底板（新增 `Apply-StageTheme`）。
- **Win11 底层能力补齐**（[Win32Native.cs](src/Win32Native.cs)）：新增 `SetWindowCornerPreference`（`DWMWA_WINDOW_CORNER_PREFERENCE=33`）与 `SetWindowBorderColor`（`DWMWA_BORDER_COLOR=34`）、`HexColorToColorRef`/`MakeColorRef`/`DwmColorDefault`，按 `WindowCornerMode` 实时应用圆角、按 `ActiveBorderGlow` 仅给当前聚焦的受管 AI 窗亮起主题强调色外框，退出与 [Restore-AiWindows.ps1](Restore-AiWindows.ps1) 统一恢复 `0xFFFFFFFF` 默认边框与 `0` 默认圆角。
- **设置窗焦点白名单**：`ForegroundLinkController` 新增 `SetSettingsWindow`/`ClearSettingsWindow`/`SettingsWindowHwnd`，把设置窗注册为工作台自有窗口，点击设置窗内部控件不再被判定为“切到外部软件”而收起底板与四个 AI 窗；同时新增 `ActiveAiWindowChanged` 事件驱动外框高亮。
- **舞台头像热插拔增强**（[StageBackdrop.ps1](src/StageBackdrop.ps1)）：新增 `Apply-StageTheme`、`Reload-StageAvatars` 与统一调色板（`New-StageThemePalette`），换肤或更换头像图片后即时无闪烁刷新。

### Added — 配置与策略
- **7 个新配置字段**（[ConfigManager.ps1](src/ConfigManager.ps1)、[config.json](config.json)）：`ThemeName`、`WindowCornerMode`、`DragLockPolicy`、`ActiveBorderGlow`、`IpPrivacyMode`、`TopBarDeclutter`、`CloseAction`，全部带默认值并兼容旧 `config.json` 平滑升级。
- **`DragLockPolicy` 三档拖动策略**：`Resolve-DragLockState`（锁定/换位判定）与 `Resolve-WindowMoveAction -DragLockPolicy`（`SnapBack` / `SwapSlots`）联动，支持 `仅 1大2 换位`、`全部锁定`、`自由拖动`。
- **`IpPrivacyMode` 四档打码**：新增 `Format-IpPrivacyText`（`Full` / `Masked → 203.0.*.*` / `DotOnly → ●` / `Hidden`），顶栏 `PG:` 文本实时按档位格式化。
- **顶栏精简模式**：`TopBarDeclutter = $true` 时隐藏 `联动` / `单AltTab` / `重开DSH/WB` 三个低频按钮，关闭后恢复显示；顶栏右侧新增 `⚙` 设置入口。

### Changed
- **「1大3」全面重构升级为「1大2（`Focus1Plus2`）」**（[ConfigManager.ps1](src/ConfigManager.ps1)、[LayoutEngine.ps1](src/LayoutEngine.ps1)、[StageBackdrop.ps1](src/StageBackdrop.ps1)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：左侧 1 个大主窗 + 右侧上下 50/50 两个副窗，第 4 槽位自动最小化为`·替补`并支持顶栏点选互换或 `Alt+4` 快捷替换右下格上场；旧配置 `Focus1Plus3` 加载时自动平滑迁移为 `Focus1Plus2`；`StageBackdrop` 底板在 `Focus1Plus2` 下同步仅渲染 3 张座位卡。
- **锁定模式双层实时防拖动与缩放**（[Win32Native.cs](src/Win32Native.cs)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)、[Restore-AiWindows.ps1](Restore-AiWindows.ps1)）：新增 `SetWindowMoveResizeLocked`（系统菜单禁用 `SC_MOVE`/`SC_SIZE`/`SC_MAXIMIZE`）与 `EVENT_SYSTEM_MOVESIZESTART` (`WM_CANCELMODE`) 起手秒断，在 `Grid2x2`/`Split1x2`/`Zoom` 彻底禁止拖动与缩放；`Focus1Plus2` 放开 `SC_MOVE` 以便拖拽换位；工作台退出或运行 `Restore-AiWindows.ps1` 时 100% 恢复窗口系统菜单能力。

### Added
- **深色“视频通话舞台”底板与居中圆形拟人头像座位卡**（[StageBackdrop.ps1](src/StageBackdrop.ps1)、[assets/avatars/README.txt](assets/avatars/README.txt)）：在顶栏下方铺设防误激活（`WS_EX_NOACTIVATE` + `WS_EX_TOOLWINDOW` + `WM_MOUSEACTIVATE=MA_NOACTIVATE`）深色底板 `#0D1017`，与当前布局（`2×2`、`1大3`、`Split1x2`、`Alt+Q` 全屏）1:1 坐标同步渲染圆角座位卡与居中圆形头像，支持 `assets/avatars/` 热替换（`OnLoad` 不锁文件）与点击呼叫。
- **均匀呼吸缝配置**（[ConfigManager.ps1](src/ConfigManager.ps1)、[LayoutEngine.ps1](src/LayoutEngine.ps1)、[config.json](config.json)）：新增 `PaneGapPx`（默认 `8`）与 `StagePaddingPx`（默认 `6`），全布局及全屏模式均按呼吸缝计算矩形且保持零重叠。
- **三段式智能呼叫与幽灵进程安全清锁**（[WindowController.ps1](src/WindowController.ps1)）：新增 `Invoke-SmartSlotCall`、`Test-CanCleanupGhostProcess` 与 `Invoke-GhostProcessCleanup`，唤醒超时后仅对独立客户端（`dsh`/`workbuddy`）清理占用单实例锁的残留进程并冷启动归位，严禁触碰共享浏览器及 `antigravity`。

### Changed
- **恢复 Win11 原生圆角**（[Win32Native.cs](src/Win32Native.cs)）：取消 `DWMWCP_DONOTROUND=1` 强制切角，恢复默认圆角（`0`）。
- **收紧在席判定与空窗过滤**（[Win32Native.cs](src/Win32Native.cs)）：新增 `IsWindowHealthyPresent` 与 `IsHungAppWindow` 检查，要求 `IsWindow && IsWindowVisible && !IsIconic && !IsWindowCloaked && !IsHungAppWindow && Width>=120 && Height>=120`，`EnumVisibleWindows` 同步过滤 `GW_OWNER != 0` 与零/极小空窗；`HealthTimer` 离线时同步更新顶栏计数与底板卡片。

### Fixed
- **点 `×` 隐藏后重呼呈静态截图假死**（[WindowController.ps1](src/WindowController.ps1)、[Win32Native.cs](src/Win32Native.cs)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：禁止对用户手动 `×` 隐藏的离线句柄直接调用裸 `ShowWindow(SW_SHOW)`，重构为「原生单实例唤醒 -> `SendMessageTimeout(WM_NULL, SMTO_ABORTIFHUNG)` 活性探针 + `RedrawWindow` 强刷 -> 独立客户端清锁冷启动」闭环。
- **单窗呼叫尺寸错位与启动后异步覆盖**（[WindowController.ps1](src/WindowController.ps1)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：新增 `Invoke-SingleSlotAlign` 与 `Settle Watch` 多阶段二次校准（`300/800/1500/2500ms`），实时按当前带呼吸缝布局与 DWM 补偿重对齐，防止 Electron/Chromium 异步恢复旧尺寸。
- **锁定非 `1大3` 模式窗口移动并完善 `1大3` 拖拽换位**（[Win32Native.cs](src/Win32Native.cs)、[LayoutEngine.ps1](src/LayoutEngine.ps1)、[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：通过 `EVENT_SYSTEM_MOVESIZEEND` 监听窗口拖拽结束事件；`Grid2x2` / `Split1x2` / `Zoom` 模式下拖偏自动弹回原槽位并禁用胶囊换位，仅 `Focus1Plus3` 支持拖拽跨格换位与同步刷新顶栏/底板头像卡。
- **全局热键 `无法对 Null 数组进行索引` 异常**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：修复 `Add_SourceInitialized` 内部 `$hook` 嵌套 `.GetNewClosure()` 未直接绑定外层局部变量导致 `WM_HOTKEY (0x0312)` 回调中 `$state` 为 `$null` 的问题；在 `$hook` 内绑定即时局部变量并加入空值/越界防御与异常日志记录。
- **严格模式空数组下标与 `.Count` 防御**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)、[LayoutEngine.ps1](src/LayoutEngine.ps1)、[WindowController.ps1](src/WindowController.ps1)）：修复 `if (...) { @(...) } else { @() }` 退化为 `AutomationNull` 导致 `.Count` 报错的问题，统一使用 `@(if (...) { ... })` 与前置越界检查。
- **P/Invoke 可见性**：将 `Win32Api.IsIconic` 暴露为 `public static extern`（[Win32Native.cs](src/Win32Native.cs)），供 PowerShell 侧直接判断窗口最小化状态。
- **Pester 回归覆盖**（[AiQuadWorkbench.Tests.ps1](tests/AiQuadWorkbench.Tests.ps1)）：新增 `$null`/空 `MinSizes` 与 `Rects` 防御测试及 `WM_HOTKEY (9003/9010/9999)` + 越界/未初始化槽位数组 STA 回归测试。

## [1.4.0] - 2026-11-27

### Added
- **原生 WinExe 外壳与专属图标**：新增 [Launcher.cs](src/Launcher.cs) 与 [Build-Assets.ps1](src/Build-Assets.ps1)，生成 `16/32/48/256px` [workbench.ico](assets/workbench.ico) 并编译 [AiQuadWorkbench.exe](AiQuadWorkbench.exe)，统一绑定 `AppUserModelID = "AiQuadWorkbench.MasterTopBar"` 与桌面快捷方式。
- **单按 `Alt+Tab` 直接切出**：在 `ForegroundLinkController` 新增 `EvaluateSingleAltTabDirectExit`、`SuppressDirectExitBriefly` 与 `DirectAltTabExitCount`，支持从受管 AI 窗按一次 `Alt+Tab` 直接切回外部窗口。
- **高频快捷键与 `Split1x2` 双开模式**：新增单格全屏（`Alt+Q` / 双击胶囊 / `BtnExitZoom`）、槽位直达聚焦（`Alt+1..4`）、双开 5:5 模式（`Split1x2`）及 2.5s 离线置灰单击单独补拉。
- **启动自动补拉与开机代理等待脚本**：新增 `AutoLaunchOnStart` 配置项、[Start-OnLogonWaitProxy.ps1](Start-OnLogonWaitProxy.ps1) 与 [Toggle-AutoStart.ps1](Toggle-AutoStart.ps1)（默认关闭）。

### Changed
- **26 DIP 瘦身顶栏与视觉无缝化**：顶栏高度由 `32 DIP` 缩减至 `26 DIP`，按钮文案紧凑化并将说明收敛至 `ToolTip`；新增 `NudgeBottomEdgeTo` 底部微缝补偿及 `DWMWCP_DONOTROUND=1` 直角切角（退出/还原时恢复为 `0`）。

## [1.3.0] - 2026-11-27

### Added
- **非置顶让位与无缝纯色底板**：取消顶栏永久置顶，切去外部最大化软件时自然让位；新增顶栏下方纯色 `BackdropWindow`（从 `WorkArea.Top + BarHeight` 起铺），遮盖窗口间隙与圆角露底。
- **80ms Z 轴补抬巡检**：在 `VerifyZOrderNow` 中将 `topBarHwnd` 与 `backdropHwnd` 纳入快速切屏防掉队检查。

## [1.2.0] - 2026-11-27

### Fixed
- **单窗 Alt+Tab 整体防掉窗**：废除不可靠的异步链式 `hWndInsertAfter`，改用同步 `HWND_TOP`（必要时瞬时 `HWND_TOPMOST -> HWND_NOTOPMOST` 破除外部窗遮挡），从外部切回工作台时豁免 150ms 防抖。
- **WorkBuddy 匹配与紧凑重启修复**：过滤 WorkBuddy 悬浮宠物/小组件窗口，精准匹配主聊天窗口并确保 `--force-device-scale-factor=1.0` 生效；过滤普通多标签 Edge 窗口，仅匹配 Google Gemini PWA/应用窗口。

## [1.0.0] - 2026-11-27

### Added
- **「伪单窗联动」基础架构**：四个 AI 窗口保持原生独立顶级窗口，通过顶部总控条、`ForegroundLinkController`（`EVENT_SYSTEM_FOREGROUND` 钩子）、`AltTabStyleManager`（单窗任务栏聚合 + `exstyle_backup.json` 备份还原）、`Grid2x2` / `Focus1Plus3` 零重叠动态让位布局引擎及 `ProxyGate` 安全启动守护组成完整工作台。

---

# 历史归档（v1.0.0 之前的迭代记录，保留原文以备追溯）
### Added — 原生编译缓存 / 唤醒自动归位 / 日志轮转（3 项可开关性能优化）
- **Win32Native 哈希缓存**（[WindowController.ps1](src/WindowController.ps1)）：新增 `Import-WorkbenchNativeApi`，按 `src/Win32Native.cs` 的 SHA-256 前 12 位缓存 `cache/Win32Native.<hash12>.dll`；命中直接 `Add-Type -Path` 跳过现场编译（实测冷启动 319ms → 命中 51ms），源码变更自动重建并清理旧哈希 dll，缓存损坏/被占用则回退内存编译（`[NativeCache] HIT/MISS/memory-fallback` 落日志）。`cache/` 已加入 `.gitignore`。
- **唤醒/解锁/切屏自动归位**（[MasterTopBarUI.ps1](src/MasterTopBarUI.ps1)）：注册 `Microsoft.Win32.SystemEvents` 的 `PowerModeChanged(Resume)`、`SessionSwitch(SessionUnlock)`、`DisplaySettingsChanged`，回调经 `Dispatcher.BeginInvoke` 切回 UI 线程并重置 **1500ms 一次性防抖**；触发前校验 `AutoAlignOnWake`、非退出/收起态、未按住鼠标左键，执行静默 `ApplyAlignAndLink` 并写 `[AutoWakeAlign]` 日志；`✕` 退出与窗口 `Closed` 时注销全部静态事件。
- **日志自动轮转**（[LogManager.ps1](src/LogManager.ps1)）：`Invoke-WorkbenchLogRotation` 在超过 `LogMaxSizeMB` 时把 `<name>.log` 轮转为 `<name>.1.log`（仅保留 1 份），`workbench.log` 每 20 次写入节流检查、`align_last.log` 每次写入前检查；全程 `try/catch`，占用即跳过。
- **设置中心**（[SettingsWindow.ps1](src/SettingsWindow.ps1)）：诊断与维护页顶部新增「性能与自动维护」卡片，含 3 个开关（原生组件编译缓存 / 唤醒与切屏自动归位 / 日志自动轮转），切换即落盘并同步运行时 `$state.Config`。
- **配置**（[ConfigManager.ps1](src/ConfigManager.ps1)）：新增 `EnableNativeDllCache`、`AutoAlignOnWake`、`EnableLogRotation`（默认 `true`）与 `LogMaxSizeMB`（默认 `2`，限制 `1..20`），旧配置缺字段平滑兼容。
- **测试**：新增 4 条（配置默认/自定义/越界回落/旧配置兼容 + 设置接线、缓存 MISS→HIT→损坏回退→源码变更、日志轮转与开关、诊断页开关联动持久化），全量 `63/63`。
### Fixed — 桌面快捷方式迁移到「真实桌面」（OneDrive/公共桌面兼容）
- **真实桌面解析**（[ShortcutManager.ps1](src/ShortcutManager.ps1)）：新增 `Get-WorkbenchDesktopPaths`，以 `[Environment]::GetFolderPath('Desktop')` 为首选，并覆盖 `%USERPROFILE%\Desktop`、OneDrive 桌面（`Desktop`/`桌面`）、`Public\Desktop`，去重保序。
- **旧 lnk 清理 + 新 lnk 确保**：`Update-WorkbenchDesktopShortcut` 重写为「先清理、后确保」——删除指向旧 `AiQuadWorkbench.exe` 或目标已失效的本项目 `.lnk`（用户桌面/OneDrive/公共桌面全覆盖），再在真实桌面确保 `<AppDisplayName>.lnk` 存在且 `TargetPath=Workbench.exe`、`WorkingDirectory=项目根`、`IconLocation=Workbench.exe,0`；返回 `DesktopPath/Shortcut/Exists/Created/Retargeted/Removed/Final` 供日志与测试断言。
- **资源管理器缓存驱逐**：新增 `Invoke-ShellNotify`（`SHChangeNotify` 更新/删除条目 + `AssocChanged` + `ie4uinit.exe -show` + 向桌面 `SHELLDLL_DefView` 发 `0x7103` 刷新），修复「文件已重命名但桌面仍显示旧图标/旧名字」的幽灵条目。
- **构建脚本联动**（[Build-Assets.ps1](src/Build-Assets.ps1)）：编译 `Workbench.exe` 后自动执行一次桌面快捷方式确保并打印结果。
- **测试**：新增 2 条（真实桌面路径优先级/去重/含公共桌面；沙箱内旧 lnk 清理 + 新 lnk 的 Target/WorkingDir/Icon 断言），全量 `59/59` 通过。
