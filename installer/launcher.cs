// The Windows launcher in one file: it carries Python and our installer inside, unpacks them once and starts them.
// Built by make_download.py with the C# compiler that comes with Windows.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Text;
using System.Windows.Forms;

static class Launcher
{
    [STAThread]
    static int Main(string[] args)
    {
        try { return Run(args); }
        catch (Exception error)
        {
            Console.WriteLine(error.Message);
            if (args.Length == 0) MessageBox.Show(error.Message, "Heroes Renewed", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    static int Run(string[] args)
    {
        string beside = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
        bool driven = args.Length > 0;   // --prepare or --play, from another launcher
        bool within = driven || Environment.GetEnvironmentVariable("RECOMPLAUNCHER") == "1";
        // Under another launcher nothing may be written outside this program's own folder.
        string home = within ? Path.Combine(beside, "runtime")
            : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "HeroesRenewedLauncher");
        Unpack(home);
        var start = new ProcessStartInfo(Path.Combine(home, "python", driven ? "python.exe" : "pythonw.exe"));
        var line = new StringBuilder(driven ? "-u -s " : "-s ");
        line.Append(Quote(Path.Combine(home, "app", "installer", driven ? "headless.py" : "window.py")));
        foreach (string word in args) line.Append(' ').Append(Quote(word));
        start.Arguments = line.ToString();
        start.UseShellExecute = false;
        start.EnvironmentVariables.Remove("PYTHONHOME");
        start.EnvironmentVariables.Remove("PYTHONPATH");
        start.EnvironmentVariables["PYTHONDONTWRITEBYTECODE"] = "1";
        start.EnvironmentVariables["PYTHONIOENCODING"] = "utf8";
        start.EnvironmentVariables["HEROES_FOLDER"] = beside;
        if (!driven) { Process.Start(start); return 0; }
        start.CreateNoWindow = true;
        start.RedirectStandardOutput = true;
        start.RedirectStandardError = true;
        using (var child = new Process { StartInfo = start })
        {
            DataReceivedEventHandler relay = (sender, e) => { if (e.Data != null) lock (start) { Console.WriteLine(e.Data); Console.Out.Flush(); } };
            child.OutputDataReceived += relay;
            child.ErrorDataReceived += relay;
            child.Start();
            child.BeginOutputReadLine();
            child.BeginErrorReadLine();
            child.WaitForExit();
            return child.ExitCode;
        }
    }

    static string Quote(string word) { return "\"" + word.TrimEnd('\\').Replace("\"", "\\\"") + "\""; }

    static void Unpack(string home)
    {
        var assembly = Assembly.GetExecutingAssembly();
        string version;
        using (var reader = new StreamReader(assembly.GetManifestResourceStream("version.txt"))) version = reader.ReadToEnd().Trim();
        string mark = Path.Combine(home, "version.txt");
        if (File.Exists(mark) && File.ReadAllText(mark) == version) return;
        Directory.CreateDirectory(home);
        if (File.Exists(mark)) File.Delete(mark);
        foreach (string old in new[] { "app", "python" })
            if (Directory.Exists(Path.Combine(home, old))) Directory.Delete(Path.Combine(home, old), true);
        string root = Path.GetFullPath(home) + Path.DirectorySeparatorChar;
        using (var archive = new ZipArchive(assembly.GetManifestResourceStream("payload.zip"), ZipArchiveMode.Read))
            foreach (var entry in archive.Entries)
            {
                string target = Path.GetFullPath(Path.Combine(home, entry.FullName));
                if (!target.StartsWith(root, StringComparison.OrdinalIgnoreCase)) throw new IOException("Unsafe name inside the launcher");
                Directory.CreateDirectory(Path.GetDirectoryName(target));
                entry.ExtractToFile(target, true);
            }
        File.WriteAllText(mark, version);
    }
}
