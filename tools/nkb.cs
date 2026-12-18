// NekoBhod fast helper: replaces slow PowerShell/WMI calls in the hot paths.
// Commands:
//   nkb.exe vpn                  - detect active VPN route / system proxy
//   nkb.exe status               - report own winws2 (RUNNING/FOREIGN/STOPPED)
//   nkb.exe start [confArg]      - start winws2 hidden with log redirection
//   nkb.exe wait [timeoutMs]     - wait for capture-ready marker in engine log
//   nkb.exe waitgone <pid> [ms]  - wait until process exits
//   nkb.exe autolists            - silently run lists update only when state is stale
//   nkb.exe ping [spin]          - parallel ICMP ping to key hosts
//   nkb.exe vt                   - enable VT processing on console stdout (Win10+)
//   nkb.exe sleep <ms>           - short pause for menu animations
//   nkb.exe probe <host> <path> <timeoutMs> <ip...>
//                                - parallel HTTPS probe of IPs via curl --resolve
//   nkb.exe ui check|banner [anim]|header|status <run> <pid> <any>|menu [anim]|prompt
//                                - purple menu rendering (VT required; exit 1 = fallback)
// Console output of helpers (except ui) is ASCII; Russian UI strings live in ui.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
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
                    case "ping": return CmdPing(args);
                    case "vt": return CmdVt();
                    case "sleep": return CmdSleep(args);
                    case "probe": return CmdProbe(args);
                    case "ui": return CmdUi(args);
                    default:
                        Console.Error.WriteLine("usage: nkb vpn|status|start|wait|waitgone|autolists|ping|vt|sleep|probe|ui");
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
            bool doSpin = false;
            for (int a = 1; a < args.Length; a++)
            {
                if (string.Equals(args[a], "spin", StringComparison.OrdinalIgnoreCase)) { doSpin = true; continue; }
                int parsed;
                if (int.TryParse(args[a], out parsed) && parsed > 0) timeout = parsed;
            }

            string root = RootDir;
            string pidPath = Path.Combine(root, "nekobhod.winpid");
            string readyPath = Path.Combine(root, "nekobhod.pid");
            string logPath = Path.Combine(root, "logs", "nekobhod.log");

            int pid;
            if (!TryReadPidFile(pidPath, out pid)) return 1;

            Stopwatch sw = Stopwatch.StartNew();
            Spinner spin = doSpin ? new Spinner() : null;
            try
            {
                while (true)
                {
                    if (!ProcessAlive(pid)) return 1;
                    if (File.Exists(readyPath)) return 0;
                    if (LogHasMarker(logPath)) return 0;
                    if (sw.ElapsedMilliseconds >= timeout) return 2;
                    if (spin != null) spin.Tick();
                    Thread.Sleep(40);
                }
            }
            finally
            {
                if (spin != null) spin.Dispose();
            }
        }

        private static int CmdWaitGone(string[] args)
        {
            if (args.Length < 2) return 1;
            int pid, timeout = 2500;
            bool doSpin = false;
            if (!int.TryParse(args[1], out pid) || pid <= 0) return 0;
            for (int a = 2; a < args.Length; a++)
            {
                if (string.Equals(args[a], "spin", StringComparison.OrdinalIgnoreCase)) { doSpin = true; continue; }
                int parsed;
                if (int.TryParse(args[a], out parsed) && parsed > 0) timeout = parsed;
            }

            Stopwatch sw = Stopwatch.StartNew();
            Spinner spin = doSpin ? new Spinner() : null;
            try
            {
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
                    if (spin != null) spin.Tick();
                    Thread.Sleep(25);
                }
            }
            finally
            {
                if (spin != null) spin.Dispose();
            }
        }

        private static int CmdPing(string[] args)
        {
            bool doSpin = args.Length > 1 && string.Equals(args[1], "spin", StringComparison.OrdinalIgnoreCase);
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
            Stopwatch sw = Stopwatch.StartNew();
            Spinner spin = doSpin ? new Spinner() : null;
            try
            {
                while (sw.ElapsedMilliseconds < 2700)
                {
                    bool allDone = true;
                    for (int i = 0; i < threads.Length; i++)
                    {
                        if (threads[i].IsAlive) { allDone = false; break; }
                    }
                    if (allDone) break;
                    if (spin != null) spin.Tick();
                    Thread.Sleep(spin != null ? 40 : 25);
                }
            }
            finally
            {
                if (spin != null) spin.Dispose();
            }
            for (int i = 0; i < hosts.Length; i++)
            {
                string line = results[i] ?? string.Format("  {0,-22} FAIL", hosts[i]);
                Console.WriteLine(line);
            }
            return 0;
        }

        // ------------------------------------------------------------ UI / probe helpers

        [StructLayout(LayoutKind.Sequential)]
        private struct OsVersionInfo
        {
            public int dwOSVersionInfoSize;
            public int dwMajorVersion;
            public int dwMinorVersion;
            public int dwBuildNumber;
            public int dwPlatformId;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)]
            public string szCSDVersion;
        }

        [DllImport("ntdll.dll")]
        private static extern int RtlGetVersion(ref OsVersionInfo lpVersionInformation);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr GetStdHandle(int nStdHandle);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);

        // Enables ENABLE_VIRTUAL_TERMINAL_PROCESSING (0x0004) on stdout.
        // Only Windows 10+ consoles understand ANSI sequences, so older
        // systems (Win7) keep the plain fallback in nekobhod.bat.
        private static int CmdVt()
        {
            try
            {
                bool force = Environment.GetEnvironmentVariable("NKB_FORCE_VT") == "1";
                OsVersionInfo os = new OsVersionInfo();
                os.dwOSVersionInfoSize = Marshal.SizeOf(typeof(OsVersionInfo));
                RtlGetVersion(ref os);
                if (!force && os.dwMajorVersion < 10) return 1;

                IntPtr h = GetStdHandle(-11); // STD_OUTPUT_HANDLE
                if (h == IntPtr.Zero || h == new IntPtr(-1)) return force ? 0 : 1;
                uint mode;
                if (!GetConsoleMode(h, out mode)) return force ? 0 : 1;
                const uint ENABLE_VIRTUAL_TERMINAL_PROCESSING = 0x0004;
                if ((mode & ENABLE_VIRTUAL_TERMINAL_PROCESSING) == 0)
                {
                    if (!SetConsoleMode(h, mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING)) return force ? 0 : 1;
                }
                return 0;
            }
            catch { return 1; }
        }

        private static int CmdSleep(string[] args)
        {
            int ms = 40;
            if (args.Length > 1)
            {
                int parsed;
                if (int.TryParse(args[1], out parsed)) ms = parsed;
            }
            if (ms < 0) ms = 0;
            if (ms > 10000) ms = 10000;
            if (ms > 0) Thread.Sleep(ms);
            return 0;
        }

        // Probes https://<host><path> through every candidate IP in parallel
        // using curl.exe --resolve (real Schannel TLS, same as the browser).
        // Prints "BEST <ip> <ms> <code>" and exits 0 when an address returned
        // HTTP 200..399; prints "NONE" and exits 1 otherwise; exit 3 means curl
        // is unavailable and the caller should use its own fallback.
        private static int CmdProbe(string[] args)
        {
            if (args.Length < 5)
            {
                Console.Error.WriteLine("usage: nkb probe <host> <path> <timeoutMs> <ip...>");
                return 64;
            }
            string host = args[1];
            string path = args[2];
            if (path.Length == 0 || path[0] != '/') path = "/" + path;
            int timeoutMs;
            if (!int.TryParse(args[3], out timeoutMs)) timeoutMs = 4000;
            if (timeoutMs < 500) timeoutMs = 500;
            if (timeoutMs > 15000) timeoutMs = 15000;

            string curl = Path.Combine(Environment.SystemDirectory, "curl.exe");
            if (!File.Exists(curl)) return 3;

            List<string> ips = new List<string>();
            for (int i = 4; i < args.Length; i++)
            {
                string ip = args[i].Trim();
                if (ip.Length > 0 && !ips.Contains(ip)) ips.Add(ip);
            }
            if (ips.Count == 0) return 1;

            int timeoutSec = Math.Max(1, (timeoutMs + 999) / 1000);
            Process[] procs = new Process[ips.Count];
            for (int i = 0; i < ips.Count; i++)
            {
                try
                {
                    ProcessStartInfo psi = new ProcessStartInfo(curl);
                    psi.Arguments = "--ssl-no-revoke --noproxy \"*\" --ipv4 -s -o NUL" +
                        " --resolve \"" + host + ":443:" + ips[i] + "\"" +
                        " -w \"%{http_code} %{time_total}\"" +
                        " --connect-timeout " + timeoutSec + " --max-time " + timeoutSec +
                        " \"https://" + host + path + "\"";
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    psi.RedirectStandardOutput = true;
                    psi.RedirectStandardError = true;
                    psi.WindowStyle = ProcessWindowStyle.Hidden;
                    procs[i] = Process.Start(psi);
                }
                catch { procs[i] = null; }
            }

            DateTime deadline = DateTime.UtcNow.AddMilliseconds(timeoutMs + 1200);
            for (int i = 0; i < procs.Length; i++)
            {
                Process p = procs[i];
                if (p == null) continue;
                try
                {
                    int remain = (int)Math.Max(50, (deadline - DateTime.UtcNow).TotalMilliseconds);
                    if (!p.WaitForExit(remain))
                    {
                        try { p.Kill(); } catch { }
                        try { p.WaitForExit(500); } catch { }
                    }
                }
                catch { }
            }

            ProbeResult best = null;
            for (int i = 0; i < procs.Length; i++)
            {
                Process p = procs[i];
                if (p == null) continue;
                try
                {
                    string output = p.StandardOutput.ReadToEnd();
                    p.StandardError.ReadToEnd();
                    string[] parts = (output ?? "").Trim().Split(new char[] { ' ', '\t', '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
                    int code;
                    double sec;
                    if (parts.Length >= 2 && int.TryParse(parts[0], out code) &&
                        double.TryParse(parts[1].Replace(',', '.'), NumberStyles.Float, CultureInfo.InvariantCulture, out sec))
                    {
                        if (code >= 200 && code < 400 && (best == null || sec < best.Seconds))
                        {
                            best = new ProbeResult();
                            best.Ip = ips[i];
                            best.Code = code;
                            best.Seconds = sec;
                        }
                    }
                }
                catch { }
                finally { try { p.Dispose(); } catch { } }
            }

            if (best == null)
            {
                Console.WriteLine("NONE");
                return 1;
            }
            Console.WriteLine("BEST " + best.Ip + " " + ((int)Math.Round(best.Seconds * 1000)) + " " + best.Code);
            return 0;
        }

        private sealed class ProbeResult
        {
            public string Ip;
            public int Code;
            public double Seconds;
        }

        // ------------------------------------------------------------ UI rendering

        // Enables VT processing on THIS process's stdout handle. Console modes
        // are per handle/process, so every nkb invocation that prints colors
        // enables it itself: a child process cannot enable it for its parent cmd.
        private static bool EnableVt()
        {
            if (Environment.GetEnvironmentVariable("NKB_FORCE_VT") == "1") return true;
            try
            {
                OsVersionInfo os = new OsVersionInfo();
                os.dwOSVersionInfoSize = Marshal.SizeOf(typeof(OsVersionInfo));
                RtlGetVersion(ref os);
                if (os.dwMajorVersion < 10) return false;
                IntPtr h = GetStdHandle(-11);
                if (h == IntPtr.Zero || h == new IntPtr(-1)) return false;
                uint mode;
                if (!GetConsoleMode(h, out mode)) return false;
                const uint ENABLE_VIRTUAL_TERMINAL_PROCESSING = 0x0004;
                if ((mode & ENABLE_VIRTUAL_TERMINAL_PROCESSING) == 0)
                {
                    if (!SetConsoleMode(h, mode | ENABLE_VIRTUAL_TERMINAL_PROCESSING)) return false;
                }
                return true;
            }
            catch { return false; }
        }

        private const string Esc = "\u001b[";
        private const string R = Esc + "0m";
        private const string Bold = Esc + "1m";
        private const string Pink = Esc + "38;5;212m";
        private const string Pink2 = Esc + "38;5;218m";
        private const string Lav = Esc + "38;5;183m";
        private const string Lilac = Esc + "38;5;147m";
        private const string Violet = Esc + "38;5;141m";
        private const string Mint = Esc + "38;5;120m";
        private const string Text = Esc + "38;5;252m";
        private const string Muted = Esc + "38;5;145m";
        private const string Dim = Esc + "38;5;97m";
        private const string Gold = Esc + "38;5;222m";
        private const string PillOn = Esc + "48;5;54m" + Esc + "38;5;157m" + Esc + "1m";
        private const string PillOff = Esc + "48;5;54m" + Esc + "38;5;218m" + Esc + "1m";

        private static string Rep(string s, int n)
        {
            return n > 0 ? new string(s[0], n) : "";
        }

        private static void BannerRow(string art, string artColor, string text, string textColor, int width, bool pause, string suffix, string suffixColor)
        {
            string tail = suffix ?? "";
            int pad = width - art.Length - text.Length - tail.Length;
            if (pad < 0) pad = 0;
            string line = "  " + Lilac + "│" + R + artColor + art + R + textColor + text + R;
            if (tail.Length > 0) line += suffixColor + tail + R;
            line += new string(' ', pad) + Lilac + "│" + R;
            Console.WriteLine(line);
            if (pause) Thread.Sleep(30);
        }

        private static void UiBanner(bool animate)
        {
            const int W = 90;
            const string title = " NekoBход · уютный обход DPI ";
            int tl = (W - title.Length) / 2;
            int tr = W - title.Length - tl;
            Console.WriteLine();
            Console.WriteLine("  " + Lilac + "╭" + Rep("─", tl) + Pink + Bold + title + R + Lilac + Rep("─", tr) + "╮" + R);
            if (animate) Thread.Sleep(35);
            BannerRow("   /\\_/\\     ", Pink, "✦  N E K O B H O D  ✦", Pink + Bold, W, animate, "", "");
            BannerRow("  ( o.o )    ", Lav, "YouTube · Discord · Telegram · Cloudflare · игры", Text, W, animate, "", "");
            BannerRow("   > ^ <     ", Lilac, "движок winws2 + WinDivert · без VPN и лишних окон", Muted, W, animate, "", "");
            BannerRow("  /  =  \\    ", Violet, "списки, профили и автофикс уже внутри · ", Lav, W, animate, "♡", Pink);
            if (animate) Thread.Sleep(20);
            Console.WriteLine("  " + Lilac + "╰" + Rep("─", W) + "╯" + R);
        }

        private static void UiStatus(string running, string pid, string any)
        {
            if (running == "1")
            {
                Console.WriteLine("  " + PillOn + " ● ОБХОД РАБОТАЕТ " + R + "  " + Text + "PID " + Bold + pid + R + Text + "  ·  " + Muted + "движок winws2 + WinDivert" + R);
            }
            else if (any == "1")
            {
                Console.WriteLine("  " + PillOff + " ○ ОБХОД ОСТАНОВЛЕН " + R + "  " + Gold + "запущен другой winws2.exe — не из этой папки" + R);
            }
            else
            {
                Console.WriteLine("  " + PillOff + " ○ ОБХОД ОСТАНОВЛЕН " + R + "  " + Muted + "запустите [1], чтобы включить обход" + R);
            }
        }

        private static string UiCell(string key, string label, string labelColor, int width)
        {
            if (key.Length == 0) return new string(' ', width);
            int visible = 4 + label.Length; // "[1] label"
            int pad = width - visible;
            if (pad < 0) pad = 0;
            return Pink + Bold + "[" + key + "]" + R + labelColor + " " + label + R + new string(' ', pad);
        }

        private static void UiMenu(bool animate)
        {
            const int W = 90;
            const int lw = 36;
            const int rw = 49;
            string[] lk = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "N" };
            string[] ll = { "Запустить обход", "Остановить обход", "Перезапустить обход", "Проверить пинг", "Доступ к сайтам (HTTP)", "Проверить конфигурацию", "Показать лог", "Открыть папку NekoBход", "О программе", "Выход", "SDK-консоль: тонкая настройка" };
            string[] lc = { Mint, Text, Text, Text, Text, Text, Text, Text, Text, Pink2, Text };
            string[] rk = { "S", "X", "D", "G", "P", "F", "U", "L", "K", "T", "A" };
            string[] rl = { "Скорость и стратегии", "Починить сайт (x.com, моды)", "Ускорить Discord (быстрые IP)", "Игры: профиль и пинг", "Где тормозит: DNS/TCP/TLS", "Автофикс: всё, включая YouTube", "Проверить обновления", "Списки: обновить и проверить", "Трей-иконка (вкл/выкл)", "Telegram (приложение, браузер)", "Автозапуск при входе (вкл/выкл)" };

            const string title = " NekoBход · меню ";
            int tl = (W - title.Length) / 2;
            int tr = W - title.Length - tl;
            Console.WriteLine("  " + Lilac + "╭" + Rep("─", tl) + Pink + Bold + title + R + Lilac + Rep("─", tr) + "╮" + R);
            if (animate) Thread.Sleep(16);
            for (int i = 0; i < 11; i++)
            {
                string row = "  " + Lilac + "│" + R + " " + UiCell(lk[i], ll[i], lc[i], lw) + " " + Dim + "│" + R + " " + UiCell(rk[i], rl[i], Text, rw) + " " + Lilac + "│" + R;
                Console.WriteLine(row);
                if (animate) Thread.Sleep(14);
            }
            Console.WriteLine("  " + Lilac + "╰" + Rep("─", W) + "╯" + R);
            Console.WriteLine();
            Console.WriteLine("  " + Muted + "Подсказка:" + R + " " + Lav + "[1]" + R + " запуск · " + Lav + "[N]" + R + " SDK · " + Lav + "[F]" + R + " автофикс и YouTube · " + Lav + "[S]" + R + " скорость · " + Lav + "[0]" + R + " выход");
        }

        private static void UiPrompt()
        {
            Console.Write("  " + Pink + Bold + "»" + R + " " + Text + "Выберите пункт:" + R + " ");
            Console.Out.Flush();
        }

        private static int CmdUi(string[] args)
        {
            if (args.Length < 2) return 64;
            string sub = args[1].ToLowerInvariant();
            if (sub == "check") return EnableVt() ? 0 : 1;
            if (!EnableVt()) return 1;
            bool anim = args.Length > 2 && string.Equals(args[2], "anim", StringComparison.OrdinalIgnoreCase);
            switch (sub)
            {
                case "banner":
                case "header":
                    UiBanner(anim && sub == "banner");
                    return 0;
                case "status":
                    UiStatus(args.Length > 2 ? args[2] : "0", args.Length > 3 ? args[3] : "", args.Length > 4 ? args[4] : "0");
                    return 0;
                case "menu":
                    UiMenu(anim);
                    return 0;
                case "prompt":
                    UiPrompt();
                    return 0;
                default:
                    return 64;
            }
        }

        // Animated ASCII spinner for waits; only draws on a real console with VT.
        private sealed class Spinner : IDisposable
        {
            private static readonly string[] Frames = { "|", "/", "-", "\\" };
            private bool enabled;
            private int frame;
            private bool drawn;

            public Spinner()
            {
                try
                {
                    if (Environment.GetEnvironmentVariable("NKB_FORCE_VT") == "1") { enabled = false; return; }
                    enabled = EnableVt();
                }
                catch { enabled = false; }
                if (enabled)
                {
                    try { Console.Write("\u001b[?25l"); Console.Out.Flush(); } catch { enabled = false; }
                }
            }

            public void Tick()
            {
                if (!enabled) return;
                try
                {
                    Console.Write("\r  " + Pink2 + Frames[frame % Frames.Length] + R + " " + Dim + "···" + R);
                    Console.Out.Flush();
                    frame++;
                    drawn = true;
                }
                catch { }
            }

            public void Dispose()
            {
                if (!enabled) return;
                try
                {
                    if (drawn) Console.Write("\r" + new string(' ', 12) + "\r");
                    Console.Write("\u001b[?25h");
                    Console.Out.Flush();
                }
                catch { }
                enabled = false;
            }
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
