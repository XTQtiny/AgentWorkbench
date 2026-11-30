using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace Workbench.Launcher
{
    internal static class Program
    {
        private const string AppUserModelId = "Workbench.MasterTopBar";
        private const string MutexName = "Local\\Workbench_SingleInstance";
        private const string WakeEventName = "Local\\Workbench_WakeEvent";

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        private static extern int SetCurrentProcessExplicitAppUserModelID(string appId);

        [STAThread]
        private static int Main(string[] args)
        {
            try
            {
                SetCurrentProcessExplicitAppUserModelID(AppUserModelId);
            }
            catch
            {
            }

            try
            {
                using (Mutex existing = Mutex.OpenExisting(MutexName))
                {
                    try
                    {
                        using (EventWaitHandle wake = EventWaitHandle.OpenExisting(WakeEventName))
                        {
                            wake.Set();
                        }
                    }
                    catch
                    {
                    }
                    return 0;
                }
            }
            catch (WaitHandleCannotBeOpenedException)
            {
            }
            catch
            {
            }

            string baseDir = AppDomain.CurrentDomain.BaseDirectory;
            string psEntry = Path.Combine(baseDir, "Start-Workbench.ps1");
            if (!File.Exists(psEntry))
            {
                return 2;
            }

            var sbArgs = new StringBuilder();
            sbArgs.Append("-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File ");
            sbArgs.Append(QuoteArg(psEntry));

            if (args != null)
            {
                foreach (string arg in args)
                {
                    if (!string.IsNullOrEmpty(arg))
                    {
                        sbArgs.Append(' ');
                        sbArgs.Append(QuoteArg(arg));
                    }
                }
            }

            string systemPs = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.System),
                @"WindowsPowerShell\v1.0\powershell.exe");
            string fileName = File.Exists(systemPs) ? systemPs : "powershell.exe";

            var psi = new ProcessStartInfo
            {
                FileName = fileName,
                Arguments = sbArgs.ToString(),
                WorkingDirectory = baseDir,
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            };

            using (Process child = Process.Start(psi))
            {
                return child != null ? 0 : 1;
            }
        }

        /// <summary>
        /// 按 CommandLineToArgvW 的反解析规则给单个参数加引号：
        ///   - 反斜杠只有在「后跟引号」或「位于参数末尾（引号闭合前）」时才需要加倍；
        ///   - 参数内部的引号写成 \" 且前置反斜杠要加倍。
        /// 旧实现无条件把 " 换成 \"，会把 C:\a\ 这类尾随反斜杠拼成 \" 导致后续参数被吞。
        /// </summary>
        private static string QuoteArg(string value)
        {
            if (string.IsNullOrEmpty(value)) return "\"\"";
            bool needQuote = value.IndexOfAny(new[] { ' ', '\t', '"', '\n', '\v' }) >= 0;
            if (!needQuote) return value;

            var sb = new StringBuilder(value.Length + 8);
            sb.Append('"');
            int backslashes = 0;
            foreach (char c in value)
            {
                if (c == '\\')
                {
                    backslashes++;
                    continue;
                }
                if (c == '"')
                {
                    // 引号前的反斜杠必须全部加倍，再补一个转义反斜杠
                    sb.Append('\\', backslashes * 2 + 1);
                    sb.Append('"');
                    backslashes = 0;
                    continue;
                }
                if (backslashes > 0)
                {
                    sb.Append('\\', backslashes);
                    backslashes = 0;
                }
                sb.Append(c);
            }
            // 收尾引号前，尾随反斜杠必须加倍，否则会把闭合引号转义掉
            if (backslashes > 0) sb.Append('\\', backslashes * 2);
            sb.Append('"');
            return sb.ToString();
        }
    }
}
