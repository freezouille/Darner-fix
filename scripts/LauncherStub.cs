// Native WinExe stub for Liquid Glass GTA VI Launcher (zero black CMD flash).
// Compiles cleanly with Windows built-in .NET 4 csc.exe; zero external dependencies.
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;

[assembly: AssemblyTitle("Launcher GTA VI")]
[assembly: AssemblyDescription("Liquid Glass Multi-Engine & Workshop Launcher for GTA VI")]
[assembly: AssemblyProduct("Launcher GTA VI")]
[assembly: AssemblyVersion("2.0.0.0")]
[assembly: AssemblyFileVersion("2.0.0.0")]

static class Program
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int MessageBoxW(IntPtr hWnd, string text, string caption, uint type);

    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            string exeDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
            string scriptPath = Path.Combine(Path.Combine(exeDir, "scripts"), "launcher.ps1");
            if (!File.Exists(scriptPath))
            {
                MessageBoxW(IntPtr.Zero,
                    "Fichier introuvable :\n" + scriptPath + "\n\nVerifiez que vous avez bien extrait tout le dossier du launcher.",
                    "Launcher GTA VI", 0x10u);
                return 1;
            }

            string psExe = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.System),
                @"WindowsPowerShell\v1.0\powershell.exe");
            if (!File.Exists(psExe)) psExe = "powershell.exe";

            var sb = new StringBuilder();
            sb.Append("-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File ");
            sb.Append(Quote(scriptPath));
            bool passThrough = false;
            if (args != null)
            {
                foreach (string a in args)
                {
                    if (string.IsNullOrEmpty(a)) continue;
                    if (a.Equals("-Check", StringComparison.OrdinalIgnoreCase) ||
                        a.Equals("-Snapshot", StringComparison.OrdinalIgnoreCase))
                    {
                        passThrough = true;
                    }
                    sb.Append(' ').Append(Quote(a));
                }
            }

            var psi = new ProcessStartInfo
            {
                FileName = psExe,
                Arguments = sb.ToString(),
                WorkingDirectory = exeDir,
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            };
            psi.EnvironmentVariables["LAUNCHER_HIDE_CONSOLE"] = "1";

            Process proc = Process.Start(psi);
            if (proc == null) return 1;
            if (passThrough)
            {
                proc.WaitForExit();
                return proc.ExitCode;
            }
            return 0;
        }
        catch (Exception ex)
        {
            MessageBoxW(IntPtr.Zero, "Erreur de lancement :\n" + ex.Message, "Launcher GTA VI", 0x10u);
            return 1;
        }
    }

    private static string Quote(string s)
    {
        if (s.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return s;
        return "\"" + s.Replace("\"", "\\\"") + "\"";
    }
}
