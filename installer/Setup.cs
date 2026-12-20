using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Text;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("NekoBход Setup")]
[assembly: AssemblyDescription("Установщик NekoBход — обход DPI для Windows")]
[assembly: AssemblyProduct("NekoBход")]
[assembly: AssemblyCompany("NekoBход")]
[assembly: AssemblyVersion("2.9.0.0")]
[assembly: AssemblyFileVersion("2.9.0.0")]

namespace NekoBhodSetup
{
    static class Program
    {
        public const string Version = "2.9";
        public const string AppName = "NekoBход";
        public const string SiteUrl = "https://wyou25f.github.io/nekoobhod/";
        const string UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\NekoBhod";
        const string PayloadResource = "payload.bin";
        const string IconResource = "nekobhod-setup.ico";

        [STAThread]
        static int Main(string[] args)
        {
            Options opt = Options.Parse(args);
            string exe = Assembly.GetExecutingAssembly().Location;
            // When launched through the native stub, the real installer exe is
            // passed in NEKOBHOD_SETUP_EXE (the managed core itself runs from a
            // temporary folder). Use it for copying uninstall.exe and self-delete.
            string launcherExe = Environment.GetEnvironmentVariable("NEKOBHOD_SETUP_EXE");
            if (!string.IsNullOrEmpty(launcherExe) && File.Exists(launcherExe)) exe = launcherExe;
            bool isUninstallExe = string.Equals(Path.GetFileName(exe), "uninstall.exe", StringComparison.OrdinalIgnoreCase);

            if (opt.Help)
            {
                ShowHelp(opt.Silent);
                return 0;
            }

            if (opt.Uninstall || (isUninstallExe && !opt.ForceInstall))
            {
                return RunUninstall(opt, exe, isUninstallExe);
            }

            if (opt.Silent)
            {
                try
                {
                    string dir;
                    InstallCore(opt, exe, null, out dir);
                    Log("Silent install OK: " + dir);
                    return 0;
                }
                catch (Exception ex)
                {
                    Log("Silent install FAILED: " + ex);
                    return 1;
                }
            }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using (SetupForm form = new SetupForm(opt, exe))
            {
                Application.Run(form);
                return form.ExitCode;
            }
        }

        static void ShowHelp(bool silent)
        {
            string text =
                "NekoBход Setup " + Version + "\r\n\r\n" +
                "NekoBhod-Setup.exe              установить графически\r\n" +
                "NekoBhod-Setup.exe /S           тихая установка\r\n" +
                "NekoBhod-Setup.exe /D=папка     папка установки (для /S или GUI)\r\n" +
                "NekoBhod-Setup.exe /S /D=\"C:\\NekoBход\"\r\n" +
                "  /no-shortcuts                 не создавать ярлыки\r\n" +
                "  /no-win7                      не заменять WinDivert на версию для Windows 7\r\n" +
                "  /no-launch                    не запускать NekoBход после установки\r\n" +
                "NekoBhod-Setup.exe /uninstall   удалить NekoBход\r\n" +
                "NekoBhod-Setup.exe /uninstall /S  тихое удаление\r\n" +
                "NekoBhod-Setup.exe /help        эта справка\r\n\r\n" +
                "По умолчанию программа ставится в %LOCALAPPDATA%\\Programs\\NekoBход.\r\n" +
                "Если .NET Framework 4.x не установлен, установщик сам предложит скачать\r\n" +
                "и установить .NET Framework 4.8 (потребуются интернет и права администратора).";
            if (silent) Log(text);
            else MessageBox.Show(text, "NekoBход Setup", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }

        // ---------- Установка ----------

        public static long InstallCore(Options opt, string exe, Action<int, string> progress, out string finalDir)
        {
            string dir = ResolveInstallDir(opt);
            finalDir = dir;

            string full = Path.GetFullPath(dir);
            string root = Path.GetPathRoot(full);
            if (string.Equals(full.TrimEnd('\\'), root.TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Нельзя устанавливать NekoBход в корень диска.");

            Directory.CreateDirectory(full);

            using (Stream payload = Assembly.GetExecutingAssembly().GetManifestResourceStream(PayloadResource))
            {
                if (payload == null) throw new InvalidOperationException("В установщике повреждён встроенный архив (payload.bin).");
                long totalBytes = ExtractPayload(payload, full, progress);

                string targetExe = Path.Combine(full, "NekoBход.exe");
                string uninstall = Path.Combine(full, "uninstall.exe");
                if (!string.Equals(Path.GetFullPath(exe), Path.GetFullPath(uninstall), StringComparison.OrdinalIgnoreCase))
                {
                    if (File.Exists(uninstall)) { try { File.SetAttributes(uninstall, FileAttributes.Normal); } catch { } }
                    File.Copy(exe, uninstall, true);
                }

                if (IsWindows7() && !opt.NoWin7)
                {
                    ApplyWin7Driver(full);
                }

                if (!opt.NoShortcuts)
                {
                    CreateShortcuts(full, opt.DesktopShortcut, opt.SdkShortcut, opt.StartMenuShortcut);
                }

                WriteUninstallRegistry(full, targetExe, uninstall, totalBytes);
                return totalBytes;
            }
        }

        static int RunUninstall(Options opt, string exe, bool isUninstallExe)
        {
            try
            {
                string dir = opt.Dir;
                if (string.IsNullOrEmpty(dir) && isUninstallExe) dir = Path.GetDirectoryName(exe);
                if (string.IsNullOrEmpty(dir)) dir = GetInstalledDir();
                if (string.IsNullOrEmpty(dir))
                {
                    if (!opt.Silent) MessageBox.Show("NekoBход не найден: нет записи об установке.", "Удаление NekoBход", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return 1;
                }
                dir = Path.GetFullPath(dir);

                if (!opt.Silent)
                {
                    DialogResult r = MessageBox.Show(
                        "Удалить NekoBход " + Version + "?\n\nБудут удалены программа, ярлыки и папка установки:\n" + dir + "\n\nСохранённые настройки, скрипты и журналы в этой папке тоже будут удалены.",
                        "Удаление NekoBход", MessageBoxButtons.YesNo, MessageBoxIcon.Question, MessageBoxDefaultButton.Button2);
                    if (r != DialogResult.Yes) return 0;
                }

                RemoveShortcuts();
                try { Registry.CurrentUser.DeleteSubKeyTree(UninstallKey, false); } catch { }

                bool selfInside = IsSubPath(exe, dir);
                int errors = DeleteContents(dir, selfInside ? exe : null);
                if (errors > 0) Log("Uninstall: не удалось удалить файлов: " + errors + " (" + dir + ")");

                if (!opt.Silent)
                {
                    string msg = errors == 0
                        ? "NekoBход удалён."
                        : "NekoBход удалён, но некоторые файлы заняты (возможно, обход ещё запущен).\nЗакройте NekoBход и при необходимости удалите папку вручную:\n" + dir;
                    MessageBox.Show(msg, "Удаление NekoBход", MessageBoxButtons.OK, errors == 0 ? MessageBoxIcon.Information : MessageBoxIcon.Warning);
                }

                if (selfInside)
                {
                    ScheduleSelfDelete(exe, dir);
                }
                else
                {
                    try { if (Directory.Exists(dir)) Directory.Delete(dir, true); } catch { }
                }

                Log("Uninstall OK: " + dir);
                return 0;
            }
            catch (Exception ex)
            {
                Log("Uninstall FAILED: " + ex);
                if (!opt.Silent) MessageBox.Show("Не удалось удалить NekoBход:\n" + ex.Message, "Удаление NekoBход", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
        }

        static int DeleteContents(string dir, string keepFile)
        {
            int errors = 0;
            if (!Directory.Exists(dir)) return 0;
            string keepFull = keepFile != null ? Path.GetFullPath(keepFile) : null;
            try
            {
                string[] files = Directory.GetFiles(dir, "*", SearchOption.AllDirectories);
                foreach (string f in files)
                {
                    if (keepFull != null && string.Equals(Path.GetFullPath(f), keepFull, StringComparison.OrdinalIgnoreCase)) continue;
                    try { File.SetAttributes(f, FileAttributes.Normal); File.Delete(f); }
                    catch { errors++; }
                }
                string[] dirs = Directory.GetDirectories(dir, "*", SearchOption.AllDirectories);
                Array.Sort(dirs, delegate(string a, string b) { return b.Length.CompareTo(a.Length); });
                foreach (string d in dirs)
                {
                    try { Directory.Delete(d, false); } catch { errors++; }
                }
                if (keepFull == null)
                {
                    try { Directory.Delete(dir, false); } catch { errors++; }
                }
            }
            catch (Exception ex)
            {
                Log("DeleteContents: " + ex.Message);
                errors++;
            }
            return errors;
        }

        static void ScheduleSelfDelete(string exe, string dir)
        {
            try
            {
                string args = "/c ping -n 3 127.0.0.1 >nul & del /f /q \"" + exe + "\" & rmdir /s /q \"" + dir + "\"";
                ProcessStartInfo psi = new ProcessStartInfo("cmd.exe", args);
                psi.CreateNoWindow = true;
                psi.UseShellExecute = false;
                psi.WindowStyle = ProcessWindowStyle.Hidden;
                Process.Start(psi);
            }
            catch (Exception ex) { Log("ScheduleSelfDelete: " + ex.Message); }
        }

        static long ExtractPayload(Stream payload, string destDir, Action<int, string> progress)
        {
            long totalBytes = 0;
            string destRoot = Path.GetFullPath(destDir);
            if (!destRoot.EndsWith(Path.DirectorySeparatorChar.ToString())) destRoot += Path.DirectorySeparatorChar;

            using (BinaryReader br = new BinaryReader(payload, Encoding.UTF8, true))
            {
                byte[] magic = br.ReadBytes(8);
                if (Encoding.ASCII.GetString(magic) != "NKBHOOD1")
                    throw new InvalidDataException("Неверный формат встроенного архива.");
                int count = br.ReadInt32();
                for (int i = 0; i < count; i++)
                {
                    int nameLen = br.ReadInt32();
                    if (nameLen <= 0 || nameLen > 4096) throw new InvalidDataException("Повреждён список файлов архива.");
                    string rel = Encoding.UTF8.GetString(br.ReadBytes(nameLen));
                    int origLen = br.ReadInt32();
                    int compLen = br.ReadInt32();
                    if (compLen < 0 || origLen < 0) throw new InvalidDataException("Повреждены размеры файла: " + rel);
                    byte[] comp = br.ReadBytes(compLen);
                    if (comp.Length != compLen) throw new EndOfStreamException("Архив установщика обрезан.");

                    string relWin = rel.Replace('/', Path.DirectorySeparatorChar).Replace('\\', Path.DirectorySeparatorChar);
                    if (Path.IsPathRooted(relWin) || relWin.IndexOf(".." + Path.DirectorySeparatorChar) >= 0 || relWin == ".." || relWin.StartsWith(".." + Path.DirectorySeparatorChar))
                        throw new InvalidDataException("Недопустимый путь в архиве: " + rel);

                    string dest = Path.GetFullPath(Path.Combine(destRoot, relWin));
                    if (!dest.StartsWith(destRoot, StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("Путь выходит за папку установки: " + rel);

                    string parent = Path.GetDirectoryName(dest);
                    if (!string.IsNullOrEmpty(parent)) Directory.CreateDirectory(parent);
                    if (File.Exists(dest))
                    {
                        try { File.SetAttributes(dest, FileAttributes.Normal); } catch { }
                    }

                    using (MemoryStream ms = new MemoryStream(comp))
                    using (GZipStream gz = new GZipStream(ms, CompressionMode.Decompress))
                    using (FileStream fs = new FileStream(dest, FileMode.Create, FileAccess.Write, FileShare.None))
                    {
                        byte[] buf = new byte[65536];
                        int total = 0, n;
                        while ((n = gz.Read(buf, 0, buf.Length)) > 0)
                        {
                            fs.Write(buf, 0, n);
                            total += n;
                        }
                        if (total != origLen) throw new InvalidDataException("Размер распакованного файла не совпал: " + rel);
                    }
                    totalBytes += origLen;

                    if (progress != null) progress((int)((i + 1L) * 100L / count), rel);
                }
            }
            return totalBytes;
        }

        static void ApplyWin7Driver(string dir)
        {
            string win7 = Path.Combine(dir, "win7");
            string[] names = new string[] { "WinDivert.dll", "WinDivert64.sys" };
            foreach (string n in names)
            {
                string src = Path.Combine(win7, n);
                string dst = Path.Combine(dir, n);
                if (File.Exists(src))
                {
                    if (File.Exists(dst)) { try { File.SetAttributes(dst, FileAttributes.Normal); } catch { } }
                    File.Copy(src, dst, true);
                }
            }
        }

        // ---------- Ярлыки и реестр ----------

        static void CreateShortcuts(string dir, bool desktop, bool sdkDesktop, bool startMenu)
        {
            string appExe = Path.Combine(dir, "NekoBход.exe");
            string sdkExe = Path.Combine(dir, "NekoSDK.exe");
            string uninstall = Path.Combine(dir, "uninstall.exe");
            try
            {
                if (desktop || sdkDesktop)
                {
                    string desk = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                    if (!string.IsNullOrEmpty(desk))
                    {
                        if (desktop) CreateShortcut(Path.Combine(desk, "NekoBход.lnk"), appExe, "", dir, appExe, "NekoBход — обход DPI для Windows");
                        if (sdkDesktop) CreateShortcut(Path.Combine(desk, "NekoBход SDK.lnk"), sdkExe, "", dir, sdkExe, "NekoBход SDK — NekoScript и тонкая настройка");
                    }
                }
                if (startMenu)
                {
                    string programs = Environment.GetFolderPath(Environment.SpecialFolder.Programs);
                    if (!string.IsNullOrEmpty(programs))
                    {
                        string folder = Path.Combine(programs, "NekoBход");
                        Directory.CreateDirectory(folder);
                        CreateShortcut(Path.Combine(folder, "NekoBход.lnk"), appExe, "", dir, appExe, "NekoBход — обход DPI для Windows");
                        CreateShortcut(Path.Combine(folder, "NekoBход SDK.lnk"), sdkExe, "", dir, sdkExe, "NekoBход SDK — NekoScript и тонкая настройка");
                        CreateShortcut(Path.Combine(folder, "Удалить NekoBход.lnk"), uninstall, "/uninstall", dir, appExe, "Удалить NekoBход");
                    }
                }
            }
            catch (Exception ex) { Log("CreateShortcuts: " + ex.Message); }
        }

        static void RemoveShortcuts()
        {
            try
            {
                string desk = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                if (!string.IsNullOrEmpty(desk))
                {
                    TryDeleteFile(Path.Combine(desk, "NekoBход.lnk"));
                    TryDeleteFile(Path.Combine(desk, "NekoBход SDK.lnk"));
                }
                string programs = Environment.GetFolderPath(Environment.SpecialFolder.Programs);
                if (!string.IsNullOrEmpty(programs))
                {
                    string folder = Path.Combine(programs, "NekoBход");
                    if (Directory.Exists(folder))
                    {
                        try { Directory.Delete(folder, true); } catch { }
                    }
                    TryDeleteFile(Path.Combine(programs, "NekoBход.lnk"));
                    TryDeleteFile(Path.Combine(programs, "NekoBход SDK.lnk"));
                }
            }
            catch (Exception ex) { Log("RemoveShortcuts: " + ex.Message); }
        }

        static void TryDeleteFile(string path)
        {
            try
            {
                if (File.Exists(path))
                {
                    File.SetAttributes(path, FileAttributes.Normal);
                    File.Delete(path);
                }
            }
            catch { }
        }

        static void CreateShortcut(string lnk, string target, string args, string workDir, string icon, string desc)
        {
            Type t = Type.GetTypeFromProgID("WScript.Shell");
            if (t == null) return;
            object shell = Activator.CreateInstance(t);
            object sc = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, shell, new object[] { lnk });
            Type sct = sc.GetType();
            sct.InvokeMember("TargetPath", BindingFlags.SetProperty, null, sc, new object[] { target });
            sct.InvokeMember("Arguments", BindingFlags.SetProperty, null, sc, new object[] { args ?? "" });
            sct.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, sc, new object[] { workDir });
            sct.InvokeMember("IconLocation", BindingFlags.SetProperty, null, sc, new object[] { icon + ",0" });
            sct.InvokeMember("Description", BindingFlags.SetProperty, null, sc, new object[] { desc });
            sct.InvokeMember("Save", BindingFlags.InvokeMethod, null, sc, null);
        }

        static void WriteUninstallRegistry(string dir, string appExe, string uninstallExe, long totalBytes)
        {
            using (RegistryKey k = Registry.CurrentUser.CreateSubKey(UninstallKey))
            {
                k.SetValue("DisplayName", "NekoBход");
                k.SetValue("DisplayVersion", Version);
                k.SetValue("Publisher", "wyou25f");
                k.SetValue("InstallLocation", dir);
                k.SetValue("DisplayIcon", appExe + ",0");
                k.SetValue("UninstallString", "\"" + uninstallExe + "\" /uninstall");
                k.SetValue("QuietUninstallString", "\"" + uninstallExe + "\" /uninstall /S");
                k.SetValue("InstallDate", DateTime.Now.ToString("yyyyMMdd"));
                k.SetValue("EstimatedSize", (int)Math.Max(1, (totalBytes + 1023) / 1024), RegistryValueKind.DWord);
                k.SetValue("NoModify", 1, RegistryValueKind.DWord);
                k.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                k.SetValue("URLInfoAbout", SiteUrl);
                k.SetValue("HelpLink", "https://github.com/wyou25f/nekoobhod/blob/main/docs/manual.md");
                k.SetValue("Comments", "NekoBход — обход DPI для Windows (zapret2 / WinDivert) и NekoBход SDK (NekoScript)");
            }
        }

        public static string GetInstalledDir()
        {
            try
            {
                using (RegistryKey k = Registry.CurrentUser.OpenSubKey(UninstallKey))
                {
                    if (k != null)
                    {
                        string d = k.GetValue("InstallLocation") as string;
                        if (!string.IsNullOrEmpty(d)) return d;
                    }
                }
            }
            catch { }
            return null;
        }

        public static string DefaultInstallDir()
        {
            string existing = GetInstalledDir();
            if (!string.IsNullOrEmpty(existing)) return existing;
            return Path.Combine(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs"), "NekoBход");
        }

        static string ResolveInstallDir(Options opt)
        {
            if (!string.IsNullOrEmpty(opt.Dir)) return opt.Dir;
            return DefaultInstallDir();
        }

        // ---------- Вспомогательное ----------

        static bool IsSubPath(string file, string dir)
        {
            try
            {
                string f = Path.GetFullPath(file);
                string d = Path.GetFullPath(dir);
                if (!d.EndsWith(Path.DirectorySeparatorChar.ToString())) d += Path.DirectorySeparatorChar;
                return f.StartsWith(d, StringComparison.OrdinalIgnoreCase);
            }
            catch { return false; }
        }

        public static bool IsWindows7()
        {
            try
            {
                Version v = Environment.OSVersion.Version;
                return v.Major == 6 && v.Minor == 1;
            }
            catch { return false; }
        }

        public static bool IsArm64()
        {
            string pa = Environment.GetEnvironmentVariable("PROCESSOR_ARCHITECTURE") ?? "";
            return pa.Equals("ARM64", StringComparison.OrdinalIgnoreCase);
        }

        public static Icon LoadAppIcon(int size)
        {
            try
            {
                using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream(IconResource))
                {
                    if (s != null) return new Icon(s, new Size(size, size));
                }
            }
            catch { }
            try { return Icon.ExtractAssociatedIcon(Assembly.GetExecutingAssembly().Location); }
            catch { return null; }
        }

        public static void Log(string message)
        {
            try
            {
                string path = Path.Combine(Path.GetTempPath(), "NekoBhod-Setup.log");
                File.AppendAllText(path, "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "] " + message + "\r\n", Encoding.UTF8);
            }
            catch { }
        }
    }

    class Options
    {
        public bool Silent;
        public bool Uninstall;
        public bool ForceInstall;
        public bool Help;
        public bool NoShortcuts;
        public bool NoWin7;
        public bool NoLaunch;
        public bool DesktopShortcut = true;
        public bool SdkShortcut = true;
        public bool StartMenuShortcut = true;
        public bool Launch = true;
        public string Dir;

        public static Options Parse(string[] args)
        {
            Options o = new Options();
            foreach (string raw in args)
            {
                if (raw == null) continue;
                string a = raw.Trim();
                if (a.Length == 0) continue;
                string low = a.ToLowerInvariant();
                if (low == "/s" || low == "-s" || low == "/silent" || low == "--silent") o.Silent = true;
                else if (low == "/uninstall" || low == "--uninstall" || low == "-u" || low == "/u") o.Uninstall = true;
                else if (low == "/install" || low == "--install") o.ForceInstall = true;
                else if (low == "/?" || low == "/help" || low == "--help" || low == "-h") o.Help = true;
                else if (low == "/no-shortcuts" || low == "--no-shortcuts") o.NoShortcuts = true;
                else if (low == "/no-win7" || low == "--no-win7") o.NoWin7 = true;
                else if (low == "/no-launch" || low == "--no-launch") o.NoLaunch = true;
                else if (low.StartsWith("/dir=") || low.StartsWith("--dir=") || low.StartsWith("/d="))
                {
                    int eq = a.IndexOf('=');
                    if (eq >= 0 && eq + 1 < a.Length)
                    {
                        string d = a.Substring(eq + 1).Trim().Trim('"');
                        if (d.Length > 0) o.Dir = d;
                    }
                }
            }
            if (o.NoShortcuts)
            {
                o.DesktopShortcut = false;
                o.SdkShortcut = false;
                o.StartMenuShortcut = false;
            }
            return o;
        }
    }

    class RoundButton : Button
    {
        public Color FillColor = Color.FromArgb(106, 88, 214);
        public Color HoverColor = Color.FromArgb(85, 68, 189);
        public Color BorderColor = Color.FromArgb(217, 212, 234);
        public Color TextColor = Color.White;
        public bool Outline = false;

        bool hover, down;

        public RoundButton()
        {
            SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.SupportsTransparentBackColor, true);
            FlatStyle = FlatStyle.Flat;
            FlatAppearance.BorderSize = 0;
            BackColor = Color.White;
            Font = new Font("Segoe UI", 9.5f, FontStyle.Bold);
            Cursor = Cursors.Hand;
        }

        protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
        protected override void OnMouseLeave(EventArgs e) { hover = false; down = false; Invalidate(); base.OnMouseLeave(e); }
        protected override void OnMouseDown(MouseEventArgs e) { down = true; Invalidate(); base.OnMouseDown(e); }
        protected override void OnMouseUp(MouseEventArgs e) { down = false; Invalidate(); base.OnMouseUp(e); }
        protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }

        static GraphicsPath Rounded(Rectangle r, int radius)
        {
            GraphicsPath p = new GraphicsPath();
            int d = radius * 2;
            p.AddArc(r.X, r.Y, d, d, 180, 90);
            p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Parent != null ? Parent.BackColor : Color.White);
            Rectangle r = new Rectangle(1, 1, Width - 3, Height - 3);
            using (GraphicsPath path = Rounded(r, 10))
            {
                Color fill = Outline ? Color.White : FillColor;
                if (!Enabled) fill = Outline ? Color.FromArgb(250, 249, 253) : Color.FromArgb(200, 194, 226);
                else if (down) fill = Outline ? Color.FromArgb(237, 233, 251) : HoverColor;
                else if (hover) fill = Outline ? Color.FromArgb(247, 245, 254) : HoverColor;
                using (SolidBrush b = new SolidBrush(fill)) g.FillPath(b, path);
                if (Outline)
                {
                    using (Pen p = new Pen(BorderColor, 1f)) g.DrawPath(p, path);
                }
            }
            Color tc = Outline ? (Enabled ? Color.FromArgb(32, 28, 51) : Color.FromArgb(165, 161, 180)) : Color.White;
            TextRenderer.DrawText(g, Text, Font, ClientRectangle, tc,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }
    }

    class SetupForm : Form
    {
        readonly Options opt;
        readonly string exePath;
        public int ExitCode = 0;

        TextBox txtDir;
        RoundButton btnBrowse, btnPrimary, btnSecondary;
        CheckBox cbDesktop, cbSdk, cbStart, cbLaunch, cbWin7;
        Label lblNote, lblStatus;
        ProgressBar progress;
        bool installing = false;
        bool installed = false;
        string installedDir = null;

        public SetupForm(Options opt, string exePath)
        {
            this.opt = opt;
            this.exePath = exePath;
            BuildUi();
        }

        void BuildUi()
        {
            Text = "Установка NekoBход " + Program.Version;
            ClientSize = new Size(660, 540);
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = true;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.White;
            Font = new Font("Segoe UI", 9.5f);
            AutoScaleMode = AutoScaleMode.None;
            Icon appIcon = Program.LoadAppIcon(64);
            if (appIcon != null) Icon = appIcon;

            Panel header = new Panel();
            header.Location = new Point(0, 0);
            header.Size = new Size(660, 96);
            header.BackColor = Color.FromArgb(248, 247, 252);
            try
            {
                System.Reflection.PropertyInfo db = typeof(Panel).GetProperty("DoubleBuffered", BindingFlags.Instance | BindingFlags.NonPublic);
                if (db != null) db.SetValue(header, true, null);
            }
            catch { }
            header.Paint += delegate(object s, PaintEventArgs e)
            {
                Graphics g = e.Graphics;
                using (Pen p = new Pen(Color.FromArgb(233, 230, 243))) g.DrawLine(p, 0, header.Height - 1, header.Width, header.Height - 1);
                using (GraphicsPath tile = RoundedRect(new Rectangle(26, 17, 62, 62), 16))
                using (SolidBrush b = new SolidBrush(Color.FromArgb(237, 233, 251)))
                {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.FillPath(b, tile);
                }
                if (appIcon != null)
                {
                    try { g.DrawIcon(appIcon, new Rectangle(36, 27, 42, 42)); } catch { }
                }
            };
            Controls.Add(header);

            Label title = new Label();
            title.Text = "Установка NekoBход";
            title.Font = new Font("Segoe UI", 18f, FontStyle.Bold);
            title.ForeColor = Color.FromArgb(32, 28, 51);
            title.AutoSize = true;
            title.Location = new Point(102, 17);
            header.Controls.Add(title);

            Label sub = new Label();
            sub.Text = "Версия " + Program.Version + " · обход DPI для Windows · NekoScript SDK";
            sub.Font = new Font("Segoe UI", 9.5f);
            sub.ForeColor = Color.FromArgb(111, 107, 132);
            sub.AutoSize = true;
            sub.Location = new Point(104, 55);
            header.Controls.Add(sub);

            Label osTag = new Label();
            osTag.Text = "Windows 7 SP1–11 x64";
            osTag.Font = new Font("Segoe UI", 8.25f);
            osTag.ForeColor = Color.FromArgb(154, 150, 172);
            osTag.TextAlign = ContentAlignment.MiddleRight;
            osTag.Location = new Point(438, 22);
            osTag.Size = new Size(194, 20);
            header.Controls.Add(osTag);

            Label intro = new Label();
            intro.Text = "Внутри уже все компоненты: движок zapret2, WinDivert, списки, NekoBход SDK с NekoScript и документация. Если .NET Framework 4.x не установлен, установщик сам предложит поставить .NET Framework 4.8.";
            intro.ForeColor = Color.FromArgb(71, 67, 93);
            intro.Location = new Point(30, 114);
            intro.Size = new Size(600, 44);
            Controls.Add(intro);

            Label lblDir = new Label();
            lblDir.Text = "Папка установки";
            lblDir.ForeColor = Color.FromArgb(32, 28, 51);
            lblDir.Font = new Font("Segoe UI", 9f, FontStyle.Bold);
            lblDir.AutoSize = true;
            lblDir.Location = new Point(30, 168);
            Controls.Add(lblDir);

            txtDir = new TextBox();
            txtDir.Location = new Point(30, 190);
            txtDir.Size = new Size(456, 28);
            txtDir.Font = new Font("Segoe UI", 9.5f);
            txtDir.BorderStyle = BorderStyle.FixedSingle;
            txtDir.Text = string.IsNullOrEmpty(opt.Dir) ? Program.DefaultInstallDir() : opt.Dir;
            txtDir.AutoSize = false;
            Controls.Add(txtDir);

            btnBrowse = new RoundButton();
            btnBrowse.Outline = true;
            btnBrowse.Text = "Обзор…";
            btnBrowse.Location = new Point(496, 189);
            btnBrowse.Size = new Size(134, 30);
            btnBrowse.Click += delegate
            {
                using (FolderBrowserDialog fbd = new FolderBrowserDialog())
                {
                    fbd.Description = "Выберите папку для установки NekoBход";
                    fbd.ShowNewFolderButton = true;
                    try { if (Directory.Exists(txtDir.Text)) fbd.SelectedPath = txtDir.Text; } catch { }
                    if (fbd.ShowDialog(this) == DialogResult.OK) txtDir.Text = fbd.SelectedPath;
                }
            };
            Controls.Add(btnBrowse);

            Label hint = new Label();
            hint.Text = "Права администратора при установке не нужны — программа запросит их при запуске.";
            hint.ForeColor = Color.FromArgb(118, 114, 136);
            hint.Font = new Font("Segoe UI", 8.25f);
            hint.AutoSize = true;
            hint.Location = new Point(30, 222);
            Controls.Add(hint);

            Label lblShort = new Label();
            lblShort.Text = "Ярлыки и запуск";
            lblShort.ForeColor = Color.FromArgb(32, 28, 51);
            lblShort.Font = new Font("Segoe UI", 9f, FontStyle.Bold);
            lblShort.AutoSize = true;
            lblShort.Location = new Point(30, 254);
            Controls.Add(lblShort);

            cbDesktop = MakeCheck("Ярлык NekoBход на рабочем столе", 30, 280, true);
            cbSdk = MakeCheck("Ярлык NekoBход SDK на рабочем столе", 30, 306, true);
            cbStart = MakeCheck("Ярлык в меню «Пуск» (NekoBход, SDK и удаление)", 30, 332, true);
            cbLaunch = MakeCheck("Запустить NekoBход после установки", 30, 358, !opt.NoLaunch);
            if (opt.NoLaunch) cbLaunch.Enabled = false;

            bool win7 = Program.IsWindows7();
            int noteY = 386;
            if (win7)
            {
                cbWin7 = MakeCheck("Установить драйвер WinDivert для Windows 7 (2.2.0-C)", 30, 384, true);
                noteY = 412;
            }

            lblNote = new Label();
            lblNote.ForeColor = Color.FromArgb(118, 114, 136);
            lblNote.Font = new Font("Segoe UI", 8.25f);
            lblNote.Location = new Point(30, noteY);
            lblNote.Size = new Size(600, 34);
            string note = "";
            if (win7) note = "Windows 7: файлы WinDivert из папки win7\\ будут заменены на версию 2.2.0-C.";
            if (Program.IsArm64())
            {
                if (note.Length > 0) note += "\r\n";
                note += "Windows ARM64: после установки запустите arm64\\install-arm64.bat от имени администратора и перезагрузитесь.";
            }
            lblNote.Text = note;
            Controls.Add(lblNote);

            progress = new ProgressBar();
            progress.Location = new Point(30, 436);
            progress.Size = new Size(600, 10);
            progress.Style = ProgressBarStyle.Continuous;
            progress.Minimum = 0;
            progress.Maximum = 100;
            progress.Visible = false;
            Controls.Add(progress);

            lblStatus = new Label();
            lblStatus.Text = "Готово к установке";
            lblStatus.ForeColor = Color.FromArgb(118, 114, 136);
            lblStatus.Font = new Font("Segoe UI", 8.5f);
            lblStatus.Location = new Point(30, 452);
            lblStatus.Size = new Size(600, 22);
            Controls.Add(lblStatus);

            btnPrimary = new RoundButton();
            btnPrimary.Text = "Установить";
            btnPrimary.Location = new Point(360, 486);
            btnPrimary.Size = new Size(150, 38);
            btnPrimary.Click += delegate
            {
                if (installed) { Close(); return; }
                StartInstall();
            };
            Controls.Add(btnPrimary);

            btnSecondary = new RoundButton();
            btnSecondary.Outline = true;
            btnSecondary.Text = "Отмена";
            btnSecondary.Location = new Point(520, 486);
            btnSecondary.Size = new Size(110, 38);
            btnSecondary.Click += CancelClick;
            Controls.Add(btnSecondary);

            AcceptButton = btnPrimary;
            CancelButton = btnSecondary;
            FormClosing += delegate(object s, FormClosingEventArgs e)
            {
                if (installing) e.Cancel = true;
            };
        }

        CheckBox MakeCheck(string text, int x, int y, bool checkedState)
        {
            CheckBox cb = new CheckBox();
            cb.Text = text;
            cb.AutoSize = true;
            cb.Checked = checkedState;
            cb.Location = new Point(x, y);
            cb.ForeColor = Color.FromArgb(52, 48, 72);
            cb.BackColor = Color.White;
            Controls.Add(cb);
            return cb;
        }

        void SetInputsEnabled(bool enabled)
        {
            txtDir.Enabled = enabled;
            btnBrowse.Enabled = enabled;
            cbDesktop.Enabled = enabled;
            cbSdk.Enabled = enabled;
            cbStart.Enabled = enabled;
            cbLaunch.Enabled = enabled;
            if (cbWin7 != null) cbWin7.Enabled = enabled;
            btnPrimary.Enabled = enabled || installed;
            btnSecondary.Enabled = enabled;
        }

        void StartInstall()
        {
            string dir = txtDir.Text.Trim().Trim('"');
            if (dir.Length == 0)
            {
                MessageBox.Show(this, "Укажите папку установки.", "Установка NekoBход", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            try { dir = Path.GetFullPath(dir); }
            catch (Exception ex)
            {
                MessageBox.Show(this, "Некорректный путь:\n" + ex.Message, "Установка NekoBход", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }

            opt.Dir = dir;
            opt.DesktopShortcut = cbDesktop.Checked;
            opt.SdkShortcut = cbSdk.Checked;
            opt.StartMenuShortcut = cbStart.Checked;
            opt.NoWin7 = cbWin7 != null && !cbWin7.Checked;
            opt.Launch = cbLaunch.Checked && !opt.NoLaunch;

            installing = true;
            SetInputsEnabled(false);
            btnPrimary.Enabled = false;
            progress.Visible = true;
            progress.Value = 0;
            lblStatus.ForeColor = Color.FromArgb(106, 88, 214);
            lblStatus.Text = "Подготовка…";
            Application.DoEvents();

            try
            {
                string finalDir;
                Program.InstallCore(opt, exePath, delegate(int pct, string rel)
                {
                    progress.Value = Math.Max(0, Math.Min(100, pct));
                    lblStatus.Text = "Установка файлов… " + pct + "%";
                    Application.DoEvents();
                }, out finalDir);

                installed = true;
                installedDir = finalDir;
                installing = false;
                progress.Value = 100;
                lblStatus.ForeColor = Color.FromArgb(44, 143, 116);
                lblStatus.Text = "Готово! NekoBход " + Program.Version + " установлен.";
                btnPrimary.Text = "Готово";
                btnPrimary.Enabled = true;
                btnPrimary.Location = new Point(300, 486);
                btnPrimary.Size = new Size(150, 38);
                btnSecondary.Text = "Открыть папку";
                btnSecondary.Enabled = true;
                btnSecondary.Location = new Point(460, 486);
                btnSecondary.Size = new Size(170, 38);
                btnSecondary.Click -= CancelClick;
                btnSecondary.Click += delegate
                {
                    try { Process.Start("explorer.exe", "\"" + installedDir + "\""); } catch { }
                };
                AcceptButton = btnPrimary;
                CancelButton = null;
                Program.Log("GUI install OK: " + finalDir);

                if (opt.Launch)
                {
                    try
                    {
                        string app = Path.Combine(finalDir, "NekoBход.exe");
                        if (File.Exists(app))
                        {
                            ProcessStartInfo psi = new ProcessStartInfo(app);
                            psi.WorkingDirectory = finalDir;
                            psi.UseShellExecute = true;
                            Process.Start(psi);
                        }
                    }
                    catch (Exception ex)
                    {
                        Program.Log("Launch failed: " + ex.Message);
                    }
                }
            }
            catch (Exception ex)
            {
                installing = false;
                progress.Visible = false;
                lblStatus.ForeColor = Color.FromArgb(178, 74, 106);
                lblStatus.Text = "Установка не удалась.";
                SetInputsEnabled(true);
                Program.Log("GUI install failed: " + ex);
                string advice = "";
                if (ex is UnauthorizedAccessException)
                    advice = "\n\nНет прав на запись в выбранную папку. Выберите папку в профиле пользователя или запустите установщик от имени администратора.";
                else if (ex is IOException)
                    advice = "\n\nВозможно, NekoBход уже запущен. Остановите обход и закройте программу, затем повторите установку.";
                MessageBox.Show(this, "Не удалось установить NekoBход:\n" + ex.Message + advice, "Установка NekoBход", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
        }

        static GraphicsPath RoundedRect(Rectangle r, int radius)
        {
            GraphicsPath p = new GraphicsPath();
            int d = radius * 2;
            p.AddArc(r.X, r.Y, d, d, 180, 90);
            p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }

        void CancelClick(object sender, EventArgs e) { Close(); }
    }
}
