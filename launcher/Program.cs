using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Intune App Automation")]
[assembly: AssemblyDescription("Portable Windows launcher for Intune App Automation")]
[assembly: AssemblyProduct("Intune App Automation")]
[assembly: AssemblyVersion("1.7.0.0")]
[assembly: AssemblyFileVersion("1.7.0.0")]

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        Application.EnableVisualStyles();
        string root = AppDomain.CurrentDomain.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar);
        bool diagnostic = args.Length == 1 && (args[0] == "--verify" || args[0] == "--smoke");
        try
        {
            if (args.Length > 1 || (args.Length == 1 && !diagnostic))
                throw new ArgumentException("Open IntuneAppAutomation.exe without arguments. Diagnostics: --verify or --smoke.");
            string script = Path.Combine(root, args.Length == 1 && args[0] == "--verify" ? "Verify-Portable.ps1" : "Start-IntuneAutomation.ps1");
            if (!File.Exists(script))
                throw new FileNotFoundException("Extract the complete ZIP to a short folder, such as C:\\IntuneUpdates. Keep the EXE with its application files.");
            string mutexName;
            using (SHA256 sha = SHA256.Create())
                mutexName = "Local\\IntuneAppAutomation-" + BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(root.ToLowerInvariant()))).Replace("-", "");
            bool owns;
            using (Mutex mutex = new Mutex(true, mutexName, out owns))
            {
                if (!owns) throw new InvalidOperationException("This portable application is already open from this folder.");
                try
                {
                    string shell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
                    ProcessStartInfo info = new ProcessStartInfo(shell);
                    info.WorkingDirectory = root;
                    info.UseShellExecute = false;
                    info.CreateNoWindow = true;
                    info.RedirectStandardOutput = true;
                    info.RedirectStandardError = true;
                    info.Arguments = "-NoProfile -STA -File " + Quote(script);
                    if (args.Length == 1 && args[0] == "--smoke")
                        info.Arguments += " -SmokeTest -StateDirectory " + Quote(Path.Combine(root, @"diagnostics\smoke-state"));
                    using (Process process = Process.Start(info))
                    {
                        // Both streams are drained concurrently to avoid pipe deadlocks.
                        var output = process.StandardOutput.ReadToEndAsync();
                        var error = process.StandardError.ReadToEndAsync();
                        process.WaitForExit();
                        string details = error.Result;
                        if (diagnostic) SaveDiagnostic(root, output.Result + Environment.NewLine + details);
                        if (process.ExitCode != 0 && !diagnostic)
                            MessageBox.Show(details.Length == 0 ? "Startup failed. Check the complete extraction and your organization's PowerShell policy." : details.Substring(0, Math.Min(details.Length, 1200)), "Intune App Automation", MessageBoxButtons.OK, MessageBoxIcon.Error);
                        return process.ExitCode;
                    }
                }
                finally { mutex.ReleaseMutex(); }
            }
        }
        catch (Exception ex)
        {
            if (diagnostic) SaveDiagnostic(root, ex.Message);
            else MessageBox.Show(ex.Message, "Intune App Automation", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static string Quote(string value)
    {
        if (value.IndexOf('"') >= 0 || value.IndexOf('\r') >= 0 || value.IndexOf('\n') >= 0)
            throw new ArgumentException("Invalid application directory.");
        return "\"" + value + "\"";
    }

    private static void SaveDiagnostic(string root, string text)
    {
        try { string dir = Path.Combine(root, "diagnostics"); Directory.CreateDirectory(dir); File.WriteAllText(Path.Combine(dir, "launcher.log"), text, Encoding.UTF8); }
        catch { }
    }
}
