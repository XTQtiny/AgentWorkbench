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

        private static string QuoteArg(string value)
        {
            if (string.IsNullOrEmpty(value)) return "\"\"";
            if (value.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return value;
            return "\"" + value.Replace("\"", "\\\"") + "\"";
        }
    }
}
