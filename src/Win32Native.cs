using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;
using System.Threading;
using System.Windows.Automation;

namespace Workbench.Native
{
    public struct RectDto
    {
        public int Left { get; set; }
        public int Top { get; set; }
        public int Right { get; set; }
        public int Bottom { get; set; }
        public int Width { get { return Right - Left; } }
        public int Height { get { return Bottom - Top; } }
    }

    public class MonitorMetricsDto
    {
        public string DeviceName { get; set; }
        public RectDto MonitorRect { get; set; }
        public RectDto WorkArea { get; set; }
        public int DpiX { get; set; }
        public int DpiY { get; set; }
        public double Scale { get; set; }
    }

    public class WindowInfoDto
    {
        public IntPtr Hwnd { get; set; }
        public int Pid { get; set; }
        public string ProcessName { get; set; }
        public string ExePath { get; set; }
        public string ClassName { get; set; }
        public string Title { get; set; }
        public RectDto WindowRect { get; set; }
        public RectDto DwmFrameRect { get; set; }
        public bool IsMinimized { get; set; }
        public bool IsMaximized { get; set; }
        public bool HasBrowserTabBar { get; set; }
        public long ExStyle { get; set; }
        public bool IsToolWindow { get; set; }
        /// <summary>进程命令行（目前只为 msedge 窗口填充：用来区分「独立隔离 profile」与日常浏览器）。</summary>
        public string CommandLine { get; set; }
    }

    public class MoveResultDto
    {
        public bool Success { get; set; }
        public IntPtr Hwnd { get; set; }
        public RectDto RequestedTarget { get; set; }
        public RectDto AppliedWindowRect { get; set; }
        public RectDto ActualDwmFrame { get; set; }
        public bool HitMinSizeClamp { get; set; }
        public string Message { get; set; }
    }

    public static class Win32Api
    {
        private static readonly IntPtr DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = new IntPtr(-4);
        private static readonly IntPtr HWND_TOP = IntPtr.Zero;
        private static readonly IntPtr HWND_TOPMOST = new IntPtr(-1);
        private static readonly IntPtr HWND_NOTOPMOST = new IntPtr(-2);

        private const int DWMWA_EXTENDED_FRAME_BOUNDS = 9;
        private const int DWMWA_CLOAKED = 14;
        private const int GWL_EXSTYLE = -20;
        private const long WS_EX_TOPMOST = 0x00000008L;
        private const long WS_EX_TOOLWINDOW = 0x00000080L;
        private const long WS_EX_APPWINDOW = 0x00040000L;
        private const long WS_EX_NOACTIVATE = 0x08000000L;

        public const int WM_MOUSEACTIVATE = 0x0021;
        public const int WM_CLOSE = 0x0010;
        public const int WM_SYSCOMMAND = 0x0112;
        public const int SC_MINIMIZE = 0xF020;
        public const int MA_NOACTIVATE = 3;

        private const int SW_SHOW = 5;
        private const int SW_MINIMIZE = 6;
        private const int SW_RESTORE = 9;
        private const int SW_SHOWNOACTIVATE = 4;
        private const uint FLASHW_STOP = 0;
        private const int ASFW_ANY = -1;
        private const uint WM_NULL = 0x0000;
        private const uint SMTO_ABORTIFHUNG = 0x0002;
        private const uint RDW_INVALIDATE = 0x0001;
        private const uint RDW_ALLCHILDREN = 0x0080;
        private const uint RDW_UPDATENOW = 0x0100;
        private const uint RDW_FRAME = 0x0400;
        private const uint SC_SIZE = 0xF000;
        private const uint SC_MOVE = 0xF010;
        private const uint SC_MAXIMIZE = 0xF030;
        private const uint MF_BYCOMMAND = 0x00000000;
        private const uint MF_GRAYED = 0x00000001;
        internal const uint WM_CANCELMODE = 0x001F;
        private const uint GA_ROOT = 2;
        private const uint GW_HWNDPREV = 3;
        private const uint GW_OWNER = 4;

        private const uint SWP_NOSIZE = 0x0001;
        private const uint SWP_NOMOVE = 0x0002;
        private const uint SWP_NOZORDER = 0x0004;
        private const uint SWP_NOACTIVATE = 0x0010;
        private const uint SWP_FRAMECHANGED = 0x0020;
        private const uint SWP_ASYNCWINDOWPOS = 0x4000;

        private const uint MONITOR_DEFAULTTOPRIMARY = 1;
        private const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT
        {
            public int Left, Top, Right, Bottom;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct FLASHWINFO
        {
            public uint cbSize;
            public IntPtr hwnd;
            public uint dwFlags;
            public uint uCount;
            public uint dwTimeout;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct LASTINPUTINFO
        {
            public uint cbSize;
            public uint dwTime;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct POINT
        {
            public int X, Y;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
        private struct MONITORINFOEX
        {
            public int cbSize;
            public RECT rcMonitor;
            public RECT rcWork;
            public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
            public string szDevice;
        }

        private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
        public delegate void WinEventDelegate(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime);

        [DllImport("user32.dll")]
        private static extern bool SetProcessDpiAwarenessContext(IntPtr value);

        [DllImport("user32.dll")]
        private static extern IntPtr MonitorFromPoint(POINT pt, uint dwFlags);

        [DllImport("user32.dll", CharSet = CharSet.Auto)]
        private static extern bool GetMonitorInfo(IntPtr hMonitor, ref MONITORINFOEX lpmi);

        [DllImport("shcore.dll")]
        private static extern int GetDpiForMonitor(IntPtr hmonitor, int dpiType, out uint dpiX, out uint dpiY);

        [DllImport("user32.dll")]
        private static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern bool IsWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        internal static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsHungAppWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        internal static extern bool IsZoomed(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        private static extern bool ShowWindowAsync(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        private static extern bool FlashWindowEx(ref FLASHWINFO pwfi);

        [DllImport("user32.dll")]
        private static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

        [DllImport("user32.dll", SetLastError = true)]
        internal static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int GetClassName(IntPtr hWnd, StringBuilder lpClassName, int nMaxCount);

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        private static extern bool GetWindowRect(IntPtr hWnd, out RECT lpRect);

        [DllImport("user32.dll")]
        internal static extern IntPtr GetAncestor(IntPtr hwnd, uint gaFlags);

        [DllImport("user32.dll")]
        internal static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        internal static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        internal static extern bool BringWindowToTop(IntPtr hWnd);

        [DllImport("user32.dll")]
        internal static extern bool AllowSetForegroundWindow(int dwProcessId);

        [DllImport("user32.dll")]
        internal static extern void SwitchToThisWindow(IntPtr hWnd, bool fAltTab);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr SendMessageTimeout(IntPtr hWnd, uint Msg, UIntPtr wParam, IntPtr lParam, uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);

        [DllImport("user32.dll")]
        private static extern bool RedrawWindow(IntPtr hWnd, IntPtr lprcUpdate, IntPtr hrgnUpdate, uint flags);

        [DllImport("user32.dll")]
        private static extern IntPtr GetSystemMenu(IntPtr hWnd, bool bRevert);

        [DllImport("user32.dll")]
        private static extern bool EnableMenuItem(IntPtr hMenu, uint uIDEnableItem, uint uEnable);

        [DllImport("user32.dll")]
        internal static extern bool PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtr")]
        private static extern IntPtr GetWindowLongPtr64(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", EntryPoint = "GetWindowLong")]
        private static extern IntPtr GetWindowLong32(IntPtr hWnd, int nIndex);

        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtr")]
        private static extern IntPtr SetWindowLongPtr64(IntPtr hWnd, int nIndex, IntPtr dwNewLong);

        [DllImport("user32.dll", EntryPoint = "SetWindowLong")]
        private static extern int SetWindowLong32(IntPtr hWnd, int nIndex, int dwNewLong);

        [DllImport("dwmapi.dll")]
        private static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out RECT pvAttribute, int cbAttribute);

        [DllImport("dwmapi.dll")]
        private static extern int DwmGetWindowAttribute(IntPtr hwnd, int dwAttribute, out int pvAttribute, int cbAttribute);

        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int dwAttribute, ref int pvAttribute, int cbAttribute);

        [DllImport("dwmapi.dll", EntryPoint = "DwmSetWindowAttribute")]
        private static extern int DwmSetWindowAttributeU32(IntPtr hwnd, int dwAttribute, ref uint pvAttribute, int cbAttribute);

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        private static extern int SetCurrentProcessExplicitAppUserModelID(string appId);

        [DllImport("shell32.dll")]
        private static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid riid, [MarshalAs(UnmanagedType.Interface)] out IPropertyStore propertyStore);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern IntPtr FindWindow(string lpClassName, string lpWindowName);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr LoadImage(IntPtr hInst, string lpszName, uint uType, int cxDesired, int cyDesired, uint fuLoad);

        [DllImport("user32.dll")]
        private static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

        [DllImport("user32.dll")]
        private static extern int GetSystemMetrics(int nIndex);

        [StructLayout(LayoutKind.Sequential, Pack = 4)]
        private struct PROPERTYKEY
        {
            public Guid fmtid;
            public uint pid;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct PROPVARIANT : IDisposable
        {
            public ushort vt;
            public ushort wReserved1;
            public ushort wReserved2;
            public ushort wReserved3;
            public IntPtr pwszVal;
            public IntPtr padding;

            public static PROPVARIANT FromString(string value)
            {
                var pv = new PROPVARIANT();
                pv.vt = 31;
                pv.pwszVal = Marshal.StringToCoTaskMemUni(value ?? string.Empty);
                return pv;
            }

            public void Dispose()
            {
                if (pwszVal != IntPtr.Zero)
                {
                    Marshal.FreeCoTaskMem(pwszVal);
                    pwszVal = IntPtr.Zero;
                }
                vt = 0;
            }
        }

        [ComImport]
        [Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IPropertyStore
        {
            // 全部方法必须 [PreserveSig]：否则 CLR 会把非 0 的 HRESULT 当异常抛，
            // 而 COM 侧其实已经写入参数，调用方拿不到正确返回值也无法逐项判断。
            [PreserveSig] int GetCount(out uint cProps);
            [PreserveSig] int GetAt(uint iProp, out PROPERTYKEY pkey);
            [PreserveSig] int GetValue(ref PROPERTYKEY key, out PROPVARIANT pv);
            [PreserveSig] int SetValue(ref PROPERTYKEY key, ref PROPVARIANT pv);
            [PreserveSig] int Commit();
        }

        // Windows Shell ITaskbarList：仅靠 SetWindowLongPtr(WS_EX_TOOLWINDOW) 无法让 Windows 11 任务栏
        // 立刻移除已创建/已可见窗口的图标（尤其是 Electron / Chromium / MSIX 窗口），必须同步 DeleteTab/AddTab。
        [ComImport]
        [Guid("56FDF342-FD6D-11d0-958A-006097C9A090")]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface ITaskbarList
        {
            [PreserveSig] int HrInit();
            [PreserveSig] int AddTab(IntPtr hwnd);
            [PreserveSig] int DeleteTab(IntPtr hwnd);
            [PreserveSig] int ActivateTab(IntPtr hwnd);
            [PreserveSig] int SetActiveAlt(IntPtr hwnd);
        }

        private static readonly Guid CLSID_TaskbarList = new Guid("56FDF344-FD6D-11d0-958A-006097C9A090");

        [ThreadStatic]
        private static ITaskbarList _threadTaskbarList;

        public static bool TrySetTaskbarTabVisible(IntPtr hWnd, bool visible)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            for (int attempt = 0; attempt < 2; attempt++)
            {
                try
                {
                    if (_threadTaskbarList == null)
                    {
                        Type tbType = Type.GetTypeFromCLSID(CLSID_TaskbarList, false);
                        if (tbType == null) return false;
                        object inst = Activator.CreateInstance(tbType);
                        ITaskbarList tb = inst as ITaskbarList;
                        if (tb == null)
                        {
                            if (inst != null) { try { Marshal.ReleaseComObject(inst); } catch { } }
                            return false;
                        }
                        if (tb.HrInit() < 0)
                        {
                            try { Marshal.ReleaseComObject(tb); } catch { }
                            return false;
                        }
                        _threadTaskbarList = tb;
                    }
                    int hr = visible ? _threadTaskbarList.AddTab(hWnd) : _threadTaskbarList.DeleteTab(hWnd);
                    if (hr >= 0) return true;
                }
                catch { }
                if (_threadTaskbarList != null)
                {
                    try { Marshal.ReleaseComObject(_threadTaskbarList); } catch { }
                    _threadTaskbarList = null;
                }
            }
            return false;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr OpenProcess(uint dwDesiredAccess, bool bInheritHandle, uint dwProcessId);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool QueryFullProcessImageName(IntPtr hProcess, int dwFlags, StringBuilder lpExeName, ref int lpdwSize);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr hObject);

        // ── 进程树（TaskWatcher 精准采样用）：一次 Toolhelp 快照拿到 pid -> ppid ──
        private const uint TH32CS_SNAPPROCESS = 0x00000002;

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct PROCESSENTRY32W
        {
            public uint dwSize;
            public uint cntUsage;
            public uint th32ProcessID;
            public IntPtr th32DefaultHeapID;
            public uint th32ModuleID;
            public uint cntThreads;
            public uint th32ParentProcessID;
            public int pcPriClassBase;
            public uint dwFlags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
            public string szExeFile;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr CreateToolhelp32Snapshot(uint dwFlags, uint th32ProcessID);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool Process32FirstW(IntPtr hSnapshot, ref PROCESSENTRY32W lppe);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool Process32NextW(IntPtr hSnapshot, ref PROCESSENTRY32W lppe);

        /// <summary>窗口所属进程 PID；无效窗口返回 0。</summary>
        public static int GetWindowProcessId(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero) return 0;
            uint pid;
            if (GetWindowThreadProcessId(hWnd, out pid) == 0) return 0;
            return (int)pid;
        }

        /// <summary>
        /// 进程父子关系扁平数组：[pid1, ppid1, pid2, ppid2, ...]。
        /// 用于按「窗口所属进程 + 其子进程树」做 CPU 采样，避免把同名的其它进程算进来。
        /// </summary>
        public static int[] GetProcessParentPairs()
        {
            var pairs = new System.Collections.Generic.List<int>();
            IntPtr snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
            if (snap == IntPtr.Zero || snap == new IntPtr(-1)) return pairs.ToArray();
            try
            {
                var entry = new PROCESSENTRY32W();
                entry.dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32W));
                if (!Process32FirstW(snap, ref entry)) return pairs.ToArray();
                do
                {
                    pairs.Add((int)entry.th32ProcessID);
                    pairs.Add((int)entry.th32ParentProcessID);
                    entry.dwSize = (uint)Marshal.SizeOf(typeof(PROCESSENTRY32W));
                } while (Process32NextW(snap, ref entry));
            }
            finally
            {
                CloseHandle(snap);
            }
            return pairs.ToArray();
        }

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool UnregisterHotKey(IntPtr hWnd, int id);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool DestroyIcon(IntPtr hIcon);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool PrintWindow(IntPtr hwnd, IntPtr hdcBlt, uint nFlags);

        [DllImport("user32.dll")]
        private static extern short GetAsyncKeyState(int vKey);

        [DllImport("user32.dll")]
        private static extern bool GetCursorPos(out POINT lpPoint);

        [DllImport("user32.dll")]
        internal static extern IntPtr SetWinEventHook(uint eventMin, uint eventMax, IntPtr hmodWinEventProc, WinEventDelegate lpfnWinEventProc, uint idProcess, uint idThread, uint dwFlags);

        [DllImport("user32.dll")]
        internal static extern bool UnhookWinEvent(IntPtr hWinEventHook);

        public static bool IsLeftMouseButtonDown()
        {
            return (GetAsyncKeyState(0x01) & 0x8000) != 0;
        }

        private static bool IsPointInWindowRect(IntPtr hWnd, POINT pt)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd) || !IsWindowVisible(hWnd)) return false;
            RECT r;
            if (!GetWindowRect(hWnd, out r)) return false;
            return pt.X >= r.Left && pt.X <= r.Right && pt.Y >= r.Top && pt.Y <= r.Bottom;
        }

        public static bool IsCursorInsideWindow(IntPtr hWnd)
        {
            POINT pt;
            if (!GetCursorPos(out pt)) return false;
            return IsPointInWindowRect(hWnd, pt);
        }

        public static bool IsCursorInsideTaskbar()
        {
            POINT pt;
            if (!GetCursorPos(out pt)) return false;
            if (IsPointInWindowRect(FindWindow("Shell_TrayWnd", null), pt)) return true;
            if (IsPointInWindowRect(FindWindow("Shell_SecondaryTrayWnd", null), pt)) return true;
            return false;
        }

        public static bool IsWindowCloaked(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            int cloaked = 0;
            return DwmGetWindowAttribute(hWnd, DWMWA_CLOAKED, out cloaked, Marshal.SizeOf(typeof(int))) == 0 && cloaked != 0;
        }

        public static bool IsWindowVisibleAndUncloaked(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            return IsWindowVisible(hWnd) && !IsWindowCloaked(hWnd);
        }

        public static bool IsWindowHealthyPresent(IntPtr hWnd)
        {
            if (!IsWindowVisibleAndUncloaked(hWnd)) return false;
            if (IsIconic(hWnd)) return false;
            if (IsHungAppWindow(hWnd)) return false;
            RECT wr;
            if (!GetWindowRect(hWnd, out wr)) return false;
            return (wr.Right - wr.Left) >= 120 && (wr.Bottom - wr.Top) >= 120;
        }

        public static bool IsWindowPresentAndVisible(IntPtr hWnd)
        {
            return IsWindowHealthyPresent(hWnd);
        }

        public static bool IsWindowResponsive(IntPtr hWnd, int timeoutMs = 500)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            if (IsHungAppWindow(hWnd)) return false;
            UIntPtr res;
            IntPtr ok = SendMessageTimeout(hWnd, WM_NULL, UIntPtr.Zero, IntPtr.Zero, SMTO_ABORTIFHUNG, (uint)Math.Max(50, timeoutMs), out res);
            return ok != IntPtr.Zero;
        }

        public static bool ForceRepaintAndActivate(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            RedrawWindow(hWnd, IntPtr.Zero, IntPtr.Zero, RDW_INVALIDATE | RDW_UPDATENOW | RDW_ALLCHILDREN | RDW_FRAME);
            return FocusWindow(hWnd);
        }

        public static RectDto GetCursorScreenPos()
        {
            POINT pt;
            if (!GetCursorPos(out pt)) return new RectDto { Left = 0, Top = 0, Right = 0, Bottom = 0 };
            return new RectDto { Left = pt.X, Top = pt.Y, Right = pt.X, Bottom = pt.Y };
        }

        public static RectDto GetWindowDwmRect(IntPtr hwnd)
        {
            if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return new RectDto();
            RECT dwm;
            if (TryGetDwmFrame(hwnd, out dwm)) return ToDto(dwm);
            RECT wr;
            if (GetWindowRect(hwnd, out wr)) return ToDto(wr);
            return new RectDto();
        }

        public static void SetWindowMoveResizeLocked(IntPtr hWnd, bool locked)
        {
            SetWindowMoveResizeLocked(hWnd, locked, locked);
        }

        public static void SetWindowMoveResizeLocked(IntPtr hWnd, bool lockMove, bool lockSizeAndMaximize)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return;
            try
            {
                // Always revert first so partial unlock (e.g. Focus1Plus2 allowing SC_MOVE) is clean
                GetSystemMenu(hWnd, true);
                if (!lockMove && !lockSizeAndMaximize) return;
                IntPtr hMenu = GetSystemMenu(hWnd, false);
                if (hMenu == IntPtr.Zero) return;
                if (lockMove)
                {
                    EnableMenuItem(hMenu, SC_MOVE, MF_BYCOMMAND | MF_GRAYED);
                }
                if (lockSizeAndMaximize)
                {
                    EnableMenuItem(hMenu, SC_SIZE, MF_BYCOMMAND | MF_GRAYED);
                    EnableMenuItem(hMenu, SC_MAXIMIZE, MF_BYCOMMAND | MF_GRAYED);
                }
            }
            catch
            {
            }
        }

        public static bool FocusWindow(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            if (!IsWindowVisible(hWnd))
            {
                ShowWindowAsync(hWnd, SW_SHOW);
            }
            if (IsIconic(hWnd))
            {
                ShowWindowAsync(hWnd, SW_RESTORE);
            }
            AllowSetForegroundWindow(ASFW_ANY);
            BringWindowToTop(hWnd);
            bool fgOk = SetForegroundWindow(hWnd);
            if (GetForegroundWindow() != hWnd)
            {
                SwitchToThisWindow(hWnd, true);
                fgOk = SetForegroundWindow(hWnd) || (GetForegroundWindow() == hWnd);
            }
            return fgOk || (GetForegroundWindow() == hWnd);
        }

        public static bool TrySetWindowCornerPreference(IntPtr hWnd, int preference)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            try
            {
                int pref = preference;
                return DwmSetWindowAttribute(hWnd, 33, ref pref, sizeof(int)) == 0;
            }
            catch
            {
                return false;
            }
        }

        // Win11 DWMWA_WINDOW_CORNER_PREFERENCE (33) 显式封装：2=Round 3=RoundSmall 1=DoNotRound 0=Default
        public static bool SetWindowCornerPreference(IntPtr hWnd, int mode)
        {
            return TrySetWindowCornerPreference(hWnd, mode);
        }

        // 向窗口投递 WM_CLOSE：让目标应用走自身正常退出流程（保存会话 / 释放单实例锁）
        public static bool PostCloseMessage(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            try
            {
                return PostMessage(hWnd, (uint)WM_CLOSE, IntPtr.Zero, IntPtr.Zero);
            }
            catch
            {
                return false;
            }
        }

        // ── 后台"黑框"窗口隐藏 / 进程命令行查询（复用本模块，不额外引入内联 P/Invoke）──
        private const int SW_HIDE = 0;
        private const int ProcessCommandLineInformation = 60;

        [DllImport("ntdll.dll")]
        private static extern int NtQueryInformationProcess(IntPtr hProcess, int processInformationClass, IntPtr processInformation, int processInformationLength, out int returnLength);

        /// <summary>
        /// 隐藏窗口（SW_HIDE）。用异步版本：对繁忙控制台窗口同步 ShowWindow 可能阻塞。
        /// 只隐藏，绝不结束进程 —— dsh-market-index 这类后台服务必须继续跑。
        /// </summary>
        public static bool HideWindow(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            try
            {
                ShowWindowAsync(hWnd, SW_HIDE);
                return true;
            }
            catch
            {
                return false;
            }
        }

        /// <summary>
        /// 无激活显形：最小化/隐藏的槽位窗口恢复显示时不抢前台（避免被 Windows 前景锁拦下）。
        /// 只在窗口确实不可见或最小化时调用。
        /// </summary>
        public static bool ShowWindowNoActivate(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            try
            {
                ShowWindowAsync(hWnd, SW_SHOWNOACTIVATE);
                return true;
            }
            catch
            {
                return false;
            }
        }

        /// <summary>
        /// 把 hWnd 精确压到 insertAfterHwnd 的下方（SetWindowPos + SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE）。
        /// 用于「底板必须紧贴在最低可见槽位之下」，不改变大小、不抢焦点。
        /// </summary>
        public static bool LowerWindowBelow(IntPtr hWnd, IntPtr insertAfterHwnd)
        {
            if (hWnd == IntPtr.Zero || insertAfterHwnd == IntPtr.Zero) return false;
            if (!IsWindow(hWnd) || !IsWindow(insertAfterHwnd)) return false;
            try
            {
                return SetWindowPos(hWnd, insertAfterHwnd, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
            }
            catch
            {
                return false;
            }
        }

        /// <summary>
        /// 取进程命令行（NtQueryInformationProcess / ProcessCommandLineInformation）。
        /// 取不到时返回空串，绝不抛异常。
        /// </summary>
        public static string GetProcessCommandLine(int processId)
        {
            if (processId <= 0) return string.Empty;
            IntPtr hProc = IntPtr.Zero;
            IntPtr buffer = IntPtr.Zero;
            try
            {
                hProc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, (uint)processId);
                if (hProc == IntPtr.Zero) return string.Empty;

                int headerSize = (IntPtr.Size == 8) ? 16 : 8;
                int needed = 0;
                NtQueryInformationProcess(hProc, ProcessCommandLineInformation, IntPtr.Zero, 0, out needed);
                int allocSize = needed;
                // 上限放宽到 65552（64KB + 头部余量），并保证至少能放下 UNICODE_STRING 头
                if (allocSize < headerSize || allocSize > 65552) return string.Empty;

                buffer = Marshal.AllocHGlobal(allocSize);
                // 清零：避免内核少写时把堆里的垃圾字节当成字符串读出去
                for (int z = 0; z < allocSize; z++) Marshal.WriteByte(buffer, z, 0);
                int status = NtQueryInformationProcess(hProc, ProcessCommandLineInformation, buffer, allocSize, out needed);
                if (status < 0) return string.Empty;

                // UNICODE_STRING { USHORT Length; USHORT MaximumLength; PWSTR Buffer; }
                // Length 是 USHORT：必须按无符号读，否则 >32KB 会变成负数
                int length = unchecked((ushort)Marshal.ReadInt16(buffer, 0));
                if (length <= 0) return string.Empty;
                IntPtr strPtr = Marshal.ReadIntPtr(buffer, IntPtr.Size == 8 ? 8 : 4);
                if (strPtr == IntPtr.Zero) return string.Empty;
                long offset = strPtr.ToInt64() - buffer.ToInt64();
                if (offset < headerSize || offset > allocSize) return string.Empty;
                if (length > (allocSize - (int)offset)) return string.Empty;
                return Marshal.PtrToStringUni(strPtr, length / 2) ?? string.Empty;
            }
            catch
            {
                return string.Empty;
            }
            finally
            {
                if (buffer != IntPtr.Zero) { try { Marshal.FreeHGlobal(buffer); } catch { } }
                if (hProc != IntPtr.Zero) { try { CloseHandle(hProc); } catch { } }
            }
        }

        // Win11 DWMWA_BORDER_COLOR (34)；0xFFFFFFFF (DWMWA_COLOR_DEFAULT) 表示恢复系统默认边框
        public const uint DwmColorDefault = 0xFFFFFFFFu;

        public static bool SetWindowBorderColor(IntPtr hWnd, uint colorRef)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            try
            {
                uint value = colorRef;
                return DwmSetWindowAttributeU32(hWnd, 34, ref value, sizeof(uint)) == 0;
            }
            catch
            {
                return false;
            }
        }

        public static bool ClearWindowBorderColor(IntPtr hWnd)
        {
            return SetWindowBorderColor(hWnd, DwmColorDefault);
        }

        // COLORREF = 0x00BBGGRR
        public static uint MakeColorRef(byte r, byte g, byte b)
        {
            return (uint)(r | (g << 8) | (b << 16));
        }

        public static uint HexColorToColorRef(string hex)
        {
            if (string.IsNullOrWhiteSpace(hex)) return DwmColorDefault;
            string s = hex.Trim().TrimStart('#');
            if (s.Length == 8) s = s.Substring(2); // 丢弃 #AARRGGBB 的 Alpha
            if (s.Length != 6) return DwmColorDefault;
            byte r, g, b;
            if (!byte.TryParse(s.Substring(0, 2), System.Globalization.NumberStyles.HexNumber, System.Globalization.CultureInfo.InvariantCulture, out r)) return DwmColorDefault;
            if (!byte.TryParse(s.Substring(2, 2), System.Globalization.NumberStyles.HexNumber, System.Globalization.CultureInfo.InvariantCulture, out g)) return DwmColorDefault;
            if (!byte.TryParse(s.Substring(4, 2), System.Globalization.NumberStyles.HexNumber, System.Globalization.CultureInfo.InvariantCulture, out b)) return DwmColorDefault;
            return MakeColorRef(r, g, b);
        }

        public static bool SetCurrentProcessAppUserModelId(string appId)
        {
            if (string.IsNullOrEmpty(appId)) return false;
            try
            {
                return SetCurrentProcessExplicitAppUserModelID(appId) == 0;
            }
            catch
            {
                return false;
            }
        }

        private static bool SetPropString(IPropertyStore store, Guid fmtid, uint pid, string value)
        {
            if (store == null) return false;
            try
            {
                var pk = new PROPERTYKEY { fmtid = fmtid, pid = pid };
                using (var pv = PROPVARIANT.FromString(value))
                {
                    PROPVARIANT tmp = pv;
                    return store.SetValue(ref pk, ref tmp) >= 0;
                }
            }
            catch
            {
                return false;
            }
        }

        public static bool SetWindowAppUserModelProperties(IntPtr hWnd, string appId, string relaunchCommand, string relaunchIconResource, string relaunchDisplayName)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            IPropertyStore store = null;
            try
            {
                Guid iid = new Guid("886d8eeb-8cf2-4446-8d02-cdba1dbdcf99");
                if (SHGetPropertyStoreForWindow(hWnd, ref iid, out store) != 0 || store == null) return false;
                Guid aumidFmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");

                bool anySet = false;
                if (!string.IsNullOrEmpty(appId)) anySet = SetPropString(store, aumidFmtid, 5, appId) || anySet;
                if (!string.IsNullOrEmpty(relaunchCommand)) anySet = SetPropString(store, aumidFmtid, 2, relaunchCommand) || anySet;
                if (!string.IsNullOrEmpty(relaunchIconResource)) anySet = SetPropString(store, aumidFmtid, 3, relaunchIconResource) || anySet;
                if (!string.IsNullOrEmpty(relaunchDisplayName)) anySet = SetPropString(store, aumidFmtid, 4, relaunchDisplayName) || anySet;
                if (!anySet) return false;
                return store.Commit() >= 0;
            }
            catch
            {
                return false;
            }
            finally
            {
                if (store != null) Marshal.ReleaseComObject(store);
            }
        }

        public static bool SetShortcutAppUserModelId(string lnkPath, string appId)
        {
            if (string.IsNullOrEmpty(lnkPath) || string.IsNullOrEmpty(appId)) return false;
            object shellLink = null;
            try
            {
                Type t = Type.GetTypeFromCLSID(new Guid("00021401-0000-0000-C000-000000000046"));
                if (t == null) return false;
                shellLink = Activator.CreateInstance(t);
                var pf = (IPersistFile)shellLink;
                pf.Load(lnkPath, 2);
                var store = (IPropertyStore)shellLink;
                Guid aumidFmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
                if (!SetPropString(store, aumidFmtid, 5, appId)) return false;
                if (store.Commit() < 0) return false;
                pf.Save(lnkPath, true);
                return true;
            }
            catch
            {
                return false;
            }
            finally
            {
                if (shellLink != null) Marshal.FinalReleaseComObject(shellLink);
            }
        }

        private static readonly object _iconLock = new object();
        private static readonly ConcurrentDictionary<IntPtr, IntPtr[]> _boundIcons = new ConcurrentDictionary<IntPtr, IntPtr[]>();

        public static bool SetWindowIconsFromFile(IntPtr hWnd, string icoPath)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd) || string.IsNullOrEmpty(icoPath) || !System.IO.File.Exists(icoPath)) return false;
            try
            {
                int smW = Math.Max(16, GetSystemMetrics(49));
                int bgW = Math.Max(32, GetSystemMetrics(11));
                IntPtr hSmall = LoadImage(IntPtr.Zero, icoPath, 1, smW, smW, 0x0010);
                IntPtr hBig = LoadImage(IntPtr.Zero, icoPath, 1, bgW, bgW, 0x0010);
                // 先让窗口用上新图标，再销毁被替换的旧 HICON（顺序反了会出现「销毁后被窗口继续引用」的悬空句柄）
                if (hSmall != IntPtr.Zero) SendMessage(hWnd, 0x0080, IntPtr.Zero, hSmall);
                if (hBig != IntPtr.Zero) SendMessage(hWnd, 0x0080, new IntPtr(1), hBig);

                lock (_iconLock)
                {
                    IntPtr[] prev;
                    if (_boundIcons.TryGetValue(hWnd, out prev) && prev != null)
                    {
                        foreach (IntPtr oldH in prev)
                        {
                            if (oldH != IntPtr.Zero) DestroyIcon(oldH);
                        }
                    }
                    _boundIcons[hWnd] = new[] { hSmall, hBig };
                    // 顺手清理已关闭窗口残留的图标句柄，避免长期运行后 GDI 句柄缓慢泄漏
                    foreach (var kv in _boundIcons)
                    {
                        if (kv.Key == hWnd) continue;
                        if (IsWindow(kv.Key)) continue;
                        IntPtr[] dead;
                        if (_boundIcons.TryRemove(kv.Key, out dead) && dead != null)
                        {
                            foreach (IntPtr d in dead) { if (d != IntPtr.Zero) { try { DestroyIcon(d); } catch { } } }
                        }
                    }
                }
                return hSmall != IntPtr.Zero || hBig != IntPtr.Zero;
            }
            catch
            {
                return false;
            }
        }

        public static void ReleaseWindowIcons(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero) return;
            lock (_iconLock)
            {
                IntPtr[] prev;
                if (_boundIcons.TryRemove(hWnd, out prev) && prev != null)
                {
                    foreach (IntPtr oldH in prev)
                    {
                        if (oldH != IntPtr.Zero) { try { DestroyIcon(oldH); } catch { } }
                    }
                }
            }
        }

        /// <summary>
        /// 把 Dispose 甩到线程池：PowerShell 在流水线收尾时 Dispose 会同步等待，UI 线程不能直接等。
        /// </summary>
        public static void DisposeOnThreadPool(IDisposable target)
        {
            if (target == null) return;
            System.Threading.ThreadPool.QueueUserWorkItem(_ => { try { target.Dispose(); } catch { } });
        }

        public static IntPtr GetActiveForegroundWindow()
        {
            return GetForegroundWindow();
        }

        public static long GetWindowExStyle(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return 0;
            return GetExStyle(hWnd);
        }

        public static void SetWindowExStyle(IntPtr hWnd, long exStyle)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return;
            if (IntPtr.Size == 8)
                SetWindowLongPtr64(hWnd, GWL_EXSTYLE, new IntPtr(exStyle));
            else
                SetWindowLong32(hWnd, GWL_EXSTYLE, (int)exStyle);
            SetWindowPos(hWnd, IntPtr.Zero, 0, 0, 0, 0,
                SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS);
        }

        public static void ApplySingleAltTabWindowFlags(IntPtr hWnd, bool isHostTopBar)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return;
            long cur = GetWindowExStyle(hWnd);
            long next = isHostTopBar
                ? ((cur & ~WS_EX_TOOLWINDOW) | WS_EX_APPWINDOW)
                : ((cur & ~WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW);
            if (next != cur)
            {
                SetWindowExStyle(hWnd, next);
            }
            if (!isHostTopBar)
            {
                TrySetTaskbarTabVisible(hWnd, false);
                if (IsIconic(hWnd))
                {
                    ParkMinimizedToolWindowOffscreen(hWnd);
                }
            }
            else if (IsWindowVisible(hWnd))
            {
                TrySetTaskbarTabVisible(hWnd, true);
            }
        }

        public static void RestoreNormalAppWindowFlags(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return;
            long cur = GetWindowExStyle(hWnd);
            long next = (cur & ~WS_EX_TOOLWINDOW) | WS_EX_APPWINDOW;
            if (next != cur)
            {
                SetWindowExStyle(hWnd, next);
            }
            if (IsWindowVisible(hWnd))
            {
                TrySetTaskbarTabVisible(hWnd, true);
            }
        }

        public static void ApplyBackdropWindowFlags(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return;
            long cur = GetWindowExStyle(hWnd);
            long next = (cur & ~WS_EX_APPWINDOW & ~WS_EX_TOPMOST) | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
            if (next != cur)
            {
                SetWindowExStyle(hWnd, next);
            }
            SetWindowPos(hWnd, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE);
        }

        public static void EnsureNonTopmost(IntPtr hWnd)
        {
            EnsureNonTopmost(hWnd, SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE);
        }

        private static void EnsureNonTopmost(IntPtr hWnd, uint swpFlags)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return;
            if ((GetExStyle(hWnd) & WS_EX_TOPMOST) != 0)
            {
                SetWindowPos(hWnd, HWND_NOTOPMOST, 0, 0, 0, 0, swpFlags);
            }
        }

        private static long GetExStyle(IntPtr hWnd)
        {
            return IntPtr.Size == 8 ? GetWindowLongPtr64(hWnd, GWL_EXSTYLE).ToInt64() : GetWindowLong32(hWnd, GWL_EXSTYLE).ToInt64();
        }

        private static RectDto ToDto(RECT r)
        {
            return new RectDto { Left = r.Left, Top = r.Top, Right = r.Right, Bottom = r.Bottom };
        }

        private static bool TryGetDwmFrame(IntPtr hwnd, out RECT frame)
        {
            int hr = DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, out frame, Marshal.SizeOf(typeof(RECT)));
            return hr == 0;
        }

        private static string TryGetExePath(uint pid)
        {
            IntPtr hProc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid);
            if (hProc == IntPtr.Zero) return string.Empty;
            try
            {
                int cap = 1024;
                var sb = new StringBuilder(cap);
                if (QueryFullProcessImageName(hProc, 0, sb, ref cap))
                {
                    return sb.ToString();
                }
                return string.Empty;
            }
            finally
            {
                CloseHandle(hProc);
            }
        }

        public static bool EnableDpiAwareness()
        {
            try
            {
                return SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
            }
            catch
            {
                return false;
            }
        }

        public static MonitorMetricsDto GetPrimaryMonitorMetrics()
        {
            EnableDpiAwareness();
            IntPtr hMon = MonitorFromPoint(new POINT { X = 0, Y = 0 }, MONITOR_DEFAULTTOPRIMARY);
            var mi = new MONITORINFOEX();
            mi.cbSize = Marshal.SizeOf(typeof(MONITORINFOEX));
            GetMonitorInfo(hMon, ref mi);

            uint dpiX = 96, dpiY = 96;
            try
            {
                GetDpiForMonitor(hMon, 0, out dpiX, out dpiY);
            }
            catch
            {
                dpiX = 96;
                dpiY = 96;
            }

            return new MonitorMetricsDto
            {
                DeviceName = mi.szDevice,
                MonitorRect = ToDto(mi.rcMonitor),
                WorkArea = ToDto(mi.rcWork),
                DpiX = (int)dpiX,
                DpiY = (int)dpiY,
                Scale = dpiX / 96.0
            };
        }

        private static bool CheckHasBrowserTabBar(IntPtr hWnd)
        {
            try
            {
                AutomationElement root = AutomationElement.FromHandle(hWnd);
                if (root == null) return false;
                var cond = new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.TabItem);
                AutomationElement firstTab = root.FindFirst(TreeScope.Descendants, cond);
                return firstTab != null;
            }
            catch
            {
                return false;
            }
        }

        public static List<WindowInfoDto> EnumVisibleWindows()
        {
            EnableDpiAwareness();
            var list = new List<WindowInfoDto>();
            var cmdLineCache = new System.Collections.Generic.Dictionary<int, string>();
            // procName 按 pid 缓存：同一进程的多个顶层窗口不再重复 OpenProcess 取 exe 路径
            var procNameCache = new System.Collections.Generic.Dictionary<int, string>();

            EnumWindows((hWnd, lParam) =>
            {
                if (!IsWindowVisible(hWnd)) return true;

                int cloaked = 0;
                if (DwmGetWindowAttribute(hWnd, DWMWA_CLOAKED, out cloaked, Marshal.SizeOf(typeof(int))) == 0 && cloaked != 0)
                {
                    return true;
                }

                long exStyle = GetExStyle(hWnd);
                bool isToolWindow = (exStyle & WS_EX_TOOLWINDOW) != 0;

                int len = GetWindowTextLength(hWnd);
                string title = string.Empty;
                if (len > 0)
                {
                    var sbTitle = new StringBuilder(len + 16);
                    GetWindowText(hWnd, sbTitle, sbTitle.Capacity);
                    title = sbTitle.ToString().Trim();
                }

                RECT wr;
                if (!GetWindowRect(hWnd, out wr)) return true;
                int w = wr.Right - wr.Left;
                int h = wr.Bottom - wr.Top;
                if (w <= 0 || h <= 0) return true;

                bool isMinimized = IsIconic(hWnd);

                // 空标题不再一律丢弃：Chromium/Electron 主窗口在启动或恢复瞬间常常还没有标题。
                // 仅当「正常大窗 + 非工具窗 + 无 owner + 未最小化」时才保留（Title 为空串），
                // 让 WindowMatcher 已有的空标题认领逻辑真正可达；抓窗下拉仍会过滤空标题。
                if (string.IsNullOrEmpty(title))
                {
                    bool ownerless = GetWindow(hWnd, GW_OWNER) == IntPtr.Zero;
                    if (!(!isMinimized && !isToolWindow && ownerless && w >= 400 && h >= 300)) return true;
                }
                if (GetWindow(hWnd, GW_OWNER) != IntPtr.Zero && !isMinimized && (w < 360 || h < 260)) return true;
                if (!isMinimized && (w < 120 || h < 120)) return true;
                if (isToolWindow && !isMinimized && (w < 300 || h < 200)) return true;

                RECT dwm;
                if (!TryGetDwmFrame(hWnd, out dwm))
                {
                    dwm = wr;
                }

                var sbClass = new StringBuilder(256);
                GetClassName(hWnd, sbClass, sbClass.Capacity);

                uint pid;
                GetWindowThreadProcessId(hWnd, out pid);
                string procName = string.Empty;
                if (!procNameCache.TryGetValue((int)pid, out procName))
                {
                    // 优先用 exe 路径取无后缀文件名：不依赖 Process 对象，
                    // 也避免 ProcessName 在部分系统上被截断/加后缀
                    try
                    {
                        string exePath = TryGetExePath(pid);
                        if (!string.IsNullOrEmpty(exePath))
                        {
                            procName = System.IO.Path.GetFileNameWithoutExtension(exePath);
                        }
                    }
                    catch { }
                    if (string.IsNullOrEmpty(procName))
                    {
                        try
                        {
                            using (Process p = Process.GetProcessById((int)pid))
                            {
                                procName = p.ProcessName;
                            }
                        }
                        catch { }
                    }
                    procNameCache[(int)pid] = procName;
                }

                // 卡死窗口绝不进 UIA：CheckHasBrowserTabBar 会在无响应窗口上阻塞数秒，
                // 把整个 2.5s 的健康巡检拖死。
                bool hung = false;
                try { hung = IsHungAppWindow(hWnd); } catch { hung = false; }

                bool hasTabBar = false;
                if (!hung && string.Equals(procName, "msedge", StringComparison.OrdinalIgnoreCase) && (isMinimized || (w >= 300 && h >= 200)))
                {
                    hasTabBar = CheckHasBrowserTabBar(hWnd);
                }

                // 只为 msedge 取命令行（同一 pid 只查一次）：用于区分「独立隔离 profile」与日常浏览器窗口
                string cmdLine = string.Empty;
                if (string.Equals(procName, "msedge", StringComparison.OrdinalIgnoreCase))
                {
                    if (!cmdLineCache.TryGetValue((int)pid, out cmdLine))
                    {
                        cmdLine = GetProcessCommandLine((int)pid) ?? string.Empty;
                        cmdLineCache[(int)pid] = cmdLine;
                    }
                }

                list.Add(new WindowInfoDto
                {
                    Hwnd = hWnd,
                    Pid = (int)pid,
                    ProcessName = procName,
                    ExePath = TryGetExePath(pid),
                    ClassName = sbClass.ToString(),
                    Title = title,
                    WindowRect = ToDto(wr),
                    DwmFrameRect = ToDto(dwm),
                    IsMinimized = isMinimized,
                    IsMaximized = IsZoomed(hWnd),
                    HasBrowserTabBar = hasTabBar,
                    ExStyle = exStyle,
                    IsToolWindow = isToolWindow,
                    CommandLine = cmdLine
                });
                return true;
            }, IntPtr.Zero);

            return list;
        }

        public static MoveResultDto MoveWindowExact(IntPtr hwnd, int targetLeft, int targetTop, int targetRight, int targetBottom)
        {
            return MoveWindowExact(hwnd, targetLeft, targetTop, targetRight, targetBottom, int.MinValue, int.MaxValue);
        }

        public static MoveResultDto MoveWindowExact(IntPtr hwnd, int targetLeft, int targetTop, int targetRight, int targetBottom, int clampWorkTop, int clampWorkBottom)
        {
            EnableDpiAwareness();
            var target = new RectDto { Left = targetLeft, Top = targetTop, Right = targetRight, Bottom = targetBottom };

            if (hwnd == IntPtr.Zero || !IsWindow(hwnd))
            {
                return new MoveResultDto { Success = false, Hwnd = hwnd, RequestedTarget = target, Message = "Invalid HWND" };
            }

            bool wasIconicOrZoomed = false;
            if (IsIconic(hwnd) || IsZoomed(hwnd))
            {
                wasIconicOrZoomed = true;
                ShowWindowAsync(hwnd, SW_RESTORE);
                for (int waitIdx = 0; waitIdx < 12; waitIdx++)
                {
                    Thread.Sleep(20);
                    if (!IsIconic(hwnd) && !IsZoomed(hwnd)) break;
                }
            }

            RECT wr, dwm;
            if (!GetWindowRect(hwnd, out wr))
            {
                return new MoveResultDto { Success = false, Hwnd = hwnd, RequestedTarget = target, Message = "GetWindowRect failed" };
            }
            if (!TryGetDwmFrame(hwnd, out dwm))
            {
                dwm = wr;
            }

            int padL = dwm.Left - wr.Left;
            int padT = dwm.Top - wr.Top;
            int padR = wr.Right - dwm.Right;
            int padB = wr.Bottom - dwm.Bottom;

            int adjLeft = targetLeft - padL;
            int adjTop = targetTop - padT;
            int adjWidth = (targetRight - targetLeft) + padL + padR;
            int adjHeight = (targetBottom - targetTop) + padT + padB;

            bool ok = SetWindowPos(hwnd, IntPtr.Zero, adjLeft, adjTop, adjWidth, adjHeight, SWP_NOZORDER | SWP_NOACTIVATE);
            Thread.Sleep(30);

            RECT wr2, dwm2;
            if (GetWindowRect(hwnd, out wr2) && TryGetDwmFrame(hwnd, out dwm2))
            {
                int errL = targetLeft - dwm2.Left;
                int errT = targetTop - dwm2.Top;
                int errR = targetRight - dwm2.Right;
                int errB = targetBottom - dwm2.Bottom;
                if (errL != 0 || errT != 0 || errR != 0 || errB != 0)
                {
                    int newL = wr2.Left + errL;
                    int newT = wr2.Top + errT;
                    int newW = (wr2.Right - wr2.Left) + (errR - errL);
                    int newH = (wr2.Bottom - wr2.Top) + (errB - errT);
                    SetWindowPos(hwnd, IntPtr.Zero, newL, newT, newW, newH, SWP_NOZORDER | SWP_NOACTIVATE);
                    Thread.Sleep(20);
                }
            }

            RECT wr3, dwm3;
            if (clampWorkBottom < int.MaxValue && GetWindowRect(hwnd, out wr3) && TryGetDwmFrame(hwnd, out dwm3))
            {
                if (dwm3.Bottom > clampWorkBottom)
                {
                    int overflow = dwm3.Bottom - clampWorkBottom;
                    int actualH = dwm3.Bottom - dwm3.Top;
                    int desiredTop = Math.Max(clampWorkTop, dwm3.Top - overflow);
                    if (desiredTop + actualH > clampWorkBottom && clampWorkTop > int.MinValue)
                    {
                        desiredTop = clampWorkTop;
                    }
                    int shiftY = desiredTop - dwm3.Top;
                    if (shiftY != 0)
                    {
                        SetWindowPos(hwnd, IntPtr.Zero, wr3.Left, wr3.Top + shiftY, wr3.Right - wr3.Left, wr3.Bottom - wr3.Top, SWP_NOZORDER | SWP_NOACTIVATE);
                        Thread.Sleep(20);
                    }
                }
            }

            if (wasIconicOrZoomed)
            {
                RedrawWindow(hwnd, IntPtr.Zero, IntPtr.Zero, RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_FRAME);
            }

            RECT finalWr, finalDwm;
            GetWindowRect(hwnd, out finalWr);
            if (!TryGetDwmFrame(hwnd, out finalDwm)) finalDwm = finalWr;

            int actualW = finalDwm.Right - finalDwm.Left;
            int actualH2 = finalDwm.Bottom - finalDwm.Top;
            bool hitMinClamp = (actualW > (targetRight - targetLeft) + 4) || (actualH2 > (targetBottom - targetTop) + 4);

            return new MoveResultDto
            {
                Success = ok,
                Hwnd = hwnd,
                RequestedTarget = target,
                AppliedWindowRect = ToDto(finalWr),
                ActualDwmFrame = ToDto(finalDwm),
                HitMinSizeClamp = hitMinClamp,
                Message = ok ? (hitMinClamp ? "OK(ClampedByMinWindowSize)" : "OK") : ("SetWindowPos failed: " + Marshal.GetLastWin32Error())
            };
        }

        public static RectDto NudgeBottomEdgeTo(IntPtr hwnd, int targetBottom)
        {
            EnableDpiAwareness();
            if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return new RectDto();

            RECT wr, dwm;
            if (!GetWindowRect(hwnd, out wr)) return new RectDto();
            if (!TryGetDwmFrame(hwnd, out dwm)) dwm = wr;

            int delta = targetBottom - dwm.Bottom;
            if (delta > 0 && delta <= 24)
            {
                int newW = wr.Right - wr.Left;
                int newH = (wr.Bottom - wr.Top) + delta;
                SetWindowPos(hwnd, IntPtr.Zero, wr.Left, wr.Top, newW, newH, SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOMOVE);
                Thread.Sleep(20);
                if (GetWindowRect(hwnd, out wr))
                {
                    if (!TryGetDwmFrame(hwnd, out dwm)) dwm = wr;
                }
            }
            return ToDto(dwm);
        }

        public static IntPtr FindNearestExternalNormalWindow(IntPtr topBarHwnd, IntPtr[] aiHwnds, IntPtr backdropHwnd)
        {
            var managedSet = BuildManagedSet(topBarHwnd, aiHwnds, backdropHwnd);
            IntPtr found = IntPtr.Zero;
            EnumWindows((hWnd, lParam) =>
            {
                if (IsExternalNormalBlockingWindow(hWnd, managedSet))
                {
                    found = hWnd;
                    return false;
                }
                return true;
            }, IntPtr.Zero);
            return found;
        }

        /// <summary>
        /// 带有 WS_EX_TOOLWINDOW 的窗口在最小化后会被 Windows 停靠在桌面底边（形如黑/白药丸残影）。
        /// 将已最小化的工具窗移到 (-32000, -32000)，既彻底消除底边残影，又保持 IsIconic/IsWindowVisible 与还原坐标不受影响。
        /// </summary>
        public static bool ParkMinimizedToolWindowOffscreen(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd) || !IsIconic(hWnd)) return false;
            long exStyle = GetExStyle(hWnd);
            if ((exStyle & WS_EX_TOOLWINDOW) == 0) return false;
            RECT r;
            if (GetWindowRect(hWnd, out r) && r.Left <= -30000 && r.Top <= -30000) return true;
            return SetWindowPos(hWnd, IntPtr.Zero, -32000, -32000, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        }

        // 同步最小化 + 校验 + 补发 WM_SYSCOMMAND，确保 ·藏 槽位绝不留在桌面遮挡
        public static bool ForceMinimize(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd)) return false;
            try
            {
                if (IsIconic(hWnd))
                {
                    ParkMinimizedToolWindowOffscreen(hWnd);
                    return true;
                }
                // 只用异步 ShowWindow / 投递消息：对繁忙的 Electron 窗口，同步 ShowWindow 可能阻塞数分钟
                ShowWindowAsync(hWnd, SW_MINIMIZE);
                for (int i = 0; i < 6; i++)
                {
                    Thread.Sleep(25);
                    if (IsIconic(hWnd))
                    {
                        ParkMinimizedToolWindowOffscreen(hWnd);
                        return true;
                    }
                }
                PostMessage(hWnd, (uint)WM_SYSCOMMAND, (IntPtr)SC_MINIMIZE, IntPtr.Zero);
                for (int i = 0; i < 8; i++)
                {
                    Thread.Sleep(25);
                    if (IsIconic(hWnd))
                    {
                        ParkMinimizedToolWindowOffscreen(hWnd);
                        return true;
                    }
                }
                if (IsIconic(hWnd))
                {
                    ParkMinimizedToolWindowOffscreen(hWnd);
                    return true;
                }
                return false;
            }
            catch
            {
                return false;
            }
        }

        public static void MinimizeWindows(IntPtr[] hwnds)
        {
            if (hwnds == null) return;
            bool anyPending = false;
            foreach (IntPtr h in hwnds)
            {
                if (h == IntPtr.Zero || !IsWindow(h)) continue;
                if (IsIconic(h))
                {
                    ParkMinimizedToolWindowOffscreen(h);
                }
                else
                {
                    ShowWindowAsync(h, SW_MINIMIZE);
                    anyPending = true;
                }
            }
            if (!anyPending) return;
            for (int i = 0; i < 8; i++)
            {
                Thread.Sleep(25);
                bool allIconic = true;
                foreach (IntPtr h in hwnds)
                {
                    if (h == IntPtr.Zero || !IsWindow(h)) continue;
                    if (IsIconic(h))
                    {
                        ParkMinimizedToolWindowOffscreen(h);
                    }
                    else
                    {
                        if (i == 3)
                        {
                            PostMessage(h, (uint)WM_SYSCOMMAND, (IntPtr)SC_MINIMIZE, IntPtr.Zero);
                        }
                        allIconic = false;
                    }
                }
                if (allIconic) break;
            }
        }

        public static void RestoreWindows(IntPtr[] hwnds)
        {
            if (hwnds == null) return;
            foreach (IntPtr h in hwnds)
            {
                if (h != IntPtr.Zero && IsWindow(h) && (IsIconic(h) || IsZoomed(h)))
                {
                    ShowWindowAsync(h, SW_RESTORE);
                    if ((GetExStyle(h) & WS_EX_TOOLWINDOW) != 0)
                    {
                        TrySetTaskbarTabVisible(h, false);
                    }
                    RedrawWindow(h, IntPtr.Zero, IntPtr.Zero, RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_FRAME);
                }
            }
        }

        // 静默复原：SW_SHOWNOACTIVATE 不会激活窗口，避免后台还原时触发任务栏闪烁（标红）
        public static void RestoreWindowsNoActivate(IntPtr[] hwnds)
        {
            if (hwnds == null) return;
            foreach (IntPtr h in hwnds)
            {
                if (h != IntPtr.Zero && IsWindow(h) && IsIconic(h))
                {
                    ShowWindowAsync(h, SW_SHOWNOACTIVATE);
                    if ((GetExStyle(h) & WS_EX_TOOLWINDOW) != 0)
                    {
                        TrySetTaskbarTabVisible(h, false);
                    }
                    RedrawWindow(h, IntPtr.Zero, IntPtr.Zero, RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_FRAME);
                }
            }
        }

        // 清除任务栏闪烁（FLASHW_STOP, uCount=0）；对无效句柄一律返回 false，绝不抛异常
        public static bool StopWindowFlash(IntPtr hwnd)
        {
            try
            {
                if (hwnd == IntPtr.Zero || !IsWindow(hwnd)) return false;
                FLASHWINFO fi = new FLASHWINFO();
                fi.cbSize = (uint)Marshal.SizeOf(typeof(FLASHWINFO));
                fi.hwnd = hwnd;
                fi.dwFlags = FLASHW_STOP;
                fi.uCount = 0;
                fi.dwTimeout = 0;
                return FlashWindowEx(ref fi);
            }
            catch
            {
                return false;
            }
        }

        // 批量清红，返回真正被清掉的窗口数
        public static int StopWindowFlashAll(IntPtr[] hwnds)
        {
            if (hwnds == null) return 0;
            int cleared = 0;
            foreach (IntPtr h in hwnds)
            {
                if (StopWindowFlash(h)) cleared++;
            }
            return cleared;
        }

        // 距上次键鼠输入的秒数（AFK 判定）；任何异常/回绕都安全返回 0
        public static uint GetUserIdleSeconds()
        {
            try
            {
                LASTINPUTINFO lii = new LASTINPUTINFO();
                lii.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
                lii.dwTime = 0;
                if (!GetLastInputInfo(ref lii)) return 0;
                uint now = unchecked((uint)Environment.TickCount);
                uint elapsed = unchecked(now - lii.dwTime);
                // ignored 是 32 位毫秒：旧写法 30u*24u*3600u = 2,592,000 毫秒（仅 43.2 分钟），
                // 会把挂机 43 分钟以上误判成「刚有输入」。这里按真实 30 天毫秒上限（ulong）比较。
                if ((ulong)elapsed > 30UL * 24UL * 3600UL * 1000UL) return 0;
                return elapsed / 1000u;
            }
            catch
            {
                return 0;
            }
        }

        private static HashSet<IntPtr> BuildManagedSet(IntPtr topBarHwnd, IntPtr[] aiHwnds)
        {
            return BuildManagedSet(topBarHwnd, aiHwnds, IntPtr.Zero);
        }

        private static HashSet<IntPtr> BuildManagedSet(IntPtr topBarHwnd, IntPtr[] aiHwnds, IntPtr backdropHwnd)
        {
            var set = new HashSet<IntPtr>();
            if (topBarHwnd != IntPtr.Zero) set.Add(topBarHwnd);
            if (backdropHwnd != IntPtr.Zero) set.Add(backdropHwnd);
            if (aiHwnds != null)
            {
                foreach (IntPtr h in aiHwnds)
                {
                    if (h != IntPtr.Zero) set.Add(h);
                }
            }
            return set;
        }

        private static bool IsExternalNormalBlockingWindow(IntPtr hWnd, HashSet<IntPtr> managedSet)
        {
            if (hWnd == IntPtr.Zero || !IsWindow(hWnd) || !IsWindowVisible(hWnd) || IsIconic(hWnd)) return false;
            if (managedSet != null && managedSet.Contains(hWnd)) return false;

            int cloaked = 0;
            if (DwmGetWindowAttribute(hWnd, DWMWA_CLOAKED, out cloaked, Marshal.SizeOf(typeof(int))) == 0 && cloaked != 0)
            {
                return false;
            }

            long exStyle = GetExStyle(hWnd);
            if ((exStyle & WS_EX_TOPMOST) != 0 || (exStyle & WS_EX_TOOLWINDOW) != 0) return false;
            if (GetWindowTextLength(hWnd) <= 0) return false;

            RECT r;
            if (!GetWindowRect(hWnd, out r)) return false;
            return (r.Right - r.Left) >= 80 && (r.Bottom - r.Top) >= 60;
        }

        public static bool IsNormalExternalCandidate(IntPtr hWnd)
        {
            return IsExternalNormalBlockingWindow(hWnd, null);
        }

        private static bool IsWindowCoveredByExternalNormal(IntPtr targetHwnd, HashSet<IntPtr> managedSet)
        {
            if (targetHwnd == IntPtr.Zero || !IsWindow(targetHwnd) || !IsWindowVisible(targetHwnd) || IsIconic(targetHwnd))
            {
                return false;
            }

            IntPtr cur = GetWindow(targetHwnd, GW_HWNDPREV);
            int guard = 0;
            while (cur != IntPtr.Zero && guard++ < 2048)
            {
                if (IsExternalNormalBlockingWindow(cur, managedSet))
                {
                    return true;
                }
                cur = GetWindow(cur, GW_HWNDPREV);
            }
            return false;
        }

        public static bool IsWindowCoveredByExternalNormal(IntPtr targetHwnd, IntPtr topBarHwnd, IntPtr[] aiHwnds)
        {
            return IsWindowCoveredByExternalNormal(targetHwnd, topBarHwnd, aiHwnds, IntPtr.Zero);
        }

        public static bool IsWindowCoveredByExternalNormal(IntPtr targetHwnd, IntPtr topBarHwnd, IntPtr[] aiHwnds, IntPtr backdropHwnd)
        {
            return IsWindowCoveredByExternalNormal(targetHwnd, BuildManagedSet(topBarHwnd, aiHwnds, backdropHwnd));
        }

        public static IntPtr[] GetCoveredAiWindows(IntPtr topBarHwnd, IntPtr[] aiHwnds)
        {
            return GetCoveredAiWindows(topBarHwnd, aiHwnds, IntPtr.Zero);
        }

        public static IntPtr[] GetCoveredAiWindows(IntPtr topBarHwnd, IntPtr[] aiHwnds, IntPtr backdropHwnd)
        {
            var covered = new List<IntPtr>();
            if (aiHwnds == null || aiHwnds.Length == 0) return covered.ToArray();

            var managedSet = BuildManagedSet(topBarHwnd, aiHwnds, backdropHwnd);
            var seen = new HashSet<IntPtr>();
            foreach (IntPtr h in aiHwnds)
            {
                if (h == IntPtr.Zero || h == topBarHwnd || h == backdropHwnd || !seen.Add(h)) continue;
                if (!IsWindow(h) || !IsWindowVisible(h) || IsIconic(h)) continue;
                if (IsWindowCoveredByExternalNormal(h, managedSet))
                {
                    covered.Add(h);
                }
            }
            return covered.ToArray();
        }

        public static bool IsWindowAbove(IntPtr upperHwnd, IntPtr lowerHwnd)
        {
            if (upperHwnd == IntPtr.Zero || lowerHwnd == IntPtr.Zero || upperHwnd == lowerHwnd) return false;
            if (!IsWindow(upperHwnd) || !IsWindow(lowerHwnd)) return false;

            IntPtr cur = GetWindow(lowerHwnd, GW_HWNDPREV);
            int guard = 0;
            while (cur != IntPtr.Zero && guard++ < 2048)
            {
                if (cur == upperHwnd) return true;
                cur = GetWindow(cur, GW_HWNDPREV);
            }
            return false;
        }

        private static void PunchWindowToTopNonTopmost(IntPtr hWnd, uint syncFlags)
        {
            SetWindowPos(hWnd, HWND_TOPMOST, 0, 0, 0, 0, syncFlags);
            SetWindowPos(hWnd, HWND_NOTOPMOST, 0, 0, 0, 0, syncFlags);
            SetWindowPos(hWnd, HWND_TOP, 0, 0, 0, 0, syncFlags);
        }

        public static void BringGroupToFront(IntPtr topBarHwnd, IntPtr[] aiHwnds, IntPtr anchorHwnd)
        {
            BringGroupToFront(topBarHwnd, aiHwnds, anchorHwnd, IntPtr.Zero, false);
        }

        public static void BringGroupToFront(IntPtr topBarHwnd, IntPtr[] aiHwnds, IntPtr anchorHwnd, bool asyncTopBar)
        {
            BringGroupToFront(topBarHwnd, aiHwnds, anchorHwnd, IntPtr.Zero, asyncTopBar);
        }

        public static void BringGroupToFront(IntPtr topBarHwnd, IntPtr[] aiHwnds, IntPtr anchorHwnd, IntPtr backdropHwnd, bool asyncTopBar)
        {
            uint syncFlags = SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE;
            uint topFlags = asyncTopBar ? (syncFlags | SWP_ASYNCWINDOWPOS) : syncFlags;
            var managedSet = BuildManagedSet(topBarHwnd, aiHwnds, backdropHwnd);

            var validAi = new List<IntPtr>();
            var seen = new HashSet<IntPtr>();
            if (aiHwnds != null)
            {
                foreach (IntPtr h in aiHwnds)
                {
                    if (h == IntPtr.Zero || h == topBarHwnd || h == backdropHwnd || !seen.Add(h)) continue;
                    if (IsWindow(h) && IsWindowVisible(h) && !IsIconic(h))
                    {
                        validAi.Add(h);
                    }
                }
            }

            var orderedAi = new List<IntPtr>(validAi.Count);
            bool anchorInValid = false;
            foreach (IntPtr h in validAi)
            {
                if (h == anchorHwnd)
                {
                    anchorInValid = true;
                    continue;
                }
                orderedAi.Add(h);
            }
            if (anchorInValid)
            {
                orderedAi.Add(anchorHwnd);
            }

            bool topBarValid = (topBarHwnd != IntPtr.Zero && IsWindow(topBarHwnd) && IsWindowVisible(topBarHwnd) && !IsIconic(topBarHwnd));

            // Pass 1: Synchronous non-topmost HWND_TOP raise for all AI windows and TopBar
            foreach (IntPtr h in orderedAi)
            {
                SetWindowPos(h, HWND_TOP, 0, 0, 0, 0, syncFlags);
            }
            if (topBarValid)
            {
                SetWindowPos(topBarHwnd, HWND_TOP, 0, 0, 0, 0, topFlags);
            }

            // Pass 2: Force-punch any managed foreground window still covered by an external normal window
            IntPtr lastPunched = IntPtr.Zero;
            foreach (IntPtr h in orderedAi)
            {
                if (IsWindowCoveredByExternalNormal(h, managedSet))
                {
                    PunchWindowToTopNonTopmost(h, syncFlags);
                    lastPunched = h;
                }
            }

            if (anchorInValid && lastPunched != IntPtr.Zero && lastPunched != anchorHwnd)
            {
                SetWindowPos(anchorHwnd, HWND_TOP, 0, 0, 0, 0, syncFlags);
                if (IsWindowCoveredByExternalNormal(anchorHwnd, managedSet))
                {
                    PunchWindowToTopNonTopmost(anchorHwnd, syncFlags);
                }
            }

            if (topBarValid && IsWindowCoveredByExternalNormal(topBarHwnd, managedSet))
            {
                PunchWindowToTopNonTopmost(topBarHwnd, topFlags);
            }

            // Safety sweep: ensure neither AI windows nor TopBar nor Backdrop retain WS_EX_TOPMOST
            foreach (IntPtr h in orderedAi)
            {
                EnsureNonTopmost(h, syncFlags);
            }
            EnsureNonTopmost(topBarHwnd, topFlags);
            EnsureNonTopmost(backdropHwnd, topFlags);

            // Atomic insertion of Backdrop directly underneath the lowest managed AI window (never HWND_TOPMOST or async topBarHwnd)
            if (backdropHwnd != IntPtr.Zero && IsWindow(backdropHwnd) && IsWindowVisible(backdropHwnd) && !IsIconic(backdropHwnd))
            {
                if (orderedAi.Count > 0)
                {
                    IntPtr lowestAiHwnd = orderedAi[0];
                    for (int i = 1; i < orderedAi.Count; i++)
                    {
                        if (IsWindowAbove(lowestAiHwnd, orderedAi[i]))
                        {
                            lowestAiHwnd = orderedAi[i];
                        }
                    }
                    SetWindowPos(backdropHwnd, lowestAiHwnd, 0, 0, 0, 0, topFlags);
                }
                else if (topBarValid)
                {
                    SetWindowPos(backdropHwnd, topBarHwnd, 0, 0, 0, 0, topFlags);
                }
                else
                {
                    SetWindowPos(backdropHwnd, HWND_TOP, 0, 0, 0, 0, topFlags);
                }
            }
        }

        public static void CaptureRegion(int left, int top, int width, int height, string filePath)
        {
            EnableDpiAwareness();
            using (var bmp = new Bitmap(width, height, PixelFormat.Format32bppArgb))
            {
                using (var g = Graphics.FromImage(bmp))
                {
                    g.CopyFromScreen(left, top, 0, 0, new Size(width, height), CopyPixelOperation.SourceCopy);
                }
                bmp.Save(filePath, ImageFormat.Png);
            }
        }

        public static void CaptureCompositeWindows(IntPtr[] hwnds, int screenW, int screenH, int workBottom, string filePath)
        {
            EnableDpiAwareness();
            using (var canvas = new Bitmap(screenW, screenH, PixelFormat.Format32bppArgb))
            using (var g = Graphics.FromImage(canvas))
            {
                g.Clear(Color.FromArgb(15, 17, 24));
                foreach (IntPtr hwnd in hwnds)
                {
                    if (hwnd == IntPtr.Zero || !IsWindow(hwnd) || !IsWindowVisible(hwnd)) continue;
                    RECT wr, dwm;
                    if (!GetWindowRect(hwnd, out wr)) continue;
                    if (!TryGetDwmFrame(hwnd, out dwm)) dwm = wr;

                    int winW = wr.Right - wr.Left;
                    int winH = wr.Bottom - wr.Top;
                    if (winW <= 0 || winH <= 0) continue;

                    using (var winBmp = new Bitmap(winW, winH, PixelFormat.Format32bppArgb))
                    {
                        using (var wg = Graphics.FromImage(winBmp))
                        {
                            IntPtr hdc = wg.GetHdc();
                            try
                            {
                                PrintWindow(hwnd, hdc, 2);
                            }
                            finally
                            {
                                wg.ReleaseHdc(hdc);
                            }
                        }

                        int cropX = Math.Max(0, dwm.Left - wr.Left);
                        int cropY = Math.Max(0, dwm.Top - wr.Top);
                        int dwmW = Math.Max(1, dwm.Right - dwm.Left);
                        int dwmH = Math.Max(1, dwm.Bottom - dwm.Top);
                        var srcRect = new Rectangle(cropX, cropY, Math.Min(dwmW, winW - cropX), Math.Min(dwmH, winH - cropY));
                        var dstRect = new Rectangle(dwm.Left, dwm.Top, srcRect.Width, srcRect.Height);
                        g.DrawImage(winBmp, dstRect, srcRect, GraphicsUnit.Pixel);
                    }
                }

                if (workBottom < screenH)
                {
                    using (var barBrush = new SolidBrush(Color.FromArgb(230, 28, 32, 44)))
                    using (var txtBrush = new SolidBrush(Color.FromArgb(220, 209, 213, 219)))
                    using (var font = new Font("Segoe UI", 16, FontStyle.Bold))
                    {
                        g.FillRectangle(barBrush, 0, workBottom, screenW, screenH - workBottom);
                        g.DrawString("Taskbar Area (Reserved WorkArea Boundary)", font, txtBrush, 24, workBottom + 24);
                    }
                }
                canvas.Save(filePath, ImageFormat.Png);
            }
        }
    }

    public sealed class AltTabStyleBackupEntry
    {
        public long HwndValue { get; set; }
        public long OriginalExStyle { get; set; }
    }

    public sealed class AltTabStyleManager : IDisposable
    {
        private readonly ConcurrentDictionary<IntPtr, long> _savedExStyles = new ConcurrentDictionary<IntPtr, long>();

        public void LoadBackupEntries(AltTabStyleBackupEntry[] entries)
        {
            if (entries == null) return;
            foreach (var e in entries)
            {
                if (e == null || e.HwndValue == 0) continue;
                IntPtr h = new IntPtr(e.HwndValue);
                if (Win32Api.IsWindow(h))
                {
                    _savedExStyles.TryAdd(h, e.OriginalExStyle);
                }
            }
        }

        public List<AltTabStyleBackupEntry> ApplySingleAltTabStyles(IntPtr topBarHwnd, IntPtr[] aiHwnds)
        {
            if (topBarHwnd != IntPtr.Zero && Win32Api.IsWindow(topBarHwnd))
            {
                Win32Api.ApplySingleAltTabWindowFlags(topBarHwnd, true);
            }

            if (aiHwnds != null)
            {
                foreach (IntPtr h in aiHwnds)
                {
                    if (h == IntPtr.Zero || h == topBarHwnd || !Win32Api.IsWindow(h)) continue;
                    if (!_savedExStyles.ContainsKey(h))
                    {
                        long orig = Win32Api.GetWindowExStyle(h);
                        const long wsExTool = 0x00000080L;
                        const long wsExApp = 0x00040000L;
                        long safeOrig = ((orig & wsExTool) != 0) ? ((orig & ~wsExTool) | wsExApp) : orig;
                        _savedExStyles.TryAdd(h, safeOrig);
                    }
                    Win32Api.ApplySingleAltTabWindowFlags(h, false);
                    Win32Api.TrySetWindowCornerPreference(h, 0);
                }
            }

            foreach (IntPtr deadKey in _savedExStyles.Keys)
            {
                if (!Win32Api.IsWindow(deadKey))
                {
                    long removed;
                    _savedExStyles.TryRemove(deadKey, out removed);
                }
            }

            return GetBackupSnapshot();
        }

        public List<AltTabStyleBackupEntry> GetBackupSnapshot()
        {
            var list = new List<AltTabStyleBackupEntry>();
            foreach (var kv in _savedExStyles)
            {
                list.Add(new AltTabStyleBackupEntry
                {
                    HwndValue = kv.Key.ToInt64(),
                    OriginalExStyle = kv.Value
                });
            }
            return list;
        }

        public void EnsureTrackedHiddenFromTaskbar(IntPtr topBarHwnd)
        {
            foreach (IntPtr h in _savedExStyles.Keys)
            {
                if (h == IntPtr.Zero || h == topBarHwnd || !Win32Api.IsWindow(h)) continue;
                Win32Api.ApplySingleAltTabWindowFlags(h, false);
            }
        }

        public int RestoreAllStyles()
        {
            int count = 0;
            foreach (IntPtr h in _savedExStyles.Keys)
            {
                long orig;
                if (_savedExStyles.TryRemove(h, out orig) && Win32Api.IsWindow(h))
                {
                    Win32Api.SetWindowExStyle(h, orig);
                    if (Win32Api.IsWindowVisible(h))
                    {
                        Win32Api.TrySetTaskbarTabVisible(h, true);
                    }
                    Win32Api.TrySetWindowCornerPreference(h, 0);
                    Win32Api.SetWindowMoveResizeLocked(h, false);
                    count++;
                }
            }
            return count;
        }

        public void Dispose()
        {
            RestoreAllStyles();
        }
    }

    public sealed class ForegroundLinkController : IDisposable
    {
        private const uint EVENT_SYSTEM_FOREGROUND = 0x0003;
        private const uint EVENT_SYSTEM_MOVESIZESTART = 0x000A;
        private const uint EVENT_SYSTEM_MOVESIZEEND = 0x000B;
        private const uint WINEVENT_OUTOFCONTEXT = 0x0000;
        private const uint GA_ROOT = 2;

        private readonly object _sync = new object();
        private readonly Win32Api.WinEventDelegate _procDelegate;
        private readonly Win32Api.WinEventDelegate _moveStartProcDelegate;
        private readonly Win32Api.WinEventDelegate _moveProcDelegate;
        private readonly System.Threading.Timer _verifyTimer;
        private volatile SynchronizationContext _uiSyncContext;
        private IntPtr _hookHandle = IntPtr.Zero;
        private IntPtr _moveStartHookHandle = IntPtr.Zero;
        private IntPtr _moveHookHandle = IntPtr.Zero;
        private volatile bool _moveSizeLocked = false;
        private IntPtr _topBarHwnd = IntPtr.Zero;
        private IntPtr _backdropHwnd = IntPtr.Zero;
        private IntPtr _settingsHwnd = IntPtr.Zero;
        private IntPtr[] _aiHwnds = new IntPtr[0];
        private HashSet<IntPtr> _managedSet = new HashSet<IntPtr>();
        private volatile bool _enabled = true;
        private volatile bool _singleAltTabMode = true;
        private volatile bool _lastForegroundWasManaged = false;
        private volatile bool _disposed = false;
        private IntPtr _prevForegroundHwnd = IntPtr.Zero;
        private long _suppressDirectExitUntilTicks = 0;
        private int _inCallback = 0;
        private int _inVerify = 0;
        private long _lastRaiseTicks = 0;

        // 计数器全部走 Interlocked：OnWinEvent / OnVerifyTimer 会在不同线程上并发自增
        private long _raiseTriggerCount;
        private long _debounceBypassCount;
        private long _delayedVerifyFixCount;
        private long _directAltTabExitCount;
        public long RaiseTriggerCount { get { return Interlocked.Read(ref _raiseTriggerCount); } }
        public long DebounceBypassCount { get { return Interlocked.Read(ref _debounceBypassCount); } }
        public long DelayedVerifyFixCount { get { return Interlocked.Read(ref _delayedVerifyFixCount); } }
        public long DirectAltTabExitCount { get { return Interlocked.Read(ref _directAltTabExitCount); } }
        public IntPtr LastActiveHwnd { get; private set; }
        public IntPtr LastActiveAiHwnd { get; private set; }
        public IntPtr LastExternalHwnd { get; private set; }
        public bool IsHookActive { get { return _hookHandle != IntPtr.Zero; } }
        public bool Enabled { get { return _enabled; } }

        public event Action<IntPtr> ManagedWindowMoveSizeStarted;
        public event Action<IntPtr> ManagedWindowMoveSizeEnded;
        public event Action<IntPtr> ActiveAiWindowChanged;

        public void SetMoveSizeLocked(bool locked)
        {
            _moveSizeLocked = locked;
        }

        public ForegroundLinkController()
        {
            _procDelegate = new Win32Api.WinEventDelegate(OnWinEvent);
            _moveStartProcDelegate = new Win32Api.WinEventDelegate(OnMoveStartWinEvent);
            _moveProcDelegate = new Win32Api.WinEventDelegate(OnMoveSizeWinEvent);
            _verifyTimer = new System.Threading.Timer(OnVerifyTimer, null, Timeout.Infinite, Timeout.Infinite);
        }

        public bool Start(IntPtr topBarHwnd, IntPtr[] aiHwnds, bool enabled, bool singleAltTabMode)
        {
            var curCtx = SynchronizationContext.Current;
            if (curCtx != null)
            {
                _uiSyncContext = curCtx;
            }
            UpdateManagedWindows(topBarHwnd, aiHwnds);
            _enabled = enabled;
            _singleAltTabMode = singleAltTabMode;

            IntPtr fg = Win32Api.GetActiveForegroundWindow();
            IntPtr fgRoot = (fg != IntPtr.Zero) ? Win32Api.GetAncestor(fg, GA_ROOT) : IntPtr.Zero;
            if (fgRoot == IntPtr.Zero) fgRoot = fg;
            lock (_sync)
            {
                _lastForegroundWasManaged = (fgRoot != IntPtr.Zero && _managedSet.Contains(fgRoot));
            }

            if (_hookHandle == IntPtr.Zero)
            {
                _hookHandle = Win32Api.SetWinEventHook(
                    EVENT_SYSTEM_FOREGROUND,
                    EVENT_SYSTEM_FOREGROUND,
                    IntPtr.Zero,
                    _procDelegate,
                    0,
                    0,
                    WINEVENT_OUTOFCONTEXT);
            }
            if (_moveStartHookHandle == IntPtr.Zero)
            {
                _moveStartHookHandle = Win32Api.SetWinEventHook(
                    EVENT_SYSTEM_MOVESIZESTART,
                    EVENT_SYSTEM_MOVESIZESTART,
                    IntPtr.Zero,
                    _moveStartProcDelegate,
                    0,
                    0,
                    WINEVENT_OUTOFCONTEXT);
            }
            if (_moveHookHandle == IntPtr.Zero)
            {
                _moveHookHandle = Win32Api.SetWinEventHook(
                    EVENT_SYSTEM_MOVESIZEEND,
                    EVENT_SYSTEM_MOVESIZEEND,
                    IntPtr.Zero,
                    _moveProcDelegate,
                    0,
                    0,
                    WINEVENT_OUTOFCONTEXT);
            }
            return _hookHandle != IntPtr.Zero;
        }

        public bool Start(IntPtr topBarHwnd, IntPtr[] aiHwnds, bool enabled)
        {
            return Start(topBarHwnd, aiHwnds, enabled, true);
        }

        public void SetBackdropWindow(IntPtr backdropHwnd)
        {
            lock (_sync)
            {
                _backdropHwnd = backdropHwnd;
                _managedSet = BuildControllerManagedSet(_topBarHwnd, _aiHwnds, _backdropHwnd, _settingsHwnd);
            }
        }

        // 把「设置中心」注册为 Agent工作台 自有窗口：点击设置窗内部控件不会被视为「切到外部软件」。
        public void SetSettingsWindow(IntPtr settingsHwnd)
        {
            lock (_sync)
            {
                _settingsHwnd = settingsHwnd;
                _managedSet = BuildControllerManagedSet(_topBarHwnd, _aiHwnds, _backdropHwnd, _settingsHwnd);
            }
        }

        public void ClearSettingsWindow()
        {
            lock (_sync)
            {
                _settingsHwnd = IntPtr.Zero;
                _managedSet = BuildControllerManagedSet(_topBarHwnd, _aiHwnds, _backdropHwnd, IntPtr.Zero);
            }
        }

        public IntPtr SettingsWindowHwnd
        {
            get
            {
                lock (_sync)
                {
                    return _settingsHwnd;
                }
            }
        }

        private static HashSet<IntPtr> BuildControllerManagedSet(IntPtr topBar, IntPtr[] aiHwnds, IntPtr backdrop)
        {
            return BuildControllerManagedSet(topBar, aiHwnds, backdrop, IntPtr.Zero);
        }

        private static HashSet<IntPtr> BuildControllerManagedSet(IntPtr topBar, IntPtr[] aiHwnds, IntPtr backdrop, IntPtr settings)
        {
            var nextSet = new HashSet<IntPtr>();
            if (topBar != IntPtr.Zero && Win32Api.IsWindow(topBar)) nextSet.Add(topBar);
            if (backdrop != IntPtr.Zero && Win32Api.IsWindow(backdrop)) nextSet.Add(backdrop);
            if (settings != IntPtr.Zero && Win32Api.IsWindow(settings)) nextSet.Add(settings);
            if (aiHwnds != null)
            {
                foreach (IntPtr h in aiHwnds)
                {
                    if (h != IntPtr.Zero) nextSet.Add(h);
                }
            }
            return nextSet;
        }

        public void UpdateManagedWindows(IntPtr topBarHwnd, IntPtr[] aiHwnds)
        {
            lock (_sync)
            {
                UpdateManagedWindows(topBarHwnd, aiHwnds, _backdropHwnd);
            }
        }

        public void UpdateManagedWindows(IntPtr topBarHwnd, IntPtr[] aiHwnds, IntPtr backdropHwnd)
        {
            lock (_sync)
            {
                _topBarHwnd = topBarHwnd;
                _backdropHwnd = backdropHwnd;
                var nextAi = new List<IntPtr>();
                var seen = new HashSet<IntPtr>();

                if (aiHwnds != null)
                {
                    foreach (IntPtr h in aiHwnds)
                    {
                        if (h == IntPtr.Zero || h == _topBarHwnd || h == _backdropHwnd || h == _settingsHwnd || !Win32Api.IsWindow(h)) continue;
                        if (seen.Add(h))
                        {
                            nextAi.Add(h);
                        }
                    }
                }

                _aiHwnds = nextAi.ToArray();
                _managedSet = BuildControllerManagedSet(_topBarHwnd, _aiHwnds, _backdropHwnd, _settingsHwnd);
                if (LastActiveAiHwnd == IntPtr.Zero || !seen.Contains(LastActiveAiHwnd) || LastActiveAiHwnd == _topBarHwnd || LastActiveAiHwnd == _backdropHwnd || !Win32Api.IsWindow(LastActiveAiHwnd))
                {
                    lock (_sync) { LastActiveAiHwnd = _aiHwnds.Length > 0 ? _aiHwnds[0] : IntPtr.Zero; }
                }
            }
        }

        public void SetEnabled(bool enabled)
        {
            _enabled = enabled;
        }

        public void SetSingleAltTabMode(bool singleAltTabMode)
        {
            _singleAltTabMode = singleAltTabMode;
        }

        public void SuppressDirectExitBriefly(int ms)
        {
            if (ms <= 0) ms = 350;
            _suppressDirectExitUntilTicks = Stopwatch.GetTimestamp() + (Stopwatch.Frequency * ms) / 1000L;
        }

        public void SuppressDirectExitBriefly()
        {
            SuppressDirectExitBriefly(350);
        }

        public static bool EvaluateSingleAltTabDirectExit(
            bool prevWasAiWindow,
            bool targetIsTopBar,
            bool singleAltTabMode,
            bool cursorInTopBar,
            bool cursorInTaskbar,
            bool leftButtonDown,
            bool suppressed)
        {
            return prevWasAiWindow
                && targetIsTopBar
                && singleAltTabMode
                && !cursorInTopBar
                && !cursorInTaskbar
                && !leftButtonDown
                && !suppressed;
        }

        public void ScheduleDelayedZOrderVerify()
        {
            if (_disposed) return;
            try
            {
                _verifyTimer.Change(80, Timeout.Infinite);
            }
            catch (ObjectDisposedException)
            {
            }
        }

        private void OnVerifyTimer(object state)
        {
            if (_disposed) return;
            SynchronizationContext ctx = _uiSyncContext;
            if (ctx != null)
            {
                try
                {
                    // Post 成功就结束：绝不在后台线程回退执行同步 SetWindowPos
                    ctx.Post(_ => { VerifyZOrderNow(); }, null);
                }
                catch
                {
                    // Post 失败说明 UI 消息泵已不可用（关窗/退出中）。此时直接放弃这一拍，
                    // 回退到后台线程做同步 Z 序操作会和 UI 线程互等，宁可漏一次校验。
                }
                return;
            }
            // 没有同步上下文（后台线程直触发）：整条链路都走异步置顶，避免跨线程同步 SetWindowPos 卡死
            VerifyZOrderNow(true);
        }

        public bool VerifyZOrderNow(bool asyncTopBar = false)
        {
            if (_disposed || !_enabled || !IsHookActive) return false;
            if (Interlocked.CompareExchange(ref _inVerify, 1, 0) != 0) return false;

            try
            {
                IntPtr fg = Win32Api.GetActiveForegroundWindow();
                IntPtr fgRoot = (fg != IntPtr.Zero) ? Win32Api.GetAncestor(fg, GA_ROOT) : IntPtr.Zero;
                if (fgRoot == IntPtr.Zero) fgRoot = fg;

                IntPtr topBar;
                IntPtr backdrop;
                IntPtr[] aiList;
                IntPtr lastAi;
                IntPtr settingsHwndNow = IntPtr.Zero;
                bool stillInWorkspace;
                lock (_sync)
                {
                    stillInWorkspace = (fgRoot != IntPtr.Zero) ? _managedSet.Contains(fgRoot) : _lastForegroundWasManaged;
                    topBar = _topBarHwnd;
                    backdrop = _backdropHwnd;
                    aiList = _aiHwnds;
                    lastAi = LastActiveAiHwnd;
                    // 设置中心必须一起快照：否则 80ms 延迟校验会把设置窗压到 AI 窗底层
                    settingsHwndNow = _settingsHwnd;
                }

                if (!stillInWorkspace) return false;
                // 设置中心可见或正被它占住前台：这一拍一律不抢 Z 序
                if (settingsHwndNow != IntPtr.Zero && (fgRoot == settingsHwndNow || Win32Api.IsWindowVisible(settingsHwndNow))) return false;

                bool needsFix = Win32Api.GetCoveredAiWindows(topBar, aiList, backdrop).Length > 0
                    || Win32Api.IsWindowCoveredByExternalNormal(topBar, topBar, aiList, backdrop);

                if (!needsFix && backdrop != IntPtr.Zero && Win32Api.IsWindow(backdrop) && Win32Api.IsWindowVisible(backdrop) && !Win32Api.IsIconic(backdrop))
                {
                    if (Win32Api.IsWindowCoveredByExternalNormal(backdrop, topBar, aiList, backdrop) || Win32Api.IsWindowAbove(backdrop, topBar))
                    {
                        needsFix = true;
                    }
                    else
                    {
                        foreach (IntPtr h in aiList)
                        {
                            if (h != IntPtr.Zero && Win32Api.IsWindowAbove(backdrop, h))
                            {
                                needsFix = true;
                                break;
                            }
                        }
                    }
                }

                if (needsFix)
                {
                    IntPtr preferred = (fgRoot != IntPtr.Zero && fgRoot != topBar && fgRoot != backdrop && Win32Api.IsWindow(fgRoot) && Win32Api.IsWindowVisible(fgRoot) && !Win32Api.IsIconic(fgRoot))
                        ? fgRoot
                        : lastAi;
                    IntPtr anchor = ResolveTargetAiWindow(preferred, aiList);
                    Win32Api.BringGroupToFront(topBar, aiList, anchor, backdrop, asyncTopBar);
                    Interlocked.Increment(ref _delayedVerifyFixCount);
                    return true;
                }
                return false;
            }
            catch
            {
                return false;
            }
            finally
            {
                Interlocked.Exchange(ref _inVerify, 0);
            }
        }

        private static IntPtr ResolveTargetAiWindow(IntPtr preferred, IntPtr[] aiList)
        {
            if (preferred != IntPtr.Zero && Win32Api.IsWindow(preferred) && Win32Api.IsWindowVisible(preferred) && !Win32Api.IsIconic(preferred))
            {
                return preferred;
            }
            if (aiList != null)
            {
                foreach (IntPtr h in aiList)
                {
                    if (h != IntPtr.Zero && Win32Api.IsWindow(h) && Win32Api.IsWindowVisible(h) && !Win32Api.IsIconic(h))
                    {
                        return h;
                    }
                }
            }
            return IntPtr.Zero;
        }

        public bool SwitchBetweenWorkspaceAndExternal()
        {
            IntPtr cur = Win32Api.GetActiveForegroundWindow();
            IntPtr root = (cur != IntPtr.Zero) ? Win32Api.GetAncestor(cur, GA_ROOT) : IntPtr.Zero;
            if (root == IntPtr.Zero) root = cur;

            bool inWorkspace;
            IntPtr topBar;
            IntPtr backdrop;
            IntPtr[] aiList;
            IntPtr ext;
            IntPtr aiTarget;
            lock (_sync)
            {
                inWorkspace = _managedSet.Contains(root);
                topBar = _topBarHwnd;
                backdrop = _backdropHwnd;
                aiList = _aiHwnds;
                ext = LastExternalHwnd;
                aiTarget = LastActiveAiHwnd;
            }

            if (inWorkspace)
            {
                if (ext != IntPtr.Zero && Win32Api.IsWindow(ext) && Win32Api.IsWindowVisible(ext))
                {
                    return Win32Api.SetForegroundWindow(ext);
                }
                return false;
            }
            else
            {
                SuppressDirectExitBriefly(350);
                _lastForegroundWasManaged = true;
                _lastRaiseTicks = Stopwatch.GetTimestamp();
                IntPtr anchor = ResolveTargetAiWindow(aiTarget, aiList);
                Win32Api.BringGroupToFront(topBar, aiList, anchor, backdrop, false);
                bool ok = (anchor != IntPtr.Zero)
                    ? Win32Api.SetForegroundWindow(anchor)
                    : ((topBar != IntPtr.Zero) && Win32Api.SetForegroundWindow(topBar));
                ScheduleDelayedZOrderVerify();
                return ok;
            }
        }

        private void OnWinEvent(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime)
        {
            if (_disposed || hwnd == IntPtr.Zero) return;
            if (Interlocked.CompareExchange(ref _inCallback, 1, 0) != 0) return;

            try
            {
                if (_uiSyncContext == null)
                {
                    var curCtx = SynchronizationContext.Current;
                    if (curCtx != null) _uiSyncContext = curCtx;
                }

                IntPtr root = Win32Api.GetAncestor(hwnd, GA_ROOT);
                if (root == IntPtr.Zero) root = hwnd;

                IntPtr topBar;
                IntPtr backdrop;
                IntPtr settings;
                IntPtr[] aiList;
                bool isManaged;
                IntPtr lastAi;
                lock (_sync)
                {
                    isManaged = _managedSet.Contains(root);
                    topBar = _topBarHwnd;
                    backdrop = _backdropHwnd;
                    settings = _settingsHwnd;
                    aiList = _aiHwnds;
                    lastAi = LastActiveAiHwnd;
                }

                if (!isManaged)
                {
                    _lastForegroundWasManaged = false;
                    Win32Api.EnsureNonTopmost(topBar);
                    Win32Api.EnsureNonTopmost(backdrop);
                    if (Win32Api.IsNormalExternalCandidate(root))
                    {
                        lock (_sync) { LastExternalHwnd = root; _prevForegroundHwnd = root; }
                    }
                    return;
                }

                // 设置中心是 Agent工作台 自有窗口：只认作工作台仍在前台，不做任何 Z 轴抬升/收起动作
                if (settings != IntPtr.Zero && root == settings)
                {
                    _lastForegroundWasManaged = true;
                    _prevForegroundHwnd = root;
                    return;
                }

                IntPtr prevFg = _prevForegroundHwnd;
                _prevForegroundHwnd = root;

                bool prevWasAiWindow = false;
                if (prevFg != IntPtr.Zero && prevFg != topBar && prevFg != backdrop && aiList != null)
                {
                    foreach (IntPtr ah in aiList)
                    {
                        if (ah == prevFg) { prevWasAiWindow = true; break; }
                    }
                }

                long curTicks = Stopwatch.GetTimestamp();
                bool suppressed = curTicks < _suppressDirectExitUntilTicks;
                if (EvaluateSingleAltTabDirectExit(
                    prevWasAiWindow,
                    root == topBar,
                    _singleAltTabMode,
                    Win32Api.IsCursorInsideWindow(topBar),
                    Win32Api.IsCursorInsideTaskbar(),
                    Win32Api.IsLeftMouseButtonDown(),
                    suppressed))
                {
                    IntPtr extTarget = (LastExternalHwnd != IntPtr.Zero && Win32Api.IsWindow(LastExternalHwnd) && Win32Api.IsWindowVisible(LastExternalHwnd) && !Win32Api.IsIconic(LastExternalHwnd))
                        ? LastExternalHwnd
                        : Win32Api.FindNearestExternalNormalWindow(topBar, aiList, backdrop);
                    if (extTarget != IntPtr.Zero && Win32Api.IsWindow(extTarget))
                    {
                        _prevForegroundHwnd = extTarget;
                        _lastForegroundWasManaged = false;
                        Win32Api.EnsureNonTopmost(topBar);
                        Win32Api.EnsureNonTopmost(backdrop);
                        Interlocked.Increment(ref _directAltTabExitCount);
                        Win32Api.SetForegroundWindow(extTarget);
                        return;
                    }
                }

                bool comingFromExternal = !_lastForegroundWasManaged;
                _lastForegroundWasManaged = true;

                if (root != topBar && root != backdrop && (settings == IntPtr.Zero || root != settings))
                {
                    if (LastActiveAiHwnd != root)
                    {
                        lock (_sync) { LastActiveAiHwnd = root; }
                        var activeHandler = ActiveAiWindowChanged;
                        if (activeHandler != null)
                        {
                            var actx = _uiSyncContext;
                            if (actx != null)
                            {
                                actx.Post(_ => { try { activeHandler(root); } catch { } }, null);
                            }
                            else
                            {
                                try { activeHandler(root); } catch { }
                            }
                        }
                    }
                }

                if (!_enabled) return;

                long now = curTicks;
                long elapsedMs = (_lastRaiseTicks == 0) ? 1000 : ((now - _lastRaiseTicks) * 1000L / Stopwatch.Frequency);
                if (elapsedMs < 150)
                {
                    if (!comingFromExternal) return;
                    Interlocked.Increment(ref _debounceBypassCount);
                }

                _lastRaiseTicks = now;
                LastActiveHwnd = root;
                Interlocked.Increment(ref _raiseTriggerCount);

                if (root == topBar && _singleAltTabMode)
                {
                    IntPtr targetAi = ResolveTargetAiWindow(lastAi, aiList);
                    Win32Api.BringGroupToFront(topBar, aiList, targetAi, backdrop, false);
                    // Only transfer keyboard focus when switched via Alt+Tab (not when user clicked the top bar with mouse!)
                    if (targetAi != IntPtr.Zero && !Win32Api.IsLeftMouseButtonDown() && !Win32Api.IsCursorInsideWindow(topBar))
                    {
                        Win32Api.SetForegroundWindow(targetAi);
                    }
                }
                else
                {
                    IntPtr anchor = (root == topBar || root == backdrop) ? IntPtr.Zero : root;
                    Win32Api.BringGroupToFront(topBar, aiList, anchor, backdrop, false);
                }

                ScheduleDelayedZOrderVerify();
            }
            catch
            {
            }
            finally
            {
                Interlocked.Exchange(ref _inCallback, 0);
            }
        }

        private void OnMoveStartWinEvent(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime)
        {
            if (_disposed || eventType != EVENT_SYSTEM_MOVESIZESTART || hwnd == IntPtr.Zero) return;
            try
            {
                IntPtr root = Win32Api.GetAncestor(hwnd, GA_ROOT);
                if (root == IntPtr.Zero) root = hwnd;
                bool isManagedAi = false;
                lock (_sync)
                {
                    if (root != _topBarHwnd && root != _backdropHwnd && _aiHwnds != null)
                    {
                        foreach (IntPtr h in _aiHwnds)
                        {
                            if (h == root) { isManagedAi = true; break; }
                        }
                    }
                }
                if (!isManagedAi) return;
                if (_moveSizeLocked)
                {
                    Win32Api.PostMessage(root, Win32Api.WM_CANCELMODE, IntPtr.Zero, IntPtr.Zero);
                }
                var handler = ManagedWindowMoveSizeStarted;
                if (handler == null) return;
                var ctx = _uiSyncContext;
                if (ctx != null)
                {
                    ctx.Post(_ => { try { handler(root); } catch { } }, null);
                }
                else
                {
                    handler(root);
                }
            }
            catch
            {
            }
        }

        private void OnMoveSizeWinEvent(IntPtr hWinEventHook, uint eventType, IntPtr hwnd, int idObject, int idChild, uint dwEventThread, uint dwmsEventTime)
        {
            if (_disposed || eventType != EVENT_SYSTEM_MOVESIZEEND || hwnd == IntPtr.Zero) return;
            try
            {
                IntPtr root = Win32Api.GetAncestor(hwnd, GA_ROOT);
                if (root == IntPtr.Zero) root = hwnd;
                bool isManagedAi = false;
                lock (_sync)
                {
                    if (root != _topBarHwnd && root != _backdropHwnd && _aiHwnds != null)
                    {
                        foreach (IntPtr h in _aiHwnds)
                        {
                            if (h == root) { isManagedAi = true; break; }
                        }
                    }
                }
                if (!isManagedAi) return;
                var handler = ManagedWindowMoveSizeEnded;
                if (handler == null) return;
                var ctx = _uiSyncContext;
                if (ctx != null)
                {
                    ctx.Post(_ => { try { handler(root); } catch { } }, null);
                }
                else
                {
                    handler(root);
                }
            }
            catch
            {
            }
        }

        public void Stop()
        {
            try
            {
                _verifyTimer.Change(Timeout.Infinite, Timeout.Infinite);
            }
            catch (ObjectDisposedException)
            {
            }
            if (_hookHandle != IntPtr.Zero)
            {
                Win32Api.UnhookWinEvent(_hookHandle);
                _hookHandle = IntPtr.Zero;
            }
            if (_moveStartHookHandle != IntPtr.Zero)
            {
                Win32Api.UnhookWinEvent(_moveStartHookHandle);
                _moveStartHookHandle = IntPtr.Zero;
            }
            if (_moveHookHandle != IntPtr.Zero)
            {
                Win32Api.UnhookWinEvent(_moveHookHandle);
                _moveHookHandle = IntPtr.Zero;
            }
        }

        public void Dispose()
        {
            _disposed = true;
            Stop();
            try
            {
                _verifyTimer.Dispose();
            }
            catch
            {
            }
        }
    }
}
