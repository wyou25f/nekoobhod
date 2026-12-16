using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

[assembly: AssemblyTitle("NekoBход")]
[assembly: AssemblyDescription("NekoBход — DPI bypass launcher")]
[assembly: AssemblyProduct("NekoBход")]
[assembly: AssemblyCompany("NekoBход")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]

static class Program
{
    [STAThread]
    static void Main()
    {
        string dir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
        string bat = Path.Combine(dir, "nekobhod.bat");

        if (!File.Exists(bat))
        {
            MessageBox.Show(
                "Рядом с NekoBход.exe не найден nekobhod.bat.\n\n" +
                "Распакуйте архив целиком в одну папку и запустите NekoBход.exe заново.",
                "NekoBход",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
            return;
        }

        try
        {
            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = bat;
            psi.WorkingDirectory = dir;
            psi.UseShellExecute = true;
            psi.WindowStyle = ProcessWindowStyle.Normal;
            Process.Start(psi);
        }
        catch (Exception ex)
        {
            MessageBox.Show(
                "Не удалось запустить nekobhod.bat:\n\n" + ex.Message,
                "NekoBход",
                MessageBoxButtons.OK,
                MessageBoxIcon.Error);
        }
    }
}
