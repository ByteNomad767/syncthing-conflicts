// Syncthing Conflicts launcher.
//
// A tiny Windows program that starts scripts\syncthing-conflicts-gui.ps1 with the
// built-in Windows PowerShell, without a console window. All the real work is in
// the PowerShell scripts next to it, which you can read. Any arguments are passed
// on to the script (e.g. -ScanPath, -BackupRoot, -ConfigPath).
//
// Build with build.ps1 (uses the C# compiler that ships with Windows).

using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Windows.Forms;

[assembly: AssemblyTitle("Syncthing Conflicts")]
[assembly: AssemblyProduct("Syncthing Conflicts")]
[assembly: AssemblyDescription("Find Syncthing sync conflicts and choose which copy to keep")]
[assembly: AssemblyCopyright("MIT License")]
[assembly: AssemblyVersion("1.1.0.0")]
[assembly: AssemblyFileVersion("1.1.0.0")]

static class Launcher
{
    const string Title = "Syncthing Conflicts";

    [STAThread]
    static int Main(string[] args)
    {
        string here = AppDomain.CurrentDomain.BaseDirectory;
        string script = Path.Combine(here, "scripts", "syncthing-conflicts-gui.ps1");
        if (!File.Exists(script))
        {
            MessageBox.Show("Can't find the program files:\n\n" + script +
                "\n\nKeep \"Syncthing Conflicts.exe\" in the same folder as the \"scripts\" folder it came with.",
                Title, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }

        string powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
            @"WindowsPowerShell\v1.0\powershell.exe");
        if (!File.Exists(powershell)) powershell = "powershell.exe";

        var cmd = new StringBuilder("-NoProfile -ExecutionPolicy Bypass -STA -File ");
        cmd.Append(Quote(script));
        foreach (string a in args) cmd.Append(' ').Append(Quote(a));

        var psi = new ProcessStartInfo(powershell, cmd.ToString())
        {
            UseShellExecute = false,
            CreateNoWindow = true,          // no console window; the script shows its own window
            WorkingDirectory = here
        };
        try
        {
            Process.Start(psi);
            return 0;
        }
        catch (Exception e)
        {
            MessageBox.Show("Couldn't start Windows PowerShell:\n\n" + e.Message, Title,
                MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    // Quote one argument for the Windows command line.
    static string Quote(string s)
    {
        if (s.Length > 0 && s.IndexOfAny(new[] { ' ', '\t', '"' }) < 0) return s;
        var sb = new StringBuilder("\"");
        int slashes = 0;
        foreach (char c in s)
        {
            if (c == '\\') { slashes++; continue; }
            if (c == '"') sb.Append('\\', slashes * 2 + 1);
            else sb.Append('\\', slashes);
            slashes = 0;
            sb.Append(c);
        }
        sb.Append('\\', slashes * 2).Append('"');
        return sb.ToString();
    }
}
