// Starts eject.ps1 (in this exe's folder) without any console window. Arguments are passed on.
using System; using System.Diagnostics; using System.IO;
static class L {
  static int Main(string[] a) {
    string dir = AppDomain.CurrentDomain.BaseDirectory;
    var s = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe"),
      "-NoProfile -STA -ExecutionPolicy Bypass -File \"" + Path.Combine(dir, "eject.ps1") + "\" " + string.Join(" ", a));
    s.UseShellExecute = false; s.CreateNoWindow = true; s.WorkingDirectory = @"C:\";
    using (var p = Process.Start(s)) { p.WaitForExit(); return p.ExitCode; }
  }
}
