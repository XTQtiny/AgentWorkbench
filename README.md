# Agent工作台（Agent Workbench）

> 把任意几个 AI 客户端（桌面软件或网页 AI）**一格一个**地摆进同一块屏幕，配一个可随时点选的顶栏：一键聚焦、一键归位、一键收起，任务跑完还会提醒你。
> 纯 PowerShell + WPF 实现，单文件脚本启动，不装运行时、不改系统、不劫持任何应用。

**它不是"AI 聊天客户端"，而是一个窗口编排器**：你继续用自己习惯的 Antigravity / Gemini / DSH / WorkBuddy / 甚至任意网页 AI，工作台只负责把它们摆整齐、看住它们、并在它们跑完活时通知你。

![顶栏与多格布局](docs/screenshots/topbar.png)

---

## 核心特性

- **4 种布局随意切换**：`1×2` 左右双开、`1+2` 左主右副、`1×3` 三竖列、`2×2` 四宫格；每种布局都能在设置里**独立开关**，顶栏循环切换时只会在你启用的布局里轮转。
- **槽位独立启停**：任意槽位可单独停用——停用后不拉起、不护航、不监控，顶栏胶囊自动隐藏，退出时也保留其进程。
- **任意桌面软件 / 任意网页 AI / 外部启动器**：槽位不绑定具体产品。桌面软件按 exe/进程名/窗口类名/标题关键词认领（支持如 Codex++ 等外部启动器）；网页 AI 用**独立隔离的 Edge 实例**（`--app=<Url> --user-data-dir=<专属目录>`）拉起，与你的日常浏览器进程完全分家；**每个网页槽位各自一套 `edge-slot-<id>-profile`**，多槽并存也不串号。
- **一键抓取当前窗口**：打开目标软件 → 设置页点「抓取当前窗口」→ 在下拉框里选中它 → 程序路径/工作目录/进程名/窗口类名/标题关键词自动回填，点「应用」即生效，**全程不用改 JSON**。
- **快捷键**：`Alt+Q` 单格全屏、`Alt+1~4` 聚焦对应槽位、`Alt+Shift+1~4` 聚焦并把剪贴板文字粘进去（只粘贴不发送）、`Ctrl+Alt+Space` 全部收起/还原。
- **启动护航 + 抗回弹**：启动后 45s 护航期（600ms 巡检）认领迟到窗口；新窗口落位后 3s 内按 DWM 帧矩形纠偏（阈值 8px，鼠标拖拽时绝不插手）；6s 后仍未建窗的残留进程按自身配置自愈重拉。
- **三态任务提醒 + 动态收件箱**：结合进程树采样与 Antigravity / DSH / Codex 三大原生会话追踪，区分 **忙碌中 / 橙色 `?` 等你确认 / 绿色 `●` 已完成**；顶栏 Hover 与「通知」动态收件箱默认展示清洗后的本地摘要预览，支持单条未读切换、一键跳转聚焦、标为未读（稍后处理）与单槽临时静音；手机 Webhook 默认脱敏不外发回复正文（可在设置页按需开启）。
- **多布局 / 多主题 / 顶栏精简 / IP 打码**：6 套深色主题、舞台底板拟人头像、顶栏低频按钮收纳、代理出口 IP 四档脱敏显示。

![设置中心 · 槽位软件配置](docs/screenshots/settings-slots.png)

> 截图占位：把打码后的实机截图放到 `docs/screenshots/`（见该目录 README），文件名与上面引用一致即可。

---

## 环境要求

| 项 | 要求 |
|---|---|
| 系统 | Windows 10 / 11（依赖 DWM 圆角与 `MoveWindow` 精确落位，Win11 体验最佳） |
| 运行时 | 系统自带 **Windows PowerShell 5.1**（`powershell.exe`，无需 PowerShell 7） |
| 依赖 | 无需安装任何模块；原生调用通过随仓 `src/Win32Native.cs` 首次运行时编译缓存 |
| 可选 | Microsoft Edge（使用「独立网页应用」槽位时）；ProxyGate（仅当你需要代理启动 Antigravity 时） |

---

## 快速开始

```powershell
# 1) 取到本地（任意目录）
git clone https://github.com/XTQtiny/AgentWorkbench.git AgentWorkbench
cd AgentWorkbench

# 2) 启动（隐藏控制台窗口）
.\Launch-Hidden.vbs
#    或前台运行便于看日志：
powershell -NoProfile -ExecutionPolicy Bypass -STA -File .\Start-Workbench.ps1
```

**第一次启动会发生什么**

1. 自动在仓库根目录生成 `config.json`（默认值来自 `src/ConfigManager.ps1`，可参考 `config.example.json`）。
2. 默认槽位里若某程序路径在你机器上不存在，**不会弹错误框、不会中断启动**：该槽位显示为离线，顶栏状态栏提示「未就绪：N 个槽位的程序路径未配置」，并引导你去设置页替换。
3. 顶栏、底板、托盘图标出现；`Alt+1~4` 等快捷键完成注册（被占用时会回退并在设置页「已注册快捷键」里标注冲突）。

**第 3 步：把你自己的 AI 摆进去**

顶栏右上角 `⚙` →「槽位软件配置」：

- **桌面软件**：选槽位 → 应用类型选「桌面软件」→ 点「抓取当前窗口」选中目标窗口（或点「浏览…」选 `.exe` / `.lnk`）→ 检查显示名 →「应用此槽位修改」。
- **网页 AI（WebApp）**：选槽位 → 应用类型选「独立网页应用」→ 填显示名与 `https://…` 网址 →「应用此槽位修改」。工作台会用**该槽位专属数据目录**（`%LOCALAPPDATA%\WorkbenchData\edge-slot-<id>-profile`）拉起 Edge 应用窗口；首次需要在该窗口里登录一次，之后登录态独立保存，不会和日常浏览器互相污染。
- 保存后顶栏胶囊名称与 ToolTip 立即热刷新；**正在运行的旧软件不会被强杀**，下次重开或点离线胶囊时才按新配置拉起。

---

## 快捷键速查

| 快捷键 | 作用 |
|---|---|
| `Alt+Q` | 当前聚焦的 AI 窗口单格全屏 / 退出全屏 |
| `Alt+1` `Alt+2` `Alt+3` `Alt+4` | 聚焦第 1~4 格（`1+2` 模式下 `Alt+4` 把替补格换上场） |
| `Alt+Shift+1~4` | 聚焦第 N 格并粘贴剪贴板文字（只粘贴，绝不自动回车） |
| `Ctrl+Alt+Space` | 整组收起 / 还原 |
| `Alt+\`` | 工作台内 ⇄ 外部窗口互切 |

顶栏胶囊：单击（`1+2` 模式）选中互换 / 双击全屏 / 右键菜单「重启此应用 / 关闭此应用 / 标为未读（稍后处理）/ 临时静音此槽位 / 升为主格」。

---

## 配置与文档

- `config.example.json`：**脱敏后的完整配置模板**（字段含义见注释式说明文档），可直接复制为 `config.json` 再改。
- `使用说明书.md`：逐项图文说明（布局、槽位、快捷键、任务提醒、诊断、故障排查）。**强烈建议先读第 2 章「槽位与设置中心」**。
- `config.json` 不会被提交（见 `.gitignore`），里面保存的是**你这台机器**的程序路径与代理设置。

设置页还提供：布局启用开关、槽位启停、拖动策略、窗口圆角、联动置顶、单 Alt+Tab、舞台边距与呼吸缝、主题皮肤、舞台头像、快捷键只读表、IP 打码、性能与维护（原生缓存 / 唤醒归位 / 日志轮转）、诊断实时状态、使用说明书与日志目录快捷入口。

---

## 已知边界

1. **Windows 11 商店版「单进程多标签」应用**（如新版记事本）：这类应用会忽略后台关闭请求，并在重启时恢复上一次的标签/窗口（共享会话）。若把它放进槽位，请在「槽位软件配置」里**取消勾选「退出跟随关闭」**（`CloseOnExit = false`），避免退出工作台时关不掉它、或连带影响你在该应用里打开的其他窗口。
2. **打包好的 `Workbench.exe`（若你自行构建/分发）**：首次运行可能被安全软件拦一下，属正常现象。核验方式：
   - 用 `Get-FileHash .\Workbench.exe -Algorithm SHA256` 与发布页给出的 SHA256 对比；
   - 或干脆不用预编译产物，直接 `src/Build-Assets.ps1` 在本机由源码构建（脚本会调用系统 `csc.exe`，产物与你本机一致）。
3. **ProxyGate 是需要你自备的可选组件**：默认关闭（`UseProxyGate=false`）。只有当你希望 Antigravity 走代理启动时，才需要把 `ProxyGate.ScriptPath` 指向自己的脚本，并把 `ProxyGate.ProxyPort` 改成本机代理端口（示例值 `7890`，请按实际代理软件修改）。
4. **多显示器 / 混合 DPI**：布局以主显示器工作区为基准计算，缩放 100%~200% 已适配；跨屏拖动会按拖拽策略吸回。
5. **管理权限**：工作台本身不需要管理员权限；若目标 AI 以管理员运行，普通权限的工作台可能无法移动其窗口（Windows 的 UIPI 限制），此时请让两者权限一致。

---

## 项目结构

```
AgentWorkbench/
├─ Start-Workbench.ps1        # 入口（自动切 STA + 单实例互斥）
├─ Launch-Hidden.vbs          # 隐藏控制台启动（可做桌面/开机自启）
├─ src/
│  ├─ MasterTopBarUI.ps1      # 顶栏 / 托盘 / 快捷键 / 护航 / 自愈
│  ├─ SettingsWindow.ps1      # ⚙ 设置中心（纯 WPF 代码构建）
│  ├─ WindowController.ps1    # 启动、认领、对齐、关闭、隔离清理
│  ├─ WindowMatcher.ps1       # 窗口匹配与启动计划（隔离目录判定在此）
│  ├─ LayoutEngine.ps1        # 4 种布局的矩形计算
│  ├─ ConfigManager.ps1       # 配置默认值 / 合并 / 原子保存
│  ├─ TaskWatcher.ps1         # 三态任务追踪（进程树 + 原生会话）、摘要预览与通知收件箱
│  ├─ StageBackdrop.ps1       # 舞台底板与拟人头像
│  ├─ StartupGuard.ps1        # 启动护航与补拉决策
│  ├─ Win32Native.cs          # 原生调用（首次运行编译缓存）
│  └─ Build-Assets.ps1        # 生成 Workbench.exe / 图标
├─ tests/Workbench.Tests.ps1  # Pester 回归（212 条）
├─ config.example.json        # 脱敏配置模板
├─ 使用说明书.md              # 完整中文手册
├─ CHANGELOG.md               # 变更记录
└─ docs/screenshots/          # 截图占位目录
```

---

## 开发与测试

```powershell
# 全量回归（Pester 3.4+，212 条）
Invoke-Pester .\tests\Workbench.Tests.ps1

# 构建 Workbench.exe / 图标资源（可选）
powershell -NoProfile -ExecutionPolicy Bypass -File .\src\Build-Assets.ps1
```

- 测试覆盖：布局几何、配置合并/迁移、窗口匹配（含多 WebApp 隔离目录红线）、启动计划、护航补拉、退出流程、任务提醒、设置页真控件（STA）、顶栏胶囊收敛等。
- 源码约定：`.ps1` 一律 UTF-8 BOM + LF；不新增内联 `Add-Type`/P/Invoke（原生调用统一走 `src/Win32Native.cs`）；不使用全窗口广播与模态弹窗。

---

## 故障排查

| 现象 | 先看这里 |
|---|---|
| 顶栏「布局: …」点了没反应 / 文案不变 | 设置 →「布局启用开关」是否≥2 个启用布局；`workbench.log` 里应有 `[CycleMode] Grid2x2 -> Triple1Plus2 (enabled=…)`；`config.json` 的 `Mode` 必须是规范名（`Grid2x2` / `Split1x2` / `Triple1Plus2` / `Triple1x3` / `Focus1Plus2`） |
| 首次启动提示「未就绪：N 个槽位的程序路径未配置」 | 正常兜底，不是报错。进「⚙ → 槽位软件配置」用「抓取当前窗口 / 浏览…」把你自己的程序填进去 |
| 窗口没对齐 / 跑到屏幕外 | 看项目根目录 `align_last.log`（含每格目标矩形与实际 DWM 矩形）；顶栏点「归位」重排一次 |
| 某个 AI 窗口认领不到（一直离线） | 设置页核对进程名 / 窗口类名 / 标题关键词；网页槽位要确认它确实是用本槽位专属 `--user-data-dir` 拉起的 |
| 打包的 `Workbench.exe` 被杀软拦 | 按上文「已知边界 2」核对 SHA256，或直接用 `src/Build-Assets.ps1` 本机构建 |
| 想看快捷键是否真的注册上了 | 设置 →「已注册快捷键（只读）」，冲突回退会标黄；日志 `[HotkeyReg] summary=…` |

---

## 许可证

[MIT](LICENSE) © 2026 XTQtiny