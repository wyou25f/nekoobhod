// NekoBhod fast helper: replaces slow PowerShell/WMI calls in the hot paths.
// Commands:
//   nkb.exe vpn                  - detect active VPN route / system proxy
//   nkb.exe status               - report own winws2 (RUNNING/FOREIGN/STOPPED)
//   nkb.exe start [confArg]      - start winws2 hidden with log redirection
//   nkb.exe wait [timeoutMs]     - wait for capture-ready marker in engine log
//   nkb.exe waitgone <pid> [ms]  - wait until process exits
//   nkb.exe autolists            - silently run lists update only when state is stale
// Console output is ASCII; Russian messages are printed by nekobhod.bat.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using Microsoft.Win32;

namespace NekoBhod
{
    internal static class Program
    {
        private const string VpnPattern = "TAP|TUN|WireGuard|VPN|Happ|Radmin|Tailscale|ZeroTier|OpenVPN|Wintun|Amnezia|Xray";
        private const string ReadyMarker = "windivert initialized. capture is started.";

        private static int Main(string[] args)
        {
            // Do not touch Console.OutputEncoding: the caller is a chcp 65001
            // batch menu and changing the console code page would garble its
            // Russian output. All helper messages are plain ASCII.

            string cmd = args.Length > 0 ? args[0].ToLowerInvariant() : "";
            try
            {
                switch (cmd)
                {
                    case "vpn": return CmdVpn();
                    case "status": return CmdStatus();
                    case "start": return CmdStart(args);
                    case "wait": return CmdWait(args);
                    case "waitgone": return CmdWaitGone(args);
                    case "autolists": return CmdAutoLists();
                    case "ping": return CmdPing();
                    default:
                        Console.Error.WriteLine("usage: nkb vpn|status|start|wait|waitgone|autolists|ping");
                        return 64;
                }
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("nkb error: " + ex.Message);
                return 70;
            }
        }

        private static string RootDir
        {
            get
            {
                string tools = Path.GetDirectoryName(Path.GetFullPath(typeof(Program).Assembly.Location));
                return Path.GetDirectoryName(tools);
            }
        }

        // ------------------------------------------------------------ VPN/proxy

        [StructLayout(LayoutKind.Sequential)]
        private struct MibIpForwardRow
        {
            public uint dwForwardDest;
            public uint dwForwardMask;
            public uint dwForwardPolicy;
            public uint dwForwardNextHop;
            public uint dwForwardIfIndex;
            public uint dwForwardType;
            public uint dwForwardProto;
            public uint dwForwardAge;
            public uint dwForwardNextHopAS;
            public uint dwForwardMetric1;
            public uint dwForwardMetric2;
            public uint dwForwardMetric3;
            public uint dwForwardMetric4;
            public uint dwForwardMetric5;
        }

        [DllImport("iphlpapi.dll", SetLastError = true)]
        private static extern uint GetIpForwardTable(IntPtr pIpForwardTable, ref uint pdwSize, bool bOrder);

        private static int CmdVpn()
        {
            bool found = false;

            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Internet Settings"))
                {
                    if (key != null)
                    {
                        object en = key.GetValue("ProxyEnable");
                        object srv = key.GetValue("ProxyServer");
                        if (en != null && Convert.ToInt32(en) == 1 && srv != null)
                        {
                            string server = Convert.ToString(srv);
                            if (!string.IsNullOrEmpty(server))
                            {
                                Console.WriteLine("DETECT: PROXY: " + server);
                                found = true;
                            }
                        }
                    }
                }
            }
            catch { }

            try
            {
                RouteRow best = FindBestDefaultRoute();
                if (best != null)
                {
                    NetworkInterface ni = FindInterface(best.IfIndex);
                    if (ni != null)
                    {
                        string desc = ni.Description ?? "";
                        if (Regex.IsMatch(desc, VpnPattern, RegexOptions.IgnoreCase))
                        {
                            Console.WriteLine("DETECT: ROUTE: 0.0.0.0/0 via " + ni.Name + " [" + desc + "]");
                            found = true;
                        }
                    }
                }
            }
            catch { }

            return found ? 1 : 0;
        }

        private sealed class RouteRow
        {
            public int IfIndex;
            public uint Metric;
        }

        private static RouteRow FindBestDefaultRoute()
        {
            uint size = 0;
            uint rc = GetIpForwardTable(IntPtr.Zero, ref size, false);
            if (rc != 122 && rc != 0) return null;
            if (size == 0) return null;

            IntPtr buf = Marshal.AllocHGlobal((int)size);
            try
            {
                rc = GetIpForwardTable(buf, ref size, false);
                if (rc != 0) return null;
                int count = Marshal.ReadInt32(buf);
                int rowSize = Marshal.SizeOf(typeof(MibIpForwardRow));
                RouteRow best = null;
                for (int i = 0; i < count; i++)
                {
                    IntPtr p = new IntPtr(buf.ToInt64() + 4 + (long)i * rowSize);
                    MibIpForwardRow row = (MibIpForwardRow)Marshal.PtrToStructure(p, typeof(MibIpForwardRow));
                    if (row.dwForwardDest != 0 || row.dwForwardMask != 0) continue;
                    if (row.dwForwardIfIndex == 0) continue;
                    uint metric = row.dwForwardMetric1;
                    if (best == null || metric < best.Metric)
                    {
                        best = new RouteRow();
                        best.IfIndex = (int)row.dwForwardIfIndex;
                        best.Metric = metric;
                    }
                }
                return best;
            }
            finally
            {
                Marshal.FreeHGlobal(buf);
            }
        }

        private static NetworkInterface FindInterface(int index)
        {
            NetworkInterface[] all = NetworkInterface.GetAllNetworkInterfaces();
            foreach (NetworkInterface ni in all)
            {
                try
                {
                    IPv4InterfaceProperties p = ni.GetIPProperties().GetIPv4Properties();
                    if (p != null && p.Index == index) return ni;
                }
                catch { }
            }
            return null;
        }

        // ------------------------------------------------------------ processes

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr OpenProcess(uint access, bool inherit, int pid);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool QueryFullProcessImageName(IntPtr hProcess, int flags, StringBuilder exeName, ref int size);

        [DllImport("kernel32.dll")]
        private static extern bool CloseHandle(IntPtr hObject);

        private static string GetImagePath(int pid)
        {
            IntPtr h = OpenProcess(0x1000, false, pid);
            if (h == IntPtr.Zero) return null;
            try
            {
                StringBuilder sb = new StringBuilder(1024);
                int size = sb.Capacity;
                if (QueryFullProcessImageName(h, 0, sb, ref size)) return sb.ToString(0, size);
                return null;
            }
            finally
            {
                CloseHandle(h);
            }
        }

        private static bool TryReadPidFile(string path, out int pid)
        {
            pid = 0;
            try
            {
                if (!File.Exists(path)) return false;
                string raw = File.ReadAllText(path).Trim();
                return int.TryParse(raw, out pid) && pid > 0;
            }
            catch { return false; }
        }

        private static string ProcessNameOf(int pid)
        {
            try
            {
                using (Process p = Process.GetProcessById(pid))
                {
                    return p.ProcessName;
                }
            }
            catch { return null; }
        }

        private static int CmdStatus()
        {
            string root = RootDir;
            string pidPath = Path.Combine(root, "nekobhod.winpid");
            string exePath = Path.Combine(root, "winws2.exe");

            int saved;
            if (TryReadPidFile(pidPath, out saved))
            {
                string name = ProcessNameOf(saved);
                if (string.Equals(name, "winws2", StringComparison.OrdinalIgnoreCase))
                {
                    Console.WriteLine("RUNNING " + saved);
                    return 0;
                }
            }

            int foreign = 0;
            Process[] procs = Process.GetProcessesByName("winws2");
            try
            {
                foreach (Process p in procs)
                {
                    string path = GetImagePath(p.Id);
                    if (path != null)
                    {
                        if (path.StartsWith(@"\\?\", StringComparison.Ordinal)) path = path.Substring(4);
                        if (string.Equals(path, exePath, StringComparison.OrdinalIgnoreCase))
                        {
                            try { File.WriteAllText(pidPath, p.Id.ToString()); } catch { }
                            Console.WriteLine("RUNNING " + p.Id);
                            return 0;
                        }
                    }
                    if (foreign == 0) foreign = p.Id;
                }
            }
            finally
            {
                foreach (Process p in procs) { try { p.Dispose(); } catch { } }
            }

            if (foreign != 0)
            {
                Console.WriteLine("FOREIGN " + foreign);
                return 2;
            }
            Console.WriteLine("STOPPED");
            return 1;
        }

        // ------------------------------------------------------------ engine start

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct StartupInfo
        {
            public int cb;
            public IntPtr lpReserved;
            public IntPtr lpDesktop;
            public IntPtr lpTitle;
            public int dwX;
            public int dwY;
            public int dwXSize;
            public int dwYSize;
            public int dwXCountChars;
            public int dwYCountChars;
            public int dwFillAttribute;
            public int dwFlags;
            public short wShowWindow;
            public short cbReserved2;
            public IntPtr lpReserved2;
            public IntPtr hStdInput;
            public IntPtr hStdOutput;
            public IntPtr hStdError;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct ProcessInformation
        {
            public IntPtr hProcess;
            public IntPtr hThread;
            public int dwProcessId;
            public int dwThreadId;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct SecurityAttributes
        {
            public int nLength;
            public IntPtr lpSecurityDescriptor;
            public bool bInheritHandle;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct StartupInfoEx
        {
            public StartupInfo StartupInfo;
            public IntPtr lpAttributeList;
        }

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool CreateProcessW(
            string lpApplicationName,
            StringBuilder lpCommandLine,
            IntPtr lpProcessAttributes,
            IntPtr lpThreadAttributes,
            bool bInheritHandles,
            uint dwCreationFlags,
            IntPtr lpEnvironment,
            string lpCurrentDirectory,
            ref StartupInfoEx lpStartupInfo,
            out ProcessInformation lpProcessInformation);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool InitializeProcThreadAttributeList(IntPtr lpAttributeList, int dwAttributeCount, int dwFlags, ref IntPtr lpSize);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool UpdateProcThreadAttribute(IntPtr lpAttributeList, uint dwFlags, IntPtr attribute, IntPtr lpValue, IntPtr cbSize, IntPtr lpPreviousValue, IntPtr lpReturnSize);

        [DllImport("kernel32.dll")]
        private static extern void DeleteProcThreadAttributeList(IntPtr lpAttributeList);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern IntPtr CreateFileW(
            string lpFileName,
            uint dwDesiredAccess,
            uint dwShareMode,
            ref SecurityAttributes lpSecurityAttributes,
            uint dwCreationDisposition,
            uint dwFlagsAndAttributes,
            IntPtr hTemplateFile);

        private static IntPtr OpenInheritableFile(string path, uint access, uint disposition)
        {
            SecurityAttributes sa = new SecurityAttributes();
            sa.nLength = Marshal.SizeOf(typeof(SecurityAttributes));
            sa.bInheritHandle = true;
            return CreateFileW(path, access, 3, ref sa, disposition, 0x80, IntPtr.Zero);
        }

        private static bool IsInvalidHandle(IntPtr h)
        {
            return h == IntPtr.Zero || h == new IntPtr(-1);
        }

        private static int CmdStart(string[] args)
        {
            string root = RootDir;
            string exe = Path.Combine(root, "winws2.exe");
            string logs = Path.Combine(root, "logs");
            string logOut = Path.Combine(logs, "nekobhod.log");
            string logErr = Path.Combine(logs, "nekobhod.err.log");
            string pidPath = Path.Combine(root, "nekobhod.winpid");
            string confArg = args.Length > 1 ? args[1] : "@config/nekobhod.conf";

            if (!File.Exists(exe))
            {
                Console.Error.WriteLine("ERROR: winws2.exe not found");
                return 2;
            }
            try { Directory.CreateDirectory(logs); } catch { }

            IntPtr hIn = OpenInheritableFile("NUL", 0x80000000, 3);
            IntPtr hOut = OpenInheritableFile(logOut, 0x40000000, 2);
            IntPtr hErr = OpenInheritableFile(logErr, 0x40000000, 2);
            if (IsInvalidHandle(hIn) || IsInvalidHandle(hOut) || IsInvalidHandle(hErr))
            {
                if (!IsInvalidHandle(hIn)) CloseHandle(hIn);
                if (!IsInvalidHandle(hOut)) CloseHandle(hOut);
                if (!IsInvalidHandle(hErr)) CloseHandle(hErr);
                Console.Error.WriteLine("ERROR: cannot open log files");
                return 3;
            }

            IntPtr attrList = IntPtr.Zero;
            IntPtr handleList = IntPtr.Zero;
            try
            {
                StartupInfoEx si = new StartupInfoEx();
                si.StartupInfo.cb = Marshal.SizeOf(typeof(StartupInfoEx));
                si.StartupInfo.dwFlags = 0x00000100 | 0x00000001; // STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW
                si.StartupInfo.wShowWindow = 0; // SW_HIDE
                si.StartupInfo.hStdInput = hIn;
                si.StartupInfo.hStdOutput = hOut;
                si.StartupInfo.hStdError = hErr;

                // Only the three redirected handles are inherited; the helper's
                // own stdout pipe (if captured by a caller) is not leaked into the
                // long-running engine process.
                IntPtr attrSize = IntPtr.Zero;
                InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref attrSize);
                attrList = Marshal.AllocHGlobal(attrSize);
                if (!InitializeProcThreadAttributeList(attrList, 1, 0, ref attrSize))
                {
                    Console.Error.WriteLine("ERROR: InitializeProcThreadAttributeList failed: " + Marshal.GetLastWin32Error());
                    return 3;
                }
                handleList = Marshal.AllocHGlobal(IntPtr.Size * 3);
                Marshal.WriteIntPtr(handleList, 0, hIn);
                Marshal.WriteIntPtr(handleList, IntPtr.Size, hOut);
                Marshal.WriteIntPtr(handleList, IntPtr.Size * 2, hErr);
                if (!UpdateProcThreadAttribute(attrList, 0, (IntPtr)0x00020002, handleList,
                    (IntPtr)(IntPtr.Size * 3), IntPtr.Zero, IntPtr.Zero))
                {
                    Console.Error.WriteLine("ERROR: UpdateProcThreadAttribute failed: " + Marshal.GetLastWin32Error());
                    return 3;
                }
                si.lpAttributeList = attrList;

                StringBuilder cmd = new StringBuilder();
                cmd.Append('"').Append(exe).Append('"');
                cmd.Append(' ');
                if (confArg.IndexOf(' ') >= 0) cmd.Append('"').Append(confArg).Append('"');
                else cmd.Append(confArg);

                ProcessInformation pi;
                const uint CREATE_NO_WINDOW = 0x08000000;
                const uint EXTENDED_STARTUPINFO_PRESENT = 0x00080000;
                bool ok = CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, true,
                    CREATE_NO_WINDOW | EXTENDED_STARTUPINFO_PRESENT,
                    IntPtr.Zero, root, ref si, out pi);
                if (!ok)
                {
                    int err = Marshal.GetLastWin32Error();
                    Console.Error.WriteLine("ERROR: CreateProcess failed: " + err);
                    return 3;
                }
                try
                {
                    File.WriteAllText(pidPath, pi.dwProcessId.ToString());
                    Console.WriteLine("STARTED " + pi.dwProcessId);
                }
                finally
                {
                    CloseHandle(pi.hThread);
                    CloseHandle(pi.hProcess);
                }
                return 0;
            }
            finally
            {
                if (attrList != IntPtr.Zero)
                {
                    DeleteProcThreadAttributeList(attrList);
                    Marshal.FreeHGlobal(attrList);
                }
                if (handleList != IntPtr.Zero) Marshal.FreeHGlobal(handleList);
                CloseHandle(hIn);
                CloseHandle(hOut);
                CloseHandle(hErr);
            }
        }

        // ------------------------------------------------------------ wait helpers

        private static bool ProcessAlive(int pid)
        {
            try
            {
                using (Process p = Process.GetProcessById(pid))
                {
                    return !p.HasExited && string.Equals(p.ProcessName, "winws2", StringComparison.OrdinalIgnoreCase);
                }
            }
            catch { return false; }
        }

        private static bool LogHasMarker(string path)
        {
            try
            {
                if (!File.Exists(path)) return false;
                using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                using (StreamReader sr = new StreamReader(fs, Encoding.UTF8, true))
                {
                    string text = sr.ReadToEnd();
                    return text.IndexOf(ReadyMarker, StringComparison.OrdinalIgnoreCase) >= 0;
                }
            }
            catch { return false; }
        }

        private static int CmdWait(string[] args)
        {
            int timeout = 8000;
            if (args.Length > 1)
            {
                int parsed;
                if (int.TryParse(args[1], out parsed) && parsed > 0) timeout = parsed;
            }

            string root = RootDir;
            string pidPath = Path.Combine(root, "nekobhod.winpid");
            string readyPath = Path.Combine(root, "nekobhod.pid");
            string logPath = Path.Combine(root, "logs", "nekobhod.log");

            int pid;
            if (!TryReadPidFile(pidPath, out pid)) return 1;

            Stopwatch sw = Stopwatch.StartNew();
            while (true)
            {
                if (!ProcessAlive(pid)) return 1;
                if (File.Exists(readyPath)) return 0;
                if (LogHasMarker(logPath)) return 0;
                if (sw.ElapsedMilliseconds >= timeout) return 2;
                Thread.Sleep(40);
            }
        }

        private static int CmdWaitGone(string[] args)
        {
            if (args.Length < 2) return 1;
            int pid, timeout = 2500;
            if (!int.TryParse(args[1], out pid) || pid <= 0) return 0;
            if (args.Length > 2) { try { timeout = int.Parse(args[2]); } catch { } }

            Stopwatch sw = Stopwatch.StartNew();
            while (true)
            {
                try
                {
                    using (Process p = Process.GetProcessById(pid))
                    {
                        if (p.HasExited) return 0;
                    }
                }
                catch { return 0; }
                if (sw.ElapsedMilliseconds >= timeout) return 1;
                Thread.Sleep(25);
            }
        }

        private static int CmdPing()
        {
            string[] hosts = { "youtube.com", "discord.com", "telegram.org", "google.com", "cloudflare.com", "1.1.1.1" };
            string[] results = new string[hosts.Length];
            Thread[] threads = new Thread[hosts.Length];
            for (int i = 0; i < hosts.Length; i++)
            {
                int idx = i;
                Thread th = new Thread(delegate()
                {
                    string host = hosts[idx];
                    try
                    {
                        using (Ping ping = new Ping())
                        {
                            PingReply reply = ping.Send(host, 1500);
                            if (reply != null && reply.Status == IPStatus.Success)
                                results[idx] = string.Format("  {0,-22} OK    {1} ms", host, reply.RoundtripTime);
                            else
                                results[idx] = string.Format("  {0,-22} FAIL", host);
                        }
                    }
                    catch { results[idx] = string.Format("  {0,-22} FAIL", host); }
                });
                th.IsBackground = true;
                threads[idx] = th;
                th.Start();
            }
            foreach (Thread th in threads) th.Join(2500);
            for (int i = 0; i < hosts.Length; i++)
            {
                string line = results[i] ?? string.Format("  {0,-22} FAIL", hosts[i]);
                Console.WriteLine(line);
            }
            return 0;
        }

        private static int CmdAutoLists()
        {
            string root = RootDir;
            string state = Path.Combine(root, "config", "lists-update.state");
            try
            {
                if (File.Exists(state))
                {
                    double age = (DateTime.UtcNow - File.GetLastWriteTimeUtc(state)).TotalDays;
                    if (age < 7.0) return 0;
                }
            }
            catch { }

            string ps = Path.Combine(root, "tools", "update-lists.ps1");
            if (!File.Exists(ps)) return 0;
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo("powershell.exe",
                    "-NoProfile -ExecutionPolicy Bypass -File \"" + ps + "\" -Auto");
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.WindowStyle = ProcessWindowStyle.Hidden;
                using (Process p = Process.Start(psi))
                {
                    if (p == null) return 0;
                    p.WaitForExit();
                    return p.ExitCode;
                }
            }
            catch { return 0; }
        }
    }
}
