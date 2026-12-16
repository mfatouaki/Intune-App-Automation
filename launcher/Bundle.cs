using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Intune App Automation")]
[assembly: AssemblyProduct("Intune App Automation")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]
[assembly: AssemblyInformationalVersion("1.0.0-beta.1")]

internal static class Bundle
{
    [STAThread]
    private static int Main(string[] args)
    {
        bool diagnostic = args.Length >= 1 && (args[0] == "--verify" || args[0] == "--smoke" || args[0] == "--extract-only");
        string root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "IntuneAppAutomation", "app");
        Application.EnableVisualStyles();
        try
        {
            if (args.Length > 2 || (args.Length > 0 && !diagnostic)) throw new ArgumentException("Diagnostics: --verify, --smoke or --extract-only, optionally followed by an absolute diagnostic directory.");
            if (diagnostic && args.Length == 2)
            {
                if (!Path.IsPathRooted(args[1])) throw new ArgumentException("Diagnostic directory must be absolute.");
                root = Path.GetFullPath(args[1]);
            }
            string identity;
            using (SHA256 sha = SHA256.Create()) identity = BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(root.ToLowerInvariant()))).Replace("-", "");
            bool owns;
            using (Mutex mutex = new Mutex(true, "Local\\IAA-Bundle-" + identity, out owns))
            {
                if (!owns) throw new InvalidOperationException("Intune App Automation is already running. Close it before opening another bundle.");
                try
                {
                    Extract(root);
                    if (diagnostic && args[0] == "--extract-only") return 0;
                    ProcessStartInfo info = new ProcessStartInfo(Path.Combine(root, "IntuneAppAutomation.exe"));
                    info.WorkingDirectory = root;
                    info.UseShellExecute = false;
                    info.Arguments = diagnostic ? args[0] : "";
                    using (Process child = Process.Start(info)) { child.WaitForExit(); return child.ExitCode; }
                }
                finally { mutex.ReleaseMutex(); }
            }
        }
        catch (Exception ex)
        {
            if (diagnostic)
            {
                try { Directory.CreateDirectory(root); File.WriteAllText(Path.Combine(root, "bundle-error.log"), ex.ToString()); } catch { }
            }
            else MessageBox.Show(ex.Message, "Intune App Automation", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static void Extract(string root)
    {
        Directory.CreateDirectory(root);
        string prefix = Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        string hash;
        using (Stream payload = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
        {
            if (payload == null) throw new InvalidDataException("Embedded application payload is missing.");
            using (SHA256 sha = SHA256.Create()) hash = BitConverter.ToString(sha.ComputeHash(payload)).Replace("-", "");
            payload.Position = 0;
            string marker = Path.Combine(root, ".bundle-version");
            bool current = File.Exists(marker) && File.ReadAllText(marker) == hash;
            using (ZipArchive archive = new ZipArchive(payload, ZipArchiveMode.Read))
            {
                foreach (ZipArchiveEntry entry in archive.Entries)
                {
                    const string bundlePrefix = "Intune-App-Automation/";
                    if (!entry.FullName.StartsWith(bundlePrefix, StringComparison.Ordinal)) throw new InvalidDataException("Unexpected archive root.");
                    string relative = entry.FullName.Substring(bundlePrefix.Length).Replace('/', Path.DirectorySeparatorChar);
                    if (relative.Length == 0) continue;
                    string destination = Path.GetFullPath(Path.Combine(root, relative));
                    if (!destination.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) throw new InvalidDataException("Unsafe archive path.");
                    CheckDirectories(root, Path.GetDirectoryName(destination));
                    if (entry.Name.Length == 0) { Directory.CreateDirectory(destination); continue; }
                    if (File.Exists(destination) && (File.GetAttributes(destination) & FileAttributes.ReparsePoint) != 0) throw new IOException("Linked files are not supported in the application directory.");
                    // Configuration belongs to the user. State is never included in the bundle.
                    if (relative.Equals("apps.json", StringComparison.OrdinalIgnoreCase) && File.Exists(destination)) continue;
                    if (current && File.Exists(destination) && new FileInfo(destination).Length == entry.Length) continue;
                    Directory.CreateDirectory(Path.GetDirectoryName(destination));
                    string temporary = destination + "." + Guid.NewGuid().ToString("N") + ".tmp";
                    try
                    {
                        using (Stream input = entry.Open())
                        using (FileStream output = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write)) input.CopyTo(output);
                        if (File.Exists(destination)) File.Replace(temporary, destination, null);
                        else File.Move(temporary, destination);
                    }
                    finally { if (File.Exists(temporary)) File.Delete(temporary); }
                }
            }
            File.WriteAllText(marker, hash);
        }
    }

    private static void CheckDirectories(string root, string directory)
    {
        string current = directory;
        while (current != null)
        {
            if (Directory.Exists(current) && (File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Linked directories are not supported for application extraction.");
            current = Path.GetDirectoryName(current);
        }
    }
}
