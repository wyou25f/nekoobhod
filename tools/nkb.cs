// NekoBhod fast helper: replaces slow PowerShell/WMI calls in the hot paths.
// Commands:
//   nkb.exe vpn                  - detect active VPN route / system proxy
//   nkb.exe status               - report own winws2 (RUNNING/FOREIGN/STOPPED)
//   nkb.exe start [confArg]      - start winws2 hidden with log redirection
//   nkb.exe wait [timeoutMs]     - wait for capture-ready marker in engine log
//   nkb.exe waitgone <pid> [ms]  - wait until process exits
//   nkb.exe autolists            - silently run lists update only when state is stale
//   nkb.exe ping [spin]          - parallel TCP RTT (443) ping to key hosts
//   nkb.exe vt                   - enable VT processing on console stdout (Win10+)
//   nkb.exe sleep <ms>           - short pause for menu animations
//   nkb.exe probe <host> <path> <timeoutMs> <ip...>
//                                - parallel HTTPS probe of IPs via curl --resolve
//   nkb.exe ui check|banner [anim]|header|status <run> <pid> <any>|menu [anim]|prompt|pick <id> <file>
//                                - purple menu rendering (VT required; exit 1/3 = fallback)
//   nkb.exe ui pick <id> <file>  - interactive arrow-key menu; writes chosen key to <file>
//   nkb.exe ui line <prompt> <hist> <out> <suggest>
//                                - arrow-key line editor with history/Tab; writes line to <out>
// Console output of helpers (except ui) is ASCII; Russian UI strings live in ui.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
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
            Spinner spin = doSpin ? new Spinner("Запуск обхода") : null;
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
            Spinner spin = doSpin ? new Spinner("Остановка обхода") : null;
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

        private static int TcpRtt(IPAddress ip, int port, int timeoutMs)
        {
            try
            {
                using (TcpClient client = new TcpClient())
                {
                    Stopwatch sw = Stopwatch.StartNew();
                    IAsyncResult ar = client.BeginConnect(ip, port, null, null);
                    if (!ar.AsyncWaitHandle.WaitOne(timeoutMs)) return -1;
                    client.EndConnect(ar);
                    sw.Stop();
                    long ms = sw.ElapsedMilliseconds;
                    return ms <= 0 ? 1 : (int)ms;
                }
            }
            catch { return -1; }
        }

        private static int MedianValue(int[] values)
        {
            List<int> ok = new List<int>();
            foreach (int v in values) { if (v >= 0) ok.Add(v); }
            if (ok.Count == 0) return -1;
            ok.Sort();
            return ok[ok.Count / 2];
        }

        private static bool EngineRunning()
        {
            try
            {
                string root = RootDir;
                int pid;
                if (TryReadPidFile(Path.Combine(root, "nekobhod.winpid"), out pid) &&
                    string.Equals(ProcessNameOf(pid), "winws2", StringComparison.OrdinalIgnoreCase))
                    return true;
            }
            catch { }
            return false;
        }

        private sealed class PingSample
        {
            public int Median = -1;
            public int Min = -1;
            public int Max = -1;
            public int OkCount = 0;
            public bool DnsFail = false;
            public bool DnsBlocked = false;
        }

        // Real network ping for HTTPS services: TCP connect RTT (median of 3),
        // not ICMP (often dropped by providers and reported as fake 0 ms).
        private static int CmdPing(string[] args)
        {
            bool doSpin = args.Length > 1 && string.Equals(args[1], "spin", StringComparison.OrdinalIgnoreCase);
            string[] labels = { "YouTube", "Discord", "Instagram", "Google", "Cloudflare", "GitHub", "X", "Wikipedia", "Modrinth", "Steam" };
            string[] hosts = { "www.youtube.com", "discord.com", "www.instagram.com", "www.google.com", "www.cloudflare.com", "github.com", "x.com", "www.wikipedia.org", "api.modrinth.com", "store.steampowered.com" };
            PingSample[] results = new PingSample[hosts.Length];
            for (int i = 0; i < results.Length; i++) results[i] = new PingSample();
            Thread[] threads = new Thread[hosts.Length];
            for (int i = 0; i < hosts.Length; i++)
            {
                int idx = i;
                Thread th = new Thread(delegate()
                {
                    // DNS-резолв делаем один раз до замеров: иначе медленный DNS
                    // попадал в RTT, а адрес-заглушка 0.0.0.0 давала фальшивые 0 мс.
                    IPAddress ip = null;
                    bool blocked = false;
                    try
                    {
                        IPAddress[] addrs = Dns.GetHostAddresses(hosts[idx]);
                        foreach (IPAddress a in addrs)
                        {
                            if (a.AddressFamily != AddressFamily.InterNetwork) continue;
                            byte[] b = a.GetAddressBytes();
                            if (b[0] == 0 || b[0] == 127 || b[0] >= 224 || (b[0] == 169 && b[1] == 254))
                            {
                                if (b[0] == 0 || b[0] == 127) blocked = true;
                                continue;
                            }
                            ip = a;
                            break;
                        }
                    }
                    catch { }
                    if (ip == null)
                    {
                        results[idx].DnsFail = true;
                        results[idx].DnsBlocked = blocked;
                        return;
                    }
                    int[] samples = new int[3];
                    for (int z = 0; z < samples.Length; z++) samples[z] = -1;
                    int ok = 0;
                    for (int s = 0; s < samples.Length; s++)
                    {
                        int rtt = TcpRtt(ip, 443, 1800);
                        if (rtt < 0) { samples[s] = -1; break; }
                        samples[s] = rtt;
                        ok++;
                        if (s == 0) Thread.Sleep(35);
                    }
                    results[idx].OkCount = ok;
                    int med = MedianValue(samples);
                    results[idx].Median = med;
                    if (med >= 0)
                    {
                        int min = -1, max = -1;
                        foreach (int v in samples)
                        {
                            if (v < 0) continue;
                            if (min < 0 || v < min) min = v;
                            if (v > max) max = v;
                        }
                        results[idx].Min = min;
                        results[idx].Max = max;
                    }
                });
                th.IsBackground = true;
                threads[idx] = th;
                th.Start();
            }
            Stopwatch sw = Stopwatch.StartNew();
            Spinner spin = doSpin ? new Spinner("Замер задержки") : null;
            try
            {
                while (sw.ElapsedMilliseconds < 6500)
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

            bool vt = false;
            try { vt = !Console.IsOutputRedirected && EnableVt(); } catch { }
            bool utf8 = true;
            try { utf8 = Console.OutputEncoding.CodePage == 65001; } catch { }
            string barOn = utf8 ? "█" : "#";
            string barOff = utf8 ? "░" : "-";

            if (!EngineRunning())
            {
                Console.WriteLine("  " + (vt ? Gold : "") + "Обход выключен — замер идёт напрямую, без обхода." + (vt ? R : ""));
                Console.WriteLine();
            }
            Console.WriteLine("  Сервис               TCP RTT   Джиттер   Оценка       Шкала");
            Console.WriteLine("  ------------------   -------   -------   ----------   ----------");
            int okCount = 0;
            int bestIdx = -1;
            List<int> medians = new List<int>();
            for (int i = 0; i < hosts.Length; i++)
            {
                PingSample ps = results[i];
                if (ps.DnsFail)
                {
                    string why = ps.DnsBlocked ? "DNS-заглушка 0.0.0.0" : "DNS не ответил";
                    Console.WriteLine(string.Format("  {0,-20} {1,5}       {2,-9}   {3}", labels[i], "—", "—", why));
                    continue;
                }
                int ms = ps.Median;
                if (ms >= 0)
                {
                    okCount++;
                    medians.Add(ms);
                    if (bestIdx < 0 || ms < results[bestIdx].Median) bestIdx = i;
                    string verdict;
                    string color;
                    if (ps.OkCount < 2) { verdict = "нестабильно"; color = Gold; }
                    else
                    {
                        verdict = ms <= 60 ? "отлично" : (ms <= 120 ? "нормально" : (ms <= 220 ? "высокий" : "далеко"));
                        color = ms <= 60 ? Mint : (ms <= 120 ? Gold : Pink);
                    }
                    int jitter = (ps.OkCount >= 2 && ps.Max >= 0 && ps.Min >= 0) ? (ps.Max - ps.Min) : 0;
                    int filled = Math.Min(10, Math.Max(1, (ms + 19) / 20));
                    string bar = Rep(barOn, filled) + Rep(barOff, 10 - filled);
                    string jitText = ps.OkCount >= 2 ? string.Format("{0,4} мс", jitter) : "   —    ";
                    string row = string.Format("  {0,-20} {1,4} мс   {2}   {3,-10}   {4}",
                        labels[i], ms, jitText, verdict, bar);
                    if (vt)
                    {
                        string head = string.Format("  {0,-20} ", labels[i]);
                        string mid = string.Format(" {0,4} мс   {1}   ", ms, jitText);
                        string ver = string.Format("{0,-10}", verdict);
                        Console.WriteLine(head + Bold + color + mid + R + color + ver + R + Dim + "   " + color + bar + R);
                    }
                    else Console.WriteLine(row);
                }
                else
                {
                    Console.WriteLine(string.Format("  {0,-20} {1,5}       {2,-9}   {3}", labels[i], "нет", "—", "нет ответа"));
                }
            }
            Console.WriteLine();
            int medAll = medians.Count > 0 ? MedianValue(medians.ToArray()) : -1;
            if (okCount == hosts.Length && medAll >= 0)
            {
                string sum = string.Format("  Итог: все {0} сервисов отвечают · медиана {1} мс · быстрее всего {2} ({3} мс)",
                    hosts.Length, medAll, labels[bestIdx], results[bestIdx].Median);
                Console.WriteLine(vt ? (Mint + Bold + "  ✦ " + R + Mint + sum.Substring(2) + R) : sum);
            }
            else
            {
                string sum = string.Format("  Итог: отвечают {0} из {1} сервисов{2} · проверьте [P] и [F]",
                    okCount, hosts.Length, medAll >= 0 ? (", медиана " + medAll + " мс") : "");
                Console.WriteLine(vt ? (Gold + Bold + "  ✦ " + R + Gold + sum.Substring(2) + R) : sum);
            }
            Console.WriteLine("  TCP RTT — реальная задержка сети до сервера (как ping, но по TCP 443).");
            Console.WriteLine("  Джиттер — разброс между замерами; открытие сайта добавляет TLS: смотрите [P].");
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
        private const string Accent = Esc + "38;5;99m";

        private static string UiVersion()
        {
            try
            {
                string p = Path.Combine(RootDir, "VERSION");
                if (File.Exists(p))
                {
                    string v = File.ReadAllText(p).Trim();
                    if (v.Length > 0) return v;
                }
            }
            catch { }
            return "3.0";
        }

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
            string ver = UiVersion();
            const string title = " NekoBход · уютный обход DPI ";
            int tl = (W - title.Length) / 2;
            int tr = W - title.Length - tl;
            Console.WriteLine();
            int ql = tl / 2, qr = tr / 2;
            Console.WriteLine("  " + Accent + "╭" + Lilac + Rep("─", ql) + Violet + Rep("─", tl - ql) + Pink + Bold + title + R +
                Lav + Rep("─", qr) + Lilac + Rep("─", tr - qr) + Accent + "╮" + R);
            if (animate) Thread.Sleep(35);
            BannerRow("   /\\_/\\     ", Pink, "✦  N E K O B H O D  ✦", Pink + Bold, W, animate, "", "");
            BannerRow("  ( o.o )    ", Lav, "YouTube · Discord · Telegram · Cloudflare · игры", Text, W, animate, "", "");
            BannerRow("   > ^ <     ", Lilac, "движок winws2 + WinDivert · без VPN и лишних окон", Muted, W, animate, "", "");
            BannerRow("  /  =  \\    ", Violet, "мгновенный старт · автофикс · списки и пинг внутри", Lav, W, animate, "", "");
            BannerRow(" ( \" )( \" )  ", Lav, "v" + ver + " · NekoBход для Windows 7–11 · ", Muted, W, animate, "♡", Pink);
            if (animate) Thread.Sleep(20);
            int qb = W / 2;
            Console.WriteLine("  " + Accent + "╰" + Lilac + Rep("─", qb) + Violet + Rep("─", W - qb) + Accent + "╯" + R);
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
            string[] ll = { "Запустить обход", "Остановить обход", "Перезапустить обход", "Проверить пинг", "Доступ к сайтам (HTTPS)", "Проверить конфигурацию", "Показать лог", "Открыть папку NekoBход", "О программе", "Выход", "SDK-консоль: NekoScript" };
            string[] lc = { Mint, Text, Text, Text, Text, Text, Text, Text, Text, Pink2, Text };
            string[] rk = { "S", "X", "D", "G", "P", "F", "U", "L", "K", "T", "A" };
            string[] rl = { "Скорость и стратегии", "Починить сайт (x.com, моды)", "Ускорить Discord (быстрые IP)", "Игры: профиль и пинг", "Где тормозит: DNS/TCP/TLS", "Автофикс: всё, включая YouTube", "Проверить обновления", "Списки: обновить и проверить", "Трей-иконка (вкл/выкл)", "Telegram (приложение, браузер)", "Автозапуск при входе (вкл/выкл)" };

            string title = " NekoBход · меню v" + UiVersion() + " ";
            Console.WriteLine(BorderTop(title.Trim(), W));
            if (animate) Thread.Sleep(16);
            for (int i = 0; i < 11; i++)
            {
                string row = "  " + Lilac + "│" + R + " " + UiCell(lk[i], ll[i], lc[i], lw) + " " + Dim + "│" + R + " " + UiCell(rk[i], rl[i], Text, rw) + " " + Lilac + "│" + R;
                Console.WriteLine(row);
                if (animate) Thread.Sleep(14);
            }
            Console.WriteLine(BorderBottom(W));
            Console.WriteLine();
            Console.WriteLine("  " + Muted + "Подсказка:" + R + " " + Lav + "[1]" + R + " запуск · " + Lav + "[N]" + R + " SDK · " + Lav + "[F]" + R + " автофикс и YouTube · " + Lav + "[S]" + R + " скорость · " + Lav + "[0]" + R + " выход");
        }

        private static void UiPrompt()
        {
            Console.Write("  " + Pink + Bold + "»" + R + " " + Text + "Выберите пункт:" + R + " ");
            Console.Out.Flush();
        }

        // ------------------------------------------------------------ interactive picker

        private sealed class PickItem
        {
            public string Key;
            public string Label;
            public string Desc;
            public PickItem(string key, string label, string desc) { Key = key; Label = label; Desc = desc; }
        }

        private sealed class PickMenu
        {
            public string Title;
            public string Subtitle;
            public bool TwoColumns;
            public PickItem[] Items;
        }

        private static PickItem PI(string key, string label, string desc) { return new PickItem(key, label, desc); }

        private static PickMenu GetPickMenu(string id)
        {
            PickMenu m = new PickMenu();
            switch (id)
            {
                case "main":
                    m.Title = "NekoBход · главное меню";
                    m.Subtitle = "v" + UiVersion() + " · обход DPI для Windows";
                    m.TwoColumns = true;
                    m.Items = new PickItem[] {
                        PI("1", "Запустить обход", "Включить обход: winws2 + WinDivert (нужны права администратора)"),
                        PI("2", "Остановить обход", "Выключить обход; интернет продолжит работать напрямую"),
                        PI("3", "Перезапустить обход", "Применить конфиг и обновлённые списки заново"),
                        PI("4", "Проверить пинг", "10 сервисов: TCP RTT, джиттер и оценка — честнее, чем ICMP"),
                        PI("5", "Доступ к сайтам (HTTPS)", "Реальные HTTPS-запросы к популярным сервисам"),
                        PI("6", "Проверить конфигурацию", "Проверка конфига движком (--dry-run) без перехвата"),
                        PI("7", "Показать лог", "Последние строки logs\\nekobhod.log и журналов ошибок"),
                        PI("8", "Открыть папку NekoBход", "Открыть папку программы в проводнике"),
                        PI("9", "О программе", "Версия, состав, подсказки и ограничения"),
                        PI("0", "Выход", "Закрыть меню; обход, если запущен, продолжит работать"),
                        PI("N", "SDK-консоль: NekoScript", "Тонкая настройка, команды и скрипты в NekoBход SDK"),
                        PI("C", "Проверить покрытие сайтов", "Входит ли сайт в списки обхода и не исключён ли он"),
                        PI("S", "Скорость и стратегии", "Замер скорости, перебор стратегий и текущая стратегия"),
                        PI("X", "Починить сайт (hosts)", "Подобрать рабочий IP для x.com, Modrinth, CurseForge"),
                        PI("D", "Ускорить Discord", "Закрепить самый быстрый рабочий адрес Cloudflare"),
                        PI("G", "Игры: профиль и пинг", "Покрытие игровых сервисов, пинг и быстрые IP"),
                        PI("P", "Где тормозит: DNS/TCP/TLS", "Разложить задержку на этапы и понять причину"),
                        PI("F", "Автофикс: починить всё", "Все сервисы, включая превью YouTube; сторож в трее чинит сам"),
                        PI("U", "Проверить обновления", "Приложение, движок zapret2, TgWsProxy и списки"),
                        PI("L", "Списки: обновить и проверить", "Обновление источников, проверка хэшей, сброс выученного"),
                        PI("K", "Трей-иконка (вкл/выкл)", "Быстрые действия из области уведомлений"),
                        PI("T", "Telegram", "Приложение через TgWsProxy или браузер через Cloudflare"),
                        PI("A", "Автозапуск при входе (вкл/выкл)", "Тихий запуск обхода, прокси и трея при входе в Windows")
                    };
                    return m;
                case "speed":
                    m.Title = "Скорость и стратегии";
                    m.Subtitle = "Замер и перебор вариантов обхода";
                    m.Items = new PickItem[] {
                        PI("1", "Замер скорости сайтов", "Handshake и тёплый ответ; подбирает лучший рабочий вариант"),
                        PI("2", "Перебор стратегий", "TCP + TLS + TTFB по 11 сервисам; занимает 1–3 минуты"),
                        PI("3", "Показать текущую стратегию", "Выбранный вариант и строки --lua-desync в конфиге"),
                        PI("0", "Назад", "Вернуться в главное меню")
                    };
                    return m;
                case "fixx":
                    m.Title = "Починить сайт через hosts";
                    m.Subtitle = "Рабочий IP закрепляется в hosts; повторный выбор отключает";
                    m.Items = new PickItem[] {
                        PI("1", "x.com", "Подобрать рабочий адрес Cloudflare для X / Twitter"),
                        PI("2", "Modrinth", "Проверить и закрепить быстрый адрес модов"),
                        PI("3", "CurseForge", "Проверить и закрепить быстрый адрес модов"),
                        PI("0", "Назад", "Вернуться в главное меню")
                    };
                    return m;
                case "games":
                    m.Title = "Игры: профиль и пинг";
                    m.Subtitle = "Игровой UDP не перехватывается: только домены и быстрые IP";
                    m.Items = new PickItem[] {
                        PI("1", "Статус профиля и покрытие", "Показать, какие игровые сервисы входят в обход"),
                        PI("2", "Добавить недостающие домены", "Проверить и дополнить игровые списки"),
                        PI("3", "Пинг до игровых серверов", "TCP RTT до сервисов Steam, Epic, Minecraft и других"),
                        PI("4", "Не трогать IP сервера", "Исключить IP или подсеть из desync (antes — перезапуск)"),
                        PI("5", "Оптимизировать пинг", "Закрепить быстрые IP: Faceit, Radmin, Minecraft, серверы"),
                        PI("6", "Снять закрепление быстрых IP", "Вернуть обычный DNS для игровых доменов"),
                        PI("0", "Назад", "Вернуться в главное меню")
                    };
                    return m;
                case "autofix":
                    m.Title = "Автофикс";
                    m.Subtitle = "Проверка TLS/HTTPS, подбор рабочих IP и лечение превью YouTube";
                    m.Items = new PickItem[] {
                        PI("1", "Проверить и починить всё", "Все сервисы, включая превью YouTube и CDN"),
                        PI("2", "Показать журнал", "Последние строки logs\\autofix.log"),
                        PI("3", "Сбросить добавленное", "Убрать закреплённые hosts и добавленные исключения"),
                        PI("4", "Только Modrinth и CDN", "Проверить Modrinth, CurseForge и их CDN"),
                        PI("5", "Только превью YouTube", "Проверить и закрепить i.ytimg.com, s.ytimg.com, ggpht.com"),
                        PI("0", "Назад", "Вернуться в главное меню")
                    };
                    return m;
                case "lists":
                    m.Title = "Списки доменов и IP";
                    m.Subtitle = "Официальные источники и проверка целостности";
                    m.Items = new PickItem[] {
                        PI("1", "Обновить списки сейчас", "Cloudflare, Telegram, Google, CloudFront, Fastly, FlowSeal"),
                        PI("2", "Проверить целостность", "Сверить автоматические блоки с сохранёнными SHA-256"),
                        PI("3", "Забыть выученные домены", "Очистить lists\\hostlist-auto.txt"),
                        PI("0", "Назад", "Вернуться в главное меню")
                    };
                    return m;
                case "telegram":
                    m.Title = "Telegram";
                    m.Subtitle = "Telegram блокируют по IP — оба варианта идут через Cloudflare";
                    m.Items = new PickItem[] {
                        PI("1", "Приложение — TgWsProxy", "Локальный MTProto-прокси на 127.0.0.1:1443 (~21 МБ)"),
                        PI("2", "Браузер — Telegram Web", "Свой адрес Cloudflare Worker, скачивать ничего не нужно"),
                        PI("0", "Назад", "Вернуться в главное меню")
                    };
                    return m;
                case "update-yn":
                    m.Title = "Доступно обновление NekoBход";
                    m.Subtitle = "Скачать установщик и запустить его?";
                    m.Items = new PickItem[] {
                        PI("y", "Да, скачать и установить", "Скачает NekoBhod-Setup.exe, проверит хэш и запустит мастер"),
                        PI("n", "Нет, не сейчас", "Продолжить с текущей версией; спрошу при следующей проверке")
                    };
                    return m;
                case "update-tg":
                    m.Title = "Обновить TgWsProxy?";
                    m.Subtitle = "Доступна новая версия прокси Telegram";
                    m.Items = new PickItem[] {
                        PI("y", "Да, обновить TgWsProxy", "Скачать windows-сборку и заменить файл в tools\\tgws"),
                        PI("n", "Нет, оставить как есть", "Продолжить без обновления прокси")
                    };
                    return m;
                default:
                    return null;
            }
        }

        private static string PlainLen(string s) { return s; }

        private static string PadPlain(string plain, int width)
        {
            if (plain.Length > width) plain = plain.Substring(0, width);
            return plain + new string(' ', Math.Max(0, width - plain.Length));
        }

        private static string PickStatusText()
        {
            try
            {
                string root = RootDir;
                int pid;
                if (TryReadPidFile(Path.Combine(root, "nekobhod.winpid"), out pid) &&
                    string.Equals(ProcessNameOf(pid), "winws2", StringComparison.OrdinalIgnoreCase))
                    return "● ОБХОД РАБОТАЕТ · PID " + pid;
                Process[] any = Process.GetProcessesByName("winws2");
                try
                {
                    if (any.Length > 0) return "○ ОБХОД ОСТАНОВЛЕН · найден чужой winws2.exe";
                }
                finally { foreach (Process p in any) { try { p.Dispose(); } catch { } } }
            }
            catch { }
            return "○ ОБХОД ОСТАНОВЛЕН · запустите [1]";
        }

        private static string BorderTop(string title, int inner)
        {
            string t = " " + title + " ";
            int left = Math.Max(1, (inner - t.Length) / 2);
            int right = Math.Max(0, inner - t.Length - left);
            int hl = left / 2, hr = right / 2;
            return "  " + Accent + "╭" + Lilac + Rep("─", hl) + Violet + Rep("─", left - hl) + Pink + Bold + t + R +
                Lav + Rep("─", hr) + Lilac + Rep("─", right - hr) + Accent + "╮" + R;
        }

        private static string BorderBottom(int inner)
        {
            int half = inner / 2;
            return "  " + Accent + "╰" + Lilac + Rep("─", half) + Violet + Rep("─", inner - half) + Accent + "╯" + R;
        }

        private static string BoxLine(string content, string plain, int inner)
        {
            string pad = plain.Length < inner ? new string(' ', inner - plain.Length) : "";
            return "  " + Lilac + "│" + R + content + pad + Lilac + "│" + R;
        }

        private static bool pickRunning;

        private static void PickPulse(int phase)
        {
            try
            {
                string dot;
                if (pickRunning)
                    dot = ((phase & 1) == 0 ? (Bold + Mint) : (Dim + Mint)) + "●" + R;
                else
                    dot = ((phase & 1) == 0 ? (Bold + Gold) : Muted) + "○" + R;
                Console.Write(Esc + "2;5H" + dot);
                Console.Out.Flush();
            }
            catch { }
        }

        private static void UiPickRender(PickMenu m, int selected, int inner)
        {
            const string BgSel = "\u001b[48;5;99m";
            const string FgSel = "\u001b[38;5;231m\u001b[1m";
            StringBuilder sb = new StringBuilder();
            sb.Append("\u001b[H");
            sb.Append(BorderTop(m.Title, inner)).Append("\u001b[K\n");

            string status = PickStatusText();
            pickRunning = status.StartsWith("●");
            string right = "NekoBход " + UiVersion() + " · интерактивное меню ";
            int gap = Math.Max(1, inner - 1 - status.Length - right.Length);
            string plainH = " " + status + new string(' ', gap) + right;
            string contentH = " " + (pickRunning ? Mint + Bold + status + R : Muted + status + R) +
                new string(' ', gap) + Dim + right + R;
            sb.Append(BoxLine(contentH, plainH, inner)).Append("\u001b[K\n");

            if (m.TwoColumns)
            {
                int captionLeftW = (inner - 3) / 2;
                int captionRightW = inner - 3 - captionLeftW;
                string capL = "ДЕЙСТВИЯ", capR = "ИНСТРУМЕНТЫ";
                string capLine = " " + Lav + Bold + capL + R + new string(' ', Math.Max(0, captionLeftW - capL.Length)) +
                    Dim + "  " + R + Lav + Bold + capR + R + new string(' ', Math.Max(0, captionRightW - capR.Length));
                string capPlain = " " + PadPlain(capL, captionLeftW) + "  " + PadPlain(capR, captionRightW);
                sb.Append(BoxLine(capLine, capPlain, inner)).Append("\u001b[K\n");
                sb.Append(BoxLine(" " + Dim + Rep("─", inner - 2) + R, " " + Rep("─", inner - 2), inner)).Append("\u001b[K\n");
            }

            if (m.TwoColumns)
            {
                int n = m.Items.Length;
                int rows = (n + 1) / 2;
                int leftW = (inner - 3) / 2;
                int rightW = inner - 3 - leftW;
                for (int row = 0; row < rows; row++)
                {
                    string line = " ";
                    bool leftSel = selected == row;
                    line += PickCell(m.Items[row], leftW, leftSel) + Dim + "  " + R;
                    int ri = rows + row;
                    if (ri < n)
                    {
                        bool rightSel = selected == ri;
                        line += PickCell(m.Items[ri], rightW, rightSel);
                    }
                    else line += new string(' ', rightW);
                    string plain = " " + PadPlain(CellPlain(m.Items[row]), leftW) + "  " +
                        (ri < n ? PadPlain(CellPlain(m.Items[ri]), rightW) : new string(' ', rightW));
                    sb.Append(BoxLine(line, plain, inner)).Append("\u001b[K\n");
                }
            }
            else
            {
                for (int i = 0; i < m.Items.Length; i++)
                {
                    string plain = CellPlain(m.Items[i]);
                    string line, plainOut;
                    if (i == selected)
                    {
                        line = " " + BgSel + FgSel + "▸ " + PadPlain(plain, inner - 3) + R;
                        plainOut = new string(' ', inner);
                    }
                    else
                    {
                        line = "   " + Pink + Bold + "[" + m.Items[i].Key + "]" + R + Text + " " + m.Items[i].Label + R;
                        plainOut = "   " + plain;
                    }
                    sb.Append(BoxLine(line, plainOut, inner)).Append("\u001b[K\n");
                }
            }

            PickItem cur = m.Items[Math.Max(0, Math.Min(selected, m.Items.Length - 1))];
            string descPlain = "  ↳ " + cur.Desc;
            string desc = "  " + Lav + "↳" + R + " " + Text + cur.Desc + R;
            sb.Append(BoxLine(desc, descPlain, inner)).Append("\u001b[K\n");
            sb.Append(BorderBottom(inner)).Append("\u001b[K\n");
            string tip = pickRunning
                ? "Обход активен: сайты идут через winws2 · [P] покажет, где задержка"
                : "Обход выключен: нажмите Enter или [1], чтобы включить";
            sb.Append("  " + (pickRunning ? Mint : Gold) + "✦" + R + " " + Lav + tip + R + "\u001b[K\n");
            string hint = m.TwoColumns
                ? " ↑↓←→ выбор   Enter открыть   1–9 / буква сразу   Esc выход"
                : " ↑↓ выбор   Enter открыть   1–9 / буква сразу   Esc назад";
            sb.Append("  " + Muted + hint + R + "\u001b[K\n");
            sb.Append("\u001b[J");
            Console.Write(sb.ToString());
            Console.Out.Flush();
        }

        private static string CellPlain(PickItem it)
        {
            return "[" + it.Key + "] " + it.Label;
        }

        private static string PickCell(PickItem it, int width, bool selected)
        {
            string plain = "  " + CellPlain(it);
            if (selected)
            {
                return "\u001b[48;5;99m\u001b[38;5;231m\u001b[1m▸ " + PadPlain(CellPlain(it), width - 2) + R;
            }
            string body = "  " + Pink + Bold + "[" + it.Key + "]" + R + Text + " " + it.Label + R;
            int pad = width - plain.Length;
            return body + (pad > 0 ? new string(' ', pad) : "");
        }

        private static int CmdUiPick(string[] args)
        {
            if (args.Length < 4) return 64;
            string id = args[2].ToLowerInvariant();
            string outFile = args[3];
            PickMenu m = GetPickMenu(id);
            if (m == null || m.Items == null || m.Items.Length == 0) return 64;
            try
            {
                if (Console.IsInputRedirected || Console.IsOutputRedirected) return 3;
            }
            catch { return 3; }
            if (!EnableVt()) return 3;
            if (Console.WindowWidth < 90) return 3;

            int inner = 94;
            int selected = 0;
            int n = m.Items.Length;
            int rows = m.TwoColumns ? (n + 1) / 2 : n;
            int col = 0, row = 0;
            if (m.TwoColumns) { selected = 0; }
            string result = null;
            try
            {
                Console.Write("\u001b[?25l");
                DateTime lastPulse = DateTime.UtcNow;
                int pulse = 0;
                while (true)
                {
                    UiPickRender(m, selected, inner);
                    ConsoleKeyInfo ki;
                    while (true)
                    {
                        if (Console.KeyAvailable) { ki = Console.ReadKey(true); break; }
                        if ((DateTime.UtcNow - lastPulse).TotalMilliseconds >= 380)
                        {
                            lastPulse = DateTime.UtcNow;
                            PickPulse(++pulse);
                        }
                        Thread.Sleep(20);
                    }
                    if (ki.Key == ConsoleKey.Escape)
                    {
                        result = FindKey(m, "0");
                        if (result == null) result = m.Items[n - 1].Key;
                        break;
                    }
                    if (ki.Key == ConsoleKey.Enter)
                    {
                        result = m.Items[selected].Key;
                        break;
                    }
                    if (ki.Key == ConsoleKey.UpArrow || ki.Key == ConsoleKey.K)
                    {
                        if (m.TwoColumns)
                        {
                            row--;
                            if (col == 0) { if (row < 0) row = rows - 1; }
                            else { int rc = n - rows; if (row < 0) row = rc - 1; if (row >= rc) row = rc - 1; }
                            selected = col == 0 ? row : rows + row;
                        }
                        else selected = (selected - 1 + n) % n;
                        continue;
                    }
                    if (ki.Key == ConsoleKey.DownArrow || ki.Key == ConsoleKey.J)
                    {
                        if (m.TwoColumns)
                        {
                            row++;
                            if (col == 0) { if (row >= rows) row = 0; }
                            else { int rc = n - rows; if (row >= rc) row = 0; }
                            selected = col == 0 ? row : rows + row;
                        }
                        else selected = (selected + 1) % n;
                        continue;
                    }
                    if (m.TwoColumns && (ki.Key == ConsoleKey.LeftArrow || ki.Key == ConsoleKey.RightArrow))
                    {
                        col = ki.Key == ConsoleKey.LeftArrow ? 0 : 1;
                        if (col == 1)
                        {
                            int rc = n - rows;
                            if (row >= rc) row = rc - 1;
                            selected = rows + row;
                        }
                        else selected = row;
                        continue;
                    }
                    if (!m.TwoColumns && (ki.Key == ConsoleKey.LeftArrow || ki.Key == ConsoleKey.RightArrow))
                    {
                        continue;
                    }
                    if (ki.Key == ConsoleKey.Home || ki.Key == ConsoleKey.PageUp)
                    {
                        if (m.TwoColumns) row = 0;
                        selected = m.TwoColumns ? (col == 0 ? 0 : rows) : 0;
                        continue;
                    }
                    if (ki.Key == ConsoleKey.End || ki.Key == ConsoleKey.PageDown)
                    {
                        if (m.TwoColumns)
                        {
                            row = col == 0 ? rows - 1 : (n - rows - 1);
                            selected = col == 0 ? row : rows + row;
                        }
                        else selected = n - 1;
                        continue;
                    }
                    char ch = ki.KeyChar;
                    if (ch >= 'a' && ch <= 'z')
                    {
                        // Letters select items directly (case-insensitive).
                        string key = ch.ToString().ToUpperInvariant();
                        string found = FindKey(m, key);
                        if (found != null) { result = found; break; }
                    }
                    else if (ch >= 'A' && ch <= 'Z')
                    {
                        string found = FindKey(m, ch.ToString());
                        if (found != null) { result = found; break; }
                    }
                    else if (ch >= '0' && ch <= '9')
                    {
                        string found = FindKey(m, ch.ToString());
                        if (found != null) { result = found; break; }
                    }
                }
            }
            finally
            {
                try { Console.Write("\u001b[0m\u001b[?25h"); Console.Out.Flush(); } catch { }
            }
            if (result == null) result = "";
            try { File.WriteAllText(outFile, result, new UTF8Encoding(false)); }
            catch { return 4; }
            return 0;
        }

        private static string FindKey(PickMenu m, string key)
        {
            foreach (PickItem it in m.Items)
            {
                if (string.Equals(it.Key, key, StringComparison.OrdinalIgnoreCase)) return it.Key;
            }
            return null;
        }

        // Interactive SDK line editor: history with Up/Down, Tab autocomplete,
        // ghost suggestion, cursor movement and editing keys. Exit codes:
        // 0 = line written, 4 = Esc (cancel), 3 = fallback to ReadLine.
        private static int CmdUiLine(string[] args)
        {
            if (args.Length < 6) return 64;
            string prompt = args[2];
            string histFile = args[3];
            string outFile = args[4];
            string suggestFile = args[5];
            try
            {
                if (Console.IsInputRedirected || Console.IsOutputRedirected) return 3;
            }
            catch { return 3; }
            if (!EnableVt()) return 3;
            int width = 100;
            try { width = Console.WindowWidth; } catch { }
            if (width < 40) return 3;

            List<string> history = new List<string>();
            try
            {
                if (File.Exists(histFile))
                {
                    foreach (string l in File.ReadAllLines(histFile, Encoding.UTF8))
                    {
                        string s = l.TrimEnd('\r');
                        if (s.Trim().Length > 0) history.Add(s);
                    }
                }
            }
            catch { }
            List<string> suggests = new List<string>();
            try
            {
                if (File.Exists(suggestFile))
                {
                    foreach (string l in File.ReadAllLines(suggestFile, Encoding.UTF8))
                    {
                        string s = l.Trim();
                        if (s.Length > 0) suggests.Add(s);
                    }
                }
            }
            catch { }

            StringBuilder buf = new StringBuilder();
            int cursor = 0;
            int histIdx = history.Count;
            string stash = "";
            string promptColored = Pink + Bold + prompt + R;
            string result = null;
            bool canceled = false;
            bool oldCtrlC = false;
            try { oldCtrlC = Console.TreatControlCAsInput; Console.TreatControlCAsInput = true; } catch { }
            try
            {
                Console.Write(Esc + "?25h");
                Action redraw = delegate()
                {
                    string text = buf.ToString();
                    string before = text.Substring(0, cursor);
                    string after = text.Substring(cursor);
                    string ghost = "";
                    if (after.Length == 0 && text.Length > 0)
                    {
                        foreach (string s in suggests)
                        {
                            if (s.Length > text.Length && s.StartsWith(text, StringComparison.OrdinalIgnoreCase))
                            {
                                ghost = s.Substring(text.Length);
                                break;
                            }
                        }
                    }
                    StringBuilder line = new StringBuilder();
                    line.Append("\r").Append(promptColored).Append(Text).Append(before).Append(R).Append(Esc).Append("K");
                    if (after.Length == 0)
                    {
                        if (ghost.Length > 0) line.Append(Dim).Append(ghost).Append(R).Append(Esc).Append(ghost.Length).Append("D");
                    }
                    else
                    {
                        line.Append(Text).Append(after).Append(R).Append(Esc).Append(after.Length).Append("D");
                    }
                    Console.Write(line.ToString());
                    Console.Out.Flush();
                };

                redraw();
                while (true)
                {
                    ConsoleKeyInfo ki = Console.ReadKey(true);
                    bool ctrl = (ki.Modifiers & ConsoleModifiers.Control) != 0;
                    if (ctrl && ki.Key == ConsoleKey.C)
                    {
                        buf.Length = 0; cursor = 0; histIdx = history.Count; stash = "";
                        Console.Write("\n");
                        redraw();
                        continue;
                    }
                    if (ki.Key == ConsoleKey.Escape)
                    {
                        canceled = true;
                        break;
                    }
                    if (ki.Key == ConsoleKey.Enter)
                    {
                        result = buf.ToString();
                        break;
                    }
                    if (ki.Key == ConsoleKey.UpArrow || (ctrl && ki.Key == ConsoleKey.P))
                    {
                        if (history.Count > 0 && histIdx > 0)
                        {
                            if (histIdx == history.Count) stash = buf.ToString();
                            histIdx--;
                            buf.Length = 0; buf.Append(history[histIdx]); cursor = buf.Length;
                            redraw();
                        }
                        continue;
                    }
                    if (ki.Key == ConsoleKey.DownArrow || (ctrl && ki.Key == ConsoleKey.N))
                    {
                        if (histIdx < history.Count)
                        {
                            histIdx++;
                            buf.Length = 0;
                            buf.Append(histIdx == history.Count ? stash : history[histIdx]);
                            cursor = buf.Length;
                            redraw();
                        }
                        continue;
                    }
                    if (ki.Key == ConsoleKey.LeftArrow)
                    {
                        if (cursor > 0) { cursor--; redraw(); }
                        continue;
                    }
                    if (ki.Key == ConsoleKey.RightArrow)
                    {
                        if (cursor < buf.Length) { cursor++; redraw(); }
                        continue;
                    }
                    if (ki.Key == ConsoleKey.Home || (ctrl && ki.Key == ConsoleKey.A))
                    {
                        if (cursor != 0) { cursor = 0; redraw(); }
                        continue;
                    }
                    if (ki.Key == ConsoleKey.End || (ctrl && ki.Key == ConsoleKey.E))
                    {
                        if (cursor != buf.Length) { cursor = buf.Length; redraw(); }
                        continue;
                    }
                    if (ctrl && ki.Key == ConsoleKey.U)
                    {
                        buf.Length = 0; cursor = 0; redraw();
                        continue;
                    }
                    if (ctrl && ki.Key == ConsoleKey.K)
                    {
                        if (cursor < buf.Length) { buf.Length = cursor; redraw(); }
                        continue;
                    }
                    if (ctrl && ki.Key == ConsoleKey.W)
                    {
                        int p = cursor;
                        while (p > 0 && buf[p - 1] == ' ') p--;
                        while (p > 0 && buf[p - 1] != ' ') p--;
                        if (p < cursor) { buf.Remove(p, cursor - p); cursor = p; redraw(); }
                        continue;
                    }
                    if (ki.Key == ConsoleKey.Backspace)
                    {
                        if (cursor > 0) { buf.Remove(cursor - 1, 1); cursor--; redraw(); }
                        continue;
                    }
                    if (ki.Key == ConsoleKey.Delete)
                    {
                        if (cursor < buf.Length) { buf.Remove(cursor, 1); redraw(); }
                        continue;
                    }
                    if (ki.Key == ConsoleKey.Tab)
                    {
                        string text = buf.ToString();
                        string match = null;
                        foreach (string s in suggests)
                        {
                            if (s.Length > text.Length && s.StartsWith(text, StringComparison.OrdinalIgnoreCase)) { match = s; break; }
                        }
                        if (match != null)
                        {
                            buf.Length = 0; buf.Append(match); cursor = buf.Length;
                            redraw();
                        }
                        continue;
                    }
                    char ch = ki.KeyChar;
                    if (ch >= ' ' && ch != '\u007f')
                    {
                        buf.Insert(cursor, ch);
                        cursor++;
                        redraw();
                    }
                }
            }
            finally
            {
                try { Console.TreatControlCAsInput = oldCtrlC; } catch { }
                try { Console.Write(R + Esc + "?25h"); Console.Out.Flush(); } catch { }
            }

            if (canceled)
            {
                Console.Write("\r" + promptColored + Esc + "K");
                Console.Out.Flush();
                return 4;
            }

            Console.Write("\r" + promptColored + Text + result + R + Esc + "K\n");
            Console.Out.Flush();
            try
            {
                File.WriteAllText(outFile, result, new UTF8Encoding(false));
                string trimmed = result.Trim();
                if (trimmed.Length > 0 && (history.Count == 0 || history[history.Count - 1] != result))
                {
                    history.Add(result);
                    int skip = history.Count > 200 ? history.Count - 200 : 0;
                    List<string> tail = history.GetRange(skip, history.Count - skip);
                    File.WriteAllLines(histFile, tail.ToArray(), new UTF8Encoding(false));
                }
            }
            catch { }
            return 0;
        }

        private static int CmdUi(string[] args)
        {
            if (args.Length < 2) return 64;
            string sub = args[1].ToLowerInvariant();
            if (sub == "check") return EnableVt() ? 0 : 1;
            if (sub == "pick") return CmdUiPick(args);
            if (sub == "line") return CmdUiLine(args);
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
            private static readonly string[] Frames = { "▁▃▅▇", "▃▅▇▅", "▅▇▅▃", "▇▅▃▁", "▅▃▁▃", "▃▁▃▅" };
            private static readonly string[] Dots = { "   ", ".  ", ".. ", "...", " ..", "  ." };
            private readonly string label;
            private bool enabled;
            private int frame;
            private bool drawn;

            public Spinner() : this("") { }

            public Spinner(string label)
            {
                this.label = label ?? "";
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
                    string wave = Frames[frame % Frames.Length];
                    string dots = Dots[frame % Dots.Length];
                    StringBuilder line = new StringBuilder();
                    line.Append("\r  ");
                    if (label.Length > 0) line.Append(Lav).Append(label).Append(R).Append("  ");
                    line.Append(Pink2).Append(Bold).Append(wave).Append(R).Append(" ").Append(Dim).Append(dots).Append(R);
                    Console.Write(line.ToString());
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
                    if (drawn)
                    {
                        int clear = Math.Max(24, 2 + label.Length + (label.Length > 0 ? 2 : 0) + 4 + 1 + 3 + 4);
                        Console.Write("\r" + new string(' ', clear) + "\r");
                    }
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
