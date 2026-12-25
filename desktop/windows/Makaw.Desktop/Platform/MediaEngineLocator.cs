using System.Diagnostics;

namespace Makaw.Desktop.Platform;

/// <summary>
/// Discovers locally installed yt-dlp and ffmpeg binaries and provisions yt-dlp on demand
/// into per-user AppData\Local\Makaw\Tools without polluting external drives or requiring bundled binaries.
/// </summary>
internal static class MediaEngineLocator
{
    private const string YtDlpReleaseUrl = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe";

    internal static string ManagedToolsDir
    {
        get
        {
            var env = Environment.GetEnvironmentVariable("MAKAW_TOOLS_DIR");
            if (!string.IsNullOrWhiteSpace(env)) return Path.GetFullPath(env.Trim());
            var localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            return Path.Combine(string.IsNullOrEmpty(localApp) ? Path.GetTempPath() : localApp, "Makaw", "Tools");
        }
    }

    internal static string? FindYtDlpPath()
    {
        var envOverride = Environment.GetEnvironmentVariable("MAKAW_YTDLP_PATH");
        if (!string.IsNullOrWhiteSpace(envOverride) && File.Exists(envOverride))
            return Path.GetFullPath(envOverride.Trim());

        var localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string[] directCandidates =
        [
            Path.Combine(ManagedToolsDir, "yt-dlp.exe"),
            @"D:\develop\makaw-tools\yt-dlp.exe",
            Path.Combine(AppContext.BaseDirectory, "Tools", "yt-dlp.exe"),
            string.IsNullOrEmpty(localApp) ? "" : Path.Combine(localApp, "Microsoft", "WinGet", "Links", "yt-dlp.exe"),
        ];
        foreach (var candidate in directCandidates)
        {
            try
            {
                if (!string.IsNullOrWhiteSpace(candidate) && File.Exists(candidate))
                    return Path.GetFullPath(candidate);
            }
            catch { }
        }

        var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? string.Empty;
        foreach (var dir in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            try
            {
                var candidate = Path.Combine(dir, "yt-dlp.exe");
                if (File.Exists(candidate)) return Path.GetFullPath(candidate);
            }
            catch { }
        }

        if (!string.IsNullOrEmpty(localApp))
        {
            try
            {
                var pkgsDir = Path.Combine(localApp, "Microsoft", "WinGet", "Packages");
                if (Directory.Exists(pkgsDir))
                {
                    foreach (var dir in Directory.EnumerateDirectories(pkgsDir, "yt-dlp*"))
                    {
                        var match = Directory.EnumerateFiles(dir, "yt-dlp.exe", SearchOption.AllDirectories).FirstOrDefault();
                        if (!string.IsNullOrEmpty(match)) return match;
                    }
                }
            }
            catch { }
        }

        return null;
    }

    internal static bool IsYtDlpAvailable => FindYtDlpPath() is not null;
    internal static bool IsFfmpegAvailable => MediaSnifferService.FindFfmpegPath() is not null;

    internal static async Task<(bool Ok, string Message)> InstallOrUpdateYtDlpAsync(HttpClient http, CancellationToken ct)
    {
        var existing = FindYtDlpPath();
        if (!string.IsNullOrEmpty(existing))
        {
            try
            {
                var psi = new ProcessStartInfo(existing, "-U")
                {
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                };
                using var proc = Process.Start(psi);
                if (proc is not null)
                {
                    using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
                    linked.CancelAfter(TimeSpan.FromSeconds(45));
                    await proc.WaitForExitAsync(linked.Token);
                    if (proc.ExitCode == 0)
                        return (true, $"Media engine ready & updated ({Path.GetFileName(existing)})");
                }
            }
            catch { }
            return (true, $"Media engine ready ({existing})");
        }

        // 1. Try winget silently first
        try
        {
            var psi = new ProcessStartInfo("winget",
                "install --id yt-dlp.yt-dlp -e --accept-source-agreements --accept-package-agreements --silent")
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            using var proc = Process.Start(psi);
            if (proc is not null)
            {
                using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
                linked.CancelAfter(TimeSpan.FromSeconds(90));
                await proc.WaitForExitAsync(linked.Token);
                var afterWinget = FindYtDlpPath();
                if (!string.IsNullOrEmpty(afterWinget))
                    return (true, $"Installed yt-dlp via winget ({afterWinget})");
            }
        }
        catch { }

        // 2. Fallback: atomic HTTPS download from official GitHub releases into ManagedToolsDir
        try
        {
            var dir = ManagedToolsDir;
            Directory.CreateDirectory(dir);
            var target = Path.Combine(dir, "yt-dlp.exe");
            var tmp = $"{target}.{Guid.NewGuid():N}.tmp";

            using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct);
            linked.CancelAfter(TimeSpan.FromSeconds(90));
            using var resp = await http.GetAsync(YtDlpReleaseUrl, HttpCompletionOption.ResponseHeadersRead, linked.Token);
            resp.EnsureSuccessStatusCode();
            await using (var src = await resp.Content.ReadAsStreamAsync(linked.Token))
            await using (var dst = new FileStream(tmp, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                await src.CopyToAsync(dst, 65536, linked.Token);
                await dst.FlushAsync(linked.Token);
            }
            if (new FileInfo(tmp).Length < 512 * 1024)
            {
                try { File.Delete(tmp); } catch { }
                return (false, "Downloaded yt-dlp binary was unexpectedly small.");
            }
            File.Move(tmp, target, overwrite: true);
            return (true, $"Installed yt-dlp ({target})");
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            return (false, $"Install failed: {ex.Message}");
        }
    }
}
