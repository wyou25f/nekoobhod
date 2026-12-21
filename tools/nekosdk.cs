using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Principal;
using System.Text;

[assembly: AssemblyTitle("NekoBhod SDK")]
[assembly: AssemblyDescription("NekoBhod SDK — консоль тонкой настройки и язык NekoScript")]
[assembly: AssemblyProduct("NekoBhod SDK")]
[assembly: AssemblyCompany("NekoBhod")]
[assembly: AssemblyVersion("3.0.0.0")]
[assembly: AssemblyFileVersion("3.0.0.0")]

static class Program
{
    const string Title = "NekoBhod SDK · NekoScript";

    static bool IsAdmin()
    {
        try
        {
            using (WindowsIdentity id = WindowsIdentity.GetCurrent())
            {
                return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
            }
        }
        catch { return false; }
    }

    static string QuoteArg(string a)
    {
        if (a == null) a = "";
        if (a.Length > 0 && a.IndexOfAny(new char[] { ' ', '\t', '\n', '\v', '"' }) < 0) return a;
        StringBuilder sb = new StringBuilder();
        sb.Append('"');
        int bs = 0;
        for (int i = 0; i < a.Length; i++)
        {
            char c = a[i];
            if (c == '\\') { bs++; continue; }
            if (c == '"')
            {
                sb.Append('\\', bs * 2 + 1);
                sb.Append('"');
                bs = 0;
                continue;
            }
            if (bs > 0) { sb.Append('\\', bs); bs = 0; }
            sb.Append(c);
        }
        if (bs > 0) sb.Append('\\', bs * 2);
        sb.Append('"');
        return sb.ToString();
    }

    static void WaitKey()
    {
        try
        {
            Console.WriteLine();
            Console.Write("  Нажмите Enter, чтобы закрыть окно... ");
            Console.ReadLine();
        }
        catch { }
    }

    static void PrintHelp()
    {
        Console.WriteLine();
        Console.WriteLine("  NekoSDK.exe — запускатор NekoBhod SDK (язык NekoScript)");
        Console.WriteLine();
        Console.WriteLine("  NekoSDK.exe                       интерактивная консоль (нужны права администратора)");
        Console.WriteLine("  NekoSDK.exe \"run{demo.nkb}\"       выполнить скрипт и выйти");
        Console.WriteLine("  NekoSDK.exe \"echo{faceit.com} + echo{ok}\"");
        Console.WriteLine("  NekoSDK.exe --no-elevate          запустить без запроса UAC (часть команд недоступна)");
        Console.WriteLine("  NekoSDK.exe --help                эта справка");
        Console.WriteLine();
        Console.WriteLine("  Внутри консоли: help, help{language}, help{команда}; стрелки — история, Tab — подсказка. Руководство: docs\\sdk.md");
        Console.WriteLine();
    }

    static int Main(string[] args)
    {
        try { Console.Title = Title; } catch { }

        string dir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
        string sdk = Path.Combine(Path.Combine(dir, "tools"), "sdk.ps1");

        bool noElevate = false;
        bool elevatedChild = false;
        bool help = false;
        List<string> rest = new List<string>();
        foreach (string a in args)
        {
            if (a == "--no-elevate") noElevate = true;
            else if (a == "--elevated") elevatedChild = true;
            else if (a == "--help" || a == "-h" || a == "/?") help = true;
            else rest.Add(a);
        }
        string exec = string.Join(" ", rest.ToArray());
        bool interactive = exec.Length == 0;

        if (help) { PrintHelp(); return 0; }

        if (!File.Exists(sdk))
        {
            Console.WriteLine();
            Console.WriteLine("  Не найден tools\\sdk.ps1 рядом с NekoSDK.exe.");
            Console.WriteLine("  Распакуйте архив NekoBhod целиком в одну папку и запустите NekoSDK.exe заново.");
            if (interactive) WaitKey();
            return 2;
        }

        if (!noElevate && !elevatedChild && !IsAdmin())
        {
            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = Assembly.GetExecutingAssembly().Location;
            StringBuilder argLine = new StringBuilder();
            argLine.Append("--elevated ");
            if (exec.Length > 0) argLine.Append(QuoteArg(exec));
            psi.Arguments = argLine.ToString().Trim();
            psi.Verb = "runas";
            psi.UseShellExecute = true;
            psi.WorkingDirectory = dir;
            try
            {
                Process.Start(psi);
                return 0;
            }
            catch (Exception ex)
            {
                Console.WriteLine();
                Console.WriteLine("  Не удалось получить права администратора: " + ex.Message);
                Console.WriteLine("  Запуск без прав: NekoSDK.exe --no-elevate");
                WaitKey();
                return 1;
            }
        }

        try { Console.OutputEncoding = new UTF8Encoding(false); } catch { }
        try { Console.InputEncoding = new UTF8Encoding(false); } catch { }

        string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
        if (!File.Exists(ps)) ps = "powershell.exe";

        StringBuilder psArgs = new StringBuilder();
        psArgs.Append("-NoProfile -ExecutionPolicy Bypass -File ");
        psArgs.Append(QuoteArg(sdk));

        int code = 1;
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = ps;
            psi.Arguments = psArgs.ToString();
            psi.WorkingDirectory = dir;
            psi.UseShellExecute = false;
            // Выражение передаётся через окружение: кавычки "(комментариев)" и
            // любые спецсимволы доходят до sdk.ps1 без искажений.
            if (!interactive) psi.EnvironmentVariables["NEKO_SDK_EXEC"] = exec;
            Process p = Process.Start(psi);
            p.WaitForExit();
            code = p.ExitCode;
        }
        catch (Exception ex)
        {
            Console.WriteLine();
            Console.WriteLine("  Не удалось запустить PowerShell: " + ex.Message);
            code = 1;
        }

        if (interactive || elevatedChild) WaitKey();
        return code;
    }
}
