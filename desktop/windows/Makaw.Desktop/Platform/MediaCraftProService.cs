using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Text.Json;
using Makaw.Desktop.Domain;

namespace Makaw.Desktop.Platform;

// ---------- 1. Echo Play Stats & Extended Smart Mixes ----------

internal sealed class MusicPlayStatsEntry
{
    public int PlayCount { get; set; }
    public string LastPlayedUtc { get; set; } = "";
}

internal static class MusicPlayStatsStore
{
    private static readonly UTF8Encoding Utf8NoBom = new(encoderShouldEmitUTF8Identifier: false);
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true, PropertyNameCaseInsensitive = true };

    internal static string StorePath(string profileDir) => Path.Combine(profileDir, "music-play-stats.json");

    internal static Dictionary<string, MusicPlayStatsEntry> Load(string profileDir)
    {
        if (string.IsNullOrWhiteSpace(profileDir)) return new(StringComparer.OrdinalIgnoreCase);
        var path = StorePath(profileDir);
        if (!File.Exists(path)) return new(StringComparer.OrdinalIgnoreCase);
        try
        {
            var parsed = JsonSerializer.Deserialize<Dictionary<string, MusicPlayStatsEntry>>(File.ReadAllText(path, Encoding.UTF8), JsonOptions);
            return parsed is null
                ? new(StringComparer.OrdinalIgnoreCase)
                : new Dictionary<string, MusicPlayStatsEntry>(parsed, StringComparer.OrdinalIgnoreCase);
        }
        catch
        {
            return new(StringComparer.OrdinalIgnoreCase);
        }
    }

    internal static void RecordPlay(string profileDir, Dictionary<string, MusicPlayStatsEntry> stats, string trackPath)
    {
        if (string.IsNullOrWhiteSpace(trackPath)) return;
        if (!stats.TryGetValue(trackPath, out var entry))
        {
            entry = new MusicPlayStatsEntry();
            stats[trackPath] = entry;
        }
        entry.PlayCount++;
        entry.LastPlayedUtc = DateTime.UtcNow.ToString("o", CultureInfo.InvariantCulture);

        if (string.IsNullOrWhiteSpace(profileDir)) return;
        var path = StorePath(profileDir);
        if (FileExclusionFilter.ShouldExclude(path)) return;
        try
        {
            Directory.CreateDirectory(profileDir);
            var tmp = path + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(stats, JsonOptions), Utf8NoBom);
            File.Move(tmp, path, overwrite: true);
        }
        catch { }
    }

    internal static IReadOnlyList<SmartMixDefinition> BuildExtendedSmartMixes(
        IReadOnlyList<MusicTrack> tracks,
        IReadOnlyDictionary<string, MusicPlayStatsEntry> stats)
    {
        var mixes = new List<SmartMixDefinition>(MediaIntelligence.BuildSmartMixes(tracks));
        if (tracks.Count == 0) return mixes;

        var mostPlayed = tracks
            .Select(t => (Track: t, Count: stats.TryGetValue(t.Path, out var e) ? e.PlayCount : 0))
            .Where(x => x.Count > 0)
            .OrderByDescending(x => x.Count)
            .ThenBy(x => x.Track.Title, NaturalSortComparer.Instance)
            .Take(25)
            .Select(x => x.Track.Path)
            .ToArray();
        if (mostPlayed.Length > 0)
            mixes.Insert(0, new SmartMixDefinition("smart:most-played", $"Smart: Most Played ({mostPlayed.Length})", mostPlayed));

        var neverPlayed = tracks
            .Where(t => !stats.TryGetValue(t.Path, out var e) || e.PlayCount == 0)
            .Select(t => t.Path)
            .ToArray();
        if (neverPlayed.Length > 0 && neverPlayed.Length < tracks.Count)
            mixes.Add(new SmartMixDefinition("smart:never-played", $"Smart: Never Played ({neverPlayed.Length})", neverPlayed));

        var cutoff = DateTime.UtcNow.AddDays(-14);
        var forgotten = tracks
            .Where(t =>
                stats.TryGetValue(t.Path, out var e) &&
                e.PlayCount >= 2 &&
                DateTime.TryParse(e.LastPlayedUtc, CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var last) &&
                last < cutoff)
            .Select(t => t.Path)
            .ToArray();
        if (forgotten.Length > 0)
            mixes.Add(new SmartMixDefinition("smart:forgotten", $"Smart: Forgotten Favorites ({forgotten.Length})", forgotten));

        return mixes;
    }
}

// ---------- 2. Echo Up-Next Queue Manager ----------

internal sealed class EchoQueueManager
{
    private readonly List<MusicTrack> _items = [];

    internal IReadOnlyList<MusicTrack> Items => _items;
    internal int Count => _items.Count;

    internal void PlayNext(MusicTrack track)
    {
        _items.RemoveAll(t => string.Equals(t.Path, track.Path, StringComparison.OrdinalIgnoreCase));
        _items.Insert(0, track);
    }

    internal void Enqueue(MusicTrack track)
    {
        _items.RemoveAll(t => string.Equals(t.Path, track.Path, StringComparison.OrdinalIgnoreCase));
        _items.Add(track);
    }

    internal void EnqueueRange(IEnumerable<MusicTrack> tracks)
    {
        foreach (var t in tracks) Enqueue(t);
    }

    internal bool RemoveAt(int index)
    {
        if (index < 0 || index >= _items.Count) return false;
        _items.RemoveAt(index);
        return true;
    }

    internal bool Move(int fromIndex, int toIndex)
    {
        if (fromIndex < 0 || fromIndex >= _items.Count || toIndex < 0 || toIndex >= _items.Count || fromIndex == toIndex)
            return false;
        var item = _items[fromIndex];
        _items.RemoveAt(fromIndex);
        _items.Insert(toIndex, item);
        return true;
    }

    internal bool TryDequeueNext(out MusicTrack? track)
    {
        if (_items.Count == 0)
        {
            track = null;
            return false;
        }
        track = _items[0];
        _items.RemoveAt(0);
        return true;
    }

    internal void Clear() => _items.Clear();
}

// ---------- 3. Cancellable 10-Second Fade-Out Sleep Timer ----------

internal enum SleepTimerMode
{
    Off,
    Minutes,
    EndOfTrack,
}

internal sealed class SleepTimerController
{
    internal const double FadeDurationSec = 10.0;

    internal SleepTimerMode Mode { get; private set; } = SleepTimerMode.Off;
    internal DateTime? EndUtc { get; private set; }
    internal double OriginalVolume { get; private set; } = 0.35;
    internal bool IsActive => Mode != SleepTimerMode.Off;

    internal void StartMinutes(TimeSpan duration, double currentVolume, DateTime? nowUtc = null)
    {
        if (duration <= TimeSpan.Zero)
        {
            Cancel();
            return;
        }
        OriginalVolume = Math.Clamp(currentVolume, 0.05, 1.0);
        Mode = SleepTimerMode.Minutes;
        EndUtc = (nowUtc ?? DateTime.UtcNow).Add(duration);
    }

    internal void StartEndOfTrack(double currentVolume)
    {
        OriginalVolume = Math.Clamp(currentVolume, 0.05, 1.0);
        Mode = SleepTimerMode.EndOfTrack;
        EndUtc = null;
    }

    internal double Cancel()
    {
        var restore = OriginalVolume;
        Mode = SleepTimerMode.Off;
        EndUtc = null;
        return restore;
    }

    internal TimeSpan Remaining(DateTime? nowUtc = null)
    {
        if (Mode != SleepTimerMode.Minutes || EndUtc is not { } end) return TimeSpan.Zero;
        var rem = end - (nowUtc ?? DateTime.UtcNow);
        return rem > TimeSpan.Zero ? rem : TimeSpan.Zero;
    }

    internal (bool ShouldPause, double EffectiveVolume, string BadgeText) Tick(DateTime? nowUtc = null)
    {
        if (Mode == SleepTimerMode.Off)
            return (false, OriginalVolume, "");

        if (Mode == SleepTimerMode.EndOfTrack)
            return (false, OriginalVolume, "End of track");

        var now = nowUtc ?? DateTime.UtcNow;
        var rem = Remaining(now);
        if (rem <= TimeSpan.Zero)
        {
            Mode = SleepTimerMode.Off;
            EndUtc = null;
            return (true, OriginalVolume, "");
        }

        var remSec = rem.TotalSeconds;
        var factor = remSec < FadeDurationSec ? Math.Clamp(remSec / FadeDurationSec, 0.05, 1.0) : 1.0;
        var badge = rem.TotalMinutes >= 60
            ? $"{(int)rem.TotalHours}:{rem.Minutes:D2}:{rem.Seconds:D2}"
            : $"{(int)rem.TotalMinutes}:{rem.Seconds:D2}";
        return (false, Math.Clamp(OriginalVolume * factor, 0.0, 1.0), badge);
    }
}

// ---------- 4. Cinema Series Intro Skip Markers & Gap Detection ----------

internal sealed record SeriesGapSummary(string SeriesName, IReadOnlyList<string> MissingEpisodes);

internal static class VideoIntroMarkerStore
{
    private static readonly UTF8Encoding Utf8NoBom = new(encoderShouldEmitUTF8Identifier: false);
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true, PropertyNameCaseInsensitive = true };

    internal static string StorePath(string profileDir) => Path.Combine(profileDir, "video-intro-markers.json");

    internal static Dictionary<string, double> Load(string profileDir)
    {
        if (string.IsNullOrWhiteSpace(profileDir)) return new(StringComparer.OrdinalIgnoreCase);
        var path = StorePath(profileDir);
        if (!File.Exists(path)) return new(StringComparer.OrdinalIgnoreCase);
        try
        {
            var parsed = JsonSerializer.Deserialize<Dictionary<string, double>>(File.ReadAllText(path, Encoding.UTF8), JsonOptions);
            return parsed is null
                ? new(StringComparer.OrdinalIgnoreCase)
                : new Dictionary<string, double>(parsed, StringComparer.OrdinalIgnoreCase);
        }
        catch
        {
            return new(StringComparer.OrdinalIgnoreCase);
        }
    }

    internal static void SetIntroEnd(string profileDir, Dictionary<string, double> markers, string seriesName, double introEndSec)
    {
        if (string.IsNullOrWhiteSpace(seriesName)) return;
        var key = seriesName.Trim();
        if (introEndSec <= 2.0) markers.Remove(key);
        else markers[key] = Math.Round(Math.Clamp(introEndSec, 3.0, 600.0), 1);

        if (string.IsNullOrWhiteSpace(profileDir)) return;
        var path = StorePath(profileDir);
        if (FileExclusionFilter.ShouldExclude(path)) return;
        try
        {
            Directory.CreateDirectory(profileDir);
            var tmp = path + ".tmp";
            File.WriteAllText(tmp, JsonSerializer.Serialize(markers, JsonOptions), Utf8NoBom);
            File.Move(tmp, path, overwrite: true);
        }
        catch { }
    }

    internal static IReadOnlyList<SeriesGapSummary> DetectMissingEpisodes(
        IReadOnlyList<(string Path, string FileName)> videos,
        IReadOnlyDictionary<string, string>? overrides = null)
    {
        var bySeriesSeason = new Dictionary<(string Series, int Season), SortedSet<int>>();
        var canonicalName = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

        foreach (var (path, fileName) in videos)
        {
            string? ov = null;
            overrides?.TryGetValue(path, out ov);
            var meta = VideoTitleParser.Parse(fileName, ov);
            if (!meta.IsSeries || string.IsNullOrWhiteSpace(meta.SeriesName) || meta.Episode is not { } ep || ep < 1 || ep > 300)
                continue;

            var season = meta.Season ?? 1;
            var sKey = meta.SeriesName.ToLowerInvariant();
            canonicalName.TryAdd(sKey, meta.SeriesName);

            if (!bySeriesSeason.TryGetValue((sKey, season), out var set))
            {
                set = [];
                bySeriesSeason[(sKey, season)] = set;
            }
            set.Add(ep);
        }

        var missingBySeries = new Dictionary<string, List<string>>(StringComparer.OrdinalIgnoreCase);
        foreach (var ((sKey, season), eps) in bySeriesSeason)
        {
            if (eps.Count == 0) continue;
            var maxEp = eps.Max;
            if (maxEp - 1 > eps.Count + 40) continue; // ignore noisy year/date parses

            var display = canonicalName[sKey];
            for (var e = 1; e <= maxEp; e++)
            {
                if (!eps.Contains(e))
                {
                    if (!missingBySeries.TryGetValue(display, out var list))
                    {
                        list = [];
                        missingBySeries[display] = list;
                    }
                    list.Add($"S{season:D2}E{e:D2}");
                }
            }
        }

        return missingBySeries
            .OrderBy(p => p.Key, NaturalSortComparer.Instance)
            .Select(p => new SeriesGapSummary(p.Key, p.Value))
            .ToArray();
    }
}

// ---------- 5. Lossless Video -> .m4a Audio Extraction & A-B Clip Trimming ----------

internal static class MediaAudioExtractService
{
    internal static string? FindFfmpegExecutable()
    {
        var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (var dir in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            try
            {
                var candidate = Path.Combine(dir, "ffmpeg.exe");
                if (File.Exists(candidate)) return candidate;
            }
            catch { }
        }
        return null;
    }

    internal static string BuildDefaultM4aOutputPath(string videoPath, bool isClip)
    {
        var full = Path.GetFullPath(videoPath);
        var dir = Path.GetDirectoryName(full) ?? "";
        var stem = Path.GetFileNameWithoutExtension(full);
        var suffix = isClip ? "-clip" : "-audio";
        var candidate = Path.Combine(dir, $"{stem}{suffix}.m4a");
        var n = 2;
        while (File.Exists(candidate))
            candidate = Path.Combine(dir, $"{stem}{suffix}-{n++}.m4a");
        return candidate;
    }

    internal static IReadOnlyList<string> BuildExtractM4aArguments(
        string sourceVideoPath,
        string outputM4aPath,
        double? clipStartSec = null,
        double? clipEndSec = null)
    {
        if (string.IsNullOrWhiteSpace(sourceVideoPath) || string.IsNullOrWhiteSpace(outputM4aPath))
            throw new ReaderException("Source video and output .m4a paths are required.");

        var src = Path.GetFullPath(sourceVideoPath);
        var dst = Path.GetFullPath(outputM4aPath);
        if (FileExclusionFilter.ShouldExclude(src) || FileExclusionFilter.ShouldExclude(dst))
            throw new ReaderException("Path excluded by Makaw privacy rules.");
        if (string.Equals(src, dst, StringComparison.OrdinalIgnoreCase))
            throw new ReaderException("Output path must differ from source video.");

        var args = new List<string> { "-y" };
        if (clipStartSec is { } a && a >= 0 && clipEndSec is { } b && b > a)
        {
            args.Add("-ss");
            args.Add(a.ToString("0.###", CultureInfo.InvariantCulture));
            args.Add("-to");
            args.Add(b.ToString("0.###", CultureInfo.InvariantCulture));
        }

        args.Add("-i");
        args.Add(src);
        args.Add("-vn");
        args.Add("-c:a");
        args.Add("copy");
        args.Add(dst);
        return args;
    }

    internal static async Task<(bool Ok, string Message)> ExtractAudioAsync(
        string sourceVideoPath,
        string outputM4aPath,
        double? clipStartSec,
        double? clipEndSec,
        CancellationToken ct)
    {
        var ffmpeg = FindFfmpegExecutable();
        if (string.IsNullOrEmpty(ffmpeg))
            return (false, "ffmpeg.exe not found on PATH. Install FFmpeg to extract lossless .m4a audio.");

        IReadOnlyList<string> args;
        try
        {
            args = BuildExtractM4aArguments(sourceVideoPath, outputM4aPath, clipStartSec, clipEndSec);
        }
        catch (ReaderException ex)
        {
            return (false, ex.Message);
        }

        var psi = new ProcessStartInfo(ffmpeg)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardError = true,
            RedirectStandardOutput = true,
        };
        foreach (var a in args) psi.ArgumentList.Add(a);

        try
        {
            using var proc = Process.Start(psi);
            if (proc is null) return (false, "Failed to start ffmpeg.exe.");
            using var reg = ct.Register(() => { try { if (!proc.HasExited) proc.Kill(true); } catch { } });
            await proc.WaitForExitAsync(ct);
            if (proc.ExitCode == 0 && File.Exists(outputM4aPath))
                return (true, $"Saved {Path.GetFileName(outputM4aPath)} (lossless audio copy).");

            // Fallback: re-encode AAC into .m4a if source codec (e.g. Vorbis/AC3) cannot stream-copy into MP4
            var fallbackPsi = new ProcessStartInfo(ffmpeg)
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardError = true,
                RedirectStandardOutput = true,
            };
            foreach (var a in args)
            {
                fallbackPsi.ArgumentList.Add(a == "copy" ? "aac" : a);
            }
            using var p2 = Process.Start(fallbackPsi);
            if (p2 is null) return (false, "Audio extraction failed.");
            await p2.WaitForExitAsync(ct);
            return p2.ExitCode == 0 && File.Exists(outputM4aPath)
                ? (true, $"Saved {Path.GetFileName(outputM4aPath)} (AAC .m4a).")
                : (false, "FFmpeg could not extract audio from this container.");
        }
        catch (OperationCanceledException)
        {
            return (false, "Audio extraction cancelled.");
        }
        catch (Exception ex)
        {
            return (false, $"Extraction error: {ex.Message}");
        }
    }
}

// ---------- 6. Iris EXIF & 32-Bin Luminance Histogram ----------

internal static class PhotoExifAndHistogramService
{
    internal static double[] ComputeLumaHistogram(PhotoPixelBuffer? pixels, int bins = 32)
    {
        if (bins < 4) bins = 4;
        var counts = new long[bins];
        if (pixels is null || pixels.Width <= 0 || pixels.Height <= 0 || pixels.Bgra32.Length < pixels.Width * pixels.Height * 4)
            return new double[bins];

        var total = pixels.Width * pixels.Height;
        var step = Math.Max(1, total / 16000);
        var buf = pixels.Bgra32;
        long maxCount = 1;

        for (var p = 0; p < total; p += step)
        {
            var i = p * 4;
            var luma = (0.114 * buf[i] + 0.587 * buf[i + 1] + 0.299 * buf[i + 2]) / 255.0;
            var bin = Math.Clamp((int)(luma * bins), 0, bins - 1);
            var c = ++counts[bin];
            if (c > maxCount) maxCount = c;
        }

        var normalized = new double[bins];
        for (var i = 0; i < bins; i++)
            normalized[i] = Math.Round(counts[i] / (double)maxCount, 4);
        return normalized;
    }

    internal static IReadOnlyList<(string Key, string Value)> BuildPhotoSummary(
        string path,
        string dimensions,
        string format,
        long fileSizeBytes,
        DateTime modifiedLocal)
    {
        var list = new List<(string, string)>
        {
            ("Format", format),
            ("Dimensions", string.IsNullOrWhiteSpace(dimensions) ? "Original" : dimensions),
            ("File Size", FormatSize(fileSizeBytes)),
            ("Modified", modifiedLocal == default ? "—" : modifiedLocal.ToString("yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture)),
            ("Folder", Path.GetDirectoryName(path) ?? ""),
        };
        return list;
    }

    private static string FormatSize(long bytes) => bytes switch
    {
        >= 1024L * 1024 => $"{bytes / (1024d * 1024):0.##} MB",
        >= 1024L => $"{bytes / 1024d:0.#} KB",
        _ => $"{bytes} B",
    };
}

// ---------- 7. Lyrics / Subtitles Sidecar Hub & Unified History Search ----------

internal sealed record MediaSidecarItem(string Kind, string MediaTitle, string SidecarFileName, string SidecarPath, int CueCount);

internal sealed record UnifiedHistoryRow(string SystemName, string Title, string Subtitle, string WhenLabel, string TargetPathOrUrl);

internal static class MediaSidecarHubService
{
    internal static IReadOnlyList<MediaSidecarItem> ScanSidecars(
        IReadOnlyList<string> mediaRoots,
        int maxResults = 300)
    {
        var results = new List<MediaSidecarItem>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        foreach (var root in mediaRoots.Where(r => !string.IsNullOrWhiteSpace(r) && Directory.Exists(r)))
        {
            if (FileExclusionFilter.ShouldExclude(root)) continue;
            IEnumerable<string> files;
            try
            {
                files = Directory.EnumerateFiles(root, "*.*", SearchOption.AllDirectories);
            }
            catch
            {
                continue;
            }

            foreach (var file in files)
            {
                if (results.Count >= maxResults) break;
                if (FileExclusionFilter.ShouldExclude(file)) continue;
                var ext = Path.GetExtension(file).ToLowerInvariant();
                if (ext is not (".lrc" or ".srt" or ".vtt")) continue;
                if (!seen.Add(file)) continue;

                var stem = Path.GetFileNameWithoutExtension(file);
                var kind = ext == ".lrc" ? "Lyrics (.lrc)" : $"Subtitles ({ext})";
                var cues = 0;
                try
                {
                    if (ext == ".lrc")
                        cues = MediaSidecarParser.ParseLrc(file).Lines.Count;
                    else
                        cues = MediaSidecarParser.ParseSubtitles(file).Count;
                }
                catch { }

                results.Add(new MediaSidecarItem(kind, stem, Path.GetFileName(file), file, cues));
            }
        }

        return results.OrderBy(r => r.Kind).ThenBy(r => r.MediaTitle, NaturalSortComparer.Instance).ToArray();
    }

    internal static IReadOnlyList<UnifiedHistoryRow> SearchUnifiedHistory(
        string query,
        IReadOnlyList<VideoWatchHistoryEntry> videoHistory,
        IReadOnlyDictionary<string, MusicPlayStatsEntry> musicStats,
        IReadOnlyList<(string SystemName, string Title, string Subtitle, string TargetPathOrUrl)> extraEntries)
    {
        var q = query.Trim();
        var rows = new List<UnifiedHistoryRow>();

        foreach (var v in videoHistory)
        {
            var subtitle = v.DurationSec > 0
                ? $"{MusicTrack.FormatTime(TimeSpan.FromSeconds(v.PositionSec))} / {MusicTrack.FormatTime(TimeSpan.FromSeconds(v.DurationSec))}"
                : "Watched";
            rows.Add(new UnifiedHistoryRow("Cinema", v.Title, subtitle, v.WatchedUtc, v.Path));
        }

        foreach (var (path, st) in musicStats.OrderByDescending(p => p.Value.LastPlayedUtc))
        {
            var name = Path.GetFileNameWithoutExtension(path);
            rows.Add(new UnifiedHistoryRow("Echo", name, $"Played {st.PlayCount}×", st.LastPlayedUtc, path));
        }

        foreach (var ex in extraEntries)
        {
            rows.Add(new UnifiedHistoryRow(ex.SystemName, ex.Title, ex.Subtitle, "", ex.TargetPathOrUrl));
        }

        if (q.Length > 0)
        {
            rows = rows.Where(r =>
                r.Title.Contains(q, StringComparison.OrdinalIgnoreCase) ||
                r.SystemName.Contains(q, StringComparison.OrdinalIgnoreCase) ||
                r.Subtitle.Contains(q, StringComparison.OrdinalIgnoreCase) ||
                r.TargetPathOrUrl.Contains(q, StringComparison.OrdinalIgnoreCase)).ToList();
        }

        return rows.Take(200).ToArray();
    }
}
