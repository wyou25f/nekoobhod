using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net.Security;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace NekoBhod
{
    internal static class Program
    {
        private static string root;
        private static string pidFile;
        private static string logFile;
        private static readonly object logLock = new object();

        [STAThread]
        private static void Main(string[] args)
        {
            bool noStart = false;
            foreach (string a in args)
            {
                if (string.Equals(a, "-NoStart", StringComparison.OrdinalIgnoreCase)) noStart = true;
            }

            root = Directory.GetParent(Application.StartupPath).FullName;
            pidFile = Path.Combine(root, "nekobhod.traypid");
            logFile = Path.Combine(root, "logs", "tray.log");

            using (var mutex = new Mutex(false, "Local\\NekoBhodTray"))
            {
                bool owned = false;
                try { owned = mutex.WaitOne(0); }
                catch (AbandonedMutexException) { owned = true; }
                if (!owned) return;

                try { File.WriteAllText(pidFile, Process.GetCurrentProcess().Id.ToString()); }
                catch { }

                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.ThreadException += delegate(object s, ThreadExceptionEventArgs e) { Log("UI: " + e.Exception.Message); };
                AppDomain.CurrentDomain.UnhandledException += delegate(object s, UnhandledExceptionEventArgs e)
                {
                    var ex = e.ExceptionObject as Exception;
                    Log("fatal: " + (ex != null ? ex.Message : "unknown"));
                };

                using (var app = new TrayApp(noStart))
                {
                    Application.Run(app);
                }
            }
        }

        internal static void Log(string text)
        {
            try
            {
                lock (logLock)
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(logFile));
                    File.AppendAllText(logFile, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " " + text + Environment.NewLine, Encoding.UTF8);
                }
            }
            catch { }
        }
    }

    internal sealed class TrayApp : ApplicationContext
    {
        private readonly NotifyIcon notify;
        private readonly ContextMenuStrip menu;
        private readonly ToolStripMenuItem miStatus;
        private readonly ToolStripMenuItem miNet;
        private readonly ToolStripMenuItem miStart;
        private readonly ToolStripMenuItem miStop;
        private readonly ToolStripMenuItem miRestart;
        private readonly ToolStripMenuItem miTg;
        private readonly ToolStripMenuItem miUpd;
        private readonly System.Windows.Forms.Timer timer;
        private readonly Thread probe;

        private readonly string root;
        private readonly string bat;
        private readonly string enginePidFile;
        private readonly string trayPidFile;
        private readonly string tgLink;
        private readonly string tgWebUrl;
        private readonly string autofixScript;
        private readonly string autofixLog;
        private readonly string gamesScript;
        private readonly string latencyScript;
        private readonly string updateScript;
        private readonly string speedScript;
        private readonly string coverageScript;
        private readonly string nkbExe;
        private readonly string versionFile;
        private volatile bool updateAvailable;
        private volatile bool updateBusy;
        private DateTime lastUpdateCheck = DateTime.MinValue;

        private volatile bool disposed;
        private volatile string netText = "Сеть: измеряю...";
        private volatile int netFail;
        private int ticks;
        private bool autoFixDone;
        private DateTime lastAutoFix = DateTime.MinValue;
        private readonly object fixLock = new object();

        [DllImport("psapi.dll")]
        private static extern bool EmptyWorkingSet(IntPtr hProcess);

        [DllImport("kernel32.dll")]
        private static extern IntPtr OpenProcess(uint access, bool inherit, int pid);

        [DllImport("kernel32.dll")]
        private static extern bool CloseHandle(IntPtr handle);

        private const uint PROCESS_QUERY_INFORMATION = 0x0400;
        private const uint PROCESS_SET_QUOTA = 0x0100;

        public TrayApp(bool noStart)
        {
            root = Directory.GetParent(Application.StartupPath).FullName;
            bat = Path.Combine(root, "nekobhod.bat");
            enginePidFile = Path.Combine(root, "nekobhod.winpid");
            trayPidFile = Path.Combine(root, "nekobhod.traypid");
            tgLink = Path.Combine(root, "logs", "tg-link.txt");
            tgWebUrl = Path.Combine(root, "tools", "tgweb", "url.txt");
            autofixScript = Path.Combine(root, "tools", "autofix.ps1");
            autofixLog = Path.Combine(root, "logs", "autofix.log");
            gamesScript = Path.Combine(root, "tools", "games.ps1");
            latencyScript = Path.Combine(root, "tools", "latency.ps1");
            updateScript = Path.Combine(root, "tools", "update.ps1");
            speedScript = Path.Combine(root, "tools", "speedtest.ps1");
            coverageScript = Path.Combine(root, "tools", "coverage.ps1");
            nkbExe = Path.Combine(root, "tools", "nkb.exe");
            versionFile = Path.Combine(root, "VERSION");

            notify = new NotifyIcon();
            string iconPath = Path.Combine(root, "nekobhod.ico");
            try { notify.Icon = File.Exists(iconPath) ? new Icon(iconPath) : SystemIcons.Application; }
            catch { notify.Icon = SystemIcons.Application; }
            notify.Text = "NekoBход";
            notify.Visible = true;
            notify.DoubleClick += delegate { ShowStatusBalloon(); };
            notify.BalloonTipClicked += delegate { if (updateAvailable) CheckUpdates(true); else ShowStatusBalloon(); };

            menu = new ContextMenuStrip();

            miStatus = new ToolStripMenuItem("Обход: проверяю...") { Enabled = false };
            miNet = new ToolStripMenuItem("Сеть: измеряю...") { Enabled = false };
            menu.Items.Add(miStatus);
            menu.Items.Add(miNet);
            var miDetails = new ToolStripMenuItem("Статус и диагностика");
            miDetails.Click += delegate { ShowDetails(); };
            menu.Items.Add(miDetails);
            menu.Items.Add(new ToolStripSeparator());

            miStart = new ToolStripMenuItem("Запустить обход");
            miStop = new ToolStripMenuItem("Остановить обход");
            miRestart = new ToolStripMenuItem("Перезапустить обход");
            miStart.Click += delegate { StartBat("--start"); Balloon("Запускаю обход..."); };
            miStop.Click += delegate { StartBat("--stop"); Balloon("Останавливаю обход..."); };
            miRestart.Click += delegate { StartBat("--restart"); Balloon("Перезапускаю обход..."); };
            menu.Items.Add(miStart);
            menu.Items.Add(miStop);
            menu.Items.Add(miRestart);
            menu.Items.Add(new ToolStripSeparator());

            var miModrinth = new ToolStripMenuItem("Modrinth: проверить и починить");
            miModrinth.Click += delegate
            {
                Balloon("Проверяю Modrinth и CDN, чищу медленные адреса...");
                RunAutofix("Modrinth", true, true);
            };
            menu.Items.Add(miModrinth);

            var miAutofix = new ToolStripMenuItem("Автофикс");
            var miFixAll = new ToolStripMenuItem("Проверить и починить всё");
            var miFixLog = new ToolStripMenuItem("Показать журнал");
            var miFixReset = new ToolStripMenuItem("Сбросить автофикс");
            miFixAll.Click += delegate
            {
                Balloon("Проверяю все сервисы...");
                RunAutofix("", true, true);
            };
            miFixLog.Click += delegate { OpenLog(); };
            miFixReset.Click += delegate { RunAutofixReset(); };
            miAutofix.DropDownItems.Add(miFixAll);
            miAutofix.DropDownItems.Add(miFixLog);
            miAutofix.DropDownItems.Add(miFixReset);
            menu.Items.Add(miAutofix);

            var miPingMenu = new ToolStripMenuItem("Пинг и скорость");
            var miPing = new ToolStripMenuItem("Пинг ключевых сайтов (TCP RTT)");
            var miSpeed = new ToolStripMenuItem("Замер скорости и стратегий");
            var miGames = new ToolStripMenuItem("Игры: пинг до серверов");
            var miLat = new ToolStripMenuItem("Пинг: где тормозит (DNS/TCP/TLS)");
            miPing.Click += delegate { RunNkbPing(); };
            miSpeed.Click += delegate { RunVisible(speedScript, ""); };
            miGames.Click += delegate { RunVisible(gamesScript, "-Ping"); };
            miLat.Click += delegate { RunVisible(latencyScript, "-Set key"); };
            miPingMenu.DropDownItems.Add(miPing);
            miPingMenu.DropDownItems.Add(miSpeed);
            miPingMenu.DropDownItems.Add(miGames);
            miPingMenu.DropDownItems.Add(miLat);
            menu.Items.Add(miPingMenu);
            var miCoverage = new ToolStripMenuItem("Покрытие сайтов (что в обходе)");
            miCoverage.Click += delegate { RunVisible(coverageScript, ""); };
            menu.Items.Add(miCoverage);
            menu.Items.Add(new ToolStripSeparator());

            var miTelegram = new ToolStripMenuItem("Telegram");
            miTg = new ToolStripMenuItem("Прокси: проверяю...");
            var miTgWeb = new ToolStripMenuItem("Telegram Web в браузере");
            miTg.Click += delegate { OnTelegramClick(); };
            miTgWeb.Click += delegate { OpenTelegramWeb(); };
            miTelegram.DropDownItems.Add(miTg);
            miTelegram.DropDownItems.Add(miTgWeb);
            menu.Items.Add(miTelegram);
            menu.Items.Add(new ToolStripSeparator());

            miUpd = new ToolStripMenuItem("Проверить обновления");
            var miMenu = new ToolStripMenuItem("Открыть меню NekoBход");
            var miFolder = new ToolStripMenuItem("Открыть папку");
            var miExit = new ToolStripMenuItem("Выход");
            miUpd.Click += delegate { CheckUpdates(true); };
            miMenu.Click += delegate { StartDetached(bat, ""); };
            miFolder.Click += delegate { StartDetached("explorer.exe", "\"" + root + "\""); };
            miExit.Click += delegate { ExitApp(); };
            menu.Items.Add(miUpd);
            menu.Items.Add(miMenu);
            menu.Items.Add(miFolder);
            menu.Items.Add(miExit);

            notify.ContextMenuStrip = menu;

            probe = new Thread(ProbeLoop);
            probe.IsBackground = true;
            probe.Start();

            // 5 s instead of 2 s: half the wakeups, process scans and TCP probes.
            // One-off/periodic tasks below are rescheduled in ticks to keep the
            // same wall-clock cadence (first autofix ~25 s, trim 10 min, 6 h).
            timer = new System.Windows.Forms.Timer { Interval = 5000 };
            timer.Tick += delegate { OnTick(); };
            timer.Start();

            RefreshUi(GetEngine());

            if (!noStart)
            {
                var engine = GetEngine();
                if (engine.State == "stopped") StartBat("--start");
            }
        }

        private static bool IsAdmin()
        {
            try
            {
                using (var id = WindowsIdentity.GetCurrent())
                {
                    return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
                }
            }
            catch { return false; }
        }

        private string ReadFirstLine(string path)
        {
            try
            {
                if (!File.Exists(path)) return "";
                foreach (string line in File.ReadAllLines(path))
                {
                    string t = line.Trim();
                    if (t.Length > 0) return t;
                }
            }
            catch { }
            return "";
        }

        private Process GetEngineProcess()
        {
            try
            {
                string saved = ReadFirstLine(enginePidFile);
                int pid;
                if (int.TryParse(saved, out pid))
                {
                    var p = Process.GetProcessById(pid);
                    if (p != null && string.Equals(p.ProcessName, "winws2", StringComparison.OrdinalIgnoreCase)) return p;
                }
            }
            catch { }
            return null;
        }

        private struct EngineState
        {
            public string State;
            public int Pid;
        }

        private EngineState GetEngine()
        {
            var p = GetEngineProcess();
            if (p != null)
            {
                int pid = p.Id;
                try { p.Dispose(); } catch { }
                return new EngineState { State = "running", Pid = pid };
            }

            Process[] any;
            try { any = Process.GetProcessesByName("winws2"); }
            catch { any = new Process[0]; }
            try
            {
                if (any.Length > 0) return new EngineState { State = "foreign", Pid = any[0].Id };
                return new EngineState { State = "stopped", Pid = 0 };
            }
            finally
            {
                foreach (var q in any) { try { q.Dispose(); } catch { } }
            }
        }

        private static bool TestTg()
        {
            try
            {
                using (var client = new TcpClient())
                {
                    IAsyncResult ar = client.BeginConnect("127.0.0.1", 1443, null, null);
                    if (!ar.AsyncWaitHandle.WaitOne(400)) return false;
                    client.EndConnect(ar);
                    return true;
                }
            }
            catch { return false; }
        }

        private static int MeasureTls(string host, int timeoutMs)
        {
            var sw = Stopwatch.StartNew();
            try
            {
                using (var tcp = new TcpClient())
                {
                    IAsyncResult ar = tcp.BeginConnect(host, 443, null, null);
                    if (!ar.AsyncWaitHandle.WaitOne(timeoutMs)) return -1;
                    tcp.EndConnect(ar);
                    tcp.ReceiveTimeout = timeoutMs;
                    tcp.SendTimeout = timeoutMs;
                    using (var ssl = new SslStream(tcp.GetStream(), false, delegate { return true; }))
                    {
                        ssl.ReadTimeout = timeoutMs;
                        ssl.WriteTimeout = timeoutMs;
                        ssl.AuthenticateAsClient(host);
                        byte[] req = Encoding.ASCII.GetBytes("HEAD / HTTP/1.1\r\nHost: " + host + "\r\nUser-Agent: NekoBhod\r\nConnection: close\r\n\r\n");
                        ssl.Write(req, 0, req.Length);
                        ssl.Flush();
                        byte[] buf = new byte[64];
                        int n = ssl.Read(buf, 0, buf.Length);
                        if (n <= 0) return -1;
                        return (int)sw.ElapsedMilliseconds;
                    }
                }
            }
            catch { return -1; }
        }

        private void ProbeLoop()
        {
            string[] hosts = { "discord.com", "www.youtube.com", "modrinth.com", "api.modrinth.com", "github.com", "x.com", "www.cloudflare.com" };
            string[] labels = { "D", "YT", "MR", "API", "GH", "X", "CF" };
            while (!disposed)
            {
                var parts = new StringBuilder();
                int bad = 0;
                for (int i = 0; i < hosts.Length; i++)
                {
                    int ms = MeasureTls(hosts[i], 4000);
                    if (i > 0) parts.Append(" · ");
                    parts.Append(labels[i]).Append(' ');
                    if (ms > 0) parts.Append(ms).Append(" мс");
                    else
                    {
                        parts.Append("нет");
                        bad++;
                    }
                }
                netText = "Сеть: " + parts.ToString();
                // Одиночный таймаут — это ещё не авария; два цикла подряд
                // с ошибками включают автофикс (в OnTick, с паузой 20 минут).
                netFail = bad > 0 ? netFail + 1 : 0;

                for (int i = 0; i < 20 && !disposed; i++) Thread.Sleep(1000);
            }
        }

        private void StartBat(string args)
        {
            try
            {
                var psi = new ProcessStartInfo("cmd.exe");
                psi.Arguments = "/c \"\"" + bat + "\" " + args + (IsAdmin() ? " --elevated" : "") + "\"";
                if (IsAdmin())
                {
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    psi.WindowStyle = ProcessWindowStyle.Hidden;
                }
                else
                {
                    psi.UseShellExecute = true;
                    psi.Verb = "runas";
                    psi.WindowStyle = ProcessWindowStyle.Hidden;
                }
                Process.Start(psi);
            }
            catch (Exception ex) { Program.Log("start bat: " + ex.Message); }
        }

        private int RunScriptHidden(string script, string argLine, int timeoutMs)
        {
            if (!File.Exists(script)) return 2;
            try
            {
                var psi = new ProcessStartInfo("powershell.exe",
                    "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\" " + argLine);
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.WindowStyle = ProcessWindowStyle.Hidden;
                using (var p = Process.Start(psi))
                {
                    if (p == null) return 2;
                    if (!p.WaitForExit(timeoutMs))
                    {
                        try { p.Kill(); } catch { }
                        return 124;
                    }
                    return p.ExitCode;
                }
            }
            catch (Exception ex) { Program.Log("hidden script: " + ex.Message); return 2; }
        }

        private string LocalVersion()
        {
            try { if (File.Exists(versionFile)) return File.ReadAllText(versionFile).Trim(); }
            catch { }
            return "?";
        }

        private void CheckUpdates(bool interactive)
        {
            if (!File.Exists(updateScript)) { Balloon("Не найден tools\\update.ps1"); return; }
            if (updateBusy)
            {
                if (interactive) Balloon("Проверка обновлений уже идёт...");
                return;
            }
            updateBusy = true;
            try
            {
                int rc = RunScriptHidden(updateScript, "-Check", interactive ? 60000 : 40000);
                if (!interactive)
                {
                    if (rc == 10)
                    {
                        bool was = updateAvailable;
                        updateAvailable = true;
                        if (!was && !disposed) Balloon("Доступна новая версия NekoBход. Нажмите на уведомление или «Проверить обновления».");
                    }
                    else if (rc == 0) updateAvailable = false;
                    return;
                }
                if (rc == 2)
                {
                    MessageBox.Show("Не удалось связаться с GitHub. Проверьте интернет и повторите.", "NekoBход", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return;
                }
                if (rc == 10)
                {
                    var ans = MessageBox.Show("Доступна новая версия NekoBход (у вас v" + LocalVersion() + ").\n\nСкачать установщик и запустить его сейчас?",
                        "NekoBход · обновление", MessageBoxButtons.YesNo, MessageBoxIcon.Question);
                    if (ans == DialogResult.Yes)
                    {
                        Balloon("Скачиваю установщик NekoBход...");
                        int rc2 = RunScriptHidden(updateScript, "-InstallApp", 300000);
                        if (rc2 == 20)
                        {
                            updateAvailable = false;
                            Balloon("Установщик запущен: следуйте окну NekoBход Setup.");
                        }
                        else if (rc2 == 0)
                        {
                            updateAvailable = false;
                            Balloon("У вас уже последняя версия.");
                        }
                        else Balloon("Не удалось скачать установщик. Попробуйте позже или скачайте с сайта проекта.");
                    }
                    return;
                }
                if (rc == 11)
                {
                    var ans = MessageBox.Show("Доступна новая версия TgWsProxy (прокси Telegram).\n\nСкачать и обновить сейчас?",
                        "NekoBход · обновление", MessageBoxButtons.YesNo, MessageBoxIcon.Question);
                    if (ans == DialogResult.Yes)
                    {
                        int rc2 = RunScriptHidden(updateScript, "-Apply", 180000);
                        Balloon(rc2 == 0 ? "TgWsProxy обновлён." : "Не удалось обновить TgWsProxy.");
                    }
                    return;
                }
                if (rc == 0)
                {
                    updateAvailable = false;
                    MessageBox.Show("Обновлений нет — у вас последняя версия NekoBход.", "NekoBход", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return;
                }
                MessageBox.Show("Проверка обновлений завершилась с кодом " + rc + ".", "NekoBход", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
            finally { updateBusy = false; }
        }

        private void RunNkbPing()
        {
            if (!File.Exists(nkbExe)) { Balloon("Не найден tools\\nkb.exe"); return; }
            try
            {
                var psi = new ProcessStartInfo("cmd.exe", "/k chcp 65001 >nul & \"\"" + nkbExe + "\" ping spin\"");
                psi.UseShellExecute = true;
                Process.Start(psi);
            }
            catch (Exception ex) { Program.Log("nkb ping: " + ex.Message); }
        }

        private void RunVisible(string script, string argLine)
        {
            try
            {
                if (!File.Exists(script)) { Balloon("Не найден " + Path.GetFileName(script)); return; }
                var psi = new ProcessStartInfo("cmd.exe");
                psi.Arguments = "/k powershell -NoProfile -ExecutionPolicy Bypass -File \"" + script + "\" " + argLine;
                psi.UseShellExecute = true;
                if (!IsAdmin()) psi.Verb = "runas";
                Process.Start(psi);
            }
            catch (Exception ex) { Program.Log("run visible: " + ex.Message); }
        }

        private void StartDetached(string file, string args)
        {
            try
            {
                var psi = new ProcessStartInfo(file, args);
                psi.UseShellExecute = true;
                Process.Start(psi);
            }
            catch (Exception ex) { Program.Log("start: " + ex.Message); }
        }

        private void StartTgProxy()
        {
            string script = Path.Combine(root, "tools", "tg-proxy.ps1");
            if (!File.Exists(script)) { Balloon("Не найден tools\\tg-proxy.ps1"); return; }
            try
            {
                var psi = new ProcessStartInfo("cmd.exe");
                psi.Arguments = "/c powershell -NoProfile -ExecutionPolicy Bypass -File \"" + script + "\" -NoOpen";
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.WindowStyle = ProcessWindowStyle.Hidden;
                Process.Start(psi);
            }
            catch (Exception ex) { Program.Log("tg proxy: " + ex.Message); }
        }

        private void OnTelegramClick()
        {
            if (TestTg())
            {
                try
                {
                    if (File.Exists(tgLink))
                    {
                        foreach (string line in File.ReadAllLines(tgLink))
                        {
                            string t = line.Trim();
                            if (t.StartsWith("tg://", StringComparison.OrdinalIgnoreCase))
                            {
                                StartDetached(t, "");
                                return;
                            }
                        }
                    }
                }
                catch { }
                Balloon("Прокси работает. Ссылка: logs\\tg-link.txt");
            }
            else
            {
                StartTgProxy();
                Balloon("Запускаю прокси Telegram...");
            }
        }

        private void OpenTelegramWeb()
        {
            string url = ReadFirstLine(tgWebUrl);
            if (url.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) StartDetached(url, "");
            else Balloon("Telegram Web ещё не настроен: меню [T] -> [2].");
        }

        private void RunAutofix(string only, bool allowRestart, bool mayElevate)
        {
            if (!File.Exists(autofixScript)) return;
            lock (fixLock)
            {
                if (DateTime.Now - lastAutoFix < TimeSpan.FromSeconds(20)) return;
                lastAutoFix = DateTime.Now;
            }
            try
            {
                string arg = "-Quiet" + (allowRestart ? "" : " -NoRestart");
                if (only != null && only.Length > 0) arg += " -Only " + only;
                if (IsAdmin())
                {
                    var psi = new ProcessStartInfo("cmd.exe");
                    psi.Arguments = "/c powershell -NoProfile -ExecutionPolicy Bypass -File \"" + autofixScript + "\" " + arg;
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    psi.WindowStyle = ProcessWindowStyle.Hidden;
                    Process.Start(psi);
                }
                else if (mayElevate)
                {
                    var psi = new ProcessStartInfo("powershell.exe");
                    psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + autofixScript + "\" " + arg;
                    psi.UseShellExecute = true;
                    psi.Verb = "runas";
                    psi.WindowStyle = ProcessWindowStyle.Hidden;
                    Process.Start(psi);
                }
            }
            catch (Exception ex) { Program.Log("autofix: " + ex.Message); }
        }

        private void RunAutofixReset()
        {
            try
            {
                if (!File.Exists(autofixScript)) return;
                var psi = new ProcessStartInfo("cmd.exe");
                psi.Arguments = "/k powershell -NoProfile -ExecutionPolicy Bypass -File \"" + autofixScript + "\" -Reset";
                psi.UseShellExecute = true;
                if (!IsAdmin()) psi.Verb = "runas";
                Process.Start(psi);
            }
            catch (Exception ex) { Program.Log("autofix reset: " + ex.Message); }
        }

        private void OpenLog()
        {
            try
            {
                if (!File.Exists(autofixLog))
                {
                    Balloon("Журнал пуст: автофикс ещё не запускался.");
                    return;
                }
                StartDetached("notepad.exe", "\"" + autofixLog + "\"");
            }
            catch (Exception ex) { Program.Log("open log: " + ex.Message); }
        }

        private static void TrimEngine(Process p)
        {
            if (p == null) return;
            IntPtr h = IntPtr.Zero;
            try
            {
                h = OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_SET_QUOTA, false, p.Id);
                if (h != IntPtr.Zero) EmptyWorkingSet(h);
            }
            catch { }
            finally
            {
                if (h != IntPtr.Zero) CloseHandle(h);
            }
        }

        private void OnTick()
        {
            ticks++;
            var engine = GetEngine();
            RefreshUi(engine);

            // Каждые 10 минут отдаём неактивные страницы движка системе.
            if (ticks % 120 == 0)
            {
                var ep = GetEngineProcess();
                try { TrimEngine(ep); } finally { if (ep != null) { try { ep.Dispose(); } catch { } } }
                try { TrimEngine(Process.GetCurrentProcess()); } catch { }
            }

            bool running = engine.State == "running";

            // Первый автофикс — примерно через 25 с после старта, когда обход уже поднялся.
            if (!autoFixDone && ticks >= 5 && running && IsAdmin())
            {
                autoFixDone = true;
                RunAutofix("", true, false);
            }
            else if (autoFixDone && ticks % 4320 == 0 && running && IsAdmin())
            {
                RunAutofix("", false, false);
            }

            // Тихая проверка обновлений: через минуту после старта и раз в час.
            if ((ticks == 12 || ticks % 720 == 0) && !updateBusy && DateTime.Now - lastUpdateCheck > TimeSpan.FromMinutes(25))
            {
                lastUpdateCheck = DateTime.Now;
                var ut = new Thread(delegate() { CheckUpdates(false); });
                ut.IsBackground = true;
                ut.Start();
            }

            // Умный автоподхват: если ключевые сайты не отвечают два цикла
            // подряд, запускаем полный автофикс (не чаще раза в 20 минут).
            if (running && netFail >= 2 && IsAdmin() && DateTime.Now - lastAutoFix > TimeSpan.FromMinutes(20))
            {
                Balloon("Сайты не отвечают — запускаю автофикс.");
                RunAutofix("", true, false);
                netFail = 0;
            }
        }

        private static string FormatUptime(TimeSpan t)
        {
            if (t.TotalHours >= 1) return string.Format("{0}:{1:00}", (int)t.TotalHours, t.Minutes);
            return string.Format("{0} мин", Math.Max(1, (int)t.TotalMinutes));
        }

        private void RefreshUi(EngineState engine)
        {
            Process proc = null;
            try { if (engine.Pid > 0) proc = Process.GetProcessById(engine.Pid); }
            catch { }

            long mb = 0;
            string up = "";
            try
            {
                if (proc != null)
                {
                    try { mb = proc.WorkingSet64 / 1048576; } catch { }
                    try { up = FormatUptime(DateTime.Now - proc.StartTime); } catch { }
                }
            }
            finally
            {
                if (proc != null) { try { proc.Dispose(); } catch { } }
            }

            switch (engine.State)
            {
                case "running":
                    miStatus.Text = "Обход: работает · PID " + engine.Pid + (mb > 0 ? " · " + mb + " МБ" : "") + (up.Length > 0 ? " · " + up : "");
                    break;
                case "foreign":
                    miStatus.Text = "Обход: другой winws2 (PID " + engine.Pid + ")";
                    break;
                default:
                    miStatus.Text = "Обход: остановлен";
                    break;
            }
            miStart.Enabled = engine.State != "running";
            miStop.Enabled = engine.State != "stopped";

            string net = netText;
            if (net.Length > 120) net = net.Substring(0, 117) + "...";
            miNet.Text = net;

            if (TestTg()) miTg.Text = "Прокси работает (127.0.0.1:1443)";
            else miTg.Text = "Прокси выключен — нажмите, чтобы включить";

            miUpd.Text = updateAvailable ? "Проверить обновления (есть новее)" : "Проверить обновления";

            string tip = engine.State == "running" ? "NekoBход — обход работает" : "NekoBход — обход остановлен";
            if (tip.Length > 63) tip = tip.Substring(0, 63);
            notify.Text = tip;
        }

        private void ShowStatusBalloon()
        {
            var engine = GetEngine();
            string text = engine.State == "running" ? "Обход работает. " : "Обход остановлен. ";
            text += netText.Replace("Сеть: ", "Сеть: ");
            if (updateAvailable) text += " Доступно обновление NekoBход.";
            Balloon(text);
        }

        private void ShowDetails()
        {
            var engine = GetEngine();
            Process proc = null;
            try { if (engine.Pid > 0) proc = Process.GetProcessById(engine.Pid); }
            catch { }
            long mb = 0;
            string up = "";
            try
            {
                if (proc != null)
                {
                    try { mb = proc.WorkingSet64 / 1048576; } catch { }
                    try { up = FormatUptime(DateTime.Now - proc.StartTime); } catch { }
                }
            }
            finally { if (proc != null) { try { proc.Dispose(); } catch { } } }

            string state;
            if (engine.State == "running") state = "работает · PID " + engine.Pid + (mb > 0 ? " · " + mb + " МБ" : "") + (up.Length > 0 ? " · " + up : "");
            else if (engine.State == "foreign") state = "запущен другой winws2 (PID " + engine.Pid + ")";
            else state = "остановлен";
            string msg = "NekoBход v" + LocalVersion() + "\n\n"
                + "Обход: " + state + "\n"
                + netText + "\n"
                + "Telegram-прокси: " + (TestTg() ? "работает (127.0.0.1:1443)" : "выключен") + "\n"
                + (updateAvailable ? "Доступно обновление приложения." : "Обновления проверяются автоматически.");
            MessageBox.Show(msg, "NekoBход · статус", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }

        private void Balloon(string text)
        {
            try { notify.ShowBalloonTip(3000, "NekoBход", text, ToolTipIcon.Info); }
            catch { }
        }

        private void ExitApp()
        {
            disposed = true;
            try { File.Delete(trayPidFile); } catch { }
            notify.Visible = false;
            notify.Dispose();
            ExitThread();
        }

        protected override void Dispose(bool disposing)
        {
            disposed = true;
            if (disposing)
            {
                timer.Dispose();
                notify.Dispose();
                menu.Dispose();
                try { File.Delete(trayPidFile); } catch { }
            }
            base.Dispose(disposing);
        }
    }
}
