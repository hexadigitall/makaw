using System.Diagnostics;
using System.Text.Json;

namespace Makaw.Desktop.Platform;

// Opt-in local startup stage trace for performance diagnosis (MAKAW_STARTUP_TRACE=<file>).
internal static class StartupTrace
{
    private static readonly string? Path = Environment.GetEnvironmentVariable("MAKAW_STARTUP_TRACE");
    private static readonly Stopwatch Clock = Stopwatch.StartNew();
    private static readonly object Gate = new();

    internal static bool Enabled => !string.IsNullOrWhiteSpace(Path);

    internal static void Mark(string stage, long? sinceMs = null)
    {
        if (!Enabled) return;
        try
        {
            var directory = System.IO.Path.GetDirectoryName(Path!);
            if (!string.IsNullOrEmpty(directory)) Directory.CreateDirectory(directory);
            var line = JsonSerializer.Serialize(new
            {
                t = DateTimeOffset.UtcNow.ToString("o"),
                pid = Environment.ProcessId,
                ms = Math.Round(Clock.Elapsed.TotalMilliseconds, 1),
                deltaMs = sinceMs,
                stage,
            });
            lock (Gate) File.AppendAllText(Path!, line + Environment.NewLine);
        }
        catch { }
    }

    internal static long ElapsedMs => (long)Math.Round(Clock.Elapsed.TotalMilliseconds);
}
