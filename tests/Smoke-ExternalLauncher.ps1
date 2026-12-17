#requires -Version 5.1
# 独立运行：powershell.exe -NoProfile -STA -File .\tests\Smoke-ExternalLauncher.ps1
# 在临时目录编译测试启动器，使用独立 WPF 窗口与临时配置。无需安装 Codex++。
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'src\WindowController.ps1')
. (Join-Path $root 'src\MasterTopBarUI.ps1')
$dir = Join-Path ([IO.Path]::GetTempPath()) ('wb_external_' + [guid]::NewGuid().ToString('N'))
$null = New-Item -Path $dir -ItemType Directory
$ctx = $null
$dummyProc = $null
try {
    $exe = Join-Path $dir 'Test Manager.exe'
    $code = @'
using System;
using System.IO;
public static class TestManager {
    public static int Main(string[] args) {
        var dir = AppDomain.CurrentDomain.BaseDirectory;
        if (args.Length == 0) {
            File.AppendAllText(Path.Combine(dir,"opened"), "1");
            return 0;
        }
        if (args.Length != 1 || args[0] != "--codex-plus-extension-mcp") return 2;
        string body = Console.In.ReadToEnd();
        if (!body.Contains("codexpp_extension_list")) return 3;
        string value = File.ReadAllText(Path.Combine(dir, "response"));
        Console.WriteLine("{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"structuredContent\":{\"codexConnected\":" + value + "}}}");
        return 0;
    }
}
'@
    Add-Type -TypeDefinition $code -OutputAssembly $exe -OutputType WindowsApplication
    $cfg = New-DefaultWorkbenchConfig
    $cfg.AutoLaunchOnStart = $false
    $cfg.SingleAltTabMode = $false
    $cfg.BackdropEnabled = $false
    $cfg.Tools | Add-Member -NotePropertyName chatgpt -NotePropertyValue ([pscustomobject]@{
        DisplayName='Test Client'; AppType='Desktop'; Enabled=$true; ProcessName='TestClient'
        LaunchMode='ExternalLauncher'; LauncherPath=$exe; RequireEnhancedMode=$true
        TargetProcessName='TestClient'; LauncherArguments='--autostart'; ExePath=''
    })
    $cfg.Mode = 'Split1x2'
    $cfg.Layouts.Split1x2 = @('antigravity','chatgpt','gemini','workbuddy','dsh')
    $path = Join-Path $dir 'config.json'
    $cfg = Save-WorkbenchConfig -Config $cfg -Path $path
    $opts = @{Config=$cfg; ToolId='chatgpt'; ExternalLaunchStates=@{}; CustomWindows=@(); RunningProcessNames=@(); StartOnOpenResolver={ $true }}
    $issued = Invoke-SmartSlotCall @opts
    if ($issued.Action -ne 'LaunchViaExternalLauncher') { throw $issued.Detail }
    $again = Invoke-SmartSlotCall @opts
    if ($again.Action -ne 'WaitInFlight') { throw 'Duplicate launch was not blocked' }
    $ctx = Build-MasterTopBarContext -ConfigPath $path -SkipInitialAlign -SkipProxyCheck
    $st = $ctx.State
    # 启动带 --remote-debugging-port=9229 的独立临时窗体子进程，同时覆盖异步探测与 CDP 命令行校验，绝不触碰真实客户端。
    $dummyExe = Join-Path $dir 'TestClientDummy.exe'
    $dummyCode = @'
using System;
using System.IO;
using System.Windows.Forms;
public static class TestClientDummy {
    [STAThread]
    public static void Main(string[] args) {
        var f = new Form();
        f.ShowInTaskbar = false;
        f.WindowState = FormWindowState.Minimized;
        f.FormBorderStyle = FormBorderStyle.None;
        f.Opacity = 0;
        var h = f.Handle;
        var t = new Timer();
        t.Interval = 60000;
        t.Tick += (s, e) => Application.ExitThread();
        t.Start();
        var baseDir = AppDomain.CurrentDomain.BaseDirectory;
        var tmp = Path.Combine(baseDir, "dummy_hwnd.tmp");
        var dst = Path.Combine(baseDir, "dummy_hwnd");
        File.WriteAllText(tmp, h.ToInt64().ToString());
        File.Move(tmp, dst);
        Application.Run();
    }
}
'@
    Add-Type -TypeDefinition $dummyCode -ReferencedAssemblies @('System.Windows.Forms', 'System.Drawing') -OutputAssembly $dummyExe -OutputType WindowsApplication
    $dummyProc = Start-Process -FilePath $dummyExe -ArgumentList '--remote-debugging-port=9229' -PassThru
    $dummyFile = Join-Path $dir 'dummy_hwnd'
    $dummyWait = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $dummyFile) -and $dummyWait.Elapsed.TotalSeconds -lt 5) {
        Start-Sleep -Milliseconds 30
    }
    if (-not (Test-Path -LiteralPath $dummyFile)) { throw 'Dummy target window did not initialize within 5s' }
    $st.SlotHwnds[1] = [IntPtr]([int64]([IO.File]::ReadAllText($dummyFile).Trim()))
    $st.ExternalLaunchStates['chatgpt'] = New-ExternalLauncherTrackState -ToolId chatgpt -TimedOut $true
    function Invoke-TestProbe([string]$Value, [string]$Expected, [switch]$ReplaceTrack) {
        [IO.File]::WriteAllText((Join-Path $dir 'response'),$Value)
        & $st.StartExternalEnhancedProbe 'chatgpt'
        if ($null -eq $st.ExternalProbeAsync) { throw 'Probe did not start' }
        if ($ReplaceTrack) {
            $st.ExternalLaunchStates['chatgpt'] = New-ExternalLauncherTrackState -ToolId chatgpt -StatusCode 'NotStarted'
        }
        $timer = [Diagnostics.Stopwatch]::StartNew()
        while ($null -ne $st.ExternalProbeAsync -and $timer.Elapsed.TotalSeconds -lt 12) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 35
        }
        $actual = $st.ExternalLaunchStates['chatgpt'].StatusCode
        if ($null -ne $st.ExternalProbeAsync -or $actual -ne $Expected) {
            Get-Content -LiteralPath (Join-Path $dir 'workbench.log') -Tail 4
            throw "Expected $Expected got $actual"
        }
        Write-Output "PASS $Expected"
    }
    Invoke-TestProbe 'true' 'EnhancedConnected'
    # 已连接后又探测到未连接 = 掉线（不是原生启动），且绝不重复拉起
    Invoke-TestProbe 'false' 'EnhancedLost'
    $trLost = $st.ExternalLaunchStates['chatgpt']
    if (-not [bool]$trLost['WasConnected']) { throw 'Lost state dropped the connected history' }
    if ([int]$trLost['FalseStreak'] -lt 1) { throw 'Lost state did not record the false probe' }
    if (-not [bool]$trLost['NeedsUserChoice']) { throw 'Lost state must keep the explicit user choice' }
    if ([IO.File]::ReadAllText((Join-Path $dir 'opened')) -ne '1') { throw 'Lost state must not relaunch the client' }
    # 迟到恢复：同一窗口重新确认连接后必须自动认回，且清零未连接计数
    Invoke-TestProbe 'true' 'EnhancedConnected'
    $trBack = $st.ExternalLaunchStates['chatgpt']
    if ([int]$trBack['FalseStreak'] -ne 0) { throw 'Recovery did not reset FalseStreak' }
    if (-not [bool]$trBack['WasConnected']) { throw 'Recovery dropped the connected history' }
    if ([IO.File]::ReadAllText((Join-Path $dir 'opened')) -ne '1') { throw 'Recovery must reuse the window, not relaunch' }
    Invoke-TestProbe '"false"' 'EnhancedFailed'
    Invoke-TestProbe 'true' 'NotStarted' -ReplaceTrack
    if ([IO.File]::ReadAllText((Join-Path $dir 'opened')) -ne '1') { throw 'Expected exactly one launch' }
    'PASS single launch'
} finally {
    if ($null -ne $ctx) {
        $ctx.State.SlotHwnds[1] = [IntPtr]::Zero
        $ctx.State.IsExiting = $true
        $ctx.Window.Close()
    }
    if ($null -ne $dummyProc) {
        try {
            if (-not $dummyProc.HasExited) {
                $dummyProc.Kill()
                [void]$dummyProc.WaitForExit(3000)
            }
        } catch { }
        try { $dummyProc.Dispose() } catch { }
    }
    if ((Split-Path -Parent $dir).TrimEnd('\') -eq ([IO.Path]::GetTempPath()).TrimEnd('\') -and
        (Split-Path -Leaf $dir) -match '^wb_external_[a-f0-9]{32}$') {
        Remove-Item -LiteralPath $dir -Recurse -Force
    }
}
